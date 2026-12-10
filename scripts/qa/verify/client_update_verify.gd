extends Node

## ============================================================================
## CLIENT SIMULATION UPDATE - behavioural verification
## ============================================================================
##
##   godot --headless --path <project> --client-verify
##
## This harness measures the three NEW laboratories and the Session 7 panel
## against the client's written requirements:
##
##   - sessions 3-5 route to the playground, and its four activities produce
##     the acceleration F/m says they should
##   - session 6's three activities produce the net forces and accelerations
##     their own models define
##   - session 8's FBD checker accepts a physically correct diagram, rejects a
##     wrong direction, a missing force, an unequal balanced pair, and both
##     members of an action-reaction pair on one card
##   - session 7's Interaction Check is its own item set, not the Progress Check
##   - the original scenes still exist and the old law-level routes are intact
##
## Physics is stepped by calling each lab's own `_simulate(DT)`, so the check
## measures the same code the learner's run uses. Nothing here draws, and
## nothing here depends on wall-clock time.

const DT := 1.0 / 60.0
const TOL_ACCEL := 0.02
const TOL_SPEED := 0.03

var _passed: int = 0
var _fails: Array[String] = []

func _ready() -> void:
	var args: Array = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	if "--client-verify" not in args:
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

func near(actual: float, expected: float, tol: float) -> bool:
	return absf(actual - expected) <= tol

func _run() -> void:
	print("\nCLIENT SIMULATION UPDATE")
	_test_routing()
	await _test_motion_playground()
	await _test_session_six()
	await _test_fbd_checker()
	_test_session_seven_items()
	print("\n  %d passed, %d failed" % [_passed, _fails.size()])
	if not _fails.is_empty():
		print("  FAILURES:")
		for f in _fails:
			print("   - ", f)
	get_tree().quit(1 if not _fails.is_empty() else 0)

# ------------------------------------------------------------------ routing

func _test_routing() -> void:
	var cases := {
		"second:3": "res://scenes/sim_motion/sim_motion.tscn",
		"second:4": "res://scenes/sim_motion/sim_motion.tscn",
		"second:5": "res://scenes/sim_motion/sim_motion.tscn",
		"third:6": "res://scenes/sim_third_six/sim_third_six.tscn",
		"third:7": "res://scenes/sim_lab/sim_lab.tscn",
		"third:8": "res://scenes/sim_fbd/sim_fbd.tscn",
	}
	for key in cases.keys():
		var parts: PackedStringArray = str(key).split(":")
		var got: String = ContentDB.sim_scene_for(parts[0], int(parts[1]))
		if got == str(cases[key]):
			ok("route %s -> %s" % [key, got.get_file()])
		else:
			bad("route %s" % key, "got %s, want %s" % [got, cases[key]])
	# The original law-level routes and scenes are untouched.
	if ContentDB.sim_scene_for("second", 0) == "res://scenes/sim_second/sim_second.tscn":
		ok("Session 0 still opens the original sim_second")
	else:
		bad("sim_second fallback lost")
	for path in ["res://scenes/sim_second/sim_second.tscn",
			"res://scenes/sim_lab/sim_lab.tscn",
			"res://scenes/sim_third/sim_third.tscn"]:
		if ResourceLoader.exists(path):
			ok("existing scene retained: %s" % path.get_file())
		else:
			bad("existing scene missing", path)
	for path in ["res://scenes/sim_motion/sim_motion.tscn",
			"res://scenes/sim_third_six/sim_third_six.tscn",
			"res://scenes/sim_fbd/sim_fbd.tscn"]:
		if AudioManager.MUSIC_BY_PATH.has(path):
			ok("music mapped: %s" % path.get_file())
		else:
			bad("no music mapping", path)

# ------------------------------------------------------------------ sessions 3-5

func _test_motion_playground() -> void:
	var lab: Node = load("res://scenes/sim_motion/sim_motion.tscn").instantiate()
	add_child(lab)
	await get_tree().process_frame
	if lab.get("_stage_draw") == null:
		bad("Sessions 3-5 stage did not build")
	else:
		ok("Sessions 3-5 playground boots with its stage")

	# 1. F = ma cart: 50 N on 10 kg on a smooth floor is exactly 5 m/s^2.
	lab.call("_set_mode", 3)
	await get_tree().process_frame
	lab.set("_cart_force", 50.0)
	lab.set("_cart_mass", 10.0)
	lab.set("_cart_floor", 0)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var a_cart: float = float(lab.get("_cart_a"))
	var v_cart: float = float(lab.get("_cart_v"))
	if near(a_cart, 5.0, TOL_ACCEL) and near(v_cart, 2.5, TOL_SPEED):
		ok("Second Law cart: 50 N / 10 kg -> a = %.3f m/s²" % a_cart)
	else:
		bad("Second Law cart acceleration", "a=%.3f v=%.3f, want a=5.0" % [a_cart, v_cart])

	# 2. Car: 40 N on 20 kg on ice (mu 0) is 2 m/s^2.
	lab.call("_set_mode", 0)
	await get_tree().process_frame
	lab.set("_car_force", 40.0)
	lab.set("_car_surface", 0)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var a_car: float = float(lab.get("_car_a"))
	if near(a_car, 2.0, TOL_ACCEL):
		ok("Car on ice: 40 N / 20 kg -> a = %.3f m/s²" % a_car)
	else:
		bad("Car acceleration", "got %.3f, want 2.0" % a_car)

	# 3. Friction really opposes: 100 N on the 0.28 surface gives
	#    (100 - 0.28*20*9.8)/20 = 2.256 m/s^2.
	lab.set("_car_force", 100.0)
	lab.set("_car_surface", 3)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var a_rough: float = float(lab.get("_car_a"))
	var expect_rough: float = (100.0 - 0.28 * 20.0 * 9.8) / 20.0
	if near(a_rough, expect_rough, TOL_ACCEL):
		ok("Car on a rough road: a = %.3f m/s² (friction included)" % a_rough)
	else:
		bad("Car friction", "got %.3f, want %.3f" % [a_rough, expect_rough])

	# 3b. Object mass is real, not decorative: the same 40 N on a 40 kg heavy
	# load accelerates at half the rate, and friction scales with mass too.
	lab.set("_car_force", 40.0)
	lab.set("_car_surface", 0)
	lab.set("_car_mass", 40.0)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var a_heavy: float = float(lab.get("_car_a"))
	lab.set("_car_mass", 20.0)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var a_light: float = float(lab.get("_car_a"))
	if near(a_heavy, 1.0, TOL_ACCEL) and near(a_light, 2.0, TOL_ACCEL) and a_heavy < a_light:
		ok("Car mass is real physics: 40 N -> a=%.3f (40 kg) vs a=%.3f (20 kg)" % [a_heavy, a_light])
	else:
		bad("Car mass not applied", "heavy=%.3f light=%.3f" % [a_heavy, a_light])
	# Friction scales with mass on a rough surface.
	lab.set("_car_force", 200.0)
	lab.set("_car_surface", 3)
	lab.set("_car_mass", 40.0)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var a_rough_heavy: float = float(lab.get("_car_a"))
	var expect_heavy: float = (200.0 - 0.28 * 40.0 * 9.8) / 40.0
	if near(a_rough_heavy, expect_heavy, TOL_ACCEL):
		ok("Car friction scales with mass: a = %.3f m/s² at 40 kg" % a_rough_heavy)
	else:
		bad("Car mass-scaled friction", "got %.3f, want %.3f" % [a_rough_heavy, expect_heavy])
	lab.set("_car_mass", 20.0)

	# 4. Circular: v = 2, r = 1 -> a_c = v^2/r = 4.
	lab.call("_set_mode", 1)
	await get_tree().process_frame
	lab.set("_cir_speed", 2.0)
	lab.set("_cir_radius", 1.0)
	lab.call("_reset_sim")
	lab.call("_simulate", DT)
	var a_circ: float = float(lab.get("_cir_a"))
	if near(a_circ, 4.0, TOL_ACCEL):
		ok("Circular motion: v=2, r=1 -> a_c = %.2f m/s²" % a_circ)
	else:
		bad("Centripetal acceleration", "got %.2f, want 4.0" % a_circ)

	# 5. Balanced forces: 100 left (pushes rightward), 50 right (pushes
	# leftward), 10 kg -> net +50 (rightward) -> a = +5 m/s^2.
	lab.call("_set_mode", 2)
	await get_tree().process_frame
	lab.set("_bal_left", 100.0)
	lab.set("_bal_right", 50.0)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var a_bal: float = float(lab.get("_bal_a"))
	var net_bal: float = float(lab.get("_bal_net"))
	# Reconciliation: this activity's net uses the same 10 kg constant.
	if near(a_bal, 5.0, TOL_ACCEL) and near(net_bal, 50.0, 0.5):
		ok("Unbalanced forces: net %+0.f N on 10 kg -> a = %.2f m/s²" % [net_bal, a_bal])
	else:
		bad("Unbalanced forces", "net=%.1f a=%.2f" % [net_bal, a_bal])

	# 6. Balanced pair: equal forces -> zero net and no motion at all.
	lab.set("_bal_left", 50.0)
	lab.set("_bal_right", 50.0)
	lab.call("_reset_sim")
	for i in 30:
		lab.call("_simulate", DT)
	var v_bal: float = float(lab.get("_bal_v"))
	if absf(float(lab.get("_bal_net"))) < 0.01 and absf(v_bal) < 0.001:
		ok("Balanced forces: equal pulls leave the crate at rest")
	else:
		bad("Balanced forces moved the crate", "net=%.2f v=%.3f" % [
			float(lab.get("_bal_net")), v_bal])

	# 6b. The balance net readout follows the sliders BEFORE start.
	lab.set("_bal_left", 80.0)
	lab.set("_bal_right", 20.0)
	lab.call("_refresh")
	if near(float(lab.get("_bal_net")), 60.0, 0.5):
		ok("Balanced forces: net readout follows the sliders before START")
	else:
		bad("balance stale net", "net=%.1f" % float(lab.get("_bal_net")))

	# 6c. Friction opposes motion: a moving cart with no applied force
	# decelerates to a stop instead of reversing through zero.
	lab.call("_set_mode", 3)
	await get_tree().process_frame
	lab.set("_cart_floor", 2)
	lab.set("_cart_mass", 10.0)
	lab.set("_cart_force", 0.0)
	lab.set("_cart_v", 2.0)
	lab.set("_cart_x", 5.0)
	for i in 180:
		lab.call("_simulate", DT)
	var v_stop: float = float(lab.get("_cart_v"))
	var x_stop: float = float(lab.get("_cart_x"))
	if absf(v_stop) < 0.01 and x_stop >= 4.99 and x_stop < 5.9:
		ok("Cart friction: decelerates to a stop without reversing (x=%.2f)" % x_stop)
	else:
		bad("cart friction stop", "v=%.3f x=%.2f" % [v_stop, x_stop])

	# 6d. A completed cart run records one investigation trial (net force).
	lab.set("_cart_trial_recorded", false)
	lab.set("_cart_floor", 0)
	lab.set("_cart_force", 50.0)
	lab.set("_cart_mass", 10.0)
	lab.set("_cart_v", 1.0)
	lab.set("_cart_x", 14.9)
	for i in 30:
		lab.call("_simulate", DT)
	var trials: Array = lab.get("_cart_trials") as Array
	if trials.size() == 1 and near(float((trials[0] as Dictionary)["force"]), 50.0, 0.5):
		ok("Cart investigation: completed run records one Fnet/accel trial")
	else:
		bad("cart trial recording", "trials=%d" % trials.size())

	# 7. Completion is reachable and recorded.
	lab.call("_set_mode", 3)
	await get_tree().process_frame
	lab.set("_cart_x", 14.9999)
	for i in 3:
		lab.call("_simulate", DT)
	if int(lab.get("state")) == 3:
		ok("Second Law cart reaches COMPLETE at 15 m")
	else:
		bad("cart completion", "state=%s" % str(lab.get("state")))
	lab.call("_mark_complete")
	if "second" in GameState.completed_simulations:
		ok("simulation completion recorded for the Second Law route")
	else:
		bad("completion not recorded")

	lab.queue_free()
	await get_tree().process_frame

# ------------------------------------------------------------------ session 6

func _test_session_six() -> void:
	var lab: Node = load("res://scenes/sim_third_six/sim_third_six.tscn").instantiate()
	add_child(lab)
	await get_tree().process_frame
	if lab.get("_stage_draw") == null:
		bad("Session 6 stage did not build")
	else:
		ok("Session 6 lab boots with its three-activity stage")

	# Kariton: 20 N on 20 kg with mu 0.06 -> a = (20 - 11.76)/20 = 0.412.
	lab.call("_set_mode", 0)
	await get_tree().process_frame
	lab.set("_kart_force", 20.0)
	lab.set("_kart_heavy", false)
	lab.call("_reset_sim")
	for i in 60:
		lab.call("_simulate", DT)
	var v_k: float = float(lab.get("_kart_v"))
	var a_expected: float = (20.0 - 0.06 * 20.0 * 9.8) / 20.0
	if near(v_k, a_expected, TOL_SPEED):
		ok("Kariton: 20 N on 20 kg -> v(1 s) = %.3f m/s" % v_k)
	else:
		bad("Kariton speed", "got %.3f, want %.3f" % [v_k, a_expected])

	# Heavy load for the SAME push accelerates less. 35 N is used because 20 N
	# cannot overcome the heavy cart's own rolling friction - which is itself a
	# true result, checked separately below.
	lab.set("_kart_force", 35.0)
	lab.call("_reset_sim")
	for i in 60:
		lab.call("_simulate", DT)
	var v_light35: float = float(lab.get("_kart_v"))
	lab.set("_kart_heavy", true)
	lab.call("_reset_sim")
	for i in 60:
		lab.call("_simulate", DT)
	var v_heavy: float = float(lab.get("_kart_v"))
	if v_heavy < v_light35 * 0.9 and v_heavy > 0.0:
		ok("Kariton: the heavy load accelerates less (%.3f < %.3f m/s)" % [v_heavy, v_light35])
	else:
		bad("Kariton load comparison", "light=%.3f heavy=%.3f" % [v_light35, v_heavy])
	# And the documented teaching outcome: 20 N cannot shift the heavy cart.
	lab.set("_kart_force", 20.0)
	lab.call("_reset_sim")
	for i in 60:
		lab.call("_simulate", DT)
	if absf(float(lab.get("_kart_v"))) < 0.001:
		ok("Kariton: 20 N cannot overcome the heavy load's friction")
	else:
		bad("heavy load moved on 20 N", str(lab.get("_kart_v")))

	# Tug: A (left) 90 N vs B (right) 60 N on an 80 kg system. A pulls the
	# rope LEFT, so the rope accelerates toward A: a = (60-90)/80 = -0.375.
	lab.call("_set_mode", 1)
	await get_tree().process_frame
	lab.set("_a_force", 30.0)
	lab.set("_a_count", 3)
	lab.set("_b_force", 30.0)
	lab.set("_b_count", 2)
	lab.call("_reset_sim")
	for i in 60:
		lab.call("_simulate", DT)
	var v_rope: float = float(lab.get("_rope_v"))
	if near(v_rope, -30.0 / 80.0, TOL_SPEED):
		ok("Tug-of-War: A 90 N vs B 60 N -> v(1 s) = %.3f m/s (toward A)" % v_rope)
	else:
		bad("Tug-of-War speed", "got %.3f, want -0.375" % v_rope)

	# Bangka: 120 N -> boat 0.60 m/s^2, student 2.00 m/s^2, opposite ways.
	lab.call("_set_mode", 2)
	await get_tree().process_frame
	lab.set("_bangka_force", 120.0)
	lab.set("_boat_load", 1)
	lab.set("_bangka_right", true)
	lab.call("_reset_sim")
	for i in 60:
		lab.call("_simulate", DT)
	var v_boat: float = float(lab.get("_boat_v"))
	var v_stud: float = float(lab.get("_stud_v"))
	if near(absf(v_boat), 0.6, TOL_SPEED) and near(absf(v_stud), 2.0, TOL_SPEED) \
			and signf(v_boat) != signf(v_stud):
		ok("Bangka: 120 N -> boat %.2f m/s, student %.2f m/s, opposite" % [
			v_boat, v_stud])
	else:
		bad("Bangka separation", "boat=%.3f student=%.3f" % [v_boat, v_stud])

	lab.call("_mark_complete")
	if "third" in GameState.completed_simulations:
		ok("Session 6 completion recorded")
	else:
		bad("Session 6 completion not recorded")

	lab.queue_free()
	await get_tree().process_frame

# ------------------------------------------------------------------ session 8

func _test_fbd_checker() -> void:
	var lab: Node = load("res://scenes/sim_fbd/sim_fbd.tscn").instantiate()
	add_child(lab)
	await get_tree().process_frame
	var editor = lab.get("_editor")
	if editor == null:
		bad("FBD editor did not build")
		lab.queue_free()
		return
	ok("Session 8 FBD editor boots")

	var cart_expect: Array = lab.call("_cart_expectations")
	var correct := [
		{"label": "Fpush", "dir": Vector2.RIGHT, "length": 90.0, "attached": true},
		{"label": "Ffriction", "dir": Vector2.LEFT, "length": 40.0, "attached": true},
		{"label": "FN", "dir": Vector2.UP, "length": 80.0, "attached": true},
		{"label": "Fg", "dir": Vector2.DOWN, "length": 80.0, "attached": true},
	]
	var problems: Array = lab.call("_check_arrows", correct, cart_expect)
	if problems.is_empty():
		ok("FBD checker accepts a correct cart diagram")
	else:
		bad("correct cart diagram rejected", str(problems))

	# Wrong direction.
	var wrong := correct.duplicate(true)
	(wrong[1] as Dictionary)["dir"] = Vector2.RIGHT
	problems = lab.call("_check_arrows", wrong, cart_expect)
	if not problems.is_empty():
		ok("FBD checker rejects Ffriction pointing the wrong way")
	else:
		bad("wrong-direction arrow accepted")

	# Missing force.
	var missing: Array = correct.slice(0, 3)
	problems = lab.call("_check_arrows", missing, cart_expect)
	if not problems.is_empty():
		ok("FBD checker reports a missing force")
	else:
		bad("missing force accepted")

	# Detached arrow.
	var detached := correct.duplicate(true)
	(detached[0] as Dictionary)["attached"] = false
	problems = lab.call("_check_arrows", detached, cart_expect)
	if not problems.is_empty():
		ok("FBD checker rejects an arrow that is not on the object")
	else:
		bad("detached arrow accepted")

	# Book: FN and Fg must be equal length.
	lab.call("_set_task", 1)
	await get_tree().process_frame
	var book_expect: Array = lab.call("_expectations")
	var unequal := [
		{"label": "FN", "dir": Vector2.UP, "length": 90.0, "attached": true},
		{"label": "Fg", "dir": Vector2.DOWN, "length": 40.0, "attached": true},
	]
	problems = lab.call("_check_arrows", unequal, book_expect)
	if not problems.is_empty():
		ok("Book checker rejects unequal FN / Fg arrows")
	else:
		bad("unequal balanced pair accepted")

	# End to end: a correct cart diagram completes the activity.
	lab.call("_set_task", 0)
	await get_tree().process_frame
	var centre: Vector2 = editor.call("_centre")
	editor.call("set_arrows", [
		{"tail": centre, "tip": centre + Vector2(90, 0), "label": "Fpush"},
		{"tail": centre, "tip": centre + Vector2(-90, 0), "label": "Ffriction"},
		{"tail": centre, "tip": centre + Vector2(0, -90), "label": "FN"},
		{"tail": centre, "tip": centre + Vector2(0, 90), "label": "Fg"},
	])
	lab.call("_on_check")
	if int(lab.get("state")) == 3:
		ok("A correct diagram reaches COMPLETE")
	else:
		bad("correct diagram did not complete", "state=%s" % str(lab.get("state")))

	# Bangka: the two cards must hold the pair, and the magnitudes must match.
	lab.call("_set_task", 2)
	if int(lab.get("state")) == 3:
		bad("switching activity kept COMPLETE")
	await get_tree().process_frame
	var c2: Vector2 = editor.call("_centre")
	editor.call("set_arrows", [
		{"tail": c2, "tip": c2 + Vector2(-90, 0), "label": "Fpush"},
		{"tail": c2, "tip": c2 + Vector2(0, -80), "label": "FN"},
		{"tail": c2, "tip": c2 + Vector2(0, 80), "label": "Fg"},
	])
	lab.call("_on_check")
	lab.call("_switch_card", 1)
	await get_tree().process_frame
	var c3: Vector2 = editor.call("_centre")
	editor.call("set_arrows", [
		{"tail": c3, "tip": c3 + Vector2(40, 0), "label": "Fpush"},
		{"tail": c3, "tip": c3 + Vector2(0, -80), "label": "FB"},
		{"tail": c3, "tip": c3 + Vector2(0, 80), "label": "Fg"},
	])
	lab.call("_on_check")
	if int(lab.get("state")) != 3:
		ok("Bangka checker rejects an unequal action-reaction pair")
	else:
		bad("unequal bangka pair accepted")

	# Both members of the pair on the student card must fail: the diagram
	# there expects ONLY the boat's push on the student.
	var both_expect: Array = lab.call("_expectations")
	var both := [
		{"label": "Fpush", "dir": Vector2.LEFT, "length": 90.0, "attached": true},
		{"label": "Fpush", "dir": Vector2.RIGHT, "length": 90.0, "attached": true},
		{"label": "FN", "dir": Vector2.UP, "length": 80.0, "attached": true},
		{"label": "Fg", "dir": Vector2.DOWN, "length": 80.0, "attached": true},
	]
	problems = lab.call("_check_arrows", both, both_expect)
	var has_duplicate := false
	for p in problems:
		if str(p).contains("drawn 2 times"):
			has_duplicate = true
	if has_duplicate:
		ok("Bangka checker rejects both members of the pair on one card")
	else:
		bad("both pair members accepted on one card", str(problems))

	# The client also asks for a comparison screen showing the equal and
	# opposite interaction forces. It must be simultaneous, keep the two
	# isolated diagrams separate, and read the actual drawn arrows.
	await get_tree().process_frame
	var vc := Vector2(200.0, 250.0)
	var student_arrows: Array = [
		{"tail": vc, "tip": vc + Vector2(-120, 0), "label": "Fpush", "dir": Vector2.LEFT,
			"length": 120.0, "attached": true},
		{"tail": vc, "tip": vc + Vector2(0, -80), "label": "FN", "dir": Vector2.UP,
			"length": 80.0, "attached": true},
		{"tail": vc, "tip": vc + Vector2(0, 80), "label": "Fg", "dir": Vector2.DOWN,
			"length": 80.0, "attached": true},
	]
	var boat_arrows: Array = [
		{"tail": vc, "tip": vc + Vector2(120, 0), "label": "Fpush", "dir": Vector2.RIGHT,
			"length": 120.0, "attached": true},
		{"tail": vc, "tip": vc + Vector2(0, -80), "label": "FB", "dir": Vector2.UP,
			"length": 80.0, "attached": true},
		{"tail": vc, "tip": vc + Vector2(0, 80), "label": "Fg", "dir": Vector2.DOWN,
			"length": 80.0, "attached": true},
	]
	lab.set("_bangka_arrows", [[], boat_arrows])
	lab.set("_bangka_card", 0)
	editor.call("set_arrows", student_arrows)
	lab.call("_open_compare")
	await get_tree().process_frame
	var cmp: Object = lab.call("compare_view")
	if cmp != null and bool(lab.call("compare_open")):
		ok("Session 8 simultaneous Student/Bangka comparison view opens")
	else:
		bad("simultaneous comparison view did not open")
	if cmp != null and bool(cmp.call("pair_ok")):
		ok("comparison view reports equal-magnitude opposite interaction across two objects")
	else:
		bad("comparison view did not report an equal opposite pair")
	if cmp != null:
		var sig_a: String = str(cmp.call("card_signature", 0))
		var sig_b: String = str(cmp.call("card_signature", 1))
		# Neither card holds both members of the pair; each names only the
		# forces on its own object, and the push appears once per card.
		var separate := sig_a.contains("Fpush") and sig_b.contains("Fpush") \
			and sig_a.count("Fpush") == 1 and sig_b.count("Fpush") == 1
		if separate:
			ok("comparison keeps each diagram's forces separate")
		else:
			bad("comparison mixed pair members", sig_a + " | " + sig_b)
		# Unequal pair must not report PASS.
		lab.set("_bangka_arrows", [student_arrows, [
			{"tail": vc, "tip": vc + Vector2(60, 0), "label": "Fpush", "dir": Vector2.RIGHT,
				"length": 60.0, "attached": true},
		]])
		lab.call("_open_compare")
		await get_tree().process_frame
		if not bool(cmp.call("pair_ok")):
			ok("comparison view rejects an unequal interaction pair")
		else:
			bad("comparison view accepted an unequal pair")
	lab.call("_close_compare")

	lab.queue_free()
	await get_tree().process_frame

# ------------------------------------------------------------------ session 7

func _test_session_seven_items() -> void:
	var lab: Node = load("res://scenes/sim_lab/sim_lab.tscn").instantiate()
	add_child(lab)
	# The panel content is a pure function of the selected preset, so the four
	# official scenarios can be checked without driving the 3D scene.
	var cases := {
		"s7_britania_boat": "Tourist",
		"s7_coconut_frond": "Frond",
		"s7_carrascal_truck": "Truck",
		"s7_luna_sand": "Foot",
	}
	var moved_correct := 0
	for sid in cases.keys():
		lab.set("_preset", {"id": sid, "label_a": str(cases[sid]), "label_b": "B"})
		var items: Array = lab.call("_interaction_items")
		if items.size() != 3:
			bad("Interaction Check item count for %s" % sid, "got %d" % items.size())
			continue
		var good := true
		for item in items:
			var d: Dictionary = item
			var opts: Array = d.get("options", [])
			if opts.size() != 3 or int(d.get("correct", -1)) < 0 \
					or int(d.get("correct", -1)) >= opts.size() \
					or str(d.get("explain", "")).is_empty():
				good = false
			if int(d.get("correct", -1)) != 0:
				moved_correct += 1
		if good:
			ok("Interaction Check: %s has 3 items with a verdict and feedback" % sid)
		else:
			bad("Interaction Check item shape for %s" % sid)
	if moved_correct > 0:
		ok("Interaction Check options are shuffled (answer position varies)")
	else:
		bad("Interaction Check answer never moved", "correct is always option A")
	# The official quiz builder is gone from this screen, so the Progress Check
	# cannot be duplicated in the panel.
	if not lab.has_method("_build_quiz_panel"):
		ok("Session 7 panel no longer duplicates the Progress Check quiz")
	else:
		bad("Session 7 still builds the official quiz panel")
	lab.queue_free()
