/**
 * THE PHONE FAILURE, REPRODUCED.
 *
 * A teacher opened a session for lesson 3, wrote "Session 3" and a PIN on the
 * board, and a student typing exactly that was told the PIN was not accepted. Two
 * independent causes, either of which alone was fatal:
 *
 *   1. THE NUMBER. The dashboard displays `content_session_no` - the lesson number
 *      on the worksheet. The entry route looked that value up as a classroom_sessions
 *      ROW ID. The two schemes are unrelated, so "3" was resolved against whatever
 *      row happened to be third. Every assertion in this file that is about a
 *      session number is about closing that gap.
 *
 *   2. THE LESSON. Even with the right window, a client that demanded a grant for
 *      the lesson it was already showing refused a PIN for the lesson the teacher
 *      was actually teaching. A student on Session 1 could never enter Session 3,
 *      which is precisely the situation a teacher creates when they move a class on.
 *
 * The second half of the file covers the PIN lifecycle: a teacher must be able to
 * read back the PIN of a session that is still open, and must not be able to read -
 * or serve - the PIN of one that is not.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, patch, codeOf, withDevice, makeTeacher, attemptFor,
} from './harness.mjs';

const HOUR = 3_600_000;

/** A class with one open session, and everything the teacher was shown. */
async function makeSession(teacher, sessionNo, label = 'Period') {
  const created = await post('/v1/classes', { display_name: 'Physics 9' }, teacher);
  assert.equal(created.status, 201, created.raw);
  const classId = created.body.class.id;
  const window = await post(`/v1/classes/${classId}/classroom-sessions`, {
    label,
    content_session_no: sessionNo,
    opens_at: new Date(Date.now() - 60_000).toISOString(),
    closes_at: new Date(Date.now() + HOUR).toISOString(),
  }, teacher);
  assert.equal(window.status, 201, window.raw);
  return {
    classId,
    classCode: created.body.class.class_code,
    windowId: window.body.classroom_session.id,
    pin: window.body.classroom_session.pin,
    sessionNo,
  };
}

/**
 * The law a fixed lesson belongs to.
 *
 * The same table `assessment_sessions` holds, and the same map the app uses when
 * it names the lesson the learner selected. A number alone is not a lesson: the
 * lesson is (law, session number), and the bank decides the pairing.
 */
const LESSON_LAW = { 1: 'first', 2: 'first', 3: 'second', 4: 'second', 6: 'third', 7: 'third' };

/**
 * What the APP sends when the learner picks a lesson and types a PIN: the lesson
 * it is already on, and the PIN. No session number field, no window id - the app
 * knows its own lesson and asks about that.
 */
function enterPayload(session, overrides = {}) {
  return {
    content_session_no: session.sessionNo,
    law_id: LESSON_LAW[session.sessionNo],
    pin: session.pin,
    device_uid: `dev-sess-${session.windowId}-${Math.random().toString(36).slice(2, 8)}`,
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
    app_version: '1.1',
    ...overrides,
  };
}

// ------------------------------------------- 1. the number on the board works

test('the session number on the board opens the session, not the row of that number', async () => {
  const teacher = await makeTeacher();

  // An older session that occupies the low row ids, exactly as on the live class
  // where lesson 1 was row 3 and lesson 3 was row 70. It is ended, so it can only
  // ever be the wrong answer.
  const stale = await post('/v1/classes', { display_name: 'Older class' }, teacher);
  const staleClassId = stale.body.class.id;
  const staleWindow = await post(`/v1/classes/${staleClassId}/classroom-sessions`, {
    label: 'First Law Session 1',
    content_session_no: 1,
    opens_at: new Date(Date.now() - HOUR).toISOString(),
    closes_at: new Date(Date.now() + HOUR).toISOString(),
  }, teacher);
  await patch(
    `/v1/classes/${staleClassId}/classroom-sessions/${staleWindow.body.classroom_session.id}`,
    { status: 'revoked' }, teacher,
  );

  // Now the lesson the teacher is actually teaching.
  const live = await makeSession(teacher, 3, 'First law');
  assert.notEqual(live.windowId, live.sessionNo,
    'the fixture must not accidentally have row id == session number');

  // What the student types: the number from the board, and the PIN from the board.
  const entered = await post('/v1/assessments/enter', enterPayload(live));
  assert.equal(entered.status, 201, entered.raw);
  assert.equal(entered.body.grant.content_session_no, 3);
  assert.equal(entered.body.class_id, live.classId);
  assert.ok(entered.body.credential);

  // The roster is the live class, not the stale one.
  const roster = await get(`/v1/classes/${live.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 1);
  const staleRoster = await get(`/v1/classes/${staleClassId}/roster`, teacher);
  assert.equal(staleRoster.body.roster.length, 0, 'the ended session enrolled the student');
});

test('a window row id is not a lesson, and is refused exactly like a wrong PIN', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Row id');

  // The field this route shipped with named a window by its DATABASE ROW. That is
  // what made a correct PIN fail on the live class, so it is no longer read as a
  // lesson at all: a number that is not a lesson in the bank is not a lesson, and
  // the answer is the same refusal a wrong PIN gets. No state is entered, no
  // roster moves, and nothing about the row is revealed.
  const entered = await post('/v1/assessments/enter', {
    classroom_session_id: String(session.windowId),
    pin: session.pin,
    device_uid: 'dev-row-id-caller',
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
    app_version: '1.1',
  });
  assert.equal(entered.status, 403, entered.raw);
  assert.equal(codeOf(entered), 'AUTHORIZATION_REFUSED');

  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 0, 'a row id enrolled the student');
});

test('the same PIN on two classes is told apart by the PIN itself', async () => {
  const teacher = await makeTeacher();
  // Two classes, both teaching session 1, both open - the normal state of a
  // teacher with two periods. "1" alone cannot say which; the PIN can.
  const first = await makeSession(teacher, 1, 'Period A');
  const second = await makeSession(teacher, 1, 'Period B');

  const intoFirst = await post('/v1/assessments/enter', enterPayload(first, {
    device_uid: 'dev-ambiguous-a',
  }));
  assert.equal(intoFirst.status, 201, intoFirst.raw);
  assert.equal(intoFirst.body.class_id, first.classId);

  const intoSecond = await post('/v1/assessments/enter', enterPayload(second, {
    device_uid: 'dev-ambiguous-b',
  }));
  assert.equal(intoSecond.status, 201, intoSecond.raw);
  assert.equal(intoSecond.body.class_id, second.classId,
    "the PIN from the other class's board opened this one");

  // The PIN, not the number, is what says WHICH session. A student holding the
  // first class's PIN and typing "1" is entering the first class - which is right:
  // the board they are reading carries that class's PIN, and the number is the
  // same on both boards. What must never happen is the PIN being accepted for the
  // session it was not issued for, so the second class's roster must not move.
  const beforeCross = await get(`/v1/classes/${second.classId}/roster`, teacher);
  const crossed = await post('/v1/assessments/enter', {
    ...enterPayload(second, { device_uid: 'dev-ambiguous-c' }),
    pin: first.pin,
  });
  assert.equal(crossed.status, 201, crossed.raw);
  assert.equal(crossed.body.class_id, first.classId,
    'the PIN was accepted for the session that did not issue it');
  const afterCross = await get(`/v1/classes/${second.classId}/roster`, teacher);
  assert.equal(afterCross.body.roster.length, beforeCross.body.roster.length,
    'the PIN opened the other class as well');
});

test('a wrong PIN for a live session number is still throttled per device', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Guessed');
  const one = { device_uid: 'dev-throttle-by-number' };

  for (let i = 0; i < 10; i += 1) {
    const wrong = await post('/v1/assessments/enter',
      enterPayload(session, { ...one, pin: '000000' }));
    assert.equal(wrong.status, 403, `guess ${i + 1}: ${wrong.raw}`);
  }
  // The correct PIN is now refused while the block holds: counting a wrong PIN has
  // to reach the window the student was aiming at, or guessing is free.
  const blocked = await post('/v1/assessments/enter',
    enterPayload(session, { ...one, pin: session.pin }));
  assert.equal(blocked.status, 429, blocked.raw);
  assert.equal(codeOf(blocked), 'PIN_ATTEMPTS_BLOCKED');

  // A different device is untouched.
  const other = await post('/v1/assessments/enter', enterPayload(session));
  assert.equal(other.status, 201, other.raw);

  // And a session number nobody has open costs nothing to name, and still refuses.
  const nowhere = await post('/v1/assessments/enter', {
    session_no: '8', pin: '000000', device_uid: 'dev-nowhere',
    display_name: 'Ana Reyes', grade: '9', section: 'St. Lucia', app_version: '1.1',
  });
  assert.equal(nowhere.status, 403);
  assert.equal(codeOf(nowhere), 'AUTHORIZATION_REFUSED');
});

test('an ended session of the selected lesson says so, and admits nobody', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 2, 'Ends early');
  await patch(`/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { status: 'revoked' }, teacher);

  // The learner selected lesson 2 and holds that lesson's own PIN. What they are
  // told is the truth about something they already hold - that the session is shut
  // - and never anything about a PIN they do not.
  const byLesson = await post('/v1/assessments/enter', enterPayload(session));
  assert.equal(byLesson.status, 403, byLesson.raw);
  assert.equal(codeOf(byLesson), 'SESSION_NOT_OPEN');

  // An expired window says the same thing, without anybody having revoked it.
  const expired = await post(`/v1/classes/${session.classId}/classroom-sessions`, {
    label: 'Last period',
    content_session_no: 2,
    opens_at: new Date(Date.now() - 2 * HOUR).toISOString(),
    closes_at: new Date(Date.now() - HOUR).toISOString(),
  }, teacher);
  const expiredEntry = await post('/v1/assessments/enter',
    enterPayload(session, { pin: expired.body.classroom_session.pin }));
  assert.equal(expiredEntry.status, 403, expiredEntry.raw);
  assert.equal(codeOf(expiredEntry), 'SESSION_NOT_OPEN');

  const roster = await get(`/v1/classes/${session.classId}/roster`, teacher);
  assert.equal(roster.body.roster.length, 0);
});

test('a real PIN for another lesson is refused, and the learner is not moved to it', async () => {
  const teacher = await makeTeacher();
  const lessonOne = await makeSession(teacher, 1, 'First law, first session');
  const lessonThree = await makeSession(teacher, 3, 'Second law');

  // The learner selected lesson 1 and typed the PIN written on the board for
  // lesson 3. The PIN is real, the session is open, and it is for a lesson this
  // learner is NOT on - so the app must say so and stay where it is.
  const wrongLesson = await post('/v1/assessments/enter',
    enterPayload(lessonOne, { pin: lessonThree.pin }));
  assert.equal(wrongLesson.status, 403, wrongLesson.raw);
  assert.equal(codeOf(wrongLesson), 'PIN_OTHER_LESSON');
  assert.equal(wrongLesson.body.class_id, undefined,
    'a lesson switch leaked into the response');

  // No state was entered anywhere: neither class's roster moved.
  const one = await get(`/v1/classes/${lessonOne.classId}/roster`, teacher);
  const three = await get(`/v1/classes/${lessonThree.classId}/roster`, teacher);
  assert.equal(one.body.roster.length, 0);
  assert.equal(three.body.roster.length, 0);

  // The same learner, now on the lesson the PIN belongs to, gets in.
  const rightLesson = await post('/v1/assessments/enter',
    enterPayload(lessonThree, { pin: lessonThree.pin }));
  assert.equal(rightLesson.status, 201, rightLesson.raw);
  assert.equal(rightLesson.body.grant.content_session_no, 3);
  assert.equal(rightLesson.body.grant.law_id, 'second');
});

test('a wrong PIN is one answer, whether or not anything is open', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Uniformity');
  const blank = (pin, overrides = {}) => post('/v1/assessments/enter', enterPayload(session, {
    pin, device_uid: `dev-uniform-${Math.random().toString(36).slice(2, 8)}`, ...overrides,
  }));

  // A PIN that matches nothing, and a lesson number nobody has open, are answered
  // identically - the shape of the refusal is what a guesser reads, so there is
  // only ever one of them.
  const wrong = await blank('000000');
  assert.equal(wrong.status, 403);
  assert.equal(codeOf(wrong), 'AUTHORIZATION_REFUSED');

  // A lesson number outside the approved set. Every one of the eight
  // lessons can be open now, so "a lesson nobody has" is a lesson that does
  // not exist.
  const nowhere = await post('/v1/assessments/enter', enterPayload(session, {
    content_session_no: 9, law_id: 'third', pin: session.pin,
  }));
  assert.equal(nowhere.status, 403);
  assert.equal(codeOf(nowhere), 'AUTHORIZATION_REFUSED');

  // A lesson that does exist but whose law the bank disagrees with is not a lesson
  // either - the client does not get to relabel a lesson.
  const relabelled = await post('/v1/assessments/enter', enterPayload(session, {
    law_id: 'second', pin: session.pin,
  }));
  assert.equal(relabelled.status, 403);
  assert.equal(codeOf(relabelled), 'AUTHORIZATION_REFUSED');

  // And the right PIN still works afterwards, so nothing above was a side effect
  // of the throttling the wrong guesses above cost.
  const right = await blank(session.pin, { device_uid: 'dev-uniform-final' });
  assert.equal(right.status, 201, right.raw);
});

test('a grant from the session the PIN named is spendable against that session only', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 3, 'Session 3');
  const entered = await post('/v1/assessments/enter', enterPayload(session));
  const device = withDevice(entered.body.credential);

  assert.equal(entered.body.grant.content_session_no, 3);
  assert.equal(entered.body.grant.law_id, 'second', 'session 3 is the second law');

  const wrong = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(1),
  }, { headers: device });
  assert.notEqual(wrong.status, 201, 'a session 3 grant opened session 1');
  const right = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(3),
  }, { headers: device });
  assert.equal(right.body.stored, 1, right.raw);

  const results = await get(`/v1/classes/${session.classId}/results`, teacher);
  assert.equal(results.body.results[0].session_no, 3);
  assert.equal(results.body.results[0].student_name, 'Ana Reyes');
});

// ------------------------------------------------- 2. the PIN a teacher can read

test('an open session shows its PIN again, and stops when the session ends', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Readable');

  const listed = await get(`/v1/classes/${session.classId}/classroom-sessions`, teacher);
  const row = listed.body.classroom_sessions.find((w) => w.id === session.windowId);
  assert.equal(row.pin_active, session.pin, 'the teacher cannot read back a live PIN');
  assert.ok(row.pin_active_until, 'the teacher is not told how long the PIN is good');

  // Ending it takes the PIN away in the same action.
  const ended = await patch(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { status: 'revoked' }, teacher,
  );
  assert.equal(ended.status, 200, ended.raw);
  assert.equal(ended.body.classroom_session.pin_active, null,
    'an ended session still displays its PIN');

  const after = await get(`/v1/classes/${session.classId}/classroom-sessions`, teacher);
  const gone = after.body.classroom_sessions.find((w) => w.id === session.windowId);
  assert.equal(gone.pin_active, null, 'the PIN came back on a later read');

  // And it really does not work any more.
  const refused = await post('/v1/assessments/enter', enterPayload(session));
  assert.equal(refused.status, 403, refused.raw);
});

test('an expired session stops showing its PIN, even though its status is still active', async () => {
  const teacher = await makeTeacher();
  const created = await post('/v1/classes', { display_name: 'Forgotten lesson' }, teacher);
  const classId = created.body.class.id;
  const window = await post(`/v1/classes/${classId}/classroom-sessions`, {
    label: 'Yesterday',
    content_session_no: 1,
    opens_at: new Date(Date.now() - 2 * HOUR).toISOString(),
    closes_at: new Date(Date.now() - HOUR).toISOString(),
  }, teacher);
  const pin = window.body.classroom_session.pin;

  const listed = await get(`/v1/classes/${classId}/classroom-sessions`, teacher);
  const row = listed.body.classroom_sessions[0];
  assert.equal(row.effective_status, 'expired');
  assert.equal(row.pin_active, null, 'a PIN for a lesson that ended is still displayed');

  const refused = await post('/v1/assessments/enter', {
    session_no: '1', pin, device_uid: 'dev-expired-pin', display_name: 'Ana Reyes',
    grade: '9', section: 'St. Lucia', app_version: '1.1',
  });
  assert.equal(refused.status, 403);
});

test('a PIN belongs to one session and is never shown on another', async () => {
  const teacher = await makeTeacher();
  const first = await makeSession(teacher, 1, 'Period A');
  const second = await makeSession(teacher, 2, 'Period B');

  const listed = await get(`/v1/classes/${first.classId}/classroom-sessions`, teacher);
  const row = listed.body.classroom_sessions[0];
  assert.equal(row.pin_active, first.pin);
  assert.notEqual(row.pin_active, second.pin);

  // The PIN of a class the teacher does not own is not reachable at all.
  const otherTeacher = await makeTeacher();
  const stolen = await get(
    `/v1/classes/${first.classId}/classroom-sessions`, otherTeacher,
  );
  assert.equal(stolen.status, 404);
});

test('rotating replaces the PIN everywhere at once', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Rotate me');

  const rotated = await post(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}/rotate-pin`,
    {}, teacher,
  );
  assert.equal(rotated.status, 200, rotated.raw);
  // The rotate route answers with the PIN at the top level - a teacher asking to
  // replace a secret is being handed it back deliberately, not discovering it.
  const fresh = rotated.body.pin;
  assert.ok(fresh && fresh !== session.pin, 'rotation returned the same PIN');

  // The table shows the new one, not the old.
  const listed = await get(`/v1/classes/${session.classId}/classroom-sessions`, teacher);
  assert.equal(listed.body.classroom_sessions[0].pin_active, fresh);

  // The old PIN is refused immediately, and the new one is accepted - on the same
  // open session, so this is the ordinary "the PIN leaked" case.
  const old = await post('/v1/assessments/enter', enterPayload(session, {
    device_uid: 'dev-after-rotate-old',
  }));
  assert.equal(old.status, 403, 'the old PIN still opens the session');

  const now = await post('/v1/assessments/enter', {
    ...enterPayload(session, { device_uid: 'dev-after-rotate-new' }),
    pin: fresh,
  });
  assert.equal(now.status, 201, now.raw);
});

test('a grant minted under the old PIN dies with it', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Rotate after entry');
  const entered = await post('/v1/assessments/enter', enterPayload(session));
  const device = { headers: withDevice(entered.body.credential) };
  assert.equal(entered.status, 201);

  await post(`/v1/classes/${session.classId}/classroom-sessions/${session.windowId}/rotate-pin`,
    {}, teacher);

  const late = await post('/v1/attempts:submit', {
    grant_token: entered.body.grant.grant_token,
    attempt: attemptFor(1),
  }, device);
  assert.equal(late.status, 403, late.raw);
  assert.equal(codeOf(late), 'GRANT_NOT_USABLE');
});

test('extending the timer keeps the PIN, and re-timing cannot resurrect an ended one', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Longer lesson');

  const moved = await patch(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { closes_at: new Date(Date.now() + 3 * HOUR).toISOString() }, teacher,
  );
  assert.equal(moved.status, 200, moved.raw);
  assert.equal(moved.body.classroom_session.pin_active, session.pin,
    'extending the timer threw the PIN away');

  await patch(`/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { status: 'closed' }, teacher);
  const after = await patch(
    `/v1/classes/${session.classId}/classroom-sessions/${session.windowId}`,
    { closes_at: new Date(Date.now() + 5 * HOUR).toISOString() }, teacher,
  );
  // A closed window may still be re-timed, but the PIN does not come back with it:
  // the session is not open, so there is nothing to authorize.
  assert.ok(after.status === 200 || after.status === 422, after.raw);
  if (after.status === 200) {
    assert.equal(after.body.classroom_session.pin_active, null);
  }
});

test('no PIN is ever returned to a student, on any route', async () => {
  const teacher = await makeTeacher();
  const session = await makeSession(teacher, 1, 'Quiet');
  const entered = await post('/v1/assessments/enter', enterPayload(session));
  assert.equal(entered.status, 201, entered.raw);

  // The entry response describes the enrolment and the grant, and nothing else.
  const serialised = JSON.stringify(entered.body);
  assert.equal(serialised.includes(session.pin), false,
    'the entry response echoed the PIN back to the student');

  // And a refused attempt reveals nothing either.
  const refused = await post('/v1/assessments/enter', {
    ...enterPayload(session),
    device_uid: 'dev-quiet-2',
    pin: '000000',
  });
  assert.equal(refused.raw.includes(session.pin), false);
  assert.equal(refused.raw.includes('pin_hash'), false);
  assert.equal(refused.raw.includes('pin_current'), false);
});