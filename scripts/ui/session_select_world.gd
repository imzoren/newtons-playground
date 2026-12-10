class_name SessionSelectWorld
extends Control

## The illustrated field behind Session Select.
##
## Two layers, deliberately separated:
##   _Backdrop  static scenery. Redraws only when the viewport changes.
##   _Life      clouds and a few drifting specks, redrawn at ~8 fps and only
##              while Motion.enabled() and Quality.ambient_enabled are both on.
##
## All geometry is original vector art built from the app palette. Nothing here
## is gameplay: this node ignores the mouse and owns no data.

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
		_mountains(w, h)
		_far_forest(w, h)
		_hills(w, h)
		_windmill(Vector2(w * 0.135, h * 0.635), clampf(minf(w, h) * 0.105, 30.0, 78.0))
		_observatory(Vector2(w * 0.885, h * 0.565), clampf(minf(w, h) * 0.115, 34.0, 88.0))
		_foreground(w, h)
		_corner_leaves(w, h)

	# ------------------------------------------------------------------ sky

	func _sky(w: float, h: float) -> void:
		var steps: int = 26
		for i in steps:
			var t0 := float(i) / float(steps)
			var t1 := float(i + 1) / float(steps)
			var c: Color
			if t0 < 0.68:
				c = SessionSelectWorld.SKY_TOP.lerp(SessionSelectWorld.SKY_MID,
					clampf(t0 / 0.68, 0.0, 1.0))
			else:
				c = SessionSelectWorld.SKY_MID.lerp(SessionSelectWorld.SKY_LOW,
					clampf((t0 - 0.68) / 0.32, 0.0, 1.0))
			draw_rect(Rect2(0.0, h * t0, w, h * (t1 - t0) + 1.0), c)

	func _sun(w: float, h: float) -> void:
		var sun := Vector2(w * 0.79, -h * 0.08)
		# Broad translucent rays, fanned across the sky.
		for i in 7:
			var a0: float = deg_to_rad(96.0 + float(i) * 8.0)
			var a1: float = deg_to_rad(100.0 + float(i) * 8.0)
			var far := h * 1.25
			draw_colored_polygon(PackedVector2Array([
				sun + Vector2.from_angle(a0) * far,
				sun + Vector2.from_angle(a1) * far,
				sun + Vector2.from_angle(a1 + 0.02) * (far * 1.4),
			]), Color(1.0, 0.98, 0.85, 0.055))
		draw_circle(sun, h * 0.18, Color(SessionSelectWorld.SKY_GLOW, 0.30))
		draw_circle(sun, h * 0.11, Color(SessionSelectWorld.SKY_GLOW, 0.35))

	# ------------------------------------------------------------- mountains

	func _mountains(w: float, h: float) -> void:
		var base := h * 0.655
		_ridge(w, h, base - h * 0.10, h * 0.18, SessionSelectWorld.RIDGE_FAR, 2.0, 0.4, 15)
		_ridge(w, h, base - h * 0.045, h * 0.14, SessionSelectWorld.RIDGE_MID, 3.0, 1.7, 17)
		_ridge(w, h, base + h * 0.015, h * 0.095, SessionSelectWorld.RIDGE_NEAR, 4.1, 0.8, 19)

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
		_tree_band(w, base, h * 0.045, SessionSelectWorld.TREE_FAR, 24.0, 0)
		_tree_band(w, base + h * 0.018, h * 0.035, SessionSelectWorld.TREE_NEAR, 32.0, 13)

	func _tree_band(w: float, base_y: float, amp: float, col: Color,
			step: float, offset: int) -> void:
		# Individual overlapping crowns avoid a single, fragile concave polygon.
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
		# The low green shoulder the windmill and observatory stand on.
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

	func _foreground(w: float, h: float) -> void:
		# Rolling grass field.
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
		draw_colored_polygon(pts, SessionSelectWorld.GRASS)
		# Lit rim.
		var rim := PackedVector2Array()
		for p in pts:
			rim.append(p)
		rim.remove_at(rim.size() - 1)
		rim.remove_at(rim.size() - 1)
		draw_polyline(rim, SessionSelectWorld.GRASS_LIGHT, maxf(2.0, 4.0 * k), true)
		# Broad shade band, then a darker foreground shelf.
		draw_rect(Rect2(0, h * 0.90, w, h * 0.10),
			Color(SessionSelectWorld.GRASS_DARK, 0.55))
		draw_rect(Rect2(0, h * 0.955, w, h * 0.045),
			SessionSelectWorld.GRASS_SHADE)

		# Grass tufts.
		var tuft_col := Color(SessionSelectWorld.GRASS_SHADE, 0.55)
		for i in 34:
			var x := fmod(float(i) * 137.0 + 41.0, w)
			var y := h * (0.795 + fmod(float(i) * 0.071, 0.17))
			var s := 3.0 + fmod(float(i) * 1.7, 5.0)
			draw_line(Vector2(x, y), Vector2(x - s * 0.6, y - s), tuft_col, maxf(1.0, 1.6 * k), true)
			draw_line(Vector2(x, y), Vector2(x, y - s * 1.2), tuft_col, maxf(1.0, 1.6 * k), true)
			draw_line(Vector2(x, y), Vector2(x + s * 0.7, y - s * 0.8), tuft_col, maxf(1.0, 1.6 * k), true)
		for i in 9:
			var x := fmod(float(i) * 211.0 + 93.0, w)
			var y := h * (0.82 + fmod(float(i) * 0.093, 0.12))
			draw_circle(Vector2(x, y), maxf(2.0, 3.2 * k), Color("FFE08A"))
			draw_circle(Vector2(x, y), maxf(1.0, 1.5 * k), Color("F29A38"))

		# Trees and bushes flanking the playable area.
		_tree(Vector2(w * 0.035, h * 0.78), clampf(minf(w, h) * 0.105, 30.0, 82.0), 1.0)
		_tree(Vector2(w * 0.955, h * 0.755), clampf(minf(w, h) * 0.115, 34.0, 92.0), -1.0)
		_tree(Vector2(w * 0.205, h * 0.735), clampf(minf(w, h) * 0.072, 22.0, 58.0), 1.0)
		_tree(Vector2(w * 0.785, h * 0.742), clampf(minf(w, h) * 0.066, 20.0, 52.0), -1.0)
		_bush(Vector2(w * 0.115, h * 0.86), clampf(minf(w, h) * 0.055, 16.0, 42.0))
		_bush(Vector2(w * 0.245, h * 0.885), clampf(minf(w, h) * 0.043, 14.0, 32.0))
		_bush(Vector2(w * 0.735, h * 0.885), clampf(minf(w, h) * 0.050, 16.0, 38.0))
		_bush(Vector2(w * 0.83, h * 0.885), clampf(minf(w, h) * 0.060, 18.0, 46.0))
		_bush(Vector2(w * 0.96, h * 0.91), clampf(minf(w, h) * 0.050, 15.0, 38.0))

		# Foreground rocks, kept to the corners.
		_rock(Vector2(w * 0.035, h * 0.925), clampf(minf(w, h) * 0.070, 22.0, 52.0))
		_rock(Vector2(w * 0.095, h * 0.965), clampf(minf(w, h) * 0.050, 17.0, 38.0))
		_rock(Vector2(w * 0.905, h * 0.945), clampf(minf(w, h) * 0.060, 20.0, 46.0))

	func _rock(c: Vector2, s: float) -> void:
		var pts := PackedVector2Array([
			c + Vector2(-s, s * 0.30), c + Vector2(-s * 0.78, -s * 0.28),
			c + Vector2(-s * 0.25, -s * 0.68), c + Vector2(s * 0.48, -s * 0.54),
			c + Vector2(s, s * 0.08), c + Vector2(s * 0.68, s * 0.52),
			c + Vector2(-s * 0.20, s * 0.62),
		])
		draw_colored_polygon(pts, SessionSelectWorld.ROCK)
		var top := PackedVector2Array([
			c + Vector2(-s * 0.78, -s * 0.28), c + Vector2(-s * 0.25, -s * 0.68),
			c + Vector2(s * 0.48, -s * 0.54), c + Vector2(s * 0.28, -s * 0.20),
			c + Vector2(-s * 0.25, -s * 0.18),
		])
		draw_colored_polygon(top, SessionSelectWorld.ROCK_LIGHT)
		draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[4]]),
			SessionSelectWorld.ROCK_DARK, maxf(1.0, 1.4 * k), true)
		draw_line(c + Vector2(-s * 0.20, s * 0.58), c + Vector2(-s * 0.55, s * 0.02),
			Color(SessionSelectWorld.ROCK_SHADE, 0.55), maxf(1.0, 1.3 * k), true)

	func _bush(c: Vector2, s: float) -> void:
		draw_circle(c + Vector2(0, s * 0.28), s * 0.78, SessionSelectWorld.GRASS_DARK)
		draw_circle(c + Vector2(-s * 0.55, s * 0.10), s * 0.62, SessionSelectWorld.GRASS_DARK)
		draw_circle(c + Vector2(s * 0.52, s * 0.12), s * 0.66, SessionSelectWorld.GRASS_DARK)
		draw_circle(c + Vector2(-s * 0.20, -s * 0.24), s * 0.66, SessionSelectWorld.GRASS)
		draw_circle(c + Vector2(s * 0.32, -s * 0.18), s * 0.56, SessionSelectWorld.GRASS_LIGHT)
		draw_circle(c + Vector2(-s * 0.52, -s * 0.06), s * 0.38, SessionSelectWorld.GRASS_LIGHT)
		for i in 3:
			var a := -0.7 + float(i) * 0.55
			draw_circle(c + Vector2.from_angle(a) * s * 0.52, s * 0.10,
				Color("FFE08A"))

	func _tree(base: Vector2, s: float, side: float) -> void:
		draw_circle(base + Vector2(0, 3.0 * k), s * 0.48,
			Color(0.05, 0.20, 0.10, 0.12))
		var trunk_w := maxf(2.0, s * 0.16)
		draw_line(base, base + Vector2(side * s * 0.10, -s * 0.95),
			SessionSelectWorld.WOOD_DARK, trunk_w, true)
		draw_line(base + Vector2(side * s * 0.02, 0), base + Vector2(side * s * 0.04, -s * 0.72),
			Color("A06B40"), maxf(1.0, trunk_w * 0.36), true)
		var crown := base + Vector2(side * s * 0.08, -s * 1.02)
		draw_circle(crown + Vector2(-s * 0.42, s * 0.10), s * 0.44, SessionSelectWorld.GRASS_SHADE)
		draw_circle(crown + Vector2(s * 0.42, s * 0.12), s * 0.42, SessionSelectWorld.GRASS_SHADE)
		draw_circle(crown + Vector2(0, -s * 0.16), s * 0.52, SessionSelectWorld.GRASS_DARK)
		draw_circle(crown + Vector2(-s * 0.22, -s * 0.30), s * 0.34, SessionSelectWorld.GRASS_DARK)
		draw_circle(crown + Vector2(-s * 0.24, -s * 0.34), s * 0.26, SessionSelectWorld.GRASS)
		draw_circle(crown + Vector2(s * 0.18, -s * 0.16), s * 0.24, SessionSelectWorld.GRASS_LIGHT)

	# ------------------------------------------------------------- landmarks

	func _windmill(base: Vector2, s: float) -> void:
		# A grassy knoll under the mill.
		draw_colored_polygon(PackedVector2Array([
			base + Vector2(-s * 1.9, s * 0.9), base + Vector2(-s * 0.9, s * 0.10),
			base + Vector2(s * 0.15, s * 0.02), base + Vector2(s * 1.7, s * 0.58),
			base + Vector2(s * 1.9, s * 0.95),
		]), SessionSelectWorld.GRASS_DARK)
		draw_polyline(PackedVector2Array([
			base + Vector2(-s * 1.9, s * 0.9), base + Vector2(-s * 0.9, s * 0.10),
			base + Vector2(s * 0.15, s * 0.02), base + Vector2(s * 1.7, s * 0.58),
		]), SessionSelectWorld.GRASS_LIGHT, maxf(1.0, 2.0 * k), true)

		# White tower with a cool shaded side.
		var top_y := base.y - s * 1.62
		var bottom_y := base.y + s * 0.18
		var top_half := s * 0.34
		var bottom_half := s * 0.60
		draw_colored_polygon(PackedVector2Array([
			Vector2(base.x - bottom_half, bottom_y),
			Vector2(base.x - top_half, top_y),
			Vector2(base.x + top_half, top_y),
			Vector2(base.x + bottom_half, bottom_y),
		]), Color("F5F2E5"))
		draw_colored_polygon(PackedVector2Array([
			Vector2(base.x + top_half * 0.10, top_y),
			Vector2(base.x + top_half, top_y),
			Vector2(base.x + bottom_half, bottom_y),
			Vector2(base.x + bottom_half * 0.15, bottom_y),
		]), Color("D6D8CD"))
		# Cap and door.
		draw_colored_polygon(PackedVector2Array([
			Vector2(base.x - top_half * 1.30, top_y),
			Vector2(base.x, top_y - s * 0.48),
			Vector2(base.x + top_half * 1.30, top_y),
		]), Color("4D7A83"))
		draw_rect(Rect2(base.x - s * 0.20, bottom_y - s * 0.44, s * 0.40, s * 0.44),
			Color("6A4A31"))
		draw_rect(Rect2(base.x - s * 0.07, top_y + s * 0.30, s * 0.14, s * 0.20),
			Color("7DAEB2"))
		# Hub and four blades.
		var hub := Vector2(base.x, top_y - s * 0.05)
		draw_circle(hub, s * 0.12, SessionSelectWorld.WOOD_DARK)
		for i in 4:
			var a := float(i) * PI * 0.5 + 0.45
			var dir := Vector2.from_angle(a)
			var perp := Vector2(-dir.y, dir.x)
			var tip := hub + dir * s * 1.32
			draw_colored_polygon(PackedVector2Array([
				hub + perp * s * 0.06, tip + perp * s * 0.12,
				tip - perp * s * 0.10, hub - perp * s * 0.06,
			]), Color("F7F3E4"))
			draw_line(hub, tip, SessionSelectWorld.WOOD_DARK,
				maxf(1.0, 1.4 * k), true)
			# Lattice rung.
			var mid := hub + dir * s * 0.72
			draw_line(mid - perp * s * 0.04, mid + perp * s * 0.07,
				Color("B9C7C0"), maxf(1.0, 1.2 * k), true)

	func _observatory(base: Vector2, s: float) -> void:
		# Rocky headland, a grassy crown, then the white dome.
		draw_colored_polygon(PackedVector2Array([
			base + Vector2(-s * 1.8, s * 1.05), base + Vector2(-s * 1.25, s * 0.18),
			base + Vector2(-s * 0.15, s * 0.02), base + Vector2(s * 0.95, s * 0.20),
			base + Vector2(s * 1.85, s * 0.90), base + Vector2(s * 1.5, s * 1.15),
		]), SessionSelectWorld.GRASS_DARK)
		draw_colored_polygon(PackedVector2Array([
			base + Vector2(-s * 1.30, s * 1.02), base + Vector2(-s * 1.05, s * 0.54),
			base + Vector2(-s * 0.10, s * 0.40), base + Vector2(s * 0.85, s * 0.55),
			base + Vector2(s * 1.35, s * 1.02),
		]), SessionSelectWorld.ROCK)
		draw_polyline(PackedVector2Array([
			base + Vector2(-s * 1.25, s * 0.18), base + Vector2(-s * 0.15, s * 0.02),
			base + Vector2(s * 0.95, s * 0.20), base + Vector2(s * 1.85, s * 0.90),
		]), SessionSelectWorld.GRASS_LIGHT, maxf(1.0, 2.4 * k), true)
		draw_line(base + Vector2(-s * 0.75, s * 0.60), base + Vector2(-s * 0.45, s * 0.96),
			Color(SessionSelectWorld.ROCK_SHADE, 0.55), maxf(1.0, 1.6 * k), true)
		draw_line(base + Vector2(s * 0.62, s * 0.58), base + Vector2(s * 0.82, s * 0.94),
			Color(SessionSelectWorld.ROCK_SHADE, 0.55), maxf(1.0, 1.6 * k), true)

		var body_w := s * 1.55
		var body_h := s * 0.82
		var body := Rect2(base.x - body_w * 0.5, base.y - body_h, body_w, body_h)
		draw_rect(body, Color("F7F4E8"))
		draw_rect(Rect2(body.end.x - body_w * 0.28, body.position.y, body_w * 0.28, body_h),
			Color("D8DAD0"))
		# Stone courses.
		for i in 2:
			var y := body.position.y + body_h * (0.40 + 0.25 * float(i))
			draw_line(Vector2(body.position.x, y), Vector2(body.end.x, y),
				Color(0.35, 0.42, 0.45, 0.18), maxf(1.0, 1.2 * k), true)
		# Dome.
		var dome_c := Vector2(base.x, base.y - body_h)
		var dome_r := body_w * 0.52
		var dome := PackedVector2Array()
		dome.append(Vector2(dome_c.x - dome_r, dome_c.y))
		for i in 18:
			var a := PI + PI * float(i) / 17.0
			dome.append(dome_c + Vector2(cos(a), sin(a)) * dome_r)
		dome.append(Vector2(dome_c.x + dome_r, dome_c.y))
		draw_colored_polygon(dome, Color("F9F6EB"))
		# Shaded right half of the dome.
		var shade := PackedVector2Array()
		shade.append(dome_c)
		for i in 10:
			var a := -PI * 0.5 + PI * 0.5 * float(i) / 9.0
			shade.append(dome_c + Vector2(cos(a), sin(a)) * dome_r)
		shade.append(Vector2(dome_c.x + dome_r, dome_c.y))
		draw_colored_polygon(shade, Color("D9DBD2"))
		draw_arc(dome_c, dome_r, PI, TAU, 32, Color("AEB9B6"),
			maxf(1.0, 1.6 * k), true)
		# Slit and telescope.
		draw_rect(Rect2(dome_c.x - dome_r * 0.11, dome_c.y - dome_r * 0.96,
			dome_r * 0.22, dome_r * 0.72), Color("53707A"))
		var scope_base := dome_c + Vector2(dome_r * 0.20, -dome_r * 0.52)
		var scope_tip := scope_base + Vector2(dome_r * 0.92, -dome_r * 0.72)
		draw_line(scope_base, scope_tip, Color("46616A"),
			maxf(2.2, s * 0.13), true)
		draw_circle(scope_tip, maxf(2.0, s * 0.075), Color("D7E0DA"))
		draw_arc(scope_tip, maxf(3.0, s * 0.11), 0, TAU, 16,
			Color("46616A"), maxf(1.0, s * 0.025), true)
		# Door and path.
		draw_rect(Rect2(base.x - s * 0.17, base.y - s * 0.42, s * 0.34, s * 0.42),
			Color("5D7A80"))
		draw_circle(base + Vector2(s * 0.02, -s * 0.22), s * 0.025, Color("FFE08A"))

	func _corner_leaves(w: float, h: float) -> void:
		# Hanging branches frame the top corners without covering the header.
		_branch(Vector2(-w * 0.01, -h * 0.01), Vector2(w * 0.17, h * 0.12), 1.0)
		_branch(Vector2(w * 1.01, -h * 0.015), Vector2(w * 0.82, h * 0.11), -1.0)

	func _branch(from: Vector2, to: Vector2, side: float) -> void:
		draw_line(from, to, Color("3D7A4E"), maxf(2.0, 4.0 * k), true)
		var n := 5
		for i in n:
			var t := 0.18 + 0.68 * float(i) / float(n - 1)
			var p := from.lerp(to, t)
			var dir := (to - from).normalized()
			var nrm := Vector2(-dir.y, dir.x) * side
			var leaf_len := maxf(12.0, 20.0 * k) * (1.0 - t * 0.35)
			var tip := p + nrm * leaf_len + dir * (4.0 if i % 2 == 0 else -4.0)
			draw_colored_polygon(PackedVector2Array([
				p, p + dir * leaf_len * 0.34 + nrm * leaf_len * 0.20,
				tip, p - dir * leaf_len * 0.26 + nrm * leaf_len * 0.16,
			]), Color("4E9A5C"))
			draw_line(p, tip, Color("2E6B40"), maxf(1.0, 1.2 * k), true)
		# A couple of lighter leaves on the inner edge.
		for i in 3:
			var p := from.lerp(to, 0.24 + 0.20 * float(i))
			draw_circle(p + Vector2(0, 16.0 * k) * side, maxf(2.0, 4.0 * k),
				Color("7BCB72"))


class _Life extends Control:
	var k: float = 1.0
	var _t: float = 0.0
	var _dirty: float = 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)
		set_process(false)

	func advance(delta: float) -> void:
		_t += delta
		_dirty += delta
		if _dirty >= 0.12:
			_dirty = 0.0
			queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		var drift := fmod(_t * 5.5, w + 300.0)
		_cloud(Vector2(w * 0.08 + drift * 0.30 - 170.0, h * 0.155),
			clampf(minf(w, h) * 0.075, 18.0, 64.0), 0.92)
		_cloud(Vector2(w * 0.42 + drift * 0.18 - 90.0, h * 0.105),
			clampf(minf(w, h) * 0.055, 14.0, 46.0), 0.78)
		_cloud(Vector2(w * 0.67 + drift * 0.25 - 240.0, h * 0.245),
			clampf(minf(w, h) * 0.045, 12.0, 38.0), 0.66)
		_cloud(Vector2(w * 0.93 + drift * 0.20 - 360.0, h * 0.125),
			clampf(minf(w, h) * 0.060, 16.0, 48.0), 0.72)
		# A pair of distant birds.
		var bird_c := Vector2(w * 0.60 + sin(_t * 0.24) * 18.0, h * 0.30)
		_bird(bird_c, 7.0 * k, 0.45)
		_bird(bird_c + Vector2(20.0 * k, -8.0 * k), 5.0 * k, 0.32)

	func _cloud(c: Vector2, s: float, alpha: float) -> void:
		var body := Color(1.0, 0.99, 0.96, alpha)
		var shade := Color(0.70, 0.85, 0.88, alpha * 0.24)
		draw_circle(c + Vector2(-s * 0.50, s * 0.20), s * 0.62, shade)
		draw_circle(c + Vector2(0, s * 0.16), s * 0.80, shade)
		draw_circle(c + Vector2(s * 0.60, s * 0.22), s * 0.56, shade)
		draw_circle(c + Vector2(-s * 0.55, s * 0.08), s * 0.55, body)
		draw_circle(c + Vector2(0, -s * 0.05), s * 0.76, body)
		draw_circle(c + Vector2(s * 0.55, s * 0.06), s * 0.52, body)
		draw_circle(c + Vector2(-s * 0.18, -s * 0.32), s * 0.44, body)
		draw_circle(c + Vector2(s * 0.25, -s * 0.24), s * 0.36, body)
		draw_circle(c + Vector2(-s * 0.25, -s * 0.32), s * 0.20,
			Color(1, 1, 1, alpha * 0.68))

	func _bird(c: Vector2, s: float, alpha: float) -> void:
		var col := Color(0.10, 0.30, 0.36, alpha)
		draw_polyline(PackedVector2Array([
			c + Vector2(-s, 0), c + Vector2(-s * 0.35, -s * 0.55),
			c + Vector2(0, 0), c + Vector2(s * 0.35, -s * 0.55), c + Vector2(s, 0),
		]), col, maxf(1.0, 1.5 * k), true)
