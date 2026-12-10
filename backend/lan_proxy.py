"""The private-LAN TLS reverse proxy - the only listener this project opens to
the LAN.

Phase 2B.1 implements corrections C1/C2/C8 from
`audit_reports/PHASE2B_SECURITY_REVIEW.md` against plan section 4.3 of
`audit_reports/PHASE2B_PRIVATE_LAN_IMPLEMENTATION_PLAN.md`.

What this is:

  * TLS (1.2+) on an EXPLICIT bind: `NP_LAN_HOST` is required and must be a
    dotted quad, so a machine whose address changed fails loudly instead of
    quietly listening somewhere else.
  * A DENY-BY-DEFAULT `(method, path)` allowlist (C1) in front of the loopback
    backend.  `POST /v1/teacher/register` is deliberately NOT on it: the proxy
    is a LAN exposure, and open registration must not ride along with it.
    Fixtures keep registering over loopback, unchanged.
  * Strict HTTP/1.0-1.1 framing (C2): Transfer-Encoding, duplicate or
    non-decimal Content-Length, Expect, HTTP/0.9 request lines, absolute-form
    targets and header obs-folds are refused AT THE EDGE with a JSON error,
    and the upstream request is re-serialized from this process's own parse.
    Raw client bytes are never forwarded.
  * One request per client connection, then close.  One request per upstream
    socket, then close.  Every read has a timeout, so a stalled peer reclaims
    its thread - the failure mode `backend/app/server.py:179-203` documents
    for the backend is not given a second entrance here.
  * `GET /v1/healthz` answered LOCALLY with a redacted body (plan 4.3); the
    backend's descriptive healthz stays loopback-only and untouched.
  * One log line per answered request: method, query-stripped path, status,
    correlation id (from the upstream response header, C8).  Never a query
    string, never a header, never a body - which also means never the teacher
    password or an `X-Device-Credential`.

The backend is unchanged: it keeps binding 127.0.0.1:8765 in cleartext and
`np_allow_insecure_http` stays false.  There is no plaintext mode: without
`NP_TLS_CERT` and `NP_TLS_KEY` this process refuses to start (exit 2).

    NP_LAN_HOST=192.168.1.81 NP_TLS_CERT=... NP_TLS_KEY=... python -m backend.lan_proxy

Standard library only.  Nothing in here is importable into the Godot project
and nothing in here reads the database.
"""

from __future__ import annotations

import json
import os
import re
import socket
import socketserver
import ssl
import sys
import traceback
from pathlib import Path

# Kept LOCAL rather than imported from app.config so this module stays a
# standalone stdlib artifact (it must start even if the app package changes).
# `test_39_lan_proxy` pins this value to `config.MAX_BODY_BYTES`, so the two
# cannot drift apart silently.
MAX_BODY_BYTES = 256 * 1024

# Per-connection limits.  None of these are protocol-mandated; they exist so a
# hostile or broken peer cannot make the proxy allocate without bound.
REQUEST_LINE_LIMIT = 8 * 1024
HEADER_LINE_LIMIT = 8 * 1024
HEAD_BLOCK_LIMIT = 64 * 1024
MAX_HEADERS = 100
TARGET_LIMIT = 4 * 1024
UPSTREAM_BODY_LIMIT = 8 * 1024 * 1024

DEFAULT_LAN_PORT = 8765
DEFAULT_UPSTREAM_HOST = "127.0.0.1"
DEFAULT_UPSTREAM_PORT = 8765
DEFAULT_CLIENT_TIMEOUT = 30.0
DEFAULT_CONNECT_TIMEOUT = 5.0
DEFAULT_UPSTREAM_TIMEOUT = 30.0

REASONS = {
    200: "OK",
    400: "Bad Request",
    403: "Forbidden",
    413: "Payload Too Large",
    417: "Expectation Failed",
    500: "Internal Server Error",
    502: "Bad Gateway",
}

# C2 item 3, verbatim: hop-by-hop headers never relayed in either direction,
# plus everything the peer named in its own Connection header.
HOP_BY_HOP = frozenset({
    b"connection",
    b"keep-alive",
    b"te",
    b"trailer",
    b"transfer-encoding",
    b"upgrade",
})

_TOKEN_RE = re.compile(rb"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$")
_DIGITS_RE = re.compile(rb"^[0-9]+$")
_STATUS_RE = re.compile(rb"^HTTP/1\.[01] ([0-9]{3})(?: .*)?$")

# ---------------------------------------------------------------------------
# The allowlist (C1).  Deny by default: a (method, path) pair not present here
# is answered 403 at the proxy and NEVER reaches the backend.  Matching happens
# on the raw target's path component only - never percent-decoded, so
# `/v1/teacher%2Fregister` is simply "not a listed route".
# ---------------------------------------------------------------------------

_EXACT: dict[str, frozenset[str]] = {
    "GET": frozenset({
        "/",
        "/index.html",
        "/v1/dashboard/summary",
        "/v1/classes",
    }),
    "POST": frozenset({
        "/v1/teacher/login",
        "/v1/teacher/logout",
        "/v1/enroll/link",
        "/v1/attempts:sync",
        "/v1/attempts:submit",
        "/v1/assessments/authorize",
        "/v1/classes",
    }),
    "PATCH": frozenset(),
    "DELETE": frozenset(),
}

_PATTERNS: dict[str, tuple[re.Pattern, ...]] = {
    "GET": (
        # Backend re-checks traversal and extension; the single-segment shape
        # here already refuses `/static/../anything`.
        re.compile(r"^/static/[^/]+$"),
        re.compile(r"^/v1/classes/[0-9]+$"),
        re.compile(r"^/v1/classes/[0-9]+/detail$"),
        re.compile(r"^/v1/classes/[0-9]+/results$"),
        re.compile(r"^/v1/classes/[0-9]+/results/leaderboard$"),
        re.compile(r"^/v1/classes/[0-9]+/roster$"),
        re.compile(r"^/v1/classes/[0-9]+/classroom-sessions$"),
        re.compile(r"^/v1/classes/[0-9]+/classroom-sessions/[0-9]+$"),
    ),
    "POST": (
        re.compile(r"^/v1/classes/[0-9]+/roster$"),
        re.compile(r"^/v1/classes/[0-9]+/roster/[0-9]+/release-device$"),
        re.compile(r"^/v1/classes/[0-9]+/roster/[0-9]+/reissue-pin$"),
        re.compile(r"^/v1/classes/[0-9]+/classroom-sessions$"),
        re.compile(r"^/v1/classes/[0-9]+/classroom-sessions/[0-9]+/rotate-pin$"),
    ),
    "PATCH": (
        re.compile(r"^/v1/classes/[0-9]+$"),
        re.compile(r"^/v1/classes/[0-9]+/roster/[0-9]+$"),
        re.compile(r"^/v1/classes/[0-9]+/classroom-sessions/[0-9]+$"),
    ),
    "DELETE": (
        re.compile(r"^/v1/classes/[0-9]+/roster/[0-9]+$"),
        re.compile(r"^/v1/classes/[0-9]+/classroom-sessions/[0-9]+$"),
    ),
}

# Not in the table on purpose, and asserted by test_39:
#   POST /v1/teacher/register  - open registration never crosses the LAN (R1);
#   POST /v1/attempts:batch     - retired, 410 on loopback, 403 at the edge;
#   GET  /v1/healthz           - answered here (redacted), never forwarded;
#   any HEAD/OPTIONS/PUT       - no client sends them; nothing to gain.


def _allowed(method: str, route: str) -> bool:
    exact = _EXACT.get(method)
    if exact is not None and route in exact:
        return True
    for pattern in _PATTERNS.get(method, ()):
        if pattern.match(route):
            return True
    return False


# ---------------------------------------------------------------------------
# Errors and connection plumbing.
# ---------------------------------------------------------------------------

class _Refuse(Exception):
    """A refusal that must be answered with a JSON error, not swallowed."""

    def __init__(self, status: int, detail: str,
                 method: str = "-", route: str = "-") -> None:
        super().__init__(detail)
        self.status = status
        self.detail = detail
        self.method = method
        self.route = route


class _ClientClosed(Exception):
    """The peer closed (or never sent) - nothing can be answered."""


class _LineError(Exception):
    """A protocol line was malformed or over-limit; caller maps status."""


class _BufferedReader:
    """Socket reads with a buffer, because one recv may carry line + body."""

    def __init__(self, sock: socket.socket) -> None:
        self._sock = sock
        self._buf = bytearray()

    def _fill(self) -> None:
        chunk = self._sock.recv(65536)
        if not chunk:
            raise _ClientClosed()
        self._buf += chunk

    def readline(self, limit: int) -> bytes:
        """One CRLF-terminated line including the CRLF.

        LF-only line endings are a protocol error here rather than a tolerant
        read: every client this project has (browser fetch, Python urllib,
        Godot mbedTLS) speaks CRLF, and accepting bare LF reopens the request
        smuggling surface C2 exists to close.
        """
        while True:
            index = self._buf.find(b"\n")
            if index >= 0:
                if index + 1 > limit:
                    raise _LineError("line too long")
                line = bytes(self._buf[:index + 1])
                del self._buf[:index + 1]
                if not line.endswith(b"\r\n"):
                    raise _LineError("lines must end with CRLF")
                return line
            if len(self._buf) > limit:
                raise _LineError("line too long")
            self._fill()

    def readexact(self, count: int) -> bytes:
        while len(self._buf) < count:
            self._fill()
        out = bytes(self._buf[:count])
        del self._buf[:count]
        return out


def _write_json(sock: socket.socket, status: int, body: dict) -> None:
    payload = json.dumps(body, ensure_ascii=True, sort_keys=True).encode("utf-8")
    lines = [
        "HTTP/1.1 %d %s" % (status, REASONS.get(status, "Error")),
        "Content-Type: application/json",
        "Content-Length: %d" % len(payload),
        "X-Content-Type-Options: nosniff",
        "Cache-Control: no-store",
        "Connection: close",
    ]
    sock.sendall(("\r\n".join(lines) + "\r\n\r\n").encode("ascii") + payload)


def _probe(host: str, port: int, timeout: float) -> bool:
    """Is the loopback backend accepting connections?  TCP only, no data."""
    try:
        probe = socket.create_connection((host, port), timeout=timeout)
    except OSError:
        return False
    probe.close()
    return True


def _sanitise_for_log(value: str) -> str:
    """Printable ASCII only - a log line is never a place for raw bytes."""
    return "".join(ch if 32 <= ord(ch) < 127 else "?" for ch in value)


# ---------------------------------------------------------------------------
# Parsing (C2).  Every rule below answers 400/413/417 AT THIS PROCESS, before
# any upstream socket exists.
# ---------------------------------------------------------------------------

def _read_request(reader: _BufferedReader) -> tuple[str, str, bytes,
                                                    list[tuple[bytes, bytes]],
                                                    bytes, int]:
    """Read and validate one request.

    Returns (method, route, target, headers, body, content_length_or_-1).
    `route` is the query-stripped path as text; `target` stays bytes so the
    upstream serialization never round-trips through an encoding.
    """
    method = "-"
    route = "-"
    try:
        head_total = 0

        # -- request line ---------------------------------------------------
        line = reader.readline(REQUEST_LINE_LIMIT)
        head_total += len(line)
        request_line = line[:-2]
        parts = request_line.split(b" ")
        if len(parts) == 2:
            # HTTP/0.9 ("GET /\r\n"): refused explicitly (P11).  Two words are
            # also what a smuggling probe sends, so it gets a protocol answer.
            raise _LineError("HTTP/0.9 request lines are not accepted")
        if len(parts) != 3:
            raise _LineError("malformed request line")
        method_b, target, version = parts
        if not _TOKEN_RE.match(method_b):
            raise _LineError("malformed method")
        if version not in (b"HTTP/1.1", b"HTTP/1.0"):
            raise _LineError("only HTTP/1.0 and HTTP/1.1 are accepted")
        if not target or target[0:1] != b"/":
            # Absolute-form, authority-form and "*" are all refused: the proxy
            # is the origin server as far as any client is concerned (P10).
            raise _LineError("request target must be origin-form")
        if target[0:2] == b"//":
            # `//`-prefixed paths are collapsed by the backend (CPython
            # gh-87389), which is how `//v1/teacher/register` would otherwise
            # resolve to the open route.  Refused, not normalised (C1).
            raise _LineError("double-slash request targets are refused")
        if len(target) > TARGET_LIMIT:
            raise _LineError("request target too long")
        if any(byte < 0x20 or byte == 0x7F for byte in target):
            raise _LineError("control character in request target")

        method = method_b.decode("ascii")
        path_b = target.split(b"?", 1)[0]
        route = path_b.decode("latin-1")

        # -- header lines ---------------------------------------------------
        headers: list[tuple[bytes, bytes]] = []
        seen: dict[bytes, list[bytes]] = {}
        while True:
            line = reader.readline(HEADER_LINE_LIMIT)
            head_total += len(line)
            if head_total > HEAD_BLOCK_LIMIT:
                raise _LineError("header block too large")
            if line == b"\r\n":
                break
            if len(headers) >= MAX_HEADERS:
                raise _LineError("too many headers")
            if line[0] in (0x20, 0x09):
                # obs-fold: RFC 9112 deprecates it, and proxying it would be
                # handing the backend bytes it parses differently than we do.
                raise _LineError("obsolete line folding is not accepted")
            name, sep, value = line[:-2].partition(b":")
            if not sep or not _TOKEN_RE.match(name):
                raise _LineError("malformed header line")
            value = value.strip(b" \t")
            if any(byte < 0x20 and byte != 0x09 for byte in value) or 0x7F in value:
                raise _LineError("control character in header value")
            headers.append((name, value))
            seen.setdefault(name.lower(), []).append(value)

        # -- framing rules, in C2 order -------------------------------------
        if b"transfer-encoding" in seen:
            # Covers TE-present-at-all and TE+CL together (P6, P7): there is
            # exactly one legal body framing here, and it is Content-Length.
            raise _LineError("transfer-encoding is not accepted")
        raw_lengths = seen.get(b"content-length", [])
        if len(raw_lengths) > 1:
            raise _LineError("duplicate content-length")
        declared = -1
        if raw_lengths:
            if not _DIGITS_RE.match(raw_lengths[0]):
                raise _LineError("content-length must be a decimal number")
            declared = int(raw_lengths[0])
            if declared > MAX_BODY_BYTES:
                # Aligned to config.MAX_BODY_BYTES; refused before any body
                # byte is read (P13), so the oversize claim costs no memory.
                raise _Refuse(413, "request body too large", method, route)
        if b"expect" in seen:
            # No 100-continue negotiation: nothing we forward uses it, and
            # answering early is the point - the body is never awaited (P12).
            raise _Refuse(417, "expectations are not supported", method, route)

        body = reader.readexact(declared) if declared > 0 else b""
        return method, route, target, headers, body, declared
    except _LineError as exc:
        raise _Refuse(400, str(exc), method, route) from exc
    except _Refuse as exc:
        if exc.method == "-":
            exc.method = method
        if exc.route == "-":
            exc.route = route
        raise


def _serialize_upstream(method: str, target: bytes,
                        headers: list[tuple[bytes, bytes]],
                        body: bytes, declared: int,
                        hop: frozenset | set,
                        upstream_host: str, upstream_port: int) -> bytes:
    """Build the upstream request from OUR parse (C2 item 2).

    Raw client bytes are never forwarded: canonical single Content-Length,
    Host replaced with the upstream authority, Connection stripped and
    re-stated as `close`, hop-by-hop headers dropped, everything else
    preserved in the order the client sent it.
    """
    out = bytearray()
    out += method.encode("ascii") + b" " + target + b" HTTP/1.1\r\n"
    out += b"Host: " + ("%s:%d" % (upstream_host, upstream_port)).encode("ascii") + b"\r\n"
    for name, value in headers:
        lower = name.lower()
        if lower in hop or lower in (b"host", b"content-length", b"expect",
                                     b"transfer-encoding"):
            continue
        if lower.startswith(b"proxy-"):
            continue
        out += name + b": " + value + b"\r\n"
    if declared >= 0:
        out += b"Content-Length: " + str(len(body)).encode("ascii") + b"\r\n"
    out += b"Connection: close\r\n\r\n"
    out += body
    return bytes(out)


def _read_upstream_response(reader: _BufferedReader) -> tuple[bytes,
                             list[tuple[bytes, bytes]], int]:
    """One upstream response, validated before a byte is relayed.

    The backend always answers with Content-Length (server.py:224), so a
    chunked or CL-less upstream response is not "relayed best-effort" - it is
    a 502 (C2 item 7): mis-framing it to the client is how response splitting
    would get back in.
    """
    try:
        line = reader.readline(HEADER_LINE_LIMIT)
        status_line = line[:-2]
        match = _STATUS_RE.match(status_line)
        if not match:
            raise _LineError("upstream status line was not HTTP/1.x")
        if int(match.group(1)) < 200:
            raise _LineError("upstream sent an informational response")

        head_total = len(line)
        headers: list[tuple[bytes, bytes]] = []
        seen: dict[bytes, list[bytes]] = {}
        while True:
            line = reader.readline(HEADER_LINE_LIMIT)
            head_total += len(line)
            if head_total > HEAD_BLOCK_LIMIT:
                raise _LineError("upstream header block too large")
            if line == b"\r\n":
                break
            if len(headers) >= MAX_HEADERS:
                raise _LineError("too many upstream headers")
            if line[0] in (0x20, 0x09):
                raise _LineError("obsolete line folding from upstream")
            name, sep, value = line[:-2].partition(b":")
            if not sep or not _TOKEN_RE.match(name):
                raise _LineError("malformed upstream header")
            value = value.strip(b" \t")
            headers.append((name, value))
            seen.setdefault(name.lower(), []).append(value)

        if b"transfer-encoding" in seen:
            raise _LineError("upstream used transfer-encoding")
        raw_lengths = seen.get(b"content-length", [])
        if len(raw_lengths) != 1 or not _DIGITS_RE.match(raw_lengths[0]):
            raise _LineError("upstream response had no single content-length")
        declared = int(raw_lengths[0])
        if declared > UPSTREAM_BODY_LIMIT:
            raise _LineError("upstream response too large")
        return status_line, headers, declared
    except _LineError as exc:
        raise _Refuse(502, "upstream response was not a well-formed "
                           "HTTP/1.1 message") from exc


def _relay_bytes(status_line: bytes, headers: list[tuple[bytes, bytes]],
                 hop: set, body: bytes) -> bytes:
    out = bytearray()
    out += status_line + b"\r\n"
    for name, value in headers:
        lower = name.lower()
        if lower in hop or lower.startswith(b"proxy-"):
            continue
        out += name + b": " + value + b"\r\n"
    out += b"Connection: close\r\n\r\n"
    out += body
    return bytes(out)


def _connection_tokens(headers: list[tuple[bytes, bytes]]) -> set:
    tokens: set = set()
    for name, value in headers:
        if name.lower() == b"connection":
            for token in value.split(b","):
                token = token.strip().lower()
                if token:
                    tokens.add(token)
    return tokens


# ---------------------------------------------------------------------------
# The per-connection core.
# ---------------------------------------------------------------------------

class _ProxyCore:
    def __init__(self, upstream_host: str, upstream_port: int,
                 client_timeout: float, connect_timeout: float,
                 upstream_timeout: float, logger) -> None:
        self.upstream_host = upstream_host
        self.upstream_port = upstream_port
        self.client_timeout = client_timeout
        self.connect_timeout = connect_timeout
        self.upstream_timeout = upstream_timeout
        self._logger = logger

    # -- entry point --------------------------------------------------------
    def handle_connection(self, sock: socket.socket) -> None:
        method = "-"
        route = "-"
        status = 0
        corr = "-"
        reader = _BufferedReader(sock)
        try:
            sock.settimeout(self.client_timeout)
            try:
                method, route, target, headers, body, declared = \
                    _read_request(reader)
                hop = HOP_BY_HOP | _connection_tokens(headers)

                if method == "GET" and route == "/v1/healthz":
                    status = self._serve_healthz(sock)
                elif not _allowed(method, route):
                    status = _send_refusal(sock, 403, "route not allowed by proxy")
                else:
                    status, corr = self._forward(
                        sock, method, route, target, headers, body, declared,
                        hop)
            except _Refuse as exc:
                if exc.method != "-":
                    method = exc.method
                if exc.route != "-":
                    route = exc.route
                status = exc.status
                try:
                    _send_refusal(sock, exc.status, exc.detail)
                except OSError:
                    pass
            except (OSError, _ClientClosed):
                # Peer vanished or stalled mid-read: nothing was decided, and
                # there is nobody to answer.  The thread still ends here,
                # because every recv above carries the client timeout.
                status = 0
            except Exception:  # pragma: no cover - defensive
                traceback.print_exc()
                status = 500
                try:
                    _send_refusal(sock, 500, "internal error")
                except OSError:
                    pass
        finally:
            if status:
                self._log(method, route, status, corr)
            self._drain(sock)

    # -- responses ----------------------------------------------------------
    def _serve_healthz(self, sock: socket.socket) -> int:
        reachable = _probe(self.upstream_host, self.upstream_port,
                           min(self.connect_timeout, 2.0))
        body = {
            "backend": "reachable" if reachable else "unreachable",
            "status": "ok" if reachable else "degraded",
            "variant": "lan-proxy",
        }
        _write_json(sock, 200, body)
        return 200

    def _forward(self, sock: socket.socket, method: str, route: str,
                 target: bytes, headers: list[tuple[bytes, bytes]],
                 body: bytes, declared: int,
                 hop: frozenset | set) -> tuple[int, str]:
        payload = _serialize_upstream(
            method, target, headers, body, declared, hop,
            self.upstream_host, self.upstream_port)

        try:
            upstream = socket.create_connection(
                (self.upstream_host, self.upstream_port),
                timeout=self.connect_timeout)
        except OSError:
            raise _Refuse(502, "upstream unavailable", method, route)

        try:
            upstream.settimeout(self.upstream_timeout)
            reader = _BufferedReader(upstream)
            try:
                upstream.sendall(payload)
                status_line, up_headers, up_length = \
                    _read_upstream_response(reader)
                up_body = reader.readexact(up_length)
            except _Refuse:
                raise
            except (OSError, _ClientClosed) as exc:
                raise _Refuse(502, "upstream unavailable",
                              method, route) from exc
        finally:
            # One request per upstream socket, then close - a fresh backend
            # connection every time, so no backend keep-alive thread can be
            # held open by this proxy.
            upstream.close()

        code = int(_STATUS_RE.match(status_line).group(1))
        corr = "-"
        for name, value in up_headers:
            if name.lower() == b"x-correlation-id":
                corr = value.decode("ascii", "replace")[:64] or "-"
                break

        up_hop = HOP_BY_HOP | _connection_tokens(up_headers)
        # Read fully before writing: the client either gets the whole relay or
        # a connection error, never a truncated body with a success status.
        sock.sendall(_relay_bytes(status_line, up_headers, up_hop, up_body))
        return code, corr

    # -- housekeeping -------------------------------------------------------
    def _log(self, method: str, route: str, status: int, corr: str) -> None:
        line = "%s %s %d corr=%s" % (
            _sanitise_for_log(method), _sanitise_for_log(route), status,
            _sanitise_for_log(corr))
        try:
            self._logger(line)
        except Exception:  # pragma: no cover - logging must never kill a thread
            pass

    def _drain(self, sock: socket.socket) -> None:
        """Absorb any pipelined bytes before closing (C2: one request, then
        close).  Bounded and short: this exists so Windows does not reset a
        connection we just answered, not to read more traffic."""
        drained = 0
        sock.settimeout(0.25)
        while drained < 64 * 1024:
            try:
                chunk = sock.recv(65536)
            except OSError:
                return
            if not chunk:
                return
            drained += len(chunk)


def _send_refusal(sock: socket.socket, status: int, detail: str) -> int:
    _write_json(sock, status, {"detail": detail})
    return status


# ---------------------------------------------------------------------------
# Server wiring.
# ---------------------------------------------------------------------------

class _Handler(socketserver.BaseRequestHandler):
    def handle(self) -> None:
        self.server.core.handle_connection(self.request)


class LanProxyServer(socketserver.ThreadingTCPServer):
    """TLS-wrapped threading server.

    A failed TLS handshake raises ssl.SSLError (an OSError) out of
    `get_request()`, which `socketserver` swallows silently after we close the
    raw socket - an unpadded handshake attempt is routine on a LAN listener
    and is not an error worth a traceback.
    """

    allow_reuse_address = True
    daemon_threads = True

    def get_request(self):
        conn, addr = super().get_request()
        try:
            conn.settimeout(self.core.client_timeout)
            return self.ssl_context.wrap_socket(conn, server_side=True), addr
        except BaseException:
            conn.close()
            raise


def create_server(host: str, port: int, *, certfile: str, keyfile: str,
                  upstream_host: str = DEFAULT_UPSTREAM_HOST,
                  upstream_port: int = DEFAULT_UPSTREAM_PORT,
                  client_timeout: float = DEFAULT_CLIENT_TIMEOUT,
                  connect_timeout: float = DEFAULT_CONNECT_TIMEOUT,
                  upstream_timeout: float = DEFAULT_UPSTREAM_TIMEOUT,
                  logger=None) -> LanProxyServer:
    """Build a ready-to-`serve_forever` proxy (the test seam).

    TLS 1.2 floor: the certificate this project generates is self-signed
    RSA-2048, and nothing here needs to negotiate an older protocol with a
    device this project controls.
    """
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(certfile=certfile, keyfile=keyfile)

    server = LanProxyServer((host, port), _Handler)
    server.ssl_context = context
    server.core = _ProxyCore(
        upstream_host=upstream_host,
        upstream_port=upstream_port,
        client_timeout=client_timeout,
        connect_timeout=connect_timeout,
        upstream_timeout=upstream_timeout,
        logger=logger if logger is not None else _default_logger,
    )
    return server


def _default_logger(line: str) -> None:
    print(line, file=sys.stderr, flush=True)


def _env_port(name: str, default: int) -> int:
    raw = os.environ.get(name)
    if raw is None or raw == "":
        return default
    if not raw.isdigit() or not (0 < int(raw) < 65536):
        raise ValueError("%s must be a port number, got %r" % (name, raw))
    return int(raw)


def _env_timeout(name: str, default: float) -> float:
    raw = os.environ.get(name)
    if raw is None or raw == "":
        return default
    value = float(raw)  # ValueError propagates: a typo must fail loud
    if value <= 0:
        raise ValueError("%s must be positive, got %r" % (name, raw))
    return value


_OCTET = r"(?:25[0-5]|2[0-4][0-9]|1?[0-9]{1,2})"
_DOTTED_QUAD = re.compile(r"^(%s\.){3}%s$" % (_OCTET, _OCTET))


def _config_from_env():
    """Read the env contract (plan 4.3).  Missing anything required -> None,
    having something invalid -> raise; main() turns either into exit 2."""
    problems = []
    host = os.environ.get("NP_LAN_HOST", "").strip()
    if not host:
        problems.append("NP_LAN_HOST is required (no auto-detect; the bind "
                        "address must be stated)")
    elif not _DOTTED_QUAD.match(host):
        problems.append("NP_LAN_HOST must be a dotted quad, got %r" % host)
    elif host == "0.0.0.0":
        problems.append("NP_LAN_HOST=0.0.0.0 would listen on every interface; "
                        "name the private-LAN address instead")

    cert = os.environ.get("NP_TLS_CERT", "").strip()
    key = os.environ.get("NP_TLS_KEY", "").strip()
    if not cert:
        problems.append("NP_TLS_CERT is required (there is no plaintext mode)")
    elif not Path(cert).is_file():
        problems.append("NP_TLS_CERT does not exist: %s" % cert)
    if not key:
        problems.append("NP_TLS_KEY is required (there is no plaintext mode)")
    elif not Path(key).is_file():
        problems.append("NP_TLS_KEY does not exist: %s" % key)

    if problems:
        raise ValueError("; ".join(problems))

    return {
        "host": host,
        "port": _env_port("NP_LAN_PORT", DEFAULT_LAN_PORT),
        "cert": cert,
        "key": key,
        "upstream_host": os.environ.get(
            "NP_UPSTREAM_HOST", DEFAULT_UPSTREAM_HOST).strip()
            or DEFAULT_UPSTREAM_HOST,
        "upstream_port": _env_port("NP_UPSTREAM_PORT", DEFAULT_UPSTREAM_PORT),
        "client_timeout": _env_timeout(
            "NP_PROXY_CLIENT_TIMEOUT", DEFAULT_CLIENT_TIMEOUT),
        "connect_timeout": _env_timeout(
            "NP_PROXY_CONNECT_TIMEOUT", DEFAULT_CONNECT_TIMEOUT),
        "upstream_timeout": _env_timeout(
            "NP_PROXY_UPSTREAM_TIMEOUT", DEFAULT_UPSTREAM_TIMEOUT),
    }


def main() -> int:
    try:
        cfg = _config_from_env()
    except ValueError as exc:
        print("lan-proxy: %s" % exc, file=sys.stderr)
        return 2

    try:
        server = create_server(
            cfg["host"], cfg["port"],
            certfile=cfg["cert"], keyfile=cfg["key"],
            upstream_host=cfg["upstream_host"],
            upstream_port=cfg["upstream_port"],
            client_timeout=cfg["client_timeout"],
            connect_timeout=cfg["connect_timeout"],
            upstream_timeout=cfg["upstream_timeout"],
        )
    except (OSError, ssl.SSLError, ValueError) as exc:
        print("lan-proxy: cannot start: %s" % exc, file=sys.stderr)
        return 2

    print("lan-proxy: https://%s:%d -> http://%s:%d"
          % (cfg["host"], cfg["port"], cfg["upstream_host"],
             cfg["upstream_port"]),
          file=sys.stderr, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
