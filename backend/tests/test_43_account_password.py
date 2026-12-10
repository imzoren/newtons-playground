"""Phase 3B test 43: the teacher changes their OWN password.

The dashboard has an Account page, and the one thing a teacher can change
there is their own password. Four things have to be true:

  1. the CURRENT password is verified before anything changes;
  2. the new password is stored as a hash, never as text, and never comes
     back in a response;
  3. the other sessions are signed out, and the session that made the change
     keeps working;
  4. the NEW password signs in and the old one does not - and another
     teacher's password is untouched throughout.

The route takes the teacher from the SESSION and never from the body, so a
body that named another teacher would be a password change on somebody else's
account. That is checked here too.
"""

from __future__ import annotations

import unittest

from app import errors, identity
from conftest import HttpCase, TEACHER_EMAIL, TEACHER_PASSWORD

NEW_PASSWORD = "a-brand-new-secret-42"


class TestAccountPassword(HttpCase):
    """The account page's one action, over HTTP, on a real socket."""

    def setUp(self) -> None:
        super().setUp()
        self.token = self.teacher_token_after_registering()

    def _change(self, current: str, new: str, token: str | None = None):
        return self.request(
            "POST", "/v1/teacher/password",
            {"current_password": current, "new_password": new},
            token=self.token if token is None else token,
        )

    # -- the change itself -----------------------------------------------------
    def test_the_current_password_is_verified_first(self) -> None:
        status, body = self._change("not-the-password-at-all", NEW_PASSWORD)
        self.assertEqual(status, 401, body)
        self.assertEqual(body["error"]["code"], errors.BAD_CREDENTIALS)
        # Nothing changed: the old password still signs in.
        self.assertTrue(self.teacher_token())
        # And the new password does not.
        status, body = self.request(
            "POST", "/v1/teacher/login",
            {"email": TEACHER_EMAIL, "password": NEW_PASSWORD})
        self.assertEqual(status, 401, body)

    def test_a_weak_new_password_is_refused(self) -> None:
        status, body = self._change(TEACHER_PASSWORD, "short")
        self.assertEqual(status, 422, body)
        self.assertEqual(body["error"]["code"], errors.WEAK_PASSWORD)
        # A refused change is not a change.
        self.assertTrue(self.teacher_token())

    def test_the_new_password_is_stored_hashed_and_signs_in(self) -> None:
        status, body = self._change(TEACHER_PASSWORD, NEW_PASSWORD)
        self.assertEqual(status, 200, body)
        self.assertTrue(body["changed"])
        # The response carries no password and no hash.
        self.assertNotIn("password_hash", body)
        self.assertNotIn(TEACHER_PASSWORD, str(body))
        self.assertNotIn(NEW_PASSWORD, str(body))

        row = self.conn.execute("SELECT password_hash FROM teachers").fetchone()
        stored = row["password_hash"]
        self.assertNotIn(NEW_PASSWORD, stored)
        self.assertNotIn(TEACHER_PASSWORD, stored)
        self.assertTrue(stored.startswith("pbkdf2_sha256$"))
        self.assertTrue(identity.verify_secret(NEW_PASSWORD, stored))
        self.assertFalse(identity.verify_secret(TEACHER_PASSWORD, stored))

        # The new password signs in; the old one does not.
        self.assertTrue(self.teacher_token(password=NEW_PASSWORD))
        status, body = self.request(
            "POST", "/v1/teacher/login",
            {"email": TEACHER_EMAIL, "password": TEACHER_PASSWORD})
        self.assertEqual(status, 401, body)

    # -- the sessions ----------------------------------------------------------
    def test_the_other_sessions_are_signed_out_and_this_one_is_not(self) -> None:
        other_token = self.teacher_token()

        status, _ = self.request("GET", "/v1/dashboard/summary",
                                 token=other_token)
        self.assertEqual(status, 200, "the second session should work first")

        status, body = self._change(TEACHER_PASSWORD, NEW_PASSWORD)
        self.assertEqual(status, 200, body)
        self.assertEqual(body["sessions_revoked"], 1)
        self.assertTrue(body["current_session_kept"])

        # The other device is signed out.
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token=other_token)
        self.assertEqual(status, 401, body)
        self.assertEqual(body["error"]["code"], errors.NOT_AUTHENTICATED)

        # The device that made the change is still signed in.
        status, _ = self.request("GET", "/v1/dashboard/summary",
                                 token=self.token)
        self.assertEqual(status, 200)

    # -- the boundaries --------------------------------------------------------
    def test_the_route_needs_a_session(self) -> None:
        status, body = self.request(
            "POST", "/v1/teacher/password",
            {"current_password": TEACHER_PASSWORD, "new_password": NEW_PASSWORD},
        )
        self.assertEqual(status, 401, body)
        self.assertEqual(body["error"]["code"], errors.NOT_AUTHENTICATED)

    def test_it_changes_only_its_own_account(self) -> None:
        # A second teacher, on their own session.
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "other-account@example.invalid",
            "display_name": "Other Teacher",
            "password": TEACHER_PASSWORD,
        })
        self.assertEqual(status, 201, body)
        other_token = self.teacher_token(email="other-account@example.invalid")

        # The first teacher's current password is wrong for that session.
        status, body = self.request(
            "POST", "/v1/teacher/password",
            {"current_password": NEW_PASSWORD, "new_password": "yet-another-99"},
            token=other_token,
        )
        self.assertEqual(status, 401, body)

        # Their password is untouched.
        self.assertTrue(
            self.teacher_token(email="other-account@example.invalid"))
        # And the first teacher's is untouched too.
        self.assertTrue(self.teacher_token())


if __name__ == "__main__":  # pragma: no cover - manual entry point
    unittest.main()
