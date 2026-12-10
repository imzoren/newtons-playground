class_name LabSpring
extends RefCounted

## The spring between Cart A and Cart B: the source of the action/reaction pair
## this lab exists to demonstrate.
##
## =========================================================================
## WHAT THIS IS, AND WHY IT IS NOT A `RigidBody2D`
## =========================================================================
##
## The obvious reading of "real physics" is to build the spring out of physics
## bodies and let the solver produce the contact impulse, then read it back off
## the contact list. That was tried against Godot's 2D solver and abandoned for
## concrete reasons, recorded here so it is not retried blindly:
##
##   - A spring you can pin between two free bodies has no `StaticBody2D` to
##     belong to. It has to be a body with mass, and any mass it has either
##     changes the momentum the read-out is supposed to conserve or has to be
##     made negligible by a fudge factor.
##   - Contact impulses in Godot 4 come from `get_contact_impulse()`, which is
##     populated from the PREVIOUS solver step and is normalised by its own
##     internal convention. It is not documented as newtons. Reading a physics
##     answer off it and printing "N" would put a number on screen that no law
##     in the brief can be checked against.
##   - The first Law screen in this project already established the pattern:
##     the lab hands the solver forces in newtons and reads state back. This
##     file keeps that.
##
## So the spring is Hooke's law evaluated from the two carts' REAL positions and
## REAL velocities, and the resulting force is handed to the solver as an
## ordinary newton force. That is a real force on a real body; the acceleration
## that follows, and every number on screen after that, is the solver's.
##
## =========================================================================
## WHAT IS ACTUALLY DEMONSTRATED RATHER THAN ASSERTED
##
##   1. The extension comes from where the carts really are. Nothing writes a
##      position.
##   2. Both carts are handed ONE computed force as exact negatives. The pair
##      cannot come out unequal, because there is only one number.
##   3. The accelerations are NOT equal. `a = F/m` with the same F and two
##      different m gives two different accelerations, and the lab shows the
##      heavier cart winning.
##   4. Total momentum is conserved, because nothing else is acting and the
##      engine's own damping is switched off on both bodies. The read-out sums
##      two independently measured momenta and gets zero.

## Spring constant, N/m.
##
## Picked so the worked default - Cart A 2 kg, Cart B 4 kg, spring push 5 -
## gives the brief's clean numbers: a seat compression of 0.25 m at
## `PUSH_N_PER_UNIT` = 2 N per slider step gives 10 N, so
##
##   a_A = 10 / 2 = 5.0 m/s^2      a_B = 10 / 4 = 2.5 m/s^2
##
## A factor of exactly two between the carts, which is the point of the screen.
## It is also soft enough that the spring relaxes over a readable ~0.4 s rather
## than snapping the carts apart in a single frame.
const K_N_PER_M := 40.0

## Newtons of initial spring force per step of the SPRING PUSH slider, which runs
## 1..10. So the slider is the peak force the spring will deliver, 2 N..20 N.
const PUSH_N_PER_UNIT := 2.0

## Viscous damping along the spring's axis, N per m/s of separation rate.
##
## This is a real opposing force on a real damper and it acts on BOTH carts as
## exact negatives, exactly like the spring force. It is here for one reason: an
## undamped spring struck by two free carts rings, and a cart that visibly
## bounces back past its start position destroys the one comparison the screen
## needs - that they separate, once, and the lighter one goes further.
const DAMPING_N_S_PER_M := 2.4

## Gap between the two carts when the spring is at rest, m. Also the gap the
## carts are seated at when SPRING PUSH is at its minimum of 1.
##
## Chosen so the coil is actually visible: at 26 px/m the default seating leaves
## about 30 px between the cart faces, which is where a drawn spring can read as
## a spring. An earlier 0.65 m rest gap compressed to 10 px, which is narrower
## than the two mass labels printed on the trays, so a screenshot of the finished
## lab showed no spring at all.
const REST_GAP_M := 1.40

## Gap the carts are driven to when the spring is wound to `push`. The spring is
## compressed by `REST_GAP_M - gap`, and `k * compression` is therefore exactly
## `PUSH_N_PER_UNIT * push`.
##
## A spring launcher is wound by compressing it FURTHER, so the slider has to
## change the seat, not just a multiplier on a fixed compression. Compressing by
## a constant and scaling the force would make the slider inert at one end and
## explosive at the other.
static func seat_gap_m(push: float) -> float:
	return REST_GAP_M - _push_n(push) / K_N_PER_M

## Force the spring is exerting along its axis, N, POSITIVE meaning "pushing the
## two carts apart".
##
## Read from the bodies, never stored. Returns 0 when the spring is slack, which
## is what happens once the carts have separated past its rest length: the spring
## can push but it cannot pull, so the pair of forces is not merely small at that
## point, it is genuinely over.
static func push_force_n(cart_a: RigidBody2D, cart_b: RigidBody2D,
		half_width_m: float) -> float:
	if not (is_instance_valid(cart_a) and is_instance_valid(cart_b)):
		return 0.0
	# The gap between the two cart FACES, not between their origins.
	var gap_m: float = LabUnits.u_to_m(cart_b.position.x - cart_a.position.x) \
		- 2.0 * half_width_m
	# Compression is positive when the carts are closer together than the spring
	# wants to sit.
	var compression_m: float = REST_GAP_M - gap_m
	if compression_m <= 0.0:
		return 0.0
	# Separation rate: positive while the carts are moving apart. The damping
	# term has to SUBTRACT from the push when they are already separating, or
	# it would add energy instead of removing it.
	var separation_rate: float = LabUnits.u_to_m(
		cart_b.linear_velocity.x - cart_a.linear_velocity.x)
	var f: float = K_N_PER_M * compression_m - DAMPING_N_S_PER_M * separation_rate
	return maxf(0.0, f)

## Peak force the spring will deliver for a given slider position, N. This is
## what the spring produces at the seated compression, and it is what the
## "F = ... N" line of the read-out promises before RELEASE.
static func _push_n(push: float) -> float:
	return clampf(push, 1.0, 10.0) * PUSH_N_PER_UNIT

static func peak_force_n(push: float) -> float:
	return _push_n(push)