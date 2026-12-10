"""Phase 3B test 20: class management and teacher ownership.

The single property under test is: **one teacher cannot reach another teacher's
class.** It is checked at every route, not once, because the natural way for this
to break is a new query added later that forgets the `teacher_id` filter.

A second property is checked almost as hard: a request naming a class that does
not exist and a request naming one that exists but belongs to someone else must be
indistinguishable, or the error itself becomes a way to enumerate the roster.
"""

from __future__ import annotations

import unittest

from app import errors
from conftest import (Phase3BCase, SECOND_TEACHER_EMAIL, TEACHER_PASSWORD,
                      login, make_class, make_roster_entry, make_teacher)


class TestClassOwnership(Phase3BCase):
    def setUp(self) -> None:
        super().setUp()
        # A second teacher with their own class, so "not yours" is reachable.
        self.other = make_teacher(self.conn, email=SECOND_TEACHER_EMAIL)
        self.other_klass = make_class(self.conn, self.other["teacher"]["id"],
                                      "9-Orchid")

    # -- creating and reading ------------------------------------------------
    def test_a_teacher_creates_a_class_with_a_unique_code(self) -> None:
        klass = self.klass
        self.assertTrue(klass["id"] > 0)
        self.assertTrue(klass["class_code"].startswith("CLS-"))
        self.assertEqual(klass["enrollment_status"], "open")
        self.assertEqual(klass["is_archived"], 0)

    def test_class_codes_are_unique(self) -> None:
        a = make_class(self.conn, self.teacher["id"], "A")
        b = make_class(self.conn, self.teacher["id"], "B")
        self.assertNotEqual(a["class_code"], b["class_code"])

    def test_a_teacher_lists_only_their_own_classes(self) -> None:
        mine = [c["id"] for c in self._list(self.teacher["id"])]
        self.assertIn(self.klass["id"], mine)
        self.assertNotIn(self.other_klass["id"], mine)

    def test_an_empty_display_name_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            make_class(self.conn, self.teacher["id"], "   ")

    def test_renaming_a_class_works(self) -> None:
        updated = self._rename(self.teacher["id"], self.klass["id"], "9-Ilang-Ilang")
        self.assertEqual(updated["display_name"], "9-Ilang-Ilang")

    def test_closing_enrollment_suspends_it(self) -> None:
        updated = self._update(self.teacher["id"], self.klass["id"],
                               enrollment_status="closed")
        self.assertEqual(updated["enrollment_status"], "closed")

    def test_an_invalid_enrollment_status_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            self._update(self.teacher["id"], self.klass["id"],
                         enrollment_status="sometimes")
        self.assertEqual(ctx.exception.code, errors.INVALID_STATUS)

    # -- the property ----------------------------------------------------------
    def test_another_teacher_cannot_read_this_class(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            self._owned(self.other["teacher"]["id"], self.klass["id"])
        self.assertEqual(ctx.exception.code, errors.NOT_FOUND)

    def test_another_teacher_cannot_rename_this_class(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            self._rename(self.other["teacher"]["id"], self.klass["id"], "Stolen")
        self.assertEqual(ctx.exception.code, errors.NOT_FOUND)
        # And the original is untouched.
        current = self._class(self.klass["id"])
        self.assertNotEqual(current["display_name"], "Stolen")

    def test_another_teacher_cannot_read_this_roster(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            self._roster(self.other["teacher"]["id"], self.klass["id"])
        self.assertEqual(ctx.exception.code, errors.NOT_FOUND)

    def test_another_teacher_cannot_add_to_this_roster(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            make_roster_entry(self.conn, self.other["teacher"]["id"],
                              self.klass["id"], "Injected")
        self.assertEqual(ctx.exception.code, errors.NOT_FOUND)
        self.assertEqual(self._roster_count(self.klass["id"]), 1)

    def test_another_teacher_cannot_reset_a_roster_entry(self) -> None:
        # The roster entry belongs to the setUp teacher's class.
        with self.assertRaises(errors.ApiError) as ctx:
            from conftest import Directory
            Directory(self.conn).owned_roster_entry(
                self.other["teacher"]["id"], self.klass["id"],
                self._roster_entry_id())
        self.assertEqual(ctx.exception.code, errors.NOT_FOUND)

    def test_another_teacher_cannot_delete_a_roster_entry(self) -> None:
        from conftest import Directory
        with self.assertRaises(errors.ApiError) as ctx:
            Directory(self.conn).delete_roster_entry(
                self.other["teacher"]["id"], self.klass["id"],
                self._roster_entry_id())
        self.assertEqual(ctx.exception.code, errors.NOT_FOUND)
        self.assertEqual(self._roster_count(self.klass["id"]), 1)

    def test_a_nonexistent_class_and_someone_elses_class_are_indistinguishable(
            self) -> None:
        """The error itself must not enumerate other teachers' classes."""
        seen = {}
        for class_id in (self.klass["id"], 999999):
            try:
                self._owned(self.other["teacher"]["id"], class_id)
            except errors.ApiError as exc:
                seen[class_id] = (exc.code, exc.detail)
        self.assertEqual(len(set(seen.values())), 1, seen)

    def test_an_archived_class_is_hidden_from_the_teachers_list(self) -> None:
        # Archiving is a teacher's "put this away", not a delete, so the class and
        # its roster must survive - they just stop appearing.
        entry_id = self._roster_entry_id()
        self._update(self.teacher["id"], self.klass["id"], is_archived=True)
        ids = [c["id"] for c in self._list(self.teacher["id"])]
        self.assertNotIn(self.klass["id"], ids)
        # The roster, and therefore the history, is still there.
        self.assertEqual(self._roster_count(self.klass["id"]), 1)
        self.assertTrue(self._roster(self.teacher["id"], self.klass["id"]))

    # -- the roster ------------------------------------------------------------
    def test_a_roster_entry_carries_a_one_time_pin(self) -> None:
        fresh = make_roster_entry(self.conn, self.teacher["id"],
                                  self.klass["id"], "Fresh")
        self.assertEqual(len(fresh["pin"]), 10)
        self.assertTrue(fresh["pin"].isdigit())

    def test_the_pin_is_never_stored(self) -> None:
        fresh = make_roster_entry(self.conn, self.teacher["id"],
                                  self.klass["id"], "Fresh")
        row = self.conn.execute(
            "SELECT pin_hash FROM roster_entries WHERE id = ?",
            (fresh["id"],)).fetchone()
        self.assertNotEqual(row["pin_hash"], fresh["pin"])
        self.assertNotIn(fresh["pin"], row["pin_hash"])
        self.assertTrue(row["pin_hash"].startswith("pbkdf2_sha256$"))

    def test_reissuing_replaces_the_old_pin(self) -> None:
        from conftest import Directory
        entry = make_roster_entry(self.conn, self.teacher["id"],
                                  self.klass["id"], "To Reissue")
        before = self.conn.execute(
            "SELECT pin_hash FROM roster_entries WHERE id = ?",
            (entry["id"],)).fetchone()["pin_hash"]
        result = Directory(self.conn).reissue_pin(
            self.teacher["id"], self.klass["id"], entry["id"])
        after = self.conn.execute(
            "SELECT pin_hash FROM roster_entries WHERE id = ?",
            (entry["id"],)).fetchone()["pin_hash"]
        self.assertNotEqual(before, after)
        self.assertNotIn(result["pin"], after)

    def test_a_roster_ref_is_unique_per_class(self) -> None:
        first = make_roster_entry(self.conn, self.teacher["id"],
                                  self.klass["id"], "First")
        second = make_roster_entry(self.conn, self.teacher["id"],
                                   self.klass["id"], "Second")
        self.assertNotEqual(first["roster_ref"], second["roster_ref"])

    def test_a_roster_display_name_can_be_renamed(self) -> None:
        from conftest import Directory
        entry_id = self._roster_entry_id()
        updated = Directory(self.conn).rename_roster_entry(
            self.teacher["id"], self.klass["id"], entry_id, "Renamed Learner")
        self.assertEqual(updated["display_name"], "Renamed Learner")

    # -- helpers ---------------------------------------------------------------
    def _list(self, teacher_id: int) -> list:
        from conftest import Directory
        return Directory(self.conn).list_classes(teacher_id)

    def _owned(self, teacher_id: int, class_id: int) -> dict:
        from conftest import Directory
        return Directory(self.conn).owned_class(teacher_id, class_id)

    def _class(self, class_id: int) -> dict:
        from conftest import Directory
        return Directory(self.conn).class_public(class_id)

    def _rename(self, teacher_id: int, class_id: int, name: str) -> dict:
        from conftest import Directory
        return Directory(self.conn).update_class(teacher_id, class_id,
                                                 display_name=name)

    def _update(self, teacher_id: int, class_id: int, **kw) -> dict:
        from conftest import Directory
        return Directory(self.conn).update_class(teacher_id, class_id, **kw)

    def _roster(self, teacher_id: int, class_id: int) -> list:
        from conftest import Directory
        return Directory(self.conn).list_roster(teacher_id, class_id)

    def _roster_count(self, class_id: int) -> int:
        from conftest import Directory
        return len(Directory(self.conn).list_roster(self.teacher["id"], class_id))

    def _roster_entry_id(self) -> int:
        rows = self._roster(self.teacher["id"], self.klass["id"])
        return int(rows[0]["id"])


if __name__ == "__main__":
    unittest.main()
