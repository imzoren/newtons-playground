extends Control

## REVIEW OF WRONG ANSWERS
##
## Reference composition (board screen 12):
##   - peach body
##   - a small red REVIEW - WRONG ANSWERS chip at the top left
##   - cream cards stacked vertically, each holding
##       Q4. <question>
##       Your Answer: <red>
##       Correct: <green>
##       a short explanation
##     with a red REVIEW - DISMISS plate on the right of each card
##   - a DONE plate at the bottom right

var law_id: String = "first"
var session_no: int = 1
## The run's score, handed here by the results screen so BACK TO RESULTS can
## return to a summary with the real numbers rather than zeros.
var _total: int = 0
var _correct: int = 0
var _points: int = 0
var _pct: int = 0
var _perfect: bool = false
var _wrong: Array = []
var _done_btn: Button

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	law_id = GameState.resolve_law()
	GameState.set_current_law(law_id)
	session_no = GameState.resolve_session()
	GameState.set_current_session(session_no)
	# The route carries the full score, so BACK TO RESULTS can hand it back to a
	# Results screen that has something to show. This used to send `?law=` alone,
	# which made the summary read 0 / 0 / 0 / 0% on the way back from the review.
	_total = int(Router.nav_params.get("total", 0))
	_correct = int(Router.nav_params.get("correct", 0))
	_points = int(Router.nav_params.get("points", 0))
	_pct = int(Router.nav_params.get("pct", 0))
	_perfect = str(Router.nav_params.get("perfect", "false")) == "true"
	# quiz.gd stores the list under "wrong_list".
	#
	# The type test has to happen BEFORE the assignment into the typed member.
	# It used to come after, where it can never help: assigning a non-Array to
	# `_wrong` raises "Trying to assign value of type X to a variable of type
	# Array" on the assignment line, and `.get()` returns a stored null rather
	# than the default, so a null under the key slipped through as well.
	var raw: Variant = Router.last_quiz_data.get("wrong_list", [])
	_wrong = raw if typeof(raw) == TYPE_ARRAY else []
	# Every entry is read with `str(item.get(...))` further down, so a malformed
	# entry degrades to an empty line instead of "Invalid access to property or
	# key 'question' on base 'Dictionary'".
	AudioManager.play_music(AudioManager.MUSIC_QUIZ)
	_build()

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

func _build() -> void:
	var sz: Vector2 = get_viewport_rect().size
	var k: float = _k()

	# Adventure scaffold: the learning-hub world and floating HUD plates every
	# modern screen uses, replacing the retired pale RefUI page. The review
	# cards, texts and navigation below are unchanged.
	var world := LearningHubWorld.new()
	world.k = k
	world.set_anchors_preset(Control.PRESET_FULL_RECT)
	world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(world)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left",
		int(float(ThemeFactory.SCREEN_MARGIN) * k))
	margin.add_theme_constant_override("margin_right",
		int(float(ThemeFactory.SCREEN_MARGIN) * k))
	margin.add_theme_constant_override("margin_top", int(10 * k))
	margin.add_theme_constant_override("margin_bottom", int(10 * k))
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", int(10 * k))
	margin.add_child(root)

	root.add_child(_header(k))

	# ---- cards -------------------------------------------------------------
	# The reference's small red REVIEW - WRONG ANSWERS chip is NOT repeated
	# here: the header immediately above already says exactly that, in the
	# same words at a larger size. Two copies of the same label made the
	# screen look unfinished.
	if _wrong.is_empty():
		root.add_child(_empty_panel(k))
	else:
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		root.add_child(scroll)

		var list := VBoxContainer.new()
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.add_theme_constant_override("separation", int(10 * k))
		scroll.add_child(list)

		for i in _wrong.size():
			# The element itself is unchecked: `_wrong_card` takes a typed
			# Dictionary, so a non-Dictionary entry would raise a type error at
			# the call. A malformed entry is skipped rather than fatal.
			if typeof(_wrong[i]) != TYPE_DICTIONARY:
				continue
			var card := _wrong_card(_wrong[i], i, k)
			list.add_child(card)
			Motion.card_enter(card, float(i) * 0.06)

	# ---- BACK TO RESULTS, bottom right (section 11) ------------------------
	# Replaces the prototype's DONE plate with a named destination. Blue, not
	# coral - it is the screen's one forward action, not a destructive one.
	_done_btn = GameButtons.primary(Localization.t("back_to_results"), k * 0.95)
	_done_btn.custom_minimum_size = Vector2(maxf(150.0, 180.0 * k),
		maxf(44.0, 50.0 * k))
	_done_btn.anchor_left = 1.0
	_done_btn.anchor_right = 1.0
	_done_btn.anchor_top = 1.0
	_done_btn.anchor_bottom = 1.0
	_done_btn.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_done_btn.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_done_btn.offset_right = -int(24 * k)
	_done_btn.offset_left = -int(24 * k) - _done_btn.custom_minimum_size.x
	_done_btn.offset_bottom = -int(16 * k)
	_done_btn.offset_top = -int(16 * k) - _done_btn.custom_minimum_size.y
	_done_btn.set_meta("goto", "back_to_results")
	_done_btn.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		# The whole score rides back in the query, so the summary is intact. This
		# button used to navigate with `?law=` alone, and Results then read every
		# field as zero because it reads from the route.
		Router.goto("res://scenes/quiz_results/quiz_results.tscn?"
			+ ("law=%s&session=%d&total=%d&correct=%d&points=%d&pct=%d&perfect=%s"
				% [law_id, session_no, _total, _correct, _points, _pct,
					str(_perfect)]), "slide"))
	add_child(_done_btn)

## The floating HUD: BACK plate, parchment REVIEW banner, XP pill, Settings gear.
func _header(k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var back: Button = AdventureHud.back_plate(k)
	back.set_meta("goto", "back")
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		Router.go_back("slide"))
	row.add_child(back)

	var banner: Control = AdventureHud.banner(
		Localization.t("review_wrong_chip"), Localization.t("app_name"), k)
	banner.custom_minimum_size = Vector2(0, maxf(66.0, 82.0 * k))
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(banner)

	var xp: Control = AdventureHud.xp_pill(k)
	xp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(xp)

	var gear: Button = AdventureHud.icon_plate(
		"res://assets/icons/lucide/settings.svg", Localization.t("settings"), k)
	gear.set_meta("goto", "settings")
	gear.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide"))
	row.add_child(gear)
	return row

func _empty_panel(k: float) -> Control:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(ThemeFactory.radius("xl"))
	sb.content_margin_left = int(24 * k)
	sb.content_margin_right = int(24 * k)
	sb.content_margin_top = int(24 * k)
	sb.content_margin_bottom = int(24 * k)
	sb.border_width_left = ThemeFactory.stroke("hairline")
	sb.border_width_right = ThemeFactory.stroke("hairline")
	sb.border_width_top = maxi(4, int(4 * k))
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = Color(ThemeFactory.COLORS["success_500"], 0.75)
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	p.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(vb)

	var icon := Control.new()
	var d: float = maxf(48.0, 60.0 * k)
	icon.custom_minimum_size = Vector2(d, d)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set_script(preload("res://scripts/ui/badge_disc.gd"))
	icon.set("kind", "check")
	icon.set("unlocked", true)
	vb.add_child(icon)

	var msg := UIKit.label(Localization.t("no_wrong"), int(18 * k),
		ThemeFactory.COLORS["green_700"], &"black")
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(msg)
	return p

func _wrong_card(item: Dictionary, index: int, k: float) -> Control:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	sb.content_margin_left = int(16 * k)
	sb.content_margin_right = int(16 * k)
	sb.content_margin_top = int(13 * k)
	sb.content_margin_bottom = int(13 * k)
	sb.border_width_left = ThemeFactory.stroke("hairline")
	sb.border_width_right = ThemeFactory.stroke("hairline")
	sb.border_width_top = maxi(3, int(3 * k))
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(sb, "raised", 0.10)
	card.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(12 * k))
	card.add_child(row)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", int(6 * k))
	row.add_child(col)

	# The ORIGINAL question number, carried by the record from the quiz itself.
	#
	# This used to be `index + 1` - the position in the wrong-answer list - which
	# meant a wrong answer from Question 7 was labelled "Q2" whenever only one
	# earlier question was missed. The learner then read a review of a question
	# they had actually answered correctly.
	var q_no: int = int(item.get("number", index + 1))
	var q_label := UIKit.label("Q%d.  %s" % [q_no, str(item.get("question", ""))],
		maxi(14, int(17 * k)), ThemeFactory.COLORS["text_dark"], &"bold")
	q_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	col.add_child(q_label)

	# Position in the run, so "Q2" cannot be confused with "second wrong answer"
	# and so the learner can see how the misses are spread across the quiz.
	if _total > 0:
		var where := UIKit.label("Question %d of %d" % [q_no, _total],
			maxi(12, int(14 * k)), ThemeFactory.COLORS["text_muted"], &"bold")
		where.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(where)

	col.add_child(_answer_line(Localization.t("your_answer"),
		str(item.get("your_answer", "")), ThemeFactory.COLORS["coral_500"], k))
	col.add_child(_answer_line(Localization.t("correct_answer"),
		str(item.get("correct_answer", "")), ThemeFactory.COLORS["green_700"], k))

	var explain := UIKit.label(str(item.get("explain", "")), int(12 * k),
		ThemeFactory.COLORS["text_body"], &"regular")
	explain.autowrap_mode = TextServer.AUTOWRAP_WORD
	col.add_child(explain)

	# Keep the provenance label visible in the review too. An app-composed or
	# app-corrected explanation must not read as approved source text just
	# because the learner reached it from REVIEW instead of the feedback modal.
	var provenance := str(item.get("provenance", ""))
	if not provenance.is_empty():
		var prov := UIKit.label(provenance, int(10 * k),
			ThemeFactory.COLORS["text_muted"], &"regular")
		prov.autowrap_mode = TextServer.AUTOWRAP_WORD
		col.add_child(prov)

	# Red REVIEW - DISMISS plate on the right of each card.
	var dismiss := RefUI.plate(Localization.t("review_dismiss"), k)
	_paint(dismiss)
	dismiss.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dismiss.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		_wrong.remove_at(index)
		_rebuild())
	row.add_child(dismiss)
	return card

func _answer_line(tag: String, value: String, col: Color, k: float) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 5)
	line.add_child(UIKit.label(tag + ":", int(12 * k), col, &"bold"))
	var v := UIKit.label(value, int(13 * k), col, &"regular")
	v.autowrap_mode = TextServer.AUTOWRAP_WORD
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(v)
	return line

func _paint(b: Button) -> void:
	var s := StyleBoxFlat.new()
	s.bg_color = ThemeFactory.COLORS["coral_500"]
	s.set_corner_radius_all(ThemeFactory.radius("md"))
	s.border_width_left = 2
	s.border_width_right = 2
	s.border_width_top = 2
	s.border_width_bottom = 2
	s.border_color = AdventureHud.GOLD_DEEP
	b.add_theme_stylebox_override("normal", s)
	var h := s.duplicate()
	h.bg_color = ThemeFactory.COLORS["coral_400"]
	b.add_theme_stylebox_override("hover", h)
	var p := s.duplicate()
	p.bg_color = ThemeFactory.COLORS["coral_700"]
	b.add_theme_stylebox_override("pressed", p)
	for st in ["font_color", "font_color_hover", "font_color_pressed"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["white"])

func _rebuild() -> void:
	# `remove_child` before `queue_free`, not just `queue_free`. The outgoing
	# children stay parented until the end of the frame, and `_build()` re-adds
	# `_done_btn` - which is one of them - so without this `add_child` refuses to
	# re-parent it ("already has a parent") and the pending free then destroys the
	# screen's only way back to the results summary.
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_done_btn = null
	_build()