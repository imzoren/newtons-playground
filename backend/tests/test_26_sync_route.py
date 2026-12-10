"""Phase 3C test 26: the queued ingestion route.

`POST /v1/attempts:sync` is the contract the device queue depends on, so these
tests drive it over real HTTP against a real server - the properties are about
what a queued client observes, not about a function's return value.

The two that matter most:

  - an unbound device is REFUSED, not silently accepted with weaker attribution
  - a retry after a lost response returns the ORIGINAL receipt time, because the
    server's clock is the authoritative ordering key and a retry must not mint a
    new one
"""

from __future__ import annotations

import unittest

from app import errors
from conftest import DEV_UID, HttpCase

DEVICE_A = "tst-sync-device-000000000000001"
DEVICE_B = "tst-sync-device-000000000000002"


class TestSyncRoute(HttpCase):
    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Sync")
        self.entry = self.set_up_roster(self.token, self.klass["id"], "Ana")
        # A second roster entry, for cross-student isolation checks.
        self.other_entry = self.set_up_roster(self.token, self.klass["id"], "Bela")

    # ------------------------------------------------------------- helpers
    def enroll(self, entry=None, device_uid: str = DEVICE_A) -> dict:
        entry = entry or self.entry
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": entry["roster_ref"],
            "pin": entry["pin"],
            "device_uid": device_uid,
        })
        self.assertEqual(status, 200, body)
        return body

    def sync(self, credential, body=None, attempt_id="tst-sync-a1",
             session: int = 1, device_uid: str | None = None):
        payload = self.batch_body(attempt_id=attempt_id, session=session)
        if device_uid is not None:
            payload["attempts"][0]["device_uid"] = device_uid
        return self.request(
            "POST", "/v1/attempts:sync", body if body is not None else payload,
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": credential or ""})

    def stored_attempt_ids(self) -> list:
        rows = self.conn.execute(
            "SELECT attempt_id FROM official_attempts ORDER BY id").fetchall()
        return [r["attempt_id"] for r in rows]

    # -- the headline property -------------------------------------------------
    def test_an_unbound_request_is_refused_not_downgraded(self) -> None:
        status, body = self.sync(credential=None)
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)
        # Nothing was stored. This is the whole point of the route existing.
        self.assertEqual(self.stored_attempt_ids(), [])

    def test_an_unknown_credential_is_refused(self) -> None:
        status, body = self.sync(credential="not-a-real-credential")
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)
        self.assertEqual(self.stored_attempt_ids(), [])

    def test_an_empty_credential_header_is_refused(self) -> None:
        status, body = self.sync(credential="")
        self.assertEqual(status, 401)

    # -- the happy path --------------------------------------------------------
    def test_an_enrolled_device_stores_and_acknowledges(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.sync(credential)
        self.assertEqual(status, 200)
        self.assertEqual(body["stored"], 1)
        self.assertEqual(body["acknowledged"], 1)
        self.assertTrue(body["results"][0]["server_received_at"])

    def test_the_attempt_is_attributed_to_the_enrolled_student(self) -> None:
        enrollment = self.enroll()
        self.sync(enrollment["credential"])
        row = self.conn.execute(
            "SELECT student_id FROM official_attempts").fetchone()
        self.assertEqual(int(row["student_id"]), int(enrollment["student_id"]))

    def test_the_server_receipt_time_is_supplied_by_the_server(self) -> None:
        # The client sends a client clock value that is deliberately absurd. It
        # must not reach the ordering key.
        payload = self.batch_body(attempt_id="tst-sync-a1")
        payload["attempts"][0]["client_taken_at_ms"] = 1
        enrollment = self.enroll()
        status, body = self.sync(enrollment["credential"], payload)
        self.assertEqual(status, 200)
        row = self.conn.execute(
            "SELECT client_taken_at_ms, server_received_at FROM official_attempts"
        ).fetchone()
        # Stored for display, never used for ordering.
        self.assertEqual(int(row["client_taken_at_ms"]), 1)
        self.assertNotIn("1970", row["server_received_at"])

    # -- retry safety ----------------------------------------------------------
    def test_a_retry_returns_the_original_receipt_time(self) -> None:
        """The lost-response case. The server committed; the client never heard."""
        enrollment = self.enroll()
        first_status, first_body = self.sync(enrollment["credential"])
        self.assertEqual(first_status, 200)
        original = first_body["results"][0]["server_received_at"]

        # The response was lost. The client retries the identical payload.
        second_status, second_body = self.sync(enrollment["credential"])
        self.assertEqual(second_status, 200)
        self.assertEqual(second_body["duplicates"], 1)
        self.assertEqual(second_body["stored"], 0)
        # And it is acknowledged, because the row does exist.
        self.assertEqual(second_body["acknowledged"], 1)
        # The receipt time is the ORIGINAL, not a fresh one: the retry did not
        # become a new event, and server time stays authoritative.
        self.assertEqual(second_body["results"][0]["server_received_at"], original)
        # Exactly one row. A retry must never duplicate an official attempt.
        self.assertEqual(len(self.stored_attempt_ids()), 1)

    def test_many_retries_never_duplicate(self) -> None:
        enrollment = self.enroll()
        for _ in range(5):
            self.sync(enrollment["credential"])
        self.assertEqual(len(self.stored_attempt_ids()), 1)

    def test_a_different_payload_under_the_same_id_conflicts(self) -> None:
        enrollment = self.enroll()
        self.sync(enrollment["credential"], attempt_id="tst-sync-a1")
        status, body = self.sync(enrollment["credential"],
                                 attempt_id="tst-sync-a1", session=1)
        # Identical payload -> duplicate, not conflict.
        self.assertEqual(status, 200)
        self.assertEqual(body["duplicates"], 1)

        # Now the SAME id with genuinely different answers. That is a conflict,
        # and it is a 409 for the whole request: an official record is never
        # rewritten by a later submission.
        payload = self.batch_body(attempt_id="tst-sync-a1", correct=False)
        status, body = self.request(
            "POST", "/v1/attempts:sync", payload,
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 409)
        self.assertEqual(self.error_code((status, body)),
                         errors.ATTEMPT_ID_CONFLICT)
        self.assertEqual(len(self.stored_attempt_ids()), 1)

    def test_a_conflict_leaves_the_stored_row_untouched(self) -> None:
        enrollment = self.enroll()
        payload = self.batch_body(attempt_id="tst-sync-a1")
        self.sync(enrollment["credential"], payload)
        before = self.conn.execute(
            "SELECT correct_count, server_received_at FROM official_attempts"
        ).fetchone()
        conflicting = self.batch_body(attempt_id="tst-sync-a1", correct=False)
        self.request("POST", "/v1/attempts:sync", conflicting,
                     headers={"X-Dev-Student-UID": DEV_UID,
                              "X-Device-Credential": enrollment["credential"]})
        after = self.conn.execute(
            "SELECT correct_count, server_received_at FROM official_attempts"
        ).fetchone()
        self.assertEqual(dict(before), dict(after))

    # -- identity --------------------------------------------------------------
    def test_a_bound_device_may_not_report_another_device_uid(self) -> None:
        enrollment = self.enroll()
        status, body = self.sync(enrollment["credential"],
                                 attempt_id="tst-sync-xdev",
                                 device_uid=DEVICE_B)
        self.assertEqual(body["rejected"], 1)
        self.assertEqual(body["results"][0]["code"], errors.IDENTITY_MISMATCH)
        self.assertEqual(body["acknowledged"], 0)
        self.assertEqual(self.stored_attempt_ids(), [])

    def test_a_client_supplied_student_uid_does_not_choose_the_student(self) -> None:
        """A `student_uid` in the body must not influence attribution.

        Rewritten in Phase 2.5. The original refused the record when the body's
        `student_uid` disagreed with the `X-Dev-Student-UID` header - agreement
        between two values the CLIENT supplied, which establishes nothing. It
        also meant a confused or tampered client lost a perfectly good attempt.

        Now the claim is simply not used. The record is stored, and what is
        stored is the server's own handle for the student the CREDENTIAL is
        bound to. That is a stronger assertion than the old one: it does not
        merely check that a bad request was rejected, it checks what actually
        landed in the row.
        """
        enrollment = self.enroll()
        assigned = self.conn.execute(
            "SELECT student_uid FROM students WHERE id = ?",
            (enrollment["student_id"],)).fetchone()["student_uid"]
        payload = self.batch_body(attempt_id="tst-sync-impersonate")
        payload["attempts"][0]["student_uid"] = "somebody-elses-handle"
        status, body = self.sync(enrollment["credential"], payload)
        self.assertEqual(body["stored"], 1)
        self.assertEqual(self.stored_attempt_ids(), ["tst-sync-impersonate"])
        row = self.conn.execute(
            "SELECT student_uid, student_id FROM official_attempts "
            "WHERE attempt_id = ?", ("tst-sync-impersonate",)).fetchone()
        # The client's handle was ignored, not obeyed...
        self.assertNotEqual(row["student_uid"], "somebody-elses-handle")
        # ...the server's was stored...
        self.assertEqual(row["student_uid"], assigned)
        # ...and the authoritative link is the credential's student.
        self.assertEqual(int(row["student_id"]),
                         int(enrollment["student_id"]))

    def test_a_client_supplied_student_id_is_ignored_entirely(self) -> None:
        """A body that names a `student_id` must not influence attribution."""
        enrollment = self.enroll()
        payload = self.batch_body(attempt_id="tst-sync-named")
        payload["attempts"][0]["student_id"] = 9999
        status, body = self.sync(enrollment["credential"], payload)
        self.assertEqual(body["stored"], 1)
        row = self.conn.execute(
            "SELECT student_id FROM official_attempts").fetchone()
        # The server's own binding won, not the body's claim.
        self.assertEqual(int(row["student_id"]), int(enrollment["student_id"]))

    def test_the_header_student_uid_is_stored_but_does_not_decide_identity(self) -> None:
        """The stored pseudonym is the SERVER's, and it came from the credential.

        Renamed behaviour, rewritten in Phase 2.5. The original asserted that
        `X-Dev-Student-UID` was stored verbatim, with the rationale that it "is
        kept for continuity with Phase 3A". That was the defect: a value the
        client chose was persisted onto an official record and read back.

        The continuity argument is better served by the server assigning a
        stable handle once, at enrollment, than by copying whatever the client
        says on each request - a client can change its claim between requests,
        which is precisely what made the old behaviour unsafe.
        """
        enrollment = self.enroll()
        assigned = self.conn.execute(
            "SELECT student_uid FROM students WHERE id = ?",
            (enrollment["student_id"],)).fetchone()["student_uid"]
        self.sync(enrollment["credential"])
        row = self.conn.execute(
            "SELECT student_uid, student_id FROM official_attempts").fetchone()
        self.assertEqual(row["student_uid"], assigned)
        self.assertNotEqual(row["student_uid"], DEV_UID)
        self.assertEqual(int(row["student_id"]), int(enrollment["student_id"]))

    def test_two_students_stay_two_students(self) -> None:
        ana = self.enroll(self.entry, DEVICE_A)
        bela = self.enroll(self.other_entry, DEVICE_B)
        self.assertNotEqual(ana["student_id"], bela["student_id"])
        self.sync(ana["credential"], attempt_id="tst-sync-ana")
        self.sync(bela["credential"], attempt_id="tst-sync-bela")
        rows = self.conn.execute(
            "SELECT student_id FROM official_attempts ORDER BY attempt_id"
        ).fetchall()
        self.assertEqual([int(r["student_id"]) for r in rows],
                         sorted([int(ana["student_id"]),
                                 int(bela["student_id"])]))

    def test_one_students_credential_cannot_write_as_another(self) -> None:
        """The cross-student isolation check, from the queue's point of view."""
        ana = self.enroll(self.entry, DEVICE_A)
        bela = self.enroll(self.other_entry, DEVICE_B)
        # Bela's roster reference and PIN would be needed to enroll as Ana.
        # Holding Ana's credential is not enough: the stored attempt must land
        # on Ana, never on Bela.
        self.sync(ana["credential"], attempt_id="tst-sync-ana2")
        rows = self.conn.execute(
            "SELECT attempt_id, student_id FROM official_attempts").fetchall()
        self.assertEqual(len(rows), 1)
        self.assertEqual(int(rows[0]["student_id"]), int(ana["student_id"]))

    def test_a_released_device_cannot_write_afterwards(self) -> None:
        enrollment = self.enroll()
        self.sync(enrollment["credential"], attempt_id="tst-sync-before")
        self.request("POST", "/v1/classes/%d/roster/%d/release-device"
                     % (self.klass["id"], self.entry["id"]), token=self.token)
        # The credential the queue still holds is now dead.
        status, body = self.sync(enrollment["credential"],
                                 attempt_id="tst-sync-after")
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)
        # And the learner's history is untouched by the release.
        self.assertEqual(self.stored_attempt_ids(), ["tst-sync-before"])

    def test_a_closed_class_still_accepts_from_an_enrolled_device(self) -> None:
        """Enrollment status gates ENROLLING, not writing.

        A learner who took a run before the teacher closed enrollment must still
        be able to get it recorded. Refusing here would lose an official attempt
        that already happened.
        """
        enrollment = self.enroll()
        self.request("PATCH", "/v1/classes/%d" % self.klass["id"],
                     {"enrollment_status": "closed"}, token=self.token)
        status, body = self.sync(enrollment["credential"])
        self.assertEqual(status, 200)
        self.assertEqual(body["stored"], 1)

    # -- batch behaviour -------------------------------------------------------
    def test_a_partial_batch_acknowledges_only_what_stored(self) -> None:
        enrollment = self.enroll()
        good = self.batch_body(attempt_id="tst-sync-good")["attempts"][0]
        bad = self.batch_body(attempt_id="tst-sync-bad")["attempts"][0]
        bad["session"] = 5  # the empty placeholder session, always refused
        status, body = self.request(
            "POST", "/v1/attempts:sync", {"attempts": [good, bad]},
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 207)
        self.assertEqual(body["stored"], 1)
        self.assertEqual(body["rejected"], 1)
        # ONE acknowledged, not two: the client must only forget the stored one.
        self.assertEqual(body["acknowledged"], 1)
        self.assertEqual(self.stored_attempt_ids(), ["tst-sync-good"])

    def test_the_acknowledged_ids_are_exactly_the_stored_and_duplicate_ones(self) -> None:
        enrollment = self.enroll()
        first = self.batch_body(attempt_id="tst-sync-p1")["attempts"][0]
        second = self.batch_body(attempt_id="tst-sync-p2")["attempts"][0]
        status, body = self.request(
            "POST", "/v1/attempts:sync", {"attempts": [first, second]},
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(body["acknowledged"], 2)
        # Re-send the same batch: both are duplicates, both acknowledged, and
        # still exactly two rows.
        status, body = self.request(
            "POST", "/v1/attempts:sync", {"attempts": [first, second]},
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(body["duplicates"], 2)
        self.assertEqual(body["acknowledged"], 2)
        self.assertEqual(len(self.stored_attempt_ids()), 2)

    def test_a_wholly_rejected_batch_acknowledges_nothing(self) -> None:
        enrollment = self.enroll()
        bad = self.batch_body(attempt_id="tst-sync-allbad")["attempts"][0]
        bad["session"] = 5
        status, body = self.request(
            "POST", "/v1/attempts:sync", {"attempts": [bad]},
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 422)
        self.assertEqual(body["acknowledged"], 0)

    # -- practice exclusion ----------------------------------------------------
    def test_a_practice_shaped_payload_is_refused_by_the_queued_route(self) -> None:
        enrollment = self.enroll()
        payload = self.batch_body(attempt_id="tst-sync-practice")
        payload["attempts"][0]["practice_mode"] = True
        status, body = self.request(
            "POST", "/v1/attempts:sync", payload,
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(body["rejected"], 1)
        self.assertEqual(body["results"][0]["code"], errors.PRACTICE_PAYLOAD)
        self.assertEqual(self.stored_attempt_ids(), [])

    # -- protocol --------------------------------------------------------------
    def test_the_route_requires_a_credential_and_ignores_the_identity_header(self) -> None:
        """Identity comes from the CREDENTIAL, so no header is needed.

        Rewritten in Phase 2.5. The original required `X-Dev-Student-UID` and
        returned 401 without it - which made a client-supplied identity look
        necessary, and it was the header that was then trusted.

        The contract is now the other way round: a valid credential IS the
        identity, the header is optional and ignored, and a request carrying
        neither is refused. Both halves are asserted, because "the header is
        ignored" is only safe while "the credential is still required".
        """
        enrollment = self.enroll()
        # No X-Dev-Student-UID at all: the credential alone must be enough.
        status, body = self.request(
            "POST", "/v1/attempts:sync", self.batch_body(),
            headers={"X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 200, body)
        self.assertEqual(body["stored"], 1)

        # And with neither, it is still refused. The header is optional, not
        # the credential.
        status, body = self.request(
            "POST", "/v1/attempts:sync", self.batch_body(attempt_id="tst-no-id"),
            headers={})
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)

    def test_an_empty_batch_is_refused(self) -> None:
        enrollment = self.enroll()
        status, body = self.request(
            "POST", "/v1/attempts:sync", {"attempts": []},
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 422)

    def test_a_malformed_body_is_refused(self) -> None:
        enrollment = self.enroll()
        status, body = self.request(
            "POST", "/v1/attempts:sync", {"nope": True},
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 422)

    def test_the_phase_3a_route_is_now_retired(self) -> None:
        """The regression guard for the Phase 1 decision to CLOSE the route.

        Phase 3C added `/v1/attempts:sync` but deliberately left Phase 3A's
        `/v1/attempts:batch` open, on the reasoning that it was 3A's documented
        contract and the queue was merely the better door. Phase 1 reversed that:
        a better door is not a locked one, and a route that accepts an official
        attempt attributed to a `student_uid` the caller merely claimed is a hole
        next to the wall that was built to fill it. The route now answers 410.
        """
        status, body = self.request(
            "POST", "/v1/attempts:batch", self.batch_body(),
            headers={"X-Dev-Student-UID": DEV_UID})
        self.assertEqual(status, 410)
        self.assertEqual(self.error_code((status, body)), errors.ROUTE_RETIRED)
        row = self.conn.execute("SELECT student_id FROM official_attempts"
                                ).fetchone()
        self.assertIsNone(row)

    def test_the_retired_route_stores_nothing_even_when_bound(self) -> None:
        """A live credential must not be a way back into the retired route."""
        enrollment = self.enroll()
        status, body = self.request(
            "POST", "/v1/attempts:batch", self.batch_body(),
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": enrollment["credential"]})
        self.assertEqual(status, 410)
        self.assertEqual(self.stored_attempt_ids(), [])

    def test_the_two_routes_coexist_on_the_same_database(self) -> None:
        """The queued route is untouched by the retirement."""
        enrollment = self.enroll()
        self.sync(enrollment["credential"], attempt_id="tst-sync-q1")
        status, body = self.request(
            "POST", "/v1/attempts:batch",
            self.batch_body(attempt_id="tst-sync-q2"),
            headers={"X-Dev-Student-UID": DEV_UID})
        self.assertEqual(status, 410)
        self.assertEqual(self.stored_attempt_ids(), ["tst-sync-q1"])
        row = self.conn.execute(
            "SELECT student_id FROM official_attempts").fetchone()
        self.assertEqual(int(row["student_id"]), int(enrollment["student_id"]))


if __name__ == "__main__":
    unittest.main()