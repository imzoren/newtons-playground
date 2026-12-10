"""Rate limiting for the CPU-expensive unauthenticated routes.

## WHAT IS BEING PROTECTED, AND WHY IT NEEDED PROTECTING

Teacher login, enrollment and assessment authorization each hash a secret the
caller has not yet proved it may present: PBKDF2-HMAC-SHA256 at 260,000
iterations, roughly 0.2-0.4 s of CPU. The existing per-account lockouts cannot
cover that, because an attacker guessing addresses the server does not know
cannot trip a lockout keyed on an account that does not exist. So a caller with
no credentials at all could buy server CPU one request at a time.

The limiter is keyed on the socket peer. It is a fixed window per connection,
in memory, bounded by a hard ceiling on tracked keys, and it fails CLOSED if
that ceiling is reached.

## WHAT THESE TESTS HOLD IT TO

The behaviour that matters is not "there is a limiter" but that it cannot be
dodged and cannot hurt a real classroom:

- it counts correctly, and expires;
- threads cannot slip past it by arriving at once;
- many distinct callers cannot grow it without limit;
- a `X-Forwarded-For` header - absent, spoofed, or varied per request - buys
  nothing, because the key is the socket peer and not a header;
- a refusal says nothing about the server and repeats no credential;
- and the routes a classroom actually uses still work.

## WHAT IS DELIBERATELY NOT TESTED HERE

That the shipped defaults are the right numbers. That is a judgement about how
many teachers sign in together at a bell, documented in `config.py`; asserting
it in a test would freeze a tuning decision into a specification.

The full classroom flow - authorize, submit, and every queue behaviour - is not
re-derived here either. Suites 26, 28, 29, 31 and 35 already own that end to
end, and they run in the full suite; duplicating them here would give the
impression of coverage while adding a second thing to keep in step.
"""

import json
import socket
import threading
import unittest
import urllib.error
import urllib.request

from backend.tests.conftest import (HttpCase, TEACHER_EMAIL, TEACHER_PASSWORD,
                                    make_teacher, make_class, make_roster_entry)
from app import ratelimit


class _Clock:
    """A clock the test owns, so 'the window expires' is exact."""

    def __init__(self, start: float = 1000.0) -> None:
        self.now = start

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


class _open_registration:
    """Set the registration gate for one test, then put it back.

    The harness opens registration process-wide (conftest), so a test that
    needs the CLOSED policy has to close it explicitly - and a test that needs
    it open has to say so, rather than relying on that default.
    """

    def __init__(self, value: str = "1") -> None:
        self.value = value

    def __enter__(self):
        import os
        self._previous = os.environ.get("NP_ALLOW_TEACHER_REGISTRATION")
        os.environ["NP_ALLOW_TEACHER_REGISTRATION"] = self.value
        return self

    def __exit__(self, *exc_info):
        import os
        if self._previous is None:
            os.environ.pop("NP_ALLOW_TEACHER_REGISTRATION", None)
        else:
            os.environ["NP_ALLOW_TEACHER_REGISTRATION"] = self._previous
        return False


def _read_one_response(sock):
    """Read exactly one HTTP/1.1 response off a raw socket."""
    data = b""
    while b"\r\n\r\n" not in data:
        chunk = sock.recv(65536)
        if not chunk:
            raise AssertionError("the server closed before the headers")
        data += chunk
    head, _, rest = data.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    status = int(lines[0].split()[1])
    headers = {}
    for line in lines[1:]:
        name, _, value = line.partition(":")
        headers[name.strip().lower()] = value.strip()
    declared = int(headers.get("content-length", "0"))
    body = rest
    while len(body) < declared:
        chunk = sock.recv(declared - len(body))
        if not chunk:
            break
        body += chunk
    return status, headers, body


def _request_with_headers(case: HttpCase, method: str, path: str, body=None,
                          headers=None):
    """`HttpCase.request`, but also handing back the response headers.

    `Retry-After` is the whole point of a 429 and `HttpCase` does not surface
    headers, so this is the one thing it cannot do.
    """
    data = None
    sent = dict(headers or {})
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        sent["Content-Type"] = "application/json"
    request = urllib.request.Request(
        "http://127.0.0.1:%d%s" % (case.port, path),
        data=data, method=method, headers=sent)
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            raw = response.read()
            return (response.status,
                    (json.loads(raw.decode("utf-8")) if raw else {}),
                    {k.lower(): v for k, v in response.headers.items()})
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        return (exc.code,
                (json.loads(raw.decode("utf-8")) if raw else {}),
                {k.lower(): v for k, v in exc.headers.items()})


# ---------------------------------------------------------------------------
# The limiter itself
# ---------------------------------------------------------------------------

class RateLimiterUnitCase(unittest.TestCase):
    """No server, no sleeping, no wall clock: the decision function alone."""

    def test_requests_under_the_limit_are_allowed(self) -> None:
        limiter = ratelimit.RateLimiter(5, 60.0, clock=_Clock())
        for _ in range(5):
            self.assertTrue(limiter.check("198.51.100.1").allowed)

    def test_exceeding_the_limit_is_refused_with_a_retry_after(self) -> None:
        limiter = ratelimit.RateLimiter(3, 60.0, clock=_Clock())
        for _ in range(3):
            limiter.check("198.51.100.1")
        decision = limiter.check("198.51.100.1")
        self.assertFalse(decision.allowed)
        self.assertGreaterEqual(decision.retry_after, 1)
        self.assertLessEqual(decision.retry_after, 60)
        # Still refused for the rest of the window, and the count does not
        # creep past the limit either.
        self.assertFalse(limiter.check("198.51.100.1").allowed)
        self.assertFalse(limiter.check("198.51.100.1").allowed)

    def test_the_window_expires_and_the_caller_is_served_again(self) -> None:
        clock = _Clock()
        limiter = ratelimit.RateLimiter(2, 60.0, clock=clock)
        limiter.check("198.51.100.1")
        limiter.check("198.51.100.1")
        self.assertFalse(limiter.check("198.51.100.1").allowed)

        clock.advance(59)
        self.assertFalse(limiter.check("198.51.100.1").allowed,
                         "the window is still open at 59s")

        clock.advance(2)
        self.assertTrue(limiter.check("198.51.100.1").allowed,
                        "a new window must serve the caller again")

    def test_each_caller_has_its_own_window(self) -> None:
        limiter = ratelimit.RateLimiter(1, 60.0, clock=_Clock())
        self.assertTrue(limiter.check("198.51.100.1").allowed)
        self.assertFalse(limiter.check("198.51.100.1").allowed)
        # One caller's exhaustion must not refuse a neighbour: a whole school
        # behind one address is the case this protects.
        self.assertTrue(limiter.check("198.51.100.2").allowed)

    def test_memory_stays_bounded_under_many_distinct_callers(self) -> None:
        limiter = ratelimit.RateLimiter(5, 60.0, max_entries=100, clock=_Clock())
        for i in range(5000):
            limiter.check("198.51.100.%d" % (i % 256))
        self.assertLessEqual(limiter.tracked_keys(), 100)

    def test_exhausting_capacity_fails_closed_rather_than_disabling(self) -> None:
        """A full table must refuse new callers, not wave them through.

        The failure this guards against is the tempting one - 'no room, so skip
        the check' - which switches the limiter off exactly when it is being
        leaned on hardest.
        """
        clock = _Clock()
        limiter = ratelimit.RateLimiter(5, 60.0, max_entries=10, clock=clock)
        for i in range(10):
            self.assertTrue(limiter.check("198.51.100.%d" % i).allowed)
        self.assertEqual(limiter.tracked_keys(), 10)

        decision = limiter.check("203.0.113.99")
        self.assertFalse(decision.allowed)
        self.assertGreaterEqual(decision.retry_after, 1)
        self.assertLessEqual(limiter.tracked_keys(), 10)

        # The refusal is temporary, never a lockout of a real address.
        clock.advance(61)
        self.assertTrue(limiter.check("203.0.113.99").allowed)

    def test_expired_entries_are_reclaimed(self) -> None:
        clock = _Clock()
        limiter = ratelimit.RateLimiter(5, 60.0, max_entries=10, clock=clock)
        for i in range(10):
            limiter.check("198.51.100.%d" % i)
        self.assertEqual(limiter.tracked_keys(), 10)
        clock.advance(61)
        limiter.check("203.0.113.1")
        self.assertLessEqual(limiter.tracked_keys(), 10)

    def test_concurrent_callers_cannot_bypass_the_limit(self) -> None:
        """Twenty threads, one budget of ten: exactly ten are served."""
        limiter = ratelimit.RateLimiter(10, 60.0, clock=_Clock())
        allowed = []
        lock = threading.Lock()

        def worker():
            if limiter.check("198.51.100.1").allowed:
                with lock:
                    allowed.append(1)

        threads = [threading.Thread(target=worker) for _ in range(20)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        self.assertEqual(len(allowed), 10)

    def test_a_misconfigured_limiter_is_refused_at_construction(self) -> None:
        for limit, window in ((0, 60.0), (-1, 60.0), (5, 0), (5, -1.0)):
            with self.assertRaises(ValueError):
                ratelimit.RateLimiter(limit, window)


# ---------------------------------------------------------------------------
# Applied by the server
# ---------------------------------------------------------------------------

class RateLimitedRouteCase(HttpCase):
    """The limiter as the server actually applies it, over a real socket."""

    def setUp(self) -> None:
        super().setUp()
        # Injected on the server instance, the same way the database is: one
        # test's budget can then never be spent by another test's server.
        self.httpd.rate_limits = {
            "login": ratelimit.RateLimiter(3, 60.0, name="login"),
        }

    def _login(self, headers=None):
        return _request_with_headers(
            self, "POST", "/v1/teacher/login",
            {"email": TEACHER_EMAIL, "password": TEACHER_PASSWORD},
            headers=headers)

    def test_under_the_limit_login_still_works(self) -> None:
        with _open_registration():
            status, body = self.request("POST", "/v1/teacher/register", {
                "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
                "password": TEACHER_PASSWORD})
            self.assertEqual(status, 201, body)
        for _ in range(3):
            status, body, _headers = self._login()
            self.assertEqual(status, 200, body)
            self.assertIn("access_token", body)

    def test_exceeding_the_limit_returns_429_with_retry_after(self) -> None:
        for _ in range(3):
            self._login()
        status, body, headers = self._login()

        self.assertEqual(status, 429, body)
        self.assertEqual(body.get("error", {}).get("code"), "RATE_LIMITED")
        retry_after = headers.get("retry-after")
        self.assertIsNotNone(retry_after,
                             "a 429 without Retry-After is not actionable")
        self.assertGreaterEqual(int(retry_after), 1)

    def test_a_forwarded_header_cannot_buy_a_fresh_budget(self) -> None:
        """Varying `X-Forwarded-For` per request must not reset the window.

        If the key were that header, every request would look like a brand new
        caller and the limit would never be reached at all - so this asserts the
        limiter is still refusing after the budget is spent, with the header
        changed on every single request.
        """
        for i in range(3):
            self._login(headers={"X-Forwarded-For": "203.0.113.%d" % i})

        for i in range(10, 15):
            status, _body, _headers = self._login(
                headers={"X-Forwarded-For": "203.0.113.%d" % i})
            self.assertEqual(status, 429)

    def test_the_refusal_discloses_nothing(self) -> None:
        for _ in range(4):
            status, body, _headers = self._login()
        self.assertEqual(status, 429)
        rendered = json.dumps(body).lower()
        for leak in (TEACHER_EMAIL.lower(), TEACHER_PASSWORD.lower(),
                     "phase3a", "db_path", "sqlite", ".db", "traceback",
                     "select ", "\\", "/var/", "198.51.100", "127.0.0.1"):
            self.assertNotIn(leak, rendered, "the 429 leaked %r" % leak)

    def test_a_policy_refusal_is_not_mistaken_for_a_rate_limit(self) -> None:
        """Registration keeps its own Phase 1 refusal on the same route.

        The two gates are different decisions - registration is closed by
        POLICY - and a rate limit must not be able to mask policy, or policy
        hide behind it. The harness opens registration, so it is closed here
        explicitly rather than assumed.
        """
        with _open_registration("0"):
            status, body = self.request("POST", "/v1/teacher/register", {
                "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
                "password": TEACHER_PASSWORD,
            })
        self.assertEqual(status, 403, body)
        self.assertEqual(body.get("error", {}).get("code"),
                         "REGISTRATION_CLOSED")


class KeepAliveAfterRefusalCase(HttpCase):
    """A refusal that comes before the body is read must not poison the socket.

    The limiter refuses before the route parses the body, so the request body
    is still sitting in the socket when the 429 is written. If it is left
    there, the next request on that keep-alive connection is parsed from the
    leftover bytes; if the socket is closed instead, Windows sends RST and the
    client can lose the 429 entirely (``ConnectionAbortedError`` /
    ``WinError 10053`` - how this was found in the full suite). One raw socket
    proves both halves: the 429 arrives, and the connection is still framed
    correctly afterwards.
    """

    def setUp(self) -> None:
        super().setUp()
        self.httpd.rate_limits = {
            "login": ratelimit.RateLimiter(3, 60.0, name="login"),
        }

    def test_the_429_arrives_and_the_connection_stays_usable(self) -> None:
        body = json.dumps({"email": TEACHER_EMAIL,
                           "password": TEACHER_PASSWORD}).encode("utf-8")
        request = (b"POST /v1/teacher/login HTTP/1.1\r\n"
                   b"Host: 127.0.0.1\r\n"
                   b"Content-Type: application/json\r\n"
                   b"Content-Length: " + str(len(body)).encode("ascii")
                   + b"\r\nConnection: keep-alive\r\n\r\n" + body)
        with socket.create_connection(("127.0.0.1", self.port),
                                      timeout=10) as sock:
            statuses = []
            for _ in range(4):
                sock.sendall(request)
                status, _headers, payload = _read_one_response(sock)
                statuses.append(status)
            self.assertEqual(429, statuses[-1],
                             "the refusal was never delivered: %r" % statuses)
            self.assertEqual("RATE_LIMITED",
                             json.loads(payload.decode("utf-8"))
                             ["error"]["code"])

            # The refused body must be gone from the stream: this request has
            # to be read as a request, not from the leftovers of the last one.
            sock.sendall(b"GET /v1/healthz HTTP/1.1\r\n"
                         b"Host: 127.0.0.1\r\n\r\n")
            status, _headers, payload = _read_one_response(sock)
            self.assertEqual(200, status, payload)
            self.assertEqual("ok", json.loads(payload.decode("utf-8"))["status"])


class ClassroomTrafficStillWorksCase(HttpCase):
    """A limiter must not become the reason a class cannot start."""

    def setUp(self) -> None:
        super().setUp()
        # A budget of ONE per route: any flow that quietly needed two calls to
        # one guarded route would fail here, which is the point.
        self.httpd.rate_limits = {
            name: ratelimit.RateLimiter(1, 60.0, name=name)
            for name in ("login", "register", "enroll", "authorize")
        }

    def test_teacher_login_and_student_enrollment_still_work(self) -> None:
        with _open_registration():
            status, body = self.request("POST", "/v1/teacher/register", {
                "email": TEACHER_EMAIL, "display_name": "HTTP Teacher",
                "password": TEACHER_PASSWORD})
            self.assertEqual(status, 201, body)

        status, body, _headers = _request_with_headers(
            self, "POST", "/v1/teacher/login",
            {"email": TEACHER_EMAIL, "password": TEACHER_PASSWORD})
        self.assertEqual(status, 200, body)
        self.assertIn("access_token", body)

        # Class, roster and PIN are made through the directory layer directly -
        # the same helpers the other suites use - so this test is about the two
        # GUARDED routes, not about the teacher's dashboard plumbing. A
        # different teacher address, because the HTTP one above already exists.
        teacher = make_teacher(self.conn,
                               email="rate-limit-teacher@example.invalid")
        klass = make_class(self.conn, teacher["teacher_id"])
        roster = make_roster_entry(self.conn, teacher["teacher_id"],
                                   klass["id"])

        status, body, _headers = _request_with_headers(
            self, "POST", "/v1/enroll/link", {
                "class_code": klass["class_code"],
                "roster_ref": roster["roster_ref"],
                "pin": roster["pin"],
                "device_uid": "cloud-phase2-device-0001",
                "app_version": "1.1",
            })
        self.assertEqual(status, 200, body)
        self.assertTrue(body.get("credential"), body)

    def test_the_offline_sync_route_is_not_rate_limited(self) -> None:
        """`/v1/attempts:sync` answers its own refusal, never a 429.

        It is not guarded: a device credential is an indexed hash lookup, not
        PBKDF2, so the amplification this limiter exists for cannot happen
        there. It must keep answering with its own code.
        """
        status, body = self.request("POST", "/v1/attempts:sync", {
            "attempts": [],
        }, headers={"X-Device-Credential": "not-a-real-credential"})
        self.assertNotEqual(status, 429, body)
        self.assertEqual(body.get("error", {}).get("code"),
                         "ENROLLMENT_REQUIRED")

    def test_the_retired_route_still_answers_410(self) -> None:
        """A guard must not quietly shadow the retired route's own answer."""
        status, body = self.request("POST", "/v1/attempts:batch", {})
        self.assertEqual(status, 410, body)


if __name__ == "__main__":
    unittest.main()