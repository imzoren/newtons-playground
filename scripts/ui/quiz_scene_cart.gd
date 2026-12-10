extends Control

## Second Law quiz panel: STUDENT pushes CART, on the same ground as the lab.
##
## =========================================================================
## THE DEMONSTRATION
## =========================================================================
##
## A scripted sequence, and deliberately NOT a physics body - the panel has to
## show the same idea whether or not the simulation is running, and the quiz must
## never depend on a solver being stepped for its illustration to appear.
##
##   beat 1  FORCE ON       the arrow appears, sized from the chosen force
##   beat 2  PUSH           the student leans in and the cart accelerates away
##   beat 3  COAST          the force is gone; the cart slows under resistance
##   beat 4  MORE MASS      the same push on a heavier cart, visibly slower
##
## Beat 4 is the one that answers the questions this law actually asks, and it
## is why the demonstration is a sequence rather than a loop.
##
## For a WRONG answer only beats 1-3 run, at a quicker tempo: the learner gets the
## concept without the screen spending four seconds on something they have not
## got right yet.
##
## Before any answer the panel is a still picture. Nothing here loops.

## Timing, s.
const T_FORCE := 0.45
const T_PUSH := 1.35
const T_COAST := 1.10
const T_MASS := 1.30
## Push force shown, N. The lesson's own number.
const FORCE_N := 40.0
## The two carts' masses, kg. The lesson's own pair.
const MASS_LIGHT := 20.0
const MASS_HEAVY := 40.0
## px/m for the panel's own picture. It is a diagram, so it picks a scale that
## makes a 1.3 m cart and a 1.66 m student both legible in whatever space the
## quiz gives it, rather than inheriting the labs' 26 px/m.
const PX_PER_M := 46.0

var _cart: Control
var _student: Control
var _t: float = 0.0
var _playing: bool = false
var _shown: bool = false

## Derived pose, read by `_draw` and `_layout`.
var _cart_x: float = 0.0
var _cart_v: float = 0.0
var _roll: float = 0.0
var _force: float = 0.0
var _lean: float = 0.0
var _heavy: bool = false
var _caption: String = ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The student is added BEFORE the cart: they are behind it, and a figure drawn
	# on top of the cart would be standing in front of something they are pushing.
	_student = preload("res://scripts/ui/passenger_art.gd").new()
	_student.name = "Student"
	_student.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_student)
	reset_demo()

## Back to the still idle pose. Called when a question loads, so the previous
## answer's demonstration is never left running under the next question.
func reset_demo() -> void:
	_t = 0.0
	_playing = false
	_shown = false
	_cart_x = 0.0
	_cart_v = 0.0
	_roll = 0.0
	_force = 0.0
	_lean = 0.0
	_heavy = false
	_caption = Localization.t("quiz2_idle")
	queue_redraw()
	_student.queue_redraw()

## Runs the demonstration ONCE and then holds the result, so the picture that
## explains the answer stays on screen while the learner reads it.
func play_demo(correct: bool = true) -> void:
	_t = 0.0
	_playing = true
	_shown = false
	_force = 0.0
	_heavy = false
	_cart_v = 0.0
	_roll = 0.0
	_caption = Localization.t("quiz2_cap_force")
	# A wrong answer gets the shorter version: the same idea, less of it.
	_correct = correct

## True when the full four-beat sequence is wanted. A wrong answer still gets a
## real demonstration - just a shorter one, because the learner has not yet got
## this question right and does not need the fourth beat explained twice.
var _correct: bool = true

func _process(delta: float) -> void:
	if not _playing:
		return
	_t += delta
	var beat: float = 1.0 if _correct else 1.45

	match _beat():
		0:
			# FORCE ON: the arrow grows to the chosen force. The cart has not moved.
			_force = FORCE_N * clampf(_t / T_FORCE, 0.0, 1.0)
			_lean = 0.30 * clampf(_t / T_FORCE, 0.0, 1.0)
			_caption = Localization.t("quiz2_cap_force")
			if _t >= T_FORCE:
				_next()
		1:
			# PUSH: the student is braced and the cart accelerates at a = F/m.
			_force = FORCE_N
			_lean = 0.30
			_caption = Localization.t("quiz2_cap_push")
			_accelerate(delta, beat * 1.6)
			if _t >= beat * 1.6:
				_next()
		2:
			# COAST: the force is gone and resistance takes the speed away.
			_force = 0.0
			_lean = 0.0
			_caption = Localization.t("quiz2_cap_coast")
			_decelerate(delta, beat * 1.8)
			if _t >= beat * 1.8:
				_next()
		3:
			# SAME FORCE, MORE MASS: back to the start line with twice the mass.
			_heavy = true
			_caption = Localization.t("quiz2_cap_mass")
			if _t >= T_MASS * 0.30:
				_force = FORCE_N * clampf((_t - T_MASS * 0.30) / T_FORCE, 0.0, 1.0)
				_lean = 0.30 * clampf((_t - T_MASS * 0.30) / T_FORCE, 0.0, 1.0)
				_accelerate(delta, 0.55)
			if _t >= T_MASS:
				_hold()
		_:
			_hold()
	# Repaint every frame the demonstration runs, not only on the beats that move
	# the cart. The FORCE ON beat changes the arrow and the caption without moving
	# anything, and skipping its redraw left the panel showing a stale frame.
	queue_redraw()

## a = F / m, in the panel's own pixels. The heavy cart is visibly slower for the
## same force, which is the whole point of the last beat.
func _accelerate(delta: float, tempo: float) -> void:
	var a_m: float = FORCE_N / (MASS_HEAVY if _heavy else MASS_LIGHT)
	_cart_v += a_m * PX_PER_M * delta * tempo
	_step(delta)

func _decelerate(delta: float, tempo: float) -> void:
	var m: float = MASS_HEAVY if _heavy else MASS_LIGHT
	# Rolling resistance as a deceleration, same relation the lab uses.
	_cart_v = maxf(0.0, _cart_v - 0.10 * LabUnits.GRAVITY_M_S2 * PX_PER_M
		* delta * tempo * (m / MASS_LIGHT))
	_step(delta)

func _step(delta: float) -> void:
	_cart_x += _cart_v * delta
	# theta = s / r. The wheel turns because the cart covered ground.
	_roll += _cart_v * delta / (0.16 * PX_PER_M)
	queue_redraw()

func _next() -> void:
	_t = 0.0
	var b: int = _beat() + 1
	_beat_idx = b

func _hold() -> void:
	_playing = false
	_shown = true

var _beat_idx: int = 0

func _beat() -> int:
	return _beat_idx

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	# The student follows the cart EVERY frame, not on resize: the cart is moving
	# for most of the demonstration and a figure that only repositioned when the
	# panel was resized would stand still while the cart slid out from under
	# their hands.
	_layout()
	# The same outdoor stage as the labs, so the quiz and the simulation are
	# visibly the same world.
	var ground: float = sz.y * 0.74
	var travel: float = _cart_x * 0.55
	LabScenery.draw_sky(self, sz, ground, travel, PX_PER_M)
	LabScenery.draw_skyline(self, sz, ground, travel, PX_PER_M)
	LabScenery.draw_trees(self, sz, ground, travel)
	LabScenery.draw_verge(self, sz, ground, 0.030)
	LabScenery.draw_asphalt(self, sz, ground, sz.y - ground)

	var w: float = 1.30 * PX_PER_M
	var h: float = 0.44 * PX_PER_M
	var start_x: float = sz.x * 0.30
	var cx: float = start_x + _cart_x
	# Stay on stage. Clamping the PICTURE is not the same as faking the physics:
	# the beat has finished by then and the result is being held.
	if cx > sz.x - w * 0.7:
		cx = sz.x - w * 0.7

	LabProps.draw_cart(self, cx, ground, w, h, _roll, 0, 0.16 * PX_PER_M)

	if _force > 0.5:
		var len_px: float = clampf(_force / 40.0, 0.25, 2.0) * PX_PER_M
		LabProps.action_arrow(self, Vector2(cx - w * 0.10, ground - h * 1.5),
			Vector2(-1, 0), len_px, Color("FFD166"), "%d N" % int(_force))

	# The equation, spelled out with the numbers actually in use.
	var mass: float = MASS_HEAVY if _heavy else MASS_LIGHT
	var a: float = FORCE_N / mass
	var font := ThemeFactory.font(&"black")
	var line := "F %d N   m %d kg   a %.1f m/s²" % [int(_force), int(mass), a]
	var tw: float = font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	var box := Rect2(sz.x * 0.04, sz.y * 0.06, tw + 18.0, 26.0)
	draw_rect(box, Color(0.05, 0.09, 0.18, 0.82))
	draw_rect(box, Color(1, 1, 1, 0.22), false, 1.0)
	draw_string(font, Vector2(box.position.x + 9.0, box.position.y + 18.0), line,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.85, 0.93, 1.0))

	_caption_plate(sz, font)

func _caption_plate(sz: Vector2, font: Font) -> void:
	if _caption.is_empty():
		return
	var w: float = font.get_string_size(_caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	var pad: float = 9.0
	# Clamped to the panel. A caption longer than the panel ran off the right edge
	# and was sliced through the middle of a word at 800x480; `draw_string`'s
	# width argument clips it cleanly instead.
	var max_w: float = sz.x - sz.x * 0.06 - pad * 2.0
	var shown: String = _caption
	if w + pad * 2.0 > max_w + pad * 2.0:
		shown = _caption.substr(0, maxi(8, int(_caption.length() * 0.86)))
		while shown.length() > 4 and font.get_string_size(shown + "...",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x > max_w:
			shown = shown.substr(0, shown.length() - 1)
		shown += "..."
		w = font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	var box := Rect2(sz.x * 0.03, sz.y - 32.0, w + pad * 2.0, 23.0)
	draw_rect(box, Color(1, 1, 1, 0.90))
	draw_rect(box, Color(0.08, 0.11, 0.20, 0.30), false, 1.0)
	draw_string(font, Vector2(box.position.x + pad, box.position.y + 17.0), shown,
		HORIZONTAL_ALIGNMENT_LEFT, max_w, 13, Color(0.08, 0.11, 0.20))

## Places the student behind the cart with a hand on its handle.
func _layout() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0 or not is_instance_valid(_student):
		return
	var ground: float = sz.y * 0.74
	var w: float = 1.30 * PX_PER_M
	var h: float = 0.44 * PX_PER_M
	var start_x: float = sz.x * 0.30
	var cx: float = start_x + _cart_x
	if cx > sz.x - w * 0.7:
		cx = sz.x - w * 0.7
	var fig_h: float = clampf(1.66 * PX_PER_M, 40.0, ground * 0.62)
	_fig_h = fig_h
	var body_w: float = w
	var fx: float = cx - body_w * 0.5 - fig_h * 0.26
	_student.size = Vector2(fig_h * 0.52, fig_h)
	_student.position = Vector2(fx - _student.size.x * 0.5, ground - fig_h)
	_student.set("facing", 1.0)
	_student.set("lean", _lean)
	_student.set("brace", clampf(_force / FORCE_N, 0.0, 1.0))
	_student.set("reach", 0.0)
	_student.set("recover", 0.0)
	_student.set("rail_point", Vector2.ZERO)
	var handle: Vector2 = LabProps.handle_point(cx,
		ground - (0.12 - -0.32) * PX_PER_M, body_w, h)
	var local: Vector2 = handle - _student.position
	_student.set("push_point", Vector2(clampf(local.x, fig_h * 0.16, fig_h * 0.50),
		clampf(local.y, fig_h * 0.30, fig_h * 0.80)))
	_student.queue_redraw()

var _fig_h: float = 0.0
