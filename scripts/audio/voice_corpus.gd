class_name VoiceCorpus
extends RefCounted

## The bundled narration: one voice, already spoken, ready to play.
##
## ## WHAT THIS IS
##
## Every piece of text the app can ask to hear was spoken ONCE, at build
## time, by one male teacher voice, and the result ships in the package as
## OGG Vorbis. This script is the lookup table.
##
## ## WHY IT IS BUILT AND NOT GENERATED
##
## A neural engine inside the APK would put a 90-310 MB model and an ONNX
## runtime in the package, and would have to warm up before the first word.
## The app has four cores and a teacher on the other side of the lesson. The
## audio is the SAME on every phone, so there is nothing to generate at
## runtime, nothing to warm up, and nothing to download.
##
## ## FILIPINO CLIPS
##
## Fixed Tagalog vocabulary and definitions are pre-recorded with the approved
## QnVoice VoxCPM2 voice on the dev PC and shipped as `tl_<id>.ogg`. The ID is
## SHA-256(spoken text)[:16]; lookup uses that ID, not a fragile text match.
## A Filipino request is NEVER allowed to fall through to an English clip.
## `AudioManager` owns the remaining fallback decision.

const MANIFEST_PATH := "res://data/voice_manifest.json"
const CLIP_DIR := "res://assets/audio/voice/"
## Filipino clips are named by the stable ID of their SPOKEN text, so a lookup
## never depends on a fragile manifest-index string match.
const FILIPINO_PREFIX := "tl_"

static var _streams: Dictionary = {}
static var _index: Dictionary = {}
static var _loaded: bool = false


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(MANIFEST_PATH):
		return
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(MANIFEST_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var clips: Dictionary = (parsed as Dictionary).get("clips", {})
	for key in clips.keys():
		var clip: Dictionary = clips[key]
		var file := str(clip.get("file", ""))
		if file.is_empty():
			continue
		# The manifest carries a `res://` path; the index wants the bare
		# file name, because that is what the clip directory holds.
		var name := file.get_file()
		_index["%s|%s" % [str(clip.get("lang", "en")), str(clip.get("text", ""))]] = name


## Stable content ID: the first 16 hex digits of SHA-256(spoken text). The
## generator uses the same function, so the ID is a build/runtime contract.
static func filipino_id(text: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(text.strip_edges().to_utf8_buffer())
	return ctx.finish().hex_encode().substr(0, 16)


## The clip file for `text` recorded IN `lang` itself, or "" when there is
## none. Unlike `clip_for`, an English request never falls back to a Filipino
## clip here: the caller decides the language before any fallback, so the
## right-language voice wins whenever both exist (e.g. the term
## "Free-Body Diagram (FBD)": the EN clip is keyed by its speakable form
## "Free-Body Diagram (F B D)", the TL clip by the raw form - an English
## narration must use the EN clip, not the TL one).
static func clip_for_language(text: String, lang: String) -> String:
	_load()
	var body := text.strip_edges()
	if body.is_empty():
		return ""
	if VoiceText.is_filipino(lang):
		var name := FILIPINO_PREFIX + filipino_id(body) + ".ogg"
		if ResourceLoader.exists(CLIP_DIR + name):
			return name
		# Older entries may only be present in the manifest index.
		return str(_index.get("tl|%s" % body, ""))
	if lang.is_empty():
		return ""
	return str(_index.get("%s|%s" % [lang, body], ""))


## The clip file for `text` in `lang`, or "" when there is none.
static func clip_for(text: String, lang: String) -> String:
	_load()
	var body := text.strip_edges()
	if body.is_empty():
		return ""
	# FILIPINO: resolve by stable ID FIRST and verify the resource actually
	# exists. A fixed Tagalog target must never reach system TTS because a
	# manifest string did not match, and it must never use an English clip.
	if VoiceText.is_filipino(lang):
		return clip_for_language(body, lang)
	var name := str(_index.get("%s|%s" % [lang, body], ""))
	if not name.is_empty():
		return name
	var other := "tl" if lang == "en" else "en"
	name = str(_index.get("%s|%s" % [other, body], ""))
	return name


## The stream for `text`, loaded on first use and kept afterwards.
static func stream_for(text: String, lang: String) -> AudioStream:
	_load()
	var name := clip_for(text, lang)
	if name.is_empty():
		return null
	if _streams.has(name):
		return _streams[name]
	var path := CLIP_DIR + name
	if not ResourceLoader.exists(path):
		return null
	var stream: Resource = load(path)
	if stream is AudioStream:
		_streams[name] = stream
		return stream
	return null


## Whether the corpus can serve this language at all.
##
## The bundled voice is an ENGLISH teacher's voice, and it serves a Tagalog
## string whenever that string is still the English sentence - which is most
## of them, because the Tagalog translation is incomplete. So the answer is
## "yes" for any language the app can speak, as long as the corpus is not
## empty.
static func can_serve(_lang: String = "") -> bool:
	_load()
	return not _index.is_empty()


## Whether the corpus contains FILIPINO speech. It now does: the bundled
## `tl_<id>.ogg` bank generated with the approved VoxCPM2 voice.
static func has_language(lang: String) -> bool:
	_load()
	var want: String = "tl" if VoiceText.is_filipino(lang) else "en"
	for key in _index.keys():
		if str(key).begins_with(want + "|"):
			return true
	return false


## How many clips the corpus holds. For the settings screen and the audit.
static func clip_count() -> int:
	_load()
	return _index.size()


## The manifest's own summary, for the settings screen.
static func summary() -> Dictionary:
	_load()
	if not FileAccess.file_exists(MANIFEST_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(MANIFEST_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed
