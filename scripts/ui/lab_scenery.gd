class_name LabScenery
extends RefCounted

## The one outdoor stage every lab and every quiz scene is drawn on.
##
## =========================================================================
## WHY THIS IS A SEPARATE FILE
## =========================================================================
##
## First Law's `inertia_drawer.gd` grew a sky, a two-layer parallax skyline,
## roadside trees, a grass verge and a marked road, all hand-placed. Second Law
## then drew flat lane bands on a flat blue rectangle, and Third Law drew a
## beige floor and a brick wall. Three labs, three backgrounds, one app - which
## is exactly the "separate visual styles for each law" problem.
##
## The painters live here so all of them are literally the same code with the
## same colours, the same parallax factors and the same primitives. Second and
## Third Law call this; First Law keeps its own copy inline, untouched, because
## it is the approved benchmark and nothing about it needed to change.
##
## Everything is a pure function of three numbers - the control's size, the road
## line and how far the activity has travelled - so the same call produces the
## same picture at 800x480 and at 1280x720, and nothing can drift between two
## scenes that both asked for it.

## Deterministic scenery seed. Same value First Law uses, so the skyline is
## identical across every lab and does not reshuffle on a resize.
const SCENERY_SEED := 20240930

## Asphalt. First Law's value, kept so the three roads are the same colour.
const ROAD_FILL := Color("2E3648")
## The near edge of the asphalt, a shade darker, so the road has depth instead
## of reading as one flat rectangle of navy.
const ROAD_NEAR := Color("232A38")
const ROAD_EDGE := Color("5A6A88")
## Lane dashes: two guide lines and one centre line, same offsets First Law uses.
const DASH_GUIDE_A := 0.55
const DASH_GUIDE_B := 0.95
const DASH_CENTRE := 0.75
## Height of the measurement strip under the kerb, px.
const RULER_H := 26.0
## The smallest dash length the lane markings are allowed to shrink to, px.
const MIN_DASH_PX := 12.0
## The longest a single lane dash may be drawn, px. The playgrounds show a
## short window of track at a large pixels-per-metre scale; unbounded, a 1.5 m
## dash became a 90 px grey bar that read as debris rather than a road.
const MAX_DASH_PX := 42.0

static func _c(key: String) -> Color:
	return ThemeFactory.COLORS[key]

## Draws the whole outdoor stage. `opts` may carry:
##   show_sun    : bool  default true
##   show_trees  : bool  default true
##   show_clouds : bool  default true
##   show_dashes : bool  default true
##   verge_h_frac: float default 0.030
static func draw_world(ci: CanvasItem, sz: Vector2, road_y: float,
		travel_px: float, px_per_m: float, opts: Dictionary = {}) -> void:
	if ci == null or sz.x <= 0.0 or sz.y <= 0.0 or road_y <= 0.0:
		return
	draw_sky(ci, sz, road_y, travel_px, px_per_m, opts)
	draw_skyline(ci, sz, road_y, travel_px, px_per_m)
	if bool(opts.get("show_trees", true)):
		draw_trees(ci, sz, road_y, travel_px)
	draw_verge(ci, sz, road_y, float(opts.get("verge_h_frac", 0.030)))
	draw_road(ci, sz, road_y, travel_px, px_per_m,
		bool(opts.get("show_dashes", true)))

## The pale gradient the whole stage sits against, plus the sun and clouds.
static func draw_sky(ci: CanvasItem, sz: Vector2, road_y: float,
		travel_px: float, _px_per_m: float, opts: Dictionary = {}) -> void:
	# A soft daylight sky: muted blue overhead fading into a pale, slightly warm
	# horizon. It still belongs to the Learning Hub palette, but the saturation
	# is low enough that the stage reads as a laboratory rather than a game
	# backdrop, and the moving apparatus stays the brightest thing on screen.
	var c0 := Color("7FB4CC")
	var c1 := Color("EAF4F6")
	var strips := 22
	var strip_h: float = road_y / float(strips)
	for i in strips:
		var t: float = float(i) / float(strips - 1)
		ci.draw_rect(Rect2(0.0, float(i) * strip_h, sz.x, strip_h + 1.0),
			c0.lerp(c1, t))
	draw_mountains(ci, sz, road_y)
	if bool(opts.get("show_sun", true)):
		var sun := Vector2(sz.x * 0.84, road_y * 0.20)
		ci.draw_circle(sun, 46.0, Color(1.0, 0.90, 0.58, 0.20))
		ci.draw_circle(sun, 30.0, Color(1.0, 0.90, 0.58, 0.85))
	if bool(opts.get("show_clouds", true)):
		cloud(ci, sz, road_y, travel_px, 0.18, 0.86, 0.10)
		cloud(ci, sz, road_y, travel_px, 0.52, 1.15, 0.16)
		cloud(ci, sz, road_y, travel_px, 0.78, 0.95, 0.12)

## Two mountain ridges add depth without covering the skyline or actors.
## Three receding ridges instead of two flat wedges. The far ridge is a pale
## haze, the middle one cool, the near one green; the stack is what makes the
## sky behind the apparatus read as distance rather than as a coloured
## rectangle. All three are pure functions of the road line, so the same stage
## at any resolution keeps the same composition.
static func draw_mountains(ci: CanvasItem, sz: Vector2, road_y: float) -> void:
	var w: float = sz.x
	# A low haze band at the horizon, so the ridges do not collide with the
	# skyline in one hard edge.
	ci.draw_rect(Rect2(0.0, road_y * 0.70, w, road_y * 0.14),
		Color(0.86, 0.97, 0.98, 0.42))
	var far := PackedVector2Array([
		Vector2(0.0, road_y * 0.76), Vector2(w * 0.16, road_y * 0.64),
		Vector2(w * 0.34, road_y * 0.74), Vector2(w * 0.52, road_y * 0.58),
		Vector2(w * 0.72, road_y * 0.73), Vector2(w * 0.88, road_y * 0.62),
		Vector2(w, road_y * 0.74), Vector2(w, road_y), Vector2(0.0, road_y),
	])
	ci.draw_colored_polygon(far, Color(0.80, 0.88, 0.90, 0.58))
	# The baseline sits BELOW every ridge vertex. At 0.79 it coincided with
	# the x=0.30 vertex, and a point lying on the closing edge makes the polygon
	# degenerate, which is what produced the repeated "triangulation failed"
	# error. 0.82 keeps the silhouette identical without the coincident vertex.
	var base: float = road_y * 0.82
	var back := PackedVector2Array([
		Vector2(0.0, base), Vector2(w * 0.13, road_y * 0.66),
		Vector2(w * 0.30, road_y * 0.79), Vector2(w * 0.48, road_y * 0.61),
		Vector2(w * 0.68, road_y * 0.78), Vector2(w * 0.84, road_y * 0.65),
		Vector2(w, road_y * 0.80), Vector2(w, base),
	])
	ci.draw_colored_polygon(back, Color(0.63, 0.77, 0.80, 0.70))
	var front := PackedVector2Array([
		Vector2(0.0, road_y * 0.86), Vector2(w * 0.20, road_y * 0.74),
		Vector2(w * 0.38, road_y * 0.85), Vector2(w * 0.61, road_y * 0.72),
		Vector2(w * 0.82, road_y * 0.84), Vector2(w, road_y * 0.74),
		Vector2(w, road_y), Vector2(0.0, road_y),
	])
	ci.draw_colored_polygon(front, Color("8FAF94"))

static func cloud(ci: CanvasItem, sz: Vector2, road_y: float, travel_px: float,
		at: float, scale_f: float, speed_f: float) -> void:
	var base_y: float = road_y * 0.24
	var x: float = fposmod(sz.x * at - travel_px * speed_f, sz.x + 240.0) - 120.0
	var col := Color(1, 1, 1, 0.82)
	ci.draw_circle(Vector2(x, base_y), 17.0 * scale_f, col)
	ci.draw_circle(Vector2(x + 20.0 * scale_f, base_y - 7.0 * scale_f), 21.0 * scale_f, col)
	ci.draw_circle(Vector2(x + 42.0 * scale_f, base_y + 2.0 * scale_f), 14.0 * scale_f, col)
	ci.draw_rect(Rect2(x, base_y, 42.0 * scale_f, 17.0 * scale_f), col)

## Distant city blocks, two parallax layers. Both driven by real travel, so the
## skyline's own rate is a read-out of how fast the activity is going.
static func draw_skyline(ci: CanvasItem, sz: Vector2, road_y: float,
		travel_px: float, _px_per_m: float) -> void:
	var horizon: float = road_y - sz.y * 0.055
	_skyline_layer(ci, sz, horizon, sz.y * 0.075, 0.055, Color("A9C4CC"), 26.0, 0, travel_px)
	_skyline_layer(ci, sz, horizon, sz.y * 0.095, 0.115, Color("C1D6DC"), 34.0, 3, travel_px)

## Per-layer building templates, keyed by (min_w, seed_offset, max_h): the
## deterministic height/width/window pattern per building index never
## changes for a given max height, so it is hashed once here instead of
## ~400 sin() calls rescored every frame. Values are [h_frac, w_px,
## window_mask] with h in units of max_h and the mask over r*3+c cells.
static var _skyline_cache: Dictionary = {}


static func _skyline_layer(ci: CanvasItem, sz: Vector2, base_y: float,
		max_h: float, speed_f: float, col: Color, min_w: float,
		seed_offset: int, travel_px: float) -> void:
	var step: float = min_w * 1.75
	var offset: float = fposmod(travel_px * speed_f + float(seed_offset) * step, step)
	var cache_key: String = "%s|%d|%.1f" % [str(min_w), seed_offset, max_h]
	var templates: Array = _skyline_cache.get(cache_key, [])
	if templates.is_empty():
		for n_idx in range(-4, 80):
			var n: float = float(n_idx + seed_offset)
			var hf: float = 0.45 + 0.55 * fposmod(sin(n * 12.9898) * 43758.5453, 1.0)
			var w: float = min_w * (0.7 + 0.6 * fposmod(sin(n * 78.233) * 12345.6789, 1.0))
			var mask: int = 0
			for r in 2:
				for c in 3:
					if fposmod(sin(n * 31.0 + float(r * 7 + c * 3)) * 999.0, 1.0) > 0.55:
						mask |= 1 << (r * 3 + c)
			templates.append([hf, w, mask])
		_skyline_cache[cache_key] = templates
	var i: int = -2
	while i < int(sz.x / step) + 3:
		var t: Array = templates[i + 4]
		var h: float = max_h * float(t[0])
		var w: float = float(t[1])
		var mask: int = int(t[2])
		var n: float = float(i + seed_offset)
		var x: float = n * step - offset
		ci.draw_rect(Rect2(x, base_y - h, w, h), col)
		for r in 2:
			for c in 3:
				if mask & (1 << (r * 3 + c)):
					ci.draw_rect(Rect2(x + 4.0 + float(c) * (w / 3.4),
						base_y - h + 6.0 + float(r) * (h / 3.0), 3.0, 4.0),
						Color(1, 1, 1, 0.30))
		i += 1

## Roadside trees at the fastest parallax rate, so the near ground reads as near.
static func draw_trees(ci: CanvasItem, sz: Vector2, road_y: float,
		travel_px: float) -> void:
	var base_y: float = road_y - sz.y * 0.020
	var step: float = 238.0
	var offset: float = fposmod(travel_px * 0.42, step)
	var i: int = -2
	while i < int(sz.x / step) + 3:
		var h: float = sz.y * (0.18 + 0.07 * fposmod(
			sin(float(i) * 21.7 + float(SCENERY_SEED % 97)) * 3371.1, 1.0))
		var x: float = float(i) * step - offset
		# A shallow contact shadow grounds the trunk. Without it the roadside
		# trees looked pasted onto the horizon, which is most of what made the
		# old treatment read as cartoon scenery.
		RefUI.contact_shadow(ci, x + step * 0.5, base_y + 1.0, h * 0.20, h * 0.60)
		ci.draw_rect(Rect2(x + step * 0.5 - 2.5, base_y - h * 0.42, 5.0, h * 0.42),
			Color("6C5540"))
		ci.draw_circle(Vector2(x + step * 0.5, base_y - h * 0.62), h * 0.28,
			Color("547C5E"))
		ci.draw_circle(Vector2(x + step * 0.5 - h * 0.16, base_y - h * 0.52), h * 0.21,
			Color("618C6A"))
		ci.draw_circle(Vector2(x + step * 0.5 + h * 0.17, base_y - h * 0.54), h * 0.20,
			Color("4A7154"))
		i += 1

## A soft studio vignette for the simulation stage.
##
## Drawn AFTER the scenery and BEFORE the apparatus, it darkens only the outer
## edges and the very top/bottom of the stage. It is not a decorative filter:
## it separates the foreground apparatus from the background and gives the
## flat 2D scene a focal centre without adding a single texture or shader.
static func draw_stage_vignette(ci: CanvasItem, sz: Vector2) -> void:
	if ci == null or sz.x <= 1.0 or sz.y <= 1.0:
		return
	# Horizontal bands: 6 at each edge, alpha easing from 0 to 0.10.
	var bands := 6
	var band_h: float = sz.y * 0.055 / float(bands)
	for i in bands:
		var a: float = 0.10 * (1.0 - float(i) / float(bands))
		ci.draw_rect(Rect2(0.0, float(i) * band_h, sz.x, band_h + 1.0),
			Color(0.02, 0.05, 0.08, a))
		ci.draw_rect(Rect2(0.0, sz.y - float(i + 1) * band_h, sz.x, band_h + 1.0),
			Color(0.02, 0.05, 0.08, a))
	# Vertical edge bands, fainter, so the frame does not read as a letterbox.
	var side_w: float = sz.x * 0.06 / float(bands)
	for i in bands:
		var a2: float = 0.055 * (1.0 - float(i) / float(bands))
		ci.draw_rect(Rect2(float(i) * side_w, 0.0, side_w + 1.0, sz.y),
			Color(0.02, 0.05, 0.08, a2))
		ci.draw_rect(Rect2(sz.x - float(i + 1) * side_w, 0.0, side_w + 1.0, sz.y),
			Color(0.02, 0.05, 0.08, a2))

## Grass verge between the scenery and the asphalt. Two tones and a darker
## lip, so the ground meets the road at a believable edge instead of ending on
## a single flat green band.
static func draw_verge(ci: CanvasItem, sz: Vector2, road_y: float, h_frac: float) -> void:
	var h: float = maxf(8.0, sz.y * h_frac)
	ci.draw_rect(Rect2(0.0, road_y - h, sz.x, h), Color("7A9875"))
	ci.draw_rect(Rect2(0.0, road_y - h * 0.45, sz.x, h * 0.45),
		Color("6E8B6B"))
	ci.draw_rect(Rect2(0.0, road_y - h, sz.x, maxf(2.0, h * 0.10)),
		Color("617C60"))
	ci.draw_rect(Rect2(0.0, road_y - 2.0, sz.x, 2.0), Color(0, 0, 0, 0.16))

## Asphalt, kerb and lane markings, all displaced by real travel.
##
## The band is painted as a graded surface: a lighter strip under the kerb, the
## body of the road, a darker near edge, and a sparse deterministic grain. One
## dashed centre line sits just below the kerb instead of three stacked lines,
## because a side-on road has one lane line the learner can see - three rows of
## dashes at metre offsets read as loose bars floating on a navy field.
static func draw_road(ci: CanvasItem, sz: Vector2, road_y: float,
		travel_px: float, px_per_m: float, show_dashes: bool = true) -> void:
	draw_asphalt(ci, sz, road_y, sz.y - road_y)
	if not show_dashes:
		return
	dash_line(ci, sz, road_y, travel_px, px_per_m, DASH_CENTRE, 5.0, 1.5, 1.0,
		Color(0.96, 0.96, 0.92, 0.72))

## One line of dashes `offset_m` below the surface, scrolled by travel.
##
## The vertical offset and the dash length are clamped to a legible pixel band.
## On a playground that shows only six metres of track, an unclamped metre
## scale turns a lane dash into a 90 px slab and pushes it far below the kerb;
## those were the grey bars in the middle of the asphalt. The dash still
## scrolls with real travel, so it remains a read-out of motion - it just can
## no longer grow into scenery.
static func dash_line(ci: CanvasItem, sz: Vector2, road_y: float, travel_px: float,
		px_per_m: float, offset_m: float, width_px: float, dash_m: float,
		gap_m: float, col: Color) -> void:
	var y: float = road_y + clampf(px_per_m * offset_m, 38.0, 48.0)
	var dash_px: float = clampf(px_per_m * dash_m, MIN_DASH_PX, MAX_DASH_PX)
	var gap_px: float = maxf(dash_px * 1.15, px_per_m * gap_m)
	var period: float = dash_px + gap_px
	var scroll: float = fposmod(travel_px, period)
	var x: float = -scroll
	while x < sz.x:
		ci.draw_rect(Rect2(x, y, dash_px, width_px), col)
		x += period

## A single band of asphalt with its kerb edge. Used on its own by the Second
## Law lab, which lays one contact line per trial on the same stage.
##
## Painted in four passes - body, near-edge shade, grain, kerb - so every lab
## that asks for asphalt gets the same believable surface rather than a flat
## rectangle.
static func draw_asphalt(ci: CanvasItem, sz: Vector2, top_y: float,
		height: float) -> void:
	if height <= 0.0:
		return
	ci.draw_rect(Rect2(0.0, top_y, sz.x, height), ROAD_FILL)
	# Near edge: the asphalt darkens toward the viewer, which is the cheapest
	# honest depth cue for a side-on road.
	var near_h: float = maxf(0.0, height * 0.42)
	if near_h > 0.0:
		ci.draw_rect(Rect2(0.0, top_y + height - near_h, sz.x, near_h),
			ROAD_NEAR)
	# A lighter working band under the kerb, where the wheels actually run.
	ci.draw_rect(Rect2(0.0, top_y + 4.0, sz.x, maxf(0.0, height * 0.10)),
		Color(1, 1, 1, 0.045))
	_asphalt_grain(ci, sz, top_y, height)
	# Kerb: a light top edge with a dark shadow line under it.
	ci.draw_rect(Rect2(0.0, top_y, sz.x, 4.0), ROAD_EDGE)
	ci.draw_rect(Rect2(0.0, top_y + 4.0, sz.x, 2.0), Color(0, 0, 0, 0.18))

## Deterministic speckle in the asphalt.
##
## Static scenery: the pattern is a pure function of the pixel position, so it
## does not shimmer between frames, and it costs a fixed ~90 rects instead of a
## texture fetch. This is what stops the road reading as an empty rectangle at
## 1280x720 without adding noise the learner has to look past.
## Deterministic grain positions, hashed once: [fx, fy, w, light] per speck.
## The pattern is a pure function of the index, so recomputing 96 sin()
## hashes per frame bought nothing.
static var _grain_cache: Array = []


static func _asphalt_grain(ci: CanvasItem, sz: Vector2, top_y: float,
		height: float) -> void:
	var usable: float = height - 8.0
	if usable <= 6.0:
		return
	if _grain_cache.is_empty():
		for i in 96:
			_grain_cache.append([
				fposmod(sin(float(i) * 127.1 + 43.7) * 43758.5453, 1.0),
				fposmod(sin(float(i) * 311.7 + 17.3) * 24634.6345, 1.0),
				2.0 + fposmod(float(i) * 7.0, 4.0),
				i % 3 == 0])
	for g in _grain_cache:
		var x: float = float(g[0]) * sz.x
		var y: float = top_y + 8.0 + float(g[1]) * usable
		ci.draw_rect(Rect2(x, y, float(g[2]), 1.0),
			Color(1, 1, 1, 0.035) if bool(g[3]) else Color(0, 0, 0, 0.055))

## Distance ticks along the top of the road, labelled in metres. The Second Law
## lab uses these to make "how far did it go" a number the learner can read
## rather than a feeling. `cam_x_m` pans the grid with the follow camera; the
## default keeps the old world-anchored behaviour for callers without one.
##
## The ticks live on a translucent measurement strip under the kerb, with the
## labels inside the strip. Previously the label baseline was 19 px below the
## road line while the trial tags were drawn at 15 px, so "TRIAL A" and "5m"
## printed through each other on every supported resolution.
static func draw_distance_ticks(ci: CanvasItem, sz: Vector2, road_y: float,
		px_per_m: float, span_m: float, cam_x_m: float = 0.0) -> void:
	var band := Rect2(0.0, road_y + 6.0, sz.x, RULER_H - 6.0)
	ci.draw_rect(band, Color(0.05, 0.08, 0.14, 0.28))
	ci.draw_line(Vector2(0.0, band.end.y), Vector2(sz.x, band.end.y),
		Color(1, 1, 1, 0.10), 1.0)
	var label_every: int = 5 if px_per_m >= 12.0 else 10
	for m in int(span_m) + 1:
		var x: float = (float(m) - cam_x_m) * px_per_m
		if x < -30.0:
			continue
		if x > sz.x:
			break
		var major: bool = m % 5 == 0
		ci.draw_line(Vector2(x, road_y + 6.0),
			Vector2(x, road_y + (11.0 if major else 9.0)),
			Color(1, 1, 1, 0.30 if major else 0.16), 1.4 if major else 1.0)
		if m % label_every == 0 and x >= 10.0 and x <= sz.x - 24.0:
			ci.draw_string(ThemeFactory.font(&"bold"),
				Vector2(x + 3.0, road_y + RULER_H - 4.0), "%d m" % m,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.48))

## A flat start line on the road, for labs whose subject is "how far does it go".
static func draw_start_line(ci: CanvasItem, road_y: float, x: float, h: float) -> void:
	ci.draw_rect(Rect2(x, road_y, 3.0, h), Color(1, 1, 1, 0.55))

## A short caption plate drawn ABOVE the road line, so trial tags and other
## labels no longer print through the metre ruler. The plate is navy with a
## light edge, matching the HUD chips the learner already reads.
static func draw_road_tag(ci: CanvasItem, at: Vector2, text: String,
		color: Color = Color("EDF2FA")) -> void:
	var font := ThemeFactory.font(&"extrabold")
	var fs := 10
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var box := Rect2(at.x, at.y - float(fs) - 5.0, w + 12.0, float(fs) + 9.0)
	ci.draw_rect(box, Color(0.05, 0.09, 0.18, 0.72))
	ci.draw_rect(box, Color(1, 1, 1, 0.18), false, 1.0)
	ci.draw_string(font, Vector2(box.position.x + 6.0, at.y - 3.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)
