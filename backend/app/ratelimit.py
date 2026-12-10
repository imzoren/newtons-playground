"""Bounded, in-memory rate limiting for the expensive unauthenticated routes.

## WHY THIS EXISTS

Three routes spend a PBKDF2-HMAC-SHA256 computation (260,000 iterations, roughly
0.2-0.4 s of CPU) on a request whose caller has proved nothing yet:

    POST /v1/teacher/login          the teacher's password hash
    POST /v1/enroll/link            the classroom PIN hash
    POST /v1/assessments/authorize  the classroom PIN hash

An unauthenticated caller can therefore buy server CPU by sending requests, and
the more expensive the request the better for them. The per-account lockouts
that already exist do not answer this: they are keyed on an account that must
first be found, so an attacker guessing addresses the server does not know cannot
trip one. A limiter keyed on the connection answers it without needing to know
who the caller claims to be.

## WHY A FIXED WINDOW, IN MEMORY, STANDARD LIBRARY

A fixed window is what the rest of this codebase already reasons in - the login
lockout, the classroom PIN block and the grant TTL are all timestamp comparisons
(`directory.py`, `classroom.py`), so this is the same idea applied one level
earlier, and it needs no dependency.

In memory because a limiter that can be made to grow is not a limiter: `max_entries`
is a hard ceiling, and reaching it makes the limiter fail CLOSED - a new caller
is refused with a Retry-After rather than being admitted, and never by quietly
turning limiting off. Expired entries are swept on a window cadence and again
whenever the table is full, so the steady-state footprint is bounded by the
number of distinct callers in one window rather than by all callers ever seen.

The cost of in-memory state is that it is per-process: a restart forgets
everything, and several worker processes would each keep their own count. That
is a deliberate trade for a single-process prototype - it errs toward admitting
a request it should have refused after a restart, never toward refusing a
legitimate one, and the per-account lockouts remain the durable backstop.

## WHAT THIS DELIBERATELY DOES NOT DO

- **It does not trust forwarding headers.** The key is the socket peer
  (`BaseHTTPRequestHandler.client_address`), which cannot be set by a caller. A
  client that sends `X-Forwarded-For` gets it ignored. See `server.py` for what
  that means behind a reverse proxy, and for why broad proxy trust is not
  implemented here.
- **It does not log the key.** Nothing in this module logs, and the caller logs
  a route name and a code. An address is a piece of personal data; a rate-limit
  refusal does not need to put one in a log file to be useful.
- **It is not a substitute for the lockouts.** It bounds volume; the lockouts
  bound guessing. Both stay.
"""

from __future__ import annotations

import math
import threading
import time
from typing import Callable, NamedTuple


class Decision(NamedTuple):
    """The answer for one request.

    `retry_after` is whole seconds, never below 1, so it can be written straight
    into a `Retry-After` header without a client having to handle a zero.
    """

    allowed: bool
    retry_after: int = 0


class RateLimiter:
    """A fixed-window counter, one window per key, bounded and thread-safe.

    `clock` is injectable so a test can advance time exactly instead of sleeping,
    which is what makes "the window expires" a deterministic assertion rather
    than a timing race.
    """

    def __init__(self, limit: int, window_seconds: float,
                 max_entries: int = 20000, *,
                 clock: Callable[[], float] | None = None,
                 name: str = "") -> None:
        if limit < 1:
            raise ValueError("limit must be at least 1")
        if window_seconds <= 0:
            raise ValueError("window_seconds must be positive")
        if max_entries < 1:
            raise ValueError("max_entries must be at least 1")
        self.name = name
        self.limit = int(limit)
        self.window_seconds = float(window_seconds)
        self.max_entries = int(max_entries)
        self._clock = clock or time.monotonic
        self._lock = threading.Lock()
        # key -> (window_start, count)
        self._entries: dict[str, tuple[float, int]] = {}
        self._sweep_at = 0.0

    # -- introspection, for tests and for a status page that may come later ----
    def tracked_keys(self) -> int:
        with self._lock:
            return len(self._entries)

    def reset(self) -> None:
        with self._lock:
            self._entries.clear()
            self._sweep_at = 0.0

    # -- the decision ---------------------------------------------------------
    def check(self, key: str, now: float | None = None) -> Decision:
        """Count this request against `key` and say whether it may proceed."""
        with self._lock:
            moment = self._clock() if now is None else float(now)

            if moment >= self._sweep_at:
                self._purge(moment)
                self._sweep_at = moment + self.window_seconds

            entry = self._entries.get(key)
            if entry is None:
                if len(self._entries) >= self.max_entries:
                    # Fail closed. Sweeping again first is worth the cost: a full
                    # table whose windows have all expired is not full in any
                    # sense that matters, and refusing there would be an outage
                    # we chose rather than one we were forced into.
                    self._purge(moment)
                    if len(self._entries) >= self.max_entries:
                        return Decision(False, self._ceil(self.window_seconds))
                self._entries[key] = (moment, 1)
                return Decision(True, 0)

            start, count = entry
            elapsed = moment - start
            if elapsed >= self.window_seconds:
                # A new window starts on the first request after it closes, so
                # an idle caller is never charged for the time they were away.
                self._entries[key] = (moment, 1)
                return Decision(True, 0)

            count += 1
            if count > self.limit:
                return Decision(False, self._ceil(self.window_seconds - elapsed))
            self._entries[key] = (start, count)
            return Decision(True, 0)

    # -- internals ------------------------------------------------------------
    def _purge(self, moment: float) -> None:
        window = self.window_seconds
        stale = [key for key, (start, _) in self._entries.items()
                 if moment - start >= window]
        for key in stale:
            del self._entries[key]

    @staticmethod
    def _ceil(seconds: float) -> int:
        return max(1, int(math.ceil(seconds)))


def default_limits() -> dict[str, RateLimiter]:
    """One limiter per guarded route, at the tuned defaults from `config`.

    Built once per server (see `server._server_limiters`) rather than per request:
    a limiter that reset on every request would limit nothing.
    """
    from . import config

    return {
        "login": RateLimiter(config.LOGIN_RATE_LIMIT,
                             config.RATE_LIMIT_WINDOW_SECONDS,
                             config.RATE_LIMIT_MAX_ENTRIES, name="login"),
        "register": RateLimiter(config.REGISTER_RATE_LIMIT,
                                config.RATE_LIMIT_WINDOW_SECONDS,
                                config.RATE_LIMIT_MAX_ENTRIES, name="register"),
        "enroll": RateLimiter(config.ENROLL_RATE_LIMIT,
                              config.RATE_LIMIT_WINDOW_SECONDS,
                              config.RATE_LIMIT_MAX_ENTRIES, name="enroll"),
        "authorize": RateLimiter(config.AUTHORIZE_RATE_LIMIT,
                                 config.RATE_LIMIT_WINDOW_SECONDS,
                                 config.RATE_LIMIT_MAX_ENTRIES,
                                 name="authorize"),
    }