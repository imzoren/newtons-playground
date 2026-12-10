extends Control

## The bus passenger for the First Law Discussion's cutaway scene.
##
## ## Why this is not `character_art2d.gd`
##
## The standing figure and the simulation riders use `character_art2d.gd`, and
## that stays as it is: those characters are sized for a full-height stage and
## their poses (`run`, `push`, `throw`) are whole-body actions. This passenger is
## a different job. They are ~90 px tall, seen through a bus window opening, and
## the pose has to stay legible at that size while the torso pitches under them.
##
## Drawn at the old size the figure read as a sticker: the head was ~9 px across
## so the face was two dots, and the default red shirt sat on an orange bus with
## nothing to stand on. Everything below is sized so the silhouette and the
## features survive at the real on-screen size.
##
## ## Construction
##
## Pure vector, drawn every frame, ~40 primitives - cheap enough for a mid-range
## phone. Proportions are about seven heads:
##
##   sole 1.00 | ankle 0.955 | knee 0.735 | hip 0.520
##   shoulder 0.215 | neck 0.175 | head centre 0.108, radius 0.072
##
## Limbs are tapered capsules with rounded joints rather than plain strokes, so
## elbows and knees do not read as broken sticks, and every form is laid over a
## darker silhouette of itself for a clean outline at any size.
##
## ## Posing
##
## The torso pitches about the HIP and both feet stay planted: the legs are
## solved with two-bone IK back to fixed ankle points, so leaning the passenger
## forward can never lift a shoe off the floor or slide it along it. That is the
## single thing that made the previous version look like it was floating.
##
## All poses are driven from outside through four plain floats, so the scene
## decides the physics and this file only decides what a body looks like.

## Torso pitch in radians, POSITIVE = leaning forward, toward +X.
##
## Every pose field below repaints only when its value actually changes. The
## scene re-asserts all of them on every physics tick, and the figure is ~40
## vector primitives; an unconditional repaint per tick re-tessellated the whole
## person sixty times a second for a pose that had not moved.
var lean: float = 0.0:
	set(value):
		if lean == value:
			return
		lean = value
		queue_redraw()
## 0..1 - how far the near hand is up on the overhead rail.
var reach: float = 1.0:
	set(value):
		if reach == value:
			return
		reach = value
		queue_redraw()
## 0..1 - braced: knees soften, shoulders come forward, hand grips harder.
var brace: float = 0.0:
	set(value):
		if brace == value:
			return
		brace = value
		queue_redraw()
## 0..1 - pitched slightly back, used while the bus pulls away again.
var recover: float = 0.0:
	set(value):
		if recover == value:
			return
		recover = value
		queue_redraw()
## Where the overhead rail is, in this control's own coordinates. The scene sets
## it from the bus geometry so the hand meets the actual bar.
var rail_point: Vector2 = Vector2.ZERO:
	set(value):
		if rail_point == value:
			return
		rail_point = value
		queue_redraw()
## Where the NEAR hand makes contact with something - a cart handle, a wall.
## Zero means "not pushing anything", which is every existing caller.
##
## The scene owns the contact, exactly as it owns `rail_point`: this file still
## only decides what a body looks like. The far arm deliberately ignores it and
## stays on the rail, so two hands on one handle do not stack into a single
## thick shape over the shoulder.
var push_point: Vector2 = Vector2.ZERO:
	set(value):
		if push_point == value:
			return
		push_point = value
		queue_redraw()
## Horizontal facing: +1 looks toward +X, -1 toward -X.
##
## First Law only ever needed +1, so the figure is authored facing right. The
## Third Law student walks AWAY from a wall they are pushing, so it needs -1.
## Mirroring is done by negating the x of every joint the solver produced rather
## than by scaling the node, because a negative scale flips the outline drawing
## and the text-like details with it.
var facing: float = 1.0:
	set(value):
		if facing == value:
			return
		facing = value
		queue_redraw()

## Palette. Teal shirt on purpose: the bus is orange, and the old red shirt
## disappeared into it.
var shirt: Color = Color("2E7D8F")
var shirt_dark: Color = Color("1E5A69")
var trousers: Color = Color("36425F")
var trousers_dark: Color = Color("27304A")
var skin: Color = Color("F0C49B")
var skin_dark: Color = Color("D9A47C")
var hair: Color = Color("2E2320")
var shoe: Color = Color("F3F5F9")
var sole: Color = Color("C6CCDA")
var bag: Color = Color("C4453F")
var outline: Color = Color("1A2233")

const OW := 0.011

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)

# ------------------------------------------------------------------ drawing

func _draw() -> void:
	var h: float = size.y
	var w: float = size.x
	if h <= 8.0 or w <= 8.0:
		return
	var cx: float = w * 0.5
	var sole: float = h

	# Contact shadow, squashed onto the floor. Drawn OUTSIDE the mirror below,
	# because the shadow is symmetric about the figure and mirroring it as well
	# would be a no-op at best.
	draw_set_transform(Vector2(cx, sole - h * 0.004), 0.0, Vector2(1.0, 0.15))
	draw_circle(Vector2.ZERO, h * 0.115, Color(0, 0, 0, 0.22))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Facing. The figure is authored looking toward +X; a student who recoils
	# from a wall needs -X, so the whole body is mirrored about `cx` rather than
	# authored twice. It is a draw transform on x ALONE rather than a node scale,
	# which keeps the outline weights even and the round joints circular instead
	# of mirroring them into ellipses.
	var mirror: bool = facing < 0.0
	var hand_target: Vector2 = push_point
	if mirror:
		draw_set_transform(Vector2(cx, 0.0), 0.0, Vector2(-1.0, 1.0))
		cx = 0.0
		if hand_target != Vector2.ZERO:
			hand_target = Vector2(2.0 * size.x * 0.5 - hand_target.x, hand_target.y)
	_figure(cx, h, sole, hand_target)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## The body itself, in the figure's own (possibly mirrored) space.
func _figure(cx: float, h: float, sole: float, hand_target: Vector2) -> void:
	# --- skeleton ------------------------------------------------------
	# Seven-and-a-half heads, measured from the sole up:
	#   head centre 0.070, chin 0.155, shoulder 0.200, hip 0.500,
	#   knee ~0.715, ankle 0.950.
	# The limb RADII below are real anthropometry for a figure of this height -
	# an upper arm is about 1/30 of stature across, a thigh about 1/18. They
	# were originally three to four times too fat, which made the passenger read
	# as a stack of slabs rather than a person.
	var ang: float = lean - recover * 0.10
	var dir := Vector2(sin(ang), -cos(ang))
	var hip := Vector2(cx, h * 0.500)
	var shoulder: Vector2 = hip + dir * (h * 0.300)
	var neck: Vector2 = hip + dir * (h * 0.345)
	var head: Vector2 = hip + dir * (h * 0.430)

	var l1: float = h * 0.225
	var l2: float = h * 0.220
	var stance: float = h * 0.050 * (1.0 - brace * 0.45)
	# Ankles are FIXED. The front foot is forward, the rear foot braced back;
	# `brace` slides the weight off the rear leg without moving either foot.
	var ankle_f := Vector2(cx + stance, sole - h * 0.050)
	var ankle_r := Vector2(cx - stance * 1.15, sole - h * 0.050)

	var hip_half: float = h * 0.085
	var sh_half: float = h * 0.105

	# --- far side first, so the near side overlaps it -------------------
	var knee_r: Vector2 = _solve_knee(hip - Vector2(hip_half * 0.55, 0.0),
		ankle_r, l1, l2, 1.0)
	var hip_r: Vector2 = hip - Vector2(hip_half * 0.55, 0.0)
	_leg(hip_r, knee_r, ankle_r, h, trousers_dark, 0.82)
	var sh_r: Vector2 = shoulder - Vector2(sh_half * 0.62, 0.0)
	_arm(sh_r, _hand_target(sh_r, h, 0.80, hand_target), h, shirt_dark, skin_dark, 0.82)

	# --- torso ---------------------------------------------------------
	_torso(hip, shoulder, hip_half, sh_half, h)

	# --- near side -----------------------------------------------------
	var hip_l: Vector2 = hip + Vector2(hip_half * 0.55, 0.0)
	var knee_l: Vector2 = _solve_knee(hip_l, ankle_f, l1, l2, 1.0)
	_leg(hip_l, knee_l, ankle_f, h, trousers, 1.0)
	var sh_l: Vector2 = shoulder + Vector2(sh_half * 0.62, 0.0)
	var hand: Vector2 = _hand_target(sh_l, h, 1.0, hand_target)
	_arm(sh_l, hand, h, shirt, skin, 1.0)

	# --- head ----------------------------------------------------------
	_head(head, h)

## Tapered limb segment with rounded joints, laid over a darker silhouette of
## itself so the form keeps a clean edge against any background.
func _limb(a: Vector2, b: Vector2, ra: float, rb: float, col: Color,
		alpha: float = 1.0) -> void:
	var d: Vector2 = b - a
	var perp := Vector2(-d.y, d.x).normalized()
	var base := col
	base.a *= alpha
	var dark := outline
	dark.a *= alpha
	var pts := PackedVector2Array([a + perp * ra, b + perp * rb,
		b - perp * rb, a - perp * ra])
	var edge := PackedVector2Array([a + perp * (ra + h_ow(ra)), b + perp * (rb + h_ow(rb)),
		b - perp * (rb + h_ow(rb)), a - perp * (ra + h_ow(ra))])
	draw_colored_polygon(edge, dark)
	draw_circle(a, ra + h_ow(ra), dark)
	draw_circle(b, rb + h_ow(rb), dark)
	draw_colored_polygon(pts, base)
	draw_circle(a, ra, base)
	draw_circle(b, rb, base)

func h_ow(r: float) -> float:
	# Outline weight. Kept light: at the real on-screen size a 1 px ring on each
	# side is already a third of a thigh's width.
	return maxf(0.9, r * 0.22)

## Two-bone IK. Returns the joint position that puts the END EFFECTOR exactly on
## `to`, which is why the shoes never leave the floor when the torso pitches.
func _solve_knee(from: Vector2, to: Vector2, l1: float, l2: float,
		bend: float) -> Vector2:
	var d: Vector2 = to - from
	var dist: float = clampf(d.length(), absf(l1 - l2) + 0.5, l1 + l2 - 0.5)
	var dir: Vector2 = (d.normalized() if d.length() > 0.001 else Vector2.DOWN)
	var a: float = (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var hh: float = sqrt(maxf(0.0, l1 * l1 - a * a))
	var perp := Vector2(-dir.y, dir.x)
	return from + dir * a + perp * hh * bend

## Where a hand wants to be. `side` fades the far hand toward the body so the
## two arms do not overlap into one thick shape.
##
## `push` is the contact point a scene supplied for the NEAR hand - a cart
## handle, a wall. The far arm ignores it on purpose: two hands stacked on one
## handle read as a single mitten growing out of the shoulder.
func _hand_target(sh: Vector2, h: float, side: float,
		push: Vector2 = Vector2.ZERO) -> Vector2:
	if push != Vector2.ZERO and side >= 1.0:
		return push
	var down := Vector2(sh.x + h * 0.030, sh.y + h * 0.300)
	# On the rail: up and slightly forward of the shoulder, which is where an
	# overhead bar sits for someone of this height.
	var up := Vector2(sh.x + h * 0.045, sh.y - h * 0.130)
	if rail_point != Vector2.ZERO:
		up = rail_point
	return down.lerp(up, clampf(reach, 0.0, 1.0) * side)

func _leg(hip: Vector2, knee: Vector2, ankle: Vector2, h: float, col: Color,
		alpha: float) -> void:
	var thigh_r: float = h * 0.027
	var shin_r: float = h * 0.020
	_limb(hip, knee, thigh_r, shin_r * 1.05, col, alpha)
	_limb(knee, ankle, shin_r, h * 0.011, col.darkened(0.06), alpha)
	# Shoe: rounded upper over a darker sole, toe pointing forward. About 0.145
	# of stature long, which is what makes the foot read as a foot and not a
	# blob at the end of the leg.
	var lift: float = h * 0.010
	var heel := ankle - Vector2(h * 0.040, 0.0)
	var toe := ankle + Vector2(h * 0.105, 0.0)
	_limb(heel + Vector2(0.0, -lift * 0.4), toe + Vector2(0.0, -lift * 0.6),
		h * 0.016, h * 0.013, shoe, alpha)
	_limb(heel + Vector2(0.0, lift * 1.1), toe + Vector2(0.0, lift * 0.8),
		h * 0.006, h * 0.005, sole, alpha)

func _arm(sh: Vector2, hand: Vector2, h: float, sleeve: Color, skin_c: Color,
		alpha: float) -> void:
	var upper_r: float = h * 0.016
	var fore_r: float = h * 0.013
	var elbow: Vector2 = _solve_elbow(sh, hand, h * 0.165, h * 0.155)
	_limb(sh, elbow, upper_r, fore_r * 1.05, sleeve, alpha)
	_limb(elbow, hand, fore_r, h * 0.009, skin_c, alpha)
	# Hand: a mitten shape, slightly larger than the wrist so it reads as a grip.
	draw_circle(hand, h_ow(h * 0.013) + 0.5, Color(outline.r, outline.g,
		outline.b, outline.a * alpha))
	draw_circle(hand, h * 0.013, Color(skin_c.r, skin_c.g, skin_c.b, skin_c.a * alpha))

## Elbow IK, bent so the elbow trails the direction of travel.
func _solve_elbow(sh: Vector2, hand: Vector2, l1: float, l2: float) -> Vector2:
	var d: Vector2 = hand - sh
	var dist: float = clampf(d.length(), absf(l1 - l2) + 0.5, l1 + l2 - 0.5)
	var dir: Vector2 = (d.normalized() if d.length() > 0.001 else Vector2.DOWN)
	var a: float = (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var hh: float = sqrt(maxf(0.0, l1 * l1 - a * a))
	var perp := Vector2(-dir.y, dir.x)
	return sh + dir * a + perp * hh

## Torso: shoulders wider than hips, a collar, a shaded trailing panel and a
## shoulder-bag strap. Bag included because a commuting passenger with a bag
## reads as a designed character rather than a mannequin.
func _torso(hip: Vector2, sh: Vector2, hip_half: float, sh_half: float,
		h: float) -> void:
	var dir: Vector2 = (sh - hip).normalized()
	var perp := Vector2(dir.y, -dir.x)
	var pts := PackedVector2Array([
		hip + perp * hip_half, sh + perp * sh_half,
		sh - perp * sh_half, hip - perp * hip_half])
	var edge := PackedVector2Array([
		hip + perp * (hip_half + h_ow(hip_half)),
		sh + perp * (sh_half + h_ow(sh_half)),
		sh - perp * (sh_half + h_ow(sh_half)),
		hip - perp * (hip_half + h_ow(hip_half))])
	draw_colored_polygon(edge, outline)
	draw_colored_polygon(pts, shirt)
	# Trailing-side shade for volume.
	var mid: Vector2 = hip.lerp(sh, 0.5)
	draw_colored_polygon(PackedVector2Array([
		hip + perp * hip_half, sh + perp * sh_half,
		mid + perp * sh_half * 0.30, mid - perp * hip_half * 0.30]),
		shirt_dark)
	# Shoulder highlight.
	draw_line(hip - perp * hip_half * 0.45, sh - perp * sh_half * 0.50,
		Color(1, 1, 1, 0.16), maxf(1.2, h * 0.016), true)
	# Collar: a shallow V at the neck.
	var neck_a: Vector2 = sh + dir * h * 0.012
	draw_colored_polygon(PackedVector2Array([
		neck_a + perp * sh_half * 0.52, neck_a - perp * sh_half * 0.52,
		neck_a + dir * h * 0.052]), shirt_dark.lightened(0.10))
	# Bag strap across the chest.
	var a: Vector2 = sh + perp * sh_half * 0.62 + dir * h * 0.010
	var b: Vector2 = hip - perp * hip_half * 0.30 - dir * h * 0.060
	draw_line(a, b, bag.darkened(0.18), maxf(1.6, h * 0.020), true)
	# The bag itself, hanging at the trailing hip.
	var bp: Vector2 = hip - perp * hip_half * 0.86 - dir * h * 0.020
	_rounded(bp + Vector2(-h * 0.010, h * 0.052), Vector2(h * 0.046, h * 0.058),
		h * 0.012, bag, 1.0)
	_rounded(bp + Vector2(-h * 0.010, h * 0.086), Vector2(h * 0.036, h * 0.014),
		h * 0.006, bag.darkened(0.22), 1.0)

func _rounded(centre: Vector2, half: Vector2, radius: float, col: Color,
		alpha: float) -> void:
	var c := Color(col.r, col.g, col.b, col.a * alpha)
	var o := Color(outline.r, outline.g, outline.b, outline.a * alpha)
	_blob(centre, half + Vector2.ONE * maxf(1.2, radius * 0.6), radius, o)
	_blob(centre, half, radius, c)

## Capsule-ish rounded rectangle built from four corner arcs.
func _blob(centre: Vector2, half: Vector2, radius: float, col: Color) -> void:
	var rr: float = minf(radius, minf(half.x, half.y))
	var pts := PackedVector2Array()
	var corners := [
		[Vector2(centre.x + half.x - rr, centre.y + half.y - rr), 0.0, PI * 0.5],
		[Vector2(centre.x - half.x + rr, centre.y + half.y - rr), PI * 0.5, PI],
		[Vector2(centre.x - half.x + rr, centre.y - half.y + rr), PI, PI * 1.5],
		[Vector2(centre.x + half.x - rr, centre.y - half.y + rr), PI * 1.5, TAU],
	]
	for c in corners:
		var ctr: Vector2 = c[0]
		for i in 7:
			var a: float = lerpf(float(c[1]), float(c[2]), float(i) / 6.0)
			pts.append(ctr + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(pts, col)

## Head: skull, designed hair mass, ear, brow, eye, nose, mouth, cheek.
## Sized so the features still read at the real on-screen size.
func _head(c: Vector2, h: float) -> void:
	var r: float = h * 0.066
	var ow: float = maxf(1.0, h * 0.008)
	# Neck first, so the jaw overlaps it.
	var neck := c + Vector2(-r * 0.06, r * 1.30)
	_limb(neck, c, r * 0.30, r * 0.36, skin_dark, 1.0)
	# Skull over a slightly larger silhouette.
	draw_circle(c, r + ow, outline)
	draw_circle(c, r, skin)
	# Jaw shading on the trailing side.
	draw_circle(c + Vector2(-r * 0.30, r * 0.16), r * 0.60, skin_dark)
	# Hair: a cap over the crown, a sideburn wedge and a front tuft. Drawn as
	# one mass so the silhouette reads as hair and not as a helmet.
	var hp := PackedVector2Array([
		c + Vector2(-r * 1.02, -r * 0.16),
		c + Vector2(-r * 0.86, -r * 0.74),
		c + Vector2(-r * 0.24, -r * 1.08),
		c + Vector2(r * 0.62, -r * 0.96),
		c + Vector2(r * 1.02, -r * 0.34),
		c + Vector2(r * 0.86, -r * 0.52),
		c + Vector2(r * 0.30, -r * 0.72),
		c + Vector2(-r * 0.36, -r * 0.58),
		c + Vector2(-r * 0.70, -r * 0.10),
	])
	draw_colored_polygon(hp, hair)
	# Sideburn.
	draw_colored_polygon(PackedVector2Array([
		c + Vector2(-r * 0.96, -r * 0.22),
		c + Vector2(-r * 0.52, -r * 0.30),
		c + Vector2(-r * 0.58, r * 0.30),
		c + Vector2(-r * 0.86, r * 0.16),
	]), hair)
	# Ear on the near side.
	draw_circle(c + Vector2(r * 0.30, r * 0.12), r * 0.20, skin_dark)
	# Brow.
	draw_line(c + Vector2(r * 0.04, -r * 0.30), c + Vector2(r * 0.52, -r * 0.26),
		hair, maxf(1.1, r * 0.15), true)
	# Eye: white, iris, catchlight. Facing forward (+X).
	var eye := c + Vector2(r * 0.34, -r * 0.06)
	draw_circle(eye, r * 0.20, Color(1, 1, 1, 0.96))
	draw_circle(eye + Vector2(r * 0.05, 0.0), r * 0.105, Color("22304A"))
	draw_circle(eye + Vector2(r * 0.10, -r * 0.05), r * 0.045, Color(1, 1, 1, 0.95))
	# Nose and mouth.
	draw_line(c + Vector2(r * 0.66, r * 0.02), c + Vector2(r * 0.74, r * 0.16),
		skin_dark, maxf(1.0, r * 0.12), true)
	draw_line(c + Vector2(r * 0.34, r * 0.40), c + Vector2(r * 0.66, r * 0.40),
		Color("8A4B44"), maxf(1.1, r * 0.13), true)
	# Cheek warmth.
	draw_circle(c + Vector2(r * 0.18, r * 0.24), r * 0.20, Color(1, 0.7, 0.6, 0.20))
