class_name AdventureWorldMap
extends Control

## The illustrated 2D world behind Select Laws.
##
## This is scenery, not navigation. It paints the teal adventure valley, the
## layered mountains, the floating islands the three destination signs stand
## on, the stone road that connects them, and the foreground the mascot stands
## on. Every interactive control lives in the screen's map layer ABOVE this,
## so decoration can never swallow a tap.
##
## Two canvas items, on purpose:
##
##   _Backdrop  static. Mountains, water, islands, road, foreground. Redrawn
##              only when the viewport changes, so its cost is a resize cost,
##              not a per-frame cost.
##   _Life      animated. Cloud drift, a highlight travelling the road, water
##              shimmer, the active island's soft aura and a few motes. It runs
##              at a capped 20 fps and only when Motion and Quality.ambient
##              both allow ambient animation, which is the project's existing
##              reduced-motion contract.
##
## All geometry is original, drawn with `_draw()` primitives: no flattened
## screenshot, no third-party art, crisp at every landscape size.

const SKY_TOP := Color("146E80")
const SKY_MID := Color("2AA3A4")
const SKY_LOW := Color("8EE3D4")
const HAZE := Color("D8F7EB")
const WATER_TOP := Color("2AA6A2")
const WATER_BOTTOM := Color("0F6C7A")
const MOUNT_FAR := Color("35888B")
const MOUNT_MID := Color("28797A")
const MOUNT_NEAR := Color("1D6360")
const SNOW := Color("E3F6EE")
const GRASS_DARK := Color("2F7F53")
const GRASS := Color("3E9E64")
const GRASS_LIGHT := Color("63BE7C")
const ROCK := Color("6F4F38")
const ROCK_DARK := Color("523827")
const ROCK_LIGHT := Color("8A6446")
const STONE := Color("DDC9A0")
const STONE_DARK := Color("A9875B")
const STONE_LIGHT := Color("EFE0BE")
const GOLD := Color("FFC857")
const CREAM := Color("FFF0D2")

var k: float = 1.0
var cards: Array[Rect2] = []
var mascot_rect := Rect2()
var active_index: int = 0
var path: PackedVector2Array = PackedVector2Array()

var _back: _Backdrop
var _life: _Life

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back = _Backdrop.new()
	_back.host = self
	_back.set_anchors_preset(Control.PRESET_FULL_RECT)
	_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_back)
	_life = _Life.new()
	_life.host = self
	_life.set_anchors_preset(Control.PRESET_FULL_RECT)
	_life.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_life)

## Called by the screen after it has placed its destination signs. Rects are in
## viewport space; this control covers the whole viewport.
func set_layout(destinations: Array[Rect2], mascot: Rect2, current: int) -> void:
	cards = destinations.duplicate()
	mascot_rect = mascot
	active_index = current
	path = _build_path()
	if _back != null:
		_back.queue_redraw()
	if _life != null:
		_life.refresh()

## Samples the two connecting roads once, so the static road and the travelling
## highlight always agree about where the path is.
func _build_path() -> PackedVector2Array:
	var out := PackedVector2Array()
	if cards.size() < 2:
		return out
	for i in range(cards.size() - 1):
		var a: Rect2 = cards[i]
		var b: Rect2 = cards[i + 1]
		# The road runs along the islands' front ledges, just below the signs, so
		# the whole connection is visible even though the signs occupy the upper
		# two thirds of the map.
		var p0 := Vector2(a.get_center().x + a.size.x * 0.30, a.end.y + a.size.y * 0.025)
		var p1 := Vector2(b.get_center().x - b.size.x * 0.30, b.end.y + b.size.y * 0.025)
		var low: float = maxf(p0.y, p1.y)
		var ctrl := Vector2((p0.x + p1.x) * 0.5,
			low + maxf(22.0, a.size.y * 0.18))
		var steps: int = 34
		for s in steps + 1:
			if i > 0 and s == 0:
				continue
			var t := float(s) / float(steps)
			out.append(_quad(p0, ctrl, p1, t))
	return out

static func _quad(a: Vector2, c: Vector2, b: Vector2, t: float) -> Vector2:
	var it := 1.0 - t
	return a * it * it + c * 2.0 * it * t + b * t * t

class _Backdrop extends Control:
	var host: AdventureWorldMap
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)
	func _draw() -> void:
		if host == null:
			return
		AdventureWorldMap._paint_backdrop(self, size, host.k, host.cards,
			host.mascot_rect, host.path)

class _Life extends Control:
	var host: AdventureWorldMap
	var _t: float = 0.0
	var _acc: float = 0.0
	var _running: bool = false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)
		refresh()

	func refresh() -> void:
		_running = Motion.enabled() and Quality.ambient_enabled
		set_process(_running)
		_t = 0.0
		queue_redraw()

	func _process(delta: float) -> void:
		if host == null:
			return
		if not (Motion.enabled() and Quality.ambient_enabled):
			set_process(false)
			return
		_t += delta
		_acc += delta
		if _acc < 0.05:
			return
		_acc = 0.0
		queue_redraw()

	func _draw() -> void:
		if host == null:
			return
		AdventureWorldMap._paint_life(self, size, host.k, host.cards,
			host.path, host.active_index, _t)

# =============================================================== static world

static func _paint_backdrop(ci: CanvasItem, sz: Vector2, k: float,
		cards: Array[Rect2], mascot: Rect2, path: PackedVector2Array) -> void:
	if sz.x < 8.0 or sz.y < 8.0:
		return
	var w: float = sz.x
	var h: float = sz.y
	var horizon: float = h * 0.705
	_sky(ci, sz, k)
	_water(ci, sz, k, horizon)
	_mountains(ci, sz, k, horizon)
	_jungle(ci, sz, k, horizon)
	_edge_trees(ci, sz, k)

	var islands: Array[Dictionary] = []
	for i in cards.size():
		islands.append(_island_geometry(cards[i], k))

	# Rock bodies and their reflections first, so the road can be laid across
	# the gaps and then the grass tops drawn over both ends of it.
	for i in islands.size():
		_island_rock(ci, islands[i], k)
	for i in islands.size():
		_island_glow(ci, islands[i], k, i == 0)
	_road(ci, path, k)
	for i in islands.size():
		_island_top(ci, islands[i], k)
		_island_dressing(ci, islands[i], k, i)

	_foreground(ci, sz, k, mascot)
	_signpost(ci, sz, k)

## Sky as a hand-banded gradient. Bands (not a shader) because the project
## targets the Compatibility renderer and lower-end Android.
static func _sky(ci: CanvasItem, sz: Vector2, _k: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	var horizon: float = h * 0.72
	var bands: int = 26
	for i in bands:
		var t := float(i) / float(bands - 1)
		var col := SKY_TOP.lerp(SKY_MID, clampf(t * 1.55, 0.0, 1.0))
		col = col.lerp(SKY_LOW, clampf((t - 0.42) * 1.75, 0.0, 1.0))
		ci.draw_rect(Rect2(0.0, float(i) * horizon / float(bands), w,
			horizon / float(bands) + 1.0), col)

	# Warm optical sun, high above the right-hand island. Kept faint behind the
	# header so it adds depth without lighting up the plaque.
	var sun := Vector2(w * 0.80, h * 0.055)
	for i in 4:
		ci.draw_circle(sun, (26.0 + 24.0 * float(i)) * maxf(0.7, _k),
			Color(CREAM, 0.055 - 0.011 * float(i)))
	ci.draw_circle(sun, 11.0 * maxf(0.7, _k), Color(CREAM, 0.22))

	# Haze band at the waterline: the single cheapest cue that the mountains are
	# far away.
	ci.draw_rect(Rect2(0.0, horizon - h * 0.055, w, h * 0.075),
		Color(HAZE, 0.13))

static func _water(ci: CanvasItem, sz: Vector2, k: float, horizon: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	var bands: int = 14
	for i in bands:
		var t := float(i) / float(bands - 1)
		ci.draw_rect(Rect2(0.0, horizon + float(i) * (h - horizon) / float(bands),
			w, (h - horizon) / float(bands) + 1.0),
			WATER_TOP.lerp(WATER_BOTTOM, t))
	# Long, pale reflections, denser near the horizon.
	for i in 7:
		var y: float = horizon + h * (0.03 + 0.085 * float(i))
		var x0: float = w * (0.08 + 0.13 * float(i % 4))
		var len: float = w * (0.10 + 0.035 * float(i % 3))
		ci.draw_line(Vector2(x0, y), Vector2(x0 + len, y),
			Color(HAZE, 0.10), maxf(1.0, 2.0 * k), true)
	# A lighter channel between the islands, where the road crosses.
	ci.draw_rect(Rect2(w * 0.18, horizon + h * 0.06, w * 0.64, h * 0.16),
		Color(Color("8FE0D3"), 0.07))

static func _mountains(ci: CanvasItem, sz: Vector2, k: float, horizon: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	# The far range, with two snow-capped peaks like the reference.
	var far := PackedVector2Array([
		Vector2(0.0, horizon),
		Vector2(0.0, horizon - h * 0.055),
		Vector2(0.07 * w, horizon - h * 0.155),
		Vector2(0.14 * w, horizon - h * 0.080),
		Vector2(0.23 * w, horizon - h * 0.185),
		Vector2(0.31 * w, horizon - h * 0.085),
		Vector2(0.42 * w, horizon - h * 0.145),
		Vector2(0.51 * w, horizon - h * 0.060),
		Vector2(0.59 * w, horizon - h * 0.235),
		Vector2(0.67 * w, horizon - h * 0.115),
		Vector2(0.76 * w, horizon - h * 0.150),
		Vector2(0.86 * w, horizon - h * 0.205),
		Vector2(0.94 * w, horizon - h * 0.095),
		Vector2(w, horizon - h * 0.150),
		Vector2(w, horizon),
	])
	ci.draw_colored_polygon(far, MOUNT_FAR)
	# Snow on the two tallest peaks.
	_snow_cap(ci, Vector2(0.59 * w, horizon - h * 0.235), w * 0.035, h * 0.070)
	_snow_cap(ci, Vector2(0.86 * w, horizon - h * 0.205), w * 0.030, h * 0.060)
	_snow_cap(ci, Vector2(0.23 * w, horizon - h * 0.185), w * 0.026, h * 0.055)

	# A middle ridge, softer and rounder.
	var mid := PackedVector2Array([Vector2(0.0, horizon)])
	var steps: int = 9
	for i in steps + 1:
		var t := float(i) / float(steps)
		var x: float = w * t
		var y: float = horizon - h * (0.070
			+ 0.048 * sin(t * PI * 1.7 + 0.6)
			+ 0.020 * sin(t * PI * 4.1 + 1.9))
		mid.append(Vector2(x, y))
	mid.append(Vector2(w, horizon))
	ci.draw_colored_polygon(mid, Color(MOUNT_MID, 0.95))

	# Nearest ridge, a darker shoulder at the waterline.
	var near := PackedVector2Array([Vector2(0.0, horizon)])
	for i in steps + 1:
		var t := float(i) / float(steps)
		var y: float = horizon - h * (0.028
			+ 0.026 * sin(t * PI * 2.3 + 2.2))
		near.append(Vector2(w * t, y))
	near.append(Vector2(w, horizon))
	ci.draw_colored_polygon(near, Color(MOUNT_NEAR, 0.92))

	# A couple of birds, just dashes - scale, not detail.
	for p in [Vector2(0.38, 0.17), Vector2(0.43, 0.14), Vector2(0.46, 0.185)]:
		var c := Vector2(w * float(p.x), h * float(p.y))
		var s: float = 5.0 * k
		ci.draw_line(c + Vector2(-s, 0.0), c + Vector2(0.0, -s * 0.55),
			Color(CREAM, 0.55), maxf(1.0, 1.4 * k), true)
		ci.draw_line(c + Vector2(0.0, -s * 0.55), c + Vector2(s, 0.0),
			Color(CREAM, 0.55), maxf(1.0, 1.4 * k), true)

static func _snow_cap(ci: CanvasItem, peak: Vector2, half_w: float, drop: float) -> void:
	ci.draw_colored_polygon(PackedVector2Array([
		peak,
		peak + Vector2(-half_w, drop),
		peak + Vector2(-half_w * 0.45, drop * 0.62),
		peak + Vector2(0.0, drop * 0.80),
		peak + Vector2(half_w * 0.50, drop * 0.58),
		peak + Vector2(half_w, drop),
	]), Color(SNOW, 0.92))

static func _jungle(ci: CanvasItem, sz: Vector2, k: float, horizon: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	# Two scalloped tree lines: a distant one in teal, a nearer one in deep
	# green. They give the water an inhabited shore without adding detail.
	for layer in 2:
		var col: Color = Color("2A7368", 0.90) if layer == 0 \
			else Color("1D5A4C", 0.95)
		var base: float = horizon - h * (0.010 + 0.018 * float(layer))
		var r: float = (10.0 + 6.0 * float(layer)) * maxf(0.7, k)
		var x: float = -r
		var idx: int = 0
		while x < w + r:
			var lift: float = sin(float(idx) * 1.7 + float(layer)) * r * 0.55
			ci.draw_circle(Vector2(x, base - r * 0.20 + lift), r, col)
			x += r * 1.35
			idx += 1
		ci.draw_rect(Rect2(0.0, base, w, horizon - base + r * 0.5), col)

## Where an island sits for a given destination sign.
##
## The sign is the interactive control and the island is scenery hung under it,
## so the whole platform follows the sign's own responsive rectangle. That is
## what keeps the world and the controls from drifting apart on a 20:9 phone.
## Tall shoreline trees at the extreme left and right. They frame the map like
## the reference's jungle edges, and they live in the narrow strips beside the
## destination signs, so they never crowd a control.
static func _edge_trees(ci: CanvasItem, sz: Vector2, k: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	for side in [-1.0, 1.0]:
		var base := Vector2(w * (0.015 if side < 0.0 else 0.985), h * 0.80)
		var s: float = h * (0.115 if side < 0.0 else 0.095) * maxf(0.8, k)
		ci.draw_line(base, base - Vector2(0.0, s * 2.7), Color("5B3D24"),
			maxf(2.0, s * 0.16), true)
		for lobe in [Vector2(-0.75, -2.85), Vector2(-0.18, -3.25),
				Vector2(0.55, -2.95), Vector2(-0.40, -2.45), Vector2(0.35, -2.40)]:
			ci.draw_circle(base + Vector2(float(lobe.x) * s, float(lobe.y) * s),
				s * 0.86, Color("1F6B4D", 0.97))
		for lobe in [Vector2(-0.66, -2.92), Vector2(-0.12, -3.32),
				Vector2(0.48, -3.00), Vector2(-0.32, -2.55), Vector2(0.28, -2.48)]:
			ci.draw_circle(base + Vector2(float(lobe.x) * s, float(lobe.y) * s),
				s * 0.70, Color("2F8A5E", 0.98))
		ci.draw_circle(base + Vector2(-0.28 * s, -3.20 * s), s * 0.38,
			Color("55B678", 0.85))
		# Hanging vine.
		for i in 3:
			var vx: float = base.x + side * s * (0.1 + 0.25 * float(i))
			ci.draw_line(Vector2(vx, base.y - s * 2.6),
				Vector2(vx + side * s * 0.10, base.y - s * 2.1),
				Color("2F8A5E", 0.85), maxf(1.0, 1.2 * k), true)

static func _island_geometry(card: Rect2, k: float) -> Dictionary:
	var hw: float = card.size.x * 0.56
	var gy: float = card.end.y - card.size.y * 0.012
	var hh: float = clampf(card.size.y * 0.040, 8.0, 20.0) * maxf(0.9, k)
	var drop: float = clampf(card.size.y * 0.26, 24.0, 82.0)
	return {
		"c": Vector2(card.get_center().x, gy),
		"hw": hw,
		"hh": hh,
		"drop": drop,
		"card": card,
	}

static func _island_rock(ci: CanvasItem, isl: Dictionary, _k: float) -> void:
	var c: Vector2 = isl.get("c")
	var hw: float = isl.get("hw")
	var hh: float = isl.get("hh")
	var drop: float = isl.get("drop")
	var gy: float = c.y

	# Reflection in the water: a soft mint shadow, not a mirror.
	ci.draw_colored_polygon(RefArt.ellipse(Vector2(c.x, gy + drop * 0.62),
		hw * 0.92, hh * 1.5), Color(0.03, 0.22, 0.26, 0.20))

	var left := c - Vector2(hw, hh * 0.3)
	var right := c + Vector2(hw, -hh * 0.3)
	var pts := PackedVector2Array([
		left,
		Vector2(c.x - hw * 0.86, gy + drop * 0.36),
		Vector2(c.x - hw * 0.52, gy + drop * 0.62),
		Vector2(c.x - hw * 0.28, gy + drop * 1.00),
		Vector2(c.x + hw * 0.02, gy + drop * 0.78),
		Vector2(c.x + hw * 0.30, gy + drop * 0.96),
		Vector2(c.x + hw * 0.56, gy + drop * 0.56),
		Vector2(c.x + hw * 0.88, gy + drop * 0.30),
		right,
	])
	ci.draw_colored_polygon(pts, ROCK)
	# Shadow side, strata and a warm lit edge.
	var shade := PackedVector2Array([
		Vector2(c.x + hw * 0.08, gy + drop * 0.06),
		Vector2(c.x + hw * 0.88, gy + drop * 0.30),
		Vector2(c.x + hw * 0.56, gy + drop * 0.56),
		Vector2(c.x + hw * 0.30, gy + drop * 0.96),
		Vector2(c.x + hw * 0.02, gy + drop * 0.78),
		Vector2(c.x + hw * 0.08, gy + drop * 0.06),
	])
	ci.draw_colored_polygon(shade, Color(ROCK_DARK, 0.50))
	for i in 4:
		var y: float = gy + drop * (0.18 + 0.18 * float(i))
		var half: float = hw * (0.58 - 0.10 * float(i))
		ci.draw_line(Vector2(c.x - half * 0.8, y), Vector2(c.x + half * 0.55, y),
			Color(ROCK_LIGHT, 0.22), 1.0, true)
	# A few embedded stones.
	for p in [Vector2(-0.34, 0.46), Vector2(0.18, 0.34), Vector2(0.40, 0.66),
			Vector2(-0.10, 0.70)]:
		ci.draw_circle(Vector2(c.x + hw * float(p.x), gy + drop * float(p.y)),
			maxf(2.0, hw * 0.045), Color(ROCK_DARK, 0.42))
	# Broken shards drifting under the platform: the island is floating, not
	# planted in a lake bed.
	for i in 3:
		var sx: float = c.x + hw * (-0.32 + 0.30 * float(i))
		var sy: float = gy + drop * (1.08 + 0.10 * float(i))
		var ss: float = maxf(3.0, hw * (0.055 - 0.010 * float(i)))
		ci.draw_colored_polygon(PackedVector2Array([
			Vector2(sx - ss, sy),
			Vector2(sx + ss * 0.9, sy - ss * 0.2),
			Vector2(sx + ss * 0.1, sy + ss * 0.95),
		]), Color(ROCK, 0.85))

static func _island_glow(ci: CanvasItem, isl: Dictionary, k: float,
		active: bool) -> void:
	if not active:
		return
	var c: Vector2 = isl.get("c")
	var hw: float = isl.get("hw")
	var hh: float = isl.get("hh")
	for i in 3:
		ci.draw_colored_polygon(RefArt.ellipse(Vector2(c.x, c.y - 2.0),
			hw * (1.05 + 0.10 * float(i)), hh * (1.6 + 0.3 * float(i))),
			Color(GOLD, 0.075 - 0.02 * float(i)))

static func _island_top(ci: CanvasItem, isl: Dictionary, _k: float) -> void:
	var c: Vector2 = isl.get("c")
	var hw: float = isl.get("hw")
	var hh: float = isl.get("hh")
	# Dark underside rim, then the lit grass cap.
	ci.draw_colored_polygon(RefArt.ellipse(Vector2(c.x, c.y + hh * 0.55),
		hw, hh * 0.92), Color(GRASS_DARK, 0.95))
	ci.draw_colored_polygon(RefArt.ellipse(Vector2(c.x, c.y - hh * 0.10),
		hw, hh), GRASS)
	ci.draw_colored_polygon(RefArt.ellipse(Vector2(c.x - hw * 0.12, c.y - hh * 0.55),
		hw * 0.72, hh * 0.52), Color(GRASS_LIGHT, 0.75))
	# Blades along the visible edge. Short, sparse, not a lawn.
	var n: int = maxi(9, int(hw / 9.0))
	for i in n:
		var t := float(i) / float(n - 1)
		var x: float = c.x - hw * 0.92 + hw * 1.84 * t
		var y: float = c.y + hh * 0.48 - sin(t * PI) * hh * 0.42
		var dir: float = -1.0 if i % 2 == 0 else 1.0
		ci.draw_line(Vector2(x, y), Vector2(x + dir * 1.5, y - hh * 0.55),
			Color(GRASS_DARK, 0.65), 1.2, true)

static func _island_dressing(ci: CanvasItem, isl: Dictionary, k: float,
		index: int) -> void:
	var c: Vector2 = isl.get("c")
	var hw: float = isl.get("hw")
	var hh: float = isl.get("hh")
	var drop: float = isl.get("drop")
	# A tree on the outer shoulder, where the sign does not cover it.
	var tree_side: float = -1.0 if index != 2 else 1.0
	if index == 1:
		tree_side = 1.0
	var tx: float = c.x + tree_side * hw * 0.96
	_tree(ci, Vector2(tx, c.y + hh * 0.16), clampf(hw * 0.20, 11.0, 28.0), k)

	# Hanging vines over the cliff face. These are what make the islands read as
	# lush, living platforms even when the sign covers most of the grass top.
	for i in 4:
		var vx: float = c.x - hw * 0.62 + hw * 0.41 * float(i)
		var vy: float = c.y + hh * 0.55
		var length: float = drop * (0.26 + 0.11 * float((i + index) % 3))
		var pts := PackedVector2Array()
		for s in 5:
			var t := float(s) / 4.0
			pts.append(Vector2(vx + sin(t * PI * 1.6 + float(i)) * hw * 0.018,
				vy + t * length))
		ci.draw_polyline(pts, Color(GRASS_DARK, 0.90), maxf(1.0, 1.6 * k), true)
		for s in 3:
			var t2 := 0.22 + 0.30 * float(s)
			var leaf := Vector2(vx + sin(t2 * PI * 1.6 + float(i)) * hw * 0.018,
				vy + t2 * length)
			ci.draw_colored_polygon(RefArt.ellipse(leaf + Vector2(2.5, 0.0),
				maxf(2.0, hw * 0.026), maxf(1.4, hw * 0.014)), GRASS_LIGHT)

	# Small plants on the front lip of the grass, at the sign's feet.
	for p in [Vector2(-0.62, 0.50), Vector2(-0.40, 0.72), Vector2(0.46, 0.62),
			Vector2(0.64, 0.44)]:
		var at := Vector2(c.x + hw * float(p.x), c.y + hh * float(p.y))
		var s2: float = clampf(hw * 0.075, 4.0, 9.0)
		for b in 3:
			ci.draw_line(at + Vector2(float(b) * 1.2, 0.0),
				at + Vector2(float(b) * 1.8, -s2 * (1.0 + 0.25 * float(b))),
				Color(GRASS_LIGHT, 0.85), maxf(1.0, 1.3 * k), true)
		if k > 0.8:
			ci.draw_circle(at + Vector2(-1.0, -s2 * 0.7), maxf(1.2, 1.6 * k),
				Color(GOLD, 0.95))

	# A rock at the far edge, and pebbles tucked under the sign.
	var bush_side: float = -tree_side
	_bush(ci, Vector2(c.x + bush_side * hw * 0.84, c.y + hh * 0.22),
		clampf(hw * 0.14, 7.0, 20.0), k)
	ci.draw_colored_polygon(RefArt.ellipse(Vector2(c.x + bush_side * hw * 0.66,
		c.y + hh * 0.48), hw * 0.08, hh * 0.36), ROCK_LIGHT)
	ci.draw_colored_polygon(RefArt.ellipse(Vector2(c.x + bush_side * hw * 0.64,
		c.y + hh * 0.44), hw * 0.055, hh * 0.24), Color(ROCK_DARK, 0.55))

static func _tree(ci: CanvasItem, base: Vector2, s: float, k: float) -> void:
	ci.draw_line(base, base + Vector2(0.0, -s * 1.7),
		Color("6B4729"), maxf(2.0, s * 0.20), true)
	ci.draw_line(base + Vector2(0.0, -s * 1.1), base + Vector2(s * 0.45, -s * 1.55),
		Color("6B4729"), maxf(1.2, s * 0.13), true)
	for lobe in [Vector2(-0.55, -2.15), Vector2(0.10, -2.50),
			Vector2(0.62, -2.05), Vector2(-0.10, -1.85)]:
		ci.draw_circle(base + Vector2(float(lobe.x) * s, float(lobe.y) * s),
			s * 0.86, Color(GRASS_DARK, 0.95))
	for lobe in [Vector2(-0.50, -2.25), Vector2(0.05, -2.55),
			Vector2(0.55, -2.12), Vector2(-0.08, -1.95)]:
		ci.draw_circle(base + Vector2(float(lobe.x) * s, float(lobe.y) * s),
			s * 0.72, Color(GRASS, 0.95))
	ci.draw_circle(base + Vector2(-0.28 * s, -2.52 * s), s * 0.34,
		Color(GRASS_LIGHT, 0.85))
	# Two tiny fruit dots, warm against the green.
	if k > 0.7:
		ci.draw_circle(base + Vector2(0.28 * s, -2.05 * s), maxf(1.5, s * 0.09),
			Color(GOLD, 0.95))

static func _bush(ci: CanvasItem, base: Vector2, s: float, _k: float) -> void:
	for lobe in [Vector2(-0.55, 0.05), Vector2(0.0, -0.22), Vector2(0.55, 0.02)]:
		ci.draw_circle(base + Vector2(float(lobe.x) * s, float(lobe.y) * s),
			s * 0.55, Color(GRASS_DARK, 0.95))
	for lobe in [Vector2(-0.45, -0.02), Vector2(0.02, -0.28), Vector2(0.48, -0.04)]:
		ci.draw_circle(base + Vector2(float(lobe.x) * s, float(lobe.y) * s),
			s * 0.44, Color(GRASS, 0.98))

## A larger flowering shrub for the foreground shoulders. Rounder and taller
## than an island bush, so the bottom edge of the frame reads as a place with
## depth instead of a flat green strip.
static func _foreground_bush(ci: CanvasItem, at: Vector2, s: float, k: float) -> void:
	for lobe in [Vector2(-0.80, 0.18), Vector2(-0.35, -0.16), Vector2(0.15, -0.34),
			Vector2(0.66, -0.10), Vector2(0.92, 0.20)]:
		ci.draw_circle(at + Vector2(float(lobe.x) * s, float(lobe.y) * s),
			s * 0.66, Color(GRASS_DARK, 0.95))
	for lobe in [Vector2(-0.74, 0.10), Vector2(-0.30, -0.22), Vector2(0.16, -0.40),
			Vector2(0.60, -0.16), Vector2(0.84, 0.14)]:
		ci.draw_circle(at + Vector2(float(lobe.x) * s, float(lobe.y) * s),
			s * 0.54, GRASS)
	ci.draw_circle(at + Vector2(-0.20 * s, -0.50 * s), s * 0.34,
		Color(GRASS_LIGHT, 0.85))
	for i in 5:
		var p := at + Vector2((float(i) - 2.0) * s * 0.36,
			s * (-0.30 + 0.18 * float(i % 2)))
		ci.draw_circle(p, maxf(1.3, 1.8 * k), Color(CREAM, 0.92))
		ci.draw_circle(p, maxf(0.7, 1.0 * k), Color(GOLD, 0.95))

## The stone road. A smooth ribbon under a run of fitted cobbles, so it reads as
## built path rather than a drawn line.
static func _road(ci: CanvasItem, path: PackedVector2Array, k: float) -> void:
	if path.size() < 3:
		return
	var half: float = clampf(13.0 * k, 8.0, 16.0)
	# Cast shadow, dark edge, then the pale stone.
	ci.draw_polyline(path, Color(0.04, 0.20, 0.24, 0.20), half * 2.0 + 8.0, true)
	ci.draw_polyline(path, STONE_DARK, half * 2.0 + 3.0, true)
	ci.draw_polyline(path, STONE, half * 2.0, true)
	ci.draw_polyline(path, Color(STONE_LIGHT, 0.55), half * 0.55, true)
	# Fitted cobbles along the centre, rotated to the tangent.
	var step: int = 3
	for i in range(1, path.size() - 1, step):
		var a: Vector2 = path[i - 1]
		var b: Vector2 = path[i + 1]
		var dir: Vector2 = (b - a).normalized()
		var nrm := Vector2(-dir.y, dir.x)
		var c: Vector2 = path[i]
		var hl: float = half * 0.78
		var hw: float = half * 0.82
		var quads := PackedVector2Array([
			c - dir * hl - nrm * hw,
			c + dir * hl - nrm * hw,
			c + dir * hl + nrm * hw,
			c - dir * hl + nrm * hw,
		])
		var shade: Color = STONE_LIGHT if (i / step) % 2 == 0 else STONE
		ci.draw_colored_polygon(quads, Color(shade, 0.92))
		ci.draw_polyline(PackedVector2Array([quads[0], quads[1], quads[2], quads[3],
			quads[0]]), Color(STONE_DARK, 0.55), maxf(1.0, 1.2 * k), true)
	# Edge stones.
	for i in range(2, path.size() - 1, 6):
		var dir: Vector2 = (path[i + 1] - path[i - 1]).normalized()
		var nrm := Vector2(-dir.y, dir.x)
		for s in [-1.0, 1.0]:
			ci.draw_circle(path[i] + nrm * (half + 3.0) * s,
				maxf(1.5, half * 0.22), Color(STONE_DARK, 0.65))

static func _foreground(ci: CanvasItem, sz: Vector2, k: float, mascot: Rect2) -> void:
	var w: float = sz.x
	var h: float = sz.y
	var top: float = h * 0.905
	ci.draw_rect(Rect2(0.0, top, w, h - top), Color(GRASS_DARK, 0.95))
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(0.0, top + h * 0.018),
		Vector2(w * 0.16, top + h * 0.004),
		Vector2(w * 0.34, top + h * 0.020),
		Vector2(w * 0.55, top + h * 0.006),
		Vector2(w * 0.76, top + h * 0.022),
		Vector2(w, top + h * 0.008),
		Vector2(w, h),
		Vector2(0.0, h),
	]), GRASS)
	ci.draw_rect(Rect2(0.0, h - h * 0.025, w, h * 0.025), Color("2A7048"))
	# Grass tufts and edge flowers.
	var n: int = maxi(10, int(w / 60.0))
	for i in n:
		var x: float = w * (float(i) + 0.35) / float(n)
		var y: float = top + h * (0.012 + 0.020 * float(i % 3))
		var s: float = (5.0 + 4.0 * float(i % 3)) * maxf(0.7, k)
		for b in 3:
			ci.draw_line(Vector2(x + float(b) * 2.0, y),
				Vector2(x + float(b) * 3.0, y - s), Color(GRASS_LIGHT, 0.75),
				maxf(1.0, 1.4 * k), true)
	# Rounded foreground rocks, kept low so they never meet a control.
	for p in [Vector2(0.10, 0.955), Vector2(0.33, 0.975), Vector2(0.70, 0.965),
			Vector2(0.93, 0.980)]:
		var at := Vector2(w * float(p.x), h * float(p.y))
		var rw: float = w * 0.024
		ci.draw_colored_polygon(RefArt.ellipse(at, rw, rw * 0.52), ROCK_LIGHT)
		ci.draw_colored_polygon(RefArt.ellipse(at + Vector2(-rw * 0.12, -rw * 0.12),
			rw * 0.62, rw * 0.30), Color("A47C58"))
	# Lush foreground shoulders framing the world. They sit behind the mascot
	# and the signpost, never over a control.
	_foreground_bush(ci, Vector2(w * 0.055, h * 0.905), w * 0.075, k)
	_foreground_bush(ci, Vector2(w * 0.945, h * 0.925), w * 0.060, k)

	# A rock ledge under Newton, so the mascot stands on something.
	if mascot.size.x > 4.0:
		var base := Vector2(mascot.get_center().x, mascot.end.y - 2.0)
		ci.draw_colored_polygon(RefArt.ellipse(base, mascot.size.x * 0.62,
			mascot.size.x * 0.15), Color(0.04, 0.20, 0.22, 0.22))
		ci.draw_colored_polygon(PackedVector2Array([
			base + Vector2(-mascot.size.x * 0.58, 0.0),
			base + Vector2(-mascot.size.x * 0.48, -mascot.size.x * 0.20),
			base + Vector2(-mascot.size.x * 0.16, -mascot.size.x * 0.28),
			base + Vector2(mascot.size.x * 0.30, -mascot.size.x * 0.26),
			base + Vector2(mascot.size.x * 0.56, -mascot.size.x * 0.12),
			base + Vector2(mascot.size.x * 0.58, 0.0),
		]), ROCK)
		ci.draw_colored_polygon(PackedVector2Array([
			base + Vector2(-mascot.size.x * 0.58, 0.0),
			base + Vector2(-mascot.size.x * 0.44, -mascot.size.x * 0.10),
			base + Vector2(mascot.size.x * 0.10, -mascot.size.x * 0.14),
			base + Vector2(mascot.size.x * 0.58, 0.0),
		]), Color(ROCK_DARK, 0.55))
		ci.draw_colored_polygon(RefArt.ellipse(base + Vector2(0.0, -mascot.size.x * 0.24),
			mascot.size.x * 0.34, mascot.size.x * 0.045), Color(GRASS_LIGHT, 0.75))

static func _signpost(ci: CanvasItem, sz: Vector2, k: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	if w < 420.0:
		return
	var post_x: float = w * 0.945
	var bottom: float = h * 0.955
	var top: float = h * 0.775
	# Post.
	ci.draw_rect(Rect2(post_x - 4.0 * k, top, 8.0 * k, bottom - top),
		Color("8A5F38"))
	ci.draw_rect(Rect2(post_x - 4.0 * k, top, 3.0 * k, bottom - top),
		Color("A97A4A"))
	# Hanging plank, tilted slightly.
	var pw: float = 74.0 * k
	var ph: float = 42.0 * k
	var rect := Rect2(post_x - pw * 0.55, top + ph * 0.35, pw, ph)
	RefArt.fill_round(ci, rect, 6.0 * k, Color("D9A867"))
	RefArt.stroke_round(ci, rect, 6.0 * k, Color("8A5F38"), maxf(1.2, 1.8 * k))
	# A hand-carved atom, the world's own signature.
	var c := rect.get_center()
	for a in [0.0, 1.05, 2.1]:
		var rr: float = minf(rect.size.x, rect.size.y) * 0.28
		ci.draw_set_transform(c, a, Vector2.ONE)
		ci.draw_arc(Vector2.ZERO, rr, 0.0, TAU, 20,
			Color("6B4729", 0.85), maxf(1.0, 1.3 * k), true)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	ci.draw_circle(c, maxf(2.0, 2.6 * k), Color("C94F3D"))

# ================================================================ animated

static func _paint_life(ci: CanvasItem, sz: Vector2, k: float,
		cards: Array[Rect2], path: PackedVector2Array, active: int, t: float) -> void:
	if sz.x < 8.0 or sz.y < 8.0:
		return
	var w: float = sz.x
	var h: float = sz.y
	_clouds(ci, sz, k, t)
	_water_life(ci, sz, k, t)
	if active >= 0 and active < cards.size():
		_active_aura(ci, cards[active], k, t)
	_road_highlights(ci, path, k, t)
	_motes(ci, sz, k, t)

static func _clouds(ci: CanvasItem, sz: Vector2, k: float, t: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	var defs := [
		{"f": 0.06, "y": 0.105, "s": 34.0, "sp": 5.0},
		{"f": 0.33, "y": 0.055, "s": 24.0, "sp": 3.2},
		{"f": 0.58, "y": 0.170, "s": 28.0, "sp": 7.0},
		{"f": 0.83, "y": 0.105, "s": 40.0, "sp": 4.0},
		{"f": 0.16, "y": 0.245, "s": 30.0, "sp": 2.4},
		{"f": 0.72, "y": 0.255, "s": 34.0, "sp": 3.0},
		{"f": 0.92, "y": 0.315, "s": 22.0, "sp": 5.6},
	]
	for i in defs.size():
		var d: Dictionary = defs[i]
		var s: float = float(d.s) * maxf(0.7, k)
		var travel: float = w + s * 5.0
		var x: float = fmod(float(d.f) * travel + t * float(d.sp) + s * 2.0, travel) - s * 2.0
		var c := Vector2(x, h * float(d.y))
		_cloud(ci, c, s, 0.80)
	# A low bank behind the middle island, slower and paler, for depth.
	_cloud(ci, Vector2(fmod(w * 0.42 + t * 1.4, w + 200.0) - 100.0, h * 0.30),
		26.0 * maxf(0.7, k), 0.45)

static func _cloud(ci: CanvasItem, c: Vector2, s: float, alpha: float) -> void:
	for lobe in [Vector2(-1.10, 0.15), Vector2(-0.58, -0.18), Vector2(0.0, -0.34),
			Vector2(0.60, -0.16), Vector2(1.12, 0.16)]:
		ci.draw_colored_polygon(RefArt.ellipse(
			c + Vector2(float(lobe.x) * s, float(lobe.y) * s * 0.62),
			s * 0.56, s * 0.36), Color(1.0, 1.0, 1.0, alpha))
	ci.draw_colored_polygon(RefArt.ellipse(c + Vector2(0.0, s * 0.30),
		s * 1.30, s * 0.13), Color(Color("D8F0E9"), alpha * 0.55))

static func _water_life(ci: CanvasItem, sz: Vector2, k: float, t: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	for i in 8:
		var base_y: float = h * (0.745 + 0.018 * float(i))
		var x: float = fmod(w * (0.05 + 0.11 * float(i)) + sin(t * 0.35 + float(i)) * 8.0,
			w + 60.0) - 30.0
		var len: float = w * 0.045
		ci.draw_line(Vector2(x, base_y), Vector2(x + len, base_y),
			Color(1.0, 1.0, 1.0, 0.13), maxf(1.0, 1.6 * k), true)
	# Two bright glints drifting on the channel.
	for i in 2:
		var x2: float = w * (0.36 + 0.10 * float(i)) \
			+ sin(t * 0.45 + float(i) * 2.0) * 12.0
		var y2: float = h * (0.795 + 0.035 * float(i))
		ci.draw_circle(Vector2(x2, y2), maxf(1.2, 1.8 * k),
			Color(CREAM, 0.28))

static func _active_aura(ci: CanvasItem, card: Rect2, k: float, t: float) -> void:
	var pulse: float = 0.55 + 0.45 * sin(t * 1.6)
	var c := Vector2(card.get_center().x, card.end.y - card.size.y * 0.015)
	var hw: float = card.size.x * 0.74
	var hh: float = clampf(card.size.y * 0.045, 8.0, 20.0)
	for i in 3:
		ci.draw_colored_polygon(RefArt.ellipse(c + Vector2(0.0, float(i) * 3.0),
			hw * (0.92 + 0.09 * float(i)), hh * (1.5 + 0.45 * float(i))),
			Color(GOLD, (0.10 - 0.022 * float(i)) * pulse))
	# Slow sparks rising off the lit island.
	for i in 3:
		var f: float = fmod(t * 0.16 + float(i) * 0.33, 1.0)
		var p := c + Vector2(sin(float(i) * 2.1 + t) * hw * 0.55,
			-hh * 0.8 - f * card.size.y * 0.22)
		ci.draw_circle(p, maxf(1.0, 1.8 * k), Color(CREAM, (1.0 - f) * 0.55))

static func _road_highlights(ci: CanvasItem, path: PackedVector2Array, k: float,
		t: float) -> void:
	if path.size() < 4:
		return
	for spark in 3:
		var f: float = fmod(t * 0.085 + float(spark) * 0.37, 1.0)
		var idx: int = clampi(int(f * float(path.size() - 1)), 0, path.size() - 1)
		var p: Vector2 = path[idx]
		var r: float = maxf(2.0, 3.2 * k)
		ci.draw_circle(p, r * 2.6, Color(GOLD, 0.10))
		ci.draw_circle(p, r * 1.45, Color(GOLD, 0.20))
		ci.draw_circle(p, r * 0.75, Color(CREAM, 0.90))
		# A short tail back along the road.
		for h2 in 2:
			var j: int = maxi(0, idx - 2 - h2 * 2)
			var q: Vector2 = path[j]
			ci.draw_circle(q, r * (0.55 - 0.18 * float(h2)),
				Color(GOLD, 0.34 - 0.12 * float(h2)))

static func _motes(ci: CanvasItem, sz: Vector2, k: float, t: float) -> void:
	var w: float = sz.x
	var h: float = sz.y
	for i in 7:
		var x: float = w * (0.08 + 0.13 * float(i)) + sin(t * 0.22 + float(i) * 1.7) * 9.0
		var y: float = h * (0.46 + 0.052 * float(i % 4)) \
			- fmod(t * (5.0 + float(i)) + float(i) * 24.0, 70.0)
		var s: float = (1.0 + 1.3 * float(i % 3)) * maxf(0.7, k)
		ci.draw_circle(Vector2(x, y), s, Color(CREAM, 0.24))
