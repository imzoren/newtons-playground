import json, csv, os, hashlib
root = os.getcwd()
lessons = json.load(open("data/lessons.json", encoding="utf-8"))["sessions"]
rows = []
for k in sorted(lessons, key=int):
    for e in lessons[k].get("source_images", []):
        path = os.path.join(root, e["file"].replace("res://", "").replace("/", os.sep))
        data = open(path, "rb").read()
        rows.append([k, e.get("source_image", ""), e.get("kind", ""), e.get("index", ""), e.get("total", ""), len(data), hashlib.sha256(data).hexdigest(), "SHIPPED_IN_LESSON"])
with open("audit_reports/EDUC_SOURCE_IMAGE_SHIPPED.csv", "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f)
    w.writerow(["session","source_image","kind","index","total","bytes","sha256","disposition"])
    w.writerows(rows)
print("wrote", len(rows))
