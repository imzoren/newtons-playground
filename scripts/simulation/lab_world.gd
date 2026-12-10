extends Node2D

## Shared physics world for the labs.
##
## ## Units
##
## The simulation runs in SI units: 1 world unit = 1 metre, mass in kg, force
## in N, velocity in m/s. The scale that used to live here is `LabUnits`
## (repair pass, phase 11) - it was duplicated in four places, so the labs could
## disagree about how long a metre was.
##
## ## THIS NODE MUST STAY AT SCALE 1.0
##
## It used to carry `scale = PIXELS_PER_METRE`, so that metres could be written
## straight into collider sizes and read straight off `position`. That looks
## right and is not: **Godot compensates a `RigidBody2D`'s scale when its parent
## is scaled**, setting the child's local scale to 1/26 so its *global* scale
## stays 1. The colliders are then sized in global pixels instead of metres, and
## - the part that is genuinely hard to see - the solver integrates velocity in
## that same global space and hands the result back in the child's local metres.
## The net effect was a body travelling at a measured 6.00 m/s advancing
## 0.0038 m per tick instead of 0.1: everything was 26x too slow, and it looked
## plausible because the velocity read-out was exactly right.
##
## So the rule is now:
##
##   PHYSICS  - this node, scale 1, everything in metres. Bodies own colliders
##               only. They draw NOTHING, because 9 m is 9 px at scale 1.
##   VISUALS  - the lab's drawer, a `Control` in unscaled pixel space, which
##               reads body positions and converts metres to pixels exactly once
##               via `LabUnits`.
##
## That boundary is the phase 12 separation, arrived at the hard way.
##
## Godot's built-in 2D solver is used directly (`RigidBody2D`,
## `StaticBody2D`, `CollisionShape2D`). No external physics API is added: the
## built-in solver is sufficient for planar rigid bodies with friction, which
## is all these labs need.

## Road surface height above the bottom of the stage, in metres. Also the height
## of the road collider's top face, so the drawn road and the collider cannot
## disagree.
const ROAD_HEIGHT_M := 1.2
## Friction of the road surface. Deliberately very low: a wheel rolls, it does
## not slide, and every horizontal force in these labs is applied explicitly so
## the net force on the HUD is exactly what the learner dialled in.
const ROAD_FRICTION := 0.02

var ground: StaticBody2D
## Metres of visible road width, used by the labs to size their scenes.
var span_m: float = 18.0

func _ready() -> void:
	# See the header: this must stay 1.0.
	scale = Vector2.ONE

## Builds the road: a static body the carts and the bus actually rest on.
##
## Friction comes from the material assigned here, so it is the same number the
## solver uses rather than something the visuals assume.
##
## `width_m` is in METRES for the caller's convenience and is converted to world
## units here, so no lab has to know the world unit.
func build_ground(width_m: float, friction: float = ROAD_FRICTION) -> StaticBody2D:
	var w_u: float = LabUnits.m_to_u(width_m)
	span_m = width_m
	ground = StaticBody2D.new()
	ground.name = "Ground"
	var mat := PhysicsMaterial.new()
	mat.friction = friction
	mat.bounce = 0.0
	ground.physics_material_override = mat
	ground.add_to_group("sim_physics_body")

	var shape := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	# A thick slab so nothing can tunnel through it at speed.
	rect.size = Vector2(w_u + LabUnits.m_to_u(40.0), LabUnits.m_to_u(6.0))
	shape.shape = rect
	# ## WHY THE SIGN IS A PLUS
	#
	# In Godot 2D, +y is DOWN. The drivable surface is at
	# `ROAD_HEIGHT_M` (1.2 m) BELOW this node's origin, and every body seats
	# itself so its collider's BOTTOM edge lands exactly on that line. So the
	# slab has to hang DOWNWARD from the surface: its top edge at
	# `ROAD_HEIGHT_M`, which puts its CENTRE half its thickness lower.
	#
	# This used to be a MINUS. That put the slab's centre ABOVE the surface, so
	# the slab spanned y = -480 .. +120 - the road was an inverted ceiling
	# hanging over the stage, and every cart seated below it was in open air.
	#
	# ## Why that stayed hidden for so long
	#
	# Because the carts were never supported by anything and simply fell, and
	# the drawers only ever read a body's X and wheel roll - never its Y. The
	# road line is drawn from `road_y_px`, so a cart falling to y = 60 m still
	# painted correctly on the road. Every horizontal physics assertion passed,
	# because the lesson is horizontal.
	#
	# It then destroyed the process on RESET. `seat_at()` teleports the body
	# back up to the seat, and Godot's solver reads a transform jump as real
	# motion and integrates the implied velocity - the file that owns `seat_at`
	# documents this exact trap. From 60 m that implied velocity is ~345,000
	# units/s, the body arrives inside the slab, and the contact solver answers
	# with a separation impulse large enough to reach NaN. NaN in a RigidBody2D
	# is not a wrong number on a HUD chip: it poisons the broadphase AABBs and
	# every subsequent draw call, which is the reported "crashes" and the
	# thousands of "Vector2 cannot be normalized" warnings.
	#
	# So the slab's top edge is the surface, and the thickness goes downward.
	shape.position = Vector2(w_u * 0.5,
		LabUnits.m_to_u(ROAD_HEIGHT_M) + LabUnits.m_to_u(3.0))
	ground.add_child(shape)
	add_child(ground)
	return ground

## A vertical wall at `x_m` (metres), in world units. Used to bound a lab's
## road so a body cannot simply drive out of the scene: the wall is a real
## collider, so the body is stopped by contact rather than by a script clamping
## its position.
##
## ## THE SIGN — the barrier used to be a ghost (fixed 2026-11-05)
##
## The surface line is local y = +ROAD_HEIGHT_M (y points DOWN; the slab hangs
## DOWNWARD from it). Every body is pinned by its own `_integrate_forces` into
## the band BELOW the surface line (the bus's collider spans y = 120..215).
## This collider used to hang UPWARD from the surface line (y = -280..+120),
## sharing only the plane y = 120 with the bodies: no vertical overlap, no
## collision, and a body drove straight through it at full speed — measured,
## x = 24 m -> 76 m at 10 m/s with zero change in velocity. The wall was a
## promise, not a collider.
##
## It now hangs DOWNWARD from the surface line like the slab, covering the
## whole band the bodies are pinned into. Nothing else about the world, the
## bodies or the physics changed.
func build_barrier(x_m: float, height_m: float = 4.0) -> StaticBody2D:
	var wall := StaticBody2D.new()
	wall.name = "Barrier"
	var mat := PhysicsMaterial.new()
	mat.friction = 0.4
	mat.bounce = 0.0
	wall.physics_material_override = mat
	wall.add_to_group("sim_physics_body")
	var cs := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(LabUnits.m_to_u(0.6), LabUnits.m_to_u(height_m))
	cs.shape = rect
	cs.position = Vector2(0.0,
		LabUnits.m_to_u(ROAD_HEIGHT_M) + LabUnits.m_to_u(height_m) * 0.5)
	wall.add_child(cs)
	wall.position = Vector2(LabUnits.m_to_u(x_m), 0.0)
	add_child(wall)
	return wall

## The ground's top surface, in METRES. Bodies convert it with
## `LabUnits.m_to_u()` when they seat themselves on the road.
func road_surface_m() -> float:
	return ROAD_HEIGHT_M

## Puts the road surface at `y_px` in this node's parent, which is a pixel-space
## `Control`. The node stays at scale 1.0, so this is pure positioning: the
## metre-scaled quantities stay inside the solver.
func place_road_at_px(y_px: float) -> void:
	position.y = y_px - LabUnits.u_to_px(LabUnits.m_to_u(ROAD_HEIGHT_M))

## Road surface position in the parent's PIXELS, for the drawer to draw
## against. This is the only place the road line crosses from world units to
## pixels.
func road_y_px() -> float:
	return position.y + LabUnits.u_to_px(LabUnits.m_to_u(ROAD_HEIGHT_M))

## Pixels per metre, re-exported so a lab never hardcodes the constant.
func px_per_m() -> float:
	return LabUnits.PX_PER_M