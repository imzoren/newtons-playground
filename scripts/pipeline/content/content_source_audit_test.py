#!/usr/bin/env python3
"""Tests for the DOCX-to-app content audit.

WHAT THESE TESTS ARE FOR
========================

The audit is the evidence behind the release checklist: it re-derives every
question, answer, explanation, lesson line, glossary record and shipped image
from the authoritative DOCX and compares it with the app. An audit that is
never tested is a comment, so this file pins both ends:

  * the parsers read every format variant the DOCX actually uses (numbered
    stems, bare stems, letter-dash keys, tab keys, pipe keys, ``Item N:`` keys,
    the source's glued-option typo, the ``LEVEL:`` headers);
  * the audit ACCEPTS the shipped data, and REJECTS the data the moment one
    stem, one option or one answer letter stops matching the source.

RUN IT
======

    python scripts/pipeline/content/content_source_audit_test.py
"""

from __future__ import annotations

import contextlib
import io
import json
import os
import re
import shutil
import sys
import tempfile
import unittest
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, HERE)

import content_source_audit as audit  # noqa: E402

DATA = os.path.join(ROOT, "data")
IMAGES = os.path.join(ROOT, "assets", "official", "source_images")
# The parity checks need the source document itself. A checkout without it
# still runs every parser test, and says so rather than passing quietly.
SOURCE = audit.find_docx()


class Notation(unittest.TestCase):
    def test_squash_folds_the_source_typography(self):
        pairs = [
            ("F_A\u2192B = \u2212F_B\u2192A", "F A->B = -F B->A"),
            ("kg\u00b7m/s\u00b2", "kg\u25cfm/s^2"),
            ("a \u221d F", "a \u221dF"),
            ("F_net = m \u00d7 a", "Fnet= m \u25cf a"),
            ("N or kg\u00b7m/s\u00b2", "N or kg\u25cfm/s^2"),
        ]
        for left, right in pairs:
            self.assertEqual(audit.squash(left), audit.squash(right),
                             f"{left!r} should fold to {right!r}")

    def test_squash_decodes_html_entities(self):
        self.assertEqual(audit.squash("the &quot;A on B&quot; test"),
                         audit.squash('the "A on B" test'))

    def test_clean_collapses_whitespace_and_smart_quotes(self):
        self.assertEqual("a 'b' c", audit.clean("  a\u00a0 \u2018b\u2019  c "))


class SplitOptions(unittest.TestCase):
    def test_splits_four_options(self):
        stem, options = audit.split_options(
            "1. What is force? A. A push B. A pull C. Both D. Neither")
        self.assertEqual("1. What is force?", stem)
        self.assertEqual(["A", "B", "C", "D"], [o[0] for o in options])
        self.assertEqual("A push", options[0][1])

    def test_repairs_the_glued_option_marker(self):
        # The source joins option C and D: "C. 8 ND. 0.5 N".
        stem, options = audit.split_options(
            "4. Two forces act. A. 8 N B. 2 N C. 8 ND. 0.5 N")
        self.assertEqual(4, len(options))
        self.assertEqual(("C", "8 N"), options[2])
        self.assertEqual(("D", "0.5 N"), options[3])

    def test_strips_a_trailing_level_header(self):
        stem, options = audit.split_options(
            "1. Q? A. one B. two C. three D. four LEVEL: AVERAGE QUESTIONS")
        self.assertEqual(4, len(options))
        self.assertEqual("four", options[3][1])


class ProgressParser(unittest.TestCase):
    def test_letter_dash_key_with_explanations(self):
        blocks = [
            "1. What is inertia?",
            "A) A force",
            "B) A tendency to resist change",
            "C) A speed",
            "D) A mass",
            "Answer Key",
            "B \u2014 Inertia is the tendency to resist change.",
            "C \u2014 The second explanation.",
        ]
        questions, key, explanations = audit.parse_progress_cell(blocks)
        self.assertEqual(1, len(questions))
        self.assertEqual(4, len(questions[0]["options"]))
        self.assertEqual("B", questions[0]["key_letter"])
        self.assertEqual({"1": "B", "2": "C"},
                         {str(k): v for k, v in key.items()})
        self.assertEqual("Inertia is the tendency to resist change.",
                         explanations[1])

    def test_tab_key_with_explanation(self):
        blocks = [
            "1. What does F stand for?",
            "A) Force",
            "B) Friction",
            "C) Speed",
            "D) Mass",
            "Answer Key",
            "1\tA\tF stands for force.",
        ]
        questions, key, explanations = audit.parse_progress_cell(blocks)
        self.assertEqual("A", questions[0]["key_letter"])
        self.assertEqual("F stands for force.", explanations[1])

    def test_tab_key_with_two_pairs(self):
        blocks = ["1. Q?", "A) a", "B) b", "C) c", "D) d",
                  "\u2705 Answer Key", "1\tB\t11\tC", "2\tC\t12\tB"]
        _questions, key, _expl = audit.parse_progress_cell(blocks)
        self.assertEqual({1: "B", 2: "C", 11: "C", 12: "B"}, key)

    def test_pipe_key_with_two_pairs(self):
        blocks = ["1. Q?", "A) a", "B) b", "C) c", "D) d", "Answer Key",
                  "1 | B | 11 | C"]
        _questions, key, _expl = audit.parse_progress_cell(blocks)
        self.assertEqual({1: "B", 11: "C"}, key)

    def test_bare_pipe_key(self):
        blocks = ["1. Q?", "A) a", "B) b", "C) c", "D) d", "Answer Key",
                  "C | 2. B | 3. C"]
        _questions, key, _expl = audit.parse_progress_cell(blocks)
        self.assertEqual({1: "C", 2: "B", 3: "C"}, key)

    def test_item_key(self):
        blocks = ["1. Q?", "A) a", "B) b", "C) c", "D) d",
                  "ANSWER KEY: EXPLANATIONS", "Item 1: D", "Item20:A"]
        _questions, key, _expl = audit.parse_progress_cell(blocks)
        self.assertEqual({1: "D", 20: "A"}, key)

    def test_bare_stems_after_score_progression(self):
        blocks = ["Intro prose.",
                  "Score Progression: Points are awarded.",
                  "Stem one?",
                  "Option A", "Option B", "Option C", "Option D",
                  "Stem two?",
                  "Option A", "Option B", "Option C", "Option D",
                  "Answer Key",
                  "C | 2. B"]
        questions, key, _expl = audit.parse_progress_cell(blocks)
        self.assertEqual(2, len(questions))
        self.assertEqual("Stem one?", questions[0]["stem"])
        self.assertEqual(("D", "Option D"), questions[0]["options"][3])
        self.assertEqual({1: "C", 2: "B"}, key)

    def test_glued_option_is_repaired_line_by_line(self):
        blocks = ["18. A block on a ramp is held by two forces.",
                  "A) 2 N", "B) 4 N", "C) 8 ND. 0.5 N",
                  "Answer Key", "1 | B"]
        questions, _key, _expl = audit.parse_progress_cell(blocks)
        self.assertEqual(4, len(questions[0]["options"]))
        self.assertEqual(("D", "0.5 N"), questions[0]["options"][3])

    def test_level_header_never_becomes_an_option(self):
        blocks = ["7. What is the net force on the book?",
                  "A) a", "B) b", "C) c",
                  "D) d LEVEL: DIFFICULT QUESTIONS", "Answer Key", "1 | D"]
        questions, _key, _expl = audit.parse_progress_cell(blocks)
        self.assertEqual(4, len(questions[0]["options"]))
        self.assertEqual("d", questions[0]["options"][3][1])


class ChallengeParser(unittest.TestCase):
    def test_question_and_key_modes(self):
        paragraphs = [
            "Level 1 - Set 1 (Easy)",
            "Q1: A crate slides at constant speed. What is its acceleration?\n"
            "A) 0 m/s2\nB) 1 m/s2\nC) 2 m/s2\nD) 3 m/s2",
            "Level 1 - Set 1 Answer Key & Solutions",
            "A) Net force is zero, so a = 0.",
        ]
        sets = audit.parse_challenge(paragraphs)
        data = sets[(1, 1)]
        self.assertEqual(1, len(data["questions"]))
        self.assertEqual("A crate slides at constant speed. What is its acceleration?",
                         data["questions"][1]["stem"])
        self.assertEqual(4, len(data["questions"][1]["options"]))
        self.assertEqual("A", data["key"][1]["letter"])
        self.assertEqual("Net force is zero, so a = 0.",
                         data["key"][1]["solution"])


@unittest.skipUnless(SOURCE, "the source DOCX is not in this checkout")
class ShippedData(unittest.TestCase):
    """The audit accepts what the app ships, and rejects a real regression."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="content_audit_")
        cls.json_path = os.path.join(cls.tmp, "audit.json")
        with contextlib.redirect_stdout(io.StringIO()):
            cls.code = audit.main(["--json", cls.json_path])
        with io.open(cls.json_path, encoding="utf-8") as handle:
            cls.rows = json.load(handle)["rows"]

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_shipped_data_passes(self):
        self.assertEqual(0, self.code)

    def test_no_item_is_mismatched(self):
        bad = [r for r in self.rows if r["status"] == "MISMATCHED"]
        self.assertEqual([], bad)

    def _items(self, category, pattern):
        return [r for r in self.rows if r["category"] == category
                and re.match(pattern, r["item"])]

    def test_every_question_and_solution_is_present(self):
        self.assertEqual(150, len(self._items("progress-check", r"^s\d+q\d+$")))
        self.assertEqual(280, len(self._items("challenge-bank", r"^c\d+s\d+q\d+$")))
        self.assertEqual(280, len(self._items("challenge-solution",
                                              r"^c\d+s\d+q\d+$")))
        for category, pattern in (("progress-check", r"^s\d+q\d+$"),
                                  ("challenge-bank", r"^c\d+s\d+q\d+$"),
                                  ("challenge-solution", r"^c\d+s\d+q\d+$")):
            for row in self._items(category, pattern):
                self.assertEqual("PRESENT AND MATCHED", row["status"],
                                 f"{row['item']}: {row['detail']}")

    def test_the_explanation_provenance_split_is_35_and_115(self):
        explanations = self._items("progress-explanation", r"^s\d+q\d+$")
        counts = Counter(r["status"] for r in explanations)
        self.assertEqual(35, counts["PRESENT AND MATCHED"])
        self.assertEqual(115, counts["APP-COMPOSED"])

    def test_the_eighteen_source_conflicts_are_reported(self):
        conflicts = [r for r in self.rows
                     if r["category"] == "challenge-conflict"]
        self.assertEqual(18, len(conflicts))
        self.assertTrue(all(r["status"] == "NEEDS EDUC APPROVAL"
                            for r in conflicts))

    def test_glossary_and_images_are_verified(self):
        counts = Counter((r["category"], r["status"]) for r in self.rows)
        definitions = [r for r in self.rows if r["category"] == "term"
                       and not r["item"].startswith("A-Z")
                       and r["item"] not in ("glossary size",
                                             "meaning variants")
                       and "vocabulary" not in r["item"]]
        self.assertEqual(113, len(definitions))
        concepts = [r for r in self.rows
                    if r["category"] == "concept-of-the-day"
                    and r["item"] != "concept count"]
        self.assertEqual(57, len(concepts))
        images = [r for r in self.rows if r["category"] == "source-image"
                  and r["item"].endswith((".jpg", ".png"))]
        # 27 worked-example / sample-problem placements plus 12 recovered
        # source lecture visuals (sessions 1, 2 and 8).
        self.assertEqual(38, len(images))
        self.assertTrue(all(r["status"] == "PRESENT AND MATCHED"
                            for r in images))

    def _copy_data(self):
        target = tempfile.mkdtemp(prefix="content_data_", dir=self.tmp)
        for name in ("questions.json", "challenge_questions.json",
                     "lessons.json", "terms.json"):
            shutil.copy2(os.path.join(DATA, name), target)
        os.makedirs(os.path.join(target, "word_of_day"))
        shutil.copy2(os.path.join(DATA, "word_of_day", "concepts.json"),
                     os.path.join(target, "word_of_day"))
        return target

    def _run(self, data_dir):
        out = os.path.join(self.tmp, "negative.json")
        with contextlib.redirect_stdout(io.StringIO()):
            code = audit.main(["--data", data_dir, "--images", IMAGES,
                               "--json", out])
        with io.open(out, encoding="utf-8") as handle:
            return code, json.load(handle)["rows"]

    def test_a_changed_stem_is_caught(self):
        data = self._copy_data()
        path = os.path.join(data, "questions.json")
        with io.open(path, encoding="utf-8") as handle:
            payload = json.load(handle)
        payload["questions"][0]["q_en"] += " (edited)"
        with io.open(path, "w", encoding="utf-8") as handle:
            handle.write(json.dumps(payload, ensure_ascii=False))
        code, rows = self._run(data)
        self.assertEqual(1, code)
        bad = [r for r in rows if r["status"] == "MISMATCHED"]
        self.assertTrue(bad)
        self.assertEqual("s1q1", bad[0]["item"])
        self.assertIn("stem", bad[0]["detail"])

    def test_a_changed_answer_letter_is_caught(self):
        data = self._copy_data()
        path = os.path.join(data, "challenge_questions.json")
        with io.open(path, encoding="utf-8") as handle:
            payload = json.load(handle)
        payload["questions"][0]["correct"] = (
            payload["questions"][0]["correct"] + 1) % 4
        with io.open(path, "w", encoding="utf-8") as handle:
            handle.write(json.dumps(payload, ensure_ascii=False))
        code, rows = self._run(data)
        self.assertEqual(1, code)
        bad = [r for r in rows if r["status"] == "MISMATCHED"]
        self.assertTrue(any("answer key" in r["detail"] for r in bad))

    def test_a_removed_option_is_caught(self):
        data = self._copy_data()
        path = os.path.join(data, "questions.json")
        with io.open(path, encoding="utf-8") as handle:
            payload = json.load(handle)
        payload["questions"][0]["a_en"] = payload["questions"][0]["a_en"][:3]
        with io.open(path, "w", encoding="utf-8") as handle:
            handle.write(json.dumps(payload, ensure_ascii=False))
        code, rows = self._run(data)
        self.assertEqual(1, code)
        bad = [r for r in rows if r["status"] == "MISMATCHED"]
        self.assertTrue(any("option" in r["detail"] for r in bad))


if __name__ == "__main__":
    unittest.main(verbosity=2)
