extends Node

## Writes a per-ID coverage table for the fixed Filipino vocabulary bank.
##   godot --headless --path . --filipino-vocab-coverage

const MANIFEST := ("res://tools/tts_research/filipino_neural_eval/"
	+ "filipino_audio_manifest.json")
const OUT_DIR := "res://audit_reports/filipino_voice_loudness_vocabulary_audit"

class TTSRecorder extends RefCounted:
	var speak_calls: int = 0
	func available() -> bool: return true
	func speaking() -> bool: return false
	func paused() -> bool: return false
	func stop() -> void: pass
	func pause() -> void: pass
	func resume() -> void: pass
	func speak(_text: String, _voice: String, _volume: int,
			_pitch: float, _rate: float) -> void: speak_calls += 1

func _ready() -> void:
	if "--filipino-vocab-coverage" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	var rows: Array = []
	var counts := {"term": 0, "definition": 0}
	var required := {"term": 0, "definition": 0}
	for item in doc.get("entries", []):
		var k := str((item as Dictionary).get("kind", ""))
		if required.has(k):
			required[k] = int(required[k]) + 1
	var played := 0
	var tts_calls := 0
	var was := AudioManager.voxcpm_enabled()
	var recorder := TTSRecorder.new()
	AudioManager.set_tts_output_for_testing(recorder)
	AudioManager.set_voxcpm_enabled(false)
	for item in doc.get("entries", []):
		var d: Dictionary = item
		var kind := str(d.get("kind", ""))
		if kind != "term" and kind != "definition":
			continue
		var id := str(d.get("id", ""))
		var spoken := str(d.get("spoken_text", ""))
		var audio := str(d.get("audio", ""))
		var lang := str(d.get("lang", "tl"))
		var exists := ResourceLoader.exists(audio)
		var stream: Resource = null
		if exists:
			stream = load(audio)
		var loaded := stream is AudioStream
		var clip := VoiceCorpus.clip_for(spoken, "tl")
		var mapped := clip == audio.get_file()
		var said := false
		var tts_used := false
		if loaded and mapped:
			var before_calls := recorder.speak_calls
			said = AudioManager.speak(spoken, "tl")
			tts_used = recorder.speak_calls > before_calls
		if tts_used:
			tts_calls += 1
		if said:
			played += 1
		AudioManager.stop_speech()
		counts[kind] = int(counts.get(kind, 0)) + 1
		rows.append({
			"id": id,
			"kind": kind,
			"lang": lang,
			"source_text": str(d.get("source_text", "")),
			"spoken_text": spoken,
			"audio": audio,
			"resource_exists": exists,
			"resource_loads": loaded,
			"manifest_mapped": mapped,
			"clip_for": clip,
			"playback_starts": said,
			"system_tts_used": tts_used,
		})
	AudioManager.restore_tts_output()
	AudioManager.set_voxcpm_enabled(was)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var out := {
		"totals": {
			"terms": counts.get("term", 0),
			"definitions": counts.get("definition", 0),
			"required_total": rows.size(),
			"playable": played,
			"missing": rows.size() - played,
			"system_tts_calls": tts_calls,
		},
		"rows": rows,
	}
	FileAccess.open(ProjectSettings.globalize_path(OUT_DIR + "/vocabulary_coverage.json"),
		FileAccess.WRITE).store_string(JSON.stringify(out, "  ", false))
	print("FILIPINO_VOCAB_COVERAGE: %d terms, %d definitions, %d playable, %d missing, %d TTS calls" %
		[counts.get("term", 0), counts.get("definition", 0), played, rows.size() - played, tts_calls])
	print(ProjectSettings.globalize_path(OUT_DIR + "/vocabulary_coverage.json"))
	get_tree().quit(0 if played == rows.size() and tts_calls == 0
		and counts.get("term", 0) == required.get("term", 0)
		and counts.get("definition", 0) == required.get("definition", 0) else 1)
