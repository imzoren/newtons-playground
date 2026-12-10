/**
 * Self-enrollment: a learner joins a class with a CLASS PIN and their own profile.
 *
 * The property under test throughout is that the teacher does nothing. Every test
 * here creates a class, writes down the one PIN it hands back, and then plays the
 * part of a student who types their name, section and grade and presses Join. No
 * fixture in this file ever presses "New student".
 *
 * ## Why the refusal test is shaped the way it is
 *
 * Every failure that is not about the CALLER's own state returns one identical
 * answer - ENROLLMENT_REFUSED, `enrollment was refused`, byte-for-byte the same -
 * for the same reason `/v1/enroll/link` does: a caller who could tell "wrong PIN"
 * from "no such class" could walk class codes by error message, and a class code
 * is printed on a whiteboard.
 *
 * ENROLLMENT_DEVICE_BOUND is the one deliberate exception and it has its own test.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, patch, del, codeOf, makeTeacher, enrollStudent, withDevice,
  makeWindow, authorizeStudent, attemptFor, server,
} from './harness.mjs';
import { sql } from './server.mjs';

/** A class with the enrollment PIN the teacher was handed at creation. */
async function makeJoinableClass(teacher, displayName = 'Physics 9') {
  const created = await post('/v1/classes', { display_name: displayName }, teacher);
  assert.equal(created.status, 201, created.raw);
  return {
    id: created.body.class.id,
    code: created.body.class.class_code,
    pin: created.body.enrollment_pin,
  };
}

/** What the app sends: the saved profile plus the PIN typed on the board. */
function joinPayload(klass, profile, overrides = {}) {
  return {
    class_code: klass.code,
    pin: klass.pin,
    device_uid: profile.device_uid,
    display_name: profile.display_name,
    grade: profile.grade,
    section: profile.section,
    app_version: '1.1',
    ...overrides,
  };
}

/**
 * A saved student profile.
 *
 * The device uid defaults to UNIQUE per call on purpose. Every test in this file
 * shares one database, and "Ana Reyes" appears in most of them - so a
 * name-derived uid would make the second Ana the first Ana's device, and the
 * server would (correctly, and unhelpfully) refuse her as enrolled in another
 * class. Tests that mean to be the SAME device pass the uid explicitly.
 */
let profileCounter = 0;

function profile(name, grade = '9', section = 'St. Lucia', deviceUid = null) {
  profileCounter += 1;
  return {
    display_name: name,
    grade,
    section,
    device_uid: deviceUid ?? `dev-${name.toLowerCase().replace(/[^a-z]/g, '')}-${profileCounter}`,
  };
}

// ---------------------------------------------------------------- the contract

test('a learner joins with a class PIN and no teacher action', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const me = profile('Ana Reyes');

  const joined = await post('/v1/enroll/join', joinPayload(klass, me));
  assert.equal(joined.status, 200, joined.raw);
  assert.equal(typeof joined.body.credential, 'string');
  assert.ok(joined.body.credential.length > 0);
  assert.equal(joined.body.class_id, klass.id);
  assert.equal(joined.body.class_code, klass.code);
  assert.equal(joined.body.teacher_id, teacher.id);
  assert.equal(joined.body.created, 1, 'the first join makes the roster entry');

  // The roster now holds that learner, under the class, with the profile they
  // typed. The teacher pressed nothing.
  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.status, 200);
  assert.equal(roster.body.roster.length, 1);
  const [entry] = roster.body.roster;
  assert.equal(entry.display_name, 'Ana Reyes');
  assert.equal(entry.grade, '9');
  assert.equal(entry.section, 'St. Lucia');
  assert.equal(entry.auto_created, 1, 'the entry says a learner made it');
  assert.equal(entry.student_id !== null, true);
  assert.equal(entry.active_device_count, 1, 'a live device credential was issued');

  // And the credential works: it identifies the student to the assessment routes.
  const student = { headers: withDevice(joined.body.credential) };
  const window = await makeWindow(teacher, klass.id, 1);
  const authorized = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  }, student);
  assert.equal(authorized.status, 201, authorized.raw);
  assert.ok(authorized.body.grant.grant_token);
});

test('the response carries the credential and never the PIN', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  const joined = await post('/v1/enroll/join', joinPayload(klass, profile('Bela Ortiz')));
  // Exact key set, including the profile echo (display_name/grade/section/
  // created_at) the Godot join path mirrors locally. See test_03.
  assert.deepEqual(Object.keys(joined.body).sort(), [
    'class_code', 'class_id', 'created', 'created_at', 'credential', 'display_name',
    'grade', 'roster_ref', 'section', 'student_id', 'teacher_id',
  ]);
  assert.ok(!joined.raw.includes(klass.pin), 'the join response echoed the class PIN');
  assert.ok(!('pin' in joined.body), 'the join response carried a pin key');
});

test('every join failure is the same refusal', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  const failures = [
    ['wrong PIN', { pin: '0000000000' }],
    ['unknown class code', { class_code: 'CLS-ZZZZZZ' }],
    ['missing class_code', { class_code: '' }],
    ['missing pin', { pin: '' }],
    ['missing device_uid', { device_uid: '' }],
    ['missing display_name', { display_name: '' }],
    ['non-string PIN', { pin: 1234567890 }],
    ['non-string name', { display_name: 42 }],
    ['missing everything', {
      class_code: '', pin: '', device_uid: '', display_name: '',
    }],
  ];

  let canonical = null;
  for (const [label, override] of failures) {
    const response = await post('/v1/enroll/join', {
      ...joinPayload(klass, profile('Cleo Diaz'), { device_uid: `dev-${label.replace(/\s+/g, '-')}` }),
      ...override,
    });
    assert.equal(response.status, 403, `${label}: ${response.raw}`);
    assert.equal(codeOf(response), 'ENROLLMENT_REFUSED', label);
    assert.equal(response.body.error.detail, 'enrollment was refused', label);
    if (canonical === null) canonical = response.raw;
    else assert.equal(response.raw, canonical, `${label} differed from the canonical refusal`);
  }

  // And none of that created anything.
  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.body.roster.length, 0, 'a refused join created a roster entry');
});

test('a closed class refuses, and a class with no class PIN refuses', async () => {
  const teacher = await makeTeacher();

  // Closed: the PIN is right and the class exists, and the answer is still the
  // uniform one - because "right PIN, closed class" is not something a caller
  // walking class codes should be able to learn.
  const open = await makeJoinableClass(teacher, 'Open Class');
  await patch(`/v1/classes/${open.id}`, { enrollment_status: 'closed' }, teacher);
  const closed = await post('/v1/enroll/join', joinPayload(open, profile('Ana Reyes')));
  assert.equal(closed.status, 403);
  assert.equal(codeOf(closed), 'ENROLLMENT_REFUSED');
  assert.equal(closed.body.error.detail, 'enrollment was refused');

  // No class PIN configured. Reachable on any class that predates self-enrollment,
  // and on a rotation that has never happened.
  const legacy = await post('/v1/classes', { display_name: 'Legacy Class' }, teacher);
  assert.equal(legacy.status, 201);
  assert.equal(legacy.body.class.join_enabled, 1);
  await withPinRemoved(legacy.body.class.id);
  const legacyJoin = await post('/v1/enroll/join', joinPayload(
    { id: legacy.body.class.id, code: legacy.body.class.class_code, pin: legacy.body.enrollment_pin },
    profile('Bela Ortiz'),
  ));
  assert.equal(legacyJoin.status, 403);
  assert.equal(codeOf(legacyJoin), 'ENROLLMENT_REFUSED');
});

test('a wrong PIN is throttled per class and rotation clears it', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  // Same threshold the roster PIN uses: five wrong guesses blocks the class PIN
  // until the teacher rotates it.
  for (let i = 0; i < 5; i += 1) {
    const wrong = await post('/v1/enroll/join', joinPayload(
      klass, profile('Wrong Guess'), { pin: '9999999999' },
    ));
    assert.equal(wrong.status, 403, `guess ${i + 1}`);
  }

  // Blocked: even the CORRECT PIN is now refused, which is the point of blocking -
  // otherwise an attacker simply waits out the counter while continuing to guess.
  const blocked = await post('/v1/enroll/join', joinPayload(klass, profile('Ana Reyes')));
  assert.equal(blocked.status, 403, blocked.raw);
  assert.equal(codeOf(blocked), 'ENROLLMENT_REFUSED');

  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.body.roster.length, 0, 'a blocked class PIN still enrolled someone');

  // Rotation is the teacher's recovery, and it is the documented one.
  const rotated = await post(`/v1/classes/${klass.id}/rotate-enrollment-pin`, {}, teacher);
  assert.equal(rotated.status, 201, rotated.raw);
  assert.match(rotated.body.pin, /^\d{10}$/);
  assert.notEqual(rotated.body.pin, klass.pin, 'a rotation must be a different PIN');
  assert.equal(rotated.body.refreshed, true);

  const after = await post('/v1/enroll/join', joinPayload(
    { ...klass, pin: rotated.body.pin }, profile('Ana Reyes'),
  ));
  assert.equal(after.status, 200, after.raw);
});

test('the join route is rate limited on the enrollment budget', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const ip = '203.0.113.77';

  // The default enrollment budget is 60 per window, shared with /v1/enroll/link.
  let limited = null;
  for (let i = 0; i < 80; i += 1) {
    const response = await post('/v1/enroll/join', joinPayload(
      klass, profile('Ana Reyes'), { pin: '0000000000' },
    ), { callerIp: ip });
    if (response.status === 429) { limited = response; break; }
  }
  assert.ok(limited !== null, 'the class PIN route was never rate limited');
  assert.equal(codeOf(limited), 'RATE_LIMITED');
  assert.ok(Number(limited.headers.get('retry-after')) >= 1);
});

// ---------------------------------------------------------- idempotent retries

test('a retried join is idempotent, and a lost response is safe to resend', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const me = profile('Ana Reyes');

  const first = await post('/v1/enroll/join', joinPayload(klass, me));
  assert.equal(first.status, 200, first.raw);

  // The same request three more times, which is what a queued offline join does
  // when the connection returns and the learner presses Join again anyway.
  let last = first;
  for (let i = 0; i < 3; i += 1) {
    last = await post('/v1/enroll/join', joinPayload(klass, me));
    assert.equal(last.status, 200, `retry ${i + 1}: ${last.raw}`);
  }

  // ONE student. ONE roster entry. The history did not multiply.
  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.body.roster.length, 1, 'a retry made a second roster entry');
  assert.equal(last.body.created, 0, 'a retry claimed to create an entry');
  assert.equal(last.body.student_id, first.body.student_id, 'the student changed on retry');
  assert.equal(last.body.roster_ref, first.body.roster_ref, 'the roster entry changed on retry');

  // And the newest credential is the live one - the retry rotates it so the
  // learner who just asked owns the binding, which is what makes the *older*
  // credential dead rather than two live ones.
  const stale = await post('/v1/assessments/authorize', {
    classroom_session_id: (await makeWindow(teacher, klass.id, 1)).id,
    pin: '000000',
  }, { headers: withDevice(first.body.credential) });
  assert.equal(stale.status, 401, 'the superseded credential still authenticates');
  assert.equal(codeOf(stale), 'ENROLLMENT_REQUIRED');
});

test('joining a class a learner is already in returns their history intact', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const me = profile('Ana Reyes');

  const joined = await post('/v1/enroll/join', joinPayload(klass, me));
  const student = { headers: withDevice(joined.body.credential) };
  const window = await makeWindow(teacher, klass.id, 1);
  const { grant } = await authorizeStudent(teacher, student, klass.id, 1);
  const submitted = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  }, student);
  assert.equal(submitted.body.stored, 1, submitted.raw);

  // Rejoin - as a queued offline join would - and the attempt is still there.
  const rejoined = await post('/v1/enroll/join', joinPayload(klass, me));
  assert.equal(rejoined.status, 200);
  assert.equal(rejoined.body.student_id, joined.body.student_id);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 1, 'the rejoin detached the learner');
});

// ------------------------------------------------------------- find or create

test('a teacher-created entry is linked, not duplicated', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const created = await post(`/v1/classes/${klass.id}/roster`, {
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
  }, teacher);
  assert.equal(created.status, 201, created.raw);
  const preCreatedRef = created.body.roster_entry.roster_ref;

  const joined = await post('/v1/enroll/join', joinPayload(
    klass, profile('Ana Reyes', '9', 'St. Lucia'),
  ));
  assert.equal(joined.status, 200, joined.raw);
  assert.equal(joined.body.created, 0, 'the join ignored the pre-created entry');
  assert.equal(joined.body.roster_ref, preCreatedRef);

  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.body.roster.length, 1, 'the join made a second entry');
});

test('two learners with one name in different sections stay two students', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  const a = await post('/v1/enroll/join', joinPayload(
    klass, profile('Ana Reyes', '9', 'St. Lucia', 'dev-ana-a'),
  ));
  const b = await post('/v1/enroll/join', joinPayload(
    klass, profile('Ana Reyes', '9', 'Magallanes', 'dev-ana-b'),
  ));
  assert.equal(a.status, 200, a.raw);
  assert.equal(b.status, 200, b.raw);
  assert.notEqual(a.body.student_id, b.body.student_id, 'two sections folded into one student');
  assert.notEqual(a.body.roster_ref, b.body.roster_ref);

  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.body.roster.length, 2);
});

test('a blank grade and section are stored as unknown, not as empty strings', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  const joined = await post('/v1/enroll/join', joinPayload(klass, {
    display_name: 'Dee Ocampo',
    grade: '   ',
    section: '',
    device_uid: 'dev-dee',
  }));
  assert.equal(joined.status, 200, joined.raw);

  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  const [entry] = roster.body.roster;
  assert.equal(entry.grade, null, 'a blank grade became something other than NULL');
  assert.equal(entry.section, null, 'a blank section became something other than NULL');
});

// ---------------------------------------------------------------- ownership

test('a device already enrolled in another class is told so, honestly', async () => {
  const teacherA = await makeTeacher();
  const teacherB = await makeTeacher();
  const classA = await makeJoinableClass(teacherA, 'Class A');
  const classB = await makeJoinableClass(teacherB, 'Class B');
  const me = profile('Ana Reyes', '9', 'St. Lucia', 'dev-shared');

  const first = await post('/v1/enroll/join', joinPayload(classA, me));
  assert.equal(first.status, 200, first.raw);

  const second = await post('/v1/enroll/join', joinPayload(classB, me));
  assert.equal(second.status, 403, second.raw);
  assert.equal(codeOf(second), 'ENROLLMENT_DEVICE_BOUND');

  // The refusal is the CALLER's own state, and nothing about class B leaks: no
  // student id, no roster ref, no class code.
  assert.ok(!('class_id' in (second.body.error || {})), 'the refusal leaked a class id');
  assert.ok(!second.raw.includes(classB.code), 'the refusal echoed the class code');

  // Class A's enrollment is untouched - a refused join changes nothing.
  const stillWorks = await post('/v1/assessments/authorize', {
    classroom_session_id: (await makeWindow(teacherA, classA.id, 1)).id,
    pin: '000000',
  }, { headers: withDevice(first.body.credential) });
  assert.equal(stillWorks.status, 403, 'the credential stopped authenticating');

  const rosterA = await get(`/v1/classes/${classA.id}/roster`, teacherA);
  assert.equal(rosterA.body.roster.length, 1);
});

test('one teacher cannot read another teacher roster through the join route', async () => {
  const mine = await makeTeacher();
  const theirs = await makeTeacher();
  const theirClass = await makeJoinableClass(theirs, 'Their Class');

  const attempt = await get(`/v1/classes/${theirClass.id}/roster`, mine);
  assert.equal(attempt.status, 404);
  assert.equal(codeOf(attempt), 'NOT_FOUND');

  const rotated = await post(`/v1/classes/${theirClass.id}/rotate-enrollment-pin`, {}, mine);
  assert.equal(rotated.status, 404, 'another teacher could rotate the class PIN');
});

// ------------------------------------------------------------- dashboard shape

test('the roster is ordered by grade, then section, then name', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.status, 200);

  // Joined in an order that is deliberately NOT the expected one: 11 before 9
  // before 9-A, so a roster that merely preserves arrival order cannot pass.
  const arrivals = [
    ['Dan Endo', '11', 'St. Lucia'],
    ['Cleo Diaz', '9', 'St. Lucia'],
    ['Ana Reyes', '9', 'Magallanes'],
    ['Bela Ortiz', '9', 'St. Lucia'],
  ];
  const expected = [
    ['Ana Reyes', '9', 'Magallanes'],
    ['Bela Ortiz', '9', 'St. Lucia'],
    ['Cleo Diaz', '9', 'St. Lucia'],
    ['Dan Endo', '11', 'St. Lucia'],
  ];
  for (const [name, grade, section] of arrivals) {
    const joined = await post('/v1/enroll/join', joinPayload(
      klass, profile(name, grade, section, `dev-${name.split(' ')[0].toLowerCase()}`),
    ));
    assert.equal(joined.status, 200, `${name}: ${joined.raw}`);
  }

  const after = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.deepEqual(
    after.body.roster.map((r) => [r.display_name, r.grade, r.section]),
    expected,
    'the roster is not in classroom order',
  );
});

test('a result row names the learner, their grade and their section', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const me = profile('Ana Reyes', '9', 'St. Lucia');

  const joined = await post('/v1/enroll/join', joinPayload(klass, me));
  const student = { headers: withDevice(joined.body.credential) };
  const { grant } = await authorizeStudent(teacher, student, klass.id, 1);
  await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, { wrong: 3 }),
  }, student);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 1, results.raw);
  const [row] = results.body.results;
  assert.equal(row.student_name, 'Ana Reyes');
  assert.equal(row.student_grade, '9');
  assert.equal(row.student_section, 'St. Lucia');
  assert.equal(row.session_no, 1);
  assert.equal(row.law_id, 'first');
  assert.ok(Number.isInteger(row.pct));
  assert.ok(row.server_received_at, 'the row has no date');

  const board = await get(`/v1/classes/${klass.id}/results/leaderboard`, teacher);
  assert.equal(board.body.leaderboard[0].student_grade, '9');
  assert.equal(board.body.leaderboard[0].student_section, 'St. Lucia');
});

test('the score is still recomputed from the bank, never taken from the learner', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  const joined = await post('/v1/enroll/join', joinPayload(klass, profile('Ana Reyes')));
  const student = { headers: withDevice(joined.body.credential) };
  const { grant } = await authorizeStudent(teacher, student, klass.id, 1);

  // Ten wrong, claimed as perfect.
  const inflated = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, {
      wrong: 10,
      claims: { correct: 10, total: 10, pct: 100, perfect: 1 },
    }),
  }, student);
  assert.equal(inflated.body.results[0].code, 'CLAIMS_DISAGREE', inflated.raw);

  const results = await get(`/v1/classes/${klass.id}/results`, teacher);
  assert.equal(results.body.results.length, 0, 'a rejected claim reached the results table');
});

test('the class PIN does not unlock an assessment on its own', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const joined = await post('/v1/enroll/join', joinPayload(klass, profile('Ana Reyes')));
  const student = { headers: withDevice(joined.body.credential) };
  const window = await makeWindow(teacher, klass.id, 1);

  // The CLASS PIN is ten digits; the classroom PIN is six. Presenting the class
  // PIN to the assessment route must be refused like any wrong session PIN - the
  // two are not interchangeable, and this is the assertion that says so.
  const wrongKind = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: klass.pin,
  }, student);
  assert.equal(wrongKind.status, 403, wrongKind.raw);
  assert.equal(codeOf(wrongKind), 'AUTHORIZATION_REFUSED');

  // The session PIN, on the same session, works.
  const rightKind = await post('/v1/assessments/authorize', {
    classroom_session_id: window.id,
    pin: window.pin,
  }, student);
  assert.equal(rightKind.status, 201, rightKind.raw);
});

// ------------------------------------------------------------------- coexistence

test('the two enrollment routes coexist on one class', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);

  // A teacher pre-creates one student and hands that learner a personal PIN.
  const preCreated = await post(`/v1/classes/${klass.id}/roster`, {
    display_name: 'Bela Ortiz',
  }, teacher);
  const viaPin = await enrollStudent({
    id: klass.id,
    code: klass.code,
    rosterRef: preCreated.body.roster_entry.roster_ref,
    pin: preCreated.body.roster_entry.pin,
  });
  assert.equal(viaPin.status === 200 || viaPin.studentId > 0, true);

  // A second learner self-joins with the class PIN on the same class.
  const joined = await post('/v1/enroll/join', joinPayload(
    klass, profile('Ana Reyes', '9', 'St. Lucia', 'dev-coexist-ana'),
  ));
  assert.equal(joined.status, 200, joined.raw);

  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.body.roster.length, 2);
  const auto = roster.body.roster.filter((r) => r.auto_created === 1);
  const manual = roster.body.roster.filter((r) => r.auto_created === 0);
  assert.equal(auto.length, 1, 'the self-joined entry is not marked');
  assert.equal(manual.length, 1, 'the teacher-created entry was not preserved');
});

test('a released device can join again with its own history', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const me = profile('Ana Reyes');

  const joined = await post('/v1/enroll/join', joinPayload(klass, me));
  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  const entryId = roster.body.roster[0].id;

  const released = await post(`/v1/classes/${klass.id}/roster/${entryId}/release-device`, {}, teacher);
  assert.equal(released.status, 200, released.raw);
  assert.equal(released.body.released, 1);

  // Same phone, same PIN, same learner - and the OLD credential is dead.
  const again = await post('/v1/enroll/join', joinPayload(klass, me));
  assert.equal(again.status, 200, again.raw);
  assert.equal(again.body.student_id, joined.body.student_id, 'the release orphaned the student');

  const stale = await post('/v1/assessments/authorize', {
    classroom_session_id: (await makeWindow(teacher, klass.id, 1)).id,
    pin: '000000',
  }, { headers: withDevice(joined.body.credential) });
  assert.equal(stale.status, 401, 'the released credential still authenticates');
});

test('a deleted roster entry is recreated by a fresh join, not resurrected', async () => {
  const teacher = await makeTeacher();
  const klass = await makeJoinableClass(teacher);
  const me = profile('Ana Reyes');

  const joined = await post('/v1/enroll/join', joinPayload(klass, me));
  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  await del(`/v1/classes/${klass.id}/roster/${roster.body.roster[0].id}`, teacher);

  const after = await post('/v1/enroll/join', joinPayload(klass, me));
  assert.equal(after.status, 200, after.raw);
  assert.equal(after.body.created, 1, 'the join adopted a deleted entry');
  assert.notEqual(after.body.roster_ref, joined.body.roster_ref, 'the deleted entry was reused');
});

// ------------------------------------------------------------------ helpers

/**
 * Put one class into the "no class PIN configured" state.
 *
 * Reachable only by a class that predates self-enrollment, which is a state this
 * deployment's own history cannot produce - every class created since migration
 * 0008 has a PIN. Asserting it through the API would mean pretending migration
 * 0008 is optional, so the state is written directly, and the assertion that
 * matters (the refusal is the uniform one) is the part under test.
 */
async function withPinRemoved(classId) {
  const active = await server();
  await sql(active.database, `UPDATE classes SET enrollment_pin_hash = NULL WHERE id = ${Number(classId)}`);
}