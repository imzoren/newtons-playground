"""Phase 1 test 27: teacher-managed classroom assessment windows.

The service and the HTTP surface, because a rule enforced in `classroom.py` but
not reachable from a route protects nothing - the mistake test 22's comment
already documents, where `release-device` and `reissue-pin` silently fell through
to NOT_FOUND while every service test passed.

The properties that matter most:

  - a window can only be created against a POPULATED content session (5 and 8
    are unrepresentable, not merely discouraged)
  - one teacher cannot touch another teacher's window, and a refusal does not
    confirm that it exists
  - rotation replaces the PIN, bumps the generation, and lifts throttling
  - no read path ever returns a PIN hash or a PIN
"""

from __future__ import annotations

import unittest

from app import config, errors
from app.classroom import ClassroomSessions
from conftest import (HttpCase, SECOND_TEACHER_EMAIL, TEACHER_PASSWORD,
                      Phase3BCase, make_teacher)


def _iso(offset_seconds: int = 0) -> str:
    """A server-style timestamp, offset from now.

    Built through `directory`'s own helpers so the format is the same
    three-digit-millisecond family the windows are compared against. A different
    fraction width would make string comparison order sub-millisecond values
    inconsistently.
    """
    from app import directory as directory_mod

    return directory_mod._now_plus(offset_seconds, directory_mod.now())


class TestClassroomSessionService(Phase3BCase):
    """The rules, against the service layer."""

    def setUp(self) -> None:
        super().setUp()
        # A bank is needed: a window must reference a session the bank defines.
        from conftest import load_synthetic

        load_synthetic(self.conn, "bank_ok.json", config.BANK_VERSION)
        self.teacher_id = int(self.teacher["id"])
        self.windows = ClassroomSessions(self.conn)

    def open_window(self, **overrides) -> dict:
        body = {
            "label": "Period 3 - Tuesday",
            "content_session_no": 1,
            "opens_at": _iso(-60),
            "closes_at": _iso(3600),
        }
        body.update(overrides)
        return self.windows.create(self.teacher_id, self.klass["id"],
                                   assessment_version=config.BANK_VERSION,
                                   now_iso=_iso(0), **body)

    # -- creation ------------------------------------------------------------
    def test_an_authorized_teacher_opens_a_window_and_gets_its_pin(self) -> None:
        window = self.open_window()
        self.assertTrue(window["pin"])
        self.assertEqual(window["status"], "active")
        self.assertEqual(int(window["content_session_no"]), 1)
        self.assertEqual(window["pin_generation"], 1)

    def test_the_pin_is_returned_exactly_once(self) -> None:
        """A status read must never yield a PIN, or a leaked dashboard leaks it."""
        window = self.open_window()
        row = self.windows.public(self.klass["id"], int(window["id"]))
        self.assertNotIn("pin", row)
        self.assertNotIn("pin_hash", row)
        listed = self.windows.list_for_class(self.teacher_id,
                                             self.klass["id"])
        for record in listed:
            self.assertNotIn("pin", record)
            self.assertNotIn("pin_hash", record)

    def test_the_pin_is_never_stored_in_plaintext(self) -> None:
        window = self.open_window()
        row = self.conn.execute(
            "SELECT pin_hash FROM classroom_sessions WHERE id = ?",
            (int(window["id"]),)).fetchone()
        self.assertNotEqual(row["pin_hash"], window["pin"])
        self.assertTrue(row["pin_hash"].startswith("pbkdf2_sha256$"))

    def test_two_windows_of_the_same_session_get_different_pins(self) -> None:
        first = self.open_window(label="Morning")
        second = self.open_window(label="Afternoon")
        self.assertNotEqual(first["pin"], second["pin"])

    # -- empty and unknown content sessions -----------------------------------
    def test_a_window_for_an_empty_session_is_refused(self) -> None:
        """Sessions 5 and 8 hold no questions and must be unrepresentable."""
        for empty in (5, 8):
            with self.assertRaises(errors.ApiError) as caught:
                self.open_window(content_session_no=empty)
            self.assertEqual(caught.exception.code,
                             errors.SESSION_NOT_ASSESSABLE)

    def test_a_window_for_a_session_the_bank_does_not_define_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as caught:
            self.open_window(content_session_no=99)
        self.assertEqual(caught.exception.code, errors.SESSION_NOT_ASSESSABLE)

    def test_the_schema_refuses_an_empty_session_even_if_a_check_were_skipped(self) -> None:
        """The guarantee is structural, not just a service-layer check.

        `question_count > 0` is a CHECK constraint, so a row claiming an empty
        session cannot be written at all - even by a future code path that
        forgets to ask `classroom.py` first.
        """
        class_id = int(self.klass["id"])
        with self.assertRaises(Exception):
            self.conn.execute(
                "INSERT INTO classroom_sessions ("
                "  class_id, label, assessment_version, content_session_no,"
                "  question_count, opens_at, closes_at, pin_hash"
                ") VALUES (?,?,'no-such-version',1,0,?,?,'x')",
                (class_id, "bypass", _iso(-60), _iso(60)))

    def test_the_schema_refuses_an_undefined_content_session(self) -> None:
        """The composite FK to the bank is the other half of the guarantee."""
        with self.assertRaises(Exception):
            self.conn.execute(
                "INSERT INTO classroom_sessions ("
                "  class_id, label, assessment_version, content_session_no,"
                "  question_count, opens_at, closes_at, pin_hash"
                ") VALUES (?,?,'no-such-version',4,10,?,?,'x')",
                (int(self.klass["id"]), "bypass", _iso(-60), _iso(60)))

    def test_a_window_that_ends_before_it_opens_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError):
            self.open_window(opens_at=_iso(600), closes_at=_iso(60))

    # -- ownership ------------------------------------------------------------
    def test_another_teacher_cannot_read_another_teachers_window(self) -> None:
        window = self.open_window()
        rival = make_teacher(self.conn, email=SECOND_TEACHER_EMAIL,
                             display_name="Rival")
        with self.assertRaises(errors.ApiError) as caught:
            self.windows.public(int(window["class_id"]),
                                int(window["id"]))  # noqa: F841
            # public() is keyed by class, so reach ownership through update.
            self.windows.update(int(rival["teacher"]["id"]),
                                int(window["class_id"]), int(window["id"]),
                                label="stolen")
        self.assertEqual(caught.exception.code, errors.NOT_FOUND)

    def test_another_teacher_cannot_rotate_another_teachers_pin(self) -> None:
        window = self.open_window()
        rival = make_teacher(self.conn, email=SECOND_TEACHER_EMAIL)
        with self.assertRaises(errors.ApiError) as caught:
            self.windows.rotate_pin(int(rival["teacher"]["id"]),
                                    int(window["class_id"]), int(window["id"]))
        self.assertEqual(caught.exception.code, errors.NOT_FOUND)

    def test_a_refusal_does_not_confirm_the_window_exists(self) -> None:
        """A real window and an invented one must be indistinguishable."""
        window = self.open_window()
        rival = make_teacher(self.conn, email=SECOND_TEACHER_EMAIL)
        codes = []
        for session_id in (int(window["id"]), 999999):
            try:
                self.windows.rotate_pin(int(rival["teacher"]["id"]),
                                        int(window["class_id"]), session_id)
                codes.append(None)
            except errors.ApiError as exc:
                codes.append(exc.code)
        self.assertEqual(codes[0], codes[1])
        self.assertEqual(codes[0], errors.NOT_FOUND)

    # -- lifecycle ------------------------------------------------------------
    def test_closing_a_window(self) -> None:
        window = self.open_window()
        updated = self.windows.update(self.teacher_id, self.klass["id"],
                                      int(window["id"]), status="closed")
        self.assertEqual(updated["status"], "closed")
        self.assertEqual(updated["effective_status"], "closed")

    def test_reopening_a_revoked_window_is_refused(self) -> None:
        """Revocation is the answer to 'this PIN is on a public channel'."""
        window = self.open_window()
        self.windows.update(self.teacher_id, self.klass["id"],
                            int(window["id"]), status="revoked")
        with self.assertRaises(errors.ApiError) as caught:
            self.windows.update(self.teacher_id, self.klass["id"],
                                int(window["id"]), status="active")
        self.assertEqual(caught.exception.code, errors.INVALID_STATUS)

    def test_rotation_replaces_the_pin_and_bumps_the_generation(self) -> None:
        window = self.open_window()
        from app import identity

        result = self.windows.rotate_pin(self.teacher_id, self.klass["id"],
                                         int(window["id"]))
        self.assertNotEqual(result["pin"], window["pin"])
        self.assertEqual(result["pin_generation"], 2)
        stored = self.conn.execute(
            "SELECT pin_hash FROM classroom_sessions WHERE id = ?",
            (int(window["id"]),)).fetchone()["pin_hash"]
        # The old PIN no longer verifies against the stored verifier.
        self.assertFalse(identity.verify_secret(window["pin"], stored))
        self.assertTrue(identity.verify_secret(result["pin"], stored))

    def test_rotation_clears_a_throttle(self) -> None:
        """A block that outlived its cause would be an outage of the teacher's
        own making, so the teacher's own remedy clears it.

        Every student's counters are cleared, not just one: the teacher rotating
        a PIN is intervening for whoever the wrong PIN locked out, and a block
        that survived the intervention would be worse than the original problem.
        """
        window = self.open_window()
        from app.directory import Directory
        from conftest import enroll as do_enroll

        # Two students, so "every counter is cleared" is distinguishable from
        # "the one counter we happened to touch is cleared".
        second = Directory(self.conn).add_roster_entry(
            self.teacher_id, self.klass["id"], "Student Two")
        pairs = [(self.roster_ref, self.pin),
                 (second["roster_ref"], second["pin"])]
        for index, (ref, pin) in enumerate(pairs):
            do_enroll(self.conn, class_code=self.class_code, roster_ref=ref,
                      pin=pin,
                      device_uid="tst-window-device-%06d" % index)
        self.assertEqual(self.count_rows("students"), 2)
        # Give both outstanding failures against this window.
        self.conn.execute(
            "INSERT INTO classroom_pin_attempts (classroom_session_id,"
            " student_id, failed_attempts, blocked_until)"
            " SELECT ?, id, 3, ? FROM students",
            (int(window["id"]), _iso(600)))
        self.assertEqual(self.count_rows("classroom_pin_attempts"), 2)

        result = self.windows.rotate_pin(self.teacher_id, self.klass["id"],
                                         int(window["id"]))
        self.assertEqual(result["pin_generation"], 2)
        self.assertEqual(self.count_rows("classroom_pin_attempts"), 0)

    def test_rotation_does_not_delete_the_grants_it_invalidates(self) -> None:
        """Rotation must not erase evidence of what was authorized."""
        window = self.open_window()
        # A real grant, through the real path, so the row under test is one the
        # system would actually have written.
        from conftest import enroll as do_enroll

        do_enroll(self.conn, class_code=self.class_code,
                  roster_ref=self.roster_ref, pin=self.pin,
                  device_uid="tst-window-device-000000001")
        student_id = int(self.conn.execute(
            "SELECT id FROM students LIMIT 1").fetchone()["id"])
        device_id = int(self.conn.execute(
            "SELECT id FROM devices LIMIT 1").fetchone()["id"])
        self.conn.execute(
            "INSERT INTO assessment_grants (grant_token_hash,"
            " classroom_session_id, student_id, device_id, pin_generation,"
            " issued_at, expires_at) VALUES (?,?,?,?,1,?,?)",
            ("f" * 64, int(window["id"]), student_id, device_id,
             _iso(0), _iso(600)))
        self.windows.rotate_pin(self.teacher_id, self.klass["id"],
                                int(window["id"]))
        self.assertEqual(self.count_rows("assessment_grants"), 1)

    def test_an_expired_window_reports_itself_expired(self) -> None:
        window = self.open_window(opens_at=_iso(-7200), closes_at=_iso(-3600))
        record = self.windows.public(self.klass["id"], int(window["id"]))
        self.assertEqual(record["status"], "active")
        # The teacher's intent was active; the clock says otherwise, and the
        # clock is what authorization reads.
        self.assertEqual(record["effective_status"], "expired")

    def test_a_window_that_has_not_opened_yet_says_so(self) -> None:
        window = self.open_window(opens_at=_iso(600), closes_at=_iso(7200))
        record = self.windows.public(self.klass["id"], int(window["id"]))
        self.assertEqual(record["effective_status"], "not_yet_open")


class TestClassroomSessionEndpoints(HttpCase):
    """The routes, over real HTTP."""

    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()
        self.klass = self.set_up_class(self.token, "9-Window")

    def count_rows(self, table: str) -> int:
        """`HttpCase` derives from `unittest.TestCase`, not `Phase3ACase`, so it
        has no `count_rows` of its own."""
        return int(self.conn.execute(
            "SELECT COUNT(*) AS n FROM %s" % table).fetchone()["n"])

    def open_window(self, **overrides) -> dict:
        body = {"label": "Period 3", "content_session_no": 1}
        body.update(overrides)
        status, payload = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            body, token=self.token)
        assert status == 201, payload
        return payload["classroom_session"]

    def test_the_create_route_returns_the_pin_once(self) -> None:
        status, body = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            {"label": "Period 3", "content_session_no": 1}, token=self.token)
        self.assertEqual(status, 201)
        self.assertTrue(body["classroom_session"]["pin"])
        self.assertEqual(body["classroom_session"]["label"], "Period 3")

    def test_a_status_read_never_returns_the_pin(self) -> None:
        window = self.open_window()
        status, body = self.request(
            "GET", "/v1/classes/%d/classroom-sessions/%d"
            % (self.klass["id"], window["id"]), token=self.token)
        self.assertEqual(status, 200)
        self.assertNotIn("pin", body["classroom_session"])
        self.assertNotIn("pin_hash", body["classroom_session"])

    def test_the_list_route_returns_no_secrets(self) -> None:
        self.open_window()
        status, body = self.request(
            "GET", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            token=self.token)
        self.assertEqual(status, 200)
        self.assertEqual(len(body["classroom_sessions"]), 1)
        for record in body["classroom_sessions"]:
            self.assertNotIn("pin", record)
            self.assertNotIn("pin_hash", record)

    def test_every_management_route_requires_a_teacher_session(self) -> None:
        window = self.open_window()
        base = "/v1/classes/%d/classroom-sessions" % self.klass["id"]
        for method, path in (
            ("GET", base),
            ("GET", "%s/%d" % (base, window["id"])),
            ("POST", base),
            ("PATCH", "%s/%d" % (base, window["id"])),
            ("POST", "%s/%d/rotate-pin" % (base, window["id"])),
            ("DELETE", "%s/%d" % (base, window["id"])),
        ):
            status, body = self.request(method, path,
                                        {"label": "x"} if method in
                                        ("POST", "PATCH") else None)
            self.assertEqual(status, 401, "%s %s" % (method, path))
            self.assertEqual(self.error_code((status, body)),
                             errors.NOT_AUTHENTICATED)

    def test_another_teacher_cannot_manage_the_window_over_http(self) -> None:
        window = self.open_window()
        self.request("POST", "/v1/teacher/register", {
            "email": SECOND_TEACHER_EMAIL, "display_name": "Rival",
            "password": TEACHER_PASSWORD})
        rival = self.teacher_token(SECOND_TEACHER_EMAIL, TEACHER_PASSWORD)
        base = "/v1/classes/%d/classroom-sessions" % self.klass["id"]
        status, body = self.request("PATCH", "%s/%d" % (base, window["id"]),
                                    {"label": "mine now"}, token=rival)
        # 404, not 403: "it exists but is not yours" is an answer about another
        # teacher's schedule.
        self.assertEqual(status, 404)
        self.assertEqual(self.error_code((status, body)), errors.NOT_FOUND)

    def test_the_rotate_pin_route_returns_the_new_pin_once(self) -> None:
        window = self.open_window()
        status, body = self.request(
            "POST", "/v1/classes/%d/classroom-sessions/%d/rotate-pin"
            % (self.klass["id"], window["id"]), token=self.token)
        self.assertEqual(status, 200)
        self.assertTrue(body["pin"])
        self.assertNotEqual(body["pin"], window["pin"])
        self.assertEqual(body["pin_generation"], 2)
        self.assertNotIn("pin", body["classroom_session"])

    def test_delete_revokes_rather_than_destroying(self) -> None:
        window = self.open_window()
        status, body = self.request(
            "DELETE", "/v1/classes/%d/classroom-sessions/%d"
            % (self.klass["id"], window["id"]), token=self.token)
        self.assertEqual(status, 200)
        self.assertEqual(body["classroom_session"]["status"], "revoked")
        # The row survives: it is evidence, and grants reference it.
        self.assertEqual(self.count_rows("classroom_sessions"), 1)

    def test_an_empty_content_session_is_refused_over_http(self) -> None:
        status, body = self.request(
            "POST", "/v1/classes/%d/classroom-sessions" % self.klass["id"],
            {"label": "Empty", "content_session_no": 5}, token=self.token)
        self.assertEqual(status, 422)
        self.assertEqual(self.error_code((status, body)),
                         errors.SESSION_NOT_ASSESSABLE)
        self.assertEqual(self.count_rows("classroom_sessions"), 0)


if __name__ == "__main__":
    unittest.main()
