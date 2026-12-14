extends Node

## Development-only GUI input diagnostic.
##   godot --headless --path <project> --input-diag
##
## Part A - hit test. For every screen, every visible Button gets a synthetic
##   mouse-motion at its centre; the control Godot reports as hovered must be
##   that button. This is the exact path a real tap takes, and it has no side
##   effects, so it can safely cover every screen.
## Part B - end to end. A real press/release (mouse, then touch) on the
##   Opening START button must land on Student Information.

const SCREENS := [
	["Opening", "res://scenes/opening/opening.tscn"],
	["StudentInfo", "res://scenes/student_info/student_info.tscn"],
	["LawSelect", "res://scenes/law_select/law_select.tscn"],
["ConceptDay", "res://scenes/concept_day/concept_day.tscn"],
["Choices", "res://scenes/choices/choices.tscn"],
["LawHub", "res://scenes/law_hub/law_hub.tscn"],
	["Definitions", "res://scenes/definitions/definitions.tscn"],
	["Discussion", "res://scenes/discussion/discussion.tscn"],
	["SimFirst", "res://scenes/sim_first/sim_first.tscn"],
	["SimSecond", "res://scenes/sim_second/sim_second.tscn"],
	["SimThird", "res://scenes/sim_third/sim_third.tscn"],
	# The sessions 6, 7 and 8 local-scenario laboratory.
	["SimLab", "res://scenes/sim_lab/sim_lab.tscn"],
	# The design's playground laboratories: the same screen with two different
	# control sets, so both are probed.
	["SimPlaygroundFirst", "res://scenes/sim_playground/sim_playground.tscn",
		{"lab": "first", "session": 1}],
	["SimPlaygroundSecond", "res://scenes/sim_playground/sim_playground.tscn",
		{"lab": "second", "session": 3}],
	["Quiz", "res://scenes/quiz/quiz.tscn"],
	["Progress", "res://scenes/progress/progress.tscn"],
	["Badges", "res://scenes/badges/badges.tscn"],
	["Settings", "res://scenes/settings/settings.tscn"],
]

var _checks: int = 0
var _fails: int = 0
var _skipped: int = 0
var _log: Array[String] = []
var _started: bool = false
var _live_hooks: Array[Callable] = []

func _ready() -> void:
	if "--input-diag" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)

func _process(_d: float) -> void:
	if _started:
		return
	_started = true
	_run.call_deferred()

func _run() -> void:
	print("\n=== GUI INPUT DIAGNOSTIC ===")
	await get_tree().process_frame
	var bail := get_tree().create_timer(300.0)
	bail.timeout.connect(func() -> void:
		print("  FAIL  [diag] timed out")
		get_tree().quit(1))

	# The diagnostic must run in the project's designed viewport, not in the
	# last resolution left behind by Part A. Leaving the viewport at a stress
	# frame makes the Opening plate land off-screen and the synthetic tap miss.
	DisplayServer.window_set_size(Vector2i(1280, 720))
	get_tree().root.size = Vector2(1280, 720)
	get_tree().root.content_scale_size = Vector2(1280, 720)
	await get_tree().process_frame
	await get_tree().process_frame

	# Take the live app out of the way so it cannot sit on top of the
	# probe scenes and answer the hit test instead of them.
	var live: Node = Router.current_screen
	if is_instance_valid(live):
		live.free()
	Router.current_screen = null
	Router.reset_history()
	await get_tree().process_frame

	await _check_fade_overlay()
	print("--- Part A: hit test every control ---")
	for entry in SCREENS:
		var label := str(entry[0])
		# The Opening entrance tween takes ~3.4s before START becomes tappable.
		var settle := 4.0 if label == "Opening" else 0.4
		# A screen whose controls depend on the route is probed on the controls
		# the learner actually gets, so the route is installed here.
		Router.nav_params = (entry[2] as Dictionary).duplicate() \
			if entry.size() > 2 and entry[2] is Dictionary else {}
		await _probe_scene(label, str(entry[1]), settle)
	Router.nav_params = {}
	print("--- Part B: START press -> route ---")
	# The Opening screen has ONE route decision and two states, so both are
	# checked with a real press: a device with nobody enrolled must land on
	# Student Information, and a device whose student is already signed in must
	# land on Concept of the Day.
	await _check_start("mouse", "new")
	await _check_start("touch", "new")
	await _check_start("mouse", "returning")
	await _check_start("touch", "returning")
	_report()
	get_tree().quit(0 if _fails == 0 else 1)

# ---------------------------------------------------------------- overlay

func _check_fade_overlay() -> void:
	var router := get_node_or_null("/root/Router")
	if router == null:
		_fail("overlay", "Router autoload missing")
		return
	var fade: ColorRect = router.get("_fade_rect")
	if fade == null:
		_fail("overlay", "Router has no _fade_rect")
		return
	if fade.mouse_filter == Control.MOUSE_FILTER_STOP and fade.modulate.a < 0.02:
		_fail("overlay", "idle fade overlay is STOP at alpha %.2f - swallows all input"
			% fade.modulate.a)
		return
	_pass("overlay", "idle fade overlay mouse_filter=%d alpha=%.2f (does not block)"
		% [fade.mouse_filter, fade.modulate.a])

# ---------------------------------------------------------------- part A

func _probe_scene(label: String, path: String, settle: float) -> void:
	if not ResourceLoader.exists(path):
		_fail(label, "scene missing: %s" % path)
		return
	var host: Node = await _spawn(path)
	if host == null:
		return
	if settle > 0.0:
		await get_tree().create_timer(settle).timeout
		await get_tree().process_frame
	var buttons: Array[Button] = []
	_collect(host, buttons)
	if buttons.is_empty():
		_fail(label, "no visible Button found")
		host.queue_free()
		await get_tree().process_frame
		return
	var view: Vector2 = get_viewport().get_visible_rect().size
	var bad := 0
	for b in buttons:
		var who := _name_of(b)
		# A control that is scrolled out of its own ScrollContainer is not
		# reachable, and the learner has to scroll to it. Hovering a point
		# where the control WOULD be if the list were not clipped hits
		# whatever is behind the list, which is not a defect in the control -
		# it is a defect in the check. So the reachable area is the control's
		# VISIBLE rect, clipped by every scroll container above it.
		var vis: Rect2 = _visible_rect(b)
		var centre: Vector2 = vis.position + vis.size * 0.5
		if vis.size.x <= 0.0 or vis.size.y <= 0.0 \
				or centre.x < 0 or centre.y < 0 \
				or centre.x > view.x or centre.y > view.y:
			_skipped += 1
			continue
		_checks += 1
		var hit: Control = await _hover_at(centre)
		if hit == null:
			_fail(label, "'%s' centre %s hits nothing" % [who, centre])
			bad += 1
		elif not _is_within(hit, b):
			_fail(label, "'%s' centre %s blocked by %s '%s' (control rect %s)"
				% [who, centre, hit.get_class(), str(hit.name), str(b.get_rect())])
			bad += 1
	if bad == 0:
		_pass(label, "%d controls hittable" % buttons.size())
	host.queue_free()
	await get_tree().process_frame

## The part of a control the learner can actually see and reach.
##
## A control inside a ScrollContainer is CLIPPED by it: the rows of a 92-term
## glossary continue below the fold, and a point in that region belongs to
## whatever is behind the list, not to the row.
func _visible_rect(c: Control) -> Rect2:
	var r := Rect2(c.global_position, c.size)
	var n: Node = c.get_parent()
	while n != null:
		if n is ScrollContainer:
			var sc := n as ScrollContainer
			r = r.intersection(Rect2(sc.global_position, sc.size))
			if r.size.x <= 0.0 or r.size.y <= 0.0:
				return Rect2(r.position, Vector2.ZERO)
		n = n.get_parent()
	return r

func _hover_at(pos: Vector2) -> Control:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	get_viewport().push_input(motion, true)
	await get_tree().process_frame
	return get_viewport().gui_get_hovered_control()

func _is_within(node: Node, ancestor: Node) -> bool:
	var n: Node = node
	while n != null:
		if n == ancestor:
			return true
		if n is Node and (n as Node).get_parent() != null:
			n = (n as Node).get_parent()
		else:
			n = null
	return false

# ---------------------------------------------------------------- part B

## The route the Opening screen takes, checked for one student state with a
## real press and release.
##
## `state` is "new" (nobody enrolled on this device) or "returning" (a student
## is enrolled and their session is signed in).
##
## The state is built with `Profiles.begin_isolated()`, which is memory-only:
## no file is read and none is written, so the developer's students are never
## touched and nothing is deleted. The state may not be inherited from the
## machine either - a scratch index left behind by an earlier harness run is
## what used to send this check to Concept of the Day.
##
## `GameState.has_profile` is NOT what the route reads. It is set as well, so
## the rest of the screen agrees with the index.
func _check_start(mode: String, state: String) -> void:
	_checks += 1
	var where := "%s/%s" % [state, mode]
	var expected := "student_info" if state == "new" else "concept_day"
	Profiles.begin_isolated()
	if state == "returning":
		var seeded: Dictionary = Profiles.create_profile("Diag Student",
			"Grade 9", "9A")
		if not seeded.is_empty():
			Profiles.mark_logged_in(str(seeded.get("id", "")))
		GameState.has_profile = true
	else:
		GameState.has_profile = false
	Router.reset_history()
	var host: Node = await _spawn("res://scenes/opening/opening.tscn")
	if host == null:
		_end_start_state()
		return
	# Wait for the entrance tween to enable the button.
	var buttons: Array[Button] = []
	var start: Button = null
	var waited := 0.0
	while waited < 8.0:
		buttons.clear()
		_collect_all(host, buttons)
		start = null
		for candidate in buttons:
			if candidate.name == "StartButton":
				start = candidate
				break
		if start != null and not start.disabled:
			break
		await get_tree().create_timer(0.25).timeout
		waited += 0.25
	if buttons.is_empty():
		_fail(where, "Opening has no enabled button after entrance")
		host.queue_free()
		await get_tree().process_frame
		_end_start_state()
		return
	if start == null:
		_fail(where, "Opening has no enabled StartButton after entrance")
		host.queue_free()
		await get_tree().process_frame
		_end_start_state()
		return
	var centre: Vector2 = start.global_position + start.size * 0.5

	var fired: Array[Button] = []
	_watch(host, fired)
	var vp := get_viewport()
	if mode == "mouse":
		var d := InputEventMouseButton.new()
		d.button_index = MOUSE_BUTTON_LEFT
		d.pressed = true
		d.position = centre
		d.global_position = centre
		vp.push_input(d, true)
		await get_tree().process_frame
		var u := InputEventMouseButton.new()
		u.button_index = MOUSE_BUTTON_LEFT
		u.pressed = false
		u.position = centre
		u.global_position = centre
		vp.push_input(u, true)
	else:
		var td := InputEventScreenTouch.new()
		td.index = 0
		td.pressed = true
		td.position = centre
		vp.push_input(td, true)
		await get_tree().process_frame
		var tu := InputEventScreenTouch.new()
		tu.index = 0
		tu.pressed = false
		tu.position = centre
		vp.push_input(tu, true)
	await get_tree().process_frame
	_unwatch()

	if fired.is_empty():
		_fail(where, "'%s' at %s did not fire pressed" % [_name_of(start), centre])
		host.queue_free()
		await get_tree().process_frame
		_end_start_state()
		return
	_pass(where, "START button fired")

	# The tap must actually move the app on to the screen this state belongs to.
	var landed := false
	for i in 300:
		await get_tree().process_frame
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and cs.scene_file_path.contains(expected):
			landed = true
			break
	if landed:
		_pass(where, "routed to %s" % expected)
	else:
		var cur := "<none>"
		var cs2: Node = Router.current_screen
		if is_instance_valid(cs2):
			cur = str(cs2.scene_file_path)
		_fail(where, "did not reach %s (current: %s)" % [expected, cur])

	# Clean up whatever the Router built.
	var cs3: Node = Router.current_screen
	if is_instance_valid(cs3):
		cs3.queue_free()
	Router.current_screen = null
	if is_instance_valid(host):
		host.queue_free()
	await get_tree().process_frame
	_end_start_state()

## Puts the profile index back to the real one. Nothing was written, so there
## is nothing to undo on disk - only the in-memory view changes back.
func _end_start_state() -> void:
	Profiles.end_isolated()
	GameState.has_profile = Profiles.profile_count() > 0

# ---------------------------------------------------------------- plumbing

func _spawn(path: String) -> Node:
	# A high CanvasLayer guarantees the probe scene is the topmost GUI layer,
	# so the hit test can only ever answer for the control under test.
	var host := CanvasLayer.new()
	host.layer = 200
	add_child(host)
	var inst: Node = load(path).instantiate()
	host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame
	return host

func _collect(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var btn := node as Button
		# `is_visible_in_tree`, not `visible`. A pause overlay's four buttons are
		# locally visible while the overlay itself is hidden, so the local flag
		# collected them and then hit-tested four buttons that were never on
		# screen and had never been laid out - they reported centres like
		# (49, 26) and every one of them came back "blocked".
		if btn.is_visible_in_tree() and not btn.disabled:
			out.append(btn)
	for c in node.get_children():
		_collect(c, out)

func _collect_all(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_collect_all(c, out)

func _watch(node: Node, fired: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		var cb := _on_watched.bind(fired, b)
		b.pressed.connect(cb, CONNECT_ONE_SHOT)
		_live_hooks.append(cb)
	for c in node.get_children():
		_watch(c, fired)

func _unwatch() -> void:
	for cb in _live_hooks:
		var obj: Object = cb.get_object()
		if obj is Button and is_instance_valid(obj):
			var b := obj as Button
			for conn in b.pressed.get_connections():
				if conn.callable == cb:
					b.pressed.disconnect(cb)
	_live_hooks.clear()

func _on_watched(fired: Array, btn: Button) -> void:
	if not fired.has(btn):
		fired.append(btn)

func _name_of(b: Button) -> String:
	if b.text != "":
		return b.text
	if b.name != "":
		return str(b.name)
	return "<unlabelled>"

func _pass(where: String, msg: String) -> void:
	_log.append("  PASS  [%s] %s" % [where, msg])

func _fail(where: String, msg: String) -> void:
	_fails += 1
	_log.append("  FAIL  [%s] %s" % [where, msg])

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
	print("  hit-test checks : %d" % _checks)
	print("  off-screen skip : %d" % _skipped)
	print("  failures        : %d" % _fails)
	print("")
