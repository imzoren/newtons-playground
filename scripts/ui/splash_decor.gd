class_name SplashDecor
extends Control

## The night-lab dressing around the intro: the branch and leaves upper-left,
## the telescope and book stack lower-left, the chalkboard upper-right and the
## labelled Motion / Force / Energy volumes lower-right.
##
## =========================================================================
## AUTHORED FROM THE SAME TOKENS AS THE REST OF THE APP
## =========================================================================
##
## Every prop is vector geometry, so the intro needs no new art, no atlas and
## no download, and the props stay crisp at 720p, 1080p and on a small phone.
## The palette is the requested night-science set: deep navy, ocean blue,
## golden yellow, soft white and light cyan, with the chalkboard deliberately
## kept a muted green-black so the cream chalk reads at a glance.
##
## The decor is static. The life in the scene comes from Newton, the halo and
## the title, and a still environment is what lets those read. It is drawn
## behind Newton and takes no input.
##
## Portrait frames get a smaller, corner-hugging arrangement instead of the
## landscape wing layout; the scene is landscape-first but must not fall apart
## if the frame is tall.

const NAVY_DEEP := Color("081B29")
const NAVY := Color("102F46")
const OCEAN := Color("1D506C")
const GOLD := Color("FFC247")
const GOLD_DEEP := Color("C9973F")
const CREAM := Color("FFF9E9")
const CYAN := Color("75DDF5")
const WOOD := Color("7A4E1C")
const WOOD_LIGHT := Color("C08B3A")
const BOARD := Color("0F3436")
const BRANCH := Color("143B38")
const LEAF := Color("1E5148")
const LEAF_LIT := Color("2F6E5C")

var portrait: bool = false

var _font: Font
var _font_bold: Font


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_font = ThemeFactory.font(&"black")
	_font_bold = ThemeFactory.font(&"bold")
	resized.connect(queue_redraw)


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 60.0 or h < 60.0:
		return
	var s: float = clampf(minf(w / 1280.0, h / 720.0), 0.46, 1.9)
	if portrait:
		_draw_portrait(w, h, s)
	else:
		_draw_landscape(w, h, s)


func _draw_landscape(w: float, h: float, s: float) -> void:
	# Upper-left branch reaching in over the sky.
	_draw_branch(Rect2(-w * 0.01, -h * 0.045, w * 0.235, h * 0.245), s)
	# Lower-left: telescope on its tripod, a small stack of books at its foot.
	_draw_left_books(Rect2(w * 0.030, h * 0.855, w * 0.165, h * 0.110), s)
	_draw_telescope(Rect2(w * 0.025, h * 0.600, w * 0.195, h * 0.390), s)
	# Upper-right: the F = ma chalkboard.
	_draw_chalkboard(Rect2(w * 0.795, h * 0.205, w * 0.180, h * 0.265), s)
	# Lower-right: the labelled volumes.
	_draw_book_stack(Rect2(w * 0.800, h * 0.690, w * 0.180, h * 0.290), s, true)


func _draw_portrait(w: float, h: float, s: float) -> void:
	# Portrait props are keyed to the frame width instead of the smaller of the
	# two axes: using `s` directly makes the telescope and volumes vanish into
	# the corners on a tall phone.
	var ps: float = clampf(s * 1.25, 0.55, 1.25)
	# Keep the top edge to the title: only a clipped corner of branch.
	_draw_branch(Rect2(-w * 0.02, -h * 0.018, w * 0.300, h * 0.088), ps)
	# The board sits below the ribbon and above Newton.
	_draw_chalkboard(Rect2(w * 0.640, h * 0.298, w * 0.310, h * 0.120), ps)
	# The telescope and volumes hug the bottom corners, clear of the loader.
	_draw_left_books(Rect2(w * 0.020, h * 0.760, w * 0.200, h * 0.080), ps)
	_draw_telescope(Rect2(w * 0.020, h * 0.700, w * 0.250, h * 0.215), ps)
	_draw_book_stack(Rect2(w * 0.740, h * 0.815, w * 0.240, h * 0.135), ps, true)


# ------------------------------------------------------------------ branch

func _draw_branch(area: Rect2, s: float) -> void:
	var x: float = area.position.x
	var y: float = area.position.y
	var w: float = area.size.x
	var h: float = area.size.y
	var main := PackedVector2Array([
		Vector2(x, y + h * 0.28),
		Vector2(x + w * 0.18, y + h * 0.30),
		Vector2(x + w * 0.36, y + h * 0.22),
		Vector2(x + w * 0.54, y + h * 0.26),
		Vector2(x + w * 0.74, y + h * 0.17),
		Vector2(x + w * 0.96, y + h * 0.22),
	])
	var lower := PackedVector2Array([
		Vector2(x + w * 0.18, y + h * 0.30),
		Vector2(x + w * 0.30, y + h * 0.48),
		Vector2(x + w * 0.40, y + h * 0.66),
	])
	# Trunk first, then a narrower lit core, so the branch has a soft rim.
	draw_polyline(main, Color(BRANCH, 0.96), maxf(5.0, 13.0 * s), true)
	draw_polyline(main, Color(LEAF, 0.65), maxf(2.0, 5.0 * s), true)
	draw_polyline(lower, Color(BRANCH, 0.90), maxf(4.0, 8.0 * s), true)
	draw_polyline(lower, Color(LEAF, 0.55), maxf(1.5, 3.0 * s), true)

	# Leaves are small ellipses with a lit inner leaf. Cluster them at the
	# branch tips and along the upper edge, not uniformly, so it reads organic.
	var clusters := [
		Vector2(x + w * 0.20, y + h * 0.24), Vector2(x + w * 0.29, y + h * 0.34),
		Vector2(x + w * 0.42, y + h * 0.17), Vector2(x + w * 0.53, y + h * 0.20),
		Vector2(x + w * 0.61, y + h * 0.30), Vector2(x + w * 0.74, y + h * 0.11),
		Vector2(x + w * 0.84, y + h * 0.16), Vector2(x + w * 0.94, y + h * 0.14),
		Vector2(x + w * 0.39, y + h * 0.55), Vector2(x + w * 0.42, y + h * 0.72),
	]
	var leaf_w: float = maxf(4.0, w * 0.032)
	var leaf_h: float = maxf(2.4, h * 0.040)
	for i in clusters.size():
		var c: Vector2 = clusters[i]
		var rot: float = float(i) * 0.7
		var tint: Color = LEAF.lerp(LEAF_LIT, 0.20 + 0.60 * float(i % 3) / 2.0)
		_leaf(c + Vector2(leaf_w * 0.30, 0.0), leaf_w, leaf_h, rot + 0.5, tint)
		_leaf(c + Vector2(-leaf_w * 0.25, -leaf_h * 0.60), leaf_w * 0.86,
			leaf_h * 0.80, rot - 0.7, tint.darkened(0.10))
		_leaf(c + Vector2(leaf_w * 0.10, -leaf_h * 1.10), leaf_w * 0.70,
			leaf_h * 0.66, rot + 1.2, tint.darkened(0.18))


func _leaf(center: Vector2, rx: float, ry: float, rot: float,
		tint: Color) -> void:
	draw_set_transform(center, rot, Vector2(rx, ry))
	draw_circle(Vector2.ZERO, 1.0, Color(tint, 0.95))
	# The lit edge, a smaller leaf nudged toward the upper-left.
	draw_circle(Vector2(-0.24, -0.28), 0.58, Color(LEAF_LIT, 0.55))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ------------------------------------------------------------------ telescope

func _draw_telescope(area: Rect2, s: float) -> void:
	var pivot := area.position + Vector2(area.size.x * 0.54, area.size.y * 0.40)
	var ground_y: float = area.position.y + area.size.y * 0.94

	# Ground shadow, a flattened ellipse.
	_ellipse(Vector2(pivot.x, ground_y + 4.0 * s), area.size.x * 0.36,
		7.0 * s, Color(0.01, 0.04, 0.07, 0.34))

	# Tripod: dark brass limbs with a lit core line.
	var feet := [
		Vector2(area.position.x + area.size.x * 0.10, ground_y),
		Vector2(pivot.x + 2.0 * s, ground_y + 2.0 * s),
		Vector2(area.position.x + area.size.x * 0.88, ground_y),
	]
	for foot in feet:
		draw_line(pivot, foot, Color(WOOD, 0.96), maxf(4.0, 7.0 * s), true)
		draw_line(pivot, foot, Color(WOOD_LIGHT, 0.75), maxf(1.5, 2.6 * s), true)
	draw_circle(pivot, maxf(3.5, 6.0 * s), Color(GOLD_DEEP))
	draw_circle(pivot, maxf(1.6, 2.6 * s), Color(GOLD))

	# The tube, rotated up and to the right.
	var angle: float = -0.52  # -30 degrees
	draw_set_transform(pivot, angle, Vector2.ONE)
	var length: float = area.size.x * 0.74
	var r: float = maxf(6.0, 12.0 * s)
	draw_rect(Rect2(0.0, -r, length, r * 2.0), NAVY)
	draw_rect(Rect2(0.0, -r, length, r * 0.42), OCEAN.lightened(0.10))
	draw_rect(Rect2(0.0, r * 0.62, length, r * 0.38), Color(NAVY_DEEP, 0.85))
	# Bands and the objective ring.
	for f in [0.20, 0.45, 0.69]:
		draw_rect(Rect2(length * float(f), -r * 1.10, maxf(2.0, r * 0.30),
			r * 2.20), Color(GOLD_DEEP))
	draw_rect(Rect2(length - r * 0.72, -r * 1.42, r * 1.50, r * 2.84),
		Color(GOLD))
	draw_rect(Rect2(length - r * 0.52, -r * 1.20, r * 0.42, r * 2.40),
		Color(GOLD_DEEP))
	# The lens: night glass with a cyan catchlight.
	draw_circle(Vector2(length + r * 0.18, 0.0), r * 1.24, Color("071823"))
	draw_circle(Vector2(length + r * 0.18, 0.0), r * 0.94, Color("2A6076"))
	draw_circle(Vector2(length + r * 0.18, 0.0), r * 0.58, Color("173B4D"))
	draw_circle(Vector2(length + r * 0.18, -r * 0.30), r * 0.22,
		Color(CYAN, 0.72))
	# Eyepiece at the near end.
	draw_circle(Vector2(-r * 0.52, 0.0), r * 0.86, Color(GOLD))
	draw_circle(Vector2(-r * 0.52, 0.0), r * 0.48, Color(NAVY_DEEP))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# A soft glint along the top of the tube.
	var glint_start := pivot + Vector2(-8.0 * s, -r * 0.6).rotated(angle)
	var glint_end := pivot + Vector2(length * 0.72, -r * 0.6).rotated(angle)
	draw_line(glint_start, glint_end, Color(CREAM, 0.16),
		maxf(1.0, 1.6 * s), true)


func _draw_left_books(area: Rect2, s: float) -> void:
	# A small, unlabelled stack under the telescope. It gives the telescope a
	# desk to stand on without competing with the labelled volumes on the right.
	var bw: float = area.size.x * 0.82
	var bh: float = maxf(8.0, area.size.y * 0.26)
	var x: float = area.position.x + area.size.x * 0.06
	var base: float = area.position.y + area.size.y * 0.98
	var rows := [
		{"c": Color("1F6F73"), "e": Color("124A4D"), "dx": 0.00},
		{"c": Color("173A55"), "e": Color("0D2539"), "dx": 0.035},
		{"c": Color("C9973F"), "e": Color("8A5E26"), "dx": 0.010},
	]
	for i in rows.size():
		var row: Dictionary = rows[i]
		var bx: float = x + area.size.x * float(row["dx"])
		var by: float = base - bh * float(i + 1) - 2.0 * s
		draw_rect(Rect2(bx + 5.0 * s, by - 1.5 * s, bw, bh),
			Color(CREAM, 0.82))
		draw_rect(Rect2(bx, by, bw, bh), row["c"])
		draw_rect(Rect2(bx, by, maxf(3.0, 5.0 * s), bh), row["e"])
		draw_line(Vector2(bx, by + 1.0 * s), Vector2(bx + bw, by + 1.0 * s),
			Color(CREAM, 0.22), maxf(1.0, 1.2 * s), true)


# ------------------------------------------------------------------ chalkboard

func _draw_chalkboard(rect: Rect2, s: float) -> void:
	var frame: float = maxf(4.0, 7.0 * s)
	# Cast shadow, then the timber outer frame, then the golden lip.
	draw_rect(Rect2(rect.position + Vector2(5.0, 7.0) * s, rect.size),
		Color(0.01, 0.04, 0.07, 0.34))
	draw_rect(rect, Color("5C3D17"))
	draw_rect(rect.grow(-frame * 0.55), GOLD_DEEP)
	var face: Rect2 = rect.grow(-frame)
	draw_rect(face, BOARD)
	# Two faint chalk washes across the slate.
	draw_rect(Rect2(face.position, Vector2(face.size.x, face.size.y * 0.42)),
		Color(CREAM, 0.020))
	draw_rect(Rect2(face.position.x, face.position.y + face.size.y * 0.66,
		face.size.x, face.size.y * 0.12), Color(CREAM, 0.014))

	# The formula, centred, with a chalk shadow underneath. The point size is
	# fitted to the slate: a narrow board must shrink the formula rather than
	# let it run out through the frame.
	var fs: int = int(clampf(face.size.y * 0.34, 12.0, 96.0))
	var formula := "F = ma"
	var tw: float = _font.get_string_size(formula, HORIZONTAL_ALIGNMENT_LEFT,
		-1, fs).x
	var fit_w: float = face.size.x * 0.82
	while fs > 11 and tw > fit_w:
		fs -= 1
		tw = _font.get_string_size(formula, HORIZONTAL_ALIGNMENT_LEFT,
			-1, fs).x
	var fx: float = face.position.x + (face.size.x - tw) * 0.5
	var fy: float = face.position.y + face.size.y * 0.55
	draw_string(_font, Vector2(fx + 2.0 * s, fy + 2.0 * s), formula,
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, Color(0.0, 0.0, 0.0, 0.34))
	draw_string(_font, Vector2(fx, fy), formula,
		HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs, Color(CREAM, 0.94))

	# Underline and a little chalk dust.
	var ly: float = fy + face.size.y * 0.10
	draw_line(Vector2(face.position.x + face.size.x * 0.22, ly),
		Vector2(face.position.x + face.size.x * 0.78, ly),
		Color(CREAM, 0.42), maxf(1.0, 1.8 * s), true)
	draw_line(Vector2(face.position.x + face.size.x * 0.30, ly + 4.0 * s),
		Vector2(face.position.x + face.size.x * 0.58, ly + 4.0 * s),
		Color(CREAM, 0.20), maxf(1.0, 1.2 * s), true)

	# The small caption and an orbital doodle in the corners.
	var cfs: int = int(clampf(face.size.y * 0.075, 7.0, 15.0))
	draw_string(_font_bold,
		Vector2(face.position.x, face.position.y + face.size.y * 0.15),
		"NEWTON'S 2ND LAW", HORIZONTAL_ALIGNMENT_CENTER, face.size.x, cfs,
		Color(CYAN, 0.46))
	_chalk_atom(Vector2(face.position.x + face.size.x * 0.80,
		face.position.y + face.size.y * 0.82), face.size.y * 0.085, s)

	# Chalk tray and a stick of chalk.
	var tray_y: float = rect.position.y + rect.size.y
	draw_rect(Rect2(rect.position.x - 2.0 * s, tray_y, rect.size.x + 4.0 * s,
		maxf(4.0, 6.0 * s)), Color("8A5E26"))
	draw_rect(Rect2(rect.position.x + rect.size.x * 0.22, tray_y - 2.0 * s,
		rect.size.x * 0.20, maxf(2.0, 3.0 * s)), Color(CREAM, 0.88))


func _chalk_atom(center: Vector2, radius: float, s: float) -> void:
	for i in 3:
		var rot: float = float(i) * PI / 3.0
		var pts := PackedVector2Array()
		for k in 26:
			var a: float = TAU * float(k) / 25.0
			var p := Vector2(cos(a) * radius, sin(a) * radius * 0.40)
			pts.append(center + p.rotated(rot))
		draw_polyline(pts, Color(CYAN, 0.30), maxf(0.8, 1.1 * s), true)
	draw_circle(center, maxf(1.2, 1.8 * s), Color(CREAM, 0.55))


# ------------------------------------------------------------------ books

func _draw_book_stack(area: Rect2, s: float, labelled: bool) -> void:
	var bw: float = area.size.x * 0.80
	var bh: float = minf(area.size.y * 0.23, 46.0 * s)
	var x: float = area.position.x + area.size.x * 0.06
	var base: float = area.position.y + area.size.y * 0.98
	var rows := [
		{"c": Color("B6523F"), "e": Color("7E3527"), "t": CREAM,
			"label": "ENERGY", "dx": 0.030},
		{"c": Color("1F6F73"), "e": Color("124A4D"), "t": CREAM,
			"label": "FORCE", "dx": -0.010},
		{"c": GOLD_DEEP, "e": Color("8A5E26"), "t": NAVY,
			"label": "MOTION", "dx": 0.020},
	]
	for i in rows.size():
		var row: Dictionary = rows[i]
		var bx: float = x + area.size.x * float(row["dx"])
		var by: float = base - bh * float(i + 1) - 3.0 * s
		# Page block on the right, then the cover and the darker spine.
		draw_rect(Rect2(bx + 6.0 * s, by - 2.0 * s, bw, bh),
			Color(CREAM, 0.90))
		draw_rect(Rect2(bx, by, bw, bh), row["c"])
		draw_rect(Rect2(bx, by, maxf(4.0, 7.0 * s), bh), row["e"])
		draw_line(Vector2(bx, by + 1.2 * s), Vector2(bx + bw, by + 1.2 * s),
			Color(CREAM, 0.26), maxf(1.0, 1.4 * s), true)
		draw_line(Vector2(bx, by + bh - 1.0 * s),
			Vector2(bx + bw, by + bh - 1.0 * s), Color(0.01, 0.04, 0.07, 0.30),
			maxf(1.0, 1.2 * s), true)
		if labelled:
			var fs: int = int(clampf(bh * 0.40, 7.0, 19.0))
			draw_string(_font_bold,
				Vector2(bx + maxf(10.0, 13.0 * s), by + bh * 0.72),
				str(row["label"]), HORIZONTAL_ALIGNMENT_LEFT,
				bw - maxf(18.0, 24.0 * s), fs, row["t"])
	# A quiet gold catchlight on the top volume.
	var top_y: float = base - bh * 3.0 - 4.0 * s
	draw_line(Vector2(x + 16.0 * s, top_y + 3.0 * s),
		Vector2(x + bw * 0.62, top_y + 3.0 * s), Color(GOLD, 0.34),
		maxf(1.0, 1.4 * s), true)


# ------------------------------------------------------------------ helpers

func _ellipse(center: Vector2, rx: float, ry: float, tint: Color) -> void:
	draw_set_transform(center, 0.0, Vector2(maxf(1.0, rx), maxf(1.0, ry)))
	draw_circle(Vector2.ZERO, 1.0, tint)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
