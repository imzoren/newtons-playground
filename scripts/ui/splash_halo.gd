class_name SplashHalo
extends Control

## The circular glow and the golden orbits around Newton.
##
## =========================================================================
## WHAT IT IS
## =========================================================================
##
## A luminous gold medallion ring that sits just outside the pale disc baked
## into the mascot art, a soft atmospheric bloom beyond it, a cyan inner rim,
## a sparse dashed outer halo, two tilted golden orbits and a handful of orbit
## motes. Together they read as the reference's "large circular glowing halo"
## and "golden orbit effects" without a shader: everything is lines and
## circles on an additive canvas item, which the Compatibility renderer
## handles cheaply.
##
## The whole control is behind Newton. The orbit progress is a property, so
## the intro can draw the rings on during the character entrance by tweening
## `progress` from 0 to 1.
##
## Motion is an ambient loop and therefore gated by `Quality.should_animate`:
## at LOW the composition is fully drawn and holds still.

const GOLD := Color("FFC247")
const CREAM := Color("FFF9E9")
const CYAN := Color("75DDF5")

## Centre of the medallion, in this control's coordinates. Set by the splash.
var center: Vector2 = Vector2.ZERO:
	set(value):
		center = value
		queue_redraw()

## Radius of the solid inner ring pair. Set by the splash from mascot height.
var radius: float = 200.0:
	set(value):
		radius = value
		queue_redraw()

## 0 = no orbits, 1 = fully drawn. Tweened during the entrance.
var progress: float = 0.0:
	set(value):
		progress = value
		queue_redraw()

var _t: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = mat
	resized.connect(queue_redraw)
	set_process(true)


func _process(delta: float) -> void:
	if not Quality.should_animate(self):
		return
	_t += delta
	if progress > 0.0:
		queue_redraw()


func _draw() -> void:
	if radius < 8.0:
		return
	var animating: bool = Quality.should_animate(self)
	var pulse: float = 0.5
	if animating:
		pulse = 0.5 + 0.5 * sin(_t * 0.85)
	var r: float = radius

	# Outer bloom: gold at the ring, fading to nothing. Additive, so it is
	# light rather than a flat translucent disc.
	for i in range(18, 0, -1):
		var f: float = float(i) / 18.0
		draw_circle(center, r * (1.02 + f * 0.62),
			Color(1.0, 0.76, 0.28, 0.007 + 0.006 * (1.0 - f) + 0.004 * pulse))

	# Cyan atmosphere, a touch wider and much fainter, so the gold reads warm
	# against the cool night.
	for i in range(10, 0, -1):
		var f: float = float(i) / 10.0
		draw_circle(center, r * (1.18 + f * 0.55),
			Color(0.46, 0.87, 0.96, 0.0035 * (1.0 - f)))

	# The medallion rim: a bright gold ring with a cream inner edge.
	draw_arc(center, r * 1.035, 0.0, TAU, 96,
		Color(1.0, 0.76, 0.28, 0.74 + 0.10 * pulse),
		maxf(1.6, r * 0.014), true)
	draw_arc(center, r * 1.005, 0.0, TAU, 96, Color(CREAM, 0.34),
		maxf(1.0, r * 0.005), true)
	draw_arc(center, r * 0.975, 0.0, TAU, 96, Color(CYAN, 0.20),
		maxf(1.0, r * 0.004), true)

	# Sparse dashed halo, slowly rotating.
	var dash: int = 40
	var spin: float = _t * 0.045 if animating else 0.0
	for i in dash:
		var a0: float = spin + TAU * float(i) / float(dash)
		draw_arc(center, r * 1.14, a0, a0 + TAU / float(dash) * 0.42, 4,
			Color(1.0, 0.84, 0.44, 0.20 + 0.14 * pulse),
			maxf(0.8, r * 0.004), true)

	if progress <= 0.001:
		return

	# Two golden orbits, tilted in opposite directions. Each is an ellipse
	# sampled as a polyline, drawn only as far as `progress`.
	var spin_a: float = _t * 0.16 if animating else 0.0
	var spin_b: float = -_t * 0.11 if animating else 0.0
	_orbit(r * 1.38, r * 0.44, -0.28, progress, Color(1.0, 0.80, 0.34, 0.58),
		maxf(1.2, r * 0.007))
	_orbit(r * 1.20, r * 0.36, 0.42, progress * 0.92,
		Color(1.0, 0.86, 0.50, 0.40), maxf(1.0, r * 0.005))

	# Orbit motes: gold on the outer path, cyan on the inner one. They sit on
	# the drawn arc so they never appear before the orbit reaches them.
	var outer := _orbit_point(r * 1.38, r * 0.44, -0.28,
		-PI * 0.5 + spin_a + progress * 0.55)
	var inner := _orbit_point(r * 1.20, r * 0.36, 0.42,
		PI * 0.5 + spin_b - progress * 0.42)
	_mote(outer, maxf(1.8, r * 0.026), GOLD, pulse)
	_mote(inner, maxf(1.4, r * 0.020), CYAN, 1.0 - pulse)
	# A third, smaller mote on the outer orbit opposite the first.
	var outer_b := _orbit_point(r * 1.38, r * 0.44, -0.28,
		-PI * 0.5 + spin_a + progress * 0.55 + PI)
	_mote(outer_b, maxf(1.2, r * 0.016), Color("FFF3C4"), 0.6 + 0.4 * pulse)

	# Four fixed sparkles on the rim, brightest just after the ring draws.
	for i in 4:
		var a: float = TAU * float(i) / 4.0 + 0.35
		var pos: Vector2 = center + Vector2(cos(a), sin(a)) * r * 1.035
		draw_circle(pos, maxf(1.0, r * 0.010),
			Color(CREAM, 0.45 * progress + 0.15 * pulse))


func _orbit(rx: float, ry: float, rot: float, amount: float, tint: Color,
		width: float) -> void:
	var steps: int = maxi(20, int(72.0 * amount))
	var pts := PackedVector2Array()
	var start: float = -PI * 0.5
	for i in steps + 1:
		var a: float = start + TAU * amount * float(i) / float(steps)
		pts.append(center + Vector2(cos(a) * rx, sin(a) * ry).rotated(rot))
	if pts.size() > 1:
		draw_polyline(pts, tint, width, true)


func _orbit_point(rx: float, ry: float, rot: float, angle: float) -> Vector2:
	return center + Vector2(cos(angle) * rx, sin(angle) * ry).rotated(rot)


func _mote(pos: Vector2, r: float, tint: Color, pulse: float) -> void:
	draw_circle(pos, r * 3.4, Color(tint, 0.10 + 0.06 * pulse))
	draw_circle(pos, r, Color(tint, 0.88))
	draw_circle(pos, maxf(0.8, r * 0.42), Color(CREAM, 0.90))
