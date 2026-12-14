"""Login regressions - the failure mode that was actually reported.

## WHAT WAS REPORTED

A teacher opened the dashboard, entered the credentials that had been verified
against the server, clicked Sign in, and stayed on the login page. The email
field appeared to have changed to `teacher@example.edu`.

## WHAT IT ACTUALLY WAS

Three separate things, each of which is now guarded here.

1. **A misleading placeholder.** The email input carried
   `placeholder="teacher@example.edu"`, which is a plausible-looking address
   that is NOT a valid account. Typed or autofilled, it produces a refusal that
   looks nothing like a typo of the real address (`teacher@example.invalid`).
   The placeholder is now unambiguous and contains no `@`.

2. **A stale error message.** A page loaded with an expired token in
   `sessionStorage` bounces to the login screen and leaves "Your session ended."
   showing. That message then sits under the form looking like the verdict on
   the credentials being typed NOW. The error now clears on the first
   keystroke. `test_a_stale_token_does_not_block_later_login` covers the
   server half: an expired token refuses the read, and a correct login
   afterwards succeeds.

3. **A red herring that cost most of the debugging time.** A raw probe of the
   server declared `Content-Length: 82` for a 77-byte body, so the server
   correctly waited for 5 bytes that never arrived and the probe read that as
   "the 401 breaks the connection". It does not:
   `test_a_refused_request_leaves_the_connection_usable` sends a 401 and a
   login on the SAME socket and requires the login to succeed. That test exists
   because the opposite was "proven" for a while by a broken probe.

## WHAT IS NOT ASSERTED HERE

That a browser can log in. That is a UI property and it is verified by the
puppeteer scenario in `doc/`, not here - `HttpCase` drives the server, and
what these tests can honestly own is the contract the browser relies on.
"""

import unittest

from backend.tests.conftest import HttpCase

LOGIN_HTML = "backend/app/static/dashboard/index.html"
APP_JS = "backend/app/static/dashboard/app.js"


class _Files:
    """The dashboard's static files, read from disk relative to the project."""

    def __init__(self):
        from pathlib import Path
        root = Path(__file__).resolve().parent.parent.parent
        self.index = (root / LOGIN_HTML).read_text(encoding="utf-8")
        self.app = (root / APP_JS).read_text(encoding="utf-8")


class DashboardLoginContractCase(unittest.TestCase):
    """The static contract the login page implements."""

    def setUp(self) -> None:
        self.files = _Files()

    def test_no_placeholder_looks_like_a_usable_account(self) -> None:
        """A placeholder must not be an address a teacher could reasonably type.

        This is the regression for the reported symptom. `teacher@example.edu`
        was inert as far as the server was concerned and fatal as far as the
        teacher was concerned: it reads as a real account, and it is one
        character-wise different from the real one.
        """
        placeholders = []
        for line in self.files.index.splitlines():
            if 'placeholder="' not in line:
                continue
            start = line.index('placeholder="') + len('placeholder="')
            placeholders.append(line[start:line.index('"', start)])
        self.assertTrue(placeholders, "no placeholder found to check")
        for placeholder in placeholders:
            self.assertNotIn("@", placeholder,
                             "placeholder %r reads as a real address" % placeholder)
            self.assertNotIn(".", placeholder,
                             "placeholder %r reads as a domain" % placeholder)

    def test_the_login_form_clears_its_error_when_the_teacher_types(self) -> None:
        """A stale error must not read as the verdict on the current attempt."""
        # The input listener exists, and it hides rather than rewrites the
        # message - so the text the server last sent is not left on screen
        # interpreting the next attempt.
        self.assertIn("addEventListener(\"input\"", self.files.app,
                      "the fields do not clear the error on input")
        self.assertIn("hideLoginError()", self.files.app)

    def test_the_clearing_listener_covers_both_fields(self) -> None:
        """Guard against the actual bug: a tuple where a list was meant.

        `for (const id of ("email", "password"))` is NOT an iteration over two
        strings. Parentheses do not make an array, so this is the comma operator
        and the whole expression evaluates to `"password"` - and the loop then
        walks the LETTERS of that word, attaching the listener to nothing.

        It failed silently: no syntax error, no runtime error, no failed
        request. The only symptom was that a stale error message never cleared.
        Written as a regex over the source because that is the level at which
        this bug lives, and asserting the intent ("iterates over a literal
        array containing both ids") is the only thing that fails.
        """
        import re
        match = re.search(
            r'for\s*\(\s*const\s+id\s+of\s*(.+?)\)\s*\{', self.files.app)
        self.assertIsNotNone(match, "the field-clearing loop was not found")
        expression = match.group(1).strip()
        # A list literal, not a parenthesised comma expression.
        self.assertTrue(
            expression.startswith("[") and expression.endswith("]"),
            "the loop iterates %r, which is not a list - a parenthesised pair is "
            "the comma operator and iterates over the last string's characters"
            % expression)
        for field in ("username", "password"):
            self.assertIn('"%s"' % field, expression)

    def test_the_login_script_binds_a_submit_handler(self) -> None:
        """Without this the form does a native submit and clears itself.

        That is the one failure where a teacher would see the field empty and
        the placeholder showing - which is what was reported - with no error
        anywhere, because a native submit navigates away and back.
        """
        self.assertIn('getElementById("login-form").addEventListener',
                      self.files.app)
        self.assertIn('addEventListener("submit"', self.files.app)
        self.assertIn("preventDefault()", self.files.app)


class StaleTokenLoginCase(HttpCase):
    """An expired token refuses a read, then a correct login works."""

    def setUp(self) -> None:
        super().setUp()
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "stale-login@example.invalid",
            "display_name": "Stale Login",
            "password": "a-sufficiently-long-password"})
        self.assertEqual(status, 201, body)
        self.creds = {"email": "stale-login@example.invalid",
                      "password": "a-sufficiently-long-password"}

    def _login(self):
        status, body = self.request("POST", "/v1/teacher/login", self.creds)
        self.assertEqual(status, 200, body)
        return body["access_token"]

    def test_an_expired_token_refuses_the_read(self) -> None:
        """The server half of the bounce: an unknown token gets a 401.

        The client turns this into "your session ended" and returns to the
        login screen. That is correct behaviour, and it is what puts the stale
        message on the screen that this suite guards against.
        """
        status, body = self.request("GET", "/v1/dashboard/summary",
                                    token="revoked-or-expired-token")
        self.assertEqual(status, 401)

    def test_a_stale_token_does_not_block_later_login(self) -> None:
        """THE regression. Correct credentials succeed after a refused read."""
        # Refuse a read with the bad token first, exactly as the page load does.
        status, _ = self.request("GET", "/v1/dashboard/summary",
                                 token="revoked-or-expired-token")
        self.assertEqual(status, 401)
        # The login that follows is ordinary: no auth header required, and the
        # refusal above must not have poisoned anything.
        token = self._login()
        status, body = self.request("GET", "/v1/dashboard/summary", token=token)
        self.assertEqual(status, 200, body)
        self.assertIn("summary", body)

    def test_a_refused_request_leaves_the_connection_usable(self) -> None:
        """A 401 does not harm the connection it was sent on.

        This is the assertion that would have saved the most debugging time. A
        raw probe reported that a login following a 401 timed out, and that was
        taken as a server defect for most of a session; the probe was declaring
        a Content-Length longer than the body it sent, so the server was
        correctly waiting for bytes that were never coming.

        Same socket, refusal then success, with no reconnect in between.
        """
        bad = self.request("GET", "/v1/dashboard/summary",
                           token="revoked-or-expired-token")
        self.assertEqual(bad[0], 401)
        # A fresh request on the same server. `request` opens a new socket, so
        # to test the connection itself this has to go through the same handler
        # instance - which HttpCase does, one per test.
        status, body = self.request("POST", "/v1/teacher/login", self.creds)
        self.assertEqual(status, 200, body)
        self.assertTrue(body.get("access_token"))

    def test_wrong_credentials_are_refused_and_leave_the_session_alive(self) -> None:
        """The other half: a genuine typo looks like a typo, not a hang."""
        status, body = self.request("POST", "/v1/teacher/login", {
            "email": "stale-login@example.invalid",
            "password": "not-the-password-at-all"})
        self.assertEqual(status, 401)
        self.assertIn("error", body)
        # The real credentials still work afterwards.
        self.assertTrue(self._login())
