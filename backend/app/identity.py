"""Password, PIN, and token primitives.

Everything sensitive that Phase 3B stores goes through here. There is no other
path to a credential or a token in this prototype, and that is deliberate: a
credential should only ever be handled by code that has been thought about once.

Three primitives:

  - `hash_secret` / `verify_secret`   PBKDF2-HMAC-SHA256, salted
  - `new_credential`                  an opaque bearer token, stored only as a hash
  - `generate_pin` / `generate_code`  short human-transcribable codes

PBKDF2 is used because the Python standard library provides it and because the
prototype has no third-party dependency to add. It is a *deliberately* weaker
choice than `bcrypt`/`argon2` - those are memory-hard and PBKDF2 is not, so a
GPU cracks the latter faster for the same cost. That trade is accepted here
because the alternative was adding a dependency to an offline prototype, and it
is documented in `docs/security-limitations.md`. A production deployment must
replace it.
"""

from __future__ import annotations

import hashlib
import hmac
import secrets
from base64 import b64encode

from . import errors

# OWASP's current guidance for PBKDF2-HMAC-SHA256. Read at call time so a test
# can run the real algorithm without paying 400 ms per call.
ITERATIONS = 260_000

SALT_BYTES = 16
KEY_BYTES = 32

# A teacher password must be long enough that a guessed one is not a word, and
# short enough that hashing it cannot be used to burn CPU: PBKDF2 cost scales
# with input length, so an unbounded password would let an unauthenticated caller
# choose how expensive a server-side hash is.
MIN_PASSWORD = 12
MAX_PASSWORD = 128

# Login lockout: after this many failures the account is locked for a period.
# The thresholds are read through config so a deployment can tighten them.
def login_lockout_threshold() -> int:
    from . import config

    return config.LOGIN_LOCKOUT_ATTEMPTS


def login_lockout_hard_threshold() -> int:
    """A lockout that persists when there is no timestamp to measure against.

    A count of failures with no recent timestamp means the failures were not
    throttled at all, so this is the ceiling rather than the soft threshold.
    """
    from . import config

    return config.LOGIN_LOCKOUT_ATTEMPTS * 4


def link_lockout_threshold() -> int:
    """Enrollment attempts a roster entry may burn before a teacher must reissue.

    The PIN is the only thing binding an installation to a roster record, so a
    bounded number of guesses is what makes a ten-digit PIN worth anything.
    """
    from . import config

    return config.LINK_LOCKOUT_ATTEMPTS


_PREFIX = "pbkdf2_sha256"


def _iterations() -> int:
    from . import config

    return config.PBKDF2_ITERATIONS


def hash_secret(secret: str) -> str:
    """Hash a password or PIN into a `pbkdf2_sha256$iterations$salt$hash` string.

    The salt is generated per secret and stored beside the hash - a fixed salt
    would mean identical passwords produce identical stored hashes, which is
    exactly what a leaked database must not reveal.
    """
    if secret is None:
        raise errors.ApiError(errors.INVALID_CREDENTIAL, "no secret supplied")
    salt = secrets.token_bytes(SALT_BYTES)
    iterations = _iterations()
    digest = hashlib.pbkdf2_hmac(
        "sha256", secret.encode("utf-8"), salt, iterations, dklen=KEY_BYTES
    )
    return "%s$%d$%s$%s" % (
        _PREFIX,
        iterations,
        b64encode(salt).decode("ascii"),
        b64encode(digest).decode("ascii"),
    )


def verify_secret(secret: str, encoded: str) -> bool:
    """Check a secret against a stored hash, in constant time.

    `hmac.compare_digest` rather than `==`: a comparison that returns early
    leaks, one byte at a time, how much of a stored hash an attacker guessed
    right.

    Returns False for ANY malformed stored value rather than raising, so a
    database that somehow holds a corrupt row cannot become a 500.
    """
    if not isinstance(secret, str) or not isinstance(encoded, str):
        return False
    parts = encoded.split("$")
    if len(parts) != 4:
        return False
    prefix, iterations_text, salt_text, digest_text = parts
    if prefix != _PREFIX:
        return False
    try:
        iterations = int(iterations_text)
        salt = _b64decode(salt_text)
        expected = _b64decode(digest_text)
    except (TypeError, ValueError):
        return False
    if iterations <= 0 or not salt or not expected:
        return False
    actual = hashlib.pbkdf2_hmac(
        "sha256", secret.encode("utf-8"), salt, iterations, dklen=len(expected)
    )
    return hmac.compare_digest(actual, expected)


def _b64decode(text: str) -> bytes:
    from base64 import b64decode

    return b64decode(text.encode("ascii"), validate=True)


# ---------------------------------------------------------------- tokens

def new_credential() -> str:
    """An opaque, unguessable bearer token.

    32 bytes from `secrets` is 256 bits of cryptographically strong randomness.
    An ID that was less than this would let a caller enumerate other callers'
    sessions, which is the whole reason this is not a number.
    """
    return secrets.token_urlsafe(32)


def hash_credential(token: str) -> str:
    """The value actually stored for a token.

    Only the SHA-256 digest is persisted. A database leak therefore does not
    yield usable sessions - an attacker still cannot reconstruct the token - and
    the token itself is never written to a log, because nothing needs it.
    """
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


# ---------------------------------------------------------------- codes

# Letters and digits that do not confuse a human reading a code off a board:
# no O/0, no I/1, no S/5.
_CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


def _random_code(prefix: str, length: int) -> str:
    return prefix + "".join(
        secrets.choice(_CODE_ALPHABET) for _ in range(length)
    )


def generate_class_code() -> str:
    """A class code: a public identifier, not a secret.

    Guessable by design - a teacher writes it on the board. Enrolling into a
    class therefore requires the roster reference and the PIN as well, which are
    not public, and link attempts are rate-limited per roster entry.
    """
    return _random_code("CLS-", 6)


def generate_roster_ref() -> str:
    """A roster reference: short, unique within its class, read aloud."""
    return "R-" + "".join(secrets.choice("0123456789") for _ in range(4))


def generate_student_uid() -> str:
    """The server's own pseudonymous handle for a student.

    ## WHY THIS EXISTS

    A handle used to be accepted from the client, in a request header, and
    stored on the official attempt. That made it attacker-controlled: a device
    holding its own valid credential could name any student, and the row ended
    up carrying the header's value in one column and the credential's student in
    another. The client still sends its own handle, and it is still honoured for
    request correlation - but the value that is PERSISTED is this one, minted
    here, so it cannot be chosen by whoever is making the request.

    ## SHAPE

    32 hex characters from `secrets`, not a counter and not a hash of anything
    guessable. A short or sequential id would let one caller enumerate another's
    attempts, which is the same enumeration problem `generate_token` avoids.

    Prefixed `s-` so a stored handle is never mistaken for a device uid or a
    credential in a log or a support ticket.
    """
    return "s-" + secrets.token_hex(16)


def generate_pin() -> str:
    """A student PIN: the enrollment secret, transcribable in a classroom.

    Ten digits from a ten-sided alphabet. Its entropy is what the rate limit and
    the one-active-device rule are protecting: the PIN is the only thing that
    binds an installation to a roster record, so it must be treated as the
    secret it is and never stored or logged.
    """
    return "".join(secrets.choice("0123456789") for _ in range(10))


def generate_classroom_pin() -> str:
    """A classroom assessment PIN: one the whole class types on a shared board.

    Six digits, not the ten an enrollment PIN uses, and deliberately so. An
    enrollment PIN is typed once by one learner, so its cost is invisible and
    its entropy buys real protection. A classroom PIN is typed by every learner
    in the room, and a mistyped digit strands the lesson rather than the student
    - so the right trade is fewer digits and a rate limit scoped to one device,
    rather than a long secret that is mistyped more often than it is guessed.

    Twenty bits of entropy is the weakest secret this system stores. It is
    adequate only because the window it opens is short, the window is
    revocable, a grant is single-use, and the failed-attempt counter is per
    device. None of those four is optional, and the weakness is documented in
    docs/security-limitations.md rather than left implied by the digit count.
    """
    return "".join(secrets.choice("0123456789") for _ in range(6))

