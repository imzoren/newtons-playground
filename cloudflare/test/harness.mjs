/**
 * Test harness: an isolated Worker per test file, plus the fixtures.
 *
 * Each test file gets its OWN in-memory D1, so tests are independent of one
 * another and of the order they run in. An order-dependent suite is one that
 * fails in CI for no reason.
 *
 * ## SETTING A CALLER ADDRESS
 *
 * Every request sets `CF-Connecting-IP`, which is what the rate limiter keys on.
 * In production Cloudflare's edge overwrites that header with the real client
 * address, so it cannot be spoofed. Here the test writes it directly, which is
 * what lets each test simulate a different caller - and is the one property of
 * the rate limiter that CANNOT be verified locally: that the edge really does
 * overwrite it. That is checked against the deployed URL after deploy.
 */

import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after } from 'node:test';

import { startServer } from './server.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
export const PROJECT_ROOT = join(HERE, '..', '..');

let shared = null;

/**
 * One Worker for the whole file, started on first use.
 *
 * `before`/`after` from node:test are not used, because the server has to exist
 * before the first test body runs and a top-level await in the harness is the
 * simplest way to guarantee that.
 */
export async function server(bindings) {
  if (shared === null) {
    shared = await startServer(bindings);
  }
  return shared;
}

/** Start a SEPARATE Worker with different bindings, for the default-closed tests. */
export async function isolatedServer(bindings, options) {
  return startServer(bindings, options);
}

/**
 * Shut the shared Worker down when the file is finished.
 *
 * Without this the test runner never exits: workerd is a child process and
 * Miniflare holds sockets and a runtime lock, so the event loop stays alive
 * after the last test reports. Registering it as a FILE-level hook (rather than
 * asking every test file to remember) means a new test file cannot forget.
 */
after(async () => {
  if (shared !== null) {
    await shared.dispose();
    shared = null;
  }
});

let nextCaller = 0;

/** A caller address nobody else in this run will use. */
export function caller() {
  nextCaller += 1;
  const second = Math.floor(nextCaller / 60000) % 250;
  const third = Math.floor(nextCaller / 250) % 250;
  const fourth = (nextCaller % 250) + 1;
  return `198.51.${second === 0 ? 1 : second}.${third}.${fourth}`;
}

export const ORIGIN = 'http://worker.test';

/**
 * One HTTP request against the Worker.
 *
 * Returns `{ status, body, headers, raw }`. `raw` is the response text, kept so a
 * test can assert on a refusal body's exact bytes - several of them are compared
 * byte-for-byte because "uniform refusal" is a security property, not a cosmetic
 * one.
 */
export async function call(method, path, { body, headers = {}, callerIp } = {}) {
  const active = await server();
  const requestHeaders = {
    'CF-Connecting-IP': callerIp ?? caller(),
    'Content-Type': 'application/json',
    Accept: 'application/json',
    ...headers,
  };
  const hasBody = method !== 'GET' && method !== 'HEAD';
  const response = await active.dispatch(path, {
    method,
    headers: requestHeaders,
    body: hasBody ? JSON.stringify(body ?? {}) : undefined,
  });
  const raw = await response.text();
  let parsed = null;
  try {
    parsed = raw === '' ? null : JSON.parse(raw);
  } catch {
    parsed = null;
  }
  return {
    status: response.status,
    body: parsed,
    raw,
    headers: response.headers,
  };
}

export const get = (path, options) => call('GET', path, options);
export const post = (path, body, options) => call('POST', path, { ...options, body });
export const patch = (path, body, options) => call('PATCH', path, { ...options, body });
export const del = (path, options) => call('DELETE', path, options);

/**
 * One HTTP request, with the response body kept as BYTES.
 *
 * `call()` reads the body as text, which is right for JSON and wrong for an
 * image: a PNG read as UTF-8 loses the bytes above 0x7F. This is the same
 * request, with the body left as it arrived.
 */
export async function callBytes(method, path, { body, headers = {}, callerIp } = {}) {
  const active = await server();
  const requestHeaders = {
    'CF-Connecting-IP': callerIp ?? caller(),
    'Content-Type': 'application/json',
    Accept: '*/*',
    ...headers,
  };
  const hasBody = method !== 'GET' && method !== 'HEAD';
  const response = await active.dispatch(path, {
    method,
    headers: requestHeaders,
    body: hasBody ? JSON.stringify(body ?? {}) : undefined,
  });
  const bytes = new Uint8Array(await response.arrayBuffer());
  return {
    status: response.status,
    bytes,
    headers: response.headers,
  };
}

export const getBytes = (path, options) => callBytes('GET', path, options);

/** The error code out of a refusal body. */
export function codeOf(response) {
  return response.body?.error?.code ?? null;
}

export function bearer(token) {
  return { Authorization: `Bearer ${token}` };
}

export function withDevice(credential) {
  return { 'X-Device-Credential': credential };
}

// ------------------------------------------------------------------ the bank

const bank = JSON.parse(readFileSync(join(PROJECT_ROOT, 'data', 'questions.json'), 'utf8'));

export function questionsFor(sessionNo) {
  return bank.questions.filter((q) => q.session === sessionNo);
}

/** The law that owns each populated content session. */
export const LAW_FOR = {
  1: 'first', 2: 'first', 3: 'second', 4: 'second', 5: 'second',
  6: 'third', 7: 'third', 8: 'third',
};

let attemptCounter = 0;

export function defaultAttemptId(sessionNo = 1) {
  attemptCounter += 1;
  const deviceUid = `dev${String(attemptCounter).padStart(20, '0')}0000`;
  const suffix = String(attemptCounter).padStart(16, '0');
  return `${deviceUid}:s${sessionNo}:1730000000000:${suffix}`;
}

/**
 * Build an attempt body for a session.
 *
 * `wrong` flips the first N answers so the attempt is deliberately imperfect,
 * which is what most tests want: a perfect score never exercises the pct and
 * perfect columns, and a leaderboard full of 100s hides aggregation bugs.
 */
export function attemptFor(sessionNo, {
  attemptId = defaultAttemptId(sessionNo),
  wrong = 0,
  claims,
  ...overrides
} = {}) {
  const questions = questionsFor(sessionNo);
  const answers = questions.map((question, index) => ({
    qid: question.id,
    choice: index < wrong
      ? (Number(question.correct) + 1) % question.a_en.length
      : Number(question.correct),
  }));
  return {
    attempt_id: attemptId,
    session: sessionNo,
    law_id: LAW_FOR[sessionNo],
    answers,
    client_taken_at_ms: 1730000000000,
    app_version: '1.0-test',
    practice_mode: false,
    ...(claims === undefined ? {} : { claims }),
    ...overrides,
  };
}

// ------------------------------------------------------------------ fixtures

let teacherCounter = 0;

export function uniqueEmail(prefix = 'teacher') {
  teacherCounter += 1;
  return `${prefix}.${Date.now().toString(36)}.${teacherCounter}@school.test`;
}

export const PASSWORD = 'correct-horse-battery';

/** Register, log in, and return everything a teacher-scoped test needs. */
export async function makeTeacher(options = {}) {
  const email = options.email ?? uniqueEmail();
  const registration = await post('/v1/teacher/register', {
    email,
    display_name: options.displayName ?? 'Test Teacher',
    password: PASSWORD,
  });
  if (registration.status !== 201) {
    throw new Error(`makeTeacher: registration failed ${registration.status} ${registration.raw}`);
  }
  const login = await post('/v1/teacher/login', { email, password: PASSWORD });
  if (login.status !== 200) {
    throw new Error(`makeTeacher: login failed ${login.status} ${login.raw}`);
  }
  return {
    email,
    password: PASSWORD,
    token: login.body.access_token,
    id: login.body.teacher_id,
    headers: bearer(login.body.access_token),
  };
}

/** A class with one roster entry. Returns the PIN and reference, once. */
export async function makeClassWithStudent(teacher, displayName = 'Bela Ortiz') {
  const [entry] = await makeClassWithStudents(teacher, 1, displayName);
  return { ...entry, displayName };
}

/**
 * A class with `count` roster entries.
 *
 * One live device per roster entry is a guarantee, so a test that needs two
 * learners needs two roster entries. Building one entry and enrolling twice
 * would test the guarantee instead of what it meant to test.
 */
export async function makeClassWithStudents(teacher, count, displayName = 'Bela Ortiz') {
  const created = await post('/v1/classes', { display_name: 'Physics 9' }, teacher);
  if (created.status !== 201) {
    throw new Error(`makeClassWithStudents: class failed ${created.status} ${created.raw}`);
  }
  const classId = created.body.class.id;
  const classCode = created.body.class.class_code;

  const entries = [];
  for (let i = 0; i < count; i += 1) {
    const roster = await post(
      `/v1/classes/${classId}/roster`,
      { display_name: count === 1 ? displayName : `${displayName} ${i + 1}` },
      teacher,
    );
    if (roster.status !== 201) {
      throw new Error(`makeClassWithStudents: roster failed ${roster.status} ${roster.raw}`);
    }
    entries.push({
      id: classId,
      code: classCode,
      rosterRef: roster.body.roster_entry.roster_ref,
      rosterId: roster.body.roster_entry.id,
      pin: roster.body.roster_entry.pin,
    });
  }
  return entries;
}

/** Enroll an installation and return its credential. */
export async function enrollStudent(klass, { pin, deviceUid, appVersion = '1.0-test' } = {}) {
  const uid = deviceUid ?? `dev-${Math.random().toString(36).slice(2, 14)}`;
  const response = await post('/v1/enroll/link', {
    class_code: klass.code,
    roster_ref: klass.rosterRef,
    pin: pin ?? klass.pin,
    device_uid: uid,
    app_version: appVersion,
  });
  if (response.status !== 200) {
    throw new Error(`enrollStudent: failed ${response.status} ${response.raw}`);
  }
  return {
    ...response.body,
    credential: response.body.credential,
    studentId: response.body.student_id,
    classId: response.body.class_id,
    teacherId: response.body.teacher_id,
    deviceUid: uid,
    headers: withDevice(response.body.credential),
  };
}

/** Open a classroom window and return it with its one-time PIN. */
export async function makeWindow(teacher, classId, sessionNo, label = 'Period 3') {
  const now = Date.now();
  const response = await post(
    `/v1/classes/${classId}/classroom-sessions`,
    {
      label,
      content_session_no: sessionNo,
      opens_at: new Date(now - 60_000).toISOString(),
      closes_at: new Date(now + 3_600_000).toISOString(),
    },
    teacher,
  );
  if (response.status !== 201) {
    throw new Error(`makeWindow: failed ${response.status} ${response.raw}`);
  }
  return response.body.classroom_session;
}

/**
 * Authorize an ALREADY-ENROLLED student for a fresh window.
 *
 * Preferred over `authorizedSession` when a test needs several grants for one
 * learner - a grant is per assessment, but an enrolment is per installation, and
 * re-enrolling to get a second grant would be testing the wrong thing (and would
 * be refused anyway, because one live device per roster entry is a guarantee).
 */
export async function authorizeStudent(teacher, student, classId, sessionNo, label = 'Period 3') {
  const window = await makeWindow(teacher, classId, sessionNo, label);
  const response = await post(
    '/v1/assessments/authorize',
    { classroom_session_id: window.id, pin: window.pin },
    student,
  );
  if (response.status !== 201) {
    throw new Error(
      `authorizeStudent: failed ${response.status} ${response.raw}`,
    );
  }
  return { window, grant: response.body.grant, studentUid: response.body.student_uid };
}

/**
 * Enroll, open a window and authorize: the state a submission needs.
 *
 * `klass` comes from `makeClassWithStudent(teacher)`.
 */
export async function authorizedSession(teacher, klass, sessionNo = 1, deviceUid) {
  const student = await enrollStudent(klass, { deviceUid });
  const window = await makeWindow(teacher, klass.id, sessionNo);
  const authorization = await post(
    '/v1/assessments/authorize',
    { classroom_session_id: window.id, pin: window.pin },
    student,
  );
  if (authorization.status !== 201) {
    throw new Error(
      `authorizedSession: authorize failed ${authorization.status} ${authorization.raw}`,
    );
  }
  return {
    student,
    window,
    grant: authorization.body.grant,
    studentUid: authorization.body.student_uid,
  };
}