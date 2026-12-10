"""Phase 3B tests 21-23: enrollment, incorrect PINs, and repeated attempts.

This is the safety-critical suite of Phase 3B. The property under test is:

**An enrollment credential cannot silently attach an installation to another
student's roster record.**

Everything else here exists to make that property real rather than aspirational.
Four things have to hold at once:

  1. A live device already holding a roster entry REFUSES a different one, and
     leaves the existing binding exactly as it found it.
  2. Every failure returns the same code, so the roster cannot be walked by
     error message.
  3. A wrong PIN is throttled, so guessing is not free.
  4. Re-enrolling with the SAME device is idempotent, because that is an app
     restart and not a takeover.
"""

from __future__ import annotations

import unittest

from app import config, errors
from conftest import Phase3BCase, enroll

DEVICE_A = "tst-device-aaaaaaaaaaaaaaaa01"
DEVICE_B = "tst-device-bbbbbbbbbbbbbbbb02"
PIN_DEVICE = "tst-device-0000000000000001"


def _entry(conn, teacher_id: int, class_id: int,
           display_name: str) -> dict:
    from conftest import make_roster_entry
    return make_roster_entry(conn, teacher_id, class_id, display_name)


class TestEnrollment(Phase3BCase):
    # -- the happy path -------------------------------------------------------
    def test_valid_credentials_bind_an_installation(self) -> None:
        linked = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=self.pin,
                        device_uid=DEVICE_A)
        self.assertTrue(linked["student_id"] > 0)
        self.assertTrue(linked["credential"])
        self.assertEqual(linked["class_code"], self.class_code)

    def test_a_student_is_created_from_the_roster_entry(self) -> None:
        enroll(self.conn, class_code=self.class_code, roster_ref=self.roster_ref,
               pin=self.pin, device_uid=DEVICE_A)
        self.assertEqual(self.count_rows("students"), 1)
        self.assertEqual(self.count_rows("devices"), 1)

    def test_the_teacher_visible_name_comes_from_the_roster(self) -> None:
        linked = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=self.pin,
                        device_uid=DEVICE_A)
        student = self.conn.execute(
            "SELECT display_name FROM students WHERE id = ?",
            (linked["student_id"],)).fetchone()
        self.assertEqual(student["display_name"], self.roster["display_name"])

    def test_the_same_device_re_enrolling_is_idempotent(self) -> None:
        # An app restart, not a takeover. The same student, no second row.
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_A)
        second = enroll(self.conn, class_code=self.class_code,
                         roster_ref=self.roster_ref, pin=self.pin,
                         device_uid=DEVICE_A)
        self.assertEqual(first["student_id"], second["student_id"])
        self.assertEqual(self.count_rows("students"), 1)
        self.assertEqual(self.count_rows("devices"), 1)

    # -- the safety property ----------------------------------------------------
    def test_a_live_device_blocks_a_different_one(self) -> None:
        enroll(self.conn, class_code=self.class_code, roster_ref=self.roster_ref,
               pin=self.pin, device_uid=DEVICE_A)
        # A second installation, even with the CORRECT PIN, is refused.
        with self.assertRaises(errors.ApiError) as ctx:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref=self.roster_ref, pin=self.pin,
                   device_uid=DEVICE_B)
        self.assertEqual(ctx.exception.code, errors.ENROLLMENT_REFUSED)

    def test_the_existing_binding_survives_the_refusal(self) -> None:
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_A)
        try:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref=self.roster_ref, pin=self.pin,
                   device_uid=DEVICE_B)
        except errors.ApiError:
            pass
        # The original installation is still bound to the original student.
        still = self._student_for_device(DEVICE_A)
        self.assertIsNotNone(still)
        self.assertEqual(still["id"], first["student_id"])
        self.assertIsNone(self._student_for_device(DEVICE_B))
        # And nothing was added.
        self.assertEqual(self.count_rows("devices"), 1)
        self.assertEqual(self.count_rows("students"), 1)

    def test_a_teacher_release_then_a_new_device_is_possible(self) -> None:
        # The documented recovery: the teacher releases, and only then a fresh
        # install - which no longer has its old credential - can enroll.
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_A)
        released = self._release()
        self.assertEqual(released["released"], 1)

        second = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=self.pin,
                        device_uid=DEVICE_B)
        # The SAME student record, so the learner's earlier work is still theirs.
        self.assertEqual(second["student_id"], first["student_id"])
        self.assertEqual(self.count_rows("devices"), 2)
        # Exactly one of them is live.
        live = self.conn.execute(
            "SELECT COUNT(*) AS n FROM devices WHERE is_active = 1").fetchone()["n"]
        self.assertEqual(live, 1)

    def test_releasing_does_not_delete_the_student(self) -> None:
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_A)
        self._release()
        self.assertIsNotNone(self._student_for_device(DEVICE_A))
        self.assertEqual(self.count_rows("students"), 1)
        self.assertEqual(first["student_id"],
                         int(self._student_for_device(DEVICE_A)["id"]))

    # -- what a caller may not learn ----------------------------------------------
    def test_a_wrong_pin_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref=self.roster_ref, pin="0000000000",
                   device_uid=DEVICE_A)
        self.assertEqual(ctx.exception.code, errors.ENROLLMENT_REFUSED)

    def test_an_unknown_roster_reference_is_refused_the_same_way(self) -> None:
        try:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref="R-9999", pin=self.pin, device_uid=DEVICE_A)
        except errors.ApiError as exc:
            self.assertEqual(exc.code, errors.ENROLLMENT_REFUSED)
        self.assertIsNone(self._student_for_device(DEVICE_A))

    def test_an_unknown_class_code_is_refused_the_same_way(self) -> None:
        try:
            enroll(self.conn, class_code="CLS-ZZZZZZ",
                   roster_ref=self.roster_ref, pin=self.pin,
                   device_uid=DEVICE_A)
        except errors.ApiError as exc:
            self.assertEqual(exc.code, errors.ENROLLMENT_REFUSED)
        self.assertIsNone(self._student_for_device(DEVICE_A))

    def test_every_failure_mode_is_indistinguishable(self) -> None:
        seen = set()
        cases = (
            {"class_code": self.class_code, "roster_ref": self.roster_ref,
             "pin": "0000000000", "device_uid": DEVICE_A},
            {"class_code": self.class_code, "roster_ref": "R-9999",
             "pin": self.pin, "device_uid": DEVICE_A},
            {"class_code": "CLS-ZZZZZZ", "roster_ref": self.roster_ref,
             "pin": self.pin, "device_uid": DEVICE_A},
            {"class_code": "", "roster_ref": self.roster_ref,
             "pin": self.pin, "device_uid": DEVICE_A},
        )
        for case in cases:
            try:
                enroll(self.conn, device_uid=case.pop("device_uid"), **case)
                seen.add(("no-error",))
            except errors.ApiError as exc:
                seen.add((exc.code, exc.detail))
        self.assertEqual(len(seen), 1, "failures must be indistinguishable: %s" % seen)

    def test_a_closed_class_refuses_enrollment(self) -> None:
        from conftest import Directory
        Directory(self.conn).update_class(self.teacher["id"], self.klass["id"],
                                         enrollment_status="closed")
        with self.assertRaises(errors.ApiError) as ctx:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref=self.roster_ref, pin=self.pin,
                   device_uid=DEVICE_A)
        self.assertEqual(ctx.exception.code, errors.ENROLLMENT_REFUSED)

    def test_a_refusal_creates_nothing(self) -> None:
        for pin in ("0000000000", "1111111111"):
            try:
                enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=pin,
                       device_uid=DEVICE_A)
            except errors.ApiError:
                pass
        self.assertEqual(self.count_rows("students"), 0)
        self.assertEqual(self.count_rows("devices"), 0)

    # -- throttling ------------------------------------------------------------------
    def test_repeated_wrong_pins_block_the_entry(self) -> None:
        for _ in range(config.LINK_LOCKOUT_ATTEMPTS):
            try:
                enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin="0000000000",
                       device_uid=DEVICE_A)
            except errors.ApiError:
                pass
        # Now even the CORRECT PIN is refused: the entry is blocked.
        with self.assertRaises(errors.ApiError) as ctx:
            enroll(self.conn, class_code=self.class_code,
                   roster_ref=self.roster_ref, pin=self.pin,
                   device_uid=DEVICE_A)
        self.assertEqual(ctx.exception.code, errors.ENROLLMENT_REFUSED)

    def test_a_blocked_entry_does_not_bind_a_device(self) -> None:
        for _ in range(config.LINK_LOCKOUT_ATTEMPTS + 2):
            try:
                enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin="0000000000",
                       device_uid=DEVICE_A)
            except errors.ApiError:
                pass
        self.assertIsNone(self._student_for_device(DEVICE_A))

    def test_reissuing_the_pin_unblocks_the_entry(self) -> None:
        from conftest import Directory
        for _ in range(config.LINK_LOCKOUT_ATTEMPTS):
            try:
                enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin="0000000000",
                       device_uid=DEVICE_A)
            except errors.ApiError:
                pass
        fresh = Directory(self.conn).reissue_pin(
            self.teacher["id"], self.klass["id"], self._roster_id())
        linked = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=fresh["pin"],
                        device_uid=DEVICE_A)
        self.assertTrue(linked["student_id"] > 0)

    def test_throttling_does_not_apply_to_an_unknown_entry(self) -> None:
        # There is no roster entry to block, so nothing to DoS. The cost lands on
        # the server, not on a real learner's PIN.
        for _ in range(config.LINK_LOCKOUT_ATTEMPTS + 1):
            try:
                enroll(self.conn, class_code=self.class_code,
                       roster_ref="R-9999", pin=self.pin, device_uid=DEVICE_A)
            except errors.ApiError:
                pass
        self.assertEqual(self.count_rows("roster_entries"), 1)
        # The real entry still works afterwards.
        linked = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=self.pin,
                        device_uid=DEVICE_A)
        self.assertTrue(linked["student_id"] > 0)

    # -- duplicate enrollment -----------------------------------------------------------
    def test_two_different_roster_entries_stay_two_students(self) -> None:
        # The one case where a device move is legitimate: a different roster
        # entry is a different learner, and must not collapse into one.
        second = _entry(self.conn, self.teacher["id"], self.klass["id"],
                        "Student Two")
        pin_b = second.pop("pin")
        first = enroll(self.conn, class_code=self.class_code,
                       roster_ref=self.roster_ref, pin=self.pin,
                       device_uid=DEVICE_A)
        other = enroll(self.conn, class_code=self.class_code,
                       roster_ref=second["roster_ref"], pin=pin_b,
                       device_uid=DEVICE_B)
        self.assertNotEqual(first["student_id"], other["student_id"])
        self.assertEqual(self.count_rows("students"), 2)

    # -- a duplicate PIN entry? ------------------------------------------------------
    def test_the_credential_is_bound_to_the_student(self) -> None:
        from conftest import Directory
        linked = enroll(self.conn, class_code=self.class_code,
                        roster_ref=self.roster_ref, pin=self.pin,
                        device_uid=DEVICE_A)
        resolved = Directory(self.conn).student_for_credential(
            linked["credential"])
        self.assertIsNotNone(resolved)
        self.assertEqual(resolved["student_id"], linked["student_id"])
        self.assertEqual(resolved["device_uid"], DEVICE_A)

    def test_an_unknown_credential_binds_nothing(self) -> None:
        from conftest import Directory
        self.assertIsNone(Directory(self.conn).student_for_credential("nope"))

    # -- helpers -------------------------------------------------------------------------
    def _student_for_device(self, device_uid: str):
        from conftest import Directory
        return Directory(self.conn).student_for_device(device_uid)

    def _roster_id(self) -> int:
        from conftest import Directory
        rows = Directory(self.conn).list_roster(self.teacher["id"],
                                               self.klass["id"])
        return int(rows[0]["id"])

    def _release(self) -> dict:
        from conftest import Directory
        return Directory(self.conn).release_device(
            self.teacher["id"], self.klass["id"], self._roster_id())


if __name__ == "__main__":
    unittest.main()
