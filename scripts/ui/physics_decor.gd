class_name PhysicsDecor
extends Control

## The physics environment that every screen sits in.
##
## =========================================================================
## WHAT IT IS
## =========================================================================
##
## The app already paints a bright world behind its menus (`WorldScene.field`:
## sky, sun, orbit arcs, rolling ground and a measured bench). This layer adds
## the marks that say PHYSICS rather than "blue background": a ruler along the
## edge, a formula plate, a velocity graph, an atom with its orbits, and motion
## chevrons. All of it is vector, so it costs no texture and no download.
##
## =========================================================================
## HOW IT STAYS OUT OF THE WAY
## =========================================================================
##
##   - It takes no mouse input at all, so it cannot swallow a tap.
##   - It is the second child of the field, behind anything a screen adds.
##   - Every mark is drawn at 4-14% alpha; it is texture, never content.
##   - `quiet` is the reading-screen variant: a ruler and one formula ghost,
##     nothing that competes with a paragraph.
##   - The only animation is three floating motes, and they are TRANSFORM
##     tweens on tiny children - not per-frame `_draw()` of this layer - so the
##     decoration costs no rasterisation after the first paint. They obey both
##     `Motion` (the Animations switch) and `Quality.ambient_enabled`.
##
## The class exists so this environment is authored once. A screen that wants
## it calls `WorldScene.field()` and gets it; a screen cannot invent a second,
## different physics background.

var k: float = 1.0
var quiet: bool = false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)
	if not quiet:
		_spawn_motes()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 60.0 or h < 40.0:
		return
	var ink: Color = ThemeFactory.COLORS["blue_700"]
	var line: Color = Color(ink, 0.10 if not quiet else 0.06)
	var faint: Color = Color(ink, 0.055 if not quiet else 0.035)
	_ruler(w, h, line)

	if quiet:
		_formula(Vector2(w * 0.86, h * 0.30), "F = ma", faint, h)
		return

	_graph(Vector2(w * 0.045, h * 0.20), w, h, faint)
	_atom(Vector2(w * 0.935, h * 0.22), h, line)
	_formula(Vector2(w * 0.045, h * 0.62), "v = u + at", faint, h)
	_formula(Vector2(w * 0.80, h * 0.62), "E = Fd", faint, h)
	_chevrons(Vector2(w * 0.52, h * 0.93), w, line)


## A measured ruler along the left edge - the app's own measurement language.
func _ruler(w: float, h: float, line: Color) -> void:
	var x: float = maxf(4.0, 7.0 * k)
	var top: float = h * 0.30
	var bottom: float = h * 0.78
	draw_line(Vector2(x, top), Vector2(x, bottom), Color(line, 0.55),
		maxf(1.0, 1.1 * k), true)
	var step: float = maxf(6.0, 9.0 * k)
	var y: float = top
	var n: int = 0
	while y <= bottom:
		var long: bool = n % 4 == 0
		var len: float = (5.0 if long else 3.0) * k
		draw_line(Vector2(x, y), Vector2(x + len, y), Color(line, 0.75),
			maxf(1.0, 1.0 * k), true)
		y += step
		n += 1


## A velocity-time graph: axes and one accelerating curve. The lesson's own
## picture, used as texture.
func _graph(origin: Vector2, w: float, h: float, col: Color) -> void:
	var gw: float = maxf(36.0, w * 0.075)
	var gh: float = maxf(22.0, h * 0.11)
	draw_line(origin, origin + Vector2(0.0, -gh), col, maxf(1.0, 1.2 * k), true)
	draw_line(origin, origin + Vector2(gw, 0.0), col, maxf(1.0, 1.2 * k), true)
	var pts := PackedVector2Array()
	for i in 13:
		var t: float = float(i) / 12.0
		pts.append(origin + Vector2(gw * t, -gh * t * t))
	draw_polyline(pts, col.lightened(0.20), maxf(1.2, 1.6 * k), true)
	draw_circle(pts[pts.size() - 1], maxf(1.4, 2.2 * k), col.lightened(0.30))


## An atom: a nucleus and three elliptical orbits, drawn as polyline ellipses so
## it reads at any aspect and any screen scale.
func _atom(c: Vector2, h: float, col: Color) -> void:
	var r: float = clampf(h * 0.075, 14.0, 46.0)
	for i in 3:
		var a: float = PI * float(i) / 3.0
		var ca: float = cos(a)
		var sa: float = sin(a)
		var pts := PackedVector2Array()
		for s in 33:
			var t: float = TAU * float(s) / 32.0
			var p := Vector2(cos(t) * r, sin(t) * r * 0.42)
			pts.append(c + Vector2(p.x * ca - p.y * sa, p.x * sa + p.y * ca))
		draw_polyline(pts, Color(col, 0.85), maxf(1.0, 1.2 * k), true)
	draw_circle(c, maxf(2.0, 3.2 * k), col.lightened(0.15))
	draw_circle(c, maxf(4.0, 7.0 * k), Color(col, 0.35))


## A formula plate: a faint equation set like a label on the wall.
func _formula(at: Vector2, text: String, col: Color, h: float) -> void:
	var font: Font = ThemeFactory.font(&"black")
	if font == null:
		return
	var size_px: int = int(clampf(h * 0.032, 9.0, 20.0))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size_px,
		Color(col, 1.0))


## Three motion chevrons pointing along the ground, as a force diagram's tail.
func _chevrons(at: Vector2, w: float, line: Color) -> void:
	var s: float = maxf(4.0, 6.0 * k)
	for i in 3:
		var x: float = at.x + float(i) * s * 1.7
		var pts := PackedVector2Array([
			Vector2(x, at.y - s),
			Vector2(x + s, at.y),
			Vector2(x, at.y + s),
		])
		draw_polyline(pts, Color(line, 0.55 - 0.12 * float(i)),
			maxf(1.0, 1.3 * k), true)


# ------------------------------------------------------------------ the motes

## Motes are separate 10 px children moved by a looping Tween. That is the
## cheapest possible float: the GPU re-uses the rasterised circle and only the
## transform changes, and when the learner turns animations off, no tween is
## created at all.
func _spawn_motes() -> void:
	if not Motion.enabled() or not Quality.ambient_enabled:
		return
	var spots := [
		Vector2(0.16, 0.30), Vector2(0.72, 0.24), Vector2(0.86, 0.52),
		Vector2(0.36, 0.62),
	]
	var tints := [
		ThemeFactory.COLORS["blue_400"], ThemeFactory.COLORS["cyan_500"],
		ThemeFactory.COLORS["orange_400"], ThemeFactory.COLORS["blue_300"],
	]
	for i in spots.size():
		var mote := Mote.new()
		mote.k = k
		mote.tint = tints[i]
		var side: float = maxf(4.0, (5.0 + float(i % 2) * 2.0) * k)
		var at: Vector2 = spots[i]
		mote.anchor_left = at.x
		mote.anchor_top = at.y
		mote.anchor_right = at.x
		mote.anchor_bottom = at.y
		mote.offset_right = side
		mote.offset_bottom = side
		add_child(mote)
		Motion.float_loop(mote, maxf(3.0, 6.0 * k), 2.4 + 0.45 * float(i),
			0.35 * float(i))


class Mote extends Control:
	var k: float = 1.0
	var tint: Color = Color.WHITE

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)
		queue_redraw()

	func _draw() -> void:
		var r: float = minf(size.x, size.y) * 0.5
		if r < 1.0:
			return
		draw_circle(size * 0.5, r, Color(tint, 0.12))
		draw_circle(size * 0.5, r * 0.52, Color(tint, 0.30))
