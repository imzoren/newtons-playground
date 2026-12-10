extends Control
class_name QuizEngine

## SHARED QUIZ ENGINE
##
## The question-by-question machinery behind both the official Progress Check
## quiz and Practice Mode: the state machine, the countdown, the answer tiles,
## the verdict modal, the tick/cross badges, the pause overlay and the record of
## what was answered wrongly.
##
## ## WHY IT IS A BASE CLASS AND NOT A COPY
##
## Practice Mode is only safe if it is a different SCENE with a different
## data channel and its own results screen. But copying the quiz would mean two
## copies of the feedback, the timer and the tile styling to keep in step, and
## they would drift - which is how a physics fix or an audio safeguard quietly
## stops applying to one of them.
##
## So the machinery lives here ONCE and Practice supplies only the two things
## that genuinely differ:
##
##   ##   _resolve_question(index) -> which question is shown at this position
##   ##   _finish_quiz()           -> what settling the run actually means
##
## The official quiz resolves a session's indexed question and pays out XP,
## completes sessions and can unlock a law. Practice resolves from its own
## sampled pool and settles to its own results screen with NO call to
## `GameState` at all. The difference is therefore the absence of code, not a
## boolean somebody has to remember to pass.
##
## ## THE RULE
##
## Nothing in this file may award XP, complete a session, record a best score,
## grant a badge or refresh unlocks. If it did, Practice would inherit the power
## to award official credit the moment it extended this class. The only place
## progression is decided is the subclass's `_finish_quiz`.

const POINTS_PER_CORRECT := 10
## Seconds allowed per question.
const QUESTION_SECONDS := 30.0

## How long the verdict stays on screen before the run advances by itself.
##
## The answer drives the progression: there is no NEXT QUESTION plate to press,
## so this is what moves the run on once the learner has seen the verdict and
## had a beat to read the explanation.
const FEEDBACK_SECONDS := 1.5

## Quiz state machine.
##
## Named so a harness - and a reader - can ask the quiz where it is instead of
## inferring it from which controls happen to be disabled:
##
##   QUESTION_ACTIVE -> the learner may answer
##   ANSWER_LOCKED   -> exactly one answer has been taken, scored once
##   FEEDBACK        -> the verdict modal is on show, taps are blocked
##   TRANSITION      -> the next question is being loaded
##   COMPLETE        -> the last question is settled, results are next
const STATE_QUESTION_ACTIVE := 0
const STATE_ANSWER_LOCKED := 1
const STATE_FEEDBACK := 2
const STATE_TRANSITION := 3
const STATE_COMPLETE := 4

var _state: int = STATE_QUESTION_ACTIVE

var _total: int = 10
var _current: int = 0
var _points: int = 0
var _correct_count: int = 0
var _answered: bool = false

## Seconds left on the current question, and the timer that decrements it.
var _time_left: float = QUESTION_SECONDS
var _timer: Timer
## The last whole second a countdown tick was played for, so the tick fires
## exactly once per number and never per frame. Reset per question.
var _last_tick: int = -1
## The current question with its options already shuffled, so the correct index
## refers to what is actually on screen.
var _shown: Dictionary = {}
## Per-question shuffle order, keyed by question id, so going back to a question
## shows the same arrangement.
var _shuffles: Dictionary = {}

var _answer_buttons: Array[Button] = []
var _wrong_answers: Array[Dictionary] = []
## Every question this run settled, as `{"qid", "choice"}` pairs, in ORIGINAL
## bank index order. This is what the server verifies from, so it is captured
## here - the one place that knows both the question and the shuffle.
##
## ## WHY ORIGINAL INDICES, NOT DISPLAY POSITIONS
##
## The tiles are shuffled per question (`_shuffled`), so the index the learner
## tapped is a DISPLAY position that only means something on this device, in
## this run. The server compares a choice against `correct_idx` in
## `data/questions.json` and has never seen the shuffle. Submitting a display
## position would therefore be scored against the wrong option - not rejected
## for being wrong, but recorded as a confidently wrong answer. The bank index
## is the only value both sides agree on.
##
## ## WHY THE ENGINE OWNS THIS
##
## `_shown` holds the shuffled copy and `_shuffles` holds the mapping, and both
## are private to this class. A subclass could read `_correct_count` but could
## not recover the original index of what was tapped. Recording it here is the
## only place the information still exists.
##
## Cleared on restart alongside the rest of the run state, so a RESTART cannot
## leave answers from the abandoned half mixed into the new run's set.
var _settled: Array[Dictionary] = []

var _question_label: Label
## The quiz's root VBox, anchored to the screen. Kept so the container tree can
## be re-sorted after the question text changes the card's minimum size.
var _layout_root: VBoxContainer
## The question's container, so the question can enter as one card rather than
## only its text changing.
var _question_card: Control
## The speaker control beside the question.
##
## The source's quiz spec asks for "a Speaker Button allowing students to
## listen to the question audio read aloud", and the question is the one piece
## of text a learner may not be able to read - a reading difficulty, a
## low-vision learner, or simply a long question on a small screen. It is a
## BUTTON and not an automatic reading: the assessment stays silent until the
## learner asks for it, and it is built only on a platform that has a voice.
var _say_control: Control
var _counter_label: Label
var _timer_label: Label
## The illustration panel. Optional: Practice Mode can run without one, so
## every use of it here is guarded rather than assumed.
var _bus: Control
var _answers_ref: VBoxContainer
## The pause overlay, and the state the demo has to be restored to when it closes.
var _hud_band: Control
var _pause_menu: PauseMenu
var _paused: bool = false
## Optional override for the pause menu's EXIT label. Empty keeps the shared
## default (the labs and Practice); the official Progress Check names Choices.
var _pause_exit_label: String = ""
## Progress track indices are kept per visible segment so the tracker can be
## repainted as the learner moves, including resumed runs.
var _progress_tracker: HBoxContainer
var _progress_segments: Array[PanelContainer] = []

## Feedback modal
var _modal_dim: ColorRect
var _feedback_panel: PanelContainer
var _modal_title: Label
var _modal_message: Label
var _modal_explain: Label
var _modal_provenance: Label
## Explicit Continue control shown with every verdict. The run advances only when
## the learner taps this, so feedback is never cut short by a timer.
var _continue_button: Button
## The redesigned verdict chrome. These handles let the verdict show one
## coherent ribbon, emblem and reward treatment for correct and incorrect
## answers while preserving the existing verdict semantics.
var _modal_ribbon: VerdictRibbon
var _modal_mark: CheckBadge
var _modal_reward: PanelContainer
var _modal_xp_label: Label
## The verdict mascot shown on the left of the modal: happy Newton for a
## correct answer, comforting `sad.png` for an incorrect/timed-out one. Both
## are the client's real illustrations - no substitutes.
var _modal_mascot: TextureRect
var _mascot_happy: Texture2D
var _mascot_sad: Texture2D

## The tick, the cross and the XP pop currently on show, so the next question
## can clear them. Left alone, the tick is parented to the SCREEN at the old
## tile's coordinates and painted straight over the fresh question - which is
## exactly the "the check state came back" report.
var _check_mark: Control
var _cross_mark: Control
var _xp_pop: Label

## A drawn tick badge for the correct tile.
##
## A text glyph was tried first and came out at the font's own weight and
## baseline, which on Android read as a smudge beside the bold tile text. Two
## strokes on a white disc scale with the control and always sit centred.
class CheckMark extends Control:
	var disc: Color = Color(1, 1, 1, 0.96)
	var tick: Color = Color("1E7A46")

	func _draw() -> void:
		var s: float = minf(size.x, size.y)
		if s <= 0.0:
			return
		var o: Vector2 = size * 0.5
		draw_circle(o, s * 0.5, disc)
		var w: float = maxf(1.6, s * 0.13)
		draw_line(o + Vector2(-s * 0.24, s * 0.02), o + Vector2(-s * 0.06, s * 0.20),
			tick, w, true)
		draw_line(o + Vector2(-s * 0.06, s * 0.20), o + Vector2(s * 0.25, -s * 0.20),
			tick, w, true)

## The matching cross badge for a tile the learner tapped and got wrong.
##
## Same disc, same stroke weight, two straight strokes - so a correct and an
## incorrect verdict read as one family rather than a tick and a font glyph.
## It marks WHERE the wrong tap landed; the tick beside the correct tile says
## what the answer was. Neither shakes, flashes or scolds.
class CrossMark extends Control:
	var disc: Color = Color(1, 1, 1, 0.96)
	var cross: Color = Color("B3352C")

	func _draw() -> void:
		var s: float = minf(size.x, size.y)
		if s <= 0.0:
			return
		var o: Vector2 = size * 0.5
		draw_circle(o, s * 0.5, disc)
		var w: float = maxf(1.6, s * 0.13)
		draw_line(o + Vector2(-s * 0.19, -s * 0.19), o + Vector2(s * 0.19, s * 0.19),
			cross, w, true)
		draw_line(o + Vector2(s * 0.19, -s * 0.19), o + Vector2(-s * 0.19, s * 0.19),
			cross, w, true)

## The large reward ribbon used by both feedback verdicts. The text is a
## child Label because a drawn texture would make localization and text-scale
## behavior impossible.
class VerdictRibbon extends Control:
	var k: float = 1.0
	var accent: Color = ThemeFactory.COLORS["green_500"]
	var accent_dark: Color = ThemeFactory.COLORS["green_700"]
	var title_label: Label

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(0, maxf(46.0, 55.0 * k))
		title_label = Label.new()
		title_label.name = "Title"
		title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		title_label.clip_text = true
		add_child(title_label)

	func _ready() -> void:
		resized.connect(_layout)
		_layout()

	func set_accent(col: Color, dark: Color) -> void:
		accent = col
		accent_dark = dark
		queue_redraw()

	func _layout() -> void:
		if title_label != null:
			_ribbon_rect = Rect2(size.x * 0.18, 6.0, size.x * 0.64, size.y - 10.0)
			title_label.position = _ribbon_rect.position + Vector2(4.0, 1.0)
			title_label.size = _ribbon_rect.size - Vector2(8.0, 2.0)
		queue_redraw()

	var _ribbon_rect: Rect2 = Rect2()

	func _draw() -> void:
		if size.x < 16.0 or size.y < 16.0:
			return
		var mid := _ribbon_rect if _ribbon_rect.size.x > 4.0 else Rect2(size.x * 0.18, 6.0, size.x * 0.64, size.y - 10.0)
		var ear_y := size.y * 0.29
		var ear_h := size.y * 0.42

		# Sash ears first, so the centre board overlaps them.
		var left_ear := PackedVector2Array([
			Vector2(0, ear_y), Vector2(mid.position.x + 10.0, ear_y - 5.0),
			Vector2(mid.position.x + 10.0, ear_y + ear_h), Vector2(0, size.y - 4.0)])
		var right_ear := PackedVector2Array([
			Vector2(size.x, ear_y), Vector2(mid.end.x - 10.0, ear_y - 5.0),
			Vector2(mid.end.x - 10.0, ear_y + ear_h), Vector2(size.x, size.y - 4.0)])
		draw_colored_polygon(left_ear, accent_dark.darkened(0.18))
		draw_colored_polygon(right_ear, accent_dark.darkened(0.18))

		var board := StyleBoxFlat.new()
		board.bg_color = accent
		board.set_corner_radius_all(int(maxf(8.0, 10.0 * k)))
		board.border_width_left = 3
		board.border_width_right = 3
		board.border_width_top = 3
		board.border_width_bottom = 4
		board.border_color = AdventureHud.GOLD_DEEP
		draw_style_box(board, mid)
		var highlight := StyleBoxFlat.new()
		highlight.bg_color = Color(1, 1, 1, 0.08)
		highlight.set_corner_radius_all(int(maxf(6.0, 8.0 * k)))
		draw_style_box(highlight, Rect2(mid.position.x + 3.0, mid.position.y + 3.0,
			mid.size.x - 6.0, mid.size.y * 0.36))

## Large medallion used inside the verdict modal. Correct gets a green
## shield-like mark; incorrect uses the same construction in coral.
class CheckBadge extends Control:
	var k: float = 1.0
	var accent: Color = ThemeFactory.COLORS["green_500"]
	var accent_dark: Color = ThemeFactory.COLORS["green_700"]
	var incorrect: bool = false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)
		queue_redraw()

	func _draw() -> void:
		var s: float = minf(size.x, size.y)
		if s < 6.0:
			return
		var o := size * 0.5
		var outer := StyleBoxFlat.new()
		outer.bg_color = accent_dark
		outer.set_corner_radius_all(int(maxf(8.0, 10.0 * k)))
		outer.border_width_left = 3
		outer.border_width_right = 3
		outer.border_width_top = 3
		outer.border_width_bottom = 3
		outer.border_color = AdventureHud.GOLD_DEEP
		var board := Rect2(o.x - s * 0.45, o.y - s * 0.43, s * 0.90, s * 0.76)
		draw_style_box(outer, board)
		if incorrect:
			var w: float = maxf(2.2, s * 0.060)
			draw_line(board.position + Vector2(s * 0.29, s * 0.20),
				board.position + Vector2(s * 0.61, s * 0.52), ThemeFactory.COLORS["white"], w, true)
			draw_line(board.position + Vector2(s * 0.61, s * 0.20),
				board.position + Vector2(s * 0.29, s * 0.52), ThemeFactory.COLORS["white"], w, true)
		else:
			var w: float = maxf(2.4, s * 0.070)
			var mid := board.position + Vector2(s * 0.5, s * 0.18)
			draw_line(mid + Vector2(-s * 0.22, s * 0.27), mid + Vector2(-s * 0.02, s * 0.47),
				ThemeFactory.COLORS["white"], w, true)
			draw_line(mid + Vector2(-s * 0.02, s * 0.47), mid + Vector2(s * 0.28, s * 0.09),
				ThemeFactory.COLORS["white"], w, true)

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

# ----------------------------------------------------------------- overridable

## The question shown at position `index`, already resolved but NOT yet
## shuffled. The subclass owns this, and it is the whole of the difference
## between the two kinds of run.
##
## The official quiz returns `ContentDB.question(session_no, index)`. Practice
## returns its own sampled pool entry. Overridden, not branched on a flag.
func _resolve_question(_index: int) -> Dictionary:
	return {}

## Settles the run. The subclass decides what that means, because for the
## official quiz it means awarding XP and possibly unlocking a law, and for
## Practice it must mean none of those things.
func _finish_quiz() -> void:
	pass

## The title chip and pause-menu context line for this run.
func _run_title() -> String:
	return Localization.t("act_quiz_title")

## Builds the illustration panel, or returns null for a run that has none.
## Practice Mode can legitimately have no single law to illustrate, so the
## engine treats a null bus as normal rather than as a broken build.
func _build_illustration() -> Control:
	return null

## Settings from the pause menu. Overridden by both subclasses, because what
## "leave and come back" means is specific to the kind of run.
func _on_pause_settings() -> void:
	pass

## Exit from the pause menu. Overridden by both subclasses: the official quiz
## leaves the whole law flow, Practice returns to Choices.
func _on_pause_exit() -> void:
	pass

# ------------------------------------------------------------------ lifecycle

## Starts the two timers. Shared so both scenes build them identically; the
## `PROCESS_MODE_ALWAYS` detail is the important part and must not be split
## between two scenes.
func _start_timers() -> void:
	# A real countdown, running off delta rather than off frame count so a slow
	# frame does not make the clock run slow.
	_timer = Timer.new()
	_timer.wait_time = 0.1
	_timer.timeout.connect(_tick)
	# Must keep running while the host tree is paused, so the pause overlay (which
	# pauses the tree) cannot strand the quiz mid-question.
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_timer)

## Stops and frees both timers and lifts the audio duck.
##
## Called on the way out as well as at the end of a run. The duck is the
## important half: `_answer_current` ducks the music under the verdict, and a
## screen that left without lifting it played every later screen at -24 dB.
## That is a real reported defect, so it is undone in one place both exits use.
func _teardown() -> void:
	if _timer != null and is_instance_valid(_timer):
		_timer.stop()
		_timer.queue_free()
		_timer = null
	AudioManager.duck_music(false)

func _exit_tree() -> void:
	_teardown()

## One tenth of a second of real time has passed.
func _tick() -> void:
	if _paused or _answered:
		return
	# The tick fires the moment the second ON SCREEN changes, from the countdown
	# state itself - never per frame, never by delay arithmetic.
	var sec: int = int(ceil(_time_left))
	if sec != _last_tick:
		if sec >= 1 and sec <= 3:
			AudioManager.sfx("countdown_tick")
		_last_tick = sec
	_time_left -= _timer.wait_time
	if _time_left <= 0.0:
		_time_left = 0.0
		_update_timer_label()
		_on_timeout()
		return
	_update_timer_label()

## The countdown ran out: the question is answered wrong and the quiz advances.
##
## Routed through the same `_answer_current` path a tap takes, so a timeout cannot
## skip the feedback, the illustration, or the wrong-answer record that a wrong
## tap produces.
func _on_timeout() -> void:
	if _answered:
		return
	# One distinct cue for a run-of-the-mill time expiry - the same slot the
	# wrong-answer soft buzz used to fill, so there is exactly one sound, and it
	# is the countdown's own identity, not the generic "wrong" verdict sound.
	AudioManager.sfx("time_up")
	_answer_current(-1, true)

## The ring's number: whole seconds left, and the ring turns red-hot in the last
## five so the pressure is visible rather than inferred.
func _update_timer_label() -> void:
	if _timer_label == null or not is_instance_valid(_timer_label):
		return
	_timer_label.text = str(int(ceil(_time_left)))
	_timer_label.add_theme_color_override("font_color",
		ThemeFactory.COLORS["coral_600"] if _time_left > 5.0
		else ThemeFactory.COLORS["coral_500"])

# ------------------------------------------------------------------ the HUD

## Builds the whole gameplay layout: HUD with one pause control, the top strip
## with the countdown ring, the question card, the answer stack and the
## illustration, then the feedback modal and the pause overlay.
func _build_layout() -> void:
	var k: float = _k()
	var view_w: float = get_viewport_rect().size.x
	var compact: bool = view_w < 650.0 or get_viewport_rect().size.y < 360.0
	var adaptive: bool = view_w < 880.0 or get_viewport_rect().size.y < 420.0

	# The official Progress Check opens on the same adventure world as the rest
	# of the game, never on a blank form-like page. Practice keeps the same
	# visual system but uses a bare gameplay HUD.
	var world := LearningHubWorld.new()
	world.name = "ProgressCheckWorld"
	world.k = k
	world.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(world)

	# The root VBox is anchored straight to the Quiz control, not nested in a
	# MarginContainer. A container sizes its child from its own deferred sort
	# pass, and this UI is built inside _ready() before the first layout, so
	# that sort can run while the screen rect is still 0x0. The VBox then stayed
	# 0x0 and the question area collapsed onto the answer tiles (the
	# blank-question report). Anchoring the VBox directly makes its rect follow
	# the screen as soon as it enters the tree, independent of a parent
	# container's sort timing.
	var root := VBoxContainer.new()
	_layout_root = root
	root.add_theme_constant_override("separation", int(3 * _k()) if compact else int(5 * _k()))
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.offset_left = int(2 if compact else 6)
	root.offset_right = -int(2 if compact else 6)
	root.offset_top = int(2 if compact else 4)
	root.offset_bottom = -int(2 if compact else 4)
	# Sort directly whenever the anchored rect changes, so the HUD and board
	# always see the real size even if the deferred initial sort ran at 0x0.
	root.resized.connect(_on_layout_root_resized)
	add_child(root)

	# ---- gameplay HUD ---
	var hud := []
	if _use_progress_check_hud():
		hud = GameplayShell.progress_check_hud(_run_title().to_upper(), k,
			_law_id_for_hud(), view_w)
	else:
		hud = GameplayShell.hud(_run_title().to_upper(),
			Localization.t("objective_quiz"), k, false)
	_hud_band = hud[0]
	root.add_child(_hud_band)
	var pause_btn: Button = hud[1]
	pause_btn.pressed.connect(_open_pause)

	# ---- second strip: compact question number, segmented tracker, timer --
	# Slim by design: the question gets the screen, chrome gets a row.
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", int(5 * _k()))
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(strip)

	var counter_panel := _quiz_chip(k, ThemeFactory.COLORS["navy_700"],
		AdventureHud.GOLD_DEEP)
	# Prominent question number: bigger chip and bigger label so "Question
	# N of M" is read first, before the choices.
	counter_panel.custom_minimum_size = Vector2(0, maxf(38.0, 46.0 * _k()))
	strip.add_child(counter_panel)
	_counter_label = UIKit.label("", maxi(12, int(16 * _k())),
		ThemeFactory.COLORS["white"], &"black")
	_counter_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_counter_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	counter_panel.add_child(_counter_label)

	var tracker_panel := _quiz_panel(k)
	tracker_panel.custom_minimum_size = Vector2(0, maxf(26.0, 30.0 * _k()))
	tracker_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.add_child(tracker_panel)
	_progress_tracker = HBoxContainer.new()
	_progress_tracker.add_theme_constant_override("separation", int(2 * _k()))
	_progress_tracker.alignment = BoxContainer.ALIGNMENT_CENTER
	tracker_panel.add_child(_progress_tracker)

	var ring := _timer_ring(k)
	ring.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	strip.add_child(ring)
	_timer_label = ring.get_node("Label")

	# ---- main board: question and answers beside the illustration --------
	var content := HBoxContainer.new()
	content.add_theme_constant_override("separation", int(6 * _k()))
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if adaptive:
		root.clip_contents = true
	root.add_child(content)

	# The question card's header dot: teal accent beside the navy, keeping the
	# cream/white surface of the question panel and the navy question text.
	var left_pack := _quiz_panel_with_header(k, Localization.t("question_panel"),
		ThemeFactory.COLORS["teal_500"], ThemeFactory.COLORS["navy_700"], true)
	var left_panel: PanelContainer = left_pack[0]
	var left: VBoxContainer = left_pack[1]
	left_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_panel.size_flags_stretch_ratio = 1.65
	content.add_child(left_panel)

	_question_card = VBoxContainer.new()
	_question_card.add_theme_constant_override("separation", int(3 * _k()))
	_question_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_question_card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_question_card.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var qrow := HBoxContainer.new()
	qrow.add_theme_constant_override("separation", int(6 * _k()))
	qrow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	qrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The row belongs to `_question_card`; adding it to `left` first made the
	# later `_question_card.add_child(qrow)` raise "already has a parent" and
	# left the question outside the card it was meant to sit in.

	# The question is the largest readable text on the screen, but still leaves
	# a comfortable line-box for XL text on a landscape phone.
	# The question text: the largest readable type on the screen - bold navy,
	# auto-wrapped so long questions read instead of clipping, and given a
	# real minimum width so it can never squeeze to a sliver on a phone.
	_question_label = UIKit.label("", maxi(22, int(26 * _k())),
		AdventureHud.NAVY, &"bold")
	_question_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_question_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_question_label.clip_text = true
	_question_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# A real minimum WIDTH as well: with a zero width the label can squeeze to
	# a sliver inside a squeezed row on narrow phones (the bug being fixed),
	# and there is nothing to show. The card scrolls the choices, so the
	# label's minimum is what keeps the question itself never tiny.
	_question_label.custom_minimum_size = Vector2(int(180.0 * _k()),
		int(26 * _k()))
	qrow.add_child(_question_label)
	_say_control = RefKit.say_control("", "", k)
	_say_control.tooltip_text = Localization.t("read_aloud")
	_say_control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	qrow.add_child(_say_control)
	_question_card.add_child(qrow)
	left.add_child(_question_card)

	# Answers remain individually reachable if an unusually long question wraps
	# on a small landscape viewport.
	var answers_scroll := ScrollContainer.new()
	answers_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	answers_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	answers_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(answers_scroll)

	var answers_vb := VBoxContainer.new()
	answers_vb.name = "Answers"
	answers_vb.add_theme_constant_override("separation", int(5 * _k()))
	answers_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	answers_scroll.add_child(answers_vb)
	_answers_ref = answers_vb

	# RIGHT: contextual physics illustration. Practice Mode does not ship an
	# illustrator; that panel stays hidden there, so the answers get the full
	# card rather than an empty visual. On a phone the two panels cannot both
	# fit beside a readable question, so the board keeps the full width for the
	# question and answers instead of clipping the card and the speaker.
	_bus = _build_illustration()
	if _bus != null and is_instance_valid(_bus) and not adaptive:
		var right_pack := _quiz_panel_with_header(k, Localization.t("see_the_physics"),
			ThemeFactory.COLORS["blue_500"], ThemeFactory.COLORS["navy_700"], false)
		var right_panel: PanelContainer = right_pack[0]
		var right: VBoxContainer = right_pack[1]
		right_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		right_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		right_panel.size_flags_stretch_ratio = 1.0
		_bus.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_bus.size_flags_vertical = Control.SIZE_EXPAND_FILL
		right.add_child(_bus)
		content.add_child(right_panel)

	# No navigation or score footer: the learner moves through the run by
	# answering and by the feedback modal's CONTINUE. Nothing else.

	# ---- feedback modal (CORRECT!/NOT QUITE!) ---
	_build_feedback_modal(k)
	_build_progress_tracker(k)
	_build_pause_menu()

	# All children now exist. Sort the whole container tree once synchronously
	# against the root's real anchored rect: the deferred first pass ran while
	# the rect was still 0x0, and the resize notifications were swallowed while
	# that pass was pending, which left the HUD, strip and board at zero.
	_sort_containers(root)

## Lays out every container from the top down against the sizes their parents
## have just given them. Godot's own sort is deferred, and a UI built inside
## _ready() can miss the resize that follows the first 0x0 pass; this makes the
## sizing deterministic for the initial frame and after each question load.
func _sort_containers(node: Node) -> void:
	if node is Container:
		node.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for child in node.get_children():
		_sort_containers(child)

## The quiz was resized (rotation, a window drag, a host that mounts the scene
## at its final size after _ready). Sort immediately rather than deferring, so
## the HUD, progress strip and board all see the new rect in the same pass.
func _on_layout_root_resized() -> void:
	if is_instance_valid(_layout_root):
		_layout_root.notification(Container.NOTIFICATION_SORT_CHILDREN)

func _quiz_chip(k: float, bg: Color, border: Color) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(0, maxf(34.0, 42.0 * k))
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(7.0, 9.0 * k)))
	sb.content_margin_left = int(8 * k)
	sb.content_margin_right = int(8 * k)
	sb.content_margin_top = int(5 * k)
	sb.content_margin_bottom = int(5 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = border
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	panel.add_theme_stylebox_override("panel", sb)
	return panel

## A clean parchment panel with a consistent gold border. Used for both the
## question board and the contextual illustration.
func _quiz_panel_with_header(k: float, title: String, accent: Color,
		border: Color, prominent: bool) -> Array:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(maxf(10.0, 13.0 * k)))
	sb.content_margin_left = int(8 * k)
	sb.content_margin_right = int(8 * k)
	sb.content_margin_top = int(6 * k)
	sb.content_margin_bottom = int(6 * k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 4
	sb.border_color = AdventureHud.GOLD_DEEP if prominent else AdventureHud.GOLD
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	panel.add_theme_stylebox_override("panel", sb)
	panel.clip_contents = true

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", int(4 * k))
	panel.add_child(content)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", int(6 * k))
	content.add_child(header)
	var dot := PanelContainer.new()
	dot.custom_minimum_size = Vector2(maxf(12.0, 16.0 * k), maxf(12.0, 16.0 * k))
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var dsb := StyleBoxFlat.new()
	dsb.bg_color = accent
	dsb.set_corner_radius_all(int(maxf(6.0, 8.0 * k)))
	dot.add_theme_stylebox_override("panel", dsb)
	header.add_child(dot)
	var label := UIKit.label(title, maxi(7, int(9 * k)), border, &"black")
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(label)
	return [panel, content]


## The parchment content surface used by the segmented progress tracker. It
## remains compact enough for narrow landscape phones.
func _quiz_panel(k: float) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(0, maxf(44.0, 48.0 * k))
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var content := MarginContainer.new()
	panel.add_child(content)
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	sb.content_margin_left = int(6 * k)
	sb.content_margin_right = int(6 * k)
	sb.content_margin_top = int(3 * k)
	sb.content_margin_bottom = int(3 * k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 4
	sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	panel.add_theme_stylebox_override("panel", sb)
	return panel

## The law context used by the official/Progress Check HUD. Subclasses set it
## explicitly; Practice defaults to the active law only for its own visuals.
func _law_id_for_hud() -> String:
	for p in get_property_list():
		if str(p.get("name", "")) == "law_id":
			return str(get("law_id"))
	return GameState.current_law

## Practice Mode and the official run share the engine. Only the official
## Progress Check asks for the branded assessment HUD.
func _use_progress_check_hud() -> bool:
	return false

## Builds the segmented 0/total progress strip under the HUD. Completed
## questions are green, the current question is gold, and unanswered gaps are
## muted slate. The strip is rebuilt per question so a resumed run is honest.
func _build_progress_tracker(_k_value: float) -> void:
	if _progress_tracker == null:
		return
	for child in _progress_tracker.get_children():
		child.queue_free()
	_progress_segments.clear()
	for i in _total:
		var segment := PanelContainer.new()
		segment.name = "ProgressSegment%d" % i
		# A narrow floor, not a fixed 14 px: twenty segments must fit a 360 px
		# phone beside the counter and timer. EXPAND_FILL stretches them to the
		# full strip on wider screens.
		segment.custom_minimum_size = Vector2(maxf(3.0, 4.0 * _k()), maxf(8.0, 9.0 * _k()))
		segment.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		segment.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(int(maxf(4.0, 6.0 * _k())))
		sb.content_margin_top = 0
		sb.content_margin_bottom = 0
		segment.add_theme_stylebox_override("panel", sb)
		_progress_tracker.add_child(segment)
		_progress_segments.append(segment)
	_refresh_progress_tracker()

## Paints the segmented tracker from actual question progress.
func _refresh_progress_tracker() -> void:
	for i in _progress_segments.size():
		var sb := _progress_segments[i].get_theme_stylebox("panel") as StyleBoxFlat
		if (i < _current) or (i == _current and _answered):
			sb.bg_color = ThemeFactory.COLORS["green_500"]
		elif i == _current:
			sb.bg_color = ThemeFactory.COLORS["orange_400"]
		else:
			sb.bg_color = Color("9CA8B4")

## The timer ring, deliberately compact so the strip stays a strip.
func _timer_ring(k: float) -> Control:
	var holder := PanelContainer.new()
	var d: float = maxf(36.0, 44.0 * k)
	holder.custom_minimum_size = Vector2(d, d)
	holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0)
	sb.set_corner_radius_all(int(d * 0.5))
	sb.border_width_left = 4
	sb.border_width_right = 4
	sb.border_width_top = 4
	sb.border_width_bottom = 4
	sb.border_color = ThemeFactory.COLORS["coral_500"]
	holder.add_theme_stylebox_override("panel", sb)
	holder.name = "Ring"

	var l := UIKit.label(str(_total), maxi(18, int(24 * k)),
		ThemeFactory.COLORS["coral_600"], &"black")
	l.name = "Label"
	l.horizontal_alignment = 1
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	holder.add_child(l)
	return holder

## Builds the feedback modal overlay: dim background + centered panel.
func _build_feedback_modal(k: float) -> void:
	_modal_dim = ColorRect.new()
	_modal_dim.color = Color(0.02, 0.07, 0.16, 0.62)
	_modal_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_modal_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_dim.visible = false
	_modal_dim.z_index = 50
	add_child(_modal_dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_modal_dim.add_child(center)

	_feedback_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(maxf(22.0, 24.0 * k)))
	sb.content_margin_left = int(12 * k)
	sb.content_margin_right = int(12 * k)
	sb.content_margin_top = int(10 * k)
	sb.content_margin_bottom = int(10 * k)
	sb.border_width_left = 5
	sb.border_width_right = 5
	sb.border_width_top = 5
	sb.border_width_bottom = 6
	sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(sb, "raised", 0.24)
	_feedback_panel.add_theme_stylebox_override("panel", sb)
	_feedback_panel.clip_contents = true
	_feedback_panel.custom_minimum_size = Vector2(maxf(320.0, 500.0 * k), 0)
	_feedback_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(_feedback_panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", int(2 * k))
	root.alignment = BoxContainer.ALIGNMENT_CENTER
	_feedback_panel.add_child(root)

	# The verdict ribbon is the focal point. Custom drawing gives it the same
	# parchment/gold game treatment as the ribbon asset, while the text remains
	# a normal Label so localization and text scale still reach it.
	var ribbon := VerdictRibbon.new()
	ribbon.name = "VerdictRibbon"
	ribbon.k = k
	root.add_child(ribbon)
	_modal_ribbon = ribbon
	_modal_title = ribbon.title_label
	_modal_title.add_theme_font_override("font", ThemeFactory.font(&"black"))
	_modal_title.add_theme_color_override("font_color", ThemeFactory.COLORS["white"])
	_modal_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.35))
	TextScale.apply_to_label(_modal_title, "label", maxi(16, int(33.0 * k)))

	# Large verdict emblem directly under the ribbon.
	_modal_mark = CheckBadge.new()
	_modal_mark.name = "VerdictEmblem"
	_modal_mark.k = k
	_modal_mark.custom_minimum_size = Vector2(maxf(64.0, 72.0 * k), maxf(52.0, 58.0 * k))
	_modal_mark.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	root.add_child(_modal_mark)
	_modal_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var content := HBoxContainer.new()
	content.add_theme_constant_override("separation", int(10 * k))
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(content)

	# The verdict Newton sits on the left of the copy. Which one is shown is
	# decided per verdict in `_show_feedback_modal`; the happy illustration is
	# the default because that is what the captures seed.
	_mascot_happy = load("res://assets/branding/happy.png") as Texture2D
	_mascot_sad = load("res://assets/branding/sad.png") as Texture2D
	var mascot := TextureRect.new()
	mascot.name = "NewtonMascot"
	mascot.texture = _mascot_happy
	mascot.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
	mascot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mascot.custom_minimum_size = Vector2(maxf(120.0, 142.0 * k), maxf(150.0, 176.0 * k))
	mascot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mascot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(mascot)
	_modal_mascot = mascot

	var copy := VBoxContainer.new()
	copy.add_theme_constant_override("separation", int(6 * k))
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	content.add_child(copy)

	_modal_message = UIKit.label("", maxi(12, int(19 * k)),
		AdventureHud.NAVY, &"black")
	_modal_message.autowrap_mode = TextServer.AUTOWRAP_WORD
	_modal_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_modal_message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy.add_child(_modal_message)

	var explanation_card := PanelContainer.new()
	var exp_sb := StyleBoxFlat.new()
	exp_sb.bg_color = Color("FFF8E8")
	exp_sb.set_corner_radius_all(int(maxf(10.0, 12.0 * k)))
	exp_sb.content_margin_left = int(10 * k)
	exp_sb.content_margin_right = int(10 * k)
	exp_sb.content_margin_top = int(7 * k)
	exp_sb.content_margin_bottom = int(7 * k)
	exp_sb.border_width_left = 2
	exp_sb.border_width_right = 2
	exp_sb.border_width_top = 2
	exp_sb.border_width_bottom = 2
	exp_sb.border_color = AdventureHud.GOLD
	ThemeFactory.apply_shadow(exp_sb, "raised", 0.08)
	explanation_card.add_theme_stylebox_override("panel", exp_sb)
	copy.add_child(explanation_card)

	_modal_explain = UIKit.label("", maxi(8, int(11 * k)),
		AdventureHud.NAVY, &"semibold")
	_modal_explain.autowrap_mode = TextServer.AUTOWRAP_WORD
	_modal_explain.custom_minimum_size = Vector2(maxf(200.0, 320.0 * k), int(42 * k))
	_modal_explain.autowrap_mode = TextServer.AUTOWRAP_WORD
	_modal_explain.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	explanation_card.add_child(_modal_explain)

	_modal_provenance = UIKit.label("", maxi(6, int(8 * _k())),
		ThemeFactory.COLORS["text_muted"], &"regular")
	_modal_provenance.autowrap_mode = TextServer.AUTOWRAP_WORD
	_modal_provenance.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_modal_provenance.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_modal_provenance.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_modal_provenance.visible = false
	copy.add_child(_modal_provenance)

	# The gold reward badge. It is hidden for every non-award because awards
	# belong to officially correct official answers only.
	_modal_reward = PanelContainer.new()
	var reward_sb := StyleBoxFlat.new()
	reward_sb.bg_color = ThemeFactory.COLORS["amber_500"]
	reward_sb.set_corner_radius_all(int(maxf(12.0, 15.0 * k)))
	reward_sb.content_margin_left = int(10 * k)
	reward_sb.content_margin_right = int(10 * k)
	reward_sb.content_margin_top = int(4 * k)
	reward_sb.content_margin_bottom = int(4 * k)
	reward_sb.border_width_left = 2
	reward_sb.border_width_right = 2
	reward_sb.border_width_top = 2
	reward_sb.border_width_bottom = 2
	reward_sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(reward_sb, "raised", 0.14)
	_modal_reward.add_theme_stylebox_override("panel", reward_sb)
	_modal_reward.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var reward_row := HBoxContainer.new()
	_modal_reward.add_child(reward_row)
	var star := TextureRect.new()
	star.texture = load("res://assets/icons/lucide/star.svg") as Texture2D
	star.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	star.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	star.custom_minimum_size = Vector2(maxf(22.0, 27.0 * k), maxf(22.0, 27.0 * k))
	star.modulate = ThemeFactory.COLORS["orange_700"]
	star.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reward_row.add_child(star)
	_modal_xp_label = UIKit.label("", maxi(12, int(18 * _k())),
		AdventureHud.NAVY, &"black")
	_modal_xp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	reward_row.add_child(_modal_xp_label)
	copy.add_child(_modal_reward)
	_modal_reward.visible = false

	# On extremely constrained heights the mascot is omitted, leaving the full
	# explanation column rather than clipping the CONTINUE control.
	if get_viewport_rect().size.y < 390.0 or get_viewport_rect().size.x < 540.0:
		mascot.visible = false
		content.move_child(copy, 0)

	_continue_button = RefUI.sim_button(Localization.t("continue"), "go", k)
	_set_continue_accent(_continue_button, ThemeFactory.COLORS["green_500"])
	_continue_button.name = "ContinueButton"
	_continue_button.custom_minimum_size = Vector2(maxf(190.0, 260.0 * k),
		maxf(48.0, 52.0 * k))
	_continue_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_continue_button.pressed.connect(_on_continue_pressed)
	root.add_child(_continue_button)

## Re-tints the Continue control per verdict. The correct modal keeps the
## shared green, the wrong/timed-out verdict mirrors in coral, and the
## under-review verdict mirrors in orange - so the button always belongs to
## the verdict on show instead of staying green on a red board. The disabled
## look stays neutral for every verdict.
func _set_continue_accent(btn: Button, bg: Color) -> void:
	var k := _k()
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg if st == "normal" \
			else (bg.lightened(0.08) if st == "hover" else bg.darkened(0.12))
		sb.set_corner_radius_all(ThemeFactory.radius("md"))
		sb.content_margin_left = 14
		sb.content_margin_right = 14
		var w: int = ThemeFactory.stroke("thin")
		sb.border_width_left = w
		sb.border_width_right = w
		sb.border_width_top = w
		sb.border_width_bottom = w
		sb.border_color = bg.darkened(0.25)
		btn.add_theme_stylebox_override(st, sb)
	var dis := StyleBoxFlat.new()
	dis.bg_color = ThemeFactory.COLORS["charcoal_500"]
	dis.set_corner_radius_all(ThemeFactory.radius("md"))
	dis.content_margin_left = 14
	dis.content_margin_right = 14
	dis.border_width_left = ThemeFactory.stroke("thin")
	dis.border_width_right = ThemeFactory.stroke("thin")
	dis.border_width_top = ThemeFactory.stroke("thin")
	dis.border_width_bottom = ThemeFactory.stroke("thin")
	dis.border_color = dis.bg_color.darkened(0.25)
	btn.add_theme_stylebox_override("disabled", dis)

# ------------------------------------------------------------------ pause
func _build_pause_menu() -> void:
	_pause_menu = PauseMenu.new()
	_pause_menu.context_line = _run_title()
	if not _pause_exit_label.is_empty():
		_pause_menu.exit_label = _pause_exit_label
	# The overlay keeps running while everything under it stops. Without this the
	# menu would be disabled by the same line that pauses the quiz, and the RESUME
	# button would be the one control that stopped responding.
	_pause_menu.process_mode = Node.PROCESS_MODE_ALWAYS
	_pause_menu.on_pause_changed = _on_pause_changed
	_pause_menu.restart_pressed.connect(_on_pause_restart)
	_pause_menu.settings_pressed.connect(_on_pause_settings)
	_pause_menu.exit_pressed.connect(_on_pause_exit)
	add_child(_pause_menu)

func _open_pause() -> void:
	if _pause_menu == null or not is_instance_valid(_pause_menu) or _pause_menu.is_open():
		return
	_pause_menu.open()

## Public name, matching SimulationBase, so the Router can put the menu back
## when the learner returns from Settings.
func open_pause_menu() -> void:
	_open_pause()

func _on_pause_changed(paused: bool) -> void:
	_paused = paused
	# DISABLED, not a paused TREE. Pausing the tree would also stop the Router and
	# every other autoload, which is exactly the deadlock the labs were moved away
	# from. Disabling this subtree stops the demonstration, the reveal animations
	# and the answer tiles, and leaves navigation alive.
	process_mode = Node.PROCESS_MODE_DISABLED if paused else Node.PROCESS_MODE_INHERIT
	if paused:
		AudioManager.sfx("click")
		AudioManager.duck_music(true)
	else:
		# Resume has to lift the duck as well. It only came back up on the next
		# NEXT press, so the music sat at -24 dB for the rest of the question -
		# and re-ducked every time a Settings visit re-opened this menu.
		AudioManager.duck_music(false)

func _on_pause_restart() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	# RESTART means the whole quiz again, not just this question: that is the
	# action a learner wants from a pause menu in a five-question run.
	_points = 0
	_correct_count = 0
	_current = 0
	_wrong_answers.clear()
	# The run's answer set goes with the rest of its state. Leaving it would
	# make the new run submit the abandoned run's answers alongside its own -
	# which the server would reject as duplicate question ids, or worse, accept
	# as a complete set that describes a run that never happened.
	_settled.clear()
	_load_question()

## Android Back inside the quiz opens the pause menu rather than leaving, so a
## stray back gesture cannot silently end a run and lose the score.
##
## While the verdict is on show there is nothing to go back TO: the answer is
## already recorded and the transition is armed. Back is consumed outright
## there, because opening the pause overlay underneath the modal's dim would
## put a menu behind a full-screen tap blocker - and skipping the modal would
## be a way around the evaluation. Deterministic either way.
func handle_android_back() -> bool:
	if _state == STATE_FEEDBACK or _state == STATE_TRANSITION \
			or _state == STATE_COMPLETE:
		return true
	return GameplayShell.handle_gameplay_back(_pause_menu)

## A fingerprint of the illustration panel's own clock, for the pause harness.
##
## The quiz has no rigid bodies, but "animation actually pauses" is still a
## question with a right answer, and this is what answers it: the panel's `_t`
## stops advancing while the overlay is up, and the harness compares it before,
## during and after.
func _activity_probe() -> Vector2:
	var x: float = NAN
	if _bus != null and is_instance_valid(_bus) and _bus.has_method("reset_demo"):
		for p in _bus.get_property_list():
			if str(p.get("name", "")) == "_t":
				x = float(_bus.get("_t"))
				break
	return Vector2(x, _answered)

# ------------------------------------------------------------------ question

func _load_question() -> void:
	_answered = false
	_state = STATE_QUESTION_ACTIVE
	_time_left = QUESTION_SECONDS
	_last_tick = -1
	_update_timer_label()
	_shown = _shuffled(_resolve_question(_current))
	_question_label.text = str(_shown.get("q", ""))
	# The label's WIDTH comes from the card, not from the full natural text
	# width: forcing the natural width made the card wider than a phone and
	# pushed it off-screen. Keep a small floor so it can never collapse to a
	# sliver, and size the HEIGHT for the lines the text will wrap to at the
	# narrowest phone width, so a long question is never clipped to one line.
	var qtext := str(_shown.get("q", ""))
	var qfont := _question_label.get_theme_font("font")
	if qfont != null:
		var fs := _question_label.get_theme_font_size("font_size")
		var measured := qfont.get_string_size(qtext, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var floor_w := maxf(120.0, 150.0 * _k())
		var vp_w := get_viewport_rect().size.x
		var wrap_w := maxf(floor_w, vp_w - 110.0 * _k())
		var lines := maxi(1, int(ceil(measured.x / wrap_w)))
		var line_h := qfont.get_height(fs)
		_question_label.custom_minimum_size = Vector2(
			floor_w, lines * line_h + 6.0 * _k())
	if bool(_shown.get("under_review", false)):
		_question_label.text += "\n\n" + Localization.t("under_review_question")
	_counter_label.text = Localization.tf("question_x_of_y", [_current + 1, _total])
	_refresh_progress_tracker()
	# The text and the label's minimum size just changed, so lay the container
	# tree out again against the real widths instead of the empty-label pass.
	_sort_containers(_layout_root)
	# The speaker reads the question the learner is looking at, in the
	# language the question is written in. The control is RE-POINTED, not
	# rebuilt: one control, one hundred and fifty questions.
	RefKit.set_say_text(_say_control, str(_shown.get("q", "")))
	if _question_card != null and is_instance_valid(_question_card):
		_question_card.pivot_offset = _question_card.size * 0.5
		_question_card.modulate.a = 0.0
		var rest: float = _question_card.position.y
		_question_card.position.y = rest + 14.0
		var qtw := _question_card.create_tween()
		qtw.set_parallel(true)
		qtw.tween_property(_question_card, "modulate:a", 1.0, 0.22)
		qtw.tween_property(_question_card, "position:y", rest, 0.26) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if _bus != null and is_instance_valid(_bus) and _bus.has_method("set_question"):
		_bus.call("set_question", str(_shown.get("id", "")))
	if _bus != null and is_instance_valid(_bus) and _bus.has_method("reset_demo"):
		_bus.call("reset_demo")
	# A new question starts CLEAN: the verdict modal, the tick, the cross, the
	# XP pop and every answer tile's state from the previous question are all
	# cleared here, so nothing can leak from Question N into Question N+1.
	_hide_feedback_modal()
	_clear_feedback_marks()

	for b in _answer_buttons:
		if is_instance_valid(b):
			b.queue_free()
	_answer_buttons.clear()

	var answers: Array = _shown.get("answers", [])
	var letters := ["A", "B", "C", "D"]
	for i in mini(answers.size(), 4):
		var btn := _answer_tile("%s)   %s" % [letters[i], str(answers[i])], i, _k())
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_answer.bind(i))
		_answers_ref.add_child(btn)
		_answer_buttons.append(btn)
		Motion.card_enter(btn, float(i) * 0.05)
	# The answer tiles just changed the answers column's minimum size. Lay the
	# tree out again so the tiles take the card's width instead of the empty
	# column's width from the pass above.
	_sort_containers(_layout_root)
	# Every question gets its own full countdown. `_answer_current` stops the
	# clock when an answer is taken - it has to, or a locked question would keep
	# losing time - and restarting it HERE is what keeps the ring alive for
	# questions 2 to 10 instead of freezing on whatever the first question left.
	# `_tick` itself returns early while the pause overlay is up, so starting it
	# unconditionally cannot leak time during a pause.
	if _timer != null:
		_timer.start()

## One question with its answer options in a shuffled order, and `correct`
## remapped onto that order.
##
## The shuffle is keyed by question id and stored, so the SAME question always
## shows the SAME arrangement within a run. Re-rolling on every visit would let a
## learner farm the same item by retrying until the right answer lands under the
## letter they always tap.
func _shuffled(q: Dictionary) -> Dictionary:
	if q.is_empty():
		return {}
	var qid: String = str(q.get("id", ""))
	var answers: Array = (q.get("answers", []) as Array).duplicate()
	var correct: int = int(q.get("correct", 0))

	var order: Array = _shuffles.get(qid, [])
	if order.size() != answers.size():
		order = []
		for i in answers.size():
			order.append(i)
		# Fisher-Yates. Randomness is fine here - the point is that no fixed
		# letter is reliably right.
		for i in range(order.size() - 1, 0, -1):
			var j: int = randi() % (i + 1)
			var tmp: Variant = order[i]
			order[i] = order[j]
			order[j] = tmp
		_shuffles[qid] = order

	var shuffled: Array = []
	var new_correct: int = 0
	for i in order.size():
		shuffled.append(answers[int(order[i])])
		if int(order[i]) == correct:
			new_correct = i
	var out: Dictionary = q.duplicate()
	out["answers"] = shuffled
	out["correct"] = new_correct
	# The ORIGINAL bank index of the key, carried alongside the display index.
	#
	# `out["correct"]` above is a DISPLAY position and is only meaningful together
	# with `order`. Anything that needs the bank's own numbering - recording an
	# answer, finding a wrong option to stand in for a timeout - must not have to
	# invert the shuffle a second time, because inverting it against the wrong
	# space silently records the RIGHT answer for a learner who ran out of time.
	out["bank_correct"] = correct
	return out

func _on_answer(index: int) -> void:
	# One question, one answer, one scoring event. The state check is what makes
	# a second tap - or a tap on a tile the verdict has already locked - a no-op
	# rather than a second entry in the score.
	if _answered or _state != STATE_QUESTION_ACTIVE:
		return
	_answer_current(index, false)

## Appends one `{qid, choice}` pair to `_settled`, translated back to the
## ORIGINAL bank index.
##
## ## A TIMEOUT STILL RECORDS AN ANSWER
##
## A clock expiry has no tile to translate, but the server requires one entry per
## question and scores whatever it is sent against the key. Leaving it out would
## make the submission incomplete and the whole attempt permanently unsyncable -
## and the learner would be punished for running out of time on a question.
##
## So a timeout records the FIRST ORIGINAL option that is not the correct one.
## This is a deliberate, visible choice rather than a neat one: the learner did
## not answer, and the server will mark it wrong, which is exactly how the app
## scored it on screen (`_correct_count` was not incremented). What matters is
## that the recorded answer is wrong, so the server's independent recomputation
## agrees with the local score. If this ever picked the correct option, the
## server would compute a HIGHER score than the learner was shown, and the record
## would contradict itself.
##
## `answers` is the shuffled list, so a timeout must consult the ORIGINAL key
## via the same shuffle mapping a tap uses - `order[original] == display`.
func _record_settled(q: Dictionary, index: int, timed_out: bool) -> void:
	var qid: String = str(q.get("id", ""))
	if qid.is_empty():
		return
	var answers: Array = q.get("answers", [])
	if answers.is_empty():
		return
	var order: Array = _shuffles.get(qid, [])
	# `_shuffled` builds `shuffled[i] = answers[order[i]]`, so it walks the
	# display position to find the original one - never the other way round.
	var choice: int = -1
	if not timed_out and index >= 0 and index < order.size():
		choice = int(order[index])
	elif order.size() > 1:
		# A timeout has no tile, so a wrong option stands in for it.
		#
		# `order[i]` is an ORIGINAL index and `bank_correct` is the ORIGINAL index
		# of the key, so this comparison is entirely within one space. It used to
		# compare `order[i]` against `q["correct"]`, which is the DISPLAY
		# position - mixing the two meant that whenever the correct tile happened
		# to be shown first the loop took the first non-matching original and, by
		# coincidence, landed on the correct one. The learner saw a wrong answer
		# and the stored record said right, and the server's independent scoring
		# would have credited a question the learner never got.
		var key_index: int = int(q.get("bank_correct", 0))
		var found: bool = false
		choice = int(order[0])
		for i in order.size():
			if int(order[i]) != key_index:
				choice = int(order[i])
				found = true
				break
		if not found:
			# Every original index matched the key, which is only possible on a
			# degenerate bank. Fall back to the first option rather than claiming
			# an answer that was not chosen.
			choice = int(order[0])
	if choice < 0:
		# A one-option question has no wrong answer to stand in for a timeout.
		# Recording the only option is the honest floor: it is the same value the
		# learner would have got by tapping, and a bank like that is not
		# assessable anyway.
		choice = 0
	_settled.append({"qid": qid, "choice": choice})

## The answers for this run, for an official attempt to record.
##
## A COPY, so a caller cannot mutate the run's own state - and sorted by
## question id, so the order is the bank's rather than the order the learner
## happened to meet the questions in. The server canonicalises anyway, so this
## is about making the local record readable and stable, not about the wire
## format.
func settled_answers() -> Array:
	var out: Array = _settled.duplicate(true)
	out.sort_custom(func(a, b): return str(a.get("qid", "")) < str(b.get("qid", "")))
	return out

## How many questions this run has settled. Used by the official quiz to refuse
## to record a partial set, rather than sending one and having it rejected.
func settled_count() -> int:
	return _settled.size()

## Replaces the settled answer set with one carried across a save/restore.
##
## Used by the official quiz when it resumes a run after a Settings visit. The
## entries are re-normalised to `{qid, choice}` with an integer `choice`, and
## anything malformed is DROPPED rather than restored, so a damaged snapshot
## cannot put a bad value into an official attempt record.
func _restore_settled(entries: Array) -> void:
	_settled.clear()
	for e in entries:
		if not (e is Dictionary):
			continue
		var qid: String = str((e as Dictionary).get("qid", "")).strip_edges()
		var choice: Variant = (e as Dictionary).get("choice")
		if qid.is_empty():
			continue
		if choice is float:
			if not is_equal_approx(choice, floor(choice)):
				continue
			choice = int(choice)
		if not (choice is int) or int(choice) < 0:
			continue
		_settled.append({"qid": qid, "choice": int(choice)})

## Which state the quiz is in, by name. Read by the harnesses, and by anyone
## asking "is it safe to tap?" without duplicating the constant table.
func quiz_state() -> String:
	match _state:
		STATE_QUESTION_ACTIVE: return "QUESTION_ACTIVE"
		STATE_ANSWER_LOCKED: return "ANSWER_LOCKED"
		STATE_FEEDBACK: return "FEEDBACK"
		STATE_TRANSITION: return "TRANSITION"
		STATE_COMPLETE: return "COMPLETE"
	return "UNKNOWN"

## Records the answer, whether it came from a tap or from the clock running out.
##
## `index` is the tile tapped, or -1 on a timeout. A timeout is scored as a wrong
## answer rather than as "no answer", so the totals always add up.
func _answer_current(index: int, timed_out: bool) -> void:
	if _answered:
		return
	_answered = true
	_state = STATE_ANSWER_LOCKED
	if _timer != null:
		_timer.stop()
	AudioManager.duck_music(true)

	var q: Dictionary = _shown
	var answers: Array = q.get("answers", [])
	var correct_idx: int = int(q.get("correct", 0))
	var review: bool = bool(q.get("under_review", false))
	var correct: bool = (not timed_out) and index == correct_idx

	_record_settled(q, index, timed_out)

	if review:
		# The item is shown for transparency but is not scored: the source data
		# and key disagree, so awarding or deducting a point would teach a
		# disputed answer as if it were verified.
		for i in _answer_buttons.size():
			var rb: Button = _answer_buttons[i]
			rb.disabled = true
			if i == index:
				_style_tile(rb, ThemeFactory.COLORS["orange_500"],
					ThemeFactory.COLORS["white"])
		var review_explain: String = _show_feedback_modal(false, timed_out, q)
		_voice_feedback(false, timed_out, true, review_explain)
		_state = STATE_FEEDBACK
		return

	if correct:
		_correct_count += 1
		_points += POINTS_PER_CORRECT
		AudioManager.sfx("correct")
		Motion.answer_correct(_answer_buttons[index])
		_spawn_xp(index)
	else:
		if not timed_out:
			AudioManager.sfx("wrong")
		if index >= 0 and index < _answer_buttons.size():
			Motion.answer_wrong(_answer_buttons[index])
			# The cross marks the tile that was tapped; the tick below marks the
			# one that was right. Learning, not shaming - no shake, no red flash.
			_spawn_cross(index)
		_wrong_answers.append({
			# The ORIGINAL question number, not the position in this list. A wrong
			# answer from Question 7 is the second item here when only two questions
			# were missed, and labelling it "Q2" made the review describe a
			# different question than the one the learner actually got wrong.
			"number": _current + 1,
			"question": str(q.get("q", "")),
			"your_answer": "" if timed_out
				else str(answers[index]) if index < answers.size() else "",
			"correct_answer": str(answers[correct_idx]) if correct_idx < answers.size() else "",
			"explain": str(q.get("explain", "")),
			# The feedback modal already names an explanation that is not the
			# source's own text. The review screen is the other place a learner
			# reads that explanation, so carry the same label with the record
			# instead of dropping it when the modal closes.
			"provenance": _provenance_note(q, false),
			"timed_out": timed_out,
		})

	_refresh_progress_tracker()
	if _bus != null and is_instance_valid(_bus) and _bus.has_method("play_demo"):
		_bus.call("play_demo", correct)

	for i in _answer_buttons.size():
		var btn: Button = _answer_buttons[i]
		btn.disabled = true
		if i == correct_idx:
			_style_tile(btn, ThemeFactory.COLORS["green_500"], ThemeFactory.COLORS["white"])
		elif i == index and not correct:
			_style_tile(btn, ThemeFactory.COLORS["coral_500"], ThemeFactory.COLORS["white"])
		else:
			_style_tile(btn, Color(1, 1, 1, 0.85), ThemeFactory.COLORS["text_dark"])

	_spawn_check(correct_idx)
	var explain: String = _show_feedback_modal(correct, timed_out, q)
	_voice_feedback(correct, timed_out, false, explain)
	_state = STATE_FEEDBACK

func _on_continue_pressed() -> void:
	if _state != STATE_FEEDBACK:
		return
	if _continue_button != null and is_instance_valid(_continue_button):
		_continue_button.disabled = true
	_state = STATE_TRANSITION
	_hide_feedback_modal()
	AudioManager.duck_music(false)
	if _current < _total - 1:
		_current += 1
		_load_question()
		return
	_finish_quiz()

## Shows the feedback modal with CORRECT!/NOT QUITE! and explanation.
##
## The modal is the whole verdict: verdict line, the correct answer when the
## learner needs it, then the existing question explanation. It eases in through
## the shared Motion helper rather than a private tween, and the dim behind it
## doubles as the tap blocker - nothing underneath can be pressed while it is up.
## The modal is the whole verdict, so it also hands the explanation it chose
## back to the caller - the voice speaks exactly what is on screen, sentence
## for sentence.
func _show_feedback_modal(correct: bool, timed_out: bool, q: Dictionary) -> String:
	var explain: String = str(q.get("explain", ""))
	var answer_text := _correct_answer_text(q)
	var review: bool = bool(q.get("under_review", false))
	var note: String = str(q.get("answer_note", ""))
	var answer_line := ""
	var reward_xp: int = POINTS_PER_CORRECT if (correct and not review) else 0
	if not review and correct:
		_modal_title.text = Localization.t("correct_title")
		_modal_message.text = Localization.t("correct_message")
		_modal_ribbon.set_accent(ThemeFactory.COLORS["green_500"],
			ThemeFactory.COLORS["green_700"])
		_modal_mark.accent = ThemeFactory.COLORS["green_500"]
		_modal_mark.accent_dark = ThemeFactory.COLORS["green_700"]
		_modal_mark.incorrect = false
		_modal_mascot.texture = _mascot_happy
	elif timed_out:
		_modal_title.text = Localization.t("time_up")
		_modal_message.text = "%s - %s: %s" % [Localization.t("time_up_message"),
			Localization.t("correct_answer_label"), answer_text]
		_modal_ribbon.set_accent(ThemeFactory.COLORS["coral_500"],
			ThemeFactory.COLORS["coral_700"])
		_modal_mark.accent = ThemeFactory.COLORS["coral_500"]
		_modal_mark.accent_dark = ThemeFactory.COLORS["coral_700"]
		_modal_mark.incorrect = true
		_modal_mascot.texture = _mascot_sad
	elif review:
		_modal_title.text = Localization.t("under_review_title")
		_modal_message.text = Localization.t("under_review_message")
		_modal_ribbon.set_accent(ThemeFactory.COLORS["orange_500"],
			ThemeFactory.COLORS["orange_700"])
		_modal_mark.accent = ThemeFactory.COLORS["orange_500"]
		_modal_mark.accent_dark = ThemeFactory.COLORS["orange_700"]
		_modal_mark.incorrect = false
		_modal_mascot.texture = _mascot_happy
	else:
		_modal_title.text = Localization.t("try_again_title")
		_modal_message.text = Localization.t("not_quite_message")
		_modal_ribbon.set_accent(ThemeFactory.COLORS["coral_500"],
			ThemeFactory.COLORS["coral_700"])
		_modal_mark.accent = ThemeFactory.COLORS["coral_500"]
		_modal_mark.accent_dark = ThemeFactory.COLORS["coral_700"]
		_modal_mark.incorrect = true
		_modal_mascot.texture = _mascot_sad
		# The correct answer itself moves into the explanation card, so the
		# headline can stay encouraging instead of reading like a correction.
		answer_line = "%s: %s" % [Localization.t("correct_answer_label"),
			answer_text]
	if not answer_line.is_empty():
		explain = answer_line + "\n\n" + explain
	if review and not note.is_empty():
		explain = note + "\n\n" + explain
	if not review and not note.is_empty():
		explain = note + "\n\n" + explain
	_modal_explain.text = explain
	_modal_provenance.text = _provenance_note(q, review)
	_modal_provenance.visible = not _modal_provenance.text.is_empty()
	_modal_reward.visible = reward_xp > 0
	if _modal_reward.visible:
		_modal_xp_label.text = "+%d XP" % reward_xp
	if _continue_button != null and is_instance_valid(_continue_button):
		# CONTINUE is the blue, forward action in every verdict. The banner
		# carries the green/red judgement; colouring the button with it as well
		# made a wrong answer's only way forward look like a second warning.
		_set_continue_accent(_continue_button, ThemeFactory.COLORS["blue_600"])
		_continue_button.disabled = false
		_continue_button.visible = true
	_modal_dim.visible = true
	# The panel has just had new text set on it, and it was hidden - so its size
	# is whatever the last question left behind. `reset_size` recomputes it from
	# the content BEFORE the reveal reads `size` for the scale pivot, which is
	# what keeps the pop centred instead of growing out of the top-left corner.
	_feedback_panel.reset_size()
	Motion.reveal_in(_feedback_panel, 0.0, 0.95)
	# A short, single bounce on the verdict emblem for a correct answer. It is
	# the celebration; the panel itself only does its entrance, so nothing keeps
	# moving after the verdict is read. Motion honours the Graphics Quality
	# setting, and a wrong answer gets no celebratory beat at all.
	if correct and not review and _modal_mark != null and is_instance_valid(_modal_mark):
		Motion.badge_unlock_bounce(_modal_mark)
		if _modal_reward != null and _modal_reward.visible and is_instance_valid(_modal_reward):
			Motion.card_enter(_modal_reward, 0.06)
	return explain

func _hide_feedback_modal() -> void:
	_modal_dim.visible = false

## The provenance line under a feedback explanation: intentionally empty.
##
## Feedback presents the explanation itself as ordinary learning content;
## internal provenance annotations are not shown to learners. The caller
## hides the label when this returns empty.
func _provenance_note(_q: Dictionary, _review: bool) -> String:
	return ""

## The correct answer for the question on show, or "" when there is none.
func _correct_answer_text(q: Dictionary) -> String:
	var answers: Array = q.get("answers", [])
	var idx: int = clampi(int(q.get("correct", 0)), 0, maxi(0, answers.size() - 1))
	return str(answers[idx]) if idx < answers.size() else ""

## Drops the tick, the cross and the XP pop so the next question cannot
## inherit any of them. Called from `_load_question`, never from a tween
## callback - the screen must not depend on an animation finishing to be clean.
func _clear_feedback_marks() -> void:
	for mark in [_check_mark, _cross_mark]:
		if mark != null and is_instance_valid(mark):
			mark.queue_free()
	_check_mark = null
	_cross_mark = null
	if _xp_pop != null and is_instance_valid(_xp_pop):
		_xp_pop.queue_free()
	_xp_pop = null

## Speaks the verdict, then the explanation, through the existing speech path.
##
## The verdict line is drawn from the small energetic feedback pools in
## Localization (Kokoro-bundled for English, the device's Filipino voice for
## genuinely Tagalog lines), and the explanation the modal is already showing
## is read out as its own units so each part is looked up separately - the
## same lookup the rest of the app uses, so the same pronunciation rules
## apply verbatim. `speak_units` cancels any utterance already running, so a
## rapid answer can never stack two voices, and the modal's explanation text
## and this speech can never drift apart.
func _voice_feedback(correct: bool, timed_out: bool, review: bool = false,
		explanation: String = "") -> void:
	var lang: String = Localization.current_language
	var line: String = Localization.t("time_up") if timed_out \
		else Localization.t("under_review_title") if review \
		else pick_verdict_line(correct, lang)
	var units: Array = [line]
	if not explanation.strip_edges().is_empty():
		for part in explanation.split("\n\n", false):
			var body := str(part).strip_edges()
			if not body.is_empty():
				units.append(body)
	AudioManager.speak_units(units, lang)

## Picks the encouraging line the modal plays for a graded answer, from the
## small pool in Localization. Picked with the engine's shuffle RNG so the
## spoken line changes between questions without any bookkeeping.
func pick_verdict_line(correct: bool, lang: String) -> String:
	var pool: Array = []
	if lang == Localization.LANG_TL:
		pool = Localization.FEEDBACK_TL_CORRECT if correct else Localization.FEEDBACK_TL_INCORRECT
	else:
		pool = Localization.FEEDBACK_EN_CORRECT if correct else Localization.FEEDBACK_EN_INCORRECT
	return str(pool[randi() % pool.size()])

func _answer_tile(text: String, index: int, k: float) -> Button:
	var b := Button.new()
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	# A real touch target, sized to the viewport so the four cards fill the
	# panel on tall landscape screens instead of huddling at the top, keep
	# the full panel on ordinary landscape phones (44 px there - the four
	# cards still need to fit without scrolling), and fall back to the 56 px
	# floor on taller screens.
	var tile_floor: float = 44.0 if get_viewport_rect().size.y <= 400.0 \
		else maxf(56.0, 56.0 * k)
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN,
		clampf((get_viewport_rect().size.y - 235.0) / 4.7,
			tile_floor, 125.0 * k)))
	b.add_theme_font_override("font", ThemeFactory.font(&"semibold"))
	# The answer text is the thing the learner is choosing between, so it is sized
	# like it: 20-22 px at 1280x720. It was 13 px, which is smaller than the
	# question it answers.
	TextScale.apply_to(b, "button", maxi(15, int(21 * k)))
	b.clip_text = false
	b.autowrap_mode = TextServer.AUTOWRAP_WORD
	for st in ["font_color", "font_color_hover", "font_color_pressed", "font_focus_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["text_dark"])
	_style_tile(b, ThemeFactory.COLORS["blue_600"], ThemeFactory.COLORS["white"])
	Motion.make_interactive(b, 0.975, 1.0)
	return b

func _style_tile(btn: Button, bg: Color, fg: Color) -> void:
	btn.add_theme_color_override("font_color", fg)
	btn.add_theme_color_override("font_color_hover", fg)
	btn.add_theme_color_override("font_color_pressed", fg)
	btn.add_theme_color_override("font_disabled_color", fg)
	var k := _k()
	var light: bool = bg.r > 0.75 and bg.g > 0.75 and bg.b > 0.75
	var border: Color = ThemeFactory.COLORS["charcoal_500"] if light else bg.darkened(0.32)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(8.0, 12.0 * k)))
	sb.content_margin_left = int(16 * k)
	sb.content_margin_right = int(16 * k)
	sb.content_margin_top = int(10 * k)
	sb.content_margin_bottom = int(10 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = border
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	btn.add_theme_stylebox_override("normal", sb)
	var h := sb.duplicate()
	h.bg_color = bg.lightened(0.08)
	btn.add_theme_stylebox_override("hover", h)
	btn.add_theme_stylebox_override("pressed", h)
	btn.add_theme_stylebox_override("disabled", sb)
	btn.add_theme_stylebox_override("focus", sb)

## Pops a tick badge onto the correct tile.
func _spawn_check(answer_index: int) -> void:
	_spawn_badge(answer_index, false)

## Pops a cross badge onto the tile the learner tapped when it was wrong.
func _spawn_cross(answer_index: int) -> void:
	_spawn_badge(answer_index, true)

## Draws one verdict badge (tick or cross) beside an answer tile.
##
## Added as a child of the screen rather than of the Button, because a Button
## does not lay out free children: anything parented to it inherits the tile's
## own rect and cannot be positioned against the text. The badge waits one frame
## so the tile's final size is known before it is placed against it, and the
## handle is kept in `_check_mark` / `_cross_mark` so the NEXT question can
## clear it instead of painting over a fresh question.
func _spawn_badge(answer_index: int, cross: bool) -> void:
	if answer_index < 0 or answer_index >= _answer_buttons.size():
		return
	var k: float = _k()
	var d: float = 22.0 * k
	var mark: Control = CrossMark.new() if cross else CheckMark.new()
	if cross:
		_cross_mark = mark
	else:
		_check_mark = mark
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.size = Vector2(d, d)
	mark.z_index = 6
	add_child(mark)
	await get_tree().process_frame
	if not is_instance_valid(mark):
		return
	# Re-check the index AFTER the await. `_load_question` empties and rebuilds
	# `_answer_buttons`, and `process_frame` resumes after input has been
	# dispatched for the frame - so a learner who taps the correct tile and then
	# moves on inside the same frame used to land here with the array already
	# cleared, which is an out-of-bounds access on a tap pattern that is
	# completely ordinary on a touchscreen.
	if answer_index < 0 or answer_index >= _answer_buttons.size():
		mark.queue_free()
		return
	var btn: Button = _answer_buttons[answer_index]
	if not is_instance_valid(btn):
		mark.queue_free()
		return
	# Right-hand end of the tile: the answer text is left aligned, so this is
	# the one part of the tile that is reliably empty.
	mark.position = btn.global_position - global_position \
		+ Vector2(btn.size.x - d * 1.5, btn.size.y * 0.5 - d * 0.5)
	mark.pivot_offset = Vector2(d, d) * 0.5
	mark.scale = Vector2(0.2, 0.2)
	mark.modulate.a = 0.0
	var tw := mark.create_tween()
	tw.set_parallel(true)
	tw.tween_property(mark, "scale", Vector2.ONE, 0.34) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(mark, "modulate:a", 1.0, 0.14)

func _spawn_xp(answer_index: int) -> void:
	var k := _k()
	var l := UIKit.label("+%d XP" % POINTS_PER_CORRECT, int(16 * k),
		ThemeFactory.COLORS["orange_700"], &"black")
	# The tiles sit edge to edge, so there is no band above a tapped tile the
	# label can occupy - anchoring it "above the tile" used to paint it across
	# the tile above the tapped one. Start it centred ON the tapped tile (clear
	# of the right-hand verdict badge) and let the rise-and-fade carry it up.
	# Everything is clamped inside the frame so tiles scrolled out of the
	# answer list cannot push the pop off screen.
	var pop_size: Vector2 = l.get_minimum_size()
	var lh: float = pop_size.y
	var lw: float = pop_size.x
	var btn: Button = _answer_buttons[answer_index]
	var base: Vector2 = btn.global_position - global_position
	var view: Vector2 = get_viewport_rect().size
	var ly: float = clampf(base.y + btn.size.y * 0.5 - lh * 0.5, 2.0,
		maxf(2.0, view.y - lh - 2.0))
	var lx: float = clampf(base.x + btn.size.x * 0.5 - lw * 0.5, 2.0,
		maxf(2.0, view.x - lw - 2.0))
	l.position = Vector2(lx, ly)
	l.z_index = 5
	add_child(l)
	_xp_pop = l
	AudioManager.sfx("xp")
	var tw := l.create_tween()
	tw.tween_interval(0.4)
	tw.tween_callback(func() -> void: Motion.reward_pop(l, POINTS_PER_CORRECT))
	tw.tween_interval(1.0)
	tw.tween_callback(func() -> void:
		if is_instance_valid(l):
			l.queue_free()
	)
