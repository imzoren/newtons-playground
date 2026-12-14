extends "res://scripts/simulation/simulation_base.gd"

## SECOND LAW OF MOTION - F = ma
##
## =========================================================================
## WHAT THIS SCREEN IS
## =========================================================================
##
## STUDENT + CART + GROUND, demonstrating F = ma with real physics.
##
## Two trials run side by side on ONE road so the relationship is a comparison
## rather than a claim: give both carts the same force and Trial B's extra mass
## visibly holds it back; give them the same mass and Trial B's bigger force
## visibly pulls it away. The learner changes F and m and the carts answer.
##
##   student pushes cart
##   cart accelerates from the ACTUAL net force and its ACTUAL mass
##   change force   -> acceleration changes
##   change mass    -> acceleration changes
##   release force  -> the push stops and rolling resistance slows the cart
##
## The worked examples the lab is built around:
##
##   20 kg + 40 N -> a = 2 m/s^2      20 kg + 80 N -> a = 4 m/s^2
##   40 kg + 40 N -> a = 1 m/s^2
##
## `EXAMPLE_PRESETS` below are one tap away, so those numbers are reachable
## rather than something the learner has to guess at.
##
## =========================================================================
## PHYSICS ARCHITECTURE
## =========================================================================
##
## This lab is the REFERENCE implementation the repair pass rebuilt First Law
## to match:
##
##   - Two real `RigidBody2D` carts on a real `StaticBody2D` road.
##   - The learner changes F and m. The force is handed to the solver with
##     `apply_force()` on the fixed physics tick, and the acceleration the cart
##     actually reaches is F / total_mass because that is what Newton's second
##     law says will happen - not because anything assigns `v`.
##   - Cargo is a real mass added to the cart's inertia, so loading it visibly
##     reduces the acceleration for the same force.
##   - The force arrow is drawn from the same `force_n` the solver is being
##     given, so the picture cannot disagree with the physics.
##
## Nothing here tweens a position. `_simulate` only applies forces and reads the
## resulting state back.
##
## =========================================================================
## WHERE THE RESISTANCE COMES FROM
## =========================================================================
##
## A released cart has to slow down and stop, or "letting go" would change
## nothing on screen and half the law would be untestable.
##
## Three candidate sources were measured and two of them were wrong:
##
##   Godot's contact friction  wrong for a WHEEL. It models SLIDING, and a
##                            cart on a road rolls. At the road's 0.02 it cost
##                            the learner mu * g = 0.196 m/s^2 - ten per cent
##                            of the acceleration they dialled in - so 40 N on
##                            20 kg measured 1.804 m/s^2 while the panel said
##                            2.00 and the official worked example says 2.
##                            This lab's road is now frictionless and the
##                            SURFACE control is the only friction in it.
##   RigidBody2D linear damp  a velocity-proportional convenience drag, not a
##                            contact force. It made a = F / m wrong by about 6%
##                            and the error scaled with SPEED rather than being
##                            constant. Switched off: `lab_cart.gd` now sets
##                            `linear_damp = 0.0` explicitly.
##   A hand-applied rolling   works, but only if it is left out of the push.
##       force                 See `COAST_CRR` and the SURFACE control.
##
## The result is that holding PUSH gives exactly the acceleration the lesson
## promises - 40 N on 20 kg measures 2.000 m/s^2, and 80 N on 20 kg measures
## 4.000 - and releasing it hands the cart over to a real coast-down force
## that stops it on stage. Both numbers are now MEASURED by the simulation
## harness rather than asserted in a comment: see `_test_second_law` in
## `scripts/core/sim_verify.gd`.
##
## =========================================================================
## WHY THE HUD's `a` IS A MEASUREMENT
## =========================================================================
##
## The panel prints the analytic F/m - that is the law, and it is what the worked
## examples promise. The HUD chip prints the acceleration the solver actually
## delivered, taken from consecutive velocities, exactly as sim_first does. While
## the push is held the two agree to the last decimal, because the push carries
## no resistance. Once the push is released the chip shows the coast-down, and
## the panel prints that too - the surface, its coefficient and the mu * g it
## produces - so the change is explained rather than looking like a
## disagreement. An earlier version printed the prediction in the HUD, which
## meant the screen teaching F = ma was showing a number the solver had never
## produced.

const LANES := 2
const START_M := 2.4
const FINISH_M := 15.0
## Metres the camera may scroll across: the finish gate plus a margin. The
## road runs to 40 m but the race is over at the gate; scrolling past it
## would leave the carts off the left edge of the frame.
const CAMERA_SPAN_M := FINISH_M + 1.5
## Metres of road laid out. Wide enough that the road fills the stage width.
const SPAN_M := 40.0
## Where each trial's cart waits, m. Both sit on the SAME road, so they are
## staggered along it rather than given lanes of their own - two lanes would
## need two colliders and would stop the stage reading as one surface.
const START_X_M := [2.4, 8.6]
## The DEFAULT coast-down coefficient, used only while the push is released.
## The learner can change it with the SURFACE control; this is where it starts.
##
## ## Why the push itself carries no resistance
##
## A released cart has to slow down and stop, or "letting go" would change
## nothing on screen and half the law would be untestable.
##
## The obvious place for that resistance is a rolling force applied at all
## times, and the obvious coefficient is the road's own. But any nonzero
## resistance makes the worked example a liar: 40 N on 20 kg with 0.02 of
## rolling drag measures 1.80 m/s², and this screen's whole job is to make a
## learner believe that 40 N on 20 kg is 2 m/s². It also does not work the
## other way - Godot's contact friction on a resting cart is far too weak to
## stop one, so switching it off left the cart coasting indefinitely.
##
## So the resistance is held out of the push and applied on release. That is a
## modelling choice, and it is a deliberate one: during the push the cart is a
## controlled demonstration of F = ma and reads exactly what the lesson says,
## and on release the learner sees a real force take the speed away. Both halves
## of the experiment are visible; neither is faked.
const COAST_CRR := 0.10

## The surface the carts coast on, and the range the learner may choose.
##
## ## Why this control exists
##
## The source's simulation brief for these sessions lists THREE things the
## student manipulates: applied force, object mass, and SURFACE FRICTION -
## "adjust surface roughness (from frictionless ice to high-friction
## concrete)". Force and mass were on this panel; the surface was not, so a
## third of the lab's own specification was missing, and a learner could not
## answer the question the brief poses: what changes when the surface does?
##
## The two ends of the range are the source's own words - frictionless ICE and
## high-friction CONCRETE.
##
## ## What the surface changes, and what it does not
##
## It changes the COAST-DOWN: once PUSH is released, the surface is the only
## force left, and it takes the speed away at mu * g. On ice the cart glides
## to the finish gate; on concrete it stops almost where it was let go.
##
## It does NOT act while PUSH is held, and that is the deliberate modelling
## choice documented at COAST_CRR: during the push this screen is a controlled
## demonstration of F = ma, and a learner must be able to measure 40 N on 20 kg
## as exactly 2 m/s^2. The formula panel prints the coast-down separately, so
## the gap between the prediction and the measurement is explained rather than
## looking like a disagreement.
const SURFACE_MIN_MU := 0.0
const SURFACE_MAX_MU := 0.30

## The brief's worked examples, one tap from the controls panel: cart kg, force N.
## They are here so the learner can put the exact numbers from the lesson into
## the lab and watch the answer come out of the solver.
const EXAMPLE_PRESETS := [
	{"label": "20 kg · 40 N", "mass": 20.0, "force": 40.0},
	{"label": "20 kg · 80 N", "mass": 20.0, "force": 80.0},
	{"label": "40 kg · 40 N", "mass": 40.0, "force": 40.0},
]

## The worked-example plates currently on the panel, so their tick can follow
## the numbers without rebuilding the whole panel.
var _preset_buttons: Array[Button] = []
## Per-lane: applied force (N) and cart-only mass (kg).
var _force := [40.0, 80.0]
var _cart_mass := [20.0, 20.0]
var _cargo := [0.0, 0.0]
## True while the learner is holding PUSH. The force is applied from the bodies'
## own state in `_simulate`, so releasing the button genuinely removes it.
var _pushing: bool = false
## The rolling resistance coefficient of the surface the carts coast on. The
## learner owns it, through the SURFACE control.
var _surface_mu: float = COAST_CRR
## The name of that surface, shown under the control.
var _surface_label: Label
## The surface slider itself, kept so the harness can drive the real control.
var _surface_slider: HSlider
## Each cart's velocity on the previous physics step, m/s. The difference between
## two of these IS the acceleration the solver delivered - a measurement, not a
## restatement of F/m.
var _prev_v: Array[float] = [0.0, 0.0]
## Speed each cart had at the START of the last tick. The finish gate stops a
## cart dead, so reading its speed after the contact would always report zero
## and every gate impact would be the softest one.
var _approach_v: Array[float] = [0.0, 0.0]

## Signature of the last values written to the formula panel. See
## `_refresh_formula`.
var _formula_sig: PackedFloat64Array = PackedFloat64Array()

## Per-tick stage arrays, reused in place.
##
## `force_drawer` reads these inside its own `_draw` and keeps no reference, so
## refilling them is the same picture without five array allocations on every
## physics tick.
var _xs: Array[float] = [0.0, 0.0]
var _fs: Array[float] = [0.0, 0.0]
var _rs: Array[float] = [0.0, 0.0]
var _cs: Array[int] = [0, 0]
var _ms: Array[float] = [0.0, 0.0]

var _world: Node2D
var _carts: Array[RigidBody2D] = []
var _lanes: Array[Dictionary] = []

var _hud_f: Array[Label] = []
var _hud_m: Array[Label] = []
var _hud_a: Array[Label] = []
var _hud_v: Array[Label] = []
var _finished: bool = false
var _drawer: Control
## The shared follow camera. Frames both carts at every separation and is
## re-seated on reset.
var _cam

## ------------------------------------------------------------------------ Session 3 — trials lab (CR-006)

## The default Second Law lab is the two-cart race; Session 3 replaces it
## with the trials lab ("Identify What Changed"). `_trials_*` holds that run.

## Mass the trials lab holds the cart at, per the Session 3 brief: 2 kg.
const TRIALS_MASS := 2.0
## Duration of each trial, per the Session 3 brief: 2 seconds.
const TRIALS_DURATION := 2.0
## Where the trials cart starts on the road, in metres.
const TRIALS_START_X := 2.0
## Road span the camera may cross during a trial.
const TRIALS_CAM_SPAN_M := 16.0

## The three trials, straight from the Session 3 brief. `v0` is the cart's
## initial speed, `f` the net force during the run, `a` = F/m the acceleration
## the solver delivers, and `expected_v` the speed after TRIALS_DURATION
## seconds: v = v0 + a·t.
var TRIALS: Array[Dictionary] = [
	{"id": 1, "v0": 2.0, "f": 6.0, "a": 3.0, "expected_v": 8.0,
		"option_keys": ["trials_t1_o0", "trials_t1_o1", "trials_t1_o2", "trials_t1_o3"],
		"correct": 0},
	{"id": 2, "v0": 6.0, "f": -6.0, "a": -3.0, "expected_v": 0.0,
		"option_keys": ["trials_t2_o0", "trials_t2_o1", "trials_t2_o2", "trials_t2_o3"],
		"correct": 1},
	{"id": 3, "v0": 2.0, "f": -6.0, "a": -3.0, "expected_v": -4.0,
		"option_keys": ["trials_t3_o0", "trials_t3_o1", "trials_t3_o2", "trials_t3_o3"],
		"correct": 2},
]

## Session 3 live state.
var _session_no: int = 4
var _trials_cart: RigidBody2D = null
var _trials_arrows: Node2D = null
var _trials_idx: int = 0
## "before" | "running" | "after"
var _trials_phase: String = "before"
var _trials_timer: float = 0.0
var _trials_vel_locked: bool = false
var _trials_v_measured: float = 0.0
var _trials_v_final: float = 0.0
var _trials_info: Label = null
var _trials_before_speed: Label = null
var _trials_after_speed: Label = null
var _trials_run_btn: Button = null
var _trials_mc_buttons: Array[Button] = []
var _trials_fb: Label = null
var _trials_retry_btn: Button = null

## ------------------------------------------------------------------------ Session 5 — FMA demonstration (CR-008)

## The F = ma demonstration's live values, driven by the mass/force sliders.
var _fma_mass: float = 4.0
var _fma_force: float = 8.0
var _fma_accel: float = 2.0
var _fma_mass_slider: HSlider = null
var _fma_force_slider: HSlider = null
var _fma_accel_label: Label = null
var _fma_q1_buttons: Array[Button] = []
var _fma_q2_buttons: Array[Button] = []
var _fma_q1_fb: Label = null
var _fma_q2_fb: Label = null
var _fma_q1_retry: Button = null
var _fma_q2_retry: Button = null
var _fma_q1_answered: bool = false
var _fma_q2_answered: bool = false

## The four-run comparison table, per the Session 5 brief. The rows are
## static: they name the runs and the accelerations F/m gives them, so the
## student can read the proportional relationships off the table.
var FMA_RUNS: Array[Dictionary] = [
	{"run": 1, "mass": 4.0, "force": 8.0, "accel": 2.0,
		"expl": "Run 1: 4 kg with 8 N — the baseline, a = F/m = 2.00 m/s²."},
	{"run": 2, "mass": 4.0, "force": 16.0, "accel": 4.0,
		"expl": "Run 2: same mass, doubled force — a = 16 N / 4 kg = 4.00 m/s², the acceleration doubles."},
	{"run": 3, "mass": 2.0, "force": 8.0, "accel": 4.0,
		"expl": "Run 3: half the mass, same force — a = 8 N / 2 kg = 4.00 m/s², the acceleration doubles."},
	{"run": 4, "mass": 4.0, "force": 8.0, "accel": 2.0,
		"expl": "Run 4: back to Run 1 — 4 kg with 8 N gives 2.00 m/s² again."},
]

## The lab is either the two-cart race (Session 4, the default), the trials
## lab (Session 3, CR-006) or the FMA demonstration (Session 5, CR-008). The
## route's `session` parameter says which; anything else opens the race.
func _detect_session() -> int:
	var want: int = int(Router.nav_params.get("session", 0))
	if want <= 0:
		want = GameState.current_session
	if want == 3 or want == 5:
		return want
	return 4

func _ready() -> void:
	_session_no = _detect_session()
	super._ready()

func sim_title() -> String:
	if _session_no == 3:
		return Localization.t("trials_title")
	if _session_no == 5:
		return Localization.t("fma_title")
	return Localization.t("second_law_of_motion").to_upper()

func guide_play_text() -> String:
	return Localization.t("push_hold")

func sim_objective() -> String:
	if _session_no == 3:
		return Localization.t("trials_objective")
	if _session_no == 5:
		return Localization.t("fma_objective")
	return Localization.t("objective_second")

func sim_subtitle() -> String:
	return Localization.t("force_and_acceleration")

func sim_formula() -> String:
	if _session_no == 5:
		return "F = m · a\nFnet = %.1f N = %.1f kg × %.2f m/s²\na = F / m = %.2f m/s²" \
			% [_fma_force, _fma_mass, _fma_accel, _fma_accel]
	# Deliberately short lines. This readout sits in a narrow corner panel with
	# autowrap, and at ~26 characters these wrapped "= 2.00 m/s²" onto a line of
	# its own, which made the one display that has to be legible at a glance the
	# least legible thing on screen.
	var lines: Array[String] = ["F = m · a"]
	for i in LANES:
		lines.append("%s: %d N / %d kg" % ["AB"[i], int(_force[i]),
			int(_total_mass(i))])
		lines.append("   a = %.2f m/s²" % _accel(i))
	# The `a` chip in the HUD is measured from the cart, so it agrees with the
	# law above to the last decimal while PUSH is held, and shows the coast-down
	# once the push is released.
	#
	# The surface line is the other half of the experiment: the coast-down
	# deceleration is mu * g, and it is what the learner's SURFACE choice buys.
	lines.append(Localization.tf2("surface_readout", surface_name(),
		"%.2f" % _surface_mu))
	lines.append(Localization.tf("coast_readout",
		"%.2f" % (_surface_mu * LabUnits.GRAVITY_M_S2)))
	lines.append("hold PUSH · release to coast")
	return "\n".join(lines)

# ------------------------------------------------- completion board content
##
## The three sessions of this screen are three different experiments, so the
## board reports the one that just ran: the Session 3 trials, the Session 5
## F = ma comparison, or the two-cart race.

func completion_summary() -> String:
	if _session_no == 3:
		return Localization.t("completion_trials_summary")
	if _session_no == 5:
		return Localization.t("completion_fma_summary")
	return Localization.t("completion_second_summary")

func completion_result() -> String:
	if _session_no == 3 and not TRIALS.is_empty():
		var trial: Dictionary = TRIALS[clampi(_trials_idx, 0, TRIALS.size() - 1)]
		var f: float = float(trial.get("f", 0.0))
		return Localization.t("completion_trials_result") % [
			absf(f), TRIALS_MASS, absf(LabUnits.accel(f, TRIALS_MASS)),
			absf(_trials_v_measured)]
	if _session_no == 5:
		return Localization.t("completion_fma_result") % [
			_fma_force, _fma_mass, _fma_accel]
	if _force.size() < LANES or _cart_mass.size() < LANES:
		return ""
	return Localization.t("completion_second_result") % [
		_force[0], _total_mass(0), _accel(0),
		_force[1], _total_mass(1), _accel(1)]

func completion_concept() -> String:
	if _session_no == 3:
		return Localization.t("completion_trials_concept")
	if _session_no == 5:
		return Localization.t("completion_fma_concept")
	return Localization.t("completion_second_concept")

func completion_takeaway() -> String:
	if _session_no == 3:
		return Localization.t("completion_trials_takeaway")
	if _session_no == 5:
		return Localization.t("completion_fma_takeaway")
	return Localization.t("completion_second_takeaway")

## The name of the surface the learner has dialled in.
##
## The two ends are the source's own words - frictionless ICE and high-friction
## CONCRETE - and the middle two are plain adjectives, because a learner should
## be able to say "a rougher surface" without learning a table of materials.
func surface_name() -> String:
	if _surface_mu < 0.02:
		return Localization.t("surface_ice")
	if _surface_mu < 0.07:
		return Localization.t("surface_smooth")
	if _surface_mu < 0.16:
		return Localization.t("surface_rough")
	return Localization.t("surface_concrete")

func _setup() -> void:
	# The drawer paints the road, the students and the carts in PIXEL space, and
	# sits behind the (invisible) metre-scaled physics world. The carts report
	# their real state; the drawer reads it. See force_drawer.gd for why the
	# carts cannot draw themselves any more.
	_drawer = preload("res://scripts/simulation/force_drawer.gd").new()
	_drawer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drawer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drawer.set("lanes", LANES)
	_drawer.set("px_per_m", LabUnits.PX_PER_M)
	_drawer.set("span_m", SPAN_M)
	_stage.add_child(_drawer)

	# The shared follow camera. Seated on the midpoint of the two carts at the
	# start lines; it frames BOTH trials in one view.
	_cam = preload("res://scripts/simulation/follow_camera.gd").new()
	_cam.reset((_start_x_m(0) + _start_x_m(1)) * 0.5,
		_stage.size.x if is_instance_valid(_stage) else 0.0,
		LabUnits.PX_PER_M, CAMERA_SPAN_M)

	_world = preload("res://scripts/simulation/lab_world.gd").new()
	_stage.add_child(_world)
	# The road here is FRICTIONLESS, and that is a deliberate modelling choice.
	#
	# The shared road carries a contact friction of 0.02, which costs the cart
	# mu * g = 0.196 m/s^2 - ten per cent of the acceleration the learner
	# dialled in. It was measured: 40 N on 20 kg accelerated at 1.804 m/s^2, not
	# the 2.00 m/s^2 the panel printed and the official worked example states.
	# So the screen that teaches F = ma was disagreeing with the lesson by ten
	# per cent, with nothing on screen to explain the gap.
	#
	# A WHEEL ROLLS; it does not slide. Godot's contact friction is a sliding
	# model, so on a wheeled cart it is the wrong force anyway - and this lab
	# already models rolling resistance explicitly, as a real force
	# proportional to the load, which the learner can now control with the
	# SURFACE control. One friction mechanism, visible and adjustable, is worth
	# more than two, one of them hidden.
	_world.call("build_ground", SPAN_M, 0.0)
	# A real barrier at the finish, so a cart that reaches the line is STOPPED BY
	# CONTACT rather than by a script clamping its position. Both carts therefore
	# come to rest against the same gate the finish line is drawn on, which is
	# also what makes the race legible: whichever is ahead is visibly held at the
	# line instead of sailing off the side of the stage.
	_world.call("build_barrier", FINISH_M + 0.30, 2.0)

	# The carts live INSIDE the scaled world, so their drawing is in metres and
	# lands on the same pixels as the road. The cart builds its own collider so
	# the collision shape and the artwork can never disagree.
	for i in LANES:
		var cart: RigidBody2D = preload("res://scripts/simulation/lab_cart.gd").new()
		_world.add_child(cart)
		cart.set("chassis_mass_override", _cart_mass[i])
		cart.set("cargo_mass", _cargo[i])
		_carts.append(cart)
		_lanes.append({"x": _start_x_m(i), "y": float(_world.call("road_surface_m"))})

	for i in LANES:
		var lane_suffix := " A" if i == 0 else " B"
		_hud_f.append(add_hud_chip("F%s:" % lane_suffix))
		_hud_m.append(add_hud_chip("m%s:" % lane_suffix))
		_hud_a.append(add_hud_chip("a%s:" % lane_suffix))
		_hud_v.append(add_hud_chip("v%s:" % lane_suffix))
	if _phys_debug != null:
		# `bodies` is Array[Node2D]; Array[RigidBody2D] is NOT assignable to it
		# (typed arrays are invariant), so the elements are copied explicitly -
		# the same shape the other two labs use.
		var dbg_bodies: Array[Node2D] = []
		for c in _carts:
			dbg_bodies.append(c)
		_phys_debug.set("bodies", dbg_bodies)
		_phys_debug.set("u_to_px", LabUnits.u_to_px(1.0))
	# Lay the road out and seat the carts immediately, so the lab is correct
	# before START is ever pressed. Deferred one frame because the stage has no
	# size until the container has laid it out, and placing against a zero size
	# dropped the world off the top of the scene.
	_place_carts.call_deferred()

	if _session_no == 3:
		_setup_trials()
	elif _session_no == 5:
		_setup_fma()

func _start_x_m(i: int) -> float:
	return float(START_X_M[i]) if i < START_X_M.size() else START_M

func _build_controls_panel(host: Control) -> void:
	if _session_no == 3:
		_build_trials_controls(host)
		return
	if _session_no == 5:
		_build_fma_controls(host)
		return
	if _compact_view:
		var content := VBoxContainer.new()
		content.add_theme_constant_override("separation", int(2 * _k))
		_build_controls_body(content)
		_wrap_compact_tabs_many(host, content, [Localization.t("experiment_setup"),
			Localization.t("trial_2"), Localization.t("experiment_actions")],
			[4, 8])
	else:
		_build_controls_body(host)

func _build_controls_body(host: Control) -> void:
	# The shared fixed plate already carries the EXPERIMENT CONTROLS title and
	# pictogram, so the body begins directly with the worked examples.
	# The three worked examples are a LIST, not a row. Each label reads
	# "20 kg · 40 N" - about 80 px at body size - so three of them across the
	# narrow setup plate left each button around 44 px and the numbers were cut.
	# A full-width row keeps each label whole, gives every button the shared
	# 44 px touch floor, and the setup plate scrolls when the list is taller.
	if not _compact_view:
		control_group(host, Localization.t("sim2_examples"))
	var presets := VBoxContainer.new()
	presets.add_theme_constant_override("separation", int(6 * _k))
	host.add_child(presets)
	_preset_buttons.clear()
	for e in EXAMPLE_PRESETS:
		var preset: Dictionary = e
		# The example that matches the numbers on the sliders is the one in use,
		# so it is filled and ticked: a learner can see which example they are
		# looking at without tapping it again.
		var active: bool = is_equal_approx(_cart_mass[0], float(preset["mass"])) \
			and is_equal_approx(_force[0], float(preset["force"]))
		var face: String = ("✓  " if active else "") + str(preset["label"])
		# Only the example in use is filled. An unselected example is a quiet
		# paper row, so the rail has one clear primary action instead of four
		# equally loud plates.
		var b: Button = GameButtons.primary(face, _k * 0.92) if active \
			else GameButtons.quiet(face, _k * 0.92)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# The shared touch minimum, not a scaled-down one. At 38 px these were
		# under it on every supported resolution - the layout audit reported all
		# three preset buttons as too small at 1024x600, 960x540 and 800x480.
		b.custom_minimum_size = Vector2(0,
			maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		b.pressed.connect(func() -> void: _apply_preset(preset))
		presets.add_child(b)
		_preset_buttons.append(b)

	for i in LANES:
		var cargo_btn: Button
		if _compact_view:
			# Compact keeps the original one-row shape, because the tab split
			# is counted in children: the tabs already name each trial.
			var trial_row := HBoxContainer.new()
			trial_row.add_theme_constant_override("separation", int(6 * _k))
			host.add_child(trial_row)
			var trial_label := UIKit.label(Localization.tf("trial_x", i + 1),
				maxi(8, int(9 * _k)), AdventureHud.NAVY, &"black")
			trial_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			trial_row.add_child(trial_label)
			cargo_btn = GameButtons.quiet(
				"Cargo  %d kg" % int(_cargo[i]), _k * 0.86)
			cargo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cargo_btn.custom_minimum_size = Vector2(0, maxf(
				ThemeFactory.TOUCH_MIN, 44.0 * _k))
			trial_row.add_child(cargo_btn)
		else:
			# One heading per trial, then the trial's own controls under it.
			# The heading replaces the 9 px label that used to sit inside a
			# row of the same size as the buttons.
			control_group(host, Localization.tf("trial_x", i + 1))
			cargo_btn = GameButtons.quiet(
				"Cargo  %d kg" % int(_cargo[i]), _k * 0.86)
			cargo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cargo_btn.custom_minimum_size = Vector2(0, maxf(
				ThemeFactory.TOUCH_MIN, 44.0 * _k))
			host.add_child(cargo_btn)
		cargo_btn.pressed.connect(func() -> void:
			_cargo[i] = 0.0 if _cargo[i] > 0.0 else 12.0
			_sync_cart(i)
			cargo_btn.text = "Cargo  %d kg" % int(_cargo[i])
			_refresh_formula())
		add_slider(host, Localization.t("play_push_force"), 0.0, 160.0, _force[i], 5.0,
			" N", func(v: float) -> void:
				_force[i] = v
				_refresh_formula())
		add_slider(host, Localization.t("play_cart_weight"), 8.0, 60.0, _cart_mass[i], 2.0,
			" kg", func(v: float) -> void:
				_cart_mass[i] = v
				_sync_cart(i)
				_refresh_formula())

	# The SURFACE the carts coast on.
	#
	# The third of the three things the source's simulation brief says the
	# student manipulates, and the one that was missing. It is a property of
	# the road, so it sits above the per-trial controls rather than inside
	# them: both trials are on the same surface.
	#
	# The name is printed under the slider as well as in the formula panel,
	# because "mu 0.10" on its own says nothing to a nine-year-old and
	# "ICE" does.
	if not _compact_view:
		control_group(host, Localization.t("surface"))
	var surface_holder := add_slider(host, Localization.t("surface"),
		SURFACE_MIN_MU, SURFACE_MAX_MU, _surface_mu, 0.01, " μ",
		func(v: float) -> void:
			_surface_mu = v
			if is_instance_valid(_surface_label):
				_surface_label.text = "%s μ %.2f" % [surface_name(), _surface_mu]
			_refresh_formula())
	# The slider itself is kept, so the verification harness can drive the REAL
	# control - the same number the learner moves - instead of setting the
	# coefficient behind the panel's back.
	for child in surface_holder.get_children():
		if child is HSlider:
			_surface_slider = child
		# The value pill already shows the word (see the lambda above); keep the
		# reference so `_refresh_formula` can keep it fresh.
		elif child is Label:
			_surface_label = child

	# PUSH is a HOLD, because the lesson includes what happens when the student
	# lets go: the force stops and rolling resistance slows the cart down. A
	# latching button cannot show that half of the law at all.
	var push := GameButtons.primary(Localization.t("push_hold"), _k)
	push.custom_minimum_size = Vector2(0, maxf(48.0, 54.0 * _k))
	push.button_down.connect(func() -> void:
		_pushing = true
		start_lab()
		AudioManager.sfx("sim_action")
		_sim_audio.push(0.6)
		push.text = Localization.t("pushing"))
	push.button_up.connect(func() -> void:
		_pushing = false
		AudioManager.sfx("click")
		push.text = Localization.t("push_hold"))
	host.add_child(push)

	add_transport(host)

	# The design's other playgrounds for this law. The mockups in the approved
	# DOCX show them as variants of the same laboratory frame, so this opens the
	# playground for the learner's current law and session.
	var more := GameButtons.quiet(Localization.t("more_labs"), _k)
	more.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	more.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	more.pressed.connect(func() -> void:
		Router.goto("res://scenes/sim_playground/sim_playground.tscn?law=%s&session=%d"
			% ["second", GameState.current_session], "scale"))
	host.add_child(more)

## ------------------------------------------------------ Session 3 — trials lab controls (CR-006)

func _build_trials_controls(host: Control) -> void:
	var trial0 := TRIALS[0] as Dictionary
	# The info line names the trial's setup: where it starts, how hard it is
	# pushed, and the mass the trials lab holds it at.
	_trials_info = UIKit.label(Localization.tf("trials_desc",
		[float(trial0["v0"]), float(trial0["f"]), TRIALS_MASS]),
		maxi(8, int(10 * _k)), AdventureHud.NAVY, &"black")
	_trials_info.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_trials_info)
	# The speed displays: the BEFORE speed from the trial config, the AFTER
	# speed (filled in when the run finishes).
	_trials_before_speed = UIKit.label(Localization.tf("trials_before", float(trial0["v0"])),
		maxi(8, int(11 * _k)), _law_accent().darkened(0.18), &"black")
	_trials_before_speed.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	host.add_child(_trials_before_speed)
	_trials_after_speed = UIKit.label(Localization.tf("trials_after", 0.0),
		maxi(8, int(11 * _k)), _law_accent().darkened(0.18), &"black")
	_trials_after_speed.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	host.add_child(_trials_after_speed)
	var run_row := HBoxContainer.new()
	run_row.add_theme_constant_override("separation", int(6 * _k))
	_trials_run_btn = GameButtons.primary(Localization.t("trials_run_trial"), _k)
	_trials_run_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trials_run_btn.pressed.connect(_on_trials_run)
	run_row.add_child(_trials_run_btn)
	host.add_child(run_row)

func _build_trials_challenges(host: Control) -> void:
	host.add_child(_mini_section_header(Localization.t("trials_header"),
		"bulb", _law_accent()))
	var q := UIKit.label(Localization.t("trials_question"),
		maxi(8, int(10 * _k)), AdventureHud.NAVY, &"semibold")
	q.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(q)
	var opts := VBoxContainer.new()
	opts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var trial0 := TRIALS[0] as Dictionary
	for i in 4:
		var b := GameButtons.secondary(Localization.t(trial0["option_keys"][i]), _k * 0.95)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		var idx := i
		b.pressed.connect(func() -> void: _trials_answer(idx))
		_trials_mc_buttons.append(b)
		opts.add_child(b)
	host.add_child(opts)
	_trials_fb = UIKit.label("", maxi(8, int(10 * _k)),
		ThemeFactory.COLORS["text_body"], &"semibold")
	_trials_fb.autowrap_mode = TextServer.AUTOWRAP_WORD
	_trials_fb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(_trials_fb)
	_trials_retry_btn = GameButtons.secondary(Localization.t("trials_retry"), _k)
	_trials_retry_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trials_retry_btn.custom_minimum_size = Vector2(0,
		maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	_trials_retry_btn.pressed.connect(_trials_retry)
	_trials_retry_btn.visible = false
	host.add_child(_trials_retry_btn)

## ------------------------------------------------------ Session 5 — FMA demonstration controls (CR-008)

func _build_fma_controls(host: Control) -> void:
	add_caption(host, Localization.t("fma_mass"))
	var mass_holder := add_slider(host, Localization.t("fma_mass"),
		1.0, 10.0, _fma_mass, 0.5, " kg",
		func(v: float) -> void:
			_fma_mass = v
			_refresh_fma())
	for child in mass_holder.get_children():
		if child is HSlider:
			_fma_mass_slider = child as HSlider
			break
	add_caption(host, Localization.t("fma_net_force"))
	var force_holder := add_slider(host, Localization.t("fma_net_force"),
		2.0, 20.0, _fma_force, 0.5, " N",
		func(v: float) -> void:
			_fma_force = v
			_refresh_fma())
	for child in force_holder.get_children():
		if child is HSlider:
			_fma_force_slider = child as HSlider
			break
	add_caption(host, Localization.t("fma_accel"))
	_fma_accel_label = UIKit.label("", int(11 * _k),
		ThemeFactory.COLORS["text_body"], &"black")
	_fma_accel_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	host.add_child(_fma_accel_label)
	_refresh_fma()

func _build_fma_challenges(host: Control) -> void:
	host.add_child(_mini_section_header(Localization.t("fma_runs_header"),
		"bulb", _law_accent()))
	# ---- the four-run comparison table ------------------------------------
	var table := VBoxContainer.new()
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in FMA_RUNS.size():
		var run := FMA_RUNS[i] as Dictionary
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", int(8 * _k))
		var info := UIKit.label(Localization.tf("fma_run_row",
			[int(run["run"]), run["mass"], run["force"], run["accel"]]),
			maxi(8, int(10 * _k)), AdventureHud.NAVY, &"semibold")
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(info)
		var expl := UIKit.label(run["expl"] as String,
			maxi(8, int(9 * _k)), ThemeFactory.COLORS["text_body"], &"regular")
		expl.autowrap_mode = TextServer.AUTOWRAP_WORD
		expl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(expl)
		var btn := GameButtons.secondary(Localization.t("fma_use_run"), _k)
		btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		btn.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		var idx := i
		btn.pressed.connect(func() -> void: _fma_use_run(idx))
		row.add_child(btn)
		table.add_child(row)
	host.add_child(table)
	# ---- the two comparison questions --------------------------------------
	_build_fma_question(host, 1)
	_build_fma_question(host, 2)

func _build_fma_question(host: Control, q: int) -> void:
	var q_label := UIKit.label(Localization.t("fma_q%d_text" % q),
		maxi(8, int(10 * _k)), AdventureHud.NAVY, &"semibold")
	q_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(q_label)
	var fb := UIKit.label("", maxi(8, int(10 * _k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	fb.autowrap_mode = TextServer.AUTOWRAP_WORD
	fb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(fb)
	var retry := GameButtons.secondary(Localization.t("mc_retry"), _k)
	retry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	retry.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	retry.pressed.connect(func() -> void: _fma_retry(q))
	retry.visible = false
	host.add_child(retry)
	var buttons: Array[Button] = []
	for i in 4:
		var b := GameButtons.secondary(Localization.t("fma_q%d_a%d" % [q, i]), _k * 0.95)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		var idx := i
		b.pressed.connect(func() -> void: _fma_answer(q, idx))
		buttons.append(b)
		host.add_child(b)
	if q == 1:
		_fma_q1_buttons = buttons
		_fma_q1_fb = fb
		_fma_q1_retry = retry
	else:
		_fma_q2_buttons = buttons
		_fma_q2_fb = fb
		_fma_q2_retry = retry

## One tap puts the lesson's own numbers into both trials.
func _apply_preset(preset: Dictionary) -> void:
	var m: float = float(preset["mass"])
	var f: float = float(preset["force"])
	AudioManager.sfx("select")
	# Trial A gets the example; Trial B gets twice the force on the same mass, so
	# the pair on screen is the 20 kg / 40 N -> 20 kg / 80 N comparison from the
	# lesson rather than two identical carts.
	_cart_mass[0] = m
	_force[0] = f
	_cart_mass[1] = m
	_force[1] = f * 2.0
	_sync_cart(0)
	_sync_cart(1)
	_rebuild_sliders()
	_refresh_formula()

## The sliders hold their own values, so a preset has to push the new numbers
## back into them or the panel would go on showing the old ones.
##
## `remove_child` before `queue_free`, not just `queue_free`: the outgoing controls
## stay parented until the end of the frame, and `add_transport` appends another
## transport row to the same host, so for one frame the panel held both sets - the
## old sliders on top of the new ones, with the newly added transport buttons
## already shadowing the ones the base class wired up.
func _rebuild_sliders() -> void:
	var host: Control = _controls_slot
	if host == null:
		return
	# The PUSH plate (and the slider being dragged, and often the very button
	# that emitted this press) is about to be freed with the rest of the panel.
	# A freed PUSH never delivers `button_up`, which would leave `_pushing` true
	# with nothing held and both carts accelerating forever. Release first.
	_pushing = false
	for c in host.get_children():
		host.remove_child(c)
		c.queue_free()
	_build_controls_panel(host)
	# The rebuilt panel is brand new: its transport plate is enabled and reads
	# START SIM even when the lab is RUNNING. Put the live state back on it.
	if state == LabState.RUNNING:
		_play_btn_set_enabled(false, Localization.t("running"))
		_pause_btn_set_enabled(true, Localization.t("pause"))
	elif state == LabState.PAUSED:
		_play_btn_set_enabled(true, Localization.t("resume"))
		_pause_btn_set_enabled(false, Localization.t("pause"))

func _build_challenges(host: Control) -> void:
	if _session_no == 3:
		_build_trials_challenges(host)
		return
	if _session_no == 5:
		_build_fma_challenges(host)
		return
	host.add_child(_mini_section_header(Localization.t("inquiry_challenges"),
		"bulb", _law_accent()))
	add_challenge(host, 1, Localization.t("sim2_challenge_1"))
	add_challenge(host, 2, Localization.t("sim2_challenge_2"))
	add_challenge(host, 3, Localization.t("sim2_challenge_3"))

## Chassis mass, mirrored into the body. The cart script adds cargo on top.
func _sync_cart(i: int) -> void:
	if i < _carts.size() and is_instance_valid(_carts[i]):
		_carts[i].set("chassis_mass_override", _cart_mass[i])
		_carts[i].set("cargo_mass", _cargo[i])

## Total mass the solver uses, kg.
func _total_mass(i: int) -> float:
	return _cart_mass[i] + _cargo[i]

## Analytic acceleration, m/s². Used for the HUD and for the validation layer.
func _accel(i: int) -> float:
	return _force[i] / maxf(_total_mass(i), 0.001)

func _refresh_formula() -> void:
	if is_instance_valid(_surface_label):
		_surface_label.text = "%s μ %.2f" % [surface_name(), _surface_mu]
	if _formula_label == null:
		return
	# The panel is repainted only when a value it prints has changed.
	#
	# `_update_hud` calls this on every physics tick, and `sim_formula()`
	# formats ten localised lines. None of its inputs moves during a run - the
	# learner's force, masses and surface are fixed until they touch a control,
	# and every control already calls this itself - so the tick-by-tick rebuild
	# was formatting the same ten lines sixty times a second. The signature is
	# exact (the real numbers, not a hash), so a stale formula is impossible.
	var sig := PackedFloat64Array([_surface_mu])
	for i in _force.size():
		sig.append(float(_force[i]))
		sig.append(float(_cart_mass[i]))
		sig.append(float(_cargo[i]))
	if sig == _formula_sig:
		return
	_formula_sig = sig
	_formula_label.text = sim_formula()
	_refresh_preset_ticks()

## Re-paints the worked-example list so the tick follows the numbers.
##
## The panel is rebuilt when a preset is applied, but a slider drag changes the
## numbers without a rebuild. A tick left sitting on an example the stages no
## longer match would claim something untrue about what is on screen.
func _refresh_preset_ticks() -> void:
	for i in _preset_buttons.size():
		var b: Button = _preset_buttons[i]
		if not is_instance_valid(b) or i >= EXAMPLE_PRESETS.size():
			continue
		var preset: Dictionary = EXAMPLE_PRESETS[i]
		var active: bool = is_equal_approx(_cart_mass[0], float(preset["mass"])) \
			and is_equal_approx(_force[0], float(preset["force"]))
		var face: String = ("✓  " if active else "") + str(preset["label"])
		if b.text == face:
			continue
		b.text = face
		# The two faces are built by the shared button factory, so the swap is a
		# copy of that factory's own styles rather than a second look-alike here.
		var look: Button = GameButtons.primary(face, _k * 0.92) if active \
			else GameButtons.quiet(face, _k * 0.92)
		for state in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(state, look.get_theme_stylebox(state))
		for color in ["font_color", "font_hover_color", "font_pressed_color"]:
			b.add_theme_color_override(color, look.get_theme_color(color))
		look.free()

func transport_primary_text() -> String:
	return Localization.t("push_hold")

func _on_play() -> void:
	# RESUME continues the run. Re-seating the carts here wiped their velocity
	# and (Session 3) rewound the trial, because PAUSED reuses this same plate
	# with the text "resume".
	var starting: bool = state == LabState.IDLE
	if starting and _session_no == 4:
		# The footer plate reads HOLD TO PUSH. A press must do what the body
		# PUSH plate does: start the lab with the force actually applied.
		# Pressing it when idle used to start the clock with _pushing false,
		# so the carts sat still under a button that promised a push.
		_pushing = true
		AudioManager.sfx("sim_action")
		_sim_audio.push(0.6)
	super._on_play()
	_finished = false
	if starting:
		_place_carts()
		if _session_no == 4:
			# The push must survive the seat: _place_carts clears _pushing.
			_pushing = true

## One fixed physics step: hand the force to the solver, nothing else.
func _simulate(delta: float) -> void:
	if _session_no == 3:
		_simulate_trials(delta)
		return
	if _session_no == 5:
		_simulate_fma(delta)
		return
	for i in _carts.size():
		var cart := _carts[i]
		if not is_instance_valid(cart):
			continue
		# The push goes to the solver untouched, so the acceleration the cart
		# reaches IS F/m: 40 N on 20 kg reads exactly 2.00 m/s², which is the
		# number the lesson and the worked examples promise. Measured: 1.0000 m/s
		# after half a second, every time.
		#
		# Once the push is RELEASED the force is gone and rolling resistance takes
		# over, so letting go visibly changes the motion instead of the cart
		# coasting off the stage forever. See COAST_CRR for why it is not applied
		# during the push.
		var drive: float = _force[i] if _pushing else 0.0
		var resist: float = 0.0
		var v: float = float(cart.call("speed_m_s"))
		if i < _approach_v.size():
			_approach_v[i] = absf(v)
		# Two independent wheel voices: the race is only legible if the faster
		# cart is audibly faster, not just visually ahead.
		_sim_audio.update_rolling("cart%d" % i, absf(v), 10.0)
		if not _pushing and absf(v) > 0.001:
			# The SURFACE the learner chose is the only force left once the push
			# is released, so it is the surface that decides how the cart stops.
			resist = -signf(v) * LabUnits.rolling_resistance(_surface_mu,
				_total_mass(i))
		cart.call("apply_forces", drive, resist)
		cart.set("force_n", drive)
		# Measured acceleration from the body's own consecutive velocities, so the
		# HUD chip reports what HAPPENED rather than what F/m predicted.
		var now: float = float(cart.call("speed_m_s"))
		cart.set("measured_accel_m_s2", (now - _prev_v[i]) / maxf(delta, 0.0001))
		_prev_v[i] = now

	if not _finished:
		for i in _carts.size():
			# The cart's LEADING FACE, not its origin: the finish gate is a wall,
			# so the body stops half its own length short of it and an origin test
			# can never fire.
			if is_instance_valid(_carts[i]) \
					and bool(_carts[i].call("front_reached", FINISH_M)):
				# The gate is a real wall. Intensity comes from the speed the body
				# actually had when it reached it, not from a fixed loudness.
				var hit_v: float = _approach_v[i] if i < _approach_v.size() else 0.0
				_sim_audio.impact(clampf(hit_v / 8.0, 0.25, 1.0))
				_finished = true
				# `_reach_complete()` is what moves the lab to COMPLETE, which is
				# the only state that enables MARK COMPLETE. Calling it here rather
				# than only flagging `_finished` is what makes this lab claimable
				# at all - the other two labs both do it.
				_reach_complete()
				break

	_update_camera(delta)
	_push_to_drawer()

## Steps the shared follow camera against the two carts. The camera frames
## BOTH carts at every separation, so the race is never half off-screen, and
## it is smoothed so the frame does not jump when one cart is reset.
func _update_camera(delta: float) -> void:
	if _cam == null:
		return
	if _carts.size() >= 2 and is_instance_valid(_carts[0]) and is_instance_valid(_carts[1]):
		var xa: float = float(_carts[0].call("travelled_m"))
		var xb: float = float(_carts[1].call("travelled_m"))
		var va: float = float(_carts[0].call("speed_m_s"))
		var vb: float = float(_carts[1].call("speed_m_s"))
		var mid: float = (xa + xb) * 0.5
		var vmid: float = (va + vb) * 0.5
		var frame_span: float = absf(xa - xb)
		_cam.update(delta, mid, vmid, _stage.size.x, LabUnits.PX_PER_M,
			CAMERA_SPAN_M, frame_span)

## Physics -> presentation. One conversion, in the lab.
func _push_to_drawer() -> void:
	if not is_instance_valid(_drawer):
		return
	var n: int = _carts.size()
	if _xs.size() != n:
		_xs.resize(n)
		_fs.resize(n)
		_rs.resize(n)
		_cs.resize(n)
		_ms.resize(n)
	for i in n:
		if is_instance_valid(_carts[i]):
			_xs[i] = float(_carts[i].call("travelled_m"))
			_fs[i] = _force[i] if _pushing else 0.0
			_rs[i] = float(_carts[i].call("wheel_roll"))
			_cs[i] = int(_carts[i].call("cargo_blocks"))
			_ms[i] = _total_mass(i)
		else:
			_xs[i] = 0.0
			_fs[i] = 0.0
			_rs[i] = 0.0
			_cs[i] = 0
			_ms[i] = 0.0
	_drawer.set("road_y_px", float(_world.call("road_y_px")))
	if _phys_debug != null:
		_phys_debug.set("u_to_px", LabUnits.u_to_px(1.0))
		_phys_debug.set("ground_y_px", float(_world.call("road_y_px")))
	_drawer.set("cart_positions_m", _xs)
	_drawer.set("cart_forces_n", _fs)
	_drawer.set("cart_wheel_roll", _rs)
	_drawer.set("cart_cargo_blocks", _cs)
	_drawer.set("cart_readout_mass_kg", _ms)
	# The camera is the scenery's only scroll source; the parallax layers
	# follow it.
	_drawer.set("cam_x_m", _cam.cam_x_m if _cam != null else 0.0)
	_drawer.set("zoom", _cam.zoom if _cam != null else 1.0)
	_drawer.set("pushing", _pushing)
	# Seats the students from the values just pushed in, BEFORE the stage
	# repaints. Layout, not painting: see `force_drawer.refresh_layout`.
	_drawer.call("refresh_layout")
	_drawer.queue_redraw()

## Live values read back from the bodies, not recomputed for display.
##
## `F` and `m` are the learner's INPUTS, so they are the dialled values.
## `a` is MEASURED from consecutive velocities, because that is the only one of
## the three that the solver - not this script - produces. The analytic F/m is
## the prediction, and the formula panel prints it right beside this number.
func _update_hud() -> void:
	for i in _carts.size():
		var cart := _carts[i]
		var v: float = float(cart.call("speed_m_s")) if is_instance_valid(cart) else 0.0
		var measured: float = float(cart.get("measured_accel_m_s2")) \
			if is_instance_valid(cart) else 0.0
		set_hud(_hud_f[i], "F: %d N" % int(_force[i]))
		set_hud(_hud_m[i], "m: %d kg" % int(_total_mass(i)))
		set_hud(_hud_a[i], "a: %.2f m/s²" % measured)
		set_hud(_hud_v[i], "v: %.2f m/s" % v)
	if is_instance_valid(_analysis_value) and not _carts.is_empty():
		var measured_a: float = float(_carts[0].get("measured_accel_m_s2"))
		_analysis_value.text = "Trial A:  a = %.2f m/s²" % measured_a
		_analysis_detail.text = "F %d N  ÷  m %d kg\nTrial B:  F %d N  ÷  m %d kg" \
			% [int(_force[0]), int(_total_mass(0)),
				int(_force[1]), int(_total_mass(1))]
	_refresh_formula()
	if _session_no == 5:
		_refresh_fma()

## Places the carts at their start lines and clears all velocity, so RESET
## leaves no stale state.
##
## The seating goes through the cart's own `seat_at`, which sets the position
## AND re-applies it from the physics server's own hook. Writing `position`
## from here did not stick: the server read the jump as motion, so the cart
## was flung on the first tick, and the SECOND cart was flung into the finish
## gate, which completed the experiment before the learner had done anything.
## The carts are also seated 0.44 m too low by the old arithmetic - inside the
## road slab - so the solver ejected them even when the write did land.
func _place_carts() -> void:
	if _session_no == 3:
		# The trials lab still has to seat the WORLD, not just the cart. This
		# branch used to return before `place_road_at_px` ran, so the road stayed
		# at the physics world's local origin (y = 0, i.e. 1.2 m down = 31 px)
		# and the drawer painted the whole stage as a dark slab with the trial
		# markers pinned to its top edge. The cart was seated on the real road
		# but drawn against the wrong one. Measured at both 1280x720 and
		# 800x480: the road line sat 31 px from the top of the stage instead of
		# two thirds down it.
		_place_trials_road()
		_trials_reset()
		return
	var road: float = float(_world.call("road_surface_m"))
	# Put the road surface seventy per cent down the stage: enough sky for the
	# world, and a shallow asphalt band that reads as a road rather than a void.
	_world.call("place_road_at_px", _stage.size.y * 0.70)
	for i in _carts.size():
		var cart := _carts[i]
		if not is_instance_valid(cart):
			continue
		cart.call("seat_at", _start_x_m(i), road)
		if i < _prev_v.size():
			_prev_v[i] = 0.0
	_pushing = false
	# The camera goes back to the start lines with the carts.
	if _cam != null:
		_cam.reset((_start_x_m(0) + _start_x_m(1)) * 0.5,
			_stage.size.x, LabUnits.PX_PER_M, CAMERA_SPAN_M)
	_push_to_drawer()

func _reset_sim() -> void:
	if _session_no == 3:
		_trials_reset()
		return
	_finished = false
	_place_carts()
	_refresh_formula()

## ------------------------------------------------------ Session 3 — trials lab methods (CR-006)

## Puts the trials road at the same seventy-per-cent band the race lab uses and
## republishes that line to every painter that draws against it. Called from
## the deferred layout pass, because the stage has no height before the
## container has laid it out.
func _place_trials_road() -> void:
	if not is_instance_valid(_world) or not is_instance_valid(_stage):
		return
	_world.call("place_road_at_px", _stage.size.y * 0.70)
	var road_px: float = float(_world.call("road_y_px"))
	if is_instance_valid(_drawer):
		_drawer.set("road_y_px", road_px)
	if _trials_arrows != null and is_instance_valid(_trials_arrows):
		_trials_arrows.set_road_y_px(road_px)
	# Frame the whole trial: the start line at 2 m through the finish gate at
	# 15 m. Without this the trials lab inherited the RACE camera, which is
	# centred on the two race start lines - so the trial cart was painted
	# against the far left edge, half outside the stage. `TRIALS_CAM_SPAN_M`
	# was declared for exactly this purpose and never used.
	if _cam != null and is_instance_valid(_drawer):
		_cam.reset(TRIALS_CAM_SPAN_M * 0.5, _stage.size.x,
			LabUnits.PX_PER_M, TRIALS_CAM_SPAN_M)
		_drawer.set("cam_x_m", _cam.cam_x_m)
		_drawer.set("zoom", _cam.zoom)

func _setup_trials() -> void:
	# The two-cart race is Session 4; the trials lab replaces it: the race
	# carts leave the world, and the trials cart is painted by the drawer's
	# first slot (the second slot is parked off-screen so nothing the drawer
	# paints is visible where the trials cart is not).
	for cart in _carts:
		if is_instance_valid(cart):
			cart.set_visible(false)
			# The race carts belong to Session 4. They are not part of this lab,
			# but they are still live rigid bodies sharing its physics space, and
			# the solver coupled them to the trials cart on the reverse run -
			# measured: the three bodies exchanged momentum as one inelastic
			# system (2 kg at -2.85 m/s with two parked 20 kg carts settling to
			# -0.136 m/s), which destroyed trial 3's final speed. Removing them
			# from the world keeps the trials solver to the one body it models.
			cart.queue_free()
	_carts.clear()
	_trials_cart = preload("res://scripts/simulation/lab_cart.gd").new()
	_trials_cart.name = "TrialsCart"
	_world.add_child(_trials_cart)
	_trials_cart.set("chassis_mass_override", TRIALS_MASS)
	_trials_arrows = preload("res://scenes/sim_second/velocity_arrows.gd").new()
	_trials_arrows.name = "TrialsVelocityArrows"
	_stage.add_child(_trials_arrows)
	_trials_arrows.set_road_y_px(float(_world.call("road_y_px")))
	_drawer.set("road_y_px", float(_world.call("road_y_px")))
	# TYPED arrays. The drawer's properties are `Array[float]` / `Array[int]`,
	# and assigning an untyped literal through `set()` is rejected at runtime -
	# so every one of these was silently ignored and the drawer kept its
	# defaults (both carts at 0 m, mass 0 kg). Seen in the Session 3 capture as
	# one cart parked at the road's origin with a "m = 0 kg" plate.
	var start_x: Array[float] = [0.0, -50.0]
	var no_force: Array[float] = [0.0, 0.0]
	var no_mass: Array[float] = [0.0, 0.0]
	var no_roll: Array[float] = [0.0, 0.0]
	var no_cargo: Array[int] = [0, 0]
	_drawer.set("cart_positions_m", start_x)
	_drawer.set("cart_forces_n", no_force)
	_drawer.set("cart_readout_mass_kg", no_mass)
	_drawer.set("cart_wheel_roll", no_roll)
	_drawer.set("cart_cargo_blocks", no_cargo)
	# The trials lab reads its own speed labels; the race chips would report
	# the invisible race carts, so they are hidden. Hide the chip's whole
	# PANEL, not just the Label: `add_hud_chip` returns the label, and hiding
	# only that left eight empty navy-outline pills across the bottom of the
	# stage. Visible in the 1280x720 Session 3 capture.
	for chip in _hud_f + _hud_m + _hud_a + _hud_v:
		set_hud_chip_visible(chip, false)
	_trials_reset()

## Puts the trials cart at its start on the road with the trial's initial
## speed and net force, the way `seat_at` guarantees the physics server sees
## the seat before anything else runs.
func _trials_cart_seat() -> void:
	var trial := TRIALS[_trials_idx] as Dictionary
	var road: float = float(_world.call("road_surface_m"))
	var cart := _trials_cart
	if not is_instance_valid(cart):
		return
	cart.call("seat_at", TRIALS_START_X, road)
	# `seat_at` zeroes the velocity when it snaps into place; the write above
	# already set the trial's speed when the writes stuck, so this repairs
	# the snap tick when they did not.
	cart.set("linear_velocity", Vector2(LabUnits.m_to_u(float(trial["v0"])), 0.0))
	cart.set("angular_velocity", 0.0)
	cart.set("_pending_seat", false)
	# No force at seat time: it is handed to the solver only once the trial
	# is running, so the cart's speed stays the trial's initial speed until
	# then instead of drifting under the force early.
	cart.call("apply_forces", 0.0, 0.0)
	cart.set("measured_accel_m_s2", LabUnits.accel(float(trial["f"]), TRIALS_MASS))
	cart.set("force_n", float(trial["f"]))
	cart.set("net_n", float(trial["f"]))
	_trials_v_measured = float(trial["v0"])
	_trials_vel_locked = false

## The labels around the trials panel: the info line names the trial's setup,
## and the before/after speed labels name the speeds in m/s.
func _trials_update_labels() -> void:
	var trial := TRIALS[_trials_idx] as Dictionary
	if is_instance_valid(_trials_info):
		_trials_info.text = Localization.tf("trials_desc",
			[float(trial["v0"]), float(trial["f"]), TRIALS_MASS])
	if is_instance_valid(_trials_before_speed):
		_trials_before_speed.text = Localization.tf("trials_before", float(trial["v0"]))
	if is_instance_valid(_trials_after_speed):
		_trials_after_speed.text = Localization.tf("trials_after", 0.0)

## Sets everything back for the current trial: the cart back at its start
## with the trial's initial speed, the before/after arrows in their places,
## the MC question shown again and the feedback cleared.
func _trials_reset_phase() -> void:
	_trials_phase = "before"
	_trials_timer = 0.0
	_trials_v_final = 0.0
	_trials_fb.text = ""
	# The four answer plates are ONE set shared by every trial. Without this
	# they kept trial 1's options while trials 2 and 3 graded against their
	# own `correct` index - the learner was graded on options they could not
	# see.
	var trial_now := TRIALS[_trials_idx] as Dictionary
	var keys: Array = trial_now["option_keys"]
	for i in _trials_mc_buttons.size():
		if is_instance_valid(_trials_mc_buttons[i]) and i < keys.size():
			_trials_mc_buttons[i].text = Localization.t(keys[i])
	_trials_retry_btn.visible = false
	_trials_run_btn.disabled = false
	_trials_run_btn.text = Localization.t("trials_run_trial")
	_show_trials_mc(true)
	_trials_cart_seat()
	# Publish the seated state BEFORE the learner presses RUN. Without this the
	# drawer still held its setup values (x = 0 m, mass = 0 kg), so the cart
	# was painted at the road's origin and its read-out plate said "m = 0 kg"
	# until the first tick of a run. Measured at 1280x720 and 800x480.
	_push_trials_to_drawer()
	_trials_update_labels()
	_trials_arrows.set_before(TRIALS_START_X, float(TRIALS[_trials_idx]["v0"]))
	_trials_arrows.set_after(TRIALS_START_X, 0.0)
	_push_trials_to_drawer()

func _trials_reset() -> void:
	_trials_fb.text = ""
	_trials_idx = 0
	_trials_reset_phase()

## Pushes the trials cart's state into the drawer: one painted cart (the
## trials cart) plus a parked slot for the race carts that stays off-screen.
func _push_trials_to_drawer() -> void:
	if not is_instance_valid(_drawer):
		return
	var trial := TRIALS[_trials_idx] as Dictionary
	var cart := _trials_cart
	var x_m: float = 0.0
	if is_instance_valid(cart):
		x_m = float(cart.call("travelled_m"))
	var running := _trials_phase == "running"
	# Typed arrays - see the note in `_setup_trials`.
	var positions: Array[float] = [x_m, -50.0]
	var forces: Array[float] = [float(trial["f"]) if running else 0.0, 0.0]
	var masses: Array[float] = [TRIALS_MASS, 0.0]
	var rolls: Array[float] = [
		float(cart.call("wheel_roll")) if is_instance_valid(cart) else 0.0, 0.0]
	var cargo: Array[int] = [0, 0]
	_drawer.set("cart_positions_m", positions)
	_drawer.set("cart_forces_n", forces)
	_drawer.set("cart_readout_mass_kg", masses)
	_drawer.set("cart_wheel_roll", rolls)
	_drawer.set("cart_cargo_blocks", cargo)
	_drawer.set("pushing", running)
	_drawer.call("refresh_layout")
	_drawer.queue_redraw()

## Pressing RUN: starts the lab if it is not running, and flags the trial as
## in progress (the Run button shows "Running..." and disables).
func _on_trials_run() -> void:
	# Once the third trial is answered the lab is COMPLETE and `_simulate` no
	# longer steps; starting a "run" here would disable the button forever with
	# no way to finish it.
	if state == LabState.COMPLETE:
		return
	AudioManager.sfx("sim_start")
	if state != LabState.RUNNING:
		start_lab()
	_sim_audio.push(0.6)
	if _trials_phase != "running":
		_trials_phase = "running"
		_trials_timer = 0.0
		_trials_run_btn.disabled = true
		_trials_run_btn.text = Localization.t("trials_running")
		_trials_v_measured = float(_trials_cart.call("speed_m_s"))
		_trials_arrows.set_before(TRIALS_START_X, _trials_v_measured)

## The trials step: while running, hand the trial's net force to the solver
## and, when the trial's duration is up, freeze the run and record the
## measured final speed and the AFTER arrow.
func _simulate_trials(delta: float) -> void:
	var trial := TRIALS[_trials_idx] as Dictionary
	if _trials_phase == "running":
		var cart := _trials_cart
		if not is_instance_valid(cart):
			_trials_phase = "before"
			return
		if not _trials_vel_locked:
			# `seat_at`'s snap tick wipes any velocity written before it;
			# repair it on the first tick.
			if absf(float(cart.call("speed_m_s"))) < 0.5:
				cart.set("linear_velocity",
					Vector2(LabUnits.m_to_u(float(trial["v0"])), 0.0))
			_trials_vel_locked = true
		cart.call("apply_forces", float(trial["f"]), 0.0)
		_trials_v_measured = float(cart.call("speed_m_s"))
		_sim_audio.update_rolling("trial_cart", absf(_trials_v_measured), 8.0)
		_trials_timer += delta
		_trials_arrows.set_before(TRIALS_START_X, _trials_v_measured)
		_push_trials_to_drawer()
		if _trials_timer >= TRIALS_DURATION:
			cart.call("apply_forces", 0.0, 0.0)
			_trials_v_final = float(cart.call("speed_m_s"))
			_trials_phase = "after"
			_trials_after_speed.text = Localization.tf("trials_after", _trials_v_final)
			_sim_audio.stop_loop("trial_cart")
			AudioManager.play_ui_sound("confirm")
			_trials_arrows.set_after(
				maxf(TRIALS_START_X, float(cart.call("travelled_m"))), _trials_v_final)
			_show_trials_mc(true)
			_trials_run_btn.disabled = false
			_trials_run_btn.text = Localization.t("trials_run_trial")
			_push_trials_to_drawer()
	elif _trials_phase == "before":
		_trials_timer = 0.0
		_push_trials_to_drawer()

func _show_trials_mc(show: bool) -> void:
	for b in _trials_mc_buttons:
		b.visible = show
		b.disabled = (not show) or (_trials_phase != "after")

## Answers the trial's multiple-choice question. On the correct answer, the
## run advances (or completes at the third trial); on a wrong answer the
## feedback explains what actually happened and the learner retries.
func _trials_answer(idx: int) -> void:
	var trial := TRIALS[_trials_idx] as Dictionary
	if _trials_phase != "after":
		return
	var correct: int = int(trial["correct"])
	var phrase := Localization.t(trial["option_keys"][correct])
	if idx != correct:
		AudioManager.sfx("wrong")
		_trials_fb.text = Localization.tf("trials_try_again", phrase)
		_show_trials_mc(false)
		_trials_retry_btn.visible = true
		return
	AudioManager.sfx("correct")
	_trials_fb.text = Localization.tf("trials_correct",
		[float(trial["f"]), TRIALS_MASS, LabUnits.accel(float(trial["f"]), TRIALS_MASS), phrase])
	_show_trials_mc(false)
	if _trials_idx + 1 >= TRIALS.size():
		_reach_complete()
	else:
		_trials_idx += 1
		_trials_reset_phase()

func _trials_retry() -> void:
	AudioManager.sfx("click")
	_trials_reset_phase()
	_trials_fb.text = ""

## ------------------------------------------------------ Session 5 — FMA demonstration methods (CR-008)

func _setup_fma() -> void:
	# The FMA demonstration shows a table of runs, so the two-cart race is
	# out of the world; nothing physical is driven in this lab. The unused race
	# carts are removed with it - see `_setup_trials` for why leaving live
	# rigid bodies in the solver corrupts a run.
	for cart in _carts:
		if is_instance_valid(cart):
			cart.set_visible(false)
			cart.queue_free()
	_carts.clear()
	_refresh_fma()

## Recomputes the demonstration's acceleration display and the formula
## panel from the sliders. The mass and force are clamped to the control
## ranges the slider cannot leave anyway, so a = F/m is always well defined.
func _refresh_fma() -> void:
	_fma_mass = clampf(_fma_mass, 1.0, 10.0)
	_fma_force = clampf(_fma_force, 2.0, 20.0)
	_fma_accel = LabUnits.accel(_fma_force, _fma_mass)
	if is_instance_valid(_fma_accel_label):
		_fma_accel_label.text = Localization.tf("fma_accel", _fma_accel)
	if is_instance_valid(_formula_label):
		_formula_label.text = sim_formula()

func _simulate_fma(delta: float) -> void:
	# The F = ma demonstration is analytic: the acceleration displays follow
	# the sliders, so the physics is kept in the lab's own math.
	_refresh_fma()

## Answers one of the two comparison questions. On the correct answer it
## records the question answered; when both are answered the lab completes.
## On a wrong answer it shows the explanatory feedback and enables Retry.
func _fma_answer(q: int, idx: int) -> void:
	var correct: int = int(Localization.t("fma_q%d_c" % q))
	var fb := _fma_q1_fb if q == 1 else _fma_q2_fb
	var retry := _fma_q1_retry if q == 1 else _fma_q2_retry
	if idx == correct:
		AudioManager.sfx("correct")
		if q == 1:
			_fma_q1_answered = true
		else:
			_fma_q2_answered = true
		fb.text = Localization.t("mc_correct")
		retry.visible = false
		if _fma_q1_answered and _fma_q2_answered:
			_reach_complete()
	else:
		AudioManager.sfx("wrong")
		fb.text = Localization.t("fma_q%d_e" % q)
		retry.visible = true

func _fma_retry(q: int) -> void:
	AudioManager.sfx("click")
	var fb := _fma_q1_fb if q == 1 else _fma_q2_fb
	var retry := _fma_q1_retry if q == 1 else _fma_q2_retry
	fb.text = ""
	retry.visible = false

## Applies one of the four runs to the sliders, so the student can compare
## the run's numbers with what the sliders show and with the table row.
func _fma_use_run(idx: int) -> void:
	var run := FMA_RUNS[idx] as Dictionary
	AudioManager.sfx("select")
	_fma_mass = float(run["mass"])
	_fma_force = float(run["force"])
	if _fma_mass_slider != null:
		_fma_mass_slider.value = _fma_mass
	if _fma_force_slider != null:
		_fma_force_slider.value = _fma_force
	_refresh_fma()

func _mark_complete() -> void:
	GameState.complete_simulation("second")
