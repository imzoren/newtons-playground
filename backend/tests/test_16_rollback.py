"""Acceptance test 16: a failed request or transaction cannot leave a partial
official attempt.

Two different failures, both proven rather than reasoned about:
  - an exception raised mid-transaction, so the attempt INSERT has already run
  - a request that fails validation partway through a batch, after an earlier
    attempt in the same batch has already been accepted

In both cases an outside observer must see either everything or nothing from the
failed operation.
"""

from __future__ import annotations

import sqlite3
import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit
from app import payload, semantic, store, verify

V = "tst-rollback"


class _Sabotage:
    """Wraps a connection and fails a chosen statement once.

    The real failure mode this models: a database that accepts the attempt row
    and then dies before the answers row. Nothing about "a well-behaved
    transaction" is being tested - only what happens when it behaves badly.
    """

    def __init__(self, inner: sqlite3.Connection, needle: str) -> None:
        self._inner = inner
        self._needle = needle
        self.fired = False

    def execute(self, sql, params=()):
        if not self.fired and self._needle in sql.upper():
            self.fired = True
            raise sqlite3.OperationalError("database went away mid-transaction")
        return self._inner.execute(sql, params)

    def executemany(self, sql, seq):
        if not self.fired and self._needle in sql.upper():
            self.fired = True
            raise sqlite3.OperationalError("database went away mid-transaction")
        return self._inner.executemany(sql, seq)

    def __getattr__(self, name):
        return getattr(self._inner, name)


class TestRollback(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def _verified(self, attempt_id: str):
        parsed = payload.parse_attempt(
            entry(attempt_id=attempt_id, answers=self.correct))
        verified = verify.verify_attempt(self.conn, parsed, V)
        canonical = semantic.canonical_payload(
            session=verified["session_no"], law_id=verified["law_id"],
            assessment_version=V,
            answers=[(a["qid"], a["selected_idx"])
                     for a in verified["answers"]],
            claims=None,
        )
        return verified, semantic.hash_payload(canonical)

    def _register(self, conn, verified, digest) -> dict:
        return store.Register(conn).register(
            verified,
            student_uid="tst-dev-uid",
            device_uid=None,
            app_version="1.1",
            client_taken_at_ms=1,
            assessment_version=V,
            payload_hash=digest,
            claims=None,
        )

    def test_a_failed_answers_insert_leaves_no_attempt_row(self) -> None:
        verified, digest = self._verified("tst-r-001")
        sabotage = _Sabotage(self.conn, "INSERT INTO OFFICIAL_ATTEMPT_ANSWERS")
        with self.assertRaises(sqlite3.OperationalError):
            self._register(sabotage, verified, digest)
        self.assertEqual(self.count_rows("official_attempts"), 0)
        self.assertEqual(self.count_rows("official_attempt_answers"), 0)

    def test_a_failed_attempt_insert_leaves_nothing_at_all(self) -> None:
        verified, digest = self._verified("tst-r-002")
        sabotage = _Sabotage(self.conn, "INSERT INTO OFFICIAL_ATTEMPTS")
        with self.assertRaises(sqlite3.OperationalError):
            self._register(sabotage, verified, digest)
        self.assertEqual(self.count_rows("official_attempts"), 0)

    def test_the_failure_does_not_consume_the_attempt_id(self) -> None:
        # After a failed write, a retry with the same attempt id must still be
        # able to store it - the id was not burned by the failed transaction.
        verified, digest = self._verified("tst-r-003")
        with self.assertRaises(sqlite3.OperationalError):
            self._register(_Sabotage(self.conn,
                                     "INSERT INTO OFFICIAL_ATTEMPT_ANSWERS"),
                           verified, digest)
        result = self._register(self.conn, verified, digest)
        self.assertEqual(result["status"], "stored")
        self.assertEqual(self.count_rows("official_attempts"), 1)

    def test_a_rejected_record_in_a_batch_leaves_the_others_intact(self) -> None:
        good = submit(self.conn, entry(attempt_id="tst-r-004",
                                       answers=self.correct))
        bad = submit(self.conn, entry(attempt_id="tst-r-005",
                                      answers=self.correct[:-1]))
        self.assertEqual(good["status"], "stored")
        self.assertEqual(bad["status"], "rejected")
        self.assertEqual(self.count_rows("official_attempts"), 1)
        self.assertEqual(self.count_rows("official_attempt_answers"), 10)

    def test_an_integrity_violation_is_reported_not_swallowed(self) -> None:
        # The register converts a UNIQUE violation into a duplicate result, and
        # leaves the stored row exactly as it found it.
        verified, digest = self._verified("tst-r-006")
        self._register(self.conn, verified, digest)
        before = dict(self.conn.execute(
            "SELECT * FROM official_attempts").fetchone())
        result = self._register(self.conn, verified, digest)
        self.assertEqual(result["status"], "duplicate")
        after = dict(self.conn.execute(
            "SELECT * FROM official_attempts").fetchone())
        self.assertEqual(before["server_received_at"], after["server_received_at"])
        self.assertEqual(before["payload_hash"], after["payload_hash"])


if __name__ == "__main__":
    unittest.main()
