extends Control

## Layered title-screen environment.
## Depth comes from four separately-drifting layers: sky+stars, far skyline,
## near city, and the road with the bus. Everything is procedural.

var _t: float = 0.0
var _bus_x: float = -320.0
var _clouds: Array[Dictionary] = []
var _stars: Array[Dictionary] = []
var _far: Array[Dictionary] = []
var _near: Array[Dictionary] = []
var _trees: Array[Dictionary] = []

func _ready() -> void:
	custom_minimum_size = Vector2(1280, 720)
	_seed()
	set_process(true)

func _seed() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for i in 6:
		_clouds.append({
			"x": rng.randf_range(-200, 1300),
			"y": rng.randf_range(40, 250),
			"s": rng.randf_range(0.6, 1.5),
			"v": rng.randf_range(5, 14),
		})
	for i in 54:
		_stars.append({
			"x": rng.randf_range(0, 1280),
			"y": rng.randf_range(0, 340),
			"r": rng.randf_range(0.7, 2.2),
			"p": rng.randf_range(0, TAU),
		})
	for i in 14:
		_far.append({
			"x": rng.randf_range(0, 1400),
			"w": rng.randf_range(26, 54),
			"h": rng.randf_range(40, 110),
		})
	for i in 12:
		_near.append({
			"x": rng.randf_range(0, 1400),
			"w": rng.randf_range(46, 92),
			"h": rng.randf_range(80, 210),
		})
	for i in 5:
		_trees.append({
			"x": rng.randf_range(40, 1260),
			"s": rng.randf_range(0.75, 1.2),
			"p": rng.randf_range(0, TAU),
		})

func _process(delta: float) -> void:
	# Decorative traffic only. Gated; nothing the opening screen teaches depends on it.
	if not Quality.should_animate(self):
		return
	_t += delta
	_bus_x += delta * 78.0
	if _bus_x > 1560:
		_bus_x = -340
	queue_redraw()

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0:
		return
	var horizon: float = sz.y * 0.655
	_draw_sky(sz, horizon)
	_draw_stars(sz)
	_draw_moon(sz)
	_draw_clouds(sz)
	_draw_far(sz, horizon)
	_draw_near(sz, horizon)
	_draw_ground(sz, horizon)
	_draw_road(sz, horizon)
	_draw_trees(sz, horizon)
	_draw_bus(sz, horizon)

func _draw_sky(sz: Vector2, horizon: float) -> void:
	var c0 := Color("16224C")
	var c1 := Color("22346E")
	var c2 := Color("3A559E")
	var strips := 30
	var sh: float = horizon / strips
	for i in strips:
		var t := float(i) / float(strips - 1)
		var col: Color = c0.lerp(c1, t * 2.0) if t < 0.5 else c1.lerp(c2, (t - 0.5) * 2.0)
		draw_rect(Rect2(0, i * sh, sz.x, sh + 1), col)

func _draw_stars(sz: Vector2) -> void:
	for s in _stars:
		var tw: float = 0.35 + 0.65 * abs(sin(_t * 1.4 + float(s.p)))
		draw_circle(Vector2(float(s.x), float(s.y)), float(s.r), Color(1, 1, 1, tw * 0.85))

func _draw_moon(sz: Vector2) -> void:
	var c := Vector2(sz.x * 0.80, sz.y * 0.16)
	for i in 7:
		draw_circle(c, 34.0 + i * 8.0, Color(1.0, 0.88, 0.62, 0.045))
	draw_circle(c, 34, Color(1.0, 0.95, 0.80, 0.95))
	draw_circle(c + Vector2(10, -6), 6, Color(0.90, 0.86, 0.74, 0.5))
	draw_circle(c + Vector2(-8, 8), 4, Color(0.90, 0.86, 0.74, 0.4))

func _draw_clouds(sz: Vector2) -> void:
	for c in _clouds:
		var x: float = fmod(float(c.x) + _t * float(c.v) + 200.0, 1500.0) - 100.0
		var y: float = float(c.y)
		var s: float = float(c.s)
		var col := Color(0.86, 0.90, 1.0, 0.10)
		draw_circle(Vector2(x, y), 24 * s, col)
		draw_circle(Vector2(x + 22 * s, y + 6 * s), 18 * s, col)
		draw_circle(Vector2(x - 24 * s, y + 8 * s), 16 * s, col)
		draw_circle(Vector2(x + 4 * s, y - 9 * s), 16 * s, col)

func _draw_far(sz: Vector2, horizon: float) -> void:
	var off: float = fmod(_t * 2.0, 60.0)
	for b in _far:
		var x: float = fmod(float(b.x) - off, 1500.0) - 100.0
		draw_rect(Rect2(x, horizon - float(b.h), float(b.w), float(b.h)), Color("121C42", 0.85))

func _draw_near(sz: Vector2, horizon: float) -> void:
	var off: float = fmod(_t * 5.0, 90.0)
	for b in _near:
		var x: float = fmod(float(b.x) - off, 1600.0) - 150.0
		var w: float = float(b.w)
		var h: float = float(b.h)
		var top: float = horizon - h
		draw_rect(Rect2(x, top, w, h + 40), Color("0E1638"))
		for wy in range(int(top) + 14, int(horizon) - 6, 20):
			for wx in range(int(x) + 7, int(x + w) - 6, 16):
				var seed_v := int(abs(sin(wx * 0.31 + wy * 0.17) * 1000.0)) % 10
				var col: Color = Color(0.95, 0.82, 0.45, 0.55) if seed_v > 4 else Color(0.26, 0.34, 0.60, 0.30)
				draw_rect(Rect2(wx, wy, 7, 9), col)

func _draw_ground(sz: Vector2, horizon: float) -> void:
	draw_rect(Rect2(0, horizon, sz.x, sz.y - horizon), Color("1B2C52"))
	draw_rect(Rect2(0, horizon, sz.x, 5), Color("23365E"))

func _draw_road(sz: Vector2, horizon: float) -> void:
	var road_y: float = sz.y * 0.80
	draw_rect(Rect2(0, road_y, sz.x, sz.y - road_y), Color("2B3142"))
	draw_rect(Rect2(0, road_y, sz.x, 4), Color("464E63"))
	draw_rect(Rect2(0, sz.y - 6, sz.x, 6), Color("464E63"))
	var scroll: float = fmod(_t * 78.0, 92.0)
	var x: float = -scroll
	while x < sz.x:
		draw_rect(Rect2(x, road_y + (sz.y - road_y) * 0.5, 46, 5), Color(0.95, 0.93, 0.80, 0.65))
		x += 92

func _draw_trees(sz: Vector2, horizon: float) -> void:
	for t in _trees:
		var sway: float = sin(_t * 0.9 + float(t.p)) * 2.0
		var x: float = float(t.x)
		var s: float = float(t.s)
		var base: float = sz.y * 0.795
		draw_rect(Rect2(x - 6 * s, base - 40 * s, 12 * s, 40 * s), Color("3A2A1E"))
		draw_circle(Vector2(x + sway, base - 62 * s), 28 * s, Color("1F4632"))
		draw_circle(Vector2(x - 18 * s + sway, base - 48 * s), 19 * s, Color("265239"))
		draw_circle(Vector2(x + 19 * s + sway, base - 50 * s), 21 * s, Color("1B3C2B"))

func _draw_bus(sz: Vector2, horizon: float) -> void:
	var by: float = sz.y * 0.80
	var bx: float = _bus_x
	# Speed lines
	for i in 5:
		var lx: float = bx - 78.0 - float(i) * 24.0
		var ly: float = by - 30.0 + float(i % 3) * 9.0
		draw_line(Vector2(lx, ly), Vector2(lx - 24.0, ly), Color(1, 1, 1, 0.13), 3)

	var body := Color("E8563F")
	var dark := Color("C73E2B")
	draw_rect(Rect2(bx + 6, by - 14, 156, 12), Color(0, 0, 0, 0.22))
	draw_rect(Rect2(bx, by - 20, 166, 22), body)
	draw_rect(Rect2(bx, by - 20, 166, 6), dark)
	draw_rect(Rect2(bx, by - 4, 166, 4), dark)
	for i in 4:
		draw_rect(Rect2(bx + 11 + i * 37, by - 14, 30, 9), Color("BFE3F2"))
		draw_rect(Rect2(bx + 11 + i * 37, by - 14, 30, 3), Color("8FB8CC"))
	for wx in [bx + 32, bx + 132]:
		draw_circle(Vector2(wx, by - 2), 9, Color("15181F"))
		var spin: float = _t * 8.0
		draw_line(Vector2(wx, by - 2), Vector2(wx + cos(spin) * 6, by - 2 + sin(spin) * 6), Color("7A8397"), 2)
	draw_circle(Vector2(bx + 169, by - 10), 4, Color("F5D76E"))
	draw_circle(Vector2(bx + 169, by - 10), 9, Color(1.0, 0.9, 0.5, 0.18))
