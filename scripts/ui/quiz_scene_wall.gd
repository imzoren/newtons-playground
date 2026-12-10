extends Control

## Third Law quiz panel: a STUDENT pushes a WALL, and the pair of forces is shown
## on the two DIFFERENT bodies.
##
## =========================================================================
## THE DEMONSTRATION
## =========================================================================
##
##   beat 1  APPROACH   the student walks in, hand out, no force and no arrows
##   beat 2  CONTACT    the hand touches the wall; still no arrows
##   beat 3  PUSH       both arrows appear, equal length, opposite, on two bodies
##   beat 4  REACT      the student is pushed off and coasts away
##
## Beat 2 exists for the same reason it exists in the simulation: contact is shown
## BEFORE any force, so the reaction can never be read as appearing from nowhere.
## And the arrows are on two objects at two heights, which is the only way to stop
## a learner concluding that a matched pair cancels out.
##
## A WRONG answer plays beats 1-3 and stops there: enough to see that the pair
## exists and that it acts on two things, without running the recoil before they
## have the idea.
##
## Before any answer the panel is a still picture. Nothing here loops.

## Timing, s.
const T_APPROACH := 0.55
const T_CONTACT := 0.55
const T_PUSH := 1.10
const T_REACT := 1.25
## The lesson's own number.
const FORCE_N := 120.0
const MASS_KG := 60.0

var _student: Control
var _t: float = 0.0
var _playing: bool = false
var _correct: bool = true

## Derived pose.
var _x: float = 0.0
var _v: float = 0.0
var _reach: float = 0.0
var _force: float = 0.0
var _lean: float = 0.0
var _caption: String = ""
var _beat_idx: int = 0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_student = preload("res://scripts/ui/passenger_art.gd").new()
	_student.name = "Student"
	_student.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_student)
	resized.connect(queue_redraw)
	reset_demo()

func reset_demo() -> void:
	_t = 0.0
	_playing = false
	_x = 0.0
	_v = 0.0
	_reach = 0.0
	_force = 0.0
	_lean = 0.0
	_beat_idx = 0
	_caption = Localization.t("quiz3_idle")
	queue_redraw()

func play_demo(correct: bool = true) -> void:
	_t = 0.0
	_playing = true
	_correct = correct
	_x = 0.0
	_v = 0.0
	_reach = 0.0
	_force = 0.0
	_lean = 0.0
	_beat_idx = 0
	_caption = Localization.t("quiz3_cap_approach")
	queue_redraw()

func _process(delta: float) -> void:
	if not _playing:
		return
	_t += delta
	var tempo: float = 1.0 if _correct else 1.35
	match _beat_idx:
		0:
			# APPROACH: the hand travels toward the wall. Nothing is touching yet.
			_reach = clampf(_t / (T_APPROACH * tempo), 0.0, 1.0)
			_caption = Localization.t("quiz3_cap_approach")
			if _t >= T_APPROACH * tempo:
				_beat_idx = 1
				_t = 0.0
		1:
			# CONTACT: touching, still no force. This beat is the point of the
			# whole sequence - the wall is visibly there BEFORE the arrows exist.
			_reach = 1.0
			_force = 0.0
			_lean = 0.0
			_caption = Localization.t("quiz3_cap_contact")
			if _t >= T_CONTACT * tempo:
				_beat_idx = 2
				_t = 0.0
		2:
			# PUSH: the pair appears, sized from the force, on the two bodies.
			_force = FORCE_N * clampf(_t / (T_PUSH * tempo), 0.0, 1.0)
			_lean = 0.32 * clampf(_t / (T_PUSH * tempo), 0.0, 1.0)
			_caption = Localization.t("quiz3_cap_push")
			if _t >= T_PUSH * tempo:
				_beat_idx = 3
				_t = 0.0
				if not _correct:
					_playing = false
		3:
			# REACT: contact is over. The pair is gone and the student is already
			# moving away, coasting under resistance.
			_force = 0.0
			_reach = 0.0
			_lean = 0.0
			_caption = Localization.t("quiz3_cap_react")
			var a: float = 0.0
			if _t < T_REACT * 0.4:
				# The push is still transferring its momentum for a moment, which
				# is why the recoil does not start from a dead stop.
				a = FORCE_N / MASS_KG
			_v += a * delta * 26.0
			_v = maxf(0.0, _v - 1.2 * delta * 26.0)
			_x += _v * delta * 26.0
			if _t >= T_REACT * tempo:
				_playing = false
	# Repaint every frame the demonstration runs.
	#
	# Without this the panel froze on its first frame: `play_demo()` queued one
	# redraw, and nothing after it asked for another, so the whole sequence played
	# invisibly behind a caption that said APPROACH for the entire run. Relying on
	# a child's dirty rect to drag the parent into a redraw is not a contract, and
	# it happened to work for the cart panel and not for this one.
	queue_redraw()

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	var ground: float = sz.y * 0.76
	var travel: float = maxf(0.0, _x) * 26.0 * 0.55
	LabScenery.draw_sky(self, sz, ground, travel, 26.0, {"show_sun": false})
	LabScenery.draw_skyline(self, sz, ground, travel, 26.0)
	LabScenery.draw_verge(self, sz, ground, 0.030)
	LabScenery.draw_asphalt(self, sz, ground, sz.y - ground)

	var wall_w: float = sz.x * 0.16
	var wall_h: float = sz.y * 0.58
	var wall_x: float = sz.x * 0.82
	LabProps.draw_wall(self, wall_x, ground - wall_h, wall_w, wall_h)

	var stand_x: float = wall_x - sz.x * 0.26 - _x
	_place_student(sz, ground, wall_x, stand_x)

	# The pair. ACTION on the wall, REACTION on the student, equal length, at two
	# different heights. The badge states the equality outright so the learner
	# does not have to measure two arrows with a ruler.
	if _force > 4.0:
		var length: float = clampf(20.0 + _force * 0.14, 24.0, sz.x * 0.15)
		var y: float = ground - sz.y * 0.34
		LabProps.action_arrow(self, Vector2(wall_x + wall_w * 0.5 - length, y),
			Vector2(1, 0), length, ThemeFactory.COLORS["coral_500"],
			"ACTION %d N" % int(_force))
		LabProps.action_arrow(self, Vector2(stand_x - sz.x * 0.08, y + sz.y * 0.15),
			Vector2(-1, 0), length, ThemeFactory.COLORS["blue_600"],
			"REACTION %d N" % int(_force))
		LabProps.draw_pair_badge(self, Vector2(sz.x * 0.40, sz.y * 0.09), _force,
			ThemeFactory.font(&"black"), 13)
	elif _beat_idx == 1:
		# Contact marker only. Something is touching, and there is deliberately no
		# arrow yet.
		var p := Vector2(wall_x, ground - _fig_h * 0.52)
		draw_circle(p, 4.0, Color(1, 1, 1, 0.85))
		draw_arc(p, 7.0, 0.0, TAU, 14, Color(1, 0.85, 0.3, 0.9), 2.0, true)

	_caption_plate(sz)

var _fig_h: float = 60.0

## Puts the student on the ground with both feet down and the near hand on the
## contact point while `_reach` says it is touching.
func _place_student(sz: Vector2, ground: float, wall_x: float, stand_x: float) -> void:
	if not is_instance_valid(_student):
		return
	var fig_h: float = clampf(sz.y * 0.40, 52.0, ground * 0.68)
	_fig_h = fig_h
	_student.size = Vector2(fig_h * 0.52, fig_h)
	_student.position = Vector2(stand_x - _student.size.x * 0.5, ground - fig_h)
	_student.set("facing", 1.0)
	_student.set("lean", _lean)
	_student.set("brace", clampf(_force / FORCE_N, 0.0, 1.0))
	_student.set("reach", 0.0)
	_student.set("recover", 0.0)
	_student.set("rail_point", Vector2.ZERO)
	# The hand is placed on a line between the shoulder and the wall, so the arm
	# extends as the student closes in instead of teleporting to the wall.
	var hand_world := Vector2(lerpf(stand_x + fig_h * 0.34, wall_x, _reach),
		ground - fig_h * 0.52)
	var local: Vector2 = hand_world - _student.position
	_student.set("push_point", Vector2(clampf(local.x, fig_h * 0.20, fig_h * 0.66),
		clampf(local.y, fig_h * 0.18, fig_h * 0.85)))
	_student.queue_redraw()

func _caption_plate(sz: Vector2) -> void:
	if _caption.is_empty():
		return
	var font := ThemeFactory.font(&"bold")
	var w: float = font.get_string_size(_caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	var pad: float = 9.0
	# Clamped to the panel, for the same reason as the cart panel's plate: a long
	# caption used to run off the right edge at 800x480 and get sliced mid-word.
	var max_w: float = sz.x - sz.x * 0.06 - pad * 2.0
	var shown: String = _caption
	if w > max_w:
		shown = _caption.substr(0, maxi(8, int(_caption.length() * 0.86)))
		while shown.length() > 4 and font.get_string_size(shown + "...",
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x > max_w:
			shown = shown.substr(0, shown.length() - 1)
		shown += "..."
		w = font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	var box := Rect2(sz.x * 0.03, sz.y - 30.0, w + pad * 2.0, 22.0)
	draw_rect(box, Color(1, 1, 1, 0.90))
	draw_rect(box, Color(0.08, 0.11, 0.20, 0.30), false, 1.0)
	draw_string(font, Vector2(box.position.x + pad, box.position.y + 16.0), shown,
		HORIZONTAL_ALIGNMENT_LEFT, max_w, 12, Color(0.08, 0.11, 0.20))
