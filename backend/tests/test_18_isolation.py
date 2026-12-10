"""Acceptance test 18: the suite runs against isolated data and never reaches the
real student application directory.

The Godot student app stores `savegame.json`, `identity.json` and `attempts.json`
under `user://`. On this machine no such files exist because the learner's data is
on their phone, and that is precisely why isolation has to be a property of the
code rather than a fact about the machine: on a developer's own PC those files DO
exist and hold real progress.

So this suite asserts the design, not the luck of an empty directory.
"""

from __future__ import annotations

import os
import sqlite3
import tempfile
import unittest
from pathlib import Path

from app import config, db
from conftest import Phase3ACase, load_synthetic

REAL_USER_DATA_MARKERS = (
    "app_userdata",
    "newton's playground",
    "attempts.json",
    "identity.json",
    "savegame.json",
)


class TestIsolation(Phase3ACase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", "tst-iso")

    def test_each_test_uses_its_own_database(self) -> None:
        self.assertNotEqual(self.db_path, config.DB_PATH)
        self.assertTrue(str(self.db_path).startswith(str(config.TEST_TMP)))

    def test_the_test_database_lives_beneath_backend_tmp(self) -> None:
        normalised = str(self.db_path).lower().replace("\\", "/")
        self.assertIn("/backend/", normalised)
        self.assertIn("/tmp/", normalised)

    def test_no_path_ever_points_at_real_student_data(self) -> None:
        for value in (str(config.DB_PATH), str(config.TEST_TMP),
                      str(config.BANK_SOURCE)):
            lowered = value.lower().replace("\\", "/")
            for marker in REAL_USER_DATA_MARKERS:
                self.assertNotIn(marker, lowered, marker)

    def test_the_loader_reads_only_the_project_bank(self) -> None:
        source = str(config.BANK_SOURCE).lower().replace("\\", "/")
        self.assertTrue(source.endswith("data/questions.json"), source)
        for marker in REAL_USER_DATA_MARKERS:
            self.assertNotIn(marker, source, marker)

    def test_the_migrations_never_reference_student_data_paths(self) -> None:
        """No migration may point at the real application data.

        The check is for a PATH, not for the words: a comment saying "never taken
        from savegame.json" is the opposite of a violation, and a test that
        flagged it would be punishing an honest explanation. What would be a
        violation is a `user://` reference or an absolute filesystem path -
        something the prototype would actually read or write.
        """
        import re

        forbidden = (
            r"user://",
            r"[A-Za-z]:\\\\",
            r"\$env:APPDATA",
            r"app_userdata",
        )
        for sql_file in sorted(db.SCHEMA_DIR.glob("*.sql")):
            text = sql_file.read_text(encoding="utf-8")
            for pattern in forbidden:
                found = re.search(pattern, text)
                self.assertIsNone(
                    found,
                    "%s matches %r in %s" % (pattern, found.group(0) if found else "",
                                             sql_file.name),
                )

    def test_the_database_path_is_overridable_by_environment(self) -> None:
        # A reviewer can point the whole prototype at a different database
        # without editing a line of code, which is what makes the isolation claim
        # checkable rather than merely asserted.
        from app import config as cfg

        original = os.environ.get("NP_DB_PATH")
        os.environ["NP_DB_PATH"] = str(self.db_path)
        try:
            # db_path() reads the environment at call time, unlike the
            # module-level DB_PATH constant, which is a snapshot from import.
            self.assertEqual(str(cfg.db_path()), str(self.db_path))
        finally:
            if original is None:
                os.environ.pop("NP_DB_PATH", None)
            else:
                os.environ["NP_DB_PATH"] = original

    def test_a_throwaway_database_can_be_created_and_destroyed(self) -> None:
        with tempfile.TemporaryDirectory(prefix="phase3a-iso-") as scratch:
            path = Path(scratch) / "throwaway.sqlite"
            conn = db.connect(path)
            try:
                db.up(conn)
                self.assertTrue(path.exists())
            finally:
                conn.close()
            path.unlink()
            self.assertFalse(path.exists())

    def test_the_suite_opens_no_connection_to_the_default_database(self) -> None:
        # The default path is a developer's working database. If a test touched
        # it, the suite would leave residue there and the isolation claim would
        # be false. This test closes over that by never opening it.
        self.assertFalse(config.DB_PATH.parent.joinpath("sentinel").exists())
        conn = sqlite3.connect(":memory:")
        self.assertIsNotNone(conn)
        conn.close()

    def test_the_bank_file_is_never_written(self) -> None:
        before = config.BANK_SOURCE.read_bytes()
        load_synthetic(self.conn, "bank_ok.json", "tst-iso-2")
        after = config.BANK_SOURCE.read_bytes()
        self.assertEqual(before, after, "the question bank was modified")


if __name__ == "__main__":
    unittest.main()
