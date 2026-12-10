/**
 * Deleted-profile tombstones: a permanently deleted profile_id can never
 * register again (migration 0017 + dashboard.deleteStudent batch).
 *
 * Pinned properties:
 *  - deletion writes the tombstone atomically with the account removal
 *    (student row, attempts and devices gone; tombstone + audit present);
 *  - replaying the original registration (same profile_id) is refused
 *    with the generic enrollment refusal and creates NO new account;
 *  - a fresh profile_id still registers normally afterwards;
 *  - bulk delete tombstones too (it rides deleteStudent);
 *  - students without a profile_id (class-enrolled) delete cleanly and
 *    write no tombstone row.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, del, codeOf, makeTeacher, attemptFor, server,
  makeClassWithStudent, enrollStudent,
} from './harness.mjs';
import { sql } from './server.mjs';

let counter = 0;

function openProfile(overrides = {}) {
  counter += 1;
  return {
    profile_id: `p_tomb_test_${counter}_${Date.now().toString(36)}`,
    display_name: `Tombstone Student ${counter}`,
    grade: 'Grade 9',
    section: 'TombSec',
    device_uid: `dev-tomb-${counter}-${Date.now().toString(36)}`,
    app_version: '1.1-test',
    pin: '112233',
    ...overrides,
  };
}

async function registerOpen(profile) {
  return post('/v1/students/register', profile);
}

test('deleting a student tombstones the profile_id; replay is refused and creates nothing', async () => {
  const teacher = await makeTeacher();
  const profile = openProfile();
  const registered = await registerOpen(profile);
  assert.equal(registered.status, 200, registered.raw);
  const studentId = registered.body.student_id;

  const done = await del(`/v1/dashboard/students/${studentId}`,
    { headers: teacher.headers, body: { confirm_name: profile.display_name } });
  assert.equal(done.status, 200, done.raw);

  const active = await server();
  const tomb = await sql(active.database,
    `SELECT profile_id FROM deleted_profile_tombstones WHERE profile_id = '${profile.profile_id}'`);
  assert.equal(tomb.length, 1, 'tombstone written atomically with the deletion');
  const gone = await sql(active.database, `SELECT id FROM students WHERE id = ${studentId}`);
  assert.equal(gone.length, 0, 'student row gone');

  // The exact original registration replayed (the pending-retry shape):
  const replay = await registerOpen(profile);
  assert.equal(replay.status, 403, replay.raw);
  assert.equal(codeOf(replay), 'ENROLLMENT_REFUSED');

  const stillGone = await sql(active.database,
    `SELECT COUNT(*) AS n FROM students WHERE profile_id = '${profile.profile_id}'`);
  assert.equal(Number(stillGone[0].n), 0, 'no account was recreated');

  // A fresh profile_id registers normally afterwards.
  const fresh = await registerOpen(openProfile());
  assert.equal(fresh.status, 200, fresh.raw);
  assert.ok(fresh.body.student_code, 'new registration still issues a Student ID');
});

test('bulk delete tombstones profile ids too', async () => {
  const teacher = await makeTeacher();
  const profile = openProfile();
  const registered = await registerOpen(profile);
  assert.equal(registered.status, 200, registered.raw);

  const res = await post('/v1/dashboard/students/bulk', {
    action: 'delete', confirm: 'DELETE', student_ids: [registered.body.student_id],
  }, teacher);
  assert.equal(res.status, 200, res.raw);
  assert.equal(res.body.results[0].ok, true);

  const active = await server();
  const tomb = await sql(active.database,
    `SELECT profile_id FROM deleted_profile_tombstones WHERE profile_id = '${profile.profile_id}'`);
  assert.equal(tomb.length, 1, 'bulk deletion tombstoned the profile id');

  const replay = await registerOpen(profile);
  assert.equal(replay.status, 403, replay.raw);
  assert.equal(codeOf(replay), 'ENROLLMENT_REFUSED');
});

test('a class-enrolled student (no profile_id) deletes cleanly and writes no tombstone', async () => {
  const teacher = await makeTeacher();
  const klass = await makeClassWithStudent(teacher, 'Enrolled Victim');
  const enrolled = await enrollStudent(klass);
  const studentId = enrolled.studentId;

  const active = await server();
  const before = await sql(active.database,
    'SELECT COUNT(*) AS n FROM deleted_profile_tombstones');

  const done = await del(`/v1/dashboard/students/${studentId}`,
    { headers: teacher.headers, body: { confirm_name: 'Enrolled Victim' } });
  assert.equal(done.status, 200, done.raw);

  const tomb = await sql(active.database,
    'SELECT COUNT(*) AS n FROM deleted_profile_tombstones');
  assert.equal(Number(tomb[0].n), Number(before[0].n),
    'no new tombstone without a client profile_id (earlier tests share this database)');
});

test('the attempt history of a deleted student does not survive the batch', async (t) => {
  const teacher = await makeTeacher();
  const profile = openProfile();
  const registered = await registerOpen(profile);
  assert.equal(registered.status, 200, registered.raw);
  const attempt = attemptFor(1, { wrong: 1 });
  const rec = await post('/v1/attempts:record', { attempt },
    { headers: { 'X-Device-Credential': registered.body.credential } });
  assert.equal(rec.status, 200, rec.raw);

  const done = await del(`/v1/dashboard/students/${registered.body.student_id}`,
    { headers: teacher.headers, body: { confirm_name: profile.display_name } });
  assert.equal(done.status, 200, done.raw);

  const active = await server();
  const counts = await sql(active.database,
    `SELECT (SELECT COUNT(*) FROM official_attempts WHERE student_id = ${registered.body.student_id}) AS attempts,`
      + ` (SELECT COUNT(*) FROM devices WHERE student_id = ${registered.body.student_id}) AS devices,`
      + ` (SELECT COUNT(*) FROM admin_audit_log WHERE action = 'delete' AND student_id = ${registered.body.student_id}) AS audits`);
  assert.deepEqual(
    [Number(counts[0].attempts), Number(counts[0].devices), Number(counts[0].audits)],
    [0, 0, 1],
    'attempts and devices gone, exactly one audit row retained',
  );
});
