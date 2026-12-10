/**
 * Build a fixtures file for the Godot `--e2e-verify` harness, against a LIVE
 * server.
 *
 * ## WHY THIS EXISTS
 *
 * `scripts/core/e2e_verify.gd` drives the real client HTTP path - the same
 * `Enrollment.enroll`, `authorize` and `submit_protected` the app calls - and
 * needs a class, two roster entries with their per-learner PINs, and four
 * classroom windows laid out in advance. Until now that setup was assumed to be
 * done by hand against a local backend.
 *
 * This does it over HTTP against whatever base URL it is given, so the same
 * harness can be pointed at the deployed Worker. That is the one verification
 * nothing else covers: the SHIPPED CLIENT talking to the SHIPPED SERVER over TLS.
 *
 * ## SECRETS
 *
 * The teacher password is read from `.teacher-secret.local` and never printed.
 * The class PIN and roster PINs this writes ARE printed - they are test
 * fixtures for a class that exists only to be used by this harness, and they are
 * the credentials the harness has to be able to type. Nothing belonging to a real
 * class is touched.
 *
 * Usage:
 *   node scripts/make-e2e-fixtures.mjs [out.json]
 *   NP_BASE_URL=https://... node scripts/make-e2e-fixtures.mjs
 */

import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..');
const OUT = process.argv[2] ?? join(ROOT, '.e2e-fixtures.local.json');

const BASE = (process.env.NP_BASE_URL
  || 'https://newtons-playground.mondigozoren6.workers.dev').replace(/\/+$/, '');
const TEACHER_EMAIL = process.env.NP_TEACHER_EMAIL || 'teacher@newtons-playground.app';

function teacherPassword() {
  if (process.env.NP_TEACHER_PASSWORD) return process.env.NP_TEACHER_PASSWORD;
  const file = join(ROOT, '.teacher-secret.local');
  if (!existsSync(file)) {
    throw new Error('no password source: set NP_TEACHER_PASSWORD or create .teacher-secret.local');
  }
  return readFileSync(file, 'utf8').trim();
}

async function call(method, path, { body, headers = {} } = {}) {
  const init = { method, headers: { ...headers } };
  if (body !== undefined) {
    init.headers['Content-Type'] = 'application/json';
    init.body = JSON.stringify(body);
  }
  const response = await fetch(`${BASE}${path}`, init);
  const raw = await response.text();
  let json = null;
  try { json = JSON.parse(raw); } catch { /* non-JSON is fine */ }
  return { status: response.status, body: json, raw };
}

async function main() {
  const login = await call('POST', '/v1/teacher/login', {
    body: { email: TEACHER_EMAIL, password: teacherPassword() },
  });
  if (login.status !== 200) throw new Error(`teacher login failed ${login.status}`);
  const auth = { Authorization: `Bearer ${login.body.access_token}` };

  const stamp = Date.now();
  const created = await call('POST', '/v1/classes',
    { body: { display_name: `E2E Harness ${stamp}` }, headers: auth });
  if (created.status !== 201) throw new Error(`class create failed ${created.status}`);
  const classId = created.body.class.id;

  const roster = {};
  for (const [name, grade, section] of [['Ana', '9', 'St. Lucia'], ['Bela', '9', 'Magallanes']]) {
    const entry = await call('POST', `/v1/classes/${classId}/roster`, {
      body: { display_name: name, grade, section },
      headers: auth,
    });
    if (entry.status !== 201) throw new Error(`roster create failed ${entry.status}`);
    roster[name] = {
      roster_ref: entry.body.roster_entry.roster_ref,
      pin: entry.body.roster_entry.pin,
      grade,
      section,
    };
  }

  // Four windows, laid out exactly as the harness expects them: two open ones on
  // session 1, one on session 2, and one already closed to prove a closed window
  // refuses an authorization.
  const windows = {};
  const open = (sessionNo) => ({
    opens_at: new Date(Date.now() - 60_000).toISOString(),
    closes_at: new Date(Date.now() + 3_600_000).toISOString(),
    content_session_no: sessionNo,
  });
  const made = {};
  for (const [label, labelText, sessionNo, closed] of [
    ['Period3-A', 'Period 3 A', 1, false],
    ['Period3-B', 'Period 3 B', 1, false],
    ['Session2', 'Session 2', 2, false],
    ['Closed', 'Closed Window', 1, true],
  ]) {
    const window = await call('POST', `/v1/classes/${classId}/classroom-sessions`, {
      body: {
        label: labelText,
        content_session_no: sessionNo,
        opens_at: new Date(Date.now() - 3_600_000).toISOString(),
        closes_at: new Date(closed ? Date.now() - 60_000 : Date.now() + 3_600_000).toISOString(),
        ...(closed ? {} : open(sessionNo)),
      },
      headers: auth,
    });
    if (window.status !== 201) throw new Error(`window ${label} failed ${window.status}`);
    // `session_no` is what a teacher writes on the board and a student types into
    // the app; `id` is the window's row id. Both are here because the harness has to
    // be able to send each of them: the phone sends the session number, and an
    // installed build sends the id.
    made[label] = {
      id: window.body.classroom_session.id,
      pin: window.body.classroom_session.pin,
      session_no: window.body.classroom_session.content_session_no,
    };
  }

  const fixtures = {
    base_url: BASE,
    class_id: classId,
    class_code: created.body.class.class_code,
    enrollment_pin: created.body.enrollment_pin,
    roster,
    windows: made,
  };
  writeFileSync(OUT, `${JSON.stringify(fixtures, null, 2)}\n`);
  console.log(`make-e2e-fixtures - wrote ${OUT}`);
  console.log(`  class      ${fixtures.class_code} (id ${classId})`);
  console.log(`  join PIN   ${fixtures.enrollment_pin}`);
  for (const [name, entry] of Object.entries(roster)) {
    console.log(`  roster     ${name}: ${entry.roster_ref} / PIN ${entry.pin}`);
  }
  for (const [label, window] of Object.entries(windows)) {
    console.log(`  window     ${label}: id ${window.id} / PIN ${window.pin}`);
  }
}

main().catch((error) => {
  console.error(`make-e2e-fixtures - ERROR: ${error.message}`);
  process.exit(1);
});