/**
 * Configuration for the Cloudflare Workers port.
 *
 * Ported from `backend/app/config.py`. The Python version reads `os.environ` at
 * CALL time; here the values arrive on the Worker's `env` object, which is read
 * per request in exactly the same way - so `ALLOW_TEACHER_REGISTRATION` still
 * takes effect the next request rather than the next deployment.
 *
 * NOTHING in this file is a secret, and nothing in it may ever become one.
 */

// ---------------------------------------------------------------- constants
// Not tunable, because the contract depends on them.

export const MAX_BATCH = 50;
export const MAX_BODY_BYTES = 256 * 1024;

// The APPROVED assessment bank: all eight sessions, with the official
// Progress Check length per session.
//
// It used to say "sessions 5 and 8 are empty" and "ten questions each" - the
// shape of the placeholder bank that shipped before the official EDUC
// curriculum replaced it. That stale expectation was not merely out of date:
// it made the local D1 refuse to seed, so the whole cloud suite could not
// start, and it would have made the deployed server refuse every official
// attempt as "not the approved 10 questions".
//
// The bank is the authority for what an assessment holds. The seed checks it
// against exactly this table, and the server reads the length it seeded.
//
// RECONCILED 2026-12-06: these counts mirror the app's current
// `data/questions.json` (161 questions: S5 holds 21, every other session 20),
// which is the bank the Godot app actually serves. The DEPLOYED staging bank
// is still `v2-official-150` (20,15,20,20,15,20,20,20) and is NOT reseeded by
// this change: adopting 161 on staging requires EDUC approval of the expanded
// S2/S5 content (see COMPLETE_BACKEND_OFFLINE_FIRST_ADMIN_REPAIR_REPORT.md).
// Runtime scoring reads the seeded rows under env BANK_VERSION; this table
// only gates assessability (sessions with count > 0) and seed validation.
export const SESSION_QUESTION_COUNTS = {
  1: 20, 2: 20, 3: 20, 4: 20, 5: 21, 6: 20, 7: 20, 8: 20,
};

export const TOTAL_QUESTIONS = 161;

export const KNOWN_LAWS = ['first', 'second', 'third'];

// Session -> law. A declared duplication of the app's `ContentDB.SESSIONS`
// table (scripts/data/content_db.gd). See backend/app/structure.py for why it
// is duplicated rather than parsed.
export const SESSION_TO_LAW = {
  1: 'first',
  2: 'first',
  3: 'second',
  4: 'second',
  5: 'second',
  6: 'third',
  7: 'third',
  8: 'third',
};

export function lawForSession(sessionNo) {
  return SESSION_TO_LAW[Number(sessionNo)] ?? null;
}

export function assessableSessions() {
  return Object.keys(SESSION_QUESTION_COUNTS)
    .map(Number)
    .filter((s) => SESSION_QUESTION_COUNTS[s] > 0)
    .sort((a, b) => a - b);
}

// ------------------------------------------------------------------- headers

export const TEACHER_AUTH_HEADER = 'Authorization';
export const DEVICE_AUTH_HEADER = 'X-Device-Credential';
// Read by NOTHING. Deliberately inert: it is kept only so the Android client's
// header list is not "fixed", which would be a change to a file this migration
// must not touch.
export const DEV_AUTH_HEADER = 'X-Dev-Student-UID';

// ------------------------------------------------------------------- parsing

function int(env, name, fallback) {
  const raw = env[name];
  if (raw === undefined || raw === null || String(raw).trim() === '') return fallback;
  const parsed = Number.parseInt(String(raw), 10);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function num(env, name, fallback) {
  const raw = env[name];
  if (raw === undefined || raw === null || String(raw).trim() === '') return fallback;
  const parsed = Number(String(raw));
  return Number.isFinite(parsed) ? parsed : fallback;
}

function bool(env, name) {
  return env[name] !== undefined && String(env[name]) === '1';
}

/**
 * Resolve the effective configuration for one request.
 *
 * Nothing is cached at module scope: the whole point of reading at call time is
 * that an operator changing a var sees the change on the next request, and that
 * `registration is closed` fails safe rather than inheriting whatever value the
 * isolate happened to warm up with.
 */
export function settings(env) {
  return {
    bankVersion: env.BANK_VERSION ? String(env.BANK_VERSION) : 'v1-verified',

    // OFF unless the value is exactly "1". A typo, an empty value, or a value
    // that merely looks truthy ("true", "yes", "on") therefore fails SAFE,
    // which is the only direction a default like this can fail in.
    registrationEnabled: bool(env, 'ALLOW_TEACHER_REGISTRATION'),

    // Off by default: these keys describe the deployment, and a health check is
    // unauthenticated, so its body is public by definition.
    healthVerbose: bool(env, 'HEALTH_VERBOSE'),

    rateLimitWindowSeconds: num(env, 'RATE_LIMIT_WINDOW', 60),
    loginRateLimit: int(env, 'LOGIN_RATE_LIMIT', 30),
    registerRateLimit: int(env, 'REGISTER_RATE_LIMIT', 10),
    enrollRateLimit: int(env, 'ENROLL_RATE_LIMIT', 60),
    authorizeRateLimit: int(env, 'AUTHORIZE_RATE_LIMIT', 60),
    // Open student registration is unauthenticated and writes a student +
    // device row per call, so it carries the shared caller budget like the
    // other enrolment routes (60/minute per caller address by default).
    studentRegisterRateLimit: int(env, 'STUDENT_REGISTER_RATE_LIMIT', 60),
    rateLimitMaxEntries: int(env, 'RATE_LIMIT_MAX_ENTRIES', 20000),

    // The official-attempt WRITE path, per device. It sits outside the shared
    // caller limiter on purpose - these routes authenticate by an indexed hash
    // lookup, and one classroom behind one address must not throttle itself -
    // so the write path carries its own budget, keyed on the credential's hash.
    // Sixty official attempts per device per hour is far above a classroom.
    attemptRateLimit: int(env, 'ATTEMPT_RATE_LIMIT', 60),
    attemptRateLimitWindowSeconds: int(env, 'ATTEMPT_RATE_LIMIT_WINDOW', 3600),

    sessionTtlSeconds: int(env, 'SESSION_TTL', 28800),
    loginLockoutAttempts: int(env, 'LOGIN_LOCKOUT', 5),
    loginLockoutSeconds: int(env, 'LOGIN_LOCKOUT_SECONDS', 900),
    linkLockoutAttempts: int(env, 'LINK_LOCKOUT', 5),

    // See the note on PBKDF2_ITERATIONS in identity.js. Cloudflare's free
    // Workers plan caps CPU time at 10 ms per request, and OWASP's 260,000
    // iterations cannot be completed inside that budget. The stored hash is
    // self-describing, so this can be raised on a plan that affords it without
    // a migration - every existing row already says which count it used.
    pbkdf2Iterations: int(env, 'PBKDF2_ITERATIONS', 10000),

    grantTtlSeconds: int(env, 'GRANT_TTL', 1800),
    pinAttempts: int(env, 'PIN_ATTEMPTS', 10),
    pinBlockSeconds: int(env, 'PIN_BLOCK_SECONDS', 120),
  };
}

/** The non-secret summary `GET /v1/healthz` returns when HEALTH_VERBOSE is on. */
export function describe(config, variant) {
  return {
    bank_version: config.bankVersion,
    variant,
    max_batch: MAX_BATCH,
    dev_auth_header: DEV_AUTH_HEADER,
    teacher_auth_header: TEACHER_AUTH_HEADER,
    device_auth_header: DEVICE_AUTH_HEADER,
    session_ttl_seconds: config.sessionTtlSeconds,
    runtime: 'cloudflare-worker-d1',
  };
}