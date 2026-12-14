extends Control

## PRACTICE RESULTS
##
## =========================================================================
## WHAT THIS SCREEN IS FOR
## =========================================================================
##
## It shows how the attempt went, and - just as importantly - says that none of
## it counts. There is deliberately no XP figure, no level, no badge and no
## "new best", because none of those things happened. A practice result that
## looked like a Progress Check result would teach a student that practice
## advances them, which is the opposite of true.
##
## ## IT IS A DIFFERENT SCREEN, NOT A FLAG
##
## The official `quiz_results.tscn` is what awards, records and celebrates
## progress. Reusing it with a `?practice=1` would mean one screen deciding
## whether the run mattered, and every reward line conditioned on that decision.
## A separate screen cannot accidentally show a reward, because there is no code
## here that could.
##
## ## THE ONE NUMBER THAT IS SHARED
##
## The session cards and the Progress screen read `GameState.quiz_best`, which
## this screen never touches. A perfect practice run leaves the official best
## exactly where it was - which is what lets a student practise freely without
## changing what their Progress Check shows.

var _k: float = 1.0
var law_id: String = ContentDB.PRACTICE_MIXED
## The challenge difficulty this run came from, when it was a challenge.
## Empty for ordinary practice runs, which keeps mixed practice untouched.
var _difficulty: String = ""
var total: int = 0
var correct_count: int = 0
var points: int = 0
var pct: int = 0
var perfect: bool = false
var _wrong: Array = []
## True when the bank could not fill the requested length and fewer were served.
var _short: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_k = clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	var d: Dictionary = Router.practice_data
	law_id = str(d.get("law_id", ContentDB.PRACTICE_MIXED))
	# A challenge run carries its difficulty; ordinary practice does not.
	var diff := str(d.get("difficulty", "")).strip_edges().to_lower()
	_difficulty = diff if diff in ["easy", "medium", "hard"] else ""
	total = int(d.get("total", 0))
	correct_count = int(d.get("correct", 0))
	points = int(d.get("points", 0))
	pct = int(d.get("pct", 0))
	perfect = bool(d.get("perfect", false))
	_wrong = d.get("wrong_list", []) as Array
	_short = bool(d.get("short", false))
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build()

func _build() -> void:
	var k: float = _k
	var challenge: bool = not _difficulty.is_empty()

	# Adventure scaffold: the learning-hub world and floating HUD plates every
	# modern screen uses (the results CARD below keeps its own teal-accented
	# "this does not count" identity in its actions; only the shell migrated).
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

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(8 * k))
	margin.add_child(vb)

	var heading: String = Localization.t("challenge_complete") \
		if challenge else Localization.t("practice_results_title")
	vb.add_child(_header(k, heading))

	var centre := CenterContainer.new()
	centre.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	centre.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(centre)

	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(14 * k))
	sb.content_margin_left = int(26 * k)
	sb.content_margin_right = int(26 * k)
	sb.content_margin_top = int(16 * k)
	sb.content_margin_bottom = int(16 * k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = AdventureHud.GOLD_DEEP
	card.add_theme_stylebox_override("panel", sb)
	centre.add_child(card)

	var cvb := VBoxContainer.new()
	cvb.add_theme_constant_override("separation", int(8 * k))
	card.add_child(cvb)

	var headline: String = Localization.t("well_done").to_upper() \
		if challenge else Localization.t("practice_done").to_upper()
	cvb.add_child(UIKit.label(headline,
		maxi(15, int(20 * k)), ThemeFactory.COLORS["navy_700"], &"extrabold"))

	# The headline is correct-out-of-total, not a percentage and not a grade. A
	# practice run has no pass mark - ten of ten here unlocks nothing.
	var score := UIKit.label("%d / %d" % [correct_count, total],
		maxi(26, int(38 * k)),
		ThemeFactory.COLORS["green_700"] if perfect else ThemeFactory.COLORS["navy_700"],
		&"black")
	score.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cvb.add_child(score)

	if challenge:
		var pct_line := UIKit.label("%d%%" % pct,
			maxi(12, int(16 * k)), ThemeFactory.COLORS["navy_700"], &"bold")
		pct_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cvb.add_child(pct_line)

	# The line that keeps the two activities distinct. It is on the results
	# screen as well as on setup, because this is where a student is most likely
	# to be impressed with their own score.
	var note := UIKit.label(Localization.t("practice_not_counted"),
		maxi(11, int(13 * k)), ThemeFactory.COLORS["text_dark"], &"bold")
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD
	cvb.add_child(note)

	# Challenge carries the full completion summary: difficulty, accuracy,
	# points earned in this attempt and the honest XP figure (zero - Challenge
	# is practice, so no XP is ever credited).
	if challenge:
		cvb.add_child(_challenge_stats(k))

	# Which laws the attempt drew from, so a Mixed run is honestly labelled.
	var src := UIKit.label(
		Localization.tf("practice_source_line", [_law_label()]),
		maxi(10, int(12 * k)), ThemeFactory.COLORS["text_body"], &"regular")
	src.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	src.autowrap_mode = TextServer.AUTOWRAP_WORD
	cvb.add_child(src)

	if _short:
		var sh := UIKit.label(Localization.t("practice_fewer_questions"),
			maxi(10, int(12 * k)), ThemeFactory.COLORS["coral_600"], &"bold")
		sh.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sh.autowrap_mode = TextServer.AUTOWRAP_WORD
		cvb.add_child(sh)

	# The wrong answers are still worth reading, so the reviewer is offered -
	# but as a plain list on this screen rather than the official reviewer,
	# which would repopulate `last_quiz_data` and could be mistaken for an
	# assessment result.
	if not _wrong.is_empty():
		var review := RefUI.plate(
			Localization.tf("practice_review_wrong", [_wrong.size()]), k,
			ThemeFactory.COLORS["teal_500"])
		_paint(review, ThemeFactory.COLORS["teal_500"], ThemeFactory.COLORS["white"])
		review.custom_minimum_size = Vector2(maxf(180.0, 210.0 * k),
			maxf(44.0, 50.0 * k))
		review.set_meta("goto", "practice_review")
		review.pressed.connect(_on_review)
		cvb.add_child(review)

	# ---- actions -----------------------------------------------------------
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(10 * k))
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	cvb.add_child(row)

	var again := RefUI.plate(
		Localization.t("challenge_retry" if challenge else "practice_play_again"), k,
		ThemeFactory.COLORS["navy_700"])
	_paint(again, ThemeFactory.COLORS["navy_700"], ThemeFactory.COLORS["white"])
	again.custom_minimum_size = Vector2(maxf(140.0, 170.0 * k), maxf(44.0, 50.0 * k))
	again.pressed.connect(_on_again)
	row.add_child(again)

	var done := RefUI.plate(
		Localization.t("challenge_back" if challenge else "practice_done_button"), k)
	_paint(done, ThemeFactory.COLORS["paper"], ThemeFactory.COLORS["text_dark"])
	done.custom_minimum_size = Vector2(maxf(140.0, 170.0 * k), maxf(44.0, 50.0 * k))
	if challenge:
		done.pressed.connect(_on_done_challenges)
	else:
		done.pressed.connect(_on_done)
	row.add_child(done)

## The floating HUD: BACK plate + parchment results banner (no XP, no gear:
## practice awards neither, and the header must not imply otherwise).
func _header(k: float, heading: String) -> Control:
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
		heading, Localization.t("app_name"), k)
	banner.custom_minimum_size = Vector2(0, maxf(66.0, 82.0 * k))
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(banner)
	return row

## The four-way completion summary for a Challenge run: difficulty, accuracy,
## the points tally this attempt earned (the engine's per-question point value),
## and the honest XP figure - Challenge is practice, so XP is always zero.
func _challenge_stats(k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(6 * k))
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var plates := [
		["challenge_diff", _difficulty_label()],
		["challenge_accuracy", "%d%%" % pct],
		["challenge_points", str(points)],
		["challenge_xp_earned", "0 XP"],
	]
	for pair in plates:
		var plate := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = AdventureHud.PARCHMENT
		sb.set_corner_radius_all(int(maxf(8.0, 10.0 * k)))
		sb.content_margin_left = int(maxf(8.0, 12.0 * k))
		sb.content_margin_right = int(maxf(8.0, 12.0 * k))
		sb.content_margin_top = int(maxf(4.0, 6.0 * k))
		sb.content_margin_bottom = int(maxf(4.0, 6.0 * k))
		sb.border_width_left = 2
		sb.border_width_right = 2
		sb.border_width_top = 2
		sb.border_width_bottom = 2
		sb.border_color = AdventureHud.GOLD_DEEP
		plate.add_theme_stylebox_override("panel", sb)
		row.add_child(plate)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", int(1.0 * k))
		plate.add_child(col)
		var value_label := UIKit.label(
			str(pair[1]),
			maxi(10, int(15 * k)), ThemeFactory.COLORS["navy_700"], &"extrabold")
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(value_label)
		var key_label := UIKit.label(Localization.t(str(pair[0])).to_upper(),
			maxi(6, int(8 * k)), ThemeFactory.COLORS["text_muted"], &"bold")
		key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		key_label.autowrap_mode = TextServer.AUTOWRAP_WORD
		col.add_child(key_label)
	return row


func _difficulty_label() -> String:
	match _difficulty:
		"easy":
			return Localization.t("easy").to_upper()
		"medium":
			return Localization.t("medium_diff").to_upper()
		_:
			return Localization.t("hard").to_upper()


## Leaves the challenge run and returns to the difficulty board.
func _on_done_challenges() -> void:
	AudioManager.sfx("back")
	Router.practice_data = {}
	Router.goto(Router.PRACTICE_SETUP_PATH, "slide")


## The human name for the law selection this run used.
func _law_label() -> String:
	if law_id == ContentDB.PRACTICE_MIXED:
		return Localization.t("practice_law_mixed")
	return Localization.t(str(ContentDB.law_by_id(law_id).get("title", "")))

func _paint(b: Button, bg: Color, fg: Color) -> void:
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", fg)
	b.add_theme_color_override("font_pressed_color", fg)
	var k := _k
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(10 * k))
	sb.content_margin_left = int(12 * k)
	sb.content_margin_right = int(12 * k)
	sb.content_margin_top = int(8 * k)
	sb.content_margin_bottom = int(8 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = AdventureHud.GOLD_DEEP
	b.add_theme_stylebox_override("normal", sb)
	var h := sb.duplicate()
	h.bg_color = bg.lightened(0.06)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", h)

## Re-run practice with the same law and length.
##
## A NEW sample, not the same questions again - `ContentDB.practice_run` shuffles
## before it takes, so the second attempt is a different set. Re-drawing the same
## ten would make a second attempt pointless.
##
## A challenge run re-deals from the challenge bank AT THE SAME difficulty -
## "Play again" on a hard challenge is another hard challenge, not a mixed
## practice stroll that silently drops the label the learner chose.
func _on_again() -> void:
	AudioManager.sfx("select")
	var built: Array
	if _difficulty.is_empty():
		built = ContentDB.practice_run(law_id, total)
	else:
		built = ContentDB.challenge_run(_difficulty, total)
	var questions: Array = built[0]
	if questions.is_empty():
		AudioManager.sfx("error")
		return
	var data := {
		"law_id": law_id,
		"length": total,
		"questions": questions,
		"short": bool(built[1]),
		"delivered": questions.size(),
	}
	if not _difficulty.is_empty():
		data["difficulty"] = _difficulty
	Router.practice_data = data
	Router.goto("%s?law=%s&length=%d" % [Router.PRACTICE_QUIZ_PATH,
		law_id, total], "scale")

## Back to Choices. The attempt is cleared so it cannot be resumed later.
func _on_done() -> void:
	AudioManager.sfx("select")
	Router.practice_data = {}
	Router.goto(Router.CHOICES_PATH, "slide")

## What was missed, without leaving Practice's channel.
##
## The official reviewer is NOT reused here. That screen reads and writes
## `Router.last_quiz_data`, so sending a practice run through it would drop the
## practice record into the official channel that `quiz.gd._restore_run` reads.
## This list is built from the practice channel and lives and dies with it.
func _on_review() -> void:
	AudioManager.sfx("select")
	var built: Array = Popups.scaffold(ThemeFactory.COLORS["paper"],
		maxf(260.0, 420.0 * _k))
	var layer: CanvasLayer = built[0]
	var vb: VBoxContainer = built[2]

	var title := UIKit.label(Localization.t("practice_review_title"),
		maxi(14, int(18 * _k)), ThemeFactory.COLORS["navy_700"], &"extrabold")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(maxf(240.0, 400.0 * _k), maxf(100.0, 220.0 * _k))
	var list := VBoxContainer.new()
	list.name = "ReviewList"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", int(8 * _k))
	scroll.add_child(list)
	vb.add_child(scroll)

	for w in _wrong:
		var entry: Dictionary = w
		var head := UIKit.label(Localization.tf("question_x_of_y",
			[int(entry.get("number", 0)), maxi(1, total)]),
			maxi(11, int(13 * _k)), ThemeFactory.COLORS["navy_700"], &"extrabold")
		list.add_child(head)
		var qt := UIKit.label(str(entry.get("question", "")),
			maxi(10, int(12 * _k)), ThemeFactory.COLORS["text_dark"], &"bold")
		qt.autowrap_mode = TextServer.AUTOWRAP_WORD
		list.add_child(qt)
		var got := str(entry.get("your_answer", ""))
		var ans := UIKit.label(Localization.tf("practice_your_answer",
			[got if not got.is_empty() else Localization.t("practice_time_up")]),
			maxi(10, int(12 * _k)), ThemeFactory.COLORS["coral_600"], &"regular")
		ans.autowrap_mode = TextServer.AUTOWRAP_WORD
		list.add_child(ans)
		var right := UIKit.label(Localization.tf("practice_correct_answer",
			[str(entry.get("correct_answer", ""))]),
			maxi(10, int(12 * _k)), ThemeFactory.COLORS["green_700"], &"regular")
		right.autowrap_mode = TextServer.AUTOWRAP_WORD
		list.add_child(right)
		var why := UIKit.label(str(entry.get("explain", "")),
			maxi(10, int(12 * _k)), ThemeFactory.COLORS["text_body"], &"regular")
		why.autowrap_mode = TextServer.AUTOWRAP_WORD
		list.add_child(why)

	var close := GameButtons.primary(Localization.t("close"), _k)
	close.custom_minimum_size = Vector2(0, maxf(40.0, 46.0 * _k))
	close.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.close_popup(layer))
	vb.add_child(close)

	Router.show_popup(layer)
	Motion.popup_open(built[1])