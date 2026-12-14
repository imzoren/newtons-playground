"""Phase 3B test 19: teacher authentication.

The interesting assertions are the ones that say what a caller must NOT learn.
A login that answers "no such teacher" differently from "wrong password" lets an
attacker harvest the address book, so every refusal shares one code and one
message. Everything else here is about the credentials never being stored or
logged in the clear.
"""

from __future__ import annotations

import io
import logging
import unittest

from app import config, errors, identity
from app import logging as np_log
from conftest import Phase3BCase, TEACHER_EMAIL, TEACHER_PASSWORD
from conftest import login, make_teacher


class TestTeacherAuth(Phase3BCase):
    def _attempt_login(self, email: str = TEACHER_EMAIL,
                       password: str = TEACHER_PASSWORD):
        """A login attempt, returning the refusal so a test can inspect it.

        Uses login(), which authenticates only. Using make_teacher() here meant a
        test that wanted "a failed login" got TEACHER_TAKEN from the registration
        path instead, and never exercised the authentication it claimed to.
        """
        try:
            login(self.conn, email=email, password=password)
        except errors.ApiError as exc:
            return exc
        return None

    # -- what a teacher gets back ---------------------------------------------
    def test_registration_creates_a_teacher(self) -> None:
        teacher = self.teacher
        self.assertTrue(teacher["id"] > 0)
        self.assertEqual(teacher["email"].lower(), TEACHER_EMAIL)
        self.assertTrue(teacher["display_name"])
        # A response never exposes a password hash.
        self.assertNotIn("password_hash", teacher)

    def test_login_returns_a_session_and_no_hash(self) -> None:
        self.assertTrue(self.session["access_token"])
        self.assertNotIn("password_hash", self.session)

    def test_the_token_is_stored_only_as_a_hash(self) -> None:
        token = self.session["access_token"]
        row = self.conn.execute("SELECT token_hash FROM teacher_sessions").fetchone()
        self.assertNotEqual(row["token_hash"], token)
        self.assertEqual(len(row["token_hash"]), 64)

    # -- what is never stored in the clear -------------------------------------
    def test_the_password_is_stored_hashed_and_salted(self) -> None:
        row = self.conn.execute("SELECT password_hash FROM teachers").fetchone()
        stored = row["password_hash"]
        # A per-secret salt: hashing the same password twice must differ.
        self.assertNotEqual(stored, identity.hash_secret(TEACHER_PASSWORD))
        self.assertNotIn(TEACHER_PASSWORD, stored)
        self.assertTrue(stored.startswith("pbkdf2_sha256$"))
        self.assertEqual(len(stored.split("$")), 4)
        self.assertGreater(int(stored.split("$")[1]), 0)

    def test_verification_accepts_the_right_password_only(self) -> None:
        row = self.conn.execute("SELECT password_hash FROM teachers").fetchone()
        self.assertTrue(identity.verify_secret(TEACHER_PASSWORD,
                                               row["password_hash"]))
        self.assertFalse(identity.verify_secret(TEACHER_PASSWORD + "x",
                                                row["password_hash"]))
        # A malformed stored value must not raise, just refuse.
        self.assertFalse(identity.verify_secret(TEACHER_PASSWORD, ""))
        self.assertFalse(identity.verify_secret(TEACHER_PASSWORD, "nope"))
        self.assertFalse(identity.verify_secret(None, "x$1$y$z"))  # type: ignore[arg-type]

    # -- what a caller may not learn -------------------------------------------
    def test_a_duplicate_email_is_refused_without_confirming_it(self) -> None:
        # Registration-level: the address is already the setUp teacher's.
        with self.assertRaises(errors.ApiError) as ctx:
            make_teacher(self.conn, email=TEACHER_EMAIL)
        self.assertEqual(ctx.exception.code, errors.TEACHER_TAKEN)
        # The message must not assert that the address is taken.
        self.assertNotIn("taken", ctx.exception.detail.lower())
        self.assertNotIn("exists", ctx.exception.detail.lower())

    def test_email_is_case_insensitive_for_uniqueness(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            make_teacher(self.conn, email=TEACHER_EMAIL.upper())
        self.assertEqual(ctx.exception.code, errors.TEACHER_TAKEN)

    def test_username_login_case_insensitive_and_email_still_works(self) -> None:
        made = make_teacher(self.conn, email="name.admin@example.invalid",
                            username="Admin")
        self.assertEqual(made["teacher"]["username"], "admin")
        by_username = login(self.conn, username="ADMIN")
        self.assertEqual(by_username["teacher"]["username"], "admin")
        by_email = login(self.conn, email="name.admin@example.invalid")
        self.assertEqual(by_email["teacher"]["id"], made["teacher"]["id"])

    def test_duplicate_username_is_refused_without_confirming_it(self) -> None:
        make_teacher(self.conn, email="first.admin@example.invalid",
                     username="admin")
        with self.assertRaises(errors.ApiError) as ctx:
            make_teacher(self.conn, email="second.admin@example.invalid",
                         username="ADMIN")
        self.assertEqual(ctx.exception.code, errors.TEACHER_TAKEN)
        self.assertNotIn("taken", ctx.exception.detail.lower())
        self.assertNotIn("exists", ctx.exception.detail.lower())

    def test_invalid_username_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            make_teacher(self.conn, email="bad.user@example.invalid",
                         username="bad name")
        self.assertEqual(ctx.exception.code, errors.INVALID_USERNAME)

    def test_unknown_username_and_wrong_password_are_indistinguishable(
            self) -> None:
        from app import directory as directory_mod
        from conftest import Directory
        directory = Directory(self.conn)
        make_teacher(self.conn, email="root.user@example.invalid",
                     username="rootuser")
        seen = {}
        for identifier, password in (("nosuchuser", TEACHER_PASSWORD),
                                     ("rootuser", "wrong-wrong-wrong")):
            try:
                directory.authenticate_teacher(
                    identifier, password, now_iso=directory_mod.now())
            except errors.ApiError as exc:
                seen[identifier] = (exc.code, exc.detail)
        self.assertEqual(len(set(seen.values())), 1,
                         "a caller must not be able to tell these apart")

    def test_a_known_bad_password_and_an_unknown_address_are_indistinguishable(
            self) -> None:
        seen = {}
        for address in (TEACHER_EMAIL, "nobody@example.invalid"):
            exc = self._attempt_login(email=address, password="wrong-wrong-wrong")
            seen[address] = (exc.code, exc.detail)
        self.assertEqual(len(set(seen.values())), 1,
                         "a caller must not be able to tell these apart")

    def test_a_disabled_teacher_is_indistinguishably_refused(self) -> None:
        self.conn.execute("UPDATE teachers SET is_disabled = 1 WHERE id = ?",
                          (self.teacher["id"],))
        exc = self._attempt_login()
        # The refusal must not reveal that the account exists but is disabled.
        self.assertEqual(exc.code, errors.BAD_CREDENTIALS)

    # -- session handling -------------------------------------------------------
    def test_logout_revokes_the_session(self) -> None:
        from conftest import Directory
        directory = Directory(self.conn)
        directory.revoke_session("Bearer %s" % self.session["access_token"])
        with self.assertRaises(errors.ApiError) as ctx:
            directory.auth_teacher("Bearer %s" % self.session["access_token"])
        self.assertIn(ctx.exception.code,
                      (errors.NOT_AUTHENTICATED, errors.SESSION_EXPIRED))

    def test_an_invalid_token_is_refused(self) -> None:
        from conftest import Directory
        with self.assertRaises(errors.ApiError) as ctx:
            Directory(self.conn).auth_teacher("Bearer not-a-real-token")
        self.assertEqual(ctx.exception.code, errors.NOT_AUTHENTICATED)

    def test_a_missing_token_is_refused(self) -> None:
        from conftest import Directory
        with self.assertRaises(errors.ApiError) as ctx:
            Directory(self.conn).auth_teacher(None)
        self.assertEqual(ctx.exception.code, errors.NOT_AUTHENTICATED)

    def test_msg_a_short_password_is_refused(self) -> None:
        with self.assertRaises(errors.ApiError) as ctx:
            make_teacher(self.conn, email="short@example.invalid", password="nope")
        self.assertEqual(ctx.exception.code, errors.WEAK_PASSWORD)

    def test_an_oversized_password_is_refused(self) -> None:
        # Bounded, so an unauthenticated caller cannot choose how expensive a
        # server-side PBKDF2 hash is by supplying a huge password.
        with self.assertRaises(errors.ApiError) as ctx:
            make_teacher(self.conn, email="long@example.invalid",
                         password="x" * 5000)
        self.assertEqual(ctx.exception.code, errors.WEAK_PASSWORD)

    # -- lockout -----------------------------------------------------------------
    def test_repeated_failures_lock_the_account(self) -> None:
        for _ in range(config.LOGIN_LOCKOUT_ATTEMPTS):
            self._attempt_login(password="wrong-wrong-wrong")
        exc = self._attempt_login()
        self.assertIn(exc.code, (errors.LOGIN_LOCKED, errors.BAD_CREDENTIALS))

    def test_the_lockout_covers_the_correct_password_too(self) -> None:
        # The lock is about the account, not about this particular try, so a
        # locked account refuses even the right password.
        for _ in range(config.LOGIN_LOCKOUT_ATTEMPTS):
            self._attempt_login(password="wrong-wrong-wrong")
        self.assertIsNotNone(self._attempt_login())

    # -- nothing sensitive is logged ----------------------------------------------
    def _captured_logs(self, call) -> str:
        logger = np_log.build_logger("phase3b.test-capture")
        stream = io.StringIO()
        handler = logging.StreamHandler(stream)
        logger.addHandler(handler)
        try:
            call()
        finally:
            logger.removeHandler(handler)
        return stream.getvalue()

    def test_no_log_contains_a_password(self) -> None:
        # Drive the FAILED login path - that is the one that handles a password -
        # rather than re-registering, which never authenticates at all.
        for _ in range(config.LOGIN_LOCKOUT_ATTEMPTS):
            self._attempt_login(password="wrong-wrong-wrong")
        captured = self._captured_logs(
            lambda: self._attempt_login(password="wrong-wrong-wrong"))
        self.assertNotIn("wrong-wrong-wrong", captured)

    def test_no_log_contains_a_session_token(self) -> None:
        from conftest import Directory
        token = self.session["access_token"]
        logged = self._captured_logs(
            lambda: Directory(self.conn).auth_teacher("Bearer %s" % token))
        self.assertNotIn(token, logged)

    def test_the_lockout_message_does_not_lead_a_counter(self) -> None:
        # "too many failed attempts" is a fine thing to say. What must never
        # appear is a number: "3 attempts left" tells an attacker exactly how
        # much budget remains on somebody else's account.
        for _ in range(config.LOGIN_LOCKOUT_ATTEMPTS):
            self._attempt_login(password="wrong-wrong-wrong")
        exc = self._attempt_login()
        self.assertIsNotNone(exc)
        import re

        self.assertIsNone(re.search(r"\d", exc.detail), exc.detail)


if __name__ == "__main__":
    unittest.main()
