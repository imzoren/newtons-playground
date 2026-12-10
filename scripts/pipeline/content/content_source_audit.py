#!/usr/bin/env python3
"""Verify the shipped curriculum data against the authoritative DOCX.

Read-only. The DOCX is the source of truth; this script re-derives every
question, answer, explanation, lesson line and glossary record from it and
compares each one with the shipped data. It never writes to `data/`.

Usage:
    python scripts/pipeline/content/content_source_audit.py
    python scripts/pipeline/content/content_source_audit.py --json audit.json
    python scripts/pipeline/content/content_source_audit.py --docx "<path>.docx"

Exit code 0 means every checked item matched. Exit code 1 prints the failing
items and is suitable for CI.

Status vocabulary used in the report (the same vocabulary as the release
checklist):
    PRESENT AND MATCHED   the app carries the source text
    APP-COMPOSED          the app carries text the source does not (labelled)
    NEEDS EDUC APPROVAL   proposed/derived content that is not official source text
    REFERENCE_IMPLEMENTED a source UI mockup implemented as a native screen
    MISMATCHED            the app text differs from the source
    MISSING               the source has the item, the app does not
"""

from __future__ import annotations

import argparse
import hashlib
import html
import io
import json
import os
import re
import sys
import zipfile
import xml.etree.ElementTree as ET

W = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
DEFAULT_DATA = os.path.join(ROOT, "data")
DEFAULT_IMAGES = os.path.join(ROOT, "assets", "official", "source_images")

# The source's own answer key and its solution disagree on these 18 items.
# They are a property of the DOCX, not an app defect: the app keeps the key
# letter and prints the solution beside it, and the ids are recorded in
# data/source_manifest.json. The audit reports them, it does not "fix" them.
KNOWN_KEY_CONFLICTS = [
    "c2s2q10", "c2s3q7", "c2s4q1", "c2s5q1", "c2s6q3", "c2s6q4",
    "c2s6q9", "c2s7q1", "c4s4q3", "c4s4q4", "c4s5q4", "c4s5q6",
    "c4s6q1", "c4s6q2", "c4s6q3", "c4s6q4", "c4s6q6", "c4s6q8",
]

# Lecture lines that deliberately differ from the DOCX. Each one is a source
# defect or a pure notation change, it is visible in the report, and none of
# them changes what the lesson teaches without a documented reason.
#
# The third field is the status. A source defect that the source itself
# resolves (a running header that contradicts the table it sits in, LaTeX
# markup that renders to the notation the app uses) is PRESENT AND MATCHED
# once the normalisation is recorded. Only a genuine judgement call - the
# duplicated subscript, where the prose contradicts the formula printed
# underneath it - goes to EDUC.
KNOWN_TEXT_DEVIATIONS = {
    6: [
        ("SESSION 6: Interaction and Opposite Forces",
         "the DOCX running label says SESSION 1 inside the Session 6 table; "
         "the table's own title, competency and lecture identify Session 6, "
         "so the app keeps the session number",
         "PRESENT AND MATCHED"),
        ("When Object A exerts a force on Object B (F_A",
         "the DOCX prints '(F a on b)' for both forces; the app renders "
         "F_A->B and F_B->A, matching the source's own formula line "
         "F A->B = -F B->A - needs EDUC confirmation",
         "NEEDS EDUC APPROVAL"),
    ],
    8: [
        ("SESSION 8: Drawing and Analyzing Force Diagrams",
         "the DOCX running label says SESSION 3 inside the Session 8 table; "
         "the table's own title, competency and lecture identify Session 8, "
         "so the app keeps the session number",
         "PRESENT AND MATCHED"),
        ("Label properly: Use clear subscript notation",
         "the DOCX uses LaTeX subscript markup ($F_{1\\text{on}2}$); the "
         "app renders F_1->2, the same notation change as the source's other "
         "maths glyphs",
         "PRESENT AND MATCHED"),
    ],
}


# --------------------------------------------------------------------- text

def clean(value: str) -> str:
    value = (value.replace("\u00a0", " ")
             .replace("\u2019", "'").replace("\u2018", "'")
             .replace("\u201c", '"').replace("\u201d", '"')
             .replace("\u2014", "-").replace("\u2013", "-")
             .replace("\u00b2", "2").replace("\u00b3", "3")
             .replace("\u00d7", "*").replace("\u25cf", "*")
             .replace("\u00b7", "*"))
    value = html.unescape(value)
    return re.sub(r"\s+", " ", value).strip()


def squash(value: str) -> str:
    """Everything that survives a typographic/notation difference."""
    return re.sub(r"[^a-z0-9]", "", clean(value).lower())


def split_options(text: str):
    """Split "stem A. one B. two C. three D. four" into (stem, [(L, text)])."""
    text = re.sub(r"\s+LEVEL:\s+[A-Z ]+\s+QUESTIONS\s*$", "", text, flags=re.I)
    # A source typo joins two options: "... C. 8 ND. 0.5 N".
    text = re.sub(r"(\d)\s*N([A-D])\.\s+", r"\1 N \2. ", text)
    text = re.sub(r"(?<=[0-9])([A-D])\.\s+", r" \1. ", text)
    parts = re.split(r"\s+([A-D])[.)]\s+", " " + text)
    if len(parts) < 9:
        return text.strip(), []
    return parts[0].strip(), [(parts[i], parts[i + 1].strip())
                              for i in range(1, 9, 2)]


# --------------------------------------------------------------------- docx

def paragraph_text(node) -> str:
    out = []
    for child in node.iter():
        tag = child.tag.split("}")[1]
        if tag == "t":
            out.append(child.text or "")
        elif tag == "br":
            out.append("\n")
        elif tag == "tab":
            out.append("\t")
    return "".join(out)


def cell_blocks(cell) -> list:
    """Paragraphs and flattened nested-table rows of one table cell, in order."""
    blocks = []
    for child in cell:
        tag = child.tag.split("}")[1]
        if tag == "p":
            blocks.append(paragraph_text(child))
        elif tag == "tbl":
            for row in child.findall(W + "tr"):
                cells = [" ".join(paragraph_text(p) for p in c.findall(W + "p"))
                         for c in row.findall(W + "tc")]
                blocks.append("\t".join(cells))
    return blocks


def read_docx(path: str):
    """Return (session_tables, body_paragraphs, media_hashes)."""
    with zipfile.ZipFile(path) as archive:
        root = ET.fromstring(archive.read("word/document.xml"))
        media = {}
        for name in archive.namelist():
            if name.startswith("word/media/"):
                media[os.path.basename(name)] = hashlib.sha256(
                    archive.read(name)).hexdigest()

    body = root.find(W + "body")
    tables = []
    for table in body.findall(W + "tbl"):
        rows = []
        for row in table.findall(W + "tr"):
            rows.append([cell_blocks(cell) for cell in row.findall(W + "tc")])
        tables.append(rows)
    paragraphs = [paragraph_text(p) for p in body.findall(W + "p")]
    return tables, paragraphs, media


# ------------------------------------------------------------------ parsers

def parse_progress_cell(blocks) -> tuple:
    """Return (questions, key, explanations) for one Progress Check cell."""
    raw = list(blocks)
    key_at = None
    for i, line in enumerate(raw):
        low = clean(line).lower()
        if "answer key" in low and len(low) < 40:
            key_at = i
            break

    body = raw[:key_at] if key_at is not None else raw
    questions = []
    current = None
    for block in body:
        for line in (clean(x) for x in str(block).split("\n")):
            if not line:
                continue
            m = re.match(r"^(\d{1,2})\s*[.)]+\s*(.+)$", line)
            if m and len(m.group(2)) > 5:
                if current:
                    questions.append(current)
                current = {"number": int(m.group(1)), "stem": m.group(2),
                           "options": []}
                continue
            if current is None:
                continue
            opt = re.match(r"^([A-D])\s*[.)]\s*(.+)$", line)
            if opt and len(current["options"]) < 4:
                current["options"].append((opt.group(1), opt.group(2)))
                continue
            if current["options"]:
                letter, text = current["options"][-1]
                current["options"][-1] = (letter, text + " " + line)
            else:
                current["stem"] += " " + line
    if current:
        questions.append(current)

    for q in questions:
        q["stem"] = re.sub(r"\s*LEVEL:\s*[A-Z ]*QUESTIONS.*$", "",
                           q["stem"], flags=re.I).strip()
        q["options"] = [(label,
                         re.sub(r"\s*LEVEL:\s*[A-Z ]*QUESTIONS.*$", "", text,
                                flags=re.I).strip())
                        for label, text in q["options"]]
        # A source typo joins two option markers without a space, e.g.
        # "C. 8 ND. 0.5 N". Split the glued marker back out.
        if q["options"] and len(q["options"]) < 4:
            label, text = q["options"][-1]
            glued = re.match(r"^(.*\S)\s*([A-D])[.)]\s+(.+)$", text)
            if glued and glued.group(2) == chr(ord(label) + 1):
                q["options"][-1] = (label, glued.group(1).strip())
                q["options"].append((glued.group(2), glued.group(3).strip()))
        if len(q["options"]) != 4:
            stem, options = split_options(q["stem"])
            if len(options) == 4:
                q["stem"], q["options"] = stem, options

    # Session 2 has no numbers and no option markers: bare stem, four bare
    # options. The block that starts the score-progression paragraph is the
    # last piece of interface prose before the first question.
    if not questions:
        start = 0
        for i, block in enumerate(body):
            if "score progression" in clean(block).lower():
                start = i + 1
                break
        lines = [clean(l) for b in body[start:] for l in str(b).split("\n")
                 if clean(l)]

        def bare(line):
            marker = re.match(r"^([A-D])[.)]\s*(.+)$", line)
            return marker.group(2) if marker else line

        if len(lines) % 5 == 0:
            for i in range(0, len(lines), 5):
                questions.append({
                    "number": i // 5 + 1,
                    "stem": bare(lines[i]),
                    "options": [(chr(65 + k), bare(lines[i + 1 + k]))
                                for k in range(4)],
                })

    key, explanations = {}, {}
    if key_at is not None:
        for raw_line in raw[key_at + 1:]:
            for line in (x.strip() for x in str(raw_line).split("\n")):
                if not line:
                    continue
                # "B - explanation" (session 1)
                m = re.match(r"^([A-D])\s*[-\u2014]\s*(.+)$", line)
                if m:
                    n = len(key) + 1
                    key[n] = m.group(1)
                    explanations[n] = clean(m.group(2))
                    continue
                # "Item 3: D" / "Item20:A" (sessions 6-8)
                m = re.match(r"^Item\s*(\d+)\s*:\s*([A-D])\b", line, re.I)
                if m:
                    key[int(m.group(1))] = m.group(2)
                    continue
                # Tab separated: "1\tB\t11\tC" or "1\tB\texplanation"
                if "\t" in line:
                    fields = [f.strip() for f in line.split("\t")]
                    if len(fields) >= 3 and fields[0].isdigit() and \
                            fields[1] in ("A", "B", "C", "D") and \
                            fields[2] and not fields[2].isdigit():
                        key[int(fields[0])] = fields[1]
                        explanations[int(fields[0])] = clean(fields[2])
                        continue
                    for i in range(0, len(fields) - 1, 2):
                        a, b = fields[i], fields[i + 1]
                        if a.isdigit() and b in ("A", "B", "C", "D"):
                            key[int(a)] = b
                    continue
                # Pipe separated: "C | 2. B | ..." or "1 | B | 11 | C"
                if "|" in line:
                    fields = [f.strip() for f in line.split("|")]
                    i = 0
                    while i < len(fields):
                        field = fields[i]
                        if field.isdigit() and i + 1 < len(fields) and \
                                fields[i + 1] in ("A", "B", "C", "D"):
                            n = int(field)
                            key[n] = fields[i + 1]
                            if len(fields) - i >= 3 and fields[i + 2] and \
                                    not fields[i + 2].isdigit():
                                explanations[n] = clean(fields[i + 2])
                                i += 3
                            else:
                                i += 2
                            continue
                        m = re.match(r"^(?:(\d+)\s*[.)]?\s*)?([A-D])$", field)
                        if m:
                            n = int(m.group(1)) if m.group(1) else len(key) + 1
                            key[n] = m.group(2)
                        i += 1
                    continue
    for q in questions:
        q["key_letter"] = key.get(q["number"])
        q["explanation"] = explanations.get(q["number"])
    return questions, key, explanations


def parse_challenge(paragraphs) -> dict:
    sets = {}
    current = None
    mode = "question"
    for body in (clean(p) for p in paragraphs):
        head = re.match(r"^Level\s+(\d)\s*-\s*Set\s+(\d+)\b(.*)$", body, re.I)
        if head:
            key = (int(head.group(1)), int(head.group(2)))
            current = sets.setdefault(key, {"questions": {}, "key": {}})
            mode = "key" if "answer key" in head.group(3).lower() else "question"
            continue
        if current is None:
            continue
        if mode == "question":
            qm = re.match(r"^Q(\d+)\s*:\s*(.+)$", body, re.S)
            if qm:
                stem, options = split_options(qm.group(2))
                current["questions"][int(qm.group(1))] = {
                    "stem": stem, "options": options}
            continue
        km = re.match(r"^([A-D])\s*\((.+)\)\s*\.?$", body, re.S)
        if km:
            n = len(current["key"]) + 1
            current["key"][n] = {"letter": km.group(1),
                                 "solution": km.group(2).strip()}
        else:
            km = re.match(r"^([A-D])[).:]?\s*[-\u2014]?\s*(.*)$", body)
            if km and body and km.group(2):
                n = len(current["key"]) + 1
                current["key"][n] = {"letter": km.group(1),
                                     "solution": km.group(2).strip()}
    return sets


# --------------------------------------------------------------- comparison

class Audit:
    def __init__(self):
        self.rows = []
        self.failures = []

    def add(self, category, item, status, source, detail="", blocking=None,
            value=""):
        self.rows.append({"category": category, "item": item, "status": status,
                          "source": source, "detail": detail, "value": value})
        if blocking is None:
            blocking = status in ("MISMATCHED", "MISSING")
        if blocking:
            self.failures.append(self.rows[-1])

    def check(self, category, item, status, source, condition, detail="",
              blocking=None, value=""):
        """Record `status` when `condition` fails; otherwise PRESENT AND MATCHED."""
        if condition:
            self.add(category, item, "PRESENT AND MATCHED", source, value=value)
        else:
            self.add(category, item, status, source, detail, blocking, value)


def load_json(path):
    with io.open(path, encoding="utf-8") as handle:
        return json.load(handle)


def audit_progress(audit, sessions, data_dir):
    app = load_json(os.path.join(data_dir, "questions.json"))["questions"]
    by_session = {}
    for q in app:
        by_session.setdefault(q["session"], []).append(q)
    expected = {1: 20, 2: 15, 3: 20, 4: 20, 5: 15, 6: 20, 7: 20, 8: 20}
    for session, count in expected.items():
        questions, _key, _expl = sessions[session]
        audit.check("progress-check", "session %d count" % session,
                    "MISSING", "Session %d, Progress Check" % session,
                    len(questions) == count and len(by_session.get(session, []))
                    == count,
                    "source %d, app %d" % (len(questions),
                                           len(by_session.get(session, []))))
        for i, sq in enumerate(questions):
            aq = by_session[session][i] if i < len(by_session[session]) else None
            qid = aq["id"] if aq else "session%d#%d" % (session, i + 1)
            source = "Session %d, Progress Check Q%d" % (session, sq["number"])
            if aq is None:
                audit.add("progress-check", qid, "MISSING", source)
                continue
            ok = (squash(sq["stem"]) == squash(aq["q_en"])
                  and len(sq["options"]) == 4
                  and len(aq["a_en"]) == 4
                  and all(squash(sq["options"][j][1]) ==
                          squash(aq["a_en"][j]) for j in range(4))
                  and sq["key_letter"] is not None
                  and "ABCD".index(sq["key_letter"]) == aq["correct"])
            problems = []
            if squash(sq["stem"]) != squash(aq["q_en"]):
                problems.append("stem")
            if len(sq["options"]) != 4 or len(aq["a_en"]) != 4:
                problems.append("option count")
            elif any(squash(sq["options"][j][1]) != squash(aq["a_en"][j])
                     for j in range(4)):
                problems.append("options")
            if sq["key_letter"] is None or \
                    "ABCD".index(sq["key_letter"]) != aq["correct"]:
                problems.append("answer key")
            audit.check("progress-check", qid, "MISMATCHED", source, ok,
                        ", ".join(problems))
            # explanation provenance
            if sq["explanation"]:
                audit.check("progress-explanation", qid, "MISMATCHED", source,
                            clean(sq["explanation"]) == clean(aq["e_en"]),
                            "official explanation differs")
            else:
                audit.add("progress-explanation", qid, "APP-COMPOSED", source,
                          "the DOCX gives no explanation for this item")
    return app


def audit_challenge(audit, sets, data_dir, full_text):
    app = load_json(os.path.join(data_dir, "challenge_questions.json"))["questions"]
    index = {(q["level"], q["set"], q["number"]): q for q in app}
    audit.check("challenge-bank", "set count", "MISSING",
                "Challenge Comprehensive Question Bank",
                len(sets) == 28, "found %d sets" % len(sets))
    for key, data in sorted(sets.items()):
        level, set_no = key
        audit.check("challenge-bank", "Level %d Set %d size" % key, "MISSING",
                    "Level %d - Set %d" % key,
                    len(data["questions"]) == 10 and len(data["key"]) == 10,
                    "questions %d, keys %d" % (len(data["questions"]),
                                               len(data["key"])))
        for n in sorted(data["questions"]):
            sq = data["questions"][n]
            sk = data["key"].get(n, {})
            aq = index.get((level, set_no, n))
            qid = aq["id"] if aq else "c%ds%dq%d" % (level, set_no, n)
            source = "Level %d Set %d Q%d" % (level, set_no, n)
            if aq is None:
                audit.add("challenge-bank", qid, "MISSING", source)
                continue
            problems = []
            if squash(sq["stem"]) != squash(aq["q_en"]):
                problems.append("stem")
            if len(sq["options"]) != 4 or len(aq["a_en"]) != 4:
                problems.append("option count")
            elif any(squash(sq["options"][j][1]) != squash(aq["a_en"][j])
                     for j in range(4)):
                problems.append("options")
            if not sk.get("letter") or \
                    "ABCD".index(sk["letter"]) != aq["correct"]:
                problems.append("answer key")
            audit.check("challenge-bank", qid, "MISMATCHED", source,
                        not problems, ", ".join(problems))
            audit.check("challenge-solution", qid, "MISMATCHED", source,
                        clean(sk.get("solution", "")) == clean(aq["e_en"]),
                        "official solution differs")
    # The source's internal conflicts are reported, never resolved here.
    for qid in KNOWN_KEY_CONFLICTS:
        level, set_no, number = int(qid[1]), int(qid[3]), int(qid[5:])
        data = sets.get((level, set_no))
        if data and number in data["key"]:
            audit.add("challenge-conflict", qid, "NEEDS EDUC APPROVAL",
                      "Level %d Set %d Q%d" % (level, set_no, number),
                      "the official key letter and the official solution "
                      "disagree; the app keeps the key letter")
    return app


def audit_lessons(audit, tables, data_dir, paragraphs):
    app = load_json(os.path.join(data_dir, "lessons.json"))["sessions"]
    for session in range(1, 9):
        rows = tables[session - 1]
        a = app[str(session)]
        label = "Session %d" % session
        competency = clean(" ".join(rows[1][1]))
        audit.check("lesson", label + " competency", "MISMATCHED",
                    label + " table, Learning Competency Chunk",
                    squash(competency) == squash(a["competency_en"]),
                    "competency differs")
        objectives = [clean(x) for x in rows[2][1] if clean(x)]
        bullets = [x for x in objectives
                   if x.lower() != "at the end of the lesson the students "
                   "should be able to:"]
        audit.check("lesson", label + " objectives", "MISMATCHED",
                    label + " table, Learning Objective",
                    len(bullets) == len(a["objectives_en"]) and all(
                        squash(x) in squash(" ".join(bullets))
                        for x in a["objectives_en"]),
                    "objective count/text differs")
        lecture = [clean(x) for x in rows[5][1] if clean(x)]
        if a.get("lecture_synthesized"):
            audit.add("lesson", label + " lecture", "APP-COMPOSED",
                      label + " table, LECTURE",
                      "the DOCX has no lecture body for this session; the app "
                      "composes one from the competency and the official terms "
                      "and labels it on screen")
        else:
            unmatched = []
            for line in a["lecture_en"]:
                if any(squash(line) == squash(x) for x in lecture):
                    continue
                allowed = next((item for item
                                in KNOWN_TEXT_DEVIATIONS.get(session, [])
                                if line.startswith(item[0])), None)
                if allowed:
                    reason, status = allowed[1], allowed[2]
                    audit.add("lesson", label + " lecture line", status,
                              label + " table, LECTURE", reason,
                              blocking=False, value=line)
                else:
                    unmatched.append(line[:60])
            audit.check("lesson", label + " lecture", "MISMATCHED",
                        label + " table, LECTURE", not unmatched,
                        "lines not found in the source: %s" % unmatched[:3])
        simulation = clean(" ".join(rows[6][1]))
        missing = [x[:40] for x in a["simulation_en"]
                   if squash(x) and squash(x) not in squash(simulation)]
        audit.check("lesson", label + " simulation brief", "MISMATCHED",
                    label + " table, SIMULATION", not missing,
                    "lines not found in the source: %s" % missing[:3])
        audit.check("lesson", label + " title", "MISMATCHED",
                    label + " table, Learning Competency Chunk",
                    squash(a["title_en"]) in squash(competency),
                    "title differs")
    # Worked example / sample problem placements.
    placements = []
    for session in range(1, 9):
        for image in app[str(session)].get("source_images", []):
            placements.append((session, image.get("kind"),
                               image.get("source_image")))
    audit.check("worked-example", "placement count", "MISSING",
                "DOCX session tables", len(placements) == 27,
                "found %d placements" % len(placements))
    audit.check("worked-example", "worked examples", "MISSING",
                "Sessions 3-5, worked examples",
                sum(1 for p in placements if p[1] == "worked_example") == 18,
                "18 worked examples expected")
    audit.check("worked-example", "sample problems", "MISSING",
                "Sessions 6-8, localized sample problems",
                sum(1 for p in placements if p[1] == "sample_problem") == 9,
                "9 sample problems expected")
    return app


def source_terms(tables):
    """The official term names, per session and from the A-Z list."""
    per_session = {}
    for session in range(1, 9):
        blocks = [clean(x) for x in tables[session - 1][3][1] if clean(x)]
        names = []
        for line in blocks:
            m = re.match(r"^\d+\s*[.)]\s*(.+)$", line)
            if m:
                name = re.split(r"\s*\(", m.group(1))[0].strip()
                names.append(name)
                continue
            m = re.match(r"^([A-Z][A-Za-z ]+?)\s+[\u2014-]\s+\S", line)
            if m:
                names.append(m.group(1).strip())
        per_session[session] = names

    vocabulary = [clean(x) for x in tables[0][4][1] if clean(x)]
    az = []
    for line in vocabulary:
        m = re.match(r"^([A-Z][A-Za-z ]+?)\s+[\u2014\u2013-]\s+(.+)$", line)
        if m:
            az.append((m.group(1).strip(), m.group(2).strip()))
    return per_session, az


def source_az(tables):
    """The 56 shared A-Z records with their English and Tagalog definitions."""
    lines = [clean(x) for x in tables[0][4][1] if clean(x)]
    records = []
    current = None
    field = None
    for line in lines:
        low = line.lower()
        if low.startswith("english meaning") and current is not None:
            field = "definition_en"
            current["definition_en"] = clean(line.split(":", 1)[1])
            continue
        if low.startswith("tagalog translation") and current is not None:
            field = "definition_tl"
            current["definition_tl"] = clean(
                line.split(":", 1)[1].strip("() "))
            continue
        m = re.match(r"^(.+?)\s+[\u2014\u2013-]\s+(.+)$", line)
        if m and re.match(r"^[A-Z][A-Za-z ]+$", m.group(1)):
            current = {"term_en": m.group(1).strip(),
                       "term_tl": m.group(2).strip()}
            records.append(current)
            field = None
            continue
        if current is not None and field and "definition_" + field in current:
            current["definition_" + field] += " " + line
    return [r for r in records if "definition_en" in r]


def audit_terms(audit, tables, data_dir, full_text):
    terms = load_json(os.path.join(data_dir, "terms.json"))
    records = ([(t["id"], t) for t in terms["terms"]]
               + [(key, record) for key, record in
                  terms["term_variants"].items()])
    blob = squash(full_text)
    for rid, record in records:
        source = "DOCX glossary (id %s)" % rid
        missing = [field for field in ("term_en", "definition_en",
                                       "definition_tl")
                   if record.get(field) and squash(record[field]) not in blob]
        audit.check("term", rid, "MISMATCHED", source, not missing,
                    "not found in the source: %s" % missing)
    per_session, _az = source_terms(tables)
    for session, names in per_session.items():
        have = {str(t["term_en"]).lower() for t in terms["terms"]
                if int(t.get("session") or 0) == session}
        have |= {str(v["term_en"]).lower()
                 for v in terms["term_variants"].values()
                 if int(v.get("session") or 0) == session}
        missing = [n for n in names if n.lower() not in have]
        audit.check("term", "session %d vocabulary" % session, "MISSING",
                    "Session %d, Concept of the Day" % session, not missing,
                    "source terms missing from the app: %s" % missing)
    az = source_az(tables)
    audit.check("term", "A-Z vocabulary", "MISSING",
                "DOCX, Vocabulary in all sessions",
                len(az) == 56, "found %d A-Z terms" % len(az))
    for record in az:
        candidates = [r for _rid, r in records
                      if squash(r["term_en"]) == squash(record["term_en"])]
        ok = any(squash(r.get("definition_en", "")) ==
                 squash(record.get("definition_en", "")) for r in candidates)
        audit.check("term", "A-Z meaning: %s" % record["term_en"], "MISSING",
                    "DOCX, Vocabulary in all sessions", ok,
                    "the A-Z definition is not kept in any app record")
    audit.check("term", "glossary size", "MISSING", "data/terms.json",
                len(terms["terms"]) == 92,
                "expected 92 records, found %d" % len(terms["terms"]))
    audit.check("term", "meaning variants", "MISSING", "data/terms.json",
                len(terms["term_variants"]) == 21,
                "expected 21 variants, found %d" % len(terms["term_variants"]))


def audit_concepts(audit, data_dir, terms):
    concepts = load_json(os.path.join(data_dir, "word_of_day",
                                     "concepts.json"))
    audit.check("concept-of-the-day", "concept count", "MISSING",
                "data/word_of_day/concepts.json", len(concepts) == 57,
                "expected 57, found %d" % len(concepts))
    names = {(str(t["term_en"]).lower(), int(t.get("session") or 0))
             for t in terms["terms"] + list(terms["term_variants"].values())}
    for c in concepts:
        ok = (str(c["term_en"]).lower(), int(c.get("session") or 0)) in names
        audit.check("concept-of-the-day", c.get("id", "?"), "MISMATCHED",
                    "Session %s, Concept of the Day" % c.get("session"), ok,
                    "no matching glossary record")


def audit_images(audit, media, images_dir):
    shipped = {name for name in os.listdir(images_dir)
               if not name.endswith(".import") and not name.endswith(".ctex")}
    for name in sorted(shipped):
        source = "DOCX word/media/%s" % name
        audit.check("source-image", name, "MISMATCHED", source,
                    name in media and hashlib.sha256(
                        open(os.path.join(images_dir, name), "rb").read()
                    ).hexdigest() == media[name],
                    "shipped bytes differ from the DOCX image")
        audit.check("source-image", name + " import", "MISSING", source,
                    os.path.exists(os.path.join(images_dir, name + ".import")),
                    "no .import file - Godot will not package it")
    body_missing = len(media) - len(shipped) - 1  # one image is the header logo
    # 12 of the source's teaching panels are now shipped as lecture visuals, so
    # 40 of the original 52 unshipped body images remain. All 40 are UI/scenario
    # MOCKUPS of screens the app implements natively (39) plus the one 70-byte
    # placeholder (image79). They are design references, not learner-facing
    # image assets, so they are not "missing content". The inventory records
    # each one, the screen it depicts and the native screen that implements it.
    audit.add("source-image", "unshipped body images", "REFERENCE_IMPLEMENTED",
              "DOCX body (40 images)",
              "UI/scenario mockups implemented as native screens plus one "
              "placeholder; inventory: "
              "audit_reports/EDUC_SOURCE_IMAGE_INVENTORY.csv", blocking=False)
    inventory = os.path.join(ROOT, "audit_reports",
                             "EDUC_SOURCE_IMAGE_INVENTORY.csv")
    audit.check("source-image", "mockup inventory", "MISSING",
                "DOCX body", os.path.exists(inventory),
                "missing EDUC_SOURCE_IMAGE_INVENTORY.csv")
    audit.check("source-image", "unshipped count", "MISMATCHED",
                "DOCX body", body_missing == 40,
                "expected 40 unshipped body images, found %d" % body_missing)
    return shipped


def audit_translations(audit, app_questions, app_challenges, data_dir):
    """The approved DOCX is English-only. The app ships app-proposed Tagalog
    overlays; those proposals are present but remain PENDING EDUC REVIEW. The
    raw protected files still carry the English fallback, deliberately."""
    overlay_path = os.path.join(data_dir, "educ_overlay", "translations_tl.json")
    overlay = {}
    if os.path.exists(overlay_path):
        overlay = load_json(overlay_path).get("items", {})

    def covered(items):
        n = 0
        for q in items:
            tr = overlay.get(q["id"], {})
            a = tr.get("a_tl", [])
            if (str(tr.get("q_tl", "")).strip()
                    and str(tr.get("e_tl", "")).strip()
                    and isinstance(a, list)
                    and len(a) == len(q.get("a_en", []))):
                n += 1
        return n

    for label, items, source in [
        ("Progress Check", app_questions, "DOCX assessments are English-only"),
        ("challenge bank", app_challenges, "DOCX challenge bank is English-only"),
    ]:
        n = covered(items)
        audit.add("translation", "%d/%d %s items with app-proposed Tagalog" % (
            n, len(items), label), "NEEDS EDUC APPROVAL", source,
            "proposed translations are in data/educ_overlay/translations_tl.json; "
            "machine-assisted with a protected physics glossary; NOT official "
            "Educ translations; human/EDUC review pending", blocking=False)

    examples_path = os.path.join(data_dir, "educ_overlay", "examples.json")
    if os.path.exists(examples_path):
        terms = load_json(examples_path).get("terms", {})
        with_ex = sum(1 for v in terms.values()
                      if str(v.get("example_en", "")).strip()
                      and str(v.get("example_tl", "")).strip())
        audit.add("vocabulary-example", "%d/%d terms with app-proposed examples" % (
            with_ex, len(terms)), "NEEDS EDUC APPROVAL",
            "terms.json has definitions but no example sentences",
            "APP-PROPOSED examples; pending Educ review", blocking=False)


# --------------------------------------------------------------------- main

def find_docx():
    # The source document is not part of this checkout. When it is present it
    # may sit at the repository root or in documents/client_specs/ (where it
    # lived before the application-only cleanup), so accept both.
    for folder in (os.path.join(ROOT, "documents", "client_specs"), ROOT):
        if not os.path.isdir(folder):
            continue
        for name in os.listdir(folder):
            if name.lower().endswith(".docx") and "PLAYGROUND" in name.upper():
                return os.path.join(folder, name)
    return None


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--docx", default=None)
    parser.add_argument("--data", default=DEFAULT_DATA)
    parser.add_argument("--images", default=DEFAULT_IMAGES)
    parser.add_argument("--json", default=None,
                        help="write the per-item result list here")
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args(argv)

    docx = args.docx or find_docx()
    if not docx or not os.path.exists(docx):
        print("content audit: DOCX not found", file=sys.stderr)
        return 2

    tables, paragraphs, media = read_docx(docx)
    if len(tables) != 8:
        print("content audit: expected 8 session tables, found %d"
              % len(tables), file=sys.stderr)
        return 2

    sessions = {}
    for index in range(8):
        cell = tables[index][7][1]
        sessions[index + 1] = parse_progress_cell(cell)
    sets = parse_challenge(paragraphs)
    full_text = "\n".join(
        paragraph for table in tables for row in table for cell in row
        for paragraph in cell) + "\n" + "\n".join(paragraphs)

    audit = Audit()
    app_questions = audit_progress(audit, sessions, args.data)
    app_challenges = audit_challenge(audit, sets, args.data, full_text)
    audit_lessons(audit, tables, args.data, paragraphs)
    terms = load_json(os.path.join(args.data, "terms.json"))
    audit_terms(audit, tables, args.data, full_text)
    audit_concepts(audit, args.data, terms)
    audit_images(audit, media, args.images)
    audit_translations(audit, app_questions, app_challenges, args.data)

    counts = {}
    for row in audit.rows:
        counts[row["status"]] = counts.get(row["status"], 0) + 1

    if args.json:
        with io.open(args.json, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(json.dumps({"docx": docx, "counts": counts,
                                 "rows": audit.rows},
                                ensure_ascii=False, indent=1))

    if not args.quiet:
        for row in audit.rows:
            if row["status"] not in ("PRESENT AND MATCHED", "APP-COMPOSED",
                                     "NEEDS EDUC APPROVAL",
                                     "REFERENCE_IMPLEMENTED"):
                print("%-14s %-26s %-14s %s"
                      % (row["status"], row["item"], row["source"],
                         row["detail"]))
        print()
        print("checked %d items: %s" % (
            len(audit.rows),
            ", ".join("%s=%d" % (k, v) for k, v in sorted(counts.items()))))
        print("source: %s" % os.path.basename(docx))
        print("sha256: %s" % hashlib.sha256(open(docx, "rb").read()).hexdigest())
    return 1 if audit.failures else 0


if __name__ == "__main__":
    sys.exit(main())
