class_name LawPhysicsArt
extends Control

## The picture on a Select Laws destination sign.
##
## Three lightweight vector illustrations, one per law, drawn with the same
## `_draw()` primitives as the rest of the app: no raster, no licence, and
## crisp at every supported landscape size. The picture says which law an
## island teaches before its title is read:
##
##   first   a Newton's cradle, its outer ball lifted mid-swing (inertia)
##   second  a crate under a thick force arrow (F = ma)
##   third   two carts pushing apart with opposing arrows (action-reaction)
##
## Presentation only: nothing here reads or changes game state.

var kind: String = "first"
var dim: bool = false
var k: float = 1.0

const INK := Color("153D50")
const WOOD := Color("B07A45")
const WOOD_DARK := Color("7C4F2B")
const GOLD := Color("FFC857")
const GOLD_DARK := Color("D79A25")
const BLUE := Color("2F86C8")
const CORAL := Color("E9695A")
const CREAM := Color("FFF6E2")

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)

func _draw() -> void:
	var d: float = minf(size.x, size.y)
	if d < 12.0:
		return
	var c: Vector2 = size * 0.5
	var muted := Color(1.0, 1.0, 1.0, 0.45)
	if dim:
		muted = Color(0.78, 0.84, 0.83, 0.55)

	# A quiet recessed plate so the illustration reads as an inset picture on
	# the sign, not as loose shapes floating on the plaque.
	_plate(c, d)

	var u: float = d * 0.40
	var w: float = maxf(1.4, d * 0.022)
	match kind:
		"second":
			_crate(c, u, w, muted)
		"third":
			_reaction(c, u, w, muted)
		_:
			_cradle(c, u, w, muted)

func _plate(c: Vector2, d: float) -> void:
	var r := Rect2(c - Vector2(d * 0.46, d * 0.44), Vector2(d * 0.92, d * 0.88))
	var fill := Color(CREAM, 0.62 if not dim else 0.38)
	RefArt.fill_round(self, r, maxf(6.0, d * 0.14), fill)
	RefArt.stroke_round(self, r, maxf(6.0, d * 0.14),
		Color(GOLD, 0.55 if not dim else 0.25), maxf(1.0, d * 0.012))

## INERTIA - the classic desk toy, its left ball at the top of its swing while
## the four at rest stay put. Both halves of the definition in one picture.
func _cradle(c: Vector2, u: float, w: float, muted: Color) -> void:
	var frame := Color(WOOD_DARK, 0.95) if not dim else Color(WOOD_DARK, 0.70)
	var top: float = c.y - u * 0.86
	var base: float = c.y + u * 0.66
	var half: float = u * 0.92

	# Base and top rail of the frame.
	RefArt.fill_round(self, Rect2(c.x - half, base - u * 0.11, half * 2.0, u * 0.13),
		maxf(2.0, u * 0.05), Color(frame, 0.92))
	RefArt.fill_round(self, Rect2(c.x - half, top - u * 0.10, half * 2.0, u * 0.12),
		maxf(2.0, u * 0.05), frame)
	# Posts, slightly toed in like a real toy.
	for side in [-1.0, 1.0]:
		var a := Vector2(c.x + side * half, top)
		var b := Vector2(c.x + side * half * 0.90, base)
		draw_line(a, b, frame, maxf(2.0, w * 2.4), true)

	var balls: int = 5
	var span: float = half * 1.42
	var swing_angle: float = -0.66
	for i in balls:
		var t := float(i) / float(balls - 1)
		var anchor := Vector2(c.x - span * 0.5 + span * t, top + u * 0.02)
		var angle: float = 0.0
		if i == 0:
			angle = swing_angle
		elif i == balls - 1:
			angle = -swing_angle * 0.10
		var length: float = u * 1.02
		var ball := anchor + Vector2(sin(angle), cos(angle)) * length
		draw_line(anchor, ball, Color(INK, 0.55 if not dim else 0.35),
			maxf(1.0, w * 0.8), true)
		_steel(ball, u * (0.20 if i == 0 else 0.185), muted)

	# Motion arcs at the lifted end: the toy is in use, not a static diagram.
	if not dim:
		for i in 2:
			var arc_c := Vector2(c.x - half - u * 0.05, top + u * 0.05)
			draw_arc(arc_c, u * (0.42 + float(i) * 0.16),
				deg_to_rad(150.0), deg_to_rad(208.0), 18,
				Color(GOLD_DARK, 0.45 - float(i) * 0.14),
				maxf(1.2, w * 1.3), true)

func _steel(at: Vector2, r: float, _muted: Color) -> void:
	var body := Color("F3D48A") if not dim else Color("B9C4B9")
	var rim := Color(GOLD_DARK, 0.95) if not dim else Color("8A9A92")
	draw_circle(at + Vector2(0.0, r * 0.12), r, Color(0.10, 0.22, 0.26, 0.16))
	draw_circle(at, r, body)
	draw_arc(at, r * 0.96, 0.0, TAU, 24, rim, maxf(1.0, r * 0.20), true)
	draw_circle(at + Vector2(-r * 0.30, -r * 0.30), r * 0.26,
		Color(1.0, 1.0, 1.0, 0.62 if not dim else 0.22))

## FORCE & ACCELERATION - the same crate the app's second-law lab uses, under
## a force arrow longer than the crate is tall, with the speed lines behind it.
func _crate(c: Vector2, u: float, w: float, _muted: Color) -> void:
	var foot: float = c.y + u * 0.74
	draw_line(Vector2(c.x - u * 1.00, foot), Vector2(c.x + u * 0.92, foot),
		Color(INK, 0.28 if not dim else 0.16), maxf(1.2, w), true)

	var box := Rect2(c.x - u * 0.60, c.y - u * 0.42, u * 0.86, u * 0.86)
	var face := Color(WOOD, 1.0) if not dim else Color("A8A99A")
	var edge := Color(WOOD_DARK, 1.0) if not dim else Color("707D75")
	RefArt.fill_round(self, box, maxf(2.0, u * 0.05), face)
	# Plank seams + diagonal brace, so it reads as a crate rather than a square.
	for i in 3:
		var y: float = box.position.y + box.size.y * (0.22 + 0.28 * float(i))
		draw_line(Vector2(box.position.x + 2.0, y),
			Vector2(box.end.x - 2.0, y), Color(edge, 0.55),
			maxf(1.0, w * 0.8), true)
	draw_line(box.position + Vector2(2.0, 2.0), box.end - Vector2(2.0, 2.0),
		Color(edge, 0.50), maxf(1.0, w * 0.9), true)
	draw_rect(box, edge, false, maxf(1.6, w * 1.6))

	# Speed streaks on the side it came from.
	for i in 3:
		var y2: float = c.y - u * 0.30 + float(i) * u * 0.28
		var start: float = c.x - u * 1.02 - float(i) * u * 0.12
		draw_line(Vector2(start, y2), Vector2(start + u * 0.26, y2),
			Color(INK, 0.30 if not dim else 0.16), maxf(1.2, w * 1.2), true)

	# The force arrow, thicker and longer than the crate: the point of the law.
	var tail := Vector2(box.end.x + u * 0.04, c.y - u * 0.02)
	var tip := tail + Vector2(u * 0.64, 0.0)
	var force := Color(CORAL, 1.0) if not dim else Color("C2A19A")
	draw_line(tail, tip, force, maxf(2.0, u * 0.15), true)
	draw_colored_polygon(PackedVector2Array([
		tip + Vector2(u * 0.13, 0.0),
		tip + Vector2(-u * 0.10, -u * 0.13),
		tip + Vector2(-u * 0.10, u * 0.13),
	]), force)
	if not dim:
		draw_circle(tip + Vector2(u * 0.15, 0.0), u * 0.035, CORAL)

## ACTION & REACTION - two arrows of exactly equal length pointing away from a
## shared impact, above the two carts that produced it.
func _reaction(c: Vector2, u: float, w: float, _muted: Color) -> void:
	var mid_y: float = c.y - u * 0.20
	var left_c := Color(BLUE, 1.0) if not dim else Color("8FA8AF")
	var right_c := Color(CORAL, 1.0) if not dim else Color("C2A19A")

	for side in [-1.0, 1.0]:
		var col: Color = left_c if side < 0.0 else right_c
		var tail := Vector2(c.x + side * u * 0.08, mid_y)
		var tip := Vector2(c.x + side * u * 0.86, mid_y)
		draw_line(tail, tip, col, maxf(2.0, u * 0.14), true)
		draw_colored_polygon(PackedVector2Array([
			tip + Vector2(side * u * 0.14, 0.0),
			tip + Vector2(-side * u * 0.09, -u * 0.13),
			tip + Vector2(-side * u * 0.09, u * 0.13),
		]), col)

	# The contact burst in the middle: equal and opposite, meeting.
	var burst := Color(GOLD, 1.0) if not dim else Color("C9C39A")
	draw_circle(Vector2(c.x, mid_y), u * 0.10, burst)
	for i in 8:
		var a: float = TAU * float(i) / 8.0 + 0.2
		var p0: Vector2 = Vector2(c.x, mid_y) + Vector2(cos(a), sin(a)) * u * 0.13
		var p1: Vector2 = Vector2(c.x, mid_y) + Vector2(cos(a), sin(a)) * u * 0.27
		draw_line(p0, p1, Color(burst, 0.85), maxf(1.2, w), true)

	# Two little carts, each with its own outward arrow.
	for side in [-1.0, 1.0]:
		var base := Vector2(c.x + side * u * 0.54, c.y + u * 0.46)
		var body := Rect2(base - Vector2(u * 0.24, u * 0.28), Vector2(u * 0.48, u * 0.24))
		var col: Color = left_c if side < 0.0 else right_c
		RefArt.fill_round(self, body, maxf(2.0, u * 0.05), Color(col, 0.30))
		draw_rect(body, col, false, maxf(1.4, w * 1.3))
		for wheel in [-1.0, 1.0]:
			draw_circle(Vector2(base.x + wheel * u * 0.16, base.y - u * 0.02),
				u * 0.075, Color(INK, 0.75 if not dim else 0.45))
		var dir: float = side
		var a0 := Vector2(base.x + dir * u * 0.26, base.y - u * 0.30)
		var a1 := Vector2(base.x + dir * u * 0.44, base.y - u * 0.30)
		draw_line(a0, a1, col, maxf(1.2, w * 1.2), true)
		draw_colored_polygon(PackedVector2Array([
			a1 + Vector2(dir * u * 0.07, 0.0),
			a1 + Vector2(-dir * u * 0.05, -u * 0.06),
			a1 + Vector2(-dir * u * 0.05, u * 0.06),
		]), col)
