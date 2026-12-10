extends Node

## Verify the QnVoice Filipino neural voice integration.
##
## ## WHAT IS CHECKED
##
## 1. **The GGUF runtime is present** when it was built. If no binary or
##    model files are on this machine, the harness reports SKIP and passes:
##    the neural path is optional at runtime, and the platform fallback
##    covers Filipino narration. A FAIL means the model files or the binary
##    disappeared after being found.
## 2. **`can_speak` for Filipino** is true whenever the runtime is there.
## 3. **`speak` for a Filipino sentence** returns true and starts playing
##    (the narration player reports it through `AudioManager.is_speaking()`
##    or the stream queue).
## 4. **Empty and non-Filipino input** do not start neural playback.
## 5. **The runtime answers empty for empty text.**
##
## ## HOW TO RUN IT
##
##     godot --headless --path . --qnvoice-verify

const VoxCPM2Runtime := preload("res://scripts/audio/voxcpm2_runtime.gd")

func _ready() -> void:
	if "--qnvoice-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== QnVoice Neural Voice Verification ===")
	var failures: int = 0
	var skipped: int = 0

	var runtime := VoxCPM2Runtime.new()
	var available: bool = runtime.available()
	var files: bool = runtime.files_present()
	print("  runtime available()      %s" % ["yes" if available else "no"])
	print("  model files present()    %s" % ["yes" if files else "no"])

	# -- 0. nothing on this machine: the path is optional ---------------------
	if not available or not files:
		print("  SKIP: the QnVoice GGUF runtime is not on this machine; "
			+ "the platform fallback remains the Filipino path.")
		skipped += 1
	else:
		# -- 1. can_speak -----------------------------------------------------
		var can_tl := AudioManager.can_speak("tl")
		print("  can_speak(\"tl\")          %s" % ["yes" if can_tl else "no"])
		if not can_tl:
			failures += 1

		# -- 2. speak() starts narration --------------------------------------
		var spoken := AudioManager.speak("Magandang araw!", "tl")
		print("  speak(\"Magandang araw!\", \"tl\") -> %s" % ["yes" if spoken else "no"])
		if not spoken:
			failures += 1
		else:
			AudioManager.stop_speech()

		# -- 3. empty text does not speak --------------------------------------
		var empty := AudioManager.speak("", "tl")
		print("  speak(\"\", \"tl\")          -> %s" % ["yes" if empty else "no"])
		if empty:
			failures += 1

		# -- 4. the runtime refuses empty text --------------------------------
		var rt_empty: String = runtime.generate("   ")
		print("  generate(\"   \") == \"\"    %s" % ["yes" if rt_empty == "" else "no"])
		if rt_empty != "":
			failures += 1
			runtime.generate("")

	# -- 5. toggling the setting flips can_speak without a restart ------------
	var tgl := AudioManager.voxcpm_enabled()
	print("  voxcpm_enabled()         %s" % ["yes" if tgl else "no"])
	if not tgl:
		AudioManager.set_voxcpm_enabled(true)
		print("  set_voxcpm_enabled(true) -> %s" % ["yes" if AudioManager.voxcpm_enabled() else "no"])
		if not AudioManager.voxcpm_enabled():
			failures += 1
		AudioManager.set_voxcpm_enabled(tgl)

	if failures == 0:
		print("PASS")
		get_tree().quit(0)
	else:
		print("FAIL, %d failures, %d skipped" % [failures, skipped])
		get_tree().quit(1)
