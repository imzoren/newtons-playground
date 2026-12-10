extends Control

## First Law stage presentation.
##
## =========================================================================
## PRESENTATION ONLY (repair pass, phase 12)
## =========================================================================
##
## This node draws and places. It does not simulate. It never decides where the
## bus is, how fast it is going, whether the passenger slipped or how much they
## leaned - every one of those arrives as a number `sim_first` read out of a
## rigid body and converted to pixels exactly once, here, through
## `LabUnits.m_to_px()`.
##
## ## Why this node exists at all
##
## The physics world runs at scale 1.0, because Godot compensates a
## `RigidBody2D`'s scale when its parent is scaled and the whole lab then
## integrates 26x too slowly (see `lab_world.gd`). So a 9 m bus is 9 px inside
## the world, and neither body can usefully draw itself. This `Control` is the
## unscaled pixel-space half of the stage: it paints the road, the scenery, the
## bus and the rider from values the bodies report.
##
## The flow is strictly one way:
##
##     LabBus / LabPassenger  --(metres, accessors)-->  sim_first  --(pixels)-->
##     this node
##
## Nothing here writes to a body, computes a force, or integrates anything.

# ------------------------------------------------------------------ inputs
#
# All of these are pushed in by sim_first. None of them is derived here.

## COORDINATE SPACE: this control and the metre-scaled lab_world are both
## direct children of the stage, and neither is repositioned, so a body's local
## position in metres converted to pixels is already a position in THIS control's
## space. That coincidence is load-bearing and it is not obvious - the stage is
## the middle column of a three-column layout, so its own global origin is some
## hundreds of pixels along x. Anything that inserts another node between this
## control and the world has to add the difference back.
## Road surface y in this control's pixels.
##
## Setting it is also the moment placement becomes possible: the first layout
## pass gives this control a size but no road line, so the `resized` handler
## cannot seat the bus yet. Placing on the first real road line is what puts the
## bus on the stage before the learner presses START.
var road_y_px: float = 0.0:
	set(value):
		if road_y_px == value:
			return
		road_y_px = value
		refresh_layout()
		queue_redraw()
## Pixels per metre, from LabUnits via the lab.
var px_per_m: float = 26.0
## Where the shared follow camera sits, metres, and its uniform world scale.
## Both are handed in by the lab every tick; this node never derives them.
var cam_x_m: float = 0.0
var zoom: float = 1.0
## World landmarks the stage paints when they scroll into view: the START line
## where the bus waits, and the STOP line where the barrier is.
var start_m: float = 5.5
var stop_m: float = 30.0

## How far the shared follow camera sits, in the current zoomed pixels.
func _cam_px() -> float:
	return cam_x_m * _view_ppm()

## World scale after the follow camera's zoom. Everything that measures a
## metre uses this; vertical offsets below the road line stay on the same
## anchor (the road surface), so zoom is a true zoom-out rather than a stretch.
func _view_ppm() -> float:
	return px_per_m * zoom

## World metres to stage pixels, through the camera.
func _sx(x_m: float) -> float:
	return (x_m - cam_x_m) * _view_ppm()

## Bus centre, in metres, straight from the rigid body.
var bus_x_m: float = 0.0
## Bus geometry in metres, read from the body so nothing is restated here.
var bus_length_m: float = 9.0
var bus_height_m: float = 3.05
var bus_floor_to_ground_m: float = 0.95
var bus_wheel_roll: float = 0.0
var bus_suspension_m: float = 0.0
var bus_braking: bool = false
var bus_speed_m_s: float = 0.0

## Rider centre, in metres.
var passenger_x_m: float = 0.0
## The rider body's own measured acceleration, m/s^2.
var passenger_accel_m_s2: float = 0.0
## Smoothed copy, used for POSTURE only. The raw value above is a per-step
## difference of `linear_velocity.x` and therefore jitters at rest; feeding it
## straight into the figure made the passenger appear to fidget forever while the
## lab sat idle. `lab_passenger` reads and writes the raw value and is not
## affected by this - it is presentation filtering, not physics.
var _lean_accel: float = 0.0

# ------------------------------------------------------------------ nodes

## The bus, drawn by the shared 2.5D vehicle renderer.
var _bus: Control
## The cutaway interior, shared with the First Law Discussion page so the learner
## meets the same bus in "see the concept" and in "experiment with it".
var _cabin: Control
## The rider. The SAME human the Discussion page uses (`passenger_art.gd`), not a
## second character renderer: two renderers is exactly what made the lab and the
## page look like different applications.
##
## It has no physics and is not parented to the bus. It is placed from the
## passenger rigid body's own transform every frame, one way: body -> figure.
var _passenger: Control

## Last cabin geometry handed to `_cabin`, so an unmoved bus does not repaint it.
var _cabin_sig: PackedFloat64Array = PackedFloat64Array()
## Last bus pose pushed to the artwork. Repainting is skipped while it is
## unchanged - a parked bus was re-tessellating its whole drawing every tick.
var _bus_sig: PackedFloat64Array = PackedFloat64Array()

## Deterministic scenery seed, so the skyline does not reshuffle on resize.
const SCENERY_SEED := 20240930

## The shared renderer lays a bus out inside its own control as:
##   body width   = size.x * 0.86
##   body height  = size.y * 0.62
##   wheel bottom = body_top + 1.24 * body_height
## so the control height that makes the drawn bus exactly `h` px tall is
## `h / (1.24 * 0.62)`, and the wheel bottom sits `1.0044 * size.y` below the
## control's top edge. Both are named rather than inlined so a change to the
## renderer is one number in one file.
const ART_BODY_W_FRAC := 0.86
const ART_HEIGHT_FRAC := 1.24 * 0.62
const ART_WHEEL_BOTTOM_FRAC := 1.0044
## The height the renderer actually DRAWS the body at, as a fraction of the
## control's height - 0.62, not `ART_HEIGHT_FRAC`.
##
## `ART_HEIGHT_FRAC` is what solves the CONTROL size from a wanted body height;
## the drawn body is then `size.y * 0.62` of that. Using `ART_HEIGHT_FRAC` where
## the drawn fraction belongs made the cabin, and therefore the passenger's floor,
## about 24% too tall, which put the rider's shoes down at the wheel line.
const ART_DRAWN_H_FRAC := 0.62

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Draw order is the whole trick, and it is the same order the Discussion page
	# uses: bus artwork, then the cabin over its window band, then the rider
	# inside the cabin, so the shoes land on a floor that is actually drawn.
	#
	# The rider used to be added FIRST so the bus painted over them, with only
	# head and shoulders showing above the body line. That was a workaround for
	# having no interior to stand in; with the shared cabin there is a floor, so
	# they can be drawn properly inside it instead of poking out of a solid bus.
	_bus = preload("res://scripts/ui/vehicle_renderer.gd").new()
	_bus.set("kind", "bus")
	_bus.name = "BusArt"
	_bus.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bus)
	_cabin = preload("res://scripts/ui/bus_cabin.gd").new()
	_cabin.name = "Cabin"
	_cabin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Without this the control is 0x0 and the interior silently draws nothing -
	# which looks exactly like the cabin simply not existing.
	_cabin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_cabin)
	# 2D vector figure: a SubViewport is not hosted inside the simulation's
	# nested, clipped stage (it crashes the renderer), and the solver owns this
	# body's transform anyway.
	_passenger = preload("res://scripts/ui/passenger_art.gd").new()
	_passenger.name = "Rider"
	_passenger.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_passenger)
	# Placement is a layout step, not a painting step - see `refresh_layout`.
	resized.connect(refresh_layout)

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0 or road_y_px <= 0.0:
		# The lab has not laid the road out yet. Painting nothing beats painting
		# a road in the wrong place.
		return
	_draw_sky(sz)
	_draw_skyline(sz)
	_draw_trees(sz)
	_draw_verge(sz)
	_draw_road(sz)
	_draw_landmarks(sz)
	_draw_direction_chevron(sz)
	# A soft edge falloff separates the apparatus from the backdrop. The bus and
	# rider are child Controls, so they still paint above this.
	LabScenery.draw_stage_vignette(self, sz)

## Sizes and seats the bus and the rider.
##
## ## Why this is NOT called from `_draw()`
##
## It used to be the last two lines of `_draw()`. That meant every repaint of
## the stage wrote `size`, `position` and `pivot_offset` on three Control
## children from inside the parent's own draw pass - so each of those writes
## landed in the middle of the render traversal and marked the child dirty
## again for the NEXT frame. The bus, the cabin and the rider were therefore
## permanently dirty and permanently repainted, and the passenger's ~40
## primitives were re-tessellated every frame for a figure that in a coasting
## run does not move at all.
##
## The lab now calls this once after it has pushed that tick's values in, and
## again on resize; `_draw()` is a pure painter. Measured on the desktop probe,
## hiding the rider took the First Law stage from 441 ms to 182 ms per frame,
## so this is the single most expensive thing the stage did.
func refresh_layout() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0 or road_y_px <= 0.0:
		return
	_place_bus(sz)
	place_passenger(sz)

# ------------------------------------------------------------------ road

## Asphalt, kerb and lane markings.
##
## The markings are displaced by the shared follow camera, so they scroll
## because the camera moved - not because a timer advanced.
func _draw_road(sz: Vector2) -> void:
	LabScenery.draw_road(self, sz, road_y_px, _cam_px(), _view_ppm())
	# The First Law stage is the only lab that never asked for the metre ruler.
	# Without it the asphalt under the kerb had one dash line and then eighty
	# pixels of nothing, and "START" floated in the void. The ruler is painted
	# against the same camera the road uses, so its ticks are world positions.
	LabScenery.draw_distance_ticks(self, sz, road_y_px, _view_ppm(), 60.0, cam_x_m)

## One line of dashes at `offset_m` below the surface, scrolled by the camera.
func _dash(sz: Vector2, offset_m: float, width_px: float, dash_m: float,
		gap_m: float, col: Color) -> void:
	var ppm: float = _view_ppm()
	var y: float = road_y_px + offset_m * ppm
	var period: float = ppm * (dash_m + gap_m)
	var dash_px: float = ppm * dash_m
	var scroll: float = fposmod(_cam_px(), period)
	var x: float = -scroll
	while x < sz.x:
		draw_rect(Rect2(x, y, dash_px, width_px), col)
		x += period

# ------------------------------------------------------------------ scenery

func _draw_sky(sz: Vector2) -> void:
	LabScenery.draw_sky(self, sz, road_y_px, _cam_px(), _view_ppm())

func _cloud(sz: Vector2, at: float, scale_f: float, speed_f: float) -> void:
	var base_y: float = road_y_px * 0.24
	var x: float = fposmod(sz.x * at - _cam_px() * speed_f,
		sz.x + 240.0) - 120.0
	var col := Color(1, 1, 1, 0.82)
	draw_circle(Vector2(x, base_y), 17.0 * scale_f, col)
	draw_circle(Vector2(x + 20.0 * scale_f, base_y - 7.0 * scale_f), 21.0 * scale_f, col)
	draw_circle(Vector2(x + 42.0 * scale_f, base_y + 2.0 * scale_f), 14.0 * scale_f, col)
	draw_rect(Rect2(x, base_y, 42.0 * scale_f, 17.0 * scale_f), col)

## Distant city blocks. Two parallax layers, both driven by the camera, so
## the skyline's motion rate is itself a readout of the bus's speed.
func _draw_skyline(sz: Vector2) -> void:
	LabScenery.draw_skyline(self, sz, road_y_px, _cam_px(), _view_ppm())

func _skyline_layer(sz: Vector2, base_y: float, max_h: float, speed_f: float,
		col: Color, min_w: float, seed_offset: int) -> void:
	var step: float = min_w * 1.75
	var offset: float = fposmod(_cam_px() * speed_f + float(seed_offset) * step, step)
	var i: int = -2
	while i < int(sz.x / step) + 3:
		# Deterministic pseudo-random height from the index, so the skyline is
		# identical every run and every resize.
		var n: float = float(i + seed_offset)
		var h: float = max_h * (0.45 + 0.55 * fposmod(sin(n * 12.9898) * 43758.5453, 1.0))
		var w: float = min_w * (0.7 + 0.6 * fposmod(sin(n * 78.233) * 12345.6789, 1.0))
		var x: float = n * step - offset
		draw_rect(Rect2(x, base_y - h, w, h), col)
		# A few lit windows, so a block does not read as a plain bar.
		for r in 2:
			for c in 3:
				if fposmod(sin(n * 31.0 + float(r * 7 + c * 3)) * 999.0, 1.0) > 0.55:
					draw_rect(Rect2(x + 4.0 + float(c) * (w / 3.4),
						base_y - h + 6.0 + float(r) * (h / 3.0), 3.0, 4.0),
						Color(1, 1, 1, 0.30))
		i += 1

## Roadside trees, at the fastest parallax rate so the near ground reads as near
## ground.
func _draw_trees(sz: Vector2) -> void:
	LabScenery.draw_trees(self, sz, road_y_px, _cam_px())

## Grass verge between the scenery and the asphalt.
func _draw_verge(sz: Vector2) -> void:
	LabScenery.draw_verge(self, sz, road_y_px, 0.030)

## START and STOP landmarks. They sit on the road like painted lines and scroll
## with the world, so the learner always knows where the bus began and where
## the run ends. Drawn only when they are actually in view.
func _draw_landmarks(sz: Vector2) -> void:
	var ppm: float = _view_ppm()
	for mark in [["START", start_m, Color(0.55, 0.85, 0.65, 0.9)],
			["STOP", stop_m, Color(0.96, 0.62, 0.38, 0.9)]]:
		var label: String = mark[0]
		var m: float = mark[1]
		var col: Color = mark[2]
		var x: float = _sx(m)
		if x < -60.0 or x > sz.x + 60.0:
			continue
		# A short painted line on the kerb. It used to run 13% of the stage
		# height down into the asphalt - 82 px on a 720 screen - so the marker
		# crossed the metre ruler and its caption sat in the HUD chips. The tag
		# now rides in the clear band between the dash line and the chips.
		draw_rect(Rect2(x - 2.0, road_y_px + 2.0, 4.0, 12.0), col)
		var tag_y: float = road_y_px + clampf((sz.y - road_y_px) * 0.55, 44.0, 74.0)
		LabScenery.draw_road_tag(self, Vector2(x + 7.0, tag_y),
			label, col.lightened(0.12))

## A small direction chevron above the bus, so at a glance which way the bus is
## travelling - or that it is stopped. Alpha follows speed; at rest it fades
## out entirely.
func _draw_direction_chevron(sz: Vector2) -> void:
	var v: float = bus_speed_m_s
	var speed: float = absf(v)
	if speed < 0.5:
		return
	var x: float = _sx(bus_x_m)
	var y: float = road_y_px - (bus_height_m + bus_floor_to_ground_m + 0.55) * _view_ppm()
	y = maxf(10.0, y)
	var dir: float = signf(v)
	var a: float = clampf((speed - 0.5) / 8.0, 0.0, 1.0) * 0.80 + 0.15
	var col := Color(1.0, 0.83, 0.30, a)
	var s: float = maxf(6.0, 9.0 * zoom)
	var pts := PackedVector2Array([
		Vector2(x + dir * s, y),
		Vector2(x - dir * s * 0.55, y - s * 0.62),
		Vector2(x - dir * s * 0.55, y + s * 0.62),
	])
	draw_colored_polygon(pts, col)

# ------------------------------------------------------------------ actors

## Sizes and seats the bus artwork on the road.
##
## The wheels are the ground reference, so the control is positioned by where
## the shared renderer puts its wheel bottoms. Anchoring by the body's top or by
## a hand-tuned constant is what leaves vehicles hovering over the grass.
func _place_bus(sz: Vector2) -> void:
	if _bus == null or not is_instance_valid(_bus):
		return
	var ppm: float = _view_ppm()
	var length_px: float = bus_length_m * ppm
	var height_px: float = bus_height_m * ppm
	_bus.size = Vector2(length_px / ART_BODY_W_FRAC, height_px / ART_HEIGHT_FRAC)
	_bus.pivot_offset = _bus.size * 0.5
	_bus.position = Vector2(
		_sx(bus_x_m) - _bus.size.x * 0.5,
		road_y_px - _bus.size.y * ART_WHEEL_BOTTOM_FRAC + bus_suspension_m * ppm)
	_bus.set("moving", absf(bus_speed_m_s) > 0.15)
	_bus.set("braking", bus_braking)
	# The renderer's own wheel spin is driven from the body's real displacement,
	# which arrives here as an accumulated angle. Claiming ownership stops the
	# shared `_process` from adding a decorative spin on top of it: this line is
	# then the only thing in the frame that writes the angle, so the wheels turn
	# because the bus covered ground and nothing else.
	_bus.set("physics_driven_wheels", true)
	_bus.set("_wheel_angle", fposmod(bus_wheel_roll, TAU))
	_bus.rotation = 0.0
	var bus_sig := PackedFloat64Array([_bus.position.x, _bus.position.y,
		_bus.size.x, _bus.size.y, fposmod(bus_wheel_roll, TAU),
		float(absf(bus_speed_m_s) > 0.15), float(bus_braking), bus_suspension_m])
	if bus_sig != _bus_sig:
		_bus_sig = bus_sig
		_bus.queue_redraw()

## Places the rider and the cabin from the passenger rigid body's own position.
##
## A one-way read: the body says where it is, the figure is put there. Nothing
## here adds an offset, eases a value, nudges the figure or advances it by a
## speed, so when the rider slides on the bus floor the rider slides with them -
## because the figure is following the physics, not imitating it.
##
## The horizontal motion is therefore NOT computed here at all. It arrives as
## `passenger_x_m`, straight from the body's real `position.x`. The
## only thing derived here is PRESENTATION: how tall the figure is drawn, which
## is `LabPassenger.HEIGHT_M`, and how far the torso pitches, which comes from
## the body's own measured acceleration.
func place_passenger(sz: Vector2) -> void:
	if _passenger == null or not is_instance_valid(_passenger):
		return
	# The bus box, in this stage's pixels, from the shared renderer's own
	# fractions - the same ones `_place_bus` sized the control with.
	var body_w: float = _bus.size.x * ART_BODY_W_FRAC if is_instance_valid(_bus) else 0.0
	var body_h: float = _bus.size.y * ART_DRAWN_H_FRAC if is_instance_valid(_bus) else 0.0
	if body_w <= 0.0 or body_h <= 0.0:
		return
	var bus_x: float = _bus.position.x
	var bus_y: float = _bus.position.y
	# `bx` is the body's left edge RELATIVE to the bus control's own left edge -
	# the same number the renderer uses for `x` in `_draw_bus`, and the same
	# contract `discussion_diagram.gd` builds. It must NOT have `bus_x` folded in:
	# `bus_cabin` adds `bus_x` itself (see the geometry contract in
	# `bus_cabin.gd`). Handing it an already-absolute pixel double-counted the
	# bus's position, so the interior slid a further `_bus.position.x` px to the
	# right of the bodywork - 7 px at rest, which is invisible, and growing by
	# `px_per_m` for every metre the bus covers. A few metres in, the cutaway had
	# walked clean off the yellow body and read as a second, blue-grey bus body
	# bolted to the rear of the first.
	var bx: float = (_bus.size.x - body_w) * 0.5
	# Body top, RELATIVE to the bus control's own top edge - NOT including
	# `bus_y`. The shared cabin adds the bus offset itself, so folding it in here
	# as well would drop the interior a whole bus height onto the road, where it
	# is invisible.
	#
	# There is no braking term here any more. It used to subtract
	# `body_h * 0.035` the instant the brake came on, lifting the cabin and the
	# rider by several pixels in a single frame while the wheels and shadow stayed
	# put. The shared renderer dropped its matching lean at the same time, so the
	# interior is now rigidly locked to the body at rest and under braking alike.
	var by_rel: float = (_bus.size.y - body_h) * 0.62
	var hs: Dictionary = preload("res://scripts/ui/bus_cabin.gd").heights(body_h, by_rel)

	# The passenger stands on the CABIN floor, not on the collider floor: the
	# rigid body's origin is its own centre, and the figure's feet have to meet a
	# surface that is drawn. `floor_y` is 0.865 of the body height below the roof,
	# which on a 3.05 m bus is the ~0.95 m deck the collider also uses.
	var floor_y: float = bus_y + float(hs["floor_y"])

	if _cabin != null and is_instance_valid(_cabin):
		# The cabin is six bars and a few dozen edges, and its geometry only
		# changes when the bus actually moves. A signature keeps a stopped bus
		# from repainting its interior sixty times a second.
		var cabin_sig := PackedFloat64Array([bus_x, bus_y, bx, body_w,
			float(hs["glass_y"]), float(hs["floor_y"]), float(hs["rail_y"])])
		if cabin_sig != _cabin_sig:
			_cabin_sig = cabin_sig
			_cabin.geom = {
				"bus_x": bus_x, "bus_y": bus_y, "bx": bx, "body_w": body_w,
				"glass_y": hs["glass_y"], "floor_y": hs["floor_y"],
				"rail_y": hs["rail_y"],
			}
			_cabin.queue_redraw()

	# `passenger_x_m` is the body's real centre. The figure's control is placed
	# so the figure's own centre line lands on it, and its soles land on `floor_y`.
	#
	# The height is the LESSER of the collider's 1.75 m and 60% of the drawn body.
	# `vehicle_renderer` draws the bus body into 62% of its control height, so the
	# drawn body is a ~2.46 m-equivalent, not the 3.05 m the collider describes.
	# A true-to-collider 1.75 m figure is therefore 71% of the drawn body, which
	# is taller than the window opening - its head came out through the roof band
	# and the bus stopped reading as one vehicle. Capping at 60% keeps the whole
	# figure inside the glazing with headroom.
	var fig_h: float = minf(1.75 * _view_ppm(), body_h * 0.60)
	var fig: Control = _passenger
	var want_size := Vector2(fig_h * 0.52, fig_h)
	if fig.size != want_size:
		fig.size = want_size
	var want_pos := Vector2(_sx(passenger_x_m) - fig_h * 0.26, floor_y - fig_h)
	if fig.position != want_pos:
		# Moving a CanvasItem only rewrites its transform - the cached draw
		# commands are reused at the new offset - so this needs no repaint.
		fig.position = want_pos

	# Torso pitch, from the rider's OWN measured acceleration - the same source the
	# Discussion page uses. Negative acceleration (the bus shedding speed) pitches
	# the body forward, which is the lesson.
	#
	# Smoothed and dead-banded HERE, in the visual layer, rather than in
	# `lab_passenger`: `measured_accel_m_s2` is a raw per-step difference of
	# `linear_velocity.x`, so at rest the solver's own jitter reaches the figure
	# as a constant faint twitch - which reads as the passenger never settling.
	# The physics value is untouched; only its presentation is filtered.
	_lean_accel = lerpf(_lean_accel, passenger_accel_m_s2, 0.12)
	var a_eff: float = 0.0 if absf(_lean_accel) < 0.10 else _lean_accel
	var lean: float = clampf(-a_eff * 0.075, -0.10, 0.45)
	fig.set("lean", lean)
	fig.set("brace", clampf(absf(a_eff) * 0.22, 0.0, 0.9))
	fig.set("recover", 0.0)
	# A hand stays on the overhead rail. It spans the whole cabin, so it is
	# reachable wherever the rider has slid to - the grip point is given in the
	# figure's own coordinates and lands on the rail the cabin drew.
	fig.set("rail_point", Vector2(fig_h * 0.46, fig_h * 0.15))
	fig.set("reach", 1.0)
	# No `queue_redraw()` here any more.
	#
	# `lean`, `brace`, `recover`, `reach` and `rail_point` are guarded setters in
	# `passenger_art`, so the figure repaints exactly when its pose changed - and
	# a rider standing still in a coasting bus does not change pose at all. The
	# size and position writes above are transforms, which the renderer applies
	# without re-running `_draw()`.
