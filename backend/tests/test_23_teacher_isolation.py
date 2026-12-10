"""Phase 3B test 23: one teacher cannot reach another teacher's data, over HTTP.

Test 20 proves the directory refuses a cross-teacher read. This proves the
ROUTER does, at every endpoint that takes a class or roster id - because a route
that forgets to pass the teacher's id would answer `list_roster(teacher, class)`
correctly while an attacker-supplied class id decides whose roster comes back.

The second property is nearly as important: "does not exist" and "not yours" must
answer identically. A 403 for someone else's class and a 404 for a fake one would
turn the class endpoint into an oracle for enumerating class ids.
"""

from __future__ import annotations

import unittest

from app import errors
from conftest import HttpCase, SECOND_TEACHER_EMAIL

OTHER_PASSWORD = "another-sufficiently-long-password"
OTHER_CLASS_NAME = "9-Orchid"


class TestCrossTeacherIsolation(HttpCase):
    def setUp(self) -> None:
        super().setUp()
        self.mine = self.teacher_token_after_registering()
        self.my_class = self.set_up_class(self.mine, "9-Zinnia")
        self.my_entry = self.set_up_roster(self.mine, self.my_class["id"], "Ana")

        self.their_token = None
        # Registered through the endpoint, so the second teacher is a real
        # account rather than a row poked in behind the API.
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": SECOND_TEACHER_EMAIL, "display_name": "Other Teacher",
            "password": OTHER_PASSWORD,
        })
        assert status == 201, body
        # First assignment wins: keep it off the instance until the account
        # actually exists, so a failed login cannot silently leave a stale token.
        del self.their_token
        self.their_token = self.teacher_token(SECOND_TEACHER_EMAIL, OTHER_PASSWORD)
        self.their_class = self.set_up_class(self.their_token, OTHER_CLASS_NAME)
        self.their_entry = self.set_up_roster(self.their_token,
                                              self.their_class["id"], "Bela")

    # -- listing ---------------------------------------------------------------
    def test_a_teacher_lists_only_their_own_classes(self) -> None:
        status, body = self.request("GET", "/v1/classes", token=self.mine)
        self.assertEqual(status, 200)
        ids = [c["id"] for c in body["classes"]]
        self.assertIn(self.my_class["id"], ids)
        self.assertNotIn(self.their_class["id"], ids)

    # -- every route that takes an id -----------------------------------------
    def test_reading_another_teachers_class_is_refused(self) -> None:
        status, body = self.request("GET", "/v1/classes/%d" % self.their_class["id"],
                                    token=self.mine)
        self.assertEqual(status, 404)
        self.assertEqual(self.error_code((status, body)), errors.NOT_FOUND)

    def test_listing_another_teachers_roster_is_refused(self) -> None:
        status, body = self.request(
            "GET", "/v1/classes/%d/roster" % self.their_class["id"],
            token=self.mine)
        self.assertEqual(status, 404)
        # Crucially: nothing of their roster leaked into the refusal.
        self.assertNotIn(self.their_entry["roster_ref"], _text(body))

    def test_adding_a_roster_entry_to_another_teachers_class_is_refused(self) -> None:
        status, body = self.request(
            "POST", "/v1/classes/%d/roster" % self.their_class["id"],
            {"display_name": "Intruder"}, token=self.mine)
        self.assertEqual(status, 404)
        # The name was never stored.
        status, body = self.request(
            "GET", "/v1/classes/%d/roster" % self.their_class["id"],
            token=self.their_token)
        self.assertEqual([r["display_name"] for r in body["roster"]], ["Bela"])

    def test_renaming_another_teachers_class_is_refused(self) -> None:
        status, _ = self.request("PATCH", "/v1/classes/%d" % self.their_class["id"],
                                 {"display_name": "Renamed By Intruder"},
                                 token=self.mine)
        self.assertEqual(status, 404)
        status, body = self.request("GET", "/v1/classes",
                                    token=self.their_token)
        theirs = [c for c in body["classes"] if c["id"] == self.their_class["id"]][0]
        self.assertEqual(theirs["display_name"], OTHER_CLASS_NAME)

    def test_closing_another_teachers_enrollment_is_refused(self) -> None:
        status, _ = self.request("PATCH", "/v1/classes/%d" % self.their_class["id"],
                                 {"enrollment_status": "closed"}, token=self.mine)
        self.assertEqual(status, 404)
        status, body = self.request("GET", "/v1/classes/%d" % self.their_class["id"],
                                    token=self.their_token)
        self.assertEqual(body["class"]["enrollment_status"], "open")

    def test_renaming_another_teachers_roster_entry_is_refused(self) -> None:
        status, _ = self.request(
            "PATCH", "/v1/classes/%d/roster/%d"
            % (self.their_class["id"], self.their_entry["id"]),
            {"display_name": "Renamed By Intruder"}, token=self.mine)
        self.assertEqual(status, 404)
        status, body = self.request(
            "GET", "/v1/classes/%d/roster" % self.their_class["id"],
            token=self.their_token)
        self.assertEqual(body["roster"][0]["display_name"], "Bela")

    def test_deleting_another_teachers_roster_entry_is_refused(self) -> None:
        status, _ = self.request(
            "DELETE", "/v1/classes/%d/roster/%d"
            % (self.their_class["id"], self.their_entry["id"]), token=self.mine)
        self.assertEqual(status, 404)
        status, body = self.request(
            "GET", "/v1/classes/%d/roster" % self.their_class["id"],
            token=self.their_token)
        self.assertEqual(len(body["roster"]), 1)

    def test_reissuing_another_teachers_pin_is_refused(self) -> None:
        status, _ = self.request(
            "POST", "/v1/classes/%d/roster/%d/reissue-pin"
            % (self.their_class["id"], self.their_entry["id"]), token=self.mine)
        self.assertEqual(status, 404)
        # Their original PIN still works: it was not rotated out from under them.
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.their_class["class_code"],
            "roster_ref": self.their_entry["roster_ref"],
            "pin": self.their_entry["pin"],
            "device_uid": "tst-isolation-device-0000000000001",
        })
        self.assertEqual(status, 200)

    def test_releasing_another_teachers_device_is_refused(self) -> None:
        self.request("POST", "/v1/enroll/link", {
            "class_code": self.their_class["class_code"],
            "roster_ref": self.their_entry["roster_ref"],
            "pin": self.their_entry["pin"],
            "device_uid": "tst-isolation-device-0000000000001",
        })
        status, _ = self.request(
            "POST", "/v1/classes/%d/roster/%d/release-device"
            % (self.their_class["id"], self.their_entry["id"]), token=self.mine)
        self.assertEqual(status, 404)
        # Still exactly one live device for their student.
        live = self.conn.execute(
            "SELECT COUNT(*) AS n FROM devices WHERE is_active = 1").fetchone()["n"]
        self.assertEqual(int(live), 1)

    # -- the oracle ------------------------------------------------------------
    def test_someone_elses_class_and_a_fake_one_answer_identically(self) -> None:
        theirs = self.request("GET", "/v1/classes/%d" % self.their_class["id"],
                              token=self.mine)
        fake = self.request("GET", "/v1/classes/999999", token=self.mine)
        self.assertEqual(theirs[0], fake[0])
        self.assertEqual(_text(theirs[1]), _text(fake[1]))

    def test_roster_refusals_are_identical_too(self) -> None:
        theirs = self.request(
            "GET", "/v1/classes/%d/roster" % self.their_class["id"], token=self.mine)
        fake = self.request("GET", "/v1/classes/999999/roster", token=self.mine)
        self.assertEqual(theirs[0], fake[0])
        self.assertEqual(_text(theirs[1]), _text(fake[1]))

    # -- one more: a teacher with no classes still owns none --------------------
    def test_a_third_teacher_sees_nothing_at_all(self) -> None:
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "third@example.invalid", "display_name": "Third",
            "password": "a-third-long-enough-password",
        })
        assert status == 201, body
        third = self.teacher_token("third@example.invalid",
                                   "a-third-long-enough-password")
        status, body = self.request("GET", "/v1/classes", token=third)
        self.assertEqual(status, 200)
        self.assertEqual(body["classes"], [])
        # And every existing class is refused.
        for class_id in (self.my_class["id"], self.their_class["id"]):
            status, _ = self.request("GET", "/v1/classes/%d" % class_id,
                                     token=third)
            self.assertEqual(status, 404)


def _text(body: dict) -> str:
    import json

    return json.dumps(body, sort_keys=True)


if __name__ == "__main__":
    unittest.main()