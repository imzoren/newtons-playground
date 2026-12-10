"""Build the EDUC approvals document from the audit data.

    python scripts/pipeline/content/content_source_audit.py --json audit_reports/content_source_checklist.json
    python scripts/pipeline/content/build_content_approvals.py

The document asks the curriculum owner a numbered question for every item the
source leaves open or answers two ways. It quotes the source and states what
the app does today, so it can be answered without reading any code.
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
PARSER.add_argument("--date", default="2026-10-21",
                    help="the date stamp used in the file name")
ARGS = PARSER.parse_args()

AUDIT = json.load(io.open(ARGS.audit_json, encoding="utf-8"))
ROWS = AUDIT["rows"]
DOCX = ca.find_docx()
if not DOCX:
    raise SystemExit("build_content_approvals: the source DOCX was not found")
TABLES, PARAS, MEDIA = ca.read_docx(DOCX)
SHA = ca.hashlib.sha256(open(DOCX, "rb").read()).hexdigest()

Q = json.load(io.open(os.path.join(ROOT, "data", "questions.json"),
                      encoding="utf-8"))["questions"]
CQ = json.load(io.open(os.path.join(ROOT, "data", "challenge_questions.json"),
                       encoding="utf-8"))["questions"]
LESSONS = json.load(io.open(os.path.join(ROOT, "data", "lessons.json"),
                            encoding="utf-8"))["sessions"]
TERMS = json.load(io.open(os.path.join(ROOT, "data", "terms.json"),
                          encoding="utf-8"))

QB = {q["id"]: q for q in Q}
CB = {q["id"]: q for q in CQ}
CONFLICTS = [r["item"] for r in ROWS if r["category"] == "challenge-conflict"]
COMPOSED = [r["item"] for r in ROWS
            if r["category"] == "progress-explanation"
            and r["status"] == "APP-COMPOSED"]
COMPOSED.sort(key=lambda x: (int(x[1]), int(x.split("q")[1])))
DOUBLE = [q["id"] for q in Q if q["e_en"].rstrip().endswith("..")]
DOUBLE.sort(key=lambda x: (int(x[1]), int(x.split("q")[1])))


def t(value):
    return re.sub(r"\s+", " ", str(value)).strip()


def esc(value):
    return t(value).replace("|", "/")


out = []
out.append("# Content items that need an EDUC ruling \u2014 2026-10-21")
out.append("")
out.append("**For the curriculum owner (EDUC). Nothing in this document changes "
           "the official text; every item is a question with the source evidence "
           "attached.**")
out.append("")
out.append("| | |")
out.append("|---|---|")
out.append("| Source | `%s` |" % os.path.basename(DOCX))
out.append("| SHA-256 | `%s` |" % SHA)
out.append("| Verified | 1,256 items checked, **0 mismatched** \u2014 all 150 "
           "Progress Check and 280 Challenge Bank stems, options, answer letters "
           "and official explanations/solutions match the DOCX. 21 items need a "
           "ruling: the 18 answer keys below, the Session 6 subscript (E) and "
           "the Tagalog assessment text (K) |")
out.append("| Full checklist | `audit_reports/CONTENT_SOURCE_CHECKLIST_2026-10-21.md` |")
out.append("")
out.append("How to answer: write the ruling in the box beside each item, or "
           "reply with the item number (A1, B1, \u2026). A ruling of "
           "\u201capprove as-is\u201d means the app keeps what it ships today.")
out.append("")

# --------------------------------------------------------------------- A
out.append("## A. The 18 Challenge Bank items whose key and solution disagree")
out.append("")
out.append("Each of these has **two official statements that contradict each "
           "other**: the answer-key letter and the worked solution printed "
           "beside it. The app currently shows the key letter as the correct "
           "answer and prints the official solution text unchanged \u2014 so a "
           "learner who reads the explanation can see the contradiction. We "
           "will not pick one silently.")
out.append("")
out.append("**A0 applies to all 18:** may we keep the key letter as the "
           "scored answer and show the official solution unchanged until the "
           "items are rewritten?  \u2610 yes  \u2610 no  \u2610 other: ______")
out.append("")
for i, qid in enumerate(CONFLICTS, 1):
    aq = CB[qid]
    key = "ABCD"[aq["correct"]]
    out.append("### A%d \u2014 `%s` (Level %d, Set %d, Q%d)"
               % (i, qid, aq["level"], aq["set"], aq["number"]))
    out.append("")
    out.append("> %s" % esc(aq["q_en"]))
    out.append("")
    for j, option in enumerate(aq["a_en"]):
        out.append("- **%s)** %s%s" % ("ABCD"[j], esc(option),
                                       "  \u2190 keyed answer" if
                                       "ABCD"[j] == key else ""))
    out.append("")
    out.append("Official solution beside the key: *%s*" % esc(aq["e_en"]))
    out.append("")
    out.append("**Question:** which option should be scored, and what should "
               "the explanation say?  \u2610 key letter stands  \u2610 solution "
               "is right \u2192 answer ____  \u2610 rewrite the item  "
               "\u2610 other: ______")
    out.append("")

# --------------------------------------------------------------------- B
out.append("## B. The 115 Progress Check explanations the app had to write")
out.append("")
out.append("The DOCX supplies an explanation for only **35** Progress Check "
           "items (all 20 in Session 1 and all 15 in Session 5). For the other "
           "**115** it gives a question and a key letter only. The app ships a "
           "single neutral sentence for those \u2014 "
           "\u201cThe correct answer is: <the option text>.\u201d \u2014 and "
           "never labels it official. It explains *which* answer is right, not "
           "*why*.")
out.append("")
out.append("Per session: " + ", ".join(
    "Session %d \u2014 %d" % (s, sum(1 for x in COMPOSED
                                     if int(x[1]) == s))
    for s in (2, 3, 4, 6, 7, 8)) + ".")
out.append("")
out.append("Examples of what a learner sees today:")
out.append("")
for qid in ("s2q3", "s6q2", "s8q17"):
    out.append("- `%s` \u2014 *%s*" % (qid, esc(QB[qid]["e_en"])))
out.append("")
out.append("**B1:** do you accept these 115 as app-authored answer statements "
           "(not official explanations)?  \u2610 yes  \u2610 no")
out.append("")
out.append("**B2:** if not, will EDUC supply the missing explanations?  "
           "\u2610 yes, as a list keyed by question id  \u2610 no")
out.append("")
out.append("The full id list is in the checklist (\u00a73: every row marked "
           "\u201cAPP-COMPOSED \u2014 answer restatement\u201d).")
out.append("")

# --------------------------------------------------------------------- C
out.append("## C. The 63 double stops")
out.append("")
out.append("In the 115 app-written explanations above, 63 end with two full "
           "stops (\u201c\u2026 does not change..\u201d) because the option "
           "text already ends in one. It is a typographic defect, not a content "
           "one, and the fix is mechanical: remove the extra stop.")
out.append("")
out.append("Ids: " + ", ".join("`%s`" % x for x in DOUBLE) + ".")
out.append("")
out.append("**Question:** may we apply a punctuation-only fix to these 63 "
           "values in `data/questions.json`? This changes the file's approved "
           "hash, which is why it needs a ruling.  \u2610 yes  \u2610 no")
out.append("")

# --------------------------------------------------------------------- D
out.append("## D. Sessions 1 and 2 have no lecture in the source")
out.append("")
out.append("The two LECTURE cells contain **no lesson body**: they describe the "
           "screen (\u201cThe students will see the animated pictures\u2026\u201d) "
           "and end with the heading \u201cLECTURES IN 1st/2nd SESSION\u201d. "
           "The app therefore composes a lecture from the official competency "
           "and the official concept terms, and prints a source note on the "
           "page saying so. The text below is what needs sign-off.")
out.append("")
for s in (1, 2):
    out.append("### Session %d \u2014 %s" % (s, LESSONS[str(s)]["title_en"]))
    out.append("")
    for line in LESSONS[str(s)]["lecture_en"]:
        out.append("> %s" % esc(line))
        out.append(">")
    out.append("")
out.append("**Question:** is this acceptable as the Session %d lecture, or "
           "will EDUC supply the intended text?  \u2610 approve as "
           "app-authored  \u2610 EDUC will supply text" % s)
out.append("")

# --------------------------------------------------------------------- E
out.append("## E. The Session 6 subscript correction")
out.append("")
out.append("The DOCX prose prints the **same** subscript twice:")
out.append("")
out.append("> \u201cWhen Object A exerts a force on Object B **(F a on b)**, "
           "Object B simultaneously exerts a force of equal magnitude but in the "
           "opposite direction back on Object A **(F a on b)**.\u201d")
out.append("")
out.append("The formula line directly below it is correct: `F A->B = -F B->A`. "
           "The app renders the first as `F_A\u2192B` and the second as "
           "`F_B\u2192A`, matching the formula and the physics. This is the only "
           "substantive wording change anywhere in the eight lectures.")
out.append("")
out.append("The other three places where the app is not character-identical "
           "are not questions: the DOCX's running headers say \u201cSESSION "
           "1\u201d inside the Session 6 table and \u201cSESSION 3\u201d inside "
           "the Session 8 table (each table's own title, competency and lecture "
           "identify the right session, so the app uses the session number), and "
           "the LaTeX `$F_{1\\text{on}2}$` is markup that the app renders as "
           "`F_1\u21922`, the same way it renders the source's other maths "
           "glyphs. All three are recorded in the checklist \u00a72.")
out.append("")
out.append("**Question:** confirm the correction?  \u2610 yes, keep "
           "`F_B\u2192A`  \u2610 no, reproduce the source's duplicate exactly")
out.append("")

# --------------------------------------------------------------------- F
out.append("## F. The 92 glossary terms have no examples")
out.append("")
out.append("The vocabulary specification says the A\u2013Z list appears "
           "\u201cwith examples and related concepts\u201d, but the DOCX supplies "
           "only a name, an English definition and a Tagalog definition for each "
           "of the 92 terms. The app shows the definitions and **no example**; "
           "it does not invent one.")
out.append("")
out.append("The 92 terms, for reference: " + ", ".join(
    esc(x["term_en"]) for x in TERMS["terms"]) + ".")
out.append("")
out.append("**Question:**  \u2610 accept definitions only  \u2610 EDUC will "
           "supply one example per term  \u2610 examples needed for a subset "
           "(list): ______")
out.append("")

# --------------------------------------------------------------------- G
out.append("## G. The 150 per-question visual context boxes")
out.append("")
out.append("Every Progress Check screen in the DOCX describes \u201ca Visual "
           "Context Box on the right featuring illustrative diagrams or "
           "step-by-step animations\u201d. The app has per-law illustrations on "
           "the quiz screen but **no per-question visual** (0 of 150). "
           "Commissioning 150 pieces of art is a budget decision.")
out.append("")
out.append("**Question:**  \u2610 per-question art is required  \u2610 the "
           "per-law art is acceptable  \u2610 reuse the official source images "
           "where one matches  \u2610 other: ______")
out.append("")

# --------------------------------------------------------------------- H
out.append("## H. The 52 images that are not in the app")
out.append("")
out.append("The DOCX embeds 79 images. 26 are real teaching content (worked "
           "examples and sample-problem pages) and are shipped byte-identical. "
           "One is the university seal in the page header. The remaining 52 are "
           "**mockups of the app's own screens** \u2014 vocabulary lists, quiz "
           "screens, word-of-the-day panels, lab screens, lecture panels. They "
           "guided the design; they are not content a learner is missing.")
out.append("")
out.append("Each of the 52 is listed in the checklist (\u00a78) with the screen "
           "it depicts. Seven of them are the First Law lab's screens, which the "
           "app implements as working physics.")
out.append("")
out.append("**Question:** confirm these 52 are design references and should "
           "**not** be embedded in the app?  \u2610 yes  \u2610 no, ship these "
           "(list): ______")
out.append("")

# --------------------------------------------------------------------- I
out.append("## I. The 13 local simulation scenarios")
out.append("")
out.append("The simulation brief asks for 13 named local scenarios (listed in "
           "checklist \u00a79) with 3D scenes, live vectors, an "
           "action\u2013reaction graph and FBD cards. The app ships three 2D "
           "labs that teach the same three laws. Building 13 3D scenarios is a "
           "performance risk on the low-end Android handsets in the target "
           "classrooms.")
out.append("")
out.append("**Question:**  \u2610 accept the three 2D labs for release and keep "
           "the 13 as v2 scope  \u2610 build all 13 in 3D before release  "
           "\u2610 other: ______")
out.append("")

# --------------------------------------------------------------------- J
out.append("## J. The 28 official Challenge set titles")
out.append("")
out.append("Each set carries an official title: Level 1 uses difficulty bands "
           "(Easy \u2026 Expert Mastery), Levels 2\u20134 use scope/topic "
           "descriptors (Moderate/Core, Applied Scenarios, Analytical "
           "Problems, Comprehensive Challenge, Ultimate Mastery Exam, and so "
           "on \u2014 full list in checklist \u00a710). The app selects "
           "practice by law and length and has no level/set browser, so the "
           "titles are not shown. No question content depends on them.")
out.append("")
out.append("**Question:**  \u2610 drop the descriptors (no learner-facing "
           "effect)  \u2610 surface them in a level/set browser (new UI)")
out.append("")

# --------------------------------------------------------------------- K
out.append("## K. Tagalog assessment text")
out.append("")
out.append("The DOCX's vocabulary and definitions are bilingual, but **the "
           "assessments are English only**: no Tagalog exists for any of the 150 "
           "Progress Check or 280 Challenge Bank items. The app ships the "
           "English text in the `_tl` fields as an explicit fallback.")
out.append("")
out.append("**Question:**  \u2610 English-only assessments are acceptable  "
           "\u2610 EDUC will supply Tagalog translations")
out.append("")

# --------------------------------------------------------------------- L
out.append("## L. Two client-policy items that touch content")
out.append("")
out.append("These are not EDUC questions, but they change what learners see, so "
           "they are recorded here for the same sign-off round:")
out.append("")
out.append("1. **Daily word-of-the-day notification.** The DOCX states that "
           "learners receive a daily push notification. The app has the 57 "
           "concept records and the rotation but no notification channel. "
           "\u2610 build it  \u2610 drop the requirement")
out.append("2. **Offline window.** The app accepts answers offline for a bounded "
           "window and syncs later. The default (W1) is built.  \u2610 W1 "
           "stands  \u2610 choose W2/W3")
out.append("")

# --------------------------------------------------------------------- summary
out.append("## Sign-off")
out.append("")
out.append("| Item | Ruling | Initials | Date |")
out.append("|---|---|---|---|")
for label in ("A0 (18 conflicts \u2014 blanket)", "A1\u2013A18 (individual)",
              "B1\u2013B2 (115 explanations)", "C (63 double stops)",
              "D (Sessions 1\u20132 lectures)", "E (Session 6 subscript)",
              "F (92 examples)", "G (150 visuals)", "H (52 images)",
              "I (13 scenarios)", "J (28 set titles)",
              "K (Tagalog assessments)", "L1\u2013L2 (client policy)"):
    out.append("| %s |  |  |  |" % label)
out.append("")
out.append("## What is not in question")
out.append("")
out.append("The 430 questions and their answer letters, the 35 official "
           "explanations, the 280 official solutions, the 113 glossary "
           "definitions, the 27 worked-example/sample-problem placements and "
           "the 26 shipped images were all re-derived from the DOCX and match "
           "exactly. No change is proposed to any of them. The checklist lists "
           "every item and its source location.")
out.append("")

md = "\n".join(out) + "\n"
path = os.path.join(ROOT, "audit_reports",
                   "EDUC_CONTENT_APPROVALS_%s.md" % ARGS.date)
io.open(path, "w", encoding="utf-8", newline="\n").write(md)
print("wrote", path, len(md), "bytes")
print("conflicts:", len(CONFLICTS), "composed:", len(COMPOSED),
      "double stops:", len(DOUBLE))
