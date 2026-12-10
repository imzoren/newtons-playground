extends RigidBody2D

## FIRST LAW - the bus as a real rigid body (repair pass, phases 4 and 5).
##
## ## Why this exists
##
## sim_first used to advance the bus by hand: its x was advanced from its speed,
## its speed was eased toward a magic number, and the passenger was thrown
## forward by a third easing curve. Neither value came from a physical law, so
## the picture could not be wrong - it was simply not physics.
##
## Here the bus IS the body. It owns its own colliders, its mass is real, and
## the only thing a lab ever does to it is hand a force to the solver. Position,
## velocity, acceleration and the collision response all come back out of
## Godot's 2D solver, so the HUD cannot disagree with the picture.
##
## This is the same architecture as `lab_cart.gd` (the Second Law reference
## implementation), so the two labs share one idiom.
##
## ## Units
##
## Everything in this file's API is SI - metres, kg, newtons, m/s. The colliders
## are built in world units via `LabUnits.m_to_u()`, and forces are converted
## with `LabUnits.n_to_u()` at the single point where they reach the solver. See
## `LabUnits` for why the world unit is a centimetre; the short version is that
## both a metre-scaled world and a pixel-scaled one are unworkable in Godot 4
## 2D.
##
## ## This node draws NOTHING
##
## The lab's drawer is a `Control` in pixel space, and the bus reports its real
## geometry and real state to it in SI. Painting from those values is a one-way
## flow: the drawer reads, it never writes.
##
## ## Origin convention
##
## The node origin sits at the centre of the **interior floor**, at the
## longitudinal centre of the bus. So:
##
##   y = 0                       the floor the passenger's feet stand on
##   y = +TUB_HEIGHT_M           the roof
##   y = -FLOOR_TO_GROUND_M      the road surface (the tyres' contact line)
##
## That puts the passenger's contact patch exactly on the collider the solver
## uses, and puts the chassis exactly on the road, with no fudge factor.

## Overall length, m. A single-deck city bus.
const LENGTH_M := 9.0
## Interior floor to roof, m.
const TUB_HEIGHT_M := 2.10
## Interior floor down to the road surface, m. Sets the ride height.
const FLOOR_TO_GROUND_M := 0.95
## Overall height, m: ride height plus the interior. What the artwork is sized
## to.
const TOTAL_HEIGHT_M := TUB_HEIGHT_M + FLOOR_TO_GROUND_M
## Tyre radius, m.
const WHEEL_RADIUS_M := 0.46
## Thickness of the two bulkheads that keep the passenger aboard, m.
const BULKHEAD_THICKNESS_M := 0.18

## Coefficient of rolling resistance for a bus tyre on asphalt. A published
## figure, not a number chosen to make an animation look right.
const CRR := 0.015

## Bare bus mass, kg. The brief's example is 1500 kg, which with a 4500 N brake
## force gives exactly a = -3.00 m/s^2 for the bus on its own.
var bus_mass_kg: float = 1500.0:
	set(value):
		bus_mass_kg = maxf(1.0, value)
		_refresh_mass()

## Extra payload permanently loaded into the bus, kg. Zero by default; the First
## Law lesson is about the bus and the one passenger, not about cargo.
var cargo_mass_kg: float = 0.0:
	set(value):
		cargo_mass_kg = maxf(0.0, value)
		_refresh_mass()

## Drive force currently applied by the learner, N.
var drive_n: float = 0.0
## Braking force currently applied by the learner, N (signed; negative means
## opposing forward travel).
var brake_n: float = 0.0
## Rolling resistance currently applied, N (signed).
var resist_n: float = 0.0

## Sum of every EXTERNAL horizontal force handed to the solver on the last step,
## N. Signed.
##
## The passenger's reaction is deliberately excluded. That force is internal to
## the bus+passenger system - the rider pushes the bus forward exactly as much
## as the bus pushes them back - so it cannot change the system's acceleration.
## Including it made F and m disagree with the acceleration the solver actually
## produced, which is worse than useless on a readout whose job is to show F = ma.
var net_n: float = 0.0
## Reaction from the passenger applied on the last step, N. Kept for the formula
## readout, not for the HUD.
var reaction_n: float = 0.0

## Acceleration the solver actually delivered on the last step, m/s^2. Measured
## from consecutive velocities so the number on screen is what happened, not
## what was expected.
var measured_accel_m_s2: float = 0.0

## Sum of the wheel rotations, radians, from theta = s / r over the body's own
## displacement. Signed, frame-rate independent, stops when the body stops.
var _wheel_roll: float = 0.0
## Suspension travel, m. A damped response to acceleration. Presentation only:
## it reads `measured_accel_m_s2` and never feeds back into the solver.
var _suspension: float = 0.0
var _suspension_v: float = 0.0

func _ready() -> void:
	add_to_group("sim_physics_body")
	mass = bus_mass_kg
	# Earth gravity in metre units - see LabUnits.GRAVITY_SCALE.
	gravity_scale = LabUnits.GRAVITY_SCALE
	# A bus is not a ball: it must not tip, spin or bounce.
	lock_rotation = true
	angular_damp = 0.0
	linear_damp_mode = RigidBody2D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	can_sleep = false

	# The road's job is to stop the bus sinking, not to decelerate it. Every
	# horizontal force is applied explicitly by the lab, so the net force on the
	# HUD is exactly what the learner dialled in. A bus tyre on asphalt has a
	# rolling coefficient of ~0.015, not 0.6.
	var mat := PhysicsMaterial.new()
	mat.friction = 0.0
	mat.bounce = 0.0
	physics_material_override = mat

	_build_colliders()
	set_physics_process(true)

## The colliders are owned by the body, so the collision shape and the geometry
## the drawer draws from can never describe different objects.
##
## Three rectangles: one solid lower body from the road up to the interior
## floor, and two bulkheads that keep the rider aboard when they slide forward.
##
## The chassis and the floor are deliberately ONE rectangle rather than two
## stacked ones. Two shapes on the same body whose edges exactly touch make the
## solver generate a separation impulse between them every step, which pushed
## the whole bus steadily up off the road - measured as the bus rising 1.3 m and
## accelerating while it did. A single shape cannot fight itself.
func _build_colliders() -> void:
	var half: float = LabUnits.m_to_u(LENGTH_M * 0.5)

	# --- lower body: road surface up to the interior floor ---------------
	# The rider's feet rest on this shape's top face, which is the node's y = 0.
	_add_rect(Rect2(0.0, -LabUnits.m_to_u(FLOOR_TO_GROUND_M) * 0.5,
		LabUnits.m_to_u(LENGTH_M), LabUnits.m_to_u(FLOOR_TO_GROUND_M)))

	# --- bulkheads -------------------------------------------------------
	var bh: float = LabUnits.m_to_u(TUB_HEIGHT_M)
	var bhw: float = LabUnits.m_to_u(BULKHEAD_THICKNESS_M)
	_add_rect(Rect2(half - bhw * 0.5, bh * 0.5, bhw, bh))
	_add_rect(Rect2(-half + bhw * 0.5, bh * 0.5, bhw, bh))

func _add_rect(r: Rect2) -> void:
	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = r.size
	cs.shape = shape
	cs.position = r.position
	add_child(cs)

func _refresh_mass() -> void:
	mass = bus_mass_kg + cargo_mass_kg

# ------------------------------------------------------------------ accessors
#
# Everything the presentation layer needs, in metres or SI. The drawer reads
# these and nothing else.

## Overall length, m.
func length_m() -> float:
	return LENGTH_M

## Overall height, m: ride height plus interior.
func total_height_m() -> float:
	return TOTAL_HEIGHT_M

## Interior floor to roof, m.
func tub_height_m() -> float:
	return TUB_HEIGHT_M

## Ride height: interior floor down to the road surface, m. The drawer puts the
## rider's feet on the real floor line using this, so it never has to restate it.
func floor_to_ground_m() -> float:
	return FLOOR_TO_GROUND_M

func wheel_radius_m() -> float:
	return WHEEL_RADIUS_M

## Accumulated wheel rotation, radians.
func wheel_roll() -> float:
	return _wheel_roll

## Suspension travel, m. Positive settles the body.
func suspension_offset_m() -> float:
	return _suspension

## True while the brakes are actually applying a retarding force. Drives the
## brake lights, which are an effect of the physics and never a cause of it.
func brake_lights_on() -> bool:
	return brake_n < -1.0

## Signed horizontal speed, m/s. Read from the solver, never assigned.
func speed_m_s() -> float:
	return LabUnits.u_to_m(linear_velocity.x)

## Signed position along x, m.
func x_m() -> float:
	return LabUnits.u_to_m(position.x)

## The node origin in METRES, which is what the passenger's `seat_at` wants so
## it can place them on this bus's floor without knowing about world units.
func origin_m() -> Vector2:
	return Vector2(LabUnits.u_to_m(position.x), LabUnits.u_to_m(position.y))

## Height of the origin above the road surface, m. Used by the lab and by the
## tests to prove the bus is seated rather than floating or sunk.
func height_above_road_m(road_surface_m: float) -> float:
	return LabUnits.u_to_m(position.y) - road_surface_m

## Rolling-resistance coefficient this bus runs on.
func crr() -> float:
	return CRR

## Total mass the solver uses for the bus alone, kg.
func total_mass_kg() -> float:
	return bus_mass_kg + cargo_mass_kg

# ------------------------------------------------------------------ physics

## Hands the whole horizontal force budget to the solver and nothing else.
##
## `brake_mag` and `resist_mag` are positive magnitudes applied OPPOSITE to
## direction of travel, because friction and braking can only ever oppose
## motion. `drive` keeps its sign: a negative drive is a reversal. This is the
## only place the bus's motion is changed.
func apply_horizontal_forces(drive: float, brake_mag: float, resist_mag: float,
		extra_n: float, delta: float) -> void:
	var v: float = linear_velocity.x
	# At rest there is no direction to oppose, so braking and rolling
	# resistance both do nothing. Stated explicitly because "brake at rest
	# silently does nothing" gets read as a physics bug.
	var dir: float = signf(v) if not is_zero_approx(v) else 0.0
	var resist_signed: float = -dir * resist_mag
	var brake_signed: float = -dir * brake_mag

	var total: float = drive + resist_signed + brake_signed + extra_n
	net_n = drive + resist_signed + brake_signed
	reaction_n = extra_n
	drive_n = drive
	brake_n = brake_signed
	resist_n = resist_signed

	# `constant_force`, not `apply_force`, and assigned unconditionally.
	#
	# `RigidBody2D.apply_force()` is PERSISTENT in Godot 4: it installs a force
	# that keeps being applied until something replaces it, and passing zero
	# does NOT cancel it. This call used to be guarded by `is_zero_approx(total)`,
	# which meant that on any frame the budget fell below the 1e-5 tolerance the
	# write was skipped and the PREVIOUS step's force stayed installed.
	#
	# With resistance off and drive at zero, the rider's reaction force settles
	# to ~1e-6 - under tolerance - so the bus kept accelerating with a force that
	# was no longer requested. Velocity ran away to infinity, the transform went
	# NaN, and a NaN in a RigidBody2D poisons the broadphase and the renderer.
	# That is a crash, and it is reached by ordinary control use: PUSH, switch
	# ROLLING RESISTANCE off, slide DRIVE FORCE to zero.
	#
	# `constant_force` is a property, so one assignment per tick states the whole
	# budget and "no force" is a value rather than an omission. This is the same
	# contract as lab_cart and lab_spring_cart; see lab_cart for the original
	# measurement.
	constant_force = Vector2(LabUnits.n_to_u(total), 0.0)

	# Suspension: a damped spring driven by the acceleration the body just
	# received. Presentation only.
	var target: float = clampf(-measured_accel_m_s2 * 0.012, -0.09, 0.09)
	var k: float = 90.0
	var c: float = 11.0
	_suspension_v += (-(_suspension - target) * k - _suspension_v * c) * delta
	_suspension += _suspension_v * delta

## Seated origin height, world units. The bus is held here by
## `_integrate_forces()`; see the note there for why.
var _road_y: float = 0.0
## Seated x, world units. Applied through the same post-solve hook.
var _target_x: float = 0.0
## Set by `seat_at()` and consumed by the next `_integrate_forces()`.
var _pending_seat: bool = false

func _physics_process(delta: float) -> void:
	# theta = s / r, from the body's own displacement.
	_wheel_roll += linear_velocity.x * delta / LabUnits.m_to_u(WHEEL_RADIUS_M)

## Holds the bus on the road plane, and applies any pending placement.
##
## ## Why a teleport goes through here
##
## Writing `position` on a running `RigidBody2D` reads back correctly and then
## silently does nothing: the physics server still holds the pre-teleport state
## and overwrites it on the next step. Measured, a RESET appeared to work and one
## tick later the bus was back where it had been called from - so RESET looked
## broken and two identical runs disagreed by a whole metre. Calling
## `PhysicsServer2D.body_set_state()` directly did pin it, but landed the body
## several metres off, so that is not the answer either.
##
## `_integrate_forces` is the engine's own post-solve hook, and writing the
## transform there is the supported way to apply a constraint, so placement goes
## through the same door as the road-plane constraint below. The visible effect
## is that a placement completes on the next physics step - 16 ms - instead of
## being reverted.
##
## ## Why the road plane is constrained at all
##
## The vertical degree of freedom is not part of this lab - the lesson is
## horizontal, F = ma along the road - so it is constrained out, the way a test
## rig or a side-view vehicle sim constrains it. This was not cosmetic: with the
## vertical DOF live, the resting contact against the road slab was unstable and
## the bus climbed away from the surface it was supposed to be resting on, which
## a rider on the bus floor amplified into a steady 2 m/s^2 ascent. Godot 4.7's
## `RigidBody2D` has no `axis_lock_linear_y`.
func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	var t: Transform2D = state.transform
	var parent: Node2D = get_parent() as Node2D
	if parent == null:
		return
	# The seat and the road plane, lifted from the body's LOCAL space into the
	# GLOBAL space `state` works in. The conversion is not optional: the world
	# node sits inside the stage's three-column layout, so its global origin is
	# not zero - it is 565 px along x in the reference layout. Seating without
	# this put the bus 5.65 m to the left of the start line.
	var to_world: Transform2D = parent.global_transform
	var want_x: float = (to_world * Vector2(_target_x, 0.0)).x
	var want_y: float = (to_world * Vector2(0.0, _road_y)).y

	if _pending_seat:
		# A placement is a full stop and a full set of coordinates.
		_pending_seat = false
		t.origin.x = want_x
		t.origin.y = want_y
		state.linear_velocity = Vector2.ZERO
		state.angular_velocity = 0.0
		state.transform = t
		return

	# A diverged solver can keep handing back non-finite state. This hook
	# rewrites the transform every step it constrains y, so a NaN on x used to
	# be written back forever and the body never recovered. Sanitised here,
	# inside the physics step, where the write actually sticks.
	if not state.linear_velocity.is_finite():
		state.linear_velocity = Vector2.ZERO
	if not is_finite(state.angular_velocity):
		state.angular_velocity = 0.0
	var dirty: bool = false
	if not is_finite(t.origin.x):
		t.origin.x = want_x
		dirty = true

	# Otherwise only the road plane is constrained. Writing `state.transform`
	# back unconditionally would cancel the step's own integration - `state`
	# holds the PRE-solve transform here - so it is written only when the
	# correction is actually needed.
	if not is_zero_approx(state.linear_velocity.y):
		state.linear_velocity.y = 0.0
	if not is_equal_approx(t.origin.y, want_y):
		t.origin.y = want_y
		dirty = true
	if dirty:
		state.transform = t

## Places the bus at `x_m` on the road, wheels down, all motion cleared.
##
## The placement is applied by `_integrate_forces()` on the next physics step.
## See the note there for why it cannot simply be written to `position`.
func seat_at(x_m: float, road_surface_m: float) -> void:
	freeze = false
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0
	_road_y = LabUnits.m_to_u(road_surface_m + FLOOR_TO_GROUND_M)
	_target_x = LabUnits.m_to_u(x_m)
	_pending_seat = true
	# Applied immediately as well as authoritatively in the integrate hook, so
	# that anything reading `position` in the same frame - the lab placing the
	# rider on this bus's floor - sees the new placement.
	position = Vector2(_target_x, _road_y)
	_suspension = 0.0
	_suspension_v = 0.0
	# `constant_force` is PERSISTENT: the solver keeps applying it every step
	# until it is overwritten. It is written each RUNNING tick, so a RESET that
	# only repositioned the bus left the last tick's drive/brake force on it -
	# and in IDLE nothing overwrites it, so the bus accelerated forever while
	# the drawer showed it parked at the start line. Cleared here, the same way
	# `lab_cart.seat_at()` clears its forces.
	constant_force = Vector2.ZERO
	constant_torque = 0.0
	net_n = 0.0
	reaction_n = 0.0
	drive_n = 0.0
	brake_n = 0.0
	resist_n = 0.0
	measured_accel_m_s2 = 0.0
	_wheel_roll = 0.0
	reset_physics_interpolation()

## Gives the bus a velocity change of `dv` m/s.
##
## A shove is an event, not a sustained force, so it is an impulse - but the lab
## specifies the push as a delta-v, because that is the number a learner can
## reason about and it is independent of the mass. The impulse is derived from
## it here (J = m * dv) and the solver does the rest.
func push_delta_v(dv: float) -> void:
	apply_central_impulse(Vector2(
		LabUnits.m_to_u(dv) * total_mass_kg(), 0.0))
