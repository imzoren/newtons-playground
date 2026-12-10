extends RigidBody2D

## A cart that is a real rigid body, with its artwork welded to it
## (brief sections 2, 11, 13, 16, 34, 44).
##
## ## Why the visuals live on the body
##
## The previous cart was a `Control` whose x was advanced by a hand-rolled
## `v += a * delta * 26` and whose label was updated separately, so the number
## on screen and the picture could disagree. Here the cart IS the physics
## body: the collider and the drawing are the same node, so the wheels, the
## cargo and the force arrow cannot drift from the state that produced them.
##
## ## Wheels
##
## `roll` is integrated from the body's own linear velocity, `s / r`, in
## `_physics_process`. It is therefore signed, frame-rate independent, and
## stops when the body stops. Nothing here decides how fast a wheel turns.

const WHEEL_RADIUS_M := 0.16
const WHEELBASE_M := 0.62
const BODY_W := 1.30
const BODY_H := 0.44
## Distance from the cart's origin DOWN to the wheel contact line, m.
##
## The collider is BODY_H tall and its CENTRE sits CHASSIS_BOTTOM above the
## origin, so the collider's lower edge - the edge that meets the road - is
## ORIGIN_ABOVE_ROAD_M BELOW the origin. The origin therefore sits 0.12 m
## above the road when the cart is seated, and the collider stands exactly as
## tall as the drawn chassis.
const CHASSIS_BOTTOM := -0.32
const ORIGIN_ABOVE_ROAD_M := 0.12
const COLLIDER_CENTRE_Y := CHASSIS_BOTTOM + BODY_H * 0.5

## Cargo mass carried in the tray, kg. Zero for an empty cart.
var cargo_mass: float = 0.0:
	set(value):
		cargo_mass = maxf(0.0, value)
		_refresh_mass()

## Sum of every EXTERNAL horizontal force handed to the solver on the last step,
## N. Signed. Used by the lab's read-out so the F on screen is the F in use.
var net_n: float = 0.0
## Force the learner is applying through PUSH right now, N. Drives the on-stage
## arrow, so the arrow can never claim a push the solver is not receiving.
var force_n: float = 0.0:
	set(value):
		force_n = value
		queue_redraw()
## Acceleration the solver actually delivered on the last step, m/s². Measured
## from consecutive velocities by the lab, so the number is what happened rather
## than what F/m predicted.
var measured_accel_m_s2: float = 0.0

var _roll: float = 0.0
var _cargo_blocks: int = 0

func _ready() -> void:
	add_to_group("sim_physics_body")
	# Earth gravity in world units, not Godot's 980 px/s^2 read as metres.
	gravity_scale = LabUnits.GRAVITY_SCALE
	# A cart on a thin road slab is small and fast enough to tunnel through it.
	continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	can_sleep = false
	# Explicitly NO linear damping.
	#
	# Godot's RigidBody2D default is not zero, and it is a velocity-proportional
	# drag rather than a real contact force. On this lab it made a = F/m a lie by
	# about 6%: measured 1.87 m/s² for the worked example 40 N on 20 kg, and the
	# shortfall scaled with SPEED rather than being a constant - the signature of
	# drag, not of tyre friction. This is the screen that teaches F = ma, so the
	# engine's convenience drag is switched off and the only opposition is the
	# one the learner controls: the SURFACE, applied as a real rolling force
	# proportional to the load once the push is released.
	linear_damp = 0.0
	angular_damp = 0.0
	linear_damp_mode = RigidBody2D.DAMP_MODE_REPLACE
	# The collider is owned by the cart, so the collision shape and the geometry
	# the drawer paints from can never describe different objects. It spans the
	# chassis from the top of the wheels down, which puts the wheel bottoms
	# exactly on the collider's bottom edge - the same line the road sits on.
	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(LabUnits.m_to_u(BODY_W), LabUnits.m_to_u(BODY_H))
	shape.shape = rect
	shape.position = Vector2(0.0, LabUnits.m_to_u(COLLIDER_CENTRE_Y))
	add_child(shape)
	set_physics_process(true)

## Metres per pixel helper, so a lab can read the cart's footprint.
func footprint_m() -> Vector2:
	return Vector2(BODY_W, BODY_H)

## Height from the origin down to the top of the chassis, m.
##
## The chassis hangs below the origin: the collider's centre is 0.10 m above
## it and the collider is 0.44 m tall, so the chassis spans from 0.12 m below
## the origin down to 0.32 m above it.
func body_top_m() -> float:
	return CHASSIS_BOTTOM + BODY_H

## Distance from the origin down to the wheel contact line, m.
##
## The contact line is the collider's lower edge, ORIGIN_ABOVE_ROAD_M below
## the origin. It used to report CHASSIS_BOTTOM (-0.32), which is the chassis
## side and not the contact line - and nothing called it, so the wrong number
## was never noticed.
func contact_offset_m() -> float:
	return ORIGIN_ABOVE_ROAD_M

## ------------------------------------------------------------------ seating

## Where this body wants to be seated, in the parent's local space.
var _target_x: float = 0.0
var _target_y: float = 0.0
var _pending_seat: bool = false

## Puts the cart on the road, the way the physics server honours.
##
## ## Why this is not a plain `position = ...`
##
## Writing `position` on a `RigidBody2D` from outside the physics step does not
## stick. The server keeps its own copy of the transform and reads the jump as
## real motion, so the body integrates the implied velocity
## `(new - old) / dt` on the next step. Zeroing the velocity in the same breath
## does not help, because that write lands BEFORE the server integrates.
##
## This lab had exactly that bug, and it was not cosmetic. The cart was seated
## 0.44 m too low - inside the road slab - so the solver ejected it on the
## first tick, and the ejection was violent enough to fling the second cart
## into the finish gate and complete the experiment before the learner had
## touched anything. It was measured: a RESET put the carts back 0.44 m too
## low, the first physics tick threw them, and the run ended "finished".
##
## The fix is the one the bus and the spring cart already use: seat the body
## immediately, so that anything reading `position` in the same frame sees it,
## and then re-apply it from `_integrate_forces`, where the server cannot
## reinterpret it as motion.
func seat_at(x_m: float, road_surface_m: float) -> void:
	freeze = false
	_target_x = LabUnits.m_to_u(x_m)
	# The origin sits ORIGIN_ABOVE_ROAD_M above the road, because the
	# collider's lower edge is that far below the origin.
	_target_y = LabUnits.m_to_u(road_surface_m - ORIGIN_ABOVE_ROAD_M)
	_pending_seat = true
	position = Vector2(_target_x, _target_y)
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0
	net_n = 0.0
	force_n = 0.0
	measured_accel_m_s2 = 0.0
	_roll = 0.0
	clear_forces()
	reset_physics_interpolation()

## The authoritative half of a placement.
##
## `_integrate_forces` is the engine's own post-solve hook, and writing the
## transform there is the supported way to apply a constraint. The local
## coordinates are lifted into the global space the state works in, because the
## world node sits inside the stage's three-column layout and its origin is
## not zero.
func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	if not _pending_seat:
		return
	_pending_seat = false
	var parent: Node2D = get_parent() as Node2D
	var to_world: Transform2D = parent.global_transform if parent != null \
		else Transform2D.IDENTITY
	var t: Transform2D = state.transform
	t.origin = to_world * Vector2(_target_x, _target_y)
	state.linear_velocity = Vector2.ZERO
	state.angular_velocity = 0.0
	state.transform = t

## Accumulated wheel rotation, radians, theta = s / r from the body's own
## velocity. Signed, frame-rate independent, stops when the body stops.
func wheel_roll() -> float:
	return _roll

func _physics_process(delta: float) -> void:
	# theta = s / r, taken from the body's real velocity.
	_roll += linear_velocity.x * delta / LabUnits.m_to_u(WHEEL_RADIUS_M)

## Bare cart mass, kg. The lab sets this from the learner's MASS slider.
@export var chassis_mass_override: float = 12.0:
	set(value):
		chassis_mass_override = maxf(0.1, value)
		_refresh_mass()

## Total mass the solver uses: chassis plus whatever is in the tray.
func _refresh_mass() -> void:
	mass = chassis_mass_override + cargo_mass
	_cargo_blocks = 0
	var remaining: float = cargo_mass
	while remaining >= 4.0 and _cargo_blocks < 4:
		remaining -= 4.0
		_cargo_blocks += 1

## Bare cart mass, kg.
func chassis_mass() -> float:
	return chassis_mass_override

## How far the body has travelled along x, in metres.
func travelled_m() -> float:
	return LabUnits.u_to_m(position.x)

## Signed speed along x, m/s.
func speed_m_s() -> float:
	return LabUnits.u_to_m(linear_velocity.x)

## Number of cargo blocks currently drawn, so the tray and the mass agree.
func cargo_blocks() -> int:
	return _cargo_blocks

# ------------------------------------------------------------------ forces

## Applies the whole horizontal force budget to the solver, in NEWTONS, and
## nothing else.
##
## The conversion to world units happens here, so the lab never holds a world-unit
## force.
##
## ## Why `constant_force` and not `apply_force`
##
## `RigidBody2D.apply_force()` is PERSISTENT in Godot 4: it installs a force that
## keeps being applied until something replaces it, and passing zero is a no-op
## rather than a cancellation. The Second Law lab needs to be able to LET GO -
## the learner holds PUSH down and releasing it must remove the force - and with
## `apply_force` a released cart carried on accelerating at full thrust. It was
## measured: after the button came up the cart was still gaining 1.5 m/s per
## second.
##
## `constant_force` is a property, so assigning it replaces whatever was there,
## including with zero. One assignment per physics tick therefore expresses the
## complete budget - push plus rolling resistance - and "no force" is a value
## rather than an omission.
func apply_forces(drive_n: float, resist_n: float) -> void:
	var total: float = drive_n + resist_n
	net_n = total
	constant_force = Vector2(LabUnits.n_to_u(total), 0.0)

## Drive only, for a caller with no resistance to add.
func apply_drive(drive: float) -> void:
	apply_forces(drive, 0.0)

## Removes every horizontal force. Used on reset so a cart cannot coast out of
## the next run still carrying the last one's push.
##
## The wheel angle is reset here too: it is integrated every physics tick and
## read by the force drawer, so without this a RESET mid-run leaves the drawn
## wheels at whatever angle the last run stopped at.
func clear_forces() -> void:
	net_n = 0.0
	constant_force = Vector2.ZERO
	_roll = 0.0

## True once the cart's LEADING FACE has reached `x_m` metres.
##
## The finish gate is a wall, so the cart's origin stops half a body short of it:
## the barrier's left face is at 15.00 m and the collider is BODY_W wide and
## centred on the origin, so contact happens at 14.35 m. Testing the ORIGIN
## against the finish line - which is what `travelled_m()` reports - can therefore
## never succeed, and the run would never register as finished.
func front_reached(x_m: float) -> bool:
	return LabUnits.u_to_m(position.x) + BODY_W * 0.5 >= x_m

