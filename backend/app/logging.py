"""Request logging that cannot leak a credential.

The rule is enforced by construction rather than by discipline: a logger built
here only ever emits an allow-list of fields. Anything that could carry a PIN,
a token, a password or an attempt's answers simply cannot be passed to it.
"""

from __future__ import annotations

import json
import logging
import os
import secrets
import sys

# Field names that must never appear in a log line. This is a guard for a future
# edit, not a substitute for the allow-list below: with the allow-list in force,
# none of these can reach a log at all.
FORBIDDEN_SUBSTRINGS = (
    "pin",
    "password",
    "passwd",
    "secret",
    "token",
    "refresh",
    "authorization",
)

_ALLOWED_FIELDS = frozenset(
    {
        "correlation_id",
        "method",
        "route",
        "status",
        "attempt_id",
        "stored",
        "duplicated",
        "rejected",
        "elapsed_ms",
        "code",
    }
)


def new_correlation_id() -> str:
    """A short random id per request, so a failure can be traced across lines
    without any of the request's content travelling with it."""
    return secrets.token_hex(8)


def _is_allowed(key: str) -> bool:
    lowered = key.lower()
    if any(bad in lowered for bad in FORBIDDEN_SUBSTRINGS):
        return False
    return lowered in _ALLOWED_FIELDS


def build_logger(name: str) -> logging.Logger:
    logger = logging.getLogger(name)
    if logger.handlers:
        return logger
    logger.setLevel(os.environ.get("NP_LOG_LEVEL", "INFO").upper())
    handler = logging.StreamHandler(sys.stderr)
    handler.setFormatter(logging.Formatter("%(asctime)sZ %(levelname)s %(name)s %(message)s"))
    logger.addHandler(handler)
    logger.propagate = False
    return logger


class CorrelatedLogger:
    """Accepts only allow-listed fields; everything else is dropped silently
    rather than guessed at, so a caller cannot accidentally log a secret by
    passing a dictionary it did not inspect."""

    def __init__(self, logger: logging.Logger, correlation_id: str) -> None:
        self._logger = logger
        self._correlation_id = correlation_id

    def _emit(self, level: int, message: str, **fields) -> None:
        payload = {"correlation_id": self._correlation_id, "message": message}
        for key, value in fields.items():
            if _is_allowed(key):
                payload[key] = value
        try:
            rendered = json.dumps(payload, sort_keys=True, default=str)
        except (TypeError, ValueError):
            rendered = payload["message"]
        self._logger.log(level, rendered)

    def info(self, message: str, **fields) -> None:
        self._emit(logging.INFO, message, **fields)

    def warning(self, message: str, **fields) -> None:
        self._emit(logging.WARNING, message, **fields)

    def error(self, message: str, **fields) -> None:
        self._emit(logging.ERROR, message, **fields)
