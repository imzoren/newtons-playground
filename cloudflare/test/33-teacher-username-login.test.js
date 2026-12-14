/**
 * Teacher username login: registration with a username, username/password
 * authentication (case-insensitive), legacy email login compatibility,
 * duplicate-username prevention, uniform refusals, teacher isolation, and
 * the username-based login page markup/assets.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  get, post, codeOf, uniqueEmail, PASSWORD, makeTeacher,
} from './harness.mjs';

async function registerWithUsername(username, email = uniqueEmail('username')) {
  const response = await post('/v1/teacher/register', {
    email,
    display_name: 'Username Teacher',
    password: PASSWORD,
    username,
  });
  return { response, email };
}

test('a teacher can register with a username and log in by username', async () => {
  const { response, email } = await registerWithUsername('Admin');

  assert.equal(response.status, 201);
  assert.equal(response.body.teacher.username, 'admin');
  assert.equal(response.body.teacher.email, email.toLowerCase());
  assert.ok(!response.raw.includes(PASSWORD), 'the response echoed the password');
  assert.ok(!response.raw.includes('pbkdf2'), 'the response echoed a hash');

  const byUsername = await post('/v1/teacher/login', {
    username: 'admin', password: PASSWORD,
  });
  assert.equal(byUsername.status, 200);
  assert.equal(typeof byUsername.body.access_token, 'string');
  assert.equal(byUsername.body.teacher.username, 'admin');
  assert.equal(byUsername.body.teacher.email, email.toLowerCase());

  const classes = await get('/v1/classes', {
    headers: { Authorization: `Bearer ${byUsername.body.access_token}` },
  });
  assert.equal(classes.status, 200);

  // Case-insensitive username, and legacy email login still works at the API.
  const upper = await post('/v1/teacher/login', {
    username: 'ADMIN', password: PASSWORD,
  });
  assert.equal(upper.status, 200);

  const byEmail = await post('/v1/teacher/login', {
    email, password: PASSWORD,
  });
  assert.equal(byEmail.status, 200);
  assert.equal(byEmail.body.teacher.username, 'admin');
});

test('unknown username and wrong password are indistinguishable', async () => {
  await registerWithUsername('rootuser');

  const unknown = await post('/v1/teacher/login', {
    username: 'nosuchuser', password: PASSWORD,
  });
  const wrong = await post('/v1/teacher/login', {
    username: 'rootuser', password: 'not-the-password',
  });

  assert.equal(unknown.status, 401);
  assert.equal(wrong.status, 401);
  assert.equal(codeOf(unknown), 'BAD_CREDENTIALS');
  assert.equal(codeOf(wrong), 'BAD_CREDENTIALS');
  assert.equal(unknown.raw, wrong.raw, 'the two refusals must be byte-identical');
  assert.ok(!unknown.raw.includes(PASSWORD));
});

test('duplicate usernames are prevented without confirming the account', async () => {
  const first = await registerWithUsername('bossuser');
  assert.equal(first.response.status, 201);

  const again = await registerWithUsername('BOSSUSER', uniqueEmail('dupe'));
  assert.equal(again.response.status, 409);
  assert.equal(codeOf(again.response), 'TEACHER_TAKEN');
  assert.equal(again.response.body.error.detail, 'that teacher could not be created');
});

test('invalid usernames are rejected at registration', async () => {
  for (const username of ['ab', 'bad name', 'bad@name']) {
    const response = await post('/v1/teacher/register', {
      email: uniqueEmail('baduser'),
      display_name: 'Bad User',
      password: PASSWORD,
      username,
    });
    assert.equal(response.status, 422, `${username} -> ${response.raw}`);
    assert.equal(codeOf(response), 'INVALID_USERNAME', username);
  }
});

test('a username login token remains teacher-scoped', async () => {
  const { response } = await registerWithUsername('teacherone');
  assert.equal(response.status, 201);
  const loginA = await post('/v1/teacher/login', {
    username: 'teacherone', password: PASSWORD,
  });
  assert.equal(loginA.status, 200);
  const teacherA = { headers: { Authorization: `Bearer ${loginA.body.access_token}` } };

  const created = await post('/v1/classes', { display_name: 'Tenant A Physics' }, teacherA);
  assert.equal(created.status, 201);
  const classId = created.body.class.id;

  const teacherB = await makeTeacher({ displayName: 'Teacher B' });
  const foreign = await get(`/v1/classes/${classId}`, teacherB);
  assert.equal(foreign.status, 404);
  assert.equal(codeOf(foreign), 'NOT_FOUND');

  const missing = await get('/v1/classes/999999', teacherB);
  assert.equal(missing.raw, foreign.raw, 'a foreign class and a missing one are the same answer');
});

test('the login page asks for a username and keeps the password toggle', async () => {
  const page = await get('/');
  assert.equal(page.status, 200);
  assert.match(page.raw, /id="username"/);
  assert.match(page.raw, /Enter your username/);
  assert.match(page.raw, /Enter your password/);
  assert.match(page.raw, /id="password-toggle"/);
  assert.doesNotMatch(page.raw, /id="email"/);

  const script = await get('/static/app.js');
  assert.equal(script.status, 200);
  assert.ok(script.raw.includes('{ username, password }'));
  assert.ok(script.raw.includes('Enter both your username and password.'));
  assert.ok(script.raw.includes('password-toggle'));

  const styles = await get('/static/app.css');
  assert.equal(styles.status, 200);
  assert.ok(styles.raw.includes('max-width: 360px'));
  assert.ok(styles.raw.includes('@media (max-width: 480px)'));
  // Overhaul layout: desktop sidebar grid and the mobile off-canvas drawer.
  assert.ok(styles.raw.includes('grid-template-areas'));
  assert.ok(styles.raw.includes('translateX(-102%)'));
  assert.ok(page.raw.includes('mascot_cutout.png'));
  assert.ok(page.raw.includes('side-brand'));
  // The cutout must be in the shipped bundle, not just referenced by the page:
  // it is inlined as a binary asset by build-assets.mjs.
  const mascot = await get('/static/mascot_cutout.png');
  assert.equal(mascot.status, 200);
  assert.equal(mascot.headers.get('content-type'), 'image/png');
});
