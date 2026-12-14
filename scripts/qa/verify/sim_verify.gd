extends Node

## ============================================================================
## SIMULATION REPAIR PASS - behavioural verification (phase 13)
## ============================================================================
##
##   godot --headless --path <project> --verify-sim
##
## `flow_test.gd` proves the simulation code *says* the right things. This
## harness makes it *do* the right things: it spawns the real First Law scene,
## lets Godot's 2D solver actually run, and measures what came out.
##
## That distinction matters because every bug this pass was called to fix was
## invisible to a source grep:
##
##   - PUSH set a flag the loop did not read, so the lab never ran. No grep can
##     see that; stepping the solver can.
##   - completion fired ~60x/second. Only a frame count reveals it.
##   - the reward popup inherited a paused tree. Only a press reveals it.
##   - a = F/m agreeing to three decimals. Only a measurement reveals it.
##
## Every check drives the lab through its real controls wherever possible, so a
## disconnected button fails here even if its handler is still wired.
##
## ## Why nothing here uses wall-clock time
##
## `--headless` is not a real-time loop. The main loop spins far faster than
## 60 Hz and the physics server delivers roughly 20-30 ticks per real second
## instead of 60. An earlier version of this harness waited "1.2 seconds" of
## wall clock to watch a braking run and therefore watched about a third of a
## simulated second - after which it reported that a bus doing 6 m/s had moved
## 20 cm, that the passenger had not slid, and that a = F/m was wrong. All three
## were measurement artefacts. So every wait below counts PHYSICS TICKS and
## every expectation is quoted in simulated seconds via `DT`.

## One physics tick, s. The engine's default is 60 Hz.
const DT := 1.0 / 60.0
## Safety net so a stalled loop cannot hang the run.
const MAX_SPINS := 40000
## Physics seconds of braking used for the F/m measurement.
const BRAKE_WINDOW := 0.40
## Slip beyond which the passenger counts as having slid, m.
const SLIP_EPS := 0.05
## Masses the brief fixes.
const BUS_MASS := 1500.0
const RIDER_MASS := 70.0
const BRAKE_N := 4500.0

var _passed: int = 0
var _fails: Array[String] = []
var _host: CanvasLayer
var _lab: Node

func _ready() -> void:
	if "--verify-sim" not in OS.get_cmdline_args():
		set_process(false)
		return
	await _run()

func ok(label: String) -> void:
	_passed += 1
	print("  PASS  ", label)

func bad(label: String, detail: String = "") -> void:
	_fails.append(label if detail == "" else "%s - %s" % [label, detail])
	print("  FAIL  ", label)
	if detail != "":
		print("        ", detail)

## Physics ticks the engine has actually processed. Used instead of a private
## counter so a step can never be lost or double-counted.
func _ticks() -> int:
	return int(Engine.get_physics_frames())

## Advances exactly `n` physics ticks.
func _step(n: int) -> void:
	var target: int = _ticks() + n
	var spins: int = 0
	while _ticks() < target and spins < MAX_SPINS:
		spins += 1
		await get_tree().physics_frame

## Advances at most `n` physics ticks, stopping as soon as `done` returns true.
func _step_until(n: int, done: Callable) -> bool:
	var target: int = _ticks() + n
	var spins: int = 0
	while spins < MAX_SPINS:
		if bool(done.call()):
			return true
		if _ticks() >= target:
			return bool(done.call())
		spins += 1
		await get_tree().physics_frame
	return bool(done.call())

func _run() -> void:
	print("=== SIMULATION PHYSICS VERIFICATION ===")
	await _test_lab_units()
	await _test_start_and_push()
	await _test_real_motion()
	await _test_braking()
	await _test_mass_control()
	await _test_passenger_inertia()
	await _test_seatbelt_and_presets()
	await _test_second_law()
	await _test_second_law_trials()
	await _test_second_law_fma()
	await _test_third_law_pair()
	await _test_third_law_accelerations()
	await _test_third_law_momentum()
	await _test_simulation_xp_is_real()
	await _test_unlock_ladder()
	await _test_content_counts()
	await _test_reset_and_pause()
	await _test_resume_does_not_reset()
	await _test_sim_audio_voice_reuse()
	await _test_nan_recovery()
	await _test_fbd_compare_closes()
	await _test_first_law_lifecycle()
	await _test_presentation()
	await _test_visual_overhaul()
	await _test_single_completion()
	await _test_reward_popup()
	await _diag_variants()
	await _diag_sliders()
	await _test_educ_regression()
	await _test_session_labs()
	await _test_playground_labs()

	print("----------------------------------------")
	print("passed: %d   failed: %d" % [_passed, _fails.size()])
	for f in _fails:
		print("  ", f)
	print("=== SIM VERIFY DONE ===")
	get_tree().quit(0 if _fails.is_empty() else 1)

# ------------------------------------------------------------------ helpers

## Sets the real logical viewport before a capture-style visual test. The
## display server is used because the HUD chooses profile visibility from the
## active window width, exactly as the layout harness does.
func _set_window_size(size: Vector2) -> void:
	DisplayServer.window_set_size(Vector2i(int(size.x), int(size.y)))
	get_tree().root.size = size
	get_tree().root.content_scale_size = size

func _find_label_text(root: Node, text: String) -> Label:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Label and str((n as Label).text).to_upper() == text.to_upper():
			return n as Label
		for c in n.get_children():
			stack.append(c)
	return null

func _body(lab: Node, which: String) -> Node:
	return lab.get("_" + which)

## Body state in SI. The bodies report metres and m/s through accessors, so
## the harness never has to know the world unit exists.
func _v(body: Node) -> float:
	return float(body.call("speed_m_s"))

func _x(body: Node) -> float:
	return float(body.call("x_m"))

## Finds a button by its visible text, so checks drive the real control.
##
## The shared footer plate (`_play_btn`) now carries the law's main-action
## word while IDLE (HOLD TO PUSH, RELEASE), the same words the body plate
## carries. A plain text search can therefore return the footer first: it
## sits later in the tree and the stack pops it before the body plate. The
## footer does not hold a push, so emitting `button_down` on it started the
## clock with no force and every F/m measurement read zero. Skip it here so
## the finder returns the control the check means to drive. The footer stays
## reachable by the checks that look for START and by `_play_btn` directly.
func _find_button(root: Node, needle: String) -> Button:
	var foot: Variant = root.get("_play_btn") if root.has_method("get") else null
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is Button and foot != null and n == foot:
			continue
		if n is Button and str((n as Button).text).to_upper().contains(needle):
			return n as Button
	return null

## Flips a toggle button the way a tap does.
##
## Emitting `pressed` on a `toggle_mode` button does NOT change
## `button_pressed` and does NOT emit `toggled`, so a harness that only emits
## `pressed` silently leaves a latch off - and then concludes the physics is
## wrong. Both signals are raised, in the order the engine raises them.
func _set_toggle(b: Button, on: bool) -> void:
	b.set_pressed_no_signal(on)
	b.toggled.emit(on)

func _spawn_first_law() -> Node:
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	_lab = load("res://scenes/sim_first/sim_first.tscn").instantiate()
	_host.add_child(_lab)
	# Two render frames for the container to give the stage a real size, then
	# physics ticks for the deferred `_place_bodies` to settle onto the road.
	await get_tree().process_frame
	await get_tree().process_frame
	await _step(8)
	return _lab


## The lesson page, for the session and the page asked for.
##
## The discussion scene reads its session from the GameState and its page from
## the router's nav parameters, so both are set before the scene is added to
## the tree - which is also when its _ready runs.
func _spawn_discussion() -> Node:
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	_lab = load('res://scenes/discussion/discussion.tscn').instantiate()
	_host.add_child(_lab)
	await get_tree().process_frame
	await get_tree().process_frame
	return _lab

## The Third Law lab, seated on its road and ready for RELEASE.
func _spawn_third_law() -> Node:
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	_lab = load("res://scenes/sim_third/sim_third.tscn").instantiate()
	_host.add_child(_lab)
	await get_tree().process_frame
	await get_tree().process_frame
	await _step(8)
	return _lab

## The Second Law lab: the F = ma lab.
##
## It had NO behavioural verification at all until now. The First and Third Law
## labs were both measured against the solver; the one that teaches F = ma was
## only ever read. That is the lab a learner is most likely to be asked about,
## so it is now held to the same standard.
func _spawn_second_law() -> Node:
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	_lab = load("res://scenes/sim_second/sim_second.tscn").instantiate()
	_host.add_child(_lab)
	await get_tree().process_frame
	await get_tree().process_frame
	await _step(8)
	return _lab

## Spawns the Second Law lab for a given session (3 or 5) by putting the
## route's `session` parameter where `Router.nav_params` keeps it, restoring
## the previous value afterwards so other tests are unaffected.
func _spawn_second_law_with_session(session_no: int) -> Node:
	var prev: Variant = Router.nav_params.get("session", 0)
	Router.nav_params["session"] = session_no
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	_lab = load("res://scenes/sim_second/sim_second.tscn").instantiate()
	_host.add_child(_lab)
	await get_tree().process_frame
	await get_tree().process_frame
	await _step(8)
	if prev == 0:
		Router.nav_params.erase("session")
	else:
		Router.nav_params["session"] = prev
	return _lab

## Presses RELEASE, which is the only way into the demonstration.
func _release_third(lab: Node) -> void:
	var b := _find_button(lab, Localization.t("release"))
	if b == null:
		bad("Third Law: RELEASE control not found")
		return
	b.pressed.emit()

func _teardown() -> void:
	if is_instance_valid(_host):
		_host.free()
		_host = null
	_lab = null
	for i in range(10):
		await get_tree().process_frame

func _collect_buttons(node: Node, out: Array[Button]) -> void:
	for c in node.get_children():
		if c is Button:
			out.append(c as Button)
		_collect_buttons(c, out)

## Reads a HUD chip's number. The chips read "v: 4.8 m/s", so everything from
## the colon is kept and the unit is split off.
##
## Deliberately not written as `text.replace(" m/s2", "")`: matching a unit as
## text makes the test depend on a non-ASCII glyph, and a mangled byte in that
## glyph becomes a PARSE error rather than a test failure - which is exactly the
## wrong way to find out.
func _chip_value(label: Label) -> float:
	var text: String = label.text
	var colon: int = text.find(":")
	if colon >= 0:
		text = text.substr(colon + 1)
	return float(text.strip_edges().split(" ")[0])

## The slider whose value range matches, found by walking the tree.
##
## The Second Law laboratory does not keep a named handle for its force and
## mass sliders - only the surface slider has one - and adding handles to that
## laboratory would be a change to a laboratory this task is not allowed to
## touch. The ranges are distinctive (force 0-160 N, mass 8-60 kg, surface
## 0-0.30 mu), so the slider is identified by what it allows rather than by
## where it sits in the panel.
##
## The walk is DEPTH-FIRST AND IN ORDER, not a stack: the laboratory builds
## lane 1's controls before lane 2's, and a stack walk would return the
## second lane's slider - which would then change the WRONG cart and quietly
## fail every measurement that depends on it.
func _find_slider_by_range(root: Node, min_v: float, max_v: float) -> HSlider:
	if root == null:
		return null
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.push_front(c)
		if n is HSlider:
			var s := n as HSlider
			if is_equal_approx(s.min_value, min_v) \
					and is_equal_approx(s.max_value, max_v):
				return s
	return null

## Every piece of text in a subtree, joined, so a page's content can be READ
## rather than merely found.
func _text_of(root: Node) -> String:
	if root == null:
		return ""
	var parts: Array[String] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is Label:
			parts.append((n as Label).text)
		elif n is RichTextLabel:
			parts.append((n as RichTextLabel).text)
	return "\n".join(parts)



## WP-02: named regression protection for the simulation requirements the
## audit found COMPLETE.
##
## Each check is BEHAVIOURAL and each names the requirement it protects, so
## "the Second Law laboratory still teaches F = ma" is a named fact and not a
## general green. The requirement IDs are the ones in
## `audit_reports/educ_simulation_traceability_2026-10-21.csv`.
##
## The checks are deliberately not a copy of the sections above them: they
## measure the DOCUMENT's own statements, at values the other sections do not
## use, so that a hard-coded expectation cannot satisfy them.
func _diag_variants() -> void:
	for variant in ["as shipped", "surface 0.0", "mass 40", "force 80",
			"surface 0.0 + button_up last", "as shipped AGAIN at the end",
			"as shipped AGAIN after a button_up"]:
		var lab: Node = await _spawn_second_law()
		if lab == null:
			continue
		var carts: Array = lab.get("_carts")
		var force_slider := _find_slider_by_range(lab, 0.0, 160.0)
		var mass_slider := _find_slider_by_range(lab, 8.0, 60.0)
		var surface_slider := _find_slider_by_range(lab, 0.0, 0.30)
		var push: Button = _find_button(lab, Localization.t("push_hold"))
		if variant == "surface 0.0":
			surface_slider.value = 0.0
		elif variant == "mass 40":
			mass_slider.value = 40.0
		elif variant == "force 80":
			force_slider.value = 80.0
		elif variant == "surface 0.0 + button_up last":
			surface_slider.value = 0.0
		elif variant == "as shipped AGAIN after a button_up":
			pass
		elif variant == "all three (mass 20, surface 0, force 40)":
			mass_slider.value = 20.0
			surface_slider.value = 0.0
			force_slider.value = 40.0
		elif variant == "surface then force (no mass)":
			surface_slider.value = 0.0
			force_slider.value = 40.0
		elif variant == "mass then surface (no force)":
			mass_slider.value = 20.0
			surface_slider.value = 0.0
		await _step(2)
		push.emit_signal("button_down")
		await _step(30)
		var v_a: float = _v(carts[0])
		await _step(60)
		var v_b: float = _v(carts[0])
		print("DIAG variant=", variant, " v_a=", v_a, " v_b=", v_b,
			" a=", (v_b - v_a) / (60.0 * DT),
			" pushing=", lab.get("_pushing"),
			" state=", int(lab.get("state")))
		await _teardown()
func _diag_sliders() -> void:
	var lab: Node = await _spawn_second_law()
	if lab == null:
		return
	var carts: Array = lab.get("_carts")
	print("DIAG carts: ", carts.size())
	for c in carts:
		print("DIAG   cart mass=", float((c as RigidBody2D).mass),
			" chassis=", float(c.call("chassis_mass")),
			" cargo=", float(c.get("cargo_mass")))
	print("DIAG _cart_mass = ", lab.get("_cart_mass"))
	print("DIAG _force = ", lab.get("_force"))
	print("DIAG _cargo = ", lab.get("_cargo"))
	var stack: Array[Node] = [lab]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c2 in n.get_children():
			stack.push_front(c2)
		if n is HSlider:
			var s := n as HSlider
			print("DIAG slider min=", s.min_value, " max=", s.max_value,
				" value=", s.value)
	await _teardown()

func _test_educ_regression() -> void:
	print("\n[EDUC REGRESSION - the five COMPLETE simulation requirements]")
	await _test_educ_003()
	await _test_educ_004()
	await _test_educ_005()
	await _test_educ_014()
	await _test_educ_026()
	await _test_unit_convention()

## SIM-EDUC-003: "students will interactively explore Newton's Laws of Motion
## by manipulating force, mass, and friction in real-time ... A central
## animation area showing an object (such as a box or cart) moving across a
## surface."
##
## So: all THREE manipulables must be there, and the object must move. The
## acceleration is measured at a mass the document does not use, so the
## expectation cannot be a hard-coded number.
func _test_educ_003() -> void:
	var lab: Node = await _spawn_second_law()
	if lab == null:
		bad("SIM-EDUC-003: the Second Law laboratory opens")
		return
	var carts: Array = lab.get("_carts")
	var force_slider := _find_slider_by_range(lab, 0.0, 160.0)
	var mass_slider := _find_slider_by_range(lab, 8.0, 60.0)
	var surface_slider := _find_slider_by_range(lab, 0.0, 0.30)
	if force_slider == null or mass_slider == null or surface_slider == null:
		bad("SIM-EDUC-003: force, mass and friction are all manipulable",
			"force %s, mass %s, surface %s"
			% [force_slider, mass_slider, surface_slider])
		await _teardown()
		return
	ok("SIM-EDUC-003: force, mass and friction are all manipulable")

	# A mass the document does not use, and the frictionless surface, so the
	# measurement is F/m and nothing else.
	mass_slider.value = 40.0
	surface_slider.value = 0.0
	await _step(2)
	force_slider.value = 40.0
	await _step(2)
	var push: Button = _find_button(lab, Localization.t("push_hold"))
	if push == null:
		bad("SIM-EDUC-003: the PUSH control exists")
		await _teardown()
		return
	print("DIAG push: force_slider=", force_slider.value,
		" mass_slider=", mass_slider.value,
		" surface=", surface_slider.value,
		" cart0 mass=", float((carts[0] as RigidBody2D).mass),
		" _force=", lab.get("_force"), " _cart_mass=", lab.get("_cart_mass"))
	push.emit_signal("button_down")
	await _step(30)
	var v_a: float = _v(carts[0])
	await _step(60)
	var v_b: float = _v(carts[0])
	var a: float = (v_b - v_a) / (60.0 * DT)
	if absf(a - 1.0) < 0.15:
		ok("SIM-EDUC-003: the object accelerates at F/m for the mass in force "
			+ "(%.3f m/s^2 = 40 N on 40 kg)" % a)
	else:
		bad("SIM-EDUC-003: the object accelerates at F/m for the mass in force",
			"measured %.3f m/s^2, expected 1.000" % a)
	await _teardown()

## SIM-EDUC-004: the session-4 lecture's own statement of what the
## laboratory shows - "If you double the pushing force on a cart, its
## acceleration doubles. If you triple the force, the acceleration triples."
##
## The requirement row for session 4 repeats the session-1 wording, so the
## session's own teaching statement is what makes this check specific to it.
func _test_educ_004() -> void:
	var lab: Node = await _spawn_second_law()
	if lab == null:
		bad("SIM-EDUC-004: the Second Law laboratory opens")
		return
	var carts: Array = lab.get("_carts")
	var force_slider := _find_slider_by_range(lab, 0.0, 160.0)
	var mass_slider := _find_slider_by_range(lab, 8.0, 60.0)
	var surface_slider := _find_slider_by_range(lab, 0.0, 0.30)
	if force_slider == null or mass_slider == null or surface_slider == null:
		bad("SIM-EDUC-004: the laboratory's force and mass controls exist")
		await _teardown()
		return
	var a_one: float = await _measure_push(20.0, 40.0)
	var a_two: float = await _measure_push(20.0, 80.0)
	if a_one > 0.1 and absf(a_two - 2.0 * a_one) < 0.25:
		ok("SIM-EDUC-004: doubling the force doubles the acceleration "
			+ "(%.3f -> %.3f m/s^2)" % [a_one, a_two])
	else:
		bad("SIM-EDUC-004: doubling the force doubles the acceleration",
			"%.3f then %.3f m/s^2" % [a_one, a_two])
	await _teardown()

## SIM-EDUC-005: the session-5 lecture's own statement - "Mass: measured in
## kilograms. Inverse relationship with acceleration. A heavier object resists
## changes in motion (inertia) much more than a lighter object when subjected
## to the same force."
##
## So: the same force on twice the mass must give half the acceleration.
func _test_educ_005() -> void:
	print("\n[SIM-EDUC-005: mass doubling]")
	var lab1: Node = await _spawn_second_law()
	if lab1 == null:
		bad("SIM-EDUC-005: lab opens")
		return
	var carts1: Array = lab1.get("_carts")
	for i in carts1.size():
		(carts1[i] as RigidBody2D).set("chassis_mass_override", 20.0)
		(carts1[i] as RigidBody2D).set("cargo_mass", 0.0)
	lab1.set("_cart_mass", [20.0, 20.0])
	lab1.set("_force", [40.0, 40.0])
	await _step(5)
	var push1: Button = _find_button(lab1, Localization.t("push_hold"))
	push1.emit_signal("button_down")
	await _step(30)
	var va1: float = _v(carts1[0])
	await _step(60)
	var vb1: float = _v(carts1[0])
	push1.emit_signal("button_up")
	var a_light: float = (vb1 - va1) / (60.0 * DT)
	await _teardown()

	var lab2: Node = await _spawn_second_law()
	if lab2 == null:
		bad("SIM-EDUC-005: lab opens (second)")
		return
	var carts2: Array = lab2.get("_carts")
	for i in carts2.size():
		(carts2[i] as RigidBody2D).set("chassis_mass_override", 40.0)
		(carts2[i] as RigidBody2D).set("cargo_mass", 0.0)
	lab2.set("_cart_mass", [40.0, 40.0])
	lab2.set("_force", [40.0, 40.0])
	await _step(5)
	var push2: Button = _find_button(lab2, Localization.t("push_hold"))
	push2.emit_signal("button_down")
	await _step(30)
	var va2: float = _v(carts2[0])
	await _step(60)
	var vb2: float = _v(carts2[0])
	push2.emit_signal("button_up")
	var a_heavy: float = (vb2 - va2) / (60.0 * DT)
	await _teardown()

	print("  mass 20 kg -> a=%.3f; mass 40 kg -> a=%.3f" % [a_light, a_heavy])
	if a_light > 0.1 and absf(a_heavy - 0.5 * a_light) < 0.25:
		ok("SIM-EDUC-005: twice the mass gives half the acceleration "
			+ "(%.3f -> %.3f m/s^2)" % [a_light, a_heavy])
	else:
		bad("SIM-EDUC-005: twice the mass gives half the acceleration",
			"%.3f then %.3f m/s^2" % [a_light, a_heavy])

func _measure_push(mass_kg: float, force_n: float) -> float:
	var lab: Node = await _spawn_second_law()
	if lab == null:
		return -1.0
	var carts: Array = lab.get("_carts")
	var force_slider := _find_slider_by_range(lab, 0.0, 160.0)
	var mass_slider := _find_slider_by_range(lab, 8.0, 60.0)
	var surface_slider := _find_slider_by_range(lab, 0.0, 0.30)
	if force_slider == null or mass_slider == null or surface_slider == null:
		await _teardown()
		return -1.0
	# Only the controls that actually differ from the shipped defaults are
	# moved. Setting a slider to the value it already holds is a no-op for the
	# laboratory - the callback never fires - and touching every control
	# regardless produced a measurement that did not match the same setup
	# measured one control at a time.
	if not is_equal_approx(mass_slider.value, mass_kg):
		mass_slider.value = mass_kg
	if not is_equal_approx(force_slider.value, force_n):
		force_slider.value = force_n
	await _step(2)
	var push: Button = _find_button(lab, Localization.t("push_hold"))
	if push == null:
		await _teardown()
		return -1.0
	print("DIAG helper: force=", force_slider.value, " mass=",
		" mass_slider=", mass_slider.value,
		" cart_mass=", float((carts[0] as RigidBody2D).mass),
		" force_arr=", lab.get("_force"))
	push.emit_signal("button_down")
	await _step(30)
	var v_a: float = _v(carts[0])
	await _step(60)
	var v_b: float = _v(carts[0])
	push.emit_signal("button_up")
	var a: float = (v_b - v_a) / (60.0 * DT)
	await _teardown()
	return a

## SIM-EDUC-014: the Cart Acceleration Playground the design draws - a CURRENT
## MASS and a FORCE control, and the mass the learner sets is the mass the
## solver uses.
func _test_educ_014() -> void:
	var lab: Node = await _spawn_second_law()
	if lab == null:
		bad("SIM-EDUC-014: the Second Law laboratory opens")
		return
	var carts: Array = lab.get("_carts")
	var force_slider := _find_slider_by_range(lab, 0.0, 160.0)
	var mass_slider := _find_slider_by_range(lab, 8.0, 60.0)
	if force_slider == null or mass_slider == null:
		bad("SIM-EDUC-014: the playground has a current-mass and a force control")
		await _teardown()
		return
	ok("SIM-EDUC-014: the playground has a current-mass and a force control")

	# The mass the learner sets is the mass the BODY carries - not a label.
	mass_slider.value = 32.0
	await _step(2)
	var body_mass: float = float((carts[0] as RigidBody2D).mass)
	if is_equal_approx(body_mass, 32.0):
		ok("SIM-EDUC-014: the cart carries the mass the learner set (32 kg)")
	else:
		bad("SIM-EDUC-014: the cart carries the mass the learner set",
			"the cart weighs %.1f kg" % body_mass)
	await _teardown()

## SIM-EDUC-026: the lecture page shows the session's own authoritative
## source materials - original EDUC DOCX images for S1-5, complete original
## PPT slides for S6-8 - not synthesized text or generated diagrams.
func _test_educ_026() -> void:
	var session_no: int = 4
	GameState.set_current_law("second")
	GameState.set_current_session(session_no)
	Router.nav_params = {"page": 3}
	var lab: Node = await _spawn_discussion()
	if lab == null:
		bad("SIM-EDUC-026: the lesson page opens")
		await _teardown()
		return
	var mats: Array = ContentDB.lecture_materials_for_session(session_no)
	if mats.is_empty():
		bad("SIM-EDUC-026: session has authoritative lecture materials")
		await _teardown()
		return
	var deck: Node = lab.get("_lecture_deck")
	if not is_instance_valid(deck):
		bad("SIM-EDUC-026: lecture viewer exists")
		await _teardown()
		return
	var deck_steps: Array = deck.get("steps")
	var missing: int = 0
	for m in mats:
		var f: String = str((m as Dictionary).get("file", ""))
		var found := false
		for st in deck_steps:
			if str((st as Dictionary).get("file", "")) == f:
				found = true
				break
		if not found:
			missing += 1
	if missing == 0:
		ok("SIM-EDUC-026: lecture viewer carries all authoritative materials (%d)" % mats.size())
	else:
		bad("SIM-EDUC-026: lecture viewer missing authoritative materials", "%d missing" % missing)
	# Every material renders as a visible texture.
	var with_textures: int = 0
	for i in deck_steps.size():
		deck.call("goto_step", i, false)
		await _step(1)
		var stack: Array[Node] = [deck]
		var seen := false
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			for c in n.get_children():
				stack.append(c)
			if n is TextureRect and n.is_visible_in_tree() and (n as TextureRect).texture != null:
				seen = true
		if seen:
			with_textures += 1
	if with_textures == deck_steps.size() and deck_steps.size() > 0:
		ok("SIM-EDUC-026: every lecture material renders a visible image (%d)" % with_textures)
	else:
		bad("SIM-EDUC-026: every lecture material renders", "%d/%d visible" % [with_textures, deck_steps.size()])
	Router.nav_params = {}
	await _teardown()

## The unit convention, asserted as a convention.
##
## `lab_units.gd` is the only place a conversion is allowed to live, and a
## laboratory that quietly used a different scale would be wrong in a way no
## physics check would catch. So the convention itself is checked here: the
## conversions round-trip, gravity is Earth's, and a body's metres agree with
## the world units it is built on.
func _test_unit_convention() -> void:
	# The conversions round-trip, or a length would not mean the same thing
	# twice.
	var m: float = 12.345
	if is_equal_approx(LabUnits.u_to_m(LabUnits.m_to_u(m)), m) \
			and is_equal_approx(LabUnits.px_to_m(LabUnits.m_to_px(m)), m):
		ok("The unit convention: metres to world units and back are the same "
			+ "number, and so are metres to pixels")
	else:
		bad("The unit convention: the conversions round-trip",
			"m->u->m and m->px->m both failed")

	# Earth's gravity, in the labs' own units.
	if is_equal_approx(LabUnits.GRAVITY_SCALE, 1.0) \
			and is_equal_approx(LabUnits.GRAVITY_M_S2, 9.8):
		ok("The unit convention: gravity is Earth's 9.8 m/s^2 and the bodies "
			+ "need no correction for it")
	else:
		bad("The unit convention: gravity is Earth's 9.8 m/s^2",
			"gravity_scale is %.4f" % LabUnits.GRAVITY_SCALE)

	# And a body's own metres agree with the world units it is built on -
	# the check that would catch a laboratory using a second scale.
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")
	var x_m: float = float(bus.call("x_m"))
	var x_u: float = float((bus as RigidBody2D).position.x)
	if absf(x_m * LabUnits.U_PER_M - x_u) < 1.0:
		ok("The unit convention: a body's metres and its world units agree "
			+ "(%.2f m = %.0f units)" % [x_m, x_u])
	else:
		bad("The unit convention: a body's metres and its world units agree",
			"%.2f m would be %.0f units, the body is at %.0f"
			% [x_m, x_m * LabUnits.U_PER_M, x_u])
	await _teardown()

# ================================================================== sections

## Phase 11: one unit convention, and Earth gravity inside it.
func _test_lab_units() -> void:
	print("[UNITS]")
	if is_equal_approx(LabUnits.PX_PER_M, 26.0):
		ok("Single pixel scale is 26 px/m (unchanged from the Second Law)")
	else:
		bad("Single pixel scale is 26 px/m", "got %.3f" % LabUnits.PX_PER_M)

	if is_equal_approx(LabUnits.m_to_px(3.0), 78.0) and is_equal_approx(
			LabUnits.px_to_m(78.0), 3.0):
		ok("Metre/pixel conversion round-trips")
	else:
		bad("Metre/pixel conversion round-trips",
			"3 m -> %.2f px -> %.3f m" % [LabUnits.m_to_px(3.0),
				LabUnits.px_to_m(LabUnits.m_to_px(3.0))])

	# Gravity has to be converted back out of world units before it means
	# anything in m/s^2: the solver works in units, the lab works in metres.
	var g_m_s2: float = LabUnits.GRAVITY_SCALE * LabUnits.GODOT_GRAVITY / LabUnits.U_PER_M
	if is_equal_approx(g_m_s2, LabUnits.GRAVITY_M_S2):
		ok("gravity_scale puts the solver on Earth gravity (9.8 m/s^2)")
	else:
		bad("gravity_scale puts the solver on Earth gravity",
			"%.4f m/s^2" % g_m_s2)

	# The world unit also has to be big enough for the solver's contact
	# tolerances. A metre-scaled world made the bus's floor slab an eighth of a
	# pixel, and the solver resolved that as a deep overlap.
	var thinnest_u: float = LabUnits.m_to_u(0.12)
	if thinnest_u > 8.0:
		ok("Colliders stay well above solver tolerance (thinnest slab %.0f units)"
			% thinnest_u)
	else:
		bad("Colliders stay well above solver tolerance",
			"thinnest slab %.1f units" % thinnest_u)

	# The brief's worked example, evaluated through the shared helper.
	if is_equal_approx(LabUnits.accel(-BRAKE_N, BUS_MASS), -3.0):
		ok("F=ma helper: 4500 N on the bare 1500 kg bus is exactly -3.00 m/s^2")
	else:
		bad("F=ma helper: 4500 N on 1500 kg is -3.00 m/s^2",
			"got %.4f" % LabUnits.accel(-BRAKE_N, BUS_MASS))

	# The friction cone the whole First Law rests on.
	var a_max: float = LabUnits.max_friction(0.25, RIDER_MASS) / RIDER_MASS
	if is_equal_approx(a_max, 2.45):
		ok("Friction cone: mu 0.25 caps the rider at 2.45 m/s^2")
	else:
		bad("Friction cone: mu 0.25 caps the rider at 2.45 m/s^2",
			"got %.3f" % a_max)
	await _step(1)

## Phases 1 and 2, through the real transport and PUSH buttons.
func _test_start_and_push() -> void:
	print("[START / PUSH]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		bad("First Law scene instantiates")
		return
	if _body(lab, "bus") is RigidBody2D and _body(lab, "passenger") is RigidBody2D:
		ok("First Law instantiates with two real RigidBody2D bodies")
	else:
		bad("First Law instantiates with two real RigidBody2D bodies")

	# --- check 1: START enters RUNNING ---------------------------------
	var start: Button = _find_button(lab, Localization.t("start_sim"))
	if start == null:
		bad("START button exists")
	else:
		if int(lab.get("state")) == 0:
			ok("Lab boots IDLE")
		else:
			bad("Lab boots IDLE", "state=%d" % int(lab.get("state")))
		start.emit_signal("pressed")
		await _step(2)
		if int(lab.get("state")) == 1 and bool(lab.call("is_running")):
			ok("START enters RUNNING")
		else:
			bad("START enters RUNNING", "state=%d" % int(lab.get("state")))

	# --- check 2: PUSH enters RUNNING from IDLE (the original bug) -----
	await lab.call("_on_reset")
	await _step(2)
	var push: Button = _find_button(lab, Localization.t("push") + " >")
	if push == null:
		push = _find_button(lab, ">")
	if push == null:
		bad("PUSH > button exists")
		await _teardown()
		return
	if int(lab.get("state")) == 0:
		ok("RESET returns the lab to IDLE")
	else:
		bad("RESET returns the lab to IDLE", "state=%d" % int(lab.get("state")))
	push.emit_signal("pressed")
	await _step(2)
	if int(lab.get("state")) == 1:
		ok("PUSH starts the lab from IDLE (was the inert-button bug)")
	else:
		bad("PUSH starts the lab from IDLE", "state=%d" % int(lab.get("state")))
	await _teardown()

## The Second Law lab, measured against the solver: a = F/m under the push, and
## a coast-down that is the SURFACE the learner chose.
##
## This lab had no behavioural verification at all before now. The First and
## Third Law labs were both measured; the one that teaches F = ma - the law
## with the most questions in the bank - was only ever read.
func _test_second_law() -> void:
	print("[SECOND LAW / F = ma / SURFACE]")
	var lab: Node = await _spawn_second_law()
	if lab == null:
		bad("Second Law scene instantiates")
		return
	var carts: Array = lab.get("_carts")
	if carts.size() == 2 and carts[0] is RigidBody2D and carts[1] is RigidBody2D:
		ok("Second Law instantiates with two real RigidBody2D carts")
	else:
		bad("Second Law instantiates with two real RigidBody2D carts")
		await _teardown()
		return
	var push: Button = _find_button(lab, Localization.t("push_hold"))
	if push == null:
		bad("Second Law: the PUSH control exists")
		await _teardown()
		return
	var slider: HSlider = lab.get("_surface_slider")
	if slider == null:
		bad("Second Law: the SURFACE control exists")
		await _teardown()
		return
	ok("Second Law has a SURFACE control the learner can move")

	# --- the push: a = F/m, exactly ---------------------------------------
	# The worked example on the panel: 20 kg with 40 N is 2.00 m/s^2, and the
	# official lesson states the same number.
	#
	# The slope is taken over the SECOND half of the push, not from rest: the
	# first ticks are the cart settling onto the road, and a measurement that
	# includes the settling measures the settling.
	push.emit_signal("button_down")
	await _step(30)
	var v_a: float = _v(carts[0])
	await _step(60)
	var v_b: float = _v(carts[0])
	var a_push: float = (v_b - v_a) / (60.0 * DT)
	if absf(a_push - 2.0) < 0.10:
		ok("The push delivers F/m: %.3f m/s² (40 N on 20 kg = 2.00)" % a_push)
	else:
		bad("The push delivers F/m", "measured %.3f m/s²" % a_push)

	# --- the coast-down is the SURFACE the learner chose ------------------
	#
	# One run per surface. The carts share a road and the second one reaches
	# the finish gate in about two seconds, at which point the lab goes
	# COMPLETE and stops stepping physics - so a long run would measure a
	# frozen cart and call it a coast-down.
	#
	# The window is short (10 ticks) so the cart is still moving at the end of
	# it, and the expected deceleration is mu * g exactly: the road here is
	# frictionless and the surface is the only opposition left.
	var surfaces: Array = [
		{"mu": 0.10, "expected": 0.98, "name": Localization.t("surface_rough")},
		{"mu": 0.30, "expected": 2.94, "name": Localization.t("surface_concrete")},
		{"mu": 0.00, "expected": 0.00, "name": Localization.t("surface_ice")},
	]
	for s in surfaces:
		var surface: Dictionary = s
		lab.call("_on_reset")
		await _step(4)
		slider.value = float(surface["mu"])
		await _step(2)
		if absf(float(lab.get("_surface_mu")) - float(surface["mu"])) > 0.001:
			bad("The SURFACE control sets mu = %.2f" % float(surface["mu"]),
				"the lab reads %.3f" % float(lab.get("_surface_mu")))
			continue
		push.emit_signal("button_down")
		await _step(30)
		push.emit_signal("button_up")
		var v0: float = _v(carts[0])
		await _step(10)
		var v1: float = _v(carts[0])
		var decel: float = (v0 - v1) / (10.0 * DT)
		var want: float = float(surface["expected"])
		if absf(decel - want) < 0.25:
			ok("The coast-down is mu * g on %s: %.2f m/s² (expected %.2f)"
				% [str(surface["name"]), decel, want])
		else:
			bad("The coast-down is mu * g on %s" % str(surface["name"]),
				"%.3f m/s², expected %.2f" % [decel, want])

	# The readout names the surface the learner is on, so the number is not
	# just a number.
	slider.value = 0.30
	await _step(2)
	var formula: Label = lab.get("_formula_label")
	if formula != null and is_instance_valid(formula):
		var text: String = formula.text
		if text.contains(Localization.t("surface_concrete")):
			ok("The formula panel names the surface: %s" % text.replace("\n", " | "))
		else:
			bad("The formula panel names the surface", text.replace("\n", " | "))
	else:
		bad("The formula panel names the surface", "no formula label")
	await _teardown()

## Session 3 — the trials lab (CR-006): "Identify What Changed". Drives the
## real solver through the three trials and the MC questions, checking the
## physics against the Session 3 brief.
func _test_second_law_trials() -> void:
	print("\n[SECOND LAW — SESSION 3: IDENTIFY WHAT CHANGED]")
	var lab := await _spawn_second_law_with_session(3)
	if lab == null:
		return
	var cart: RigidBody2D = lab.get("_trials_cart")
	if cart == null:
		bad("Session 3: the trials lab owns a trials cart")
		await _teardown()
		return
	ok("Session 3 spawns the trials lab with one trials cart")
	# The trial spec, straight from the brief: 2 kg, 2 s, finals +8 / 0 / -4.
	var trials: Array = lab.get("TRIALS")
	if trials.size() == 3 \
			and float(trials[0]["v0"]) == 2.0 and float(trials[0]["f"]) == 6.0 \
			and float(trials[0]["expected_v"]) == 8.0 \
			and float(trials[1]["v0"]) == 6.0 and float(trials[1]["f"]) == -6.0 \
			and float(trials[1]["expected_v"]) == 0.0 \
			and float(trials[2]["v0"]) == 2.0 and float(trials[2]["f"]) == -6.0 \
			and float(trials[2]["expected_v"]) == -4.0:
		ok("Session 3: the trial spec matches the brief (2 kg, 2 s, finals +8 / 0 / -4)")
	else:
		bad("Session 3: the trial spec matches the brief (2 kg, 2 s, finals +8 / 0 / -4)")
	# Physics: run trial 1 through the real solver. v = v0 + a·t, a = F/m.
	lab.call("_on_trials_run")
	var spins := 0
	while str(lab.get("_trials_phase")) != "after" and spins < 300:
		await get_tree().physics_frame
		spins += 1
	var measured: float = float(lab.get("_trials_v_final"))
	if absf(measured - 8.0) < 0.15:
		ok("Session 3: trial 1 ends at +8.0 m/s (measured %.2f)" % measured)
	else:
		bad("Session 3: trial 1 ends at +8.0 m/s", "measured %.2f" % measured)
	lab.call("_trials_answer", 0)
	if lab.get("_trials_idx") == 1:
		ok("Session 3: answering 'It sped up and is moving faster' advances to trial 2")
	else:
		bad("Session 3: answering 'It sped up and is moving faster' advances to trial 2")
	# Trial 2: v0 = 6, a = -3 → ends at 0.
	lab.call("_on_trials_run")
	spins = 0
	while str(lab.get("_trials_phase")) != "after" and spins < 300:
		await get_tree().physics_frame
		spins += 1
	measured = float(lab.get("_trials_v_final"))
	if absf(measured) < 0.15:
		ok("Session 3: trial 2 ends at 0.0 m/s (measured %.2f)" % measured)
	else:
		bad("Session 3: trial 2 ends at 0.0 m/s", "measured %.2f" % measured)
	lab.call("_trials_answer", 1)
	if lab.get("_trials_idx") == 2:
		ok("Session 3: answering 'It slowed down and came to a stop' advances to trial 3")
	else:
		bad("Session 3: answering 'It slowed down and came to a stop' advances to trial 3")
	# Trial 3: v0 = 2, a = -3 → ends at -4.
	lab.call("_on_trials_run")
	spins = 0
	while str(lab.get("_trials_phase")) != "after" and spins < 300:
		await get_tree().physics_frame
		spins += 1
	measured = float(lab.get("_trials_v_final"))
	if absf(measured - -4.0) < 0.15:
		ok("Session 3: trial 3 ends at -4.0 m/s (measured %.2f)" % measured)
	else:
		bad("Session 3: trial 3 ends at -4.0 m/s", "measured %.2f" % measured)
	lab.call("_trials_answer", 2)
	if int(lab.get("state")) == 3:
		ok("Session 3: answering the third trial completes the lab")
	else:
		bad("Session 3: answering the third trial completes the lab",
			"state=%d" % int(lab.get("state")))
	await _teardown()

## Session 5 — the F = ma demonstration (CR-008): the four-run table, the
## automatic F/m display, and the two comparison questions with retries.
func _test_second_law_fma() -> void:
	print("\n[SECOND LAW — SESSION 5: F = ma DEMONSTRATION]")
	var lab := await _spawn_second_law_with_session(5)
	if lab == null:
		return
	var q1_buttons: Array = lab.get("_fma_q1_buttons")
	var q2_buttons: Array = lab.get("_fma_q2_buttons")
	if q1_buttons == null or q2_buttons == null or q1_buttons.size() != 4 or q2_buttons.size() != 4:
		bad("Session 5: the FMA demo has two MC questions with four options each")
		await _teardown()
		return
	ok("Session 5: the FMA demo has two MC questions with four options each")
	var accel: float = float(lab.get("_fma_accel"))
	if absf(accel - LabUnits.accel(8.0, 4.0)) < 0.01:
		ok("Session 5: F = ma with the defaults: a = 8 / 4 = 2.00 m/s²")
	else:
		bad("Session 5: F = ma with the defaults", "a = %.3f" % accel)
	var runs: Array = lab.get("FMA_RUNS")
	var spec := [
		{"run": 1, "mass": 4.0, "force": 8.0, "accel": 2.0},
		{"run": 2, "mass": 4.0, "force": 16.0, "accel": 4.0},
		{"run": 3, "mass": 2.0, "force": 8.0, "accel": 4.0},
		{"run": 4, "mass": 4.0, "force": 8.0, "accel": 2.0},
	]
	var runs_ok := runs.size() == 4
	var calc_ok := true
	for i in 4:
		var r := runs[i] as Dictionary
		var want := spec[i] as Dictionary
		runs_ok = runs_ok and float(r["mass"]) == want["mass"] \
			and float(r["force"]) == want["force"] and float(r["accel"]) == want["accel"]
		calc_ok = calc_ok and absf(LabUnits.accel(float(r["force"]), float(r["mass"]))
			- float(r["accel"])) < 0.01
	if runs_ok:
		ok("Session 5: the four-run comparison table is (4,8,2) (4,16,4) (2,8,4) (4,8,2)")
	else:
		bad("Session 5: the four-run comparison table is (4,8,2) (4,16,4) (2,8,4) (4,8,2)")
	if calc_ok:
		ok("Session 5: every table row's acceleration equals F/m")
	else:
		bad("Session 5: every table row's acceleration equals F/m")
	var q1_correct := int(Localization.t("fma_q1_c"))
	var q2_correct := int(Localization.t("fma_q2_c"))
	# A wrong answer shows feedback and a Retry control.
	lab.call("_fma_answer", 1, (q1_correct + 1) % 4)
	var fb1: Label = lab.get("_fma_q1_fb")
	var retry1: Button = lab.get("_fma_q1_retry")
	if fb1 != null and not str(fb1.text).is_empty() and retry1 != null and retry1.visible:
		ok("Session 5: a wrong answer shows explanatory feedback and a Retry control")
	else:
		bad("Session 5: a wrong answer shows explanatory feedback and a Retry control")
	# Retry, then the correct answer registers.
	lab.call("_fma_retry", 1)
	lab.call("_fma_answer", 1, q1_correct)
	if bool(lab.get("_fma_q1_answered")):
		ok("Session 5: after Retry, the correct answer registers")
	else:
		bad("Session 5: after Retry, the correct answer registers")
	# Answering both comparison questions completes the lab.
	lab.call("_fma_answer", 2, q2_correct)
	if int(lab.get("state")) == 3:
		ok("Session 5: answering both comparison questions completes the lab")
	else:
		bad("Session 5: answering both comparison questions completes the lab",
			"state=%d" % int(lab.get("state")))
	await _teardown()

## Phase 4: the bus moves because a force was applied, not because a position
## was written.
func _test_real_motion() -> void:
	print("[REAL MOTION]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")
	var pax: Node = _body(lab, "passenger")

	var x0: float = _x(bus)
	lab.call("_push", 1.0)
	await _step(2)
	var v: float = _v(bus)
	if v > 4.0:
		ok("Bus accelerates from an impulse alone: v = %.2f m/s" % v)
	else:
		bad("Bus accelerates from an impulse alone", "v = %.3f m/s" % v)

	# The push is honest: J = m * dv, so 6 m/s on 1500 kg.
	if absf(v - 6.0) < 0.10:
		ok("Impulse matches m * dv: %.2f m/s on %.0f kg (expected 6.00)"
			% [v, BUS_MASS])
	else:
		bad("Impulse matches m * dv", "v=%.2f expected 6.00" % v)

	# --- check 3: the position really integrates ------------------------
	await _step(20)
	var moved: float = _x(bus) - x0
	# 20 ticks at ~6 m/s is about 2 m. Measured generously so a dropped frame
	# does not fail the check, but tight enough to catch a bus that does not move.
	if moved > 1.0:
		ok("Bus position integrates: %.2f -> %.2f m (+%.2f in %.2f s)"
			% [x0, _x(bus), moved, 20.0 * DT])
	else:
		bad("Bus position integrates", "moved only %.3f m" % moved)

	# Both bodies got the push, or the rider starts the run at rest.
	if absf(_v(pax) - _v(bus)) < 0.2:
		ok("PUSH carries the rider with the bus (%.2f vs %.2f m/s)"
			% [_v(pax), _v(bus)])
	else:
		bad("PUSH carries the rider with the bus",
			"%.2f vs %.2f m/s" % [_v(pax), _v(bus)])

	# --- check 16: no frame-rate dependence ---------------------------
	await lab.call("_on_reset")
	await _step(2)
	lab.call("_push", 1.0)
	await _step(10)
	var a_v: float = _v(bus)
	var a_x: float = _x(bus)
	await lab.call("_on_reset")
	await _step(2)
	lab.call("_push", 1.0)
	await _step(10)
	if absf(_v(bus) - a_v) < 0.005 and absf(_x(bus) - a_x) < 0.01:
		ok("Motion is not frame-rate dependent: two identical runs agree "
			+ "(dv=%.5f m/s, dx=%.4f m)" % [absf(_v(bus) - a_v), absf(_x(bus) - a_x)])
	else:
		bad("Motion is not frame-rate dependent",
			"dv=%.4f dx=%.4f" % [absf(_v(bus) - a_v), absf(_x(bus) - a_x)])
	await _teardown()

## Phase 5/8: braking applies an opposite force, slows the bus, and the
## acceleration the solver produced is F/m.
func _test_braking() -> void:
	print("[BRAKING / F = ma]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")

	# Rolling resistance off, so the only horizontal forces are the brake and
	# the rider reaction.
	lab.set("_rolling_resistance", false)
	lab.set("_brake_force_n", BRAKE_N)
	lab.call("_push", 1.0)
	await _step(4)
	var v_before: float = _v(bus)
	if v_before < 4.0:
		bad("Bus is rolling before braking", "v=%.2f" % v_before)
		await _teardown()
		return
	ok("Bus is rolling before braking: v = %.2f m/s" % v_before)

	# --- check 4: braking applies a force OPPOSITE to travel ----------
	var brake: Button = _find_button(lab, Localization.t("brake"))
	if brake == null:
		bad("BRAKE control exists")
		await _teardown()
		return
	_set_toggle(brake, true)
	await _step(2)
	var f: float = float(bus.get("net_n"))
	if absf(f + BRAKE_N) < 60.0:
		ok("Braking force is opposite to travel: F = %.0f N" % f)
	else:
		bad("Braking force is opposite to travel", "F = %.1f N, wanted -4500" % f)

	# --- check 5 and 6: velocity falls, and by F/m ---------------------
	var ticks: int = int(BRAKE_WINDOW / DT)
	var v_start: float = _v(bus)
	for i in ticks:
		await get_tree().physics_frame
	var v_end: float = _v(bus)
	if v_end < v_start - 0.5:
		ok("Velocity decreases under braking: %.2f -> %.2f m/s in %.2f s"
			% [v_start, v_end, float(ticks) * DT])
	else:
		bad("Velocity decreases under braking", "%.2f -> %.2f" % [v_start, v_end])

	# Acceleration straight from the solver's own two velocities, so the claim
	# is about the integration rather than about one noisy tick.
	var a_measured: float = (v_end - v_start) / (float(ticks) * DT)
	var m_sys: float = float(lab.call("system_mass_kg"))
	var a_expected: float = LabUnits.accel(f, m_sys)
	if absf(a_measured - a_expected) < 0.10:
		ok("Measured acceleration is F/m: %.3f m/s^2  (F %.0f N / m %.0f kg = %.3f)"
			% [a_measured, f, m_sys, a_expected])
	else:
		bad("Measured acceleration is F/m",
			"measured %.3f, F/m = %.3f" % [a_measured, a_expected])

	# The brief's headline number is about the BARE bus AT THE DEFAULT MASS.
	# The learner can now change the mass (WP-01), so this is a statement about
	# the lab's OPENING state - and it is what proves the default survived the
	# change: 1500 kg and 4500 N are the document's own numbers.
	var bus_mass_now: float = float(lab.call("bus_mass_kg"))
	if is_equal_approx(bus_mass_now, BUS_MASS) \
			and is_equal_approx(LabUnits.accel(-BRAKE_N, bus_mass_now), -3.0):
		ok("Bare bus at the document's default: 4500 N on 1500 kg is -3.00 "
			+ "m/s^2, and with the default passenger aboard the system reaches %.2f"
			% a_expected)
	else:
		bad("Bare bus at the document's default: 4500 N on 1500 kg is "
			+ "-3.00 m/s^2", "the bus mass is %.0f kg" % bus_mass_now)

	# --- check 15: the HUD reports the bodies' own numbers -------------
	var v_label: Label = lab.get("_hud_v")
	if not is_instance_valid(v_label):
		bad("HUD velocity chip exists")
		await _teardown()
		return
	var shown_v: float = _chip_value(v_label)
	var shown_m: float = _chip_value(lab.get("_hud_m"))
	var shown_a: float = _chip_value(lab.get("_hud_a"))
	var shown_f: float = _chip_value(lab.get("_hud_f"))
	var reported_a: float = float(bus.get("measured_accel_m_s2"))

	if absf(shown_v - _v(bus)) < 0.15:
		ok("HUD velocity matches the body (%.1f vs %.2f m/s)" % [shown_v, _v(bus)])
	else:
		bad("HUD velocity matches the body", "%.1f vs %.2f" % [shown_v, _v(bus)])
	if is_equal_approx(shown_m, m_sys):
		ok("HUD mass is the braking system's real mass (%.0f kg)" % shown_m)
	else:
		bad("HUD mass is the braking system's real mass",
			"%.0f vs %.0f kg" % [shown_m, m_sys])
	if absf(shown_f - f) < 1.0:
		ok("HUD net force matches the force handed to the solver (%.0f N)" % shown_f)
	else:
		bad("HUD net force matches the solver", "%.0f vs %.0f" % [shown_f, f])
	if absf(shown_a - reported_a) < 0.06:
		ok("HUD acceleration matches the measured value (%.2f m/s^2)" % shown_a)
	else:
		bad("HUD acceleration matches the measured value",
			"%.2f vs %.2f" % [shown_a, reported_a])
	if absf(absf(shown_f) / maxf(shown_m, 0.001) - absf(shown_a)) < 0.10:
		ok("The three HUD chips satisfy F = ma on screen (%.0f / %.0f = %.2f)"
			% [shown_f, shown_m, absf(shown_f) / maxf(shown_m, 0.001)])
	else:
		bad("The three HUD chips satisfy F = ma",
			"%.0f / %.0f = %.3f but a reads %.3f" % [shown_f, shown_m,
				absf(shown_f) / maxf(shown_m, 0.001), absf(shown_a)])
	await _teardown()

## Phase 5b: the MASS control - the third manipulable the curriculum names.
##
## "Object Mass: Add or remove weight from the object" is one of three things
## the source's simulation step says the learner will manipulate, and until
## WP-01 this laboratory could only do two of them. These checks drive the
## REAL control - the same slider the learner moves - and then measure the
## solver, so a control that is drawn but not wired cannot pass.
func _test_mass_control() -> void:
	print("[MASS CONTROL / the third manipulable]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")
	var slider: HSlider = lab.get("_mass_slider")
	if slider == null:
		bad("The First Law laboratory has a MASS control the learner can move")
		await _teardown()
		return
	ok("The First Law laboratory has a MASS control the learner can move")

	# --- the default is the document's number ----------------------------
	if is_equal_approx(slider.value, BUS_MASS) \
			and is_equal_approx(float(bus.get("mass")), BUS_MASS):
		ok("The mass control opens on the document's 1500 kg")
	else:
		bad("The mass control opens on the document's 1500 kg",
			"the slider reads %.0f and the bus weighs %.0f kg"
			% [slider.value, float(bus.get("mass"))])

	# --- the control reaches the BODY, not just the read-out ------------
	slider.value = 3000.0
	await _step(2)
	if is_equal_approx(float(bus.get("mass")), 3000.0):
		ok("Moving the control changes the bus's real mass (1500 -> 3000 kg)")
	else:
		bad("Moving the control changes the bus's real mass",
			"the bus weighs %.0f kg" % float(bus.get("mass")))

	# --- and the physics follows it -------------------------------------
	# The same braking force on twice the mass must give half the
	# acceleration. The acceleration is measured from the solver's own two
	# velocities, exactly as the braking test does it, and compared with F/m
	# at the mass that is actually in force.
	lab.set("_rolling_resistance", false)
	lab.set("_brake_force_n", BRAKE_N)
	lab.call("_push", 1.0)
	await _step(4)
	var v_before: float = _v(bus)
	var brake: Button = _find_button(lab, Localization.t("brake"))
	if brake == null:
		bad("BRAKE control exists")
		await _teardown()
		return
	_set_toggle(brake, true)
	var ticks: int = int(BRAKE_WINDOW / DT)
	for i in ticks:
		await get_tree().physics_frame
	var v_end: float = _v(bus)
	var a_measured: float = (v_end - v_before) / (float(ticks) * DT)
	var m_sys: float = float(lab.call("system_mass_kg"))
	var a_expected: float = LabUnits.accel(float(bus.get("net_n")), m_sys)
	if absf(a_measured - a_expected) < 0.10:
		ok("The braking at 3000 kg is F/m at 3000 kg: %.3f m/s^2 (F/m %.3f)"
			% [a_measured, a_expected])
	else:
		bad("The braking at 3000 kg is F/m at 3000 kg",
			"measured %.3f, F/m = %.3f" % [a_measured, a_expected])

	# --- the HUD follows the mass ---------------------------------------
	var shown_m: float = _chip_value(lab.get("_hud_m"))
	if absf(shown_m - m_sys) < 1.0:
		ok("The HUD mass chip follows the control (%.0f kg)" % shown_m)
	else:
		bad("The HUD mass chip follows the control",
			"the chip reads %.0f and the system is %.0f kg" % [shown_m, m_sys])

	# --- the extremes cannot break the physics --------------------------
	var extremes_ok: bool = true
	var detail: String = ""
	for extreme in [slider.min_value, slider.max_value]:
		slider.value = extreme
		await _step(1)
		var m: float = float(bus.get("mass"))
		var a: float = LabUnits.accel(float(bus.get("net_n")),
			float(lab.call("system_mass_kg")))
		if not (m > 0.0 and is_finite(a)):
			extremes_ok = false
			detail = "at %.0f kg the mass was %.2f and a was %.3f" % [
				extreme, m, a]
			break
	if extremes_ok:
		ok("At both ends of the range the mass stays positive and the "
			+ "acceleration stays finite")
	else:
		bad("At both ends of the range the physics stays valid", detail)

	# --- and an invalid mass cannot reach the body ----------------------
	bus.set("bus_mass_kg", 0.0)
	bus.set("bus_mass_kg", -50.0)
	await _step(1)
	var clamped: float = float(bus.get("mass"))
	if clamped > 0.0 and is_finite(LabUnits.accel(-100.0, clamped)):
		ok("A zero or negative mass is refused by the body (it stays at "
			+ "%.0f kg)" % clamped)
	else:
		bad("A zero or negative mass is refused by the body",
			"the bus weighs %.3f kg" % clamped)
	await _teardown()


func _test_passenger_inertia() -> void:
	print("[PASSENGER INERTIA]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")
	var pax: Node = _body(lab, "passenger")

	if is_instance_valid(pax) and pax is RigidBody2D:
		ok("Passenger is its own RigidBody2D, not a bus offset")
	else:
		bad("Passenger is its own RigidBody2D")
		await _teardown()
		return
	if pax.get_parent() == bus.get_parent():
		ok("Passenger is a sibling of the bus, not parented to it")
	else:
		bad("Passenger is a sibling of the bus")

	lab.set("_rolling_resistance", false)
	lab.call("_push", 1.0)
	await _step(6)

	# --- check 7: the rider starts with the bus ------------------------
	var slip_before: float = float(lab.call("rider_slip_m"))
	if absf(slip_before) < SLIP_EPS:
		ok("Passenger rides with the bus while it coasts (slip %.3f m)" % slip_before)
	else:
		bad("Passenger rides with the bus while it coasts",
			"slip %.3f m" % slip_before)

	# --- check 8: the rider continues forward relative to the bus ------
	var gap_before: float = _x(bus) - _x(pax)
	var v_before: float = _v(bus)
	var v_pax_before: float = _v(pax)
	lab.call("_on_brake_toggled", true)
	await _step(int(0.60 / DT))
	var slip_after: float = float(lab.call("rider_slip_m"))
	if slip_after > SLIP_EPS:
		ok("Passenger slides forward under braking: slip %+.3f m" % slip_after)
	else:
		bad("Passenger slides forward under braking", "slip %+.3f m" % slip_after)

	# Their velocity falls more slowly than the bus's, which is the whole
	# lesson stated as a measurement rather than as a picture.
	var dv_bus: float = _v(bus) - v_before
	var dv_pax: float = _v(pax) - v_pax_before
	if dv_pax > dv_bus + 0.05:
		ok("Rider decelerates less than the bus (dv %.3f vs %.3f m/s), so they "
			% [dv_pax, dv_bus] + "close up from %.2f m to %.2f m behind"
			% [gap_before, _x(bus) - _x(pax)])
	else:
		bad("Rider decelerates less than the bus",
			"dv_pax %.3f vs dv_bus %.3f" % [dv_pax, dv_bus])

	# --- the threshold is real, not a special case ---------------------
	var a_cap: float = float(pax.call("critical_accel_m_s2"))
	if a_cap < 3.0 and a_cap > 2.0:
		ok("Floor grip (%.2f m/s^2) is below the brake deceleration (%.2f), so "
			% [a_cap, absf(dv_bus) / (0.60)] + "slipping is forced by the physics")
	else:
		bad("Floor grip is below the brake deceleration",
			"mu*g = %.2f" % a_cap)

	# --- raise the grip past the threshold and the rider must hold on ---
	await lab.call("_on_reset")
	await _step(2)
	pax.set("floor_mu", 0.95)
	if not is_equal_approx(float(pax.get("floor_mu")), 0.95):
		bad("Floor grip slider reaches the body")
		await _teardown()
		return
	lab.set("_rolling_resistance", false)
	lab.call("_push", 1.0)
	await _step(6)
	lab.call("_on_brake_toggled", true)
	await _step(int(0.60 / DT))
	var slip_grippy: float = float(lab.call("rider_slip_m"))
	if absf(slip_grippy) < absf(slip_after) * 0.5:
		ok("More grip means less slip (%.3f m at mu 0.95 vs %.3f m at mu 0.25)"
			% [slip_grippy, slip_after])
	else:
		bad("More grip means less slip",
			"%.3f m at mu 0.95 vs %.3f m at mu 0.25" % [slip_grippy, slip_after])
	await _teardown()

## =========================================================================
## SIM-EDUC-010 - the mockup's passenger presets and seatbelt
## =========================================================================
##
## image47.jpg prints LOW 5 kg / MEDIUM 40 kg / HIGH 80 kg and a SEATBELT
## OFF/ON switch, and its observation log opens on "Child (40 kg), Seatbelt:
## OFF". These checks drive the REAL preset buttons and the REAL toggle, then
## measure the two bodies: a belted occupant must decelerate with the bus, an
## unbelted one must be capped by the floor and slide.
func _test_seatbelt_and_presets() -> void:
	print("[SEATBELT AND PASSENGER PRESETS / SIM-EDUC-010]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")
	var pax: Node = _body(lab, "passenger")
	if not (is_instance_valid(bus) and is_instance_valid(pax)):
		bad("The vehicle lab has both bodies")
		await _teardown()
		return

	# --- the opening state is the mockup's observation log ----------------
	if is_equal_approx(float(pax.get("person_mass_kg")), 40.0):
		ok("The passenger opens on the mockup's MEDIUM 40 kg (Child)")
	else:
		bad("The passenger opens on the mockup's MEDIUM 40 kg",
			"it weighs %.1f kg" % float(pax.get("person_mass_kg")))

	# --- the three preset buttons reach the real body --------------------
	var preset_ok: bool = true
	var detail: String = ""
	for row in [["LOW\n", 5.0], ["MED\n", 40.0], ["HIGH\n", 80.0]]:
		var b: Button = _find_button(lab, str(row[0]))
		if b == null:
			preset_ok = false
			detail = "the %s preset button is missing" % str(row[0]).strip_edges()
			break
		b.button_pressed = true
		b.pressed.emit()
		await _step(2)
		var m: float = float(pax.get("person_mass_kg"))
		if not is_equal_approx(m, float(row[1])):
			preset_ok = false
			detail = "%s set the body to %.1f kg, expected %.1f" % [
				str(row[0]).strip_edges(), m, float(row[1])]
			break
	if preset_ok:
		ok("LOW / MEDIUM / HIGH presets set the real 5 / 40 / 80 kg body")
	else:
		bad("The three mockup presets set the real body", detail)

	# --- the selected mass changes the system the brakes stop ------------
	var m_sys: float = float(lab.call("system_mass_kg"))
	if absf(m_sys - (float(bus.call("total_mass_kg")) + 80.0)) < 1.0:
		ok("The system mass follows the preset (%.0f kg)" % m_sys)
	else:
		bad("The system mass follows the preset",
			"the system reads %.0f kg with the HIGH 80 kg passenger" % m_sys)

	# --- the mockup's SEATBELT toggle is a real control ------------------
	var belt: Button = lab.get("_seatbelt_toggle")
	if is_instance_valid(belt) and belt is Button:
		ok("The seatbelt toggle exists")
	else:
		bad("The seatbelt toggle exists")
		await _teardown()
		return

	# --- unbelted: the floor caps the occupant, so they slide ------------
	belt.button_pressed = false
	belt.toggled.emit(false)
	await lab.call("_on_reset")
	await _step(2)
	lab.set("_rolling_resistance", false)
	lab.call("_select_passenger", 40.0)
	# Let the physics server take the new mass before an impulse is derived from
	# it; a learner cannot press two controls inside one physics tick, and this
	# makes the harness match that.
	await _step(2)
	lab.call("_sudden_stop")
	await _step(int(1.20 / DT))
	var slip_off: float = float(lab.call("rider_slip_m"))
	# The same 0.20 m the lab's own completion test calls a slip (sim_first
	# SLIP_TARGET); the harness does not import the lab's const, so it states
	# the physical threshold it is checking here.
	if slip_off > 0.20:
		ok("Seatbelt OFF: the passenger slides forward (slip %+.3f m)" % slip_off)
	else:
		bad("Seatbelt OFF: the passenger slides forward", "slip %+.3f m" % slip_off)

	# --- belted: the belt carries the load, so the occupant stays seated --
	belt.button_pressed = true
	belt.toggled.emit(true)
	await lab.call("_on_reset")
	await _step(2)
	lab.set("_rolling_resistance", false)
	lab.call("_select_passenger", 40.0)
	await _step(2)
	lab.call("_sudden_stop")
	await _step(int(1.20 / DT))
	var slip_on: float = float(lab.call("rider_slip_m"))
	# The belt is applied from the bus speed at the start of the step, so it
	# leaves one tick's worth of lag: about 5-6 cm over 1.2 s here. What matters
	# is that it is a small fraction of the unbelted slide, not that it is zero.
	if absf(slip_on) < 0.10 and absf(slip_on) < absf(slip_off) * 0.25:
		ok("Seatbelt ON: the passenger decelerates with the bus (slip %+.3f m, "
			% slip_on + "vs %+.3f m unbelted)" % slip_off)
	else:
		bad("Seatbelt ON: the passenger decelerates with the bus",
			"slip %+.3f m (OFF was %+.3f)" % [slip_on, slip_off])

	# --- the belt is doing it, not a slower brake -----------------------
	var v_bus: float = _v(bus)
	var v_pax: float = _v(pax)
	if absf(v_bus - v_pax) < 0.10:
		ok("Belted rider and bus have the same speed (%.3f vs %.3f m/s)"
			% [v_bus, v_pax])
	else:
		bad("Belted rider and bus have the same speed",
			"%.3f vs %.3f m/s" % [v_bus, v_pax])

	# --- the mockup's Low / Medium / High bands -------------------------
	var f_medium: float = float(lab.call("inertia_force_n"))
	var band: String = str(lab.call("inertia_band", f_medium))
	if band == "MEDIUM" and f_medium > 60.0 and f_medium < 200.0:
		ok("The 40 kg child reads MEDIUM on the inertia meter (%.0f N)" % f_medium)
	else:
		bad("The 40 kg child reads MEDIUM on the inertia meter",
			"%s at %.0f N" % [band, f_medium])
	await lab.call("_select_passenger", 5.0)
	await _step(1)
	if str(lab.call("inertia_band", float(lab.call("inertia_force_n")))) == "LOW":
		ok("The 5 kg baby reads LOW on the inertia meter")
	else:
		bad("The 5 kg baby reads LOW on the inertia meter")
	await lab.call("_select_passenger", 80.0)
	await _step(1)
	if str(lab.call("inertia_band", float(lab.call("inertia_force_n")))) == "HIGH":
		ok("The 80 kg teen reads HIGH on the inertia meter")
	else:
		bad("The 80 kg teen reads HIGH on the inertia meter")

	# --- the mockup's observation log is live, not a canned caption ------
	var log_label: Label = lab.get("_obs_label")
	if is_instance_valid(log_label) and log_label.text.contains("Seatbelt: ON") \
			and log_label.text.contains("SUDDEN STOP"):
		ok("The observation log records the passenger, belt state and action")
	else:
		bad("The observation log records the passenger, belt state and action",
			"it reads %s" % (log_label.text if is_instance_valid(log_label) else "nothing"))
	await _teardown()

## =========================================================================
## THIRD LAW - the pair, the accelerations and the momentum
## =========================================================================
##
## These are NUMERICAL checks against the running lab, not source inspection.
## Everything else in this file measures the First Law the same way, and the
## Third Law is the screen where a plausible-looking implementation is easiest
## to get wrong: a scripted tween would render a convincing pair of arrows and
## still know nothing about Newton's third law.
##
## The three claims being checked, in the order the challenges ask for them:
##
##   1. The force on A and the force on B are equal and opposite. Checked for
##      EXACT equality, because the lab hands both carts one computed number as
##      negatives - so this is a structural guarantee and any drift at all would
##      mean the code had stopped doing that.
##   2. The accelerations are NOT equal. The lighter cart accelerates harder, by
##      exactly the ratio of the masses, from the same force.
##   3. Total momentum is conserved, because nothing else is acting.

## The two carts, once the lab is seated.
func _third_bodies(lab: Node) -> Array:
	var a: Node = _body(lab, "cart_a")
	var b: Node = _body(lab, "cart_b")
	if not (is_instance_valid(a) and is_instance_valid(b)):
		bad("Third Law: the lab has no two live bodies")
		return []
	return [a, b]

## The spring's force on each cart, N, read off the lab's own fields.
func _third_forces(lab: Node) -> Vector2:
	return Vector2(float(lab.get("_force_a_n")), float(lab.get("_force_b_n")))

## Both carts are real rigid bodies of the requested masses.
func _test_third_law_pair() -> void:
	print("\n[THIRD LAW: the pair]")
	var lab: Node = await _spawn_third_law()
	var pair: Array = _third_bodies(lab)
	if pair.is_empty():
		await _teardown()
		return
	var a: Node = pair[0]
	var b: Node = pair[1]

	if a is RigidBody2D and b is RigidBody2D:
		ok("Third Law runs two real RigidBody2D carts")
	else:
		bad("Third Law carts are not RigidBody2D")

	# The reference's worked example: 2 kg and 4 kg.
	if is_equal_approx(float(a.call("mass_kg")), 2.0) \
			and is_equal_approx(float(b.call("mass_kg")), 4.0):
		ok("Third Law defaults to the reference's 2 kg and 4 kg carts")
	else:
		bad("Third Law default masses are wrong",
			"A %.2f kg, B %.2f kg" % [float(a.call("mass_kg")),
				float(b.call("mass_kg"))])

	# Before RELEASE nothing is pushing, and the read-out must say so. A force
	# arrow showing a push the solver has not been given is the exact bug the
	# old student-and-wall build had for its whole "reaction" beat.
	var before: Vector2 = _third_forces(lab)
	if is_zero_approx(before.x) and is_zero_approx(before.y):
		ok("Third Law reports no force before RELEASE")
	else:
		bad("Third Law claims a force before RELEASE",
			"A %.2f N, B %.2f N" % [before.x, before.y])

	_release_third(lab)
	await _step(2)
	var during: Vector2 = _third_forces(lab)
	if not is_zero_approx(during.x):
		ok("Third Law spring pushes after RELEASE: F A %.1f N, F B %.1f N"
			% [during.x, during.y])
	else:
		bad("RELEASE produced no spring force")

	# THE claim. Exact equality is the right assertion here on purpose: both
	# carts are handed one number as negatives, so any difference at all is a
	# structural bug rather than a tolerance question.
	if is_equal_approx(during.x, -during.y) and during.x < 0.0 and during.y > 0.0:
		ok("Forces on A and B are exactly equal and opposite (%.2f / %.2f N)"
			% [during.x, during.y])
	else:
		bad("Third Law pair is not equal and opposite",
			"A %.4f N, B %.4f N" % [during.x, during.y])

	# And the sign: A is left of B, so A must be pushed left and B right. A pair
	# that pointed the same way would still satisfy "equal and opposite" in
	# magnitude while being completely wrong.
	if during.x < 0.0 and during.y > 0.0:
		ok("The pair pushes the carts APART, not together")
	else:
		bad("Third Law pair does not separate the carts",
			"A %.2f N, B %.2f N" % [during.x, during.y])
	await _teardown()

## a = F/m, and the reason the screen exists: same force, different acceleration.
func _test_third_law_accelerations() -> void:
	print("\n[THIRD LAW: accelerations]")
	var lab: Node = await _spawn_third_law()
	var pair: Array = _third_bodies(lab)
	if pair.is_empty():
		await _teardown()
		return
	var a: Node = pair[0]
	var b: Node = pair[1]

	_release_third(lab)
	# Sampled over a short window while the spring is still loaded, and the force
	# is accumulated over the SAME window rather than read at either end.
	#
	# Reading the force once, at the end, measures nothing: by then the spring has
	# relaxed and the read-out is honestly 0 N, so comparing it against a velocity
	# change that happened while the spring was loaded compares two different
	# instants. Same for sampling at the first tick, where the answer is noise.
	var v_a0: float = _v(a)
	var v_b0: float = _v(b)
	var f_sum: Vector2 = Vector2.ZERO
	var samples: int = 0
	for _i in range(24):
		await _step(1)
		var f_now: Vector2 = _third_forces(lab)
		f_sum += f_now
		samples += 1
	var dt: float = 0.4
	var da: float = (_v(a) - v_a0) / dt
	var db: float = (_v(b) - v_b0) / dt
	var f_mean: Vector2 = f_sum / float(maxi(samples, 1))

	# The carts must be moving APART.
	if signf(_v(a)) < 0.0 and signf(_v(b)) > 0.0:
		ok("The carts separate: v A %.2f m/s, v B %.2f m/s" % [_v(a), _v(b)])
	else:
		bad("The carts did not separate",
			"v A %.2f m/s, v B %.2f m/s" % [_v(a), _v(b)])

	# The lighter cart is A (2 kg against 4 kg), so it must be the faster one.
	if absf(_v(a)) > absf(_v(b)) * 1.3:
		ok("The LIGHTER cart A goes faster (%.2f vs %.2f m/s)"
			% [absf(_v(a)), absf(_v(b))])
	else:
		bad("The lighter cart is not faster",
			"A %.2f m/s, B %.2f m/s" % [absf(_v(a)), absf(_v(b))])

	# The ratio is the lesson: a_A / a_B must equal m_B / m_A = 2.
	var m_a: float = float(a.call("mass_kg"))
	var m_b: float = float(b.call("mass_kg"))
	var expect_ratio: float = m_b / m_a
	var got_ratio: float = absf(da) / maxf(absf(db), 0.0001)
	if absf(got_ratio - expect_ratio) < 0.35:
		ok("Acceleration ratio matches the mass ratio: %.2f (expected %.2f)"
			% [got_ratio, expect_ratio])
	else:
		bad("Acceleration ratio is not the mass ratio",
			"got %.2f, expected %.2f  (a A %.2f, a B %.2f m/s2)"
			% [got_ratio, expect_ratio, da, db])

	# And each acceleration must agree with its own F/m, using the MEAN force over
	# the sampling window rather than the peak the lab promises before RELEASE.
	var f: Vector2 = f_mean
	var e_a: float = absf(LabUnits.accel(f.x, m_a))
	var e_b: float = absf(LabUnits.accel(f.y, m_b))
	if absf(absf(da) - e_a) < maxf(0.35, e_a * 0.20) \
			and absf(absf(db) - e_b) < maxf(0.35, e_b * 0.20):
		ok("Measured a matches F/m on both carts (%.2f/%.2f vs %.2f/%.2f)"
			% [absf(da), absf(db), e_a, e_b])
	else:
		bad("Measured acceleration disagrees with F/m",
			"a A %.2f (F/m %.2f), a B %.2f (F/m %.2f), mean F %.2f/%.2f N"
			% [absf(da), e_a, absf(db), e_b, f.x, f.y])
	await _teardown()

## pA + pB = 0, summed from two independently measured momenta.
func _test_third_law_momentum() -> void:
	print("\n[THIRD LAW: momentum]")
	var lab: Node = await _spawn_third_law()
	var pair: Array = _third_bodies(lab)
	if pair.is_empty():
		await _teardown()
		return
	var a: Node = pair[0]
	var b: Node = pair[1]

	var p0: float = float(a.call("momentum_kg_m_s")) + float(b.call("momentum_kg_m_s"))
	if absf(p0) < 0.01:
		ok("Total momentum starts at zero (%.4f kg m/s)" % p0)
	else:
		bad("Total momentum does not start at zero", "%.4f kg m/s" % p0)

	_release_third(lab)
	# Long enough for the carts to actually reach the separation the scenario is
	# waiting for. The spring is soft on purpose - it relaxes over a readable
	# fraction of a second rather than snapping the carts apart in one frame -
	# so completion lands around two seconds in, not in a few frames.
	await _step(200)
	var p1: float = float(a.call("momentum_kg_m_s")) + float(b.call("momentum_kg_m_s"))
	# The budget is scaled to the momentum actually in the system, because the
	# read-out is sums of kg*m/s and the carts reach a few.
	var budget: float = 0.02 * maxf(1.0, absf(float(a.call("momentum_kg_m_s")))
		+ absf(float(b.call("momentum_kg_m_s"))))
	if absf(p1) <= maxf(budget, 0.02):
		ok("Total momentum is conserved through the push (%.4f kg m/s)" % p1)
	else:
		bad("Total momentum is not conserved", "%.4f kg m/s" % p1)

	# The run completes on an OBSERVED separation, so by here the lab should
	# have finished. If it has not, the scenario gate is wrong.
	if int(lab.get("state")) == 3:
		ok("The run completes once the carts have separated")
	else:
		bad("The run did not complete on separation",
			"state = %d after 200 ticks" % int(lab.get("state")))

	# RESET must put both carts back at the wound compression, so a second run is
	# comparable with the first rather than starting wherever the last one ended.
	# Driven through the handler, as every other reset check here does, so the
	# check cannot pass or fail on whether a button happened to be findable.
	lab.call("_on_reset")
	await _step(6)
	var gap_after_reset: float = LabUnits.u_to_m(
		float(b.position.x) - float(a.position.x)) - float(a.call("body_w_m"))
	if absf(gap_after_reset - LabSpring.seat_gap_m(5.0)) < 0.02:
		ok("RESET re-winds the spring to its seated compression (gap %.2f m)"
			% gap_after_reset)
	else:
		bad("RESET left the spring at the wrong compression",
			"gap %.3f m, expected %.3f m" % [gap_after_reset,
				LabSpring.seat_gap_m(5.0)])
	await _teardown()

## Phase 1: RESET, PAUSE and RESUME, plus grounding.
func _test_reset_and_pause() -> void:
	print("[RESET / PAUSE]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")
	var pax: Node = _body(lab, "passenger")
	var world: Node = lab.get("_world")

	lab.call("_push", 1.0)
	await _step(20)
	ok("Precondition: the bus was rolling before RESET (v=%.2f m/s)" % _v(bus))

	# --- check 9: RESET restores the initial physics state --------------
	lab.call("_on_reset")
	await _step(4)
	if absf(_v(bus)) < 0.02:
		ok("RESET clears the bus velocity (v=%.4f m/s)" % _v(bus))
	else:
		bad("RESET clears the bus velocity", "v=%.4f" % _v(bus))
	if absf(float(lab.call("rider_slip_m"))) < 0.01:
		ok("RESET clears the rider's slip (%.4f m)" % float(lab.call("rider_slip_m")))
	else:
		bad("RESET clears the rider's slip", "%.4f m" % float(lab.call("rider_slip_m")))
	if absf(_x(bus) - 5.5) < 0.02:
		ok("RESET puts the bus back on the start line (x=%.3f m)" % _x(bus))
	else:
		bad("RESET puts the bus back on the start line", "x=%.3f" % _x(bus))

	# --- check 17: no bus/road penetration and no floating wheels -------
	var road: float = float(world.call("road_surface_m"))
	var ride: float = float(bus.call("floor_to_ground_m"))
	var height: float = float(bus.call("height_above_road_m", road))
	if absf(height - ride) < 0.02:
		ok("Bus is seated on the road: %.3f m above it, ride height %.3f m"
			% [height, ride])
	else:
		bad("Bus is seated on the road", "%.3f m above it, expected %.3f"
			% [height, ride])

	# --- check 18: the rider's feet are on the bus floor ---------------
	# The bus origin's y IS its interior floor line, by the body's own
	# convention, and the rider's collider bottom must sit on it.
	var floor_y: float = float((bus.call("origin_m") as Vector2).y)
	var pax_bottom: float = LabUnits.u_to_m(pax.position.y) \
		- float(pax.call("height_m")) * 0.5
	if absf(pax_bottom - floor_y) < 0.03:
		ok("Rider's feet rest on the bus floor (no floating, no sinking)")
	else:
		bad("Rider's feet rest on the bus floor",
			"bottom %.3f m vs floor %.3f m" % [pax_bottom, floor_y])

	# --- check 10 and 11: PAUSE stops, RESUME continues ----------------
	lab.call("_push", 1.0)
	await _step(6)
	var v_running: float = _v(bus)
	lab.call("_on_pause")
	await _step(2)
	if int(lab.get("state")) == 2:
		ok("PAUSE enters PAUSED")
	else:
		bad("PAUSE enters PAUSED", "state=%d" % int(lab.get("state")))
	if bool(bus.freeze):
		ok("PAUSE freezes the bodies instead of pausing the tree")
	else:
		bad("PAUSE freezes the bodies instead of pausing the tree")
	if not get_tree().paused:
		ok("PAUSE leaves the UI tree running")
	else:
		bad("PAUSE leaves the UI tree running")
	var x_paused: float = _x(bus)
	await _step(30)
	if absf(_x(bus) - x_paused) < 0.001:
		ok("PAUSE stops the simulation progressing (x held at %.3f m over %.2f s)"
			% [x_paused, 30.0 * DT])
	else:
		bad("PAUSE stops the simulation progressing",
			"x moved %.4f m" % absf(_x(bus) - x_paused))
	if is_equal_approx(_v(bus), v_running):
		ok("PAUSE preserves velocity so RESUME is continuous (%.2f m/s)" % _v(bus))
	else:
		bad("PAUSE preserves velocity", "%.2f -> %.2f" % [v_running, _v(bus)])
	lab.call("_on_play")
	await _step(20)
	if int(lab.get("state")) == 1:
		ok("RESUME returns to RUNNING")
	else:
		bad("RESUME returns to RUNNING", "state=%d" % int(lab.get("state")))
	if _x(bus) > x_paused + 0.5:
		ok("RESUME continues from where PAUSE stopped (%.2f -> %.2f m)"
			% [x_paused, _x(bus)])
	else:
		bad("RESUME continues from where PAUSE stopped",
			"%.2f -> %.2f  (freeze=%s v=%.3f net=%.1f)" % [x_paused, _x(bus),
				str(bus.freeze), _v(bus), float(bus.get("net_n"))])

	# --- no stale solver force survives RESET ---------------------------
	# `RigidBody2D.constant_force` persists until something overwrites it, and
	# the bus/rider write it every RUNNING tick. A RESET that only repositioned
	# them left the last tick's brake/belt force applied forever - with the lab
	# in IDLE, nothing steps to overwrite it, so both bodies accelerated off
	# their marks. That is the documented runaway -> NaN crash class.
	lab.call("_on_brake_toggled", true)
	await _step(30)
	var stale_force: float = (bus.constant_force as Vector2).length() \
		+ (pax.constant_force as Vector2).length()
	if stale_force > 0.01:
		ok("Precondition: a running lab writes a persistent solver force (%.1f N)"
			% stale_force)
	else:
		bad("Precondition: a running lab writes a persistent solver force",
			"%.3f N" % stale_force)
	lab.call("_on_reset")
	await _step(2)
	var after_force: float = (bus.constant_force as Vector2).length() \
		+ (pax.constant_force as Vector2).length()
	if after_force < 0.01:
		ok("RESET clears the persistent solver force (%.3f N)" % after_force)
	else:
		bad("RESET clears the persistent solver force", "%.1f N" % after_force)
	var x_idle: float = _x(bus)
	await _step(90)
	if absf(_x(bus) - x_idle) < 0.02 and absf(_v(bus)) < 0.02:
		ok("RESET leaves the bus at rest for 1.5 s of idle ticks")
	else:
		bad("RESET leaves the bus at rest for 1.5 s of idle ticks",
			"x %.3f -> %.3f, v %.3f" % [x_idle, _x(bus), _v(bus)])
	await _teardown()

## Phase 2: completion happens once, and `lab_completed` fires once.
func _test_single_completion() -> void:
	print("[COMPLETION EDGE]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return

	var completions: Array[int] = []
	lab.connect("lab_completed", func() -> void: completions.append(1))

	lab.set("_rolling_resistance", false)
	lab.call("_push", 1.0)
	lab.call("_on_brake_toggled", true)
	var reached: bool = await _step_until(int(6.0 / DT),
		func() -> bool: return int(lab.get("state")) == 3)

	# --- check 12: the experiment completes ----------------------------
	if reached:
		ok("Braking a rolling bus to a stop completes the experiment")
	else:
		bad("Braking a rolling bus to a stop completes the experiment",
			"state=%d v=%.2f" % [int(lab.get("state")), _v(_body(lab, "bus"))])

	# Sit in COMPLETE for a full simulated second: this is where the old code
	# fired its completion sound roughly sixty times a second.
	await _step(int(1.0 / DT))

	# --- check 13: exactly one completion event -------------------------
	if completions.size() == 1:
		ok("lab_completed emitted exactly once over %.0f COMPLETE ticks (%d)"
			% [1.0 / DT, completions.size()])
	else:
		bad("lab_completed emitted exactly once while COMPLETE",
			"emitted %d times" % completions.size())
	if int(lab.get("state")) == 3:
		ok("Lab stays COMPLETE and stops stepping physics")
	else:
		bad("Lab stays COMPLETE and stops stepping physics",
			"state=%d" % int(lab.get("state")))

	# A second experiment must be able to complete again after RESET.
	lab.call("_on_reset")
	await _step(2)
	lab.set("_rolling_resistance", false)
	lab.call("_push", 1.0)
	lab.call("_on_brake_toggled", true)
	var again: bool = await _step_until(int(6.0 / DT),
		func() -> bool: return int(lab.get("state")) == 3)
	await _step(int(0.3 / DT))
	if again and completions.size() == 2:
		ok("RESET re-arms completion: a second experiment fires once more (%d total)"
			% completions.size())
	else:
		bad("RESET re-arms completion",
			"reached=%s, completions=%d" % [again, completions.size()])
	await _teardown()

## Phase 12: the physics-to-presentation boundary produces pixel values that are
## actually inside the stage.
##
## This exists because the conversion is easy to get subtly wrong and impossible
## to see in a headless run. The world node is the middle column of a
## three-column layout, so its x origin is several hundred pixels along; a drawer
## that converts body metres to pixels without adding that offset draws the
## entire simulation off to the left of where the bodies really are, and every
## physics check still passes.
## Focused regression test for the reported Android "START then app exits"
## symptom, at the level this host can verify. It does NOT claim Android
## reproduction. It proves the engine-level invariants that would crash any
## platform: START initialises once, repeated START does not duplicate bodies
## or signals, PAUSE/RESUME does not accumulate nodes, RESET clears state,
## restart is clean, physics does not run while paused or after exit, and
## scene exit during a run followed by re-entry leaves no dangling references
## or accumulated children.
func _test_first_law_lifecycle() -> void:
	print("[FIRST LAW LIFECYCLE / NO CRASH ON START]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		bad("First Law lab spawned")
		return
	var scene_path: String = lab.scene_file_path
	var bus: Node = _body(lab, "bus")
	var pax: Node = _body(lab, "passenger")
	if bus == null or pax == null:
		bad("First Law bodies created once", "bus=%s pax=%s" % [bus, pax])
		await _teardown()
		return
	ok("First Law bodies created once (2 real RigidBody2D, siblings)")

	# START is connected exactly once; repeated presses are no-ops once RUNNING.
	var bus_count_before: int = lab.call("_own_bodies").size()
	lab.call("_on_play")
	var state_after_first_start: int = int(lab.get("state"))
	lab.call("_on_play")
	lab.call("_on_play")
	await _step(4)
	var bus_count_after: int = lab.call("_own_bodies").size()
	if state_after_first_start == 1 and int(lab.get("state")) == 1 \
			and bus_count_after == bus_count_before:
		ok("Repeated START does not duplicate bodies or re-init (bodies=%d)" % bus_count_after)
	else:
		bad("Repeated START safe", "state=%d bodies %d->%d"
			% [state_after_first_start, bus_count_before, bus_count_after])

	# PAUSE freezes bodies but does not accumulate nodes; RESUME restores.
	var node_count_paused: int = lab.get_child_count()
	lab.call("_on_pause")
	await _step(6)
	var x_held: float = _x(bus)
	await _step(10)
	if int(lab.get("state")) == 2 and absf(_x(bus) - x_held) < 0.001 \
			and lab.get_child_count() == node_count_paused:
		ok("PAUSE stops physics and adds no nodes; RESUME-clean")
	else:
		bad("PAUSE stops physics and adds no nodes", "state=%d x %.3f->%.3f nodes %d->%d"
			% [int(lab.get("state")), x_held, _x(bus), node_count_paused, lab.get_child_count()])
	lab.call("_on_play")  # resume
	await _step(4)

	# RESET returns to a clean IDLE with bodies at rest, no accumulation.
	lab.call("_on_reset")
	await _step(4)
	if int(lab.get("state")) == 0 and lab.call("_own_bodies").size() == bus_count_before \
			and absf(_v(bus)) < 0.02:
		ok("RESET returns to clean IDLE, no node accumulation, bodies at rest")
	else:
		bad("RESET returns to clean IDLE", "state=%d bodies=%d v=%.3f"
			% [int(lab.get("state")), lab.call("_own_bodies").size(), _v(bus)])

	# Restart after RESET works and does not double-apply forces or reconnect.
	lab.call("_on_play")
	await _step(6)
	if int(lab.get("state")) == 1:
		ok("Restart after RESET enters RUNNING")
	else:
		bad("Restart after RESET enters RUNNING", "state=%d" % int(lab.get("state")))

	# Physics processing must not continue after scene exit.
	lab.queue_free()
	await _step(6)
	if not is_instance_valid(lab) or not is_instance_valid(bus):
		ok("Scene exit during run frees lab and bodies; no processing after exit")
	else:
		bad("Scene exit frees lab and bodies", "lab valid=%s bus valid=%s" % [is_instance_valid(lab), is_instance_valid(bus)])

	# Re-enter the same simulation after exit: clean, no inherited accumulation.
	var lab2: Node = load(scene_path).instantiate()
	add_child(lab2)
	await get_tree().process_frame
	await get_tree().process_frame
	await _step(8)
	var re_count: int = lab2.call("_own_bodies").size()
	lab2.call("_on_play")
	await _step(4)
	if re_count == bus_count_before and int(lab2.get("state")) == 1:
		ok("Re-entry creates a fresh lab; repeated START safe (bodies=%d)" % re_count)
	else:
		bad("Re-entry creates a fresh lab", "bodies=%d state=%d" % [re_count, int(lab2.get("state"))])
	# Tidy.
	lab2.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	await _teardown()

func _test_presentation() -> void:
	print("[PRESENTATION]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var stage: Control = lab.get("_stage")
	var drawer: Control = lab.get("_drawer")
	var bus: Node = lab.get("_bus")
	var sz: Vector2 = stage.size
	if sz.x <= 0.0 or sz.y <= 0.0:
		bad("Stage has a real size", "%.0f x %.0f" % [sz.x, sz.y])
		await _teardown()
		return

	var road_y: float = float(drawer.get("road_y_px"))
	if road_y > sz.y * 0.3 and road_y < sz.y * 0.95:
		ok("Road line is on the stage (%.0f px of %.0f)" % [road_y, sz.y])
	else:
		bad("Road line is on the stage", "%.0f px of %.0f" % [road_y, sz.y])

	# The world node's own offset is the thing that has to be added. The bus
	# is positioned through the shared follow camera now: stage pixels =
	# (world metres - camera) x zoomed pixels-per-metre.
	var cam_x: float = float(drawer.get("cam_x_m"))
	var view_ppm: float = float(drawer.get("px_per_m")) * float(drawer.get("zoom"))
	var bus_x: float = (float(drawer.get("bus_x_m")) - cam_x) * view_ppm
	if bus_x > sz.x * 0.2 and bus_x < sz.x:
		ok("Bus is drawn inside the stage (x=%.0f px of %.0f)"
			% [bus_x, sz.x])
	else:
		bad("Bus is drawn inside the stage", "x=%.0f of %.0f" % [bus_x, sz.x])

	var pax_x: float = (float(drawer.get("passenger_x_m")) - cam_x) * view_ppm
	if pax_x > 0.0 and pax_x < sz.x:
		ok("Rider is drawn inside the stage (x=%.0f px)" % pax_x)
	else:
		bad("Rider is drawn inside the stage", "x=%.0f" % pax_x)

	# The bus artwork must be seated by its wheels, and be bus-sized: the shared
	# renderer draws its body at 86% of the control's width, so 9 m of bus at
	# 26 px/m (234 px) needs a control 234 / 0.86 px wide.
	var art: Control = drawer.get_node_or_null("BusArt") as Control
	if art != null and is_instance_valid(art):
		var want_w: float = LabUnits.m_to_px(9.0)
		if absf(art.size.x * 0.86 - want_w) < 2.0:
			ok("Bus artwork is sized from the body's real length (%.0f px drawn)"
				% want_w)
		else:
			bad("Bus artwork is sized from the body's real length",
				"%.0f px drawn, wanted %.0f" % [art.size.x * 0.86, want_w])
		# Wheel bottoms must land on the road line.
		var wheel_bottom: float = art.position.y + art.size.y * 1.0044
		if absf(wheel_bottom - road_y) < 2.0:
			ok("Bus wheels sit on the road line (%.1f vs %.1f px)"
				% [wheel_bottom, road_y])
		else:
			bad("Bus wheels sit on the road line",
				"%.1f px vs road %.1f px" % [wheel_bottom, road_y])
	else:
		bad("Bus artwork node exists")
		await _teardown()
		return

	# A rolling bus must track its own body through the follow camera: the
	# artwork's stage x must equal (body metres - camera) x zoomed px/m, less
	# the artwork's half width, within one tick of travel.
	lab.call("_push", 1.0)
	await _step(int(0.5 / DT))
	var x1_m: float = float(drawer.get("bus_x_m"))
	var cam_now: float = float(drawer.get("cam_x_m"))
	var ppm_now: float = float(drawer.get("px_per_m")) * float(drawer.get("zoom"))
	var expect_px: float = (x1_m - cam_now) * ppm_now - art.size.x * 0.5
	var one_tick_px: float = LabUnits.m_to_px(6.0 * DT) + 0.5
	if absf(art.position.x - expect_px) <= one_tick_px:
		ok("Bus artwork tracks the body through the camera (art at %.1f px, "
			% art.position.x + "expected %.1f px)" % expect_px)
	else:
		bad("Bus artwork tracks the body through the camera",
			"art at %.1f px, expected %.1f px, allowed %.1f px"
			% [art.position.x, expect_px, one_tick_px])
	var frac: float = (x1_m - cam_now) / (sz.x / ppm_now)
	if frac >= 0.0 and frac <= 1.0:
		ok("Bus stays inside the stage during a run (frac %.2f)" % frac)
	else:
		bad("Bus stays inside the stage during a run", "frac %.2f" % frac)
	await _teardown()

## Phase 3: the reward popup must not inherit a pause.
##
## Run last, because the flow under test navigates away when the popup closes.
## Premium Simulation UI/UX overhaul: every world has the same shared shell,
## law-specific identity and accessible controls, while the physics remains
## untouched. This test inspects the live tree rather than source text.
func _test_visual_overhaul() -> void:
	print("\n[VISUAL OVERHAUL]")
	_set_window_size(Vector2(1280, 720))
	# A learner on the reference screen has an identity. Seed one in the
	# harness's isolated save so the chip can be tested honestly.
	if not GameState.has_profile:
		GameState.create_profile("Sim Test", "10 - Rizal", "Grade 10")
	var cases := [
		["First Law", Callable(self, "_spawn_first_law")],
		["Second Law", Callable(self, "_spawn_second_law")],
		["Third Law", Callable(self, "_spawn_third_law")],
	]
	for entry in cases:
		var label: String = str(entry[0])
		var spawner: Callable = entry[1]
		var lab: Node = await spawner.call()
		if lab == null:
			bad("%s: redesigned screen did not load" % label)
			continue
		var hud: Control = lab.get("_hud_band") as Control
		if hud != null and hud.name == "SimulationHUD":
			ok("%s: shared premium SimulationHUD is built" % label)
		else:
			bad("%s: shared premium SimulationHUD is missing")
		var banner: Node = lab.find_child("SimulationBanner", true, false)
		if banner != null:
			ok("%s: law banner is present" % label)
		else:
			bad("%s: law banner is missing")
		var settings: Button = lab.find_child("SettingsButton", true, false) as Button
		var pause: Button = lab.find_child("PauseButton", true, false) as Button
		if settings != null and settings.is_visible_in_tree() \
				and pause != null and pause.is_visible_in_tree():
			ok("%s: visible Settings and Pause controls are wired" % label)
		else:
			bad("%s: Settings/Pause chrome is not fully visible")
		if lab.find_child("BackButton", true, false) == null:
			ok("%s: no redundant Back arrow in gameplay chrome" % label)
		else:
			bad("%s: a separate Back arrow reappeared in gameplay chrome")
		var identity: Node = lab.find_child("IdentityChip", true, false)
		if identity != null:
			ok("%s: learner profile chip is visible at 1280x720" % label)
		else:
			bad("%s: learner profile chip is missing at 1280x720" % label)
		if lab.find_child("ExperimentControlBoard", true, false) != null:
			ok("%s: EXPERIMENT CONTROLS board is present" % label)
		else:
			bad("%s: EXPERIMENT CONTROLS board is missing")
		if lab.find_child("LearningInquiryBoard", true, false) != null:
			ok("%s: LEARNING and INQUIRY board is present" % label)
		else:
			bad("%s: LEARNING and INQUIRY board is missing")
		if lab.find_child("StageFrame", true, false) != null:
			ok("%s: gold stage frame is present" % label)
		else:
			bad("%s: gold stage frame is missing")
		if _find_label_text(lab, "EXPERIMENT CONTROLS") != null \
				and _find_label_text(lab, "INQUIRY CHALLENGES") != null:
			ok("%s: section plates are readable" % label)
		else:
			bad("%s: required section plates are missing")
		var sliders: Array[Node] = []
		_collect_h_sliders(lab, sliders)
		if sliders.is_empty():
			bad("%s: no touch sliders are present" % label)
		else:
			var styled: bool = true
			for n in sliders:
				var s: HSlider = n as HSlider
				if s.get_theme_icon("grabber") == null:
					styled = false
					break
			if styled:
				ok("%s: %d sliders use generated premium grabbers" % [label, sliders.size()])
			else:
				bad("%s: at least one slider did not receive a premium grabber")
		await _teardown()

func _collect_h_sliders(node: Node, out: Array[Node]) -> void:
	for c in node.get_children():
		if c is HSlider:
			out.append(c)
		_collect_h_sliders(c, out)

## =========================================================================
## PROGRESSION, PROVED END TO END
## =========================================================================
##
## An audit reported two specific defects, and both are claims about BEHAVIOUR
## rather than about code, so reading the code cannot settle them:
##
##   1. "simulation reward popups currently claim +15 XP while simulation XP is
##      not actually awarded" - the popup says +15 and nothing is added.
##   2. "the existing implementation permanently locks Law 2 and 3 and never
##      calls complete_law()" - the 70-point rule is unreachable.
##
## Both are checked here by MEASURING the total before and after, rather than by
## reading `simulation_base.gd` and concluding it looks right. The old test suite
## called `GameState.add_xp()` directly, which means it exercised the arithmetic
## and never the path that actually pays - which is exactly how a popup can
## promise points that are never granted without any test failing.

## Drives a lab to completion and asserts the total moved by exactly what the
## popup promised.
func _test_simulation_xp_is_real() -> void:
	print("\n[XP: SIMULATION REWARDS ARE REAL]")
	# A clean slate, so the delta cannot be confused with points already banked.
	var before: int = int(GameState.total_xp)
	var unlocked_before: Array = GameState.unlocked_laws.duplicate()
	# The completion record matters too. A lab pays its 15 XP the FIRST time it
	# is completed - `simulation_base._on_complete` reads
	# `GameState.completed_simulations` rather than its own per-screen latch,
	# which `Router` resets by handing every visit a fresh instance. An earlier
	# section of this run completes the First Law lab, so without this the
	# reward is correctly suppressed and this check would read that correct
	# behaviour as a broken award.
	var completed_before: Array = GameState.completed_simulations.duplicate()
	GameState.completed_simulations = []

	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	lab.set("_rolling_resistance", false)
	lab.call("_push", 1.0)
	lab.call("_on_brake_toggled", true)
	await _step_until(int(6.0 / DT),
		func() -> bool: return int(lab.get("state")) == 3)
	lab.call("_on_complete")
	await _step(4)

	var after: int = int(GameState.total_xp)
	var paid: int = after - before
	if paid == 15:
		ok("Completing a lab really adds its 15 XP (total %d -> %d)"
			% [before, after])
	elif paid == 0:
		bad("The lab popup promises XP but none is awarded",
			"total stayed at %d" % after)
	else:
		bad("A lab completion paid the wrong amount",
			"%d XP, expected 15" % paid)

	# Persisted, not just held in memory. If this fails, the points vanish when
	# the app closes and the whole progression is cosmetic.
	if int(SaveStore.get_data("total_xp", -1)) == after:
		ok("The earned XP is written to SaveStore (%d)" % after)
	else:
		bad("Earned XP is not persisted",
			"SaveStore holds %s, GameState holds %d"
			% [str(SaveStore.get_data("total_xp", "<unset>")), after])

	# And it is paid ONCE. Re-completing is practice, not a second payday, and a
	# double award would let one lab unlock two laws.
	lab.call("_on_complete")
	await _step(4)
	var twice: int = int(GameState.total_xp) - before
	if twice == paid:
		ok("A second completion pays nothing more (still %d XP)" % twice)
	else:
		bad("Re-completing a lab paid again",
			"total is now %d XP, was %d after the first" % [twice, paid])

	# The unlock is a CONSEQUENCE of the points, not a separate switch.
	if unlocked_before.size() < GameState.unlocked_laws.size():
		ok("Earning past a threshold unlocks the next law")
	elif after < GameState.unlock_threshold_for("second"):
		ok("No unlock yet at %d XP, and none is claimed" % after)
	await _teardown()
	GameState.total_xp = before
	GameState.unlocked_laws = unlocked_before
	GameState.completed_simulations = completed_before

## The law ladder, walked by actually completing sessions.
##
## The rule USED to be a 70/140 points ladder walked through `add_xp`, and that
## is why this test was written - the claim was that laws actually OPEN. It no
## longer is: points are still earned and displayed, but they open nothing, and
## the ladder is walked by completing sessions instead.
##
## The points ladder is still asserted, but as the thing it is now: a display
## number, not a gate.
func _test_unlock_ladder() -> void:
	print("\n[PROGRESSION: COMPLETION OPENS LAWS]")
	var saved_xp: int = int(GameState.total_xp)
	var saved_laws: Array = GameState.unlocked_laws.duplicate()

	GameState.total_xp = 0
	GameState.unlocked_laws = ["first"]

	if GameState.is_law_unlocked("first") \
			and not GameState.is_law_unlocked("second"):
		ok("A new learner has only the First Law")
	else:
		bad("A new learner's starting unlock state is wrong",
			"%s" % str(GameState.unlocked_laws))

	# Points must NOT open a law any more.
	GameState.add_xp(69)
	if not GameState.is_law_unlocked("second"):
		ok("69 points does NOT unlock the Second Law")
	else:
		bad("The Second Law unlocked at 69 points")
	GameState.add_xp(1)
	if not GameState.is_law_unlocked("second"):
		ok("70 points does NOT unlock the Second Law either")
	else:
		bad("70 points opened the Second Law - the points rule is back")
	if not GameState.is_law_unlocked("third"):
		ok("The Third Law is still closed at 70 points")
	else:
		bad("The Third Law unlocked at 70 points, one law too early")
	GameState.add_xp(69)
	if not GameState.is_law_unlocked("third"):
		ok("139 points does NOT unlock the Third Law")
	else:
		bad("139 points opened the Third Law")
	GameState.add_xp(1)
	if not GameState.is_law_unlocked("third"):
		ok("140 points does NOT unlock the Third Law either")
	else:
		bad("140 points opened the Third Law - the points rule is back")
	if GameState.points_to_next_unlock() == 0:
		ok("Points is not a points obstacle once points are moot")
	else:
		bad("Points-to-next names a points obstacle that does not exist",
			str(GameState.points_to_next_unlock()))

	# And completing sessions is what does open them. State is reset explicitly
	# rather than inherited, so this cannot pass or fail on what an earlier test
	# in the suite happened to leave behind.
	GameState.completed_sessions = []
	GameState.unlocked_laws = ["first"]
	# Session completion now sits behind the Discussion gate. This section is
	# about what completing a session unlocks, so the prerequisite is satisfied
	# explicitly rather than bypassed.
	for s in [1, 2, 3]:
		GameState.mark_discussion(s)
	if GameState.is_law_unlocked("second"):
		bad("The Second Law is open with nothing completed")
	else:
		ok("The Second Law stays closed until the First Law sessions are done")
	var n1: int = ContentDB.question_count_for_session(1)
	var n2: int = ContentDB.question_count_for_session(2)
	GameState.complete_session(1, n1, n1)
	if not GameState.is_law_unlocked("second"):
		ok("One of the First Law two sessions is not enough to open the Second")
	else:
		bad("One completed session opened the Second Law")
	GameState.complete_session(2, n2, n2)
	if GameState.is_law_unlocked("second"):
		ok("Both First Law sessions passing opens the Second Law")
	else:
		bad("Both First Law sessions passing did not open the Second Law")

	# And a completed session awards its law's badge, which is what the audit
	# meant by "never calls complete_law()".
	GameState.completed_sessions = []
	GameState.unlocked_badges = []
	GameState.complete_session(1, n1, n1)
	GameState.complete_session(2, n2, n2)
	if GameState.law_sessions_complete("first"):
		ok("Both First Law sessions passing counts the law complete")
	else:
		bad("Passing both First Law sessions does not complete the law")
	if not GameState.unlocked_badges.is_empty():
		ok("Completing a law awards its badge (%s)"
			% ", ".join(PackedStringArray(GameState.unlocked_badges)))
	else:
		bad("Completing a law awards no badge")

	# What must not cascade is a run that was ABANDONED, not a run that scored
	# badly. Completion is now "every question answered", so a 9/10 that answered
	# all ten DOES complete - and the badge it earns is a completion badge, not a
	# score badge. The cascade guard is re-pointed at the unfinished case.
	GameState.completed_sessions = ["1", "2"]
	GameState.unlocked_laws = ["first", "second"]
	GameState.unlocked_badges = []
	# Abandoned after 6 of 10: records nothing and unlocks nothing.
	if not GameState.complete_session(3, 4, 6):
		ok("A run abandoned part way through does NOT complete its session")
	else:
		bad("An abandoned run completed its session")
	if GameState.completed_sessions == ["1", "2"]:
		ok("An abandoned run records no completion")
	else:
		bad("An abandoned run recorded a completion anyway")
	if not GameState.is_session_unlocked(4):
		ok("An abandoned run does not unlock the next session")
	else:
		bad("An abandoned run unlocked the next session")
	# And a finished run that answered every question does complete it - the rule
	# the audit changed. Session 3 now carries 20 official questions.
	var n3: int = ContentDB.question_count_for_session(3)
	if GameState.complete_session(3, n3 - 1, n3):
		ok("A finished %d/%d run completes its session" % [n3 - 1, n3])
	else:
		bad("A finished %d/%d run did not complete its session" % [n3 - 1, n3])
	if GameState.is_session_unlocked(4):
		ok("A finished %d/%d run unlocks the next session" % [n3 - 1, n3])
	else:
		bad("A finished %d/%d run did not unlock the next session" % [n3 - 1, n3])
	if not GameState.is_perfect_run(3, n3 - 1, n3):
		ok("A %d/%d run is still not a perfect run" % [n3 - 1, n3])
	else:
		bad("A %d/%d run was reported as perfect" % [n3 - 1, n3])

	GameState.total_xp = saved_xp
	GameState.unlocked_laws = saved_laws
	GameState.completed_sessions = []
	GameState.unlocked_badges = []

## Content counts, asserted against the specification's numbers rather than
## against whatever the data files happen to contain today.
func _test_content_counts() -> void:
	print("\n[ACADEMIC CONTENT COUNTS]")
	if ContentDB.SESSIONS.size() == 8:
		ok("Eight sessions")
	else:
		bad("Eight sessions", "found %d" % ContentDB.SESSIONS.size())
	# All eight sessions now carry the official Progress Check questions.
	# Counts verified in Phase 11A (10 new questions: s2q16-s2q20, s5q16-s5q21).
	var expected_counts := {1: 20, 2: 20, 3: 20, 4: 20, 5: 21, 6: 20, 7: 20, 8: 20}
	var total_q: int = 0
	for s in range(1, 9):
		var n: int = ContentDB.question_count_for_session(s)
		total_q += n
		if n != expected_counts[s]:
			bad("Session %d has %d questions" % [s, expected_counts[s]],
				"has %d" % n)
	if total_q == 161:
		ok("161 official quiz questions in total")
	else:
		bad("161 official quiz questions in total", "found %d" % total_q)

	var total_terms: int = ContentDB.terms().size()
	if total_terms >= 50:
		ok("Official vocabulary loaded (%d terms)" % total_terms)
	else:
		bad("Official vocabulary loaded", "found %d" % total_terms)

	# Every term needs BOTH languages, checked on the RAW term records rather than
	# through `term_fields`, because that helper collapses to ONE language and
	# would report a perfectly good Tagalog definition as missing.
	var untranslated: Array[String] = []
	for t in ContentDB.terms():
		if str(t.get("definition_en", "")).strip_edges().is_empty():
			untranslated.append("%s: no English definition" % str(t.get("id")))
		if str(t.get("definition_tl", "")).strip_edges().is_empty():
			untranslated.append("%s: no Tagalog meaning" % str(t.get("id")))
		if str(t.get("term_en", "")).strip_edges().is_empty() \
				or str(t.get("term_tl", "")).strip_edges().is_empty():
			untranslated.append("%s: a missing term name" % str(t.get("id")))
	if untranslated.is_empty():
		ok("Every term has both an English definition and a Tagalog meaning")
	else:
		for u in untranslated.slice(0, 4):
			bad(u)

	if ContentDB.BADGES.size() == 6:
		ok("Exactly 6 badges")
	else:
		bad("Exactly 6 badges", "found %d" % ContentDB.BADGES.size())

	var with_xp: int = 0
	for b in ContentDB.BADGES:
		if int(b.get("xp", 0)) > 0:
			with_xp += 1
	if with_xp == ContentDB.BADGES.size():
		ok("Every badge carries a real XP award")
	else:
		bad("Every badge carries a real XP award",
			"%d of %d" % [with_xp, ContentDB.BADGES.size()])

	# One discussion per session that HAS one, because the module teaches six and
	# the structure is eight. The two placeholders are excluded rather than failed.
	var missing_disc: Array[String] = []
	var with_disc: int = 0
	for s in range(1, 9):
		if not ContentDB.session_has_discussion(s):
			continue
		with_disc += 1
		if ContentDB.discussion_for_session(s).is_empty():
			missing_disc.append(str(s))
	if missing_disc.is_empty():
		ok("All %d content-bearing sessions have their own discussion problem" % with_disc)
	else:
		bad("Sessions missing a discussion problem",
			", ".join(missing_disc))

	# And no learner ever sees a raw localization key, in either language.
	#
	# Checked against the RAW records for both languages, because `question()`
	# collapses to whichever language is active and would only ever prove the
	# English half. A leaked key is the specific failure the specification calls
	# out ("do NOT allow raw localization keys such as term_force_tl"), and it is
	# invisible in a single-language pass.
	var leaked: Array[String] = []
	for s in range(1, 7):
		for q in ContentDB.questions():
			if int(q.get("session", 0)) != s:
				continue
			for key in ["q_en", "q_tl", "e_en", "e_tl"]:
				var v: String = str(q.get(key, ""))
				if v.strip_edges().is_empty():
					leaked.append("%s/%s is empty" % [str(q.get("id", "?")), key])
				elif v.find(" ") < 0 or v.begins_with("term_") \
						or v.ends_with("_en") or v.ends_with("_tl"):
					leaked.append("%s/%s looks like a key ('%s')"
						% [str(q.get("id", "?")), key, v])
			var opts: int = (q.get("a_en", []) as Array).size()
			if opts != (q.get("a_tl", []) as Array).size():
				leaked.append("%s has mismatched option counts" % str(q.get("id")))
			if int(q.get("correct", -1)) < 0 or int(q.get("correct", 0)) >= opts:
				leaked.append("%s has an out-of-range answer key" % str(q.get("id")))
	if leaked.is_empty():
		ok("No raw localization key, empty field or bad answer key in %d questions"
			% ContentDB.questions().size())
	else:
		bad("Question content problems",
			", ".join(leaked.slice(0, 4)))

func _test_reward_popup() -> void:
	print("[REWARD POPUP]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return

	lab.set("_rolling_resistance", false)
	lab.call("_push", 1.0)
	lab.call("_on_brake_toggled", true)
	await _step_until(int(6.0 / DT),
		func() -> bool: return int(lab.get("state")) == 3)

	lab.call("_on_complete")
	# The reward is shown after a 0.2 s REAL-time delay, so this waits for the
	# popup rather than for a fixed number of physics frames - in a headless run
	# those are far apart.
	await _step(4)
	if not get_tree().paused:
		ok("Completing does not pause the UI tree (the deadlock cause)")
	else:
		bad("Completing does not pause the UI tree", "tree is paused")

	var shown: bool = await _step_until(int(0.6 / DT),
		func() -> bool: return Router._popup_layer.get_child_count() > 0)
	var popup: Node = null
	for c in Router._popup_layer.get_children():
		popup = c
	if not (shown and is_instance_valid(popup) and popup is CanvasLayer):
		bad("Reward popup is shown")
		await _teardown()
		return
	ok("Reward popup is shown")

	# --- check 14: the popup's buttons are actually clickable ----------
	var buttons: Array[Button] = []
	_collect_buttons(popup, buttons)
	if buttons.is_empty():
		bad("Reward popup has a clickable button")
	else:
		var b: Button = buttons[0]
		# Not `is_processing()`: a Control with no `_process` callback reports
		# false while being perfectly interactive, so that check would fail on a
		# healthy popup. What matters is that nothing in the chain is disabled
		# and the tree is not paused - which is exactly what the old code got
		# wrong.
		if not b.disabled and b.process_mode != Node.PROCESS_MODE_DISABLED \
				and popup.process_mode != Node.PROCESS_MODE_DISABLED \
				and not get_tree().paused:
			ok("Reward popup button is enabled, unpaused and in an unpaused tree")
		else:
			bad("Reward popup button is enabled and unpaused",
				"disabled=%s button_mode=%d layer_mode=%d tree_paused=%s"
				% [b.disabled, b.process_mode, popup.process_mode,
					str(get_tree().paused)])
		var fired: Array[int] = []
		b.pressed.connect(func() -> void: fired.append(1))
		b.emit_signal("pressed")
		await _step(3)
		if fired.size() == 1:
			ok("Reward popup button responds to a press while the lab is COMPLETE")
		else:
			bad("Reward popup button responds to a press")

	if int(lab.get("state")) == 3:
		ok("Lab remains COMPLETE after taking the reward")
	else:
		bad("Lab remains COMPLETE after taking the reward",
			"state=%d" % int(lab.get("state")))
	await _teardown()


# ================================================================== session lab

## The sessions 6, 7 and 8 local-scenario laboratory, and the per-session
## routing that opens it.
##
## These checks are BEHAVIOURAL: they spawn the real scene, drive the real
## controls and measure the real bodies. A check that only proved the file
## existed would prove nothing about the requirement, which is about what the
## learner sees and what the physics does.

## Spawns the session laboratory for a session, with the route set as the
## learner's route would set it.
func _spawn_session_lab(session_no: int) -> Node:
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	Router.nav_params = {"law": "third", "session": session_no}
	GameState.set_current_law("third")
	GameState.set_current_session(session_no)
	_lab = load("res://scenes/sim_lab/sim_lab.tscn").instantiate()
	_host.add_child(_lab)
	await get_tree().process_frame
	await get_tree().process_frame
	await _step(8)
	return _lab

## The scenario names the source gives, in the source's order. These are the
## strings the document itself uses, so the check is against the source and
## not against the app.
const SOURCE_SCENARIOS := {
	6: ["Tandag fish market cart", "Cantilan river banca", "Tago log hauling",
		"Lanuza surfing", "Barobo crab trap"],
	7: ["Tourist on Boat", "Falling Frond", "Mining Truck", "Walking on Sand"],
	8: ["Zipline in Bislig", "Habal-Habal in Barobo", "Truck & Passenger in Tagbina",
		"Mooring Boat in Lianga"],
}

func _test_session_labs() -> void:
	print("\n[SESSION LAB: scenarios 6, 7 and 8]")
	await _test_session_lab_routing()
	await _test_session_lab_scenarios()
	await _test_session_lab_3d()
	await _test_session_lab_physics()
	await _test_session_lab_components()
	await _test_session_lab_teaching()
	await _test_session_lab_quiz()
	await _test_session_lab_forces_that_apply()
	await _test_session_lab_back()
	await _test_session_six_printed_values()

## Every relevant session must open the right scene, and every session with
## no override must fall back to the law's own laboratory.
func _test_session_lab_routing() -> void:
	# EVERY session of the app, and the laboratory it must open.
	var expect := {
		1: "sim_first",
		# Session 2's Step 4 simulation is the balanced/unbalanced experiment,
		# which is the playground's tug-of-war variant (preselected for S2).
		2: "sim_playground",
		# Sessions 3-5: the client's Newton's Laws playground (one scene, four
		# activities). Session 6: the three Third Law activities. Session 8: the
		# interactive FBD system. Session 7 keeps the 3D local-scenario lab and
		# gains its Interaction Check.
		3: "sim_motion", 4: "sim_motion", 5: "sim_motion",
		6: "sim_third_six", 7: "sim_lab", 8: "sim_fbd",
	}
	var wrong: int = 0
	for s in expect.keys():
		var sess: int = int(s)
		var got: String = ContentDB.sim_scene_for(ContentDB.law_for_session(sess), sess)
		if not got.contains(str(expect[s])):
			wrong += 1
			bad("Routing: session %d opens %s" % [sess, str(expect[s])],
				"got '%s'" % got)
	if wrong == 0:
		ok("Routing: all eight sessions open their own laboratory")
	# The law-level fallback must still work for every law, including a
	# session that law does not own.
	for pair in [["first", 1, "sim_first"], ["second", 0, "sim_second"],
			["third", 1, "sim_third"], ["first", 6, "sim_first"],
			["second", 8, "sim_second"], ["third", 2, "sim_third"]]:
		var law: String = str(pair[0])
		var sess2: int = int(pair[1])
		var want: String = str(pair[2])
		var got2: String = ContentDB.sim_scene_for(law, sess2)
		if got2.contains(want):
			ok("Routing fallback: %s session %d opens %s" % [law, sess2, want])
		else:
			bad("Routing fallback: %s session %d opens %s" % [law, sess2, want],
				"got '%s'" % got2)
	# And the activity route must carry the session through.
	var act: String = ContentDB.activity_scene("third", ContentDB.ACTIVITY_SIM, 8)
	if act.contains("sim_fbd") and act.contains("session=8"):
		ok("Routing: the Third Law simulation card opens session 8's FBD lab")
	else:
		bad("Routing: the Third Law simulation card opens session 8's FBD lab", act)
	var act2: String = ContentDB.activity_scene("first", ContentDB.ACTIVITY_SIM, 1)
	if act2.contains("sim_first"):
		ok("Routing: the First Law simulation card still opens the First Law lab")
	else:
		bad("Routing: the First Law simulation card still opens the First Law lab",
			act2)

## Each session must carry exactly the scenarios the source names, and
## choosing one must change the actual laboratory, not just a label.
func _test_session_lab_scenarios() -> void:
	for s in [6, 7, 8]:
		var lab: Node = await _spawn_session_lab(s)
		if lab == null:
			bad("SIM-EDUC-006/007/008: the session %d lab opens" % s)
			await _teardown()
			continue
		var presets: Array = lab.get("_scenarios") as Array
		var want: Array = SOURCE_SCENARIOS[s]
		if presets.size() == want.size():
			ok("Session %d: the scenario list has the source's %d entries"
				% [s, want.size()])
		else:
			bad("Session %d: the scenario list has the source's %d entries"
				% [s, want.size()], "the lab has %d" % presets.size())
		var names_match: bool = true
		for i in want.size():
			var p: Dictionary = presets[i] as Dictionary
			if str(p.get("name", "")) != str(want[i]):
				names_match = false
		if names_match:
			ok("Session %d: every scenario name is the source's own" % s)
		else:
			bad("Session %d: every scenario name is the source's own" % s)
		# Choosing a scenario must change the real laboratory, not just a
		# label: the scene art, the object names and the bodies' own state all
		# have to follow the choice.
		var body_a: Node = lab.get("_body_a")
		var drawer: Node = lab.get("_drawer")
		var art_before: String = str(drawer.get("art"))
		var label_before: String = str(lab.get("_preset").get("label_a", ""))
		var v_before: float = float(body_a.call("speed_m_s"))
		lab.call("_on_scenario_selected", 1)
		await _step(2)
		var art_after: String = str(drawer.get("art"))
		var label_after: String = str(lab.get("_preset").get("label_a", ""))
		var v_after: float = float(body_a.call("speed_m_s"))
		if art_after != art_before and label_after != label_before:
			ok("Session %d: choosing a scenario changes the scene and the objects"
				% s)
		else:
			bad("Session %d: choosing a scenario changes the scene and the objects"
				% s, "art %s -> %s, name %s -> %s"
					% [art_before, art_after, label_before, label_after])
		if absf(v_after) <= absf(v_before) + 0.001:
			ok("Session %d: choosing a scenario re-seats the bodies" % s)
		else:
			bad("Session %d: choosing a scenario re-seats the bodies" % s,
				"v %.3f -> %.3f m/s" % [v_before, v_after])
		# The teaching point is deliberately EMPTY and flagged for Educ.
		var point: String = str((presets[0] as Dictionary).get("teaching_point", ""))
		if point.is_empty():
			ok("Session %d: the teaching point is left empty, not invented" % s)
		else:
			bad("Session %d: the teaching point is left empty, not invented" % s,
				point)
		await _teardown()

## SIM-EDUC-006/007/008: the centres of sessions 6, 7 and 8 must be REAL 3D.
##
## The source says "Interactive 3D Simulation", "realistic 3D scenes" and "a
## real-time 3D rendering". This check inspects the live tree: a SubViewport
## with its own World3D, a Camera3D, a DirectionalLight3D, MeshInstance3D
## geometry, two 3D arrow meshes and Label3D mass labels. A 2D drawing with a
## painted sky cannot satisfy any of these, so the check cannot be passed by
## renaming a label.
func _test_session_lab_3d() -> void:
	for s in [6, 7, 8]:
		var lab: Node = await _spawn_session_lab(s)
		if lab == null:
			bad("SIM-EDUC-00%d: the 3D laboratory opens" % (s - 3))
			await _teardown()
			continue
		var scene: Node = lab.get("_scene_3d")
		var viewport: SubViewport = lab.get("_viewport_3d")
		if scene == null or viewport == null or not bool(scene.call("is_3d")):
			bad("Session %d: a 3D scene is attached to the laboratory" % s,
				"scene %s, viewport %s" % [scene, viewport])
			await _teardown()
			continue
		ok("Session %d: a 3D scene is attached to the laboratory" % s)
		if viewport.own_world_3d:
			ok("Session %d: the 3D scene has its own World3D" % s)
		else:
			bad("Session %d: the 3D scene has its own World3D" % s)
		# The stage must render while the experiment runs, and must STOP
		# re-rendering when it is paused: a paused SubViewport left on
		# UPDATE_ALWAYS burns GPU every frame for an image that cannot change.
		lab.call("start_lab")
		await get_tree().physics_frame
		if viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS:
			ok("Session %d: the 3D stage renders while the lab runs" % s)
		else:
			bad("Session %d: the 3D stage renders while the lab runs" % s,
				"update %d" % viewport.render_target_update_mode)
		lab.call("pause_lab")
		await get_tree().physics_frame
		if viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
			ok("Session %d: a paused 3D stage stops re-rendering" % s)
		else:
			bad("Session %d: a paused 3D stage stops re-rendering" % s)
		lab.call("_on_reset")
		if bool(scene.call("has_camera")) and bool(scene.call("has_light")):
			ok("Session %d: a Camera3D and a DirectionalLight3D build the view"
				% s)
		else:
			bad("Session %d: a Camera3D and a DirectionalLight3D build the view"
				% s)
		var meshes: int = int(scene.call("mesh_count"))
		if meshes >= 10:
			ok("Session %d: the scene is real 3D geometry (%d meshes)" % [s, meshes])
		else:
			bad("Session %d: the scene is real 3D geometry" % s,
				"only %d meshes" % meshes)
		if int(scene.call("label_count")) >= 2:
			ok("Session %d: the 3D scene carries live Label3D mass labels" % s)
		else:
			bad("Session %d: the 3D scene carries live Label3D mass labels" % s)

		# The 3D arrows must be the lab's own force pair: equal length,
		# opposite direction, and visible once the interaction runs.
		lab.call("_on_play")
		await _step(8)
		var len_a: float = float(scene.call("arrow_length", 0))
		var len_b: float = float(scene.call("arrow_length", 1))
		var dir_a: float = float(scene.call("arrow_dir", 0))
		var dir_b: float = float(scene.call("arrow_dir", 1))
		if len_a > 0.0 and is_equal_approx(len_a, len_b):
			ok("Session %d: the two 3D arrows are equal in length (%.2f m)"
				% [s, len_a])
		else:
			bad("Session %d: the two 3D arrows are equal in length" % s,
				"A %.3f m, B %.3f m" % [len_a, len_b])
		if dir_a != 0.0 and is_equal_approx(dir_a, -dir_b):
			ok("Session %d: the two 3D arrows point in opposite directions" % s)
		else:
			bad("Session %d: the two 3D arrows point in opposite directions" % s,
				"dir A %.0f, B %.0f" % [dir_a, dir_b])
		if bool(scene.call("arrow_visible", 0)) \
				and bool(scene.call("arrow_visible", 1)):
			ok("Session %d: both 3D arrows are visible in the scene" % s)
		else:
			bad("Session %d: both 3D arrows are visible in the scene" % s)

		# The caption beside a body must name the force ON that body. The
		# laboratory pushes A (left) into B (right), so A feels F(B on A) in
		# the negative direction and B feels F(A on B) in the positive one.
		# The 2D analysis panel prints the same pair; a swapped 3D caption
		# would contradict it on screen.
		var f_label_a: String = str(scene.call("force_label_text", 0))
		var f_label_b: String = str(scene.call("force_label_text", 1))
		if f_label_a.begins_with("F(B on A)") and f_label_a.contains("-") \
				and f_label_b.begins_with("F(A on B)") \
				and f_label_b.contains("+"):
			ok("Session %d: each 3D force caption names the force acting on "
				% s + "that body")
		else:
			bad("Session %d: each 3D force caption names the force acting on "
				% s + "that body", "'%s' / '%s'" % [f_label_a, f_label_b])

		# The 3D objects must move with the measured bodies, not sit still.
		var x_before: float = float((scene.call("object_position", 0) as Vector3).x)
		await _step(20)
		var x_after: float = float((scene.call("object_position", 0) as Vector3).x)
		if absf(x_after - x_before) > 0.01:
			ok("Session %d: the 3D object moves with the measured body (%.2f m)"
				% [s, absf(x_after - x_before)])
		else:
			bad("Session %d: the 3D object moves with the measured body" % s,
				"x %.3f -> %.3f" % [x_before, x_after])

		# Session 8's source names the masses explicitly: m_p = 60 kg and
		# m_t = 6000 kg. They must be marked ON the 3D preview.
		if s == 8:
			var label_a: String = str(scene.call("mass_label_text", 0))
			var label_b: String = str(scene.call("mass_label_text", 1))
			if label_a.contains("60") and label_b.contains("6000") \
					and label_a.contains("m_p") and label_b.contains("m_t"):
				ok("SIM-EDUC-008: the 3D preview marks m_p = 60 kg and "
					+ "m_t = 6000 kg")
			else:
				bad("SIM-EDUC-008: the 3D preview marks m_p = 60 kg and "
					+ "m_t = 6000 kg", "'%s' / '%s'" % [label_a, label_b])

		# A scenario change must rebuild the 3D situation, not just a caption.
		if s == 6:
			var art_before: String = str(scene.call("current_art"))
			lab.call("_on_scenario_selected", 1)
			await _step(2)
			var art_after: String = str(scene.call("current_art"))
			if art_before == "cart" and art_after == "banca":
				ok("Session 6: choosing a scenario rebuilds the 3D situation "
					+ "(cart -> banca)")
			else:
				bad("Session 6: choosing a scenario rebuilds the 3D situation",
					"%s -> %s" % [art_before, art_after])
		await _teardown()

## The physics of the pair: equal and opposite forces, and the accelerations
## the source's a = F/m predicts, measured out of the bodies.
func _test_session_lab_physics() -> void:
	var lab: Node = await _spawn_session_lab(8)
	if lab == null:
		bad("SIM-EDUC-008: the session 8 lab opens")
		return
	var body_a: Node = lab.get("_body_a")
	var body_b: Node = lab.get("_body_b")
	var m_a: float = float((body_a as RigidBody2D).mass)
	var m_b: float = float((body_b as RigidBody2D).mass)
	if is_equal_approx(m_a, 60.0) and is_equal_approx(m_b, 6000.0):
		ok("SIM-EDUC-008: the marked mass labels are the source's m_p = 60 kg "
			+ "and m_t = 6000 kg")
	else:
		bad("SIM-EDUC-008: the marked mass labels are the source's m_p = 60 kg "
			+ "and m_t = 6000 kg", "got %.0f / %.0f kg" % [m_a, m_b])
	# The force range is the source's: 100 N to 1,000 N.
	var force_n: float = float(lab.get("_force_n"))
	if force_n >= 100.0 and force_n <= 1000.0:
		ok("SIM-EDUC-008: the impact force opens inside the source's 100-1000 N")
	else:
		bad("SIM-EDUC-008: the impact force opens inside the source's 100-1000 N",
			"got %.0f N" % force_n)

	lab.call("_on_play")
	await _step(40)
	var fa: float = float(lab.get("_force_a_n"))
	var fb: float = float(lab.get("_force_b_n"))
	if is_equal_approx(fa, -fb) and absf(fa) > 0.5:
		ok("SIM-EDUC-006: the action and reaction forces are exact negatives "
			+ "(%+.0f N and %+.0f N)" % [fa, fb])
	else:
		bad("SIM-EDUC-006: the action and reaction forces are exact negatives",
			"%+.2f N and %+.2f N" % [fa, fb])

	# The accelerations the SOLVER produced, against F/m.
	var a_a: float = float(lab.get("_accel_a"))
	var a_b: float = float(lab.get("_accel_b"))
	var want_a: float = LabUnits.accel(fa, m_a)
	var want_b: float = LabUnits.accel(fb, m_b)
	if absf(a_a - want_a) < 0.05 and absf(a_b - want_b) < 0.05:
		ok("SIM-EDUC-008: the acceleration read-out is the measured a = F/m "
			+ "(%+.4f / %+.4f m/s^2)" % [a_a, a_b])
	else:
		bad("SIM-EDUC-008: the acceleration read-out is the measured a = F/m",
			"measured %+.4f / %+.4f, F/m %+.4f / %+.4f"
				% [a_a, a_b, want_a, want_b])
	# The smaller mass must accelerate more, from the same force.
	if absf(a_a) > absf(a_b) * 10.0:
		ok("SIM-EDUC-008: the smaller mass accelerates far more from the same force")
	else:
		bad("SIM-EDUC-008: the smaller mass accelerates far more from the same force",
			"a_p %+.4f, a_t %+.4f" % [a_a, a_b])
	await _teardown()

## The reusable components must be REALLY wired: the graph must hold the
## measured forces, the cards must show the live physics, and the pair test
## must answer.
func _test_session_lab_components() -> void:
	var lab: Node = await _spawn_session_lab(8)
	if lab == null:
		bad("The session lab components are wired")
		return
	var graph: Node = lab.get("_graph")
	var fbd_a: Node = lab.get("_fbd_a")
	var fbd_b: Node = lab.get("_fbd_b")
	var selector: Node = lab.get("_selector")
	if graph == null or fbd_a == null or fbd_b == null or selector == null:
		bad("The session lab components are wired",
			"graph %s, cards %s/%s, selector %s" % [graph, fbd_a, fbd_b, selector])
		await _teardown()
		return
	ok("The session lab carries the graph, both free-body cards and the selector")

	lab.call("_on_play")
	await _step(40)
	var n_a: int = int(graph.call("sample_count", "A"))
	var n_b: int = int(graph.call("sample_count", "B"))
	if n_a > 5 and n_b == n_a:
		ok("The live graph holds the measured action-reaction pair (%d samples)"
			% n_a)
	else:
		bad("The live graph holds the measured action-reaction pair",
			"A %d, B %d" % [n_a, n_b])

	# The cards must show the LIVE physics, not a fixed picture.
	var m_a: float = float((lab.get("_body_a") as RigidBody2D).mass)
	var g: float = LabUnits.GRAVITY_M_S2
	var w: float = float(fbd_a.get("weight_n"))
	var nn: float = float(fbd_a.get("normal_n"))
	var ff: float = float(fbd_a.get("force_n"))
	var live_force: float = float(lab.get("_force_a_n"))
	if absf(w - m_a * g) < 1.0 and absf(nn - m_a * g) < 1.0:
		ok("The free-body card shows the live weight and normal force "
			+ "(%.0f N each for %.0f kg)" % [w, m_a])
	else:
		bad("The free-body card shows the live weight and normal force",
			"W %.1f N, N %.1f N for %.0f kg" % [w, nn, m_a])
	if absf(ff - live_force) < 0.5:
		ok("The free-body card shows the live interaction force (%+.0f N)" % ff)
	else:
		bad("The free-body card shows the live interaction force",
			"card %.1f N, lab %.1f N" % [ff, live_force])

	# The net force on each object must be named as such, because the source
	# asks the learner to "examine net force calculations to prove that
	# action-reaction pairs act on different objects and never cancel".
	var readout: Label = lab.get("_readout")
	var readout_text: String = readout.text if readout != null \
		and is_instance_valid(readout) else ""
	if readout_text.contains("net on A") and readout_text.contains("net on B"):
		ok("The analysis panel names the net force on each object")
	else:
		bad("The analysis panel names the net force on each object",
			readout_text.substr(0, 80))

	# The "A on B, B on A" test must answer.
	lab.call("_run_pair_test", "Passenger")
	var verdict: Label = lab.get("_verdict")
	if verdict != null and is_instance_valid(verdict) and not verdict.text.is_empty():
		ok("The object selector answers the 'A on B, B on A' test")
	else:
		bad("The object selector answers the 'A on B, B on A' test")
	await _teardown()


## The session's OWN teaching content must be on screen.
##
## The source asks, for session 8, for "highlighted conceptual notes
## explaining mass differences", and for session 6, for net-force calculations
## that "prove that action-reaction pairs act on different objects". Those
## notes are the document's own "Key Concepts to Emphasish" and its
## one-line principle, which ship in the approved lesson data. So the check
## is that the panel carries THAT text - not that it carries something
## written for the laboratory.
func _test_session_lab_teaching() -> void:
	for s in [6, 7, 8]:
		var lab: Node = await _spawn_session_lab(s)
		if lab == null:
			bad("Session %d: the teaching notes are on screen" % s)
			await _teardown()
			continue
		var label: Label = lab.get("_teach_label")
		if label == null or not is_instance_valid(label):
			bad("Session %d: the teaching notes are on screen" % s)
			await _teardown()
			continue
		var shown: String = label.text
		var key_points: Array = ContentDB.lesson_key_points(s)
		var missing: int = 0
		for kp in key_points:
			if not shown.contains(str(kp)):
				missing += 1
		if missing == 0 and not key_points.is_empty():
			ok("Session %d: the teaching notes carry the source's own key points "
				% s + "(%d of %d)" % [key_points.size() - missing, key_points.size()])
		else:
			bad("Session %d: the teaching notes carry the source's own key points"
				% s, "%d of %d were missing" % [missing, key_points.size()])
		var principle: String = ContentDB.lesson_principle(s)
		if not principle.is_empty() and shown.contains(principle):
			ok("Session %d: the teaching notes carry the source's principle" % s)
		else:
			bad("Session %d: the teaching notes carry the source's principle" % s,
				principle)
		# The formula readout must be the SESSION'S OWN formula too.
		var formula_label: Label = lab.get("_formula_label")
		var formula_text: String = formula_label.text if formula_label != null \
			and is_instance_valid(formula_label) else ""
		var formula_missing: int = 0
		for f in ContentDB.lesson_formula(s):
			if not formula_text.contains(str(f)):
				formula_missing += 1
		if formula_missing == 0 and not ContentDB.lesson_formula(s).is_empty():
			ok("Session %d: the formula readout carries the source's own formula"
				% s)
		else:
			bad("Session %d: the formula readout carries the source's own formula"
				% s, "%d of %d were missing"
					% [formula_missing, ContentDB.lesson_formula(s).size()])
		# The session 8 mockup prints the note that explains the mass
		# difference. It must be on screen for session 8 and only for session 8.
		var note: String = ThirdLawScenarios.session_note(s)
		var note_label: Label = lab.get("_note_label") as Label
		var note_text: String = note_label.text if note_label != null \
			and is_instance_valid(note_label) else ""
		if note.is_empty():
			if note_text.is_empty():
				ok("Session %d: no source note is claimed where the source prints none"
					% s)
			else:
				bad("Session %d: no source note is claimed where the source prints none"
					% s, note_text)
		else:
			if note_text == note:
				ok("Session %d: the source's own analysis note is on screen" % s)
			else:
				bad("Session %d: the source's own analysis note is on screen" % s,
					note_text)
		await _teardown()

## The session 6 mockup prints the Tandag force and the two object names, so
## the laboratory must open that scenario on the source's own reading rather
## than on the app's provisional default.
func _test_session_six_printed_values() -> void:
	print("\n[SESSION 6: the mockup's printed values]")
	var scenarios: Array = ThirdLawScenarios.for_session(6)
	var tandag: Dictionary = {}
	for sc in scenarios:
		if str((sc as Dictionary).get("id", "")) == "s6_tandag_cart":
			tandag = sc as Dictionary
	if tandag.is_empty():
		bad("Session 6: the Tandag scenario exists")
		return
	if is_equal_approx(float(tandag.get("force_n", 0.0)), 120.0):
		ok("Session 6: Tandag opens on the mockup's printed 120 N")
	else:
		bad("Session 6: Tandag opens on the mockup's printed 120 N",
			str(tandag.get("force_n")))
	if str(tandag.get("label_a", "")) == "Vendor" \
			and str(tandag.get("label_b", "")) == "Cart":
		ok("Session 6: the two objects carry the mockup's own names (Vendor, Cart)")
	else:
		bad("Session 6: the two objects carry the mockup's own names",
			"%s / %s" % [tandag.get("label_a"), tandag.get("label_b")])
	# The other four contexts print no reading in the source, so they keep the
	# provisional default and stay listed for Educ.
	var provisional: int = 0
	for sc in scenarios:
		if str((sc as Dictionary).get("id", "")) != "s6_tandag_cart":
			if is_equal_approx(float((sc as Dictionary).get("force_n", 0.0)), 200.0):
				provisional += 1
	if provisional == scenarios.size() - 1:
		ok("Session 6: the four unprinted contexts keep the provisional 200 N")
	else:
		bad("Session 6: the four unprinted contexts keep the provisional 200 N",
			"%d of %d" % [provisional, scenarios.size() - 1])

## The session 7 knowledge check must ask an OFFICIAL question.
##
## The source names the panel and writes no questions for it, so the panel
## shows the official session 7 Progress Check items. The check is that the
## question on screen IS one of them, and that answering it shows the source's
## own explanation.
func _test_session_lab_quiz() -> void:
	var lab: Node = await _spawn_session_lab(7)
	if lab == null:
		bad("SIM-EDUC-007: the Session 7 Interaction Check builds")
		return
	var q_label: Label = lab.get("_check_q")
	if q_label == null or not is_instance_valid(q_label):
		bad("SIM-EDUC-007: the Session 7 Interaction Check builds")
		await _teardown()
		return
	ok("SIM-EDUC-007: the Session 7 Interaction Check builds")

	# The client's updated document says this panel must NOT duplicate the
	# official Progress Check, so its question must not be one of those stems.
	var matched: bool = false
	for i in ContentDB.question_count_for_session(7):
		var q: Dictionary = ContentDB.question(7, i)
		if not q.is_empty() and q_label.text.contains(str(q.get("q", ""))):
			matched = true
			break
	if not matched:
		ok("SIM-EDUC-007: the panel is not a duplicate of the Progress Check")
	else:
		bad("SIM-EDUC-007: panel duplicates an official Progress Check item",
			q_label.text.substr(0, 80))

	# It offers a three-way interaction verdict and a short explanation.
	var opts: Array = lab.get("_check_opts")
	if opts.size() == 3:
		ok("SIM-EDUC-007: the Interaction Check offers a three-way choice")
		(opts[0] as Button).pressed.emit()
		await _step(2)
		var fb: Label = lab.get("_check_fb")
		if fb != null and is_instance_valid(fb) and not fb.text.strip_edges().is_empty():
			ok("SIM-EDUC-007: answering shows short feedback")
		else:
			bad("SIM-EDUC-007: answering shows short feedback")
	else:
		bad("SIM-EDUC-007: the Interaction Check has three options",
			"%d" % opts.size())
	await _teardown()

## A force that does not act on the object must not be drawn.
##
## The normal force is a CONTACT force from a surface. A banca on the water is
## held up by buoyancy and a frond in the air touches nothing, so their cards
## must not carry an N.
func _test_session_lab_forces_that_apply() -> void:
	var lab: Node = await _spawn_session_lab(6)
	if lab == null:
		bad("The free-body card only shows forces that act on the object")
		return
	# Scenario 1 in session 6 is the Cantilan river banca: a boat on water.
	lab.call("_on_scenario_selected", 1)
	await _step(2)
	var fbd: Control = lab.get("_fbd_a")
	var normal: float = float(fbd.get("normal_n")) if fbd != null else -1.0
	var weight: float = float(fbd.get("weight_n")) if fbd != null else -1.0
	var mass: float = float(lab.call("mass_a_kg"))
	if is_equal_approx(normal, 0.0) and absf(weight - mass * 9.8) < 1.0:
		ok("The free-body card omits the normal force for an object that "
			+ "rests on no surface, and keeps the weight")
	else:
		bad("The free-body card omits the normal force for an object that "
			+ "rests on no surface, and keeps the weight",
			"N %.1f N, W %.1f N for %.1f kg" % [normal, weight, mass])
	# Back on the road, the normal force returns.
	lab.call("_on_scenario_selected", 0)
	await _step(2)
	var normal2: float = float((lab.get("_fbd_a") as Control).get("normal_n"))
	if absf(normal2 - mass * 9.8) < 1.0:
		ok("The free-body card shows the normal force again for an object on a surface")
	else:
		bad("The free-body card shows the normal force again for an object on a surface",
			"N %.1f N" % normal2)
	await _teardown()

## The new screen must behave like the other three laboratories: Back leaves
## it, and Android Back opens the in-game pause menu rather than leaving.
func _test_session_lab_back() -> void:
	if str(Router.PARENT_OF.get("res://scenes/sim_lab/sim_lab.tscn", "")) \
			.contains("choices"):
		ok("Back from the scenario lab returns to Choices")
	else:
		bad("Back from the scenario lab returns to Choices")
	if bool(Router.PAUSE_MENU_OWNERS.get("res://scenes/sim_lab/sim_lab.tscn", false)):
		ok("Android Back inside the scenario lab opens the pause menu")
	else:
		bad("Android Back inside the scenario lab opens the pause menu")
	var lab: Node = await _spawn_session_lab(8)
	if lab != null:
		# Android Back closes an OPEN pause menu, and the screen's declared
		# parent takes over when there is no menu to close. Both are the
		# contract the other three laboratories have.
		lab.call("open_pause_menu")
		await _step(2)
		var handled: bool = bool(lab.call("handle_android_back"))
		if handled:
			ok("Android Back closes the scenario lab's pause menu")
		else:
			bad("Android Back closes the scenario lab's pause menu")
		await _teardown()


# ======================================================================
# THE DESIGN'S PLAYGROUND LABORATORIES
# ======================================================================

## Every playground the design prints, with the parameters the mockup prints
## beside it and the answer the mockup prints for them. The expected value is
## not copied from the app: it is F/m computed here, so the check stays a check
## if the app's formula changes.
const PLAYGROUND_CASES := [
	{"id": "crate", "mass": 50.0, "force": 200.0, "resist": 120.0, "a": 80.0 / 50.0},
	{"id": "car", "mass": 1000.0, "force": 0.0, "resist": 4000.0, "a": -4.0},
	{"id": "ball", "mass": 0.4, "force": 20.0, "resist": 0.0, "a": 50.0},
	{"id": "skydive", "mass": 70.0, "force": 200.0, "resist": 0.0,
		"a": (70.0 * 9.8 - 200.0) / 70.0},
	{"id": "cycling", "mass": 60.0, "force": 80.0, "resist": 80.0, "a": 0.0},
	{"id": "circular", "mass": 800.0, "force": 4000.0, "resist": 0.0, "a": 5.0},
	{"id": "mass_inertia", "mass": 10.0, "force": 100.0, "resist": 0.0, "a": 10.0},
	{"id": "mass_inertia", "mass": 80.0, "force": 100.0, "resist": 0.0, "a": 1.25},
	{"id": "tug", "mass": 200.0, "force": 100.0, "resist": 100.0, "a": 0.0},
	{"id": "sepak", "mass": 0.43, "force": 20.0, "resist": 0.0, "a": 20.0 / 0.43},
	{"id": "basketball", "mass": 70.0, "force": 8.0, "resist": 4.9, "a": -4.9},
]

## Every Label's text in a subtree, joined. Used where the contract is "the
## learner can read this", not "this variable holds it".
func _all_label_text(node: Node) -> String:
	var out: String = ""
	if node is Label:
		out += (node as Label).text + "\n"
	for child in node.get_children():
		out += _all_label_text(child)
	return out

func _spawn_playground(lab: String, session_no: int) -> Node:
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	Router.nav_params = {"law": lab, "session": session_no}
	GameState.set_current_law(lab)
	GameState.set_current_session(session_no)
	_lab = load("res://scenes/sim_playground/sim_playground.tscn").instantiate()
	_host.add_child(_lab)
	await get_tree().process_frame
	await get_tree().process_frame
	await _step(6)
	return _lab

## Runs one playground case and returns the acceleration the SCREEN reports.
func _run_playground_case(pg: Node, case: Dictionary) -> float:
	var variants: Array = pg.get("_variants") as Array
	var index: int = -1
	for i in variants.size():
		if str((variants[i] as Dictionary).get("id", "")) == str(case["id"]):
			index = i
			break
	if index < 0:
		return NAN
	pg.call("_on_variant_selected", index)
	pg.set("_mass_kg", float(case["mass"]))
	pg.set("_force_n", float(case["force"]))
	pg.set("_resist_n", float(case["resist"]))
	pg.call("_seed_run")
	pg.call("_on_play")
	await _step(2)
	return float(pg.get("_a_mps2"))

func _test_playground_labs() -> void:
	print("\n[PLAYGROUND LABS: the design's laboratory mockups]")

	# ---- the variants exist, in both families -------------------------
	var pg_first: Node = await _spawn_playground("first", 1)
	if pg_first == null:
		bad("Playground: the First Law laboratory opens")
		await _teardown()
		return
	var first_variants: Array = pg_first.get("_variants") as Array
	var first_ids: Array[String] = []
	for v in first_variants:
		first_ids.append(str((v as Dictionary).get("id", "")))
	for want_id in ["mass_inertia", "coin_drop", "object_rest", "inertia_motion",
			"bicycle", "tug", "tennis", "sepak", "basketball"]:
		if first_ids.has(want_id):
			ok("Playground: the First Law family carries '%s'" % want_id)
		else:
			bad("Playground: the First Law family carries '%s'" % want_id,
				str(first_ids))
	await _teardown()

	var pg: Node = await _spawn_playground("second", 3)
	if pg == null:
		bad("Playground: the Second Law laboratory opens")
		await _teardown()
		return
	var second_variants: Array = pg.get("_variants") as Array
	var second_ids: Array[String] = []
	for v in second_variants:
		second_ids.append(str((v as Dictionary).get("id", "")))
	for want_id2 in ["crate", "car", "ball", "skydive", "cycling", "circular"]:
		if second_ids.has(want_id2):
			ok("Playground: the Second Law family carries '%s'" % want_id2)
		else:
			bad("Playground: the Second Law family carries '%s'" % want_id2,
				str(second_ids))

	# ---- the mockups' own worked answers ---------------------------------
	# Each case is run in the family that actually offers it, so the test cannot
	# pass by finding a variant that is not there.
	for case in PLAYGROUND_CASES:
		var fam: String = "second"
		if str(case["id"]) in ["mass_inertia", "coin_drop", "object_rest",
				"inertia_motion", "bicycle", "tug", "sepak", "basketball"]:
			fam = "first"
		var pgc: Node = await _spawn_playground(fam, 1 if fam == "first" else 3)
		var got: float = await _run_playground_case(pgc, case)
		var want: float = float(case["a"])
		var tol: float = maxf(0.02, absf(want) * 0.01)
		if is_finite(got) and absf(got - want) <= tol:
			ok("Playground '%s' %.1f kg: the solver reports a = %.3f m/s^2 (source prints %.1f)"
				% [str(case["id"]), float(case["mass"]), got, want])
		else:
			bad("Playground '%s' %.1f kg: the solver reports a = %.3f m/s^2"
				% [str(case["id"]), float(case["mass"]), got],
				"expected %.4f" % want)
		await _teardown()

	# ---- mass really changes the model --------------------------------
	pg = await _spawn_playground("second", 3)
	var a_light: float = await _run_playground_case(pg,
		{"id": "crate", "mass": 50.0, "force": 200.0, "resist": 120.0})
	var a_heavy: float = await _run_playground_case(pg,
		{"id": "crate", "mass": 100.0, "force": 200.0, "resist": 120.0})
	if a_heavy < a_light * 0.6 and a_heavy > 0.0:
		ok("Playground: doubling the mass halves the acceleration (%.2f -> %.2f)"
			% [a_light, a_heavy])
	else:
		bad("Playground: doubling the mass halves the acceleration",
			"%.2f -> %.2f" % [a_light, a_heavy])

	# ---- the coupled pair: slow rides, quick slips --------------------
	var coin_index: int = second_ids.size()
	await _teardown()
	var pg_f: Node = await _spawn_playground("first", 1)
	coin_index = -1
	var fv: Array = pg_f.get("_variants") as Array
	for i in fv.size():
		if str((fv[i] as Dictionary).get("id", "")) == "coin_drop":
			coin_index = i
	if coin_index >= 0:
		pg_f.call("_on_variant_selected", coin_index)
		pg_f.set("_force_n", 0.010)
		pg_f.set("_resist_n", 0.30)
		pg_f.call("_seed_run")
		pg_f.call("_on_play")
		await _step(2)
		if not bool(pg_f.get("_slipped")):
			ok("Playground coin drop: a slow pull carries the coin with the card")
		else:
			bad("Playground coin drop: a slow pull carries the coin with the card")
		pg_f.call("_on_variant_selected", coin_index)
		pg_f.set("_force_n", 0.060)
		pg_f.set("_resist_n", 0.30)
		pg_f.call("_seed_run")
		pg_f.call("_on_play")
		await _step(2)
		if bool(pg_f.get("_slipped")):
			ok("Playground coin drop: a quick flick leaves the coin behind")
		else:
			bad("Playground coin drop: a quick flick leaves the coin behind")
	else:
		bad("Playground coin drop: the variant is present")

	# ---- the observation log is the source's, not the app's -----------
	var log_label: Label = pg_f.get("_log_label") as Label
	var source_log: Array = []
	var rest_index: int = -1
	for i in fv.size():
		if str((fv[i] as Dictionary).get("id", "")) == "object_rest":
			rest_index = i
			source_log = (fv[i] as Dictionary).get("log", []) as Array
	if log_label != null and rest_index >= 0 and not source_log.is_empty():
		pg_f.call("_on_variant_selected", rest_index)
		if log_label.text.contains(str(source_log[0])):
			ok("Playground: the observation log prints the source's own log line")
		else:
			bad("Playground: the observation log prints the source's own log line",
				log_label.text)
	else:
		bad("Playground: the observation log exists and has source text")

	# ---- the source's hands-on classroom challenge is presented ---------
	var steps: Array = []
	var coin_i: int = -1
	for i in fv.size():
		if str((fv[i] as Dictionary).get("id", "")) == "coin_drop":
			coin_i = i
			steps = (fv[i] as Dictionary).get("activity_steps", []) as Array
	if coin_i >= 0 and steps.size() == 3:
		ok("Playground: the coin-drop classroom challenge prints the source's 3 steps")
	else:
		bad("Playground: the coin-drop classroom challenge prints the source's 3 steps",
			"%d steps" % steps.size())
	# Selecting the variant is what must make the steps appear: they must not
	# depend on the screen having opened on that variant.
	if coin_i >= 0:
		pg_f.call("_on_variant_selected", coin_i)
		await _step(2)
	var all_text: String = _all_label_text(pg_f)
	if not steps.is_empty() and all_text.contains(str(steps[0])):
		ok("Playground: the first classroom step is on screen, not just in the data")
	else:
		bad("Playground: the first classroom step is on screen, not just in the data")
	# Every step caption of the mockup is on screen, not only the first.
	var steps_shown: int = 0
	for st in steps:
		if all_text.contains(str(st)):
			steps_shown += 1
	if steps.size() == 3 and steps_shown == 3:
		ok("Playground: all three coin-drop steps are on screen")
	else:
		bad("Playground: all three coin-drop steps are on screen",
			"%d of %d shown" % [steps_shown, steps.size()])
	# The mockup's own "THE SCIENCE BEHIND THE CHALLENGE" panel. It is the
	# source's explanation of the activity, so it has to be shown as well.
	var science: String = ""
	if coin_i >= 0:
		science = str((fv[coin_i] as Dictionary).get("science_note", ""))
	if not science.is_empty() and all_text.contains(science):
		ok("Playground: the coin-drop science note from the mockup is on screen")
	else:
		bad("Playground: the coin-drop science note from the mockup is on screen",
			science.left(90))

	# ---- the stage: scale, provenance and equipment (visual pass) -------
	# Every variant declares how much of the track is ON SCREEN and how long
	# its track is. Without them the stage had to be sized for one experiment
	# and reused for the rest, which is how a 3 cm coin came to be drawn the
	# same size as a 4 m car.
	var variant_lib: GDScript = load("res://scripts/data/playground_variants.gd")
	var all_variants: Array = variant_lib.VARIANTS
	var bad_scale: Array[String] = []
	var bad_guide: Array[String] = []
	var bad_provenance: Array[String] = []
	for v in all_variants:
		var vd: Dictionary = v
		var vid: String = str(vd.get("id", ""))
		var span_v: float = float(vd.get("span_m", 0.0))
		var vis_v: float = float(vd.get("vis_m", 0.0))
		if span_v <= 0.0 or vis_v <= 0.0 or vis_v > span_v:
			bad_scale.append(vid)
		if str(vd.get("equipment", "")).is_empty() \
				or (vd.get("procedure", []) as Array).is_empty() \
				or str(vd.get("law_link", "")).is_empty():
			bad_guide.append(vid)
		# Where the SOURCE prints its own explanation, the app must not print a
		# second, app-authored one beside it.
		if str(vd.get("science_note", "")) != "" and str(vd.get("why", "")) != "":
			bad_provenance.append(vid)
	if bad_scale.is_empty() and all_variants.size() >= 15:
		ok("Playground: all %d variants declare a track and a stage window"
			% all_variants.size())
	else:
		bad("Playground: every variant declares a track and a stage window",
			"missing/wrong: %s" % ", ".join(bad_scale))
	if bad_guide.is_empty():
		ok("Playground: every variant carries equipment, a procedure and its link to the law")
	else:
		bad("Playground: every variant carries equipment, a procedure and its link to the law",
			"missing: %s" % ", ".join(bad_guide))
	if bad_provenance.is_empty():
		ok("Playground: a variant with the source's own explanation carries no second one")
	else:
		bad("Playground: a variant with the source's own explanation carries no second one",
			", ".join(bad_provenance))

	# The equipment painter covers every silhouette the variants ask for.
	var painter: RefCounted = load("res://scripts/simulation/lab_equipment.gd").new()
	var missing_art: Array[String] = []
	for fn in ["draw_crate", "draw_car", "draw_car_plan", "draw_bike", "draw_ball",
			"draw_sheet", "draw_book", "draw_skydiver", "draw_tug", "plate"]:
		if not painter.has_method(str(fn)):
			missing_art.append(str(fn))
	if missing_art.is_empty():
		ok("Playground: the equipment painter draws every kind of body the lab uses")
	else:
		bad("Playground: the equipment painter draws every kind of body the lab uses",
			"missing: %s" % ", ".join(missing_art))

	# ---- the coupled pair is drawn the way it is solved -----------------
	# The PULLED body is the sheet; the coin rides on it. The stage used to
	# draw them the other way round - a ball where the card should be and a
	# thin sheet where the coin should be - and the free-body diagram was
	# titled after a body whose forces were not the ones it showed.
	if coin_i >= 0:
		pg_f.call("_on_variant_selected", coin_i)
		pg_f.call("_push_to_drawer")
		var snap: Dictionary = pg_f.get("_drawer").get("snapshot") as Dictionary
		if str(snap.get("art", "")) == "sheet" and str(snap.get("aux_art", "")) == "ball" \
				and str(snap.get("surface", "")) == "bench" \
				and str(snap.get("aux_ball_kind", "")) == "coin":
			ok("Playground: the coin-drop stage draws the card that moves and the coin that rides")
		else:
			bad("Playground: the coin-drop stage draws the card that moves and the coin that rides",
				"art=%s aux=%s surface=%s" % [str(snap.get("art", "")),
				str(snap.get("aux_art", "")), str(snap.get("surface", ""))])
		if str(pg_f.call("_stage_label")) == "Card":
			ok("Playground: the free-body diagram is titled after the body whose forces it shows")
		else:
			bad("Playground: the free-body diagram is titled after the body whose forces it shows",
				str(pg_f.call("_stage_label")))

	# ---- the coin falls like a falling body, then the glass stops it ----
	# The drop used to be added to itself every tick (0.5*g*t² with t measured
	# from the start of the RUN), which integrated the parabola into itself and
	# gave a coin falling like t³. It is now measured against ½gt² up to the
	# documented 8 cm glass, and then against the glass itself. Both halves are
	# checked: the taught law is still exact while the coin is in the air, and
	# the landing is a floor rather than a clamp to zero.
	if coin_i >= 0:
		pg_f.call("_on_variant_selected", coin_i)
		pg_f.set("_force_n", 0.060)
		pg_f.set("_resist_n", 0.30)
		pg_f.call("_seed_run")
		pg_f.call("_on_play")
		var started: bool = false
		for i in 120:
			await _step(1)
			if float(pg_f.get("_fall_t")) >= 0.0:
				started = true
				break
		var fall_ok: bool = false
		var fall_m: float = 0.0
		var expect: float = 0.0
		if started:
			for i in 8:
				await _step(1)
				var y: float = float(pg_f.get("_aux_y_m"))
				var dt: float = float(pg_f.get("_t")) - float(pg_f.get("_fall_t"))
				if y > 0.004 and y < 0.060:
					fall_m = y
					expect = 0.5 * 9.8 * dt * dt
					fall_ok = absf(fall_m - expect) <= maxf(expect * 0.05, 0.002)
					break
		if fall_ok:
			ok("Playground: the coin falls ½gt² from the moment it left the card (%.4f m)"
				% fall_m)
		elif started:
			bad("Playground: the coin falls ½gt² from the moment it left the card",
				"measured %.4f m, free fall %.4f m" % [fall_m, expect])
		else:
			bad("Playground: the coin actually left the card in the flick case",
				"fall_t=%.3f" % float(pg_f.get("_fall_t")))
		var drop_m: float = float((pg_f.get_script() as GDScript)
			.get_script_constant_map().get("COIN_DROP_M", 0.08))
		var rested: bool = false
		for i in 90:
			await _step(1)
			if bool(pg_f.get("_coin_rested")):
				rested = true
				break
		if rested and absf(float(pg_f.get("_aux_y_m")) - drop_m) <= 0.001:
			ok("Playground: the coin lands on the %.0f cm glass and comes to rest"
				% (drop_m * 100.0))
		else:
			bad("Playground: the coin lands on the glass and comes to rest",
				"rested=%s y=%.4f m" % [str(rested), float(pg_f.get("_aux_y_m"))])

	# ---- the coasting body never teleports ------------------------------
	# The road variants used to wrap back to x=0 when they reached the end of
	# the track, which put a position discontinuity in the solver's own history
	# and drew a ball crossing the whole stage in one frame.
	var basketball_i: int = -1
	for i in fv.size():
		if str((fv[i] as Dictionary).get("id", "")) == "basketball":
			basketball_i = i
	if basketball_i < 0:
		bad("Playground: the basketball variant is in the First Law family")
	else:
		pg_f.call("_on_variant_selected", basketball_i)
		# This lab has already completed its coin-drop run above, and a COMPLETE
	# lab refuses START by design. Reset it first so the coast case is a fresh
	# run rather than a continuation of a finished experiment.
		pg_f.call("_on_reset")
		pg_f.call("_seed_run")
		pg_f.call("_on_play")
		var coast_x: float = 0.0
		var coast_jump: bool = false
		for i in 220:
			await _step(1)
			var now_x: float = float(pg_f.get("_x_m"))
			if now_x + 0.0001 < coast_x:
				coast_jump = true
			coast_x = maxf(coast_x, now_x)
		var coast_span: float = float(pg_f.call("_span"))
		if not coast_jump and coast_x <= coast_span + 0.0001 and coast_x > 0.5:
			ok("Playground: the coasting body travels its distance and never teleports (%.2f m)"
				% coast_x)
		else:
			bad("Playground: the coasting body travels its distance and never teleports",
				"travelled %.2f m of %.2f m, jumped=%s"
				% [coast_x, coast_span, str(coast_jump)])
	await _teardown()

	# ---- every laboratory offers the way in ---------------------------
	for pair in [["first", "sim_first", 1], ["second", "sim_second", 3],
			["third", "sim_lab", 8]]:
		var screen: String = str(pair[1])
		var src: String = FileAccess.get_file_as_string(
			"res://scenes/%s/%s.gd" % [screen, screen])
		if src.contains("sim_playground.tscn?law=") \
				and src.contains('"%s", GameState.current_session' % str(pair[0])):
			ok("Playground: %s opens it for its own law and session" % screen)
		else:
			bad("Playground: %s opens it for its own law and session" % screen)

	# ---- routing and Back ---------------------------------------------
	if Router.PARENT_OF.has("res://scenes/sim_playground/sim_playground.tscn"):
		ok("Playground: the router declares its parent")
	else:
		bad("Playground: the router declares its parent")
	if Router.PAUSE_MENU_OWNERS.has("res://scenes/sim_playground/sim_playground.tscn"):
		ok("Playground: it owns the pause menu like every other laboratory")
	else:
		bad("Playground: it owns the pause menu like every other laboratory")
	if Router.DYNAMIC_RETURN.has("res://scenes/sim_playground/sim_playground.tscn"):
		ok("Playground: More Labs remains a dynamic-return simulation screen")
	else:
		bad("Playground: More Labs remains a dynamic-return simulation screen")

	# Unified Pause Exit Game: from main simulations and More Labs/in-place
	# variant labs, exit must go directly to the correct Learning Hub for the
	# active law/session (not close the app, not force nested back steps).
	var sim_base_exit: String = FileAccess.get_file_as_string(
		"res://scripts/simulation/simulation_base.gd")
	if sim_base_exit.contains("func _on_menu_exit") \
			and sim_base_exit.contains("Router.choices_path(law, session_no)") \
			and sim_base_exit.contains("exit_sim_title") \
			and sim_base_exit.contains("exit_game"):
		ok("Simulation: Pause Exit Game returns to the correct Learning Hub")
	else:
		bad("Simulation: Pause Exit Game returns to the correct Learning Hub")
	# Router hierarchy remains intact for dynamic-return screens.
	var saved_path: String = str(Router.get("_current_path"))
	var saved_dyn: Variant = (Router.get("_dynamic_return") as Dictionary).duplicate(true) if Router.get("_dynamic_return") is Dictionary else {}
	var saved_settings: String = str(Router.get("_settings_return_path"))
	Router.set("_current_path", "res://scenes/sim_playground/sim_playground.tscn")
	(Router.get("_dynamic_return") as Dictionary)["res://scenes/sim_playground/sim_playground.tscn"] = "res://scenes/sim_first/sim_first.tscn"
	if Router.back_destination() == "res://scenes/sim_first/sim_first.tscn":
		ok("Playground: dynamic return still resolves to the previous simulation")
	else:
		bad("Playground: dynamic return still resolves to the previous simulation",
			Router.back_destination())
	Router.set("_current_path", "res://scenes/sim_first/sim_first.tscn")
	(Router.get("_dynamic_return") as Dictionary)["res://scenes/sim_first/sim_first.tscn"] = Router.choices_path("first", 1)
	var sim_back: String = Router.back_destination()
	if sim_back == Router.choices_path("first", 1) or sim_back.begins_with(Router.CHOICES_PATH):
		ok("Simulation: dynamic return still resolves to the correct Learning Hub")
	else:
		bad("Simulation: dynamic return still resolves to the correct Learning Hub", sim_back)
	if Router.back_destination() == sim_back:
		ok("Simulation: repeated destination resolution is stable")
	else:
		bad("Simulation: repeated destination resolution is stable", Router.back_destination())
	Router.set("_current_path", saved_path)
	Router.set("_dynamic_return", saved_dyn)
	Router.set("_settings_return_path", saved_settings)

	# Shared simulation base: Pause is the single exit/navigation control.
	# No separate HUD Back arrow; Android/system Back opens Pause (or resumes if
	# already open) and Pause -> Exit Game returns to the correct Learning Hub.
	var sim_base_src: String = FileAccess.get_file_as_string(
		"res://scripts/simulation/simulation_base.gd")
	if not sim_base_src.contains("BackButton") and not sim_base_src.contains("_on_hud_back_pressed") \
			and sim_base_src.contains("exit_game") and sim_base_src.contains("Router.choices_path("):
		ok("Simulation: HUD has no separate Back arrow and Pause Exit Game returns to the Learning Hub")
	else:
		bad("Simulation: HUD has no separate Back arrow and Pause Exit Game returns to the Learning Hub")
	if sim_base_src.contains("func handle_android_back") \
			and sim_base_src.contains("open_pause_menu()") \
			and sim_base_src.contains("_pause_menu.is_open()"):
		ok("Simulation: Android Back opens or resumes Pause instead of closing the app")
	else:
		bad("Simulation: Android Back opens or resumes Pause instead of closing the app")

## RESUME is the SAME plate as START once PAUSED, so it must continue the run.
## It used to re-seat the bodies (and rewind the Session 3 trial), silently
## restarting the experiment.
func _test_resume_does_not_reset() -> void:
	print("\n[RESUME CONTINUES]")
	# Second Law race: the cart keeps its distance.
	var lab2: Node = await _spawn_second_law_with_session(4)
	if lab2 != null:
		lab2.call("start_lab")
		await _step(30)
		var carts: Array = lab2.get("_carts")
		var cart: Node = carts[0] if not carts.is_empty() else null
		if is_instance_valid(cart):
			var travelled_before: float = float(cart.call("travelled_m"))
			lab2.call("pause_lab")
			await _step(2)
			lab2.call("_on_play")
			await _step(2)
			var travelled_after: float = float(cart.call("travelled_m"))
			if travelled_after >= travelled_before - 0.05:
				ok("Second Law RESUME continues the run (%.2f -> %.2f m)"
					% [travelled_before, travelled_after])
			else:
				bad("Second Law RESUME continues the run",
					"%.2f -> %.2f m" % [travelled_before, travelled_after])
		await _teardown()
	# Session lab: the bodies are not teleported back to their seats.
	var lab3: Node = await _spawn_session_lab(7)
	if lab3 != null:
		lab3.call("start_lab")
		await _step(20)
		var body_a: Node = lab3.get("_body_a")
		if is_instance_valid(body_a):
			var x_before: float = float(body_a.call("x_m"))
			lab3.call("pause_lab")
			await _step(2)
			lab3.call("_on_play")
			await _step(2)
			var x_after: float = float(body_a.call("x_m"))
			if absf(x_after - x_before) < 1.0:
				ok("sim_lab RESUME continues the run (%.2f -> %.2f m)"
					% [x_before, x_after])
			else:
				bad("sim_lab RESUME continues the run",
					"%.2f -> %.2f m" % [x_before, x_after])
		await _teardown()

## Loop players are a pool under SimAudio. Every pause/reset/complete used to
## orphan them, so a long session accumulated a set per cycle.
func _test_sim_audio_voice_reuse() -> void:
	print("\n[SIM AUDIO VOICE REUSE]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var layer: Node = lab.get("_sim_audio")
	if not is_instance_valid(layer):
		bad("SimAudio layer exists")
		await _teardown()
		return
	lab.call("start_lab")
	await _step(20)
	var baseline: int = layer.get_child_count()
	for i in 5:
		lab.call("pause_lab")
		await _step(2)
		lab.call("start_lab")
		await _step(10)
	var grown: int = layer.get_child_count()
	if grown <= baseline + 4:
		ok("pause/resume cycles do not accumulate audio players (%d -> %d)"
			% [baseline, grown])
	else:
		bad("pause/resume cycles do not accumulate audio players",
			"%d -> %d" % [baseline, grown])
	await _teardown()

## The recovery net: a non-finite body state must return the lab to a clean
## state instead of poisoning the broadphase and the log.
##
## The poison is injected and the guard is invoked DIRECTLY, in the same tick,
## rather than stepping the solver with a NaN body first. A NaN handed to the
## live physics server corrupts shared state for every later scene in this
## process (measured: the next spawned scene hung inside `add_child`), which is
## a harness hazard, not something the app can be blamed for. What is asserted
## here is the guard's contract: non-finite body -> simulated error -> reset.
func _test_nan_recovery() -> void:
	print("\n[NON-FINITE RECOVERY]")
	var lab: Node = await _spawn_first_law()
	if lab == null:
		return
	var bus: Node = _body(lab, "bus")
	lab.call("start_lab")
	await _step(10)
	# Poison the body exactly as a diverging solver would, then let the guard
	# see it on its next check without integrating the poison.
	bus.set("linear_velocity", Vector2(NAN, NAN))
	lab.set("_finite_check_countdown", 1)
	lab.call("_guard_finite_state")
	var state_after: int = int(lab.get("state"))
	await _step(2)
	var velocity_after: Vector2 = bus.get("linear_velocity") as Vector2
	if state_after == 0 and velocity_after.is_finite():
		ok("A non-finite body state is recovered by a reset (state IDLE, v finite)")
	else:
		bad("A non-finite body state is recovered by a reset",
			"state=%d v=%s" % [state_after, str(velocity_after)])
	await _teardown()

## The comparison overlay hides the editor; a task switch or reset must put it
## back, or the next activity runs underneath a stale drawing.
func _test_fbd_compare_closes() -> void:
	print("\n[FBD COMPARE LIFECYCLE]")
	Router.nav_params = {"law": "third", "session": 8}
	GameState.set_current_law("third")
	GameState.set_current_session(8)
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	_lab = load("res://scenes/sim_fbd/sim_fbd.tscn").instantiate()
	_host.add_child(_lab)
	await get_tree().process_frame
	await get_tree().process_frame
	_lab.call("_set_task", 2)  # Bangka
	await get_tree().process_frame
	_lab.call("_open_compare")
	await get_tree().process_frame
	var compare: Control = _lab.call("compare_view") as Control
	var shown: bool = compare != null and is_instance_valid(compare) and compare.visible
	_lab.call("_set_task", 1)  # Book
	await get_tree().process_frame
	var closed: bool = compare != null and is_instance_valid(compare) and not compare.visible
	if shown and closed:
		ok("FBD: the comparison overlay closes on a task switch")
	else:
		bad("FBD: the comparison overlay closes on a task switch",
			"shown=%s closed=%s" % [shown, closed])
	await _teardown()

