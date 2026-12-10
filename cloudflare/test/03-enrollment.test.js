/**
 * Enrollment: binding an installation to a roster record.
 *
 * Ported from backend/tests/test_21_enrollment.py, test_24_identity_linking.py,
 * test_25_duplicate_enrollment.py, test_31_client_contract.py and test_33.
 *
 * The property under test throughout is UNIFORMITY: every way enrollment can fail
 * produces one identical response. A caller that could tell "wrong PIN" from
 * "unknown roster reference" could walk a roster by error message, and a roster
 * is a list of children.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, patch, codeOf, makeTeacher, makeClassWithStudent, enrollStudent,
} from './harness.mjs';

test('enrollment returns the keys the client reads, and no PIN or uid', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const raw = await post('/v1/enroll/link', {
    class_code: klass.code,
    roster_ref: klass.rosterRef,
    pin: klass.pin,
    device_uid: 'dev-keys',
    app_version: '1.0-test',
  });
  assert.equal(raw.status, 200);
  // The DEV contract also echoes the canonical profile fields
  // (display_name/grade/section/created_at): the Godot enroll path mirrors
  // them into the local profile. Pinned exactly so the set cannot drift
  // silently in either direction. (This expectation was stale since the
  // echo was added; the bank-seeding failure hid it until 2026-12-06.)
  assert.deepEqual(Object.keys(raw.body).sort(), [
    'class_code', 'class_id', 'created_at', 'credential', 'display_name',
    'grade', 'roster_ref', 'section', 'student_id', 'teacher_id',
  ]);
  assert.equal(raw.body.credential.length, 43);
  assert.equal(raw.body.roster_ref, klass.rosterRef);
  assert.equal(raw.body.class_id, klass.id);
  assert.ok(!('pin' in raw.body), 'the PIN must not come back');
  assert.ok(!('student_uid' in raw.body), 'the client does not choose its own handle');
});

test('every enrollment failure is the same refusal', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const failures = [
    ['wrong PIN', { pin: '0000000000' }],
    ['unknown class code', { class_code: 'CLS-ZZZZZZ' }],
    ['unknown roster ref', { roster_ref: 'R-0000' }],
    ['missing class_code', { class_code: '' }],
    ['missing roster_ref', { roster_ref: '' }],
    ['missing pin', { pin: '' }],
    ['missing device_uid', { device_uid: '' }],
    ['non-string pin', { pin: 1234567890 }],
    ['missing everything', { class_code: '', roster_ref: '', pin: '', device_uid: '' }],
  ];

  let canonical = null;
  for (const [label, override] of failures) {
    const response = await post('/v1/enroll/link', {
      class_code: klass.code,
      roster_ref: klass.rosterRef,
      pin: klass.pin,
      device_uid: `dev-${label.replace(/\s+/g, '-')}`,
      app_version: '1.0-test',
      ...override,
    });
    assert.equal(response.status, 403, `${label}: ${response.raw}`);
    assert.equal(codeOf(response), 'ENROLLMENT_REFUSED', label);
    assert.equal(response.body.error.detail, 'enrollment was refused', label);
    if (canonical === null) canonical = response.raw;
    else assert.equal(response.raw, canonical, `${label} differed from the canonical refusal`);
  }
});

test('a closed class refuses enrollment without changing the roster entry', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const closed = await patch(`/v1/classes/${klass.id}`, { enrollment_status: 'closed' }, teacher);
  assert.equal(closed.body.class.enrollment_status, 'closed');

  const refused = await post('/v1/enroll/link', {
    class_code: klass.code,
    roster_ref: klass.rosterRef,
    pin: klass.pin,
    device_uid: 'dev-closed',
  });
  assert.equal(refused.status, 403);
  assert.equal(codeOf(refused), 'ENROLLMENT_REFUSED');

  // Reopening lets the same PIN work, so the refusal really was about the class.
  await patch(`/v1/classes/${klass.id}`, { enrollment_status: 'open' }, teacher);
  const ok = await post('/v1/enroll/link', {
    class_code: klass.code,
    roster_ref: klass.rosterRef,
    pin: klass.pin,
    device_uid: 'dev-closed',
  });
  assert.equal(ok.status, 200);
});

test('a live device holds a roster entry: a second installation is refused', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const first = await enrollStudent(klass, { deviceUid: 'dev-first' });
  assert.equal(first.status ?? 200, 200);

  const second = await post('/v1/enroll/link', {
    class_code: klass.code,
    roster_ref: klass.rosterRef,
    pin: klass.pin,
    device_uid: 'dev-second',
  });
  assert.equal(second.status, 403);
  assert.equal(codeOf(second), 'ENROLLMENT_REFUSED');

  // The existing binding must be untouched, not merely reported.
  const stillWorks = await post('/v1/assessments/authorize', {
    classroom_session_id: 999999,
    pin: '000000',
  }, first);
  assert.notEqual(stillWorks.status, 401, 'the first credential must still resolve');
});

test('the same device re-presenting rotates its credential and keeps its student', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const first = await enrollStudent(klass, { deviceUid: 'dev-idem' });
  const again = await enrollStudent(klass, { deviceUid: 'dev-idem' });

  assert.equal(again.studentId, first.studentId, 'the durable student must be reused');
  assert.notEqual(again.credential, first.credential, 'the credential must rotate');

  // The rotated credential must be the one that works now. This is the bug the
  // rotation exists for: storing only last_seen_at leaves credential_hash
  // pointing at the previous token, and every later request comes back
  // ENROLLMENT_REQUIRED, which reads exactly like a released device.
  const live = await post('/v1/assessments/authorize', {
    classroom_session_id: 999999,
    pin: '000000',
  }, again);
  assert.equal(live.status, 403, 'the new credential must resolve to a student');
  assert.equal(codeOf(live), 'AUTHORIZATION_REFUSED');

  const stale = await post('/v1/attempts:submit', {
    grant_token: 'x',
    // A well-formed attempt, so the request gets past the shape checks and
    // actually reaches the credential lookup. The presence of the header is
    // checked first; its VALIDITY is only established here.
    attempt: { attempt_id: 'stale-probe', session: 1, law_id: 'first', answers: [] },
  }, first);
  assert.equal(stale.status, 401, 'the old credential must no longer resolve');
  assert.equal(codeOf(stale), 'ENROLLMENT_REQUIRED');
});

test('a teacher can release a device, and the same student re-enrols on a new one', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  const first = await enrollStudent(klass, { deviceUid: 'dev-old' });
  const released = await post(
    `/v1/classes/${klass.id}/roster/${klass.rosterId}/release-device`, {}, teacher,
  );
  assert.equal(released.status, 200);
  assert.equal(released.body.released, 1);
  assert.equal(released.body.roster_ref, klass.rosterRef);

  // The released credential must not be able to write.
  const revoked = await post('/v1/attempts:submit', {
    grant_token: 'x',
    attempt: { attempt_id: 'released-probe', session: 1, law_id: 'first', answers: [] },
  }, first);
  assert.equal(revoked.status, 401);
  assert.equal(codeOf(revoked), 'ENROLLMENT_REQUIRED');

  // A fresh installation with the SAME PIN keeps the learner's identity.
  const second = await enrollStudent(klass, { deviceUid: 'dev-new' });
  assert.equal(second.studentId, first.studentId, 'history must stay with the student');
  assert.notEqual(second.credential, first.credential);
});

test('a wrong PIN blocks the roster entry and reissuing clears it', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  for (let i = 0; i < 5; i += 1) {
    const refused = await post('/v1/enroll/link', {
      class_code: klass.code,
      roster_ref: klass.rosterRef,
      pin: '0000000000',
      device_uid: `dev-attempt-${i}`,
    });
    assert.equal(refused.status, 403);
  }

  // Five bad attempts: the sixth, with the CORRECT pin, is refused too.
  const blocked = await post('/v1/enroll/link', {
    class_code: klass.code,
    roster_ref: klass.rosterRef,
    pin: klass.pin,
    device_uid: 'dev-correct',
  });
  assert.equal(blocked.status, 403);
  assert.equal(codeOf(blocked), 'ENROLLMENT_REFUSED');

  const roster = await get(`/v1/classes/${klass.id}/roster`, teacher);
  assert.equal(roster.body.roster[0].link_blocked, 1);
  // Six, not five: the refused attempt with the CORRECT pin is itself counted,
  // because the block check and the failure count are the same branch. The count
  // is a cost, not a verdict on this particular guess.
  assert.equal(roster.body.roster[0].link_attempts, 6);

  const reissued = await post(
    `/v1/classes/${klass.id}/roster/${klass.rosterId}/reissue-pin`, {}, teacher,
  );
  assert.equal(reissued.status, 201);

  const after = await post('/v1/enroll/link', {
    class_code: klass.code,
    roster_ref: klass.rosterRef,
    pin: reissued.body.pin,
    device_uid: 'dev-correct',
  });
  assert.equal(after.status, 200, 'reissuing the PIN must clear the block');
});

test('a device already bound to another student cannot silently become this one', async () => {
  const teacher = await makeTeacher();
  const first = await makeClassWithStudent(teacher, 'Bela');
  const second = await makeClassWithStudent(teacher, 'Ana');

  // Bela's installation first, so the phone is already bound to a student.
  const owner = await post('/v1/enroll/link', {
    class_code: first.code,
    roster_ref: first.rosterRef,
    pin: first.pin,
    device_uid: 'dev-shared-phone',
  });
  assert.equal(owner.status, 200);
  const boundStudent = owner.body.student_id;

  // The same phone, now presenting Ana's valid credentials. This is a shared
  // device changing hands: it must not quietly become Ana's.
  const refused = await post('/v1/enroll/link', {
    class_code: second.code,
    roster_ref: second.rosterRef,
    pin: second.pin,
    device_uid: 'dev-shared-phone',
  });
  assert.equal(refused.status, 403);
  assert.equal(codeOf(refused), 'ENROLLMENT_REFUSED');

  // And the original binding is untouched.
  const stillBela = await post('/v1/enroll/link', {
    class_code: first.code,
    roster_ref: first.rosterRef,
    pin: first.pin,
    device_uid: 'dev-shared-phone',
  });
  assert.equal(stillBela.status, 200);
  assert.equal(stillBela.body.student_id, boundStudent);
});

test('enrollment is rate limited', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher);

  // The default budget is 60 per window; this only has to show the limiter is
  // wired to the right route, not to count exactly.
  let limited = null;
  for (let i = 0; i < 70; i += 1) {
    const response = await post('/v1/enroll/link', {
      class_code: klass.code,
      roster_ref: klass.rosterRef,
      pin: '0000000000',
      device_uid: `dev-rl-${i}`,
    }, { callerIp: '198.18.0.1' });
    if (response.status === 429) { limited = response; break; }
  }
  assert.ok(limited, 'the enrollment route was never rate limited');
  assert.equal(codeOf(limited), 'RATE_LIMITED');
  const retryAfter = Number(limited.headers.get('retry-after'));
  assert.ok(retryAfter >= 1 && retryAfter <= 60, `Retry-After was ${retryAfter}`);
  assert.ok(!limited.raw.includes('pin'), 'the refusal leaked a field name');
});