extends Node

## Verifies the bundled Filipino pronunciation bank — FULL coverage.
##
##   godot --headless --path . --filipino-audio-verify
##
## This is the application-wide gate. It checks the build-time target
## manifest against the ACTUAL shipped resources and the in-app voice
## manifest, so a missing recording is reported by ID instead of being
## silently replaced with an English clip or device TTS.
##
## Required results (every one must be zero except coverage):
##   fixed Tagalog targets mapped ........ 100%
##   missing fixed Tagalog targets ....... 0
##   missing manifest resources .......... 0
##   missing packaged OGG files .......... 0
##   invalid or unloadable OGG files ..... 0
##   incorrect English fallback .......... 0
##   fixed Tagalog requiring Android TTS . 0
##   unregistered bundled Filipino OGG ... 0
##
## There is no scoped/partial mode: generation must reach every target
## before this gate can pass.

const MANIFEST := ("res://tools/tts_research/filipino_neural_eval/"
	+ "filipino_audio_manifest.json")
const VOICE_MANIFEST := "res://data/voice_manifest.json"
const CLIP_DIR := "res://assets/audio/voice/"

var _failures: int = 0
var _checks: int = 0


func _ready() -> void:
	if "--filipino-audio-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		if _failures <= 40:
			print("  FAIL  %s" % label)


func _run() -> void:
	print("\n=== Bundled Filipino Audio Verification (full coverage) ===")
	if not FileAccess.file_exists(MANIFEST):
		print("FAIL: no target manifest — run the Filipino manifest builder first")
		get_tree().quit(1)
		return
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	var all_entries: Array = doc.get("entries", [])
	_check(all_entries.size() > 0, "manifest has fixed Tagalog targets")
	_check(int(doc.get("target_count", 0)) == all_entries.size(),
		"manifest target_count matches entries")
	print("  fixed Tagalog targets: %d" % all_entries.size())

	# Every target must resolve to its own bundled recording. A Filipino
	# request must never resolve to an English clip (`v_en_*`) and must never
	# need the platform TTS seam.
	var missing: Array[String] = []
	var unloadable: Array[String] = []
	var unmapped: Array[String] = []
	var english_fallback: Array[String] = []
	var needs_tts: Array[String] = []
	var registered_files: Dictionary = {}
	for item in all_entries:
		var d: Dictionary = item
		var id := str(d.get("id", ""))
		var audio := str(d.get("audio", ""))
		var spoken := str(d.get("spoken_text", ""))
		var on_disk := not audio.is_empty() and FileAccess.file_exists(audio)
		if not on_disk:
			missing.append(id)
			continue
		# A freshly written OGG has no `.import` yet, and Godot cannot load it
		# until it has imported. That is a packaging state, not a broken file,
		# so existence is checked separately from loadability.
		var loaded_ok := ResourceLoader.exists(audio)
		if loaded_ok:
			var stream: Resource = load(audio)
			loaded_ok = stream is AudioStream
		if not loaded_ok:
			unloadable.append(id)
		var clip := VoiceCorpus.clip_for(spoken, "tl")
		if clip.is_empty() or not clip.begins_with("tl_"):
			unmapped.append(id)
		elif clip.begins_with("v_en_"):
			english_fallback.append(id)
		else:
			registered_files[clip] = true

	# Route check: with the on-device neural engine disabled (exactly the
	# phone this APK targets), a fixed Tagalog line must plan as "bundled".
	var was_enabled := AudioManager.voxcpm_enabled()
	AudioManager.set_voxcpm_enabled(false)
	for item in all_entries:
		var d: Dictionary = item
		var spoken := str(d.get("spoken_text", ""))
		var plan: Array = AudioManager.speech_plan(spoken, "tl")
		if plan.is_empty():
			needs_tts.append(str(d.get("id", "")))
			continue
		for entry in plan:
			var route := str((entry as Dictionary).get("route", ""))
			if route != "bundled":
				needs_tts.append(str(d.get("id", "")))
				break
	AudioManager.set_voxcpm_enabled(was_enabled)

	# Every bundled tl_*.ogg on disk must be loadable AND registered, so the
	# package can never ship an orphan recording the lookup cannot reach.
	var disk_files: Dictionary = {}
	var disk_bad := 0
	var da := DirAccess.open(CLIP_DIR)
	if da != null:
		for file in da.get_files():
			if file.begins_with("tl_") and file.ends_with(".ogg"):
				disk_files[file] = true
				var path := CLIP_DIR + file
				if ResourceLoader.exists(path) and not (load(path) is AudioStream):
					disk_bad += 1
	var unregistered: Array[String] = []
	for file in disk_files.keys():
		if not registered_files.has(file):
			unregistered.append(str(file))

	print("  missing packaged OGG:        %d" % missing.size())
	print("  unloadable OGG:              %d" % (unloadable.size() + disk_bad))
	print("  unmapped targets:            %d" % unmapped.size())
	print("  incorrect English fallback:  %d" % english_fallback.size())
	print("  fixed targets needing TTS:   %d" % needs_tts.size())
	print("  bundled OGG on disk:         %d" % disk_files.size())
	print("  unregistered bundled OGG:    %d" % unregistered.size())

	_check(missing.is_empty(), "missing fixed Tagalog targets = 0 (%d)" % missing.size())
	_check(unloadable.is_empty() and disk_bad == 0,
		"invalid or unloadable OGG = 0 (%d)" % (unloadable.size() + disk_bad))
	_check(unmapped.is_empty(), "every fixed target maps to a Filipino clip (%d unmapped)" % unmapped.size())
	_check(english_fallback.is_empty(), "no fixed Tagalog uses an English clip (%d)" % english_fallback.size())
	_check(needs_tts.is_empty(), "no fixed Tagalog requires system TTS (%d)" % needs_tts.size())
	_check(unregistered.is_empty(), "no unregistered bundled Filipino OGG (%d)" % unregistered.size())
	if not missing.is_empty():
		print("  missing IDs: %s" % ", ".join(missing.slice(0, 30)))
	if not unmapped.is_empty():
		print("  unmapped IDs: %s" % ", ".join(unmapped.slice(0, 30)))
	if not needs_tts.is_empty():
		print("  TTS-dependent IDs: %s" % ", ".join(needs_tts.slice(0, 30)))
	if not unregistered.is_empty():
		print("  unregistered files: %s" % ", ".join(unregistered.slice(0, 30)))

	# English content must still use the original English bank.
	var en := "The natural tendency of an object to resist any change in its state of rest or uniform motion."
	var en_plan: Array = AudioManager.speech_plan(en, "en")
	_check(en_plan.size() == 1 and str((en_plan[0] as Dictionary).get("lang", "")) == "en",
		"English definition stays in English")
	if en_plan.size() == 1:
		var en_clip := VoiceCorpus.clip_for(str((en_plan[0] as Dictionary).get("text", "")), "en")
		_check(en_clip.begins_with("v_en_"), "English definition keeps the bundled English clip")

	# Real playback and cancellation with the audio manager, on a clip that
	# exists. (The full plan check above already proved every target routes.)
	var ready_entry: Dictionary = {}
	for item in all_entries:
		var d: Dictionary = item
		if ResourceLoader.exists(str(d.get("audio", ""))):
			ready_entry = d
			break
	if not ready_entry.is_empty():
		var tl := str(ready_entry.get("spoken_text", ""))
		AudioManager.set_voxcpm_enabled(false)
		var played: bool = AudioManager.speak(tl, "tl")
		_check(played, "bundled Filipino audio plays with the neural voice disabled")
		AudioManager.stop_speech()
		_check(not AudioManager.is_speaking(),
			"stop_speech leaves no player running after playback")
		_check(played and AudioManager.speak(tl, "tl"),
			"repeated playback of the same bundled clip works")
		AudioManager.stop_speech()
		AudioManager.set_voxcpm_enabled(was_enabled)
		_check(not AudioManager.is_downloading_models(),
			"no model download is started for bundled playback")

	# The in-app manifest must agree with the target list.
	var vm: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string(VOICE_MANIFEST))
	var tl_registered := 0
	for clip in (vm.get("clips", {}) as Dictionary).values():
		if str((clip as Dictionary).get("lang", "")) == "tl":
			tl_registered += 1
	_check(tl_registered == all_entries.size(),
		"voice_manifest registers all %d Filipino clips (has %d)" %
		[all_entries.size(), tl_registered])

	var covered := all_entries.size() - missing.size()
	var pct := 100.0 if all_entries.is_empty() else 100.0 * covered / all_entries.size()
	print("  coverage: %.2f%% (%d/%d)" % [pct, covered, all_entries.size()])
	_check(missing.is_empty() and needs_tts.is_empty(),
		"fixed Tagalog coverage is 100%")
	print("checks: %d   failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("FILIPINO_AUDIO_OK")
		get_tree().quit(0)
	else:
		print("FILIPINO_AUDIO_FAILED")
		get_tree().quit(1)
