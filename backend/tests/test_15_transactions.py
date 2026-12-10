"""Acceptance tests 15, 16: the attempt and its answers are one unit, and a
failed transaction leaves nothing partial.

Both are transactional properties, and both are tested by forcing the failure
rather than by inspecting the code: the answers insert is made to fail
mid-transaction by a proxy connection, and an outside observer then checks what
survived. A rollback that only works when nothing goes wrong is not a rollback.
"""

from __future__ import annotations

import sqlite3
import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit
from app import payload, semantic, store, verify

V = "tst-txn"


class _FailingAnswersConn:
    """A connection that lets the attempt INSERT through and then fails the
    answers INSERT, imitating a database that dies between the two statements."""

    def __init__(self, inner: sqlite3.Connection) -> None:
        self._inner = inner
        self._seen_attempt = False

    def execute(self, sql, params=()):
        if sql.strip().upper().startswith("INSERT INTO OFFICIAL_ATTEMPTS"):
            self._seen_attempt = True
        elif sql.strip().upper().startswith("INSERT INTO OFFICIAL_ATTEMPT_ANSWERS"):
            if self._seen_attempt:
                raise sqlite3.OperationalError("database is locked")
        return self._inner.execute(sql, params)

    def executemany(self, sql, seq):
        raise sqlite3.OperationalError("database is locked")

    def __getattr__(self, name):
        return getattr(self._inner, name)


class TestTransactionConsistency(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def test_a_stored_attempt_has_exactly_its_own_answers(self) -> None:
        submit(self.conn, entry(attempt_id="tst-t-001", answers=self.correct))
        pk = self.conn.execute("SELECT id FROM official_attempts").fetchone()["id"]
        answers = self.conn.execute(
            "SELECT qid FROM official_attempt_answers WHERE attempt_pk = ?",
            (pk,)).fetchall()
        self.assertEqual({a["qid"] for a in answers},
                         {q["qid"] for q in self.questions})

    def test_no_attempt_exists_without_its_answers(self) -> None:
        submit(self.conn, entry(attempt_id="tst-t-001", answers=self.correct))
        orphans = self.conn.execute(
            "SELECT COUNT(*) AS n FROM official_attempts oa"
            " LEFT JOIN official_attempt_answers aa ON aa.attempt_pk = oa.id"
            " WHERE aa.attempt_pk IS NULL"
        ).fetchone()["n"]
        self.assertEqual(orphans, 0)

    def test_no_answer_exists_without_its_attempt(self) -> None:
        submit(self.conn, entry(attempt_id="tst-t-001", answers=self.correct))
        orphans = self.conn.execute(
            "SELECT COUNT(*) AS n FROM official_attempt_answers aa"
            " LEFT JOIN official_attempts oa ON oa.id = aa.attempt_pk"
            " WHERE oa.id IS NULL"
        ).fetchone()["n"]
        self.assertEqual(orphans, 0)

    def test_deleting_an_attempt_removes_its_answers(self) -> None:
        submit(self.conn, entry(attempt_id="tst-t-001", answers=self.correct))
        with self.conn:
            self.conn.execute("DELETE FROM official_attempts")
        self.assertEqual(self.count_rows("official_attempt_answers"), 0)

    def test_a_failing_answers_insert_leaves_no_partial_attempt(self) -> None:
        # The attempt INSERT succeeds, the answers INSERT is then blocked, and
        # the whole transaction must unwind - no half-written assessment.
        parsed = payload.parse_attempt(
            entry(attempt_id="tst-t-001", answers=self.correct))
        verified = verify.verify_attempt(self.conn, parsed, V)
        canonical = semantic.canonical_payload(
            session=verified["session_no"], law_id=verified["law_id"],
            assessment_version=V,
            answers=[(a["qid"], a["selected_idx"]) for a in verified["answers"]],
            claims=None)

        register = store.Register(_FailingAnswersConn(self.conn))
        with self.assertRaises(sqlite3.OperationalError):
            register.register(
                verified,
                student_uid="tst-dev-uid",
                device_uid=None,
                app_version="1.1",
                client_taken_at_ms=1,
                assessment_version=V,
                payload_hash=semantic.hash_payload(canonical),
                claims=None,
            )
        self.assertEqual(self.count_rows("official_attempts"), 0)
        self.assertEqual(self.count_rows("official_attempt_answers"), 0)

    def test_foreign_keys_are_enforced_on_the_connection(self) -> None:
        # Without this pragma the cascade and the FK on answers do nothing.
        flag = self.conn.execute("PRAGMA foreign_keys").fetchone()[0]
        self.assertEqual(int(flag), 1)

    def test_the_score_matches_the_stored_answers(self) -> None:
        # The stored score can be re-derived from the answers table alone, which
        # is what makes a past attempt independently auditable.
        submit(self.conn, entry(attempt_id="tst-t-001", answers=[
            {"qid": "tst_s1q01", "choice": int(self.questions[0]["correct"])},
            *[{"qid": q["qid"], "choice": 0} for q in self.questions[1:]]
        ]))
        row = self.conn.execute(
            "SELECT correct_count, pct FROM official_attempts").fetchone()
        derived = self.conn.execute(
            "SELECT COUNT(*) AS n FROM official_attempt_answers WHERE is_correct = 1"
        ).fetchone()["n"]
        self.assertEqual(row["correct_count"], derived)


if __name__ == "__main__":
    unittest.main()
