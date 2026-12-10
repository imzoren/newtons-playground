/**
 * Classroom windows, authorization, and protected ingestion.
 *
 * Ported from backend/tests/test_27_classroom_sessions.py,
 * test_28_authorization.py and test_29_protected_ingestion.py.
 *
 * The properties under test:
 *   - a PIN authorizes a SCOPED CAPABILITY, never an attempt directly;
 *   - every authorization failure is one identical refusal;
 *   - a grant is spent at most once, by at most one attempt, and never by an
 *     attempt that was not stored;
 *   - a retry converges on exactly one row and returns the ORIGINAL receipt.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, patch, del, codeOf, makeTeacher, makeClassWithStudent, makeClassWithStudents,
  enrollStudent, makeWindow, authorizedSession, attemptFor, questionsFor,
} from './harness.mjs';

// ------------------------------------------------------------ teacher: windows

test('a window can be opened, read, renamed, closed and revoked', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const created = await post(`/v1/classes/${klass.id}/classroom-sessions`, {
    label: 'Period 3',
    content_session_no: 1,
  }, teacher);
  assert.equal(created.status, 201);
  const window = created.body.classroom_session;

  assert.match(window.pin, /^\d{6}$/);
  assert.equal(window.status, 'active');
  assert.equal(window.effective_status, 'active');
  assert.equal(window.pin_generation, 1);
  assert.equal(window.content_session_no, 1);
  assert.equal(window.question_count, 20);
  assert.equal(window.throttled_students, 0);
  // The PIN is returned exactly once and never by a read.
  assert.ok(!('pin_hash' in window));

  const read = await get(`/v1/classes/${klass.id}/classroom-sessions/${window.id}`, teacher);
  assert.equal(read.status, 200);
  assert.ok(!('pin' in read.body.classroom_session), 'a read must never carry the PIN');
  assert.ok(!('pin_hash' in read.body.classroom_session));

  const list = await get(`/v1/classes/${klass.id}/classroom-sessions`, teacher);
  assert.equal(list.status, 200);
  assert.equal(list.body.classroom_sessions.length, 1);
  assert.ok(!('pin' in list.body.classroom_sessions[0]));

  const renamed = await patch(
    `/v1/classes/${klass.id}/classroom-sessions/${window.id}`,
    { label: 'Period 3 - Monday' },
    teacher,
  );
  assert.equal(renamed.body.classroom_session.label, 'Period 3 - Monday');

  const closed = await patch(
    `/v1/classes/${klass.id}/classroom-sessions/${window.id}`,
    { status: 'closed' },
    teacher,
  );
  assert.equal(closed.body.classroom_session.effective_status, 'closed');

  const badStatus = await patch(
    `/v1/classes/${klass.id}/classroom-sessions/${window.id}`,
    { status: 'ajar' },
    teacher,
  );
  assert.equal(badStatus.status, 422);
  assert.equal(codeOf(badStatus), 'INVALID_STATUS');
});

test('revocation is terminal', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const window = await makeWindow(teacher, klass.id, 1);

  const deleted = await del(`/v1/classes/${klass.id}/classroom-sessions/${window.id}`, teacher);
  assert.equal(deleted.status, 200);
  assert.equal(deleted.body.classroom_session.status, 'revoked');
  assert.equal(deleted.body.classroom_session.effective_status, 'revoked');

  const reopened = await patch(
    `/v1/classes/${klass.id}/classroom-sessions/${window.id}`,
    { status: 'active' },
    teacher,
  );
  assert.equal(reopened.status, 422);
  assert.equal(codeOf(reopened), 'INVALID_STATUS');
  assert.equal(reopened.body.error.detail, 'a revoked session cannot be reopened');
});

test('rotating the PIN bumps the generation and returns a new PIN', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const window = await makeWindow(teacher, klass.id, 1);

  const rotated = await post(
    `/v1/classes/${klass.id}/classroom-sessions/${window.id}/rotate-pin`, {}, teacher,
  );
  assert.equal(rotated.status, 200);
  assert.equal(rotated.body.pin_generation, 2);
  assert.match(rotated.body.pin, /^\d{6}$/);
  assert.notEqual(rotated.body.pin, window.pin);
  // The PIN is at the TOP level of this response, not inside the session - the
  // dashboard reads it from there.
  assert.equal(rotated.body.classroom_session.pin_generation, 2);
});

test('a content session with no approved questions cannot be given a window', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  // The official curriculum populates all eight sessions, so a session with
  // no approved questions is one outside the approved set. The window route
  // still refuses it rather than opening a window nothing can be assessed in.
  for (const sessionNo of [0, 9, 99]) {
    const response = await post(`/v1/classes/${klass.id}/classroom-sessions`, {
      label: 'Placeholder',
      content_session_no: sessionNo,
    }, teacher);
    assert.equal(response.status, 422, `session ${sessionNo}`);
    assert.equal(codeOf(response), 'SESSION_NOT_ASSESSABLE');
  }

  const outOfRange = await post(`/v1/classes/${klass.id}/classroom-sessions`, {
    label: 'Nope',
    content_session_no: 99,
  }, teacher);
  assert.equal(outOfRange.status, 422);
  assert.equal(codeOf(outOfRange), 'SESSION_NOT_ASSESSABLE');
});

test('a window that closes before it opens is refused', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const response = await post(`/v1/classes/${klass.id}/classroom-sessions`, {
    label: 'Backwards',
    content_session_no: 1,
    opens_at: '2030-01-01T00:00:00.000Z',
    closes_at: '2030-01-01T00:00:00.000Z',
  }, teacher);
  assert.equal(response.status, 422);
  assert.equal(codeOf(response), 'MISSING_FIELD');
});

test('a window that has not opened, or has closed, is not authorizable', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  const future = await post(`/v1/classes/${klass.id}/classroom-sessions`, {
    label: 'Tomorrow',
    content_session_no: 1,
    opens_at: '2030-01-01T00:00:00.000Z',
    closes_at: '2030-01-01T01:00:00.000Z',
  }, teacher);
  const past = await post(`/v1/classes/${klass.id}/classroom-sessions`, {
    label: 'Yesterday',
    content_session_no: 1,
    opens_at: '2020-01-01T00:00:00.000Z',
    closes_at: '2020-01-01T01:00:00.000Z',
  }, teacher);

  for (const window of [future.body.classroom_session, past.body.classroom_session]) {
    const response = await post('/v1/assessments/authorize', {
      classroom_session_id: window.id,
      pin: window.pin,
    }, student);
    assert.equal(response.status, 403);
    assert.equal(codeOf(response), 'AUTHORIZATION_REFUSED');
  }
});

// ---------------------------------------------------------- authorization

test('a live credential plus the right PIN returns a single-use grant', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);
  const window = await makeWindow(teacher, klass.id, 1);

  const response = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  }, student);
  assert.equal(response.status, 201);

  const grant = response.body.grant;
  assert.deepEqual(Object.keys(grant).sort(), [
    'classroom_session_id', 'content_session_no', 'expires_at', 'grant_id',
    'grant_token', 'law_id', 'single_use', 'student_id',
  ]);
  assert.equal(grant.single_use, true);
  assert.equal(grant.law_id, 'first');
  assert.equal(grant.content_session_no, 1);
  assert.equal(grant.student_id, student.studentId);
  assert.equal(grant.grant_token.length, 43);
  // The grant never outlives the window.
  assert.ok(grant.expires_at <= new Date(Date.now() + 3600_000).toISOString());
  assert.match(response.body.student_uid, /^s-[0-9a-f]{32}$/, 'the handle is server-assigned');
});

test('every authorization failure is one identical refusal', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);
  const window = await makeWindow(teacher, klass.id, 1);

  // Another teacher's window, to represent "somebody else's".
  const other = await makeTeacher();
  const otherClass = await makeClassWithStudent(other);
  const otherWindow = await makeWindow(other, otherClass.id, 1);

  const cases = [
    ['wrong PIN', { classroom_session_id: window.id, pin: '000000' }],
    ['unknown window', { classroom_session_id: 999999, pin: window.pin }],
    ['foreign window', { classroom_session_id: otherWindow.id, pin: otherWindow.pin }],
    ['missing pin', { classroom_session_id: window.id, pin: '' }],
    ['missing window id', { pin: window.pin }],
    ['nonsense window id', { classroom_session_id: 'abc', pin: window.pin }],
    ['non-string pin', { classroom_session_id: window.id, pin: 123456 }],
  ];

  let canonical = null;
  for (const [label, body] of cases) {
    const response = await post('/v1/assessments/authorize', body, student);
    assert.equal(response.status, 403, `${label}: ${response.raw}`);
    assert.equal(codeOf(response), 'AUTHORIZATION_REFUSED', label);
    assert.equal(response.body.error.detail, 'that assessment was not authorized', label);
    if (canonical === null) canonical = response.raw;
    else assert.equal(response.raw, canonical, `${label} differed from the canonical refusal`);
  }
});

test('authorization without a live credential is 401, not 403', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const window = await makeWindow(teacher, klass.id, 1);

  const missing = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  });
  assert.equal(missing.status, 401);
  assert.equal(codeOf(missing), 'ENROLLMENT_REQUIRED');

  const unknown = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  }, { headers: { 'X-Device-Credential': 'nope' } });
  assert.equal(unknown.status, 401);
  assert.equal(codeOf(unknown), 'ENROLLMENT_REQUIRED');
});

test('a PIN is counted per device, so one learner cannot lock out the room', async () => {
  const teacher = await makeTeacher();
  // Two learners, so the throttle can be shown NOT to cross between them.
  const [anaClass, belaClass] = await makeClassWithStudents(teacher, 2);
  const window = await makeWindow(teacher, anaClass.id, 1);

  const ana = await enrollStudent(anaClass);
  const bela = await enrollStudent(belaClass);

  for (let i = 0; i < 10; i += 1) {
    await post('/v1/assessments/authorize', {
      classroom_session_id: window.id,
      pin: '000000',
    }, ana);
  }

  const blocked = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  }, ana);
  assert.equal(blocked.status, 429);
  assert.equal(codeOf(blocked), 'PIN_ATTEMPTS_BLOCKED');

  // Bela typed the right PIN first time and must not be affected.
  const fine = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  }, bela);
  assert.equal(fine.status, 201, 'a throttle scoped to (student, window) must not cross students');

  const status = await get(`/v1/classes/${anaClass.id}/classroom-sessions/${window.id}`, teacher);
  assert.equal(status.body.classroom_session.throttled_students, 1);

  // Rotating the PIN is the teacher's remedy, and it clears the block.
  await post(`/v1/classes/${anaClass.id}/classroom-sessions/${window.id}/rotate-pin`, {}, teacher);
  const unblocked = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  }, ana);
  assert.equal(unblocked.status, 403, 'the old PIN must no longer verify after a rotation');
});

// ---------------------------------------------------- protected ingestion

test('a valid attempt with a valid grant is stored, and rescored server-side', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  // Two wrong answers, claimed as a perfect score. The claim is the answer: a
  // tampered claim is a REJECTION, never a silent correction.
  const attempt = attemptFor(1, { wrong: 2 });
  const stored = await post('/v1/attempts:submit', { grant_token: grant.grant_token, attempt }, student);
  assert.equal(stored.status, 200);
  assert.equal(stored.body.received, 1);
  assert.equal(stored.body.stored, 1);
  assert.equal(stored.body.acknowledged, 1);
  assert.deepEqual(Object.keys(stored.body.results[0]).sort(), ['attempt_id', 'server_received_at', 'status']);
  assert.equal(stored.body.results[0].status, 'stored');
  assert.match(stored.body.results[0].server_received_at, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);

  // The dashboard sees the server's number, not the claim.
  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.status, 200);
  assert.equal(results.body.results.length, 1);
  const row = results.body.results[0];
  assert.equal(row.correct_count, 18);
  assert.equal(row.total_count, 20);
  assert.equal(row.pct, 90);
  assert.equal(row.perfect, 0);
  assert.equal(row.student_id, student.studentId);
});

test('a tampered score claim is a rejection, and the grant survives it', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  const attempt = attemptFor(1, {
    wrong: 2,
    claims: { correct: 10, total: 10, pct: 100, perfect: 1 },
  });
  const refused = await post('/v1/attempts:submit', { grant_token: grant.grant_token, attempt }, student);
  assert.equal(refused.status, 422);
  assert.equal(refused.body.results[0].status, 'rejected');
  assert.equal(refused.body.results[0].code, 'CLAIMS_DISAGREE');
  assert.match(refused.body.results[0].detail, /correct 10 != 18/);

  // The grant must NOT be spent on a rejected attempt, so the learner can fix it
  // and retry. This is the whole point of verifying before the register.
  const corrected = attemptFor(1, {
    attemptId: attempt.attempt_id,
    wrong: 2,
    claims: { correct: 18, total: 20, pct: 90, perfect: 0 },
  });
  const retry = await post('/v1/attempts:submit', { grant_token: grant.grant_token, attempt: corrected }, student);
  assert.equal(retry.status, 200);
  assert.equal(retry.body.results[0].status, 'stored');
});

test('correct claims are accepted, and omitted claims are not a failure', async () => {
  const teacher = await makeTeacher();
  // One learner per attempt: a grant is single-use, so two attempts need two
  // roster entries.
  const [one, two] = await makeClassWithStudents(teacher, 2);

  const first = await authorizedSession(teacher, one, 1);
  const withClaims = attemptFor(1, { wrong: 1, claims: { correct: 19, total: 20, pct: 95, perfect: 0 } });
  const a = await post('/v1/attempts:submit', { grant_token: first.grant.grant_token, attempt: withClaims }, first.student);
  assert.equal(a.body.results[0].status, 'stored');

  const second = await authorizedSession(teacher, two, 1);
  const withoutClaims = attemptFor(1, { wrong: 1 });
  const b = await post('/v1/attempts:submit', { grant_token: second.grant.grant_token, attempt: withoutClaims }, second.student);
  assert.equal(b.body.results[0].status, 'stored', 'a client that sends no claims is not wrong');
});

test('a grant authorizes one attempt, and only one', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  const first = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  }, student);
  assert.equal(first.body.results[0].status, 'stored');

  const second = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  }, student);
  assert.equal(second.status, 403);
  assert.equal(codeOf(second), 'GRANT_NOT_USABLE');
  assert.equal(second.body.error.detail, 'that assessment grant has already been used');
});

test('a retry converges on one row and returns the ORIGINAL receipt', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  const attempt = attemptFor(1);
  const first = await post('/v1/attempts:submit', { grant_token: grant.grant_token, attempt }, student);
  assert.equal(first.body.results[0].status, 'stored');
  const receipt = first.body.results[0].server_received_at;

  // The client never saw that response. It resends the identical payload.
  const retry = await post('/v1/attempts:submit', { grant_token: grant.grant_token, attempt }, student);
  assert.equal(retry.status, 200, 'a retry must not be refused for spending the grant twice');
  assert.deepEqual(retry.body, {
    received: 1,
    stored: 0,
    duplicates: 1,
    rejected: 0,
    acknowledged: 1,
    results: [{
      attempt_id: attempt.attempt_id,
      status: 'duplicate',
      server_received_at: receipt,
    }],
  });

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'exactly one row, however many retries');
});

test('the same attempt id with a different payload is 409 and never overwrites', async () => {
  const teacher = await makeTeacher();
  // Two learners in ONE class, so the dashboard read spans both.
  const [one, two] = await makeClassWithStudents(teacher, 2);
  const klass = one;
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  const attemptId = attemptFor(1).attempt_id;
  const first = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, { attemptId }),
  }, student);
  assert.equal(first.body.results[0].status, 'stored');
  const original = (await get(`/v1/classes/${klass.id}/results`, teacher)).body.results[0];

  const second = await authorizedSession(teacher, two, 1);
  const conflict = await post('/v1/attempts:submit', {
    grant_token: second.grant.grant_token,
    attempt: attemptFor(1, { attemptId, wrong: 3 }),
  }, second.student);
  assert.equal(conflict.status, 409);
  assert.equal(codeOf(conflict), 'ATTEMPT_ID_CONFLICT');

  const after = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(after.body.results.length, 1);
  assert.equal(after.body.results[0].correct_count, original.correct_count, 'the stored row changed');
});

test('submission refuses without a credential, without a grant, and out of scope', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  const noCredential = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  });
  assert.equal(noCredential.status, 401);
  assert.equal(codeOf(noCredential), 'ENROLLMENT_REQUIRED');

  // A null grant_token is the NORMAL client path when it has no grant, and it
  // must be MISSING_FIELD, not a crash.
  for (const body of [
    { attempt: attemptFor(1) },
    { grant_token: null, attempt: attemptFor(1) },
    { grant_token: grant.grant_token },
    { grant_token: grant.grant_token, attempt: null },
    { grant_token: grant.grant_token, attempt: [] },
    {},
  ]) {
    const response = await post('/v1/attempts:submit', body, student);
    assert.equal(response.status, 422, JSON.stringify(body).slice(0, 60));
    assert.equal(codeOf(response), 'MISSING_FIELD');
  }

  const badGrant = await post('/v1/attempts:submit', {
    grant_token: 'not-a-real-grant',
    attempt: attemptFor(1),
  }, student);
  assert.equal(badGrant.status, 403);
  assert.equal(codeOf(badGrant), 'GRANT_NOT_USABLE');

  // Right grant, wrong content session: the grant is scoped, and saying so
  // teaches a client nothing about the bank.
  const wrongScope = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(3),
  }, student);
  assert.equal(wrongScope.status, 422);
  assert.equal(codeOf(wrongScope), 'GRANT_SCOPE_MISMATCH');
});

test('a rotated PIN kills every outstanding grant', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  await post(`/v1/classes/${klass.id}/classroom-sessions/${grant.classroom_session_id}/rotate-pin`, {}, teacher);

  const refused = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  }, student);
  assert.equal(refused.status, 403);
  assert.equal(codeOf(refused), 'GRANT_NOT_USABLE');
  assert.equal(refused.body.error.detail, 'that assessment grant is no longer valid');
});

test('a closed window kills an outstanding grant at SUBMIT time', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  await patch(
    `/v1/classes/${klass.id}/classroom-sessions/${grant.classroom_session_id}`,
    { status: 'closed' },
    teacher,
  );

  // A teacher who revokes thirty seconds after a learner authorized must not
  // find the attempt arrive afterwards.
  const refused = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  }, student);
  assert.equal(refused.status, 403);
  assert.equal(codeOf(refused), 'GRANT_NOT_USABLE');
  assert.equal(refused.body.error.detail, 'that assessment window is not open');
});

test("an attempt's device must be the enrolled one", async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant } = await authorizedSession(teacher, klass, 1);

  const refused = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, { device_uid: 'some-other-installation' }),
  }, student);
  assert.equal(refused.status, 403);
  assert.equal(codeOf(refused), 'IDENTITY_MISMATCH');

  // No attempt may have been written.
  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 0);
});

test('the stored handle is the server-assigned one, never the client-declared one', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const { student, grant, studentUid } = await authorizedSession(teacher, klass, 1);

  const attempt = attemptFor(1, { student_uid: 's-attacker-chosen-value' });
  const stored = await post('/v1/attempts:submit', { grant_token: grant.grant_token, attempt }, student);
  assert.equal(stored.body.results[0].status, 'stored');

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  const row = results.body.results[0];
  assert.equal(row.student_uid, studentUid);
  assert.notEqual(row.student_uid, 's-attacker-chosen-value');
  assert.equal(row.student_id, student.studentId);
});

// ------------------------------------------- PIN-free official recording
//
// The Progress Check no longer asks for a classroom PIN, so it arrives with a
// device credential and no grant. These tests pin the replacement contract: the
// credential still decides WHO, the bank still decides the SCORE, and ownership
// of a retried attempt is resolved from the stored row rather than a grant.

test('a PIN-free attempt is stored for the class and rescored from the bank', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);
  const student = await enrollStudent(klass);

  // No window, no PIN, no grant. Two wrong answers.
  const attempt = attemptFor(1, { wrong: 2 });
  const recorded = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(recorded.status, 200, recorded.raw);
  assert.equal(recorded.body.received, 1);
  assert.equal(recorded.body.stored, 1);
  assert.equal(recorded.body.results[0].status, 'stored');
  assert.match(
    recorded.body.results[0].server_received_at,
    /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/,
  );

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.status, 200);
  assert.equal(results.body.results.length, 1);
  const row = results.body.results[0];
  assert.equal(row.student_id, student.studentId);
  assert.equal(row.correct_count, 18, 'the client total was trusted instead of the bank');
  assert.equal(row.total_count, 20);
  assert.equal(row.pct, 90);
  assert.equal(row.perfect, 0);
  assert.equal(row.attempt_id, attempt.attempt_id);

  // A lost-response retry returns the same row, not a second one.
  const retry = await post('/v1/attempts:record', { attempt }, student);
  assert.equal(retry.status, 200, retry.raw);
  assert.equal(retry.body.results[0].status, 'duplicate');
  assert.equal(
    retry.body.results[0].server_received_at,
    recorded.body.results[0].server_received_at,
  );
  const after = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(after.body.results.length, 1);
});

test('the PIN-free record route requires a live class credential and respects ownership', async () => {
  const teacher = await makeTeacher();
  const [one, two] = await makeClassWithStudents(teacher, 2);
  const first = await enrollStudent(one);
  const second = await enrollStudent(two);

  // No credential.
  const anonymous = await post('/v1/attempts:record', { attempt: attemptFor(1) });
  assert.equal(anonymous.status, 401, anonymous.raw);
  assert.equal(codeOf(anonymous), 'ENROLLMENT_REQUIRED');

  // A bound device cannot claim another installation's uid.
  const attempt = attemptFor(1, { wrong: 1 });
  const mismatch = await post('/v1/attempts:record', {
    attempt: { ...attempt, device_uid: 'some-other-installation' },
  }, first);
  assert.equal(mismatch.status, 403, mismatch.raw);
  assert.equal(codeOf(mismatch), 'IDENTITY_MISMATCH');

  // The legitimate owner stores it.
  const stored = await post('/v1/attempts:record', { attempt }, first);
  assert.equal(stored.body.results[0].status, 'stored');

  // Another enrolled student cannot read the receipt by replaying the id.
  const probe = await post('/v1/attempts:record', { attempt }, second);
  assert.equal(probe.status, 403, probe.raw);
  assert.equal(codeOf(probe), 'GRANT_NOT_USABLE');

  // Nothing was read back to the prober.
  assert.ok(!('server_received_at' in (probe.body.results?.[0] ?? {})));

  // A tampered claim is still rejected against the bank, not accepted.
  const tampered = await post('/v1/attempts:record', {
    attempt: attemptFor(1, {
      wrong: 2,
      claims: { correct: 20, total: 20, pct: 100, perfect: 1 },
    }),
  }, first);
  assert.equal(tampered.status, 422, tampered.raw);
  assert.equal(tampered.body.results[0].code, 'CLAIMS_DISAGREE');
});