extends Control

## Stage painter for the Sessions 3-5 Newton's Laws playground.
##
## =========================================================================
## WHAT THIS DRAWS
## =========================================================================
##
## Four activities from the client's `Simulation_Parts_Only_Sessions_3-5.docx`
## mockups, one at a time:
##
##   CAR        a car on a road, with the applied-force arrow, the friction
##              arrow and live speed / acceleration plates
##   CIRCULAR   a body on a circular path, with the radius line and the
##              centre-seeking (centripetal) arrow
##   BALANCE    a crate with independent left and right force arrows and the
##              NET FORCE read-out, exactly the mockup's two cases
##   CART       the Second Law cart with its mass plate, force arrow and the
##              F = ma working
##
## =========================================================================
## WHY THE PAINTER READS THE LAB'S NUMBERS
## =========================================================================
##
## This node owns no physics. The lab integrates the motion and pushes its state
## in before every repaint, so the arrow lengths, the distance travelled and the
## speed plate are all drawn from the same numbers that produced the motion.
## There is no second, cosmetic model to disagree with the experiment.
##
## Everything is drawn in PIXEL space. Metres are converted exactly once, here,
## with `LabUnits.PX_PER_M`, so the physics stays in SI units.

const PX_PER_M := 26.0
## Road surface, as a fraction of the stage height. The app's other labs place
## theirs at 0.70; matching that keeps the four activities reading as one family.
const ROAD_FRAC := 0.74
const ASPHALT := Color("3B4252")
const ASPHALT_EDGE := Color("2A3040")
const GRASS := Color("6FA36B")
const SKY_TOP := Color("BFE3F2")
const SKY_BOTTOM := Color("E8F4F7")
const INK := Color("1B2430")
const GOLD := Color("E9B949")
const ORANGE := Color("E07A2F")
const BLUE := Color("2F6FB2")
const RED := Color("C7473B")
const WHITE := Color("FFFFFF")

var mode: int = 0

## Car activity.
var car_x_m: float = 0.0
var car_v_m_s: float = 0.0
var car_force_n: float = 0.0
var car_friction_n: float = 0.0
var car_mass_kg: float = 20.0
var car_heavy: bool = false
var car_a_m_s2: float = 0.0
var car_cam_m: float = 0.0

## Circular activity.
var cir_speed_m_s: float = 2.0
var cir_radius_m: float = 1.0
var cir_angle_rad: float = 0.0
var cir_accel_m_s2: float = 0.0

## Balanced / unbalanced activity.
var bal_left_n: float = 0.0
var bal_right_n: float = 0.0
var bal_mass_kg: float = 10.0
var bal_x_m: float = 0.0
var bal_v_m_s: float = 0.0
var bal_a_m_s2: float = 0.0
var bal_net_n: float = 0.0

## Second Law cart activity.
var fma_mass_kg: float = 10.0
var fma_force_n: float = 50.0
var fma_friction_n: float = 0.0
var fma_a_m_s2: float = 0.0
var fma_x_m: float = 0.0
var fma_v_m_s: float = 0.0
var fma_floor: String = "Smooth Floor"

var running: bool = false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 1.0 or h <= 1.0:
		return
	_draw_sky(w, h)
	var road_y: float = h * ROAD_FRAC
	match mode:
		1:
			_draw_circular(w, h, road_y)
		2:
			_draw_balanced(w, h, road_y)
		3:
			_draw_cart(w, h, road_y)
		_:
			_draw_car(w, h, road_y)

# ------------------------------------------------------------------ scenery

## Sky, sun and distant hills.
##
## This used to be two flat rectangles meeting at 55% of the stage, with three
## flat triangular hills on top. The seam between the two bands cut a pale
## horizontal line straight through the hills, which read as a display fault in
## every capture, and the triangles looked cut out of paper. The bands are now
## a short gradient and the hills are sampled half-ellipses, still low-contrast
## so the apparatus stays the subject.
func _draw_sky(w: float, h: float) -> void:
	var horizon: float = h * ROAD_FRAC
	var bands: int = 24
	var band_h: float = horizon / float(bands)
	for i in bands:
		var t: float = float(i) / float(bands - 1)
		draw_rect(Rect2(0.0, band_h * float(i), w, band_h + 1.0),
			SKY_TOP.lerp(Color("F1FAF9"), t))
	draw_circle(Vector2(w * 0.90, horizon * 0.40), 18.0, Color(1.0, 0.96, 0.77, 0.80))
	draw_circle(Vector2(w * 0.90, horizon * 0.40), 12.0, Color(1.0, 0.99, 0.91, 0.9))
	for cl in [Vector2(w * 0.18, horizon * 0.19), Vector2(w * 0.52, horizon * 0.12)]:
		draw_circle(cl, 12.0, Color(1, 1, 1, 0.52))
		draw_circle(cl + Vector2(15, 4), 9.0, Color(1, 1, 1, 0.42))
		draw_circle(cl + Vector2(-14, 5), 8.0, Color(1, 1, 1, 0.38))
	_hill(w * 0.18, w * 0.32, horizon * 0.34, horizon, Color("AECFBC"))
	_hill(w * 0.58, w * 0.40, horizon * 0.28, horizon, Color("A4C6B1"))
	_hill(w * 0.94, w * 0.30, horizon * 0.23, horizon, Color("B3D2BF"))

## A sampled half-ellipse hill sitting on `base_y`.
func _hill(cx: float, rx: float, ry: float, base_y: float, colour: Color) -> void:
	var pts := PackedVector2Array()
	var steps: int = 28
	for i in steps + 1:
		var t: float = float(i) / float(steps)
		var x: float = cx - rx + 2.0 * rx * t
		var k: float = 1.0 - pow((x - cx) / maxf(rx, 1.0), 2.0)
		pts.append(Vector2(x, base_y - ry * sqrt(maxf(k, 0.0))))
	pts.append(Vector2(cx + rx, base_y))
	pts.append(Vector2(cx - rx, base_y))
	draw_colored_polygon(pts, colour)

func _draw_road(w: float, h: float, road_y: float) -> void:
	draw_rect(Rect2(0, road_y, w, h - road_y), ASPHALT)
	draw_line(Vector2(0, road_y), Vector2(w, road_y), ASPHALT_EDGE, 3.0)
	# Lane dashes. They scroll with the car, which is what makes the motion
	# readable on a fixed camera.
	var dash_y: float = road_y + (h - road_y) * 0.45
	var offset: float = fposmod(-car_cam_m * PX_PER_M, 78.0)
	var x: float = offset - 78.0
	while x < w + 78.0:
		draw_rect(Rect2(x, dash_y, 40.0, 3.0), Color(0.85, 0.87, 0.90, 0.55))
		x += 78.0
	draw_rect(Rect2(0, road_y, w, 4.0), GRASS.darkened(0.25))

func _draw_hills_ground(w: float, h: float, road_y: float) -> void:
	draw_rect(Rect2(0, road_y, w, h - road_y), GRASS)
	draw_rect(Rect2(0, road_y, w, 5.0), GRASS.darkened(0.28))

# ------------------------------------------------------------------ car

func _draw_car(w: float, h: float, road_y: float) -> void:
	_draw_road(w, h, road_y)
	# Anchor the car a third of the way in, not 90 px from the edge: at 90 px the
	# braking arrow had nowhere to go and was drawn off the left of the stage.
	var sx: float = w * 0.34 + (car_x_m - car_cam_m) * PX_PER_M
	# The car keeps a fixed screen position until it reaches the middle of the
	# stage; `car_cam_m` supplies that scroll. Clamp the sprite so it is never
	# drawn outside the frame.
	sx = clampf(sx, 84.0, w - 96.0)
	_draw_vehicle(Vector2(sx, road_y), 176.0, 54.0, Color("2F6FB2"))
	# The load is visible, not just a number: the heavy choice puts crates on
	# the roof rack, matching the client's "add or remove weight" instruction.
	if car_heavy:
		for i in 2:
			var bx: float = sx - 30.0 + float(i) * 34.0
			var by: float = road_y - 54.0 - 30.0
			draw_rect(Rect2(bx, by - 20.0, 28.0, 20.0), Color("C89A5B"))
			draw_rect(Rect2(bx, by - 20.0, 28.0, 20.0), Color("8A6535"), false, 1.5)
		draw_line(Vector2(sx - 40.0, road_y - 84.0), Vector2(sx + 40.0, road_y - 84.0),
			Color("5A6470"), 2.0)
	# Force and friction, drawn from the SAME numbers the solver integrated.
	var body_mid := Vector2(sx, road_y - 54.0)
	if car_force_n > 0.5:
		_arrow(body_mid + Vector2(96, -18), _len_for(car_force_n, 100.0, 46.0, 128.0),
			GOLD, "F = %d N" % int(car_force_n))
	if car_friction_n > 0.5:
		# Room-clamped: the arrow may not leave the stage, whatever the car's
		# position. The old fixed length ran past the left edge before START.
		var origin_x: float = body_mid.x - 96.0
		var flen: float = minf(_len_for(car_friction_n, 100.0, 34.0, 100.0),
			origin_x - 14.0)
		_arrow(Vector2(origin_x, body_mid.y - 18), flen, ORANGE,
			"f = %d N" % int(round(car_friction_n)), true)
	# Live plates at the top-right of the stage: the mockup prints speed and
	# acceleration above the road, and the right-aligned pair stays clear of the
	# formula instrument in the opposite corner at every supported width.
	_plate(Vector2(w - 246, 10), "Speed", "%.1f m/s" % absf(car_v_m_s), BLUE)
	_plate(Vector2(w - 122, 10), "Acceleration", "%.2f m/s²" % car_a_m_s2, RED)
	_plate(Vector2(w - 246, 52), "Mass", "%.0f kg" % car_mass_kg, INK)
	# Distance markers every 5 m, so "how far" is legible without a read-out.
	for i in 9:
		var world_x: float = float(i) * 5.0
		var px: float = (world_x - car_cam_m) * PX_PER_M + 90.0
		if px < 6.0 or px > w - 10.0:
			continue
		draw_line(Vector2(px, road_y + 6), Vector2(px, road_y + 16),
			Color(1, 1, 1, 0.55), 2.0)
		draw_string(ThemeDB.fallback_font, Vector2(px + 3, road_y + 26),
			"%d m" % int(world_x), HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
			Color(1, 1, 1, 0.75))

func _draw_vehicle(pos: Vector2, body_w: float, body_h: float, colour: Color) -> void:
	var road_y: float = pos.y
	var x: float = pos.x
	# Wheels first, so the chassis overlaps them.
	for wx in [x - body_w * 0.30, x + body_w * 0.30]:
		draw_circle(Vector2(wx, road_y - 10.0), 11.0, Color("20242C"))
		draw_circle(Vector2(wx, road_y - 10.0), 5.0, Color("B9C2CC"))
	# Cab and body as two boxes, the shape the mockup's car has.
	var body_rect := Rect2(x - body_w * 0.5, road_y - body_h - 10.0,
		body_w, body_h)
	draw_rect(body_rect, colour)
	draw_rect(body_rect, colour.darkened(0.35), false, 2.0)
	var cab := Rect2(x - body_w * 0.24, road_y - body_h - 30.0,
		body_w * 0.48, 22.0)
	draw_rect(cab, colour.lightened(0.12))
	draw_rect(Rect2(cab.position.x + 4, cab.position.y + 4, cab.size.x - 8,
		cab.size.y - 8), Color(0.78, 0.90, 0.96, 0.9))
	draw_circle(Vector2(x + body_w * 0.42, road_y - body_h - 4.0), 3.5,
		Color("FFF2B0"))

# ------------------------------------------------------------------ circular

func _draw_circular(w: float, h: float, road_y: float) -> void:
	draw_rect(Rect2(0, road_y, w, h - road_y), GRASS)
	draw_rect(Rect2(0, road_y, w, 5.0), GRASS.darkened(0.28))
	# The path is drawn proportional to the numeric radius (1 m smallest
	# readable, 4 m at the stage maximum); the radius line/chip carry the
	# exact value alongside.
	var max_r: float = minf(w * 0.30, (road_y - 150.0) * 0.5)
	max_r = maxf(max_r, 96.0)
	# Proportional to the numeric radius (1 m at the smallest readable size,
	# 4 m at the stage maximum) so drawn size tracks the plate value.
	var r_px: float = clampf(cir_radius_m * (max_r / 4.0), 28.0, max_r)
	var centre := Vector2(w * 0.46, road_y - 36.0 - r_px)
	# A pale disc under the path separates the circle from the hills behind it,
	# so the path reads as a drawn track and not as a random outline.
	draw_circle(centre, r_px + 6.0, Color(0.94, 0.98, 0.95, 0.55))
	draw_arc(centre, r_px, 0.0, TAU, 72, Color(0.16, 0.27, 0.38, 0.60), 3.0, true)
	draw_circle(centre, 5.0, INK)
	var p := centre + Vector2(cos(cir_angle_rad), sin(cir_angle_rad)) * r_px
	# Radius line, with its label on a chip at the midpoint so it cannot be
	# crossed by the ball, the arrow or the centre dot.
	draw_line(centre, p, Color(0.25, 0.35, 0.45, 0.7), 2.0)
	var mid: Vector2 = centre + (p - centre) * 0.45
	var radial: Vector2 = (p - centre).normalized()
	_chip("r = %.1f m" % cir_radius_m,
		mid + Vector2(-radial.y, radial.x) * 24.0, Color("2F6FB2"))
	draw_circle(p, 15.0, Color("E9B949"))
	draw_circle(p, 6.0, Color("FFF6D6"))
	# The velocity is tangent; the acceleration points at the centre. Both are
	# drawn from the body, so "which way is it being pulled" is visible. The
	# chips sit on opposite sides of the ball instead of on top of it.
	var tangent := Vector2(-sin(cir_angle_rad), cos(cir_angle_rad))
	# Arrow lengths scale with the quantities they represent (floored so a
	# small value still reads), instead of fixed lengths for every setting.
	var vel_len: float = _len_for(cir_speed_m_s, 5.0, 30.0, 84.0)
	var acc_len: float = _len_for(cir_accel_m_s2, 25.0, 26.0, 76.0)
	_arrow(p, vel_len, BLUE, "", false, tangent)
	_arrow(p, acc_len, RED, "", true, (centre - p).normalized())
	_chip("a_c", p + (centre - p).normalized() * (acc_len * 0.62) - tangent * 20.0,
		Color("C7473B"))
	_chip("v = %.1f m/s" % cir_speed_m_s,
		p + tangent * (vel_len + 18.0) + (centre - p).normalized() * 8.0, Color("2F6FB2"))
	_plate(Vector2(w - 246, 10), "Radius", "%.1f m" % cir_radius_m, BLUE)
	_plate(Vector2(w - 122, 10), "Speed", "%.1f m/s" % cir_speed_m_s, INK)
	_plate(Vector2(w - 246, 52), "Centripetal a", "%.2f m/s²" % cir_accel_m_s2, RED)

# ------------------------------------------------------------------ balanced

func _draw_balanced(w: float, h: float, road_y: float) -> void:
	_draw_hills_ground(w, h, road_y)
	var cx: float = w * 0.5 + bal_x_m * PX_PER_M
	cx = clampf(cx, 80.0, w - 80.0)
	var box_w: float = 124.0
	var box_h: float = 92.0
	var rect := Rect2(cx - box_w * 0.5, road_y - box_h, box_w, box_h)
	draw_rect(rect, Color("B5854F"))
	draw_rect(rect, Color("7A552F"), false, 3.0)
	# Crate slats, so the object reads as a crate rather than a rectangle.
	for i in 3:
		var y: float = rect.position.y + 18.0 * float(i + 1)
		draw_line(Vector2(rect.position.x + 4, y),
			Vector2(rect.end.x - 4, y), Color(0.42, 0.28, 0.15, 0.55), 2.0)
	var mid := Vector2(cx, road_y - box_h * 0.5)
	if bal_left_n > 0.5:
		_arrow(Vector2(rect.position.x - 4, mid.y),
			_len_for(bal_left_n, 100.0, 30.0, 120.0), BLUE,
			"%d N" % int(bal_left_n))
	if bal_right_n > 0.5:
		_arrow(Vector2(rect.end.x + 4, mid.y),
			_len_for(bal_right_n, 100.0, 30.0, 120.0), ORANGE,
			"%d N" % int(bal_right_n), true)
	# Net force, above the crate: the mockup prints "Net Force: 0 N" / "50 N".
	var net_text: String = "Net Force: %+d N" % int(round(bal_net_n))
	var net_colour: Color = Color("2E7D4F") if absf(bal_net_n) < 0.5 else Color("B33A2B")
	_plate(Vector2(w - 246, 10), "NET FORCE", net_text, net_colour)
	_plate(Vector2(w - 122, 10), "Acceleration", "%.2f m/s²" % bal_a_m_s2, RED)
	_plate(Vector2(w - 246, 52), "Mass", "%.0f kg" % bal_mass_kg, INK)
	var status: String = "Balanced — no change in motion" if absf(bal_net_n) < 0.5 \
		else "Unbalanced — it accelerates"
	var status_colour: Color = Color("2E7D4F") if absf(bal_net_n) < 0.5 \
		else Color("B33A2B")
	var status_w: float = ThemeDB.fallback_font.get_string_size(status,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	draw_string(ThemeDB.fallback_font,
		Vector2(clampf(cx - status_w * 0.5, 8.0, w - status_w - 8.0),
			rect.position.y - 18.0), status,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, status_colour)

# ------------------------------------------------------------------ second law cart

func _draw_cart(w: float, h: float, road_y: float) -> void:
	_draw_road(w, h, road_y)
	var sx: float = clampf(w * 0.30 + fposmod(fma_x_m, 16.0) * PX_PER_M,
		90.0, w - 110.0)
	_draw_vehicle(Vector2(sx, road_y), 184.0, 50.0, Color("3C7A5A"))
	# Cargo blocks show the mass, so "heavier" is visible and not only a number.
	var blocks: int = clampi(int(round(fma_mass_kg / 10.0)), 0, 5)
	for i in blocks:
		var bx: float = sx - 50.0 + float(i % 3) * 32.0
		# Seated on the tray: the body top is exactly road_y - 50.
		var by: float = road_y - 50.0 - float(i / 3) * 20.0
		draw_rect(Rect2(bx, by - 18.0, 26.0, 18.0), Color("C89A5B"))
		draw_rect(Rect2(bx, by - 18.0, 26.0, 18.0), Color("8A6535"), false, 1.5)
	if fma_force_n > 0.5:
		_arrow(Vector2(sx + 98, road_y - 44), _len_for(fma_force_n, 100.0, 40.0, 120.0),
			GOLD, "F = %d N" % int(fma_force_n))
	if fma_friction_n > 0.5:
		var origin_x: float = sx - 98.0
		var flen: float = minf(_len_for(fma_friction_n, 100.0, 26.0, 90.0),
			origin_x - 14.0)
		_arrow(Vector2(origin_x, road_y - 44), flen, ORANGE,
			"f = %d N" % int(fma_friction_n), true)
	_plate(Vector2(w - 246, 10), "Mass", "%.1f kg" % fma_mass_kg, INK)
	_plate(Vector2(w - 122, 10), "Force", "%d N" % int(fma_force_n), GOLD.darkened(0.25))
	_plate(Vector2(w - 246, 52), "Acceleration", "%.2f m/s²" % fma_a_m_s2, RED)
	# The worked calculation is already in the formula card at the top-left of
	# the stage, and speed and floor are on the chips and in the controls. The
	# old opaque board here repeated all three over the lane markings and read
	# as a second instrument cluster, so it was removed.

# ------------------------------------------------------------------ primitives

## An arrow of `length` px from `from`, in `colour`, labelled at the tip.
##
## `backwards` flips the arrow so a leftward force reads as a leftward force.
## `override_dir` lets a caller give an exact direction (the circular activity);
## it is normalised here so a zero vector cannot produce NaN.
func _arrow(from: Vector2, length: float, colour: Color, label: String,
		backwards: bool = false, override_dir: Vector2 = Vector2.ZERO) -> void:
	var dir: Vector2 = override_dir
	if dir.length_squared() < 0.0001:
		dir = Vector2.LEFT if backwards else Vector2.RIGHT
	dir = dir.normalized()
	var tip: Vector2 = from + dir * maxf(18.0, length)
	draw_line(from, tip, colour, 5.0)
	var side := Vector2(-dir.y, dir.x)
	var head := 11.0
	draw_colored_polygon(PackedVector2Array([
		tip, tip - dir * head + side * head * 0.55,
		tip - dir * head - side * head * 0.55]), colour)
	# The label sits past the tip, nudged off the shaft so it does not sit on
	# the arrowhead.
	var label_pos: Vector2 = tip + dir * 6.0 + side * -12.0
	if backwards:
		# Above the arrowhead, not beside it: the reversely-drawn label used to
		# start under the head and the shaft struck through its first glyphs.
		label_pos = Vector2(tip.x - 10.0, tip.y - 16.0)
	draw_string(ThemeDB.fallback_font, label_pos, label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, colour.darkened(0.15))

## A cream chip for a scene annotation over hills or grass.
func _chip(text: String, centre: Vector2, accent: Color) -> void:
	var font := ThemeDB.fallback_font
	var tw: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
	var rw: float = tw + 12.0
	var cy: float = clampf(centre.y, 14.0, size.y - 24.0)
	var rect := Rect2(clampf(centre.x - rw * 0.5, 4.0, size.x - rw - 4.0),
		cy - 10.0, rw, 19.0)
	draw_rect(rect, Color(1.0, 0.98, 0.92, 0.94))
	draw_rect(rect, accent, false, 1.5)
	draw_string(font, Vector2(rect.position.x + 6.0, rect.position.y + 14.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, accent.darkened(0.2))

## A ruler-scaled arrow length: `value` of `max_value` maps onto
## [`min_len`, `max_len`] px, with a floor so a small force is still visible.
func _len_for(value: float, max_value: float, min_len: float,
		max_len: float) -> float:
	var t: float = clampf(absf(value) / maxf(max_value, 0.001), 0.0, 1.0)
	return lerpf(min_len, max_len, t)

## A small dark instrument plate with a caption and a value.
func _plate(pos: Vector2, caption: String, value: String, accent: Color) -> void:
	var w: float = 112.0
	var h: float = 34.0
	var px: float = clampf(pos.x, 4.0, maxf(4.0, size.x - w - 4.0))
	var rect := Rect2(px, pos.y, w, h)
	draw_rect(rect, Color(0.06, 0.09, 0.15, 0.88))
	draw_rect(rect, accent, false, 2.0)
	draw_string(ThemeDB.fallback_font, Vector2(px + 8, pos.y + 13), caption,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.85, 0.88, 0.92))
	draw_string(ThemeDB.fallback_font, Vector2(px + 8, pos.y + 28), value,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, accent if accent != INK else WHITE)
