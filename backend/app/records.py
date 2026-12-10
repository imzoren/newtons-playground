"""Response envelopes.

A batch may contain successes and failures at once, so the HTTP status cannot
describe the whole request: 200 would lie about a rejected record, and 422 would
lie about a stored one. The convention is therefore:

- 200   every attempt was stored or was a duplicate
- 207   mixed - at least one stored/duplicate AND at least one rejected
- 422   nothing was stored and at least one attempt was rejected
- 409   the whole request is refused because an attempt_id conflicts
- 400/413/401  the request could not be understood at all

Per-attempt outcomes are always in the body, so a client never has to infer
state from a status code.
"""

from __future__ import annotations

from . import errors


def record_stored(attempt_id: str, received_at: str) -> dict:
    return {
        "attempt_id": attempt_id,
        "status": errors.STORED,
        "server_received_at": received_at,
    }


def record_duplicate(attempt_id: str, received_at: str) -> dict:
    return {
        "attempt_id": attempt_id,
        "status": errors.DUPLICATE,
        "server_received_at": received_at,
    }


def record_rejected(attempt_id: str, code: str, detail: str) -> dict:
    return {
        "attempt_id": attempt_id,
        "status": errors.REJECTED,
        "code": code,
        "detail": detail,
    }


def batch_envelope(results: list[dict]) -> tuple[int, dict]:
    """Build the response body and choose the status that tells the truth."""
    stored = sum(1 for r in results if r["status"] == errors.STORED)
    duplicates = sum(1 for r in results if r["status"] == errors.DUPLICATE)
    rejected = sum(1 for r in results if r["status"] == errors.REJECTED)
    accepted = stored + duplicates

    if accepted and rejected:
        status = 207
    elif rejected:
        status = 422
    else:
        status = 200

    body = {
        "received": len(results),
        "stored": stored,
        "duplicates": duplicates,
        "rejected": rejected,
        "results": results,
        # Phase 3C. A client must never infer acknowledgement from the status
        # code: 207 is a mixed batch and 200 covers a whole-batch duplicate, so
        # neither says "these specific ids are safe to forget". This names the
        # count directly, so a queue can mark exactly those ids and nothing else.
        #
        # `duplicate` counts as acknowledged on purpose. It is the answer to the
        # client question "is my attempt in the store?", and yes it is - it has
        # been since the first submission.
        "acknowledged": accepted,
    }
    return status, body


def error_envelope(code: str, detail: str = "") -> dict:
    return {"error": {"code": code, "detail": detail or code}}
