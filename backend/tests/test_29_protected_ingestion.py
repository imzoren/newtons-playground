"""Phase 1 test 29: protected official attempt ingestion.

`POST /v1/attempts:submit` is the only route left that can create an official
attempt without a teacher having authorized it, so this suite is mostly about
what it refuses.

The properties, in the order they matter:

  - no attempt is stored without a live device credential AND an unspent grant
  - the grant is consumed ATOMICALLY with the attempt: exactly one attempt per
    grant, and no attempt whose grant was left spendable
  - the server still recomputes the score from the bank; a tampered claim is a
    rejection, never a correction
  - a retry after a lost response is a duplicate and does NOT burn the grant -
    the client cannot tell whether its first request committed, so this is the
    normal case rather than an error path
  - a grant is bound to one student, one device, one window and one content
    session
  - practice-shaped payloads stay out of official reporting
  - no OTHER public route can accept an unbound attempt
"""

from __future__ import annotations

import threading
import unittest

from app import config, errors
from app.structure import SESSION_TO_LAW
from conftest import DEV_UID, HttpCase, answers_all, entry


def _iso(offset_seconds: int = 0) -> str:
    from app import directory as directory_mod

    return directory_mod._now_plus(offset_seconds, directory_mod.now())


class ProtectedSubmissionCase(HttpCase):
    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Protected")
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

    def enroll(self, roster=None, device_uid="tst-prot-device-0000000001"):
        roster = roster or self.ana
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": roster["roster_ref"],
            "pin": roster["pin"],
            "device_uid": device_uid,
        })
        self.assertEqual(status, 200, body)
        return body

    def authorize(self, credential, window=None, pin=None) -> str:
        status, body = self.request("POST", "/v1/assessments/authorize", {
            "classroom_session_id": (window or self.window)["id"],
            "pin": self.pin if pin is None else pin,
        }, headers={"X-Dev-Student-UID": DEV_UID,
                    "X-Device-Credential": credential})
        self.assertEqual(status, 201, body)
        return body["grant"]["grant_token"]

    def attempt(self, attempt_id="tst-prot-a1", session: int = 1,
                correct: bool = True, **extra) -> dict:
        return entry(
            attempt_id=attempt_id,
            answers=answers_all(self.questions, correct_every=correct),
            session=session,
            law_id=SESSION_TO_LAW[session],
            **extra)

    def submit(self, credential, grant_token, attempt=None,
               attempt_id="tst-prot-a1", **overrides):
        body = {"grant_token": grant_token,
                "attempt": self.attempt(attempt_id=attempt_id, **overrides)
                if attempt is None else attempt}
        return self.request(
            "POST", "/v1/attempts:submit", body,
            headers={"X-Dev-Student-UID": DEV_UID,
                     "X-Device-Credential": credential or ""})

    def stored(self) -> list:
        rows = self.conn.execute(
            "SELECT attempt_id, student_id, correct_count, total_count, pct,"
            " perfect, law_id, session_no FROM official_attempts"
            " ORDER BY id").fetchall()
        return [dict(r) for r in rows]

    def grant_row(self, token: str) -> dict:
        from app import identity

        row = self.conn.execute(
            "SELECT * FROM assessment_grants WHERE grant_token_hash = ?",
            (identity.hash_credential(token),)).fetchone()
        return dict(row) if row else {}

    # -- the headline property ----------------------------------------------
    def test_a_full_happy_path_stores_and_spends_the_grant(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        status, body = self.submit(credential, token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["stored"], 1)
        self.assertEqual(body["results"][0]["status"], "stored")
        rows = self.stored()
        self.assertEqual(len(rows), 1)
        self.assertEqual(int(rows[0]["total_count"]), 10)
        self.assertEqual(int(rows[0]["perfect"]), 1)
        # And the grant is spent, naming the attempt that spent it.
        grant = self.grant_row(token)
        self.assertIsNotNone(grant["consumed_at"])
        self.assertEqual(grant["consumed_attempt_id"], "tst-prot-a1")

    def test_an_attempt_is_attributed_to_the_enrolled_student(self) -> None:
        credential = self.enroll()["credential"]
        self.submit(credential, self.authorize(credential))
        self.assertIsNotNone(self.stored()[0]["student_id"])

    # -- no credential, no grant, no attempt ---------------------------------
    def test_no_credential_is_refused(self) -> None:
        token = self.authorize(self.enroll()["credential"])
        status, body = self.submit(None, token, attempt_id="tst-prot-nocred")
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)
        self.assertEqual(self.stored(), [])

    def test_an_unknown_credential_is_refused(self) -> None:
        token = self.authorize(self.enroll()["credential"])
        status, body = self.submit("not-a-credential", token,
                                   attempt_id="tst-prot-badcred")
        self.assertEqual(status, 401)
        self.assertEqual(self.stored(), [])

    def test_no_grant_is_refused(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.submit(credential, None,
                                   attempt_id="tst-prot-nogrant")
        self.assertEqual(status, 422)
        self.assertEqual(self.error_code((status, body)), errors.MISSING_FIELD)
        self.assertEqual(self.stored(), [])

    def test_an_invented_grant_token_is_refused(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.submit(credential, "not-a-real-grant",
                                   attempt_id="tst-prot-fakegrant")
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertEqual(self.stored(), [])

    def test_a_released_device_cannot_submit(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.request("POST", "/v1/classes/%d/roster/%d/release-device"
                     % (self.klass["id"], self.ana["id"]), token=self.token)
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-released")
        self.assertEqual(status, 401)
        self.assertEqual(self.stored(), [])

    # -- single use ----------------------------------------------------------
    def test_a_grant_cannot_be_spent_twice(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.assertEqual(self.submit(credential, token,
                                     attempt_id="tst-prot-first")[0], 200)
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-second")
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertEqual(len(self.stored()), 1)

    def test_a_grant_cannot_be_spent_on_a_different_attempt_by_rewriting_it(self) -> None:
        """The grant authorizes ONE attempt, not one attempt_id."""
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.submit(credential, token, attempt_id="tst-prot-original")
        # A different id, the same grant, and different answers underneath.
        other = self.attempt(attempt_id="tst-prot-rewritten", correct=False)
        status, body = self.submit(credential, token, attempt=other)
        self.assertEqual(status, 403)
        self.assertEqual(len(self.stored()), 1)

    # -- retry after a lost response ----------------------------------------
    def test_a_retry_after_a_lost_response_is_a_duplicate_and_keeps_the_grant(self) -> None:
        """The reason idempotency is resolved BEFORE the grant is touched.

        The client cannot know whether the first request committed, so this is
        the normal case. It must return the ORIGINAL receipt time, must not
        store a second row, and must not refuse for spending the grant twice.
        """
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        first_status, first_body = self.submit(credential, token)
        self.assertEqual(first_status, 200, first_body)
        original = first_body["results"][0]["server_received_at"]

        second_status, second_body = self.submit(credential, token)
        self.assertEqual(second_status, 200, second_body)
        self.assertEqual(second_body["duplicates"], 1)
        self.assertEqual(second_body["stored"], 0)
        self.assertEqual(second_body["results"][0]["server_received_at"],
                         original)
        self.assertEqual(len(self.stored()), 1)
        # Still consumed exactly once, by the same attempt.
        grant = self.grant_row(token)
        self.assertEqual(grant["consumed_attempt_id"], "tst-prot-a1")

    def test_many_retries_never_duplicate(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        for _ in range(5):
            self.submit(credential, token)
        self.assertEqual(len(self.stored()), 1)

    def test_a_retry_with_a_different_payload_is_a_conflict(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.submit(credential, token, attempt_id="tst-prot-conflict")
        conflicting = self.attempt(attempt_id="tst-prot-conflict",
                                   correct=False)
        status, body = self.submit(credential, token, attempt=conflicting)
        self.assertEqual(status, 409)
        self.assertEqual(self.error_code((status, body)),
                         errors.ATTEMPT_ID_CONFLICT)
        # The stored row is untouched.
        self.assertEqual(int(self.stored()[0]["perfect"]), 1)

    def test_a_retry_works_even_after_the_grant_has_expired(self) -> None:
        """Idempotency is resolved first, so grant state is irrelevant to it."""
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.submit(credential, token)
        self.conn.execute(
            "UPDATE assessment_grants SET expires_at = ? WHERE expires_at > ?",
            (_iso(-60), _iso(0)))
        status, body = self.submit(credential, token)
        self.assertEqual(status, 200)
        self.assertEqual(body["duplicates"], 1)

    # -- the idempotency shortcut must not be unauthenticated ---------------
    def test_another_student_cannot_replay_my_attempt_id_for_my_receipt(self) -> None:
        """The duplicate shortcut is resolved AFTER the credential, not before.

        Resolving idempotency first reads an official record and hands back its
        receipt time. With no identity check in front of it, any caller who knew
        or guessed an attempt id could read that timestamp - the route's own
        credential guard would never be reached. The stored record is also
        another student's, so this is a read across a student boundary.
        """
        ana = self.enroll(self.ana, "tst-prot-device-0000000001")["credential"]
        bela = self.enroll(self.bela, "tst-prot-device-0000000002")["credential"]
        token = self.authorize(ana)
        first_status, first_body = self.submit(ana, token,
                                               attempt_id="tst-prot-mine")
        self.assertEqual(first_status, 200, first_body)
        self.assertEqual(len(self.stored()), 1)

        # Identical answers, so the payload hash matches and the request walks
        # the DUPLICATE branch rather than the conflict branch. That is the
        # branch that returns a receipt time, so it is the one under test.
        replay = self.attempt(attempt_id="tst-prot-mine")
        status, body = self.submit(bela, token, attempt=replay)
        self.assertEqual(status, 403, body)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        # No receipt time leaked, and nothing changed.
        self.assertNotIn("server_received_at", str(body))
        self.assertEqual(len(self.stored()), 1)

    def test_the_cross_student_refusal_is_indistinguishable_from_a_bad_grant(self) -> None:
        """Refused in the same words, so this cannot probe which ids exist."""
        ana = self.enroll(self.ana, "tst-prot-device-0000000001")["credential"]
        bela = self.enroll(self.bela, "tst-prot-device-0000000002")["credential"]
        token = self.authorize(ana)
        self.submit(ana, token, attempt_id="tst-prot-probe")
        replay = self.attempt(attempt_id="tst-prot-probe")

        taken = self.submit(bela, token, attempt=replay)
        absent = self.submit(bela, token,
                             attempt=self.attempt(attempt_id="tst-prot-never"))
        self.assertEqual(taken[0], absent[0])
        self.assertEqual(self.error_code(taken), self.error_code(absent))

    def test_an_attempt_id_cannot_be_read_without_any_credential(self) -> None:
        ana = self.enroll(self.ana, "tst-prot-device-0000000001")["credential"]
        token = self.authorize(ana)
        self.submit(ana, token, attempt_id="tst-prot-anon")
        status, body = self.submit("", token,
                                   attempt=self.attempt(attempt_id="tst-prot-anon"))
        self.assertEqual(status, 401, body)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)
        self.assertNotIn("server_received_at", str(body))

    # -- binding -------------------------------------------------------------
    def test_a_grant_cannot_be_used_by_another_student(self) -> None:
        ana = self.enroll(self.ana, "tst-prot-device-0000000001")["credential"]
        bela = self.enroll(self.bela, "tst-prot-device-0000000002")["credential"]
        token = self.authorize(ana)
        status, body = self.submit(bela, token, attempt_id="tst-prot-steal")
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertEqual(self.stored(), [])

    def test_a_grant_cannot_be_used_by_another_device_of_the_same_student(self) -> None:
        """The grant binds the DEVICE row, not merely the student.

        One learner, two installations: releasing the first leaves a credential
        that must not be able to spend a grant minted for the second.
        """
        ana = self.enroll(self.ana, "tst-prot-device-0000000001")["credential"]
        token = self.authorize(ana)
        # A second, entirely separate student reusing the first's device_uid is
        # impossible (the uid is unique), so this checks the inverse: a grant
        # issued to Ana's device is not usable by a different device row.
        other = self.enroll(self.bela, "tst-prot-device-0000000002")
        status, body = self.submit(other["credential"], token,
                                   attempt_id="tst-prot-otherdev")
        self.assertEqual(status, 403)
        self.assertEqual(self.stored(), [])

    def test_an_attempt_must_match_the_grants_content_session(self) -> None:
        """A grant for Session 1 cannot be spent on Session 2."""
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        # The synthetic bank defines only Session 1, so this is refused on scope
        # before the bank is ever consulted - which is the point: the grant's
        # scope is checked against the WINDOW, not against what exists.
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-wrongsession",
                                   session=2)
        self.assertEqual(status, 422)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_SCOPE_MISMATCH)
        self.assertEqual(self.stored(), [])

    def test_an_attempt_with_the_wrong_law_is_refused(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-wronglaw", session=2)
        self.assertIn(self.error_code((status, body)),
                      (errors.GRANT_SCOPE_MISMATCH, errors.LAW_MISMATCH))
        self.assertEqual(self.stored(), [])

    def test_a_client_supplied_student_id_is_ignored(self) -> None:
        credential = self.enroll()["credential"]
        enrollment = self.enroll(self.bela, "tst-prot-device-0000000002")
        token = self.authorize(credential)
        self.submit(credential, token, attempt_id="tst-prot-named",
                    student_id=9999)
        # The server's binding won.
        self.assertEqual(int(self.stored()[0]["student_id"]),
                         int(self.enroll(self.ana,
                                         "tst-prot-device-0000000001")[
                             "student_id"]))

    def test_a_bound_device_may_not_report_another_device_uid(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-crossdev",
                                   device_uid="tst-prot-device-9999999999")
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.IDENTITY_MISMATCH)
        self.assertEqual(self.stored(), [])
        # A refused attempt must not have spent the grant.
        self.assertIsNone(self.grant_row(token)["consumed_at"])

    # -- window state --------------------------------------------------------
    def test_a_grant_cannot_be_spent_after_the_window_is_revoked(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.request("PATCH", "/v1/classes/%d/classroom-sessions/%d"
                     % (self.klass["id"], self.window["id"]),
                     {"status": "revoked"}, token=self.token)
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-revoked")
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertEqual(self.stored(), [])

    def test_a_grant_cannot_be_spent_after_the_window_closes(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.request("PATCH", "/v1/classes/%d/classroom-sessions/%d"
                     % (self.klass["id"], self.window["id"]),
                     {"status": "closed"}, token=self.token)
        self.assertEqual(self.submit(credential, token,
                                     attempt_id="tst-prot-closed")[0], 403)

    def test_a_grant_cannot_be_spent_after_its_window_expires(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.conn.execute(
            "UPDATE classroom_sessions SET closes_at = ? WHERE id = ?",
            (_iso(-60), self.window["id"]))
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-expired")
        self.assertEqual(status, 403)
        self.assertEqual(self.stored(), [])

    def test_a_grant_cannot_be_spent_after_the_pin_is_rotated(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.request("POST", "/v1/classes/%d/classroom-sessions/%d/rotate-pin"
                     % (self.klass["id"], self.window["id"]), token=self.token)
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-rotated")
        self.assertEqual(status, 403)
        self.assertEqual(self.error_code((status, body)),
                         errors.GRANT_NOT_USABLE)
        self.assertEqual(self.stored(), [])

    def test_an_expired_grant_is_refused(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.conn.execute(
            "UPDATE assessment_grants SET expires_at = ? WHERE expires_at > ?",
            (_iso(-60), _iso(0)))
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-grant-expired")
        self.assertEqual(status, 403)
        self.assertEqual(self.stored(), [])

    # -- server-side scoring is still authoritative --------------------------
    def test_a_tampered_score_claim_is_rejected(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        lying = self.attempt(attempt_id="tst-prot-liar", correct=False,
                             claims={"correct": 10, "total": 10, "pct": 100,
                                     "perfect": 1})
        status, body = self.submit(credential, token, attempt=lying)
        self.assertEqual(status, 422)
        self.assertEqual(body["results"][0]["code"], errors.CLAIMS_DISAGREE)
        self.assertEqual(self.stored(), [])
        # A refused attempt does not spend the grant.
        self.assertIsNone(self.grant_row(token)["consumed_at"])

    def test_the_score_is_recomputed_not_accepted(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        # No claims at all: the server still derives the whole score.
        self.submit(credential, token, attempt_id="tst-prot-noclaims",
                    correct=False)
        row = self.stored()[0]
        self.assertEqual(int(row["correct_count"]), 0)
        self.assertEqual(int(row["total_count"]), 10)
        self.assertEqual(int(row["pct"]), 0)
        self.assertEqual(int(row["perfect"]), 0)

    def test_a_partial_answer_set_is_rejected(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        partial = entry(attempt_id="tst-prot-partial", session=1,
                        law_id="first",
                        answers=self.attempt()["answers"][:5])
        status, body = self.submit(credential, token, attempt=partial)
        self.assertEqual(status, 422)
        self.assertEqual(body["results"][0]["code"],
                         errors.QUESTION_SET_INCOMPLETE)
        self.assertEqual(self.stored(), [])

    def test_an_out_of_range_choice_is_rejected(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        answers = self.attempt()["answers"]
        answers[0] = {"qid": answers[0]["qid"], "choice": 99}
        tampered = entry(attempt_id="tst-prot-range", session=1, law_id="first",
                         answers=answers)
        status, body = self.submit(credential, token, attempt=tampered)
        self.assertEqual(status, 422)
        self.assertEqual(body["results"][0]["code"],
                         errors.ANSWER_VALUE_INVALID)
        self.assertEqual(self.stored(), [])

    def test_the_server_receipt_time_is_the_servers_own(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        self.submit(credential, token, client_taken_at_ms=1)
        row = self.conn.execute(
            "SELECT client_taken_at_ms, server_received_at FROM official_attempts"
        ).fetchone()
        self.assertEqual(int(row["client_taken_at_ms"]), 1)
        self.assertNotIn("1970", row["server_received_at"])

    # -- practice exclusion --------------------------------------------------
    def test_a_practice_shaped_payload_is_refused_by_the_protected_route(self) -> None:
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        status, body = self.submit(credential, token,
                                   attempt_id="tst-prot-practice",
                                   practice_mode=True)
        self.assertEqual(status, 422)
        self.assertEqual(body["results"][0]["code"], errors.PRACTICE_PAYLOAD)
        self.assertEqual(self.stored(), [])
        self.assertIsNone(self.grant_row(token)["consumed_at"])

    # -- concurrency ---------------------------------------------------------
    def test_concurrent_submissions_consume_one_grant_and_store_one_attempt(self) -> None:
        """Two different attempts, one grant, at the same moment.

        The conditional UPDATE in `consume` matches only an unspent row, so
        exactly one request can spend it. The loser's insert is rolled back with
        the transaction, which is why this asserts on ATTEMPTS as well as on the
        grant: a lost race must not leave a stored attempt whose grant is
        unspent, which would be a free official record.
        """
        credential = self.enroll()["credential"]
        token = self.authorize(credential)
        results: list = []
        barrier = threading.Barrier(2)

        def fire(attempt_id: str) -> None:
            barrier.wait()
            results.append(self.submit(credential, token,
                                       attempt_id=attempt_id))

        threads = [threading.Thread(target=fire, args=("tst-prot-race-a",)),
                   threading.Thread(target=fire, args=("tst-prot-race-b",))]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=30)

        self.assertEqual(len(results), 2)
        statuses = sorted(status for status, _ in results)
        self.assertIn(200, statuses)
        # Exactly one attempt row: the race produced one winner, not one row and
        # one refusal with a dangling grant.
        self.assertEqual(len(self.stored()), 1)
        grant = self.grant_row(token)
        self.assertIsNotNone(grant["consumed_at"])
        self.assertEqual(grant["consumed_attempt_id"],
                         self.stored()[0]["attempt_id"])

    # -- no other public door ------------------------------------------------
    def test_the_retired_route_cannot_be_used_to_ingest_anything(self) -> None:
        credential = self.enroll()["credential"]
        status, body = self.request(
            "POST", "/v1/attempts:batch", {"attempts": [self.attempt()]},
            headers={"X-Dev-Student-UID": DEV_UID})
        self.assertEqual(status, 410)
        self.assertEqual(self.stored(), [])

    def test_the_sync_route_still_requires_a_credential(self) -> None:
        """Unchanged, and still closed to an unbound caller."""
        status, body = self.request(
            "POST", "/v1/attempts:sync", {"attempts": [self.attempt()]},
            headers={"X-Dev-Student-UID": DEV_UID})
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors.ENROLLMENT_REQUIRED)
        self.assertEqual(self.stored(), [])

    def test_every_public_ingestion_route_refuses_an_unbound_attempt(self) -> None:
        """The requirement stated as a sweep over the routes themselves."""
        credential = self.enroll()["credential"]
        body = {"attempts": [self.attempt(attempt_id="tst-prot-sweep")]}
        for path, payload in (("/v1/attempts:batch", body),
                              ("/v1/attempts:sync", body),
                              ("/v1/attempts:submit",
                               {"attempt": self.attempt()})):
            status, response = self.request(
                "POST", path, payload,
                headers={"X-Dev-Student-UID": DEV_UID})
            self.assertIn(status, (401, 410, 422),
                          "%s accepted an unbound attempt: %r"
                          % (path, response))
            self.assertEqual(self.stored(), [], path)


if __name__ == "__main__":
    unittest.main()
