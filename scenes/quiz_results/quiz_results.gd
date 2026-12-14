extends Control

var law_id: String = "first"
var session_no: int = 1
var correct_count: int = 0
var total: int = 0
var points: int = 0
var pct: int = 0
var perfect: bool = false
## Filled while building: [Label, target] pairs to count up, and the rows to
## stagger in. Started after the tree exists, because a tween on a label that is
## not yet in the tree silently does nothing.
var _count_targets: Array = []
var _enter_targets: Array = []
var _pct_label: Label
## What THIS run actually paid. Held as a field because `_result_query()` is
## called later, on a button press, and needs to hand the award back to the
## reviewer route. A local in `_ready()` would be out of scope by then.
var _xp_earned: int = 0

## Whether this run's official attempt is durably on disk. Set in `_ready()`
## from the run's own data, never assumed: a screen that guesses here can tell
## the learner an attempt was saved when it never reached the disk.
var _attempt_saved: bool = true

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	law_id = GameState.resolve_law()
	GameState.set_current_law(law_id)
	session_no = GameState.resolve_session()
	GameState.set_current_session(session_no)
	# The score is read from the ROUTE when it is there, and from
	# `Router.last_quiz_data` when it is not.
	#
	# It used to read the route only, and the route only carried `law` on the way
	# back from the Wrong Answer screen - so returning from the review showed
	# "Total items: 0", "0 points", "0%" against a run the learner had just taken.
	# `last_quiz_data` is the run's own record and is the better source whenever
	# the route has nothing to say.
	var from_route: bool = Router.nav_params.has("total")
	var xp_earned: int = 0
	if from_route:
		total = int(Router.nav_params.get("total", 0))
		correct_count = int(Router.nav_params.get("correct", 0))
		points = int(Router.nav_params.get("points", 0))
		pct = int(Router.nav_params.get("pct", 0))
		perfect = str(Router.nav_params.get("perfect", "false")) == "true"
		xp_earned = int(Router.nav_params.get("xp", 0))
	else:
		var last: Dictionary = Router.last_quiz_data
		total = int(last.get("total", 0))
		correct_count = int(last.get("correct", 0))
		points = int(last.get("points", 0))
		pct = int(last.get("pct", 0))
		perfect = bool(last.get("perfect", false))
		xp_earned = int(last.get("xp_earned", 0))
		if last.has("session"):
			session_no = int(last.get("session", session_no))
	# `total` is still zero if the screen was somehow reached with no record at
	# all. Ten is the only legitimate quiz length, and showing a summary of zeroes
	# is worse than showing the module's own question count.
	if total <= 0:
		total = ContentDB.quiz_count(session_no)
	_xp_earned = xp_earned
	_resolve_attempt_saved()
	_build_ui(xp_earned)
	# The completion celebration is shown only for a genuine first completion,
	# and only once per session. Deferred so the Results screen is on stage
	# first and the modal reads as the run's outcome rather than a flash.
	if bool(Router.last_quiz_data.get("session_completed", false)):
		_show_completion_modal.call_deferred()

## Shows the completion modal once, after a real first completion.
##
## Three guards, all of them authoritative:
##   1. the quiz itself reported `complete_session` returned true for THIS run;
##   2. the session is actually in the saved completion record;
##   3. the celebration has not already been presented for this session.
##
## The persisted marker is presentation state only. It never gates the
## completion record, the score, the XP or any unlock.
func _show_completion_modal() -> void:
	if not is_inside_tree():
		return
	if not bool(Router.last_quiz_data.get("session_completed", false)):
		return
	if not GameState.is_session_complete(session_no):
		return
	if GameState.was_completion_presented(session_no):
		return
	var next_no: int = GameState.next_session_after(session_no)
	var all_done: bool = GameState.all_sessions_complete()
	var cont := Callable(self, "_on_completion_continue")
	if next_no > 0:
		cont = cont.bind(next_no)
	var layer := Popups.session_complete_popup(
		session_no, ContentDB.session_title(session_no),
		"%d / %d" % [correct_count, total], pct, _xp_earned,
		next_no, all_done, cont, Callable(self, "_on_completion_hub"),
		str(Router.last_quiz_data.get("unlocked_law", "")),
		int(Router.last_quiz_data.get("unlocked_session", 0)))
	Router.show_popup(layer)
	GameState.mark_completion_presented(session_no)

## The modal's CONTINUE action. It navigates to a session the existing
## progression rules already allow; it never unlocks or creates one.
func _on_completion_continue(next_no: int) -> void:
	if next_no > 0 and GameState.is_session_playable(next_no):
		Router.goto(Router.choices_path(
			ContentDB.law_for_session(next_no), next_no), "slide")
	else:
		Router.goto(Router.choices_path(law_id, session_no), "slide")

## The modal's BACK TO LEARNING HUB action: the hub for the session that was
## just completed.
func _on_completion_hub() -> void:
	Router.goto(Router.choices_path(law_id, session_no), "slide")

## Works out whether this run's official attempt is actually on disk.
##
## One retry happens here, before anything is drawn, because reaching the
## Results screen is exactly the moment the learner is paying attention and the
## app still has a full main thread available. If it succeeds, the banner is
## never built and the screen looks completely normal - which is the point: a
## warning the learner does not need is a warning they learn to ignore.
##
## The run's own flag is the authority. The store's state is only consulted as
## an upper bound: when the store reports unsaved records but this run was
## recorded as saved, the run's own success is trusted rather than branding the
## score with a warning it did not earn.
func _resolve_attempt_saved() -> void:
	# No attempt at all - the screen was entered without a quiz finishing. Making
	# no claim is better than making a wrong one.
	if not Router.last_quiz_data.has("attempt_saved"):
		_attempt_saved = true
		return
	_attempt_saved = bool(Router.last_quiz_data.get("attempt_saved", true))
	if _attempt_saved:
		return
	# Explicit retry: one write, at the one moment the learner is certainly
	# looking. Deliberately not the bounded automatic kind - a retry that would
	# succeed must never be refused here just because background ones failed.
	AttemptStore.retry_pending(true)
	_attempt_saved = not AttemptStore.has_unsaved_attempts()
	# Keep the run's own data truth even if a retry just succeeded, so a later
	# navigation to this screen does not resurrect the banner.
	Router.last_quiz_data["attempt_saved"] = _attempt_saved

## The full score, rebuilt for a route the Wrong Answer screen can follow.
##
## This is what fixes the returning-from-review case: the button that goes back
## to Results now carries the same numbers the quiz put in the URL, instead of
## `?law=` alone and a screen full of zeroes. The XP award is carried with them,
## for the same reason - it is part of what this run was worth, and the review
## round-trip is not a good place to lose it.
func _result_query() -> String:
	return ("law=%s&session=%d&total=%d&correct=%d&points=%d&pct=%d&perfect=%s&xp=%d"
		% [law_id, session_no, total, correct_count, points, pct, str(perfect),
			_xp_earned])

func _build_ui(xp_earned: int = 0) -> void:
	## QUIZ RESULTS AND TOTAL POINTS
	## Reference composition (board screen 11):
	##   peach outer, a large pale-blue QUIZ SCORE SUMMARY panel, four labelled
	##   stat rows on the left with their values in white boxes, a large white
	##   percentage card on the right, and a DONE plate bottom right.
	var sz: Vector2 = get_viewport_rect().size
	var k: float = clampf(sz.y / 720.0, 0.62, 1.0)

	# Adventure scaffold: the learning-hub world and floating HUD plates every
	# modern screen uses, replacing the retired pale RefUI page. The score
	# summary, texts and navigation below are unchanged.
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

	# ---- floating HUD: BACK plate + QUIZ RESULTS banner + XP + gear ----------
	# Results is a nested screen under Choices, so Back returns to the
	# Learning Hub choices for this session (router parent).
	root.add_child(_header(k))

	# ---- pale summary panel ------------------------------------------------
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(card)
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(ThemeFactory.radius("xl"))
	sb.content_margin_left = int(22 * k)
	sb.content_margin_right = int(22 * k)
	sb.content_margin_top = int(14 * k)
	sb.content_margin_bottom = int(16 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = maxi(4, int(4 * k))
	sb.border_width_bottom = 2
	sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	card.add_theme_stylebox_override("panel", sb)

	# PanelContainer stacks a single child, so everything goes in one VBox.
	var card_vb := VBoxContainer.new()
	card_vb.add_theme_constant_override("separation", int(10 * k))
	card.add_child(card_vb)

	var title := UIKit.label(Localization.t("quiz_score_summary"),
		int(14 * k), ThemeFactory.COLORS["blue_600"], &"black")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	card_vb.add_child(title)

	var body_row := HBoxContainer.new()
	body_row.add_theme_constant_override("separation", int(20 * k))
	body_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_row.alignment = BoxContainer.ALIGNMENT_CENTER
	card_vb.add_child(body_row)

	# LEFT: label rows with values in small white boxes.
	# LEFT: label rows with values in small white boxes. Centred vertically
	# so the panel does not read as a mostly empty box.
	var rows_center := CenterContainer.new()
	rows_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_row.add_child(rows_center)

	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", int(11 * k))
	rows_center.add_child(rows)

	rows.add_child(_stat_row(Localization.t("final_score"),
		"%d / %d" % [correct_count, total], ThemeFactory.COLORS["blue_600"], k))
	rows.add_child(_stat_row(Localization.t("correct_answers"),
		Localization.tf("correct_value", correct_count),
		ThemeFactory.COLORS["green_500"], k))
	rows.add_child(_stat_row(Localization.t("wrong_answers"),
		Localization.tf("wrong_value", total - correct_count),
		ThemeFactory.COLORS["coral_500"], k))
	rows.add_child(_stat_row(Localization.t("xp_earned"),
		"+%d XP" % xp_earned,
		ThemeFactory.COLORS["orange_400"] if xp_earned > 0
			else ThemeFactory.COLORS["peach_600"], k))

	# Completion status is stated in words under the percentage, in the card
	# below: a perfect score is what unlocks the next session, so it is spelled
	# out rather than left to be discovered at the level map.

	# RIGHT: the big percentage card.
	var pct_card := PanelContainer.new()
	var psb := StyleBoxFlat.new()
	psb.bg_color = AdventureHud.PARCHMENT
	psb.set_corner_radius_all(ThemeFactory.radius("xl"))
	psb.content_margin_left = int(20 * k)
	psb.content_margin_right = int(20 * k)
	psb.content_margin_top = int(14 * k)
	psb.content_margin_bottom = int(14 * k)
	psb.border_width_left = ThemeFactory.stroke("hairline")
	psb.border_width_right = ThemeFactory.stroke("hairline")
	psb.border_width_top = maxi(4, int(4 * k))
	psb.border_width_bottom = ThemeFactory.stroke("hairline")
	psb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(psb, "raised", 0.14)
	pct_card.add_theme_stylebox_override("panel", psb)
	pct_card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	body_row.add_child(pct_card)

	var pvb := VBoxContainer.new()
	pvb.alignment = BoxContainer.ALIGNMENT_CENTER
	pvb.add_theme_constant_override("separation", int(6 * k))
	pct_card.add_child(pvb)

	var pct_label := UIKit.label("%d%%" % pct, int(38 * k),
		ThemeFactory.COLORS["blue_600"], &"black")
	pct_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pvb.add_child(pct_label)
	_pct_label = pct_label

	# The verdict, and the thing the learner needs to know about the next level.
	#
	# A perfect score is what unlocks the next session, so it is spelled out here
	# rather than left to be discovered by trial and error at the level map. A
	# learner who scores 9/10 should learn why nothing opened.
	var msg_text: String = Localization.t("perfect_score_status") if perfect \
		else Localization.t("near_miss_status") % [correct_count, total]

	var msg := UIKit.label(msg_text,
		int(13 * k), ThemeFactory.COLORS["text_dark"], &"bold")
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	pvb.add_child(msg)

	# The review action. Its label follows what is actually in the list, so a
	# perfect run offers review of ALL the answers rather than a button promising
	# wrong answers there are none of.
	var review_label: String = Localization.t("review_all") if perfect \
		else Localization.t("review_wrong")
	var review := RefUI.plate(review_label, k,
		ThemeFactory.COLORS["blue_600"])
	_paint(review, ThemeFactory.COLORS["blue_600"], ThemeFactory.COLORS["white"])
	review.custom_minimum_size = Vector2(maxf(190.0, 210.0 * k), maxf(44.0, 50.0 * k))
	review.set_meta("goto", "review_wrong")
	review.pressed.connect(_on_review)
	pvb.add_child(review)

	# ---- result actions: BACK TO CHOICES ---------------------------------
	# There is deliberately no PLAY AGAIN here. Sitting a restart button under
	# the score invited an immediate re-sit of the same assessment, and a replay
	# is no longer how a learner accesses a session: Session Select -> Choices ->
	# Progress Check is the route, and it stays available because the session
	# remains unlocked.
	#
	# Answer REVIEW stays: it is the correction step, and removing it would take
	# away the only way to see WHY an answer was wrong.
	var acts := HBoxContainer.new()
	acts.add_theme_constant_override("separation", int(12 * k))
	root.add_child(acts)

	var to_hub := GameButtons.primary(Localization.t("to_choices"), k)
	to_hub.custom_minimum_size = Vector2(maxf(150.0, 150.0 * k),
		maxf(46.0, 52.0 * k))
	to_hub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	to_hub.set_meta("goto", "to_choices")
	to_hub.pressed.connect(_on_hub)
	acts.add_child(to_hub)

	# The un-saved warning, when there is one. Local durability only: it says the
	# attempt's record did not reach this device's disk. Placed with the result
	# actions so it is read as part of this run's outcome.
	if not _attempt_saved:
		root.add_child(_unsaved_banner(k))

	# Where this attempt stands with the teacher's dashboard. It is a separate
	# line because it is a different fact: "saved here" is about this phone,
	# "sent" is about the server, and only the server can answer the second.
	root.add_child(_sync_banner(k))

	_animate_in(card)
	_start_score_animation()

## Stagger the stat rows in, then count every number up to its value.
##
## Deferred by a frame: `_build_ui` runs from `_ready`, so at this point the
## labels exist but are not yet inside the tree, and `Motion.xp_count` on a
## label with no tree quietly does nothing.
func _start_score_animation() -> void:
	await get_tree().process_frame
	# Every button on this screen is live from the first frame, so the learner
	# can leave during that frame and take this screen with them. Resuming a
	# coroutine on a freed instance is an unhandled runtime error, which is what
	# Android reports as a crash.
	if not is_inside_tree():
		return
	for i in _enter_targets.size():
		Motion.card_enter(_enter_targets[i], 0.06 + float(i) * 0.07)
	if _pct_label != null and is_instance_valid(_pct_label):
		Motion.xp_count(_pct_label, 0, pct, 0.85, "%")
	for i in _count_targets.size():
		var pair: Array = _count_targets[i]
		var l: Label = pair[0]
		Motion.xp_count(l, 0, int(pair[1]), 0.55 + float(i) * 0.09)

var _done_btn: Button

## ## THE UN-SAVED WARNING
##
## Shown when the official attempt for this run is in memory but has NOT reached
## the disk. The run's XP, its score, and any unlock it caused are all real and
## are shown normally - a storage failure is not the learner's fault and is not
## something this screen charges them for.
##
## What this banner exists to prevent is the specific lie the old screen told:
## a score that looks permanent next to a record that is gone if the app is
## closed. So it says exactly that, and nothing more.
##
## It is deliberately non-blocking: no modal, no button to dismiss, no
## interruption to leaving the screen. The learner can still read the score,
## review the answers, replay, or go to Choices. The banner retries once on the
## way in and disappears by itself if the write then succeeds, so the normal
## case never shows it at all.
func _unsaved_banner(k: float) -> Control:
	var n: int = AttemptStore.unsaved_attempt_count()
	var text: String = Localization.t("attempt_not_saved") if n <= 1 \
		else Localization.t("attempt_unsaved_count") % [n]

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["coral_100"]
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = int(16 * k)
	sb.content_margin_right = int(16 * k)
	sb.content_margin_top = int(8 * k)
	sb.content_margin_bottom = int(8 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["coral_500"]
	panel.add_theme_stylebox_override("panel", sb)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var label := UIKit.label(text, maxi(11, int(13 * k)),
		ThemeFactory.COLORS["text_dark"], &"black")
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(label)
	return panel

## ## WHERE THIS ATTEMPT STANDS WITH THE TEACHER
##
## A quiet line, not a warning: the score is safe on this phone either way.
## It answers the question a learner actually has after finishing a paper with
## no signal - "did my teacher get it?" - and it is honest about the three
## states that matter:
##
##   synced       the server has the record
##   waiting      it is saved here and will go when there is a signal
##   failed       it is saved here, the upload was refused, nothing was lost
##   local only   this student is not linked to a class, so it has nowhere to go
##
## "Synced" is NEVER shown because a request was sent. It is shown only when
## the record says the server acknowledged it.
func _sync_banner(k: float) -> Control:
	var text: String = Localization.t("sync_local_only")
	var attempt_id: String = str(Router.last_quiz_data.get("attempt_id", ""))
	if not attempt_id.is_empty():
		var record: Dictionary = AttemptStore.record_by_id(attempt_id)
		if not record.is_empty():
			var state: String = AttemptStore.sync_state_of(record)
			match state:
				AttemptStore.SYNC_SYNCED:
					text = Localization.t("sync_synced")
				AttemptStore.SYNC_PENDING, AttemptStore.SYNC_SYNCING:
					text = Localization.t("sync_waiting")
				AttemptStore.SYNC_FAILED:
					text = Localization.t("sync_failed")
				_:
					text = Localization.t("sync_local_only")
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(ThemeFactory.COLORS["blue_100"], 0.85)
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = int(16 * k)
	sb.content_margin_right = int(16 * k)
	sb.content_margin_top = int(6 * k)
	sb.content_margin_bottom = int(6 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["blue_500"]
	panel.add_theme_stylebox_override("panel", sb)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var label := UIKit.label(text, maxi(10, int(12 * k)),
		ThemeFactory.COLORS["text_dark"], &"regular")
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(label)
	return panel

func _paint(b: Button, bg: Color, fg: Color) -> void:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(ThemeFactory.radius("md"))
	s.content_margin_left = 20
	s.content_margin_right = 20
	s.border_width_left = 2
	s.border_width_right = 2
	s.border_width_top = 2
	s.border_width_bottom = 2
	s.border_color = AdventureHud.GOLD_DEEP
	b.add_theme_stylebox_override("normal", s)
	var h := s.duplicate()
	h.bg_color = bg.lightened(0.10)
	b.add_theme_stylebox_override("hover", h)
	var p := s.duplicate()
	p.bg_color = bg.darkened(0.12)
	b.add_theme_stylebox_override("pressed", p)
	for st in ["font_color", "font_color_hover", "font_color_pressed"]:
		b.add_theme_color_override(st, fg)

## One labelled stat row: a small coloured square, the label, then the value
## in a white box - the exact structure on the reference summary panel.
func _stat_row(label: String, value: String, accent: Color, k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(9 * k))

	var chip := PanelContainer.new()
	var csb := StyleBoxFlat.new()
	csb.bg_color = accent
	csb.set_corner_radius_all(ThemeFactory.radius("sm"))
	csb.content_margin_left = int(6 * k)
	csb.content_margin_right = int(6 * k)
	csb.content_margin_top = int(3 * k)
	csb.content_margin_bottom = int(3 * k)
	chip.add_theme_stylebox_override("panel", csb)
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(chip)
	var mark := UIKit.label("•", int(10 * k), Color.WHITE, &"black")
	chip.add_child(mark)

	row.add_child(UIKit.label(label + ":", int(14 * k),
		ThemeFactory.COLORS["text_dark"], &"bold"))

	var grow := Control.new()
	grow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(grow)

	var box := PanelContainer.new()
	var bsb := StyleBoxFlat.new()
	bsb.bg_color = Color(ThemeFactory.COLORS["paper"], 0.99)
	bsb.set_corner_radius_all(ThemeFactory.radius("md"))
	bsb.content_margin_left = int(16 * k)
	bsb.content_margin_right = int(16 * k)
	bsb.content_margin_top = int(5 * k)
	bsb.content_margin_bottom = int(5 * k)
	bsb.border_width_left = ThemeFactory.stroke("hairline")
	bsb.border_width_right = ThemeFactory.stroke("hairline")
	bsb.border_width_top = maxi(2, ThemeFactory.stroke("hairline"))
	bsb.border_width_bottom = ThemeFactory.stroke("hairline")
	bsb.border_color = Color(accent, 0.35)
	box.add_theme_stylebox_override("panel", bsb)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(box)
	var v := UIKit.label(value, int(15 * k),
		ThemeFactory.COLORS["text_dark"], &"black")
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(v)
	# Numeric values count up rather than appearing finished. Registered here so
	# `_build_ui` can start them all after the tree exists.
	if value.is_valid_int():
		_count_targets.append([v, int(value)])
	_enter_targets.append(row)
	return row

func _on_review() -> void:
	AudioManager.sfx("click")
	Router.goto("res://scenes/wrong_answers/wrong_answers.tscn?%s" % _result_query(),
		"slide")

## Results -> Choices. There is no button out to a dashboard: the only way past
## Choices is Back, and Back goes to Select Laws. There is also no replay from
## here any more - see `_build_ui`.
func _on_hub() -> void:
	AudioManager.sfx("click")
	Router.goto(Router.choices_path(law_id, session_no), "slide")

## The floating HUD: BACK plate, parchment QUIZ RESULTS banner, XP pill, gear.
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
		Localization.t("quiz_results_title"), Localization.t("app_name"), k)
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

func _animate_in(card: PanelContainer) -> void:
	card.modulate.a = 0.0
	card.pivot_offset = card.size * 0.5
	card.scale = Vector2(0.94, 0.94)
	var tw := card.create_tween()
	tw.tween_property(card, "modulate:a", 1.0, 0.26)
	tw.parallel().tween_property(card, "scale", Vector2.ONE, 0.34) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)