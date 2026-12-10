class_name PhysicsLabWorld
extends Control

## The illustrated landscape behind the Physics Lab selection.
##
## A teal/cyan adventure world with illustrated physics laboratory elements:
## chalkboard, books, flask, physics decorations, green landscape.
##
## Two layers, separated the same way ChallengeWorld separates them:
##   _Backdrop  static scenery. Redraws only when the viewport changes.
##   _Life      drifting clouds, birds and floating specks.

const SKY_TOP := Color("1EB8C8")
const SKY_MID := Color("4FD1E0")
const SKY_LOW := Color("B8F0EB")
const SKY_GLOW := Color("FFF4C9")
const RIDGE_FAR := Color("6FC8C0")
const RIDGE_MID := Color("3EB8A8")
const RIDGE_NEAR := Color("289080")
const TREE_FAR := Color("288060")
const TREE_NEAR := Color("1A6848")
const GRASS_LIGHT := Color("6CD050")
const GRASS := Color("45B044")
const GRASS_DARK := Color("2D883C")
const GRASS_SHADE := Color("227032")
const ROCK_LIGHT := Color("90A0A8")
const ROCK := Color("6C828C")
const ROCK_DARK := Color("4A646C")
const ROCK_SHADE := Color("385058")
const WOOD := Color("8A5A33")
const WOOD_DARK := Color("5C3A21")
const CREAM := Color("FFF3D6")
const GOLD := Color("F3B93D")
const CHALKBOARD := Color("2A4A3A")
const CHALK := Color("E8F0E0")
const FLASK_GREEN := Color("40C060")
const FLASK_GLOW := Color("80FF80")

var k: float = 1.0

var _backdrop: _Backdrop
var _life: _Life
var _t: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop = _Backdrop.new()
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.k = k
	add_child(_backdrop)

	_life = _Life.new()
	_life.set_anchors_preset(Control.PRESET_FULL_RECT)
	_life.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_life.k = k
	add_child(_life)

	resized.connect(_on_resized)


func _on_resized() -> void:
	_backdrop.k = k
	_backdrop.queue_redraw()
	_life.k = k
	_life.queue_redraw()


func advance_time(delta: float) -> void:
	if not Motion.enabled() or not Quality.ambient_enabled:
		return
	_t += delta
	if _life != null:
		_life.advance(delta)


class _Backdrop extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		_sky(w, h)
		_sun(w, h)
		_still_clouds(w, h)
		_mountains(w, h)
		_far_forest(w, h)
		_hills(w, h)
		_lab_clearing(w, h)
		_corner_leaves(w, h)
		_lab_decorations(w, h)

	# ------------------------------------------------------------------ sky

	func _sky(w: float, h: float) -> void:
		var steps: int = 26
		for i in steps:
			var t0 := float(i) / float(steps)
			var t1 := float(i + 1) / float(steps)
			var c: Color
			if t0 < 0.68:
				c = SKY_TOP.lerp(SKY_MID, clampf(t0 / 0.68, 0.0, 1.0))
			else:
				c = SKY_MID.lerp(SKY_LOW, clampf((t0 - 0.68) / 0.32, 0.0, 1.0))
			draw_rect(Rect2(0.0, h * t0, w, h * (t1 - t0) + 1.0), c)

	func _sun(w: float, h: float) -> void:
		var sun := Vector2(w * 0.5, -h * 0.26)
		for i in 9:
			var a0: float = deg_to_rad(62.0 + float(i) * 7.0)
			var a1: float = deg_to_rad(66.0 + float(i) * 7.0)
			var far := h * 1.7
			draw_colored_polygon(PackedVector2Array([
				sun + Vector2.from_angle(a0) * far,
				sun + Vector2.from_angle(a1) * far,
				sun + Vector2.from_angle(a1 + 0.03) * (far * 1.35),
			]), Color(1.0, 0.99, 0.90, 0.055))
		draw_circle(sun, h * 0.30, Color(SKY_GLOW, 0.20))

	func _still_clouds(w: float, h: float) -> void:
		_cloud(Vector2(w * 0.10, h * 0.135), clampf(minf(w, h) * 0.070, 16.0, 58.0), 0.95)
		_cloud(Vector2(w * 0.30, h * 0.075), clampf(minf(w, h) * 0.048, 12.0, 40.0), 0.80)
		_cloud(Vector2(w * 0.74, h * 0.095), clampf(minf(w, h) * 0.055, 13.0, 44.0), 0.86)
		_cloud(Vector2(w * 0.92, h * 0.175), clampf(minf(w, h) * 0.042, 11.0, 34.0), 0.70)

	func _cloud(c: Vector2, s: float, alpha: float) -> void:
		var body := Color(1.0, 0.995, 0.97, alpha)
		var shade := Color(0.68, 0.86, 0.90, alpha * 0.22)
		draw_circle(c + Vector2(-s * 0.52, s * 0.22), s * 0.60, shade)
		draw_circle(c + Vector2(0, s * 0.18), s * 0.78, shade)
		draw_circle(c + Vector2(s * 0.58, s * 0.24), s * 0.54, shade)
		draw_circle(c + Vector2(-s * 0.58, s * 0.06), s * 0.54, body)
		draw_circle(c + Vector2(0, -s * 0.06), s * 0.74, body)
		draw_circle(c + Vector2(s * 0.56, s * 0.04), s * 0.50, body)
		draw_circle(c + Vector2(-s * 0.18, -s * 0.34), s * 0.42, body)
		draw_circle(c + Vector2(s * 0.24, -s * 0.26), s * 0.34, body)

	# ------------------------------------------------------------- mountains

	func _mountains(w: float, h: float) -> void:
		var base := h * 0.655
		_ridge(w, h, base - h * 0.10, h * 0.18, RIDGE_FAR, 2.0, 0.4, 15)
		_ridge(w, h, base - h * 0.045, h * 0.14, RIDGE_MID, 3.0, 1.7, 17)
		_ridge(w, h, base + h * 0.015, h * 0.095, RIDGE_NEAR, 4.1, 0.8, 19)

	func _ridge(w: float, h: float, base: float, amp: float, col: Color,
			freq: float, phase: float, steps: int) -> void:
		var pts := PackedVector2Array()
		pts.append(Vector2(0, h))
		pts.append(Vector2(0, base))
		for i in steps + 1:
			var t := float(i) / float(steps)
			var y := base - sin(t * PI * freq + phase) * amp
			y -= sin(t * PI * (freq + 2.3) + phase * 1.7) * amp * 0.28
			pts.append(Vector2(w * t, y))
		pts.append(Vector2(w, h))
		draw_colored_polygon(pts, col)

	func _far_forest(w: float, h: float) -> void:
		var base := h * 0.705
		_tree_band(w, base, h * 0.045, TREE_FAR, 24.0, 0)
		_tree_band(w, base + h * 0.018, h * 0.035, TREE_NEAR, 32.0, 13)

	func _tree_band(w: float, base_y: float, amp: float, col: Color,
			step: float, offset: int) -> void:
		draw_rect(Rect2(0, base_y - amp * 0.15, w, amp * 3.0), col)
		var x: float = -step * 0.5
		var i: int = offset
		while x <= w + step:
			var hh := amp * (0.55 + 0.55 * absf(sin(float(i) * 1.31)))
			var cx: float = x
			draw_circle(Vector2(cx, base_y - hh * 0.32), hh * 0.72, col)
			draw_circle(Vector2(cx - step * 0.28, base_y - hh * 0.10), hh * 0.48, col)
			draw_circle(Vector2(cx + step * 0.28, base_y - hh * 0.08), hh * 0.42, col)
			x += step
			i += 1

	# ---------------------------------------------------------------- ground

	func _hills(w: float, h: float) -> void:
		var left := PackedVector2Array([
			Vector2(0, h * 0.70), Vector2(w * 0.10, h * 0.655),
			Vector2(w * 0.24, h * 0.69), Vector2(w * 0.34, h * 0.75),
			Vector2(0, h * 0.82),
		])
		draw_colored_polygon(left, Color("4FAF68"))
		var right := PackedVector2Array([
			Vector2(w * 0.68, h * 0.73), Vector2(w * 0.82, h * 0.655),
			Vector2(w * 0.94, h * 0.64), Vector2(w, h * 0.66),
			Vector2(w, h * 0.84), Vector2(w * 0.80, h * 0.78),
		])
		draw_colored_polygon(right, Color("469F60"))

	func _lab_clearing(w: float, h: float) -> void:
		var top := h * 0.765
		var pts := PackedVector2Array([
			Vector2(0, top + h * 0.012),
			Vector2(w * 0.16, top - h * 0.008),
			Vector2(w * 0.34, top + h * 0.006),
			Vector2(w * 0.52, top - h * 0.006),
			Vector2(w * 0.70, top + h * 0.010),
			Vector2(w * 0.86, top - h * 0.004),
			Vector2(w, top + h * 0.014),
			Vector2(w, h), Vector2(0, h),
		])
		draw_colored_polygon(pts, GRASS)
		var rim := PackedVector2Array([
			Vector2(0, top + h * 0.012),
			Vector2(w * 0.16, top - h * 0.008),
			Vector2(w * 0.34, top + h * 0.006),
			Vector2(w * 0.52, top - h * 0.006),
			Vector2(w * 0.70, top + h * 0.010),
			Vector2(w * 0.86, top - h * 0.004),
			Vector2(w, top + h * 0.014),
		])
		draw_polyline(rim, GRASS_LIGHT, maxf(1.5, 2.0 * k))

		for i in 18:
			var tx := w * (0.08 + float(i) * 0.05)
			var ty := top + h * 0.02 + sin(float(i) * 1.7) * h * 0.015
			_tuft(tx, ty, h * 0.018, GRASS_DARK)
			_tuft(tx + 3, ty + 2, h * 0.012, GRASS_SHADE)

	func _tuft(x: float, y: float, s: float, col: Color) -> void:
		draw_colored_polygon(PackedVector2Array([
			Vector2(x, y),
			Vector2(x - s * 0.4, y + s),
			Vector2(x, y + s * 0.6),
			Vector2(x + s * 0.4, y + s),
		]), col)

	func _corner_leaves(w: float, h: float) -> void:
		for i in 6:
			var lx := w * 0.02 + float(i) * w * 0.012
			var ly := h * 0.02 + float(i) * h * 0.01
			_leaf(lx, ly, clampf(minf(w, h) * 0.012, 6.0, 16.0), TREE_NEAR, 0.85)
		for i in 5:
			var lx := w * 0.92 - float(i) * w * 0.015
			var ly := h * 0.88 + float(i) * h * 0.012
			_leaf(lx, ly, clampf(minf(w, h) * 0.010, 5.0, 14.0), TREE_FAR, 0.70)

	func _leaf(x: float, y: float, s: float, col: Color, alpha: float) -> void:
		var c := Color(col, alpha)
		draw_colored_polygon(PackedVector2Array([
			Vector2(x, y),
			Vector2(x + s * 0.6, y + s * 0.3),
			Vector2(x + s * 0.2, y + s),
			Vector2(x - s * 0.2, y + s * 0.5),
		]), c)

	func _lab_decorations(w: float, h: float) -> void:
		# Chalkboard on left hill
		var board_x := w * 0.15
		var board_y := h * 0.50
		_chalkboard(board_x, board_y, clampf(minf(w, h) * 0.08, 40.0, 70.0))

		# Stack of books on right hill
		var books_x := w * 0.82
		var books_y := h * 0.58
		_books(books_x, books_y, clampf(minf(w, h) * 0.045, 22.0, 40.0))

		# Flask on center
		var flask_x := w * 0.50
		var flask_y := h * 0.55
		_flask(flask_x, flask_y, clampf(minf(w, h) * 0.055, 28.0, 50.0))

		# Physics symbols floating in sky
		_physics_symbol(w * 0.22, h * 0.22, "F=ma", h * 0.035)
		_physics_symbol(w * 0.78, h * 0.18, "Sum F=0", h * 0.035)
		_physics_symbol(w * 0.50, h * 0.32, "a = F/m", h * 0.035)
		_physics_symbol(w * 0.35, h * 0.28, "F₁₂=-F₂₁", h * 0.030)

	func _chalkboard(x: float, y: float, s: float) -> void:
		# Frame
		draw_rect(Rect2(x - s * 0.55, y - s * 0.45, s * 1.1, s * 0.9), WOOD_DARK)
		# Board surface
		draw_rect(Rect2(x - s * 0.50, y - s * 0.40, s * 1.0, s * 0.8), CHALKBOARD)
		# Chalk writing
		draw_line(Vector2(x - s * 0.40, y - s * 0.25), Vector2(x + s * 0.30, y - s * 0.25), CHALK, maxf(1.5, 2.0 * k))
		draw_line(Vector2(x - s * 0.40, y - s * 0.05), Vector2(x + s * 0.10, y - s * 0.05), CHALK, maxf(1.5, 2.0 * k))
		draw_line(Vector2(x - s * 0.40, y + s * 0.15), Vector2(x + s * 0.20, y + s * 0.15), CHALK, maxf(1.5, 2.0 * k))
		# F=ma formula
		var font := ThemeFactory.font(&"extrabold")
		var fs := maxi(8, int(s * 0.18))
		draw_string(font, Vector2(x - s * 0.15, y + s * 0.30), "F = m x a",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(CHALK, 0.9))

	func _books(x: float, y: float, s: float) -> void:
		var colors := [Color("8B4513"), Color("A0522D"), Color("CD853F"), Color("8B4513")]
		for i in colors.size():
			var bx := x + float(i) * s * 0.15 - s * 0.2
			var by := y + float(i) * s * 0.08
			var bw := s * 0.35
			var bh := s * 0.6
			draw_rect(Rect2(bx - bw * 0.5, by - bh * 0.5, bw, bh), colors[i])
			draw_rect(Rect2(bx - bw * 0.5 + 2, by - bh * 0.5 + 2, bw - 4, bh - 4), colors[i].lightened(0.15))
			# Book spine lines
			for j in 3:
				draw_line(Vector2(bx - bw * 0.3, by - bh * 0.3 + float(j) * bh * 0.25),
					Vector2(bx + bw * 0.3, by - bh * 0.3 + float(j) * bh * 0.25),
					colors[i].darkened(0.2), maxf(1.0, 1.5 * k))

	func _flask(x: float, y: float, s: float) -> void:
		# Flask body
		var body_pts := PackedVector2Array([
			Vector2(x - s * 0.25, y + s * 0.35),
			Vector2(x - s * 0.25, y - s * 0.05),
			Vector2(x - s * 0.12, y - s * 0.30),
			Vector2(x + s * 0.12, y - s * 0.30),
			Vector2(x + s * 0.25, y - s * 0.05),
			Vector2(x + s * 0.25, y + s * 0.35),
		])
		draw_colored_polygon(body_pts, Color(FLASK_GREEN, 0.3))
		draw_polyline(body_pts, FLASK_GREEN, maxf(2.0, 3.0 * k))
		# Neck
		draw_rect(Rect2(x - s * 0.08, y - s * 0.30, s * 0.16, s * 0.15), FLASK_GREEN)
		# Cork
		draw_rect(Rect2(x - s * 0.10, y - s * 0.45, s * 0.20, s * 0.12), WOOD)
		# Liquid
		var liquid_pts := PackedVector2Array([
			Vector2(x - s * 0.22, y + s * 0.30),
			Vector2(x - s * 0.22, y - s * 0.10),
			Vector2(x - s * 0.10, y - s * 0.25),
			Vector2(x + s * 0.10, y - s * 0.25),
			Vector2(x + s * 0.22, y - s * 0.10),
			Vector2(x + s * 0.22, y + s * 0.30),
		])
		draw_colored_polygon(liquid_pts, Color(FLASK_GREEN, 0.7))
		# Bubbles
		for i in 4:
			var bx := x + randf_range(-s * 0.15, s * 0.15)
			var by := y + randf_range(-s * 0.20, s * 0.20)
			draw_circle(Vector2(bx, by), s * 0.04, FLASK_GLOW)

	func _physics_symbol(x: float, y: float, text: String, size: float) -> void:
		var label := text
		var font := ThemeFactory.font(&"extrabold")
		var fs := int(size)
		var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_circle(Vector2(x, y), text_size.x * 0.6 + size * 0.3,
			Color(SKY_GLOW, 0.15))
		draw_string(font, Vector2(x - text_size.x * 0.5, y + text_size.y * 0.35),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(ThemeFactory.COLORS["navy_700"], 0.6))


class _Life extends Control:
	var k: float = 1.0
	var _clouds: Array = []
	var _birds: Array = []
	var _specks: Array = []

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_init_clouds()
		_init_birds()
		_init_specks()

	func _init_clouds() -> void:
		_clouds = [
			{"pos": Vector2(0.12, 0.15), "size": 0.075, "speed": 0.008, "alpha": 0.90},
			{"pos": Vector2(0.35, 0.09), "size": 0.055, "speed": 0.010, "alpha": 0.80},
			{"pos": Vector2(0.72, 0.11), "size": 0.060, "speed": 0.009, "alpha": 0.86},
			{"pos": Vector2(0.90, 0.19), "size": 0.045, "speed": 0.007, "alpha": 0.70},
		]

	func _init_birds() -> void:
		for i in 5:
			_birds.append({
				"x": randf_range(0.1, 0.9),
				"y": randf_range(0.08, 0.35),
				"speed": randf_range(0.015, 0.035),
				"wing": randf_range(0.0, TAU),
				"wing_speed": randf_range(2.0, 4.0),
				"size": randf_range(0.008, 0.015),
			})

	func _init_specks() -> void:
		for i in 12:
			_specks.append({
				"x": randf_range(0.05, 0.95),
				"y": randf_range(0.45, 0.75),
				"speed": randf_range(0.005, 0.015),
				"drift": randf_range(-0.003, 0.003),
				"size": randf_range(1.0, 3.0),
				"alpha": randf_range(0.25, 0.55),
			})

	func advance(delta: float) -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		for c in _clouds:
			c.pos.x += c.speed * delta
			if c.pos.x > 1.05:
				c.pos.x = -0.05
				c.pos.y = randf_range(0.05, 0.25)
		for b in _birds:
			b.x += b.speed * delta
			b.wing += b.wing_speed * delta
			if b.x > 1.05:
				b.x = -0.05
				b.y = randf_range(0.08, 0.35)
		for s in _specks:
			s.x += s.speed * delta
			s.y += s.drift * delta
			if s.x > 1.05 or s.y > 0.8 or s.y < 0.4:
				s.x = randf_range(0.05, 0.95)
				s.y = randf_range(0.45, 0.75)
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		for c in _clouds:
			_cloud(Vector2(c.pos.x * w, c.pos.y * h),
				clampf(minf(w, h) * c.size, 12.0, 50.0), c.alpha)
		for b in _birds:
			_bird(Vector2(b.x * w, b.y * h),
				clampf(minf(w, h) * b.size, 4.0, 10.0), b.wing)
		for s in _specks:
			draw_circle(Vector2(s.x * w, s.y * h), s.size * k,
				Color(1.0, 0.98, 0.90, s.alpha))

	func _cloud(c: Vector2, s: float, alpha: float) -> void:
		var body := Color(1.0, 0.995, 0.97, alpha)
		var shade := Color(0.68, 0.86, 0.90, alpha * 0.22)
		draw_circle(c + Vector2(-s * 0.52, s * 0.22), s * 0.60, shade)
		draw_circle(c + Vector2(0, s * 0.18), s * 0.78, shade)
		draw_circle(c + Vector2(s * 0.58, s * 0.24), s * 0.54, shade)
		draw_circle(c + Vector2(-s * 0.58, s * 0.06), s * 0.54, body)
		draw_circle(c + Vector2(0, -s * 0.06), s * 0.74, body)
		draw_circle(c + Vector2(s * 0.56, s * 0.04), s * 0.50, body)
		draw_circle(c + Vector2(-s * 0.18, -s * 0.34), s * 0.42, body)
		draw_circle(c + Vector2(s * 0.24, -s * 0.26), s * 0.34, body)

	func _bird(pos: Vector2, s: float, wing: float) -> void:
		var flap := sin(wing) * 0.5
		draw_colored_polygon(PackedVector2Array([
			pos,
			pos + Vector2(-s * (1.0 + flap), -s * 0.3),
			pos + Vector2(-s * 0.3, 0),
		]), Color(0.2, 0.25, 0.35, 0.6))
		draw_colored_polygon(PackedVector2Array([
			pos,
			pos + Vector2(s * (1.0 - flap), -s * 0.3),
			pos + Vector2(s * 0.3, 0),
		]), Color(0.2, 0.25, 0.35, 0.6))