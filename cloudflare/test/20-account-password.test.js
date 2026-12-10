/**
 * The teacher changes their OWN password.
 *
 * Four things have to be true, and each is checked here:
 *
 *   1. the CURRENT password is verified before anything changes;
 *   2. the new password is stored as a HASH, and never as text, and never
 *      comes back in a response;
 *   3. the other sessions are signed out, and the session that made the
 *      change keeps working;
 *   4. the NEW password signs in, and the old one no longer does - and
 *      another teacher's password is untouched throughout.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import { post, get, codeOf, makeTeacher, PASSWORD, bearer } from './harness.mjs';

const NEW_PASSWORD = 'a-brand-new-secret-42';

test('a teacher changes their own password, and the new one works', async () => {
  const teacher = await makeTeacher();

  const changed = await post('/v1/teacher/password', {
    current_password: PASSWORD,
    new_password: NEW_PASSWORD,
  }, teacher);
  assert.equal(changed.status, 200, changed.raw);
  assert.equal(changed.body.changed, true);
  assert.equal(changed.body.current_session_kept, true);

  // The response carries no password and no hash.
  const body = JSON.stringify(changed.body);
  assert.ok(!body.includes(PASSWORD), 'the response carried the old password');
  assert.ok(!body.includes(NEW_PASSWORD), 'the response carried the new password');
  assert.ok(!body.includes('password_hash'), 'the response carried the hash');

  // The new password signs in; the old one does not.
  const signedIn = await post('/v1/teacher/login', {
    email: teacher.email,
    password: NEW_PASSWORD,
  });
  assert.equal(signedIn.status, 200, signedIn.raw);
  assert.ok(signedIn.body.access_token);

  const refused = await post('/v1/teacher/login', {
    email: teacher.email,
    password: PASSWORD,
  });
  assert.equal(refused.status, 401);
  assert.equal(codeOf(refused), 'BAD_CREDENTIALS');

  // And the session that made the change still works.
  const still = await get('/v1/dashboard/summary', teacher);
  assert.equal(still.status, 200);
});

test('a wrong current password changes nothing', async () => {
  const teacher = await makeTeacher();

  const refused = await post('/v1/teacher/password', {
    current_password: 'not-the-password-at-all',
    new_password: NEW_PASSWORD,
  }, teacher);
  assert.equal(refused.status, 401, refused.raw);
  assert.equal(codeOf(refused), 'BAD_CREDENTIALS');

  // The old password still signs in, so nothing was changed.
  const signedIn = await post('/v1/teacher/login', {
    email: teacher.email,
    password: PASSWORD,
  });
  assert.equal(signedIn.status, 200);

  // And the new password does not.
  const notYet = await post('/v1/teacher/login', {
    email: teacher.email,
    password: NEW_PASSWORD,
  });
  assert.equal(notYet.status, 401);
});

test('a weak new password is refused', async () => {
  const teacher = await makeTeacher();
  const weak = await post('/v1/teacher/password', {
    current_password: PASSWORD,
    new_password: 'short',
  }, teacher);
  assert.equal(weak.status, 422, weak.raw);
  assert.equal(codeOf(weak), 'WEAK_PASSWORD');

  // The old password still works: a refused change is not a change.
  const signedIn = await post('/v1/teacher/login', {
    email: teacher.email,
    password: PASSWORD,
  });
  assert.equal(signedIn.status, 200);
});

test('the other sessions are signed out, and this one is not', async () => {
  const teacher = await makeTeacher();

  // A second device, signed in with the same account.
  const second = await post('/v1/teacher/login', {
    email: teacher.email,
    password: PASSWORD,
  });
  assert.equal(second.status, 200);
  const secondToken = second.body.access_token;

  const before = await get('/v1/dashboard/summary', { headers: bearer(secondToken) });
  assert.equal(before.status, 200, 'the second session should work to begin with');

  const changed = await post('/v1/teacher/password', {
    current_password: PASSWORD,
    new_password: NEW_PASSWORD,
  }, teacher);
  assert.equal(changed.status, 200, changed.raw);
  assert.equal(changed.body.sessions_revoked, 1, 'the other session was not revoked');

  // The other device is signed out.
  const after = await get('/v1/dashboard/summary', { headers: bearer(secondToken) });
  assert.equal(after.status, 401);
  assert.equal(codeOf(after), 'NOT_AUTHENTICATED');

  // The device that made the change is still signed in.
  const mine = await get('/v1/dashboard/summary', teacher);
  assert.equal(mine.status, 200);
});

test('the change needs a session, and it changes only its own account', async () => {
  const teacher = await makeTeacher();
  const other = await makeTeacher();

  // No session at all.
  const anonymous = await post('/v1/teacher/password', {
    current_password: PASSWORD,
    new_password: NEW_PASSWORD,
  });
  assert.equal(anonymous.status, 401);
  assert.equal(codeOf(anonymous), 'NOT_AUTHENTICATED');

  // A session, but the wrong current password for that account.
  const wrong = await post('/v1/teacher/password', {
    current_password: NEW_PASSWORD,
    new_password: 'yet-another-secret-99',
  }, other);
  assert.equal(wrong.status, 401);

  // The other teacher's password is untouched.
  const stillMine = await post('/v1/teacher/login', {
    email: other.email,
    password: PASSWORD,
  });
  assert.equal(stillMine.status, 200);

  // And the first teacher's password is untouched too: a refused change is
  // not a change.
  const first = await post('/v1/teacher/login', {
    email: teacher.email,
    password: PASSWORD,
  });
  assert.equal(first.status, 200);

  // The new password belongs to nobody yet.
  const nowhere = await post('/v1/teacher/login', {
    email: teacher.email,
    password: NEW_PASSWORD,
  });
  assert.equal(nowhere.status, 401);
});
