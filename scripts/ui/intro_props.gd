class_name IntroProps
extends Control

## The physics dressing on the right-hand side of the Opening screen.
##
## Four marks, in the order they sit in the scene:
##
##   atom          a quiet orbit emblem beside the title
##   cradle        Newton's cradle, swinging on the upper right
##   books         a stack of textbooks, the top one titled Physics
##   note          a handwritten F = ma card leaning on the stack
##
## All of it is vector geometry drawn from the control's own size, so it
## scales with the viewport and costs no textures. The decoration is authored
## once here rather than scattered through the screen script.
##
## Only two things move: the cradle's end balls and the atom's orbit. Both are
## slow, both are gated by `Quality.should_animate` and the Animations switch,
## and neither competes with the title or the START plate. The control takes
## no input at all.

const CRADLE_AMBER := Color("#D79A34")
const CRADLE_LIGHT := Color("#F6C766")
const CRADLE_DARK := Color("#A96D1C")

var _t: float = 0.0
var _physics: Label

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The book's title is a real Label rather than font.draw_string: it picks up
	# the project's text stack (and any future localisation) for free, and it
	# cannot be drawn with a missing-glyph box.
	_physics = Label.new()
	_physics.name = "PhysicsTitle"
	_physics.text = "Physics"
	_physics.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_physics.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_physics.add_theme_font_override("font", ThemeFactory.font(&"black"))
	_physics.add_theme_color_override("font_color", Color("#F7FBFF"))
	_physics.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_physics)
	resized.connect(_layout_physics)
	resized.connect(queue_redraw)
	_layout_physics()
	set_process(true)

## Keeps the title centred on the top volume as the frame changes.
func _layout_physics() -> void:
	if not is_instance_valid(_physics) or size.x < 80.0 or size.y < 60.0:
		return
	var stack := _book_stack(size.x, size.y)
	var top: Rect2 = stack[stack.size() - 1]
	# Illustration artwork: the word is sized to the book cover it is printed
	# on, so it stays with the drawing rather than with the reading setting.
	var fs: int = maxi(9, int(round(top.size.y * 0.50)))
	TextScale.apply_fitted(_physics, fs)
	_physics.position = Vector2(top.position.x + top.size.x * 0.14,
		top.position.y + top.size.y * 0.16)
	_physics.size = Vector2(top.size.x * 0.64, top.size.y * 0.64)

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
	_atom(Vector2(w * 0.846, h * 0.113), h * 0.052)
	# The books are the plinth the cradle stands on, so they are painted first.
	_books(w, h)
	_cradle(w, h)
	_note(w, h)

# ------------------------------------------------------------------ cradle

func _cradle(w: float, h: float) -> void:
	var x0: float = w * 0.775
	var x1: float = w * 0.985
	var frame_w: float = x1 - x0
	var cx: float = (x0 + x1) * 0.5
	var base_y: float = h * 0.804
	var top_y: float = h * 0.535
	var bar_h: float = maxf(6.0, h * 0.021)
	var post_w: float = maxf(3.0, frame_w * 0.030)
	var base_h: float = maxf(8.0, h * 0.030)
	var inset: float = frame_w * 0.075

	# Contact shadow under the frame.
	_round_rect(Rect2(x0 + frame_w * 0.02, base_y + h * 0.004,
		frame_w * 0.96, base_h * 0.75), base_h * 0.35,
		Color(0.02, 0.10, 0.22, 0.28))

	# Base slab.
	_round_rect(Rect2(x0, base_y - base_h, frame_w, base_h), base_h * 0.35,
		CRADLE_AMBER)
	_round_rect(Rect2(x0 + frame_w * 0.02, base_y - base_h,
		frame_w * 0.96, base_h * 0.42), base_h * 0.20, CRADLE_LIGHT)
	draw_rect(Rect2(x0 + frame_w * 0.03, base_y - base_h * 0.18,
		frame_w * 0.94, maxf(1.0, base_h * 0.10)), CRADLE_DARK)

	# Posts.
	for px in [x0 + inset - post_w * 0.5, x1 - inset - post_w * 0.5]:
		_round_rect(Rect2(px, top_y, post_w, base_y - top_y - base_h * 0.6),
			post_w * 0.45, CRADLE_AMBER)
		draw_rect(Rect2(px, top_y, post_w * 0.38,
			base_y - top_y - base_h * 0.6), CRADLE_LIGHT)
		# Gold collar where the post meets the base.
		_round_rect(Rect2(px - post_w * 0.22,
			base_y - base_h * 1.35, post_w * 1.44, base_h * 0.40),
			base_h * 0.12, CRADLE_LIGHT)

	# Top bar.
	_round_rect(Rect2(x0, top_y, frame_w, bar_h), bar_h * 0.45, CRADLE_AMBER)
	_round_rect(Rect2(x0 + frame_w * 0.015, top_y,
		frame_w * 0.97, bar_h * 0.40), bar_h * 0.20, CRADLE_LIGHT)
	draw_line(Vector2(x0 + frame_w * 0.03, top_y + bar_h * 0.78),
		Vector2(x1 - frame_w * 0.03, top_y + bar_h * 0.78),
		CRADLE_DARK, maxf(1.0, bar_h * 0.16), true)

	# Five balls hanging from the bar. The end balls swing; the middle three
	# stay plumb, which is what makes the cradle read as a cradle.
	var ball_r: float = frame_w * 0.052
	var spacing: float = ball_r * 2.03
	var pivot_y: float = top_y + bar_h * 0.55
	var rest_y: float = base_y - base_h * 1.55 - ball_r
	var cord: float = rest_y - pivot_y
	var phase: float = sin(_t * 2.1)
	var swing: float = 0.46 * maxf(0.0, phase)
	for i in 5:
		var pivot := Vector2(cx + (float(i) - 2.0) * spacing, pivot_y)
		var angle: float = 0.0
		if i == 0:
			angle = -swing
		elif i == 4:
			angle = swing
		var ball_c := pivot + Vector2(sin(angle) * cord, cos(angle) * cord)
		draw_line(pivot, ball_c, Color("#9FB0C4"),
			maxf(1.0, ball_r * 0.075), true)
		_ball(ball_c, ball_r)

func _ball(c: Vector2, r: float) -> void:
	draw_circle(c + Vector2(r * 0.07, r * 0.09), r, Color("#7F93AA"))
	draw_circle(c, r, Color("#DCE7F2"))
	draw_circle(c + Vector2(-r * 0.18, -r * 0.20), r * 0.72, Color("#F7FBFF"))
	draw_circle(c + Vector2(-r * 0.34, -r * 0.40), r * 0.28,
		Color(1.0, 1.0, 1.0, 0.95))
	draw_arc(c, r, deg_to_rad(20.0), deg_to_rad(160.0), 20,
		Color(0.18, 0.32, 0.48, 0.28), maxf(1.0, r * 0.10), true)

# ------------------------------------------------------------------ books

## The three volumes that form the cradle's plinth, bottom to top.
func _book_stack(w: float, h: float) -> Array[Rect2]:
	var book_w: float = minf(w * 0.19, h * 0.36)
	var book_h: float = book_w * 0.21
	var cx: float = w * 0.900
	var y: float = h * 0.985
	var out: Array[Rect2] = []
	for i in 3:
		var bw: float = book_w * (1.0 - float(i) * 0.02)
		var bh: float = book_h * (1.0 - float(i) * 0.03)
		var bx: float = cx - bw * 0.5 + float(i) * w * 0.005
		out.append(Rect2(bx, y - bh, bw, bh))
		y -= bh * 0.92
	return out

func _books(w: float, h: float) -> void:
	var stack := _book_stack(w, h)
	var layers := [
		{"col": Color("#B8413F"), "light": Color("#DE7B72")},
		{"col": Color("#1B4F8C"), "light": Color("#3F7BBE")},
		{"col": Color("#2F7CC6"), "light": Color("#6FB2E8")},
	]
	for i in stack.size():
		_book(stack[i], Color(layers[i].col), Color(layers[i].light))

func _book(r: Rect2, col: Color, light: Color) -> void:
	var bh: float = r.size.y
	# Shadow beneath the volume.
	_round_rect(Rect2(r.position + Vector2(bh * 0.04, bh * 0.14),
		r.size), bh * 0.14, Color(0.02, 0.09, 0.20, 0.40))
	# A dark keyline, so a navy cover still separates from the blue platform.
	_round_rect(Rect2(r.position - Vector2(bh * 0.05, bh * 0.05),
		r.size + Vector2(bh * 0.10, bh * 0.10)), bh * 0.16,
		Color("#081C35"))
	# Body.
	_round_rect(r, bh * 0.14, col)
	# Lit top cover.
	_round_rect(Rect2(r.position, Vector2(r.size.x, bh * 0.44)),
		bh * 0.14, light)
	draw_rect(Rect2(r.position + Vector2(bh * 0.10, bh * 0.43),
		Vector2(r.size.x - bh * 0.20, maxf(1.0, bh * 0.035))),
		col.darkened(0.30))
	# Spine band near the left edge, with a gold rule.
	var spine_x: float = r.position.x + r.size.x * 0.10
	draw_rect(Rect2(spine_x, r.position.y + bh * 0.06,
		maxf(1.5, bh * 0.035), r.size.y - bh * 0.12), light.lightened(0.22))
	draw_line(Vector2(spine_x - bh * 0.05, r.position.y + bh * 0.05),
		Vector2(spine_x - bh * 0.05, r.end.y - bh * 0.05),
		Color(0.95, 0.78, 0.32, 0.90), maxf(1.0, bh * 0.020), true)
	# The page block along the fore-edge.
	var page := Rect2(r.end.x - bh * 0.26, r.position.y + bh * 0.18,
		bh * 0.19, r.size.y - bh * 0.36)
	_round_rect(page, bh * 0.03, Color("#F4ECD7"))
	for i in 3:
		draw_line(
			Vector2(page.position.x + bh * 0.02,
				page.position.y + page.size.y * (0.22 + 0.26 * float(i))),
			Vector2(page.end.x - bh * 0.02,
				page.position.y + page.size.y * (0.22 + 0.26 * float(i))),
			Color(0.72, 0.64, 0.49, 0.60), maxf(1.0, bh * 0.018), true)

# ------------------------------------------------------------------ note

func _note(w: float, h: float) -> void:
	var note_w: float = minf(w * 0.115, h * 0.26)
	var note_h: float = note_w * 0.50
	var centre := Vector2(w * 0.745, h * 0.915)
	draw_set_transform(centre, -0.09, Vector2.ONE)
	var r := Rect2(-note_w * 0.5, -note_h * 0.5, note_w, note_h)
	# Cast shadow, offset under the page.
	_round_rect(Rect2(r.position + Vector2(note_w * 0.02, note_h * 0.10),
		r.size), note_h * 0.06, Color(0.02, 0.08, 0.18, 0.28))
	# Paper.
	_round_rect(r, note_h * 0.06, Color("#FCF3D8"))
	draw_rect(Rect2(r.position, Vector2(r.size.x, note_h * 0.10)),
		Color("#FFFCF1"))
	# Ruled lines.
	for i in 3:
		var ly: float = r.position.y + note_h * (0.34 + float(i) * 0.20)
		draw_line(Vector2(r.position.x + note_w * 0.10, ly),
			Vector2(r.end.x - note_w * 0.10, ly),
			Color(0.42, 0.56, 0.72, 0.28), maxf(1.0, note_h * 0.012), true)
	# Handwritten equation.
	var font: Font = ThemeFactory.font_slab(0.10)
	var fs: int = maxi(9, int(note_h * 0.40))
	draw_string(font, Vector2(r.position.x + note_w * 0.12,
		r.position.y + note_h * 0.55), "F = ma", HORIZONTAL_ALIGNMENT_LEFT,
		-1, fs, Color("#17365D"))
	# A short underline, as if it were jotted down in a hurry.
	draw_line(Vector2(r.position.x + note_w * 0.13,
		r.position.y + note_h * 0.72),
		Vector2(r.position.x + note_w * 0.78, r.position.y + note_h * 0.69),
		Color(0.16, 0.32, 0.52, 0.55), maxf(1.0, note_h * 0.018), true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

# ------------------------------------------------------------------ atom

func _atom(c: Vector2, r: float) -> void:
	var tilt: float = 0.35 + sin(_t * 0.25) * 0.18
	for i in 3:
		var a: float = tilt + PI * float(i) / 3.0
		var pts := PackedVector2Array()
		for s in 33:
			var t: float = TAU * float(s) / 32.0
			var p := Vector2(cos(t) * r, sin(t) * r * 0.36)
			pts.append(c + Vector2(p.x * cos(a) - p.y * sin(a),
				p.x * sin(a) + p.y * cos(a)))
		draw_polyline(pts, Color(1.0, 0.84, 0.42, 0.80),
			maxf(1.0, r * 0.055), true)
	draw_circle(c, r * 0.20, Color("#FFD166"))
	draw_circle(c + Vector2(-r * 0.06, -r * 0.06), r * 0.10,
		Color("#FFF4CC"))
	# A single electron on the middle orbit.
	var ea: float = tilt + PI * 0.66 + _t * 0.45
	var ep := Vector2(cos(ea) * r, sin(ea) * r * 0.36)
	draw_circle(c + Vector2(ep.x * cos(tilt) - ep.y * sin(tilt),
		ep.x * sin(tilt) + ep.y * cos(tilt)), maxf(1.5, r * 0.09),
		Color("#8FE6F3"))

# ------------------------------------------------------------------ shapes

## A rounded rectangle as a polygon, so no StyleBox is allocated per frame.
func _round_rect(r: Rect2, radius: float, col: Color) -> void:
	# A zero/negative/NaN extent (possible while the opening screen is being
	# laid out at unusual window sizes) produces a degenerate polygon and the
	# engine reports "Invalid polygon data, triangulation failed". Nothing is
	# visible in that case anyway, so skip the draw.
	if not (r.position.is_finite() and r.size.is_finite()):
		return
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	var rad: float = clampf(radius, 0.0, minf(r.size.x, r.size.y) * 0.5)
	if not is_finite(rad) or rad < 0.5:
		draw_rect(r, col)
		return
	var pts := PackedVector2Array()
	var corners := [
		[Vector2(r.position.x + rad, r.position.y + rad), PI, PI * 1.5],
		[Vector2(r.end.x - rad, r.position.y + rad), PI * 1.5, PI * 2.0],
		[Vector2(r.end.x - rad, r.end.y - rad), 0.0, PI * 0.5],
		[Vector2(r.position.x + rad, r.end.y - rad), PI * 0.5, PI],
	]
	for corner in corners:
		var centre: Vector2 = corner[0]
		var from: float = float(corner[1])
		var to: float = float(corner[2])
		for i in 5:
			var a: float = lerpf(from, to, float(i) / 4.0)
			pts.append(centre + Vector2(cos(a), sin(a)) * rad)
	# Ask the geometry helper first: a degenerate corner fan (square-ish rect
	# with radius at half its size, which happens at some window sizes) makes
	# the engine log "Invalid polygon data" on every frame. Triangulating here
	# returns an empty index array instead of raising an error.
	if Geometry2D.triangulate_polygon(pts).is_empty():
		draw_rect(r, col)
		return
	draw_colored_polygon(pts, col)
