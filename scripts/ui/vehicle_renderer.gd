extends Control

## Shared 2.5D vehicle renderer (section 13/14).
##
## Replaces the flat primitive rectangles with a layered vehicle:
##   contact shadow -> body silhouette -> lower body shade -> cabin glass
##   with a highlight -> window frames -> lights -> wheels with hubs and rims
##   -> motion lines while moving
##
## Wheels rotate with distance travelled and the whole body leans under
## braking, so animation is tied to the simulation state rather than being
## decorative (section 14).
##
## Every colour comes from ThemeFactory so the reference palette is preserved.

## set externally by the caller: true while the vehicle is moving forward.
##
## A setter rather than a plain field because `_process` no longer repaints an
## idle vehicle (see `_process`): a state change must still reach the screen on
## the next frame even when nothing else is moving. Writes are guarded by an
## equality test, so a caller that re-asserts the same value every tick - which
## every lab does - queues no redraw at all.
var moving: bool = false:
	set(value):
		if moving == value:
			return
		moving = value
		queue_redraw()
## true while braking; adds brake-light glow. It deliberately does NOT move the
## body: an earlier build leaned the whole vehicle by -h * 0.035 the instant the
## brake came on, which was a one-frame jump of several pixels and read as the
## bus shaking. Brake feedback is colour, not geometry.
var braking: bool = false:
	set(value):
		if braking == value:
			return
		braking = value
		queue_redraw()
## Set by a caller that owns wheel rotation itself and writes `_wheel_angle`
## every frame from a real displacement (the lab drives this from the physics
## wheel body). While true, `_process` never touches `_wheel_angle`, so there is
## exactly one authoritative writer and no frame-rate-dependent decorative spin
## fighting it.
var physics_driven_wheels: bool = false:
	set(value):
		if physics_driven_wheels == value:
			return
		physics_driven_wheels = value
		queue_redraw()
## Bake/divide helpers for labs that render the body once into a texture and
## keep only the wheels dynamic (the First Law drawer on low-end devices,
## where re-tessellating the whole vehicle every frame is the frame budget):
## `omit_wheels` drops the wheel calls (body bake), `wheels_only` draws only
## contact shadow + wheels (the live overlay). Default false/false = the
## historical full-vehicle draw, used by every other caller unchanged.
var omit_wheels: bool = false:
	set(value):
		if omit_wheels == value:
			return
		omit_wheels = value
		queue_redraw()
var wheels_only: bool = false:
	set(value):
		if wheels_only == value:
			return
		wheels_only = value
		queue_redraw()

## -1..1 steering lean of the body.
var steer: float = 0.0
## "bus" | "cart" | "car" | "rocket"
var kind: String = "bus":
	set(value):
		if kind == value:
			return
		kind = value
		queue_redraw()

var _t: float = 0.0
var _wheel_angle: float = 0.0
var _wheel_spin: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)
	set_process(true)

func _process(delta: float) -> void:
	# ## Why this is not an unconditional `queue_redraw()`
	#
	# `_draw()` here is the full vehicle - about 50 primitives, including two
	# spoke wheels and four rounded polygons - and it used to be rebuilt on
	# EVERY frame of every screen that shows a vehicle, including a bus parked
	# at the start line while the learner reads the challenge panel. The
	# canvas item is repainted only when something it paints actually changed:
	#
	#   - the rocket's exhaust flickers on `_t`, so it stays continuous;
	#   - a decorative wheel spin is continuous while it is still turning;
	#   - everything else (state colour, size, a physics-driven wheel) queues
	#     its own redraw from `roll()` or from the setters above.
	if kind == "rocket":
		_t += delta
		queue_redraw()
		return
	if physics_driven_wheels:
		# The caller's `roll()` is the only writer, and it redraws.
		return
	if moving:
		_wheel_spin = lerpf(_wheel_spin, 7.0, delta * 2.4)
	else:
		# Braking slows the wheels rather than snapping them to a stop.
		_wheel_spin = lerpf(_wheel_spin, 0.0, delta * 3.0)
		if _wheel_spin < 0.02:
			# Below a twentieth of a radian per second the wheel is visually
			# stopped; leaving the lerp running forever would keep the vehicle
			# repainting for a rotation no one can see.
			_wheel_spin = 0.0
	if _wheel_spin > 0.0:
		_wheel_angle = fposmod(_wheel_angle + _wheel_spin * delta, TAU)
		queue_redraw()

## Advances the wheels by a fixed distance, for physics driven motion.
func roll(distance: float) -> void:
	# A body at rest reports the same wheel angle every physics tick. Without
	# this guard the First Law bus repaints 60 times a second while parked.
	if absf(distance) < 0.000001:
		return
	_wheel_angle = fposmod(_wheel_angle + distance * 0.06, TAU)
	queue_redraw()

func _draw() -> void:
	var sz := size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	match kind:
		"bus":
			_draw_bus(sz)
		"cart":
			_draw_cart(sz)
		"rocket":
			_draw_rocket(sz)
		_:
			_draw_car(sz)

func _c(key: String) -> Color:
	return ThemeFactory.COLORS[key]

# ------------------------------------------------------------------ helpers

## Elliptical contact shadow, so the vehicle sits on the ground.
func _contact_shadow(cx: float, base_y: float, w: float) -> void:
	draw_set_transform(Vector2(cx, base_y), 0.0, Vector2(1.0, 0.20))
	draw_circle(Vector2.ZERO, w * 0.5, Color(0, 0, 0, 0.26))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## Speed lines trailing behind the vehicle while it moves.
func _motion_lines(x0: float, y0: float, w: float, h: float) -> void:
	var col := Color(1, 1, 1, 0.34)
	for i in 3:
		var off := float(i)
		var y := y0 + h * (0.30 + off * 0.17)
		var len_w := w * (0.30 + 0.10 * (2.0 - off))
		var a := 0.30 - off * 0.08
		var x := x0 - w * 0.02 - off * w * 0.13
		draw_line(Vector2(x - len_w, y), Vector2(x, y),
			Color(col.r, col.g, col.b, maxf(0.06, a)), maxf(2.0, h * 0.05), true)

## Wheel with a tyre, rim, hub and spokes, rotated by `angle`.
func _wheel(centre: Vector2, r: float, angle: float) -> void:
	# Tyre
	draw_circle(centre, r, _c("charcoal_800"))
	# Rim
	draw_circle(centre, r * 0.58, _c("blue_200"))
	# Spokes rotate with the wheel so motion is visible.
	for i in 4:
		var a: float = angle + TAU * float(i) / 4.0
		var d := Vector2(cos(a), sin(a))
		draw_line(centre - d * r * 0.46, centre + d * r * 0.46,
			_c("blue_500"), maxf(1.5, r * 0.13), true)
	# Hub
	draw_circle(centre, r * 0.20, _c("blue_700"))
	# Sheen
	draw_arc(centre, r * 0.78, PI * 1.05, PI * 1.55, 10,
		Color(1, 1, 1, 0.18), maxf(1.0, r * 0.12), true)

## Headlight (leading edge, right) and brake lamp (trailing edge, left).
##
## The labs move every vehicle in +x, so the leading edge is the RIGHT edge.
## The headlight used to be drawn at x+0.02 on the left - the same end as the
## brake lamp - which read as a vehicle travelling backwards with its
## headlights facing away from the direction of motion.
func _lights(x: float, y: float, w: float, h: float) -> void:
	# Headlight, leading (right) edge: housing + lamp.
	var head_x: float = x + w * 0.96
	draw_rect(Rect2(head_x, y, w * 0.04, h * 0.14), _c("orange_200"))
	draw_circle(Vector2(head_x + w * 0.02, y + h * 0.07),
		maxf(2.0, h * 0.10), Color(1.0, 0.95, 0.78))
	# Brake lamp, trailing (left) edge: bright only while braking.
	var brake: Color = _c("coral_300")
	if braking:
		brake = _c("coral_100")
		draw_circle(Vector2(x + w * 0.02, y + h * 0.07), maxf(4.0, h * 0.20),
			Color(1, 0.45, 0.35, 0.45))
	draw_rect(Rect2(x, y, w * 0.035, h * 0.14), brake)

# ------------------------------------------------------------------ vehicles

func _draw_bus(sz: Vector2) -> void:
	var w: float = sz.x * 0.86
	var h: float = sz.y * 0.62
	var x: float = (sz.x - w) * 0.5
	# No braking lean. The body, its shadow and both wheels are all placed from
	# this one `y`, so the vehicle stays in one piece; leaning only this art while
	# the cabin and rider live in the drawer is what used to tear it apart.
	var y: float = (sz.y - h) * 0.62
	var body: Color = _c("orange_400")
	var shade: Color = _c("orange_600")

	_contact_shadow(sz.x * 0.5, y + h + 2.0, w * 0.96)
	if wheels_only:
		# Motion lines and lamps stay live (they are the only body elements
		# that change with state); everything else is in the baked texture.
		# The lines sit entirely behind the trailing edge, so drawing them
		# over the baked body matches the full draw, where the skirt covers
		# none of them.
		if moving:
			_motion_lines(x, y, w, h)
		_lights(x, y + h * 0.66, w, h)
		var wr0: float = h * 0.24
		_wheel(Vector2(x + w * 0.24, y + h * 1.00), wr0, _wheel_angle)
		_wheel(Vector2(x + w * 0.76, y + h * 1.00), wr0, _wheel_angle)
		return
	if moving:
		_motion_lines(x, y, w, h)

	# Lower skirt, slightly darker, gives the body volume.
	draw_rect(Rect2(x, y + h * 0.62, w, h * 0.38), shade)
	# Main body with rounded corners.
	_rounded(Rect2(x, y, w, h), h * 0.18, body)
	# Roof band
	draw_rect(Rect2(x + w * 0.03, y + h * 0.06, w * 0.94, h * 0.16), shade)
	# Cabin glass strip with a diagonal highlight.
	var gy := y + h * 0.26
	var gh := h * 0.30
	_rounded(Rect2(x + w * 0.07, gy, w * 0.86, gh), gh * 0.30, _c("blue_100"))
	for i in 5:
		# Window mullions
		var wx := x + w * 0.07 + w * 0.86 * (float(i) + 0.5) / 5.0
		draw_line(Vector2(wx, gy + gh * 0.12), Vector2(wx, gy + gh * 0.88),
			_c("blue_500"), maxf(1.5, h * 0.030), true)
	# Glass sheen
	draw_line(Vector2(x + w * 0.12, gy + gh * 0.22),
		Vector2(x + w * 0.55, gy + gh * 0.14),
		Color(1, 1, 1, 0.45), maxf(2.0, h * 0.045), true)
	# Windscreen highlight
	draw_line(Vector2(x + w * 0.10, y + h * 0.20), Vector2(x + w * 0.24, y + h * 0.20),
		Color(1, 1, 1, 0.35), maxf(2.0, h * 0.04), true)
	# Destination strip
	draw_rect(Rect2(x + w * 0.10, y + h * 0.12, w * 0.34, h * 0.075),
		_c("navy_900"))
	draw_string(ThemeFactory.font(&"black"),
		Vector2(x + w * 0.125, y + h * 0.12 + h * 0.062), "1",
		HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(h * 0.062)),
		Color("FFD166"))
	# Cab divider at the front (right) end of the glazing: the driver's cab is
	# one pane, the saloon is five - this is what makes the front unambiguous.
	var gy0: float = gy
	var cab_x: float = x + w * 0.815
	draw_line(Vector2(cab_x, gy0 + gh * 0.08), Vector2(cab_x, gy0 + gh * 0.92),
		_c("blue_500"), maxf(2.0, h * 0.045), true)
	# Side mirror on the front-right corner.
	var mx: float = x + w * 0.925
	draw_line(Vector2(x + w * 0.985, y + h * 0.30),
		Vector2(mx, y + h * 0.205), _c("charcoal_700"),
		maxf(1.5, h * 0.030), true)
	draw_rect(Rect2(mx - w * 0.016, y + h * 0.155, w * 0.030, h * 0.060),
		_c("charcoal_600"))
	# Side trim and panel seams. A bus is a long box; without these it reads
	# as a coloured rectangle with windows. All are presentation only.
	draw_line(Vector2(x + w * 0.02, y + h * 0.72),
		Vector2(x + w * 0.98, y + h * 0.72), Color(1, 1, 1, 0.20),
		maxf(1.0, h * 0.018), true)
	draw_line(Vector2(x + w * 0.86, y + h * 0.43),
		Vector2(x + w * 0.86, y + h * 0.92), Color(0, 0, 0, 0.16),
		maxf(1.0, h * 0.022), true)
	draw_line(Vector2(x + w * 0.105, y + h * 0.43),
		Vector2(x + w * 0.105, y + h * 0.92), Color(0, 0, 0, 0.12),
		maxf(1.0, h * 0.018), true)
	# Wheel arches: a darker recess behind each tyre. It is what makes the
	# wheels look fitted into the body instead of stuck onto it.
	var arch_r: float = h * 0.30
	for frac in [0.24, 0.76]:
		var ax_frac: float = float(frac)
		draw_set_transform(Vector2(x + w * ax_frac, y + h * 0.99), 0.0,
			Vector2(1.0, 0.62))
		draw_circle(Vector2.ZERO, arch_r, Color(0, 0, 0, 0.18))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Roof equipment: a low vent box, kept inside the roof band.
	_rounded(Rect2(x + w * 0.42, y + h * 0.028, w * 0.14, h * 0.070),
		h * 0.018, Color(1, 1, 1, 0.16))
	# Lights
	_lights(x, y + h * 0.66, w, h)
	# Bumper
	draw_rect(Rect2(x, y + h * 0.93, w, h * 0.07), _c("charcoal_600"))
	# Wheels
	if not omit_wheels:
		var wr: float = h * 0.24
		_wheel(Vector2(x + w * 0.24, y + h * 1.00), wr, _wheel_angle)
		_wheel(Vector2(x + w * 0.76, y + h * 1.00), wr, _wheel_angle)

func _draw_car(sz: Vector2) -> void:
	var w: float = sz.x * 0.80
	var h: float = sz.y * 0.44
	var x: float = (sz.x - w) * 0.5
	var y: float = (sz.y - h) * 0.60
	_contact_shadow(sz.x * 0.5, y + h + 2.0, w * 0.92)
	if moving:
		_motion_lines(x, y, w, h)

	# Cabin first so the body overlaps its base.
	_rounded(Rect2(x + w * 0.22, y - h * 0.42, w * 0.56, h * 0.55),
		h * 0.28, _c("coral_600"))
	_rounded(Rect2(x + w * 0.26, y - h * 0.34, w * 0.48, h * 0.36),
		h * 0.20, _c("blue_100"))
	draw_line(Vector2(x + w * 0.50, y - h * 0.32), Vector2(x + w * 0.50, y - h * 0.02),
		_c("coral_700"), maxf(1.5, h * 0.05), true)
	draw_line(Vector2(x + w * 0.28, y - h * 0.28), Vector2(x + w * 0.46, y - h * 0.36),
		Color(1, 1, 1, 0.5), maxf(2.0, h * 0.06), true)

	# Body
	_rounded(Rect2(x, y, w, h), h * 0.30, _c("coral_500"))
	draw_rect(Rect2(x + w * 0.02, y + h * 0.62, w * 0.96, h * 0.30),
		_c("coral_700"))
	# Highlight along the shoulder line.
	draw_line(Vector2(x + w * 0.06, y + h * 0.20), Vector2(x + w * 0.94, y + h * 0.16),
		Color(1, 1, 1, 0.34), maxf(2.0, h * 0.07), true)
	_lights(x, y + h * 0.30, w, h)
	draw_rect(Rect2(x, y + h * 0.90, w * 0.99, h * 0.10), _c("charcoal_700"))
	if not omit_wheels:
		var wr: float = h * 0.26
		_wheel(Vector2(x + w * 0.26, y + h * 0.99), wr, _wheel_angle)
		_wheel(Vector2(x + w * 0.76, y + h * 0.99), wr, _wheel_angle)

func _draw_cart(sz: Vector2) -> void:
	var w: float = sz.x * 0.52
	var h: float = sz.y * 0.40
	var x: float = (sz.x - w) * 0.5
	var y: float = (sz.y - h) * 0.56
	_contact_shadow(sz.x * 0.5, y + h + 2.0, w * 1.05)
	if moving:
		_motion_lines(x, y, w, h)

	# Bed
	_rounded(Rect2(x, y, w, h), 6.0, _c("navy_600"))
	draw_rect(Rect2(x + 3.0, y + h * 0.30, w - 6.0, h * 0.24),
		_c("navy_500"))
	# Payload block so it reads as a loaded cart.
	_rounded(Rect2(x + w * 0.12, y - h * 0.34, w * 0.30, h * 0.36),
		4.0, _c("orange_400"))
	draw_line(Vector2(x + w * 0.15, y - h * 0.26), Vector2(x + w * 0.39, y - h * 0.26),
		Color(1, 1, 1, 0.35), maxf(2.0, h * 0.06), true)
	# Handle
	draw_line(Vector2(x + w, y + h * 0.10), Vector2(x + w * 1.16, y - h * 0.10),
		_c("blue_400"), maxf(2.5, h * 0.10), true)
	_lights(x, y + h * 0.52, w, h)
	if not omit_wheels:
		var wr: float = h * 0.30
		_wheel(Vector2(x + w * 0.24, y + h * 0.98), wr, _wheel_angle)
		_wheel(Vector2(x + w * 0.78, y + h * 0.98), wr, _wheel_angle)

func _draw_rocket(sz: Vector2) -> void:
	var cx: float = sz.x * 0.5
	var h: float = sz.y * 0.62
	var w: float = sz.x * 0.26
	var y: float = (sz.y - h) * 0.42
	_contact_shadow(cx, y + h + 2.0, w * 1.5)
	if moving:
		_motion_lines(cx - w * 0.4, y, w * 1.4, h)

	# Body
	draw_circle(Vector2(cx, y + h * 0.30), w * 0.5, _c("blue_600"))
	draw_rect(Rect2(cx - w * 0.5, y + h * 0.30, w, h * 0.62), _c("blue_600"))
	draw_rect(Rect2(cx - w * 0.5, y + h * 0.66, w * 0.32, h * 0.26),
		_c("blue_700"))
	# Nose cone
	draw_colored_polygon(PackedVector2Array([
		Vector2(cx - w * 0.5, y + h * 0.30),
		Vector2(cx, y),
		Vector2(cx + w * 0.5, y + h * 0.30),
	]), _c("coral_500"))
	# Porthole
	draw_circle(Vector2(cx, y + h * 0.42), w * 0.22, _c("blue_100"))
	draw_circle(Vector2(cx, y + h * 0.42), w * 0.12, _c("blue_300"))
	# Fins
	draw_colored_polygon(PackedVector2Array([
		Vector2(cx - w * 0.5, y + h * 0.72),
		Vector2(cx - w * 0.92, y + h * 0.96),
		Vector2(cx - w * 0.5, y + h * 0.96),
	]), _c("coral_600"))
	draw_colored_polygon(PackedVector2Array([
		Vector2(cx + w * 0.5, y + h * 0.72),
		Vector2(cx + w * 0.92, y + h * 0.96),
		Vector2(cx + w * 0.5, y + h * 0.96),
	]), _c("coral_600"))
	# Exhaust
	var flame: float = h * (0.34 if moving else 0.16)
	var flick: float = 1.0 + sin(_t * 18.0) * 0.16
	draw_colored_polygon(PackedVector2Array([
		Vector2(cx - w * 0.30, y + h * 0.92),
		Vector2(cx, y + h * 0.92 + flame * flick),
		Vector2(cx + w * 0.30, y + h * 0.92),
	]), _c("orange_400"))
	draw_colored_polygon(PackedVector2Array([
		Vector2(cx - w * 0.16, y + h * 0.92),
		Vector2(cx, y + h * 0.92 + flame * 0.62 * flick),
		Vector2(cx + w * 0.16, y + h * 0.92),
	]), _c("orange_200"))

## Rounded rectangle, used for every body panel so silhouettes read as
## vehicles rather than plain rectangles.
func _rounded(r: Rect2, radius: float, col: Color) -> void:
	var rr: float = minf(radius, minf(r.size.x, r.size.y) * 0.5)
	if rr <= 0.5:
		draw_rect(r, col)
		return
	var pts := PackedVector2Array()
	var corners := [
		[Vector2(r.position.x + rr, r.position.y + rr), PI, PI * 1.5],
		[Vector2(r.end.x - rr, r.position.y + rr), PI * 1.5, TAU],
		[Vector2(r.end.x - rr, r.end.y - rr), 0.0, PI * 0.5],
		[Vector2(r.position.x + rr, r.end.y - rr), PI * 0.5, PI],
	]
	for c in corners:
		var centre: Vector2 = c[0]
		var from: float = c[1]
		var to: float = c[2]
		for i in 7:
			var a: float = lerpf(from, to, float(i) / 6.0)
			pts.append(centre + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(pts, col)
