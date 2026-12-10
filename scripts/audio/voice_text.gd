class_name VoiceText
extends RefCounted

## The spoken form of a piece of text.
##
## ## WHAT THIS IS FOR
##
## A neural voice reads what it is given. It reads `m/s squared` as "m slash
## s squared", `F = ma` as "F equals m ay" with the letters spelled out, and
## a subscript as nothing at all. So the text that is SENT to the voice is
## not the text that is SHOWN on the screen: the symbols are turned into the
## words a teacher would say, and everything else is left alone.
##
## ## ONE TABLE PER LANGUAGE, TWO READERS
##
## The rules live in `data/voice_pronunciation.json` (English) and
## `data/voice_pronunciation_tl.json` (Filipino). For English, BOTH this script
## and the build script (`scripts/voice/build_voice_corpus.py`) read the same
## table, so the clip that was generated and the text the app asks for at
## runtime cannot drift apart. The Filipino table is runtime-only: the corpus
## bundles no Filipino speech, so there is no generated clip for it to
## disagree with. `--voice-verify` proves the English round trip still holds.
##
## ## WHY FILIPINO HAS ITS OWN TABLE
##
## Expanding `N` to "newtons", `=` to "equals" and `kg` to "kilograms" is
## right in an English sentence and wrong in a Filipino one. Feeding those
## English words to a Filipino voice is a large part of why the narration
## sounded like an English speaker attempting Tagalog. The Filipino table
## says "niyuton", "katumbas ng" and "kilogramo" instead, and it is applied
## ONLY to text that is actually Filipino - see `looks_tagalog()`.
##
## ## THE DISPLAYED TEXT IS NEVER CHANGED
##
## The lesson screen shows `F = ma`. The voice says "F katumbas ng m a". The
## screen is not edited to suit the voice; the voice is given a separate
## representation of the same idea.

const LEXICON_PATHS := {
	"en": "res://data/voice_pronunciation.json",
	"tl": "res://data/voice_pronunciation_tl.json",
}

## A chunk longer than this is split again at a comma, because a voice given
## one 40-word sentence with no internal punctuation has nowhere to breathe.
const MAX_CHUNK_WORDS := 18

static var _lexicons: Dictionary = {}
static var _loaded: bool = false


## The compiled rule set for a language. Unknown languages read as English.
static func _rules_for(lang: String) -> Dictionary:
	_load()
	var key: String = "tl" if is_filipino(lang) else "en"
	return _lexicons.get(key, _lexicons.get("en", {}))


static func is_filipino(lang: String) -> bool:
	# Filipino/Tagalog detection. Preserve every existing supported alias
	# (`tl`, `fil`, `tgl`, plus `fil-*`/`tgl-*`/`filipino`/`tagalog` matching
	# previously implied by first-3-chars) and ALSO accept locale/region forms
	# `tl_PH`, `tl-PH`, `fil-PH`, `fil_PH`, `tgl-PH`, `tgl_PH`. Case-insensitive.
	var low: String = lang.strip_edges().to_lower().replace("_", "-")
	if low.is_empty():
		return false
	var primary: String = low.split("-")[0]           # drop region/script subtag
	if primary == "tl" or primary == "fil" or primary == "tgl":
		return true
	if low == "filipino" or low == "tagalog":
		return true
	# legacy first-3 matching for `fil*` / `tgl*` (e.g. `filipino`, `tgl-PH`)
	var lead: String = low.substr(0, 3)
	return lead == "fil" or lead == "tgl"


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	for key in LEXICON_PATHS.keys():
		_lexicons[key] = _compile(str(LEXICON_PATHS[key]))


static func _compile(path: String) -> Dictionary:
	var out := {
		"rules": {},
		"abbreviations": [],
		"words": [],
	}
	if not FileAccess.file_exists(path):
		return out
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		return out
	var rules: Dictionary = parsed
	out["rules"] = rules
	out["abbreviations"] = _compile_boundaries(rules.get("abbreviations", []))
	# The glossary is matched on word boundaries too. A blanket substring
	# replace would rewrite "inertia" inside another word and would mangle a
	# leaked English sentence rather than leaving it alone.
	out["words"] = _compile_boundaries(rules.get("words", []))
	return out


## Word-boundary rules, longest `find` first.
##
## Longest-first matters: "net force" has to be read as one idea before
## "force" is considered, or the voice says "net puwersa".
static func _compile_boundaries(items: Array) -> Array:
	var compiled: Array = []
	for item in items:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var find := str(item.get("find", ""))
		if find.is_empty():
			continue
		var expression := RegEx.new()
		# A unit is only a unit on a word boundary: a single capital N inside
		# "Newton" is a name, not a newton.
		if expression.compile("\\b%s\\b" % _escape(find), true) != OK:
			continue
		compiled.append({"re": expression, "find": find,
			"replace": str(item.get("replace", ""))})
	compiled.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["find"]).length() > str(b["find"]).length())
	return compiled


static func _escape(text: String) -> String:
	return text.replace("\\", "\\\\").replace(".", "\\.") \
		.replace("*", "\\*").replace("+", "\\+").replace("?", "\\?") \
		.replace("(", "\\(").replace(")", "\\)") \
		.replace("[", "\\[").replace("]", "\\]") \
		.replace("{", "\\{").replace("}", "\\}") \
		.replace("^", "\\^").replace("$", "\\$").replace("|", "\\|")


## The part of a bilingual string that belongs to `lang`.
##
## The lesson text carries the English and the Tagalog of one idea in a
## single string, separated by a pipe. Reading the whole string reads the
## Tagalog half with an English voice, so only the half for the current
## language is kept.
static func split(text: String, lang: String) -> String:
	var rules: Dictionary = _rules_for(lang).get("rules", {})
	var separator := str(rules.get("split_on", "|"))
	if separator.is_empty() or not text.contains(separator):
		return text
	var parts := text.split(separator)
	if parts.size() < 2:
		return text
	if is_filipino(lang):
		return parts[parts.size() - 1].strip_edges()
	return parts[0].strip_edges()


## Whether this text reads as Filipino rather than English.
##
## The app's Tagalog column is not uniformly translated: some units still
## carry the English sentence. Rewriting those with a Filipino glossary would
## produce nonsense ("a bagay ..."), so the glossary is only applied when the
## sentence is actually Filipino. The test is the function words, which are
## the words a language cannot hide: "ang", "ng", "mga", "ay", "kapag"
## against "the", "of", "is", "and", "that".
static func looks_tagalog(text: String) -> bool:
	var tl := tagalog_score(text)
	var en := english_score(text)
	if en > tl:
		return false
	# No English marker at all in a multi-word line: it is Filipino. A
	# single English word ("Inertia", "Force") is a shared term and is left
	# alone, so it keeps its bundled English clip and its natural
	# pronunciation.
	if en == 0 and _words(text).size() < 2:
		return false
	return true


static func tagalog_score(text: String) -> int:
	return _marker_score(text, _TAGALOG_MARKERS)


static func english_score(text: String) -> int:
	return _marker_score(text, _ENGLISH_MARKERS)


const _TAGALOG_MARKERS: Array = [
	"ang", "ng", "mga", "sa", "ay", "na", "at", "para", "kapag", "dahil",
	"isang", "hindi", "ito", "siya", "kung", "may", "walang", "natin",
	"tayo", "nang", "rin", "din", "lamang", "upang", "habang", "bakit",
	"ano", "paano", "sino", "kailan", "saan", "ni", "kay", "mula",
	"tungkol", "lahat", "kanila", "kaniya", "iyon", "iyan", "dito",
	"doon", "pagkatapos", "samantala", "kaya", "ngunit", "subalit",
	"o", "oo", "wala", "meron", "mayroon", "bawat", "tulad", "ayon",
	"sapagkat", "gayunpaman", "dagdag", "bawas", "kulang",
]

const _ENGLISH_MARKERS: Array = [
	"the", "of", "is", "are", "and", "to", "that", "with", "when", "which",
	"from", "for", "this", "these", "those", "be", "an", "in", "on", "by",
	"as", "it", "its", "can", "will", "should", "was", "were", "has",
	"have", "not", "you", "we", "they", "their", "there", "what", "how",
]


static func _marker_score(text: String, markers: Array) -> int:
	var words: PackedStringArray = _words(text)
	var score: int = 0
	for word in words:
		if word in markers:
			score += 1
	return score


static func _words(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var current := ""
	for i in text.length():
		var ch := text[i]
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z"):
			current += ch
		elif ch == "'" or ch == "-":
			# "don't" and "free-body" stay one token.
			continue
		else:
			if not current.is_empty():
				out.append(current.to_lower())
				current = ""
	if not current.is_empty():
		out.append(current.to_lower())
	return out


## The text that is actually sent to the voice.
static func speakable(text: String, lang: String) -> String:
	var compiled: Dictionary = _rules_for(lang)
	var rules: Dictionary = compiled.get("rules", {})
	var out := split(text, lang)
	if out.strip_edges().is_empty():
		return ""
	# The Filipino glossary runs FIRST, and only on Filipino text. Formulas
	# and phrases are more specific, so they are applied before it.
	for item in rules.get("phrases", []):
		if typeof(item) != TYPE_DICTIONARY:
			continue
		out = out.replace(str(item.get("find", "")), str(item.get("replace", "")))
	if is_filipino(lang) and looks_tagalog(out):
		for item in compiled.get("words", []):
			out = (item["re"] as RegEx).sub(out, str(item["replace"]), true)
	for item in compiled.get("abbreviations", []):
		# `sub(subject, replacement, all)` - the subject comes FIRST, and
		# `all` must be true: a sentence with three forces in it has three
		# units to speak, not one. Python's `re.sub` replaces every match by
		# default and Godot's does not, and the two have to agree or the
		# app will look for a clip the build never made.
		out = (item["re"] as RegEx).sub(out, str(item["replace"]), true)
	var sub: Dictionary = rules.get("subscript_rule", {})
	out = out.replace(str(sub.get("brace_open", "_{")),
		str(sub.get("brace_open_replace", " sub ")))
	out = out.replace(str(sub.get("brace_close", "}")),
		str(sub.get("brace_close_replace", "")))
	out = out.replace(str(sub.get("underscore", "_")),
		str(sub.get("underscore_replace", " sub ")))
	for item in rules.get("symbols", []):
		if typeof(item) != TYPE_DICTIONARY:
			continue
		out = out.replace(str(item.get("find", "")), str(item.get("replace", "")))
	for character in rules.get("strip", []):
		out = out.replace(str(character), " ")
	return _tidy(out)


## The spoken text, split into the pieces a voice should deliver separately.
##
## ## WHY THE SPEECH IS SPLIT AT ALL
##
## The platform engine has one rate parameter and no pause control. Handed a
## thirty-word Filipino definition it reads it as one unbroken block, which is
## the "machine reading words" cadence the brief complains about. Handed one
## sentence at a time, with a measured gap between calls, it produces the
## pause a teacher takes between ideas. The gap itself is applied by
## `AudioManager`, which owns the timing; this function only decides where the
## breaks belong.
##
## A decimal point is not a full stop, and a chunk with no terminal punctuation
## is still a chunk. Nothing is dropped: the pieces joined by spaces are the
## same words in the same order as `speakable()`.
static func chunks(text: String, lang: String) -> Array[String]:
	var body := speakable(text, lang)
	var out: Array[String] = []
	if body.is_empty():
		return out
	for sentence in _sentences(body):
		for piece in _breathe(sentence):
			var trimmed := piece.strip_edges()
			if not trimmed.is_empty():
				out.append(trimmed)
	return out


## Sentence boundaries: `.` `!` `?`, but not inside a number.
static func _sentences(text: String) -> Array[String]:
	var out: Array[String] = []
	var current := ""
	var i := 0
	while i < text.length():
		var ch := text[i]
		current += ch
		i += 1
		if ch != "." and ch != "!" and ch != "?":
			continue
		if ch == "." and i > 1 and i < text.length() \
				and _is_digit(text[i - 2]) and _is_digit(text[i]):
			continue
		# Consume a run like "?!" or "..." as one break.
		while i < text.length() and (text[i] == "." or text[i] == "!"
				or text[i] == "?" or text[i] == "\"" or text[i] == "'"):
			current += text[i]
			i += 1
		out.append(current)
		current = ""
	if not current.strip_edges().is_empty():
		out.append(current)
	return out


static func _is_digit(ch: String) -> bool:
	return ch >= "0" and ch <= "9"


## Splits an over-long sentence at its last convenient comma.
static func _breathe(sentence: String) -> Array[String]:
	var out: Array[String] = []
	var rest := sentence
	while _word_count(rest) > MAX_CHUNK_WORDS:
		var cut := _last_break(rest)
		if cut <= 0:
			break
		out.append(rest.substr(0, cut + 1))
		rest = rest.substr(cut + 1)
	if not rest.strip_edges().is_empty():
		out.append(rest)
	return out


## The index of the last comma or semicolon that leaves a sensible remainder.
static func _last_break(text: String) -> int:
	var best := -1
	for i in text.length():
		var ch := text[i]
		if ch == "," or ch == ";" or ch == ":":
			best = i
	return best


static func _word_count(text: String) -> int:
	var count := 0
	var in_word := false
	for i in text.length():
		var ch := text[i]
		var space: bool = ch == " " or ch == "\t" or ch == "\n"
		if space and in_word:
			in_word = false
		elif not space and not in_word:
			in_word = true
			count += 1
	return count


## The spaces the replacements leave behind, tidied.
static func _tidy(text: String) -> String:
	var out := text
	while out.contains("  "):
		out = out.replace("  ", " ")
	out = out.strip_edges()
	# A space before a full stop is not a pause, it is a stumble.
	var punctuation := RegEx.new()
	punctuation.compile(" +([,.;:!?])")
	# `sub(subject, replacement)` - the subject comes FIRST. And Godot's
	# replacement syntax is `$1`, not `\1`: a backslash-one would be written
	# out literally.
	out = punctuation.sub(out, "$1")
	return out.strip_edges()
