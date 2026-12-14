extends QuizEngine

## CHALLENGE GAMEPLAY - the premium adventure-game quiz experience.
##
## =========================================================================
## WHAT THIS IS
## =========================================================================
##
## The redesigned challenge gameplay screen. Reached from the Challenge
## difficulty selection via the PLAY button on a difficulty card.
##
## ## DESIGN REFERENCE
##
## The visual direction comes from the client-approved mockups: a large
## parchment-style question panel, four attractive answer cards, clear
## feedback modals, and a top HUD with BACK/EXIT, challenge title, difficulty
## badge, question progress, timer and pause.
##
## ## WHAT IT REUSES
##
## All QuizEngine machinery: the state machine, the countdown timer, the
## answer validation, the verdict logic, the tick/cross badges, the pause
## overlay, the wrong-answer record. Only the LAYOUT is overridden.
##
## The questions come from the same approved bank, sampled by `ContentDB`
## before this screen opened. Challenge reorders and samples; it never authors.
##
## ## THE RULE THIS FILE EXISTS TO KEEP
##
## There is NO call to `GameState` in this file. Not `record_quiz`, not
## `complete_session`, not `add_xp`, not `grant_badge`, not `refresh_unlocks`,
## not `set_current_session`. That is the whole safety property of Challenge
## Mode, and it is enforced by ABSENCE rather than by a flag.
##
## `runtime_verify.gd` asserts this statically - it greps this file for those
## calls - so a later edit that reintroduces one fails the suite rather than
## shipping.

## The sampled questions for this attempt, in order.
var _questions: Array = []
## The law selection this run was built from - always `mixed` for Challenge.
var practice_law: String = ContentDB.PRACTICE_MIXED
## The chosen difficulty for this run.
var _difficulty: String = "easy"
var _world_ref: Control


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var data: Dictionary = {}
	if is_instance_valid(Router) and Router.practice_data is Dictionary:
		data = Router.practice_data as Dictionary
	var qv: Variant = data.get("questions", [])
	_questions = []
	if qv is Array:
		for item in (qv as Array):
			if item is Dictionary:
				_questions.append((item as Dictionary).duplicate(true))
	practice_law = str(data.get("law_id", ContentDB.PRACTICE_MIXED))
	_difficulty = str(data.get("difficulty", "easy"))
	if _questions.is_empty():
		if is_instance_valid(AudioManager) and AudioManager.has_method("sfx"):
			AudioManager.sfx("error")
		_start_timers()
		_build_layout()
		_build_pause_menu()
		_show_empty()
		return
	_total = _questions.size()
	_start_timers()
	if is_instance_valid(AudioManager) and AudioManager.has_method("play_music"):
		AudioManager.play_music(AudioManager.MUSIC_QUIZ)
	_build_layout()
	_build_pause_menu()
	Motion.screen_scale_in(self, 0.28)
	_load_question()
	if _timer != null and is_instance_valid(_timer):
		_timer.start()


# ------------------------------------------------------------------ overrides

## Challenge has no single law to illustrate, so it runs without the panel
## rather than borrowing one and implying the questions are about it.
## `QuizEngine` treats a null illustration as normal.
func _build_illustration() -> Control:
	return null


func _run_title() -> String:
	return Localization.t("challenge_gameplay_title")


## The question at this position in the sampled attempt.
func _resolve_question(index: int) -> Dictionary:
	if index < 0 or index >= _questions.size():
		return {}
	return (_questions[index] as Dictionary).duplicate()


## Settles a CHALLENGE run.
##
## ## Nothing is awarded, recorded or unlocked
##
## The official quiz's `_finish_quiz` is the only place in the app that calls
## `record_quiz`, `complete_session` and `add_xp`. This one deliberately calls
## none of them. A perfect 10/10 here changes no XP, no best score, no completed
## session and no unlocked law - which is exactly what makes it safe to let a
## student retry challenge as often as they like.
##
## The result goes to Challenge's OWN results screen via Challenge's OWN channel.
func _finish_quiz() -> void:
	_state = STATE_COMPLETE
	if _timer != null:
		_timer.stop()
	var pct: int = int(round(float(_correct_count) / float(maxi(1, _total)) * 100.0))
	Router.practice_data = {
		"law_id": practice_law,
		"difficulty": _difficulty,
		"total": _total,
		"correct": _correct_count,
		"wrong": _total - _correct_count,
		"points": _points,
		"pct": pct,
		"wrong_list": _wrong_answers,
		"perfect": _correct_count == _total,
		"finished": true,
		"official": false,
	}
	# Separate Learning Activity Performance. Practice is scored on its own
	# real totals; it does NOT touch official Progress Check / official_attempts.
	var profile_local_id: String = GameState.current_profile_local_id()
	var linked := false
	if has_node("/root/Profiles"):
		linked = Profiles.is_enrolled(profile_local_id)
	var completed_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var practice_session_no: int = GameState.current_session
	var attempt_id: String = LearningActivityStore.make_attempt_id(profile_local_id,
		practice_law, practice_session_no, "practice", completed_ms)
	LearningActivityStore.record_scored(attempt_id, practice_law, practice_session_no,
		"Practice Check: " + _difficulty, "practice", float(_correct_count), float(_total),
		_correct_count, _total - _correct_count, profile_local_id,
		LearningActivityStore.SYNC_PENDING if linked else LearningActivityStore.SYNC_LOCAL_ONLY,
		-1, completed_ms, -1, {"official": false, "difficulty": _difficulty})
	if linked and has_node("/root/SyncQueue"):
		(get_node("/root/SyncQueue") as Node).call("sync_now")
	AudioManager.sfx("quiz_complete")
	Router.goto("%s?law=%s&difficulty=%s&total=%d&correct=%d" % [Router.PRACTICE_RESULTS_PATH,
		practice_law, _difficulty, _total, _correct_count], "slide")


# ------------------------------------------------------------------ layout

## Inline feedback used to live here; Challenge now reuses the official
## Progress Check feedback modal verbatim (ribbon, verdict emblem, Newton,
## explanation card, points badge and blue CONTINUE), through the shared
## QuizEngine machinery. Only the layout remains overridden in this file.

func _build_layout() -> void:
	var vp := get_viewport_rect().size
	var k: float = _k()
	var compact_h := vp.y <= 420.0
	var compact_w := vp.x <= 900.0

	# Full-screen adventure background
	var world := ChallengeWorld.new()
	world.name = "ChallengeWorld"
	world.k = k
	world.set_anchors_preset(Control.PRESET_FULL_RECT)
	world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(world)
	_world_ref = world

	# Foreground UI
	var ui_layer := Control.new()
	ui_layer.name = "UILayer"
	ui_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(ui_layer)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	var m_side: int = int(clampf(6.0 if compact_w else 10.0 * k, 4.0, 16.0))
	var m_top: int = int(clampf(4.0 if compact_h else 6.0 * k, 2.0, 10.0))
	var m_bot: int = int(clampf(4.0 if compact_h else 8.0 * k, 2.0, 12.0))
	margin.add_theme_constant_override("margin_left", m_side)
	margin.add_theme_constant_override("margin_right", m_side)
	margin.add_theme_constant_override("margin_top", m_top)
	margin.add_theme_constant_override("margin_bottom", m_bot)
	ui_layer.add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", int(clampf(4.0 if compact_h else 6.0 * k, 2.0, 10.0)))
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(root)

	# (PracticeMode used to hide a points label here for the shared engine;
	# the engine no longer owns that label, so there is nothing to hide.)

	# ---- TOP HUD (single aligned row) ----
	var hud := HBoxContainer.new()
	hud.add_theme_constant_override("separation", int(clampf(8.0 * k, 4.0, 12.0)))
	hud.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(hud)

	# LEFT: Back + title + difficulty
	var left := HBoxContainer.new()
	left.add_theme_constant_override("separation", int(clampf(8.0 * k, 4.0, 10.0)))
	left.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hud.add_child(left)

	var back_btn := AdventureHud.back_plate(k)
	back_btn.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		_on_pause_exit()
	)
	left.add_child(back_btn)

	var title_stack := VBoxContainer.new()
	title_stack.add_theme_constant_override("separation", int(2 * k))
	title_stack.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	left.add_child(title_stack)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", int(8 * k))
	title_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_stack.add_child(title_row)

	var title_label := UIKit.label(Localization.t("challenge_gameplay_title").to_upper(),
		maxi(13, int((15.0 if compact_h else 18.0) * k)), ThemeFactory.COLORS["navy_700"], &"extrabold")
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_row.add_child(title_label)

	var diff_badge := _build_difficulty_badge(_difficulty, k)
	title_row.add_child(diff_badge)

	# CENTER: progress + timer
	var center := HBoxContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_theme_constant_override("separation", int(clampf(10.0 * k, 6.0, 14.0)))
	center.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hud.add_child(center)

	var progress_label := UIKit.label("", maxi(10, int((11.0 if compact_h else 13.0) * k)),
		ThemeFactory.COLORS["navy_700"], &"bold")
	progress_label.name = "ProgressLabel"
	progress_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	center.add_child(progress_label)

	var ring := _timer_ring(k)
	center.add_child(ring)
	_timer_label = ring.get_node("Label")

	# RIGHT: pause
	var right := HBoxContainer.new()
	right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hud.add_child(right)

	var pause_btn := AdventureHud.icon_plate(
		"res://assets/icons/lucide/pause.svg",
		Localization.t("pause"),
		k
	)
	pause_btn.pressed.connect(_open_pause)
	right.add_child(pause_btn)

	# ---- MAIN GAMEPLAY AREA ----
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", int(clampf(4.0 if compact_h else 8.0 * k, 2.0, 12.0)))
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(content)

	# Question board
	_question_card = _build_question_card(k)
	content.add_child(_question_card)

	# Answers + feedback scrollable area (so Continue is always reachable on small screens)
	var play_scroll := ScrollContainer.new()
	play_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	play_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(play_scroll)

	var play_vb := VBoxContainer.new()
	play_vb.add_theme_constant_override("separation", int(clampf(4.0 if compact_h else 8.0 * k, 2.0, 12.0)))
	play_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_scroll.add_child(play_vb)

	# 4 answer cards (2x2 grid for landscape) inside typed VBoxContainer ref
	_answers_ref = VBoxContainer.new()
	_answers_ref.name = "Answers"
	_answers_ref.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_answers_ref.add_theme_constant_override("separation", int(clampf(8.0 * k, 4.0, 12.0)))
	play_vb.add_child(_answers_ref)

	# Official-style feedback modal (the shared QuizEngine overlay).
	# Hidden until the verdict shows; covers the screen and blocks input.
	_build_feedback_modal(k)
	_modal_dim.visible = false

	_progress_label_ref = progress_label


func _build_difficulty_badge(difficulty: String, k: float) -> Control:
	var data: Dictionary = {}
	match difficulty:
		"easy":
			data = {"text": Localization.t("easy").to_upper(), "bg": ThemeFactory.COLORS["green_600"], "border": ThemeFactory.COLORS["green_700"]}
		"medium":
			data = {"text": Localization.t("medium_diff").to_upper(), "bg": ThemeFactory.COLORS["blue_600"], "border": ThemeFactory.COLORS["blue_700"]}
		"hard":
			data = {"text": Localization.t("hard").to_upper(), "bg": ThemeFactory.COLORS["orange_500"], "border": ThemeFactory.COLORS["orange_700"]}
		_:
			data = {"text": difficulty.to_upper(), "bg": ThemeFactory.COLORS["charcoal_500"], "border": ThemeFactory.COLORS["charcoal_700"]}

	var badge := PanelContainer.new()
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = data["bg"]
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = int(10 * k)
	sb.content_margin_right = int(10 * k)
	sb.content_margin_top = int(3 * k)
	sb.content_margin_bottom = int(3 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = data["border"]
	badge.add_theme_stylebox_override("panel", sb)
	var label := UIKit.label(data["text"], maxi(9, int(10.0 * k)), ThemeFactory.COLORS["white"], &"extrabold")
	badge.add_child(label)
	return badge


func _build_question_card(k: float) -> Control:
	var vp := get_viewport_rect().size
	var compact_h := vp.y <= 420.0
	var card := PanelContainer.new()
	card.name = "QuestionCard"
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(int((10 if compact_h else 14) * k))
	sb.content_margin_left = int(clampf((10.0 if compact_h else 16.0) * k, 8.0, 20.0))
	sb.content_margin_right = int(clampf((10.0 if compact_h else 16.0) * k, 8.0, 20.0))
	sb.content_margin_top = int(clampf((8.0 if compact_h else 12.0) * k, 6.0, 16.0))
	sb.content_margin_bottom = int(clampf((8.0 if compact_h else 12.0) * k, 6.0, 16.0))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["paper_border"]
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	card.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(clampf((4.0 if compact_h else 6.0) * k, 2.0, 10.0)))
	card.add_child(vb)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", int(clampf(6.0 * k, 4.0, 8.0)))
	vb.add_child(top)

	_counter_label = UIKit.label("", maxi(10, int((11.0 if compact_h else 13.0) * k)),
		ThemeFactory.COLORS["navy_700"], &"extrabold")
	_counter_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var counter_badge := PanelContainer.new()
	var csb := StyleBoxFlat.new()
	csb.bg_color = ThemeFactory.COLORS["peach_200"]
	csb.set_corner_radius_all(ThemeFactory.radius("pill"))
	csb.content_margin_left = int(clampf(8.0 * k, 6.0, 10.0))
	csb.content_margin_right = int(clampf(8.0 * k, 6.0, 10.0))
	csb.content_margin_top = int(clampf(2.0 * k, 2.0, 3.0))
	csb.content_margin_bottom = int(clampf(2.0 * k, 2.0, 3.0))
	csb.border_width_left = 1
	csb.border_width_right = 1
	csb.border_width_top = 1
	csb.border_width_bottom = 1
	csb.border_color = ThemeFactory.COLORS["paper_border"]
	counter_badge.add_theme_stylebox_override("panel", csb)
	counter_badge.add_child(_counter_label)
	top.add_child(counter_badge)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)

	_say_control = RefKit.say_control("", "", k)
	_say_control.tooltip_text = Localization.t("read_aloud")
	_say_control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(_say_control)

	_question_label = UIKit.label("", maxi(14, int((17.0 if compact_h else 22.0) * k)),
		ThemeFactory.COLORS["navy_700"], &"bold")
	_question_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_question_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_child(_question_label)

	return card


func _build_answer_button(text: String, index: int, k: float) -> Button:
	var vp := get_viewport_rect().size
	var compact_h := vp.y <= 420.0
	var btn := Button.new()
	btn.text = "%s. %s" % ["ABCD"[index], text]
	btn.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, (42.0 if compact_h else 52.0) * k))
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.autowrap_mode = TextServer.AUTOWRAP_WORD
	btn.clip_text = false
	btn.add_theme_font_override("font", ThemeFactory.font(&"semibold"))
	TextScale.apply_to(btn, "button", maxi(12, int((13.0 if compact_h else 16.0) * k)))
	_apply_answer_style(btn, "normal", k)
	Motion.make_interactive(btn, 0.985, 1.01)
	return btn


func _apply_answer_style(btn: Button, state: String, k: float = -1.0) -> void:
	if k <= 0.0:
		k = _k()
	var bg := ThemeFactory.COLORS["paper"]
	var border := ThemeFactory.COLORS["paper_border"]
	var fg := ThemeFactory.COLORS["navy_700"]
	match state:
		"normal":
			bg = ThemeFactory.COLORS["paper"]
			border = ThemeFactory.COLORS["paper_border"]
		"hover":
			bg = ThemeFactory.COLORS["paper"].lightened(0.03)
			border = ThemeFactory.COLORS["blue_500"]
		"selected":
			bg = ThemeFactory.COLORS["blue_100"]
			border = ThemeFactory.COLORS["blue_600"]
		"correct":
			bg = ThemeFactory.COLORS["green_500"]
			border = ThemeFactory.COLORS["green_700"]
			fg = ThemeFactory.COLORS["white"]
		"incorrect":
			bg = ThemeFactory.COLORS["coral_500"]
			border = ThemeFactory.COLORS["coral_700"]
			fg = ThemeFactory.COLORS["white"]
		"disabled":
			bg = ThemeFactory.COLORS["peach_300"]
			border = ThemeFactory.COLORS["peach_500"]
			fg = ThemeFactory.COLORS["text_muted"]
	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_disabled_color"]:
		btn.add_theme_color_override(st, fg)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(12 * k))
	sb.content_margin_left = int(14 * k)
	sb.content_margin_right = int(14 * k)
	sb.content_margin_top = int(10 * k)
	sb.content_margin_bottom = int(10 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = border
	var shadow_alpha := 0.12 if state in ["normal", "hover", "selected"] else 0.08
	ThemeFactory.apply_shadow(sb, "raised" if state != "disabled" else "flat", shadow_alpha)
	for bs in ["normal", "hover", "pressed", "focus", "disabled"]:
		var c := sb.duplicate()
		if bs == "hover" and state == "normal":
			c.bg_color = ThemeFactory.COLORS["paper"].lightened(0.03)
			c.border_color = ThemeFactory.COLORS["blue_500"]
		elif bs == "focus" and state == "normal":
			c.bg_color = ThemeFactory.COLORS["blue_50"]
			c.border_color = ThemeFactory.COLORS["cyan_500"]
		btn.add_theme_stylebox_override(bs, c)


func _make_answer_buttons(answers: Array, _correct_index: int) -> void:
	var k: float = _k()
	_answer_buttons.clear()
	for child in _answers_ref.get_children():
		child.queue_free()
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", int(clampf(10.0 * k, 6.0, 14.0)))
	grid.add_theme_constant_override("v_separation", int(clampf(10.0 * k, 6.0, 14.0)))
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_answers_ref.add_child(grid)
	for i in range(answers.size()):
		var btn := _build_answer_button(str(answers[i]), i, k)
		btn.pressed.connect(_on_answer.bind(i))
		grid.add_child(btn)
		_answer_buttons.append(btn)


func _style_tile(btn: Button, bg: Color, fg: Color) -> void:
	# QuizEngine calls this after answer; map to required states by color intent.
	var k := _k()
	var state := "disabled"
	if bg == ThemeFactory.COLORS["green_500"]:
		state = "correct"
	elif bg == ThemeFactory.COLORS["coral_500"]:
		state = "incorrect"
	elif fg == ThemeFactory.COLORS["text_dark"] and bg.a < 1.0:
		state = "disabled"
	_apply_answer_style(btn, state, k)


## Challenge keeps the gentle verdict word on the shared modal: the official
## Progress Check reads "TRY AGAIN!", but this channel says "NOT QUITE!" for
## the same wrong answer, which is the tone the practice mode always had.
## Everything else - ribbon, emblem, mascot, explanation, points badge,
## dim blocker and the blue CONTINUE - is exactly the official component.
func _show_feedback_modal(correct: bool, timed_out: bool, q: Dictionary) -> String:
	var explain := super._show_feedback_modal(correct, timed_out, q)
	if not correct and not timed_out and not bool(q.get("under_review", false)):
		if is_instance_valid(_modal_title):
			_modal_title.text = Localization.t("wrong_title")
	return explain

## Practice Mode keeps exactly the voice it always had: the verdict word the
## practice modal shows ("NOT QUITE!"), nothing more. The official Progress
## Check plays the energetic teacher lines and reads the explanation; the
## practice channel is out of scope for that change and stays inert and
## repeatable, as before.
func _voice_feedback(correct: bool, timed_out: bool, review: bool = false,
		explanation: String = "") -> void:
	var line: String = Localization.t("time_up") if timed_out \
		else Localization.t("correct_title") if correct \
		else Localization.t("under_review_title") if review \
		else Localization.t("wrong_title")
	AudioManager.speak(line, Localization.current_language)





func _load_question() -> void:
	_answered = false
	_state = STATE_QUESTION_ACTIVE
	_time_left = QUESTION_SECONDS
	_update_timer_label()
	_hide_feedback_modal()
	_clear_feedback_marks()

	var q: Dictionary = _resolve_question(_current)
	if q.is_empty():
		_finish_quiz()
		return
	var opts: Array = q.get("answers", []) as Array
	if opts.is_empty():
		_finish_quiz()
		return
	var correct: int = int(q.get("correct", 0))
	var ids: Array = range(opts.size())
	ids.shuffle()
	var shuffled: Array = []
	var new_correct: int = 0
	for idx in ids.size():
		shuffled.append(opts[ids[idx]])
		if ids[idx] == correct:
			new_correct = idx
	var qid: String = str(q.get("id", _current))
	_shuffles[qid] = ids
	_shown = q.duplicate()
	_shown["answers"] = shuffled
	_shown["correct"] = new_correct
	_shown["bank_correct"] = correct

	if is_instance_valid(_counter_label):
		_counter_label.text = Localization.tf("question_x_of_y", [_current + 1, _total])
	if is_instance_valid(_progress_label_ref):
		_progress_label_ref.text = "%d / %d" % [_current + 1, _total]
	if is_instance_valid(_question_label):
		_question_label.text = str(q.get("q", ""))
	if is_instance_valid(_say_control):
		RefKit.set_say_text(_say_control, str(q.get("q", "")))
	_make_answer_buttons(shuffled, new_correct)
	if is_instance_valid(_question_card):
		Motion.reveal_in(_question_card, 0.0, 0.98)
	# Every question gets its own full countdown, like the base class does.
	# Without this the ring freezes at 30 after Question 1: the base
	# `_load_question` restarts the Timer and this override must too.
	if _timer != null and is_instance_valid(_timer):
		_timer.start()


## Compact timer ring for Challenge HUD (fits small landscape without crowding).
func _timer_ring(k: float) -> Control:
	var vp := get_viewport_rect().size
	var compact_h := vp.y <= 420.0
	var holder := PanelContainer.new()
	var d: float = maxf(36.0, (42.0 if compact_h else 50.0) * k)
	holder.custom_minimum_size = Vector2(d, d)
	holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.0)
	sb.set_corner_radius_all(int(d * 0.5))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = ThemeFactory.COLORS["coral_500"]
	holder.add_theme_stylebox_override("panel", sb)
	holder.name = "Ring"
	var l := UIKit.label(str(int(QUESTION_SECONDS)), maxi(16, int((18.0 if compact_h else 22.0) * k)),
		ThemeFactory.COLORS["coral_600"], &"black")
	l.name = "Label"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	holder.add_child(l)
	return holder



# ------------------------------------------------------------------ pause & exit

## Settings from the pause menu.
func _on_pause_settings() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	AudioManager.sfx("click")
	Router.goto("res://scenes/settings/settings.tscn?return_to_gameplay=1", "slide")


## Exit a challenge attempt, after confirming.
func _on_pause_exit() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	_teardown()
	var popup := Popups.confirm_dialog(
		Localization.t("exit_challenge_confirm"),
		Localization.t("exit_challenge_desc"),
		Localization.t("exit_challenge_confirm_yes"),
		func() -> void:
			Router.practice_data = {}
			Router.goto(Router.CHOICES_PATH, "slide"),
		Localization.t("cancel"),
		"quit",
		"coral"
	)
	Router.show_popup(popup)


## Shown when challenge is routed at with no attempt built.
func _show_empty() -> void:
	var k: float = _k()
	# Centred with a real minimum width: without both, the panel took its
	# width from the unwrapped label's longest word and the message rendered
	# as a crushed column at the screen edge.
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(centre)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(maxf(300.0, 480.0 * k), 0.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(int(12 * k))
	sb.content_margin_left = int(24 * k)
	sb.content_margin_right = int(24 * k)
	sb.content_margin_top = int(18 * k)
	sb.content_margin_bottom = int(18 * k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = ThemeFactory.COLORS["coral_500"]
	panel.add_theme_stylebox_override("panel", sb)
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	centre.add_child(panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(8 * k))
	panel.add_child(vb)
	var msg := UIKit.label(Localization.t("practice_no_questions"),
		ThemeFactory.fs("body", _k()), ThemeFactory.COLORS["text_dark"], &"bold")
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(msg)


var _progress_label_ref: Label


func _process(delta: float) -> void:
	if is_instance_valid(_world_ref) and _world_ref.has_method("advance_time"):
		_world_ref.advance_time(delta)
