import json, re, time, urllib.parse, urllib.request, sys, os, random

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
Q_PATH = os.path.join(ROOT, "data", "questions.json")
C_PATH = os.path.join(ROOT, "data", "challenge_questions.json")
OUT_PATH = os.path.join(ROOT, "data", "educ_overlay", "translations_tl.json")

GLOSSARY = [
 ("coefficient of static friction", "coefficient of static friction"),
 ("coefficient of kinetic friction", "coefficient of kinetic friction"),
 ("coefficient of friction", "coefficient of friction"),
 ("gravitational potential energy", "gravitational potential energy"),
 ("impulse-momentum theorem", "impulse-momentum theorem"),
 ("conservation of momentum", "conservation of momentum"),
 ("electromagnetic induction", "electromagnetic induction"),
 ("centripetal acceleration", "centripetal acceleration"),
 ("acceleration due to gravity", "acceleration due to gravity"),
 ("free-body diagram", "free-body diagram"),
 ("action-reaction pair", "action-reaction pair"),
 ("action-reaction", "action-reaction"),
 ("reaction force", "reaction force"),
 ("action force", "action force"),
 ("normal force", "normal force"),
 ("net force", "net force"),
 ("static friction", "static friction"),
 ("kinetic friction", "kinetic friction"),
 ("centripetal force", "centripetal force"),
 ("gravitational force", "gravitational force"),
 ("air resistance", "air resistance"),
 ("rolling friction", "rolling friction"),
 ("reference frame", "reference frame"),
 ("inertial frame", "inertial frame"),
 ("uniform motion", "uniform motion"),
 ("state of motion", "state of motion"),
 ("balanced forces", "balanced forces"),
 ("balanced force", "balanced force"),
 ("unbalanced forces", "unbalanced forces"),
 ("unbalanced force", "unbalanced force"),
 ("resultant force", "resultant force"),
 ("free fall", "free fall"),
 ("terminal velocity", "terminal velocity"),
 ("law of inertia", "law of inertia"),
 ("Newton's first law", "Newton's first law"),
 ("Newton's second law", "Newton's second law"),
 ("Newton's third law", "Newton's third law"),
 ("work-energy theorem", "work-energy theorem"),
 ("mechanical energy", "mechanical energy"),
 ("potential energy", "potential energy"),
 ("kinetic energy", "kinetic energy"),
 ("elastic collision", "elastic collision"),
 ("inelastic collision", "inelastic collision"),
 ("projectile motion", "projectile motion"),
 ("circular motion", "circular motion"),
 ("angular velocity", "angular velocity"),
 ("moment of inertia", "moment of inertia"),
 ("buoyant force", "buoyant force"),
 ("specific heat", "specific heat"),
 ("thermal energy", "thermal energy"),
 ("electric charge", "electric charge"),
 ("electric field", "electric field"),
 ("electric potential", "electric potential"),
 ("magnetic field", "magnetic field"),
 ("Ohm's law", "Ohm's law"),
 ("wave speed", "wave speed"),
 ("wavelength", "wavelength"),
 ("amplitude", "amplitude"),
 ("refraction", "refraction"),
 ("reflection", "reflection"),
 ("diffraction", "diffraction"),
 ("interference", "interference"),
 ("acceleration", "akselerasyon"),
 ("velocity", "velocity"),
 ("momentum", "momentum"),
 ("impulse", "impulse"),
 ("inertia", "inertia"),
 ("equilibrium", "equilibrium"),
 ("friction", "friction"),
 ("tension", "tension"),
 ("gravity", "grabidad"),
 ("weight", "timbang"),
 ("displacement", "displacement"),
 ("distance", "distansya"),
 ("magnitude", "magnitude"),
 ("direction", "direksyon"),
 ("resultant", "resultant"),
 ("component", "component"),
 ("scalar", "scalar"),
 ("vector", "vector"),
 ("mass", "masa"),
 ("force", "puwersa"),
 ("speed", "bilis"),
 ("time", "oras"),
 ("energy", "enerhiya"),
 ("work", "work"),
 ("power", "power"),
 ("density", "density"),
 ("pressure", "pressure"),
 ("volume", "volume"),
 ("temperature", "temperatura"),
 ("current", "current"),
 ("voltage", "voltage"),
 ("resistance", "resistance"),
 ("charge", "charge"),
 ("circuit", "circuit"),
 ("system", "sistema"),
 ("object", "bagay"),
 ("surface", "ibabaw"),
 ("floor", "sahig"),
 ("wall", "dingding"),
 ("table", "mesa"),
 ("crate", "kahon"),
 ("box", "kahon"),
 ("cart", "kariton"),
 ("block", "bloke"),
 ("ball", "bola"),
 ("rope", "lubid"),
 ("string", "lubid"),
 ("pulley", "pulley"),
 ("incline", "incline"),
 ("car", "kotse"),
 ("truck", "truck"),
 ("bus", "bus"),
 ("boat", "bangka"),
 ("bullet", "bala"),
 ("rocket", "rocket"),
 ("passenger", "pasahero"),
 ("driver", "drayber"),
 ("student", "estudyante"),
 ("teacher", "guro"),
 ("person", "tao"),
 ("bicycle", "bisikleta"),
 ("motorcycle", "motor"),
 ("train", "tren"),
 ("ship", "barko"),
 ("cable", "cable"),
 ("chain", "kadena"),
 ("spring", "spring"),
 ("scale", "timbangan"),
 ("sensor", "sensor"),
 ("graph", "graph"),
 ("inclined plane", "inclined plane"),
 ("Atwood machine", "Atwood machine"),
 ("FBD", "FBD"),
]
GLOSSARY.sort(key=lambda x: len(x[0]), reverse=True)
NUM_RE = re.compile(r"(?<![\w.])-?\d[\d,]*(?:\.\d+)?(?:\s*(?:m/s\^?2|m/s²|m/s|km/h|mph|kg|g|N|J|W|Pa|Hz|°C|°|%|s|m|km|cm|mm|h|min))?")

def letters(n):
    # 0 -> A, 25 -> Z, 26 -> AA, 27 -> AB ...
    out = ""
    n += 1
    while n:
        n, r = divmod(n - 1, 26)
        out = chr(65 + r) + out
    return out

def token(prefix, n):
    return "[[[%s%s]]]" % (prefix, letters(n))

def clean_source(s):
    return s.replace("\ufffd", "?")

def protect(text):
    saved = {}
    out = text
    for i, (term, replacement) in enumerate(GLOSSARY):
        pat = re.compile(r"(?<!\w)" + re.escape(term) + r"(?!\w)", re.IGNORECASE)
        tok = token("ZQG", i)
        def repl(m, tok=tok, replacement=replacement):
            saved[tok] = replacement
            return tok
        out = pat.sub(repl, out)
    nums = []
    def nrepl(m):
        tok = token("ZQN", len(nums))
        nums.append(m.group(0))
        saved[tok] = m.group(0)
        return tok
    out = NUM_RE.sub(nrepl, out)
    return out, saved

def restore(text, saved):
    out = text
    for tok, value in saved.items():
        out = out.replace(tok, value)
    return out

def tidy(s):
    s = re.sub(r"[ \t]+", " ", s)
    s = re.sub(r"\n{3,}", "\n\n", s).strip()
    if s and s[0].isalpha() and s[0].islower():
        s = s[0].upper() + s[1:]
    return s

def translate_text(text):
    q = urllib.parse.quote(text)
    url = ("https://translate.googleapis.com/translate_a/single"
           "?client=gtx&sl=en&tl=tl&dt=t&q=" + q)
    last = None
    for attempt in range(8):
        try:
            req = urllib.request.Request(url, headers={"User-Agent":"Mozilla/5.0"})
            raw = urllib.request.urlopen(req, timeout=45).read().decode("utf-8")
            data = json.loads(raw)
            return "".join(seg[0] for seg in data[0] if seg and seg[0])
        except Exception as e:
            last = e
            code = getattr(e, "code", 0)
            wait = 45 if code == 429 else 2.0 * (attempt + 1)
            time.sleep(wait + random.random())
    raise last

def translate_parts(parts):
    # Start and end markers around every part. Anything Google moves across a
    # boundary is outside the markers and is discarded, so one sentence cannot
    # leak an article into its neighbour.
    chunks = []
    for i, part in enumerate(parts):
        chunks.append(token("ZQP", i) + " " + part + " " + token("ZQE", i))
    joined = "\n".join(chunks)
    protected, saved = protect(joined)
    translated = translate_text(protected)
    out = []
    for i in range(len(parts)):
        start = token("ZQP", i)
        end = token("ZQE", i)
        if start not in translated or end not in translated:
            return None
        after = translated.split(start, 1)[1]
        chunk = after.split(end, 1)[0]
        out.append(tidy(restore(chunk, saved)))
    return out

def translate_one_part(part):
    protected, saved = protect(clean_source(part))
    return tidy(restore(translate_text(protected), saved))

def validate(src, dst):
    if not dst or not str(dst).strip():
        return "empty"
    s_nums = re.findall(r"-?\d[\d,]*(?:\.\d+)?", src)
    d_nums = re.findall(r"-?\d[\d,]*(?:\.\d+)?", dst)
    if s_nums != d_nums:
        return "numbers"
    if src.count("=") != dst.count("="):
        return "equals"
    if "[[[" in dst or "]]]" in dst:
        return "placeholder"
    return ""

def main():
    limit = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    force = "--force" in sys.argv
    qs = json.load(open(Q_PATH, encoding="utf-8"))["questions"]
    cs = json.load(open(C_PATH, encoding="utf-8"))["questions"]
    items = qs + cs
    if limit:
        items = items[:limit]
    existing = {}
    if os.path.exists(OUT_PATH) and not force:
        try:
            existing = json.load(open(OUT_PATH, encoding="utf-8")).get("items", {})
        except Exception:
            existing = {}
    out = {} if force else dict(existing)
    failures = []
    for n, item in enumerate(items, 1):
        qid = item["id"]
        if not force and qid in out and out[qid].get("q_tl") and out[qid].get("e_tl") and out[qid].get("a_tl"):
            continue
        parts = [clean_source(item.get("q_en",""))] + [clean_source(x) for x in item.get("a_en",[])] + [clean_source(item.get("e_en",""))]
        try:
            translated = translate_parts(parts)
            mode = "batch"
        except Exception as e:
            translated = None
            mode = "request-fail"
        if translated is None:
            try:
                translated = []
                for p in parts:
                    translated.append(translate_one_part(p))
                    time.sleep(0.25)
                mode = "per-part"
            except Exception as e:
                failures.append((qid, "request: %s" % e)); print("FAIL", qid, e, flush=True); continue
        q_tl = translated[0]
        a_tl = translated[1:1+len(item.get("a_en",[]))]
        e_tl = translated[-1]
        errs = []
        for idx, (s, d) in enumerate([(item.get("q_en",""), q_tl), (item.get("e_en",""), e_tl)]):
            err = validate(s, d)
            if err: errs.append(("q" if idx == 0 else "e") + ":" + err)
        for i, (s, d) in enumerate(zip(item.get("a_en",[]), a_tl)):
            err = validate(s, d)
            if err: errs.append("a%d:%s" % (i, err))
        # A validation flag is kept visible. The item is still useful, but the
        # reviewer can see exactly which field needs a human pass.
        out[qid] = {
            "q_tl": q_tl, "a_tl": a_tl, "e_tl": e_tl,
            "method": "machine-assisted (Google Translate endpoint) with protected physics glossary; PENDING HUMAN/EDUC REVIEW",
            "review_status": "PENDING HUMAN/EDUC REVIEW",
            "validation": "PASS" if not errs else "FLAGGED: " + "; ".join(errs),
        }
        if errs:
            failures.append((qid, "; ".join(errs)))
            print("VALIDATION", qid, errs, flush=True)
        if n % 5 == 0:
            with open(OUT_PATH, "w", encoding="utf-8", newline="\n") as f:
                json.dump({"_note":"Proposed Tagalog translations for the 430 assessment items. Generated from the approved English text with a protected physics glossary; NOT official Educ translations. PENDING HUMAN/EDUC REVIEW.","items":out}, f, ensure_ascii=False, indent=2)
            print("progress", n, "covered", len(out), "failures", len(failures), flush=True)
        time.sleep(0.6)
    with open(OUT_PATH, "w", encoding="utf-8", newline="\n") as f:
        json.dump({"_note":"Proposed Tagalog translations for the 430 assessment items. Generated from the approved English text with a protected physics glossary; NOT official Educ translations. PENDING HUMAN/EDUC REVIEW.","items":out}, f, ensure_ascii=False, indent=2)
    print("wrote", len(out), "items; failures", len(failures), flush=True)
    for x in failures[:30]:
        print("  ", x, flush=True)

if __name__ == "__main__":
    main()
