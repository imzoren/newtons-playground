"""The session/law structure, stated once and continuously checked.

This is a duplication of the app's `ContentDB.SESSIONS` table, and it is a
deliberate, *declared* duplication rather than an accident: the backend has no
GDScript interpreter and must not parse one at runtime. To stop the two drifting
apart, `tests/test_06_mapping.py` parses `scripts/data/content_db.gd` and fails
if this table disagrees with it. The duplication is therefore something the suite
actively polices, not something to remember.
"""

from __future__ import annotations

# Verified against scripts/data/content_db.gd, ContentDB.SESSIONS
# (scripts/data/content_db.gd:59-68).
SESSION_TO_LAW = {
    1: "first",
    2: "first",
    3: "second",
    4: "second",
    5: "second",
    6: "third",
    7: "third",
    8: "third",
}

# The APPROVED assessment bank: every one of the eight sessions, with the
# official Progress Check length per session.
#
# It used to say "sessions 5 and 8 are empty" and "ten questions each" - the
# shape of the placeholder bank that shipped before the official EDUC
# curriculum replaced it. The Cloudflare port of this module carried the same
# stale expectation, and it made the local D1 refuse to seed at all.
SESSION_QUESTION_COUNTS = {
    1: 20,
    2: 15,
    3: 20,
    4: 20,
    5: 15,
    6: 20,
    7: 20,
    8: 20,
}

TOTAL_QUESTIONS = 150


def law_for_session(session_no: int) -> str | None:
    return SESSION_TO_LAW.get(int(session_no))


def assessable_sessions() -> tuple[int, ...]:
    return tuple(s for s in sorted(SESSION_QUESTION_COUNTS) if SESSION_QUESTION_COUNTS[s] > 0)
