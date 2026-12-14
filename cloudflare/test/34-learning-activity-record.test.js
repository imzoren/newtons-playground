/**
 * Learning-activity recording: the endpoint the offline-first client queues
 * simulation/practice completions to (`POST /v1/learning-activity-attempts:record`).
 *
 * This is the round-trip the schema drift hid for so long: the test harness
 * builds a FRESH database from the repo migrations, so the Worker write path
 * must agree with migration 0010 exactly. Before the reconciliation the
 * first SELECT already failed against that schema and no test noticed,
 * because nothing called this endpoint.
 *
 * Pinned properties:
 *  - a scored activity is stored under the credential-resolved student and
 *    reads back through the teacher dashboard with normalized fields;
 *  - a completion-only (not_scored) activity stores without scores;
 *  - replaying the same attempt_id + payload is a safe duplicate, while the
 *    same id with a different payload conflicts (idempotency keys hold);
 *  - no credential / unknown credential is refused wholesale;
 *  - two students' activities stay separate in persistence and dashboard reads.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, codeOf, withDevice, makeTeacher, server,
} from './harness.mjs';
import { sql } from './server.mjs';

let counter = 0;

function openProfile(overrides = {}) {
  counter += 1;
  return {
    profile_id: `p_learning_test_${counter}_${Date.now().toString(36)}`,
    display_name: `Learn Student ${counter}`,
    grade: 'Grade 9',
    section: 'LearnSec',
    device_uid: `dev-learn-${counter}-${Date.now().toString(36)}`,
    app_version: '1.1-test',
    ...overrides,
  };
}

async function registerOpen(profile) {
  const res = await post('/v1/students/register', profile);
  assert.equal(res.status, 200, res.raw);
  return res.body;
}

let laCounter = 0;
function activity(overrides = {}) {
  laCounter += 1;
  return {
    attempt_id: `la-test-${laCounter}-${Date.now().toString(36)}`,
    law_id: 'first',
    session_no: 1,
    activity_name: 'Mock Simulation',
    activity_type: 'simulation',
    not_scored: false,
    score_earned: 4,
    max_score: 5,
    correct_count: 4,
    incorrect_count: 1,
    completion_status: 'completed',
    started_at_ms: 1730000000000,
    completed_at_ms: 1730000600000,
    client_taken_at_ms: 1730000600000,
    app_version: '1.1-test',
    xp_earned: 40,
    metadata: { source: 'test34' },
    ...overrides,
  };
}

async function recordLearning(credential, body) {
  return post('/v1/learning-activity-attempts:record', { activity: body },
    { headers: withDevice(credential) });
}

async function laCount(studentId) {
  const active = await server();
  const rows = await sql(active.database,
    `SELECT COUNT(*) AS n FROM learning_activity_attempts WHERE student_id = ${Number(studentId)}`);
  return Number(rows[0].n);
}

test('a scored learning activity is stored under the credential student and reads back on the dashboard', async () => {
  const teacher = await makeTeacher();
  const student = await registerOpen(openProfile());

  const res = await recordLearning(student.credential, activity());
  assert.equal(res.status, 200, res.raw);
  assert.equal(res.body.results[0].status, 'stored');
  assert.equal(await laCount(student.student_id), 1);

  const dash = await get(`/v1/dashboard/learning-activities/students/${student.student_id}`,
    { headers: teacher.headers });
  assert.equal(dash.status, 200, dash.raw);
  assert.equal(dash.body.activities.length, 1);
  const row = dash.body.activities[0];
  assert.equal(row.pct, 80);
  assert.equal(row.score_earned, 4);
  assert.equal(row.max_score, 5);
  assert.equal(row.activity_name, 'Mock Simulation');
  assert.equal(row.law_id, 'first');
  assert.equal(row.session_no, 1);
});

test('a completion-only learning activity stores without scores', async () => {
  const student = await registerOpen(openProfile());
  const res = await recordLearning(student.credential, activity({
    not_scored: true, score_earned: null, max_score: null,
    correct_count: null, incorrect_count: null,
  }));
  assert.equal(res.status, 200, res.raw);
  assert.equal(res.body.results[0].status, 'stored');
  assert.equal(await laCount(student.student_id), 1);
});

test('replaying the same activity is a duplicate; a changed payload under the same id conflicts', async () => {
  const student = await registerOpen(openProfile());
  const original = activity();

  const first = await recordLearning(student.credential, original);
  assert.equal(first.status, 200, first.raw);
  assert.equal(first.body.results[0].status, 'stored');

  const replay = await recordLearning(student.credential, { ...original });
  assert.equal(replay.status, 200, replay.raw);
  assert.equal(replay.body.results[0].status, 'duplicate');
  assert.equal(await laCount(student.student_id), 1, 'replay stored no second row');

  const changed = await recordLearning(student.credential,
    { ...original, score_earned: 5 });
  assert.equal(changed.status, 409, changed.raw);
  assert.equal(codeOf(changed), 'ATTEMPT_ID_CONFLICT');
  assert.equal(await laCount(student.student_id), 1, 'conflict stored nothing');
});

test('learning recording refuses a missing or unknown device credential', async () => {
  const body = activity();

  const missing = await post('/v1/learning-activity-attempts:record', { activity: body });
  assert.equal(missing.status, 401, missing.raw);
  assert.equal(codeOf(missing), 'ENROLLMENT_REQUIRED');

  const unknown = await recordLearning('not-a-credential', body);
  assert.equal(unknown.status, 401, unknown.raw);
  assert.equal(codeOf(unknown), 'ENROLLMENT_REQUIRED');
});

test('two students\' learning activities stay separate', async () => {
  const teacher = await makeTeacher();
  const a = await registerOpen(openProfile());
  const b = await registerOpen(openProfile());

  const ra = await recordLearning(a.credential, activity({ activity_name: 'A Activity' }));
  assert.equal(ra.status, 200, ra.raw);
  const rb = await recordLearning(b.credential, activity({ activity_name: 'B Activity' }));
  assert.equal(rb.status, 200, rb.raw);

  assert.equal(await laCount(a.student_id), 1);
  assert.equal(await laCount(b.student_id), 1);

  const dashA = await get(`/v1/dashboard/learning-activities/students/${a.student_id}`,
    { headers: teacher.headers });
  assert.equal(dashA.status, 200, dashA.raw);
  assert.deepEqual(dashA.body.activities.map((r) => r.activity_name), ['A Activity']);

  const dashB = await get(`/v1/dashboard/learning-activities/students/${b.student_id}`,
    { headers: teacher.headers });
  assert.equal(dashB.status, 200, dashB.raw);
  assert.deepEqual(dashB.body.activities.map((r) => r.activity_name), ['B Activity']);
});
