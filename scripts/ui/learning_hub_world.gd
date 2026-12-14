class_name LearningHubWorld
extends Control

## The illustrated landscape behind the Learning Hub.
##
## Two layers, separated the same way Session Select separates them:
##   _Backdrop  static scenery. Redraws only when the viewport changes.
##   _Life      drifting clouds, birds and a few floating specks, redrawn at
##              ~8 fps and only while Motion.enabled() and
##              Quality.ambient_enabled are both on.
##
## The palette is taken from SessionSelectWorld on purpose: the two screens are
## neighbouring chapters of one world, so their sky, grass and rock cannot
## drift apart. The composition here is the Learning Hub's own - a wide teal
## sky, a mountain range, a forest line and an open grass clearing that the five
## destination portals stand on.
##
## Everything is original vector art. Nothing here is gameplay: the node ignores
## the mouse and owns no data.

## Reference-specific tints the shared world palette does not carry.
const SNOW := Color("E4F7F3")
const TREE_DARK := Color("17624C")
const TREE_MID := Color("2E8F63")
const TREE_LIGHT := Color("4CB269")
const BUSH_LIGHT := Color("74C868")
const BLOSSOM := Color("FFE08A")
const BRANCH := Color("3D7A4E")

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
	if _backdrop != null:
		_backdrop.k = k
		_backdrop.queue_redraw()
	if _life != null:
		_life.k = k
		_life.queue_redraw()


## Called once per frame by the screen. Does nothing at all when the learner has
## turned animation off or the quality preset is LOW, which is what keeps the
## still frame free of a redraw loop.
func advance_time(delta: float) -> void:
	if not Motion.enabled() or not Quality.ambient_enabled:
		return
	_t += delta
	if _life != null:
		_life.advance(delta)


class _Backdrop extends Control:
	var k: float = 1.0

	## Baked backdrop texture (see `_bake`): this layer is static, but its
	## ~500 canvas primitives (forest bands, tufts, decorations) were
	## submitted to the GPU on EVERY frame of every screen that shows it -
	## the sims included, where it is mostly covered by opaque panels.
	## Painting it once into a texture costs exactly one textured quad per
	## frame. The direct painters below remain the fallback until the bake
	## lands (and forever on headless, where there is nothing to capture).
	var _tex: Texture2D = null
	var _baking: bool = false
	var _bake_key: String = ""
	var _bake_vp: SubViewport = null
	## True for the throwaway painter instance inside the bake viewport.
	var _suppress_bake: bool = false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(_on_resized)
		if not _suppress_bake:
			call_deferred("_bake")

	func _exit_tree() -> void:
		if is_instance_valid(_bake_vp):
			_bake_vp.queue_free()
		_bake_vp = null

	func _on_resized() -> void:
		queue_redraw()
		if not _suppress_bake:
			call_deferred("_bake")

	## Renders this layer once into a texture via a root-hosted SubViewport
	## (hosting inside the screen's clipped containers suppresses rendering
	## on the Compatibility/Android path - see the First Law bake). The
	## capture is validated before use; a failed capture simply leaves the
	## direct painters in charge.
	func _bake() -> void:
		if _baking or _suppress_bake:
			return
		if DisplayServer.get_name() == "headless":
			return
		if size.x <= 10.0 or size.y <= 10.0:
			return
		var key: String = "%dx%d" % [int(size.x), int(size.y)]
		if key == _bake_key and _tex != null:
			return
		_baking = true
		var vp := SubViewport.new()
		vp.size = Vector2i(int(size.x), int(size.y))
		vp.transparent_bg = false
		vp.disable_3d = true
		var painter: Control = LearningHubWorld._Backdrop.new()
		painter.set("_suppress_bake", true)
		painter.set("k", k)
		painter.size = size
		vp.add_child(painter)
		get_tree().root.add_child(vp)
		_bake_vp = vp
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		for settle in 4:
			await RenderingServer.frame_post_draw
		if is_instance_valid(self):
			var still_current: bool = key == "%dx%d" % [int(size.x), int(size.y)]
			var img: Image = null
			for attempt in 3:
				img = vp.get_texture().get_image()
				if still_current and _bake_valid(img):
					break
				painter.queue_redraw()
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
			if still_current and _bake_valid(img):
				_tex = ImageTexture.create_from_image(img)
				_bake_key = key
				queue_redraw()
		if is_instance_valid(vp):
			vp.queue_free()
		_bake_vp = null
		_baking = false

	func _bake_valid(img: Image) -> bool:
		if img == null:
			return false
		var w: int = img.get_width()
		var h: int = img.get_height()
		if w < 16 or h < 16:
			return false
		# Sky overhead is teal (green well above red); an unrendered
		# capture is flat clear colour and fails this.
		var top: Color = img.get_pixel(int(w * 0.05), int(h * 0.05))
		if not (top.g > top.r + 0.15 and top.a > 0.9):
			return false
		var lo: float = 1.0
		var hi: float = 0.0
		for fy in [0.1, 0.5, 0.9]:
			for fx in [0.1, 0.5, 0.9]:
				var c: Color = img.get_pixel(int(w * fx), int(h * fy))
				lo = minf(lo, minf(c.r, minf(c.g, c.b)))
				hi = maxf(hi, maxf(c.r, maxf(c.g, c.b)))
		return hi - lo > 0.15

	func _draw() -> void:
		if _tex != null:
			draw_texture(_tex, Vector2.ZERO)
			return
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		_sky(w, h)
		_sun(w, h)
		_still_clouds(w, h)
		_mountains(w, h)
		_forest(w, h)
		_hills(w, h)
		_clearing(w, h)
		_corner_leaves(w, h)

	# ------------------------------------------------------------------ sky

	func _sky(w: float, h: float) -> void:
		var steps: int = 30
		for i in steps:
			var t0 := float(i) / float(steps)
			var t1 := float(i + 1) / float(steps)
			var c: Color
			if t0 < 0.55:
				c = SessionSelectWorld.SKY_TOP.lerp(SessionSelectWorld.SKY_MID,
					clampf(t0 / 0.55, 0.0, 1.0))
			else:
				c = SessionSelectWorld.SKY_MID.lerp(SessionSelectWorld.SKY_LOW,
					clampf((t0 - 0.55) / 0.45, 0.0, 1.0))
			draw_rect(Rect2(0.0, h * t0, w, h * (t1 - t0) + 1.0), c)

	func _sun(w: float, h: float) -> void:
		# A high sun behind the title banner: warm rays, no visible disc, so the
		# light reads as coming from above the screen rather than from a lamp.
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
		draw_circle(sun, h * 0.30, Color(SessionSelectWorld.SKY_GLOW, 0.20))

	func _still_clouds(w: float, h: float) -> void:
		# The quiet layer. The moving copies live in _Life; these give the frame
		# its shape when animation is switched off.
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
		var base := h * 0.605
		_peak_band(w, base - h * 0.055, h * 0.235, 6, SessionSelectWorld.RIDGE_FAR,
			Color("9FE3DD"), 0.0, true)
		_peak_band(w, base + h * 0.008, h * 0.175, 5, SessionSelectWorld.RIDGE_MID,
			Color("6FC9BD"), 1.7, false)
		_peak_band(w, base + h * 0.052, h * 0.120, 7, SessionSelectWorld.RIDGE_NEAR,
			Color("45A89B"), 0.8, false)

	## One row of overlapping triangular peaks with a lit western face, and (on
	## the furthest row only) a snow cap, exactly as the reference paints them.
	func _peak_band(w: float, base: float, height: float, count: int,
			col: Color, lit: Color, phase: float, snow: bool) -> void:
		var step: float = w / float(count)
		for i in count:
			var t := float(i)
			var cx: float = step * (t + 0.5) + sin(t * 2.1 + phase) * step * 0.16
			var hh: float = height * (0.62 + 0.38 * absf(sin(t * 1.27 + phase)))
			var half: float = step * (0.62 + 0.16 * absf(cos(t * 1.9 + phase)))
			var apex := Vector2(cx, base - hh)
			var left := Vector2(cx - half, base + 1.0)
			var right := Vector2(cx + half, base + 1.0)
			draw_colored_polygon(PackedVector2Array([left, apex, right]), col)
			# Sunlit face on the left of each peak.
			draw_colored_polygon(PackedVector2Array([
				left, apex, Vector2(cx - half * 0.10, base + 1.0),
			]), Color(lit, 0.75))
			if snow and hh > height * 0.72:
				var cap: float = hh * 0.22
				var cap_half: float = half * (cap / hh)
				draw_colored_polygon(PackedVector2Array([
					Vector2(apex.x - cap_half, apex.y + cap),
					apex,
					Vector2(apex.x + cap_half, apex.y + cap),
					Vector2(apex.x + cap_half * 0.30, apex.y + cap * 0.62),
					Vector2(apex.x - cap_half * 0.34, apex.y + cap * 0.78),
				]), LearningHubWorld.SNOW)

	# ---------------------------------------------------------------- forest

	func _forest(w: float, h: float) -> void:
		var base := h * 0.652
		_crown_band(w, base, h * 0.052, LearningHubWorld.TREE_MID, 26.0, 0)
		_crown_band(w, base + h * 0.020, h * 0.042, LearningHubWorld.TREE_DARK, 34.0, 11)
		_crown_band(w, base + h * 0.036, h * 0.030, Color("12503E"), 44.0, 5)

	func _crown_band(w: float, base_y: float, amp: float, col: Color,
			step: float, offset: int) -> void:
		draw_rect(Rect2(0, base_y - amp * 0.15, w, amp * 3.0), col)
		var x: float = -step * 0.5
		var i: int = offset
		while x <= w + step:
			var hh := amp * (0.58 + 0.52 * absf(sin(float(i) * 1.31)))
			draw_circle(Vector2(x, base_y - hh * 0.34), hh * 0.74, col)
			draw_circle(Vector2(x - step * 0.30, base_y - hh * 0.10), hh * 0.50, col)
			draw_circle(Vector2(x + step * 0.30, base_y - hh * 0.08), hh * 0.44, col)
			x += step
			i += 1

	# ---------------------------------------------------------------- ground

	func _hills(w: float, h: float) -> void:
		# Two soft green shoulders framing the clearing.
		draw_colored_polygon(PackedVector2Array([
			Vector2(0, h * 0.640), Vector2(w * 0.12, h * 0.628),
			Vector2(w * 0.26, h * 0.672), Vector2(w * 0.38, h * 0.760),
			Vector2(0, h * 0.790),
		]), Color("3E9A63"))
		draw_colored_polygon(PackedVector2Array([
			Vector2(w * 1.0, h * 0.632), Vector2(w * 0.88, h * 0.622),
			Vector2(w * 0.74, h * 0.668), Vector2(w * 0.62, h * 0.762),
			Vector2(w, h * 0.788),
		]), Color("378F5C"))

	func _clearing(w: float, h: float) -> void:
		# The wide grass field the portals stand on.
		var top := h * 0.735
		var pts := PackedVector2Array([
			Vector2(0, top + h * 0.018),
			Vector2(w * 0.15, top - h * 0.010),
			Vector2(w * 0.32, top + h * 0.008),
			Vector2(w * 0.50, top - h * 0.012),
			Vector2(w * 0.68, top + h * 0.010),
			Vector2(w * 0.85, top - h * 0.006),
			Vector2(w, top + h * 0.020),
			Vector2(w, h), Vector2(0, h),
		])
		draw_colored_polygon(pts, SessionSelectWorld.GRASS)
		var rim := PackedVector2Array()
		for i in pts.size() - 2:
			rim.append(pts[i])
		draw_polyline(rim, SessionSelectWorld.GRASS_LIGHT, maxf(2.0, 4.0 * k), true)
		draw_rect(Rect2(0, h * 0.905, w, h * 0.095),
			Color(SessionSelectWorld.GRASS_DARK, 0.50))
		draw_rect(Rect2(0, h * 0.958, w, h * 0.042),
			SessionSelectWorld.GRASS_SHADE)

		# Tufts and small flowers, spread deterministically across the field.
		var tuft := Color(SessionSelectWorld.GRASS_SHADE, 0.52)
		for i in 40:
			var x := fmod(float(i) * 149.0 + 37.0, w)
			var y := h * (0.770 + fmod(float(i) * 0.083, 0.185))
			var s := 3.0 + fmod(float(i) * 1.9, 6.0)
			draw_line(Vector2(x, y), Vector2(x - s * 0.6, y - s), tuft,
				maxf(1.0, 1.6 * k), true)
			draw_line(Vector2(x, y), Vector2(x, y - s * 1.25), tuft,
				maxf(1.0, 1.6 * k), true)
			draw_line(Vector2(x, y), Vector2(x + s * 0.7, y - s * 0.8), tuft,
				maxf(1.0, 1.6 * k), true)
		for i in 11:
			var x := fmod(float(i) * 197.0 + 81.0, w)
			var y := h * (0.790 + fmod(float(i) * 0.097, 0.150))
			draw_circle(Vector2(x, y), maxf(2.0, 3.0 * k), LearningHubWorld.BLOSSOM)
			draw_circle(Vector2(x, y), maxf(1.0, 1.4 * k), Color("F29A38"))

		# Foreground furniture, kept to the corners so the five doors stay clear.
		_bush(Vector2(w * 0.045, h * 0.905), clampf(minf(w, h) * 0.052, 15.0, 40.0))
		_bush(Vector2(w * 0.130, h * 0.952), clampf(minf(w, h) * 0.040, 13.0, 31.0))
		_bush(Vector2(w * 0.960, h * 0.940), clampf(minf(w, h) * 0.046, 14.0, 35.0))
		_rock(Vector2(w * 0.022, h * 0.972), clampf(minf(w, h) * 0.072, 21.0, 52.0))
		_rock(Vector2(w * 0.074, h * 0.992), clampf(minf(w, h) * 0.048, 15.0, 34.0))
		_rock(Vector2(w * 0.986, h * 0.988), clampf(minf(w, h) * 0.058, 18.0, 42.0))

	func _rock(c: Vector2, s: float) -> void:
		var pts := PackedVector2Array([
			c + Vector2(-s, s * 0.30), c + Vector2(-s * 0.78, -s * 0.30),
			c + Vector2(-s * 0.22, -s * 0.70), c + Vector2(s * 0.48, -s * 0.54),
			c + Vector2(s, s * 0.06), c + Vector2(s * 0.66, s * 0.54),
			c + Vector2(-s * 0.22, s * 0.64),
		])
		draw_colored_polygon(pts, SessionSelectWorld.ROCK)
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(-s * 0.78, -s * 0.30), c + Vector2(-s * 0.22, -s * 0.70),
			c + Vector2(s * 0.48, -s * 0.54), c + Vector2(s * 0.26, -s * 0.18),
			c + Vector2(-s * 0.26, -s * 0.16),
		]), SessionSelectWorld.ROCK_LIGHT)
		draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[4]]),
			SessionSelectWorld.ROCK_DARK, maxf(1.0, 1.4 * k), true)

	func _bush(c: Vector2, s: float) -> void:
		draw_circle(c + Vector2(0, s * 0.28), s * 0.76, SessionSelectWorld.GRASS_DARK)
		draw_circle(c + Vector2(-s * 0.54, s * 0.10), s * 0.60, SessionSelectWorld.GRASS_DARK)
		draw_circle(c + Vector2(s * 0.50, s * 0.12), s * 0.64, SessionSelectWorld.GRASS_DARK)
		draw_circle(c + Vector2(-s * 0.18, -s * 0.24), s * 0.64, SessionSelectWorld.GRASS)
		draw_circle(c + Vector2(s * 0.30, -s * 0.16), s * 0.52, LearningHubWorld.BUSH_LIGHT)
		draw_circle(c + Vector2(-s * 0.50, -s * 0.04), s * 0.34, LearningHubWorld.BUSH_LIGHT)
		for i in 3:
			var a := -0.8 + float(i) * 0.62
			draw_circle(c + Vector2.from_angle(a) * s * 0.50, s * 0.10,
				LearningHubWorld.BLOSSOM)

	# -------------------------------------------------------------- framing

	func _corner_leaves(w: float, h: float) -> void:
		_branch(Vector2(-w * 0.01, -h * 0.015), Vector2(w * 0.17, h * 0.115), 1.0)
		_branch(Vector2(w * 1.01, -h * 0.020), Vector2(w * 0.83, h * 0.100), -1.0)

	func _branch(from: Vector2, to: Vector2, side: float) -> void:
		draw_line(from, to, LearningHubWorld.BRANCH, maxf(2.0, 4.0 * k), true)
		var dir := (to - from).normalized()
		var nrm := Vector2(-dir.y, dir.x) * side
		for i in 5:
			var t := 0.16 + 0.70 * float(i) / 4.0
			var p := from.lerp(to, t)
			var leaf_len := maxf(11.0, 19.0 * k) * (1.0 - t * 0.32)
			var tip := p + nrm * leaf_len + dir * (4.0 if i % 2 == 0 else -4.0)
			draw_colored_polygon(PackedVector2Array([
				p, p + dir * leaf_len * 0.34 + nrm * leaf_len * 0.20,
				tip, p - dir * leaf_len * 0.26 + nrm * leaf_len * 0.16,
			]), Color("4E9A5C") if i % 2 == 0 else Color("3E8443"))
			draw_line(p, tip, Color("2E6B40"), maxf(1.0, 1.2 * k), true)
			draw_circle(p + Vector2(0, 12.0 * k) * side,
				maxf(1.6, 2.6 * k), Color("7BCB72", 0.75))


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
		var drift := fmod(_t * 5.0, w + 320.0)
		_cloud(Vector2(w * 0.20 + drift * 0.26 - 170.0, h * 0.175),
			clampf(minf(w, h) * 0.052, 14.0, 44.0), 0.66)
		_cloud(Vector2(w * 0.62 + drift * 0.19 - 210.0, h * 0.100),
			clampf(minf(w, h) * 0.044, 12.0, 38.0), 0.56)
		_cloud(Vector2(w * 0.88 + drift * 0.23 - 300.0, h * 0.220),
			clampf(minf(w, h) * 0.038, 11.0, 32.0), 0.48)

		# Distant birds crossing the clearing.
		var c := Vector2(w * 0.34 + sin(_t * 0.22) * 26.0, h * 0.30)
		_bird(c, 6.5 * k, 0.40)
		_bird(c + Vector2(19.0 * k, -7.0 * k), 4.6 * k, 0.28)

		# Pollen motes rising out of the grass.
		for i in 7:
			var phase := float(i) * 0.9
			var mx := w * (0.08 + fmod(float(i) * 0.137, 0.84))
			var my := h * 0.86 - fmod(_t * 9.0 + float(i) * 37.0, h * 0.30)
			var a := 0.16 + 0.16 * absf(sin(_t * 1.2 + phase))
			draw_circle(Vector2(mx + sin(_t * 0.7 + phase) * 8.0 * k, my),
				maxf(1.2, 2.0 * k), Color(1.0, 0.97, 0.78, a))

	func _cloud(c: Vector2, s: float, alpha: float) -> void:
		var body := Color(1.0, 0.995, 0.97, alpha)
		draw_circle(c + Vector2(-s * 0.52, s * 0.20), s * 0.56, body)
		draw_circle(c + Vector2(0, s * 0.06), s * 0.72, body)
		draw_circle(c + Vector2(s * 0.54, s * 0.16), s * 0.48, body)
		draw_circle(c + Vector2(-s * 0.16, -s * 0.30), s * 0.40, body)

	func _bird(c: Vector2, s: float, alpha: float) -> void:
		var col := Color(0.07, 0.27, 0.33, alpha)
		draw_polyline(PackedVector2Array([
			c + Vector2(-s, 0), c + Vector2(-s * 0.35, -s * 0.55),
			c + Vector2(0, 0), c + Vector2(s * 0.35, -s * 0.55), c + Vector2(s, 0),
		]), col, maxf(1.0, 1.5 * k), true)
