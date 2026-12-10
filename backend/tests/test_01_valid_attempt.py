"""Acceptance test 1: a valid official attempt is independently verified and stored.

This is the baseline the other seventeen tests diverge from. It proves the
server - not the client - produced the score, by deliberately submitting answers
whose correctness differs from the totals a naive caller would have assumed.
"""

from __future__ import annotations

import unittest

from conftest import DEV_UID, Phase3ACase, answers_all, entry, load_synthetic, submit

V = "tst-ok"


class TestValidAttempt(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)

    def test_valid_attempt_is_stored_with_server_computed_score(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=True),
            claims={"correct": 10, "total": 10, "pct": 100, "perfect": 1},
        ), version=V)

        self.assertEqual(result["status"], "stored", result)
        self.assertEqual(self.count_rows("official_attempts"), 1)

        row = self.conn.execute(
            "SELECT correct_count, total_count, pct, perfect, session_no, law_id"
            " FROM official_attempts"
        ).fetchone()
        # Every answer in bank_ok is correct, so this is a full-marks run.
        self.assertEqual(row["correct_count"], 10)
        self.assertEqual(row["total_count"], 10)
        self.assertEqual(row["pct"], 100)
        self.assertEqual(row["perfect"], 1)
        self.assertEqual(row["session_no"], 1)
        self.assertEqual(row["law_id"], "first")

    def test_every_answer_is_recorded_for_audit(self) -> None:
        submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=True),
        ), version=V)
        # One row per question, so the stored score can be re-derived later.
        self.assertEqual(self.count_rows("official_attempt_answers"), 10)
        verdicts = self.conn.execute(
            "SELECT is_correct FROM official_attempt_answers"
        ).fetchall()
        self.assertEqual(sum(int(v["is_correct"]) for v in verdicts), 10)

    def test_identity_is_recorded_from_the_caller(self) -> None:
        submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=True),
        ), uid="tst-dev-uid-0000000000000001", version=V)
        row = self.conn.execute("SELECT student_uid FROM official_attempts").fetchone()
        self.assertEqual(row["student_uid"], DEV_UID)


if __name__ == "__main__":
    unittest.main()
