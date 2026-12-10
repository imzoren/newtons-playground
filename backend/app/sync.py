"""Phase 3C: ingestion of queued official attempts from an enrolled device.

## WHY THIS IS A SEPARATE ROUTE

`/v1/attempts:batch` is Phase 3A's contract and stays exactly as it is: it
accepts an unbound request attributed to whatever `student_uid` the caller
claims, because Phase 3A had no identity to check against and its tests depend on
that behaviour.

This module is the Phase 3C contract, and the difference is the whole point:

    an attempt ingested here MUST arrive with a live device credential.

`ingest` never looks at a `student_uid` to decide who the attempt belongs to. It
resolves `student_id` from the credential, and refuses the request when the
credential is absent, unknown, or belongs to a device the teacher has released.
An unbound attempt is not "accepted with a weaker guarantee" - it is refused,
because a silent fallback would produce exactly the attribution the queue exists
to avoid.

## WHAT MAKES RETRY SAFE

The client cannot know whether its request reached the server. A timeout after
the server committed is indistinguishable, from the client's side, from a timeout
before it did. So retry is the normal case rather than an error path, and it is
safe for one reason: `attempt_id` is the client's stable idempotency key and the
store already resolves it (same payload -> `duplicate`, different payload ->
`409 ATTEMPT_ID_CONFLICT`). A retried attempt therefore converges on exactly one
row, and a retry after a lost response returns the ORIGINAL receipt time rather
than minting a new one - the server's clock stays authoritative.

## ACKNOWLEDGEMENT

A record is acknowledged only when the response says `stored` or `duplicate`,
i.e. when the server has confirmed the row exists. `rejected` is not an
acknowledgement and the client must keep the attempt for a human to look at. The
envelope therefore reports `acknowledged` explicitly rather than letting the
client infer it from a status code.
"""

from __future__ import annotations

import sqlite3

from . import errors, records, semantic
from .db import transaction as db_transaction


class Rejected(Exception):
    """A per-record validation failure, carried out of the request loop.

    Distinct from ApiError, which aborts the WHOLE request. A batch of ten
    attempts where one is bad must store the other nine: losing nine valid
    official records because one was malformed is the exact failure mode this
    phase exists to avoid.
    """


class Ingestor:
    def __init__(self, conn: sqlite3.Connection, version: str) -> None:
        self._conn = conn
        self._version = version

    def ingest(self, *, credential: str | None, raw_body: bytes) -> tuple[int, dict]:
        """Authenticate the caller, then store whatever it sent.

        `raw_body` is read by the caller so the body-size limit is enforced once,
        at the socket, before anything is parsed.

        The stored pseudonym comes from the bound student's server-assigned
        handle, never from a request header. A client may still send its own
        handle for correlation, but it is not what a record is attributed to.
        """
        if not credential:
            # Refused, not downgraded. A queued attempt with no credential has
            # no identity, and an unattributed official record is worse than one
            # that waits in the learner's queue until they enrol.
            raise errors.ApiError(
                errors.ENROLLMENT_REQUIRED,
                "an enrolled device credential is required",
            )
        bound = self._bound_device(credential)
        student_id = int(bound["student_id"])
        # The credential is the only identity source that can be trusted.
        student_uid = bound.get("student_uid")

        from . import payload
        request = payload.parse_body(raw_body)

        results = []
        for entry in request.attempts:
            results.append(self._one(entry, student_uid, bound, student_id))
        return records.batch_envelope(results)

    # ------------------------------------------------------------------ one

    def _one(self, entry, student_uid: str, bound: dict,
             student_id: int) -> dict:
        from . import payload, store, verify

        try:
            parsed = payload.parse_attempt(entry)
        except errors.ApiError as exc:
            return records.record_rejected(
                str(_attempt_id_of(entry) or ""), exc.code, exc.detail)

        # The conflict check runs BEFORE validation, exactly as in Phase 3A, so a
        # retry of something already stored is recognised as such even if the
        # rest of the payload would not have passed. "You are writing an official
        # record again" is the more important thing to say.
        semantic_hash = semantic.hash_payload(semantic.canonical_payload(
            session=_as_int(parsed["session"]),
            law_id=str(parsed["law_id"] or ""),
            assessment_version=self._version,
            answers=_raw_answers(parsed),
            claims=parsed["claims"],
        ))

        from .store import Register
        register = Register(self._conn)
        already = register.resolve_existing(parsed["attempt_id"], semantic_hash)
        if already is not None:
            return already

        # A bound installation reports only its OWN identifiers. It does not get
        # to name the student: `student_id` came from the credential above and is
        # never read from the request.
        try:
            self._check_install_identity(parsed, bound)
        except Rejected as exc:
            return records.record_rejected(
                parsed["attempt_id"], errors.IDENTITY_MISMATCH, str(exc))

        try:
            verified = verify.verify_attempt(self._conn, parsed, self._version)
        except errors.ApiError as exc:
            return records.record_rejected(
                parsed["attempt_id"], exc.code, exc.detail)

        return register.register(
            verified,
            student_uid=student_uid,
            device_uid=parsed["device_uid"],
            app_version=parsed["app_version"],
            client_taken_at_ms=parsed["client_taken_at_ms"],
            assessment_version=self._version,
            payload_hash=semantic_hash,
            claims=parsed["claims"],
            student_id=student_id,
        )

    # -------------------------------------------------------------- identity

    def _bound_device(self, credential: str) -> dict:
        """The live device a credential belongs to, or a refusal.

        `is_active = 1` is the filter that matters. A teacher who releases a
        device keeps the student's history but revokes its authority to write
        new official attempts, and a queue that had already been populated must
        not be able to spend that revoked credential afterwards.
        """
        from .identity import hash_credential

        row = self._conn.execute(
            "SELECT d.student_id, d.device_uid, s.student_uid"
            " FROM devices d JOIN students s ON s.id = d.student_id"
            " WHERE d.credential_hash = ? AND d.is_active = 1",
            (hash_credential(credential),),
        ).fetchone()
        if row is None:
            raise errors.ApiError(
                errors.ENROLLMENT_REQUIRED,
                "that device credential is not a live enrollment",
            )
        return dict(row)

    def _check_install_identity(self, parsed: dict, bound: dict) -> None:
        """Refuse an attempt whose reported installation is not this one's.

        Only `device_uid` is checked now.

        It used to also check that a per-record `student_uid` agreed with the
        `X-Dev-Student-UID` header - agreement between two values the CLIENT
        supplied, which proves nothing about identity. The stored pseudonym is
        now the server-assigned handle carried on `bound`, so a body may carry
        whatever the client calls itself and it changes nothing that is kept.

        `device_uid` is different in kind: it is what the credential's row is
        compared against, so a disagreement means this device is describing
        itself as a different installation, which would corrupt the attribution
        a teacher reads.

        Reported PER RECORD rather than raised, so one bad record cannot discard
        the rest of the batch. Nothing is written either way.
        """
        device_uid = parsed.get("device_uid")
        if device_uid and device_uid != bound["device_uid"]:
            raise Rejected(
              "the installation's device does not match its enrollment")


def _as_int(value) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return -1


def _attempt_id_of(entry) -> str | None:
    if isinstance(entry, dict):
        value = entry.get("attempt_id")
        if isinstance(value, str):
            return value.strip() or None
    return None


def _raw_answers(parsed: dict) -> list[tuple[str, int]]:
    """Submitted answers as (qid, choice) pairs, skipping unusable entries.

    A malformed entry cannot contribute to the hash, so it cannot make a
    conflict look like a duplicate. `verify_attempt` then rejects it properly.
    """
    out: list[tuple[str, int]] = []
    for answer in parsed.get("answers") or []:
        if not isinstance(answer, dict):
            continue
        qid = answer.get("qid")
        choice = answer.get("choice")
        if isinstance(qid, str) and isinstance(choice, int) \
                and not isinstance(choice, bool):
            out.append((qid.strip(), choice))
    return out


__all__ = ["Ingestor", "Rejected"]
