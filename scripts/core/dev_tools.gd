extends Node

## Single entry point for the development test harnesses.
##
## Previously each harness (flow test, runtime verify, capture QA, layout
## audit, input diagnostic, ad-hoc capture) was its own autoload, which meant
## every one of them was compiled and shipped in the release APK even though
## none of them ever ran without a command-line flag.
##
## This node replaces all six. In a normal run it finds no flag, disables
## itself and costs nothing. With a flag it loads the requested harness
## script on demand, so the test code is the only thing that pays for itself
## when it is actually used.
##
## Run a harness:
##   godot --path <project> --headless --test-flow
##   godot --path <project> --headless --verify-sim
##   godot --path <project> --headless --verify-visuals
##   godot --path <project> --headless --camera-verify
##   godot --path <project> --headless --layout-check
##   godot --path <project> --headless --runtime-verify
##   godot --path <project> --headless --audio-verify
##   godot --path <project> --headless --input-diag
##   godot --path <project> --headless --keystore-verify
##   godot --path <project> --perf-probe --perf-label=before   (needs a window)
##   godot --path <project> --capture-qa
##   godot --path <project> --capture-scene res://scenes/law_select/law_select.tscn
##   godot --path <project> --headless --audit-cell=first:sim
##
## `--capture-qa` needs a real window: it reads the viewport texture.
##
## `tools/audit_driver.ps1` runs the stability audit one cell per process and
## treats a missing `AUDIT_RESULT` line as a crash, which is the only way to
## tell a raised error apart from a dead app.

## Command-line flag -> harness script. The first flag found on the command
## line decides what runs, so a single run never starts two harnesses that
## would both fight over the window.
const HARNESSES := {
	"--test-flow": "res://scripts/qa/verify/flow_test.gd",
	"--verify-sim": "res://scripts/qa/verify/sim_verify.gd",
	# The client simulation update: the new Sessions 3-5 playground, the three
	# Session 6 activities, the Session 8 FBD checker and the Session 7
	# Interaction Check.
	"--client-verify": "res://scripts/qa/verify/client_update_verify.gd",
	# Needs a real window: saves the client-update screenshots for the log.
	"--client-capture": "res://scripts/qa/capture/client_capture.gd",
	"--verify-visuals": "res://scripts/qa/verify/visual_verify.gd",
	"--camera-verify": "res://scripts/qa/verify/camera_verify.gd",
	"--runtime-verify": "res://scripts/qa/verify/runtime_verify.gd",
	# The SEE BADGE experience: every badge tile, the earned and locked boards,
	# CLOSE, the Android Back path, and the proof that nothing is awarded.
	"--badge-detail-verify": "res://scripts/qa/verify/badge_detail_verify.gd",
	# The simulation sound design: real lab scenes, real dispatch logs, loop
	# start/stop, impact classification, mute and persistence.
	"--audio-verify": "res://scripts/qa/verify/audio_verify.gd",
	"--profile-sync-verify": "res://scripts/qa/verify/profile_sync_verify.gd",
	"--profile-sync-live": "res://scripts/qa/verify/profile_sync_live.gd",
	"--keystore-verify": "res://scripts/qa/verify/keystore_verify.gd",
	"--capture-qa": "res://scripts/qa/capture/capture_qa.gd",
	# The SEE BADGE interactive session: the real app, real navigation, real
	# tile presses, and the required screenshots at 1280x720 and 800x480.
	"--badge-session": "res://scripts/qa/capture/badge_session_capture.gd",
	"--layout-check": "res://scripts/qa/verify/layout_check.gd",
	# The question-visibility probe: the real question label and its size chain
	# at each phone viewport (scripts/qa/probes/quiz_question_probe.gd).
	"--quiz-question-probe": "res://scripts/qa/probes/quiz_question_probe.gd",
		"--review-wrong-probe": "res://scripts/qa/probes/review_wrong_probe.gd",
	"--review-wrong-probe2": "res://scripts/qa/probes/review_wrong_probe2.gd",
	"--input-diag": "res://scripts/qa/verify/input_diag.gd",
	# `--probe` used to point at `scripts/core/probe.gd`, which does not exist:
	# the flag silently exited 2 with "could not load harness". It is now the
	# desktop frame-time probe, which is the only performance instrument the
	# project has (every other harness is headless and cannot draw).
	"--perf-probe": "res://scripts/qa/probes/perf_probe.gd",
	# The voice corpus export. It is a harness for the same reason the others
	# are: `ContentDB` reads the localisation AUTOLOAD's language, so it has
	# to run inside the real tree rather than as a `--script`.
	"--voice-export": "res://scripts/qa/verify/voice_corpus_export.gd",
	# The voice verification: every speakable string must have a bundled
	# clip, or the app falls back to the DEVICE's voice on that screen.
	"--voice-verify": "res://scripts/qa/verify/voice_verify.gd",
	# The QnVoice Filipino neural voice (GGUF runtime) integration.
	"--qnvoice-verify": "res://scripts/qa/verify/qnvoice_neural_verify.gd",
	# Tagalog vocabulary / narration routing and automatic model integrity.
	"--filipino-voice-verify": "res://scripts/qa/verify/filipino_voice_verify.gd",
	"--filipino-manifest": "res://scripts/core/filipino_manifest_export.gd",
	"--filipino-audio-verify": "res://scripts/qa/verify/filipino_audio_verify.gd",
	"--tl-button-hotfix-verify": "res://scripts/qa/verify/tl_button_hotfix_verify.gd",
	"--filipino-vocab-coverage": "res://scripts/qa/verify/filipino_vocab_coverage.gd",
	"--audio-mixing-verify": "res://scripts/qa/verify/audio_mixing_verify.gd",
	# The font-size setting: the four steps, the persistence across a
	# restart, the dynamic controls, and the proof that nothing in the
	# project sets a font size without asking the scale.
	"--font-verify": "res://scripts/qa/verify/font_scale_verify.gd",
	# The game UI layer: the stage tiles, the player banner, the physics
	# decoration, reduced motion, and the hub's five doors at both the GT 7T's
	# viewport and the short stress frame.
	"--game-ui-verify": "res://scripts/qa/verify/game_ui_verify.gd",
	"--motion-record": "res://scripts/qa/probes/motion_record.gd",
	"--vocab-voice-probe": "res://scripts/qa/probes/vocab_voice_probe.gd",
	# Interaction abuse of every simulation screen: control sweep, transport
	# cycles, rapid taps, Android Back, overlapping labs, reopen cycles, long
	# runs, and an orphan/leak check (scripts/qa/stress/sim_stress.gd).
	"--sim-stress": "res://scripts/qa/stress/sim_stress.gd",
	# The simulation modals: the completion board, pause board and exit
	# confirmation photographed and measured at five viewports, in both
	# languages (scripts/qa/capture/sim_modal_capture.gd).
	"--sim-modals": "res://scripts/qa/capture/sim_modal_capture.gd",
	# The simulation CONTINUE navigation check: complete each Law, press the
	# real CONTINUE button, prove the CHOICES hub (not SELECT A LAW) appears,
	# and photograph before/after (scripts/qa/capture/sim_continue_capture.gd).
	"--sim-continue-nav": "res://scripts/qa/capture/sim_continue_capture.gd",
}

## The stability audit is matched by PREFIX rather than by exact flag, because
## its whole argument is the cell: `--audit-cell=first:sim`, `--audit-cell=leak`.
const AUDIT_FLAG_PREFIX := "--audit-cell"

## The layout diagnostic: the control tree of one scene at one resolution,
## with the rect every control ended up at. Matched by PREFIX.
const MEASURE_FLAG_PREFIX := "--measure="

## debug_capture.gd gates on its own `--capture-*` options rather than a
## single flag, so it is matched by prefix.
const CAPTURE_FLAG_PREFIX := "--capture-"

func _ready() -> void:
	# Content regeneration is a one-shot writer, not a harness: it has no report
	# and it must not fall through into a normal run afterwards.
	#
	# It no longer regenerates anything. The concept pool is EXTRACTED from the
	# curriculum document, not generated, so there is nothing to write: the old
	# writer would have replaced the 57 official entries with invented ones.
	# The flag is kept so the old command fails loudly instead of quietly
	# damaging the shipped content.
	if OS.get_cmdline_args().has("--build-concepts"):
		var ok: bool = ConceptBook.write_json()
		print("concepts.json is NOT regenerated: the pool is extracted from the "
			+ "curriculum document, and the writer refuses to overwrite it "
			+ "(ok=%s)" % ["ok" if ok else "FAILED"])
		get_tree().quit(1)
		return
	var script_path := _requested_harness()
	if script_path == "":
		set_process(false)
		return
	# Harnesses drive the real GameState and really do bank XP, unlock laws and
	# mark labs complete. Point persistence at memory first, so a run's verdict
	# cannot depend on what the last run - or the developer's own play session -
	# left in `user://`. See SaveStore.begin_isolated.
	SaveStore.begin_isolated()
	# The profile has its own file and `reset_progress()` clears it, so a capture
	# or a static test that seeds a profile must not be pointed at a developer's
	# real `user://student_profile.json`. See `ProfileStore.begin_isolated`.
	ProfileStore.begin_isolated()
	# `identity.json` is isolated for the same reason. No harness may overwrite
	# the learner's own device uid with a test value: the uid is random, so a
	# harness that wrote one would destroy the identity it was testing against,
	# irreversibly.
	#
	# No harness needs to persist identity: every value is set once and then read
	# back within the run. See the note on `GameState._identity_isolated`.
	GameState.begin_isolated()
	# The student-profile INDEX is derived state (the list of students on this
	# device), and a harness must not leave one in a developer's real profile
	# folder. Every harness therefore points it at a scratch file; the profile
	# harness and the runtime verification point it at their own.
	Profiles.set_index_path_override("user://__harness_profile_index.json")
	# NOTE: `AttemptStore` is deliberately NOT isolated here.
	#
	# `_verify_official_results_ui` runs after the guarded persistence section
	# and has to force a real write failure to prove the Results screen warns -
	# so it needs the on-disk path. Isolating it breaks that check.
	#
	# The consequence is that a harness section calling `AttemptStore.clear()`
	# after the guard has restored still deletes `attempts.json`. That is a known
	# pre-existing hazard, not a reason to silently weaken a passing check; it is
	# tracked for a follow-up fix.
	GameState.load_game()
	var script: Script = load(script_path)
	if script == null:
		push_error("DevTools: could not load harness '%s'." % script_path)
		set_process(false)
		# A harness that will not compile must not fall through into a normal
		# run: headless would then sit on the splash screen forever with no
		# report, which is indistinguishable from a hang. Exit non-zero so a
		# caller can tell "broken harness" from "harness ran and failed".
		get_tree().quit(2)
		return
	if not script.can_instantiate():
		push_error("DevTools: harness '%s' does not compile." % script_path)
		set_process(false)
		get_tree().quit(2)
		return
	var harness := Node.new()
	harness.name = script_path.get_file().get_basename().to_pascal_case()
	harness.set_script(script)
	add_child(harness)

## The harness the command line asked for, or "" for a normal run.
##
## Both lists are searched: the engine's own arguments, and the ones that
## come after a `--`. On Android the arguments arrive through the launch
## intent, and which list they land in depends on how the app was started -
## so a harness flag has to be found in either of them.
func _requested_harness() -> String:
	for arg in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		var a := str(arg)
		if HARNESSES.has(a):
			return str(HARNESSES[a])
		if a.begins_with(AUDIT_FLAG_PREFIX):
			return "res://scripts/qa/audit/stability_audit.gd"
		if a.begins_with(MEASURE_FLAG_PREFIX):
			return "res://scripts/qa/probes/measure_probe.gd"
		if a.begins_with(CAPTURE_FLAG_PREFIX):
			return "res://scripts/qa/capture/debug_capture.gd"
	return ""
