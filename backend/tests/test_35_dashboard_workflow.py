"""The whole teacher-to-student workflow, over a real socket, end to end.

## WHAT THIS IS

One test that walks the complete path a teacher and their students actually
take, and then checks the dashboard agrees with the database at the end:

    login -> create class -> add students -> open session -> read the PIN
    -> enroll a device -> authorize with the PIN -> submit the official quiz
    -> confirm the result appears in the dashboard with the SERVER's score

## WHY IT IS SEPARATE FROM test_34

`test_34` proves the dashboard's reads are correctly SCOPED. This proves they
are correctly FED - that the number on the home screen and the row in the
results table are the same number that `official_attempts` holds. A scoping bug
and a wiring bug look identical from the outside and need different tests.

The score is deliberately WRONG in the claim and asserted against the server's
recomputation, because that is the property that makes any of this trustworthy:
the dashboard reports what the server computed, not what the app said.
"""

import unittest

from backend.tests.conftest import HttpCase, answers_all
from app import directory as directory_mod


def _iso(offset_seconds: int = 0) -> str:
    return directory_mod._now_plus(offset_seconds, directory_mod.now())


class TeacherWorkflowCase(HttpCase):
    def test_login_through_to_a_dashboard_result(self) -> None:
        # --- 1. a teacher registers and signs in ---------------------------
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "workflow-teacher@example.invalid",
            "display_name": "Workflow Teacher",
            "password": "a-sufficiently-long-password"})
        self.assertEqual(status, 201, body)
        status, body = self.request("POST", "/v1/teacher/login", {
            "email": "workflow-teacher@example.invalid",
            "password": "a-sufficiently-long-password"})
        self.assertEqual(status, 200, body)
        token = body["access_token"]
        self.assertTrue(token)
        teacher_id = int(body["teacher"]["id"])

        # --- 2. creates a class --------------------------------------------
        status, body = self.request("POST", "/v1/classes",
                                    {"display_name": "Grade 10 - Physics"},
                                    token=token)
        self.assertEqual(status, 201, body)
        klass = body["class"]
        self.assertTrue(klass["class_code"])

        # --- 3. adds two students, each with their own enrollment PIN -------
        students = {}
        for name in ("Ana", "Bela"):
            status, body = self.request(
                "POST", "/v1/classes/%d/roster" % klass["id"],
                {"display_name": name}, token=token)
            self.assertEqual(status, 201, body)
            entry = body["roster_entry"]
            self.assertTrue(entry["pin"], "the enrollment PIN is shown once")
            students[name] = entry

        # --- 4. opens a classroom session ---------------------------------
        status, body = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % klass["id"],
            {"label": "Period 3", "content_session_no": 1,
             "opens_at": _iso(-3600), "closes_at": _iso(7200)},
            token=token)
        self.assertEqual(status, 201, body)
        window = body["classroom_session"]
        pin = window["pin"]
        self.assertTrue(pin, "the classroom PIN is displayed to the teacher")

        # --- 5. both students enrol their devices ------------------------
        credentials = {}
        for index, name in enumerate(("Ana", "Bela"), start=1):
            status, body = self.request("POST", "/v1/enroll/link", {
                "class_code": klass["class_code"],
                "roster_ref": students[name]["roster_ref"],
                "pin": students[name]["pin"],
                "device_uid": "workflow-device-%d" % index})
            self.assertIn(status, (200, 201), body)
            credentials[name] = body["credential"]

        # --- 6. Ana authorises and submits an official attempt -----------
        status, body = self.request(
            "POST", "/v1/assessments/authorize",
            {"classroom_session_id": window["id"], "pin": pin},
            headers={"X-Device-Credential": credentials["Ana"]})
        self.assertEqual(status, 201, body)
        grant = body["grant"]["grant_token"]

        # A TAMPERED CLAIM IS REFUSED OUTRIGHT. All answers are correct, so the
        # server scores 100, but the app claims 0. The server does not store a
        # corrected row - it rejects the whole record, so a lying app produces
        # NO official attempt at all rather than a quietly-repaired one.
        status, body = self.request("POST", "/v1/attempts:submit", {
            "grant_token": grant,
            "attempt": {
                "attempt_id": "workflow-tampered", "law_id": "first",
                "session": 1, "device_uid": "workflow-device-1",
                "app_version": "workflow", "client_taken_at_ms": 0,
                "answers": answers_all(self.questions),
                "claims": {"correct": 0, "total": 10, "pct": 0,
                           "perfect": 0}}},
            headers={"X-Device-Credential": credentials["Ana"]})
        self.assertEqual(status, 422, body)
        self.assertEqual(body["stored"], 0)
        self.assertEqual(body["rejected"], 1)
        # A bad RECORD is reported per record rather than as a whole-request
        # error - one record in a batch must not discard its colleagues.
        self.assertEqual(body["results"][0]["code"], "CLAIMS_DISAGREE")
        self.assertEqual(
            self.conn.execute(
                "SELECT COUNT(*) AS c FROM official_attempts").fetchone()["c"],
            0, "a tampered attempt must not leave a record")
        # A rejected attempt leaves the grant unspent, so Ana can retry
        # honestly - and the dashboard shows nothing from the refusal.
        status, body = self.request("GET", "/v1/dashboard/summary", token=token)
        self.assertEqual(body["summary"]["results"], 0)

        # --- 6b. Ana retries HONESTLY with the same grant ------------------
        status, body = self.request("POST", "/v1/attempts:submit", {
            "grant_token": grant,
            "attempt": {
                "attempt_id": "workflow-attempt-1", "law_id": "first",
                "session": 1, "device_uid": "workflow-device-1",
                "app_version": "workflow", "client_taken_at_ms": 0,
                "answers": answers_all(self.questions),
                "claims": {"correct": 10, "total": 10, "pct": 100,
                           "perfect": 1}}},
            headers={"X-Device-Credential": credentials["Ana"]})
        self.assertEqual(status, 200, body)
        self.assertEqual(body["stored"], 1)

        # --- 7. the dashboard agrees with the database --------------------
        status, body = self.request("GET", "/v1/dashboard/summary", token=token)
        self.assertEqual(status, 200, body)
        summary = body["summary"]
        self.assertEqual(summary["classes"], 1)
        self.assertEqual(summary["students"], 2, "both devices are live")
        self.assertEqual(summary["assessments"], 1)
        self.assertEqual(summary["results"], 1, "exactly one official attempt")

        stored = self.conn.execute(
            "SELECT pct, perfect, student_uid, student_id, claim_pct"
            " FROM official_attempts").fetchone()
        # The honest retry recorded the server's own recomputation.
        self.assertEqual(int(stored["pct"]), 100)
        self.assertEqual(int(stored["claim_pct"]), 100)
        # And the dashboard's average is that number.
        self.assertAlmostEqual(summary["average_pct"],
                               round(float(stored["pct"]), 1), places=1)

        status, body = self.request(
            "GET", "/v1/classes/%d/results" % klass["id"], token=token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["count"], 1)
        row = body["results"][0]
        self.assertEqual(row["student_name"], "Ana")
        self.assertEqual(int(row["pct"]), int(stored["pct"]))
        # Both numbers are returned, so a disagreement between them is visible
        # rather than hidden.
        self.assertIn("claim_pct", row)
        self.assertEqual(int(row["student_id"]), int(stored["student_id"]))

        # --- 8. the leaderboard ranks on the server score -----------------
        status, body = self.request(
            "GET", "/v1/classes/%d/results/leaderboard" % klass["id"],
            token=token)
        self.assertEqual(status, 200, body)
        board = body["leaderboard"]
        self.assertEqual(len(board), 1, "only Ana has an attempt")
        self.assertEqual(board[0]["student_name"], "Ana")
        self.assertEqual(int(board[0]["best_pct"]), int(stored["pct"]))

        # --- 9. a retry does not create a second record -------------------
        status, body = self.request("POST", "/v1/attempts:submit", {
            "grant_token": grant,
            "attempt": {
                "attempt_id": "workflow-attempt-1", "law_id": "first",
                "session": 1, "device_uid": "workflow-device-1",
                "app_version": "workflow", "client_taken_at_ms": 0,
                "answers": answers_all(self.questions),
                "claims": {"correct": 10, "total": 10, "pct": 100,
                           "perfect": 1}}},
            headers={"X-Device-Credential": credentials["Ana"]})
        self.assertEqual(status, 200, body)
        self.assertEqual(body["duplicates"], 1)
        self.assertEqual(body["stored"], 0)
        count = self.conn.execute(
            "SELECT COUNT(*) AS c FROM official_attempts").fetchone()
        self.assertEqual(int(count["c"]), 1, "a retry wrote a second row")

        # And the dashboard still shows one.
        status, body = self.request("GET", "/v1/dashboard/summary", token=token)
        self.assertEqual(body["summary"]["results"], 1)

    def test_bela_authorising_does_not_need_ana_grant(self) -> None:
        """Two students, two grants, two attempts - no cross-talk."""
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "two-teacher@example.invalid",
            "display_name": "Two Teacher",
            "password": "a-sufficiently-long-password"})
        self.assertEqual(status, 201, body)
        status, body = self.request("POST", "/v1/teacher/login", {
            "email": "two-teacher@example.invalid",
            "password": "a-sufficiently-long-password"})
        token = body["access_token"]

        status, body = self.request("POST", "/v1/classes",
                                    {"display_name": "Two"}, token=token)
        klass = body["class"]

        entries = {}
        for name in ("Ana", "Bela"):
            status, body = self.request(
                "POST", "/v1/classes/%d/roster" % klass["id"],
                {"display_name": name}, token=token)
            entries[name] = body["roster_entry"]

        status, body = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % klass["id"],
            {"label": "P3", "content_session_no": 1,
             "opens_at": _iso(-3600), "closes_at": _iso(7200)},
            token=token)
        window = body["classroom_session"]
        pin = window["pin"]

        credentials = {}
        for index, name in enumerate(("Ana", "Bela"), start=1):
            status, body = self.request("POST", "/v1/enroll/link", {
                "class_code": klass["class_code"],
                "roster_ref": entries[name]["roster_ref"],
                "pin": entries[name]["pin"],
                "device_uid": "two-device-%d" % index})
            credentials[name] = body["credential"]

        # Each authorises with the PIN and gets her OWN grant.
        grants = {}
        for name in ("Ana", "Bela"):
            status, body = self.request(
                "POST", "/v1/assessments/authorize",
                {"classroom_session_id": window["id"], "pin": pin},
                headers={"X-Device-Credential": credentials[name]})
            self.assertEqual(status, 201, body)
            grants[name] = body["grant"]["grant_token"]

        # Ana cannot spend Bela's grant: the grant is bound to the student.
        status, body = self.request("POST", "/v1/attempts:submit", {
            "grant_token": grants["Bela"],
            "attempt": {
                "attempt_id": "cross-grant", "law_id": "first", "session": 1,
                "device_uid": "two-device-1", "app_version": "t",
                "client_taken_at_ms": 0,
                "answers": answers_all(self.questions),
                "claims": {"correct": 10, "total": 10, "pct": 100,
                           "perfect": 1}}},
            headers={"X-Device-Credential": credentials["Ana"]})
        self.assertEqual(status, 403, body)
        self.assertEqual(self.error_code((status, body)), "GRANT_NOT_USABLE")

        # Both real submissions land.
        for index, name in enumerate(("Ana", "Bela"), start=1):
            status, body = self.request("POST", "/v1/attempts:submit", {
                "grant_token": grants[name],
                "attempt": {
                    "attempt_id": "own-grant-%d" % index, "law_id": "first",
                    "session": 1, "device_uid": "two-device-%d" % index,
                    "app_version": "t", "client_taken_at_ms": 0,
                    "answers": answers_all(self.questions),
                    "claims": {"correct": 10, "total": 10, "pct": 100,
                               "perfect": 1}}},
                headers={"X-Device-Credential": credentials[name]})
            self.assertEqual(status, 200, body)

        status, body = self.request("GET", "/v1/dashboard/summary", token=token)
        self.assertEqual(body["summary"]["results"], 2)

        status, body = self.request(
            "GET", "/v1/classes/%d/results/leaderboard" % klass["id"],
            token=token)
        self.assertEqual(len(body["leaderboard"]), 2)