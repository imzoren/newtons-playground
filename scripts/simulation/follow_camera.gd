extends RefCounted

## FollowCamera — a professional 2D follow camera for the metre-scaled labs.
##
## =========================================================================
## WHAT THIS IS FOR
## =========================================================================
##
## The First Law lab used to paint the bus at `x_m * 26` with no camera at all:
## the world's origin was the stage's left edge, so a bus that travelled past
## the stage width simply drove off the screen and the lesson happened
## somewhere the learner could not see. The Second and Third Law labs had the
## same defect: nothing reframed, nothing panned.
##
## This owns the three things a follow camera must get right and nothing else:
##
##   POSITION — where the camera sits along x, in metres.
##   ZOOM     — a uniform world scale, 1.0 at rest, easing out at speed so a
##              fast bus still has road ahead of it. Never below ZOOM_MIN, so
##              the bus never becomes unreadably small.
##   FRAME    — an optional fit of a second body (the other cart), used by the
##              Second and Third Law labs to keep BOTH actors on screen at
##              every separation.
##
## It is PURE LOGIC: no scene nodes, no physics, no drawing. The labs call
## `update()` once per fixed physics tick and hand the result to their drawer,
## exactly the way they hand it the bodies' positions. Nothing here reads or
## writes a `RigidBody2D`.
##
## ## The model
##
##   lookahead = clamp(v * LOOKAHEAD_S, ±MAX_LOOKAHEAD_M)
##   anchor    = ANCHOR of the visible width, on the side the motion goes
##   desired   = target + lookahead - anchor * visible_m
##   dead zone = keep the current camera while the subject sits inside
##               ±DEAD_ZONE_FRAC of the anchor and is nearly still
##   position  = exponential damp toward `desired` at POS_RATE per second
##   zoom      = exponential damp toward the speed/fit target at ZOOM_RATE
##   clamp     = [0, span - visible], or the centred offset when the world is
##               narrower than the view
##
## Every constant is named here so tuning is one edit in one file.

## Fastest the camera ever zooms out. 0.72 keeps a 9 m bus about 170 px wide
## on a 500 px stage — small, but still legible, and a great deal better than
## parked half off-screen.
const ZOOM_MIN := 0.72
## Zoom floor used ONLY when framing a pair that has spread wide, so two carts
## can both stay visible at the world extremes even on a small stage.
const ZOOM_PAIR_MIN := 0.64
## Above this speed the camera starts easing out.
const ZOOM_START_V := 9.0
## At this speed the full zoom-out is reached.
const ZOOM_FULL_V := 22.0
## Seconds of velocity projected ahead of the subject. This is what puts road
## in front of a fast bus instead of road behind it.
const LOOKAHEAD_S := 0.85
const MAX_LOOKAHEAD_M := 7.0
## Half-width of the no-move zone, as a fraction of the visible width.
const DEAD_ZONE_FRAC := 0.14
## Where the subject sits horizontally when it is being followed, as a fraction
## of the visible width counted from the side it is travelling toward.
const ANCHOR := 0.36
## Exponential approach rates (per second). Higher = snappier, lower = floatier.
const POS_RATE := 5.0
const ZOOM_RATE := 2.6
## Margin added around a framed pair of actors, metres.
const FRAME_MARGIN_M := 2.0

## Camera position along x, metres, in the same world the bodies live in.
var cam_x_m: float = 0.0
## Uniform world scale. 1.0 at rest.
var zoom: float = 1.0
## Width of the world currently in view, metres.
var vis_m: float = 0.0

## Puts the camera on the subject immediately, with no travel. Called on
## seat/reset so a restarted lab never opens with a flying camera.
func reset(target_x_m: float, stage_width_px: float, px_per_m: float,
		span_m: float) -> void:
	zoom = 1.0
	vis_m = _visible_m(stage_width_px, px_per_m, span_m)
	cam_x_m = _clamp_cam(target_x_m - vis_m * ANCHOR, vis_m, span_m)

## Advances the camera one tick. `frame_span_m` is the separation of a second
## body that must stay visible too; pass 0.0 for a single subject.
##
## Returns {"cam_x_m", "zoom", "ppm", "vis_m"} — `ppm` is the effective
## pixels-per-metre the drawer should use (px_per_m * zoom).
func update(delta: float, target_x_m: float, velocity_m_s: float,
		stage_width_px: float, px_per_m: float, span_m: float,
		frame_span_m: float = 0.0) -> Dictionary:
	if stage_width_px <= 0.0 or px_per_m <= 0.0:
		return _out(px_per_m)
	var v: float = velocity_m_s
	var lookahead: float = clampf(v * LOOKAHEAD_S, -MAX_LOOKAHEAD_M, MAX_LOOKAHEAD_M)

	# --- zoom target: from speed, and from the need to keep a pair framed ---
	var speed_t: float = clampf(
		(absf(v) - ZOOM_START_V) / (ZOOM_FULL_V - ZOOM_START_V), 0.0, 1.0)
	var zoom_target: float = lerpf(1.0, ZOOM_MIN, speed_t)
	var vis0: float = stage_width_px / px_per_m
	if frame_span_m > 0.0:
		# The pair must fit: span plus a margin, never below what the speed
		# easing already chose. The pair floor is lower than the single-subject
		# floor so a fully separated pair still fits on a small stage.
		zoom_target = minf(zoom_target,
			clampf(vis0 / (frame_span_m + FRAME_MARGIN_M), ZOOM_PAIR_MIN, 1.0))
	elif absf(v) > 0.5:
		# The lookahead point must stay inside the frame, ahead of the subject.
		var need: float = (absf(lookahead) + 2.0) / (1.0 - ANCHOR)
		zoom_target = minf(zoom_target, clampf(vis0 / need, ZOOM_MIN, 1.0))
	zoom = _damp(zoom, zoom_target, ZOOM_RATE, delta)

	vis_m = vis0 / zoom

	var desired: float = 0.0
	# --- desired position, with the anchor on the travel side ---
	if frame_span_m > 0.0:
		# Framing a pair: keep the pair CENTRED. Anchoring ahead of the motion
		# would put the trailing actor off the near edge once the separation
		# exceeds ~5 m.
		desired = target_x_m - vis_m * 0.5
		var s: float = (target_x_m - cam_x_m) / vis_m
		if absf(s - 0.5) <= DEAD_ZONE_FRAC and absf(v) < 0.75:
			desired = cam_x_m
	else:
		var anchor: float = ANCHOR if v >= 0.0 else (1.0 - ANCHOR)
		desired = target_x_m + lookahead - vis_m * anchor
		var s2: float = (target_x_m - cam_x_m) / vis_m
		if absf(s2 - ANCHOR) <= DEAD_ZONE_FRAC and absf(v) < 0.75:
			desired = cam_x_m
	# Hard containment: if the pair does not fit at the current zoom, zoom out
	# immediately. The damped path approaches smoothly, but it must never let
	# either actor leave the frame on the way.
	if frame_span_m > 0.0:
		var need_zoom: float = clampf(vis0 / (frame_span_m + FRAME_MARGIN_M),
			ZOOM_PAIR_MIN, 1.0)
		if zoom > need_zoom:
			zoom = need_zoom
			vis_m = vis0 / zoom
	cam_x_m = _clamp_cam(
		_damp(cam_x_m, _clamp_cam(desired, vis_m, span_m), POS_RATE, delta),
		vis_m, span_m)
	# Hard containment: after every clamp above, make sure the pair is inside
	# the frame. The damped path converges, but it must never leave either
	# actor off the stage mid-flight.
	if frame_span_m > 0.0:
		var left_edge: float = target_x_m - frame_span_m * 0.5
		var right_edge: float = target_x_m + frame_span_m * 0.5
		cam_x_m = minf(cam_x_m, left_edge)
		cam_x_m = maxf(cam_x_m, right_edge - vis_m)
	return _out(px_per_m * zoom)

func _out(ppm: float) -> Dictionary:
	return {
		"cam_x_m": cam_x_m,
		"zoom": zoom,
		"ppm": ppm,
		"vis_m": vis_m,
	}

## Visible width in metres at zoom 1.0, clamped so a narrow stage still gets a
## sensible answer before the first layout pass.
func _visible_m(stage_width_px: float, px_per_m: float, span_m: float) -> float:
	if stage_width_px <= 0.0 or px_per_m <= 0.0:
		return span_m
	return stage_width_px / px_per_m

## Keeps the camera inside the world. A world narrower than the view is
## centred rather than clamped to a negative left edge.
func _clamp_cam(x: float, vis: float, span_m: float) -> float:
	var max_cam: float = span_m - vis
	if max_cam < 0.0:
		return max_cam * 0.5
	return clampf(x, 0.0, max_cam)

func _damp(cur: float, target: float, rate: float, delta: float) -> float:
	if delta <= 0.0:
		return cur
	return lerpf(cur, target, 1.0 - exp(-rate * delta))
