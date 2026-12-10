class_name ChallengeWorld
extends Control

## The illustrated landscape behind the Challenge difficulty selection.
##
## Two layers, separated the same way Session Select separates them:
##   _Backdrop  static scenery. Redraws only when the viewport changes.
##   _Life      drifting clouds, birds and a few floating specks, redrawn at
##              ~8 fps and only while Motion.enabled() and
##              Quality.ambient_enabled are both on.
##
## The palette is taken from SessionSelectWorld on purpose: the two screens are
## neighbouring chapters of one world, so their sky, grass and rock cannot
## drift apart. The composition here is the Challenge's own - a wide teal
## sky, a mountain range, a forest line and an open grass clearing that the
## three difficulty cards stand on.
##
## Everything is original vector art. Nothing here is gameplay: the node ignores
## the mouse and owns no data.

const SKY_TOP := Color("22C2DA")
const SKY_MID := Color("57D9E5")
const SKY_LOW := Color("C5F5F2")
const SKY_GLOW := Color("FFF4C9")
const RIDGE_FAR := Color("7FD8D0")
const RIDGE_MID := Color("49B8A9")
const RIDGE_NEAR := Color("2C9384")
const TREE_FAR := Color("2C8A6A")
const TREE_NEAR := Color("1C7055")
const GRASS_LIGHT := Color("78D25C")
const GRASS := Color("4DB94C")
const GRASS_DARK := Color("2F8F42")
const GRASS_SHADE := Color("23763A")
const ROCK_LIGHT := Color("9AABB0")
const ROCK := Color("738B94")
const ROCK_DARK := Color("4F6873")
const ROCK_SHADE := Color("3D545F")
const WOOD := Color("8A5A33")
const WOOD_DARK := Color("5C3A21")
const CREAM := Color("FFF3D6")
const GOLD := Color("F3B93D")
const GOLD_DEEP := Color("C98712")
const TROPHY_GOLD := Color("F8D277")
const TROPHY_SHINE := Color("FFF8D0")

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
		_clearing(w, h)
		_corner_leaves(w, h)
		_physics_decorations(w, h)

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
		# A high sun behind the title banner: warm rays, no visible disc.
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

	func _clearing(w: float, h: float) -> void:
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

		# Grass tufts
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
		# Top-left leaves
		for i in 6:
			var lx := w * 0.02 + float(i) * w * 0.012
			var ly := h * 0.02 + float(i) * h * 0.01
			_leaf(lx, ly, clampf(minf(w, h) * 0.012, 6.0, 16.0), TREE_NEAR, 0.85)
		# Bottom-right leaves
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

	func _physics_decorations(w: float, h: float) -> void:
		# Trophy on left hill
		var trophy_x := w * 0.12
		var trophy_y := h * 0.58
		_trophy(trophy_x, trophy_y, clampf(minf(w, h) * 0.055, 28.0, 50.0))

		# Gold coins on right hill
		var coin_x := w * 0.88
		var coin_y := h * 0.62
		for i in 3:
			_coin(coin_x + float(i) * 12.0, coin_y - float(i) * 8.0,
				clampf(minf(w, h) * 0.018, 8.0, 16.0))

		# Physics symbols floating in sky
		_physics_symbol(w * 0.22, h * 0.22, "F=ma", h * 0.035)
		_physics_symbol(w * 0.78, h * 0.18, "Sum F=0", h * 0.035)
		_physics_symbol(w * 0.50, h * 0.32, "a = F/m", h * 0.035)

	func _trophy(x: float, y: float, s: float) -> void:
		# Base
		draw_rect(Rect2(x - s * 0.35, y + s * 0.15, s * 0.70, s * 0.12), GOLD_DEEP)
		draw_rect(Rect2(x - s * 0.28, y + s * 0.27, s * 0.56, s * 0.08), GOLD)
		# Cup
		draw_colored_polygon(PackedVector2Array([
			Vector2(x - s * 0.32, y + s * 0.15),
			Vector2(x - s * 0.28, y - s * 0.35),
			Vector2(x + s * 0.28, y - s * 0.35),
			Vector2(x + s * 0.32, y + s * 0.15),
		]), TROPHY_GOLD)
		# Handles
		for side in [-1, 1]:
			draw_colored_polygon(PackedVector2Array([
				Vector2(x + side * s * 0.32, y + s * 0.15),
				Vector2(x + side * s * 0.45, y - s * 0.10),
				Vector2(x + side * s * 0.48, y - s * 0.05),
				Vector2(x + side * s * 0.35, y + s * 0.20),
			]), TROPHY_GOLD)
		# Shine
		draw_circle(Vector2(x - s * 0.12, y - s * 0.20), s * 0.08, TROPHY_SHINE)

	func _coin(x: float, y: float, r: float) -> void:
		draw_circle(Vector2(x, y), r, TROPHY_GOLD)
		draw_circle(Vector2(x, y), r * 0.75, TROPHY_SHINE)
		draw_circle(Vector2(x, y), r * 0.35, GOLD)

	func _physics_symbol(x: float, y: float, text: String, size: float) -> void:
		var label := text
		var font := ThemeFactory.font(&"extrabold")
		var fs := int(size)
		var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		# Background circle
		draw_circle(Vector2(x, y), text_size.x * 0.6 + size * 0.3,
			Color(SKY_GLOW, 0.15))
		# Text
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
		# Moving clouds
		for c in _clouds:
			_cloud(Vector2(c.pos.x * w, c.pos.y * h),
				clampf(minf(w, h) * c.size, 12.0, 50.0), c.alpha)
		# Birds
		for b in _birds:
			_bird(Vector2(b.x * w, b.y * h),
				clampf(minf(w, h) * b.size, 4.0, 10.0), b.wing)
		# Specks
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
