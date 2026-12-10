"""Phase 3B test 46: open (class-free) student registration.

Mirrors the Cloudflare contract for `POST /v1/students/register` and
`POST /v1/attempts:record` (see cloudflare/test/22-open-registration.test.js):

  - a learner registers with a persistent profile_id, display name,
    grade/section and device_uid - no class code, no PIN, no teacher action;
  - same-device re-registration is idempotent by profile_id and ROTATES the
    credential (the old one stops working immediately, the new one records);
  - a device bound to a different student refuses BEFORE mutating the
    existing profile (403 ENROLLMENT_DEVICE_BOUND, name unchanged in DB);
  - a NEW device for an existing profile supersedes the old device;
  - missing / over-long identifiers are rejected (422 MISSING_FIELD);
  - open students appear in the dashboard directory/results and their
    profile answers with real grade/section (not None);
  - disabling a teacher kills their existing sessions immediately (401).
"""

from __future__ import annotations

import unittest

from app import errors
from app.directory import Directory
from app import directory as directory_mod
from conftest import HttpCase, TEACHER_EMAIL, answers_all


class TestOpenRegistration(HttpCase):
    """Open registration + attempts:record, over HTTP on a real socket."""

    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self._seq = 0

    # -- helpers ---------------------------------------------------------------

    def _profile(self, **overrides) -> dict:
        self._seq += 1
        profile = {
            "profile_id": "p-open-46-%04d" % self._seq,
            "display_name": "Open Student %d" % self._seq,
            "grade": "9",
            "section": "Mango",
            "device_uid": "dev-open-46-%04d" % self._seq,
            "app_version": "1.1-test",
        }
        profile.update(overrides)
        return profile

    def _register(self, profile: dict):
        return self.request("POST", "/v1/students/register", profile)

    def _attempt(self, attempt_id: str, *, claims=None) -> dict:
        entry = {
            "attempt_id": attempt_id,
            "session": 1,
            "law_id": "first",
            "answers": answers_all(self.questions),
            "client_taken_at_ms": 1760000000000,
            "app_version": "1.1-test",
            "practice_mode": False,
        }
        if claims is not None:
            entry["claims"] = claims
        return entry

    def _record(self, credential: str, attempt_id: str, **kwargs):
        return self.request(
            "POST", "/v1/attempts:record",
            {"attempt": self._attempt(attempt_id, **kwargs)},
            headers={"X-Device-Credential": credential})

    # -- registration -----------------------------------------------------------

    def test_register_happy_path_issues_open_student_and_credential(self) -> None:
        profile = self._profile(display_name="Juan Dela Cruz")
        status, body = self._register(profile)
        self.assertEqual(status, 200, body)
        self.assertIsInstance(body["student_id"], int)
        self.assertEqual(body["profile_id"], profile["profile_id"])
        self.assertEqual(body["registration_source"], "open")
        self.assertEqual(body["display_name"], "Juan Dela Cruz")
        self.assertEqual(body["grade"], "9")
        self.assertEqual(body["section"], "Mango")
        self.assertTrue(body["credential"])
        self.assertTrue(body["student_uid"])
        self.assertTrue(body["created_at"])

        row = self.conn.execute(
            "SELECT roster_id, profile_id, registration_source, grade, section"
            " FROM students WHERE id = ?", (body["student_id"],)).fetchone()
        self.assertIsNotNone(row)
        self.assertIsNone(row["roster_id"])
        self.assertEqual(row["profile_id"], profile["profile_id"])
        self.assertEqual(row["registration_source"], "open")

    def test_directory_service_registers_directly(self) -> None:
        result = Directory(self.conn).open_register(
            profile_id="p-open-46-direct",
            display_name="Direct Student",
            grade="9",
            section="Mango",
            device_uid="dev-open-46-direct",
            app_version="1.1-test",
            now_iso=directory_mod.now())
        self.assertEqual(result["registration_source"], "open")
        self.assertTrue(result["credential"])
        status, body = self._record(result["credential"], "tst-open46-direct-1")
        self.assertEqual(status, 200, body)
        self.assertEqual(body["stored"], 1)

    def test_missing_and_overlong_profile_id_are_rejected(self) -> None:
        missing = self._register(self._profile(profile_id=""))
        self.assertEqual(missing[0], 422, missing)
        self.assertEqual(self.error_code(missing), errors.MISSING_FIELD)

        overlong = self._register(self._profile(profile_id="p" * 129))
        self.assertEqual(overlong[0], 422, overlong)
        self.assertEqual(self.error_code(overlong), errors.MISSING_FIELD)

        long_device = self._register(self._profile(device_uid="d" * 65))
        self.assertEqual(long_device[0], 422, long_device)
        self.assertEqual(self.error_code(long_device), errors.MISSING_FIELD)

    # -- credential rotation / supersede -----------------------------------------

    def test_same_device_reregister_rotates_credential_and_records(self) -> None:
        profile = self._profile()
        first_status, first = self._register(profile)
        self.assertEqual(first_status, 200, first)
        second_status, second = self._register(profile)
        self.assertEqual(second_status, 200, second)
        self.assertEqual(second["student_id"], first["student_id"])
        self.assertNotEqual(second["credential"], first["credential"])

        stale = self._record(first["credential"], "tst-open46-rot-stale")
        self.assertEqual(stale[0], 401, stale)
        self.assertEqual(self.error_code(stale), errors.ENROLLMENT_REQUIRED)

        fresh = self._record(second["credential"], "tst-open46-rot-fresh")
        self.assertEqual(fresh[0], 200, fresh)
        self.assertEqual(fresh[1]["stored"], 1)
        self.assertEqual(fresh[1]["results"][0]["status"], "stored")

        row = self.conn.execute(
            "SELECT student_id, session_no, pct, correct_count, total_count"
            " FROM official_attempts WHERE attempt_id = ?",
            ("tst-open46-rot-fresh",)).fetchone()
        self.assertIsNotNone(row)
        self.assertEqual(int(row["student_id"]), int(first["student_id"]))
        self.assertEqual(int(row["session_no"]), 1)
        self.assertEqual(int(row["pct"]), 100)
        self.assertEqual(int(row["correct_count"]), int(row["total_count"]))

    def test_record_retry_is_a_duplicate_not_a_second_row(self) -> None:
        _, registered = self._register(self._profile())
        credential = registered["credential"]
        first = self._record(credential, "tst-open46-retry")
        self.assertEqual(first[0], 200, first)
        self.assertEqual(first[1]["stored"], 1)

        again = self._record(credential, "tst-open46-retry")
        self.assertEqual(again[0], 200, again)
        self.assertEqual(again[1]["duplicates"], 1)
        self.assertEqual(again[1]["results"][0]["status"], "duplicate")

        count = self.conn.execute(
            "SELECT COUNT(*) AS n FROM official_attempts").fetchone()["n"]
        self.assertEqual(int(count), 1)

    def test_tampered_claims_are_rejected_on_record(self) -> None:
        _, registered = self._register(self._profile())
        status, body = self._record(
            registered["credential"], "tst-open46-tampered",
            claims={"correct": 0, "total": 10, "pct": 0, "perfect": 0})
        self.assertEqual(status, 422, body)
        self.assertEqual(body["results"][0]["status"], "rejected")
        self.assertEqual(body["results"][0]["code"], errors.CLAIMS_DISAGREE)
        count = self.conn.execute(
            "SELECT COUNT(*) AS n FROM official_attempts").fetchone()["n"]
        self.assertEqual(int(count), 0)

    def test_new_device_supersedes_the_old_one(self) -> None:
        profile = self._profile()
        _, first = self._register(profile)
        self.assertEqual(first["registration_source"], "open")

        replacement = dict(profile, device_uid=profile["device_uid"] + "-new")
        status, second = self._register(replacement)
        self.assertEqual(status, 200, second)
        self.assertEqual(second["student_id"], first["student_id"])

        stale = self._record(first["credential"], "tst-open46-sup-stale")
        self.assertEqual(stale[0], 401, stale)
        self.assertEqual(self.error_code(stale), errors.ENROLLMENT_REQUIRED)

        fresh = self._record(second["credential"], "tst-open46-sup-fresh")
        self.assertEqual(fresh[0], 200, fresh)
        self.assertEqual(fresh[1]["stored"], 1)

    # -- device-bound conflict -----------------------------------------------------

    def test_device_bound_elsewhere_refuses_without_mutating_profile(self) -> None:
        a = self._profile(display_name="Original Name")
        b = self._profile(display_name="Other Student")
        self.assertEqual(self._register(a)[0], 200)
        self.assertEqual(self._register(b)[0], 200)

        conflict = self._register(dict(
            a, display_name="Mutated Name", grade="10",
            device_uid=b["device_uid"]))
        self.assertEqual(conflict[0], 403, conflict)
        self.assertEqual(self.error_code(conflict),
                         "ENROLLMENT_DEVICE_BOUND")

        row = self.conn.execute(
            "SELECT display_name, grade FROM students WHERE profile_id = ?",
            (a["profile_id"],)).fetchone()
        self.assertEqual(row["display_name"], "Original Name")
        self.assertEqual(row["grade"], "9")

    # -- dashboard visibility -------------------------------------------------------

    def test_directory_and_profile_show_the_open_student(self) -> None:
        profile = self._profile(display_name="Juan Dela Cruz")
        status, registered = self._register(profile)
        self.assertEqual(status, 200, registered)
        recorded = self._record(registered["credential"], "tst-open46-dash-1")
        self.assertEqual(recorded[0], 200, recorded)

        status, body = self.request("GET", "/v1/dashboard/students",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        rows = [r for r in body["students"]
                if int(r["student_id"]) == int(registered["student_id"])]
        self.assertEqual(len(rows), 1, body)
        row = rows[0]
        self.assertEqual(row["student_name"], "Juan Dela Cruz")
        self.assertEqual(row["student_grade"], "9")
        self.assertEqual(row["student_section"], "Mango")
        self.assertTrue(row["registration_date"])
        self.assertEqual(row["class_name"], "Open Registration")
        self.assertIsNone(row["class_id"])
        self.assertEqual(row["enrollment_status"], "enrolled")
        self.assertEqual(int(row["attempts"]), 1)

        status, body = self.request(
            "GET", "/v1/dashboard/students/%d" % registered["student_id"],
            token=self.token)
        self.assertEqual(status, 200, body)
        student = body["student"]
        self.assertEqual(student["student_grade"], "9")
        self.assertEqual(student["student_section"], "Mango")
        self.assertEqual(student["class_name"], "Open Registration")
        self.assertIsNone(student["class_id"])
        self.assertIsNone(student["join_code"])
        self.assertEqual(student["attempts_count"], 1)

        status, body = self.request("GET", "/v1/dashboard/results",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        open_results = [r for r in body["results"]
                        if int(r["student_id"]) == int(registered["student_id"])]
        self.assertEqual(len(open_results), 1, body)
        self.assertEqual(open_results[0]["class_name"], "Open Registration")
        self.assertIsNone(open_results[0]["class_id"])
        self.assertEqual(open_results[0]["student_grade"], "9")
        self.assertTrue(open_results[0]["registration_date"])

        # The home summary counts the open student too (this teacher owns no
        # class at all, which used to short-circuit to zeroes).
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        summary = body["summary"]
        self.assertEqual(summary["students"], 1)
        self.assertEqual(summary["results"], 1)
        self.assertEqual(len(summary["recent"]), 1)
        self.assertEqual(summary["recent"][0]["class_name"], "Open Registration")

    # -- disabled teacher -------------------------------------------------------------

    def test_disabling_a_teacher_refuses_their_existing_session(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        self.assertEqual(status, 200, body)

        teacher = self.conn.execute(
            "SELECT id FROM teachers WHERE email = ?", (TEACHER_EMAIL,)).fetchone()
        self.assertIsNotNone(teacher)
        self.conn.execute(
            "UPDATE teachers SET is_disabled = 1 WHERE id = ?", (teacher["id"],))

        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        self.assertEqual(status, 401, body)
        self.assertEqual(self.error_code((status, body)),
                         errors.NOT_AUTHENTICATED)


if __name__ == "__main__":  # pragma: no cover - manual entry point
    unittest.main()
