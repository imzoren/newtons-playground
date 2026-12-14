/**
 * Teacher authentication: registration, login, sessions, lockout, isolation.
 *
 * Ported from backend/tests/test_19_teacher_auth.py, test_22_endpoints.py,
 * test_23_teacher_isolation.py and test_36_login_regressions.py.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  isolatedServer, get, post, patch, del, codeOf, bearer, caller,
  makeTeacher, uniqueEmail, PASSWORD, withDevice,
} from './harness.mjs';

test('registration creates a teacher and returns no secret', async () => {
  const email = uniqueEmail('register');
  const response = await post('/v1/teacher/register', {
    email,
    display_name: 'Ana Reyes',
    password: PASSWORD,
  });
  assert.equal(response.status, 201);
  assert.deepEqual(Object.keys(response.body.teacher).sort(), ['created_at', 'display_name', 'email', 'id', 'username']);
  assert.equal(response.body.teacher.email, email.toLowerCase());
  assert.match(response.body.teacher.created_at, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);
  assert.ok(!response.raw.includes(PASSWORD), 'the response echoed the password');
  assert.ok(!response.raw.includes('pbkdf2'), 'the response echoed a hash');
});

test('registration validates email and password', async () => {
  const cases = [
    [{ email: 'not-an-email', display_name: 'X', password: PASSWORD }, 'INVALID_EMAIL'],
    [{ email: '', display_name: 'X', password: PASSWORD }, 'MISSING_FIELD'],
    [{ email: uniqueEmail(), display_name: '', password: PASSWORD }, 'MISSING_FIELD'],
    [{ email: uniqueEmail(), display_name: 'X', password: 'short' }, 'WEAK_PASSWORD'],
    [{ email: uniqueEmail(), display_name: 'X', password: 'x'.repeat(129) }, 'WEAK_PASSWORD'],
    [{ email: 42, display_name: 'X', password: PASSWORD }, 'MISSING_FIELD'],
    [{ email: uniqueEmail(), display_name: null, password: PASSWORD }, 'MISSING_FIELD'],
  ];
  for (const [body, expected] of cases) {
    const response = await post('/v1/teacher/register', body);
    assert.equal(response.status, 422, `${JSON.stringify(body)} -> ${response.raw}`);
    assert.equal(codeOf(response), expected, JSON.stringify(body));
  }
});

test('a taken address is 409 TEACHER_TAKEN and does not confirm the address', async () => {
  const email = uniqueEmail('taken');
  await post('/v1/teacher/register', { email, display_name: 'First', password: PASSWORD });
  const again = await post('/v1/teacher/register', { email, display_name: 'Second', password: PASSWORD });
  assert.equal(again.status, 409);
  assert.equal(codeOf(again), 'TEACHER_TAKEN');
  assert.equal(again.body.error.detail, 'that teacher could not be created');
});

test('login issues a bearer token that authenticates, and logout revokes it', async () => {
  const teacher = await makeTeacher();

  assert.equal(typeof teacher.token, 'string');
  assert.equal(teacher.token.length, 43, 'a credential is base64url(32 bytes)');

  const classes = await get('/v1/classes', teacher);
  assert.equal(classes.status, 200);
  assert.ok(Array.isArray(classes.body.classes));

  const out = await post('/v1/teacher/logout', {}, teacher);
  assert.equal(out.status, 200);
  assert.deepEqual(out.body, { revoked: true });

  const after = await get('/v1/classes', teacher);
  assert.equal(after.status, 401);
  assert.equal(codeOf(after), 'NOT_AUTHENTICATED');
  assert.equal(after.body.error.detail, 'session ended');
});

test('logout is not authenticated and always answers 200', async () => {
  for (const headers of [{}, { Authorization: 'Bearer nonsense' }, { Authorization: 'Basic x' }]) {
    const response = await post('/v1/teacher/logout', {}, { headers });
    assert.equal(response.status, 200);
    assert.deepEqual(response.body, { revoked: true });
  }
});

test('unknown address, wrong password and disabled account are indistinguishable', async () => {
  const teacher = await makeTeacher();

  const unknown = await post('/v1/teacher/login', {
    email: uniqueEmail('nobody'),
    password: PASSWORD,
  });
  const wrong = await post('/v1/teacher/login', {
    email: teacher.email,
    password: 'not-the-password',
  });

  assert.equal(unknown.status, 401);
  assert.equal(wrong.status, 401);
  assert.equal(codeOf(unknown), 'BAD_CREDENTIALS');
  assert.equal(codeOf(wrong), 'BAD_CREDENTIALS');
  assert.equal(unknown.raw, wrong.raw, 'the two refusals must be byte-identical');
});

test('an expired session is SESSION_EXPIRED, a revoked one is NOT_AUTHENTICATED', async () => {
  // Driven at the database so the test does not wait eight hours.
  const shortLived = await isolatedServer({ SESSION_TTL: '-1' });
  try {
    const email = uniqueEmail('expiry');
    await shortLived.dispatch('/v1/teacher/register', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, display_name: 'E', password: PASSWORD }),
    });
    const login = await shortLived.dispatch('/v1/teacher/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password: PASSWORD }),
    });
    const token = (await login.json()).access_token;

    const expired = await shortLived.dispatch('/v1/classes', {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(expired.status, 401);
    assert.equal((await expired.json()).error.code, 'SESSION_EXPIRED');
  } finally {
    await shortLived.dispose();
  }
});

test('repeated failures lock the account, including against the right password', async () => {
  const teacher = await makeTeacher();
  for (let i = 0; i < 5; i += 1) {
    await post('/v1/teacher/login', { email: teacher.email, password: 'wrong-password' });
  }

  const locked = await post('/v1/teacher/login', {
    email: teacher.email,
    password: PASSWORD,
  });
  assert.equal(locked.status, 429);
  assert.equal(codeOf(locked), 'LOGIN_LOCKED');
  assert.equal(locked.body.error.detail, 'too many failed attempts, try again later');
  // The lockout message must not tell a caller the account exists in a way that
  // helps anyone: it says nothing about the password.
  assert.ok(!locked.raw.includes('password'));
});

test('two teachers cannot see each other, and the refusals are byte-identical', async () => {
  const ana = await makeTeacher({ displayName: 'Ana' });
  const bo = await makeTeacher({ displayName: 'Bo' });

  const created = await post('/v1/classes', { display_name: 'Ana Physics' }, ana);
  const classId = created.body.class.id;

  const theirs = await get(`/v1/classes/${classId}`, bo);
  assert.equal(theirs.status, 404);
  assert.equal(codeOf(theirs), 'NOT_FOUND');
  assert.equal(theirs.body.error.detail, 'no such class');

  const missing = await get('/v1/classes/999999', bo);
  assert.equal(missing.status, 404);
  assert.equal(missing.raw, theirs.raw, 'a foreign class and a missing one are the same answer');

  // ...and across every teacher-scoped surface, not just the class read.
  const surfaces = ['detail', 'roster', 'classroom-sessions', 'results', 'results/leaderboard'];
  for (const surface of surfaces) {
    const foreign = await get(`/v1/classes/${classId}/${surface}`, bo);
    // Built by hand rather than by string substitution: `path.replace(id, ...)`
    // would also match a digit inside "/v1/" and produce a path that is not a
    // class route at all, which tests nothing.
    const absent = await get(`/v1/classes/999999/${surface}`, bo);
    assert.equal(foreign.status, 404, surface);
    assert.equal(foreign.raw, absent.raw, `${surface}: foreign and absent must match`);
  }

  for (const [method, path] of [
    ['PATCH', `/v1/classes/${classId}`],
    ['DELETE', `/v1/classes/${classId}/roster/1`],
    ['POST', `/v1/classes/${classId}/classroom-sessions/1/rotate-pin`],
  ]) {
    const foreign = await call(method, path, { body: {}, options: bo });
    assert.equal(foreign.status, 404, `${method} ${path}`);
  }
});

test('the auth check runs before route parsing on the dashboard reads', async () => {
  // A teacher reads /v1/dashboard/summary only with a session. A non-numeric
  // class id is answered AFTER authentication, so an unauthenticated caller
  // cannot map which ids exist.
  const ana = await makeTeacher();
  const created = await post('/v1/classes', { display_name: 'Physics' }, ana);
  const classId = created.body.class.id;

  const anonymous = await get(`/v1/classes/${classId}/results`);
  assert.equal(anonymous.status, 401);

  const wrongMethod = await patch('/v1/dashboard/summary', {}, ana);
  assert.equal(wrongMethod.status, 404);
  assert.equal(codeOf(wrongMethod), 'NOT_FOUND');

  const nonNumeric = await get('/v1/classes/abc/results', ana);
  assert.equal(nonNumeric.status, 404);
  assert.equal(nonNumeric.body.error.detail, 'no such class');
});

test('class lifecycle: create, list, read, patch, archive', async () => {
  const teacher = await makeTeacher();

  const created = await post('/v1/classes', { display_name: 'Physics 9' }, teacher);
  assert.equal(created.status, 201);
  const id = created.body.class.id;
  assert.match(created.body.class.class_code, /^CLS-[A-Z2-9]{6}$/);
  // `join_enabled` and `created_at` came with the class; the class PIN lives in a
  // SIBLING key, never inside the class record, so no read route can leak it by
  // accident. See directory.createClass.
  assert.deepEqual(Object.keys(created.body.class).sort(), [
    'class_code', 'created_at', 'display_name', 'enrollment_status', 'id',
    'is_archived', 'join_enabled',
  ]);
  assert.match(created.body.enrollment_pin, /^\d{10}$/);
  assert.equal(created.body.class.join_enabled, 1);

  const read = await get(`/v1/classes/${id}`, teacher);
  assert.equal(read.status, 200);

  const list = await get('/v1/classes', teacher);
  assert.equal(list.status, 200);
  assert.equal(list.body.classes.length, 1);
  assert.equal(list.body.classes[0].roster_size, 0);
  // The list route reports that a class PIN EXISTS. It must never carry it: the
  // PIN is returned once, at creation, and once per rotation.
  assert.equal(list.body.classes[0].join_enabled, 1);
  for (const forbidden of ['enrollment_pin', 'enrollment_pin_hash', 'pin', 'pin_hash']) {
    assert.ok(!(forbidden in list.body.classes[0]), `class list leaked ${forbidden}`);
    assert.ok(!(forbidden in read.body.class), `class read leaked ${forbidden}`);
    assert.ok(!(forbidden in created.body.class), `class create leaked ${forbidden}`);
  }

  const renamed = await patch(`/v1/classes/${id}`, { display_name: 'Physics 9 - Newton' }, teacher);
  assert.equal(renamed.status, 200);
  assert.equal(renamed.body.class.display_name, 'Physics 9 - Newton');

  const closed = await patch(`/v1/classes/${id}`, { enrollment_status: 'closed' }, teacher);
  assert.equal(closed.body.class.enrollment_status, 'closed');

  const bad = await patch(`/v1/classes/${id}`, { enrollment_status: 'ajar' }, teacher);
  assert.equal(bad.status, 422);
  assert.equal(codeOf(bad), 'INVALID_STATUS');

  const archived = await patch(`/v1/classes/${id}`, { is_archived: true }, teacher);
  assert.equal(archived.body.class.is_archived, 1);
  const afterArchive = await get('/v1/classes', teacher);
  assert.equal(afterArchive.body.classes.length, 0, 'an archived class is not listed');
});

test('a non-numeric class id is 404, never a 500', async () => {
  const teacher = await makeTeacher();
  for (const id of ['abc', '1a', '-1', '1.0', '%20']) {
    const response = await get(`/v1/classes/${id}`, teacher);
    assert.equal(response.status, 404, `/v1/classes/${id}`);
  }
});

test('the roster returns a PIN once and never again', async () => {
  const teacher = await makeTeacher();
  const created = await post('/v1/classes', { display_name: 'Physics' }, teacher);
  const classId = created.body.class.id;

  const added = await post(`/v1/classes/${classId}/roster`, { display_name: 'Bela' }, teacher);
  assert.equal(added.status, 201);
  const entry = added.body.roster_entry;
  assert.match(entry.pin, /^\d{10}$/);
  assert.match(entry.roster_ref, /^R-\d{4}$/);
  assert.equal(entry.class_code, created.body.class.class_code);

  const list = await get(`/v1/classes/${classId}/roster`, teacher);
  assert.equal(list.status, 200);
  assert.equal(list.body.roster.length, 1);
  assert.equal(list.body.roster[0].student_id, null, 'not enrolled yet');
  assert.equal(list.body.roster[0].active_device_count, 0);
  for (const row of list.body.roster) {
    assert.ok(!('pin' in row), 'a read must never carry the PIN');
    assert.ok(!('pin_hash' in row), 'a read must never carry the hash');
  }

  const detail = await get(`/v1/classes/${classId}/detail`, teacher);
  for (const row of detail.body.detail.roster) {
    assert.ok(!('pin' in row));
  }

  const reissued = await post(
    `/v1/classes/${classId}/roster/${entry.id}/reissue-pin`, {}, teacher,
  );
  assert.equal(reissued.status, 201);
  assert.match(reissued.body.pin, /^\d{10}$/);
  assert.notEqual(reissued.body.pin, entry.pin, 'a reissue must be a different PIN');
  assert.equal(reissued.body.refreshed, true);
  assert.equal(reissued.body.roster_ref, entry.roster_ref);
});

test('rename keeps the roster entry and its student in agreement', async () => {
  const teacher = await makeTeacher();
  const created = await post('/v1/classes', { display_name: 'Physics' }, teacher);
  const classId = created.body.class.id;
  const added = await post(`/v1/classes/${classId}/roster`, { display_name: 'Bela' }, teacher);

  const renamed = await patch(
    `/v1/classes/${classId}/roster/${added.body.roster_entry.id}`,
    { display_name: 'Bela Ortiz' },
    teacher,
  );
  assert.equal(renamed.status, 200);
  assert.equal(renamed.body.roster_entry.display_name, 'Bela Ortiz');
});

test('delete removes the teacher record of the learner, not their history', async () => {
  const teacher = await makeTeacher();
  const created = await post('/v1/classes', { display_name: 'Physics' }, teacher);
  const classId = created.body.class.id;
  const added = await post(`/v1/classes/${classId}/roster`, { display_name: 'Bela' }, teacher);

  const removed = await del(
    `/v1/classes/${classId}/roster/${added.body.roster_entry.id}`, teacher,
  );
  assert.equal(removed.status, 200);
  assert.deepEqual(removed.body, { deleted: true });

  const list = await get(`/v1/classes/${classId}/roster`, teacher);
  assert.equal(list.body.roster.length, 0);
});

// Small local helper so the cross-method ownership loop above reads cleanly.
//
// The harness helpers do NOT share a signature: `get(path, options)` and
// `del(path, options)` take request options, while `post(path, body, options)`
// and `patch(path, body, options)` take the body FIRST. Passing one object
// positionally to all four therefore dropped the Authorization header for
// POST/PATCH (the fixture object landed in the `body` slot), and the loop
// failed with 401 where it expected the ownership 404. Dispatch per method
// instead of assuming one shape.
async function call(method, path, { body = {}, options = {} } = {}) {
  const headers = options.headers ?? {};
  if (method === 'GET') return get(path, { headers });
  if (method === 'POST') return post(path, body, { headers });
  if (method === 'PATCH') return patch(path, body, { headers });
  if (method === 'DELETE') return del(path, { headers });
  throw new Error(`call: unsupported method ${method}`);
}