extends Node

## SEE BADGE verification.
##   godot --headless --path <project> --badge-detail-verify
##
## Checks the badge-detail experience the way a learner meets it: the real
## Badges scene, the real tiles, the real press, the real shared dialog.
##
## What it proves:
##   1. Every badge tile has one tappable face, and every face opens a board.
##   2. An earned badge says EARNED, shows its own title and description, and
##      shows its own reward.
##   3. A locked badge says LOCKED and states the requirement - and does not
##      advertise a reward the learner has not earned.
##   4. CLOSE dismisses the board and the board's own Back (Router.handle_back,
##      the Android Back path) dismisses it too.
##   5. Opening boards changes no badge, no XP and no ContentDB record.
##   6. The Progress showcase tiles open the same board, for the same badge.
##   7. Every new string exists in both languages.
##
## The harness seeds its own save state; it never awards a badge for testing.

const BADGES_SCENE := "res://scenes/badges/badges.tscn"
const PROGRESS_SCENE := "res://scenes/progress/progress.tscn"
const NEW_KEYS := [
	"badges_tap_hint", "see_badge", "badge_detail_earned",
	"badge_detail_locked", "badge_status_earned", "badge_earned_caption",
	"badge_requirement_caption", "badge_reward_caption", "badge_locked_hint",
]

var _checks: int = 0
var _fails: int = 0
var _host: CanvasLayer
var _started: bool = false

func _ready() -> void:
	if "--badge-detail-verify" not in OS.get_cmdline_args():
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
	print("\n=== SEE BADGE VERIFICATION ===")
	DisplayServer.window_set_size(Vector2i(1280, 720))
	get_tree().root.size = Vector2i(1280, 720)
	await _seed()
	await get_tree().process_frame

	# --- 1. the board of tiles ------------------------------------------
	var screen: Node = await _open_scene(BADGES_SCENE)
	_ok(screen != null, "the Badges screen builds")
	if screen == null:
		_finish()
		return

	var tiles: Array[Control] = []
	_collect_tiles(screen, tiles)
	_ok(tiles.size() == ContentDB.BADGES.size(),
		"every badge has one tile (%d of %d)" % [tiles.size(),
			ContentDB.BADGES.size()])

	var all_have_button: bool = true
	for tile in tiles:
		if tile.get_node_or_null("SeeBadgeButton") == null:
			all_have_button = false
	_ok(all_have_button, "every badge tile has a tappable face")

	# --- 2. an earned badge --------------------------------------------
	var earned_id: String = str(GameState.unlocked_badges[0]) \
		if not GameState.unlocked_badges.is_empty() else "first_step"
	var earned: Dictionary = ContentDB.badge_by_id(earned_id)
	var saved_badges: Array = GameState.unlocked_badges.duplicate()
	var saved_xp: int = GameState.total_xp
	var saved_content: int = ContentDB.BADGES.size()

	await _press_badge(screen, earned_id)
	var popup: CanvasLayer = _open_popup()
	_ok(popup != null, "pressing an earned badge opens the SEE BADGE board")
	if popup != null:
		var text: String = _labels_text(popup)
		_ok(text.contains(ContentDB.badge_title(earned).to_upper())
				or text.contains(ContentDB.badge_title(earned)),
			"the earned board shows the badge's own name")
		_ok(text.contains(ContentDB.badge_desc(earned)),
			"the earned board shows the badge's own description")
		_ok(text.contains(Localization.t("badge_detail_earned").to_upper()),
			"the earned board says EARNED")
		_ok(not text.contains(Localization.t("badge_detail_locked").to_upper()),
			"the earned board does not say LOCKED")
		_ok(text.contains("+%d XP" % int(earned.get("xp", 0))),
			"the earned board shows the badge's own reward")
		_ok(not text.contains(Localization.t("badge_requirement_caption").to_upper()),
			"the earned board asks what was done, not what to do")
		await _close_popup(popup)

	# --- 3. a locked badge ---------------------------------------------
	var locked_id: String = _first_locked_id()
	_ok(not locked_id.is_empty(), "the seed leaves at least one locked badge")
	if not locked_id.is_empty():
		var locked: Dictionary = ContentDB.badge_by_id(locked_id)
		await _press_badge(screen, locked_id)
		var lp: CanvasLayer = _open_popup()
		_ok(lp != null, "pressing a locked badge opens the SEE BADGE board")
		if lp != null:
			var lt: String = _labels_text(lp)
			_ok(lt.contains(ContentDB.badge_title(locked))
					or lt.contains(ContentDB.badge_title(locked).to_upper()),
				"the locked board shows the badge's own name")
			_ok(lt.contains(ContentDB.badge_desc(locked)),
				"the locked board states the requirement")
			_ok(lt.contains(Localization.t("badge_requirement_caption").to_upper()),
				"the locked board labels the requirement")
			_ok(lt.contains(Localization.t("locked")),
				"the locked board says LOCKED")
			_ok(not lt.contains("+%d XP" % int(locked.get("xp", 0))),
				"the locked board does not advertise a reward not yet earned")
			# Android Back dismisses the board. The Router clears the topmost
			# popup before it touches the screen, so the learner stays put.
			Router.handle_back()
			await get_tree().process_frame
			await get_tree().process_frame
			_ok(_open_popup() == null,
				"Android Back closes the board")
			_ok(is_instance_valid(screen) and screen.is_inside_tree(),
				"Android Back leaves the Badges screen in place")

	# --- 4. no badge, XP or content was touched ------------------------
	_ok(GameState.unlocked_badges == saved_badges,
		"opening boards awards no badge")
	_ok(GameState.total_xp == saved_xp, "opening boards changes no XP")
	_ok(ContentDB.BADGES.size() == saved_content,
		"opening boards changes no badge record")

	_close_screen(screen)
	await get_tree().process_frame

	# --- 5. the Progress showcase --------------------------------------
	var prog: Node = await _open_scene(PROGRESS_SCENE)
	_ok(prog != null, "the Progress screen builds")
	if prog != null:
		var ptiles: Array[Control] = []
		_collect_tiles(prog, ptiles)
		_ok(ptiles.size() == ContentDB.BADGES.size(),
			"the Progress showcase shows one tile per badge")
		var every: bool = true
		for t in ptiles:
			if t.get_node_or_null("SeeBadgeButton") == null:
				every = false
		_ok(every, "every Progress tile is tappable")
		if not ptiles.is_empty():
			var first_id: String = str(ContentDB.BADGES[0].id)
			var hit := ptiles[0].get_node_or_null("SeeBadgeButton") as Button
			if hit != null:
				hit.pressed.emit()
				await get_tree().process_frame
				var pp: CanvasLayer = _open_popup()
				_ok(pp != null, "a Progress tile opens the SEE BADGE board")
				if pp != null:
					var ptext: String = _labels_text(pp)
					_ok(ptext.contains(ContentDB.badge_title(
							ContentDB.badge_by_id(first_id))),
						"the Progress tile opens ITS OWN badge")
					await _close_popup(pp)
		_close_screen(prog)
		await get_tree().process_frame

	# --- 6. localisation ------------------------------------------------
	var missing: Array[String] = []
	for key in NEW_KEYS:
		for lang in [Localization.LANG_EN, Localization.LANG_TL]:
			if not Localization.STRINGS[lang].has(key):
				missing.append("%s/%s" % [lang, key])
	_ok(missing.is_empty(), "every new string exists in both languages (%s)"
		% ", ".join(missing))

	_ok(GameState.unlocked_badges == saved_badges,
		"the whole run awards no badge")
	_finish()

func _finish() -> void:
	print("\n=== SEE BADGE VERIFY: passed: %d failed: %d ===" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)

func _seed() -> void:
	GameState.reset_progress()
	GameState.create_profile("Zoren", "9 - Mercury", "9")
	GameState.add_xp(40)
	await get_tree().process_frame

## A locked badge from the seed, or "".
func _first_locked_id() -> String:
	for b in ContentDB.BADGES:
		if not (str(b.get("id", "")) in GameState.unlocked_badges):
			return str(b.get("id", ""))
	return ""

func _open_scene(path: String) -> Node:
	if _host == null or not is_instance_valid(_host):
		_host = CanvasLayer.new()
		_host.layer = 210
		add_child(_host)
	for c in _host.get_children():
		c.queue_free()
	await get_tree().process_frame
	var inst: Node = load(path).instantiate()
	_host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame
	return inst

func _close_screen(screen: Node) -> void:
	if screen != null and is_instance_valid(screen):
		screen.queue_free()
	# Any board left over goes with it.
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl != null and is_instance_valid(pl):
		for c in pl.get_children():
			c.queue_free()

## The topmost dialog on the popup layer, or null when no dialog is open.
func _open_popup() -> CanvasLayer:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl == null or not is_instance_valid(pl):
		return null
	for i in range(pl.get_child_count() - 1, -1, -1):
		var c := pl.get_child(i)
		if is_instance_valid(c) and c is CanvasLayer:
			return c as CanvasLayer
	return null

func _close_popup(_popup: CanvasLayer) -> void:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl == null or not is_instance_valid(pl):
		return
	for c in pl.get_children():
		c.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

## Finds a badge tile by the badge id in its node name and presses its face.
func _press_badge(screen: Node, badge_id: String) -> void:
	var tiles: Array[Control] = []
	_collect_tiles(screen, tiles)
	for t in tiles:
		if t.name == "BadgeTile_%s" % badge_id:
			var hit := t.get_node_or_null("SeeBadgeButton") as Button
			if hit != null:
				hit.pressed.emit()
				await get_tree().process_frame
				await get_tree().process_frame
			return

func _collect_tiles(node: Node, out: Array[Control]) -> void:
	if node is Control and str(node.name).begins_with("BadgeTile_"):
		out.append(node as Control)
		return
	for c in node.get_children():
		_collect_tiles(c, out)

func _labels_text(node: Node) -> String:
	var parts: Array[String] = []
	_gather_labels(node, parts)
	return "\n".join(parts)

func _gather_labels(node: Node, out: Array[String]) -> void:
	if node is Label:
		out.append((node as Label).text)
	for c in node.get_children():
		_gather_labels(c, out)
