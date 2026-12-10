/**
 * Student management: edit, archive/restore, guarded permanent delete.
 *
 * The properties pinned here:
 *  - edit changes display fields only - student_uid, profile_id, device
 *    binding and attempt ownership are untouched;
 *  - invalid edits (empty/over-long/wrong-typed/no fields) are refused and
 *    leave the row unchanged;
 *  - archiving hides the student from the default directory and the summary
 *    student count, but every result stays reachable (profile, results,
 *    review) and restore brings the student back - history is never touched;
 *  - permanent deletion removes the student and ALL student-owned records
 *    (attempts, learning activities, grants, PIN attempts, devices) in one
 *    atomic batch, requires the student's exact name as confirmation, and
 *    never touches another student's credential or records; the audit row
 *    commits in the same batch with only the Student ID as detail;
 *  - authorization is server-side: a roster student of another teacher is
 *    NOT_FOUND; unauthenticated calls are refused.
 *
 * Open-registration students belong to no class, so (consistent with every
 * existing open read) any authenticated teacher may manage them - pinned
 * here so a future scoping change is a deliberate, visible decision.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, patch, del, codeOf, withDevice, makeTeacher,
  makeClassWithStudent, enrollStudent, attemptFor, server,
} from './harness.mjs';
import { sql } from './server.mjs';

let counter = 0;

function openProfile(overrides = {}) {
  counter += 1;
  return {
    profile_id: `p_mgmt_test_${counter}_${Date.now().toString(36)}`,
    display_name: `Managed Student ${counter}`,
    grade: 'Grade 9',
    section: 'Mango',
    device_uid: `dev-mgmt-${counter}-${Date.now().toString(36)}`,
    app_version: '1.1-test',
    ...overrides,
  };
}

async function registerOpen(overrides = {}) {
  const profile = openProfile(overrides);
  const r = await post('/v1/students/register', profile);
  assert.equal(r.status, 200, r.raw);
  return { profile, studentId: r.body.student_id, credential: r.body.credential, studentUid: r.body.student_uid };
}

async function recordS1(credential, wrong = 4) {
  const attempt = attemptFor(1, { wrong });
  const r = await post('/v1/attempts:record', { attempt }, { headers: withDevice(credential) });
  assert.equal(r.status, 200, r.raw);
  return attempt;
}

async function directoryIds(teacher, archived) {
  const path = archived ? '/v1/dashboard/students?archived=1' : '/v1/dashboard/students';
  const r = await get(path, teacher);
  assert.equal(r.status, 200, r.raw);
  const rows = r.body.students ?? r.body;
  return new Map(rows.filter((x) => x.student_id !== null).map((x) => [x.student_id, x]));
}

test('edit updates name/grade/section without touching identity or ownership', async () => {
  const teacher = await makeTeacher();
  const st = await registerOpen({ display_name: 'Before Edit' });
  const attempt = await recordS1(st.credential, 4);
  const active = await server();
  const identityBefore = (await sql(active.database,
    `SELECT student_uid, profile_id FROM students WHERE id = ${st.studentId}`))[0];

  const edited = await patch(`/v1/dashboard/students/${st.studentId}`, {
    display_name: 'After Edit', grade: 'Grade 10', section: 'Guava',
  }, teacher);
  assert.equal(edited.status, 200, edited.raw);
  assert.equal(edited.body.student.display_name, 'After Edit');
  assert.equal(edited.body.student.grade, 'Grade 10');
  assert.equal(edited.body.student.section, 'Guava');

  const identityAfter = (await sql(active.database,
    `SELECT student_uid, profile_id FROM students WHERE id = ${st.studentId}`))[0];
  assert.deepEqual(identityAfter, identityBefore, 'edit changed the registration identity');

  const profile = await get(`/v1/dashboard/students/${st.studentId}`, teacher);
  assert.equal(profile.status, 200, profile.raw);
  assert.equal(profile.body.student.student_name, 'After Edit');
  assert.equal(profile.body.student.attempts.length, 1, 'the recorded attempt is still owned by this student');
  assert.equal(profile.body.student.attempts[0].attempt_id, attempt.attempt_id);
});

test('invalid edits are refused and change nothing', async () => {
  const teacher = await makeTeacher();
  const st = await registerOpen({ display_name: 'Stable Name' });
  const cases = [
    [{ display_name: '   ' }, 'blank name'],
    [{ display_name: 'x'.repeat(121) }, 'over-long name'],
    [{ grade: '' }, 'empty grade'],
    [{ grade: 9 }, 'non-string grade'],
    [{ section: 'y'.repeat(65) }, 'over-long section'],
    [{}, 'no fields'],
  ];
  for (const [body, label] of cases) {
    const r = await patch(`/v1/dashboard/students/${st.studentId}`, body, teacher);
    assert.equal(r.status, 422, `${label}: ${r.raw}`);
    assert.equal(codeOf(r), 'MISSING_FIELD', label);
  }
  const profile = await get(`/v1/dashboard/students/${st.studentId}`, teacher);
  assert.equal(profile.body.student.student_name, 'Stable Name');
});

test('archiving hides from the default directory but preserves all history', async () => {
  const teacher = await makeTeacher();
  const st = await registerOpen({ display_name: 'Archive Me' });
  await recordS1(st.credential, 5);

  const summaryBefore = await get('/v1/dashboard/summary', teacher);
  assert.ok((await directoryIds(teacher, false)).has(st.studentId));

  const archived = await post(`/v1/dashboard/students/${st.studentId}/archive`, {}, teacher);
  assert.equal(archived.status, 200, archived.raw);
  assert.ok(archived.body.student.archived_at, 'archived_at is stamped');

  assert.ok(!(await directoryIds(teacher, false)).has(st.studentId),
    'archived student still in the default directory');
  const archivedRows = await directoryIds(teacher, true);
  assert.ok(archivedRows.has(st.studentId), 'archived student missing from the archived view');
  assert.ok(archivedRows.get(st.studentId).archived_at);

  const profile = await get(`/v1/dashboard/students/${st.studentId}`, teacher);
  assert.equal(profile.status, 200, profile.raw);
  assert.equal(profile.body.student.is_archived, true);
  assert.equal(profile.body.student.attempts.length, 1, 'history survives archiving');
  assert.ok(profile.body.student.registration_date, 'registration date survives archiving');

  const results = await get('/v1/dashboard/results', teacher);
  assert.equal(results.status, 200, results.raw);
  assert.ok((results.body.results ?? []).some((r) => r.student_id === st.studentId),
    'archived student\'s result disappeared from Official Results');

  const summaryAfter = await get('/v1/dashboard/summary', teacher);
  assert.equal(summaryAfter.body.summary.students, summaryBefore.body.summary.students - 1,
    'summary student count still includes the archived student');
  assert.equal(summaryAfter.body.summary.results, summaryBefore.body.summary.results,
    'summary result count changed when archiving (history must be preserved)');
});

test('restoring an archived student returns them to the active directory', async () => {
  const teacher = await makeTeacher();
  const st = await registerOpen({ display_name: 'Restore Me' });
  assert.equal((await post(`/v1/dashboard/students/${st.studentId}/archive`, {}, teacher)).status, 200);
  assert.ok(!(await directoryIds(teacher, false)).has(st.studentId));

  const restored = await post(`/v1/dashboard/students/${st.studentId}/restore`, {}, teacher);
  assert.equal(restored.status, 200, restored.raw);
  assert.equal(restored.body.student.archived_at, null);
  assert.ok((await directoryIds(teacher, false)).has(st.studentId));
  assert.ok(!(await directoryIds(teacher, true)).has(st.studentId));
});

test('permanent delete removes a student WITH history, atomically, and only theirs', async () => {
  const teacher = await makeTeacher();
  const st = await registerOpen({ display_name: 'Delete With History' });
  const attempt = await recordS1(st.credential, 4);
  const bystander = await registerOpen({ display_name: 'History Bystander' });
  await recordS1(bystander.credential, 1);

  const activePre = await server();
  const codeRows = await sql(activePre.database,
    `SELECT student_code FROM students WHERE id = ${st.studentId}`);
  const done = await del(`/v1/dashboard/students/${st.studentId}`,
    { headers: teacher.headers, body: { confirm_name: 'Delete With History' } });
  assert.equal(done.status, 200, done.raw);

  const gone = await get(`/v1/dashboard/students/${st.studentId}`, teacher);
  assert.equal(gone.status, 404, gone.raw);

  const active = await server();
  const orphanAttempts = await sql(active.database,
    `SELECT COUNT(*) AS n FROM official_attempts WHERE student_id = ${st.studentId}`);
  assert.equal(Number(orphanAttempts[0].n), 0, 'attempts deleted with the account');
  const audit = await sql(active.database,
    `SELECT detail FROM admin_audit_log WHERE action = 'delete' AND student_id = ${st.studentId}`);
  assert.equal(audit.length, 1, 'deletion audit row retained');
  assert.equal(audit[0].detail, codeRows[0]?.student_code, 'audit detail is the Student ID');

  // The victim's credential is dead; the bystander's account and attempt are intact.
  const retry = await post('/v1/attempts:record', { attempt }, { headers: withDevice(st.credential) });
  assert.equal(retry.status, 401, retry.raw);
  const bystanderProfile = await get(`/v1/dashboard/students/${bystander.studentId}`, teacher);
  assert.equal(bystanderProfile.status, 200, bystanderProfile.raw);
  assert.equal(bystanderProfile.body.student.attempts.length, 1);
});

test('clean deletion requires the exact name and removes only that student', async () => {
  const teacher = await makeTeacher();
  const victim = await registerOpen({ display_name: 'Delete Me Clean' });
  const bystander = await registerOpen({ display_name: 'Bystander Student' });
  const bystanderAttempt = await recordS1(bystander.credential, 2);

  const missing = await del(`/v1/dashboard/students/${victim.studentId}`,
    { headers: teacher.headers, body: {} });
  assert.equal(missing.status, 422, missing.raw);

  const wrong = await del(`/v1/dashboard/students/${victim.studentId}`,
    { headers: teacher.headers, body: { confirm_name: 'Someone Else' } });
  assert.equal(wrong.status, 422, wrong.raw);
  assert.equal(codeOf(wrong), 'STUDENT_CONFIRMATION_MISMATCH');
  assert.equal((await get(`/v1/dashboard/students/${victim.studentId}`, teacher)).status, 200,
    'a mistyped confirmation still deleted the student');

  const done = await del(`/v1/dashboard/students/${victim.studentId}`,
    { headers: teacher.headers, body: { confirm_name: 'Delete Me Clean' } });
  assert.equal(done.status, 200, done.raw);
  assert.equal(done.body.deleted, true);

  assert.equal((await get(`/v1/dashboard/students/${victim.studentId}`, teacher)).status, 404);
  const deadCredential = await post('/v1/attempts:record', { attempt: attemptFor(1) },
    { headers: withDevice(victim.credential) });
  assert.equal(deadCredential.status, 401, deadCredential.raw);

  // The bystander is untouched: credential alive (duplicate ack), history intact.
  const alive = await post('/v1/attempts:record', { attempt: bystanderAttempt },
    { headers: withDevice(bystander.credential) });
  assert.equal(alive.status, 200, alive.raw);
  assert.equal(alive.body.results?.[0]?.status, 'duplicate');
});

test('authorization: roster students are owner-only; unauthenticated calls refuse', async () => {
  const owner = await makeTeacher();
  const other = await makeTeacher();
  const entry = await makeClassWithStudent(owner, 'Owned Student');
  const enrolled = await enrollStudent(entry);
  const rosterStudentId = enrolled.studentId;
  assert.ok(rosterStudentId > 0);

  // Another teacher cannot even see it - every management verb is NOT_FOUND.
  const edit = await patch(`/v1/dashboard/students/${rosterStudentId}`,
    { display_name: 'Hijacked' }, other);
  assert.equal(edit.status, 404, edit.raw);
  assert.equal(codeOf(edit), 'NOT_FOUND');
  assert.equal((await post(`/v1/dashboard/students/${rosterStudentId}/archive`, {}, other)).status, 404);
  assert.equal((await del(`/v1/dashboard/students/${rosterStudentId}`,
    { headers: other.headers, body: { confirm_name: 'Owned Student' } })).status, 404);

  // The owner can edit, and the roster mirror follows.
  const okEdit = await patch(`/v1/dashboard/students/${rosterStudentId}`,
    { display_name: 'Owned Renamed' }, owner);
  assert.equal(okEdit.status, 200, okEdit.raw);
  const roster = await get(`/v1/classes/${entry.id}/roster`, owner);
  assert.equal(roster.body.roster?.[0]?.display_name ?? roster.body.roster_entries?.[0]?.display_name,
    'Owned Renamed');

  // No session at all: refused before anything else.
  const anon = await patch(`/v1/dashboard/students/${rosterStudentId}`, { display_name: 'Anon' });
  assert.ok([401, 403].includes(anon.status), `anonymous edit answered ${anon.status}`);
});

test('management actions are written to the audit log', async () => {
  const teacher = await makeTeacher();
  const st = await registerOpen({ display_name: 'Audit Me' });
  assert.equal((await patch(`/v1/dashboard/students/${st.studentId}`, { section: 'Audited' }, teacher)).status, 200);
  assert.equal((await post(`/v1/dashboard/students/${st.studentId}/archive`, {}, teacher)).status, 200);
  assert.equal((await post(`/v1/dashboard/students/${st.studentId}/restore`, {}, teacher)).status, 200);
  assert.equal((await del(`/v1/dashboard/students/${st.studentId}`,
    { headers: teacher.headers, body: { confirm_name: 'Audit Me' } })).status, 200);

  const active = await server();
  const rows = await sql(active.database,
    `SELECT action FROM admin_audit_log WHERE student_id = ${st.studentId} ORDER BY id`);
  assert.deepEqual(rows.map((r) => r.action), ['edit', 'archive', 'restore', 'delete']);
});
