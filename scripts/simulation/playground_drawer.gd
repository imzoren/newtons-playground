## Paints the design's playground laboratories.
##
## ===========================================================================
## WHAT THIS SCREEN PAINTS
## ===========================================================================
##
## Sixteen scenario variants of ONE laboratory frame (see
## `scripts/data/playground_variants.gd`). This file is the stage: it draws
## what the solver reports and computes nothing.
##
## ===========================================================================
## ONE VISUAL SYSTEM (visual pass, 2026-10-26)
## ===========================================================================
##
## The First Law, Second Law and Third Law laboratories all draw through
## `LabScenery` (the world), `LabProps` (the cart) and `RefUI` (shadows,
## arrows). The playground had never been brought in: it painted its own sky,
## its own hills, its own beige ground, and every object was the same grey box
## or the same orange circle - so a crate, a car and a sepak ball were one
## prop four ways. It now uses:
##
##   LabScenery   sky, skyline, trees, verge, asphalt
##   LabProps     the laboratory cart (the approved 2.5D treatment)
##   LabEquipment crate, car, bicycle, balls, book, sheet, skydiver, tug
##   ThemeFactory fonts and the blue/white/dark-neutral palette
##   RefUI        contact shadows and force arrows
##
## Nothing here is a cartoon: no faces, no outlines round objects, no
## decorative gradients, no arcade effects. Equipment is drawn the way a
## technical illustration draws it.
##
## ===========================================================================
## THE STAGE IS A MEASURING SURFACE
## ===========================================================================
##
## The stage shows a WINDOW of the track rather than the whole track. A
## forty-metre road squeezed into six hundred pixels makes a 0.22 m ball three
## pixels wide, which is why the old painter drew every object at one fixed
## size regardless of what it was. Instead:
##
##   vis_m   how many metres of track are on screen (per variant)
##   ppm     = (width - padding) / vis_m, so EVERY object is drawn at the
##           scale the road is drawn at - a car really is four times a crate
##   cam_m   the window follows the body once it passes 42% of the view, so a
##           long run does not drive the subject off the edge
##
## Metre ticks and lane dashes are drawn in WORLD coordinates (they scroll with
## the camera), so the road is a ruler: the tick under the body is the body's
## position. The skyline and the trees scroll slower than the camera - that is
## parallax, a depth cue, and it is deliberately the only thing on the stage
## whose motion is not the solver's.
##
## ===========================================================================
## WHERE THE NUMBERS COME FROM
##
## The painter draws only what the scene hands it in `snapshot`, and the scene
## takes every one of those from the solver. No position here is tweened.
extends Control

## Padding each side of the stage, px.
const PAD := 26.0
## Metres of track shown when a variant does not say.
const DEFAULT_VIS_M := 12.0
## Arrow length for the largest force on screen, px.
const ARROW_MAX_PX := 96.0
## Gravity, m/s². Same value the scene and `LabUnits` use.
const G := 9.8

## Everything the painter needs, refreshed by the scene each frame.
var snapshot: Dictionary = {}

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 1.0 or h <= 1.0:
		return
	match str(snapshot.get("mode", "ground")):
		"vertical":
			_draw_vertical(w, h)
		"orbit":
			_draw_orbit(w, h)
		"court":
			_draw_court(w, h)
		_:
			_draw_ground(w, h)

# ------------------------------------------------------------------ helpers

## The metre ruler, drawn in world coordinates so it reads the body's real
## position off the road.
func _ticks(w: float, gy: float, ppm: float, cam_m: float) -> void:
	var first: int = int(floor(cam_m))
	var last: int = int(ceil(cam_m + (w - PAD * 2.0) / ppm)) + 1
	var font := ThemeFactory.font(&"regular")
	for m in range(first, last + 1):
		var x: float = PAD + (float(m) - cam_m) * ppm
		if x < PAD - 1.0 or x > w - PAD + 1.0:
			continue
		var major: bool = m % 5 == 0
		var tick: float = 11.0 if major else 6.0
		draw_line(Vector2(x, gy), Vector2(x, gy + tick),
			Color(1, 1, 1, 0.34 if major else 0.18), 1.6 if major else 1.2)
		if major and ppm > 8.0 and m >= 0:
			draw_string(font, Vector2(x + 3.0, gy + 22.0), "%d m" % m,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.55))

## Lane markings, through the SAME painters the other laboratories use, at the
## same three depths. They scroll with the camera, so they are part of the
## measuring surface rather than decoration.
func _dashes(_w: float, sz: Vector2, gy: float, ppm: float, travel_px: float) -> void:
	var depth: float = (sz.y - gy) / maxf(ppm, 1.0)
	if depth < 0.4:
		return
	LabScenery.dash_line(self, sz, gy, travel_px, ppm, 0.35, 5.0, 1.2, 1.4,
		Color(1, 1, 1, 0.30))
	LabScenery.dash_line(self, sz, gy, travel_px, ppm, 0.62, 6.0, 1.5, 1.0,
		Color(0.96, 0.96, 0.92, 0.75))
	LabScenery.dash_line(self, sz, gy, travel_px, ppm, 0.90, 5.0, 1.2, 1.4,
		Color(1, 1, 1, 0.30))

## World metres -> stage pixels, through the camera.
func _sx(world_m: float, ppm: float, cam_m: float) -> float:
	return PAD + (world_m - cam_m) * ppm

## A dark read-out plate. Text drawn straight onto a road or a sky is
## unreadable at 800x480, which is the size the layout audit measures.
func _plate(at: Vector2, text: String,
		align: int = HORIZONTAL_ALIGNMENT_LEFT, size: int = 11,
		col: Color = Color("EDF2FA")) -> void:
	LabEquipment.plate(self, at, text, align, size, col)

## A force arrow scaled so the biggest force on screen is ARROW_MAX_PX long.
## The scaling factor is shared by both arrows of a pair, so two arrows can be
## compared against each other by eye - which is the whole point of drawing
## them.
func _arrow_scale(forces: Array) -> float:
	var peak: float = 0.0
	for f in forces:
		peak = maxf(peak, absf(float(f)))
	return ARROW_MAX_PX / maxf(peak, 1.0)

func _motion_trail(to_px: Callable) -> void:
	var trail: Array = snapshot.get("trail", []) as Array
	if trail.size() < 2:
		return
	var pts := PackedVector2Array()
	for p in trail:
		var v: Vector2 = p
		pts.append(to_px.call(v))
	var n: int = pts.size()
	for i in range(n - 1):
		# Older samples are fainter: the trail shows where the body has been,
		# and every point of it is a position the solver actually produced.
		var t: float = float(i) / float(maxi(n - 1, 1))
		draw_line(pts[i], pts[i + 1], Color("E8964F", lerpf(0.06, 0.60, t)),
			3.0, true)

## The measurement pin: a dashed drop line to the road and the body's own
## position, so "how far has it gone" is a number and not an impression.
func _position_pin(x_px: float, gy: float, world_m: float) -> void:
	var y: float = gy + 34.0
	var col := Color(1, 1, 1, 0.5)
	var yy: float = gy
	while yy < y:
		draw_line(Vector2(x_px, yy), Vector2(x_px, yy + 4.0), col, 1.4)
		yy += 8.0
	_plate(Vector2(x_px, y + 2.0), "x = %.2f m" % world_m,
		HORIZONTAL_ALIGNMENT_CENTER, 10)

# ------------------------------------------------------------------ ground

func _draw_ground(w: float, h: float) -> void:
	var sz := Vector2(w, h)
	var span_m: float = maxf(float(snapshot.get("span_m", DEFAULT_VIS_M)), 0.2)
	var vis_m: float = clampf(float(snapshot.get("vis_m", DEFAULT_VIS_M)),
		0.3, span_m)
	var ppm: float = maxf((w - PAD * 2.0) / vis_m, 1.0)
	var x_m: float = float(snapshot.get("x_m", 0.0))
	# The window starts a third of a view BEFORE the start line, so the body is
	# never parked against the left edge of the stage, and follows once the body
	# has covered that third.
	var camera_x_m: float = x_m
	if str(snapshot.get("surface", "road")) == "bench" \
			and bool(snapshot.get("aux_falls", false)) \
			and float(snapshot.get("aux_y_m", 0.0)) > 0.0:
		# In the coin-drop bench the subject is the COIN, not the card. Once the
		# coin has fallen away, the camera holds on the glass: the card can
		# shoot off the stage while the coin - the only thing this experiment is
		# about - is still falling. A presentation choice; the taught model is
		# untouched.
		camera_x_m = float(snapshot.get("glass_x_m", x_m))
	var cam_m: float = clampf(camera_x_m - vis_m * 0.30, -vis_m * 0.30,
		maxf(0.0, span_m - vis_m))
	var travel_px: float = cam_m * ppm
	var gy: float = h * 0.75
	# Whether the experiment is on a bench is a property of the EXPERIMENT, not
	# of how much of it is on screen: a coin-drop card and a laboratory cart both
	# deserve the stage that fits them.
	var indoor: bool = str(snapshot.get("surface", "road")) == "bench"

	# --- the world ---------------------------------------------------------
	# Indoor and outdoor variants are two different stages, not one stage with a
	# prop swapped in. The coin lab used to paint a mountain range, a city and a
	# grass verge behind a desk, which is why it read as an unfinished collage.
	if indoor:
		_draw_workshop(w, h, gy)
		_draw_bench(w, h, gy, ppm, cam_m)
	else:
		LabScenery.draw_sky(self, sz, gy, travel_px, ppm)
		LabScenery.draw_skyline(self, sz, gy, travel_px, ppm)
		LabScenery.draw_trees(self, sz, gy, travel_px)
		LabScenery.draw_verge(self, sz, gy, 0.030)
		LabScenery.draw_asphalt(self, sz, gy, h - gy)
		_dashes(w, sz, gy, ppm, travel_px)
	_ticks(w, gy, ppm, cam_m)
	LabScenery.draw_stage_vignette(self, sz)

	# --- the trail, in world coordinates ----------------------------------
	_motion_trail(func(p: Vector2) -> Vector2:
		return Vector2(_sx(p.x, ppm, cam_m), gy - 3.0))

	# --- the second body of a coupled pair, UNDER the first ---------------
	var shape_box := Rect2()
	if bool(snapshot.get("aux_visible", false)):
		var aux_m: float = float(snapshot.get("aux_x_m", 0.0))
		var aux_px: float = _sx(aux_m, ppm, cam_m)
		if bool(snapshot.get("aux_falls", false)):
			# The coin-drop bench is a cutaway: the glass, the falling coin and
			# the drop itself are drawn from the values the integrator produced.
			_draw_coin_drop(aux_px, gy, ppm, cam_m)
		else:
			shape_box = _draw_equipment(aux_px, gy, ppm,
				str(snapshot.get("aux_art", "sheet")),
				str(snapshot.get("aux_label", "")), true)

	# --- the body ---------------------------------------------------------
	var art: String = str(snapshot.get("art", "cart"))
	var body_px: float = _sx(x_m, ppm, cam_m)
	shape_box = _draw_equipment(body_px, gy, ppm, art,
		str(snapshot.get("label", "")), false)

	# --- the forces -------------------------------------------------------
	_draw_ground_forces(body_px, gy, ppm, shape_box)

	# --- measurement ------------------------------------------------------
	_position_pin(body_px, gy, x_m)
	if str(snapshot.get("surface_label", "")) != "":
		_plate(Vector2(PAD, gy + 30.0),
			str(snapshot.get("surface_label", "")), HORIZONTAL_ALIGNMENT_LEFT, 11)
	if not bool(snapshot.get("running", false)) \
			and str(snapshot.get("banner", "")) != "":
		_plate(Vector2(PAD, 18.0), str(snapshot.get("banner", "")),
			HORIZONTAL_ALIGNMENT_LEFT, 12, Color("FFD9D6"))

## The wall behind an indoor experiment. A warm, panelled workshop wall with a
## soft vignette, instead of the outdoor sky and mountains the other variants
## use. Drawn as flat bands and a few panel lines: cheap, and it gives the
## bench a room to stand in.
func _draw_workshop(w: float, h: float, gy: float) -> void:
	var top := Color("F1EADA")
	var bottom := Color("DCD2BF")
	var strips := 14
	var strip_h: float = gy / float(strips)
	for i in strips:
		var t: float = float(i) / float(strips - 1)
		draw_rect(Rect2(0.0, float(i) * strip_h, w, strip_h + 1.0),
			top.lerp(bottom, t))
	# Panel joints, spaced by the stage width so the wall reads at any size.
	var joints: int = 6
	for i in joints + 1:
		var x: float = float(i) * w / float(joints)
		draw_line(Vector2(x, 0.0), Vector2(x, gy), Color(0.45, 0.38, 0.30, 0.10),
			1.0)
	# A window onto the outdoors. It gives the wall a light source and a focal
	# point, and it is what stops a large indoor stage from being a beige field:
	# the card and the coin are small objects on a workbench, so the frame has to
	# carry some of the scene.
	var win := Rect2(w * 0.56, gy * 0.12, w * 0.32, gy * 0.44)
	draw_rect(win.grow(7.0), Color("8B7A61"))
	draw_rect(win.grow(3.0), Color("6F604C"))
	var pane_top := Color("BFEFF4")
	var pane_bottom := Color("E9F8EA")
	for i in 10:
		var t: float = float(i) / 9.0
		draw_rect(Rect2(win.position.x, win.position.y + win.size.y * t,
			win.size.x, win.size.y * 0.11 + 1.0), pane_top.lerp(pane_bottom, t))
	# A distant hill and the horizon inside the glass.
	draw_colored_polygon(PackedVector2Array([
		Vector2(win.position.x, win.position.y + win.size.y * 0.80),
		Vector2(win.position.x + win.size.x * 0.30, win.position.y + win.size.y * 0.58),
		Vector2(win.position.x + win.size.x * 0.62, win.position.y + win.size.y * 0.82),
		Vector2(win.position.x + win.size.x, win.position.y + win.size.y * 0.64),
		Vector2(win.end.x, win.end.y), Vector2(win.position.x, win.end.y),
	]), Color("7FAE7C"))
	# Mullions.
	draw_rect(Rect2(win.position.x + win.size.x * 0.5 - 2.0, win.position.y,
		4.0, win.size.y), Color("6F604C"))
	draw_rect(Rect2(win.position.x, win.position.y + win.size.y * 0.52 - 2.0,
		win.size.x, 4.0), Color("6F604C"))
	draw_rect(Rect2(win.position.x - 4.0, win.end.y + 2.0, win.size.x + 8.0, 6.0),
		Color("8B7A61"))

	# A pegboard of tools on the other side, so the two halves of the wall are
	# balanced and the bench reads as a workshop rather than a photo studio.
	var board := Rect2(w * 0.07, gy * 0.16, w * 0.26, gy * 0.30)
	draw_rect(board, Color("CDB894"))
	draw_rect(board, Color("8B7A61"), false, 2.0)
	var peg := Color(0.35, 0.27, 0.18, 0.35)
	for r in 3:
		for c in 5:
			draw_circle(Vector2(board.position.x + 10.0 + float(c) * (board.size.x - 20.0) / 4.0,
				board.position.y + 10.0 + float(r) * (board.size.y - 20.0) / 2.0),
				1.8, peg)
	# Two hanging tool silhouettes.
	var tool_col := Color("5C5142")
	draw_rect(Rect2(board.position.x + board.size.x * 0.24,
		board.position.y + board.size.y * 0.30, 4.0, board.size.y * 0.48), tool_col)
	draw_rect(Rect2(board.position.x + board.size.x * 0.18,
		board.position.y + board.size.y * 0.26, board.size.x * 0.14, 7.0), tool_col)
	draw_circle(Vector2(board.position.x + board.size.x * 0.70,
		board.position.y + board.size.y * 0.40), 9.0, tool_col)
	draw_rect(Rect2(board.position.x + board.size.x * 0.68,
		board.position.y + board.size.y * 0.40, 3.0, board.size.y * 0.36), tool_col)

	# A soft shadow where the wall meets the bench.
	draw_rect(Rect2(0.0, gy - maxf(10.0, gy * 0.035), w,
		maxf(10.0, gy * 0.035)), Color(0.30, 0.24, 0.18, 0.10))

## The bench top for the small-scale experiments: a work surface with a
## 10 cm grid and a ruler edge, so a 0.3 m card can be MEASURED on screen.
##
## Three planes instead of one tan rectangle: a lit rear edge, the working
## surface with its grid, and a darker wooden apron at the front. The apron is
## what gives the bench thickness; without it the desk looked like a painted
## floor and the card appeared to float.
func _draw_bench(w: float, h: float, gy: float, ppm: float, cam_m: float) -> void:
	var bench_h: float = maxf(40.0, h - gy)
	draw_rect(Rect2(0.0, gy, w, bench_h), Color("D9D2C4"), true)
	# Lit rear edge, and the working surface just below it.
	draw_rect(Rect2(0.0, gy, w, maxf(4.0, bench_h * 0.10)), Color("EFE9DD"), true)
	draw_rect(Rect2(0.0, gy + bench_h * 0.10, w, 2.0),
		Color(0.35, 0.29, 0.22, 0.20), true)
	# Front apron.
	var apron_h: float = bench_h * 0.30
	draw_rect(Rect2(0.0, h - apron_h, w, apron_h), Color("B9A98E"), true)
	draw_rect(Rect2(0.0, h - apron_h, w, 3.0), Color(0.35, 0.28, 0.20, 0.28), true)
	# Sparse wood grain in the apron - fixed, so it does not crawl.
	for i in 22:
		var fx: float = fposmod(sin(float(i) * 91.7) * 3913.1, 1.0)
		var fy: float = fposmod(sin(float(i) * 47.3) * 1237.7, 1.0)
		draw_line(Vector2(fx * w, h - apron_h + 6.0 + fy * (apron_h - 10.0)),
			Vector2(fx * w + 18.0 + fy * 22.0,
				h - apron_h + 6.0 + fy * (apron_h - 10.0)),
			Color(0.30, 0.22, 0.14, 0.10), 1.0)
	# 10 cm grid, world-anchored, on the working surface only.
	var step_m: float = 0.1
	var first: float = floor(cam_m / step_m) * step_m - cam_m
	var x: float = PAD + first * ppm
	var grid := Color(0.0, 0.0, 0.0, 0.10)
	var grid_bottom: float = h - apron_h
	while x <= w - PAD:
		draw_line(Vector2(x, gy + bench_h * 0.10), Vector2(x, grid_bottom), grid, 1.0)
		x += step_m * ppm
	var yy: float = gy + bench_h * 0.10 + step_m * ppm
	while yy < grid_bottom:
		draw_line(Vector2(PAD, yy), Vector2(w - PAD, yy), grid, 1.0)
		yy += step_m * ppm
	# The ruler edge along the front of the bench.
	var font := ThemeFactory.font(&"regular")
	# The ruler counts 10 cm boxes from the world origin, so the marks stay
	# put while the camera pans and a measurement can be repeated.
	var vis: float = (w - PAD * 2.0) / ppm
	var i: int = int(floor(cam_m / 0.2)) - 1
	var end_m: float = cam_m + vis + 0.2
	while float(i) * 0.2 <= end_m:
		var m: float = float(i) * 0.2
		var px: float = _sx(m, ppm, cam_m)
		if px >= PAD and px <= w - PAD and m >= -0.001:
			var major: bool = i % 5 == 0
			draw_line(Vector2(px, h - 14.0),
				Vector2(px, h - (24.0 if major else 18.0)),
				Color(0.2, 0.2, 0.25, 0.7), 1.6 if major else 1.0)
			if major and ppm > 40.0:
				draw_string(font, Vector2(px + 3.0, h - 4.0),
					"%.1f m" % m, HORIZONTAL_ALIGNMENT_LEFT, -1, 9,
					Color(0.2, 0.2, 0.25, 0.85))
		i += 1

## The coin, its glass, and the drop between them.
##
## The source activity is a coin left behind over the mouth of a glass: the card
## is flicked away and the coin falls straight down. The bench is drawn as a
## cutaway at the glass so the fall - the one height this lab adds to the taught
## inertia model - is visible at the same scale as the bench ruler, and the coin
## is drawn from the integrator's own `aux_y_m`, never from a tween.
func _draw_coin_drop(aux_px: float, gy: float, ppm: float, cam_m: float) -> void:
	var drop_m: float = clampf(float(snapshot.get("coin_drop_m", 0.08)),
		0.005, 0.5)
	var drop_px: float = drop_m * ppm
	var r: float = maxf(_m(_ball_radius_m(), ppm, 8.0), 4.0)
	var half_w: float = maxf(0.030 * ppm, r * 1.5)
	var gx: float = _sx(float(snapshot.get("glass_x_m", 0.0)), ppm, cam_m)
	var floor_y: float = gy + drop_px
	var wall: float = maxf(2.0, r * 0.16)
	var glass_fill := Color(0.84, 0.93, 0.96, 0.34)
	var glass_edge := Color(0.46, 0.63, 0.70, 0.80)

	# --- the glass, cut away so the drop is visible -----------------------
	# Interior first: a pale column down from the mouth to the base. The bench
	# has already been painted, so this reads as an opening rather than a prop
	# standing on top of the 8 cm grid.
	draw_rect(Rect2(gx - half_w, gy, half_w * 2.0, floor_y - gy + r * 0.5),
		glass_fill)
	# Base and mouth: squashed circles, so a round glass reads in a side view.
	draw_set_transform(Vector2(gx, floor_y), 0.0, Vector2(1.0, 0.30))
	draw_circle(Vector2.ZERO, half_w, Color(0.70, 0.84, 0.90, 0.55))
	draw_arc(Vector2.ZERO, half_w, 0.0, TAU, 26, glass_edge, wall)
	draw_set_transform(Vector2(gx, gy), 0.0, Vector2(1.0, 0.28))
	draw_circle(Vector2.ZERO, half_w, Color(0.24, 0.33, 0.38, 0.30))
	draw_arc(Vector2.ZERO, half_w, 0.0, TAU, 26,
		Color(0.88, 0.96, 0.99, 0.90), maxf(1.8, r * 0.18))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# The two walls, with a highlight on the lit side.
	draw_line(Vector2(gx - half_w, gy + 1.0),
		Vector2(gx - half_w, floor_y), glass_edge, wall)
	draw_line(Vector2(gx + half_w, gy + 1.0),
		Vector2(gx + half_w, floor_y), glass_edge, wall)
	draw_line(Vector2(gx - half_w * 0.55, gy + 4.0),
		Vector2(gx - half_w * 0.55, floor_y - 3.0),
		Color(1, 1, 1, 0.30), 1.4)

	# --- the coin ---------------------------------------------------------
	var y_m: float = clampf(float(snapshot.get("aux_y_m", 0.0)), 0.0, drop_m)
	var spin: float = float(snapshot.get("aux_spin", 0.0))
	var landed: bool = bool(snapshot.get("aux_landed", false))
	# On the card the coin's underside sits on the bench line; in the glass it
	# has descended by exactly the integrator's `aux_y_m`.
	var coin_c := Vector2(aux_px, gy - r + y_m * ppm)
	# The drop: a measured dashed line from the card's line down to the coin.
	if y_m > 0.004 and not landed:
		var ty: float = gy
		var stop: float = coin_c.y - r
		while ty < stop:
			draw_line(Vector2(aux_px, ty),
				Vector2(aux_px, minf(ty + 4.0, stop)),
				Color(1, 1, 1, 0.26), 1.2)
			ty += 9.0
	LabEquipment.draw_coin(self, coin_c, r, spin, landed)
	if not landed:
		_plate(Vector2(coin_c.x, coin_c.y - r - 18.0), "Coin",
			HORIZONTAL_ALIGNMENT_CENTER, 10)

	# --- the measurement --------------------------------------------------
	# The glass's own height, bracketed on the left of it.
	var bx: float = gx - half_w - 9.0
	var ink := Color(0.22, 0.26, 0.32, 0.55)
	draw_line(Vector2(bx, gy), Vector2(bx, floor_y), ink, 1.2)
	draw_line(Vector2(bx - 4.0, gy), Vector2(bx + 4.0, gy), ink, 1.2)
	draw_line(Vector2(bx - 4.0, floor_y), Vector2(bx + 4.0, floor_y), ink, 1.2)
	_plate(Vector2(bx - 26.0, (gy + floor_y) * 0.5 - 9.0),
		"%.0f cm" % (drop_m * 100.0), HORIZONTAL_ALIGNMENT_CENTER, 9)
	if landed:
		_plate(Vector2(gx + half_w + 7.0, floor_y - 20.0), "coin at rest",
			HORIZONTAL_ALIGNMENT_LEFT, 10)

## Draws one piece of equipment standing on `ground_y` at `cx` and returns the
## bounds it occupied, so the force arrows can be placed clear of it.
func _draw_equipment(cx: float, ground_y: float, ppm: float, art: String,
		label_text: String, is_aux: bool) -> Rect2:
	var out := Rect2()
	match art:
		"cart":
			var w: float = _m(1.30, ppm, 44.0)
			var h: float = _m(0.44, ppm, 16.0)
			var roll: float = float(snapshot.get("x_m", 0.0)) * ppm / maxf(h * 0.36, 1.0)
			LabProps.draw_cart(self, cx, ground_y, w, h, roll,
				int(snapshot.get("cargo", 0)), h * 0.36)
			out = Rect2(cx - w * 0.5, ground_y - h - h * 0.4, w, h * 1.4)
		"crate":
			var w2: float = _m(0.90, ppm, 40.0)
			var h2: float = _m(0.70, ppm, 30.0)
			LabEquipment.draw_crate(self, cx, ground_y, w2, h2,
				int(snapshot.get("cargo", 0)))
			out = Rect2(cx - w2 * 0.5, ground_y - h2, w2, h2)
		"car":
			var w3: float = _m(4.20, ppm, 70.0)
			var h3: float = _m(1.40, ppm, 26.0)
			LabEquipment.draw_car(self, cx, ground_y, w3, h3,
				bool(snapshot.get("braking", false)))
			out = Rect2(cx - w3 * 0.5, ground_y - h3, w3, h3)
		"bike":
			var w4: float = _m(1.75, ppm, 54.0)
			var h4: float = _m(1.05, ppm, 34.0)
			LabEquipment.draw_bike(self, cx, ground_y, w4, h4)
			out = Rect2(cx - w4 * 0.5, ground_y - h4, w4, h4)
		"sheet":
			var w5: float = _m(0.34, ppm, 46.0)
			var t5: float = maxf(_m(0.012, ppm, 6.0), 6.0)
			LabEquipment.draw_sheet(self, cx, ground_y, w5, t5,
				"" if is_aux else label_text)
			out = Rect2(cx - w5 * 0.5, ground_y - t5, w5, t5)
		"book":
			var w6: float = _m(0.26, ppm, 54.0)
			var h6: float = _m(0.05, ppm, 22.0)
			LabEquipment.draw_book(self, cx, ground_y, w6, h6)
			out = Rect2(cx - w6 * 0.5, ground_y - h6, w6, h6)
		"ball":
			var r: float = maxf(_m(_ball_radius_m(), ppm, 8.0), 4.0)
			var centre := Vector2(cx, ground_y - r)
			LabEquipment.draw_ball(self, centre, r,
				str(snapshot.get("ball_kind", "plain") if not is_aux
					else snapshot.get("aux_ball_kind", "coin")))
			out = Rect2(cx - r, ground_y - r * 2.0, r * 2.0, r * 2.0)
		"tug":
			var fig: float = clampf(_m(1.65, ppm, 40.0), 40.0, 140.0)
			var left_x: float = PAD + 6.0
			var right_x: float = size.x - PAD - 6.0
			var ribbon: float = (cx - (left_x + right_x) * 0.5)
			LabEquipment.draw_tug(self, left_x, right_x, ground_y, ribbon,
				float(snapshot.get("force_n", 0.0)),
				float(snapshot.get("force2_n", 0.0)) * -1.0, fig)
			out = Rect2(left_x, ground_y - fig, right_x - left_x, fig)
		_:
			var w7: float = _m(1.20, ppm, 40.0)
			var h7: float = _m(0.60, ppm, 28.0)
			_box(cx, ground_y, w7, h7)
			out = Rect2(cx - w7 * 0.5, ground_y - h7, w7, h7)

	if not label_text.is_empty() and art != "sheet" and art != "tug":
		_plate(Vector2(cx, out.position.y - 18.0), label_text,
			HORIZONTAL_ALIGNMENT_CENTER, 10)
	return out

## A size in pixels: the object's real length at this stage's scale, with a
## floor so a 3 cm coin is not a single pixel on the narrowest screen.
func _m(nominal_m: float, ppm: float, min_px: float) -> float:
	return maxf(nominal_m * ppm, min_px)

## The ball's own radius in metres, read off the surface it actually has. The
## coin is 3 cm across and a sepak ball is 11 cm; one shared radius was what
## made the coin a dinner plate on its own bench.
func _ball_radius_m() -> float:
	match str(snapshot.get("ball_kind", "plain")
			if str(snapshot.get("art", "")) == "ball"
			else snapshot.get("aux_ball_kind", "coin")):
		"coin": return 0.015
		"tennis": return 0.033
		"sepak": return 0.11
		"basketball": return 0.12
		_: return 0.11

## The fallback body: the approved treatment, without an outline.
func _box(cx: float, ground_y: float, w: float, h: float) -> void:
	var left: float = cx - w * 0.5
	var top: float = ground_y - h
	RefUI.contact_shadow(self, cx, ground_y, w * 0.52, h)
	draw_rect(Rect2(left, top + h * 0.66, w, h * 0.34), Color("8593A8"))
	draw_rect(Rect2(left, top, w, h), Color("B9C6D8"))
	draw_rect(Rect2(left, top, w, h * 0.28), Color("DCE6F2"))
	draw_rect(Rect2(left + w * 0.86, top, w * 0.14, h), Color("8593A8"))

## The two force arrows of the ground stage, drawn from the body's own box.
func _draw_ground_forces(cx: float, gy: float, ppm: float, box: Rect2) -> void:
	var f: float = float(snapshot.get("force_n", 0.0))
	var f2: float = float(snapshot.get("force2_n", 0.0))
	var scale: float = _arrow_scale([f, f2])
	var mid_y: float = box.position.y + box.size.y * 0.5
	var edge: float = box.size.x * 0.5 + 4.0
	# The tug-of-war's "body" is the whole rope, so its box is the whole
	# stage and an end-anchored arrow lands half off-screen. Its two pulls
	# are also the one picture the lab is ABOUT: both act on the knot, in
	# opposite directions, at comparable lengths. Draw them from the knot
	# (cx IS the ribbon's x) out toward each team, at rope height.
	if str(snapshot.get("art", "")) == "tug":
		var knot_y: float = box.position.y + box.size.y * 0.34
		# Length from a shared scale, but with a longer reach than a body
		# arrow, and SHORT labels: the plates at the rope's ends already name
		# the teams, and a full "TEAM A  +100 N" at either midpoint met its
		# twin over the knot and printed "TEAM B -100 NA +100 N".
		var peak: float = maxf(maxf(absf(f), absf(f2)), 1.0)
		if absf(f) > 0.0:
			RefUI.force_arrow(self, Vector2(cx, knot_y), Vector2(1.0, 0.0),
				maxf(30.0, 96.0 * absf(f) / peak), Color("E8964F"),
				"A %+.0f N" % f)
		if absf(f2) > 0.0:
			RefUI.force_arrow(self, Vector2(cx, knot_y), Vector2(-1.0, 0.0),
				maxf(30.0, 96.0 * absf(f2) / peak), Color("1D4F91"),
				"B %+.0f N" % f2)
		return
	# A force too small to draw is not drawn. The coin-drop card's pull is
	# 0.01 N: drawn at the same minimum length as a 500 N push, its label sat on
	# top of the friction arrow's and the picture claimed two comparable forces
	# where the numbers said one is a hundredth of the other. The read-out
	# still prints both exactly.
	var drawable: float = 10.0
	# End-anchored arrows are also kept INSIDE the stage: the coin-drop's
	# card is most of the bench wide, so its left edge can sit off-screen
	# and the opposing arrow (label included) went off with it. 88 px of
	# margin clears the longest short label ("-4000 N", ~85 px wide,
	# centred 33 px inside the tail), including the panel border.
	var room: float = 88.0
	var lo: float = room
	var hi: float = maxf(size.x - room, room)
	if absf(f) > 0.0 and absf(f) * scale >= drawable:
		RefUI.force_arrow(self,
			Vector2(clampf(cx + edge * signf(f), lo, hi), mid_y),
			Vector2(signf(f), 0.0),
			maxf(22.0, absf(f) * scale), Color("E8964F"),
			"%+.0f N" % f if absf(f) >= 1.0 else "%+.3f N" % f)
	if absf(f2) > 0.0 and absf(f2) * scale >= drawable:
		RefUI.force_arrow(self,
			Vector2(clampf(cx + edge * signf(f2), lo, hi), mid_y),
			Vector2(signf(f2), 0.0),
			maxf(22.0, absf(f2) * scale), Color("1D4F91"),
			"%+.0f N" % f2 if absf(f2) >= 1.0 else "%+.3f N" % f2)

# ------------------------------------------------------------------ vertical

func _draw_vertical(w: float, h: float) -> void:
	var sz := Vector2(w, h)
	var gy: float = h * 0.90
	var fall: float = maxf(float(snapshot.get("fall_m", 100.0)), 1.0)
	LabScenery.draw_sky(self, sz, gy, 0.0, 0.0,
		{"show_sun": true, "show_clouds": true})
	LabScenery.draw_skyline(self, sz, gy, 0.0, 0.0)
	LabScenery.draw_trees(self, sz, gy, 0.0)
	LabScenery.draw_verge(self, sz, gy, 0.030)
	LabScenery.draw_asphalt(self, sz, gy, h - gy)
	LabScenery.draw_stage_vignette(self, sz)

	var y_frac: float = clampf(float(snapshot.get("y_m", 0.0)), 0.0, 1.0)
	var top_y: float = h * 0.14
	var bot_y: float = gy - 52.0
	var py: float = lerpf(top_y, bot_y, y_frac)
	var px: float = w * 0.44

	# The altitude ruler: the same world-anchor rule as the road, this time
	# vertical. It is what turns "it fell" into "it has fallen 34 m".
	var font := ThemeFactory.font(&"regular")
	var scale_ruler_x: float = w - 40.0
	var step: float = 10.0 if fall >= 50.0 else 1.0
	var m: float = 0.0
	while m <= fall + 0.001:
		var ry: float = lerpf(bot_y, top_y, m / fall)
		var major: bool = fmod(m, step * 2.0) < 0.001 or is_zero_approx(fmod(m, 5.0))
		draw_line(Vector2(scale_ruler_x, ry),
			Vector2(scale_ruler_x - (12.0 if major else 7.0), ry),
			Color(1, 1, 1, 0.55 if major else 0.30), 1.6 if major else 1.0)
		if major:
			draw_string(font, Vector2(scale_ruler_x + 4.0, ry + 3.0),
				"%d m" % int(round(m)), HORIZONTAL_ALIGNMENT_LEFT, -1, 10,
				Color(0.16, 0.22, 0.30, 0.85))
		m += step
	draw_line(Vector2(scale_ruler_x, top_y), Vector2(scale_ruler_x, bot_y),
		Color(0.16, 0.22, 0.30, 0.5), 2.0)

	_motion_trail(func(p: Vector2) -> Vector2:
		return Vector2(w * 0.44, lerpf(bot_y, top_y, clampf(p.y, 0.0, 1.0))))

	# The body itself.
	var body_w: float = clampf(w * 0.12, 46.0, 96.0)
	LabEquipment.draw_skydiver(self, Vector2(px, py), body_w)

	var mass: float = float(snapshot.get("mass_kg", 0.0))
	_plate(Vector2(px + body_w * 0.6, py - body_w * 0.2),
		"%.0f kg" % mass, HORIZONTAL_ALIGNMENT_LEFT, 11)
	# Below the body, clear of the formula chip that owns the top-left corner
	# of every laboratory stage.
	_plate(Vector2(px, py + body_w * 0.75),
		"altitude %.1f m" % (fall * (1.0 - y_frac)), HORIZONTAL_ALIGNMENT_CENTER, 11)

	# Weight down, drag up, both from the same scale.
	var weight: float = float(snapshot.get("weight_n", 0.0))
	var drag: float = float(snapshot.get("force_n", 0.0))
	var scale: float = _arrow_scale([weight, drag])
	RefUI.force_arrow(self, Vector2(px, py), Vector2(0.0, 1.0),
		maxf(24.0, weight * scale), Color("C23A41"), "W = %.0f N" % weight)
	RefUI.force_arrow(self, Vector2(px, py - body_w * 0.35), Vector2(0.0, -1.0),
		maxf(18.0, drag * scale), Color("1D4F91"), "air = %.0f N" % drag)

	var net: float = weight - drag
	_plate(Vector2(12.0, h - 62.0),
		"F_net = %.0f N down    a = %.2f m/s²" % [net, net / maxf(mass, 0.001)],
		HORIZONTAL_ALIGNMENT_LEFT, 12)

# ------------------------------------------------------------------ orbit

func _draw_orbit(w: float, h: float) -> void:
	# A PLAN view: the circular-motion lab is about direction, and a side view
	# cannot show a change of direction at all.
	var ground := Color("CBD6C4")
	draw_rect(Rect2(0.0, 0.0, w, h), ground, true)
	var grid := Color(0.0, 0.0, 0.0, 0.06)
	var gstep: float = 28.0
	var x: float = 0.0
	while x < w:
		draw_line(Vector2(x, 0.0), Vector2(x, h), grid, 1.0)
		x += gstep
	var y: float = 0.0
	while y < h:
		draw_line(Vector2(0.0, y), Vector2(w, y), grid, 1.0)
		y += gstep
	LabScenery.draw_stage_vignette(self, Vector2(w, h))

	var centre := Vector2(w * 0.5, h * 0.54)
	var radius: float = minf(w * 0.34, h * 0.38)
	# The track: an asphalt ring with a dashed centre line.
	draw_set_transform(centre, 0.0, Vector2(1.0, 0.46))
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 72, Color("2E3648"), 16.0)
	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 72, Color("5A6A88"), 2.0)
	for i in 48:
		var a0: float = TAU * float(i) / 48.0
		if i % 2 == 0:
			draw_arc(Vector2.ZERO, radius, a0, a0 + TAU / 48.0, 4,
				Color(0.96, 0.96, 0.92, 0.7), 2.0)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# The centre and the radius it is measured from.
	draw_circle(centre, 4.0, Color("15406F"))
	draw_line(centre, centre + Vector2(radius, 0.0), Color("15406F", 0.8), 2.0)
	_plate(centre + Vector2(radius * 0.5 - 34.0, -8.0),
		"r = %.0f m" % float(snapshot.get("radius_m", 50.0)),
		HORIZONTAL_ALIGNMENT_LEFT, 11)

	var theta: float = float(snapshot.get("theta", 0.0))
	var pos := centre + Vector2(cos(theta) * radius, sin(theta) * radius * 0.46)
	var heading: float = atan2(cos(theta) * 0.46, -sin(theta))
	var car_w: float = clampf(radius * 0.34, 44.0, 92.0)
	LabEquipment.draw_car_plan(self, pos, car_w, car_w * 0.46, heading)

	# Centripetal force: from the body toward the centre, always.
	var f: float = float(snapshot.get("force_n", 0.0))
	var inward := (centre - pos).normalized()
	RefUI.force_arrow(self, pos + inward * car_w * 0.32, inward,
		clampf(f / 8000.0 * 96.0, 24.0, 96.0), Color("E8964F"),
		"F = %.0f N" % f)
	# Velocity: tangent to the path, at right angles to the force.
	var tangent := Vector2(-sin(theta), cos(theta) * 0.46).normalized()
	RefUI.force_arrow(self, pos, tangent, 60.0, Color("1D4F91"),
		"v = %.1f m/s" % float(snapshot.get("speed_mps", 0.0)))

	_plate(Vector2(14.0, h - 56.0), "PLAN VIEW  ·  uniform circular motion",
		HORIZONTAL_ALIGNMENT_LEFT, 11)
	# Top-left anchored: at h - 14 the second plate ran 6 px past the bottom
	# of the stage and its caption was cut off at the frame.
	_plate(Vector2(14.0, h - 34.0),
		"a = %.2f m/s² toward the centre" % float(snapshot.get("accel_mps2", 0.0)),
		HORIZONTAL_ALIGNMENT_LEFT, 12)

# ------------------------------------------------------------------ court

func _draw_court(w: float, h: float) -> void:
	var sz := Vector2(w, h)
	var gy: float = h * 0.76
	LabScenery.draw_sky(self, sz, gy, 0.0, 0.0)
	LabScenery.draw_skyline(self, sz, gy, 0.0, 0.0)
	LabScenery.draw_trees(self, sz, gy, 0.0)
	LabScenery.draw_verge(self, sz, gy, 0.024)
	# A hard court, not a road: the surface is part of what the ball does.
	draw_rect(Rect2(0.0, gy, w, h - gy), Color("3E7CA6"), true)
	draw_rect(Rect2(0.0, gy, w, 4.0), Color("2C5C7E"), true)
	var line := Color(1, 1, 1, 0.75)
	draw_rect(Rect2(24.0, gy + 8.0, w - 48.0, h - gy - 16.0),
		Color(1, 1, 1, 0.55), false, 2.0, false)
	draw_line(Vector2(24.0, h - 12.0), Vector2(w - 24.0, h - 12.0), line, 2.0)
	LabScenery.draw_stage_vignette(self, sz)

	var span: float = maxf(float(snapshot.get("span_m", 12.0)), 1.0)
	var x_m: float = float(snapshot.get("x_m", 0.0))
	var y_m: float = float(snapshot.get("y_m", 0.0))
	var px: float = 70.0 + clampf(x_m / span, 0.0, 1.0) * (w - 120.0)
	var py: float = gy - 22.0 - clampf(y_m, 0.0, 3.0) * (h * 0.13)

	# The net, at the serving end.
	var net_x: float = 44.0
	draw_rect(Rect2(net_x, gy - 78.0, 5.0, 78.0), Color("2B3242"), true)
	draw_rect(Rect2(net_x - 4.0, gy - 82.0, 13.0, 6.0), Color("EDF2FA"), true)
	for i in 7:
		draw_line(Vector2(net_x + 5.0, gy - 76.0 + float(i) * 10.0),
			Vector2(net_x + 24.0, gy - 76.0 + float(i) * 10.0),
			Color(1, 1, 1, 0.5), 1.0)

	# The real path of the ball, sampled from the solver.
	_motion_trail(func(p: Vector2) -> Vector2:
		return Vector2(70.0 + clampf(p.x / span, 0.0, 1.0) * (w - 120.0),
			gy - 22.0 - clampf(p.y, 0.0, 3.0) * (h * 0.13)))

	RefUI.contact_shadow(self, px, gy + 4.0, 14.0, 12.0)
	LabEquipment.draw_ball(self, Vector2(px, py),
		clampf(w * 0.018, 8.0, 14.0), "tennis")

	# The racket, swung through the angle the learner chose. Its handle is
	# clamped inside the stage: at the opening position it was drawn half off
	# the left edge, over the net post.
	var angle: float = deg_to_rad(float(snapshot.get("angle_deg", 30.0)))
	var handle := Vector2(maxf(px - 52.0, 26.0), py + 14.0)
	var head := handle - Vector2(cos(angle) * 34.0, -sin(angle) * 34.0)
	draw_line(handle, head, Color("2B3242"), 5.0, true)
	draw_arc(head, 14.0, 0.0, TAU, 22, Color("C9383F"), 4.0)
	draw_arc(head, 8.0, 0.0, TAU, 18, Color("C9383F"), 1.5)
	for i in 5:
		var t: float = (float(i) + 1.0) / 6.0
		draw_line(head + Vector2(-14.0 + t * 28.0, -9.0),
			head + Vector2(-14.0 + t * 28.0, 9.0), Color(1, 1, 1, 0.35), 1.0)

	var f: float = float(snapshot.get("force_n", 0.0))
	if f > 0.0:
		RefUI.force_arrow(self, Vector2(px, py),
			Vector2(cos(angle), -sin(angle)),
			clampf(f / 400.0 * 86.0, 22.0, 86.0), Color("E8964F"),
			"F = %.0f N" % f)
	_plate(Vector2(net_x + 8.0, gy - 6.0), "incoming", HORIZONTAL_ALIGNMENT_LEFT, 10)
	# Below the formula read-out (10 px margin + its own panel), not behind it:
	# at y = 22 this plate and the stage's formula chip covered each other's
	# left halves and only the chip's tail "F · t / m" stayed readable.
	_plate(Vector2(14.0, 56.0),
		"contact time t = 0.004 s    Δv = F · t / m",
		HORIZONTAL_ALIGNMENT_LEFT, 11)
