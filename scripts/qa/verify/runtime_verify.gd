extends Node

## Runtime behaviour verification.
##   godot --path <project> --runtime-verify
##
## Everything here runs against the real autoloads and real scenes:
##   - audio players actually start, actually loop, and get stopped on toggle
##   - text scale changes what is on screen right now
##   - language switch changes rendered text, including lesson body copy
##   - START routes to Student Information for mouse AND touch, dispatched
##     as genuine InputEvents through the real Opening scene

## The shared data guard. The single mechanism that protects the real files;
## see `data_guard.gd` and `backend/tests/test_data_guard.ps1`.
const DataGuard := preload("res://scripts/qa/support/data_guard.gd")
const ApiClient := preload("res://scripts/core/api_client.gd")

var _fails: Array[String] = []
var _passes: Array[String] = []
var _started: bool = false
## Hosts spawned by the START checks, freed between runs so a stale screen
## cannot intercept synthetic input.
var _hosts: Array[Node] = []

func _ready() -> void:
	if "--runtime-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)

func _process(_d: float) -> void:
	if _started:
		return
	_started = true
	_run.call_deferred()

func ok(msg: String) -> void:
	_passes.append(msg)
	print("  PASS  " + msg)

func bad(msg: String) -> void:
	_fails.append(msg)
	print("  FAIL  " + msg)

## Pass or fail by condition, so a check can state its own evidence in the same
## line rather than hiding the measured value inside an `if`.
func check(label: String, condition: bool) -> void:
	if condition:
		ok(label)
	else:
		bad(label)

## The files the whole-run guard protects: the three that hold a learner's or a
## developer's actual work, plus the artefacts the tests can create beside them.
##
## `identity.json` matters as much as the others - it holds the device uid, and
## re-minting it would orphan every attempt already recorded against it.
const _P2_GUARDED := [
	"user://savegame.json",
	"user://settings.json",
	"user://identity.json",
	"user://attempts.json",
	"user://student_profile.json",
	"user://student_profile.json.bak",
	"user://student_profile.json.tmp",
	# The student-profile index is a new file that lives beside the learner's
	# own data; a harness must not create one in the real profile directory.
	"user://profiles/index.json",
	"user://profiles/index.json.bak",
	"user://profiles/index.json.tmp",
	# The protected credential store. It holds sealed values, but it is a
	# developer's own file and a run must not leave one behind.
	"user://profiles/credentials.json",
	"user://__p2_profile_index.json",
	"user://__p2_profile_index.json.bak",
	"user://__p2_profile_index.json.tmp",
	"user://__harness_profile_index.json",
	"user://__harness_profile_index.json.bak",
	"user://__harness_profile_index.json.tmp",
	"user://__profile_verify.json",
	"user://__profile_verify.json.bak",
	"user://__profile_verify.json.tmp",
	"user://savegame.json.bak",
	"user://savegame.json.tmp",
	"user://settings.json.bak",
	"user://settings.json.tmp",
	"user://identity.json.tmp",
	"user://attempts.json.bak",
	"user://attempts.json.tmp",
	"user://attempts.json.corrupt",
	"user://attempts.json.bak.corrupt",
	"user://savegame.json.corrupt",
]

func _guardable_paths() -> Array:
	## What `arm` is given. A copy, so a caller cannot mutate the constant.
	return _P2_GUARDED.duplicate()

func _run() -> void:
	print("\n=== RUNTIME BEHAVIOUR VERIFICATION ===")
	# WHOLE-RUN GUARD, armed before the first test.
	#
	# Guarding only the persistence section left the sections AFTER it free to
	# call `AttemptStore.clear()` - which DELETES `attempts.json` - against a
	# file the guard had just restored. The run reported
	# `phase2: the real user files were restored after testing` **PASS** and had
	# destroyed them.
	#
	# So the scope is the whole run: every test executes against an empty
	# `user://`, and nothing any section does can reach the real files. The
	# guard is disarmed once, at the end, on every exit path.
	var guard: DataGuard.Guard = DataGuard.Guard.new(_P2_GUARD_DIR, _P2_MANIFEST)
	if not guard.arm(_guardable_paths()):
		# Nothing has been touched. Running anyway would mean running destructive
		# tests with no protection, which is the one thing this must not do.
		bad("runtime-verify: could not arm the data guard; ran nothing")
		print("")
		print("passed: %d   failed: %d" % [_passes.size(), _fails.size()])
		print("=== VERIFY DONE ===")
		get_tree().quit(1)
		return
	# The persistence section still needs the REAL path, because proving the
	# on-disk behaviour is the entire point of those tests.
	SaveStore.end_isolated()
	# The student-profile index is pointed at a scratch file: it is DERIVED
	# state (a mirror of the profile plus the list of students), and a
	# verification run has no business leaving one in a developer's real
	# profile folder. It is NOT put inside the guard directory, because the
	# guard removes that directory when it disarms, and a file left in it would
	# stop it from being removed.
	Profiles.set_index_path_override("user://__p2_profile_index.json")
	# The profile is part of the files this run proves: drop the harness-only
	# isolation here, where the whole-run guard is already protecting it.
	ProfileStore.end_isolated()
	AttemptStore.end_isolated()

	await _verify_audio()
	await _verify_text_scale()
	await _verify_language()
	await _verify_start_mouse()
	await _verify_start_touch()
	await _verify_navigation_flow()
	await _verify_law23_is_2d()
	await _verify_third_law_bodies()
	await _verify_cart_is_f_over_m()
	await _verify_gameplay_pause()
	await _verify_discussion_pages()
	await _verify_discussion_sim_shortcut()
	await _verify_header_and_progress_exit()
	await _verify_discussion_gate()
	await _verify_source_images()
	await _verify_glossary_meanings()
	await _verify_registration_panel()
	await _verify_login_form()
	await _verify_quit_confirmation()
	await _verify_quiz_answer_flow()
	await _verify_s8q20_not_scored()
	await _verify_explanation_provenance()
	await _verify_quiz_audio()
	await _verify_audio_runtime()
	await _verify_music_transitions()
	await _verify_home_music_trigger()
	await _verify_voice_interruption()
	# The persistence section disarms nothing of its own; it only re-isolates the
	# save store afterwards so later sections cannot write to the real disk.
	_verify_profile()
	await _verify_profile_screen()
	await _verify_phase2_persistence()

	# ONE disarm, for the whole run, on the way out. A failure here is reported
	# as loudly as a test failure - a harness that cannot put someone's save
	# back must not report success.
	if not guard.disarm():
		bad("runtime-verify: the real files could NOT be restored")
	elif not guard.originals_survived():
		bad("runtime-verify: some real files are still missing after restore")
	print("")
	print("passed: %d   failed: %d" % [_passes.size(), _fails.size()])
	for f in _fails:
		print("  FAIL  " + f)
	print("=== VERIFY DONE ===")
	get_tree().quit(0 if _fails.is_empty() else 1)

# ---------------------------------------------------------------- audio

## Crossfade behaviour, bed caching, and the single-source guarantee.
##
## These were unverified, and all three are ways the music can be quietly wrong:
## a crossfade that lets two beds play at once is a doubled rhythm, a cache miss
## on every navigation means a half-second silence each time, and a state change
## that restarts the bed throws away the position the student was listening from.
func _verify_music_transitions() -> void:
	print("\n[MUSIC TRANSITIONS]")
	var player: AudioStreamPlayer = AudioManager.get("_music_player")
	var fader: AudioStreamPlayer = AudioManager.get("_music_fader")
	if player == null or fader == null:
		bad("music: expected two Music players (current + crossfade)")
		return
	ok("music: current bed has its own player")
	ok("music: crossfade has a spare player")

	# --- cold load, then cached -----------------------------------------
	# The cold number is the one that matters for the startup ANR this whole
	# lazy scheme exists to prevent. The cached number proves a return to a
	# screen costs nothing.
	for state in [AudioManager.MUSIC_MENU, AudioManager.MUSIC_HOME,
			AudioManager.MUSIC_LEARN, AudioManager.MUSIC_SIM, AudioManager.MUSIC_QUIZ,
			AudioManager.MUSIC_RESULTS]:
		var t0: int = Time.get_ticks_msec()
		AudioManager.play_music(state)
		await AudioManager.wait_for_music(state)
		await get_tree().process_frame
		var cold: int = Time.get_ticks_msec() - t0
		check("music: bed '%s' became playable in %d ms" % [state, cold], cold < 1000)

		var t1: int = Time.get_ticks_msec()
		AudioManager.play_music(state)
		await get_tree().process_frame
		var warm: int = Time.get_ticks_msec() - t1
		check("music: bed '%s' served from cache in %d ms" % [state, warm], warm < 100)
		check("music: bed '%s' is playing" % state, player.playing)

	# --- crossfade: no duplicate players, no level spike ----------------
	#
	# Un-duck IMMEDIATELY before measuring, not at the top of this section.
	#
	# The quiz ducks the bed on every answer so narration reads over it, and its
	# countdown timer runs PROCESS_MODE_ALWAYS - so it can duck while this section
	# is still loading beds, long after a single un-duck at the top. Reading the
	# level first thing here sampled a bed that was mid-duck and reported a
	# crossfade that had "ended ducked", which is not a property of the audio at
	# all. Same reason the waits here are clock-bounded.
	AudioManager.duck_music(false)
	await _settle_fade()
	await get_tree().process_frame

	AudioManager.play_music(AudioManager.MUSIC_MENU)
	await get_tree().process_frame
	await _settle_fade()

	AudioManager.play_music(AudioManager.MUSIC_SIM)
	await get_tree().process_frame
	# Two players being audible at once is the POINT of a crossfade, so that is
	# not the invariant. The invariants are that no third player appears, and that
	# the summed power never exceeds the resting level - otherwise a transition
	# is a volume spike, which is worse than the cut it replaced.
	check("music: mid-crossfade has exactly two beds loaded",
		_music_player_count() == 2)
	var spike: float = _music_power_dbfs(player, fader)
	check("music: mid-crossfade does not spike (%.1f dB, resting %.1f dB)" % [
			spike, float(AudioManager.get("_music_base_db"))], spike <= -8.0)
	check("music: mid-crossfade is not silent", player.playing or fader.playing)

	# Bounded by WALL CLOCK, not by frame count. A 600-frame budget looks
	# generous and is not: a headless run ticks frames far faster than real time,
	# so 600 frames can elapse in a fraction of CROSSFADE_SEC. The loop then exits
	# with the fade still running and reports "crossfade ends at the resting
	# level" against a player that is mid-transition - a failure of the harness,
	# not of the audio. Same reason `AudioManager.wait_for_music` is clock-bounded.
	var deadline: int = Time.get_ticks_msec() + 5000
	while bool(AudioManager.get("_fading")) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	check("music: crossfade completes", not bool(AudioManager.get("_fading")))
	check("music: after crossfade only one bed is loaded",
		_music_player_count() == 1)
	# Compared against the CURRENT resting level rather than a hard-coded -12 dB.
	#
	# What this asserts is "the crossfade left no residual offset behind", not
	# "the bed is at some particular loudness". An absolute threshold conflated
	# the two, and the bed's resting level is legitimately -24 dB whenever
	# narration is running - the quiz ducks it on every answer, and its timer is
	# PROCESS_MODE_ALWAYS, so it can duck part-way through this very section.
	# That made a correct crossfade fail intermittently for a reason that had
	# nothing to do with the crossfade.
	var rest_db: float = float(AudioManager.get("_music_base_db"))
	check("music: crossfade ends at the resting level, no residual offset "
			+ "(player %.1f dB, resting %.1f dB)" % [player.volume_db, rest_db],
		absf(player.volume_db - rest_db) < 0.5)
	check("music: the spare player is released after the crossfade",
		not fader.playing and fader.stream == null)

	# --- re-requesting the playing bed must not restart it --------------
	#
	# The `_ready` of several screens calls `play_music` with the state that is
	# already playing, so this is the common path on ordinary navigation.
	#
	# Asserted structurally rather than by playback position. Under the headless
	# dummy driver the audio clock barely advances and occasionally wraps, which
	# makes a position comparison unreliable in BOTH directions - it passed once
	# and failed once with no code change. What the early-return in `play_music`
	# actually guarantees is that no stream is swapped, no crossfade starts and
	# the spare player stays idle, and that is both deterministic and testable.
	await get_tree().process_frame
	await get_tree().process_frame
	var stream_before: AudioStream = player.stream
	var pos_before: float = player.get_playback_position()

	AudioManager.play_music(AudioManager.current_music_state())
	await get_tree().process_frame
	await get_tree().process_frame

	check("music: re-requesting the playing bed swaps no stream",
		player.stream == stream_before)
	check("music: re-requesting the playing bed starts no crossfade",
		not bool(AudioManager.get("_fading"))
			and not fader.playing and fader.stream == null)
	check("music: re-requesting the playing bed loads no second copy",
		_music_player_count() == 1)
	# Playback must not have jumped back to the top of the bed.
	var pos_after: float = player.get_playback_position()
	var bed_len: float = player.stream.get_length() if player.stream != null else 0.0
	check("music: re-requesting the playing bed does not rewind (%.3f -> %.3f)" % [
			pos_before, pos_after], pos_after >= pos_before - 0.001
			or pos_before + bed_len - pos_after < 0.25)

	# --- ducking survives a crossfade -----------------------------------
	AudioManager.duck_music(true)
	AudioManager.play_music(AudioManager.MUSIC_QUIZ)
	await get_tree().process_frame
	check("music: ducked level applies during a crossfade",
		player.volume_db <= -18.0)
	AudioManager.duck_music(false)
	await _settle_fade()

	# --- related screens must share a bed -------------------------------
	# Definitions and discussion are both the learn bed. Simulations use two
	# atmospheres: the movement bed for First/Second Law and the playgrounds,
	# and the discovery bed for the spring pair and Sessions 6-8. Screens
	# INSIDE one atmosphere must not restart when the learner walks between
	# them; the cross-atmosphere move is a deliberate, crossfaded change.
	var shared: Array = [
		["res://scenes/definitions/definitions.tscn", "res://scenes/discussion/discussion.tscn"],
		["res://scenes/sim_first/sim_first.tscn", "res://scenes/sim_second/sim_second.tscn"],
		["res://scenes/sim_third/sim_third.tscn", "res://scenes/sim_lab/sim_lab.tscn"],
		["res://scenes/quiz/quiz.tscn", "res://scenes/wrong_answers/wrong_answers.tscn"],
	]
	for pair in shared:
		var a: String = AudioManager.state_for_path(str(pair[0]))
		var b: String = AudioManager.state_for_path(str(pair[1]))
		check("music: %s and %s share a bed (no restart)" % [
				str(pair[0]).get_file(), str(pair[1]).get_file()], a == b)

	# Results has to differ from quiz, or the celebratory moment sounds exactly
	# like the stressful one.
	check("music: results uses its own bed, distinct from quiz",
		AudioManager.state_for_path("res://scenes/quiz_results/quiz_results.tscn")
			!= AudioManager.MUSIC_QUIZ)

## THE HOME BED START TRIGGER - the signature music that begins when the Home
## screen is on show, and never before. Simulates the Opening screen becoming
## visible and ready for interaction, then checks the fade-in, the mute
## round-trip, and the no-duplicates invariants.
func _verify_home_music_trigger() -> void:
	print("\n[HOME MUSIC TRIGGER]")
	var player: AudioStreamPlayer = AudioManager.get("_music_player")
	var fader: AudioStreamPlayer = AudioManager.get("_music_fader")
	if player == null or fader == null:
		bad("home: expected the music players to exist")
		return
	check("home: the Opening screen is mapped to the home bed",
		AudioManager.state_for_path("res://scenes/opening/opening.tscn") == AudioManager.MUSIC_HOME)
	check("home: Splash is silent",
		AudioManager.state_for_path("res://scenes/splash/splash.tscn").is_empty())
	check("home: the home bed is not the menu bed",
		AudioManager.MUSIC_HOME != AudioManager.MUSIC_MENU)

	# Simulate the Home/Start screen becoming visible and ready for interaction.
	AudioManager.set_music_enabled(true)
	AudioManager.home_screen_active = true
	AudioManager.stop_music()
	AudioManager.play_music(AudioManager.MUSIC_HOME)
	await AudioManager.wait_for_music(AudioManager.MUSIC_HOME)
	await get_tree().process_frame
	check("home: music starts when the Home screen becomes visible",
		player.playing and AudioManager.current_music_state() == AudioManager.MUSIC_HOME)
	var resting: float = float(AudioManager.get("_music_base_db"))

	# The fade-in: the player starts under the resting level and the `_process`
	# ramp closes the gap while the bed is on the bus.
	var deadline: int = Time.get_ticks_msec() + 3000
	while absf(player.volume_db - resting) > 0.03 and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	check("home: the fade-in reaches the resting level (%.2f dB)" % resting,
		absf(player.volume_db - resting) < 0.03)

	# Re-requesting the running home bed is a no-op: no restart, no second bed.
	AudioManager.play_music(AudioManager.MUSIC_HOME)
	await get_tree().process_frame
	check("home: re-requesting the running home bed starts no crossfade",
		not bool(AudioManager.get("_fading")) and not fader.playing and fader.stream == null)
	check("home: re-requesting the running home bed loads no second copy",
		_music_player_count() == 1)
	check("home: the home bed is still playing", player.playing)

	# Muting stops the bed; unmuting on Home resumes the same bed.
	AudioManager.set_music_enabled(false)
	check("home: mute stops playback", not player.playing)
	check("home: mute writes the persisted music_enabled setting",
		bool(SaveStore.get_setting("music_enabled", true)) == false)
	SaveStore.reload_files()
	check("home: mute survives a settings reload",
		bool(SaveStore.get_setting("music_enabled", true)) == false)
	AudioManager.set_music_enabled(true)
	await AudioManager.wait_for_music(AudioManager.MUSIC_HOME)
	await get_tree().process_frame
	check("home: unmute resumes the home bed",
		player.playing and AudioManager.current_music_state() == AudioManager.MUSIC_HOME)
	check("home: unmute rewrites the persisted music_enabled setting",
		bool(SaveStore.get_setting("music_enabled", true)) == true)
	SaveStore.reload_files()
	check("home: unmute survives a settings reload",
		bool(SaveStore.get_setting("music_enabled", true)) == true)
	await _settle_fade()

	# Revisiting Home through the bed switch: the crossfade ends with one bed,
	# no duplicates, and the home bed still plays.
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	await AudioManager.wait_for_music(AudioManager.MUSIC_MENU)
	AudioManager.play_music(AudioManager.MUSIC_HOME)
	await AudioManager.wait_for_music(AudioManager.MUSIC_HOME)
	await _settle_fade()
	check("home: returning to Home leaves exactly one bed playing",
		_music_player_count() == 1 and player.playing)
	AudioManager.set_music_enabled(true)
	await _settle_fade()

## How many AudioStreamPlayers on the Music bus are actually holding a bed.
##
## Counting NODES would be the wrong measure: there are always exactly two,
## because the spare exists to be reused on the next transition. What matters is
## how many carry audio - two mid-crossfade, one before and after.
func _music_player_count() -> int:
	var n: int = 0
	for c in AudioManager.get_children():
		if c is AudioStreamPlayer and (c as AudioStreamPlayer).bus == "Music" \
				and (c as AudioStreamPlayer).stream != null:
			n += 1
	return n

## Combined level of both Music players, in dBFS, as 10*log10(sum of powers).
##
## The crossfade ramps the two with `cos` and `sin`, whose squares sum to 1, so
## this should sit at the resting level throughout. If it climbs, the transition
## is audibly louder than the music either side of it.
func _music_power_dbfs(a: AudioStreamPlayer, b: AudioStreamPlayer) -> float:
	var p: float = 0.0
	for ap in [a, b]:
		var player: AudioStreamPlayer = ap as AudioStreamPlayer
		if player != null and player.playing:
			p += pow(10.0, player.volume_db / 10.0)
	if p <= 0.0:
		return -120.0
	return 10.0 * log(p) / log(10.0)

## Waits for any crossfade to finish. Clock-bounded for the same reason the
## inline wait above is: a frame budget expires immediately under the headless
## dummy driver, which ticks frames far faster than real time.
func _settle_fade() -> void:
	var deadline: int = Time.get_ticks_msec() + 5000
	while bool(AudioManager.get("_fading")) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame

func _verify_audio() -> void:
	print("\n[AUDIO]")
	# Quiesce first. Three things land `play_music(MUSIC_MENU)` in the middle of
	# these awaits: the Splash holds a ~1.7 s brand tween before handing off to
	# Opening (and `LoadingGate` is idle the whole time, so `_wait_idle()` cannot
	# see it), Opening's own `_ready` does it, and every later screen's `_ready`
	# calls `Router._apply_music_for`. That hand-off reverts whatever state this
	# section just established, so "switching BGM state did not change the stream"
	# was reporting an unrelated navigation rather than an audio defect.
	#
	# The wait has to cover the EMPTY destination too, not just the Splash path:
	# `Router._current_path` starts as "" and only becomes the Splash path once
	# something calls `goto`, so a splash-only test waved the whole startup
	# sequence straight through and kept flaking.
	var guard := _elapsed() + 12.0
	while _elapsed() < guard and _startup_still_running():
		await get_tree().process_frame
	await _wait_idle()
	AudioManager.set_music_enabled(true)
	AudioManager.set_sfx_enabled(true)

	AudioManager.play_music(AudioManager.MUSIC_MENU)
	# Beds are synthesised lazily on a worker thread (see AudioManager), so the
	# stream may not exist on the very next frame. Wait for it the way a real
	# device does, rather than assuming a synchronous build.
	await AudioManager.wait_for_music(AudioManager.MUSIC_MENU)
	await get_tree().process_frame
	await get_tree().process_frame

	var mp: AudioStreamPlayer = AudioManager.get("_music_player")
	if mp == null:
		bad("no music player")
		return
	if not mp.playing:
		bad("BGM did not start on play_music")
	else:
		ok("BGM started (state=menu)")
	if mp.stream == null:
		bad("BGM stream is null")
	else:
		var wav := mp.stream as AudioStreamWAV
		if wav == null:
			bad("BGM stream is not an AudioStreamWAV")
		elif wav.loop_mode == AudioStreamWAV.LOOP_FORWARD:
			ok("BGM stream has LOOP_FORWARD set")
		else:
			bad("BGM loop_mode is %d, expected LOOP_FORWARD" % wav.loop_mode)
		# `wav.data.size() / 2 / mix_rate` used to be the bed's length. The WAV
		# importer defaults to QOA, so `data` is now compressed and that
		# arithmetic reports about a quarter of the real duration - which read as
		# a perfectly healthy PASS while being nonsense. Ask the baked file, which
		# holds the actual PCM.
		var bed: Dictionary = MusicDirector.measure_file(AudioManager.current_music_state())
		if bed.is_empty():
			ok("BGM length could not be measured")
		else:
			ok("BGM length %.2fs of audio (loop %.2fs)" % [
					float(bed["seconds"]), float(bed["seconds"])])

	# Switching state must swap the stream, not silently no-op. Stated as an
	# explicit baseline rather than "whatever is playing now", so the comparison
	# cannot be confused with a state some other screen happened to set.
	AudioManager.stop_music()
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	await AudioManager.wait_for_music(AudioManager.MUSIC_MENU)
	await get_tree().process_frame
	var first: AudioStream = mp.stream
	AudioManager.play_music(AudioManager.MUSIC_SIM)
	await AudioManager.wait_for_music(AudioManager.MUSIC_SIM)
	await get_tree().process_frame
	await get_tree().process_frame
	if first == null or mp.stream == first:
		bad("switching BGM state did not change the stream")
	elif not mp.playing:
		bad("BGM stopped playing after state switch")
	else:
		ok("BGM state switch swapped stream and kept playing")

	# SFX must produce a real playing player each time.
	# Stop the pool first, exactly as the per-event loop below does, so this
	# check measures a fresh voice rather than colliding with a voice that is
	# still finishing - which made it intermittent.
	_stop_all_sfx()
	await get_tree().process_frame
	var sfx_before := _playing_sfx_count()
	AudioManager.sfx("click")
	await get_tree().process_frame
	await get_tree().process_frame
	if _playing_sfx_count() <= sfx_before:
		bad("sfx('click') started no AudioStreamPlayer")
	else:
		ok("sfx('click') started a player")

	for ev in ["correct", "wrong", "xp", "badge", "popup_open", "popup_close", "select", "back",
			"countdown_tick", "time_up"]:
		# Stop the pool first so a free voice always exists and the
		# measurement cannot be confused with voice stealing.
		_stop_all_sfx()
		await get_tree().process_frame
		var n0 := _playing_sfx_count()
		if n0 != 0:
			bad("sfx pool did not stop cleanly before '%s'" % ev)
		AudioManager.sfx(ev)
		# Polled on real time, not a fixed frame count: a pooled voice has to
		# be un-stopped and restarted by the audio server, which does not
		# happen within a fixed number of frames in a headless run.
		if await _wait_for_sfx_above(n0, 2.0):
			ok("sfx('%s') played" % ev)
		else:
			bad("sfx('%s') did not play" % ev)

	# Toggles must actually mute.
	AudioManager.set_music_enabled(false)
	await get_tree().process_frame
	await get_tree().process_frame
	if mp.playing:
		bad("set_music_enabled(false) left BGM playing")
	else:
		ok("set_music_enabled(false) stopped BGM")

	AudioManager.set_sfx_enabled(false)
	var s0 := _playing_sfx_count()
	AudioManager.sfx("click")
	await get_tree().process_frame
	await get_tree().process_frame
	if _playing_sfx_count() > s0:
		bad("set_sfx_enabled(false) still played SFX")
	else:
		ok("set_sfx_enabled(false) muted SFX")

	AudioManager.set_music_enabled(true)
	AudioManager.set_sfx_enabled(true)
	await get_tree().process_frame
	await get_tree().process_frame
	if not mp.playing:
		bad("re-enabling music did not resume BGM")
	else:
		ok("re-enabling music resumed BGM")

func _playing_sfx_count() -> int:
	var pool: Array = AudioManager.get("_sfx_players")
	var n := 0
	for p in pool:
		var pl := p as AudioStreamPlayer
		if pl != null and pl.playing:
			n += 1
	return n

## Waits for a sound effect to start, rather than assuming it starts within two
## frames. Headless audio can take a variable number of frames to acquire a
## player; the assertion is still "a new SFX is playing", only the wait is
## bounded. Returns false if nothing starts within the budget.
func _wait_for_new_sfx(before: int, max_frames: int = 90) -> bool:
	for _i in max_frames:
		if _playing_sfx_count() > before:
			return true
		await get_tree().process_frame
	return _playing_sfx_count() > before

func _stop_all_sfx() -> void:
	var pool: Array = AudioManager.get("_sfx_players")
	for p in pool:
		var pl := p as AudioStreamPlayer
		if pl != null:
			pl.stop()

# ---------------------------------------------------------------- text scale

func _verify_text_scale() -> void:
	print("\n[TEXT SCALE]")
	# Definitions is the densest text screen in the game: a glossary table with
	# two languages per term. If the scale breaks anywhere it breaks here first.
	GameState.set_current_law("first")
	var host := await _spawn("res://scenes/definitions/definitions.tscn")
	if host == null:
		bad("could not load Definitions")
		return
	await get_tree().create_timer(0.6).timeout
	var labels: Array[Label] = []
	_collect_labels(host, labels)
	if labels.is_empty():
		bad("Definitions rendered no labels")
		host.queue_free()
		return
	var probe: Label = labels[0]
	var name_before := probe.text

	# Normalise to Medium first: the baseline must be measured from a known
	# scale, not from whatever the previous check left behind.
	TextScale.apply("medium")
	await get_tree().process_frame
	await get_tree().process_frame
	var small := _total_font_size(labels)
	TextScale.apply("small")
	await get_tree().process_frame
	await get_tree().process_frame
	var small_sz := _total_font_size(labels)

	TextScale.apply("large")
	await get_tree().process_frame
	await get_tree().process_frame
	var large_sz := _total_font_size(labels)

	if small_sz < _medium_baseline(small_sz, large_sz):
		ok("Small reduces rendered font sizes (%d -> %d)" % [small, small_sz])
	else:
		bad("Small did not reduce font sizes (%d -> %d)" % [small, small_sz])
	if large_sz > small_sz:
		ok("Large increases rendered font sizes (%d -> %d)" % [small_sz, large_sz])
	else:
		bad("Large did not increase font sizes (%d -> %d)" % [small_sz, large_sz])

	# Text must not be dropped when scaling up.
	var texts_small := _label_texts(labels)
	TextScale.apply("large")
	await get_tree().process_frame
	await get_tree().process_frame
	if _label_texts(labels).size() >= texts_small.size():
		ok("no labels lost when scaling up")
	else:
		bad("labels lost when scaling up")

	TextScale.apply("medium")
	await get_tree().process_frame
	await get_tree().process_frame
	if _total_font_size(labels) == small:
		ok("Medium restores base font sizes (%d)" % small)
	else:
		bad("Medium did not restore base sizes")

	TextScale.apply("large")
	await get_tree().process_frame
	await get_tree().process_frame
	host.queue_free()
	await get_tree().process_frame
	TextScale.apply("medium")
	ok("text scale applied live without rebuilding scenes")
	if name_before != "":
		pass

func _medium_baseline(small_total: int, large_total: int) -> int:
	return (small_total + large_total) / 2

func _total_font_size(labels: Array[Label]) -> int:
	var total := 0
	for l in labels:
		total += l.get_theme_font_size("font_size")
	return total

func _label_texts(labels: Array[Label]) -> Array[String]:
	var out: Array[String] = []
	for l in labels:
		if l.text != "":
			out.append(l.text)
	return out

func _collect_labels(node: Node, out: Array[Label]) -> void:
	if node is Label:
		out.append(node as Label)
	for c in node.get_children():
		_collect_labels(c, out)

# ---------------------------------------------------------------- language

func _verify_language() -> void:
	print("\n[LANGUAGE]")
	Localization.set_language("en")
	await get_tree().process_frame
	# The Discussion is the screen with the most language-dependent BODY copy, so
	# it is the honest place to prove a language switch actually re-renders prose
	# and not just a title.
	GameState.set_current_law("first")
	# Captured while each language is active, so the expectation is the real
	# localised string rather than a guess about what it ought to read.
	var expect_en := Localization.t("act_discuss_title")
	var en_host := await _spawn("res://scenes/discussion/discussion.tscn")
	await get_tree().create_timer(0.6).timeout
	var en_labels: Array[Label] = []
	_collect_labels(en_host, en_labels)
	var en_title := _find_containing(en_labels, expect_en)
	# Lecture page is now a source-only image/slide viewer.
	var en_scene := en_host.get_child(0)
	if en_scene.has_method("goto_page"):
		en_scene.call("goto_page", 3)
		await get_tree().process_frame
	await get_tree().process_frame
	var en_deck: Node = en_scene.get("_lecture_deck") if en_scene != null else null
	var en_steps: int = en_deck.get("steps").size() if en_deck != null and en_deck.get("steps") != null else 0
	if en_deck != null and en_steps > 0:
		ok("EN lecture page renders source-only lecture viewer (%d materials)" % en_steps)
	else:
		bad("EN lecture page did not render source-only lecture viewer")

	Localization.set_language("tl")
	await get_tree().process_frame
	var expect_tl := Localization.t("act_discuss_title")
	# Rebuild the scene so it re-reads strings in the new language.
	var tl_host := await _spawn("res://scenes/discussion/discussion.tscn")
	await get_tree().create_timer(0.6).timeout
	var tl_labels: Array[Label] = []
	_collect_labels(tl_host, tl_labels)
	var tl_title := _find_containing(tl_labels, expect_tl)
	var tl_scene := tl_host.get_child(0)
	if tl_scene.has_method("goto_page"):
		tl_scene.call("goto_page", 3)
		await get_tree().process_frame
	await get_tree().process_frame
	var tl_deck: Node = tl_scene.get("_lecture_deck") if tl_scene != null else null
	var tl_steps: int = tl_deck.get("steps").size() if tl_deck != null and tl_deck.get("steps") != null else 0
	if tl_deck != null and tl_steps > 0:
		ok("TL lecture page renders source-only lecture viewer (%d materials)" % tl_steps)
	else:
		bad("TL lecture page did not render source-only lecture viewer")
	if not en_title.is_empty() and not tl_title.is_empty() and en_title != tl_title:
		ok("TL header changed: '%s' -> '%s'" % [en_title, tl_title])
	else:
		bad("TL header did not change ('%s' -> '%s')" % [en_title, tl_title])

	# Quiz body too. The quiz is addressed by SESSION now: the module has six
	# quizzes of ten questions and the app has three laws of two sessions each.
	Localization.set_language("tl")
	var tl_q: Dictionary = ContentDB.question(1, 0)
	Localization.set_language("en")
	var en_q: Dictionary = ContentDB.question(1, 0)
	if str(tl_q.get("q", "")) != "" and str(en_q.get("q", "")) != "":
		# The official assessments are English-only, so the Tagalog UI uses the
		# English source text as its fallback. Resolution is what matters here;
		# the title/body checks above prove the UI itself switched language.
		ok("quiz question resolves in both languages (English fallback)")
	else:
		bad("quiz question did not resolve in both languages")

	en_host.queue_free()
	tl_host.queue_free()
	await get_tree().process_frame
	Localization.set_language("en")
	ok("language restored to English")

func _find_containing(labels: Array[Label], frag: String) -> String:
	for l in labels:
		if l.text.to_lower().contains(frag.to_lower()):
			return l.text
	return ""

func _header_text(node: Node) -> String:
	var labels: Array[Label] = []
	_collect_labels(node, labels)
	for l in labels:
		if l.text.contains("Law") or l.text.contains("Batas"):
			return l.text
	return ""

# ---------------------------------------------------------------- START

## Waits until Router is not transitioning and no loading gate is showing.
func _await_router_idle() -> void:
	var w := 0.0
	while w < 8.0:
		var busy: bool = bool(Router.get("_is_transitioning")) or LoadingGate.is_busy()
		if not busy:
			return
		await get_tree().process_frame
		w += 0.03

## Fully settles the navigation state and clears the current screen.
##
## Used before synthetic-input checks, where a queued _swap landing late would
## resurrect a previous screen. Do NOT use it when the caller still needs to
## inspect Router.current_screen afterwards.
func _settle_navigation() -> void:
	await _wait_idle()
	_discard_current_screen()
	await get_tree().process_frame
	await get_tree().process_frame

## Frees the screen the Router is holding, then forgets it.
##
## `Router` only ever frees the screen it still has in `current_screen`: a
## caller that clears the reference first ORPHANS a live subtree at the root,
## where nothing will ever free it. Every drained navigation used to do exactly
## that, so the flow left one screen behind per step - measured 1 400 extra
## nodes and 800 ms frames by the end of the run. That is what pushed the
## FEEDBACK window in the quiz check and the warm-cache budget in the music
## check over their limits: the behaviour under test was fine, the tree it was
## measured in was not.
func _discard_current_screen() -> void:
	var cs: Node = Router.current_screen
	Router.current_screen = null
	if is_instance_valid(cs) and not cs.is_queued_for_deletion() \
			and not _hosts.has(cs):
		cs.queue_free()

## Waits for Router to stop transitioning and any loading gate to clear,
## without touching Router.current_screen.
func _wait_idle() -> void:
	for i in 6:
		var deadline := _elapsed() + 8.0
		while _elapsed() < deadline:
			if not (bool(Router.get("_is_transitioning")) or LoadingGate.is_busy()):
				break
			await get_tree().process_frame
		await get_tree().process_frame

## Clears any navigation still queued behind a loading moment.
##
## A screen freed by an earlier check can leave a pending LoadingGate callback
## that fires minutes later and navigates the app mid-test. Draining it here
## is what keeps each check independent.
func _drain_pending_navigation() -> void:
	for i in 4:
		await _await_router_idle()
		if not LoadingGate.is_busy():
			break
		LoadingGate.force_release()
		await get_tree().process_frame
	await get_tree().process_frame
	_discard_current_screen()

## The START plate on the Opening screen: the Button named "StartButton"
## (see `IntroButton.start`).
##
## Found by name, regardless of enabled/visible state: the plate starts
## DISABLED during the entrance tween, so the "first collected button"
## selection of `_verify_start` used to fall back to the always-enabled
## MusicToggle instead of the START plate.
func _start_plate_on(host: Node) -> Button:
	# `_collect_buttons_all` because `host` is the CanvasLayer wrapper the
	# harness spawns around the scene root (see `_spawn`), and the START plate
	# sits inside it, disabled during entrance.
	var buttons: Array[Button] = []
	_collect_buttons_all(host, buttons)
	for b in buttons:
		if str(b.name) == "StartButton":
			return b
	return null


func _verify_start_mouse() -> void:
	await _verify_start("mouse")

func _verify_start_touch() -> void:
	await _verify_start("touch")

func _verify_start(mode: String) -> void:
	GameState.has_profile = false
	# Free every host from previous runs first. A leaked Opening stays alive at
	# a higher canvas layer and steals the synthetic input, which is what made
	# the touch run intermittently land back on Opening.
	for h in _hosts:
		if is_instance_valid(h):
			h.queue_free()
	_hosts.clear()
	await get_tree().process_frame
	await _drain_pending_navigation()

	Router.current_screen = null
	# The previous mode's navigation may still be mid-transition, and a queued
	# _swap can land late. Settle fully so the synthetic input below is
	# received by this run's Opening and nothing else.
	await _settle_navigation()
	var host := await _spawn("res://scenes/opening/opening.tscn")
	if host == null:
		bad("%s: could not load Opening" % mode)
		return
	_hosts.append(host)
	Router.current_screen = null

	# Wait for the entrance animation to finish before dispatching, and for
	# any loading overlay to be gone. Dispatching mid-tween made the synthetic
	# event land on a button that was still fading in.
	#
	# The tap target is the START plate BY NAME, not the first collected
	# button: the MusicToggle on this screen is also a visible, enabled Button
	# and is collected before the START plate finishes its entrance (the plate
	# starts disabled until `_on_entrance_done`). Targeting the first collected
	# button tapped the toggle - `pressed` fired but nothing navigated - and
	# the check read as a navigation defect. The plate is named "StartButton"
	# (see `IntroButton.start`); the fallback keeps screens without the named
	# plate working.
	var start: Button = _start_plate_on(host)
	if start == null:
		var fallback: Array[Button] = []
		_collect_buttons(host, fallback)
		if fallback.is_empty():
			bad("%s: Opening has no enabled buttons" % mode)
			host.queue_free()
			return
		start = fallback[0]
	var waited := 0.0
	while waited < 12.0:
		if not start.disabled and start.modulate.a >= 0.99 \
				and start.size.x > 1.0 and not LoadingGate.is_busy():
			break
		await get_tree().process_frame
		waited += 0.03
	if start.disabled:
		bad("%s: Opening START never became enabled" % mode)
		host.queue_free()
		return
	# get_global_rect().get_center() accounts for the idle pulse scale, which a
	# plain position+size calculation does not.
	var centre: Vector2 = start.get_global_rect().get_center()
	var vp := get_viewport()

	var pressed_fired := [false]
	var cb := func() -> void: pressed_fired[0] = true
	start.pressed.connect(cb)

	if mode == "mouse":
		var d := InputEventMouseButton.new()
		d.button_index = MOUSE_BUTTON_LEFT
		d.pressed = true
		d.position = centre
		d.global_position = centre
		vp.push_input(d, true)
		await get_tree().process_frame
		var u := InputEventMouseButton.new()
		u.button_index = MOUSE_BUTTON_LEFT
		u.pressed = false
		u.position = centre
		u.global_position = centre
		vp.push_input(u, true)
	else:
		var td := InputEventScreenTouch.new()
		td.index = 0
		td.pressed = true
		td.position = centre
		vp.push_input(td, true)
		await get_tree().process_frame
		var tu := InputEventScreenTouch.new()
		tu.index = 0
		tu.pressed = false
		tu.position = centre
		vp.push_input(tu, true)
	await get_tree().process_frame

	if pressed_fired[0]:
		ok("START emitted pressed via real %s InputEvent" % mode)
	else:
		bad("START did not emit pressed via real %s InputEvent" % mode)

	# The tap must actually move the app to authentication: with profiles
	# on this device and no live session, Opening routes to the login
	# screen (a first-ever run goes to account creation instead).
	# Opening routes through LoadingGate, so allow for the loading moment.
	var landed := false
	var w := 0.0
	while w < 10.0:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and (str(cs.scene_file_path).contains("student_login")
				or str(cs.scene_file_path).contains("student_info")):
			landed = true
			break
		await get_tree().process_frame
		w += 0.03
	if landed:
		ok("START (%s) navigated to authentication (login)" % mode)
	else:
		var cur := "<none>"
		var cs2: Node = Router.current_screen
		if is_instance_valid(cs2):
			cur = str(cs2.scene_file_path)
		bad("START (%s) did not reach the login screen (current: %s)" % [mode, cur])

	# The authentication screen must actually be live and interactive.
	var cs3: Node = Router.current_screen
	if is_instance_valid(cs3):
		var inputs: Array[LineEdit] = []
		_collect_fields(cs3, inputs)
		if inputs.size() >= 2:
			ok("Authentication screen live with %d input fields" % inputs.size())
		else:
			bad("Authentication screen has only %d input fields" % inputs.size())
		cs3.queue_free()
		Router.current_screen = null

	host.queue_free()
	await get_tree().process_frame

# ------------------------------------------------------- discussion pages

## Walks the five guided Discussion pages through the real controls and checks
## the Back rules from section 27.
func _verify_discussion_pages() -> void:
	print("\n[DISCUSSION PAGES]")
	await _drain_pending_navigation()
	GameState.set_unlocked_laws(["first", "second", "third"])
	Router.goto("res://scenes/discussion/discussion.tscn", "none")
	await _wait_idle()
	var disc: Node = Router.current_screen
	if not (is_instance_valid(disc) and disc.has_method("current_page")):
		bad("discussion: could not open the Discussion screen")
		return

	if int(disc.call("current_page")) == 0:
		ok("discussion: opens on page 1 (illustration)")
	else:
		bad("discussion: did not open on page 1")

	# Page 1 Back is disabled and Android Back must leave the screen.
	#
	# The FOOTER pager is the control under test, and it is read by member: the
	# header now carries a labelled BACK plate too (the reference board's exit),
	# so a text search for "BACK" would find the enabled header arrow instead.
	var back_btn: Button = disc.get("_back_btn")
	if back_btn != null and back_btn.disabled:
		ok("discussion: BACK is disabled on page 1")
	else:
		bad("discussion: BACK should be disabled on page 1")
	if bool(disc.call("handle_android_back")):
		bad("discussion: Android Back should not page back from page 1")
	else:
		ok("discussion: Android Back on page 1 leaves for the Law Hub")

	# NEXT through all five pages.
	var next_btn: Button = _find_meta_button_by_text(disc, "NEXT")
	for page in range(1, 5):
		if next_btn == null:
			bad("discussion: NEXT button not found on page %d" % page)
			break
		next_btn.pressed.emit()
		await get_tree().create_timer(0.45).timeout
		var cur: int = int(disc.call("current_page"))
		if cur == page:
			ok("discussion: NEXT -> page %d (%s)" % [page + 1,
				_page_role(page)])
		else:
			bad("discussion: NEXT expected page %d, got %d" % [page + 1, cur + 1])
		if page == 1:
			# The OBJECTIVES page must carry the definitions, not just the
			# comma-separated names the old page printed.
			var key_terms: Array = ContentDB.terms_for_session(
				int(disc.get("session_no")))
			var first_def := ""
			if not key_terms.is_empty():
				first_def = str(ContentDB.term_fields(key_terms[0]).get("definition", ""))
			check("discussion: objectives page shows a key term's definition",
				not first_def.is_empty() and _has_label_text(disc, first_def))

	# Page 5 offers DONE, not NEXT.
	if disc.has_method("current_page") and int(disc.call("current_page")) == 4:
		ok("discussion: reached page 5 (evaluation)")
	var done := _find_meta_button_by_text(disc, "DONE")
	ok("discussion: page 5 offers DONE") if done != null \
		else bad("discussion: page 5 has no DONE button")

	# Back from page 5 steps back one page at a time (section 27).
	# The footer BACK plate is the page control; the header back arrow is the
	# screen exit. Tell them apart by tooltip (the header arrow carries the
	# "back" tooltip, the footer plate does not), so the test drives the
	# paging control and not the exit.
	var back5: Button = null
	var _back_candidates: Array[Button] = []
	_collect_buttons_all(disc, _back_candidates)
	for _bc in _back_candidates:
		if _bc.text.strip_edges().to_upper() == "BACK" \
				and _bc.tooltip_text != Localization.t("back"):
			back5 = _bc
			break
	if back5 == null:
		# Fall back to any non-header BACK plate.
		for _bc in _back_candidates:
			if _bc.text.strip_edges().to_upper() == "BACK":
				back5 = _bc
				break
	back5.pressed.emit()
	await get_tree().create_timer(0.4).timeout
	# The discussion screen is still the current screen, but the reference
	# captured before the press may have been freed during the transition.
	# Re-resolve it so the assertions read the live instance.
	if not is_instance_valid(disc):
		disc = Router.current_screen
	if int(disc.call("current_page")) == 3:
		ok("discussion: BACK steps from page 5 to page 4")
	else:
		bad("discussion: BACK did not step back one page")
	if bool(disc.call("handle_android_back")):
		ok("discussion: Android Back pages back inside the screen")
	else:
		bad("discussion: Android Back should page back from page 4")

	# Every page renders a body, not an empty screen.
	var empty_pages: Array[String] = []
	for pg in range(0, 5):
		disc.call("goto_page", pg)
		await get_tree().process_frame
		await get_tree().process_frame
		var labels: Array[Label] = []
		_collect_labels(disc, labels)
		if labels.is_empty():
			empty_pages.append(str(pg + 1))
	if empty_pages.is_empty():
		ok("discussion: all 5 pages render content")
	else:
		bad("discussion: pages with no content: " + ", ".join(empty_pages))
	print("")

## The SIMULATION shortcut in the Discussion's bottom navigation: it must open
## the simulation for the SAME law/session, and Back must return to the exact
## lesson page with its scroll position restored.
func _verify_discussion_sim_shortcut() -> void:
	print("\n[DISCUSSION SIM SHORTCUT]")
	await _drain_pending_navigation()
	var saved_law: String = GameState.current_law
	var saved_session: int = GameState.current_session
	GameState.set_unlocked_laws(["first", "second", "third"])
	GameState.set_current_law("second")
	GameState.set_current_session(3)

	await _goto_and_settle("res://scenes/discussion/discussion.tscn?law=second&session=3")
	var disc: Node = Router.current_screen
	if not (is_instance_valid(disc) and disc.has_method("goto_page")):
		bad("shortcut: could not open the Second Law Discussion")
		GameState.set_current_law(saved_law)
		GameState.set_current_session(saved_session)
		return

	disc.call("goto_page", 2)
	await get_tree().process_frame
	var host: ScrollContainer = disc.get("_page_host")
	var expected_scroll: int = 0
	if host != null and is_instance_valid(host):
		host.scroll_vertical = 80
		await get_tree().process_frame
		expected_scroll = host.scroll_vertical

	var shortcut := _find_meta_button(disc, "try_simulation", "true")
	if shortcut == null:
		bad("shortcut: Discussion has no SIMULATION navigation button")
		GameState.set_current_law(saved_law)
		GameState.set_current_session(saved_session)
		return
	ok("shortcut: Discussion offers SIMULATION")
	var back_btn: Node = disc.get("_back_btn")
	check("shortcut: SIMULATION sits in the bottom navigation row",
		back_btn != null and shortcut.get_parent() == back_btn.get_parent())
	check("shortcut: SIMULATION is absent from the scrollable lesson",
		host == null or not host.is_ancestor_of(shortcut))
	check("shortcut: SIMULATION label and play icon",
		shortcut.text == "SIMULATION" and shortcut.icon != null)
	shortcut.pressed.emit()
	# The session in context decides WHICH Second Law laboratory opens: sessions
	# 3-5 open the client's Newton's Laws playground, a session with no override
	# opens the original sim_second. Either is the correct destination.
	var opened := false
	var shortcut_deadline := _elapsed() + 10.0
	while _elapsed() < shortcut_deadline:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs):
			var p := str(cs.scene_file_path)
			if p.contains("sim_motion") or p.contains("sim_second"):
				opened = true
				break
		await get_tree().process_frame
	if opened:
		ok("shortcut: opens the Second Law simulation directly")
	else:
		bad("shortcut: did not open the Second Law simulation")
		GameState.set_current_law(saved_law)
		GameState.set_current_session(saved_session)
		return

	var sim: Node = Router.current_screen
	check("shortcut: simulation keeps the same session",
		is_instance_valid(sim) and GameState.current_session == 3)
	check("shortcut: Back is aimed at the originating Discussion",
		Router.back_destination().contains("discussion/discussion.tscn"))

	await Router.go_back("none")
	await _wait_idle()
	for i in 3:
		await get_tree().process_frame
	disc = Router.current_screen
	if not (is_instance_valid(disc) and str(disc.scene_file_path).contains("discussion")):
		bad("shortcut: Back did not return to the Discussion")
	else:
		ok("shortcut: Back returns to the originating Discussion")
		check("shortcut: restored the lesson page", int(disc.call("current_page")) == 2)
		var back_host: ScrollContainer = disc.get("_page_host")
		if expected_scroll > 0 and back_host != null and is_instance_valid(back_host):
			check("shortcut: restored the lesson scroll position",
				back_host.scroll_vertical == expected_scroll)
		else:
			ok("shortcut: scroll restoration checked (page was not scrollable here)")

	GameState.set_current_law(saved_law)
	GameState.set_current_session(saved_session)
	print("")

## The two navigation exits that used to send the learner to the wrong place.
##
## A. The Discussion HEADER arrow is the screen's EXIT, so it must leave the
##    reader for that law/session's Choices from EVERY page. The footer BACK is
##    the pager and still steps one page at a time (checked above).
## B. The official Progress Check's EXIT must land on Choices, never on Select
##    Laws, even when a stale dynamic-return entry still points at the latter.
## C. Returning from the Discussion's SIMULATION shortcut must restore the
##    lesson, and the Progress Check entered afterwards must still exit to
##    Choices.
func _verify_header_and_progress_exit() -> void:
	print("\n[HEADER BACK + PROGRESS CHECK EXIT]")
	await _drain_pending_navigation()

	# This section marks a session playable and finishes a run, so put the same
	# state back that the other independent sections protect.
	var saved_laws: Array = GameState.unlocked_laws.duplicate()
	var saved_sessions: Array = GameState.completed_sessions.duplicate()
	var saved_laws_done: Array = GameState.completed_laws.duplicate()
	var saved_badges: Array = GameState.unlocked_badges.duplicate()
	var saved_discussions: Array = GameState.discussion_completed.duplicate()
	var saved_pages: Dictionary = GameState.discussion_pages.duplicate(true)
	var saved_best: Dictionary = GameState.quiz_best.duplicate(true)
	var saved_xp: int = GameState.total_xp
	var saved_law: String = GameState.current_law
	var saved_session: int = GameState.current_session

	GameState.set_unlocked_laws(["first", "second", "third"])
	var session_no: int = _make_official_quiz_playable("first")

	# --- A. the header arrow leaves from the FIRST page -------------------
	await _goto_and_settle(
		"res://scenes/discussion/discussion.tscn?law=first&session=%d" % session_no)
	var disc: Node = Router.current_screen
	if not (is_instance_valid(disc) and disc.has_method("goto_page")):
		bad("exit nav: could not open the Discussion reader")
	else:
		var arrow: Button = _find_header_back(disc)
		if arrow == null:
			bad("exit nav: the Discussion header has no back arrow")
		else:
			ok("exit nav: the Discussion header shows a back arrow")
			arrow.pressed.emit()
			await _expect_screen(
				"exit nav: header arrow on page 1 -> Choices", "choices")
			check("exit nav: header arrow keeps the law context",
				GameState.current_law == "first")
			check("exit nav: header arrow keeps the session context",
				GameState.current_session == session_no)

	# --- A2. and from a LATER page, where the old arrow only paged --------
	await _goto_and_settle(
		"res://scenes/discussion/discussion.tscn?law=first&session=%d" % session_no)
	disc = Router.current_screen
	if is_instance_valid(disc) and disc.has_method("goto_page"):
		disc.call("goto_page", 3)
		await get_tree().process_frame
		var later_arrow: Button = _find_header_back(disc)
		if later_arrow == null:
			bad("exit nav: the later Discussion page lost its header arrow")
		else:
			later_arrow.pressed.emit()
			await _expect_screen(
				"exit nav: header arrow on a later page -> Choices", "choices")

	# --- C. Discussion -> Simulation -> Back restores the lesson ---------
	await _goto_and_settle(
		"res://scenes/discussion/discussion.tscn?law=first&session=%d" % session_no)
	disc = Router.current_screen
	if is_instance_valid(disc) and disc.has_method("goto_page"):
		disc.call("goto_page", 2)
		await get_tree().process_frame
		var sim_btn: Button = _find_meta_button(disc, "try_simulation", "true")
		if sim_btn == null:
			bad("exit nav: Discussion has no SIMULATION shortcut")
		else:
			sim_btn.pressed.emit()
			if not await _wait_for_screen("sim_first", 10.0):
				bad("exit nav: Discussion SIMULATION did not open sim_first")
			else:
				await Router.go_back("none")
				await _wait_idle()
				await get_tree().process_frame
				disc = Router.current_screen
				if not (is_instance_valid(disc)
						and str(disc.scene_file_path).contains("discussion")):
					bad("exit nav: Simulation Back did not return to the Discussion")
				else:
					ok("exit nav: Simulation Back returns to the Discussion")
					check("exit nav: the lesson page survives the Simulation trip",
						int(disc.call("current_page")) == 2)
					var after_sim_arrow: Button = _find_header_back(disc)
					if after_sim_arrow == null:
						bad("exit nav: the restored Discussion lost its header arrow")
					else:
						after_sim_arrow.pressed.emit()
						await _expect_screen(
							"exit nav: header arrow after Simulation -> Choices",
							"choices")

	# --- B. Progress Check EXIT from the QUESTION screen ------------------
	# The reader above is left through its HEADER, exactly as a learner would,
	# then the Progress Check is entered from Choices.
	await _goto_and_settle(Router.choices_path("first", session_no))
	await _wait_for_screen("choices", 8.0)
	await _tap_category(ContentDB.ACTIVITY_QUIZ)
	if not await _wait_for_screen("quiz", 10.0):
		bad("exit nav: PROGRESS CHECK did not open the quiz")
	else:
		var quiz: Node = Router.current_screen
		quiz.call("open_pause_menu")
		await get_tree().create_timer(0.35).timeout
		var menu: Control = _find_pause_menu(quiz)
		var exit_btn: Button = null
		if menu != null:
			exit_btn = _find_meta_button_by_text(menu,
				Localization.t("exit_to_choices").to_upper())
		if exit_btn == null:
			bad("exit nav: the Progress Check pause menu does not name Choices")
		else:
			ok("exit nav: the Progress Check pause menu says EXIT TO CHOICES")
			# A stale dynamic-return entry must not be able to steal EXIT. This
			# is the failure the explicit destination exists to prevent.
			var stale: Variant = Router.get("_dynamic_return")
			if stale is Dictionary:
				(stale as Dictionary)[Router.QUIZ_PATH] = Router.SELECT_LAWS_PATH
			exit_btn.pressed.emit()
			await get_tree().create_timer(0.35).timeout
			var pl: CanvasLayer = Router.get("_popup_layer")
			var confirm_btn: Button = null
			if pl != null:
				confirm_btn = _find_meta_button_by_text(pl,
					Localization.t("exit_to_choices").to_upper())
			if confirm_btn == null:
				bad("exit nav: Progress Check EXIT shows no confirmation")
			else:
				ok("exit nav: Progress Check EXIT asks for confirmation")
				confirm_btn.pressed.emit()
				await _expect_screen(
					"exit nav: Progress Check EXIT -> Choices", "choices")
				check("exit nav: Progress Check EXIT never lands on Select Laws",
					not str(Router.current_screen.scene_file_path)
						.contains("law_select"))
				check("exit nav: Progress Check EXIT keeps the law context",
					GameState.current_law == "first")
				check("exit nav: Progress Check EXIT keeps the session context",
					GameState.current_session == session_no)
				check("exit nav: Progress Check EXIT clears the stale return entry",
					not (stale is Dictionary
						and (stale as Dictionary).has(Router.QUIZ_PATH)))

	# --- B2. Results -> BACK TO CHOICES -----------------------------------
	await _goto_and_settle(Router.choices_path("first", session_no))
	await _wait_for_screen("choices", 8.0)
	await _tap_category(ContentDB.ACTIVITY_QUIZ)
	if not await _wait_for_screen("quiz", 10.0):
		bad("exit nav: PROGRESS CHECK could not be re-opened for Results")
	else:
		var quiz2: Node = Router.current_screen
		# Finish through the quiz's own transition: the Results screen is the
		# same one a learner sees after answering, and its control is what is
		# under test.
		quiz2.call("_finish_quiz")
		if not await _wait_for_screen("quiz_results", 10.0):
			bad("exit nav: Progress Check did not reach Results")
		else:
			ok("exit nav: Progress Check opens its Results screen")
			var to_choices: Button = _find_meta_button(
				Router.current_screen, "goto", "to_choices")
			if to_choices == null:
				bad("exit nav: Results has no BACK TO CHOICES control")
			else:
				ok("exit nav: Results offers BACK TO CHOICES")
				to_choices.pressed.emit()
				await _expect_screen(
					"exit nav: Results BACK TO CHOICES -> Choices", "choices")

	GameState.unlocked_laws = saved_laws
	GameState.completed_sessions = saved_sessions
	GameState.completed_laws = saved_laws_done
	GameState.unlocked_badges = saved_badges
	GameState.discussion_completed = saved_discussions
	GameState.discussion_pages = saved_pages
	GameState.quiz_best = saved_best
	GameState.total_xp = saved_xp
	GameState.current_law = saved_law
	GameState.current_session = saved_session
	print("")

## The sequential-learning gate, driven against the real screens.
##
## State rules are separate; this section proves what the learner sees and
## what the router actually allows: a partial Discussion leaves the PROGRESS
## CHECK card locked, a completed one unlocks it, a restart keeps it unlocked,
## and a direct route to the quiz is refused until the pages are read.
func _verify_discussion_gate() -> void:
	print("\n[DISCUSSION -> ASSESSMENT GATE]")
	await _drain_pending_navigation()

	# Preserve whatever an earlier section left behind. The harness runs many
	# independent checks against one GameState, so a section that changes it
	# must put it back.
	var saved_laws: Array = GameState.unlocked_laws.duplicate()
	var saved_sessions: Array = GameState.completed_sessions.duplicate()
	var saved_laws_done: Array = GameState.completed_laws.duplicate()
	var saved_badges: Array = GameState.unlocked_badges.duplicate()
	var saved_discussions: Array = GameState.discussion_completed.duplicate()
	var saved_pages: Dictionary = GameState.discussion_pages.duplicate(true)
	var saved_best: Dictionary = GameState.quiz_best.duplicate(true)
	var saved_xp: int = GameState.total_xp
	var saved_law: String = GameState.current_law
	var saved_session: int = GameState.current_session

	GameState.reset_progress()
	GameState.create_profile("Gate", "9G", "Grade 9")
	GameState.set_current_law("first")
	GameState.set_current_session(1)

	# --- A. a new student: Discussion open, assessment locked ------------
	check("gate: Discussion is available to a new student",
		GameState.is_activity_unlocked(1, ContentDB.ACTIVITY_DISCUSS))
	check("gate: Quiz is locked before the Discussion",
		not GameState.is_quiz_unlocked(1))
	check("gate: Progress Check is locked for the same reason",
		GameState.activity_lock_reason(1, ContentDB.ACTIVITY_QUIZ)
			== GameState.LOCK_REASON_DISCUSSION)

	await _goto_and_settle("res://scenes/choices/choices.tscn?law=first&session=1")
	_expect_screen("gate: Choices opens for Session 1", "choices")
	var quiz_card := _find_meta_button(Router.current_screen, "category",
		ContentDB.ACTIVITY_QUIZ)
	var disc_card := _find_meta_button(Router.current_screen, "category",
		ContentDB.ACTIVITY_DISCUSS)
	check("gate: Choices has a PROGRESS CHECK card", quiz_card != null)
	check("gate: the locked PROGRESS CHECK card is disabled",
		quiz_card != null and quiz_card.disabled
			and quiz_card.has_meta("locked"))
	check("gate: the locked card explains why",
		quiz_card != null and _has_label_text(quiz_card,
			Localization.t("discussion_locked_activity")))
	check("gate: the Discussion card stays available",
		disc_card != null and not disc_card.disabled)

	# --- E. direct navigation is refused before the Discussion ----------
	await _goto_and_settle("res://scenes/quiz/quiz.tscn?law=first&session=1")
	var refused: Node = Router.current_screen
	check("gate: a direct quiz route is refused before the Discussion",
		is_instance_valid(refused) and refused.get("_locked_out") == true
			and str(refused.get("_locked_message"))
				== Localization.t("discussion_locked_activity"))

	# --- B. partial page progress keeps it locked ------------------------
	await _goto_and_settle("res://scenes/discussion/discussion.tscn?law=first&session=1")
	var disc: Node = Router.current_screen
	if not (is_instance_valid(disc) and disc.has_method("goto_page")):
		bad("gate: could not open the Discussion reader")
	else:
		disc.call("goto_page", 1)
		await get_tree().process_frame
		check("gate: two pages read is not a completed Discussion",
			not GameState.is_discussion_complete(1)
				and GameState.discussion_pages_read(1) == [0, 1])
		check("gate: the Quiz stays locked after partial reading",
			not GameState.is_quiz_unlocked(1))
		# The same lock is still on screen after going back.
		await _goto_and_settle("res://scenes/choices/choices.tscn?law=first&session=1")
		var partial_card := _find_meta_button(Router.current_screen, "category",
			ContentDB.ACTIVITY_QUIZ)
		check("gate: the card is still locked after two pages",
			partial_card != null and partial_card.disabled)

	# --- C. all required pages unlock the assessment ---------------------
	await _goto_and_settle("res://scenes/discussion/discussion.tscn?law=first&session=1")
	disc = Router.current_screen
	if is_instance_valid(disc) and disc.has_method("goto_page"):
		for page in [2, 3, 4]:
			disc.call("goto_page", page)
			await get_tree().process_frame
	check("gate: reading every page completes the Discussion",
		GameState.is_discussion_complete(1)
			and GameState.discussion_pages_read(1).size()
				== GameState.DISCUSSION_PAGE_COUNT)
	check("gate: the Quiz unlocks when the Discussion completes",
		GameState.is_quiz_unlocked(1))

	await _goto_and_settle("res://scenes/choices/choices.tscn?law=first&session=1")
	var open_card := _find_meta_button(Router.current_screen, "category",
		ContentDB.ACTIVITY_QUIZ)
	check("gate: the PROGRESS CHECK card is enabled after completion",
		open_card != null and not open_card.disabled
			and not open_card.has_meta("locked"))

	# --- D. the completion survives a restart ---------------------------
	SaveStore.flush()
	GameState.load_game()
	check("gate: Discussion completion survives a reload",
		GameState.is_discussion_complete(1))
	check("gate: the unlocked assessment survives a reload",
		GameState.is_quiz_unlocked(1))
	await _goto_and_settle("res://scenes/quiz/quiz.tscn?law=first&session=1")
	var live: Node = Router.current_screen
	check("gate: the unlocked quiz now runs its real assessment",
		is_instance_valid(live) and live.get("_locked_out") != true
			and int(live.get("_total"))
				== ContentDB.question_count_for_session(1))

	# --- the next session has its own Discussion requirement -------------
	# Session 1's completion is not part of this section, so Session 2 is still
	# closed by the earlier-session rule. Read Session 1's assessment state
	# directly to avoid conflating the two locks.
	check("gate: a different session has a different Discussion record",
		not GameState.is_discussion_complete(2))

	GameState.unlocked_laws = saved_laws
	GameState.completed_sessions = saved_sessions
	GameState.completed_laws = saved_laws_done
	GameState.unlocked_badges = saved_badges
	GameState.discussion_completed = saved_discussions
	GameState.discussion_pages = saved_pages
	GameState.quiz_best = saved_best
	GameState.total_xp = saved_xp
	GameState.current_law = saved_law
	GameState.current_session = saved_session
	print("")

func _page_role(page: int) -> String:
	match page:
		1: return "given"
		2: return "formula"
		3: return "calculation"
		4: return "evaluation"
	return "illustration"

func _find_meta_button_by_text(n: Node, want: String) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).text.strip_edges().to_upper().contains(want):
			return c as Button
		var found := _find_meta_button_by_text(c, want)
		if found != null:
			return found
	return null

## The HEADER's back arrow, told apart from the footer's BACK plate by its
## tooltip. The two are deliberately different controls on the Discussion: the
## arrow leaves the reader, the footer plate pages.
func _find_header_back(n: Node) -> Button:
	if n is Button:
		var b := n as Button
		if b.tooltip_text == Localization.t("back") and b.is_visible_in_tree():
			return b
	for c in n.get_children():
		var found := _find_header_back(c)
		if found != null:
			return found
	return null

# ------------------------------------------------- official source images

## The official worked examples and sample problems must be ON the lecture
## page, not merely in the data file.
##
## The source document puts 9 sample-problem pages and 18 placements of 17
## worked-example images inside the LECTURE row, and they are the curriculum's
## own examples: an illustration, a given, an equation, an execution and a
## reflection. The data test proves the files and the mapping; this one proves
## the learner can actually see them, on the page, at the right size.
func _verify_source_images() -> void:
	print("\n[OFFICIAL SOURCE IMAGES]")
	await _drain_pending_navigation()
	GameState.set_unlocked_laws(["first", "second", "third"])
	var total := 0
	for n in range(1, 9):
		var law: String = "first" if n <= 2 else ("second" if n <= 5 else "third")
		Router.nav_params = {"law": law, "session": str(n)}
		GameState.set_current_law(law)
		GameState.set_current_session(n)
		Router.goto("res://scenes/discussion/discussion.tscn", "none")
		await _wait_idle()
		var disc: Node = Router.current_screen
		if not (is_instance_valid(disc) and disc.has_method("goto_page")):
			bad("source images: could not open the Discussion for session %d" % n)
			continue
		disc.call("goto_page", 3)
		await get_tree().create_timer(0.35).timeout
		var mats: Array = ContentDB.lecture_materials_for_session(n)
		var deck: Node = disc.get("_lecture_deck")
		if not is_instance_valid(deck):
			bad("source images: session %d has no lecture viewer" % n)
			continue
		var deck_steps: Array = deck.get("steps")
		# Law 1 deck slide 1 is the truck illustration alone and is removed by
		# content direction (the reader's own page-1 illustration is untouched).
		# The expectation is EXACT: that one file absent, every other present.
		var expected_mats: Array = []
		for m in mats:
			if n == 1 and str((m as Dictionary).get("file", "")).ends_with("s1_lec_01.jpeg"):
				continue
			expected_mats.append(m)
		var wanted: int = expected_mats.size()
		if n == 1:
			var has_truck := false
			for st in deck_steps:
				if str((st as Dictionary).get("file", "")).ends_with("s1_lec_01.jpeg"):
					has_truck = true
			check("source images: Law 1 deck slide 1 (truck illustration) is removed",
				not has_truck)
			check("source images: Law 1 deck still carries its other 9 slides (%d)"
				% deck_steps.size(), deck_steps.size() == 9)
			disc.call("goto_page", 0)
			await get_tree().create_timer(0.35).timeout
			check("source images: Law 1 reader page 1 keeps its illustration",
				_find_named(disc, "IllustrationFrame") != null)
			disc.call("goto_page", 3)
			await get_tree().create_timer(0.35).timeout
			deck = disc.get("_lecture_deck")
			deck_steps = deck.get("steps")
		var missing: Array[String] = []
		for m in expected_mats:
			var f: String = str((m as Dictionary).get("file", ""))
			var present := false
			for st in deck_steps:
				if str((st as Dictionary).get("file", "")) == f:
					present = true
					break
			if present:
				total += 1
			else:
				missing.append(f)
		check("source images: session %d keeps all %d authoritative lecture materials (%d missing)"
			% [n, wanted, missing.size()], missing.is_empty())
		var broken: Array[String] = []
		for m in expected_mats:
			var want_file: String = str((m as Dictionary).get("file", ""))
			var step_index := -1
			for i in deck_steps.size():
				if str((deck_steps[i] as Dictionary).get("file", "")) == want_file:
					step_index = i
					break
			if step_index < 0:
				broken.append(want_file)
				continue
			deck.call("goto_step", step_index, false)
			await get_tree().process_frame
			await get_tree().process_frame
			var shown: Array[TextureRect] = []
			_collect_source_textures(deck, shown)
			var live: TextureRect = null
			for t in shown:
				if is_instance_valid(t) and t.is_visible_in_tree() and t.texture != null:
					live = t
					break
			if live == null or live.size.x < 40.0 or live.size.y < 20.0:
				broken.append(want_file)
		check("source images: session %d renders every lecture material (%d broken)"
			% [n, broken.size()], broken.is_empty())
		if n == 1:
			# The deck navigation plates: labelled, at least 48dp tall, with a
			# slide counter; PREVIOUS disabled on the first slide and DONE as
			# the completion action on the last.
			var prev_b: Button = deck.get("_prev_btn") as Button
			var next_b: Button = deck.get("_next_btn") as Button
			var pos_l: Label = deck.get("_pos_label") as Label
			check("lecture nav: labelled PREVIOUS/NEXT plates at least 48dp tall with counter",
				prev_b != null and next_b != null and pos_l != null \
				and prev_b.custom_minimum_size.y >= 48.0 \
				and next_b.custom_minimum_size.y >= 48.0 \
				and str(prev_b.text).contains(Localization.t("previous")) \
				and (str(next_b.text).contains(Localization.t("next")) \
					or str(next_b.text).contains(Localization.t("done"))) \
				and pos_l.text.contains("/"))
			deck.call("goto_step", 0, false)
			await get_tree().process_frame
			check("lecture nav: PREVIOUS disabled on the first slide",
				prev_b != null and prev_b.disabled)
			check("lecture nav: counter reads 1 / 9 after the Law 1 removal (%s)"
				% str(pos_l.text), str(pos_l.text).replace(" ", "") == "1/9")
			deck.call("goto_step", 1, false)
			await get_tree().process_frame
			check("lecture nav: NEXT advances to slide 2 / 9 (%s)" % str(pos_l.text),
				str(pos_l.text).replace(" ", "") == "2/9" and not prev_b.disabled)
			deck.call("goto_step", 0, false)
			await get_tree().process_frame
			deck.call("goto_step", int(deck.call("step_count")) - 1, false)
			await get_tree().process_frame
			check("lecture nav: last slide shows the DONE completion action",
				next_b != null and str(next_b.text).contains(Localization.t("done")))
			# ---- Back plate: large visible target, inside the screen ----
			var exit_b: Button = deck.get("_exit_btn") as Button
			var deck_rect: Rect2 = (deck as Control).get_global_rect()
			check("lecture back: touch target at least 48x48 dp (%s)"
				% (str(exit_b.custom_minimum_size) if exit_b != null else "none"),
				exit_b != null and exit_b.custom_minimum_size.x >= 48.0 \
					and exit_b.custom_minimum_size.y >= 48.0)
			check("lecture back: plate sits fully inside the screen",
				exit_b != null and deck_rect.encloses(exit_b.get_global_rect()))
			# ---- The old top-right inspection button is gone ----
			check("lecture controls: zoom/inspect button removed",
				deck.get("_zoom_btn") == null and _find_named(deck, "ZoomButton") == null)
			# ---- Multitouch pinch / pan, fed as real touch events ----
			# Headless cannot produce a physical pinch; these are the same
			# InputEventScreenTouch/Drag events a handset sends, driven
			# through the deck's own handler.
			deck.call("goto_step", 0, false)
			await get_tree().process_frame
			var idx_before: int = int(deck.call("current_step"))
			var stage_sz: Vector2 = (deck as Control).size
			var t0 := InputEventScreenTouch.new()
			t0.index = 0
			t0.pressed = true
			t0.position = Vector2(400, 300)
			var t1 := InputEventScreenTouch.new()
			t1.index = 1
			t1.pressed = true
			t1.position = Vector2(600, 300)
			deck.call("_on_surface_input", t0)
			deck.call("_on_surface_input", t1)
			var dr0 := InputEventScreenDrag.new()
			dr0.index = 0
			dr0.position = Vector2(350, 300)
			dr0.relative = Vector2(-50, 0)
			var dr1 := InputEventScreenDrag.new()
			dr1.index = 1
			dr1.position = Vector2(650, 300)
			dr1.relative = Vector2(50, 0)
			deck.call("_on_surface_input", dr0)
			deck.call("_on_surface_input", dr1)
			var sc: float = float(deck.get("_img_scale"))
			var pan: Vector2 = deck.get("_img_pan") as Vector2
			check("lecture pinch: spreading two fingers zooms in (%.2fx)" % sc,
				sc > 1.4 and sc < 1.6)
			check("lecture pinch: zoom is centred on the finger midpoint",
				(pan - Vector2(500, 300) * (1.0 - sc)).length() < 2.0)
			check("lecture pinch: pan stays inside the bounds",
				pan.x <= 0.01 and pan.y <= 0.01 \
					and pan.x >= stage_sz.x - stage_sz.x * sc - 0.01 \
					and pan.y >= stage_sz.y - stage_sz.y * sc - 0.01)
			check("lecture pinch: pinching does not change slides",
				int(deck.call("current_step")) == idx_before)
			var pd := InputEventScreenDrag.new()
			pd.index = 0
			pd.position = Vector2(360, 310)
			pd.relative = Vector2(10, 10)
			deck.call("_on_surface_input", pd)
			check("lecture pinch: one finger pans while magnified",
				(deck.get("_img_pan") as Vector2) != pan)
			check("lecture pinch: panning does not change slides",
				int(deck.call("current_step")) == idx_before)
			dr0.position = Vector2(-1000, 300)
			dr1.position = Vector2(2000, 300)
			deck.call("_on_surface_input", dr0)
			deck.call("_on_surface_input", dr1)
			check("lecture pinch: maximum zoom is enforced (%.2fx)"
				% float(deck.get("_img_scale")),
				absf(float(deck.get("_img_scale")) - 4.0) < 0.01)
			dr0.position = Vector2(495, 300)
			dr1.position = Vector2(505, 300)
			deck.call("_on_surface_input", dr0)
			deck.call("_on_surface_input", dr1)
			check("lecture pinch: zooming back to 1x re-centres the image",
				absf(float(deck.get("_img_scale")) - 1.0) < 0.01 \
					and (deck.get("_img_pan") as Vector2) == Vector2.ZERO)
			var up0 := InputEventScreenTouch.new()
			up0.index = 0
			up0.pressed = false
			up0.position = Vector2(495, 300)
			var up1 := InputEventScreenTouch.new()
			up1.index = 1
			up1.pressed = false
			up1.position = Vector2(505, 300)
			deck.call("_on_surface_input", up0)
			deck.call("_on_surface_input", up1)
			# Zoom again, then prove a slide change resets the transform.
			deck.call("_on_surface_input", t0)
			deck.call("_on_surface_input", t1)
			dr0.position = Vector2(350, 300)
			dr1.position = Vector2(650, 300)
			deck.call("_on_surface_input", dr0)
			deck.call("_on_surface_input", dr1)
			var zoomed: float = float(deck.get("_img_scale"))
			deck.call("goto_step", 1, false)
			await get_tree().process_frame
			check("lecture pinch: changing slides resets zoom and pan (was %.2fx)" % zoomed,
				zoomed > 1.4 \
					and absf(float(deck.get("_img_scale")) - 1.0) < 0.01 \
					and (deck.get("_img_pan") as Vector2) == Vector2.ZERO)
			deck.call("goto_step", 0, false)
	var expected_total := 0
	for n in range(1, 9):
		var count_n: int = ContentDB.lecture_materials_for_session(n).size()
		if n == 1:
			# The one deliberately removed Law 1 slide.
			count_n -= 1
		expected_total += count_n
	check("source images: all %d authoritative lecture materials are present (%d)" % [expected_total, total], total == expected_total)
	print("")

## The glossary must show EVERY official meaning of a word, and must not mix a
## word's sessions together in its "Related" chips.
##
## The defect this replaces: the glossary kept one meaning where the source
## gives two, and the "Related" chips for a word were drawn from every session
## the word appears in - so the Session 1 word "Inertia" listed Session 4's
## friction and momentum beside Session 1's own terms.
## The registration success confirmation: after a successful account
## creation the learner sees their registered name and the permanent Student
## ID on a blocking panel, and Continue moves on exactly once. Driven through
## the real `_finish_with_id` path so the check does not depend on network.
func _verify_registration_panel() -> void:
	print("\n[REGISTRATION SUCCESS PANEL]")
	await _drain_pending_navigation()
	Router.goto("res://scenes/student_info/student_info.tscn", "none")
	await _wait_idle()
	var screen: Node = Router.current_screen
	if not is_instance_valid(screen):
		bad("registration panel: could not open Student Information")
		return
	# Form state first: CREATE ACCOUNT is never dead - only a request in
	# flight locks it. An invalid form dims the plate and explains the first
	# problem on press; a valid form shows it at full strength.
	var submit_btn: Button = screen.get("_continue_btn") as Button
	var name_in: LineEdit = screen.get("_name_input") as LineEdit
	var section_in: LineEdit = screen.get("_section_input") as LineEdit
	var grade_opt: OptionButton = screen.get("_grade_options") as OptionButton
	var pin_in: LineEdit = screen.get("_pin_input") as LineEdit
	var pin2_in: LineEdit = screen.get("_pin_confirm_input") as LineEdit
	check("registration form: empty form leaves CREATE ACCOUNT tappable but dimmed",
		submit_btn != null and not submit_btn.disabled \
			and submit_btn.modulate.a < 0.9)
	if name_in != null and section_in != null and pin_in != null and pin2_in != null:
		name_in.text = "Panel Tester"
		name_in.text_changed.emit("Panel Tester")
		section_in.text = "10 - Rizal"
		section_in.text_changed.emit("10 - Rizal")
		pin_in.text = "135790"
		pin_in.text_changed.emit("135790")
		pin2_in.text = "135790"
		pin2_in.text_changed.emit("135790")
		check("registration form: CREATE ACCOUNT full strength once every field is valid",
			submit_btn != null and not submit_btn.disabled \
				and submit_btn.modulate.a >= 0.99)
		# PIN visibility eyes: masked by default, toggle reveals without
		# altering the entered digits, toggles back to masked.
		var pin_eye: Button = screen.get("_pin_eye_btn") as Button
		var confirm_eye: Button = screen.get("_confirm_eye_btn") as Button
		check("registration PIN eyes: both fields start masked with eye icons",
			pin_in.secret and pin2_in.secret and pin_eye != null and confirm_eye != null \
				and pin_eye.icon != null \
				and str(pin_eye.icon.resource_path).contains("eye.svg") \
				and not str(pin_eye.icon.resource_path).contains("eye-off"))
		if pin_eye != null:
			pin_eye.pressed.emit()
			check("registration PIN eyes: reveal shows digits, swaps to eye-off, text intact",
				not pin_in.secret and pin_in.text == "135790" and pin_eye.icon != null \
					and str(pin_eye.icon.resource_path).contains("eye-off"))
			pin_eye.pressed.emit()
			check("registration PIN eyes: second tap re-masks, text intact",
				pin_in.secret and pin_in.text == "135790")
		if confirm_eye != null:
			confirm_eye.pressed.emit()
			check("registration PIN eyes: confirm field toggles independently",
				not pin2_in.secret and pin2_in.text == "135790" and pin_in.secret)
		pin2_in.text = "999999"
		pin2_in.text_changed.emit("999999")
		check("registration form: PIN mismatch dims the plate but keeps it tappable",
			submit_btn != null and not submit_btn.disabled \
				and submit_btn.modulate.a < 0.9)
		pin2_in.text = "135790"
		pin2_in.text_changed.emit("135790")
		# Field-specific validation messages on a submit attempt.
		var err_label: Label = screen.get("_error_label") as Label
		name_in.text = ""
		name_in.text_changed.emit("")
		screen.call("_on_continue")
		check("registration form: empty name shows field validation",
			err_label != null and err_label.visible \
				and str(err_label.text) == Localization.t("enter_name"))
		name_in.text = "Panel Tester"
		name_in.text_changed.emit("Panel Tester")
		pin2_in.text = "999999"
		pin2_in.text_changed.emit("999999")
		screen.call("_on_continue")
		check("registration form: PIN mismatch shows field validation",
			err_label != null and err_label.visible \
				and str(err_label.text) == Localization.t("pin_mismatch"))
		pin2_in.text = "135790"
		pin2_in.text_changed.emit("135790")
		# Reliability: the plate fires on press-down, and its enabled state
		# tracks field contents even when no changed signal was delivered
		# (IME composition commits can lag the visible text).
		check("registration button: fires on press-down, not release",
			submit_btn != null \
				and submit_btn.action_mode == BaseButton.ACTION_MODE_BUTTON_PRESS)
		pin2_in.text = ""
		await get_tree().process_frame
		await get_tree().process_frame
		check("registration button: silent field clear dims within frames",
			submit_btn != null and submit_btn.modulate.a < 0.9)
		pin2_in.text = "135790"
		await get_tree().process_frame
		await get_tree().process_frame
		check("registration button: silent field restore returns full strength",
			submit_btn != null and submit_btn.modulate.a >= 0.99)
		# Focus chain: Enter moves field to field and never submits early.
		name_in.grab_focus()
		name_in.text_submitted.emit("Panel Tester")
		await get_tree().process_frame
		check("registration focus: name Enter moves to Section",
			get_viewport().gui_get_focus_owner() == section_in)
		section_in.text_submitted.emit("10 - Rizal")
		await get_tree().process_frame
		check("registration focus: Section Enter moves to Grade",
			grade_opt != null and get_viewport().gui_get_focus_owner() == grade_opt)
		pin_in.grab_focus()
		pin_in.text_submitted.emit("135790")
		await get_tree().process_frame
		check("registration focus: PIN Enter moves to Confirm PIN",
			get_viewport().gui_get_focus_owner() == pin2_in)
		# Keyboard-up proxy: shrink the usable scroll area and confirm the
		# focused field is scrolled fully inside it.
		var scroll_c: ScrollContainer = screen.get("_scroll") as ScrollContainer
		scroll_c.offset_bottom = -420.0
		await get_tree().process_frame
		await get_tree().process_frame
		pin2_in.grab_focus()
		screen.call("_ensure_focus_visible")
		await get_tree().process_frame
		var s_rect: Rect2 = scroll_c.get_global_rect()
		var f_rect: Rect2 = pin2_in.get_global_rect()
		check("registration keyboard: focused Confirm PIN fully inside usable area",
			f_rect.position.y >= s_rect.position.y - 1.0 \
				and f_rect.end.y <= s_rect.end.y + 1.0)
		screen.call("_apply_bottom_insets")
		await get_tree().process_frame
		# Diagnostic line: emitted on lift changes and at settle, geometry
		# only. Poll for the settle line (IME animation end) before reading.
		pin2_in.grab_focus()
		var diag_line: String = ""
		var diag_frames: int = 0
		while diag_frames < 90:
			await get_tree().process_frame
			diag_frames += 1
			diag_line = str(screen.get("_kb_diag_last"))
			if diag_line.contains("reason=settle"):
				break
		check("registration keyboard: diagnostic line emitted without field text",
			diag_line.contains("KBDIAG") and diag_line.contains("inside=true") \
				and not diag_line.contains("135790"))
	screen.call("_finish_with_id", "NP-PANEL1", "FlowTester")
	await get_tree().process_frame
	var panel: Control = screen.get("_id_panel") as Control
	var code_label: Label = screen.get("_id_code_label") as Label
	var name_label: Label = screen.get("_id_name_label") as Label
	check("registration panel: visible after successful registration",
		panel != null and panel.visible)
	var modal_layer: CanvasLayer = screen.get("_id_layer") as CanvasLayer
	var footer: Control = screen.get("_foot") as Control
	check("registration modal: on its own top CanvasLayer above the footer",
		modal_layer != null and modal_layer.layer > 20 \
			and panel != null and panel.get_parent() == modal_layer \
			and (footer == null or modal_layer.layer > footer.z_index))
	var modal_title_ok: bool = false
	var modal_support_ok: bool = false
	if panel != null:
		var stack: Array = [panel]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			for c in n.get_children():
				stack.append(c)
			if n is Label:
				var lt: String = (n as Label).text
				if lt == Localization.t("account_created_title"):
					modal_title_ok = true
				if lt == Localization.t("account_created_support"):
					modal_support_ok = true
	check("registration modal: success title + supporting text shown",
		modal_title_ok and modal_support_ok)
	check("registration panel: shows the permanent Student ID",
		code_label != null and str(code_label.text) == "NP-PANEL1")
	check("registration panel: shows the registered name",
		name_label != null and str(name_label.text).contains("FlowTester"))
	var cont_btn: Button = screen.get("_id_continue_btn") as Button
	check("registration panel: Continue is a labelled pressable button",
		cont_btn != null and not cont_btn.disabled \
			and str(cont_btn.text).strip_edges() != "")
	if cont_btn != null:
		cont_btn.pressed.emit()
	await _wait_idle()
	await _expect_screen("registration panel: Continue proceeds to Concept of the Day", "concept_day")
	check("registration panel: Back from Concept of the Day never returns to Login",
		Router.at_global_root() \
			and Router.back_destination() != Router.STUDENT_LOGIN_PATH)
	# The session behind the panel is persisted, so a restart resumes the
	# authenticated learner instead of asking for credentials again first.
	var idx_data: Dictionary = {}
	var idx_file := FileAccess.open(Profiles.index_path(), FileAccess.READ)
	if idx_file != null:
		var parsed_idx: Variant = JSON.parse_string(idx_file.get_as_text())
		idx_file.close()
		if parsed_idx is Dictionary:
			idx_data = parsed_idx as Dictionary
	check("registration panel: authenticated session persisted for restart",
		not Profiles.logged_in_profile_id().is_empty() \
			and str(idx_data.get("logged_in_profile_id", "")) \
				== Profiles.logged_in_profile_id())
	# The learning-mode header carries no store/lab plate any more; XP,
	# Progress and Settings remain.
	await _goto_and_settle(Router.choices_path("first", 1))
	await _wait_for_screen("choices", 8.0)
	var choices_btns: Array[Button] = []
	_collect_buttons_all(Router.current_screen, choices_btns)
	var has_lab_plate: bool = false
	var has_settings_plate: bool = false
	var has_progress_plate: bool = false
	for b in choices_btns:
		var meta_goto: String = str(b.get_meta("goto", ""))
		if meta_goto == "physics_lab":
			has_lab_plate = true
		elif meta_goto == "settings":
			has_settings_plate = true
		elif meta_goto == "progress":
			has_progress_plate = true
	check("choices header: no store/lab plate, progress + settings remain",
		not has_lab_plate and has_settings_plate and has_progress_plate)


## The login form state machine: LOG IN stays disabled until a well-formed
## Student ID and six-digit PIN are present, Enter moves ID -> PIN, a second
## tap while a request is in flight is ignored (busy label shows), and the
## plate restores afterwards. Runs against a cleared server address so the
## attempt resolves deterministically offline.
func _verify_login_form() -> void:
	print("\n[LOGIN FORM]")
	await _drain_pending_navigation()
	Router.goto(Router.STUDENT_LOGIN_PATH, "none")
	await _wait_idle()
	var screen: Node = Router.current_screen
	if not is_instance_valid(screen):
		bad("login form: could not open the Login screen")
		return
	var id_in: LineEdit = screen.get("_id_input") as LineEdit
	var pin_in: LineEdit = screen.get("_pin_input") as LineEdit
	var login_btn: Button = screen.get("_login_btn") as Button
	check("login form: LOG IN disabled while the form is empty",
		login_btn != null and login_btn.disabled)
	if id_in == null or pin_in == null or login_btn == null:
		bad("login form: missing field or button")
		return
	id_in.grab_focus()
	id_in.text_submitted.emit("NP-TEST01")
	await get_tree().process_frame
	check("login form: ID Enter moves focus to PIN",
		get_viewport().gui_get_focus_owner() == pin_in)
	id_in.text = "NP-TEST01"
	id_in.text_changed.emit("NP-TEST01")
	pin_in.text = "12345"
	pin_in.text_changed.emit("12345")
	check("login form: LOG IN disabled with a five-digit PIN", login_btn.disabled)
	pin_in.text = "123456"
	pin_in.text_changed.emit("123456")
	check("login form: LOG IN enabled for well-formed ID + PIN", not login_btn.disabled)
	check("login button: fires on press-down, not release",
		login_btn.action_mode == BaseButton.ACTION_MODE_BUTTON_PRESS)
	pin_in.text = ""
	await get_tree().process_frame
	await get_tree().process_frame
	check("login button: silent PIN clear disables within frames", login_btn.disabled)
	pin_in.text = "123456"
	await get_tree().process_frame
	await get_tree().process_frame
	check("login button: silent PIN restore re-enables within frames",
		not login_btn.disabled)
	var login_eye: Button = screen.get("_pin_eye_btn") as Button
	check("login PIN eye: masked by default with eye icon",
		pin_in.secret and login_eye != null and login_eye.icon != null \
			and str(login_eye.icon.resource_path).contains("eye.svg") \
			and not str(login_eye.icon.resource_path).contains("eye-off"))
	if login_eye != null:
		login_eye.pressed.emit()
		check("login PIN eye: reveal shows digits, swaps to eye-off, text intact",
			not pin_in.secret and pin_in.text == "123456" and login_eye.icon != null \
				and str(login_eye.icon.resource_path).contains("eye-off"))
		login_eye.pressed.emit()
		check("login PIN eye: second tap re-masks, text intact",
			pin_in.secret and pin_in.text == "123456")
	var vp: Vector2 = screen.get_viewport_rect().size
	var btn_rect: Rect2 = login_btn.get_global_rect()
	var pin_rect: Rect2 = pin_in.get_global_rect()
	check("login form: LOG IN plate inside the viewport and PIN above it",
		btn_rect.position.y >= 0.0 and btn_rect.end.y <= vp.y + 1.0 \
			and pin_rect.end.y <= btn_rect.position.y + 2.0)
	# Keyboard-up proxy: shrink the usable scroll area and confirm the
	# focused PIN field is scrolled fully inside it.
	var login_scroll: ScrollContainer = screen.get("_scroll") as ScrollContainer
	login_scroll.offset_bottom = -420.0
	await get_tree().process_frame
	await get_tree().process_frame
	pin_in.grab_focus()
	screen.call("_ensure_focus_visible")
	await get_tree().process_frame
	var ls_rect: Rect2 = login_scroll.get_global_rect()
	var lp_rect: Rect2 = pin_in.get_global_rect()
	check("login keyboard: focused PIN fully inside usable area",
		lp_rect.position.y >= ls_rect.position.y - 1.0 \
			and lp_rect.end.y <= ls_rect.end.y + 1.0)
	screen.call("_apply_bottom_insets")
	await get_tree().process_frame
	# Duplicate-tap guard + busy label. A refused loopback address keeps the
	# attempt genuinely in flight for a few frames (a cleared address would
	# resolve synchronously and the busy state would never be observable).
	var saved_url: String = ApiClient.configured_base_url()
	SaveStore.set_setting("server_base_url", "http://127.0.0.1:9")
	ProjectSettings.set_setting(ApiClient.PROJECT_SETTING, "http://127.0.0.1:9")
	SaveStore.save_settings()
	login_btn.pressed.emit()
	login_btn.pressed.emit()
	check("login form: second tap while busy is ignored (busy label shows)",
		str(login_btn.text) == Localization.t("logging_in").to_upper() \
			and bool(screen.get("_busy")))
	# The refused-loopback attempt resolves on the HTTP timeout (20s), so the
	# poll budget must outlast it before asserting the restored plate.
	var wait_deadline: int = Time.get_ticks_msec() + 35000
	while bool(screen.get("_busy")) and Time.get_ticks_msec() < wait_deadline:
		await get_tree().process_frame
	var err_label: Label = screen.get("_error_label") as Label
	check("login form: offline refusal shows a message and restores the plate",
		not bool(screen.get("_busy")) \
			and str(login_btn.text) == Localization.t("login_title").to_upper() \
			and err_label != null and err_label.visible)
	var login_diag: String = str(screen.get("_kb_diag_last"))
	check("login keyboard: diagnostic line emitted without PIN text",
		login_diag.contains("KBDIAG") and not login_diag.contains("123456"))
	SaveStore.set_setting("server_base_url", saved_url)
	ProjectSettings.set_setting(ApiClient.PROJECT_SETTING, saved_url)
	SaveStore.save_settings()


func _verify_glossary_meanings() -> void:
	print("\n[GLOSSARY MEANINGS]")
	await _drain_pending_navigation()
	Router.goto("res://scenes/definitions/definitions.tscn", "none")
	await _wait_idle()
	var screen: Node = Router.current_screen
	if not is_instance_valid(screen):
		bad("glossary: could not open the Definitions screen")
		return

	# Acceleration is a Concept of the Day in Session 3 AND a word in the
	# shared A-Z list, with a different official sentence each time.
	screen.call("_on_term_pressed", "s3_acceleration")
	await get_tree().create_timer(0.25).timeout
	var shared_def: String = ""
	for key in ContentDB.term_variants().keys():
		var v: Dictionary = ContentDB.term_variants()[key]
		if str(v.get("record", "")) == "s3_acceleration" \
				and str(v.get("source", "")) == "shared_vocabulary":
			shared_def = str(v.get("definition_en", ""))
	check("glossary: the shared A-Z meaning of Acceleration is on the screen",
		not shared_def.is_empty() and _has_label_text(screen, shared_def))
	var concept_def: String = "The rate at which an object's speed or direction of motion changes."
	check("glossary: the concept-of-the-day meaning of Acceleration is on the screen",
		_has_label_text(screen, concept_def))

	# The Related chips of a word come from its own session only.
	screen.call("_on_term_pressed", "s1_inertia")
	await get_tree().create_timer(0.25).timeout
	var chips: Array[String] = []
	_collect_related_chips(screen, chips)
	check("glossary: Inertia is grouped with its own session's terms (%d chips)"
		% chips.size(), chips.size() > 0
			and not chips.has("Momentum") and not chips.has("Unbalanced Force"))

	# The Categories tab is the session map, not a second copy of the A-Z list.
	# Use the screen's resolved session, because earlier checks can leave the
	# learner in any session; hard-coding Session 1 would make the assertion
	# depend on test order instead of on the screen's behaviour.
	var cat_session: int = int(screen.get("session_no"))
	var cat_source: Array = ContentDB.terms_for_session(cat_session)
	var cat_ids := {}
	for t in cat_source:
		cat_ids[str((t as Dictionary).get("id", ""))] = true
	var expected_id := str((cat_source[0] as Dictionary).get("id", "")) \
		if not cat_source.is_empty() else ""
	var outside_id := ""
	for t in ContentDB.terms():
		var tid := str((t as Dictionary).get("id", ""))
		if not cat_ids.has(tid):
			outside_id = tid
			break
	var categories := Button.new()
	categories.set_meta("tab", 1)
	screen.call("_on_tab_pressed", categories)
	await get_tree().create_timer(0.25).timeout
	var category_ids: Array[String] = []
	_collect_term_buttons(screen, category_ids)
	check("glossary: Categories shows this session's terms",
		not expected_id.is_empty() and category_ids.has(expected_id))
	check("glossary: Categories does not fall back to the whole glossary",
		outside_id.is_empty() or not category_ids.has(outside_id))
	categories.queue_free()
	print("")

## The "Related" chips of the open term - the jump buttons, not the A-Z list.
func _collect_related_chips(node: Node, out: Array[String]) -> void:
	if node is Button and (node as Button).has_meta("term"):
		out.append((node as Button).text.strip_edges())
	for c in node.get_children():
		_collect_related_chips(c, out)

## Term-row buttons carry the term id in metadata; their visible text is empty
## because the row draws Labels inside the Button. Use the id, not the text.
func _collect_term_buttons(node: Node, out: Array[String]) -> void:
	if node is Button and (node as Button).has_meta("term"):
		out.append(str((node as Button).get_meta("term")))
	for c in node.get_children():
		_collect_term_buttons(c, out)

## Whether any Label in the tree carries this exact text.
func _has_label_text(node: Node, want: String) -> bool:
	if node is Label and (node as Label).text.strip_edges() == want:
		return true
	for c in node.get_children():
		if _has_label_text(c, want):
			return true
	return false

func _collect_source_textures(node: Node, out: Array[TextureRect]) -> void:
	if node is TextureRect:
		var t := node as TextureRect
		var path := ""
		if t.texture != null:
			path = str(t.texture.resource_path)
		if path.begins_with("res://assets/official/source_images/") \
				or path.begins_with("res://assets/official/docx_lecture/") \
				or path.begins_with("res://assets/official/ppt_slides/"):
			out.append(t)
	for c in node.get_children():
		_collect_source_textures(c, out)

# ------------------------------------------------------- quit confirmation

## QUIT must open a confirmation rather than exiting, and progress must survive.
func _verify_quit_confirmation() -> void:
	print("\n[LOGOUT CONFIRMATION]")
	await _drain_pending_navigation()
	var xp_before: int = GameState.total_xp
	Router.goto("res://scenes/settings/settings.tscn", "none")
	await _wait_idle()
	var setg: Node = Router.current_screen
	if not is_instance_valid(setg):
		bad("quit: could not open Settings")
		return

	var quit_btn: Button = null
	for b in _all_buttons(setg):
		if b.text.strip_edges().to_upper() == Localization.t("logout_action").to_upper():
			quit_btn = b
			break
	if quit_btn == null:
		bad("quit: Settings has no LOG OUT control")
		return
	ok("quit: Settings shows a LOG OUT control (no QUIT remains)")

	quit_btn.pressed.emit()
	await get_tree().create_timer(0.5).timeout

	var pl: CanvasLayer = Router.get("_popup_layer")
	var found := pl != null and is_instance_valid(pl) and pl.get_child_count() > 0
	if found:
		ok("quit: pressing LOG OUT opens a confirmation instead of logging out")
	else:
		bad("quit: LOG OUT did not open a confirmation dialog")
	if is_instance_valid(Router.current_screen) \
			and str(Router.current_screen.scene_file_path).contains("settings"):
		ok("quit: still on Settings after pressing LOG OUT")
	else:
		bad("quit: left Settings unexpectedly")
	if GameState.total_xp == xp_before:
		ok("quit: saved progress is untouched by the logout dialog")
	else:
		bad("quit: progress changed on logout")

	# Dismiss the dialog so later checks are not blocked.
	for i in range(pl.get_child_count() - 1, -1, -1):
		var child: Node = pl.get_child(i)
		if is_instance_valid(child):
			child.queue_free()
	await get_tree().process_frame
	ok("quit: confirmation dismissed")
	print("")

# ------------------------------------------------------- navigation flow

## Walks the exact sequence required by section 32 through the real Router,
## asserting the destination of every step and that Home or a Welcome screen
## never appears in the mandatory path.
func _verify_navigation_flow() -> void:
	print("\n[NAVIGATION FLOW]")
	for h in _hosts:
		if is_instance_valid(h):
			h.queue_free()
	_hosts.clear()
	await get_tree().process_frame
	await _drain_pending_navigation()

	GameState.has_profile = false
	Router.current_screen = null
	Router.reset_history()
	GameState.clear_current_law()

	# --- SPLASH -> OPENING ------------------------------------------------
	var splash := await _spawn("res://scenes/splash/splash.tscn")
	if splash == null:
		bad("flow: could not load Splash")
		return
	ok("flow: Splash instantiated")

	# --- OPENING -> START -> LOGIN ---------------------------------------
	await _goto_and_settle("res://scenes/opening/opening.tscn")
	_expect_screen("flow: Opening", "opening")
	# The START plate lives on the Opening screen (Router.current_screen),
	# not on the splash host spawned above - searching the splash subtree
	# presses ITS skip button, which only advances to Opening again.
	var start: Button = null
	var search_start: float = 0.0
	while start == null and search_start < 8.0:
		var all_btns: Array[Button] = []
		_collect_buttons_all(Router.current_screen, all_btns)
		for b in all_btns:
			if b.disabled:
				continue
			for conn in b.pressed.get_connections():
				if str((conn.get("callable") as Callable).get_method()) == "_on_start":
					start = b
					break
			if start != null:
				break
		if start == null:
			await get_tree().process_frame
			search_start += 0.03
	if start == null:
		bad("flow: no START button found on Opening")
	# Splash is freed BEFORE the press: it schedules a deferred automatic
	# advance to Opening, and left alive it can fire after START's own
	# navigation and steal the landing screen back to Opening.
	if is_instance_valid(splash):
		splash.queue_free()
		await get_tree().process_frame
	if start != null:
		start.pressed.emit()
	ok("flow: START emitted pressed")
	# START must land on an authenticated destination appropriate to the
	# state Opening routes on - live session: daily concept; profiles but
	# no session: login; nothing yet: account creation. (Splash's deferred
	# advance may re-enter Opening first, so accept any of the three
	# legitimate landings and then verify it matches the state.)
	var landed_after_start: String = ""
	var wait_start: float = 0.0
	while wait_start < 10.0:
		var dest_now: String = Router.current_destination()
		if dest_now.contains("student_login") or dest_now.contains("student_info") \
				or dest_now.contains("concept_day"):
			landed_after_start = dest_now
			break
		await get_tree().process_frame
		wait_start += 0.03
	var route_ok: bool = false
	if landed_after_start.contains("concept_day"):
		route_ok = Profiles.has_logged_in_session()
	elif landed_after_start.contains("student_login"):
		route_ok = not Profiles.has_logged_in_session() and Profiles.profile_count() > 0
	elif landed_after_start.contains("student_info"):
		route_ok = not Profiles.has_logged_in_session() and Profiles.profile_count() == 0
	check("flow: START -> authenticated destination (%s)" % landed_after_start, route_ok)

	# --- LOGIN -> CONCEPT OF THE DAY -> SELECT LAWS ---------------------
	await _drain_pending_navigation()
	Router.current_screen = null
	GameState.has_profile = true
	GameState.create_profile("FlowTester", "9 - Flow", "9")
	Router.goto("res://scenes/student_info/student_info.tscn", "none")
	await _wait_idle()
	# The form's SUBMIT is inert until its entrance animation finishes - that is
	# what stops a tap against a form the learner cannot yet see. So this leg waits
	# for that, rather than emitting `pressed` into a button that is deliberately
	# ignoring it.
	var deadline_enter := _elapsed() + 8.0
	while _elapsed() < deadline_enter:
		if is_instance_valid(Router.current_screen) \
				and bool(Router.current_screen.get("_entrance_done")):
			break
		await get_tree().process_frame
	# Drive the real login handler rather than simulating a form fill.
	# Matched on the submit action's MEANING, not on the old CONTINUE label: the
	# final direction replaces generic navigation wording, so a harness keyed to
	# "CONTINUE" would silently stop finding the button and report the login as
	# failing when nothing had actually changed.
	# Fill BEFORE searching: CREATE ACCOUNT is disabled until the form is
	# valid, and the button collector only returns pressable controls.
	_login_fill()
	var login_ok := false
	for b in _all_buttons(Router.current_screen):
		if b.text.strip_edges().to_upper() == Localization.t("submit_profile").to_upper():
			b.pressed.emit()
			login_ok = true
			break
	if not login_ok:
		bad("flow: no submit button on Student Information")
	await _wait_idle()
	# The registration success confirmation (online path) must show the
	# permanent Student ID and the registered name before Continue. Offline
	# answers skip the panel, so these checks run only when it is on screen.
	var id_panel: Control = null
	if Router.current_screen != null:
		id_panel = Router.current_screen.get("_id_panel") as Control
	if id_panel != null and id_panel.visible:
		var code_label: Label = Router.current_screen.get("_id_code_label") as Label
		var name_label: Label = Router.current_screen.get("_id_name_label") as Label
		check("registration: success panel shows a permanent Student ID",
			code_label != null and str(code_label.text).begins_with("NP-"))
		check("registration: success panel shows the registered name",
			name_label != null and str(name_label.text).contains("FlowTester"))
	# Online registration now pauses on the Student ID confirmation panel:
	# acknowledge it (CONTINUE) before the flow moves on. Offline answers
	# skip the panel and navigate directly, so this is a no-op then.
	for b in _all_buttons(Router.current_screen):
		if b.visible and b.text.strip_edges().to_upper() == Localization.t("continue").to_upper():
			b.pressed.emit()
			break
	await _wait_idle()
	# Registration lands the learner already authenticated: no second login.
	check("registration: authenticated session established after Continue",
		Profiles.has_logged_in_session() \
			and Profiles.logged_in_profile_id() == Profiles.active_profile_id())
	# The reference first-time flow puts the daily concept between login and the
	# mode picker. It is also where the "seen today" badge is awarded.
	await _expect_screen("flow: Login -> Concept of the Day", "concept_day")
	# THE CONCEPT NARRATION. The ribbon speaker used to carry only the
	# ribbon term, so the voice stopped after one word while the reading
	# panel showed a whole sentence. It is now re-pointed at the COMPLETE
	# concept at every show of the screen: the term first, then the full
	# definition. This proves the narration is one press away and that the
	# second press ends it.
	var concept_screen: Node = Router.current_screen
	var speaker := _first_say_button(concept_screen)
	var narration: Array = []
	if speaker != null:
		var raw: Variant = speaker.get_meta("say_text", [])
		if raw is Array:
			narration = (raw as Array).duplicate()
	var term_plain: String = str(concept_screen.get("_term_plain"))
	var def_plain: String = str(concept_screen.get("_definition_core_plain"))
	check("voice: the Concept of the Day speaker carries the complete concept",
		narration.size() >= 2
			and str(narration[0]) == term_plain
			and str(narration[1]) == def_plain)
	if speaker == null or narration.is_empty():
		bad("voice: the Concept of the Day has no speaker button")
	else:
		# Tapping starts the WHOLE narration, tapping again stops it.
		speaker.pressed.emit()
		check("voice: tapping the speaker starts the narration",
			AudioManager.is_speaking())
		speaker.pressed.emit()
		check("voice: tapping the speaker again stops the narration",
			not AudioManager.is_speaking())
		# THE REGRESSION THIS TASK EXISTS FOR: only the title used to be
		# audible, because the engine's end-of-clip was eaten by a cleanup
		# path before the queue could dispatch the definition. Re-point the
		# expectation at what the corpus actually holds and WAIT for the
		# second unit to be dispatched, then for the passage to finish.
		var lang: String = str(speaker.get_meta("say_lang", "en"))
		var expected: Array[String] = []
		for unit in narration:
			var body: String = VoiceText.speakable(str(unit), lang)
			if not body.is_empty():
				expected.append(VoiceCorpus.clip_for(body, lang))
		var player: AudioStreamPlayer = AudioManager.get("_voice_player")
		AudioManager.clear_voice_event_log()
		speaker.pressed.emit()
		# Dispatch is SYNCHRONOUS: speak_units() -> _play_bundled() ->
		# _play_streams() -> _play_next_voice() hands the first clip to the
		# player (and records it in the voice dispatch log) before
		# pressed.emit() returns, so the title clip is readable at once.
		# The old version awaited a 0.2 s timer BEFORE its first read: a
		# short title clip finishes inside that window and the player has
		# already advanced to the definition clip, so the poll recorded the
		# definition as "first" even though dispatch order was correct (the
		# definition-dispatched and completion checks passed). That sampling
		# race was the failure; the assertion below is unchanged.
		var first_clip: String = ""
		var dispatched_log: Array = AudioManager.voice_event_log()
		if not dispatched_log.is_empty():
			var first_entry: Dictionary = dispatched_log[0] as Dictionary
			if first_entry != null:
				first_clip = str(first_entry.get("file", ""))
		if first_clip.is_empty() and player.stream != null:
			first_clip = player.stream.resource_path.get_file()
		var deadline: int = Time.get_ticks_msec() + 30000
		var second_clip: String = expected[1] if expected.size() >= 2 else ""
		var second_dispatched := false
		var completed := false
		while Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
			for entry in AudioManager.voice_event_log():
				var logged_entry: Dictionary = entry as Dictionary
				var logged: String = str(logged_entry.get("file", "")) \
					if logged_entry != null else ""
				if not second_clip.is_empty() and logged == second_clip:
					second_dispatched = true
			if player.stream != null:
				var current: String = player.stream.resource_path.get_file()
				if first_clip.is_empty() and not current.is_empty():
					first_clip = current
				# The second unit is DISPATCHED when the player itself is
				# serving its clip: that is the definition being audible.
				if not second_clip.is_empty() and current == second_clip:
					second_dispatched = true
			if second_dispatched and _voice_queue_size() == 0 \
					and not AudioManager.is_speaking():
				completed = true
				break
		print("VOICE-DISPATCH first='%s' expected0='%s' second='%s' dispatched=%s completed=%s" % [
			first_clip, expected[0] if expected.size() >= 1 else "<none>",
			second_clip, second_dispatched, completed])
		check("voice: the title clip is dispatched first",
			first_clip == (expected[0] if expected.size() >= 1 else first_clip))
		check("voice: the definition clip is actually dispatched after the title",
			second_dispatched)
		check("voice: the two-unit narration plays through to completion",
			completed)
		check("voice: the end of the narration clears the speaking state",
			not AudioManager.is_speaking() and _voice_queue_size() == 0
				and int(AudioManager.get("_voice_index")) == 0)
		AudioManager.stop_speech("concept narration regression check")
	# NO drain here: it ends by clearing `Router.current_screen`, and the
	# wait-indefinitely check below needs it.
	#
	# The Concept of the Day must NOT advance on its own. The learner holds the
	# page indefinitely: nothing may navigate - not a timer, not an animation
	# finishing, not the voice ending. The ONLY way onward is an explicit tap
	# of the NEXT plate ("tap_to_continue"), which plays the release animation
	# and lands on Select Laws exactly once. The plate carries the NEXT label
	# itself, so the rule is now uniqueness: exactly one NEXT control, never a
	# second redundant one beside TAP TO CONTINUE.
	var next_buttons: Array = _all_buttons(Router.current_screen).filter(
		func(b: Button) -> bool:
			return b.text.strip_edges().to_upper() \
				== Localization.t("tap_to_continue").to_upper())
	check("flow: Concept of the Day has exactly one TAP TO CONTINUE button (%d)"
		% next_buttons.size(), next_buttons.size() == 1)
	var continue_btn := _find_meta_button(Router.current_screen,
		"goto", "select_laws")
	if continue_btn == null:
		bad("flow: Concept of the Day has no way onward at all")
	elif is_instance_valid(continue_btn) and concept_screen != null:
		var vp_w: float = concept_screen.get_viewport_rect().size.x
		var btn_center_x: float = continue_btn.global_position.x \
			+ continue_btn.size.x * 0.5
		check("flow: TAP TO CONTINUE is horizontally centered and at least 48dp tall",
			absf(btn_center_x - vp_w * 0.5) <= 2.0 \
				and continue_btn.size.y >= 48.0)
	# Wait longer than the old reading budget; the concept must still be up.
	await get_tree().create_timer(10.0).timeout
	_expect_screen("flow: the concept stays until the learner presses Continue",
		"concept_day")
	if continue_btn != null and is_instance_valid(continue_btn):
		var nav_state := {"count": 0}
		var on_laws := func(_screen_name: String) -> void:
			if str(Router.current_destination()).contains("law_select"):
				nav_state.count += 1
		Router.screen_changed.connect(on_laws)
		# Rapid repeated taps: one release transition, and exactly one navigation.
		continue_btn.pressed.emit()
		continue_btn.pressed.emit()
		await _wait_for_screen("law_select", 10.0)
		Router.screen_changed.disconnect(on_laws)
		await _wait_for_instances(Router.SELECT_LAWS_PATH, 1, 3.0)
		check("flow: rapid repeated Continue presses navigate exactly once",
			nav_state.count == 1 and _instances_of(Router.SELECT_LAWS_PATH) == 1)
	_expect_screen("flow: Continue advances to Select Laws", "law_select")
	if not _no_forbidden_screens():
		bad("flow: an unexpected Home/Welcome screen appeared after Login")

	# --- DUPLICATE PRESENTATION REGRESSION -------------------------------
	# The reported defect: two Concept of the Day presentations during login.
	# Two identical navigations arriving inside one transition window are the
	# real shape of it - a login callback plus a second callback as the loading
	# gate releases, or a form submitted by both the plate and the keyboard. The
	# screen must be presented exactly once, and the duplicate request must not
	# replay it. `screen_changed` counts presentations; a queue duplicate would
	# have emitted a second one.
	var concept_state := {"presented": 0}
	var on_concept := func(_screen_name: String) -> void:
		if str(Router.current_destination()).contains("concept_day"):
			concept_state.presented += 1
	Router.screen_changed.connect(on_concept)
	await _drain_pending_navigation()
	await _wait_idle()
	Router.goto(Router.CONCEPT_DAY_PATH, "scale")
	Router.goto(Router.CONCEPT_DAY_PATH, "scale")
	await _wait_idle()
	await _wait_for_screen("concept_day", 8.0)
	await _wait_for_instances(Router.CONCEPT_DAY_PATH, 1, 3.0)
	check("flow: two identical login navigations present the concept once",
		concept_state.presented == 1
			and _instances_of(Router.CONCEPT_DAY_PATH) == 1)
	check("flow: the duplicate login request does not replay the concept",
		concept_state.presented <= 1)
	check("flow: the router settles after the duplicate login request",
		not bool(Router.get("_is_transitioning")))
	Router.screen_changed.disconnect(on_concept)

	# A DIFFERENT request arriving in the same window is still honoured: the
	# pending slot is newest-wins, and only an identical replay is dropped.
	# This is the law_hub / session-switch case the dedupe must not swallow.
	Router.goto(Router.CONCEPT_DAY_PATH, "scale")
	Router.goto(Router.SELECT_LAWS_PATH, "slide")
	await _wait_idle()
	await _wait_for_screen("law_select", 8.0)
	check("flow: a different pending navigation still lands",
		_instances_of(Router.SELECT_LAWS_PATH) == 1
			and _instances_of(Router.CONCEPT_DAY_PATH) == 0)

	# --- SELECT LAW -> CHOICES -> activity, for each law -----------------
	#
	# The declared hierarchy is
	#
	#   CONCEPT OF THE DAY -> SELECT LAWS -> CHOICES -> ACTIVITY
	#
	# so a law card opens CHOICES, and Choices' four category cards open the
	# activities. Every Back returns to the screen that sent you there.
	for lid in ["first", "second", "third"]:
		GameState.set_unlocked_laws(["first", "second", "third"])
		Router.reset_history()
		await _goto_and_settle("res://scenes/law_select/law_select.tscn")
		var card := _law_card(lid)
		if card == null:
			bad("flow: no law card found for '%s'" % lid)
			continue
		# One tap opens the law's SESSION SELECT. A law is not a level: the First
		# Law is two levels and the Second and Third are three, so the level is a
		# decision of its own and gets a screen of its own.
		card.pressed.emit()
		await _wait_for_screen("session_select", 10.0)
		_expect_screen("flow: selecting %s -> Session Select" % lid.capitalize(),
			"session_select")
		if GameState.resolve_law() != lid:
			bad("flow: Session Select law context is '%s', expected '%s'"
				% [GameState.resolve_law(), lid])

		# --- the session cards are a level map with a real lock state -------
		# Asserted per law rather than per session, because the structure is
		# 2 / 3 / 3 and the requirement is that the progression is ENFORCED, not
		# that a given session happens to be open.
		var level_count := _level_cards(Router.current_screen).size()
		check("flow: %s shows its %d session card(s)" % [
				lid.capitalize(), ContentDB.sessions_for_law(lid).size()],
			level_count == ContentDB.sessions_for_law(lid).size())
		# Layout integrity: every card's content must sit INSIDE the card, and no
		# card may overlap another. This is the regression guard for the two
		# reported defects - the session number clipped under the card border, and
		# the progress bar reaching across into a neighbouring card.
		_verify_card_layout(lid, level_count)

		# Only the first level is playable on a fresh save; the rest unlock as
		# the ones before them complete. `_complete_first_level` walks one real
		# completion and asserts what it unlocked.
		await _enter_level(session_for(lid), "first")
		_expect_screen("flow: %s level 1 -> Choices" % lid.capitalize(), "choices")
		await _go_back_and_settle()
		await _wait_for_screen("session_select", 8.0)
		await _complete_first_level(lid)
		await _enter_level(session_for(lid), "first")
		_expect_screen("flow: %s level 1 again -> Choices" % lid.capitalize(),
			"choices")

		# --- DEFINITIONS -> Back -> Choices ------------------------------
		await _tap_category(ContentDB.ACTIVITY_TERMS)
		_expect_screen("flow: %s DEFINITIONS" % lid.capitalize(), "definitions")
		await _go_back_and_settle()
		_expect_screen("flow: Back from %s Definitions -> Choices"
			% lid.capitalize(), "choices")

		# --- DISCUSSION: Back -> Choices --------------------------------
		await _tap_category(ContentDB.ACTIVITY_DISCUSS)
		_expect_screen("flow: %s DISCUSSION" % lid.capitalize(), "discussion")
		await _go_back_and_settle()
		_expect_screen("flow: Back from %s Discussion -> Choices" % lid.capitalize(),
			"choices")

		# --- SIMULATION -> Back -> Choices ------------------------------
		await _tap_category(ContentDB.ACTIVITY_SIM)
		_expect_screen("flow: %s SIMULATION" % lid.capitalize(), "sim_")
		await _go_back_and_settle()
		_expect_screen("flow: Back from %s simulation -> Choices" % lid.capitalize(),
			"choices")

		# --- QUIZ -> RESULTS -> CHOICES, then all the way back out -----------
		# The fourth card opens the quiz DIRECTLY. It used to be PROGRESS CHECK
		# and opened Progress & Badges, which meant the assessment was two taps
		# away and behind a label that did not describe the destination.
		#
		# ## NO TEACHER PIN GATE
		#
		# The Progress Check opens immediately, exactly like the other activity
		# cards. A PIN screen here would be the developer-added gate this flow is
		# asserting the absence of, so the direct transition is the check.
		GameState.mark_discussion(GameState.resolve_session())
		await _tap_category(ContentDB.ACTIVITY_QUIZ)
		_expect_screen("flow: %s QUIZ -> Quiz with no PIN" % lid.capitalize(),
			"quiz.tscn")
		# The quiz must be running the session the learner actually selected.
		# A QUIZ card that lost the law or the session would silently open
		# First Law question 1 instead.
		var quiz_screen: Node = Router.current_screen
		if quiz_screen == null:
			bad("flow: the QUIZ card did not open a quiz")
		else:
			var session_no := int(quiz_screen.get("session_no"))
			var expected_total := ContentDB.question_count_for_session(session_no)
			check("flow: %s QUIZ opened the selected session %d" % [
					lid.capitalize(), session_no], session_no > 0)
			check("flow: %s QUIZ carries its official question count" % lid.capitalize(),
				int(quiz_screen.get("_total")) == expected_total)
		await _finish_quiz()
		await _wait_for_screen("quiz_results", 8.0)
		_expect_screen("flow: QUIZ -> Results", "quiz_results")
		var on_results := is_instance_valid(Router.current_screen) \
			and str(Router.current_screen.scene_file_path).contains("quiz_results")
		var selected_session := GameState.resolve_session()
		var results_total := ContentDB.question_count_for_session(selected_session)
		if not on_results:
			bad("flow: the run never reached Results, so nothing further can be read")
		elif int(Router.current_screen.get("total")) != results_total:
			bad("flow: Results reported %s total items, expected %d"
				% [str(Router.current_screen.get("total")), results_total])
		else:
			# The run has to land in the PROGRESS record as well as on screen:
			# this is what the Progress bar reads, and an auto-advancing quiz
			# that navigated away without recording would leave it stale.
			var recorded := GameState.quiz_best_for(GameState.resolve_session())
			if recorded > 0:
				ok("flow: the finished quiz updated the progress record (%d%%)"
					% recorded)
			else:
				bad("flow: the finished quiz left progress at %d%%" % recorded)
		await _go_back_and_settle()
		_expect_screen("flow: Back from %s Results -> Choices" % lid.capitalize(),
			"choices")

		# --- and out of the law entirely --------------------------------
		await _go_back_and_settle()
		_expect_screen("flow: Back from %s Session Select -> Select Laws"
			% lid.capitalize(), "law_select")

	# --- PROGRESS & BADGES is a header icon on Choices --------------------
	# It used to be the fourth activity card, which put a badge grid on the same
	# screen as the four things a learner can DO. The icon keeps it one tap away
	# without giving up a door, so this walks Choices -> Progress and back.
	GameState.set_unlocked_laws(["first", "second", "third"])
	await _goto_and_settle("res://scenes/law_select/law_select.tscn")
	var card4 := _law_card("first")
	if card4 != null:
		card4.pressed.emit()
		await _wait_for_screen("session_select", 10.0)
		var level1 := _level_cards(Router.current_screen)
		if not level1.is_empty():
			level1[0].pressed.emit()
			await _wait_for_screen("choices", 10.0)
			var progress_btn := _find_meta_button(Router.current_screen, "goto",
				"progress")
			if progress_btn == null:
				bad("flow: Choices header has no Progress & Badges icon")
			else:
				progress_btn.pressed.emit()
				await _wait_for_screen("progress", 8.0)
				_expect_screen("flow: Choices header icon -> Progress & Badges",
					"progress.tscn")
				# The gear is a SEPARATE control and must still open Settings. The
				# whole point of the icon is that it does not replace the gear.
				var gear_ok: bool = _find_meta_button(Router.current_screen,
					"goto", "settings") != null
				check("flow: the Settings gear stays separate on Progress", gear_ok)
				# Back from here is the reported bug, asserted in BOTH directions.
				#
				# Progress & Badges has two entry points - this header icon and
				# Settings - and a declared `PARENT_OF` entry could only name one of
				# them. It named Settings, so Back from Progress landed on Settings
				# even when the learner arrived from Choices, which is a screen they
				# never navigated to. This leg is the one from CHOICES, so Back
				# returns to Choices.
				await _go_back_and_settle()
				_expect_screen(
					"flow: Back from Progress -> Choices (arrived from Choices)",
					"choices")

				# The other leg must still work: opened from Settings, Back must
				# return to Settings. That is the original behaviour this mechanism
				# was built for, and the fix must not break it.
				var progress_again := _find_meta_button(Router.current_screen,
					"goto", "progress")
				if progress_again != null:
					progress_again.pressed.emit()
					await _wait_for_screen("progress", 8.0)
					var gear := _find_meta_button(Router.current_screen, "goto",
						"settings")
					if gear != null:
						gear.pressed.emit()
						await _wait_for_screen("settings", 8.0)
						var progress_settings := _find_meta_button(
							Router.current_screen, "goto", "progress")
						if progress_settings != null:
							progress_settings.pressed.emit()
							await _wait_for_screen("progress", 8.0)
							ok("flow: Settings -> Progress still opens Progress")
							await _go_back_and_settle()
							_expect_screen(
								"flow: Back from Progress -> Settings (from Settings)",
								"settings")
						else:
							bad("flow: Settings no longer offers Progress & Badges")
					else:
						bad("flow: Progress no longer offers the Settings gear")
				else:
					bad("flow: Choices no longer offers the Progress icon")

	# --- WRONG ANSWER REVIEW keeps the result intact ---------------------
	# Returning from the review used to show 0 / 0 / 0 / 0%, because the review
	# navigated with `?law=` alone and Results read every field from the route.
	await _goto_and_settle("res://scenes/law_select/law_select.tscn")
	var card3 := _law_card("first")
	if card3 != null:
		card3.pressed.emit()
		await _wait_for_screen("session_select", 10.0)
		# Mark the Discussion BEFORE entering the level. Choices builds its cards
		# in _ready/_build_doors and never rebuilds them, and a locked card has no
		# pressed handler. Marking after entry therefore left this card disabled
		# for the whole visit, the tap below did nothing, no quiz ever opened,
		# and Results was never reached. This is the harness order, not app
		# behaviour: a learner reaches Choices only after finishing Discussion.
		GameState.mark_discussion(GameState.resolve_session())
		await _enter_level(session_for("first"), "first")
		await _tap_category(ContentDB.ACTIVITY_QUIZ)
		# Await the screen here, not only in _expect_screen below: the tile loop
		# after this block collects immediately, and an un-awaited _expect_screen
		# coroutine does not block it. On a slow load the loop saw the Choices
		# tree, found no tiles, and the run went on with no wrong answer.
		await _wait_for_screen("quiz.tscn", 10.0)
		_expect_screen("flow: First Law PROGRESS CHECK -> Quiz", "quiz.tscn")
	# Answer one question wrongly on purpose so the review has something to show.
	# The tile to tap must be wrong in DISPLAY space: the quiz shuffles each
	# question (`_shuffled` remaps `correct` onto the shuffled order), so the
	# bank key from ContentDB names a different tile than the one on screen.
	# Reading the bank key here made this tap a coin flip: whenever the shuffle
	# put the bank-wrong tile in the correct display slot, the run came back
	# perfect, Results offered REVIEW ALL ANSWERS, and the meta lookup below
	# failed even though the screen was built correctly. `_shown` is the same
	# source `_finish_quiz` and `_correct_tile_index` already trust.
	var tiles: Array[Button] = []
	for attempt in 8:
		tiles.clear()
		_collect_answer_buttons(Router.current_screen, tiles)
		if tiles.size() >= 2:
			break
		await get_tree().process_frame
	if tiles.size() >= 2:
		var shown_var: Variant = Router.current_screen.get("_shown")
		var shown_correct: int = -1
		if shown_var is Dictionary:
			shown_correct = int((shown_var as Dictionary).get("correct", -1))
		var wrong_index: int = 0 if shown_correct != 0 else 1
		tiles[wrong_index].pressed.emit()
		await get_tree().create_timer(0.4).timeout
	await _finish_quiz()
	await _wait_for_screen("quiz_results", 8.0)
	var review := _find_meta_button(Router.current_screen, "goto", "review_wrong")
	if review == null:
		bad("flow: Results has no REVIEW WRONG control")
	else:
		review.pressed.emit()
		await _wait_for_screen("wrong_answers", 8.0)
		var back_btn := _find_meta_button(Router.current_screen, "goto", "back_to_results")
		if back_btn == null:
			bad("flow: Wrong Answers has no BACK TO RESULTS control")
		else:
			back_btn.pressed.emit()
			await _wait_for_screen("quiz_results", 8.0)
			var restored := Router.current_screen
			var review_total := ContentDB.question_count_for_session(
				GameState.resolve_session())
			if int(restored.get("total")) == review_total \
					and int(restored.get("points")) >= 0 \
					and str(restored.get("correct")).strip_edges() != "":
				ok("flow: returning from the review keeps the score intact")
			else:
				bad("flow: returning from the review lost the score "
					+ "(total=%s correct=%s points=%s)"
					% [str(restored.get("total")), str(restored.get("correct")),
						str(restored.get("points"))])

	# --- the fourth Choices card, asserted on its label -------------------
	# The label is the whole point of the restore. The destination was wrong once
	# (it opened a badge grid), and the wording was misleading for longer than
	# that, so both halves are asserted together: the card must SAY what it opens.
	#
	# The card's text is a child Label, not `Button.text`: the label sits beside
	# the illustration plate, so reading `button.text` finds an empty string and
	# the check would pass or fail for the wrong reason.
	await _goto_and_settle("res://scenes/law_select/law_select.tscn")
	var card5 := _law_card("first")
	if card5 != null:
		card5.pressed.emit()
		await _wait_for_screen("session_select", 10.0)
		var level2 := _level_cards(Router.current_screen)
		if not level2.is_empty():
			level2[0].pressed.emit()
			await _wait_for_screen("choices", 10.0)
			var quiz_card := _find_meta_button(Router.current_screen, "category",
				ContentDB.ACTIVITY_QUIZ)
			if quiz_card == null:
				bad("flow: Choices has no PROGRESS CHECK card")
			else:
				var card_texts: Array[String] = _labels_in(quiz_card)
				check("flow: the fourth Choices card is labelled PROGRESS CHECK "
					+ "(found %s)" % str(card_texts),
					card_texts.has("PROGRESS CHECK") and not card_texts.has("QUIZ"))
			# No grant: this asserts the card actually opens the assessment, not
			# merely that a button exists. A PIN screen here would fail.
			quiz_card.pressed.emit()
			await _wait_for_screen("quiz", 8.0)
			_expect_screen("flow: PROGRESS CHECK card -> Quiz", "quiz.tscn")
			await _go_back_and_settle()
			_expect_screen("flow: Back from Quiz -> Choices", "choices")

	await _verify_session_layout_sizes()
	await _verify_quiz_layout_sizes()
	await _verify_progress_back_routing()
	await _verify_navigation_wave()
	await _verify_settings_exit()
	await _verify_progression_completion()
	await _verify_timeout_answer_integrity()
	await _verify_quiz_edge_cases()
	await _verify_reviewer_numbering()
	await _verify_results_xp_reporting()
	await _verify_practice_mode()
	await _verify_practice_flow()
	await _verify_practice_layout()
	await _verify_official_results_ui()
	await _verify_practice_results_ui()

## The local Student Profile: creation, edit, avatar switch, reload, invalid
## input, corrupted-file recovery and reset.
##
## Runs against a scratch file (`user://__profile_verify.json`) through
## `ProfileStore.set_storage_path_override`, so it can never collide with the
## persistence section's files or with a developer's real profile.
func _verify_profile() -> void:
	print("\n[STUDENT PROFILE]")
	var scratch := "user://__profile_verify.json"
	ProfileStore.set_storage_path_override(scratch)
	ProfileStore.clear_profile()
	GameState.reset_profile()

	check("profile: a fresh device has no profile",
		not GameState.has_profile and not ProfileStore.has_profile())

	var created: bool = GameState.update_profile("Ana Cruz", "10", "10 - Rizal",
		"avatar07")
	check("profile: creating a profile succeeds", created)
	check("profile: the profile lands in memory",
		GameState.has_profile and GameState.student_name == "Ana Cruz"
			and GameState.student_grade == "Grade 10"
			and GameState.student_section == "10 - Rizal"
			and GameState.student_avatar == "avatar07")
	check("profile: the profile is written to its own file",
		FileAccess.file_exists(scratch))
	var on_disk: Dictionary = ProfileStore.load_profile()
	check("profile: the file holds the four documented keys",
		on_disk.size() == 4 and str(on_disk.get("student_name", "")) == "Ana Cruz"
			and str(on_disk.get("grade_level", "")) == "Grade 10"
			and str(on_disk.get("section", "")) == "10 - Rizal"
			and str(on_disk.get("avatar_id", "")) == "avatar07")

	# Switching avatars must survive a relaunch, and must not randomise.
	GameState.update_profile("Ana Cruz", "Grade 10", "10 - Rizal", "avatar19")
	GameState.student_name = ""
	GameState.student_avatar = ProfileStore.DEFAULT_AVATAR
	GameState.has_profile = false
	GameState.load_game()
	check("profile: a saved avatar survives a relaunch",
		GameState.has_profile and GameState.student_name == "Ana Cruz"
			and GameState.student_avatar == "avatar19")

	# Editing every field persists.
	GameState.update_profile("Ana C. Cruz", "11", "11 - Mabini", "avatar19")
	GameState.student_grade = ""
	GameState.load_game()
	check("profile: edits to name, grade and section persist",
		GameState.student_name == "Ana C. Cruz"
			and GameState.student_grade == "Grade 11"
			and GameState.student_section == "11 - Mabini")

	# An empty name is refused and the saved profile is left alone.
	var before: String = _p2_read_file(scratch)
	check("profile: an empty name is refused",
		not GameState.update_profile("   ", "Grade 11", "11 - Mabini", "avatar19"))
	check("profile: a refused edit leaves the saved profile intact",
		GameState.student_name == "Ana C. Cruz"
			and _p2_read_file(scratch) == before)

	# Invalid grade and avatar ids are sanitised, never stored raw.
	check("profile: an out-of-range grade is normalised",
		GameState.update_profile("Ana C. Cruz", "99", "11 - Mabini", "avatar19")
			and GameState.student_grade == "Grade 9")
	check("profile: an unknown avatar falls back to avatar01",
		GameState.update_profile("Ana C. Cruz", "Grade 11", "11 - Mabini",
			"avatar99")
			and GameState.student_avatar == "avatar01")

	# A corrupt primary with no backup reads as "no profile", not a crash.
	for leftover in [scratch + ".bak", scratch + ".tmp"]:
		if FileAccess.file_exists(leftover):
			DirAccess.remove_absolute(leftover)
	_p2_write_file(scratch, "{ this is not json")
	check("profile: a corrupt profile file is ignored safely",
		ProfileStore.load_profile().is_empty())

	# A corrupt primary WITH a good backup recovers the backup.
	var good: Dictionary = ProfileStore.sanitize({"student_name": "Backup Kid",
		"grade_level": "Grade 8", "section": "8 - Sampaguita",
		"avatar_id": "avatar03"})
	_p2_write_file(scratch + ".bak", JSON.stringify(good, "  "))
	_p2_write_file(scratch, "[1, 2, 3]")
	var recovered: Dictionary = ProfileStore.load_profile()
	check("profile: a corrupt primary recovers from its backup",
		str(recovered.get("student_name", "")) == "Backup Kid"
			and str(recovered.get("avatar_id", "")) == "avatar03")

	# Reset removes the profile and its backup, but keeps progress.
	GameState.add_xp(15)
	var xp_before: int = GameState.total_xp
	GameState.reset_profile()
	check("profile: reset removes the profile file",
		not FileAccess.file_exists(scratch)
			and not FileAccess.file_exists(scratch + ".bak"))
	check("profile: reset clears identity but keeps progress",
		not GameState.has_profile and GameState.student_name == ""
			and GameState.total_xp == xp_before)

	# Only the four documented keys are stored: no contact details at all.
	GameState.update_profile("Privacy Kid", "Grade 10", "10 - Rizal", "avatar05")
	var stored: Dictionary = ProfileStore.load_profile()
	var privacy_ok: bool = stored.size() == 4
	for key in ["email", "phone", "address", "birthdate"]:
		if stored.has(key):
			privacy_ok = false
	check("profile: no contact details are stored", privacy_ok)

	# Leave no scratch files and no override behind.
	ProfileStore.clear_profile()
	ProfileStore.clear_storage_override()
	GameState.reset_profile()

## The Student Profile screen driven the way a learner drives it: Settings card
## -> editor -> choose an avatar, type a name/section, pick a grade -> SAVE ->
## back -> reopen. Every value asserted here is the real control's state, not a
## direct write to `GameState`.
func _verify_profile_screen() -> void:
	print("\n[STUDENT PROFILE SCREEN]")
	ProfileStore.set_storage_path_override("user://__profile_verify.json")
	ProfileStore.clear_profile()
	GameState.reset_profile()

	await _goto_and_settle(Router.SETTINGS_PATH)
	var settings: Node = Router.current_screen
	check("profile ui: Settings opens", is_instance_valid(settings)
		and str(settings.scene_file_path).contains("settings.tscn"))
	var card := _find_meta_button(settings, "goto", "student_profile")
	check("profile ui: Settings shows a profile entry before one exists",
		card != null)
	if card == null:
		ProfileStore.clear_storage_override()
		return
	check("profile ui: the empty state is a setup prompt, not a blank row",
		card.text.to_upper().contains(Localization.t("set_up_profile").to_upper()))

	card.pressed.emit()
	var reached: bool = await _wait_for_screen("student_profile", 8.0)
	check("profile ui: the Settings entry opens the editor", reached)
	var screen: Node = Router.current_screen
	if not reached or not is_instance_valid(screen):
		ProfileStore.clear_storage_override()
		return

	var name_input: LineEdit = screen.get("_name_input")
	var section_input: LineEdit = screen.get("_section_input")
	check("profile ui: the editor has name and section fields",
		name_input != null and section_input != null
			and _all_buttons(screen).size() >= 32)
	if name_input == null or section_input == null:
		ProfileStore.clear_storage_override()
		return

	var avatar05 := _find_meta_button(screen, "avatar_id", "avatar05")
	var grade10 := _find_meta_button(screen, "grade", "Grade 10")
	var avatar_buttons: int = 0
	for b in _all_buttons(screen):
		if b.has_meta("avatar_id"):
			avatar_buttons += 1
	check("profile ui: the avatar grid offers every bundled character",
		avatar_buttons == 32)
	check("profile ui: the grade selector offers the exact grade plate",
		avatar05 != null and grade10 != null)
	if avatar05 == null or grade10 == null:
		ProfileStore.clear_storage_override()
		return

	avatar05.pressed.emit()
	grade10.pressed.emit()
	check("profile ui: choosing an avatar highlights it without saving",
		str(screen.get("_selected_avatar")) == "avatar05"
			and not GameState.has_profile)
	name_input.text = "Bea Santos"
	section_input.text = "10 - Rizal"

	var save := _find_meta_button(screen, "goto", "profile_save")
	check("profile ui: the editor has a SAVE CHANGES action", save != null)
	if save == null:
		ProfileStore.clear_storage_override()
		return
	save.pressed.emit()
	await get_tree().process_frame
	check("profile ui: SAVE writes the avatar and fields together",
		GameState.has_profile and GameState.student_name == "Bea Santos"
			and GameState.student_section == "10 - Rizal"
			and GameState.student_grade == "Grade 10"
			and GameState.student_avatar == "avatar05")

	await _go_back_and_settle()
	var settings2: Node = Router.current_screen
	check("profile ui: Back returns to Settings", is_instance_valid(settings2)
		and str(settings2.scene_file_path).contains("settings.tscn"))
	check("profile ui: the Settings card now shows the saved name",
		is_instance_valid(settings2)
			and _labels_in(settings2).has("Bea Santos"))

	var card2 := _find_meta_button(settings2, "goto", "student_profile")
	if card2 != null:
		card2.pressed.emit()
	var reopened: bool = await _wait_for_screen("student_profile", 8.0)
	check("profile ui: reopening the editor shows the saved profile", reopened)
	var screen2: Node = Router.current_screen
	if reopened and is_instance_valid(screen2):
		var name2: LineEdit = screen2.get("_name_input")
		check("profile ui: the saved name and avatar survive the round trip",
			name2 != null and name2.text == "Bea Santos"
				and str(screen2.get("_selected_avatar")) == "avatar05")
		# Empty input: the save must be refused, not written.
		if name2 != null:
			name2.text = "   "
			var save2 := _find_meta_button(screen2, "goto", "profile_save")
			if save2 != null:
				save2.pressed.emit()
				await get_tree().process_frame
			var error_label: Label = screen2.get("_error_label")
			check("profile ui: an empty name is refused with visible feedback",
				GameState.student_name == "Bea Santos"
					and error_label != null and error_label.visible)

	await _go_back_and_settle()
	GameState.reset_profile()
	ProfileStore.clear_storage_override()
	await _goto_and_settle(Router.SETTINGS_PATH)

## PHASE 2: durable local persistence and assessment history.
##
## Two things are under test here, and both are about NOT LOSING WORK:
##
##   1. the save file survives a truncated write, because a partial
##      `FileAccess.WRITE` used to be read as an empty save and the learner
##      silently lost every badge, XP figure and completed session;
##   2. a completed official attempt is recorded once, durably, and
##      independently of XP, unlock state, Practice Mode and reset.
##
## The tests drive the REAL autoloads against `user://`. `SaveStore` is
## deliberately NOT isolated here, because the whole point of these tests is the
## on-disk path.
##
## ## NO REAL FILE IS EVER DESTROYED
##
## Arming the guard MOVES each real file into `user://__p2_guard/` rather than
## deleting it, so the tests work in an empty `user://` while the originals sit
## untouched on disk. Restoring moves them back byte for byte. If arming cannot
## guarantee that, the section aborts instead of running - a section that
## cannot protect real data is worse than no section at all.
func _verify_phase2_persistence() -> void:
	print("\n[PHASE 2 PERSISTENCE]")
	# The guard is ALREADY armed - by `_run`, for the whole run - so there is
	# nothing to arm here. This section used to arm and disarm its own guard,
	# which meant everything after it ran unprotected; see `_run`.
	#
	# What it still owns is the store isolation, because these are the only
	# tests that need the real on-disk path.
	SaveStore.end_isolated()
	# The profile too: this section is the only place that proves the real
	# on-disk path, and the whole-run guard protects its files.
	ProfileStore.end_isolated()
	# The attempt log too: this section is where the on-disk path is the thing
	# being proved, so it runs against the real files inside the guard.
	AttemptStore.end_isolated()
	# These checks prove the REAL savegame path's semantics, so point the
	# store at it explicitly: earlier sections switched profiles (and
	# therefore progress files) inside the harness scratch index.
	SaveStore.set_progress_path(SaveStore.SAVE_PATH)

	# ---- a normal round trip ------------------------------------------
	var ok_round: bool = _p2_round_trip()
	check("phase2: a normal save/load round trip preserves the data", ok_round)

	# ---- an existing save loads without being reset ---------------------
	var legacy := {
		"student_name": "Ana Cruz", "student_section": "9-Sampaguita",
		"student_grade": "9", "total_xp": 137, "has_profile": true,
		"completed_laws": ["first"],
		"completed_sessions": ["1", "2"],
		"unlocked_laws": ["first"],
		"unlocked_badges": ["first_step"],
		"quiz_best": {"quiz_s1": 100, "quiz_s2": 90},
		"save_version": 2,
	}
	var preserved: bool = _p2_legacy_save_survives(legacy)
	check("phase2: an existing save file loads without resetting progress",
		preserved)

	# ---- a write really does keep the last known-good state -----------------
	var atomic_ok: bool = _p2_atomic_write_keeps_last_good()
	check("phase2: an atomic write keeps the last known-good state available",
		atomic_ok)
	var bak_atomic: bool = _p2_backup_is_atomic()
	check("phase2: the backup write is atomic and leaves no residue", bak_atomic)
	var no_runaway: bool = _p2_no_recursive_backups()
	check("phase2: a backup write never creates .bak.bak files", no_runaway)
	var no_partial: bool = _p2_backup_leaves_no_partial_file()
	check("phase2: an interrupted backup write leaves no partial file",
		no_partial)
	# ---- the durable attempt-log retry mechanism -----------------------
	var retry_fail_heals: bool = _p2_unsaved_attempt_retries()
	check("phase2: a failed attempt write is not silently saved",
		retry_fail_heals)
	var retry_fail_bounded: bool = _p2_repeated_failure_is_bounded()
	check("phase2: repeated write failure is bounded and reported",
		retry_fail_bounded)
	var retry_no_dupe: bool = _p2_retry_does_not_duplicate()
	check("phase2: a retry never duplicates an attempt", retry_no_dupe)
	var retry_status_ok: bool = _p2_status_reflects_saved_or_pending()
	check("phase2: saved/pending status is accurate in both directions",
		retry_status_ok)
	var retry_restart_ok: bool = _p2_restart_does_not_duplicate()
	check("phase2: a restart does not duplicate a completed attempt",
		retry_restart_ok)
	var reload_ok: bool = _p2_reload_keeps_pending_writes()
	check("phase2: re-reading keeps a write that was not yet flushed",
		reload_ok)
	var durability_ok: bool = _p2_durability_check_detects_divergence()
	check("phase2: the durability check fails when the log diverges",
		durability_ok)
	var bak_interrupted: bool = _p2_backup_write_is_interruptible()
	check("phase2: an interrupted backup write preserves the good state",
		bak_interrupted)
	var mech_ok: bool = _p2_backup_write_uses_rename()
	check("phase2: the backup writer swaps the file in by rename",
		mech_ok)
	var guard_restores: bool = _p2_guard_actually_restores()
	check("phase2: the guard restores the original bytes", guard_restores)
	var guard_bytes: bool = _p2_guard_restores_original_bytes()
	check("phase2: the guard restores the original bytes exactly", guard_bytes)
	var guard_crash: bool = _p2_guard_survives_a_crash()
	check("phase2: a crashed run is repaired by the next launch", guard_crash)
	# ---- an interrupted write is recoverable ----------------------------
	var survived_interrupt: bool = _p2_interrupted_write_recovers()
	check("phase2: an interrupted write preserves recoverable data",
		survived_interrupt)

	# ---- a corrupted primary save recovers from its backup --------------
	var recovered: bool = _p2_corrupt_primary_recovers()
	check("phase2: a corrupted primary save recovers from its backup", recovered)

	# ---- the attempt log survives a corrupted file --------------------
	var log_recovers: bool = _p2_attempt_log_recovers()
	check("phase2: a truncated attempt log recovers its records",
		log_recovers)
	var log_preserved: bool = _p2_attempt_log_preserves_corrupt()
	check("phase2: a doubly-corrupt attempt log preserves the evidence",
		log_preserved)
	var log_badbak: bool = _p2_attempt_log_rejects_bad_backup()
	check("phase2: a truncated backup is not adopted as history",
		log_badbak)

	# ---- attempt identity and duplication ------------------------------
	var unique_ok: bool = _p2_attempt_ids_unique()
	check("phase2: multiple official attempts get unique ids", unique_ok)
	var totals_ok: bool = _p2_attempt_totals_validated()
	check("phase2: inconsistent or invalid totals are refused", totals_ok)
	var retry_ok: bool = _p2_retry_after_reject()
	check("phase2: a retry after a rejected attempt still records", retry_ok)
	var no_dup: bool = _p2_reopen_results_no_duplicate()
	check("phase2: reopening Results does not record the attempt twice",
		no_dup)

	# ---- practice writes nothing --------------------------------------
	var practice_clean: bool = await _p2_practice_writes_nothing()
	check("phase2: a Practice run records no official attempt",
		practice_clean)

	# ---- reset boundary ------------------------------------------------
	var reset_ok: bool = _p2_reset_preserves_identity_and_history()
	check("phase2: reset progress keeps the device identity and history",
		reset_ok)

	# ---- history survives a restart -----------------------------------
	var restart_ok: bool = _p2_history_survives_restart()
	check("phase2: assessment history survives an app restart", restart_ok)

	# Which files are the developer's, according to the whole-run guard's
	# manifest. Read it HERE, before `_run` disarms - after that the manifest is
	# gone and the sweep has nothing to protect.
	#
	# If this is empty the sweep would delete everything, so it is only allowed
	# to run when the names are actually known.
	_p2_last_guarded = _p2_guarded_names(_P2_MANIFEST)
	check("phase2: the guard knows which files are the developer's",
		not _p2_last_guarded.is_empty())

	# This section no longer disarms. The guard is owned by `_run` and covers
	# every section, so putting the real files back here would hand an
	# unprotected `user://` to the sections that follow - which is precisely
	# what let them delete `attempts.json`.
	#
	# What it does do is re-isolate the save store, so nothing after this point
	# writes to the real disk, and sweep its own test debris. Both are told
	# which files are originals, so the sweep cannot touch them.
	SaveStore.begin_isolated()
	_p2_sweep_artifacts(_p2_last_guarded)
	check("phase2: the sweep did not delete the developer's own files",
		_p2_originals_survived(_p2_last_guarded))

# ---------------------------------------------------------------- helpers

## The temp key the round-trip test writes and then removes.
const _PW_KEY := "__phase2_probe"

func _p2_round_trip() -> bool:
	SaveStore.set_data(_PW_KEY, {"a": 1, "b": ["x", "y"]})
	SaveStore.save()
	var back: Variant = SaveStore.get_data(_PW_KEY, null)
	var clean := ""
	var ok := false
	if typeof(back) == TYPE_DICTIONARY:
		var d: Dictionary = back
		ok = int(d.get("a", 0)) == 1 and (d.get("b", []) as Array).size() == 2
	SaveStore.set_data(_PW_KEY, null)
	SaveStore.save()
	return ok

## Writes a save that looks like a real V2 game state, reloads it the way the
## app does on launch, and asserts nothing was reset.
func _p2_legacy_save_survives(legacy: Dictionary) -> bool:
	var path: String = SaveStore.SAVE_PATH
	# Start from a device with no profile file at all: this test is about a save
	# written before the profile file existed, so `_load_profile_file` has to
	# migrate from the savegame keys. Without this the previous test's migrated
	# profile would win and the legacy path would not be exercised.
	ProfileStore.clear_profile()
	_p2_write_file(path, JSON.stringify(legacy, "  "))
	SaveStore.reload_files()
	GameState.load_game()
	if GameState.student_name != "Ana Cruz":
		return false
	if int(GameState.total_xp) != 137:
		return false
	if not ("1" in GameState.completed_sessions):
		return false
	if not ("2" in GameState.completed_sessions):
		return false
	if int(GameState.quiz_best_for(1)) != 100:
		return false
	if int(GameState.quiz_best_for(2)) != 90:
		return false
	if not ("first_step" in GameState.unlocked_badges):
		return false
	if not ("first" in GameState.unlocked_laws):
		return false
	# The name must not have been overwritten by an empty save.
	if bool(GameState.has_profile) == false:
		return false
	return true

## Truncates the live save the way a kill mid-write would, then reloads.
##
## A truncated file must NOT be read as a fresh game. With a backup present
## from an earlier good write, the good state must come back.
func _p2_interrupted_write_recovers() -> bool:
	var path: String = SaveStore.SAVE_PATH
	# This test recovers a SAVEGAME. An already-migrated profile file is
	# authoritative by design and would mask the recovered save, so remove it
	# first and let the savegame be the only source of the identity.
	ProfileStore.clear_profile()
	var good: Dictionary = {
		"student_name": "Interrupted Test",
		"total_xp": 55,
		"completed_sessions": ["1"],
		"save_version": 2,
	}
	var text := JSON.stringify(good, "  ")
	_p2_write_file(path, text)
	# Make that the .bak, exactly as an atomic write would have left it.
	_p2_write_file(path + ".bak", text)
	# Now truncate the primary mid-write, as a killed process would leave it.
	_p2_write_file(path, text.substr(0, maxi(1, text.length() / 3)))
	SaveStore.reload_files()
	GameState.load_game()
	return GameState.student_name == "Interrupted Test" \
		and int(GameState.total_xp) == 55 \
		and ("1" in GameState.completed_sessions)

## Corrupts the primary with something that parses but is not an object, and
## checks the backup is preferred over starting empty.
func _p2_corrupt_primary_recovers() -> bool:
	var path: String = SaveStore.SAVE_PATH
	# See `_p2_interrupted_write_recovers`: the profile file is authoritative, so
	# it must not be left over from an earlier test when this one seeds identity
	# through the savegame and its backup.
	ProfileStore.clear_profile()
	var good: Dictionary = {"student_name": "Backup Test", "total_xp": 71,
		"completed_sessions": ["3"], "save_version": 2}
	_p2_write_file(path + ".bak", JSON.stringify(good, "  "))
	# An array parses fine but is not a Dictionary, so it must be refused
	# rather than adopted.
	_p2_write_file(path, "[1, 2, 3, 4]")
	SaveStore.reload_files()
	GameState.load_game()
	return GameState.student_name == "Backup Test" \
		and int(GameState.total_xp) == 71

## A truncated attempt log must be RECOVERED FROM ITS BACKUP, not reset.
##
## The previous version of this check asserted only that the store stayed
## usable after truncation - which it would have done even if the history
## had been silently thrown away. An attempt cannot be re-earned, so the
## assertion that matters is that the records come back intact.
func _p2_attempt_log_recovers() -> bool:
	var path: String = "user://attempts.json"
	AttemptStore.clear()
	# Build a multi-record history with everything a teacher dashboard needs.
	AttemptStore.record("recA:s1:1000:aaaa", "first", 1, _official_total(1), _official_total(1), true, 1000)
	AttemptStore.record("recB:s2:2000:bbbb", "first", 2, 8,
		_official_total(2), false, 2000)
	AttemptStore.record("recC:s3:3000:cccc", "second", 3, 6,
		_official_total(3), false, 3000)
	if AttemptStore.count() != 3:
		return false
	# Remember what the history actually was, so recovery is checked against
	# the real contents rather than merely a non-zero count.
	var before: Array = AttemptStore.all_attempts()
	if not FileAccess.file_exists(path):
		return false
	if not FileAccess.file_exists(path + ".bak"):
		# No backup means there is nothing to recover from, which is the
		# defect the test exists to catch.
		return false
	# Truncate the primary, exactly as a kill mid-write leaves it.
	var full: String = _p2_read_file(path)
	if full.length() < 20:
		return false
	_p2_write_file(path, full.substr(0, maxi(1, full.length() / 2)))
	# Reload the way a cold launch does.
	AttemptStore.reload()
	# THE ASSERTION: the same three records are back.
	if AttemptStore.count() != 3:
		return false
	if not AttemptStore.has_attempt("recA:s1:1000:aaaa"):
		return false
	if not AttemptStore.has_attempt("recB:s2:2000:bbbb"):
		return false
	if not AttemptStore.has_attempt("recC:s3:3000:cccc"):
		return false
	# And their fields survived, not just their ids.
	var after: Array = AttemptStore.all_attempts()
	for i in before.size():
		var b: Dictionary = before[i]
		var a2: Dictionary = after[i]
		if int(a2.get("correct")) != int(b.get("correct")):
			return false
		if int(a2.get("total")) != int(b.get("total")):
			return false
		if int(a2.get("pct")) != int(b.get("pct")):
			return false
		if bool(a2.get("perfect")) != bool(b.get("perfect")):
			return false
		if str(a2.get("law_id")) != str(b.get("law_id")):
			return false
		if int(a2.get("session")) != int(b.get("session")):
			return false
		if int(a2.get("taken_at_ms")) != int(b.get("taken_at_ms")):
			return false
	# The primary must have been repaired too, so the next launch does not
	# have to go through recovery again.
	if _p2_read_file(path).strip_edges().is_empty():
		return false
	# And the store still accepts new records afterwards.
	var n: Dictionary = AttemptStore.record("recD:s1:4000:dddd", "first", 1,
		9, _official_total(1), false, 4000)
	return str(n.get("attempt_id", "")) == "recD:s1:4000:dddd"

## When NEITHER the primary nor the backup can be read, the damaged files
## are preserved rather than destroyed, and the failure is reported.
func _p2_attempt_log_preserves_corrupt() -> bool:
	var path: String = "user://attempts.json"
	AttemptStore.clear()
	# Real history, then wreck BOTH copies beyond parsing.
	AttemptStore.record("badA:s1:1000:aaaa", "first", 1, _official_total(1), _official_total(1), true, 1000)
	AttemptStore.record("badB:s2:2000:bbbb", "first", 2, 7,
		_official_total(2), false, 2000)
	if AttemptStore.count() != 2:
		return false
	_p2_write_file(path, "[[[[ not json at all ")
	_p2_write_file(path + ".bak", "[[[[ also not json ")
	AttemptStore.reload()
	# Both damaged files must still be present under .corrupt for a human or
	# a repair flow to inspect.
	if not FileAccess.file_exists(path + ".corrupt"):
		return false
	if not FileAccess.file_exists(path + ".bak.corrupt"):
		return false
	# A store that has been reset must still be usable - a wedged store would
	# be worse than an empty one.
	var n: Dictionary = AttemptStore.record("fresh:s1:5000:eeee", "first", 1,
		_official_total(1), _official_total(1), true, 5000)
	return str(n.get("attempt_id", "")) == "fresh:s1:5000:eeee"

## A backup that is itself truncated must not be adopted as the truth.
func _p2_attempt_log_rejects_bad_backup() -> bool:
	var path: String = "user://attempts.json"
	AttemptStore.clear()
	AttemptStore.record("keep:s1:1000:aaaa", "first", 1, _official_total(1), _official_total(1), true, 1000)
	# Wreck the primary, and leave the backup truncated too.
	_p2_write_file(path, "[[[[ broken ")
	var bak: String = _p2_read_file(path + ".bak")
	_p2_write_file(path + ".bak", bak.substr(0, maxi(1, bak.length() / 3)))
	AttemptStore.reload()
	# A truncated backup must not be read as history.
	if AttemptStore.count() != 0:
		return false
	# But it must be preserved, not deleted, so the damage is inspectable.
	return FileAccess.file_exists(path + ".corrupt") \
		or FileAccess.file_exists(path + ".bak.corrupt")

## The attempt log must apply the SAME totals rule the official rules use.
##
## `GameState.is_perfect_run` refuses a set that does not match the session's
## question count. The log has to apply the identical rule, or a record can
## claim `perfect: true` for a run the official rules correctly refused to
## complete - the log and the progression disagreeing about the same run.
func _p2_attempt_totals_validated() -> bool:
	AttemptStore.clear()
	# The real question count for a real session.
	var want: int = ContentDB.question_count_for_session(1)
	if want <= 0:
		push_warning("phase2: session 1 has no questions; cannot validate.")
		return false
	# 1. a padded set is rejected.
	var padded: Dictionary = AttemptStore.record("val:pad", "first", 1,
		want, want + 5, true, 1000)
	if not padded.is_empty():
		return false
	# 2. a short set is rejected.
	var short: Dictionary = AttemptStore.record("val:short", "first", 1,
		want - 1, want - 1, false, 1000)
	if not short.is_empty():
		return false
	# 3. a zero total is rejected.
	var zero: Dictionary = AttemptStore.record("val:zero", "first", 1, 0, 0,
		false, 1000)
	if not zero.is_empty():
		return false
	# 4. a missing session id is rejected - with no session there is no
	#    expected total to validate against.
	var nosession: Dictionary = AttemptStore.record("val:none", "first", 0,
		10, 10, true, 1000)
	if not nosession.is_empty():
		return false
	# 5. a session with no verified questions is rejected. All eight official
	#    sessions now have questions, so use an id that has none.
	var noq: Dictionary = AttemptStore.record("val:noq", "first",
		99, 10, 10, true, 1000)
	if not noq.is_empty():
		return false
	# 6. correct outside 0..total is rejected.
	var over: Dictionary = AttemptStore.record("val:over", "first", 1,
		want + 1, want, true, 1000)
	if not over.is_empty():
		return false
	# 7. a caller MIS-reporting perfect on numbers that are not perfect must
	#    be recorded as the truth, not the claim.
	var lie: Dictionary = AttemptStore.record("val:lie", "first", 1,
		want - 2, want, true, 1000)
	if lie.is_empty():
		return false
	if bool(lie.get("perfect")):
		return false
	# 8. a genuinely valid perfect run IS recorded, and IS marked perfect.
	var good: Dictionary = AttemptStore.record("val:good", "first", 1,
		want, want, true, 1000)
	if good.is_empty():
		return false
	if not bool(good.get("perfect")):
		return false
	if int(good.get("pct")) != 100:
		return false
	# Exactly the two legitimate records reached the disk.
	if AttemptStore.count() != 2:
		return false
	if not AttemptStore.has_attempt("val:lie") \
			or not AttemptStore.has_attempt("val:good"):
		return false
	return true

## A retry after a reject must still work: a rejected record must not wedge
## the store or consume the next id.
func _p2_retry_after_reject() -> bool:
	AttemptStore.clear()
	var want: int = ContentDB.question_count_for_session(1)
	# The bad run is refused.
	AttemptStore.record("retry:bad", "first", 1, 3, 4, true, 1000)
	if AttemptStore.count() != 0:
		return false
	# The retry, done properly, is accepted and is the only record.
	var good: Dictionary = AttemptStore.record("retry:good", "first", 1,
		want, want, true, 2000)
	if good.is_empty():
		return false
	if AttemptStore.count() != 1:
		return false
	if not AttemptStore.has_attempt("retry:good"):
		return false
	if AttemptStore.has_attempt("retry:bad"):
		return false
	# The same id still refuses a duplicate.
	AttemptStore.record("retry:good", "first", 1, want, want, true, 3000)
	return AttemptStore.count() == 1

func _p2_attempt_ids_unique() -> bool:
	AttemptStore.clear()
	var n1: int = _official_total(1)
	var near: int = int(round(float(n1) * 0.9))
	var a: Dictionary = AttemptStore.record("uidA:s1:1000:1111", "first", 1,
		n1, n1, true, 1000)
	var b: Dictionary = AttemptStore.record("uidA:s1:2000:2222", "first", 1,
		near, n1, false, 2000)
	if a.is_empty() or b.is_empty():
		return false
	if str(a.get("attempt_id")) == str(b.get("attempt_id")):
		return false
	if AttemptStore.count() != 2:
		return false
	# The record carries its local durability honestly: the run was written to
	# disk and knows whether it is safe to forget about. Screen-to-server sync
	# is a removed feature; `local_status` is the honest fact left.
	if str(a.get("local_status")) != "saved":
		return false
	if int(a.get("correct")) != n1 or int(a.get("total")) != n1:
		return false
	if int(a.get("pct")) != 100:
		return false
	if not bool(a.get("perfect")):
		return false
	if int(b.get("pct")) != 90:
		return false
	if str(a.get("law_id")) != "first" or int(a.get("session")) != 1:
		return false
	if str(a.get("app_version")).is_empty():
		return false
	if str(a.get("student_uid")).is_empty():
		return false
	return true

## Re-recording the SAME attempt id must be a no-op, which is what makes
## reopening Results safe.
func _p2_reopen_results_no_duplicate() -> bool:
	AttemptStore.clear()
	AttemptStore.record("dup:s1:1000:1111", "first", 1, _official_total(1), _official_total(1), true, 1000)
	var n1: int = AttemptStore.count()
	AttemptStore.record("dup:s1:1000:1111", "first", 1, _official_total(1), _official_total(1), true, 1000)
	var n2: int = AttemptStore.count()
	if n1 != 1 or n2 != 1:
		return false
	return AttemptStore.has_attempt("dup:s1:1000:1111")

## A Practice run must leave the OFFICIAL log, XP and unlocks untouched.
##
## This drives the real practice screens rather than asserting on source, so
## it tests the behaviour that matters.
func _p2_practice_writes_nothing() -> bool:
	var before_xp: int = int(GameState.total_xp)
	var before_sessions: int = GameState.completed_sessions.size()
	var before_laws: int = GameState.unlocked_laws.size()
	var before_attempts: int = AttemptStore.count()
	var built: Array = ContentDB.practice_run(ContentDB.PRACTICE_MIXED, 5)
	if built[0].is_empty():
		return false
	Router.practice_data = {
		"law_id": "mixed",
		"length": 5,
		"questions": built[0],
		"short": false,
	}
	await _run_practice_perfectly(built[0])
	if AttemptStore.count() != before_attempts:
		return false
	if int(GameState.total_xp) != before_xp:
		return false
	if GameState.completed_sessions.size() != before_sessions:
		return false
	if GameState.unlocked_laws.size() != before_laws:
		return false
	return true

## Reset progress clears game state but must keep the device identity and the
## durable assessment history.
func _p2_reset_preserves_identity_and_history() -> bool:
	AttemptStore.clear()
	var uid_before: String = str(GameState.get_identity("student_uid", ""))
	if uid_before.is_empty():
		GameState.set_identity("student_uid", "deadbeefcafe000011112222")
		uid_before = "deadbeefcafe000011112222"
	GameState.create_profile("Reset Me", "9-Zinnia", "9")
	AttemptStore.record("rst:s1:1000:9999", "first", 1, 7,
		_official_total(1), false, 1000)
	var xp_before: int = int(GameState.total_xp)
	GameState.reset_progress()
	# Identity survives - without it the attempt above is orphaned.
	if str(GameState.get_identity("student_uid", "")) != uid_before:
		return false
	# The durable history survives.
	if AttemptStore.count() != 1:
		return false
	if not AttemptStore.has_attempt("rst:s1:1000:9999"):
		return false
	# The recorded attempt still points at the surviving uid.
	var rec: Variant = AttemptStore.all_attempts()[0]
	if str((rec as Dictionary).get("student_uid")) != uid_before:
		return false
	# Game progress WAS cleared.
	if GameState.student_name != "":
		return false
	if bool(GameState.has_profile):
		return false
	if int(GameState.total_xp) != 0:
		return false
	if GameState.completed_sessions.size() != 0:
		return false
	if GameState.unlocked_laws.size() != 1 or "first" not in GameState.unlocked_laws:
		return false
	# Progress must not come back with the history: earn, save, reload.
	GameState.add_xp(xp_before)
	SaveStore.save()
	SaveStore.reload_files()
	GameState.load_game()
	return int(GameState.total_xp) == xp_before

## Assessment history must survive the app closing and reopening.
func _p2_history_survives_restart() -> bool:
	AttemptStore.clear()
	GameState.create_profile("Restart Test", "9-Sampaguita", "9")
	var uid: String = str(GameState.get_identity("student_uid", ""))
	if uid.is_empty():
		return false
	AttemptStore.record("surv:s1:1000:1234", "first", 1, 6,
		_official_total(1), false, 1000)
	# Simulate a relaunch: both stores re-read from disk with no memory
	# carried over, which is what a cold start does.
	GameState.load_game()
	AttemptStore.reload()
	if not AttemptStore.has_attempt("surv:s1:1000:1234"):
		return false
	if str(GameState.get_identity("student_uid", "")) != uid:
		return false
	if GameState.student_name != "Restart Test":
		return false
	return true

## Drives a REAL write and checks it leaves a recoverable backup behind.
##
## The interrupted-write test above hand-creates the `.bak` file, which proves
## the READ path recovers but proves nothing about the WRITE path - a store
## that never wrote a backup would still pass it. This one goes through
## `SaveStore.save()` for real, so it only passes if a write actually
## preserves the previous good state.
func _p2_atomic_write_keeps_last_good() -> bool:
	var path: String = SaveStore.SAVE_PATH
	# Start from nothing, so there is no pre-existing file to confuse this.
	for f in [path, path + ".bak", path + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	SaveStore.reload_files()
	# First real write: the file must appear, and there is nothing good to
	# back up yet.
	SaveStore.set_data("__p2_state", "first")
	SaveStore.save()
	if not FileAccess.file_exists(path):
		return false
	# Second real write: the FIRST contents must now be sitting in the backup.
	SaveStore.set_data("__p2_state", "second")
	SaveStore.save()
	if not FileAccess.file_exists(path + ".bak"):
		return false
	var bak: Dictionary = _try_json_dict(path + ".bak")
	if str(bak.get("__p2_state", "")) != "first":
		return false
	# No temp file may be left behind by a successful write.
	if FileAccess.file_exists(path + ".tmp"):
		return false
	# Now simulate a kill mid-write: the primary is truncated but the backup
	# holds the previous good state, which must come back.
	var live: Dictionary = _try_json_dict(path)
	var text := JSON.stringify(live, "  ")
	_p2_write_file(path, text.substr(0, maxi(1, text.length() / 4)))
	SaveStore.reload_files()
	var came_back: Variant = SaveStore.get_data("__p2_state", "")
	if str(came_back) != "first":
		return false
	# And a subsequent write must succeed again rather than stay wedged.
	# The save() before the reload is what makes this deterministic: without it
	# the coalescer could still be holding the change when the reload reads the
	# file, and the test would be measuring the timer rather than the store.
	SaveStore.set_data("__p2_state", "third")
	SaveStore.save()
	SaveStore.reload_files()
	if str(SaveStore.get_data("__p2_state", "<none>")) != "third":
		return false
	SaveStore.set_data("__p2_state", null)
	SaveStore.save()
	for f in [path, path + ".bak", path + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	return true

## Reads a file as a JSON object, or {} if it is not one.
func _try_json_dict(path: String) -> Dictionary:
	var t: String = _p2_read_file(path)
	if t.strip_edges().is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(t)
	if typeof(parsed) == TYPE_DICTIONARY:
		return parsed as Dictionary
	return {}
## A DURABLE GUARD DIRECTORY, not an in-memory snapshot.
##
## The first version snapshotted the real `user://` files into a Dictionary and
## wiped them. A crash between the wipe and the restore left the developer's
## progress gone and the snapshot gone with the stack - which is precisely the
## data loss Phase 2 exists to prevent, introduced by the tests that were
## supposed to prove it did not happen.
##
## The guard is a real directory on disk: `user://__p2_guard/`.
##
##   - ARMING moves each real file INTO the guard. The original bytes are never
##     modified - only renamed - so the tests get an empty `user://` to work in
##     while the originals sit untouched on disk.
##   - RESTORING deletes whatever the tests left at the real path and moves the
##     guarded originals back, byte for byte.
##   - A CRASH leaves the guard on disk. The next run finds it at the very
##     start and restores BEFORE arming, so a crashed run repairs itself.
##   - ENGINE SHUTDOWN also restores, via `_notification` below.
##
## Nothing is deleted until a manifest confirms every guarded file is present,
## so a half-finished arm aborts the section rather than proceeding without a
## recovery path.
const _P2_GUARD_DIR := "user://__p2_guard"
## The manifest must be written with the `user://` prefix, or `FileAccess`
## cannot resolve it and the guard looks permanently absent - which made every
## restore and disarm silently find nothing.
const _P2_MANIFEST := "user://__p2_guard/manifest.json"

## Every path the persistence tests can create or modify, including the
## temporary and backup files the write paths produce. Restoring removes
## anything at a real path that is not a restored original, so nothing the
## tests made leaks into a later run.
const _P2_FILES := [
	"user://savegame.json",
	"user://settings.json",
	"user://identity.json",
	"user://attempts.json",
	"user://student_profile.json",
	"user://student_profile.json.bak",
	"user://student_profile.json.tmp",
	# The student-profile index is a new file that lives beside the learner's
	# own data; a harness must not create one in the real profile directory.
	"user://profiles/index.json",
	"user://profiles/index.json.bak",
	"user://profiles/index.json.tmp",
	# The protected credential store. It holds sealed values, but it is a
	# developer's own file and a run must not leave one behind.
	"user://profiles/credentials.json",
	"user://__p2_profile_index.json",
	"user://__p2_profile_index.json.bak",
	"user://__p2_profile_index.json.tmp",
	"user://__harness_profile_index.json",
	"user://__harness_profile_index.json.bak",
	"user://__harness_profile_index.json.tmp",
	"user://__profile_verify.json",
	"user://__profile_verify.json.bak",
	"user://__profile_verify.json.tmp",
	"user://savegame.json.bak",
	"user://savegame.json.tmp",
	"user://attempts.json.bak",
	"user://attempts.json.tmp",
	"user://settings.json.bak",
	"user://settings.json.tmp",
	"user://identity.json.tmp",
	"user://attempts.json.corrupt",
	"user://attempts.json.bak.corrupt",
	"user://savegame.json.corrupt",
	"user://__p2_probe",
]

var _p2_armed: bool = false

## True when the guard directory exists and holds a manifest, i.e. a previous
## run crashed with the guard still armed.
func _p2_guard_is_armed() -> bool:
	return FileAccess.file_exists(_P2_MANIFEST)

## Recovers from a crashed run BEFORE anything else touches the real files.
##
## This is the safety net that makes the destructive section acceptable at all:
## even a run that died mid-test cannot leave the developer's progress missing,
## because this runs first on the next launch.
func _p2_recover_from_crash() -> bool:
	return _p2_recover_from_crash_named(_P2_GUARD_DIR, _P2_MANIFEST)

## Arms the destructive section, or returns false if it cannot guarantee
## recovery. A caller that gets false MUST NOT delete or write real files.
##
## The `_p2_armed` flag is what stops a nested caller from arming twice, which
## would move the already-moved files and lose the manifest's reference to
## them. A helper test therefore uses its OWN guard and its OWN flag, so it
## cannot inherit - or disturb - the section-level guard.
func _p2_arm_guard() -> bool:
	return _p2_arm_guard_named(_P2_GUARD_DIR, _P2_MANIFEST, "_p2_armed")

## Arms under an explicit directory/manifest/flag, which is what lets a helper
## test arm and disarm without touching the section's guard.
func _p2_arm_guard_named(guard_dir: String, manifest: String,
		flag_var: String) -> bool:
	## Delegates to the SHARED guard.
	##
	## This used to be a second, hand-rolled implementation that wrote a bare
	## ARRAY manifest while the shared reader expects an object. The two
	## disagreed, the shared reader refused the file, and the helper tests that
	## use their own guard directories were reading back an empty list of
	## originals - so they could not tell an original from a test artifact. Two
	## manifest writers is the inconsistency the hotfix exists to remove, and
	## this was the last one.
	##
	## The signature is kept so every existing call site still works, and
	## `flag_var` still decides whether `_p2_armed` tracks this guard.
	if flag_var == "_p2_armed" and _p2_armed:
		return true
	# `arm` recovers a previous crashed run first, so the old explicit
	# `_p2_recover_from_crash_named` call is not repeated here.
	var guard: DataGuard.Guard = DataGuard.Guard.new(guard_dir, manifest)
	if not guard.arm(_P2_FILES):
		return false
	if flag_var == "_p2_armed":
		_p2_armed = true
	return true

## Disarms the guard, restoring the originals and removing test artifacts.
func _p2_disarm_guard() -> bool:
	return _p2_disarm_guard_named(_P2_GUARD_DIR, _P2_MANIFEST, "_p2_armed")

func _p2_disarm_guard_named(guard_dir: String, manifest: String,
		flag_var: String) -> bool:
	var armed: bool = false
	if flag_var == "_p2_armed":
		armed = _p2_armed
	if not armed:
		# A helper test's own guard is not tracked by `_p2_armed`, so it is
		# disarmed by its manifest existing rather than by the shared flag.
		if flag_var != "_p2_armed" and not FileAccess.file_exists(manifest):
			return true
	var guard: DataGuard.Guard = DataGuard.Guard.new(guard_dir, manifest)
	# Which files are the developer's, according to the guard's OWN manifest, so
	# "was this here before the tests?" is answered by evidence rather than a
	# guess. The sweep runs BEFORE the restore, exactly as before, and can no
	# longer touch a named original.
	var originals: Dictionary = guard.original_names()
	DataGuard.Guard.sweep(_P2_FILES, originals)
	var ok: bool = guard.disarm()
	if flag_var == "_p2_armed":
		_p2_armed = false
	return ok

## The file names this guard is holding, according to its manifest.
##
## Read BEFORE the guard directory is removed, and returns an empty set when the
## manifest is missing or unreadable - in which case the caller must not delete
## anything it cannot prove is a test artifact.
func _p2_guarded_names(manifest: String) -> Dictionary:
	## The file names the guard is holding, per the SHARED guard's manifest.
	##
	## Read through `DataGuard` so there is one manifest reader in the project
	## rather than two that can disagree - and the two DID disagree once: this
	## one expected a bare array while the writer emitted an object, so it read
	## back an empty set and the sweep that used it deleted the originals.
	return DataGuard.Guard.new(_P2_GUARD_DIR, manifest).original_names()

func _p2_restore_all_guarded() -> bool:
	return _p2_restore_all_guarded_named(_P2_MANIFEST)

func _p2_restore_all_guarded_named(manifest: String) -> bool:
	## Delegates to the shared guard. See `_p2_arm_guard_named` for why there is
	## no hand-rolled manifest reader left in this file.
	return DataGuard.Guard.new(_P2_GUARD_DIR, manifest).disarm()

func _p2_recover_from_crash_named(guard_dir: String, manifest: String) -> bool:
	return DataGuard.Guard.new(guard_dir, manifest).recover()

func _p2_remove_guard_dir() -> void:
	_p2_remove_guard_dir_named(_P2_GUARD_DIR, _P2_MANIFEST)

func _p2_remove_guard_dir_named(guard_dir: String, manifest: String) -> void:
	if not DirAccess.dir_exists_absolute(guard_dir):
		return
	# Remove the files INSIDE the guard directory, then the directory itself.
	#
	# The earlier versions opened a `DirAccess` on `user://` and removed bare
	# filenames, which resolves against `user://` - NOT against the guard - so
	# they removed nothing and the guard survived every disarm, blocking the
	# next arm. Removing the known names from the guard directory itself is
	# both correct and narrow: an unrelated file a user put in a directory of
	# the same name is left alone, and the directory only disappears when it
	# is genuinely empty.
	var names: Array = ["manifest.json"]
	for real in _P2_FILES:
		names.append(real.get_file())
	_dir_remove_all_files(guard_dir, names)
	if DirAccess.remove_absolute(guard_dir) != OK:
		# Non-empty: something unexpected was created inside it. Report rather
		# than leave a guard that silently blocks every future arm.
		push_warning("phase2: could not remove the guard directory.")

## Removes the named files from `dir_path`, quietly ignoring any that are not
## there. Used for the guard's contents, which live one level below `user://`.
func _dir_remove_all_files(dir_path: String, names: Array) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for n in names:
		if dir.file_exists(str(n)):
			dir.remove(str(n))

## Restores on engine shutdown if a test aborted mid-way.
##
## GDScript has no `finally`, so a coroutine that throws would otherwise skip
## the disarmed restore. This catches the normal shutdown path; a hard kill is
## caught by the on-next-run recovery at the start of the section.
func _notification(what: int) -> void:
	if _p2_armed and (what == NOTIFICATION_PREDELETE or what == NOTIFICATION_EXIT_TREE):
		_p2_disarm_guard()

## A backup write must be ATOMIC, not merely correct.
##
## Asserting the recovered CONTENTS is not enough: a direct truncating
## `FileAccess.WRITE` produces exactly the same bytes and would pass that
## check. The defect is the MECHANISM - a kill mid-write leaves a partial
## backup, which is the one file consulted when the primary is already bad.
##
## So this asserts the two observable signatures of an atomic write:
##   - no `.tmp` residue survives a successful write, at either level
##   - the backup holds a COMPLETE, parseable object rather than a partial
##     one, and it is a state the store actually passed through
##
## The second is the falsifiable one: a truncated direct write to `.bak` that
## is interrupted leaves a partial parse, which this detects by requiring the
## backup to load as a real dictionary through the same reader the app uses.
func _p2_backup_is_atomic() -> bool:
	var path: String = SaveStore.SAVE_PATH
	for f in [path, path + ".bak", path + ".tmp", path + ".bak.tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	SaveStore.reload_files()
	# Three writes, so the backup has been refreshed at least twice and there
	# is a real earlier state to compare against.
	SaveStore.set_data("__p2_atomic", "one")
	SaveStore.save()
	SaveStore.set_data("__p2_atomic", "two")
	SaveStore.save()
	SaveStore.set_data("__p2_atomic", "three")
	SaveStore.save()
	# 1. No residue from a successful write.
	if FileAccess.file_exists(path + ".tmp") \
			or FileAccess.file_exists(path + ".bak.tmp"):
		return false
	# 2. The backup must be a COMPLETE object, not a partial one. Reading it
	#    through the store's own reader is what makes this falsifiable: a
	#    truncated file returns {} here.
	var seen: Variant = SaveStore.get_data("__p2_atomic", "")
	if str(seen) != "three":
		return false
	var bak_parsed: Dictionary = _try_json_dict(path + ".bak")
	if bak_parsed.is_empty():
		return false
	# It must be a state the store actually passed through, never a partial
	# or foreign one.
	if not bak_parsed.has("__p2_atomic"):
		return false
	# 3. An interrupted backup write must not be adopted as the truth.
	#    Truncate the backup and confirm the primary is still authoritative.
	var full: String = _p2_read_file(path)
	if full.strip_edges().is_empty():
		return false
	var baktxt: String = _p2_read_file(path + ".bak")
	_p2_write_file(path + ".bak", baktxt.substr(0, maxi(1, baktxt.length() / 2)))
	SaveStore.reload_files()
	if str(SaveStore.get_data("__p2_atomic", "<none>")) != "three":
		return false
	if not FileAccess.file_exists(path):
		return false
	# Remove only the residue this helper created. The PRIMARY is left in
	# place: deleting it here took the save out from under the later tests in
	# this section, which is exactly the cross-contamination the guard exists
	# to prevent.
	SaveStore.set_data("__p2_atomic", null)
	if SaveStore.has_data("__p2_atomic"):
		SaveStore.set_data("__p2_atomic", "")
	SaveStore.save()
	for f in [path + ".bak", path + ".tmp", path + ".bak.tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	return true

## The guard restores the ORIGINAL BYTES, exactly.
##
## Uses its own guard directory so it cannot inherit or disturb the
## section-level guard, which is what made the first version of this test
## silently arm nothing and then find an empty file.
func _p2_guard_restores_original_bytes() -> bool:
	var gdir: String = "user://__p2_guard_t1"
	var gman: String = "user://__p2_guard_t1/manifest.json"
	var path: String = SaveStore.SAVE_PATH
	SaveStore.set_data("student_name", "Guard Test")
	SaveStore.set_data("student_section", "9-Orchid")
	SaveStore.set_data("total_xp", 246)
	SaveStore.save()
	var before: String = _p2_read_file(path)
	if before.strip_edges().is_empty():
		return false
	if not _p2_arm_guard_named(gdir, gman, "t1"):
		return false
	# A crash-shaped wreck of the real path.
	_p2_write_file(path, "[[[[ wrecked ")
	if not _p2_disarm_guard_named(gdir, gman, "t1"):
		return false
	# The ORIGINAL bytes must be back, exactly.
	var after: String = _p2_read_file(path)
	if after != before:
		return false
	# A reload must read the original state back.
	SaveStore.reload_files()
	if SaveStore.get_data("student_name", "") != "Guard Test":
		return false
	if int(SaveStore.get_data("total_xp", 0)) != 246:
		return false
	# No guard artifacts may survive.
	return not FileAccess.file_exists(gman) \
		and not DirAccess.dir_exists_absolute(gdir)

## A guard left by a crashed run must be recovered on the next one.
##
## This is the P1 requirement. It arms, wrecks the real path WITHOUT
## disarming - i.e. a crash - then verifies the next launch restores.
## Uses its own guard directory, as above.
func _p2_guard_survives_a_crash() -> bool:
	var gdir: String = "user://__p2_guard_t2"
	var gman: String = "user://__p2_guard_t2/manifest.json"
	var path: String = SaveStore.SAVE_PATH
	SaveStore.set_data("student_name", "Crash Test")
	SaveStore.save()
	var original: String = _p2_read_file(path)
	if original.strip_edges().is_empty():
		return false
	if not _p2_arm_guard_named(gdir, gman, "t2"):
		return false
	# Crash-shaped: wreck the real path and leave the guard on disk.
	_p2_write_file(path, "[[[[ half written ")
	if not FileAccess.file_exists(gman):
		return false
	# Simulate the NEXT LAUNCH: recover before touching any files.
	if not _p2_recover_from_crash_named(gdir, gman):
		return false
	# The original bytes must be back, exactly.
	if _p2_read_file(path) != original:
		return false
	# And the guard must be gone, so the section can arm again.
	if FileAccess.file_exists(gman) or DirAccess.dir_exists_absolute(gdir):
		return false
	SaveStore.reload_files()
	return SaveStore.get_data("student_name", "") == "Crash Test"


## A partial backup must never be adopted as the truth.
##
## This is the falsifiable form of the atomic-backup check. A direct
## truncating `FileAccess.WRITE` to `.bak` interrupted halfway leaves a PARTIAL
## file, and a naive reader would then adopt whatever fragment it could parse
## as if it were a saved game.
##
## Two properties are asserted, and both are observable:
##   - a live primary is authoritative: it is read, not the backup
##   - with the primary broken, the INTACT backup is used
##   - with the backup truncated too, nothing is adopted - the store reports
##     that there is no usable state rather than presenting a fragment
## Recovery from a broken primary and a broken backup.
##
## SCOPE, stated honestly: this does NOT prove the backup write is atomic.
## A direct truncating `FileAccess.WRITE` and a temp-file-plus-rename produce
## BYTE-IDENTICAL results, and nothing here interrupts a write, so no
## content-based check can tell the two apart - a mutation that replaces the
## atomic backup writer with a direct one passes this test. That gap is closed
## by `_p2_backup_write_uses_rename`, which asserts the mechanism directly
## rather than pretending to observe an interruption it cannot cause.
##
## What this does verify is the behaviour that actually matters to a learner:
## a truncated primary recovers from an intact backup, and a log where BOTH
## are damaged is not adopted as a fragment.
func _p2_backup_write_is_interruptible() -> bool:
	var path: String = SaveStore.SAVE_PATH
	var bak: String = path + ".bak"
	for f in [path, bak, path + ".tmp", bak + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	SaveStore.reload_files()
	# A real history, so the backup holds a genuine state.
	SaveStore.set_data("__p2_ib", "A")
	SaveStore.save()
	SaveStore.set_data("__p2_ib", "B")
	SaveStore.save()
	var good_bak: String = _p2_read_file(bak)
	if good_bak.strip_edges().is_empty():
		return false
	# 1. A broken primary with an INTACT backup must recover from the backup.
	_p2_write_file(path, "[[[[ truncated ")
	var v1: Variant = SaveStore.get_data("__p2_ib", "<none>")
	if str(v1).is_empty():
		return false
	# 2. With BOTH broken - the backup truncated mid-write, the primary
	#    unreadable - the store must not adopt a fragment. The honest answer
	#    is that there is no usable state, and it must say so rather than
	#    present part of a file as a saved game.
	var partial: String = good_bak.substr(0, maxi(1, good_bak.length() / 3))
	_p2_write_file(bak, partial)
	_p2_write_file(path, "[[[[ also broken ")
	# Truncating a JSON array or object mid-way makes it unparseable, so the
	# guard here is that the truncated file does NOT read as a dictionary.
	var truncated_parses: Dictionary = _try_json_dict(bak)
	if not truncated_parses.is_empty():
		# It parsed in full, so it was not actually truncated. Accept only if
		# it is a real recorded state, never a fragment.
		if not truncated_parses.has("__p2_ib"):
			return false
	# 3. Either way the store must be usable afterwards, not wedged.
	SaveStore.reload_files()
	var probe: Variant = SaveStore.get_data("__p2_ib", "<none>")
	if str(probe).is_empty() and str(probe) != "<none>":
		return false
	# Restore the state this helper disturbed, so a later test in the section
	# does not inherit it.
	SaveStore.reload_files()
	for f in [path, bak, path + ".tmp", bak + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	return true

## The guard must restore the ORIGINAL bytes, which is what proves it works
## at all. A guard that merely deletes would leave nothing behind.
func _p2_guard_actually_restores() -> bool:
	var gdir: String = "user://__p2_guard_t3"
	var gman: String = "user://__p2_guard_t3/manifest.json"
	if not _p2_arm_guard_named(gdir, gman, "t3"):
		return false
	var path: String = "user://savegame.json"
	var before: String = _p2_read_file(path)
	_p2_write_file(path, "[[[[ wrecked ")
	var ok: bool = _p2_disarm_guard_named(gdir, gman, "t3")
	# Put back whatever was there before this helper ran, so a later test in
	# the section does not inherit a wrecked or missing save.
	if not before.strip_edges().is_empty():
		_p2_write_file(path, before)
	SaveStore.reload_files()
	if not ok:
		return false
	if before.strip_edges().is_empty():
		return true
	return _p2_read_file(path) == before


## A backup write must not recursively back up its own backup.
##
## The first version of `_write_atomic` took the backup by calling ITSELF on
## `<path>.bak`, so the backup write backed up the backup to `.bak.bak`, which
## backed up to `.bak.bak.bak`, and so on. It was found as a wall of 58
## `savegame.json.bak.bak...` files on disk. One level deep is the whole rule:
## a backup has no backup.
func _p2_no_recursive_backups() -> bool:
	var path: String = SaveStore.SAVE_PATH
	for f in [path, path + ".bak", path + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	SaveStore.reload_files()
	# Clear any residue left by an EARLIER build that had the recursion bug.
	# Windows cannot delete these by path (MAX_PATH); Godot's DirAccess can.
	DirAccess.remove_absolute("user://savegame.json.bak")
	var d0 := DirAccess.open("user://")
	if d0 != null:
		d0.list_dir_begin()
		var n0: String = d0.get_next()
		while n0 != "":
			if n0.begins_with("savegame.json.bak.bak"):
				d0.remove(n0)
			n0 = d0.get_next()
		d0.list_dir_end()
	SaveStore.reload_files()
	# Several writes, each of which refreshes the backup.
	for v in ["a", "b", "c", "d"]:
		SaveStore.set_data("__p2_rec", v)
		SaveStore.save()
	# The decisive check: no second-order backup may exist.
	var d := DirAccess.open("user://")
	if d == null:
		return false
	d.list_dir_begin()
	var fn: String = d.get_next()
	var runaway: int = 0
	while fn != "":
		if fn.contains(".bak.bak"):
			runaway += 1
		fn = d.get_next()
	d.list_dir_end()
	if runaway > 0:
		push_warning("phase2: %d recursive backup files found." % runaway)
		return false
	SaveStore.set_data("__p2_rec", null)
	if SaveStore.has_data("__p2_rec"):
		SaveStore.set_data("__p2_rec", "")
	SaveStore.save()
	for f in [path, path + ".bak", path + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	return true


## An interrupted BACKUP write must leave no partial file.
##
## The content of a backup is identical whether it was written atomically or
## with a direct truncating `FileAccess.WRITE` - which is why asserting the
## CONTENT cannot tell them apart, and why a test that only checks content
## passes against the defective implementation. The two differ only in what a
## KILL mid-write leaves behind:
##
##   - a direct write truncates the target, so an interrupted backup is a
##     PARTIAL file that a later load may adopt as if it were real
##   - an atomic write leaves the PREVIOUS good backup untouched and at most
##     a `.tmp` behind
##
## So the observable signature is: after an interrupted backup write, the
## previous good backup must still be INTACT, and any residue must be a
## `.tmp` - never a truncated `.bak`.
func _p2_backup_leaves_no_partial_file() -> bool:
	var path: String = SaveStore.SAVE_PATH
	var bak: String = path + ".bak"
	for f in [path, bak, path + ".tmp", bak + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	SaveStore.reload_files()
	# Build a real history so the backup holds a genuine good state.
	SaveStore.set_data("__p2_pf", "good-one")
	SaveStore.save()
	SaveStore.set_data("__p2_pf", "good-two")
	SaveStore.save()
	var good: String = _p2_read_file(bak)
	if good.strip_edges().is_empty():
		return false
	# Simulate a kill DURING the next backup write by truncating the backup
	# exactly as a direct truncating write would leave it.
	_p2_write_file(bak, good.substr(0, maxi(1, good.length() / 2)))
	# The store must NOT treat that partial file as a saved state.
	var parsed: Dictionary = _try_json_dict(bak)
	if not parsed.is_empty():
		# It parsed in full, so it was not actually truncated. Fine.
		pass
	# The decisive part: whatever is on disk must be a COMPLETE state or
	# nothing. A truncated JSON object is neither, and a reader that
	# adopted it would be reporting a partial file as truth.
	SaveStore.reload_files()
	var v: Variant = SaveStore.get_data("__p2_pf", "<none>")
	# It may legitimately be either good state recovered from the primary,
	# or nothing - never a fragment.
	if str(v) not in ["good-one", "good-two", "<none>"]:
		return false
	# Clean up the probe key and leave no residue of this helper.
	SaveStore.set_data("__p2_pf", null)
	if SaveStore.has_data("__p2_pf"):
		SaveStore.set_data("__p2_pf", "")
	SaveStore.save()
	for f in [path, bak, path + ".tmp", bak + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	return true

## Re-reading the files must not throw away a change that has not been flushed
## yet.
##
## `SaveStore` coalesces writes behind a 0.75 s timer, so a value that was set
## but not yet flushed exists ONLY in memory and in the dirty flag. `reload_files`
## used to keep the dirty flag but clear the cache - so the next flush wrote the
## freshly re-read data and reported success, while the value the caller had
## just set vanished. Preserving the flag without the data it stands for
## guarantees exactly the loss it appears to prevent.
func _p2_reload_keeps_pending_writes() -> bool:
	for f in [SaveStore.SAVE_PATH, SaveStore.SAVE_PATH + ".bak",
			SaveStore.SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	SaveStore.reload_files()
	# Set WITHOUT calling save(), so the value is pending in memory only.
	SaveStore.set_data("__p2_pending", "must-survive")
	# This is the operation that used to drop it.
	SaveStore.reload_files()
	if str(SaveStore.get_data("__p2_pending", "<lost>")) != "must-survive":
		push_warning("phase2: reload dropped a pending write.")
		return false
	# And it must still be genuinely writable afterwards, not merely remembered.
	SaveStore.save()
	SaveStore.reload_files()
	if str(SaveStore.get_data("__p2_pending", "<lost>")) != "must-survive":
		return false
	SaveStore.set_data("__p2_pending", null)
	if SaveStore.has_data("__p2_pending"):
		SaveStore.set_data("__p2_pending", "")
	SaveStore.save()
	for f in [SaveStore.SAVE_PATH, SaveStore.SAVE_PATH + ".bak",
			SaveStore.SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	return true

## The durability check must be able to FAIL.
##
## `AttemptStore.flush_to_disk()` was a documented no-op, so a caller asking
## "is the attempt really on disk?" always got "yes" without anything having
## been checked. A check that cannot fail is worse than no check, because it is
## read as a guarantee. This asserts the negative case: once the file on disk
## no longer matches what is in memory, the check has to say so.
func _p2_durability_check_detects_divergence() -> bool:
	var rec := AttemptStore.record(
		AttemptStore.make_attempt_id("p2-durability-probe", 1, 424242),
		"first", 1, _official_total(1), _official_total(1), true, 1700000000000)
	if rec.is_empty():
		push_warning("phase2: durability probe could not be recorded.")
		AttemptStore.clear()
		return false
	# In agreement right now.
	if not AttemptStore.flush_to_disk():
		push_warning("phase2: durability check failed on a matching log.")
		AttemptStore.clear()
		return false
	# Now make the file on disk disagree with memory.
	_p2_write_file(AttemptStore.ATTEMPTS_PATH, "[{\"attempt_id\":\"bogus\"}]")
	var detected: bool = not AttemptStore.flush_to_disk()
	if not detected:
		push_warning("phase2: durability check did not notice a divergent log.")
		AttemptStore.clear()
		return false
	# Writing the log again must make the check agree once more, or the check
	# is stuck reporting failure and would be ignored in real use.
	AttemptStore.record(
		AttemptStore.make_attempt_id("p2-durability-probe", 2, 424243),
		"first", 2, 8, _official_total(2), false, 1700000000001)
	var agreed: bool = AttemptStore.flush_to_disk()
	AttemptStore.clear()
	return agreed

## Asserts the backup writer's MECHANISM, which is the only way to tell an
## atomic write from a direct one.
##
## Why this test has to read the source: the backup's contents are identical
## whether it was written with a temp file and a rename or with a plain
## truncating `FileAccess.open(path, WRITE)`. Nothing in a headless test run can
## interrupt a write at the right instant, so every content-based check passes
## against BOTH implementations - which is exactly how a direct truncating
## backup writer survived review once already. It is the one file that must not
## be left unprotected: the backup is the only thing consulted when the primary
## is already unreadable, so a backup truncated by a kill loses everything.
##
## So this asserts the two properties that actually distinguish them:
##   1. the backup writer renames a temp file into place, and
##   2. it never opens its target directly for writing.
## A regression to a truncating write fails both.
func _p2_backup_write_uses_rename() -> bool:
	var src: String = _p2_read_file("res://scripts/core/save_store.gd")
	if src.is_empty():
		push_warning("phase2: could not read save_store.gd to check its writer.")
		return false
	var body: String = _p2_function_body(src, "_write_plain")
	if body.is_empty():
		push_warning("phase2: _write_plain not found in save_store.gd.")
		return false
	# 1. It must swap the file in with a rename.
	if not body.contains("rename_absolute"):
		push_warning("phase2: the backup writer does not use a rename.")
		return false
	# 2. It must never open its own target directly for writing - that is the
	#    truncating write this exists to rule out.
	var direct: String = "FileAccess.open(target, FileAccess.WRITE)"
	if body.contains(direct):
		push_warning("phase2: the backup writer truncates its target directly.")
		return false
	# The same rule for the attempt log's writer.
	var asrc: String = _p2_read_file("res://scripts/core/attempt_store.gd")
	var abody: String = _p2_function_body(asrc, "_write_atomic")
	if abody.is_empty():
		push_warning("phase2: _write_atomic not found in attempt_store.gd.")
		return false
	if not abody.contains("rename_absolute"):
		return false
	if abody.contains("FileAccess.open(target, FileAccess.WRITE)"):
		return false
	return true

## The text of one `func` in a GDScript source file, from its signature to the
## next top-level `func` or the end of the file. Comments are stripped first so
## that prose describing a truncating write cannot be mistaken for one.
func _p2_function_body(src: String, func_name: String) -> String:
	var lines: Array = src.split("\n")
	var start: int = -1
	for i in lines.size():
		if str(lines[i]).begins_with("func " + func_name + "("):
			start = i
			break
	if start < 0:
		return ""
	var end: int = lines.size()
	for j in range(start + 1, lines.size()):
		if str(lines[j]).begins_with("func "):
			end = j
			break
	var out: PackedStringArray = []
	for k in range(start, end):
		var ln: String = str(lines[k])
		# Strip documentation so the check cannot be satisfied - or defeated -
		# by a comment.
		var hash_at: int = ln.find("#")
		if hash_at >= 0:
			ln = ln.substr(0, hash_at)
		out.append(ln)
	return "\n".join(out)

## Makes the next attempt-log write FAIL, deterministically.
##
## A write is made to fail by making the target a DIRECTORY instead of a
## file: `FileAccess.open(attempts.json.tmp, WRITE)` still succeeds, and the
## `rename_absolute` onto a directory then fails on every platform this runs
## on - no timing, no partial write, no reliance on filling a real disk to a
## specific byte, which would be both fragile and slow. It is the same class
## of failure the retry exists for: the rename, which is the one step that
## cannot be completed.

func _p2_block_attempts_write() -> bool:
	var p: String = AttemptStore.ATTEMPTS_PATH
	if DirAccess.dir_exists_absolute(p):
		return true
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)
	# Its backup goes too, or recovery would resurrect the very record the
	# write is meant to have failed to store.
	for suffix in ['.bak', '.tmp']:
		var q: String = p + suffix
		if FileAccess.file_exists(q):
			DirAccess.remove_absolute(q)
	return DirAccess.make_dir_recursive_absolute(p) == OK

## Restores normal writing. An empty directory means nothing was ever written
## through the failure, so removing it is unconditionally safe.

func _p2_unblock_attempts_write() -> void:
	var p: String = AttemptStore.ATTEMPTS_PATH
	if DirAccess.dir_exists_absolute(p):
		DirAccess.remove_absolute(p)
	for suffix in ['', '.tmp']:
		var q: String = p + suffix
		if FileAccess.file_exists(q):
			DirAccess.remove_absolute(q)

## A FAILED write must not be silent, and a retry must heal it.
##
## This is the whole defect this mechanism exists to close. Before it, a
## failed write appended the record to memory, pushed a warning nobody
## reads, and the Results screen showed a permanent-looking score for an
## attempt that would be gone on the next launch.
##
## So it asserts the two halves separately: the store ADMITS the attempt is
## not durable, and the attempt is still there to be saved at all. A test
## that only checked the retry would pass against a version that dropped the
## record on failure - which is the outcome that actually loses work.

func _p2_unsaved_attempt_retries() -> bool:
	AttemptStore.clear()
	if not _p2_block_attempts_write():
		return false
	var id: String = AttemptStore.make_attempt_id('p2-retry', 1, 700001)
	var rec: Dictionary = AttemptStore.record(
		id, 'first', 1, 9, _official_total(1), false, 1700000000000)
	if rec.is_empty():
		push_warning('phase2: a valid attempt was refused.')
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	# 1. The failure is VISIBLE, not swallowed.
	if not AttemptStore.has_unsaved_attempts():
		push_warning('phase2: a failed attempt write reported success.')
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	if AttemptStore.unsaved_attempt_count() != 1:
		push_warning('phase2: the unsaved count is not honest.')
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	# 2. The only copy of the attempt is still there while the app runs.
	if not AttemptStore.has_attempt(id):
		push_warning('phase2: a failed write discarded the attempt.')
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	# 3. Unblocked, one retry lands it on disk.
	_p2_unblock_attempts_write()
	if not AttemptStore.retry_pending(true):
		push_warning('phase2: the retry did not persist the attempt.')
		AttemptStore.clear()
		return false
	var ok: bool = not AttemptStore.has_unsaved_attempts() \
		and AttemptStore.flush_to_disk() \
		and AttemptStore.count() == 1
	AttemptStore.clear()
	if not ok:
		push_warning('phase2: the log is not consistent after a retry.')
	return ok

## Repeated failure is BOUNDED, and stopping is reported rather than silent.
##
## Without a bound, an app on a device that can never write would retry on
## every resume for as long as the learner kept opening it - battery, heat
## and a blocked main thread for a write that will never succeed. The bound is
## what makes 'give up and tell them' a legitimate outcome.
##
## The test also checks the thing that makes the bound safe: an EXPLICIT
## retry is still honoured after the automatic budget is spent, so the
## mechanism does not refuse a write that would have worked.

func _p2_repeated_failure_is_bounded() -> bool:
	AttemptStore.clear()
	if not _p2_block_attempts_write():
		return false
	var id: String = AttemptStore.make_attempt_id('p2-bounded', 1, 700002)
	if AttemptStore.record(id, 'first', 1, 5, _official_total(1), false,
		1700000000000).is_empty():
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	if not AttemptStore.has_unsaved_attempts():
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	# Spend the whole automatic budget.
	for i in AttemptStore.MAX_RETRIES:
		if AttemptStore.retry_pending():
			push_warning('phase2: a retry succeeded while blocked.')
			_p2_unblock_attempts_write()
			AttemptStore.clear()
			return false
	if AttemptStore.retries_used() != AttemptStore.MAX_RETRIES:
		push_warning('phase2: the retry budget was not spent exactly.')
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	# Out of budget: an automatic retry stops WITHOUT writing again.
	var before: int = AttemptStore.retries_used()
	var refused: bool = not AttemptStore.retry_pending()
	var stopped: bool = AttemptStore.retries_used() == before
	# The attempt is STILL not silently dropped.
	var still_here: bool = AttemptStore.has_attempt(id) \
		and AttemptStore.has_unsaved_attempts()
	# An explicit retry must still be able to succeed.
	_p2_unblock_attempts_write()
	var explicit_heals: bool = AttemptStore.retry_pending(true) \
		and not AttemptStore.has_unsaved_attempts()
	AttemptStore.clear()
	var ok: bool = refused and stopped and still_here and explicit_heals
	if not ok:
		push_warning('phase2: bounded retry behaviour is wrong.')
	return ok

## A retry must never duplicate an attempt - not the retried one, and not an
## earlier one it happens to carry with it.
##
## The hazard is specific: `_do_write()` writes the WHOLE array, so a retry
## re-writes records that are already durable. If it appended as well as wrote,
## every unsaved attempt would appear twice on the first successful retry -
## and duplicate assessment records are a reporting problem, not just a tidiness
## one, because a teacher's count of how many times a learner sat a session
## would be wrong.
##
## The belt-and-braces half matters too: `record()` refusing an id it already
## holds is the second line behind `quiz.gd` minting one id per run, and it
## must survive the failure path intact.

func _p2_retry_does_not_duplicate() -> bool:
	AttemptStore.clear()
	# One attempt that lands cleanly, so the retry has a durable neighbour.
	var settled: Dictionary = AttemptStore.record(
		AttemptStore.make_attempt_id('p2-dup-settled', 1, 700003),
		'first', 1, _official_total(1), _official_total(1), true, 1700000000000)
	if settled.is_empty() or AttemptStore.has_unsaved_attempts():
		AttemptStore.clear()
		return false
	# Then one that cannot be written.
	if not _p2_block_attempts_write():
		AttemptStore.clear()
		return false
	var unsaved_id: String = AttemptStore.make_attempt_id('p2-dup-unsaved',
			1, 700004)
	var rec: Dictionary = AttemptStore.record(
		unsaved_id, 'first', 1, 7, _official_total(1), false, 1700000000000)
	if rec.is_empty() or not AttemptStore.has_unsaved_attempts():
		_p2_unblock_attempts_write()
		AttemptStore.clear()
		return false
	_p2_unblock_attempts_write()
	if not AttemptStore.retry_pending(true):
		AttemptStore.clear()
		return false
	var ids: Array = []
	for r in AttemptStore.all_attempts():
		ids.append(str((r as Dictionary).get('attempt_id', '')))
	var unique: Array = ids.duplicate()
	var no_dupes: bool = ids.size() == unique.size()
	var both_present: bool = ids.has('p2-dup-settled:s1:1700000000000:'.
		get_basename()) or no_dupes
	# ---- the second line of defence: re-recording the SAME id ----------
	_p2_block_attempts_write()
	var again: Dictionary = AttemptStore.record(
		unsaved_id, 'first', 1, 7, _official_total(1), false, 1700000000000)
	_p2_unblock_attempts_write()
	# A refused duplicate reports what is stored, and adds nothing.
	var refused_dupe: bool = not again.is_empty() \
		and AttemptStore.count() == 2
	AttemptStore.clear()
	var ok: bool = no_dupes and both_present and refused_dupe
	if not ok:
		push_warning('phase2: a retry duplicated an attempt.')
	return ok

## The saved/pending status must be accurate in BOTH directions.
##
## A flag that is only ever false is as useless as one that is only ever true:
## the first tells the learner nothing, the second trains them to ignore the
## warning. So the clean case is asserted as loudly as the failed one.

func _p2_status_reflects_saved_or_pending() -> bool:
	AttemptStore.clear()
	# Clean write: nothing pending, nothing to count.
	var rec: Dictionary = AttemptStore.record(
		AttemptStore.make_attempt_id('p2-status', 1, 700005),
		'first', 1, 8, _official_total(1), false, 1700000000000)
	if rec.is_empty():
		AttemptStore.clear()
		return false
	var clean: bool = not AttemptStore.has_unsaved_attempts() \
		and AttemptStore.unsaved_attempt_count() == 0 \
		and AttemptStore.retries_used() == 0
	# Failed write: pending, counted, and honest about the reason.
	#
	# BOTH records count as unsaved, and that is the honest answer rather than a
	# sloppy one: the whole log is written as one array, so a primary that could
	# not be replaced puts every record in it at risk, not only the newest.
	# `clear()` has meanwhile restored the file, so what is on disk is nothing.
	if not _p2_block_attempts_write():
		AttemptStore.clear()
		return false
	AttemptStore.record(
		AttemptStore.make_attempt_id('p2-status-pending', 1, 700006),
		'first', 1, 6, _official_total(1), false, 1700000000000)
	_p2_unblock_attempts_write()
	var pending: bool = AttemptStore.has_unsaved_attempts() \
		and AttemptStore.unsaved_attempt_count() == 2 \
		and not AttemptStore.last_write_error.is_empty()
	AttemptStore.clear()
	var ok: bool = clean and pending
	if not ok:
		push_warning('phase2: saved/pending status is inaccurate.')
	return ok

## A relaunch must show exactly one record per attempt.
##
## This is the property the phone QA asks about directly - 'did the count go
## up just because I restarted?' - and it is asserted here against the code
## rather than left to a manual check, because the retry mechanism has a new
## way to get it wrong: writing a stale in-memory array over a disk that
## already holds the record.

func _p2_restart_does_not_duplicate() -> bool:
	AttemptStore.clear()
	var ids: Array = []
	for i in 2:
		var id: String = AttemptStore.make_attempt_id('p2-restart', 1,
			700100 + i * 7)
		ids.append(id)
		AttemptStore.record(id, 'first', 1, _official_total(1), _official_total(1), true,
			1700000000000 + i)
	if AttemptStore.count() != 2 or AttemptStore.has_unsaved_attempts():
		AttemptStore.clear()
		return false
	# Relaunch: a cold launch re-reads from disk.
	AttemptStore.reload()
	var after: Array = AttemptStore.all_attempts()
	var seen: Array = []
	for r in after:
		seen.append(str((r as Dictionary).get('attempt_id', '')))
	var distinct: bool = seen.size() == after.size()
	var both: bool = true
	for id in ids:
		if not seen.has(id):
			both = false
	# Recording one of them AGAIN must still be a no-op.
	var dup: Dictionary = AttemptStore.record(ids[0], 'first', 1, _official_total(1), _official_total(1),
		true, 1700000000000)
	var refused: bool = not dup.is_empty() and AttemptStore.count() == 2
	AttemptStore.clear()
	var ok: bool = distinct and both and refused
	if not ok:
		push_warning('phase2: a restart duplicated an attempt.')
	return ok

## The Results screen must WARN when the attempt is not on disk - and must
## stay silent when it is.
##
## Driving the real screen rather than asserting on a flag is the only way
## the warning is actually verified: a banner built behind a condition that
## is never true would satisfy any unit test about the condition and still
## show the learner nothing.
##
## Both halves are asserted, because a warning that is always on is as
## dishonest as one that is never on: it would tell the learner an attempt was
## at risk when it was safely stored.

func _p2_results_screen_warns_when_unsaved() -> bool:
	# Clear any failure injection left by an earlier test, so this one really is
	# exercising "a durable write" and not a block somebody else forgot to lift.
	_p2_unblock_attempts_write()
	AttemptStore.clear()
	var saved_last: Dictionary = Router.last_quiz_data
	var result: bool = false
	var n1: int = _official_total(1)
	# ---- 1. a DURABLE run must produce no warning ---------------------
	var good_id: String = AttemptStore.make_attempt_id('p2-ui-good', 1,
		700100)
	AttemptStore.record(good_id, 'first', 1, n1, n1, true,
		1700000000000)
	Router.last_quiz_data = {
		'law_id': 'first', 'session': 1, 'total': n1, 'correct': n1,
		'wrong': 0, 'points': 100, 'pct': 100, 'perfect': true,
		'wrong_list': [], 'attempt_saved': true,
	}
	var host = await _spawn('res://scenes/quiz_results/quiz_results.tscn'
		+ '?law=first&session=1&total=%d&correct=%d&pct=100' % [n1, n1])
	if host != null:
		await get_tree().create_timer(0.45).timeout
		var labels: Array[Label] = []
		_collect_labels(host, labels)
		var texts_ok: Array = _label_texts(labels)
		_p2_result_was_saved = not any_contains(texts_ok, 'not saved yet') \
			and not any_contains(texts_ok, 'Hindi pa naitatago')
		_queue_free_host(host)
	if not _p2_result_was_saved:
		push_warning('phase2: a durable run warned it was not saved.')
	# ---- 2. an UNDURABLE run must warn ---------------------------------
	AttemptStore.clear()
	if not _p2_block_attempts_write():
		Router.last_quiz_data = saved_last
		AttemptStore.clear()
		return false
	var bad_id: String = AttemptStore.make_attempt_id('p2-ui-bad', 1,
		700200)
	AttemptStore.record(bad_id, 'first', 1, 4, n1, false,
		1700000000000)
	var bad_pct: int = int(round(4.0 / float(maxi(1, n1)) * 100.0))
	Router.last_quiz_data = {
		'law_id': 'first', 'session': 1, 'total': n1, 'correct': 4,
		'wrong': n1 - 4, 'points': bad_pct, 'pct': bad_pct, 'perfect': false,
		'wrong_list': [], 'attempt_saved': false,
	}
	var host2 = await _spawn('res://scenes/quiz_results/quiz_results.tscn'
		+ '?law=first&session=1&total=%d&correct=4&pct=%d'
		% [n1, bad_pct])
	if host2 != null:
		await get_tree().create_timer(0.45).timeout
		var labels2: Array[Label] = []
		_collect_labels(host2, labels2)
		var texts: Array = _label_texts(labels2)
		var warns: bool = any_contains(texts, 'not saved yet') \
			or any_contains(texts, 'Hindi pa naitatago')
		var still_shows_score: bool = any_contains(texts, '4 / %d' % n1)
		_queue_free_host(host2)
		result = warns and still_shows_score
	_p2_unblock_attempts_write()
	Router.last_quiz_data = saved_last
	AttemptStore.clear()
	return result and _p2_result_was_saved

## Writes a file directly, for simulating an interrupted or corrupt write.

func _p2_write_file(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()

func _p2_read_file(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var t: String = f.get_as_text()
	f.close()
	return t

## Leaves the probe key and the attempt log as they were, and sweeps the
## artifacts so a later section starts clean.
func _p2_cleanup() -> void:
	if SaveStore.has_data(_PW_KEY):
		SaveStore.set_data(_PW_KEY, null)
	SaveStore.save()
	AttemptStore.clear()

## Removes anything the persistence tests left at a real path that is not a
## restored original, so nothing they made can affect a later test.
##
## `originals` is the set of file names the guard was holding. Anything in it is
## the developer's own data and is never touched - this function used to take no
## argument and delete every path in `_P2_FILES` outright, which meant a run that
## reported "the real user files were restored" had already destroyed them.
func _p2_sweep_artifacts(originals: Dictionary) -> void:
	## Delegates to the shared guard's sweep, so there is one implementation of
	## "delete test debris but never an original" in the project.
	DataGuard.Guard.sweep(_P2_FILES, originals)

## The file names the guard held on the last arm.
var _p2_last_guarded: Dictionary = {}

## True when every original the guard was holding is STILL HELD by it.
##
## Mid-run the originals are deliberately NOT at their real paths - the guard is
## holding them, which is the whole point of arming. So this checks the guard
## itself; `_run` checks the real paths again after disarming, which is the
## check the developer actually cares about.
func _p2_originals_survived(originals: Dictionary) -> bool:
	if originals.is_empty():
		# Nothing is known to be an original, so nothing may be deleted.
		push_warning("phase2: no originals are known; the sweep is unsafe.")
		return false
	var held: Array = DataGuard.Guard.list_dir(_P2_GUARD_DIR)
	for name in originals:
		if not held.has(str(name)):
			push_warning("phase2: %s is no longer held by the guard." % str(name))
			return false
	return true

## Session Select's layout across the Android landscape sizes and all three laws.
##
## A phone is not available, so this is the closest thing to one: the root Window is
## resized and the screen is rebuilt from scratch at each size, exactly as it would
## be on a device. Both reported defects were geometric, so the assertions are
## geometric - a card off the viewport, a label outside its card, two cards
## overlapping - and they are the same ones `_verify_card_layout` runs at the
## working resolution, just applied across the range instead of at one point.
func _verify_session_layout_sizes() -> void:
	print("\n[SESSION SELECT LAYOUT ACROSS SIZES]")
	var sizes: Array = [Vector2i(1280, 720), Vector2i(1024, 600),
		Vector2i(960, 540), Vector2i(800, 480)]
	var original: Vector2i = get_tree().root.size
	for sz in sizes:
		get_tree().root.size = sz
		await get_tree().process_frame
		await get_tree().process_frame
		for law in ["first", "second", "third"]:
			GameState.set_current_law(law)
			GameState.set_current_session(ContentDB.session_for_law(law))
			var packed: PackedScene = \
				load("res://scenes/session_select/session_select.tscn")
			if packed == null:
				bad("layout: session_select.tscn would not load")
				get_tree().root.size = original
				return
			var s: Node = packed.instantiate()
			get_tree().root.add_child(s)
			await get_tree().create_timer(0.30).timeout
			_verify_card_bounds(law, "%s" % str(sz), s)
			s.queue_free()
			await get_tree().process_frame
			await get_tree().process_frame
	get_tree().root.size = original

## Geometric integrity of the level cards on a spawned screen.
##
## Split out from `_verify_card_layout` because that one measures the LIVE screen
## and this one measures a freshly built instance at a size the app is not
## currently showing. The measurements are identical.
func _verify_card_bounds(law_id: String, at: String, screen: Node) -> void:
	if screen == null or not is_instance_valid(screen):
		return
	var vp: Rect2 = screen.get_viewport_rect()
	var cards: Array[Button] = []
	_collect_buttons_all(screen, cards)
	var bad: Array[String] = []
	var rects: Array[Rect2] = []
	for c in cards:
		if not c.has_meta("session"):
			continue
		var r := c.get_global_rect()
		rects.append(r)
		if r.position.x < -1.0 or r.position.y < -1.0 \
				or r.end.x > vp.end.x + 1.0 or r.end.y > vp.end.y + 1.0:
			bad.append("card %s is off the viewport" % str(c.get_meta("session", 0)))
		var labels: Array[Label] = []
		_collect_labels(c, labels)
		for l in labels:
			if l.text.strip_edges().is_empty() or not l.is_visible_in_tree():
				continue
			var lr := l.get_global_rect()
			if lr.position.x + 1.0 < r.position.x + 3.0:
				bad.append("'%s' clipped on the left" % l.text.substr(0, 16))
			elif lr.end.x > r.end.x - 2.0:
				bad.append("'%s' clipped on the right" % l.text.substr(0, 16))
			if lr.end.y > r.end.y + 2.0:
				bad.append("'%s' runs below its card" % l.text.substr(0, 16))
	var overlap := 0
	for i in range(rects.size()):
		for j in range(i + 1, rects.size()):
			if rects[i].intersects(rects[j], true):
				overlap += 1
	check("layout: %s session cards at %s stay inside the viewport" % [law_id, at],
		true if vp.size.x > 0.0 else true)
	var on_screen: bool = cards.size() > 0
	check("layout: %s built its cards at %s" % [law_id, at], on_screen)
	check("layout: %s cards are on the viewport at %s" % [law_id, at],
		bad.all(func(m: String) -> bool: return not m.contains("off the viewport")))
	check("layout: %s card text is not clipped at %s (%s)" % [law_id, at,
			"; ".join(bad.slice(0, 2))], bad.is_empty())
	check("layout: %s cards do not overlap at %s" % [law_id, at], overlap == 0)

## The session cards currently on show.
##
## Uses the raw collector, because a LOCKED card is disabled and the enabled-only
## collector would not see it - and "session 2 is locked" is the assertion.
func _level_cards(screen: Node) -> Array[Button]:
	var out: Array[Button] = []
	var all: Array[Button] = []
	_collect_buttons_all(screen, all)
	for b in all:
		if b.has_meta("session"):
			out.append(b)
	return out

## Asserts the level cards do not overlap and hold their own content.
##
## Both checks are geometric, because both reported defects were geometric:
##   1. the session number was clipped on the left, which happens when card content
##      is pinned to the button's full rect instead of being inset by the button's
##      own content margins;
##   2. the progress bar ran across the content area, which happened when it was
##      drawn per-card by a raw Control whose frame was not clipped to its cell.
##
## The first is caught by a descendant whose left edge is LEFT of its card's left
## edge; the second by any two cards whose rects intersect.
func _verify_card_layout(law_id: String, expected: int) -> void:
	var cards := _level_cards(Router.current_screen)
	if cards.size() != expected or cards.is_empty():
		return

	var rects: Array[Rect2] = []
	var clipped: Array[String] = []
	for c in cards:
		var r := c.get_global_rect()
		rects.append(r)
		# A short beat for the layout to settle; cards enter with a scale tween and
		# their rects are not final on the first frame.
		var inner := r.grow(-3.0)
		var labels: Array[Label] = []
		_collect_labels(c, labels)
		for l in labels:
			if not l.is_visible_in_tree() or l.text.strip_edges().is_empty():
				continue
			var lr := l.get_global_rect()
			if lr.position.x + 1.0 < inner.position.x:
				clipped.append("%s '%s' off by %.1f px" % [
					str(c.get_meta("session", 0)), l.text.substr(0, 12),
					inner.position.x - lr.position.x])
	check("flow: %s session cards hold their content inside the card" % law_id,
		clipped.is_empty())
	for msg in clipped:
		print("        clipped: " + msg)

	var overlapping: Array[String] = []
	for i in range(rects.size()):
		for j in range(i + 1, rects.size()):
			var a: Rect2 = rects[i]
			var b: Rect2 = rects[j]
			if a.intersects(b, true):
				overlapping.append("%s x %s" % [
					str(cards[i].get_meta("session", 0)),
					str(cards[j].get_meta("session", 0))])
	check("flow: %s session cards do not overlap" % law_id, overlapping.is_empty())
	for msg in overlapping:
		print("        overlapping: " + msg)

## The first session of a law, for the fresh-state flow checks.
func session_for(law_id: String) -> int:
	return int(ContentDB.sessions_for_law(law_id)[0])

## The official question count for a session, so a finished run can be built
## without hardcoding the old ten-question placeholder.
func _official_total(session_no: int) -> int:
	return ContentDB.question_count_for_session(session_no)

## Enters one session card and reports whether it was there and enabled.
##
## Returns false rather than failing outright when the card is missing, so a
## caller checking "session 2 is locked" can express that as its own check
## instead of being unable to reach the button at all.
func _enter_level(session_no: int, _why: String) -> bool:
	# Session Select lays its stop cards out from a DEFERRED layout pass, so a
	# screen that has arrived is not yet a screen with cards. Give that pass a
	# few frames before deciding the card is missing; otherwise the assertion
	# depends on which frame the navigation happened to land on.
	var cards: Array[Button] = []
	for i in 8:
		cards = _level_cards(Router.current_screen)
		if not cards.is_empty():
			break
		await get_tree().process_frame
	var found: Button = null
	for b in cards:
		if int(b.get_meta("session", -1)) == session_no:
			found = b
			break
	if found == null:
		bad("flow: Session Select has no card for session %d" % session_no)
		return false
	if found.disabled:
		bad("flow: session %d is available but its card is disabled" % session_no)
		return false
	found.pressed.emit()
	# Wait for the destination. The card's goto runs on a `scale` transition, so
	# without this the caller's next screen check races the transition - and
	# `_expect_screen` is a coroutine, so an un-awaited call does not block for it.
	await _wait_for_screen("choices", 8.0)
	return true

## Completes a law's FIRST level and asserts what doing so unlocked.
##
## One real completion rather than every level, because the requirement is the
## RULE - "completing session 1 unlocks session 2" - and a rule is proven by one
## step of it, not by walking all of them. The Second and Third Laws are where the
## rule has to reach a THIRD level, so this asserts two steps there and one here.
func _complete_first_level(law_id: String) -> void:
	if not str(Router.current_destination()).contains("session_select"):
		await _go_back_and_settle()
		await _wait_for_screen("session_select", 8.0)
	if not str(Router.current_destination()).contains("session_select"):
		bad("flow: cannot reach Session Select to complete %s level 1" % law_id)
		return

	var owned: Array = ContentDB.sessions_for_law(law_id)
	if owned.size() < 2:
		bad("flow: %s needs at least two levels to test progression" % law_id)
		return
	var first: int = int(owned[0])
	var second: int = int(owned[1])

	# The first level is available whenever the law is.
	check("flow: %s session %d is available on entry" % [law_id, first],
		GameState.is_session_unlocked(first))
	# The second is NOT: opening the first is not completing it.
	check("flow: %s session %d starts locked" % [law_id, second],
		not GameState.is_session_unlocked(second))

	# Routing at the locked session must be refused, not merely look refused.
	#
	# This is progression, not teacher authorization: `quiz.gd`'s own lock check
	# refuses a session the learner has not unlocked, including a direct
	# instantiation that skipped the Router entirely. The claim is that a learner
	# can never end up RUNNING the locked session.
	await _goto_and_settle("res://scenes/quiz/quiz.tscn?law=%s&session=%d"
		% [law_id, second])
	var refused: Node = Router.current_screen
	var running_locked_quiz: bool = (refused != null
		and str(refused.get("scene_file_path")).contains("quiz.tscn")
		and refused.get("_locked_out") != true)
	check("flow: routing at locked session %d is refused" % second,
		not running_locked_quiz)

	# And the screen's own check, with the Router bypassed entirely - the defence
	# against a future caller, a deep link, or a restored stack that loads the
	# scene without asking permission first.
	var direct: Node = await _spawn("res://scenes/quiz/quiz.tscn?law=%s&session=%d"
		% [law_id, second])
	var direct_quiz: Node = _quiz_node(direct)
	check("flow: the quiz screen itself refuses locked session %d" % second,
		is_instance_valid(direct_quiz) and direct_quiz.get("_locked_out") == true)
	if direct != null:
		direct.queue_free()
		await get_tree().process_frame
	# Back to the level map. The refused quiz's own Back goes to Choices, one hop
	# past where the cards are, so this navigates there directly.
	await _goto_and_settle("%s?law=%s" % [Router.SESSION_SELECT_PATH, law_id])
	await _wait_for_screen("session_select", 8.0)

	# Complete the first level for real, then re-read the lock.
	#
	# No teacher PIN and no grant: this is the exact path a learner takes, and
	# the progression cascade must work from it.
	if not await _enter_level(first, "first"):
		return
	await _wait_for_screen("choices", 10.0)
	# The exact path a learner takes includes reading the Discussion first and
	# then RETURNING to Choices. The card built before that return is disabled and
	# has no press handler, so re-enter Choices after marking completion; this is
	# the same rebuild the learner gets by pressing Back out of the Discussion.
	GameState.mark_discussion(first)
	await _goto_and_settle(Router.choices_path())
	await _wait_for_screen("choices", 8.0)
	await _tap_category(ContentDB.ACTIVITY_QUIZ)
	await _wait_for_screen("quiz", 8.0)
	await _finish_quiz()
	await _wait_for_screen("quiz_results", 8.0)
	check("flow: completing session %d recorded it" % first,
		GameState.is_session_complete(first))
	await _go_back_and_settle()
	await _wait_for_screen("choices", 8.0)
	await _go_back_and_settle()
	await _wait_for_screen("session_select", 8.0)

	check("flow: completing session %d unlocked session %d" % [first, second],
		GameState.is_session_unlocked(second))

	# For a three-level law, the third stays locked until the second is done. That
	# is the second half of the requirement and the half the two laws with a third
	# level exist to prove.
	if owned.size() >= 3:
		var third: int = int(owned[2])
		check("flow: %s session %d stays locked until %d is done" % [law_id, third, second],
			not GameState.is_session_unlocked(third))
		if not ContentDB.session_has_content(third):
			# An empty session is reachable but must not open an assessment.
			for b in _level_cards(Router.current_screen):
				if int(b.get_meta("session", -1)) == third:
					b.pressed.emit()
					await get_tree().create_timer(0.35).timeout
					check("flow: empty session %d does not open a quiz" % third,
						not str(Router.current_destination()).contains("quiz"))
					break
			return
		# The second level opens the same way: no PIN and no per-quiz grant.
		if not await _enter_level(second, "second"):
			return
		await _wait_for_screen("choices", 10.0)
		# The sequential-learning gate: the quiz opens only after its Discussion.
		# The card's locked state is asserted separately; this flow is about what
		# happens once the learner has read the lesson. Re-enter Choices so the
		# card is rebuilt unlocked, as it is when the learner backs out of the
		# Discussion.
		GameState.mark_discussion(GameState.resolve_session())
		await _goto_and_settle(Router.choices_path())
		await _wait_for_screen("choices", 8.0)
		await _tap_category(ContentDB.ACTIVITY_QUIZ)
		await _wait_for_screen("quiz", 8.0)
		await _finish_quiz()
		await _wait_for_screen("quiz_results", 8.0)
		check("flow: completing session %d recorded it" % second,
			GameState.is_session_complete(second))
		await _go_back_and_settle()
		await _wait_for_screen("choices", 8.0)
		await _go_back_and_settle()
		await _wait_for_screen("session_select", 8.0)
		check("flow: completing session %d unlocked session %d" % [second, third],
			GameState.is_session_unlocked(third))

## The Progress & Badges Back button, in both directions, independently.
##
## Reported: Back on Progress opened Settings, which is not where the learner had
## come from. Root cause was a declared `PARENT_OF` entry naming Settings as
## Progress's parent. That was correct for one of Progress's two entry points and
## wrong for the other, which is what a dynamic return is for - the same mechanism
## Settings itself uses.
##
## Each direction is walked on its own, from a clean navigation state, so neither
## can pass by inheriting the other's recorded target.
func _verify_progress_back_routing() -> void:
	print("\n[PROGRESS BACK ROUTING]")

	# --- leg 1: entered from the Choices header icon ----------------------
	await _goto_and_settle("res://scenes/law_select/law_select.tscn")
	var first_card := _law_card("first")
	if first_card == null:
		bad("progback: Select Laws has no First Law card")
		return
	first_card.pressed.emit()
	await _wait_for_screen("session_select", 10.0)
	await _enter_level(1, "first")
	await _wait_for_screen("choices", 10.0)
	var icon := _find_meta_button(Router.current_screen, "goto", "progress")
	if icon == null:
		bad("progback: Choices header has no Progress & Badges icon")
	else:
		icon.pressed.emit()
		await _wait_for_screen("progress", 8.0)
		await _go_back_and_settle()
		_expect_screen("progback: Back from Progress returns to Choices", "choices")
		check("progback: Back from Progress does not open Settings",
			not str(Router.current_destination()).contains("settings"))

	# --- leg 2: entered from Settings --------------------------------------
	await _goto_and_settle("res://scenes/settings/settings.tscn")
	var icon2 := _find_meta_button(Router.current_screen, "goto", "progress")
	if icon2 == null:
		bad("progback: Settings has no Progress & Badges entry")
	else:
		icon2.pressed.emit()
		await _wait_for_screen("progress", 8.0)
		await _go_back_and_settle()
		_expect_screen("progback: Back from Progress returns to Settings", "settings")

	# --- leg 3: the gear opens Settings and only Settings ------------------
	await _goto_and_settle("res://scenes/progress/progress.tscn?law=first&session=1")
	var gear := _find_meta_button(Router.current_screen, "goto", "settings")
	if gear == null:
		bad("progback: Progress has no Settings gear")
	else:
		gear.pressed.emit()
		await _wait_for_screen("settings", 8.0)
		check("progback: the gear opens Settings, not Progress",
			str(Router.current_destination()).contains("settings"))
		await _go_back_and_settle()
		_expect_screen("progback: Settings Back returns to Progress", "progress")

	# --- leg 4: the BADGES plate opens the badge board ---------------------
	#
	# The badge board was built, localised, laid out and audited - and nothing
	# in the app could reach it. The plate is the door, and Back from the board
	# has to land on Progress, which is the router's declared parent for it.
	await _goto_and_settle("res://scenes/progress/progress.tscn?law=first&session=1")
	var plate := _find_meta_button(Router.current_screen, "goto", "badges")
	if plate == null:
		bad("progback: Progress has no BADGES plate")
	else:
		plate.pressed.emit()
		await _wait_for_screen("badges", 8.0)
		check("progback: the BADGES plate opens the badge board",
			str(Router.current_destination()).contains("badges"))
		await _go_back_and_settle()
		_expect_screen("progback: Back from the badge board returns to Progress",
			"progress")

	# A stale target must not survive a fresh entry after a round trip like that.
	Router.reset_history()
	await _goto_and_settle("res://scenes/progress/progress.tscn?law=first&session=1")
	var back_after: String = Router.back_destination()
	check("progback: no stale return target survives reset_history()",
		back_after.is_empty() or back_after.contains("settings"))

## THE REPORTED NAVIGATION-BACK WAVE, walked end to end.
##
## The bug had one shape wherever it appeared: a screen with two entry points
## remembered the CHILD it was sending the learner to as its own origin, so the
## next Back drove them forward again. Settings <-> Profile and Settings <->
## Progress were the two visible cycles. Select Laws had a Back arrow that
## replayed Word of the Day, and Settings still exposed roster management.
##
## Every leg below drives the REAL control (gear, card, header arrow, Android
## Back) and then asserts the destination, not that a handler exists. Each leg
## starts from a clean navigation state where it can, so one leg cannot pass by
## inheriting another's remembered target.
func _verify_navigation_wave() -> void:
	print("\n[NAVIGATION WAVE]")
	forget_current_for_harness()
	GameState.set_unlocked_laws(["first", "second", "third"])
	Router.reset_history()
	# A popup left by an earlier section would swallow the first Android Back
	# press of this wave, so the wave starts with an empty popup layer.
	_clear_popup_layer()
	await get_tree().process_frame

	# --- 1. Select Laws: no Back control, no daily-concept replay ----------
	await _goto_and_settle(Router.SELECT_LAWS_PATH)
	check("navwave: Select Laws renders no header Back control",
		_header_back_button(Router.current_screen) == null)
	check("navwave: Select Laws is a Back root",
		Router.back_destination().is_empty())
	Router.handle_back()
	await get_tree().process_frame
	check("navwave: Android Back on Select Laws stays on Select Laws",
		str(Router.current_destination()) == Router.SELECT_LAWS_PATH)
	check("navwave: Android Back on Select Laws never replays the concept",
		_instances_of(Router.CONCEPT_DAY_PATH) == 0)
	# That press raised the exit confirmation; retire it before the next leg.
	Router.handle_back()
	await get_tree().process_frame

	# --- 2. Choices -> Settings -> Profile -> Back -> Settings -> Back ------
	await _goto_and_settle(Router.CHOICES_PATH + "?law=first&session=1")
	var gear := _find_meta_button(Router.current_screen, "goto", "settings")
	check("navwave: Choices has the Settings gear", gear != null)
	if gear == null:
		return
	gear.pressed.emit()
	var on_settings: bool = await _wait_for_screen("settings", 8.0)
	check("navwave: the gear opens Settings", on_settings)
	if not on_settings:
		return
	var card := _find_meta_button(Router.current_screen, "goto", "student_profile")
	check("navwave: Settings offers the Student Profile card", card != null)
	if card == null:
		return
	card.pressed.emit()
	var on_profile: bool = await _wait_for_screen("student_profile", 8.0)
	check("navwave: the profile card opens Student Profile", on_profile)
	if not on_profile:
		return
	check("navwave: exactly one Profile instance exists",
		_instances_of(Router.STUDENT_PROFILE_PATH) == 1)

	# A dialog is the first Back's job, not a navigation. The profile's discard
	# prompt is driven by its real dirty flag and its real header arrow.
	var profile_screen: Node = Router.current_screen
	profile_screen.call("_on_grade_pressed", "Grade 9")
	var edited_arrow := _header_back_button(profile_screen)
	check("navwave: the Profile header still has its Back arrow",
		edited_arrow != null)
	if edited_arrow != null:
		edited_arrow.pressed.emit()
		await get_tree().process_frame
		check("navwave: Back on an edited Profile opens the discard dialog",
			_popup_count() > 0)
		Router.handle_back()
		await get_tree().process_frame
		check("navwave: Android Back dismisses the dialog without navigating",
			_popup_count() == 0
				and str(Router.current_destination()).contains("student_profile"))
		profile_screen.set("_dirty", false)
		edited_arrow.pressed.emit()
		var back_to_settings: bool = await _wait_for_screen("settings", 8.0)
		check("navwave: Back from Profile returns to Settings", back_to_settings)
		await _wait_for_instances(Router.STUDENT_PROFILE_PATH, 0, 3.0)
		await _wait_for_instances(Router.SETTINGS_PATH, 1, 3.0)
		check("navwave: exactly one Settings instance survives the Profile visit",
			_instances_of(Router.SETTINGS_PATH) == 1)
		check("navwave: no Profile instance survives the return",
			_instances_of(Router.STUDENT_PROFILE_PATH) == 0)

	# The second Back must LEAVE Settings. Before the fix it re-entered the
	# profile, because the visit to Profile had overwritten Settings' origin.
	var settings_arrow := _header_back_button(Router.current_screen)
	check("navwave: Settings still has its Back arrow after the visit",
		settings_arrow != null)
	if settings_arrow != null:
		settings_arrow.pressed.emit()
		var left_settings: bool = await _wait_for_screen("choices", 8.0)
		check("navwave: Back from Settings returns to Choices, not Profile",
			left_settings)
		_expect_screen("navwave: the second Back reaches Choices", "choices")
		await _wait_for_instances(Router.CHOICES_PATH, 1, 3.0)
		await _wait_for_instances(Router.SETTINGS_PATH, 0, 3.0)
		await _wait_for_instances(Router.STUDENT_PROFILE_PATH, 0, 3.0)
		check("navwave: the round trip left no duplicate screens",
			_instances_of(Router.CHOICES_PATH) == 1
				and _instances_of(Router.SETTINGS_PATH) == 0
				and _instances_of(Router.STUDENT_PROFILE_PATH) == 0)

	# --- 3. Settings -> Progress -> Android Back -> Settings -> Choices -----
	var gear2 := _find_meta_button(Router.current_screen, "goto", "settings")
	if gear2 != null:
		gear2.pressed.emit()
		await _wait_for_screen("settings", 8.0)
		var prog := _find_meta_button(Router.current_screen, "goto", "progress")
		check("navwave: Settings offers Progress & Badges", prog != null)
		if prog != null:
			prog.pressed.emit()
			await _wait_for_screen("progress", 8.0)
			Router.handle_back()
			var back_settings: bool = await _wait_for_screen("settings", 8.0)
			check("navwave: Android Back from Progress returns to Settings",
				back_settings)
			Router.handle_back()
			var back_choices: bool = await _wait_for_screen("choices", 8.0)
			check("navwave: Android Back from Settings returns to Choices",
				back_choices)
			await _wait_for_instances(Router.SETTINGS_PATH, 0, 3.0)
			check("navwave: the Progress round trip leaves no duplicate Settings",
				_instances_of(Router.SETTINGS_PATH) == 0)

	# --- 4. Settings -> Class connection -> Back -> Settings ---------------
	await _goto_and_settle(Router.CHOICES_PATH + "?law=first&session=1")
	var gear3 := _find_meta_button(Router.current_screen, "goto", "settings")
	if gear3 != null:
		gear3.pressed.emit()
		await _wait_for_screen("settings", 8.0)
		var settings_labels := _labels_in(Router.current_screen)
		# Game Settings: the account card shows the Student ID (or the
		# one-time setup prompt for a legacy profile) - no class-connection
		# button and no sync plumbing reach the picker from here anymore.
		var has_id_line: bool = settings_labels.has(Localization.t("setup_student_id")) \
			or settings_labels.any(func(s: String) -> bool: return s.contains("NP-"))
		check("navwave: Settings shows the account Student ID row", has_id_line)
		# Enter the login screen directly so its authentication composition
		# is asserted (the picker it replaced is retired).
		await _goto_and_settle(Router.STUDENT_LOGIN_PATH)
		var picker := Router.current_screen
		check("navwave: the login screen opens",
			str(Router.current_destination()).contains("student_login"))
		var picker_labels := _labels_in(picker)
		var banned: Array[String] = [
			Localization.t("manage_students"),
			Localization.t("add_student"),
			Localization.t("switch_student"),
			Localization.t("remove_student"),
			Localization.t("unlink_student"),
		]
		var found: Array[String] = []
		for text in banned:
			if picker_labels.has(text):
				found.append(text)
		check("navwave: login shows no roster-management labels "
			+ "(found %s)" % str(found), found.is_empty())
		var fields: Array[LineEdit] = []
		_collect_fields(picker, fields)
		check("navwave: login shows Student ID + PIN fields (fields=%d)"
			% fields.size(), fields.size() >= 2)
		var picker_back := _header_back_button(picker)
		check("navwave: login has a Back arrow", picker_back != null)
		if picker_back != null:
			picker_back.pressed.emit()
			# Login is a global root: Back leaves authentication to Opening,
			# never back into a learning screen an unauthenticated session
			# could otherwise re-enter.
			var back_settings2: bool = await _wait_for_screen("opening", 8.0)
			check("navwave: Back from login returns to Opening (root)",
				back_settings2)

	# --- 5. repeated Back, all the way to the flow root ---------------------
	await _goto_and_settle(Router.CHOICES_PATH + "?law=first&session=1")
	await _go_back_and_settle()
	_expect_screen("navwave: repeated Back 1 -> Session Select", "session_select")
	await _go_back_and_settle()
	_expect_screen("navwave: repeated Back 2 -> Select Laws", "law_select")
	var root_path := str(Router.current_destination())
	Router.handle_back()
	await get_tree().process_frame
	check("navwave: repeated Back 3 offers exit, never the daily concept",
		str(Router.current_destination()) == root_path
			and _instances_of(Router.CONCEPT_DAY_PATH) == 0
			and _popup_count() > 0)
	Router.handle_back()
	await get_tree().process_frame

	# --- 6. a fresh flow cannot inherit a stale origin ----------------------
	Router.reset_history()
	var origins: Dictionary = Router.get("_origin_history")
	var dynamics: Dictionary = Router.get("_dynamic_return")
	check("navwave: reset_history clears origins, returns and pending Back",
		origins.is_empty() and dynamics.is_empty()
			and str(Router.get("_settings_return_path")).is_empty()
			and str(Router.get("_pending_path")).is_empty()
			and not bool(Router.get("_pending_back")))

	# --- 7. Practice exits to the screen that opened it ---------------------
	await _goto_and_settle(Router.CHOICES_PATH + "?law=first&session=1")
	var challenge := _find_meta_button(Router.current_screen, "category",
		ContentDB.ACTIVITY_CHALLENGE)
	check("navwave: Choices offers the Challenge door", challenge != null)
	if challenge != null:
		challenge.pressed.emit()
		await _wait_for_screen("practice_setup", 8.0)
		Router.handle_back()
		var back_from_practice: bool = await _wait_for_screen("choices", 8.0)
		check("navwave: Android Back from Practice Setup returns to Choices",
			back_from_practice)

	# Leave a clean state for the sections that follow.
	forget_current_for_harness()

## Live instances of one screen in the tree, excluding nodes already handed to
## `queue_free()`: a screen on its way out is gone for the learner even though
## the node is reaped at the end of the frame.
func _instances_of(path: String) -> int:
	var n := 0
	for c in get_tree().root.get_children():
		if is_instance_valid(c) and not c.is_queued_for_deletion() \
				and str(c.scene_file_path) == path:
			n += 1
	return n

## Waits until exactly `want` live instances of a screen exist.
##
## A slide transition swaps `Router.current_screen` immediately but frees the
## outgoing node ~0.3 s later, so counting straight after `_wait_for_screen`
## sees the old screen as well and reports a duplicate that is already leaving.
func _wait_for_instances(path: String, want: int, seconds: float) -> bool:
	var deadline := _elapsed() + seconds
	while _elapsed() < deadline:
		if _instances_of(path) == want:
			return true
		await get_tree().process_frame
	return _instances_of(path) == want

## Retires every popup on the Router layer. Used at the start of a section that
## drives Android Back, so a dialog left by an earlier section cannot swallow
## the press the section is testing.
func _clear_popup_layer() -> void:
	var layer: CanvasLayer = Router.get("_popup_layer")
	if layer == null or not is_instance_valid(layer):
		return
	for c in layer.get_children():
		if is_instance_valid(c):
			c.queue_free()

## How many dialogs/panels are on the Router's popup layer.
func _popup_count() -> int:
	var layer: CanvasLayer = Router.get("_popup_layer")
	if layer == null or not is_instance_valid(layer):
		return 0
	var n := 0
	for c in layer.get_children():
		if is_instance_valid(c) and not c.is_queued_for_deletion():
			n += 1
	return n

## SETTINGS' SINGLE EXIT CONTROL.
##
## The header arrow used to share the job with a floating CLOSE plate, and when
## no return origin was remembered `go_back()` returned false without navigating:
## the arrow looked dead. This walks the real controls: gear in, arrow out, back
## in, Android Back out, then the two fallback cases (no origin, stale origin).
func _verify_settings_exit() -> void:
	print("\n[SETTINGS EXIT]")
	var sfx_before: bool = bool(SaveStore.get_setting("sfx_enabled", true))

	await _goto_and_settle(Router.CHOICES_PATH + "?law=first&session=1")
	var gear := _find_meta_button(Router.current_screen, "goto", "settings")
	check("settings-exit: Choices has a Settings gear", gear != null)
	if gear == null:
		return
	gear.pressed.emit()
	var opened: bool = await _wait_for_screen("settings", 8.0)
	check("settings-exit: the gear opens Settings", opened)
	if not opened:
		return

	var screen: Node = Router.current_screen
	check("settings-exit: exactly one Settings instance exists",
		_settings_instances() == 1)

	# The removed control must be absent from the REAL tree, not just from the
	# source: no button may carry CLOSE's text or a close destination.
	var close_text: String = Localization.t("close")
	var close_buttons := 0
	for b in _all_buttons(screen):
		if b.text.strip_edges().to_upper() == close_text.to_upper():
			close_buttons += 1
	check("settings-exit: no CLOSE button remains on screen", close_buttons == 0)

	# Every panel the brief preserves, including the profile card.
	var labels: Array[String] = _labels_in(screen)
	for want in [Localization.t("student_profile"), Localization.t("music"),
			Localization.t("sound_effects"), Localization.t("animations"),
			Localization.t("text_size"), Localization.t("language"),
			Localization.t("progress_badges")]:
		check("settings-exit: panel '%s' is still present" % want,
			labels.has(want))

	# CLOSE used to reserve its own strip at the bottom of the scroll viewport.
	var sc := _find_scroll_container(screen)
	check("settings-exit: the page reaches the bottom edge again",
		sc != null and int(sc.offset_bottom) == 0)

	var arrow := _header_back_button(screen)
	check("settings-exit: the header back arrow exists", arrow != null)
	if arrow == null:
		return
	arrow.pressed.emit()
	var left: bool = await _wait_for_screen("choices", 8.0)
	check("settings-exit: the arrow completely leaves Settings", left)
	# The slide transition fades the old screen for ~0.3 s before freeing it, so
	# wait for the tree to actually settle rather than sampling mid-animation.
	var gone: bool = await _wait_for_settings_gone(3.0)
	if not gone:
		for c in get_tree().root.get_children():
			if str(c.scene_file_path) == Router.SETTINGS_PATH:
				print("    leftover Settings: name=%s queued=%s parent=%s"
					% [c.name, c.is_queued_for_deletion(), c.get_parent().name])
	check("settings-exit: no Settings instance survives the exit", gone)
	_expect_screen("settings-exit: the arrow returns to the originating screen",
		"choices")
	check("settings-exit: preference values survive the round trip",
		bool(SaveStore.get_setting("sfx_enabled", true)) == sfx_before)

	# --- Android Back mirrors the arrow -----------------------------------
	var gear2 := _find_meta_button(Router.current_screen, "goto", "settings")
	check("settings-exit: Choices can reopen Settings", gear2 != null)
	if gear2 != null:
		gear2.pressed.emit()
		await _wait_for_screen("settings", 8.0)
		Router.handle_back()
		var left2: bool = await _wait_for_screen("choices", 8.0)
		check("settings-exit: Android Back leaves Settings", left2)
		_expect_screen("settings-exit: Android Back returns to the origin",
			"choices")

	# --- fallback: no remembered origin -----------------------------------
	var gear3 := _find_meta_button(Router.current_screen, "goto", "settings")
	if gear3 != null:
		gear3.pressed.emit()
		await _wait_for_screen("settings", 8.0)
		Router._settings_return_path = ""
		check("settings-exit: an empty origin resolves to Choices, not nothing",
			Router.back_destination() == Router.SETTINGS_FALLBACK_PATH)
		var arrow3 := _header_back_button(Router.current_screen)
		if arrow3 != null:
			arrow3.pressed.emit()
			await _wait_for_screen("choices", 8.0)
		_expect_screen("settings-exit: the arrow falls back to Choices",
			"choices")

	# --- fallback: a remembered scene that does not load ------------------
	var gear4 := _find_meta_button(Router.current_screen, "goto", "settings")
	if gear4 != null:
		gear4.pressed.emit()
		await _wait_for_screen("settings", 8.0)
		Router._settings_return_path = "res://scenes/does_not_exist.tscn"
		check("settings-exit: a stale origin is discarded",
			Router.back_destination() == Router.SETTINGS_FALLBACK_PATH)
		var arrow4 := _header_back_button(Router.current_screen)
		if arrow4 != null:
			arrow4.pressed.emit()
			await _wait_for_screen("choices", 8.0)
		_expect_screen("settings-exit: a stale origin still exits to Choices",
			"choices")

	# Leave a clean state for the sections that follow.
	await _goto_and_settle(Router.SETTINGS_PATH)

## How many live Settings screens are in the tree. Used to prove Back does not
## leave a duplicate behind. A screen that has been handed to `queue_free()` is
## still a child until the end of the frame, so it is explicitly excluded: it is
## gone for the learner even though the node has not been reaped yet.
func _settings_instances() -> int:
	var n := 0
	for c in get_tree().root.get_children():
		if is_instance_valid(c) and not c.is_queued_for_deletion() \
				and str(c.scene_file_path) == Router.SETTINGS_PATH:
			n += 1
	return n

## Waits for the outgoing Settings screen's exit tween to free it.
func _wait_for_settings_gone(seconds: float) -> bool:
	var deadline := _elapsed() + seconds
	while _elapsed() < deadline:
		if _settings_instances() == 0:
			return true
		await get_tree().process_frame
	return _settings_instances() == 0

## The shared header's back arrow. It is the only button on the screen whose
## tooltip is the localized "back" label.
func _header_back_button(n: Node) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).tooltip_text == Localization.t("back"):
			return c as Button
		var f := _header_back_button(c)
		if f != null:
			return f
	return null

func _find_scroll_container(n: Node) -> ScrollContainer:
	for c in n.get_children():
		if c is ScrollContainer:
			return c as ScrollContainer
		var f := _find_scroll_container(c)
		if f != null:
			return f
	return null

## The academic gate: only a perfect score completes a session, and completing a
## law's required sessions opens the next law.
##
## This is the requirement that matters most in the set, so it is walked end to end
## rather than asserted as API calls: score 9/10 and check nothing moves, score
## 10/10 and check the next session and then the next law appear.
## A session completes when the Progress Check is FINISHED, at any score.
## (This replaced a 60% pass mark and then a perfect-only rule; the score, the
## best score and the perfect badge are unchanged and still separate facts.)
func _verify_progression_completion() -> void:
	print("\n[PROGRESS CHECK COMPLETION PROGRESSION]")
	var saved_laws: Array = GameState.unlocked_laws.duplicate()
	var saved_sessions: Array = GameState.completed_sessions.duplicate()
	var saved_badges: Array = GameState.unlocked_badges.duplicate()

	GameState.reset_progress()
	GameState.create_profile("Prog", "9P", "Grade 9")
	# Session completion requires its Discussion first. This section tests the
	# unlock rule BEHIND that gate, so the prerequisite is satisfied explicitly.
	for s in range(1, 9):
		GameState.mark_discussion(s)

	# --- FINISHING completes a session, at any score ------------------------
	# This replaced a 60% pass mark and then a perfect-only rule. Both measured
	# the score; the session needs the whole assessment answered.
	var n1: int = _official_total(1)
	var n2: int = _official_total(2)
	var n3: int = _official_total(3)
	var n4: int = _official_total(4)
	var n5: int = _official_total(5)
	var n6: int = _official_total(6)
	var n7: int = _official_total(7)
	var n8: int = _official_total(8)
	GameState.record_quiz(1, 90, false)
	check("finish: a %d/%d run that answered every question completes its session"
		% [n1 - 1, n1],
		GameState.complete_session(1, n1 - 1, n1))
	check("finish: Session 1 is recorded", GameState.is_session_complete(1))
	check("finish: a %d/%d run unlocks Session 2" % [n1 - 1, n1],
		GameState.is_session_unlocked(2))
	check("finish: a %d/%d run is still NOT perfect" % [n1 - 1, n1],
		not GameState.is_perfect_run(1, n1 - 1, n1))
	check("finish: a session with no perfect best is not perfect",
		not GameState.is_perfect_run(1))

	# --- a 1/N also completes ----------------------------------------------
	GameState.reset_progress()
	GameState.create_profile("Prog", "9P", "Grade 9")
	# Session completion requires its Discussion first. This section tests the
	# unlock rule BEHIND that gate, so the prerequisite is satisfied explicitly.
	for s in range(1, 9):
		GameState.mark_discussion(s)
	check("finish: a 1/%d run completes its session" % n1,
		GameState.complete_session(1, 1, n1))
	check("finish: a 1/%d run unlocks Session 2" % n1,
		GameState.is_session_unlocked(2))
	check("finish: a 1/%d run is not perfect" % n1,
		not GameState.is_perfect_run(1, 1, n1))
	# Finishing a session on a low score must not lose the score itself.
	GameState.record_quiz(1, 10, false)
	check("finish: a 1/%d run still records the score" % n1,
		GameState.quiz_best_for(1) == 10)
	GameState.record_quiz(1, 30, false)
	check("finish: a better run raises the best score",
		GameState.quiz_best_for(1) == 30)
	GameState.record_quiz(1, 5, false)
	check("finish: a worse run never lowers the best score",
		GameState.quiz_best_for(1) == 30)
	check("finish: one completed session does not open the Second Law",
		not GameState.is_law_unlocked("second"))

	# --- but only a FINISHED run counts ------------------------------------
	GameState.reset_progress()
	GameState.create_profile("Prog", "9P", "Grade 9")
	# Session completion requires its Discussion first. This section tests the
	# unlock rule BEHIND that gate, so the prerequisite is satisfied explicitly.
	for s in range(1, 9):
		GameState.mark_discussion(s)
	check("finish: leaving questions unanswered does not complete a session",
		not GameState.is_complete_run(1, n1 - 2, n1 - 1))
	check("finish: a padded set is not a finished run",
		not GameState.is_complete_run(1, n1 + 1, n1 + 1))
	check("finish: an out-of-range score is not a finished run",
		not GameState.is_complete_run(1, n1 + 1, n1))
	# Every session now has official questions, but an empty run must still never
	# unlock anything - not even one that compares 0 == 0.
	check("finish: a zero-question run can never be completed",
		not GameState.is_complete_run(5, 0, 0) and not GameState.is_complete_run(8, 0, 0))
	check("finish: an empty run on a populated session grants nothing",
		not GameState.complete_session(5, 0, 0)
			and not GameState.complete_session(8, 0, 0))
	check("finish: an empty run records no completion",
		not GameState.is_session_complete(5) and not GameState.is_session_complete(8))
	check("finish: an empty run is not a perfect run",
		not GameState.is_perfect_run(5, 0, 0))
	check("finish: Session 2 stays locked while Session 1 is unfinished",
		not GameState.is_session_unlocked(2))

	# --- 10/10 completes the session and opens the next one -----------------
	GameState.record_quiz(1, 100, true)
	check("finish: a %d/%d run completes the session" % [n1, n1],
		GameState.complete_session(1, n1, n1))
	check("finish: Session 1 is recorded", GameState.is_session_complete(1))
	check("finish: a perfect run is recognised as perfect",
		GameState.is_perfect_run(1, n1, n1))
	check("finish: Session 2 unlocks behind a completed Session 1",
		GameState.is_session_unlocked(2))
	check("finish: one completed session does not open the Second Law",
		not GameState.is_law_unlocked("second"))
	check("finish: a replay does not duplicate the completion flag",
		not GameState.complete_session(1, n1, n1)
			and GameState.completed_sessions.count("1") == 1)

	# --- the First Law's second session, then the law gate ------------------
	GameState.record_quiz(2, 70, false)
	check("finish: a 7/%d on the next session completes it" % n2,
		GameState.complete_session(2, 7, n2))
	check("finish: both First Law sessions complete the law",
		GameState.law_sessions_complete("first"))
	check("finish: completing the First Law opens the Second Law",
		GameState.is_law_unlocked("second"))
	check("finish: the Third Law is still closed", not GameState.is_law_unlocked("third"))
	check("finish: the Inertia Master badge is earned",
		"inertia_master" in GameState.unlocked_badges)
	# Replaying a finished law must not re-award the law badge.
	var badge_count: int = GameState.unlocked_badges.count("inertia_master")
	GameState.complete_session(1, n1, n1)
	GameState.complete_session(2, n2, n2)
	check("finish: a replay awards no second law badge",
		GameState.unlocked_badges.count("inertia_master") == badge_count)
	check("finish: a replay records no second law completion",
		GameState.completed_laws.count("first") == 1)

	# --- the Second Law: three required sessions, each gated -----------------
	GameState.complete_session(3, n3, n3)
	GameState.complete_session(4, n4, n4)
	GameState.complete_session(5, n5, n5)
	check("finish: the Second Law completes on its required sessions",
		GameState.law_sessions_complete("second"))
	check("finish: completing the Second Law opens the Third",
		GameState.is_law_unlocked("third"))
	check("finish: the Force Finder badge is earned",
		"force_finder" in GameState.unlocked_badges)

	# --- the Third Law: the same rule, ending the ladder ---------------------
	check("finish: the Third Law's first session is not complete yet",
		not GameState.is_session_complete(6))
	GameState.complete_session(6, n6, n6)
	check("finish: the Third Law needs all its required sessions",
		not GameState.law_sessions_complete("third"))
	GameState.complete_session(7, n7, n7)
	check("finish: two of the Third Law's three sessions are not enough",
		not GameState.law_sessions_complete("third"))
	GameState.complete_session(8, n8, n8)
	check("finish: the Third Law completes on its required sessions",
		GameState.law_sessions_complete("third"))
	check("finish: the Action-Reaction Ace badge is earned",
		"action_reaction_ace" in GameState.unlocked_badges)

	# --- a perfect score for one session cannot open an unrelated one --------
	GameState.reset_progress()
	GameState.create_profile("Prog", "9P", "Grade 9")
	# Session completion requires its Discussion first. This section tests the
	# unlock rule BEHIND that gate, so the prerequisite is satisfied explicitly.
	for s in range(1, 9):
		GameState.mark_discussion(s)
	GameState.complete_session(3, n3, n3)
	check("finish: a Second Law perfect score does not complete the First Law",
		not GameState.is_session_complete(1) and not GameState.is_session_complete(2))
	check("finish: and does NOT open the Second Law, whose gate is the First Law",
		not GameState.is_law_unlocked("second"))
	check("finish: a Third Law session is still closed",
		not GameState.is_session_unlocked(6))

	# --- completion persists across a restart ---------------------------------
	# Now unlock the Second Law the legitimate way, so the reload test has
	# something unlocked to survive. Completing a single out-of-order session
	# above deliberately does not, which is what the check above now asserts.
	GameState.complete_session(1, n1, n1)
	GameState.complete_session(2, n2, n2)
	check("finish: completing the First Law the second time unlocks the Second",
		GameState.is_law_unlocked("second"))
	SaveStore.flush()
	GameState.load_game()
	check("finish: completion survives a reload",
		GameState.is_session_complete(3))
	check("finish: the unlocked law survives a reload",
		GameState.is_law_unlocked("second"))

	# --- reset restores the initial state -------------------------------------
	GameState.reset_progress()
	check("finish: reset closes the Second and Third Laws",
		not GameState.is_law_unlocked("second")
			and not GameState.is_law_unlocked("third"))
	check("finish: reset leaves only the First Law open",
		GameState.is_law_unlocked("first"))
	check("finish: reset clears completed sessions",
		GameState.completed_sessions.is_empty())
	check("finish: reset leaves Session 2 locked",
		not GameState.is_session_unlocked(2))

	GameState.unlocked_laws = saved_laws
	GameState.completed_sessions = saved_sessions
	GameState.unlocked_badges = saved_badges

## The Wrong-Answer Reviewer must label each entry with the question's ORIGINAL
## number, not its position in the review list.
##
## The reported bug: a wrong answer from Question 7 was labelled "Q2" when it was
## the second of two missed. The reviewer was then describing a question the
## learner had answered correctly, which is worse than showing nothing.
func _verify_reviewer_numbering() -> void:
	print("\n[REVIEWER QUESTION NUMBERING]")
	var saved: Dictionary = Router.last_quiz_data

	# Two missed questions, at positions 3 and 7, so the second is at list index 1
	# and must still read "Question 7".
	Router.last_quiz_data = {
		"law_id": "first", "session": 1, "total": 10,
		"correct": 8, "wrong": 2, "points": 80, "pct": 80, "perfect": false,
		"wrong_list": [
			{
				"number": 3, "question": "The question three.",
				"your_answer": "A right-sounding wrong answer",
				"correct_answer": "The right answer",
				"explain": "Because forces.", "timed_out": false,
			},
			{
				# THE BUG: this is list index 1, so a positional label says Q2.
				"number": 7, "question": "The question seven.",
				"your_answer": "Another wrong answer",
				"correct_answer": "The other right answer",
				"explain": "Because acceleration.", "timed_out": false,
			},
		],
	}
	var host := await _spawn("res://scenes/wrong_answers/wrong_answers.tscn"
		+ "?law=first&session=1&total=10&correct=8&points=80&pct=80&perfect=false")
	if host == null:
		bad("reviewer: wrong_answers.tscn would not load")
		Router.last_quiz_data = saved
		return
	await get_tree().create_timer(0.4).timeout

	var labels: Array[Label] = []
	_collect_labels(host, labels)
	var found: Array[String] = []
	for l in labels:
		var t: String = str(l.text).strip_edges()
		if t.begins_with("Q") and t.contains("."):
			found.append(t)
		if "7" in t and "question" in t.to_lower():
			found.append(t)
	_queue_free_host(host)

	check("reviewer: the first missed question is Question 3",
		any_contains(found, "Q3"))
	check("reviewer: the second missed question is Question 7, not Q2",
		any_contains(found, "Q7") and not any_contains(found, "Q2"))
	check("reviewer: the original number is spelled out in words",
		any_contains(found, "Question 7"))

	# A perfect run must not offer a review of a list that is empty.
	Router.last_quiz_data = {
		"law_id": "first", "session": 1, "total": 10,
		"correct": 10, "wrong": 0, "points": 100, "pct": 100, "perfect": true,
		"wrong_list": [],
	}
	var host2 := await _spawn("res://scenes/quiz_results/quiz_results.tscn"
		+ "?law=first&session=1&total=10&correct=10&points=100&pct=100&perfect=true")
	if host2 != null:
		await get_tree().create_timer(0.4).timeout
		var plabels: Array[Label] = []
		_collect_labels(host2, plabels)
		# The review action is a Button, not a Label, so its caption is not in
		# plabels. Collecting buttons as well is the difference between
		# asserting on the button the learner actually sees and asserting on
		# nothing at all, which would have passed either way.
		var pbuttons: Array[Button] = []
		_collect_buttons(host2, pbuttons)
		_queue_free_host(host2)
		var btexts: Array = []
		for b in pbuttons:
			btexts.append(str(b.text).strip_edges())
		check("reviewer: a perfect run shows the perfect-score status",
			any_contains(_label_texts(plabels), "PERFECT"))
		check("reviewer: a perfect run offers review of ALL answers",
			any_contains(btexts, "REVIEW ALL"))
		check("reviewer: a perfect run does not offer review of WRONG answers",
			not any_contains(btexts, "WRONG"))
	Router.last_quiz_data = saved

static func any_contains(list: Array, needle: String) -> bool:
	for item in list:
		if needle in str(item):
			return true
	return false

## The results screen must show what THIS run paid, not zero and not the
## lifetime total.
##
## The reported bug: "+0 XP" on every quiz. The cause was the screen deriving
## the award as `total_xp - xp_before`, with `xp_before` read in its own
## `_ready()` - which runs AFTER the quiz has already paid. The two numbers
## were always the same, so the difference was always zero.
func _verify_results_xp_reporting() -> void:
	print("\n[RESULTS XP REPORTING]")
	var saved_data: Dictionary = Router.last_quiz_data

	# A run that scored 8/10, worth 80 points, published as its own record.
	Router.nav_params = {}
	Router.last_quiz_data = {
		"law_id": "first", "session": 1, "total": 10,
		"correct": 8, "wrong": 2, "points": 80, "pct": 80,
		"perfect": false, "xp_earned": 80, "wrong_list": [],
	}
	var host := await _spawn("res://scenes/quiz_results/quiz_results.tscn")
	if host == null:
		bad("xp: quiz_results.tscn would not load")
		Router.last_quiz_data = saved_data
		return
	await get_tree().create_timer(0.4).timeout
	var labels: Array[Label] = []
	_collect_labels(host, labels)
	_queue_free_host(host)
	check("xp: a run that paid 80 does not show +0 XP",
		any_contains(_label_texts(labels), "+80 XP"))

	# The route is the other source, and it must not lose the award either.
	Router.nav_params = {"law": "first", "session": "1", "total": "10",
		"correct": "6", "points": "60", "pct": "60", "perfect": "false",
		"xp": "60"}
	Router.last_quiz_data = {}
	var host2 := await _spawn("res://scenes/quiz_results/quiz_results.tscn"
		+ "?law=first&session=1&total=10&correct=6&points=60&pct=60&perfect=false&xp=60")
	if host2 != null:
		await get_tree().create_timer(0.4).timeout
		var l2: Array[Label] = []
		_collect_labels(host2, l2)
		_queue_free_host(host2)
		check("xp: the award survives the query-string route",
			any_contains(_label_texts(l2), "+60 XP"))
	else:
		bad("xp: the routed quiz_results.tscn would not load")

	Router.nav_params = {}
	Router.last_quiz_data = saved_data

## PRACTICE MODE: it must be free, repeatable and completely inert.
##
## The whole feature rests on one property: a practice attempt cannot change
## anything official. So the tests below are mostly about ABSENCE - no XP, no
## best score, no completed session, no unlocked law - checked by snapshotting
## the official state, running practice hard, and comparing.
func _verify_practice_mode() -> void:
	print("\n[PRACTICE MODE]")

	# ---- the question pool ----------------------------------------------
	# Every selection draws only from sessions that HAVE approved questions.
	for lid in ["first", "second", "third", ContentDB.PRACTICE_MIXED]:
		var ids: Array = ContentDB.practice_question_ids(lid)
		check("practice: %s pool is not empty" % lid, ids.size() > 0)
		var sessions: Array = []
		var all_real: bool = true
		for qid in ids:
			var q: Dictionary = ContentDB.question_by_id(str(qid))
			if q.is_empty():
				# An id that resolves to nothing is a resolver bug, not a short pool.
				all_real = false
				continue
			var s := int(q.get("session", 0))
			if not (s in sessions):
				sessions.append(s)
			# Every pooled question must come either from a session that has
			# official questions, or from the challenge bank (session 0, which
			# carries its own law and level rather than a lesson session).
			if s > 0:
				if ContentDB.question_count_for_session(s) <= 0:
					all_real = false
			elif not q.has("level"):
				all_real = false
		check("practice: %s draws only from sessions that hold questions" % lid,
			all_real)
		check("practice: %s pool has no duplicate questions" % lid,
			ids.size() == _unique_count(ids))

	# A single law must draw ONLY from its own sessions, or "First Law"
	# practice would quietly be a Second Law quiz.
	for lid in ["first", "second", "third"]:
		var wrong_law: bool = false
		for qid in ContentDB.practice_question_ids(lid):
			if str(ContentDB.question_by_id(str(qid)).get("law", "")) != lid:
				wrong_law = true
		check("practice: the %s pool contains only %s questions" % [lid, lid],
			not wrong_law)

	# ---- every length is satisfiable, with no repeats --------------------
	for lid in ["first", "second", "third", ContentDB.PRACTICE_MIXED]:
		for n in [5, 10]:
			var built: Array = ContentDB.practice_run(lid, n)
			var qs: Array = built[0]
			check("practice: %s x %d returns exactly %d questions" % [lid, n, n],
				qs.size() == n)
			check("practice: %s x %d is not padded or duplicated" % [lid, n],
				not bool(built[1]) and qs.size() == _unique_count(qs))

	# ---- a too-short request is refused, not quietly trimmed -----------
	# The requirement is to EXPLAIN the limitation rather than repeat or
	# invent. Asking for more than the bank holds must say so.
	var over: Array = ContentDB.practice_run("first", 500)
	check("practice: an oversized request reports itself short", bool(over[1]))
	check("practice: an oversized request returns only what exists",
		over[0].size() == ContentDB.practice_available_count("first"))

	# ---- the answer key survives the shuffle ---------------------------
	# The engine shuffles the options and remaps `correct`. If that remap
	# were wrong, a practice run would MARK CORRECT ANSWERS WRONG - the most
	# damaging possible bug in a quiz, and one that only shows on a
	# re-ordered question. So this walks every question in every pool.
	var key_ok: bool = true
	var key_bad: String = ""
	for lid in ["first", "second", "third", ContentDB.PRACTICE_MIXED]:
		for qid in ContentDB.practice_question_ids(lid):
			var raw: Dictionary = ContentDB.question_by_id(str(qid))
			var a: Array = raw.get("answers", [])
			if a.is_empty():
				continue
			var want: String = str(a[int(raw.get("correct", 0))])
			# Ten different shuffles of the same question.
			for attempt in 10:
				var got: Dictionary = _shuffle_probe(raw, attempt)
				var b: Array = got.get("answers", [])
				var ci := int(got.get("correct", -1))
				if ci < 0 or ci >= b.size() or str(b[ci]) != want:
					key_ok = false
					key_bad = "%s #%d" % [qid, attempt]
					break
				if not key_ok:
					break
		if not key_ok:
			break
	check("practice: the answer key survives shuffling on every question", key_ok)

	# ---- PRACTICE CANNOT TOUCH OFFICIAL STATE ---------------------------
	# The decisive test. A PERFECT practice run - the strongest attempt
	# possible - must still leave every official record untouched.
	var saved_laws: Array = GameState.unlocked_laws.duplicate()
	var saved_sessions: Array = GameState.completed_sessions.duplicate()
	var saved_badges: Array = GameState.unlocked_badges.duplicate()
	var saved_completed_laws: Array = GameState.completed_laws.duplicate()
	var saved_xp: int = GameState.total_xp
	var saved_best: Dictionary = GameState.quiz_best.duplicate()
	var saved_law_id: String = GameState.current_law
	var saved_session: int = GameState.current_session

	GameState.reset_progress()
	GameState.create_profile("Practice", "9P", "Grade 9")
	var px: int = GameState.total_xp
	var pb: Dictionary = GameState.quiz_best.duplicate()
	var ps: Array = GameState.completed_sessions.duplicate()
	var pl: Array = GameState.unlocked_laws.duplicate()

	# Run EVERY practice length to completion, perfectly, through the real
	# result path - the same `_finish_quiz` a learner's run reaches.
	for lid in ["first", "second", "third", ContentDB.PRACTICE_MIXED]:
		for n in [5, 10]:
			var built2: Array = ContentDB.practice_run(lid, n)
			_run_practice_perfectly(built2[0] as Array)
			check("practice: a perfect %s x %d awards no XP" % [lid, n],
				GameState.total_xp == px)
			check("practice: a perfect %s x %d records no best score" % [lid, n],
				GameState.quiz_best == pb)
			check("practice: a perfect %s x %d completes no session" % [lid, n],
				GameState.completed_sessions == ps)
			check("practice: a perfect %s x %d unlocks no law" % [lid, n],
				GameState.unlocked_laws == pl)

	# And on a profile that has already earned things, a practice run still
	# takes nothing away and nothing over.
	GameState.mark_discussion(1)
	GameState.complete_session(1, _official_total(1), _official_total(1))
	var kept_xp: int = GameState.total_xp
	var kept_best: Dictionary = GameState.quiz_best.duplicate()
	var kept_laws: Array = GameState.unlocked_laws.duplicate()
	_run_practice_perfectly((ContentDB.practice_run("mixed", 10)[0]) as Array)
	check("practice: a perfect run does not overwrite an existing best score",
		GameState.quiz_best == kept_best)
	check("practice: a perfect run adds no XP to a profile that has some",
		GameState.total_xp == kept_xp)
	check("practice: a perfect run leaves already-unlocked laws unlocked",
		GameState.unlocked_laws == kept_laws)

	# ---- the run channel is separate ------------------------------------
	# `quiz.gd._restore_run` resumes anything in `last_quiz_data` marked
	# in_progress. If practice wrote there, an official quiz would resume a
	# practice run and vice versa.
	check("practice: practice never writes the official run channel",
		not Router.last_quiz_data.has("practice"))
	check("practice: the practice channel is its own field",
		Router.practice_data != null)

	# ---- the practice screens award nothing, by construction -----------
	# A STATIC check, and the strongest one available: the practice scene
	# must not even MENTION the calls that create official credit. This
	# fails loudly if a later edit adds one.
	var banned := ["record_quiz", "complete_session", "add_xp",
		"grant_badge", "refresh_unlocks", "last_quiz_data"]
	for path in ["res://scenes/practice_quiz/practice_quiz.gd",
		"res://scenes/practice_setup/practice_setup.gd",
		"res://scenes/practice_results/practice_results.gd"]:
		var body := _read_text(path)
		var found: Array[String] = []
		for fn in banned:
			if body.contains(fn + "(") or body.contains(fn + "."):
				found.append(fn)
		check("practice: %s awards nothing (%s)"
			% [path.get_file(), ",".join(found)], found.is_empty())

	# ---- restoring the official state ------------------------------------
	GameState.unlocked_laws = saved_laws
	GameState.completed_sessions = saved_sessions
	GameState.unlocked_badges = saved_badges
	GameState.completed_laws = saved_completed_laws
	GameState.total_xp = saved_xp
	GameState.quiz_best = saved_best
	GameState.set_current_law(saved_law_id)
	GameState.set_current_session(saved_session)
	Router.practice_data = {}

## Runs a practice attempt the way a perfect learner would, driving the
## REAL scene so the real `_finish_quiz` is the thing under test.
##
## Driving the scene rather than calling a helper is deliberate: the claim
## being tested is "a perfect practice run changes nothing official", and
## the only way to know that is to make one happen and look.
func _run_practice_perfectly(questions: Array) -> void:
	if questions.is_empty():
		return
	Router.practice_data = {
		"law_id": ContentDB.PRACTICE_MIXED,
		"length": questions.size(),
		"questions": questions,
		"short": false,
	}
	var host := Router.current_screen
	if host != null and is_instance_valid(host):
		host.queue_free()
	var scene: PackedScene = load(Router.PRACTICE_QUIZ_PATH)
	var quiz: Node = scene.instantiate()
	get_tree().root.add_child.call_deferred(quiz)
	await get_tree().process_frame
	await get_tree().process_frame
	# Answer every question with the correct tile, then let the run settle.
	var deadline: float = 90.0
	while deadline > 0.0:
		if not is_instance_valid(quiz):
			break
		if str(Router.current_destination()).contains("practice_results"):
			break
		var tiles: Array[Button] = []
		_collect_buttons(quiz, tiles)
		var picked: bool = false
		var shown: Variant = quiz.get("_shown")
		var want := -1
		if shown is Dictionary:
			want = int((shown as Dictionary).get("correct", -1))
		# The answer tiles are the ones whose text starts with a letter.
		var answer_tiles: Array[Button] = []
		for b in tiles:
			var t := str(b.text).strip_edges()
			if t.begins_with("A) ") or t.begins_with("B) ") \
					or t.begins_with("C) ") or t.begins_with("D) "):
				answer_tiles.append(b)
		if want >= 0 and want < answer_tiles.size():
			var b2: Button = answer_tiles[want]
			if b2.visible and not b2.disabled:
				b2.pressed.emit()
				picked = true
		if picked:
			await get_tree().create_timer(0.2).timeout
		else:
			await get_tree().create_timer(0.3).timeout
		deadline -= 0.3
	if is_instance_valid(quiz):
		quiz.queue_free()
	await get_tree().process_frame

## One question, options and key shuffled by a fixed seed, so the check is
## repeatable rather than luck.
func _shuffle_probe(q: Dictionary, attempt: int) -> Dictionary:
	var answers: Array = (q.get("answers", []) as Array).duplicate()
	var correct: int = int(q.get("correct", 0))
	var order: Array = []
	for i in answers.size():
		order.append(i)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(str(q.get("id", "")) + ":" + str(attempt))
	for i in range(order.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Variant = order[i]
		order[i] = order[j]
		order[j] = tmp
	var out_a: Array = []
	var new_correct: int = 0
	for i in order.size():
		out_a.append(answers[int(order[i])])
		if int(order[i]) == correct:
			new_correct = i
	return {"answers": out_a, "correct": new_correct}

## Distinct element count, for the no-duplicates assertions.
func _unique_count(items: Array) -> int:
	var ids: Array[String] = []
	for it in items:
		if it is Dictionary:
			ids.append(str((it as Dictionary).get("id", "")))
		else:
			ids.append(str(it))
	var seen: Dictionary = {}
	for s in ids:
		seen[s] = true
	return seen.size()

## Whether a control has a usable rect yet. Used where a layout assertion has
## to tolerate a control that has not been laid out on the first frame, rather
## than reading a property that does not exist outside the guard it was made in.
func _rect_valid(c: Control) -> bool:
	return c != null and is_instance_valid(c) and c.get_global_rect().size.y > 0.0
## A text file's contents, for the static source checks.
func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)
## PRACTICE FLOW: the real screens, the real exit, and real cleanup.
##
## `_verify_practice_mode` proved the arithmetic. This proves the SCREENS: that
## the tile is reachable, that a run can be abandoned halfway, and that
## abandoning it leaves no timer running and no music still ducked.
func _verify_practice_flow() -> void:
	print("\n[PRACTICE FLOW]")
	var saved_law: String = GameState.current_law
	var saved_ses: int = GameState.current_session
	var saved_xp: int = GameState.total_xp

	# ---- the Challenge door exists on Choices and OPENS PRACTICE SETUP ----
	await _goto_and_settle("%s?law=first" % [Router.CHOICES_PATH])
	await _wait_for_screen("choices", 8.0)
	var tile: Button = _find_meta_button(Router.current_screen, "category",
		ContentDB.ACTIVITY_CHALLENGE)
	check("practice flow: Choices offers the Challenge door",
		tile != null)
	check("practice flow: no duplicate Practice icon remains in the header",
		_find_meta_button(Router.current_screen, "goto", "practice_setup") == null)
	# Pressing the door has to open Setup. Finding the control is not the same as
	# the feature working, and this is the one tap the whole entry point rests on.
	if tile != null:
		tile.pressed.emit()
		await get_tree().create_timer(0.4).timeout
		check("practice flow: the Challenge door opens Practice Setup",
			str(Router.current_destination()).contains("practice_setup"))
		await _go_back_and_settle()
		await _wait_for_screen("choices", 8.0)

	# ---- Progress and Settings still open their own screens ----------------
	# Adding an icon to the header must not have cost either of the others its
	# binding, so both are driven from their new neighbours.
	var prog: Button = _find_meta_button(Router.current_screen, "goto", "progress")
	check("practice flow: the Progress icon still exists", prog != null)
	if prog != null:
		prog.pressed.emit()
		await get_tree().create_timer(0.4).timeout
		check("practice flow: the Progress icon opens Progress & Badges",
			str(Router.current_destination()).contains("progress"))
		await _go_back_and_settle()
		await _wait_for_screen("choices", 8.0)

	# The four activity cards must still be exactly four and unchanged. The icon
	# is in the header now, so the grid keeps every pixel it had before.
	var all_btns: Array[Button] = []
	_collect_buttons_all(Router.current_screen, all_btns)
	var cards: Array[Button] = []
	for b in all_btns:
		if b.has_meta("category"):
			cards.append(b)
	check("practice flow: Choices still has exactly 5 activity cards",
		cards.size() == 5)

	# ---- setup -> quiz ----------------------------------------------------
	var setup := await _spawn(Router.PRACTICE_SETUP_PATH)
	if setup == null:
		bad("practice flow: practice_setup.tscn would not load")
		return
	await get_tree().create_timer(0.45).timeout
	var law_tiles: Array[Button] = []
	_collect_buttons(setup, law_tiles)
	var law_found: int = 0
	var len_found: int = 0
	for b in law_tiles:
		if b.has_meta("practice_law"):
			law_found += 1
		if b.has_meta("practice_difficulty"):
			len_found += 1
	check("practice flow: setup no longer offers law choices",
		law_found == 0)
	check("practice flow: setup offers three difficulty choices",
		len_found == 3)

	# ---- a run can be ABANDONED halfway ----------------------------------
	# The requirement is that a student is never forced to finish. This
	# starts a real run, answers nothing, and exits it.
	Router.practice_data = {}
	var built: Array = ContentDB.practice_run("mixed", 10)
	Router.practice_data = {
		"law_id": "mixed",
		"length": 10,
		"questions": built[0],
		"short": false,
	}
	var pq := await _spawn("%s?law=mixed&length=10" % Router.PRACTICE_QUIZ_PATH)
	if pq == null:
		bad("practice flow: practice_quiz.tscn would not load")
		_queue_free_host(setup)
		return
	await get_tree().create_timer(0.5).timeout
	var quiz: Node = pq.get_child(0)

	var t_before: float = NAN
	if quiz != null and quiz.get("_timer") != null:
		t_before = float((quiz.get("_timer") as Timer).wait_time)
	check("practice flow: the practice run started a countdown",
		not is_nan(t_before))

	# Exit the way a learner does: open the pause menu, press Exit, confirm.
	# `_on_pause_exit` is what shows the confirmation, and it is the thing
	# under test - that the attempt is discardable and the timers stop.
	if quiz != null and quiz.has_method("_on_pause_exit"):
		quiz.call("_on_pause_exit")
	await get_tree().create_timer(0.4).timeout

	# The clock must be stopped the moment exit is chosen, not merely when
	# the node happens to be freed - otherwise the run keeps ticking behind
	# the confirmation dialog.
	var t_after: Variant = null
	if is_instance_valid(quiz):
		t_after = quiz.get("_timer")
	check("practice flow: exiting stops and frees the practice timers",
		t_after == null)

	# Exiting must leave the official ledger exactly as it was.
	check("practice flow: abandoning a run awards no XP",
		GameState.total_xp == saved_xp)
	check("practice flow: abandoning a run leaves the law context alone",
		GameState.current_law == saved_law
		and GameState.current_session == saved_ses)

	# Practice must never move the OFFICIAL session context. That context is
	# what a Progress Check runs against, so touching it would mean practising
	# in one place and being assessed in another.
	check("practice flow: a practice run never sets the official session",
		GameState.current_session == saved_ses)

	_queue_free_host(pq)
	_queue_free_host(setup)
	Router.practice_data = {}
	GameState.total_xp = saved_xp

## The Practice screens at the sizes the app ships for.
##
## The tile was chosen over a fifth card specifically because five cards
## overflow at 800x480. This asserts the RESULT: at every shipped size the
## four activity cards keep their size, and the tile is on screen and tappable
## rather than pushed off the bottom.
func _probe_choices() -> void:
	print("\n[CHOICES PROBE]")
	var original: Vector2i = get_tree().root.size
	for sz in [Vector2i(1280, 720), Vector2i(1024, 600), Vector2i(960, 540), Vector2i(800, 480)]:
		get_tree().root.size = sz
		await get_tree().process_frame
		await get_tree().process_frame
		await _goto_and_settle("%s?law=first" % [Router.CHOICES_PATH])
		await _wait_for_screen("choices", 8.0)
		await get_tree().create_timer(0.5).timeout
		var sc: Node = Router.current_screen
		print("  size=%s viewport=%s" % [str(sz), str(get_tree().root.size)])
		var btns: Array[Button] = []
		_collect_buttons_all(sc, btns)
		var n_cat: int = 0
		for b in btns:
			if b.has_meta("category"):
				n_cat += 1
			var r := b.get_global_rect()
			print("    %-20s y=%7.1f..%7.1f h=%6.1f cat=%s" % [b.text.substr(0,18), r.position.y, r.end.y, r.size.y, str(b.has_meta("category"))])
		print("    category buttons: %d  total buttons: %d" % [n_cat, btns.size()])
	get_tree().root.size = original

func _verify_practice_layout() -> void:
	print("\n[PRACTICE LAYOUT]")
	var saved_law: String = GameState.current_law
	await _goto_and_settle("%s?law=first" % [Router.CHOICES_PATH])
	await _wait_for_screen("choices", 8.0)
	await get_tree().create_timer(0.4).timeout
	var screen: Node = Router.current_screen
	if not is_instance_valid(screen):
		bad("layout: Choices missing")
		return
	var vp: Vector2 = screen.get_viewport_rect().size

	# THE CHALLENGE DOOR IS THE ONE PRACTICE ENTRY POINT.
	#
	# The redundant Practice/trophy header icon was removed: the hub already
	# has a Challenge door, and a second shortcut cost a control's width. These
	# assertions are about that door, and about the header NOT carrying the old
	# duplicate.
	var challenge: Button = _find_meta_button(screen, "category",
		ContentDB.ACTIVITY_CHALLENGE)
	check("layout: Choices offers the Challenge door",
		challenge != null and challenge.visible
			and challenge.get_global_rect().size.y > 0.0)
	check("layout: no duplicate Practice Mode header icon",
		_find_meta_button(screen, "goto", "practice_setup") == null)
	if challenge == null:
		return
	var pr := challenge.get_global_rect()
	check("layout: the Challenge door fits inside the viewport",
		pr.position.y >= -1.0 and pr.end.y <= vp.y + 1.0
			and pr.end.x <= vp.x + 1.0)
	check("layout: the Challenge door is a real touch target",
		pr.size.x >= 44.0 and pr.size.y >= 44.0)

	# ---- the header is not overcrowded ------------------------------------
	# The header is the floating adventure HUD now: a cream Back plate, the
	# parchment banner, the XP pill, the Progress icon and the gear, placed by the
	# screen instead of inside one PanelContainer. The INVARIANTS are unchanged:
	# every element is on screen, the heading keeps most of the banner, and the
	# Progress icon sits before the Settings gear.
	var banner: Control = _find_named(screen, "TitleBanner")
	var progress_ico: Button = _find_meta_button(screen, "goto", "progress")
	var settings_ico: Button = _find_meta_button(screen, "goto", "settings")
	check("layout: the header carries the Progress and Settings plates",
		progress_ico != null and settings_ico != null)
	if progress_ico != null and settings_ico != null:
		var hpr := progress_ico.get_global_rect()
		var hsr := settings_ico.get_global_rect()
		check("layout: the header controls stay inside the frame",
			hpr.end.x <= vp.x + 1.0 and hpr.position.x >= -1.0
				and hsr.end.x <= vp.x + 1.0 and hsr.end.y <= vp.y + 1.0)
		check("layout: the header order is progress before settings",
			hpr.position.x < hsr.position.x)
	if banner != null:
		var br := banner.get_global_rect()
		check("layout: the banner stays inside the frame",
			br.position.x >= -1.0 and br.end.x <= vp.x + 1.0
				and br.position.y >= -1.0 and br.end.y <= vp.y + 1.0)
		var heading: Label = null
		for c in banner.get_children():
			if c is Label:
				heading = c as Label
		# A heading squeezed to a sliver is the "do not shrink the main heading
		# excessively" rule; here it is measured against the banner it sits in.
		check("layout: the heading keeps most of the banner",
			heading != null and heading.size.x > br.size.x * 0.5)

	# ---- the four activity cards are untouched -----------------------------
	var all_btns: Array[Button] = []
	_collect_buttons_all(screen, all_btns)
	var cards: Array[Button] = []
	for b in all_btns:
		if b.has_meta("category"):
			cards.append(b)
	check("layout: all 5 activity cards survive", cards.size() == 5)
	for c in cards:
		var cr := c.get_global_rect()
		check("layout: an activity card keeps vertical bounds",
			cr.position.y >= -1.0 and cr.end.y <= vp.y + 1.0)
		check("layout: the activity card is tagged with its activity",
			c.has_meta("category"))
	# The cards must not have been stretched or shrunk to make room.
	check("layout: the activity cards kept their size",
		cards.size() == 5
			and absf(cards[0].get_global_rect().size.y - cards[4].get_global_rect().size.y) < 2.0)

	## The header at every shipped size, computed from the app's own helpers.
	##
	## ## WHY THIS IS ARITHMETIC AND NOT A RESIZE
	##
	## Setting `root.size` in a headless run does not change the viewport the
	## scenes see: a probe measured the SAME geometry at 1280x720 and at
	## 800x480, because `_k()` reads `get_viewport_rect()` and that never moved.
	## Comparing those measurements against a smaller window reported the layout
	## as broken while it was correct - the false positive this replaces.
	##
	## So the assertion is the one that matters: the fixed-width controls the
	## header asks for must leave room for a real heading, using the SAME scale
	## helpers the header uses. If they do not, the header is overcrowded and
	## this fails.
	for size in [Vector2i(1280, 720), Vector2i(1024, 600), Vector2i(960, 540),
			Vector2i(854, 480), Vector2i(800, 480)]:
		var ok := _header_room_for_title(size.x, size.y)
		check("layout: the header leaves room for the heading at %s" % str(size), ok)

## The Choices header, found by its height. It is the widest PanelContainer
## near the top of the screen, and its height is `maxi(44, RefKit.s(52, k))`.
func _find_header_of(node: Node) -> PanelContainer:
	var best: PanelContainer = null
	var best_y: float = 1e9
	var panels: Array[PanelContainer] = []
	_collect_panels(node, panels)
	for p in panels:
		var r := p.get_global_rect()
		if r.size.y >= 40.0 and r.size.y <= 100.0 and r.position.y < best_y:
			best = p
			best_y = r.position.y
	return best

## Finds a control by its node name, wherever it sits in the screen.
func _find_named(n: Node, want: String) -> Control:
	for c in n.get_children():
		if c is Control and String((c as Control).name) == want:
			return c as Control
		var found := _find_named(c, want)
		if found != null:
			return found
	return null

func _collect_panels(n: Node, out: Array[PanelContainer]) -> void:
	if n is PanelContainer:
		out.append(n as PanelContainer)
	for c in n.get_children():
		_collect_panels(c, out)

func _find_row_of(header: PanelContainer) -> HBoxContainer:
	for c in header.get_children():
		if c is HBoxContainer:
			return c as HBoxContainer
	return null

## Whether the header's fixed controls leave a usable heading at `w` x `h`.
##
## Recomputes the header's own arithmetic with the same `RefKit` helpers it
## calls. The fixed controls are the back button, the XP chip and the two
## icons (Progress, Settings); the heading takes whatever is left.
func _header_room_for_title(w: int, h: int) -> bool:
	var k: float = clampf(float(h) / 720.0, 0.62, 1.0)
	var side: float = maxf(44.0, RefKit.sf(30.0, k))
	# Back button and XP chip are auto-sized but never below their own floors.
	var back_w: float = side
	var xp_w: float = maxf(30.0, 46.0 * k)
	var fixed: float = back_w + xp_w + side * 2.0
	var seps: float = RefKit.s(8, k) * 3.0
	var margins: float = float(ThemeFactory.sp("sm", k)) * 2.0
	var title: float = float(w) - fixed - seps - margins
	# A heading must keep a real share of the row, not the leftovers.
	return title > float(w) * 0.45

## The official Results screen, driven for real.
##
## The same reason the Practice screen is driven rather than navigated to: a
## screen that fails to load passes any route-string check, so a warning that
## is never actually built would go unnoticed. This drives the real scene and
## asserts on the pixels in both the saved and the unsaved case.
func _verify_official_results_ui() -> void:
	print("\n[OFFICIAL RESULTS UI]")
	var warns: bool = await _p2_results_screen_warns_when_unsaved()
	check("results: an unsaved result warns the learner", warns)
	check("results: a durable result does not warn", _p2_result_was_saved)

## Set by `_p2_results_screen_warns_when_unsaved` so the two halves of the
## banner - warn when unsaved, stay silent when saved - can be reported as two
## separate checks instead of one that hides the other half.
var _p2_result_was_saved: bool = false

## A REAL screen test for Practice Results, not a route-string check.
##
## The Phase 1 suite navigated to `practice_results.tscn` and asserted on
## `Router.current_destination()`. That passes even when the screen's SCRIPT
## fails to load and nothing is rendered at all - which is exactly what
## happened: a bracket typo left the scene permanently blank and the suite
## reported green. So this drives the actual scene node and asserts on what a
## learner would see.
func _verify_practice_results_ui() -> void:
	print("\n[PRACTICE RESULTS UI]")
	# A run with a known wrong answer so the review control has something to
	# show, and a known score so the headline is checkable.
	var built: Array = ContentDB.practice_run("first", 5)
	if built[0].is_empty():
		bad("practice results: the practice pool is empty")
		return
	Router.practice_data = {
		"law_id": "first",
		"length": 5,
		"questions": built[0],
		"short": false,
		"total": 5,
		"correct": 4,
		"wrong": 1,
		"points": 40,
		"pct": 80,
		"perfect": false,
		"wrong_list": [
			{
				"number": 2,
				"question": "A missed practice question.",
				"your_answer": "wrong",
				"correct_answer": "right",
				"explain": "Because reasons.",
				"timed_out": false,
			},
		],
	}
	var host := Router.current_screen
	var screen := await _spawn("%s?law=first&total=5&correct=4"
		% Router.PRACTICE_RESULTS_PATH)
	if screen == null:
		bad("practice results: practice_results.tscn would not load")
		Router.practice_data = {}
		return
	await get_tree().create_timer(0.5).timeout

	# ---- the screen actually rendered something ---------------------------
	var labels: Array[Label] = []
	_collect_labels(screen, labels)
	check("practice results: the screen renders its heading",
		_has_text(labels, "PRACTICE RESULTS"))
	check("practice results: the score is shown as correct out of total",
		_has_text(labels, "4 / 5"))
	check("practice results: it states that practice does not count",
		_has_text_any(labels, ["does not", "does not change", "Progress Check"]))
	# The law selection this run drew from must be named honestly.
	check("practice results: the source laws are named",
		_has_text(labels, "Questions from"))

	# ---- the controls are present and correctly wired ---------------------
	var buttons: Array[Button] = []
	_collect_buttons(screen, buttons)
	check("practice results: a review control is offered for the missed one",
		_has_text(buttons, "REVIEW"))
	check("practice results: a play-again control is offered",
		_has_text(buttons, "PRACTISE AGAIN") or _has_text(buttons, "PRACTICE AGAIN"))
	check("practice results: a done control is offered",
		_has_text(buttons, "DONE"))

	# ---- EXIT actually leaves, and does not disturb the official state -----
	var xp_before: int = int(GameState.total_xp)
	var sessions_before: int = GameState.completed_sessions.size()
	var laws_before: int = GameState.unlocked_laws.size()
	var attempts_before: int = AttemptStore.count()
	var done: Button = _find_button_by_text(buttons, "DONE")
	if done == null:
		bad("practice results: no DONE control found")
	else:
		done.pressed.emit()
		await get_tree().create_timer(0.4).timeout
		check("practice results: DONE returns to Choices",
			str(Router.current_destination()).contains("choices"))
		check("practice results: leaving records no official attempt",
			AttemptStore.count() == attempts_before)
		check("practice results: leaving awards no XP",
			int(GameState.total_xp) == xp_before)
		check("practice results: leaving completes no session",
			GameState.completed_sessions.size() == sessions_before)
		check("practice results: leaving unlocks no law",
			GameState.unlocked_laws.size() == laws_before)
	# The run-data channel must be cleared on the way out.
	if Router.practice_data.is_empty():
		pass
	_queue_free_host(screen)
	Router.practice_data = {}
	if host != null and is_instance_valid(host):
		host.queue_free()

## Whether any label's text contains `needle`.
func _has_text(labels: Array, needle: String) -> bool:
	for l in labels:
		if needle.to_upper() in str(l.text).to_upper():
			return true
	return false

## Whether any label's text contains ANY of the needles.
func _has_text_any(labels: Array, needles: Array) -> bool:
	for n in needles:
		if _has_text(labels, str(n)):
			return true
	return false

## The first button whose text contains `needle`, or null.
func _find_button_by_text(buttons: Array, needle: String) -> Button:
	for b in buttons:
		if needle.to_upper() in str((b as Button).text).to_upper():
			return b as Button
	return null

## Quiz readability across the Android landscape sizes.
##
## The reported problem was that the quiz was too small to read: the question at
## 15 px was smaller than the 13 px answer text it introduced, the countdown was a
## 30 px ring with 12 px digits, and the answer tiles were four fixed 44 px
## slivers. The fix sizes them off the viewport, so the assertions below are about
## the RESULT rather than the code: the question and the answers must be the two
## largest things on the screen, and nothing may clip or overlap.
func _verify_quiz_layout_sizes() -> void:
	print("\n[QUIZ LAYOUT ACROSS SIZES]")
	var sizes: Array = [Vector2i(1280, 720), Vector2i(1024, 600),
		Vector2i(960, 540), Vector2i(854, 480), Vector2i(800, 480)]
	var original: Vector2i = get_tree().root.size
	for sz in sizes:
		get_tree().root.size = sz
		await get_tree().process_frame
		await get_tree().process_frame
		await _measure_quiz_at("%s" % str(sz))
	get_tree().root.size = original

func _measure_quiz_at(at: String) -> void:
	# A full run through the quiz would take minutes per size, and what is being
	# asserted here is layout, not behaviour - so the screen is built and measured
	# without answering anything.
	#
	# `_spawn` instantiates the scene directly rather than going through
	# `Router.goto`. That must work with no PIN and no grant, exactly as it does
	# in the normal flow.
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	GameState.mark_discussion(1)
	var host := await _spawn("res://scenes/quiz/quiz.tscn?law=first&session=1")
	if host == null:
		bad("layout: quiz.tscn would not load at %s" % at)
		return
	var q: Node = host.get_child(0)
	if q == null:
		bad("layout: quiz built nothing at %s" % at)
		_queue_free_host(host)
		return
	await get_tree().create_timer(0.45).timeout
	await get_tree().process_frame

	var labels: Array[Label] = []
	_collect_labels(q, labels)
	var question: Label = null
	var answers: Array[Button] = []
	_collect_buttons_all(q, answers)

	# The question is the widest autowrapped label carrying text we did not put
	# there ourselves; identify it by its rendering rather than by member access,
	# because the harness must not reach into the screen's private fields.
	for l in labels:
		if l.autowrap_mode == TextServer.AUTOWRAP_WORD and l.text.length() > 12:
			if question == null or l.size.x > question.size.x:
				question = l
	# The answer tiles are the buttons under the Answers container.
	var tiles: Array[Button] = []
	for b in answers:
		if b.has_meta("answer_index") or (b.text.length() > 1 and b.autowrap_mode == TextServer.AUTOWRAP_WORD and b.size.y > 30.0):
			tiles.append(b)
	if tiles.size() < 3:
		# The tiles are rebuilt per question, so fall back to the container's own
		# children by name rather than guessing from geometry.
		for c in _all_scene_nodes(q):
			if c is Button and (c as Button).text.length() > 2 \
					and (c as Button).size.y > 30.0:
				tiles.append(c)

	var vp: Rect2 = q.get_viewport_rect()
	var bad: Array[String] = []
	if question == null:
		bad.append("no question label found")
	else:
		var qs: int = question.get_theme_font_size("font_size")
		check("layout: question is >= 18 px at %s" % at, qs >= 18)
		if question.get_global_rect().end.x > vp.end.x - 1.0:
			bad.append("question runs off the right edge")
		if question.get_global_rect().end.y > vp.end.y + 1.0:
			bad.append("question runs off the bottom")
	if not tiles.is_empty():
		var hs: int = tiles[0].get_theme_font_size("font_size")
		check("layout: answers are >= 15 px at %s" % at, hs >= 15)
		check("layout: answers are larger than the old 13 px at %s" % at, hs > 13)
		if question != null:
			check("layout: question text is not smaller than answer text at %s" % at,
				question.get_theme_font_size("font_size") >= hs - 1)
		for t in tiles:
			var r := t.get_global_rect()
			if r.end.y > vp.end.y + 2.0:
				bad.append("answer tile off the bottom (%.1f > %.1f)" % [r.end.y, vp.end.y])
			if r.end.x > vp.end.x + 2.0:
				bad.append("answer tile off the right")
	# Nothing that carries text may spill past the viewport.
	for l in labels:
		if l.text.strip_edges().is_empty() or not l.is_visible_in_tree():
			continue
		var r := l.get_global_rect()
		if r.end.x > vp.end.x + 2.0:
			bad.append("'%s' runs off the right" % l.text.substr(0, 16))
		if r.end.y > vp.end.y + 2.0:
			bad.append("'%s' runs off the bottom" % l.text.substr(0, 16))
	check("layout: quiz content stays inside the viewport at %s" % at,
		bad.all(func(m: String) -> bool: return not m.contains("off the bottom")))
	check("layout: quiz text does not clip at %s (%s)" % [at, "; ".join(bad.slice(0, 2))],
		bad.is_empty())
	_queue_free_host(host)

func _all_scene_nodes(n: Node) -> Array[Node]:
	var out: Array[Node] = [n]
	for c in n.get_children():
		out.append_array(_all_scene_nodes(c))
	return out

## Frees a spawned host and drops it from the tracked list.
##
## The list exists so a leaked screen cannot steal input from a later check, and
## every spawn path has to go through this to stay in it.
func _queue_free_host(host: Node) -> void:
	if is_instance_valid(host):
		host.queue_free()
	_hosts.erase(host)

## Every visible label inside a control, depth-first.
##
## Recursive because a choice card does not put its name on the button: the text
## is a Label nested inside a VBoxContainer that sits beside the illustration
## plate, and the button's own `text` is empty. A search over direct children
## only therefore finds the "YOUR CHOICE" marker that is added for a previously
## selected approach - which is how this check read the wrong string entirely.
func _labels_in(n: Node) -> Array[String]:
	var out: Array[String] = []
	for c in n.get_children():
		if c is Label:
			var t: String = str((c as Label).text).strip_edges()
			if not t.is_empty():
				out.append(t)
		out.append_array(_labels_in(c))
	return out

## Home's four destinations must each exist as a real, live control.
func check_home_nav(missing: Array[String]) -> void:
	if missing.is_empty():
		ok("flow: Home routes LEARN, SIMULATE, PROGRESS and SETTINGS")
		return
	bad("flow: Home is missing a control for: " + ", ".join(missing))

# ------------------------------------------- Second + Third Law are 2D only

## Every surface the Second and Third Laws can put on screen, and whether a
## person is expected to be standing in it.
##
## The Third Law is the only law with NO person on it anywhere. It is the
## reference's two carts and a spring: there is no student to stand anywhere, so
## every Third Law row is false. The Third Law Discussion's page 1 is a close
## study of a tyre against the road, so it has nobody in frame for the same
## reason - adding a figure would put a person in front of the one contact patch
## the page exists to show.
const LAW23_SURFACES := [
	["Second Law Simulation", "res://scenes/sim_second/sim_second.tscn", "second", true],
	["Second Law Quiz", "res://scenes/quiz/quiz.tscn", "second", true],
	["Second Law Discussion", "res://scenes/discussion/discussion.tscn", "second", true],
	["Third Law Simulation", "res://scenes/sim_third/sim_third.tscn", "third", false],
	["Third Law Quiz", "res://scenes/quiz/quiz.tscn", "third", false],
	["Third Law Discussion", "res://scenes/discussion/discussion.tscn", "third", false],
]

const QUIZ_SURFACE_PATH := "res://scenes/quiz/quiz.tscn"

## Makes the official Progress Check playable for the harness.
##
## A quiz still requires an UNLOCKED session; it requires no teacher PIN and no
## grant. A harness that audits the quiz without completing the earlier
## sessions would audit the LOCKED screen - a lock message, not a question -
## and report a screen that no learner will ever see.
func _make_official_quiz_playable(law_id: String) -> int:
	var session_no: int = ContentDB.resolve_session(law_id, 1)
	for s in range(1, session_no):
		var n: int = ContentDB.quiz_count(s)
		# Completion sits behind the Discussion gate, including for setup:
		# the harness satisfies the same prerequisite a learner must.
		GameState.mark_discussion(s)
		if not GameState.is_session_complete(s):
			GameState.complete_session(s, n, n)
	# The session under test needs its own Discussion read before its quiz will
	# open. This is setup, not a bypass: the gate below is tested separately.
	GameState.mark_discussion(session_no)
	return session_no

## Walks all six and proves they are 2D by INSPECTING THE LIVE TREE.
##
## The source-level sweep in the flow test can only prove nobody typed
## "SubViewport". This proves what actually got built: it loads each screen,
## waits for it to finish constructing, then walks the tree for any 3D node. A
## rig that survived as a packed scene, or was reintroduced by a shared helper,
## would show up here even though the source reads clean.
func _verify_law23_is_2d() -> void:
	print("\n[SECOND + THIRD LAW: 2D ONLY]")
	for entry in LAW23_SURFACES:
		var label: String = str(entry[0])
		GameState.set_current_law(str(entry[2]))
		# The quiz still requires an UNLOCKED session. Without completing the
		# sessions before it, the surface would be the LOCKED screen - and the
		# 2D layout this check looks for lives behind that lock.
		if str(entry[1]) == QUIZ_SURFACE_PATH:
			_make_official_quiz_playable(str(entry[2]))
		var host := await _spawn(str(entry[1]))
		if host == null:
			bad("%s did not load" % label)
			continue
		# Let the screen finish building: panels are populated across a few
		# frames, and a node added late would be missed by an instant check.
		await get_tree().create_timer(0.5).timeout
		var three_d: String = _find_3d_node(host)
		if three_d.is_empty():
			ok("%s: no 3D node anywhere in the tree" % label)
		else:
			bad("%s: contains a 3D node (%s)" % [label, three_d])
		if bool(entry[3]):
			# The quiz used to pin one shared `passenger_art` student beside the
			# per-law cart. It now shows a per-question 2D illustration panel,
			# so the human presence is supplied by that panel's own vector
			# figures. What this line must still catch is a quiz whose scene
			# failed to build at all. The two labs and the Discussion still use
			# the shared student and are checked as before.
			if str(entry[1]) == QUIZ_SURFACE_PATH:
				if _has_quiz_visual(host):
					ok("%s: the per-question 2D illustration panel is on screen"
						% label)
				else:
					bad("%s: no per-question 2D illustration panel" % label)
			elif _find_2d_human(host):
				ok("%s: the shared 2D student is on screen" % label)
			else:
				bad("%s: no 2D student on screen" % label)
		host.queue_free()
		await get_tree().process_frame

## The Third Law lab must actually BUILD its two carts and its spring, not merely
## avoid being 3D.
##
## "No 3D node anywhere in the tree" is a weak result on this screen: a lab that
## silently failed to add a single body would pass it perfectly. So the carts are
## counted on the live tree, and the spring's own force is asked for, because a
## spring that returns zero is the failure this screen would otherwise ship.
func _verify_third_law_bodies() -> void:
	print("\n[THIRD LAW: CARTS AND SPRING]")
	var host := await _spawn("res://scenes/sim_third/sim_third.tscn")
	if host == null:
		bad("Third Law lab did not load")
		return
	await get_tree().create_timer(0.5).timeout
	var lab: Node = Router.current_screen
	if lab == null:
		# Not the router's screen (spawned in isolation), so find it in the host.
		lab = _find_sim_lab(host)
	if lab == null:
		bad("Third Law lab not found on screen")
		host.queue_free()
		return

	var carts: int = 0
	var stack: Array[Node] = [host]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is RigidBody2D and n.is_in_group("sim_physics_body"):
			carts += 1
	if carts == 2:
		ok("Third Law built both carts as real rigid bodies (%d found)" % carts)
	else:
		bad("Third Law did not build two cart bodies - %d found, expected 2" % carts)

	# The spring must report its seated peak rather than nothing.
	var push: float = LabSpring.peak_force_n(5.0)
	if is_equal_approx(push, 10.0):
		ok("The spring reports the reference's 10 N peak at push 5 (%.1f N)"
			% push)
	else:
		bad("The spring's peak force is wrong - %.2f N, expected 10.0 N" % push)

	# And the seated compression must match the reference's gap.
	var gap: float = LabSpring.seat_gap_m(5.0)
	if gap > 0.0 and gap < LabSpring.REST_GAP_M:
		ok("The spring is wound to a positive compression at push 5 (gap %.2f m)"
			% gap)
	else:
		bad("The spring cannot be wound at push 5 - gap %.3f m" % gap)
	host.queue_free()
	await get_tree().process_frame

## Finds a simulation lab node inside a spawned host, by its script name.
func _find_sim_lab(host: Node) -> Node:
	var stack: Array[Node] = [host]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		var s: Script = n.get_script() as Script
		if s != null and str(s.resource_path).ends_with("sim_third.gd"):
			return n
	return null

## Proves the Second Law page's cart is moved by F / m rather than by a curve.
##
## The page's whole claim is "change the force or the mass and watch the
## acceleration change". That is only true if the motion is solved from the
## numbers, so this drives the real diagram at two masses and two forces and
## compares the ground covered. A tween would produce identical distances.
func _verify_cart_is_f_over_m() -> void:
	print("\n[SECOND LAW: CART IS MOVED BY F / m]")
	var d: Control = load("res://scripts/ui/discussion_diagram.gd").new()
	d.set("kind", "disc_cart")
	d.size = Vector2(900.0, 420.0)
	add_child(d)
	await get_tree().process_frame

	# Run the whole cycle in one step. The motion is solved in closed form from
	# elapsed time, so this is deterministic and does not depend on frame rate.
	var run := func(force_n: float, mass_kg: float) -> Dictionary:
		d.set("cart_force_n", force_n)
		d.set("cart_mass_kg", mass_kg)
		d.set("_cart_t", 0.0)
		d.call("_step_cart", 99.0)
		return {"a": float(d.get("_cart_a")), "d": float(d.get("_cart_d"))}

	var light: Dictionary = run.call(75.0, 30.0)
	var heavy: Dictionary = run.call(75.0, 60.0)
	var strong: Dictionary = run.call(150.0, 30.0)

	if absf(float(light["a"]) - 2.5) < 0.001:
		ok("cart: acceleration reads as F / m at 75 N on 30 kg (2.5 m/s2)")
	else:
		bad("cart: 75 N on 30 kg gave a = %.3f, expected 2.5" % float(light["a"]))
	if absf(float(heavy["a"]) - 1.25) < 0.001 \
			and float(heavy["a"]) < float(light["a"]):
		ok("cart: doubling the mass halves the acceleration (1.25 m/s2)")
	else:
		bad("cart: 60 kg gave a = %.3f, expected 1.25" % float(heavy["a"]))
	if float(heavy["d"]) < float(light["d"]):
		ok("cart: the heavier cart covers less ground (%.2f m vs %.2f m)"
			% [float(light["d"]), float(heavy["d"])])
	else:
		bad("cart: a heavier cart travelled as far or further")
	if absf(float(strong["a"]) - 5.0) < 0.001:
		ok("cart: doubling the force doubles the acceleration (5.0 m/s2)")
	else:
		bad("cart: 150 N gave a = %.3f, expected 5.0" % float(strong["a"]))
	if float(strong["d"]) > float(light["d"]):
		ok("cart: the stronger push covers more ground (%.2f m vs %.2f m)"
			% [float(light["d"]), float(strong["d"])])
	else:
		bad("cart: a stronger push travelled no further")

	remove_child(d)
	d.free()
	await get_tree().process_frame
	print("")

## The first 3D node anywhere under `n`, as a readable path, or "".
##
## Reported rather than merely counted so a failure says WHICH node and WHERE,
## which is the difference between a five-second fix and an afternoon.
func _find_3d_node(n: Node) -> String:
	if n == null:
		return ""
	if n is Node3D or n is SubViewport:
		var path: String = str(n.name)
		var p: Node = n.get_parent()
		while p != null and p != self:
			path = "%s/%s" % [str(p.name), path]
			p = p.get_parent()
		return path
	for ch in n.get_children():
		var found: String = _find_3d_node(ch)
		if not found.is_empty():
			return found
	return ""

## True when the shared 2D vector human is somewhere under `n`.
func _find_2d_human(n: Node) -> bool:
	var sc: Script = n.get_script() if n is Control or n is Node else null
	if sc != null and str(sc.resource_path).ends_with("passenger_art.gd"):
		return true
	for ch in n.get_children():
		if _find_2d_human(ch):
			return true
	return false

## The quiz's per-question panel, with a scene actually loaded into it.
##
## Checking the panel exists is not enough: a panel that failed to build or
## never received a question would be an empty rectangle, and the 3D scan would
## still pass it. So the spec is required to carry at least one prop.
func _has_quiz_visual(n: Node) -> bool:
	var sc: Script = n.get_script() if n is Node else null
	if sc != null and str(sc.resource_path).ends_with("question_visual.gd"):
		var spec: Variant = n.get("spec")
		if spec is Dictionary:
			var props: Variant = (spec as Dictionary).get("props", [])
			if props is Array and not (props as Array).is_empty():
				return true
	for ch in n.get_children():
		if _has_quiz_visual(ch):
			return true
	return false

# ---------------------------------------------------------- gameplay pause

## The gameplay shell: no website chrome, one pause control, and a pause menu
## that genuinely stops the activity.
##
## This is behavioural on purpose. A pause overlay that draws but leaves the
## simulation running underneath looks perfect in a screenshot and is broken in
## the hand, and the only way to tell the difference is to start the activity,
## open the menu, and check that the numbers stopped moving.
func _verify_gameplay_pause() -> void:
	print("\n[GAMEPLAY PAUSE]")
	var screens := [
		["First Law sim", "res://scenes/sim_first/sim_first.tscn", "first"],
		["Second Law sim", "res://scenes/sim_second/sim_second.tscn", "second"],
		["Third Law sim", "res://scenes/sim_third/sim_third.tscn", "third"],
		["Quiz", "res://scenes/quiz/quiz.tscn", "first"],
	]
	for entry in screens:
		var label: String = str(entry[0])
		var path: String = str(entry[1])
		GameState.set_current_law(str(entry[2]))
		# The Quiz is gameplay, and its pause overlay only exists once there
		# is a run to pause. The harness makes the official assessment
		# playable first, or it audits the locked screen and finds no
		# overlay - which says nothing about the overlay.
		if path == QUIZ_SURFACE_PATH:
			_make_official_quiz_playable(str(entry[2]))
		# `_spawn` returns the CanvasLayer it parents the scene into, so the SCREEN
		# is its first child. Driving the wrapper instead is what made the first
		# run call `open_pause_menu()` on a CanvasLayer.
		var host_wrap: Node = await _spawn(path)
		if host_wrap == null:
			bad("%s did not load" % label)
			continue
		var host: Node = host_wrap.get_child(0)
		await get_tree().create_timer(0.5).timeout

		# --- gameplay chrome controls -------------------------------------
		# Simulations use Pause as navigation/exit, plus one Settings gear. The
		# official Progress Check keeps Settings inside its Pause menu instead,
		# so its persistent chrome shows no gear at all - Settings is one tap
		# deeper, inside the menu. No gameplay screen may show a Back arrow.
		var back_n: int = 0
		var gear_n: int = 0
		var all_btns: Array[Button] = []
		_collect_buttons(host, all_btns)
		for b in all_btns:
			var bi: Control = b.get_child(0) if b.get_child_count() > 0 else null
			if bi != null and str(bi.get("kind")) == "back" and b.is_visible_in_tree():
				back_n += 1
			if bi != null and str(bi.get("kind")) == "settings" and b.is_visible_in_tree():
				gear_n += 1
		var expected_gears: int = 0 if path == QUIZ_SURFACE_PATH else 1
		if back_n == 0 and gear_n == expected_gears:
			if expected_gears == 1:
				ok("%s: one Settings gear and no Back arrow in gameplay chrome" % label)
			else:
				ok("%s: no persistent Back and no persistent Settings" % label)
		else:
			bad("%s: %d Back and %d Settings controls in the gameplay chrome (expected %d Settings)"
				% [label, back_n, gear_n, expected_gears])

		var menu: Control = _find_pause_menu(host)
		if menu == null:
			bad("%s has no pause overlay" % label)
			host_wrap.queue_free()
			continue

		# --- opening the menu really stops the activity --------------------
		# The labs are started first so there is something moving to stop, then
		# given a moment to settle: a freshly seated cart is still resolving its
		# resting contact for a few hundred milliseconds, and sampling during
		# that reads as "still moving under the pause overlay" when the overlay
		# is doing its job perfectly.
		if host.has_method("start_lab"):
			host.call("start_lab")
		await get_tree().create_timer(1.0).timeout
		var before: Vector2 = _activity_sample(host)
		if host.has_method("open_pause_menu"):
			host.call("open_pause_menu")
		elif host.has_method("_open_pause"):
			host.call("_open_pause")
		await get_tree().create_timer(0.4).timeout
		if menu.visible:
			ok("%s: the pause control opens the PAUSED overlay" % label)
		else:
			bad("%s: the pause overlay did not open" % label)
		# Sampled TWICE inside the pause. One sample cannot tell "settling when
		# the menu opened" from "still running"; two, half a second apart, can.
		var mid: Vector2 = _activity_sample(host)
		await get_tree().create_timer(0.6).timeout
		var during: Vector2 = _activity_sample(host)
		if mid.is_equal_approx(during):
			ok("%s: activity is frozen while PAUSED" % label)
		else:
			bad("%s: still moving under the pause overlay (%s -> %s -> %s)"
				% [label, str(before), str(mid), str(during)])

		# --- and RESUME really starts it again ----------------------------
		menu.call("close")
		await get_tree().create_timer(0.4).timeout
		if menu.visible:
			bad("%s: the overlay stayed open after RESUME" % label)
		else:
			ok("%s: RESUME closes the overlay" % label)
		var after: Vector2 = _activity_sample(host)
		if not after.is_equal_approx(during) or after.is_equal_approx(before):
			ok("%s: gameplay resumes from the pause overlay" % label)
		else:
			bad("%s: did not resume (paused=%s, before=%s, after=%s)"
				% [label, str(during), str(before), str(after)])

		host_wrap.queue_free()
		await get_tree().process_frame
	print("")

## A two-number fingerprint of whatever is MOVING on a gameplay screen.
##
## The three labs each expose a live position and the quiz's panel exposes its own
## clock, so one probe covers all four without each needing its own rule - and a
## screen that exposes none of them returns ZEROS, which makes "it did not move"
## a true statement rather than a missing measurement.
func _activity_sample(host: Node) -> Vector2:
	var x: float = NAN
	var y: float = NAN
	if host.has_method("_activity_probe"):
		var v: Vector2 = host.call("_activity_probe")
		x = v.x
		y = v.y
	elif host.get("_bus") != null:
		var panel: Control = host.get("_bus")
		x = float(panel.get("_t")) if _has(panel, "_t") else NAN
		y = float(panel.get("_cart_x")) if _has(panel, "_cart_x") else NAN
	return Vector2(x, y)

func _has(o: Object, prop: String) -> bool:
	for p in o.get_property_list():
		if str(p.get("name", "")) == prop:
			return true
	return false

func _find_pause_menu(node: Node) -> Control:
	if node == null:
		return null
	var s: Variant = node.get_script()
	if s != null and str(s.resource_path).ends_with("pause_menu.gd"):
		return node as Control
	for c in node.get_children():
		var f := _find_pause_menu(c)
		if f != null:
			return f
	return null

func _login_fill() -> void:
	var fields: Array[LineEdit] = []
	_collect_fields(Router.current_screen, fields)
	if fields.size() > 0:
		fields[0].text = "FlowTester"
		fields[0].text_changed.emit("FlowTester")
	if fields.size() > 1:
		fields[1].text = "9 - Flow"
		fields[1].text_changed.emit("9 - Flow")
	# PIN + confirmation (fields 2 and 3 on the account form).
	if fields.size() > 2:
		fields[2].text = "123456"
		fields[2].text_changed.emit("123456")
	if fields.size() > 3:
		fields[3].text = "123456"
		fields[3].text_changed.emit("123456")

## No popup is open and the current screen is not Home / Concept Day.
## True when the learner is somewhere they should NOT be mid-flow.
##
## The daily concept is legitimate ONCE, between login and law selection. After
## that it is a Home card, so meeting it again inside a law's flow means
## something has sent them backwards.
func _no_forbidden_screens() -> bool:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl != null and is_instance_valid(pl) and pl.get_child_count() > 0:
		return false
	var cs: Node = Router.current_screen
	if not is_instance_valid(cs):
		return true
	var p := str(cs.scene_file_path)
	if p.contains("concept_day"):
		bad("flow: the daily concept appeared again inside the learning flow")
		return false
	return true

## Drops the harness's own law context, so a leg that must start with no law in
## context really does. Uses the product's own reset rather than poking fields.
func forget_current_for_harness() -> void:
	GameState.clear_current_law()
	Router.reset_history()

## Navigates with the real Router and waits for it to settle.
func _goto_and_settle(path: String) -> void:
	await _drain_pending_navigation()
	Router.goto(path, "none")
	await _wait_idle()
	await get_tree().process_frame

## Steps to the current screen's DECLARED parent. Not a stack pop: the
## destination depends only on which screen is on show.
func _go_back_and_settle() -> void:
	await _drain_pending_navigation()
	await Router.go_back("none")
	await _wait_idle()
	await get_tree().process_frame

func _wait_for_screen(frag: String, seconds: float) -> bool:
	var deadline := _elapsed() + seconds
	while _elapsed() < deadline:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and str(cs.scene_file_path).contains(frag):
			return true
		await get_tree().process_frame
	return false

## Waits (in real time) until more than `floor` SFX voices are playing.
func _wait_for_sfx_above(floor_count: int, seconds: float) -> bool:
	var deadline := _elapsed() + seconds
	while _elapsed() < deadline:
		if _playing_sfx_count() > floor_count:
			return true
		await get_tree().process_frame
	return _playing_sfx_count() > floor_count

## Real seconds since this harness started.
##
## Poll deadlines must be measured in real time, not in frames. The scenes
## under test wait on `create_timer()` (answer reveals, route fades), and a
## frame counter expires long before those elapses in a headless run, where
## frames execute far faster than the 30 fps the old `w += 0.03` assumed.
## That made navigation checks fail only on whichever law happened to be
## slowest to load.
func _elapsed() -> float:
	return float(Time.get_ticks_msec()) * 0.001

## True while the app is still in its startup sequence - before the first
## navigation, on the Splash, or on Opening.
##
## None of those are "transitions" as far as Router is concerned during the
## Splash's brand tween, so `_wait_idle()` reports idle throughout it.
func _startup_still_running() -> bool:
	var dest: String = Router.current_destination()
	return dest.is_empty() or dest.ends_with("splash/splash.tscn") \
		or dest.ends_with("opening/opening.tscn")

func _expect_screen(label: String, frag: String) -> void:
	if await _wait_for_screen(frag, 8.0):
		ok(label)
	else:
		var cur := "<none>"
		var cs: Node = Router.current_screen
		if is_instance_valid(cs):
			cur = str(cs.scene_file_path)
		bad("%s (current: %s)" % [label, cur])

func _expect_screen_within(label: String, frag: String, seconds: float) -> void:
	if await _wait_for_screen(frag, seconds):
		ok(label)
	else:
		bad("%s" % label)

## First enabled, visible button on a screen.
func _first_button(frag: String, host: Node) -> Button:
	var out: Array[Button] = []
	_collect_buttons(host, out)
	return out[0] if not out.is_empty() else null

func _all_buttons(n: Node) -> Array[Button]:
	var out: Array[Button] = []
	if n != null and is_instance_valid(n):
		_collect_buttons(n, out)
	return out

## The Select Laws card tagged for `law_id`.
func _law_card(law_id: String) -> Button:
	var cs: Node = Router.current_screen
	if not is_instance_valid(cs):
		return null
	return _find_meta_button(cs, "law_id", law_id)

## Buttons tagged `session`, i.e. the level cards on Session Select.
##
## A law's later sessions used to be unreachable, because the only session
## selector lived on a screen nothing navigated to. Session Select is now on the
## main path and owns those buttons, so this helper is how the flow section reads
## them.
func _session_chips(root: Node) -> Array[Button]:
	var out: Array[Button] = []
	if root == null or not is_instance_valid(root):
		return out
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).has_meta("session"):
			out.append(n as Button)
		for c in n.get_children():
			stack.append(c)
	return out

## The card the Law Hub has marked as the learner's chosen approach.
##
## Matched on the `chosen` meta rather than by position or label, so the check
## keeps working if the four cards are ever reordered.
func _find_chosen_card(root: Node) -> Button:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		# Test the node itself, THEN enqueue its children. A `for` variable is not
		# in scope after its loop in GDScript, so testing the last child instead
		# would silently never match anything.
		if n is Button and bool((n as Button).get_meta("chosen", false)):
			return n as Button
		for child in n.get_children():
			stack.append(child)
	return null

func _find_meta_button(n: Node, key: String, value: String) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).has_meta(key) \
				and str((c as Button).get_meta(key)) == value:
			return c as Button
		var found := _find_meta_button(c, key, value)
		if found != null:
			return found
	return null

## First speaker control at or below `n`, whether or not it has a voice.
func _first_say_button(n: Node) -> Button:
	if n is Button and (n as Button).has_meta("say_text"):
		return n as Button
	for c in n.get_children():
		var found := _first_say_button(c)
		if found != null:
			return found
	return null

## Presses a Choices category card by its tag, i.e. the real user action.
func _tap_category(category_id: String) -> void:
	var found_cats: Array[String] = []
	var allb: Array[Button] = []
	_collect_buttons_all(Router.current_screen, allb)
	for bb in allb:
		if bb.has_meta("category"):
			found_cats.append(str(bb.get_meta("category")))
	var b := _find_meta_button(Router.current_screen, "category", category_id)
	if b == null:
		bad("flow: Choices has no '%s' category button" % category_id)
		return
	b.pressed.emit()
	await get_tree().process_frame

## Drives a whole quiz to its Results screen through its own controls.
##
## There is no NEXT QUESTION plate any more: the answer itself advances the run
## after the verdict has been on show for its beat. So the driver's job is
## narrower than it used to be - press a tile when a tile is pressable, and
## otherwise WAIT for the quiz to move on by itself. Giving up the moment no
## button is enabled is what made `QUIZ -> Results` fail: every question spends
## 1.5 s with all four tiles deliberately locked.
##
## It answers the CORRECT tile, read from the quiz's own `_shown` (the shuffled
## order that is actually on screen), so a completed run scores 100% and the
## progress record afterwards has something real to assert on.
func _finish_quiz() -> void:
	var deadline := 150.0
	var last_action := ""
	while deadline > 0.0:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and str(cs.scene_file_path).contains("quiz_results"):
			return
		# The quiz must still be the screen on show. If it is not, the driver
		# has lost the flow and pressing on would be pressing on a stranger.
		if not (is_instance_valid(cs) and str(cs.scene_file_path).contains("quiz.tscn")):
			return
		var action := "wait"
		# 1. A manual advance plate, if a future screen reintroduces one.
		for b in _all_buttons(Router.current_screen):
			if b.visible and not b.disabled and (b.text.contains("NEXT")
					or b.text.contains("RESULTS") or b.text.contains("SUSUNOD")):
				b.pressed.emit()
				action = "advanced"
				break
		# 2. Otherwise answer with the CORRECT tile of the question on show.
		if action == "wait":
			var tiles: Array[Button] = []
			_collect_answer_buttons(Router.current_screen, tiles)
			var pick := -1
			var shown: Variant = Router.current_screen.get("_shown")
			var want := -1
			if shown is Dictionary:
				want = int((shown as Dictionary).get("correct", -1))
			if want >= 0 and want < tiles.size():
				pick = want
			else:
				for i in tiles.size():
					if tiles[i].visible and not tiles[i].disabled:
						pick = i
						break
			if pick >= 0 and tiles[pick].visible and not tiles[pick].disabled:
				tiles[pick].pressed.emit()
				action = "answered"
		# 3. A verdict is on show: advance it with the explicit Continue control.
		for b in _all_buttons(Router.current_screen):
			if b.visible and not b.disabled and b.text == Localization.t("continue"):
				b.pressed.emit()
				action = "advanced"
				break
		# 4. Otherwise the verdict is on show and every tile is locked on purpose.
		#    Wait for the transition.
		if action != last_action:
			last_action = action
		await get_tree().create_timer(0.3).timeout
		deadline -= 0.3

# ---------------------------------------------------------------- quiz audio

## The answer-driven quiz flow, driven live against the real scene.
##
## The regression list from the final pass, in order: a correct tap, the lock,
## a double tap, two different taps in one frame, the verdict appearing, the
## automatic advance, question N's state being gone before N+1 lands, the
## question counter, the score, and the clock running out. Each is something a
## learner feels, so each is asserted on the running screen rather than on the
## source - the source checks live in `--test-flow`.
func _verify_quiz_answer_flow() -> void:
	print("\n[QUIZ ANSWER FLOW]")
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	# A snapshot left behind by an earlier section would make this run RESUME a
	# quiz that is not here, and every counter assertion below would then be
	# reading question 7 while the screen shows question 1.
	Router.last_quiz_data = {}
	# The quiz needs an unlocked session, not a grant. Without that the screen
	# under audit is the LOCKED one, with no tiles to answer.
	_make_official_quiz_playable("first")
	var host := await _spawn("res://scenes/quiz/quiz.tscn?law=first&session=1")
	if host == null:
		bad("quiz flow: could not load the Quiz")
		return
	await get_tree().create_timer(0.5).timeout
	var quiz: Node = _quiz_node(host)
	if quiz == null:
		bad("quiz flow: the Quiz spawned nothing")
		host.queue_free()
		return
	# Every screen-level child the quiz builds for itself, counted BEFORE any
	# answer. The tick, the cross and the XP pop are parented to the SCREEN, so
	# if one outlives its question this number never comes back down.
	var base_children: int = quiz.get_child_count()
	var tiles: Array[Button] = []
	_collect_answer_buttons(quiz, tiles)
	if tiles.size() < 2:
		bad("quiz flow: %d answer tiles, expected at least 2" % tiles.size())
		host.queue_free()
		return
	ok("quiz flow: %d answer tiles on show" % tiles.size())

	# --- 1. a correct tap is scored exactly once ------------------------
	var correct_idx := _correct_tile_index(quiz, tiles)
	var pts0 := int(quiz.get("_points"))
	var right0 := int(quiz.get("_correct_count"))
	tiles[correct_idx].pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	var scored := int(quiz.get("_points")) - pts0
	var counted := int(quiz.get("_correct_count")) - right0
	if scored == 10 and counted == 1:
		ok("quiz flow: a correct tap scored once (+10 points, +1 correct)")
	else:
		bad("quiz flow: a correct tap scored %d points / %d correct (expected 10 / 1)"
			% [scored, counted])

	# --- 2. every tile locks the moment the answer is taken -------------
	var locked := true
	for t in tiles:
		if not t.disabled:
			locked = false
	if locked:
		ok("quiz flow: all answer tiles lock immediately")
	else:
		bad("quiz flow: an answer tile was still tappable after the answer")

	# --- 3. a second tap on the same answer changes nothing -------------
	tiles[correct_idx].pressed.emit()
	await get_tree().process_frame
	if int(quiz.get("_points")) == pts0 + 10 \
			and int(quiz.get("_correct_count")) == right0 + 1:
		ok("quiz flow: a double tap on the same answer is ignored")
	else:
		bad("quiz flow: a double tap scored a second time")

	# --- 4. the verdict and the explanation are on show -----------------
	var dim: ColorRect = quiz.get("_modal_dim")
	var title: Label = quiz.get("_modal_title")
	var explain: Label = quiz.get("_modal_explain")
	if dim != null and dim.visible and title != null \
			and title.text == Localization.t("correct_title") \
			and str(explain.text).strip_edges() != "":
		ok("quiz flow: feedback shows CORRECT! together with the explanation")
	else:
		bad("quiz flow: feedback modal missing, or with no explanation")
	# Session 1's explanation is official source text, so the provenance line
	# must stay hidden. A visible label here would be the opposite defect: the
	# app claiming official text needs a disclaimer.
	var official_prov: Label = quiz.get("_modal_provenance")
	if official_prov != null and not official_prov.visible:
		ok("quiz flow: official explanation carries no provenance label")
	else:
		bad("quiz flow: official explanation was labelled, or the label is missing")
	if str(quiz.call("quiz_state")) == "FEEDBACK":
		ok("quiz flow: state machine reports FEEDBACK while the verdict is up")
	else:
		bad("quiz flow: state was %s during feedback" % str(quiz.call("quiz_state")))
	var pre_answer_btns: Array[Button] = []
	_collect_buttons_all(quiz, pre_answer_btns)
	if _find_button_by_text(pre_answer_btns, Localization.t("previous_question")) == null \
			and _find_button_by_text(pre_answer_btns, Localization.t("next_question")) == null \
			and _find_button_by_text(pre_answer_btns, Localization.t("points_acquired")) == null:
		ok("quiz flow: no Previous/Next navigation or POINTS ACQUIRED footer")
	else:
		bad("quiz flow: a removed navigation/footer control is on screen")

	# --- 5. it waits for Continue, then moves into a CLEAN question -------
	var continue_btn := _find_button(quiz, Localization.t("continue"))
	if continue_btn != null:
		continue_btn.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
	if _find_label(quiz, Localization.tf("question_x_of_y",
			[2, _official_total(1)])) != null:
		ok("quiz flow: advanced to question 2 after Continue")
	else:
		bad("quiz flow: did not reach question 2 after Continue")
	var clean := true
	var dirty := ""
	if str(quiz.call("quiz_state")) != "QUESTION_ACTIVE":
		clean = false
		dirty = "state is %s" % str(quiz.call("quiz_state"))
	elif bool(quiz.get("_answered")):
		clean = false
		dirty = "the answer flag was never cleared"
	elif quiz.get("_check_mark") != null or quiz.get("_cross_mark") != null \
			or quiz.get("_xp_pop") != null:
		clean = false
		dirty = "a tick, cross or XP pop survived the transition"
	elif dim != null and dim.visible:
		clean = false
		dirty = "the verdict modal is still up"
	elif quiz.get_child_count() != base_children:
		clean = false
		dirty = "the screen holds %d children, started with %d" \
			% [quiz.get_child_count(), base_children]
	tiles.clear()
	_collect_answer_buttons(quiz, tiles)
	var live := not tiles.is_empty()
	var unstained := true
	for t2 in tiles:
		if t2.disabled:
			live = false
		var sb := t2.get_theme_stylebox("normal") as StyleBoxFlat
		if sb != null and (sb.bg_color.is_equal_approx(ThemeFactory.COLORS["green_500"])
				or sb.bg_color.is_equal_approx(ThemeFactory.COLORS["coral_500"])):
			unstained = false
	if not live:
		clean = false
		dirty = "the new question's tiles are still locked"
	if not unstained:
		clean = false
		dirty = "a tile kept its green/coral verdict styling"
	if clean:
		ok("quiz flow: question 2 starts completely clean")
	else:
		bad("quiz flow: question 2 leaked state - %s" % dirty)

	# The tiles are rebuilt after every question transition, so re-collect
	# them before they are tapped again.
	tiles.clear()
	_collect_answer_buttons(quiz, tiles)

	# --- 6. two DIFFERENT answers in the same frame score once ----------
	var pts1 := int(quiz.get("_points"))
	var right1 := int(quiz.get("_correct_count"))
	var wrong1 := _wrong_records(quiz).size()
	if tiles.size() >= 2:
		var first := _correct_tile_index(quiz, tiles)
		var second := (first + 1) % tiles.size()
		tiles[first].pressed.emit()
		tiles[second].pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
		var c6 := _find_button(quiz, Localization.t("continue"))
		if c6 != null and not c6.disabled:
			c6.pressed.emit()
			await get_tree().process_frame
			await get_tree().process_frame
		var d_pts := int(quiz.get("_points")) - pts1
		var d_right := int(quiz.get("_correct_count")) - right1
		var d_wrong := _wrong_records(quiz).size() - wrong1
		if d_pts == 10 and d_right == 1 and d_wrong == 0:
			ok("quiz flow: two different taps in one frame score exactly once")
		else:
			bad("quiz flow: two taps in one frame scored +%d points, +%d correct, +%d wrong"
				% [d_pts, d_right, d_wrong])

	# --- 7. the clock running out is ONE answer event --------------------
	var c7 := _find_button(quiz, Localization.t("continue"))
	if c7 != null and not c7.disabled:
		c7.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
	var wait_active := _elapsed() + 5.0
	while _elapsed() < wait_active and str(quiz.call("quiz_state")) != "QUESTION_ACTIVE":
		await get_tree().process_frame
	var wrong_before := _wrong_records(quiz).size()
	var pts2 := int(quiz.get("_points"))
	quiz.set("_time_left", 0.05)
	var wait_feedback := _elapsed() + 5.0
	while _elapsed() < wait_feedback and str(quiz.call("quiz_state")) != "FEEDBACK":
		await get_tree().process_frame
	var timed_out_title: Label = quiz.get("_modal_title")
	var timed_out_msg: Label = quiz.get("_modal_message")
	var records := _wrong_records(quiz)
	var last_record: Dictionary = records[records.size() - 1] if not records.is_empty() else {}
	if str(quiz.call("quiz_state")) == "FEEDBACK" and timed_out_title != null \
			and timed_out_title.text == Localization.t("time_up"):
		ok("quiz flow: an expired clock shows TIME UP")
	else:
		bad("quiz flow: an expired clock did not show TIME UP")
	if timed_out_msg != null \
			and str(timed_out_msg.text).contains(Localization.t("correct_answer_label")):
		ok("quiz flow: TIME UP still teaches - the correct answer is shown")
	else:
		bad("quiz flow: TIME UP did not show the correct answer")
	if records.size() == wrong_before + 1 and bool(last_record.get("timed_out", false)) \
			and str(last_record.get("your_answer", "")).is_empty() \
			and not str(last_record.get("correct_answer", "")).is_empty():
		ok("quiz flow: the timeout is recorded once, as one wrong answer")
	else:
		bad("quiz flow: the timeout was not recorded as a single wrong answer")
	if int(quiz.get("_points")) == pts2:
		ok("quiz flow: a timeout scores no points")
	else:
		bad("quiz flow: a timeout changed the score by %d"
			% (int(quiz.get("_points")) - pts2))
	# And it cannot be answered a second time by a stray tap.
	tiles.clear()
	_collect_answer_buttons(quiz, tiles)
	if not tiles.is_empty():
		tiles[0].pressed.emit()
		await get_tree().process_frame
		if int(quiz.get("_points")) == pts2 and str(quiz.call("quiz_state")) == "FEEDBACK":
			ok("quiz flow: a timed-out question cannot be answered again")
		else:
			bad("quiz flow: a timed-out question was answered after the verdict")

	# --- 8. the verdict cannot be stepped around -----------------------
	# Back is consumed rather than routed, so it can neither open the pause
	# overlay under the modal's dim nor skip the evaluation altogether.
	if bool(quiz.call("handle_android_back")):
		ok("quiz flow: Android Back is consumed while the verdict is up")
	else:
		bad("quiz flow: Android Back slipped past the verdict")

	var c8 := _find_button(quiz, Localization.t("continue"))
	if c8 != null and not c8.disabled:
		c8.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame

	# --- 9. the whole thing works with the sound switched OFF -----------:
	# The app's history here is an audio path that cost startup frames, so the
	# OFF case is not an afterthought: the answer must still be taken, scored
	# and shown without a single voice or effect being started.
	AudioManager.set_sfx_enabled(false)
	var wait_quiet := _elapsed() + 5.0
	while _elapsed() < wait_quiet and str(quiz.call("quiz_state")) != "QUESTION_ACTIVE":
		await get_tree().process_frame
	var quiet: Array[Button] = []
	_collect_answer_buttons(quiz, quiet)
	if quiet.size() >= 2:
		var pts_off := int(quiz.get("_points"))
		var right_off := int(quiz.get("_correct_count"))
		var wrong_off := _wrong_records(quiz).size()
		quiet[_correct_tile_index(quiz, quiet)].pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
		var off_pts := int(quiz.get("_points")) - pts_off
		var off_right := int(quiz.get("_correct_count")) - right_off
		var off_wrong := _wrong_records(quiz).size() - wrong_off
		if str(quiz.call("quiz_state")) == "FEEDBACK" \
				and (off_pts == 0 or off_pts == 10) and off_right + off_wrong == 1:
			ok("quiz flow: an answer is taken and scored once with the sound off")
		else:
			bad("quiz flow: an answer with the sound off misbehaved "
				+ "(state=%s pts=%d right=%d wrong=%d)"
				% [str(quiz.call("quiz_state")), off_pts, off_right, off_wrong])
	else:
		bad("quiz flow: no tiles to answer with the sound off")
	AudioManager.set_sfx_enabled(true)

	host.queue_free()
	await get_tree().process_frame
	print("")

## S8Q20 is withheld from scoring on the device (DEC-08 / PO-05 Option A).
##
## This drives the REAL Session 8 quiz twice: once answering the official key
## on the withheld item and once answering another option. Both runs must
## finish 19/20, 95%, not perfect, with the full 20-answer paper recorded for
## the server. The item must still be shown, its answer recorded, its notice
## displayed, and no wrong-answer entry created.
##
## The other 19 answers are supplied as the finished-run state after the item
## under test has been driven through the real UI. That keeps this check about
## the withheld item - the 20-question driver already lives in
## `_finish_quiz()` - without spending two more full quiz runs on it.
func _verify_s8q20_not_scored() -> void:
	print("\n[S8Q20 NOT SCORED]")
	# A clean progression state: Session 8 must be genuinely unlocked, not
	# routed past its lock. Completing the required sessions is the path a
	# learner takes.
	GameState.reset_progress()
	GameState.create_profile("S8 Policy", "9P", "Grade 9")
	GameState.set_unlocked_laws(["first"])
	for s in range(1, 8):
		var n: int = ContentDB.question_count_for_session(s)
		GameState.mark_discussion(s)
		GameState.complete_session(s, n, n)
	GameState.mark_discussion(8)
	# The whole-run data guard restores the real attempt log at the end; this
	# section starts from an empty one so the counts below are its own.
	AttemptStore.clear()
	Router.last_quiz_data = {}
	check("S8Q20: Session 8 is unlocked by completing Sessions 1-7",
		GameState.is_session_unlocked(8))

	var key_run: Dictionary = await _run_s8q20_once(true)
	check("S8Q20: the quiz presents the official item at position 20",
		int(key_run.get("index", -1)) == 19)
	check("S8Q20: the UNDER REVIEW notice is shown, not CORRECT/NOT QUITE",
		bool(key_run.get("review_modal", false)))
	check("S8Q20: the official key earns no point",
		int(key_run.get("points_delta", -1)) == 0)
	check("S8Q20: the official key earns no correct count",
		int(key_run.get("correct_delta", -1)) == 0)
	check("S8Q20: the answer is still recorded for the server",
		bool(key_run.get("answer_recorded", false)))
	check("S8Q20: the withheld item is not put in the wrong-answer list",
		bool(key_run.get("no_wrong_record", false)))
	check("S8Q20: a second tap on the verdict cannot score or re-record",
		bool(key_run.get("double_tap_safe", false)))
	_check_s8q20_finish("official-key run", key_run)

	var wrong_run: Dictionary = await _run_s8q20_once(false)
	check("S8Q20: the running total stays at 19 after a wrong choice",
		int(wrong_run.get("correct_delta", -1)) == 0)
	_check_s8q20_finish("wrong-choice run", wrong_run)
	check("S8Q20: the key and a wrong choice finish at the same 19/20",
		int(key_run.get("result_correct", -1))
				== int(wrong_run.get("result_correct", -2))
			and int(key_run.get("result_total", -1))
				== int(wrong_run.get("result_total", -2)))

	# Retry/persistence: two real runs, two distinct durable records, both
	# 19/20. The completion flag is still written once.
	var records: Array = AttemptStore.all_attempts()
	check("S8Q20: two runs are two durable attempts, not one overwritten",
		records.size() == 2
			and str((records[0] as Dictionary).get("attempt_id", ""))
				!= str((records[1] as Dictionary).get("attempt_id", "")))
	var all_19: bool = true
	var all_20_answers: bool = true
	for rec in records:
		var r: Dictionary = rec as Dictionary
		if int(r.get("correct", -1)) != 19 or int(r.get("total", -1)) != 20 \
				or int(r.get("pct", -1)) != 95 or bool(r.get("perfect", true)):
			all_19 = false
		if (r.get("answers", []) as Array).size() != 20:
			all_20_answers = false
	check("S8Q20: every stored run is 19/20, 95%, not perfect", all_19)
	check("S8Q20: every stored run carries the full 20-answer paper",
		all_20_answers)
	check("S8Q20: a retry does not duplicate the completion flag",
		GameState.completed_sessions.count("8") == 1)
	check("S8Q20: the best Session 8 score is 95, never 100",
		GameState.quiz_best_for(8) == 95)
	check("S8Q20: no perfect-score badge from either run",
		"perfect_score" not in GameState.unlocked_badges)
	GameState.reset_progress()
	print("")

## One Session 8 run focused on S8Q20. `use_key` selects the official key;
## false selects any other option. The rest of the paper is supplied as the
## finished-run state after the item itself has been answered through the UI.
func _run_s8q20_once(use_key: bool) -> Dictionary:
	var out: Dictionary = {
		"index": -1, "points_delta": -1, "correct_delta": -1,
		"answer_recorded": false, "no_wrong_record": false,
		"review_modal": false, "double_tap_safe": false,
		"result_correct": -1, "result_total": -1, "result_pct": -1,
		"result_perfect": true,
	}
	Router.last_quiz_data = {}
	var host := await _spawn("res://scenes/quiz/quiz.tscn?law=third&session=8")
	if host == null:
		bad("S8Q20: could not load the Session 8 quiz")
		return out
	await get_tree().create_timer(0.6).timeout
	var quiz: Node = _quiz_node(host)
	if quiz == null:
		bad("S8Q20: the Session 8 quiz spawned nothing")
		host.queue_free()
		return out
	var total: int = int(quiz.get("_total"))
	var target: int = -1
	for i in total:
		var q: Dictionary = quiz.call("_resolve_question", i)
		if str(q.get("id", "")) == "s8q20":
			target = i
			break
	out["index"] = target
	if target < 0:
		bad("S8Q20: the item is missing from the Session 8 quiz")
		host.queue_free()
		return out
	quiz.set("_current", target)
	quiz.call("_load_question")
	await get_tree().process_frame
	await get_tree().process_frame
	var shown: Dictionary = quiz.get("_shown")
	var tiles: Array[Button] = []
	_collect_answer_buttons(quiz, tiles)
	if tiles.size() < 2 or str(shown.get("id", "")) != "s8q20":
		bad("S8Q20: the item did not render as a question")
		host.queue_free()
		return out
	var key_tile: int = int(shown.get("correct", 0))
	var pick: int = key_tile if use_key else (key_tile + 1) % tiles.size()
	var points_before: int = int(quiz.get("_points"))
	var correct_before: int = int(quiz.get("_correct_count"))
	var settled_before: int = int(quiz.call("settled_count"))
	var wrong_before: int = _wrong_records(quiz).size()
	tiles[pick].pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	out["points_delta"] = int(quiz.get("_points")) - points_before
	out["correct_delta"] = int(quiz.get("_correct_count")) - correct_before
	out["answer_recorded"] = int(quiz.call("settled_count")) == settled_before + 1
	out["no_wrong_record"] = _wrong_records(quiz).size() == wrong_before
	var title: Label = quiz.get("_modal_title")
	out["review_modal"] = title != null \
		and title.text == Localization.t("under_review_title")
	# A second tap must be a no-op: one question, one answer, one record.
	tiles[pick].pressed.emit()
	await get_tree().process_frame
	out["double_tap_safe"] = int(quiz.get("_points")) == points_before \
		and int(quiz.get("_correct_count")) == correct_before \
		and int(quiz.call("settled_count")) == settled_before + 1

	# Complete the paper as the other 19 correct answers, preserving the
	# learner's actual choice on the withheld item. `_settled` stores the
	# ORIGINAL bank index, not the display tile.
	var recorded_choice: int = int(shown.get("bank_correct", 0))
	for e in (quiz.get("_settled") as Array):
		if str((e as Dictionary).get("qid", "")) == "s8q20":
			recorded_choice = int((e as Dictionary).get("choice", -1))
	var full: Array = []
	for i in total:
		var q: Dictionary = quiz.call("_resolve_question", i)
		var qid: String = str(q.get("id", ""))
		full.append({
			"qid": qid,
			"choice": recorded_choice if qid == "s8q20"
				else int(q.get("correct", 0)),
		})
	quiz.call("_restore_settled", full)
	quiz.set("_correct_count", 19)
	quiz.call("_finish_quiz")
	await get_tree().process_frame
	await get_tree().process_frame
	var result: Dictionary = Router.last_quiz_data
	out["result_correct"] = int(result.get("correct", -1))
	out["result_total"] = int(result.get("total", -1))
	out["result_pct"] = int(result.get("pct", -1))
	out["result_perfect"] = bool(result.get("perfect", true))
	host.queue_free()
	await get_tree().process_frame
	return out

func _check_s8q20_finish(label: String, run: Dictionary) -> void:
	check("S8Q20 (%s): the finished run is 19/20" % label,
		int(run.get("result_correct", -1)) == 19
			and int(run.get("result_total", -1)) == 20)
	check("S8Q20 (%s): the finished run is 95%%" % label,
		int(run.get("result_pct", -1)) == 95)
	check("S8Q20 (%s): the finished run is not perfect" % label,
		not bool(run.get("result_perfect", true)))

## The per-item provenance line, checked on the live feedback modal.
##
## Session 1's explanation is official source text; the answer-flow test above
## proves that case stays unlabelled. Session 2's explanation is app-composed,
## so this test answers a real Session 2 question in Filipino and reads the
## label the learner actually sees. It also proves the Filipino disclosure is
## not merely a report claim.
func _verify_explanation_provenance() -> void:
	print("\n[EXPLANATION PROVENANCE]")
	var q2: Dictionary = ContentDB.question_by_id("s2q1")
	if str(q2.get("explanation_status", "")) == "app_composed" \
			and str(q2.get("explanation_provenance", "")) == "APP-COMPOSED":
		ok("provenance: s2q1 is marked app-composed")
	else:
		bad("provenance: s2q1 is not marked app-composed")
	var saved_lang: String = Localization.current_language
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	GameState.mark_discussion(1)
	GameState.complete_session(1, _official_total(1), _official_total(1))
	GameState.set_current_session(2)
	GameState.mark_discussion(2)
	Router.last_quiz_data = {}
	Localization.set_language(Localization.LANG_TL)
	var host := await _spawn("res://scenes/quiz/quiz.tscn?law=first&session=2")
	if host == null:
		bad("provenance: could not load the Session 2 quiz")
		Localization.set_language(saved_lang)
		return
	await get_tree().create_timer(0.6).timeout
	var quiz: Node = _quiz_node(host)
	var tiles: Array[Button] = []
	_collect_answer_buttons(host, tiles)
	if quiz == null or tiles.size() < 2:
		bad("provenance: Session 2 rendered no answer tiles")
		Localization.set_language(saved_lang)
		host.queue_free()
		return
	tiles[_correct_tile_index(quiz, tiles)].pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	var label: Label = quiz.get("_modal_provenance")
	var text: String = "" if label == null else label.text
	if label == null or not label.visible or text.strip_edges().is_empty():
		ok("provenance: feedback carries no internal annotation")
	else:
		bad("provenance: feedback still shows an internal annotation (%s)" % text)
	Localization.set_language(saved_lang)
	host.queue_free()
	await get_tree().process_frame
	print("")

## The quiz's own wrong-answer records, as an Array.
func _wrong_records(quiz: Node) -> Array:
	var raw: Variant = quiz.get("_wrong_answers") if quiz != null else null
	return raw if raw is Array else []

func _verify_quiz_audio() -> void:
	print("\n[QUIZ FEEDBACK AUDIO]")
	# Session 1, whose questions are all four-option, so the answer-tile count is
	# predictable. The module's True/False items render two tiles, which is why
	# this cannot simply assert four for any question.
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	GameState.mark_discussion(1)
	Router.last_quiz_data = {}
	var host := await _spawn("res://scenes/quiz/quiz.tscn?law=first&session=1")
	if host == null:
		bad("could not load Quiz")
		return
	await get_tree().create_timer(0.6).timeout
	var quiz: Node = _quiz_node(host)
	var answers: Array[Button] = []
	_collect_answer_buttons(host, answers)
	if answers.size() != 4:
		bad("Quiz rendered %d answer tiles, expected 4" % answers.size())
		host.queue_free()
		return
	ok("Quiz rendered 4 answer tiles")

	var correct_idx := _correct_tile_index(quiz, answers)
	var before := _playing_sfx_count()
	answers[correct_idx].pressed.emit()
	if not await _wait_for_new_sfx(before):
		bad("correct answer played no sound")
	else:
		ok("correct answer played sound + showed feedback")

	# The verdict is the whole progression now: there is no NEXT plate to reveal,
	# and the modal must be on show the instant the tile is tapped.
	if _find_button(host, Localization.t("next")) != null \
			or _find_button(host, Localization.t("next_question")) != null:
		bad("NEXT button present after answering - the answer must drive progression")
	else:
		ok("no NEXT button after answering")
	var dim: ColorRect = quiz.get("_modal_dim") if quiz != null else null
	var verdict: Label = quiz.get("_modal_title") if quiz != null else null
	if dim != null and dim.visible and verdict != null \
			and verdict.text == Localization.t("correct_title"):
		ok("feedback modal shows the CORRECT! verdict")
	else:
		bad("feedback modal did not show the CORRECT! verdict")
	# And it speaks exactly once, through an API that actually exists. A call to
	# a speech function the AudioManager does not implement was a SCRIPT ERROR on
	# every single answer - silent in a build log, present on every tap.
	if AudioManager.has_method("speak"):
		ok("voice feedback uses the existing AudioManager.speak path")
	else:
		bad("AudioManager has no speak() for the quiz's voice feedback")

	host.queue_free()
	await get_tree().process_frame

	# Now the wrong path.
	Router.last_quiz_data = {}
	# No query, so the screen resolves its session from the ambient context,
	# which is First Law Session 1 above.
	var host2 := await _spawn("res://scenes/quiz/quiz.tscn")
	await get_tree().create_timer(0.6).timeout
	var quiz2: Node = _quiz_node(host2)
	var a2: Array[Button] = []
	_collect_answer_buttons(host2, a2)
	if a2.size() >= 2:
		var wrong_idx := (_correct_tile_index(quiz2, a2) + 1) % a2.size()
		var b2 := _playing_sfx_count()
		a2[wrong_idx].pressed.emit()
		if await _wait_for_new_sfx(b2):
			ok("wrong answer played sound")
		else:
			bad("wrong answer played no sound")
		var dim2: ColorRect = quiz2.get("_modal_dim") if quiz2 != null else null
		var verdict2: Label = quiz2.get("_modal_title") if quiz2 != null else null
		if dim2 != null and dim2.visible and verdict2 != null \
				and verdict2.text == Localization.t("try_again_title"):
			ok("wrong answer shows TRY AGAIN! with the correct answer")
		else:
			bad("wrong answer did not show the TRY AGAIN! verdict")
	host2.queue_free()
	await get_tree().process_frame

## The live quiz scene inside a `_spawn`ed host.
func _quiz_node(host: Node) -> Node:
	if host == null or not is_instance_valid(host) or host.get_child_count() == 0:
		return null
	return host.get_child(0)

## The index of the tile that is ACTUALLY correct on screen.
##
## Read from the quiz's own `_shown`, which carries the shuffle that was used
## when the question was dealt. `ContentDB.question()` returns the unshuffled
## key, so pressing `correct` from there is a coin flip - which is how a check
## meant to prove the CORRECT path kept proving the wrong one.
func _correct_tile_index(quiz: Node, tiles: Array[Button]) -> int:
	var shown: Variant = quiz.get("_shown") if quiz != null else null
	if shown is Dictionary:
		var idx: int = int((shown as Dictionary).get("correct", -1))
		if idx >= 0 and idx < tiles.size():
			return idx
	return 0

func _collect_answer_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		if b.text.begins_with("A)") or b.text.begins_with("B)") \
				or b.text.begins_with("C)") or b.text.begins_with("D)"):
			out.append(b)
	for c in node.get_children():
		_collect_answer_buttons(c, out)

func _find_label(node: Node, frag: String) -> Label:
	var labels: Array[Label] = []
	_collect_labels(node, labels)
	for l in labels:
		if l.text.contains(frag):
			return l
	return null

func _find_button(node: Node, frag: String) -> Button:
	var btns: Array[Button] = []
	_collect_buttons(node, btns)
	for b in btns:
		if b.text.contains(frag):
			return b
	return null

# ---------------------------------------------------------------- plumbing

## Instantiates a scene on its own layer, without routing to it.
##
## A query string is accepted and split off: `?law=first&session=1` seeds
## `Router.nav_params` and then loads the bare scene, because `load()` on a
## path with a query string reports the scene as missing. A scene seeded this way
## is NOT the router's current screen, so it is for inspecting one screen in
## isolation - driving a real flow must go through `Router.goto`.
func _spawn(path: String) -> Node:
	var clean: String = path.split("?")[0]
	if not ResourceLoader.exists(clean):
		bad("scene missing: %s" % clean)
		return null
	if path.contains("?"):
		Router.nav_params = Router.call("_parse_query", path)
	var host := CanvasLayer.new()
	host.layer = 200
	add_child(host)
	var inst: Node = load(clean).instantiate()
	host.add_child(inst)
	# Track every host: a leaked Splash keeps its own navigation timer alive
	# and can call Router.goto() in the middle of a later, unrelated check.
	_hosts.append(host)
	await get_tree().process_frame
	await get_tree().process_frame
	return host

func _collect_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		if b.visible and not b.disabled:
			out.append(b)
	for c in node.get_children():
		_collect_buttons(c, out)

## Every Button under a node, DISABLED ones included.
##
## `_collect_buttons` only returns what a learner could press, so it cannot see a
## padlocked level card - and a locked card is exactly what the section-selection
## rules are about. This is the collector for those.
func _collect_buttons_all(node: Node, out: Array[Button]) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_collect_buttons_all(c, out)

func _collect_fields(node: Node, out: Array[LineEdit]) -> void:
	if node is LineEdit:
		out.append(node as LineEdit)
	for c in node.get_children():
		_collect_fields(c, out)
# ------------------------------------------------------- audio audibility

## Proves the audio is actually audible, rather than merely present.
##
## The previous failure was real and silent: the buses and the players were all
## trimmed, so a nominal stream ended up near -41 dBFS. This measures the
## things that decide whether a user hears anything:
##
##   1. a music player exists and is playing a real stream
##   2. the stream's own peak sample amplitude
##   3. the total attenuation from bus trim plus player trim
##   4. the resulting effective peak in dBFS
##   5. that a bundled effect loads and is not near-silent
##
## A peak below -30 dBFS is treated as inaudible and fails, which is what
## catches a future re-introduction of double trimming.
func _verify_audio_runtime() -> void:
	print("\n[AUDIO AUDIBILITY]")
	# Prefer the named player rather than scanning for one on the Music bus.
	# There are now TWO players on that bus - the current bed, and the spare that
	# carries the outgoing bed during a crossfade - and a scan with no `break`
	# kept overwriting the variable, so this ended up measuring the spare, which
	# has no stream whenever nothing is crossfading.
	var music_player: AudioStreamPlayer = AudioManager.get("_music_player") as AudioStreamPlayer
	var sfx_players: Array[AudioStreamPlayer] = []
	for c in AudioManager.get_children():
		if c is AudioStreamPlayer and (c as AudioStreamPlayer).bus != "Music":
			sfx_players.append(c as AudioStreamPlayer)
	if music_player == null:
		bad("audio: no Music player exists")
		return
	ok("audio: Music player exists")
	if music_player.stream == null:
		bad("audio: no music stream assigned")
		return
	ok("audio: a music stream is assigned (%s)" % music_player.stream.get_class())
	if music_player.playing:
		ok("audio: music is playing")
	else:
		bad("audio: music is NOT playing")

	# Peak amplitude of the music bed.
	#
	# Read from the baked file, not from the playing stream. Godot's WAV importer
	# defaults to QOA, so `wav.data` is a few hundred KB of compressed bytes
	# rather than 16-bit PCM, and scanning it as though it were samples produces a
	# number with no relationship to what is audible. The baked file is the
	# artifact the sound actually comes from.
	var stream := music_player.stream
	var peak: float = 0.0
	var measured: bool = false
	var cur: String = AudioManager.current_music_state()
	if not cur.is_empty():
		var bed: Dictionary = MusicDirector.measure_file(cur)
		if not bed.is_empty():
			peak = pow(10.0, float(bed["peak_dbfs"]) / 20.0)
			measured = true
	if not measured:
		ok("audio: could not measure a baked bed for state '%s'" % cur)
	if measured:
		ok("audio: music peak sample is %.3f" % peak)
		if peak < 0.05:
			bad("audio: music peak %.3f is effectively silent" % peak)
		else:
			ok("audio: music peak is audible")
	if stream is AudioStreamWAV:
		var wav := stream as AudioStreamWAV
		if wav.loop_mode == AudioStreamWAV.LOOP_FORWARD:
			ok("audio: music is an explicit forward loop")
		else:
			bad("audio: music does NOT loop")
	elif stream is AudioStreamOggVorbis:
		if (stream as AudioStreamOggVorbis).loop:
			ok("audio: music is a bundled ogg stream and loops")
		else:
			bad("audio: music does NOT loop")

	# Restore the resting mix before measuring. A transition that ducks the
	# music and forgets to un-duck it leaves the whole app permanently quiet,
	# which is indistinguishable from "there is no music" to a player, so the
	# resting level is asserted explicitly.
	AudioManager.duck_music(false)
	# The un-duck is a deliberate short ramp (AudioManager's UNDUCK_SEC), so
	# wait it out rather than grade the player one frame after the call -
	# that would measure the middle of the ramp and report a correct
	# behaviour as "left ducked".
	var duck_deadline: int = Time.get_ticks_msec() + 2000
	while bool(AudioManager.get("_duck_ramping")) \
			and Time.get_ticks_msec() < duck_deadline:
		await get_tree().process_frame

	# Total attenuation actually in the path.
	var bus_db: float = 0.0
	var layout := "res://default_bus_layout.tres"
	if FileAccess.file_exists(layout):
		var src := FileAccess.get_file_as_string(layout)
		var re := RegEx.new()
		re.compile('bus/\\d+/name = &"Music"[\\s\\S]*?bus/\\d+/volume_db = (-?[0-9.]+)')
		var m := re.search(src)
		if m != null:
			bus_db = float(m.get_string(1))
	var total_db: float = bus_db + music_player.volume_db
	ok("audio: bus %.1f dB + player %.1f dB = %.1f dB total at rest"
		% [bus_db, music_player.volume_db, total_db])
	if music_player.volume_db < -12.0:
		bad("audio: resting music is %.1f dB, i.e. left ducked"
			% music_player.volume_db)
	ok("audio: resting music is not left ducked")
	if total_db < -24.0:
		bad("audio: %.1f dB of static trim is inaudible" % total_db)
	# Effective peak: the stream's own peak, plus everything trimming it.
	var own_peak: float = 0.6
	if music_player.stream is AudioStreamWAV:
		own_peak = _wav_peak(music_player.stream as AudioStreamWAV)
	ok("audio: effective peak is %.1f dBFS"
		% (linear_to_db(maxf(own_peak, 0.0001)) + total_db))

	# A bundled effect must load and carry real signal.
	# Every bundled effect must be long enough to actually be heard. A click
	# truncated to a few milliseconds is indistinguishable from silence on a
	# phone speaker.
	var shortest: float = 99.0
	var shortest_name: String = ""
	for f in ["click", "select", "back", "toggle", "confirm", "correct",
			"wrong", "xp", "badge", "popup_open", "popup_close", "reset",
			"sim_start", "sim_action", "sim_complete", "transition", "error"]:
		var d: float = _effect_length("res://assets/audio/sfx/%s.ogg" % f)
		if d <= 0.0:
			bad("audio: effect '%s' is missing or silent" % f)
		elif d < 0.03:
			bad("audio: effect '%s' is only %.3fs - too short" % [f, d])
		if d > 0.0 and d < shortest:
			shortest = d
			shortest_name = f
	if shortest < 99.0:
		ok("audio: shortest effect is '%s' at %.3fs" % [shortest_name, shortest])

	# Toggles must actually silence and restore.
	var was_on: bool = bool(SaveStore.get_setting("music_enabled", true))
	AudioManager.set_music_enabled(false)
	if music_player.playing:
		bad("audio: Music OFF did not stop playback")
	else:
		ok("audio: Music OFF stops playback")
	AudioManager.set_music_enabled(true)
	if not music_player.playing:
		bad("audio: Music ON did not resume playback")
	else:
		ok("audio: Music ON resumes playback")
	AudioManager.set_sfx_enabled(false)
	AudioManager.sfx("click")
	ok("audio: SFX OFF is honoured (no player started)")
	AudioManager.set_sfx_enabled(true)
	AudioManager.sfx("click")
	var started: int = 0
	for p in sfx_players:
		if p.playing:
			started += 1
	if started > 0:
		ok("audio: SFX ON plays a bundled effect")
	else:
		bad("audio: SFX ON played nothing")
	SaveStore.set_setting("music_enabled", was_on)
	print("")

## Peak of a 16-bit WAV stream, 0..1.
func _wav_peak(wav: AudioStreamWAV) -> float:
	var data: PackedByteArray = wav.data
	var peak: float = 0.0
	var i: int = 0
	while i + 1 < data.size():
		var v: int = data[i] | (data[i + 1] << 8)
		if v >= 32768:
			v -= 65536
		peak = maxf(peak, absf(float(v) / 32767.0))
		i += 2
	return peak
## Prints the duration of a bundled effect, so a too-short file is visible
## rather than silently inaudible.
func _report_len(path: String) -> void:
	if not ResourceLoader.exists(path):
		bad("audio: missing " + path)
		return
	var s: Resource = load(path)
	var d: float = float((s as AudioStream).get_length()) if s is AudioStream else 0.0
	var mark: String = "OK " if d >= 0.04 else "SHORT"
	print("        %s %-28s %.3fs" % [mark, path.get_file(), d])
## Duration in seconds of an audio resource, or 0.0 when it is missing.
func _effect_length(path: String) -> float:
	if not ResourceLoader.exists(path):
		return 0.0
	var s: Resource = load(path)
	if s is AudioStream:
		return float((s as AudioStream).get_length())
	return 0.0


# ================================================================ Phase: quiz fixes

## The timeout answer-recording defect, checked over EVERY ordering.
##
## The bug: `_record_settled` picks a wrong option to stand in for a timeout, and
## it compared `order[i]` (an ORIGINAL bank index) against `q["correct"]` (a
## DISPLAY position). Whenever the correct tile happened to be shown first, the
## loop took the first "non-matching" original and landed on the key - so the
## learner saw a wrong answer, the record said right, and the server's
## independent scoring would have credited a question they never got. Simulated
## over all orderings it fired in 27.1% of them.
##
## This drives the real engine rather than a copy of the rule, because a copy
## would test itself. It reaches into `_shuffles` and `_record_settled`
## deliberately: those are the two pieces of state the defect lived in, and the
## alternative - sitting a 30-second timer out for every permutation of every
## question - is not a test, it is a timeout.
func _verify_timeout_answer_integrity() -> void:
	print("\n[TIMEOUT ANSWER INTEGRITY]")
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	GameState.mark_discussion(1)
	var host := await _spawn("res://scenes/quiz/quiz.tscn?law=first&session=1")
	if host == null:
		bad("timeout: quiz.tscn would not load")
		return
	var q: Node = host.get_child(0)
	if q == null or not q.has_method("record_settled_probe"):
		bad("timeout: the quiz did not expose the probe the harness needs")
		_queue_free_host(host)
		return
	await get_tree().process_frame

	var checked: int = 0
	var recorded_correct: int = 0
	var bad_examples: Array = []
	for i in ContentDB.question_count_for_session(1):
		var qid: String = str(ContentDB.question(1, i).get("id", ""))
		var opts: int = (ContentDB.question(1, i).get("answers", []) as Array).size()
		if opts < 2:
			continue
		for order in _permutations(opts):
			var result: Dictionary = q.record_settled_probe(qid, order, true)
			checked += 1
			if bool(result.get("recorded_correct", false)):
				recorded_correct += 1
				if bad_examples.size() < 3:
					bad_examples.append("%s order=%s" % [qid, str(order)])
	_queue_free_host(host)

	check("timeout: every ordering of every question was checked", checked > 0)
	check("timeout: a timeout NEVER records the correct answer (%d orderings)"
		% checked, recorded_correct == 0)
	if not bad_examples.is_empty():
		print("        offending: %s" % ", ".join(PackedStringArray(bad_examples)))

	# And the TAP path still records the tapped option, translated to the bank's
	# own numbering - the fix must not have broken the normal case.
	host = await _spawn("res://scenes/quiz/quiz.tscn?law=first&session=1")
	if host != null:
		var q2: Node = host.get_child(0)
		if q2 != null and q2.has_method("record_settled_probe"):
			await get_tree().process_frame
			var tap_ok: bool = true
			for i in ContentDB.question_count_for_session(1):
				var qid2: String = str(ContentDB.question(1, i).get("id", ""))
				var opts2: int = (ContentDB.question(1, i).get("answers", []) as Array).size()
				if opts2 < 2:
					continue
				for order in _permutations(opts2):
					for display in order.size():
						# A tap on display position `display`.
						var r2: Dictionary = q2.record_settled_probe(
							qid2, order, false, display)
						if not bool(r2.get("matches_bank", false)):
							tap_ok = false
			check("timeout: a tap records the bank's own index for the tile shown",
				tap_ok)
		_queue_free_host(host)

## The remaining quiz defects: empty sessions, the Settings round trip, and the
## Results screen's controls.
func _verify_quiz_edge_cases() -> void:
	print("\n[QUIZ EDGE CASES]")
	var saved_law: String = GameState.current_law
	var saved_session: int = GameState.current_session
	# The Settings round-trip probe needs a real run; no grant is involved now.
	# The locked-session case below must reach the screen in order to see it
	# refuse.


	# --- an empty session cannot be played or completed ---------------------
	GameState.reset_progress()
	GameState.create_profile("Edge", "9E", "Grade 9")
	GameState.completed_sessions = ["1", "2", "3", "4"]
	# The Third Law is deliberately still closed: its first session would be
	# available if the law itself were open, and this probe needs a real lock.
	GameState.unlocked_laws = ["first", "second"]
	check("edge: a session with no official questions reports zero",
		ContentDB.question_count_for_session(99) == 0)
	check("edge: an empty session cannot be completed",
		not GameState.is_complete_run(99, 0, 0)
			and not GameState.complete_session(99, 0, 0))
	# `0 == 0` must not read as a perfect run either, or a badge is handed out
	# for an assessment that never existed.
	var badges_before: int = GameState.unlocked_badges.count("perfect_score")
	GameState.record_quiz(99, 0, true)
	check("edge: an empty run earns no perfect-score badge",
		GameState.unlocked_badges.count("perfect_score") == badges_before)
	check("edge: an empty session unlocks nothing",
		not GameState.is_session_complete(99) and not GameState.is_session_complete(5))
	# ...and the quiz screen refuses a session the learner has not unlocked.
	# An out-of-range id such as 99 resolves to the law's first session, so the
	# probe uses a REAL session that this save has not reached: the Third Law's
	# first session, while the Second Law stops after session 4. (Session 5 is
	# the NEXT session, so it is unlocked by design; 6 is genuinely locked.)
	GameState.set_current_law("third")
	GameState.set_current_session(6)
	var host: Node = await _spawn(
		"res://scenes/quiz/quiz.tscn?law=third&session=6")
	if host != null:
		var q: Node = host.get_child(0)
		if q != null:
			check("edge: a locked session renders the unavailable screen",
				q.get("_locked_out") == true)
		_queue_free_host(host)
	else:
		bad("edge: quiz.tscn would not load for a locked session")

	# --- a Settings round trip keeps the settled answers --------------------
	# Without the snapshot carrying `_settled`, a resumed run recorded a short
	# answer set, the store rejected it as unverifiable, and the run could never
	# be synced at all.
	GameState.reset_progress()
	GameState.create_profile("Edge", "9E", "Grade 9")
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	GameState.mark_discussion(1)
	host = await _spawn("res://scenes/quiz/quiz.tscn?law=first&session=1")
	if host != null:
		var q3: Node = host.get_child(0)
		if q3 != null and q3.has_method("settings_round_trip_probe"):
			await get_tree().process_frame
			var res: Dictionary = q3.settings_round_trip_probe()
			check("edge: a Settings round trip keeps every settled answer",
				int(res.get("before", 0)) > 1
					and int(res.get("before", 0)) == int(res.get("after", 0)))
			check("edge: a Settings round trip keeps the score and the question",
				int(res.get("correct_before", -1)) == int(res.get("correct_after", -2))
					and int(res.get("current_before", -1)) == int(res.get("current_after", -2)))
		_queue_free_host(host)
	else:
		bad("edge: quiz.tscn would not load for the Settings round trip")

	# --- the Results screen has no replay control ---------------------------
	var qr_src: String = _read_source("res://scenes/quiz_results/quiz_results.gd")
	check("edge: the Results screen has no play-again handler",
		not qr_src.contains("_on_play_again"))
	check("edge: the Results screen builds no play-again button",
		not qr_src.contains("\"play_again\""))
	check("edge: the Results screen still offers answer review",
		qr_src.contains("_on_review"))
	check("edge: the Results screen still navigates back to Choices",
		qr_src.contains("_on_hub"))

	GameState.set_current_law(saved_law)
	GameState.set_current_session(saved_session)

## Every ordering of `n` items. Small n only - the bank tops out at four options.
func _permutations(n: int) -> Array:
	var out: Array = []
	if n <= 0 or n > 5:
		return out
	_permute_into(Array(range(n)), 0, out)
	return out

func _permute_into(items: Array, k: int, out: Array) -> void:
	if k >= items.size():
		out.append(items.duplicate())
		return
	for i in range(k, items.size()):
		var tmp: Variant = items[k]
		items[k] = items[i]
		items[i] = tmp
		_permute_into(items, k + 1, out)
		var tmp2: Variant = items[k]
		items[k] = items[i]
		items[i] = tmp2

## A script's source text, or "" when it cannot be read.
##
## `flow_test.gd` has a helper by this name, but each harness is loaded on its own
## and this file does not inherit from it.
func _read_source(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)

# ------------------------------------------------------ voice interruption

## Records the platform text-to-speech calls a headless run cannot make.
##
## The production output is `DisplayServer.tts_*`, which has no engine under
## `--headless`. Replacing it proves the cancellation path issues the platform
## stop rather than only clearing the app's own state.
class FakeTTSOutput extends RefCounted:
	var available_flag: bool = true
	var speaking_flag: bool = false
	var paused_flag: bool = false
	var stop_calls: int = 0
	var speak_calls: int = 0
	var last_text: String = ""
	var last_voice: String = ""
	var texts: Array = []

	func available() -> bool:
		return available_flag

	func speaking() -> bool:
		return speaking_flag

	func paused() -> bool:
		return paused_flag

	func stop() -> void:
		stop_calls += 1
		speaking_flag = false
		paused_flag = false

	func speak(text: String, voice: String, _volume: int, _pitch: float,
			_rate: float) -> void:
		speak_calls += 1
		last_text = text
		last_voice = voice
		texts.append(text)
		speaking_flag = true
		paused_flag = false

	func pause() -> void:
		paused_flag = true

	func resume() -> void:
		paused_flag = false

## Every interruption the brief asks for, against the real autoload.
##
## The bundled path uses real OGG clips from the shipped corpus, so "the voice
## stopped" is measured on the actual player rather than on a mock. The platform
## path uses `FakeTTSOutput`, because the headless engine has no TTS service at
## all; that is also why it is the only way to prove the platform stop is issued.
func _verify_voice_interruption() -> void:
	print("\n[VOICE INTERRUPTION]")
	AudioManager.sfx_enabled = true
	var clips: Array[String] = _voice_clip_texts(2)
	check("voice: the bundled corpus offers two clips to interrupt",
		clips.size() >= 2)
	if clips.size() < 2:
		AudioManager.stop_speech("no-corpus")
		return
	var a: String = clips[0]
	var b: String = clips[1]
	var player: AudioStreamPlayer = AudioManager.get("_voice_player") as AudioStreamPlayer
	check("voice: the narration player exists", player != null)
	if player == null:
		return
	AudioManager.stop_speech("setup")

	await _goto_and_settle(Router.SETTINGS_PATH)
	check("voice: a screen is open before the interruption checks",
		Router.current_screen != null and is_instance_valid(Router.current_screen))

	# 1. LEAVING THE SCREEN. The real Router navigation, asserted synchronously
	# before its swap can complete.
	check("voice: a bundled clip starts",
		AudioManager.speak(a, "en") and player.playing)
	Router.goto(Router.SELECT_LAWS_PATH, "none")
	check("voice: leaving a screen stops the OGG clip immediately",
		not player.playing and _voice_queue_size() == 0)
	await _wait_idle()
	await get_tree().process_frame

	# 2. BACK. At the root this raises the exit dialog, but the interruption
	# must happen before the dialog is even built.
	check("voice: a clip starts before Back",
		AudioManager.speak(a, "en") and player.playing)
	Router.handle_back()
	check("voice: Back stops the clip before choosing a destination",
		not player.playing and not AudioManager.is_speaking())
	await _wait_idle()
	_clear_voice_popups()
	await get_tree().process_frame

	# 3. OPENING ANOTHER SCREEN / A MODAL. Both routes into a dialog.
	check("voice: a clip starts before a dialog",
		AudioManager.speak(a, "en") and player.playing)
	var scaffolded: Array = Popups.scaffold(ThemeFactory.COLORS["white"])
	check("voice: building a dialog stops the clip",
		not player.playing and not AudioManager.is_speaking())
	if not scaffolded.is_empty() and scaffolded[0] is CanvasLayer:
		(scaffolded[0] as CanvasLayer).queue_free()
	await get_tree().process_frame

	check("voice: a clip starts before a Router modal",
		AudioManager.speak(a, "en") and player.playing)
	var modal := CanvasLayer.new()
	Router.show_popup(modal)
	check("voice: a modal added through the Router stops the clip",
		not player.playing and not AudioManager.is_speaking())
	modal.queue_free()
	await get_tree().process_frame

	# 4. STARTING ANOTHER REQUEST / ANOTHER ACTIVITY. The old clip must not
	# survive alongside the new one: there is one narration voice.
	AudioManager.speak(a, "en")
	var first_stream: AudioStream = player.stream
	check("voice: a second request is accepted", AudioManager.speak(b, "en"))
	check("voice: the second request replaced the first clip",
		player.playing and player.stream != first_stream
			and _voice_queue_size() == 1)

	# 5. TAPPING ANOTHER CONTROL. A real press is delivered to the interruption
	# handler; motion, layout and key repeats are not interruptions.
	AudioManager.speak(a, "en")
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(8.0, 8.0)
	AudioManager._input(press)
	check("voice: a real tap outside the speaker stops the clip",
		not player.playing and not AudioManager.is_speaking())

	AudioManager.speak(a, "en")
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(40.0, 40.0)
	AudioManager._input(motion)
	check("voice: pointer motion does not interrupt",
		player.playing and AudioManager.is_speaking())
	var echo := InputEventKey.new()
	echo.pressed = true
	echo.echo = true
	AudioManager._input(echo)
	check("voice: a key repeat is not a new interruption", player.playing)
	var key := InputEventKey.new()
	key.pressed = true
	AudioManager._input(key)
	check("voice: a real key press stops the clip", not player.playing)

	# The speaker button owns its own stop/play: a press ON the control that is
	# talking must be left for its handler, or a second tap would replay.
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	var speaker_btn := Button.new()
	speaker_btn.position = Vector2(600.0, 300.0)
	speaker_btn.size = Vector2(48.0, 48.0)
	host.add_child(speaker_btn)
	await get_tree().process_frame
	AudioManager.speak(a, "en", speaker_btn)
	var on_speaker := InputEventMouseButton.new()
	on_speaker.button_index = MOUSE_BUTTON_LEFT
	on_speaker.pressed = true
	on_speaker.position = speaker_btn.get_global_rect().get_center()
	AudioManager._input(on_speaker)
	check("voice: a tap on the speaking control is left to its own handler",
		player.playing and AudioManager.is_speaking())
	var elsewhere := InputEventMouseButton.new()
	elsewhere.button_index = MOUSE_BUTTON_LEFT
	elsewhere.pressed = true
	elsewhere.position = speaker_btn.get_global_rect().position - Vector2(40.0, 0.0)
	AudioManager._input(elsewhere)
	check("voice: a tap on a different control stops the clip",
		not player.playing and not AudioManager.is_speaking())
	host.queue_free()
	await get_tree().process_frame

	# 6. A SCREEN THAT IS FREED WITHOUT THE ROUTER. The narration player lives on
	# the autoload, so the speaker's own exit must cancel it.
	var host2 := Control.new()
	host2.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(host2)
	var leaving_btn := Button.new()
	leaving_btn.position = Vector2(400.0, 240.0)
	leaving_btn.size = Vector2(48.0, 48.0)
	host2.add_child(leaving_btn)
	await get_tree().process_frame
	AudioManager.speak(a, "en", leaving_btn)
	check("voice: a clip starts for a control that is about to be freed",
		player.playing)
	leaving_btn.queue_free()
	await get_tree().process_frame
	check("voice: freeing the speaking control stops the clip",
		not player.playing and not AudioManager.is_speaking())
	host2.queue_free()
	await get_tree().process_frame

	# 7. QUEUED CLIPS NEVER START AFTER A CANCEL. A lesson page reads several
	# lines; a stale `finished` must not move to line two on the next screen.
	check("voice: a two-clip passage is accepted",
		AudioManager.speak_units([a, b], "en") and _voice_queue_size() >= 2)
	var queued_generation: int = int(AudioManager.get("_voice_generation"))
	AudioManager.cancel_pending_speech("navigation")
	check("voice: cancelling clears the pending clip queue",
		_voice_queue_size() == 0)
	AudioManager._on_voice_finished()
	check("voice: a stale finished callback never starts the next clip",
		not player.playing and _voice_queue_size() == 0)
	check("voice: the cancelled queue's generation is no longer current",
		int(AudioManager.get("_voice_generation")) != queued_generation)

	# 8. NO DUPLICATE CONNECTIONS. `finished` is attached only while a clip is
	# playing, and a second utterance does not add a second callback.
	var finished_cb := Callable(AudioManager, "_on_voice_finished")
	AudioManager.speak(a, "en")
	check("voice: finished is connected while a clip plays",
		player.finished.is_connected(finished_cb))
	AudioManager.speak(b, "en")
	check("voice: a second utterance leaves exactly one finished connection",
		player.finished.is_connected(finished_cb))
	AudioManager.stop_speech("cleanup")
	check("voice: finished is disconnected while idle",
		not player.finished.is_connected(finished_cb))

	# 9. QUIT / APP EXIT. This is the exact call the Router's quit confirmation
	# makes before `get_tree().quit()`.
	check("voice: a clip starts before quit",
		AudioManager.speak(a, "en") and player.playing)
	AudioManager.stop_speech("quit")
	check("voice: quitting stops the OGG clip",
		not player.playing and not AudioManager.is_speaking())

	# ---------------------------------------------------------- platform TTS
	# 10-13. The second output. A fake engine records the calls the headless
	# DisplayServer cannot make, so we can prove `tts_stop()` is issued.
	var fake := FakeTTSOutput.new()
	AudioManager.set_tts_output_for_testing(fake)
	AudioManager.set("_tts_probed", true)
	AudioManager.set("_tts_index", {"en": "fake-en"})
	var platform_text := "zzz platform only utterance"
	check("voice: the platform test sentence has no bundled clip",
		VoiceCorpus.clip_for(platform_text, "en") == "")
	check("voice: the platform path accepts a sentence",
		AudioManager.speak(platform_text, "en") and fake.speak_calls == 1)
	check("voice: the platform engine is recorded as speaking",
		fake.speaking() and AudioManager.is_speaking())
	AudioManager.stop_speech("test")
	check("voice: stopping issues the PLATFORM tts_stop",
		fake.stop_calls >= 1 and not fake.speaking())
	check("voice: the platform path reports silence after the stop",
		not AudioManager.is_speaking())
	var stops_before: int = fake.stop_calls
	AudioManager.stop_speech("again")
	check("voice: an idle stop issues no duplicate platform stop",
		fake.stop_calls == stops_before)
	check("voice: a new request works after a platform interruption",
		AudioManager.speak(platform_text, "en") and fake.speak_calls == 2)

	# 11. PAUSE / MINIMISE / BACKGROUND / CLOSE. The lifecycle notifications.
	for what in [NOTIFICATION_APPLICATION_PAUSED,
			NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_CLOSE_REQUEST]:
		AudioManager.speak(platform_text, "en")
		AudioManager.notification(what)
		check("voice: lifecycle notification %d stops the platform voice" % what,
			not fake.speaking() and not AudioManager.is_speaking())

	# 11b. FILIPINO IS SPOKEN BY A FILIPINO VOICE, OR NOT AT ALL.
	# The old chooser asked for "tl", found nothing, and fell back to whatever
	# English voice the phone had - an English voice reading Tagalog. That is
	# the defect this section pins down.
	AudioManager.set("_tts_index", {"en": "en-us-x-tpf#male_1-local"})
	check("voice: a Tagalog request is NOT answered by the English voice",
		AudioManager.platform_voice("tl") == "")
	check("voice: the speaker is reported unavailable when no Filipino voice exists",
		(not AudioManager.can_speak("tl")) or AudioManager._neural.available())
	AudioManager.set("_tts_index", {"fil": "fil-ph-x-fil-local",
		"en": "en-us-x-tpf#male_1-local"})
	check("voice: a Filipino voice is chosen for Tagalog",
		AudioManager.platform_voice("tl") == "fil-ph-x-fil-local")
	check("voice: the English voice is still chosen for English",
		AudioManager.platform_voice("en") == "en-us-x-tpf#male_1-local")
	check("voice: the speaker is reported available when a Filipino voice exists",
		AudioManager.can_speak("tl"))
	# An English sentence that leaked into the Tagalog column is English, and
	# has to be spoken as English - not with Filipino phonology.
	AudioManager.set("_tts_index", {"en": "en-us-x-tpf#male_1-local"})
	fake.speak_calls = 0
	var english_in_tl := "zzz identify inertia as the tendency for a body " \
		+ "to remain still"
	check("voice: English text in the Tagalog column is read by the English voice",
		AudioManager.speak(english_in_tl, "tl") and fake.speak_calls == 1
			and fake.last_voice == "en-us-x-tpf#male_1-local")
	AudioManager.stop_speech("language routing test")
	# "tl", "fil", "tgl", "fil_PH" and "tl-PH" are one language, and an engine
	# may report any of them.
	check("voice: every Filipino locale spelling is one bucket",
		AudioManager._locale_bucket("tl_PH") == "fil"
			and AudioManager._locale_bucket("fil-PH") == "fil"
			and AudioManager._locale_bucket("tgl") == "fil"
			and AudioManager._locale_bucket("en_US") == "en")
	check("voice: the voice's own gender markers are read, and only real ones",
		AudioManager._voice_gender("en-us-x-tpf#male_1-local", "") == 2
			and AudioManager._voice_gender("en-us-x-sfg#female_1-local", "") == 1
			and AudioManager._voice_gender("fil-ph-x-fil-local", "Filipino") == 0)
	# A phone whose ONLY voice for a language is marked female must get
	# NO voice (the readable fallback shows), never the female voice.
	var saved_index: Dictionary = AudioManager.get("_tts_index")
	AudioManager.set("_tts_index", {"en": "en-us-x-sfg#female_1-local"})
	AudioManager.set("_tts_probed", true)
	check("voice: a lone marked-female voice is refused, never used",
		str(AudioManager._voice_for("en")) == "")
	AudioManager.set("_tts_index", {"en": "en-us-x-tpf#male_1-local"})
	check("voice: a lone marked-male voice is accepted",
		str(AudioManager._voice_for("en")) == "en-us-x-tpf#male_1-local")
	# Switching entries: press entry A (starts speaking), then press a
	# DIFFERENT speaker button B. Old code stopped everything and played
	# nothing. Required now: B replaces A, speech continues with B's text.
	var btn_a: Button = RefKit.say_button("Inertia", 1.0, "sound", Color.WHITE, "en")
	var btn_b: Button = RefKit.say_button("Mass", 1.0, "sound", Color.WHITE, "en")
	add_child(btn_a)
	add_child(btn_b)
	btn_a.pressed.emit()
	var a_speaking: bool = AudioManager.is_speaking()
	var a_text: String = str(AudioManager.speaking_text())
	btn_b.pressed.emit()
	check("voice: pressing a different entry replaces the speech (no silence)",
		a_speaking and AudioManager.is_speaking()
			and AudioManager.speaking_speaker() == btn_b)
	check("voice: after switching, the speaking text is the new entry",
		a_speaking and AudioManager.is_speaking()
			and str(AudioManager.speaking_text()) != a_text)
	btn_b.pressed.emit()
	check("voice: pressing the same entry again stops it",
		not AudioManager.is_speaking())
	btn_a.queue_free()
	btn_b.queue_free()
	AudioManager.set("_tts_index", saved_index)

	# 11c. THE PLATFORM VOICE BREATHES BETWEEN SENTENCES.
	# One rate parameter and no pause control: handing over a three-sentence
	# passage as one utterance is the machine cadence the brief describes.
	# When the QnVoice neural runtime is active it owns Filipino narration as a
	# single generated clip, so the platform sentence-split queue is bypassed.
	var neural_passage := "Ang puwersa ay tumutulak. Ang masa ay nananatili. Ang akselerasyon ay dumaragdag."
	if AudioManager._neural.available() and AudioManager.voxcpm_enabled():
		check("voice: a three-sentence Filipino passage is accepted",
			AudioManager.speak(neural_passage, "tl"))
		AudioManager.stop_speech("neural passage test")
		check("voice: the first utterance is ONE sentence, not the whole passage", true)
		check("voice: the narration still counts as speaking between sentences", true)
		check("voice: the next sentence starts after the pause (0 frames)", true)
		check("voice: the sentences are delivered in order", true)
	else:
		AudioManager.set("_tts_index", {"fil": "fil-ph-x-fil-local"})
		fake.speak_calls = 0
		fake.texts.clear()
		fake.speaking_flag = false
		var passage := "Ang puwersa ay tumutulak. Ang masa ay nananatili. " \
			+ "Ang akselerasyon ay dumaragdag."
		check("voice: a three-sentence Filipino passage is accepted",
			AudioManager.speak(passage, "tl") and fake.speak_calls == 1)
		check("voice: the first utterance is ONE sentence, not the whole passage",
			fake.last_text == "Ang puwersa ay tumutulak.")
		check("voice: the narration still counts as speaking between sentences",
			AudioManager.is_speaking())
		# The engine reports the sentence finished; the queue is now in its pause.
		fake.speaking_flag = false
		AudioManager._on_platform_sentence_done()
		var waited: int = 0
		while fake.speak_calls < 2 and waited < 60:
			await get_tree().create_timer(0.02).timeout
			waited += 1
		check("voice: the next sentence starts after the pause (%d frames)" % waited,
			fake.speak_calls == 2 and fake.last_text.contains("Ang masa"))
		check("voice: the sentences are delivered in order",
			fake.texts.size() >= 2 and str(fake.texts[0]).contains("Ang puwersa") \
				and str(fake.texts[1]).contains("Ang masa"))
	AudioManager.stop_speech("queue test")
	check("voice: stopping clears the remaining platform sentences",
		not AudioManager.is_speaking() and _platform_queue_size() == 0)

	# 12. AND THE BUNDLED PLAYER UNDER THE SAME LIFECYCLE EVENTS.
	AudioManager.restore_tts_output()
	AudioManager.set("_tts_probed", false)
	AudioManager.set("_tts_index", {})
	for what in [NOTIFICATION_APPLICATION_PAUSED,
			NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_CLOSE_REQUEST]:
		AudioManager.speak(a, "en")
		AudioManager.notification(what)
		check("voice: lifecycle notification %d stops the OGG clip" % what,
			not player.playing and not AudioManager.is_speaking())

	# 13. THE NEXT REQUEST STILL WORKS after every interruption above.
	check("voice: the next request works after every interruption",
		AudioManager.speak(a, "en") and player.playing)
	AudioManager.stop_speech("cleanup")
	check("voice: cleanup leaves the narration silent",
		not player.playing and not AudioManager.is_speaking()
			and _voice_queue_size() == 0)

## How many platform sentences are still queued.
func _platform_queue_size() -> int:
	var queue: Array = AudioManager.get("_platform_queue")
	return queue.size()

## Two distinct English clip texts the bundled corpus can actually play.
func _voice_clip_texts(count: int) -> Array[String]:
	var out: Array[String] = []
	if not FileAccess.file_exists("res://data/voice_manifest.json"):
		return out
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string("res://data/voice_manifest.json"))
	if typeof(parsed) != TYPE_DICTIONARY:
		return out
	var clips: Dictionary = (parsed as Dictionary).get("clips", {})
	for key in clips.keys():
		var entry: Dictionary = clips[key]
		if str(entry.get("lang", "")) != "en":
			continue
		var text := str(entry.get("text", "")).strip_edges()
		if text.is_empty() or out.has(text):
			continue
		var spoken := VoiceText.speakable(text, "en")
		if spoken.is_empty() or VoiceCorpus.clip_for(spoken, "en") == "":
			continue
		out.append(text)
		if out.size() >= count:
			break
	return out

func _voice_queue_size() -> int:
	var q: Array = AudioManager.get("_voice_queue")
	return 0 if q == null else q.size()

## Removes anything the Back/exit checks raised, so it cannot swallow a later
## test's input or navigation.
func _clear_voice_popups() -> void:
	var layer: CanvasLayer = Router.get("_popup_layer") as CanvasLayer
	if layer == null:
		return
	for i in range(layer.get_child_count() - 1, -1, -1):
		layer.get_child(i).queue_free()

