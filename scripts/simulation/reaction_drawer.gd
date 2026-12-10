extends Control

## Third Law stage: TWO CARTS and the SPRING between them.
##
## =========================================================================
## WHAT THIS SHOWS
## =========================================================================
##
##   ACTION   spring pushes Cart A  ->  arrow drawn ON CART A, pointing left
##   REACTION spring pushes Cart B  ->  arrow drawn ON CART B, pointing right
##
## Same magnitude, opposite direction, DIFFERENT objects. That last part is the
## entire lesson, and it is why the two arrows are not drawn on one body or at
## one height: a learner who sees a matched pair of arrows on a single object
## learns that they cancel, which is the misconception this screen exists to
## kill. So the arrows sit ON the two carts, at each cart's own mid-height, and
## they scale to the force the solver was actually given.
##
## Nothing here animates on a timer. The coil is drawn at the real gap between
## the two bodies, the arrows are as long as the force in use, and both vanish
## the moment the spring goes slack.
##
## =========================================================================
## COLOURS ARE THE REFERENCE'S
## =========================================================================
##
## The reference renders Cart A blue `#2a6fd6` with a `#123f80` border and Cart
## B red `#c9383f` with a `#7f1218` border, so A/B are distinguishable at a
## glance and by colour alone rather than by position alone. They are kept
## exactly, because a learner who has just been told "the lighter cart" should
## not then have to work out which of two similar grey rectangles that was.
##
## =========================================================================
## ONE VISUAL LANGUAGE
##
## The ground is `LabScenery`, the same sky, skyline, verge and asphalt as the
## First Law stage, and every metre-to-pixel conversion comes from `LabUnits`.
## This drawer draws NO physics: every position below was measured off a body.

# --- simulation inputs, written by sim_third.gd -----------------------------

## Cart A's origin along x, in stage pixels.
var cart_a_x_px: float = 0.0:
	set(v):
		cart_a_x_px = v
		queue_redraw()
## Cart B's origin along x, in stage pixels.
var cart_b_x_px: float = 0.0:
	set(v):
		cart_b_x_px = v
		queue_redraw()
## Cart A's footprint and ride height, metres.
var cart_w_m: float = 3.00:
	set(v):
		cart_w_m = v
		queue_redraw()
var cart_h_m: float = 1.15:
	set(v):
		cart_h_m = v
		queue_redraw()
var wheel_radius_m: float = 0.45:
	set(v):
		wheel_radius_m = v
		queue_redraw()
## Where the wheels touch the road, in this control's pixels.
var road_y_px: float = 0.0:
	set(v):
		road_y_px = v
		queue_redraw()
## Force the spring is putting on Cart A, N, signed. Drawn as an arrow ON Cart A.
var force_a_n: float = 0.0:
	set(v):
		force_a_n = v
		queue_redraw()
## Force the spring is putting on Cart B, N, signed. Drawn as an arrow ON Cart B.
var force_b_n: float = 0.0:
	set(v):
		force_b_n = v
		queue_redraw()
## Wheel rotation for each cart, radians.
var roll_a: float = 0.0
var roll_b: float = 0.0
## Mass printed on each tray, kg.
var mass_a_kg: float = 2.0:
	set(v):
		mass_a_kg = v
		queue_redraw()
var mass_b_kg: float = 4.0:
	set(v):
		mass_b_kg = v
		queue_redraw()
## Rest gap of the spring, metres. Drawn as the coil's stretched length.
var rest_gap_m: float = 1.40
## True between the moment RELEASE is pressed and the spring going slack.
var released: bool = false:
	set(v):
		released = v
		queue_redraw()
## Pixels per metre, pushed from `LabUnits` so nothing here hardcodes a scale.
var px_per_m: float = 26.0:
	set(v):
		px_per_m = v
		queue_redraw()
## The shared follow camera's position, metres, and its world scale. Pushed by
## the lab every tick; this node never derives them.
var cam_x_m: float = 0.0:
	set(v):
		cam_x_m = v
		queue_redraw()
var zoom: float = 1.0:
	set(v):
		zoom = v
		queue_redraw()

# --- reference palette ------------------------------------------------------
## Height of the grass verge as a fraction of the stage, matching `force_drawer`.
const VERGE_H_FRAC := 0.030
const CART_A_FILL := Color("#2a6fd6")
const CART_A_EDGE := Color("#123f80")
const CART_B_FILL := Color("#c9383f")
const CART_B_EDGE := Color("#7f1218")
const COIL_COL := Color("#333333")
const ARROW_A := Color("#123f80")
const ARROW_B := Color("#7f1218")

## Spring force of 20 N - the slider's maximum - is a full-length arrow. Anything
## beyond that is clamped rather than allowed to run off the edge of the stage.
const FORCE_FULL_SCALE_N := 20.0
## An arrow shorter than this is not drawn at all: at the moment RELEASE happens
## the force is genuinely zero, and a stub arrow would claim a push that is not
## being delivered.
const MIN_DRAWABLE_N := 0.25

## Legibility floor for the drawn carts, px. Twenty-six pixels per metre makes
## a two-kilogram cart about 28 px long; at 800x480 its mass caption was wider
## than the cart and printed across its neighbour's. The floor is presentation
## only - the bodies, the spring and the force arrows keep their real values.
const CART_MIN_W_PX := 54.0
const CART_MIN_H_PX := 24.0
const WHEEL_MIN_R_PX := 6.0

## World scale after the camera's zoom.
func _view_ppm() -> float:
	return px_per_m * zoom

## Convert a cart's position from stage pixels (world-anchored, as pushed by
## the lab) into camera pixels. The lab hands over raw 26 px/m positions, so
## this divides by the base scale and multiplies by the zoomed one.
func _sx_px(x_px: float) -> float:
	return (x_px / maxf(px_per_m, 0.001) - cam_x_m) * _view_ppm()

## The camera's position in zoomed pixels, for the parallax layers.
func _cam_px() -> float:
	return cam_x_m * _view_ppm()

func _draw() -> void:
	if px_per_m <= 0.0:
		return
	# Same backdrop calls as `force_drawer.gd`, and the same verge fraction.
	# The parallax scrolls with the shared follow camera.
	var ppm: float = _view_ppm()
	var cam_px: float = _cam_px()
	LabScenery.draw_sky(self, size, road_y_px, cam_px, ppm)
	LabScenery.draw_skyline(self, size, road_y_px, cam_px, ppm)
	LabScenery.draw_trees(self, size, road_y_px, cam_px)
	LabScenery.draw_verge(self, size, road_y_px, VERGE_H_FRAC)
	LabScenery.draw_road(self, size, road_y_px, cam_px, ppm)
	LabScenery.draw_distance_ticks(self, size, road_y_px, ppm,
		size.x / maxf(ppm, 0.001) + cam_x_m, cam_x_m)
	LabScenery.draw_stage_vignette(self, size)

	var ax: float = _sx_px(cart_a_x_px)
	var bx: float = _sx_px(cart_b_x_px)
	var w_px: float = maxf(cart_w_m * ppm, CART_MIN_W_PX)
	var h_px: float = maxf(cart_h_m * ppm, CART_MIN_H_PX)
	var r_px: float = maxf(wheel_radius_m * ppm, WHEEL_MIN_R_PX)

	_draw_cart(ax, "A", mass_a_kg, roll_a, w_px, h_px, r_px,
		CART_A_FILL, CART_A_EDGE)
	_draw_cart(bx, "B", mass_b_kg, roll_b, w_px, h_px, r_px,
		CART_B_FILL, CART_B_EDGE)

	_draw_spring(ax + w_px * 0.5, bx - w_px * 0.5, r_px, h_px)

	# The force arrows are drawn LAST so they sit above both carts and the coil.
	# Arrow on A points away from B (-x); arrow on B points away from A (+x).
	if absf(force_a_n) >= MIN_DRAWABLE_N:
		_draw_arrow(ax, force_a_n, w_px, h_px, ARROW_A)
	if absf(force_b_n) >= MIN_DRAWABLE_N:
		_draw_arrow(bx, force_b_n, w_px, h_px, ARROW_B)

## One cart: two wheels, a tray, and its mass printed on it.
##
## `centre_x` is the cart's ORIGIN, which is on its axle line, so the wheels
## straddle it and the tray sits above them. The mass is printed on the tray
## because a learner is going to be asked to predict which cart goes faster from
## these two numbers, and reading them off a slider they can no longer see is a
## worse version of the same information.
func _draw_cart(centre_x: float, tag: String, mass_kg: float, roll: float,
		w_px: float, h_px: float, r_px: float, fill: Color, edge: Color) -> void:
	var axle_y: float = road_y_px - r_px
	var tray_top: float = axle_y - r_px - h_px
	# Contact shadow, elliptical, so the cart sits ON the road.
	draw_set_transform(Vector2(centre_x, road_y_px + 2.0), 0.0, Vector2(1.0, 0.18))
	draw_circle(Vector2.ZERO, w_px * 0.55, Color(0, 0, 0, 0.26))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	var tray := Rect2(centre_x - w_px * 0.5, tray_top, w_px, h_px)
	# Tray body with rounded ends (polygon), a lit top band and a dark skirt,
	# so the cart reads as a solid object with volume, not a flat cut-out.
	_rounded_poly(Rect2(tray.position, tray.size), h_px * 0.32, fill)
	draw_rect(Rect2(tray.position.x + w_px * 0.06, tray.position.y + h_px * 0.10,
		w_px * 0.88, h_px * 0.16), fill.lightened(0.22))
	draw_rect(Rect2(tray.position.x + w_px * 0.06, tray.end.y - h_px * 0.22,
		w_px * 0.88, h_px * 0.22), edge.darkened(0.10))
	draw_rect(tray, edge, false, maxf(1.5, _view_ppm() * 0.025))

	# A pair of side rails along the tray's top edge, like the reference's
	# push carts.
	var rail_y: float = tray.position.y + h_px * 0.04
	draw_line(Vector2(tray.position.x + w_px * 0.10, rail_y),
		Vector2(tray.end.x - w_px * 0.10, rail_y), edge,
		maxf(1.5, _view_ppm() * 0.030), true)

	# Wheels, turned by the roll the body's own velocity produced. Tyre, rim,
	# four spokes and a hub - the same construction as every other vehicle in
	# the app.
	var base: float = fposmod(roll, TAU)
	for s in [-1.0, 1.0]:
		var wx: float = centre_x + s * w_px * 0.30
		draw_circle(Vector2(wx, axle_y), r_px * 0.92, _c_dark(edge))
		draw_circle(Vector2(wx, axle_y), r_px * 0.60, ThemeFactory.COLORS["blue_200"])
		for i in 4:
			var a: float = base + TAU * float(i) / 4.0
			var d := Vector2(cos(a), sin(a))
			draw_line(Vector2(wx, axle_y) - d * r_px * 0.48,
				Vector2(wx, axle_y) + d * r_px * 0.48, edge,
				maxf(1.5, _view_ppm() * 0.022), true)
		draw_circle(Vector2(wx, axle_y), r_px * 0.20, edge)

	# Identity on the tray, in two lines: the letter large, the mass small.
	# One line ("A 2kg") was wider than the tray at phone size and spilled onto
	# the road beside the cart, which is the label collision the visual audit
	# recorded. Two lines fit the clamped tray and keep both facts readable.
	var tag_font: int = maxi(9, int(h_px * 0.40))
	var mass_font: int = maxi(7, int(h_px * 0.26))
	draw_string(ThemeFactory.font(&"black"),
		Vector2(centre_x - w_px * 0.5, tray_top + h_px * 0.46),
		tag, HORIZONTAL_ALIGNMENT_CENTER, w_px, tag_font, Color("#ffffff"))
	draw_string(ThemeDB.fallback_font,
		Vector2(centre_x - w_px * 0.5, tray_top + h_px * 0.88),
		"%d kg" % int(round(mass_kg)), HORIZONTAL_ALIGNMENT_CENTER, w_px,
		mass_font, Color(1, 1, 1, 0.88))

## The coil, drawn across the REAL gap between the two carts.
##
## Drawn from the two bodies' own positions, so it stretches and relaxes with
## them. When the carts are further apart than the reference's coil it is
## omitted rather than stretched into a straight line: the reference only draws
## the coil while the two bodies are near enough to be touching it, and a coil
## spanning a 9 m gap would be a lie about what is connected to what.
func _draw_spring(x0: float, x1: float, r_px: float, h_px: float) -> void:
	var ppm: float = _view_ppm()
	var span: float = x1 - x0
	if span <= ppm * 0.05 or span > ppm * 6.0:
		return
	# The coil runs along the carts' CHASSIS centre line, not just above the
	# wheels, so it visibly joins tray to tray. Put any lower and it disappears
	# into the gap under the chassis; higher and it reads as a wire over the carts
	# rather than something joining them.
	var mid_y: float = road_y_px - r_px - h_px * 0.5
	var amp: float = maxf(2.0, minf(r_px * 0.55, span * 0.28))
	# Coils, and a little straight lead-in at each end so the coil appears
	# attached to both carts rather than floating between them.
	var coils: int = 8
	var pts := PackedVector2Array()
	pts.append(Vector2(x0, mid_y))
	var usable: float = span
	for k in range(coils + 1):
		var f: float = float(k) / float(coils)
		var x: float = x0 + usable * f
		# Flat at both ends, alternating peak and trough in between.
		var y: float = mid_y
		if k > 0 and k < coils:
			y = mid_y + (amp if k % 2 == 1 else -amp)
		pts.append(Vector2(x, y))
	pts.append(Vector2(x1, mid_y))
	var coil_thick: float = maxf(1.5, _view_ppm() * 0.045)
	draw_polyline(pts, COIL_COL, coil_thick, true)

## One force arrow, drawn ON the cart that feels it.
##
## `f_n` is signed and the sign decides the direction, so the arrow direction is
## whatever the solver was told rather than a decision made here.
##
## ## Drawn ABOVE the chassis, not across it
##
## The first version laid the arrow along the chassis centre line, which is the
## textbook diagram and a bad picture: a 20 px navy arrow on a blue cart, at the
## same height as the mass label, is invisible at the size this stage actually
## renders at. A screenshot of the finished lab showed the numbers correctly and
## no arrows at all, which is the worst possible outcome - the read-out claiming a
## force the picture refuses to show.
##
## So the arrows ride above the carts, where they are against the sky and legible,
## with a white casing so they survive any backdrop. They still start on their own
## cart and still point the way that cart is actually being pushed, which is the
## part the lesson depends on.
func _draw_arrow(centre_x: float, f_n: float, w_px: float, h_px: float,
		colour: Color) -> void:
	var mag: float = absf(f_n)
	var dir: float = signf(f_n)
	if is_zero_approx(dir):
		return
	var length: float = (mag / FORCE_FULL_SCALE_N) * w_px * 1.5
	if length < _view_ppm() * 0.25:
		return
	var r_px: float = wheel_radius_m * _view_ppm()
	# Just clear of the tray, on the far side from the wheels.
	var y: float = road_y_px - (r_px * 2.0 + h_px) - _view_ppm() * 0.30
	var thick: float = maxf(4.0, _view_ppm() * 0.13)
	var barb: float = thick * 2.4
	# The shaft starts on the cart's own edge and reaches outward, so the arrow is
	# visibly attached to the body that feels it.
	var tail := Vector2(centre_x + dir * w_px * 0.42, y)
	var head := tail + Vector2(dir * length, 0.0)
	# White casing first, then the arrow, so it reads over the road, the verge and
	# the sky alike.
	draw_line(tail, head, Color(1, 1, 1, 0.85), thick + 3.0)
	draw_line(tail, head, colour, thick)
	draw_line(head, head + Vector2(-dir * barb, -barb), Color(1, 1, 1, 0.85),
		thick + 3.0)
	draw_line(head, head + Vector2(-dir * barb, barb), Color(1, 1, 1, 0.85),
		thick + 3.0)
	draw_line(head, head + Vector2(-dir * barb, -barb), colour, thick)
	draw_line(head, head + Vector2(-dir * barb, barb), colour, thick)

## Rounded-rectangle polygon, the same tessellation the shared vehicle renderer
## uses so every rounded corner in the app matches.
func _rounded_poly(r: Rect2, radius: float, col: Color) -> void:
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

## The tyre colour: the edge darkened, so a blue cart carries a navy tyre and
## a red cart a maroon one.
func _c_dark(col: Color) -> Color:
	return col.darkened(0.30)