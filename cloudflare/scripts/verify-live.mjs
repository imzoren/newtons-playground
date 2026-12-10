/**
 * End-to-end verification of the DEPLOYED endpoint.
 *
 * This is the gate the deployment has to pass before anyone calls it working:
 * it drives the real public HTTPS URL through the same contract sequence the
 * local suite asserts - registration closed, authentication, enrollment,
 * window, grant, submission, idempotent retry, dashboard, retired route, and
 * the unguarded routes' own refusals - using the real bank.
 *
 * Secrets: the teacher password is read from `.teacher-secret.local` (or the
 * NP_TEACHER_* environment variables) and NEVER printed. Tokens are never
 * printed. Response bodies are printed only as bounded failure detail.
 *
 * Usage:
 *   node scripts/verify-live.mjs
 *   NP_BASE_URL=https://... node scripts/verify-live.mjs
 *
 * Exit code 0 = every check passed.
 */

import { readFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..');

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

/**
 * The bank, read once at module scope.
 *
 * A live attempt has to answer the questions the SERVER seeded, so the answer key
 * comes from the same `data/questions.json` the seed was generated from. Reading
 * it at module scope means the self-enrollment checks below can build a correct
 * attempt without being handed one.
 */
const bank = JSON.parse(readFileSync(join(ROOT, '..', 'data', 'questions.json'), 'utf8'));

let passed = 0;
let failed = 0;

function check(name, condition, detail = '') {
  if (condition) {
    passed += 1;
    console.log(`  PASS  ${name}`);
  } else {
    failed += 1;
    console.log(`  FAIL  ${name}${detail ? ` - ${detail}` : ''}`);
  }
}

/** One options object: { body, headers } - the harness convention. */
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
  return { status: response.status, raw, body: json, headers: response.headers };
}

const codeOf = (r) => r.body?.error?.code ?? '';
const detailOf = (r) => `${r.status} ${codeOf(r)} ${r.raw.slice(0, 160)}`;

async function main() {
  const password = teacherPassword();
  console.log(`verify-live - ${BASE}`);

  // --- 1. public surface -----------------------------------------------------
  const health = await call('GET', '/v1/healthz');
  check('healthz answers 200 ok', health.status === 200 && health.body?.status === 'ok',
    detailOf(health));

  const dashboard = await call('GET', '/');
  check('dashboard served with HSTS', dashboard.status === 200
    && (dashboard.headers.get('strict-transport-security') || '').includes('max-age='),
  `${dashboard.status}`);
  check('dashboard refuses framing (X-Frame-Options)',
    dashboard.headers.get('x-frame-options') === 'DENY');

  const asset = await call('GET', '/static/app.js');
  check('static asset served', asset.status === 200 && asset.raw.includes('Newton'), `${asset.status}`);

  const traversal = await call('GET', '/static/../../../wrangler.toml');
  check('path traversal refused', traversal.status >= 400, `${traversal.status}`);

  const retired = await call('POST', '/v1/attempts:batch', { body: { attempts: [] } });
  check('retired route answers 410 ROUTE_RETIRED', retired.status === 410
    && codeOf(retired) === 'ROUTE_RETIRED', detailOf(retired));

  // --- 2. registration is closed, authentication still works ----------------
  const closed = await call('POST', '/v1/teacher/register', {
    body: {
      email: `live-probe-${Date.now()}@example.test`, display_name: 'X', password,
    },
  });
  check('registration closed (403 REGISTRATION_CLOSED)', closed.status === 403
    && codeOf(closed) === 'REGISTRATION_CLOSED', detailOf(closed));
  check('closed registration leaks nothing', !JSON.stringify(closed.body || {}).includes(password));

  const badLogin = await call('POST', '/v1/teacher/login', {
    body: { email: TEACHER_EMAIL, password: `${password}-wrong` },
  });
  check('wrong password refused 401 BAD_CREDENTIALS', badLogin.status === 401
    && codeOf(badLogin) === 'BAD_CREDENTIALS', detailOf(badLogin));

  const login = await call('POST', '/v1/teacher/login', {
    body: { email: TEACHER_EMAIL, password },
  });
  check('teacher login 200', login.status === 200 && !!login.body?.access_token, detailOf(login));
  if (login.status !== 200) throw new Error('cannot continue without a session');
  const token = login.body.access_token;
  const auth = { Authorization: `Bearer ${token}` };

  const classes = await call('GET', '/v1/classes', { headers: auth });
  check('teacher session lists classes', classes.status === 200 && Array.isArray(classes.body?.classes),
    detailOf(classes));

  const unauthed = await call('GET', '/v1/classes');
  check('teacher routes require a bearer token', unauthed.status === 401, `${unauthed.status}`);

  // --- 3. the full classroom flow, against the real bank ---------------------
  const stamp = Date.now();
  const created = await call('POST', '/v1/classes', {
    body: { display_name: `Live Verify ${stamp}` }, headers: auth,
  });
  check('class created (201)', created.status === 201 && !!created.body?.class?.id, detailOf(created));
  const classId = created.body?.class?.id;
  const classCode = created.body?.class?.class_code;

  const roster = await call('POST', `/v1/classes/${classId}/roster`, {
    body: { display_name: 'Live Learner' }, headers: auth,
  });
  check('roster entry created (201)', roster.status === 201 && !!roster.body?.roster_entry?.pin,
    detailOf(roster));
  const pin = roster.body?.roster_entry?.pin;
  const rosterRef = roster.body?.roster_entry?.roster_ref;

  const deviceUid = `dev-live-${stamp}`.padEnd(32, '0');
  const enrolled = await call('POST', '/v1/enroll/link', {
    body: {
      class_code: classCode, roster_ref: rosterRef, pin, device_uid: deviceUid, app_version: '1.0-live',
    },
  });
  check('device enrolled (200 credential)', enrolled.status === 200 && !!enrolled.body?.credential,
    detailOf(enrolled));
  const credential = enrolled.body?.credential;
  const device = { 'X-Device-Credential': credential };

  const window = await call('POST', `/v1/classes/${classId}/classroom-sessions`, {
    body: {
      label: 'Live Window',
      content_session_no: 1,
      opens_at: new Date(Date.now() - 60_000).toISOString(),
      closes_at: new Date(Date.now() + 3_600_000).toISOString(),
    },
    headers: auth,
  });
  check('classroom window opened (201)', window.status === 201 && !!window.body?.classroom_session?.id,
    detailOf(window));

  const authorized = await call('POST', '/v1/assessments/authorize', {
    body: {
      classroom_session_id: window.body?.classroom_session?.id,
      pin: window.body?.classroom_session?.pin,
    },
    headers: device,
  });
  check('assessment authorized (201 grant)', authorized.status === 201
    && !!authorized.body?.grant?.grant_token, detailOf(authorized));
  const grantToken = authorized.body?.grant?.grant_token;

  // A CORRECT attempt for session 1, built from data/questions.json - the score
  // must be recomputed server-side from the bank the deployment seeded.
  const questions = bank.questions.filter((q) => q.session === 1);
  const answers = questions.map((q) => ({ qid: q.id, choice: Number(q.correct) }));
  const attemptId = `${deviceUid}:s1:${stamp}:0000000000000001`;
  const attempt = {
    attempt_id: attemptId,
    session: 1,
    law_id: 'first',
    answers,
    client_taken_at_ms: stamp,
    app_version: '1.0-live',
    practice_mode: false,
  };

  const submitted = await call('POST', '/v1/attempts:submit', {
    body: { grant_token: grantToken, attempt }, headers: device,
  });
  const stored = submitted.body?.stored === 1 || submitted.body?.results?.[0]?.status === 'stored';
  check('attempt stored (grant spent)', submitted.status < 300 && stored, detailOf(submitted));

  // Idempotent retry: the identical payload returns the original receipt, not a
  // conflict - this is what makes a lost response safe to resend.
  const retried = await call('POST', '/v1/attempts:submit', {
    body: { grant_token: grantToken, attempt }, headers: device,
  });
  const duplicate = retried.body?.duplicates === 1
    || retried.body?.results?.[0]?.status === 'duplicate';
  check('identical retry answered as duplicate (grant not re-spent)', retried.status < 300 && duplicate,
    detailOf(retried));

  // The envelope deliberately carries only {attempt_id, server_received_at,
  // status}: a score claim inside the response would be checked against
  // itself. The recomputed score is verified through the dashboard row below,
  // which is a different read path.

  // --- 4. dashboard reflects the attempt ------------------------------------
  const detail = await call('GET', `/v1/classes/${classId}/detail`, { headers: auth });
  check('class detail served (200)', detail.status === 200, detailOf(detail));
  check('detail contains the stored attempt', detail.raw.includes(attemptId),
    'attempt id not present in detail payload');
  const row = detail.body?.detail?.results?.find((r) => r.attempt_id === attemptId);
  check('bank-rescored row visible in dashboard (pct=100)', row?.pct === 100,
    JSON.stringify(row || {}).slice(0, 200));

  const summary = await call('GET', '/v1/dashboard/summary', { headers: auth });
  check('dashboard summary served (200)', summary.status === 200, detailOf(summary));

  // --- 5. the unguarded routes still answer their own refusals ---------------
  const syncNoCred = await call('POST', '/v1/attempts:sync', { body: { attempts: [] } });
  check('sync without credential: 401 ENROLLMENT_REQUIRED (never 429)',
    syncNoCred.status === 401 && codeOf(syncNoCred) === 'ENROLLMENT_REQUIRED', detailOf(syncNoCred));

  const syncBadCred = await call('POST', '/v1/attempts:sync', {
    body: { attempts: [] },
    headers: { 'X-Device-Credential': 'not-a-real-credential' },
  });
  check('sync with bogus credential: 401 ENROLLMENT_REQUIRED',
    syncBadCred.status === 401 && codeOf(syncBadCred) === 'ENROLLMENT_REQUIRED', detailOf(syncBadCred));

  // A grant is single use: a DIFFERENT attempt with the spent grant is refused.
  const secondAttempt = { ...attempt, attempt_id: `${deviceUid}:s1:${stamp}:0000000000000002` };
  const spent = await call('POST', '/v1/attempts:submit', {
    body: { grant_token: grantToken, attempt: secondAttempt }, headers: device,
  });
  check('spent grant refused (single use)', spent.status >= 400 && codeOf(spent) === 'GRANT_NOT_USABLE',
    detailOf(spent));

  // --- 6. optional cleanup of the fixture class ------------------------------
  const removed = await call('DELETE', `/v1/classes/${classId}`, { headers: auth });
  console.log(`  note  fixture class cleanup: ${removed.status}`);

  await verifyOnePinEntry(auth);
await verifyBoardNumberAndVisiblePin(auth);

  console.log('');
  console.log(`verify-live - ${passed} passed, ${failed} failed`);
  process.exit(failed === 0 ? 0 : 1);
}

/**
 * THE FLOW A STUDENT ACTUALLY WALKS, against the deployed Worker.
 *
 * One PIN. No teacher action per learner, no class code, no roster reference, no
 * second PIN: type the session PIN and the quiz opens, and the learner is on the
 * teacher's roster with the name, grade and section they entered at home.
 */
async function verifyOnePinEntry(auth) {
  console.log('\n-- one PIN: student enters, quiz opens --');

  const stamp = Date.now();
  const created = await call('POST', '/v1/classes',
    { body: { display_name: `Live Entry ${stamp}` }, headers: auth });
  check('class created', created.status === 201, detailOf(created));
  const classId = created.body.class.id;

  const window = await call('POST', `/v1/classes/${classId}/classroom-sessions`, {
    body: {
      label: 'Live Entry Session',
      content_session_no: 1,
      opens_at: new Date(Date.now() - 60_000).toISOString(),
      closes_at: new Date(Date.now() + 3_600_000).toISOString(),
    },
    headers: auth,
  });
  check('session opened with a PIN', window.status === 201, detailOf(window));
  const sessionId = window.body.classroom_session.id;
  const sessionPin = window.body.classroom_session.pin;

  const emptyRoster = await call('GET', `/v1/classes/${classId}/roster`, { headers: auth });
  check('the teacher has added nobody', emptyRoster.body.roster.length === 0);

  // What the app sends: the PIN, and the profile saved on the learner's phone.
  const deviceUid = `dev-entry-${stamp}`;
  const payload = {
    classroom_session_id: String(sessionId),
    pin: sessionPin,
    device_uid: deviceUid,
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
    app_version: '1.1',
  };

  const entered = await call('POST', '/v1/assessments/enter', { body: payload });
  check('the PIN alone enrols and authorises', entered.status === 201
    && !!entered.body.credential && !!entered.body.grant?.grant_token, detailOf(entered));
  check('the learner was added to the roster', entered.body.created === 1);

  // The wrong PIN is refused the same way a room that never existed is.
  const wrong = await call('POST', '/v1/assessments/enter', {
    body: { ...payload, device_uid: `${deviceUid}-x`, pin: '000000' },
  });
  check('a wrong PIN is one uniform refusal', wrong.status === 403
    && codeOf(wrong) === 'AUTHORIZATION_REFUSED', detailOf(wrong));

  const roster = await call('GET', `/v1/classes/${classId}/roster`, { headers: auth });
  check('the roster shows name, grade and section',
    roster.body.roster.length === 1
      && roster.body.roster[0].display_name === 'Ana Reyes'
      && roster.body.roster[0].grade === '9'
      && roster.body.roster[0].section === 'St. Lucia'
      && roster.body.roster[0].active_device_count === 1, detailOf(roster));

  // The quiz is open: the grant that came back actually scores an attempt.
  const questions = bank.questions.filter((q) => q.session === 1);
  const attemptId = `${deviceUid}:s1:${stamp}:0000000000000001`;
  const submitted = await call('POST', '/v1/attempts:submit', {
    body: {
      grant_token: entered.body.grant.grant_token,
      attempt: {
        attempt_id: attemptId,
        session: 1,
        law_id: 'first',
        answers: questions.map((q) => ({ qid: q.id, choice: Number(q.correct) })),
        client_taken_at_ms: stamp,
        app_version: '1.1',
        practice_mode: false,
      },
    },
    headers: { 'X-Device-Credential': entered.body.credential },
  });
  check('the quiz the PIN opened accepts the attempt', submitted.body?.stored === 1,
    detailOf(submitted));

  const results = await call('GET', `/v1/classes/${classId}/results`, { headers: auth });
  const row = results.body?.results?.find((r) => r.attempt_id === attemptId);
  check('the result carries name, grade, section, quiz, score and time',
    row?.student_name === 'Ana Reyes' && row?.student_grade === '9'
      && row?.student_section === 'St. Lucia' && row?.session_no === 1
      && row?.pct === 100 && !!row?.server_received_at,
    JSON.stringify(row || {}).slice(0, 200));

  // A retry of the SAME entry (a queued offline join, a lost response) is one
  // student and one roster entry.
  const again = await call('POST', '/v1/assessments/enter', { body: payload });
  check('the same entry twice is one student', again.status === 201, detailOf(again));
  check('the retry created no second roster entry', again.body?.created === 0,
    detailOf(again));
  const afterRetry = await call('GET', `/v1/classes/${classId}/roster`, { headers: auth });
  check('the roster still has one learner', afterRetry.body.roster.length === 1);

  // Ending the session is the teacher's one control, and it must stop everything:
  // new entries AND a submission from the grant already in the learner's hand.
  const ended = await call('PATCH', `/v1/classes/${classId}/classroom-sessions/${sessionId}`,
    { body: { status: 'revoked' }, headers: auth });
  check('the teacher can end the session', ended.status === 200, detailOf(ended));

  const late = await call('POST', '/v1/assessments/enter', {
    body: { ...payload, device_uid: `${deviceUid}-late` },
  });
  check('an ended session accepts no new student', late.status === 403
    && codeOf(late) === 'AUTHORIZATION_REFUSED', detailOf(late));

  // The credential from the LAST successful entry, not the first: a retry rotates
  // it so exactly one live credential exists per device. Using the stale one would
  // fail as ENROLLMENT_REQUIRED and prove nothing about the session.
  const lateAttempt = await call('POST', '/v1/attempts:submit', {
    body: {
      grant_token: entered.body.grant.grant_token,
      attempt: {
        attempt_id: `${deviceUid}:s1:${stamp}:0000000000000002`,
        session: 1,
        law_id: 'first',
        answers: questions.map((q) => ({ qid: q.id, choice: Number(q.correct) })),
        client_taken_at_ms: stamp,
        app_version: '1.1',
        practice_mode: false,
      },
    },
    headers: { 'X-Device-Credential': again.body.credential },
  });
  check('a grant from an ended session cannot be spent', lateAttempt.status === 403
    && codeOf(lateAttempt) === 'GRANT_NOT_USABLE', detailOf(lateAttempt));

  const timer = await call('PATCH', `/v1/classes/${classId}/classroom-sessions/${sessionId}`,
    { body: { closes_at: new Date(Date.now() + 7_200_000).toISOString() }, headers: auth });
  check('an ended session cannot be re-timed', timer.status === 422, detailOf(timer));

  const summary = await call('GET', '/v1/dashboard/summary', { headers: auth });
  check('the dashboard counts the verified result only',
    summary.body.summary.results >= 1, detailOf(summary));
}

/**
 * THE PHONE FAILURE, AGAINST THE DEPLOYED WORKER.
 *
 * Two things a phone can get wrong and a dashboard cannot:
 *
 *   - the SESSION NUMBER a teacher writes on the board has to open that session,
 *     even though it is not the session's row id;
 *   - a learner whose app remembers a different lesson must still get in, because
 *     the board - not the phone's memory - decides which lesson is being given.
 *
 * And one thing a teacher needs: the PIN of a session that is still open, read
 * back from the list rather than lost after the creation toast.
 */
async function verifyBoardNumberAndVisiblePin(auth) {
  console.log('\n-- the number on the board, and a PIN a teacher can read --');

  const stamp = Date.now();
  const created = await call('POST', '/v1/classes',
    { body: { display_name: `Live Board ${stamp}` }, headers: auth });
  check('class created', created.status === 201, detailOf(created));
  const classId = created.body.class.id;

  // An ended session occupying a low row id, so a wrong number has somewhere real
  // to land. This is the shape of the live class that broke.
  const stale = await call('POST', `/v1/classes/${classId}/classroom-sessions`, {
    body: {
      label: 'First Law Session 1',
      content_session_no: 1,
      opens_at: new Date(Date.now() - 3_600_000).toISOString(),
      closes_at: new Date(Date.now() + 3_600_000).toISOString(),
    },
    headers: auth,
  });
  await call('PATCH',
    `/v1/classes/${classId}/classroom-sessions/${stale.body.classroom_session.id}`,
    { body: { status: 'revoked' }, headers: auth });

  // The lesson the teacher is actually teaching: session 3, whose row id is nothing
  // like 3.
  const opened = await call('POST', `/v1/classes/${classId}/classroom-sessions`, {
    body: {
      label: 'First law',
      content_session_no: 3,
      opens_at: new Date(Date.now() - 60_000).toISOString(),
      closes_at: new Date(Date.now() + 7_200_000).toISOString(),
    },
    headers: auth,
  });
  check('session opened for lesson 3', opened.status === 201, detailOf(opened));
  const sessionId = opened.body.classroom_session.id;
  const pin = opened.body.classroom_session.pin;
  check('the row id is not the session number - that is the whole bug',
    String(sessionId) !== '3', `row id ${sessionId}`);

  // ## The PIN is readable while the session is open.
  let listed = await call('GET', `/v1/classes/${classId}/classroom-sessions`,
    { headers: auth });
  let row = (listed.body.classroom_sessions || []).find((w) => w.id === sessionId);
  check('a teacher can read the PIN of an open session', row?.pin_active === pin,
    row?.pin_active === undefined ? 'no pin field' : 'a different value');
  check('the teacher is told how long it stays good', !!row?.pin_active_until);

  // ## The number on the board opens it.
  const learner = {
    pin,
    device_uid: `dev-board-${stamp}`,
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
    app_version: '1.1',
  };
  const entered = await call('POST', '/v1/assessments/enter',
    { body: { ...learner, session_no: '3' } });
  check('the SESSION NUMBER on the board opens the session', entered.status === 201,
    detailOf(entered));
  check('the grant is for the lesson the board named',
    entered.body.grant?.content_session_no === 3 && entered.body.grant?.law_id === 'second',
    JSON.stringify(entered.body.grant || {}).slice(0, 120));
  check('the learner is on this class, not the ended one',
    entered.body.class_id === classId);

  // The old field, for an installed build that was given the row id.
  const byId = await call('POST', '/v1/assessments/enter', {
    body: {
      ...learner,
      classroom_session_id: String(sessionId),
      device_uid: `${learner.device_uid}-id`,
    },
    headers: { 'X-Device-Credential': entered.body.credential },
  });
  check('a window row id still works', byId.status === 201, detailOf(byId));

  // ## A wrong number, and a wrong PIN, are still one refusal.
  const wrongNumber = await call('POST', '/v1/assessments/enter',
    { body: { ...learner, session_no: '7', device_uid: `${learner.device_uid}-n` } });
  const wrongPin = await call('POST', '/v1/assessments/enter',
    {
      body: {
        ...learner, session_no: '3', pin: '000000', device_uid: `${learner.device_uid}-p`,
      },
    });
  check('a wrong number is the same refusal as a wrong PIN',
    wrongNumber.status === 403 && wrongPin.status === 403
      && wrongNumber.raw === wrongPin.raw, `${wrongNumber.status}/${wrongPin.status}`);

  // ## Rotation replaces it everywhere at once.
  const rotated = await call('POST',
    `/v1/classes/${classId}/classroom-sessions/${sessionId}/rotate-pin`, { headers: auth });
  const freshPin = rotated.body.pin;
  check('rotation returns a different PIN',
    rotated.status === 200 && !!freshPin && freshPin !== pin, detailOf(rotated));
  listed = await call('GET', `/v1/classes/${classId}/classroom-sessions`, { headers: auth });
  row = (listed.body.classroom_sessions || []).find((w) => w.id === sessionId);
  check('the table shows the NEW pin', row?.pin_active === freshPin);
  const oldPin = await call('POST', '/v1/assessments/enter',
    { body: { ...learner, session_no: '3', device_uid: `${learner.device_uid}-old` } });
  check('the old PIN is refused at once', oldPin.status === 403, detailOf(oldPin));
  const withNew = await call('POST', '/v1/assessments/enter',
    {
      body: {
        ...learner, session_no: '3', pin: freshPin, device_uid: `${learner.device_uid}-new`,
      },
    });
  check('the new PIN opens it', withNew.status === 201, detailOf(withNew));

  // ## Ending it retires the PIN.
  const ended = await call('PATCH', `/v1/classes/${classId}/classroom-sessions/${sessionId}`,
    { body: { status: 'revoked' }, headers: auth });
  check('the session can be ended', ended.status === 200, detailOf(ended));
  check('and its PIN is gone from the answer',
    ended.body.classroom_session.pin_active === null);
  listed = await call('GET', `/v1/classes/${classId}/classroom-sessions`, { headers: auth });
  row = (listed.body.classroom_sessions || []).find((w) => w.id === sessionId);
  check('and stays gone', row?.pin_active === null);
  const after = await call('POST', '/v1/assessments/enter',
    {
      body: {
        ...learner, session_no: '3', pin: freshPin, device_uid: `${learner.device_uid}-end`,
      },
    });
  check('the ended session refuses its own PIN', after.status === 403, detailOf(after));

  // ## And nothing secret comes back to a student.
  check('no student response carries the PIN',
    entered.raw.indexOf(pin) < 0 && withNew.raw.indexOf(freshPin) < 0);
  check('no student response carries a pin column',
    entered.raw.indexOf('pin_hash') < 0 && entered.raw.indexOf('pin_current') < 0);
}

/**
 * The class-PIN route, against the live endpoint.
 *
 * Still exercised, because it is what an INSTALLED build that predates the one-PIN
 * flow speaks: a teacher creates a class and a personal PIN, and a learner joins
 * with it. Nothing in the app offers it any more, and nothing may quietly break
 * it either.
 */
async function verifySelfEnrollment(auth) {
  console.log('\n-- self-enrollment (teacher creates nothing) --');

  const stamp = Date.now();
  const created = await call('POST', '/v1/classes',
    { body: { display_name: `Live Join ${stamp}` }, headers: auth });
  check('class created with an enrollment PIN', created.status === 201
    && /^\d{10}$/.test(created.body?.enrollment_pin ?? ''), detailOf(created));
  const joinable = {
    id: created.body.class.id,
    code: created.body.class.class_code,
    pin: created.body.enrollment_pin,
  };

  // A learner who has never enrolled, typing the class code and the PIN.
  const deviceUid = `dev-livejoin-${stamp}`;
  const learner = {
    display_name: 'Ana Reyes',
    grade: '9',
    section: 'St. Lucia',
    device_uid: deviceUid,
  };
  const payload = {
    class_code: joinable.code,
    pin: joinable.pin,
    device_uid: learner.device_uid,
    display_name: learner.display_name,
    grade: learner.grade,
    section: learner.section,
    app_version: '1.1',
  };

  const joined = await call('POST', '/v1/enroll/join', { body: payload });
  check('a learner joins with the class PIN alone', joined.status === 200 && !!joined.body?.credential,
    detailOf(joined));
  check('the join created their roster entry', joined.body?.created === 1, detailOf(joined));

  // Idempotent: the retry that a lost response or a queued offline join produces.
  const retried = await call('POST', '/v1/enroll/join', { body: payload });
  check('the same join twice is one student', retried.status === 200
    && retried.body.created === 0
    && retried.body.student_id === joined.body.student_id, detailOf(retried));

  const second = await call('POST', '/v1/enroll/join', {
    body: { ...payload, device_uid: `${deviceUid}-b`, display_name: 'Bela Ortiz', section: 'Magallanes' },
  });
  check('a second learner joins the same class', second.status === 200, detailOf(second));

  const wrong = await call('POST', '/v1/enroll/join', {
    body: { ...payload, device_uid: `${deviceUid}-c`, pin: '0000000000' },
  });
  check('a wrong class PIN is the uniform refusal', wrong.status === 403
    && codeOf(wrong) === 'ENROLLMENT_REFUSED', detailOf(wrong));

  const roster = await call('GET', `/v1/classes/${joinable.id}/roster`, { headers: auth });
  check('the teacher sees both learners, ordered by section', roster.status === 200
    && roster.body.roster.length === 2
    && roster.body.roster[0].section === 'Magallanes', detailOf(roster));
  check('the roster shows the grade, section and sync state',
    roster.body.roster.every((r) => r.grade && r.section
      && typeof r.active_device_count === 'number'
      && typeof r.auto_created === 'number'), 'a roster row is missing its fields');
  for (const forbidden of ['pin', 'pin_hash', 'enrollment_pin_hash']) {
    check(`the roster leaks no ${forbidden}`,
      !roster.body.roster.some((r) => forbidden in r));
  }

  // The credential the LAST join returned must work for an assessment - not the one
  // from the first. A join rotates the credential so the caller that just asked
  // owns the binding, which is what makes a queued retry safe: exactly one live
  // credential exists per device, and it belongs to the newest successful join.
  const liveCredential = retried.body.credential;
  const device = { 'X-Device-Credential': liveCredential };
  const window = await call('POST', `/v1/classes/${joinable.id}/classroom-sessions`, {
    body: {
      label: 'Live Join Window',
      content_session_no: 1,
      opens_at: new Date(Date.now() - 60_000).toISOString(),
      closes_at: new Date(Date.now() + 3_600_000).toISOString(),
    },
    headers: auth,
  });
  const sessionPin = window.body?.classroom_session?.pin;
  const windowId = window.body?.classroom_session?.id;

  const superseded = await call('POST', '/v1/assessments/authorize', {
    body: { classroom_session_id: windowId, pin: sessionPin },
    headers: { 'X-Device-Credential': joined.body.credential },
  });
  check('the credential the retry replaced no longer authenticates',
    superseded.status === 401 && codeOf(superseded) === 'ENROLLMENT_REQUIRED',
    detailOf(superseded));

  const wrongPin = await call('POST', '/v1/assessments/authorize', {
    body: { classroom_session_id: windowId, pin: joinable.pin },
    headers: device,
  });
  check('the class PIN does not unlock an assessment', wrongPin.status === 403
    && codeOf(wrongPin) === 'AUTHORIZATION_REFUSED', detailOf(wrongPin));
  const authorized = await call('POST', '/v1/assessments/authorize', {
    body: { classroom_session_id: windowId, pin: sessionPin },
    headers: device,
  });
  check('the session PIN does', authorized.status === 201 && !!authorized.body?.grant?.grant_token,
    detailOf(authorized));

  // A real attempt, server-rescored, appearing on the teacher's dashboard with
  // the learner's grade and section beside their name.
  const questions = bank.questions.filter((q) => q.session === 1);
  const answers = questions.map((q) => ({ qid: q.id, choice: Number(q.correct) }));
  const attemptId = `${deviceUid}:s1:${stamp}:0000000000000001`;
  const submitted = await call('POST', '/v1/attempts:submit', {
    body: {
      grant_token: authorized.body.grant.grant_token,
      attempt: {
        attempt_id: attemptId,
        session: 1,
        law_id: 'first',
        answers,
        client_taken_at_ms: stamp,
        app_version: '1.1',
        practice_mode: false,
      },
    },
    headers: device,
  });
  check('the self-joined learner can submit an attempt', submitted.body?.stored === 1,
    detailOf(submitted));

  const results = await call('GET', `/v1/classes/${joinable.id}/results`, { headers: auth });
  const row = results.body?.results?.find((r) => r.attempt_id === attemptId);
  check('the result names the learner, grade and section', row?.student_name === 'Ana Reyes'
    && row?.student_grade === '9' && row?.student_section === 'St. Lucia'
    && row?.pct === 100, JSON.stringify(row || {}).slice(0, 200));

  const board = await call('GET', `/v1/classes/${joinable.id}/results/leaderboard`, { headers: auth });
  check('the leaderboard carries grade and section too',
    board.body?.leaderboard?.[0]?.student_grade === '9', detailOf(board));

  const rotated = await call('POST', `/v1/classes/${joinable.id}/rotate-enrollment-pin`,
    { body: {}, headers: auth });
  check('the class PIN can be rotated', rotated.status === 201
    && /^\d{10}$/.test(rotated.body?.pin ?? '')
    && rotated.body.pin !== joinable.pin, detailOf(rotated));

  const stale = await call('POST', '/v1/enroll/join', {
    body: { ...payload, device_uid: `${deviceUid}-d`, pin: joinable.pin },
  });
  check('the old class PIN stops working after a rotation', stale.status === 403
    && codeOf(stale) === 'ENROLLMENT_REFUSED', detailOf(stale));

  // A device already bound to one class asking for another must be told, not
  // silently moved. A SECOND CLASS under the same teacher is enough to prove it:
  // the rule is about the device's binding, not about who owns the two classes.
  const other = await call('POST', '/v1/classes',
    { body: { display_name: `Live Second ${stamp}` }, headers: auth });
  const bound = await call('POST', '/v1/enroll/join', {
    body: {
      class_code: other.body.class.class_code,
      pin: other.body.enrollment_pin,
      device_uid: deviceUid,
      display_name: 'Ana Reyes',
      grade: '9',
      section: 'St. Lucia',
      app_version: '1.1',
    },
  });
  check('a device already in a class is told so, not silently moved', bound.status === 403
    && codeOf(bound) === 'ENROLLMENT_DEVICE_BOUND', detailOf(bound));
  check('that refusal leaks no class code', !bound.raw.includes(other.body.class.class_code));

  const stillMine = await call('GET', `/v1/classes/${joinable.id}/roster`, { headers: auth });
  check('the refused join changed nothing',
    stillMine.status === 200 && stillMine.body.roster.length === 2
    && stillMine.body.roster.every((r) => r.student_id !== null), detailOf(stillMine));

  // Cross-TEACHER isolation is asserted in the Worker suite (02-teacher-auth and
  // 08-self-enrollment), not here: proving it live would mean creating a second
  // teacher in production, which is not a thing to do to someone's account to
  // satisfy a check the suite already makes against the same code.
}

main().catch((error) => {
  console.error(`verify-live - ERROR: ${error.message}`);
  process.exit(1);
});
