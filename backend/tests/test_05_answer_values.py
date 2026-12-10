"""Acceptance test 5: submitted answer values must be valid option indices.

The off-by-one at `option_count` is the case that matters in practice: a client
using a 1-based display position on a two-option item would submit 2 for a
question with options 0 and 1, and a lenient check would read that as a wrong
answer rather than a bug.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, answers_all, entry, load_synthetic, submit

V = "tst-answer-value"


class TestAnswerValues(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def test_choice_at_option_count_is_rejected(self) -> None:
        answers = [dict(a) for a in self.correct]
        answers[0]["choice"] = 3  # tst_s1q01 has three options: 0,1,2
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "ANSWER_VALUE_INVALID")
        self.assertEqual(self.count_rows("official_attempts"), 0)

    def test_off_by_one_on_a_two_option_item_is_rejected(self) -> None:
        answers = [dict(a) for a in self.correct]
        answers[3]["choice"] = 2  # tst_s1q04 has two options: 0,1
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "ANSWER_VALUE_INVALID")

    def test_a_negative_choice_is_rejected(self) -> None:
        answers = [dict(a) for a in self.correct]
        answers[0]["choice"] = -1
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "ANSWER_VALUE_INVALID")

    def test_a_non_integer_choice_is_rejected(self) -> None:
        # A float that a client produced by rounding. 1.0 looks like 1 to a
        # human and is not an option index here.
        answers = [dict(a) for a in self.correct]
        answers[0]["choice"] = 1.0
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "ANSWER_VALUE_INVALID")

    def test_a_boolean_choice_is_rejected(self) -> None:
        # True is an int in Python and would index a list; it is not a choice.
        answers = [dict(a) for a in self.correct]
        answers[0]["choice"] = True
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "ANSWER_VALUE_INVALID")

    def test_a_string_choice_is_rejected(self) -> None:
        answers = [dict(a) for a in self.correct]
        answers[0]["choice"] = "1"
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "ANSWER_VALUE_INVALID")

    def test_a_valid_answer_with_all_distinct_counts(self) -> None:
        # Sanity: mixed option counts (2, 3 and 4) still verify when the choices
        # are legal, so the validation is not over-tight.
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct), version=V)
        self.assertEqual(result["status"], "stored")
        row = self.conn.execute("SELECT perfect FROM official_attempts").fetchone()
        self.assertEqual(row["perfect"], 1)


if __name__ == "__main__":
    unittest.main()
