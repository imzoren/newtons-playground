"""Acceptance test 4: the question set must be exactly the approved one.

Five distinct ways to get it wrong, each with its own code so a client bug can be
diagnosed from the response rather than inferred.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit

V = "tst-qset"


class TestQuestionSets(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.extra_questions = load_synthetic(self.conn, "bank_extra.json",
                                              "tst-not-ten-bank")
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def test_a_missing_question_is_rejected(self) -> None:
        answers = self.correct[:-1]
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], "QUESTION_SET_INCOMPLETE")
        self.assertEqual(self.count_rows("official_attempts"), 0)

    def test_a_different_missing_question_is_rejected(self) -> None:
        # Dropping the middle rather than the last, so the check is positional
        # rather than an off-by-one in the fixture.
        answers = [a for a in self.correct if a["qid"] != "tst_s1q05"]
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "QUESTION_SET_INCOMPLETE")
        self.assertIn("tst_s1q05", result["detail"])

    def test_a_duplicated_question_is_rejected(self) -> None:
        answers = self.correct + [dict(self.correct[0])]
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "QUESTION_ID_DUPLICATE")
        self.assertEqual(self.count_rows("official_attempts"), 0)

    def test_an_unknown_foreign_question_is_rejected(self) -> None:
        answers = self.correct[:-1] + [
            {"qid": "tst_s2q01", "choice": 0},
        ]
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["code"], "QUESTION_ID_UNKNOWN")

    def test_an_extra_question_is_rejected(self) -> None:
        # A run longer than the approved assessment: one qid appears twice, so
        # the count exceeds ten. The bank itself still holds ten, so this is the
        # submission being wrong rather than the material.
        answers = self.correct + [dict(self.correct[0])]
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=answers), version=V)
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], "QUESTION_ID_DUPLICATE")

    def test_the_seeded_length_is_the_assessed_length(self) -> None:
        # The seeded bank is the authority for what an assessment holds. A bank
        # seeded with a DIFFERENT number of questions is assessed over that
        # number: the server carries no hard-coded length of its own, because
        # the official Progress Checks hold 15 or 20 questions and a
        # hard-coded ten would refuse every one of them.
        load_synthetic(self.conn, "bank_extra.json", "tst-not-ten")
        result = submit(self.conn, entry(
            attempt_id="tst-att-001",
            answers=[{"qid": q["qid"], "choice": int(q["correct"])}
                      for q in self.extra_questions],
            law_id="first", session=1), version="tst-not-ten")
        self.assertEqual(result["status"], "stored")

    def test_an_empty_answer_list_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=[]), version=V)
        self.assertEqual(result["status"], "rejected")

    def test_a_rejection_after_a_valid_attempt_leaves_it_alone(self) -> None:
        # The valid run is stored; then an invalid one must not disturb it.
        submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct), version=V)
        result = submit(self.conn, entry(
            attempt_id="tst-att-002", answers=self.correct[:-1]), version=V)
        self.assertEqual(result["code"], "QUESTION_SET_INCOMPLETE")
        self.assertEqual(self.count_rows("official_attempts"), 1)
        self.assertEqual(self.count_rows("official_attempt_answers"), 10)


if __name__ == "__main__":
    unittest.main()
