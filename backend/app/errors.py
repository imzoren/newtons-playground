"""Error codes and their HTTP mapping.

One code per failure, each with a message that is SAFE to return to a caller.
No message repeats an internal path, a SQL fragment, or an identifier that could
carry information about another student's data.
"""

from __future__ import annotations

# Error codes. Stable strings: a client may branch on them, so renaming one is a
# breaking API change and must be treated as such.
MALFORMED_JSON = "MALFORMED_JSON"
BODY_TOO_LARGE = "BODY_TOO_LARGE"
NOT_AN_OBJECT = "NOT_AN_OBJECT"
BATCH_TOO_LARGE = "BATCH_TOO_LARGE"
EMPTY_BATCH = "EMPTY_BATCH"
MISSING_FIELD = "MISSING_FIELD"
INVALID_ATTEMPT_ID = "INVALID_ATTEMPT_ID"
UNKNOWN_SESSION = "UNKNOWN_SESSION"
SESSION_NOT_ASSESSABLE = "SESSION_NOT_ASSESSABLE"
LAW_MISMATCH = "LAW_MISMATCH"
UNKNOWN_BANK_VERSION = "UNKNOWN_BANK_VERSION"
QUESTION_SET_INCOMPLETE = "QUESTION_SET_INCOMPLETE"
QUESTION_ID_DUPLICATE = "QUESTION_ID_DUPLICATE"
QUESTION_ID_UNKNOWN = "QUESTION_ID_UNKNOWN"
QUESTION_ID_EXTRA = "QUESTION_ID_EXTRA"
ANSWER_VALUE_INVALID = "ANSWER_VALUE_INVALID"
CLAIMS_DISAGREE = "CLAIMS_DISAGREE"
PRACTICE_PAYLOAD = "PRACTICE_PAYLOAD"
NO_DEV_IDENTITY = "NO_DEV_IDENTITY"
ATTEMPT_ID_CONFLICT = "ATTEMPT_ID_CONFLICT"
INTERNAL = "INTERNAL"

# --- Phase 3B: teacher authentication ---------------------------------------
NOT_AUTHENTICATED = "NOT_AUTHENTICATED"
SESSION_EXPIRED = "SESSION_EXPIRED"
BAD_CREDENTIALS = "BAD_CREDENTIALS"
LOGIN_LOCKED = "LOGIN_LOCKED"
INVALID_EMAIL = "INVALID_EMAIL"
INVALID_USERNAME = "INVALID_USERNAME"
WEAK_PASSWORD = "WEAK_PASSWORD"
TEACHER_TAKEN = "TEACHER_TAKEN"

# --- Phase 3B: classes and rosters -------------------------------------------
NOT_FOUND = "NOT_FOUND"
INVALID_STATUS = "INVALID_STATUS"
CLASS_CODE_TAKEN = "CLASS_CODE_TAKEN"
ROSTER_REF_TAKEN = "ROSTER_REF_TAKEN"
ROSTER_UNKNOWN = "ROSTER_UNKNOWN"

# --- Phase 3B: enrollment ----------------------------------------------------
ENROLLMENT_REFUSED = "ENROLLMENT_REFUSED"
DEVICE_NOT_BOUND = "DEVICE_NOT_BOUND"
IDENTITY_MISMATCH = "IDENTITY_MISMATCH"
# Open registration: this device is already bound to a different student
# profile. 403, mirroring the Cloudflare backend. Deliberately distinct from
# the uniform ENROLLMENT_REFUSED: the state disclosed is the caller's own
# device binding, which the app can also see.
ENROLLMENT_DEVICE_BOUND = "ENROLLMENT_DEVICE_BOUND"

# --- Phase 3C: queued ingestion ----------------------------------------------
# Distinct from DEVICE_NOT_BOUND on purpose. That one answers "this credential
# is not linked to anything you may write as", which is the Phase 3A route's
# attribution concern. This one answers "an enrolled device is required here",
# and is a 401: the request is unauthenticated rather than merely unauthorised,
# so a client can tell "enrol first" apart from "your enrolment is no longer live".
ENROLLMENT_REQUIRED = "ENROLLMENT_REQUIRED"

# --- Phase 1: classroom sessions and assessment authorization -----------------
#
# A retired route is answered 410, not 404. "Gone" is the precise HTTP meaning
# here - this route existed, worked, and has been permanently withdrawn - and a
# client that met it before gets a code it can recognise and act on, instead of
# a bare "no such route" that looks like a typo.
ROUTE_RETIRED = "ROUTE_RETIRED"

# Self-registration is closed on this deployment. 403, not 401: the request is
# not unauthenticated, it is authenticated-as-nobody and refused by policy. 404
# would be wrong - the route exists and this deployment knows it.
#
# Deliberately NOT BAD_CREDENTIALS, LOGIN_LOCKED or TEACHER_TAKEN. Each of those
# is a statement about a teacher's own account, and this is a statement about the
# deployment. The distinction matters most for TEACHER_TAKEN: reusing it would
# confirm that an address IS registered even to a caller who may not register.
REGISTRATION_CLOSED = "REGISTRATION_CLOSED"

# Rate limited. 429 with a Retry-After header, which is what that status is for.
#
# Distinct from LOGIN_LOCKED and PIN_ATTEMPTS_BLOCKED, which are statements about
# an ACCOUNT being throttled and persist across the window. This one is a
# statement about the CONNECTION and expires with its window, so a caller that
# waits is served - which is the contract Retry-After communicates.
RATE_LIMITED = "RATE_LIMITED"

# EVERY authorization failure shares this one code and one status.
#
# Wrong PIN, unknown window, closed window, revoked window, expired window,
# unenrolled-in-this-class, and a request for the wrong content session are all
# indistinguishable to the caller. A response that separated them would let a
# stranger confirm which classroom sessions exist and when they ran, which is a
# roster of when to be in a building.
AUTHORIZATION_REFUSED = "AUTHORIZATION_REFUSED"

# Raised when the per-(student, window) failed-PIN counter trips. Separate from
# AUTHORIZATION_REFUSED so a client's UX can say "wait a moment" rather than
# "that PIN is wrong", but still emitted only for a request that presented a
# LIVE device credential - so an anonymous caller still cannot use the block to
# probe for a valid enrollment.
PIN_ATTEMPTS_BLOCKED = "PIN_ATTEMPTS_BLOCKED"

# A grant that is missing, expired, already spent, bound to another student or
# device, or issued under a PIN that has since been rotated. Distinct from
# AUTHORIZATION_REFUSED because it is a statement about the caller's own
# capability, not about a secret - there is nothing here worth hiding from
# whoever already holds the device.
GRANT_NOT_USABLE = "GRANT_NOT_USABLE"

# The attempt's law/session does not match the window the grant was issued for.
# Reported per record, like every other validation failure.
GRANT_SCOPE_MISMATCH = "GRANT_SCOPE_MISMATCH"

# HTTP status per code. 409 arises only from a conflicting attempt_id; rejection
# for validation is a 422-class outcome recorded per record inside a 207 batch.
_HTTP = {
    MALFORMED_JSON: 400,
    BODY_TOO_LARGE: 413,
    NOT_AN_OBJECT: 400,
    BATCH_TOO_LARGE: 422,
    EMPTY_BATCH: 422,
    MISSING_FIELD: 422,
    INVALID_ATTEMPT_ID: 422,
    UNKNOWN_SESSION: 422,
    SESSION_NOT_ASSESSABLE: 422,
    LAW_MISMATCH: 422,
    UNKNOWN_BANK_VERSION: 422,
    QUESTION_SET_INCOMPLETE: 422,
    QUESTION_ID_DUPLICATE: 422,
    QUESTION_ID_UNKNOWN: 422,
    QUESTION_ID_EXTRA: 422,
    ANSWER_VALUE_INVALID: 422,
    CLAIMS_DISAGREE: 422,
    PRACTICE_PAYLOAD: 422,
    NO_DEV_IDENTITY: 401,
    ATTEMPT_ID_CONFLICT: 409,
    INTERNAL: 500,
    # Phase 3B. Authentication failures are 401, ownership failures are 404 (see
    # the note in directory.owned_class - a 403 would confirm the class exists).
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
    # Every enrollment failure shares one code and one status on purpose: a
    # response that distinguished them would let a caller walk the roster.
    ENROLLMENT_REFUSED: 403,
    DEVICE_NOT_BOUND: 403,
    IDENTITY_MISMATCH: 403,
    ENROLLMENT_DEVICE_BOUND: 403,
    ENROLLMENT_REQUIRED: 401,
    # Phase 1.
    ROUTE_RETIRED: 410,
    REGISTRATION_CLOSED: 403,
    RATE_LIMITED: 429,
    AUTHORIZATION_REFUSED: 403,
    PIN_ATTEMPTS_BLOCKED: 429,
    GRANT_NOT_USABLE: 403,
    GRANT_SCOPE_MISMATCH: 422,
}

# The per-record status vocabulary used inside a batch response.
STORED = "stored"
DUPLICATE = "duplicate"
REJECTED = "rejected"


def status_for_code(code: str) -> str:
    """Which record status a given error code implies."""
    if code == ATTEMPT_ID_CONFLICT:
        return DUPLICATE
    return REJECTED


def http_for_code(code: str) -> int:
    return _HTTP.get(code, 422)


class ApiError(Exception):
    """A request that cannot be accepted, with a client-safe reason."""

    def __init__(self, code: str, detail: str = "") -> None:
        super().__init__(code)
        self.code = code
        self.detail = detail or code

    def http_status(self) -> int:
        return http_for_code(self.code)
