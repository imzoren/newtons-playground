extends "res://scripts/simulation/simulation_base.gd"

## THIRD LAW OF MOTION - ACTION & REACTION
##
## LEFT  : Cart A mass, Cart B mass, SPRING PUSH, RELEASE, then the transport
## CENTER: Cart A and Cart B on a road, held together by a compressed spring.
##         RELEASE lets go: the spring pushes the two carts APART, one force
##         arrow on each cart, and the two carts end up at different speeds.
## RIGHT : three numbered inquiry challenges
##
## =========================================================================
## PHYSICS ARCHITECTURE
## =========================================================================
##
## Two real `RigidBody2D` bodies inside one metre-scaled `lab_world`:
##
##   Cart A  mass = the learner's Cart A slider, default 2 kg
##   Cart B  mass = the learner's Cart B slider, default 4 kg
##
## They are SIBLINGS. Neither is parented to the other and neither reads the
## other's transform. Nothing in this script assigns a position or a velocity
## during a run - it hands forces to the solver and reads the result back:
##
##   _simulate()      compute the ONE spring force, hand it to both carts as
##                    exact negatives, read momenta back
##   _update_hud()    format numbers that came out of the bodies
##   _push_to_drawer()  metres -> pixels, ONE conversion, for presentation
##
## The previous implementation was the opposite of that: a private 9 px/m
## factor, an explicit-Euler velocity, a raw pixel position advanced by hand,
## a resistance term scaled by an unexplained trailing factor of 3.0, and a
## hard stop at 86% of the stage width which was a teleport dressed as a
## boundary. It could not be wrong about a = F/m because it never computed one.
##
## =========================================================================
## THE WORKED EXAMPLE
##
##   m_A = 2 kg, m_B = 4 kg, spring push 5  ->  F = 10 N
##
##   a_A = 10 / 2 = 5.00 m/s²        a_B = 10 / 4 = 2.50 m/s²
##
## Twice the acceleration on the lighter cart, from the SAME force. That ratio is
## the screen. And because the two forces are exact negatives and nothing else
## is acting, the total momentum stays at zero throughout:
##
##   pA + pB = 0
##
## which is read out as two independently measured momenta summed, not asserted.
##
## =========================================================================
## UNITS
##
## Metres, kg, newtons, via `LabUnits`. The only pixel values produced here are
## for the drawer.

## Metres of road. The carts start near the middle and fly apart, so the span has
## to hold both of them plus their travel with room to spare. Sized against the
## cart footprint: 3.00 m of cart on a 20 m span is 15% of the stage, against the
## reference's 54 px of cart in a 340 px stage, which is 16%.
const SPAN_M := 20.0
## Barrier either side, so a cart that reaches the end is stopped by CONTACT
## rather than by this script clamping its position.
const BARRIER_INSET_M := 1.2
## Where the spring is at rest, metres between the two cart faces. Shared with
## `lab_spring.gd`, which owns the spring's own constants.
const REST_GAP_M := 1.40

## Speed at which the lab decides the spring has demonstrably done something,
## m/s. Below this the demonstration has not started and the run cannot complete.
const ARM_SPEED := 0.35
## How far the carts must END UP further apart than the spring's rest gap before
## the run counts, m. A real observation of separation rather than a timer.
const SEPARATION_TARGET_M := 2.20
## Latch stiffness while the carts are held, N/m.
##
## The latch is a REAL force in newtons, not a position clamp. It has to be
## real because the spring's compression is read off the carts' actual positions:
## if they were pinned by writing `position`, the spring would be reporting a
## compression the solver had no part in. A controller toward the seat is the
## honest version of "the launcher is held shut".
##
## ## Why this is SOFT
##
## This used to be 4000 N/m, chosen on the semi-implicit Euler stability bound
## `dt^2 * K / m < 4`. That bound is right for the *model* and wrong for the
## engine: Godot's 2D solver is a TGS-Soft solver that applies `constant_force`
## across its own internal sub-steps, so the effective integration the body
## actually sees is not the one the arithmetic assumes. Measured, at the old
## stiffness the latch DIVERGED from its very first tick:
##
##   v: 0 -> -900 -> -1520 -> -2483 -> -7.4e5 -> -8.2e9 -> ... -> NaN
##
## and the runaway force is what produced the NaN the crash audit reports.
##
## Nothing needs a stiff latch. While the carts are held, the only horizontal
## force in the world is the latch itself - the spring is deliberately NOT
## applied while it is wound (a real launcher does not push on its catches), and
## the road is frictionless here so momentum conservation is not at risk. So the
## latch only ever has to cancel solver drift and hold a seat, and a gentle
## spring does that with a fraction of the stiffness and far more numerical
## headroom. Every cart mass this lab offers is at least 1 kg.
const LATCH_K_N_PER_M := 400.0

## Hard ceiling on the latch force, N.
##
## A second, independent bound on top of the soft stiffness. `dt^2 * K / m` is
## an estimate of a condition the integrator will satisfy; this is a statement
## about what this lab is willing to hand the solver, and it holds even if a
## future stiffness or mass combination makes the estimate wrong again. At
## 400 N/m a 1 kg cart sees 400 m/s^2, which is already far more than holding a
## seated cart needs, so this never engages in normal use - it is a guard, not a
## behaviour.
const LATCH_MAX_N := 400.0

## Target damping ratio for the latch. 1.0 is critical damping - the fastest the
## seat can be reached without overshooting, which is what a launcher catch
## behaves like.
##
## The RATIO is the tunable; the resulting newtons are then CLAMPED to what the
## solver can integrate. See `_latch_c` for why that clamp is not optional.
const LATCH_DAMPING_RATIO := 1.0
## Safety factor on the clamp. 1.0 is the theoretical edge; this keeps a margin
## for a tick that runs long.
const LATCH_DAMP_SAFETY := 0.9

## Preset masses and spring push, matching the reference's slider defaults.
const DEFAULT_MASS_A := 2.0
const DEFAULT_MASS_B := 4.0
const DEFAULT_PUSH := 5.0

## Learner controls.
var _mass_a: float = DEFAULT_MASS_A
var _mass_b: float = DEFAULT_MASS_B
var _spring_push: float = DEFAULT_PUSH
var _release_btn: Button

## Live body references.
var _world: Node2D
var _cart_a: RigidBody2D
var _cart_b: RigidBody2D

## Presentation only.
var _drawer: Control
## The shared follow camera. Frames BOTH carts at every separation.
var _cam

## True once the spring has been let go.
var _released: bool = false
## Arming gate, so a run cannot complete before anything has happened.
var _armed: bool = false
## Seated centres in world units, recomputed whenever the spring is re-wound.
var _seat_a_u: float = 0.0
var _seat_b_u: float = 0.0
## Previous velocities, for the measured acceleration.
var _prev_va: float = 0.0
var _prev_vb: float = 0.0
## Edge latches for the two end barriers. A cart can rest against a barrier for
## many ticks; the impact must be one event, not a loop.
var _a_hit: bool = false
var _b_hit: bool = false
## Set by the physics step, read by the HUD.
var _force_a_n: float = 0.0
var _force_b_n: float = 0.0

## HUD chips.
var _hud_fa: Label
var _hud_fb: Label
var _hud_p: Label

func sim_title() -> String:
	return Localization.t("third_law_of_motion").to_upper()

func guide_play_text() -> String:
	return Localization.t("release")

func transport_primary_text() -> String:
	return Localization.t("release")

func _on_play() -> void:
	# PAUSED shows RESUME on this plate. Resume must continue the run; routing
	# it to _on_release would return at once (release needs RUNNING) and the
	# plate would look alive but do nothing.
	if state == LabState.PAUSED:
		super._on_play()
		return
	_on_release()

func release_done() -> bool:
	return _released

func sim_objective() -> String:
	return Localization.t("objective_third")

func sim_subtitle() -> String:
	return Localization.t("action_and_reaction")

func sim_formula() -> String:
	return "F_A = -F_B\nF = m · a\na = F / m\np_A + p_B = 0"

# ------------------------------------------------- completion board content

func completion_summary() -> String:
	return Localization.t("completion_third_summary")

## Every value is read out of the carts at the moment the run completes: the
## masses the solver is using, the exact force pair it was handed, and the two
## independently measured momenta summed into the conservation check.
func completion_result() -> String:
	if not (is_instance_valid(_cart_a) and is_instance_valid(_cart_b)):
		return ""
	var m_a: float = float(_cart_a.call("mass_kg"))
	var m_b: float = float(_cart_b.call("mass_kg"))
	var p_total: float = float(_cart_a.call("momentum_kg_m_s")) \
		+ float(_cart_b.call("momentum_kg_m_s"))
	return Localization.t("completion_third_result") % [
		absf(_force_a_n), m_a, LabUnits.accel(_force_a_n, m_a),
		m_b, LabUnits.accel(_force_b_n, m_b), p_total]

func completion_concept() -> String:
	return Localization.t("completion_third_concept")

func completion_takeaway() -> String:
	return Localization.t("completion_third_takeaway")

# ------------------------------------------------------------------ setup

func _setup() -> void:
	# Layer order is explicit and load-bearing, exactly as in sim_first:
	#   1. lab_world - the road, then the two rigid bodies. The road is an
	#      explicit first child, so it always paints under the bodies.
	#   2. the drawer - the carts, the coil and the force arrows, all in pixel
	#      space. Added last so nothing paints over the bodies' colliders.
	_world = preload("res://scripts/simulation/lab_world.gd").new()
	_stage.add_child(_world)
	# FRICTIONLESS ROAD, and that is a deliberate choice rather than an omission.
	#
	# This lab's headline read-out is `pA + pB = 0`, and momentum is only conserved
	# if nothing outside the cart pair is acting along x. Road friction is exactly
	# such an external force: at the default 0.02 coefficient it is a real 0.4-0.8 N
	# on these carts, and although it points the same way on both of them it is not
	# equal and opposite, so the total would creep steadily off zero and the one
	# number the reference prints as exactly 0 would quietly be a lie.
	#
	# A rolling cart on a level road losing energy to rolling resistance is the
	# more realistic model, and the First Law screen models it. Here the carts are
	# meant to be idealised: the spring's own damping is internal and so removes
	# energy WITHOUT touching momentum, which is the honest way to make them coast.
	# The barriers at either end still stop them by contact when the run ends.
	_world.call("build_ground", SPAN_M, 0.0)
	# TWO barriers. `build_barrier` names both "Barrier" and Godot uniquifies
	# the second, so both return values are kept rather than looked up by name.
	_world.call("build_barrier", BARRIER_INSET_M)
	_world.call("build_barrier", SPAN_M - BARRIER_INSET_M)

	var cart_script := preload("res://scripts/simulation/lab_spring_cart.gd")
	_cart_a = cart_script.new()
	_cart_a.set("cart_label", "A")
	_world.add_child(_cart_a)
	_cart_b = cart_script.new()
	_cart_b.set("cart_label", "B")
	_world.add_child(_cart_b)

	_drawer = preload("res://scripts/simulation/reaction_drawer.gd").new()
	_cam = preload("res://scripts/simulation/follow_camera.gd").new()
	_cam.reset(SPAN_M * 0.5, _stage.size.x if is_instance_valid(_stage) else 0.0,
		LabUnits.PX_PER_M, SPAN_M)
	_drawer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drawer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drawer.set("px_per_m", LabUnits.PX_PER_M)
	_drawer.set("cart_w_m", float(_cart_a.call("body_w_m")))
	_drawer.set("cart_h_m", float(_cart_a.call("body_h_m")))
	_drawer.set("wheel_radius_m", float(_cart_a.call("wheel_radius_m")))
	_drawer.set("rest_gap_m", REST_GAP_M)
	_stage.add_child(_drawer)

	_hud_fa = add_hud_chip("F A:")
	_hud_fb = add_hud_chip("F B:")
	_hud_p = add_hud_chip("p:")

	if _phys_debug != null:
		_phys_debug.set("bodies", [_cart_a, _cart_b] as Array[Node2D])
		_phys_debug.set("u_to_px", LabUnits.u_to_px(1.0))

	# The stage has no size until the container has laid it out, and the seat
	# positions depend on the span, so lay the road out one frame later.
	_place_bodies.call_deferred()

# ------------------------------------------------------------------ controls

func _build_controls_panel(host: Control) -> void:
	if _compact_view:
		var content := VBoxContainer.new()
		content.add_theme_constant_override("separation", int(3 * _k))
		_build_controls_body(content)
		_wrap_compact_tabs(host, content, [Localization.t("experiment_setup"),
			Localization.t("experiment_actions")], 3)
	else:
		_build_controls_body(host)

func _build_controls_body(host: Control) -> void:
	# The shared fixed plate already carries the EXPERIMENT CONTROLS title and
	# pictogram, so the body begins with the first experiment control.
	if not _compact_view:
		control_group(host, Localization.t("experiment_setup"))

	# Both masses are live-editable. A body that has not been created yet cannot
	# be touched, so the sliders write the field and `_place_bodies` applies it;
	# once a run is going, changing a mass changes it immediately and the whole
	# point of challenge 2 is watching what happens to the pair when you do.
	add_slider(host, Localization.t("cart_a_mass"), 1.0, 10.0, _mass_a, 1.0,
		" kg", func(v: float) -> void:
			_mass_a = v
			_apply_mass_a()
			_refresh_formula())
	add_slider(host, Localization.t("cart_b_mass"), 1.0, 10.0, _mass_b, 1.0,
		" kg", func(v: float) -> void:
			_mass_b = v
			_apply_mass_b()
			_refresh_formula())
	add_slider(host, Localization.t("spring_push"), 1.0, 10.0, _spring_push,
		1.0, "", func(v: float) -> void:
			_spring_push = v
			# Re-winding the spring only means anything before RELEASE; afterwards
			# the spring is already doing what it was wound to do, and moving the
			# carts mid-flight would teleport them out of their own momentum.
			if not _released:
				_place_bodies()
			_refresh_formula())

	# RELEASE is a latch, not a hold, for the same reason BRAKE is one on the
	# First Law screen: a hold-to-push control is a trap on a touchscreen, and
	# letting go mid-release would be the experiment being interrupted by the
	# interface.
	if not _compact_view:
		control_group(host, Localization.t("experiment_actions"))
	_release_btn = RefUI.sim_button(Localization.t("release"), "go", _k)
	_release_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_release_btn.pressed.connect(_on_release)
	host.add_child(_release_btn)

	add_transport(host)

func _build_challenges(host: Control) -> void:
	host.add_child(_mini_section_header(Localization.t("inquiry_challenges"),
		"bulb", _law_accent()))
	add_challenge(host, 1, Localization.t("sim3_challenge_1"))
	add_challenge(host, 2, Localization.t("sim3_challenge_2"))
	add_challenge(host, 3, Localization.t("sim3_challenge_3"))

# ------------------------------------------------------------------ placement

## Puts the road where the reference has it, seats both carts at the wound
## spring's compression, and clears every trace of the last run.
func _place_bodies() -> void:
	if not (is_instance_valid(_world) and is_instance_valid(_cart_a)
			and is_instance_valid(_cart_b)):
		return
	# Road surface about two thirds down the stage, the band the reference uses.
	_world.call("place_road_at_px", _stage.size.y * 0.70)
	var road: float = float(_world.call("road_surface_m"))

	# Both carts are wound to the same compression, centred on the middle of the
	# span, so the pair is symmetric and "which one went further" is decided by
	# the masses alone.
	var seat_gap: float = LabSpring.seat_gap_m(_spring_push)
	var centre_m: float = SPAN_M * 0.5
	var half_w: float = float(_cart_a.call("body_w_m")) * 0.5
	_seat_a_u = LabUnits.m_to_u(centre_m - seat_gap * 0.5 - half_w)
	_seat_b_u = LabUnits.m_to_u(centre_m + seat_gap * 0.5 + half_w)

	_cart_a.call("seat_at", LabUnits.u_to_m(_seat_a_u), road)
	_cart_b.call("seat_at", LabUnits.u_to_m(_seat_b_u), road)
	_apply_mass_a()
	_apply_mass_b()

	_released = false
	_a_hit = false
	_b_hit = false
	_armed = false
	_prev_va = 0.0
	_prev_vb = 0.0
	_force_a_n = 0.0
	_force_b_n = 0.0
	# The camera goes back to the wound pair's midpoint with the carts.
	if _cam != null:
		_cam.reset((LabUnits.u_to_m(_seat_a_u) + LabUnits.u_to_m(_seat_b_u)) * 0.5,
			_stage.size.x, LabUnits.PX_PER_M, SPAN_M)
	if is_instance_valid(_release_btn):
		_release_btn.text = Localization.t("release")
		_release_btn.disabled = false
	settle_interpolation()
	# Re-seating teleports the carts and zeroes their velocity. Changing the
	# SPRING PUSH while PAUSED used to leave the pre-pause motion saved, which
	# RESUME then injected into freshly seated bodies; in COMPLETE it made the
	# bodies live again while the state said finished. Re-freezing overwrites
	# the saved motion with the zeroed state.
	if state == LabState.PAUSED or state == LabState.COMPLETE:
		# The motion saved at pause time belongs to the OLD seating: drop it
		# before re-freezing, or RESUME restores it onto the new one.
		_frozen_motion.clear()
		_freeze_bodies(true)
	_push_to_drawer()
	_refresh_formula()

## Mass sliders reach the bodies. Guarded because the controls panel is built
## BEFORE `_setup()` creates them.
func _apply_mass_a() -> void:
	if is_instance_valid(_cart_a):
		_cart_a.set("mass", maxf(0.1, _mass_a))
		_refresh_formula()

func _apply_mass_b() -> void:
	if is_instance_valid(_cart_b):
		_cart_b.set("mass", maxf(0.1, _mass_b))
		_refresh_formula()

# ------------------------------------------------------------------ release

## RELEASE. Lets the spring go.
##
## The latch is simply dropped; nothing is applied to the carts to make them
## move. Their separation from here on is the spring's own force going into two
## real bodies, and the whole demonstration is in not touching them.
func _on_release() -> void:
	if _released:
		return
	if state == LabState.IDLE:
		start_lab()
	elif state != LabState.RUNNING:
		return
	if not (is_instance_valid(_cart_a) and is_instance_valid(_cart_b)):
		return
	AudioManager.sfx("sim_action")
	_sim_audio.spring_release(clampf(_spring_push / 10.0, 0.35, 1.0))
	_released = true
	if is_instance_valid(_release_btn):
		_release_btn.text = Localization.t("done")
		_release_btn.disabled = true

# ------------------------------------------------------------------ physics

## One fixed step.
##
## Order is deliberate:
##   1. measure the velocities the solver produced on the previous step, so the
##      reported accelerations are measurements
##   2. read ONE spring force off the two bodies' real separation
##   3. hand it to both carts as exact negatives, plus the latch's share while
##      the spring is still held
func _simulate(delta: float) -> void:
	if not (is_instance_valid(_cart_a) and is_instance_valid(_cart_b)):
		return
	if delta <= 0.0:
		return

	# --- 1. what actually happened last step -----------------------------
	var va: float = float(_cart_a.call("speed_m_s"))
	var vb: float = float(_cart_b.call("speed_m_s"))
	_sim_audio.update_rolling("cart_a", absf(va), 7.0)
	_sim_audio.update_rolling("cart_b", absf(vb), 7.0)
	_check_barriers(absf(va), absf(vb))
	_cart_a.set("measured_accel_m_s2", (va - _prev_va) / delta)
	_cart_b.set("measured_accel_m_s2", (vb - _prev_vb) / delta)
	_prev_va = va
	_prev_vb = vb

	# --- 2. the spring, read off the two bodies --------------------------
	var half_w: float = float(_cart_a.call("body_w_m")) * 0.5
	var push: float = LabSpring.push_force_n(_cart_a, _cart_b, half_w)

	# Before RELEASE the spring is wound and the latch holds the carts shut. The
	# spring force is deliberately NOT applied while it is held: a real launcher
	# does not push on the catches. The arrows are 0 N at this point, which is
	# the truth - nothing is pushing yet.
	if _released:
		# A is LEFT of B, so the spring's push is -x on A and +x on B. Both come
		# from the single number above, so they cannot disagree.
		_force_a_n = -push
		_force_b_n = push
		_cart_a.set("spring_force_n", _force_a_n)
		_cart_b.set("spring_force_n", _force_b_n)
		_cart_a.call("apply_forces", _force_a_n)
		_cart_b.call("apply_forces", _force_b_n)
	else:
		_force_a_n = 0.0
		_force_b_n = 0.0
		_cart_a.set("spring_force_n", 0.0)
		_cart_b.set("spring_force_n", 0.0)
		_cart_a.call("apply_forces", _latch_n(_cart_a, _seat_a_u))
		_cart_b.call("apply_forces", _latch_n(_cart_b, _seat_b_u))

	_update_camera(delta)
	_check_scenario(delta)
	_push_to_drawer()
	_refresh_formula()

## Steps the shared follow camera against the pair. The midpoint is the
## subject; the separation is the span that must stay framed, so the two carts
## never leave the screen however far the spring threw them.
## Fires one impact per cart when it first reaches an end barrier. The barrier
## is at `BARRIER_INSET_M` from either end; the cart's half width keeps the test
## on the contact face rather than the centre.
func _check_barriers(speed_a: float, speed_b: float) -> void:
	if not (is_instance_valid(_cart_a) and is_instance_valid(_cart_b)):
		return
	var half_w: float = float(_cart_a.call("body_w_m")) * 0.5
	var left: float = BARRIER_INSET_M + half_w + 0.06
	var right: float = SPAN_M - BARRIER_INSET_M - half_w - 0.06
	var xa: float = float(_cart_a.call("x_m"))
	var xb: float = float(_cart_b.call("x_m"))
	if not _a_hit and (xa <= left or xa >= right) and speed_a > 0.35:
		_a_hit = true
		_sim_audio.impact(clampf(speed_a / 6.0, 0.2, 1.0))
	elif xa > left + 0.25 and xa < right - 0.25:
		_a_hit = false
	if not _b_hit and (xb <= left or xb >= right) and speed_b > 0.35:
		_b_hit = true
		_sim_audio.impact(clampf(speed_b / 6.0, 0.2, 1.0))
	elif xb > left + 0.25 and xb < right - 0.25:
		_b_hit = false

func _update_camera(delta: float) -> void:
	if _cam == null or not (is_instance_valid(_cart_a) and is_instance_valid(_cart_b)):
		return
	var xa: float = LabUnits.u_to_m(_cart_a.position.x)
	var xb: float = LabUnits.u_to_m(_cart_b.position.x)
	var mid: float = (xa + xb) * 0.5
	var vmid: float = (float(_cart_a.call("speed_m_s"))
		+ float(_cart_b.call("speed_m_s"))) * 0.5
	var frame_span: float = absf(xb - xa) + float(_cart_a.call("body_w_m"))
	_cam.update(delta, mid, vmid, _stage.size.x, LabUnits.PX_PER_M,
		SPAN_M, frame_span)

## The damping term of the latch for one cart, N per m/s.
##
## ## Why this is computed rather than a constant
##
## A velocity-proportional force is integrated EXPLICITLY by the solver: over one
## tick the update is
##
##   v <- v + dt * (-C * v) / m  ==  v * (1 - dt * C / m)
##
## so the damping only removes energy while that factor stays inside [-1, 1],
## i.e. while `dt * C / m <= 2`. Past that it is not damping at all - it
## AMPLIFIES, by `dt * C / m - 1`, every single tick.
##
## The latch used to hold a flat `C = 400 N/m`. At the default Cart A mass of
## 2 kg and the 1/60 s tick that is `dt * C / m = 3.33`, a factor of -2.33 per
## tick: the cart's velocity was being multiplied by -2.33 sixty times a second.
## It reached Inf in well under a second, and NaN immediately after.
##
## ## Why that is a crash and not a cosmetic complaint
##
## NaN in a `RigidBody2D` is not a wrong number on a chip, it is poison that
## spreads. It lands in the body's transform, so it lands in the broadphase AABBs
## the solver tests against every other body, and it lands in every `draw_*` call
## the renderer makes for that body. The visible symptom was thousands of
## `Vector2 cannot be normalized, the elements must be finite` warnings per frame
## from this lab's drawer - each one a formatted message plus a GDScript
## backtrace. On Android that volume goes to logcat, and an emulator or device
## under that much logging stops responding and the app goes away. The drawer was
## reporting a drawing complaint about a physics force that had been integrated
## past the point of no return several layers upstream.
##
## The clamp below is the fix: the critical damping this mass actually wants,
## capped so the factor can never exceed 1. The lab still uses a real force in
## newtons, still a PD controller, and still reads the spring's compression off
## the bodies' real positions - it is simply a controller the integrator can
## represent.
func _latch_c(cart: RigidBody2D) -> float:
	var m: float = maxf(0.1, cart.mass)
	var dt: float = 1.0 / float(maxi(1, Engine.physics_ticks_per_second))
	var wanted: float = LATCH_DAMPING_RATIO * 2.0 * sqrt(LATCH_K_N_PER_M * m)
	var ceiling: float = LATCH_DAMP_SAFETY * m / dt
	return minf(wanted, ceiling)

## The force holding one cart at its seat, N. A PD controller, so it is a
## force the solver balances against the spring like any other.
##
## The magnitude is clamped to `LATCH_MAX_N`. See that constant for why a soft
## stiffness alone is not enough to guarantee this stays bounded.
func _latch_n(cart: RigidBody2D, seat_u: float) -> float:
	var err_m: float = LabUnits.u_to_m(seat_u - cart.position.x)
	var v: float = LabUnits.u_to_m(cart.linear_velocity.x)
	var f: float = -LATCH_K_N_PER_M * err_m - _latch_c(cart) * v
	# `clampf` does not sanitise NaN: a blown-up cart position would sail
	# straight through it into the solver and the drawer.
	if not is_finite(f):
		return 0.0
	return clampf(f, -LATCH_MAX_N, LATCH_MAX_N)

## The experiment, evaluated from the bodies.
##
## Completion is a physical observation: the spring must have demonstrably pushed
## something, and the two carts must then END UP further apart than the spring's
## rest gap. `_reach_complete()` is edge-triggered, so however many steps still
## satisfy this, the reward fires exactly once.
func _check_scenario(delta: float) -> void:
	if state != LabState.RUNNING:
		return
	if not _released:
		return
	var half_w: float = float(_cart_a.call("body_w_m")) * 0.5
	var gap_m: float = LabUnits.u_to_m(_cart_b.position.x - _cart_a.position.x) \
		- 2.0 * half_w
	var fastest: float = maxf(absf(float(_cart_a.call("speed_m_s"))),
		absf(float(_cart_b.call("speed_m_s"))))

	if not _armed and fastest >= ARM_SPEED:
		_armed = true

	if _armed and gap_m >= REST_GAP_M + SEPARATION_TARGET_M:
		_reach_complete()

# ------------------------------------------------------------------ read-out

## Force on each cart, N, and the total momentum, kg·m/s. All three are read out
## of the bodies; none is recomputed for display.
func _update_hud() -> void:
	if not (is_instance_valid(_cart_a) and is_instance_valid(_cart_b)):
		return
	set_hud(_hud_fa, "F A: %+.0f N" % _force_a_n)
	set_hud(_hud_fb, "F B: %+.0f N" % _force_b_n)
	# The total is two INDEPENDENTLY measured momenta summed, so it is a real
	# check on conservation rather than a hard-coded zero.
	var p_total: float = float(_cart_a.call("momentum_kg_m_s")) \
		+ float(_cart_b.call("momentum_kg_m_s"))
	set_hud(_hud_p, "p: %+.2f kg·m/s" % p_total)
	if is_instance_valid(_analysis_value):
		_analysis_value.text = "p total = %+.2f kg·m/s" % p_total
	if is_instance_valid(_analysis_detail):
		_analysis_detail.text = "F on A %+.0f N  ·  F on B %+.0f N\nequal and opposite, on different carts" \
			% [_force_a_n, _force_b_n]

## Physics -> presentation. The one and only metres-to-pixels conversion in this
## lab. It reads the bodies' accessors and hands the drawer pixels; nothing here
## decides anything the drawer then has to agree with.
func _push_to_drawer() -> void:
	if not (is_instance_valid(_drawer) and is_instance_valid(_cart_a)):
		return
	_drawer.set("px_per_m", LabUnits.PX_PER_M)
	_drawer.set("road_y_px", float(_world.call("road_y_px")))
	_drawer.set("cart_a_x_px", LabUnits.u_to_px(_cart_a.position.x))
	_drawer.set("cart_b_x_px", LabUnits.u_to_px(_cart_b.position.x))
	_drawer.set("cart_w_m", float(_cart_a.call("body_w_m")))
	_drawer.set("cart_h_m", float(_cart_a.call("body_h_m")))
	_drawer.set("mass_a_kg", float(_cart_a.call("mass_kg")))
	_drawer.set("mass_b_kg", float(_cart_b.call("mass_kg")))
	_drawer.set("roll_a", float(_cart_a.call("wheel_roll")))
	_drawer.set("roll_b", float(_cart_b.call("wheel_roll")))
	_drawer.set("force_a_n", _force_a_n)
	_drawer.set("force_b_n", _force_b_n)
	_drawer.set("released", _released)
	_drawer.set("cam_x_m", _cam.cam_x_m if _cam != null else 0.0)
	_drawer.set("zoom", _cam.zoom if _cam != null else 1.0)
	_drawer.queue_redraw()

## Formula readout: the numbers the three challenges ask about.
##
## Before RELEASE the forces are shown as 0 N, not as the peak the spring is
## wound to. The winding is reported separately on the PEAK line, because "what
## will it do" and "what is it doing" are different questions and a read-out that
## conflates them would have the arrows disagreeing with the number above them.
func _refresh_formula() -> void:
	if _formula_label == null:
		return
	if not (is_instance_valid(_cart_a) and is_instance_valid(_cart_b)):
		return
	var m_a: float = float(_cart_a.call("mass_kg"))
	var m_b: float = float(_cart_b.call("mass_kg"))
	var peak: float = LabSpring.peak_force_n(_spring_push)
	var a_a: float = LabUnits.accel(_force_a_n, m_a)
	var a_b: float = LabUnits.accel(_force_b_n, m_b)
	# Short lines on purpose: this sits in a narrow corner panel.
	var lines: Array[String] = [
		"m: %d + %d kg" % [int(round(m_a)), int(round(m_b))],
		"peak F: %.0f N" % peak,
		"F: %+.0f / %+.0f N" % [_force_a_n, _force_b_n],
		"a: %.2f / %.2f m/s²" % [a_a, a_b],
		"p: %+.2f kg·m/s" % (float(_cart_a.call("momentum_kg_m_s"))
			+ float(_cart_b.call("momentum_kg_m_s"))),
	]
	_formula_label.text = "\n".join(lines)

	if _phys_debug != null and _phys_debug.visible:
		_phys_debug.set("ground_y_px", float(_world.call("road_y_px")))
		_phys_debug.set("caption",
			"A %.2f m/s  B %.2f m/s  F %+.1f/%+.1f N  p %+.3f"
			% [float(_cart_a.call("speed_m_s")),
				float(_cart_b.call("speed_m_s")),
				_force_a_n, _force_b_n,
				float(_cart_a.call("momentum_kg_m_s"))
					+ float(_cart_b.call("momentum_kg_m_s"))])

func _reset_sim() -> void:
	_place_bodies()

func _mark_complete() -> void:
	GameState.complete_simulation("third")
