/**
 * The teacher dashboard reads: summary, results, leaderboard, detail.
 *
 * Ported from backend/tests/test_34_dashboard_scope.py, test_35_dashboard_workflow.py
 * and test_37_dashboard_browsed.py.
 *
 * Two things matter here beyond the numbers:
 *   - every read is scoped by the OWNERSHIP CHAIN, so a teacher can only ever
 *     reach an attempt by naming a class they own;
 *   - what is NOT in these responses: no credential, no PIN hash, no device bearer
 *     token, no payload_hash. The dashboard shows a teacher what their class did,
 *     never how any device authenticates.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, codeOf, makeTeacher, makeClassWithStudents, enrollStudent, makeWindow,
  authorizeStudent, authorizedSession, attemptFor,
} from './harness.mjs';

/** Build a class with `count` learners who have each stored one attempt. */
async function classWithResults(teacher, scores) {
  const entries = await makeClassWithStudents(teacher, scores.length);
  const classId = entries[0].id;

  for (let i = 0; i < scores.length; i += 1) {
    const { student, grant } = await authorizedSession(teacher, entries[i], 1);
    const response = await post('/v1/attempts:submit', {
      grant_token: grant.grant_token,
      attempt: attemptFor(1, { wrong: scores[i] }),
    }, student);
    assert.equal(response.body.results[0].status, 'stored', `learner ${i}`);
  }

  return { classId, entries };
}

test('a new teacher sees zeros, not an error', async () => {
  const teacher = await makeTeacher();
  const response = await get('/v1/dashboard/summary', teacher);
  assert.equal(response.status, 200);
  assert.deepEqual(response.body.summary, {
    classes: 0,
    students: 0,
    assessments: 0,
    assessments_completed: 0,
    groups: 0,
    results: 0,
    average_pct: null,
    perfect_attempts: 0,
    recent: [],
    laws: [],
  });
});

test('the summary counts only this teacher, and only enrolled students', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 2);
  const student = await enrollStudent(entry);

  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1),
  }, student);

  const summary = await get('/v1/dashboard/summary', teacher);
  assert.equal(summary.body.summary.classes, 1);
  assert.equal(summary.body.summary.students, 1); // one roster entry is enrolled, one is not
  assert.equal(summary.body.summary.assessments, 1);
  assert.equal(summary.body.summary.results, 1);
  assert.equal(summary.body.summary.average_pct, 100);
  assert.equal(summary.body.summary.perfect_attempts, 1);
  // The home screen's detail reads exist and are scoped to this teacher.
  assert.equal(summary.body.summary.recent.length, 1);
  assert.equal(summary.body.summary.recent[0].student_name, 'Bela Ortiz 1');
  assert.equal(summary.body.summary.laws.length, 1);
  assert.equal(summary.body.summary.laws[0].law_id, 'first');

  // Another teacher sees none of it.
  const other = await makeTeacher();
  const theirs = await get('/v1/dashboard/summary', other);
  assert.deepEqual(theirs.body.summary, {
    classes: 0, students: 0, assessments: 0, assessments_completed: 0,
    groups: 0, results: 0, average_pct: null, perfect_attempts: 0,
    recent: [], laws: [],
  });
});

test('average_pct is null when there are no attempts, not zero', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  await enrollStudent(entry);

  const summary = await get('/v1/dashboard/summary', teacher);
  assert.equal(summary.body.summary.results, 0);
  assert.equal(summary.body.summary.average_pct, null);
  assert.equal(summary.body.summary.students, 1, 'enrolled, even with no results');
});

test('results list the class attempts newest first, with no secrets', async () => {
  const teacher = await makeTeacher();
  const { classId } = await classWithResults(teacher, [0, 5, 3]);

  const response = await get(`/v1/classes/${classId}/results`, teacher);
  assert.equal(response.status, 200);
  assert.equal(response.body.count, 3);
  assert.equal(response.body.results.length, 3);

  for (const row of response.body.results) {
    for (const forbidden of ['credential', 'credential_hash', 'pin', 'pin_hash', 'payload_hash', 'device_uid_x']) {
      assert.ok(!(forbidden in row), `results leaked ${forbidden}`);
    }
    assert.ok(!('payload_hash' in row), 'results leaked the payload hash');
    assert.ok(Number.isInteger(row.pct));
    assert.ok(typeof row.student_name === 'string');
    assert.match(row.student_uid, /^s-[0-9a-f]{32}$/);
  }

  const stamps = response.body.results.map((r) => r.server_received_at);
  const sorted = [...stamps].sort().reverse();
  assert.deepEqual(stamps, sorted, 'results are not newest-first');
});

test('the leaderboard ranks on the server score and cannot be inflated by a claim', async () => {
  const teacher = await makeTeacher();
  // Three learners: 100%, 70%, 100%.
  const { classId } = await classWithResults(teacher, [0, 3, 0]);

  const response = await get(`/v1/classes/${classId}/results/leaderboard`, teacher);
  assert.equal(response.status, 200);
  assert.equal(response.body.count, 3);

  const rows = response.body.leaderboard;
  for (const row of rows) {
    assert.equal(row.attempts, 1);
    assert.equal(row.best_pct, row.worst_pct);
    assert.ok(row.best_pct <= 100);
    assert.ok(!('payload_hash' in row), 'the leaderboard leaked the payload hash');
  }

  const bests = rows.map((r) => r.best_pct);
  assert.deepEqual(bests, [...bests].sort((a, b) => b - a), 'not ranked by best score');

  // A learner claiming a perfect score on a run that scored 20% is REJECTED, so
  // nothing reaches the ranking at all.
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const inflated = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, {
      wrong: 8,
      claims: { correct: 10, total: 10, pct: 100, perfect: 1 },
    }),
  }, student);
  assert.equal(inflated.body.results[0].code, 'CLAIMS_DISAGREE');

  const empty = await get(`/v1/classes/${entry.id}/results/leaderboard`, teacher);
  assert.equal(empty.body.leaderboard.length, 0, 'a rejected claim reached the ranking');

  // With HONEST claims the same run scores 60%, which is what is shown.
  const honest = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, {
      wrong: 8,
      claims: { correct: 12, total: 20, pct: 60, perfect: 0 },
    }),
  }, student);
  assert.equal(honest.body.results[0].status, 'stored');

  const after = await get(`/v1/classes/${entry.id}/results/leaderboard`, teacher);
  assert.equal(after.body.count, 1);
  assert.equal(after.body.leaderboard[0].best_pct, 60);
  assert.equal(after.body.leaderboard[0].worst_pct, 60);
  assert.equal(after.body.leaderboard[0].average_pct, 60);
});

test('the detail bundle answers in one request and is internally consistent', async () => {
  const teacher = await makeTeacher();
  const { classId, entries } = await classWithResults(teacher, [0, 4]);

  const response = await get(`/v1/classes/${classId}/detail`, teacher);
  assert.equal(response.status, 200);
  const detail = response.body.detail;
  assert.deepEqual(Object.keys(detail).sort(), [
    'class', 'classroom_sessions', 'result_count', 'results', 'roster', 'students',
  ]);

  assert.equal(detail.class.id, classId);
  assert.equal(detail.roster.length, 2);
  assert.equal(detail.results.length, 2);
  assert.equal(detail.result_count, detail.results.length);
  assert.equal(detail.class.class_code, entries[0].code);

  for (const row of detail.roster) assert.ok(!('pin' in row));
  for (const row of detail.results) assert.ok(!('payload_hash' in row));
  for (const window of detail.classroom_sessions) assert.ok(!('pin' in window));

  // The per-student summary a class list needs: how many assessments each
  // student has done, and how they are doing.
  assert.equal(detail.students.length, 2);
  for (const student of detail.students) {
    assert.ok(typeof student.student_name === 'string');
    assert.equal(student.attempts, 1);
    assert.equal(student.latest_pct, student.best_pct);
    assert.equal(student.average_pct, student.best_pct);
    assert.ok(typeof student.last_attempt_at === 'string');
    assert.ok(!('pin_hash' in student));
    assert.ok(!('payload_hash' in student));
  }
});

test('the teacher-wide results route spans this teacher\'s classes only', async () => {
  const teacher = await makeTeacher();
  const { classId } = await classWithResults(teacher, [0, 5]);

  const response = await get('/v1/dashboard/results', teacher);
  assert.equal(response.status, 200);
  assert.equal(response.body.count, 2);
  assert.equal(response.body.results.length, 2);
  for (const row of response.body.results) {
    // The class is named, so the table can be filtered by it.
    assert.ok(row.class_id !== undefined);
    assert.ok(typeof row.class_name === 'string');
    assert.ok(typeof row.student_name === 'string');
    // And no device ledger comes with it.
    for (const forbidden of ['student_uid', 'device_uid', 'payload_hash', 'pin_hash']) {
      assert.ok(!(forbidden in row), `results leaked ${forbidden}`);
    }
  }

  // Another teacher sees NONE of it - not a row, not a class.
  const other = await makeTeacher();
  const theirs = await get('/v1/dashboard/results', other);
  assert.equal(theirs.status, 200);
  assert.equal(theirs.body.count, 0);
  assert.equal(theirs.body.results.length, 0);

  // And the summary's recent activity names the grade, the section and the
  // class, so the home screen can say whose result it is.
  const summary = await get('/v1/dashboard/summary', teacher);
  assert.equal(summary.body.summary.recent.length, 2);
  const row = summary.body.summary.recent[0];
  assert.ok(row.student_name);
  assert.ok(row.class_name);
  assert.ok('student_grade' in row);
  assert.ok('student_section' in row);
});

test('the student directory lists this teacher\'s students, and nobody else\'s', async () => {
  const teacher = await makeTeacher();
  const { entries } = await classWithResults(teacher, [0, 5]);

  const response = await get('/v1/dashboard/students', teacher);
  assert.equal(response.status, 200);
  assert.equal(response.body.count, 2);
  assert.equal(response.body.students.length, 2);

  for (const row of response.body.students) {
    assert.ok(row.student_name);
    assert.ok(row.student_id > 0);
    assert.equal(row.attempts, 1);
    assert.ok(row.latest_pct !== null);
    assert.ok(row.average_pct !== null);
    assert.ok('last_attempt_at' in row);
    // The status is a fact read from the data, not a label.
    assert.ok(['enrolled', 'not_linked'].includes(row.enrollment_status)
      || 'active_device_count' in row);
    // And nothing about how a device authenticates.
    for (const forbidden of ['student_uid', 'device_uid', 'pin_hash', 'credential']) {
      assert.ok(!(forbidden in row), `the directory leaked ${forbidden}`);
    }
  }

  // Another teacher sees NONE of them.
  const other = await makeTeacher();
  const theirs = await get('/v1/dashboard/students', other);
  assert.equal(theirs.status, 200);
  assert.equal(theirs.body.count, 0);
  assert.equal(theirs.body.students.length, 0);
});

test('the student profile is the learner\'s own record, and only for its owner', async () => {
  const teacher = await makeTeacher();
  const { entries } = await classWithResults(teacher, [0]);
  const studentId = entries[0].student_id ?? null;

  // The student id the server assigned: the profile is reached through it.
  const detail = await get(`/v1/classes/${entries[0].id}/detail`, teacher);
  assert.equal(detail.status, 200);
  const listed = detail.body.detail.students[0];
  assert.ok(listed.student_id > 0);

  const profile = await get(`/v1/dashboard/students/${listed.student_id}`, teacher);
  assert.equal(profile.status, 200);
  const student = profile.body.student;
  assert.equal(student.student_id, listed.student_id);
  assert.ok(student.student_name);
  assert.equal(student.attempts_count, 1);
  assert.equal(student.attempts.length, 1);
  assert.ok('average_pct' in student);
  assert.ok('best_pct' in student);
  assert.ok('latest_pct' in student);
  assert.ok('enrollment_status' in student);
  // The profile carries no device ledger.
  for (const forbidden of ['student_uid', 'device_uid', 'pin_hash', 'credential']) {
    assert.ok(!(forbidden in student), `the profile leaked ${forbidden}`);
  }

  // Another teacher's student is the same NOT_FOUND a nonexistent id gets.
  const other = await makeTeacher();
  const theirs = await get(`/v1/dashboard/students/${listed.student_id}`, other);
  assert.equal(theirs.status, 404);
  assert.equal(codeOf(theirs), 'NOT_FOUND');
});

test('the dashboard refuses a missing, malformed and revoked session alike', async () => {
  const headers = [
    ['no header', {}],
    ['no scheme', { Authorization: 'aaaa' }],
    ['wrong scheme', { Authorization: 'Token aaaa' }],
    ['empty bearer', { Authorization: 'Bearer    ' }],
    ['unknown token', { Authorization: `Bearer ${'a'.repeat(43)}` }],
  ];
  for (const [label, h] of headers) {
    const response = await get('/v1/dashboard/summary', { headers: h });
    assert.equal(response.status, 401, label);
    assert.equal(codeOf(response), 'NOT_AUTHENTICATED', label);
  }

  const teacher = await makeTeacher();
  await post('/v1/teacher/logout', {}, teacher);
  const revoked = await get('/v1/dashboard/summary', teacher);
  assert.equal(revoked.status, 401);
  assert.equal(codeOf(revoked), 'NOT_AUTHENTICATED');
});