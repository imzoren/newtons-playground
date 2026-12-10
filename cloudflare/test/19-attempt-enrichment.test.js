/**
 * PHASE 1 - attempt enrichment, roster grade/section, student history, CSV.
 *
 * Covers the four things the dashboard needed and the previous suite could not
 * express, because the columns did not exist yet:
 *
 *   1. attempt_number - the 1-based ordinal within (student, law, session),
 *      computed by the SERVER at insert and never accepted from the client;
 *   2. activity_type - fixed server-side to 'progress_check' in V1, whatever the
 *      payload claims, because practice/challenge/simulation never sync;
 *   3. xp_earned (advisory) and completion_status - stored, never trusted;
 *   4. the read paths that depend on them: the per-student history route, the
 *      teacher-scoped CSV export, and the teacher-managed roster grade/section.
 *
 * Every assertion here is about a property the teacher sees or a boundary the
 * server enforces. No fixture credential or learner name from the deployed
 * staging database is used - the harness builds its own throwaway class.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  get, post, patch, codeOf,
  makeTeacher, makeClassWithStudents, enrollStudent,
  authorizeStudent, attemptFor,
} from './harness.mjs';

test('attempt_number is a server-computed ordinal per student, law and session', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  // Three runs of the same lesson by the same learner: 1, 2, 3.
  const ids = [];
  for (let i = 0; i < 3; i += 1) {
    const response = await post('/v1/attempts:record', {
      attempt: attemptFor(1),
    }, student);
    assert.equal(response.status, 200, response.raw);
    ids.push(response.body.results[0].attempt_id);
  }

  const rows = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(rows.body.results.length, 3);
  const numbers = rows.body.results
    .filter((r) => ids.includes(r.attempt_id))
    .map((r) => r.attempt_number)
    .sort((a, b) => a - b);
  assert.deepEqual(numbers, [1, 2, 3], 'the ordinal advances within one lesson');

  // A different lesson restarts at 1 - the counter is per (law, session), not
  // per student, so a learner's first Session 2 is not "attempt 4".
  const other = await post('/v1/attempts:record', {
    attempt: attemptFor(2),
  }, student);
  assert.equal(other.status, 200, other.raw);
  const after = await get(`/v1/classes/${entry.id}/results`, teacher);
  const sessionTwo = after.body.results.find((r) => r.session_no === 2);
  assert.equal(sessionTwo.attempt_number, 1);
});

test('a second learner has their own counter', async () => {
  const teacher = await makeTeacher();
  const entries = await makeClassWithStudents(teacher, 2);
  const a = await enrollStudent(entries[0]);
  const b = await enrollStudent(entries[1]);

  await post('/v1/attempts:record', { attempt: attemptFor(1) }, a);
  await post('/v1/attempts:record', { attempt: attemptFor(1) }, b);

  const rows = await get(`/v1/classes/${entries[0].id}/results`, teacher);
  const numbers = rows.body.results.map((r) => r.attempt_number).sort();
  assert.deepEqual(numbers, [1, 1], 'counters are independent per learner');
});

test('activity_type is fixed to progress_check and xp_earned is stored as advisory', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);

  // The payload CLAIMS a different activity and carries an XP figure. The
  // activity is the server's to state, not the client's; the XP is recorded
  // but is never a score.
  const response = await post('/v1/attempts:record', {
    attempt: attemptFor(1, {
      activity_type: 'simulation',
      xp_earned: 250,
    }),
  }, student);
  assert.equal(response.status, 200, response.raw);

  const rows = await get(`/v1/classes/${entry.id}/results`, teacher);
  const row = rows.body.results[0];
  assert.equal(row.activity_type, 'progress_check',
    'a client cannot choose the activity type');
  assert.equal(row.xp_earned, 250, 'the advisory XP figure is stored');
  assert.equal(row.completion_status, 'completed');

  // A run with no XP at all stores NULL, not zero: "no XP recorded" and "zero
  // XP" are different facts.
  await post('/v1/attempts:record', { attempt: attemptFor(1) }, student);
  const after = await get(`/v1/classes/${entry.id}/results`, teacher);
  const noXp = after.body.results.find((r) => r.attempt_number === 2);
  assert.equal(noXp.xp_earned, null);
});

test('the grant path records the same enrichment fields', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1);
  const student = await enrollStudent(entry);
  const { grant } = await authorizeStudent(teacher, student, entry.id, 1);

  const response = await post('/v1/attempts:submit', {
    grant_token: grant.grant_token,
    attempt: attemptFor(1, { xp_earned: 90 }),
  }, student);
  assert.equal(response.status, 200, response.raw);

  const rows = await get(`/v1/classes/${entry.id}/results`, teacher);
  const row = rows.body.results[0];
  assert.equal(row.attempt_number, 1);
  assert.equal(row.activity_type, 'progress_check');
  assert.equal(row.xp_earned, 90);
  assert.equal(row.completion_status, 'completed');
});

test('the summary carries recent activity and per-topic averages, scoped to the teacher', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1, 'Ana Reyes');
  const student = await enrollStudent(entry);
  await post('/v1/attempts:record', { attempt: attemptFor(1) }, student);

  const summary = await get('/v1/dashboard/summary', teacher);
  assert.equal(summary.status, 200);
  assert.ok(Array.isArray(summary.body.summary.recent));
  assert.ok(Array.isArray(summary.body.summary.laws));
  assert.ok(summary.body.summary.recent.length >= 1);
  assert.equal(summary.body.summary.recent[0].student_name, 'Ana Reyes');
  assert.equal(summary.body.summary.recent[0].session_no, 1);
  const law = summary.body.summary.laws.find((l) => l.law_id === 'first');
  assert.ok(law, 'the topic breakdown names the law');
  assert.equal(law.attempts, 1);

  // Another teacher sees neither the activity nor the topic rows.
  const stranger = await makeTeacher();
  const theirs = await get('/v1/dashboard/summary', stranger);
  assert.deepEqual(theirs.body.summary.recent, []);
  assert.deepEqual(theirs.body.summary.laws, []);
});

test('a student history is readable by the owning teacher and nobody else', async () => {
  const teacher = await makeTeacher();
  const stranger = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1, 'Ana Reyes');
  const student = await enrollStudent(entry);

  await post('/v1/attempts:record', { attempt: attemptFor(1, { xp_earned: 40 }) }, student);
  await post('/v1/attempts:record', { attempt: attemptFor(2) }, student);

  const history = await get(
    `/v1/classes/${entry.id}/students/${student.studentId}`, teacher,
  );
  assert.equal(history.status, 200, history.raw);
  const data = history.body.student;
  assert.equal(data.student_name, 'Ana Reyes');
  assert.equal(data.attempts.length, 2);
  assert.equal(data.best_pct, 100);
  assert.equal(data.perfect_attempts, 2);
  for (const a of data.attempts) {
    assert.equal(a.activity_type, 'progress_check');
    assert.ok(typeof a.attempt_number === 'number');
    assert.ok(typeof a.server_received_at === 'string');
  }

  // A student id from another class is not reachable through this class, and
  // another teacher cannot reach it at all - the same NOT_FOUND either way.
  const otherClass = await post('/v1/classes', { display_name: 'Other' }, stranger);
  const foreign = await get(
    `/v1/classes/${otherClass.body.class.id}/students/${student.studentId}`, stranger,
  );
  assert.equal(foreign.status, 404);
  const theirs = await get(
    `/v1/classes/${entry.id}/students/${student.studentId}`, stranger,
  );
  assert.equal(theirs.status, 404);
});

test('the CSV export is teacher-scoped, filterable, and never crosses classes', async () => {
  const teacher = await makeTeacher();
  const entries = await makeClassWithStudents(teacher, 2, 'Ana Reyes');
  const classId = entries[0].id;
  const a = await enrollStudent(entries[0]);
  const b = await enrollStudent(entries[1]);
  await post('/v1/attempts:record', { attempt: attemptFor(1) }, a);
  await post('/v1/attempts:record', { attempt: attemptFor(1) }, b);

  // No session: refused like every other teacher read.
  const anonymous = await get(`/v1/classes/${classId}/export.csv`);
  assert.equal(anonymous.status, 401);
  assert.equal(codeOf(anonymous), 'NOT_AUTHENTICATED');

  // A teacher who does not own the class gets the same NOT_FOUND a missing
  // class gets - the export cannot be used to probe another teacher's data.
  const stranger = await makeTeacher();
  const foreign = await get(`/v1/classes/${classId}/export.csv`, stranger);
  assert.equal(foreign.status, 404);

  const csv = await get(`/v1/classes/${classId}/export.csv`, teacher);
  assert.equal(csv.status, 200, csv.raw);
  assert.match(String(csv.headers.get('content-type')), /text\/csv/);
  assert.match(String(csv.headers.get('content-disposition')), /attachment/);
  const text = csv.raw;
  assert.match(text, /student_name/);
  assert.ok(text.includes('Ana Reyes 1'), 'the first learner is in the file');
  assert.ok(text.includes('Ana Reyes 2'), 'the second learner is in the file');

  // The filter is the SERVER's: a grade that matches one learner narrows the
  // file to that learner, and a grade that matches nobody yields only headers.
  const one = await get(`/v1/classes/${classId}/export.csv?student=Ana%20Reyes%201`, teacher);
  assert.ok(one.raw.includes('Ana Reyes 1'));
  assert.ok(!one.raw.includes('Ana Reyes 2\n'));
  const none = await get(`/v1/classes/${classId}/export.csv?student=Nobody%20Here`, teacher);
  assert.ok(!none.raw.includes('Ana Reyes'));
});

test('a teacher manages grade and section on a roster entry', async () => {
  const teacher = await makeTeacher();
  const [entry] = await makeClassWithStudents(teacher, 1, 'Ana Reyes');
  const student = await enrollStudent(entry);
  await post('/v1/attempts:record', { attempt: attemptFor(1) }, student);

  // Unauthenticated writes are refused before the body is read.
  const anonymous = await patch(
    `/v1/classes/${entry.id}/roster/${entry.rosterId}`,
    { grade: '9', section: 'St. Lucia' },
  );
  assert.equal(anonymous.status, 401);

  const patched = await patch(
    `/v1/classes/${entry.id}/roster/${entry.rosterId}`,
    { grade: '9', section: 'St. Lucia' },
    teacher,
  );
  assert.equal(patched.status, 200, patched.raw);
  assert.equal(patched.body.roster_entry.grade, '9');
  assert.equal(patched.body.roster_entry.section, 'St. Lucia');

  // The dashboard reads the teacher-managed values through the roster, never
  // through anything the device sent.
  const rows = await get(`/v1/classes/${entry.id}/results`, teacher);
  assert.equal(rows.body.results[0].student_grade, '9');
  assert.equal(rows.body.results[0].student_section, 'St. Lucia');
});
