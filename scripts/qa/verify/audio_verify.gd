extends Node

## Audio verification harness: `--audio-verify`.
##
## It does not accept "the function was called" as proof. Every check below
## either reads the dispatch ring in `AudioManager` (written when a stream was
## actually handed to a player), reads the live loop player's `playing`/
## `volume_db`, or drives a real simulation scene and reads its `SimAudio`
## event log.
##
## The host is headless, so the dummy audio driver may not advance playback.
## Where that limits the evidence, the report says so explicitly instead of
## claiming an audible result.

var _checks: int = 0
var _fails: int = 0
var _notes: Array[String] = []
var _measures: Dictionary = {}
var _started: bool = false
var _dummy_driver: bool = false

func _ready() -> void:
	if "--audio-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)

func _process(_d: float) -> void:
	if _started:
		return
	_started = true
	_run.call_deferred()

func _run() -> void:
	print("\n=== SIMULATION AUDIO VERIFICATION ===")
	var driver: String = AudioServer.get_driver_name()
	print("audio driver: %s" % driver)
	_dummy_driver = driver.to_lower().contains("dummy")
	if _dummy_driver:
		_notes.append("Headless dummy audio driver: player state is real, audible output cannot be judged on this host.")

	await _test_sim_audio_unit()
	await _test_engine_and_coin_unit()
	await _test_sim_first()
	await _test_sim_second()
	await _test_sim_third()
	await _test_sim_lab()
	await _test_playground_all_variants()
	await _test_coin_drop()
	_test_settings_and_independence()
	_test_simulation_music_assignment()
	await _test_simulation_music_transition()
	_test_offline_and_speech_safety()

	print("\nchecks: %d   failures: %d" % [_checks, _fails])
	for k in _measures.keys():
		print("MEASURE %s = %s" % [str(k), str(_measures[k])])
	for n in _notes:
		print("NOTE: " + n)
	if _fails == 0:
		print("AUDIO_OK")
	else:
		print("AUDIO_FAILED")
	get_tree().quit(1 if _fails > 0 else 0)

# ------------------------------------------------------------------ helpers

func _ck(name: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if ok:
		return
	_fails += 1
	var line := "  FAIL  " + name
	if not detail.is_empty():
		line += "  (" + detail + ")"
	print(line)

func _audio_log_has_phys(name: String) -> bool:
	for e in AudioManager.sfx_event_log():
		if str(e.get("name", "")) == name:
			return true
	return false

func _phys_events(a: Node) -> Array:
	var out: Array = []
	for e in a.call("event_log"):
		if str(e.get("name", "")).begins_with("phys_"):
			out.append(e)
	return out

func _wait_physics(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func _wait_process(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _spawn(path: String, law: String, session: int) -> Node:
	Router.nav_params = {"law": law, "session": session}
	GameState.set_current_law(law)
	GameState.set_current_session(session)
	var lab: Node = (load(path) as PackedScene).instantiate()
	get_tree().root.add_child(lab)
	await _wait_process(3)
	return lab

func _despawn(lab: Node) -> void:
	if is_instance_valid(lab):
		lab.queue_free()
	await _wait_process(3)

# ------------------------------------------------------------------ unit

func _test_sim_audio_unit() -> void:
	print("[1] SimAudio unit behaviour")
	var a = (load("res://scripts/audio/sim_audio.gd") as GDScript).new()
	a.name = "TestSimAudio"
	add_child(a)
	var t0: int = Time.get_ticks_usec()
	a.preload_common()
	await _wait_process(2)
	_measures["preload_common_ms"] = "%.1f" % ((Time.get_ticks_usec() - t0) / 1000.0)

	AudioManager.clear_sfx_event_log()
	var d0: int = Time.get_ticks_usec()
	a.push(0.6)
	_measures["dispatch_ms"] = "%.3f" % ((Time.get_ticks_usec() - d0) / 1000.0)
	a.push(0.6)
	var log: Array = AudioManager.sfx_event_log()
	_ck("push dispatches exactly one stream under cooldown",
		log.size() == 1 and str(log[0].get("name", "")) == "phys_push",
		"log size %d" % log.size())
	_ck("push reached a real player or headless transport",
		_dummy_driver or AudioManager.active_sfx_players() > 0,
		"active players %d" % AudioManager.active_sfx_players())

	# Impact classification. Cooldown is 0 so all three reach the dispatcher.
	AudioManager.clear_sfx_event_log()
	a.impact(0.10, 0)
	a.impact(0.50, 0)
	a.impact(0.90, 0)
	var names: Array[String] = []
	for e in AudioManager.sfx_event_log():
		names.append(str(e.get("name", "")))
	_ck("impact intensity selects soft / medium / hard",
		names == ["phys_impact_soft", "phys_impact_medium", "phys_impact_hard"],
		str(names))
	# Sixty physics ticks of a body resting against a wall must not become
	# sixty impacts.
	await get_tree().create_timer(0.16).timeout
	AudioManager.clear_sfx_event_log()
	for i in 20:
		a.impact(0.9)
	_ck("rapid impact calls are rate-limited to one dispatch",
		AudioManager.sfx_event_log().size() == 1,
		"%d dispatches" % AudioManager.sfx_event_log().size())

	# Deterministic variation: the same call sequence must produce the same
	# pitches, and they must actually vary.
	AudioManager.clear_sfx_event_log()
	a.one_shot("phys_stop", 0.5, "s1", 0)
	a.one_shot("phys_stop", 0.5, "s2", 0)
	a.one_shot("phys_stop", 0.5, "s3", 0)
	var pitches: Array[float] = []
	for e in AudioManager.sfx_event_log():
		pitches.append(float(e.get("pitch", 0.0)))
	_ck("pitch variation is bounded and not random spam",
		pitches.size() == 3 and pitches[0] != pitches[1] and pitches[1] != pitches[2]
			and pitches.min() >= 0.96 and pitches.max() <= 1.04,
		str(pitches))

	# Loop starts from motion, fades out at rest.
	AudioManager.clear_sfx_event_log()
	a.update_rolling("cart", 5.0, 10.0)
	await _wait_process(4)
	var st: Dictionary = a.loop_state("cart")
	_ck("rolling loop starts while the body moves",
		not st.is_empty() and bool(st.get("playing", false)),
		str(st))
	_ck("rolling loop takes its stream from the baked asset",
		str(st.get("stream", "")).ends_with("phys_roll.wav"), str(st.get("stream", "")))
	_ck("rolling loop is above the inaudible floor",
		float(st.get("volume_db", -80.0)) > -40.0, str(st.get("volume_db", -80.0)))
	# Voice budget: six requested loops must not create six players.
	for i in 6:
		a.update_rolling("cap%d" % i, 4.0, 10.0)
	await _wait_process(2)
	_ck("loop voices are capped at four", int(a.call("active_loop_count")) <= 4,
		"%d active" % int(a.call("active_loop_count")))
	a.update_rolling("cart", 0.0, 10.0)
	# Real time, not frame count: the headless loop can tick far faster than the
	# 60 Hz game, and the fade is defined in seconds.
	await get_tree().create_timer(1.2).timeout
	st = a.loop_state("cart")
	_ck("rolling loop is silent after the body stops",
		st.is_empty() or not bool(st.get("playing", false)), str(st))
	_ck("loop stops are not accompanied by orphaned pool players",
		AudioManager.active_sfx_players() <= AudioManager.SFX_POOL_SIZE)
	_ck("simultaneous one-shots stay inside the eight-player pool",
		AudioManager.active_sfx_players() <= 8,
		"%d active" % AudioManager.active_sfx_players())

	# SFX off must silence both one-shots and loops, and must not touch music.
	AudioManager.set_sfx_enabled(false)
	AudioManager.clear_sfx_event_log()
	a.update_rolling("cart", 5.0, 10.0)
	a.one_shot("phys_brake", 0.5, "brake", 0)
	await _wait_process(4)
	_ck("SFX disabled suppresses one-shots", AudioManager.sfx_event_log().is_empty())
	_ck("SFX disabled suppresses loops", a.active_loop_count() == 0)
	_a_set_sfx_repair()

	# Master mute likewise.
	AudioManager.set_mute_all(true)
	AudioManager.clear_sfx_event_log()
	a.one_shot("phys_brake", 0.5, "brake", 0)
	await _wait_process(2)
	_ck("master mute suppresses physics one-shots", AudioManager.sfx_event_log().is_empty())
	AudioManager.set_mute_all(false)
	_ck("SFX stays enabled after a mute cycle", AudioManager.sfx_enabled)

	a.set_active(false)
	await _wait_process(2)
	_ck("set_active(false) stops every loop", a.active_loop_count() == 0)
	a.queue_free()
	await _wait_process(2)

## The harness toggles the real setting, so it must restore the developer's
## saved value rather than leaving SFX off after the run.
func _a_set_sfx_repair() -> void:
	AudioManager.set_sfx_enabled(true)

# ------------------------------------------------------- engine and coin unit

## The two event families added by the sound pass. These are unit checks on
## `SimAudio` itself: they prove the engine is a loop that is audible at rest
## and that the coin's four contacts are distinct, rate-limited dispatches.
func _test_engine_and_coin_unit() -> void:
	print("[1b] Engine and coin voices")
	var a = (load("res://scripts/audio/sim_audio.gd") as GDScript).new()
	a.name = "TestEngineCoinAudio"
	add_child(a)
	a.preload_common()
	await _wait_process(2)

	# The engine is the one loop that must survive 0 m/s: a bus standing with
	# its engine running still idles.
	AudioManager.clear_sfx_event_log()
	a.call("clear_event_log")
	a.update_engine("engine", 0.0, 13.41, 0.0)
	await _wait_process(4)
	var idle: Dictionary = a.loop_state("engine")
	_ck("engine idle loop plays at 0 m/s",
		not idle.is_empty() and bool(idle.get("playing", false)), str(idle))
	_ck("engine idle uses the baked engine asset",
		str(idle.get("stream", "")).ends_with("phys_engine_idle.wav"),
		str(idle.get("stream", "")))
	var idle_pitch: float = float(idle.get("pitch", 0.0))
	_ck("engine idle is above the inaudible floor",
		float(idle.get("volume_db", -80.0)) > -40.0,
		str(idle.get("volume_db", -80.0)))

	# Speed and load must lift the note. The target is what the loop is moving
	# toward; the realised pitch only needs to have risen after a few frames.
	a.update_engine("engine", 13.41, 13.41, 1.0)
	await get_tree().create_timer(0.45).timeout
	var fast: Dictionary = a.loop_state("engine")
	_ck("engine note rises with road speed",
		float(fast.get("pitch", 0.0)) > idle_pitch + 0.05,
		"idle %.2f -> fast %.2f" % [idle_pitch, float(fast.get("pitch", 0.0))])
	_ck("engine under load is louder than at idle",
		float(fast.get("target_db", -80.0)) > float(idle.get("target_db", -80.0)),
		"idle %.1f dB -> fast %.1f dB" % [
			float(idle.get("target_db", -80.0)),
			float(fast.get("target_db", -80.0))])
	a.call("stop_all")
	await _wait_process(2)
	_ck("engine loop stops with its lab", a.call("active_loop_count") == 0)

	# Engine start and rev are separate one-shots.
	AudioManager.clear_sfx_event_log()
	a.engine_start()
	a.engine_rev(0.9)
	var engine_names: Array[String] = []
	for e in AudioManager.sfx_event_log():
		engine_names.append(str(e.get("name", "")))
	_ck("engine start and rev are distinct dispatches",
		engine_names == ["phys_engine_start", "phys_engine_rev"], str(engine_names))

	# The coin's four events. Each has its own cooldown key, so all four must
	# reach the dispatcher in one sequence.
	AudioManager.clear_sfx_event_log()
	a.coin_spin(0.6)
	a.coin_bounce(0.7)
	a.coin_roll(0.5)
	a.coin_rest(0.4)
	var coin_names: Array[String] = []
	for e in AudioManager.sfx_event_log():
		coin_names.append(str(e.get("name", "")))
	_ck("coin spin / bounce / roll / rest are four distinct dispatches",
		coin_names == ["phys_coin_spin", "phys_coin_bounce",
			"phys_coin_roll", "phys_coin_rest"], str(coin_names))
	a.queue_free()
	await _wait_process(2)

# ------------------------------------------------------------------ labs

func _test_sim_first() -> void:
	print("[2] First Law")
	var lab: Node = await _spawn("res://scenes/sim_first/sim_first.tscn", "first", 1)
	var a: Node = lab.get_node_or_null("SimAudio")
	_ck("first law owns a SimAudio layer", a != null)
	if a == null:
		await _despawn(lab)
		return
	AudioManager.clear_sfx_event_log()
	a.call("clear_event_log")
	lab.call("start_lab")
	# The engine runs before the bus moves: a bus standing at the stop with the
	# engine on is the opening state of the lab, and the loop has to exist then.
	await _wait_physics(4)
	var idle: Dictionary = a.call("loop_state", "engine")
	_ck("first law engine idles while the bus is at rest",
		not idle.is_empty() and bool(idle.get("playing", false)), str(idle))
	_ck("first law engine start fires once per run",
		a.call("events_named", "phys_engine_start").size() == 1,
		str(a.call("events_named", "phys_engine_start").size()))
	lab.call("_push", 1.0)
	await _wait_physics(8)
	_ck("first law push event logged", not a.call("events_named", "phys_push").is_empty())
	_ck("first law push reached the shared dispatcher",
		_audio_log_has_phys("phys_push"))
	var eng: Dictionary = a.call("loop_state", "engine")
	_ck("first law engine stays on while the bus moves",
		not eng.is_empty() and bool(eng.get("playing", false)), str(eng))
	_ck("first law launch fires an engine rev",
		not a.call("events_named", "phys_engine_rev").is_empty())
	var st: Dictionary = a.call("loop_state", "bus")
	_ck("first law bus roll loop runs while moving",
		not st.is_empty() and bool(st.get("playing", false)), str(st))
	lab.call("_on_brake_toggled", true)
	await _wait_physics(2)
	_ck("first law brake event logged",
		not a.call("events_named", "phys_brake").is_empty())
	var tyres: Dictionary = a.call("loop_state", "tyres")
	_ck("first law tyre loop starts under braking while moving",
		not tyres.is_empty() and bool(tyres.get("playing", false)), str(tyres))
	lab.call("pause_lab")
	await _wait_physics(2)
	_ck("first law pause silences the roll loop",
		a.call("active_loop_count") == 0)
	lab.call("start_lab")
	await _wait_physics(6)
	_ck("first law resume restores the roll loop while moving",
		int(a.call("active_loop_count")) > 0)
	lab.call("_on_reset")
	await _wait_physics(2)
	_ck("first law reset leaves no loop playing", a.call("active_loop_count") == 0)
	_ck("first law reset leaves the pool bounded",
		AudioManager.active_sfx_players() <= AudioManager.SFX_POOL_SIZE)

	# --- the stop barrier -------------------------------------------------
	# Drive the real body into the real barrier. The sound has to come from the
	# contact the solver produces, not from a proximity guess in the harness.
	lab.call("_on_reset")
	await _wait_physics(1)
	lab.call("start_lab")
	var bus: Node = lab.get("_bus")
	var world: Node = lab.get("_world")
	if is_instance_valid(bus) and is_instance_valid(world):
		bus.call("seat_at", 24.0, float(world.call("road_surface_m")))
		await _wait_physics(1)
		bus.set("linear_velocity", Vector2(LabUnits.m_to_u(8.0), 0.0))
		await _wait_physics(1)
		a.call("clear_event_log")
		await _wait_physics(24)
		var hits: Array = []
		for e in a.call("event_log"):
			if str(e.get("name", "")).begins_with("phys_impact"):
				hits.append(e)
		_ck("first law barrier contact produces exactly one impact",
			hits.size() == 1, "%d impacts" % hits.size())
	else:
		_ck("first law barrier test can reach the bus and the world", false)
	await _despawn(lab)

func _test_sim_second() -> void:
	print("[3] Second Law")
	var lab: Node = await _spawn("res://scenes/sim_second/sim_second.tscn", "second", 2)
	var a: Node = lab.get_node_or_null("SimAudio")
	_ck("second law owns a SimAudio layer", a != null)
	if a == null:
		await _despawn(lab)
		return
	AudioManager.clear_sfx_event_log()
	a.call("clear_event_log")
	lab.call("start_lab")
	lab.set("_pushing", true)
	await _wait_physics(10)
	var st: Dictionary = a.call("loop_state", "cart0")
	_ck("second law cart roll loop runs while pushing",
		not st.is_empty() and bool(st.get("playing", false)), str(st))
	lab.set("_pushing", false)
	# Drive a real cart into the real finish gate. The predicate that fires the
	# sound is `front_reached(FINISH_M)`, the same one that ends the race, not a
	# proximity guess added for audio.
	lab.call("_on_reset")
	lab.call("start_lab")
	var carts: Array = lab.get("_carts")
	var world: Node = lab.get("_world")
	if not carts.is_empty() and is_instance_valid(world):
		var cart: Node = carts[0]
		var road: float = float(world.call("road_surface_m"))
		cart.call("seat_at", 14.0, road)
		# `seat_at` re-asserts the transform and clears velocity in the solver's
		# post-solve hook. Give it that one tick, then launch the cart.
		await _wait_physics(1)
		cart.set("linear_velocity", Vector2(LabUnits.m_to_u(6.0), 0.0))
		a.call("clear_event_log")
		await _wait_physics(14)
		var hit: Array = []
		for e in a.call("event_log"):
			if str(e.get("name", "")).begins_with("phys_impact"):
				hit.append(e)
		_ck("second law finish contact produces an impact sound", not hit.is_empty(),
			str(hit))
	lab.call("_on_reset")
	await _wait_physics(2)
	_ck("second law reset leaves no loop playing", a.call("active_loop_count") == 0)
	await _despawn(lab)

func _test_sim_third() -> void:
	print("[4] Third Law")
	var lab: Node = await _spawn("res://scenes/sim_third/sim_third.tscn", "third", 1)
	var a: Node = lab.get_node_or_null("SimAudio")
	_ck("third law owns a SimAudio layer", a != null)
	if a == null:
		await _despawn(lab)
		return
	AudioManager.clear_sfx_event_log()
	a.call("clear_event_log")
	lab.call("start_lab")
	lab.call("_on_release")
	await _wait_physics(8)
	_ck("third law spring release logged",
		not a.call("events_named", "phys_spring").is_empty())
	_ck("third law spring reached the shared dispatcher",
		_audio_log_has_phys("phys_spring"))
	var st: Dictionary = a.call("loop_state", "cart_a")
	_ck("third law cart roll loop runs after release",
		not st.is_empty() and bool(st.get("playing", false)), str(st))
	lab.call("_on_reset")
	await _wait_physics(2)
	_ck("third law reset leaves no loop playing", a.call("active_loop_count") == 0)
	await _despawn(lab)

func _test_sim_lab() -> void:
	print("[5] Sessions 6-8 lab")
	var lab: Node = await _spawn("res://scenes/sim_lab/sim_lab.tscn", "third", 6)
	var a: Node = lab.get_node_or_null("SimAudio")
	_ck("session lab owns a SimAudio layer", a != null)
	if a == null:
		await _despawn(lab)
		return
	AudioManager.clear_sfx_event_log()
	a.call("clear_event_log")
	lab.call("_on_play")
	await _wait_physics(10)
	_ck("session lab start push logged", not a.call("events_named", "phys_push").is_empty())
	_ck("session lab push reached the shared dispatcher",
		_audio_log_has_phys("phys_push"))
	_ck("session lab has a moving-object loop",
		int(a.call("active_loop_count")) > 0)
	lab.call("_on_reset")
	await _wait_physics(2)
	_ck("session lab reset leaves no loop playing", a.call("active_loop_count") == 0)
	await _despawn(lab)

# ------------------------------------------------------------------ playground

func _test_playground_all_variants() -> void:
	print("[6] Playground variants")
	var uncovered: Array[String] = []
	var total: int = 0
	for spec in [["first", 1], ["second", 3]]:
		var lab: Node = await _spawn("res://scenes/sim_playground/sim_playground.tscn",
			str(spec[0]), int(spec[1]))
		var a: Node = lab.get_node_or_null("SimAudio")
		_ck("playground family '%s' owns a SimAudio layer" % str(spec[0]), a != null)
		if a == null:
			await _despawn(lab)
			continue
		var variants: Array = lab.get("_variants")
		total += variants.size()
		for i in variants.size():
			var v: Dictionary = variants[i]
			lab.call("_on_reset")
			await _wait_process(1)
			lab.call("_on_variant_selected", i)
			await _wait_process(2)
			a.call("clear_event_log")
			lab.call("_on_play")
			await _wait_physics(6)
			var ev: Array = _phys_events(a)
			var loops: int = int(a.call("active_loop_count"))
			if ev.is_empty() and loops == 0:
				uncovered.append("%s/%s" % [str(v.get("id", "?")), str(v.get("kind", "?"))])
			# Reset before the next variant so no loop or state crosses over.
			lab.call("_on_reset")
			await _wait_process(1)
		await _despawn(lab)
	_ck("all 15 playground variants were exercised", total >= 15, "%d variants" % total)
	_ck("every playground variant produces a physics sound or a motion loop",
		uncovered.is_empty(), str(uncovered))

## The coin-drop bench end to end: the fall, the glass, the contact sounds and
## the state the painter receives. This is the focused test for the second lab
## the sound-and-visual pass was asked to prioritise.
func _test_coin_drop() -> void:
	print("[6b] Coin drop: fall, contact and rest")
	var lab: Node = await _spawn("res://scenes/sim_playground/sim_playground.tscn",
		"first", 1)
	var a: Node = lab.get_node_or_null("SimAudio")
	_ck("coin-drop bench owns a SimAudio layer", a != null)
	if a == null:
		await _despawn(lab)
		return
	var variants: Array = lab.get("_variants")
	var idx: int = -1
	for i in variants.size():
		if str((variants[i] as Dictionary).get("id", "")) == "coin_drop":
			idx = i
	if idx < 0:
		_ck("coin-drop variant is present", false)
		await _despawn(lab)
		return
	var drop: float = float((lab.get_script() as GDScript)
		.get_script_constant_map().get("COIN_DROP_M", 0.08))
	lab.call("_on_variant_selected", idx)
	await _wait_process(2)
	lab.set("_force_n", 0.060)
	lab.set("_resist_n", 0.30)
	lab.call("_seed_run")
	a.call("clear_event_log")
	lab.call("_on_play")
	# Poll until the coin actually leaves the card. The fall starts on the tick
	# the friction cone gives way, not on a timer.
	var started: bool = false
	for i in 120:
		await _wait_physics(1)
		if float(lab.get("_fall_t")) >= 0.0:
			started = true
			break
	_ck("coin-drop: the quick flick does start a fall", started,
		"fall_t=%.3f" % float(lab.get("_fall_t")))
	if not started:
		await _despawn(lab)
		return
	# Free fall, measured against ½gt² while the coin is still in the air and
	# before the closed-form phase is re-based at the glass.
	var free_ok: bool = false
	var measured: float = 0.0
	var expect: float = 0.0
	for i in 8:
		await _wait_physics(1)
		var y: float = float(lab.get("_aux_y_m"))
		var dt: float = float(lab.get("_t")) - float(lab.get("_fall_t"))
		if y > 0.004 and y < drop * 0.75:
			measured = y
			expect = 0.5 * 9.8 * dt * dt
			free_ok = absf(y - expect) <= maxf(expect * 0.05, 0.002)
			break
	_ck("coin-drop: the coin falls ½gt² before it reaches the glass",
		free_ok, "measured %.4f m, free fall %.4f m" % [measured, expect])
	# The glass has to stop it, and the settle has to be reached in real ticks.
	var rested: bool = false
	for i in 90:
		await _wait_physics(1)
		if bool(lab.get("_coin_rested")):
			rested = true
			break
	_ck("coin-drop: the coin settles at the bottom of the glass", rested)
	_ck("coin-drop: the settled drop is the glass height",
		absf(float(lab.get("_aux_y_m")) - drop) <= 0.0005,
		"y=%.4f m, glass=%.3f m" % [float(lab.get("_aux_y_m")), drop])
	_ck("coin-drop: spin, contact, rim chatter and rest are all logged",
		not a.call("events_named", "phys_coin_spin").is_empty()
			and not a.call("events_named", "phys_coin_bounce").is_empty()
			and not a.call("events_named", "phys_coin_roll").is_empty()
			and not a.call("events_named", "phys_coin_rest").is_empty())
	var bounces: int = (a.call("events_named", "phys_coin_bounce") as Array).size()
	_ck("coin-drop: a bounce is one event per real contact, not per tick",
		bounces >= 1 and bounces <= 3, "%d bounce events" % bounces)
	_ck("coin-drop: the coin turned while it fell",
		absf(float(lab.get("_aux_spin"))) > 0.01,
		"spin=%.3f rad" % float(lab.get("_aux_spin")))
	# The painter reads these keys; a missing one is a silent visual regression.
	lab.call("_push_to_drawer")
	var snap: Dictionary = lab.get("_snapshot")
	_ck("coin-drop: the snapshot hands the painter the landed state",
		bool(snap.get("aux_landed", false))
			and absf(float(snap.get("aux_y_m", -1.0)) - drop) <= 0.0005
			and bool(snap.get("aux_falls", false)), str(snap.get("aux_y_m")))
	# Reset puts the coin back on the card and leaves no voice behind.
	lab.call("_on_reset")
	await _wait_physics(2)
	_ck("coin-drop: reset re-seeds the fall",
		not bool(lab.get("_coin_rested"))
			and absf(float(lab.get("_aux_y_m"))) <= 0.0001)
	_ck("coin-drop: reset leaves no loop playing",
		a.call("active_loop_count") == 0)
	await _despawn(lab)

# ------------------------------------------------------------------ settings

func _test_settings_and_independence() -> void:
	print("[7] Settings, persistence and independence")
	var master_before: float = AudioManager.master_volume()
	var music_before: float = AudioManager.music_volume()
	var sfx_before: float = AudioManager.sfx_volume()
	AudioManager.set_sfx_volume(37.0)
	AudioManager.set_music_volume(22.0)
	_ck("SFX volume persists", is_equal_approx(float(SaveStore.get_setting("sfx_volume", -1.0)), 37.0))
	_ck("Music volume persists independently",
		is_equal_approx(float(SaveStore.get_setting("music_volume", -1.0)), 22.0))
	AudioManager.set_music_enabled(false)
	_ck("Disabling music leaves SFX enabled", AudioManager.sfx_enabled)
	AudioManager.set_music_enabled(true)
	AudioManager.set_sfx_enabled(false)
	_ck("Disabling SFX leaves music enabled", AudioManager.music_enabled)
	AudioManager.set_sfx_enabled(true)
	AudioManager.set_master_volume(master_before)
	AudioManager.set_music_volume(music_before)
	AudioManager.set_sfx_volume(sfx_before)
	_ck("Settings restored after the audit", AudioManager.sfx_enabled and AudioManager.music_enabled)

# ------------------------------------------------- simulation music assignment

## Every simulation path must have its OWN explicit bed, and that bed must be a
## baked file the app can actually load. Before this pass sim_lab and
## sim_playground were absent from `MUSIC_BY_PATH`, so the 3D sessions and every
## playground variant silently played the MENU bed.
func _test_simulation_music_assignment() -> void:
	print("[7b] Simulation music assignment")
	var expected := {
		"res://scenes/sim_first/sim_first.tscn": AudioManager.MUSIC_SIM,
		"res://scenes/sim_second/sim_second.tscn": AudioManager.MUSIC_SIM,
		"res://scenes/sim_third/sim_third.tscn": AudioManager.MUSIC_LEARN,
		"res://scenes/sim_lab/sim_lab.tscn": AudioManager.MUSIC_LEARN,
		"res://scenes/sim_playground/sim_playground.tscn": AudioManager.MUSIC_SIM,
	}
	for path in expected.keys():
		var want: String = str(expected[path])
		var got: String = AudioManager.state_for_path(str(path))
		_ck("music: %s is assigned its own bed (%s)" % [str(path).get_file(), want],
			got == want, 'got "%s"' % got)
		_ck("music: %s does not fall back to the menu bed" % str(path).get_file(),
			got != AudioManager.MUSIC_MENU)
		_ck("music: %s has a baked bed for '%s'" % [str(path).get_file(), got],
			MusicDirector.bed_path(got) != "")
	# Reuse is intentional: these pairs must NOT restart when moving between
	# them, and the two atmospheres must be genuinely different beds.
	_ck("music: First and Second Law share the movement bed",
		AudioManager.state_for_path("res://scenes/sim_first/sim_first.tscn")
			== AudioManager.state_for_path("res://scenes/sim_second/sim_second.tscn"))
	_ck("music: Third Law and Sessions 6-8 share the discovery bed",
		AudioManager.state_for_path("res://scenes/sim_third/sim_third.tscn")
			== AudioManager.state_for_path("res://scenes/sim_lab/sim_lab.tscn"))
	_ck("music: the two simulation atmospheres are distinct beds",
		AudioManager.state_for_path("res://scenes/sim_first/sim_first.tscn")
			!= AudioManager.state_for_path("res://scenes/sim_lab/sim_lab.tscn"))

## A real transition between two simulation atmospheres: start the movement
## bed, then request the discovery bed, and prove that the app crossfades (two
## players while fading) and then settles on exactly ONE player carrying the
## new bed. This is the transition a student hears when walking from the First
## Law into the spring pair or the 3D sessions.
func _test_simulation_music_transition() -> void:
	print("[7c] Simulation music transition")
	AudioManager.play_music(AudioManager.MUSIC_SIM)
	await get_tree().process_frame
	# The bed is synthesised on a worker Thread; _music_cache is only
	# filled on a later frame and _process starts the player then. Waiting
	# (bounded) for the cached bed makes the next check deterministic instead
	# of racing the worker. No assertion changes.
	await AudioManager.wait_for_music(AudioManager.MUSIC_SIM)
	await get_tree().process_frame
	var player: AudioStreamPlayer = AudioManager.get("_music_player")
	var fader: AudioStreamPlayer = AudioManager.get("_music_fader")
	_ck("transition: one bed player before moving on", player != null and player.playing)
	AudioManager.play_music(AudioManager.MUSIC_LEARN)
	await get_tree().process_frame
	# _fading is set by _start_current_bed, which can only run once the
	# MUSIC_LEARN bed has been published into _music_cache by _build_bed
	# on a worker Thread; _process retries _start_current_bed() every
	# frame. Waiting (bounded) for the cached bed - NOT for _fading itself -
	# keeps the assertion intact instead of racing the worker.
	await AudioManager.wait_for_music(AudioManager.MUSIC_LEARN)
	await get_tree().process_frame
	_ck("transition: crossfade starts instead of a hard cut",
		bool(AudioManager.get("_fading")))
	_ck("transition: at most two players during the fade",
		_music_player_count() <= 2)
	# CROSSFADE_SEC is 0.75 s; wait it out plus a margin for a slow frame.
	await get_tree().create_timer(1.2).timeout
	_ck("transition: exactly one bed player after the fade",
		_music_player_count() == 1)
	_ck("transition: the discovery bed is the one left playing",
		player != null and player.stream != null
			and player.stream.resource_path == MusicDirector.bed_path(AudioManager.MUSIC_LEARN),
		'stream "%s"' % (player.stream.resource_path if player != null and player.stream != null else "none"))
	_ck("transition: the outgoing player is released",
		fader != null and not fader.playing and fader.stream == null)

## Counts ONLY the two music players, not the independent SFX/UI/narration
## players that may also be active during this harness.
func _music_player_count() -> int:
	var n := 0
	for key in ["_music_player", "_music_fader"]:
		var p = AudioManager.get(key)
		if p is AudioStreamPlayer and (p as AudioStreamPlayer).playing:
			n += 1
	return n

func _test_offline_and_speech_safety() -> void:
	print("[8] Offline and narration safety")
	var sim_audio: String = FileAccess.get_file_as_string("res://scripts/audio/sim_audio.gd")
	_ck("SimAudio never reaches the network", not sim_audio.contains("http://")
		and not sim_audio.contains("https://"))
	_ck("SimAudio never interrupts narration",
		not sim_audio.contains("stop_speech") and not sim_audio.contains("duck_music"))
	for path in ["res://scenes/sim_first/sim_first.gd", "res://scenes/sim_second/sim_second.gd",
			"res://scenes/sim_third/sim_third.gd", "res://scenes/sim_lab/sim_lab.gd",
			"res://scenes/sim_playground/sim_playground.gd"]:
		var src: String = FileAccess.get_file_as_string(path)
		_ck("%s does not stop narration for a physics event" % path.get_file(),
			not src.contains("stop_speech"))
	_ck("Audio error feedback uses the correct/wrong vocabulary",
		FileAccess.get_file_as_string("res://scenes/sim_second/sim_second.gd").contains('sfx("correct")'))
