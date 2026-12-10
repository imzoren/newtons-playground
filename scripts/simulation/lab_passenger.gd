extends RigidBody2D

## FIRST LAW - the passenger as their OWN rigid body (repair pass, phase 6).
##
## ## The bug this fixes
##
## The old passenger was a number. `_passenger_offset` was pushed toward 46.0
## by `lerpf(_passenger_offset, 46.0, delta * 3.0)` and the drawer added it to
## the bus's x. So the passenger was permanently positioned relative to the bus
## by an animation curve: they could not slide, could not stop sliding, could
## not lag, and could not be measured.
##
## ## The architecture now
##
##   PassengerPhysicsBody (this node)  ->  PassengerVisual
##
## This body is a SIBLING of the bus inside the world. It is not parented to
## the bus, it does not read the bus's position, and it has no idea the bus
## exists. Its only contact with the bus is (a) the bus floor collider it
## rests on, (b) the bulkheads that stop it leaving, and (c) the frictional
## force the lab hands it each step. Everything else - where it ends up, how
## fast it is going, how far it slid - is read back out of the solver.
##
## ## How inertia actually happens here
##
## The horizontal force on a standing passenger is the tangential force the bus
## floor can transmit, bounded by Coulomb friction: `|f| <= mu * m * g`.
##
##   - Coasting or accelerating gently: the floor can supply the handful of
##     newtons needed, `f` stays inside the cone, and the passenger's
##     acceleration equals the bus's. They move with it. This is the First Law.
##
##   - Braking hard: the bus decelerates faster than `mu * g` allows the floor
##     to follow, `f` saturates at the cone, and the passenger's acceleration
##     can then only be `mu * g`. They keep going forward. This is also the
##     First Law - the body does what its inertia tells it to.
##
## The slip threshold is therefore `a_critical = mu * g`, which for
## `mu = 0.25` is 2.45 m/s^2. The lab's default 3.0 m/s^2 brake is above it,
## so the passenger slips. Nothing about that is special-cased.
##
## ## Vertical
##
## The body is locked against rotation so a learner sees a slide rather than a
## fall, and it is seated so its collider bottom rests on the floor collider.
## The vertical contact is the solver's, not a placement that is refreshed by
## hand every frame.
##
## ## This node draws NOTHING
##
## The world runs at scale 1.0 (see `lab_world.gd`), so a 1.75 m figure is under
## two pixels tall here. The body publishes its geometry and its real state; the
## lab's drawer paints the character from those. One-way flow: it reads, and it
## never writes.

## Standing height, m.
const HEIGHT_M := 1.75
## Shoulder width, m.
const WIDTH_M := 0.46
## Default floor friction of a bus floor. Deliberately low: a polished floor
## with a smooth sole is genuinely slippery, and it is what makes the lesson
## visible at 3 m/s^2.
const DEFAULT_MU := 0.25

## The acceleration a three-point seatbelt is modelled as being able to supply,
## in g. The belt is not a floor: it is sized to hold the occupant through a
## crash, so it can transmit far more than `mu * g`. 30 g is a deliberately
## conservative engineering cap - the regulatory chest criterion for a complete
## restraint system is of the order of 60 g - and it is more than an order of
## magnitude above the 2.9 m/s^2 bus braking in this laboratory. With the belt
## on, the occupant's acceleration therefore matches the bus's instead of being
## capped by the floor, which is the comparison the mockup asks for.
const BELT_MAX_ACCEL_G := 30.0

## Mass, kg. A standing adult plus their effects.
var person_mass_kg: float = 70.0:
	set(value):
		person_mass_kg = maxf(1.0, value)
		_refresh_mass()

## Frictional coupling to the floor, unitless. The learner can raise it until
## the passenger stops slipping, which is the whole experiment.
var floor_mu: float = DEFAULT_MU:
	set(value):
		floor_mu = maxf(0.0, value)
		queue_redraw()

## Horizontal force the floor transmitted on the last step, N. Signed. The
## equal-and-opposite force is applied to the bus by the lab.
var floor_force_n: float = 0.0
## Horizontal force the seatbelt transmitted on the last step, N. Signed. The
## equal-and-opposite force on the bus is applied by the lab, exactly as the
## floor's reaction is.
var belt_force_n: float = 0.0
## True while the occupant is belted in.
var seatbelt_on: bool = false
## Signed acceleration the solver delivered on the last step, m/s^2.
var measured_accel_m_s2: float = 0.0

## Reference position at the last reset, m. Slip is measured from here.
var _anchor_x: float = 0.0
var _prev_v: float = 0.0

func _ready() -> void:
	add_to_group("sim_physics_body")
	_refresh_mass()
	gravity_scale = LabUnits.GRAVITY_SCALE
	# Locked rotation: the lesson is a slide, not a topple, and a 1.75 m box
	# pivoting on a low-friction floor would spend the run wobbling.
	lock_rotation = true
	angular_damp = 0.0
	linear_damp_mode = RigidBody2D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	continuous_cd = RigidBody2D.CCD_MODE_CAST_RAY
	can_sleep = false
	# No solver friction: the floor's grip is modelled explicitly by
	# `apply_floor_friction()` so the coefficient the learner sets is the
	# coefficient that is used, instead of a product of two body materials
	# combined by an engine default.
	var mat := PhysicsMaterial.new()
	mat.friction = 0.0
	mat.bounce = 0.0
	physics_material_override = mat

	var cs := CollisionShape2D.new()
	var shape := RectangleShape2D.new()
	shape.size = Vector2(LabUnits.m_to_u(WIDTH_M), LabUnits.m_to_u(HEIGHT_M))
	cs.shape = shape
	add_child(cs)
	set_physics_process(true)

func _refresh_mass() -> void:
	mass = person_mass_kg

## How far the passenger has travelled along x from where they were placed, m.
##
## This is DISPLACEMENT, not slip. Slip is displacement RELATIVE TO THE BUS, and
## is computed by the lab (sim_first.rider_slip_m()), because the body must
## never hold a reference to the bus. Measuring slip against a fixed world anchor
## instead counts the bus's own travel as slip, which made a rider who was
## moving perfectly with the bus appear to slide a metre per six ticks.
func travelled_m() -> float:
	return LabUnits.u_to_m(position.x) - _anchor_x

## The acceleration at which the floor can no longer hold on, m/s^2. Shown in
## the formula readout so the learner can compare it with the HUD's `a`.
func critical_accel_m_s2() -> float:
	return floor_mu * LabUnits.GRAVITY_M_S2

## Hands the floor's tangential force to the solver and nothing else.
##
## `floor_speed_m_s` is the velocity of the surface the feet are standing on.
## The force needed to drag the passenger along with it exactly is
## `m * (v_floor - v_passenger) / dt`; Coulomb friction caps that at
## `mu * m * g`. Inside the cone the passenger tracks the floor; outside it the
## cap wins and the passenger keeps their own velocity. That single clamp is
## the entire lesson - there is no scripted throw anywhere.
func apply_floor_friction(floor_speed_m_s: float, delta: float) -> void:
	if delta <= 0.0:
		return
	var v: float = linear_velocity.x
	var v_rel: float = LabUnits.m_to_u(floor_speed_m_s) - v
	# The force that would exactly cancel the relative velocity this step. The
	# relative velocity is in world units, so it is converted back to m/s before
	# it is multiplied by kg: without that conversion the "needed" force is 100x
	# too large and the Coulomb clamp saturates on every tick, which turns a
	# proportional grip into a bang-bang one.
	var needed: float = person_mass_kg * LabUnits.u_to_m(v_rel) / delta
	var cap: float = LabUnits.max_friction(floor_mu, person_mass_kg)
	var applied: float = clampf(needed, -cap, cap)
	floor_force_n = applied
	# `constant_force`, not `apply_force`. `apply_force()` is PERSISTENT in Godot
	# 4 and zero does not cancel it, so the `absf(applied) > 0.0` guard that used
	# to sit here left the previous tick's friction installed on any frame where
	# the rider happened to be moving exactly with the bus - a stale force acting
	# on a body that should have been coasting. Assigning unconditionally makes
	# "no friction" a value rather than an omission. Same contract as lab_bus,
	# lab_cart and lab_spring_cart.
	constant_force = Vector2(LabUnits.n_to_u(applied), 0.0)

## The seatbelt's own restraint force, N.
##
## The same need-and-clamp model as the floor, with the belt's much larger
## limit. The force needed to make the occupant track the seat is
## `m * (v_seat - v_occupant) / dt`; the belt supplies it until the cap, so a
## belted occupant decelerates WITH the bus instead of at `mu * g`. Nothing
## here is a scripted animation: the value handed to the solver is the value
## the solver integrates, and the lab applies its equal-and-opposite reaction
## to the bus.
##
## The belt also replaces the floor force for the step. A belted occupant is
## still on the floor, but the belt is the member that carries the load, and
## adding both would double-count the same interaction.
func apply_seatbelt(floor_speed_m_s: float, delta: float) -> void:
	if delta <= 0.0:
		return
	var v: float = linear_velocity.x
	var v_rel: float = LabUnits.m_to_u(floor_speed_m_s) - v
	var needed: float = person_mass_kg * LabUnits.u_to_m(v_rel) / delta
	var cap: float = person_mass_kg * BELT_MAX_ACCEL_G * LabUnits.GRAVITY_M_S2
	var applied: float = clampf(needed, -cap, cap)
	belt_force_n = applied
	floor_force_n = 0.0
	constant_force = Vector2(LabUnits.n_to_u(applied), 0.0)

## Releases the belt and clears any force it was holding, so switching it off
## cannot leave the last step's restraint installed on the body.
func release_seatbelt() -> void:
	seatbelt_on = false
	belt_force_n = 0.0
	constant_force = Vector2.ZERO

func _physics_process(delta: float) -> void:
	if delta > 0.0:
		# `linear_velocity` is in world units, so convert before reporting SI.
		measured_accel_m_s2 = LabUnits.u_to_m(
			(linear_velocity.x - _prev_v) / delta)
	_prev_v = linear_velocity.x

## Seated centre height, world units: the floor line plus half the body.
var _floor_centre_y: float = 0.0
## Seated x, world units, applied through `_integrate_forces()`.
var _target_x: float = 0.0
## Set by `seat_at()` and consumed by the next `_integrate_forces()`.
var _pending_seat: bool = false

## Holds the rider on the bus floor, and applies any pending placement.
##
## The rider's whole lesson is horizontal - they either hold their footing or
## slide along the floor - so the vertical degree of freedom is constrained out
## for the same measured reason as on the bus, and in the same engine hook. See
## `lab_bus._integrate_forces()`, which also explains why placement has to go
## through that hook rather than through a plain `position` write.
func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	var t: Transform2D = state.transform
	var parent: Node2D = get_parent() as Node2D
	if parent == null:
		return
	# Local targets lifted into the GLOBAL space `state` works in. See
	# `lab_bus._integrate_forces()`: the world node's global origin is not zero,
	# because it sits inside the stage's three-column layout.
	var to_world: Transform2D = parent.global_transform
	var want_x: float = (to_world * Vector2(_target_x, 0.0)).x
	var want_y: float = (to_world * Vector2(0.0, _floor_centre_y)).y

	if _pending_seat:
		_pending_seat = false
		t.origin.x = want_x
		t.origin.y = want_y
		state.linear_velocity = Vector2.ZERO
		state.angular_velocity = 0.0
		state.transform = t
		return

	# Only the floor plane is constrained outside a placement. See
	# `lab_bus._integrate_forces()` for why the transform is written
	# conditionally - and for the non-finite sanitisation below.
	if not state.linear_velocity.is_finite():
		state.linear_velocity = Vector2.ZERO
	if not is_finite(state.angular_velocity):
		state.angular_velocity = 0.0
	var dirty: bool = false
	if not is_finite(t.origin.x):
		t.origin.x = want_x
		dirty = true
	if not is_zero_approx(state.linear_velocity.y):
		state.linear_velocity.y = 0.0
	if not is_equal_approx(t.origin.y, want_y):
		t.origin.y = want_y
		dirty = true
	if dirty:
		state.transform = t

## Signed position along x, m.
func x_m() -> float:
	return LabUnits.u_to_m(position.x)

## Signed speed along x, m/s.
func speed_m_s() -> float:
	return LabUnits.u_to_m(linear_velocity.x)

## Gives the passenger a velocity change of `dv` m/s, for a push that goes
## through the bus floor. See `lab_bus.push_delta_v` for why the impulse is
## derived from a velocity rather than specified as a force.
func push_delta_v(dv: float) -> void:
	apply_central_impulse(Vector2(LabUnits.m_to_u(dv) * person_mass_kg, 0.0))

## Puts the passenger on the floor of a bus whose floor surface is `floor_y_m`,
## `offset_m` behind the bus's own origin. All arguments are METRES.
##
## The placement is applied by `_integrate_forces()` on the next physics step;
## see `lab_bus.seat_at()` for why a plain `position` write is not enough.
func seat_at(bus_origin_m: Vector2, offset_m: float, floor_y_m: float) -> void:
	freeze = false
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0
	_floor_centre_y = LabUnits.m_to_u(floor_y_m + HEIGHT_M * 0.5)
	_target_x = LabUnits.m_to_u(bus_origin_m.x + offset_m)
	_pending_seat = true
	position = Vector2(_target_x, _floor_centre_y)
	_anchor_x = LabUnits.u_to_m(_target_x)
	_prev_v = 0.0
	# Persistent solver state, exactly as on the bus: a RESET must not leave
	# the belt/floor force of the last running tick applied forever.
	constant_force = Vector2.ZERO
	constant_torque = 0.0
	floor_force_n = 0.0
	belt_force_n = 0.0
	measured_accel_m_s2 = 0.0

## Sets the anchor `travelled_m()` is measured from, in metres. Called whenever
## the lab places the pair, so RESET always reports zero travel.
func set_anchor(x_m: float) -> void:
	_anchor_x = x_m

func height_m() -> float:
	return HEIGHT_M

func width_m() -> float:
	return WIDTH_M