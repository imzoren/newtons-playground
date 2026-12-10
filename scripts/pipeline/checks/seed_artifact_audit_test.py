#!/usr/bin/env python3
"""Tests for the seed artefact audit.

An audit that passes everything is worse than no audit: it is a green light
that means nothing. So the audit is tested by breaking the artefact on purpose
and checking that the audit notices.

RUN IT
======

    python scripts/pipeline/checks/seed_artifact_audit_test.py
"""

from __future__ import annotations

import io
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import seed_artifact_audit as audit  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
REAL_SQL = os.path.join(ROOT, "cloudflare", "seed", "seed_bank.sql")
REAL_QUESTIONS = os.path.join(ROOT, "data", "questions.json")


def tiny_bank():
    """A three-question, one-session bank - enough to break in interesting ways."""
    return {
        "_note": "a test bank",
        "questions": [
            {
                "id": "t1q1", "session": 1, "correct": 1,
                "q_en": "First?", "q_tl": "Una?",
                "a_en": ["wrong", "right"], "a_tl": ["mali", "tama"],
                "correct_note": "the right one",
                "e_en": "Because.", "e_tl": "Dahil.",
            },
            {
                "id": "t1q2", "session": 1, "correct": 0,
                "q_en": "Second?", "q_tl": "Pangalawa?",
                "a_en": ["right", "wrong"], "a_tl": ["tama", "mali"],
                "correct_note": "also right",
                "e_en": "Also because.", "e_tl": "Also dahil.",
            },
            {
                "id": "t1q3", "session": 1, "correct": 0,
                "q_en": "Third?", "q_tl": "Pangatlo?",
                "a_en": ["right", "wrong"], "a_tl": ["tama", "mali"],
                "correct_note": "right again",
                "e_en": "Still because.", "e_tl": "Pa rin dahil.",
            },
        ],
    }


def tiny_sql(label="v-test"):
    """The SQL the generator would write for the tiny bank, by hand."""
    rows = [
        "INSERT INTO assessment_versions (version, source_file, question_count,"
        " session_count, loaded_at) SELECT '%s', 'data/questions.json', 3, 1,"
        " strftime('%%Y-%%m-%%dT%%H:%%M:%%fZ', 'now') WHERE NOT EXISTS"
        " (SELECT 1 FROM assessment_versions WHERE version = '%s')" % (label, label),
    ]
    rows.append(
        "INSERT INTO assessment_sessions (version, session_no, law_id,"
        " question_count) SELECT '%s', 1, 'first', 3 WHERE NOT EXISTS"
        " (SELECT 1 FROM assessment_sessions WHERE version = '%s' AND"
        " session_no = 1)" % (label, label))
    questions = tiny_bank()["questions"]
    for index, question in enumerate(questions):
        rows.append(
            "INSERT INTO assessment_questions (version, qid, session_no, law_id,"
            " q_index, option_count, correct_idx, prompt_en, prompt_tl,"
            " options_en, options_tl, answer_label, explanation_en,"
            " explanation_tl) SELECT '%s', '%s', 1, 'first', %d, 2, %d, '%s',"
            " '%s', '%s', '%s', '%s', '%s', '%s' WHERE NOT EXISTS"
            " (SELECT 1 FROM assessment_questions WHERE version = '%s' AND"
            " qid = '%s')"
            % (label, question["id"], index, question["correct"],
               question["q_en"], question["q_tl"],
               json.dumps(question["a_en"], separators=(",", ":")),
               json.dumps(question["a_tl"], separators=(",", ":")),
               question["correct_note"], question["e_en"], question["e_tl"],
               label, question["id"]))
    return ("-- Newton's Playground - assessment bank seed.\n"
            "-- version    %s\n"
            "-- questions  3\n"
            "-- sessions   1 populated (1)\n"
            % label) + ";\n".join(rows) + ";\n"


class TinyAudit(unittest.TestCase):
    """The audit on a small, hand-written artefact."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="np-seed-audit-")
        self.questions_path = os.path.join(self.dir, "questions.json")
        with io.open(self.questions_path, "w", encoding="utf-8") as handle:
            json.dump(tiny_bank(), handle)

    def tearDown(self):
        for name in os.listdir(self.dir):
            os.unlink(os.path.join(self.dir, name))
        os.rmdir(self.dir)

    def write(self, text, name="seed.sql"):
        path = os.path.join(self.dir, name)
        with io.open(path, "w", encoding="utf-8") as handle:
            handle.write(text)
        return path

    def run_audit(self, sql_text):
        path = self.write(sql_text)
        return audit.audit(path, self.questions_path,
                           expected_counts={1: 3},
                           session_to_law={1: "first"})

    def test_an_intact_artefact_passes(self):
        result = self.run_audit(tiny_sql())
        self.assertEqual(0, result.failed, result.failures)
        self.assertGreater(result.passed, 10)

    def test_a_changed_answer_key_is_caught(self):
        sql = tiny_sql().replace("'t1q1', 1, 'first', 0, 2, 1,", "'t1q1', 1, 'first', 0, 2, 0,")
        result = self.run_audit(sql)
        self.assertGreater(result.failed, 0)
        self.assertIn("every seeded question matches the bank, field by field",
                      result.failures)

    def test_a_missing_question_is_caught(self):
        sql = tiny_sql()
        keep = [block for block in sql.split(";\n")
                if "'t1q3'" not in block]
        result = self.run_audit(";\n".join(keep))
        self.assertGreater(result.failed, 0)

    def test_a_second_label_is_caught(self):
        sql = tiny_sql().replace("'v-test', 'data/questions.json', 3, 1,",
                                  "'v-other', 'data/questions.json', 3, 1,")
        result = self.run_audit(sql)
        self.assertGreater(result.failed, 0)

    def test_a_destructive_statement_is_caught(self):
        sql = tiny_sql() + "DELETE FROM assessment_questions;\n"
        result = self.run_audit(sql)
        self.assertIn("no destructive statement", result.failures)

    def test_an_unguarded_statement_is_caught(self):
        sql = tiny_sql().replace(
            " WHERE NOT EXISTS (SELECT 1 FROM assessment_sessions WHERE"
            " version = 'v-test' AND session_no = 1)", "")
        result = self.run_audit(sql)
        self.assertGreater(result.failed, 0)

    def test_a_wrong_session_count_is_caught(self):
        sql = tiny_sql().replace("'first', 3 WHERE NOT EXISTS", "'first', 9 WHERE NOT EXISTS")
        result = self.run_audit(sql)
        self.assertGreater(result.failed, 0)


class RealArtefact(unittest.TestCase):
    """The audit on the artefact that is actually going to be applied."""

    def test_the_repository_artefact_matches_the_repository_bank(self):
        result = audit.audit(REAL_SQL, REAL_QUESTIONS)
        self.assertEqual(0, result.failed, result.failures)


if __name__ == "__main__":
    unittest.main(verbosity=2)
