"""The seed loader.

Derives the bank from the app's own verified `data/questions.json`. It never
writes to that file - it is read once and only read.

Two things this loader is careful about:

1. **It is not a copy of the academic content.** It stores a question's id, its
   session, its law, its position in the session, its option count and its
   correct option index. No question text, no option text, no explanation: the
   server needs none of those to verify an answer, and duplicating them would
   create a second place for the approved material to drift.

2. **It validates the bank before loading it.** A bank that does not have exactly
   ten questions in six sessions, with 5 and 8 empty, is a discrepancy to be
   reported rather than a shape to be accommodated.
"""

from __future__ import annotations

import json
from pathlib import Path

from . import config, errors, structure


class BankDiscrepancy(Exception):
    """The bank does not have the expected shape."""


def read_bank(path: Path | None = None) -> list[dict]:
    source = Path(path) if path else config.BANK_SOURCE
    if not source.exists():
        raise BankDiscrepancy("question bank not found at %s" % source)
    decoded = json.loads(source.read_text(encoding="utf-8"))
    if not isinstance(decoded, dict):
        raise BankDiscrepancy("question bank is not a JSON object")
    questions = decoded.get("questions")
    if not isinstance(questions, list):
        raise BankDiscrepancy("question bank has no questions array")
    return questions


def validate_bank(questions: list[dict]) -> dict:
    """Check the shape, and raise BankDiscrepancy if it is not what we expect."""
    seen: dict[int, list[dict]] = {}
    for question in questions:
        session = question.get("session")
        if not isinstance(session, int):
            raise BankDiscrepancy("a question has no integer session")
        seen.setdefault(session, []).append(question)

    expected_sessions = sorted(structure.assessable_sessions())
    actual_sessions = sorted(seen)
    if actual_sessions != expected_sessions:
        raise BankDiscrepancy(
            "populated sessions are %s, expected %s"
            % (actual_sessions, expected_sessions)
        )

    for session, rows in seen.items():
        want = structure.SESSION_QUESTION_COUNTS[session]
        if len(rows) != want:
            raise BankDiscrepancy(
                "session %s holds %d questions, expected %d" % (session, len(rows), want)
            )
        ids = [str(row.get("id", "")) for row in rows]
        if len(set(ids)) != len(ids):
            raise BankDiscrepancy("session %s repeats a question id" % session)

    total = sum(len(rows) for rows in seen.values())
    if total != structure.TOTAL_QUESTIONS:
        raise BankDiscrepancy(
            "the bank holds %d questions, expected %d"
            % (total, structure.TOTAL_QUESTIONS)
        )
    return {"sessions": actual_sessions, "total_questions": total}


def project(questions: list[dict]) -> list[dict]:
    """Project the verified bank into the rows the store needs.

    `q_index` is the question's position within its session, in bank order. This
    is what makes "the ten expected questions" a checkable claim rather than a
    guess: the expected set for a session is fully determined.
    """
    by_session: dict[int, list[dict]] = {}
    for question in questions:
        by_session.setdefault(int(question["session"]), []).append(question)

    rows: list[dict] = []
    for session, entries in by_session.items():
        law = structure.law_for_session(session)
        if law is None:
            continue
        for index, question in enumerate(entries):
            options = question.get("a_en") or []
            correct = int(question.get("correct", 0))
            rows.append(
                {
                    "qid": str(question["id"]),
                    "session_no": session,
                    "law_id": law,
                    "q_index": index,
                    "option_count": len(options),
                    "correct_idx": correct,
                }
            )
    return rows


def load_into(conn, version: str | None = None, path: Path | None = None) -> dict:
    """Seed the bank. Idempotent: loading twice changes nothing.

    An existing version is never overwritten - an attempt may already be scored
    against it, so a silent reload would make a past record unverifiable.
    """
    import sqlite3

    bank_version = version or config.BANK_VERSION
    questions = read_bank(path)
    summary = validate_bank(questions)
    rows = project(questions)

    existing = conn.execute(
        "SELECT 1 FROM assessment_versions WHERE version = ?", (bank_version,)
    ).fetchone()
    if existing:
        count = conn.execute(
            "SELECT COUNT(*) AS n FROM assessment_questions WHERE version = ?",
            (bank_version,),
        ).fetchone()["n"]
        return {
            "version": bank_version,
            "already_loaded": True,
            "questions": count,
            **summary,
        }

    with conn:
        conn.execute(
            "INSERT INTO assessment_versions ("
            "  version, source_file, question_count, session_count, loaded_at"
            ") VALUES (?,?,?,?,"
            "  strftime('%Y-%m-%dT%H:%M:%fZ','now'))",
            (
                bank_version,
                str(Path(path) if path else config.BANK_SOURCE),
                len(rows),
                len(summary["sessions"]),
            ),
        )
        # One row per session, so the session-to-law mapping is a checked fact
        # and not an inference from ten separate question rows.
        sessions = {}
        for row in rows:
            key = (bank_version, row["session_no"])
            entry = sessions.setdefault(
                key, {"law_id": row["law_id"], "count": 0})
            entry["count"] += 1
        conn.executemany(
            "INSERT INTO assessment_sessions ("
            "  version, session_no, law_id, question_count"
            ") VALUES (?,?,?,?)",
            [
                (version, session_no, value["law_id"], value["count"])
                for (version, session_no), value in sorted(sessions.items())
            ],
        )
        conn.executemany(
            "INSERT INTO assessment_questions ("
            "  version, qid, session_no, law_id, q_index, option_count, correct_idx"
            ") VALUES (?,?,?,?,?,?,?)",
            [
                (
                    bank_version,
                    row["qid"],
                    row["session_no"],
                    row["law_id"],
                    row["q_index"],
                    row["option_count"],
                    row["correct_idx"],
                )
                for row in rows
            ],
        )
    return {
        "version": bank_version,
        "already_loaded": False,
        "questions": len(rows),
        **summary,
    }
