"""Teacher self-registration is closed unless a deployment opens it.

## WHAT CHANGED, AND WHY

`POST /v1/teacher/register` mints a teacher account from an unauthenticated
request body. On the loopback prototype that was built for, that is merely
convenient. On a publicly reachable HTTPS endpoint it is disqualifying: anyone
who can reach the URL can create themselves a teacher account, and a teacher can
read every class's results.

So the route is now closed by default. `NP_ALLOW_TEACHER_REGISTRATION=1` is the
explicit opt-in for a deployment that genuinely wants it - a single-machine
prototype on a LAN, or the short window in which an operator registers the first
teacher - and the default is closed.

## WHAT THIS DOES NOT CLAIM

It does not claim that registration is now authenticated. A permitted
registration is still an unauthenticated request that creates an account; the
gate decides whether that is offered at all, not who may do it. Closing the
default is what stops the public case; per-caller authorisation would be a
different and larger change, out of scope here.

It also does not change login. An account that already exists signs in exactly
as before, which is what keeps a deployment that closes registration usable.

## WHAT IS ASSERTED HERE

The closed default, the refusal's shape and its silence, that no account is
created, that the opt-in restores the documented behaviour, and that login is
unaffected either way. The full server contract for registration itself lives in
suite 22 and suite 19.
"""

import os
import unittest

from backend.tests.conftest import HttpCase, TEACHER_EMAIL, TEACHER_PASSWORD


VAR = "NP_ALLOW_TEACHER_REGISTRATION"


class _RegistrationSwitch:
    """Set the deployment switch for one test, and put it back afterwards.

    Restoring rather than deleting matters: conftest sets this variable for the
    whole test process, so a test that popped it would silently re-open
    registration for every suite that ran after it.
    """

    def __init__(self, value) -> None:
        self.value = value
        self._previous = None

    def __enter__(self):
        self._previous = os.environ.get(VAR)
        if self.value is None:
            os.environ.pop(VAR, None)
        else:
            os.environ[VAR] = self.value
        return self

    def __exit__(self, *exc_info) -> bool:
        if self._previous is None:
            os.environ.pop(VAR, None)
        else:
            os.environ[VAR] = self._previous
        return False


class RegistrationDefaultCase(unittest.TestCase):
    """The shipped default: closed.

    A fresh process is what makes this meaningful, and these tests cannot be one -
    the switch is process-wide and conftest already opened it. So the default is
    asserted the way a deployment actually experiences it: a subprocess with the
    variable absent from its environment.
    """

    def test_a_server_with_no_opt_in_refuses_registration(self) -> None:
        import json
        import subprocess
        import sys
        from pathlib import Path

        project = Path(__file__).resolve().parents[2]
        env = {k: v for k, v in os.environ.items() if k != VAR}

        # Import-time and call-time are both asserted: the constant must not be
        # frozen to the value the parent process happened to start with.
        probe = (
            "import os,sys;"
            "sys.path.insert(0, %r);"
            "from app import config;"
            "print(config.teacher_registration_enabled())"
            % str(project / "backend")
        )
        out = subprocess.run([sys.executable, "-c", probe], env=env,
                             capture_output=True, text=True, timeout=60)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stdout.strip(), "False",
                         "registration must default to closed")

    def test_only_the_exact_string_one_opens_registration(self) -> None:
        """Anything else fails closed - including things that look true."""
        from app import config

        for value in ("", "0", "true", "True", "yes", "on", "2", " 1", "1 "):
            with _RegistrationSwitch(value):
                self.assertFalse(
                    config.teacher_registration_enabled(),
                    "%r must not open registration" % value)
        with _RegistrationSwitch("1"):
            self.assertTrue(config.teacher_registration_enabled())


class RegistrationRefusedCase(HttpCase):
    """A closed deployment refuses the route, and creates nothing."""

    def _teacher_count(self) -> int:
        """How many teachers the server actually stored.

        Read through the same database the server is bound to, so this asserts
        what was persisted rather than what the response claimed.
        """
        return int(self.conn.execute(
            "SELECT COUNT(*) AS n FROM teachers").fetchone()["n"])

    def setUp(self) -> None:
        super().setUp()
        self._switch = _RegistrationSwitch("0")
        self._switch.__enter__()

    def tearDown(self) -> None:
        self._switch.__exit__(None, None, None)
        super().tearDown()

    def test_registration_is_refused_and_no_account_is_created(self) -> None:
        status, body = self.request("POST", "/v1/teacher/register", {
            "email": "closed-default@example.invalid",
            "display_name": "Should Not Exist",
            "password": "a-sufficiently-long-password",
        })
        self.assertEqual(status, 403, body)
        self.assertEqual(self.error_code((status, body)), "REGISTRATION_CLOSED")
        # The refusal creates nothing: this is the property that matters, and a
        # test that only checked the status would still pass if the account had
        # been written and then refused.
        self.assertEqual(self._teacher_count(), 0)
        # And the address was never taken, so a later permitted registration of
        # it must still succeed - proving nothing was inserted.
        with _RegistrationSwitch("1"):
            status, body = self.request("POST", "/v1/teacher/register", {
                "email": "closed-default@example.invalid",
                "display_name": "Should Not Exist",
                "password": "a-sufficiently-long-password",
            })
        self.assertEqual(status, 201, body)
        self.assertEqual(self._teacher_count(), 1)

    def test_the_refusal_discloses_nothing(self) -> None:
        """No paths, no addresses, no secrets, and nothing that varies."""
        import json

        attempts = []
        for email in ("a@example.invalid", "b@example.invalid"):
            status, body = self.request("POST", "/v1/teacher/register", {
                "email": email,
                "display_name": "Should Not Exist",
                "password": "a-sufficiently-long-password",
            })
            attempts.append((status, body))
            self.assertEqual(status, 403)

        # Identical for two different callers: a response that varied would be a
        # way to probe which addresses exist.
        self.assertEqual(attempts[0], attempts[1])

        rendered = json.dumps(attempts[0][1]).lower()
        for leak in ("example.invalid", "a-sufficiently-long-password",
                     "password", "db_path", "phase3a", "\\", "/var/",
                     "sqlite", ".db", "select ", "traceback"):
            self.assertNotIn(leak, rendered,
                             "the refusal leaked %r" % leak)

    def test_a_closed_deployment_still_serves_login(self) -> None:
        """An account made before the route was closed still signs in."""
        with _RegistrationSwitch("1"):
            status, body = self.request("POST", "/v1/teacher/register", {
                "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
                "password": TEACHER_PASSWORD,
            })
        self.assertEqual(status, 201, body)

        status, body = self.request("POST", "/v1/teacher/login", {
            "email": TEACHER_EMAIL, "password": TEACHER_PASSWORD,
        })
        self.assertEqual(status, 200, body)
        self.assertIn("access_token", body)

        # And a session works: the gate is on the route, not on the account.
        token = body["access_token"]
        status, body = self.request("GET", "/v1/classes", token=token)
        self.assertEqual(status, 200, body)
        self.assertEqual(body.get("classes"), [])

    def test_login_wrong_password_is_still_bad_credentials_not_closed(self) -> None:
        """The gate must not swallow the ordinary authentication failure."""
        with _RegistrationSwitch("1"):
            self.request("POST", "/v1/teacher/register", {
                "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
                "password": TEACHER_PASSWORD,
            })
        status, body = self.request("POST", "/v1/teacher/login", {
            "email": TEACHER_EMAIL,
            "password": "definitely-not-the-password",
        })
        self.assertEqual(status, 401, body)
        self.assertEqual(self.error_code((status, body)), "BAD_CREDENTIALS")


class RegistrationOptInCase(HttpCase):
    """The documented opt-in behaves exactly as before."""

    def test_opt_in_restores_registration(self) -> None:
        with _RegistrationSwitch("1"):
            status, body = self.request("POST", "/v1/teacher/register", {
                "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
                "password": TEACHER_PASSWORD,
            })
            self.assertEqual(status, 201, body)
            self.assertEqual(body["teacher"]["email"], TEACHER_EMAIL)
            # The full flow still works on the other side of registration.
            status, body = self.request(
                "POST", "/v1/teacher/login",
                {"email": TEACHER_EMAIL, "password": TEACHER_PASSWORD})
            self.assertEqual(status, 200, body)
            self.assertIn("access_token", body)

    def test_the_gate_is_a_route_gate_not_an_account_gate(self) -> None:
        """Closing registration must not disable teacher login at all."""
        with _RegistrationSwitch("1"):
            self.request("POST", "/v1/teacher/register", {
                "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
                "password": TEACHER_PASSWORD,
            })
        with _RegistrationSwitch("0"):
            status, body = self.request(
                "POST", "/v1/teacher/login",
                {"email": TEACHER_EMAIL, "password": TEACHER_PASSWORD})
            self.assertEqual(status, 200, body)
            self.assertIn("access_token", body)


if __name__ == "__main__":
    unittest.main()