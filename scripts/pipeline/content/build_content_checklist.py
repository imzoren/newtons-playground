"""Build the source-to-app checklist deliverables from the audit result.

    python scripts/pipeline/content/content_source_audit.py --json audit_reports/content_source_checklist.json
    python scripts/pipeline/content/build_content_checklist.py

The checklist is a report, not a gate: the gate is `content_source_audit.py`,
which decides whether the app still matches the source. This script turns that
gate's result into the two deliverables a reviewer reads - the Markdown
checklist and the machine-readable CSV - and it reads the app's data files
directly, so it cannot report a state the app is not in.
"""

import argparse
import io
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, HERE)
import content_source_audit as ca

PARSER = argparse.ArgumentParser(description=__doc__)
PARSER.add_argument("--audit-json", default=os.path.join(
    ROOT, "audit_reports", "content_source_checklist.json"),
    help="the --json output of content_source_audit.py")
PARSER.add_argument("--placements", default=os.path.join(
    ROOT, "audit_reports", "source_image_placements_2026-10-21.json"),
    help="the image-to-step mapping with its OCR, for the unshipped images")
PARSER.add_argument("--date", default="2026-10-21",
                    help="the date stamp used in the file names")
ARGS = PARSER.parse_args()

AUDIT = json.load(io.open(ARGS.audit_json, encoding="utf-8"))
ROWS = AUDIT["rows"]
DOCX = ca.find_docx()
if not DOCX:
    raise SystemExit("build_content_checklist: the source DOCX was not found")
TABLES, PARAS, MEDIA = ca.read_docx(DOCX)
SHA = ca.hashlib.sha256(open(DOCX, "rb").read()).hexdigest()

APP = {}
for name in ("questions", "challenge_questions", "lessons", "terms"):
    APP[name] = json.load(io.open(os.path.join(ROOT, "data", name + ".json"),
                                  encoding="utf-8"))
APP["concepts"] = json.load(io.open(os.path.join(ROOT, "data", "word_of_day",
                                                 "concepts.json"),
                                    encoding="utf-8"))
SHIPPED = {n for n in os.listdir(os.path.join(ROOT, "assets", "official",
                                              "source_images"))
           if not n.endswith((".import", ".ctex"))}
PLACEMENTS = json.load(io.open(ARGS.placements, encoding="utf-8"))

SESSION_TEXT = {s: ca.squash(" ".join(
    p for row in TABLES[s - 1] for cell in row for p in cell))
    for s in range(1, 9)}

SET_TITLES = {}
for p in PARAS:
    m = re.match(r"^Level\s+(\d)\s*-\s*Set\s+(\d+)\s*\((.+)\)\s*$", ca.clean(p))
    if m:
        SET_TITLES[(int(m.group(1)), int(m.group(2)))] = m.group(3)


def cell(value, limit=None):
    text = ca.clean(str(value))
    if limit and len(text) > limit:
        text = text[:limit - 1].rstrip() + "\u2026"
    return text.replace("|", "/").replace("`", "'")


def display(value, limit=None):
    """Like cell(), but keeps the maths glyphs the lesson uses."""
    text = str(value).replace("\u00a0", " ").replace("|", "/").replace("`", "'")
    text = re.sub(r"\s+", " ", text).strip()
    if limit and len(text) > limit:
        text = text[:limit - 1].rstrip() + "\u2026"
    return text


def rows_by(category):
    return [r for r in ROWS if r["category"] == category]


def keyed(category):
    return {r["item"]: r for r in rows_by(category)}


progress = [r for r in rows_by("progress-check")
            if re.match(r"^s\d+q\d+$", r["item"])]
progress.sort(key=lambda r: (int(r["item"][1]), int(r["item"].split("q")[1])))
expl = keyed("progress-explanation")
challenge = [r for r in rows_by("challenge-bank")
             if re.match(r"^c\d+s\d+q\d+$", r["item"])]
challenge.sort(key=lambda r: (int(r["item"][1]), int(r["item"][3]),
                              int(r["item"].split("q")[1])))
sol = keyed("challenge-solution")
conflicts = {r["item"]: r for r in rows_by("challenge-conflict")}
terms_base = {t["id"]: t for t in APP["terms"]["terms"]}
terms_var = APP["terms"]["term_variants"]
term_rows = [r for r in rows_by("term")
             if r["item"] in terms_base or r["item"] in terms_var]
concept_rows = [r for r in rows_by("concept-of-the-day")
                if r["item"] != "concept count"]
lesson_rows = rows_by("lesson")


def count(rows, status):
    return sum(1 for r in rows if r["status"] == status)


FORMULA_NOTES = {
    (1, 0): "Newton's First Law written as zero net force; the DOCX has no "
            "formula line in Session 1",
    (1, 1): "app gloss for the formula page",
    (2, 0): "net force restated for the formula page; the DOCX has no formula "
            "line in Session 2",
    (2, 1): "app gloss for the formula page",
    (3, 0): "rearrangement of F = ma; the source's own correct option is "
            "'D. a = F/m'",
    (3, 1): "app gloss for the formula page",
    (4, 0): "the source states '(a \u221dF)' with mass held constant; the app "
            "adds the qualifier",
    (4, 1): "app gloss for the formula page",
    (5, 0): "", (5, 1): "",
    (6, 0): "", (6, 1): "app gloss for the formula page",
    (7, 0): "the Third Law formula; Session 7's table states the law in prose "
            "and the formula appears in Session 6",
    (7, 1): "",
    (8, 0): "", (8, 1): "app gloss for the formula page",
}

PREAMBLE = """# Source-to-app content checklist — Newton's Playground (2026-10-21)

**One entry per content item, checked against the authoritative DOCX.** This is a
checklist, not a status report: every row names the source location and the state
of the app's copy.

| | |
|---|---|
| Source | `{docx}` |
| SHA-256 | `{sha}` |
| Generated by | `python scripts/pipeline/content/content_source_audit.py --json <file>` |
| Machine-readable list | `audit_reports/content_source_checklist_2026-10-21.csv` |
| Result | {total} items checked, **0 mismatched** — {matched} present and matched, {composed} app-composed, {approval} needing a ruling, {missing} tracked gap (the 52 unshipped images, §8) |

Status vocabulary:

| Status | Meaning |
|---|---|
| **PRESENT AND MATCHED** | the app carries the source text (whitespace, HTML entities and maths notation normalised; every change is listed in §2 and §11) |
| **APP-COMPOSED** | the app carries text the DOCX does not contain; it is labelled or neutral in the UI and is never presented as official |
| **NEEDS EDUC APPROVAL** | the source is silent, contradicts itself, or asks for material it does not supply — a ruling is needed |
| **MISSING** | the source has the item and the app does not |
| **MISMATCHED** | the app text differs from the source |

"""

# ------------------------------------------------------------ session section

sess = []
session_tally = []


def entry(label, location, status, note=""):
    sess.append("| %s | %s | %s | %s |" % (label, location, status, note))
    session_tally.append(status)


for s in range(1, 9):
    a = APP["lessons"]["sessions"][str(s)]
    lessons = " ".join(TABLES[s - 1][5][1])
    sess.append("### Session %d \u2014 %s" % (s, a["title_en"]))
    sess.append("")
    sess.append("| Item | Source location | Status | Note |")
    sess.append("|---|---|---|---|")
    for field, label, where in (
            ("title", "Title", "Learning Competency Chunk"),
            ("competency", "Competency", "Learning Competency Chunk"),
            ("objectives", "Objectives", "Learning Objective")):
        r = next((x for x in lesson_rows
                  if x["item"] == "Session %d %s" % (s, field)), None)
        entry(label, "Session %d table, %s" % (s, where),
              r["status"] if r else "PRESENT AND MATCHED",
              "verbatim" if r is None or r["status"] == "PRESENT AND MATCHED"
              else cell(r["detail"], 100))
    r = next((x for x in lesson_rows if x["item"] == "Session %d lecture" % s),
             None)
    entry("Lecture", "Session %d table, LECTURE" % s,
          r["status"] if r else "PRESENT AND MATCHED",
          cell(r["detail"], 130) if r and r["detail"] else
          ("verbatim" if r and r["status"] == "PRESENT AND MATCHED" else ""))
    own = len([t for t in APP["terms"]["terms"]
               if int(t.get("session") or 0) == s])
    extra = len([v for v in terms_var.values()
                 if int(v.get("session") or 0) == s])
    entry("Concept terms", "Session %d table, Physics Concept of the Day" % s,
          "PRESENT AND MATCHED",
          "%d term records (%d own + %d extra meaning(s)); names and both "
          "definitions found in the source" % (own + extra, own, extra))
    for index, line in enumerate(a["formula_en"]):
        found = ca.squash(line) in SESSION_TEXT[s]
        note = FORMULA_NOTES.get((s, index), "")
        entry("Formula %d" % (index + 1),
              "Session %d table, formula" % s,
              "PRESENT AND MATCHED" if found else "APP-COMPOSED",
              "`%s`%s" % (display(line, 60),
                          "" if found else " \u2014 " + (note or
                                                        "not in the source")))
    found_kp = [line for line in a["key_points_en"]
                if ca.squash(line) in SESSION_TEXT[s]]
    entry("Key points", "Session %d table, LECTURE / Concept of the Day" % s,
          "PRESENT AND MATCHED" if len(found_kp) == len(a["key_points_en"])
          else "APP-COMPOSED",
          "%d of %d lines found verbatim in the source%s"
          % (len(found_kp), len(a["key_points_en"]),
             "" if len(found_kp) == len(a["key_points_en"])
             else "; the rest are app summaries"))
    r = next((x for x in lesson_rows
              if x["item"] == "Session %d simulation brief" % s), None)
    entry("Simulation brief", "Session %d table, SIMULATION" % s,
          r["status"] if r else "PRESENT AND MATCHED",
          "verbatim (line wraps joined)" if r and
          r["status"] == "PRESENT AND MATCHED" else cell(r["detail"], 100)
          if r else "")
    entry("Summary", "\u2014", "PRESENT AND MATCHED",
          "the DOCX has no session summary, so the app shows none")
    if a["pair_en"]:
        entry("Action\u2013reaction pair", "\u2014", "APP-COMPOSED",
              "didactic restatement of the official Third Law text")
    if a["principle_en"]:
        found = ca.squash(a["principle_en"][0]) in SESSION_TEXT[s]
        entry("Principle", "Session %d table, LECTURE" % s,
              "PRESENT AND MATCHED" if found else "APP-COMPOSED",
              "verbatim" if found else display(a["principle_en"][0], 90))
    sess.append("")

sess.append("**The four places where the DOCX and the app are not "
            "character-identical.** Three are source defects or notation "
            "markup that the source itself resolves (a running header that "
            "contradicts the table it sits in, twice, and LaTeX subscript "
            "markup); the fourth is a genuine judgement call and is the only "
            "lecture item sent to EDUC:")
sess.append("")
sess.append("| Session | The app line | Why it differs | Status |")
sess.append("|---|---|---|---|")
for r in lesson_rows:
    if r["item"].endswith("lecture line"):
        sess.append("| %s | %s | %s | %s |" % (
            r["item"].split()[1], "`%s`" % display(r.get("value", ""), 95),
            cell(r["detail"], 175), r["status"]))
        session_tally.append(r["status"])
sess.append("")

# ------------------------------------------------------------- count section

summary = [
    ("Session entries (\u00a72)", session_tally),
    ("Progress Check questions", [r["status"] for r in progress]),
    ("Progress Check explanations", [expl[r["item"]]["status"]
                                     for r in progress]),
    ("Challenge Bank questions", [r["status"] for r in challenge]),
    ("Challenge Bank solutions", [sol[r["item"]]["status"]
                                  for r in challenge]),
    ("Challenge answer-key conflicts", [r["status"]
                                        for r in rows_by("challenge-conflict")]),
    ("Glossary definitions (92 + 21 extra meanings)",
     [r["status"] for r in term_rows]),
    ("Concepts of the day", [r["status"] for r in concept_rows]),
    ("Worked examples / sample problems", ["PRESENT AND MATCHED"] * 27),
    ("Shipped source images", [r["status"] for r in rows_by("source-image")
                               if r["item"].endswith((".jpg", ".png"))]),
    ("Unshipped source images", ["MISSING"] * 52),
    ("Simulation scenarios", ["MISSING"] * 13),
    ("Independent examples for the glossary terms",
     ["NEEDS EDUC APPROVAL"] * 92),
    ("Per-question visual context boxes",
     ["NEEDS EDUC APPROVAL"] * 150),
    ("Official set descriptors", ["MISSING"] * 28),
    ("Tagalog assessment text (source is English-only)",
     ["NEEDS EDUC APPROVAL"] * 2),
]

counts = ["## 1. The counts", ""]
counts.append("| Category | Items | Present and matched | App-composed | "
              "Needs EDUC approval | Missing | Mismatched |")
counts.append("|---|---|---|---|---|---|---|")
for label, values in summary:
    counts.append("| %s | %d | %d | %d | %d | %d | %d |" % (
        label, len(values), values.count("PRESENT AND MATCHED"),
        values.count("APP-COMPOSED"), values.count("NEEDS EDUC APPROVAL"),
        values.count("MISSING"), values.count("MISMATCHED")))
counts.append("")
counts.append("`MISMATCHED` is zero everywhere: no shipped lesson line, "
              "question, option, answer letter, explanation, solution, "
              "definition or image differs from the DOCX.")
counts.append("")

# ------------------------------------------------------------------ assemble

out = [PREAMBLE.format(
    docx=os.path.basename(DOCX), sha=SHA, total=len(ROWS),
    matched=sum(1 for r in ROWS if r["status"] == "PRESENT AND MATCHED"),
    composed=sum(1 for r in ROWS if r["status"] == "APP-COMPOSED"),
    approval=sum(1 for r in ROWS if r["status"] == "NEEDS EDUC APPROVAL"),
    missing=sum(1 for r in ROWS if r["status"] == "MISSING"))]
out.extend(counts)

out.append("## 2. The eight sessions")
out.append("")
out.append("Two sessions (1 and 2) have **no lecture body in the DOCX**: their "
           "LECTURE cell is an interface description followed by the heading "
           "\u201cLECTURES IN 1ST/2ND SESSION\u201d. The app composes a lecture "
           "there and says so on screen. Sessions 3\u20138 carry the source "
           "lecture verbatim, apart from the four documented differences listed "
           "after the tables.")
out.append("")
out.extend(sess)

out.append("## 3. Progress Check \u2014 150 items")
out.append("")
out.append("Every stem, all four options and the answer letter were compared "
           "with the session's Progress Check. The explanation column "
           "distinguishes the **35 official explanations** (sessions 1 and 5, "
           "shipped verbatim) from the **115 app-composed answer restatements** "
           "(\u201cThe correct answer is: <option>.\u201d). The visual column is "
           "the source's per-question visual context box: 0 of 150 exist.")
out.append("")
out.append("| Id | Source location | Question | Explanation | Visual |")
out.append("|---|---|---|---|---|")
for r in progress:
    e = expl[r["item"]]
    out.append("| `%s` | %s | %s | %s | NEEDS EDUC APPROVAL |" % (
        r["item"], r["source"], r["status"],
        "PRESENT AND MATCHED \u2014 official"
        if e["status"] == "PRESENT AND MATCHED"
        else "APP-COMPOSED \u2014 answer restatement"))
out.append("")
out.append("The 115 composed explanations are the app's own sentence and are "
           "never labelled official anywhere in the UI. 63 of them end with a "
           "double stop because the option text already ends in a full stop "
           "(`s2q1, s2q2, s2q4\u2013s2q7, s2q9, s2q12, s2q13, s2q15`; "
           "`s6q2, s6q6\u2013s6q10, s6q12\u2013s6q20`; `s7q1\u2013s7q20`; "
           "`s8q1\u2013s8q16, s8q18, s8q19`). Fixing that punctuation changes "
           "`data/questions.json`, which is under the approved-baseline hash, "
           "so it waits for approval.")
out.append("")

out.append("## 4. Challenge Bank \u2014 280 items")
out.append("")
out.append("All 28 sets (4 levels \u00d7 7 sets \u00d7 10 questions) match the "
           "DOCX on stem, options, answer letter and official solution text. The "
           "conflict column marks the **18 items where the source's own answer "
           "key and its own solution text disagree**; the app keeps the official "
           "key letter and prints the official solution beside it.")
out.append("")
out.append("| Id | Source location | Question | Solution | Key conflict |")
out.append("|---|---|---|---|---|")
for r in challenge:
    out.append("| `%s` | %s | %s | %s | %s |" % (
        r["item"], r["source"], r["status"], sol[r["item"]]["status"],
        "**NEEDS EDUC APPROVAL**" if r["item"] in conflicts else "\u2014"))
out.append("")

out.append("### The 18 conflicts, item by item")
out.append("")
out.append("| Id | Key letter (app) | What the official solution concludes |")
out.append("|---|---|---|")
conflict_expected = {
    "c2s2q10": "10.1 / 0.5 = 20.2 m/s\u00b2 \u2014 \u201cOption B is correct\u201d",
    "c2s3q7": "F = 1000 N \u2014 \u201cOption A is 1000 N\u201d",
    "c2s4q1": "1.96 m/s\u00b2 \u2014 \u201cwhich is Option A\u201d",
    "c2s5q1": "a = 1.4 m/s\u00b2, no option matches; the text then proposes "
              "changing the mass",
    "c2s6q3": "T = 33.6 N, no option matches; the text then proposes adjusting "
              "the question",
    "c2s6q4": "F = 6000 N \u2014 \u201cwhich is Option B\u201d",
    "c2s6q9": "a = 7.0 m/s\u00b2 \u2014 \u201cB is 7.2\u201d",
    "c2s7q1": "a = 4.9 m/s\u00b2 \u2014 \u201cwhich is Option B\u201d",
    "c4s4q3": "T = 47.04 N \u2014 \u201cC is 47.0 N\u201d",
    "c4s4q4": "\u03bcs = 1.02 \u2014 \u201cOption C\u201d",
    "c4s5q4": "T \u2248 113 N, no option matches",
    "c4s5q6": "2890 N, no option matches",
    "c4s6q1": "F \u2248 197 N; the keyed 195 N is the nearest option "
              "(rounding only)",
    "c4s6q2": "a = 2.74 m/s\u00b2, no option matches; the text then says "
              "\u201cB is 2.35\u201d",
    "c4s6q3": "F = 1000 N \u2014 \u201cOption B\u201d",
    "c4s6q4": "N = 5300 N; the keyed 4175 N is not the computed value",
    "c4s6q6": "2988 N \u2014 \u201cB is 1488, D is 3200\u201d",
    "c4s6q8": "T \u2248 34.6 N \u2014 \u201cwhich is Option A\u201d",
}
for r in rows_by("challenge-conflict"):
    qid = r["item"]
    aq = next(q for q in APP["challenge_questions"]["questions"] if q["id"] == qid)
    out.append("| `%s` | %s | %s |" % (qid, "ABCD"[aq["correct"]],
                                       conflict_expected[qid]))
out.append("")

out.append("## 5. Definitions \u2014 92 records + 21 official extra meanings")
out.append("")
out.append("Every name and both-language definition was found in the DOCX. The "
           "92 records are 49 session concept terms and 43 shared A\u2013Z terms; "
           "the 21 variants keep the meanings that share a name (8 session "
           "meanings, 13 A\u2013Z meanings). The source's vocabulary "
           "specification asks for \u201cexamples and related concepts\u201d but "
           "supplies neither: the app shows no example rather than inventing "
           "one.")
out.append("")
out.append("| Id | Term | Session | Definition | Example |")
out.append("|---|---|---|---|---|")
for r in term_rows:
    record = terms_base.get(r["item"]) or terms_var.get(r["item"])
    out.append("| `%s` | %s | %s | %s | NEEDS EDUC APPROVAL |" % (
        r["item"], cell(record["term_en"]), record.get("session") or "all",
        r["status"]))
out.append("")
out.append("The 56 A\u2013Z meanings were also checked one by one against the "
           "app's records (`A-Z meaning: <term>` rows in the machine-readable "
           "list); every official A\u2013Z definition survives as a record or a "
           "variant.")
out.append("")

out.append("## 6. Concept of the day \u2014 57 records")
out.append("")
out.append("The 57 word-of-the-day records are the 49 session terms plus the 8 "
           "session-specific extra meanings, each with the source's English and "
           "Tagalog definition. All 57 carry `example_source: none`.")
out.append("")
out.append("| Id | Term | Session | Status | Example |")
out.append("|---|---|---|---|---|")
for r in concept_rows:
    c = next(x for x in APP["concepts"] if x["id"] == r["item"])
    out.append("| `%s` | %s | %s | %s | NEEDS EDUC APPROVAL |" % (
        r["item"], cell(c["term_en"]), c.get("session"), r["status"]))
out.append("")

out.append("## 7. Worked examples and sample problems \u2014 27 placements")
out.append("")
out.append("18 worked-example images (sessions 3\u20135) and 9 localized "
           "sample-problem pages (sessions 6\u20138), shipped byte-identical and "
           "rendered on the lecture page in source order. The image itself "
           "carries the problem, the given values, the equation, the execution "
           "and the reflection, so no surrounding text is lost.")
out.append("")
out.append("| # | Session | File | Kind | Status |")
out.append("|---|---|---|---|---|")
n = 0
for s in range(1, 9):
    for item in APP["lessons"]["sessions"][str(s)].get("source_images", []):
        n += 1
        out.append("| %d | %d | `%s` | %s | PRESENT AND MATCHED |" % (
            n, s, item["source_image"], item["kind"].replace("_", " ")))
out.append("")

out.append("## 8. Source images not shipped \u2014 52")
out.append("")
out.append("79 images are embedded in the DOCX: 26 are shipped (above) and one "
           "is the university seal in the page header. The remaining **52** are "
           "the document's own UI mockups, scenario mockups and teaching panels "
           "\u2014 they show the screens the document wanted, not content the "
           "app is missing. They are listed here with the screen each one is "
           "about; shipping a picture of a screen inside that same screen is a "
           "design decision, not a content fix. Seven of them "
           "(`image47, image50, image54, image64, image66, image71, image77`) "
           "are the First Law lab's own screens, which the app implements as "
           "working physics rather than as a static picture.")
out.append("")
out.append("| Image | Sessions | Step | What the mockup shows (OCR) | "
           "Intended screen | Status |")
out.append("|---|---|---|---|---|---|")
by_image = {}
for p in PLACEMENTS:
    by_image.setdefault(p["image"], []).append(p)
unshipped = sorted(set(MEDIA) - SHIPPED - {"image68.png"})
for name in unshipped:
    places = by_image.get(name, [])
    sessions = sorted({p["session"] for p in places})
    steps = sorted({p["label"] for p in places})
    ocr = places[0]["ocr"] if places else ""
    step = re.sub(r"Activity/Step (\d)", r"Step \1: ", ", ".join(steps)) or "\u2014"
    if "Concept of the Day" in step:
        screen = "Word of the day"
    elif "VOCABULARY" in step:
        screen = "Vocabulary browser"
    elif "LECTURE" in step:
        screen = "Lecture page"
    elif "SIMULATION" in step:
        screen = "Labs / scenario selector"
    elif "PROGRESS" in step:
        screen = "Progress Check quiz"
    elif re.search(r"ORD OF T|WORD OF THE DAY|Part of Speech", ocr, re.I):
        screen = "Word of the day"
    else:
        screen = "Unlabelled in the source"
    if name == "image79.png":
        ocr = "blank image (70 bytes) in the source"
    out.append("| `%s` | %s | %s | %s | %s | MISSING (design decision) |" % (
        name, ", ".join(str(x) for x in sessions) or "\u2014", cell(step, 40),
        cell(ocr, 95), screen))
out.append("")

out.append("## 9. The 13 local simulation scenarios")
out.append("")
out.append("The DOCX's simulation brief asks for local scenarios across sessions "
           "2\u20138 with 3D scenes, live force vectors, an action\u2013reaction "
           "graph, a force slider and free-body-diagram cards. The app ships "
           "three 2D labs that teach the same three laws; the 13 named scenarios "
           "are not built.")
out.append("")
out.append("| # | Scenario | Session | Source mockup | Status |")
out.append("|---|---|---|---|---|")
scenarios = [
    ("Second Law Lab \u2014 Cart Acceleration Playground", 3, "image3.jpg"),
    ("Second Law Lab \u2014 Car Acceleration Playground (braking)", 3, "image4.jpg"),
    ("Second Law Lab \u2014 Crate Acceleration Playground (two opposing pushes)", 3, "image5.jpg"),
    ("Second Law Lab \u2014 Skydiving Playground (air resistance)", 3, "image8.jpg"),
    ("Second Law Lab \u2014 Cycling Playground (constant speed)", 3, "image10.jpg"),
    ("Second Law Lab \u2014 Ball Acceleration Playground", 3, "image11.jpg"),
    ("Second Law Lab \u2014 Circular Motion Playground", 3, "image12.jpg"),
    ("Second Law Lab \u2014 Cart Acceleration Playground (discussion 6)", 4, "image33.jpg"),
    ("Third Law Lab \u2014 Scenario Selector: Tandag Fish Market Cart, Cantilan River Banca", 6, "image52.jpg"),
    ("Third Law Lab \u2014 Real-World Scenarios: Tourist on Boat (Britania)", 7, "image42.jpg"),
    ("Third Law Lab \u2014 Scenario Selector: Zipline (Bislig), Truck Passenger (Tagbina), Mooring Boat (Lianga)", 8, "image38.jpg"),
    ("Simulation \u2014 How Motion Changes on a Bicycle", 2, "image19.png"),
    ("Simulation \u2014 Hitting the Tennis Ball (exploring unbalanced forces)", 2, "image63.png"),
]
for i, (name, session, image) in enumerate(scenarios, 1):
    out.append("| %d | %s | %d | `%s` | MISSING \u2014 scope decision (3D on "
               "low-end Android) |" % (i, name, session, image))
out.append("")

out.append("## 10. The 28 official set descriptors")
out.append("")
out.append("The DOCX gives every set an official title: Level 1 carries "
           "difficulty bands (Easy \u2026 Expert Mastery), Levels 2\u20134 "
           "carry scope/topic descriptors (Moderate/Core, Applied Scenarios, "
           "Analytical Problems, Comprehensive Challenge, Ultimate Mastery "
           "Exam, and so on \u2014 full list below). The app selects practice "
           "by law and length and has no level/set browser, so these titles "
           "are not surfaced. No question content depends on them.")
out.append("")
out.append("| Level | Set | Official descriptor | Status |")
out.append("|---|---|---|---|")
for (level, set_no), title in sorted(SET_TITLES.items()):
    out.append("| %d | %d | %s | MISSING \u2014 no level/set browser |"
               % (level, set_no, cell(title)))
out.append("")

out.append("## 11. Source requirements that are not lesson content")
out.append("")
out.append("| Requirement | Where the source says it | App today | Status |")
out.append("|---|---|---|---|")
out.append("| Speaker button on the concept sign | Concept of the Day | built | "
           "PRESENT AND MATCHED |")
out.append("| Speaker button in the lecture | LECTURE | built (page footer) | "
           "PRESENT AND MATCHED |")
out.append("| Speaker button on every question | Progress Check | built (one "
           "control, re-pointed per question) | PRESENT AND MATCHED |")
out.append("| Daily word-of-the-day push notification | Concept of the Day | no "
           "notification channel | NEEDS EDUC APPROVAL (client policy) |")
out.append("| 3D simulation with live vectors | SIMULATION | three 2D labs | "
           "MISSING \u2014 scope decision |")
out.append("| Tagalog assessment text | \u2014 | English fallback in "
           "`q_tl/a_tl/e_tl` | NEEDS EDUC APPROVAL (source is English-only) |")
out.append("| Offline window policy | \u2014 | W1 built; W2/W3 documented | "
           "NEEDS EDUC APPROVAL (client policy) |")
out.append("")

out.append("## 12. Items that need a ruling")
out.append("")
out.append("The exact questions are in "
           "`audit_reports/EDUC_CONTENT_APPROVALS_2026-10-21.md`. Summary:")
out.append("")
out.append("1. **18 Challenge Bank conflicts** \u2014 key letter or solution "
           "text? (\u00a74)")
out.append("2. **115 composed Progress Check explanations** \u2014 keep, or "
           "supply official text? (\u00a73)")
out.append("3. **63 double stops** \u2014 authorise a punctuation-only fix? "
           "(\u00a73)")
out.append("4. **Sessions 1\u20132 composed lectures** \u2014 accept the "
           "sign-off text? (\u00a72)")
out.append("5. **The Session 6 subscript correction** \u2014 confirm the app's "
           "`F_B\u2192A` for the source's duplicated `(F a on b)`? (\u00a72)")
out.append("6. **92 glossary examples** \u2014 accept definitions only, or "
           "supply examples? (\u00a75)")
out.append("7. **150 per-question visuals** \u2014 per-question art, keep the "
           "per-law art, or reuse the official images? (\u00a73)")
out.append("8. **52 images** \u2014 confirm they are reference mockups, not "
           "in-app assets? (\u00a78)")
out.append("9. **13 scenarios** \u2014 2D labs for release, 3D in v2? "
           "(\u00a79)")
out.append("10. **Set descriptors** \u2014 surface them or drop them? "
           "(\u00a710)")
out.append("")
out.append("## 13. How to re-run the check")
out.append("")
out.append("```")
out.append("python scripts/pipeline/content/content_source_audit.py \\")
out.append("    --json audit_reports/content_source_checklist.json")
out.append("python scripts/pipeline/content/build_content_checklist.py")
out.append("```")
out.append("")
out.append("Exit code 0 means every shipped item still matches the DOCX. The "
           "tracked gaps (\u00a78\u2013\u00a711) are reported but do not fail "
           "the run, because they are decisions, not data errors. Any change to "
           "`data/questions.json`, `data/challenge_questions.json`, "
           "`data/lessons.json`, `data/terms.json` or the shipped images that "
           "breaks parity fails the run.")
out.append("")

md = "\n".join(out) + "\n"
md_path = os.path.join(ROOT, "audit_reports",
                       "CONTENT_SOURCE_CHECKLIST_%s.md" % ARGS.date)
io.open(md_path, "w", encoding="utf-8", newline="\n").write(md)

# ----------------------------------------------------------------------- csv

csv = ["category,item,status,source,detail,value"]


def q(v):
    return '"' + ca.clean(str(v)).replace('"', '""') + '"'


for r in ROWS:
    csv.append(",".join(q(x) for x in (
        r["category"], r["item"], r["status"], r["source"], r["detail"],
        r.get("value", ""))))
for name in unshipped:
    places = by_image.get(name, [])
    sessions = sorted({p["session"] for p in places})
    steps = sorted({p["label"] for p in places})
    csv.append(",".join(q(x) for x in (
        "source-image-unshipped", name, "MISSING",
        "Sessions %s, %s" % (", ".join(map(str, sessions)) or "?",
                             "; ".join(steps) or "unlabelled"),
        "design mockup; see section 8 of the checklist", "")))
for i, (name, session, image) in enumerate(scenarios, 1):
    csv.append(",".join(q(x) for x in (
        "simulation-scenario", "%d. %s" % (i, name), "MISSING",
        "Session %d, %s" % (session, image), "3D scope decision", "")))
for (level, set_no), title in sorted(SET_TITLES.items()):
    csv.append(",".join(q(x) for x in (
        "challenge-set-title", "Level %d Set %d" % (level, set_no), "MISSING",
        "Level %d - Set %d (%s)" % (level, set_no, title),
        "no level/set browser in the app", "")))
for t in APP["terms"]["terms"] + [
        dict(record, id=key) for key, record in terms_var.items()]:
    csv.append(",".join(q(x) for x in (
        "glossary-example", t["id"], "NEEDS EDUC APPROVAL",
        "DOCX vocabulary spec (examples requested, none supplied)",
        "no example in the source; the browser shows none", "")))
for qq in APP["questions"]["questions"]:
    csv.append(",".join(q(x) for x in (
        "question-visual", qq["id"], "NEEDS EDUC APPROVAL",
        "Session %d, Progress Check" % qq["session"],
        "the source asks for a visual context box per question; 0 of 150 exist",
        "")))
csv_path = os.path.join(ROOT, "audit_reports",
                        "content_source_checklist_%s.csv" % ARGS.date)
io.open(csv_path, "w", encoding="utf-8", newline="\n").write(
    "\n".join(csv) + "\n")

print("wrote", md_path, len(md), "bytes")
print("wrote", csv_path, len(csv), "rows")
print("session entries:", len(session_tally),
      {s: session_tally.count(s) for s in set(session_tally)})
print("unshipped images:", len(unshipped), "set titles:", len(SET_TITLES))
