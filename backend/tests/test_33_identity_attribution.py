"""Regression: a spoofed X-Dev-Student-UID must not decide official attribution.

Added with the Phase 2.5 investigation, which proved the opposite was true.

The probe behind this: a device enrolled as one student submitted with its own
valid credential and a header naming a DIFFERENT student, and the server stored
that other uid with HTTP 200. `student_id` correctly carried the
credential-bound student, so the row named two different people at once.

## STATUS: FIXED

Migration 007 gives `students` a server-assigned `student_uid`, minted at
enrollment. `bound_device` resolves it, and both write routes store that instead
of anything the client sent. `auth_dev.identify` now raises - it cannot be
reintroduced silently.

Both assertions below are the acceptance criteria for that fix and both pass.
They are deliberately NOT weakened: the first demands the stored uid differ
from the spoofed one, and if the server were to refuse the request outright that
is accepted as well rather than papered over.
"""

import unittest

from app.errors import ApiError  # noqa: F401
from backend.tests.conftest import HttpCase, answers_all
from app import directory as directory_mod

SPOOFED = "student-not-mine-00000000000000000000000000000000"


def _iso(offset_seconds: int = 0) -> str:
    return directory_mod._now_plus(offset_seconds, directory_mod.now())


class IdentityAttributionCase(HttpCase):
    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Attribution")
        self.ana = self.set_up_roster(self.token, self.klass["id"], "Ana")
        self.bela = self.set_up_roster(self.token, self.klass["id"], "Bela")
        status, payload = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            {"label": "Period 3", "content_session_no": 1,
             "opens_at": _iso(-3600), "closes_at": _iso(7200)},
            token=self.token)
        self.assertEqual(status, 201, payload)
        self.window = payload["classroom_session"]
        self.win_pin = self.window.pop("pin")

    def test_a_spoofed_dev_identity_header_is_not_stored(self) -> None:
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.ana["roster_ref"],
            "pin": self.ana["pin"],
            "device_uid": "attribute-probe-device"})
        self.assertIn(status, (200, 201), body)
        cred = body["credential"]

        status, body = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": self.window["id"], "pin": self.win_pin},
            headers={"X-Device-Credential": cred,
                     "X-Dev-Student-UID": SPOOFED})
        self.assertEqual(status, 201, body)
        aid = "attribute-probe:s1:0:cafe0001"

        status, submit_body = self.request(
            "POST", "/v1/attempts:submit",
            {"grant_token": body["grant"]["grant_token"], "attempt": {
                "attempt_id": aid,
                "law_id": "first", "session": 1,
                "device_uid": "attribute-probe-device",
                "app_version": "probe", "client_taken_at_ms": 0,
                "answers": answers_all(self.questions),
                "claims": {"correct": 10, "total": 10, "pct": 100,
                           "perfect": 1}}},
            headers={"X-Device-Credential": cred,
                     "X-Dev-Student-UID": SPOOFED})

        row = self.conn.execute(
            "SELECT student_uid, student_id FROM official_attempts "
            "WHERE attempt_id = ?", (aid,)).fetchone()

        if status == 200 and row is not None:
            # Whatever the route does, an official record must never carry a
            # uid the client invented when it disagrees with the credential.
            self.assertNotEqual(
                row["student_uid"], SPOOFED,
                "official_attempts.student_uid was taken from the client "
                "header rather than from the device credential (Blocker 1)")
            real = self.conn.execute(
                "SELECT s.display_name FROM students s JOIN devices d "
                "ON d.student_id = s.id WHERE d.device_uid = ?",
                ("attribute-probe-device",)).fetchone()
            self.assertIsNotNone(real, "device has no bound student")
        else:
            # Refused outright is also acceptable, and preferable.
            self.assertNotEqual(status, 200, submit_body)

    def test_the_dev_identity_header_is_ignored_for_authorization(self) -> None:
        """The value echoed at authorize must not influence any decision."""
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.bela["roster_ref"],
            "pin": self.bela["pin"],
            "device_uid": "authorize-probe-device"})
        self.assertIn(status, (200, 201), body)
        cred = body["credential"]

        status, body = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": self.window["id"], "pin": self.win_pin},
            headers={"X-Device-Credential": cred,
                     "X-Dev-Student-UID": SPOOFED})
        self.assertEqual(status, 201, body)
        # The grant must be scoped to the credential's student, never to the
        # header value.
        self.assertEqual(int(body["grant"]["student_id"]),
                         int(self._bound_student_id(cred)),
                         "the grant was scoped to the header-supplied uid")
        self.assertNotEqual(str(body.get("student_uid", "")), SPOOFED)

    def _bound_student_id(self, credential: str) -> int:
        from app.classroom import ClassroomSessions
        return int(ClassroomSessions(self.conn)
                   .bound_device(credential)["student_id"])


if __name__ == "__main__":
    unittest.main()
