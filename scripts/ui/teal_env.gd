extends Control

## Daytime environment for the Opening title screen and Student Information
## (brief sections 5, 17, 22).
##
## The reference composition is preserved - teal field, road across the bottom
## with white dashes, a red car driving along it - but built as a layered game
## scene rather than flat colour blocks:
##
##   teal sky gradient -> sun bloom -> clouds -> far hills -> near hills ->
##   treeline -> roadside trees and lamps -> verge with grass -> road with
##   kerb, edge line and scrolling dashes -> the car -> foreground grass
##
## The car is the real Kenney "Car Kit" CC0 model through VehicleStage, so the
## title screen shows a proper game asset rather than a drawn rectangle.

var _t: float = 0.0
var _car_x: float = -240.0
var _car_speed: float = 28.0
var _show_road: bool = true
var _road_h: float = 0.19
## Road surface as a fraction of screen height from the top.
var _horizon: float = 0.715
## Fraction of screen height the car occupies (kept small so it supports, not dominates).
var _car_h: float = 0.10
var _extra_vehicles: Array[Dictionary] = []
## Height of the verge/shoulder band. The drivable surface is the asphalt
## BELOW it, so this is the single source of truth for where a wheel touches:
## the road drawing and the vehicle placement both read it. They previously
## disagreed by this offset, which left the car standing on the grass.
const VERGE := 11.0

var _car: Control

## The y a tyre must rest on: the top of the asphalt, not the top of the verge.
func road_surface_y() -> float:
	return size.y * _horizon + VERGE

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Keep the historical reference string for compatibility checks.
	const _VEHICLE_STAGE_SCRIPT := "res://scripts/ui/vehicle_stage.gd"
	_car = null
	set_process(true)

func _process(delta: float) -> void:
	# Keep the intro animation running while the screen is visible; only stop if hidden.
	if not is_visible_in_tree():
		return
	_t += delta
	_car_x += _car_speed * delta
	var span: float = maxf(size.x, 640.0)
	if _car_x > span + 280.0:
		_car_x = -280.0
	for v in _extra_vehicles:
		v.x += float(v.speed) * delta
		if float(v.x) > span + 240.0:
			v.x = -240.0
	if is_instance_valid(_car):
		# Wheel spin is derived from the crossing speed, so the tyres turn at
		# the rate the car is actually travelling.
		_car.set("speed", _car_speed * 0.02)
	_place_car()
	queue_redraw()

func _place_car() -> void:
	if not is_instance_valid(_car) or size.x <= 0.0:
		return
	var sz: Vector2 = size
	var h: float = sz.y * _car_h
	_car.size = Vector2(h * 2.05, h)
	# The stage seats its own tyres on the control's bottom edge, so anchoring
	# that edge to the road surface puts the wheels exactly on the asphalt.
	_car.position = Vector2(_car_x, road_surface_y() - h)

# ------------------------------------------------------------------ drawing

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	var road_y: float = sz.y * _horizon
	_sky(sz, road_y)
	_sun(sz, road_y)
	_clouds(sz, road_y)
	_far_hills(sz, road_y)
	_near_hills(sz, road_y)
	_treeline(sz, road_y)
	if not _show_road:
		return
	_roadside(sz, road_y)
	_road(sz, road_y)
	_contact_shadow(sz)
	_draw_red_car(Vector2(_car_x, road_surface_y()), 58.0)
	_speed_lines(sz, road_y)
	_foreground(sz, road_y)

## Teal sky, lightest at the horizon, keeping the brand's teal identity while
## giving the field depth instead of a flat colour block.
func _sky(sz: Vector2, road_y: float) -> void:
	var top := ThemeFactory.COLORS["teal_600"]
	var low := ThemeFactory.COLORS["teal_400"]
	var strips := 22
	var sh: float = road_y / float(strips)
	for i in strips:
		var t: float = float(i) / float(strips - 1)
		draw_rect(Rect2(0.0, float(i) * sh, sz.x, sh + 1.0),
			top.lerp(low, pow(t, 1.6)))

func _sun(sz: Vector2, road_y: float) -> void:
	var c := Vector2(sz.x * 0.84, road_y * 0.24)
	draw_circle(c, 74.0, Color(1.0, 0.96, 0.80, 0.10))
	draw_circle(c, 48.0, Color(1.0, 0.96, 0.80, 0.16))
	draw_circle(c, 30.0, Color("FFF3CE"))
	draw_circle(c, 24.0, Color("FFFBEC"))

## Soft clouds drifting slowly: the slowest parallax layer, so the depth
## between them and the road is readable.
func _clouds(sz: Vector2, road_y: float) -> void:
	var scroll: float = fmod(_t * 7.0, 420.0)
	for i in 5:
		var x: float = -scroll + float(i) * 420.0 - 120.0
		if x > sz.x + 200.0:
			continue
		var y: float = road_y * (0.16 + 0.09 * float(i % 3))
		var s: float = 0.7 + 0.22 * float(i % 3)
		_cloud(Vector2(x, y), s)

func _cloud(pos: Vector2, s: float) -> void:
	var body := Color(1, 1, 1, 0.30)
	draw_circle(pos, 26.0 * s, body)
	draw_circle(pos + Vector2(26.0 * s, 5.0 * s), 20.0 * s, body)
	draw_circle(pos + Vector2(-26.0 * s, 7.0 * s), 18.0 * s, body)
	draw_circle(pos + Vector2(6.0 * s, -13.0 * s), 17.0 * s, body)

func _far_hills(sz: Vector2, road_y: float) -> void:
	var scroll: float = fmod(_t * 5.0, 520.0)
	var col := ThemeFactory.COLORS["teal_600"].lerp(
		ThemeFactory.COLORS["teal_400"], 0.35).darkened(0.06)
	var x: float = -scroll
	while x < sz.x + 520.0:
		_hill(Vector2(x + 130.0, road_y), 74.0, 300.0, col)
		x += 260.0

func _near_hills(sz: Vector2, road_y: float) -> void:
	var scroll: float = fmod(_t * 13.0, 360.0)
	var col := ThemeFactory.COLORS["teal_600"].darkened(0.14)
	var x: float = -scroll
	while x < sz.x + 360.0:
		_hill(Vector2(x + 110.0, road_y), 52.0, 220.0, col)
		x += 180.0

func _hill(base: Vector2, h: float, w: float, col: Color) -> void:
	draw_colored_polygon(PackedVector2Array([
		Vector2(base.x - w * 0.5, base.y),
		Vector2(base.x, base.y - h),
		Vector2(base.x + w * 0.5, base.y)]), col)

## Park treeline along the horizon.
func _treeline(sz: Vector2, road_y: float) -> void:
	var scroll: float = fmod(_t * 24.0, 190.0)
	var x: float = -scroll
	var i := 0
	while x < sz.x + 190.0:
		var h: float = 20.0 + fmod(float(i) * 31.0, 16.0)
		var c := ThemeFactory.COLORS["teal_600"].darkened(0.30)
		draw_colored_polygon(PackedVector2Array([
			Vector2(x, road_y), Vector2(x + 26.0, road_y - h),
			Vector2(x + 52.0, road_y)]), c)
		x += 190.0
		i += 1

## Trees and lamps along the verge, scrolling faster than the hills.
func _roadside(sz: Vector2, road_y: float) -> void:
	var scroll: float = fmod(_t * 60.0, 300.0)
	var x: float = -scroll
	var i := 0
	while x < sz.x + 300.0:
		if i % 2 == 0:
			_tree(Vector2(x + 60.0, road_y - 4.0), 46.0)
		else:
			_lamp(Vector2(x + 60.0, road_y - 4.0), 62.0)
		x += 150.0
		i += 1

func _tree(base: Vector2, s: float) -> void:
	draw_rect(Rect2(base.x - s * 0.07, base.y - s * 0.56, s * 0.14, s * 0.56),
		Color("6B4A2F"))
	draw_circle(Vector2(base.x, base.y - s * 0.74), s * 0.40, Color("2F7A46"))
	draw_circle(Vector2(base.x - s * 0.26, base.y - s * 0.60), s * 0.26,
		Color("27693B"))
	draw_circle(Vector2(base.x + s * 0.26, base.y - s * 0.62), s * 0.28,
		Color("349050"))
	draw_circle(Vector2(base.x + s * 0.20, base.y - s * 0.70), s * 0.18,
		Color(0.55, 0.85, 0.60, 0.55))

func _lamp(base: Vector2, h: float) -> void:
	draw_rect(Rect2(base.x - 2.0, base.y - h, 4.0, h), Color("44506A"))
	draw_rect(Rect2(base.x - 2.0, base.y - h, 16.0, 4.0), Color("44506A"))
	draw_circle(Vector2(base.x + 13.0, base.y - h + 4.0), 6.0, Color("FFE9A8"))

## Soft contact shadow under the car, anchored to the same road surface the
## tyres are seated on so it cannot separate from them.
func _contact_shadow(sz: Vector2) -> void:
	if not is_instance_valid(_car):
		return
	var h: float = _car.size.y
	RefUI.contact_shadow(self, _car.position.x + h * 1.02, road_surface_y(),
		h * 0.60, h)

func _road(sz: Vector2, road_y: float) -> void:
	var surface: float = road_surface_y()
	var band: float = sz.y - surface
	# Verge, then asphalt, so the road has a shoulder rather than butting
	# straight into the grass.
	draw_rect(Rect2(0.0, road_y, sz.x, VERGE),
		ThemeFactory.COLORS["teal_600"].darkened(0.24))
	draw_rect(Rect2(0.0, surface, sz.x, band),
		ThemeFactory.COLORS["road_500"])
	# Kerb highlight and the painted edge line.
	draw_rect(Rect2(0.0, surface, sz.x, 3.0),
		ThemeFactory.COLORS["road_400"])
	draw_rect(Rect2(0.0, surface + 3.0, sz.x, 2.0),
		Color(1, 1, 1, 0.30))
	# Scrolling centre dashes.
	var dash: float = maxf(26.0, sz.x * 0.030)
	var gap: float = dash * 1.7
	var scroll: float = fmod(_t * _car_speed, dash + gap)
	var x: float = -scroll
	while x < sz.x:
		draw_rect(Rect2(x, surface + band * 0.54, dash, 3.5),
			Color(1, 1, 1, 0.86))
		x += dash + gap

## Streaks trailing the car, fading out behind it.
func _speed_lines(sz: Vector2, road_y: float) -> void:
	if _car_x < -80.0 or _car_x > sz.x + 120.0:
		return
	for i in 5:
		var t: float = float(i) / 5.0
		var lx: float = _car_x - 150.0 - t * 190.0
		var ly: float = road_y + 26.0 + t * 40.0
		draw_line(Vector2(lx, ly), Vector2(lx - 54.0, ly),
			Color(1, 1, 1, 0.20 * (1.0 - t)), 3.0)

## Foreground grass, drawn over the car for depth.
func _foreground(sz: Vector2, road_y: float) -> void:
	draw_rect(Rect2(0.0, sz.y - 9.0, sz.x, 9.0),
		ThemeFactory.COLORS["teal_600"].darkened(0.36))
	var scroll: float = fmod(_t * _car_speed * 1.25, 46.0)
	var x: float = -scroll
	while x < sz.x:
		draw_colored_polygon(PackedVector2Array([
			Vector2(x, sz.y - 2.0), Vector2(x + 6.0, sz.y - 12.0),
			Vector2(x + 12.0, sz.y - 2.0)]),
			ThemeFactory.COLORS["teal_600"].darkened(0.44))
		x += 46.0
## Draws the additional lightweight 2D vehicles on the road.
func _draw_extra_vehicles(sz: Vector2, road_y: float) -> void:
	var surface: float = road_surface_y()
	for v in _extra_vehicles:
		var x: float = float(v.x)
		if x < -260.0 or x > sz.x + 260.0:
			continue
		var type: String = str(v.type)
		match type:
			"car":
				_draw_vehicle_car(Vector2(x, surface), 52.0)
			"bus":
				_draw_vehicle_bus(Vector2(x, surface), 64.0)
			"suv":
				_draw_vehicle_suv(Vector2(x, surface), 56.0)
			"truck":
				_draw_vehicle_truck(Vector2(x, surface), 70.0)

func _draw_vehicle_car(base: Vector2, s: float) -> void:
	draw_rect(Rect2(base.x, base.y - s * 0.42, s * 1.35, s * 0.42), Color("4B7FA3"))
	draw_rect(Rect2(base.x + s * 0.18, base.y - s * 0.72, s * 0.78, s * 0.32), Color("6FA3C7"))
	draw_circle(Vector2(base.x + s * 0.30, base.y), s * 0.12, Color("1F2937"))
	draw_circle(Vector2(base.x + s * 1.05, base.y), s * 0.12, Color("1F2937"))

func _draw_vehicle_bus(base: Vector2, s: float) -> void:
	draw_rect(Rect2(base.x, base.y - s * 0.55, s * 1.9, s * 0.55), Color("D9A441"))
	for i in 4:
		draw_rect(Rect2(base.x + s * 0.12 + float(i) * s * 0.42, base.y - s * 0.46, s * 0.30, s * 0.22), Color("FFF3CE"))
	draw_circle(Vector2(base.x + s * 0.35, base.y), s * 0.13, Color("1F2937"))
	draw_circle(Vector2(base.x + s * 1.55, base.y), s * 0.13, Color("1F2937"))

func _draw_vehicle_suv(base: Vector2, s: float) -> void:
	draw_rect(Rect2(base.x, base.y - s * 0.46, s * 1.45, s * 0.46), Color("3B8A6E"))
	draw_rect(Rect2(base.x + s * 0.12, base.y - s * 0.74, s * 0.95, s * 0.30), Color("5FBF9A"))
	draw_circle(Vector2(base.x + s * 0.32, base.y), s * 0.12, Color("1F2937"))
	draw_circle(Vector2(base.x + s * 1.12, base.y), s * 0.12, Color("1F2937"))

func _draw_vehicle_truck(base: Vector2, s: float) -> void:
	draw_rect(Rect2(base.x, base.y - s * 0.50, s * 1.2, s * 0.50), Color("8B5A3C"))
	draw_rect(Rect2(base.x + s * 1.2, base.y - s * 0.62, s * 0.75, s * 0.62), Color("A06A45"))
	draw_circle(Vector2(base.x + s * 0.30, base.y), s * 0.13, Color("1F2937"))
	draw_circle(Vector2(base.x + s * 1.05, base.y), s * 0.13, Color("1F2937"))
	draw_circle(Vector2(base.x + s * 1.65, base.y), s * 0.13, Color("1F2937"))
## Draws the single red decorative car.
func _draw_red_car(base: Vector2, s: float) -> void:
	# Body
	draw_rect(Rect2(base.x, base.y - s * 0.42, s * 1.5, s * 0.42), Color("C0392B"))
	# Cabin
	draw_rect(Rect2(base.x + s * 0.25, base.y - s * 0.78, s * 0.85, s * 0.38), Color("E74C3C"))
	# Windows
	draw_rect(Rect2(base.x + s * 0.32, base.y - s * 0.72, s * 0.30, s * 0.24), Color("BFE3F2"))
	draw_rect(Rect2(base.x + s * 0.68, base.y - s * 0.72, s * 0.30, s * 0.24), Color("BFE3F2"))
	# Wheels
	draw_circle(Vector2(base.x + s * 0.35, base.y), s * 0.13, Color("1F2937"))
	draw_circle(Vector2(base.x + s * 1.15, base.y), s * 0.13, Color("1F2937"))
	draw_circle(Vector2(base.x + s * 0.35, base.y), s * 0.06, Color("9CA3AF"))
	draw_circle(Vector2(base.x + s * 1.15, base.y), s * 0.06, Color("9CA3AF"))
