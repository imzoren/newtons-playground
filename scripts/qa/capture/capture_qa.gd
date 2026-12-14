extends Node

## Runtime QA capture harness.
##   godot --path <project> --capture-qa
##
## Boots the real app with no scene stubbing, lets the genuine
## Splash -> Loading -> Opening flow run, then captures every screen at all
## four supported landscape resolutions. Motion, audio and text scaling are
## exercised through the real code paths.

const RESOLUTIONS := [
	Vector2i(1280, 720),
	Vector2i(1024, 600),
	Vector2i(960, 540),
	Vector2i(800, 480),
]

## [number, name, scene, state]
## state "" = as-is, otherwise a per-screen interaction applied before capture.
const SHOTS := [
	["01", "splash", "res://scenes/splash/splash.tscn", ""],
	["02", "opening", "res://scenes/opening/opening.tscn", ""],
	["03", "studentinfo", "res://scenes/student_info/student_info.tscn", ""],
	["03b", "studentinfo_error", "res://scenes/student_info/student_info.tscn", "empty_name"],
	["03c", "studentinfo_filled", "res://scenes/student_info/student_info.tscn", "filled"],
	["05", "lawselect", "res://scenes/law_select/law_select.tscn", ""],
	# Law Hub was replaced by the Concept of the Day, Choices and the Simulation
	# Hub. The three per-law world captures it used to provide are replaced by one
	# capture per replacement screen, plus a capture of all three labs.
	["06", "conceptday", "res://scenes/concept_day/concept_day.tscn", "concept_day"],
	# Session selection is the screen a learner uses to choose WHICH lesson of a
	# law to open, and it had no screenshot at all.
	["07", "sessionselect", "res://scenes/session_select/session_select.tscn", "law_first"],


	["08", "choices", "res://scenes/choices/choices.tscn", ""],
	["08b", "lawhub_first", "res://scenes/law_hub/law_hub.tscn", "law_first"],
	["08c", "lawhub_third_quiz_pick", "res://scenes/law_hub/law_hub.tscn", "third_quiz_pick"],

	["09", "definitions", "res://scenes/definitions/definitions.tscn", "law_first"],
	["11", "quiz", "res://scenes/quiz/quiz.tscn", "law_first"],
	["11b", "quiz_correct", "res://scenes/quiz/quiz.tscn", "answer"],
	["11c", "quiz_feedback", "res://scenes/quiz/quiz.tscn", "answer_2"],
	["12", "quizresults", "res://scenes/quiz_results/quiz_results.tscn",
		"law_first_quiz_result"],
	["13", "wronganswers", "res://scenes/wrong_answers/wrong_answers.tscn", ""],
	["14", "discussion", "res://scenes/discussion/discussion.tscn", "law_second"],
	# Multi-page discussion: every guided page must be captured (section 49).
	["14b", "discussion_p1", "res://scenes/discussion/discussion.tscn", "disc_page_0"],
	["14c", "discussion_p2", "res://scenes/discussion/discussion.tscn", "disc_page_1"],
	["14d", "discussion_p3", "res://scenes/discussion/discussion.tscn", "disc_page_2"],
	["14e", "discussion_p4", "res://scenes/discussion/discussion.tscn", "disc_page_3"],
	["14f", "discussion_p5", "res://scenes/discussion/discussion.tscn", "disc_page_4"],
	# Third Law Discussion: the bus tire and road problem, all five pages.
	["14g", "third_discussion_p1", "res://scenes/discussion/discussion.tscn", "third_disc_page_0"],
	["14h", "third_discussion_p2", "res://scenes/discussion/discussion.tscn", "third_disc_page_1"],
	["14i", "third_discussion_p3", "res://scenes/discussion/discussion.tscn", "third_disc_page_2"],
	["14j", "third_discussion_p4", "res://scenes/discussion/discussion.tscn", "third_disc_page_3"],
	["14k", "third_discussion_p5", "res://scenes/discussion/discussion.tscn", "third_disc_page_4"],
	# Second Law Discussion: the cart, force and mass problem, all five pages.
	# `14`..`14f` only ever showed page 1 of this law, so its four remaining
	# guided pages had no screenshot coverage at all.
	["14l", "second_discussion_p1", "res://scenes/discussion/discussion.tscn", "second_disc_page_0"],
	["14m", "second_discussion_p2", "res://scenes/discussion/discussion.tscn", "second_disc_page_1"],
	["14n", "second_discussion_p3", "res://scenes/discussion/discussion.tscn", "second_disc_page_2"],
	["14o", "second_discussion_p4", "res://scenes/discussion/discussion.tscn", "second_disc_page_3"],
	["14p", "second_discussion_p5", "res://scenes/discussion/discussion.tscn", "second_disc_page_4"],
	["16", "simfirst", "res://scenes/sim_first/sim_first.tscn", "law_first"],
	["16b", "simfirst_running", "res://scenes/sim_first/sim_first.tscn", "first_running"],
	["17", "simsecond", "res://scenes/sim_second/sim_second.tscn", "law_second"],
	["17b", "simsecond_holding", "res://scenes/sim_second/sim_second.tscn", "second_holding"],
	["18", "simthird", "res://scenes/sim_third/sim_third.tscn", "law_third"],
	# The same lab after RELEASE, which is the only state in which the spring, the
	# two force arrows and the differing speeds are on screen at all. Capturing the
	# idle lab alone would show two carts doing nothing.
	["18b", "simthird_released", "res://scenes/sim_third/sim_third.tscn",
		"third_release"],
	# The sessions 6/7/8 comprehension lab, and the design's playgrounds. Both
	# were built after this harness was written, so neither had any visual
	# coverage at all.
	["18c", "simlab_session8", "res://scenes/sim_lab/sim_lab.tscn",
		"lab_session8"],
	# The same lab under load. The 3D arrows are only visible once the
	# interaction runs, so the idle capture alone cannot show the requirement
	# the session is about.
	["18c2", "simlab_session8_running", "res://scenes/sim_lab/sim_lab.tscn",
		"lab_session8_running"],
	["18d", "playground_second", "res://scenes/sim_playground/sim_playground.tscn",
		"play_second"],
	["18e", "playground_coin", "res://scenes/sim_playground/sim_playground.tscn",
		"play_coin"],
	["19", "progress", "res://scenes/progress/progress.tscn", ""],
	["20", "badges", "res://scenes/badges/badges.tscn", ""],
	# The SEE BADGE boards, one earned and one locked. Both are opened from the
	# real tile, so the capture proves the tile press works as well as the board
	# it opens.
	["20b", "badge_detail_earned", "res://scenes/badges/badges.tscn",
		"see_badge_earned"],
	["20c", "badge_detail_locked", "res://scenes/badges/badges.tscn",
		"see_badge_locked"],
	["21", "settings", "res://scenes/settings/settings.tscn", ""],
	["21b", "settings_large_text", "res://scenes/settings/settings.tscn", "text_large"],
	["21c", "settings_small_text", "res://scenes/settings/settings.tscn", "text_small"],
	# Extra Large was never captured, so the largest text setting had no visual
	# evidence at all - and it is the setting a learner who needs it will pick.
	["21e", "settings_xlarge_text", "res://scenes/settings/settings.tscn", "text_xlarge"],
	# A reading screen at Large and Extra Large, next to the Normal capture in
	# `09_definitions`, so the size steps can be compared side by side.
	["09b", "definitions_large_text", "res://scenes/definitions/definitions.tscn", "law_first_large"],
	["09c", "definitions_xlarge_text", "res://scenes/definitions/definitions.tscn", "law_first_xlarge"],
	["06b", "home_welcome_popup", "res://scenes/law_select/law_select.tscn", "popup_welcome"],
	["06c", "badge_unlock_popup", "res://scenes/law_select/law_select.tscn", "popup_badge"],
	["06d", "confirm_dialog", "res://scenes/law_select/law_select.tscn", "popup_confirm"],
	["06e", "pause_popup", "res://scenes/law_select/law_select.tscn", "popup_pause"],
	["06f", "complete_popup", "res://scenes/law_select/law_select.tscn", "popup_complete"],
	["06g", "unlock_popup", "res://scenes/law_select/law_select.tscn", "popup_unlock"],
	["06h", "locked_popup", "res://scenes/law_select/law_select.tscn", "popup_locked"],
	["06i", "help_popup", "res://scenes/law_select/law_select.tscn", "popup_info"],
	["21d", "student_profile", "res://scenes/student_profile/student_profile.tscn", ""],
	["26", "quiz_tagalog", "res://scenes/quiz/quiz.tscn", "lang_tl"],
	["27", "choices_tagalog", "res://scenes/choices/choices.tscn", "law_tl"],
	["27b", "lawhub_tagalog", "res://scenes/law_hub/law_hub.tscn", "law_tl"],
	["22", "loading", "res://scenes/components/loading_screen.tscn", "loading_run"],
]

var _dir: String = "res://screenshots"
var _written: int = 0
var _fails: Array[String] = []
var _started: bool = false
## Guided page the discussion screen is jumped to for a capture.
var _disc_page: int = 0
## Optional --only=<substring> filter for fast single-screen iteration.
var _only: String = ""

func _ready() -> void:
	if "--capture-qa" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)
	for arg in OS.get_cmdline_args():
		if str(arg).begins_with("--only="):
			_only = str(arg).substr(7)

func _process(_d: float) -> void:
	if _started:
		return
	_started = true
	_run.call_deferred()

func _fail(s: String) -> void:
	_fails.append(s)
	print("  FAIL  " + s)

func _run() -> void:
	print("\n=== RUNTIME QA CAPTURE ===")
	var out_root: String = ProjectSettings.globalize_path(_dir)
	DirAccess.make_dir_recursive_absolute(out_root)

	_seed_profile()

	# 1. Real boot flow, no stubbing.
	print("boot flow: Splash -> Loading -> Opening ...")
	print("  splash active: %s" % await _await_screen("splash", 10.0))
	# The splash hands over to Opening only after the loading gate finishes its
	# first-run work. 5.2 s was shorter than that on this machine, so the harness
	# reported a boot failure on a perfectly healthy build. Give the real flow
	# the time it actually needs.
	await get_tree().create_timer(9.0).timeout
	var reached: bool = _is_screen("opening")
	print("  reached Opening: %s" % reached)
	if not reached:
		_fail("boot flow did not reach Opening")

	# 2. Capture every screen at every resolution.
	for res in RESOLUTIONS:
		print("--- capture %dx%d ---" % [res.x, res.y])
		DisplayServer.window_set_size(res)
		get_tree().root.size = res
		# The OS applies a window resize asynchronously. Capturing straight
		# after it reads a render target the graphics driver has not finished
		# re-allocating, and the saved PNG contains the previous frame (at the
		# previous scale) blended under the new one - the "ghosted" text that
		# made a correct screen look like it had duplicate labels.
		await get_tree().create_timer(0.2).timeout
		await get_tree().process_frame
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		for shot in SHOTS:
			# --only=<substring> captures a subset, for fast visual iteration.
			if _only != "" and not str(shot[1]).contains(_only):
				continue
			await _capture(str(shot[0]), str(shot[1]), str(shot[2]), str(shot[3]), Vector2(res))

	print("screenshots written: %d" % _written)
	print("failures: %d" % _fails.size())
	print("=== CAPTURE DONE ===")
	get_tree().quit(0 if _fails.is_empty() else 1)

# ---------------------------------------------------------------- boot flow

## Populates save state so Home / Progress / Badges render real content
## rather than empty placeholders in the captures.
##
## Starts from a clean reset so captures are deterministic: without it the
## harness inherits the developer's saved progression (all laws unlocked, so
## the Law Select padlocks would never render).
func _seed_profile() -> void:
	GameState.reset_progress()
	GameState.create_profile("Zoren", "9 - Mercury", "9")
	GameState.add_xp(240)
	GameState.complete_simulation("first")
	GameState.record_quiz(1, 80, false)
	GameState.grant_badge("first_step")
	GameState.grant_badge("force_finder")
	GameState.mark_word_of_day("velocity")
	GameState.mark_discussion(1)
	# Law Select reference state: only the first law unlocked, the rest
	# padlocked. reset_progress() already sets this, but state it explicitly
	# so the captures do not drift if seeding changes.
	GameState.set_unlocked_laws(["first"])

func _await_screen(frag: String, seconds: float) -> bool:
	var waited := 0.0
	while waited < seconds:
		if _is_screen(frag):
			return true
		await get_tree().process_frame
		waited += 0.03
	return false

func _is_screen(frag: String) -> bool:
	var cs: Node = Router.current_screen
	return is_instance_valid(cs) and str(cs.scene_file_path).contains(frag)

# ---------------------------------------------------------------- capture

func _capture(num: String, shot: String, path: String, state: String, view: Vector2) -> void:
	_clear_screen()

	# Text size and language must be set *before* the scene builds, because the
	# scene reads them as it creates its labels.
	#
	# Law context likewise has to be set first: Law Hub and every activity
	# screen resolve their law from Router.nav_params at _ready().
	match state:
		"text_large", "law_first_large":
			TextScale.apply("large")
		"text_small":
			TextScale.apply("small")
		"text_xlarge", "law_first_xlarge":
			TextScale.apply("xlarge")
		"lang_tl", "law_tl":
			Localization.set_language("tl")
		# Results reads its numbers from `Router.last_quiz_data`, which the quiz
		# writes on finish. Nothing seeded it, so the QA shot of this screen had
		# every total at 0 - which also meant the screen's count-up animation had
		# nothing to count and could never be reviewed from a screenshot.
		"law_first":
			Router.nav_params = {"law": "first"}
			GameState.set_current_law("first")
		# The Concept of the Day is a fresh-student screen, so it is captured with
		# no law in context; choosing a law for it would be meaningless.
		"concept_day":
			GameState.clear_current_law()
			Router.nav_params = {}
		# Choices carries BOTH a law and a session, and switching session is one
		# of the things this screen has to show, so all three are captured.
		"law_second":
			Router.nav_params = {"law": "second", "session": 1}
			GameState.set_current_law("second")
		"law_third":
			Router.nav_params = {"law": "third", "session": 1}
			GameState.set_current_law("third")
		# The session 8 comprehension lab needs session 8, not session 1: the
		# screen picks its scenario set from the session.
		"lab_session8", "lab_session8_running":
			Router.nav_params = {"law": "third", "session": 8}
			GameState.set_current_law("third")
			GameState.set_current_session(8)
		"play_second":
			Router.nav_params = {"lab": "second", "session": 3}
			GameState.set_current_law("second")
			GameState.set_current_session(3)
		"play_coin":
			Router.nav_params = {"lab": "first", "session": 1}
			GameState.set_current_law("first")
			GameState.set_current_session(1)
		"sim_hub":
			Router.nav_params = {}
		# Releases the Third Law spring and lets the carts actually separate, so
		# the capture shows the coil under load and both force arrows drawn. The
		# idle lab would show two carts and an empty road.
		"first_running":
			Router.nav_params = {"law": "first", "session": 1}
			GameState.set_current_law("first")
		"second_holding":
			Router.nav_params = {"law": "second", "session": 4}
			GameState.set_current_law("second")
		"third_release":
			Router.nav_params = {"law": "third", "session": 1}
			GameState.set_current_law("third")
		# A finished quiz, for the Results screen. Results reads its numbers from
		# `Router.nav_params` in `_ready`, and nothing else populates that here.
		"law_first_quiz_result":
			Router.nav_params = {
				"law": "first", "total": 5, "correct": 4, "points": 40,
				"pct": 80, "perfect": "false",
			}
			GameState.set_current_law("first")
		"law_tl":
			Router.nav_params = {"law": "first"}
			GameState.set_current_law("first")
		"disc_page_0", "disc_page_1", "disc_page_2", "disc_page_3", "disc_page_4":
			Router.nav_params = {"law": "first"}
			GameState.set_current_law("first")
			_disc_page = int(str(state).right(1))
		# The Third Law's bus-and-road problem. Needs the law AND the page in one
		# state, because the Discussion now picks its problem from the law: a
		# bare `disc_page_N` captures the First Law's content, so the Third Law
		# pages would never appear in a screenshot review.
		"third_disc_page_0", "third_disc_page_1", "third_disc_page_2", \
		"third_disc_page_3", "third_disc_page_4":
			Router.nav_params = {"law": "third"}
			GameState.set_current_law("third")
			_disc_page = int(str(state).right(1))
		# The Second Law's cart problem, same reason as the Third Law's above.
		"second_disc_page_0", "second_disc_page_1", "second_disc_page_2", \
		"second_disc_page_3", "second_disc_page_4":
			Router.nav_params = {"law": "second"}
			GameState.set_current_law("second")
			_disc_page = int(str(state).right(1))

	# Layer 80 sits below the Router popup layer (90) and the loading gate
	# (150), so captured popups and overlays still draw above the screen.
	var host := CanvasLayer.new()
	host.layer = 80
	add_child(host)
	var inst: Node = load(path).instantiate()
	# Applied BEFORE the node enters the tree. This harness instantiates scenes
	# directly rather than through `Router.goto`, so nothing else populates
	# `Router.nav_params`, and a screen that reads its data in `_ready` - Results
	# reads total / points / correct / pct from there - would find nothing. The
	# same ordering matters for `Localization.set_language` and `TextScale`,
	# which the scene also reads as it builds its labels.
	await _apply_state(state, inst)
	host.add_child(inst)
	Router.current_screen = inst
	await get_tree().process_frame
	await get_tree().process_frame

	# Opening gates its START button behind an entrance tween.
	if shot == "opening":
		await get_tree().create_timer(3.9).timeout
	else:
		await get_tree().create_timer(0.75).timeout

	# Interactions that need a BUILT screen.
	#
	# These cannot live in `_apply_state`, because that runs before the node
	# enters the tree and therefore before `_ready` has built any panels or
	# buttons. A press attempted there finds no buttons at all and silently does
	# nothing - which is how the Third Law's "after RELEASE" capture shipped a
	# picture of an idle lab with both force arrows at zero, looking like a
	# physics fault instead of a harness fault.
	await _apply_built_state(state, inst)

	# Jump the discussion screen to the requested guided page.
	if state.begins_with("disc_page_") or state.begins_with("third_disc_page_") \
			or state.begins_with("second_disc_page_"):
		if inst.has_method("goto_page"):
			inst.call("goto_page", _disc_page)
			# Long enough for the slowest sequential reveal on any page to finish.
			await get_tree().create_timer(1.4).timeout

	await get_tree().process_frame
	await get_tree().process_frame
	# The viewport texture is only guaranteed to hold THIS frame once the
	# renderer has finished drawing it. Without this the capture can return the
	# previous frame's image.
	await RenderingServer.frame_post_draw

	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		_fail("%s: viewport returned no image" % shot)
	else:
		var fname := "%s_%s_%dx%d.png" % [num, shot, int(view.x), int(view.y)]
		var err: int = img.save_png(ProjectSettings.globalize_path(_dir).path_join(fname))
		if err != OK:
			_fail("%s: save_png error %d" % [shot, err])
		else:
			_written += 1

	# Restore shared preferences so the next capture is unaffected.
	match state:
		"text_large", "text_small", "text_xlarge", \
		"law_first_large", "law_first_xlarge":
			TextScale.apply("medium")
		"lang_tl", "law_tl":
			Localization.set_language("en")
		"law_first", "law_first_large", "law_first_xlarge", \
		"law_second", "law_third", "lab_session8", \
		"lab_session8_running", "play_second", "play_coin":
			Router.nav_params = {}
			GameState.clear_current_law()

	_clear_screen()
	host.queue_free()
	await get_tree().process_frame

func _clear_screen() -> void:
	# Drop any popup left open by the previous capture.
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl != null and is_instance_valid(pl):
		for c in pl.get_children():
			c.queue_free()
	var cs: Node = Router.current_screen
	if cs != null and is_instance_valid(cs):
		cs.free()
	Router.current_screen = null

## Seeds what a screen reads WHILE IT IS BUILDING. Runs before the node enters
## the tree, so it must not press anything: no panels or buttons exist yet.
func _apply_state(state: String, inst: Node) -> void:
	match state:
		"text_large", "law_first_large":
			TextScale.apply("large")
		"text_small":
			TextScale.apply("small")
		"text_xlarge", "law_first_xlarge":
			TextScale.apply("xlarge")
		"lang_tl", "law_tl":
			Localization.set_language("tl")
		# Results reads its numbers from `Router.nav_params` in `_ready`, and
		# nothing else populates that here.
		"law_first_quiz_result":
			Router.nav_params = {
				"law": "first", "total": 5, "correct": 4, "points": 40,
				"pct": 80, "perfect": "false",
			}
			GameState.set_current_law("first")
		"law_first", "law_first_large", "law_first_xlarge":
			Router.nav_params = {"law": "first", "session": 1}
			GameState.set_current_law("first")
		# The Concept of the Day is a fresh-student screen, so it is captured with
		# no law in context; choosing a law for it would be meaningless.
		"concept_day":
			GameState.clear_current_law()
			Router.nav_params = {}
		# Choices carries BOTH a law and a session, and switching session is one
		# of the things this screen has to show, so all three are captured.
		"law_second":
			Router.nav_params = {"law": "second", "session": 1}
			GameState.set_current_law("second")
		"law_third":
			Router.nav_params = {"law": "third", "session": 1}
			GameState.set_current_law("third")
		"sim_hub":
			Router.nav_params = {}
		# The Law Hub with a chosen approach highlighted, so a review can see that
		# picking a mode on Choices actually marks a card here. If that mark
		# silently stopped appearing, no other shot would reveal it.
		"third_quiz_pick":
			Router.nav_params = {"law": "third", "session": 5}
			GameState.set_current_law("third")
			GameState.set_learning_mode(ContentDB.ACTIVITY_QUIZ)
		"third_release":
			Router.nav_params = {"law": "third", "session": 1}
			GameState.set_current_law("third")
		"disc_page_0", "disc_page_1", "disc_page_2", "disc_page_3", "disc_page_4":
			Router.nav_params = {"law": "first", "session": 1}
			GameState.set_current_law("first")
			_disc_page = int(str(state).right(1))
		# The Third Law's problem. Needs the law AND the page in one state,
		# because the Discussion now picks its problem from the session: a bare
		# `disc_page_N` captures the First Law's content, so the Third Law pages
		# would never appear in a screenshot review.
		"third_disc_page_0", "third_disc_page_1", "third_disc_page_2", \
		"third_disc_page_3", "third_disc_page_4":
			Router.nav_params = {"law": "third", "session": 5}
			GameState.set_current_law("third")
			_disc_page = int(str(state).right(1))
		"second_disc_page_0", "second_disc_page_1", "second_disc_page_2", \
		"second_disc_page_3", "second_disc_page_4":
			Router.nav_params = {"law": "second", "session": 3}
			GameState.set_current_law("second")
			_disc_page = int(str(state).right(1))

## Presses a control on a screen that has finished building.
##
## Separate from `_apply_state` and called strictly after the node is in the tree
## and the frames have settled, because every one of these needs buttons that only
## exist once `_ready` has run. See the call site for what happens when they are
## folded into the other order.
func _apply_built_state(state: String, inst: Node) -> void:
	match state:
		"play_coin":
			# Show the coupled experiment, not the family's first variant.
			var coin_variants: Array = inst.get("_variants") as Array
			if coin_variants != null:
				for i in coin_variants.size():
					if str((coin_variants[i] as Dictionary).get("id", "")) == "coin_drop":
						inst.call("_on_variant_selected", i)
						break
			await get_tree().create_timer(0.4).timeout
		"empty_name":
			# Press SUBMIT with no name: red invalid field + error message.
			# It has to be the button's own localised label - the old literal
			# "CONTINUE" stopped matching when the form's action became
			# "START LEARNING", so this shot silently captured the resting
			# screen and never showed the validation state it exists for.
			_press_by_text(inst, Localization.t("submit_profile"))
			await get_tree().create_timer(0.5).timeout
		"filled":
			await _fill_fields(inst)
			await get_tree().create_timer(0.4).timeout
		"first_running":
			# Press the shared transport START and catch the footer word as
			# RUNNING with the plate disabled, and the bus in motion.
			_press_by_text(inst, Localization.t("start_sim"))
			await get_tree().create_timer(0.6).timeout
		"second_holding":
			# Hold the body PUSH plate down so the footer word stays RUNNING
			# while the carts actually accelerate. `button_pressed` alone does
			# not fire `button_down`, so emit it, keep it held via the flag the
			# plate writes, and let go only after the shot.
			var push_btns: Array[Button] = []
			_collect(inst, push_btns)
			for b in push_btns:
				if b.text == Localization.t("push_hold"):
					b.button_down.emit()
					break
			await get_tree().create_timer(0.6).timeout
		"lab_session8_running":
			# Press START and catch the 3D laboratory while the action and
			# reaction arrows are both on screen.
			_press_by_text(inst, Localization.t("start_sim"))
			await get_tree().create_timer(0.35).timeout
		"third_release":
			# Let the spring go and catch it mid-push.
			#
			# The timing is the whole difficulty here. The spring is loaded only
			# while the carts are closer together than its rest length, and on this
			# lab that lasts about a third of a second: measured, the gap goes from
			# 1.15 m seated to 1.40 m slack in roughly 0.30 s. A capture at 0.55 s -
			# which was the first attempt - therefore photographs a spring that has
			# already finished, with the carts coasting apart, both force arrows at
			# zero, and the one thing this shot exists to show missing.
			_press_by_text(inst, Localization.t("release"))
			await get_tree().create_timer(0.18).timeout
		"answer":
			# Tap the genuinely correct choice so the green + XP path is shown.
			#
			# Read from the quiz's own `_shown`, which carries the shuffle the
			# screen actually dealt. `ContentDB.question()` returns the UNSHUFFLED
			# key, so tapping `correct` from there was a coin flip - and this shot
			# kept coming back as NOT QUITE! instead of CORRECT!.
			var btns := _answer_buttons(inst)
			if not btns.is_empty():
				btns[clampi(_shown_correct(inst), 0, btns.size() - 1)].pressed.emit()
			await get_tree().create_timer(0.9).timeout
		"answer_2":
			# Deliberately tap a wrong choice to capture the red feedback path.
			var b2 := _answer_buttons(inst)
			if b2.size() >= 2:
				var bad: int = (clampi(_shown_correct(inst), 0, b2.size() - 1) + 1) % b2.size()
				b2[bad].pressed.emit()
			await get_tree().create_timer(0.9).timeout
		"popup_welcome":
			Router.show_popup(Popups.welcome_popup(true, GameState.student_name))
			await get_tree().create_timer(0.9).timeout
		"popup_badge":
			Router.show_popup(Popups.badge_popup(ContentDB.BADGES[0]))
			await get_tree().create_timer(0.9).timeout
		"see_badge_earned", "see_badge_locked":
			# Press the real tile, not the popup builder: a capture that skips the
			# tile would still look right after the tile's wiring broke.
			var want_locked: bool = state == "see_badge_locked"
			var tiles: Array[Control] = []
			_collect_tiles(inst, tiles)
			for tile in tiles:
				var id: String = str(tile.name).trim_prefix("BadgeTile_")
				var earned: bool = id in GameState.unlocked_badges
				if earned == want_locked:
					continue
				var hit := tile.get_node_or_null("SeeBadgeButton") as Button
				if hit != null:
					hit.pressed.emit()
					break
			await get_tree().create_timer(0.9).timeout
		"popup_confirm":
			Router.show_popup(Popups.confirm_dialog(
				Localization.t("confirm_reset"),
				Localization.t("confirm_reset_desc"),
				Localization.t("reset"), Callable(),
				Localization.t("cancel"), "reset", "coral"))
			await get_tree().create_timer(0.9).timeout
		"popup_pause":
			var pause := PauseMenu.new()
			pause.context_line = "FIRST LAW OF MOTION"
			inst.add_child(pause)
			pause.open()
			await get_tree().create_timer(0.9).timeout
		"popup_complete":
			Router.show_popup(Popups.session_complete_popup(
				1, ContentDB.session_title(1), "19 / 20", 95, 12, 2, false,
				Callable(), Callable()))
			await get_tree().create_timer(0.9).timeout
		"popup_unlock":
			Router.show_popup(Popups.session_complete_popup(
				4, ContentDB.session_title(4), "9 / 10", 90, 10, 5, false,
				Callable(), Callable(), "second", 0))
			await get_tree().create_timer(0.9).timeout
		"popup_locked":
			Popups.locked_notice(Localization.tf3("unlock_needs_sessions", 2, 1, 2))
			await get_tree().create_timer(0.6).timeout
		"popup_info":
			Router.show_popup(Popups.info_dialog(
				Localization.t("term_help"),
				"A-Z - All terms\nBy category - Browse by topic\nFavorites - Your saved terms\nExamples - See the term in a sentence",
				Localization.t("got_it"), "definitions", "blue"))
			await get_tree().create_timer(0.9).timeout
		"loading_run":
			var ls: Control = inst
			ls.play(func() -> void: pass, 5.0)
			await get_tree().create_timer(0.55).timeout

## The index of the tile that is actually correct on the quiz as dealt, or 0.
func _shown_correct(inst: Node) -> int:
	var shown: Variant = inst.get("_shown")
	if shown is Dictionary:
		return int((shown as Dictionary).get("correct", 0))
	return 0

func _answer_buttons(inst: Node) -> Array[Button]:
	# Quiz answer tiles read "A)  ...", "B)  ...".
	var out: Array[Button] = []
	_collect(inst, out)
	var answers: Array[Button] = []
	for b in out:
		if b.text.begins_with("A)") or b.text.begins_with("B)") \
				or b.text.begins_with("C)") or b.text.begins_with("D)"):
			answers.append(b)
	return answers

func _press_by_text(inst: Node, want: String) -> void:
	var all: Array[Button] = []
	_collect(inst, all)
	for b in all:
		if b.text.contains(want):
			b.pressed.emit()
			return

func _fill_fields(inst: Node) -> void:
	var fields: Array[LineEdit] = []
	_collect_fields(inst, fields)
	if fields.size() > 0:
		fields[0].text = "Zoren"
		fields[0].text_changed.emit("Zoren")
	if fields.size() > 1:
		fields[1].text = "9 - Mercury"
		fields[1].text_changed.emit("9 - Mercury")

## Every badge tile on the screen, in board order.
func _collect_tiles(node: Node, out: Array[Control]) -> void:
	if node is Control and str(node.name).begins_with("BadgeTile_"):
		out.append(node as Control)
		return
	for c in node.get_children():
		_collect_tiles(c, out)

func _collect(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_collect(c, out)

func _collect_fields(node: Node, out: Array[LineEdit]) -> void:
	if node is LineEdit:
		out.append(node as LineEdit)
	for c in node.get_children():
		_collect_fields(c, out)
