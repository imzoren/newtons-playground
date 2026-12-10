class_name WordDayDecor
extends Control

## Ambient physics decorations for the Word of the Day screen.
##
## A deliberately limited set, composed for the field AROUND the suspended
## board rather than in front of it:
##
##   - a brass pendulum swinging gently from a ceiling mount, upper left
##   - a small orbiting atom, upper right
##   - rising sparkle motes across the lower field
##   - a steel ball rolling along the measured bench with a small amber
##     force arrow ahead of it
##
## Everything is original vector geometry, consistent with the world_scene
## instrument style. Nothing here carries content, nothing here is tappable,
## and no decoration overlaps the board: the side zones only are used, the
## atoms and particles fade out rather than crowd in at small sizes, and the
## bench ball travels the full width beneath the horizon.
##
## All motion is gated on `Motion.enabled()`. With Animations OFF the same
## scene is drawn once, statically, at t = 0 - the world stays dressed, it
## just does not move.

var k: float = 1.0
var _t: float = 0.0

## Deterministic particle seeds - positions must not jump between runs.
const _SEEDS := [0.09, 0.17, 0.27, 0.38, 0.47, 0.57, 0.66, 0.76, 0.85, 0.93]
const _PHASE := [1.9, 0.4, 3.1, 2.2, 5.0, 0.9, 4.2, 2.8, 1.1, 3.8]
const _HUE := [0, 1, 2, 0, 1, 2, 1, 0, 2, 1]  # 0 cyan, 1 amber, 2 blue

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)
	queue_redraw()

func _process(delta: float) -> void:
	if not Motion.enabled():
		return
	if not is_visible_in_tree():
		return
	_t += delta
	queue_redraw()

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 4.0 or h < 4.0:
		return
	var band_h: float = clampf(h * WorldScene.BENCH_RATIO, 18.0, 44.0)
	_pendulum(w, h)
	_atom(w, h)
	_particles(w, h)
	_rolling_ball(w, band_h)

# ---------------------------------------------------------------- pendulum

## A brass bob on a blue rod, hung from a ceiling mount. Swings around the
## pivot with small angle and a slow period - a metronome, not a distraction.
func _pendulum(w: float, h: float) -> void:
	var rod: float = clampf(h * 0.135, 44.0, 92.0)
	var px: float = clampf(w * 0.052, 30.0, 70.0)
	var pivot := Vector2(px, 0.0)
	var angle: float = 0.30 * sin(_t * 1.35)
	var dir := Vector2(sin(angle), cos(angle))
	var bob := pivot + dir * rod

	# Ceiling mount: a small blue plate with two amber rivets, flush to the
	# top edge so the rod reads as hung from the room, not pasted on.
	var plate_w: float = 40.0 * k
	var plate := Rect2(px - plate_w * 0.5, -2.0 * k, plate_w, 8.0 * k)
	draw_colored_polygon(RefArt.round_rect(plate, 3.0 * k),
		ThemeFactory.COLORS["blue_700"])
	draw_circle(Vector2(px - plate_w * 0.28, plate.position.y + plate.size.y * 0.45),
		1.6 * k, ThemeFactory.COLORS["amber_500"])
	draw_circle(Vector2(px + plate_w * 0.28, plate.position.y + plate.size.y * 0.45),
		1.6 * k, ThemeFactory.COLORS["amber_500"])

	# Rod with a lighter strand so it reads as round metal, not a line.
	draw_line(pivot + Vector2(0.0, 4.0 * k), bob,
		ThemeFactory.COLORS["blue_700"], maxf(2.4, 4.2 * k), true)
	draw_line(pivot + Vector2(-0.8, 4.0 * k), bob + Vector2(-0.8, 0.0),
		Color(ThemeFactory.COLORS["blue_300"], 0.65), maxf(0.8, 1.2 * k), true)

	# Pivot ring.
	draw_circle(pivot + Vector2(0.0, 5.0 * k), maxf(2.4, 3.4 * k),
		ThemeFactory.COLORS["blue_700"])

	# The bob: brass, with a specular dot like the board's own pins.
	var r: float = maxf(6.0, 10.0 * k)
	draw_circle(bob + Vector2(0.0, 1.5 * k), r,
		Color(ThemeFactory.COLORS["amber_600"], 0.35))
	draw_circle(bob, r, ThemeFactory.COLORS["amber_500"])
	draw_arc(bob, r, 0.0, TAU, 24, ThemeFactory.COLORS["amber_600"],
		maxf(1.2, 1.6 * k), true)
	draw_circle(bob + Vector2(-r * 0.32, -r * 0.32), r * 0.28,
		Color(1.0, 1.0, 1.0, 0.75))

# -------------------------------------------------------------------- atom

## A small atom adrift on the right: an amber nucleus, two crossed elliptical
## orbits and three electrons riding them. Bobs slowly, electrons orbit.
func _atom(w: float, h: float) -> void:
	var r: float = clampf(21.0 * k, 12.0, 21.0)
	# The board's right edge sits close to the frame edge at small sizes, so
	# the atom hugs the edge rather than the (large) board margin - pinned to
	# the frame, it can never land on the board or clip out of view.
	var cx: float = w - r - 8.0
	var cy: float = h * 0.315 + sin(_t * 0.85 + 1.4) * 6.0 * k

	var orbit_col := Color(ThemeFactory.COLORS["cyan_600"], 0.72)
	var spoke := maxf(1.0, 1.5 * k)
	for rot in [0.62, -0.62, 1.58]:
		var rx: float = r
		var ry: float = r * 0.46
		var u := Vector2(cos(rot), sin(rot))
		var v := Vector2(-sin(rot), cos(rot))
		var pts := PackedVector2Array()
		for i in 41:
			var a: float = TAU * float(i) / 40.0
			pts.append(Vector2(cx, cy) + u * (cos(a) * rx) + v * (sin(a) * ry))
		draw_polyline(pts, orbit_col, spoke, true)

	# Electrons ride two of the orbits; the third orbit is bare.
	var electron_col := ThemeFactory.COLORS["cyan_500"]
	for j in 2:
		var rot: float = 0.62 if j == 0 else -0.62
		var u := Vector2(cos(rot), sin(rot))
		var v := Vector2(-sin(rot), cos(rot))
		var a: float = _t * (1.05 if j == 0 else -0.85) + j * 2.1
		var pos := Vector2(cx, cy) + u * (cos(a) * r) + v * (sin(a) * r * 0.46)
		draw_circle(pos, maxf(1.6, 2.4 * k), electron_col)

	draw_circle(Vector2(cx, cy) + Vector2(0.0, 1.2 * k), r * 0.32,
		Color(ThemeFactory.COLORS["amber_600"], 0.45))
	draw_circle(Vector2(cx, cy), r * 0.32, ThemeFactory.COLORS["amber_500"])
	draw_circle(Vector2(cx, cy) + Vector2(-r * 0.09, -r * 0.09), r * 0.10,
		Color(1.0, 1.0, 1.0, 0.70))

# -------------------------------------------------------------- particles

## Slow rising motes. Kept small and few; alpha breathes so they never read
## as dirt on the screen.
func _particles(w: float, h: float) -> void:
	var span: float = h * 0.46
	var base_y: float = h * 0.74
	for i in _SEEDS.size():
		var rise: float = fmod(_t * 11.0 + float(_PHASE[i]) * 34.0, span)
		var y: float = base_y - rise
		var drift: float = sin(_t * 0.6 + float(i) * 1.7) * 5.0 * k
		var x: float = w * float(_SEEDS[i]) + drift
		var fade: float = 1.0 - rise / span
		var alpha: float = clampf(fade * (0.35 + 0.35 * sin(_t * 1.7 + float(i))), 0.06, 0.62)
		var col: Color
		match int(_HUE[i]):
			0:
				col = Color(ThemeFactory.COLORS["cyan_500"], alpha)
			1:
				col = Color(ThemeFactory.COLORS["amber_500"], alpha)
			_:
				col = Color(ThemeFactory.COLORS["blue_400"], alpha)
		var r: float = maxf(0.9, 1.7 * k)
		draw_circle(Vector2(x, y), r, col)
		# A four-point sparkle on every third mote.
		if i % 3 == 0:
			var len: float = r * 3.4
			draw_line(Vector2(x - len, y), Vector2(x + len, y), col, maxf(0.7, 0.9 * k), true)
			draw_line(Vector2(x, y - len), Vector2(x, y + len), col, maxf(0.7, 0.9 * k), true)

# ------------------------------------------------------------- rolling ball

## A steel ball rolls the bench ruler left to right, forever, with a small
## amber arrow out in front - the direction of the unbalanced force.
func _rolling_ball(w: float, band_h: float) -> void:
	var h: float = size.y
	var r: float = maxf(5.0, 7.5 * k)
	var span: float = w + r * 2.0 + 120.0 * k
	var x: float = fmod(_t * 52.0 + w * 0.18, span) - r - 60.0 * k
	var y: float = h - band_h - r - 1.0

	# Shadow on the bench surface.
	draw_circle(Vector2(x, y + r * 0.72), r * 1.05, Color(0.08, 0.20, 0.36, 0.10))
	# Ball with a rim and a specular dot.
	draw_circle(Vector2(x, y), r, ThemeFactory.COLORS["white"])
	draw_arc(Vector2(x, y), r, 0.0, TAU, 20, ThemeFactory.COLORS["blue_700"],
		maxf(1.2, 1.6 * k), true)
	draw_circle(Vector2(x - r * 0.32, y - r * 0.32), r * 0.26,
		Color(1.0, 1.0, 1.0, 0.9))

	# The force arrow, ahead of the ball and level with it.
	var tail := Vector2(x + r + 4.0 * k, y)
	var head := tail + Vector2(20.0 * k, 0.0)
	var amber := Color(ThemeFactory.COLORS["amber_500"], 0.9)
	draw_line(tail, head, amber, maxf(1.6, 2.4 * k), true)
	draw_colored_polygon(PackedVector2Array([
		head,
		head + Vector2(-6.5 * k, -4.0 * k),
		head + Vector2(-6.5 * k, 4.0 * k),
		]), amber)
