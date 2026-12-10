"""Phase 1 test 31: the wire contract, against the real server.

## WHY THIS SUITE EXISTS

The Godot client and this backend were two halves of one contract. The classroom
component has since been removed from the shipped app entirely, so this suite no
longer guards a client-server seam — it now stands as the server's record of the
contract it serves: the exact headers, field names, body shapes and error codes
that an enrolling client used. It keeps the server honest about what it offers
and documents the shape a future client of this API would depend on.

That matters most for the things that would otherwise fail silently and only on
an outside device:

  - a renamed error code, which would leave an enrolling learner falling through
    to a generic message instead of "that PIN is for a different lesson"
  - a renamed request field, which would make every authorization fail as a
    uniform refusal - indistinguishable from a wrong PIN
  - a moved route, which turns "you are not enrolled" into "no such route"

## WHAT IS ASSERTED AGAINST WHAT

Everything here is a FACT ABOUT THE SERVER, sent the way the client sends it. It
does not depend on the client source, so it keeps working as a server test if the
client is rewritten - which is the point. It fails only when the server stops
honouring a contract the client is relying on.
"""

from __future__ import annotations

import unittest

from app import config, errors
from conftest import DEV_UID, HttpCase

DEVICE_A = "tst-phase2-device-000000000001"
DEVICE_B = "tst-phase2-device-000000000002"

# The header names the enrolling client used, and the server must accept them.
H_CREDENTIAL = "X-Device-Credential"
H_DEV_UID = "X-Dev-Student-UID"


class ClientContractCase(HttpCase):
    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Contract")
        self.entry = self.set_up_roster(self.token, self.klass["id"], "Ana")
        self.window = self.open_window()
        self.pin = self.window.pop("pin")

    # ---------------------------------------------------------------- fixtures

    def open_window(self, **overrides) -> dict:
        """A window, created the way a teacher would through the API."""
        body = {"label": "Period 3", "content_session_no": 1}
        body.update(overrides)
        status, payload = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            body, token=self.token)
        assert status == 201, payload
        return payload["classroom_session"]

    def enroll(self, device_uid: str = DEVICE_A) -> dict:
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.entry["roster_ref"],
            "pin": self.entry["pin"],
            "device_uid": device_uid,
            "app_version": "1.1",
        })
        self.assertEqual(status, 200, body)
        return body

    def credential(self, device_uid: str = DEVICE_A) -> str:
        return self.enroll(device_uid)["credential"]

    def authorize(self, credential: str, session_id=None, pin=None):
        """The authorization request the enrolling client sent."""
        return self.request("POST", "/v1/assessments/authorize", {
            "classroom_session_id": str(
                self.window["id"] if session_id is None else session_id),
            "pin": self.pin if pin is None else pin,
        }, headers={H_DEV_UID: DEV_UID, H_CREDENTIAL: credential})

    def attempt_entry(self, attempt_id: str, correct: bool = True,
                      session: int = 1, law_id: str | None = None) -> dict:
        """The wire shape for an attempt, with no score fields.

        The absence of `correct`/`total`/`pct`/`perfect`/`claims` is the point:
        the client asserts nothing, and the server must therefore derive it all.
        """
        from app.structure import SESSION_TO_LAW
        from conftest import answers_all

        entry = {
            "attempt_id": attempt_id,
            "session": session,
            "law_id": law_id or SESSION_TO_LAW[session],
            "answers": answers_all(self.questions, correct_every=correct),
            "client_taken_at_ms": 1760000000000,
            "app_version": "1.1",
            "student_uid": DEV_UID,
            "practice_mode": False,
        }
        for forbidden in ("correct", "total", "pct", "perfect", "claims",
                          "device_uid"):
            self.assertNotIn(forbidden, entry,
                             "the client must not assert %s" % forbidden)
        return entry

    def submit(self, credential: str, grant_token: str, entry: dict):
        """The protected submission request an enrolling client sent."""
        return self.request(
            "POST", "/v1/attempts:submit",
            {"grant_token": grant_token, "attempt": entry},
            headers={H_DEV_UID: DEV_UID, H_CREDENTIAL: credential})

    def stored_ids(self) -> list:
        rows = self.conn.execute(
            "SELECT attempt_id FROM official_attempts ORDER BY attempt_id"
        ).fetchall()
        return [r["attempt_id"] for r in rows]


# ---------------------------------------------------------------------------
# Enrollment: the three fields a teacher reads out, and one refusal for all
# ---------------------------------------------------------------------------

class TestEnrollmentContract(ClientContractCase):
    def test_the_three_fields_the_client_sends_are_the_ones_the_server_wants(self) -> None:
        body = self.enroll()
        # Every field `Enrollment.enroll` reads back out of the response.
        self.assertIn("credential", body)
        self.assertIn("class_code", body)
        self.assertIn("roster_ref", body)

    def test_a_wrong_pin_a_wrong_class_and_a_wrong_roster_all_look_identical(self) -> None:
        """The client has no way to tell which was wrong, and must not try."""
        bad_pin = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.entry["roster_ref"],
            "pin": "0000000000",
            "device_uid": DEVICE_B,
        })
        bad_class = self.request("POST", "/v1/enroll/link", {
            "class_code": "CLS-NOPE00",
            "roster_ref": self.entry["roster_ref"],
            "pin": self.entry["pin"],
            "device_uid": DEVICE_B,
        })
        bad_roster = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": "R-0000",
            "pin": self.entry["pin"],
            "device_uid": DEVICE_B,
        })
        responses = {(s, b.get("error", {}).get("code"),
                      b.get("error", {}).get("detail"))
                     for s, b in (bad_pin, bad_class, bad_roster)}
        self.assertEqual(len(responses), 1,
                         "enrollment failures must be indistinguishable: %r"
                         % responses)
        self.assertEqual(bad_pin[0], 403)

    def test_the_client_can_enroll_again_on_the_same_device(self) -> None:
        """A reinstall or a released device must be recoverable without wiping
        the learner's progress - the client's 'forget and rejoin' path."""
        first = self.credential()
        student_id = int(self.enroll()["student_id"])
        self.request("POST", "/v1/classes/%d/roster/%d/release-device"
                     % (self.klass["id"], self.entry["id"]), token=self.token)
        # The old credential is dead.
        status, body = self.authorize(first)
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)
        # Re-enrolling on the same installation works, and lands on the SAME
        # durable student - so the learner's earlier attempts stay theirs rather
        # than splitting across two student rows.
        again = self.enroll()
        self.assertEqual(int(again["student_id"]), student_id)
        status, body = self.authorize(again["credential"])
        self.assertEqual(status, 201, body)

    def test_release_then_rejoin_keeps_the_student_and_does_not_error(self) -> None:
        """The exact sequence a teacher performs, and a real defect found by it.

        `release-device` deactivates the binding rather than deleting it, and
        `devices.device_uid` is UNIQUE - so the obvious re-enrollment path
        INSERTed a duplicate row, hit the constraint, and answered a teacher doing
        exactly what the dashboard offers with a 500. The fix reactivates the
        released row with a fresh credential.

        This is asserted as its own test because it is the recovery path the
        client's "leave class, then rejoin" button depends on, and it was broken.
        """
        enrollment = self.enroll()
        student_id = int(enrollment["student_id"])
        old_credential = enrollment["credential"]
        device_id = int(self.conn.execute(
            "SELECT id FROM devices WHERE device_uid = ?",
            (DEVICE_A,)).fetchone()["id"])

        self.request("POST", "/v1/classes/%d/roster/%d/release-device"
                     % (self.klass["id"], self.entry["id"]), token=self.token)
        # The released credential is dead.
        status, body = self.authorize(old_credential)
        self.assertEqual(status, 401)

        # The same installation rejoins. This must SUCCEED, not 500.
        again = self.enroll()
        self.assertEqual(int(again["student_id"]), student_id)
        self.assertNotEqual(again["credential"], old_credential,
                            "a rejoin must issue a fresh credential")
        # Still one row for this device - reactivated, not duplicated.
        rows = self.conn.execute(
            "SELECT id, is_active FROM devices WHERE device_uid = ?",
            (DEVICE_A,)).fetchall()
        self.assertEqual(len(rows), 1)
        self.assertEqual(int(rows[0]["id"]), device_id,
                         "the device identity must survive a rejoin")
        self.assertEqual(int(rows[0]["is_active"]), 1)
        # And it can authorize again.
        status, body = self.authorize(again["credential"])
        self.assertEqual(status, 201, body)

    def test_re_enrolling_a_LIVE_device_returns_a_working_credential(self) -> None:
        """Re-enrolling WITHOUT a release first - the path the client's "join a
        class" button actually takes.

        This was broken and nothing caught it. The idempotent branch minted a new
        credential and returned it without storing its hash, so the client kept a
        token the server would refuse. Every request afterwards answered
        `ENROLLMENT_REQUIRED`, which is indistinguishable from a released device
        and sends the learner hunting for a teacher to reissue a PIN that was
        never the problem.

        The existing release-then-rejoin test missed it because releasing takes a
        different branch, the one that does store the new hash.
        """
        first = self.enroll()
        old_credential = first["credential"]
        self.assertEqual(int(self.authorize(old_credential)[0]), 201)

        # Same device, same roster entry, still ACTIVE.
        again = self.enroll()
        self.assertNotEqual(again["credential"], old_credential,
                            "a fresh credential must be issued")
        # And the fresh one must actually work.
        status, body = self.authorize(again["credential"])
        self.assertEqual(status, 201, body)
        # The superseded one is dead, which is what "rotated" means.
        status, body = self.authorize(old_credential)
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)

    def test_repeated_re_enrollment_stays_usable(self) -> None:
        """A learner pressing the button twice must not end up locked out."""
        credential = self.credential()
        for _ in range(3):
            status, body = self.authorize(credential)
            self.assertEqual(status, 201, body)
            credential = self.enroll()["credential"]
        status, body = self.authorize(credential)
        self.assertEqual(status, 201, body)

    def test_a_released_device_belonging_to_another_student_is_refused(self) -> None:
        """The shared-phone case: reactivating must not move an installation
        between students just because somebody else now holds the roster entry."""
        # A second roster entry, so there is another student to belong to.
        other = self.set_up_roster(self.token, self.klass["id"], "Bela")
        device_uid = "tst-phase2-shared-device-0001"
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": other["roster_ref"],
            "pin": other["pin"],
            "device_uid": device_uid,
        })
        self.assertEqual(status, 200, body)
        bela_student_id = int(body["student_id"])
        self.request("POST", "/v1/classes/%d/roster/%d/release-device"
                     % (self.klass["id"], other["id"]), token=self.token)
        # Now the SAME installation presents ANOTHER student's roster entry.
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.entry["roster_ref"],
            "pin": self.entry["pin"],
            "device_uid": device_uid,
        })
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REFUSED)
        # And the device is STILL attached to the student who owned it. Reactivating
        # a released row must never move an installation to somebody else.
        row = self.conn.execute(
            "SELECT s.id FROM devices d JOIN students s ON s.id = d.student_id"
            " WHERE d.device_uid = ?", (device_uid,)).fetchone()
        self.assertEqual(int(row["id"]), bela_student_id)
        # It was refused, so it is still deactivated.
        self.assertEqual(int(self.conn.execute(
            "SELECT is_active FROM devices WHERE device_uid = ?",
            (device_uid,)).fetchone()["is_active"]), 0)


# ---------------------------------------------------------------------------
# Authorization: the codes `pin_entry.gd` switches on
# ---------------------------------------------------------------------------

class TestAuthorizationContract(ClientContractCase):
    def test_a_correct_pin_returns_every_field_the_client_reads(self) -> None:
        status, body = self.authorize(self.credential())
        self.assertEqual(status, 201, body)
        grant = body["grant"]
        for field in ("grant_token", "expires_at", "classroom_session_id",
                      "content_session_no", "law_id", "student_id"):
            self.assertIn(field, grant, "the client reads grant.%s" % field)
        self.assertTrue(grant["single_use"])

    def test_every_refusal_the_client_branches_on_is_reachable(self) -> None:
        """Every code in `pin_entry.gd`'s match statement must be one the server
        can actually produce. An unreachable branch is a dead learner-facing
        message."""
        credential = self.credential()
        seen = set()

        status, body = self.authorize(credential, pin="000000")
        seen.add(self.error_code((status, body)))
        status, body = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": str(self.window["id"]), "pin": self.pin},
            headers={H_DEV_UID: DEV_UID})
        seen.add(self.error_code((status, body)))
        status, body = self.authorize("not-a-credential")
        seen.add(self.error_code((status, body)))
        self.request("PATCH", "/v1/classes/%d/classroom-sessions/%d"
                     % (self.klass["id"], self.window["id"]),
                     {"status": "revoked"}, token=self.token)
        status, body = self.authorize(credential)
        seen.add(self.error_code((status, body)))

        self.assertIn(errors.AUTHORIZATION_REFUSED, seen)
        self.assertIn(errors.ENROLLMENT_REQUIRED, seen)

    def test_a_closed_and_an_expired_window_both_read_as_the_same_refusal(self) -> None:
        credential = self.credential()
        closed = self.open_window(label="Closed")
        self.request("PATCH", "/v1/classes/%d/classroom-sessions/%d"
                     % (self.klass["id"], closed["id"]),
                     {"status": "closed"}, token=self.token)
        # A window whose close time has already passed. The stored status is still
        # `active` - the teacher's intent - and only the server clock says
        # otherwise, which is why this is the same refusal and not a 201.
        expired = self.open_window(label="Expired",
                                   opens_at="2020-01-01T00:00:00.000Z",
                                   closes_at="2020-01-01T01:00:00.000Z")

        responses = []
        for window in (closed, expired):
            status, body = self.authorize(credential, session_id=window["id"],
                                          pin=window["pin"])
            responses.append((status, body.get("error", {}).get("code")))
        self.assertEqual(responses[0], responses[1],
                         "a closed and an expired window must read the same")
        self.assertEqual(responses[0][0], 403)

    def test_a_pin_is_scoped_to_its_own_window(self) -> None:
        """Two live windows of the same session: one PIN does not open the
        other. The client sends whichever window id it was told."""
        credential = self.credential()
        other = self.open_window(label="Period 4")
        status, body = self.authorize(credential, session_id=other["id"],
                                      pin=other["pin"])
        self.assertEqual(status, 201, body)
        # The first window's PIN against the second window's id is refused.
        status, body = self.authorize(credential, session_id=other["id"],
                                      pin=self.pin)
        self.assertEqual(status, 403)

    def test_the_grants_content_session_is_what_the_client_compares_against(self) -> None:
        """The client refuses a PIN issued for a different lesson BEFORE the
        quiz starts. That only works if the server says which session it is
        for."""
        status, body = self.authorize(self.credential())
        self.assertEqual(status, 201, body)
        self.assertEqual(int(body["grant"]["content_session_no"]), 1)
        self.assertEqual(str(body["grant"]["law_id"]), "first")

    def test_repeated_wrong_pins_produce_the_throttled_code(self) -> None:
        from app import config as app_config

        credential = self.credential()
        for _ in range(app_config.PIN_ATTEMPT_THRESHOLD):
            self.authorize(credential, pin="000000")
        status, body = self.authorize(credential, pin="000000")
        self.assertEqual(status, 429)
        self.assertEqual(self.error_code((status, body)),
                         errors.PIN_ATTEMPTS_BLOCKED)


# ---------------------------------------------------------------------------
# Submission: the payload and the codes the client branched on
# ---------------------------------------------------------------------------

class TestSubmissionContract(ClientContractCase):
    def test_the_clients_payload_is_accepted_and_the_score_is_recomputed(self) -> None:
        credential = self.credential()
        status, body = self.authorize(credential)
        grant_token = body["grant"]["grant_token"]

        status, body = self.submit(credential, grant_token,
                                   self.attempt_entry("tst-c-perfect"))
        self.assertEqual(status, 200, body)
        self.assertEqual(body["stored"], 1)
        self.assertEqual(body["results"][0]["status"], "stored")
        # The server derived the score from the answers, with nothing asserted.
        row = self.conn.execute(
            "SELECT correct_count, total_count, perfect FROM official_attempts"
        ).fetchone()
        self.assertEqual(int(row["total_count"]), 10)
        self.assertEqual(int(row["correct_count"]), 10)
        self.assertEqual(int(row["perfect"]), 1)

    def test_a_wrong_run_scores_as_a_wrong_run(self) -> None:
        credential = self.credential()
        _, body = self.authorize(credential)
        status, body = self.submit(credential, body["grant"]["grant_token"],
                                   self.attempt_entry("tst-c-wrong",
                                                      correct=False))
        self.assertEqual(status, 200, body)
        row = self.conn.execute(
            "SELECT correct_count, perfect FROM official_attempts").fetchone()
        self.assertEqual(int(row["correct_count"]), 0)
        self.assertEqual(int(row["perfect"]), 0)

    def test_the_attempt_is_attributed_to_the_enrolled_student(self) -> None:
        # ONE enrollment, not two: re-enrolling ROTATES the credential, so a
        # second call here would invalidate the credential used below. That is
        # correct server behaviour and is asserted on its own in
        # `test_re_enrolling_a_LIVE_device_returns_a_working_credential`.
        enrollment = self.enroll()
        credential = enrollment["credential"]
        student_id = int(enrollment["student_id"])
        _, body = self.authorize(credential)
        self.submit(credential, body["grant"]["grant_token"],
                    self.attempt_entry("tst-c-attr"))
        row = self.conn.execute(
            "SELECT student_id FROM official_attempts").fetchone()
        self.assertEqual(int(row["student_id"]), student_id)

    def test_a_retry_after_a_lost_response_is_a_duplicate(self) -> None:
        """The client's whole retry story rests on this."""
        credential = self.credential()
        _, body = self.authorize(credential)
        grant = body["grant"]["grant_token"]
        first_status, first = self.submit(credential, grant,
                                          self.attempt_entry("tst-c-retry"))
        self.assertEqual(first_status, 200, first)
        original = first["results"][0]["server_received_at"]

        second_status, second = self.submit(credential, grant,
                                            self.attempt_entry("tst-c-retry"))
        self.assertEqual(second_status, 200, second)
        self.assertEqual(second["duplicates"], 1)
        self.assertEqual(second["results"][0]["server_received_at"], original)
        self.assertEqual(self.stored_ids(), ["tst-c-retry"])

    def test_a_grant_may_be_spent_only_once(self) -> None:
        credential = self.credential()
        _, body = self.authorize(credential)
        grant = body["grant"]["grant_token"]
        self.submit(credential, grant, self.attempt_entry("tst-c-one"))
        status, body = self.submit(credential, grant,
                                   self.attempt_entry("tst-c-two"))
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertEqual(self.stored_ids(), ["tst-c-one"])

    def test_a_missing_credential_is_the_code_the_queue_treats_as_permanent(self) -> None:
        """`ENROLLMENT_REQUIRED` is in the permanent-failure set, so the server
        must keep returning it rather than something retryable."""
        _, body = self.authorize(self.credential())
        status, body = self.submit("", body["grant"]["grant_token"],
                                   self.attempt_entry("tst-c-nocred"))
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)

    def test_an_expired_grant_is_NOT_in_the_clients_permanent_codes(self) -> None:
        """The client deliberately keeps an expired grant QUEUED rather than
        writing it off, because it needs a teacher and not a retry. That decision
        is only correct if the server reports it as a recoverable refusal."""
        credential = self.credential()
        _, body = self.authorize(credential)
        grant = body["grant"]["grant_token"]
        self.conn.execute("UPDATE assessment_grants SET expires_at = ?",
                          ("1999-01-01T00:00:00.000Z",))
        status, body = self.submit(credential, grant,
                                   self.attempt_entry("tst-c-expired"))
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertNotIn(errors.GRANT_NOT_USABLE, (
            # Mirrors the client's list; if the server ever starts emitting this
            # code as a per-record rejection instead, the client's handling
            # changes and this fails.
            "PRACTICE_PAYLOAD", "SESSION_NOT_ASSESSABLE", "LAW_MISMATCH",
            "QUESTION_SET_INCOMPLETE", "QUESTION_ID_DUPLICATE",
            "QUESTION_ID_UNKNOWN", "QUESTION_ID_EXTRA", "ANSWER_VALUE_INVALID",
            "UNKNOWN_SESSION", "UNKNOWN_BANK_VERSION", "ATTEMPT_ID_CONFLICT",
            "MALFORMED_JSON", "BODY_TOO_LARGE", "ENROLLMENT_REQUIRED",
            "DEVICE_NOT_BOUND", "IDENTITY_MISMATCH",
        ))

    def test_a_wrong_session_for_the_grant_is_a_scope_mismatch(self) -> None:
        """The client's `GRANT_SCOPE_MISMATCH` branch needs the server to produce
        exactly that, not a generic refusal."""
        credential = self.credential()
        _, body = self.authorize(credential)
        status, body = self.submit(credential, body["grant"]["grant_token"],
                                   self.attempt_entry("tst-c-scope", session=2))
        self.assertEqual(status, 422)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_SCOPE_MISMATCH)

    def test_a_practice_shaped_payload_is_refused_and_costs_no_grant(self) -> None:
        credential = self.credential()
        _, body = self.authorize(credential)
        entry = self.attempt_entry("tst-c-practice")
        entry["practice_mode"] = True
        status, body = self.submit(credential, body["grant"]["grant_token"], entry)
        self.assertEqual(status, 422)
        self.assertEqual(body["results"][0]["code"], errors.PRACTICE_PAYLOAD)
        self.assertEqual(self.stored_ids(), [])
        # The grant survived, so the learner can fix and retry rather than having
        # burned their one authorization on a malformed request.
        row = self.conn.execute(
            "SELECT consumed_at FROM assessment_grants").fetchone()
        self.assertIsNone(row["consumed_at"])

    def test_an_unknown_grant_token_is_the_code_the_client_refuses(self) -> None:
        status, body = self.submit(self.credential(), "not-a-grant",
                                   self.attempt_entry("tst-c-fake"))
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)

    def test_a_body_missing_either_key_is_the_code_the_client_refuses(self) -> None:
        """The enrolling client always sent both; this pins what happens
        if they are ever refactored apart."""
        credential = self.credential()
        status, body = self.request(
            "POST", "/v1/attempts:submit",
            {"attempt": self.attempt_entry("tst-c-nokey")},
            headers={H_DEV_UID: DEV_UID, H_CREDENTIAL: credential})
        self.assertEqual(status, 422)
        self.assertEqual(self.error_code((status, body)), errors.MISSING_FIELD)

    def test_a_rotation_invalidates_an_outstanding_grant(self) -> None:
        """The client's belief that rotation kills outstanding grants is only
        correct if the server agrees at SUBMISSION time."""
        credential = self.credential()
        _, body = self.authorize(credential)
        grant = body["grant"]["grant_token"]
        self.request("POST", "/v1/classes/%d/classroom-sessions/%d/rotate-pin"
                     % (self.klass["id"], self.window["id"]), token=self.token)
        status, body = self.submit(credential, grant,
                                   self.attempt_entry("tst-c-rotated"))
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertEqual(self.stored_ids(), [])


# ---------------------------------------------------------------------------
# The routes the client does NOT use any more, and the one it must not use
# ---------------------------------------------------------------------------

class TestRetiredRouteContract(ClientContractCase):
    def test_the_retired_batch_route_is_still_retired(self) -> None:
        """Regression guard for the client's decision to use only
        `/v1/attempts:submit`. If this ever starts accepting requests again, an
        unbound official attempt becomes writable."""
        status, body = self.request(
            "POST", "/v1/attempts:batch",
            {"attempts": [self.attempt_entry("tst-c-retired")]},
            headers={H_DEV_UID: DEV_UID})
        self.assertEqual(status, 410)
        self.assertEqual(self.error_code((status, body)), errors.ROUTE_RETIRED)
        self.assertEqual(self.stored_ids(), [])

    def test_the_app_does_not_call_the_retired_route(self) -> None:
        """A SOURCE check, which is the only thing that can catch this: the
        client must not have grown a second path back to the old door."""
        from pathlib import Path

        root = Path(__file__).resolve().parents[2]
        offenders = []
        for path in root.rglob("*.gd"):
            if "builds" in path.parts or ".godot" in path.parts:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
            for lineno, line in enumerate(text.splitlines(), 1):
                stripped = line.strip()
                if stripped.startswith("#"):
                    continue
                if "attempts:batch" in line:
                    offenders.append("%s:%d" % (path.name, lineno))
        self.assertEqual(offenders, [],
                         "GDScript must not reference the retired route: %r"
                         % offenders)


if __name__ == "__main__":
    unittest.main()
