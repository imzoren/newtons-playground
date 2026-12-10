extends Control

## Second Law stage: STUDENT + CART + GROUND, drawn in PIXEL space.
##
## =========================================================================
## WHAT CHANGED AND WHY
## =========================================================================
##
## This used to paint flat lane bands on a flat blue rectangle: two coloured
## boxes with two circles for wheels, no student, no sky, no road. Beside the
## First Law lab - which has a real bus on a real road under a real sky - it read
## as a worksheet diagram that happened to move.
##
## So it now asks `LabScenery` for the ground and `LabProps` for the cart, which
## is the same code the First Law stage's colours and parallax come from, and it
## puts the SAME human (`passenger_art.gd`) behind each cart. One world, three
## labs.
##
## =========================================================================
## IT IS NOT THE PHYSICS
## =========================================================================
##
## The carts are real `RigidBody2D`s in the metre-scaled world (`lab_cart.gd`).
## They report their position, their wheel roll and how much cargo they carry;
## this file paints those numbers and computes nothing. The force arrow's length
## comes from the same `force_n` the solver is being handed, so the picture
## cannot claim a push the cart is not receiving.

## Lane count drawn in the workspace.
var lanes: int = 2
## Road surface y in THIS control's pixels, supplied by the lab world so the
## marks cannot drift from the colliders.
##
## The first real value is also what makes placement possible: the initial
## layout pass gives this control a size but no road line, so the `resized`
## handler cannot seat the students yet. See `refresh_layout`.
var road_y_px: float = 0.0:
	set(value):
		if road_y_px == value:
			return
		road_y_px = value
		refresh_layout()
		queue_redraw()
## Pixels per metre, from LabUnits via the lab.
var px_per_m: float = 26.0
## Cart positions along x, in metres, straight from the rigid bodies.
var cart_positions_m: Array[float] = [0.0, 0.0]
## Applied force per cart, N. Drives the arrow's length, so the arrow can never
## claim a force the solver is not receiving.
var cart_forces_n: Array[float] = [0.0, 0.0]
## Accumulated wheel rotation per cart, radians, theta = s / r from each body's
## own displacement.
var cart_wheel_roll: Array[float] = [0.0, 0.0]
## Cargo blocks drawn per cart.
var cart_cargo_blocks: Array[int] = [0, 0]
## Per-trial total mass, kg, for the plate above each cart. The lab pushes the
## cart's own mass here, so the number painted on the cart is the mass the
## solver is using - chassis plus whatever is in the tray.
var cart_readout_mass_kg: Array[float] = [0.0, 0.0]
## Metres of road drawn.
var span_m: float = 20.0
## The shared follow camera's position, metres, and its world scale. Pushed by
## the lab every tick; this node never derives them.
var cam_x_m: float = 0.0
var zoom: float = 1.0
## True while the learner is holding PUSH. The student's lean and the push
## arrows come from this and from the real force, never from a timer.
var pushing: bool = false

## World scale after the camera's zoom.
func _view_ppm() -> float:
	return px_per_m * zoom

## World metres to stage pixels, through the camera.
func _sx(x_m: float) -> float:
	return (x_m - cam_x_m) * _view_ppm()

## The camera's position in zoomed pixels, for the parallax layers.
func _cam_px() -> float:
	return cam_x_m * _view_ppm()

## Cart geometry, in metres, mirroring lab_cart.gd's constants.
const CART_W_M := 1.30
const CART_H_M := 0.44
const CART_TOP_M := 0.12
const CART_BOTTOM_M := -0.32
const WHEEL_R_M := 0.16
const WHEELBASE_M := 0.62
## Finish line, m. Same number the lab declares as the finish.
const FINISH_M := 15.0
## Grass verge height, as a fraction of the stage. First Law's value.
const VERGE_H_FRAC := 0.030
## Where each trial's start line is, m. Two carts on ONE road, so they are
## staggered along it rather than put on separate lanes.
const START_M := [2.4, 8.6]

## The students, one per trial. Real children, positioned from the cart they are
## pushing - the same figure the First Law bus carries.
var _students: Array[Control] = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in lanes:
		var s: Control = preload("res://scripts/ui/passenger_art.gd").new()
		s.name = "Student%d" % i
		s.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(s)
		_students.append(s)
	# Placement is a layout step, not a painting step - see `refresh_layout`.
	resized.connect(refresh_layout)

## Seats each student behind their cart, both feet on the road, near hand on the
## handle.
##
## ## Why this is NOT called from `_draw()`
##
## It was the first thing `_draw()` did, for every lane, on every repaint. Each
## call writes `size` and `position` on a child Control from inside the parent's
## draw pass, which marks that child dirty again for the next frame, so the two
## student figures were re-tessellated on every frame for a pair of poses that
## only change while PUSH is held. The lab now calls this after it has pushed
## that tick's values in, and on resize; `_draw()` only paints.
func refresh_layout() -> void:
	var sz: Vector2 = size
	var gy: float = road_y_px
	if sz.x <= 0.0 or sz.y <= 0.0 or gy <= 0.0:
		return
	for i in _students.size():
		_place_student(sz, gy, i)

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	var gy: float = road_y_px
	if gy <= 0.0:
		return

	# --- the ground, from the same painter First Law uses -----------------
	# One asphalt band with real lane markings, because both carts are on ONE
	# road: two horizontal lanes would need two colliders and would stop the
	# scene reading as a single continuous surface. The parallax scrolls with
	# the shared follow camera.
	var cam_px: float = _cam_px()
	var ppm: float = _view_ppm()
	LabScenery.draw_sky(self, sz, gy, cam_px, ppm)
	LabScenery.draw_skyline(self, sz, gy, cam_px, ppm)
	LabScenery.draw_trees(self, sz, gy, cam_px)
	LabScenery.draw_verge(self, sz, gy, VERGE_H_FRAC)
	LabScenery.draw_asphalt(self, sz, gy, sz.y - gy)
	LabScenery.draw_distance_ticks(self, sz, gy, ppm, span_m, cam_x_m)
	_dashes(sz, gy)
	_draw_start_lines(sz, gy)
	_draw_finish_gate(sz, gy)
	LabScenery.draw_stage_vignette(self, sz)

	# --- the actors ------------------------------------------------------
	# The students are CHILDREN of this control, so they paint over everything
	# drawn here whether or not they are painted last. They are seated by
	# `refresh_layout`, not here.
	var arrow_tops: Array[float] = []
	for i in cart_positions_m.size():
		arrow_tops.append(_draw_cart(sz, gy, i))
	for i in cart_positions_m.size():
		_draw_readout(sz, gy, i, arrow_tops[i])

func _dashes(sz: Vector2, gy: float) -> void:
	LabScenery.dash_line(self, sz, gy, _cam_px(), _view_ppm(),
		LabScenery.DASH_CENTRE, 6.0, 1.5, 1.0, Color(0.96, 0.96, 0.92, 0.75))

func _draw_start_lines(sz: Vector2, gy: float) -> void:
	for i in lanes:
		if i >= START_M.size():
			break
		var x: float = _sx(float(START_M[i]))
		if x < -8.0 or x > sz.x:
			continue
		# A short start line on the kerb only. The trial tag now lives in the
		# cart's own read-out plate: at gy + 15 it overprinted the metre ruler,
		# and above the road it overprinted the cart.
		draw_rect(Rect2(x, gy, 3.0, maxf(14.0, (sz.y - gy) * 0.22)),
			Color(1, 1, 1, 0.42))

## Finish gate, at the same metre the sim declares as the finish.
func _draw_finish_gate(sz: Vector2, gy: float) -> void:
	var fx: float = _sx(FINISH_M)
	if fx < -8.0 or fx >= sz.x:
		return
	var top: float = gy - sz.y * 0.26
	draw_rect(Rect2(fx, top, 5.0, gy - top), ThemeFactory.COLORS["blue_700"])
	for i in 8:
		draw_rect(Rect2(fx + 5.0, top + float(i) * ((gy - top) / 8.0),
			sz.x * 0.03, (gy - top) / 8.0),
			Color(1, 1, 1, 0.92) if i % 2 == 0 else Color(0.1, 0.1, 0.12, 0.9))
	draw_string(ThemeFactory.font(&"black"), Vector2(fx + 8.0, top - 7.0), "FINISH",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.05, 0.09, 0.16, 0.9))

## Where cart `i` is, in this control's pixels, seated on the contact line.
func _cart_x(i: int) -> float:
	var x_m: float = cart_positions_m[i] if i < cart_positions_m.size() else 0.0
	return _sx(x_m)

## Puts the student behind their cart with both feet on the road and the near
## hand on the handle.
##
## The lean IS the push: it comes from the force the solver is actually being
## given, so a cart that is not being pushed shows a student standing upright
## rather than one permanently straining. Same one-way rule the First Law rider
## follows - the body reports, the figure is drawn.
func _place_student(sz: Vector2, gy: float, i: int) -> void:
	if i >= _students.size():
		return
	var fig: Control = _students[i]
	if not is_instance_valid(fig):
		return
	var force_n: float = cart_forces_n[i] if i < cart_forces_n.size() else 0.0
	# A 1.66 m student at the same 26 px/m the road is drawn at, so a person and
	# a cart here are the same size as a person and a bus in the First Law stage.
	var fig_h: float = clampf(1.66 * _view_ppm(), 34.0, sz.y * 0.46)
	var body_w: float = _cart_w_px()
	var cx: float = _cart_x(i) - body_w * 0.5 - fig_h * 0.26
	var want_size := Vector2(fig_h * 0.52, fig_h)
	if fig.size != want_size:
		fig.size = want_size
	var want_pos := Vector2(cx - fig.size.x * 0.5, gy - fig_h)
	if fig.position != want_pos:
		fig.position = want_pos
	fig.set("facing", 1.0)
	var load: float = clampf(force_n / 220.0, 0.0, 1.0)
	fig.set("lean", load * 0.32)
	fig.set("brace", load)
	fig.set("reach", 0.0)
	fig.set("recover", 0.0)
	fig.set("rail_point", Vector2.ZERO)
	# The near hand meets the cart's push handle, in the FIGURE's own
	# coordinates, because that is the space the pose is solved in.
	var handle_abs: Vector2 = LabProps.handle_point(_cart_x(i), _cart_body_top(gy),
		body_w, CART_H_M * _view_ppm())
	var local: Vector2 = handle_abs - fig.position
	fig.set("push_point", Vector2(clampf(local.x, fig_h * 0.16, fig_h * 0.50),
		clampf(local.y, fig_h * 0.30, fig_h * 0.80)))
	# No `queue_redraw()` here: `passenger_art`'s pose fields are guarded
	# setters, so the figure repaints exactly when the pose changed - which is
	# while PUSH is held, and not while the cart simply rolls.

## Cart `i`'s drawn box, as `Vector3(centre_x, chassis_height_px, chassis_width_px)`.
##
## The wheels are solved inside `LabProps.draw_cart` from the contact line, so
## this only has to describe the body.
func _cart_geom(gy: float, i: int) -> Vector3:
	return Vector3(_cart_x(i), _cart_h_px(), _cart_w_px())

## Legibility floor for the drawn cart. The lab's track is fifteen metres wide,
## so at 800x480 a physically-sized 1.30 m cart is 26 px long and its wheels are
## under four pixels - it read as a red smudge rather than a vehicle. The floor
## is PRESENTATION only: positions, forces and the metre ruler are untouched, and
## both carts use the same floor so their relative size still tells the truth.
const CART_MIN_W_PX := 58.0
const CART_MIN_H_PX := 24.0

func _cart_w_px() -> float:
	return maxf(CART_W_M * _view_ppm(), CART_MIN_W_PX)

func _cart_h_px() -> float:
	return maxf(CART_H_M * _view_ppm(), CART_MIN_H_PX)

## Where the chassis top edge sits, px. Above the road by the cart's own offset:
## its origin is `CART_TOP_M` above the chassis top and the wheels meet the road
## at the collider's bottom edge. Seating by the contact line is what stops a
## cart hovering over the asphalt.
func _cart_body_top(gy: float) -> float:
	return gy - _cart_h_px()

## One cart, painted in pixels from its body's real state. Returns the height
## the push arrow reached, so the readout plate can clear it.
func _draw_cart(sz: Vector2, gy: float, i: int) -> float:
	var g: Vector3 = _cart_geom(gy, i)
	var roll: float = cart_wheel_roll[i] if i < cart_wheel_roll.size() else 0.0
	var cargo: int = cart_cargo_blocks[i] if i < cart_cargo_blocks.size() else 0
	# -1 tells the shared painter to derive the wheel radius from the drawn
	# chassis, so a cart at the legibility floor still has visible wheels.
	LabProps.draw_cart(self, g.x, gy, g.z, g.y, roll, cargo, -1.0)
	return _draw_force_arrow(sz, gy, i, g)

## The push arrow, drawn on the cart and sized from the force the solver received.
## Returns the arrow's tip height so the readout plate can sit clear above it.
func _draw_force_arrow(_sz: Vector2, gy: float, i: int, g: Vector3) -> float:
	var force_n: float = cart_forces_n[i] if i < cart_forces_n.size() else 0.0
	var y: float = _cart_body_top(gy) - g.y * 0.55
	var left: float = g.x - g.z * 0.5
	if force_n > 0.5:
		# 40 N is one metre of arrow, so doubling the force visibly doubles the
		# arrow - which is the whole point of the lab, shown on the picture.
		var len_px: float = clampf(force_n / 40.0, 0.25, 2.2) * _view_ppm()
		# The pusher stands BEHIND the cart (to its left) and pushes right:
		# the arrow starts left of the cart face and points INTO it (+x).
		LabProps.action_arrow(self, Vector2(left - len_px - g.z * 0.10, y), Vector2(1, 0),
			len_px, Color("FFD166"), "%d N" % int(force_n))
		return y - len_px
	draw_circle(Vector2(left - g.z * 0.10, y), 3.0, Color(1, 1, 1, 0.30))
	return y

## The F / m plate above each cart, so the numbers that decide the motion can be
## read without looking away at the HUD chips.
##
## It is placed clear ABOVE the student and the arrow rather than over them: at
## 26 px/m a two-line plate is nearly as tall as the person pushing the cart, so
## parking it anywhere near the actors buried the student under a caption.
func _draw_readout(sz: Vector2, gy: float, i: int, arrow_top: float) -> void:
	var g: Vector3 = _cart_geom(gy, i)
	var force_n: float = cart_forces_n[i] if i < cart_forces_n.size() else 0.0
	var mass: float = cart_readout_mass_kg[i] if i < cart_readout_mass_kg.size() else 0.0
	var font := ThemeFactory.font(&"black")
	var fs := 11
	var lines := ["TRIAL %s · F %d N" % ["AB"[i], int(force_n)],
		"m = %d kg" % int(mass)]
	var w: float = 0.0
	for l in lines:
		w = maxf(w, font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var box_h: float = float(fs) * 2.0 + 8.0
	var student_h: float = clampf(1.66 * _view_ppm(), 34.0, sz.y * 0.46)
	var clear: float = minf(arrow_top, gy - student_h) - box_h - 10.0
	# The two trials start only five metres apart. Their two F/m plates are
	# wider than that gap at phone size and used to print on top of one another
	# whenever both carts were at the line. Trial B's plate is lifted clear of
	# trial A's when the pair is close, and settles back as they separate.
	if i == 1 and cart_positions_m.size() > 1:
		var gap_px: float = absf(cart_positions_m[1] - cart_positions_m[0]) * _view_ppm()
		if gap_px < w + 40.0:
			clear -= box_h + 6.0
	# Never let it climb off the top of the stage on a short screen.
	var box := Rect2(g.x - w * 0.5 - 6.0, maxf(4.0, clear), w + 12.0, box_h)
	draw_rect(box, Color(0.05, 0.09, 0.18, 0.82))
	draw_rect(box, Color(1, 1, 1, 0.22), false, 1.0)
	draw_string(font, Vector2(box.position.x + 6.0, box.position.y + float(fs) + 2.0),
		lines[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 0.86, 0.4))
	draw_string(font, Vector2(box.position.x + 6.0, box.position.y + float(fs) * 2.0 + 4.0),
		lines[1], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.78, 0.88, 1.0))
