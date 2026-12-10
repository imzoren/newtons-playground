/**
 * THE ONE-PIN FLOW: a learner types the PIN their teacher wrote on the board, and
 * that single request enrols them onto the class and opens the quiz.
 *
 * The property under test throughout is that ONE PIN is enough. Every fixture in
 * this file creates a class and a session and then enrols a learner with the
 * session PIN alone - there is no second PIN anywhere, and no teacher action per
 * learner.
 *
 * ## What is deliberately still refused
 *
 * A wrong PIN, an unknown session, a session that is closed, revoked, expired or
 * not yet open are ONE identical refusal: a caller who can tell those apart learns
 * when a class is holding an assessment. The session's own `closes_at` is the hard
 * edge - after it, nothing is accepted, not even by a device holding a live grant.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, patch, codeOf, withDevice, makeTeacher, attemptFor, questionsFor,
  isolatedServer, PASSWORD,
} from './harness.mjs';

/** Which law a fixed lesson belongs to - the app's own table, and the bank's. */
const LESSON_LAW = { 1: 'first', 2: 'first', 3: 'second', 4: 'second', 6: 'third', 7: 'third' };

/** A class with one ACTIVE session, and the session PIN the teacher was given. */
async function makeOpenSession(teacher, sessionNo = 1, label = 'Period 1') {
  return makeSession(teacher, sessionNo, label, {
    opens_in: -60_000,
    closes_in: 3_600_000,
  });
}

/**
 * A class with one session, created at any point on the clock.
 *
 * `opens_in`/`closes_in` are milliseconds from now. The expired case is created
 * this way rather than by patching a live window backwards, because a window may
 * not close before it opens - that constraint is asserted separately, and using it
 * to build this fixture would test two things at once.
 */
async function makeSession(teacher, sessionNo, label, { opens_in: opensIn, closes_in: closesIn }) {
  const created = await post('/v1/classes', { display_name: 'Physics 9' }, teacher);
  assert.equal(created.status, 201, created.raw);
  const classId = created.body.class.id;
  const now = Date.now();
  const window = await post(`/v1/classes/${classId}/classroom-sessions`, {
    label,
    content_session_no: sessionNo,
    opens_at: new Date(now + opensIn).toISOString(),
    closes_at: new Date(now + closesIn).toISOString(),
  }, teacher);
  assert.equal(window.status, 201, window.raw);
  return {
    classId,
    classCode: created.body.class.class_code,
    windowId: window.body.classroom_session.id,
    pin: window.body.classroom_session.pin,
    // The lesson this window teaches. The app knows this about itself, which is
    // why it is part of the fixture and why the entry payload carries it.
    sessionNo,
    lawId: LESSON_LAW[sessionNo],
  };
}

function enterPayload(session, learner, overrides = {}) {
  return {
    // The lesson the learner selected in the app - not a number from a board and
    // certainly not a database row id. The PIN has to belong to a session of it.
    content_session_no: session.sessionNo,
    law_id: session.lawId,
    pin: session.pin,
    device_uid: learner.device_uid,
    display_name: learner.display_name,
    grade: learner.grade,
    section: learner.section,
    app_version: '1.1',
    ...overrides,
  };
}

function learner(name = 'Ana Reyes', grade = '9', section = 'St. Lucia', uid = null) {
  let n = 0;
  return {
    display_name: name,
    grade,
    section,
    device_uid: uid ?? `dev-enter-${name.toLowerCase().replace(/[^a-z]/g, '')}-${Date.now()}${n++}`,
  };
}

// ------------------------------------------------------------ the one request

test('one PIN enrols the learner and opens the quiz in a single request', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const me = learner();

  // No roster entry was ever created. No credential exists on this device. The
  // teacher pressed exactly one button: New session.
  const rosterBefore = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(rosterBefore.body.roster.length, 0, 'the fixture pre-registered someone');

  const entered = await post('/v1/assessments/enter', enterPayload(session, me));
  assert.equal(entered.status, 201, entered.raw);

  // The credential AND the grant, together. That is the whole point.
  assert.ok(entered.body.credential, 'no credential was issued');
  assert.ok(entered.body.grant?.grant_token, 'no grant was issued');
  assert.equal(entered.body.enrolled, true);
  assert.equal(entered.body.class_id, session.classId);
  assert.equal(entered.body.created, 1);
  assert.equal(entered.body.grant.single_use, true);
  assert.equal(entered.body.grant.content_session_no, 1);
  assert.equal(entered.body.grant.law_id, 'first');

  // And the learner is now on the teacher's roster, with what they typed.
  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 1, 'the learner did not appear on the roster');
  assert.equal(roster.body.roster[0].display_name, 'Ana Reyes');
  assert.equal(roster.body.roster[0].grade, '9');
  assert.equal(roster.body.roster[0].section, 'St. Lucia');
  assert.equal(roster.body.roster[0].auto_created, 1);
  assert.equal(roster.body.roster[0].active_device_count, 1);

  // The credential really works, which is what makes the quiz reachable.
  const device = { headers: withDevice(entered.body.credential) };
  const submit = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(1),
  }, device);
  assert.equal(submit.body.stored, 1, submit.raw);

  const results = await get(`/v1/classes/${session.classId}/results`, teacher);
  assert.equal(results.body.results.length, 1);
  assert.equal(results.body.results[0].student_name, 'Ana Reyes');
  assert.equal(results.body.results[0].student_grade, '9');
  assert.equal(results.body.results[0].student_section, 'St. Lucia');
});

test('the whole class joins with the same PIN, and the teacher pre-registers nobody', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);

  const names = ['Ana Reyes', 'Bela Ortiz', 'Cleo Diaz', 'Dan Endo'];
  for (const [index, name] of names.entries()) {
    const entered = await post('/v1/assessments/enter', enterPayload(session,
      learner(name, '9', index % 2 === 0 ? 'St. Lucia' : 'Magallanes')));
    assert.equal(entered.status, 201, `${name}: ${entered.raw}`);
    assert.equal(entered.body.created, 1, `${name} did not create a roster entry`);
  }

  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 4);
  // Grade, then section, then name - the order a teacher reads a room in. Sections
  // sort ALPHABETICALLY, which is why Magallanes comes before St. Lucia here.
  assert.deepEqual(
    roster.body.roster.map((r) => `${r.section}/${r.display_name}`),
    ['Magallanes/Bela Ortiz', 'Magallanes/Dan Endo', 'St. Lucia/Ana Reyes', 'St. Lucia/Cleo Diaz'],
    'the roster is not in classroom order',
  );
});

test('a device that already has a credential gets a grant and no second credential', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const me = learner('Second Session', '9', 'St. Lucia', 'dev-second-session');

  const first = await post('/v1/assessments/enter', enterPayload(session, me));
  assert.equal(first.status, 201, first.raw);

  // Second session, same device: the learner must not have to re-enter anything,
  // and the credential they already hold must keep working afterwards.
  const second = await post(`/v1/classes/${session.classId}/classroom-sessions`, {
    label: 'Period 2',
    content_session_no: 2,
    opens_at: new Date(Date.now() - 60_000).toISOString(),
    closes_at: new Date(Date.now() + 3_600_000).toISOString(),
  }, teacher);

  const again = await post('/v1/assessments/enter', enterPayload({
    windowId: second.body.classroom_session.id,
    pin: second.body.classroom_session.pin,
    sessionNo: 2,
    lawId: LESSON_LAW[2],
  }, me), { headers: withDevice(first.body.credential) });
  assert.equal(again.status, 201, again.raw);
  assert.equal(again.body.enrolled, false, 'an enrolled device was enrolled again');
  assert.equal(again.body.credential, null, 'a fresh credential was handed to a bound device');
  assert.equal(again.body.created, 0, 'a second entry created a roster entry');
  assert.ok(again.body.grant.grant_token, 'the second session issued no grant');

  // The FIRST credential still authenticates: it was not rotated out from under
  // the device by opening a quiz.
  const still = await post('/v1/attempts:submit', {
    grant_token: again.body.grant.grant_token,
    attempt: attemptFor(2),
  }, { headers: withDevice(first.body.credential) });
  assert.equal(still.body.stored, 1, still.raw);
});

test('a teacher-pre-created entry is linked rather than duplicated', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const pre = await post(`/v1/classes/${session.classId}/roster`, {
    display_name: 'Bela Ortiz',
    grade: '9',
    section: 'Magallanes',
  }, teacher);

  const entered = await post('/v1/assessments/enter',
    enterPayload(session, learner('Bela Ortiz', '9', 'Magallanes')));
  assert.equal(entered.status, 201, entered.raw);
  assert.equal(entered.body.created, 0, 'the join ignored the pre-created entry');
  assert.equal(entered.body.roster_ref, pre.body.roster_entry.roster_ref);

  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 1, 'the join made a second entry');
});

// ------------------------------------------------------------------ refusals

test('every way the entry can fail is one refusal', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);

  const failures = [
    ['wrong PIN', { pin: '000000' }],
    ['unknown lesson', { content_session_no: 99, law_id: 'third' }],
    ['non-numeric lesson', { content_session_no: 'abc' }],
    ['missing PIN', { pin: '' }],
    ['missing name', { display_name: '' }],
    ['missing device_uid', { device_uid: '' }],
    ['non-string PIN', { pin: 123456 }],
    ['missing everything', {
      content_session_no: '', law_id: '', pin: '', device_uid: '', display_name: '',
    }],
  ];

  let canonical = null;
  for (const [label, override] of failures) {
    const response = await post('/v1/assessments/enter',
      enterPayload(session, learner(`Who ${label}`), override));
    assert.equal(response.status, 403, `${label}: ${response.raw}`);
    assert.equal(codeOf(response), 'AUTHORIZATION_REFUSED', label);
    assert.equal(response.body.error.detail, 'that assessment was not authorized', label);
    if (canonical === null) canonical = response.raw;
    else assert.equal(response.raw, canonical, `${label} differed from the canonical refusal`);
  }

  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 0, 'a refused entry enrolled someone');
});

test('an ended, revoked, closed or not-yet-open session refuses everyone', async () => {
  const teacher = await makeTeacher();

  // REVOKED - the teacher's "End Session".
  //
  // These four are refused with SESSION_NOT_OPEN rather than the uniform refusal,
  // and the difference is not a leak: that code is only ever reached after the
  // submitted PIN has been matched to this lesson's own session, so it is said
  // exclusively to a learner already holding the teacher's code for this lesson.
  // What it does not reveal is anything about a PIN they do not hold - those all
  // get the uniform refusal.
  const revoked = await makeOpenSession(teacher, 1, 'Ended');
  await patch(`/v1/classes/${revoked.classId}/classroom-sessions/${revoked.windowId}`,
    { status: 'revoked' }, teacher);
  const afterRevoke = await post('/v1/assessments/enter', enterPayload(revoked, learner()));
  assert.equal(afterRevoke.status, 403, afterRevoke.raw);
  assert.equal(codeOf(afterRevoke), 'SESSION_NOT_OPEN');
  const revokedRoster = await get(`/v1/classes/${revoked.classId}/roster`, teacher);
  assert.equal(revokedRoster.body.roster.length, 0, 'a revoked session still enrolled someone');

  // CLOSED.
  const closed = await makeOpenSession(teacher, 1, 'Closed');
  await patch(`/v1/classes/${closed.classId}/classroom-sessions/${closed.windowId}`,
    { status: 'closed' }, teacher);
  const afterClose = await post('/v1/assessments/enter', enterPayload(closed, learner()));
  assert.equal(afterClose.status, 403);
  assert.equal(codeOf(afterClose), 'SESSION_NOT_OPEN');

  // EXPIRED by its own clock: the window is still 'active', but it closed an hour
  // ago. This is the case a status flag alone would wave through, and it is what a
  // forgotten lesson looks like the next morning.
  const expired = await makeSession(teacher, 1, 'Expired', {
    opens_in: -7_200_000,
    closes_in: -3_600_000,
  });
  const afterExpiry = await post('/v1/assessments/enter', enterPayload(expired, learner()));
  assert.equal(afterExpiry.status, 403, 'an expired window accepted an entry');
  assert.equal(codeOf(afterExpiry), 'SESSION_NOT_OPEN');

  // NOT YET OPEN.
  const future = await makeSession(teacher, 1, 'Later', {
    opens_in: 3_600_000,
    closes_in: 7_200_000,
  });
  const tooEarly = await post('/v1/assessments/enter', enterPayload(future, learner()));
  assert.equal(tooEarly.status, 403, 'a window that has not opened accepted an entry');

  // And a live one still works, so the checks above are refusing for their own
  // reasons and not because the fixture is broken.
  const live = await makeOpenSession(teacher, 1, 'Live');
  assert.equal((await post('/v1/assessments/enter', enterPayload(live, learner()))).status, 201);
});

test('a live grant stops working the moment its session ends', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const me = learner();

  const entered = await post('/v1/assessments/enter', enterPayload(session, me));
  const device = { headers: withDevice(entered.body.credential) };

  // The learner was authorised while the room was open. Ending it must stop the
  // submission - the grant token is still syntactically valid, and must still be
  // refused.
  await patch(`/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { status: 'revoked' }, teacher);

  const late = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(1),
  }, device);
  assert.equal(late.status, 403, late.raw);
  assert.equal(codeOf(late), 'GRANT_NOT_USABLE');

  const results = await get(`/v1/classes/${session.classId}/results`, teacher);
  assert.equal(results.body.results.length, 0, 'an ended session accepted a submission');
});

test('the timer can be moved, but only forwards and never on a revoked session', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);

  const later = new Date(Date.now() + 7_200_000).toISOString();
  const moved = await patch(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { closes_at: later }, teacher,
  );
  assert.equal(moved.status, 200, moved.raw);
  assert.equal(new Date(moved.body.classroom_session.closes_at).getTime(),
    new Date(later).getTime());

  // Backwards is refused by the table's own window-ordered constraint, and
  // answered as the 422 it is rather than as a 500 the dashboard cannot use.
  const backwards = await patch(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { closes_at: new Date(Date.now() - 3_600_000).toISOString() }, teacher,
  );
  assert.equal(backwards.status, 422, `the close time could be set before the open: ${backwards.raw}`);
  assert.equal(codeOf(backwards), 'INVALID_STATUS');

  await patch(`/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { status: 'revoked' }, teacher);
  const afterEnd = await patch(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { closes_at: later }, teacher,
  );
  assert.equal(afterEnd.status, 422, 'a revoked session could be re-timed');
});

test('a device already in another class is told, not silently moved', async () => {
  const teacher = await makeTeacher();
  const first = await makeOpenSession(teacher, 1, 'Period 1');
  const second = await makeOpenSession(teacher, 1, 'Period 1 again');
  const me = learner();

  const enrolled = await post('/v1/assessments/enter', enterPayload(first, me));
  assert.equal(enrolled.status, 201, enrolled.raw);

  const moved = await post('/v1/assessments/enter', enterPayload(second, me));
  assert.equal(moved.status, 403, moved.raw);
  assert.equal(codeOf(moved), 'ENROLLMENT_DEVICE_BOUND');
  assert.ok(!moved.raw.includes(second.classCode), 'the refusal leaked a class code');

  // The first enrollment is untouched by the refused attempt.
  const roster = await get(`/v1/classes/${first.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 1);
  assert.equal(roster.body.roster[0].active_device_count, 1);
});

test('one teacher cannot end another teacher\'s session, or enter it by name', async () => {
  const mine = await makeTeacher();
  const theirs = await makeTeacher();
  const session = await makeOpenSession(theirs);

  const patchAttempt = await patch(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { status: 'revoked' }, mine,
  );
  assert.equal(patchAttempt.status, 404, 'another teacher could end this session');
  assert.equal(codeOf(patchAttempt), 'NOT_FOUND');

  const readAttempt = await get(
    `/v1/classes/${session.classId}/classroom-sessions`, mine,
  );
  assert.equal(readAttempt.status, 404);

  // And the PIN itself does not reveal anything about the owner: a known session id
  // with a guessed PIN is the same refusal as an unknown one.
  const guess = await post('/v1/assessments/enter',
    enterPayload(session, learner('Stranger'), { pin: '000000' }));
  assert.equal(guess.status, 403, 'a known session id and a wrong PIN was not refused');
  const strangerRoster = await get(`/v1/classes/${session.classId}/roster`, theirs);
  assert.equal(strangerRoster.body.roster.length, 0, 'a failed entry still enrolled someone');
});

// -------------------------------------------------------------------- throttles

test('a device is throttled on wrong PINs, and a correct PIN is refused while blocked', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  // ONE device for every call here: the throttle is per device, so a fixture that
  // minted a new uid per guess would be testing nothing.
  const me = learner('Throttle Tester', '9', 'St. Lucia', 'dev-throttle-one');

  // The same threshold the enrolled path uses: PIN_ATTEMPTS, ten by default.
  for (let i = 0; i < 10; i += 1) {
    const wrong = await post('/v1/assessments/enter',
      enterPayload(session, me, { pin: '999999' }));
    assert.equal(wrong.status, 403, `guess ${i + 1}: ${wrong.raw}`);
  }

  const blocked = await post('/v1/assessments/enter', enterPayload(session, me));
  assert.equal(blocked.status, 429, blocked.raw);
  assert.equal(codeOf(blocked), 'PIN_ATTEMPTS_BLOCKED');

  // Blocking exists to make guessing expensive, not to punish the right answer for
  // ever: the CORRECT PIN is refused while the block holds, and that is the point.
  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 0);

  // A different device is unaffected - the block is per device, not per class.
  const other = await post('/v1/assessments/enter', enterPayload(session, learner()));
  assert.equal(other.status, 201, other.raw);
});

test('a successful entry clears that device\'s throttle', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const me = learner('Clear Tester', '9', 'St. Lucia', 'dev-throttle-clear');

  for (let i = 0; i < 3; i += 1) {
    await post('/v1/assessments/enter', enterPayload(session, me, { pin: '999999' }));
  }
  const good = await post('/v1/assessments/enter', enterPayload(session, me));
  assert.equal(good.status, 201, good.raw);

  // And the counter is gone: three more wrong guesses and a correct PIN still work.
  for (let i = 0; i < 3; i += 1) {
    await post('/v1/assessments/enter', enterPayload(session, me, { pin: '999999' }));
  }
  const again = await post('/v1/assessments/enter', enterPayload(session, me));
  assert.equal(again.status, 201, again.raw);
});

// -------------------------------------------------------------------- retries

test('a retried entry is idempotent: one student, one roster entry, one result', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const me = learner();

  // The lost-response case: the learner pressed the button, the answer never
  // arrived, and they press it again. Five times.
  const answers = [];
  for (let i = 0; i < 5; i += 1) {
    answers.push(await post('/v1/assessments/enter', enterPayload(session, me)));
  }
  for (const [index, response] of answers.entries()) {
    assert.equal(response.status, 201, `retry ${index}: ${response.raw}`);
  }
  const studentIds = new Set(answers.map((r) => r.body.grant.student_id));
  assert.equal(studentIds.size, 1, 'a retry created a second student');
  assert.equal(answers[0].body.created, 1);
  for (const response of answers.slice(1)) {
    assert.equal(response.body.created, 0, 'a retry claimed a new roster entry');
  }

  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 1, 'a retry made a second roster entry');

  // And the attempt is idempotent too: the same attempt id twice is one record.
  const latest = answers[answers.length - 1];
  const device = { headers: withDevice(latest.body.credential) };
  const attempt = attemptFor(1);
  const first = await post('/v1/attempts:submit', {
    grant_token: latest.body.grant.grant_token,
    attempt,
  }, device);
  assert.equal(first.body.stored, 1, first.raw);
  const second = await post('/v1/attempts:submit', {
    grant_token: latest.body.grant.grant_token,
    attempt,
  }, device);
  assert.equal(second.body.duplicates, 1, second.raw);

  const results = await get(`/v1/classes/${session.classId}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'the duplicate produced a second result');
});

test('a released device re-enters with its own history', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const me = learner();

  const entered = await post('/v1/assessments/enter', enterPayload(session, me));
  const device = { headers: withDevice(entered.body.credential) };
  const submitted = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(1),
  }, device);
  assert.equal(submitted.body.stored, 1);

  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  const released = await post(
    `/v1/classes/${session.classId}/roster/${roster.body.roster[0].id}/release-device`,
    {}, teacher,
  );
  assert.equal(released.status, 200);

  // The same phone, the same PIN, and the attempt it already made is still there.
  const again = await post('/v1/assessments/enter', enterPayload(session, me));
  assert.equal(again.status, 201, again.raw);
  assert.equal(again.body.grant.student_id, entered.body.grant.student_id,
    'the release orphaned the student');

  const results = await get(`/v1/classes/${session.classId}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'the re-entry detached the learner');
});

// ---------------------------------------------------------- scoring integrity

test('the score is still recomputed from the bank, never taken from the learner', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher);
  const entered = await post('/v1/assessments/enter', enterPayload(session, learner()));
  const device = { headers: withDevice(entered.body.credential) };

  const inflated = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(1, {
      wrong: questionsFor(1).length,
      claims: { correct: 10, total: 10, pct: 100, perfect: 1 },
    }),
  }, device);
  assert.equal(inflated.body.results[0].code, 'CLAIMS_DISAGREE', inflated.raw);

  const results = await get(`/v1/classes/${session.classId}/results`, teacher);
  assert.equal(results.body.results.length, 0, 'a rejected claim reached the dashboard');
});

test('the grant is single use, and it is scoped to its own lesson', async () => {
  const teacher = await makeTeacher();
  const session = await makeOpenSession(teacher, 2, 'Second Law');
  const entered = await post('/v1/assessments/enter', enterPayload(session, learner()));
  const device = { headers: withDevice(entered.body.credential) };

  assert.equal(entered.body.grant.content_session_no, 2);
  assert.equal(entered.body.grant.law_id, 'first');

  const spent = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(1),
  }, device);
  assert.equal(spent.status, 422, spent.raw);
  assert.equal(codeOf(spent), 'GRANT_SCOPE_MISMATCH');

  const good = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(2),
  }, device);
  assert.equal(good.body.stored, 1, good.raw);

  const reuse = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(2, { attemptId: 'a-different-attempt-for-the-same-lesson' }),
  }, device);
  assert.equal(reuse.status, 403, 'a spent grant was used twice');
  assert.equal(codeOf(reuse), 'GRANT_NOT_USABLE');
});

// ----------------------------------------------------------------- rate limits

test('the entry route is rate limited on the authorization budget', async () => {
  // A BUDGET OF THREE, on its own server.
  //
  // The deployed default is 60 attempts per 60 seconds, and asserting that by
  // firing 80 requests and waiting for the window to fill makes the test about
  // the machine's speed rather than about the guard: each entry does real work,
  // so on a loaded runner the sixtieth attempt lands after the window has rolled
  // over and the counter starts again at one - the guard is working, and the
  // test fails anyway. A small budget and a long window say the same thing in
  // three requests, at any speed.
  //
  // Every call below is dispatched on THIS server. `post()` from the harness
  // always reaches the shared Worker, which has the default budget of 60 - so a
  // test that configures a budget and then calls `post()` is asserting about a
  // server it is not talking to.
  const server = await isolatedServer({
    AUTHORIZE_RATE_LIMIT: '3',
    RATE_LIMIT_WINDOW: '3600',
  });
  const call = (path, { body, ip = '203.0.113.91', headers = {} } = {}) => server.dispatch(path, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'CF-Connecting-IP': ip,
      ...headers,
    },
    body: JSON.stringify(body ?? {}),
  });
  const read = async (response) => {
    const raw = await response.text();
    return {
      status: response.status,
      retry_after: response.headers.get('Retry-After'),
      body: raw === '' ? null : JSON.parse(raw),
    };
  };

  try {
    const email = `budget.${Date.now().toString(36)}@school.test`;
    const registered = await read(await call('/v1/teacher/register', {
      body: { email, display_name: 'Budget Teacher', password: PASSWORD },
    }));
    assert.equal(registered.status, 201, JSON.stringify(registered.body));
    const signedIn = await read(await call('/v1/teacher/login', {
      body: { email, password: PASSWORD },
    }));
    const token = signedIn.body.access_token;
    const auth = { Authorization: `Bearer ${token}` };

    const klass = await read(await call('/v1/classes', {
      body: { display_name: 'Budget class' }, headers: auth, ip: '203.0.113.50',
    }));
    assert.equal(klass.status, 201, JSON.stringify(klass.body));
    const classId = klass.body.class.id;
    const window = await read(await call(`/v1/classes/${classId}/classroom-sessions`, {
      body: {
        label: 'Period 1',
        content_session_no: 1,
        opens_at: new Date(Date.now() - 60_000).toISOString(),
        closes_at: new Date(Date.now() + 3_600_000).toISOString(),
      },
      headers: auth,
      ip: '203.0.113.50',
    }));
    const pin = window.body.classroom_session.pin;

    const guess = async (ip) => read(await call('/v1/assessments/enter', {
      body: {
        content_session_no: 1,
        law_id: 'first',
        pin: '000000',
        device_uid: `dev-budget-${ip}-${Math.random().toString(36).slice(2, 8)}`,
        display_name: 'Ana Reyes',
        grade: '9',
        section: 'St. Lucia',
        app_version: '1.1',
      },
      ip,
    }));
    // The PIN is real and open, so entry itself still works at this budget - the
    // guard is about guessing, not about locking the class out of its own room.
    const right = await read(await call('/v1/assessments/enter', {
      body: {
        content_session_no: 1,
        law_id: 'first',
        pin,
        device_uid: 'dev-budget-right',
        display_name: 'Ana Reyes',
        grade: '9',
        section: 'St. Lucia',
        app_version: '1.1',
      },
      ip: '203.0.113.51',
    }));
    assert.equal(right.status, 201, JSON.stringify(right.body));

    const codes = [];
    let limited = null;
    for (let i = 0; i < 6; i += 1) {
      const response = await guess('203.0.113.91');
      codes.push(response.status);
      if (response.status === 429) { limited = response; break; }
    }
    assert.ok(limited !== null,
      `the entry route was never rate limited (statuses: ${codes.join(', ')})`);
    assert.equal(limited.body.error.code, 'RATE_LIMITED');
    // 429 is only actionable with a Retry-After, and it is whole seconds.
    assert.ok(Number(limited.retry_after) >= 1,
      `Retry-After was ${JSON.stringify(limited.retry_after)}`);

    // A different caller is untouched: the budget is per caller, so one learner
    // hammering the route cannot lock every other phone in the room out.
    const other = await guess('203.0.113.92');
    assert.notEqual(other.status, 429, 'a second caller was caught by the first one');

    // And a refusal here is still just a refusal: the limit says nothing about
    // how close a guesser is, and it is the same uniform 429 for everyone.
    const last = await guess('203.0.113.91');
    assert.equal(last.status, 429);
    assert.equal(last.body.error.code, 'RATE_LIMITED');
    assert.ok(!JSON.stringify(last.body).includes(pin),
      'the refusal revealed the PIN it was refusing to check');
  } finally {
    await server.dispose();
  }
});