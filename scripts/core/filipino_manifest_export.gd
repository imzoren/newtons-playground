extends Node

## Builds the build-time manifest of FIXED Filipino speech targets.
##
##   godot --headless --path . --filipino-manifest
##
## The manifest is the contract for generation and for verification: every
## entry carries the exact source text from data/voice_corpus.json, the spoken
## form used by VoiceText, a stable content ID, and the destination audio path.
## Nothing here invents or rewrites educational text.

const CORPUS := "res://data/voice_corpus.json"
const OUT := "res://tools/tts_research/filipino_neural_eval/filipino_audio_manifest.json"

func _ready() -> void:
	if "--filipino-manifest" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CORPUS))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("cannot parse voice corpus")
		get_tree().quit(1)
		return
	var units: Array = (parsed as Dictionary).get("units", [])
	var entries: Array = []
	var seen: Dictionary = {}
	var skipped_english := 0
	for unit in units:
		var d: Dictionary = unit
		if str(d.get("lang", "")) != "tl":
			continue
		var source := str(d.get("text", ""))
		var spoken := VoiceText.speakable(source, "tl")
		if spoken.is_empty():
			continue
		# Untranslated multi-word rows in the TL column are English content;
		# they keep the existing English clip and are not re-recorded.
		if not VoiceText.looks_tagalog(spoken) and spoken.contains(" "):
			skipped_english += 1
			continue
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(spoken.to_utf8_buffer())
		var id := ctx.finish().hex_encode().substr(0, 16)
		if seen.has(id):
			continue
		seen[id] = true
		entries.append({
			"id": id,
			"kind": str(d.get("kind", "")),
			"lang": "tl",
			"source_text": source,
			"spoken_text": spoken,
			"audio": "res://assets/audio/voice/tl_%s.ogg" % id,
		})
	var out := {
		"version": 1,
		"voice": "QnVoice Filipino VoxCPM2 (approved GGUF, generated on dev PC)",
		"generated_from": CORPUS,
		"target_count": entries.size(),
		"skipped_english_rows": skipped_english,
		"entries": entries,
	}
	var path := ProjectSettings.globalize_path(OUT)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	FileAccess.open(path, FileAccess.WRITE).store_string(
		JSON.stringify(out, "  ", false))
	print("FILIPINO_MANIFEST: %d fixed Tagalog targets, %d English rows skipped" %
		[entries.size(), skipped_english])
	print(path)
	get_tree().quit(0)
