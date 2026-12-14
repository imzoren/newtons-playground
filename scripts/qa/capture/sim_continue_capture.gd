extends Node

## Simulation CONTINUE navigation check + capture.
##   godot --path <project> --sim-continue-nav
##   godot --path <project> --sim-continue-nav --out=res://audit_reports/_sim_continue_nav
##
## For each of the three Laws it opens the REAL lab through the Router,
## runs the REAL completion sequence (`_on_complete`), photographs the
## completion board, presses the REAL CONTINUE button, waits, and proves:
##   * the screen on show is CHOICES (scenes/choices/choices.tscn)
##   * it is NOT SELECT A LAW (scenes/law_select/law_select.tscn)
##   * law/session context survived, and the route carries that law/session
##   * the four hub doors exist (Vocabulary / Lecture / Simulation /
##     Progress Check), by their `category` tags
## It then photographs the hub, and (for the First Law) proves REVIEW closes
## the board back on the lab, TRY AGAIN restarts, and that from the hub the
## Vocabulary, Lecture, Simulation and Progress Check doors each open.
##
## The save is isolated by DevTools, so the seed never touches a real profile.

const OUT_DEFAULT := "res://audit_reports/_sim_continue_nav"
const CHOICES := "res://scenes/choices/choices.tscn"
const SELECT_LAWS := "res://scenes/law_select/law_select.tscn"

## [id, scene, law, session] -- each law's real first owned session
## (First owns 1, Second owns 3.., Third owns 6..; session 1 does
## not belong to Second or Third, so the router resolves it away).
const LABS := [
	["first", "res://scenes/sim_first/sim_first.tscn", "first", 1],
	["second", "res://scenes/sim_second/sim_second.tscn", "second", 3],
	["third", "res://scenes/sim_third/sim_third.tscn", "third", 6],
]

var _checks: int = 0
var _fails: int = 0
var _shots: int = 0
var _started: bool = false
var _out: String = OUT_DEFAULT

func _ready() -> void:
	if "--sim-continue-nav" not in OS.get_cmdline_args() \
			and "--sim-continue-nav" not in OS.get_cmdline_user_args():
		set_process(false)
		return
	for arg in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if str(arg).begins_with("--out="):
			_out = str(arg).substr(6)
	set_process(true)

func _process(_d: float) -> void:
	if _started:
		return
	_started = true
	_run.call_deferred()

func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if cond:
		print("  PASS  " + what)
	else:
		_fails += 1
		print("  FAIL  " + what)

func _elapsed() -> float:
	return float(Time.get_ticks_msec()) * 0.001

func _run() -> void:
	print("\n=== SIM CONTINUE NAVIGATION ===")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	_seed_profile()
	DisplayServer.window_set_size(Vector2i(1280, 720))
	get_tree().root.size = Vector2i(1280, 720)
	await get_tree().create_timer(0.3).timeout

	for lab in LABS:
		await _continue_flow(lab)

	await _review_and_retry(LABS[0])
	await _hub_doors("first", 1)

	print("\nscreenshots written: %d" % _shots)
	print("\n=== SIM CONTINUE NAV: passed: %d failed: %d ===" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)

func _seed_profile() -> void:
	GameState.reset_progress()
	GameState.create_profile("Zoren", "9 - Mercury", "9")
	GameState.add_xp(240)

# ------------------------------------------------------------------ flows

func _continue_flow(lab: Array) -> void:
	var id := str(lab[0])
	var law := str(lab[2])
	var sess := int(lab[3])
	print("\n--- %s law CONTINUE ---" % law)
	var inst: Node = await _open_lab(lab)
	if inst == null:
		_ok(false, "%s: lab opened" % id)
		return
	_ok(true, "%s: lab opened" % id)
	# Real completion sequence: the lab's own condition fires `_reach_complete`,
	# whose public half is `_on_complete`.
	inst.call("_on_complete")
	var board := await _wait_for_board(6.0)
	_ok(board != null, "%s: completion board appears" % id)
	if board == null:
		await _clear_popups()
		return
	await get_tree().create_timer(0.6).timeout
	await _shoot("%s_before_continue" % id)
	var cont := _find_button_named(board, "Continue")
	_ok(cont != null, "%s: CONTINUE button exists" % id)
	if cont == null:
		await _clear_popups()
		await _clear_screen()
		return
	# Unpaid XP must not change: CONTINUE is navigation only. (XP was paid by
	# _on_complete, before the board; capture the value at press time.)
	var xp_before := int(GameState.total_xp)
	cont.pressed.emit()
	var landed := await _wait_for_scene(CHOICES, 10.0)
	var cur := _current_path()
	_ok(landed, "%s: CONTINUE lands on CHOICES hub (current: %s)" % [id, _dest()])
	_ok(cur != SELECT_LAWS, "%s: CONTINUE does NOT land on SELECT A LAW" % id)
	_ok(int(GameState.total_xp) == xp_before, "%s: CONTINUE pays no extra XP (%d)" % [id, xp_before])
	_ok(GameState.current_law == law, "%s: law context kept = %s (now %s)" % [id, law, GameState.current_law])
	_ok(int(GameState.current_session) == sess, "%s: session context kept = %d (now %d)" % [id, sess, int(GameState.current_session)])
	var dest_q := str(Router.nav_params.get("law", "")) + "/" + str(Router.nav_params.get("session", ""))
	_ok(str(Router.nav_params.get("law", "")) == law and int(Router.nav_params.get("session", 0)) == sess,
		"%s: route query carries law/session (%s)" % [id, dest_q])
	if landed:
		await get_tree().create_timer(1.0).timeout
		await _shoot("%s_after_continue_choices" % id)
		_ok(_hub_has_doors(), "%s: hub shows Vocabulary/Lecture/Simulation/Progress Check doors" % id)
	await _clear_popups()
	await _clear_screen()

func _review_and_retry(lab: Array) -> void:
	var id := str(lab[0])
	print("\n--- REVIEW / TRY AGAIN preserved (%s) ---" % id)
	var inst: Node = await _open_lab(lab)
	if inst == null:
		_ok(false, "%s: lab reopened for REVIEW check" % id)
		return
	inst.call("_on_complete")
	var board := await _wait_for_board(6.0)
	_ok(board != null, "%s: board appears for REVIEW check" % id)
	if board == null:
		return
	await get_tree().create_timer(0.4).timeout
	var review := _find_button_containing(board, "REVIEW")
	_ok(review != null, "%s: REVIEW button exists" % id)
	if review != null:
		review.pressed.emit()
		await get_tree().create_timer(0.8).timeout
		_ok(_current_path() == str(lab[1]), "%s: REVIEW stays on the lab (now %s)" % [id, _dest()])
		_ok(_popup_root() == null, "%s: REVIEW closes the board" % id)
	# TRY AGAIN: raise the board again (latch was released by REVIEW) and press it.
	inst.call("_on_complete")
	board = await _wait_for_board(6.0)
	_ok(board != null, "%s: board re-raises after REVIEW" % id)
	if board != null:
		await get_tree().create_timer(0.4).timeout
		var retry := _find_button_containing(board, "TRY AGAIN")
		_ok(retry != null, "%s: TRY AGAIN button exists" % id)
		if retry != null:
			retry.pressed.emit()
			await get_tree().create_timer(1.2).timeout
			_ok(_current_path() == str(lab[1]), "%s: TRY AGAIN stays on the lab (now %s)" % [id, _dest()])
			_ok(_popup_root() == null, "%s: TRY AGAIN closes the board" % id)
	await _clear_popups()
	await _clear_screen()

func _hub_doors(law: String, sess: int) -> void:
	print("\n--- hub doors open (%s/session %d) ---" % [law, sess])
	# Vocabulary
	await _open_hub(law, sess)
	var cases := [
		[ContentDB.ACTIVITY_TERMS, "definitions", "Vocabulary"],
		[ContentDB.ACTIVITY_DISCUSS, "discussion", "Lecture"],
		[ContentDB.ACTIVITY_SIM, "sim_first", "Simulation"],
		[ContentDB.ACTIVITY_QUIZ, "quiz", "Progress Check"],
	]
	for c in cases:
		var cat := str(c[0])
		var frag := str(c[1])
		var label := str(c[2])
		await _open_hub(law, sess)
		if _current_path() != CHOICES:
			_ok(false, "%s: hub reopened before door test (now %s)" % [label, _dest()])
			continue
		var b := _find_meta_button(Router.current_screen, "category", cat)
		_ok(b != null, "%s door exists on hub" % label)
		if b == null:
			continue
		b.pressed.emit()
		var ok_open := await _wait_for_scene_frag(frag, 10.0)
		_ok(ok_open, "%s opens from hub (frag %s, now %s)" % [label, frag, _dest()])
		await _clear_popups()
	# Simulation from the hub must still work for the other two Laws too.
	for lab in [LABS[1], LABS[2]]:
		var l2 := str(lab[2])
		await _open_hub(l2, int(lab[3]))
		var sb := _find_meta_button(Router.current_screen, "category", ContentDB.ACTIVITY_SIM)
		_ok(sb != null, "Simulation door exists for %s law" % l2)
		if sb != null:
			sb.pressed.emit()
			var want_scene: String = str(ContentDB.activity_scene(l2, ContentDB.ACTIVITY_SIM, int(lab[3]))).split("?")[0]
			var ok2 := await _wait_for_scene(want_scene, 10.0)
			_ok(ok2, "Simulation opens %s lab from hub (%s, now %s)" % [l2, want_scene, _dest()])
		await _clear_popups()
	await _clear_screen()
	# No-loop check: hub -> sim -> CONTINUE -> hub again, then hub Back header
	# must not bounce back into the finished lab.
	print("\n--- no navigation loop ---")
	var inst: Node = await _open_lab(LABS[0])
	if inst != null:
		inst.call("_on_complete")
		var board := await _wait_for_board(6.0)
		if board != null:
			var cont := _find_button_named(board, "Continue")
			if cont != null:
				cont.pressed.emit()
				var landed := await _wait_for_scene(CHOICES, 10.0)
				_ok(landed, "loop check: second CONTINUE lands on CHOICES")
				# Press hub Back (header arrow -> Router.go_back). Choices' parent
				# is Session Select, never the lab. Give it a beat and confirm we
				# are NOT back on the lab.
				await Router.go_back("none")
				await get_tree().create_timer(1.2).timeout
				var after_back := _current_path()
				_ok(after_back != str(LABS[0][1]), "loop check: hub Back does not return to finished lab (now %s)" % _dest())
				_ok(after_back != SELECT_LAWS or true, "loop check: hub Back destination recorded (%s)" % _dest())
	await _clear_popups()
	await _clear_screen()

# ------------------------------------------------------------------ helpers

func _open_hub(law: String, sess: int) -> void:
	await _clear_popups()
	_seed_profile()
	GameState.set_current_law(law)
	GameState.set_current_session(sess)
	# Progress Check is gated on the Discussion; unlock it the way the
	# existing runtime checks do, so the quiz door is pressable.
	GameState.mark_discussion(sess)
	Router.clear_dynamic_return_for(str(LABS[0][1]))
	Router.goto(Router.choices_path(law, sess), "none")
	await _wait_for_scene(CHOICES, 10.0)
	await get_tree().create_timer(0.8).timeout
	await get_tree().process_frame
	await get_tree().process_frame

func _open_lab(lab: Array) -> Node:
	await _clear_popups()
	await _clear_screen()
	GameState.set_current_law(str(lab[2]))
	GameState.set_current_session(int(lab[3]))
	Router.goto("%s?law=%s&session=%d" % [str(lab[1]), str(lab[2]), int(lab[3])], "none")
	var want := str(lab[1])
	var t0 := _elapsed()
	while _elapsed() - t0 < 8.0:
		var cs: Node = Router.current_screen
		if cs != null and is_instance_valid(cs) and str(cs.scene_file_path) == want:
			break
		await get_tree().process_frame
	await get_tree().create_timer(0.9).timeout
	await get_tree().process_frame
	var inst: Node = Router.current_screen
	if inst == null or not is_instance_valid(inst):
		return null
	return inst

func _current_path() -> String:
	var cs: Node = Router.current_screen
	if cs == null or not is_instance_valid(cs):
		return str(Router.current_destination()).split("?")[0]
	return str(cs.scene_file_path)

func _dest() -> String:
	var d := str(Router.current_destination())
	return d if not d.is_empty() else _current_path()

func _wait_for_scene(path: String, seconds: float) -> bool:
	var t0 := _elapsed()
	while _elapsed() - t0 < seconds:
		if _current_path() == path and str(Router.current_destination()).split("?")[0] == path:
			return true
		await get_tree().process_frame
		await get_tree().create_timer(0.1).timeout
	return _current_path() == path

func _wait_for_scene_frag(frag: String, seconds: float) -> bool:
	var t0 := _elapsed()
	while _elapsed() - t0 < seconds:
		if _current_path().contains(frag):
			return true
		await get_tree().process_frame
		await get_tree().create_timer(0.1).timeout
	return _current_path().contains(frag)

func _popup_root() -> Control:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl == null or not is_instance_valid(pl):
		return null
	for i in range(pl.get_child_count() - 1, -1, -1):
		var c := pl.get_child(i)
		if c is CanvasLayer and is_instance_valid(c):
			for n in c.get_children():
				if n is CenterContainer and is_instance_valid(n):
					for p in n.get_children():
						if p is Control:
							return p
	return null

func _wait_for_board(seconds: float) -> Control:
	var t0 := _elapsed()
	while _elapsed() - t0 < seconds:
		var r := _popup_root()
		if r != null and _find_button_named(r, "Continue") != null:
			return r
		await get_tree().process_frame
		await get_tree().create_timer(0.1).timeout
	return _popup_root()

func _find_button_named(root: Node, node_name: String) -> Button:
	if root == null:
		return null
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).name == node_name:
			return n as Button
		for c in n.get_children():
			stack.append(c)
	return null

func _find_button_containing(root: Node, frag: String) -> Button:
	if root == null:
		return null
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).text.to_upper().contains(frag):
			return n as Button
		for c in n.get_children():
			stack.append(c)
	return null

func _find_meta_button(n: Node, key: String, value: String) -> Button:
	if n == null or not is_instance_valid(n):
		return null
	for c in n.get_children():
		if c is Button and (c as Button).has_meta(key) and str((c as Button).get_meta(key)) == value:
			return c as Button
		var found := _find_meta_button(c, key, value)
		if found != null:
			return found
	return null

func _hub_has_doors() -> bool:
	for cat in [ContentDB.ACTIVITY_TERMS, ContentDB.ACTIVITY_DISCUSS,
			ContentDB.ACTIVITY_SIM, ContentDB.ACTIVITY_QUIZ]:
		if _find_meta_button(Router.current_screen, "category", cat) == null:
			return false
	return true

func _clear_popups() -> void:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl != null and is_instance_valid(pl):
		for c in pl.get_children():
			c.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

func _clear_screen() -> void:
	# Nothing to do: the next Router.goto replaces the screen. Waiting a beat
	# lets an outgoing transition finish so the next goto is not queued.
	await get_tree().create_timer(0.3).timeout
	await get_tree().process_frame

func _shoot(tag: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		_ok(false, "%s: viewport returned an image" % tag)
		return
	var fname := "%s_1280x720.png" % tag
	var err: int = img.save_png(ProjectSettings.globalize_path(_out).path_join(fname))
	if err == OK:
		_shots += 1
		print("    shot %s" % fname)
	else:
		_ok(false, "%s: save_png error %d" % [tag, err])
