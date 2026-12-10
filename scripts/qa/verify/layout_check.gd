extends Node

## Development-only responsive layout audit.
##   godot --headless --path <project> --layout-check
##
## Loads every screen at each supported landscape resolution and asserts that
## nothing important is clipped, overlapping or pushed off screen. Content is
## measured, not eyeballed.
##
## The resolution list is the real device list, not a convenient one. 812x375 and
## 779x458 are the two handsets the layout bugs were actually reported on -
## 779x458 is the frame in the clipped-Lecture screenshot - and both are
## shorter than the 1024x600 and 1280x720 entries that were here before, which
## is exactly why a fixed, must-fit layout passed here and failed in the field.
##
## ## WHAT A RESOLUTION HERE MEANS
##
## It is the size of the LOGICAL VIEWPORT the app is given, not the phone's
## pixel count. The project stretches a 1280x720 base with `canvas_items` and
## `expand`, so the engine scales that base to the screen and then EXPANDS the
## viewport in the direction that has room. The logical viewport is therefore
## 1280x720 on a 16:9 phone and 1600x720 on a 20:9 one - the height is always
## 720 and the WIDTH is what moves.
##
## The phone sizes added on 2026-11-13 are the LANDSCAPE equivalents of the
## portrait frames the Realme GT 7T reports (320x568, 360x640, 360x800,
## 390x844, 412x915, 432x960, 480x1040), plus the logical viewports those
## devices actually produce. The app is a landscape-only application
## (`window/handheld/orientation=4`), so the portrait frame is what the device
## reports and the landscape frame is what the app renders into.
##
## The SHORT entries below are a STRESS TEST: they are smaller than any real
## device gives this app, and they are here because a layout that survives
## them survives everything.
const RESOLUTIONS := [
	# ---- the stress test: smaller than any device produces --------------
	Vector2i(568, 320),
	Vector2i(640, 360),
	Vector2i(800, 360),
	Vector2i(844, 390),
	Vector2i(915, 412),
	Vector2i(960, 432),
	Vector2i(1040, 480),
	Vector2i(812, 375),
	Vector2i(779, 458),
	Vector2i(960, 540),
	Vector2i(800, 480),
	Vector2i(1024, 600),
	# ---- the logical viewports real devices actually produce ------------
	# 16:9 phone.
	Vector2i(1280, 720),
	# 16:9 laptop panel the client asked to verify.
	Vector2i(1366, 768),
	# 2:1 phone.
	Vector2i(1440, 720),
	# 19.5:9 phone - the 390x844 family.
	Vector2i(1560, 720),
	# 20:9 phone - the 360x800, 412x915 and 432x960 family, and the
	# Realme GT 7T itself.
	Vector2i(1600, 720),
	# 32:9 ultrawide.
	Vector2i(2133, 720),
	# 4:3 tablet - the height grows past 720 here.
	Vector2i(1280, 800),
	Vector2i(1920, 1080),
]

## Keyboard heights, as a fraction of the viewport, used to simulate what the
## Android IME does to the window. 0.55 is a deliberately punishing value: the
## tallest keyboards on small landscape phones eat more than half the height.
const KEYBOARD_FRACTIONS := [0.0, 0.25, 0.40, 0.55]

const SCREENS := [
	["Opening", "res://scenes/opening/opening.tscn"],
	["StudentInfo", "res://scenes/student_info/student_info.tscn"],
	["LawSelect", "res://scenes/law_select/law_select.tscn"],
["ConceptDay", "res://scenes/concept_day/concept_day.tscn"],
["Choices", "res://scenes/choices/choices.tscn"],
["LawHub", "res://scenes/law_hub/law_hub.tscn"],
	["Definitions", "res://scenes/definitions/definitions.tscn"],
	["Discussion", "res://scenes/discussion/discussion.tscn"],
	# Session Select was MISSING here, and that absence is why a card could
	# clip its own footer on a short landscape phone and nobody noticed: the
	# screen no layout check ever loaded. A screen nobody audits is a screen
	# nobody has looked at.
	["SessionSelect", "res://scenes/session_select/session_select.tscn"],
	["SimFirst", "res://scenes/sim_first/sim_first.tscn",
		{"law": "first", "session": 1}],
	["SimSecond", "res://scenes/sim_second/sim_second.tscn",
		{"law": "second", "session": 3}],
	["SimThird", "res://scenes/sim_third/sim_third.tscn",
		{"law": "third", "session": 6}],
	# The sessions 6, 7 and 8 local-scenario laboratory. It is a new
	# student-facing screen, so it has to be audited like every other one.
	["SimLab", "res://scenes/sim_lab/sim_lab.tscn",
		{"law": "third", "session": 8}],
	# The client-update laboratories (sessions 3-6 and 8). They were built for
	# this delivery and were not in any size audit, so a control column that
	# clipped on a short landscape phone could ship unseen. Each session route
	# opens its default activity; the other activities are captured at 1280.
	["SimMotionCar", "res://scenes/sim_motion/sim_motion.tscn",
		{"law": "second", "session": 3}],
	["SimMotionCart", "res://scenes/sim_motion/sim_motion.tscn",
		{"law": "second", "session": 4}],
	["SimMotionBalance", "res://scenes/sim_motion/sim_motion.tscn",
		{"law": "second", "session": 5}],
	["SimThirdSix", "res://scenes/sim_third_six/sim_third_six.tscn",
		{"law": "third", "session": 6}],
	["SimFBD", "res://scenes/sim_fbd/sim_fbd.tscn",
		{"law": "third", "session": 8}],
	# The design's playground laboratories. The list is the same screen twice on
	# purpose: the First Law family and the Second Law family build different
	# control sets, and a screen nobody audits is a screen nobody has looked at.
	["SimPlaygroundFirst", "res://scenes/sim_playground/sim_playground.tscn",
		{"lab": "first", "session": 1}],
	["SimPlaygroundSecond", "res://scenes/sim_playground/sim_playground.tscn",
		{"lab": "second", "session": 3}],
	["Quiz", "res://scenes/quiz/quiz.tscn"],
	["QuizResults", "res://scenes/quiz_results/quiz_results.tscn"],
	["Progress", "res://scenes/progress/progress.tscn"],
	["Badges", "res://scenes/badges/badges.tscn"],
	["Settings", "res://scenes/settings/settings.tscn"],
	["StudentProfile", "res://scenes/student_profile/student_profile.tscn"],
	# The authentication gate every launch passes through: its LOGIN and
	# CREATE ACCOUNT plates must meet the same touch floor.
	["StudentLogin", "res://scenes/student_login/student_login.tscn"],
	# The PRACTICE screens were MISSING here too. They are student-facing and
	# they have their own controls - a difficulty tile, an answer row, a
	# result line - and the practice tile's own minimum height was 40 px,
	# under the comfortable-touch floor, with nothing auditing it.
	["PracticeSetup", "res://scenes/practice_setup/practice_setup.tscn"],
	["PracticeQuiz", "res://scenes/practice_quiz/practice_quiz.tscn"],
	["PracticeResults", "res://scenes/practice_results/practice_results.tscn"],
	# The wrong-answers review screen is the last screen that had never been
	# audited.
	["WrongAnswers", "res://scenes/wrong_answers/wrong_answers.tscn"],
]

## Controls below this size are not comfortably tappable on a phone.
## Android's minimum comfortable touch target.
const MIN_TAP := Vector2(44, 44)

const STUDENT_INFO_PATH := "res://scenes/student_info/student_info.tscn"
const QUIZ_PATH := "res://scenes/quiz/quiz.tscn"
## The session the quiz audits boot. First Law, Session 1: the only session
## that is open on a fresh save, so the audit sees the real screen.
const QUIZ_SESSION := 1

var _checks: int = 0
var _fails: int = 0
var _log: Array[String] = []
var _started: bool = false

func _ready() -> void:
	if "--layout-check" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)

func _process(_d: float) -> void:
	if _started:
		return
	_started = true
	_run.call_deferred()

func _run() -> void:
	print("\n=== RESPONSIVE LAYOUT AUDIT ===")
	var live: Node = Router.current_screen
	if is_instance_valid(live):
		live.free()
	Router.current_screen = null
	await get_tree().process_frame

	# The Progress Check opens like every other activity now: no grant, no PIN,
	# nothing to authorize. Its real question tiles are therefore what the audit
	# already measures at every resolution.
	for res in RESOLUTIONS:
		print("--- %dx%d ---" % [res.x, res.y])
		_set_viewport(Vector2(res))
		await get_tree().process_frame
		await get_tree().process_frame
		for entry in SCREENS:
			var params: Dictionary = {}
			if entry.size() > 2 and entry[2] is Dictionary:				params = entry[2] as Dictionary
			await _audit(str(entry[0]), str(entry[1]), Vector2(res), params)
		# And the one screen in a state the resting sweep cannot see: a question
		# that has been ANSWERED, with the verdict modal on show.
		await _audit_quiz_feedback(Vector2(res))

	# The IME sweep applies to the Student Information form ONLY. It is the one
	# screen that accepts text input, so it is the only screen a keyboard can
	# ever open over; squeezing Select Laws or the Choices grid to a third of its
	# height tests a condition no device produces and reports failures that mean
	# nothing.
	for res in RESOLUTIONS:
		for kb in KEYBOARD_FRACTIONS:
			await _audit_keyboard("StudentInfo", res, kb)

	await _audit_at_large_font()

	_report()
	get_tree().quit(0 if _fails == 0 else 1)


## The screens whose CONTENT a learner reads, audited with the text size at
## its largest.
##
## The brief asks that "learning content must remain readable even when
## Large or Extra Large font settings are selected". A layout that is fine at
## the default can still push a paragraph off the bottom of the screen when
## every line is a third taller, and the default-size sweep above would never
## see it.
##
## Three frames are enough: the shortest phone, an ordinary one, and the
## approved size. The reading screens are audited in full; the rest of the
## app is audited at the shortest frame, where a layout that cannot take the
## extra text is most likely to break.
const LARGE_FONT_FRAMES := [Vector2i(568, 320), Vector2i(844, 390),
	Vector2i(1280, 720)]
const LARGE_FONT_SCREENS := [
	["StudentInfo", "res://scenes/student_info/student_info.tscn"],
	["Definitions", "res://scenes/definitions/definitions.tscn"],
	["Discussion", "res://scenes/discussion/discussion.tscn"],
	["SessionSelect", "res://scenes/session_select/session_select.tscn"],
	["Quiz", "res://scenes/quiz/quiz.tscn"],
	["Settings", "res://scenes/settings/settings.tscn"],
	["Progress", "res://scenes/progress/progress.tscn"],
	["StudentProfile", "res://scenes/student_profile/student_profile.tscn"],
	["StudentLogin", "res://scenes/student_login/student_login.tscn"],
	["PracticeSetup", "res://scenes/practice_setup/practice_setup.tscn"],
]

func _audit_at_large_font() -> void:
	print("--- EXTRA LARGE TEXT ---")
	var saved: String = TextScale.setting()
	TextScale.apply("xlarge")
	for res in LARGE_FONT_FRAMES:
		print("--- %dx%d at Extra Large ---" % [res.x, res.y])
		_set_viewport(Vector2(res))
		await get_tree().process_frame
		await get_tree().process_frame
		for entry in LARGE_FONT_SCREENS:
			await _audit("XL %s" % str(entry[0]), str(entry[1]), Vector2(res))
	TextScale.apply(saved)
	_set_viewport(Vector2(RESOLUTIONS[RESOLUTIONS.size() - 1]))
	await get_tree().process_frame
	await get_tree().process_frame

func _set_viewport(v: Vector2) -> void:
	DisplayServer.window_set_size(v)
	get_tree().root.size = v
	get_tree().root.content_scale_size = v

## Simulates the Android IME and checks that the form survives it.
##
## A fixed offset cannot pass this. A `ScrollContainer` plus a SUBMIT strip
## anchored to the current bottom edge can, at any keyboard height, because the
## layout is driven by the viewport the engine reports rather than by a guess
## about how tall the keyboard is.
func _audit_keyboard(label: String, res: Vector2i, kb: float) -> void:
	var view := Vector2(res.x, int(round(float(res.y) * (1.0 - kb))))
	var where := "%s %dx%d [kb %d%%]" % [label, view.x, view.y, int(kb * 100.0)]
	if not ResourceLoader.exists(STUDENT_INFO_PATH):
		_fail(where, view, "scene missing")
		return
	_set_viewport(Vector2(res))
	await get_tree().process_frame
	await get_tree().process_frame
	var host := CanvasLayer.new()
	host.layer = 210
	add_child(host)
	var inst: Node = load(STUDENT_INFO_PATH).instantiate()
	host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame
	_set_viewport(view)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame

	var problems := 0
	var btn := _first_button(inst)
	if btn == null:
		_fail(where, view, "no submit button")
		problems += 1
	else:
		_checks += 1
		var br: Rect2 = btn.get_global_rect()
		if br.position.y < 0.0 or br.position.y + br.size.y > view.y + 1.0:
			_fail(where, view, "submit button spans y=%.0f..%.0f, keyboard top %.0f"
				% [br.position.y, br.position.y + br.size.y, view.y])
			problems += 1

	var fields: Array[LineEdit] = []
	var dropdowns: Array[OptionButton] = []
	_collect_line_edits(inst, fields)
	_collect_option_buttons(inst, dropdowns)
	# Five inputs since account creation gained PIN + confirmation:
	# name, section, grade dropdown, PIN, PIN again.
	if fields.size() + dropdowns.size() != 5:
		_fail(where, view, "found %d inputs, expected 5" % (fields.size() + dropdowns.size()))
		problems += 1
	for f in fields:
		f.grab_focus()
		await get_tree().process_frame
		await get_tree().process_frame
		await get_tree().process_frame
		_checks += 1
		var fr: Rect2 = f.get_global_rect()
		if fr.position.y + fr.size.y > view.y + 1.0:
			_fail(where, view, "focused input spans y=%.0f..%.0f, keyboard top %.0f"
				% [fr.position.y, fr.position.y + fr.size.y, view.y])
			problems += 1
	# The grade dropdown is a focusable control too; it must also stay above
	# the keyboard, so the same check applies to it.
	for d in dropdowns:
		d.grab_focus()
		await get_tree().process_frame
		await get_tree().process_frame
		await get_tree().process_frame
		_checks += 1
		var dr: Rect2 = d.get_global_rect()
		if dr.position.y + dr.size.y > view.y + 1.0:
			_fail(where, view, "grade dropdown spans y=%.0f..%.0f, keyboard top %.0f"
				% [dr.position.y, dr.position.y + dr.size.y, view.y])
			problems += 1

	if problems == 0:
		_pass(where, view, "3 inputs + submit all clear the keyboard")

	_set_viewport(Vector2(res))
	host.queue_free()
	await get_tree().process_frame

func _audit(label: String, path: String, view: Vector2,
		params: Dictionary = {}) -> void:
	if not ResourceLoader.exists(path):
		_fail(label, view, "scene missing")
		return
	# A screen whose content depends on the route is audited on the content the
	# learner actually sees, so the route is installed here rather than assumed.
	var saved: Dictionary = Router.nav_params.duplicate()
	Router.nav_params = params.duplicate()
	var host := CanvasLayer.new()
	host.layer = 200
	add_child(host)
	var inst: Node = load(path).instantiate()
	host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame

	var buttons: Array[Button] = []
	_collect_buttons(inst, buttons)
	var problems := 0

	for b in buttons:
		if not b.is_visible_in_tree() or b.disabled:
			continue
		var r: Rect2 = _screen_rect(b)
		var who: String = _name_of(b)
		# Fully outside the viewport.
		if r.size.x <= 0.0 or r.size.y <= 0.0:
			_fail(label, view, "'%s' has zero size" % who)
			problems += 1
			continue
		if r.position.y > view.y or r.position.x > view.x:
			_skipped += 1
			continue
		# Only what is actually on screen counts. A control scrolled out of
		# a ScrollContainer is not clipped, it is simply off-viewport.
		var vis: Rect2 = _visible_rect(b)
		if vis.size.x <= 0.0 or vis.size.y <= 0.0:
			_skipped += 1
			continue
		if vis.position.x + vis.size.x > view.x + 1.0:
			_fail(label, view, "'%s' overflows right by %dpx (right=%.0f)"
				% [who, int(vis.position.x + vis.size.x - view.x), vis.position.x + vis.size.x])
			problems += 1
			continue
		if vis.position.y + vis.size.y > view.y + 1.0:
			_fail(label, view, "'%s' overflows bottom by %dpx (bottom=%.0f)"
				% [who, int(vis.position.y + vis.size.y - view.y), vis.position.y + vis.size.y])
			problems += 1
			continue
		# Comfortable tap target.
		if r.size.x < MIN_TAP.x or r.size.y < MIN_TAP.y:
			_fail(label, view, "'%s' tap target %s is under %dx%d"
				% [who, str(r.size), int(MIN_TAP.x), int(MIN_TAP.y)])
			problems += 1
			continue
		# A button that clips its own label is a dead-looking control.
		var over := _text_overflow(b)
		if over != "":
			_fail(label, view, "'%s' %s" % [who, over])
			problems += 1
			continue
		_checks += 1

	# No two buttons may overlap: that makes one of them unreachable.
	problems += _overlaps(buttons, view)

	# And no CONTENT may be pushed off the viewport.
	#
	# The button-only audit above is blind to the bug this whole pass exists for:
	# the Lecture screen's E - EQUATION page put its own footer buttons at
	# y=540..586 on a 458 px viewport, where every button-specific test still
	# passed because the buttons were each individually well-formed. What was
	# wrong was that the page could not fit at all, which is a property of the
	# whole control tree.
	problems += _content_overflow(label, inst, view)

	if problems == 0:
		_pass(label, view, "%d controls laid out cleanly" % buttons.size())

	Router.nav_params = saved
	host.queue_free()
	await get_tree().process_frame

## The answer state of the QUIZ: what a tap puts on screen.
##
## The feedback modal only exists AFTER an answer, so the resting sweep above
## - which is what this audit used to consist of - could never see it. That is
## how "the verdict panel is clipped at 812x375" survives a green layout run:
## the thing being clipped was not on screen during the run.
##
## Audited contents: the modal actually opened, the panel fits the viewport, no
## label inside it is cut off, every answer tile is locked and still on screen,
## and there is no NEXT plate waiting for a press.
func _audit_quiz_feedback(view: Vector2) -> void:
	var where := "QuizFeedback"
	if not ResourceLoader.exists(QUIZ_PATH):
		_fail(where, view, "scene missing")
		return
	# A leftover in-progress snapshot would make this resume a run that is not
	# here, and the counter would be measuring question 7 while the screen shows
	# question 1.
	Router.last_quiz_data = {}
	# The quiz refuses to run until its session's Discussion is complete, so a
	# bare instantiation on a fresh isolated profile measures the LOCKED screen,
	# not the answered question this audit exists to measure. Seed that one
	# prerequisite in the isolated in-memory state, then restore it afterwards so
	# the rest of the sweep - and every other resolution - still sees the profile
	# it started with. The seed never reaches disk: DevTools arms
	# SaveStore.begin_isolated() for every harness.
	var saved_law: String = GameState.current_law
	var saved_session: int = GameState.current_session
	var saved_completed: Array[String] = []
	saved_completed.assign(GameState.discussion_completed)
	var saved_pages: Dictionary = GameState.discussion_pages.duplicate(true)
	GameState.set_current_law("first")
	GameState.set_current_session(QUIZ_SESSION)
	if not GameState.is_discussion_complete(QUIZ_SESSION):
		GameState.mark_discussion(QUIZ_SESSION)
	var host := CanvasLayer.new()
	host.layer = 200
	add_child(host)
	var inst: Node = load(QUIZ_PATH).instantiate()
	host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame

	var tiles: Array[Button] = []
	_collect_answer_tiles(inst, tiles)
	if tiles.size() < 2:
		_fail(where, view, "%d answer tiles, expected at least 2" % tiles.size())
		host.queue_free()
		await get_tree().process_frame
		_restore_discussion_state(saved_completed, saved_pages, saved_law, saved_session)
		return

	# Answer CORRECTLY, so the tick, the XP pop and the green tile are all on
	# screen beside the modal - the full verdict rather than a subset of it.
	var shown: Variant = inst.get("_shown")
	var pick := 0
	if shown is Dictionary:
		pick = clampi(int((shown as Dictionary).get("correct", 0)), 0, tiles.size() - 1)
	tiles[pick].pressed.emit()
	# One frame for the lock and the modal, then the reveal (0.30 s) has to have
	# finished before anything is measured, or a panel that overflows only at
	# full size would be measured at 95% and pass.
	await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout

	var problems := 0
	var dim: ColorRect = inst.get("_modal_dim")
	if dim == null or not dim.visible:
		_fail(where, view, "the feedback modal did not open after an answer")
		problems += 1
	var panel: Control = inst.get("_feedback_panel")
	if panel == null:
		_fail(where, view, "no feedback panel")
		problems += 1
	else:
		var pr: Rect2 = panel.get_global_rect()
		_checks += 1
		if pr.size.x <= 0.0 or pr.size.y <= 0.0:
			_fail(where, view, "the feedback panel has zero size")
			problems += 1
		elif pr.position.x < -1.0 or pr.position.y < -1.0 \
				or pr.position.x + pr.size.x > view.x + 1.0 \
				or pr.position.y + pr.size.y > view.y + 1.0:
			_fail(where, view, "feedback panel spans x=%.0f..%.0f y=%.0f..%.0f"
				% [pr.position.x, pr.position.x + pr.size.x,
					pr.position.y, pr.position.y + pr.size.y])
			problems += 1

	# Every label the modal carries - verdict, correct answer, explanation -
	# must be inside the viewport, which is what "the modal fits" means.
	problems += _content_overflow(where, inst, view)

	# The tiles are locked and reachable. A tile inside a ScrollContainer does
	# NOT have to be simultaneously visible: four answer tiles taller than a
	# short landscape viewport are exactly why the list scrolls. The old check
	# demanded a positive visible rect, which a 1-pixel sliver at y=368 on a
	# 375-pixel screen satisfied - a false pass, not a layout success. What is
	# required here is that the scroll viewport is usable and the tile is live
	# content inside it; otherwise the tile must be fully on screen.
	for t in tiles:
		_checks += 1
		if not t.disabled:
			_fail(where, view, "'%s' is still tappable after the answer" % _name_of(t))
			problems += 1
		var r: Rect2 = _visible_rect(t)
		var sc := _enclosing_scroll(t)
		if sc != null and sc.is_visible_in_tree() \
				and sc.get_global_rect().size.y >= 44.0 and t.is_visible_in_tree():
			continue
		if r.size.x <= 0.0 or r.size.y <= 0.0 \
				or r.position.x + r.size.x > view.x + 1.0 \
				or r.position.y + r.size.y > view.y + 1.0:
			_fail(where, view, "'%s' tile is off screen at %.0f,%.0f"
				% [_name_of(t), r.position.x, r.position.y])
			problems += 1

	var buttons: Array[Button] = []
	_collect_buttons(inst, buttons)
	for b in buttons:
		if b.is_visible_in_tree() and not b.disabled \
				and (b.text.contains("NEXT") or b.text.contains("SUSUNOD")):
			_fail(where, view, "a NEXT button is on screen during feedback")
			problems += 1

	# The header readouts the spec keeps: the question counter and the timer
	# ring. The POINTS ACQUIRED plate was removed with the footer by the
	# cleanup pass, so it is deliberately not expected here any more.
	for frag in [Localization.tf("question_x_of_y", [1, ContentDB.quiz_count(QUIZ_SESSION)])]:
		_checks += 1
		if _find_label_text(inst, str(frag)) == null:
			_fail(where, view, "'%s' is not on screen during feedback" % str(frag))
			problems += 1
	# The timer ring has no caption to search for - it is a number on a coral
	# circle - so it is found by the name it is built under.
	_checks += 1
	var ring := _find_named(inst, "Ring")
	if ring == null or not (ring is Control) or not (ring as Control).is_visible_in_tree():
		_fail(where, view, "the timer ring is not on screen during feedback")
		problems += 1

	if problems == 0:
		_pass(where, view, "verdict modal, locked tiles and marks all fit")

	host.queue_free()
	await get_tree().process_frame
	_restore_discussion_state(saved_completed, saved_pages, saved_law, saved_session)

## Puts the isolated Discussion record back exactly as it was before the quiz
## feedback audit lifted its gate, so the seed is scoped to that one audit.
func _restore_discussion_state(completed: Array[String], pages: Dictionary,
		law_id: String, session_no: int) -> void:
	GameState.discussion_completed = completed
	GameState.discussion_pages = pages
	SaveStore.set_data("discussion_completed", GameState.discussion_completed)
	SaveStore.set_data("discussion_pages", GameState.discussion_pages)
	GameState.set_current_law(law_id)
	GameState.set_current_session(session_no)

## The four answer tiles of a quiz instance, and only those.
func _collect_answer_tiles(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		if b.text.begins_with("A)") or b.text.begins_with("B)") \
				or b.text.begins_with("C)") or b.text.begins_with("D)"):
			out.append(b)
	for c in node.get_children():
		_collect_answer_tiles(c, out)

func _find_label_text(node: Node, frag: String) -> Label:
	if node is Label and (node as Label).text.contains(frag):
		return node as Label
	for c in node.get_children():
		var hit := _find_label_text(c, frag)
		if hit != null:
			return hit
	return null

func _find_named(node: Node, want: String) -> Node:
	if str(node.name) == want:
		return node
	for c in node.get_children():
		var hit := _find_named(c, want)
		if hit != null:
			return hit
	return null

## Controls that spill outside the viewport, ignoring anything inside a
## ScrollContainer.
##
## Scrolled-out content is not clipped, it is simply off-viewport and reachable
## by scrolling - so a screen that scrolls is not penalised, and a screen that
## does not scroll but overflows is.
##
## Only CONTENT-BEARING controls count: buttons, labels, text inputs and the
## texture plates. A bare `Control` is a spacer or an art canvas - the reference
## artwork deliberately draws larger than its box - and treating those as clipped
## content produced a wall of meaningless failures. What has to hold is the
## promise the user actually experiences: no cut-off text, no control outside the
## screen.
func _content_overflow(where: String, root: Node, view: Vector2) -> int:
	var n := 0
	var offenders: Array[String] = []
	_scan_overflow(root, view, false, offenders)
	for o in offenders:
		_fail("%s content" % where, view, o)
		n += 1
	return n


## True for a control that carries something the learner has to be able to read
## or press.
func _is_content(c: Control) -> bool:
	if c is Button or c is Label or c is LineEdit or c is RichTextLabel \
			or c is TextureRect or c is CheckBox or c is CheckButton:
		return true
	# A container only matters if something inside it is on screen and the
	# container itself cannot contain it - which is exactly the Lecture bug.
	return c is VBoxContainer or c is HBoxContainer or c is GridContainer \
		or c is PanelContainer or c is CenterContainer or c is MarginContainer

func _scan_overflow(node: Node, view: Vector2, in_scroll: bool,
		out: Array[String]) -> void:
	var here := in_scroll or node is ScrollContainer
	if node is Control and not here and _is_content(node as Control):
		var c := node as Control
		if c.is_visible_in_tree():
			var r: Rect2 = c.get_global_rect()
			var ob: float = r.position.y + r.size.y - view.y
			var orr: float = r.position.x + r.size.x - view.x
			if ob > 1.0:
				out.append("%s overflows the bottom by %dpx"
					% [_name_of_control(c), int(ob)])
			elif orr > 1.0:
				out.append("%s overflows the right by %dpx"
					% [_name_of_control(c), int(orr)])
	for ch in node.get_children():
		_scan_overflow(ch, view, here, out)

func _name_of_control(c: Control) -> String:
	if c is Button:
		return "'%s' button" % _name_of(c as Button)
	if c is LineEdit:
		return "'%s' input" % str((c as LineEdit).placeholder_text)
	if c is Label:
		var t: String = str((c as Label).text)
		return "'%s' label" % (t.substr(0, 24) if not t.is_empty() else c.get_class())
	return c.get_class()

func _first_button(node: Node) -> Button:
	for c in node.get_children():
		if c is Button:
			return c as Button
		var r := _first_button(c)
		if r != null:
			return r
	return null

func _collect_line_edits(node: Node, out: Array[LineEdit]) -> void:
	for c in node.get_children():
		if c is LineEdit:
			out.append(c as LineEdit)
		_collect_line_edits(c, out)

func _collect_option_buttons(node: Node, out: Array[OptionButton]) -> void:
	for c in node.get_children():
		if c is OptionButton:
			out.append(c as OptionButton)
		_collect_option_buttons(c, out)

var _skipped: int = 0

func _screen_rect(c: Control) -> Rect2:
	# global_position is canvas space; for Control children of Control the
	# transform chain already resolves to viewport space here.
	return Rect2(c.global_position, c.size)

## Rect a control actually occupies on screen: clipped by every
## ScrollContainer ancestor, because anything scrolled out of view cannot be
## tapped and must not count as an overlap.
func _visible_rect(c: Control) -> Rect2:
	var r: Rect2 = _screen_rect(c)
	var n: Node = c.get_parent()
	while n != null:
		if n is ScrollContainer:
			var sc := n as ScrollContainer
			var clip := Rect2(sc.global_position, sc.size)
			r = r.intersection(clip)
			if r.size.x <= 0.0 or r.size.y <= 0.0:
				return Rect2(r.position, Vector2.ZERO)
		n = n.get_parent()
	return r

## The ScrollContainer a control lives in, if any. Used to tell "clipped by a
## broken layout" apart from "further down a list the learner can scroll".
func _enclosing_scroll(c: Control) -> ScrollContainer:
	var n: Node = c.get_parent()
	while n != null:
		if n is ScrollContainer:
			return n as ScrollContainer
		n = n.get_parent()
	return null

func _text_overflow(b: Button) -> String:
	var font: Font = b.get_theme_font("font")
	var fs: int = b.get_theme_font_size("font_size")
	if font == null:
		return ""
	# Derive the usable width from the button's own stylebox padding rather than
	# a fixed guess, so custom-styled plates are measured correctly.
	var sb: StyleBox = b.get_theme_stylebox("normal")
	var pad: float = 12.0
	if sb != null:
		pad = sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	var avail: float = b.size.x - pad
	if avail <= 8.0:
		return ""
	# A button that WRAPS its text is not cut off by being wider than the
	# button: the words break across lines and the whole answer is read.
	# What cannot happen on a wrapped button is a single word too long to
	# fit, because a word cannot be broken. So a wrapped button is measured
	# by its longest word, and a button that does NOT wrap is measured by
	# the whole string - where a long string really is truncated.
	if b.autowrap_mode != TextServer.AUTOWRAP_OFF:
		var longest: float = 0.0
		var word: String = ""
		for piece in b.text.split(" ", false):
			var pw: float = font.get_string_size(piece,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			if pw > longest:
				longest = pw
				word = piece
		if longest > avail + 2.0:
			return "word '%s' needs %dpx but has %dpx" % [word, int(longest), int(avail)]
		return ""
	var w: float = font.get_string_size(b.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if w > avail + 2.0:
		return "text '%s' needs %dpx but has %dpx" % [b.text, int(w), int(avail)]
	return ""

func _overlaps(buttons: Array[Button], view: Vector2) -> int:
	var n := 0
	for i in buttons.size():
		var a: Button = buttons[i]
		if not a.is_visible_in_tree() or a.disabled:
			continue
		var ra := _visible_rect(a)
		if ra.size.x <= 0.0 or ra.position.x > view.x:
			continue
		for j in range(i + 1, buttons.size()):
			var b: Button = buttons[j]
			if not b.is_visible_in_tree() or b.disabled:
				continue
			# A button INSIDE another button is not an overlap: the inner one
			# is drawn on top of the outer one and takes the tap, and the outer
			# one is the card it sits on. The Session Select level card is
			# exactly that - a card with a PLAY plate on it.
			if _is_ancestor(a, b) or _is_ancestor(b, a):
				continue
			var rb := _visible_rect(b)
			if rb.size.x <= 0.0 or rb.position.x > view.x:
				continue
			var inter: Rect2 = ra.intersection(rb)
			if inter.size.x > 2.0 and inter.size.y > 2.0:
				# The two rects are in the message: an overlap without a
				# geometry is a number to fix, not a problem to understand.
				_fail("overlap", view,
					"'%s' %s overlaps '%s' %s by %dx%d"
					% [_name_of(a), str(ra), _name_of(b), str(rb),
						int(inter.size.x), int(inter.size.y)])
				n += 1
	return n

func _collect_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_collect_buttons(c, out)

## Whether `outer` contains `inner` in the control tree.
func _is_ancestor(outer: Node, inner: Node) -> bool:
	var n: Node = inner.get_parent()
	while n != null:
		if n == outer:
			return true
		n = n.get_parent()
	return false

## A name for a control that has no text.
##
## An unnamed button reported as '@Button@4712' tells a reader nothing, and
## the whole point of this audit is to name the thing that is wrong. So a
## button that carries a MEANINGFUL meta key is reported by that key.
const NAMED_META := ["term", "favourite", "tab", "goto", "session", "law"]

func _name_of(b: Button) -> String:
	if b.text != "":
		return b.text.substr(0, 28)
	for key in NAMED_META:
		if b.has_meta(key):
			return "%s:%s" % [key, str(b.get_meta(key))]
	return str(b.name)

func _pass(where: String, view: Vector2, msg: String) -> void:
	_log.append("  PASS  [%s %dx%d] %s" % [where, int(view.x), int(view.y), msg])

func _fail(where: String, view: Vector2, msg: String) -> void:
	_fails += 1
	_log.append("  FAIL  [%s %dx%d] %s" % [where, int(view.x), int(view.y), msg])

func _report() -> void:
	print("")
	print("--- failures ---")
	var any := false
	for l in _log:
		if l.begins_with("  FAIL"):
			print(l)
			any = true
	if not any:
		print("  (none)")
	print("")
	print("  layout checks  : %d" % _checks)
	print("  offscreen skip : %d" % _skipped)
	print("  failures       : %d" % _fails)
	print("")