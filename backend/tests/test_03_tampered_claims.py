"""Acceptance test 3: tampered score claims are rejected, not corrected.

Each case is a client trying to buy a score the answers do not support. The
rejection is the point: silently trusting our recomputation would hide a client
bug or a deliberate fil, and either is worth surfacing.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, answers_all, entry, load_synthetic, submit

V = "tst-tamper"


class TestTamperedClaims(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)

    def _stored(self) -> int:
        return self.count_rows("official_attempts")

    def test_inflated_correct_count_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=False),
            claims={"correct": 9, "total": 10, "pct": 90, "perfect": 0},
        ), version=V)
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], "CLAIMS_DISAGREE")
        self.assertEqual(self._stored(), 0)

    def test_inflated_perfect_on_a_partial_run_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=False),
            claims={"correct": 10, "total": 10, "pct": 100, "perfect": 1},
        ), version=V)
        self.assertEqual(result["code"], "CLAIMS_DISAGREE")
        self.assertEqual(self._stored(), 0)

    def test_wrong_total_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=True),
            claims={"correct": 10, "total": 5, "pct": 100, "perfect": 1},
        ), version=V)
        self.assertEqual(result["code"], "CLAIMS_DISAGREE")
        self.assertEqual(self._stored(), 0)

    def test_wrong_percentage_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=True),
            claims={"correct": 10, "total": 10, "pct": 55, "perfect": 1},
        ), version=V)
        self.assertEqual(result["code"], "CLAIMS_DISAGREE")
        self.assertEqual(self._stored(), 0)

    def test_a_rejection_leaves_nothing_partial(self) -> None:
        # Rejection must be clean: no attempt row, no orphaned answers.
        submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=answers_all(self.questions, correct_every=True),
            claims={"correct": 9, "total": 10, "pct": 90, "perfect": 0},
        ), version=V)
        self.assertEqual(self._stored(), 0)
        self.assertEqual(self.count_rows("official_attempt_answers"), 0)


if __name__ == "__main__":
    unittest.main()
