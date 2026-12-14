"""The local HTTP server.

Python's standard library only, and bound to loopback by default.

## Phase 3B routes

Teacher routes require a bearer session. Every class and roster query takes the
teacher's id from the session and re-checks ownership in the directory layer, so
a request cannot name another teacher's class by guessing its number - and a
teacher's own request cannot either, because the check is not "is this class
real" but "is this class REAL AND YOURS".

Enrollment requires no session. It is the only route a student device calls, and
it is deliberately the slowest to trust: class code + roster reference + PIN, one
live device per roster entry, one shared refusal for every failure mode, and a
bounded number of attempts before a teacher must reissue.

## Phase 3C routes

`POST /v1/attempts:sync` ingests queued official attempts and REQUIRES a live
device credential. An unbound request is refused rather than downgraded: an
unattributed official record is worse than one that waits in the learner's queue
until they enrol. The Phase 3A route is unchanged and still accepts unbound
requests attributed to a claimed `student_uid`.

## Phase 1: classroom assessment windows, and protected official ingestion

`/v1/attempts:batch` is RETIRED. It accepted an official attempt attributed to a
`student_uid` the caller merely claimed, which meant anyone who could reach the
server could file a scored official record under any identity. It is answered
410 Gone rather than removed outright, so a client that knew it gets a code it
can recognise instead of a bare "no such route".

The route that replaces it is `POST /v1/attempts:submit`, and it requires all
three of: a live device credential, a single-use assessment grant, and a content
session matching that grant. Every attempt this server accepts from here on is
attributable to an enrolled student and authorized by a teacher.

## Attempt attribution

A device credential MAY accompany an attempt batch. When it does, the server
resolves which roster record the installation is bound to and stamps that on the
attempt. `student_uid` and `device_uid` still come from the client - they are the
installation's own identifiers and are checked against the binding - but
`student_id` never does. A bound installation cannot attribute its attempts to
a student it is not linked to.
"""

from __future__ import annotations

import json
import re
import sqlite3
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from pathlib import Path

from . import auth_dev  # noqa: F401  - kept importable for the retired batch route's history
from . import classroom as classroom_mod
from . import config
from . import dashboard as dashboard_mod
from . import db
from . import directory as directory_mod
from . import errors
from . import logging as np_log
from . import payload
from . import ratelimit
from . import records
from . import semantic
from . import store
from . import sync as sync_mod
from . import verify

_LOG = np_log.build_logger("phase3b.server")

# --------------------------------------------------------------------------
# Connections are per THREAD, not per process. `ThreadingHTTPServer` handles
# each request on a worker thread, and a SQLite connection created on the main
# thread cannot be used from another - sharing one would also serialise requests
# against the very write lock the transaction is built to manage properly.
# One connection per worker is cheap: it is a file handle and a page cache.
# --------------------------------------------------------------------------
_CONN = threading.local()

# Routes that hash an unverified secret, and so cost the server real CPU before
# they know who is calling. Keyed by (method, route) exactly as the router
# matches them.
#
# `POST /v1/attempts:submit` and `/v1/attempts:sync` are deliberately NOT here:
# both authenticate a device credential by an indexed hash lookup, not PBKDF2,
# and both carry their own per-device throttles. `GET /v1/healthz` is a constant
# response and is left completely untouched.
_GUARDED_ROUTES = {
    ("POST", "/v1/teacher/login"): "login",
    ("POST", "/v1/teacher/register"): "register",
    ("POST", "/v1/enroll/link"): "enroll",
    ("POST", "/v1/students/register"): "enroll",
    ("POST", "/v1/assessments/authorize"): "authorize",
}


def _guarded_route(method: str, route: str) -> str | None:
    return _GUARDED_ROUTES.get((method, route))


# One set of limiters per server, built once. Without the lock two request
# threads arriving together could each build a set, and half the requests would
# be counted against a limiter nobody is reading - which is a limiter that looks
# configured and does nothing.
_LIMITER_INIT_LOCK = threading.Lock()


def _server_limiters(server) -> dict:
    limiters = getattr(server, "rate_limits", None)
    if limiters is None:
        with _LIMITER_INIT_LOCK:
            limiters = getattr(server, "rate_limits", None)
            if limiters is None:
                limiters = ratelimit.default_limits()
                server.rate_limits = limiters
    return limiters


def _conn():
    conn = getattr(_CONN, "conn", None)
    if conn is None:
        # The request's server instance decides which database this is. Only
        # when nothing is pinned does the ordinary configured path apply.
        conn = db.connect(getattr(_CONN, "db_path", None))
        db.up(conn)
        _CONN.conn = conn
        # Every helper that captured the PREVIOUS connection is dropped here.
        #
        # `ThreadingHTTPServer` runs one thread per request and `_CONN` is a
        # `threading.local`, so the holders above are in fact per-request. When
        # the previous request's connection is closed - which `_dispatch` does
        # in its `finally`, on purpose, to stop leaking SQLite handles - any
        # cached helper still bound to it must be discarded with it. Holding a
        # stale one means the next request runs against a closed database and
        # fails with `Cannot operate on a closed database`, a 500.
        #
        # `dashboard` was missing from this list for a while, which is exactly
        # that bug: the first dashboard request succeeded, the connection was
        # closed, and every one after it answered 500.
        _CONN.register = None
        _CONN.directory = None
        _CONN.classroom = None
        _CONN.dashboard = None
    return conn


def _register() -> store.Register:
    register = getattr(_CONN, "register", None)
    if register is None:
        register = store.Register(_conn())
        _CONN.register = register
    return register


def _directory() -> directory_mod.Directory:
    directory = getattr(_CONN, "directory", None)
    if directory is None:
        directory = directory_mod.Directory(_conn())
        _CONN.directory = directory
    return directory


def _classroom() -> classroom_mod.ClassroomSessions:
    sessions = getattr(_CONN, "classroom", None)
    if sessions is None:
        sessions = classroom_mod.ClassroomSessions(_conn())
        _CONN.classroom = sessions
    return sessions


def _dashboard() -> dashboard_mod.Dashboard:
    board = getattr(_CONN, "dashboard", None)
    if board is None:
        board = dashboard_mod.Dashboard(_conn())
        _CONN.dashboard = board
    return board


def _release_thread_connection() -> None:
    """Close this thread's cached connection and services.

    Called at the end of every request. `ThreadingHTTPServer` gives each request
    a fresh thread, so a connection left cached on that thread is unreachable
    once the thread dies - but never actually closed. On Windows the file handle
    survives the thread, and on SQLite that pins the database file: the suite's
    cleanup then cannot delete it, and a long-running server accumulates one open
    handle per request forever.
    """
    conn = getattr(_CONN, "conn", None)
    if conn is not None:
        try:
            conn.close()
        except sqlite3.Error:
            # Nothing useful to do: the request is already over.
            pass
    _CONN.conn = None
    _CONN.register = None
    _CONN.directory = None
    _CONN.classroom = None
    _CONN.dashboard = None


# Kept for the tests, which reset the main thread's connection between cases.
_reset_for_testing = _release_thread_connection


class Handler(BaseHTTPRequestHandler):
    server_version = "NewtonPlaygroundPhase3B"
    protocol_version = "HTTP/1.1"

    # How long a single connection may sit idle before it is torn down.
    #
    # ## WHY THIS EXISTS
    #
    # `ThreadingHTTPServer` runs one thread per connection and, with HTTP/1.1
    # keep-alive, that thread stays alive between requests waiting on
    # `readline()`. Two ways to hold a thread indefinitely:
    #
    #   - a client that declares a `Content-Length` it then does not send. The
    #     handler blocks mid-body waiting for bytes that never arrive;
    #   - any client that abandons a socket without the close being observed.
    #
    # Either way the thread is never reclaimed. Enough of them and the server
    # stops answering entirely - which presents as a login that is submitted and
    # simply never responds, with no error anywhere. This was reproduced during
    # debugging: the server had 24 threads, 13 sockets in CLOSE_WAIT, and served
    # nothing, while the client sat on a request that would never return.
    #
    # A timeout makes every thread self-reclaim. `StreamRequestHandler.setup`
    # applies it to the socket, and `handle_one_request` turns the resulting
    # `socket.timeout` into a clean connection close rather than an error.
    #
    # Generous on purpose: this is a stall detector, not a latency budget. It
    # should only ever fire on a connection that is genuinely doing nothing.
    timeout = 30

    # -- plumbing -----------------------------------------------------------
    def log_message(self, fmt, *args):  # noqa: N802 - stdlib signature
        # The default access log echoes the request line, which in development
        # is a route and a size - but silence is safer than filtering later.
        return

    def finish(self) -> None:
        # Release this thread's database handle BEFORE the socket teardown, and
        # in a finally: `finish` runs on error paths too, and a leaked handle
        # outlives the thread that opened it.
        try:
            _release_thread_connection()
        finally:
            super().finish()

    def _send(self, status: int, body: dict, correlation_id: str,
              extra_headers: dict | None = None) -> None:
        encoded = json.dumps(body, ensure_ascii=True, sort_keys=True).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.send_header("X-Correlation-Id", correlation_id)
        # 429 is only actionable with a Retry-After, so this is the one place a
        # response grows a header. Callers pass exactly what the standard says
        # to add, and nothing derived from the request.
        for name, value in (extra_headers or {}).items():
            self.send_header(name, str(value))
        self.end_headers()
        self.wfile.write(encoded)

    def _read_body(self) -> bytes:
        raw_length = self.headers.get("Content-Length")
        try:
            declared = int(raw_length) if raw_length is not None else 0
        except ValueError:
            raise errors.ApiError(errors.MALFORMED_JSON, "bad content-length")
        if declared > config.MAX_BODY_BYTES:
            raise errors.ApiError(errors.BODY_TOO_LARGE, "request body too large")
        raw = self.rfile.read(declared) if declared else b"{}"
        self._body_consumed = True
        return raw

    # A refusal can happen before the route reads the body: the rate limiter,
    # a closed registration, a retired route, an oversized body. Closing a
    # socket that still holds unread inbound data sends RST instead of FIN, and
    # on Windows the RST can overtake the response just written - the caller
    # then sees WinError 10053 / ConnectionAbortedError instead of the 429, 403
    # or 413 it was owed. Under keep-alive the leftovers would also be read as
    # the next request on that connection. Draining first makes the close
    # orderly.
    #
    # Two bounds keep the drain from becoming a liability of its own. A caller
    # can declare a Content-Length it never sends, so the drain waits at most a
    # second in total and gives up (closing) rather than holding the thread the
    # way an unread `_read_body` would for the full socket timeout; and it
    # reads at most 4 MB, so a refused request cannot be turned into an
    # unbounded read.
    #
    # The wait is enforced with a short socket timeout rather than `select`:
    # `rfile` is buffered, and the body of a request is usually already in that
    # buffer (read together with the request line), so a socket that looks idle
    # to `select` can still hold the whole body.
    _DRAIN_BYTES = 4 * 1024 * 1024
    _DRAIN_SECONDS = 1.0
    _DRAIN_SLICE = 0.25

    def _drain_body(self) -> None:
        """Read and discard a body the route did not consume. Best effort."""
        if getattr(self, "_body_consumed", False):
            return
        self._body_consumed = True
        raw_length = self.headers.get("Content-Length")
        try:
            declared = int(raw_length) if raw_length is not None else 0
        except ValueError:
            # An unparseable length means the framing is unknown, so there is
            # nothing safe to drain to. Close rather than guess.
            self.close_connection = True
            return
        remaining = min(max(declared, 0), self._DRAIN_BYTES)
        deadline = time.monotonic() + self._DRAIN_SECONDS
        try:
            previous = self.connection.gettimeout()
        except OSError:
            return
        try:
            while remaining > 0:
                budget = deadline - time.monotonic()
                if budget <= 0:
                    self.close_connection = True
                    return
                self.connection.settimeout(min(self._DRAIN_SLICE, budget))
                read = getattr(self.rfile, "read1", None) or self.rfile.read
                try:
                    chunk = read(min(remaining, 65536))
                except (OSError, TimeoutError):
                    self.close_connection = True
                    return
                if not chunk:
                    return
                remaining -= len(chunk)
        finally:
            try:
                self.connection.settimeout(previous)
            except OSError:
                pass

    def _json_body(self) -> dict:
        raw = self._read_body()
        try:
            decoded = json.loads(raw.decode("utf-8")) if raw.strip() else {}
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise errors.ApiError(errors.MALFORMED_JSON, "body is not valid JSON")
        if not isinstance(decoded, dict):
            raise errors.ApiError(errors.NOT_AN_OBJECT, "body must be a JSON object")
        return decoded

    def _teacher(self) -> dict:
        """The teacher this request is acting as, or a refusal."""
        return _directory().auth_teacher(self.headers.get(config.TEACHER_AUTH_HEADER))

    # -- routing ------------------------------------------------------------
    def do_GET(self) -> None:
        self._dispatch("GET")

    def do_POST(self) -> None:
        self._dispatch("POST")

    def do_PATCH(self) -> None:  # noqa: N802 - stdlib signature
        self._dispatch("PATCH")

    def do_DELETE(self) -> None:  # noqa: N802 - stdlib signature
        self._dispatch("DELETE")

    # ------------------------------------------------------- dashboard
    # ------------------------------------------------------- dashboard
        # ------------------------------------------------------------ dashboard
    #
    # Served from this origin rather than a separate dev server on purpose: a
    # second origin means CORS, means a bearer token crossing an origin, and
    # means a way to get both wrong. One origin, one bearer token in
    # `Authorization`, one thing to audit.
    #
    # The dashboard is a small static bundle with no build step and no
    # dependency, the same way the backend has none.
    _STATIC_ROOT = (Path(__file__).resolve().parent / "static" / "dashboard")
    _ASSET_TYPES = {
        ".html": "text/html; charset=utf-8",
        ".css": "text/css; charset=utf-8",
        ".js": "application/javascript; charset=utf-8",
        ".svg": "image/svg+xml",
        ".png": "image/png",
        ".ico": "image/x-icon",
    }

    def _static_file(self, relative: str) -> bytes:
        """Read a dashboard asset, or 404.

        `relative` is normalised and then checked to still be INSIDE the static
        root after normalising. The explicit resolve is the guard: a `..`
        sequence would otherwise make this a path-traversal read, and an
        application directory that ships with a keystore database somewhere is
        exactly the kind of thing that turns a 404 into a credential disclosure.

        Only the listed extensions are served, so nothing is readable as an
        asset by accident.
        """
        candidate = (self._STATIC_ROOT / relative).resolve()
        root = self._STATIC_ROOT.resolve()
        try:
            candidate.relative_to(root)
        except ValueError:
            raise errors.ApiError(errors.NOT_FOUND, "no such asset")
        if candidate.suffix.lower() not in self._ASSET_TYPES:
            raise errors.ApiError(errors.NOT_FOUND, "no such asset")
        if not candidate.is_file():
            raise errors.ApiError(errors.NOT_FOUND, "no such asset")
        try:
            return candidate.read_bytes()
        except OSError:
            raise errors.ApiError(errors.NOT_FOUND, "no such asset")

    def _send_asset(self, status: int, body: bytes,
                    content_type: str, correlation_id: str) -> None:
        """Send a raw asset. `_send` is JSON-only and would corrupt a file."""
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Correlation-Id", correlation_id)
        # The document is a login page holding a bearer token, so it gets the
        # browser's own protections. `default-src 'self'` is genuinely strict
        # here and costs nothing: the dashboard has no inline script, no inline
        # style and no on* handler, and every asset is same-origin, so nothing
        # legitimate is taken away by it. The one thing it forbids is the
        # injected <script> a successful XSS would otherwise need.
        if content_type.startswith("text/html"):
            self.send_header(
                "Content-Security-Policy",
                "default-src 'self'; base-uri 'none'; form-action 'self'; "
                "frame-ancestors 'none'; object-src 'none'")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        # HSTS is ignored over plain HTTP and honoured over HTTPS, which is
        # exactly where this deployment will be once it is behind its proxy.
        self.send_header(
            "Strict-Transport-Security", "max-age=31536000; includeSubDomains")
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _dispatch(self, method: str) -> None:
        correlation_id = np_log.new_correlation_id()
        route = self.path.split("?")[0]
        # A keep-alive connection reuses this handler for every request on it,
        # so the body state must start each request unanswered. `_read_body`
        # sets it; `_drain_body` reads it before a refusal.
        self._body_consumed = False

        # Assets are not JSON, so they leave through their own sender. Handled
        # before the JSON path for exactly that reason, and because a failure to
        # serve the dashboard must look like a dashboard problem rather than an
        # API error the browser silently ignores.
        if method == "GET" and (route == "/" or route == "/index.html"):
            try:
                relative = "index.html"
                body = self._static_file(relative)
            except errors.ApiError as exc:
                self._send(exc.http_status(),
                           records.error_envelope(exc.code, exc.detail),
                           correlation_id)
                return
            self._send_asset(200, body, "text/html; charset=utf-8",
                             correlation_id)
            return
        if method == "GET" and route.startswith("/static/"):
            relative = route[len("/static/"):]
            try:
                body = self._static_file(relative)
            except errors.ApiError as exc:
                self._send(exc.http_status(),
                           records.error_envelope(exc.code, exc.detail),
                           correlation_id)
                return
            content_type = self._ASSET_TYPES.get(
                Path(relative).suffix.lower(), "application/octet-stream")
            self._send_asset(200, body, content_type, correlation_id)
            return

        # Pin this request to the server's OWN database before doing anything
        # else, and drop any connection left over from a previous request on
        # this thread.
        #
        # `ThreadingHTTPServer` runs each request on its own thread, and the
        # connection holder is a `threading.local`, so a "cached" connection is
        # in practice never reused - it is opened, used, and leaked. Worse, the
        # old path fell through to `config.db_path()`, which reads the
        # PROCESS-GLOBAL `NP_DB_PATH` at call time. Two servers alive in one
        # process therefore both resolved whatever that global happened to say
        # when the request ran, and a server still draining a request could land
        # in the database a later test had just pointed the global at. Binding
        # the path to the server instance removes the race by construction: a
        # server can only ever open the database it was started with.
        _CONN.db_path = self._server_db_path()
        _CONN.conn = None
        _CONN.register = None
        _CONN.directory = None
        _CONN.classroom = None
        _CONN.dashboard = None
        # Rate limited BEFORE the route runs, so a refused caller never reaches
        # the PBKDF2 computation the limit exists to bound. The same reasoning
        # as the closed-registration check below: the gate costs a response, not
        # a parse.
        limiter_name = _guarded_route(method, route)
        if limiter_name is not None:
            limiters = _server_limiters(self.server)
            limiter = limiters.get(limiter_name)
            if limiter is not None:
                # The socket peer, NEVER a forwarding header. `client_address`
                # is what the kernel saw; `X-Forwarded-For` is a string the
                # caller wrote, and trusting it here would let anyone mint a
                # fresh bucket per request by varying it.
                #
                # Behind a reverse proxy every caller therefore shares the
                # proxy's address, and the limit becomes an aggregate ceiling
                # rather than a per-person one. That fails SAFE - it still bounds
                # the total - and teaching this server which proxy to believe is
                # deliberately left to a deployment that terminates TLS itself.
                decision = limiter.check(self.client_address[0])
                if not decision.allowed:
                    self._drain_body()
                    self._send(
                        429,
                        records.error_envelope(
                            errors.RATE_LIMITED,
                            "too many requests; wait for the window to reopen"),
                        correlation_id,
                        {"Retry-After": str(decision.retry_after)})
                    # The route and the code, never the address: a refusal does
                    # not need to record who it was refusing.
                    _LOG.warning("rate limited: route=%s code=%s",
                                 route, errors.RATE_LIMITED)
                    return

        try:
            status, body = self._route(method, route)
            # Not every successful route reads a body (logout, for one). What
            # it does not read stays in the socket and would be parsed as the
            # next request on a keep-alive connection.
            self._drain_body()
            self._send(status, body, correlation_id)
        except errors.ApiError as exc:
            # The detail string is written to be safe to show a caller, but it is
            # still chosen by code that knows what failed. Never leak a raw
            # exception, which can carry a path or a SQL fragment.
            #
            # A route may refuse before it reads the body (a closed
            # registration, a retired route, an oversized body), so the drain
            # runs here too: the refusal must arrive, not be replaced by a
            # reset.
            self._drain_body()
            self._send(exc.http_status(),
                       records.error_envelope(exc.code, exc.detail),
                       correlation_id)
            _LOG.warning("request refused: %s", exc.code)
        except Exception:  # pragma: no cover - defensive
            _LOG.error("unhandled error while processing a request:\n%s",
                       traceback.format_exc())
            self._drain_body()
            self._send(500, records.error_envelope("INTERNAL", "internal error"),
                       correlation_id)
        finally:
            # Close the per-request connection rather than dropping it. A
            # leaked handle keeps a file descriptor on a database the test is
            # about to delete, which is its own source of Windows flakiness.
            conn = getattr(_CONN, "conn", None)
            if conn is not None:
                try:
                    conn.close()
                except Exception:  # pragma: no cover - best effort
                    pass
            _CONN.conn = None
            _CONN.register = None
            _CONN.directory = None
            _CONN.classroom = None
            _CONN.dashboard = None

    def _server_db_path(self):
        """The database this server was started against, if it was told one.

        Read from the server instance, not from the environment. A `None` here
        means "no explicit binding", and the normal `config.db_path()` lookup
        applies - which is what a real deployment wants.
        """
        server = getattr(self, "server", None)
        explicit = getattr(server, "db_path", None)
        return Path(explicit) if explicit else None

    def _route(self, method: str, route: str) -> tuple[int, dict]:
        # Assets are not JSON, so they are dispatched before this point and
        # handled by `_dispatch`. Nothing here serves a file.
        # -- no session required ------------------------------------------
        if method == "GET" and route == "/v1/healthz":
            # Minimal by DEFAULT, and that default is the security property.
            #
            # This route is unauthenticated, so whatever it returns is public.
            # It used to return config.describe(), which carries the absolute
            # filesystem path of the database and of the question bank, plus
            # the bind host - a free map of the server's disk layout and its
            # ports for anyone who asked one GET. Behind a TLS proxy that is
            # one request away from the internet.
            #
            # NP_HEALTH_VERBOSE=1 restores the descriptive answer for an operator
            # working on the box (and for the LAN proxy's own redaction test).
            # Turning it on is a deployment decision, never a default.
            body = {"status": "ok", "variant": "phase3b-local-only"}
            if config.health_describes_itself():
                body.update(config.describe())
            return 200, body
        if method == "POST" and route == "/v1/teacher/register":
            # Closed by default; see config.teacher_registration_enabled.
            #
            # Checked BEFORE the body is read, on the same reasoning as the
            # retired route below: a closed route should cost a response, not a
            # parse. It also means the credentials in a refused registration are
            # never read at all - they cannot be logged, cannot be buffered, and
            # cannot reach the directory layer where an account would be created.
            #
            # The refusal is uniform and says nothing: not whether the address is
            # taken, not whether any teacher exists, not how many. A caller that
            # can reach a public deployment learns only that it cannot register.
            if not config.teacher_registration_enabled():
                raise errors.ApiError(
                    errors.REGISTRATION_CLOSED,
                    "teacher registration is closed on this server")
            body = self._json_body()
            return 201, {"teacher": _directory().create_teacher(
                body.get("email", ""), body.get("display_name", ""),
                body.get("password", ""), username=body.get("username"))}
        if method == "POST" and route == "/v1/teacher/login":
            body = self._json_body()
            return 200, _directory().authenticate_teacher(
                body.get("username") or body.get("email")
                or body.get("identifier") or "",
                body.get("password", ""),
                now_iso=directory_mod.now())
        if method == "POST" and route == "/v1/teacher/logout":
            _directory().revoke_session(
                self.headers.get(config.TEACHER_AUTH_HEADER))
            return 200, {"revoked": True}
        if method == "POST" and route == "/v1/teacher/password":
            # The teacher comes from the session, never from the body: a body
            # that named another teacher would be a password change on
            # somebody else's account.
            teacher = self._teacher()
            body = self._json_body()
            return 200, _directory().change_password(
                int(teacher["id"]),
                self.headers.get(config.TEACHER_AUTH_HEADER),
                body.get("current_password", ""),
                body.get("new_password", ""),
            )
        if method == "POST" and route == "/v1/enroll/link":
            body = self._json_body()
            return 200, _directory().enroll(
                class_code=body.get("class_code", ""),
                roster_ref=body.get("roster_ref", ""),
                pin=body.get("pin", ""),
                device_uid=body.get("device_uid", ""),
                app_version=body.get("app_version"),
                now_iso=directory_mod.now())
        if method == "POST" and route == "/v1/students/register":
            # Open (class-free) registration. Unauthenticated like enrollment:
            # identity is the persistent profile_id plus device binding, and
            # snake_case field names only, matching the CF primary names.
            body = self._json_body()
            return 200, _directory().open_register(
                profile_id=body.get("profile_id", ""),
                display_name=body.get("display_name", ""),
                grade=body.get("grade"),
                section=body.get("section"),
                device_uid=body.get("device_uid", ""),
                app_version=body.get("app_version"),
                now_iso=directory_mod.now())
        if method == "POST" and route == "/v1/attempts:batch":
            # RETIRED. This route accepted an official attempt attributed to a
            # `student_uid` the caller merely claimed, with no device credential
            # and no teacher authorization behind it. It is answered 410 Gone
            # rather than deleted, so an old client is told what happened
            # instead of receiving a "no such route" it cannot interpret.
            #
            # Checked BEFORE the body is read, so a retired route costs a
            # response rather than a parse.
            raise errors.ApiError(
                errors.ROUTE_RETIRED,
                "this route accepted unbound attempts and has been retired; "
                "use /v1/attempts:submit with an assessment grant")

        # Phase 3C. The queued route, which REQUIRES a live device credential.
        if method == "POST" and route == "/v1/attempts:sync":
            return self._attempts_sync()

        # Phase 1. The protected replacement for the retired batch route.
        if method == "POST" and route == "/v1/attempts:submit":
            return self._attempts_submit()

        # PIN-free Progress Check write path: credential only, no grant/window.
        if method == "POST" and route == "/v1/attempts:record":
            return self._attempts_record()

        # Phase 1. Student authorization: credential + classroom PIN -> grant.
        if method == "POST" and route == "/v1/assessments/authorize":
            return self._authorize_assessment()

        # Dashboard read routes, checked BEFORE the generic classes route so
        # `/v1/classes/1/results` is matched as its own thing rather than as an
        # unknown classes sub-route.
        if route == "/v1/dashboard/summary":
            return self._dashboard_routes(method, route.split("/"))
        if method == "GET" and route == "/v1/dashboard/results":
            # Every official attempt across every class this teacher owns, so
            # the results table can offer a class filter and show one teacher
            # one table.
            teacher = self._teacher()
            rows = _dashboard().all_results(int(teacher["id"]))
            return 200, {"results": rows, "count": len(rows)}
        if method == "GET" and route == "/v1/dashboard/students":
            # The student directory: every learner this teacher owns, with the
            # numbers a teacher monitors. Scoped by `c.teacher_id = ?` in the
            # query that reads it.
            teacher = self._teacher()
            rows = _dashboard().student_directory(int(teacher["id"]))
            return 200, {"students": rows, "count": len(rows)}
        if method == "GET" and route.startswith("/v1/dashboard/students/"):
            # One learner's performance profile. The student id is resolved
            # through the teacher's OWN classes, so another teacher's student
            # is the same NOT_FOUND a nonexistent id gets.
            teacher = self._teacher()
            parts = route.split("/")
            if len(parts) == 5 and _DIGITS.match(parts[4]):
                return 200, {"student": _dashboard().student_profile(
                    int(teacher["id"]), int(parts[4]))}
            raise errors.ApiError(errors.NOT_FOUND, "no such route")
        if route.startswith("/v1/classes") and "/results" in route:
            return self._dashboard_routes(method, route.split("/"))

        # One bundle for one class: the class, its roster, its windows and its
        # results in a single request. The dashboard would otherwise make four
        # calls and the ownership check would happen in four places instead of
        # one.
        if route.startswith("/v1/classes") and route.endswith("/detail"):
            if method != "GET":
                raise errors.ApiError(errors.NOT_FOUND, "no such route")
            parts = route.split("/")
            if len(parts) == 5 and _DIGITS.match(parts[3]):
                teacher = self._teacher()
                return 200, {"detail": _dashboard().class_detail(
                    int(teacher["id"]), int(parts[3]))}
            raise errors.ApiError(errors.NOT_FOUND, "no such class")

        if route.startswith("/v1/classes"):
            return self._classes_route(method, route)

        raise errors.ApiError(errors.NOT_FOUND, "no such route")

    # ------------------------------------------------- classroom sessions
    def _classroom_sessions_route(self, method: str,
                                  parts: list[str]) -> tuple[int, dict]:
        """`/v1/classes/{class_id}/classroom-sessions[/{id}[/rotate-pin]]`.

        Every one of these takes the teacher id from the bearer session and
        re-checks ownership inside the service layer, so naming another
        teacher's window id is as useless as naming their class id.
        """
        teacher = self._teacher()
        class_id = int(parts[3])
        windows = _classroom()

        # /v1/classes/{id}/classroom-sessions  -> 5 segments
        if len(parts) == 5:
            if method == "POST":
                body = self._json_body()
                opens_at = body.get("opens_at") or directory_mod.now()
                closes_at = body.get("closes_at") or _default_close(opens_at)
                created = windows.create(
                    int(teacher["id"]), class_id,
                    label=body.get("label", ""),
                    content_session_no=body.get("content_session_no"),
                    opens_at=opens_at, closes_at=closes_at,
                    assessment_version=config.BANK_VERSION,
                    now_iso=directory_mod.now(),
                )
                return 201, {"classroom_session": created}
            if method == "GET":
                return 200, {"classroom_sessions": windows.list_for_class(
                    int(teacher["id"]), class_id)}
            raise errors.ApiError(errors.NOT_FOUND, "no such route")

        # /v1/classes/{id}/classroom-sessions/{session_id}  -> 6 segments.
        # `parts[5]` is the window id, matching the roster routes above: parts[3]
        # is the class and parts[4] is the collection name.
        if len(parts) == 6 and _DIGITS.match(parts[5]):
            session_id = int(parts[5])
            if method == "GET":
                # Read-only status. No secret is ever returned here, so this is
                # safe for a dashboard to poll.
                windows.owned(int(teacher["id"]), class_id, session_id)
                return 200, {"classroom_session": windows.public(
                    class_id, session_id)}
            if method == "PATCH":
                body = self._json_body()
                return 200, {"classroom_session": windows.update(
                    int(teacher["id"]), class_id, session_id,
                    label=body.get("label"), status=body.get("status"))}
            if method == "DELETE":
                # Revocation expressed as a verb. Deliberately NOT a delete: the
                # window and the grants that reference it are evidence, and
                # `PATCH {"status":"revoked"}` is the same operation.
                return 200, {"classroom_session": windows.update(
                    int(teacher["id"]), class_id, session_id,
                    status=classroom_mod.REVOKED)}
            raise errors.ApiError(errors.NOT_FOUND, "no such route")

        # /v1/classes/{id}/classroom-sessions/{session_id}/rotate-pin -> 7
        if len(parts) == 7 and _DIGITS.match(parts[5]) \
                and parts[6] == "rotate-pin" and method == "POST":
            return 200, windows.rotate_pin(int(teacher["id"]), class_id,
                                           int(parts[5]))

        raise errors.ApiError(errors.NOT_FOUND, "no such route")

    # ------------------------------------------------------- authorization
    def _authorize_assessment(self) -> tuple[int, dict]:
        """Exchange a live device credential and a classroom PIN for a grant.

        The credential is read at the socket, then resolved server-side. Neither
        the student, the device, nor the class is taken from the body: the body
        supplies only which window the learner is being handed and the PIN, and
        both are checked against the class the device is actually enrolled in.

        No identity is read from the request. A client may still send its own
        handle for correlation, and it is echoed back below for exactly that,
        but what the server ACTS on is `bound`, which came from the credential.
        """
        credential = self.headers.get(config.DEVICE_AUTH_HEADER)
        if not credential:
            raise errors.ApiError(
                errors.ENROLLMENT_REQUIRED,
                "an enrolled device credential is required")
        body = self._json_body()

        windows = _classroom()
        bound = windows.bound_device(credential)
        grant = windows.authorize(
            bound=bound,
            classroom_session_id=body.get("classroom_session_id"),
            pin=body.get("pin", ""),
            assessment_version=config.BANK_VERSION,
            now_iso=directory_mod.now(),
        )
        # The pseudonym is the server's, from the credential's student. Echoing
        # it back lets a client correlate its own state with what was recorded
        # without being able to choose the value.
        _LOG.info("assessment authorized: classroom_session=%d",
                  int(grant["classroom_session_id"]))
        return 201, {"grant": grant,
                     "student_uid": bound.get("student_uid")}

    # --------------------------------------------------- protected ingestion
    def _attempts_submit(self) -> tuple[int, dict]:
        """Official ingestion requiring a credential AND a single-use grant.

        One attempt per request, not a batch: a grant authorizes exactly one
        attempt, so a ten-record batch would be a request that is nine-tenths
        guaranteed to fail. `POST /v1/attempts:sync` remains the batch route for
        a queue, and it is the only one left.

        The order of the checks below is the retry story, and it is deliberate:

            1. parse, hash                         -> what is being claimed
            2. resolve the credential               -> who is asking
            3. resolve idempotency for THIS student -> a lost-response retry is
               a duplicate, and NEVER reaches the grant
            4. validate the grant                   -> may this attempt exist
            5. verify and RESCORE the attempt       -> from the bank, never the
                                                      body
            6. store it, spending the grant         -> one transaction

        Step 2 before step 3 is not incidental. Resolving idempotency first reads
        an official record and returns its receipt time, so with no identity check
        in front of it, anyone who knew or guessed an attempt id could read that
        timestamp back - the route's own credential guard would never be reached.
        The credential is resolved first so the shortcut answers only the student
        the record belongs to.

        Step 3 before step 4 is what makes retry safe. A client that never saw a
        response resends the identical payload and gets the original receipt time
        back with its grant untouched, instead of being refused for spending it
        twice.
        """
        credential = self.headers.get(config.DEVICE_AUTH_HEADER)
        if not credential:
            raise errors.ApiError(
                errors.ENROLLMENT_REQUIRED,
                "an enrolled device credential is required")
        # No identity is read from the request. The pseudonym that gets STORED is
        # resolved below from the credential, which is the only thing here that
        # proves who is asking.
        # Read the body ONCE. `_json_body` enforces the size limit and parses;
        # calling `_read_body` first as well would consume the socket stream
        # twice and leave the parse reading nothing.
        body = self._json_body()

        grant_token = body.get("grant_token")
        entry = body.get("attempt")
        if not isinstance(grant_token, str) or not isinstance(entry, dict):
            raise errors.ApiError(errors.MISSING_FIELD,
                                  "grant_token and attempt are required")

        parsed = payload.parse_attempt(entry)
        semantic_hash = semantic.hash_payload(semantic.canonical_payload(
            session=_as_int(parsed["session"]),
            law_id=str(parsed["law_id"] or ""),
            assessment_version=config.BANK_VERSION,
            answers=_raw_answers(parsed),
            claims=parsed["claims"],
        ))

        windows = _classroom()
        # (2) Who is asking. Never from the body.
        bound = windows.bound_device(credential)
        student_id = int(bound["student_id"])

        register = _register()
        # (1) Idempotency, AFTER the caller is known. See the docstring.
        try:
            already = register.resolve_existing(parsed["attempt_id"],
                                                semantic_hash, student_id)
        except errors.ApiError:
            # A conflicting attempt id ends the whole request: somebody is trying
            # to overwrite an official record that already exists.
            raise
        if already is not None:
            return 200, {"results": [already], "received": 1, "stored": 0,
                         "duplicates": 1, "rejected": 0, "acknowledged": 1}

        # (3) May this attempt exist at all?
        grant = windows.usable_grant(
            grant_token, bound=bound, attempt_id=parsed["attempt_id"],
            now_iso=directory_mod.now())
        windows.require_scope(grant, str(parsed["law_id"] or ""),
                              _as_int(parsed["session"]))

        # A bound installation reports only its own identifiers.
        if parsed["device_uid"] and parsed["device_uid"] != bound["device_uid"]:
            raise errors.ApiError(errors.IDENTITY_MISMATCH,
                                  "the installation's device does not match"
                                  " its enrollment")

        # (4) Server-side verification. The score is recomputed from the bank
        # here; a tampered claim is a rejection, never a correction.
        #
        # A validation failure is reported PER RECORD rather than as a whole-request
        # error, which is the contract every other ingestion path in this server
        # already follows and which a client queue is written against. It costs
        # nothing here - there is one attempt and nothing else to save - and it
        # keeps one envelope shape for "this attempt was not accepted".
        #
        # The grant is NOT spent on this path, which is the whole point of
        # ordering verification before the register: a rejected attempt leaves
        # the grant untouched, so the learner can fix the problem and retry.
        try:
            verified = verify.verify_attempt(_conn(), parsed,
                                             config.BANK_VERSION)
        except errors.ApiError as exc:
            status, envelope = records.batch_envelope(
                [records.record_rejected(parsed["attempt_id"], exc.code,
                                         exc.detail)])
            _LOG.info("protected submit refused: status=%d code=%s",
                      status, exc.code)
            return status, envelope

        # (5) Store, spending the grant inside the same transaction.
        result = register.register(
            verified,
            # The server's handle for THIS student, resolved from the credential
            # above. Whatever the client called itself is not written.
            student_uid=bound.get("student_uid"),
            device_uid=parsed["device_uid"],
            app_version=parsed["app_version"],
            client_taken_at_ms=parsed["client_taken_at_ms"],
            assessment_version=config.BANK_VERSION,
            payload_hash=semantic_hash,
            claims=parsed["claims"],
            student_id=student_id,
            grant=grant,
            now_iso=directory_mod.now(),
        )
        status, envelope = records.batch_envelope([result])
        _LOG.info("protected submit: status=%d code=%s",
                  status, result.get("code", result.get("status")))
        return status, envelope

    def _attempts_record(self) -> tuple[int, dict]:
        """Record ONE official attempt with a device credential only.

        The PIN-free Progress Check write path, mirroring the Cloudflare
        `attempts:record`: no grant and no classroom window are required, but
        the credential still proves WHO is asking. The student is resolved
        server-side from the credential (open students included, via the
        extended `bound_device`), the attempt is rescored from the bank, and
        tampered claims are rejected per record in the same single-record
        batch envelope `attempts:submit` returns. Idempotency is grantless:
        ownership of a duplicate is read from the stored attempt's own
        server-resolved `student_id`.
        """
        credential = self.headers.get(config.DEVICE_AUTH_HEADER)
        if not credential:
            raise errors.ApiError(
                errors.ENROLLMENT_REQUIRED,
                "an enrolled device credential is required")
        body = self._json_body()
        entry = body.get("attempt")
        if not isinstance(entry, dict):
            raise errors.ApiError(errors.MISSING_FIELD,
                                  "attempt is required")

        parsed = payload.parse_attempt(entry)
        semantic_hash = semantic.hash_payload(semantic.canonical_payload(
            session=_as_int(parsed["session"]),
            law_id=str(parsed["law_id"] or ""),
            assessment_version=config.BANK_VERSION,
            answers=_raw_answers(parsed),
            claims=parsed["claims"],
        ))

        windows = _classroom()
        bound = windows.bound_device(credential)
        student_id = int(bound["student_id"])

        register = _register()
        already = register.resolve_existing(parsed["attempt_id"],
                                            semantic_hash, student_id,
                                            grantless=True)
        if already is not None:
            return 200, {"results": [already], "received": 1, "stored": 0,
                         "duplicates": 1, "rejected": 0, "acknowledged": 1}

        if parsed["device_uid"] and parsed["device_uid"] != bound["device_uid"]:
            raise errors.ApiError(errors.IDENTITY_MISMATCH,
                                  "the installation's device does not match"
                                  " its enrollment")

        try:
            verified = verify.verify_attempt(_conn(), parsed,
                                             config.BANK_VERSION)
        except errors.ApiError as exc:
            status, envelope = records.batch_envelope(
                [records.record_rejected(parsed["attempt_id"], exc.code,
                                         exc.detail)])
            _LOG.info("record refused: status=%d code=%s", status, exc.code)
            return status, envelope

        result = register.register(
            verified,
            student_uid=bound.get("student_uid"),
            device_uid=parsed["device_uid"],
            app_version=parsed["app_version"],
            client_taken_at_ms=parsed["client_taken_at_ms"],
            assessment_version=config.BANK_VERSION,
            payload_hash=semantic_hash,
            claims=parsed["claims"],
            student_id=student_id,
            now_iso=directory_mod.now(),
        )
        status, envelope = records.batch_envelope([result])
        _LOG.info("record: status=%d code=%s",
                  status, result.get("code", result.get("status")))
        return status, envelope

    # ---------------------------------------------------------- class routes
    def _classes_route(self, method: str, route: str) -> tuple[int, dict]:
        teacher = self._teacher()
        directory = _directory()

        if method == "POST" and route == "/v1/classes":
            body = self._json_body()
            return 201, {"class": directory.create_class(
                teacher["id"], body.get("display_name", ""))}
        if method == "GET" and route == "/v1/classes":
            return 200, {"classes": directory.list_classes(teacher["id"])}

        parts = route.split("/")
        # /v1/classes/{class_id}[/...]
        if len(parts) < 4 or not _DIGITS.match(parts[3]):
            raise errors.ApiError(errors.NOT_FOUND, "no such class")
        class_id = int(parts[3])

        if len(parts) == 4:
            # Ownership is re-checked by the directory on every one of these.
            if method == "GET":
                directory.owned_class(teacher["id"], class_id)
                return 200, {"class": directory.class_public(class_id)}
            if method == "PATCH":
                body = self._json_body()
                return 200, {"class": directory.update_class(
                    teacher["id"], class_id,
                    display_name=body.get("display_name"),
                    enrollment_status=body.get("enrollment_status"),
                    is_archived=body.get("is_archived"))}
            raise errors.ApiError(errors.NOT_FOUND, "no such route")

        if len(parts) >= 5 and parts[4] == "classroom-sessions":
            return self._classroom_sessions_route(method, parts)

        if len(parts) == 5 and parts[4] == "roster":
            if method == "GET":
                return 200, {"roster": directory.list_roster(
                    teacher["id"], class_id)}
            if method == "POST":
                body = self._json_body()
                return 201, {"roster_entry": directory.add_roster_entry(
                    teacher["id"], class_id, body.get("display_name", ""))}
            raise errors.ApiError(errors.NOT_FOUND, "no such route")

        if len(parts) == 6 and _DIGITS.match(parts[5]):
            roster_id = int(parts[5])
            if method == "PATCH":
                body = self._json_body()
                return 200, {"roster_entry": directory.rename_roster_entry(
                    teacher["id"], class_id, roster_id,
                    body.get("display_name", ""))}
            if method == "DELETE":
                directory.delete_roster_entry(teacher["id"], class_id, roster_id)
                return 200, {"deleted": True}
            raise errors.ApiError(errors.NOT_FOUND, "no such route")

        # The two teacher actions that release or refresh an enrollment.
        # Seven segments: /v1/classes/{class_id}/roster/{roster_id}/{action}.
        # The condition is `== 7`, not `== 6 and >= 7`: the second form is
        # unsatisfiable, so these two routes silently fell through to NOT_FOUND.
        # Nothing failed loudly - the service methods existed, the tests that
        # called them directly passed, and the endpoint was simply absent.
        if len(parts) == 7 and _DIGITS.match(parts[5]):
            roster_id = int(parts[5])
            action = parts[6]
            if method == "POST" and action == "release-device":
                return 200, directory.release_device(
                    teacher["id"], class_id, roster_id)
            if method == "POST" and action == "reissue-pin":
                return 201, directory.reissue_pin(
                    teacher["id"], class_id, roster_id)

        raise errors.ApiError(errors.NOT_FOUND, "no such route")

    # ------------------------------------------------------ teacher reads
    def _dashboard_routes(self, method: str,
                          parts: list[str]) -> tuple[int, dict]:
        """What the teacher dashboard reads.

        Three routes, and the scoping is the whole point of them:

            GET /v1/dashboard/summary
            GET /v1/classes/{class_id}/results
            GET /v1/classes/{class_id}/results/leaderboard

        Every one takes the teacher id from the bearer session and never from
        the request, and the read walks the ownership chain rather than trusting
        an id it was handed. Naming another teacher's class gets the same
        "no such class" a nonexistent one gets.

        These are the only reads of `official_attempts` that exist. The
        client-facing write routes never return a list, so there has always been
        exactly one way in - the credential - and this is a second, teacher-only
        door that is scoped entirely server-side.
        """
        teacher = self._teacher()
        teacher_id = int(teacher["id"])
        dash = _dashboard()

        if method != "GET":
            raise errors.ApiError(errors.NOT_FOUND, "no such route")

        # /v1/dashboard/summary. `split("/")` on a leading-slash path yields an
        # empty first element, so this is 4 segments, not 3.
        if len(parts) == 4 and parts[2] == "dashboard" and parts[3] == "summary":
            return 200, {"summary": dash.summary(teacher_id)}

        # /v1/classes/{class_id}/results[/leaderboard]
        if len(parts) >= 5 and parts[4] == "results":
            # A class id arrives as a path SEGMENT, so it is text here. `int()`
            # raises ValueError on anything else, and ValueError reaching the
            # top of `_dispatch` is a bare 500 "internal error" - a server fault
            # reported for a request the client merely shaped wrongly, and one
            # that differs visibly from the 404 every other route answers for a
            # class that does not exist. Every other route that reads an id off
            # the path (`_classes_route`, the `/detail` bundle) checks `_DIGITS`
            # first and refuses with NOT_FOUND, so this one does too: the
            # existing test suite already asserts that an unknown class and
            # someone else's class are indistinguishable, and a 500 would break
            # that symmetry from the other side.
            if not _DIGITS.match(parts[3]):
                raise errors.ApiError(errors.NOT_FOUND, "no such class")
            class_id = int(parts[3])
            if len(parts) == 5:
                rows = dash.results(teacher_id, class_id)
                return 200, {"results": rows, "count": len(rows)}
            if len(parts) == 6 and parts[5] == "leaderboard":
                rows = dash.leaderboard(teacher_id, class_id)
                return 200, {"leaderboard": rows, "count": len(rows)}

        raise errors.ApiError(errors.NOT_FOUND, "no such route")

    # ------------------------------------------------------------ attempts
    def _attempts_sync(self) -> tuple[int, dict]:
        """Phase 3C: ingest queued attempts from an ENROLLED device.

        The credential is read and the body size is checked here, at the socket,
        so the ingestor never has to think about either. Everything else -
        resolving the credential, resolving the student, per-record verification -
        belongs to `sync.py`.
        """
        credential = self.headers.get(config.DEVICE_AUTH_HEADER)
        raw = self._read_body()
        status, body = sync_mod.Ingestor(_conn(), config.BANK_VERSION).ingest(
            credential=credential, raw_body=raw)
        _LOG.info(
            "sync batch complete: status=%d acknowledged=%d rejected=%d",
            status, body["acknowledged"], body["rejected"],
        )
        return status, body


_DIGITS = re.compile(r"^\d+$")

# A classroom window that a teacher never gave a close time defaults to one
# lesson long. Not unlimited, and not "now": a window with no end is a window
# nobody has to think about revoking, and the whole reason a window exists is
# that it stops being usable.
DEFAULT_WINDOW_SECONDS = 3600


def _default_close(opens_at: str) -> str:
    from .directory import _now_plus

    return _now_plus(DEFAULT_WINDOW_SECONDS, opens_at)


def _as_int(value) -> int:
    try:
        return int(value)
    except (TypeError, ValueError):
        return -1


def _raw_answers(parsed: dict) -> list[tuple[str, int]]:
    """The submitted answers as pairs, skipping anything unusable.

    A malformed entry is left for verify_attempt to reject properly; it simply
    cannot contribute to the hash, so it cannot make a conflict look like a
    duplicate.
    """
    out: list[tuple[str, int]] = []
    for answer in parsed.get("answers") or []:
        if not isinstance(answer, dict):
            continue
        qid = answer.get("qid")
        choice = answer.get("choice")
        if isinstance(qid, str) and isinstance(choice, int) and not isinstance(
                choice, bool):
            out.append((qid.strip(), choice))
    return out


def serve(host: str | None = None, port: int | None = None) -> None:
    bind_host = host or config.HOST
    bind_port = port or config.PORT
    # Warm the connection and the schema before accepting traffic, so the first
    # request is not also the one that discovers a missing migration.
    _conn()
    httpd = ThreadingHTTPServer((bind_host, bind_port), Handler)
    _LOG.info("serving on %s:%d", bind_host, bind_port)
    print("Phase 3B local prototype listening on http://%s:%d"
          % (bind_host, bind_port))
    print("  POST /v1/teacher/register | /login | /logout")
    print("  GET/POST /v1/classes     PATCH /v1/classes/{id}")
    print("  GET/POST /v1/classes/{id}/roster")
    print("  PATCH/DELETE /v1/classes/{id}/roster/{roster_id}")
    print("  POST /v1/classes/{id}/roster/{roster_id}/release-device")
    print("  POST /v1/classes/{id}/roster/{roster_id}/reissue-pin")
    print("  POST /v1/enroll/link")
    print("  POST /v1/attempts:batch    RETIRED (410) - unbound attempts")
    print("  POST /v1/attempts:sync   (requires an enrolled device credential)")
    print("  POST /v1/attempts:submit  (device credential + assessment grant)")
    print("  POST /v1/assessments/authorize   (credential + classroom PIN -> grant)")
    print("  GET/POST /v1/classes/{id}/classroom-sessions")
    print("  GET/PATCH/DELETE /v1/classes/{id}/classroom-sessions/{sid}")
    print("  POST /v1/classes/{id}/classroom-sessions/{sid}/rotate-pin")
    print("  GET  /v1/healthz")
    print("Ctrl-C to stop.")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nshutting down")
    finally:
        httpd.server_close()
