extends Node

## Interaction stress harness for EVERY simulation screen.
##
## `--verify-sim` proves a lab's physics is correct; this harness asks a
## different question: does the lab survive the way a student actually abuses
## it? Every case below is a real interaction pattern - open/pause/resume/reset
## cycles, rapid repeated taps, every button, every slider end-stop, leaving and
## re-entering, two labs overlapping in one physics world, and a long run -
## executed against a freshly spawned instance so one case cannot mask another.
##
## It is deliberately a harness of its own rather than more checks inside
## `sim_verify.gd`: a crash here kills the process, so each `SIM_STRESS_STEP`
## line is printed BEFORE the interaction it names. The last line in the log is
## therefore the exact control that took the app down, which is the only
## reliable way to attribute a hard crash.
##
##   godot --headless --path <project> --sim-stress
##   godot --headless --path <project> --sim-stress --sim-stress-low
##
## `--sim-stress-low` is a conservative low-end profile: it caps the engine at
## 30 fps and spends the same budget in fewer, heavier frames. It does NOT
## reproduce a real phone's GPU, memory pressure or thermal throttling - see the
## report for what it can and cannot claim.

const SETTLE_TICKS := 8
## Physics ticks a running lab gets before it is judged "still healthy".
const LONG_RUN_TICKS := 600
## Spawn/free cycles for the re-entry case.
const REOPEN_CYCLES := 6
## How many times a single control is hammered in the rapid-tap case.
const RAPID_TAPS := 24

var _passed: int = 0
var _failed: int = 0
var _host: CanvasLayer
var _screen: Node = null
var _low_end: bool = false
## Optional substring filter (`--sim-stress-only=sim_second`) for iterating on
## one laboratory without running the whole sweep.
var _only: String = ""

func _ready() -> void:
	if not OS.get_cmdline_args().has("--sim-stress"):
		set_process(false)
		return
	_low_end = OS.get_cmdline_args().has("--sim-stress-low")
	for a in OS.get_cmdline_args():
		var s: String = str(a)
		if s.begins_with("--sim-stress-only="):
			_only = s.substr("--sim-stress-only=".length())
		elif s.begins_with("--sim-stress-size="):
			# Emulates a small phone window on its own, to attribute a failure
			# between the LOW quality preset and the compact layout.
			var wh: PackedStringArray = s.substr("--sim-stress-size=".length()).split("x")
			if wh.size() == 2:
				get_tree().root.size = Vector2i(int(wh[0]), int(wh[1]))
				get_tree().root.content_scale_size = Vector2i(int(wh[0]), int(wh[1]))
	if _low_end:
		# A low-end phone runs the LOW quality preset (no ambient animation,
		# instant transitions) on a small screen, so both are applied: the
		# viewport is shrunk to a 568x320-class window and every screen lays
		# itself out compactly.
		#
		# The FRAME RATE is deliberately not throttled. Headless already runs
		# physics in a fixed-step loop decoupled from rendering, and capping
		# fps only stretched the run to wall-clock hours without testing
		# anything more (measured: the first attempt never finished).
		# GPU, thermal and memory pressure cannot be simulated here at all -
		# see the report's limitations.
		Quality.set_level(Quality.Level.LOW)
		get_tree().root.size = Vector2i(568, 320)
		get_tree().root.content_scale_size = Vector2i(568, 320)
	call_deferred("_run")

func _run() -> void:
	print("=== SIM STRESS (%s profile) ==="
		% ("low-end" if _low_end else "default"))
	if not GameState.has_profile:
		GameState.create_profile("Stress", "A", "9")
	var targets: Array = _targets()
	print("targets: %d" % targets.size())
	var mem_before: float = float(Performance.get_monitor(
		Performance.MEMORY_STATIC)) / 1048576.0
	for tgt in targets:
		if not _only.is_empty() and not str(tgt.label).contains(_only):
			continue
		await _stress_target(tgt)
	var mem_after: float = float(Performance.get_monitor(
		Performance.MEMORY_STATIC)) / 1048576.0
	var orphans: int = int(Performance.get_monitor(
		Performance.OBJECT_ORPHAN_NODE_COUNT))
	var objects: int = int(Performance.get_monitor(Performance.OBJECT_COUNT))
	print("--- resource footprint ---")
	print("orphan nodes: %d   live objects: %d   static memory: %.1f -> %.1f MB"
		% [orphans, objects, mem_before, mem_after])
	if orphans > 0:
		_fail("leak: %d orphan node(s) survived the stress run" % orphans)
	print("----------------------------------------")
	print("SIM_STRESS_SUMMARY passed=%d failed=%d"
		% [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)

## Every simulation the router can open, one entry per (scene, session) the
## curriculum actually uses.
func _targets() -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for law in ["first", "second", "third"]:
		for session in ContentDB.sessions_for_law(law):
			var scene: String = ContentDB.sim_scene_for(law, int(session))
			if scene.is_empty():
				continue
			var key := "%s|%d" % [scene, int(session)]
			if seen.has(key):
				continue
			seen[key] = true
			out.append({
				"scene": scene,
				"law": law,
				"session": int(session),
				"label": "%s(s%d)" % [scene.get_file().get_basename(), int(session)],
			})
	# Not every laboratory is reachable through a session route: the
	# Simulation Hub and the "more labs" entries open the law's own scene
	# directly, and sim_playground serves several law/variant families. Cover
	# each once more so no shipped laboratory is missing from the stress run.
	var extras := [
		["res://scenes/sim_second/sim_second.tscn", "second", 3],
		["res://scenes/sim_second/sim_second.tscn", "second", 5],
		["res://scenes/sim_third/sim_third.tscn", "third", 6],
		["res://scenes/sim_playground/sim_playground.tscn", "first", 2],
		["res://scenes/sim_playground/sim_playground.tscn", "third", 2],
		["res://scenes/sim_lab/sim_lab.tscn", "third", 6],
		["res://scenes/sim_lab/sim_lab.tscn", "third", 8],
	]
	for e in extras:
		out.append({
			"scene": str(e[0]),
			"law": str(e[1]),
			"session": int(e[2]),
			"label": "%s(s%d-%s)" % [str(e[0]).get_file().get_basename(),
				int(e[2]), str(e[1])],
		})
	return out

# ------------------------------------------------------------------ per target

func _stress_target(tgt: Dictionary) -> void:
	print("\n--- TARGET %s ---" % tgt.label)
	var before_fails: int = _failed
	var mem_before: float = _mem_mb()
	await _case_sweep(tgt)
	await _case_transport_cycles(tgt)
	await _case_rapid_taps(tgt)
	await _case_back(tgt)
	await _case_completion(tgt)
	await _case_overlap(tgt)
	await _case_reopen(tgt)
	await _case_router_lifecycle(tgt)
	await _case_long_run(tgt)
	print("MEM %s: %.1f -> %.1f MB" % [tgt.label, mem_before, _mem_mb()])
	if _failed == before_fails:
		_passed += 1
		print("PASS %s" % tgt.label)

# ------------------------------------------------------------------ spawning

func _spawn(tgt: Dictionary) -> Node:
	Router.nav_params = {"law": tgt.law, "session": tgt.session}
	GameState.set_current_law(tgt.law)
	GameState.set_current_session(tgt.session)
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	var packed: PackedScene = load(tgt.scene) as PackedScene
	if packed == null:
		_fail("%s: scene did not load" % tgt.label)
		return null
	var inst: Node = packed.instantiate()
	if inst == null:
		_fail("%s: scene instantiated to null" % tgt.label)
		return null
	_host.add_child(inst)
	_screen = inst
	await get_tree().process_frame
	await get_tree().process_frame
	await _ticks(SETTLE_TICKS)
	return inst

## Frees the live screen and its host, then lets the tree settle so the next
## case starts from a clean world.
func _drop() -> void:
	if _screen != null and is_instance_valid(_screen):
		_screen.queue_free()
	_screen = null
	if _host != null and is_instance_valid(_host):
		_host.queue_free()
	_host = null
	await get_tree().process_frame
	await get_tree().process_frame
	await _ticks(2)

func _ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

## Presses a button the way a finger does: a toggle flips its latch (and emits
## `toggled`, in the engine's order), then `pressed` fires.
func _press(b: Button) -> void:
	if b == null or not is_instance_valid(b):
		return
	if b.toggle_mode:
		b.button_pressed = not b.button_pressed
	b.pressed.emit()

func _close_popups() -> void:
	var layer: Node = Router.get("_popup_layer")
	if layer == null or not is_instance_valid(layer):
		return
	for c in layer.get_children():
		if c is CanvasLayer and is_instance_valid(c):
			Router.close_popup(c)

# ------------------------------------------------------------------ collectors

func _all(root: Node, kind: String) -> Array:
	var out: Array = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if not is_instance_valid(n):
			continue
		match kind:
			"button":
				if n is Button:
					out.append(n)
			"slider":
				if n is HSlider:
					out.append(n)
			"select":
				if n is OptionButton:
					out.append(n)
		for c in n.get_children():
			stack.append(c)
	return out

## Buttons that LEAVE the simulation or open a different screen are exercised
## by the dedicated cases (Back, overlap) rather than the all-buttons sweep;
## pressing them mid-sweep would destroy the instance and hide the rest.
func _is_nav_away(b: Button) -> bool:
	var t: String = str(b.text).to_lower()
	for word in ["settings", "exit", "back", "more lab", "select law",
			"continue", "done"]:
		if t.contains(word):
			return true
	if b.has_meta("goto"):
		var g: String = str(b.get_meta("goto"))
		if g in ["settings", "select_laws", "exit"]:
			return true
	return false

# ------------------------------------------------------------------ cases

## Presses every button and moves every slider/selector to its end-stops.
## Controls may be rebuilt by their own handlers, so the tree is re-collected
## after every press and every control is pressed at most once per instance.
func _case_sweep(tgt: Dictionary) -> void:
	var screen: Node = await _spawn(tgt)
	if screen == null:
		return
	var pressed: Dictionary = {}
	for round in 12:
		var did: bool = false
		for b in _all(_screen, "button"):
			if not is_instance_valid(b) or not b.is_visible_in_tree() or b.disabled:
				continue
			if pressed.has(b.get_instance_id()) or _is_nav_away(b):
				continue
			pressed[b.get_instance_id()] = true
			did = true
			print("SIM_STRESS_STEP %s press '%s'" % [tgt.label, str(b.text)])
			_press(b)
			await get_tree().process_frame
			await get_tree().process_frame
			_close_popups()
			if not is_instance_valid(_screen):
				_fail("%s: screen freed itself after pressing '%s'"
					% [tgt.label, str(b.text)])
				await _drop()
				return
		for s in _all(_screen, "slider"):
			if not is_instance_valid(s):
				continue
			var key: int = s.get_instance_id()
			if pressed.has(key):
				continue
			pressed[key] = true
			did = true
			for v in [s.min_value, s.max_value, (s.min_value + s.max_value) * 0.5]:
				if not is_instance_valid(s):
					break
				print("SIM_STRESS_STEP %s slider %.1f" % [tgt.label, v])
				s.value = v
				await get_tree().process_frame
		for o in _all(_screen, "select"):
			if not is_instance_valid(o):
				continue
			var key: int = o.get_instance_id()
			if pressed.has(key):
				continue
			pressed[key] = true
			did = true
			for i in o.item_count:
				if not is_instance_valid(o):
					break
				print("SIM_STRESS_STEP %s select %d" % [tgt.label, i])
				o.select(i)
				await get_tree().process_frame
		if not did:
			break
	if not is_instance_valid(_screen):
		_fail("%s: screen died during the control sweep" % tgt.label)
	await _drop()

## START -> PAUSE -> RESUME -> RESET, eight times, then RESET alone twice.
func _case_transport_cycles(tgt: Dictionary) -> void:
	var screen: Node = await _spawn(tgt)
	if screen == null:
		return
	for i in 8:
		print("SIM_STRESS_STEP %s transport cycle %d" % [tgt.label, i])
		if is_instance_valid(_screen) and _screen.has_method("start_lab"):
			_screen.call("start_lab")
			await _ticks(15)
		if is_instance_valid(_screen) and _screen.has_method("pause_lab"):
			_screen.call("pause_lab")
			await _ticks(3)
		if is_instance_valid(_screen) and _screen.has_method("start_lab"):
			_screen.call("start_lab")
			await _ticks(15)
		if is_instance_valid(_screen) and _screen.has_method("_on_reset"):
			_screen.call("_on_reset")
			await _ticks(3)
		if not is_instance_valid(_screen):
			_fail("%s: screen died in transport cycle %d" % [tgt.label, i])
			await _drop()
			return
	await _drop()

## Hammering one control: repeated taps of the real transport buttons must not
## double-apply state or leave a half-transition behind.
func _case_rapid_taps(tgt: Dictionary) -> void:
	var screen: Node = await _spawn(tgt)
	if screen == null:
		return
	var play_b: Button = screen.get("_play_btn") as Button
	var reset_b: Button = screen.get("_reset_btn") as Button
	var pause_b: Button = screen.get("_pause_btn") as Button
	for pair in [["play", play_b], ["reset", reset_b], ["pause", pause_b]]:
		var name: String = str(pair[0])
		var b: Button = pair[1] as Button
		if b == null or not is_instance_valid(b):
			continue
		for i in RAPID_TAPS:
			if not is_instance_valid(b) or not is_instance_valid(_screen):
				break
			if i % 4 == 0:
				print("SIM_STRESS_STEP %s rapid '%s' x%d" % [tgt.label, name, i])
			_press(b)
			await get_tree().process_frame
		if not is_instance_valid(_screen):
			_fail("%s: screen died hammering '%s'" % [tgt.label, name])
			await _drop()
			return
	if is_instance_valid(_screen) and _screen.has_method("_assert_invariants"):
		_screen.call("_assert_invariants")
	await _drop()

## Android Back: the pause overlay must open and close over a live lab, five
## times, without freeing anything.
func _case_back(tgt: Dictionary) -> void:
	var screen: Node = await _spawn(tgt)
	if screen == null:
		return
	for i in 5:
		print("SIM_STRESS_STEP %s android back %d" % [tgt.label, i])
		if not is_instance_valid(_screen) or not _screen.has_method("handle_android_back"):
			break
		_screen.call("handle_android_back")
		await _ticks(3)
		var menu: Node = _screen.get("_pause_menu")
		if is_instance_valid(menu) and menu.has_method("close"):
			menu.call("close")
		await _ticks(3)
		if not is_instance_valid(_screen):
			_fail("%s: screen died on Android Back %d" % [tgt.label, i])
			await _drop()
			return
	await _drop()

## The completion path: force the lab into COMPLETE, hammer MARK COMPLETE,
## then walk the board's REVIEW and TRY AGAIN actions. This is the moment the
## app navigates away from a simulation, so it is a prime crash suspect.
func _case_completion(tgt: Dictionary) -> void:
	var screen: Node = await _spawn(tgt)
	if screen == null:
		return
	if not screen.has_method("_reach_complete"):
		await _drop()
		return
	print("SIM_STRESS_STEP %s completion: force COMPLETE" % tgt.label)
	screen.call("_reach_complete")
	await _ticks(3)
	var complete_value: int = _lab_state_value(screen, "COMPLETE")
	if int(screen.get("state")) != complete_value:
		_fail("%s: _reach_complete did not enter COMPLETE (state=%s)"
			% [tgt.label, str(screen.get("state"))])
		await _drop()
		return
	var done_b: Button = screen.get("_complete_btn") as Button
	if done_b == null:
		# Some activity panels (the Session 3 trials and Session 5 F = ma
		# demonstration) have no MARK COMPLETE plate at all: their own answer
		# flow is what drives completion. There is nothing to hammer, but the
		# forced completion above must still leave the lab alive and clean.
		print("SIM_STRESS_STEP %s completion: no MARK COMPLETE plate, leaving"
			% tgt.label)
		await _ticks(10)
		if not is_instance_valid(_screen):
			_fail("%s: screen died after completing without a plate" % tgt.label)
		await _drop()
		return
	if not is_instance_valid(done_b) or done_b.disabled:
		_fail("%s: MARK COMPLETE not enabled at COMPLETE (disabled=%s state=%s)"
			% [tgt.label,
				str(done_b.disabled) if is_instance_valid(done_b) else "n/a",
				str(screen.get("state"))])
		await _drop()
		return
	print("SIM_STRESS_STEP %s completion: MARK COMPLETE twice" % tgt.label)
	_press(done_b)
	_press(done_b)
	if not await _await_popup(4000):
		_fail("%s: the completion board never appeared" % tgt.label)
		await _drop()
		return
	# REVIEW closes the board and keeps the learner on the finished stage.
	print("SIM_STRESS_STEP %s completion: REVIEW" % tgt.label)
	_screen.call("_review_after_completion")
	_close_popups()
	await _ticks(2)
	# Reopen it, then TRY AGAIN: a fresh run must start cleanly.
	print("SIM_STRESS_STEP %s completion: reopen + TRY AGAIN" % tgt.label)
	if is_instance_valid(done_b):
		_press(done_b)
		if await _await_popup(4000):
			if is_instance_valid(_screen):
				_screen.call("_restart_after_completion")
			await _ticks(20)
		else:
			_fail("%s: the completion board did not reopen" % tgt.label)
	_close_popups()
	if not is_instance_valid(_screen):
		_fail("%s: screen died on TRY AGAIN" % tgt.label)
	await _drop()

## Waits (wall clock) until a popup is on the Router's popup layer.
func _await_popup(timeout_ms: int) -> bool:
	var layer: Node = Router.get("_popup_layer")
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if layer != null and is_instance_valid(layer) and layer.get_child_count() > 0:
			await get_tree().process_frame
			return true
		await get_tree().process_frame
	return false

## The Router keeps the outgoing lab in the tree for the whole slide, so for a
## moment two labs share one physics world. Reproduce that overlap with the
## first lab RUNNING, then free it while the second keeps stepping.
func _case_overlap(tgt: Dictionary) -> void:
	var first: Node = await _spawn(tgt)
	if first == null:
		return
	if first.has_method("start_lab"):
		first.call("start_lab")
	await _ticks(20)
	print("SIM_STRESS_STEP %s overlap: spawn second while first runs" % tgt.label)
	var second: Node = await _spawn(tgt)
	if second == null:
		await _drop()
		return
	await _ticks(60)
	if is_instance_valid(first):
		first.queue_free()
	await _ticks(10)
	if not is_instance_valid(second):
		_fail("%s: second lab died during overlap" % tgt.label)
	if not _bodies_finite():
		_fail("%s: non-finite physics body after overlap" % tgt.label)
	await _drop()

## Open/close the same simulation repeatedly: every visit must build a clean
## instance and every exit must release it. Memory is sampled after the first
## warm-up visit and at the end: a lab that leaks per visit grows monotonically,
## while one-time resource caching plateaus.
func _case_reopen(tgt: Dictionary) -> void:
	var mem_after_warmup: float = 0.0
	for i in REOPEN_CYCLES:
		print("SIM_STRESS_STEP %s reopen %d" % [tgt.label, i])
		var screen: Node = await _spawn(tgt)
		if screen == null:
			return
		if screen.has_method("start_lab"):
			screen.call("start_lab")
		await _ticks(20)
		await _drop()
		if i == 1:
			mem_after_warmup = _mem_mb()
	var growth: float = _mem_mb() - mem_after_warmup
	if growth > 24.0:
		_fail("%s: static memory grew %.1f MB over %d re-entries"
			% [tgt.label, growth, REOPEN_CYCLES - 2])

## The real lifecycle the Router owns: enter the lab as a screen, run it, leave
## through Back, and confirm nothing from it survives on Choices; then switch
## straight to another lab mid-run.
func _case_router_lifecycle(tgt: Dictionary) -> void:
	var path: String = "%s?law=%s&session=%d" % [tgt.scene, tgt.law, tgt.session]
	# Anchor the walk at Choices, the screen a learner enters a lab from, so
	# Back has the same origin the real flow gives it.
	Router.goto(Router.choices_path(tgt.law, tgt.session), "none")
	if not await _await_router_screen("res://scenes/choices/choices.tscn", 8000):
		_fail("%s: could not reach Choices to start the lifecycle walk"
			% tgt.label)
		return
	for i in 4:
		print("SIM_STRESS_STEP %s router enter %d" % [tgt.label, i])
		Router.goto(path, "none")
		if not await _await_router_screen(tgt.scene, 8000):
			_fail("%s: Router never showed the lab (enter %d)" % [tgt.label, i])
			return
		var live: Node = Router.current_screen
		if live.has_method("start_lab"):
			live.call("start_lab")
		await _ticks(30)
		if i == 0 and live.has_method("_on_menu_settings"):
			# The pause menu's SETTINGS leaves the lab and must come BACK to
			# it, with the experiment intact, when Back is pressed.
			print("SIM_STRESS_STEP %s router settings round trip" % tgt.label)
			live.call("_on_menu_settings")
			if await _await_router_screen("res://scenes/settings/settings.tscn", 8000):
				await _ticks(3)
				await Router.go_back("none")
				if not await _await_router_screen(tgt.scene, 8000):
					_fail("%s: Back from Settings did not return to the lab"
						% tgt.label)
					return
				if is_instance_valid(live):
					_fail("%s: old lab survived the Settings round trip"
						% tgt.label)
					return
				var reopened: Node = Router.current_screen
				var menu: Node = reopened.get("_pause_menu")
				if is_instance_valid(menu) and menu.has_method("close"):
					menu.call("close")
				await _ticks(3)
			else:
				_fail("%s: pause-menu Settings never opened" % tgt.label)
				return
		await Router.go_back("none")
		if not await _await_router_screen("res://scenes/choices/choices.tscn", 8000):
			_fail("%s: Back did not return to Choices (%d)" % [tgt.label, i])
			return
		await _ticks(5)
		var strays: int = _stray_bodies()
		if strays > 0:
			_fail("%s: %d lab body/bodies survived Back (%d)"
				% [tgt.label, strays, i])
			return
	# Switch to a different laboratory while this one is RUNNING: the old
	# screen must be gone and its bodies with it.
	print("SIM_STRESS_STEP %s router switch mid-run" % tgt.label)
	Router.goto(path, "none")
	if not await _await_router_screen(tgt.scene, 8000):
		_fail("%s: could not reopen for the mid-run switch" % tgt.label)
		return
	var old: Node = Router.current_screen
	if old.has_method("start_lab"):
		old.call("start_lab")
	await _ticks(30)
	var other: String = "res://scenes/sim_first/sim_first.tscn" \
		if tgt.scene != "res://scenes/sim_first/sim_first.tscn" \
		else "res://scenes/sim_third/sim_third.tscn"
	Router.goto("%s?law=%s&session=%d" % [other, tgt.law, tgt.session], "none")
	if not await _await_router_screen(other, 8000):
		_fail("%s: the switch target never showed" % tgt.label)
		return
	await _ticks(5)
	if is_instance_valid(old):
		_fail("%s: the old lab instance survived the mid-run switch"
			% tgt.label)
	if _stray_bodies() > 0:
		_fail("%s: bodies from the old lab survived the mid-run switch"
			% tgt.label)
	await Router.go_back("none")
	await _await_router_screen("res://scenes/choices/choices.tscn", 8000)

## Rigid bodies in the tree that do not belong to the screen on show: the
## measurable form of "the lab was cleaned up".
func _stray_bodies() -> int:
	var cur: Node = Router.current_screen
	var n: int = 0
	for b in get_tree().get_nodes_in_group("sim_physics_body"):
		if not is_instance_valid(b):
			continue
		if cur == null or not is_instance_valid(cur) or not cur.is_ancestor_of(b):
			if b != cur:
				n += 1
	return n

func _await_router_screen(path: String, timeout_ms: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var s: Node = Router.current_screen
		if is_instance_valid(s) and s.scene_file_path == path:
			await get_tree().process_frame
			return true
	return false

func _mem_mb() -> float:
	return float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0

## The numeric value of a `LabState` enum member, read from the script chain so
## the harness cannot disagree with the class if the enum is ever reordered.
func _lab_state_value(screen: Node, member: String) -> int:
	var scr: Script = screen.get_script() as Script
	while scr != null:
		var cmap: Dictionary = scr.get_script_constant_map()
		if cmap.has("LabState"):
			var states: Dictionary = cmap["LabState"]
			if states.has(member):
				return int(states[member])
		scr = scr.get_base_script()
	return -1

## A lab left running: physics must stay finite for a long stretch and the
## node count must not grow without bound.
func _case_long_run(tgt: Dictionary) -> void:
	var screen: Node = await _spawn(tgt)
	if screen == null:
		return
	var nodes_before: int = _node_count(_screen)
	if screen.has_method("start_lab"):
		screen.call("start_lab")
	print("SIM_STRESS_STEP %s long run %d ticks" % [tgt.label, LONG_RUN_TICKS])
	await _ticks(LONG_RUN_TICKS)
	if not is_instance_valid(_screen):
		_fail("%s: screen died during the long run" % tgt.label)
		await _drop()
		return
	if not _bodies_finite():
		_fail("%s: non-finite physics body after the long run" % tgt.label)
	var nodes_after: int = _node_count(_screen)
	# Node churn is expected (trails, labels); unbounded GROWTH is not. A
	# long run that adds more than a few hundred nodes is a leak.
	if nodes_after - nodes_before > 300:
		_fail("%s: node count grew %d -> %d during the long run"
			% [tgt.label, nodes_before, nodes_after])
	await _drop()

# ------------------------------------------------------------------ helpers

func _bodies_finite() -> bool:
	if not is_instance_valid(_screen):
		return false
	for rb in _collect_rigid(_screen):
		if not rb.position.is_finite() or not rb.linear_velocity.is_finite():
			return false
	return true

func _collect_rigid(node: Node) -> Array[RigidBody2D]:
	var out: Array[RigidBody2D] = []
	for c in node.get_children():
		if c is RigidBody2D:
			out.append(c as RigidBody2D)
		out.append_array(_collect_rigid(c))
	return out

func _node_count(node: Node) -> int:
	var total: int = 1
	for c in node.get_children():
		total += _node_count(c)
	return total

func _fail(label: String) -> void:
	_failed += 1
	print("FAIL ", label)
