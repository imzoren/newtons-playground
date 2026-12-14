/**
 * Bulk student management + permanent delete.
 *
 * Pinned properties:
 *  - bulk archive/delete are teacher-only, validate every id server-side,
 *    reject duplicate ids and unconfirmed deletes up front, and answer
 *    per-record results (mixed success/failure partial completion);
 *  - bulk delete permanently removes history-bearing students too (the
 *    explicit permanent-delete operation: account + attempts + devices
 *    gone atomically, audit row retained) - it never silently skips them;
 *  - archival preserves history and writes audit rows per record;
 *  - the removed test-account cleanup surface stays removed: its routes
 *    answer 404 like any unknown sub-resource.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, del, codeOf, withDevice, makeTeacher, attemptFor, server,
} from './harness.mjs';
import { sql } from './server.mjs';

let counter = 0;

function openProfile(overrides = {}) {
  counter += 1;
  return {
    profile_id: `p_bulk_test_${counter}_${Date.now().toString(36)}`,
    display_name: `Bulk Student ${counter}`,
    grade: 'Grade 9',
    section: 'BulkSec',
    device_uid: `dev-bulk-${counter}-${Date.now().toString(36)}`,
    app_version: '1.1-test',
    ...overrides,
  };
}

async function registerOpen(profile) {
  const res = await post('/v1/students/register', profile);
  assert.equal(res.status, 200, res.raw);
  return res.body;
}

async function recordAttempt(credential, attempt) {
  const res = await post('/v1/attempts:record', { attempt }, { headers: withDevice(credential) });
  assert.equal(res.status, 200, res.raw);
  return res;
}

async function archivedFlag(studentId) {
  const active = await server();
  const rows = await sql(active.database,
    `SELECT archived_at FROM students WHERE id = ${Number(studentId)}`);
  return rows[0] ?? null;
}

test('bulk archive archives every listed student and audits each one', async () => {
  const teacher = await makeTeacher();
  const a = await registerOpen(openProfile());
  const b = await registerOpen(openProfile());

  const res = await post('/v1/dashboard/students/bulk', {
    action: 'archive',
    student_ids: [a.student_id, b.student_id],
  }, teacher);
  assert.equal(res.status, 200, res.raw);
  assert.equal(res.body.succeeded, 2);
  assert.equal(res.body.failed, 0);
  assert.ok((await archivedFlag(a.student_id))?.archived_at, 'first student archived');
  assert.ok((await archivedFlag(b.student_id))?.archived_at, 'second student archived');

  const active = await server();
  const audit = await sql(active.database,
    `SELECT action, COUNT(*) AS n FROM admin_audit_log WHERE action = 'archive' AND student_id IN (${a.student_id}, ${b.student_id}) GROUP BY action`);
  assert.equal(audit.length, 1);
  assert.equal(Number(audit[0].n), 2, 'one audit row per archived record');
});

test('bulk delete permanently removes eligible AND history-bearing students, per-record', async () => {
  const teacher = await makeTeacher();
  const clean = await registerOpen(openProfile());
  const withHistory = await registerOpen(openProfile());
  await recordAttempt(withHistory.credential, attemptFor(1, { wrong: 1 }));
  const bystander = await registerOpen(openProfile());
  await recordAttempt(bystander.credential, attemptFor(1, { wrong: 3 }));

  const res = await post('/v1/dashboard/students/bulk', {
    action: 'delete',
    confirm: 'DELETE',
    student_ids: [clean.student_id, withHistory.student_id],
  }, teacher);
  assert.equal(res.status, 200, res.raw);
  assert.equal(res.body.succeeded, 2);
  assert.equal(res.body.failed, 0);
  const byId = Object.fromEntries(res.body.results.map((r) => [r.student_id, r]));
  assert.equal(byId[clean.student_id].ok, true);
  assert.equal(byId[withHistory.student_id].ok, true);

  const active = await server();
  for (const id of [clean.student_id, withHistory.student_id]) {
    const gone = await sql(active.database, `SELECT id FROM students WHERE id = ${id}`);
    assert.equal(gone.length, 0, `student ${id} is gone`);
    const orphans = await sql(active.database,
      `SELECT (SELECT COUNT(*) FROM official_attempts WHERE student_id = ${id}) AS attempts,`
      + ` (SELECT COUNT(*) FROM devices WHERE student_id = ${id}) AS devices`);
    assert.equal(Number(orphans[0].attempts), 0, 'no orphaned attempts remain');
    assert.equal(Number(orphans[0].devices), 0, 'no orphaned devices remain');
  }
  const kept = await sql(active.database,
    `SELECT (SELECT COUNT(*) FROM official_attempts WHERE student_id = ${bystander.student_id}) AS attempts`);
  assert.equal(Number(kept[0].attempts), 1, 'unselected student and attempt intact');
});

test('bulk validation: duplicates, missing confirm, bad action and empty lists refuse up front', async () => {
  const teacher = await makeTeacher();
  const a = await registerOpen(openProfile());

  const dup = await post('/v1/dashboard/students/bulk', {
    action: 'archive', student_ids: [a.student_id, a.student_id],
  }, teacher);
  assert.equal(dup.status, 422, dup.raw);
  assert.equal(codeOf(dup), 'MISSING_FIELD');

  const noConfirm = await post('/v1/dashboard/students/bulk', {
    action: 'delete', student_ids: [a.student_id],
  }, teacher);
  assert.equal(noConfirm.status, 422, noConfirm.raw);

  const badAction = await post('/v1/dashboard/students/bulk', {
    action: 'purge', student_ids: [a.student_id],
  }, teacher);
  assert.equal(badAction.status, 422, badAction.raw);

  const empty = await post('/v1/dashboard/students/bulk', {
    action: 'archive', student_ids: [],
  }, teacher);
  assert.equal(empty.status, 422, empty.raw);

  const after = await archivedFlag(a.student_id);
  assert.ok(after && (after.archived_at === null || after.archived_at === undefined),
    'refused requests touched nothing');
});

test('bulk endpoints require teacher authorization', async () => {
  const a = await registerOpen(openProfile());
  const anon = await post('/v1/dashboard/students/bulk', {
    action: 'archive', student_ids: [a.student_id],
  });
  assert.equal(anon.status, 401, anon.raw);
  const asStudent = await post('/v1/dashboard/students/bulk', {
    action: 'archive', student_ids: [a.student_id],
  }, { headers: withDevice(a.credential) });
  assert.equal(asStudent.status, 401, asStudent.raw);
});

test('permanent delete removes history, learning activities and devices atomically', async () => {
  const teacher = await makeTeacher();
  const victim = await registerOpen(openProfile({ display_name: 'Delete With Everything' }));
  await recordAttempt(victim.credential, attemptFor(1, { wrong: 2 }));
  // Learning-activity row inserted directly in the canonical (activity_id)
  // schema the API writes; the endpoint round-trip itself is covered by
  // 34-learning-activity-record.test.js - the delete batch is under test here.
  const activeLA = await server();
  await sql(activeLA.database,
    'INSERT INTO learning_activity_attempts'
      + ' (activity_id, student_id, law_id, session_no, activity_name, activity_type,'
      + '  scoring, payload_hash, details)'
      + ` VALUES ('p1la-${victim.student_id}-1', ${victim.student_id}, 'first', 1, 'lab',`
      + ` 'simulation', 'completion_only', '${'a'.repeat(64)}', '{}')`);
  const bystander = await registerOpen(openProfile());
  await recordAttempt(bystander.credential, attemptFor(1, { wrong: 1 }));

  // A mistyped confirmation deletes nothing (refusal before any mutation).
  const wrong = await del(`/v1/dashboard/students/${victim.student_id}`,
    { headers: teacher.headers, body: { confirm_name: 'Wrong Name' } });
  assert.equal(wrong.status, 422, wrong.raw);
  const active0 = await server();
  const stillThere = await sql(active0.database,
    `SELECT (SELECT COUNT(*) FROM official_attempts WHERE student_id = ${victim.student_id}) AS attempts`);
  assert.equal(Number(stillThere[0].attempts), 1, 'refused delete mutated nothing');

  const done = await del(`/v1/dashboard/students/${victim.student_id}`,
    { headers: teacher.headers, body: { confirm_name: 'Delete With Everything' } });
  assert.equal(done.status, 200, done.raw);

  const active = await server();
  const counts = await sql(active.database,
    'SELECT'
      + ` (SELECT COUNT(*) FROM students WHERE id = ${victim.student_id}) AS students,`
      + ` (SELECT COUNT(*) FROM official_attempts WHERE student_id = ${victim.student_id}) AS attempts,`
      + ` (SELECT COUNT(*) FROM learning_activity_attempts WHERE student_id = ${victim.student_id}) AS la,`
      + ` (SELECT COUNT(*) FROM devices WHERE student_id = ${victim.student_id}) AS devices`);
  assert.deepEqual(
    [Number(counts[0].students), Number(counts[0].attempts), Number(counts[0].la), Number(counts[0].devices)],
    [0, 0, 0, 0],
    'no orphaned student-owned records remain',
  );
  const audit = await sql(active.database,
    `SELECT detail FROM admin_audit_log WHERE action = 'delete' AND student_id = ${victim.student_id}`);
  assert.equal(audit.length, 1, 'deletion is audit-logged');
  assert.equal(audit[0].detail, victim.student_code, 'audit detail is the Student ID only');

  const bystanderKept = await sql(active.database,
    `SELECT (SELECT COUNT(*) FROM official_attempts WHERE student_id = ${bystander.student_id}) AS attempts`);
  assert.equal(Number(bystanderKept[0].attempts), 1, 'bystander intact');
});

test('the removed test-cleanup surface answers 404 like any unknown route', async () => {
  const teacher = await makeTeacher();
  const preview = await get('/v1/dashboard/students/test-accounts/preview', teacher);
  assert.equal(preview.status, 404, preview.raw);
  const cleanup = await post('/v1/dashboard/students/test-cleanup', {
    confirm: 'DELETE_TEST_ACCOUNTS', student_ids: [1],
  }, teacher);
  assert.equal(cleanup.status, 404, cleanup.raw);
});

test('individual delete of an eligible student still works end to end', async () => {
  const teacher = await makeTeacher();
  const a = await registerOpen(openProfile({ display_name: 'Delete Me' }));
  const res = await post('/v1/dashboard/students/bulk', {
    action: 'delete', confirm: 'DELETE', student_ids: [a.student_id],
  }, teacher);
  assert.equal(res.status, 200, res.raw);
  assert.equal(res.body.results[0].ok, true);
});
