"""Phase 1 test 28: assessment authorization, and the grants it issues.

`POST /v1/assessments/authorize` is the door an enrolled device goes through to
get permission to sit the official Progress Check. The properties:

  - a live device credential plus the correct PIN issues a grant
  - EVERYTHING else is one refusal, so a stranger cannot enumerate a teacher's
    assessment windows or learn when they run
  - possession of the PIN is not enough on its own: the device must be enrolled
    in the class the window belongs to
  - the throttle is scoped to one device against one window, so a single wrong
    guess cannot lock out a classroom
  - the grant never outlives the window
"""

from __future__ import annotations

import unittest

from app import config, errors, identity
from app.classroom import ClassroomSessions
from conftest import DEV_UID, HttpCase, SECOND_TEACHER_EMAIL, TEACHER_PASSWORD


def _iso(offset_seconds: int = 0) -> str:
    from app import directory as directory_mod

    return directory_mod._now_plus(offset_seconds, directory_mod.now())


class AuthorizationCase(HttpCase):
    """One teacher, one class, two enrolled students, one open window."""

    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Authorize")
        self.ana = self.set_up_roster(self.token, self.klass["id"], "Ana")
        self.bela = self.set_up_roster(self.token, self.klass["id"], "Bela")
        self.window = self.open_window()
        self.pin = self.window.pop("pin")

    # -- fixtures ------------------------------------------------------------
    def open_window(self, **overrides) -> dict:
        body = {"label": "Period 3", "content_session_no": 1,
                "opens_at": _iso(-60), "closes_at": _iso(3600)}
        body.update(overrides)
        status, payload = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            body, token=self.token)
        assert status == 201, payload
        return payload["classroom_session"]

    def enroll(self, roster=None, device_uid="tst-auth-device-0000000001",
               klass=None):
        klass = klass or self.klass
        roster = roster or self.ana
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": klass["class_code"],
            "roster_ref": roster["roster_ref"],
            "pin": roster["pin"],
            "device_uid": device_uid,
        })
        self.assertEqual(status, 200, body)
        return body

    def authorize(self, credential=None, pin=None, window=None, headers=None,
                  **body_overrides):
        body = {"classroom_session_id": (window or self.window)["id"],
                "pin": self.pin if pin is None else pin}
        body.update(body_overrides)
        sent = {"X-Dev-Student-UID": DEV_UID}
        if credential is not None:
            sent["X-Device-Credential"] = credential
        if headers:
            sent.update(headers)
        return self.request("POST", "/v1/assessments/authorize", body,
                            headers=sent)

    def grants(self) -> list:
        rows = self.conn.execute(
            "SELECT * FROM assessment_grants ORDER BY id").fetchall()
        return [dict(r) for r in rows]

    # -- the happy path -------------------------------------------------------
    def test_a_correct_pin_issues_a_grant(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.authorize(credential)
        self.assertEqual(status, 201, body)
        grant = body["grant"]
        self.assertTrue(grant["grant_token"])
        self.assertTrue(grant["single_use"])
        self.assertEqual(int(grant["content_session_no"]), 1)
        self.assertEqual(grant["law_id"], "first")
        self.assertEqual(len(self.grants()), 1)

    def test_only_the_hash_of_the_grant_token_is_stored(self) -> None:
        credential = self.enroll()["credential"]
        _, body = self.authorize(credential)
        token = body["grant"]["grant_token"]
        stored = self.grants()[0]["grant_token_hash"]
        self.assertNotEqual(stored, token)
        self.assertEqual(stored, identity.hash_credential(token))

    def test_the_grant_names_the_student_resolved_from_the_credential(self) -> None:
        """Never from the request body - only from the device binding."""
        enrollment = self.enroll()
        status, body = self.authorize(enrollment["credential"],
                                      student_id=9999,
                                      class_id=9999,
                                      roster_ref="R-0000")
        self.assertEqual(status, 201, body)
        self.assertEqual(int(body["grant"]["student_id"]),
                         int(enrollment["student_id"]))

    def test_a_grant_never_outlives_its_window(self) -> None:
        """The window closes in 300s; the grant TTL is 1800s. The window wins."""
        window = self.open_window(label="Short", opens_at=_iso(-60),
                                  closes_at=_iso(300))
        credential = self.enroll()["credential"]
        # The Short window's OWN pin: a PIN is scoped to one window, so the other
        # window's PIN does not open it.
        status, body = self.authorize(credential, window=window,
                                      pin=window["pin"])
        self.assertEqual(status, 201, body)
        self.assertLessEqual(body["grant"]["expires_at"], window["closes_at"])

    # -- uniform refusal ------------------------------------------------------
    def test_a_wrong_pin_is_refused(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.authorize(credential, pin="000000")
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.AUTHORIZATION_REFUSED)
        self.assertEqual(self.grants(), [])

    def test_every_authorization_failure_is_the_same_response(self) -> None:
        """The anti-enumeration property, asserted directly.

        A wrong PIN, an unknown window, someone else's window, a closed one and a
        revoked one must be indistinguishable - otherwise this endpoint is a
        listing of a teacher's assessment schedule.
        """
        credential = self.enroll()["credential"]
        closed = self.open_window(label="Closed", opens_at=_iso(-60),
                                  closes_at=_iso(3600))
        self.request("PATCH", "/v1/classes/%d/classroom-sessions/%d"
                     % (self.klass["id"], closed["id"]),
                     {"status": "closed"}, token=self.token)
        expired = self.open_window(label="Expired", opens_at=_iso(-7200),
                                   closes_at=_iso(-3600))
        revoked = self.open_window(label="Revoked", opens_at=_iso(-60),
                                   closes_at=_iso(3600))
        self.request("PATCH", "/v1/classes/%d/classroom-sessions/%d"
                     % (self.klass["id"], revoked["id"]),
                     {"status": "revoked"}, token=self.token)

        cases = {
            "wrong pin": self.authorize(credential, pin="000000"),
            "unknown window": self.authorize(credential, window={"id": 999999}),
            "closed window": self.authorize(credential, window=closed),
            "expired window": self.authorize(credential, window=expired),
            "revoked window": self.authorize(credential, window=revoked),
            "missing pin": self.authorize(credential, pin=""),
            "not yet open": self.authorize(
                credential,
                window=self.open_window(label="Future", opens_at=_iso(600),
                                       closes_at=_iso(7200))),
        }
        responses = {name: json_key(response)
                     for name, response in cases.items()}
        self.assertEqual(len(set(responses.values())), 1,
                         "responses must be identical: %r" % responses)
        self.assertEqual(set(responses.values()),
                         {"403|AUTHORIZATION_REFUSED|that assessment was not "
                          "authorized"})
        self.assertEqual(self.grants(), [])

    # -- device and enrollment ------------------------------------------------
    def test_a_missing_credential_is_401(self) -> None:
        status, body = self.authorize(credential=None)
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)

    def test_an_unknown_credential_is_401(self) -> None:
        status, body = self.authorize(credential="not-a-real-credential")
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)

    def test_a_released_device_cannot_authorize(self) -> None:
        enrollment = self.enroll()
        self.request("POST", "/v1/classes/%d/roster/%d/release-device"
                     % (self.klass["id"], self.ana["id"]), token=self.token)
        status, body = self.authorize(enrollment["credential"])
        self.assertEqual(status, 401)
        self.assertEqual(self.grants(), [])

    def test_an_unenrolled_student_cannot_authorize(self) -> None:
        """No credential at all means no identity, which means no grant."""
        status, body = self.authorize(credential=None)
        self.assertEqual(status, 401)
        self.assertEqual(self.grants(), [])

    def test_a_student_of_another_class_cannot_authorize_this_window(self) -> None:
        """The PIN alone is not enough: enrollment decides what it opens."""
        self.request("POST", "/v1/teacher/register", {
            "email": SECOND_TEACHER_EMAIL, "display_name": "Rival",
            "password": TEACHER_PASSWORD})
        rival_token = self.teacher_token(SECOND_TEACHER_EMAIL, TEACHER_PASSWORD)
        rival_class = self.set_up_class(rival_token, "9-Rival")
        rival_roster = self.set_up_roster(rival_token, rival_class["id"], "Cyd")
        credential = self.enroll(roster=rival_roster, klass=rival_class,
                                 device_uid="tst-auth-device-0000000002")[
            "credential"]
        # Holding this window's correct PIN, from another class.
        status, body = self.authorize(credential)
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.AUTHORIZATION_REFUSED)
        self.assertEqual(self.grants(), [])

    # -- throttling -----------------------------------------------------------
    def test_repeated_wrong_pins_are_throttled_per_device(self) -> None:
        credential = self.enroll()["credential"]
        threshold = config.PIN_ATTEMPT_THRESHOLD
        for _ in range(threshold):
            status, _ = self.authorize(credential, pin="000000")
            self.assertEqual(status, 403)
        # The next attempt is told to wait, and that is the ONLY difference a
        # caller sees - it still reveals nothing about whether the PIN was close.
        status, body = self.authorize(credential, pin="000000")
        self.assertEqual(status, 429)
        self.assertEqual(self.error_code((status, body)),
                         errors.PIN_ATTEMPTS_BLOCKED)

    def test_a_blocked_device_is_released_by_a_successful_authorization(self) -> None:
        credential = self.enroll()["credential"]
        for _ in range(config.PIN_ATTEMPT_THRESHOLD + 1):
            self.authorize(credential, pin="000000")
        self.assertTrue(self.throttle_rows())
        # Manually clear the block rather than sleeping: the point is the
        # reset behaviour, not the wall clock.
        self.conn.execute(
            "UPDATE classroom_pin_attempts SET blocked_until = NULL")
        status, body = self.authorize(credential)
        self.assertEqual(status, 201, body)
        # And the success cleared this device's counter outright.
        self.assertEqual(self.throttle_rows(), [])

    def throttle_rows(self) -> list:
        rows = self.conn.execute(
            "SELECT student_id, failed_attempts FROM classroom_pin_attempts"
        ).fetchall()
        return [dict(r) for r in rows]

    def test_one_learners_mistakes_do_not_lock_out_the_class(self) -> None:
        """The requirement that shapes the whole throttle design.

        Ana misfires ten times. Bela, in the same room, at the same board,
        arriving immediately afterwards, must still be able to authorize.

        This is the test that the FIRST implementation of the throttle failed.
        It counted failures in a column on the window, so Ana's mistakes and the
        whole class shared one counter - and the naive version of this test passed
        anyway, because Bela's success reset the shared counter on the way out.
        The failure only appears in the production order, which is the one above:
        Ana misfires, and THEN Bela arrives.
        """
        ana = self.enroll(self.ana, "tst-auth-device-0000000001")["credential"]
        bela = self.enroll(self.bela, "tst-auth-device-0000000002")["credential"]
        for _ in range(config.PIN_ATTEMPT_THRESHOLD):
            self.authorize(ana, pin="000000")
        # Ana is blocked...
        self.assertEqual(self.authorize(ana, pin="000000")[0], 429)
        # ...and Bela is not.
        status, body = self.authorize(bela)
        self.assertEqual(status, 201, body)
        # The two counters are genuinely separate rows, which is what makes the
        # above true rather than accidental.
        self.assertEqual(len(self.throttle_rows()), 1)

    def test_a_successful_authorization_by_one_learner_does_not_clear_anothers(self) -> None:
        """The counter is per (student, window): one success is not a reset of
        somebody else's failures."""
        ana = self.enroll(self.ana, "tst-auth-device-0000000001")["credential"]
        bela = self.enroll(self.bela, "tst-auth-device-0000000002")["credential"]
        for _ in range(config.PIN_ATTEMPT_THRESHOLD - 1):
            self.authorize(ana, pin="000000")
        self.assertEqual(self.authorize(bela)[0], 201)
        rows = self.throttle_rows()
        self.assertEqual(len(rows), 1)
        self.assertGreaterEqual(int(rows[0]["failed_attempts"]),
                                config.PIN_ATTEMPT_THRESHOLD - 1)

    def test_the_throttle_is_per_window(self) -> None:
        """Failing against one window says nothing about the next lesson."""
        credential = self.enroll()["credential"]
        other = self.open_window(label="Period 4", opens_at=_iso(-60),
                                 closes_at=_iso(3600))
        for _ in range(config.PIN_ATTEMPT_THRESHOLD + 1):
            self.authorize(credential, window=other, pin="000000")
        self.assertEqual(self.authorize(credential, window=other,
                                        pin="000000")[0], 429)
        # The first window is unaffected.
        self.assertEqual(self.authorize(credential)[0], 201)
        self.assertEqual(len(self.throttle_rows()), 1)

    def test_a_pin_is_scoped_to_one_window(self) -> None:
        """A PIN opens the window it was issued for and no other.

        Two windows of the SAME content session, same class, both live: the PIN
        of one is simply not the PIN of the other.
        """
        credential = self.enroll()["credential"]
        other = self.open_window(label="Period 4", opens_at=_iso(-60),
                                 closes_at=_iso(3600))
        status, body = self.authorize(credential, window=other,
                                      pin=other["pin"])
        self.assertEqual(status, 201, body)
        # ...and this window's PIN does not open the other one.
        status, body = self.authorize(credential, window=other, pin=self.pin)
        self.assertEqual(status, 403)

    # -- rotation invalidation -----------------------------------------------
    def test_rotation_invalidates_the_previous_pin(self) -> None:
        credential = self.enroll()["credential"]
        self.assertEqual(self.authorize(credential)[0], 201)
        self.request("POST", "/v1/classes/%d/classroom-sessions/%d/rotate-pin"
                     % (self.klass["id"], self.window["id"]), token=self.token)
        status, body = self.authorize(credential)
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.AUTHORIZATION_REFUSED)

    def test_the_new_pin_works_after_rotation(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.request(
            "POST", "/v1/classes/%d/classroom-sessions/%d/rotate-pin"
            % (self.klass["id"], self.window["id"]), token=self.token)
        self.assertEqual(status, 200, body)
        new_pin = body["pin"]
        status, body = self.authorize(credential, pin=new_pin)
        self.assertEqual(status, 201, body)
        # The grant was minted under the new generation, which is what makes it
        # spendable where the old one would not be.
        grant = self.grants()[0]
        self.assertEqual(int(grant["pin_generation"]), 2)

    def test_a_grant_issued_before_rotation_is_dead_afterwards(self) -> None:
        """The generation check, at the point it matters: spending, not issuing."""
        credential = self.enroll()["credential"]
        _, body = self.authorize(credential)
        grant = body["grant"]
        self.request("POST", "/v1/classes/%d/classroom-sessions/%d/rotate-pin"
                     % (self.klass["id"], self.window["id"]), token=self.token)
        windows = ClassroomSessions(self.conn)
        bound = windows.bound_device(credential)
        with self.assertRaises(errors.ApiError) as caught:
            windows.usable_grant(grant["grant_token"], bound=bound,
                                 attempt_id="tst-a1", now_iso=_iso(0))
        self.assertEqual(caught.exception.code, errors.GRANT_NOT_USABLE)

    # -- protocol -------------------------------------------------------------
    def test_the_route_ignores_the_identity_header_and_uses_the_credential(self) -> None:
        """Authorization takes its identity from the credential alone.

        Rewritten in Phase 2.5. The original required `X-Dev-Student-UID` and
        returned 401 for an empty one, which presented a client-supplied
        identity as load-bearing. It was load-bearing: the value was stored on
        the official attempt.

        Now the header is ignored entirely - empty, absent, or actively
        dishonest - and the grant is bound to the student the credential names.
        The dishonest case is the one worth asserting: a header naming another
        student must not move the grant.
        """
        enrollment = self.enroll()
        credential = enrollment["credential"]

        # An empty header is simply ignored.
        status, body = self.authorize(credential,
                                      headers={"X-Dev-Student-UID": ""})
        self.assertEqual(status, 201, body)
        self.assertEqual(int(body["grant"]["student_id"]),
                         int(enrollment["student_id"]))

        # A header naming a DIFFERENT student must not move the grant, and the
        # pseudonym handed back is the server's, not the claimed one.
        status, body = self.authorize(credential, headers={
            "X-Dev-Student-UID": "somebody-elses-handle"})
        self.assertEqual(status, 201, body)
        self.assertEqual(int(body["grant"]["student_id"]),
                         int(enrollment["student_id"]))
        self.assertNotEqual(str(body.get("student_uid", "")),
                            "somebody-elses-handle")

    def test_a_malformed_body_is_refused_uniformly(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.request("POST", "/v1/assessments/authorize", {},
                                    headers={"X-Dev-Student-UID": DEV_UID,
                                             "X-Device-Credential": credential})
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.AUTHORIZATION_REFUSED)


def json_key(response) -> str:
    """The part of a response a caller could learn something from."""
    status, body = response
    return "%s|%s|%s" % (status, body.get("error", {}).get("code"),
                         body.get("error", {}).get("detail"))


if __name__ == "__main__":
    unittest.main()
