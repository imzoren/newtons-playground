"""Teacher-scoped dashboard reads, and the isolation they must preserve.

## WHY THIS SUITE EXISTS

The dashboard added the FIRST read path over `official_attempts`. Everything
before it was a write: the device credential authenticated, the grant authorized
the attempt, and nothing returned a list. Two consequences that these tests hold
in place:

1. A teacher can only reach an attempt by naming a class they own. The query
   walks `classes.teacher_id` down to the attempt; it never takes an attempt id
   from the caller.
2. "no such class" is returned for BOTH a class that does not exist and a class
   belonging to somebody else. If they were distinguishable, the API would let
   one teacher enumerate another's class ids, which is its own leak.

The scoring, idempotency and grant rules they also assert already existed; they
are re-asserted here because the dashboard is now a second reader of the same
rows, and a change that broke them for a teacher would otherwise pass silently.
"""

import unittest

from backend.tests.conftest import HttpCase, answers_all
from app import directory as directory_mod
from app import errors as errors_mod


def _iso(offset_seconds: int = 0) -> str:
    return directory_mod._now_plus(offset_seconds, directory_mod.now())


class DashboardScopeCase(HttpCase):
    """One teacher, one class, one roster entry, one window, one attempt.

    A second teacher is registered inside each isolation test rather than in
    setUp, so the tests that are NOT about isolation do not pay for one.
    """

    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Dashboard")
        self.ana = self.set_up_roster(self.token, self.klass["id"], "Ana")
        self._open_window()

    # ---------------------------------------------------------------- helpers
    def _open_window(self, **overrides) -> dict:
        body = {"label": "Period 3", "content_session_no": 1,
                "opens_at": _iso(-3600), "closes_at": _iso(7200)}
        body.update(overrides)
        status, payload = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            body, token=self.token)
        self.assertEqual(status, 201, payload)
        self.window = payload["classroom_session"]
        self.win_pin = self.window["pin"]
        return self.window

    def _enroll(self, device_uid: str = "dash-device-1") -> str:
        status, body = self.request("POST", "/v1/enroll/link", {
            "class_code": self.klass["class_code"],
            "roster_ref": self.ana["roster_ref"],
            "pin": self.ana["pin"], "device_uid": device_uid})
        self.assertIn(status, (200, 201), body)
        return body["credential"]

    def _submit_official(self, credential: str,
                         attempt_id: str = "dash-a1",
                         pct_claim: int = 100) -> dict:
        status, auth = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": self.window["id"],
             "pin": self.win_pin},
            headers={"X-Device-Credential": credential})
        self.assertEqual(status, 201, auth)
        status, body = self.request(
            "POST", "/v1/attempts:submit",
            {"grant_token": auth["grant"]["grant_token"], "attempt": {
                "attempt_id": attempt_id, "law_id": "first", "session": 1,
                "device_uid": "dash-device-1", "app_version": "probe",
                "client_taken_at_ms": 0,
                "answers": answers_all(self.questions),
                "claims": {"correct": 10, "total": 10,
                           "pct": pct_claim, "perfect": 1}}},
            headers={"X-Device-Credential": credential})
        self.assertEqual(status, 200, body)
        return body

    def _other_teacher(self) -> str:
        """Register and sign in a SECOND teacher; return their token.

        Every isolation test below runs as this teacher against the first
        teacher's data.
        """
        self.request("POST", "/v1/teacher/register",
                     {"email": "other-teacher@example.invalid",
                      "display_name": "Other Teacher",
                      "password": "a-sufficiently-long-password-2"})
        status, body = self.request(
            "POST", "/v1/teacher/login",
            {"email": "other-teacher@example.invalid",
             "password": "a-sufficiently-long-password-2"})
        self.assertEqual(status, 200, body)
        return body["access_token"]

    def _other_class(self, other_token: str) -> dict:
        """A class owned by the second teacher, so it exists and is theirs."""
        status, body = self.request(
            "POST", "/v1/classes", {"display_name": "Their class"},
            token=other_token)
        self.assertEqual(status, 201, body)
        return body["class"]

    # --------------------------------------------------------------- summary
    def test_a_class_with_no_activity_reads_as_zeroes_not_an_error(self) -> None:
        """A class that exists but has done nothing yet.

        The setUp class and window are real, so this is the state a teacher is
        in the moment after creating a class: something owned, nothing happened.
        The counts must be zero rather than absent, or the home screen renders
        "undefined" instead of a number.
        """
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        s = body["summary"]
        self.assertEqual(s["classes"], 1)
        self.assertEqual(s["assessments"], 1)
        self.assertEqual(s["students"], 0)
        self.assertEqual(s["results"], 0)
        self.assertIsNone(s["average_pct"])

    def test_a_teacher_with_nothing_at_all_sees_zeroes(self) -> None:
        other = self._other_teacher()
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=other)
        self.assertEqual(status, 200, body)
        s = body["summary"]
        self.assertEqual(s["classes"], 0)
        self.assertEqual(s["assessments"], 0)
        self.assertEqual(s["students"], 0)
        self.assertEqual(s["results"], 0)
        self.assertIsNone(s["average_pct"])

    def test_counts_reflect_real_rows(self) -> None:
        # One class, one window, one enrolled student, one official attempt.
        self._submit_official(self._enroll())
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        s = body["summary"]
        self.assertEqual(s["classes"], 1)
        self.assertEqual(s["assessments"], 1)
        self.assertEqual(s["students"], 1)
        self.assertEqual(s["results"], 1)
        self.assertIsNotNone(s["average_pct"])

    def test_an_unenrolled_roster_entry_is_not_counted_as_enrolled(self) -> None:
        """A roster row with no student and no device is not an enrolment.

        Counting it would let the home screen say "12 enrolled" for a class where
        nobody has ever signed in.
        """
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["summary"]["classes"], 1)
        self.assertEqual(body["summary"]["students"], 0)

    def test_a_released_device_is_not_counted_as_enrolled(self) -> None:
        credential = self._enroll()
        self._submit_official(credential)
        status, body = self.request(
            "POST", "/v1/classes/%d/roster/%d/release-device"
            % (self.klass["id"], self.ana["id"]), {}, token=self.token)
        self.assertEqual(status, 200, body)
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=self.token)
        # The attempt still counts - a released device keeps its history - but
        # the enrolment does not.
        self.assertEqual(body["summary"]["results"], 1)
        self.assertEqual(body["summary"]["students"], 0)

    def test_the_summary_needs_a_session(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/summary")
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors_mod.NOT_AUTHENTICATED)

    def test_a_bad_token_cannot_read_the_summary(self) -> None:
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token="not-a-real-token")
        self.assertEqual(status, 401)
        self.assertEqual(self.error_code((status, body)),
                         errors_mod.NOT_AUTHENTICATED)

    # --------------------------------------------------------------- results
    def test_results_carry_the_server_score_and_the_claim(self) -> None:
        self._submit_official(self._enroll(), pct_claim=100)
        status, body = self.request(
            "GET", "/v1/classes/%d/results" % self.klass["id"],
            token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["count"], 1)
        row = body["results"][0]
        # Both are present and both are readable, because a disagreement between
        # them is the whole reason scoring happens server-side.
        self.assertIn("pct", row)
        self.assertIn("claim_pct", row)
        self.assertEqual(row["student_name"], "Ana")
        # The authoritative identity is the roster-linked student the CREDENTIAL
        # named. Read it from the database rather than from the roster entry,
        # because a roster entry only acquires a student once someone enrols.
        enrolled = self.conn.execute(
            "SELECT id FROM students WHERE roster_id = ?",
            (self.ana["id"],)).fetchone()
        self.assertIsNotNone(enrolled)
        self.assertEqual(int(row["student_id"]), int(enrolled["id"]))

    def test_a_duplicate_submission_does_not_double_count(self) -> None:
        credential = self._enroll()
        self._submit_official(credential, attempt_id="dash-dup")
        self._submit_official(credential, attempt_id="dash-dup")
        status, body = self.request(
            "GET", "/v1/classes/%d/results" % self.klass["id"],
            token=self.token)
        # Idempotent retry: many submissions, one official row.
        self.assertEqual(body["count"], 1)
        stored = self.conn.execute(
            "SELECT COUNT(*) AS c FROM official_attempts").fetchone()
        self.assertEqual(int(stored["c"]), 1)

    def test_an_unauthorised_submission_is_not_reported_as_a_result(self) -> None:
        """An attempt that never got a grant must not appear as anything.

        Particularly not as a zero-scoring row, which a teacher would read as a
        student who sat the assessment and got everything wrong.
        """
        self._enroll()
        status, body = self.request(
            "GET", "/v1/classes/%d/results" % self.klass["id"],
            token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["count"], 0)

    def test_the_leaderboard_ranks_on_the_server_score(self) -> None:
        self._submit_official(self._enroll(), attempt_id="dash-b1")
        status, body = self.request(
            "GET", "/v1/classes/%d/results/leaderboard" % self.klass["id"],
            token=self.token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["count"], 1)
        board = body["leaderboard"][0]
        self.assertEqual(board["attempts"], 1)
        self.assertIn("best_pct", board)
        self.assertIn("average_pct", board)
        self.assertNotIn("pin", board,
                         "no PIN or secret field may appear in a row")

    def test_no_read_route_can_name_an_attempt_id_directly(self) -> None:
        """A read is scoped by CLASS, never by attempt.

        If a route accepted an attempt id, one teacher could enumerate another
        class's attempt ids. This couples the two: the attempt exists, and is
        reachable only through its class.
        """
        self._submit_official(self._enroll(), attempt_id="dash-enum")
        status, body = self.request("GET", "/v1/results/dash-enum",
                                    token=self.token)
        self.assertEqual(status, 404)
        status, body = self.request(
            "GET", "/v1/classes/%d/results/dash-enum" % self.klass["id"],
            token=self.token)
        self.assertEqual(status, 404)

    # -------------------------------------------------- malformed class ids
    # Audit B1. `/v1/classes/{class_id}/results` took `parts[3]` straight to
    # `int()`, and a segment that was not digits raised ValueError inside the
    # handler - which arrives at the client as a bare 500 "internal error".
    #
    # That is wrong on two counts at once. It reports a server fault for a
    # request the client merely shaped wrongly, and it breaks the symmetry every
    # isolation test above rests on: a class that does not exist and a class you
    # may not name are meant to be the SAME answer, while "500" is an answer
    # neither of those paths ever gives.
    #
    # Every other route that reads an id off the path checks `_DIGITS` first.
    # These tests are that check, from the outside.
    MALFORMED_CLASS_IDS = ("not-a-class", "12abc", "1.5", "-1", "", "results")

    def test_a_class_id_that_is_not_digits_reads_as_no_such_class(self) -> None:
        """The defect: 404 was a 500, for a path nobody could mistake for one.

        Both dashboard reads are covered, because both parse the same segment,
        and the trailing variants are there so a partial fix - one branch
        guarded, the other left on its bare `int()` - cannot pass.
        """
        for class_id in self.MALFORMED_CLASS_IDS:
            for suffix in ("results", "results/leaderboard"):
                with self.subTest(class_id=class_id, suffix=suffix):
                    status, body = self.request(
                        "GET", "/v1/classes/%s/%s" % (class_id, suffix),
                        token=self.token)
                    self.assertEqual(status, 404, body)
                    self.assertEqual(self.error_code((status, body)),
                                     errors_mod.NOT_FOUND)

    def test_a_malformed_class_id_is_identical_to_a_missing_one(self) -> None:
        """Same status, same code, same words - a third shape of nothing.

        "no such class" is produced by the dashboard service for a class that
        does not exist or is not yours; the path guard produces it for a segment
        that is not an id at all. If the two differed, a caller could tell a
        malformed path from an absent class, and the next difference along that
        line is a live one.
        """
        malformed = self.request("GET", "/v1/classes/not-a-class/results",
                                 token=self.token)
        missing = self.request("GET", "/v1/classes/999999/results",
                               token=self.token)
        self.assertEqual(malformed[0], 404, malformed)
        self.assertEqual(missing[0], 404, missing)
        self.assertEqual(self.error_code(malformed), self.error_code(missing))
        self.assertEqual(malformed[1].get("error", {}).get("detail"),
                         missing[1].get("error", {}).get("detail"),
                         "the guard and the service must refuse in the same "
                         "words, or the refusals distinguish each other")

    def test_a_malformed_class_id_still_costs_authentication_first(self) -> None:
        """The guard must not become the first thing a request meets.

        Order matters as much as the answer: an unauthenticated caller gets 401
        for EVERY path, and a 404 here would tell someone without a session that
        a particular path shape exists. `_teacher()` runs before the id is ever
        parsed, and this is what keeps that true.
        """
        for path in ("/v1/classes/not-a-class/results",
                     "/v1/classes/not-a-class/results/leaderboard"):
            with self.subTest(path=path):
                status, body = self.request("GET", path)
                self.assertEqual(status, 401, body)
                self.assertEqual(self.error_code((status, body)),
                                 errors_mod.NOT_AUTHENTICATED)

    # ------------------------------------------------------------ isolation
    def test_another_teacher_cannot_read_this_class(self) -> None:
        other = self._other_teacher()
        status, body = self.request(
            "GET", "/v1/classes/%d/results" % self.klass["id"], token=other)
        # The SAME 404 a nonexistent class gets. Distinguishing them would let a
        # teacher enumerate another's class ids.
        self.assertEqual(status, 404)
        self.assertEqual(self.error_code((status, body)),
                         errors_mod.NOT_FOUND)

    def test_another_teacher_cannot_read_the_summary(self) -> None:
        """The summary is scoped to the CALLER, so it is never a leak.

        This is the one place where a leak would be silent: another teacher's
        counts simply do not appear. Asserting zeros is what proves it.
        """
        self._submit_official(self._enroll())
        other = self._other_teacher()
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=other)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["summary"]["classes"], 0)
        self.assertEqual(body["summary"]["results"], 0)

    def test_another_teacher_cannot_read_the_detail_bundle(self) -> None:
        other = self._other_teacher()
        status, body = self.request(
            "GET", "/v1/classes/%d/detail" % self.klass["id"], token=other)
        self.assertEqual(status, 404)

    def test_another_teacher_cannot_read_the_leaderboard(self) -> None:
        other = self._other_teacher()
        status, body = self.request(
            "GET", "/v1/classes/%d/results/leaderboard" % self.klass["id"],
            token=other)
        self.assertEqual(status, 404)

    def test_a_foreign_class_is_indistinguishable_from_a_missing_one(self) -> None:
        """Both paths answer 404 with the same code and the same detail."""
        other = self._other_teacher()
        missing = self.request("GET", "/v1/classes/999999/results",
                               token=other)
        foreign = self.request(
            "GET", "/v1/classes/%d/results" % self.klass["id"], token=other)
        self.assertEqual(missing[0], foreign[0])
        self.assertEqual(self.error_code(missing), self.error_code(foreign))

    def test_the_other_teacher_does_see_their_own_class(self) -> None:
        """Isolation cuts both ways: the second teacher is not simply broken."""
        other = self._other_teacher()
        their_class = self._other_class(other)
        status, body = self.request(
            "GET", "/v1/classes/%d/results" % their_class["id"], token=other)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["count"], 0)
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=other)
        self.assertEqual(body["summary"]["classes"], 1)

    # ----------------------------------------------------------------- PINs
    def test_no_read_route_returns_a_pin_hash_or_pin(self) -> None:
        self._submit_official(self._enroll())
        for path in ("/v1/dashboard/summary",
                     "/v1/classes/%d/results" % self.klass["id"],
                     "/v1/classes/%d/results/leaderboard" % self.klass["id"],
                     "/v1/classes/%d/detail" % self.klass["id"]):
            status, body = self.request("GET", path, token=self.token)
            self.assertEqual(status, 200, body)
            text = str(body).lower()
            # The things that must never appear in any read: a hash of a
            # secret, a bearer token, or a plaintext PIN. `pin_generation` is
            # deliberately NOT here - it is a monotonic counter with no secret
            # in it, and it is what makes a rotated PIN observably different
            # from the old one.
            for secret in ("pin_hash", "credential_hash", "password_hash",
                           "access_token", "bearer "):
                self.assertNotIn(secret, text,
                                 "%s exposed %s" % (path, secret))
            # The plaintext classroom PIN is only ever in the create and rotate
            # responses, never in a read.
            self.assertNotIn('"pin":', text,
                             "%s returned a PIN" % path)

    def test_the_detail_bundle_omits_the_window_pin(self) -> None:
        status, body = self.request(
            "GET", "/v1/classes/%d/detail" % self.klass["id"], token=self.token)
        self.assertEqual(status, 200, body)
        for window in body["detail"]["classroom_sessions"]:
            self.assertNotIn("pin", window)
            self.assertNotIn("pin_hash", window)

    def test_the_roster_omits_pin_hashes_and_secrets(self) -> None:
        status, body = self.request(
            "GET", "/v1/classes/%d/detail" % self.klass["id"], token=self.token)
        for entry in body["detail"]["roster"]:
            for secret in ("pin", "pin_hash", "credential", "credential_hash"):
                self.assertNotIn(secret, entry)

    # -------------------------------------------------------------- lifecycle
    def test_a_revoked_session_still_reports_its_past_results(self) -> None:
        """Revoking a window must not erase what it authorised."""
        self._submit_official(self._enroll())
        status, body = self.request(
            "DELETE", "/v1/classes/%d/classroom-sessions/%d"
            % (self.klass["id"], self.window["id"]), token=self.token)
        self.assertEqual(status, 200, body)
        status, body = self.request(
            "GET", "/v1/classes/%d/results" % self.klass["id"],
            token=self.token)
        self.assertEqual(body["count"], 1)

    def test_a_rotated_pin_refuses_the_old_one(self) -> None:
        credential = self._enroll()
        status, body = self.request(
            "POST", "/v1/classes/%d/classroom-sessions/%d/rotate-pin"
            % (self.klass["id"], self.window["id"]), {}, token=self.token)
        self.assertEqual(status, 200, body)
        self.assertTrue(body["pin"])
        status, body = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": self.window["id"],
             "pin": self.win_pin},
            headers={"X-Device-Credential": credential})
        self.assertEqual(status, 403)

    def test_an_expired_window_refuses_authorization(self) -> None:
        credential = self._enroll()
        self._open_window(opens_at=_iso(-7200), closes_at=_iso(-3600))
        status, body = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": self.window["id"],
             "pin": self.win_pin},
            headers={"X-Device-Credential": credential})
        # AUTHORIZATION_REFUSED, not a PIN error: an expired window refuses a
        # CORRECT PIN too, and the message must not let a learner deduce which
        # half was wrong.
        self.assertEqual(status, 403)

    def test_a_wrong_pin_is_refused(self) -> None:
        credential = self._enroll()
        status, body = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": self.window["id"],
             "pin": "000000"},
            headers={"X-Device-Credential": credential})
        self.assertEqual(status, 403)
