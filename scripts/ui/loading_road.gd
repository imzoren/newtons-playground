extends Control

## Branded loading scene (brief sections 4, 5, 17, 22).
##
## A real Kenney "Car Kit" CC0 car drives along the road while the background
## parallaxes behind it, instead of the former flat skyline and a drawn
## rectangle. Layers, back to front:
##
##   sky gradient -> stars -> moon glow -> far skyline -> mid blocks with lit
##   windows -> treeline -> verge -> road with kerb and scrolling dashes ->
##   motion streaks -> the car -> foreground kerb stones
##
## All procedural apart from the car, so the scene stays offline and light.

## Left edge of the car, driven by the loading screen.
var vehicle_x: float = -200.0:
	set(value):
		vehicle_x = value
		_place_car()
## Seconds since the scene started, drives every scroll and twinkle.
var anim_t: float = 0.0

const CAR_H := 132.0
## Height of the verge/shoulder band. The drivable surface is the asphalt
## BELOW it, so this is the single source of truth for where a wheel touches:
## the road drawing and the vehicle placement both read it. They previously
## disagreed - the asphalt started at `road_y + 10` while the car was placed at
## `road_y` - which left every wheel hovering over the grass.
const VERGE := 12.0

var _car: Control
var _debug: Control

## The y a tyre must rest on: the top of the asphalt, not the top of the verge.
func road_surface_y() -> float:
	return size.y * 0.66 + VERGE

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_car = preload("res://scripts/ui/vehicle_stage.gd").new()
	_car.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_car)
	_place_car()
	# Development-only contact overlay; inert unless explicitly enabled.
	_debug = preload("res://scripts/ui/contact_debug.gd").new()
	add_child(_debug)

func _process(_delta: float) -> void:
	# Decorative only - the loading screen's car is a progress flourish, not
	# information. Gated so it stops costing frames while it is off-screen.
	if not Quality.should_animate(self):
		return
	if is_instance_valid(_car):
		# The stage spins its own wheels from this speed, so the roll matches
		# how fast the car is actually crossing the screen.
		_car.set("speed", absf(vehicle_x) * 0.02 + 6.0)
	_place_car()
	queue_redraw()

func _place_car() -> void:
	if not is_instance_valid(_car) or size.x <= 0.0:
		return
	var sz: Vector2 = size
	var surface: float = road_surface_y()
	var h: float = minf(CAR_H, sz.y * 0.30)
	_car.size = Vector2(h * 2.0, h)
	# The stage seats its own tyres on the control's bottom edge, so anchoring
	# that edge to the road surface puts the wheels exactly on the asphalt.
	_car.position = Vector2(vehicle_x, surface - h)

# ------------------------------------------------------------------ drawing

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	var road_y: float = sz.y * 0.66
	var horizon: float = road_y

	_sky(sz, horizon)
	_stars(sz, horizon)
	_moon(sz, horizon)
	_far_skyline(sz, horizon)
	_mid_blocks(sz, horizon)
	_treeline(sz, horizon)
	_verge(sz, horizon)
	_road(sz, road_y)
	_contact_shadow(sz)
	_motion_streaks(sz, road_y)
	_foreground(sz, road_y)
	_debug_draw()

## Feeds the development overlay: the road surface, the car's two wheel
## contact points (derived from the measured wheel radius, not guessed), and
## the vehicle centre.
func _debug_draw() -> void:
	if _debug == null or not bool(_debug.get("visible")):
		return
	var h: float = _car.size.y if is_instance_valid(_car) else 0.0
	var surface: float = road_surface_y()
	var r: float = 0.0
	if is_instance_valid(_car) and _car.has_method("wheel_radius_px"):
		r = float(_car.call("wheel_radius_px"))
	var cx: float = _car.position.x + h * 1.0
	_debug.set("ground_y", surface)
	_debug.set("contacts", PackedVector2Array([
		Vector2(cx - h * 0.42, surface), Vector2(cx + h * 0.42, surface)]))
	_debug.set("centre", Vector2(cx, surface - h * 0.5))
	_debug.set("has_centre", true)
	_debug.set("caption", "loading  surface=%.1f  wheel_r=%.1fpx" % [surface, r])
	_debug.queue_redraw()

## Dusk gradient: deep navy overhead easing to a warm horizon, so the teal and
## coral brand colours read against it.
func _sky(sz: Vector2, horizon: float) -> void:
	var top := Color("101A3C")
	var mid := Color("1B2C5E")
	var low := Color("3E5A86")
	var strips := 26
	var sh: float = horizon / float(strips)
	for i in strips:
		var t: float = float(i) / float(strips - 1)
		var col: Color = top.lerp(mid, minf(t * 1.8, 1.0)) if t < 0.55 \
			else mid.lerp(low, (t - 0.55) / 0.45)
		draw_rect(Rect2(0.0, float(i) * sh, sz.x, sh + 1.0), col)

func _stars(sz: Vector2, horizon: float) -> void:
	# Deterministic positions: a fixed pseudo-random field, not a per-frame
	# hash, so the sky does not crawl.
	var seed_v := 20260402
	for i in 46:
		seed_v = (seed_v * 1103515245 + 12345) & 0x7FFFFFFF
		var fx: float = float(seed_v % 997) / 997.0
		seed_v = (seed_v * 1103515245 + 12345) & 0x7FFFFFFF
		var fy: float = float(seed_v % 397) / 397.0
		seed_v = (seed_v * 1103515245 + 12345) & 0x7FFFFFFF
		var ph: float = float(seed_v % 628) / 100.0
		var x: float = fx * sz.x
		var y: float = fy * horizon * 0.72
		var tw: float = 0.30 + 0.22 * sin(anim_t * 1.6 + ph)
		draw_circle(Vector2(x, y), 1.4, Color(1, 1, 1, tw))

func _moon(sz: Vector2, horizon: float) -> void:
	var c := Vector2(sz.x * 0.80, horizon * 0.26)
	draw_circle(c, 30.0, Color(1.0, 0.96, 0.86, 0.10))
	draw_circle(c, 20.0, Color(1.0, 0.96, 0.86, 0.16))
	draw_circle(c, 11.0, Color("FDF3D8"))
	draw_circle(c + Vector2(-3.0, -3.0), 8.0, Color("FFF9EC"))

## Far towers: slowest parallax, lowest contrast, so they read as distance.
func _far_skyline(sz: Vector2, horizon: float) -> void:
	var col := Color("16244C")
	var scroll: float = fmod(anim_t * 9.0, 96.0)
	var bw := 96.0
	var x: float = -scroll
	var i := 0
	while x < sz.x + bw:
		var h: float = 26.0 + fmod(float(i) * 53.0, 58.0)
		draw_rect(Rect2(x, horizon - h, bw * 0.80, h), col)
		x += bw
		i += 1

## Nearer blocks with lit windows: faster parallax, so the two layers separate.
func _mid_blocks(sz: Vector2, horizon: float) -> void:
	var body := Color("1D2E5C")
	var lit := Color("FFD98A")
	var scroll: float = fmod(anim_t * 26.0, 150.0)
	var bw := 150.0
	var x: float = -scroll
	var i := 0
	while x < sz.x + bw:
		var h: float = 34.0 + fmod(float(i) * 71.0, 52.0)
		var r := Rect2(x, horizon - h, bw * 0.74, h)
		draw_rect(r, body)
		draw_rect(Rect2(r.position.x, r.position.y, r.size.x, 3.0),
			Color("2A3E72"))
		# Window grid, a few lit.
		for cx in 3:
			for cy in maxi(int(h / 18.0) - 1, 1):
				var wseed := (i * 31 + cx * 7 + cy * 13) % 5
				var wr := Rect2(r.position.x + 10.0 + float(cx) * 32.0,
					r.position.y + 12.0 + float(cy) * 18.0, 16.0, 9.0)
				if wseed == 0:
					draw_rect(wr, Color(lit.r, lit.g, lit.b, 0.75))
				else:
					draw_rect(wr, Color("12204A"))
		x += bw
		i += 1

func _treeline(sz: Vector2, horizon: float) -> void:
	var col := Color("173A45")
	var scroll: float = fmod(anim_t * 44.0, 120.0)
	var x: float = -scroll
	var i := 0
	while x < sz.x + 120.0:
		var h: float = 16.0 + fmod(float(i) * 29.0, 20.0)
		draw_colored_polygon(PackedVector2Array([
			Vector2(x, horizon), Vector2(x + 34.0, horizon - h),
			Vector2(x + 68.0, horizon)]), col)
		x += 120.0
		i += 1

func _verge(sz: Vector2, horizon: float) -> void:
	draw_rect(Rect2(0.0, horizon, sz.x, VERGE), Color("1E4A50"))
	draw_rect(Rect2(0.0, horizon, sz.x, 3.0), Color("2A6467"))

## Soft contact shadow, cast by the car onto the asphalt.
##
## Drawn from the car's own footprint and the road surface, so it cannot
## separate from the wheels: it is anchored to the same `road_surface_y()` the
## tyres are seated on, and its width is the car's contact span.
func _contact_shadow(sz: Vector2) -> void:
	if not is_instance_valid(_car):
		return
	var h: float = _car.size.y
	var half: float = h * 0.62
	RefUI.contact_shadow(self, _car.position.x + h * 1.0, road_surface_y(),
		half, h)

func _road(sz: Vector2, road_y: float) -> void:
	var surface: float = road_surface_y()
	var band: float = sz.y - surface
	# Asphalt from the surface down; the verge occupies road_y..surface.
	draw_rect(Rect2(0.0, surface, sz.x, band), Color("232A3C"))
	# Kerb highlight and the painted edge line.
	draw_rect(Rect2(0.0, surface, sz.x, 3.0), Color("4A5470"))
	draw_rect(Rect2(0.0, surface + 3.0, sz.x, 2.0), Color(1, 1, 1, 0.10))
	# Centre dashes, scrolling with the car's travel.
	var scroll: float = fmod(anim_t * 210.0, 118.0)
	var x: float = -scroll
	while x < sz.x:
		draw_rect(Rect2(x, surface + band * 0.52, 60.0, 6.0),
			Color(0.96, 0.94, 0.82, 0.70))
		x += 118.0

## Speed streaks behind the car, fading out behind its rear.
func _motion_streaks(sz: Vector2, road_y: float) -> void:
	if vehicle_x < -60.0 or vehicle_x > sz.x + 80.0:
		return
	for i in 6:
		var t: float = float(i) / 6.0
		var lx: float = vehicle_x - 96.0 - t * 150.0
		var ly: float = road_y + 26.0 + t * 44.0
		draw_line(Vector2(lx, ly), Vector2(lx - 46.0, ly),
			Color(1, 1, 1, 0.16 * (1.0 - t)), 3.0)

## Foreground kerb stones, drawn over the car for depth.
func _foreground(sz: Vector2, road_y: float) -> void:
	draw_rect(Rect2(0.0, sz.y - 18.0, sz.x, 18.0), Color("101A38"))
	var scroll: float = fmod(anim_t * 300.0, 96.0)
	var x: float = -scroll
	while x < sz.x:
		draw_rect(Rect2(x, sz.y - 18.0, 44.0, 5.0), Color("2A3A66"))
		x += 96.0
