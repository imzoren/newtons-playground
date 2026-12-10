extends Control
class_name ScenarioDrawer

## The 2D scene for the sessions 6, 7 and 8 Third Law laboratories.
##
## =========================================================================
## WHY THIS IS A DRAWER AND NOT A SCENE
## =========================================================================
##
## The source asks for "an Interactive 3D Simulation", "realistic 3D scenes"
## and "a real-time 3D rendering" in sessions 6, 7 and 8. Those sessions now
## render a literal 3D scene graph (`third_law_scene_3d.gd`) inside a
## SubViewport, so this drawer is used in OVERLAY mode there: it paints only
## the place caption and leaves the objects, ground and force arrows to the 3D
## scene. The full 2D painting below is retained because it is still the
## tested fallback for a host that has no 3D stage.
##
## When `overlay_only` is false the depth here is PAINTED: a gradient sky, two
## layers of distant hills, a ground plane drawn as a trapezoid so the road
## recedes, a soft elliptical shadow and objects with a lighter top face. The
## physics is always real and comes from the 2D solver.
##
## The drawer is ONE WAY: the lab hands it metres and newtons, it paints
## pixels. It never decides anything the lab then has to agree with.

## Which scenario is being drawn: "cart", "banca", "log", "surf", "trap",
## "frond", "truck", "sand", "zipline", "habal".
var art: String = "cart"
## Where the two objects live: "ground", "water", "air" or "cable".
##
## This decides whether the objects REST ON A SURFACE, and therefore whether a
## normal force acts on them. A boat on the water is held up by buoyancy, not
## by a contact normal force, so the free-body card for that scenario must not
## draw one - a force that does not act on the object is worse than no card.
var medium: String = "ground"
## Where the ground line is, in this drawer's pixels.
var ground_y_px: float = 0.0
## Object A's centre, in pixels.
var pos_a_px: Vector2 = Vector2.ZERO
## Object B's centre, in pixels.
var pos_b_px: Vector2 = Vector2.ZERO
## Object A's mass, kg - printed on the object.
var mass_a_kg: float = 0.0
## Object B's mass, kg.
var mass_b_kg: float = 0.0
## The force on A, N, signed (negative means leftward).
var force_a_n: float = 0.0
## The force on B, N, signed.
var force_b_n: float = 0.0
## What object A is called.
var label_a: String = "A"
## What object B is called.
var label_b: String = "B"
## True while the interaction is running.
var running: bool = false
## The name of the place, printed in the corner.
var place: String = ""
## When true, the host is rendering a real 3D scene and this drawer must not
## paint a competing 2D world on top of it. Only non-physical captions remain.
var overlay_only: bool = false

const C_ACTION := Color("E8964F")
const C_REACTION := Color("1D4F91")
const C_INK := Color("14302A")
const C_SKY_TOP := Color("7FC4EC")
const C_SKY_LOW := Color("DCEFF8")
const C_HILL_FAR := Color("9FC0D4")
const C_HILL_NEAR := Color("6E9B78")
const C_GROUND_FAR := Color("B9A57E")
const C_GROUND_NEAR := Color("8E7A56")
const C_SHADOW := Color(0.0, 0.0, 0.0, 0.22)

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 0.0 or h <= 0.0:
		return
	if overlay_only:
		# The 3D scene owns the world. This layer contributes only the place
		# caption, drawn on a light plate so it stays readable over 3D sky.
		if not place.is_empty():
			draw_rect(Rect2(8.0, 6.0, 108.0, 20.0), Color(1, 1, 1, 0.72))
			draw_string(ThemeDB.fallback_font, Vector2(13, 21), place,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.16, 0.22))
		return
	var gy: float = ground_y_px if ground_y_px > 0.0 else h * 0.68
	_draw_sky(w, h, gy)
	_draw_hills(w, gy)
	# The support line for the two objects: the road, the water surface, the
	# sky, or the cable they hang from.
	var support_y: float = gy
	match medium:
		"water":
			_draw_water(w, gy)
			support_y = gy - 12.0
		"air":
			support_y = gy * 0.40
		"cable":
			support_y = gy * 0.26
			_draw_cable(w, support_y)
		_:
			_draw_ground(w, h, gy)
	_draw_props(w, gy, support_y)
	# The bodies live on the laboratory's road plane, so the drawing lifts
	# them to the medium they belong to.
	var lift: float = support_y - gy
	var a_pos := Vector2(pos_a_px.x, pos_a_px.y + lift)
	var b_pos := Vector2(pos_b_px.x, pos_b_px.y + lift)
	_draw_object(a_pos, support_y, 0, mass_a_kg, label_a)
	_draw_object(b_pos, support_y, 1, mass_b_kg, label_b)
	_draw_arrow(a_pos, support_y, force_a_n, C_ACTION, "F(A on B)")
	_draw_arrow(b_pos, support_y, force_b_n, C_REACTION, "F(B on A)")
	if not place.is_empty():
		draw_string(ThemeDB.fallback_font, Vector2(10, 20), place,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.1, 0.16, 0.22))

## The sky, as a vertical gradient. Godot's draw_rect has no gradient, so the
## band is drawn as a stack of strips - cheap, and it never shows a seam
## because each strip is one pixel taller than it needs to be.
func _draw_sky(w: float, h: float, gy: float) -> void:
	var bands: int = 24
	var band_h: float = gy / float(bands)
	for i in bands:
		var t: float = float(i) / float(bands - 1)
		var c: Color = C_SKY_TOP.lerp(C_SKY_LOW, t)
		draw_rect(Rect2(0.0, float(i) * band_h, w, band_h + 1.0), c)

## Two layers of hills. The far layer is paler and higher, which is what
## gives the scene its depth.
func _draw_hills(w: float, gy: float) -> void:
	_hill_band(w, gy, 0.42, C_HILL_FAR, 46.0, 0.9)
	_hill_band(w, gy, 0.30, C_HILL_NEAR, 34.0, 1.4)

func _hill_band(w: float, gy: float, height_frac: float, color: Color,
		amp: float, freq: float) -> void:
	var pts := PackedVector2Array()
	var steps: int = 40
	for i in range(steps + 1):
		var x: float = w * float(i) / float(steps)
		var t: float = float(i) / float(steps)
		var y: float = gy - gy * height_frac \
			- sin(t * freq * PI) * amp - sin(t * freq * 2.3 * PI) * amp * 0.35
		pts.append(Vector2(x, y))
	var poly := PackedVector2Array()
	poly.append(Vector2(0.0, gy))
	for p in pts:
		poly.append(p)
	poly.append(Vector2(w, gy))
	draw_colored_polygon(poly, color)

## The ground, drawn as a trapezoid so it recedes toward the horizon. The far
## edge is narrower, which is the cheapest honest cue that the plane has depth.
func _draw_ground(w: float, h: float, gy: float) -> void:
	var far_y: float = gy - maxf(6.0, (gy - 4.0) * 0.06)
	var inset: float = w * 0.10
	var poly := PackedVector2Array([
		Vector2(inset, far_y), Vector2(w - inset, far_y),
		Vector2(w + 20.0, h), Vector2(-20.0, h)])
	draw_colored_polygon(poly, C_GROUND_FAR)
	# A nearer band of ground, slightly darker, for a second depth plane.
	var mid_y: float = lerpf(far_y, h, 0.42)
	var mid := PackedVector2Array([
		Vector2(inset * 0.5, mid_y), Vector2(w - inset * 0.5, mid_y),
		Vector2(w + 20.0, h), Vector2(-20.0, h)])
	draw_colored_polygon(mid, C_GROUND_NEAR)

## Scenario-specific scenery. Each one is a silhouette in the mid-ground, so
## the learner can tell the scenarios apart at a glance without any text.
## The cable the zipline scenario hangs from.
func _draw_cable(w: float, y: float) -> void:
	draw_line(Vector2(0.0, y + 14.0), Vector2(w * 0.30, y), Color(0.25, 0.25, 0.30), 3.0)
	draw_line(Vector2(w * 0.30, y), Vector2(w * 0.72, y + 6.0), Color(0.25, 0.25, 0.30), 3.0)
	draw_line(Vector2(w * 0.72, y + 6.0), Vector2(w, y + 2.0), Color(0.25, 0.25, 0.30), 3.0)

func _draw_props(w: float, gy: float, support_y: float) -> void:
	match art:
		"cart":
			_prop_stall(w * 0.12, gy, C_HILL_NEAR.darkened(0.25))
			_prop_stall(w * 0.80, gy, C_HILL_NEAR.darkened(0.35))
		"banca":
			pass
		"log":
			_prop_stump(w * 0.14, gy, Color("6B4A2A"))
			_prop_stump(w * 0.86, gy, Color("6B4A2A"))
		"surf":
			_draw_wave(w, gy)
		"trap":
			pass
		"frond":
			_prop_tree(w * 0.80, gy, Color("3E6B32"))
		"truck":
			_prop_hill(w * 0.30, gy, Color("8C7A5A"))
		"sand":
			_prop_palm(w * 0.14, gy, Color("3E6B32"))
			_prop_palm(w * 0.88, gy, Color("35602C"))
		"zipline":
			_prop_hill(w * 0.18, gy, Color("8C7A5A"))
			_prop_hill(w * 0.74, gy, Color("7E6E52"))
		"habal":
			_prop_hill(w * 0.20, gy, Color("8C7A5A"))
			_prop_hill(w * 0.70, gy, Color("7E6E52"))
		_:
			pass

## A strip of water, so the river and sea scenarios read as water.
func _draw_water(w: float, gy: float) -> void:
	var top: float = gy - 10.0
	draw_rect(Rect2(0.0, top, w, size.y - top), Color("2E6E96"))
	for i in 5:
		var y: float = top + 6.0 + float(i) * 9.0
		draw_line(Vector2(0.0, y), Vector2(w, y), Color(1, 1, 1, 0.12), 2.0)

## A wave crest, for the surfing scenario.
func _draw_wave(w: float, gy: float) -> void:
	var pts := PackedVector2Array()
	for i in 33:
		var t: float = float(i) / 32.0
		pts.append(Vector2(w * 0.10 + t * w * 0.80,
			gy - 14.0 - sin(t * PI) * 40.0))
	var poly := PackedVector2Array()
	poly.append(Vector2(w * 0.10, gy))
	for p in pts:
		poly.append(p)
	poly.append(Vector2(w * 0.90, gy))
	draw_colored_polygon(poly, Color("4FA3C7"))

## A market stall, for the fish market scenario.
func _prop_stall(x: float, gy: float, color: Color) -> void:
	draw_rect(Rect2(x - 26.0, gy - 44.0, 52.0, 44.0), color)
	draw_rect(Rect2(x - 30.0, gy - 52.0, 60.0, 10.0), color.lightened(0.2))
	draw_line(Vector2(x - 26.0, gy - 44.0), Vector2(x - 30.0, gy - 52.0),
		Color(0.2, 0.15, 0.1), 3.0)
	draw_line(Vector2(x + 26.0, gy - 44.0), Vector2(x + 30.0, gy - 52.0),
		Color(0.2, 0.15, 0.1), 3.0)

## A tree, for the frond and sand scenarios.
func _prop_tree(x: float, gy: float, color: Color) -> void:
	draw_rect(Rect2(x - 4.0, gy - 46.0, 8.0, 46.0), Color("5A4028"))
	for i in 5:
		var a: float = -PI + PI * (float(i) / 4.0)
		draw_line(Vector2(x, gy - 44.0),
			Vector2(x + cos(a) * 30.0, gy - 44.0 + sin(a) * 18.0), color, 7.0)

## A low hill, for the truck, zipline and habal-habal scenarios.
func _prop_hill(x: float, gy: float, color: Color) -> void:
	var poly := PackedVector2Array([
		Vector2(x - 70.0, gy), Vector2(x, gy - 56.0), Vector2(x + 70.0, gy)])
	draw_colored_polygon(poly, color)

## A palm, for the frond and the beach scenarios.
func _prop_palm(x: float, gy: float, color: Color) -> void:
	draw_line(Vector2(x, gy), Vector2(x - 4.0, gy - 52.0), Color("6B4A2A"), 7.0)
	for i in 6:
		var a: float = -PI + PI * (float(i) / 5.0)
		var tip: Vector2 = Vector2(x - 4.0, gy - 52.0) \
			+ Vector2(cos(a) * 34.0, sin(a) * 20.0)
		draw_line(Vector2(x - 4.0, gy - 52.0), tip, color, 6.0)

## A tree stump, for the log-hauling scenario.
func _prop_stump(x: float, gy: float, color: Color) -> void:
	draw_rect(Rect2(x - 12.0, gy - 18.0, 24.0, 18.0), color)
	draw_rect(Rect2(x - 12.0, gy - 22.0, 24.0, 5.0), color.lightened(0.25))

## One object, with a soft shadow and a lighter top face so it reads as solid.
func _draw_object(centre: Vector2, gy: float, which: int, mass_kg: float,
		label: String) -> void:
	if centre == Vector2.ZERO:
		return
	var w: float = 54.0
	var h: float = 40.0
	# Shadow first, so it lies UNDER the object - but only for an object that
	# is actually resting on a surface. A boat on the water and a frond in the
	# air have no contact shadow on the road.
	if medium == "ground":
		draw_set_transform(centre, 0.0, Vector2(1.0, 0.30))
		draw_circle(Vector2.ZERO, w * 0.62, C_SHADOW)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var body: Color = C_ACTION if which == 0 else C_REACTION
	var top: Color = body.lightened(0.30)
	# Side face, then the front face, then the top face: three planes, so the
	# object looks like a box seen slightly from above.
	draw_rect(Rect2(centre.x - w * 0.5, centre.y - h * 0.5, w, h),
		body.darkened(0.10))
	draw_colored_polygon(PackedVector2Array([
		Vector2(centre.x - w * 0.5, centre.y - h * 0.5),
		Vector2(centre.x - w * 0.5 + 10.0, centre.y - h * 0.5 - 9.0),
		Vector2(centre.x + w * 0.5 + 10.0, centre.y - h * 0.5 - 9.0),
		Vector2(centre.x + w * 0.5, centre.y - h * 0.5)]), top)
	draw_colored_polygon(PackedVector2Array([
		Vector2(centre.x + w * 0.5, centre.y - h * 0.5),
		Vector2(centre.x + w * 0.5 + 10.0, centre.y - h * 0.5 - 9.0),
		Vector2(centre.x + w * 0.5 + 10.0, centre.y + h * 0.5 - 9.0),
		Vector2(centre.x + w * 0.5, centre.y + h * 0.5)]),
		body.darkened(0.28))
	# Mass label, in the source's own unit.
	draw_string(ThemeDB.fallback_font,
		Vector2(centre.x - w * 0.5, centre.y + h * 0.5 + 14.0),
		"%s  %d kg" % [label, int(round(mass_kg))],
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, C_INK)

## A force arrow, drawn on the object it acts on, with its name.
##
## The arrow's LENGTH is proportional to the force, and the two arrows are
## handed the same magnitude by the lab, so the learner can see them grow and
## shrink together and point opposite ways. That is the whole point of the
## session 6 requirement.
func _draw_arrow(centre: Vector2, gy: float, force_n: float, color: Color,
		caption: String) -> void:
	if centre == Vector2.ZERO:
		return
	var mag: float = absf(force_n)
	if mag < 0.5:
		return
	# 0.28 px per newton, capped so a 1000 N force still fits the stage.
	var length: float = clampf(mag * 0.28, 8.0, minf(size.x * 0.32, 150.0))
	var dir: float = signf(force_n)
	if is_zero_approx(dir):
		return
	var base: Vector2 = Vector2(centre.x, centre.y - 52.0)
	var tip: Vector2 = base + Vector2(dir * length, 0.0)
	draw_line(base, tip, color, 4.0)
	var head: float = 11.0
	draw_colored_polygon(PackedVector2Array([
		tip, tip - Vector2(dir * head, head * 0.55),
		tip - Vector2(dir * head, -head * 0.55)]), color)
	draw_string(ThemeDB.fallback_font,
		Vector2(base.x - 34.0, base.y - 8.0), caption,
		HORIZONTAL_ALIGNMENT_LEFT, 120.0, 12, color)
