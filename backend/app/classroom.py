"""Teacher-managed classroom assessment windows, and the grants they authorize.

## WHAT A CLASSROOM SESSION IS

A teacher-managed WINDOW: "Period 3, Tuesday, Newton's First Law Session 1",
open from 09:00 to 10:00, revocable at any moment, with a PIN on the board that
every enrolled learner in that class types to unlock the Progress Check.

It is NOT a content session. A content session is a fixed unit of Newton's Laws
content, numbered 1-8, of which 5 and 8 are empty placeholders that can never be
assessed. A classroom session REFERENCES exactly one of those and never becomes
one. The distinction is load-bearing throughout this module: every place the two
could be confused names them differently (`content_session_no` versus
`classroom_session_id`), and `docs/classroom-sessions.md` states the rule.

## THE PIN, AND WHAT IT IS NOT WORTH

The PIN is shared by an entire class, which means possession of it proves
nothing whatsoever about who is holding the phone. It is a shared convenience
secret, not an identity, and it is not treated as one:

- it is never stored in plaintext, only as a PBKDF2 verifier with a per-window
  salt;
- it is never returned by any status read, so a leaked dashboard is not a leaked
  PIN;
- it is never logged, and the logger's allow-list would drop it anyway;
- holding it does not authorize an attempt directly. It authorizes at most one
  short-lived, single-use grant, bound to an already-authenticated device.

**A shared PIN is not proof of attendance.** A learner who is not in the room
but who was told the PIN can submit an attempt, and no part of this design
pretends otherwise. Proving attendance needs a different mechanism entirely
(proctoring, or per-learner codes verified in person); see
docs/security-limitations.md.

## WHY FAILED PIN ATTEMPTS ARE COUNTED PER DEVICE, NOT PER CLASS

The obvious place to count a wrong PIN is on the window. That would be a
disaster in a classroom: one mis-typed PIN would lock out all thirty learners at
the board at once, which turns the rate limiter into a weapon aimed at the
teacher's own lesson.

So the counter is scoped to the PAIR (student, classroom session), derived from
the device credential rather than from anything the client sent. One confused
tablet is slowed down and then waits; thirty learners each mistyping once are
never affected. The threshold and the block are in config, and a successful
authorization or a PIN rotation clears both.

## WHY A GRANT IS ISSUED INSTEAD OF LETTING THE PIN BE THE CREDENTIAL

Because the PIN is replayable. Whoever holds it could otherwise write unlimited
official attempts, from any device, for any student, for as long as the window
lasted. The grant converts a shared secret into a scoped capability:

  bound to the student        resolved server-side from the device credential
  bound to the device         so a released device cannot spend it
  bound to the window         so a different window cannot use it
  short-lived                 never outlives the window's own close time
  single-use                  consumed atomically with the attempt it permits
  generation-stamped          rotating the PIN invalidates it immediately

Rotation is why `pin_generation` exists rather than simply overwriting
`pin_hash`. A grant records the generation it was minted under, so a rotation
invalidates every outstanding grant without deleting the row - the record of who
authorized what, and when, is evidence and has to survive.
"""

from __future__ import annotations

import sqlite3

from . import errors, identity
from .db import transaction as db_transaction
from .directory import now as _now_iso

# Authorization failures are uniform. The caller learns that authorization was
# refused and nothing else - not which windows exist, not whether a PIN was
# close, not whether the class is holding a test at all.
_REFUSED = (errors.AUTHORIZATION_REFUSED, "that assessment was not authorized")

# The effective statuses a window can be in. `status` in the table is the
# teacher's intent; these add what the server clock says about it.
ACTIVE = "active"
CLOSED = "closed"
REVOKED = "revoked"
EXPIRED = "expired"
NOT_YET_OPEN = "not_yet_open"


class ClassroomSessions:
    """Teacher window management and student authorization, on one connection."""

    def __init__(self, conn: sqlite3.Connection) -> None:
        self._conn = conn

    # ------------------------------------------------- teacher: management

    def create(self, teacher_id: int, class_id: int, *, label: str,
               content_session_no: int, opens_at: str, closes_at: str,
               assessment_version: str, now_iso: str | None = None) -> dict:
        """Open a window and mint its PIN. The PIN is returned exactly once.

        Ownership is checked before anything is written, and the content session
        is checked against the BANK rather than against a request - so a window
        for a session that holds no questions is refused here, structurally,
        instead of failing later at the point a learner tries to use it.
        """
        from .directory import Directory

        Directory(self._conn).owned_class(teacher_id, class_id)
        label = _required(label, "label", 120)
        opens_at = _required(opens_at, "opens_at", 40)
        closes_at = _required(closes_at, "closes_at", 40)
        if not opens_at < closes_at:
            raise errors.ApiError(errors.MISSING_FIELD,
                                  "closes_at must be after opens_at")

        session_no = _as_int(content_session_no)
        bank = self._conn.execute(
            "SELECT question_count FROM assessment_sessions"
            " WHERE version = ? AND session_no = ?",
            (assessment_version, session_no),
        ).fetchone()
        if bank is None:
            # Either the session number is out of range, or this bank revision
            # does not define it. One answer for both: the caller learns that
            # this window cannot be opened, and nothing about the bank's shape.
            raise errors.ApiError(errors.SESSION_NOT_ASSESSABLE,
                                  "that content session is not assessable")
        question_count = int(bank["question_count"])
        if question_count <= 0:
            # Sessions 5 and 8 land here. This is the check the schema's
            # `question_count > 0` constraint would enforce anyway; stating it
            # here is what lets the caller be told WHY rather than getting a
            # constraint name.
            raise errors.ApiError(errors.SESSION_NOT_ASSESSABLE,
                                  "that content session holds no questions")

        pin = identity.generate_classroom_pin()
        stamp = now_iso or _now_iso()
        with self._tx():
            cursor = self._conn.execute(
                "INSERT INTO classroom_sessions ("
                "  class_id, label, assessment_version, content_session_no,"
                "  question_count, opens_at, closes_at, status, pin_hash,"
                "  pin_generation, created_at, updated_at"
                ") VALUES (?,?,?,?,?,?,?,'active',?,1,?,?)",
                (class_id, label, assessment_version, session_no,
                 question_count, opens_at, closes_at,
                 identity.hash_secret(pin), stamp, stamp),
            )
            session_pk = int(cursor.lastrowid)
        # One-time only. Nothing anywhere re-reads the PIN: it exists in this
        # return value and in the teacher's handwriting, and nowhere else.
        return self.public(class_id, session_pk) | {"pin": pin}

    def public(self, class_id: int, session_id: int) -> dict:
        """A window's status, with no secret in it.

        Deliberately an explicit column list. `SELECT *` would have to be
        filtered afterwards, and the day someone adds a column, a filtered
        `SELECT *` starts leaking it.
        """
        row = self._conn.execute(
            "SELECT id, class_id, label, assessment_version, content_session_no,"
            " question_count, opens_at, closes_at, status, pin_generation,"
            " created_at, updated_at"
            " FROM classroom_sessions WHERE id = ? AND class_id = ?",
            (session_id, class_id),
        ).fetchone()
        if row is None:
            raise errors.ApiError(errors.NOT_FOUND, "no such classroom session")
        record = dict(row)
        record["effective_status"] = _effective(
            record["status"], record["opens_at"], record["closes_at"],
            _now_iso(),
        )
        # How many of this class's devices are currently throttled. Useful to a
        # teacher diagnosing "why can't Ana get in?", and it identifies no
        # student - there is no name, no roster reference, no student id.
        record["throttled_students"] = int(self._conn.execute(
            "SELECT COUNT(*) AS n FROM classroom_pin_attempts"
            " WHERE classroom_session_id = ? AND blocked_until IS NOT NULL"
            " AND blocked_until > ?",
            (session_id, _now_iso()),
        ).fetchone()["n"])
        return record

    def list_for_class(self, teacher_id: int, class_id: int) -> list[dict]:
        from .directory import Directory

        Directory(self._conn).owned_class(teacher_id, class_id)
        rows = self._conn.execute(
            "SELECT id FROM classroom_sessions WHERE class_id = ?"
            " ORDER BY created_at DESC, id DESC", (class_id,),
        ).fetchall()
        return [self.public(class_id, int(row["id"])) for row in rows]

    def owned(self, teacher_id: int, class_id: int,
              session_id: int) -> dict:
        """A window the caller must own, or a refusal.

        Ownership is reached through the class, exactly like every other
        directory query. NOT_FOUND rather than FORBIDDEN for the same reason
        `owned_class` does it: "that exists but is not yours" is an answer about
        another teacher's schedule.
        """
        from .directory import Directory

        Directory(self._conn).owned_class(teacher_id, class_id)
        row = self._conn.execute(
            "SELECT id, status, pin_generation, content_session_no,"
            " assessment_version, opens_at, closes_at"
            " FROM classroom_sessions WHERE id = ? AND class_id = ?",
            (session_id, class_id),
        ).fetchone()
        if row is None:
            raise errors.ApiError(errors.NOT_FOUND,
                                  "no such classroom session")
        return dict(row)

    def update(self, teacher_id: int, class_id: int, session_id: int, *,
               label: str | None = None,
               status: str | None = None) -> dict:
        """Open, close or revoke a window. Revocation is terminal.

        A revoked window cannot be reopened. That is deliberate: revocation is
        the response to "this PIN is on a public channel", and a status that
        could be un-set makes that response undoable by anyone who finds it.
        Reopening is a new window with a new PIN.
        """
        existing = self.owned(teacher_id, class_id, session_id)
        if status is not None:
            if status not in (ACTIVE, CLOSED, REVOKED):
                raise errors.ApiError(errors.INVALID_STATUS,
                                      "status must be active, closed or revoked")
            if existing["status"] == REVOKED and status != REVOKED:
                raise errors.ApiError(errors.INVALID_STATUS,
                                      "a revoked session cannot be reopened")
            # Closing or revoking also lifts any throttling: the condition that
            # produced it is gone, and a block that outlived its cause would be
            # an outage of the teacher's own making.
            clear_block = status in (CLOSED, REVOKED)
        else:
            clear_block = False
        name = _required(label, "label", 120) if label is not None \
            else self.public(class_id, session_id)["label"]
        with self._tx():
            self._conn.execute(
                "UPDATE classroom_sessions SET status = COALESCE(?, status),"
                " label = ?, updated_at = ? WHERE id = ? AND class_id = ?",
                (status, name, _now_iso(), session_id, class_id),
            )
            if clear_block:
                self._clear_throttle(session_id)
        return self.public(class_id, session_id)

    def rotate_pin(self, teacher_id: int, class_id: int,
                   session_id: int) -> dict:
        """Replace the PIN, and with it every outstanding grant.

        Two effects in one transaction, because one without the other is a bug:
        the new PIN replaces the old verifier (so the old PIN stops verifying),
        and `pin_generation` increments (so grants minted under the old PIN
        stop being spendable). Doing only the first would leave a grant, already
        in a student's pocket, that could still write an attempt afterwards.

        Throttling is cleared too: the teacher rotating the PIN is an
        intervention, and the student who was locked out by a mistyped one is
        exactly who they are intervening for.
        """
        existing = self.owned(teacher_id, class_id, session_id)
        pin = identity.generate_classroom_pin()
        generation = int(existing["pin_generation"]) + 1
        with self._tx():
            self._conn.execute(
                "UPDATE classroom_sessions SET pin_hash = ?,"
                " pin_generation = ?, updated_at = ?"
                " WHERE id = ? AND class_id = ?",
                (identity.hash_secret(pin), generation, _now_iso(),
                 session_id, class_id),
            )
            self._clear_throttle(session_id)
        # Grants are NOT deleted. They are evidence of what was authorized, and
        # they are already unspendable: `usable_grant` compares the generation.
        # Deleting them would hide a window's real history.
        return {
            "classroom_session": self.public(class_id, session_id),
            "pin": pin,
            "pin_generation": generation,
        }

    # ------------------------------------------------- student: authorization

    def authorize(self, *, bound: dict, classroom_session_id: int, pin: str,
                  assessment_version: str, now_iso: str) -> dict:
        """Exchange a live device credential plus a classroom PIN for a grant.

        `bound` is the installation resolved from the device credential - it
        carries the student's id, the device id, and the class they are enrolled
        in. Nothing about the caller is taken from the request.

        Every refusal below is the same refusal. A caller must not be able to
        learn whether a window exists, whether it is open, or whether the PIN was
        one digit away.
        """
        try:
            session_id = _as_int(classroom_session_id)
            pin = _required(pin, "pin", 32)
        except errors.ApiError:
            raise _refusal()

        window = self._conn.execute(
            "SELECT cs.id, cs.class_id, cs.status, cs.pin_hash,"
            " cs.pin_generation, cs.assessment_version, cs.content_session_no,"
            " cs.opens_at, cs.closes_at,"
            " c.teacher_id"
            " FROM classroom_sessions cs"
            " JOIN classes c ON c.id = cs.class_id"
            " WHERE cs.id = ?", (session_id,),
        ).fetchone()

        # A window belonging to another class is indistinguishable here from a
        # window that does not exist, which is the point: enrollment decides
        # what a caller can know about.
        if window is None or int(window["class_id"]) != int(bound["class_id"]):
            raise _refusal()

        state = _effective(window["status"], window["opens_at"],
                           window["closes_at"], now_iso)
        if state != ACTIVE:
            # Expired, closed, revoked and not-yet-open all land on one refusal.
            raise _refusal()

        # A window assesses one content session at one bank revision. A client
        # whose configured revision has moved on cannot be served by an old
        # window, because the answers would be scored against a different key.
        if str(window["assessment_version"]) != str(assessment_version):
            raise _refusal()

        # Throttling, scoped to THIS (student, window) pair. Checked AFTER the
        # window is known to exist and to be ours, so the block applies to a
        # device actually guessing at a real PIN and not to an anonymous caller
        # probing for valid enrollments.
        window_id = int(window["id"])
        student_id = int(bound["student_id"])
        blocked_until = self._blocked_until(window_id, student_id)
        if blocked_until and blocked_until > now_iso:
            raise errors.ApiError(errors.PIN_ATTEMPTS_BLOCKED,
                                  "too many attempts, try again shortly")

        if not identity.verify_secret(pin, window["pin_hash"]):
            self._count_failed(student_id, window_id, now_iso)
            # Uniform: a wrong PIN gets the same answer as a window that does
            # not exist.
            raise _refusal()

        return self._issue_grant(bound, window, student_id, window_id, now_iso)

    def _issue_grant(self, bound: dict, window, student_id: int,
                     window_id: int, now_iso: str) -> dict:
        """Mint one single-use grant, and reset THIS device's throttle.

        The expiry is the EARLIER of the grant TTL and the window's own close
        time. A grant that could outlive its window would keep a revoked
        assessment writable after the teacher had ended it, which is precisely
        the revocation that must not be reversible.
        """
        from . import config
        from .directory import _now_plus

        ttl = _now_plus(config.GRANT_TTL_SECONDS, now_iso)
        expires_at = ttl if ttl < str(window["closes_at"]) \
            else str(window["closes_at"])
        token = identity.new_credential()

        with self._tx():
            # The write lock is taken here, so this device's counter reset and
            # the insert cannot interleave with a concurrent failed attempt from
            # this same device.
            self._clear_throttle(window_id, student_id)
            cursor = self._conn.execute(
                "INSERT INTO assessment_grants ("
                "  grant_token_hash, classroom_session_id, student_id, device_id,"
                "  pin_generation, issued_at, expires_at"
                ") VALUES (?,?,?,?,?,?,?)",
                (identity.hash_credential(token), window_id, student_id,
                 int(bound["device_id"]), int(window["pin_generation"]),
                 now_iso, expires_at),
            )
            grant_id = int(cursor.lastrowid)

        return {
            "grant_id": grant_id,
            "grant_token": token,
            "expires_at": expires_at,
            "classroom_session_id": window_id,
            # Echoed so a client does not have to remember what it asked for.
            # Both are facts the server already holds, not claims from the body.
            "content_session_no": int(window["content_session_no"]),
            "law_id": _law_of(self._conn, str(window["assessment_version"]),
                              int(window["content_session_no"])),
            "student_id": student_id,
            "single_use": True,
        }

    def _blocked_until(self, window_id: int,
                       student_id: int) -> str | None:
        row = self._conn.execute(
            "SELECT blocked_until FROM classroom_pin_attempts"
            " WHERE classroom_session_id = ? AND student_id = ?",
            (window_id, student_id),
        ).fetchone()
        return row["blocked_until"] if row else None

    def _count_failed(self, student_id: int, window_id: int,
                      now_iso: str) -> None:
        """Count a wrong PIN against this (student, window) pair ONLY.

        One row per pair, which is what makes "Bela is unaffected by Ana" true by
        construction. See the `classroom_pin_attempts` header in migration 006 for
        why the obvious per-window counter is the wrong shape - it turns the rate
        limiter into a way to lock a class out of its own assessment.
        """
        from . import config
        from .directory import _now_plus

        row = self._conn.execute(
            "SELECT failed_attempts FROM classroom_pin_attempts"
            " WHERE classroom_session_id = ? AND student_id = ?",
            (window_id, student_id),
        ).fetchone()
        attempts = (int(row["failed_attempts"]) if row else 0) + 1
        blocked = attempts >= config.PIN_ATTEMPT_THRESHOLD
        until = _now_plus(config.PIN_BLOCK_SECONDS, now_iso) if blocked else None
        with self._tx():
            self._conn.execute(
                "INSERT INTO classroom_pin_attempts (classroom_session_id,"
                " student_id, failed_attempts, blocked_until, updated_at)"
                " VALUES (?,?,?,?,?)"
                " ON CONFLICT (classroom_session_id, student_id) DO UPDATE SET"
                " failed_attempts = excluded.failed_attempts,"
                " blocked_until = excluded.blocked_until,"
                " updated_at = excluded.updated_at",
                (window_id, student_id, attempts, until, now_iso),
            )

    def _clear_throttle(self, window_id: int,
                        student_id: int | None = None) -> None:
        """Reset one student's counter, or every student's for one window.

        The two-argument form is the success path. The one-argument form is the
        teacher's remedy - rotate or close - and must take every student with it,
        or the learners the teacher just rescued stay locked out of a window that
        no longer has anything to guess at.
        """
        if student_id is None:
            self._conn.execute(
                "DELETE FROM classroom_pin_attempts"
                " WHERE classroom_session_id = ?", (window_id,))
        else:
            self._conn.execute(
                "DELETE FROM classroom_pin_attempts"
                " WHERE classroom_session_id = ? AND student_id = ?",
                (window_id, student_id))

    # ------------------------------------------------- grant validation

    def load_grant(self, token: str) -> dict:
        """The grant a token names, joined to everything needed to check it.

        One query rather than three, because a partial check is worse than none:
        every predicate below has to be evaluated together and against the same
        snapshot of the window, or a rotation landing between two reads could
        produce a combination that never existed.
        """
        row = self._conn.execute(
            "SELECT g.id, g.grant_token_hash, g.classroom_session_id,"
            " g.student_id, g.device_id, g.pin_generation, g.issued_at,"
            " g.expires_at, g.consumed_at, g.consumed_attempt_id,"
            " cs.class_id, cs.status AS window_status, cs.opens_at,"
            " cs.closes_at, cs.pin_generation AS window_generation,"
            " cs.assessment_version, cs.content_session_no"
            " FROM assessment_grants g"
            " JOIN classroom_sessions cs ON cs.id = g.classroom_session_id"
            " WHERE g.grant_token_hash = ?",
            (identity.hash_credential(token),),
        ).fetchone()
        return dict(row) if row else {}

    def usable_grant(self, token: str, *, bound: dict,
                     attempt_id: str | None = None,
                     now_iso: str) -> dict:
        """The grant, or a refusal naming why.

        `attempt_id` is supplied on the CONSUMING call so that the
        already-spent-but-for-this-attempt case - the lost-response retry - is
        recognised as usable rather than refused.
        """
        grant = self.load_grant(token)
        if not grant:
            raise errors.ApiError(errors.GRANT_NOT_USABLE,
                                  "that assessment grant is not valid")

        # Already spent. Usable ONLY by the attempt that spent it, so that the
        # retry of a lost response can still reach idempotency resolution. It is
        # never usable by a second, different attempt.
        if grant["consumed_at"] is not None:
            if attempt_id and grant["consumed_attempt_id"] == attempt_id:
                return grant
            raise errors.ApiError(errors.GRANT_NOT_USABLE,
                                  "that assessment grant has already been used")

        if str(grant["expires_at"]) <= now_iso:
            raise errors.ApiError(errors.GRANT_NOT_USABLE,
                                  "that assessment grant has expired")

        # Bound to THIS student and THIS installation, both resolved from the
        # presented device credential. Never from the request body.
        if int(grant["student_id"]) != int(bound["student_id"]) \
                or int(grant["device_id"]) != int(bound["device_id"]):
            raise errors.ApiError(errors.GRANT_NOT_USABLE,
                                  "that assessment grant is not valid for this device")

        # Rotation invalidation. A grant minted under an older PIN generation is
        # dead even if it has not expired and its window is still open.
        if int(grant["pin_generation"]) != int(grant["window_generation"]):
            raise errors.ApiError(errors.GRANT_NOT_USABLE,
                                  "that assessment grant is no longer valid")

        # The window must still be live AT SUBMIT TIME, not only when the grant
        # was issued. A teacher who revokes thirty seconds after a learner
        # authorized must not find the attempt arrive afterwards.
        state = _effective(grant["window_status"], grant["opens_at"],
                           grant["closes_at"], now_iso)
        if state != ACTIVE:
            raise errors.ApiError(errors.GRANT_NOT_USABLE,
                                  "that assessment window is not open")
        return grant

    def require_scope(self, grant: dict, law_id: str, session_no: int) -> None:
        """The attempt must be the window's content session, and no other."""
        if int(session_no) != int(grant["content_session_no"]):
            raise errors.ApiError(errors.GRANT_SCOPE_MISMATCH,
                                  "that grant is not for this content session")
        expected = _law_of(self._conn, str(grant["assessment_version"]),
                           int(grant["content_session_no"]))
        if expected is not None and str(law_id) != expected:
            raise errors.ApiError(errors.GRANT_SCOPE_MISMATCH,
                                  "that grant is not for this law")

    def consume(self, grant_id: int, attempt_id: str, now_iso: str,
                conn: sqlite3.Connection | None = None) -> None:
        """Spend the grant. MUST run inside the attempt's transaction.

        The conditional UPDATE is the whole concurrency argument: it only
        matches a row whose `consumed_at IS NULL`, so two submissions racing on
        one grant produce exactly one match. The loser gets `rowcount == 0`,
        raises, and its attempt insert is rolled back with it - which is why this
        is called from inside `Register.register`'s transaction and not after it.
        """
        target = conn if conn is not None else self._conn
        cursor = target.execute(
            "UPDATE assessment_grants SET consumed_at = ?, consumed_attempt_id = ?"
            " WHERE id = ? AND consumed_at IS NULL",
            (now_iso, attempt_id, grant_id),
        )
        if int(cursor.rowcount or 0) != 1:
            raise errors.ApiError(errors.GRANT_NOT_USABLE,
                                  "that assessment grant has already been used")

    # ---------------------------------------------------------------- utils

    def _tx(self):
        return db_transaction(self._conn)

    def bound_device(self, credential: str) -> dict:
        """Resolve a live device credential to everything authorization needs.

        Student id, DEVICE id (not just the installation's uid - the grant binds
        the row, so releasing one installation kills its grants), and the class
        the student is enrolled in. The class is the reason possession of a
        classroom PIN is not enough: the PIN is only ever compared against a
        window belonging to the class this device is actually enrolled in.
        """
        row = self._conn.execute(
            "SELECT d.id AS device_id, d.student_id, d.device_uid,"
            " s.roster_id, s.profile_id, s.registration_source, r.class_id"
            " FROM devices d"
            " JOIN students s ON s.id = d.student_id"
            " LEFT JOIN roster_entries r ON r.id = s.roster_id"
            " WHERE d.credential_hash = ? AND d.is_active = 1",
            (identity.hash_credential(credential),),
        ).fetchone()
        if row is None:
            raise errors.ApiError(
                errors.ENROLLMENT_REQUIRED,
                "an enrolled device credential is required")
        record = dict(row)
        is_open = record.get("registration_source") == "open" \
            or bool(record.get("profile_id"))
        if (record["roster_id"] is None or record["class_id"] is None) \
                and not is_open:
            # A student detached from their roster entry - removed from the
            # class - holds a credential that can no longer name a class. There
            # is no class to check them against, so there is nothing to authorize.
            raise errors.ApiError(
                errors.ENROLLMENT_REQUIRED,
                "an enrolled device credential is required")
        record["student_uid"] = self._assigned_student_uid(record["student_id"])
        return record

    def _assigned_student_uid(self, student_id: int) -> str | None:
        """The server-assigned handle for a student, or None if they predate it.

        ## WHY THIS IS NOT TAKEN FROM THE REQUEST

        The handle used to arrive in a client header and be written straight onto
        the official attempt. Because the credential already identifies the
        student, that header added nothing but a way to misattribute a record:
        the row ended up with the claimed value in `student_uid` and the real
        one in `student_id`.

        A client may still SEND its own handle - correlation, debugging, a
        teacher matching a paper to a device - and it is still logged. It simply
        no longer decides what is persisted.

        None is returned rather than invented for a student created before
        migration 007, so an unattributed row is visible as such instead of
        being quietly given an identity nobody verified.
        """
        row = self._conn.execute(
            "SELECT student_uid FROM students WHERE id = ?", (student_id,)
        ).fetchone()
        if row is None:
            return None
        return row["student_uid"]


# ---------------------------------------------------------------- helpers

def _refusal() -> errors.ApiError:
    """One refusal for every authorization failure, by construction."""
    return errors.ApiError(*_REFUSED)


def _effective(status: str, opens_at: str, closes_at: str,
               now_iso: str) -> str:
    """What the window's status MEANS right now.

    The stored status is the teacher's intent; the clock is a fact. A window
    that is still marked `active` after its close time is expired, and a window
    marked `active` before its open time has not started - neither is a state
    the teacher set, and conflating them with `active` would authorize an
    assessment outside the period the teacher scheduled.
    """
    if status == REVOKED:
        return REVOKED
    if status == CLOSED:
        return CLOSED
    if now_iso < str(opens_at):
        return NOT_YET_OPEN
    if now_iso >= str(closes_at):
        return EXPIRED
    return ACTIVE


def _law_of(conn: sqlite3.Connection, version: str, session_no: int) -> str | None:
    """The law that owns a content session, read from the bank.

    Never stored on the classroom session - see migration 006's header. This is
    the single authoritative source, and both the grant and the attempt scope
    check read it from here so they cannot disagree.
    """
    row = conn.execute(
        "SELECT law_id FROM assessment_sessions WHERE version = ? AND session_no = ?",
        (version, int(session_no)),
    ).fetchone()
    return str(row["law_id"]) if row else None


def _required(value, field: str, maximum: int) -> str:
    if not isinstance(value, str):
        raise errors.ApiError(errors.MISSING_FIELD, "%s is missing" % field)
    text = value.strip()
    if not text:
        raise errors.ApiError(errors.MISSING_FIELD, "%s is missing" % field)
    return text[:maximum]


def _as_int(value) -> int:
    if isinstance(value, bool):
        return -1
    try:
        return int(value)
    except (TypeError, ValueError):
        return -1


__all__ = ["ClassroomSessions", "ACTIVE", "CLOSED", "REVOKED", "EXPIRED",
           "NOT_YET_OPEN"]
