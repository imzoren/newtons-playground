/**
 * Error codes and their HTTP mapping.
 *
 * A verbatim port of `backend/app/errors.py`. These strings are the public
 * contract: the Android sync queue branches on them (`PERMANENT_CODES` in
 * `scripts/core/sync_queue.gd`) and the dashboard's JS branches on them too, so
 * renaming one is a breaking API change and must be treated as such.
 *
 * Nothing here is allowed to leak an internal path, a SQL fragment, or an
 * identifier that could carry another student's data.
 */

export const MALFORMED_JSON = 'MALFORMED_JSON';
export const BODY_TOO_LARGE = 'BODY_TOO_LARGE';
export const NOT_AN_OBJECT = 'NOT_AN_OBJECT';
export const BATCH_TOO_LARGE = 'BATCH_TOO_LARGE';
export const EMPTY_BATCH = 'EMPTY_BATCH';
export const MISSING_FIELD = 'MISSING_FIELD';
export const INVALID_ATTEMPT_ID = 'INVALID_ATTEMPT_ID';
export const UNKNOWN_SESSION = 'UNKNOWN_SESSION';
export const SESSION_NOT_ASSESSABLE = 'SESSION_NOT_ASSESSABLE';
export const LAW_MISMATCH = 'LAW_MISMATCH';
export const UNKNOWN_BANK_VERSION = 'UNKNOWN_BANK_VERSION';
export const QUESTION_SET_INCOMPLETE = 'QUESTION_SET_INCOMPLETE';
export const QUESTION_ID_DUPLICATE = 'QUESTION_ID_DUPLICATE';
export const QUESTION_ID_UNKNOWN = 'QUESTION_ID_UNKNOWN';
export const QUESTION_ID_EXTRA = 'QUESTION_ID_EXTRA';
export const ANSWER_VALUE_INVALID = 'ANSWER_VALUE_INVALID';
export const CLAIMS_DISAGREE = 'CLAIMS_DISAGREE';
export const PRACTICE_PAYLOAD = 'PRACTICE_PAYLOAD';
export const NO_DEV_IDENTITY = 'NO_DEV_IDENTITY';
export const ATTEMPT_ID_CONFLICT = 'ATTEMPT_ID_CONFLICT';
export const INTERNAL = 'INTERNAL';

// Teacher authentication.
export const NOT_AUTHENTICATED = 'NOT_AUTHENTICATED';
export const SESSION_EXPIRED = 'SESSION_EXPIRED';
export const BAD_CREDENTIALS = 'BAD_CREDENTIALS';
export const LOGIN_LOCKED = 'LOGIN_LOCKED';
export const INVALID_EMAIL = 'INVALID_EMAIL';
export const INVALID_USERNAME = 'INVALID_USERNAME';
export const WEAK_PASSWORD = 'WEAK_PASSWORD';
export const TEACHER_TAKEN = 'TEACHER_TAKEN';

// Classes and rosters.
export const NOT_FOUND = 'NOT_FOUND';
export const INVALID_STATUS = 'INVALID_STATUS';
export const CLASS_CODE_TAKEN = 'CLASS_CODE_TAKEN';
export const ROSTER_REF_TAKEN = 'ROSTER_REF_TAKEN';
export const ROSTER_UNKNOWN = 'ROSTER_UNKNOWN';

// Enrollment.
export const ENROLLMENT_REFUSED = 'ENROLLMENT_REFUSED';
export const DEVICE_NOT_BOUND = 'DEVICE_NOT_BOUND';
export const IDENTITY_MISMATCH = 'IDENTITY_MISMATCH';

// A self-enrollment asked for, while this installation is already enrolled in a
// DIFFERENT class.
//
// This is the one enrollment failure that is deliberately NOT folded into the
// uniform ENROLLMENT_REFUSED, and the reason is that the uniform refusal exists
// to hide the SERVER's state from a caller probing it. Here the state being
// disclosed is the caller's own: this phone already holds a live binding
// elsewhere, which the app also knows. Answering "try again" would be a lie that
// sends a learner and a teacher in circles; answering truthfully tells them the
// one thing that actually fixes it - the teacher releases the device, or the
// learner asks to be moved.
export const ENROLLMENT_DEVICE_BOUND = 'ENROLLMENT_DEVICE_BOUND';

// Queued ingestion.
export const ENROLLMENT_REQUIRED = 'ENROLLMENT_REQUIRED';

// Classroom sessions and assessment authorization.
export const ROUTE_RETIRED = 'ROUTE_RETIRED';
export const REGISTRATION_CLOSED = 'REGISTRATION_CLOSED';
export const RATE_LIMITED = 'RATE_LIMITED';
export const AUTHORIZATION_REFUSED = 'AUTHORIZATION_REFUSED';
export const PIN_ATTEMPTS_BLOCKED = 'PIN_ATTEMPTS_BLOCKED';
export const GRANT_NOT_USABLE = 'GRANT_NOT_USABLE';
export const GRANT_SCOPE_MISMATCH = 'GRANT_SCOPE_MISMATCH';

// The PIN is real, and it is for a different lesson than the one the learner
// selected.
//
// ## WHY THIS MAY BE SPOKEN AT ALL
//
// Every other entry refusal is deliberately uniform: a wrong PIN, a room that
// never existed and a room that ended are one answer, so nobody can walk a board
// PIN space by watching the error change. These two are different, and the reason
// is that they are only ever said to somebody already holding a LIVE PIN.
//
//   - PIN_OTHER_LESSON is answered only after the submitted PIN has been compared
//     equal to a session's own stored PIN. The holder of that PIN is the person it
//     was written on the board for, and which lesson it belongs to is printed
//     beside it. A guesser cannot reach this branch.
//   - SESSION_NOT_OPEN is answered only for a window of the lesson the learner
//     already selected whose PIN matches exactly, and says only that the window is
//     shut - which the learner can establish for themselves by asking.
//
// A wrong PIN, a typo and an unknown session all still produce AUTHORIZATION_REFUSED,
// so the difference between "that is not the PIN" and "that PIN is not this
// lesson" reveals nothing about any PIN the caller does not already hold.
export const PIN_OTHER_LESSON = 'PIN_OTHER_LESSON';
export const SESSION_NOT_OPEN = 'SESSION_NOT_OPEN';
// Student management: permanent deletion is refused while a student carries
// any assessment history (archive instead), and a delete whose typed
// confirmation does not match the student's name is a malformed request.
export const STUDENT_HAS_HISTORY = 'STUDENT_HAS_HISTORY';
export const STUDENT_CONFIRMATION_MISMATCH = 'STUDENT_CONFIRMATION_MISMATCH';

export const HTTP_FOR_CODE = {
  [MALFORMED_JSON]: 400,
  [BODY_TOO_LARGE]: 413,
  [NOT_AN_OBJECT]: 400,
  [BATCH_TOO_LARGE]: 422,
  [EMPTY_BATCH]: 422,
  [MISSING_FIELD]: 422,
  [INVALID_ATTEMPT_ID]: 422,
  [UNKNOWN_SESSION]: 422,
  [SESSION_NOT_ASSESSABLE]: 422,
  [LAW_MISMATCH]: 422,
  [UNKNOWN_BANK_VERSION]: 422,
  [QUESTION_SET_INCOMPLETE]: 422,
  [QUESTION_ID_DUPLICATE]: 422,
  [QUESTION_ID_UNKNOWN]: 422,
  [QUESTION_ID_EXTRA]: 422,
  [ANSWER_VALUE_INVALID]: 422,
  [CLAIMS_DISAGREE]: 422,
  [PRACTICE_PAYLOAD]: 422,
  [NO_DEV_IDENTITY]: 401,
  [ATTEMPT_ID_CONFLICT]: 409,
  [INTERNAL]: 500,

  NOT_AUTHENTICATED: 401,
  SESSION_EXPIRED: 401,
  BAD_CREDENTIALS: 401,
  LOGIN_LOCKED: 429,
  INVALID_EMAIL: 422,
  INVALID_USERNAME: 422,
  WEAK_PASSWORD: 422,
  TEACHER_TAKEN: 409,
  NOT_FOUND: 404,
  INVALID_STATUS: 422,
  CLASS_CODE_TAKEN: 409,
  ROSTER_REF_TAKEN: 409,
  ROSTER_UNKNOWN: 404,

  ENROLLMENT_REFUSED: 403,
  DEVICE_NOT_BOUND: 403,
  IDENTITY_MISMATCH: 403,
  ENROLLMENT_REQUIRED: 401,
  ENROLLMENT_DEVICE_BOUND: 403,

  ROUTE_RETIRED: 410,
  REGISTRATION_CLOSED: 403,
  RATE_LIMITED: 429,
  AUTHORIZATION_REFUSED: 403,
  PIN_ATTEMPTS_BLOCKED: 429,
  GRANT_NOT_USABLE: 403,
  GRANT_SCOPE_MISMATCH: 422,
  // Both are 403: the room did not open. Neither is 422, because nothing about the
  // REQUEST was malformed - the learner did exactly what the screen asked.
  PIN_OTHER_LESSON: 403,
  SESSION_NOT_OPEN: 403,
  STUDENT_HAS_HISTORY: 409,
  STUDENT_CONFIRMATION_MISMATCH: 422,
};

// The per-record status vocabulary used inside a batch response.
export const STORED = 'stored';
export const DUPLICATE = 'duplicate';
export const REJECTED = 'rejected';

export function httpForCode(code) {
  return HTTP_FOR_CODE[code] ?? 422;
}

/** A request that cannot be accepted, with a client-safe reason. */
export class ApiError extends Error {
  constructor(code, detail = '') {
    super(code);
    this.name = 'ApiError';
    this.code = code;
    this.detail = detail || code;
    // Headers this refusal must carry. A 429 is only actionable with a
    // `Retry-After`, and the write-path limiter is answered from deep inside
    // a route, so the refusal carries its own header rather than the router
    // having to know which limiter produced it.
    this.headers = {};
  }

  httpStatus() {
    return httpForCode(this.code);
  }
}