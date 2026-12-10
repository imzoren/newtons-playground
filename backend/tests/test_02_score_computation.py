"""Acceptance tests 2: score computation depends on the answers, not the claims.

The interesting case is a partly-correct run: it is the one that distinguishes
"the client told us the score" from "we worked it out", because a client that
hardcoded a plausible total would produce a different number than the answers
actually support.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, answers_all, entry, load_synthetic, submit

V = "tst-score"


class TestScoreComputation(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)

    def test_partly_correct_run_scores_from_the_answers(self) -> None:
        answers = answers_all(self.questions, correct_every=False)
        # Deliberately claim a DIFFERENT total to show it is not trusted.
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers,
            claims={"correct": 10, "total": 10, "pct": 100, "perfect": 1},
        ), version=V)
        # The lie is rejected outright, not quietly corrected.
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], "CLAIMS_DISAGREE")
        self.assertEqual(self.count_rows("official_attempts"), 0)

    def test_honest_partly_correct_run_scores_correctly(self) -> None:
        answers = answers_all(self.questions, correct_every=False)
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers,
            claims={"correct": 0, "total": 10, "pct": 0, "perfect": 0},
        ), version=V)
        self.assertEqual(result["status"], "stored", result)
        row = self.conn.execute(
            "SELECT correct_count, pct, perfect FROM official_attempts"
        ).fetchone()
        # bank_ok has ten questions and every option count is >= 2, so shifting
        # by one lands on a wrong option for every question.
        self.assertEqual(row["correct_count"], 0)
        self.assertEqual(row["pct"], 0)
        self.assertEqual(row["perfect"], 0)

    def test_one_correct_of_ten_scores_ten_percent(self) -> None:
        answers = answers_all(self.questions, correct_every=False)
        answers[3]["choice"] = answers[3]["choice"]  # keep it wrong
        # Make exactly one question right.
        target = answers[0]
        target["choice"] = int(self.questions[0]["correct"])
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers,
            claims={"correct": 1, "total": 10, "pct": 10, "perfect": 0},
        ), version=V)
        self.assertEqual(result["status"], "stored", result)
        row = self.conn.execute("SELECT correct_count, pct FROM official_attempts"
                                ).fetchone()
        self.assertEqual(row["correct_count"], 1)
        self.assertEqual(row["pct"], 10)

    def test_omitted_claims_are_accepted(self) -> None:
        # A client that submits no claims at all is legitimate; only a claim that
        # disagrees is a problem.
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=True),
        ), version=V)
        self.assertEqual(result["status"], "stored", result)


if __name__ == "__main__":
    unittest.main()
