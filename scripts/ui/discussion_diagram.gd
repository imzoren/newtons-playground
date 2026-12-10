extends Control

## Page 1 illustration (section 20).
##
## A real scene rather than a labelled rectangle: the object, the thing it
## interacts with, and the paired action / reaction force arrows.
##
## kind: "disc_bus" | "disc_tire" | "disc_cart"
##
## ## A Discussion is not a copy of its simulation
##
## Each law's page 1 is the guided example for that law's concept, and it is
## built from the same objects as the lab beside it - but the two are not meant
## to be identical. The lab hands the learner sliders; the Discussion shows one
## scenario. So the bus here is the lab's bus and the road is the lab's road,
## while the worked content is the Discussion's own.
##
## ## The bus scenes are the First Law's world
##
## `disc_bus` (First Law) and `disc_tire` (Third Law) are both built from the
## SAME parts the First Law simulation renders with - `vehicle_renderer.gd` for
## the bus and `_draw_world()` below for the sky, skyline, verge and asphalt -
## so the two screens and the lab read as one world. The values come from
## `inertia_drawer.gd`; if one drifts, the Discussion and the lab stop matching,
## which is what the brief rules out.
##
## ## No skateboard
##
## The old Third Law scene was a student shoving a skateboard into a brick wall.
## It was removed rather than restyled: it was the only scene here with its own
## road, its own ground colour and its own vehicle proportions, so it could not
## be made to match the simulation without being rewritten anyway.

var kind: String = "disc_bus"
## 0..1 - how far into the push the scene is drawn.
var progress: float = 0.5

## The standing student. The SAME `passenger_art.gd` vector human the First Law
## bus carries and both labs use, posed with a hand on the cart handle.
var _figure: Control
## The bus. Only created for the two scenes that show the vehicle.
var _bus: Control
## The cutaway cabin for `disc_bus`: floor, overhead rail, seats. Sits above the
## bus artwork and below the passenger.
var _cabin: Control
## The passenger inside the cabin. A separate child from `_figure` because it
## has to be added AFTER the bus to be visible inside it, while the standing
## figure has to be added BEFORE, or it would cover the cart it is pushing.
var _passenger: Control

# ------------------------------------------------- Second Law cart physics
## The push this page applies, and what it has to move. Both are public so a
## different worked example can be posed without touching the drawing code.
##
## The acceleration is NOT tweened. It is computed as F / m every frame and the
## cart's position is integrated from it, so this page shows the same quantity
## the Second Law lab computes. Raise the mass or drop the force and the cart
## genuinely covers less ground, because the arithmetic changed - not because
## an animation curve was edited.
var cart_force_n: float = 75.0
var cart_mass_kg: float = 30.0

## How long the student leans in before the force lands, how long the force
## keeps acting, and how long the cart then coasts with F = 0.
##
## The cycle plays ONCE and holds on its result. It is a guided illustration of
## one scenario, not an ambient loop: a loop would have to snap the cart back to
## its start every few seconds, and a cart that teleports reads as a bug rather
## than as a demonstration. Re-entering the page replays it.
const CART_LEAN_T := 0.55
const CART_DRIVE_T := 2.30
const CART_COAST_T := 1.10

## Seconds since the page was shown.
var _cart_t: float = 0.0
## Solved from `_cart_t` every frame rather than accumulated, so a frozen page
## can be posed exactly. See `_step_cart`.
var _cart_a: float = 0.0
var _cart_v: float = 0.0
var _cart_d: float = 0.0

## The cart's real dimensions, in metres, copied from `force_drawer.gd` so this
## page's cart is the lab's cart at the lab's proportions. These are geometry,
## not physics: the simulation owns every number that changes.
const CART_W_M := 1.30
const CART_H_M := 0.44
const CART_TOP_M := 0.12
const CART_BOTTOM_M := -0.32
const WHEEL_R_M := 0.16

# --- First Law scene animation ------------------------------------------
## One clock drives everything, so the bus, the wheels, the road and the
## passenger can never drift out of step with each other.
## Phase lengths are deliberately uneven: the loop DWELLS on "stopped, passenger
## still moving", because that is the state the page exists to show.
const P_A := 0.90## rolling
const P_B := 0.60 ## braking
const P_C := 1.40 ## stopped, passenger displaced
const P_D := 0.55 ## pulling away again
const LOOP := P_A + P_B + P_C + P_D
## Road scroll per second at full speed, px. Also drives the parallax.
const SPEED_PX := 190.0


var _loop: float = 0.0
var _phase: String = "roll"
## 0..1 cruise fraction.
var _speed: float = 0.0
## Accumulated road scroll, px. Wrapped by the drawing, never reset.
var _travel: float = 0.0
var _wheel: float = 0.0
## 0..1 how far the passenger has slid forward relative to the bus.
var _slide: float = 0.0
var _lean: float = 0.0
var _brace: float = 0.0
var _recover: float = 0.0
## Frozen phase, for the text pages that carry a small still of this scene.
## Empty = play the loop.
var still_phase: String = ""
## Letterboxed mode for the small still on the text pages: the road moves up out
## of frame, the bus is drawn larger, and the labels are dropped. At thumbnail
## size a 12 px tag is taller than the bus it labels, which turned the strip
## into overlapping text.
var compact: bool = false

## Where the road surface sits. In compact mode almost all of the frame is bus.
func _ground(sz: Vector2) -> float:
	return sz.y * (0.94 if compact else 0.82)

## Force arrows queued by the current scene, handed to the overlay layer.
## Each entry is [from, dir, length, color, label].
var _arrows: Array = []
var _overlay: ArrowLayer
## Small object tags, e.g. which body an arrow acts on.
var _tags: Array = []
var _tag_layer: TagLayer

## Paints the force arrows above the figure.
##
## This has to be a real node rather than a `draw` signal handler: Godot only
## permits drawing on the node currently inside its own `_draw()`, so a
## handler on this diagram could not draw into a sibling's canvas item.
##
## An arrow entry is [from, dir, length, color, label] or, when the sixth
## element is present, [from, dir, length, color, label, label_on_left].
class ArrowLayer extends Control:
	var arrows: Array = []
	var host: Node = null

	func _draw() -> void:
		for a in arrows:
			if a.size() >= 6:
				# `force_arrow` always centres its label on the shaft midpoint.
				# That is right for a horizontal arrow, but for a vertical one it
				# runs the text straight through the shaft, so a vertical force
				# draws a bare arrow here and sets its label out to one side.
				RefUI.force_arrow(self, a[0], a[1], a[2], a[3], "")
				_side_label(a[0] + a[1] * (a[2] * 0.52), a[4], a[3], a[5])
			else:
				RefUI.force_arrow(self, a[0], a[1], a[2], a[3], a[4])

	## Magnitude text beside a vertical shaft, in the same face, size and colour
	## `force_arrow` would have used, nudged clear of the 4px shaft.
	func _side_label(mid: Vector2, text: String, col: Color, on_left: bool) -> void:
		var font := ThemeFactory.font(&"black")
		var fs := 15
		var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var x: float = mid.x - 8.0 - w if on_left else mid.x + 8.0
		draw_string(font, Vector2(x, mid.y + 5.0), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)

## Second overlay for the small object tags, drawn after the arrows so a label
## is never hidden behind a shaft.
class TagLayer extends Control:
	var tags: Array = []

	func _draw() -> void:
		var font := ThemeFactory.font(&"black")
		for t in tags:
			var at: Vector2 = t[0]
			var text: String = t[1]
			var col: Color = t[2]
			var fs: int = t[3]
			var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var h: float = float(fs) + 4.0
			# A plate behind the text, so it stays readable over sky, tarmac or
			# the bus itself.
			var r := Rect2(at.x - w * 0.5, at.y - h, w + 12.0, h)
			draw_rect(r, Color(0.05, 0.08, 0.16, 0.82))
			draw_rect(r, col, false, 2.0)
			draw_string(font, Vector2(at.x - w * 0.5 + 6.0, at.y - 5.0), text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(kind == "disc_bus" or kind == "disc_cart")

	# The articulated figure and the bus are only built for the scenes that use
	# them. The tire scene has neither: it is a close study of one tire against
	# the road, and a passenger standing in the bus would only clutter the one
	# thing the page exists to show.
	if _wants_figure():
		# The shared 2D vector human - the First Law benchmark - NOT a 3D rig.
		# It is the same figure the labs and the quizzes stand next to their
		# carts, so a student on this page and a student in the lab are one
		# character drawn once.
		_figure = preload("res://scripts/ui/passenger_art.gd").new()
		_figure.name = "Student"
		_figure.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_figure)
	if _wants_bus():
		_bus = preload("res://scripts/ui/vehicle_renderer.gd").new()
		_bus.set("kind", "bus")
		_bus.name = "BusArt"
		_bus.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_bus)
	# The bus interior and the passenger both have to sit ABOVE the bus artwork
	# and BELOW the arrow overlay, so they are added in that order.
	if kind == "disc_bus":
		_cabin = preload("res://scripts/ui/bus_cabin.gd").new()
		_cabin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_cabin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(_cabin)
		_passenger = preload("res://scripts/ui/passenger_art.gd").new()
		_passenger.name = "Passenger"
		_passenger.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_passenger)

	# The overlays go LAST, above the scene. They used to be added first, which
	# put them underneath the bus: the reaction arrow sits at hub height, so it
	# was drawn on the road surface and then completely hidden by the bus body.
	_overlay = ArrowLayer.new()
	_overlay.host = self
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_overlay)
	_tag_layer = TagLayer.new()
	_tag_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_tag_layer)

func _wants_figure() -> bool:
	return kind == "disc_cart"

func _wants_bus() -> bool:
	return kind == "disc_tire" or kind == "disc_bus"

## The First Law bus scene and the Second Law cart scene animate. The tire scene
## is a static diagram, and a tire that looped would be noise.
##
## `still_phase` parks the clock on one phase instead, for the text pages that
## carry a small still of this scene: the page then shows exactly the moment it
## is talking about, and never animates behind the reading.
func _process(delta: float) -> void:
	if size.x <= 0.0:
		return
	if kind == "disc_cart":
		_step_cart(delta)
		_place_figure(size, _ground(size))
		queue_redraw()
		return
	if kind != "disc_bus":
		return
	if not still_phase.is_empty():
		_loop = _phase_start(still_phase)
		_apply_still()
		_sync_actors()
		queue_redraw()
		return
	_loop = fposmod(_loop + delta, LOOP)
	_advance()
	_sync_actors()
	queue_redraw()

## Integrates the Second Law push: the student leans in, then F acts for
## `CART_DRIVE_T`, then the cart coasts with F = 0.
##
## Solved in CLOSED FORM rather than accumulated frame by frame. Two reasons,
## both practical: a frozen page can be posed at any instant exactly, with no
## warm-up and no drift, and the cart's position cannot depend on the frame rate
## the device happened to run at. The terms are the real ones - v = F/m * t under
## the force, distance its integral - so the ground the cart covers is a
## consequence of the numbers on the page rather than a figure chosen to look
## right.
##
## Holding on the final frame rather than looping is deliberate; see the note on
## the timing constants.
func _step_cart(delta: float) -> void:
	if still_phase.is_empty():
		if _cart_t < CART_LEAN_T + CART_DRIVE_T + CART_COAST_T:
			_cart_t = minf(_cart_t + delta, CART_LEAN_T + CART_DRIVE_T + CART_COAST_T)
	else:
		# Park on the moment the text pages are talking about.
		_cart_t = CART_LEAN_T + CART_DRIVE_T * 0.45

	# Time spent in each phase, clipped so a phase that has not started yet
	# contributes nothing.
	var under_force: float = clampf(_cart_t - CART_LEAN_T, 0.0, CART_DRIVE_T)
	var coasting: float = maxf(_cart_t - CART_LEAN_T - CART_DRIVE_T, 0.0)
	var a: float = cart_force_n / maxf(cart_mass_kg, 0.001)
	_cart_a = a
	_cart_v = a * under_force
	_cart_d = 0.5 * a * under_force * under_force + _cart_v * coasting

## The value of `_loop` at the START of a phase, so a still parks there.
func _phase_start(p: String) -> float:
	match p:
		"roll":
			return 0.0
		"brake":
			return P_A
		"stop":
			return P_A + P_B + P_C * 0.55
		"go":
			return P_A + P_B + P_C
	return 0.0

## Snap the animated values to a representative frame of `still_phase`, so a
## frozen page shows a settled pose rather than a half-finished tween.
func _apply_still() -> void:
	match still_phase:
		"roll":
			_speed = 1.0
			_slide = 0.0
			_lean = 0.02
			_brace = 0.0
		"brake":
			_speed = 0.55
			_slide = 0.55
			_lean = 0.34
			_brace = 0.85
		"stop":
			_speed = 0.0
			_slide = 1.0
			_lean = 0.13
			_brace = 0.45
		_:
			_speed = 0.75
			_slide = 0.30
			_lean = -0.06
			_brace = 0.20
	_recover = clampf(-_lean, 0.0, 1.0)

## Walks the four phases and derives every animated value from one clock.
##
## The loop is the LESSON, not decoration, so it never cuts. It ends the way it
## starts: the bus accelerates away again, which throws the passenger BACK
## toward their original mark - the same inertia, in the other direction. That
## makes the loop seamless with no reset frame and no visible pop.
##
## Forward is +X everywhere: the lab accelerates the bus on +X
## (`lab_bus.apply_horizontal_forces`), so "forward" on this page is right, and
## the passenger sliding forward on screen is the same direction they really
## travel.
func _advance() -> void:
	var t: float = _loop
	var u: float = clampf(t / P_A, 0.0, 1.0)
	if t < P_A:
		# A - rolling. Cruise, wheels and road at full speed.
		_phase = "roll"
		_speed = lerpf(0.55, 1.0, smoothstep(0.0, 1.0, u))
		_travel += _speed * delta_equiv(t, 0.0, P_A)
		_slide = lerpf(_slide, 0.0, minf(1.0, delta_equiv(t, 0.0, P_A) * 4.0))
		_lean = lerpf(_lean, 0.02, minf(1.0, delta_equiv(t, 0.0, P_A) * 4.0))
		_brace = lerpf(_brace, 0.0, minf(1.0, delta_equiv(t, 0.0, P_A) * 4.0))
	elif t < P_A + P_B:
		# B - braking. Speed falls away and the passenger keeps theirs.
		_phase = "brake"
		var u2: float = (t - P_A) / P_B
		_speed = lerpf(1.0, 0.06, smoothstep(0.0, 1.0, u2))
		_travel += _speed * delta_equiv(t, P_A, P_A + P_B)
		_slide = lerpf(_slide, 1.0, minf(1.0, delta_equiv(t, P_A, P_A + P_B) * 3.0))
		_lean = lerpf(_lean, 0.40, minf(1.0, delta_equiv(t, P_A, P_A + P_B) * 5.0))
		_brace = lerpf(_brace, 1.0, minf(1.0, delta_equiv(t, P_A, P_A + P_B) * 5.0))
	elif t < P_A + P_B + P_C:
		# C - stopped. The bus is still; the passenger is not. Held, because
		# this is the frame the page is actually about.
		_phase = "stop"
		_speed = 0.0
		_slide = lerpf(_slide, 1.0, minf(1.0, delta_equiv(t, P_A + P_B, P_A + P_B + P_C) * 3.0))
		_lean = lerpf(_lean, 0.13, minf(1.0, delta_equiv(t, P_A + P_B, P_A + P_B + P_C) * 3.0))
		_brace = lerpf(_brace, 0.45, minf(1.0, delta_equiv(t, P_A + P_B, P_A + P_B + P_C) * 3.0))
	else:
		# D - pulling away. The bus accelerates, so the passenger slides back.
		_phase = "go"
		var u4: float = (t - P_A - P_B - P_C) / P_D
		_speed = lerpf(0.0, 1.0, smoothstep(0.0, 1.0, u4))
		_travel += _speed * delta_equiv(t, P_A + P_B + P_C, LOOP)
		_slide = lerpf(_slide, 0.0, minf(1.0, delta_equiv(t, P_A + P_B + P_C, LOOP) * 3.0))
		_lean = lerpf(_lean, -0.10, minf(1.0, delta_equiv(t, P_A + P_B + P_C, LOOP) * 4.0))
		_brace = lerpf(_brace, 0.0, minf(1.0, delta_equiv(t, P_A + P_B + P_C, LOOP) * 4.0))
	_recover = clampf(-_lean, 0.0, 1.0)
	_wheel = fposmod(_wheel + _speed * SPEED_PX, TAU)

## Seconds of wall time represented by the slice of the loop that has just been
## entered. Used to advance travel and to relax the pose toward its target.
func delta_equiv(t: float, t0: float, t1: float) -> float:
	return clampf(t - t0, 0.0, t1 - t0)

## Pushes the derived pose onto the child nodes. The cabin, the bus and the
## passenger are separate nodes so they can be ordered against each other; this
## is the one place that knows their geometry.
func _sync_actors() -> void:
	var sz: Vector2 = size
	var ground: float = _ground(sz)
	var g := _bus_geom(sz, ground)
	var floor_y: float = g.bus_y + g.floor_y
	# The passenger slides along the floor, toward the front of the bus.
	var travel: float = g.body_w * 0.30 * _slide
	var px: float = g.bus_x + g.bx + g.body_w * 0.34 + travel
	var fig_h: float = g.body_h * 0.545
	if _passenger != null and is_instance_valid(_passenger):
		_passenger.size = Vector2(fig_h * 0.52, fig_h)
		var pos := Vector2(px, floor_y - fig_h)
		_passenger.position = pos
		_passenger.set("lean", _lean)
		_passenger.set("brace", _brace)
		_passenger.set("recover", _recover)
		# The rail is drawn by the CABIN, in diagram space; the passenger draws
		# itself in its own control space. Handing over the unconverted point
		# aimed the arm at a spot ~700 px away and dragged a tapered limb right
		# across the screen, so the grip point is given in the passenger's own
		# coordinates, just above and ahead of the shoulder.
		_passenger.set("rail_point", Vector2(fig_h * 0.46, fig_h * 0.15))
		_passenger.set("reach", 1.0)
		_passenger.queue_redraw()
	if _bus != null and is_instance_valid(_bus):
		_bus.set("_wheel_angle", _wheel)
		_bus.set("braking", _phase == "brake" or _phase == "stop")
		_bus.set("moving", _speed > 0.04)
	if _cabin != null and is_instance_valid(_cabin):
		_cabin.geom = g
		_cabin.slide = _slide
		_cabin.queue_redraw()

## Everything the scene needs to know about where the bus is, in ONE place, so
## the bus node, the cabin, the passenger and the arrows cannot disagree.
func _bus_geom(sz: Vector2, ground: float) -> Dictionary:
	var h_px: float = sz.y * (0.60 if compact else 0.46)
	var art_h: float = h_px / 0.62 / 1.24
	var art_w: float = art_h * 2.64
	var bus_x: float = sz.x * 0.50 - art_w * 0.5
	var bus_y: float = ground - art_h * 1.0044
	var body_w: float = art_w * 0.86
	var body_h: float = art_h * 0.62
	var bx: float = (art_w - body_w) * 0.5
	var by: float = (art_h - body_h) * 0.62
	return {
		"art_h": art_h, "art_w": art_w, "bus_x": bus_x, "bus_y": bus_y,
		"body_w": body_w, "body_h": body_h, "bx": bx, "by": by,
		# Cutaway opening: starts at the renderer's own glass line so the shared
		# bus still frames it, and runs down to a floor the passenger can stand
		# on. Interior height / body height = 0.61, close to a real bus.
		"glass_y": by + body_h * 0.255,
		"floor_y": by + body_h * 0.865,
		# The rail sits at 0.465 * body_h above the floor, which is where the
		# passenger's gripping hand lands (fig_h * 0.15 measured down from the
		# top of a fig_h * 0.545 figure). For a bus this size that is about
		# 1.42 m - a real handrail height, and the hand meets the bar rather than
		# floating near it.
		"rail_y": by + body_h * 0.400,
	}

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	_arrows.clear()
	_tags.clear()
	var ground: float = _ground(sz)
	match kind:
		"disc_cart":
			_scene_cart(sz, ground)
		"disc_bus":
			_scene_bus(sz, ground)
		_:
			_scene_tire(sz, ground)
	_place_figure(sz, ground)
	if _overlay != null and is_instance_valid(_overlay):
		_overlay.arrows = _arrows
		_overlay.queue_redraw()
	if _tag_layer != null and is_instance_valid(_tag_layer):
		_tag_layer.tags = _tags
		_tag_layer.queue_redraw()

## Where the student stands and how they are posed.
##
## `passenger_art.gd` puts its soles on the control's BOTTOM edge and solves the
## legs back to fixed ankle points, so the figure is placed by its height alone:
## there is no separate foot line to measure, and leaning the torso forward can
## never lift a shoe off the road.
func _place_figure(sz: Vector2, ground: float) -> void:
	if _figure == null or not is_instance_valid(_figure):
		return
	var g := _cart_geom(sz, ground)
	var fig_h: float = g["fig_h"]
	_figure.size = Vector2(fig_h * 0.52, fig_h)
	_figure.position = Vector2(float(g["fig_x"]) - _figure.size.x * 0.5,
		ground - fig_h)
	_figure.set("facing", 1.0)
	# How hard the student is leaning in. It ramps over CART_LEAN_T and then
	# holds, so the pose leads the cart rather than reacting to it.
	var effort: float = clampf(_cart_t / CART_LEAN_T, 0.0, 1.0)
	_figure.set("lean", 0.34 * effort)
	_figure.set("brace", effort)
	_figure.set("reach", 0.0)
	_figure.set("recover", 0.0)
	_figure.set("rail_point", Vector2.ZERO)
	# The near hand meets the cart's push handle, in the FIGURE's own
	# coordinates, because that is the space the pose is solved in.
	var handle: Vector2 = LabProps.handle_point(float(g["cart_cx"]),
		float(g["cart_body_top"]), float(g["cart_w"]), float(g["cart_h"]))
	var local: Vector2 = handle - _figure.position
	_figure.set("push_point", Vector2(
		clampf(local.x, fig_h * 0.16, fig_h * 0.50),
		clampf(local.y, fig_h * 0.30, fig_h * 0.80)))
	_figure.queue_redraw()

## The Second Law cart's geometry in one place, so the student, the cart and the
## arrow cannot disagree about where any of them are.
##
## Sized off a 1.66 m student at the same metres-to-pixels ratio the Second Law
## lab uses, so the person and the cart on this page are the same size as the
## person and the cart beside it in the lab.
func _cart_geom(sz: Vector2, ground: float) -> Dictionary:
	var fig_h: float = clampf(sz.y * 0.46, 24.0, sz.y)
	var px_per_m: float = fig_h / 1.66
	var cart_w: float = CART_W_M * px_per_m
	var cart_h: float = CART_H_M * px_per_m
	# The cart starts a little ahead of centre and is drawn where the physics
	# actually put it, so it can never be somewhere the numbers disagree with.
	var start_cx: float = sz.x * 0.62
	var cart_cx: float = start_cx + _cart_d * px_per_m
	return {
		"fig_h": fig_h,
		"px_per_m": px_per_m,
		"fig_x": cart_cx - cart_w * 0.5 - fig_h * 0.26,
		"cart_cx": cart_cx,
		"cart_w": cart_w,
		"cart_h": cart_h,
		# The chassis top sits above the road by the cart's own offsets, so the
		# wheels meet the road at the contact line instead of hovering.
		"cart_body_top": ground - (CART_TOP_M - CART_BOTTOM_M) * px_per_m,
		"wheel_r": WHEEL_R_M * px_per_m,
	}

# ------------------------------------------------------------------ scenes

## The First Law lab's world: grass verge, asphalt, lane markings, graded sky
## and a low skyline.
##
## Shared by `disc_bus` and `disc_tire` so the two bus scenes are the same place
## rather than two lookalikes, and so both stay honest to `inertia_drawer.gd`,
## which paints the identical bands in the identical colours.
func _draw_world(sz: Vector2, ground: float) -> void:
	# --- road band, same palette and structure as inertia_drawer -----------
	draw_rect(Rect2(0.0, ground - sz.y * 0.030, sz.x, sz.y * 0.030), Color("7FB77E"))
	draw_rect(Rect2(0.0, ground - sz.y * 0.030, sz.x, 3.0), Color("5E9A60"))
	draw_rect(Rect2(0.0, ground, sz.x, sz.y - ground), Color("2E3648"))
	draw_rect(Rect2(0.0, ground, sz.x, 4.0), Color("5A6A88"))
	# Lane dashes, in the same three-metre rhythm as the simulation road.
	var dash: float = sz.x * 0.09
	var gap: float = sz.x * 0.07
	var x: float = -fposmod(travel_px(), dash + gap)
	while x < sz.x:
		draw_rect(Rect2(x, ground + sz.y * 0.075, dash, 4.0),
			Color(0.96, 0.96, 0.92, 0.72))
		x += dash + gap

	# --- sky, so the bus is not floating on a flat plate ---------------
	var top: float = ground - sz.y * 0.030
	var strips := 12
	for i in strips:
		var t: float = float(i) / float(strips - 1)
		draw_rect(Rect2(0.0, top * float(i) / float(strips), sz.x,
			top / float(strips) + 1.0),
			ThemeFactory.COLORS["pale_600"].lerp(
				ThemeFactory.COLORS["pale_500"], t))
	# A low, soft skyline: enough to place the bus in a place, not enough to
	# compete with the force arrows. It starts on-canvas, so there is no slab
	# hanging off the left edge.
	#
	# Parallaxed at three depths against the same travelled distance as the road,
	# so the bus reads as the thing that is moving rather than a flat backdrop.
	# Each layer is generated one step WIDER than the canvas and scrolled by its
	# own fraction of `travel_px()`, which is what makes the wrap seamless: the
	# blocks repeat on a period that divides the scroll exactly.
	var horizon: float = top
	var road_scroll: float = travel_px()
	for layer in [
		{"speed": 0.055, "col": Color("C7D8E8"), "min_w": sz.x * 0.085, "seed": 3},
		{"speed": 0.115, "col": Color("AFC6DA"), "min_w": sz.x * 0.105, "seed": 11},
	]:
		var spd: float = float(layer["speed"])
		var min_w: float = float(layer["min_w"])
		var step: float = min_w * 1.75
		var off: float = fposmod(road_scroll * spd, step)
		var seed: int = int(layer["seed"])
		var bx: float = -step - off
		while bx < sz.x + step:
			var h: float = sz.y * (0.045 + 0.045 * fposmod(
				sin(float(seed) * 12.9898) * 43758.5453, 1.0))
			draw_rect(Rect2(bx, horizon - h, min_w * (0.8 + 0.4 * fposmod(
				sin(float(seed) * 78.233) * 12345.6789, 1.0)), h),
				layer["col"])
			bx += step
			seed += 1

## FIRST LAW: the lab's bus, mid-brake, with the rider still going.
##
## This is the same scenario the simulation runs - `sim_first.gd` starts the bus
## at 5.5 m, sends it to the 30 m barrier and puts the passenger 2.2 m BEHIND the
## origin precisely so there is room ahead of them to slide into. Forward in that
## lab is +X, and the passenger keeps their old velocity when the bus sheds it, so
## the rider travels toward +X relative to a bus that is slowing. That is the
## whole lesson, so the arrow on this page points the same way the rider really
## moves.
##
## Nothing here is numbered. The braking force, the deceleration and the floor
## grip all live in the simulation, where the learner can change them; a figure
## on this page would be a number the scenario never established.
func _scene_bus(sz: Vector2, ground: float) -> void:
	_draw_world(sz, ground)

	var g := _bus_geom(sz, ground)
	var bus_x: float = float(g["bus_x"])
	var bus_y: float = float(g["bus_y"])
	var art_h: float = float(g["art_h"])
	var art_w: float = float(g["art_w"])
	var body_w: float = float(g["body_w"])
	var by: float = float(g["by"])
	var floor_y: float = bus_y + float(g["floor_y"])
	var rail_y: float = bus_y + float(g["rail_y"])
	var glass_y: float = bus_y + float(g["glass_y"])

	if _bus != null and is_instance_valid(_bus):
		_bus.size = Vector2(art_w, art_h)
		_bus.position = Vector2(bus_x, bus_y)
		_bus.queue_redraw()
	# The animation owns the bus state; this call is what puts the first frame
	# on screen before the first `_process` tick.
	_sync_actors()

	# --- motion cues ----------------------------------------------------
	# Kept small and out of the cabin: nothing here may cover the passenger,
	# because the passenger is the thing the page is about.
	#
	# In compact mode the labels are dropped entirely. A tag is ~12 px of text
	# with a plate around it; on the text pages' still the whole bus is about
	# 50 px tall, so the labels were taller than their subject and overlapped
	# each other into an unreadable smudge.
	var show_tags: bool = not compact and sz.y >= 150.0
	var top_y: float = bus_y + by - sz.y * 0.052
	var bx: float = bus_x + float(g["bx"])
	if _phase == "brake" or _phase == "stop":
		# Braking: the road arrow shrinks back, which is what deceleration looks
		# like from outside the bus.
		_arrows.append([
			Vector2(bx + body_w * 0.06, top_y), Vector2(1.0, 0.0),
			maxf(body_w * 0.05, body_w * 0.20 * _speed),
			ThemeFactory.COLORS["orange_400"], ""])
		if show_tags:
			_tags.append([Vector2(bx + body_w * 0.10, top_y - sz.y * 0.026),
				"BRAKING", ThemeFactory.COLORS["coral_300"], int(12.0)])
	else:
		# Rolling: the bus's own forward motion, above the roof.
		_arrows.append([
			Vector2(bx + body_w * 0.06, top_y), Vector2(1.0, 0.0),
			body_w * 0.20 * maxf(_speed, 0.35),
			ThemeFactory.COLORS["teal_600"], ""])
		if show_tags:
			_tags.append([Vector2(bx + body_w * 0.16, top_y - sz.y * 0.026),
				"bus moving forward", ThemeFactory.COLORS["teal_600"], int(12.0)])

	# The passenger's own motion, only once they are actually sliding. Drawn
	# ahead of them inside the cabin, where there is always floor to slide into,
	# and it fades in with the slide so it never claims they moved while they
	# were standing still.
	var glide: float = minf(sz.x * 0.13, 96.0)
	var from_x: float = _passenger_x(g, _slide) + body_w * 0.085
	var at: Vector2 = Vector2(from_x, floor_y - (floor_y - glass_y) * 0.34)
	if _slide > 0.04:
		_arrows.append([at, Vector2(1.0, 0.0), glide * _slide,
			ThemeFactory.COLORS["blue_500"], ""])
		# Kept inside the opening. Above the roofline it collided with the
		# destination strip and read as a label on the bus rather than on the
		# passenger.
		if show_tags:
			_tags.append([Vector2(from_x + glide * _slide * 0.5,
				glass_y + (floor_y - glass_y) * 0.16),
				"keeps going forward", ThemeFactory.COLORS["blue_300"], int(11.0)])

## Where the passenger's centre sits, in diagram space, for a given slide.
func _passenger_x(g: Dictionary, slide: float) -> float:
	return float(g["bus_x"]) + float(g["bx"]) + float(g["body_w"]) * 0.34 \
		+ float(g["body_w"]) * 0.30 * slide

## THIRD LAW: a bus tire driving on a road, with the action/reaction pair drawn
## ON the two bodies it acts on.
##
## Physics accuracy is the whole point of this scene, so the two arrows are
## never drawn as a pair on one object:
##
##   the ACTION arrow sits ON THE ROAD at the contact patch and points
##   BACKWARD - that is the force the tire exerts on the road;
##
##   the REACTION arrow sits ON THE TIRE at hub height and points FORWARD -
##   that is the force the road exerts on the tire.
##
## Equal length, opposite direction, different heights - so the eye reads three
## separate facts at once instead of one balanced-looking blob.
func _scene_tire(sz: Vector2, ground: float) -> void:
	_draw_world(sz, ground)

	# --- the bus --------------------------------------------------------
	# Sized and seated by its WHEELS, using the same layout fractions the
	# shared renderer uses, so the tyres touch the road instead of hovering.
	var h_px: float = sz.y * 0.40
	var art_h: float = h_px / 0.62 / 1.24
	var art_w: float = art_h * 2.64
	var cx: float = sz.x * 0.54
	if _bus != null and is_instance_valid(_bus):
		_bus.size = Vector2(art_w, art_h)
		_bus.position = Vector2(cx - art_w * 0.5, ground - art_h * 1.0044)
		_bus.queue_redraw()

	# The renderer's wheels sit at 24% and 76% of the drawn body width. The rear
	# one is the subject of the page, so its x is computed from the same
	# fractions the renderer uses rather than eyeballed - if the renderer ever
	# changes, the arrows follow it instead of drifting off the tyre.
	var body_w: float = art_w * 0.86
	var body_x: float = cx - body_w * 0.5
	var rear_x: float = body_x + body_w * 0.24

	# No extra contact patch is drawn here: the shared renderer already casts
	# one from its own measured wheel contact line. Adding a second here was
	# both redundant and invisible - this `_draw()` is beneath the bus child, so
	# it was covered by the very vehicle it was meant to ground.

	# --- the action/reaction pair ---------------------------------------
	# Both arrows sit in the contact zone, one just above the road line and one
	# just below it, pointing opposite ways. Earlier the reaction arrow was
	# placed at true hub height, which put it across the middle of the bus body:
	# the arrow was visible but it read as a force on the bodywork rather than on
	# the tire it actually acts on.
	var short: float = minf(sz.x * 0.17, 130.0)
	var left_x: float = rear_x - body_w * 0.03

	# REACTION: the ROAD pushes the TIRE forward. On the wheel, just above the
	# contact line, pointing the way the bus is travelling.
	_arrows.append([
		Vector2(left_x + body_w * 0.09, ground - sz.y * 0.016), Vector2(1.0, 0.0),
		short, ThemeFactory.COLORS["blue_500"], "120 N"])
	_tags.append([Vector2(left_x + body_w * 0.09 + short * 0.5, ground - sz.y * 0.098),
		"on TIRE", ThemeFactory.COLORS["blue_300"], int(12.0)])

	# ACTION: the tire pushes the ROAD backward. On the tarmac just below the
	# contact line, pointing away from the bus.
	_arrows.append([
		Vector2(left_x, ground + sz.y * 0.046), Vector2(-1.0, 0.0),
		short, ThemeFactory.COLORS["coral_500"], "120 N"])
	_tags.append([Vector2(left_x - short * 0.5, ground + sz.y * 0.128),
		"on ROAD", ThemeFactory.COLORS["coral_300"], int(12.0)])

## How far the road has been travelled, px. The tire scene is a static diagram,
## so this stays 0 there; the First Law scene animates it, which is what scrolls
## the lane markings and parallaxes the skyline.
func travel_px() -> float:
	return _travel

## SECOND LAW: a student pushing a loaded cart along the lab's own road, with
## the push arrow on the cart.
##
## The road is `LabScenery` and the cart is `LabProps` - the same two the
## Second Law lab and its quiz panels draw with. That is the point: the student,
## the cart and the ground on this page are the ones the learner meets in the
## lab, at the same size, so the page reads as the same place rather than as an
## illustration of it.
##
## The cart's position comes from `a = F / m`, integrated in `_step_cart`, so
## the push it covers is the arithmetic rather than an animation curve. The three
## numbers are shown together for the same reason: F, m and a are only a
## relationship while all three are on screen.
func _scene_cart(sz: Vector2, ground: float) -> void:
	var px_per_m: float = _cart_geom(sz, ground)["px_per_m"]
	LabScenery.draw_world(self, sz, ground, 0.0, px_per_m, {
		"show_clouds": true, "show_dashes": true,
	})

	var g := _cart_geom(sz, ground)
	var cart_cx: float = float(g["cart_cx"])
	var cart_w: float = float(g["cart_w"])
	var cart_h: float = float(g["cart_h"])
	# The wheel angle is distance over radius, so the wheels turn because the
	# cart moved - they are not spun on a timer next to it.
	var roll: float = _cart_d * px_per_m / maxf(float(g["wheel_r"]), 1.0)
	LabProps.draw_cart(self, cart_cx, ground, cart_w, cart_h, roll, 2)

	# --- the push --------------------------------------------------------
	# The arrow sits on the student's hands, along the push, and is drawn only
	# while the force is actually being applied. An arrow that stayed up after
	# the push ended would contradict the coasting cart beside it.
	var pushing: bool = _cart_t >= CART_LEAN_T \
			and _cart_t < CART_LEAN_T + CART_DRIVE_T
	if pushing:
		var y: float = ground - cart_h - sz.y * 0.16
		_arrows.append([
			Vector2(float(g["fig_x"]) + cart_w * 0.10, y), Vector2(1.0, 0.0),
			sz.x * 0.17, ThemeFactory.COLORS["coral_500"], "%d N" % int(cart_force_n)])
		_tags.append([Vector2(float(g["fig_x"]) + cart_w * 0.20, y - sz.y * 0.045),
			"push", ThemeFactory.COLORS["coral_300"], int(12.0)])

	# --- F, m and a together --------------------------------------------
	# F = m x a is the whole law. Showing the two numbers the learner can change
	# without the result makes the relationship something they can check rather
	# than a formula to memorise.
	var plate := Vector2(sz.x * 0.50, ground + sz.y * 0.075)
	var font := ThemeFactory.font(&"black")
	_tag_layer_plate("%d N  /  %d kg  =  %.1f m/s2"
			% [int(cart_force_n), int(cart_mass_kg), _cart_a], plate, font)

## A centred plate of text on the road, for the F / m = a readout.
##
## Drawn here rather than queued as a tag because it sits below the road line,
## where the tag layer's "plate sits above its anchor" rule would put it up in
## the sky.
func _tag_layer_plate(text: String, centre: Vector2, font: Font) -> void:
	var fs: int = 15
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var h: float = float(fs) + 10.0
	var r := Rect2(centre.x - w * 0.5 - 8.0, centre.y - h * 0.5, w + 16.0, h)
	draw_rect(r, Color(0.05, 0.08, 0.16, 0.86))
	draw_rect(r, ThemeFactory.COLORS["orange_400"], false, 2.0)
	draw_string(font, Vector2(centre.x - w * 0.5, centre.y + float(fs) * 0.36), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["white"])

