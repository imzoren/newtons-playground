"""Independent server-side verification of an official attempt.

This is the point of Phase 3A: the client's score is never accepted, only
re-derived. The bank is the sole authority for what the right answer was, and the
client's own figures are compared against the recomputed ones purely so that a
disagreement can be caught.

Excepting the selection of the right option, every check here is one the client
could have passed honestly. That is the design: it removes the *effortless* lie
(a hardcoded total) without pretending to stop a determined user who can read the
answer key out of the packaged resources. That limitation is documented, not
hidden.
"""

from __future__ import annotations

from typing import Any

from . import errors

# Keys that mark a payload as Practice Mode. Practice has no session, no law_id
# from the official set, and no place in the official store at all.
PRACTICE_KEYS = ("practice", "practice_mode", "is_practice", "kind", "mode")
PRACTICE_VALUES = ("practice", "practise")
PRACTICE_LAW_IDS = ("mixed", "practice", "any")
TRUTHY_STRINGS = ("true", "yes", "1", "on", "practice", "practise")

_SESSION_MIN = 1
_SESSION_MAX = 8

# The approved assessment length is whatever the SEEDED bank holds for that
# session. It used to be a hard-coded ten - the shape of the placeholder bank
# that shipped before the official EDUC curriculum replaced it - and that would
# have refused every official attempt, because the official Progress Checks
# hold 15 or 20 questions. The bank is the authority; the seed checks it
# against the approved per-session counts.


def _is_truthy(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, (int, float)):
        return value != 0
    if isinstance(value, str):
        return value.strip().lower() in TRUTHY_STRINGS
    return False


def reject_practice(parsed: dict) -> None:
    """Refuse anything shaped like Practice, before a score is computed."""
    for key in PRACTICE_KEYS:
        if _is_truthy(parsed.get(key)):
            raise errors.ApiError(errors.PRACTICE_PAYLOAD, f"practice marker {key}")
    law_id = str(parsed.get("law_id", "")).strip().lower()
    if law_id in PRACTICE_LAW_IDS:
        raise errors.ApiError(errors.PRACTICE_PAYLOAD, "law id is a practice pool")


def load_expected(conn, version: str, session: int) -> list[dict]:
    """The exact question set a valid attempt for this session must contain."""
    rows = conn.execute(
        "SELECT qid, session_no, q_index, option_count, correct_idx, law_id "
        "FROM assessment_questions WHERE version = ? AND session_no = ? "
        "ORDER BY q_index",
        (version, session),
    ).fetchall()
    return [dict(row) for row in rows]


def session_law_map(conn, version: str) -> dict[int, str]:
    """The authoritative session-to-law mapping, read from the bank."""
    rows = conn.execute(
        "SELECT session_no, law_id FROM assessment_sessions WHERE version = ?",
        (version,),
    ).fetchall()
    return {int(row["session_no"]): str(row["law_id"]) for row in rows}


def _verified_session(conn, version: str, parsed: dict) -> int:
    try:
        session = int(parsed.get("session"))
    except (TypeError, ValueError):
        raise errors.ApiError(errors.MISSING_FIELD, "session is missing or not a number")
    if session < _SESSION_MIN or session > _SESSION_MAX:
        raise errors.ApiError(errors.UNKNOWN_SESSION, f"session {session} out of range")
    known = session_law_map(conn, version)
    if session not in known:
        # Sessions 5 and 8 are the empty placeholders. They are not a client
        # error so much as a content gap, but the answer is the same: no
        # assessment exists to verify against.
        raise errors.ApiError(
            errors.SESSION_NOT_ASSESSABLE,
            f"session {session} has no approved questions",
        )
    return session


def _verified_law(conn, version: str, parsed: dict, session: int) -> str:
    law_id = str(parsed.get("law_id", "")).strip()
    if not law_id:
        raise errors.ApiError(errors.MISSING_FIELD, "law_id is missing")
    if law_id not in law_id_allowed(conn):
        raise errors.ApiError(errors.LAW_MISMATCH, f"unknown law {law_id!r}")
    expected = session_law_map(conn, version)[session]
    if law_id != expected:
        # A wrong law/or session pairing is rejected rather than silently
        # re-keyed, because it usually means the client sent the wrong session.
        raise errors.ApiError(
            errors.LAW_MISMATCH,
            f"law {law_id!r} does not own session {session}",
        )
    return law_id


def law_id_allowed(conn) -> tuple[str, ...]:
    rows = conn.execute("SELECT DISTINCT law_id FROM assessment_questions").fetchall()
    return tuple(sorted(str(row["law_id"]) for row in rows)) or ("first",)


def _verified_answers(parsed: dict, expected: list[dict]) -> list[dict]:
    """Check the submitted answers against the expected set, strictly."""
    raw = parsed.get("answers")
    if not isinstance(raw, list):
        raise errors.ApiError(errors.MISSING_FIELD, "answers must be a list")
    if not raw:
        raise errors.ApiError(errors.MISSING_FIELD, "answers is empty")

    seen: dict[str, int] = {}
    for entry in raw:
        if not isinstance(entry, dict):
            raise errors.ApiError(errors.MISSING_FIELD, "an answer entry is not an object")
        qid = entry.get("qid")
        if not isinstance(qid, str) or not qid.strip():
            raise errors.ApiError(errors.MISSING_FIELD, "an answer has no question id")
        qid = qid.strip()
        if qid in seen:
            raise errors.ApiError(
                errors.QUESTION_ID_DUPLICATE, f"question {qid!r} submitted twice"
            )
        seen[qid] = 1

    expected_by_qid = {row["qid"]: row for row in expected}
    unknown = sorted(set(seen) - set(expected_by_qid))
    if unknown:
        raise errors.ApiError(
            errors.QUESTION_ID_UNKNOWN,
            f"question {unknown[0]!r} is not in this session's bank",
        )
    missing = sorted(set(expected_by_qid) - set(seen))
    if missing:
        raise errors.ApiError(
            errors.QUESTION_SET_INCOMPLETE,
            f"{len(missing)} question(s) missing, first is {missing[0]!r}",
        )
    if len(seen) != len(expected):
        raise errors.ApiError(
            errors.QUESTION_ID_EXTRA, f"expected {len(expected)} questions, got {len(seen)}"
        )

    # A session with no seeded questions is not assessable. The LENGTH, though,
    # is the bank's own business: the seed checks it against the approved
    # per-session counts, and this check only refuses an empty session.
    if not expected:
        raise errors.ApiError(
            errors.SESSION_NOT_ASSESSABLE,
            "session %s holds no approved questions" % int(parsed.get("session", 0)),
        )

    resolved: list[dict] = []
    for qid in sorted(seen):
        choice = _verified_choice(raw_for(raw, qid), expected_by_qid[qid])
        row = expected_by_qid[qid]
        resolved.append(
            {
                "qid": qid,
                "q_index": int(row["q_index"]),
                "selected_idx": choice,
                "is_correct": 1 if choice == int(row["correct_idx"]) else 0,
            }
        )
    return resolved


def raw_for(raw: list, qid: str) -> dict:
    for entry in raw:
        if isinstance(entry, dict) and entry.get("qid") == qid:
            return entry
    return {}


def _verified_choice(entry: dict, expected_row: dict) -> int:
    choice = entry.get("choice")
    if isinstance(choice, bool) or not isinstance(choice, int):
        # A float, a string, null or a bool is not an option index. JSON makes
        # 1.0 a valid-looking number for a client that rounded; it is not one here.
        raise errors.ApiError(
            errors.ANSWER_VALUE_INVALID,
            f"choice for {entry.get('qid')!r} is not an integer",
        )
    option_count = int(expected_row["option_count"])
    if choice < 0 or choice >= option_count:
        raise errors.ApiError(
            errors.ANSWER_VALUE_INVALID,
            f"choice {choice} out of range for {entry.get('qid')!r}",
        )
    return choice


def compute_score(answers: list[dict]) -> dict:
    """Derive every score field from the verified answers alone."""
    total = len(answers)
    correct = sum(int(a["is_correct"]) for a in answers)
    pct = int(round((correct / total) * 100.0)) if total else 0
    return {
        "correct_count": correct,
        "total_count": total,
        "pct": pct,
        "perfect": 1 if (total > 0 and correct == total) else 0,
    }


def _check_claims(claimed: dict | None, computed: dict) -> None:
    if claimed is None:
        return
    mismatches = []
    for field, server_field in (
        ("correct", "correct_count"),
        ("total", "total_count"),
        ("pct", "pct"),
        ("perfect", "perfect"),
    ):
        if int(claimed[field]) != int(computed[server_field]):
            mismatches.append("%s %s != %s"
                              % (field, claimed[field], computed[server_field]))
    if mismatches:
        # A disagreement is a rejection, not a correction: silently trusting our
        # own recomputation would hide a client bug that ought to be visible.
        raise errors.ApiError(errors.CLAIMS_DISAGREE, "; ".join(mismatches))


def verify_attempt(conn, parsed: dict, assessment_version: str) -> dict:
    """Fully verify one parsed attempt. Raises ApiError on any problem.

    Returns the verified attempt ready to be stored, with the score computed
    here and the per-question verdicts the store must record alongside it.
    """
    reject_practice(parsed)
    session = _verified_session(conn, assessment_version, parsed)
    law_id = _verified_law(conn, assessment_version, parsed, session)
    expected = load_expected(conn, assessment_version, session)
    if not expected:
        raise errors.ApiError(
            errors.SESSION_NOT_ASSESSABLE, f"session {session} has no questions"
        )

    answers = _verified_answers(parsed, expected)
    computed = compute_score(answers)
    _check_claims(parsed.get("claims"), computed)

    return {
        "attempt_id": parsed["attempt_id"],
        "law_id": law_id,
        "session_no": session,
        "correct_count": computed["correct_count"],
        "total_count": computed["total_count"],
        "pct": computed["pct"],
        "perfect": computed["perfect"],
        "answers": answers,
    }
