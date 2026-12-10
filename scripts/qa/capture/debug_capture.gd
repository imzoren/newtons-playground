extends Node

var _size: Vector2 = Vector2(1280, 720)
var _delay: float = 2.0
var _dir: String = "res://screenshots"
var _prefix: String = "shot"
var _scene: String = ""
var _captures: Array[float] = []
var _start_time: float = 0.0
var _index: int = 0
## How far down the page to scroll before the shot, in pixels.
##
## A page that scrolls holds content below the fold - the official worked
## examples and sample problems are most of the lecture page - and a capture
## of the top of the page says nothing about them.
var _scroll: float = 0.0
var _scrolled: bool = false
## How many sessions to mark complete before the shot, in session order.
##
## A capture harness runs under `SaveStore.begin_isolated()`/`GameState.
## begin_isolated()`, so this seeds memory only - the developer's own save is
## never touched. `-1` leaves progress alone. Used to photograph the completed
## and current states of a level map, not just a fresh install.
var _complete_seed: int = -1
## Question id to open the real Progress Check at, e.g. `s2q9`.
##
## The quiz resolves its session from the route and its content from
## `ContentDB`, so a capture names a question and this harness seeds enough
## progress to reach it legitimately, then selects that index.
var _question_id: String = ""
## Play the question's demonstration before the shot.
var _demo: bool = false
## Set once the quiz has been pointed at `_question_id`.
var _question_ready: bool = false
## Seed a complete local student profile before the shot. Used to photograph the
## Settings profile card and the Student Profile editor; runs under the harness
## isolation, so no real profile is created or cleared.
var _seed_profile: bool = false
## Student name to give the seeded profile. A long name is a layout case, so the
## capture has to be able to ask for one without editing the harness.
var _profile_name: String = "Ana Cruz"
## Seed every badge the app can legitimately award, through the real calls.
##
## The badge board's "earned" and "locked" halves both have to be photographed,
## and an all-earned board is only honest if it was reached the way a learner
## reaches it: create a profile, see the concept of the day, finish every
## session, and score one perfect paper. No badge is appended to the list here.
var _all_badges: bool = false
## UI language to install before the scene opens (`en` / `tl`).
##
## The language is a live app setting, so a capture of the Tagalog state has to
## be the real Localization state the learner would see, not English labels with
## translated strings pasted in afterwards.
var _lang: String = ""
## Text-size step to install before the scene opens (`small` / `normal` /
## `large` / `xlarge`). Same reasoning: TextScale is a live global.
var _scale: String = ""
## Toggle animation support before loading the scene. Capture-only switch for
## audits that need a static frame.
var _animations: String = ""
## Vocabulary tab to open after the scene loads (0 A-Z, 1 Topics, 2 Favorites).
var _tab: int = -1
## Text to type into the Vocabulary search box after the scene loads.
var _search: String = ""
## Term id to star before the scene loads, so the Favorites tab has content.
var _favorite: String = ""
## Set once the post-load screen state (tab / search) has been applied.
## Stored as the instance id of the scene it was applied to: `change_scene_to_file`
## is deferred and the splash can install a scene of its own first, so a plain
## boolean would mark the wrong instance and the real screen would never be
## filtered.
var _state_scene_id: int = 0
## Set once the pointer has been parked in a corner before the shot.
##
## A tooltip follows the OS pointer. If the pointer happens to rest on a badge
## tile when the shutter opens, the tooltip is baked into the screenshot and
## covers whatever is under it. Parking the pointer first photographs the screen
## the learner sees when they are not hovering anything.
var _mouse_parked: bool = false
## Final answer simulation hooks for feedback captures. These are data only:
## callers choose how many prior discussions to seed and whether to pick the
## correct or an incorrect choice.
var _discuss_seed: int = -1
var _answer_mode: String = ""
var _answer_done: bool = false
## Button to press after the scene loads, for animation captures.
##
## The Concept of the Day's rope-snap sequence is the screen's signature
## behaviour, and a static shot cannot show it. This presses the real control
## after `--capture-press-at` seconds, so the frames are of the real sequence.
var _press_text: String = ""
var _press_at: float = -1.0
var _pressed: bool = false

func _ready() -> void:
	var args := OS.get_cmdline_args()
	var has_capture := false
	for i in args.size():
		var a: String = args[i]
		if a == "--capture-size" and i + 1 < args.size():
			var parts = args[i + 1].split("x")
			_size = Vector2(int(parts[0]), int(parts[1]))
			has_capture = true
		elif a == "--capture-delay" and i + 1 < args.size():
			_delay = float(args[i + 1])
			has_capture = true
		elif a == "--capture-dir" and i + 1 < args.size():
			_dir = args[i + 1]
			has_capture = true
		elif a == "--capture-prefix" and i + 1 < args.size():
			_prefix = args[i + 1]
			has_capture = true
		elif a == "--capture-scene" and i + 1 < args.size():
			_scene = args[i + 1]
			has_capture = true
		elif a == "--capture-scroll" and i + 1 < args.size():
			_scroll = float(args[i + 1])
			has_capture = true
		elif a == "--capture-times" and i + 1 < args.size():
			for t in args[i + 1].split(","):
				_captures.append(float(t))
			has_capture = true
		elif a == "--capture-complete" and i + 1 < args.size():
			_complete_seed = int(args[i + 1])
			has_capture = true
		elif a == "--capture-question" and i + 1 < args.size():
			_question_id = str(args[i + 1])
			has_capture = true
		elif a == "--capture-demo":
			_demo = true
			has_capture = true
		elif a == "--capture-profile":
			_seed_profile = true
			has_capture = true
		elif a == "--capture-name" and i + 1 < args.size():
			_profile_name = str(args[i + 1])
			_seed_profile = true
			has_capture = true
		elif a == "--capture-all-badges":
			_all_badges = true
			_seed_profile = true
			has_capture = true
		elif a == "--capture-lang" and i + 1 < args.size():
			_lang = str(args[i + 1])
			has_capture = true
		elif a == "--capture-scale" and i + 1 < args.size():
			_scale = str(args[i + 1])
			has_capture = true
		elif a == "--capture-animations" and i + 1 < args.size():
			_animations = str(args[i + 1]).to_lower()
			has_capture = true
		elif a == "--capture-answer" and i + 1 < args.size():
			_answer_mode = str(args[i + 1]).to_lower()
			has_capture = true
		elif a == "--capture-discuss" and i + 1 < args.size():
			_discuss_seed = int(args[i + 1])
			has_capture = true
		elif a == "--capture-tab" and i + 1 < args.size():
			_tab = int(args[i + 1])
			has_capture = true
		elif a == "--capture-search" and i + 1 < args.size():
			_search = str(args[i + 1])
			has_capture = true
		elif a == "--capture-favorite" and i + 1 < args.size():
			_favorite = str(args[i + 1])
			has_capture = true
		elif a == "--capture-press" and i + 1 < args.size():
			_press_text = str(args[i + 1])
			has_capture = true
		elif a == "--capture-press-at" and i + 1 < args.size():
			_press_at = float(args[i + 1])
			has_capture = true

	if not has_capture:
		set_process(false)
		return

	# Order matters. `reset_progress()` clears the profile as well as the
	# progress, so the profile is seeded FIRST and any progress seeding runs
	# after it - otherwise the reset silently erased what was just seeded, and
	# an "earned badges" capture showed an empty board.
	if _seed_profile:
		GameState.reset_progress()
		GameState.create_profile(_profile_name, "10 - Rizal", "Grade 10")

	if _all_badges:
		_seed_all_badges()

	if _complete_seed >= 0:
		_seed_complete(_complete_seed)

	if _discuss_seed >= 0:
		for i in range(1, _discuss_seed + 1):
			GameState.mark_discussion(i)
		GameState.set_current_law("first")
		GameState.set_current_session(1)

	# A capture of the Tagalog, Extra Large or Favorites state must be the REAL
	# live setting, installed before the scene is built. SaveStore is isolated
	# for every harness run, so none of this reaches a developer's own save.
	if not _lang.is_empty():
		Localization.set_language(_lang)
	if not _scale.is_empty():
		TextScale.apply(_scale, false)
	if _animations == "off":
		Motion.set_enabled(false)
	elif _animations == "on":
		Motion.set_enabled(true)
	if not _favorite.is_empty() and not GameState.is_term_favorite(_favorite):
		GameState.toggle_term_favorite(_favorite)

	if _captures.is_empty():
		_captures = [_delay]

	var window := get_tree().root
	window.size = _size
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED

	if not _question_id.is_empty():
		_scene = "res://scenes/quiz/quiz.tscn"
		_open_question_route()

	if _scene != "":
		var clean: String = _scene.split("?")[0]
		var params: Dictionary = {}
		if _scene.contains("?"):
			for pair in _scene.split("?")[1].split("&"):
				var kv = pair.split("=")
				if kv.size() == 2:
					params[kv[0]] = kv[1]
		Router.nav_params = params
		get_tree().change_scene_to_file(clean)

	_start_time = Time.get_ticks_msec() / 1000.0
	set_process(true)

## Marks the first `count` sessions complete through the REAL progression call, so
## a captured "completed" state carries the same unlocks and badges a learner's
## save would. Questions are required for completion, so sessions without an
## assessment are skipped rather than faked.
func _seed_complete(count: int) -> void:
	var done: int = 0
	for n in range(1, 100):
		if done >= count:
			break
		var total: int = ContentDB.question_count_for_session(n)
		if total <= 0:
			continue
		# Seeding a completed session has to satisfy the same prerequisite a
		# learner does, or the capture would show progress the app cannot reach.
		GameState.mark_discussion(n)
		GameState.complete_session(n, total, total)
		done += 1

## Awards every badge through the real progression calls, so an "all earned"
## board is a state the app itself can produce.
func _seed_all_badges() -> void:
	# equilibrium_explorer: the Concept of the Day was seen.
	GameState.mark_concept_day()
	# The three law badges: every session of every law is complete.
	_seed_complete(99)
	# perfect_score: one perfect paper. `record_quiz` re-checks the session has
	# content before awarding, so this cannot invent a badge either.
	if ContentDB.session_has_content(1):
		GameState.record_quiz(1, 100, true)

## Seeds exactly enough progress to reach the question's session, then routes
## the quiz at that session. A capture must show a state a learner can reach,
## not a quiz forced open behind its own lock.
func _open_question_route() -> void:
	var session: int = 0
	var digits: String = _question_id.trim_prefix("s")
	var cut: int = digits.find("q")
	if cut > 0:
		session = int(digits.substr(0, cut))
	if session <= 0:
		push_error("capture: '%s' is not a question id (s<session>q<n>)"
			% _question_id)
		return
	for n in range(1, session):
		var total: int = ContentDB.question_count_for_session(n)
		if total <= 0:
			continue
		GameState.mark_discussion(n)
		GameState.complete_session(n, total, total)
	GameState.mark_discussion(session)
	var law: String = ContentDB.law_for_session(session)
	# Law first, then session: `set_current_session` clamps to the ACTIVE law,
	# so setting it while the previous law is still active can silently drop
	# the session back to that law's first one.
	GameState.set_current_law(law)
	GameState.set_current_session(session)
	Router.nav_params = {"session": str(session), "law": law}

## Points the live quiz at the requested question, once its UI exists.
##
## Returns true when it did work this frame and the capture clock should be
## restarted afterwards.
func _apply_question() -> bool:
	if _question_id.is_empty() or _question_ready:
		return false
	var quiz: Node = get_tree().current_scene
	if not is_instance_valid(quiz) or not quiz.has_method("_load_question"):
		return false
	if int(quiz.session_no) <= 0 or quiz.get("_bus") == null:
		return false
	var index: int = -1
	for i in ContentDB.quiz_count(int(quiz.session_no)):
		var q: Dictionary = ContentDB.question(quiz.session_no, i)
		if str(q.get("id", "")) == _question_id:
			index = i
			break
	if index < 0:
		push_error("capture: '%s' is not in session %d"
			% [_question_id, quiz.session_no])
		_question_ready = true
		return false
	quiz._current = index
	quiz._load_question()
	_question_ready = true
	if _demo:
		var bus: Variant = quiz.get("_bus")
		if bus != null and bus.has_method("play_demo"):
			bus.call("play_demo", true)
	_start_time = Time.get_ticks_msec() / 1000.0
	_index = 0
	return true

## Gives the headless preview a chance to verify the answer path. It resolves
## the same `_shown` mapping the live engine did, including the shuffle.
func _apply_answer() -> bool:
	if _answer_mode.is_empty() or _answer_done:
		return false
	var screen: Node = get_tree().current_scene
	if not is_instance_valid(screen):
		return false
	var shown: Variant = screen.get("_shown")
	if not (shown is Dictionary) or (shown as Dictionary).is_empty():
		return false
	var answers: Array = (shown as Dictionary).get("answers", []) as Array
	if answers.is_empty():
		return false
	var buttons: Array[Button] = []
	_collect_buttons(screen, buttons)
	var choices: Array[Button] = []
	for b in buttons:
		var t := str(b.text).strip_edges().to_upper()
		if t.begins_with("A)") or t.begins_with("B)") or t.begins_with("C)") or t.begins_with("D)") \
				or t.begins_with("A.") or t.begins_with("B.") or t.begins_with("C.") or t.begins_with("D."):
			if b.is_visible_in_tree():
				choices.append(b)
	if choices.size() < 2:
		return false
	var correct := clampi(int((shown as Dictionary).get("correct", 0)), 0,
		mini(answers.size(), choices.size()) - 1)
	var chosen := correct
	if _answer_mode == "wrong" or _answer_mode == "incorrect":
		chosen = (correct + 1) % choices.size()
	elif _answer_mode != "correct":
		push_error("capture: unknown --capture-answer mode '%s'" % _answer_mode)
		_answer_done = true
		return false
	choices[chosen].pressed.emit()
	_answer_done = true
	_start_time = Time.get_ticks_msec() / 1000.0
	_index = 0
	return true

func _collect_buttons(node: Node, out: Array[Button]) -> void:
	for c in node.get_children():
		if c is Button:
			out.append(c as Button)
		_collect_buttons(c, out)

## Presses the requested control once the scene has been up for `_press_at`
## seconds. The press is the real `pressed` signal, so the capture is of the
## screen's own sequence rather than a pose.
func _maybe_press() -> void:
	if _press_text.is_empty() or _pressed or _press_at < 0.0:
		return
	var elapsed := Time.get_ticks_msec() / 1000.0 - _start_time
	if elapsed < _press_at:
		return
	var screen: Node = get_tree().current_scene
	if not is_instance_valid(screen):
		screen = Router.current_screen
	if not is_instance_valid(screen):
		return
	var b := _find_press_button(screen, _press_text)
	if b == null or b.disabled:
		return
	b.pressed.emit()
	_pressed = true
	print("capture: pressed '%s'" % _press_text)

func _find_press_button(n: Node, want: String) -> Button:
	for c in n.get_children():
		if c is Button:
			var b := c as Button
			if b.text.strip_edges().to_lower().contains(want.to_lower()) \
					or (b.has_meta("goto") and str(b.get_meta("goto")) == want):
				return b
		var found := _find_press_button(c, want)
		if found != null:
			return found
	return null

func _process(_delta: float) -> void:
	if _apply_question():
		return
	if _apply_answer():
		return
	if _apply_screen_state():
		return
	_maybe_press()
	var elapsed := Time.get_ticks_msec() / 1000.0 - _start_time
	if _index < _captures.size() and elapsed >= _captures[_index]:
		if _scroll > 0.0 and not _scrolled:
			# Scroll first, shoot on the next frame: a scroll that has not
			# been laid out yet would be captured as the old position.
			_scrolled = true
			_apply_scroll()
			return
		if not _mouse_parked:
			# Park the pointer, then shoot on the next frame. Moving the
			# pointer dismisses any tooltip immediately, so one frame is
			# enough and the capture clock is not disturbed.
			_mouse_parked = true
			get_viewport().warp_mouse(Vector2(2, 2))
			return
		_capture()
		_index += 1
		if _index >= _captures.size():
			get_tree().quit()

## Applies the requested Vocabulary tab / search once the scene exists, then
## restarts the capture clock so the photograph is of the laid-out result rather
## than the frame before layout.
func _apply_screen_state() -> bool:
	if _tab < 0 and _search.is_empty():
		return false
	# Prefer the tree's actual current scene: this harness changes scenes through
	# `get_tree().change_scene_to_file`, which does not update Router's cached
	# screen.
	var screen: Node = get_tree().current_scene
	if not (is_instance_valid(screen) and screen.has_method("_on_tab_pressed")):
		screen = Router.current_screen
	if not is_instance_valid(screen) or not screen.has_method("_on_tab_pressed"):
		return false
	# Re-apply when the live instance changes. The splash may install its own
	# scene before the harness's queued change lands; applying to that throwaway
	# instance would photograph an unfiltered board.
	if screen.get_instance_id() == _state_scene_id:
		return false
	_state_scene_id = screen.get_instance_id()
	if _tab >= 0:
		for node in screen.find_children("*", "Button", true, false):
			var b := node as Button
			if b != null and b.has_meta("tab") \
					and int(b.get_meta("tab", -1)) == _tab:
				screen.call("_on_tab_pressed", b)
				break
	if not _search.is_empty():
		var field: Variant = screen.get("_search_field")
		if field is LineEdit:
			(field as LineEdit).text = _search
			screen.call("_on_search_changed", _search)
	_start_time = Time.get_ticks_msec() / 1000.0
	return true

## Scrolls the page under the cursor to the requested offset.
##
## The first ScrollContainer in the live screen is the page body, which is the
## one a reader scrolls.
func _apply_scroll() -> void:
	var screen: Node = Router.current_screen
	if not is_instance_valid(screen):
		screen = get_tree().current_scene
	if not is_instance_valid(screen):
		return
	var all: Array[ScrollContainer] = []
	_collect_scrolls(screen, all)
	if all.is_empty():
		return
	# The page body is the one with the most to scroll.
	var best: ScrollContainer = all[0]
	for sc in all:
		if sc.get_v_scroll_bar().max_value > best.get_v_scroll_bar().max_value:
			best = sc
	best.scroll_vertical = int(_scroll)

func _collect_scrolls(node: Node, out: Array[ScrollContainer]) -> void:
	for c in node.get_children():
		if c is ScrollContainer:
			out.append(c as ScrollContainer)
		_collect_scrolls(c, out)

func _capture() -> void:
	var img := get_viewport().get_texture().get_image()
	var path := "%s/%s_%dx%d_%d.png" % [_dir, _prefix, int(_size.x), int(_size.y), _index]
	var dir_access := DirAccess.open("res://")
	if dir_access and not dir_access.dir_exists(_dir):
		DirAccess.make_dir_recursive_absolute(_dir)
	img.save_png(path)
	print("CAPTURED: ", path)
