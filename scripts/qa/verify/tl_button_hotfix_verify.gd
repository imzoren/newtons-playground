extends Node

## Regression harness for the real-phone TL button failure.
##   godot --headless --path . --tl-button-hotfix-verify
##
## Proves that fixed Tagalog text resolves to a bundled OGG by stable ID,
## plays without the GGUF runtime, and NEVER reaches the platform TTS seam.

const MANIFEST := ("res://tools/tts_research/filipino_neural_eval/"
	+ "filipino_audio_manifest.json")
const FAIL_TEXT := ("Ang isang passenger ay patuloy na umuusad kapag ang isang bus "
	+ "ay biglang huminto dahil sa inertia.")
const FAIL_ID := "0c5a1b36f1ee8092"

class TTSRecorder extends RefCounted:
	var calls: Array[String] = []
	func available() -> bool: return true
	func speaking() -> bool: return false
	func paused() -> bool: return false
	func stop() -> void: pass
	func pause() -> void: pass
	func resume() -> void: pass
	func speak(text: String, _voice: String, _volume: int,
			_pitch: float, _rate: float) -> void:
		calls.append(text)

var _failures: int = 0
var _checks: int = 0
var _recorder := TTSRecorder.new()


func _check(ok: bool, label: String) -> void:
	_checks += 1
	print("  %s  %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		_failures += 1


func _ready() -> void:
	if "--tl-button-hotfix-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== TL Button Hotfix Verification ===")
	var was_enabled := AudioManager.voxcpm_enabled()
	AudioManager.set_voxcpm_enabled(false)   # simulate a phone with no model
	AudioManager.set_tts_output_for_testing(_recorder)
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	var entries: Array = doc.get("entries", [])
	var term := ""
	var definition := ""
	for item in entries:
		var d: Dictionary = item
		if str(d.get("id", "")) == FAIL_ID:
			_check(str(d.get("spoken_text", "")) == VoiceText.speakable(FAIL_TEXT, "tl"),
				"failing example maps to the exact approved ID %s" % FAIL_ID)
		if term.is_empty() and str(d.get("kind", "")) == "term":
			term = str(d.get("spoken_text", ""))
		if definition.is_empty() and str(d.get("kind", "")) == "definition":
			definition = str(d.get("spoken_text", ""))

	_check(VoiceCorpus.filipino_id(VoiceText.speakable(FAIL_TEXT, "tl")) == FAIL_ID,
		"stable ID derived at runtime matches the manifest ID")

	_cases([
		["exact failing TL example", FAIL_TEXT, "tl", FAIL_ID],
		["Tagalog vocabulary word", term, "tl", ""],
		["Tagalog definition", definition, "tl", ""],
		# A REAL screen text: the Inertia definition as the glossary shows it
		# (terms.json s1_inertia). The sentence this case used before,
		# "The tendency of an object to resist changes in its state of motion
		# or rest.", is the second half of a bilingual LESSON line; no screen
		# ever speaks it alone, so no clip exists for it by design - and the
		# lesson line itself is covered by the corpus as a whole line.
		["English definition",
			"The natural tendency of an object to resist any change in its "
			+ "state of rest or uniform motion.",
			"en", ""],
	])

	# A second press after stopping must play the same clip again.
	AudioManager.stop_speech()
	_recorder.calls.clear()
	_check(AudioManager.speak(FAIL_TEXT, "tl"), "repeated playback starts")
	_check(_recorder.calls.is_empty(), "repeated playback makes no TTS request")
	AudioManager.stop_speech()
	_check(not AudioManager.is_speaking(), "stop leaves no player running")
	AudioManager.cancel_pending_speech("navigation")
	_check(not AudioManager.is_speaking(), "scene-transition cancellation leaves no player")

	AudioManager.restore_tts_output()
	AudioManager.set_voxcpm_enabled(was_enabled)
	print("checks: %d   failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("TL_BUTTON_HOTFIX_OK")
		get_tree().quit(0)
	else:
		print("TL_BUTTON_HOTFIX_FAILED")
		get_tree().quit(1)


func _cases(cases: Array) -> void:
	for entry in cases:
		var label := str(entry[0])
		var raw := str(entry[1])
		var lang := str(entry[2])
		var expected_id := str(entry[3])
		var spoken := VoiceText.speakable(raw, lang)
		var id := VoiceCorpus.filipino_id(spoken)
		if expected_id != "":
			_check(id == expected_id, "%s: ID %s" % [label, id])
		var path := "res://assets/audio/voice/" + (
			"tl_" + id + ".ogg" if lang == "tl" else VoiceCorpus.clip_for(spoken, lang))
		_check(ResourceLoader.exists(path), "%s: audio resource exists" % label)
		var clip: AudioStream = VoiceCorpus.stream_for(spoken, lang)
		_check(clip != null, "%s: audio resource loads" % label)
		_recorder.calls.clear()
		var ok := AudioManager.speak(raw, lang)
		_check(ok, "%s: playback starts" % label)
		_check(_recorder.calls.is_empty(), "%s: no system TTS request" % label)
		AudioManager.stop_speech()
