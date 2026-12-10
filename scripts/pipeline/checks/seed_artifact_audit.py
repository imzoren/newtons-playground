#!/usr/bin/env python3
"""Audit the generated seed SQL against the approved bank, field by field.

WHAT THIS IS FOR
================

The staging database is going to be seeded from `cloudflare/seed/seed_bank.sql`.
That file is GENERATED, and a generated artefact is only as good as the
generator - so the artefact is checked against the source it claims to come
from, `data/questions.json`, rather than against itself.

The checks that matter for a classroom:

  1. ONE label. Every row in the file belongs to the same bank version, and
     no other label appears anywhere. The label is the discriminator in every
     read the server makes, so a stray label is a bank that cannot be
     selected - or two banks that can.
  2. The right CONTENT. For all 150 questions: the id, the session, the law,
     the position in the session, the number of options, THE ANSWER KEY, the
     prompt in both languages, the options in both languages, the answer label
     and the explanations. A mismatch in `correct_idx` is the one that matters
     most: the app scores locally with the same key, and if the two
     disagreed the server would refuse the attempt as a claims disagreement.
  3. The right SHAPE. The per-session counts, the session-to-law mapping, the
     version row's own counts.
  4. INSERT only, and IDEMPOTENT. No UPDATE, no DELETE, no DROP, and every
     statement guarded by `WHERE NOT EXISTS`, so running the file twice
     inserts nothing the second time and never overwrites a row.
  5. Nothing EXTRA. No question, session or row that is not in the approved
     bank, and none missing.

RUN IT
======

    python scripts/pipeline/checks/seed_artifact_audit.py
    python scripts/pipeline/checks/seed_artifact_audit.py --sql path/to/seed_bank.sql

Exit code 0 means every check passed.
"""

from __future__ import annotations

import argparse
import io
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", ".."))
DEFAULT_SQL = os.path.join(ROOT, "cloudflare", "seed", "seed_bank.sql")
QUESTIONS = os.path.join(ROOT, "data", "questions.json")

# The session-to-law mapping the server uses. Kept here as a literal so that a
# change in the JavaScript cannot silently change what this audit accepts.
SESSION_TO_LAW = {
    1: "first", 2: "first",
    3: "second", 4: "second", 5: "second",
    6: "third", 7: "third", 8: "third",
}

# The approved per-session lengths.
EXPECTED_COUNTS = {1: 20, 2: 15, 3: 20, 4: 20, 5: 15, 6: 20, 7: 20, 8: 20}


class Audit:
    def __init__(self) -> None:
        self.passed = 0
        self.failed = 0
        self.failures = []

    def check(self, name: str, ok: bool, detail: str = "") -> bool:
        if ok:
            self.passed += 1
            print("  PASS  %s" % name)
        else:
            self.failed += 1
            self.failures.append(name)
            print("  FAIL  %s%s" % (name, (": " + detail) if detail else ""))
        return ok


# --------------------------------------------------------------------- parsing

def split_values(text: str):
    """Split a SQL SELECT list into its values.

    Handles quoted literals (with the doubled-quote escape) and the
    `|| char(59) ||` form the generator uses for a semicolon inside a string.
    """
    values = []
    current = []
    index = 0
    length = len(text)
    in_string = False
    while index < length:
        char = text[index]
        if in_string:
            if char == "'":
                if index + 1 < length and text[index + 1] == "'":
                    current.append("''")
                    index += 2
                    continue
                in_string = False
                current.append(char)
            else:
                current.append(char)
            index += 1
            continue
        if char == "'":
            in_string = True
            current.append(char)
            index += 1
            continue
        if char == ",":
            values.append("".join(current).strip())
            current = []
            index += 1
            continue
        current.append(char)
        index += 1
    tail = "".join(current).strip()
    if tail != "":
        values.append(tail)
    return values


def literal_value(raw: str):
    """The Python value of one SQL expression, or a marker for a non-literal."""
    text = raw.strip()
    if text.startswith("'") and text.endswith("'"):
        body = text[1:-1]
        # The generator writes a semicolon inside a string as
        # `'part' || char(59) || 'part'`.
        parts = []
        for piece in text.split(" || char(59) || "):
            piece = piece.strip()
            if piece.startswith("'") and piece.endswith("'"):
                parts.append(piece[1:-1])
            else:
                parts.append(piece)
        body = ";".join(parts)
        return body.replace("''", "'")
    if re.fullmatch(r"-?\d+", text):
        return int(text)
    return None


STATEMENT = re.compile(
    r"^INSERT INTO (\w+) \(([^)]*)\) SELECT (.+?) WHERE NOT EXISTS",
    re.IGNORECASE | re.DOTALL)


def parse_statements(sql: str):
    """Every statement, with its table, its columns and its values."""
    rows = []
    for chunk in sql.split(";\n"):
        # The header comments ride along with the first statement, so the
        # comment lines are removed before the chunk is judged.
        lines = [line for line in chunk.split("\n")
                 if not line.strip().startswith("--")]
        text = "\n".join(lines).strip()
        if not text:
            continue
        match = STATEMENT.match(text)
        if not match:
            rows.append({"table": None, "raw": text})
            continue
        table = match.group(1)
        columns = [c.strip() for c in match.group(2).split(",")]
        values = [literal_value(v) for v in split_values(match.group(3))]
        rows.append({
            "table": table,
            "columns": columns,
            "values": values,
            "raw": text,
        })
    return rows


# ------------------------------------------------------------------- the audit

def audit(sql_path: str = DEFAULT_SQL,
          questions_path: str = QUESTIONS,
          expected_counts=None,
          session_to_law=None) -> Audit:
    """Audit a seed artefact.

    `expected_counts` and `session_to_law` default to the APPROVED shape (the
    eight sessions and their lengths). They are parameters so that the audit
    itself can be tested on a small, deliberately broken bank.
    """
    counts_expected = dict(EXPECTED_COUNTS if expected_counts is None
                           else expected_counts)
    law_map = dict(SESSION_TO_LAW if session_to_law is None else session_to_law)
    total_expected = sum(counts_expected.values())

    result = Audit()
    try:
        shown = os.path.relpath(sql_path, ROOT)
    except ValueError:
        # A different drive (a temporary directory on C:, say). The path is
        # still shown; it is just not relative to the repository.
        shown = sql_path
    print("\n[seed artefact audit] %s" % shown)

    if not os.path.exists(sql_path):
        result.check("the seed artefact exists", False, sql_path)
        return result
    result.check("the seed artefact exists", True)

    with io.open(sql_path, encoding="utf-8") as handle:
        sql = handle.read()
    with io.open(questions_path, encoding="utf-8") as handle:
        bank = json.load(handle)
    questions = bank["questions"]

    # --- 1. the label ---------------------------------------------------------
    header = re.search(r"^--\s*version\s+(\S+)\s*$", sql, re.MULTILINE)
    label = header.group(1) if header else None
    result.check("the file names its bank version", label is not None)
    if label is None:
        return result

    rows = parse_statements(sql)
    unparsed = [r["raw"][:60] for r in rows if r["table"] is None]
    result.check("every statement parses", not unparsed,
                 "unparsed: %s" % unparsed[:2])
    result.check("every statement is guarded by WHERE NOT EXISTS",
                 sql.upper().count("WHERE NOT EXISTS") == len(rows),
                 "%d guards for %d statements"
                 % (sql.upper().count("WHERE NOT EXISTS"), len(rows)))

    # The label of every row, read from the rows themselves rather than from a
    # scan of the text: a scan finds the quotes between two labels as well.
    row_labels = set()
    for row in rows:
        if row["table"] is None:
            continue
        mapped = dict(zip(row["columns"], row["values"]))
        if "version" in mapped:
            row_labels.add(mapped["version"])
    result.check("one label, and no other", row_labels == {label},
                 "labels in the rows: %s" % sorted(row_labels))

    # --- 2. INSERT only --------------------------------------------------------
    verbs = set(re.findall(r"(?m)^\s*([A-Za-z]+)\s+INTO", sql))
    result.check("every statement is an INSERT", verbs == {"INSERT"},
                 "verbs: %s" % sorted(verbs))
    destructive = re.findall(
        r"(?m)^\s*(UPDATE|DELETE|DROP|ALTER|REPLACE|TRUNCATE)\b", sql)
    result.check("no destructive statement", not destructive,
                 "found: %s" % sorted(set(destructive)))

    versions = [r for r in rows if r["table"] == "assessment_versions"]
    sessions = [r for r in rows if r["table"] == "assessment_sessions"]
    questions_rows = [r for r in rows if r["table"] == "assessment_questions"]
    result.check("one version row, %d session rows, %d question rows"
                 % (len(counts_expected), total_expected),
                 len(versions) == 1 and len(sessions) == len(counts_expected)
                 and len(questions_rows) == total_expected,
                 "%d / %d / %d" % (len(versions), len(sessions),
                                  len(questions_rows)))

    # --- 3. the version row ----------------------------------------------------
    if versions:
        columns = versions[0]["columns"]
        values = versions[0]["values"]
        row = dict(zip(columns, values))
        result.check("the version row names the file's label",
                     row.get("version") == label)
        result.check("the version row counts %d questions" % total_expected,
                     row.get("question_count") == total_expected,
                     str(row.get("question_count")))
        result.check("the version row counts %d sessions" % len(counts_expected),
                     row.get("session_count") == len(counts_expected),
                     str(row.get("session_count")))
        result.check("the version row names its source",
                     row.get("source_file") == "data/questions.json",
                     str(row.get("source_file")))

    # --- 4. the session rows ---------------------------------------------------
    counts = {}
    for question in questions:
        counts[int(question["session"])] = counts.get(
            int(question["session"]), 0) + 1
    result.check("the bank has the approved per-session counts",
                 counts == counts_expected, str(counts))

    by_session = {}
    for row in sessions:
        columns = row["columns"]
        values = row["values"]
        mapped = dict(zip(columns, values))
        by_session[int(mapped["session_no"])] = mapped

    session_ok = True
    detail = ""
    for number in sorted(counts_expected):
        mapped = by_session.get(number)
        if mapped is None:
            session_ok = False
            detail = "session %d is missing" % number
            break
        if mapped.get("version") != label:
            session_ok = False
            detail = "session %d has the label %s" % (number,
                                                      mapped.get("version"))
            break
        if mapped.get("law_id") != law_map[number]:
            session_ok = False
            detail = "session %d has the law %s, expected %s" % (
                number, mapped.get("law_id"), law_map[number])
            break
        if mapped.get("question_count") != counts_expected[number]:
            session_ok = False
            detail = "session %d counts %s, expected %d" % (
                number, mapped.get("question_count"), counts_expected[number])
            break
        if mapped.get("question_count") != counts.get(number):
            session_ok = False
            detail = "session %d counts %s, the bank holds %s" % (
                number, mapped.get("question_count"), counts.get(number))
            break
    result.check("every session row matches the bank", session_ok, detail)

    # --- 5. the question rows, field by field ----------------------------------
    seeded = {}
    duplicate = None
    for row in questions_rows:
        columns = row["columns"]
        values = row["values"]
        mapped = dict(zip(columns, values))
        qid = str(mapped.get("qid"))
        if qid in seeded:
            duplicate = qid
            break
        seeded[qid] = mapped
    result.check("no question appears twice", duplicate is None, str(duplicate))

    missing = [str(q["id"]) for q in questions if str(q["id"]) not in seeded]
    result.check("no question is missing", not missing,
                 "%d missing, e.g. %s" % (len(missing), missing[:3]))
    extra = [qid for qid in seeded if qid not in
             {str(q["id"]) for q in questions}]
    result.check("no question that is not in the bank", not extra,
                 "%d extra, e.g. %s" % (len(extra), extra[:3]))

    mismatches = []
    per_session = {}
    for question in questions:
        qid = str(question["id"])
        row = seeded.get(qid)
        if row is None:
            continue
        options = question.get("a_en") or []
        options_tl = question.get("a_tl") or []
        session = int(question["session"])
        expected = {
            "version": label,
            "session_no": session,
            "law_id": law_map[session],
            "q_index": per_session.get(session, 0),
            "option_count": len(options),
            "correct_idx": int(question["correct"]),
            "prompt_en": question.get("q_en"),
            "prompt_tl": question.get("q_tl"),
            "options_en": options,
            "options_tl": options_tl,
            "answer_label": question.get("correct_note"),
            "explanation_en": question.get("e_en"),
            "explanation_tl": question.get("e_tl"),
        }
        for column, want in expected.items():
            got = row.get(column)
            if column in ("options_en", "options_tl"):
                # The options are stored as a JSON string. The generator writes
                # them with JavaScript's `JSON.stringify`, which has no spaces
                # after the commas, so the two are compared as the STRUCTURES
                # they describe and not as the text they were printed as.
                try:
                    got = json.loads(got) if isinstance(got, str) else got
                except (TypeError, ValueError):
                    pass
            if got != want:
                mismatches.append("%s.%s: %r != %r" % (qid, column, got, want))
                break
        per_session[session] = per_session.get(session, 0) + 1
        # The answer key has to point at an option that exists.
        key = int(question["correct"])
        if not (0 <= key < len(options)):
            mismatches.append("%s: the answer key %d is outside the %d options"
                              % (qid, key, len(options)))

    result.check("every seeded question matches the bank, field by field",
                 not mismatches,
                 "%d mismatched, e.g. %s" % (len(mismatches), mismatches[:2]))

    result.check("the seeded per-session counts are the approved ones",
                 per_session == counts_expected, str(per_session))

    # --- 6. the answer key the APP uses is the answer key the SERVER uses -----
    app_keys = {str(q["id"]): int(q["correct"]) for q in questions}
    server_keys = {qid: int(row.get("correct_idx")) for qid, row in seeded.items()}
    result.check("the app's answer key is the server's answer key",
                 app_keys == server_keys,
                 "%d of %d differ"
                 % (sum(1 for k in app_keys if app_keys.get(k) != server_keys.get(k)),
                    len(app_keys)))

    return result


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sql", default=DEFAULT_SQL,
                        help="the generated seed SQL to audit")
    parser.add_argument("--questions", default=QUESTIONS,
                        help="the approved question bank to audit it against")
    args = parser.parse_args(argv)

    result = audit(args.sql, args.questions)
    print("\n  passed: %d   failed: %d" % (result.passed, result.failed))
    if result.failed:
        print("\n  the seed artefact does NOT match the approved bank:")
        for name in result.failures:
            print("    - %s" % name)
        return 1
    print("  the seed artefact matches the approved bank, field by field.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
