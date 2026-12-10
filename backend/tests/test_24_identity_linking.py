"""Phase 3B test 24: identity linking and attempt attribution.

The question this suite answers: **does an enrolled installation get its attempts
attributed to the right roster record, and only to the right one?**

Three rules are asserted, and each has its own failure mode:

  1. `student_id` is resolved from the device binding, never from the request.
     A client cannot choose who an attempt belongs to.
  2. A bound installation may only report its OWN device, so it cannot write
     attempts as somebody else's installation.
  3. Phase 3A behaviour is untouched: an attempt with no device credential has
     no roster link, ever.

The last one matters most for compatibility. Phase 3A's checks exercise the
attempt path with no credential and still pass, which is the regression guard for
"Phase 3B did not change what Phase 3A recorded".
"""

from __future__ import annotations

import unittest

from app import errors
from conftest import (DEV_UID, Phase3BCase, answers_all, enroll, entry,
                      load_synthetic, make_roster_entry, roster_id_for_ref)

V = "tst-identity"

DEVICE_LINKED = "tst-device-linked-0000000001"
DEVICE_FOREIGN = "tst-device-foreign-0000000002"


class TestIdentityLinking(Phase3BCase):
    def setUp(self) -> None:
        super().setUp()
        self.questions = load_synthetic(self.conn, "bank_ok.json", V)
        self.correct = [
            {"qid": q["qid"], "choice": int(q["correct"])} for q in self.questions
        ]
        self.claims = {"correct": 10, "total": 10, "pct": 100, "perfect": 1}
        # A second roster entry, so "somebody else's record" is reachable.
        second = make_roster_entry(self.conn, self.teacher["id"],
                                   self.klass["id"], "Student Two")
        self.second_pin = second.pop("pin")
        self.second_ref = second["roster_ref"]

    # -- helpers ---------------------------------------------------------------
    def _link(self, device_uid: str, roster_ref: str, pin: str) -> dict:
        return enroll(self.conn, class_code=self.class_code,
                      roster_ref=roster_ref, pin=pin,
                      device_uid=device_uid, app_version="1.1")

    def _attempt_entry(self, attempt_id: str, *,
                       device_uid: str | None = None) -> dict:
        base = entry(attempt_id=attempt_id, answers=self.correct,
                     claims=self.claims)
        if device_uid is not None:
            base["device_uid"] = device_uid
        return base

    def _row(self, attempt_id: str) -> dict:
        row = self.conn.execute(
            "SELECT student_id, student_uid, device_uid FROM official_attempts"
            " WHERE attempt_id = ?", (attempt_id,)).fetchone()
        return dict(row) if row else {}

    # -- Phase 3A compatibility ----------------------------------------------
    def test_an_attempt_without_a_device_has_no_roster_link(self) -> None:
        result = conftest_submit(self, self._attempt_entry("tst-il-001"))
        self.assertEqual(result["status"], "stored")
        # Exactly the Phase 3A behaviour, unchanged by Phase 3B.
        self.assertIsNone(self._row("tst-il-001")["student_id"])

    def test_the_phase3a_attempt_fields_are_unchanged(self) -> None:
        self._submit(self._attempt_entry("tst-il-001"))
        row = self.conn.execute(
            "SELECT student_uid, law_id, session_no, correct_count, total_count,"
            " pct, perfect, app_version FROM official_attempts"
            " WHERE attempt_id = ?", ("tst-il-001",)).fetchone()
        self.assertEqual(row["student_uid"], DEV_UID)
        self.assertEqual(row["law_id"], "first")
        self.assertEqual(row["session_no"], 1)
        self.assertEqual(row["correct_count"], 10)
        self.assertEqual(row["pct"], 100)
        self.assertEqual(row["perfect"], 1)
        self.assertEqual(row["app_version"], "1.1")

    def test_a_bound_device_cannot_report_as_a_different_device(self) -> None:
        # A credential bound to one installation names another device, and is
        # refused for it. This is the rule that stops a bound phone from writing
        # attempts attributed to somebody else's installation.
        linked = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        result = self._submit(self._attempt_entry("tst-il-002",
                                                  device_uid=DEVICE_FOREIGN),
                              credential=linked["credential"])
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], errors.IDENTITY_MISMATCH)
        self.assertEqual(
            self.conn.execute(
                "SELECT COUNT(*) AS n FROM official_attempts"
                " WHERE attempt_id = 'tst-il-002'").fetchone()["n"], 0)

    def test_a_released_device_cannot_attribute_an_attempt(self) -> None:
        # After the teacher releases, the credential no longer authorises
        # anything. The release is a deliberate, teacher-visible action, so
        # something that happened before it must never be quietly rewritten.
        from conftest import Directory
        linked = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        self._directory().release_device(
            self.teacher["id"], self.klass["id"], self._roster_id())
        with self.assertRaises(errors.ApiError) as ctx:
            self._submit(self._attempt_entry("tst-il-003",
                                              device_uid=DEVICE_LINKED),
                         credential=linked["credential"])
        self.assertEqual(ctx.exception.code, errors.DEVICE_NOT_BOUND)

    # -- attribution -----------------------------------------------------------
    def test_an_enrolled_device_has_its_attempt_attributed(self) -> None:
        linked = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        result = self._submit(self._attempt_entry("tst-il-003",
                                                  device_uid=DEVICE_LINKED),
                              credential=linked["credential"])
        self.assertEqual(result["status"], "stored")
        row = self._row("tst-il-003")
        self.assertEqual(row["student_id"], linked["student_id"])
        self.assertEqual(row["device_uid"], DEVICE_LINKED)

    def test_two_devices_attribute_to_two_different_students(self) -> None:
        first = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        second = self._link(DEVICE_FOREIGN, self.second_ref, self.second_pin)
        self.assertNotEqual(first["student_id"], second["student_id"])
        self._submit(self._attempt_entry("tst-il-004",
                                          device_uid=DEVICE_LINKED),
                     credential=first["credential"])
        self._submit(self._attempt_entry("tst-il-005",
                                          device_uid=DEVICE_FOREIGN),
                     credential=second["credential"])
        self.assertEqual(self._row("tst-il-004")["student_id"],
                         first["student_id"])
        self.assertEqual(self._row("tst-il-005")["student_id"],
                         second["student_id"])

    def test_a_bound_device_cannot_name_a_different_device(self) -> None:
        linked = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        result = self._submit(
            self._attempt_entry("tst-il-006", device_uid=DEVICE_FOREIGN),
            credential=linked["credential"])
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["code"], errors.IDENTITY_MISMATCH)
        self.assertIsNone(self._row("tst-il-006").get("student_id"))

    def test_an_unknown_device_credential_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            self._submit(self._attempt_entry("tst-il-007",
                                              device_uid=DEVICE_LINKED),
                         credential="not-a-real-credential")
        self.assertEqual(ctx.exception.code, errors.DEVICE_NOT_BOUND)

    def test_a_released_credential_cannot_attribute(self) -> None:
        from conftest import Directory
        linked = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        self._directory().release_device(
            self.teacher["id"], self.klass["id"], self._roster_id())
        with self.assertRaises(errors.ApiError) as ctx:
            self._submit(self._attempt_entry("tst-il-008",
                                              device_uid=DEVICE_LINKED),
                         credential=linked["credential"])
        self.assertEqual(ctx.exception.code, errors.DEVICE_NOT_BOUND)

    def test_a_mixed_batch_stores_the_good_and_refuses_the_bad(self) -> None:
        # The Phase 3A batch contract, still: one bad record is not allowed to
        # take a good one down with it. The second entry presents a credential
        # bound to a different installation and names this one - the mismatch.
        self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        good = self._submit(self._attempt_entry("tst-il-011"))
        bad = self._submit(self._attempt_entry("tst-il-012",
                                               device_uid=DEVICE_LINKED),
                           credential=self._second_credential())
        self.assertEqual(good["status"], "stored")
        self.assertEqual(bad["status"], "rejected")
        self.assertEqual(bad["code"], errors.IDENTITY_MISMATCH)

    # -- history is never rewritten --------------------------------------------------
    def test_a_released_binding_does_not_rewrite_history(self) -> None:
        from conftest import Directory
        first = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        self._submit(self._attempt_entry("tst-il-009",
                                          device_uid=DEVICE_LINKED),
                     credential=first["credential"])
        # The teacher releases, and a fresh install enrolls to the SAME student.
        self._directory().release_device(
            self.teacher["id"], self.klass["id"], self._roster_id())
        second = self._link("tst-device-relinked-000003",
                             self.roster_ref, self.pin)
        self.assertEqual(first["student_id"], second["student_id"])
        # The earlier attempt is still attributed to the same student.
        self.assertEqual(self._row("tst-il-009")["student_id"],
                         first["student_id"])
        self.assertEqual(self.count_rows("official_attempts"), 1)

    def test_a_second_roster_entry_does_not_merge_students(self) -> None:
        first = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        second = self._link(DEVICE_FOREIGN, self.second_ref, self.second_pin)
        self.assertNotEqual(first["student_id"], second["student_id"])
        self.assertEqual(self.count_rows("students"), 2)

    def test_relinking_the_same_device_keeps_one_student(self) -> None:
        first = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        again = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        self.assertEqual(first["student_id"], again["student_id"])
        self.assertEqual(self.count_rows("students"), 1)
        self.assertEqual(self.count_rows("devices"), 1)

    def test_a_retry_from_a_bound_device_is_still_a_duplicate(self) -> None:
        # Phase 3A's idempotency must survive the attribution path: the same
        # attempt id from the same device is a duplicate, never a second row.
        linked = self._link(DEVICE_LINKED, self.roster_ref, self.pin)
        one = self._submit(self._attempt_entry("tst-il-010",
                                                device_uid=DEVICE_LINKED),
                           credential=linked["credential"])
        two = self._submit(self._attempt_entry("tst-il-010",
                                                device_uid=DEVICE_LINKED),
                           credential=linked["credential"])
        self.assertEqual(one["status"], "stored")
        self.assertEqual(two["status"], "duplicate")
        self.assertEqual(self.count_rows("official_attempts"), 1)

    # -- local imports ------------------------------------------------------------
    def _submit(self, entry_dict, **kw):
        from conftest import submit
        return submit(self.conn, entry_dict, **kw)

    def _second_credential(self) -> str:
        """A credential bound to the second roster entry's device."""
        return self._link(DEVICE_FOREIGN, self.second_ref,
                          self.second_pin)["credential"]

    def _directory(self):
        from conftest import Directory
        return Directory(self.conn)

    def _roster_id(self) -> int:
        return roster_id_for_ref(self.conn, self.teacher["id"],
                                  self.klass["id"], self.roster_ref)


def conftest_submit(case, entry_dict, **kw):
    from conftest import submit
    return submit(case.conn, entry_dict, **kw)


if __name__ == "__main__":
    unittest.main()
