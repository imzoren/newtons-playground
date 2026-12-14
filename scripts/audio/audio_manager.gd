extends Node

## Audio hub.
## - BGM with named states (menu / learning / simulation / quiz / results)
## - SFX vocabulary covering UI, game, quiz and reward events
## - Master / Music / SFX volume sliders plus a master mute, persisted and
##   applied to the audio buses (Master, Music, SFX, UI)
## - Music and SFX toggles are independent and persist immediately.
## BGM beds are bundled CC0 tracks (OpenGameArt, see AUDIO_CREDITS.md) baked
## to WAV; SFX are bundled CC0 effects. Everything is offline and local.

var music_enabled: bool = true
var sfx_enabled: bool = true

var _music_player: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cache: Dictionary = {}
var _music_cache: Dictionary = {}
var _current_music: String = ""
## Diagnostics ring. Every dispatch that actually reached a player is recorded
## here, so `--audio-verify` can distinguish "the method was called" from "a
## stream was handed to a player". Bounded: a long lesson cannot grow it.
const SFX_LOG_LIMIT := 256
var _sfx_log: Array[Dictionary] = []
var _sfx_seq: int = 0
## Voice dispatch ring, mirroring the SFX log above. Every clip handed to the
## narration player is recorded here in dispatch order, so a test can prove
## "the title clip is dispatched first" from the dispatch itself instead of
## sampling the player's transient current stream.
const VOICE_LOG_LIMIT := 256
var _voice_log: Array[Dictionary] = []
var _voice_seq: int = 0
const SFX_POOL_SIZE := 8
## The QnVoice Filipino VoxCPM2 GGUF runtime.
const VoxCPM2Runtime := preload("res://scripts/audio/voxcpm2_runtime.gd")
const VoxCPM2ModelDownloader := preload("res://scripts/audio/voxcpm2_model_downloader.gd")
const BUS_MASTER := "Master"
const BUS_MUSIC := "Music"
const BUS_SFX := "SFX"
const BUS_UI := "UI"
const BUS_VOICE := "Voice"

## Narration loudness. Filipino VoxCPM2 clips are offline-normalized to
## ~-16 LUFS / -1.5 dBTP (see tools/tts_research/qnvoice_voxcpm2/
## normalize_filipino_audio.py), so they need no runtime +9.5 dB double-boost.
## English bundled clips keep a safe -1 dB. Both ride a dedicated `Voice`
## bus above the ~12%-ducked bed; no PCM hard-multiplying; no clipping added.
const VOICE_EN_DB := -1.0
const VOICE_TL_DB := 0.0
## Device TTS volume 0-100 for dynamic text, matching the bundled voice level.
const TTS_VOLUME := 80

## Recommended starting mix: Master 80%, Music 30%, SFX 45%.
##
## The buses carry the user's sliders as gains relative to the baseline the
## shipped mix was tuned against, so at the defaults the app sounds exactly
## like the tuned design, and the sliders move around that baseline: 0% is
## (almost) inaudible, 100% is a music lift of +10 dB and an effects lift of
## +7 dB, which the player-level headroom (-9 dB music, -3 dB effects) absorbs
## without clipping.
const VOLUME_DEFAULTS := {"master_volume": 80, "music_volume": 30, "sfx_volume": 45, "voice_volume": 45}
## The baseline percentages the compensated bus gains are relative to.
const VOLUME_BASELINE := {"master_volume": 0.8, "music_volume": 0.3, "sfx_volume": 0.45, "voice_volume": 0.45}

## ---------------------------------------------------------------------------
## TWO PLAYERS, NOT ONE
## ---------------------------------------------------------------------------
## `_music_player` always owns the bed that is CURRENT, and `_music_fader` exists
## only to hold the outgoing one while the two cross over. That division matters
## because of the existing contract: `_music_player.stream` has to be the new
## bed the instant `play_music` returns, which is what `runtime_verify` asserts.
##
## So the outgoing stream is moved to `_music_fader` FIRST, and only then does
## `_music_player` take the new one. There is never a moment where two players
## claim to be the music, and never a second bed left playing underneath.
var _music_fader: AudioStreamPlayer

## The bed's level before any crossfade offset. TTS ducking changes this, so the
## fade is computed as an offset from it rather than as an absolute level.
var _music_base_db: float = -9.0

## How far below `_music_base_db` each end of a crossfade starts, in dB. 12 dB
## is enough to hide the swap without an obvious dip in the middle.
const CROSSFADE_DB := 12.0
const CROSSFADE_SEC := 0.75

var _fade_t: float = 0.0
var _fading: bool = false

## Home-bed fade-in. The signature bed is requested the moment the Opening
## screen is visible; it starts a little quiet and the player ramps to
## `_music_base_db` here. Cleared as soon as the target is reached or the bed
## is no longer the one on the Music bus.
const HOME_FADE_RATE := 24.0
var _home_fade_to: float = -1e8

## True while the Opening/Home screen is on show. Lets `set_music_enabled`
## start the home bed when music is re-enabled before anything has played yet.
var home_screen_active: bool = false

## Duck ramp state. `_duck_target` is the level the bed is travelling towards;
## `_duck_ramping` is true only while it is travelling. Ducking to ~12% of
## normal volume and restoring are both SMOOTH, never instant jumps.
var _duck_target: float = -9.0
var _duck_ramping: bool = false
var _ducked: bool = false
var _resting_music_base_db: float = -9.0
var _duck_sec: float = 0.30
var _duck_elapsed: float = 0.0
## Bed sits at ~12% of normal amplitude during speech (-18.4 dB).
const DUCK_RATIO := 0.12
## Smooth down ~300 ms, smooth back ~500 ms. No clicks.
const DUCK_SEC := 0.30
const UNDUCK_SEC := 0.50

## ---------------------------------------------------------------------------
## MUSIC BED GENERATION IS LAZY AND OFF THE MAIN THREAD
## ---------------------------------------------------------------------------
## It used to build all four beds inline in `_ready()`. That is ~5 seconds of
## GDScript math (~14 million `sin()` calls) executed in an autoload before the
## main scene's `_ready` and before a single frame is drawn. On a desktop that is
## a long pause; on a mid-range Android phone the same code is an ANR-length
## block in the startup path with nothing on screen yet, which the OS kills -
## and that is device-speed dependent, which is exactly why the app could be
## stable on one handset and reported as crashing on others.
##
## Each bed is now:
##   1. built only when something actually asks for that state, and
##   2. built on a worker thread, so no frame is ever blocked waiting for it.
##
## `play_music` therefore records the requested state and starts playback as
## soon as the bed lands; callers do not need to wait, and nothing is silent
## for longer than a fraction of a second.
##
## On top of that, the heavy arithmetic no longer happens on the device at all.
## The beds are composed offline by `tools/bake_music.gd` into
## `assets/audio/music/*.wav`; at runtime the worker thread loads those files
## instead of rendering them. Rendering remains only as a fallback for a bed
## whose file is missing, which is why the new (much heavier) arrangements are
## safe to ship at all - the same code that took 5 seconds for the old four-bar
## beds takes about 13 seconds per bed here, and that is on a desktop.
var _music_pending: Dictionary = {}
var _music_failed: Dictionary = {}

## Joins any synthesis still running. Without this a `Thread` left alive when
## the tree tears down is a hard error at exit.
func _exit_tree() -> void:
	_shutting_down = true
	# PHASE 4: invalidate neural stream; stop reused player.
	_neural_stream_active = false
	_neural_stream_gen = -1
	_neural_stream_playing = false
	if _neural_stream_player != null and _neural_stream_player.playing:
		_neural_stream_player.stop()
	_neural_stream_playback = null
	if _neural_stream_player != null:
		_neural_stream_player.queue_free()
		_neural_stream_player = null
	# Quitting the application is an interruption like any other: do not let the
	# platform engine outlive the screen that asked it to speak.
	stop_speech("exit")
	# Shutdown the persistent process FIRST (kills CLI, unblocks worker), then
	# join threads. `_shutting_down` + kill + EOF prevent indefinite waits; no
	# new work is started. (Honest limit: Godot `wait_to_finish` has no timeout;
	# `_shutdown_server_locked` enforces grace+kill. See report.)
	if _neural != null and _neural.has_method("shutdown"):
		_neural.shutdown()
	if _neural_thread != null:
		if _neural_thread.is_started():
			_neural_thread.wait_to_finish()
		_neural_thread = null
	if _mixed_thread != null:
		if _mixed_thread.is_started():
			_mixed_thread.wait_to_finish()
		_mixed_thread = null
	for state in _job_thread.keys():
		var t: Thread = _job_thread.get(state, null)
		if t != null:
			t.wait_to_finish()
	_job_thread.clear()
	_job_result.clear()

const MUSIC_MENU := "menu"
const MUSIC_LEARN := "learn"
const MUSIC_SIM := "simulate"
const MUSIC_QUIZ := "quiz"
const MUSIC_RESULTS := "results"
## The signature bed: plays while the main Home/Start screen is on show,
## from the moment it is fully visible and ready for interaction until
## navigation. See `MUSIC_BY_PATH`.
const MUSIC_HOME := "home"

## Which BGM state a scene should use. `Router` calls this on every scene
## change so each part of the app has the music that matches its mood, and
## the test suite asserts the mapping so a moved or renamed scene cannot
## silently fall back to the wrong track.
##
## `results` is separate from `quiz` on purpose. The specification asks for two
## different things there - "steady, playful tension" while answering, and
## "positive, satisfying, celebratory" for the score - and one bed cannot be both
## without being either irritating on the last question or flat on the results
## screen. A fifth bed costs one more cache slot and one more baked file.
const MUSIC_BY_PATH := {
	"res://scenes/definitions/definitions.tscn": MUSIC_LEARN,
	"res://scenes/discussion/discussion.tscn": MUSIC_LEARN,
	# --- simulations ------------------------------------------------------
	# Every laboratory now has an explicit bed instead of falling back to the
	# menu bed. The beds are REUSED rather than duplicated per experiment: the
	# brief asks for appropriate atmosphere, and eight new tracks would be
	# eight more assets to license, mix and maintain for the same job.
	#
	# simulate = movement / active experiment (bus, carts, playground)
	# learn    = calm, discovery-paced bed (spring pair, 3D scenarios 6-8)
	"res://scenes/sim_first/sim_first.tscn": MUSIC_SIM,
	"res://scenes/sim_second/sim_second.tscn": MUSIC_SIM,
	"res://scenes/sim_motion/sim_motion.tscn": MUSIC_SIM,
	"res://scenes/sim_third_six/sim_third_six.tscn": MUSIC_LEARN,
	"res://scenes/sim_fbd/sim_fbd.tscn": MUSIC_LEARN,
	"res://scenes/sim_third/sim_third.tscn": MUSIC_LEARN,
	"res://scenes/sim_lab/sim_lab.tscn": MUSIC_LEARN,
	"res://scenes/sim_playground/sim_playground.tscn": MUSIC_SIM,
	"res://scenes/quiz/quiz.tscn": MUSIC_QUIZ,
	"res://scenes/wrong_answers/wrong_answers.tscn": MUSIC_QUIZ,
	"res://scenes/quiz_results/quiz_results.tscn": MUSIC_RESULTS,
	# The intro is silent by design: nothing may start before the Home/Start
	# screen. The signature bed (MUSIC_HOME) starts when that screen is
	# visible - Opening's `_on_entrance_done` - not on the START tap.
	"res://scenes/splash/splash.tscn": "",
	"res://scenes/opening/opening.tscn": MUSIC_HOME,
}

## BGM state for a scene path. Unknown paths fall back to the menu bed
## instead of leaving the player silent.
func state_for_path(path: String) -> String:
	return str(MUSIC_BY_PATH.get(path, MUSIC_MENU))

func _ready() -> void:
	music_enabled = bool(SaveStore.get_setting("music_enabled", true))
	sfx_enabled = bool(SaveStore.get_setting("sfx_enabled", true))
	_mute_all = bool(SaveStore.get_setting("mute_all", false))
	_master_pct = float(SaveStore.get_setting("master_volume", VOLUME_DEFAULTS["master_volume"]))
	_music_pct = float(SaveStore.get_setting("music_volume", VOLUME_DEFAULTS["music_volume"]))
	_sfx_pct = float(SaveStore.get_setting("sfx_volume", VOLUME_DEFAULTS["sfx_volume"]))
	# Voice is INDEPENDENT of SFX. If a saved `voice_volume` exists use it; on a
	# first run after upgrade fall back to the learner's existing SFX level so
	# nothing is reset, then the Voice slider persists its own value.
	_voice_pct = float(SaveStore.get_setting("voice_volume",
		SaveStore.get_setting("sfx_volume", VOLUME_DEFAULTS["voice_volume"])))
	process_mode = Node.PROCESS_MODE_ALWAYS
	# A dedicated narration bus keeps speech independent of SFX samples while
	# still respecting master/user volume; no double attenuation on a shared bus.
	if _bus_index(BUS_VOICE) < 0:
		AudioServer.add_bus()
		var vi := AudioServer.get_bus_count() - 1
		AudioServer.set_bus_name(vi, BUS_VOICE)
		AudioServer.set_bus_send(vi, BUS_MASTER)
	_apply_bus_gains()

	_music_player = AudioStreamPlayer.new()
	_music_player.bus = BUS_MUSIC
	_music_player.volume_db = -9.0
	add_child(_music_player)

	_music_fader = AudioStreamPlayer.new()
	_music_fader.bus = BUS_MUSIC
	_music_fader.volume_db = -9.0 - CROSSFADE_DB
	add_child(_music_fader)

	for i in SFX_POOL_SIZE:
		var p := AudioStreamPlayer.new()
		# Effects ride the UI bus, which feeds the SFX bus: the SFX slider is
		# the single control for every non-music, non-master sound.
		p.bus = BUS_UI
		p.volume_db = -3.0
		add_child(p)
		_sfx_players.append(p)

	# The bundled narration player. One player, because the narration is one
	# thing at a time: a second lesson spoken over the first is the one
	# thing a teacher cannot forgive.
	_voice_player = AudioStreamPlayer.new()
	_voice_player.bus = BUS_VOICE
	_voice_player.volume_db = VOICE_EN_DB
	# `finished` is connected only while a bundled queue is playing; see
	# `_connect_voice_finished()`. Connecting it once here and relying on a token
	# in the callback leaves the old signal attached to a stopped player, which is
	# exactly the stale-callback shape this wave removes.
	add_child(_voice_player)

	speech_speed_key = str(SaveStore.get_setting("speech_speed", "normal"))
	if not SPEECH_SPEEDS.has(speech_speed_key):
		speech_speed_key = "normal"

	# FIXED FILIPINO CONTENT IS BUNDLED. No model download and no model import
	# in the student experience. The GGUF runtime stays available only as a
	# development capability for dynamic text with no pre-recorded clip.

	# Deliberately NO bed is requested here. The intro (splash + opening) is
	# silent by design; the first non-silent navigation path (e.g. START tap
	# routes onward) is what asks for the menu bed. The silent intro paths
	# are declared in `MUSIC_BY_PATH` above; every other screen keeps the
	# existing behaviour.

## ---------------------------------------------------------------- VOLUME
##
## Master / Music / SFX sliders plus a master mute, persisted in the app's
## settings file and applied to the audio buses at startup and on every change.
## See `VOLUME_DEFAULTS` for how the compensated bus gains work.

var _master_pct: float = 80.0
var _music_pct: float = 30.0
var _sfx_pct: float = 45.0
var _voice_pct: float = 45.0
var _mute_all: bool = false

## dB for a slider percentage, relative to the baseline the mix was tuned
## against: at the default the bus is at 0 dB (unity), below the default it
## attenuates, above it it lifts. 0% is a deep cut, for all practical purposes
## inaudible.
func _compensated_db(pct: float, baseline: float) -> float:
	var v := clampf(pct, 0.0, 100.0) / 100.0
	if v <= 0.005:
		return -80.0
	return clampf(linear_to_db(v / maxf(baseline, 0.01)), -80.0, 12.0)

func _bus_index(name: String) -> int:
	return AudioServer.get_bus_index(name)

## Applies the three slider percentages and the master mute to the buses.
## Called at startup and from every setter.
func _apply_bus_gains() -> void:
	var m := _bus_index(BUS_MASTER)
	var mu := _bus_index(BUS_MUSIC)
	var s := _bus_index(BUS_SFX)
	var v := _bus_index(BUS_VOICE)
	if m >= 0:
		AudioServer.set_bus_mute(m, _mute_all)
		AudioServer.set_bus_volume_db(m, _compensated_db(_master_pct, VOLUME_BASELINE["master_volume"]))
	if mu >= 0:
		AudioServer.set_bus_volume_db(mu, _compensated_db(_music_pct, VOLUME_BASELINE["music_volume"]))
	if s >= 0:
		AudioServer.set_bus_volume_db(s, _compensated_db(_sfx_pct, VOLUME_BASELINE["sfx_volume"]))
	if v >= 0:
		AudioServer.set_bus_volume_db(v, _compensated_db(_voice_pct, VOLUME_BASELINE["voice_volume"]))

func master_volume() -> float:
	return _master_pct

func music_volume() -> float:
	return _music_pct

func sfx_volume() -> float:
	return _sfx_pct

func voice_volume() -> float:
	return _voice_pct

func is_muted() -> bool:
	return _mute_all

func set_master_volume(pct: float) -> void:
	_master_pct = clampf(pct, 0.0, 100.0)
	SaveStore.set_setting("master_volume", _master_pct)
	_apply_bus_gains()

func set_music_volume(pct: float) -> void:
	_music_pct = clampf(pct, 0.0, 100.0)
	SaveStore.set_setting("music_volume", _music_pct)
	_apply_bus_gains()

func set_sfx_volume(pct: float) -> void:
	_sfx_pct = clampf(pct, 0.0, 100.0)
	SaveStore.set_setting("sfx_volume", _sfx_pct)
	_apply_bus_gains()

## Voice has its OWN slider and does NOT move SFX or music. Persisted
## independently; applied to BUS_VOICE only. Nothing else reads `_voice_pct`.
func set_voice_volume(pct: float) -> void:
	_voice_pct = clampf(pct, 0.0, 100.0)
	SaveStore.set_setting("voice_volume", _voice_pct)
	_apply_bus_gains()

func set_mute_all(muted: bool) -> void:
	_mute_all = muted
	SaveStore.set_setting("mute_all", _mute_all)
	_apply_bus_gains()

# ---------------------------------------------------------------- BGM

## Switches background music. Safe to call repeatedly with the same name.
##
## Returns immediately. If the bed for `state` has not been synthesised yet the
## request is queued on a worker thread and playback begins from `_process` as
## soon as it lands, so no screen ever blocks on audio generation.
func play_music(state: String = MUSIC_MENU) -> void:
	if state.is_empty():
		return
	if state == _current_music and _music_player.playing:
		return
	_current_music = state
	_request_bed(state)
	_start_current_bed()

## True once the bed for `state` is loaded and available.
func music_ready(state: String) -> bool:
	return _music_cache.has(state)

## The bed that is currently requested, whether or not it has finished loading.
## For diagnostics and tests.
func current_music_state() -> String:
	return _current_music

## Resolves once the bed for `state` is available.
##
## For harnesses that need a real stream on a deterministic frame. Production
## code never awaits this - `play_music` is fire-and-forget by design. Bounded
## by wall clock rather than frame count, because a headless run ticks frames
## far faster than real time and a frame budget would expire while the worker
## was still perfectly healthy.
func wait_for_music(state: String) -> void:
	var deadline: int = Time.get_ticks_msec() + 30000
	while not music_ready(state) and not _music_failed.has(state) \
			and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame

## Queues a bed for synthesis, at most once per state.
##
## A dedicated `Thread` rather than `WorkerThreadPool`: the pool's task ids are
## not safely re-queryable after `wait_for_task_completion`, and a bed job is a
## single long job whose result this node must consume on the main thread
## anyway. `Thread` gives an unambiguous `is_alive()` / `wait_to_finish()`
## barrier, which is exactly the contract needed here.
func _request_bed(state: String) -> void:
	if _music_cache.has(state) or _job_thread.has(state) \
			or _music_failed.has(state):
		return
	var t := Thread.new()
	_job_thread[state] = t
	if t.start(_build_bed.bind(state)) != OK:
		# Degrade to silence for this state rather than leaving a pending entry
		# that `wait_for_music` would wait on forever.
		_job_thread.erase(state)
		_music_failed[state] = true

## state -> the Thread synthesising it.
var _job_thread: Dictionary = {}
## state -> the finished stream, written by the worker and read on the main
## thread only after `wait_to_finish()`, which orders the two.
var _job_result: Dictionary = {}

## Runs on a worker thread. Pure arithmetic, resource construction and a plain
## file-backed resource load - no scene tree, no autoload.
##
## `SFXGenerator._bed()` prefers the file baked by `tools/bake_music.gd` and only
## renders when one is missing. That ordering is what keeps a phone honest: the
## baked beds are a few hundred KB each and load in milliseconds, whereas
## rendering the arrangements is tens of seconds of GDScript arithmetic.
func _build_bed(state: String) -> AudioStreamWAV:
	var wav: AudioStreamWAV = SFXGenerator.bed(state)
	_job_result[state] = wav
	return wav

## Installs a finished bed. Called on the main thread only.
##
## The JOIN happens FIRST, before the result is read. The worker writes its
## stream into `_job_result` as its last act, but reading that dictionary
## without joining is a race: the write is not necessarily visible yet, the cast
## yields null, and the state gets marked permanently failed. Reading after
## `wait_to_finish()` makes the write ordered by construction rather than by
## hope - which is what made the BGM state switch fail roughly one run in five.
func _publish_bed(state: String) -> void:
	var t: Thread = _job_thread.get(state, null)
	if t != null:
		# Always joins, so a `Thread` object is never left running at exit.
		t.wait_to_finish()
	_job_thread.erase(state)
	var built: Variant = _job_result.get(state, null)
	_job_result.erase(state)
	if not (built is AudioStreamWAV):
		# A synthesis that produced nothing usable must not retry on every scene
		# change; the app stays silent for that one state instead of paying for
		# it again.
		_music_failed[state] = true
		return
	var bed: AudioStreamWAV = built as AudioStreamWAV
	# Belt and braces on the loop points. The baked files carry
	# `edit/loop_mode=2` so the importer sets this, and `MusicDirector` sets it
	# on anything it renders - but a bed that silently failed to loop would play
	# once and then stop, which is the sort of defect that only shows up as "the
	# music died on the results screen".
	if bed.loop_mode != AudioStreamWAV.LOOP_FORWARD:
		bed.loop_mode = AudioStreamWAV.LOOP_FORWARD
		bed.loop_begin = 0
		bed.loop_end = bed.data.size() / 2
	_music_cache[state] = bed

## Starts the requested bed if it is ready, enabled and not already playing.
##
## A switch of bed is a crossfade, not a cut. Cutting means a hard edge on every
## navigation, and the app navigates constantly - menu to lesson to simulation to
## quiz and back - so that edge was happening several times a minute.
func _start_current_bed() -> void:
	if _music_player == null or not music_enabled or _current_music.is_empty():
		return
	var stream: AudioStream = _music_cache.get(_current_music, null)
	if stream == null:
		return
	if _music_player.stream == stream and _music_player.playing:
		return
	if _music_player.playing and _music_player.stream != null:
		# Move the outgoing bed to the spare player, resuming from where it got
		# to, then bring the new one up underneath it.
		_end_fade()
		_music_fader.stream = _music_player.stream
		_music_fader.volume_db = _music_base_db
		_music_fader.play(_music_player.get_playback_position())
		_music_player.stream = stream
		_music_player.play()
		_music_player.volume_db = _music_base_db - CROSSFADE_DB
		_fade_t = 0.0
		_fading = true
		_home_fade_to = -1e8
		return
	_music_player.stream = stream
	if _current_music == MUSIC_HOME:
		# Fresh start of the home bed: begin just under the resting level and
		# let `_process` ramp up, so the fade-in is a short smooth rise rather
		# than a step in. The fade covers the lazy load of the bed, too.
		_home_fade_to = _music_base_db
		_music_player.volume_db = _music_base_db - 10.0
	else:
		_home_fade_to = -1e8
		_music_player.volume_db = _music_base_db
	_music_player.play()

## Stops any crossfade in flight and silences the spare player.
##
## Also restores the resting level. `duck_music` deliberately does not write to
## either player mid-fade - `_advance_fade` owns them - so a fade that is
## cancelled rather than completed would otherwise leave the current bed sitting
## at whatever the last crossfade step happened to be.
func _end_fade() -> void:
	if _music_fader != null:
		_music_fader.stop()
		_music_fader.stream = null
	_fading = false
	_fade_t = 0.0
	if _music_player != null:
		_music_player.volume_db = _music_base_db

## Collects finished synthesis jobs, advances any crossfade, and starts playback
## for the current state.
##
## This is the whole cost of the lazy scheme: a dictionary walk over a map that
## holds at most five entries and is empty almost always, plus one volume write
## per player while a fade is actually running.
func _process(_delta: float) -> void:
	_track_neural_buffer()
	if not _job_thread.is_empty():
		for state in _job_thread.keys():
			var t: Thread = _job_thread.get(state, null)
			if t == null or t.is_alive():
				continue
			_publish_bed(state)
	_advance_fade(_delta)
	_advance_duck_ramp(_delta)
	_start_current_bed()
	_advance_home_fade(_delta)
	_detect_bundled_end()

## Brings the bed back up to the resting level over `UNDUCK_SEC` seconds.
##
## While a crossfade is running, `_advance_fade` owns both players and derives
## its offsets from `_music_base_db`, so during a fade the ramp only moves the
## base; writing player volumes here would fight the crossfade's own per-frame
## offsets. When no fade is running, the ramp writes the base straight onto the
## players.
func _advance_duck_ramp(delta: float) -> void:
	if not _duck_ramping:
		return
	_duck_elapsed += delta
	if _duck_elapsed >= _duck_sec or absf(_music_base_db - _duck_target) < 0.05:
		_music_base_db = _duck_target
		_duck_ramping = false
		# Always land exactly on target; a crossfade may re-add its offset on
		# its own next frame, but we must not leave the player ducked.
		if _music_player != null:
			_music_player.volume_db = _music_base_db
		if _music_fader != null and _music_fader.playing:
			_music_fader.volume_db = _music_base_db
		return
	_music_base_db += (_duck_target - _music_base_db) * clampf(delta / maxf(0.01, _duck_sec), 0.0, 1.0)
	if not _fading:
		if _music_player != null:
			_music_player.volume_db = _music_base_db
		if _music_fader != null and _music_fader.playing:
			_music_fader.volume_db = _music_base_db

## Ramps the home bed from its quiet start at the resting level. Covers the
## lazy load too: the player starts under `_music_base_db` and this closes the
## gap as soon as the bed is on the bus.
func _advance_home_fade(delta: float) -> void:
	if _home_fade_to <= -1e8 or _music_player == null:
		return
	if not _music_player.playing \
			or not _music_cache.has(MUSIC_HOME) \
			or _music_player.stream != _music_cache[MUSIC_HOME]:
		_home_fade_to = -1e8
		return
	_music_player.volume_db = move_toward(_music_player.volume_db,
		_home_fade_to, delta * HOME_FADE_RATE)
	if absf(_music_player.volume_db - _home_fade_to) < 0.03:
		_home_fade_to = -1e8

## Equal-power crossfade. `sin`/`cos` rather than a linear ramp so the perceived
## level stays put through the middle of the transition instead of dipping.
func _advance_fade(delta: float) -> void:
	if not _fading or _music_fader == null:
		return
	_fade_t += delta / CROSSFADE_SEC
	if _fade_t >= 1.0:
		_music_fader.stop()
		_music_fader.stream = null
		_fading = false
		_music_player.volume_db = _music_base_db
		return
	var k: float = _fade_t * PI * 0.5
	_music_player.volume_db = _music_base_db - CROSSFADE_DB * cos(k)
	_music_fader.volume_db = _music_base_db - CROSSFADE_DB * sin(k)

func stop_music() -> void:
	_end_fade()
	_home_fade_to = -1e8
	if _music_player != null:
		_music_player.stop()
	_current_music = ""

## Drops the bed under narration. Both players follow, and the crossfade offset
## rides on top of the new base, so a fade that is running when the user taps a
## speaker button does not jump back to full level.
##
## Muting (`on`) is IMMEDIATE - the quiz verdict modal and the pause button must
## not wait. Restoring (`off`) is a short ramp, so the bed comes back up over
## ~350 ms instead of slamming in: the resume moment stays gentle.
func duck_music(on: bool) -> void:
	# `_resting_music_base_db` remembers the exact level to return to; nothing
	# here depends on music being enabled or on a crossfade, and restoring
	# never re-starts a disabled bed.
	if on:
		if not _ducked and _music_base_db > -18.0:
			# Capture the real resting level, not an already-ducked or
			# mid-crossfade value, so restoration cannot land quiet.
			_resting_music_base_db = _music_base_db
		_ducked = true
		_duck_target = _resting_music_base_db + linear_to_db(DUCK_RATIO)
		_duck_sec = DUCK_SEC
		_duck_elapsed = 0.0
		_duck_ramping = true
		return
	if not _ducked and not _duck_ramping:
		return
	_ducked = false
	_duck_target = maxf(_resting_music_base_db, -9.0)
	_duck_sec = UNDUCK_SEC
	_duck_elapsed = 0.0
	_duck_ramping = true

# ---------------------------------------------------------------- SFX

func sfx(name: String, pitch: float = 1.0, volume_db: float = -3.0) -> void:
	if not sfx_enabled:
		return
	if not _sfx_cache.has(name):
		var stream: AudioStream = _generate_sfx(name)
		if stream == null:
			return
		_sfx_cache[name] = stream
	_sfx_seq += 1
	_sfx_log.append({
		"name": name,
		"pitch": pitch,
		"volume_db": volume_db,
		"seq": _sfx_seq,
		"msec": Time.get_ticks_msec(),
	})
	if _sfx_log.size() > SFX_LOG_LIMIT:
		_sfx_log.pop_front()
	_play(_sfx_cache[name], pitch, volume_db)

## ---------------------------------------------------------------- SEMANTIC API
##
## The four entry points below are the vocabulary the simulations speak. They
## are thin wrappers over `sfx()` on purpose: there is still exactly ONE pool,
## ONE cache and ONE place that applies `sfx_enabled`, so a second sound system
## cannot drift from the first.

## UI feedback: taps, selections, confirmations.
func play_ui_sound(name: String, pitch: float = 1.0) -> void:
	sfx(name, pitch)

## A physics one-shot by name. Used for brakes, springs, pushes and landings.
func play_simulation_sound(name: String, pitch: float = 1.0,
		volume_db: float = -3.0) -> void:
	sfx(name, pitch, volume_db)

## Contact loudness from a normalised intensity in [0, 1].
##
## The thresholds are deliberately wide apart: a light tap, a solid hit and a
## heavy collision should be three recognisable events, not one event at three
## nearly equal gains. The caller still owns cooldowns and pitch variation so
## two collisions in the same frame cannot stack into a clipped spike.
## Returns the selected event name so a caller can log exactly what played.
func play_collision_sound(intensity: float, pitch: float = 1.0) -> String:
	var i: float = clampf(intensity, 0.0, 1.0)
	var name := "phys_impact_soft"
	if i >= 0.68:
		name = "phys_impact_hard"
	elif i >= 0.30:
		name = "phys_impact_medium"
	# The assets already have deliberately different peaks; this adds a small
	# loudness ramp so a fast collision reads as heavier, not just harder.
	sfx(name, pitch, lerpf(-4.0, 0.0, i))
	return name

## The existing achievement/completion identity, kept in one place so every
## simulation ends on the same sound.
func play_completion_sound() -> void:
	sfx("sim_complete")

## Loads effects into the cache without playing them. Used at lab setup for the
## handful of events that must be immediate on first touch; every other effect
## still loads lazily.
func preload_sfx(names: Array) -> void:
	for n in names:
		var name := str(n)
		if _sfx_cache.has(name):
			continue
		var stream: AudioStream = _generate_sfx(name)
		if stream != null:
			_sfx_cache[name] = stream

## True when a bundled file exists for this event (tests and diagnostics).
func has_sfx(name: String) -> bool:
	return SFX_FILES.has(name) and _bundled_sfx(name) != null

## How many of the shared one-shot players are currently playing. Loops owned
## by a lab do not appear here; they are not on this pool by design.
func active_sfx_players() -> int:
	var n: int = 0
	for p in _sfx_players:
		if p.playing:
			n += 1
	return n

## A copy of the dispatch ring, oldest first. Each entry is
## `{name, pitch, seq, msec}`.
func sfx_event_log() -> Array:
	return _sfx_log.duplicate(true)

func clear_sfx_event_log() -> void:
	_sfx_log.clear()

## A copy of the voice dispatch ring, oldest first. Each entry is
## `{file, seq, msec}` for one clip handed to the narration player.
## Dispatch order is the order clips are heard in; the ring makes that order
## observable without sampling the player's current stream.
func voice_event_log() -> Array:
	return _voice_log.duplicate(true)

func clear_voice_event_log() -> void:
	_voice_log.clear()

func _play(stream: AudioStream, pitch: float, volume_db: float = -3.0) -> void:
	if stream == null or _sfx_players.is_empty():
		return
	for p in _sfx_players:
		if not p.playing:
			p.stream = stream
			p.pitch_scale = pitch
			# Every play resets the level, so an impact's louder setting cannot
			# leak into the next UI click that reuses this player.
			p.volume_db = volume_db
			p.play()
			return
	# Pool exhausted: drop the sound instead of stealing player 0. Reassigning
	# `stream` on a player that is actively being mixed by the OpenSL
	# callback crashed the app on the Galaxy A52 with the same deterministic
	# SIGSEGV family as the SimAudio voice lifecycle (see sim_audio.gd). A
	# dropped one-shot under eight-way contention is inaudible in practice;
	# the caller-side cooldowns already rate-limit dispatches.

## Real CC0 sound effects, bundled locally.
##
## `assets/audio/sfx/<name>.ogg`: Kenney "Interface Sounds" (CC0) for the
## transition sweep, and OpenGameArt CC0 effects by MedicineStorm, M1chiboi and
## Snabisch (see AUDIO_CREDITS.md) for everything else. Each event maps to one
## file, so a sound is never fired twice for one action and every event has a
## real, mixed sound rather than a synthesised tone. The synthesiser in
## `sfx_generator.gd` is kept only as a fallback for an event with no file, so
## a missing asset degrades instead of going silent. All effects were peak-
## normalised offline so no interaction produces a volume spike.
const SFX_DIR := "res://assets/audio/sfx/"

## Every sound the app can play, and the bundled file that provides it.
const SFX_FILES := {
	"back": "back.ogg",
	"badge": "badge.ogg",
	"click": "click.ogg",
	"confirm": "confirm.ogg",
	"correct": "correct.ogg",
	"countdown_tick": "countdown_tick.ogg",
	"error": "error.ogg",
	"lock": "lock.ogg",
	"popup_close": "popup_close.ogg",
	"popup_open": "popup_open.ogg",
	"quiz_complete": "quiz_complete.ogg",
	"quit": "quit.ogg",
	"reset": "reset.ogg",
	"select": "select.ogg",
	"sim_action": "sim_action.ogg",
	"sim_complete": "sim_complete.ogg",
	"sim_start": "sim_start.ogg",
	# Physics effects, original in-house synthesis (see tools/bake_sim_sfx.py).
	# The three loops are seam-crossfaded and imported with loop_mode=2; the
	# one-shots are peak-normalised so a strong impact is measurably stronger
	# than a light one before any per-event gain is applied.
	"phys_roll": "phys_roll.wav",
	"phys_slide": "phys_slide.wav",
	"phys_wind": "phys_wind.wav",
	"phys_impact_soft": "phys_impact_soft.wav",
	"phys_impact_medium": "phys_impact_medium.wav",
	"phys_impact_hard": "phys_impact_hard.wav",
	"phys_push": "phys_push.wav",
	"phys_brake": "phys_brake.wav",
	"phys_spring": "phys_spring.wav",
	"phys_land": "phys_land.wav",
	"phys_stop": "phys_stop.wav",
	"phys_slip": "phys_slip.wav",
	"phys_rope": "phys_rope.wav",
	# Bus engine (First Law) and coin-drop bench (First Law playground).
	# Same in-house synthesiser and licence; see AUDIO_CREDITS.md.
	"phys_engine_idle": "phys_engine_idle.wav",
	"phys_engine_start": "phys_engine_start.wav",
	"phys_engine_rev": "phys_engine_rev.wav",
	"phys_coin_spin": "phys_coin_spin.wav",
	"phys_coin_bounce": "phys_coin_bounce.wav",
	"phys_coin_roll": "phys_coin_roll.wav",
	"phys_coin_rest": "phys_coin_rest.wav",
	"time_up": "time_up.ogg",
	"toggle": "toggle.ogg",
	"transition": "transition.ogg",
	"wrong": "wrong.ogg",
	"xp": "xp.ogg",
}

## Loads a bundled effect, or null when the file is absent.
func _bundled_sfx(name: String) -> AudioStream:
	if not SFX_FILES.has(name):
		return null
	var path: String = SFX_DIR + str(SFX_FILES[name])
	if not ResourceLoader.exists(path):
		return null
	return load(path) as AudioStream

func _generate_sfx(name: String) -> AudioStream:
	# Bundled CC0/original file first; the synthesiser is only a safety net.
	var bundled := _bundled_sfx(name)
	if bundled != null:
		return bundled
	match name:
		"click": return SFXGenerator.click()
		"select": return SFXGenerator.select()
		"back": return SFXGenerator.back()
		"popup_open": return SFXGenerator.popup_open()
		"popup_close": return SFXGenerator.popup_close()
		"transition": return SFXGenerator.transition()
		"correct": return SFXGenerator.correct()
		"wrong": return SFXGenerator.wrong()
		"xp": return SFXGenerator.xp_reward()
		"badge": return SFXGenerator.badge_unlock()
		"sim_start": return SFXGenerator.sim_start()
		"sim_action": return SFXGenerator.sim_action()
		"sim_complete": return SFXGenerator.sim_complete()
		"countdown_tick": return SFXGenerator.countdown_tick()
		"time_up": return SFXGenerator.time_up()
	return null
func set_music_enabled(enabled: bool) -> void:
	music_enabled = enabled
	SaveStore.set_setting("music_enabled", enabled)
	if not enabled:
		_end_fade()
		if _music_player != null:
			_music_player.stop()
		return
	if _current_music.is_empty():
		# On the Home screen the re-enabled bed is the signature one.
		play_music(MUSIC_HOME if home_screen_active else MUSIC_MENU)
		return
	# The bed may still be loading. `_process` starts it the moment it lands, so
	# re-enabling mid-load is not a dead end.
	_start_current_bed()

func set_sfx_enabled(enabled: bool) -> void:
	sfx_enabled = enabled
	SaveStore.set_setting("sfx_enabled", enabled)
	if enabled:
		sfx("click")

# ---------------------------------------------------------------- SPEECH
##
## The teacher's voice.
##
## ## WHAT SPEAKS
##
## The specification puts a speaker control beside every key term, on both
## the English and the Tagalog definition, on the lesson pages, beside the
## Progress Check question and on the law cards. Those controls are only
## worth having if they speak, so this is a real implementation rather than
## decoration.
##
## ## HOW IT SPEAKS
##
## TWO paths, and the first one is the one that is used:
##
##   1. **THE BUNDLED VOICE.** Every string the app can ask to hear was
##      spoken ONCE, at build time, by one male teacher voice (Kokoro
##      `am_michael`, Apache-2.0), and ships in the package as OGG Vorbis.
##      The app looks the string up and plays the clip. There is no model in
##      the APK, no runtime synthesis, no warm-up, and the voice is the
##      SAME on every phone: one identity, the one the brief asked for.
##
##   2. **THE PLATFORM SERVICE**, for the strings the bundled voice does
##      not cover - the Tagalog-only sentences, which no open neural voice
##      can pronounce. Godot's `DisplayServer.tts_*` reaches the device's
##      own engine, so this path is offline too, as long as the device has
##      the language installed.
##
## ## WHY THE PLATFORM VOICE IS NOW CHOSEN BY GENDER
##
## It used to take the FIRST voice the platform reported for the language
## and never looked at anything else. On a typical phone that first voice
## is the DEFAULT one, which is female - which is where the complaint that
## started this work came from. The chooser below reads each voice's id
## and NAME, prefers a voice that says it is male, prefers a LOCAL voice
## over a network one, and then pins its choice so the voice cannot change
## from one lesson to the next.
##
## ## THE SPOKEN TEXT IS NOT THE DISPLAYED TEXT
##
## `F = ma` is shown on the screen and said as "F equals m a". The rules
## live in `data/voice_pronunciation.json` and are applied by `VoiceText`.
## The screen is never edited to suit the voice.

## =========================================================================
## SPEECH INTERRUPTION IS CENTRALISED HERE
## =========================================================================
##
## WHY THIS EXISTS
##
## Speech used to be started and never explicitly cancelled. `stop_speaking()`
## stopped the two outputs, but almost nothing called it: changing screen, Back,
## opening a dialog, tapping another control or backgrounding the app left the
## teacher talking over the new screen. Worse, `_on_voice_finished()` advanced
## `_voice_queue` unconditionally, so a `finished` signal that arrived after a
## stop could start the next queued clip into a screen the learner had already
## left.
##
## The fix is one cancellation path, `_cancel_speech()`, and one token,
## `_speech_generation`:
##
##   - every stop, and every new request, increments the generation;
##   - `_voice_generation` records the generation of the queue that is allowed
##     to play;
##   - `_on_voice_finished()` and `_play_next_voice()` return immediately when
##     their token is stale, so an old queue can never resume;
##   - the `finished` signal is disconnected while idle, so no stale callback is
##     even delivered;
##   - BOTH outputs are stopped: the bundled OGG player and the platform TTS
##     engine, behind `TTSOutput` (a tiny seam so the platform path is testable
##     without a device).
##
## `_input()` cancels on the next real press, which is what makes "tap another
## control" work without every screen having to remember to call anything. It
## deliberately ignores a press that lands on the speaker that is currently
## talking, so the speaker button keeps its own stop/play behaviour.

## The platform text-to-speech engine, behind one seam.
##
## Production uses DisplayServer directly. The verification harness replaces
## this with a recorder so it can prove that an interruption really issues the
## platform stop, on a machine that has no TTS engine at all.
class TTSOutput extends RefCounted:
	func available() -> bool:
		return DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH)

	func speaking() -> bool:
		return available() and DisplayServer.tts_is_speaking()

	func paused() -> bool:
		return available() and DisplayServer.tts_is_paused()

	func stop() -> void:
		if available():
			DisplayServer.tts_stop()

	func speak(text: String, voice: String, volume: int, pitch: float,
			rate: float) -> void:
		if available():
			DisplayServer.tts_speak(text, voice, volume, pitch, rate)

	func pause() -> void:
		if available():
			DisplayServer.tts_pause()

	func resume() -> void:
		if available():
			DisplayServer.tts_resume()

var _tts_output = TTSOutput.new()

## The QnVoice Filipino VoxCPM2 neural runtime (GGUF `voxcpm2-cli`).
## `available()` answers false when the binary or the model files are not
## shipped, so narration simply uses the paths below.
var _neural: VoxCPM2Runtime = VoxCPM2Runtime.new()

## True while a neural sentence is being generated off the main thread.
var _neural_busy: bool = false
## The worker that generates the neural sentence; joined on completion.
var _neural_thread: Thread = null
## Set during teardown so deferred worker callbacks become no-ops.
var _shutting_down: bool = false

## The bundled narration player. It sits on the SFX bus because narration is
## an effect, not a bed, and the bed is ducked while it runs.
var _voice_player: AudioStreamPlayer
## Current per-queue gain; Filipino clips are offline-normalized to ~-16 LUFS.
var _voice_gain_db: float = -1.0

## The clips still to play, when a lesson page is read as a sequence.
var _voice_queue: Array = []
var _voice_index: int = 0

## True while a bundled clip is dispatched and the current unit has not been
## consumed yet. The end-of-clip is detected by `_process` from what the
## player reports (`playing == false`) rather than only by the `finished`
## callback, because the callback can arrive AFTER this autoload has already
## run for the frame - which let a cleanup path destroy an in-flight queue
## and silently drop every unit after the first. The two paths funnel into
## `_advance_after_clip()`, which this flag makes idempotent.
var _bundled_awaiting_end: bool = false
## True once the player has confirmed the current clip actually started.
## Without it, a driver that defers `play()` would make "never playing"
## indistinguishable from "finished" and advance the queue instantly.
var _bundled_start_confirmed: bool = false
## When the current clip was dispatched, for the never-started failsafe.
var _bundled_dispatched_msec: int = 0

## Monotonic cancellation token. Anything that starts or stops speech moves it
## forward; a queue carrying an older value is not allowed to play.
var _speech_generation: int = 0
## The generation the CURRENT queue belongs to, or -1 when no bundled queue is
## active. `_on_voice_finished()` checks it, so a stale `finished` is a no-op.
var _voice_generation: int = -1

## True while an utterance has been handed to the platform engine. Platform
## TTS reports completion asynchronously, so this is cleared by `_process` once
## the engine has actually finished (or never started).
var _platform_active: bool = false
var _platform_seen: bool = false
var _platform_started_msec: int = 0

var _tts_probed: bool = false
var _tts_voices: Array = []
var _tts_index: Dictionary = {}
var _tts_speaking_node: Node = null
## The text and language the current utterance carries, recorded when it
## starts. The speaker-button logic compares a new press against this: the
## same button with the same text stops; a different text replaces. Without
## it, "is anything speaking" was the only test, and tapping entry B while
## entry A played stopped A and never played B.
var _speaking_label: String = ""
var _speaking_lang: String = ""
## The control whose `tree_exiting` is being watched for the current utterance.
## Kept so starting a second utterance does not leave a duplicate connection on
## the first speaker.
var _watched_speaker: Node = null

## The platform engine takes ONE utterance and has no pause control, so a
## passage is delivered as a queue of sentences with a measured gap between
## them. That gap is the natural pause a teacher takes between ideas; without
## it the engine reads a whole definition as one unbroken block.
const PLATFORM_SENTENCE_GAP_MSEC := 240
var _platform_queue: Array[String] = []
var _platform_index: int = 0
var _platform_voice_id: String = ""
var _platform_next_msec: int = 0
## The cancellation token the platform queue belongs to. A queue stamped with
## an older token is dead and must never speak its next sentence on a screen
## the learner has already left.
var _platform_generation: int = -1

## The speaking speed a teacher would use: slow, normal, or a little faster.
## It is applied to the bundled clips as a playback rate and to the platform
## service as its own rate parameter.
const SPEECH_SPEEDS := {"slow": 0.85, "normal": 1.0, "fast": 1.15}
var speech_speed_key: String = "normal"

## True when a voice exists for `lang` ("en" or "tl"), either bundled or on
## the platform, or for English when the requested language has none.
##
## The BUNDLED voice counts, and it is the greater part of the answer: it
## needs no engine on the device, so a speaker control greyed out because
## "this phone has no text-to-speech service" would be wrong on every
## device that has the teacher's voice and no engine at all.
##
## FOR FILIPINO THE ANSWER IS STRICTER, and deliberately so. The bundled
## clips are English speech; a Tagalog sentence has no clip. When the device
## has no Filipino voice the app must NOT fall back to its English voice and
## read Tagalog with English phonology, because that is exactly the failure
## the brief describes. The speaker control then offers the readable
## fallback instead.
func can_speak(lang: String = "") -> bool:
	if VoiceText.is_filipino(lang):
		return _neural.available() \
			or VoiceCorpus.has_language("tl") or not _voice_for(lang).is_empty()
	return not _voice_for(lang).is_empty() or VoiceCorpus.can_serve(lang)

## Speaks `text`. Returns false when no voice is available, so a caller can
## fall back rather than assume success.
##
## `speaker` is an optional node to flag as speaking; the UI uses it to tint
## the control green while the voice runs, as the specification's
## `.say.speaking` state does.
func speak(text: String, lang: String = "", speaker: Node = null) -> bool:
	var who: String = text.strip_edges()
	if who.is_empty():
		return false
	if not sfx_enabled:
		# Pronunciation is audio, so the Sound Effects setting governs it too.
		return false
	# WHICH LANGUAGE IS ACTUALLY BEING SPOKEN.
	# Not every unit in the Tagalog column is Tagalog: 129 sentences are still
	# the English original. An English sentence must be spoken with English
	# rules and an English voice, or the app reads "identify the tendency for
	# an object" with Filipino phonology.
	var voice_lang: String = _spoken_language(who, lang)
	var spoken: String = VoiceText.speakable(who, voice_lang)
	if spoken.is_empty():
		return false
	# A NEW REQUEST IS AN INTERRUPTION. This runs before either output is
	# chosen, so sentence A stops even if B turns out to have no voice at all.
	# The speaker control's own second tap never reaches here: `ref_kit` checks
	# `is_speaking()` first and calls `stop_speaking()` itself.
	_cancel_speech()
	_speaking_label = who
	_speaking_lang = lang
	# The bundled voice first. Fixed educational text uses its recording FIRST:
	# no inference, no download and no import on the student's device.
	# An exact match on the original fixed target is authoritative WITHIN the
	# requested language: some already-spoken Filipino strings are not
	# idempotent under speakable(), so reapplying pronunciation conversion
	# must not hide their approved OGG. But a same-language clip for the
	# speakable form outranks a cross-language clip for the raw form -
	# otherwise an English narration can be read by the Filipino voice
	# whenever the raw text also exists in the TL bank (e.g. the term
	# "Free-Body Diagram (FBD)", whose EN clip is keyed by "(F B D)").
	# clip_for()'s cross-language fallback remains the last resort.
	var clip := VoiceCorpus.clip_for_language(who, voice_lang)
	var bundled_body := who
	if clip == "":
		clip = VoiceCorpus.clip_for_language(spoken, voice_lang)
		bundled_body = spoken
	if clip == "":
		clip = VoiceCorpus.clip_for(who, voice_lang)
		bundled_body = who
	if clip == "":
		clip = VoiceCorpus.clip_for(spoken, voice_lang)
		bundled_body = spoken
	if clip != "":
		return _play_bundled([bundled_body], voice_lang, speaker)
	if VoiceText.is_filipino(voice_lang):
		# Development diagnostic: name the exact content ID and the reason,
		# instead of silently reaching for system TTS.
		push_warning("FILIPINO_CLIP_MISSING id=%s reason=no bundled clip for '%s'" %
			[VoiceCorpus.filipino_id(spoken), spoken])
	# Dynamic Filipino text with no clip may use the development GGUF runtime
	# if it happens to be installed. It must never fall to an English voice.
	if VoiceText.is_filipino(voice_lang) and _neural.available() and _voxcpm_enabled():
		if not _neural.files_present():
			neural_download_status.emit(
				"Filipino voice model is not ready yet. %s" % _model_setup_message())
			return false
		return _play_neural(spoken, speaker)
	# The platform service for what the bundled voice cannot say.
	return _play_platform(spoken, voice_lang, speaker)

## The language the SPEECH is in, which is not always the language of the
## screen.
##
## The Tagalog column contains a number of sentences that were never
## translated; those are English and must be spoken as English. Everything
## else keeps the requested language, so a genuine Filipino sentence can only
## ever reach a Filipino voice.
func _spoken_language(text: String, lang: String) -> String:
	if not VoiceText.is_filipino(lang):
		return lang
	if VoiceText.looks_tagalog(VoiceText.split(text, lang)):
		return lang
	# A FIXED Tagalog target can be a single loanword ("Force", "Mass") or a
	# short phrase with no function word for the heuristic to find. If a
	# bundled Filipino recording exists for the Tagalog spoken form, that is
	# proof the line was authored as Filipino: keep it Filipino so the
	# recording is used and the English voice is never substituted.
	var tl_spoken := VoiceText.speakable(text, lang)
	if not tl_spoken.is_empty() and VoiceCorpus.clip_for(tl_spoken, "tl") != "":
		return lang
	return "en"

## Speaks a sequence of strings, one after the other.
##
## The lesson pages are read as their own lines, and each line is a thing
## the app might also ask for on its own, so each is looked up separately.
## When every line has a bundled clip they are played one after another;
## when any of them does not, the whole passage goes to the platform
## service in one utterance, which is better than a gap in the middle of a
## sentence.
func speak_units(units: Array, lang: String = "", speaker: Node = null) -> bool:
	if not sfx_enabled:
		return false
	var plan: Array = speech_plan(units, lang)
	if plan.is_empty():
		return false
	_cancel_speech()
	var label_parts: Array[String] = []
	for unit_text in units:
		var piece: String = str(unit_text).strip_edges()
		if not piece.is_empty():
			label_parts.append(piece)
	_speaking_label = "
".join(label_parts)
	_speaking_lang = lang
	var neural_count := 0
	for entry in plan:
		var route := str(entry.get("route", ""))
		if route == "neural":
			neural_count += 1
		elif route == "filipino-unavailable":
			neural_download_status.emit("Filipino voice model is not ready yet. "
				+ _model_setup_message())
	if neural_count == 0:
		# No Filipino voice is available: keep the original English behaviour
		# exactly (bundled clips first, device voice for anything unclipped).
		var bodies: Array[String] = []
		var voice_lang := str(plan[0].get("lang", lang))
		for entry in plan:
			bodies.append(str(entry.get("text", "")))
		var all_bundled := true
		for body in bodies:
			if VoiceCorpus.clip_for(body, voice_lang) == "":
				all_bundled = false
				break
		if all_bundled:
			return _play_bundled(bodies, voice_lang, speaker)
		return _play_platform(", ".join(bodies), voice_lang, speaker, bodies)
	if neural_count == plan.size():
		# A whole Filipino passage: one neural request keeps the approved voice
		# continuous across sentence boundaries.
		var joined := ""
		for entry in plan:
			if joined != "":
				joined += ". "
			joined += str(entry.get("text", ""))
		return _play_neural(joined, speaker)
	# Mixed-language passage. Never let the English voice read a Filipino
	# segment: render the Filipino segments with VoxCPM2 on a worker and keep
	# the English clips (or device voice) for the English segments.
	return _play_mixed_units(plan, speaker)


## The per-segment decision used by `speak_units` and by the automated tests.
## Every entry is {"text", "lang", "route"} and the order matches the content.
func speech_plan(text_or_units: Variant, lang: String = "") -> Array:
	var raw: Array = []
	if typeof(text_or_units) == TYPE_ARRAY:
		raw = text_or_units
	else:
		raw = [text_or_units]
	var plan: Array = []
	for unit in raw:
		var body := str(unit).strip_edges()
		if body.is_empty():
			continue
		# Bilingual `EN|TL` rows: each half takes its own voice. A half that is
		# only a loanword is NOT trusted as Filipino just because the row is TL.
		var pieces := body.split("|", false)
		var from_pipe := pieces.size() > 1
		for piece in pieces:
			var part := str(piece).strip_edges()
			if part.is_empty():
				continue
			var part_lang := _segment_language(part, lang, from_pipe)
			var spoken := VoiceText.speakable(part, part_lang)
			if spoken.is_empty():
				continue
			var part_body := part.strip_edges()
			var route := "platform"
			var output_text := spoken
			# Fixed bundled targets are keyed by their authored spoken text.
			# Check that exact form before speakable() changes pronunciation;
			# retain it in the plan so bundled playback can load the same OGG.
			# Same-language first: a clip in the requested language (raw form,
			# then speakable form) outranks a cross-language clip for the raw
			# form, so English text is never read by the Filipino voice when
			# an English clip exists (see speak()). clip_for()'s fallback
			# remains the last resort before the platform route.
			if VoiceCorpus.clip_for_language(part_body, part_lang) != "":
				route = "bundled"
				output_text = part_body
			elif VoiceCorpus.clip_for_language(spoken, part_lang) != "":
				route = "bundled"
			elif VoiceCorpus.clip_for(part_body, part_lang) != "":
				route = "bundled"
				output_text = part_body
			elif VoiceCorpus.clip_for(spoken, part_lang) != "":
				route = "bundled"
			elif VoiceText.is_filipino(part_lang):
				route = "neural" if _neural_available_for_speech() else "filipino-unavailable"
			plan.append({"text": output_text, "lang": part_lang, "route": route})
	return plan


func _neural_available_for_speech() -> bool:
	return _neural != null and _neural.available() and _neural.files_present() \
		and _voxcpm_enabled()


func _segment_language(text: String, lang: String, from_pipe: bool = false) -> String:
	if not VoiceText.is_filipino(lang):
		return "" if lang.is_empty() else lang
	if VoiceText.looks_tagalog(text):
		return "tl"
	# In an `EN|TL` row a bare loanword is the untranslated English half; do
	# not promote it to Filipino just because another half of the row is TL.
	if from_pipe:
		return "en"
	# A single science loanword ("Inertia", "Force") has no function words for
	# the heuristic. The caller explicitly asked for Filipino, so honour it;
	# a multi-word row still left in English after translation stays English.
	if not text.contains(" ") and not text.contains("|"):
		return "tl"
	return "en"


var _mixed_thread: Thread = null
var _post_platform_lines: Array[String] = []
var _post_platform_lang: String = "en"
var _post_platform_generation: int = -1


func _play_mixed_units(plan: Array, speaker: Node) -> bool:
	var texts: Array[String] = []
	for entry in plan:
		if str(entry.get("route", "")) == "neural":
			texts.append(str(entry.get("text", "")))
	var th := Thread.new()
	var err := th.start(_mixed_worker.bind(texts, _speech_generation, plan, speaker))
	if err != OK:
		return false
	_mixed_thread = th
	return true


func _mixed_worker(texts: Array[String], gen: int, plan: Array, speaker: Node) -> void:
	var paths: Array[String] = []
	for text in texts:
		if _shutting_down:
			return
		paths.append(_neural.generate(text))
	call_deferred("_mixed_ready", paths, gen, plan, speaker)


func _mixed_ready(paths: Array[String], gen: int, plan: Array, speaker: Node) -> void:
	var th := _mixed_thread
	_mixed_thread = null
	if th != null and th.is_started():
		th.wait_to_finish()
	if _shutting_down or gen != _speech_generation:
		return
	var streams: Array = []
	var platform_lines: Array[String] = []
	var pi := 0
	for entry in plan:
		var route := str(entry.get("route", ""))
		var body := str(entry.get("text", ""))
		if route == "neural":
			var path := str(paths[pi]) if pi < paths.size() else ""
			pi += 1
			var stream: AudioStream = null
			if path != "" and FileAccess.file_exists(path):
				stream = load(path)
			# A failed Filipino render is NOT replaced with an English clip.
			if stream != null:
				streams.append(stream)
		elif route == "bundled":
			var bundled := VoiceCorpus.stream_for(body, str(entry.get("lang", "en")))
			if bundled != null:
				streams.append(bundled)
		else:
			platform_lines.append(body)
	if platform_lines.is_empty():
		if not streams.is_empty():
			_play_streams(streams, "en", speaker)
		return
	_post_platform_lines = platform_lines
	_post_platform_lang = "en"
	_post_platform_generation = gen
	if streams.is_empty():
		_start_post_platform(speaker)
	else:
		_play_streams(streams, "en", speaker)


func _start_post_platform(speaker: Node) -> void:
	if _post_platform_lines.is_empty():
		return
	var lines := _post_platform_lines.duplicate()
	var lang := _post_platform_lang
	_post_platform_lines.clear()
	_post_platform_generation = -1
	_play_platform(", ".join(lines), lang, speaker, lines)

## The bundled voice: one clip, or a queue of them.
func _play_bundled(units: Array, lang: String, speaker: Node) -> bool:
	var streams: Array = []
	for body in units:
		var stream: AudioStream = VoiceCorpus.stream_for(body, lang)
		if stream == null:
			if VoiceText.is_filipino(lang):
				push_warning("FILIPINO_CLIP_LOAD_FAILED id=%s reason=cannot load bundled OGG" %
					VoiceCorpus.filipino_id(str(body)))
			return false
		streams.append(stream)
	return _play_streams(streams, lang, speaker)


## Plays a ready queue of narration streams. Shared by the bundled clips and
## the QnVoice neural sentences: both are "the narration starts now, the bed
## ducks, and the queue ends the moment the clips run out."
func _play_streams(streams: Array, lang: String, speaker: Node) -> bool:
	if streams.is_empty():
		return false
	_voice_gain_db = VOICE_TL_DB if VoiceText.is_filipino(lang) else VOICE_EN_DB
	duck_music(true)
	set_meta("speaking", true)
	_tts_speaking_node = speaker
	_watch_speaker_exit(speaker)
	_voice_queue = streams
	_voice_index = 0
	_bundled_awaiting_end = false
	_bundled_start_confirmed = false
	_bundled_dispatched_msec = 0
	# The queue is stamped with the generation the caller's cancellation left
	# behind. Every later stop moves the generation on, so this queue is dead the
	# moment it is interrupted.
	_voice_generation = _speech_generation
	_connect_voice_finished()
	_play_next_voice()
	return true

## =========================================================================
## THE QnVOICE FILIPINO NEURAL VOICE
## =========================================================================

## The user-facing toggle for the neural voice, persisted in the settings file.
## The English teacher's voice is unaffected: it always uses the bundled clips.
func _voxcpm_enabled() -> bool:
	return bool(SaveStore.get_setting("voxcpm_enabled", true))

func voxcpm_enabled() -> bool:
	return _voxcpm_enabled()

func set_voxcpm_enabled(enabled: bool) -> void:
	SaveStore.set_setting("voxcpm_enabled", bool(enabled))

func neural_android_status() -> Dictionary:
	if _neural != null and _neural.has_method("android_capability"):
		return _neural.android_capability()
	return {"is_android": false, "android_native_available": false, "model_present": false}


## ---------------------------------------------------------------------------
## AUTOMATIC MODEL SETUP (no file picking in normal use)
## ---------------------------------------------------------------------------
## The student never selects a GGUF. On first Android launch AudioManager
## streams the three pinned files into app-private storage and verifies each
## one before exposing it to the runtime. After that the app is fully offline.
signal neural_download_status(text: String)
signal neural_download_progress(file: String, done: int, total: int)
signal neural_download_finished(ok: bool, message: String)

var _model_downloader: VoxCPM2ModelDownloader = null

func is_downloading_models() -> bool:
	return _model_downloader != null and _model_downloader._active


func model_download_status() -> String:
	if _model_downloader == null:
		return ""
	return "idle" if not _model_downloader._active else "downloading"


func _start_model_download() -> void:
	if _model_downloader != null and is_instance_valid(_model_downloader):
		return
	var d := VoxCPM2ModelDownloader.new()
	d.name = "VoxCPM2ModelDownloader"
	add_child(d)
	d.status.connect(_on_model_download_status)
	d.progress.connect(_on_model_download_progress)
	d.finished.connect(_on_model_download_finished)
	_model_downloader = d
	d.start()


func _on_model_download_status(text: String) -> void:
	neural_download_status.emit(text)


func _on_model_download_progress(file: String, done: int, total: int) -> void:
	neural_download_progress.emit(file, done, total)


func _on_model_download_finished(ok: bool, message: String) -> void:
	neural_download_finished.emit(ok, message)


func _model_setup_message() -> String:
	if is_downloading_models():
		return "Downloading in the background; speech starts automatically."
	if OS.get_name() == "Android":
		return "Check your connection, then reopen Settings to retry."
	return "Model files are missing."


## PHASE 7 FIX: ordinary-user model import through Android's SAF picker.
##
## The Settings screen starts this and listens for progress; the actual copy
## runs on a worker thread so a ~1 GB GGUF never freezes the UI. AudioManager
## owns the dialog and the thread (not the screen), so leaving Settings
## mid-import cannot abandon the copy or leak the worker.
signal neural_import_status(text: String)
signal neural_import_finished(ok: bool, message: String)

var _importing_models: bool = false
var _import_dialog: FileDialog = null

func is_importing_models() -> bool:
	return _importing_models

func import_voxcpm_models() -> void:
	if _importing_models:
		return
	if _neural == null:
		neural_import_finished.emit(false, "Neural runtime unavailable.")
		return
	_importing_models = true
	_import_models_async()

func _import_models_async() -> void:
	# Exact approved sizes (bytes). Order is deliberate: the two GGUFs first,
	# the tiny WAV last, so a cancel early leaves nothing half-imported.
	var files: Array = [
		["voice-language.gguf", 1002374880],
		["voice-acoustic.gguf", 1077740192],
		["voice-reference.wav", 143410],
	]
	for entry in files:
		var name := str(entry[0])
		var want := int(entry[1])
		neural_import_status.emit("Select %s (%.0f MB)..." % [name, float(want) / 1048576.0])
		var picked: String = await _pick_model_file("Select %s" % name)
		if picked == "":
			_finish_model_import(false, "Import canceled. Existing model files were left unchanged.")
			return
		neural_import_status.emit("Copying %s..." % name)
		var res: Dictionary = await _copy_model_file(picked, name)
		if not bool(res.get("ok", false)):
			_finish_model_import(false, "Import failed for %s: %s" % [name, str(res.get("error", "unknown error"))])
			return
	_finish_model_import(true, "Import complete: all three VoxCPM2 files verified.")

func _finish_model_import(ok: bool, message: String) -> void:
	_importing_models = false
	neural_import_status.emit(message)
	neural_import_finished.emit(ok, message)

## Shows the system file picker. On Android this is ACTION_OPEN_DOCUMENT
## (SAF) and returns a `content://` URI; on desktop it falls back to the
## in-engine dialog and returns a normal path. Either is accepted by the copy.
func _pick_model_file(title: String) -> String:
	if _import_dialog != null and is_instance_valid(_import_dialog):
		_import_dialog.queue_free()
		_import_dialog = null
	var dlg := FileDialog.new()
	dlg.title = title
	dlg.use_native_dialog = true
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dlg.filters = PackedStringArray(["*.* ; All files"])
	add_child(dlg)
	_import_dialog = dlg
	var picked := ""
	var done := [false]
	dlg.file_selected.connect(func(p: String) -> void:
		picked = p
		done[0] = true
	)
	dlg.canceled.connect(func() -> void:
		done[0] = true
	)
	dlg.popup_centered()
	while not done[0]:
		await get_tree().process_frame
		if not is_instance_valid(dlg):
			return ""
	dlg.queue_free()
	if _import_dialog == dlg:
		_import_dialog = null
	return picked

## Copies one selected file on a worker thread and reports coarse progress.
## Returns the runtime's result dictionary.
func _copy_model_file(source: String, name: String) -> Dictionary:
	var th := Thread.new()
	var err := th.start(func() -> Dictionary:
		return _neural.import_model_file(source, name)
	)
	if err != OK:
		return {"ok": false, "error": "cannot start import worker (%d)" % err}
	var last_pct := -1
	while th.is_alive():
		await get_tree().process_frame
		var p: Dictionary = _neural.import_progress()
		var copied := int(p.get("copied", 0))
		var total := int(p.get("total", 0))
		if total > 0:
			var pct := int(100.0 * float(copied) / float(total))
			if pct != last_pct:
				last_pct = pct
				neural_import_status.emit("Copying %s: %d%% (%d / %d MB)" % [
					name, pct, copied / 1048576, total / 1048576])
	var res: Variant = th.wait_to_finish()
	if typeof(res) != TYPE_DICTIONARY:
		return {"ok": false, "error": "import worker returned no result"}
	return res


## Plays one Filipino sentence with the QnVoice neural voice.
##
## Generation runs on a worker Thread so the main loop is never blocked by
## inference, then the finished WAV is queued onto the shared narration
## player through the same machinery as the bundled clips.


# =========================================================================
# PHASE 4: QnVoice STREAMING PLAYBACK (additive; non-streaming fallback intact)
# One reusable AudioStreamPlayer + AudioStreamGenerator. No per-chunk players.
# =========================================================================
var _neural_stream_player: AudioStreamPlayer = null
var _neural_stream_playback: AudioStreamGeneratorPlayback = null
var _neural_stream_gen: int = -1
var _neural_stream_active: bool = false
var _neural_stream_playing: bool = false
var _neural_stream_started_ms: int = -1
var _neural_underruns: int = 0
var _neural_max_buffered: int = 0
var _neural_chunks_pushed: int = 0
var _neural_frames_pushed: int = 0
var _neural_request_started_ms: int = -1
var _neural_first_chunk_ms: int = -1
var _neural_playback_start_ms: int = -1
var _neural_done_ms: int = -1
var _neural_stream_rate: int = 48000
const NEURAL_STREAM_BUFFER_SEC := 0.5

func _play_neural(text: String, speaker: Node) -> bool:
	if _neural_busy:
		return false
	_neural_busy = true
	if _neural_thread != null:
		if _neural_thread.is_started():
			_neural_thread.wait_to_finish()
		_neural_thread = null
	# Prefer streaming; fall back to existing non-streaming persistent path.
	if _play_neural_stream(text, speaker):
		return true
	_neural_busy = true
	_neural_thread = Thread.new()
	_neural_thread.start(_neural_worker.bind(text, _speech_generation, speaker))
	return true


func _play_neural_stream(text: String, speaker: Node) -> bool:
	if not _neural.available() or not _neural.files_present():
		return false
	_neural_stream_gen = _speech_generation
	_neural_stream_active = true
	_neural_stream_playing = false
	_neural_stream_started_ms = -1
	_neural_underruns = 0
	_neural_max_buffered = 0
	_neural_chunks_pushed = 0
	_neural_frames_pushed = 0
	_neural_request_started_ms = Time.get_ticks_msec()
	_neural_first_chunk_ms = -1
	_neural_playback_start_ms = -1
	_neural_done_ms = -1
	_neural_stream_rate = 48000
	_setup_neural_stream_player()
	_neural_thread = Thread.new()
	_neural_thread.start(_neural_stream_worker.bind(text, _speech_generation, speaker))
	return true


func _setup_neural_stream_player() -> void:
	if _neural_stream_player == null:
		_neural_stream_player = AudioStreamPlayer.new()
		_neural_stream_player.name = "QnVoiceStreamPlayer"
		_neural_stream_player.process_mode = Node.PROCESS_MODE_ALWAYS
		_neural_stream_player.bus = BUS_VOICE
		add_child(_neural_stream_player)
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = 48000.0
	gen.buffer_length = NEURAL_STREAM_BUFFER_SEC
	_neural_stream_player.stream = gen
	_neural_stream_player.volume_db = VOICE_TL_DB
	_neural_stream_player.pitch_scale = 1.0
	if _neural_stream_player.playing:
		_neural_stream_player.stop()
	_neural_stream_player.play()
	_neural_stream_playback = _neural_stream_player.get_stream_playback()
	duck_music(true)
	set_meta("speaking", true)


func _neural_stream_worker(text: String, gen: int, speaker: Node) -> void:
	var path: String = _neural.generate_streaming(text, Callable(self, "_on_neural_chunk").bind(gen, speaker))
	_neural_done_ms = Time.get_ticks_msec()
	if _shutting_down:
		return
	call_deferred("_neural_stream_done", path, gen, speaker)


func _on_neural_chunk(raw: PackedByteArray, ns: int, sr: int, final: bool, idx: int, gen: int, speaker: Node) -> void:
	if _neural_first_chunk_ms < 0:
		_neural_first_chunk_ms = Time.get_ticks_msec()
	call_deferred("_push_neural_pcm", raw, ns, sr, final, idx, gen, speaker)


func _push_neural_pcm(raw: PackedByteArray, ns: int, sr: int, final: bool, idx: int, gen: int, speaker: Node) -> void:
	if _shutting_down:
		return
	# Discard ONLY audio belonging to a cancelled/stale generation.
	if gen != _speech_generation or gen != _neural_stream_gen or not _neural_stream_active:
		return
	if speaker != null and not is_instance_valid(speaker):
		return
	if _neural_stream_player == null or _neural_stream_playback == null:
		return
	if raw.size() < 2 or (raw.size() % 2) != 0:
		return
	if sr > 0:
		_neural_stream_rate = sr
	var pb := _neural_stream_playback
	var frames := raw.size() / 2
	# Buffer safety: don't overfill; measure available frames; never drop queued valid audio in normal playback.
	var avail := pb.get_frames_available()
	_neural_max_buffered = maxi(_neural_max_buffered, int((pb.get_frames_available()) + 0))
	var capacity := int(48000.0 * NEURAL_STREAM_BUFFER_SEC)
	if avail <= 0:
		_neural_underruns += 1
	for i in frames:
		var v: float = _pcm16le(raw, i * 2) / 32768.0
		if not pb.push_frame(Vector2(v, v)):
			_neural_underruns += 1   # could not queue a valid frame (buffer full)
			# we do not discard valid queued audio already pushed; remaining not pushed counted
	_neural_chunks_pushed += 1
	_neural_frames_pushed += int(frames)
	if not _neural_stream_playing:
		_neural_stream_playing = true
		_neural_playback_start_ms = Time.get_ticks_msec()
		_neural_stream_started_ms = _neural_playback_start_ms
		if _neural_stream_player != null and not _neural_stream_player.playing:
			_neural_stream_player.play()


func _neural_stream_done(path: String, gen: int, speaker: Node) -> void:
	var t := _neural_thread
	_neural_thread = null
	if t != null and t.is_started():
		t.wait_to_finish()
	_neural_stream_active = false
	_neural_stream_gen = -1
	_neural_busy = false
	if _shutting_down:
		return
	if gen != _speech_generation:
		return  # stale; no duplicate/stale playback
	# Keep queued valid audio; do NOT restart. Fallback to non-streaming only if
	# nothing was pushed (no speech produced) and no streaming output exists.
	if _neural_chunks_pushed == 0:
		# Streaming produced no samples, but the CLI may still have written a
		# complete WAV (the runtime falls back to non-streaming internally).
		# Play it instead of leaving the learner with silence.
		var stream: AudioStream = null
		if path != "" and FileAccess.file_exists(path):
			stream = load(path)
		if stream != null:
			_play_streams([stream], "tl", speaker)
		else:
			_finish_bundled_speech()
		return
	if _neural_stream_player != null and _neural_frames_pushed > 0 and not _neural_stream_player.playing:
		_neural_stream_player.play()
	if _neural_stream_playing == false and _neural_chunks_pushed > 0:
		_neural_stream_playing = true
		_neural_playback_start_ms = Time.get_ticks_msec()
		_neural_stream_started_ms = _neural_playback_start_ms


func _track_neural_buffer() -> void:
	if not _neural_stream_active or _neural_stream_playback == null:
		return
	var pb := _neural_stream_playback
	var avail := pb.get_frames_available()
	_neural_max_buffered = maxi(_neural_max_buffered, int(avail))
	if _neural_stream_playing and avail <= 0:
		_neural_underruns += 1


func neural_stream_status() -> Dictionary:
	var avail := -1
	if _neural_stream_playback != null:
		avail = _neural_stream_playback.get_frames_available()
	return {
		"active": _neural_stream_active,
		"playing": _neural_stream_playing,
		"gen": _neural_stream_gen,
		"speech_generation": _speech_generation,
		"chunks_pushed": _neural_chunks_pushed,
		"frames_pushed": _neural_frames_pushed,
		"underruns": _neural_underruns,
		"max_buffered": _neural_max_buffered,
		"frames_available": avail,
		"player_playing": _neural_stream_player != null and _neural_stream_player.playing,
		"request_started_ms": _neural_request_started_ms,
		"first_chunk_ms": _neural_first_chunk_ms,
		"playback_start_ms": _neural_playback_start_ms,
		"done_ms": _neural_done_ms,
		"sample_rate": _neural_stream_rate,
		"single_player": _neural_stream_player != null,
	}
func _neural_worker(text: String, gen: int, speaker: Node) -> void:
	var path: String = _neural.generate(text)
	if _shutting_down:
		return
	call_deferred("_neural_ready", path, gen, speaker)



## The generation finished. The queue plays only when the request is still
## current, so an interrupted sentence never restarts anywhere.
func _neural_ready(path: String, gen: int, speaker: Node) -> void:
	var t := _neural_thread
	_neural_thread = null
	if t != null and t.is_started():
		t.wait_to_finish()
	_neural_busy = false
	if _shutting_down:
		return
	if gen != _speech_generation:
		return
	if speaker != null and not is_instance_valid(speaker):
		return
	var stream: AudioStream = null
	if path != "" and FileAccess.file_exists(path):
		stream = load(path)
	if stream == null:
		# Inference failed (or produced nothing): the queue must not sit there
		# with the bed ducked, so it ends immediately.
		_finish_bundled_speech()
		return
	_play_streams([stream], "tl", speaker)


## Starts one clip from the active queue.
##
## The token check is the guard against a `finished` signal that was emitted just
## as the learner left: without it, the old callback starts the NEXT queued clip
## on the new screen.
func _play_next_voice() -> void:
	if _voice_generation != _speech_generation:
		return
	if _voice_index < 0 or _voice_index >= _voice_queue.size():
		_finish_bundled_speech()
		return
	var stream: AudioStream = _voice_queue[_voice_index]
	_voice_player.stream = stream
	_voice_player.volume_db = _voice_gain_db
	_voice_player.pitch_scale = speech_rate()
	_voice_index += 1
	# The clip is considered in-flight from here until `_advance_after_clip()`
	# consumes its end, whichever of the two detection paths notices first.
	_bundled_awaiting_end = true
	_bundled_start_confirmed = false
	_bundled_dispatched_msec = Time.get_ticks_msec()
	_voice_player.play()
	_voice_seq += 1
	_voice_log.append({
		"file": stream.resource_path.get_file(),
		"seq": _voice_seq,
		"msec": Time.get_ticks_msec(),
	})
	if _voice_log.size() > VOICE_LOG_LIMIT:
		_voice_log.pop_front()

## The end of the current clip, whichever path notices it.
##
## TWO detectors feed this one function and they are idempotent:
##
##   1. `_on_voice_finished` - the engine's own `finished` callback;
##   2. `_detect_bundled_end` in `_process` - observes `playing == false`
##      while a clip is registered as in-flight. The autoload's
##      notification/process can run BEFORE its child (the player) delivers
##      `finished`, and the old "sweep" used that gap to destroy a pending
##      queue, so detection could not depend on the callback alone.
##
## Both run the same cancellation-token check, then dispatch the next clip or
## finish the queue. The second call for a given clip is a no-op.
func _advance_after_clip() -> void:
	if not _bundled_awaiting_end:
		return
	_bundled_awaiting_end = false
	if _voice_generation != _speech_generation:
		return
	if _voice_index < _voice_queue.size():
		_play_next_voice()
		return
	_finish_bundled_speech()

## The end of one clip. The next one in the queue starts here, so a lesson
## page read as a sequence is one continuous narration.
func _on_voice_finished() -> void:
	_advance_after_clip()

## Clears the bundled queue and restores the music bed.
func _finish_bundled_speech() -> void:
	_voice_queue.clear()
	_voice_index = 0
	_voice_generation = -1
	_bundled_awaiting_end = false
	_bundled_start_confirmed = false
	_bundled_dispatched_msec = 0
	_disconnect_voice_finished()
	var next_speaker := _tts_speaking_node
	_unwatch_speaker_exit()
	set_meta("speaking", false)
	_tts_speaking_node = null
	# Mixed-language passages finish their English device-voice tail only
	# AFTER the Filipino neural clips have actually played; keep the bed
	# ducked across the seam rather than restoring then ducking again.
	if _post_platform_generation == _speech_generation \
			and not _post_platform_lines.is_empty():
		_start_post_platform(next_speaker)
		return
	_speaking_label = ""
	_speaking_lang = ""
	duck_music(false)

func _connect_voice_finished() -> void:
	if _voice_player == null:
		return
	if not _voice_player.finished.is_connected(_on_voice_finished):
		_voice_player.finished.connect(_on_voice_finished)

func _disconnect_voice_finished() -> void:
	if _voice_player == null:
		return
	if _voice_player.finished.is_connected(_on_voice_finished):
		_voice_player.finished.disconnect(_on_voice_finished)

## Stops speech if the control that owns it is freed or replaced.
##
## The narration player lives on the AudioManager autoload, so freeing a scene
## does NOT free the voice. Watching the speaker's own exit closes that hole for
## any path that replaces a screen without going through `Router.goto()`.
func _watch_speaker_exit(speaker: Node) -> void:
	_unwatch_speaker_exit()
	if speaker == null or not is_instance_valid(speaker):
		return
	if not speaker.is_inside_tree():
		return
	_watched_speaker = speaker
	speaker.tree_exiting.connect(_on_speaker_exiting, CONNECT_ONE_SHOT)

func _unwatch_speaker_exit() -> void:
	if _watched_speaker != null and is_instance_valid(_watched_speaker) \
			and _watched_speaker.tree_exiting.is_connected(_on_speaker_exiting):
		_watched_speaker.tree_exiting.disconnect(_on_speaker_exiting)
	_watched_speaker = null

func _on_speaker_exiting() -> void:
	_watched_speaker = null
	_cancel_speech("speaker_exit")

## The platform service: the device's own voice.
##
## The passage is split into sentences here and delivered one at a time.
## `_notification` starts the next sentence after a measured gap, which is how
## the narration gets the pauses a teacher takes between ideas - the engine
## itself has no pause control at all.
func _play_platform(who: String, lang: String, speaker: Node,
		lines: Array = []) -> bool:
	var voice: String = _voice_for(lang)
	if voice.is_empty():
		return false
	# Feature check FIRST. `duck_music` used to run before it, so a platform with
	# the TTS feature absent but a voice reported would leave the music stuck at
	# -24 dB: the un-duck path in `_notification` requires `is_speaking()`, and
	# `speaking` is only ever set below, inside the gate.
	if not _tts_output.available():
		return false
	var pieces: Array[String] = []
	for line in lines:
		var body: String = str(line).strip_edges()
		if not body.is_empty():
			pieces.append(body)
	if pieces.is_empty():
		pieces = VoiceText.chunks(who, lang)
	if pieces.is_empty():
		pieces = [who]
	duck_music(true)
	set_meta("speaking", true)
	_tts_speaking_node = speaker
	_watch_speaker_exit(speaker)
	_platform_voice_id = voice
	_platform_queue = pieces
	_platform_index = 0
	_platform_next_msec = 0
	_platform_generation = _speech_generation
	_speak_next_platform()
	return true

## Starts the sentence at `_platform_index`, if the queue is still alive.
func _speak_next_platform() -> void:
	if _platform_generation != _speech_generation:
		return
	if _platform_index < 0 or _platform_index >= _platform_queue.size():
		_finish_platform_speech()
		return
	var line: String = _platform_queue[_platform_index]
	_platform_index += 1
	_platform_active = true
	_platform_seen = false
	_platform_started_msec = Time.get_ticks_msec()
	# `_cancel_speech()` has already stopped any previous utterance, including a
	# bundled clip. `tts_stop()` immediately before `tts_speak()` also clears an
	# engine that was left speaking by a process boundary.
	_tts_output.stop()
	_tts_output.speak(line, _platform_voice_id, TTS_VOLUME, 1.0, speech_rate())

## The engine has finished the sentence it was given.
##
## When sentences remain the queue pauses for `PLATFORM_SENTENCE_GAP_MSEC` and
## then speaks the next one. The music stays ducked and the speaking state
## stays set across the gap, because the narration has not finished - only a
## sentence has.
func _on_platform_sentence_done() -> void:
	_platform_active = false
	_platform_seen = false
	if _platform_generation != _speech_generation:
		return
	if _platform_index < _platform_queue.size():
		_platform_next_msec = Time.get_ticks_msec() + PLATFORM_SENTENCE_GAP_MSEC
		return
	_finish_platform_speech()

## The last sentence is over: clear the queue and restore the bed.
func _finish_platform_speech() -> void:
	_platform_queue.clear()
	_platform_index = 0
	_platform_generation = -1
	_platform_active = false
	_platform_seen = false
	_platform_voice_id = ""
	_unwatch_speaker_exit()
	set_meta("speaking", false)
	_tts_speaking_node = null
	_speaking_label = ""
	_speaking_lang = ""
	duck_music(false)

## The playback rate for the current speed setting.
##
## The bundled clips are sped up or slowed down as a playback rate, which
## also moves the pitch a little. At 0.85 and 1.15 that is a teacher
## speaking a little more slowly, or a little more briskly - which is what
## the setting is for. The platform path uses the engine's own rate
## parameter, which keeps the pitch.
func speech_rate() -> float:
	return float(SPEECH_SPEEDS.get(speech_speed_key, 1.0))

## The speaking speed, as a setting the Settings screen can change.
func set_speech_speed(key: String) -> void:
	if not SPEECH_SPEEDS.has(key):
		return
	speech_speed_key = key
	SaveStore.set_setting("speech_speed", key)

## Whether a voice is currently running, for the control's speaking tint.
func is_speaking() -> bool:
	if _voice_player != null \
			and (_voice_player.playing or _voice_player.stream_paused):
		return true
	if _platform_active:
		return true
	# The gap between two platform sentences is still narration, and the
	# speaker control has to say so or a second tap would replay instead of stop.
	if _platform_index > 0 and _platform_index < _platform_queue.size():
		return true
	return _tts_output.speaking() or _tts_output.paused()

## The control the current utterance belongs to, and the text it carries.
## Speaker buttons use these to tell "the same entry tapped again" (stop)
## from "a different entry tapped" (replace): global speaking state alone
## cannot tell them apart, and treating both as stop silenced the new entry.
func speaking_speaker() -> Node:
	return _tts_speaking_node

func speaking_text() -> String:
	return _speaking_label

func speaking_language() -> String:
	return _speaking_lang

## Ends any pronunciation and restores the music level.
##
## The historical name is kept because call sites and the verification suites
## already use it. New code should prefer `stop_speech()`, which says what it
## does at the point of interruption.
func stop_speaking() -> void:
	stop_speech("stop")

## Stops the teacher's voice IMMEDIATELY, whichever output is using it.
##
## `reason` is for diagnosis only; the behaviour is the same for every trigger.
## It is safe to call repeatedly: with nothing speaking it changes no audio
## level and issues no duplicate platform stop.
func stop_speech(reason: String = "") -> void:
	_cancel_speech(reason)

## Cancels a request that has been queued but has not finished playing.
##
## The same mechanism as `stop_speech()`; the separate name exists because a
## screen transition can happen while a multi-clip lesson page is still loading
## its next clip. Clearing the queue and moving the generation on guarantees the
## remaining clips are never started on the screen that follows.
func cancel_pending_speech(reason: String = "") -> void:
	_cancel_speech(reason)

## The single interaction-interruption entry point.
##
## `_input()` calls this for a real press; screens and UI helpers may call it
## when an action has no input event of its own. It is deliberately idempotent.
func interrupt_for_interaction(reason: String = "interaction") -> void:
	_cancel_speech(reason)

## The ONE cancellation path. Everything that stops speech ends up here.
func _cancel_speech(_reason: String = "") -> bool:
	var was_active: bool = _has_speech_activity()
	# Move the token FIRST. A `finished` callback that is already in flight then
	# sees a stale generation and cannot restart the queue.
	_speech_generation += 1
	_neural_busy = false
	# PHASE 4: invalidate current neural stream; discard only cancelled-gen audio.
	_neural_stream_active = false
	_neural_stream_gen = -1
	_neural_stream_playing = false
	if _neural_stream_player != null and _neural_stream_player.playing:
		_neural_stream_player.stop()
	_neural_stream_playback = null
	_voice_queue.clear()
	_voice_index = 0
	_platform_queue.clear()
	_platform_index = 0
	_platform_generation = -1
	_platform_next_msec = 0
	_platform_voice_id = ""
	_post_platform_lines.clear()
	_post_platform_generation = -1
	_voice_generation = -1
	_bundled_awaiting_end = false
	_bundled_start_confirmed = false
	_bundled_dispatched_msec = 0
	var voice_running: bool = _voice_player != null \
		and (_voice_player.playing or _voice_player.stream_paused)
	if _voice_player != null:
		_voice_player.stream_paused = false
		if _voice_player.playing:
			_voice_player.stop()
	# Disconnecting here means an idle player has no callback at all, which is
	# stronger than checking a token after a stale signal has arrived.
	_disconnect_voice_finished()
	_unwatch_speaker_exit()
	var tts_running: bool = _tts_output.speaking() or _tts_output.paused()
	var tts_stop_needed: bool = tts_running or _platform_active \
		or _platform_index > 0 or not _platform_queue.is_empty()
	if tts_stop_needed:
		_tts_output.stop()
	_platform_active = false
	_platform_seen = false
	set_meta("speaking", false)
	_tts_speaking_node = null
	_speaking_label = ""
	_speaking_lang = ""
	# Only restore the bed when speech was actually using it. The quiz ducks the
	# bed for its own verdict modal; an ordinary navigation while nothing is
	# speaking must not un-duck that.
	if was_active or voice_running or tts_running:
		duck_music(false)
	return was_active

## True when either output has speech work in flight.
func _has_speech_activity() -> bool:
	if not _voice_queue.is_empty() or _voice_index != 0:
		return true
	if not _platform_queue.is_empty() or _platform_index != 0:
		return true
	if _voice_player != null \
			and (_voice_player.playing or _voice_player.stream_paused):
		return true
	if _platform_active:
		return true
	if _tts_output.speaking() or _tts_output.paused():
		return true
	return bool(get_meta("speaking", false))

## Detects the end of the bundled clip from the player itself.
##
## The engine's `finished` callback is the *primary* trigger, but it can run
## after other per-frame work has already seen `playing == false` - which is
## exactly the gap that let the old sweep erase a pending queue and drop every
## unit after the first. This detector closes the same gap from the parent
## side: a clip registered as in-flight whose playback has started and then
## stopped has finished, whichever path processes the callback.
##
## It consumes through `_advance_after_clip()`, so a frame that also sees the
## engine's `finished` cannot advance the queue twice.
func _detect_bundled_end() -> void:
	if not _bundled_awaiting_end or _voice_player == null:
		return
	if _voice_player.playing:
		# The clip is confirmed started the moment the player reports it.
		if not _bundled_start_confirmed:
			_bundled_start_confirmed = true
		return
	if _voice_player.stream_paused:
		# Paused is not finished. The queue waits for the resume.
		return
	if not _bundled_start_confirmed:
		# The clip was dispatched but the player never confirmed it started.
		# Bounded failsafe: a stream that never starts is a driver problem,
		# and hanging the queue with the music ducked helps no one. Advance
		# past the silent unit after a grace period.
		if Time.get_ticks_msec() - _bundled_dispatched_msec > 700:
			_advance_after_clip()
		return
	_advance_after_clip()

## Pauses the narration, wherever it is running.
func pause_speaking() -> bool:
	if _voice_player != null and _voice_player.playing:
		_voice_player.stream_paused = true
		return true
	if _tts_output.speaking():
		_tts_output.pause()
		return true
	return false

## Resumes a paused narration.
func resume_speaking() -> bool:
	if _voice_player != null and _voice_player.playing \
			and _voice_player.stream_paused:
		_voice_player.stream_paused = false
		return true
	if _tts_output.paused():
		_tts_output.resume()
		return true
	return false

## Whether the narration is paused right now.
func is_paused() -> bool:
	if _voice_player != null and _voice_player.playing:
		return _voice_player.stream_paused
	return _tts_output.paused()

## =========================================================================
## INPUT IS AN INTERRUPTION
## =========================================================================
##
## A real press anywhere except the speaker that is currently talking cancels
## the voice before the pressed control handles it. This is the mechanism that
## covers "tap another interactive control", "open another screen" and "start
## another activity" in one place, rather than asking every screen to remember.
##
## It intentionally does NOT react to motion, animation frames or layout
## changes: only a press can interrupt.
func _input(event: InputEvent) -> void:
	if not _is_interrupting_press(event):
		return
	if not _has_speech_activity():
		return
	# The speaker button owns its own stop/play. If the press lands on the very
	# control that is speaking, let its handler decide; otherwise a second tap
	# would stop the voice here and the handler would immediately replay it.
	if _press_targets_active_speaker(event):
		return
	_cancel_speech("input")

func _is_interrupting_press(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		return event.pressed and event.button_index == MOUSE_BUTTON_LEFT
	if event is InputEventScreenTouch:
		return event.pressed
	if event is InputEventKey:
		return event.pressed and not event.echo
	if event is InputEventJoypadButton:
		return event.pressed
	if event is InputEventAction:
		return event.pressed
	return false

func _press_targets_active_speaker(event: InputEvent) -> bool:
	var node: Node = _tts_speaking_node
	if node == null or not is_instance_valid(node) or not (node is Control):
		return false
	var control := node as Control
	if not control.is_inside_tree() or not control.is_visible_in_tree():
		return false
	var at := Vector2.ZERO
	if event is InputEventMouseButton:
		at = event.position
	elif event is InputEventScreenTouch:
		at = event.position
	else:
		return false
	return control.get_global_rect().has_point(at)

func _notification(what: int) -> void:
	# Backgrounding, minimising, losing focus or being closed all end the
	# lesson's narration. There is deliberately no resume: a learner who comes
	# back to the app starts the sentence again when they ask for it.
	if what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		stop_speech("lifecycle")
		return
	if what != NOTIFICATION_PROCESS:
		return

	# The engine gives no reliable "platform speech finished" callback, so the
	# platform state is settled from what the engine reports each frame.
	var tts_on: bool = _tts_output.speaking() or _tts_output.paused()
	if _platform_active:
		if tts_on:
			_platform_seen = true
		elif _platform_seen \
				or Time.get_ticks_msec() - _platform_started_msec > 700:
			_on_platform_sentence_done()
	elif not _platform_queue.is_empty() and _platform_index < _platform_queue.size():
		# Sentences remain and none is speaking: this is the gap between them.
		if _platform_generation != _speech_generation:
			_finish_platform_speech()
		elif _platform_next_msec > 0 \
				and Time.get_ticks_msec() >= _platform_next_msec:
			_speak_next_platform()

	# The bundled queue needs NO sweep here: end-of-clip is detected in
	# `_process` from the player's own state (see `_detect_bundled_end`),
	# which cannot race the `finished` callback and cannot be outrun by it,
	# whatever node order the engine happens to use.

func _tts_is_running() -> bool:
	if _voice_player != null \
			and (_voice_player.playing or _voice_player.stream_paused):
		return true
	if _platform_active:
		return true
	if _platform_index > 0 and _platform_index < _platform_queue.size():
		return true
	return _tts_output.speaking() or _tts_output.paused()

## Replaces the platform output for a harness. Production never calls this.
func set_tts_output_for_testing(output) -> void:
	_tts_output = output

## Puts the real DisplayServer output back after a harness used a recorder.
func restore_tts_output() -> void:
	_tts_output = TTSOutput.new()

## The platform voice the app would use for `lang`, for diagnostics.
##
## It is the device's own voice and it is only a fallback: the bundled
## teacher voice is what the app speaks with whenever it has a clip.
func platform_voice(lang: String = "") -> String:
	return _voice_for(lang)

## The bucket a locale belongs to. Filipino has MANY spellings in the wild -
## "fil_PH", "tl_PH", "tl", "tgl" - and they are all the same language, so
## they are all one bucket. Without this the app asked for "tl", found no
## "tl" voice, and quietly used English.
const FILIPINO_BUCKET := "fil"

static func _locale_bucket(locale: String) -> String:
	var low := locale.strip_edges().to_lower().replace("-", "_")
	if low.is_empty():
		return ""
	if low.begins_with("fil") or low.begins_with("tgl") or low == "tl" \
			or low.begins_with("tl_"):
		return FILIPINO_BUCKET
	return low.substr(0, 2)

## The best voice for a language code, or "" when the platform has none.
##
## ## FILIPINO IS STRICT
##
## A Tagalog sentence is spoken by the device's Filipino voice or not at all.
## There is deliberately NO English fallback here: an English voice reading
## Tagalog is the single worst-sounding option available, and it is what the
## old code did on every phone without a "tl" voice. A missing voice is
## reported honestly (`can_speak`) and the UI offers the readable fallback,
## which is better than mispronouncing the lesson.
##
## English keeps its fallback, because an English definition read by the
## device's only voice is still correct speech.
##
## THE ORDER OF PREFERENCE, and why:
##
##   1. a voice that says it is MALE, for the language asked for;
##   2. a voice that says it is NEUTRAL or does not say;
##   3. a voice that says it is FEMALE - refused outright (see below).
##
## and within each, a LOCAL voice before a network one - a network voice is
## not offline, and the app has an explicit offline requirement - and a
## higher-quality engine (`-x-`, the neural voices) before a legacy one.
##
## The choice is PINNED. The voice cannot change from one lesson to the next,
## which is the whole point: a learner who hears one teacher in lesson one
## must hear the same teacher in lesson eight.
func _voice_for(lang: String) -> String:
	if not _tts_probed:
		_probe_voices()
	var key: String = _locale_bucket(lang)
	if key.is_empty():
		key = "en"
	if _tts_index.has(key):
		var picked: String = str(_tts_index[key])
		# NEVER A FEMALE VOICE. The index is built male-first, but a phone may
		# offer only a female voice for a language. Using it would break the
		# one-teacher rule, so the request is refused instead: no voice, and
		# the caller shows the readable fallback. A voice with no gender
		# marker is kept (engines vary; only a marked female voice is refused).
		if _voice_gender(picked, picked) != 1:
			return picked
		return ""
	if key == FILIPINO_BUCKET:
		return ""
	if _tts_index.has("en"):
		var english: String = str(_tts_index["en"])
		if _voice_gender(english, english) != 1:
			return english
	return ""

## How a voice says its own gender, and whether it is on the device.
##
## The ids the engines use are informative: Google's are
## `en-us-x-sfg#female_1-local` and `en-us-x-tpf#male_1-local`; Samsung's
## end in `#male` and `#female`; eSpeak's carry a voice name. The NAME is
## checked as well, because some engines put the gender there instead.
##
## The short markers are matched ONLY next to a separator. A bare "m3" test
## matched unrelated ids and could pick a voice for the wrong reason; the
## teacher's gender should be decided by something the engine actually says.
static func _voice_gender(id: String, name: String) -> int:
	var haystack := ("%s %s" % [id.to_lower(), name.to_lower()])
	# The word markers are matched on LETTER BOUNDARIES. A plain substring
	# test for "male" matches inside "feMALE_1-local", which reported every
	# female voice as male - the exact opposite of the intent.
	if _haystack_matches(haystack, ["(^|[^a-z])male([^a-z]|$)",
			"[#_+\\-]m[0-9]([^a-z]|$)", "\\+m([^a-z]|$)"]):
		return 2
	if _haystack_matches(haystack, ["(^|[^a-z])female([^a-z]|$)",
			"[#_+\\-]f[0-9]([^a-z]|$)", "\\+f([^a-z]|$)"]):
		return 1
	return 0

static func _haystack_matches(haystack: String, patterns: Array) -> bool:
	for pattern in patterns:
		var expression := RegEx.new()
		if expression.compile(str(pattern)) != OK:
			continue
		if expression.search(haystack) != null:
			return true
	return false

## Whether the voice comes from a high-quality (neural) engine. Google's
## neural voices carry `-x-` in the id; the legacy ones do not.
static func _voice_is_high_quality(id: String) -> bool:
	var low := id.to_lower()
	return low.find("-x-") >= 0 or low.find("neural") >= 0

## Whether the voice is stored on the device rather than fetched over a
## network. A network voice is not offline.
static func _voice_is_local(id: String, name: String) -> bool:
	var haystack := ("%s %s" % [id.to_lower(), name.to_lower()])
	if haystack.find("#network") >= 0 or haystack.find("network") >= 0:
		return false
	return true

func _probe_voices() -> void:
	_tts_probed = true
	_tts_voices.clear()
	_tts_index.clear()
	if not DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		return
	# `tts_get_voices` gives an id, a NAME and a language, which is what the
	# gender and locality tests need. The per-language query is kept as a
	# fallback for engines that report only ids.
	var entries: Array = []
	for voice: Dictionary in DisplayServer.tts_get_voices():
		entries.append(voice)
	if entries.is_empty():
		for query in ["en", "fil", "tl"]:
			for v in DisplayServer.tts_get_voices_for_language(query):
				entries.append({"id": v, "name": v, "language": v})
	var best: Dictionary = {}
	for voice: Dictionary in entries:
		var id := str(voice.get("id", "")).strip_edges()
		if id.is_empty():
			continue
		var name := str(voice.get("name", id)).strip_edges()
		var language := str(voice.get("language", "")).strip_edges()
		var bucket := _locale_bucket(language)
		if bucket.is_empty():
			bucket = _locale_bucket(id.substr(0, 3))
		if bucket.is_empty():
			continue
		_tts_voices.append(voice)
		var score := _voice_gender(id, name) * 4
		if _voice_is_local(id, name):
			score += 2
		if _voice_is_high_quality(id):
			score += 1
		var current: Dictionary = best.get(bucket, {})
		if current.is_empty() or int(score) > int(current.get("score", -1)):
			best[bucket] = {"id": id, "score": score}
	for key in best.keys():
		_tts_index[key] = str((best[key] as Dictionary).get("id", ""))


func _pcm16le(b: PackedByteArray, off: int) -> int:
	if off < 0 or off + 1 >= b.size():
		return 0
	var lo: int = b[off]
	var hi: int = b[off + 1]
	var v: int = lo | (hi << 8)
	if v >= 32768:
		v -= 65536
	return v
