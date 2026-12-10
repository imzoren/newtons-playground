extends Control

## Shared bus cutaway interior.
##
## One implementation, used by BOTH the First Law Discussion scene
## (`discussion_diagram.gd`) and the First Law simulation's drawer
## (`inertia_drawer.gd`), because the brief is that the learner meets the same
## world in "see the concept" and in "experiment with the concept". When the two
## screens each drew their own interior they drifted, and the passenger looked
## like a sticker pasted onto one of them.
##
## The window band becomes a cutaway the passenger can stand inside: a lit cabin
## void, a floor for the shoes to contact, an overhead grab rail for the hand,
## grab poles, seat backs and a doorway. Drawn as its own node so it can sit
## ABOVE the vehicle artwork and BELOW the passenger - below the bus it is hidden
## by the bodywork, below the passenger it paints over their shoes.
##
## ## Geometry contract
##
## `geom` describes the bus, and the THREE HEIGHTS ARE RELATIVE TO THE BUS
## CONTROL'S OWN TOP EDGE - they include the body's top (`by`) but NOT the bus's
## position on the stage. This node adds `bus_x` / `bus_y` itself.
##
## That distinction is not academic: when this cabin was first shared with the
## First Law lab, the lab passed heights that had already had `bus_y` folded in,
## so the cabin added it a second time and drew the whole interior roughly a bus
## height below the road, where it was invisible. `heights()` below is the only
## sanctioned way to build them, and it takes a `body_top` in the same relative
## space.

## The bus box and heights, in stage pixels. Empty until the caller sets it.
var geom: Dictionary = {}
## How far the passenger has slid forward, 0..1. Used only to keep the seats from
## being placed where the passenger travels.
var slide: float = 0.0

func _draw() -> void:
	if geom.is_empty():
		return
	var ox: float = float(geom["bus_x"])
	var oy: float = float(geom["bus_y"])
	var bx: float = ox + float(geom["bx"])
	var bw: float = float(geom["body_w"])
	var gy: float = oy + float(geom["glass_y"])
	var fy: float = oy + float(geom["floor_y"])
	var ry: float = oy + float(geom["rail_y"])
	var r: float = bw * 0.018
	var gap: float = fy - gy
	var ix: float = bx + bw * 0.050
	var iw: float = bw * 0.90
	# A LIT interior, not a hole. The first version painted the opening in a
	# near-black navy, and against the yellow body that read as a dark slab
	# stacked between two orange bands - the bus looked like three separate
	# pieces rather than one vehicle with windows. A mid slate with a lift toward
	# the floor reads as the inside of a lit bus seen through glass.
	_rounded(Rect2(ix, gy, iw, gap), r, Color("46536E"))
	for i in 6:
		var t: float = float(i) / 5.0
		draw_rect(Rect2(ix, fy - gap * (t + 1.0) / 6.0, iw, gap / 6.0 + 1.0),
			Color(1, 1, 1, 0.020 + 0.030 * t))
	# Ceiling light.
	_rounded(Rect2(ix + bw * 0.008, gy + gap * 0.030, iw - bw * 0.016, gap * 0.055),
		bw * 0.005, Color("9AA8C0"))
	# Seat backs, kept low-contrast so they read as furniture in the distance
	# rather than as blocks floating in the opening.
	for sx in [0.185, 0.725, 0.855]:
		_rounded(Rect2(ix + iw * sx - bw * 0.048, fy - gap * 0.52,
			bw * 0.096, gap * 0.52), r * 0.5, Color("3E4A63"))
	# Grab rail and poles.
	draw_line(Vector2(ix + iw * 0.03, ry), Vector2(ix + iw * 0.97, ry),
		Color("AEB9CC"), maxf(1.6, bw * 0.008), true)
	for fx in [0.045, 0.955]:
		draw_line(Vector2(ix + iw * fx, ry), Vector2(ix + iw * fx, fy),
			Color("AEB9CC"), maxf(1.4, bw * 0.007), true)
	# Floor slab and its lit front edge.
	_rounded(Rect2(ix, fy - bw * 0.011, iw, bw * 0.018), r * 0.5, Color("5A6679"))
	draw_rect(Rect2(ix, fy - bw * 0.011, iw, bw * 0.004), Color("93A1B5"))
	# Doorway pillar on the trailing side.
	_rounded(Rect2(ix + iw * 0.012, gy + gap * 0.20, iw * 0.052, gap * 0.80),
		r * 0.5, Color("3A455C"))

	# --- glazing -------------------------------------------------------
	# The single most important element. Drawn OVER the interior so the opening
	# reads as a WINDOW of the bus rather than a cut in it: a cool wash, one
	# diagonal reflection, and a frame around the edge. This is what visually
	# re-attaches the dark area to the yellow body.
	var glass := PackedVector2Array()
	for c in [[Vector2(ix + bw * 0.006, gy + bw * 0.006), PI, PI * 1.5],
			[Vector2(ix + iw - bw * 0.006, gy + bw * 0.006), PI * 1.5, TAU],
			[Vector2(ix + iw - bw * 0.006, fy - bw * 0.006), 0.0, PI * 0.5],
			[Vector2(ix + bw * 0.006, fy - bw * 0.006), PI * 0.5, PI]]:
		var ctr: Vector2 = c[0]
		for i in 7:
			var a: float = lerpf(float(c[1]), float(c[2]), float(i) / 6.0)
			glass.append(ctr + Vector2(cos(a), sin(a)) * r)
	draw_colored_polygon(glass, Color(0.62, 0.78, 0.92, 0.34))
	# Reflection streaks.
	draw_line(Vector2(ix + iw * 0.10, gy + gap * 0.22),
		Vector2(ix + iw * 0.52, gy + gap * 0.06),
		Color(1, 1, 1, 0.22), maxf(1.5, bw * 0.012), true)
	draw_line(Vector2(ix + iw * 0.16, gy + gap * 0.62),
		Vector2(ix + iw * 0.34, gy + gap * 0.54),
		Color(1, 1, 1, 0.13), maxf(1.0, bw * 0.008), true)
	# Window frame, just inside the opening: the line that says "this panel is
	# part of the bus".
	_rounded_outline(Rect2(ix, gy, iw, gap), r, Color(1, 1, 1, 0.30),
		maxf(1.0, bw * 0.005))

## Rounded-rectangle OUTLINE. `draw_polyline` cannot round corners, so this
## walks the same corner arcs as `_rounded` and closes the loop.
func _rounded_outline(r2: Rect2, radius: float, col: Color, w: float) -> void:
	var rr: float = minf(radius, minf(r2.size.x, r2.size.y) * 0.5)
	var pts := PackedVector2Array()
	for c in [[Vector2(r2.end.x - rr, r2.position.y + rr), PI, PI * 1.5],
			[Vector2(r2.end.x - rr, r2.end.y - rr), 0.0, PI * 0.5],
			[Vector2(r2.position.x + rr, r2.end.y - rr), PI * 0.5, PI],
			[Vector2(r2.position.x + rr, r2.position.y + rr), PI * 1.5, TAU]]:
		var ctr: Vector2 = c[0]
		for i in 7:
			var a: float = lerpf(float(c[1]), float(c[2]), float(i) / 6.0)
			pts.append(ctr + Vector2(cos(a), sin(a)) * rr)
	pts.append(pts[0])
	draw_polyline(pts, col, w, true)

func _rounded(r2: Rect2, radius: float, col: Color) -> void:
	var rr: float = minf(radius, minf(r2.size.x, r2.size.y) * 0.5)
	var pts := PackedVector2Array()
	var corners := [
		[Vector2(r2.end.x - rr, r2.position.y + rr), PI, PI * 1.5],
		[Vector2(r2.end.x - rr, r2.end.y - rr), 0.0, PI * 0.5],
		[Vector2(r2.position.x + rr, r2.end.y - rr), PI * 0.5, PI],
		[Vector2(r2.position.x + rr, r2.position.y + rr), PI * 1.5, TAU],
	]
	for c in corners:
		var ctr: Vector2 = c[0]
		for i in 7:
			var a: float = lerpf(float(c[1]), float(c[2]), float(i) / 6.0)
			pts.append(ctr + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(pts, col)

## The three heights the cabin and the passenger share, as a `geom` dictionary.
##
## Static and shared so the interior, the grab rail and the passenger's feet can
## never be built from three different sets of numbers.
##
## Interior height over body height works out at 0.61, close to a real bus, and
## the rail lands at about 1.42 m - within reach of a 1.66 m passenger's
## shoulder.
static func heights(body_h: float, body_top: float) -> Dictionary:
	return {
		"glass_y": body_top + body_h * 0.255,
		"floor_y": body_top + body_h * 0.865,
		"rail_y": body_top + body_h * 0.400,
	}
