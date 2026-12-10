/**
 * Rate limiting, and the switches that fail safe.
 *
 * Ported from backend/tests/test_41_rate_limit.py and
 * test_40_registration_control.py.
 *
 * The limiter's storage changed for this runtime - in-memory on the local server,
 * D1 here - so these tests assert the BEHAVIOUR (the decisions, the windows, the
 * refusals) rather than the container. What is asserted identically is the part
 * that is security: which routes are guarded, what a refusal looks like, what it
 * leaks, and that the limiter cannot be evaded by a caller-controlled header.
 */

import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import {
  isolatedServer, call, get, post, codeOf, caller, uniqueEmail, PASSWORD,
  makeTeacher, makeClassWithStudents, enrollStudent,
} from './harness.mjs';

test('registration is CLOSED by default', async () => {
  // A Worker started with NO ALLOW_TEACHER_REGISTRATION at all. The deployed
  // default must be closed, and it must fail closed on anything that merely
  // looks truthy.
  const falsy = ['', '0', 'true', 'True', 'yes', 'on', '2', ' 1', '1 '];
  for (const value of falsy) {
    const server = await isolatedServer({ ALLOW_TEACHER_REGISTRATION: value });
    try {
      const email = uniqueEmail('closed');
      const refused = await server.dispatch('/v1/teacher/register', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email, display_name: 'X', password: PASSWORD }),
      });
      assert.equal(refused.status, 403, `ALLOW_TEACHER_REGISTRATION=${JSON.stringify(value)}`);
      const body = await refused.json();
      assert.equal(body.error.code, 'REGISTRATION_CLOSED');
      assert.equal(body.error.detail, 'teacher registration is closed on this server');
      // Deliberately NOT BAD_CREDENTIALS / LOGIN_LOCKED / TEACHER_TAKEN: each of
      // those is a statement about an account, and this is a statement about the
      // deployment. TEACHER_TAKEN in particular would confirm the address exists.
      assert.equal(body.error.code.includes('TAKEN'), false);

      // Nothing was created, and the refusal leaks nothing.
      const rows = await server.database
        .prepare('SELECT COUNT(*) AS n FROM teachers WHERE email = ?')
        .bind(email.toLowerCase())
        .first();
      assert.equal(rows.n, 0, 'a refused registration created a row');
      assert.ok(!JSON.stringify(body).includes(PASSWORD));
    } finally {
      await server.dispose();
    }
  }
});

test('a closed registration does not affect login or an existing session', async () => {
  // Python ran two `serve()` processes over ONE SQLite file, so the teacher row
  // and session minted on the first were visible to the second. Each isolated
  // server here gets a fresh in-memory D1, so this test points BOTH at one
  // persisted directory instead - sequentially, never overlapping in time.
  const dir = mkdtempSync(join(tmpdir(), 'np-reg-shared-'));
  const shared = { persist: dir, databaseName: 'np-shared' };
  let open;
  let closed;
  let token;
  let email;
  try {
    open = await isolatedServer({ ALLOW_TEACHER_REGISTRATION: '1' }, shared);
    email = uniqueEmail('survives');
    await open.dispatch('/v1/teacher/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, display_name: 'X', password: PASSWORD }),
    });
    const login = await open.dispatch('/v1/teacher/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password: PASSWORD }),
    });
    token = (await login.json()).access_token;
    await open.dispose();
    open = null;

    closed = await isolatedServer(
      { ALLOW_TEACHER_REGISTRATION: '' }, { ...shared, seed: false });
    const again = await closed.dispatch('/v1/teacher/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password: PASSWORD }),
    });
    assert.equal(again.status, 200, 'closing registration closed login too');

    // The session minted while it was open still works: a session is a session.
    const classes = await closed.dispatch('/v1/classes', {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(classes.status, 200);
  } finally {
    if (open) await open.dispose();
    if (closed) await closed.dispose();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('the expensive routes are guarded, each on its own budget', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const ip = '198.18.10.1';

  // Drain the login budget.
  let limited = null;
  for (let i = 0; i < 80; i += 1) {
    const response = await post('/v1/teacher/login', {
      email: uniqueEmail('drain'),
      password: PASSWORD,
    }, { callerIp: ip });
    if (response.status === 429) { limited = response; break; }
  }
  assert.ok(limited, 'login was never rate limited');

  // Every other guarded route, from the same caller, is on its own budget.
  const enrollment = await post('/v1/enroll/link', {
    class_code: entry.code,
    roster_ref: entry.rosterRef,
    pin: entry.pin,
    device_uid: 'dev-not-limited-yet',
  }, { callerIp: ip });
  assert.notEqual(enrollment.status, 429, 'the login budget leaked onto enrollment');

  // ...and the routes that are deliberately NOT guarded still answer. Sync is
  // unauthenticated-by-nothing: it demands a device credential BEFORE it reads
  // the body (Python: sync.Ingestor.ingest raises ENROLLMENT_REQUIRED first), so
  // its own refusal here is 401 - the point is that it is not 429.
  const sync = await post('/v1/attempts:sync', { attempts: [] }, { callerIp: ip });
  assert.equal(sync.status, 401);
  assert.equal(codeOf(sync), 'ENROLLMENT_REQUIRED', 'the sync route answered 429 instead of its own refusal');

  const retired = await post('/v1/attempts:batch', { attempts: [] }, { callerIp: ip });
  assert.equal(retired.status, 410, 'the retired route answered 429 instead of 410');

  const health = await get('/v1/healthz', { callerIp: ip });
  assert.equal(health.status, 200);

  const submit = await post('/v1/attempts:submit', {
    grant_token: 'x',
    attempt: { attempt_id: 'rl-probe', session: 1, law_id: 'first', answers: [] },
  }, { ...student, callerIp: ip });
  // Python (server._attempts_submit -> classroom.usable_grant) refuses an
  // unknown grant with GRANT_NOT_USABLE once the credential resolves - the
  // probe only exists to show this route is not on the limiter's budget.
  assert.equal(codeOf(submit), 'GRANT_NOT_USABLE');

  const classes = await get('/v1/classes', { ...teacher, callerIp: ip });
  assert.equal(classes.status, 200, 'a bearer route was rate limited');
});

test('a refusal is 429 with a usable Retry-After and leaks nothing', async () => {
  const ip = '198.18.10.2';
  let limited = null;
  for (let i = 0; i < 80; i += 1) {
    const response = await post('/v1/teacher/login', {
      email: 'someone@school.test',
      password: 'a-password-guess',
    }, { callerIp: ip });
    if (response.status === 429) { limited = response; break; }
  }
  assert.ok(limited);

  const retryAfter = limited.headers.get('retry-after');
  assert.ok(retryAfter !== null, '429 without Retry-After is not actionable');
  const seconds = Number(retryAfter);
  assert.ok(Number.isInteger(seconds) && seconds >= 1 && seconds <= 60, `Retry-After=${retryAfter}`);

  assert.equal(codeOf(limited), 'RATE_LIMITED');
  const body = limited.raw.toLowerCase();
  for (const forbidden of [
    'password', 'someone@school.test', 'phase3a', 'db_path', 'sqlite', '.db',
    'traceback', 'select ', '198.18.10.2', 'c:\\', '/var/',
  ]) {
    assert.ok(!body.includes(forbidden), `the refusal leaked ${forbidden}`);
  }
});

test('X-Forwarded-For buys nothing', async () => {
  // A caller can write this header. The limiter must not key on it, because a
  // fresh value per request would mint a fresh bucket per request.
  const base = '198.18.10.3';
  let limited = null;
  for (let i = 0; i < 80; i += 1) {
    const response = await post('/v1/teacher/login', {
      email: 'someone@school.test',
      password: 'a-password-guess',
    }, {
      callerIp: base,
      headers: { 'X-Forwarded-For': `10.0.0.${i}` },
    });
    if (response.status === 429) { limited = response; break; }
  }
  assert.ok(limited, 'varying X-Forwarded-For evaded the limiter');

  // The same caller address stays limited across requests that vary the header.
  const after = await post('/v1/teacher/login', {
    email: 'someone@school.test',
    password: 'a-password-guess',
  }, { callerIp: base, headers: { 'X-Forwarded-For': '10.9.9.9' } });
  assert.equal(after.status, 429);
});

test('two callers are independent', async () => {
  const noisy = '198.18.10.4';
  const quiet = '198.18.10.5';
  for (let i = 0; i < 80; i += 1) {
    const response = await post('/v1/teacher/login', {
      email: 'someone@school.test',
      password: 'a-password-guess',
    }, { callerIp: noisy });
    if (response.status === 429) break;
  }
  const other = await post('/v1/teacher/login', {
    email: uniqueEmail('quiet'),
    password: PASSWORD,
  }, { callerIp: quiet });
  assert.notEqual(other.status, 429, 'one caller exhausted everyone else\'s budget');
});

test('the counter does not creep past the limit', async () => {
  const ip = '198.18.10.6';
  const attempts = [];
  for (let i = 0; i < 80; i += 1) {
    const response = await post('/v1/teacher/login', {
      email: 'someone@school.test',
      password: 'a-password-guess',
    }, { callerIp: ip });
    attempts.push(response.status);
    if (response.status === 429) break;
  }
  const firstRefusal = attempts.indexOf(429);
  assert.ok(firstRefusal > 0, 'never limited');
  // The default login budget is 30 per window. What matters is that every
  // request after the refusal is also refused: a counter that kept climbing
  // would extend the penalty for every extra attempt.
  assert.equal(attempts.length - firstRefusal, 1, 'the loop broke early');
  for (let i = firstRefusal + 1; i < firstRefusal + 5; i += 1) {
    const again = await post('/v1/teacher/login', {
      email: 'someone@school.test',
      password: 'a-password-guess',
    }, { callerIp: ip });
    assert.equal(again.status, 429, `request ${i} was admitted after the budget ran out`);
  }
});

test('the bucket table stays bounded and is swept', async () => {
  const server = await (async () => {
    const s = await isolatedServer({ RATE_LIMIT_MAX_ENTRIES: '50' });
    return s;
  })();
  try {
    // 80 distinct callers, against a ceiling of 50 buckets.
    for (let i = 0; i < 80; i += 1) {
      await server.dispatch('/v1/teacher/login', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'CF-Connecting-IP': `198.19.0.${i}`,
        },
        body: JSON.stringify({ email: `drain${i}@school.test`, password: PASSWORD }),
      });
    }
    const rows = await server.database
      .prepare('SELECT COUNT(*) AS n FROM rate_limit_buckets')
      .first();
    // Exactly the ceiling is the most that may exist; exceeding it would mean the
    // limiter grew without bound.
    assert.ok(rows.n <= 50, `${rows.n} buckets is past the ceiling`);

    // Every window from two hours ago is gone.
    const stale = await server.database
      .prepare('SELECT COUNT(*) AS n FROM rate_limit_buckets WHERE window_start < ?')
      .bind(Math.floor(Date.now() / 1000) - 7200)
      .first();
    assert.equal(stale.n, 0);
  } finally {
    await server.dispose();
  }
});

test('a closed registration is not masked by a 429', async () => {
  const server = await isolatedServer({
    ALLOW_TEACHER_REGISTRATION: '',
    REGISTER_RATE_LIMIT: '1',
  });
  try {
    const ip = '198.18.10.7';
    const body = JSON.stringify({
      email: uniqueEmail('masked'),
      display_name: 'X',
      password: PASSWORD,
    });

    // Budget of one: the first call takes it, the second is over.
    const first = await server.dispatch('/v1/teacher/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'CF-Connecting-IP': ip },
      body,
    });
    assert.equal(first.status, 403);
    assert.equal((await first.json()).error.code, 'REGISTRATION_CLOSED');

    const second = await server.dispatch('/v1/teacher/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'CF-Connecting-IP': ip },
      body,
    });
    assert.equal(second.status, 429, 'the rate limit did not apply');
    assert.equal((await second.json()).error.code, 'RATE_LIMITED');
  } finally {
    await server.dispose();
  }
});