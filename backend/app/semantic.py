"""Semantic payload normalisation and hashing.

The hash exists so the store can answer one question with certainty: "is this the
SAME attempt being retried, or a different one wearing the same id?" Guessing
would let a conflicting request overwrite an official record, which is the
failure this whole mechanism is here to prevent.

Normalisation is deliberately strict about what counts as the same attempt:
  - the session, law and bank version,
  - the set of (question id, chosen option index) pairs,
  - the client's own score claims,
and deliberately silent about:
  - the ORDER the answers were submitted in, because that is not content,
  - `taken_at_ms`, because it is the learner's clock and is explicitly not
    authoritative - including it would manufacture a conflict out of clock drift,
  - `app_version` and `device_uid`, which are provenance metadata rather than
    anything about the run itself.

Claims are INCLUDED. If a client's own reported figures change between two
submissions of the same attempt id, that is a change worth surfacing, not one to
paper over with "duplicate".
"""

from __future__ import annotations

import hashlib
import json

from . import errors

HASH_LENGTH = 64


def canonical_payload(
    *,
    session: int,
    law_id: str,
    assessment_version: str,
    answers: list[tuple[str, int]],
    claims: dict | None,
) -> dict:
    """A JSON-encodable form whose meaning does not depend on key order."""
    return {
        "law_id": law_id,
        "session": int(session),
        "assessment_version": assessment_version,
        # Sorted by question id, so submission order cannot change the hash.
        "answers": [[qid, int(choice)] for qid, choice in sorted(answers)],
        "claims": claims,
    }


def hash_payload(payload: dict) -> str:
    """A stable hash of the canonical form.

    `sort_keys` and a tight separator make the encoding the same on every run
    and every platform, which is what makes the comparison meaningful.
    """
    encoded = json.dumps(
        payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True
    ).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def normalise_claims(
    correct: object, total: object, pct: object, perfect: object
) -> dict | None:
    """Claims as submitted, or None when the client sent none.

    A value that fails to convert to an int makes the whole claim set unusable,
    because an unparseable claim cannot be compared honestly. The caller rejects
    rather than guessing.
    """
    values = [correct, total, pct, perfect]
    if all(v is None for v in values):
        return None
    converted = []
    for value in values:
        try:
            converted.append(int(value))  # type: ignore[arg-type]
        except (TypeError, ValueError):
            raise errors.ApiError(
                errors.CLAIMS_DISAGREE, "a submitted score claim is not a number"
            )
    return {
        "correct": converted[0],
        "total": converted[1],
        "pct": converted[2],
        "perfect": converted[3],
    }
