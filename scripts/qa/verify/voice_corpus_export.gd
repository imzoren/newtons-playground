## Export every string the app can SPEAK, as a corpus.
##
## ## WHY A HARNESS AND NOT A PYTHON FILE
##
## The strings the app speaks come from `ContentDB` and `Localization`, and
## both of them resolve a field through a chain of fallbacks: a Tagalog
## string when there is one, the English string otherwise, a localisation key
## when there is nothing at all. A Python script that read the JSON would
## have to re-implement that chain, and the day the chain changed the corpus
## would silently stop matching the app.
##
## So the corpus is exported by the app's own code, headless, with the same
## functions the screens call. If the content changes, the corpus changes
## with it, and the voice build can be re-run.
##
## ## WHAT A UNIT IS
##
## A unit is one thing a learner can ask to hear:
##
##   - a vocabulary term, and its definition;
##   - a reviewed example;
##   - a Concept of the Day term, and the definition EXACTLY as its
##     reading panel shows it (the example folded in when present);
##   - a Progress Check question stem;
##   - one LINE of a lesson page (the lesson screens split their text into
##     lines and draw one label per line, and each label is read on its own);
##   - a law name;
##   - a piece of quiz feedback.
##
## The runtime looks a unit up by its exact text and its language, so the
## text here has to be the text the app will ask for. That is why this
## script calls the same accessors the screens call.
##
## ## HOW TO RUN IT
##
##     godot --headless --path . --voice-export
##
## It writes `data/voice_corpus.json` and prints a summary. It is a harness,
## not a scene, because `ContentDB` reads `Localization.current_language` -
## the AUTOLOAD's variable - and an autoload only exists inside the running
## tree.

extends Node

const OUT_PATH := "res://data/voice_corpus.json"

var _units: Array = []
var _seen: Dictionary = {}
var _by_lang: Dictionary = {}


func _ready() -> void:
	if "--voice-export" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	var started := Time.get_ticks_msec()
	for lang in [Localization.LANG_EN, Localization.LANG_TL]:
		Localization.current_language = lang
		_by_lang[lang] = 0
		_collect_terms(lang)
		_collect_questions(lang)
		_collect_lessons(lang)
		_collect_laws(lang)
		_collect_feedback(lang)
		_collect_explanations(lang)
		_collect_concept_day(lang)

	var payload := {
		"version": 1,
		"generated_by": "scripts/core/voice_corpus_export.gd",
		"units": _units,
	}
	var file := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if file == null:
		push_error("voice_corpus_export - cannot write %s" % OUT_PATH)
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(payload, "  ", false))
	file.close()

	var words := 0
	var chars := 0
	for unit in _units:
		var text := str(unit.get("text", ""))
		words += text.split(" ").size()
		chars += text.length()
	print("\n=== VOICE CORPUS EXPORT ===")
	print("%d units in %d ms" % [_units.size(), Time.get_ticks_msec() - started])
	for lang in _by_lang.keys():
		print("  %-4s %d units" % [lang, _by_lang[lang]])
	print("  %d words, %d characters" % [words, chars])
	print("wrote %s" % OUT_PATH)
	get_tree().quit(0)


## Add one unit, if it is new and not empty.
func _add(kind: String, text: String, lang: String) -> void:
	var body := text.strip_edges()
	if body.is_empty():
		return
	var key := "%s|%s" % [lang, body]
	if _seen.has(key):
		return
	_seen[key] = true
	_units.append({"kind": kind, "lang": lang, "text": body})
	_by_lang[lang] = int(_by_lang.get(lang, 0)) + 1


## The Concept of the Day: every term, and the definition EXACTLY as the
## screen shows and speaks it - the reading-panel sentence, with the example
## folded in as "Example: <example>" when the entry carries one. The speaker
## on that screen is re-pointed at this same text at every press, so without
## these units the full concept would fall back to the device's own voice
## even where the teacher's voice is shipped.
##
## Identical strings already exported by `_collect_terms()` are de-duplicated
## by `_add()`, so this only adds the strings that are genuinely missing.
## Entries are passed through `ConceptBook._resolved()` - the same resolution
## the screen applies before showing them - so a placeholder sentence that is
## never displayed is never asked for either.
func _collect_concept_day(lang: String) -> void:
	for entry in ConceptBook.load_all():
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var resolved: Dictionary = ConceptBook._resolved(entry)
		var term: String = str(resolved.get("term_" + lang, resolved.get("term_en", "")))
		var definition: String = str(resolved.get("definition_" + lang,
			resolved.get("definition_en", "")))
		var example: String = str(resolved.get("example_" + lang, resolved.get("example_en", "")))
		_add("term", term, lang)
		var shown: String = definition.strip_edges()
		if not example.strip_edges().is_empty():
			shown = "%s. %s%s" % [shown.trim_suffix("."),
				Localization.t("concept_example_prefix"), example]
		_add("definition", shown, lang)
		_add("example", example, lang)


## Add every line of a multi-line field, which is how the lesson screens
## break their text up.
func _add_lines(kind: String, text: String, lang: String) -> void:
	for line in text.split("\n", false):
		_add(kind, str(line), lang)


func _collect_terms(lang: String) -> void:
	# The glossary screen shows the bare records (A-Z, favorites, search) AND
	# the session-resolved meanings (Categories tab, via terms_for_session)
	# AND the other-official-meanings variants. The export must cover every
	# text a speaker button can be pointed at, or those buttons fall back to
	# the device voice. Session meanings and variants are added below; the
	# bare list stays first so existing unit order is unchanged.
	for term in ContentDB.terms():
		var fields := ContentDB.term_fields(term, lang)
		_add("term", str(fields.get("term", "")), lang)
		_add("definition", str(fields.get("definition", "")), lang)
		var id := str(term.get("id", ""))
		if not id.is_empty():
			_add("example", ContentDB.term_example(id, lang), lang)
	# Session-resolved meanings: the exact dictionaries the Categories tab
	# renders (variant definition overlaid on the shared record).
	for session_no in range(1, 9):
		for term in ContentDB.terms_for_session(session_no):
			var fields := ContentDB.term_fields(term, lang)
			_add("term", str(fields.get("term", "")), lang)
			_add("definition", str(fields.get("definition", "")), lang)
			var sid := str(term.get("meaning_id", term.get("id", "")))
			if not sid.is_empty():
				_add("example", ContentDB.term_example(sid, lang), lang)
	# Other official meanings (variants), shown on the term page.
	for key in ContentDB.term_variants().keys():
		var variant: Dictionary = ContentDB.term_variant_by_id(str(key))
		if variant.is_empty():
			continue
		_add("definition", str(variant.get("definition_" + lang,
			variant.get("definition_en", ""))), lang)


func _collect_questions(lang: String) -> void:
	for question in ContentDB.questions():
		var id := str(question.get("id", ""))
		if id.is_empty():
			continue
		var resolved := ContentDB.question_by_id(id)
		_add("question", str(resolved.get("q", "")), lang)


func _collect_lessons(lang: String) -> void:
	for session_no in range(1, 9):
		var item := ContentDB.discussion_for_session(session_no)
		if item.is_empty():
			continue
		for field in ["title", "problem", "given", "formula", "pair",
				"principle", "substitution", "solution"]:
			if not ContentDB.discussion_has(item, field):
				continue
			_add_lines("lesson", ContentDB.discussion_text(item, field), lang)


func _collect_laws(lang: String) -> void:
	for law in ["first", "second", "third"]:
		_add("law", Localization.t("law_%s_speak" % law), lang)


func _collect_feedback(lang: String) -> void:
	for key in ["correct_title", "try_again_title", "time_up"]:
		_add("feedback", Localization.t(key), lang)
	# The Challenge practice channel speaks its own lane's verdict titles
	# verbatim (TAMA / NOT QUITE / SINUSURI PA / UNDER REVIEW), so those
	# strings must resolve to bundled clips too - otherwise every wrong
	# Challenge answer falls back to the device's platform voice.
	for key in ["wrong_title", "under_review_title"]:
		_add("feedback", Localization.t(key), lang)
	# The energetic lines the modal plays while the verdict is up.
	for line in (Localization.FEEDBACK_EN_CORRECT + Localization.FEEDBACK_EN_INCORRECT
			if lang == Localization.LANG_EN
			else Localization.FEEDBACK_TL_CORRECT + Localization.FEEDBACK_TL_INCORRECT):
		_add("feedback", line, lang)


## The strings the modal's explanation card carries, so the teacher's voice can
## read them aloud on the verdict screen without the learner tapping anything.
func _collect_explanations(lang: String) -> void:
	for question in ContentDB.questions():
		var id := str(question.get("id", ""))
		if id.is_empty():
			continue
		var resolved := ContentDB.question_by_id(id)
		var expl := str(resolved.get("explain", "")).strip_edges()
		if not expl.is_empty():
			for line in expl.split("\n\n", false):
				_add("explanation", str(line).strip_edges(), lang)
		var answers: Array = resolved.get("answers", [])
		var correct_idx: int = int(resolved.get("correct", -1))
		if correct_idx >= 0 and correct_idx < answers.size():
			_add("explanation", "%s: %s" % [Localization.t("correct_answer_label"),
				str(answers[correct_idx]).strip_edges()], lang)
