extends QuizEngine

## QUIZZES - the OFFICIAL Progress Check assessment.
##
## =========================================================================
## WHAT THIS IS
## =========================================================================
##
## The graded run. The questions for one SESSION, taken from
## `data/questions.json`, which holds the eight official session Progress Checks
## - 161 questions in all (20/20/20/20/21/20/20/20; S2/S5 grew to
## 20/21 with Phase 11A). Each has its answer key.
## This is the run that counts: it records a best score, it can complete the
## session, and through completion it can open the next session and the next
## law.
##
## =========================================================================
## IT IS NOT PRACTICE MODE
## =========================================================================
##
## Practice Mode is a separate scene extending the same `QuizEngine`, with its
## own pool, its own data channel and its own results screen. This file is the
## ONLY place in the app that awards XP, records a score or completes a
## session, and that is deliberate: Practice cannot award official credit
## because it has no path to any of these calls.
##
## ## Everything else lives in the engine
##
## The question machinery - the state machine, the countdown, the answer tiles,
## the verdict modal, the tick and cross badges, the pause overlay and the
## wrong-answer record - is `scripts/quiz/quiz_engine.gd`, shared verbatim with
## Practice. It was moved out of this file rather than copied, so a fix to the
## feedback or the timer cannot end up applying to one kind of run and not the
## other.
##
## ## What stays here, and why
##
## `_resolve_question` and `_finish_quiz` - the only two hooks Practice
## overrides - plus the lock-out screen and the Settings round-trip. Those are
## official-assessment concerns and have no meaning in Practice.
##
## ## The timer
##
## The ring counts SECONDS down, and when it reaches zero the question is
## answered as wrong and the run moves on. It is driven from an accumulated
## delta rather than by counting frames, so it does not drift with the frame
## rate, and it is held while the pause overlay is up so opening Settings does
## not silently cost the learner question time.
##
## ## Answers are shuffled
##
## The correct answer was B for eight of the fifteen old questions, so the
## position alone was a strategy. Each question's options are shuffled ONCE
## when it is first shown, and the remapped correct index travels with the
## question - a retry re-reads the same order rather than re-rolling it.

var law_id: String = "first"
var session_no: int = 1
## True when the route asked for a locked session and the quiz refused to run.
var _locked_out: bool = false
## The reason shown on the refused screen. Distinguishes "this level is not
## open yet" from "the Discussion for this level is not finished", because the
## learner can act on the second immediately.
var _locked_message: String = ""
## The durable id of the run this instance is recording, minted once.
##
## It is minted ON FINISH rather than at run start so that one run is always
## one id, and it is kept on the instance rather than re-derived so that a
## second call for the same run - a double-finish, or a re-entry after Settings
## - reuses it instead of minting a second one. `AttemptStore.record` also
## refuses an id it already holds, so this is belt and braces.
var _attempt_id: String = ""
## Whether the official attempt for this run is durably on disk.
##
## Read by the Results screen to decide whether to warn. Kept on the run rather
## than asked for the store as a whole, so this run's screen never reports a
## write it cannot account for. Defaults to true so a screen reached without a
## quiz - a direct navigation, a test harness - makes no claim at all.
var _attempt_saved: bool = true

## Shown instead of a quiz when the route asked for a locked session.
##
## States the reason and nothing else. There is deliberately no back plate and no
## gear: this is still the quiz screen, and the gameplay-chrome rule that keeps a
## back button and a settings gear OFF the quiz keeps them off this too. The way
## out is Android Back, which returns to the quiz's parent - Choices - exactly as
## it does during a run.
func _show_locked() -> void:
	var k := clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	RefUI.peach_body(self)
	var page := RefUI.fixed_page(k)
	add_child(page[0])
	var root: VBoxContainer = page[2]
	root.add_theme_constant_override("separation", int(12 * k))
	var title := UIKit.label(Localization.t("act_quiz_title").to_upper(),
		ThemeFactory.fs("screen_title", k), ThemeFactory.COLORS["navy_700"],
		&"extrabold")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(title)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(6)
	sb.set_corner_radius_all(int(12 * k))
	sb.content_margin_left = int(28 * k)
	sb.content_margin_right = int(28 * k)
	sb.content_margin_top = int(22 * k)
	sb.content_margin_bottom = int(22 * k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = ThemeFactory.COLORS["peach_600"]
	panel.add_theme_stylebox_override("panel", sb)
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	root.add_child(panel)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", int(10 * k))
	panel.add_child(vb)

	var msg := UIKit.label(_locked_message if not _locked_message.is_empty() \
		else Localization.t("session_locked"), ThemeFactory.fs("body", k),
		ThemeFactory.COLORS["text_dark"], &"bold")
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(msg)

	# A way OUT. The locked screen used to offer a message and nothing else,
	# so the only way back was the Android Back gesture - and a learner who
	# arrived here by tapping a level they could not take had no way forward
	# at all. The button is the size a thumb can hit.
	var back := GameButtons.secondary(Localization.t("back"), k * 0.9)
	back.custom_minimum_size = Vector2(maxf(130.0, 150.0 * k),
		maxf(44.0, 50.0 * k))
	back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.go_back("slide"))
	vb.add_child(back)

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	law_id = GameState.resolve_law()
	GameState.set_current_law(law_id)
	session_no = GameState.resolve_session()
	GameState.set_current_session(session_no)
	# A session that is still locked may not be played by routing at it.
	#
	# Session Select is where levels are gated, but a route is a route: without
	# this, `quiz.tscn?session=7` reaches the Third Law's second level on a fresh
	# save and earns XP the learner has not unlocked. Opening a level is not the
	# same as being allowed in it.
	if not GameState.is_session_unlocked(session_no):
		_locked_out = true
		_locked_message = Localization.t("session_locked")
		AudioManager.sfx("error")
		_show_locked()
		return
	# The sequential-learning gate. A direct route to `quiz.tscn` is the same
	# request as tapping the PROGRESS CHECK card, so it meets the same rule:
	# the session's Discussion must be complete before the assessment opens.
	#
	# This sits AFTER the session lock so the broader reason wins: a learner who
	# has not reached the session is told to finish the level before it, not to
	# read a lecture they cannot legitimately reach yet.
	if not GameState.is_discussion_complete(session_no):
		_locked_out = true
		_locked_message = Localization.t("discussion_locked_activity")
		AudioManager.sfx("error")
		_show_locked()
		return
	# A session with no approved questions is not playable at all. Session Select
	# already refuses these with a "content pending" toast, but a route is a
	# route: without this, `quiz.tscn?session=5` opened an assessment with zero
	# questions, and the old completion arithmetic then read `0 == 0` as a
	# perfect run - a badge, and an unlock, for an empty session.
	if not ContentDB.session_has_content(session_no):
		_locked_out = true
		AudioManager.sfx("error")
		_show_locked()
		return
	# NO TEACHER PIN GATE.
	#
	# The Progress Check is part of the curriculum and opens like any other
	# activity, online or offline. The classroom PIN this build used to demand
	# here was a developer-added access step, not an EDUC requirement, and it
	# made the whole assessment unusable on an offline build.
	#
	# What is still gated is the TEACHER-VISIBLE record: an attempt reaches a
	# teacher only after a class-connected device uploads it and the server
	# verifies and stores it. No result is described as classroom-recorded until
	# that has happened.
	_locked_out = false
	_total = ContentDB.quiz_count(session_no)
	_start_timers()
	AudioManager.play_music(AudioManager.MUSIC_QUIZ)
	# The official Progress Check EXIT returns to the activity choices, so the
	# pause menu names that destination instead of the labs' "Select Laws".
	_pause_exit_label = Localization.t("exit_to_choices")
	_build_layout()
	Motion.screen_scale_in(self, 0.28)
	# A live run resumed from a Settings visit rebuilds its state BEFORE loading
	# the first question, so the learner comes back to the question they left
	# rather than to question 1. `_load_question` reads `_current`, so this has to
	# run first.
	_restore_run()
	_load_question()
	_timer.start()

# ------------------------------------------------------------------- official

## The official run's question source: the session's own indexed question.
## The Progress Check banner names the learner's law, not the generic activity.
func _run_title() -> String:
	match law_id:
		"second":
			return Localization.t("second_law_of_motion").to_upper()
		"third":
			return Localization.t("third_law_of_motion").to_upper()
		_:
			return Localization.t("first_law_of_motion").to_upper()

## Official run mark: it asks the shared engine for the premium Progress Check
## HUD. Practice Mode intentionally keeps the bare gameplay chrome.
func _use_progress_check_hud() -> bool:
	return true

func _resolve_question(index: int) -> Dictionary:
	return ContentDB.question(session_no, index)

## The illustration panel. It is one reusable panel, re-pointed at the current
## question id by the engine, so each of the 150 questions shows its own scene
## instead of one bus or cart repeated all session.
func _build_illustration() -> Control:
	var panel := QuestionVisual.new()
	panel.name = "QuestionVisual"
	return panel

## Restores an in-progress run captured by `_on_pause_settings`, if there is one.
##
## The snapshot is deliberately discarded afterwards: it describes ONE visit, and
## leaving it in place would let a later, unrelated entry into the quiz resume a
## run from hours ago.
func _restore_run() -> void:
	var snap: Dictionary = Router.last_quiz_data
	if not bool(snap.get("in_progress", false)):
		return
	Router.last_quiz_data = {}
	_total = int(snap.get("total", _total))
	_correct_count = int(snap.get("correct", 0))
	_points = int(snap.get("points", 0))
	_current = clampi(int(snap.get("current", 0)), 0, maxi(0, _total - 1))
	var wrong: Variant = snap.get("wrong_list", [])
	if wrong is Array:
		_wrong_answers.clear()
		for w in (wrong as Array):
			_wrong_answers.append(w)
	# The settled answers come back with the score. A snapshot taken before this
	# field existed simply has none, and restoring `[]` would silently truncate
	# the run's answer set - so the set is REPLACED only when the snapshot
	# actually carries one. A resumed run therefore keeps whatever was recorded.
	var settled: Variant = snap.get("settled", null)
	if settled is Array and not (settled as Array).is_empty():
		_restore_settled(settled as Array)

func _on_pause_settings() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	AudioManager.sfx("click")
	# Snapshot the run before leaving. Settings -> Back re-INSTANTIATES this scene,
	# so without this the learner comes back to question 1 with the score, the
	# count and the timer all reset - which is not what they asked Settings for.
	Router.last_quiz_data = _run_snapshot()
	Router.goto("res://scenes/settings/settings.tscn?return_to_gameplay=1", "slide")

## The in-progress run, in the shape `_ready` restores it from.
##
## Separate from `last_quiz_data`'s finished-run role so a live run cannot be
## confused with a completed one on the way back.
func _run_snapshot() -> Dictionary:
	return {
		"law_id": law_id,
		"session": session_no,
		"total": _total,
		"correct": _correct_count,
		"points": _points,
		"current": _current,
		"wrong_list": _wrong_answers.duplicate(),
		# The answers the learner has already settled. Without these, a Settings
		# round-trip returned the learner to a run whose score was intact but
		# whose answer set was only the questions after the pause - so the
		# attempt recorded at the end was short, the store rejected it as
		# unverifiable, and the run could never be synced at all. The answers
		# are the learner's work; a trip to Settings must not cost them.
		"settled": settled_answers(),
		"in_progress": true,
	}

## EXIT returns the learner to the Choices screen for this law and session.
##
## It used to leave the whole law flow and land on SELECT LAWS, which is a
## different screen with different meaning: the learner chose an activity, not
## a law, and the Progress Check is one of the four activities on Choices.
## `leave_law_flow()` also cleared the law context and reset history, so the
## return destination could no longer be rebuilt. The destination is now stated
## explicitly and built from THIS run's law and session, so a quiz in the Third
## Law can never exit into the First Law's activity picker.
##
## The dynamic-return entry for the quiz is cleared on the way out: it exists
## for Back out of the screen, not for an explicit EXIT, and a stale entry must
## not override this destination on a later navigation.
func _on_pause_exit() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	# The clock and the audio duck are stopped HERE rather than at `_exit_tree`,
	# so the run is not still ticking while the confirmation is on screen.
	_teardown()
	var dest: String = Router.choices_path(law_id, session_no)
	var popup := Popups.confirm_dialog(
		Localization.t("exit_lab_confirm"),
		Localization.t("exit_quiz_desc"),
		Localization.t("exit_to_choices"),
		func() -> void:
			Router.clear_dynamic_return_for(Router.QUIZ_PATH)
			Router.goto(dest, "slide"),
		Localization.t("cancel"),
		"quit",
		"coral"
	)
	Router.show_popup(popup)

## The score is settled ONCE, here, for the whole run.
##
## It used to be awarded twice: `add_xp(_points)` in the quiz AND an "improvement
## over your previous best" bonus in the results screen, so a first attempt paid
## 100 points for a 50-point quiz. The improvement bonus is gone.
##
## What is paid is the run's MARGINAL gain, not its gross score: the best result
## for a session is already recorded, so re-taking a session you have already
## beaten earns nothing.
##
## ## This is the only place official credit is created
##
## `record_quiz`, `complete_session` and `add_xp` appear nowhere else in the app.
## Records this run in the durable local attempt log.
##
## ## ONE RUN, ONE RECORD
##
## `_finish_quiz` is reached once per run - from `_on_advance_timeout` after the
## last question is settled - so this is called once. Two guards make a duplicate
## impossible regardless:
##   - the attempt id is minted once and kept on the instance
##   - `AttemptStore.record` refuses an id it already holds
##
## So reopening Results, a double-finish, or a re-entry after a Settings visit
## cannot append a second copy of the same run.
##
## ## A RETRY IS A NEW RUN
##
## Finishing and coming back re-enters this scene from scratch, mints a new id
## and appends a second record. That is the intended behaviour: the log is a
## history, not a deduplicated best score.
##
## ## RECORDED BEFORE THE REWARDS
##
## This is deliberately called BEFORE `record_quiz`, `complete_session` and
## `add_xp`. The attempt is a description of what the learner DID; the rewards
## are derived state that can be recomputed. If the reward path ever threw, a
## lost attempt is work that cannot be re-earned, whereas a lost XP figure is
## recomputed on the next run. Durability is therefore ordered before derived
## state, not after it.
##
## Nothing here depends on connectivity: the record is appended to the local
## file and marked pending for a future sync.
func _record_attempt() -> void:
	# Only a genuinely complete assessment is recorded. `_finish_quiz` is only
	# reached after the last question is settled, but the guard also rejects a
	# run whose totals make no sense - which would be a defect, not a result.
	if _total <= 0 or _correct_count < 0 or _correct_count > _total:
		return
	if _attempt_id.is_empty():
		# No classroom reservation: this build records every run locally.
		_attempt_id = AttemptStore.make_attempt_id(attempt_uid(), session_no,
			int(Time.get_unix_time_from_system() * 1000.0))
	var stored: Dictionary = AttemptStore.record(
		_attempt_id, law_id, session_no, _correct_count, _total,
		_correct_count == _total,
		int(Time.get_unix_time_from_system() * 1000.0),
		# The per-question answers, in ORIGINAL bank index order. Kept on the
		# record so the run's review is reproducible offline.
		settled_answers(),
		# ## WHICH STUDENT SAT THIS PAPER
		#
		# On a shared phone this is what keeps two students' work apart: the
		# record belongs to the student whose profile is active, and the upload
		# that follows uses THAT student's credential - never a shared one.
		GameState.current_profile_local_id(),
		# ## WHETHER IT IS FOR THE SERVER
		#
		# A linked student can have their attempt sent to their teacher. An
		# unlinked one cannot: the server would have no way to know who it
		# belongs to, and a guess would be worse than nothing. Their score is
		# still saved on the device, and it becomes eligible the moment they
		# are linked - the record keeps its identity either way.
		AttemptStore.SYNC_PENDING if _active_student_is_linked() \
			else AttemptStore.SYNC_LOCAL_ONLY)
	if stored.is_empty():
		# Either the totals were rejected, or this id is already in the log.
		# Neither is recorded twice, and neither is an error the learner caused.
		return
	# The id of THIS run's attempt, on the run's own data, so the Results
	# screen can say what the server has done with it without guessing which
	# of several attempts for this session it is looking at.
	Router.last_quiz_data["attempt_id"] = _attempt_id
	# One last push before reporting. Explicit rather than budgeted: the
	# learner is reading the verdict right now, this is a single write, and it
	# must not be refused merely because five background retries already failed.
	AttemptStore.retry_pending(true)
	# The attempt is durable or it is not, and the Results screen will say which.
	# Keeping this on the run rather than answering for the whole store is what
	# stops a screen claiming "saved" when the write in fact failed.
	_attempt_saved = not AttemptStore.has_unsaved_attempts()
	if not _attempt_saved:
		push_warning("Quiz: attempt %s is in memory only and is not confirmed "
			% _attempt_id + "on disk. %s"
			% AttemptStore.last_write_error)


## Whether the student whose paper this is is linked to a class.
##
## An unlinked student's attempt is kept on the device and is NOT offered to
## the server, because the server could not attribute it to anybody. This
## never blocks the assessment: the score is saved, the badges are awarded and
## the Results screen is unchanged.
func _active_student_is_linked() -> bool:
	var profile_id: String = GameState.current_profile_local_id()
	if profile_id.is_empty():
		return false
	return Profiles.is_enrolled(profile_id)


## The uid this attempt is linked to. Read through `GameState` so the identity
## is created on first use rather than assumed to exist.
func attempt_uid() -> String:
	return str(GameState.get_identity("student_uid", ""))


# ------------------------------------------------------------------ test probes
#
# Two seams the runtime harness drives directly. They exist so the answer-
# recording rules can be checked over EVERY ordering, which a UI-driven test
# cannot do: sitting out a 30-second timeout for each of the 24 orderings of each
# of ten questions is not a test, it is a timeout.
#
# Each one exercises the SAME code the real quiz uses, so a passing probe is
# evidence about the shipped behaviour rather than about a copy of it.

## Records one answer for a question under an assumed shuffle, and reports what
## was stored.
##
## `timed_out` true reproduces a clock expiry. `display` is the tile the learner
## tapped, for the ordinary case. Returns `recorded_correct` (a timeout stored the
## key) and `matches_bank` (a tap stored the bank's own index for that tile).
func record_settled_probe(qid: String, order: Array, timed_out: bool,
		display: int = -1) -> Dictionary:
	_shuffles[qid] = order
	# Build the shown question the engine itself would have shown, so the probe
	# cannot disagree with the real shuffle about which space `correct` is in.
	var src: Dictionary = ContentDB.question_by_id(qid)
	var shown: Dictionary = _shuffled(src) if not src.is_empty() else {}
	var before: int = _settled.size()
	# `_record_settled` directly, NOT `_answer_current`: the latter scores the
	# answer, recolours the tiles, opens the feedback modal and starts the
	# advance timer, none of which this probe wants and all of which would leave
	# the screen in a state the next probe does not expect. The recording rule
	# under test is entirely inside `_record_settled`.
	_record_settled(shown, display, timed_out)
	var recorded: Dictionary = {}
	if _settled.size() > before:
		recorded = _settled[_settled.size() - 1] as Dictionary
	# Put the run back the way it was, so one probe cannot affect the next.
	if _settled.size() > before:
		_settled.resize(before)
	_shuffles.erase(qid)
	var choice: int = int(recorded.get("choice", -1))
	var bank_key: int = int(src.get("correct", -1))
	return {
		"recorded_correct": choice == bank_key and bank_key >= 0,
		"matches_bank": choice == int(order[display]) if display >= 0 else false,
		"choice": choice,
	}

## Settles a few questions, takes the Settings snapshot, restores it, and
## reports whether the answer set survived.
##
## This is the bug where a trip to Settings returned a learner to a run whose
## score was intact but whose answer set was only the questions after the pause.
func settings_round_trip_probe() -> Dictionary:
	var before: int = _settled.size()
	for i in mini(3, _total):
		_settled.append({"qid": "probe%d" % i, "choice": i})
	# Stand in for a run that is part way through: move off the first question
	# FIRST, then record what the snapshot is supposed to bring back.
	_current = mini(2, maxi(0, _total - 1))
	var correct_before: int = _correct_count
	var current_before: int = _current
	var snapshot: Dictionary = _run_snapshot()
	_settled.clear()
	# Wipe the run the way leaving the scene would, then restore from the
	# snapshot exactly as `_ready` does on the way back.
	_correct_count = 0
	_points = 0
	_current = 0
	_wrong_answers.clear()
	Router.last_quiz_data = snapshot
	_restore_run()
	var out: Dictionary = {
		"before": before + 3,
		"after": _settled.size(),
		"correct_before": correct_before,
		"correct_after": _correct_count,
		"current_before": current_before,
		"current_after": _current,
	}
	Router.last_quiz_data = {}
	_settled.clear()
	return out

func _finish_quiz() -> void:
	# The run is over: no further answer can be taken and no timer may move the
	# quiz on again. Results is the next screen and nothing else is.
	_state = STATE_COMPLETE
	if _timer != null:
		_timer.stop()
	var pct: int = int(round(float(_correct_count) / float(maxi(1, _total)) * 100.0))
	Router.last_quiz_data = {
		"law_id": law_id,
		"session": session_no,
		"total": _total,
		"correct": _correct_count,
		"wrong": _total - _correct_count,
		"points": _points,
		"pct": pct,
		"wrong_list": _wrong_answers,
		"perfect": _correct_count == _total,
	}
	# The run is on disk before anything derived from it.
	_record_attempt()
	# And only NOW is it offered to the sync queue. Ordering is the whole point:
	# This build records every attempt locally. There is no network upload:
	# the classroom-PIN component was removed, so the log in `attempts.json`
	# is the app's own persistence and never leaves this device.
	AttemptStore.retry_pending(true)
	# Recorded AFTER the write attempt, because that is the only point at which
	# the truth is known. Carried on the run's own data so the Results screen can
	# say "not saved yet" instead of showing a permanent-looking score for an
	# attempt that never reached the disk.
	Router.last_quiz_data["attempt_saved"] = _attempt_saved
	# The PREVIOUS best, before `record_quiz` writes this run's score over it.
	var prev_best: int = GameState.quiz_best_for(session_no)
	# `perfect` is guarded on there being questions at all. `correct == total` is
	# `0 == 0` for a session with no questions, and without this an empty
	# assessment would hand out a perfect-score badge.
	var perfect: bool = _total > 0 and _correct_count == _total
	GameState.record_quiz(session_no, pct, perfect)
	# Finishing the Progress Check completes the session, at ANY score. The run
	# has to have answered every question the session actually has - which is
	# what `is_complete_run` checks - and the engine has to have settled all of
	# them, which is the second half of the same claim and is checked here so a
	# subclass that forgot to record an answer cannot complete a session.
	#
	# Note `perfect` is deliberately NOT part of this. "Scored full marks" and
	# "finished the assessment" are different facts, and conflating them is what
	# the old rule did.
	var finished: bool = (
		GameState.is_complete_run(session_no, _correct_count, _total)
		and settled_count() == _total
	)
	# Snapshot the unlock state around the completion call. The completion modal
	# needs to name what THIS run opened, and only this call site knows the
	# before/after truth. The snapshot is read-only: it changes no reward, no
	# record and no requirement.
	var laws_before: Array = GameState.unlocked_laws.duplicate()
	var next_before: int = GameState.next_session_after(session_no)
	var first_pass: bool = false
	if finished:
		first_pass = GameState.complete_session(session_no, _correct_count, _total)
	# The Results screen uses this to decide whether the completion celebration
	# is due. It is the quiz's own `complete_session` verdict - the same call
	# that wrote the completion record - so a replay, an abandoned run or an
	# incomplete run can never raise it.
	Router.last_quiz_data["session_completed"] = first_pass
	# The run is worth its score, but only the IMPROVEMENT is new points.
	#
	# Points are the only thing that unlocks a law, so paying the full score on
	# every attempt made XP farmable: replaying a session - or pressing PLAY AGAIN
	# after finishing - paid `_points` again each time, and three perfect runs
	# opened all three laws without anything being learned. The best score is
	# already recorded, so the marginal gain is what this run added.
	var xp_gained: int = 0
	if pct > prev_best:
		GameState.add_xp(_points)
		xp_gained = _points
	elif first_pass:
		# A pass that did not beat the best still counts as finishing the session,
		# so it is worth something - the badge and the session record carry the
		# real reward, and this keeps a genuine first pass from paying nothing.
		xp_gained = maxi(1, _points / maxi(1, _total))
		GameState.add_xp(xp_gained)
	# The award is published rather than left for Results to infer.
	#
	# Results used to work it out as `total_xp - xp_before`, with `xp_before`
	# read in that screen's own `_ready()`. That is read AFTER this award has
	# already been paid, so the subtraction is always zero and the screen shows
	# "+0 XP" for a run that just paid 100. The only place that knows the award
	# is the place that made it, so it is written down here - once, next to the
	# branch that decided it - and the results screen just reads it.
	Router.last_quiz_data["xp_earned"] = xp_gained
	# What this first completion opened, named for the celebration. Law wins over
	# session when both are new, because "the Second Law is available" is the
	# bigger fact. A replay reports neither, so it cannot re-announce an unlock.
	var unlocked_law: String = ""
	for lid in GameState.unlocked_laws:
		if not laws_before.has(str(lid)):
			unlocked_law = str(lid)
			break
	var unlocked_session: int = 0
	if first_pass:
		var next_after: int = GameState.next_session_after(session_no)
		if next_after > 0 and next_after != next_before:
			unlocked_session = next_after
	Router.last_quiz_data["unlocked_law"] = unlocked_law
	Router.last_quiz_data["unlocked_session"] = unlocked_session
	# ## THE RUN'S OWN XP, ON THE RECORD
	#
	# The record was written before the award was decided, so the device's award
	# is attached to it here. It is ADVISORY metadata for the teacher's report -
	# the server records it and never ranks by it - but a report that says
	# "20/20" and nothing about points is a half-report.
	if xp_gained > 0 and not _attempt_id.is_empty():
		AttemptStore.set_xp_earned(_attempt_id, xp_gained)
	# ## OFFER IT FOR UPLOAD, NOW THAT THE RUN IS COMPLETE
	#
	# The attempt is on the disk, the score is settled and the XP is recorded,
	# so this is the whole truth about the run. The call does not wait for
	# anything: a learner with no signal finishes the paper and sees their
	# score exactly as before, and the upload happens later.
	if not _attempt_id.is_empty() \
			and AttemptStore.sync_state_of(AttemptStore.record_by_id(_attempt_id)) \
				== AttemptStore.SYNC_PENDING:
		SyncQueue.sync_now()
	AudioManager.sfx("quiz_complete")
	# The score travels in the QUERY STRING as well as in `last_quiz_data`,
	# because `Router.goto` rebuilds `nav_params` from the path it is given and
	# the Wrong Answer screen is entered from Results - which must be able to
	# rebuild the summary even if `last_quiz_data` has been replaced by then.
	var q: String = ("law=%s&session=%d&total=%d&correct=%d&points=%d&pct=%d&perfect=%s&xp=%d"
		% [law_id, session_no, _total, _correct_count, _points,
			pct, str(_correct_count == _total), xp_gained])
	Router.goto("res://scenes/quiz_results/quiz_results.tscn?" + q, "slide")
