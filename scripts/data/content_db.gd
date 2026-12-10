class_name ContentDB
extends RefCounted

## =========================================================================
## EDUC REVIEW OVERLAY
## =========================================================================
##
## The five approved curriculum files (`questions.json`,
## `challenge_questions.json`, `lessons.json`, `terms.json`,
## `source_manifest.json`) are protected: their bytes are part of the approved
## package and are never rewritten by the app. Everything this pass adds -
## reviewed answer keys, Tagalog assessment text, proposed vocabulary examples
## and app-proposed teaching points - lives in `data/educ_overlay/` and is
## merged here at load time.
##
## That separation is deliberate. The source audit still reads the raw files and
## still sees the official key, while the learner sees the reviewed key with a
## visible correction notice. Nothing is silently rewritten, and every overlay
## entry can be traced back to its review artifact.
const EDUC_OVERLAY_DIR := "res://data/educ_overlay/"
static var _educ_overlay_loaded := false
static var _educ_translations: Dictionary = {}
static var _educ_corrections: Dictionary = {}
static var _educ_examples: Dictionary = {}
static var _educ_teaching: Dictionary = {}
static var _educ_lecture_images: Dictionary = {}
static var _educ_explanation_provenance: Dictionary = {}

static func _overlay_json(file_name: String) -> Dictionary:
	var path := EDUC_OVERLAY_DIR + file_name
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if typeof(parsed) == TYPE_DICTIONARY else {}

static func _load_educ_overlay() -> void:
	if _educ_overlay_loaded:
		return
	_educ_overlay_loaded = true
	_educ_translations = _overlay_json("translations_tl.json").get("items", {})
	_educ_corrections = _overlay_json("corrections.json").get("items", {})
	_educ_examples = _overlay_json("examples.json").get("terms", {})
	_educ_teaching = _overlay_json("teaching_points.json").get("scenarios", {})
	_educ_lecture_images = _overlay_json("lecture_images.json").get("sessions", {})
	_educ_explanation_provenance = _overlay_json("explanation_provenance.json").get("items", {})

## Applies the review overlay to one raw question without mutating it.
##
## `official_correct` is always retained, so a caller can show exactly what the
## source said while scoring the reviewed key. An `under_review` item keeps its
## official key and options; the quiz refuses to score it rather than teaching a
## disputed answer.
static func _apply_question_overlay(raw: Dictionary) -> Dictionary:
	var q: Dictionary = raw.duplicate(true)
	var id := str(q.get("id", ""))
	var tr: Dictionary = _educ_translations.get(id, {})
	if not tr.is_empty():
		if tr.has("q_tl"):
			q["q_tl"] = str(tr["q_tl"])
		if tr.has("a_tl"):
			var a_tl: Variant = tr["a_tl"]
			var a_en: Variant = q.get("a_en", [])
			if a_tl is Array and a_en is Array and (a_tl as Array).size() == (a_en as Array).size():
				q["a_tl"] = a_tl
		if tr.has("e_tl"):
			q["e_tl"] = str(tr["e_tl"])
	var c: Dictionary = _educ_corrections.get(id, {})
	if not c.is_empty():
		q["official_correct"] = int(q.get("correct", 0))
		if c.has("correct"):
			q["correct"] = int(c["correct"])
		q["answer_status"] = str(c.get("status", "corrected"))
		q["under_review"] = bool(c.get("under_review", false))
		q["answer_note_en"] = str(c.get("note_en", ""))
		q["answer_note_tl"] = str(c.get("note_tl", ""))
		if c.has("explanation_en"):
			q["e_en"] = str(c["explanation_en"])
		if c.has("explanation_tl"):
			q["e_tl"] = str(c["explanation_tl"])
	# The explanation's provenance is a separate overlay so the protected
	# question files stay untouched and a reviewer can audit the label without
	# reading the quiz engine. It is carried on every resolved question and
	# rendered by the feedback modal; no explanation is presented as official
	# source text unless its status is "official".
	var p: Dictionary = _educ_explanation_provenance.get(id, {})
	if not p.is_empty():
		q["explanation_provenance"] = str(p.get("provenance", ""))
		q["explanation_status"] = str(p.get("status", ""))
	return q

## The reviewed example for one term, or "" when none is proposed.
static func term_example(term_id: String, lang: String) -> String:
	_load_educ_overlay()
	var e: Dictionary = _educ_examples.get(term_id, {})
	return str(e.get("example_" + lang, e.get("example_en", "")))

static func term_example_status(term_id: String) -> String:
	_load_educ_overlay()
	var e: Dictionary = _educ_examples.get(term_id, {})
	return str(e.get("status", ""))

## The guided-observation teaching point for one scenario, in the requested
## language, presented as ordinary learning content.
static func teaching_point_for_scenario(scenario_id: String, lang: String) -> String:
	_load_educ_overlay()
	var t: Dictionary = _educ_teaching.get(scenario_id, {})
	return str(t.get("text_" + lang, t.get("text_en", "")))

static func teaching_point_status() -> String:
	return str(_overlay_json("teaching_points.json").get("status", ""))

## Lesson body text lives in the localization system so it is never
## hard-coded in a scene script. Keys: law_<id>_concept / _example / _tagalog
static func law_text(law_id: String, field: String) -> String:
	return Localization.t("law_%s_%s" % [law_id, field])

## Localised law name, e.g. "INERTIA" / "INERSIYA".
static func law_title(law: Dictionary) -> String:
	return Localization.t("law_%s_title" % str(law.get("id", "")))

## Localised law strapline, e.g. "Newton's First Law".
static func law_subtitle(law: Dictionary) -> String:
	return Localization.t("law_%s_subtitle" % str(law.get("id", "")))

static func concept_text(field: String) -> String:
	return Localization.t("concept_" + field)

static func word_text(word: Dictionary, field: String) -> String:
	return Localization.t("word_%s_%s" % [str(word.get("id", "")), field])

static func glossary_text(entry: Dictionary, field: String) -> String:
	return Localization.t("glossary_%s_%s" % [str(entry.get("id", "")), field])

static func discussion_text(item: Dictionary, field: String) -> String:
	var lesson: Dictionary = lesson_for_session(int(item.get("session", 0)))
	if not lesson.is_empty():
		return _lesson_text(lesson, field)
	return Localization.t("disc_%s_%s" % [str(item.get("id", "")), field])

# ------------------------------------------------------------------- lessons
## The eight official session lessons, parsed once from `data/lessons.json`.
##
## The source document supplies the competency, objectives, concept terms,
## lecture, simulation brief and summary for every session. Keeping them in a
## data file means the lecture screen is a renderer, not a second copy of the
## curriculum.
const LESSONS_PATH := "res://data/lessons.json"
static var _lessons: Dictionary = {}
static var _lessons_loaded: bool = false

static func _load_lessons() -> void:
	if _lessons_loaded:
		return
	_lessons_loaded = true
	_lessons = {}
	if not FileAccess.file_exists(LESSONS_PATH):
		return
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(LESSONS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var sessions: Variant = (parsed as Dictionary).get("sessions", {})
	if typeof(sessions) == TYPE_DICTIONARY:
		_lessons = sessions as Dictionary

static func lessons() -> Dictionary:
	_load_lessons()
	return _lessons

static func lesson_for_session(session_no: int) -> Dictionary:
	_load_lessons()
	var raw: Variant = _lessons.get(str(session_no), {})
	return raw as Dictionary if typeof(raw) == TYPE_DICTIONARY else {}

static func _lesson_array(lesson: Dictionary, field: String) -> Array:
	var lang: String = Localization.current_language
	var raw: Variant = lesson.get("%s_%s" % [field, lang], lesson.get(field + "_en", []))
	if typeof(raw) == TYPE_ARRAY:
		return raw as Array
	# Sessions 6-8 carry their simulation brief as one verbatim string rather
	# than a list of lines; a single paragraph is a one-line array here.
	if typeof(raw) == TYPE_STRING and not str(raw).is_empty():
		return [str(raw)]
	return []

static func _lesson_string(lesson: Dictionary, field: String) -> String:
	var lang: String = Localization.current_language
	var raw: Variant = lesson.get("%s_%s" % [field, lang], lesson.get(field + "_en", ""))
	return str(raw) if raw != null else ""

## The lecture page's body. `given` is composed from the official objectives and
## the session's concept-term names; `substitution` is the official lecture.
static func _lesson_text(lesson: Dictionary, field: String) -> String:
	match field:
		"title":
			return _lesson_string(lesson, "title")
		"problem":
			return _lesson_string(lesson, "competency")
		"given":
			var lines: Array = _lesson_array(lesson, "objectives").duplicate()
			var names: Array = []
			for id in (lesson.get("concept_terms", []) as Array):
				var t: Dictionary = term_by_id(str(id))
				if not t.is_empty():
					names.append("%s / %s" % [t.get("term_en", ""), t.get("term_tl", "")])
			if not names.is_empty():
				lines.append("Key terms: " + ", ".join(names))
			return "\n".join(lines)
		"formula":
			return "\n".join(_lesson_array(lesson, "formula"))
		"substitution":
			return "\n".join(_lesson_array(lesson, "lecture"))
		"answer":
			return _lesson_string(lesson, "summary")
		"solution":
			return "\n".join(_lesson_array(lesson, "simulation"))
		"pair":
			return "\n".join(_lesson_array(lesson, "pair"))
		"principle":
			return "\n".join(_lesson_array(lesson, "principle"))
	return ""


## The source's own worked-example and sample-problem images for a session.
##
## Authoritative lecture materials for the Lecture viewer.
##
## Sessions 1-5: original lecture images extracted from the authoritative EDUC
## DOCX files (data/educ_overlay/lecture_images.json). Source-only, in
## document order.
## Sessions 6-8: complete original EDUC PPT slide decks (lessons.json
## ppt_slides), in original slide sequence.
##
## This is the ONLY source the Lecture presentation should use. It does not
## include synthesized text, generated diagrams, or unrelated app content.
static func lecture_materials_for_session(session_no: int) -> Array:
	_load_educ_overlay()
	var key := str(session_no)
	# S6-8: complete original PPT slide decks.
	if session_no >= 6 and session_no <= 8:
		var lesson: Dictionary = lesson_for_session(session_no)
		var slides: Variant = lesson.get("ppt_slides", [])
		var out: Array = []
		if slides is Array:
			for i in (slides as Array).size():
				var s: Variant = (slides as Array)[i]
				if not (s is Dictionary):
					continue
				var sd: Dictionary = s
				out.append({
					"type": "visual",
					"file": str(sd.get("file", "")),
					"kind": "ppt_slide",
					"index": i + 1,
					"total": (slides as Array).size(),
					"source_doc": str(sd.get("source", "EDUC PPT")),
					"slide": int(sd.get("slide", i + 1)),
				})
		return out
	# S1-5: authoritative DOCX lecture images.
	var extra: Dictionary = _educ_lecture_images.get(key, {})
	# New format: {items:[...]}
	var items: Variant = extra.get("items", null)
	if items is Array:
		var out_items: Array = []
		for it in (items as Array):
			if not (it is Dictionary):
				continue
			var d: Dictionary = (it as Dictionary).duplicate()
			if not d.has("type"):
				d["type"] = "visual"
			out_items.append(d)
		return out_items
	# Legacy format fallback: before/after
	var before: Variant = extra.get("before", [])
	var after: Variant = extra.get("after", [])
	var legacy: Array = []
	if before is Array:
		legacy.append_array(before as Array)
	var lesson2: Dictionary = lesson_for_session(session_no)
	var raw: Variant = lesson2.get("source_images", [])
	if raw is Array:
		legacy.append_array(raw as Array)
	if after is Array:
		legacy.append_array(after as Array)
	return legacy

## Legacy/source-image placements (worked examples, sample problems, lecture
## panels). Kept for compatibility with existing verification and content
## tooling. The Lecture viewer must use lecture_materials_for_session().
static func source_images_for_session(session_no: int) -> Array:
	var lesson: Dictionary = lesson_for_session(session_no)
	if lesson.is_empty():
		return []
	_load_educ_overlay()
	var raw: Variant = lesson.get("source_images", [])
	var out: Array = (raw as Array).duplicate() if raw is Array else []
	var extra: Dictionary = _educ_lecture_images.get(str(session_no), {})
	# New lecture-only format does not contribute to legacy source_images;
	# only the legacy before/after keys do.
	var before: Variant = extra.get("before", [])
	var after: Variant = extra.get("after", [])
	if before is Array:
		out = (before as Array) + out
	if after is Array:
		out = out + (after as Array)
	return out

## Whether a session's lecture body was written by this app rather than taken
## from the source.
##
## The source has no lecture body for Sessions 1 and 2, so theirs is composed
## from the official competency and the official concept-of-the-day
## definitions. The lecture page says so on the page itself.
## The session's OWN teaching content, in the active language.
##
## `key_points` is the document's "Key Concepts to Emphasish" and `principle`
## is its one-line statement of the law. Both are APPROVED source content:
## they ship in `data/lessons.json` and the content audit matches them
## against the document. A laboratory that needs to say what the learner is
## meant to take away must say THIS, not something written to sound like it.
static func _lesson_lines(lesson: Dictionary, field: String) -> Array:
	var lang: String = Localization.current_language
	var raw: Variant = lesson.get("%s_%s" % [field, lang], lesson.get(field + "_en"))
	if raw is Array:
		return raw as Array
	if raw is String:
		return [raw] as Array
	return []

## The session's "Key Concepts to Emphasish", one string per concept.
static func lesson_key_points(session_no: int) -> Array:
	var lesson: Dictionary = lesson_for_session(session_no)
	if lesson.is_empty():
		return []
	return _lesson_lines(lesson, "key_points")

## The session's own formula lines, in the active language.
##
## Approved source content: the document's own statement of the relationship
## the session teaches. The laboratories print these rather than a formula
## written for the laboratory.
static func lesson_formula(session_no: int) -> Array:
	var lesson: Dictionary = lesson_for_session(session_no)
	if lesson.is_empty():
		return []
	return _lesson_lines(lesson, "formula")

## The session's one-line principle.
static func lesson_principle(session_no: int) -> String:
	var lesson: Dictionary = lesson_for_session(session_no)
	if lesson.is_empty():
		return ""
	var lines: Array = _lesson_lines(lesson, "principle")
	return "\n".join(PackedStringArray(lines))

## The session's statement of the force pair.
static func lesson_pair(session_no: int) -> String:
	var lesson: Dictionary = lesson_for_session(session_no)
	if lesson.is_empty():
		return ""
	var lines: Array = _lesson_lines(lesson, "pair")
	return "\n".join(PackedStringArray(lines))

static func lesson_is_synthesized(session_no: int) -> bool:
	var lesson: Dictionary = lesson_for_session(session_no)
	if lesson.is_empty():
		return false
	return bool(lesson.get("lecture_synthesized", false))


## One labelled equation shown on a Discussion page, e.g. "a = F / m".
static func equation(step: int) -> String:
	return Localization.t("disc_equation_%d" % step)

## One substitution line, e.g. "a = 50 N / 10 kg".
static func substitution(step: int) -> String:
	return Localization.t("disc_substitution_%d" % step)

static func badge_title(badge: Dictionary) -> String:
	return Localization.t("badge_%s_title" % str(badge.get("id", "")))

static func badge_desc(badge: Dictionary) -> String:
	return Localization.t("badge_%s_desc" % str(badge.get("id", "")))

## EIGHT law-specific sessions: the First Law owns two, the Second and Third own
## three each. All eight are supplied by the official document:
##
##   `data/questions.json` holds the eight session Progress Checks - 161 questions
##   in total (20/20/20/20/21/20/20/20), each with an answer key. The separate
##   280-question four-level Challenge Bank lives in
##   `data/challenge_questions.json` and is practice-only.
##
## `session_has_content()` is still the single place that answers "does this
## session have an assessment?", so a future content file that omits a session is
## a data change and not a code change.
const SESSIONS := [
	{"id": 1, "law": "first", "title": "session_1", "topic": "session_1_topic"},
	{"id": 2, "law": "first", "title": "session_2", "topic": "session_2_topic"},
	{"id": 3, "law": "second", "title": "session_3", "topic": "session_3_topic"},
	{"id": 4, "law": "second", "title": "session_4", "topic": "session_4_topic"},
	{"id": 5, "law": "second", "title": "session_5", "topic": "session_5_topic"},
	{"id": 6, "law": "third", "title": "session_6", "topic": "session_6_topic"},
	{"id": 7, "law": "third", "title": "session_7", "topic": "session_7_topic"},
	{"id": 8, "law": "third", "title": "session_8", "topic": "session_8_topic"},
]

## The session ids a law owns, in order.
static func sessions_for_law(law_id: String) -> Array:
	var out: Array = []
	for s in SESSIONS:
		if str(s["law"]) == law_id:
			out.append(int(s["id"]))
	return out

static func session_by_id(id: int) -> Dictionary:
	for s in SESSIONS:
		if int(s["id"]) == id:
			return s
	return SESSIONS[0]

## Clamps `session_no` to one this law actually owns, falling back to the law's
## first session. A session from the wrong law would show the wrong terms and the
## wrong quiz, so this is a guard rather than a convenience.
static func resolve_session(law_id: String, session_no: int) -> int:
	var owned: Array = sessions_for_law(law_id)
	if owned.is_empty():
		return 1
	return session_no if owned.has(session_no) else int(owned[0])

static func session_title(session_no: int) -> String:
	var lesson: Dictionary = lesson_for_session(session_no)
	if not lesson.is_empty():
		return _lesson_string(lesson, "title")
	var s: Dictionary = session_by_id(session_no)
	return Localization.t(str(s.get("title", "session_1")))

## Whether a session has verified assessment content behind it.
##
## All eight official sessions return true. The check remains because a future
## data file may omit a session, and a session with no assessment must never
## gate the law behind it.
static func session_has_content(session_no: int) -> bool:
	return question_count_for_session(session_no) > 0

## The sessions of a law that actually carry questions, in order.
##
## Used by the session-select screen so the cards offered are the cards that can
## actually be played.
static func playable_sessions_for_law(law_id: String) -> Array:
	return required_sessions_for_law(law_id)

## The sessions of a law that actually carry questions, in order.
##
## This is the canonical name, and it is what every PROGRESSION check uses, because
## "required" is the question the progression is asking. With the official content
## that is 2 sessions for the First Law and 3 each for the Second and Third.
##
## A session with no assessment cannot be required to be completed - gating a law
## on one would deadlock the progression forever, since the quiz refuses to open an
## empty assessment.
static func required_sessions_for_law(law_id: String) -> Array:
	var out: Array = []
	for s in sessions_for_law(law_id):
		if session_has_content(int(s)):
			out.append(int(s))
	return out

static func session_topic(session_no: int) -> String:
	var lesson: Dictionary = lesson_for_session(session_no)
	if not lesson.is_empty():
		return _lesson_string(lesson, "competency")
	var s: Dictionary = session_by_id(session_no)
	return Localization.t(str(s.get("topic", "session_1_topic")))

# --------------------------------------------------------------------- terms

const TERMS_PATH := "res://data/terms.json"

## The official glossary - 92 unique terms, one record per unique official
## name - loaded once from the bundled data file.
##
## A name the source defines more than once keeps EVERY official meaning:
## the extra ones live in `term_variants` and are listed with the session or
## the shared vocabulary list they came from. Merging them away would lose
## a curriculum sentence, so nothing is merged.
##
## Content lives in data rather than in the localisation dictionaries because it
## is curriculum, not chrome: every term has an English and Tagalog name,
## definition and optional unit, and mixing that into the UI string table is how
## `glossary_<id>_tl` came to be missing from BOTH languages and rendered as a raw
## key on screen.
static var _terms: Array = []
## The `session_terms` map, parsed once alongside the term list.
##
## `terms_for_session()` used to re-open `terms.json` and re-parse the WHOLE file
## on every call, purely to read one key out of it, and then walked the cached
## term list separately. It is called once per term as the Vocabulary screen
## pages, so a learner flicking through the glossary re-read the file over and
## over. The map lives in the same file as the terms, so it is read and cached
## with them.
static var _session_terms: Dictionary = {}
static var _session_terms_loaded: bool = false
## The official meanings that share a name with another record, keyed by their
## own id. Loaded with the term list.
static var _term_variants: Dictionary = {}
static var _term_variants_loaded: bool = false

static func terms() -> Array:
	if _terms.is_empty():
		_terms = _load_terms()
	return _terms

static func _load_terms() -> Array:
	_load_session_terms()
	if not FileAccess.file_exists(TERMS_PATH):
		return []
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(TERMS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return []
	var list: Variant = (parsed as Dictionary).get("terms", [])
	return list if list is Array else []

## The session -> term-id map, parsed at most once per process.
static func _load_session_terms() -> void:
	if _session_terms_loaded:
		return
	_session_terms_loaded = true
	_session_terms = {}
	if not FileAccess.file_exists(TERMS_PATH):
		return
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(TERMS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var map: Variant = (parsed as Dictionary).get("session_terms", {})
	if typeof(map) == TYPE_DICTIONARY:
		_session_terms = map as Dictionary

## The extra official meanings, parsed at most once per process.
static func _load_term_variants() -> void:
	if _term_variants_loaded:
		return
	_term_variants_loaded = true
	_term_variants = {}
	if not FileAccess.file_exists(TERMS_PATH):
		return
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(TERMS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var map: Variant = (parsed as Dictionary).get("term_variants", {})
	if typeof(map) == TYPE_DICTIONARY:
		_term_variants = map as Dictionary
		# Each variant knows its own id, so a consumer never has to guess which
		# key a meaning came from.
		for key in _term_variants.keys():
			var v: Dictionary = _term_variants[key]
			if not v.has("id"):
				v["id"] = str(key)

## Every official meaning, keyed by its own id.
##
## A name the source defines twice has one glossary record plus one variant
## entry per extra official meaning. The variant carries the session (or the
## shared vocabulary list) it belongs to, so the screen can say WHICH
## official meaning it is showing.
static func term_variants() -> Dictionary:
	_load_term_variants()
	return _term_variants

## The extra official meanings of one name, in source order.
static func term_variants_for(term_id: String) -> Array:
	_load_term_variants()
	var out: Array = []
	for key in _term_variants.keys():
		var v: Dictionary = _term_variants[key]
		if str(v.get("record", "")) == term_id:
			out.append(v)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("id", "")) < str(b.get("id", "")))
	return out

## One official meaning by its own id, or an empty dictionary.
static func term_variant_by_id(id: String) -> Dictionary:
	_load_term_variants()
	var v: Variant = _term_variants.get(id, null)
	return v as Dictionary if typeof(v) == TYPE_DICTIONARY else {}

## The glossary record a name belongs to.
##
## A session's key-term list points at that session's OWN official concept
## record, and eight of those records are variants of an earlier record with
## the same name - `s2_equilibrium` is the Session 2 meaning of a word the
## Session 1 record already carries. So a lookup has to fall back to the
## variant table and return the record the meaning belongs to.
##
## This is the GROUPING answer: the record owns the name for the A-Z list,
## the favourite star and the "other official meanings" block. To show what a
## session actually teaches, use `term_for_session()`.
static func term_by_id(id: String) -> Dictionary:
	for t in terms():
		if str(t.get("id", "")) == id:
			return t
	_load_term_variants()
	var v: Variant = _term_variants.get(id, null)
	if typeof(v) == TYPE_DICTIONARY:
		var owner: String = str((v as Dictionary).get("record", ""))
		for t in terms():
			if str(t.get("id", "")) == owner:
				return t
	return {}

## One session term, resolved to the meaning THAT session teaches.
##
## Eight session ids are variants of an earlier record with the same name. The
## record's name is shared, but its definition is the earlier session's; the
## session table defines the word again in its own words. Returning the bare
## record here made Session 2 print Session 1's "Equilibrium" sentence, and the
## same for seven other official meanings.
##
## So the record is copied and the variant's own definitions are overlaid.
## `meaning_id` keeps the session meaning's own id, which lets the glossary
## label it and list the record's original meaning beside it. The record's `id`
## is deliberately unchanged: favourites, grouping and related chips belong to
## the WORD, not to one session's meaning.
static func term_for_session(term_id: String) -> Dictionary:
	var record: Dictionary = term_by_id(term_id)
	if record.is_empty():
		return {}
	var variant: Dictionary = term_variant_by_id(term_id)
	if variant.is_empty():
		return record
	var out: Dictionary = record.duplicate(true)
	out["meaning_id"] = term_id
	for field in ["term_en", "term_tl", "definition_en", "definition_tl"]:
		if variant.has(field):
			out[field] = variant[field]
	return out

## The terms one session opens, in the module's order, each resolved to the
## meaning this session teaches. Session 6 is the integration session, so it
## opens on the whole list.
static func terms_for_session(session_no: int) -> Array:
	_load_session_terms()
	var ids: Variant = _session_terms.get(str(session_no), [])
	if not (ids is Array):
		return []
	var out: Array = []
	for id in (ids as Array):
		var t: Dictionary = term_for_session(str(id))
		if not t.is_empty():
			out.append(t)
	return out

## One term, resolved for the active language, as the fields the screen renders.
## `lang` is "en" or "tl"; an empty string means the current language.
static func term_fields(t: Dictionary, lang: String = "") -> Dictionary:
	var l: String = lang
	if l.is_empty():
		l = Localization.current_language
	if l != Localization.LANG_EN and l != Localization.LANG_TL:
		l = Localization.LANG_EN
	return {
		"term": str(t.get("term_" + l, t.get("term_en", ""))),
		"definition": str(t.get("definition_" + l, t.get("definition_en", ""))),
		"unit": str(t.get("unit_" + l, t.get("unit_en", ""))),
	}

# ----------------------------------------------------------------- vocabulary
## The vocabulary browser, and what it can and cannot do with the data it has.
##
## `data/terms.json` carries the official glossary: an English and Tagalog name,
## a definition in both languages, and an optional unit of measurement. It
## carries NOTHING ELSE - no example, no category field, no "related terms" list.
## That is the boundary of what this browser can honestly offer, and the helpers
## below are where the missing pieces are made explicit rather than invented.

## Terms matching a query, on either language's name.
##
## Matched case-insensitively across the term AND its Tagalog name, because a
## learner searching "puwersa" is looking for Force and should find it.
static func search_terms(query: String) -> Array:
	var q: String = query.strip_edges().to_lower()
	var out: Array = []
	for t in terms():
		var en: String = str(t.get("term_en", "")).to_lower()
		var tl: String = str(t.get("term_tl", "")).to_lower()
		if q.is_empty() or q in en or q in tl:
			out.append(t)
	return out

## The sessions a term appears in, in module order.
##
## THE ONLY "grouping" the approved data supports. `terms.json` has no category
## field, so Categories is built from the session map - which is real module
## structure rather than an invention - and the screen says so.
##
## A record and the official meanings that share its name are the same WORD,
## so they are the same term for grouping purposes: the word "Equilibrium"
## belongs to Sessions 1, 2 and 6, and the chips for it are drawn from the
## record's own session.
static func sessions_for_term(term_id: String) -> Array:
	var out: Array = []
	for s in sessions_for_term_ids(term_id):
		var n := int(s)
		if not out.has(n):
			out.append(n)
	return out

## The other terms sharing a session with `term_id`.
##
## Used for the "Related" chips. This is a real relationship from the module's
## own session map - terms taught together are taught together - and NOT a
## hand-authored "see also" list, because the data has none.
##
## The chips are drawn from the record's OWN session. The old rule was "any
## session the word appears in", which mixed a word's sessions together: the
## Session 1 word "Inertia" also appears in Session 4, so the Inertia card
## listed Session 4's friction and momentum alongside Session 1's own terms.
## A word's own session is the group it was taught in.
static func related_terms(term_id: String) -> Array:
	var out: Array = []
	var record: Dictionary = term_by_id(term_id)
	if record.is_empty():
		return out
	var mine: int = int(record.get("session", 0))
	if mine <= 0:
		return out
	for t in terms():
		var id := str(t.get("id", ""))
		if id == str(record.get("id", "")) or id.is_empty():
			continue
		if int(t.get("session", 0)) == mine:
			out.append(t)
	return out

## The sessions a term appears in, in module order.
##
## A record and the official meanings that share its name are the same word, so
## a session that lists a variant id also counts as a session for the record
## that owns it.
static func sessions_for_term_ids(term_id: String) -> Array:
	var out: Array = []
	# The id may be a variant id: resolve it to the record it belongs to.
	var owner := term_id
	var v: Dictionary = term_variant_by_id(term_id)
	if not v.is_empty():
		owner = str(v.get("record", term_id))
	for key in _session_terms_keys():
		var ids: Array = _session_term_ids(key)
		if term_id in ids or owner in ids:
			out.append(str(key))
	return out

static func _session_terms_keys() -> Array:
	_load_session_terms()
	var out: Array = []
	for k in _session_terms.keys():
		out.append(str(k))
	return out

static func _session_term_ids(key: String) -> Array:
	_load_session_terms()
	var raw: Variant = _session_terms.get(key, [])
	return raw as Array if raw is Array else []

## Every term, in the module's own order.
static func all_terms_in_order() -> Array:
	return terms()

## True when a term has a worked example. None do: the module's term list gives
## name, definition and unit, and the browser shows that it has nothing rather
## than padding the screen.
static func term_has_examples(_term_id: String) -> bool:
	return false

# ----------------------------------------------------------------- questions

const QUESTIONS_PATH := "res://data/questions.json"

## The 150 official Progress Check questions, split across the eight sessions.
## Loaded once from the bundled data file, for the same reason the terms are.
static var _questions: Array = []

static func questions() -> Array:
	if _questions.is_empty():
		_questions = _load_questions()
	return _questions

static func _load_questions() -> Array:
	if not FileAccess.file_exists(QUESTIONS_PATH):
		return []
	_load_educ_overlay()
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(QUESTIONS_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return []
	var list: Variant = (parsed as Dictionary).get("questions", [])
	if not (list is Array):
		return []
	var out: Array = []
	for raw in list:
		if raw is Dictionary:
			out.append(_apply_question_overlay(raw))
	return out

# ------------------------------------------------------- challenge question bank
## The official four-level Challenge Comprehensive Question Bank: 4 levels x 7
## sets x 10 questions. It is practice material, never mixed into an official
## session quiz. Level 4 is the mixed review and is only reachable from Mixed
## Laws practice.
const CHALLENGE_PATH := "res://data/challenge_questions.json"
static var _challenge_questions: Array = []

static func challenge_questions() -> Array:
	if _challenge_questions.is_empty():
		if not FileAccess.file_exists(CHALLENGE_PATH):
			return []
		_load_educ_overlay()
		var parsed: Variant = JSON.parse_string(
			FileAccess.get_file_as_string(CHALLENGE_PATH))
		if typeof(parsed) != TYPE_DICTIONARY:
			return []
		var list: Variant = (parsed as Dictionary).get("questions", [])
		if list is Array:
			for raw in list:
				if raw is Dictionary:
					_challenge_questions.append(_apply_question_overlay(raw))
	return _challenge_questions

static func challenge_question_ids_for_law(law_id: String) -> Array:
	var out: Array = []
	for q in challenge_questions():
		if str(q.get("law", "")) == law_id:
			out.append(str(q.get("id", "")))
	return out

## The ten question ids for one session.
static func question_ids_for_session(session_no: int) -> Array:
	var out: Array = []
	for q in questions():
		if int(q.get("session", 0)) == session_no:
			out.append(str(q.get("id", "")))
	return out

static func question_count_for_session(session_no: int) -> int:
	return question_ids_for_session(session_no).size()

## Resolves one question into a display-ready dictionary.
##
## `answers` and `correct` are RETURNED UNSHUFFLED here on purpose. Shuffling
## happens once per question when it is first shown, and the remapped index is
## carried alongside, so a retry cannot silently re-roll which tile is right.
static func question(session_no: int, index: int) -> Dictionary:
	var ids: Array = question_ids_for_session(session_no)
	if ids.is_empty():
		return {}
	var want: String = str(ids[clamp(index, 0, ids.size() - 1)])
	for q in questions():
		if str(q.get("id", "")) != want:
			continue
		var l: String = Localization.current_language
		if l != Localization.LANG_EN and l != Localization.LANG_TL:
			l = Localization.LANG_EN
		var a_en: Array = q.get("a_en", [])
		var a_tl: Array = q.get("a_tl", [])
		return {
			"id": want,
			"session": session_no,
			"q": str(q.get("q_" + l, q.get("q_en", ""))),
			"answers": a_tl if l == Localization.LANG_TL and a_tl.size() == a_en.size() else a_en,
			"correct": clampi(int(q.get("correct", 0)), 0, maxi(0, a_en.size() - 1)),
			"explain": str(q.get("e_" + l, q.get("e_en", ""))),
			"official_correct": clampi(int(q.get("official_correct", q.get("correct", 0))), 0, maxi(0, a_en.size() - 1)),
			"answer_status": str(q.get("answer_status", "")),
			"under_review": bool(q.get("under_review", false)),
			"answer_note": str(q.get("answer_note_" + l, q.get("answer_note_en", ""))),
			"explanation_provenance": str(q.get("explanation_provenance", "")),
			"explanation_status": str(q.get("explanation_status", "")),
		}
	return {}

## The law a session belongs to, used to route the quiz without duplicating it.
static func law_for_session(session_no: int) -> String:
	return str(session_by_id(session_no).get("law", "first"))

# ================================================================ PRACTICE POOL
##
## The question pool Practice Mode draws from.
##
## ## WHY THIS LIVES HERE AND NOT IN THE PRACTICE SCREEN
##
## `question(session_no, index)` resolves a question by POSITION inside one
## session, which is the right shape for the official assessment and useless for
## practice: practice has no session, and its questions come from several laws at
## once. Rather than let the practice screen reach into the raw question list and
## reshape it, every rule about what practice MAY contain is stated here, next to
## the bank it constrains.
##
## ## IT IS THE SAME APPROVED BANK
##
## Every question returned here comes from the official session Progress Checks
## in `data/questions.json` or the official Challenge Bank in
## `data/challenge_questions.json`. Practice reuses those items verbatim - same
## text, same options, same answer key, same explanation, same id. Nothing is
## generated, paraphrased or invented at runtime.
##
## ## OFFICIAL SESSIONS PLUS THE CHALLENGE BANK
##
## The session Progress Checks come from `data/questions.json`; the separate
## four-level Challenge Bank comes from `data/challenge_questions.json` and is
## practice-only. A session with no questions can never enter a pool, which
## falls out of asking only for sessions that HAVE content.

## The pool selector for Mixed Laws: every law at once.
const PRACTICE_MIXED := "mixed"

## The question ids a law owns: its official session questions plus that law's
## 70-question Challenge Bank slice. First Law: 35 session + 70 challenge;
## Second: 55 + 70; Third: 60 + 70.
static func practice_question_ids_for_law(law_id: String) -> Array:
	var out: Array = []
	for s_no in required_sessions_for_law(law_id):
		for qid in question_ids_for_session(int(s_no)):
			out.append(qid)
	out.append_array(challenge_question_ids_for_law(law_id))
	return out

## The question ids available for a practice selection.
##
## `mixed` draws from every law; a single law draws from its own sessions only.
## A LAW is never drawn from a session that does not belong to it, so Mixed Laws
## is a genuine mix of the three and not three copies of the First Law.
static func practice_question_ids(law_id: String) -> Array:
	if law_id == PRACTICE_MIXED or law_id.is_empty():
		var all: Array = []
		# Read from `LAWS` rather than `GameState.LAW_ORDER`, so the pool is
		# derived from the content table itself and cannot drift from it.
		for law in LAWS:
			all.append_array(practice_question_ids_for_law(str(law.id)))
		# Level 4 of the challenge bank is the mixed review; it belongs to no
		# single law, so Mixed Laws is the only place it can be drawn.
		all.append_array(challenge_question_ids_for_law(PRACTICE_MIXED))
		return all
	return practice_question_ids_for_law(law_id)

## How many questions a practice selection can actually offer.
##
## The setup screen reads this to grey out a length rather than promising ten
## questions and then delivering fewer. The smallest pool is the First Law's 105
## (35 session + 70 challenge), so 5 and 10 are always available - but the screen
## asks this rather than assuming, because the bank is content-approved data and
## can grow or change.
static func practice_available_count(law_id: String) -> int:
	return practice_question_ids(law_id).size()

## Challenge question ids for a law and difficulty.
static func challenge_question_ids_for_difficulty(law_id: String, difficulty: String) -> Array:
	var out: Array = []
	for q in challenge_questions():
		if law_id != PRACTICE_MIXED and str(q.get("law", "")) != law_id:
			continue
		if law_id == PRACTICE_MIXED and str(q.get("law", "")) not in ["first", "second", "third", "mixed"]:
			continue
		if str(q.get("difficulty", "")) != difficulty:
			continue
		out.append(str(q.get("id", "")))
	return out

static func challenge_available_count(law_id: String, difficulty: String) -> int:
	return challenge_question_ids_for_difficulty(law_id, difficulty).size()

## Resolves one question by id, in the same display-ready shape `question()`
## returns - localised text, the option list and the answer key.
##
## Option order and `correct` are returned exactly as stored, unshuffled. The
## quiz engine owns shuffling, because it has to keep the remapped index stable
## across a retry; a shuffle here would be re-shuffled and the key would drift.
static func question_by_id(question_id: String) -> Dictionary:
	var q: Dictionary = _find_question(question_id)
	if q.is_empty():
		return {}
	var l: String = Localization.current_language
	if l != Localization.LANG_EN and l != Localization.LANG_TL:
		l = Localization.LANG_EN
	var a_en: Array = q.get("a_en", [])
	var a_tl: Array = q.get("a_tl", [])
	var session_no: int = int(q.get("session", 0))
	return {
		"id": question_id,
		# The source session travels with the question so a result can name
		# where it came from, and so nothing has to infer it later. Challenge
		# questions carry session 0 and name their law directly.
		"session": session_no,
		"law": str(q.get("law", law_for_session(session_no))),
		# Challenge-bank questions carry their level/set, while session questions
		# leave these at 0. Keeping them here lets practice and review label the
		# source without re-reading the raw bank.
		"level": int(q.get("level", 0)),
		"set": int(q.get("set", 0)),
		"number": int(q.get("number", 0)),
		"q": str(q.get("q_" + l, q.get("q_en", ""))),
		"answers": a_tl if l == Localization.LANG_TL and a_tl.size() == a_en.size() else a_en,
		"correct": clampi(int(q.get("correct", 0)), 0, maxi(0, a_en.size() - 1)),
		"explain": str(q.get("e_" + l, q.get("e_en", ""))),
		"official_correct": clampi(int(q.get("official_correct", q.get("correct", 0))), 0, maxi(0, a_en.size() - 1)),
		"answer_status": str(q.get("answer_status", "")),
		"under_review": bool(q.get("under_review", false)),
		"answer_note": str(q.get("answer_note_" + l, q.get("answer_note_en", ""))),
		"explanation_provenance": str(q.get("explanation_provenance", "")),
		"explanation_status": str(q.get("explanation_status", "")),
	}

static func _find_question(question_id: String) -> Dictionary:
	for q in questions():
		if str(q.get("id", "")) == question_id:
			return q
	for q in challenge_questions():
		if str(q.get("id", "")) == question_id:
			return q
	return {}

## A practice attempt's questions: `length` distinct questions sampled without
## replacement from a law's pool.
##
## ## WITHOUT REPLACEMENT, AND NO FALLBACK
##
## Sampling is without replacement, so a run never shows the same question twice
## while the pool allows it. If the pool is SMALLER than the requested length,
## the function returns exactly what exists rather than padding with repeats or
## with anything invented - and it reports that it came up short through the
## second element, so the caller can tell the learner the truth instead of
## quietly serving five questions when ten were asked for.
##
## The ten questions for one challenge attempt at one difficulty.
##
## The mixed Challenge bank, filtered the same way
## `challenge_question_ids_for_difficulty` filters it, sampled without
## replacement. The setup screen and this sampler draw from the same pool, so
## "Play again" on the results screen deals another set of the SAME challenge
## instead of a different activity.
static func challenge_run(difficulty: String, length: int) -> Array:
	var ids: Array = challenge_question_ids_for_difficulty(PRACTICE_MIXED, difficulty)
	ids.shuffle()
	var want: int = maxi(0, length)
	var short: bool = ids.size() < want
	var take: Array = ids.slice(0, mini(want, ids.size()))
	var out: Array = []
	for qid in take:
		var q: Dictionary = question_by_id(str(qid))
		if not q.is_empty():
			out.append(q)
	return [out, short]

## Returns `[questions, was_short]`.
static func practice_run(law_id: String, length: int) -> Array:
	var ids: Array = practice_question_ids(law_id).duplicate()
	ids.shuffle()
	var want: int = maxi(0, length)
	var short: bool = ids.size() < want
	var take: Array = ids.slice(0, mini(want, ids.size()))
	var out: Array = []
	for qid in take:
		var q: Dictionary = question_by_id(str(qid))
		if not q.is_empty():
			out.append(q)
	return [out, short]

const LAWS := [
	{
		"id": "first",
		"number": "1st",
		"title": "INERTIA",
		"subtitle": "Newton's First Law",
		"icon": "bus",
	},
	{
		"id": "second",
		"number": "2nd",
		"title": "FORCE & ACCELERATION",
		"subtitle": "Newton's Second Law",
		"icon": "cart",
	},
	{
		"id": "third",
		"number": "3rd",
		"title": "ACTION & REACTION",
		"subtitle": "Newton's Third Law",
		"icon": "rocket",
	},
]

const CONCEPT_DAY := {
	"id": "equilibrium",
	"term": "EQUILIBRIUM",
}

## Which five questions each law's quiz asks, by question id.
##
## Replaced by the session model: the official document supplies eight session
## Progress Checks and the app has three laws of two, three and three sessions
## each, so the quiz is addressed by SESSION now
## (`ContentDB.question(session, index)`) rather than by law. This table is kept
## only so an older route that still says `?law=first` resolves to that law's
## first session instead of falling off the end.
static func session_for_law(law_id: String) -> int:
	var owned: Array = sessions_for_law(law_id)
	return int(owned[0]) if not owned.is_empty() else 1

static func quiz_count(session_no: int) -> int:
	return question_count_for_session(session_no)

const WORD_OF_DAY := [
	{"id": "velocity", "term": "VELOCITY"},
	{"id": "equilibrium", "term": "EQUILIBRIUM"},
	{"id": "friction", "term": "FRICTION"},
	{"id": "momentum", "term": "MOMENTUM"},
	{"id": "acceleration", "term": "ACCELERATION"},
	{"id": "inertia", "term": "INERTIA"},
	{"id": "netforce", "term": "NET FORCE"},
]

## The six badges from the reference Progress screen, in its display order.
##
## `simulator` used to be here as a seventh. It is not in the reference, and every
## displayed badge has to have a real achievable condition - a badge nothing can
## earn is decoration, not progress.
const BADGES := [
	{"id": "first_step", "icon": "star", "xp": 10},
	{"id": "equilibrium_explorer", "icon": "learn", "xp": 10},
	{"id": "inertia_master", "icon": "check", "xp": 20},
	{"id": "force_finder", "icon": "check", "xp": 20},
	{"id": "action_reaction_ace", "icon": "check", "xp": 20},
	{"id": "perfect_score", "icon": "trophy", "xp": 30},
]

## Which badge a law awards when its sessions are complete. The eight official
## sessions map onto the reference's three "master" badges by LAW: the First Law
## teaches inertia, the Second force and acceleration, the Third action and
## reaction.
const BADGE_BY_LAW := {
	"first": "inertia_master",
	"second": "force_finder",
	"third": "action_reaction_ace",
}

## The guided lessons the Discussion screen walks through, one per SESSION.
##
## Eight sessions, eight lessons, all drawn from `data/lessons.json`: sessions 1-2
## sit under the First Law, 3-5 under the Second, and 6-8 under the Third. Each
## lesson keeps the official competency, objectives, lecture, simulation and
## summary, and uses a diagram drawn from the same objects as the lab beside it.
##
## `pair` and `principle` are OPTIONAL: the official table does not give both
## fields for every session, so `discussion_has` lets the screen leave a block
## out instead of rendering an empty panel or a raw localisation key.
const DISCUSSION := [
	{"id": "lesson_1", "session": 1, "diagram": "bus"},
	{"id": "lesson_2", "session": 2, "diagram": "bus"},
	{"id": "lesson_3", "session": 3, "diagram": "cart"},
	{"id": "lesson_4", "session": 4, "diagram": "cart"},
	{"id": "lesson_5", "session": 5, "diagram": "cart"},
	{"id": "lesson_6", "session": 6, "diagram": "tire"},
	{"id": "lesson_7", "session": 7, "diagram": "tire"},
	{"id": "lesson_8", "session": 8, "diagram": "cart"},
]

## Which lesson belongs to which session.
const DISCUSSION_BY_SESSION := {
	"1": "lesson_1", "2": "lesson_2", "3": "lesson_3", "4": "lesson_4",
	"5": "lesson_5", "6": "lesson_6", "7": "lesson_7", "8": "lesson_8",
}

## The lesson for a session.
##
## Returns {} when the session has no lesson rather than falling back to
## `DISCUSSION[0]`: a fallback is how the wrong lesson gets shown. All eight
## sessions now have official content, but the guard stays so a future gap is
## stated instead of silently filled with the First Law.
static func discussion_for_session(session_no: int) -> Dictionary:
	var want: String = str(DISCUSSION_BY_SESSION.get(str(session_no), ""))
	if want.is_empty():
		return {}
	return discussion_by_id(want)

## Whether a session has a lesson.
static func session_has_discussion(session_no: int) -> bool:
	return not discussion_for_session(session_no).is_empty()

## Kept so an older call site that still says `?law=first` lands on that law's
## first session's lesson rather than on nothing.
static func discussion_for_law(law_id: String) -> Dictionary:
	var owned: Array = sessions_for_law(law_id)
	return discussion_for_session(int(owned[0])) if not owned.is_empty() else {}

static func discussion_by_id(id: String) -> Dictionary:
	for d in DISCUSSION:
		if str(d.get("id", "")) == id:
			return d
	return {}

## True when a lesson defines a field with real text, so the screen can add
## content for the sessions that have it and leave the others untouched.
##
## Not `Localization.t(...) != ""`: a missing key returns the KEY ITSELF, so an
## unlocalised field would render as the literal string "disc_lesson_1_pair" on
## screen instead of quietly rendering nothing.
static func discussion_has(item: Dictionary, field: String) -> bool:
	var lesson: Dictionary = lesson_for_session(int(item.get("session", 0)))
	if not lesson.is_empty():
		return not _lesson_text(lesson, field).strip_edges().is_empty()
	var table: Dictionary = Localization.STRINGS.get(
		Localization.current_language,
		Localization.STRINGS[Localization.LANG_EN])
	return table.has("disc_%s_%s" % [str(item.get("id", "")), field])

const LEVELS := [
	{"level": 1, "title": "Physics Rookie", "xp": 0},
	{"level": 2, "title": "Curious Learner", "xp": 50},
	{"level": 3, "title": "Force Explorer", "xp": 120},
	{"level": 4, "title": "Motion Master", "xp": 220},
	{"level": 5, "title": "Newton's Champion", "xp": 350},
]

## ------------------------------------------------------------------ activity map
## The four learning choices from the reference "Choices" screen.
##
## ## Terminology: two layers, both visible
##
## The reference board (`index.html`, screen 6) labels its four doors
##
##   VOCABULARY -> LECTURE -> SIMULATION -> PROGRESS CHECK
##
## and pairs each with a specific illustration and a specific destination. The
## app's own learning framework calls the same four
##
##   RECALL CONCEPTS -> SYNTHESIZE IDEAS -> EXECUTE SKILLS -> INTEGRATE KNOWLEDGE
##
## Neither replaces the other, and hiding either would lose something the client
## asked for: the board's names are what the reference is drawn from, and the
## framework's names are what the learning design calls the activities. So
## `label` is the CLIENT name and shows large, and `desc` is the FRAMEWORK name
## and shows beneath it. One destination, two honest names, no invented fourth
## concept and no contradictory pair.
##
## `art` is the `RefArt` illustration the board draws beside that name:
## an open book and magnifier, a teacher at a board reading F = ma, a car on a
## road with a force arrow and a play button, and a checklist beside a medal.
## Each is bound to the label the board puts it next to, NOT to the framework
## name - the artwork and the board agree, so pairing them by framework id is
## what put a car under "synthesize ideas" and a medal under "execute skills".
##
##   id      - activity key
##   label   - client label (the reference board's wording)
##   desc    - framework label, shown as the secondary line
##   tip     - localisation key for the one-line description (a tooltip)
##   icon    - lucide icon name, for compact surfaces
##   art     - RefArt choice illustration kind
##   scene   - destination scene path
const ACTIVITY_TERMS := "terms"
const ACTIVITY_QUIZ := "quiz"
const ACTIVITY_DISCUSS := "discuss"
const ACTIVITY_SIM := "sim"
const ACTIVITY_CHALLENGE := "challenge"

## In the reference board's order: VOCABULARY, LECTURE, SIMULATION,
## PROGRESS CHECK. The order is the board's, because the board is the client's
## signed-off composition and the doors are read left-to-right, top-to-bottom.
##
## The fourth door is PROGRESS CHECK and opens the quiz, which is what
## `index.html` has always drawn: its fourth card went to the Quiz (screen 12),
## and its Progress & Badges screen was a separate destination reached from the
## navigation bar. The label reads as a status view while the destination is an
## assessment, so Progress & Badges is opened from a header icon instead - see
## `choices.gd` - and this card is the way into the assessment itself.
##
## `label` and `tip` reuse `act_quiz_title` / `act_quiz_desc` - the same strings
## the quiz's own HUD shows. One label for one screen, rather than a second
## wording for the same destination.
const CHOICE_ROWS := [
	{"id": ACTIVITY_TERMS, "label": "choice_vocabulary", "desc": "choice_recall",
		"tip": "choice_recall_desc", "icon": "definitions", "art": "recall",
		"scene": "res://scenes/definitions/definitions.tscn"},
	{"id": ACTIVITY_DISCUSS, "label": "choice_lecture", "desc": "choice_synthesize",
		"tip": "choice_synthesize_desc", "icon": "discussion", "art": "integrate",
		"scene": "res://scenes/discussion/discussion.tscn"},
	{"id": ACTIVITY_SIM, "label": "choice_simulation", "desc": "choice_execute",
		"tip": "choice_execute_desc", "icon": "cart", "art": "synthesize",
		"scene": ""},
	{"id": ACTIVITY_QUIZ, "label": "choice_progress_check", "desc": "choice_integrate",
		"tip": "choice_integrate_desc", "icon": "quiz", "art": "execute",
		"scene": "res://scenes/quiz/quiz.tscn"},
	{"id": ACTIVITY_CHALLENGE, "label": "choice_challenge", "desc": "choice_challenge_desc",
		"tip": "choice_challenge_desc", "icon": "trophy", "art": "challenge",
		"scene": "res://scenes/practice_setup/practice_setup.tscn"},
]

## The illustration a choice row draws, or "" when the row has none yet.
##
## Lives here rather than in a `match` per screen so Choices and the Law Hub
## cannot disagree about which picture belongs to which door.
static func choice_art(activity_id: String) -> String:
	for row in CHOICE_ROWS:
		if str((row as Dictionary).get("id", "")) == activity_id:
			return str((row as Dictionary).get("art", ""))
	return ""

## The simulation scene for a law. Kept apart from `CHOICE_ROWS` so the other
## three rows are literally the same array for all three laws.
##
## WP-13: per-session registry. `SIM_SCENE` remains the law-level fallback
## (one scene per law, as shipped). `SIM_SCENE_BY_SESSION` lets a specific
## session override the scene for that law+session once the session-specific
## laboratories are built (WP-03). Until then it is empty and every lookup
## falls back to `SIM_SCENE`, so behaviour is unchanged.
const SIM_SCENE := {
	"first": "res://scenes/sim_first/sim_first.tscn",
	"second": "res://scenes/sim_second/sim_second.tscn",
	"third": "res://scenes/sim_third/sim_third.tscn",
}

## Per-session overrides: key "law_id:session_no" -> scene path.
##
## Sessions 6, 7 and 8 are the Third Law sessions, and the source designs a
## DIFFERENT laboratory for each of them (see the "Activity/Step 4
## SIMULATION" row of each session's table). So each of them opens the
## local-scenario laboratory, which reads the session and shows that
## session's own scenarios, force range, graph and analysis.
##
## The law-level `SIM_SCENE` table is untouched, so every other route - and
## every session that has no override - still opens the law's original lab.
const SIM_SCENE_BY_SESSION := {
	# Session 2 (First Law): the balanced/unbalanced experiment is the tug
	# variant of the playground (opposing pulls, net force, verdict), per the
	# session's Step 4 simulation requirement.
	"first:2": "res://scenes/sim_playground/sim_playground.tscn",
	# Sessions 3-5: the client's Newton's Laws playground. The document repeats
	# four simulation designs across these three sessions, so one scene holds
	# all four and the session route chooses the opening activity. The original
	# `sim_second` laboratory is untouched and stays reachable from MORE LABS.
	"second:3": "res://scenes/sim_motion/sim_motion.tscn",
	"second:4": "res://scenes/sim_motion/sim_motion.tscn",
	"second:5": "res://scenes/sim_motion/sim_motion.tscn",
	"third:6": "res://scenes/sim_third_six/sim_third_six.tscn",
	"third:7": "res://scenes/sim_lab/sim_lab.tscn",
	"third:8": "res://scenes/sim_fbd/sim_fbd.tscn",
}

## The simulation scene for a (law, session) pair, falling back to the
## law-level scene when no override exists. This is the single lookup the
## router and the activity builder must use, so that a future session-specific
## scene is picked up everywhere at once.
static func sim_scene_for(law_id: String, session_no: int = 0) -> String:
	var key: String = "%s:%d" % [law_id, session_no]
	if SIM_SCENE_BY_SESSION.has(key):
		return str(SIM_SCENE_BY_SESSION[key])
	return str(SIM_SCENE.get(law_id, ""))

const SIM_ICON := {
	"first": "bus",
	"second": "cart",
	"third": "rocket",
}

## The three simulations the Simulation Hub lists.
const SIMS := [
	{"id": "first", "law": "first", "scene": "res://scenes/sim_first/sim_first.tscn"},
	{"id": "second", "law": "second", "scene": "res://scenes/sim_second/sim_second.tscn"},
	{"id": "third", "law": "third", "scene": "res://scenes/sim_third/sim_third.tscn"},
]

## The four choices available on a law, with its simulation row filled in.
##
## `session_no` selects the simulation scene: a session with its own override
## opens its own laboratory, and any other session falls back to the law's
## scene. Passing 0 means "the law's default laboratory".
##
## The SIMULATION door opens the lab that belongs to the selected law/session
## directly. The Physics Lab hub remains reachable from other entry points
## (e.g. in-sim "MORE LABS"), but it is not part of the normal Learning Hub flow.
static func activities_for(law_id: String, session_no: int = 0) -> Array:
	var out: Array = []
	for row in CHOICE_ROWS:
		var copy: Dictionary = (row as Dictionary).duplicate(true)
		if str(copy["id"]) == ACTIVITY_SIM:
			copy["scene"] = sim_scene_for(law_id, session_no)
			copy["icon"] = str(SIM_ICON.get(law_id, "simulation"))
		out.append(copy)
	return out

## Whether `law_id` offers the choice `activity_id`. Every law offers all four.
static func law_has_activity(law_id: String, activity_id: String) -> bool:
	for a in activities_for(law_id):
		if str(a.get("id", "")) == activity_id:
			return true
	return false

## Destination for a choice on a law, carrying BOTH the law and the session.
##
## Every activity screen needs the session as well as the law - the terms, the
## quiz and the discussion are all per-session - so the session is appended here
## rather than at each call site, where one of them would eventually be forgotten.
static func activity_scene(law_id: String, activity_id: String, session_no: int = 1) -> String:
	for a in activities_for(law_id, session_no):
		if str(a.get("id", "")) != activity_id:
			continue
		var path := str(a.get("scene", ""))
		if path.is_empty():
			return ""
		return "%s?law=%s&session=%d" % [path, law_id, session_no]
	return ""

static func law_by_id(id: String) -> Dictionary:
	for law in LAWS:
		if law.id == id:
			return law
	return LAWS[0]

static func word_by_id(id: String) -> Dictionary:
	for w in WORD_OF_DAY:
		if w.id == id:
			return w
	return WORD_OF_DAY[0]

static func badge_by_id(id: String) -> Dictionary:
	for b in BADGES:
		if b.id == id:
			return b
	return {}

static func level_for_xp(xp: int) -> Dictionary:
	var result: Dictionary = LEVELS[0]
	for l in LEVELS:
		if xp >= l.xp:
			result = l
	return result

static func next_level(xp: int) -> Dictionary:
	for l in LEVELS:
		if xp < l.xp:
			return l
	return LEVELS[LEVELS.size() - 1]

static func level_title(level: int) -> String:
	return Localization.t("level_%d" % level)
