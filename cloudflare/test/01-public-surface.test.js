/**
 * The public surface: health, dashboard assets, security headers, the retired
 * route, and the request-shape refusals.
 *
 * Ported from backend/tests/test_42_public_surface.py and the framing parts of
 * test_17_malformed.py. These are the assertions a caller - the Android client or
 * a browser - can make without an account, so they are the ones that must not
 * drift.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import { ORIGIN, call, get, getBytes, post, codeOf, bearer, caller, uniqueEmail, PASSWORD } from './harness.mjs';

test('healthz answers 200 with status and variant', async () => {
  const response = await get('/v1/healthz');
  assert.equal(response.status, 200);
  assert.equal(response.body.status, 'ok');
  assert.equal(typeof response.body.variant, 'string');
  assert.equal(response.headers.get('content-type'), 'application/json');
});

test('healthz leaks no disk layout, even when verbose', async () => {
  // .dev.vars sets HEALTH_VERBOSE=1 locally, so this exercises the branch that
  // once returned an absolute database path to anyone who asked one GET.
  const response = await get('/v1/healthz');
  const text = response.raw.toLowerCase();
  for (const forbidden of ['db_path', 'sqlite', '.db', 'phase3a', 'backend', 'traceback', 'c:\\', '/var/']) {
    assert.ok(!text.includes(forbidden), `healthz leaked ${forbidden}`);
  }
});

test('healthz refuses any method but GET with 404', async () => {
  const response = await post('/v1/healthz', {});
  assert.equal(response.status, 404);
  assert.equal(codeOf(response), 'NOT_FOUND');
});

test('dashboard is served from this origin with no build step', async () => {
  const response = await get('/');
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('content-type'), 'text/html; charset=utf-8');
  assert.match(response.raw, /<script src="\/static\/app\.js" defer><\/script>/);
  // The page holds a bearer token in sessionStorage, so the browser's own
  // protections are load-bearing, not decoration.
  assert.equal(
    response.headers.get('content-security-policy'),
    "default-src 'self'; base-uri 'none'; form-action 'self';"
      + " frame-ancestors 'none'; object-src 'none'",
  );
  assert.equal(response.headers.get('x-frame-options'), 'DENY');
  assert.equal(response.headers.get('referrer-policy'), 'no-referrer');
  assert.equal(
    response.headers.get('strict-transport-security'),
    'max-age=31536000; includeSubDomains',
  );
  assert.equal(response.headers.get('x-content-type-options'), 'nosniff');
  assert.equal(response.headers.get('cache-control'), 'no-store');
});

test('dashboard page has no inline script, style or event handler', async () => {
  const html = (await get('/')).raw;
  assert.ok(!/<script(?![^>]*\bsrc=)/i.test(html), 'inline <script> present');
  assert.ok(!/\sstyle=/i.test(html), 'inline style attribute present');
  assert.ok(!/\son[a-z]+\s*=/i.test(html), 'on* event handler present');
});

test('dashboard assets are served with a content type and no CSP on non-HTML', async () => {
  const js = await get('/static/app.js');
  assert.equal(js.status, 200);
  assert.equal(js.headers.get('content-type'), 'application/javascript; charset=utf-8');
  assert.equal(js.headers.get('content-security-policy'), null);

  const css = await get('/static/app.css');
  assert.equal(css.status, 200);
  assert.equal(css.headers.get('content-type'), 'text/css; charset=utf-8');

  const svg = await get('/static/favicon.svg');
  assert.equal(svg.status, 200);
  assert.equal(svg.headers.get('content-type'), 'image/svg+xml');
});

test('the brand images are served as real images', async () => {
  // The favicon set the dashboard asks for. Every one of these is the
  // project's own artwork, and every one has to arrive as an image with the
  // right content type - a PNG served as text/html would be a broken tab
  // icon, and a 404 would be a broken tab icon on every teacher's screen.
  for (const [path, type] of [
    ['/static/logo.png', 'image/png'],
    ['/static/brandmark.png', 'image/png'],
    ['/static/favicon-16x16.png', 'image/png'],
    ['/static/favicon-32x32.png', 'image/png'],
    ['/static/apple-touch-icon.png', 'image/png'],
    ['/static/favicon.ico', 'image/x-icon'],
  ]) {
    const response = await getBytes(path);
    assert.equal(response.status, 200, `${path} should be served`);
    assert.equal(response.headers.get('content-type'), type, path);
    assert.equal(response.headers.get('x-content-type-options'), 'nosniff', path);
    // A real image, not an empty body: the PNG signature, or the ICO one.
    const bytes = response.bytes;
    assert.ok(bytes.length > 64, `${path} is too small to be an image`);
    if (type === 'image/png') {
      assert.deepEqual([...bytes.slice(0, 4)], [0x89, 0x50, 0x4e, 0x47]);
    } else {
      assert.deepEqual([...bytes.slice(0, 4)], [0x00, 0x00, 0x01, 0x00]);
    }
  }
});

test('the dashboard asks for the favicon it actually ships', async () => {
  const html = (await get('/')).raw;
  assert.match(html, /<link rel="icon" href="\/static\/favicon\.svg"/);
  assert.match(html, /<link rel="icon" href="\/static\/favicon\.ico"/);
  assert.match(html, /apple-touch-icon/);
  assert.match(html, /<title>Newton's Playground \| Teacher Dashboard<\/title>/);
  // The app icon, not a placeholder that was never the project's artwork.
  assert.match(html, /<img class="topbar__logo" src="\/static\/logo\.png"/);
});

test('an unknown asset is 404 and cannot escape the table', async () => {
  for (const path of [
    '/static/nope.js',
    '/static/../package.json',
    '/static/..%2Fpackage.json',
    '/static/%2e%2e%2fwrangler.toml',
    '/static/logo.svg.import',
    '/static/favicon.svg.import',
    '/static/app.js.bak',
  ]) {
    const response = await get(path);
    assert.equal(response.status, 404, `${path} should be 404`);
  }
});

test('every JSON response carries a correlation id and sorted keys', async () => {
  const response = await post(
    '/v1/teacher/login',
    { email: 'nobody@school.test', password: 'x'.repeat(12) },
  );
  assert.match(response.headers.get('x-correlation-id') ?? '', /^[0-9a-f]{16}$/);
  assert.equal(response.headers.get('content-type'), 'application/json');

  // The local backend sends `json.dumps(..., sort_keys=True)`, and several tests
  // compare bodies byte-for-byte. A body whose keys arrive in insertion order
  // would break that.
  const keys = Object.keys(response.body);
  assert.deepEqual(keys, [...keys].sort());
});

test('an unknown route is 404 NOT_FOUND', async () => {
  const response = await get('/v1/nope');
  assert.equal(response.status, 404);
  assert.equal(codeOf(response), 'NOT_FOUND');
  assert.equal(response.body.error.detail, 'no such route');
});

test('POST /v1/attempts:batch is 410 GOONE, before the body is read', async () => {
  // Unconditional, with a body, without a body, and with a credential.
  const withBody = await post('/v1/attempts:batch', { attempts: [] });
  assert.equal(withBody.status, 410);
  assert.equal(codeOf(withBody), 'ROUTE_RETIRED');

  const withCredential = await post(
    '/v1/attempts:batch',
    { attempts: [] },
    { headers: { 'X-Device-Credential': 'whatever' } },
  );
  assert.equal(withCredential.status, 410);
  assert.equal(withCredential.raw, withBody.raw, 'the refusal must not vary by caller');
});

test('an empty body is an empty object, and a non-object body is 400 NOT_AN_OBJECT', async () => {
  // An absent or blank body parses to {} - the local backend does the same, so a
  // client that sends no body gets MISSING_FIELD for the fields, not a parse
  // error.
  const empty = await call('POST', '/v1/teacher/login', { callerIp: caller() });
  assert.equal(empty.status, 422);
  assert.equal(codeOf(empty), 'MISSING_FIELD');

  // A JSON array is valid JSON and not an object.
  const array = await call('POST', '/v1/teacher/login', { body: [], callerIp: caller() });
  assert.equal(array.status, 400);
  assert.equal(codeOf(array), 'NOT_AN_OBJECT');
  assert.equal(array.body.error.detail, 'body must be a JSON object');
});

test('an oversized body is refused with 413 BODY_TOO_LARGE', async () => {
  const oversized = await call('POST', '/v1/attempts:sync', {
    headers: { 'X-Device-Credential': 'whatever' },
    body: { attempts: [], padding: 'x'.repeat(300 * 1024) },
    callerIp: caller(),
  });
  assert.equal(oversized.status, 413);
  assert.equal(codeOf(oversized), 'BODY_TOO_LARGE');
});

test('teacher-scoped routes refuse a missing, malformed or forged token', async () => {
  const missing = await get('/v1/classes');
  assert.equal(missing.status, 401);
  assert.equal(codeOf(missing), 'NOT_AUTHENTICATED');
  assert.equal(missing.body.error.detail, 'no session token');

  for (const header of ['Token abc', 'Bearer', 'Bearer   ', 'Basic dXNlcjpwYXNz']) {
    const malformed = await get('/v1/classes', { headers: { Authorization: header } });
    assert.equal(malformed.status, 401, `${header} should be 401`);
    assert.equal(codeOf(malformed), 'NOT_AUTHENTICATED');
  }

  const forged = await get('/v1/classes', { headers: bearer('a'.repeat(43)) });
  assert.equal(forged.status, 401);
  assert.equal(forged.body.error.detail, 'session not valid');
});

test('X-Dev-Student-UID is completely inert', async () => {
  // The Android client still sends it. It must never be read, because a header a
  // client controls deciding identity is the bug the server-assigned handle
  // exists to prevent.
  const attempt = { attempt_id: 'inert-header-test', session: 1, law_id: 'first', answers: [] };
  const response = await post('/v1/attempts:submit', { grant_token: 'x', attempt }, {
    headers: { 'X-Device-Credential': 'whatever', 'X-Dev-Student-UID': 's-attacker-chosen' },
  });
  assert.equal(response.status, 401);
  assert.equal(codeOf(response), 'ENROLLMENT_REQUIRED');
});

test('CORS is not implemented, by design', async () => {
  // One origin, one bearer token, nothing to get wrong about a token crossing
  // origins. No Access-Control-* header is ever emitted, so a browser refuses the
  // response whatever the Origin said.
  //
  // The local backend answers 501 for OPTIONS, because its stdlib handler has no
  // do_OPTIONS. This Worker has no method table, so an OPTIONS falls through the
  // router like any other unhandled method and is refused by the route's own
  // guard - 401 here. Both refuse, neither grants an origin, and 401 says less
  // about which methods exist than 501 would.
  const preflight = await call('OPTIONS', '/v1/classes', {
    headers: { Origin: 'https://elsewhere.example' },
  });
  assert.equal(preflight.status, 401);
  assert.equal(preflight.headers.get('access-control-allow-origin'), null);
  assert.equal(preflight.headers.get('access-control-allow-methods'), null);

  const crossOriginLogin = await call('POST', '/v1/teacher/login', {
    headers: { Origin: 'https://elsewhere.example' },
    body: { email: 'x@school.test', password: 'x'.repeat(12) },
  });
  assert.equal(crossOriginLogin.status, 401);
  assert.equal(codeOf(crossOriginLogin), 'BAD_CREDENTIALS');
  assert.equal(crossOriginLogin.headers.get('access-control-allow-origin'), null);
});

test('registration is the only route that reads an open env switch', async () => {
  // The closed-by-default behaviour itself is asserted in registration.test.js,
  // against a server started WITHOUT the switch. Here, only the shape of a
  // refusal is pinned, so this file does not depend on the switch either way.
  const response = await post('/v1/teacher/register', {
    email: uniqueEmail(),
    display_name: 'Shape Check',
    password: PASSWORD,
  });
  assert.ok(
    [201, 403].includes(response.status),
    `unexpected status ${response.status}: ${response.raw}`,
  );
  if (response.status === 403) {
    assert.equal(codeOf(response), 'REGISTRATION_CLOSED');
    assert.equal(response.body.error.detail, 'teacher registration is closed on this server');
  } else {
    // A 201 must not echo the password or its hash back.
    assert.ok(!response.raw.includes(PASSWORD));
    assert.deepEqual(Object.keys(response.body.teacher).sort(), ['created_at', 'display_name', 'email', 'id', 'username']);
  }
});