"""Public-surface hygiene: the health check, the login page's headers, and the
bootstrap path that replaces the open registration route.

## WHY THE HEALTH ENDPOINT CHANGED

`GET /v1/healthz` is unauthenticated, so its body is public by definition. It
answered with `config.describe()`, which carries the absolute filesystem path of
the database, the absolute path of the question bank, and the bind host. That is
a map of the server's disk layout and its listening ports, free to anyone who
sent one GET, and one reverse proxy away from the public internet.

It now answers `{status, variant}` and nothing that describes the machine. The
descriptive answer is still available behind `NP_HEALTH_VERBOSE=1`, because an
operator debugging on the box genuinely wants it - but that is a decision a
deployment makes, never a default.

## WHY THIS FILE TOUCHES AN EXISTING TEST

Suite 39 asserted that the LOOPBACK health check still described itself, because
its job was proving the LAN proxy redacts those keys. That assertion was
correct about the proxy and wrong about the loopback answer: with the leak
removed at the source there is nothing left for the proxy to redact, so the test
now asserts the stronger property - neither answer carries a path. The proxy's
own redaction is still asserted; it is simply no longer the only line of defence.

## WHAT IS ASSERTED HERE

- the public health answer carries no path, no host and no configuration;
- the descriptive answer is still reachable, explicitly, for an operator;
- the dashboard carries the browser protections a token-holding login page
  needs, and the policy does not break the page it protects;
- the bootstrap tool refuses to run without an explicit database.
"""

import os
import unittest

from backend.tests.conftest import HttpCase, TEACHER_EMAIL, TEACHER_PASSWORD


class _environment:
    """Set environment variables for one test and put them back."""

    def __init__(self, **values) -> None:
        self.values = values
        self._previous = {}

    def __enter__(self):
        for name, value in self.values.items():
            self._previous[name] = os.environ.get(name)
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value
        return self

    def __exit__(self, *exc_info):
        for name, value in self._previous.items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value
        return False


class HealthEndpointCase(HttpCase):
    """What an anonymous caller can learn from the health check."""

    def test_the_public_health_answer_describes_nothing(self) -> None:
        with _environment(NP_HEALTH_VERBOSE=None):
            status, body = self.request("GET", "/v1/healthz")
        self.assertEqual(status, 200)
        self.assertEqual(body, {"status": "ok",
                                "variant": "phase3b-local-only"})

    def test_no_path_host_or_configuration_is_disclosed(self) -> None:
        import json

        with _environment(NP_HEALTH_VERBOSE=None):
            status, _body, headers = _request(self, "GET", "/v1/healthz")
        self.assertEqual(status, 200)
        raw = json.dumps(_body).lower()
        for leak in ("db_path", "bank_source", "phase3a", ".db", ".json",
                     "sqlite", str(self.db_path).lower(), "\\", "/var/",
                     "127.0.0.1", "traceback"):
            self.assertNotIn(leak, raw, "the health check leaked %r" % leak)

    def test_the_descriptive_answer_is_still_available_on_request(self) -> None:
        """An operator working on the machine can still be told what it runs."""
        with _environment(NP_HEALTH_VERBOSE="1"):
            status, body = self.request("GET", "/v1/healthz")
        self.assertEqual(status, 200)
        self.assertEqual(body["status"], "ok")
        self.assertIn("db_path", body)
        self.assertTrue(body["db_path"].endswith(".db"))


class DashboardHeadersCase(HttpCase):
    """The login page's own browser protections."""

    def _html(self):
        return _request(self, "GET", "/")

    def test_the_login_page_carries_the_browser_protections(self) -> None:
        status, _body, headers = self._html()
        self.assertEqual(status, 200)
        csp = headers.get("content-security-policy", "")
        self.assertIn("default-src 'self'", csp)
        self.assertIn("frame-ancestors 'none'", csp)
        self.assertIn("object-src 'none'", csp)
        self.assertEqual(headers.get("x-frame-options"), "DENY")
        self.assertEqual(headers.get("referrer-policy"), "no-referrer")
        self.assertIn("max-age=31536000",
                      headers.get("strict-transport-security", ""))
        self.assertEqual(headers.get("x-content-type-options"), "nosniff")

    def test_the_policy_does_not_break_the_page_it_protects(self) -> None:
        """`default-src 'self'` is only safe if the page really is self-only.

        An inline <script>, an inline style attribute or an on* handler would be
        blocked by this policy, so their absence is what makes the policy
        deployable rather than merely strict. If a future dashboard needs one,
        this test is what should fail first.
        """
        status, body, headers = self._html()
        self.assertEqual(status, 200)
        page = body.decode("utf-8")
        self.assertNotIn("<script>", page.replace(" ", ""))
        self.assertNotIn("style=", page)
        for handler in ("onclick=", "onload=", "onerror=", "onsubmit="):
            self.assertNotIn(handler, page)

        # And the scripts it does reference are same-origin, which is what the
        # policy allows.
        self.assertIn('src="/static/app.js"', page)

    def test_api_json_responses_are_not_given_a_document_policy(self) -> None:
        """CSP/HSTS belong on the document, not on every JSON reply."""
        status, _body, headers = _request(
            self, "POST", "/v1/teacher/login",
            {"email": TEACHER_EMAIL, "password": TEACHER_PASSWORD})
        self.assertEqual(status, 401)
        self.assertNotIn("content-security-policy", headers)


class BootstrapTeacherCase(unittest.TestCase):
    """The supported way to create the first teacher."""

    def test_it_refuses_to_run_without_an_explicit_database(self) -> None:
        """Pointed at nothing, it must stop rather than guess.

        The default database is the DEVELOPMENT one. A bootstrap command that
        silently fell back to it would put a real teacher's credentials into the
        wrong file, which is the failure this refuses.
        """
        from backend import tools

        with _environment(NP_DB_PATH=None):
            self.assertEqual(tools.create_teacher(), 2)

    def test_it_is_reachable_as_a_documented_command(self) -> None:
        from backend import tools

        self.assertIn("create_teacher", tools.COMMANDS)


def _request(case: HttpCase, method: str, path: str, body=None, headers=None):
    """`HttpCase.request` plus the response headers, and safe on an HTML page.

    The dashboard is not JSON, so a helper that decodes unconditionally would
    fail on the very response whose headers it is here to check.
    """
    import json
    import urllib.error
    import urllib.request

    data = None
    sent = dict(headers or {})
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        sent["Content-Type"] = "application/json"
    request = urllib.request.Request(
        "http://127.0.0.1:%d%s" % (case.port, path),
        data=data, method=method, headers=sent)

    def decode(raw: bytes, headers_map):
        if "json" in headers_map.get("content-type", ""):
            return json.loads(raw.decode("utf-8")) if raw else {}
        return raw

    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            raw = response.read()
            got = {k.lower(): v for k, v in response.headers.items()}
            return response.status, decode(raw, got), got
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        got = {k.lower(): v for k, v in exc.headers.items()}
        return exc.code, decode(raw, got), got


if __name__ == "__main__":
    unittest.main()