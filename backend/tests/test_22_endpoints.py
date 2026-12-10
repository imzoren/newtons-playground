"""Phase 3B test 22: the teacher and enrollment endpoints, over real HTTP.

Tests 19-21 call the directory directly. That proves the rules hold, but it
cannot prove they are *reachable*: a route that forgets to call `auth_teacher`, or
that passes the wrong teacher id, would leave every service test green.

So this suite drives the actual server on a socket. The properties under test:

  - a teacher route with no session is refused
  - a teacher route with a bad session is refused
  - a revoked session stops working immediately
  - enrollment works and returns a credential, and the credential is not the PIN
  - every enrollment failure is the same response
  - the Phase 3A attempt route still behaves, with and without a credential
"""

from __future__ import annotations

import unittest

from app import errors
from conftest import (DEV_DEVICE, DEV_UID, HttpCase, TEACHER_EMAIL,
                      TEACHER_PASSWORD)

DEVICE_A = "tst-http-device-000000000000001"
DEVICE_B = "tst-http-device-000000000000002"


class TestTeacherEndpoints(HttpCase):
    # -- health --------------------------------------------------------------
    def test_healthz_needs_no_session(self) -> None:
        status, body = self.request("GET", "/v1/healthz")
        self.assertEqual(status, 200)
        self.assertEqual(body["status"], "ok")

    def test_an_unknown_route_is_a_404(self) -> None:
        status, body = self.request("GET", "/v1/nope")
        self.assertEqual(status, 404)
        self.assertEqual(self.error_code((status, body)), errors.NOT_FOUND)

    # -- registration and login ----------------------------------------------
    def test_register_then_login_yields_a_session(self) -> None:
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "http-teacher@example.invalid",
            "display_name": "HTTP Teacher",
            "password": "a-sufficiently-long-password",
        })
        self.assertEqual(status, 201)
        # The stored secret never travels back.
        self.assertNotIn("password_hash", body["teacher"])

        status, body = self.request("POST", "/v1/teacher/login", {
            "email": "http-teacher@example.invalid",
            "password": "a-sufficiently-long-password",
        })
        self.assertEqual(status, 200)
        self.assertTrue(body["access_token"])
        self.assertNotIn("password_hash", json_str(body))

    def test_a_wrong_password_is_401_and_says_nothing_more(self) -> None:
        self.request("POST", "/v1/teacher/register", {
            "email": TEACHER_EMAIL, "display_name": "T",
            "password": TEACHER_PASSWORD,
        })
        status, body = self.request("POST", "/v1/teacher/login", {
            "email": TEACHER_EMAIL, "password": "not-the-password",
        })
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)), errors.BAD_CREDENTIALS)

    def test_an_unknown_teacher_is_indistinguishable_from_a_wrong_password(self) -> None:
        status, body = self.request("POST", "/v1/teacher/login", {
            "email": "nobody@example.invalid",
            "password": "a-sufficiently-long-password",
        })
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)), errors.BAD_CREDENTIALS)

    # -- sessions ------------------------------------------------------------
    def test_a_class_route_without_a_token_is_401(self) -> None:
        status, body = self.request("GET", "/v1/classes")
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)), errors.NOT_AUTHENTICATED)

    def test_a_class_route_with_a_malformed_header_is_401(self) -> None:
        status, body = self.request("GET", "/v1/classes",
                                    headers={"Authorization": "Token abc"})
        self.assertEqual(status, 401)

    def test_a_forged_token_is_401(self) -> None:
        status, body = self.request("GET", "/v1/classes", token="not-a-real-token")
        self.assertEqual(status, 401)

    def test_logout_ends_the_session_immediately(self) -> None:
        token = self.teacher_token_after_registering()
        status, _ = self.request("GET", "/v1/classes", token=token)
        self.assertEqual(status, 200)

        status, _ = self.request("POST", "/v1/teacher/logout", token=token)
        self.assertEqual(status, 200)

        status, body = self.request("GET", "/v1/classes", token=token)
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)), errors.NOT_AUTHENTICATED)

    # -- classes and roster over HTTP ----------------------------------------
    def test_the_full_class_and_roster_flow(self) -> None:
        token = self.teacher_token_after_registering()

        status, body = self.request("POST", "/v1/classes",
                                    {"display_name": "10-Jupiter"}, token=token)
        self.assertEqual(status, 201)
        klass = body["class"]
        self.assertTrue(klass["class_code"].startswith("CLS-"))

        status, body = self.request("GET", "/v1/classes", token=token)
        self.assertEqual(status, 200)
        self.assertEqual([c["id"] for c in body["classes"]], [klass["id"]])

        status, body = self.request(
            "POST", "/v1/classes/%d/roster" % klass["id"],
            {"display_name": "Ana"}, token=token)
        self.assertEqual(status, 201)
        entry = body["roster_entry"]
        # The PIN is shown exactly once, here, and never again.
        self.assertIn("pin", entry)
        self.assertEqual(entry["display_name"], "Ana")

        status, body = self.request(
            "GET", "/v1/classes/%d/roster" % klass["id"], token=token)
        self.assertEqual(status, 200)
        self.assertEqual(len(body["roster"]), 1)
        # ...and a read must not disclose it a second time.
        self.assertNotIn("pin", json_str(body))

        status, body = self.request(
            "PATCH", "/v1/classes/%d" % klass["id"],
            {"display_name": "10-Jupiter (am)"}, token=token)
        self.assertEqual(status, 200)
        self.assertEqual(body["class"]["display_name"], "10-Jupiter (am)")

    def test_reissue_and_release_reach_the_route(self) -> None:
        token = self.teacher_token_after_registering()
        klass = self.set_up_class(token)
        entry = self.set_up_roster(token, klass["id"])
        roster_id = entry["id"]

        status, body = self.request(
            "POST", "/v1/classes/%d/roster/%d/reissue-pin" % (klass["id"], roster_id),
            token=token)
        self.assertEqual(status, 201)
        self.assertNotEqual(body["pin"], entry["pin"])

        status, body = self.request(
            "POST", "/v1/classes/%d/roster/%d/release-device" % (klass["id"], roster_id),
            token=token)
        self.assertEqual(status, 200)
        self.assertEqual(body["released"], 0)

    def test_a_deleted_roster_entry_is_gone(self) -> None:
        token = self.teacher_token_after_registering()
        klass = self.set_up_class(token)
        entry = self.set_up_roster(token, klass["id"])

        status, _ = self.request(
            "DELETE", "/v1/classes/%d/roster/%d" % (klass["id"], entry["id"]),
            token=token)
        self.assertEqual(status, 200)

        status, body = self.request(
            "GET", "/v1/classes/%d/roster" % klass["id"], token=token)
        self.assertEqual(status, 200)
        self.assertEqual(body["roster"], [])

    def test_a_non_numeric_class_id_is_a_404_not_a_crash(self) -> None:
        token = self.teacher_token_after_registering()
        status, body = self.request("GET", "/v1/classes/abc", token=token)
        self.assertEqual(status, 404)

    # -- helpers ---------------------------------------------------------------
    def test_an_empty_display_name_is_refused(self) -> None:
        token = self.teacher_token_after_registering()
        status, body = self.request("POST", "/v1/classes",
                                    {"display_name": "   "}, token=token)
        self.assertEqual(status, 422)
        self.assertEqual(self.error_code((status, body)), errors.MISSING_FIELD)


class TestEnrollmentEndpoint(HttpCase):
    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token)
        self.entry = self.set_up_roster(self.token, self.klass["id"])

    def enroll(self, **overrides):
        body = {
            "class_code": self.klass["class_code"],
            "roster_ref": self.entry["roster_ref"],
            "pin": self.entry["pin"],
            "device_uid": DEVICE_A,
        }
        body.update(overrides)
        status, payload = self.request("POST", "/v1/enroll/link", body)
        return status, payload

    # -- the happy path -------------------------------------------------------
    def test_enrollment_returns_a_credential_and_not_the_pin(self) -> None:
        status, body = self.enroll()
        self.assertEqual(status, 200)
        self.assertTrue(body["credential"])
        self.assertEqual(body["student_id"] > 0, True)
        self.assertNotEqual(body["credential"], self.entry["pin"])
        # Nothing that could be replayed as the enrollment secret.
        self.assertNotIn("pin", json_str(body))

    def test_enrollment_needs_no_session(self) -> None:
        # The one route a student device calls, so it must not require a teacher
        # token - and it must not accept one either.
        status, _ = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.entry["roster_ref"],
            "pin": self.entry["pin"],
            "device_uid": DEVICE_A,
        }, headers={"Authorization": "Bearer nonsense"})
        self.assertEqual(status, 200)

    # -- refusals -------------------------------------------------------------
    def test_every_failure_is_the_same_response(self) -> None:
        seen = set()
        cases = [
            {"pin": "0000000000"},
            {"roster_ref": "R-9999"},
            {"class_code": "CLS-ZZZZZZ"},
            {"class_code": ""},
            {"roster_ref": ""},
            {"pin": ""},
        ]
        for overrides in cases:
            status, body = self.enroll(**overrides)
            seen.add((status, self.error_code((status, body)), body["error"]["detail"]))
        self.assertEqual(len(seen), 1,
                         "failures must be indistinguishable: %s" % seen)
        self.assertEqual(status, 403)

    def test_a_closed_class_refuses_enrollment(self) -> None:
        self.request("PATCH", "/v1/classes/%d" % self.klass["id"],
                     {"enrollment_status": "closed"}, token=self.token)
        status, body = self.enroll()
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REFUSED)

    def test_repeated_bad_pins_block_the_entry(self) -> None:
        for _ in range(config_link_lockout()):
            status, _ = self.enroll(pin="0000000000")
            self.assertEqual(status, 403)
        # Now the CORRECT pin is refused too, until a teacher reissues.
        status, _ = self.enroll()
        self.assertEqual(status, 403)

        status, body = self.request(
            "POST", "/v1/classes/%d/roster/%d/reissue-pin"
            % (self.klass["id"], self.entry["id"]), token=self.token)
        self.assertEqual(status, 201)

        status, _ = self.enroll(pin=body["pin"])
        self.assertEqual(status, 200)

    # -- the retired Phase 3A route ------------------------------------------
    #
    # `/v1/attempts:batch` accepted an official attempt attributed to whatever
    # `student_uid` the caller claimed, with no device credential and no teacher
    # authorization. Phase 1 retired it. These tests assert the RETIREMENT, and
    # they are the reason the retirement is a contract rather than a deletion:
    # the route is answered 410 with a code a client can recognise, and it is
    # refused BEFORE the body is parsed.
    def test_the_unbound_batch_route_is_retired(self) -> None:
        status, body = self.request(
            "POST", "/v1/attempts:batch", self.batch_body(),
            headers={"X-Dev-Student-UID": DEV_UID})
        self.assertEqual(status, 410)
        self.assertEqual(self.error_code((status, body)), errors.ROUTE_RETIRED)
        # Nothing was stored: the whole point of retiring it.
        row = self.conn.execute("SELECT COUNT(*) AS n FROM official_attempts"
                                ).fetchone()
        self.assertEqual(int(row["n"]), 0)

    def test_the_retired_route_is_refused_even_without_a_body(self) -> None:
        status, body = self.request(
            "POST", "/v1/attempts:batch",
            headers={"X-Dev-Student-UID": DEV_UID})
        self.assertEqual(status, 410)
        self.assertEqual(self.error_code((status, body)), errors.ROUTE_RETIRED)

    def test_the_retired_route_is_refused_even_with_a_device_credential(self) -> None:
        """Retirement is about the ROUTE, not about the caller.

        A bound device has a legitimate path - `/v1/attempts:submit`, with a
        grant. It does not get this one back just by presenting a credential,
        because this route is the unbound door and closing it is the point.
        """
        _, enrollment = self.enroll()
        status, body = self.request(
            "POST", "/v1/attempts:batch",
            self.batch_body(attempt_id="tst-http-attempt-bound-0001"),
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 410)
        self.assertEqual(self.error_code((status, body)), errors.ROUTE_RETIRED)
        row = self.conn.execute("SELECT COUNT(*) AS n FROM official_attempts"
                                ).fetchone()
        self.assertEqual(int(row["n"]), 0)

    def test_the_protected_route_exists_and_demands_a_grant(self) -> None:
        """The replacement is not a rename: it refuses without a grant."""
        _, enrollment = self.enroll()
        status, body = self.request(
            "POST", "/v1/attempts:submit",
            {"attempt": self.batch_body()["attempts"][0]},
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 422)
        self.assertEqual(self.error_code((status, body)), errors.MISSING_FIELD)


def json_str(value) -> str:
    """The whole response as text, so a test can assert a secret is ABSENT."""
    import json as _json

    return _json.dumps(value)


def config_link_lockout() -> int:
    from app import config

    return config.LINK_LOCKOUT_ATTEMPTS


if __name__ == "__main__":
    unittest.main()