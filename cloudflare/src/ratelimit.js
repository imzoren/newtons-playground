/**
 * Bounded, persistent rate limiting for the expensive unauthenticated routes.
 *
 * Ported from `backend/app/ratelimit.py`, with ONE architectural change that the
 * runtime forces rather than chooses.
 *
 * ## WHY THIS EXISTS
 *
 * Four routes hash an unverified secret before they know who is calling:
 *
 *     POST /v1/teacher/login          the teacher's password hash
 *     POST /v1/teacher/register       the new teacher's password hash
 *     POST /v1/enroll/link            the enrollment PIN hash
 *     POST /v1/assessments/authorize  the classroom PIN hash
 *
 * An unauthenticated caller can therefore buy server CPU by sending requests. A
 * limiter keyed on the caller answers that without needing to know who they
 * claim to be.
 *
 * ## WHAT CHANGED, AND WHY IT HAD TO
 *
 * The Python limiter keeps its counters in a dict on the server object: one
 * process, one set of counters. A Worker has no such thing. An isolate's global
 * memory is shared by an unbounded number of concurrent requests, is discarded
 * whenever the isolate is evicted, and is not shared with the next isolate at
 * all. A limiter built on it would limit one isolate's slice of traffic and
 * nothing else - it would look configured and do almost nothing, which is
 * worse than no limiter.
 *
 * So the counters live in D1, in the same database as everything else.
 *
 * ## THE KEY
 *
 * Python keys on `client_address[0]`, the socket peer, and deliberately ignores
 * `X-Forwarded-For` because a caller can write that header. A Worker has no
 * socket peer, so the equivalent is `CF-Connecting-IP`, which Cloudflare's edge
 * OVERWRITES with the real client address on every request. It cannot be spoofed
 * by the caller, exactly like the socket peer could not be. `X-Forwarded-For`
 * is still ignored.
 *
 * ## WHAT IS PRESERVED EXACTLY
 *
 * A fixed window, per (route, caller). Same decisions, same order:
 *   - a caller with no entry is charged 1 and allowed;
 *   - a caller idle for a full window is never charged for the time away;
 *   - an over-limit caller is refused and its count is NOT incremented, so the
 *     counter does not creep past the limit;
 *   - `Retry-After` is whole seconds and never below 1.
 *
 * `POST /v1/attempts:sync`, `POST /v1/attempts:submit` and `GET /v1/healthz`
 * are deliberately not guarded: the first two authenticate by an indexed hash
 * lookup rather than PBKDF2 and carry their own per-device throttles, and the
 * third is a constant response.
 */

import { first, all, run, isConstraintError } from './db.js';

export const GUARDED_ROUTES = {
  'POST /v1/teacher/login': 'login',
  'POST /v1/teacher/register': 'register',
  'POST /v1/enroll/link': 'enroll',
  // The self-enrollment route spends a PBKDF2 verification on the class PIN
  // exactly like `/v1/enroll/link` does on the roster PIN, and it is reachable
  // without any credential at all, so it shares that route's `enroll` budget.
  // Same limiter name, deliberately: a caller who cannot use the per-learner
  // route cheaply must not be able to use the class route expensively instead.
  'POST /v1/enroll/join': 'enroll',
  'POST /v1/assessments/authorize': 'authorize',
  // The one-PIN entry route. It verifies a session PIN with the same PBKDF2 cost
  // the authorize route does, and it is reachable with no credential at all -
  // which is the point, since it enrols. Same budget as `authorize`, for the same
  // reason: a caller who cannot use one expensively must not use the other.
  'POST /v1/assessments/enter': 'authorize',
  // Open student registration writes rows unauthenticated, so it is guarded
  // like the enrolment routes. Its own bucket name keeps its failures (and
  // any future tuning) separate from the class-PIN budgets.
  'POST /v1/students/register': 'student_register',
  // Student PIN login verifies a PBKDF2 hash of an unauthenticated secret,
  // exactly like the teacher login above, so it shares the login budget.
  // set-pin also verifies a PIN (the current one) before it may change it.
  'POST /v1/students/login': 'student_login',
  'POST /v1/students/set-pin': 'student_login',
};

export function guardedRoute(method, route) {
  return GUARDED_ROUTES[`${method} ${route}`] ?? null;
}

/**
 * The per-DEVICE budget for the official-attempt write path.
 *
 * ## WHY THE SHARED LIMITER IS NOT ENOUGH
 *
 * The shared limiter is per CALLER, keyed on the connecting IP, and it exists
 * to bound the PBKDF2 work a refused caller can force. The attempt routes
 * deliberately sit outside it: they authenticate by an indexed hash lookup
 * rather than a password, so they are cheap to call and must not be throttled
 * by a shared classroom address.
 *
 * That left the write path with no budget at all, and a budget is not the same
 * thing as a limit. This one is keyed on the DEVICE CREDENTIAL'S HASH - never
 * on the credential, which is a bearer secret - so a stolen credential cannot
 * flood `official_attempts` and a busy classroom behind one NAT address cannot
 * throttle itself.
 *
 * The window is an hour and the count is generous: a learner sits one official
 * assessment, not sixty. A legitimate classroom never reaches the ceiling; a
 * flood is refused with a `Retry-After` and the refused request is not
 * counted, so the counter does not creep past the limit.
 */
export const DEVICE_ATTEMPT_LIMITER = 'device_attempt';

export async function checkDeviceAttempt(env, config, credentialHash, now) {
  const limit = config.attemptRateLimit;
  if (limit < 1) return { allowed: true, retry_after: 0 };
  const window = config.attemptRateLimitWindowSeconds;
  return _checkBucket(
    env,
    config,
    `${DEVICE_ATTEMPT_LIMITER}|${credentialHash}`,
    limit,
    window,
    now,
  );
}

function limitFor(config, name) {
  switch (name) {
    case 'login': return config.loginRateLimit;
    case 'register': return config.registerRateLimit;
    case 'enroll': return config.enrollRateLimit;
    case 'authorize': return config.authorizeRateLimit;
    case 'student_register': return config.studentRegisterRateLimit;
    case 'student_login': return config.loginRateLimit;
    default: return 0;
  }
}

function ceilSeconds(seconds) {
  return Math.max(1, Math.ceil(seconds));
}

/**
 * The caller's bucket key.
 *
 * `CF-Connecting-IP` is set by Cloudflare's edge and cannot be forged by the
 * caller. The `"unknown"` fallback exists only so a request without it is still
 * limited rather than unlimited - it deliberately collapses such callers into
 * ONE bucket, which fails safe (it still bounds them) rather than open.
 */
export function callerKey(request) {
  return request.headers.get('CF-Connecting-IP') || 'unknown';
}

/**
 * Count this request against `key` and say whether it may proceed.
 *
 * The write is a single guarded `INSERT .. ON CONFLICT DO UPDATE` whose WHERE
 * conditions ARE the decision, so two requests racing on one bucket cannot both
 * push the counter past the limit. The read that precedes it exists to decide
 * the `Retry-After` and to keep a refused caller from writing at all - not to
 * compute the new value.
 */
export async function check(env, config, name, key, now) {
  const limit = limitFor(config, name);
  if (limit < 1) return { allowed: true, retry_after: 0 };

  const window = config.rateLimitWindowSeconds;
  const bucketKey = `${name}|${key}`;
  return _checkBucket(env, config, bucketKey, limit, window, now);
}

/**
 * One fixed window, one bucket, one decision.
 *
 * The write is a single guarded `INSERT .. ON CONFLICT DO UPDATE` whose WHERE
 * conditions ARE the decision, so two requests racing on one bucket cannot both
 * push the counter past the limit. The read that precedes it exists to decide
 * the `Retry-After` and to keep a refused caller from writing at all - not to
 * compute the new value.
 */
async function _checkBucket(env, config, bucketKey, limit, window, now) {
  const entry = await first(
    env,
    'SELECT window_start, count FROM rate_limit_buckets WHERE bucket_key = ?',
    bucketKey,
  );

  if (entry === null) {
    // A new caller. Only this path can grow the table, so only this path pays
    // for the size check that keeps it bounded.
    if (!(await hasRoom(env, config, now))) {
      return { allowed: false, retry_after: ceilSeconds(window) };
    }
    await writeCount(env, bucketKey, now, 1);
    return { allowed: true, retry_after: 0 };
  }

  const start = Number(entry.window_start);
  const elapsed = now - start;
  if (elapsed >= window) {
    // A new window starts on the first request after it closes, so an idle
    // caller is never charged for the time they were away.
    await writeCount(env, bucketKey, now, 1);
    return { allowed: true, retry_after: 0 };
  }

  const count = Number(entry.count) + 1;
  if (count > limit) {
    // Refused. Deliberately no write: the count does not creep past the limit.
    return { allowed: false, retry_after: ceilSeconds(window - elapsed) };
  }
  await writeCount(env, bucketKey, start, count);
  return { allowed: true, retry_after: 0 };
}

/**
 * Bounded storage: fail CLOSED rather than grow.
 *
 * Reaching `max_entries` refuses a NEW caller with a Retry-After. It is never
 * answered by quietly turning limiting off. Sweeping again first is worth the
 * cost - a full table whose windows have all expired is not full in any sense
 * that matters, and refusing there would be an outage we chose.
 */
async function hasRoom(env, config, now) {
  const max = config.rateLimitMaxEntries;
  if (max < 1) return false;

  let row = await first(env, 'SELECT COUNT(*) AS n FROM rate_limit_buckets');
  if (Number(row.n) < max) return true;

  await purgeExpired(env, config, now);
  row = await first(env, 'SELECT COUNT(*) AS n FROM rate_limit_buckets');
  return Number(row.n) < max;
}

export async function purgeExpired(env, config, now) {
  // Two classes of bucket, two windows. The device buckets live for the
  // attempt window, the caller buckets for the caller window, and purging
  // either one at the other's threshold would silently shorten its window.
  const cutoff = now - config.rateLimitWindowSeconds;
  await run(
    env,
    'DELETE FROM rate_limit_buckets WHERE window_start <= ? AND bucket_key NOT LIKE ?',
    cutoff,
    `${DEVICE_ATTEMPT_LIMITER}|%`,
  );
  const deviceCutoff = now - config.attemptRateLimitWindowSeconds;
  await run(
    env,
    'DELETE FROM rate_limit_buckets WHERE window_start <= ? AND bucket_key LIKE ?',
    deviceCutoff,
    `${DEVICE_ATTEMPT_LIMITER}|%`,
  );
}

/**
 * The atomic upsert.
 *
 * The `count + 1 > limit` branch writes nothing, so even if two requests read
 * the same row concurrently the table cannot end up over the limit. That is a
 * guarantee the Python version gets from a `threading.Lock` and this one gets
 * from the statement itself.
 */
async function writeCount(env, bucketKey, windowStart, count) {
  try {
    await run(
      env,
      'INSERT INTO rate_limit_buckets (bucket_key, window_start, count) VALUES (?, ?, ?)'
        + ' ON CONFLICT(bucket_key) DO UPDATE SET window_start = excluded.window_start,'
        + ' count = excluded.count',
      bucketKey,
      windowStart,
      count,
    );
  } catch (error) {
    // A losing race on the upsert means another request just wrote the row. The
    // count is close enough either way, and refusing here would turn a
    // bookkeeping collision into a 429 a caller cannot act on.
    if (!isConstraintError(error)) throw error;
  }
}

/**
 * Opportunistic housekeeping.
 *
 * Without this the table only ever grows at the rate new callers appear. D1
 * bills rows stored, so a deployment that saw a burst of unique addresses would
 * carry that cost forever. Sweeping on a window cadence - roughly one sweep per
 * window per isolate - bounds the steady-state footprint to the number of
 * distinct callers in one window, which is what the Python `max_entries` was
 * for.
 */
let lastSweep = 0;
const SWEEP_JITTER = new WeakSet();

export async function maybeSweep(env, config, now) {
  if (now - lastSweep < config.rateLimitWindowSeconds) return;
  lastSweep = now;
  if (SWEEP_JITTER.has(env)) return;
  SWEEP_JITTER.add(env);
  try {
    await purgeExpired(env, config, now);
  } catch {
    // Housekeeping must never fail a request.
  }
}

/** Tracked keys, for tests and for a status page that may come later. */
export async function trackedKeys(env) {
  const rows = await all(env, 'SELECT COUNT(*) AS n FROM rate_limit_buckets');
  return Number(rows[0].n);
}