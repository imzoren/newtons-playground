"""Acceptance test 7: a session with no seeded questions cannot be assessed.

The official curriculum populates ALL EIGHT sessions, so there is no
structurally empty session any more. The property this file protects is the
one that still matters: a session the bank holds nothing for is refused with
`SESSION_NOT_ASSESSABLE` rather than `UNKNOWN_SESSION`, because a valid
session id with no content is a different situation from an id that exists
nowhere. The fixture used here seeds one session, so the others are empty in
exactly that sense.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit

V = "tst-empty"


class TestEmptySessions(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def test_an_unseeded_session_is_refused(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct,
            session=5, law_id="second"), version=V)
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], "SESSION_NOT_ASSESSABLE")
        self.assertEqual(self.count_rows("official_attempts"), 0)

    def test_a_second_unseeded_session_is_refused(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct,
            session=8, law_id="third"), version=V)
        self.assertEqual(result["code"], "SESSION_NOT_ASSESSABLE")

    def test_an_unseeded_session_with_the_right_law_is_still_refused(self) -> None:
        # Even the structurally correct law for the session does not make an
        # assessment exist. This is the case that matters: the rejection must
        # be about the content gap, not about a mapping typo.
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct,
            session=5, law_id="second"), version=V)
        self.assertEqual(result["code"], "SESSION_NOT_ASSESSABLE")

    def test_the_answer_set_does_not_help_an_unseeded_session(self) -> None:
        # A well-formed answer list cannot buy an assessment into existence.
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct,
            session=5, law_id="second"), version=V)
        self.assertEqual(result["status"], "rejected")


if __name__ == "__main__":
    unittest.main()
