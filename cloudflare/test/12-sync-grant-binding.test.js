/**
 * The queued-ingestion route is grant-bound.
 *
 * ## THE DEFECT THIS FILE EXISTS FOR
 *
 * `POST /v1/attempts:sync` authenticated the caller with a device credential
 * and then wrote an official attempt with `grant: null`. The credential proved
 * WHO was asking. It never proved that a teacher had authorised THAT
 * assessment for THAT learner, and nothing on the path checked that the
 * assessment window was open, that the grant covered this law, or that the
 * grant had not already been spent.
 *
 * The consequence was a forgeable official score: any enrolled device could
 * write an attempt for any law and any session, at any time, and the server
 * would score it and store it against a real student.
 *
 * ## THE CONTRACT NOW
 *
 * Every queued attempt carries the `grant_token` that authorised it, and the
 * route applies exactly the checks `POST /v1/attempts:submit` applies:
 * `classroom.usableGrant` and `classroom.requireScope`, with the grant spent
 * in the same batch that writes the attempt.
 *
 * These tests are the contract. They do not weaken anything to make the route
 * pass: the tests that assert a REJECTION are as important as the one that
 * asserts a STORE.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, codeOf, makeTeacher, makeClassWithStudents, enrollStudent,
  authorizeStudent, attemptFor, withDevice, questionsFor,
} from './harness.mjs';

/** An attempt carrying the grant that authorised it. */
function granted(sessionNo, grant, overrides = {}) {
  return attemptFor(sessionNo, { grant_token: grant, ...overrides });
}

test('a queued attempt with no grant at all is rejected, and nothing is written', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  const response = await post('/v1/attempts:sync', {
    attempts: [attemptFor(1)],
  }, student);
  assert.equal(response.status, 422);
  assert.equal(response.body.stored, 0);
  assert.equal(response.body.results[0].code, 'GRANT_NOT_USABLE');
  assert.match(response.body.results[0].detail, /no assessment grant/);

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 0, 'a refused batch wrote nothing');
});

test('an authorised queued attempt is stored, and its grant is spent', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const response = await post('/v1/attempts:sync', {
    attempts: [granted(1, grant.grant_token)],
  }, student);
  assert.equal(response.status, 200);
  assert.equal(response.body.stored, 1);
  assert.equal(response.body.rejected, 0);
  assert.equal(response.body.results[0].status, 'stored');

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 1);
  assert.equal(results.body.results[0].total_count, questionsFor(1).length);
  assert.equal(results.body.results[0].correct_count, questionsFor(1).length);
});

test('the same grant cannot authorise a SECOND attempt', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const first = await post('/v1/attempts:sync', {
    attempts: [granted(1, grant.grant_token)],
  }, student);
  assert.equal(first.body.stored, 1);

  // A DIFFERENT attempt id, the same grant. The grant is single-use.
  const second = await post('/v1/attempts:sync', {
    attempts: [granted(1, grant.grant_token, { attempt_id: 'a-second-attempt-id' })],
  }, student);
  assert.equal(second.status, 422);
  assert.equal(second.body.stored, 0);
  assert.equal(second.body.results[0].code, 'GRANT_NOT_USABLE');

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'only the first attempt is stored');
});

test('a replayed attempt is still a duplicate, and the grant is not spent twice', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const attempt = granted(1, grant.grant_token);
  const first = await post('/v1/attempts:sync', { attempts: [attempt] }, student);
  assert.equal(first.body.stored, 1);

  // The lost-response retry: the same attempt id, the same payload. The
  // grant was already spent BY THIS ATTEMPT, which is the one case in which
  // a spent grant is still usable.
  const retry = await post('/v1/attempts:sync', { attempts: [attempt] }, student);
  assert.equal(retry.status, 200);
  assert.equal(retry.body.duplicates, 1);
  assert.equal(retry.body.acknowledged, 1);
  assert.equal(
    retry.body.results[0].server_received_at,
    first.body.results[0].server_received_at,
    'the ORIGINAL receipt comes back, not a fresh one',
  );

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'a retry writes no second row');
});

test('a grant issued to another student cannot authorise this one', async () => {
  const teacher = await makeTeacher();
  const [mine, theirs] = await makeClassWithStudents(teacher, 2);
  const student = await enrollStudent(mine);
  const other = await enrollStudent(theirs);

  // The other learner's grant, presented by this device.
  const { grant } = await authorizeStudent(teacher, other, mine.id, 1);
  const response = await post('/v1/attempts:sync', {
    attempts: [granted(1, grant.grant_token)],
  }, student);
  assert.equal(response.status, 422);
  assert.equal(response.body.stored, 0);
  assert.equal(response.body.results[0].code, 'GRANT_NOT_USABLE');

  const results = await get(`/v1/classes/${mine.id}/results`, teacher);
  assert.equal(results.body.results.length, 0, 'a cross-student write stored nothing');
});

test('a grant for another content session is out of scope', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const response = await post('/v1/attempts:sync', {
    attempts: [granted(2, grant.grant_token)],
  }, student);
  assert.equal(response.status, 422);
  assert.equal(response.body.stored, 0);
  assert.equal(response.body.results[0].code, 'GRANT_SCOPE_MISMATCH');
});

test('rotating the window PIN invalidates the grant that was issued under it', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { window, grant } = await authorizeStudent(teacher, student, entry.id, 1);

  // The teacher rotates the board PIN. The window is still open, but the
  // generation moved, and a grant minted under the old generation is dead.
  const rotated = await post(
    `/v1/classes/${entry.id}/classroom-sessions/${window.id}/rotate-pin`,
    {},
    teacher,
  );
  assert.ok(rotated.status < 300, `rotate-pin failed ${rotated.raw}`);

  const response = await post('/v1/attempts:sync', {
    attempts: [granted(1, grant.grant_token)],
  }, student);
  assert.equal(response.body.stored, 0);
  assert.equal(response.body.results[0].code, 'GRANT_NOT_USABLE');

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 0);
});

test('one dead grant does not discard the rest of the batch', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const response = await post('/v1/attempts:sync', {
    attempts: [
      granted(1, grant.grant_token),
      granted(1, 'a-grant-token-that-was-never-issued'),
    ],
  }, student);
  assert.equal(response.status, 207, 'a mixed batch is 207');
  assert.equal(response.body.stored, 1);
  assert.equal(response.body.rejected, 1);
  assert.equal(response.body.results[1].code, 'GRANT_NOT_USABLE');
});

test('the write path has its own per-device budget', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  // The budget is per device, so it is read from the configuration the worker
  // actually ran with rather than hard-coded here.
  const limit = Number(process.env.ATTEMPT_RATE_LIMIT || 60);

  let refused = null;
  for (let i = 0; i < limit + 2; i += 1) {
    const response = await post('/v1/attempts:sync', {
      attempts: [granted(1, grant.grant_token, { attempt_id: `flood-${i}` })],
    }, student);
    if (response.status === 429) {
      refused = response;
      break;
    }
  }

  assert.ok(refused, 'the flood was never refused');
  assert.equal(codeOf(refused), 'RATE_LIMITED');
  const retryAfter = Number(refused.headers.get('retry-after'));
  assert.ok(retryAfter >= 1, `Retry-After was ${retryAfter}`);
});

test('the queued route still refuses an unknown or released device', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const unknown = await post('/v1/attempts:sync', {
    attempts: [granted(1, grant.grant_token)],
  }, { headers: withDevice('never-issued') });
  assert.equal(unknown.status, 401);
  assert.equal(codeOf(unknown), 'ENROLLMENT_REQUIRED');

  await post(`/v1/classes/${entry.id}/roster/${entry.rosterId}/release-device`, {}, teacher);
  const released = await post('/v1/attempts:sync', {
    attempts: [granted(1, grant.grant_token)],
  }, student);
  assert.equal(released.status, 401);
  assert.equal(codeOf(released), 'ENROLLMENT_REQUIRED');
});

test('the score is still recomputed from the bank, not taken from the client', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const attempt = granted(1, grant.grant_token, { wrong: 3 });
  const response = await post('/v1/attempts:sync', { attempts: [attempt] }, student);
  assert.equal(response.body.stored, 1);

  const results = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(results.body.results.length, 1);
  assert.equal(results.body.results[0].total_count, questionsFor(1).length);
  assert.equal(results.body.results[0].correct_count, questionsFor(1).length - 3);
});
