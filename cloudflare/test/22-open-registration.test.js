/**
 * Open student registration: POST /v1/students/register.
 *
 * A student registers with a persistent profile_id, display name, grade,
 * section and device_uid - no class code, no PIN, no teacher action. The
 * properties pinned here are the ones the 2026-12-06 repair changed:
 *
 *  - creation issues a credential and mints server identity;
 *  - same-device re-registration is idempotent by profile_id and ROTATES the
 *    credential (the old one stops working immediately);
 *  - a device bound to a different student refuses BEFORE mutating the
 *    existing profile (the 2026-12-03 code updated first, refused second);
 *  - a NEW device for an existing profile gets its OWN live credential
 *    (per-device activation, Phase 1 account decision; the old
 *    one-live-credential supersede rule is retired);
 *  - over-long identifiers are rejected, never truncated into a collision;
 *  - the route is rate limited per caller;
 *  - open students appear in the dashboard directory/results/summary and
 *    their profile endpoint answers 200 (it 404'd on a null class_id);
 *  - disabling a teacher kills their existing sessions immediately.
 */

import test from 'node:test';
import assert from 'node:assert/strict';

import {
  post, get, codeOf, withDevice, makeTeacher, attemptFor, server, isolatedServer,
} from './harness.mjs';
import { sql } from './server.mjs';

let counter = 0;

function openProfile(overrides = {}) {
  counter += 1;
  return {
    profile_id: `p_open_test_${counter}_${Date.now().toString(36)}`,
    display_name: `Open Student ${counter}`,
    grade: 'Grade 9',
    section: 'Mango',
    device_uid: `dev-open-${counter}-${Date.now().toString(36)}`,
    app_version: '1.1-test',
    ...overrides,
  };
}

async function registerOpen(profile) {
  return post('/v1/students/register', profile);
}

async function recordAttempt(credential, attempt) {
  return post('/v1/attempts:record', { attempt }, { headers: withDevice(credential) });
}

test('registers without a class code or PIN and appears in the directory', async () => {
  const teacher = await makeTeacher();
  const profile = openProfile({ display_name: 'Juan Dela Cruz' });

  const registered = await registerOpen(profile);
  assert.equal(registered.status, 200, registered.raw);
  assert.equal(typeof registered.body.student_id, 'number');
  assert.equal(registered.body.profile_id, profile.profile_id);
  assert.equal(registered.body.registration_source, 'open');
  assert.equal(typeof registered.body.credential, 'string');
  assert.ok(registered.body.credential.length >= 32);
  assert.ok(registered.body.created_at, 'registration date is returned');

  const directory = await get('/v1/dashboard/students', teacher);
  assert.equal(directory.status, 200, directory.raw);
  const rows = directory.body.students ?? directory.body;
  const row = rows.find((r) => r.student_id === registered.body.student_id);
  assert.ok(row, 'the open student is in the directory');
  assert.equal(row.student_name, 'Juan Dela Cruz');
  assert.equal(row.student_grade, 'Grade 9');
  assert.equal(row.student_section, 'Mango');
  assert.ok(row.registration_date, 'the directory carries the registration date');

  // The individual profile endpoint must answer for an open student too
  // (regression: it 404'd by looking up classroom sessions for a null class).
  const profileView = await get(`/v1/dashboard/students/${registered.body.student_id}`, teacher);
  assert.equal(profileView.status, 200, profileView.raw);
  assert.equal(profileView.body.student.join_code, null);
  assert.ok(profileView.raw.includes('Juan Dela Cruz'));
});

test('same-device re-registration is idempotent and rotates the credential', async () => {
  const profile = openProfile();
  const first = await registerOpen(profile);
  assert.equal(first.status, 200, first.raw);
  const second = await registerOpen(profile);
  assert.equal(second.status, 200, second.raw);
  assert.equal(second.body.student_id, first.body.student_id);
  assert.notEqual(second.body.credential, first.body.credential, 'the credential rotates');

  const stale = await recordAttempt(first.body.credential, attemptFor(1, { wrong: 1 }));
  assert.equal(stale.status, 401, stale.raw);
  assert.equal(codeOf(stale), 'ENROLLMENT_REQUIRED');

  const fresh = await recordAttempt(second.body.credential, attemptFor(1, { wrong: 1 }));
  assert.equal(fresh.status, 200, fresh.raw);
  assert.equal(fresh.body.results?.[0]?.status, 'stored');
});

test('a device bound elsewhere refuses WITHOUT mutating the profile', async () => {
  const a = openProfile({ display_name: 'Original Name' });
  const b = openProfile({ display_name: 'Other Student' });
  assert.equal((await registerOpen(a)).status, 200);
  assert.equal((await registerOpen(b)).status, 200);

  const conflict = await registerOpen({
    ...a,
    display_name: 'Mutated Name',
    device_uid: b.device_uid,
  });
  assert.equal(conflict.status, 403, conflict.raw);
  assert.equal(codeOf(conflict), 'ENROLLMENT_DEVICE_BOUND');

  const active = await server();
  const rows = await sql(active.database,
    `SELECT display_name FROM students WHERE profile_id = '${a.profile_id}'`);
  assert.equal(rows[0].display_name, 'Original Name', 'the refused call still overwrote the profile');
});

test('a new device gets its own live credential - per-device activation (supersede retired)', async () => {
  // Phase 1 account decision: one active credential per (student, device).
  // Registering/login on a new device must NOT invalidate the student's
  // other devices (pending uploads from either must remain valid), so the
  // old supersede expectation is intentionally reversed here.
  const profile = openProfile();
  const first = await registerOpen(profile);
  assert.equal(first.status, 200, first.raw);

  const second = await registerOpen({ ...profile, device_uid: `${profile.device_uid}-replacement` });
  assert.equal(second.status, 200, second.raw);
  assert.equal(second.body.student_id, first.body.student_id);

  const stillLive = await recordAttempt(first.body.credential, attemptFor(1, { wrong: 1 }));
  assert.equal(stillLive.status, 200, stillLive.raw);

  const fresh = await recordAttempt(second.body.credential, attemptFor(1, { wrong: 1 }));
  assert.equal(fresh.status, 200, fresh.raw);
});

test('missing and over-long identifiers are rejected, never truncated', async () => {
  const missing = await registerOpen(openProfile({ profile_id: '' }));
  assert.equal(missing.status, 422, missing.raw);
  assert.equal(codeOf(missing), 'MISSING_FIELD');

  const overlong = await registerOpen(openProfile({ profile_id: 'p'.repeat(129) }));
  assert.equal(overlong.status, 422, overlong.raw);
  assert.equal(codeOf(overlong), 'MISSING_FIELD');
});

test('registration is rate limited per caller', async () => {
  // A dedicated server with a tiny budget: the default 60/minute is wider
  // than the window when each dispatch takes ~1s, so the loop would race
  // its own window reset. Budget 5 makes the limit observable directly.
  const limited = await isolatedServer({ STUDENT_REGISTER_RATE_LIMIT: '5' });
  try {
    let refusal = null;
    for (let i = 0; i < 12; i += 1) {
      const response = await limited.dispatch('/v1/students/register', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'CF-Connecting-IP': '198.18.77.9',
        },
        body: JSON.stringify(openProfile()),
      });
      if (response.status === 429) {
        refusal = await response.json();
        break;
      }
      assert.equal(response.status, 200, `request ${i} should have been admitted`);
    }
    assert.ok(refusal, 'registration was never rate limited');
    assert.equal(refusal.error.code, 'RATE_LIMITED');
  } finally {
    await limited.dispose();
  }
});

test('the summary counts open students and their results', async () => {
  const teacher = await makeTeacher();
  const before = await get('/v1/dashboard/summary', teacher);
  assert.equal(before.status, 200, before.raw);

  const registered = await registerOpen(openProfile());
  assert.equal(registered.status, 200, registered.raw);
  const recorded = await recordAttempt(registered.body.credential, attemptFor(1, { wrong: 3 }));
  assert.equal(recorded.status, 200, recorded.raw);

  const after = await get('/v1/dashboard/summary', teacher);
  assert.equal(after.status, 200, after.raw);
  assert.equal(after.body.summary.students, before.body.summary.students + 1,
    'the open student is counted in the summary');
  assert.equal(after.body.summary.results, before.body.summary.results + 1,
    'the open attempt is counted in the summary');
});

test('an open student\'s attempt can be reviewed through the dashboard route', async () => {
  const teacher = await makeTeacher();
  const registered = await registerOpen(openProfile());
  assert.equal(registered.status, 200, registered.raw);

  const attempt = attemptFor(1, { wrong: 2 });
  const recorded = await recordAttempt(registered.body.credential, attempt);
  assert.equal(recorded.status, 200, recorded.raw);

  const review = await get(`/v1/dashboard/attempts/${encodeURIComponent(attempt.attempt_id)}`, teacher);
  assert.equal(review.status, 200, review.raw);
  const detail = review.body.attempt;
  assert.equal(detail.class_name, 'Open Registration');
  assert.equal(detail.questions.length, 20);
  // The review UI highlights the learner's pick from selected_idx (the old
  // chosen_index-only read never fired); both keys are sent and must agree.
  const first = detail.questions[0];
  assert.equal(typeof first.selected_idx, 'number');
  assert.equal(first.chosen_index, first.selected_idx);
});

test('disabling a teacher revokes their existing sessions immediately', async () => {
  const teacher = await makeTeacher();
  const alive = await get('/v1/dashboard/summary', teacher);
  assert.equal(alive.status, 200, alive.raw);

  const active = await server();
  await sql(active.database, `UPDATE teachers SET is_disabled = 1 WHERE id = ${teacher.id}`);

  const refused = await get('/v1/dashboard/summary', teacher);
  assert.equal(refused.status, 401, refused.raw);
  assert.equal(codeOf(refused), 'NOT_AUTHENTICATED');
});
