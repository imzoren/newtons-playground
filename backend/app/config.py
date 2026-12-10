"""Configuration for the Phase 3A local prototype.

Everything is overridable from the environment, and NOTHING here is a secret.
The dev auth stub identifies a caller; it grants nothing and proves nothing. Do
not put a credential in this file - the honest place for those is Phase 3B.
"""

from __future__ import annotations

import os
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parent.parent
PROJECT_ROOT = BACKEND_ROOT.parent

# --- the authoritative question bank -----------------------------------------
# Absolute, not relative: the prototype must not depend on the working
# directory, and must never write to this file. Read-only, always.
BANK_SOURCE = Path(
    os.environ.get("NP_BANK_SOURCE", PROJECT_ROOT / "data" / "questions.json")
)

# The version label recorded against a bank load. A new approved content
# revision gets a new label, so past attempts stay bound to what scored them.
BANK_VERSION = os.environ.get("NP_BANK_VERSION", "v1-verified")

# --- local database ----------------------------------------------------------
_default_db = BACKEND_ROOT / "tmp" / "phase3a.db"
# Isolated scratch space. Every test gets its own database in here.
TEST_TMP = BACKEND_ROOT / "tmp" / "test"


def db_path() -> Path:
    """The working database, read from the environment at CALL time.

    Read on demand rather than frozen at import so a reviewer can point the whole
    prototype elsewhere without editing anything - which is also what makes the
    isolation claim in the test suite checkable rather than merely asserted.
    """
    return Path(os.environ.get("NP_DB_PATH", str(_default_db)))


# Kept as a module attribute for convenience, but prefer db_path() where the
# current value matters: this one will not see a later change to the environment.
DB_PATH = _default_db


# --- teacher self-registration ------------------------------------------------
#
# OFF unless NP_ALLOW_TEACHER_REGISTRATION is exactly "1".
#
# `POST /v1/teacher/register` mints a teacher account from an unauthenticated
# request. That is harmless on the loopback prototype it was built for and
# disqualifying on a public HTTPS endpoint, where "anyone who can reach the URL"
# would be able to create a teacher and then read every class's results. So the
# permissive behaviour is the opt-in, never the default.
#
# Read at CALL time for the same reason db_path() is: a test (or an operator
# changing a setting before the next request) must not need a module reload, and
# an import-time constant would freeze the first value the process ever saw.
def teacher_registration_enabled() -> bool:
    """Whether this deployment accepts public teacher self-registration.

    Anything other than the exact string "1" is closed. A typo, an empty value,
    or a value that merely looks truthy ("true", "yes", "on") therefore fails
    SAFE, which is the only direction a default like this can fail in.
    """
    return os.environ.get("NP_ALLOW_TEACHER_REGISTRATION", "") == "1"

# `GET /v1/healthz` is unauthenticated, so its body is public by definition.
# It answers `{status, variant}` only, unless this is switched on, which adds the
# descriptive keys (database path, bank path, bind host) an operator wants when
# working on the machine. Off by default: those keys are a map of the server's
# disk layout, and nothing about a health check needs them.
def health_describes_itself() -> bool:
    """Whether the health check describes the machine it runs on.

    Read at call time, like db_path() and teacher_registration_enabled(): an
    import-time constant would freeze whatever the value happened to be when
    the process started, and would make the switch untestable.
    """
    return os.environ.get("NP_HEALTH_VERBOSE", "") == "1"


# --- rate limiting (unauthenticated, CPU-expensive routes) -------------------
#
# Three routes hash a secret (PBKDF2, ~0.2-0.4s of CPU) before they know who is
# calling: teacher login, enrollment, and assessment authorization. Those are
# rate limited per connection - see app/ratelimit.py. The per-account lockouts
# above stay and remain the durable backstop; this bounds the volume.
#
# THE DEFAULTS ARE GENEROUS ON PURPOSE. A school usually puts every device
# behind ONE public address, so a per-IP limit is also a limit on the whole
# school. Sized for the worst legitimate case:
#
#   login      30 / window - a staff room signing in together after a bell
#   enroll     60 / window - a class of ~40 enrolling, plus retries
#   authorize  60 / window - one authorization per learner per assessment
#   register   10 / window - rare, and closed by default anyway
#
# Tighten for a private deployment with few users; raise if a real class is ever
# refused. Each is overridable per process without a code change.
RATE_LIMIT_WINDOW_SECONDS = float(os.environ.get("NP_RATE_LIMIT_WINDOW", "60"))
LOGIN_RATE_LIMIT = int(os.environ.get("NP_LOGIN_RATE_LIMIT", "30"))
REGISTER_RATE_LIMIT = int(os.environ.get("NP_REGISTER_RATE_LIMIT", "10"))
ENROLL_RATE_LIMIT = int(os.environ.get("NP_ENROLL_RATE_LIMIT", "60"))
AUTHORIZE_RATE_LIMIT = int(os.environ.get("NP_AUTHORIZE_RATE_LIMIT", "60"))

# Hard ceiling on tracked keys, across all limiters. Reaching it makes the
# limiter refuse NEW callers rather than grow, and forget ones that expire.
RATE_LIMIT_MAX_ENTRIES = int(os.environ.get("NP_RATE_LIMIT_MAX_ENTRIES", "20000"))


# --- server ------------------------------------------------------------------
HOST = os.environ.get("NP_HOST", "127.0.0.1")
PORT = int(os.environ.get("NP_PORT", "8765"))

# --- API limits --------------------------------------------------------------
MAX_BATCH = 50
MAX_QUESTION_OPTIONS = 12
MAX_BODY_BYTES = 256 * 1024

# --- session structure -------------------------------------------------------
# Verified against scripts/data/content_db.gd (ContentDB.SESSIONS) in
# scripts/data/content_db.gd:59-68. Sessions 5 and 8 carry no questions and can
# never legally be submitted.
KNOWN_LAWS = ("first", "second", "third")

DEV_AUTH_HEADER = "X-Dev-Student-UID"

# --- Phase 3B: teacher sessions and device credentials -----------------------
TEACHER_AUTH_HEADER = "Authorization"
DEVICE_AUTH_HEADER = "X-Device-Credential"

# How long a teacher session lives. A prototype default of a working day: long
# enough that a teacher is not logging in between every class, short enough that
# a laptop left open overnight stops being an open session.
SESSION_TTL_SECONDS = int(os.environ.get("NP_SESSION_TTL", "28800"))

# After this many failed logins an account is locked for LOGIN_LOCKOUT_SECONDS.
LOGIN_LOCKOUT_ATTEMPTS = int(os.environ.get("NP_LOGIN_LOCKOUT", "5"))
LOGIN_LOCKOUT_SECONDS = int(os.environ.get("NP_LOGIN_LOCKOUT_SECONDS", "900"))

# Enrollment: how many bad PINs a roster entry tolerates before it must be
# reissued by a teacher. This is also the DoS window - an attacker can burn
# another learner's PIN - which is why the teacher remedy exists and is
# documented rather than left implicit.
LINK_LOCKOUT_ATTEMPTS = int(os.environ.get("NP_LINK_LOCKOUT", "5"))

# PBKDF2-HMAC-SHA256 iterations. OWASP's current guidance; 260k costs roughly
# 0.4s per call on a development machine, which is the intended trade for an
# offline prototype. See docs/security-limitations.md.
PBKDF2_ITERATIONS = int(os.environ.get("NP_PBKDF2_ITERATIONS", "260000"))

# --- Phase 1: classroom assessment windows and grants ------------------------
#
# How long an assessment grant stays usable. Short on purpose: the grant covers
# writing ONE attempt after a learner has sat a ten-question Progress Check, so
# the window it needs to stay open for is the length of a single sitting plus a
# lost-response retry, not a lesson period.
GRANT_TTL_SECONDS = int(os.environ.get("NP_GRANT_TTL", "1800"))

# Failed classroom-PIN attempts tolerated by ONE DEVICE against ONE window
# before it must wait.
#
# The threshold is per (student, classroom session) and never per window or per
# class. A classroom PIN is shared, so a counter on the window itself would mean
# a single mistyped PIN locks out every learner in the room at once - the
# counter would be a denial-of-service tool aimed at the teacher's own class.
# Scoping it to the device means one confused tablet is slowed down and thirty
# students carrying on are not affected, which is the whole point of asking for
# a bound that "will not unnecessarily lock out an entire classroom".
PIN_ATTEMPT_THRESHOLD = int(os.environ.get("NP_PIN_ATTEMPTS", "10"))

# How long that one device waits. Deliberately short, and reset by a successful
# authorization or by the teacher rotating the PIN: a block that outlived the
# problem it solved would be its own outage.
PIN_BLOCK_SECONDS = int(os.environ.get("NP_PIN_BLOCK_SECONDS", "120"))


def describe() -> dict:
    """Non-secret configuration summary, for logs and the setup guide."""
    return {
        "bank_source": str(BANK_SOURCE),
        "bank_version": BANK_VERSION,
        "db_path": str(db_path()),
        "host": f"{HOST}:{PORT}",
        "max_batch": MAX_BATCH,
        "dev_auth_header": DEV_AUTH_HEADER,
        "teacher_auth_header": TEACHER_AUTH_HEADER,
        "device_auth_header": DEVICE_AUTH_HEADER,
        "session_ttl_seconds": SESSION_TTL_SECONDS,
    }
