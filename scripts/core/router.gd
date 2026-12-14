extends Node

signal screen_changed(screen_name: String)

var current_screen: Node = null
var _transition_layer: CanvasLayer
var _fade_rect: ColorRect
var _is_transitioning := false
var _popup_layer: CanvasLayer
var nav_params: Dictionary = {}
var last_quiz_data: Dictionary = {}

## PRACTICE MODE'S OWN RUN CHANNEL.
##
## Deliberately NOT `last_quiz_data`. That dictionary is the official
## assessment's record, and it is read by `quiz.gd._restore_run` - which resumes
## any dictionary carrying `in_progress: true`. Sharing the channel would let a
## practice attempt be resumed by the official quiz, and an official run be
## resumed by practice, so finishing practice and then taking a Progress Check
## would drop the learner into the middle of the practice run. Two channels make
## that impossible rather than merely unlikely.
##
## Practice reads and writes this and nothing else. It is cleared when the
## practice flow ends.
var practice_data: Dictionary = {}

## Where the screen currently on show was opened from. Only Settings uses this,
## because it is the one screen reachable from both the menus and from inside a
## running activity, and its parent genuinely differs.
var _settings_return_path: String = ""

## The screen on show, as a path.
##
## Router owns this rather than reading it back off `current_screen`, because
## Back has to be answerable at any moment - including the ones where the node
## reference has not been swapped yet, or where a harness has deliberately
## cleared it. `current_screen` is a node that can be freed underneath us; a
## screen's place in the hierarchy is not something that should be allowed to
## disappear with it.
var _current_path: String = ""

## A navigation that arrived while another was still animating.
##
## `goto` used to DROP anything that arrived mid-transition and return silently.
## That is why tapping START the instant the Opening screen appears did nothing
## at all: the screen is swapped in at the start of the transition, but the
## transition itself runs ~0.44 s, and the tap handler's `goto` was thrown away
## inside that window. On a slow phone the window is longer, so the tap is more
## likely to die - a device-speed-dependent dead control.
##
## A single slot, newest wins. Newest-wins matters because the alternative -
## queueing every request - would let one double-tap navigate twice, while
## dropping loses the learner's intent entirely.
var _pending_path: String = ""
## True when the queued navigation is a Back step. Carried with the pending
## path so a Back that arrives mid-transition still unwinds the route instead
## of being re-recorded as a forward visit.
var _pending_back: bool = false
## The full request (path AND query) of the navigation that most recently
## landed. A pending request identical to this is a duplicate callback for the
## visit already on screen, not a new one, and is dropped instead of being
## replayed. Kept with the query so a different session/law is still allowed.
var _last_request: String = ""
## The frame on which that request landed. A second identical request in the
## SAME frame is the same callback arriving twice; a later one is a real
## re-entry (the harness and the law flow both re-open a screen deliberately).
var _last_request_frame: int = -1

## =========================================================================
## THE GAME'S NAVIGATION HIERARCHY
## =========================================================================
##
##   SPLASH -> OPENING -> STUDENT INFO -> CONCEPT OF THE DAY -> SELECT LAWS
##                                                      |
##                                                      v
##                                                   CHOICES
##                                                      |
##                    +-----------------+---------------+----------------+
##                    |                 |               |                |
##              DEFINITIONS          QUIZ         DISCUSSION        SIM
##                    |                 |               |                |
##                    |          QUIZ RESULTS <---------+                |
##                    |                 |                                |
##                    |           WRONG ANSWERS                         |
##                    |                                                |
##                    +----------------- back to CHOICES <-------------+
##
## Every screen's parent is DECLARED here, not remembered. The old design kept a
## `_history` array of scene paths and popped it, which is browser behaviour: it
## answers "where did I come from?" - and the answer can be a screen that has
## nothing to do with where the player is now.
##
## This table answers "where does this screen belong?", which is a property of
## the screen and not of the route taken to reach it.
## =========================================================================
## THE GAME'S NAVIGATION HIERARCHY
## =========================================================================
##
## The final direction removed the dashboard and the persistent navigation rail.
## The learner is walked through one stage at a time, and the only way onward is
## the content itself:
##
##   SPLASH -> OPENING -> STUDENT INFO
##                    \
##                     `-> CONCEPT OF THE DAY -> SELECT LAWS -> CHOICES
##                                                                |
##                    +--------------------------------------------+
##                    |              |               |             |
##              DEFINITIONS       QUIZ        DISCUSSION       SIM
##                    |              |               |             |
##                    |        QUIZ RESULTS <-------+             |
##                    |              |                            |
##                    |        WRONG ANSWERS                     |
##                    |                                          |
##                    +------------ back to CHOICES <-----------+
##
## Progress & Badges is reached from Settings rather than from the activity
## cards, and hangs off it in the same way - there is no Home and no navigation
## rail, so a screen that is not an activity is opened from Settings:
##
##   SETTINGS -> PROGRESS & BADGES -> (START ASSESSMENT) -> QUIZ
##   SETTINGS -> (RESET PROGRESS)
##
## The diagram above is reached through the Quiz from Choices, which is what the
## fourth card now does. The Progress route is retained because its
## START ASSESSMENT button is a deliberate second way in, but a screen's parent
## is where it BELONGS, not the path taken to reach it, so a quiz started from
## Progress still backs out to Choices.
##
## `PROGRESS` hangs off SELECT LAWS, which is where the learner is when they
## think to wonder how they are doing. `SETTINGS` is reachable from wherever and
## returns to exactly that screen.
##
## There is no screen here whose only job is to offer four ways out of the app.
## Every destination below is a stage of the learning, and a Back button means
## "return to the thing that sent me here", which is a different question from
## "where else could I go?".

const PARENT_OF := {
	# --- onboarding -------------------------------------------------------
	# The Concept of the Day deliberately declares NO parent (see
	# GLOBAL_ROOTS): every arrival passed through authentication (login or
	# registration), so Android Back there offers the exit confirmation
	# instead of walking back into the Login screen mid-session.
	# Login's parent is Opening (the launch pad that routes here).
	"res://scenes/student_login/student_login.tscn": "res://scenes/opening/opening.tscn",
	# --- the learning flow -------------------------------------------------
	# Choices comes AFTER law selection, so its parent is Select Laws.
	"res://scenes/session_select/session_select.tscn": "res://scenes/law_select/law_select.tscn",
	"res://scenes/choices/choices.tscn": "res://scenes/session_select/session_select.tscn",
	"res://scenes/law_select/law_select.tscn": "res://scenes/concept_day/concept_day.tscn",
	# The Law Hub renders the same four activity rows for a chosen law, with the
	# learner's chosen approach marked. It is a reference screen (board 14) and is
	# kept reachable from Select Laws, but it is NOT on the path to an activity:
	# Choices already shows those four rows for the active law, so a law card
	# opens Choices directly and the Hub is the alternate view of the same set.
	"res://scenes/law_hub/law_hub.tscn": "res://scenes/law_select/law_select.tscn",
	# PRACTICE MODE is entered from the Choices tile and returns there, whether
	# the attempt is finished or abandoned. Setup's parent is Choices because that
	# is where the tile is; the quiz's and the results' parents are the other two
	# practice screens, so Back walks Practice back out to where it started
	# instead of dropping into the learning flow and losing the run.
	#
	# Practice is deliberately NOT parented on Session Select. Practice needs no
	# unlocked session, so making it a child of the level map would imply that it
	# does.
	"res://scenes/practice_setup/practice_setup.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/practice_quiz/practice_quiz.tscn": "res://scenes/practice_setup/practice_setup.tscn",
	"res://scenes/practice_results/practice_results.tscn": "res://scenes/practice_setup/practice_setup.tscn",
	# All four activities are children of the Choices screen, which is the screen
	# that chose between them. They are siblings of each other, never nested.
	"res://scenes/definitions/definitions.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/discussion/discussion.tscn": "res://scenes/choices/choices.tscn",
	# Quiz is reached by choosing QUIZ from the four activity cards, exactly like
	# Vocabulary and Lecture, so its parent is Choices.
	#
	# It USED to be the Progress screen, because the fourth card was labelled
	# PROGRESS CHECK and opened Progress, whose START ASSESSMENT button then opened
	# the quiz - so Back had to unwind through Progress. With the card now opening
	# the quiz directly, Progress is only a SECONDARY entry (from Settings), and a
	# screen's parent is its place in the hierarchy rather than the route used to
	# reach it: a learner who starts a quiz from Progress and presses Back lands on
	# Choices, the same place the other three activities return to.
	"res://scenes/quiz/quiz.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/quiz_results/quiz_results.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/wrong_answers/wrong_answers.tscn": "res://scenes/quiz_results/quiz_results.tscn",

	# --- the labs ----------------------------------------------------------
	# A lab's Back returns to the Choices screen that launched it.
	"res://scenes/sim_first/sim_first.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/sim_second/sim_second.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/sim_third/sim_third.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/sim_lab/sim_lab.tscn": "res://scenes/choices/choices.tscn",
	# The client-update laboratories. Each is a lab launched from Choices, so
	# its Back is Choices for the same reason every other lab's is.
	"res://scenes/sim_motion/sim_motion.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/sim_third_six/sim_third_six.tscn": "res://scenes/choices/choices.tscn",
	"res://scenes/sim_fbd/sim_fbd.tscn": "res://scenes/choices/choices.tscn",
	# Physics Lab is the simulation hub, also a child of Choices.
	PHYSICS_LAB_PATH: "res://scenes/choices/choices.tscn",
	# The playground is opened from the laboratory it extends, but its Back is
	# Choices like every other activity: a screen's parent is its place in the
	# hierarchy, not the particular route used to reach it.
	"res://scenes/sim_playground/sim_playground.tscn": "res://scenes/choices/choices.tscn",
	# --- progress ----------------------------------------------------------
	# Progress & Badges is reached from Settings, so Back returns to Settings.
	#
	# It used to be a child of Choices, because the fourth activity card opened it.
	# That card is now QUIZ, so the route that made Progress a child of Choices no
	# longer exists. Settings is the correct parent for the same reason it is the
	# correct place to open it from: it sits beside "Reset progress", which is the
	# other thing a learner does to their progress.
	"res://scenes/progress/progress.tscn": "res://scenes/settings/settings.tscn",
	"res://scenes/badges/badges.tscn": "res://scenes/progress/progress.tscn",
	# The Student Profile editor is a child of Settings: it is where the profile
	# card lives, and Back returns to the place the learner opened it from.
	# It is also reached from its own header gear, so it is listed in
	# `DYNAMIC_RETURN` below as well: the declared parent is the safe fallback,
	# while the remembered origin is what makes the round trip honest.
	"res://scenes/student_profile/student_profile.tscn": "res://scenes/settings/settings.tscn",
}

## Screens that are roots of the flow: no declared parent, so Back offers the
## exit confirmation instead of trying to go anywhere.
##
## There is no Home. The final direction removed the dashboard and the navigation
## rail with it, so the only roots are the three screens that genuinely begin
## something: the launch pad, the welcome, and the profile form.
const GLOBAL_ROOTS := [
	"res://scenes/splash/splash.tscn",
	"res://scenes/opening/opening.tscn",
	"res://scenes/student_info/student_info.tscn",
	"res://scenes/student_login/student_login.tscn",
	"res://scenes/concept_day/concept_day.tscn",
]

const SELECT_LAWS_PATH := "res://scenes/law_select/law_select.tscn"
const CHOICES_PATH := "res://scenes/choices/choices.tscn"
const CONCEPT_DAY_PATH := "res://scenes/concept_day/concept_day.tscn"
const LAW_HUB_PATH := "res://scenes/law_hub/law_hub.tscn"
const PROGRESS_PATH := "res://scenes/progress/progress.tscn"
## Session selection sits between Select Laws and Choices: choosing a LAW is not
## choosing a SESSION, and the two are different decisions.
const SESSION_SELECT_PATH := "res://scenes/session_select/session_select.tscn"

## Settings is not in `PARENT_OF`: it is opened from the menu chrome AND from
## inside a running activity, and those are different places to return to.
const SETTINGS_PATH := "res://scenes/settings/settings.tscn"

## The one safe place Settings returns to when nothing valid is remembered.
##
## Settings' Back is the remembered-origin kind (see `DYNAMIC_RETURN`), but the
## remembered origin can legitimately be absent: a harness or a process that
## boots straight into Settings never had a screen to come FROM, and a stale
## remember target can point at a scene that no longer loads. In every other
## nested screen an empty destination is correct - it means "offer the exit
## confirmation" - but Settings is a menu reached from inside the game, so an
## empty destination there must never behave like a dead end.
##
## Choices, not a flow root: leaving Settings must always land on a screen the
## learner can continue from, and Choices is the hub every activity already
## returns to. The value is derived, never hardcoded at the call site.
const SETTINGS_FALLBACK_PATH := CHOICES_PATH

## The Student Profile editor, opened from the Settings profile card. It is a
## normal child screen (declared in `PARENT_OF`), not a second root: a learner
## always arrives here from Settings and Back returns there.
const STUDENT_PROFILE_PATH := "res://scenes/student_profile/student_profile.tscn"

## The first-run profile form.
const STUDENT_INFO_PATH := "res://scenes/student_info/student_info.tscn"

## The student login screen (Student ID + PIN). A global root: arriving
## here (launch without a session, or after logout) clears the way back
## into learning screens, so Back offers the exit confirmation instead.
const STUDENT_LOGIN_PATH := "res://scenes/student_login/student_login.tscn"

## PRACTICE MODE's three screens.
##
## They are a self-contained flow hanging off the Choices tile: setup picks the
## law and length, the quiz runs, the results screen summarises. Practice is
## available to a learner on a session they have not unlocked yet, so none of
## these are under Session Select and none of them read the selected session.
const PRACTICE_SETUP_PATH := "res://scenes/practice_setup/practice_setup.tscn"
const PRACTICE_QUIZ_PATH := "res://scenes/practice_quiz/practice_quiz.tscn"
const PRACTICE_RESULTS_PATH := "res://scenes/practice_results/practice_results.tscn"

const PHYSICS_LAB_PATH := "res://scenes/physics_lab/physics_lab.tscn"

## Screens whose BACK destination depends on WHO OPENED THEM.
##
## Settings is opened from menus and from inside a running lab. Progress & Badges
## is opened from the Choices header icon AND from Settings. A fixed `PARENT_OF`
## entry cannot express either, and the case that mattered produced the reported
## bug: Progress's parent was declared as Settings, so Back from Progress went to
## Settings even when the learner had arrived from Choices - the wrong screen, and
## one they had never navigated to. The learner pressed Back expecting the activity
## picker and got the settings menu instead.
##
## The mechanism is the one Settings already used: remember where we came FROM when
## we navigate to one of these, and Back returns there. `_settings_return_path`
## keeps its own field because the pause-menu return leg reads it directly, and
## splitting it would put the same fact in two places.
const DYNAMIC_RETURN := {
	SETTINGS_PATH: true,
	PROGRESS_PATH: true,
	# Quiz and the simulations are entered from more than one place (Choices,
	# Progress, another simulation, ...). Their Back returns to the screen that
	# actually opened them rather than to a fixed parent, so a quiz launched from
	# a simulation backs out to that simulation instead of jumping to Choices.
	"res://scenes/quiz/quiz.tscn": true,
	"res://scenes/sim_first/sim_first.tscn": true,
	"res://scenes/sim_second/sim_second.tscn": true,
	"res://scenes/sim_third/sim_third.tscn": true,
	"res://scenes/sim_lab/sim_lab.tscn": true,
	"res://scenes/sim_motion/sim_motion.tscn": true,
	"res://scenes/sim_third_six/sim_third_six.tscn": true,
	"res://scenes/sim_fbd/sim_fbd.tscn": true,
	"res://scenes/sim_playground/sim_playground.tscn": true,
	PHYSICS_LAB_PATH: true,
	# The profile editor is opened from Settings AND from its own Settings gear,
	# so its Back is a remembered origin like the other nested menus. Keeping it
	# here is what stops Settings -> Profile -> Back -> Settings -> Back from
	# bouncing between the two screens.
	STUDENT_PROFILE_PATH: true,
}

## The activities that own a pause menu.
##
## Listed so that coming back from Settings can put the menu up again. Without
## it, Settings -> Back dropped the learner into a RUNNING simulation, which is
## the opposite of what they asked for: they opened Settings mid-run precisely so
## they could stop and look at something.
const PAUSE_MENU_OWNERS := {
	"res://scenes/sim_first/sim_first.tscn": true,
	"res://scenes/sim_second/sim_second.tscn": true,
	"res://scenes/sim_third/sim_third.tscn": true,
	"res://scenes/sim_lab/sim_lab.tscn": true,
	"res://scenes/sim_motion/sim_motion.tscn": true,
	"res://scenes/sim_third_six/sim_third_six.tscn": true,
	"res://scenes/sim_fbd/sim_fbd.tscn": true,
	"res://scenes/sim_playground/sim_playground.tscn": true,
	"res://scenes/quiz/quiz.tscn": true,
	PHYSICS_LAB_PATH: true,
}

## The official Progress Check. Separated from the practice quiz on purpose:
## practice has no teacher, no grant and no official record.
##
## The Progress Check is NOT gated by anything: it opens, runs and records
## like every other activity, entirely offline, with no PIN, no grant and no
## server. The attempt stays on this device.
const QUIZ_PATH := "res://scenes/quiz/quiz.tscn"

func _ready() -> void:
	# Android Back must reach handle_back() (pause in sims, in-app back
	# elsewhere), never the engine default. SceneTree quits on
	# go_back_requested while quit_on_go_back is true (the default), and
	# that signal fires independently of the KEY_BACK input event - which
	# is why the _unhandled_input hook alone did not stop the quit on
	# device (reproduced on a physical RMX2180: Back in a simulation
	# exited the app cleanly instead of opening Pause). Own the signal.
	get_tree().quit_on_go_back = false
	var root_window: Window = get_tree().root
	if root_window != null and not root_window.go_back_requested.is_connected(_request_back):
		root_window.go_back_requested.connect(_request_back)
	current_screen = get_tree().current_scene
	if is_instance_valid(current_screen):
		_current_path = current_screen.scene_file_path
	Motion.set_enabled(bool(SaveStore.get_setting("animations_enabled", true)))
	Quality.load_setting()
	_transition_layer = CanvasLayer.new()
	_transition_layer.layer = 100
	add_child(_transition_layer)
	_fade_rect = ColorRect.new()
	_fade_rect.color = Color(0.043, 0.067, 0.149, 1)
	_fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	# CRITICAL: must be IGNORE while idle. A full-screen rect with
	# MOUSE_FILTER_STOP is invisible when modulate.a == 0 but still
	# swallows every click/touch in the app. Input is only blocked
	# for the brief window where a transition is actually running.
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_rect.modulate.a = 0.0
	_transition_layer.add_child(_fade_rect)
	_popup_layer = CanvasLayer.new()
	_popup_layer.layer = 90
	add_child(_popup_layer)

func goto(scene_path: String, transition: String = "fade",
		is_back: bool = false) -> void:
	# A screen change ends whatever the teacher was saying. Done before the
	# deferral check below so a navigation requested mid-transition still
	# interrupts, even though its own swap waits.
	AudioManager.cancel_pending_speech("navigation")
	var clean_path := scene_path.split("?")[0]
	# There is deliberately no assessment gate here. The Progress Check is
	# ordinary curriculum: it opens like every other activity. Teacher-private
	# RESULT reads stay authenticated on the server; an attempt is only visible
	# to a teacher after a class-connected device has uploaded it and the server
	# has verified and stored it.
	if _is_transitioning:
		# Deferred, not dropped. See `_pending_path`.
		_pending_path = scene_path
		_pending_back = is_back
		return
	# AN IDENTICAL REQUEST FOR THE SCREEN ALREADY ON SHOW IS A DUPLICATE
	# CALLBACK, NOT A SECOND VISIT.
	#
	# The mid-transition slot above covers a request that arrives while the
	# transition is still animating. With transitions disabled (the LOW quality
	# preset, and the harnesses, whose Router reads the developer's stored
	# quality before isolation) there is no window: the swap is synchronous, so
	# two callbacks in one tick both run. The login bug has exactly that shape -
	# a form submitted by the plate AND the keyboard, START as the loading gate
	# releases - and it would still present the concept twice. The comparison is
	# the FULL request (path AND query), and it only fires while that exact
	# screen is actually the one on show, so a different session or law still
	# navigates and a caller that has cleared the current screen still can.
	if not is_back and scene_path == _last_request \
			and Engine.get_process_frames() == _last_request_frame \
			and is_instance_valid(current_screen) \
			and str(current_screen.scene_file_path) == clean_path:
		return
	# A device on the LOW quality preset swaps screens instantly. The transition
	# is a ~0.3 s tween over a container stack being rebuilt underneath it, so
	# on a slow phone that is where the visible hitch comes from - and it buys
	# nothing the learner needs. Nothing else about the navigation changes.
	if not Quality.transitions_enabled and transition != "none":
		transition = "none"
	# True when this navigation is the RETURN leg of a Settings visit, decided
	# before `_settings_return_path` could be overwritten below.
	var back_from_settings := clean_path == _settings_return_path \
			and PAUSE_MENU_OWNERS.has(clean_path)
	nav_params = _parse_query(scene_path)
	_track_law_context(clean_path)
	_is_transitioning = true
	# An exit confirmation belongs to the screen that raised it. It lives on the
	# Router's popup layer, which deliberately outlives a screen (the simulation
	# reward popup has to), so without this it stayed up after a navigation and
	# swallowed the FIRST Back on the new screen - Back dismissed a dialog about
	# leaving the app it had already left.
	_clear_exit_confirm()
	# A path that will not load is a dead end, not a reason to take the process
	# down with it. `load()` returns null on a missing or unimported scene, and
	# `null.instantiate()` is a hard unhandled error - the app dies mid-flow
	# with no screen to go back to. Report it and stay put.
	var packed: PackedScene = load(clean_path) as PackedScene
	if packed == null:
		_is_transitioning = false
		push_error("Router: cannot load scene '%s' - navigation cancelled." % clean_path)
		AudioManager.sfx("error")
		nav_params = {}
		_track_law_context(clean_path)
		return
	# Origins are recorded only on FORWARD arrivals. A Back step re-enters the
	# screen it came from; letting that overwrite the origin is what produced the
	# Settings <-> Profile bounce (Settings remembered Profile while returning to
	# it, so the next Back went straight back into Profile).
	if not is_back:
		_remember_dynamic_return(clean_path)
	_current_path = clean_path
	_last_request = scene_path
	_last_request_frame = Engine.get_process_frames()
	_apply_music_for(clean_path)
	var new_screen: Node = packed.instantiate()
	if new_screen == null:
		_is_transitioning = false
		push_error("Router: scene '%s' instantiated to null - navigation cancelled."
			% clean_path)
		return
	# ONE COPY OF THE DESTINATION, EVER.
	#
	# `goto` is the only place a screen is instantiated, but it is not the only
	# place a screen can be added, and the transitions above put the incoming
	# screen into the tree themselves. A stray live copy of the destination - one
	# left behind by an overlapping navigation, a re-entrant callback or a
	# harness that bypassed `current_screen` - would otherwise be presented next
	# to the new one, which is exactly the "Concept of the Day showed up twice"
	# report. Purge any copy that is neither the outgoing screen nor the one
	# about to be shown, so the invariant is enforced at the door rather than
	# hoped for downstream.
	_remove_stray_instances(clean_path, new_screen)
	match transition:
		"fade":
			await _fade_transition(new_screen)
		"slide":
			await _slide_transition(new_screen)
		"scale":
			await _scale_transition(new_screen)
		"none":
			_swap(new_screen)
	_is_transitioning = false
	if back_from_settings:
		_reopen_pause_menu()
	# Anything that arrived mid-transition goes now, and only once.
	if not _pending_path.is_empty():
		var next_path := _pending_path
		var next_back := _pending_back
		_pending_path = ""
		_pending_back = false
		# A request identical to the visit that has just landed is not a second
		# visit: it is the same callback arriving twice (a form submitted by both
		# the plate and the keyboard, a START tap as the gate releases, a signal
		# connected to two handlers). Replaying it would put the same screen up
		# again - the duplicate Concept of the Day presentation. A *different*
		# request for the same scene (another session, another law) does go
		# through, because that is a real navigation.
		if next_path == _last_request:
			return
		goto(next_path, transition, next_back)

## Frees any live instance of `path` that is neither the outgoing screen nor
## `keep`. See the call site in `goto`: this is the single-copy guarantee for a
## destination screen.
func _remove_stray_instances(path: String, keep: Node) -> void:
	for c in get_tree().root.get_children():
		if not is_instance_valid(c) or c == keep or c == current_screen \
				or c.is_queued_for_deletion():
			continue
		if str(c.scene_file_path) == path:
			c.queue_free()

## Puts the pause menu back after a Settings visit.
##
## Runs a frame late on purpose: the returning screen builds its menu in _ready,
## so asking earlier would find nothing there.
func _reopen_pause_menu() -> void:
	await get_tree().process_frame
	if is_instance_valid(current_screen) and current_screen.has_method("open_pause_menu"):
		current_screen.call("open_pause_menu")

func _swap(new_screen: Node) -> void:
	if current_screen and is_instance_valid(current_screen):
		current_screen.queue_free()
	current_screen = new_screen
	get_tree().root.add_child(new_screen)
	screen_changed.emit(new_screen.name)

func _fade_transition(new_screen: Node) -> void:
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	var tw := create_tween()
	tw.tween_property(_fade_rect, "modulate:a", 1.0, 0.18)
	tw.tween_callback(_swap.bind(new_screen))
	tw.tween_interval(0.03)
	tw.tween_property(_fade_rect, "modulate:a", 0.0, 0.26)
	tw.tween_callback(func() -> void:
		_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	)
	# WITHOUT THIS AWAIT the helper returned the instant the tween was built,
	# so `goto` cleared `_is_transitioning` before the fade had even reached its
	# swap. The guard is what makes overlapping navigation impossible; clearing
	# it early let a second callback start a second transition on top of the
	# first, which is how the same screen could be built twice.
	await tw.finished

func _slide_transition(new_screen: Node) -> void:
	get_tree().root.add_child(new_screen)
	var old := current_screen
	current_screen = new_screen
	screen_changed.emit(new_screen.name)
	new_screen.modulate.a = 0.0
	if new_screen is Control:
		(new_screen as Control).position.y += 26.0
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(new_screen, "modulate:a", 1.0, 0.30)
	if new_screen is Control:
		tw.tween_property(new_screen, "position:y", 0.0, 0.30).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if old and is_instance_valid(old):
		tw.tween_property(old, "modulate:a", 0.0, 0.24)
		if old is Control:
			tw.tween_property(old, "position:y", -18.0, 0.24).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	# WeakRef capture: the outgoing screen can be freed by another path
	# (splash self-teardown, overlapping goto) before this callback fires;
	# a strong capture then errors "Lambda capture ... was freed" on device.
	var old_ref: WeakRef = weakref(old)
	tw.chain().tween_callback(func() -> void:
		var o: Object = old_ref.get_ref()
		if o != null:
			o.queue_free()
	)
	await tw.finished

## Emphasised entrance used for entering the game / quiz / simulation.
func _scale_transition(new_screen: Node) -> void:
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	get_tree().root.add_child(new_screen)
	var old := current_screen
	current_screen = new_screen
	screen_changed.emit(new_screen.name)
	if new_screen is Control:
		var c := new_screen as Control
		c.pivot_offset = c.size * 0.5
		c.modulate.a = 0.0
		c.scale = Vector2(0.94, 0.94)
	elif old and is_instance_valid(old):
		current_screen = old
		_swap(new_screen)
		_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(new_screen, "modulate:a", 1.0, 0.26)
	if new_screen is Control:
		tw.tween_property(new_screen, "scale", Vector2.ONE, 0.32).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if old and is_instance_valid(old):
		tw.tween_property(old, "modulate:a", 0.0, 0.22)
	var old_ref2: WeakRef = weakref(old)
	tw.chain().tween_callback(func() -> void:
		_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var o2: Object = old_ref2.get_ref()
		if o2 != null:
			o2.queue_free()
	)
	await tw.finished

## The learning-mode picker for a specific law and session.
##
## The law and session travel in the route query so the Choices screen knows
## which law's activities to show and which session to start on.
func choices_path(law_id: String = "", session_no: int = 0) -> String:
	var law: String = law_id
	var sess: int = session_no
	if law.is_empty() and GameState != null:
		law = GameState.current_law
	if law.is_empty():
		law = str(nav_params.get("law", "first"))
	if sess <= 0 and GameState != null:
		sess = GameState.current_session
	if sess <= 0:
		sess = int(nav_params.get("session", 1))
	return "%s?law=%s&session=%d" % [CHOICES_PATH, law,
		ContentDB.resolve_session(law, sess)]

## The Concept of the Day. Shown to EVERY learner on arrival, which is why it
## is a single named destination rather than a case inside the opening screen.
func concept_day_path() -> String:
	return CONCEPT_DAY_PATH

## rather than at a mode picker they already passed through.
func law_hub_path(law_id: String = "", session_no: int = 0) -> String:
	var law: String = law_id
	var sess: int = session_no
	if law.is_empty() and GameState != null:
		law = GameState.current_law
	if law.is_empty():
		law = str(nav_params.get("law", "first"))
	if sess <= 0 and GameState != null:
		sess = GameState.current_session
	if sess <= 0:
		sess = int(nav_params.get("session", 1))
	return "%s?law=%s&session=%d" % [LAW_HUB_PATH, law,
		ContentDB.resolve_session(law, sess)]

## Leaving a law flow, all the way out.
##
## Every "I am done with this law" action in the game - the pause menu's EXIT and
## a quiz's EXIT - ends here rather than at whatever screen happened to be
## underneath. Select Laws is the one destination that means "out".
func leave_law_flow(transition: String = "slide") -> void:
	clear_law_context()
	reset_history()
	await goto(SELECT_LAWS_PATH, transition)

## Where the lab for a law is.
##
## The Law Hub's EXECUTE SKILLS card is the only way into a lab now. There is no
## separate hub listing all three: the learner chose a law, so the lab that makes
## sense is that law's, and offering the other two from inside it would be the
## navigation clutter the final direction removes.
func law_lab_path(law_id: String) -> String:
	# The session the learner is actually IN, when this law owns it. A law with
	# a session-specific laboratory (the Third Law sessions 6, 7 and 8) must
	# open THAT laboratory, so the session cannot be assumed to be the law's
	# first one.
	var session_no: int = ContentDB.session_for_law(law_id)
	var owned: Array = ContentDB.sessions_for_law(law_id)
	if not owned.is_empty() and owned.has(GameState.current_session):
		session_no = GameState.current_session
	var scene: String = ContentDB.sim_scene_for(law_id, session_no)
	if scene.is_empty():
		return ""
	return "%s?law=%s&session=%d" % [scene, law_id, session_no]

## Entering Select Laws clears the law, because that is where a law is ABOUT to
## be chosen and a stale one would pre-fill the wrong card. Entering Choices
## SETS the law from the route, because Choices is now inside a law flow - the
## learner has already chosen a law and the four cards are that law's activities.
func _track_law_context(clean_path: String) -> void:
	if GameState == null:
		return
	if clean_path == SELECT_LAWS_PATH \
			or clean_path == CONCEPT_DAY_PATH or GLOBAL_ROOTS.has(clean_path):
		GameState.clear_current_law()
	elif clean_path == CHOICES_PATH or clean_path == SESSION_SELECT_PATH:
		# Both are inside a law flow: the learner has chosen a law and the route
		# carries it. Session Select is the screen that picks the SESSION, so it
		# sets the law and leaves the session to the screen that follows.
		if clean_path == CHOICES_PATH:
			GameState.set_current_law(str(nav_params.get("law", GameState.current_law)))
			GameState.set_current_session(int(nav_params.get("session", 1)))
		else:
			GameState.set_current_law(str(nav_params.get("law", GameState.current_law)))

func clear_law_context() -> void:
	if GameState != null:
		GameState.clear_current_law()

## The screen each dynamic-return screen was last opened FROM.
##
## Recorded on the way IN, read on the way Back OUT. Cleared by `reset_history`
## with the rest of the navigation state, so a stale target cannot outlive a law
## flow and fire on a later Back press.
var _dynamic_return: Dictionary = {}

## What each return-aware screen's origin was BEFORE its most recent visit.
##
## The reported Back bug was a two-screen cycle: Settings remembered a child
## (Profile, the student list) while the child's own Back returned to Settings.
## Skipping origin recording on Back steps breaks half of it; this stack breaks
## the other half, by restoring the origin the screen had before the visit that
## is now ending. Entering Settings from Profile therefore leaves Profile's
## previous origin intact, so Back from Profile cannot land on Settings again.
##
## Keyed by clean scene path; values are Arrays used as stacks, bounded so a
## long session cannot grow them without limit.
var _origin_history: Dictionary = {}
const ORIGIN_HISTORY_LIMIT := 16

## Remembers where a dynamic-return screen was opened from, so its Back can
## return there.
##
## Only the screen we are LEAVING is remembered, and only for the screens that
## genuinely have two entry points. Every other destination is declared, which is
## why this is a narrow set rather than the general mechanism it used to look like.
##
## `_settings_return_path` keeps its own field because the pause-menu return leg
## reads it directly.
func _remember_dynamic_return(clean_path: String) -> void:
	var from: String = current_destination()
	# Re-entering the same screen (a rebuild, a harness re-goto) is not a visit
	# from anywhere. Recording it would both push a duplicate origin and leave
	# the screen with an empty return target.
	if from == clean_path:
		return
	# Keep the FULL request, not just the clean path: route queries carry the
	# law and session a screen needs to come back correctly. A return to
	# Choices without `?law=...&session=...` drops the learner into another
	# law's activities - exactly what `back_destination()` guards against for
	# declared parents, but the remembered origin bypassed that guard.
	# `_last_request` is still the request that produced the CURRENT screen at
	# this point (the incoming request is assigned just after this call).
	var full_from: String = from
	if not _last_request.is_empty() and _last_request.split("?")[0] == from:
		full_from = _last_request
	if clean_path == SETTINGS_PATH:
		_push_origin(SETTINGS_PATH, _settings_return_path)
		# Never overwrite a usable origin with an empty or broken one. A screen
		# that boots directly into Settings (harness, restored process) has no
		# `_current_path` to remember; that case is handled by the fallback in
		# `back_destination`, not by erasing the last good value.
		if _destination_is_loadable(full_from):
			_settings_return_path = full_from
	if not DYNAMIC_RETURN.has(clean_path):
		return
	_push_origin(clean_path, str(_dynamic_return.get(clean_path, "")))
	_dynamic_return[clean_path] = "" if from == clean_path else full_from

	## Pushes the origin a return-aware screen had before this visit.
func _push_origin(path: String, origin: String) -> void:
	var stack: Array = _origin_history.get(path, [])
	stack.append(origin)
	if stack.size() > ORIGIN_HISTORY_LIMIT:
		stack.pop_front()
	_origin_history[path] = stack

## Restores the origin a return-aware screen had before the visit now ending.
##
## Called when Back leaves that screen, never when Back arrives at it. Arriving
## must not rewrite the origin, which is the whole point of the fix.
func _restore_origin(path: String) -> void:
	var stack: Array = _origin_history.get(path, [])
	if stack.is_empty():
		return
	var prior: String = str(stack.pop_back())
	_origin_history[path] = stack
	if path == SETTINGS_PATH:
		_settings_return_path = prior
	elif DYNAMIC_RETURN.has(path):
		_dynamic_return[path] = prior

## True when `path` is a scene this build can actually open.
##
## Back is the one control that must never fail silently: a remembered target
## that has since been renamed or deleted would otherwise sit behind the arrow
## and do nothing at all. Checking here lets the caller fall back to a declared
## parent (or, for Settings, `SETTINGS_FALLBACK_PATH`) instead.
func _destination_is_loadable(path: String) -> bool:
	var clean: String = path.split("?")[0]
	if clean.is_empty():
		return false
	return ResourceLoader.exists(clean)

## The screen we are on right now, as a path.
##
## Router owns this rather than reading it back off `current_screen`, because
## Back has to be answerable at any moment - including the ones where the node
## reference has not been swapped yet, or where a harness has deliberately
## cleared it.
func current_destination() -> String:
	return _current_path

## Where Back goes from the screen on show.
##
## Declared for almost every screen, and REMEMBERED for the few with two entry
## points - see `DYNAMIC_RETURN`. A declared parent is the right default everywhere
## else: it is a property of the screen, not of the route taken.
## Returns "" when the screen has no parent, which is the signal for the caller
## to offer the exit confirmation instead of inventing a destination.
func back_destination() -> String:
	var here: String = current_destination()
	if here.is_empty():
		return ""
	# SELECT LAWS IS THE START OF THE LEARNING FLOW, NOT A STEP BACK INTO IT.
	#
	# Its declared parent is still Concept of the Day (the onboarding order is
	# asserted elsewhere), but the student may not walk backwards into the
	# daily concept and see the introduction replayed. It has no Back control
	# by design, and Android Back must behave the same way: at the start of the
	# flow there is no valid previous screen, so the Router offers the exit
	# confirmation instead of inventing one.
	if here == SELECT_LAWS_PATH:
		return ""
	# Settings keeps its own field: the pause-menu return leg reads it directly.
	#
	# Settings is also the ONE screen whose Back may not be empty. It is a menu
	# opened from inside the game, so "no remembered origin" must not leave the
	# arrow doing nothing; it falls back to Choices, the hub every activity
	# already returns to. A remembered target that no longer loads is treated
	# exactly like an absent one.
	if here == SETTINGS_PATH:
		if _settings_return_path.is_empty() \
				or _settings_return_path == SETTINGS_PATH \
				or not _destination_is_loadable(_settings_return_path):
			return SETTINGS_FALLBACK_PATH
		return _settings_return_path
	if DYNAMIC_RETURN.has(here):
		var remembered: String = str(_dynamic_return.get(here, ""))
		# A stale target falls through to the declared parent rather than
		# cancelling the navigation in `goto` and stranding the learner.
		if not remembered.is_empty() and _destination_is_loadable(remembered):
			return remembered
	var parent: String = str(PARENT_OF.get(here, ""))
	if parent.is_empty():
		return ""
	if parent == CHOICES_PATH:
		# Inside a law the Choices screen is always THIS law and session's, never
		# another's - a dropped ?law= would otherwise drop the learner into the
		# First Law's activities from inside the Second.
		return choices_path()
	return parent

## The Law Hub is no longer in the navigation flow. The Choices screen is now
## the activity picker for the selected law, matching the index.html reference
## exactly: Select Laws -> Choices -> Activity.

func go_back(transition: String = "slide") -> bool:
	if _is_transitioning:
		# During a transition, queue one back navigation instead of restoring
		# origin/history multiple times from repeated taps or overlapping calls.
		if _pending_path.is_empty():
			var here: String = current_destination()
			var dest: String = back_destination()
			if dest.is_empty():
				return false
			if _destination_is_loadable(dest):
				_restore_origin(here)
			_pending_path = dest
			_pending_back = true
		return true
	var here: String = current_destination()
	var dest: String = back_destination()
	if dest.is_empty():
		return false
	# The visit is ending, so restore what this screen's origin was before it.
	# Done only when the destination can actually load, so a broken target
	# cannot consume the history and strand the learner on a dead arrow.
	if _destination_is_loadable(dest):
		_restore_origin(here)
	# `goto` defers when a transition is already running, so a Back pressed during
	# an incoming animation is honoured rather than swallowed - which is exactly
	# when a learner is most likely to hit it. The `is_back` flag stops the
	# arrival from being recorded as a fresh forward visit.
	await goto(dest, transition, true)
	return true

func can_go_back() -> bool:
	return not back_destination().is_empty()

## Clears the law-flow navigation state.
##
## The name is historical: there is no stack left to clear. It now means "the
## player has left every law", so the next entry into a law starts from a clean
## slate with no inherited law, session, or stale Settings return target.
func reset_history() -> void:
	clear_law_context()
	_settings_return_path = ""
	_dynamic_return.clear()
	_origin_history.clear()
	# A deferred navigation is part of the old state too. Leaving it queued after
	# a deliberate reset is how a law EXIT could be followed by a screen from the
	# flow that was already left.
	_pending_path = ""
	_pending_back = false

func clear_dynamic_return_for(scene_path: String) -> void:
	_dynamic_return.erase(scene_path.split("?")[0])

## True when the current screen is a root of the flow and has nowhere to go back
## to, so Back should offer the exit confirmation instead.
func at_global_root() -> bool:
	if current_screen == null or not is_instance_valid(current_screen):
		return true
	return back_destination().is_empty()

func current() -> Node:
	return current_screen

func show_popup(popup: CanvasLayer) -> void:
	# A modal takes over the interaction; nothing should keep talking underneath
	# it. `Popups` does the same at scaffold time, and this covers popups built
	# outside that helper.
	AudioManager.stop_speech("modal")
	_popup_layer.add_child(popup)

func close_popup(popup: CanvasLayer) -> void:
	if is_instance_valid(popup):
		popup.queue_free()

func _parse_query(path: String) -> Dictionary:
	var result: Dictionary = {}
	if not path.contains("?"):
		return result
	var query := path.split("?")[1]
	for pair in query.split("&"):
		var kv = pair.split("=")
		if kv.size() == 2:
			result[kv[0]] = kv[1]
	return result

## Maps a scene path to the background music state it should use.
func _apply_music_for(path: String) -> void:
	if not is_inside_tree():
		return
	var am: Node = get_node_or_null(^"/root/AudioManager")
	if am != null:
		am.call("play_music", AudioManager.state_for_path(path))

# ------------------------------------------------------- Android back

func handle_back() -> void:
	# Back is an interruption before it is anything else: a learner pressing it
	# while a definition is being read expects the reading to end, whether the
	# press then dismisses a dialog, leaves a page or leaves the screen.
	AudioManager.cancel_pending_speech("back")
	# 1. Dismiss the topmost popup.
	for i in range(_popup_layer.get_child_count() - 1, -1, -1):
		var p := _popup_layer.get_child(i)
		if is_instance_valid(p):
			p.queue_free()
			AudioManager.sfx("popup_close")
			return
	# 2. Screens with internal paging (Discussion) handle Back themselves, so
	# Android Back steps back a page instead of leaving the screen. This keeps
	# the system Back identical to the on-screen Back control (section 5).
	if current_screen != null and is_instance_valid(current_screen) \
			and current_screen.has_method("handle_android_back"):
		if bool(current_screen.call("handle_android_back")):
			return

	# 3. Go to the screen's declared/remembered parent. This is the same
	# hierarchy the on-screen back controls use, so visible Back and Android
	# Back always mirror each other.
	if can_go_back() and not at_global_root():
		AudioManager.sfx("back")
		go_back("slide")
		return
	# 4. At the root of the flow, ask before quitting.
	AudioManager.sfx("back")
	_confirm_exit()

## Debounce for system Back: the engine delivers one physical press on
## two channels (a KEY_BACK key event AND NOTIFICATION_WM_GO_BACK_REQUEST),
## and handle_back() must run exactly once per press.
var _last_back_request_msec: int = 0


func _request_back() -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_back_request_msec < 250:
		return
	_last_back_request_msec = now
	handle_back()


func _unhandled_input(event: InputEvent) -> void:
	# Android/system Back reaches the same handle_back() the on-screen Back
	# controls mirror (popup -> screen back -> parent -> exit confirm).
	# Without this consumption the ui_back action was dead wiring and the
	# system button fell through to the engine default.
	#
	# `ui_back` is bound to KEY_ESCAPE only, but Android's BACK button
	# arrives as Key::BACK (android_keys_utils.h), which matches neither
	# ui_back nor ui_cancel - so on device the press was never consumed,
	# the activity finished, and the app quit cleanly instead of opening
	# Pause (reproduced on a physical RMX2180: BACK in a simulation exited
	# the app). Accept the raw BACK keycode too, and the engine's
	# WM_GO_BACK_REQUEST notification in _notification below; whichever
	# channel lands first wins, the debounce absorbs the duplicate.
	if event.is_action_pressed("ui_back") or event.is_action_pressed("ui_cancel"):
		_request_back()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo \
				and (k.keycode == KEY_BACK or k.physical_keycode == KEY_BACK):
			_request_back()
			get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_request_back()
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		AudioManager.cancel_pending_speech("close_request")
		_confirm_exit()
	elif what == NOTIFICATION_EXIT_TREE:
		# `TextScale` keeps its listeners in a STATIC array, and every one of
		# them is a lambda created by a screen. Static state is torn down at
		# the very end of engine shutdown, after the GDScript language has
		# already been finished, so destroying those lambdas there is an
		# access violation (`0xC0000005`) on Windows - the process dies after
		# printing a perfectly good test summary. Nothing can need a text-size
		# listener once the tree is coming down, so drop them while the engine
		# is still whole.
		TextScale.clear_listeners()

func _confirm_exit() -> void:
	AudioManager.cancel_pending_speech("exit_confirm")
	var quit_cb := func() -> void:
		# Quit is the final interruption: stop the engine before the process
		# goes away, rather than relying on the audio driver to do it.
		AudioManager.stop_speech("quit")
		# A soft closing note, then the process ends - the dialog's confirm
		# does not need to be an alarm, and dying silently is worse.
		AudioManager.sfx("quit")
		var t: SceneTreeTimer = get_tree().create_timer(0.35)
		t.timeout.connect(func() -> void: get_tree().quit(), CONNECT_ONE_SHOT)
	var popup := Popups.confirm_dialog(
		Localization.t("exit_title"),
		# The reference wording, and the true one: this dialog quits the app
		# without touching the save, so it says so instead of asking a bare
		# "are you sure?".
		Localization.t("quit_confirm_desc"),
		Localization.t("quit"),
		quit_cb,
		Localization.t("cancel"),
		"quit",
		"coral"
	)
	# Tagged so `goto` can retire it when the screen that raised it is left.
	popup.set_meta("exit_confirm", true)
	show_popup(popup)

## Dismisses any exit confirmation still on the popup layer.
##
## Deliberately narrow: the simulation's reward popup is supposed to outlive its
## screen, so this only touches dialogs that have gone stale.
func _clear_exit_confirm() -> void:
	for i in range(_popup_layer.get_child_count() - 1, -1, -1):
		var p := _popup_layer.get_child(i)
		if is_instance_valid(p) and bool(p.get_meta("exit_confirm", false)):
			p.queue_free()
