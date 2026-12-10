class_name LabUnits
extends RefCounted

## THE unit convention for every simulation (repair pass, phase 11).
##
## ## Why this file exists
##
## The three labs had three different conventions:
##
##   sim_second : metres inside a node scaled to 26 px/m   (correct)
##   sim_third  : raw pixels with a private 9 px/m factor   (a second scale)
##   sim_first  : raw pixels, no scale at all              (no scale)
##
## So the same "one metre" was 26 px in one lab, 9 px in another and an
## arbitrary number of pixels in the third, which made a force, a velocity or
## a distance mean something different depending on where you read it. This
## file is now the only place a conversion is allowed to live.
##
## ## The convention
##
## **1 world unit = 1 metre.** Mass in kg, force in N, velocity in m/s,
## acceleration in m/s^2. Metres are unreadably small on screen, so the
## physics world node carries a `scale` of `PX_PER_M` and rendering converts
## exactly once, at the boundary, via `m_to_px()` / `px_to_m()`.
##
## Physics code never multiplies by a pixel count. Presentation code never
## computes a force. That is the whole point (phase 12).
##
## ## Gravity
##
## Godot's 2D default gravity is 980 px/s^2. In a metre-scaled world that
## would be 980 m/s^2 - a hundred times Earth, which silently pins every body
## to the floor and makes a Coulomb friction cone (`mu * m * g`) a hundred
## times too large. `GRAVITY_SCALE` is the per-body correction that puts the
## solver back on Earth gravity in the labs' own units.

## Screen pixels per metre. Unchanged from the value sim_second already used,
## so adopting it everywhere keeps the working lab pixel-identical.
const PX_PER_M := 26.0

## World units per metre.
##
## ## Why the world unit is a CENTIMETRE and not a metre
##
## This is the third convention this file has had to hold, and the first two
## were both unworkable. The measurements are recorded here because they are
## not obvious and they are expensive to rediscover:
##
## **World unit = 1 metre, world node scaled by PX_PER_M.** Looks correct -
## colliders are authored in metres and `position` reads back in metres. But
## Godot BAKES a scaled parent's transform into a `RigidBody2D` and sets the
## child's own scale to 1/26 so its global scale stays 1. The solver then works
## in global pixels while `position` stays in local metres, and the two
## disagree by exactly the scale factor. Measured: a bus at a reported
## 6.00 m/s advanced 0.0038 m per tick instead of 0.1. Every collider was also
## 26x too small in global space, so the carts were invisible slivers.
##
## **World unit = 1 metre, world node at scale 1.** The integration is correct
## this time, but the colliders become sub-pixel: a 0.12 m floor slab is an
## eighth of a pixel and a 0.83 m chassis is most of one. Godot's 2D solver has
## a contact slop measured in pixels, so it resolves those contacts as deep
## overlaps and fires the bodies apart. Measured: the bus and the rider both
## rose steadily off the road, accelerating as they went.
##
## **World unit = 1 centimetre (this).** Colliders land between 12 and 900
## units - comfortably above every solver tolerance - the world node stays at
## scale 1.0 so nothing is baked away, and gravity needs no correction at all:
## Godot's default is 980 units/s^2, which at 100 units per metre is exactly
## 9.8 m/s^2. So `gravity_scale` is 1.
##
## Every lab, body and HUD still reads and writes plain SI - metres, kg,
## newtons, m/s, m/s^2. The conversion to world units happens inside the body,
## at the single point where a value is handed to Godot, and back again on the
## way out. No lab ever sees a world unit.
const U_PER_M := 100.0
## Force multiplier: 1 N acting on 1 kg must produce 9.8 m/s^2, which is
## 980 world units/s^2, so a newton is worth 100 units of force per kilogram.
const FORCE_U_PER_N := U_PER_M

## Standard gravity, m/s^2.
const GRAVITY_M_S2 := 9.8
## Godot 4's `physics/2d/default_gravity`, in world units per second squared.
## At `U_PER_M` = 100 this is already 9.8 m/s^2, so bodies need no correction.
const GODOT_GRAVITY := 980.0

## What every lab body must set as `gravity_scale`. Exactly 1, because the world
## unit was chosen to make it so.
const GRAVITY_SCALE := GRAVITY_M_S2 * U_PER_M / GODOT_GRAVITY

## -------------------------------------------------- conversions

## Metres to world units. The ONLY place a length becomes a physics quantity.
static func m_to_u(m: float) -> float:
	return m * U_PER_M

## World units to metres. The ONLY place a physics quantity becomes a length.
static func u_to_m(u: float) -> float:
	return u / U_PER_M

## Newtons to world units of force. Applied masses are still kilograms, so this
## is what makes `a = F / m` come out in m/s^2 after `u_to_m`.
static func n_to_u(newtons: float) -> float:
	return newtons * FORCE_U_PER_N

## Metres to stage pixels. The ONLY place a length becomes a pixel.
static func m_to_px(m: float) -> float:
	return m * PX_PER_M

## Stage pixels to metres. The ONLY place a pixel becomes a length.
static func px_to_m(px: float) -> float:
	return px / PX_PER_M

## World units straight to stage pixels - the conversion the drawers do, since
## bodies report their state in world units and pictures need pixels.
static func u_to_px(u: float) -> float:
	return u * PX_PER_M / U_PER_M

## -------------------------------------------------- Newton's laws

## Acceleration a mass reaches under a net force, m/s^2. F = ma rearranged.
## Used for read-outs and for test expectations, never to move a body: the
## body's acceleration is whatever the solver produces.
static func accel(force_n: float, mass_kg: float) -> float:
	return force_n / maxf(mass_kg, 0.001)

## Maximum tangential force a surface can transmit before it slides, N.
## Coulomb: `f_max = mu * N`, and the normal force on level ground is `m * g`.
static func max_friction(mu: float, mass_kg: float) -> float:
	return mu * mass_kg * GRAVITY_M_S2

## Rolling resistance on a level road, N. A real opposing force proportional
## to the normal load, not a per-frame velocity decrement - so it composes
## with braking and with a drive force instead of fighting them.
static func rolling_resistance(crr: float, mass_kg: float) -> float:
	return crr * mass_kg * GRAVITY_M_S2