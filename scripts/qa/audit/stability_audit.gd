extends Node

## Runtime stability + crash audit harness.
##
## Every other harness in the project checks that a screen is CORRECT. This one
## checks that opening it does not KILL the process. Those are different
## questions, and the crash class that matters on Android - a null deref inside
## `_ready`, a freed node touched by a stray signal, an asset that only exists in
## the editor's import cache - never fails a correctness assertion. It just ends
## the app.
##
## Two properties make it trustworthy:
##
## 1. It presses REAL controls. It does not `load(path).instantiate()` a scene in
##    isolation the way `runtime_test.gd` did: a scene that only crashes when the
##    router is mid-transition, or when a previous screen is still alive behind
##    it, passes an isolated instantiate. So it walks
##    SPLASH -> OPENING -> STUDENT INFO -> CONCEPT OF THE DAY -> SELECT LAWS ->
##    CHOICES -> ACTIVITY by finding and emitting the same `pressed` signal a tap
##    would, then verifies the screen that actually appeared.
##
## 2. It is meant to be run ONE CELL PER PROCESS (`--audit-cell=law:activity`).
##    A GDScript error prints and unwinds one call frame; the process survives.
##    Only a driver that spawns a fresh process per cell can tell "this screen
##    raised an error" apart from "this screen took the app down", because the
##    second one never gets to print its result line. `tools/audit_driver.ps1`
##    does that and treats a missing `AUDIT_RESULT` line as a crash.
##
## Modes:
##   --audit-cell=first:sim     one law/activity cell
##   --audit-cell=matrix        all twelve cells in one process (catches
##                              cross-screen contamination a per-cell run misses)
##   --audit-cell=leak          enter/exit each lab ten times, watch node counts
##   --audit-cell=onboarding    splash -> opening -> student info -> concept day
##   --audit-cell=settings      settings opened from a live lab, then Back
##   --audit-cell=progress      select laws -> progress -> badges -> back
##   --audit-cell=quizflow      a whole quiz through to results and wrong answers
##   --audit-cell=androidback   every screen's response to the system Back
##   --audit-clean              wipe savegame.json + settings.json first
##   --audit-locked            test the Second/Third Law WITHOUT force-unlocking,
##                             i.e. the state a real new learner is actually in

const LAWS: Array[String] = ["first", "second", "third"]
## Reference card order, from `ContentDB.CHOICE_ROWS`.
const ACTIVITIES: Array[String] = ["terms", "quiz", "discuss", "sim"]
const ACTIVITY_LABEL := {
	"terms": "Recall Concepts",
	"quiz": "Integrate Knowledge",
	"discuss": "Synthesize Ideas",
	"sim": "Execute Skills",
}
const SESSION_FOR_LAW := {"first": 1, "second": 3, "third": 6}

## Milliseconds allowed for any one navigation before it is called a failure.
##
## A WALL-CLOCK budget, not a frame count. Headless Godot runs the main loop
## uncapped, so 900 frames can elapse in well under a second - and the splash's
## brand beat plus `LoadingGate` are real-time tweens that need seconds. A
## frame-count timeout therefore reports a perfectly good transition as a hang.
## Generous on purpose: this is a crash audit, not a timing test, so a slow
## machine must not be reported as broken.
const NAV_TIMEOUT_MS := 25000
## Frames an activity is exercised for before its result is taken.
const EXERCISE_FRAMES := 240
## Hard ceiling on a whole cell. A watchdog that fires prints a failing result
## rather than letting the process sit there, so a genuine engine-level hang is
## reported as a hang instead of stalling the audit.
const CELL_TIMEOUT_MS := 150000

var _results: Array[String] = []
var _passed: int = 0
var _failed: int = 0
var _locked_mode: bool = false
var _stage: String = "start"

func _ready() -> void:
	if not _arg("--audit-cell=").is_empty():
		# Cap the frame rate so the harness's physics stepping and the app's
		# tweens advance at something like a real device's pace. Headless is
		# otherwise uncapped, which makes every timing-dependent behaviour in the
		# app (splash beats, loading gates, transition tweens) behave differently
		# from the device the crash was reported on.
		Engine.max_fps = 60
		call_deferred("_run")
	else:
		set_process(false)

# ------------------------------------------------------------------ runner

func _arg(prefix: String) -> String:
	for a in OS.get_cmdline_args():
		var s: String = str(a)
		if s.begins_with(prefix):
			return s.substr(prefix.length())
	return ""

func _run() -> void:
	await get_tree().process_frame
	_locked_mode = OS.get_cmdline_args().has("--audit-locked")
	if OS.get_cmdline_args().has("--audit-clean"):
		_clean_state()
	_arm_watchdog()

	var cell: String = _arg("--audit-cell=")
	print("=========== STABILITY AUDIT: cell=%s%s ==========="
		% [cell, " (locked-profile)" if _locked_mode else ""])

	match cell:
		"matrix":
			await _run_matrix()
		"leak":
			await _run_leak()
		"onboarding":
			await _run_onboarding()
		"settings":
			await _run_settings_from_lab()
		"progress":
			await _run_progress()
		"quizflow":
			await _run_quizflow()
		"androidback":
			await _run_android_back()
		_:
			await _run_cell(cell)

	_report()

## Fails the run instead of hanging forever if a navigation or a physics step
## never returns.
##
## Without this a deadlocked `await` produces no output, no exit code and no
## log line, and the audit simply stalls - which reads as "still working" for as
## long as anyone is prepared to wait. An engine-level hang is a stability
## defect and has to be reported as one.
func _arm_watchdog() -> void:
	var t := get_tree().create_timer(CELL_TIMEOUT_MS / 1000.0, false)
	t.timeout.connect(func() -> void:
		_fail("watchdog", "cell exceeded %d ms while at stage '%s'"
			% [CELL_TIMEOUT_MS, _stage])
		_report()
	)

func _clean_state() -> void:
	# `SaveStore` has already read both files by the time this runs, so the
	# in-memory cache has to go too. Wiping the file alone would leave the
	# process behaving as a returning learner.
	for p: String in [SaveStore.SAVE_PATH, SaveStore.SETTINGS_PATH]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	GameState.reset_progress()
	GameState.load_game()

## Seeds the state a cell needs. Without `--audit-locked` the learner is given
## enough points to reach all three laws, because the Second and Third Law are
## otherwise unreachable and this harness has to be able to test them at all.
func _seed(law_id: String) -> void:
	if GameState.has_profile:
		GameState.reset_progress()
	GameState.create_profile("Audit", "A", "9")
	# The app now authenticates at boot: Opening sends START to the student
	# login unless a session exists. This harness simulates a signed-in learner
	# by marking the seeded profile as the logged-in one, exactly as a
	# successful login does, so the walk can proceed to Concept of the Day.
	var pid: String = Profiles.active_profile_id()
	if not pid.is_empty():
		Profiles.mark_logged_in(pid)
	if not _locked_mode:
		GameState.set_unlocked_laws(["first", "second", "third"])
	GameState.set_current_law(law_id)
	GameState.set_current_session(int(SESSION_FOR_LAW.get(law_id, 1)))

# ------------------------------------------------------------- navigation

## Waits until the screen actually on show is `base_path`.
##
## Polls the LIVE node rather than the Router's bookkeeping, because the Router
## sets `_current_path` and its transition flag BEFORE the tween swaps the node
## in. Asserting on the bookkeeping alone would pass while the old screen was
## still up - which is precisely the "wrong screen" failure this audit exists to
## catch.
##
## Bounded by wall clock, because headless runs uncapped and a frame budget would
## expire long before a real-time splash or loading transition had finished.
func _await_screen(base_path: String) -> bool:
	var deadline: int = Time.get_ticks_msec() + NAV_TIMEOUT_MS
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var s: Node = Router.current_screen
		if is_instance_valid(s) and s.scene_file_path == base_path:
			# One more frame so `_ready` and the first layout both land before
			# the cell starts poking at controls.
			await get_tree().process_frame
			await get_tree().process_frame
			return true
	_note("timeout waiting for %s (still showing '%s')"
		% [base_path.get_file(), Router.current_destination().get_file()])
	return false

func _nav(path: String) -> bool:
	Router.goto(path, "fade")
	return await _await_screen(path.split("?")[0])

## Waits for a control to stop being disabled, bounded by `NAV_TIMEOUT_MS`.
func _wait_until_enabled(b: Button) -> bool:
	if b == null or not is_instance_valid(b):
		return false
	var deadline: int = Time.get_ticks_msec() + NAV_TIMEOUT_MS
	while Time.get_ticks_msec() < deadline:
		if not is_instance_valid(b):
			return false
		if not b.disabled and b.is_visible_in_tree():
			return true
		await get_tree().process_frame
	return false

## Presses a button by its `meta` tag. These tags are what the app already sets
## for its own harness, so this presses the same control a tap would rather than
## reaching into private state.
func _press_meta(tag: String, value: String) -> bool:
	var b: Button = _find_meta_button(Router.current_screen, tag, value)
	if b == null:
		return false
	b.emit_signal("pressed")
	return true

func _find_meta_button(root: Node, tag: String, value: String) -> Button:
	if not is_instance_valid(root):
		return null
	if root is Button and root.has_meta(tag) and str(root.get_meta(tag)) == value:
		return root as Button
	for c in root.get_children():
		var hit: Button = _find_meta_button(c, tag, value)
		if hit != null:
			return hit
	return null

func _find_button_by_text(root: Node, text: String) -> Button:
	if not is_instance_valid(root):
		return null
	if root is Button and (root as Button).text == text:
		return root as Button
	for c in root.get_children():
		var hit: Button = _find_button_by_text(c, text)
		if hit != null:
			return hit
	return null

func _buttons(root: Node) -> Array[Button]:
	var out: Array[Button] = []
	if not is_instance_valid(root):
		return out
	if root is Button:
		out.append(root as Button)
	for c in root.get_children():
		out.append_array(_buttons(c))
	return out

## The walk every cell shares: splash -> opening -> student info -> concept day
## -> select laws -> the target law's choices screen.
##
## Each stage is a real press. The one exception is the Concept of the Day,
## which has no button by design and moves on by itself - so its tagged tap
## overlay is pressed, exactly as a learner would to skip ahead.
func _walk_to_choices(law_id: String) -> bool:
	if not await _await_screen("res://scenes/splash/splash.tscn"):
		# The splash may already have handed off before the harness got a frame.
		pass
	var opening: String = "res://scenes/opening/opening.tscn"
	if not await _await_screen(opening):
		_fail("onboarding", "never reached Opening from Splash")
		return false
	var start_btn: Button = _find_button_by_text(Router.current_screen,
		Localization.t("start"))
	if start_btn == null:
		_fail("onboarding", "Opening has no START control")
		return false
	# Wait for START to become pressable, exactly as a learner would.
	#
	# `_await_screen` returns as soon as the screen is swapped in, which is at the
	# START of the incoming transition, so for the first ~1.2 s the button is
	# still inside its entrance animation and `disabled` - `_on_start` refuses
	# those presses on purpose, to swallow a double-tap. Emitting `pressed` at a
	# disabled button therefore did nothing and every walk timed out waiting for
	# a screen it had never actually asked for.
	if not await _wait_until_enabled(start_btn):
		_fail("onboarding", "Opening START never became pressable")
		return false
	start_btn.emit_signal("pressed")

	var info: String = "res://scenes/student_info/student_info.tscn"
	if GameState.has_profile:
		if not await _await_screen("res://scenes/concept_day/concept_day.tscn"):
			_fail("onboarding", "returning learner never reached Concept of the Day")
			return false
	else:
		if not await _await_screen(info):
			_fail("onboarding", "new learner never reached Student Info")
			return false
		var name_edit: LineEdit = _find_line_edit(Router.current_screen, 0)
		var section_edit: LineEdit = _find_line_edit(Router.current_screen, 1)
		var grade_edit: LineEdit = _find_line_edit(Router.current_screen, 2)
		if name_edit == null or section_edit == null or grade_edit == null:
			_fail("onboarding", "Student Info is missing an input")
			return false
		name_edit.text = "Audit"
		section_edit.text = "A"
		grade_edit.text = "9"
		await get_tree().process_frame
		var submit: Button = _find_button_by_text(Router.current_screen,
			Localization.t("submit_profile"))
		if submit == null:
			_fail("onboarding", "Student Info has no submit control")
			return false
		submit.emit_signal("pressed")
		if not await _await_screen("res://scenes/concept_day/concept_day.tscn"):
			_fail("onboarding", "submit never reached Concept of the Day")
			return false

	if not _press_meta("goto", "select_laws"):
		_fail("onboarding", "Concept of the Day has no way onward")
		return false
	if not await _await_screen(Router.SELECT_LAWS_PATH):
		_fail("onboarding", "Concept of the Day never reached Select Laws")
		return false

	if not GameState.is_law_unlocked(law_id) and _locked_mode:
		_note("%s: %s is LOCKED for a fresh profile - correctly refused"
			% [law_id, str(ACTIVITY_LABEL.get("x", "activity"))])
		return false
	if not _press_meta("law_id", law_id):
		_fail("law_select", "Select Laws has no card for '%s'" % law_id)
		return false
	# A law card opens SESSION SELECT, not Choices: a law is two or three levels,
	# so the walk crosses one more screen than it used to.
	if not await _await_screen(Router.SESSION_SELECT_PATH):
		_fail("law_select", "Select Laws did not open Session Select for '%s'"
			% law_id)
		return false
	var owned: Array = ContentDB.sessions_for_law(law_id)
	if owned.is_empty():
		return false
	var first_level: Button = null
	for b in _buttons(Router.current_screen):
		if b.has_meta("session") and int(b.get_meta("session", -1)) == int(owned[0]):
			first_level = b
			break
	if first_level == null:
		_fail("law_select", "Session Select has no card for session %d"
			% int(owned[0]))
		return false
	# The first level of a law is available whenever the law is, so the walk may
	# only proceed when that is true. A locked first card means the profile has
	# not earned the law yet, which `_locked_mode` already accounts for.
	if first_level.disabled:
		_note("%s: first session card is disabled" % law_id)
		return false
	first_level.emit_signal("pressed")
	return await _await_screen(Router.CHOICES_PATH)

func _find_line_edit(root: Node, index: int) -> LineEdit:
	var found: Array[LineEdit] = []
	_collect_line_edits(root, found)
	return found[index] if index < found.size() else null

func _collect_line_edits(root: Node, out: Array[LineEdit]) -> void:
	if not is_instance_valid(root):
		return
	if root is LineEdit:
		out.append(root as LineEdit)
	for c in root.get_children():
		_collect_line_edits(c, out)

# ------------------------------------------------------------------ cells

func _run_matrix() -> void:
	for law in LAWS:
		for act in ACTIVITIES:
			await _run_cell("%s:%s" % [law, act])

func _run_cell(cell: String) -> void:
	var parts: PackedStringArray = cell.split(":")
	var law_id: String = parts[0] if parts.size() > 0 else "first"
	var activity: String = parts[1] if parts.size() > 1 else "sim"
	var label: String = "%s / %s" % [law_id, str(ACTIVITY_LABEL.get(activity, activity))]
	_stage = "enter:" + cell
	print("\n--- CELL %s ---" % label)

	_seed(law_id)

	# The routing decision the card makes, captured BEFORE the press so a wrong
	# or empty destination is attributable to `ContentDB`, not to the press.
	var session_no: int = int(SESSION_FOR_LAW.get(law_id, 1))
	var dest: String = ContentDB.activity_scene(law_id, activity, session_no)
	if dest.is_empty():
		_fail(label, "ContentDB.activity_scene returned an EMPTY path "
			+ "(law=%s activity=%s)" % [law_id, activity])
		return

	if not await _walk_to_choices(law_id):
		if not _locked_mode:
			_fail(label, "could not reach the Choices screen")
		return
	if Router.current_destination() != Router.CHOICES_PATH:
		_fail(label, "Choices screen reports the wrong destination: %s"
			% Router.current_destination())
		return

	# The state the activity is about to inherit.
	if GameState.current_law != law_id:
		_fail(label, "GameState.current_law is '%s', expected '%s'"
			% [GameState.current_law, law_id])
		return

	if not _press_meta("category", activity):
		_fail(label, "Choices has no '%s' card" % activity)
		return
	if not await _await_screen(dest.split("?")[0]):
		_fail(label, "did not land on %s (Router says '%s')"
			% [dest.split("?")[0], Router.current_destination()])
		return

	var landed: Node = Router.current_screen
	if not is_instance_valid(landed):
		_fail(label, "landed on a freed node")
		return
	# A scene whose script failed to compile still loads and still instantiates,
	# so "we got a node" is not "we got a working screen".
	if landed.get_script() == null:
		_fail(label, "landed on a node with NO script attached - parse error?")
		return
	if Router.nav_params.get("law", "") != law_id:
		_fail(label, "nav_params.law is '%s', expected '%s'"
			% [Router.nav_params.get("law", ""), law_id])
		return

	# A cell reports at most one verdict. `_exercise*` records its own failure
	# when it finds one, so the failure count is compared before and after rather
	# than checked afterwards - otherwise a broken activity would be logged as
	# both FAIL and PASS by the exit assertions that follow.
	var before_failures: int = _failed
	await _exercise(label, activity, landed)
	if _failed > before_failures:
		return

	_stage = "leave:" + label
	# Leaving must be the real Back path - the same `Router.go_back()` the
	# on-screen back arrow calls - and must land on THIS law's Choices rather
	# than a stale one. A lab does not leave by itself; it leaves by Back, which
	# is exactly the assertion worth making.
	_note("pre-Back: dest=%s back_dest=%s nav=%s last=%s pending=%s trans=%s"
		% [Router.current_destination(), Router.back_destination(),
			str(Router.nav_params), str(Router.get("_last_request")),
			str(Router.get("_pending_path")), str(Router.get("_is_transitioning"))])
	var went_back: bool = await Router.go_back("slide")
	_note("post-Back: dest=%s nav=%s last=%s pending=%s trans=%s"
		% [Router.current_destination(), str(Router.nav_params),
			str(Router.get("_last_request")), str(Router.get("_pending_path")),
			str(Router.get("_is_transitioning"))])
	if not went_back:
		_fail(label, "Back reported no destination from %s"
			% dest.split("?")[0])
		return
	if not await _await_screen(Router.CHOICES_PATH):
		_fail(label, "Back from the activity did not return to Choices (Router says '%s')"
			% Router.current_destination())
		return
	var back_law: String = Router.nav_params.get("law", "")
	if back_law != law_id:
		_note("after Back: nav_params=%s dest=%s game_law=%s"
			% [str(Router.nav_params), Router.current_destination(),
				GameState.current_law])
		_fail(label, "Back returned to Choices for '%s', expected '%s'"
			% [back_law, law_id])
		return
	var back_session: String = str(Router.nav_params.get("session", ""))
	if back_session != str(session_no):
		_fail(label, "Back returned to session '%s', expected '%d'"
			% [back_session, session_no])
		return

	_pass(label)

## Pokes the activity the way a learner would, and watches for anything the
## engine complains about while it does.
func _exercise(label: String, activity: String, screen: Node) -> void:
	_stage = "exercise:" + activity
	match activity:
		"terms": await _exercise_terms(label, screen)
		"quiz": await _exercise_quiz(label, screen)
		"discuss": await _exercise_discussion(label, screen)
		"sim": await _exercise_sim(label, screen)
	for i in 8:
		await get_tree().process_frame
	if not is_instance_valid(screen):
		# A quiz that RAN OUT is supposed to free itself - it navigates to Results,
		# and the old node goes with it. That is the activity working, not the
		# activity crashing, so the check asks where the learner ended up rather
		# than whether the old node survived.
		#
		# This was masked for a long time: the exercise loop gave up after 9 of 10
		# answers, so the quiz never reached Results, never freed itself, and this
		# check passed - on a quiz that had not actually finished.
		if activity == "quiz" and Router.current_destination().begins_with(
				"res://scenes/quiz_results/"):
			return
		_fail(label, "the activity freed itself during the exercise")
		return
	if not screen.is_inside_tree():
		_fail(label, "the activity left the tree during the exercise")
		return

func _exercise_terms(label: String, screen: Node) -> void:
	var before: int = _visible_term_count(screen)
	if before <= 0:
		_fail(label, "Definitions rendered no term")
		return
	# Next / Previous through the whole list, both bounds included: the paging
	# handler is exactly where an off-by-one reads past the end of the array,
	# and it WRAPS at both ends here, so the last->first edge is live too.
	var forward: int = 0
	for i in 40:
		if not _press_text(screen, Localization.t("next_term")):
			break
		for f in 3:
			await get_tree().process_frame
		forward += 1
		if not is_instance_valid(screen):
			_fail(label, "Definitions freed itself on Next")
			return
	if forward == 0:
		_fail(label, "Definitions has a working Next control")
		return
	var backward: int = 0
	for i in 40:
		if not _press_text(screen, Localization.t("prev_term")):
			break
		for f in 3:
			await get_tree().process_frame
		backward += 1
		if not is_instance_valid(screen):
			_fail(label, "Definitions freed itself on Previous")
			return
	if backward == 0:
		_fail(label, "Definitions has a working Previous control")
		return
	if _visible_term_count(screen) <= 0:
		_fail(label, "Definitions rendered no term after paging to the end and back")
		return
	# Language. The app's contract is that the new language takes effect on the
	# NEXT screen build, not in place: Settings' DONE re-instantiates the
	# destination, and no screen in the project listens to
	# `Localization.language_changed`. So the honest test is to change the
	# language and read the screen again - not to demand a live repaint, which
	# this architecture deliberately does not do.
	var en_label: String = _first_nonempty_label(screen)
	Localization.set_language(Localization.LANG_TL)
	await get_tree().process_frame
	if not _press_text(screen, Localization.t("next_term")):
		_fail(label, "Definitions did not respond to Next after a language change")
		return
	var tl_label: String = _first_nonempty_label(screen)
	if tl_label.is_empty():
		_fail(label, "Definitions rendered nothing in Tagalog")
		return
	# Tagalog content really is Tagalog: the term pool carries both languages, so
	# an unchanged label means the screen ignored the setting.
	if ContentDB.terms_for_session(int(SESSION_FOR_LAW.get(_law_of(label), 1))).size() > 0 \
			and tl_label == en_label and not _labels_are_all_empty(screen):
		# One `%` applied to the whole message. Chaining a second `%` onto the
		# already-substituted result left a literal with no placeholder in it,
		# which is a parse error rather than a runtime one.
		_note("%s: Tagalog label is byte-identical to the English one "
			% label + "(check by hand - may be a shared header)")
	Localization.set_language(Localization.LANG_EN)
	await get_tree().process_frame
	# Pronunciation must be a no-op, never a crash, whether or not the platform
	# has a voice - which is the normal state on Android.
	AudioManager.speak("inertia", "en", screen)
	AudioManager.speak("inertia", "fil", screen)
	AudioManager.stop_speaking()

## "first" / "second" / "third" parsed back out of a cell label.
func _law_of(label: String) -> String:
	var head: String = label.split(" ")[0]
	return head if LAWS.has(head) else "first"

func _labels_are_all_empty(screen: Node) -> bool:
	for l in _labels(screen):
		if not l.text.strip_edges().is_empty():
			return false
	return true

func _first_nonempty_label(screen: Node) -> String:
	for l in _labels(screen):
		if not l.text.strip_edges().is_empty():
			return l.text
	return ""

func _visible_term_count(screen: Node) -> int:
	var n: int = 0
	for l in _labels(screen):
		if l.text.strip_edges().is_empty():
			continue
		n += 1
	return n

func _labels(root: Node) -> Array[Label]:
	var out: Array[Label] = []
	if not is_instance_valid(root):
		return out
	if root is Label:
		out.append(root as Label)
	for c in root.get_children():
		out.append_array(_labels(c))
	return out

func _press_text(screen: Node, text: String) -> bool:
	var b: Button = _find_button_by_text(screen, text)
	if b == null:
		return false
	b.emit_signal("pressed")
	return true

func _exercise_quiz(label: String, screen: Node) -> void:
	# Answer every question, so the whole quiz -> results -> wrong answers path
	# runs rather than only the first tile.
	#
	# The quiz answers BACK now: it locks every tile while the verdict is on show
	# and moves on by itself a beat later, with no NEXT button to press. So "no
	# tappable tile" is no longer "the quiz is finished" - it is the normal state
	# BETWEEN two questions, and the loop waits it out instead of giving up.
	var answered: int = 0
	var stalled_until := 0
	# Bounded by WALL CLOCK, not by iteration count. Each question costs roughly
	# seven iterations - one to press, then several spent waiting out the
	# FEEDBACK_SECONDS auto-advance while the tiles are locked - so an
	# iteration budget has to be guessed from the question count. A 60-iteration
	# cap placed 9 of 10 answers and then gave up, and the cell reported the quiz
	# "never produced results" for a quiz that was working perfectly. The clock
	# also matches the bound `AudioManager.wait_for_music` and the fade waits use,
	# for the same reason: a frame budget expires early under headless.
	var quiz_deadline: int = Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < quiz_deadline:
		if Router.current_destination().begins_with(
				"res://scenes/quiz_results/"):
			break
		var tiles: Array[Button] = []
		for b in _answer_tiles(screen):
			if b.is_visible_in_tree() and not b.disabled:
				tiles.append(b)
		if tiles.is_empty():
			var cont: Button = _find_button_by_text(screen, Localization.t("continue"))
			if cont != null and not cont.disabled:
				cont.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
				continue
			# Bounded, so a genuinely stuck quiz still ends the cell rather than
			# spinning forever on a screen that will never offer a tile again.
			if stalled_until == 0:
				stalled_until = Time.get_ticks_msec() + 8000
			elif Time.get_ticks_msec() > stalled_until:
				break
			await get_tree().create_timer(0.25).timeout
			if not is_instance_valid(screen):
				_fail(label, "quiz freed itself while waiting to advance")
				return
			continue
		stalled_until = 0
		tiles[0].emit_signal("pressed")
		answered += 1
		for f in 6:
			await get_tree().process_frame
		if not is_instance_valid(screen):
			_fail(label, "quiz freed itself while answering")
			return
		if Router.current_destination().begins_with(
				"res://scenes/quiz_results/"):
			break
	if answered == 0:
		_fail(label, "quiz offered no answerable control")
		return
	if Router.current_destination().begins_with("res://scenes/quiz_results/"):
		await _await_screen("res://scenes/quiz_results/quiz_results.tscn")
	if not Router.current_destination().begins_with("res://scenes/quiz_results/"):
		_note("%s: quiz did not reach results within the harness budget "
			% label + "(%d answers placed)" % answered)

## The four answer tiles, and only those: the HUD's own pause control is also a
## Button and is enabled even while every tile is locked, so a walk of "every
## enabled button" presses PAUSE instead of answering.
func _answer_tiles(root: Node) -> Array[Button]:
	var out: Array[Button] = []
	if not is_instance_valid(root):
		return out
	if root is Button:
		var b := root as Button
		if b.text.begins_with("A)") or b.text.begins_with("B)") \
				or b.text.begins_with("C)") or b.text.begins_with("D)"):
			out.append(b)
	for c in root.get_children():
		out.append_array(_answer_tiles(c))
	return out

func _exercise_discussion(label: String, screen: Node) -> void:
	if screen.has_method("goto_page"):
		for page in 6:
			screen.call("goto_page", page)
			for f in 6:
				await get_tree().process_frame
			if not is_instance_valid(screen):
				_fail(label, "Discussion freed itself on page %d" % page)
				return
		if screen.has_method("current_page"):
			_note("%s: discussion paged to %s" % [label,
				str(screen.call("current_page"))])

func _exercise_sim(label: String, screen: Node) -> void:
	# A lab is the screen most likely to take the app down, so it gets the
	# widest sweep: start, actuate, pause, resume, reset, and leave - with the
	# physics loop actually stepping in between, so `_physics_process`,
	# `_update_hud` and the drawer push all really run.
	if screen.has_method("_on_play"):
		screen.call("_on_play")
	for f in 10:
		await get_tree().physics_frame
	for m in ["_push_right", "_push_forward", "_apply_launch", "_add_pair"]:
		if screen.has_method(m):
			screen.call(m)
	for f in 6:
		await get_tree().physics_frame
	if screen.has_method("start_lab"):
		screen.call("start_lab")
	await _physics(180)
	if not is_instance_valid(screen):
		_fail(label, "the lab freed itself mid-run")
		return
	if not _assert_bodies_finite(label, screen):
		return

	# The same check again after a reset, which is where a divergent force shows
	# up a second time if the run is repeated.
	if screen.has_method("pause_lab"):
		screen.call("pause_lab")
		var frozen: Vector2 = _probe(screen)
		await _physics(30)
		var after: Vector2 = _probe(screen)
		if frozen.is_finite() and after.is_finite() and frozen.distance_to(after) > 0.0001:
			_fail(label, "PAUSE did not stop the lab: probe moved %s -> %s"
				% [frozen, after])
			return
		screen.call("start_lab")
	await _physics(60)

	if screen.has_method("_on_reset"):
		screen.call("_on_reset")
	await _physics(20)
	if not is_instance_valid(screen):
		_fail(label, "the lab freed itself on RESET")
		return
	if screen.has_method("start_lab"):
		screen.call("start_lab")
	await _physics(120)
	if not _assert_bodies_finite(label, screen):
		return

	# The pause overlay has to open and close over a live lab.
	if screen.has_method("open_pause_menu"):
		screen.call("open_pause_menu")
		await _physics(10)
		var menu: Node = screen.get("_pause_menu")
		if is_instance_valid(menu) and menu.has_method("close"):
			menu.call("close")
		await _physics(10)

func _probe(screen: Node) -> Vector2:
	if screen.has_method("_activity_probe"):
		return screen.call("_activity_probe")
	return Vector2(NAN, NAN)

## Fails if any physics body has been handed a non-finite transform.
##
## This is the invariant that catches an UNSTABLE FORCE rather than an unstable
## draw call. A body whose velocity diverges reaches Inf and then NaN within a
## few dozen ticks, and from there the NaN flows into the solver's broadphase
## AABBs and into every `draw_*` call - which is how "the drawer printed 6,000
## `Vector2 cannot be normalized, the elements must be finite` warnings" turns
## out to be a physics bug several layers upstream of the warning.
##
## It is asserted rather than inferred because the symptom and the cause are far
## apart: the drawer reports a drawing complaint, and nothing anywhere reports
## that a force was integrated past the point of no return.
func _assert_bodies_finite(label: String, screen: Node) -> bool:
	var bad: PackedStringArray = PackedStringArray()
	for n in get_tree().get_nodes_in_group("sim_physics_body"):
		if not is_instance_valid(n):
			continue
		var where: String = "%s (%s)" % [n.name, n.get_class()]
		if n is RigidBody2D:
			var rb := n as RigidBody2D
			if not _finite_vec(rb.position):
				bad.append("%s position=%s" % [where, rb.position])
			if not _finite_vec(rb.linear_velocity):
				bad.append("%s linear_velocity=%s" % [where, rb.linear_velocity])
			if not is_finite(rb.angular_velocity):
				bad.append("%s angular_velocity=%s" % [where, rb.angular_velocity])
			if not is_finite(rb.rotation):
				bad.append("%s rotation=%s" % [where, rb.rotation])
		elif n is Node2D:
			var n2 := n as Node2D
			if not _finite_vec(n2.position):
				bad.append("%s position=%s" % [where, n2.position])
	if bad.is_empty():
		return true
	_fail(label, "NON-FINITE PHYSICS STATE (this is a runaway force, and it "
		+ "reaches the solver and the renderer): " + "; ".join(bad))
	return false

func _finite_vec(v: Vector2) -> bool:
	return is_finite(v.x) and is_finite(v.y)

func _physics(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame

# ------------------------------------------------------------- extra modes

func _run_onboarding() -> void:
	_seed("first")
	if not await _await_screen("res://scenes/opening/opening.tscn"):
		_fail("onboarding", "Splash never handed off to Opening")
		return
	var b: Button = _find_button_by_text(Router.current_screen, Localization.t("start"))
	if b == null:
		_fail("onboarding", "Opening has no START")
		return
	b.emit_signal("pressed")
	if not await _await_screen("res://scenes/student_info/student_info.tscn"):
		_fail("onboarding", "START never reached Student Info")
		return
	var ne: LineEdit = _find_line_edit(Router.current_screen, 0)
	var se: LineEdit = _find_line_edit(Router.current_screen, 1)
	var ge: LineEdit = _find_line_edit(Router.current_screen, 2)
	ne.text = "Audit"
	se.text = "A"
	ge.text = "9"
	await get_tree().process_frame
	var sub: Button = _find_button_by_text(Router.current_screen,
		Localization.t("submit_profile"))
	sub.emit_signal("pressed")
	if not await _await_screen("res://scenes/concept_day/concept_day.tscn"):
		_fail("onboarding", "submit never reached Concept of the Day")
		return
	if not _press_meta("goto", "select_laws"):
		_fail("onboarding", "Concept of the Day has no tap-anywhere control")
		return
	if not await _await_screen(Router.SELECT_LAWS_PATH):
		_fail("onboarding", "Concept of the Day never reached Select Laws")
		return
	_pass("onboarding: splash -> opening -> student info -> concept day -> laws")

func _run_progress() -> void:
	_seed("first")
	if not await _walk_to_choices("first"):
		_fail("progress", "could not reach Choices")
		return
	if not await _nav(Router.SESSION_SELECT_PATH):
		_fail("progress", "no way from Choices back to Session Select")
		return
	if not await _nav(Router.SELECT_LAWS_PATH):
		_fail("progress", "no way from Session Select back to Select Laws")
		return
	var gear_ok: bool = _press_any_button(Router.current_screen, "settings")
	_note("progress: settings gear reachable from Select Laws = %s" % gear_ok)
	if gear_ok:
		await _nav("res://scenes/settings/settings.tscn")
	if not await _nav(Router.PROGRESS_PATH):
		_fail("progress", "Progress screen did not open")
		return
	if not await _nav("res://scenes/badges/badges.tscn"):
		_fail("progress", "Badges screen did not open")
		return
	Router.go_back("slide")
	if not await _await_screen(Router.PROGRESS_PATH):
		_fail("progress", "Back from Badges did not reach Progress")
		return
	_pass("progress: select laws -> progress -> badges -> back")

func _press_any_button(screen: Node, needle: String) -> bool:
	for b in _buttons(screen):
		if needle in b.tooltip_text.to_lower() or needle in b.text.to_lower():
			b.emit_signal("pressed")
			return true
	return false

func _run_settings_from_lab() -> void:
	# Settings opened from inside a running lab must return to the RUNNING lab,
	# not drop the learner somewhere they never navigated to. This is the
	# `PAUSE_MENU_OWNERS` + `_settings_return_path` contract, and it is the
	# navigation path most likely to leave a freed lab behind.
	_seed("first")
	if not await _walk_to_choices("first"):
		_fail("settings", "could not reach Choices")
		return
	if not _press_meta("category", "sim"):
		_fail("settings", "no simulation card")
		return
	if not await _await_screen("res://scenes/sim_first/sim_first.tscn"):
		_fail("settings", "never reached the lab")
		return
	var lab: Node = Router.current_screen
	if lab.has_method("start_lab"):
		lab.call("start_lab")
	await _physics(30)
	if lab.has_method("open_pause_menu"):
		lab.call("open_pause_menu")
	await _physics(6)
	var menu: Node = lab.get("_pause_menu")
	if not is_instance_valid(menu):
		_fail("settings", "the lab has no pause menu")
		return
	if not _press_node_named(menu, "Settings"):
		_fail("settings", "the lab's pause menu has no Settings action")
		return
	if not await _await_screen("res://scenes/settings/settings.tscn"):
		_fail("settings", "Settings never opened from the lab")
		return
	var done: Button = _find_button_by_text(Router.current_screen,
		Localization.t("done"))
	if done == null:
		done = _find_button_by_text(Router.current_screen, Localization.t("back"))
	if done != null:
		done.emit_signal("pressed")
	if not await _await_screen("res://scenes/sim_first/sim_first.tscn"):
		_fail("settings", "Settings Back did not return to the lab")
		return
	if not is_instance_valid(lab):
		_fail("settings", "the old lab node was freed and the screen reused")
		return
	if lab.has_method("open_pause_menu"):
		lab.call("open_pause_menu")
		await _physics(4)
		var m2: Node = lab.get("_pause_menu")
		if is_instance_valid(m2) and m2.has_method("close"):
			m2.call("close")
	_pass("settings: opened from a live lab and returned to that lab")

## Presses a named descendant - the pause menu names its four actions, so this
## is the real control rather than a guess at child order.
func _press_node_named(root: Node, want: String) -> bool:
	if not is_instance_valid(root):
		return false
	if root.name == want and root is Button:
		(root as Button).emit_signal("pressed")
		return true
	for c in root.get_children():
		if _press_node_named(c, want):
			return true
	return false

func _run_quizflow() -> void:
	_seed("first")
	if not await _walk_to_choices("first"):
		_fail("quizflow", "could not reach Choices")
		return
	if not _press_meta("category", "quiz"):
		_fail("quizflow", "no quiz card")
		return
	if not await _await_screen("res://scenes/quiz/quiz.tscn"):
		_fail("quizflow", "never reached the quiz")
		return
	var screen: Node = Router.current_screen
	# Answer the whole quiz through `_exercise_quiz` rather than through a second,
	# weaker copy of the loop.
	#
	# This cell used to carry its own inline loop, which broke out of the moment no
	# enabled tile was visible. But a locked tile set is the NORMAL state between
	# two questions now - the quiz answers back, holding the verdict for
	# FEEDBACK_SECONDS before moving on itself - so that loop pressed one answer,
	# saw the tiles lock, exited, and then sat waiting 25 s for Results that could
	# never arrive. `_exercise_quiz` waits the stall out (bounded at 8 s) and is
	# the version that actually survives the auto-advance.
	await _exercise_quiz("quizflow", screen)
	if _failed > 0:
		return
	if not await _await_screen("res://scenes/quiz_results/quiz_results.tscn"):
		_fail("quizflow", "the quiz never produced results")
		return
	if not _press_text(Router.current_screen, Localization.t("review_answers")):
		_note("quizflow: results has no review control (may be zero wrong answers)")
	else:
		if not await _await_screen("res://scenes/wrong_answers/wrong_answers.tscn"):
			_fail("quizflow", "review never reached Wrong Answers")
			return
		Router.go_back("slide")
		if not await _await_screen("res://scenes/quiz_results/quiz_results.tscn"):
			_fail("quizflow", "Back from Wrong Answers did not reach results")
			return
	_pass("quizflow: quiz -> results -> review -> back")

func _run_android_back() -> void:
	# The system Back is the one input a learner can send at any moment,
	# including mid-transition. Each screen has to answer it without consulting a
	# node that has already been freed.
	_seed("first")
	var targets: Array[String] = [
		"res://scenes/settings/settings.tscn",
		"res://scenes/progress/progress.tscn",
		"res://scenes/definitions/definitions.tscn",
		"res://scenes/quiz/quiz.tscn",
		"res://scenes/discussion/discussion.tscn",
		"res://scenes/sim_first/sim_first.tscn",
		"res://scenes/sim_second/sim_second.tscn",
		"res://scenes/sim_third/sim_third.tscn",
	]
	for t in targets:
		Router.reset_history()
		GameState.set_current_law("first")
		GameState.set_current_session(1)
		Router.nav_params = {"law": "first", "session": "1"}
		if not await _nav(t):
			_fail("android_back", "could not open %s" % t)
			continue
		Router.handle_back()
		for f in 40:
			await get_tree().process_frame
		if not is_instance_valid(Router.current_screen):
			_fail("android_back", "Back from %s left no valid screen" % t)
			continue
		_note("android_back: %s -> %s" % [t.get_file(),
			Router.current_destination().get_file()])
		# A second Back from a root must offer the exit dialog, not quit.
		Router.handle_back()
		for f in 20:
			await get_tree().process_frame
		await _dismiss_popups()
	_pass("android_back: every screen survives the system Back")

func _dismiss_popups() -> void:
	for i in 4:
		var kids: Array[Node] = Router.get("_popup_layer").get_children()
		if kids.is_empty():
			return
		for k in kids:
			if is_instance_valid(k):
				k.queue_free()
		await get_tree().process_frame

func _run_leak() -> void:
	# Enter and leave each lab repeatedly. A screen that leaks keeps its physics
	# bodies, tweens and signal connections alive, so the node count climbing
	# across cycles is the measurement.
	_seed("first")
	if not await _walk_to_choices("first"):
		_fail("leak", "could not reach Choices")
		return
	var scenes: Array[String] = [
		"res://scenes/sim_first/sim_first.tscn",
		"res://scenes/sim_second/sim_second.tscn",
		"res://scenes/sim_third/sim_third.tscn",
	]
	for s in scenes:
		var base_nodes: int = 0
		for cycle in 10:
			GameState.set_current_law("first")
			Router.nav_params = {"law": "first", "session": "1"}
			Router.goto("%s?law=first&session=1" % s, "fade")
			if not await _await_screen(s):
				_fail("leak", "cycle %d of %s never opened" % [cycle + 1, s])
				break
			var lab: Node = Router.current_screen
			if lab.has_method("start_lab"):
				lab.call("start_lab")
			await _physics(40)
			if lab.has_method("_on_reset"):
				lab.call("_on_reset")
			await _physics(10)
			Router.goto("%s?law=first&session=1" % Router.CHOICES_PATH, "fade")
			if not await _await_screen(Router.CHOICES_PATH):
				_fail("leak", "cycle %d of %s could not leave" % [cycle + 1, s])
				break
			# Let the freed scene's queued work and any stray tween drain.
			await get_tree().process_frame
			await get_tree().process_frame
			if cycle == 0:
				base_nodes = _node_count()
			elif cycle == 4:
				var mid: int = _node_count()
				if mid > base_nodes + 400:
					_fail("leak", "%s grew from %d to %d nodes by cycle 5"
						% [s.get_file(), base_nodes, mid])
		var end_nodes: int = _node_count()
		print("    %s: %d nodes after 10 enter/exit cycles" % [s.get_file(), end_nodes])
		if end_nodes > base_nodes + 400:
			_fail("leak", "%s leaked: %d -> %d nodes over 10 cycles"
				% [s.get_file(), base_nodes, end_nodes])
		if is_instance_valid(Router.current_screen):
			Router.current_screen.free()
			await get_tree().process_frame
	_pass("leak: 10 enter/exit cycles of all three labs")

func _node_count() -> int:
	return get_tree().get_node_count()

# ------------------------------------------------------------------ report

func _pass(label: String) -> void:
	_passed += 1
	_results.append("PASS  " + label)
	print("PASS  " + label)

func _fail(label: String, why: String) -> void:
	_failed += 1
	_results.append("FAIL  %s :: %s" % [label, why])
	print("FAIL  %s :: %s" % [label, why])
	push_error("AUDIT FAILURE [%s] %s" % [label, why])

func _note(text: String) -> void:
	_results.append("NOTE  " + text)
	print("NOTE  " + text)

func _report() -> void:
	print("\n==================================================")
	print("STABILITY AUDIT SUMMARY   passed=%d failed=%d" % [_passed, _failed])
	print("==================================================")
	for r in _results:
		print("  " + r)
	# The single line the out-of-process driver keys on. Its absence means the
	# process died, which is the crash this whole harness exists to catch.
	print("AUDIT_RESULT passed=%d failed=%d" % [_passed, _failed])
	await get_tree().process_frame
	get_tree().quit(0 if _failed == 0 else 1)
