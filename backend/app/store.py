"""The durable sink.

One method does the serious work: `register`. It is the only path by which an
attempt can become official, and it is written so that the three impossible-to-
let-happen cases are impossible:

  - two records for one attempt_id   -> UNIQUE constraint + BEGIN IMMEDIATE
  - a score without its answers      -> both in one transaction
  - a half-written attempt           -> rollback on any exception

The conflict rule is enforced here and only here, so a future caller cannot
bypass it: same attempt_id, different semantic hash is a 409, and the stored row
is read but never written.
"""

from __future__ import annotations

import sqlite3

from . import errors
from .records import record_duplicate, record_rejected, record_stored


def _stamp() -> str:
    """A server timestamp in the same format every other one uses.

    Read from `directory.now` rather than from the database default, because the
    window's `closes_at` and the grant's `expires_at` are compared against it as
    strings and the database's `strftime` emits a six-digit fraction where
    `directory.now` emits three. Mixing the two in a comparison would order
    sub-millisecond timestamps inconsistently.
    """
    from .directory import now

    return now()


class Register:
    def __init__(self, conn: sqlite3.Connection) -> None:
        self._conn = conn

    def _existing(self, attempt_id: str) -> dict | None:
        row = self._conn.execute(
            "SELECT id, payload_hash, server_received_at, student_uid, student_id "
            "FROM official_attempts WHERE attempt_id = ?",
            (attempt_id,),
        ).fetchone()
        return dict(row) if row else None

    def resolve_existing(self, attempt_id: str, payload_hash: str,
                         student_id: int | None = None,
                         grantless: bool = False) -> dict | None:
        """Report an already-stored attempt BEFORE the new payload is validated.

        Deliberately the first thing a submission meets. An attempt id that is
        already in the store means someone is trying to write an official record
        again, and that is worth saying whether or not the new payload is
        otherwise valid. Checking the conflict only after validation would let a
        malformed retry masquerade as an ordinary rejection instead of a
        conflict - which is the distinction the idempotency key exists to make.

        Returns a duplicate result, or raises ATTEMPT_ID_CONFLICT. Returns None
        when the attempt id has not been stored yet.

        `student_id` is the student the caller's CREDENTIAL is bound to, resolved
        before this is reached. When given, the stored attempt is only reported as
        a duplicate to the student whose grant actually paid for it.

        Why the grant row and not the attempt's own `student_uid`: that column
        holds the identifier the CLIENT declared, and on this route two different
        students legitimately send the same one, so comparing it proves nothing.
        `assessment_grants.student_id` is server-side and comes from the
        credential, which is the identity that actually matters here.

        The grant is deliberately still not checked for VALIDITY on this path.
        That is what lets a learner who never saw the response get their original
        receipt back after the grant has been spent or expired. Being able to
        re-read your own receipt is the feature; being able to read someone
        else's is the bug, and only the second one is guarded.
        """
        existing = self._existing(attempt_id)
        if existing is None:
            return None
        if existing["payload_hash"] != payload_hash:
            # A different payload wearing the same id is a conflict. The stored
            # row is left exactly as it is - an official assessment record is
            # never rewritten by a later submission.
            raise errors.ApiError(
                errors.ATTEMPT_ID_CONFLICT,
                "attempt_id already recorded with a different payload",
            )
        if student_id is not None:
            owner = self._conn.execute(
                "SELECT student_id FROM assessment_grants "
                "WHERE consumed_attempt_id = ?",
                (attempt_id,),
            ).fetchone()
            if owner is None and grantless:
                # A PIN-free (attempts:record) attempt has no grant to name its
                # owner, so ownership comes from the stored attempt's own
                # server-resolved student_id. Only the record route asks for
                # this; the protected route keeps its grant-based answer.
                owner_id = existing.get("student_id")
                if owner_id is None or int(owner_id) != int(student_id):
                    raise errors.ApiError(
                        errors.GRANT_NOT_USABLE,
                        "that assessment grant is not valid")
                return record_duplicate(attempt_id, existing["server_received_at"])
            if owner is None or int(owner["student_id"]) != int(student_id):
                # Refused in the same words as any other unusable grant, so this
                # cannot be used to probe which attempt ids exist.
                raise errors.ApiError(
                    errors.GRANT_NOT_USABLE, "that assessment grant is not valid")
        return record_duplicate(attempt_id, existing["server_received_at"])

    def register(
        self,
        verified: dict,
        *,
        student_uid: str,
        device_uid: str | None,
        app_version: str | None,
        client_taken_at_ms: int | None,
        assessment_version: str,
        payload_hash: str,
        claims: dict | None,
        student_id: int | None = None,
        grant: dict | None = None,
        now_iso: str | None = None,
    ) -> dict:
        """Store one verified attempt, or report duplicate/conflict.

        Raises ApiError only for a conflict: everything else is reported in the
        returned per-record result, because a batch must be allowed to succeed
        partially.

        `student_id` is the roster-linked student resolved server-side from the
        device credential. It is NEVER read from the request: a client cannot
        choose who an attempt is attributed to. It defaults to None, which is
        exactly the Phase 3A behaviour - an attempt written without a bound
        device has no roster link, and stays that way forever.

        `grant` is the Phase 1 assessment grant, when the attempt came through a
        protected route. When present it is SPENT HERE, inside this very
        transaction and immediately before the insert, which is the only place
        that makes "single use" true:

        - spend and insert are one atomic unit, so a grant can never be burned
          by a submission that then fails to store;
        - a stored attempt can never exist whose grant was left unspent;
        - the conditional UPDATE inside `ClassroomSessions.consume` only matches
          an unspent row, so two submissions racing on one grant produce one
          match and one rejection, and the loser's attempt insert is rolled back
          with the whole transaction.

        A grant is therefore spent at most once, by at most one attempt, and
        never by an attempt that was not stored.
        """
        attempt_id = verified["attempt_id"]
        existing = self._existing(attempt_id)
        if existing is not None:
            if existing["payload_hash"] != payload_hash:
                # A different payload wearing the same id is a conflict. The
                # stored row is left exactly as it is - an official assessment
                # record is never rewritten by a later submission.
                raise errors.ApiError(
                    errors.ATTEMPT_ID_CONFLICT,
                    "attempt_id already recorded with a different payload",
                )
            return record_duplicate(attempt_id, existing["server_received_at"])

        try:
            with self._transaction() as conn:
                if grant is not None:
                    # BEFORE the insert, and inside the same transaction. See the
                    # docstring for why the order and the placement are both
                    # load-bearing.
                    from .classroom import ClassroomSessions

                    ClassroomSessions(conn).consume(
                        int(grant["id"]), attempt_id, now_iso or _stamp(), conn)
                cursor = conn.execute(
                    "INSERT INTO official_attempts ("
                    "  attempt_id, student_uid, device_uid, law_id, session_no,"
                    "  correct_count, total_count, pct, perfect,"
                    "  assessment_version, client_taken_at_ms, app_version,"
                    "  payload_hash, claim_correct, claim_total, claim_pct,"
                    "  claim_perfect, student_id"
                    ") VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        attempt_id,
                        student_uid,
                        device_uid,
                        verified["law_id"],
                        verified["session_no"],
                        verified["correct_count"],
                        verified["total_count"],
                        verified["pct"],
                        verified["perfect"],
                        assessment_version,
                        client_taken_at_ms,
                        app_version,
                        payload_hash,
                        None if claims is None else claims["correct"],
                        None if claims is None else claims["total"],
                        None if claims is None else claims["pct"],
                        None if claims is None else claims["perfect"],
                        student_id,
                    ),
                )
                attempt_pk = int(cursor.lastrowid)
                # The answers are written in the SAME transaction as the score,
                # so a score can never outlive its evidence.
                conn.executemany(
                    "INSERT INTO official_attempt_answers ("
                    "  attempt_pk, qid, q_index, selected_idx, is_correct"
                    ") VALUES (?,?,?,?,?)",
                    [
                        (
                            attempt_pk,
                            answer["qid"],
                            answer["q_index"],
                            answer["selected_idx"],
                            answer["is_correct"],
                        )
                        for answer in verified["answers"]
                    ],
                )
        except sqlite3.IntegrityError:
            # Either a concurrent writer stored this attempt first, or a
            # constraint rejected ours. Re-read: if it is there now, the
            # concurrent case applies and the hash decides duplicate vs
            # conflict; otherwise our row was the invalid one and is reported as
            # a rejection rather than crashing the batch.
            existing = self._existing(attempt_id)
            if existing is not None:
                if existing["payload_hash"] != payload_hash:
                    raise errors.ApiError(
                        errors.ATTEMPT_ID_CONFLICT,
                        "attempt_id already recorded with a different payload",
                    )
                return record_duplicate(attempt_id, existing["server_received_at"])
            return record_rejected(
                attempt_id, errors.INTERNAL, "the attempt could not be recorded"
            )

        row = self._conn.execute(
            "SELECT server_received_at FROM official_attempts WHERE attempt_id = ?",
            (attempt_id,),
        ).fetchone()
        return record_stored(attempt_id, row["server_received_at"])

    def _transaction(self):
        from contextlib import contextmanager

        conn = self._conn

        @contextmanager
        def _cm():
            conn.execute("BEGIN IMMEDIATE")
            try:
                yield conn
            except BaseException:
                conn.execute("ROLLBACK")
                raise
            conn.execute("COMMIT")

        return _cm()
