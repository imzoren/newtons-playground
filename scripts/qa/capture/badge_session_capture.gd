extends Node

## SEE BADGE interactive session.
##   godot --path <project> --badge-session
##
## Drives the REAL app through its own navigation: boot, Progress, the real
## "VIEW ALL BADGES" plate, the real Badges board, the real tile faces and the
## real shared dialog. Nothing is instantiated in a private harness layer: every
## screen here is the one the learner sees, on `Router.current_screen`.
##
## For each of the six badges it taps the tile, reads the dialog back (name,
## artwork kind, status, requirement, reward) and closes it with the dialog's
## own CLOSE button. It then repeats the cycle, tries Android Back, and taps a
## Progress showcase tile.
##
## It also saves the screenshots the audit asked for, at 1280x720 and 800x480,
## from the running app - not from hand-built UI.
##
## The save is isolated by DevTools (`SaveStore` / `ProfileStore` /
## `GameState.begin_isolated`), so the seed below never touches a real profile.

const BADGES_SCENE := "res://scenes/badges/badges.tscn"
const PROGRESS_SCENE := "res://scenes/progress/progress.tscn"
const OUT_DIR := "res://audit_reports/_badges_see_badge/evidence"

const RESOLUTIONS := [
	Vector2i(1280, 720),
	Vector2i(800, 480),
]

var _checks: int = 0
var _fails: int = 0
var _shots: int = 0
var _started: bool = false
## True once the two required detail shots of each state have been saved for
## the current resolution.
var _earned_shots: int = 0
var _locked_shots: int = 0

func _ready() -> void:
	if "--badge-session" not in OS.get_cmdline_args():
		set_process(false)
		return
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

func _run() -> void:
	print("\n=== SEE BADGE INTERACTIVE SESSION ===")
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(OUT_DIR))

	_seed_profile()

	# The real boot flow. Progress is the screen the badges belong to, and the
	# route to Badges is the plate on it, so the session starts there.
	print("boot flow: Splash -> Loading -> Opening ...")
	print("  splash active: %s" % await _await_screen("splash", 10.0))
	await get_tree().create_timer(9.0).timeout
	print("  reached Opening: %s" % _is_screen("opening"))
	await get_tree().create_timer(1.0).timeout

	for res in RESOLUTIONS:
		print("\n--- session at %dx%d ---" % [res.x, res.y])
		_earned_shots = 0
		_locked_shots = 0
		await _resize(res)
		await _session(res)

	print("\nscreenshots written: %d" % _shots)
	print("\n=== SEE BADGE SESSION: passed: %d failed: %d ===" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)

# ------------------------------------------------------------------ session

## One full pass of the feature at the current window size.
func _session(_res: Vector2i) -> void:
	# 1. Progress, through the app's own navigation.
	Router.goto(PROGRESS_SCENE, "none")
	var prog: Node = await _await_screen("progress", 8.0)
	_ok(prog != null, "Progress opens through the app's navigation")
	if prog == null:
		return
	await get_tree().create_timer(1.2).timeout

	var ptiles: Array[Control] = []
	_collect_tiles(prog, ptiles)
	_ok(ptiles.size() == ContentDB.BADGES.size(),
		"the Progress showcase shows all %d badges (%d found)"
			% [ContentDB.BADGES.size(), ptiles.size()])
	await _shot("06_progress_showcase")

	# 2. A Progress tile opens ITS OWN badge, then returns to Progress.
	var p_target: Dictionary = ContentDB.BADGES[0]
	if not ptiles.is_empty():
		var pt := ptiles[0]
		var pid: String = str(pt.name).trim_prefix("BadgeTile_")
		p_target = ContentDB.badge_by_id(pid)
		var phit := pt.get_node_or_null("SeeBadgeButton") as Button
		_ok(phit != null, "the Progress showcase tile is tappable")
		if phit != null:
			phit.pressed.emit()
			var pp: CanvasLayer = await _await_popup(true, 3.0)
			_ok(pp != null, "a Progress tile opens the SEE BADGE board")
			if pp != null:
				var ptext: String = _labels_text(pp).to_upper()
				_ok(ptext.contains(ContentDB.badge_title(p_target).to_upper()),
					"the Progress board shows the selected badge (%s), not another"
						% ContentDB.badge_title(p_target))
				_ok(ptext.contains(ContentDB.badge_desc(p_target).to_upper()),
					"the Progress board states that badge's requirement")
				_ok(_disc_matches(pp, p_target),
					"the Progress board shows that badge's own artwork")
				await _shot("07_progress_detail_%s" % pid)
				await _press_close(pp)
				_ok(_open_popup() == null, "CLOSE dismisses the Progress board")
				_ok(is_instance_valid(prog) and prog.is_inside_tree(),
					"CLOSE leaves the Progress screen in place")

	# 3. The real plate on Progress opens the real Badges screen.
	var plate := _find_named(prog, "AllBadgesPlate") as Button
	_ok(plate != null, "the VIEW ALL BADGES plate exists on Progress")
	if plate == null:
		return
	plate.pressed.emit()
	var board: Node = await _await_screen("badges", 8.0)
	_ok(board != null, "VIEW ALL BADGES opens the Badges screen")
	if board == null:
		return
	await get_tree().create_timer(1.2).timeout

	var tiles: Array[Control] = []
	_collect_tiles(board, tiles)
	_ok(tiles.size() == ContentDB.BADGES.size(),
		"the Badges board shows all %d tiles (%d found)"
			% [ContentDB.BADGES.size(), tiles.size()])
	await _shot("01_badges_board")

	# 4. Every badge, one at a time: tap, read, capture, CLOSE.
	for badge in ContentDB.BADGES:
		var id: String = str(badge.get("id", ""))
		var unlocked: bool = id in GameState.unlocked_badges
		await _check_one(tiles, badge, unlocked)

	# 5. Android Back dismisses a board and leaves the screen where it was.
	await _press_badge(tiles, "first_step")
	var back_popup: CanvasLayer = await _await_popup(true, 3.0)
	_ok(back_popup != null, "a board is open before the Back test")
	if back_popup != null:
		Router.handle_back()
		await _await_popup(false, 3.0)
		_ok(_open_popup() == null, "Android Back closes the board")
		_ok(is_instance_valid(board) and board.is_inside_tree(),
			"Android Back leaves the Badges screen in place")

	# 6. Repeated opening and closing, five times, never two boards at once.
	var cycles_ok: bool = true
	for i in 5:
		await _press_badge(tiles, "first_step")
		var rp: CanvasLayer = await _await_popup(true, 3.0)
		if rp == null:
			cycles_ok = false
			break
		var count: int = _popup_count()
		if count != 1:
			print("    (cycle %d saw %d boards at once)" % [i + 1, count])
			cycles_ok = false
		await _press_close(rp)
		if _open_popup() != null:
			cycles_ok = false
			break
	_ok(cycles_ok, "opening and closing the same badge 5 times never sticks")

	# 7. A real pointer press on a tile face, not a signal emit.
	await _real_pointer_tap(tiles, "force_finder")

	# 8. Keyboard focus on a tile face opens the board too.
	await _keyboard_tap(tiles, "first_step")

	# 9. Back from Badges returns to Progress through the app's own history.
	Router.go_back("none")
	var back_screen: Node = await _await_screen("progress", 8.0)
	_ok(back_screen != null, "Back from Badges returns to Progress")

func _check_one(tiles: Array[Control], badge: Dictionary, unlocked: bool) -> void:
	var id: String = str(badge.get("id", ""))
	var title: String = ContentDB.badge_title(badge)
	var state_word: String = "earned" if unlocked else "locked"
	print("  badge: %s (%s)" % [title, state_word])
	await _press_badge(tiles, id)
	var popup: CanvasLayer = await _await_popup(true, 3.0)
	_ok(popup != null, "%s: the tile opens its board" % id)
	if popup == null:
		return

	var text: String = _labels_text(popup).to_upper()
	_ok(text.contains(title.to_upper()),
		"%s: the board shows the badge's own name" % id)
	_ok(text.contains(ContentDB.badge_desc(badge).to_upper()),
		"%s: the board states the badge's own requirement" % id)
	_ok(_disc_matches(popup, badge),
		"%s: the board shows this badge's own artwork" % id)

	if unlocked:
		_ok(text.contains(Localization.t("badge_detail_earned").to_upper()),
			"%s: the board says EARNED" % id)
		_ok(text.contains(Localization.t("badge_status_earned").to_upper()),
			"%s: the status pill says EARNED" % id)
		_ok(not text.contains(Localization.t("badge_detail_locked").to_upper()),
			"%s: the earned board does not say LOCKED" % id)
		_ok(text.contains("+%d XP" % int(badge.get("xp", 0))),
			"%s: the earned board shows its +%d XP reward"
				% [id, int(badge.get("xp", 0))])
	else:
		_ok(text.contains(Localization.t("badge_detail_locked").to_upper()),
			"%s: the board says LOCKED" % id)
		_ok(text.contains(Localization.t("locked").to_upper()),
			"%s: the status pill says LOCKED" % id)
		_ok(not text.contains(Localization.t("badge_detail_earned").to_upper()),
			"%s: the locked board does not claim it was earned" % id)
		_ok(not text.contains("+%d XP" % int(badge.get("xp", 0))),
			"%s: the locked board shows no unearned reward" % id)
		_ok(text.contains(Localization.t("badge_requirement_caption").to_upper()),
			"%s: the locked board labels how to earn it" % id)
		_ok(text.contains(Localization.t("badge_locked_hint").to_upper()),
			"%s: the locked board explains the badge is not earned yet" % id)

	# Capture the two required boards of each state, once per resolution. The
	# numbering follows the tap order - earned, locked, earned, locked - so the
	# two losses of a shot number cannot collide.
	var taken: int = _earned_shots + _locked_shots
	if taken < 4 and ((unlocked and _earned_shots < 2)
			or (not unlocked and _locked_shots < 2)):
		if unlocked:
			_earned_shots += 1
		else:
			_locked_shots += 1
		await _shot("0%d_detail_%s_%s" % [taken + 2, state_word, id])

	await _press_close(popup)
	_ok(_open_popup() == null, "%s: CLOSE dismisses the board" % id)

## Presses the dialog's own CLOSE plate, not a harness free().
func _press_close(popup: CanvasLayer) -> void:
	var want: String = Localization.t("close").to_upper()
	var found: Button = null
	var all: Array[Button] = []
	_collect_buttons(popup, all)
	for b in all:
		if b.text.strip_edges().to_upper() == want:
			found = b
			break
	if found == null:
		_fails += 1
		print("  FAIL  the board has no CLOSE plate")
		return
	found.pressed.emit()
	await _await_popup(false, 3.0)

## Whether the artwork on the board is this badge's own disc, in this state.
func _disc_matches(popup: CanvasLayer, badge: Dictionary) -> bool:
	var discs: Array[Control] = []
	_collect_discs(popup, discs)
	if discs.is_empty():
		return false
	for d in discs:
		if str(d.get("kind")) == str(badge.get("icon", "")):
			return bool(d.get("unlocked")) == (str(badge.get("id", "")) \
				in GameState.unlocked_badges)
	return false

# ------------------------------------------------------------- real input

## A pointer press at the tile face's real screen position. The button acts on
## release, which is what a finger and a mouse both do.
func _real_pointer_tap(tiles: Array[Control], badge_id: String) -> void:
	var hit := _tile_hit(tiles, badge_id)
	_ok(hit != null, "the %s tile has a face to tap" % badge_id)
	if hit == null:
		return
	await get_tree().process_frame
	var pos: Vector2 = hit.get_global_rect().get_center()
	var vp: Vector2 = get_viewport().get_visible_rect().size
	_ok(Rect2(Vector2.ZERO, vp).has_point(pos),
		"the %s tile face is on screen at %s" % [badge_id, str(pos.round())])

	# Delivered straight to the viewport this harness draws, so the press works
	# the same whether or not the OS window holds focus.
	var target := get_viewport()
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	# `in_local_coords` is true because these are already viewport points: with
	# the `canvas_items` stretch the window applies its own scale transform to
	# an OS event, and re-applying it here would miss the tile at 800x480.
	target.push_input(motion, true)
	await get_tree().process_frame
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	down.global_position = pos
	target.push_input(down, true)
	await get_tree().process_frame
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.global_position = pos
	target.push_input(up, true)

	var popup: CanvasLayer = await _await_popup(true, 3.0)
	_ok(popup != null, "a real pointer press on the tile opens its board")
	if popup != null:
		await _press_close(popup)
		_ok(_open_popup() == null, "the pointer-opened board closes again")

## Focus the tile face and activate it with the keyboard's accept action.
func _keyboard_tap(tiles: Array[Control], badge_id: String) -> void:
	var hit := _tile_hit(tiles, badge_id)
	if hit == null:
		return
	hit.grab_focus()
	await get_tree().process_frame
	_ok(hit.has_focus(), "the %s tile face can take keyboard focus" % badge_id)
	# A real ENTER key press, which is what the default `ui_accept` binding is.
	# An InputEventAction is not routed to a focused Control's `_gui_input`.
	var ev := InputEventKey.new()
	ev.keycode = KEY_ENTER
	ev.physical_keycode = KEY_ENTER
	ev.pressed = true
	get_viewport().push_input(ev, true)
	await get_tree().process_frame
	var up := InputEventKey.new()
	up.keycode = KEY_ENTER
	up.physical_keycode = KEY_ENTER
	up.pressed = false
	get_viewport().push_input(up, true)
	var popup: CanvasLayer = await _await_popup(true, 3.0)
	_ok(popup != null, "keyboard accept on the focused tile opens its board")
	if popup != null:
		await _press_close(popup)

# ------------------------------------------------------------------ help

func _seed_profile() -> void:
	GameState.reset_progress()
	GameState.create_profile("Zoren", "9 - Mercury", "9")
	GameState.add_xp(240)
	GameState.complete_simulation("first")
	GameState.record_quiz(1, 80, false)
	# Two earned, four locked: enough to show both states on one board.
	GameState.grant_badge("first_step")
	GameState.grant_badge("force_finder")
	GameState.mark_word_of_day("velocity")
	GameState.mark_discussion(1)
	GameState.set_unlocked_laws(["first"])

func _resize(res: Vector2i) -> void:
	DisplayServer.window_set_size(res)
	get_tree().root.size = res
	await get_tree().create_timer(0.25).timeout
	await get_tree().process_frame
	await RenderingServer.frame_post_draw

func _await_screen(frag: String, seconds: float) -> Node:
	var waited := 0.0
	while waited < seconds:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and str(cs.scene_file_path).contains(frag):
			return cs
		await get_tree().process_frame
		waited += 0.02
	return null

func _is_screen(frag: String) -> bool:
	var cs: Node = Router.current_screen
	return is_instance_valid(cs) and str(cs.scene_file_path).contains(frag)

func _await_popup(present: bool, seconds: float) -> CanvasLayer:
	var waited := 0.0
	while waited < seconds:
		var p: CanvasLayer = _open_popup()
		if (p != null) == present:
			return p
		await get_tree().process_frame
		waited += 0.02
	return _open_popup() if present else null

func _popup_count() -> int:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl == null or not is_instance_valid(pl):
		return 0
	var n := 0
	for c in pl.get_children():
		if is_instance_valid(c):
			n += 1
	return n

func _open_popup() -> CanvasLayer:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl == null or not is_instance_valid(pl):
		return null
	for i in range(pl.get_child_count() - 1, -1, -1):
		var c := pl.get_child(i)
		if is_instance_valid(c) and c is CanvasLayer:
			return c as CanvasLayer
	return null

func _press_badge(tiles: Array[Control], badge_id: String) -> void:
	var hit := _tile_hit(tiles, badge_id)
	if hit == null:
		return
	hit.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame

func _tile_hit(tiles: Array[Control], badge_id: String) -> Button:
	for t in tiles:
		if str(t.name) == "BadgeTile_%s" % badge_id:
			return t.get_node_or_null("SeeBadgeButton") as Button
	return null

func _shot(name: String) -> void:
	# The dialog fades and scales in for ~0.3 s. Capturing the instant it is added
	# photographs a half-transparent card with the screen behind it showing
	# through, which reads as a contrast fault in the UI instead of a harness
	# that was too quick.
	await get_tree().create_timer(0.6).timeout
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		_fails += 1
		print("  FAIL  %s: the viewport returned no image" % name)
		return
	# Name the file after the IMAGE, not after the viewport rect. With the
	# project's `canvas_items` / `expand` stretch the design viewport keeps its
	# 1280 width and grows in height to fill the window's aspect, so the rect
	# can report 1280x768 while the saved 800x480 frame is the true 800x480 one.
	var sz: Vector2i = img.get_size()
	var fname := "%s_%dx%d.png" % [name, sz.x, sz.y]
	var err: int = img.save_png(
		ProjectSettings.globalize_path(OUT_DIR).path_join(fname))
	if err != OK:
		_fails += 1
		print("  FAIL  %s: save_png error %d" % [fname, err])
	else:
		_shots += 1
		print("  SHOT  %s" % fname)

func _collect_tiles(node: Node, out: Array[Control]) -> void:
	if node is Control and str(node.name).begins_with("BadgeTile_"):
		out.append(node as Control)
		return
	for c in node.get_children():
		_collect_tiles(c, out)

func _collect_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_collect_buttons(c, out)

func _collect_discs(node: Node, out: Array[Control]) -> void:
	if node is Control and node.get_script() != null \
			and str((node.get_script() as Script).resource_path).ends_with("badge_disc.gd"):
		out.append(node as Control)
	for c in node.get_children():
		_collect_discs(c, out)

func _find_named(node: Node, want: String) -> Node:
	if str(node.name) == want:
		return node
	for c in node.get_children():
		var found := _find_named(c, want)
		if found != null:
			return found
	return null

func _labels_text(node: Node) -> String:
	var parts: Array[String] = []
	_gather_labels(node, parts)
	return "\n".join(parts)

func _gather_labels(node: Node, out: Array[String]) -> void:
	if node is Label:
		out.append((node as Label).text)
	for c in node.get_children():
		_gather_labels(c, out)
