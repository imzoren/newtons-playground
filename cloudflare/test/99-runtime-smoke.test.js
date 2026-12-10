/**
 * The smoke test through REAL workerd.
 *
 * The rest of the suite calls the Worker's exported entrypoint directly, because
 * the HTTP proxy in front of `wrangler dev` and of Miniflare's `dispatchFetch`
 * strips the `Authorization` request header - which would make the entire teacher
 * half of the API untestable. This file is the other half of the bargain: it runs
 * a representative set of requests through an actual workerd isolate, so anything
 * that only behaves inside Node (a global the runtime does not provide, a Web API
 * workerd spells differently, a module that fails to bundle) is caught here.
 *
 * WHAT THIS FILE CANNOT COVER, AND WHY
 *
 * Anything that happens in front of the Worker:
 *   - request size limits above the platform's own;
 *   - `CF-Connecting-IP` being OVERWRITTEN by Cloudflare's edge rather than set by
 *     the caller. The rate limiter depends on that property completely, and it is
 *     the one thing in this API that cannot be proven locally. It is checked
 *     against the live URL after deploy - see cloudflare/README.md,
 *     "Post-deploy verification".
 *
 * Teacher-scoped assertions are therefore absent here by design; they are covered
 * exhaustively by the direct-call suites.
 */

import test, { after } from 'node:test';
import assert from 'node:assert/strict';

import { startServer, BANK_VERSION } from './server.mjs';

let active = null;

async function workerd() {
  if (active === null) active = await startServer();
  return active;
}

// ONE teardown point for the whole file. The first version disposed only in
// test 1's `t.after` - but tests 2 and 3 call `workerd()` again, which lazily
// starts a SECOND Miniflare that no hook owned, so the runner reported its
// results and then never exited: a workerd child process keeps the event loop
// alive, and `node --test` does not exit past one. Disposing here covers
// whichever instance (if any) is still standing when the file finishes.
after(async () => {
  if (active !== null) {
    await active.dispose();
    active = null;
  }
});

async function call(method, path, body, headers = {}) {
  const server = await workerd();
  const response = await server.dispatchViaWorkerd(path, {
    method,
    headers: {
      'Content-Type': 'application/json',
      'CF-Connecting-IP': '198.51.100.250',
      ...headers,
    },
    body: method === 'GET' || method === 'HEAD' ? undefined : JSON.stringify(body ?? {}),
  });
  const raw = await response.text();
  let parsed = null;
  try {
    parsed = raw === '' ? null : JSON.parse(raw);
  } catch {
    parsed = null;
  }
  return { status: response.status, body: parsed, raw, headers: response.headers };
}

test('the Worker answers through workerd', async () => {
  const health = await call('GET', '/v1/healthz');
  assert.equal(health.status, 200);
  assert.equal(health.body.status, 'ok');
  assert.equal(health.body.variant, 'cloudflare-worker-d1');

  const dashboard = await call('GET', '/');
  assert.equal(dashboard.status, 200);
  assert.equal(dashboard.headers.get('content-type'), 'text/html; charset=utf-8');
  assert.equal(
    dashboard.headers.get('content-security-policy'),
    "default-src 'self'; base-uri 'none'; form-action 'self';"
      + " frame-ancestors 'none'; object-src 'none'",
  );

  const asset = await call('GET', '/static/app.js');
  assert.equal(asset.status, 200);
  assert.equal(asset.headers.get('content-type'), 'application/javascript; charset=utf-8');

  const missingAsset = await call('GET', '/static/nope.js');
  assert.equal(missingAsset.status, 404);

  // The D1 binding is reachable and the bank is loaded: the retired route and a
  // protected route both have to get as far as reading something.
  const retired = await call('POST', '/v1/attempts:batch', {});
  assert.equal(retired.status, 410);
  assert.equal(retired.body.error.code, 'ROUTE_RETIRED');

  const sync = await call('POST', '/v1/attempts:sync', { attempts: [{}] }, {
    'X-Device-Credential': 'probe',
  });
  assert.equal(sync.status, 401);
  assert.equal(sync.body.error.code, 'ENROLLMENT_REQUIRED');
  // This detail only appears if the credential was hashed and looked up, which
  // means the D1 binding resolved and the schema is present. The queued route
  // and the protected route now share ONE device lookup, so they refuse an
  // unknown credential in the same words.
  assert.equal(sync.body.error.detail, 'an enrolled device credential is required');

  // PBKDF2 runs. It is the only real WebCrypto in the request path, and a
  // Workers runtime that could not do it would answer 500 here.
  const login = await call('POST', '/v1/teacher/register', {
    email: `workerd.${Date.now().toString(36)}@school.test`,
    display_name: 'Workerd Smoke',
    password: 'correct-horse-battery',
  });
  assert.equal(login.status, 201, login.raw);
  assert.equal(login.body.teacher.email.endsWith('@school.test'), true);
});

test('the bank really is loaded in this database', async () => {
  const server = await workerd();
  const version = await server.database
    .prepare('SELECT version, question_count, session_count FROM assessment_versions')
    .first();
  assert.equal(version.version, BANK_VERSION);
  // The local test bank mirrors the app's current questions.json (161);
  // the deployed staging bank stays v2-official-150 until EDUC approves
  // adopting this bank there (see the repair report, bank section).
  assert.equal(version.question_count, 161);
  assert.equal(version.session_count, 8);

  const sessions = await server.database
    .prepare('SELECT session_no, law_id, question_count FROM assessment_sessions ORDER BY session_no')
    .all();
  assert.deepEqual(
    sessions.results.map((r) => [r.session_no, r.law_id, r.question_count]),
    [
      [1, 'first', 20], [2, 'first', 20], [3, 'second', 20], [4, 'second', 20],
      [5, 'second', 21], [6, 'third', 20], [7, 'third', 20], [8, 'third', 20],
    ],
  );
});

test('every migration is applied, and nothing else is', async () => {
  const server = await workerd();
  const tables = await server.database
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
    .all();
  const names = tables.results.map((r) => r.name).filter((n) => !n.startsWith('_'));

  for (const expected of [
    'assessment_grants',
    'assessment_questions',
    'assessment_sessions',
    'assessment_versions',
    'classroom_pin_attempts',
    'classroom_sessions',
    'classes',
    'devices',
    'official_attempt_answers',
    'official_attempts',
    'rate_limit_buckets',
    'roster_entries',
    'students',
    'teacher_sessions',
    'teachers',
  ]) {
    assert.ok(names.includes(expected), `missing table ${expected}`);
  }

  // Per-device activation (Phase 1 account decision): the old
  // one-live-device-per-student index is replaced by a partial unique index
  // on (student_id, device_uid), so one student may hold a live credential
  // per device while a single device row can never be doubly active. The
  // roster-entry single-device guarantee is enforced by the enroll paths
  // (activeDeviceHolder) plus the global device_uid uniqueness.
  const oldIndex = await server.database
    .prepare("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'ux_devices_one_active_per_student'")
    .first();
  assert.equal(oldIndex, null, 'the retired one-device-per-student index must be gone');
  const perDevice = await server.database
    .prepare("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'ux_devices_one_active_per_student_device'")
    .first();
  assert.ok(perDevice, 'the per-device activation index is missing');

  // Migration 0003 in the local schema is PostgreSQL RLS. It must have no
  // counterpart here at all.
  assert.ok(!names.includes('policies'), 'PostgreSQL RLS leaked into the D1 schema');
});