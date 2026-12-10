extends RigidBody2D

## One cart of the Third Law lab: a real rigid body of the learner's chosen mass.
##
## =========================================================================
## WHY A SEPARATE BODY RATHER THAN REUSING `lab_cart.gd`
## =========================================================================
##
## `lab_cart.gd` is the Second Law cart and it is already correct for what that
## screen teaches: one cart, one PUSH, one mass slider, and the force it
## receives is exactly what the learner dialled in. This lab is a different
## experiment:
##
##   - TWO carts, so both must report on themselves.
##   - NEITHER force is chosen by the learner. Both are the reaction to one
##     spring. The learner turns a crank on the spring, not a throttle on a
##     cart, so a body that accepted "drive_n" as its own input would be
##     modelling the wrong experiment.
##   - The mass is not "chassis + cargo"; the whole cart IS the mass, and it
##     changes while the lab is mid-run.
##
## The one thing it does share with `lab_cart.gd` is the wheel rule: `roll` is
## integrated from the body's own `linear_velocity`, `s / r`, in
## `_physics_process`. That is signed, frame-rate independent, and it stops when
## the body stops. Nothing here decides how fast a wheel turns.
##
## =========================================================================
## ARTWORK
## =========================================================================
##
## This body draws NOTHING. `reaction_drawer.gd` owns every pixel of this lab,
## because the spring, the two force arrows and the two carts are one drawing:
## the arrow on Cart A has to be read against Cart A's edge, and the coil has to
## span the real gap between the two bodies. Splitting those across two nodes
## would mean reconciling them every frame, which is the class of bug this lab
## exists to remove.

## =========================================================================
## FOOTPRINT, AND WHY IT IS AS BIG AS IT IS
## =========================================================================
##
## The reference draws each cart 54 px wide in a 340 px stage - about 16% of the
## stage's width. The first pass here used a 1.6 m cart across a 26 m span, which
## is 6% of the span, and a screenshot of the finished lab showed two postage
## stamps on an empty field with the spring compressed into a gap too narrow to
## see. The dimensions below are chosen to land near that 16%:
##
##   3.00 m of cart over a 20 m span  =  15%
##
## These are laboratory carts, not road vehicles, and nothing in the lesson
## depends on them being life-size - the masses are what matter, and those are
## the learner's to set.
const WHEEL_RADIUS_M := 0.45
const WHEELBASE_M := 1.80
const BODY_W := 3.00
const BODY_H := 1.15
## Bottom of the chassis above the origin. The origin sits on the axle line, so
## the wheel bottoms are exactly one WHEEL_RADIUS_M below it.
const CHASSIS_BOTTOM := -0.45
const COLLIDER_CENTRE_Y := CHASSIS_BOTTOM + BODY_H * 0.5

## Sum of every EXTERNAL horizontal force handed to the solver on the last step,
## N. Signed. The read-out shows this, so the F on screen is the F in use.
var net_n: float = 0.0
## The force the SPRING is exerting on THIS cart right now, N. Signed: negative
## is toward -x, which for Cart A is away from Cart B.
##
## Both carts are handed this by the lab from a single computed spring force, as
## exact negatives of each other. That is deliberate: it is not a convenience,
## it is the claim being taught. Newton's third law says the pair is equal and
## opposite BY CONSTRUCTION, and a lab that let each cart pick up an independent
## force would be asserting the conclusion rather than demonstrating it.
var spring_force_n: float = 0.0
## Acceleration the solver actually delivered on the last step, m/s². Measured
## from consecutive velocities by the lab, so this is what happened rather than
## what F/m predicted.
var measured_accel_m_s2: float = 0.0

## Label the drawer prints on the tray, e.g. "A 2kg".
var cart_label: String = "A"

var _roll: float = 0.0

func _ready() -> void:
	add_to_group("sim_physics_body")
	# Earth gravity in world units. `LabUnits.U_PER_M` was chosen so that Godot's
	# default 980 units/s² is already 9.8 m/s²; see LabUnits for why.
	gravity_scale = LabUnits.GRAVITY_SCALE
	can_sleep = false
	# Explicitly no engine damping.
	#
	# This lab's headline read-out is `pA + pB`, and momentum is only conserved
	# if nothing else is quietly removing it. Godot's RigidBody2D default
	# `linear_damp` is not zero and is velocity-proportional drag, not a real
	# force: it would make the total drift downward and the screen would be
	# quietly lying about the conservation law it exists to show. The only
	# opposition left is the road's own Coulomb friction, which is a real force
	# the solver computes and which points the right way.
	linear_damp = 0.0
	angular_damp = 0.0
	linear_damp_mode = RigidBody2D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody2D.DAMP_MODE_REPLACE

	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	# The collider spans the chassis only. The wheels are decoration drawn by the
	# drawer: giving them colliders would add a second contact per cart and the
	# pair could lift the body off the road, which is not what this lab is about.
	rect.size = Vector2(LabUnits.m_to_u(BODY_W), LabUnits.m_to_u(BODY_H))
	shape.shape = rect
	shape.position = Vector2(0.0, LabUnits.m_to_u(COLLIDER_CENTRE_Y))
	add_child(shape)
	set_physics_process(true)

func _physics_process(delta: float) -> void:
	# theta = s / r, taken from the body's real velocity.
	_roll += linear_velocity.x * delta / LabUnits.m_to_u(WHEEL_RADIUS_M)

# ------------------------------------------------------------------ placement

## Places the cart with its wheel bottoms ON the road surface, and clears
## everything the last run left behind.
##
## This is a TELEPORT, and it is the one place in this lab that is allowed to be
## one. Reset has to put the bodies somewhere exact and identical every time, or
## two runs of the same experiment would not be comparable.
##
## ## Why the placement is ALSO done inside `_integrate_forces`
##
## Writing `position` on a `RigidBody2D` from `_ready`/`_process` does not stick.
## The physics server keeps its own copy of the transform and treats the jump as
## real motion, so the body integrates the implied velocity
## `(new_x - old_x) / dt` on the next step. Zeroing `linear_velocity` in the same
## breath does not help, because that write lands BEFORE the server integrates -
## so the implied velocity is applied afterwards, on top of it.
##
## It was measured here: RESET put Cart A 1.64 m to the left of its seat and it
## never came back. A 16 m/s implied velocity on a 2 kg cart is 8 m/s^2 of
## phantom acceleration, and the pair flew apart at exactly the 2:1 mass ratio,
## which made it look like a spring fault rather than a placement fault.
##
## So the seat is set twice, exactly as `lab_bus.gd` does it: immediately, so
## anything reading `position` in this same frame - the lab seating B relative to
## A - sees the new placement; and again from `_integrate_forces`, where the
## server honours it and cannot reinterpret it as motion.
func seat_at(x_m: float, road_surface_m: float) -> void:
	freeze = false
	_target_x = LabUnits.m_to_u(x_m)
	# The origin is on the axle line, so it sits one wheel radius above the road.
	_target_y = LabUnits.m_to_u(road_surface_m + WHEEL_RADIUS_M)
	_pending_seat = true
	position = Vector2(_target_x, _target_y)
	rotation = 0.0
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0
	net_n = 0.0
	spring_force_n = 0.0
	measured_accel_m_s2 = 0.0
	_roll = 0.0
	clear_forces()
	reset_physics_interpolation()

## Where `seat_at` wants this body, in world units. Read inside
## `_integrate_forces`, where it has to be lifted from local space.
var _target_x: float = 0.0
var _target_y: float = 0.0
var _pending_seat: bool = false

## The authoritative half of a placement.
##
## Godot 4's 2D solver has no `axis_lock_linear_y`, so the vertical degree of
## freedom is left live here and simply held by the road contact, as it is for
## the First Law bus. It is not clamped here: a cart that is dropped onto the
## road settles onto it, which is what makes it look seated rather than painted
## at a height.
func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	if not _pending_seat:
		return
	_pending_seat = false
	# Local -> global. The world node sits inside the stage's three-column
	# layout, so its origin is not zero and the conversion is not optional.
	var parent: Node2D = get_parent() as Node2D
	var to_world: Transform2D = parent.global_transform if parent != null \
		else Transform2D.IDENTITY
	var t: Transform2D = state.transform
	t.origin = to_world * Vector2(_target_x, _target_y)
	state.linear_velocity = Vector2.ZERO
	state.angular_velocity = 0.0
	state.transform = t

# ------------------------------------------------------------------ read-outs

## The cart's mass, kg. The whole cart is the mass; there is no cargo.
func mass_kg() -> float:
	return mass

## Position of the cart's origin along x, m. This is also the position of the
## cart's CENTRE, because the origin is at the middle of the wheelbase.
func x_m() -> float:
	return LabUnits.u_to_m(position.x)

## Signed velocity along x, m/s.
func speed_m_s() -> float:
	return LabUnits.u_to_m(linear_velocity.x)

## Momentum along x, kg·m/s. Signed: this is the number that has to be summed
## across the two carts, so it must carry its direction rather than a magnitude.
func momentum_kg_m_s() -> float:
	return mass * speed_m_s()

## Accumulated wheel rotation, radians.
func wheel_roll() -> float:
	return _roll

## The cart's footprint in metres, so the drawer seats its artwork on the road
## without re-deriving these numbers.
func footprint_m() -> Vector2:
	return Vector2(BODY_W, BODY_H)

## Chassis width and height separately, m.
##
## Separate accessors rather than reading `.x` off `footprint_m()` at the call
## site: the call goes through `call()`, so its result is an untyped `Variant`
## and the cast that made it compile also silently flattened the whole vector to
## a float, which is what produced a drawable cart that was a number.
func body_w_m() -> float:
	return BODY_W

func body_h_m() -> float:
	return BODY_H

## Wheel radius, m. The drawer asks the body rather than keeping its own copy,
## so a change to WHEEL_RADIUS_M cannot leave the drawn wheel a different size
## from the one the body reports.
func wheel_radius_m() -> float:
	return WHEEL_RADIUS_M

## Height from the origin up to the top of the chassis, m.
func body_top_m() -> float:
	return CHASSIS_BOTTOM + BODY_H

## Distance from the origin down to the wheel contact line, m.
func contact_offset_m() -> float:
	return CHASSIS_BOTTOM

# ------------------------------------------------------------------ forces

## Hands the cart its complete horizontal force budget for this tick, in
## NEWTONS, and nothing else. One call per physics tick expresses the whole
## budget, and "no force" is a value rather than an omission.
##
## `constant_force` rather than `apply_force`, because in Godot 4
## `apply_force()` is PERSISTENT: it installs a force that keeps being applied
## until something replaces it, and passing zero does not cancel it. That is
## exactly the bug this lab would suffer from hardest - on RELEASE the spring
## stops pushing, and a persistent force would keep both carts accelerating for
## ever after the spring had gone slack.
func apply_forces(total_n: float) -> void:
	net_n = total_n
	constant_force = Vector2(LabUnits.n_to_u(total_n), 0.0)

## Removes every horizontal force and zeroes the spring's contribution.
## Called on reset so a cart cannot coast into the next run still carrying the
## last one's push.
func clear_forces() -> void:
	net_n = 0.0
	spring_force_n = 0.0
	constant_force = Vector2.ZERO