"""Phase 3B test 44: the student directory and the student profile.

The dashboard is a STUDENT PERFORMANCE system, so the two reads it is built
on are:

  1. the DIRECTORY: every learner this teacher owns, with the numbers a
     teacher monitors - how many assessments they have done, their latest
     score, their average, and when they last did one;
  2. the PROFILE: one learner, in full - their identity, their summary, and
     their whole official assessment history.

Three things are checked here beyond the numbers:

  - the directory and the profile are scoped by the OWNERSHIP CHAIN, so one
    teacher cannot read another's learners by naming an id;
  - neither carries anything about how a device authenticates: no student
    uid, no device uid, no PIN, no credential;
  - the summary's counts are the ones the home screen shows, and they are
    zero rather than absent for a teacher with nothing yet.
"""

from __future__ import annotations

import unittest

from app import errors
from conftest import HttpCase, TEACHER_EMAIL, TEACHER_PASSWORD
from conftest import login, make_teacher


class TestStudentDirectory(HttpCase):
    """The directory and the profile, over HTTP, on a real socket."""

    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Zinnia")
        self.roster = self.set_up_roster(self.token, self.klass["id"], "Ana Reyes")
        # A learner only becomes a STUDENT when a device links, so the
        # directory and the profile are about a learner who has actually
        # enrolled.
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.roster["roster_ref"],
            "pin": self.roster["pin"],
            "device_uid": "directory-device-1",
        })
        self.assertIn(status, (200, 201), body)
        self.student_id = int(body["student_id"])

    # -- the directory --------------------------------------------------------
    def test_the_directory_lists_this_teachers_students(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/students",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["count"], 1)
        row = body["students"][0]
        self.assertEqual(row["student_name"], "Ana Reyes")
        self.assertEqual(row["class_id"], self.klass["id"])
        self.assertEqual(row["attempts"], 0)
        self.assertIsNone(row["average_pct"])
        self.assertIsNone(row["latest_pct"])
        self.assertIn("enrollment_status", row)
        self.assertIn("last_attempt_at", row)

    def test_the_directory_carries_no_device_ledger(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/students",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        for row in body["students"]:
            for secret in ("student_uid", "device_uid", "pin_hash",
                           "credential", "payload_hash"):
                self.assertNotIn(secret, row)

    def test_another_teacher_sees_none_of_them(self) -> None:
        other = make_teacher(self.conn, email="other-directory@example.invalid")
        status, body = self.request("GET", "/v1/dashboard/students",
                                    token=other["access_token"])
        self.assertEqual(status, 200, body)
        self.assertEqual(body["count"], 0)
        self.assertEqual(body["students"], [])

    # -- the profile ----------------------------------------------------------
    def test_the_profile_is_the_learners_own_record(self) -> None:
        status, body = self.request(
            "GET", "/v1/dashboard/students/%d" % self.student_id,
            token=self.token)
        self.assertEqual(status, 200, body)
        student = body["student"]
        self.assertEqual(student["student_name"], "Ana Reyes")
        self.assertEqual(student["class_id"], self.klass["id"])
        self.assertEqual(student["attempts_count"], 0)
        self.assertEqual(student["attempts"], [])
        self.assertIsNone(student["average_pct"])
        self.assertIsNone(student["best_pct"])
        self.assertIsNone(student["latest_pct"])
        self.assertIn("enrollment_status", student)
        self.assertIn("total_xp", student)

    def test_the_profile_carries_no_device_ledger(self) -> None:
        status, body = self.request(
            "GET", "/v1/dashboard/students/%d" % self.student_id,
            token=self.token)
        self.assertEqual(status, 200, body)
        for secret in ("student_uid", "device_uid", "pin_hash", "credential"):
            self.assertNotIn(secret, body["student"])

    def test_another_teachers_student_is_not_found(self) -> None:
        other = make_teacher(self.conn, email="other-profile@example.invalid")
        status, body = self.request(
            "GET", "/v1/dashboard/students/%d" % self.student_id,
            token=other["access_token"])
        self.assertEqual(status, 404, body)
        self.assertEqual(self.error_code((status, body)), errors.NOT_FOUND)

    def test_a_student_that_does_not_exist_is_not_found(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/students/999999",
                                    token=self.token)
        self.assertEqual(status, 404, body)
        self.assertEqual(self.error_code((status, body)), errors.NOT_FOUND)

    def test_the_directory_needs_a_session(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/students")
        self.assertEqual(status, 401, body)
        self.assertEqual(self.error_code((status, body)),
                         errors.NOT_AUTHENTICATED)

    # -- the summary the home screen shows ------------------------------------
    def test_the_summary_counts_the_groups_and_the_assessments(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        summary = body["summary"]
        self.assertEqual(summary["classes"], 1)
        self.assertEqual(summary["students"], 1)
        self.assertEqual(summary["assessments_completed"], 0)
        self.assertEqual(summary["results"], 0)
        self.assertIsNone(summary["average_pct"])

    def test_a_teacher_with_nothing_sees_zeroes_not_an_error(self) -> None:
        other = make_teacher(self.conn, email="empty-summary@example.invalid")
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=other["access_token"])
        self.assertEqual(status, 200, body)
        summary = body["summary"]
        self.assertEqual(summary["classes"], 0)
        self.assertEqual(summary["students"], 0)
        self.assertEqual(summary["assessments_completed"], 0)
        self.assertEqual(summary["results"], 0)
        self.assertIsNone(summary["average_pct"])
        self.assertEqual(summary["recent"], [])


if __name__ == "__main__":  # pragma: no cover - manual entry point
    unittest.main()
