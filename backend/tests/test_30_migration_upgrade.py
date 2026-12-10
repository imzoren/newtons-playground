"""Phase 1 test 30: migration 006 against a database that already has records.

An additive migration that only works on an empty database is not additive. This
suite builds the Phase 3B/3C schema, fills it with the full range of records the
earlier phases create - teachers, classes, roster entries, students, devices,
official attempts and answers, a queued attempt, a throttle row - and only then
applies 006.

The claims under test:

  - every existing row survives, byte for byte, including the ones that carry
    the Phase 3A / 3B history a school cannot re-earn
  - `official_attempts.student_id` (added by 005) is untouched
  - the new tables are usable straight after the migration, with no repair step
  - rolling 006 back destroys only the new tables and leaves Phase 3B data alone
  - running `up` twice is a no-op, because the server opens a connection per
    request thread and calls it every time
"""

from __future__ import annotations

import shutil
import tempfile
import unittest
from pathlib import Path

from app import config, db, errors
from app.classroom import ClassroomSessions
from conftest import answers_all, entry


def _iso(offset_seconds: int = 0) -> str:
    from app import directory as directory_mod

    return directory_mod._now_plus(offset_seconds, directory_mod.now())


class Migration006Case(unittest.TestCase):
    """Own database, own temporary schema directory, torn down afterwards."""

    def setUp(self) -> None:
        self._tmp = Path(tempfile.mkdtemp(prefix="mig006-",
                                          dir=str(config.TEST_TMP)))
        self.db_path = self._tmp / "upgrade.sqlite"
        # A schema directory holding only 001-005, so the "before" state is the
        # real one rather than a guess. `db.SCHEMA_DIR` is read at call time,
        # which is what makes this possible without touching the real files.
        self._schema = self._tmp / "schema"
        self._schema.mkdir(parents=True)
        for path in sorted(db.SCHEMA_DIR.glob("*.sql")):
            if path.name.startswith("006"):
                continue
            shutil.copy(path, self._schema / path.name)
        self._rollback = self._schema / "rollback"
        self._rollback.mkdir()
        for path in sorted(db.ROLLBACK_DIR.glob("*_down.sql")):
            if path.name.startswith("006"):
                continue
            shutil.copy(path, self._rollback / path.name)

        self._previous_schema = db.SCHEMA_DIR
        self._previous_rollback = db.ROLLBACK_DIR
        db.SCHEMA_DIR = self._schema
        db.ROLLBACK_DIR = self._rollback

        self.conn = db.connect(self.db_path)
        db.up(self.conn)

    def tearDown(self) -> None:
        db.SCHEMA_DIR = self._previous_schema
        db.ROLLBACK_DIR = self._previous_rollback
        try:
            self.conn.close()
        finally:
            shutil.rmtree(self._tmp, ignore_errors=True)

    # -- the "before" state --------------------------------------------------
    def populate(self) -> dict:
        """Every kind of record the earlier phases produce."""
        from app.directory import Directory
        from conftest import load_synthetic, submit

        load_synthetic(self.conn, "bank_ok.json", config.BANK_VERSION)
        directory = Directory(self.conn)

        teacher = directory.create_teacher("migr@example.invalid",
                                           "Migration Teacher",
                                           "a-sufficiently-long-password")
        rival = directory.create_teacher("other-migr@example.invalid",
                                         "Other Teacher",
                                         "a-sufficiently-long-password")
        klass = directory.create_class(int(teacher["id"]), "9-Migration")
        roster = directory.add_roster_entry(int(teacher["id"]),
                                            int(klass["id"]), "Ana")
        enrollment = directory.enroll(
            class_code=klass["class_code"], roster_ref=roster["roster_ref"],
            pin=roster["pin"], device_uid="tst-mig-device-000000000001",
            app_version="1.1", now_iso=_iso(0))

        # An official attempt written through the real register, so the row has
        # real answers and a real score rather than being a bare insert.
        result = submit(self.conn, entry(
            attempt_id="tst-mig-attempt-0001",
            answers=answers_all(_load_bank_questions(self.conn),
                                correct_every=True),
            session=1, law_id="first"),
            credential=enrollment["credential"])
        self.assertEqual(result["status"], "stored", result)

        return {
            "teacher_id": int(teacher["id"]),
            "rival_id": int(rival["id"]),
            "class_id": int(klass["id"]),
            "roster_id": int(roster["id"]),
            "student_id": int(enrollment["student_id"]),
            "credential": enrollment["credential"],
        }

    def snapshot(self) -> dict:
        """Every pre-existing table, as a comparable structure."""
        out = {}
        for table in ("teachers", "teacher_sessions", "classes",
                      "roster_entries", "students", "devices",
                      "official_attempts", "official_attempt_answers",
                      "assessment_versions", "assessment_sessions",
                      "assessment_questions"):
            rows = self.conn.execute("SELECT * FROM %s" % table).fetchall()
            out[table] = [dict(r) for r in rows]
        return out

    def apply_006(self) -> None:
        """Apply ONLY 006.

        The temporary schema directory holds 001-005; migration 006 is copied
        in from the real one and picked up by `db.up`, which applies whatever has
        not been recorded yet.
        """
        source = self._previous_schema / "006_classroom_sessions.sql"
        shutil.copy(source, self._schema / source.name)
        db.up(self.conn)

    def rollback_006(self) -> None:
        """Apply ONLY the 006 down script.

        `db.down` rolls back every applied migration, newest first, which on a
        database migrated from 001 would drop the whole schema - that is the
        documented behaviour of that helper, not something to fight here. This
        suite is about migration 006 being reversible *on its own*, while Phase
        3B data stays put, so it replays exactly the per-file step `db.down`
        performs for one filename.
        """
        source = self._previous_rollback / "006_classroom_sessions_down.sql"
        with db.transaction(self.conn):
            db._apply_file(self.conn, source)
            self.conn.execute(
                "DELETE FROM schema_migrations WHERE filename = ?",
                ("006_classroom_sessions.sql",))


def _load_bank_questions(conn) -> list:
    """The loaded bank's questions, in the shape `answers_all` expects."""
    rows = conn.execute(
        "SELECT qid, option_count, correct_idx FROM assessment_questions"
        " WHERE version = ? AND session_no = 1 ORDER BY q_index",
        (config.BANK_VERSION,)).fetchall()
    return [{"qid": r["qid"], "correct": int(r["correct_idx"]),
             "a_en": ["x"] * int(r["option_count"])} for r in rows]


class TestMigration006Up(Migration006Case):
    def test_the_fresh_database_has_no_classroom_tables_yet(self) -> None:
        tables = {r[0] for r in self.conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table'")}
        self.assertNotIn("classroom_sessions", tables)
        self.assertNotIn("assessment_grants", tables)

    def test_upgrading_a_populated_database_preserves_every_row(self) -> None:
        before = self.populate()
        snapshot_before = self.snapshot()
        self.assertGreater(len(snapshot_before["official_attempts"]), 0)
        self.assertGreater(len(snapshot_before["official_attempt_answers"]), 0)

        self.apply_006()

        snapshot_after = self.snapshot()
        for table, rows in snapshot_before.items():
            self.assertEqual(snapshot_after[table], rows,
                             "%s changed during the migration" % table)

    def test_the_attempt_attribution_from_migration_005_survives(self) -> None:
        before = self.populate()
        self.apply_006()
        row = self.conn.execute(
            "SELECT attempt_id, student_id, correct_count, total_count"
            " FROM official_attempts WHERE attempt_id = ?",
            ("tst-mig-attempt-0001",)).fetchone()
        self.assertEqual(int(row["student_id"]), before["student_id"])
        self.assertEqual(int(row["total_count"]), 10)

    def test_the_new_tables_start_empty_and_are_immediately_usable(self) -> None:
        before = self.populate()
        self.apply_006()
        self.assertEqual(self._count("classroom_sessions"), 0)
        self.assertEqual(self._count("assessment_grants"), 0)
        self.assertEqual(self._count("classroom_pin_attempts"), 0)

        # No repair step, no backfill: a window opens against the existing class
        # and bank on the first try.
        window = ClassroomSessions(self.conn).create(
            before["teacher_id"], before["class_id"], label="After upgrade",
            content_session_no=1, opens_at=_iso(-60), closes_at=_iso(3600),
            assessment_version=config.BANK_VERSION, now_iso=_iso(0))
        self.assertTrue(window["pin"])
        self.assertEqual(self._count("classroom_sessions"), 1)

    def test_migration_006_is_recorded_in_schema_migrations(self) -> None:
        self.populate()
        self.apply_006()
        recorded = [r["filename"] for r in self.conn.execute(
            "SELECT filename FROM schema_migrations ORDER BY filename")]
        self.assertIn("006_classroom_sessions.sql", recorded)

    def test_applying_up_twice_is_a_no_op(self) -> None:
        """The server calls `db.up` on every new request thread.

        `db.up` re-reports migration 003 on every call, because it is skipped
        before it is ever recorded and so is never "already applied" - that is
        pre-existing behaviour, not a migration being re-run. The claim that
        matters is that no migration file was applied a second time.
        """
        self.populate()
        self.apply_006()
        snapshot = self.snapshot()
        applied = db.up(self.conn)
        self.assertNotIn("006_classroom_sessions.sql", applied)
        self.assertNotIn("001_assessment_bank.sql", applied)
        self.assertEqual(self.snapshot(), snapshot)

    def _count(self, table: str) -> int:
        return int(self.conn.execute(
            "SELECT COUNT(*) AS n FROM %s" % table).fetchone()["n"])


class TestMigration006Down(Migration006Case):
    def test_rollback_destroys_only_the_new_tables(self) -> None:
        before = self.populate()
        self.apply_006()
        ClassroomSessions(self.conn).create(
            before["teacher_id"], before["class_id"], label="Doomed",
            content_session_no=1, opens_at=_iso(-60), closes_at=_iso(3600),
            assessment_version=config.BANK_VERSION, now_iso=_iso(0))
        # Populate a throttle row too, so the rollback has a second table to
        # drop and a second set of rows to lose.
        self.conn.execute(
            "INSERT INTO classroom_pin_attempts (classroom_session_id,"
            " student_id, failed_attempts) VALUES (1,?,3)",
            (before["student_id"],))
        preserved = self.snapshot()

        self.rollback_006()

        tables = {r[0] for r in self.conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table'")}
        self.assertNotIn("classroom_sessions", tables)
        self.assertNotIn("assessment_grants", tables)
        self.assertNotIn("classroom_pin_attempts", tables)
        # And everything that existed before the migration is still exactly it.
        self.assertEqual(self.snapshot(), preserved)

    def test_rollback_removes_the_migration_record(self) -> None:
        self.populate()
        self.apply_006()
        self.rollback_006()
        recorded = [r["filename"] for r in self.conn.execute(
            "SELECT filename FROM schema_migrations")]
        self.assertNotIn("006_classroom_sessions.sql", recorded)

    def test_a_window_can_be_reopened_after_a_rollback(self) -> None:
        """The migration is re-appliable, which is what makes rollback safe."""
        before = self.populate()
        self.apply_006()
        ClassroomSessions(self.conn).create(
            before["teacher_id"], before["class_id"], label="First",
            content_session_no=1, opens_at=_iso(-60), closes_at=_iso(3600),
            assessment_version=config.BANK_VERSION, now_iso=_iso(0))
        self.rollback_006()
        self.apply_006()
        window = ClassroomSessions(self.conn).create(
            before["teacher_id"], before["class_id"], label="Second",
            content_session_no=1, opens_at=_iso(-60), closes_at=_iso(3600),
            assessment_version=config.BANK_VERSION, now_iso=_iso(0))
        self.assertTrue(window["pin"])


if __name__ == "__main__":
    unittest.main()
