class_name RefArt
extends RefCounted

## Native drawing primitives for the illustrations in the approved specification.
##
## `index.html` draws its pictures as inline SVG - the four choice-card panels,
## the crate on the ground, the ruler under it, the two race cars, the finish
## post, the spring between the third-law carts. SVG is not available to a native
## Godot UI, and a WebView is explicitly out of scope, so each of those shapes is
## reproduced here as vector drawing code with the SAME geometry and the SAME
## fill colours.
##
## That is why this file exists rather than a folder of PNGs: every shape stays
## resolution-independent at every supported landscape size, recolours from
## `ThemeFactory`, and costs nothing in the APK. The alternative - rasterising the
## reference art once and scaling it - is what produced blurry icons in the
## earlier build.

# --------------------------------------------------------------------- helpers

## A rounded-rectangle path, as a closed polygon.
static func round_rect(rect: Rect2, radius: float, steps: int = 5) -> PackedVector2Array:
	var r: float = minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	var pts := PackedVector2Array()
	if r <= 0.0:
		pts.append(rect.position)
		pts.append(rect.position + Vector2(rect.size.x, 0))
		pts.append(rect.end)
		pts.append(rect.position + Vector2(0, rect.size.y))
		return pts
	var corners := [
		[rect.position + Vector2(r, r), PI, PI * 1.5],
		[rect.position + Vector2(rect.size.x - r, r), PI * 1.5, TAU],
		[rect.position + Vector2(rect.size.x - r, rect.size.y - r), 0.0, PI * 0.5],
		[rect.position + Vector2(r, rect.size.y - r), PI * 0.5, PI],
	]
	for c in corners:
		var centre: Vector2 = c[0]
		var a0: float = c[1]
		var a1: float = c[2]
		for i in range(steps + 1):
			var a: float = lerpf(a0, a1, float(i) / float(steps))
			pts.append(centre + Vector2(cos(a), sin(a)) * r)
	return pts

static func fill_round(ci: CanvasItem, rect: Rect2, radius: float, col: Color) -> void:
	ci.draw_colored_polygon(round_rect(rect, radius), col)

static func stroke_round(ci: CanvasItem, rect: Rect2, radius: float, col: Color,
		width: float = 2.0) -> void:
	var pts := round_rect(rect, radius)
	var closed := pts.duplicate()
	closed.append(pts[0])
	ci.draw_polyline(closed, col, width, true)

## Ellipse polygon, used for wheels, medallions and nail heads.
static func ellipse(centre: Vector2, half_w: float, half_h: float,
		steps: int = 20) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in steps:
		var a: float = TAU * float(i) / float(steps)
		pts.append(centre + Vector2(cos(a) * half_w, sin(a) * half_h))
	return pts

static func fill_ellipse(ci: CanvasItem, centre: Vector2, half_w: float,
		half_h: float, col: Color) -> void:
	ci.draw_colored_polygon(ellipse(centre, half_w, half_h), col)

## Filled circle, centred.
static func dot(ci: CanvasItem, centre: Vector2, radius: float, col: Color) -> void:
	fill_ellipse(ci, centre, radius, radius, col)

## Text centred inside `rect`, shrinking to fit rather than clipping.
##
## The reference's illustrations carry very small labels (`.law b sup`, `.crate`
## at 11px, `.lane span` at 9px). At 800x480 those can no longer fit at the
## reference size, so a label shrinks to its box instead of being cut in half.
static func label_in(ci: CanvasItem, rect: Rect2, text: String, size: int,
		col: Color, weight: StringName = &"extrabold") -> void:
	if text.is_empty():
		return
	var f := ThemeFactory.font(weight)
	var fs: int = size
	var w: float = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if w > rect.size.x - 2.0:
		fs = maxi(7, int(fs * (rect.size.x - 2.0) / maxf(w, 1.0)))
		w = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var asc: float = f.get_ascent(fs)
	var desc: float = f.get_descent(fs)
	var y: float = rect.position.y + (rect.size.y + asc - desc) * 0.5
	ci.draw_string(f, Vector2(rect.position.x + (rect.size.x - w) * 0.5, y), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)

## A block arrow from `from` along `dir`, used for every force and velocity
## marker in the labs and the reference's "car + force arrow" choice panel.
static func arrow(ci: CanvasItem, from: Vector2, dir: Vector2, length: float,
		width: float, col: Color) -> void:
	if length <= 0.0:
		return
	var d: Vector2 = dir.normalized()
	var tip: Vector2 = from + d * length
	var head: float = maxf(width * 2.4, length * 0.28)
	var back: Vector2 = tip - d * head
	var n := Vector2(-d.y, d.x)
	ci.draw_line(from, back, col, width, true)
	ci.draw_colored_polygon(PackedVector2Array([
		tip, back + n * head * 0.52, back - n * head * 0.52]), col)

# ------------------------------------------------------------ choice panels
## The four illustrated panels on the Choices screen.
##
## `index.html` gives each one a 96x96 SVG on a white rounded plate. These
## reproduce the same four pictures: an open book under a magnifier, a teacher
## pointing at F = ma on a board, a car on a road with a force arrow and a play
## triangle, and a checklist beside a medal.
static func choice_panel(ci: CanvasItem, rect: Rect2, kind: String) -> void:
	var u: float = minf(rect.size.x, rect.size.y) / 96.0
	# The reference plate: white, 14px radius on a 96 box.
	fill_round(ci, rect, 14.0 * u, Color(1, 1, 1, 1))
	match kind:
		"recall": _art_recall(ci, rect, u)
		"integrate": _art_integrate(ci, rect, u)
		"synthesize": _art_synthesize(ci, rect, u)
		"challenge": _art_challenge(ci, rect, u)
		_: _art_execute(ci, rect, u)

## OPEN BOOK UNDER A MAGNIFIER - "recall the vocabulary".
static func _art_recall(ci: CanvasItem, rect: Rect2, u: float) -> void:
	var cx: float = rect.position.x + rect.size.x * 0.5
	var by: float = rect.position.y + rect.size.y * 0.70
	var half: float = 26.0 * u
	var page := ThemeFactory.COLORS["blue_50"]
	var page2 := ThemeFactory.COLORS["pale_600"]
	# Spine, then the two leaves as mirrored quads so the fold is visible.
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(cx - half, by), Vector2(cx, by - 15.0 * u),
		Vector2(cx + half, by), Vector2(cx, by + 4.0 * u)]), page2)
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(cx - half, by), Vector2(cx, by + 4.0 * u),
		Vector2(cx, by - 11.0 * u), Vector2(cx - half, by - 16.0 * u)]), page)
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(cx + half, by), Vector2(cx, by + 4.0 * u),
		Vector2(cx, by - 11.0 * u), Vector2(cx + half, by - 16.0 * u)]), page)
	ci.draw_line(Vector2(cx, by + 4.0 * u), Vector2(cx, by - 12.0 * u),
		ThemeFactory.COLORS["blue_300"], 2.0 * u, true)
	# Ruled lines on both leaves.
	for i in 3:
		var ly: float = by - (4.0 + float(i) * 4.0) * u
		ci.draw_line(Vector2(cx - half + 4.0 * u, ly), Vector2(cx - 5.0 * u, ly),
			ThemeFactory.COLORS["blue_200"], 1.6 * u)
		ci.draw_line(Vector2(cx + 5.0 * u, ly), Vector2(cx + half - 4.0 * u, ly),
			ThemeFactory.COLORS["blue_200"], 1.6 * u)
	# Magnifier over the left leaf.
	var mc := Vector2(cx - 13.0 * u, by - 21.0 * u)
	var mr: float = 11.0 * u
	fill_ellipse(ci, mc, mr, mr, Color(0.78, 0.90, 0.98, 0.85))
	ci.draw_arc(mc, mr, 0.0, TAU, 22, ThemeFactory.COLORS["blue_600"], 2.6 * u, true)
	ci.draw_line(mc + Vector2(mr * 0.7, mr * 0.7), mc + Vector2(mr * 1.7, mr * 1.7),
		ThemeFactory.COLORS["blue_600"], 3.0 * u, true)

## TEACHER AT A BOARD SHOWING F = m a - "integrate the knowledge".
static func _art_integrate(ci: CanvasItem, rect: Rect2, u: float) -> void:
	# Board.
	var b := Rect2(rect.position + Vector2(8.0 * u, 8.0 * u),
		Vector2(80.0 * u, 46.0 * u))
	fill_round(ci, b, 4.0 * u, ThemeFactory.COLORS["green_100"])
	stroke_round(ci, b, 4.0 * u, ThemeFactory.COLORS["green_700"], 2.4 * u)
	# The equation, drawn as a label so it is legible at every size.
	label_in(ci, Rect2(b.position + Vector2(4.0 * u, 6.0 * u),
		Vector2(b.size.x - 8.0 * u, 18.0 * u)), "F = m a", 14,
		ThemeFactory.COLORS["ink"], &"black")
	ci.draw_line(b.position + Vector2(16.0 * u, 32.0 * u),
		b.position + Vector2(72.0 * u, 32.0 * u),
		ThemeFactory.COLORS["green_700"], 2.0 * u, true)
	# Teacher: head, body, arm reaching to the board, stand.
	var fx: float = rect.position.x + 30.0 * u
	var fy: float = rect.position.y + 66.0 * u
	dot(ci, Vector2(fx, fy), 8.0 * u, ThemeFactory.COLORS["figure_blue"])
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(fx - 7.0 * u, fy + 6.0 * u), Vector2(fx + 7.0 * u, fy + 6.0 * u),
		Vector2(fx + 9.0 * u, fy + 26.0 * u), Vector2(fx - 9.0 * u, fy + 26.0 * u)]),
		ThemeFactory.COLORS["blue_600"])
	ci.draw_line(Vector2(fx + 5.0 * u, fy + 10.0 * u), Vector2(fx + 17.0 * u, fy + 2.0 * u),
		ThemeFactory.COLORS["figure_blue"], 3.4 * u, true)
	ci.draw_line(Vector2(fx - 4.0 * u, fy + 26.0 * u), Vector2(fx - 4.0 * u, fy + 30.0 * u),
		ThemeFactory.COLORS["charcoal_700"], 3.0 * u, true)
	ci.draw_line(Vector2(fx + 4.0 * u, fy + 26.0 * u), Vector2(fx + 4.0 * u, fy + 30.0 * u),
		ThemeFactory.COLORS["charcoal_700"], 3.0 * u, true)

## CAR ON A ROAD, FORCE ARROW AND PLAY TRIANGLE - "synthesise the ideas".
static func _art_synthesize(ci: CanvasItem, rect: Rect2, u: float) -> void:
	var road_y: float = rect.position.y + 70.0 * u
	ci.draw_rect(Rect2(rect.position.x, road_y, rect.size.x, rect.size.y - (road_y - rect.position.y)),
		ThemeFactory.COLORS["road_500"])
	ci.draw_line(Vector2(rect.position.x, road_y), Vector2(rect.end.x, road_y),
		ThemeFactory.COLORS["road_600"], 3.0 * u, true)
	var dash_w: float = 9.0 * u
	var x: float = rect.position.x + 4.0 * u
	while x < rect.end.x:
		ci.draw_line(Vector2(x, road_y + 14.0 * u), Vector2(x + dash_w * 0.55, road_y + 14.0 * u),
			Color(0.96, 0.96, 0.96), 2.4 * u)
		x += dash_w
	car(ci, Rect2(rect.position + Vector2(26.0 * u, 44.0 * u), Vector2(44.0 * u, 22.0 * u)),
		ThemeFactory.COLORS["car_red"])
	# Force arrow above the car, and the play triangle beside it.
	arrow(ci, rect.position + Vector2(26.0 * u, 24.0 * u), Vector2.RIGHT,
		40.0 * u, 3.4 * u, ThemeFactory.COLORS["coral_600"])
	var pc := Vector2(rect.position.x + 76.0 * u, rect.position.y + 26.0 * u)
	dot(ci, pc, 14.0 * u, ThemeFactory.COLORS["blue_600"])
	ci.draw_colored_polygon(PackedVector2Array([
		pc + Vector2(-5.0 * u, -7.0 * u), pc + Vector2(7.0 * u, 0.0),
		pc + Vector2(-5.0 * u, 7.0 * u)]), Color(1, 1, 1, 1))

## CHECKLIST BESIDE A MEDAL - "execute the skills".
static func _art_execute(ci: CanvasItem, rect: Rect2, u: float) -> void:
	var sheet := Rect2(rect.position + Vector2(10.0 * u, 12.0 * u),
		Vector2(44.0 * u, 62.0 * u))
	fill_round(ci, sheet, 3.0 * u, ThemeFactory.COLORS["blue_50"])
	stroke_round(ci, sheet, 3.0 * u, ThemeFactory.COLORS["blue_300"], 2.0 * u)
	var tick := ThemeFactory.COLORS["green_600"]
	var line := ThemeFactory.COLORS["blue_200"]
	for i in 3:
		var y: float = sheet.position.y + (16.0 + float(i) * 17.0) * u
		var bx := Vector2(sheet.position.x + 6.0 * u, y)
		stroke_round(ci, Rect2(bx, Vector2(8.0 * u, 8.0 * u)), 1.5 * u, tick, 1.8 * u)
		ci.draw_line(bx + Vector2(1.6 * u, 4.2 * u), bx + Vector2(3.4 * u, 6.4 * u),
			tick, 2.0 * u, true)
		ci.draw_line(bx + Vector2(3.4 * u, 6.4 * u), bx + Vector2(6.8 * u, 1.8 * u),
			tick, 2.0 * u, true)
		ci.draw_line(Vector2(sheet.position.x + 18.0 * u, y + 4.0 * u),
			Vector2(sheet.end.x - 5.0 * u, y + 4.0 * u), line, 2.0 * u, true)
	# Medal over the sheet's corner: disc, ring, star.
	var mc := Vector2(rect.position.x + 62.0 * u, rect.position.y + 60.0 * u)
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(mc.x - 9.0 * u, mc.y - 20.0 * u), Vector2(mc.x - 1.0 * u, mc.y - 20.0 * u),
		Vector2(mc.x - 3.0 * u, mc.y - 6.0 * u),
		Vector2(mc.x - 13.0 * u, mc.y + 2.0 * u)]),
		ThemeFactory.COLORS["coral_500"])
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(mc.x + 1.0 * u, mc.y - 20.0 * u), Vector2(mc.x + 9.0 * u, mc.y - 20.0 * u),
		Vector2(mc.x + 13.0 * u, mc.y + 2.0 * u),
		Vector2(mc.x + 3.0 * u, mc.y - 6.0 * u)]),
		ThemeFactory.COLORS["coral_400"])
	dot(ci, mc, 16.0 * u, ThemeFactory.COLORS["orange_600"])
	dot(ci, mc, 13.0 * u, ThemeFactory.COLORS["badge_disc"])
	star(ci, mc, 8.0 * u, Color(1, 1, 1, 1))

## TROPHY ON A BLUE FIELD - "challenge your knowledge".
static func _art_challenge(ci: CanvasItem, rect: Rect2, u: float) -> void:
	# Backdrop pips (sparkle dots).
	var bg := ThemeFactory.COLORS["blue_600"]
	var gold := ThemeFactory.COLORS["badge_disc"]
	dot(ci, Vector2(rect.position.x + 20.0 * u, rect.position.y + 20.0 * u), 4.2 * u, Color(ThemeFactory.COLORS["blue_400"], 0.7))
	dot(ci, Vector2(rect.position.x + 74.0 * u, rect.position.y + 18.0 * u), 3.4 * u, Color(ThemeFactory.COLORS["blue_400"], 0.6))
	# Cup body.
	var cup := Rect2(rect.position + Vector2(30.0 * u, 24.0 * u), Vector2(36.0 * u, 30.0 * u))
	fill_round(ci, cup, 8.0 * u, gold)
	# Handles.
	var hr := Rect2(rect.position + Vector2(14.0 * u, 26.0 * u), Vector2(16.0 * u, 18.0 * u))
	fill_round(ci, hr, 8.0 * u, Color(ThemeFactory.COLORS["badge_disc"], 0.9))
	stroke_round(ci, hr, 8.0 * u, ThemeFactory.COLORS["orange_600"], 3.0 * u)
	var hr2 := Rect2(rect.position + Vector2(66.0 * u, 26.0 * u), Vector2(16.0 * u, 18.0 * u))
	fill_round(ci, hr2, 8.0 * u, Color(ThemeFactory.COLORS["badge_disc"], 0.9))
	stroke_round(ci, hr2, 8.0 * u, ThemeFactory.COLORS["orange_600"], 3.0 * u)
	# Stem and base.
	var stem := Rect2(rect.position + Vector2(42.0 * u, 54.0 * u), Vector2(12.0 * u, 10.0 * u))
	fill_round(ci, stem, 3.0 * u, ThemeFactory.COLORS["orange_700"])
	var base := Rect2(rect.position + Vector2(28.0 * u, 62.0 * u), Vector2(40.0 * u, 10.0 * u))
	fill_round(ci, base, 5.0 * u, bg)
	# Star on the cup.
	star(ci, rect.position + Vector2(48.0 * u, 38.0 * u), 7.5 * u, Color(1, 1, 1, 1))

## Five-pointed star, used by badge discs and the results medallion.
static func star(ci: CanvasItem, centre: Vector2, radius: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in 10:
		var a: float = -PI * 0.5 + TAU * float(i) / 10.0
		var r: float = radius if i % 2 == 0 else radius * 0.44
		pts.append(centre + Vector2(cos(a), sin(a)) * r)
	ci.draw_colored_polygon(pts, col)

# ---------------------------------------------------------------- lab props

## The reference crate: brown block, dark 3px edge, mass stamped on the front.
static func crate(ci: CanvasItem, rect: Rect2, mass_text: String) -> void:
	fill_round(ci, rect, 0.0, ThemeFactory.COLORS["crate_brown"])
	stroke_round(ci, rect, 0.0, ThemeFactory.COLORS["crate_edge"], 3.0)
	label_in(ci, rect, mass_text, 11, Color(1, 1, 1, 1), &"black")

## The reference ruler: evenly spaced numbered ticks along a thin band.
static func ruler(ci: CanvasItem, rect: Rect2, marks: int = 5) -> void:
	ci.draw_rect(rect, Color(ThemeFactory.COLORS["ground_tan"], 0.55))
	var f := ThemeFactory.font(&"bold")
	var fs: int = 9
	for i in marks:
		var t: float = float(i) / float(maxi(1, marks - 1))
		var x: float = rect.position.x + t * rect.size.x
		ci.draw_line(Vector2(x, rect.position.y), Vector2(x, rect.end.y),
			ThemeFactory.COLORS["ruler_ink"], 1.0, true)
		var txt: String = str(i * 2)
		var w: float = f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		ci.draw_string(f, Vector2(x - w * 0.5, rect.end.y - 1.0), txt,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["ruler_ink"])

## A Second Law race lane: grey tarmac with darker kerbs top and bottom.
static func lane(ci: CanvasItem, rect: Rect2, caption: String, unit: float = 1.0) -> void:
	ci.draw_rect(rect, ThemeFactory.COLORS["lane_grey"])
	var edge: float = 3.0 * unit
	ci.draw_rect(Rect2(rect.position, Vector2(rect.size.x, edge)),
		ThemeFactory.COLORS["lane_edge"])
	ci.draw_rect(Rect2(rect.position + Vector2(0, rect.size.y - edge),
		Vector2(rect.size.x, edge)), ThemeFactory.COLORS["lane_edge"])
	if not caption.is_empty():
		label_in(ci, Rect2(rect.position + Vector2(4.0 * unit, 2.0 * unit),
			Vector2(70.0 * unit, 12.0 * unit)), caption, 9,
			Color(1, 1, 1, 1), &"bold")

## The chequered finish post at the end of a Second Law lane.
static func finish(ci: CanvasItem, rect: Rect2) -> void:
	var cell: float = rect.size.y / 6.0
	var rows: int = 6
	var cols: int = 1
	for r in rows:
		for c in cols:
			var on: bool = (r + c) % 2 == 0
			ci.draw_rect(Rect2(rect.position + Vector2(0.0, float(r) * cell),
				Vector2(rect.size.x, cell)),
				Color(1, 1, 1, 1) if on else Color(0.13, 0.13, 0.13, 1))

## The reference car: red shell, blue glazing, two wheels.
##
## Used by the Second Law's two lanes and by the Third Law's carts' sibling art,
## so both labs share one vehicle shape.
static func car(ci: CanvasItem, rect: Rect2, body: Color) -> void:
	var r: Vector2 = rect.size
	var wheel_r: float = r.y * 0.30
	# Shell.
	var shell := PackedVector2Array()
	var steps: Array = [
		[0.03, 0.68], [0.06, 0.36], [0.16, 0.22], [0.34, 0.18],
		[0.56, 0.18], [0.72, 0.26], [0.86, 0.40], [0.97, 0.60],
		[0.97, 0.86], [0.86, 0.92], [0.14, 0.92], [0.03, 0.84],
	]
	for p in steps:
		shell.append(rect.position + Vector2(float(p[0]) * r.x, float(p[1]) * r.y))
	ci.draw_colored_polygon(shell, body)
	# Glazing.
	var glass := PackedVector2Array()
	for p in [[0.20, 0.30], [0.53, 0.28], [0.70, 0.50], [0.16, 0.52]]:
		glass.append(rect.position + Vector2(float(p[0]) * r.x, float(p[1]) * r.y))
	ci.draw_colored_polygon(glass, ThemeFactory.COLORS["bus_window"])
	# Wheels.
	dot(ci, rect.position + Vector2(r.x * 0.24, r.y * 0.88), wheel_r,
		ThemeFactory.COLORS["charcoal_800"])
	dot(ci, rect.position + Vector2(r.x * 0.24, r.y * 0.88), wheel_r * 0.42,
		ThemeFactory.COLORS["blue_100"])
	dot(ci, rect.position + Vector2(r.x * 0.76, r.y * 0.88), wheel_r,
		ThemeFactory.COLORS["charcoal_800"])
	dot(ci, rect.position + Vector2(r.x * 0.76, r.y * 0.88), wheel_r * 0.42,
		ThemeFactory.COLORS["blue_100"])

## A coiled spring between two rectangles - the Third Law lab's release device.
static func spring(ci: CanvasItem, from_x: float, to_x: float, centre_y: float,
		amplitude: float, thickness: float = 3.0,
		col: Color = ThemeFactory.COLORS["charcoal_800"]) -> void:
	if to_x - from_x < 6.0:
		return
	var coils: int = maxi(4, int((to_x - from_x) / 9.0))
	var pts := PackedVector2Array()
	pts.append(Vector2(from_x, centre_y))
	for i in range(coils + 1):
		var t: float = float(i) / float(coils)
		var x: float = lerpf(from_x, to_x, t)
		var y: float = centre_y + (amplitude if i % 2 == 1 else -amplitude)
		pts.append(Vector2(x, y))
	pts.append(Vector2(to_x, centre_y))
	ci.draw_polyline(pts, col, thickness, true)

# --------------------------------------------------------------- backgrounds

## Vertical two-stop gradient fill, used by the Concept of the Day screen and
## every splash-style field.
##
## `index.html` writes these as `linear-gradient(160deg, ...)`. At a landscape
## aspect a 160-degree ramp is within twenty degrees of vertical, so it is drawn
## as plain bands: shearing each band would leave the corners uncovered at the
## extremes, and a hard diagonal edge there is far more visible than the tilt it
## was meant to reproduce. A per-band fill also costs no VRAM and stays smooth at
## every supported size.
class GradientBody extends Control:
	var top_color: Color = ThemeFactory.COLORS["navy_deep"]
	var bottom_color: Color = Color("0C1D36")

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x <= 0.0 or size.y <= 0.0:
			return
		var bands: int = maxi(16, int(size.y))
		for i in bands:
			var col: Color = top_color.lerp(bottom_color, float(i) / float(bands - 1))
			var y0: float = size.y * float(i) / float(bands)
			var y1: float = size.y * float(i + 1) / float(bands) + 1.0
			draw_rect(Rect2(0.0, y0, size.x, y1 - y0), col)

## The reference's 22px graph-paper grid, at the reference's own colour.
class GridBody extends Control:
	var cell: float = 22.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x <= 0.0 or size.y <= 0.0:
			return
		draw_rect(Rect2(Vector2.ZERO, size), ThemeFactory.COLORS["pale_500"])
		var col: Color = ThemeFactory.COLORS["grid_line"]
		var x: float = 0.0
		while x <= size.x:
			draw_line(Vector2(x, 0.0), Vector2(x, size.y), col, 1.0)
			x += cell
		var y: float = 0.0
		while y <= size.y:
			draw_line(Vector2(0.0, y), Vector2(size.x, y), col, 1.0)
			y += cell