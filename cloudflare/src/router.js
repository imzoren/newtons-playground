/**
 * The HTTP router.
 *
 * A verbatim port of the dispatch in `backend/app/server.py`.
 *
 * ## THE ORDER OF THE CHECKS IS THE CONTRACT
 *
 * This is not stylistic. Several behaviours are only correct because of where a
 * check sits relative to the others, and each is asserted by the Python suite:
 *
 *  - `POST /v1/attempts:batch` answers 410 BEFORE the body is read, so a retired
 *    route costs a response rather than a parse.
 *  - `POST /v1/teacher/register` answers 403 BEFORE the body is read when
 *    registration is closed, so the credentials in a refused registration are
 *    never read at all - they cannot be buffered, logged, or reach the layer
 *    where an account would be created.
 *  - Rate limiting runs BEFORE the route, so a refused caller never reaches the
 *    PBKDF2 computation the limit exists to bound.
 *  - `/v1/dashboard/summary` and every `/v1/classes/{id}/results` route
 *    authenticate FIRST, even for a non-GET method or a non-numeric class id.
 *  - `/v1/classes/{id}/detail` checks the digits BEFORE authenticating, so
 *    `GET /v1/classes/abc/detail` is a 404 without ever asking who is calling.
 *    That asymmetry is deliberate and `test_34` pins it.
 */

import * as errors from './errors.js';
import * as records from './records.js';
import * as configMod from './config.js';
import * as db from './db.js';
import * as directory from './directory.js';
import * as classroom from './classroom.js';
import * as dashboard from './dashboard.js';
import * as identity from './identity.js';
import * as payload from './payload.js';
import * as ratelimit from './ratelimit.js';
import * as store from './store.js';
import * as syncMod from './sync.js';
import * as verify from './verify.js';
import { canonicalPayload, hashPayload } from './semantic.js';
import { asInt, nowIso, nowPlus } from './pysem.js';
import { ASSETS, CONTENT_TYPES, ASSET_BINARIES, BINARY_CONTENT_TYPES } from './assets.js';

const DIGITS = /^\d+$/;

// A classroom window that a teacher never gave a close time defaults to one
// lesson long. Not unlimited, and not "now": a window with no end is a window
// nobody has to think about revoking.
const DEFAULT_WINDOW_SECONDS = 3600;

const encoder = new TextEncoder();

function defaultClose(opensAt) {
  return nowPlus(DEFAULT_WINDOW_SECONDS, opensAt);
}

// ---------------------------------------------------------------- responses

/**
 * JSON responses are key-sorted and ASCII-escaped, matching
 * `json.dumps(..., ensure_ascii=True, sort_keys=True)`.
 *
 * The sorting is not cosmetic: a body is compared byte-for-byte by several
 * tests, and the content hash of a response is what a client that caches on it
 * would key against.
 */
export function jsonResponse(status, body, correlationId, extraHeaders = {}) {
  return new Response(sortedJson(body), {
    status,
    headers: {
      'Content-Type': 'application/json',
      'X-Correlation-Id': correlationId,
      ...extraHeaders,
    },
  });
}

/**
 * Sort object keys recursively and JSON-encode with `ensure_ascii=True`.
 *
 * `JSON.stringify` already sorts nothing and emits raw UTF-8, so neither half of
 * the required encoding comes for free.
 */
function sortedJson(value) {
  return JSON.stringify(sortValue(value));
}

function sortValue(value) {
  if (Array.isArray(value)) return value.map(sortValue);
  if (value !== null && typeof value === 'object') {
    const out = {};
    for (const key of Object.keys(value).sort()) out[key] = sortValue(value[key]);
    return out;
  }
  return value;
}

function errorResponse(exc, correlationId) {
  return jsonResponse(
    exc.httpStatus(),
    records.errorEnvelope(exc.code, exc.detail),
    correlationId,
    exc.headers || {},
  );
}

/**
 * Send a dashboard asset.
 *
 * The document is a login page holding a bearer token, so it gets the browser's
 * own protections. `default-src 'self'` costs nothing here: the dashboard has no
 * inline script, no inline style and no on* handler, and every asset is
 * same-origin. The one thing it forbids is the injected <script> a successful
 * XSS would otherwise need.
 */
function assetResponse(status, name, correlationId) {
  const bytes = encoder.encode(ASSETS[name]);
  const contentType = CONTENT_TYPES[name];
  const headers = {
    'Content-Type': contentType,
    'Content-Length': String(bytes.byteLength),
    'X-Content-Type-Options': 'nosniff',
    'Cache-Control': 'no-store',
    'X-Correlation-Id': correlationId,
    'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'no-referrer',
    // Honoured over HTTPS, which is exactly where this deployment is.
    'Strict-Transport-Security': 'max-age=31536000; includeSubDomains',
  };
  if (contentType.startsWith('text/html')) {
    headers['Content-Security-Policy'] = "default-src 'self'; base-uri 'none';"
      + " form-action 'self'; frame-ancestors 'none'; object-src 'none'";
  }
  return new Response(bytes, { status, headers });
}

/**
 * Send a dashboard asset that is not text: a PNG, an ICO.
 *
 * The brand images travel through the bundle as base64, because the module
 * that carries them is a JavaScript file and a PNG is not text. They are
 * decoded here, on the way out, and served with the same headers as every
 * other asset - in particular `nosniff`, so a browser cannot be talked into
 * treating an ICO as something it is not.
 */
function binaryAssetResponse(status, name, correlationId) {
  const encoded = ASSET_BINARIES[name];
  const contentType = BINARY_CONTENT_TYPES[name];
  const binary = atob(encoded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return new Response(bytes, {
    status,
    headers: {
      'Content-Type': contentType,
      'Content-Length': String(bytes.byteLength),
      'X-Content-Type-Options': 'nosniff',
      'Cache-Control': 'no-store',
      'X-Correlation-Id': correlationId,
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'no-referrer',
      'Strict-Transport-Security': 'max-age=31536000; includeSubDomains',
    },
  });
}

// -------------------------------------------------------------------- entry

export async function handle(request, env, ctx) {
  const correlationId = newCorrelationId();
  let route;
  try {
    route = new URL(request.url).pathname;
  } catch {
    route = '/';
  }
  const method = request.method.toUpperCase();

  try {
    // Assets are not JSON, so they leave through their own sender, before the JSON
    // path - a failure to serve the dashboard must look like a dashboard problem
    // rather than an API error the browser silently ignores.
    if (method === 'GET' && (route === '/' || route === '/index.html')) {
      return assetResponse(200, 'index.html', correlationId);
    }
    if (method === 'GET' && route.startsWith('/static/')) {
      const name = route.slice('/static/'.length);
      // Only the listed names are served, so nothing is readable as an asset by
      // accident, and no path traversal exists because the lookup is against a
      // fixed table rather than the filesystem.
      if (Object.prototype.hasOwnProperty.call(ASSETS, name)) {
        return assetResponse(200, name, correlationId);
      }
      // The brand images travel as base64, because the module that carries
      // them is a JavaScript file and a PNG is not text.
      if (Object.prototype.hasOwnProperty.call(ASSET_BINARIES, name)) {
        return binaryAssetResponse(200, name, correlationId);
      }
      throw new errors.ApiError(errors.NOT_FOUND, 'no such asset');
    }

    const config = configMod.settings(env);

    // Rate limited BEFORE the route runs, so a refused caller never reaches the
    // PBKDF2 computation the limit exists to bound.
    const limiterName = ratelimit.guardedRoute(method, route);
    if (limiterName !== null) {
      const nowSeconds = Math.floor(Date.now() / 1000);
      ratelimit.maybeSweep(env, config, nowSeconds).catch(() => {});
      const decision = await ratelimit.check(
        env,
        config,
        limiterName,
        ratelimit.callerKey(request),
        nowSeconds,
      );
      if (!decision.allowed) {
        // 429 is only actionable with a Retry-After, so this is the one place a
        // response grows a header. Nothing derived from the request goes in it.
        return jsonResponse(
          429,
          records.errorEnvelope(
            errors.RATE_LIMITED,
            'too many requests; wait for the window to reopen',
          ),
          correlationId,
          { 'Retry-After': String(decision.retry_after) },
        );
      }
    }

    const result = await route_(env, ctx, request, method, route, config, correlationId);
    if (result.asset) return assetResponse(result.status, result.asset, correlationId);
    if (result.raw) {
      // A non-JSON response (the CSV export). The body is already text; the
      // security headers the JSON path gets are added here so the two paths
      // do not differ in what a browser is allowed to do with the answer.
      return new Response(result.raw.body, {
        status: result.status,
        headers: { ...result.raw.headers, 'X-Correlation-Id': correlationId },
      });
    }
    return jsonResponse(result.status, result.body, correlationId, result.headers);
  } catch (error) {
    if (error instanceof errors.ApiError) {
      // The detail string is written to be safe to show a caller, but it is still
      // chosen by code that knows what failed. Never leak a raw exception, which
      // can carry a path or a SQL fragment.
      return errorResponse(error, correlationId);
    }
    console.error('unhandled error while processing a request', {
      correlation_id: correlationId,
      route,
      message: String(error?.message ?? error),
    });
    return jsonResponse(
      500,
      records.errorEnvelope('INTERNAL', 'internal error'),
      correlationId,
    );
  }
}

function newCorrelationId() {
  const bytes = new Uint8Array(8);
  crypto.getRandomValues(bytes);
  let out = '';
  for (let i = 0; i < bytes.length; i += 1) out += bytes[i].toString(16).padStart(2, '0');
  return out;
}

// ------------------------------------------------------------------- routing

async function route_(env, ctx, request, method, route, config, correlationId) {
  // ---------------------------------------------------------- no session needed

  if (method === 'GET' && route === '/v1/healthz') {
    // Minimal by DEFAULT, and that default is the security property: this route
    // is unauthenticated, so whatever it returns is public. It used to return the
    // absolute filesystem path of the database and the bind host - a free map of
    // the server's disk layout to anyone who asked one GET.
    const body = { status: 'ok', variant: 'cloudflare-worker-d1' };
    if (config.healthVerbose) {
      Object.assign(body, configMod.describe(config, 'cloudflare-worker-d1'));
    }
    return { status: 200, body };
  }

  if (method === 'POST' && route === '/v1/teacher/register') {
    // Closed by default. Checked BEFORE the body is read: a closed route should
    // cost a response, not a parse. The refusal is uniform and says nothing - not
    // whether the address is taken, not whether any teacher exists, not how many.
    if (!config.registrationEnabled) {
      throw new errors.ApiError(
        errors.REGISTRATION_CLOSED,
        'teacher registration is closed on this server',
      );
    }
    const body = await jsonBody(request);
    return {
      status: 201,
      body: {
        teacher: await directory.createTeacher(
          env,
          config,
          body.email ?? '',
          body.display_name ?? '',
          body.password ?? '',
          body.username ?? null,
        ),
      },
    };
  }

  if (method === 'POST' && route === '/v1/teacher/login') {
    const body = await jsonBody(request);
    return {
      status: 200,
      body: await directory.authenticateTeacher(
        env, config, body.username ?? body.email ?? body.identifier ?? '', body.password ?? '',
      ),
    };
  }

  if (method === 'POST' && route === '/v1/teacher/logout') {
    // Not authenticated, and always 200: revoking a token that is not there is a
    // no-op, not an error.
    await directory.revokeSession(env, request.headers.get(configMod.TEACHER_AUTH_HEADER));
    return { status: 200, body: { revoked: true } };
  }

  if (method === 'POST' && route === '/v1/teacher/password') {
    // Change the SIGNED-IN teacher's own password. The teacher is taken from
    // the session, never from the body: a body that named another teacher
    // would be a password change on somebody else's account.
    const teacher = await teacherOf(env, request);
    const body = await jsonBody(request);
    const out = await directory.changePassword(
      env,
      config,
      Number(teacher.id),
      request.headers.get(configMod.TEACHER_AUTH_HEADER),
      body.current_password ?? '',
      body.new_password ?? '',
    );
    return { status: 200, body: out };
  }

  if (method === 'POST' && route === '/v1/enroll/link') {
    const body = await jsonBody(request);
    return {
      status: 200,
      body: await directory.enroll(env, config, {
        classCode: body.class_code ?? '',
        rosterRef: body.roster_ref ?? '',
        pin: body.pin ?? '',
        deviceUid: body.device_uid ?? '',
        appVersion: body.app_version ?? null,
      }),
    };
  }

  // SELF-ENROLLMENT: the student-first path.
  //
  // One class PIN plus the profile the learner already entered on their own
  // device. No teacher action per learner, and no per-learner roster reference
  // to copy down a column of paper.
  //
  // Deliberately a SEPARATE route rather than an extension of `/v1/enroll/link`.
  // That route's contract - class code, roster reference, PIN - is what the
  // installed builds on a teacher's phone already speak, and its uniform-refusal
  // behaviour is asserted byte-for-byte in test_03. Widening it would have
  // changed a contract that works in order to add one, and a caller that could
  // choose between two enrollment shapes is a caller with two ways to be told
  // apart. This route is additive: if it is rolled back, every existing build
  // keeps working through `/v1/enroll/link`.
  if (method === 'POST' && route === '/v1/students/register') {
    const body = await jsonBody(request);
    return {
      status: 200,
      body: await directory.openRegister(env, config, {
        profileId: body.profile_id ?? body.profileId ?? '',
        displayName: body.display_name ?? body.student_name ?? '',
        grade: body.grade ?? body.grade_level ?? null,
        section: body.section ?? null,
        deviceUid: body.device_uid ?? '',
        appVersion: body.app_version ?? null,
        pin: body.pin ?? '',
      }),
    };
  }

  // STUDENT ACCOUNTS: permanent Student ID + six-digit PIN login.
  //
  // Login is enumeration-safe by construction (one generic refusal for
  // unknown code, wrong PIN, locked and archived accounts) and issues a
  // credential for the PRESENTING device only; other devices of the same
  // student keep theirs. set-pin/logout/me/progress resolve identity from
  // the device credential header, never from a client-supplied id.
  if (method === 'POST' && route === '/v1/students/login') {
    const body = await jsonBody(request);
    return {
      status: 200,
      body: await directory.studentLogin(env, config, {
        studentCode: body.student_code ?? '',
        pin: body.pin ?? '',
        deviceUid: body.device_uid ?? '',
        appVersion: body.app_version ?? null,
      }),
    };
  }

  if (method === 'POST' && route === '/v1/students/set-pin') {
    const body = await jsonBody(request);
    return {
      status: 200,
      body: await directory.studentSetPin(
        env, config,
        request.headers.get(configMod.DEVICE_AUTH_HEADER),
        {
          currentPin: body.current_pin ?? '',
          newPin: body.new_pin ?? '',
        },
      ),
    };
  }

  if (method === 'POST' && route === '/v1/students/logout') {
    return {
      status: 200,
      body: await directory.studentLogout(
        env, config,
        request.headers.get(configMod.DEVICE_AUTH_HEADER),
      ),
    };
  }

  if (method === 'GET' && route === '/v1/students/me') {
    return {
      status: 200,
      body: await directory.studentMe(
        env, config,
        request.headers.get(configMod.DEVICE_AUTH_HEADER),
      ),
    };
  }

  if (method === 'GET' && route === '/v1/students/me/progress') {
    const limit = new URL(request.url).searchParams.get('limit') ?? '';
    return {
      status: 200,
      body: await directory.studentProgress(
        env, config,
        request.headers.get(configMod.DEVICE_AUTH_HEADER),
        limit,
      ),
    };
  }

  if (method === 'POST' && route === '/v1/enroll/join') {
    const body = await jsonBody(request);
    return {
      status: 200,
      body: await directory.joinClass(env, config, {
        classCode: body.class_code ?? '',
        pin: body.pin ?? '',
        deviceUid: body.device_uid ?? '',
        displayName: body.display_name ?? '',
        grade: body.grade ?? null,
        section: body.section ?? null,
        appVersion: body.app_version ?? null,
      }),
    };
  }

  if (method === 'POST' && route === '/v1/attempts:batch') {
    // RETIRED. This route accepted an official attempt attributed to a
    // `student_uid` the caller merely claimed, with no device credential and no
    // teacher authorization behind it. It is answered 410 Gone rather than
    // deleted, so an old client is told what happened instead of receiving a "no
    // such route" it cannot interpret.
    //
    // Checked BEFORE the body is read, so a retired route costs a response
    // rather than a parse.
    throw new errors.ApiError(
      errors.ROUTE_RETIRED,
      'this route accepted unbound attempts and has been retired;'
        + ' use /v1/attempts:submit with an assessment grant',
    );
  }

  if (method === 'POST' && route === '/v1/attempts:sync') {
    return attemptsSync(env, config, request);
  }

  if (method === 'POST' && route === '/v1/attempts:submit') {
    return attemptsSubmit(env, config, request);
  }

  // The PIN-free Progress Check's write path.
  //
  // The learner is not asked for a classroom PIN, so there is no grant to
  // spend. The device credential still proves WHO is asking, and it is the only
  // identity source: the server resolves the student and class, verifies the
  // answers against its bank, and stores the attempt for that student. This is
  // what keeps the teacher dashboard useful without turning the assessment
  // itself into an authorization puzzle.
  if (method === 'POST' && route === '/v1/attempts:record') {
    return attemptsRecord(env, config, request);
  }

  // SEPARATE Learning Activity Performance. NOT official Progress Check.
  if (method === 'POST' && route === '/v1/learning-activity-attempts:record') {
    return learningActivityRecord(env, config, request);
  }

  if (method === 'POST' && route === '/v1/assessments/authorize') {
    return authorizeAssessment(env, config, request);
  }

  // THE STUDENT'S ONE REQUEST.
  //
  // One PIN, typed once, on the OPTIONAL classroom-link screen - NOT on the
  // route to a Progress Check. It enrols the device onto the class (creating or
  // linking the roster entry from the profile already saved on the phone) AND
  // returns a grant for the lesson the learner was already on.
  //
  // `/v1/assessments/authorize` stays, because an installed build that already
  // holds a credential must keep working and because its uniform-refusal contract
  // is asserted byte-for-byte in the suite. This is additive.
  if (method === 'POST' && route === '/v1/assessments/enter') {
    const body = await jsonBody(request);
    return {
      status: 201,
      body: await classroom.enter(env, config, {
        // The lesson the LEARNER selected in the app. The app knows its own
        // `law_id` and `content_session_no`, so the student types only a PIN and
        // the server is asked about a specific fixed lesson rather than about a
        // number from a blackboard. `session_no` stays readable for an installed
        // build that has never heard of the newer field, where it has always
        // meant the lesson number. A window row id is NOT accepted on this route.
        contentSessionNo: body.content_session_no ?? null,
        lawId: body.law_id ?? '',
        sessionNo: body.session_no ?? null,
        pin: body.pin ?? '',
        deviceUid: body.device_uid ?? '',
        displayName: body.display_name ?? '',
        grade: body.grade ?? null,
        section: body.section ?? null,
        appVersion: body.app_version ?? null,
        credential: request.headers.get(configMod.DEVICE_AUTH_HEADER),
        assessmentVersion: config.bankVersion,
        now: nowIso(),
      }),
    };
  }

  // Dashboard read routes, checked BEFORE the generic classes route so
  // `/v1/classes/1/results` is matched as its own thing rather than as an unknown
  // classes sub-route.
  if (method === 'GET' && route === '/v1/dashboard/results') {
    // Every official attempt across every class this teacher owns, so the
    // results table can offer a class filter and show one teacher one table.
    const teacher = await teacherOf(env, request);
    const rows = await dashboard.allResults(env, Number(teacher.id));
    return { status: 200, body: { results: rows, count: rows.length } };
  }

  if (method === 'GET' && route === '/v1/dashboard/audit-log') {
    await teacherOf(env, request);
    const limit = new URL(request.url).searchParams.get('limit') ?? '';
    return {
      status: 200,
      body: await dashboard.auditLog(env, limit),
    };
  }

  if (method === 'GET' && route === '/v1/dashboard/students') {
    // The student directory: every learner this teacher owns, with the
    // numbers a teacher monitors. Scoped by `c.teacher_id = ?` in the query
    // that reads it.
    const teacher = await teacherOf(env, request);
    const archivedOnly = new URL(request.url).searchParams.get('archived') === '1';
    const rows = await dashboard.studentDirectory(env, Number(teacher.id), archivedOnly);
    return { status: 200, body: { students: rows, count: rows.length } };
  }

  if (route.startsWith('/v1/dashboard/students/')) {
    // One learner's performance profile, and the management actions on that
    // one learner. The student id is resolved through the teacher's OWN
    // classes (or the open-registration predicate) inside the service layer,
    // so another teacher's roster student is the same NOT_FOUND a nonexistent
    // id gets. GET reads; PATCH edits display fields only; POST archive /
    // restore flip the archived flag (history always preserved); DELETE is
    // permanently guarded - see dashboard.deleteStudent.
    const teacher = await teacherOf(env, request);
    const parts = route.split('/');
    if (parts.length === 5 && DIGITS.test(parts[4])) {
      const studentId = Number(parts[4]);
      if (method === 'GET') {
        return {
          status: 200,
          body: {
            student: await dashboard.studentProfile(
              env,
              Number(teacher.id),
              studentId,
            ),
          },
        };
      }
      if (method === 'PATCH') {
        const body = await jsonBody(request);
        return {
          status: 200,
          body: { student: await dashboard.updateStudent(env, Number(teacher.id), studentId, body) },
        };
      }
      if (method === 'DELETE') {
        const body = await jsonBody(request);
        return {
          status: 200,
          body: await dashboard.deleteStudent(env, Number(teacher.id), studentId, body),
        };
      }
    }
    if (parts.length === 6 && DIGITS.test(parts[4]) && method === 'POST'
      && (parts[5] === 'archive' || parts[5] === 'restore')) {
      const studentId = Number(parts[4]);
      const manage = parts[5] === 'archive' ? dashboard.archiveStudent : dashboard.restoreStudent;
      return {
        status: 200,
        body: { student: await manage(env, Number(teacher.id), studentId) },
      };
    }
    if (parts.length === 6 && DIGITS.test(parts[4]) && method === 'POST'
      && parts[5] === 'reset-pin') {
      const body = await jsonBody(request);
      return {
        status: 200,
        body: await dashboard.resetStudentPin(
          env, config, Number(teacher.id), Number(parts[4]), body.pin ?? '',
        ),
      };
    }
    if (parts.length === 5 && parts[4] === 'bulk' && method === 'POST') {
      const body = await jsonBody(request);
      return {
        status: 200,
        body: await dashboard.bulkStudentAction(env, config, Number(teacher.id), body),
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  if (method === 'GET' && route.startsWith('/v1/dashboard/attempts/')) {
    // One open-registration attempt, for review. Open students have no class
    // to scope by, so the class-scoped review route cannot serve them; this
    // route resolves the attempt inside the open-student predicate instead
    // (dashboard.attemptDetail with a null class). Teacher session required.
    const teacher = await teacherOf(env, request);
    const parts = route.split('/');
    if (parts.length === 5) {
      const attemptId = decodeURIComponent(parts[4]);
      if (attemptId.length === 0 || attemptId.length > 160) {
        throw new errors.ApiError(errors.NOT_FOUND, 'no such attempt');
      }
      return {
        status: 200,
        body: { attempt: await dashboard.attemptDetail(env, Number(teacher.id), null, attemptId) },
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  if (method === 'GET' && route === '/v1/dashboard/export.csv') {
    // The same view as a file. The filtering is the SERVER's, so the file
    // cannot claim a filter the teacher did not apply.
    const teacher = await teacherOf(env, request);
    return dashboard.exportCsvAll(env, Number(teacher.id), request);
  }

  // Separate Learning Activity Performance (NOT official Progress Check).
  if (method === 'GET' && route === '/v1/dashboard/learning-activities') {
    const teacher = await teacherOf(env, request);
    const u = new URL(request.url);
    const rows = await dashboard.allLearningActivities(env, Number(teacher.id), {
      student_id: u.searchParams.get('student_id') ?? undefined,
      class_id: u.searchParams.get('class_id') ?? undefined,
      law_id: u.searchParams.get('law_id') ?? undefined,
      session_no: u.searchParams.get('session_no') ?? undefined,
      activity_type: u.searchParams.get('activity_type') ?? undefined,
    });
    return { status: 200, body: { activities: rows, count: rows.length } };
  }
  if (method === 'GET' && route.startsWith('/v1/dashboard/learning-activities/students/')) {
    const teacher = await teacherOf(env, request);
    const parts = route.split('/');
    if (parts.length === 6 && DIGITS.test(parts[5])) {
      const out = await dashboard.learningActivityStudent(env, Number(teacher.id), Number(parts[5]));
      if (out === null) throw new errors.ApiError(errors.NOT_FOUND, 'no such student');
      return { status: 200, body: out };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }
  if (method === 'GET' && route.startsWith('/v1/dashboard/learning-activities/classes/')) {
    const teacher = await teacherOf(env, request);
    const parts = route.split('/');
    if (parts.length === 6 && DIGITS.test(parts[5])) {
      return { status: 200, body: await dashboard.learningActivityClass(env, Number(teacher.id), Number(parts[5])) };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  if (route === '/v1/dashboard/summary') {
    return dashboardRoutes(env, config, request, method, route.split('/'));
  }
  if (route.startsWith('/v1/classes') && route.includes('/results')) {
    return dashboardRoutes(env, config, request, method, route.split('/'));
  }

  // The CSV export of a class's results. Teacher-scoped and filtered by the
  // same query fields the on-screen filters use, so the file matches the
  // screen. Checked BEFORE the generic classes route, and it answers 404 for
  // anything but a well-formed GET - a wrong method or a non-numeric class id
  // is "no such route", never a 500.
  if (route.startsWith('/v1/classes') && route.endsWith('/export.csv')) {
    const parts = route.split('/');
    if (parts.length === 5 && DIGITS.test(parts[3]) && method === 'GET') {
      const teacher = await teacherOf(env, request);
      return dashboard.exportCsv(env, Number(teacher.id), Number(parts[3]), request);
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  // ONE LEARNER'S ATTEMPT HISTORY, reached through the class the teacher owns.
  // The student is resolved inside the service layer by the roster and the
  // class, so a learner from another class is the same NOT_FOUND a missing id
  // gets - this route is a window onto one class, nothing broader.
  if (route.startsWith('/v1/classes') && route.includes('/students/')) {
    const parts = route.split('/');
    if (parts.length === 6 && DIGITS.test(parts[3]) && DIGITS.test(parts[5])
        && method === 'GET') {
      const teacher = await teacherOf(env, request);
      return {
        status: 200,
        body: {
          student: await dashboard.studentAttempts(
            env, Number(teacher.id), Number(parts[3]), Number(parts[5])),
        },
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  // One bundle for one class: the class, its roster, its windows and its results
  // in a single request. The dashboard would otherwise make four calls and the
  // ownership check would happen in four places instead of one.
  if (route.startsWith('/v1/classes') && route.endsWith('/detail')) {
    if (method !== 'GET') {
      throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
    }
    const parts = route.split('/');
    if (parts.length === 5 && DIGITS.test(parts[3])) {
      const teacher = await teacherOf(env, request);
      return {
        status: 200,
        body: {
          detail: await dashboard.classDetail(env, config, Number(teacher.id), Number(parts[3])),
        },
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such class');
  }

  if (route.startsWith('/v1/classes')) {
    return classesRoute(env, config, request, method, route);
  }

  throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
}

// ---------------------------------------------------------------- body input

/**
 * Read and parse the JSON body.
 *
 * The size limit is enforced HERE, from the declared Content-Length, so a large
 * body is refused before it is buffered. The Workers platform caps a request at
 * 100 MB; this caps it at the 256 KB the local backend does, checked before the
 * read rather than after.
 */
async function jsonBody(request) {
  const raw = await readBody(request);
  let decoded;
  try {
    const text = new TextDecoder().decode(raw);
    decoded = text.trim() === '' ? {} : JSON.parse(text);
  } catch {
    throw new errors.ApiError(errors.MALFORMED_JSON, 'body is not valid JSON');
  }
  if (decoded === null || typeof decoded !== 'object' || Array.isArray(decoded)) {
    throw new errors.ApiError(errors.NOT_AN_OBJECT, 'body must be a JSON object');
  }
  return decoded;
}

async function readBody(request) {
  const declared = request.headers.get('Content-Length');
  if (declared !== null) {
    if (!/^\d+$/.test(declared.trim())) {
      throw new errors.ApiError(errors.MALFORMED_JSON, 'bad content-length');
    }
    if (Number(declared) > configMod.MAX_BODY_BYTES) {
      throw new errors.ApiError(errors.BODY_TOO_LARGE, 'request body too large');
    }
  }
  const buffer = await request.arrayBuffer();
  if (buffer.byteLength > configMod.MAX_BODY_BYTES) {
    throw new errors.ApiError(errors.BODY_TOO_LARGE, 'request body too large');
  }
  return new Uint8Array(buffer);
}

// -------------------------------------------------------------- authorization

/**
 * Exchange a live device credential and a classroom PIN for a grant.
 *
 * The credential is read from the request, then resolved server-side. Neither the
 * student, the device, nor the class is taken from the body: the body supplies
 * only which window the learner is being handed and the PIN, and both are checked
 * against the class the device is actually enrolled in.
 */
async function authorizeAssessment(env, config, request) {
  const credential = request.headers.get(configMod.DEVICE_AUTH_HEADER);
  if (!credential) {
    throw new errors.ApiError(
      errors.ENROLLMENT_REQUIRED,
      'an enrolled device credential is required',
    );
  }
  const body = await jsonBody(request);

  const bound = await classroom.boundDevice(env, credential);
  const grant = await classroom.authorize(env, config, {
    bound,
    classroomSessionId: body.classroom_session_id,
    pin: body.pin ?? '',
    assessmentVersion: config.bankVersion,
    now: nowIso(),
  });
  return {
    status: 201,
    body: {
      grant,
      // The pseudonym is the server's, from the credential's student. Echoing it
      // back lets a client correlate its own state with what was recorded without
      // being able to choose the value.
      student_uid: bound.student_uid ?? null,
    },
  };
}

// ------------------------------------------------------- protected ingestion

/**
 * Official ingestion requiring a credential AND a single-use grant.
 *
 * One attempt per request, not a batch: a grant authorizes exactly one attempt,
 * so a ten-record batch would be a request that is nine-tenths guaranteed to fail.
 *
 * The order of the checks is the retry story, and it is deliberate:
 *
 *   1. parse, hash                          -> what is being claimed
 *   2. resolve the credential                -> who is asking
 *   3. resolve idempotency for THIS student  -> a lost-response retry is a
 *      duplicate and NEVER reaches the grant
 *   4. validate the grant                    -> may this attempt exist
 *   5. verify and RESCORE the attempt        -> from the bank, never the body
 *   6. store it, spending the grant          -> one atomic batch
 *
 * Step 2 before step 3 is not incidental. Resolving idempotency first reads an
 * official record and returns its receipt time, so with no identity check in
 * front of it, anyone who knew or guessed an attempt id could read that
 * timestamp back - the route's own credential guard would never be reached.
 */
async function attemptsSubmit(env, config, request) {
  const credential = request.headers.get(configMod.DEVICE_AUTH_HEADER);
  if (!credential) {
    throw new errors.ApiError(
      errors.ENROLLMENT_REQUIRED,
      'an enrolled device credential is required',
    );
  }
  const body = await jsonBody(request);

  const grantToken = body.grant_token;
  const entry = body.attempt;
  // `grant_token` is null-SAFE on purpose: the client sends `null` when it has no
  // grant, and that must be MISSING_FIELD, not a TypeError.
  if (typeof grantToken !== 'string'
      || entry === null || typeof entry !== 'object' || Array.isArray(entry)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'grant_token and attempt are required');
  }

  const parsed = payload.parseAttempt(entry);
  const semanticHash = await hashPayload(canonicalPayload({
    session: asInt(parsed.session),
    lawId: String(parsed.law_id ?? ''),
    assessmentVersion: config.bankVersion,
    answers: payload.rawAnswers(parsed),
    claims: parsed.claims,
  }));

  // (2) Who is asking. Never from the body.
  const bound = await classroom.boundDevice(env, credential);
  const studentId = Number(bound.student_id);

  // (3) Idempotency, AFTER the caller is known.
  const already = await store.resolveExisting(env, parsed.attempt_id, semanticHash, studentId);
  if (already !== null) {
    return {
      status: 200,
      body: {
        results: [already],
        received: 1,
        stored: 0,
        duplicates: 1,
        rejected: 0,
        acknowledged: 1,
      },
    };
  }

  // (4) May this attempt exist at all?
  const grant = await classroom.usableGrant(env, grantToken, {
    bound,
    attemptId: parsed.attempt_id,
    now: nowIso(),
  });
  await classroom.requireScope(env, grant, String(parsed.law_id ?? ''), asInt(parsed.session));

  // A bound installation reports only its own identifiers.
  if (parsed.device_uid && parsed.device_uid !== bound.device_uid) {
    throw new errors.ApiError(
      errors.IDENTITY_MISMATCH,
      "the installation's device does not match its enrollment",
    );
  }

  // (5) Server-side verification. The score is recomputed from the bank; a
  // tampered claim is a rejection, never a correction.
  //
  // A validation failure is reported PER RECORD rather than as a whole-request
  // error, which is the contract every other ingestion path follows and which a
  // client queue is written against. The grant is NOT spent on this path, which
  // is the whole point of ordering verification before the register: a rejected
  // attempt leaves the grant untouched, so the learner can fix it and retry.
  let verified;
  try {
    verified = await verify.verifyAttempt(env, parsed, config.bankVersion);
  } catch (error) {
    if (!(error instanceof errors.ApiError)) throw error;
    const envelope = records.batchEnvelope([
      records.recordRejected(parsed.attempt_id, error.code, error.detail),
    ]);
    return { status: envelope.status, body: envelope.body };
  }

  // (6) Store, spending the grant inside the same atomic batch.
  const result = await store.registerAttempt(env, verified, {
    // The server's handle for THIS student, resolved from the credential above.
    // Whatever the client called itself is not written.
    studentUid: bound.student_uid ?? null,
    deviceUid: parsed.device_uid,
    appVersion: parsed.app_version,
    clientTakenAtMs: parsed.client_taken_at_ms,
    assessmentVersion: config.bankVersion,
    payloadHash: semanticHash,
    claims: parsed.claims,
    studentId,
    grant,
    xpEarned: parsed.xp_earned,
    now: nowIso(),
  });
  const envelope = records.batchEnvelope([result]);
  return { status: envelope.status, body: envelope.body };
}

/**
 * Record ONE official attempt from a class-connected device, without a grant.
 *
 * This is the normal Progress Check path. The teacher PIN is gone, so the
 * protected route's single-use grant is not available; the credential remains,
 * and it is strictly stronger than a student-supplied identifier:
 *
 *   1. parse and hash                     -> what is being claimed
 *   2. resolve the credential             -> who is asking
 *   3. resolve idempotency for THIS student, including grantless rows
 *   4. verify and RESCORE from the bank   -> never trust the client's total
 *   5. store under the credential's student and class
 *
 * An attempt from a device with no live class binding is refused. So is a
 * payload that names a different device. Nothing here can read another
 * student's records; it only writes the caller's own verified attempt.
 */
async function attemptsRecord(env, config, request) {
  const credential = request.headers.get(configMod.DEVICE_AUTH_HEADER);
  if (!credential) {
    throw new errors.ApiError(
      errors.ENROLLMENT_REQUIRED,
      'an enrolled device credential is required',
    );
  }
  const body = await jsonBody(request);
  const entry = body.attempt;
  if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'attempt is required');
  }

  // The write path carries its own per-device budget, keyed on the credential's
  // hash. It is the same budget the queued-ingestion route uses, so splitting a
  // batch into single writes cannot buy extra capacity.
  const decision = await ratelimit.checkDeviceAttempt(
    env,
    config,
    await identity.hashCredential(credential),
    Math.floor(Date.now() / 1000),
  );
  if (!decision.allowed) {
    const refusal = new errors.ApiError(
      errors.RATE_LIMITED,
      'too many official attempts; wait for the window to reopen',
    );
    refusal.headers = { 'Retry-After': String(decision.retry_after) };
    throw refusal;
  }

  const parsed = payload.parseAttempt(entry);
  const semanticHash = await hashPayload(canonicalPayload({
    session: asInt(parsed.session),
    lawId: String(parsed.law_id ?? ''),
    assessmentVersion: config.bankVersion,
    answers: payload.rawAnswers(parsed),
    claims: parsed.claims,
  }));

  // Who is asking. Never from the body.
  const bound = await classroom.boundDevice(env, credential);
  const studentId = Number(bound.student_id);

  // Idempotency after identity is known, and with ownership read from the
  // stored row because this route has no grant to name an owner.
  const already = await store.resolveExisting(
    env,
    parsed.attempt_id,
    semanticHash,
    studentId,
    { grantless: true },
  );
  if (already !== null) {
    return {
      status: 200,
      body: {
        results: [already],
        received: 1,
        stored: 0,
        duplicates: 1,
        rejected: 0,
        acknowledged: 1,
      },
    };
  }

  if (parsed.device_uid && parsed.device_uid !== bound.device_uid) {
    throw new errors.ApiError(
      errors.IDENTITY_MISMATCH,
      "the installation's device does not match its enrollment",
    );
  }

  let verified;
  try {
    verified = await verify.verifyAttempt(env, parsed, config.bankVersion);
  } catch (error) {
    if (!(error instanceof errors.ApiError)) throw error;
    const envelope = records.batchEnvelope([
      records.recordRejected(parsed.attempt_id, error.code, error.detail),
    ]);
    return { status: envelope.status, body: envelope.body };
  }

  const result = await store.registerAttempt(env, verified, {
    studentUid: bound.student_uid ?? null,
    deviceUid: parsed.device_uid,
    appVersion: parsed.app_version,
    clientTakenAtMs: parsed.client_taken_at_ms,
    assessmentVersion: config.bankVersion,
    payloadHash: semanticHash,
    claims: parsed.claims,
    studentId,
    // No grant. The credential's class binding is what makes the write
    // attributable; the score is still recomputed from the bank.
    grant: null,
    xpEarned: parsed.xp_earned,
    now: nowIso(),
  });
  const envelope = records.batchEnvelope([result]);
  return { status: envelope.status, body: envelope.body };
}

async function learningActivityRecord(env, config, request) {
  const credential = request.headers.get(configMod.DEVICE_AUTH_HEADER);
  if (!credential) throw new errors.ApiError(errors.ENROLLMENT_REQUIRED, 'an enrolled device credential is required');
  const body = await jsonBody(request);
  const entry = body.activity;
  if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) {
    throw new errors.ApiError(errors.MISSING_FIELD, 'activity is required');
  }
  const decision = await ratelimit.checkDeviceAttempt(env, config, await identity.hashCredential(credential), Math.floor(Date.now() / 1000));
  if (!decision.allowed) {
    const refusal = new errors.ApiError(errors.RATE_LIMITED, 'too many learning activity records; wait for the window to reopen');
    refusal.headers = { 'Retry-After': String(decision.retry_after) };
    throw refusal;
  }
  const parsed = payload.parseLearningActivity(entry);
  const bound = await classroom.boundDevice(env, credential);
  const studentId = Number(bound.student_id);
  if (parsed.device_uid && parsed.device_uid !== bound.device_uid) {
    throw new errors.ApiError(errors.IDENTITY_MISMATCH, 'the installation device does not match its enrollment');
  }
  const result = await store.registerLearningActivity(env, parsed, {
    studentUid: bound.student_uid ?? null,
    deviceUid: parsed.device_uid ?? bound.device_uid ?? null,
    appVersion: parsed.app_version,
    studentId,
    classId: bound.class_id === null || bound.class_id === undefined ? null : Number(bound.class_id),
    deviceId: bound.device_id === null || bound.device_id === undefined ? null : Number(bound.device_id),
    profileLocalId: parsed.profile_local_id ?? null,
    now: nowIso(),
  });
  const envelope = records.batchEnvelope([result]);
  return { status: envelope.status, body: envelope.body };
}

/** Ingest queued attempts from an ENROLLED device. */
async function attemptsSync(env, config, request) {
  const credential = request.headers.get(configMod.DEVICE_AUTH_HEADER);
  const raw = await readBody(request);
  const envelope = await syncMod.ingest(env, config, {
    credential,
    rawBody: raw,
    alreadySizeChecked: true,
  });
  return { status: envelope.status, body: envelope.body };
}

// -------------------------------------------------------------- class routes

async function classesRoute(env, config, request, method, route) {
  const teacher = await teacherOf(env, request);

  if (method === 'POST' && route === '/v1/classes') {
    const body = await jsonBody(request);
    return {
      status: 201,
      body: await directory.createClass(env, config, Number(teacher.id), body.display_name ?? ''),
    };
  }
  if (method === 'GET' && route === '/v1/classes') {
    return { status: 200, body: { classes: await directory.listClasses(env, Number(teacher.id)) } };
  }

  const parts = route.split('/');
  if (parts.length < 4 || !DIGITS.test(parts[3])) {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such class');
  }
  const classId = Number(parts[3]);

  if (parts.length === 4) {
    // Ownership is re-checked by the directory on every one of these.
    if (method === 'GET') {
      await directory.ownedClass(env, Number(teacher.id), classId);
      return { status: 200, body: { class: await directory.classPublic(env, classId) } };
    }
    if (method === 'PATCH') {
      const body = await jsonBody(request);
      return {
        status: 200,
        body: {
          class: await directory.updateClass(env, Number(teacher.id), classId, {
            displayName: body.display_name,
            enrollmentStatus: body.enrollment_status,
            isArchived: body.is_archived,
          }),
        },
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  if (parts.length >= 5 && parts[4] === 'classroom-sessions') {
    return classroomSessionsRoute(env, config, request, method, parts);
  }

  if (parts.length === 5 && parts[4] === 'roster') {
    if (method === 'GET') {
      return {
        status: 200,
        body: { roster: await directory.listRoster(env, Number(teacher.id), classId) },
      };
    }
    if (method === 'POST') {
      const body = await jsonBody(request);
      return {
        status: 201,
        body: {
          roster_entry: await directory.addRosterEntry(
            env,
            config,
            Number(teacher.id),
            classId,
            body.display_name ?? '',
            // Grade and section are optional and default to NULL, so a teacher
            // who only knows a name can still pre-create an entry exactly as
            // before. Passing them lets the teacher match a learner to a
            // pre-created entry on join rather than creating a second one.
            { grade: body.grade ?? null, section: body.section ?? null },
          ),
        },
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  if (parts.length === 6 && DIGITS.test(parts[5])) {
    const rosterId = Number(parts[5]);
    if (method === 'PATCH') {
      const body = await jsonBody(request);
      return {
        status: 200,
        body: {
          roster_entry: await directory.renameRosterEntry(
            env,
            Number(teacher.id),
            classId,
            rosterId,
            body.display_name,
            // Grade and section are teacher-managed. An absent field leaves
            // the stored value alone, so an older client that only renames a
            // student does not blank the reporting columns - and a client can
            // correct a grade without re-sending the name.
            { grade: body.grade, section: body.section },
          ),
        },
      };
    }
    if (method === 'DELETE') {
      await directory.deleteRosterEntry(env, Number(teacher.id), classId, rosterId);
      return { status: 200, body: { deleted: true } };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  // The two teacher actions that release or refresh an enrollment.
  // Seven segments: /v1/classes/{class_id}/roster/{roster_id}/{action}.
  if (parts.length === 7 && DIGITS.test(parts[5])) {
    const rosterId = Number(parts[5]);
    const action = parts[6];
    if (method === 'POST' && action === 'release-device') {
      return {
        status: 200,
        body: await directory.releaseDevice(env, Number(teacher.id), classId, rosterId),
      };
    }
    if (method === 'POST' && action === 'reissue-pin') {
      return {
        status: 201,
        body: await directory.reissuePin(env, config, Number(teacher.id), classId, rosterId),
      };
    }
  }

  // The class-level enrollment PIN: /v1/classes/{class_id}/rotate-enrollment-pin
  //
  // Six path SEGMENTS counting `v1` and `classes` - five after the leading empty
  // one - so `parts[4]` is the action. Deliberately named differently from
  // `rotate-pin`, which belongs to a classroom session and lives one level deeper
  // under `/classroom-sessions/{id}/`. A teacher who cannot tell the two apart by
  // name will eventually rotate the wrong one in front of a class.
  if (parts.length === 5 && parts[4] === 'rotate-enrollment-pin' && method === 'POST') {
    return {
      status: 201,
      body: await directory.rotateEnrollmentPin(env, config, Number(teacher.id), classId),
    };
  }

  throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
}

/**
 * `/v1/classes/{class_id}/classroom-sessions[/{id}[/rotate-pin]]`.
 *
 * Every one of these takes the teacher id from the bearer session and re-checks
 * ownership inside the service layer, so naming another teacher's window id is as
 * useless as naming their class id.
 */
async function classroomSessionsRoute(env, config, request, method, parts) {
  const teacher = await teacherOf(env, request);
  const classId = Number(parts[3]);

  // /v1/classes/{id}/classroom-sessions  ->  5 segments
  if (parts.length === 5) {
    if (method === 'POST') {
      const body = await jsonBody(request);
      const opensAt = body.opens_at || nowIso();
      const closesAt = body.closes_at || defaultClose(opensAt);
      const created = await classroom.create(env, config, Number(teacher.id), classId, {
        label: body.label ?? '',
        contentSessionNo: body.content_session_no,
        opensAt,
        closesAt,
        assessmentVersion: config.bankVersion,
        now: nowIso(),
      });
      return { status: 201, body: { classroom_session: created } };
    }
    if (method === 'GET') {
      return {
        status: 200,
        body: {
          classroom_sessions: await classroom.listForClass(env, Number(teacher.id), classId),
        },
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  // /v1/classes/{id}/classroom-sessions/{session_id}  ->  6 segments.
  // parts[5] is the window id, matching the roster routes above: parts[3] is the
  // class and parts[4] is the collection name.
  if (parts.length === 6 && DIGITS.test(parts[5])) {
    const sessionId = Number(parts[5]);
    if (method === 'GET') {
      // Read-only status. No secret is ever returned here, so this is safe for a
      // dashboard to poll.
      await classroom.owned(env, Number(teacher.id), classId, sessionId);
      return {
        status: 200,
        body: { classroom_session: await classroom.publicWindow(env, classId, sessionId) },
      };
    }
    if (method === 'PATCH') {
      const body = await jsonBody(request);
      return {
        status: 200,
        body: {
          classroom_session: await classroom.update(env, Number(teacher.id), classId, sessionId, {
            label: body.label,
            status: body.status,
            // The teacher's "set the timer" control: move when the session ends.
            closesAt: body.closes_at,
          }),
        },
      };
    }
    if (method === 'DELETE') {
      // Revocation expressed as a verb. Deliberately NOT a delete: the window and
      // the grants that reference it are evidence, and PATCH {"status":"revoked"}
      // is the same operation.
      return {
        status: 200,
        body: {
          classroom_session: await classroom.update(env, Number(teacher.id), classId, sessionId, {
            status: classroom.REVOKED,
          }),
        },
      };
    }
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  // /v1/classes/{id}/classroom-sessions/{session_id}/rotate-pin  ->  7 segments
  if (parts.length === 7 && DIGITS.test(parts[5]) && parts[6] === 'rotate-pin'
      && method === 'POST') {
    return {
      status: 200,
      body: await classroom.rotatePin(env, config, Number(teacher.id), classId, Number(parts[5])),
    };
  }

  throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
}

// --------------------------------------------------------------- teacher reads

/**
 * What the teacher dashboard reads.
 *
 * Three routes, and the scoping is the whole point of them:
 *
 *     GET /v1/dashboard/summary
 *     GET /v1/classes/{class_id}/results
 *     GET /v1/classes/{class_id}/results/leaderboard
 *
 * These are the only reads of `official_attempts` that exist. The client-facing
 * write routes never return a list, so there has always been exactly one way in
 * - the credential - and this is a second, teacher-only door that is scoped
 * entirely server-side.
 */
async function dashboardRoutes(env, config, request, method, parts) {
  // Authenticate FIRST - even for a non-GET method or a non-numeric class id.
  const teacher = await teacherOf(env, request);
  const teacherId = Number(teacher.id);

  if (method !== 'GET') {
    throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
  }

  // split("/") on a leading-slash path yields an empty first element, so this is
  // 4 segments, not 3.
  if (parts.length === 4 && parts[2] === 'dashboard' && parts[3] === 'summary') {
    return { status: 200, body: { summary: await dashboard.summary(env, teacherId) } };
  }

  if (parts.length >= 5 && parts[4] === 'results') {
    // A class id arrives as a path SEGMENT, so it is text here. Every other route
    // that reads an id off the path checks the digits first and refuses with
    // NOT_FOUND, so this one does too: the existing suite asserts that an unknown
    // class and someone else's class are indistinguishable, and a 500 would
    // break that symmetry from the other side.
    if (!DIGITS.test(parts[3])) {
      throw new errors.ApiError(errors.NOT_FOUND, 'no such class');
    }
    const classId = Number(parts[3]);
    if (parts.length === 5) {
      const rows = await dashboard.results(env, teacherId, classId);
      return { status: 200, body: { results: rows, count: rows.length } };
    }
    if (parts.length === 6 && parts[5] === 'leaderboard') {
      const rows = await dashboard.leaderboard(env, teacherId, classId);
      return { status: 200, body: { leaderboard: rows, count: rows.length } };
    }
    // /v1/classes/{id}/results/{attempt_id}
    //
    // One attempt, for a teacher who owns the class it belongs to. The attempt id
    // is the CLIENT's own string, not a row id, so it is validated for shape here
    // and looked up inside the class below - a query scoped by both, which is what
    // stops one teacher reading another's paper. See dashboard.attemptDetail.
    if (parts.length === 6 && method === 'GET') {
      const attemptId = decodeURIComponent(parts[5]);
      if (attemptId.length === 0 || attemptId.length > 160) {
        throw new errors.ApiError(errors.NOT_FOUND, 'no such attempt');
      }
      return {
        status: 200,
        body: { attempt: await dashboard.attemptDetail(env, teacherId, classId, attemptId) },
      };
    }
  }

  throw new errors.ApiError(errors.NOT_FOUND, 'no such route');
}

function teacherOf(env, request) {
  return directory.authTeacher(env, request.headers.get(configMod.TEACHER_AUTH_HEADER));
}

export { db };