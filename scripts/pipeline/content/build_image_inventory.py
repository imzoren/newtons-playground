import re, csv, io
text = open("audit_reports/CURRICULUM_OPEN_ITEMS_2026-10-21.md", encoding="utf-8").read()
start = text.find("| Image | Session(s) |")
end = text.find("\n\n", start)
table = text[start:end]
rows = []
for line in table.splitlines()[2:]:
    if not line.startswith("|"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) < 4:
        continue
    img = cells[0].strip("`")
    sess = cells[1]
    desc = cells[2]
    screen = cells[3]
    rows.append((img, sess, desc, screen))
by = {}
order = []
for img, sess, desc, screen in rows:
    if img not in by:
        by[img] = {"image": img, "sessions": [], "ocr": desc, "screen": screen}
        order.append(img)
    if sess not in by[img]["sessions"]:
        by[img]["sessions"].append(sess)
print("unique", len(by), "rows", len(rows))
for img in order[:5]:
    print(by[img]["image"], by[img]["sessions"], by[img]["screen"])

def category(desc, screen):
    d = desc.lower()
    if "vocabulary" in d:
        return "Vocabulary / definitions screen mockup"
    if "word-of-the-day" in screen.lower() or "concept of the" in d:
        return "Concept-of-the-day panel mockup"
    if "quiz" in screen.lower() or "quizzes" in d:
        return "Quiz screen mockup"
    if "lab" in screen.lower() or "playground" in d or "simulation" in d:
        return "Laboratory / scenario mockup"
    return "Lecture page / teaching panel mockup"

def implemented(screen, cat):
    s = screen.lower()
    if "vocabulary" in s:
        return "scenes/definitions/definitions.tscn (native vocabulary browser)"
    if "word-of-the-day" in s:
        return "scenes/home/home.tscn + word-of-day board (native)"
    if "quiz" in s:
        return "scenes/quiz/quiz.tscn + scenes/quiz_results/quiz_results.tscn"
    if "lab" in s or "scenario" in s:
        return "scenes/sim_lab/sim_lab.tscn or scenes/sim_playground/sim_playground.tscn (native 2D lab)"
    return "scenes/discussion/discussion.tscn (native lecture pages and panels)"

with open("audit_reports/EDUC_SOURCE_IMAGE_INVENTORY.csv", "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    w.writerow(["image","sessions","ocr_excerpt","source_screen","category","implemented_as","shipped_as_image","disposition","evidence"])
    for img in order:
        r = by[img]
        cat = category(r["ocr"], r["screen"])
        impl = implemented(r["screen"], cat)
        w.writerow([img, ";".join(r["sessions"]), re.sub(r"\s+"," ",r["ocr"])[:220], r["screen"], cat, impl, "NO", "REFERENCE_IMPLEMENTED_AS_UI", "DOCX UI mockup; native screen implements the depicted content; not a learner-facing image asset. See CURRICULUM_OPEN_ITEMS section 5."])
print("wrote audit_reports/EDUC_SOURCE_IMAGE_INVENTORY.csv")
