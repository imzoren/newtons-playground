"""Acceptance test 14: Practice-shaped requests are refused.

The app's Practice Mode shares its engine with the official quiz but writes to a
different channel and touches nothing official. The backend makes that structural
separation absolute by having no accepted shape for a practice payload at all:
not a flag to trip, not a column to read - no path to the store.

These tests assert every way a practice payload might try to get in.
"""

from __future__ import annotations

import unittest

from conftest import Phase3ACase, entry, load_synthetic, submit

V = "tst-practice"


class TestPracticeRejected(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def _try(self, **markers) -> dict:
        base = entry(attempt_id="tst-p-001", answers=self.correct)
        base.update(markers)
        return submit(self.conn, base)

    def test_an_explicit_practice_flag_is_refused(self) -> None:
        result = self._try(practice=True)
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], "PRACTICE_PAYLOAD")

    def test_a_practice_mode_string_is_refused(self) -> None:
        result = self._try(practice_mode="true")
        self.assertEqual(result["code"], "PRACTICE_PAYLOAD")

    def test_a_kind_marker_is_refused(self) -> None:
        result = self._try(kind="practice")
        self.assertEqual(result["code"], "PRACTICE_PAYLOAD")

    def test_a_mixed_law_is_refused(self) -> None:
        # `mixed` is the pool Practice draws from, never an official law.
        result = self._try(law_id="mixed")
        self.assertEqual(result["code"], "PRACTICE_PAYLOAD")

    def test_an_is_practice_flag_is_refused(self) -> None:
        result = self._try(is_practice=True)
        self.assertEqual(result["code"], "PRACTICE_PAYLOAD")

    def test_a_practice_payload_stores_nothing(self) -> None:
        self._try(practice=True)
        self.assertEqual(self.count_rows("official_attempts"), 0)
        self.assertEqual(self.count_rows("official_attempt_answers"), 0)

    def test_there_is_no_practice_table(self) -> None:
        # The strongest form of the assertion: even a bug that stored one could
        # have nowhere to put it.
        tables = {
            r["name"] for r in self.conn.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table'"
            )
        }
        self.assertNotIn("practice_attempts", tables)
        self.assertNotIn("practice", tables)

    def test_the_official_table_has_no_practice_column(self) -> None:
        columns = {r["name"] for r in self.conn.execute(
            "PRAGMA table_info(official_attempts)")}
        for banned in ("practice", "practice_mode", "is_practice", "kind", "mode"):
            self.assertNotIn(banned, columns, banned)

    def test_a_real_official_attempt_still_stores_beside_a_refused_practice(self) -> None:
        good = submit(self.conn, entry(attempt_id="tst-p-002", answers=self.correct))
        bad = self._try(practice=True)
        self.assertEqual(good["status"], "stored")
        self.assertEqual(bad["code"], "PRACTICE_PAYLOAD")
        self.assertEqual(self.count_rows("official_attempts"), 1)


if __name__ == "__main__":
    unittest.main()
