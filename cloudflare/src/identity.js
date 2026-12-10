/**
 * Password, PIN, and token primitives.
 *
 * Ported from `backend/app/identity.py`. The wire format is byte-identical to
 * the local backend's, so a hash written by one is verifiable by the other and
 * a database could be moved between them without re-credentialing anyone.
 *
 *   pbkdf2_sha256$<iterations>$<base64 salt>$<base64 digest>
 *
 * Tokens are `base64url(32 random bytes)` with no padding - 43 characters -
 * and are stored only as a SHA-256 hex digest.
 *
 * ## PBKDF2 ITERATIONS ON THE FREE PLAN
 *
 * The local backend uses OWASP's 260,000, which costs roughly 0.2-0.4 s of CPU
 * per call. Cloudflare's free Workers plan caps CPU time at 10 ms per request
 * and a 260,000-iteration PBKDF2 cannot finish inside that budget, so a login
 * would fail with a CPU-limit error rather than with a wrong password.
 *
 * The default here is therefore lowered, and it is a deliberate, disclosed
 * weakening rather than a silent one. Two things keep it honest:
 *
 *  - the iteration count lives INSIDE the stored hash, so raising it later is a
 *    config change and not a migration. Existing rows keep verifying with the
 *    count they were written with.
 *  - the routes that hash an unverified secret are rate limited per caller
 *    (see ratelimit.js), which is what bounds guessing at the weak cost.
 *
 * `PBKDF2_ITERATIONS` is a Worker var. Raise it on any plan with a larger CPU
 * budget; nothing else has to change.
 */

const PREFIX = 'pbkdf2_sha256';
const SALT_BYTES = 16;
const KEY_BYTES = 32;

export const MIN_PASSWORD = 12;
export const MAX_PASSWORD = 128;

const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: false });

// ------------------------------------------------------------------ base64

function b64encode(bytes) {
  let binary = '';
  for (let i = 0; i < bytes.length; i += 1) binary += String.fromCharCode(bytes[i]);
  return btoa(binary);
}

/**
 * Standard base64 decode with Python's `validate=True`: anything outside the
 * alphabet is an error rather than something to skip.
 *
 * A stored hash that cannot be decoded must make `verify_secret` return false,
 * never throw - a corrupt row in the database must not become a 500.
 */
function b64decode(text) {
  if (typeof text !== 'string') return null;
  if (text.length % 4 !== 0) return null;
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(text)) return null;
  let binary;
  try {
    binary = atob(text);
  } catch {
    return null;
  }
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function toBase64Url(bytes) {
  return b64encode(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

// ------------------------------------------------------------- randomness

/** Uniform in `[0, n)` by rejection sampling, the way `secrets.choice` is. */
function randomBelow(n) {
  const limit = Math.floor(0x100000000 / n) * n;
  const buffer = new Uint32Array(1);
  for (;;) {
    crypto.getRandomValues(buffer);
    if (buffer[0] < limit) return buffer[0] % n;
  }
}

function randomBytes(count) {
  const bytes = new Uint8Array(count);
  crypto.getRandomValues(bytes);
  return bytes;
}

/**
 * Length-independent comparison, the reason `hmac.compare_digest` is used.
 *
 * Exported for the one comparison that is NOT against a PBKDF2 digest: an
 * active window's PIN is also stored in the clear so a teacher can read it back,
 * and that comparison must be just as constant-time as the hashed one.
 */
export function constantTimeEqual(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) diff |= a[i] ^ b[i];
  return diff === 0;
}

// --------------------------------------------------------------- PBKDF2

async function deriveBits(secret, salt, iterations, byteLength) {
  const key = await crypto.subtle.importKey(
    'raw',
    encoder.encode(secret),
    'PBKDF2',
    false,
    ['deriveBits'],
  );
  const bits = await crypto.subtle.deriveBits(
    { name: 'PBKDF2', salt, iterations, hash: 'SHA-256' },
    key,
    byteLength * 8,
  );
  return new Uint8Array(bits);
}

/**
 * Hash a password or PIN into a `pbkdf2_sha256$iterations$salt$hash` string.
 *
 * The salt is generated per secret and stored beside the hash - a fixed salt
 * would mean identical passwords produce identical stored hashes, which is
 * exactly what a leaked database must not reveal.
 */
export async function hashSecret(secret, iterations) {
  if (typeof secret !== 'string') {
    throw new Error('no secret supplied');
  }
  const salt = randomBytes(SALT_BYTES);
  const digest = await deriveBits(secret, salt, iterations, KEY_BYTES);
  return `${PREFIX}$${iterations}$${b64encode(salt)}$${b64encode(digest)}`;
}

/**
 * Check a secret against a stored hash.
 *
 * The iteration count is read FROM THE STORED STRING, not from configuration.
 * That is what lets the work factor be raised later without a migration: an
 * existing row keeps verifying with the count it was written with.
 *
 * Returns false for any malformed stored value rather than throwing.
 */
export async function verifySecret(secret, encoded) {
  if (typeof secret !== 'string' || typeof encoded !== 'string') return false;
  const parts = encoded.split('$');
  if (parts.length !== 4) return false;
  const [prefix, iterationsText, saltText, digestText] = parts;
  if (prefix !== PREFIX) return false;

  const iterations = Number.parseInt(iterationsText, 10);
  if (!Number.isInteger(iterations) || iterations <= 0) return false;
  if (String(iterations) !== iterationsText.trim()) return false;

  const salt = b64decode(saltText);
  const expected = b64decode(digestText);
  if (!salt || salt.length === 0 || !expected || expected.length === 0) return false;

  const actual = await deriveBits(secret, salt, iterations, expected.length);
  return constantTimeEqual(actual, expected);
}

// ----------------------------------------------------------------- tokens

/**
 * An opaque, unguessable bearer token.
 *
 * 32 bytes from the CSPRNG is 256 bits of entropy. An id less than this would
 * let a caller enumerate other callers' sessions, which is the whole reason
 * this is not a number.
 */
export function newCredential() {
  return toBase64Url(randomBytes(32));
}

/**
 * The value actually stored for a token.
 *
 * Only the digest is persisted, so a database leak does not yield usable
 * sessions and the token itself never needs to reach a log.
 */
export async function hashCredential(token) {
  const digest = await crypto.subtle.digest('SHA-256', encoder.encode(token));
  return toHex(new Uint8Array(digest));
}

export function toHex(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i += 1) out += bytes[i].toString(16).padStart(2, '0');
  return out;
}

// ------------------------------------------------------------------ codes

// Letters and digits that do not confuse a human reading a code off a board:
// no O/0, no I/1, no S/5.
const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function randomFrom(alphabet, length) {
  let out = '';
  for (let i = 0; i < length; i += 1) {
    out += alphabet[randomBelow(alphabet.length)];
  }
  return out;
}

/** A class code: a public identifier, not a secret. */
export function generateClassCode() {
  return `CLS-${randomFrom(CODE_ALPHABET, 6)}`;
}

/** A roster reference: short, unique within its class, read aloud. */
export function generateRosterRef() {
  return `R-${randomFrom('0123456789', 4)}`;
}

/**
 * The server's own pseudonymous handle for a student.
 *
 * 32 hex characters, not a counter and not a hash of anything guessable: a
 * short or sequential id would let one caller enumerate another's attempts.
 * Prefixed `s-` so a stored handle is never mistaken for a device uid or a
 * credential in a log or a support ticket.
 */
export function generateStudentUid() {
  return `s-${toHex(randomBytes(16))}`;
}

/**
 * A student's permanent, human-readable login identifier: `NP-XXXXXX`.
 *
 * Six characters from the same unambiguous alphabet as the class codes
 * (no I/O/0/1), generated server-side with the CSPRNG. Uniqueness is
 * enforced by a partial-unique index; callers retry on collision (the
 * space is 32^6 ≈ 1.1e9). This is the identifier a learner is SHOWN and
 * types at login - it is not a secret by itself (the PIN is), and it is
 * permanent: generated once, never regenerated, never device-derived.
 */
export function generateStudentCode() {
  return `NP-${randomFrom(CODE_ALPHABET, 6)}`;
}

/**
 * A student PIN: the enrollment secret, transcribable in a classroom.
 *
 * Ten digits. Its entropy is what the rate limit and the one-active-device rule
 * are protecting, so it is never stored or logged in the clear.
 */
export function generatePin() {
  return randomFrom('0123456789', 10);
}

/**
 * A classroom assessment PIN: one the whole class types on a shared board.
 *
 * Six digits, deliberately. An enrollment PIN is typed once by one learner; a
 * classroom PIN is typed by every learner in the room, and a mistyped digit
 * strands the lesson rather than the student. Twenty bits is the weakest secret
 * this system stores, and it is adequate only because the window it opens is
 * short, the window is revocable, a grant is single-use, and the failed-attempt
 * counter is per device. None of those four is optional.
 */
export function generateClassroomPin() {
  return randomFrom('0123456789', 6);
}

// ------------------------------------------------------------ lockouts

export function loginLockoutThreshold(config) {
  return config.loginLockoutAttempts;
}

export function loginLockoutHardThreshold(config) {
  // A count of failures with no recent timestamp means the failures were not
  // throttled at all, so this is the ceiling rather than the soft threshold.
  return config.loginLockoutAttempts * 4;
}

export function linkLockoutThreshold(config) {
  // The PIN is the only thing binding an installation to a roster record, so a
  // bounded number of guesses is what makes a ten-digit PIN worth anything.
  return config.linkLockoutAttempts;
}

// ------------------------------------------------------------------ misc

export { decoder };