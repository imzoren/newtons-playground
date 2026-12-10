"""Acceptance test 6: the session/law mapping, and guarding the duplication.

The second half is the reason this file exists. `app/structure.py` restates the
app's `ContentDB.SESSIONS`, and a restatement silently drifting is how an
official attempt ends up filed under the wrong law. So this test reads the
GDScript and fails if the two ever disagree.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

from conftest import Phase3ACase, entry, load_synthetic, submit
from app.structure import (
    SESSION_QUESTION_COUNTS,
    SESSION_TO_LAW,
    assessable_sessions,
)

V = "tst-mapping"


class TestMapping(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]

    def test_a_wrong_law_for_the_session_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct,
            session=1, law_id="third"), version=V)
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], "LAW_MISMATCH")
        self.assertEqual(self.count_rows("official_attempts"), 0)

    def test_an_unknown_law_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct,
            session=1, law_id="fourth"), version=V)
        self.assertEqual(result["code"], "LAW_MISMATCH")

    def test_a_missing_law_is_rejected(self) -> None:
        entry_dict = entry(attempt_id="tst-att-001", answers=self.correct, session=1)
        entry_dict.pop("law_id")
        result = submit(self.conn, entry_dict, version=V)
        self.assertEqual(result["status"], "rejected")

    def test_unknown_session_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct,
            session=9, law_id="first"), version=V)
        self.assertEqual(result["code"], "UNKNOWN_SESSION")

    def test_unknown_bank_version_is_rejected(self) -> None:
        result = submit(self.conn, entry(
            attempt_id="tst-att-001", answers=self.correct), version="tst-nope")
        self.assertEqual(result["status"], "rejected")

    # ---- the duplication guard ---------------------------------------------

    def test_python_structure_matches_the_apps_gdscript(self) -> None:
        """The backend's restatement must never drift from the app's table."""
        # tests/ -> backend/ -> project root.
        source = (Path(__file__).resolve().parents[2]
                  / "scripts" / "data" / "content_db.gd")
        self.assertTrue(source.exists(), "content_db.gd not found beside the project")
        text = source.read_text(encoding="utf-8")
        block = re.search(r"const SESSIONS := \[(?P<body>.*?)\]", text, re.DOTALL)
        self.assertIsNotNone(block, "ContentDB.SESSIONS not found")
        parsed: dict[int, str] = {}
        for row in re.finditer(
            r'\{\s*"id"\s*:\s*(\d+)\s*,\s*"law"\s*:\s*"([a-z]+)"', block.group("body")
        ):
            parsed[int(row.group(1))] = row.group(2)
        self.assertEqual(parsed, SESSION_TO_LAW, "structure.py drifted from ContentDB.SESSIONS")

    def test_every_session_is_assessable(self) -> None:
        # Verified against data/questions.json: all eight sessions are
        # populated, with the official Progress Check length in each.
        self.assertEqual(
            assessable_sessions(), (1, 2, 3, 4, 5, 6, 7, 8),
            "the populated session set changed - re-check the bank and the brief",
        )
        self.assertEqual(
            SESSION_QUESTION_COUNTS,
            {1: 20, 2: 15, 3: 20, 4: 20, 5: 15, 6: 20, 7: 20, 8: 20},
            "the approved per-session question counts changed",
        )


if __name__ == "__main__":
    unittest.main()
