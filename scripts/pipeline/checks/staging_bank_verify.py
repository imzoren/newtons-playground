"""Verify the bank that is actually in the STAGING database.

The seed is generated from `data/questions.json`, so the file and the
database could both be wrong in the same way. This reads what the DEPLOYED
staging database holds - read-only, through wrangler - and compares it with
the approved source, field by field:

  - one version row, labelled v2-official-150, with the right counts;
  - eight session rows, with the right law and the right length;
  - 150 question rows, no duplicates, no extras, none missing;
  - the ANSWER KEY of every question, compared with the approved key;
  - the prompt, the options and the answer label, compared with the approved
    text, in both languages;
  - nothing from any other bank: no v1-verified rows, and every row in the
    three bank tables carries the one label.

    python scripts/pipeline/checks/staging_bank_verify.py
"""

from __future__ import annotations

import io
import json
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", ".."))
CLOUDFLARE = os.path.join(ROOT, "cloudflare")
QUESTIONS = os.path.join(ROOT, "data", "questions.json")
WRANGLER = os.path.join(CLOUDFLARE, "node_modules", "wrangler", "bin", "wrangler.js")
DATABASE = "newtons-playground-staging"
CONFIG = "wrangler.staging.toml"
LABEL = "v2-official-150"

SESSION_TO_LAW = {1: "first", 2: "first", 3: "second", 4: "second", 5: "second",
                  6: "third", 7: "third", 8: "third"}
EXPECTED_COUNTS = {1: 20, 2: 15, 3: 20, 4: 20, 5: 15, 6: 20, 7: 20, 8: 20}


class Audit:
    def __init__(self):
        self.passed = 0
        self.failed = 0
        self.failures = []

    def check(self, name, ok, detail=""):
        if ok:
            self.passed += 1
            print("  PASS  %s" % name)
        else:
            self.failed += 1
            self.failures.append(name)
            print("  FAIL  %s%s" % (name, (": " + detail) if detail else ""))
        return ok


def query(sql):
    """One read-only SELECT against the staging database."""
    proc = subprocess.run(
        [os.environ.get("NODE", "node"), WRANGLER, "d1", "execute", DATABASE,
         "--remote", "--command", sql, "--config", CONFIG],
        cwd=CLOUDFLARE, capture_output=True, text=True, encoding="utf-8",
        errors="replace")
    out = proc.stdout
    start = out.find("[")
    end = out.rfind("]")
    if start < 0 or end < 0:
        raise RuntimeError("no JSON in the wrangler output: %s" % out[-500:])
    payload = json.loads(out[start:end + 1])
    rows = []
    for batch in payload:
        rows.extend(batch.get("results", []))
    return rows


def main():
    audit = Audit()
    print("\n[staging bank verification] %s" % DATABASE)

    with io.open(QUESTIONS, encoding="utf-8") as handle:
        bank = json.load(handle)["questions"]
    approved = {str(q["id"]): q for q in bank}

    # -- the version row --------------------------------------------------
    versions = query("SELECT version, source_file, question_count, session_count "
                     "FROM assessment_versions;")
    audit.check("exactly one version row", len(versions) == 1,
                "%d rows" % len(versions))
    if versions:
        row = versions[0]
        audit.check("the version row is labelled %s" % LABEL,
                    row.get("version") == LABEL, str(row.get("version")))
        audit.check("the version row counts 150 questions",
                    int(row.get("question_count", 0)) == 150,
                    str(row.get("question_count")))
        audit.check("the version row counts 8 sessions",
                    int(row.get("session_count", 0)) == 8,
                    str(row.get("session_count")))
        audit.check("the version row names its source",
                    row.get("source_file") == "data/questions.json",
                    str(row.get("source_file")))

    # -- the session rows --------------------------------------------------
    sessions = query("SELECT version, session_no, law_id, question_count "
                     "FROM assessment_sessions ORDER BY session_no;")
    audit.check("exactly 8 session rows", len(sessions) == 8,
                "%d rows" % len(sessions))
    per_session = {}
    session_ok = True
    detail = ""
    for row in sessions:
        number = int(row.get("session_no", 0))
        per_session[number] = int(row.get("question_count", 0))
        if row.get("version") != LABEL:
            session_ok, detail = False, "session %d has the label %s" % (
                number, row.get("version"))
            break
        if row.get("law_id") != SESSION_TO_LAW.get(number):
            session_ok, detail = False, "session %d has the law %s" % (
                number, row.get("law_id"))
            break
        if per_session[number] != EXPECTED_COUNTS.get(number):
            session_ok, detail = False, "session %d counts %s" % (
                number, per_session[number])
            break
    audit.check("every session row carries the right label, law and length",
                session_ok, detail)

    # -- the question rows -------------------------------------------------
    questions = query(
        "SELECT qid, session_no, law_id, q_index, option_count, correct_idx, "
        "prompt_en, prompt_tl, options_en, options_tl, answer_label, "
        "explanation_en, explanation_tl, version FROM assessment_questions "
        "ORDER BY session_no, q_index;")
    audit.check("exactly 150 question rows", len(questions) == 150,
                "%d rows" % len(questions))

    qids = [str(r.get("qid")) for r in questions]
    audit.check("no duplicate question id", len(set(qids)) == len(qids),
                "%d duplicates" % (len(qids) - len(set(qids))))
    missing = sorted(set(approved) - set(qids))
    audit.check("no approved question is missing", not missing,
                "%d missing, e.g. %s" % (len(missing), missing[:3]))
    extra = sorted(set(qids) - set(approved))
    audit.check("no question that is not in the approved bank", not extra,
                "%d extra, e.g. %s" % (len(extra), extra[:3]))

    mismatches = []
    key_mismatches = []
    for row in questions:
        qid = str(row.get("qid"))
        source = approved.get(qid)
        if source is None:
            continue
        session = int(source["session"])
        options = source.get("a_en") or []
        expected = {
            "version": LABEL,
            "session_no": session,
            "law_id": SESSION_TO_LAW[session],
            "option_count": len(options),
            "correct_idx": int(source["correct"]),
            "prompt_en": source.get("q_en"),
            "prompt_tl": source.get("q_tl"),
            "answer_label": source.get("correct_note"),
            "explanation_en": source.get("e_en"),
            "explanation_tl": source.get("e_tl"),
        }
        for column, want in expected.items():
            got = row.get(column)
            if got != want:
                mismatches.append("%s.%s: %r != %r" % (qid, column, got, want))
                break
        if int(row.get("correct_idx", -1)) != int(source["correct"]):
            key_mismatches.append("%s: %s != %s" % (
                qid, row.get("correct_idx"), source["correct"]))
        for column, want in (("options_en", options),
                             ("options_tl", source.get("a_tl") or [])):
            got = row.get(column)
            try:
                parsed = json.loads(got) if isinstance(got, str) else got
            except (TypeError, ValueError):
                parsed = got
            if parsed != want:
                mismatches.append("%s.%s differs" % (qid, column))
                break

    audit.check("every seeded question matches the approved bank, field by field",
                not mismatches, "%d mismatched, e.g. %s"
                % (len(mismatches), mismatches[:2]))
    audit.check("the server's answer key is the approved key for all 150",
                not key_mismatches, "%d differ, e.g. %s"
                % (len(key_mismatches), key_mismatches[:3]))

    # -- the per-session counts, read back from the questions themselves ----
    actual = {}
    for row in questions:
        number = int(row.get("session_no", 0))
        actual[number] = actual.get(number, 0) + 1
    audit.check("the seeded per-session counts are 20,15,20,20,15,20,20,20",
                actual == EXPECTED_COUNTS, str(actual))
    audit.check("the version row's counts agree with the questions",
                per_session == EXPECTED_COUNTS, str(per_session))

    # -- no other bank ------------------------------------------------------
    others = query("SELECT version, COUNT(*) AS n FROM assessment_questions "
                   "GROUP BY version;")
    labels = {str(r.get("version")): int(r.get("n", 0)) for r in others}
    audit.check("the question table holds one label only", list(labels) == [LABEL],
                str(labels))
    other_sessions = query("SELECT version, COUNT(*) AS n FROM assessment_sessions "
                           "GROUP BY version;")
    audit.check("the session table holds one label only",
                [str(r.get("version")) for r in other_sessions] == [LABEL],
                str(other_sessions))
    other_versions = query("SELECT version FROM assessment_versions;")
    audit.check("the version table holds one label only",
                [str(r.get("version")) for r in other_versions] == [LABEL],
                str(other_versions))

    print("\n  passed: %d   failed: %d" % (audit.passed, audit.failed))
    if audit.failed:
        for name in audit.failures:
            print("    - %s" % name)
        return 1
    print("  the staging database holds exactly the approved bank.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
