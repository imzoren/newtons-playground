extends Node

## Automated checks for the no-manual-import Filipino voice path.
##
##   godot --headless --path . --filipino-voice-verify
##
## These are routing/integrity checks, NOT a claim that Android playback works.
## They run on desktop, where the approved GGUFs are already present, so no
## download is started and no ~2 GB file is read during the test.

const Downloader := preload("res://scripts/audio/voxcpm2_model_downloader.gd")

var _failures: int = 0
var _checks: int = 0


func _ready() -> void:
	if "--filipino-voice-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	_checks += 1
	print("  %s  %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		_failures += 1


func _run() -> void:
	print("\n=== Filipino Voice / No-Manual-Import Verification ===")
	_check_routing()
	_check_download_pins()
	_check_integrity_gate()
	_check_licence_citation()
	print("checks: %d   failures: %d" % [_checks, _failures])
	if _failures == 0:
		print("FILIPINO_VOICE_OK")
		get_tree().quit(0)
	else:
		print("FILIPINO_VOICE_FAILED")
		get_tree().quit(1)


func _check_routing() -> void:
	var tl_def := "Likas na katangian ng katawan na labanan ang pagbabago sa estado ng galaw o tigil."
	var en_def := "The tendency of an object to resist changes in its state of motion or rest."

	var p: Array = AudioManager.speech_plan(tl_def, "tl")
	_check(p.size() == 1 and str(p[0].get("lang", "")) == "tl",
		"Tagalog definition is planned for the Filipino voice")
	# Fixed content is a bundled Filipino clip; dynamic text may still use the
	# development neural runtime. Neither may become an English recording.
	_check(p.size() == 1 and str(p[0].get("route", "")) != "platform",
		"Tagalog definition uses bundled Filipino audio or neural, never platform English")
	if p.size() == 1 and str(p[0].get("route", "")) == "bundled":
		_check(VoiceCorpus.clip_for(tl_def, "tl").begins_with("tl_"),
			"Bundled Filipino lookup never returns an English clip")

	# A single science loanword in a Tagalog vocabulary card must keep the
	# learner's requested Filipino voice, not fall to English by accident.
	p = AudioManager.speech_plan("Inertia", "tl")
	_check(p.size() == 1 and str(p[0].get("lang", "")) == "tl",
		"Tagalog vocabulary loanword keeps Filipino voice")

	# An untranslated row stored under a _tl field is still English content.
	p = AudioManager.speech_plan(en_def, "tl")
	_check(p.size() == 1 and str(p[0].get("lang", "")) == "en",
		"English definition in the TL column stays English")

	p = AudioManager.speech_plan([tl_def, en_def], "tl")
	_check(p.size() == 2 and str(p[0].get("lang", "")) == "tl"
		and str(p[1].get("lang", "")) == "en",
		"Mixed-language narration is routed per unit")

	p = AudioManager.speech_plan("Inertia | " + tl_def, "tl")
	_check(p.size() == 2 and str(p[0].get("lang", "")) == "en"
		and str(p[1].get("lang", "")) == "tl",
		"Bilingual EN|TL row picks the matching voice for each half")

	p = AudioManager.speech_plan(en_def, "en")
	_check(p.size() == 1 and str(p[0].get("lang", "")) == "en",
		"English lesson language is unchanged")
	_check(AudioManager.can_speak("tl"), "Filipino voice is reported as available")


func _check_download_pins() -> void:
	_check(Downloader.total_bytes() == 2080258482,
		"Download size matches the approved 2.08 GB model package")
	var sums_path := ProjectSettings.globalize_path(
		"res://tools/tts_research/filipino_neural_eval/models/candidate_c_voxcpm2/SHA256SUMS")
	var sums := ""
	if FileAccess.file_exists(sums_path):
		sums = FileAccess.get_file_as_string(sums_path)
	for entry in Downloader.FILES:
		var name := str(entry.get("name", ""))
		var sha := str(entry.get("sha256", ""))
		_check(sums.contains(sha + "  " + name),
			"Pinned SHA-256 for %s matches the package SHA256SUMS" % name)
		var size := int(entry.get("size", 0))
		_check(size > 0, "Pinned byte size for %s is present" % name)


func _check_integrity_gate() -> void:
	var dir := ProjectSettings.globalize_path("user://__voice_verify_tmp")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("integrity.bin")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_check(false, "cannot create integrity fixture")
		return
	f.store_buffer("Magandang araw!".to_utf8_buffer())
	f.close()
	var bytes := "Magandang araw!".to_utf8_buffer()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var good := ctx.finish().hex_encode()
	_check(Downloader.verify_file(path, bytes.size(), good) == "",
		"verify_file accepts an exact-size, exact-hash file")
	_check(Downloader.verify_file(path, bytes.size() + 1, good) != "",
		"verify_file rejects a wrong byte count")
	_check(Downloader.verify_file(path, bytes.size(), "0".repeat(64)) != "",
		"verify_file rejects a checksum mismatch")
	DirAccess.remove_absolute(path)


func _check_licence_citation() -> void:
	var settings := FileAccess.get_file_as_string(
		"res://scenes/settings/settings.gd")
	_check(settings.contains("10.5281/zenodo.24022272"),
		"Required QnVoice citation is shipped in the app's About screen")
