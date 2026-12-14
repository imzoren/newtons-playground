class_name SimAudio
extends Node

## Physics-sound layer shared by every simulation.
##
## ## Why this is a node under the lab, not a second autoload
##
## A loop must die with the screen that owns it. `Router` keeps the outgoing
## lab alive for the 0.30 s slide, so a global "current rolling sound" would
## outlive its body and play over the incoming screen. The three loop voices
## live here, under the lab, and are stopped and freed with it.
##
## One-shots still go through `AudioManager`'s existing eight-player pool. This
## class adds semantics (push, brake, spring, impact, slip), deterministic
## variation and rate limiting - it does not open a second audio system.
##
## ## Event discipline
##
## `_simulate()` runs at the fixed physics tick (60 Hz by default). Nothing
## here is allowed to fire every tick:
##   - loops are driven by speed and fade out at rest;
##   - one-shots are edge-triggered by the caller and additionally cooldown
##     protected here;
##   - impact intensity picks one of three recorded assets, and a shared
##     cooldown prevents two carts doubling the same collision.
##
## Variation is deterministic (`0.97 + 0.06 * (seq % 5) / 4`), not `randf()`,
## so a verification run can reproduce the exact pitch of every event.

const LOOP_STREAMS := {
	"roll": "phys_roll",
	"slide": "phys_slide",
	"wind": "phys_wind",
	# The bus engine is a loop that runs even at 0 m/s: see `update_engine`.
	"engine": "phys_engine_idle",
}
const LOOP_DIR := "res://assets/audio/sfx/"
const MAX_LOOPS := 4
## Fade rate for a loop's level. 80 dB/s removes a stopped loop in about half
## a second instead of leaving a tyre hiss under the results card, while still
## being gradual enough not to click.
const LOOP_FADE_DB_PER_SEC := 80.0
const EVENT_LOG_LIMIT := 160

## Per-key last-dispatch time, ms. A cooldown is per semantic key, so a
## collision cannot spam while a brake and a push remain independent.
var _cooldowns: Dictionary = {}
var _voices: Dictionary = {}
var _streams: Dictionary = {}
var _event_log: Array[Dictionary] = []
var _event_seq: int = 0
var enabled: bool = true
## Pre-created loop players, checked out by `_make_voice` and returned by
## `stop_all`. Players are NEVER created or freed during a run: creating an
## AudioStreamPlayer (which registers a new playback with the audio server)
## or freeing one on the physics tick races the OpenSL mixing callback on
## Android and crashed the app with a deterministic SIGSEGV inside the
## callback on the Galaxy A52 (five identical backtraces, 2026-12-11/12) -
## the first engine-loop start at START/PUSH was the reliable trigger.
## The pool is built once in `_ready`, while no loop is playing yet.
var _pool: Array[AudioStreamPlayer] = []

func _ready() -> void:
	set_process(true)
	for i in MAX_LOOPS:
		var p := AudioStreamPlayer.new()
		p.name = "SimLoopPool_%d" % i
		p.bus = AudioManager.BUS_UI
		p.volume_db = -60.0
		add_child(p)
		_pool.append(p)
	# (_exit_tree below stops all voices before teardown frees the pool.)

func _process(delta: float) -> void:
	if not _audio_on():
		if not _voices.is_empty():
			stop_all()
		return
	for key in _voices.keys():
		var v: Dictionary = _voices[key]
		var p: AudioStreamPlayer = v["player"]
		if not is_instance_valid(p):
			_voices.erase(key)
			continue
		var target_db: float = float(v["target_db"])
		var target_pitch: float = float(v["target_pitch"])
		# 42 dB/s is fast enough to follow a cart pulling away, slow enough
		# that a one-tick speed spike does not produce a click.
		p.volume_db = move_toward(p.volume_db, target_db, LOOP_FADE_DB_PER_SEC * delta)
		p.pitch_scale = move_toward(p.pitch_scale, target_pitch, 1.4 * delta)
		if target_db <= -55.0 and p.volume_db <= -54.0 and p.playing:
			p.stop()

## Loads the effects that should never wait for a disk read on first touch:
## the three impacts, push, brake, spring and stop. Loops are also loaded here
## because the first physics tick is not a good time to open three files.
func preload_common() -> void:
	for role in LOOP_STREAMS.keys():
		_stream_for(str(role))
	if is_instance_valid(AudioManager):
		AudioManager.preload_sfx([
			"phys_impact_soft", "phys_impact_medium", "phys_impact_hard",
			"phys_push", "phys_brake", "phys_spring", "phys_stop",
			# The bus engine's three events and the coin-drop bench's four.
			# They are preloaded because the first tick of a run is the worst
			# possible moment to open a file: the engine start and the coin's
			# first ring both land inside the first second.
			"phys_engine_start", "phys_engine_rev",
			"phys_coin_spin", "phys_coin_bounce", "phys_coin_roll",
			"phys_coin_rest",
		])

## True while the lab is running. Called by `simulation_base._set_state`.
## Stopping on PAUSED/IDLE/COMPLETE is what prevents a loop outliving a reset.
func set_active(active: bool) -> void:
	if not active:
		stop_all()

# ------------------------------------------------------------------ LOOPS

## Drives one rolling voice from the body's actual speed.
## `key` is a stable identity (`cart_a`, `bus`), `max_speed` the top of the
## range used to map speed to level and pitch.
func update_rolling(key: String, speed_mps: float, max_speed_mps: float) -> void:
	_drive(key, "roll", speed_mps, max_speed_mps, -27.0, -11.0, 0.82, 1.12)

## Friction/slide loop for a body that is slipping rather than rolling.
func update_sliding(key: String, speed_mps: float, max_speed_mps: float) -> void:
	_drive(key, "slide", speed_mps, max_speed_mps, -29.0, -14.0, 0.90, 1.16)

## Air/wind loop while a body actually falls.
func update_wind(key: String, speed_mps: float, max_speed_mps: float) -> void:
	_drive(key, "wind", speed_mps, max_speed_mps, -30.0, -13.0, 0.90, 1.06)

## Drives the bus engine voice from the body's real state.
##
## The engine is the one loop that is audible at REST: a bus standing with the
## engine running still idles, and a speed-driven `_drive()` would stop it at
## 0.08 m/s and leave the lab silent before the learner has pushed anything.
## `load` is the magnitude of the acceleration the body actually measured, so a
## hard launch lifts the engine note even before the speed has built, and the
## pitch tracks road speed once it has.
func update_engine(key: String, speed_mps: float, max_speed_mps: float,
		load: float = 0.0) -> void:
	if not _audio_on():
		stop_loop(key)
		return
	var speed: float = absf(speed_mps)
	var top: float = maxf(max_speed_mps, 0.001)
	var n: float = clampf(speed / top, 0.0, 1.0)
	var l: float = clampf(load, 0.0, 1.0)
	var v: Variant = _voices.get(key, null)
	if v == null:
		if _voices.size() >= MAX_LOOPS:
			return
		v = _make_voice(key, "engine")
		if v == null:
			return
	var voice: Dictionary = v
	var p: AudioStreamPlayer = voice["player"]
	# Idle floor -> working drone. sqrt() makes the first few m/s audible
	# instead of leaving the engine buried until the bus is at full speed.
	voice["target_db"] = lerpf(-31.0, -16.0, maxf(sqrt(n), l * 0.62))
	voice["target_pitch"] = lerpf(0.76, 1.26, n) + l * 0.045
	if not p.playing:
		p.volume_db = float(voice["target_db"]) - 3.0
		p.pitch_scale = float(voice["target_pitch"])
		p.play()

func stop_loop(key: String) -> void:
	var v: Variant = _voices.get(key, null)
	if v == null:
		return
	var voice: Dictionary = v
	voice["target_db"] = -60.0

func stop_all() -> void:
	for key in _voices.keys():
		var v: Dictionary = _voices[key]
		var p: AudioStreamPlayer = v["player"]
		if is_instance_valid(p):
			p.stop()
			p.volume_db = -60.0
			# Return the player to the pool instead of freeing it: freeing
			# (or creating) players mid-run races the audio callback (see
			# the `_pool` comment). The pool is bounded by MAX_LOOPS, so a
			# lab that stops/starts loops every transition cannot leak.
			_pool.append(p)
		_voices.erase(key)

## Number of loop players that are actually playing.
func active_loop_count() -> int:
	var n: int = 0
	for v in _voices.values():
		var p: AudioStreamPlayer = v["player"]
		if is_instance_valid(p) and p.playing:
			n += 1
	return n

## Snapshot for the verification harness.
func loop_state(key: String) -> Dictionary:
	var v: Variant = _voices.get(key, null)
	if v == null:
		return {}
	var voice: Dictionary = v
	var p: AudioStreamPlayer = voice["player"]
	if not is_instance_valid(p):
		return {}
	return {
		"playing": p.playing,
		"volume_db": p.volume_db,
		"target_db": float(voice["target_db"]),
		"pitch": p.pitch_scale,
		"stream": p.stream.resource_path if p.stream != null else "",
	}

func _drive(key: String, stream_name: String, speed_mps: float,
		max_speed_mps: float, db_low: float, db_high: float,
		pitch_low: float, pitch_high: float) -> void:
	if not _audio_on():
		stop_loop(key)
		return
	var speed: float = absf(speed_mps)
	if speed <= 0.08 or max_speed_mps <= 0.001:
		stop_loop(key)
		return
	var n: float = clampf(speed / max_speed_mps, 0.0, 1.0)
	var audible: float = sqrt(n)
	var v: Variant = _voices.get(key, null)
	if v == null:
		if _voices.size() >= MAX_LOOPS:
			return
		v = _make_voice(key, stream_name)
		if v == null:
			return
	var voice: Dictionary = v
	var p: AudioStreamPlayer = voice["player"]
	voice["target_db"] = lerpf(db_low, db_high, audible)
	voice["target_pitch"] = lerpf(pitch_low, pitch_high, n)
	if not p.playing:
		# Start just under the target rather than at the silence floor. Starting
		# at -54 dB made a loop that only ran for a fraction of a second (a coin
		# card, a short trial) effectively inaudible for its whole life.
		p.volume_db = float(voice["target_db"]) - 3.0
		p.pitch_scale = float(voice["target_pitch"])
		p.play()

func _make_voice(key: String, stream_name: String) -> Variant:
	var stream: AudioStream = _stream_for(stream_name)
	if stream == null:
		return null
	if _pool.is_empty():
		return null
	# Checked out from the pre-created pool: the player already exists in
	# the tree and is stopped, so assigning its stream and (same tick)
	# playing it never registers or destroys a playback mid-callback.
	var p: AudioStreamPlayer = _pool.pop_back()
	p.name = "SimLoop_" + key
	p.stream = stream
	p.volume_db = -60.0
	var voice := {
		"player": p,
		"target_db": -60.0,
		"target_pitch": 1.0,
	}
	_voices[key] = voice
	return voice

func _stream_for(stream_name: String) -> AudioStream:
	if _streams.has(stream_name):
		return _streams[stream_name]
	# `_drive` names the voice by its role ("roll"), while the file is named by
	# its event ("phys_roll"). Map through the table so the two cannot drift.
	var file_name: String = str(LOOP_STREAMS.get(stream_name, stream_name))
	var path: String = LOOP_DIR + file_name + ".wav"
	if not ResourceLoader.exists(path):
		return null
	var stream: AudioStream = load(path) as AudioStream
	if stream is AudioStreamWAV:
		var wav: AudioStreamWAV = stream as AudioStreamWAV
		# Do NOT loop inside the mixer. On the Galaxy A52 the OpenSL mix
		# callback faults deterministically (SIGSEGV, identical PCs in
		# libgodot_android.so across six crashes) when a looping
		# AudioStreamWAV reaches its loop end: the block-wise resampler
		# reads past the PCM buffer before wrapping. The one-shot UI pool
		# (same driver, non-looping streams) never crashes. Instead the
		# stream ends naturally and `_drive`/`update_engine` restart it on
		# the next tick because they already call `play()` whenever the
		# voice is not playing - same sound, no in-mixer wrap. (The import
		# file's loop settings are overridden here for the same reason.)
		wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
		wav.loop_begin = 0
		wav.loop_end = 0
	_streams[stream_name] = stream
	return stream

# ------------------------------------------------------------------ ONE-SHOTS

## A named physics one-shot with deterministic pitch variation and a cooldown.
## `intensity` in [0,1] maps to a modest loudness lift; the assets themselves
## already encode the character of each event.
func one_shot(name: String, intensity: float = 0.7, cooldown_key: String = "",
		cooldown_ms: int = 70) -> void:
	if not _audio_on():
		return
	var key: String = cooldown_key if not cooldown_key.is_empty() else name
	var now: int = Time.get_ticks_msec()
	if now - int(_cooldowns.get(key, -100000)) < cooldown_ms:
		return
	_cooldowns[key] = now
	_event_seq += 1
	var pitch: float = 0.97 + 0.06 * float((_event_seq * 3) % 5) / 4.0
	var level: float = lerpf(-6.0, -1.0, clampf(intensity, 0.0, 1.0))
	AudioManager.play_simulation_sound(name, pitch, level)
	_log(name, pitch, intensity, "one_shot")

## Collision with the intensity taken from the approach speed. The shared
## `impact` cooldown deliberately collapses two simultaneous contacts into one
## sound: two hard impacts on the same frame would otherwise double the peak.
func impact(intensity: float, cooldown_ms: int = 140) -> void:
	if not _audio_on():
		return
	var now: int = Time.get_ticks_msec()
	if now - int(_cooldowns.get("impact", -100000)) < cooldown_ms:
		return
	_cooldowns["impact"] = now
	_event_seq += 1
	var pitch: float = 0.97 + 0.06 * float((_event_seq * 3) % 5) / 4.0
	var i: float = clampf(intensity, 0.0, 1.0)
	var chosen: String = AudioManager.play_collision_sound(i, pitch)
	_log(chosen, pitch, i, "impact")

func push(intensity: float = 0.65) -> void:
	one_shot("phys_push", intensity, "push", 90)

func brake(intensity: float = 0.7) -> void:
	one_shot("phys_brake", intensity, "brake", 220)

func spring_release(intensity: float = 0.8) -> void:
	one_shot("phys_spring", intensity, "spring", 180)

func land(intensity: float = 0.6) -> void:
	one_shot("phys_land", intensity, "land", 120)

func stop_sound(intensity: float = 0.5) -> void:
	one_shot("phys_stop", intensity, "stop", 300)

func slip(intensity: float = 0.6) -> void:
	one_shot("phys_slip", intensity, "slip", 120)

func rope(intensity: float = 0.5) -> void:
	# A rope under load creaks intermittently, not at the physics tick. At
	# 900 ms a tug-of-war reads as strained timber rather than a machine gun.
	one_shot("phys_rope", intensity, "rope", 900)

# ------------------------------------------------------------- BUS ENGINE

## One starter crank and catch per run. Long cooldown: a restart after RESET
## is allowed to crank again, but a resume from PAUSE must not.
func engine_start() -> void:
	one_shot("phys_engine_start", 0.8, "engine_start", 1500)

## A short rev on an acceleration edge. 700 ms keeps a sustained launch from
## becoming a stutter while still answering a second, separate push.
func engine_rev(intensity: float = 0.65) -> void:
	one_shot("phys_engine_rev", intensity, "engine_rev", 700)

# ------------------------------------------------------------- COIN DROP

## The flick that leaves the coin spinning on the card.
func coin_spin(intensity: float = 0.6) -> void:
	one_shot("phys_coin_spin", intensity, "coin_spin", 350)

## The coin striking the glass. Short cooldown: a second, smaller bounce is a
## separate event and should be heard.
func coin_bounce(intensity: float = 0.6) -> void:
	one_shot("phys_coin_bounce", intensity, "coin_bounce", 70)

## The coin chattering on its rim, immediately after the first contact.
func coin_roll(intensity: float = 0.5) -> void:
	one_shot("phys_coin_roll", intensity, "coin_roll", 300)

## The coin settling flat.
func coin_rest(intensity: float = 0.45) -> void:
	one_shot("phys_coin_rest", intensity, "coin_rest", 300)

# ------------------------------------------------------------------ DIAGNOSTICS

func event_log() -> Array:
	return _event_log.duplicate(true)

func clear_event_log() -> void:
	_event_log.clear()

func events_named(name: String) -> Array:
	var out: Array = []
	for e in _event_log:
		if str(e.get("name", "")) == name:
			out.append(e)
	return out

func _log(name: String, pitch: float, intensity: float, kind: String) -> void:
	_event_log.append({
		"name": name,
		"pitch": pitch,
		"intensity": intensity,
		"kind": kind,
		"seq": _event_seq,
		"msec": Time.get_ticks_msec(),
	})
	if _event_log.size() > EVENT_LOG_LIMIT:
		_event_log.pop_front()

func _audio_on() -> bool:
	if not enabled:
		return false
	if not is_instance_valid(AudioManager):
		return false
	return AudioManager.sfx_enabled and not AudioManager.is_muted()

func _exit_tree() -> void:
	stop_all()
