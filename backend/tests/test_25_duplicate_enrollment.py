"""Phase 3B test 25: duplicate enrollment and endpoint behaviour.

The enrollment rule that matters most is the one that is easy to get wrong by
accident: the same learner must not end up with two roster entries, two students,
or two live installations. So this suite checks the database constraints directly
as well as through the service, because a constraint that the service never
exercises is a constraint nobody has verified.
"""

from __future__ import annotations

import unittest

from app import errors
from conftest import (Phase3BCase, enroll, make_roster_entry,
                      roster_id_for_ref)

DEVICE_ONE = "tst-dup-000000000000000001"
DEVICE_TWO = "tst-dup-000000000000000002"


class TestDuplicateEnrollment(Phase3BCase):
    def setUp(self) -> None:
        super().setUp()
        self.second = make_roster_entry(self.conn, self.teacher["id"],
                                        self.klass["id"], "Student Two")
        self.second_pin = self.second.pop("pin")
        self.second_ref = self.second["roster_ref"]

    # -- the same installation twice -------------------------------------------
    def test_the_same_device_enrolling_twice_is_idempotent(self) -> None:
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_ONE)
        again = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_ONE)
        self.assertEqual(first["student_id"], again["student_id"])
        self.assertEqual(self.count_rows("students"), 1)
        self.assertEqual(self.count_rows("devices"), 1)

    def test_a_second_installation_cannot_take_over_a_roster_entry(self) -> None:
        enroll(self.conn, class_code=self.class_code,
               roster_ref=self.roster_ref, pin=self.pin,
               device_uid=DEVICE_ONE)
        # Even with the CORRECT PIN, a different installation is refused: an
        # official assessment record must never silently move to a new device.
        with self.assertRaises(errors.ApiError) as ctx:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref=self.roster_ref, pin=self.pin,
                   device_uid=DEVICE_TWO)
        self.assertEqual(ctx.exception.code, errors.ENROLLMENT_REFUSED)
        self.assertIsNone(self._device_owner(DEVICE_TWO))

    def test_a_second_roster_entry_is_a_second_student(self) -> None:
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_ONE)
        second = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.second_ref, pin=self.second_pin,
                        device_uid=DEVICE_TWO)
        self.assertNotEqual(first["student_id"], second["student_id"])
        self.assertEqual(self.count_rows("students"), 2)

    # -- after a teacher releases the binding ------------------------------------
    def test_a_released_entry_can_be_taken_by_a_fresh_installation(self) -> None:
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_ONE)
        self._release()
        second = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=self.pin,
                        device_uid=DEVICE_TWO)
        # The SAME student record, so the learner's earlier work stays theirs.
        self.assertEqual(first["student_id"], second["student_id"])
        self.assertEqual(self.count_rows("students"), 1)
        self.assertEqual(self.count_rows("devices"), 2)
        # And only one of them is live.
        live = self.conn.execute(
            "SELECT COUNT(*) AS n FROM devices WHERE is_active = 1"
        ).fetchone()["n"]
        self.assertEqual(live, 1)

    def test_releaving_an_already_unlinked_entry_is_a_no_op(self) -> None:
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_ONE)
        self._release()
        again = self._release()
        self.assertEqual(again["released"], 0)
        self.assertEqual(self._device_owner(DEVICE_ONE), first["student_id"])

    def test_deleting_a_roster_entry_keeps_the_student(self) -> None:
        linked = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=self.pin,
                        device_uid=DEVICE_ONE)
        self._directory().delete_roster_entry(self.teacher["id"],
                                             self.klass["id"],
                                             self._roster_id())
        # The student record survives, detached from the roster.
        self.assertIsNotNone(self._student(linked["student_id"]))
        self.assertEqual(self.count_rows("students"), 1)

    def test_a_deleted_roster_entry_cannot_enroll_again(self) -> None:
        enroll(self.conn, class_code=self.class_code,
               roster_ref=self.roster_ref, pin=self.pin,
               device_uid=DEVICE_ONE)
        self._directory().delete_roster_entry(self.teacher["id"],
                                             self.klass["id"],
                                             self._roster_id())
        # The entry is gone, so there is nothing to enroll into.
        with self.assertRaises(errors.ApiError) as ctx:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref=self.roster_ref, pin=self.pin,
                   device_uid=DEVICE_ONE)
        self.assertEqual(ctx.exception.code, errors.ENROLLMENT_REFUSED)

    # -- helpers -------------------------------------------------------------------
    def _release(self) -> dict:
        from conftest import Directory
        return Directory(self.conn).release_device(
            self.teacher["id"], self.klass["id"], self._roster_id())

    def _directory(self):
        from conftest import Directory
        return Directory(self.conn)

    def _roster_id(self) -> int:
        return roster_id_for_ref(self.conn, self.teacher["id"],
                                  self.klass["id"], self.roster_ref)

    def _device_owner(self, device_uid: str):
        from conftest import Directory
        found = Directory(self.conn).student_for_device(device_uid)
        return None if found is None else found["student_id"]

    def _student(self, student_id: int):
        row = self.conn.execute(
            "SELECT id FROM students WHERE id = ?", (student_id,)).fetchone()
        return dict(row) if row else None


if __name__ == "__main__":
    unittest.main()
