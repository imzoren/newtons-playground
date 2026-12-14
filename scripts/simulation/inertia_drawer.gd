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
## Last drawer-redraw signature (see `request_redraw`).
var _draw_sig: PackedFloat64Array = PackedFloat64Array()
## Last bus pose pushed to the artwork. Repainting is skipped while it is
## unchanged - a parked bus was re-tessellating its whole drawing every tick.
var _bus_sig: PackedFloat64Array = PackedFloat64Array()

## Deterministic scenery seed, so the skyline does not reshuffle on resize.
const SCENERY_SEED := 20240930

## Baked static scenery (see `_bake_scenery`): the sky, both skyline layers,
## trees, road base and vignette are painted ONCE into offscreen textures
## per layout and blitted per frame, instead of re-tessellating ~450
## CanvasItem primitives every frame. Null until the first bake lands;
## `_draw` falls back to the direct painters meanwhile. Clouds, dashes,
## distance ticks, landmarks and the actors stay dynamic - they scroll or
## move by design. Pixel-identical by construction: the baker calls the
## same LabScenery painters with travel = 0, and the blit offsets reuse
## the painters' own travel formulas.
const SceneryBakePainterScript := preload("res://scripts/ui/scenery_bake_painter.gd")
var _tex_sky: Texture2D = null
var _tex_skyline_far: Texture2D = null
var _tex_skyline_near: Texture2D = null
var _tex_trees: Texture2D = null
var _tex_road: Texture2D = null
var _tex_vignette: Texture2D = null
## Baked metre-tick strip (world-anchored; see mode 6 in the bake painter)
## and one baked cloud sprite (mode 7). The tick labels were shaped every
## frame by `draw_string`; clouds were 12 circles -- both are texture blits
## now, with the live painters as fallback.
var _tex_ticks: Texture2D = null
var _tex_cloud: Texture2D = null
var _bake_key: String = ""
var _baking: bool = false

## Baked bus body (see `_bake_bus_body`): the vehicle body + cabin glass are
## static within the bus control except for wheel rotation and the
## moving/braking lamps, so on low-end devices the body is painted ONCE into
## a texture and blitted, while the live `_bus` control drops to
## wheels-only. Null until a bake validates; the live full vehicle is the
## fallback. Re-baked only on layout keys and moving/braking edges.
var _tex_bus_body: Texture2D = null
var _bus_body_texrect: TextureRect = null
var _bus_bake_key: String = ""
var _bus_baking: bool = false
var _bus_vp: SubViewport = null
## Bake viewports currently hosted on the tree root (see `_bake_scenery`),
## so they can be freed if this drawer exits mid-bake.
var _bake_vps: Array = []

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

func _exit_tree() -> void:
	for vp in _bake_vps:
		if is_instance_valid(vp):
			vp.queue_free()
	_bake_vps.clear()
	if is_instance_valid(_bus_vp):
		_bus_vp.queue_free()
	_bus_vp = null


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
	# Baked body layer, BELOW the live bus (which becomes wheels-only once
	# the bake lands) and below the cabin, so layering matches the live
	# vehicle: body, then wheels over the skirt, then cabin, then rider.
	_bus_body_texrect = TextureRect.new()
	_bus_body_texrect.name = "BusBodyTex"
	_bus_body_texrect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bus_body_texrect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bus_body_texrect.stretch_mode = TextureRect.STRETCH_SCALE
	_bus_body_texrect.visible = false
	add_child(_bus_body_texrect)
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

## Queue a repaint only when something this node paints actually changed.
##
## `_push_to_drawer` runs every physics tick, including a bus stopped at the
## barrier during which the camera, the road, the ticks and the baked
## scenery are all pixel-identical frame to frame. Repainting anyway
## re-tessellates the dynamic remainder (clouds, dashes, tick labels,
## landmark tags) sixty times a second for nothing - measured at ~73% of a
## core on the render thread with the bus parked. The signature covers
## everything `_draw` reads: layout, camera, zoom, and the chevron's
## speed/position. The bus, cabin and rider are child Controls with their
## own signatures, so their motion does not need to be repeated here.
func request_redraw() -> void:
	var sig := PackedFloat64Array([
		size.x, size.y, road_y_px,
		roundf(cam_x_m * 200.0), roundf(zoom * 1000.0),
		roundf(bus_speed_m_s * 100.0), roundf(bus_x_m * 100.0),
		roundf(px_per_m * 10.0)])
	if sig != _draw_sig:
		_draw_sig = sig
		queue_redraw()


func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0 or road_y_px <= 0.0:
		# The lab has not laid the road out yet. Painting nothing beats painting
		# a road in the wrong place.
		return
	# Static layers blit from their baked textures when ready (see
	# `_bake_scenery`); every fallback below is the original painter call,
	# so a not-yet-baked frame looks exactly as it always did. Clouds,
	# dashes, ticks, landmarks and the chevron stay dynamic in all cases.
	if _tex_sky != null:
		draw_texture(_tex_sky, Vector2.ZERO)
		_cloud(sz, 0.18, 0.86, 0.10)
		_cloud(sz, 0.52, 1.15, 0.16)
		_cloud(sz, 0.78, 0.95, 0.12)
	else:
		_draw_sky(sz)
	if _tex_skyline_far != null and _tex_skyline_near != null:
		var travel: float = _cam_px()
		var off_far: float = fposmod(travel * 0.055, 45.5)
		var off_near: float = fposmod(travel * 0.115, 59.5)
		draw_texture_rect_region(_tex_skyline_far,
			Rect2(off_far, 0.0, sz.x, sz.y), Rect2(0.0, 0.0, sz.x, sz.y))
		draw_texture_rect_region(_tex_skyline_near,
			Rect2(off_near, 0.0, sz.x, sz.y), Rect2(0.0, 0.0, sz.x, sz.y))
	else:
		_draw_skyline(sz)
	if _tex_trees != null:
		var off_trees: float = fposmod(_cam_px() * 0.42, 238.0)
		draw_texture_rect_region(_tex_trees,
			Rect2(off_trees, 0.0, sz.x, sz.y), Rect2(0.0, 0.0, sz.x, sz.y))
	else:
		_draw_trees(sz)
	if _tex_road != null:
		draw_texture(_tex_road, Vector2.ZERO)
		LabScenery.dash_line(self, sz, road_y_px, _cam_px(), _view_ppm(),
			LabScenery.DASH_CENTRE, 5.0, 1.5, 1.0, Color(0.96, 0.96, 0.92, 0.72))
		_draw_ticks(sz)
	else:
		_draw_verge(sz)
		_draw_road(sz)
	_draw_landmarks(sz)
	_draw_direction_chevron(sz)
	# A soft edge falloff separates the apparatus from the backdrop. The bus and
	# rider are child Controls, so they still paint above this.
	if _tex_vignette != null:
		draw_texture(_tex_vignette, Vector2.ZERO)
	else:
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
	# Re-bake only when the stage geometry actually changed; this runs
	# every physics tick via _push_to_drawer, so the check must be cheap.
	var key: String = "%dx%d@%d" % [int(sz.x), int(sz.y), int(road_y_px)]
	if key != _bake_key and not _baking:
		_bake_key = key
		call_deferred("_bake_scenery")
	# Bus body bake key: control size ONLY. Motion lines and lamps are drawn
	# live by the wheels-only pass, so the baked picture never depends on
	# moving/braking state - re-baking on those edges cost ~200 ms of spike
	# frames at every run start/stop on the low-end device (measured).
	if _bus != null and is_instance_valid(_bus) and _bus.size.x > 10.0:
		var bkey: String = "%dx%d" % [int(_bus.size.x), int(_bus.size.y)]
		if bkey != _bus_bake_key and not _bus_baking:
			_bus_bake_key = bkey
			call_deferred("_bake_bus_body", bkey)


## Renders each static layer once into a texture (see the vars above).
## Runs offscreen in UPDATE_ONCE SubViewports, captures the result as a
## plain ImageTexture, then frees the viewports - the textures are the
## only per-layout cost, paid on resize/settle, never per frame.
## Whether a captured layer is still just clear colour (the render had
## not landed yet) or a partial first frame. Validation is deliberately
## stricter than "any colour spread": on the PowerVR device the first
## captures routinely contained only part of the layer (mountains
## rasterised, gradient strips not yet), which reads as a broken sky.
## A layer that never validates simply stays null and _draw falls back
## to the direct painters for it - correct visuals, just unoptimised.
func _bake_is_blank(img: Image, layer_name: String) -> bool:
	var w: int = img.get_width()
	var h: int = img.get_height()
	if w < 16 or h < 16:
		return true
	if layer_name == "sky":
		# Sky strips are blue overhead: B must clearly dominate R at two
		# heights. One sample is not enough - a partial first capture can
		# have its top strips rasterised while the rest is still clear
		# colour, and that texture must never reach the screen.
		for fy in [0.05, 0.25]:
			var c: Color = img.get_pixel(int(w * 0.05), int(h * fy))
			if not (c.b > c.r + 0.08 and c.a > 0.9):
				return true
		return false
	if layer_name == "vignette":
		# The vignette is edge bands over transparency: tinted corners,
		# clear centre. Opaque clear colour fails the centre test,
		# a fully transparent capture fails the corner test.
		var corner: Color = img.get_pixel(maxi(1, int(w * 0.02)), maxi(1, int(h * 0.02)))
		var mid: Color = img.get_pixel(int(w * 0.5), int(h * 0.5))
		return not (corner.a > 0.05 and mid.a < 0.02)
	if layer_name in ["skyline_far", "skyline_near", "trees"]:
		# Horizon band must contain real content, not just clear pixels.
		# Alpha alone is NOT sufficient evidence: an unrendered capture
		# can come back as opaque clear colour (alpha 1 everywhere,
		# zero colour spread) on the Compatibility renderer, which
		# passed an alpha-only test and blitted a solid gray rectangle
		# over the sky. Real content has both alpha hits AND spread
		# (building/tree colour against transparent background).
		var hits: int = 0
		var lo: float = 1.0
		var hi: float = 0.0
		# Buildings sit just ABOVE the horizon (road_y - 5.5% of height,
		# i.e. fy ~0.59-0.64 on the lab stage) and tree canopies span
		# fy ~0.45-0.68, so the sample band must straddle that zone -
		# sampling at fy 0.65-0.75 looks below both and finds nothing.
		for fy in [0.5, 0.57, 0.64, 0.68]:
			for fx in [0.05, 0.15, 0.25, 0.35, 0.45, 0.55, 0.65, 0.75, 0.85, 0.95]:
				var c2: Color = img.get_pixel(int(w * fx), int(h * fy))
				if c2.a > 0.02:
					hits += 1
				lo = minf(lo, minf(c2.r, minf(c2.g, c2.b)))
				hi = maxf(hi, maxf(c2.r, maxf(c2.g, c2.b)))
		return hits < 3 or hi - lo < 0.05
	var lo: float = 1.0
	var hi: float = 0.0
	for fy in [0.05, 0.3, 0.55, 0.8]:
		for fx in [0.05, 0.3, 0.55, 0.8]:
			var c: Color = img.get_pixel(int(w * fx), int(h * fy))
			lo = minf(lo, minf(c.r, minf(c.g, c.b)))
			hi = maxf(hi, maxf(c.r, maxf(c.g, c.b)))
	return hi - lo < 0.03


func _bake_scenery() -> void:
	if _baking:
		return
	# The headless dummy RenderingServer has no pixels to capture
	# (get_image() returns null there) - the direct painters are the
	# bake path's fallback everywhere, so headless simply never bakes.
	if DisplayServer.get_name() == "headless":
		return
	var sz: Vector2 = size
	if sz.x <= 10.0 or sz.y <= 10.0 or road_y_px <= 0.0:
		return
	_baking = true
	var key: String = "%dx%d@%d" % [int(sz.x), int(sz.y), int(road_y_px)]
	var layers: Array = [
		["sky", 0, Vector2i(sz), false],
		["skyline_far", 1, Vector2i(int(sz.x) + 160, int(sz.y)), true],
		["skyline_near", 2, Vector2i(int(sz.x) + 160, int(sz.y)), true],
		["trees", 3, Vector2i(int(sz.x) + 320, int(sz.y)), true],
		# The road layer MUST be transparent above the road line: its
		# canvas is the full stage, but the painter only paints verge +
		# asphalt (below the line). Opaque here meant clear-colour gray
		# blitted OVER the already-drawn sky - a solid gray sky on device.
		["road", 4, Vector2i(sz), true],
		["vignette", 5, Vector2i(sz), true],
		["ticks", 6, Vector2i(int(61.0 * px_per_m) + 80, int(LabScenery.RULER_H)), true],
		["cloud", 7, Vector2i(96, 64), true],
	]
	var built: Array = []
	for entry in layers:
		var vp := SubViewport.new()
		vp.size = entry[2]
		vp.transparent_bg = bool(entry[3])
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		vp.disable_3d = true
		var painter: Control = SceneryBakePainterScript.new()
		painter.set("mode", int(entry[1]))
		painter.set("road_y_px", road_y_px)
		painter.set("strip_ppm", px_per_m)
		painter.size = Vector2(entry[2])
		vp.add_child(painter)
		# Hosted on the tree root, NOT under this drawer: the stage is a
		# nested, clipped container, and a SubViewport hosted inside it
		# does not render its canvas on the Compatibility/Android path
		# (captures came back as opaque clear colour - see
		# `_bake_is_blank`). The root window is the standard host; the
		# viewports are freed as soon as the bake finishes, and
		# `_exit_tree` frees any stragglers if the learner leaves first.
		get_tree().root.add_child(vp)
		_bake_vps.append(vp)
		# UPDATE_ALWAYS while capturing: on the Vulkan-backed device the
		# first UPDATE_ONCE render can lag several presented frames
		# (shader compilation on the render thread), and capturing on
		# frame_post_draw alone raced it and read back clear colour for
		# the heavier layers. Continuous updates during the brief bake
		# window make the capture deterministic; viewports are freed
		# immediately afterwards, so nothing renders continuously.
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		built.append([str(entry[0]), vp])
	# frame_post_draw, not process_frame: the signal fires after the
	# frame (including these UPDATE_ONCE viewports) has actually rendered.
	# Capturing on process_frame raced the first render and produced
	# clear-colour textures for the heavier layers on device. The first
	# render on a cold device also pays shader compilation, so settle
	# longer before the first capture; the per-layer validation below
	# retries with redraws if a capture still comes back partial.
	for settle in 4:
		await RenderingServer.frame_post_draw
	var still_current: bool = key == "%dx%d@%d" % [int(size.x), int(size.y), int(road_y_px)]
	for pair in built:
		var vp2: SubViewport = pair[1]
		if still_current:
			# Self-validating capture: on a cold device the first
			# UPDATE_ONCE render can lag the frame_post_draw awaits
			# (shader compilation on the render thread), yielding the
			# clear colour. Re-dirty the painter and recapture up to
			# two more times; a still-blank layer simply stays null
			# and _draw falls back to the direct painters for it.
			var img: Image = null
			for attempt in 4:
				img = vp2.get_texture().get_image()
				if img != null and not _bake_is_blank(img, str(pair[0])):
					break
				var painter2: Control = vp2.get_child(0) as Control
				if painter2 != null:
					painter2.queue_redraw()
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
			if img == null or _bake_is_blank(img, str(pair[0])):
				vp2.queue_free()
				continue
			var tex: Texture2D = ImageTexture.create_from_image(img)
			match str(pair[0]):
				"sky":
					_tex_sky = tex
				"skyline_far":
					_tex_skyline_far = tex
				"skyline_near":
					_tex_skyline_near = tex
				"trees":
					_tex_trees = tex
				"road":
					_tex_road = tex
				"vignette":
					_tex_vignette = tex
				"ticks":
					_tex_ticks = tex
				"cloud":
					_tex_cloud = tex
		vp2.queue_free()
		_bake_vps.erase(vp2)
	_baking = false
	if still_current:
		queue_redraw()

## Paints the bus body (no wheels) once into a texture at the bus control's
## size, for the moving/braking state in `key`. Root-hosted viewport and
## validated capture, same rules as `_bake_scenery`; on any failure the live
## full vehicle keeps drawing (`wheels_only` stays off). The wheels remain
## live on `_bus` (wheels-only), so rotation stays smooth; the cabin and
## passenger above are untouched.
func _bake_bus_body(key: String) -> void:
	if _bus_baking:
		return
	if DisplayServer.get_name() == "headless":
		return
	if _bus == null or not is_instance_valid(_bus) or _bus.size.x <= 10.0:
		return
	_bus_baking = true
	var vp := SubViewport.new()
	vp.size = Vector2i(int(_bus.size.x), int(_bus.size.y))
	vp.transparent_bg = true
	vp.disable_3d = true
	var painter: Control = preload("res://scripts/ui/vehicle_renderer.gd").new()
	painter.set("kind", "bus")
	painter.set("omit_wheels", true)
	# moving/braking stay false in the bake: those elements are drawn live
	# by the wheels-only pass over the texture.
	painter.set("physics_driven_wheels", true)
	painter.set("_wheel_angle", 0.0)
	painter.size = _bus.size
	vp.add_child(painter)
	# The cabin rides in the same bake (bus-local geometry: bus_x/bus_y are
	# zero here, heights stay relative to the bus control's top edge - the
	# contract in bus_cabin.gd), so the live cabin control can be hidden
	# whenever the composite is on screen.
	var body_w_b: float = _bus.size.x * ART_BODY_W_FRAC
	var body_h_b: float = _bus.size.y * ART_DRAWN_H_FRAC
	var bx_b: float = (_bus.size.x - body_w_b) * 0.5
	var by_rel_b: float = (_bus.size.y - body_h_b) * 0.62
	var hs_b: Dictionary = preload("res://scripts/ui/bus_cabin.gd").heights(body_h_b, by_rel_b)
	var cabin_painter: Control = preload("res://scripts/ui/bus_cabin.gd").new()
	cabin_painter.set("geom", {
		"bus_x": 0.0, "bus_y": 0.0, "bx": bx_b, "body_w": body_w_b,
		"glass_y": hs_b["glass_y"], "floor_y": hs_b["floor_y"],
		"rail_y": hs_b["rail_y"]})
	cabin_painter.size = _bus.size
	vp.add_child(cabin_painter)
	get_tree().root.add_child(vp)
	_bus_vp = vp
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for settle in 4:
		await RenderingServer.frame_post_draw
	if is_instance_valid(self) and is_instance_valid(_bus):
		var still: bool = key == _bus_bake_key
		var img: Image = null
		for attempt in 3:
			img = vp.get_texture().get_image()
			if still and img != null and _bus_body_valid(img):
				break
			painter.queue_redraw()
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
		if still and img != null and _bus_body_valid(img):
			_tex_bus_body = ImageTexture.create_from_image(img)
			if _bus_body_texrect != null:
				_bus_body_texrect.texture = _tex_bus_body
				_bus_body_texrect.visible = true
			_bus.set("wheels_only", true)
			if _cabin != null and is_instance_valid(_cabin):
				_cabin.visible = false
		else:
			# Fall back to the fully live vehicle + cabin.
			_tex_bus_body = null
			if _bus_body_texrect != null:
				_bus_body_texrect.visible = false
			_bus.set("wheels_only", false)
			if _cabin != null and is_instance_valid(_cabin):
				_cabin.visible = true
	if is_instance_valid(vp):
		vp.queue_free()
	_bus_vp = null
	_bus_baking = false


func _bus_body_valid(img: Image) -> bool:
	if img == null:
		return false
	var w: int = img.get_width()
	var h: int = img.get_height()
	if w < 16 or h < 16:
		return false
	var hits: int = 0
	var lo: float = 1.0
	var hi: float = 0.0
	for fy in [0.3, 0.45, 0.6, 0.75]:
		for fx in [0.2, 0.35, 0.5, 0.65, 0.8]:
			var c: Color = img.get_pixel(int(w * fx), int(h * fy))
			if c.a > 0.5:
				hits += 1
			lo = minf(lo, minf(c.r, minf(c.g, c.b)))
			hi = maxf(hi, maxf(c.r, maxf(c.g, c.b)))
	return hits >= 4 and hi - lo > 0.1


# ------------------------------------------------------------------ road

## Asphalt, kerb and lane markings.
##
## The markings are displaced by the shared follow camera, so they scroll
## because the camera moved - not because a timer advanced.
## Metre ticks: blit from the baked strip when available (the strip is
## world-anchored at zoom 1; the source window widens by 1/zoom so tick
## positions stay exact at any camera zoom), else the live painter.
func _draw_ticks(sz: Vector2) -> void:
	if _tex_ticks != null:
		var z: float = maxf(zoom, 0.05)
		var src_x: float = cam_x_m * px_per_m
		var src_w: float = sz.x / z
		var dest_x: float = 0.0
		if src_x < 0.0:
			dest_x = -src_x * z
			src_w += src_x
			src_x = 0.0
		var tw: float = float(_tex_ticks.get_width())
		if src_x + src_w > tw:
			src_w = tw - src_x
		if src_w > 0.0:
			draw_texture_rect_region(_tex_ticks,
				Rect2(src_x, 0.0, src_w, float(_tex_ticks.get_height())),
				Rect2(dest_x, road_y_px + 6.0, src_w * z,
					float(_tex_ticks.get_height())))
	else:
		LabScenery.draw_distance_ticks(self, sz, road_y_px, _view_ppm(), 60.0, cam_x_m)


func _draw_road(sz: Vector2) -> void:
	LabScenery.draw_road(self, sz, road_y_px, _cam_px(), _view_ppm())
	# The First Law stage is the only lab that never asked for the metre ruler.
	# Without it the asphalt under the kerb had one dash line and then eighty
	# pixels of nothing, and "START" floated in the void. The ruler is painted
	# against the same camera the road uses, so its ticks are world positions.
	_draw_ticks(sz)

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
	if _tex_cloud != null:
		# Baked sprite (mode 7): anchor at canvas (32, 30), canvas 96x64.
		draw_texture_rect(_tex_cloud,
			Rect2(x - 32.0 * scale_f, base_y - 30.0 * scale_f,
				96.0 * scale_f, 64.0 * scale_f), false)
		return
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
	# Once the body bake has landed the live control only owes the wheels;
	# the baked texture rides at exactly the bus control's transform.
	_bus.set("wheels_only", _tex_bus_body != null)
	if _bus_body_texrect != null:
		_bus_body_texrect.size = _bus.size
		_bus_body_texrect.position = _bus.position
	# The signature deliberately EXCLUDES position and suspension: both are
	# transforms on the bus control, applied by the renderer for free, and
	# the body drawing is position-independent. Including them repainted the
	# whole vehicle for every sub-pixel camera move. The wheel angle is
	# quantized to ~0.05 rad steps - about a pixel at the tyre rim.
	var bus_sig := PackedFloat64Array([_bus.size.x, _bus.size.y,
		roundf(fposmod(bus_wheel_roll, TAU) / 0.05),
		float(absf(bus_speed_m_s) > 0.15), float(bus_braking)])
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

	if _cabin != null and is_instance_valid(_cabin) and _tex_bus_body == null:
		# The cabin is six bars and a few dozen edges, and its geometry only
		# changes when the bus actually moves. A signature keeps a stopped bus
		# from repainting its interior sixty times a second. (Skipped while
		# the baked composite carries the cabin.)
		# Positions quantized to half-pixels: the cabin is drawn in the
		# drawer's space, so sub-half-pixel camera drift between ticks
		# must not repaint the interior every frame.
		var cabin_sig := PackedFloat64Array([roundf(bus_x * 2.0) / 2.0,
			roundf(bus_y * 2.0) / 2.0, bx, body_w,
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
	var a_eff: float = 0.0 if absf(_lean_accel) < 0.25 else _lean_accel
	var lean: float = clampf(-a_eff * 0.075, -0.10, 0.45)
	# Presentation quanta: the figure re-tessellates ~90 primitives whenever
	# a pose float changes by ANY amount, and the smoothed lean wiggles
	# every tick from the raw accel measurement - on the low-end device
	# that repaint was the single largest remaining frame cost during a
	# run (measured: hiding the rider cut spike frames from ~130 ms to
	# ~35-50 ms). Snapping to 0.01 rad / 0.05 brace steps is far below
	# visibility at figure size and turns the repaint into an occasional
	# event. Physics values are untouched; this is figure pose only.
	fig.set("lean", snappedf(lean, 0.01))
	fig.set("brace", snappedf(clampf(absf(a_eff) * 0.22, 0.0, 0.9), 0.05))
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
