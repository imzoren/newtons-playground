"""Request parsing: bytes in, a normalised structure out.

Everything that can be structurally wrong with a request is caught here, so the
verification module receives a predictable shape and can concentrate on academic
correctness. Validation that depends on the bank lives in verify.py, not here.
"""

from __future__ import annotations

import json
from typing import Any

from . import config, errors, semantic

_MAX_ATTEMPTS = config.MAX_BATCH
_MAX_BODY = config.MAX_BODY_BYTES


class RawRequest:
    """A parsed batch request before any academic validation."""

    def __init__(self, attempts: list) -> None:
        self.attempts = attempts


def parse_body(raw: bytes) -> RawRequest:
    if len(raw) > _MAX_BODY:
        raise errors.ApiError(errors.BODY_TOO_LARGE, "request body too large")
    try:
        decoded = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        raise errors.ApiError(errors.MALFORMED_JSON, "body is not valid JSON")
    if not isinstance(decoded, dict):
        raise errors.ApiError(errors.NOT_AN_OBJECT, "body must be a JSON object")

    attempts = decoded.get("attempts")
    if not isinstance(attempts, list):
        raise errors.ApiError(errors.MISSING_FIELD, "attempts must be a list")
    if not attempts:
        raise errors.ApiError(errors.EMPTY_BATCH, "attempts is empty")
    if len(attempts) > _MAX_ATTEMPTS:
        raise errors.ApiError(
            errors.BATCH_TOO_LARGE, "batch exceeds %d attempts" % _MAX_ATTEMPTS
        )
    return RawRequest(attempts)


def _int_or_none(value: Any) -> int | None:
    if value is None:
        return None
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def parse_attempt(entry: Any) -> dict:
    """Normalise one attempt entry from a valid JSON batch."""
    if not isinstance(entry, dict):
        raise errors.ApiError(errors.NOT_AN_OBJECT, "an attempt entry is not an object")

    attempt_id = entry.get("attempt_id")
    if not isinstance(attempt_id, str) or not attempt_id.strip():
        raise errors.ApiError(errors.INVALID_ATTEMPT_ID, "attempt_id is missing")
    attempt_id = attempt_id.strip()
    # The client generates "<uid>:s<session>:<ms>:<16 hex>", which is long but
    # bounded. Anything wildly longer is a bug or an attack, not a run.
    if len(attempt_id) > 256:
        raise errors.ApiError(errors.INVALID_ATTEMPT_ID, "attempt_id is too long")

    session = entry.get("session")
    if session is None:
        raise errors.ApiError(errors.MISSING_FIELD, "session is missing")

    answers = entry.get("answers")
    if not isinstance(answers, list):
        raise errors.ApiError(errors.MISSING_FIELD, "answers must be a list")

    claims = None
    if entry.get("claims") is not None:
        if not isinstance(entry["claims"], dict):
            raise errors.ApiError(errors.MISSING_FIELD, "claims must be an object")
        claims = semantic.normalise_claims(
            entry["claims"].get("correct"),
            entry["claims"].get("total"),
            entry["claims"].get("pct"),
            entry["claims"].get("perfect"),
        )

    return {
        "attempt_id": attempt_id,
        "session": session,
        "law_id": entry.get("law_id"),
        "app_version": entry.get("app_version"),
        "answers": answers,
        "claims": claims,
        "client_taken_at_ms": _int_or_none(entry.get("client_taken_at_ms")),
        "device_uid": entry.get("device_uid"),
        # Carried so the routes can check it. `parse_attempt` did not extract
        # this field, so every `parsed.get("student_uid")` in the codebase
        # returned "" - which made the identity check in the batch route
        # unreachable rather than merely strict. A check that cannot fire is
        # worse than no check: it reads as a guarantee in review.
        "student_uid": entry.get("student_uid"),
        # Kept only so reject_practice can see the markers; never persisted.
        "practice": entry.get("practice"),
        "practice_mode": entry.get("practice_mode"),
        "is_practice": entry.get("is_practice"),
        "kind": entry.get("kind"),
        "mode": entry.get("mode"),
    }
