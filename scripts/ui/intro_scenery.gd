class_name IntroScenery
extends Control

## The layered daytime world behind the Opening title screen.
##
## =========================================================================
## WHAT IT IS
## =========================================================================
##
## The title screen is a place, not a colour: bright sky, soft clouds, three
## ranges of mountains, a treeline, a science academy and a blue foreground
## platform with gold trim. Every layer is vector geometry drawn here, so the
## scene costs no textures, no atlas and no download, and it stays crisp at
## every supported resolution.
##
## =========================================================================
## HOW IT IS LAYERED
##
##   sky gradient -> sun bloom -> clouds -> far ridge -> mid ridge -> hills
##   -> treeline -> academy -> big trees -> platform -> gold accents
##   -> the mascot's contact shadow
##
## The horizon is driven by the control's own size, so the scene fills the
## whole viewport at every aspect without being stretched: the sky grows or
## shrinks, the mountain silhouettes re-derive their ridge, and the academy is
## sized from the shorter axis rather than from a fixed pixel width.
##
## =========================================================================
## MOTION
##
## Only the clouds drift. The drift is slow (a few pixels a second) and is
## gated by `Quality.should_animate`, so the Animations switch and the LOW
## quality preset both stop it. Nothing here can swallow a tap: the control is
## MOUSE_FILTER_IGNORE.

## Sky ramp. The reference is a vivid midday blue fading to a pale horizon.
const SKY_TOP := Color("#1A6FCB")
const SKY_MID := Color("#4FA3E6")
const SKY_HORIZON := Color("#A8DCF8")

## Cloud seed list, in fractions of the viewport. `v` is drift in viewport
## widths per second, so the motion scales with the screen instead of racing
## on a tablet.
const CLOUDS := [
	{"x": 0.09, "y": 0.15, "s": 1.10, "v": 0.0045},
	{"x": 0.34, "y": 0.075, "s": 0.72, "v": 0.0032},
	{"x": 0.58, "y": 0.19, "s": 0.95, "v": 0.0055},
	{"x": 0.79, "y": 0.10, "s": 0.80, "v": 0.0038},
	{"x": 0.94, "y": 0.24, "s": 1.05, "v": 0.0048},
	{"x": 0.21, "y": 0.30, "s": 0.55, "v": 0.0060},
]

var _t: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)
	set_process(true)

func _process(delta: float) -> void:
	if not Quality.should_animate(self):
		return
	_t += delta
	queue_redraw()

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 80.0 or h < 60.0:
		return
	var k: float = h / 720.0
	var platform_y: float = h * 0.775

	_sky(w, h)
	_sun(Vector2(w * 0.13, h * 0.16), h)
	_clouds(w, h)
	_ridge(w, h, h * 0.742, h * 0.30, Color("#7DBBEC"), 0.0, 0.9, Color("#B7DFF8"))
	_ridge(w, h, h * 0.752, h * 0.20, Color("#5FA3DD"), 2.6, 1.3, Color("#9BCDF0"))
	_hills(w, h, platform_y, Color("#4C8FC9"))
	_treeline(w, h, platform_y, k)
	_academy(w, h, platform_y, k)
	_foreground_trees(w, h, platform_y, k)
	_big_tree(Vector2(w * 0.972, platform_y + h * 0.01), h * 0.30, k)
	_platform(w, h, platform_y, k)
	_mascot_shadow(w, h, k)
	_corner_canopy(Vector2(w * 0.055, h * 0.005), h * 0.115, k)

# ------------------------------------------------------------------ sky

func _sky(w: float, h: float) -> void:
	var strips: int = 48
	var bottom: float = h * 0.80
	var sh: float = bottom / float(strips)
	for i in strips:
		var t: float = float(i) / float(strips - 1)
		var col: Color = SKY_TOP.lerp(SKY_MID, t * 1.7) if t < 0.588 \
			else SKY_MID.lerp(SKY_HORIZON, (t - 0.588) / 0.412)
		draw_rect(Rect2(0.0, float(i) * sh, w, sh + 1.0), col)
	# Everything below the platform is filled by the platform itself.
	draw_rect(Rect2(0.0, bottom, w, h - bottom + 1.0), SKY_HORIZON)

func _sun(c: Vector2, h: float) -> void:
	var r: float = h * 0.052
	for i in 5:
		draw_circle(c, r * (1.9 - float(i) * 0.22), Color(1.0, 0.97, 0.84, 0.035))
	draw_circle(c, r, Color(1.0, 0.98, 0.90, 0.55))

func _clouds(w: float, h: float) -> void:
	var unit: float = h * 0.038
	for c in CLOUDS:
		var x: float = fmod(float(c.x) * w + _t * float(c.v) * w + w * 0.30,
			w + unit * 30.0) - unit * 14.0
		var y: float = float(c.y) * h
		_cloud(Vector2(x, y), float(c.s) * unit)

## One soft cloud: a shaded underside, a white body, and a lighter crown.
func _cloud(c: Vector2, r: float) -> void:
	var shade := Color("#BBDDF4")
	var body := Color("#F4FBFF")
	var crown := Color("#FFFFFF")
	# Shadow pass, sitting a few pixels low and right.
	_puff(c + Vector2(r * 0.16, r * 0.30), r, shade)
	# Body.
	_puff(c, r, body)
	# Crown: the top-left lobes catch the light.
	draw_circle(c + Vector2(-r * 0.42, -r * 0.62), r * 0.78, crown)
	draw_circle(c + Vector2(r * 0.10, -r * 0.98), r * 0.66, crown)
	draw_circle(c + Vector2(r * 0.70, -r * 0.55), r * 0.56, crown)

func _puff(c: Vector2, r: float, col: Color) -> void:
	draw_circle(c + Vector2(-r * 1.15, r * 0.28), r * 0.72, col)
	draw_circle(c + Vector2(-r * 0.55, -r * 0.10), r * 0.95, col)
	draw_circle(c + Vector2(r * 0.25, -r * 0.24), r * 1.05, col)
	draw_circle(c + Vector2(r * 1.0, r * 0.12), r * 0.78, col)
	draw_rect(Rect2(c.x - r * 1.5, c.y + r * 0.18, r * 2.8, r * 0.62), col)

# ------------------------------------------------------------------ land

## A mountain range built from a deterministic ridge formula, with a light
## rim along the crest so it reads as layered air rather than a flat cut-out.
func _ridge(w: float, h: float, base_y: float, peak: float, col: Color,
		phase: float, freq: float, rim: Color) -> void:
	var steps: int = 26
	var pts := PackedVector2Array()
	pts.append(Vector2(-4.0, base_y))
	for i in steps + 1:
		var x: float = -4.0 + (w + 8.0) * float(i) / float(steps)
		var n: float = 0.55 + 0.28 * sin(float(i) * freq + phase) \
			+ 0.17 * sin(float(i) * 0.41 + phase * 1.9)
		pts.append(Vector2(x, base_y - peak * clampf(n, 0.0, 1.0)))
	pts.append(Vector2(w + 4.0, base_y))
	draw_colored_polygon(pts, col)
	# The crest rim, skipping the two closing base points.
	var crest := PackedVector2Array()
	for i in range(1, pts.size() - 1):
		crest.append(pts[i])
	draw_polyline(crest, Color(rim, 0.55), maxf(1.0, h * 0.0035), true)

## The soft green-blue hills at the foot of the mountains.
func _hills(w: float, h: float, base_y: float, col: Color) -> void:
	var pts := PackedVector2Array()
	pts.append(Vector2(-4.0, base_y + 2.0))
	var steps: int = 20
	for i in steps + 1:
		var x: float = -4.0 + (w + 8.0) * float(i) / float(steps)
		var n: float = 0.5 + 0.5 * sin(float(i) * 0.72 + 1.4)
		pts.append(Vector2(x, base_y - h * 0.055 * n))
	pts.append(Vector2(w + 4.0, base_y + 2.0))
	draw_colored_polygon(pts, col)

func _treeline(w: float, h: float, base_y: float, k: float) -> void:
	var count: int = 15
	for i in count:
		var t: float = (float(i) + 0.5) / float(count)
		var x: float = w * t + sin(float(i) * 2.3) * w * 0.012
		var th: float = h * (0.075 + 0.026 * absf(sin(float(i) * 1.7)))
		if absf(t - 0.5) < 0.16:
			th *= 0.70
		_tree(Vector2(x, base_y + 2.0), th, Color("#2F7A48"),
			Color("#3E9A5C"), Color("#6FC27E"), k)

func _tree(base: Vector2, th: float, dark: Color, mid: Color,
		light: Color, k: float) -> void:
	var trunk_w: float = maxf(2.0, th * 0.10)
	draw_rect(Rect2(base.x - trunk_w * 0.5, base.y - th * 0.52,
		trunk_w, th * 0.52), Color("#6F4A2D"))
	var r: float = th * 0.30
	draw_circle(base + Vector2(-th * 0.17, -th * 0.52), r * 0.92, dark)
	draw_circle(base + Vector2(th * 0.18, -th * 0.54), r * 0.86, dark)
	draw_circle(base + Vector2(0.0, -th * 0.70), r, mid)
	draw_circle(base + Vector2(-th * 0.07, -th * 0.78), r * 0.60, light)
	# A quiet warm rim on the sunlit side.
	draw_arc(base + Vector2(0.0, -th * 0.70), r * 0.98,
		deg_to_rad(196.0), deg_to_rad(330.0), 14, Color(1.0, 1.0, 0.85, 0.16),
		maxf(1.0, th * 0.014), true)

## A larger foreground tree, used at the edges of the frame for depth.
## Trees standing in front of the academy's wings, framing the central block.
## These are what turn a pale façade into a building set in a park.
func _foreground_trees(w: float, h: float, platform_y: float, k: float) -> void:
	var spots := [
		[0.318, 0.105, 0], [0.392, 0.125, 1],
		[0.608, 0.118, 2], [0.682, 0.100, 3],
	]
	for spot in spots:
		var x: float = w * float(spot[0])
		var th: float = h * float(spot[1])
		_tree(Vector2(x, platform_y + h * 0.006), th, Color("#2C7444"),
			Color("#429D5C"), Color("#7BCB88"), k)

## A leafy bough overhanging the top-left corner. It has no trunk: the frame
## cuts the tree, the way the reference's foreground foliage does.
func _corner_canopy(c: Vector2, r: float, k: float) -> void:
	draw_circle(c + Vector2(-r * 0.15, r * 0.15), r * 1.15, Color("#276B3E"))
	draw_circle(c + Vector2(r * 0.72, r * 0.30), r * 0.80, Color("#2C7444"))
	draw_circle(c + Vector2(r * 0.18, -r * 0.50), r * 0.86, Color("#2F7C48"))
	draw_circle(c + Vector2(-r * 0.62, r * 0.52), r * 0.62, Color("#225F38"))
	draw_circle(c + Vector2(r * 0.44, -r * 0.62), r * 0.52, Color("#4AA463"))
	draw_circle(c + Vector2(r * 0.02, r * 0.10), r * 0.50, Color("#3D9558"))

func _big_tree(base: Vector2, th: float, k: float) -> void:
	var trunk_w: float = maxf(4.0, th * 0.055)
	draw_colored_polygon(PackedVector2Array([
		base + Vector2(-trunk_w, 0.0),
		base + Vector2(trunk_w, 0.0),
		base + Vector2(trunk_w * 0.45, -th * 0.62),
		base + Vector2(-trunk_w * 0.55, -th * 0.62),
	]), Color("#6B4528"))
	_tree(Vector2(base.x, base.y - th * 0.48), th * 0.72,
		Color("#2C7444"), Color("#3F9959"), Color("#74C983"), k)

# ------------------------------------------------------------------ academy

## The science academy: a pale neoclassical block with a pediment, an atom
## emblem, columns, tall windows, a lit doorway and a flight of steps.
##
## Everything is measured from `bw` (the building width), so the façade keeps
## its proportions on a phone and on an ultrawide frame alike.
func _academy(w: float, h: float, platform_y: float, k: float) -> void:
	var bw: float = minf(w * 0.330, h * 0.70)
	var bh: float = bw * 0.44
	var cx: float = w * 0.5
	var base_y: float = platform_y + bh * 0.03
	var body_top: float = base_y - bh * 0.60

	var face := Color("#E4F1FD")
	var shade := Color("#A9C9E6")
	var wing := Color("#CFE4F6")
	var trim := Color("#7FAED9")
	var ink := Color("#1F4C7A")
	var glass := Color("#5B9BD5")

	# ---- side wings --------------------------------------------------
	for side in [-1.0, 1.0]:
		var wx0: float = cx + side * bw * 0.50 - (bw * 0.22 if side > 0.0 else 0.0)
		var wr0 := Rect2(wx0, base_y - bh * 0.42, bw * 0.22, bh * 0.42)
		draw_rect(wr0, wing if side < 0.0 else wing.darkened(0.05))
		draw_rect(Rect2(wr0.position, Vector2(wr0.size.x, bh * 0.024)),
			trim)
		draw_rect(Rect2(wr0.position.x, wr0.position.y, maxf(1.0, bw * 0.004),
			wr0.size.y), Color(ink, 0.22))
		# Two framed windows per wing.
		var wx: float = cx + side * bw * 0.39
		for row in 2:
			_window(Rect2(wx - bw * 0.048,
				base_y - bh * 0.345 + float(row) * bh * 0.145,
				bw * 0.096, bh * 0.095), glass, trim)

	# ---- dome behind the pediment -----------------------------------
	draw_circle(Vector2(cx, body_top - bh * 0.07), bw * 0.098, Color("#7FAAD2"))
	draw_circle(Vector2(cx, body_top - bh * 0.078), bw * 0.086, Color("#C6E0F4"))
	draw_rect(Rect2(cx - bw * 0.10, body_top - bh * 0.07, bw * 0.20, bh * 0.07),
		Color("#C6E0F4"))
	draw_rect(Rect2(cx - bw * 0.31, body_top - bh * 0.012, bw * 0.62, bh * 0.012),
		Color("#6A9CC8"))

	# ---- centre block -----------------------------------------------
	draw_rect(Rect2(cx - bw * 0.31, body_top, bw * 0.62, base_y - body_top), face)
	draw_rect(Rect2(cx + bw * 0.15, body_top, bw * 0.16, base_y - body_top), shade)
	# Cornice: a blue crown between the roof and the columns.
	draw_rect(Rect2(cx - bw * 0.31, body_top, bw * 0.62, bh * 0.030), trim)
	draw_rect(Rect2(cx - bw * 0.31, body_top + bh * 0.030, bw * 0.62, bh * 0.007),
		Color("#5E92C1"))
	# Keylines, so the pale block separates from the pale mountains.
	for side in [-1.0, 1.0]:
		draw_line(Vector2(cx + side * bw * 0.31, body_top),
			Vector2(cx + side * bw * 0.31, base_y),
			Color(ink, 0.28), maxf(1.0, bw * 0.004), true)

	# ---- windows between the columns --------------------------------
	var col_top: float = body_top + bh * 0.115
	for x_t in [-0.20, -0.12, 0.0, 0.12, 0.20]:
		var wx2: float = cx + bw * float(x_t)
		_window(Rect2(wx2 - bw * 0.028, col_top + bh * 0.010,
			bw * 0.056, bh * 0.165), glass, trim)

	# ---- columns: six, with a wide central bay for the doorway -----
	var col_w: float = bw * 0.034
	var col_h: float = base_y - bh * 0.085 - col_top
	for side in [-1.0, 1.0]:
		for i in 3:
			var x: float = cx + side * bw * (0.080 + float(i) * 0.080) \
				- col_w * 0.5
			draw_rect(Rect2(x, col_top, col_w, col_h), Color("#FBFDFF"))
			draw_rect(Rect2(x + col_w * 0.56, col_top, col_w * 0.44, col_h),
				Color("#A9C9E6"))
			draw_rect(Rect2(x - col_w * 0.20, col_top - bh * 0.017,
				col_w * 1.40, bh * 0.017), Color("#E3F0FB"))
			draw_rect(Rect2(x - col_w * 0.20, col_top + col_h,
				col_w * 1.40, bh * 0.017), Color("#A9C9E6"))
	# The architrave the columns carry.
	draw_rect(Rect2(cx - bw * 0.30, col_top - bh * 0.032,
		bw * 0.60, bh * 0.015), Color("#8FBADF"))

	# ---- central doorway --------------------------------------------
	draw_rect(Rect2(cx - bw * 0.065, base_y - bh * 0.245,
		bw * 0.130, bh * 0.245), Color("#0F3F70"))
	draw_rect(Rect2(cx - bw * 0.054, base_y - bh * 0.232,
		bw * 0.108, bh * 0.232), Color("#F2BE4C"))
	draw_rect(Rect2(cx - bw * 0.045, base_y - bh * 0.218,
		bw * 0.090, bh * 0.218), Color("#FFDF92"))
	draw_line(Vector2(cx, base_y - bh * 0.215), Vector2(cx, base_y),
		Color("#C58F2D"), maxf(1.0, bw * 0.004), true)

	# ---- plinth and steps -------------------------------------------
	draw_rect(Rect2(cx - bw * 0.325, base_y - bh * 0.022,
		bw * 0.65, bh * 0.022), Color("#8FBADF"))
	for i in 3:
		var sw: float = bw * (0.42 + float(i) * 0.050)
		draw_rect(Rect2(cx - sw * 0.5, base_y - bh * 0.010 + float(i) * bh * 0.022,
			sw, bh * 0.022), Color("#E4F0FB") if i % 2 == 0 else Color("#C7DDF0"))

	# ---- pediment ----------------------------------------------------
	var ped := PackedVector2Array([
		Vector2(cx - bw * 0.365, body_top),
		Vector2(cx, body_top - bh * 0.245),
		Vector2(cx + bw * 0.365, body_top),
	])
	draw_colored_polygon(ped, Color("#F4FAFF"))
	# Tympanum, inset one step, so the pediment has depth.
	var inner := PackedVector2Array([
		Vector2(cx - bw * 0.285, body_top - bh * 0.022),
		Vector2(cx, body_top - bh * 0.200),
		Vector2(cx + bw * 0.285, body_top - bh * 0.022),
	])
	draw_colored_polygon(inner, Color("#C9E2F6"))
	draw_polyline(PackedVector2Array([
		ped[0], ped[1], ped[2], ped[0],
	]), trim, maxf(1.0, bw * 0.008), true)
	draw_polyline(PackedVector2Array([inner[0], inner[1], inner[2]]),
		Color("#6FA0CC"), maxf(1.0, bw * 0.004), true)
	# A gold bead along the raking edge, the building's own gold accent.
	draw_line(ped[0].lerp(ped[1], 0.10), ped[0].lerp(ped[1], 0.62),
		Color(0.94, 0.75, 0.31, 0.85), maxf(1.0, bw * 0.004), true)
	draw_line(ped[2].lerp(ped[1], 0.10), ped[2].lerp(ped[1], 0.62),
		Color(0.94, 0.75, 0.31, 0.85), maxf(1.0, bw * 0.004), true)

	# ---- atom emblem -------------------------------------------------
	var ec := Vector2(cx, body_top - bh * 0.078)
	var er: float = bw * 0.042
	draw_circle(ec, er * 1.45, Color("#FFFFFF"))
	draw_arc(ec, er * 1.45, 0.0, TAU, 40, Color("#9FC7E6"),
		maxf(1.0, bw * 0.005), true)
	for i in 3:
		var a: float = PI * float(i) / 3.0
		var pts := PackedVector2Array()
		for s in 21:
			var t2: float = TAU * float(s) / 20.0
			var p := Vector2(cos(t2) * er, sin(t2) * er * 0.40)
			pts.append(ec + Vector2(p.x * cos(a) - p.y * sin(a),
				p.x * sin(a) + p.y * cos(a)))
		draw_polyline(pts, Color("#2C78B8"), maxf(1.0, bw * 0.004), true)
	draw_circle(ec, maxf(1.4, er * 0.28), Color("#F5B93F"))

## One framed window: glass, a lit upper pane and a pale frame.
func _window(r: Rect2, glass: Color, trim: Color) -> void:
	draw_rect(r.grow(maxf(1.0, r.size.y * 0.10)), trim)
	draw_rect(r, glass)
	draw_rect(Rect2(r.position, Vector2(r.size.x, r.size.y * 0.42)),
		glass.lightened(0.24))
	draw_line(Vector2(r.position.x + r.size.x * 0.5, r.position.y),
		Vector2(r.position.x + r.size.x * 0.5, r.end.y),
		Color(0.86, 0.94, 1.0, 0.55), maxf(1.0, r.size.y * 0.06), true)

# ------------------------------------------------------------------ platform

func _platform(w: float, h: float, platform_y: float, k: float) -> void:
	var strips: int = 18
	var sh: float = (h - platform_y) / float(strips)
	for i in strips:
		var t: float = float(i) / float(strips - 1)
		var col: Color = Color("#1B6FBE").lerp(Color("#0A3D75"), t)
		draw_rect(Rect2(0.0, platform_y + float(i) * sh, w, sh + 1.0), col)
	# Gold trim along the top edge, with a navy shadow beneath it.
	draw_rect(Rect2(0.0, platform_y - h * 0.004, w, h * 0.008), Color("#F3BE49"))
	draw_rect(Rect2(0.0, platform_y + h * 0.004, w, h * 0.004),
		Color("#0A2E55", 0.45))
	# Soft light band, so the platform is a surface rather than a fill.
	draw_rect(Rect2(0.0, platform_y + h * 0.045, w, h * 0.006),
		Color(1.0, 1.0, 1.0, 0.06))

	# Gold chevrons flanking the START plate.
	var cy: float = h * 0.792
	for side in [-1.0, 1.0]:
		for i in 2:
			var x: float = w * (0.5 + side * (0.205 + float(i) * 0.030))
			var arm: float = h * 0.045
			var thick: float = maxf(2.0, h * 0.006)
			# Chevrons point IN at the plate from both sides.
			var apex_x: float = x - side * arm * 0.30
			var tail_x: float = x + side * arm * 0.55
			draw_line(Vector2(tail_x, cy - arm), Vector2(apex_x, cy),
				Color(0.98, 0.79, 0.33, 0.55), thick, true)
			draw_line(Vector2(apex_x, cy), Vector2(tail_x, cy + arm),
				Color(0.98, 0.79, 0.33, 0.55), thick, true)

	# Subtle gold corner trim at the lower right, like a game frame.
	var gx: float = w * 0.955
	var gy: float = h * 0.885
	draw_line(Vector2(gx, h), Vector2(w, gy),
		Color(0.98, 0.80, 0.35, 0.75), maxf(2.0, h * 0.006), true)
	draw_line(Vector2(gx + w * 0.018, h), Vector2(w, gy - h * 0.022),
		Color(0.98, 0.80, 0.35, 0.30), maxf(1.0, h * 0.003), true)

func _mascot_shadow(w: float, h: float, k: float) -> void:
	var c := Vector2(w * 0.165, h * 0.982)
	var rx: float = w * 0.105
	var ry: float = h * 0.014
	var pts := PackedVector2Array()
	for i in 26:
		var a: float = TAU * float(i) / 26.0
		pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
	draw_colored_polygon(pts, Color(0.02, 0.10, 0.22, 0.30))
