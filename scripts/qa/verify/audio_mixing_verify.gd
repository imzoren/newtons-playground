extends Node

## Verifies smooth music ducking, consistent speech gain and restoration.
##   godot --headless --path . --audio-mixing-verify

var _failures: int = 0
var _checks: int = 0


func _check(ok: bool, label: String) -> void:
	_checks += 1
	print("  %s  %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		_failures += 1


func _ready() -> void:
	if "--audio-mixing-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _run() -> void:
	print("\n=== Audio Mixing Verification ===")
	var resting := -9.0
	AudioManager.set_music_enabled(true)
	AudioManager.set("_music_base_db", resting)
	AudioManager.set("_resting_music_base_db", resting)
	AudioManager.set("_ducked", false)
	AudioManager.set("_duck_ramping", false)

	AudioManager.duck_music(true)
	_check(float(AudioManager.get("_duck_target")) < resting,
		"ducking lowers the target below resting")
	_check(absf(float(AudioManager.get("_duck_target")) -
		(resting + linear_to_db(0.12))) < 0.05,
		"ducked target ~= 12% of normal volume (~-18.4 dB)")
	_check(bool(AudioManager.get("_duck_ramping")),
		"ducking ramps smoothly, not an instant jump")
	_check(float(AudioManager.get("_duck_sec")) >= 0.20
		and float(AudioManager.get("_duck_sec")) <= 0.35,
		"duck transition ~200-350 ms")
	await _frames(40)
	var ducked: float = float(AudioManager.get("_music_base_db"))
	_check(ducked < resting - 10.0, "bed reaches a clearly quieter level")
	_check(float(AudioManager.get("_resting_music_base_db")) == resting,
		"resting level is remembered")

	# Consecutive speech segments keep the bed ducked.
	AudioManager.duck_music(true)
	_check(bool(AudioManager.get("_ducked")),
		"consecutive segments stay ducked")
	_check(float(AudioManager.get("_resting_music_base_db")) == resting,
		"consecutive segments do not lose the resting level")
	AudioManager.duck_music(false)
	_check(absf(float(AudioManager.get("_duck_target")) - resting) < 0.01,
		"restoration targets the exact previous level")
	_check(float(AudioManager.get("_duck_sec")) >= 0.40
		and float(AudioManager.get("_duck_sec")) <= 0.60,
		"restoration ~400-600 ms")
	await _frames(120)
	_check(absf(float(AudioManager.get("_music_base_db")) - resting) < 0.1,
		"music restores to previous volume after speech")
	_check(not bool(AudioManager.get("_duck_ramping")), "restoration ramp finishes")
	_check(not bool(AudioManager.get("_ducked")), "not left marked ducked")

	# Cancellation / scene transition restores music.
	AudioManager.duck_music(true)
	await _frames(20)
	AudioManager.set("_voice_queue", [null])
	AudioManager.stop_speech("navigation")
	await _frames(120)
	_check(absf(float(AudioManager.get("_music_base_db")) - resting) < 0.1,
		"cancellation/scene transition restores music")
	_check(not bool(AudioManager.get("_ducked")),
		"cancellation clears ducked state")

	# Music disabled in Settings must not be re-enabled by restoration.
	AudioManager.set_music_enabled(false)
	AudioManager.duck_music(true)
	AudioManager.duck_music(false)
	await _frames(40)
	_check(not AudioManager.music_enabled, "music-disabled setting preserved")
	AudioManager.set_music_enabled(true)

	# Consistent English vs Filipino gain.
	AudioManager.set_voxcpm_enabled(false)
	var en_text := "Inertia (Inertia): The tendency of an object to resist changes in its state of motion or rest."
	var tl_text := "Ang isang passenger ay patuloy na umuusad kapag ang isang bus ay biglang huminto dahil sa inertia."
	var was := AudioManager.speak(en_text, "en")
	_check(was, "English bundled speech starts")
	_check(absf(float(AudioManager.get("_voice_gain_db")) - (-1.0)) < 0.01,
		"English voice gain is safe and loud (-1 dB)")
	AudioManager.stop_speech()
	var tls := AudioManager.speak(tl_text, "tl")
	_check(tls, "Filipino bundled speech starts")
	_check(absf(float(AudioManager.get("_voice_gain_db")) - 0.0) < 0.01,
		"Filipino uses offline -16 LUFS clips without double-boosting at runtime")
	AudioManager.stop_speech()
	_check(not AudioManager.is_speaking(), "no speaker left running")
	await _frames(120)
	_check(absf(float(AudioManager.get("_music_base_db")) - resting) < 0.1,
		"music not left quiet after speech")

	print("checks: %d   failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("AUDIO_MIXING_OK")
		get_tree().quit(0)
	else:
		print("AUDIO_MIXING_FAILED")
		get_tree().quit(1)
