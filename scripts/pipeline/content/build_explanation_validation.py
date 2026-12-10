import json, csv, re, io
qs = json.load(open("data/questions.json", encoding="utf-8"))["questions"]
by = {q["id"]: q for q in qs}
rows = list(csv.DictReader(open("audit_reports/EDUC_EXPLANATIONS_REVIEW.csv", encoding="utf-8-sig")))
markers = re.compile(r"(=|\bbecause\b|\bsince\b|\bso\b|\btherefore\b|\bforce\b|\bmass\b|\bacceleration\b|\bvelocity\b|\bspeed\b|\bfriction\b|\binertia\b|\breaction\b|\bmomentum\b|\bweight\b|\bnormal\b|\btension\b|\benergy\b|\bwork\b|\bdistance\b|\btime\b|\bproportional\b|\bnet\b)", re.I)
out = []
flags = 0
for r in rows:
    q = by.get(r["question_id"], {})
    text = q.get("e_en", "")
    is_official = r["provenance"] == "OFFICIAL"
    problems = []
    if not text.strip(): problems.append("empty")
    if text.strip().lower() == str(r.get("correct_answer", "")).strip().lower(): problems.append("restates answer exactly")
    if "the correct answer is" in text.lower(): problems.append("restates answer phrase")
    if len(text.split()) < 8: problems.append("very short")
    if not markers.search(text): problems.append("no mechanism marker")
    if "[[" in text: problems.append("placeholder")
    status = "OFFICIAL SOURCE" if is_official else ("AUTOMATED PASS / PENDING EDUC" if not problems else "MANUAL REVIEW")
    if problems: flags += 1
    out.append([r["question_id"], r["session"], r["provenance"], status, "; ".join(problems), text])
with open("audit_reports/EDUC_EXPLANATION_VALIDATION.csv", "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    w.writerow(["question_id","session","provenance","validation_status","flags","explanation_en"])
    w.writerows(out)
print("rows", len(out), "flagged", flags)
for row in out:
    if row[4]: print(row[0], row[4], row[5][:120])
