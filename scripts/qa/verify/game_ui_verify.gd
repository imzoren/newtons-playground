extends Node

## Verify the GAME UI layer - the components the premium redesign added.
##
## ## WHAT IS CHECKED
##
## 1. **The stage tile distributes its space.** A tall tile's illustration
##    frame must own at least 30% of the tile's height, and the title block
##    must sit against the bottom edge. This is the exact defect the brief is
##    about: five cards whose content was concentrated at the top and whose
##    lower half was empty. If the art stops expanding or the title drifts up,
##    this fails.
##
## 2. **A locked door is a door that says so.** Disabled, tagged, with a
##    tooltip, a LOCKED label and a padlock mark - and still at least 44 dp.
##
## 3. **The best score is worn by the Progress Check tile**, from the score
##    the app already stores (`GameState.quiz_best_for`).
##
## 4. **The tiles obey the font-size setting** like every other control.
##
## 5. **The physics environment exists, stays behind the content, and takes no
##    input** - in both its quiet (reading) and full (menu) forms.
##
## 6. **Reduced motion really is reduced.** With the Animations switch off,
##    the decoration spawns no motes, `float_loop` returns no tween, and the
##    entrance leaves the cards visible instead of mid-fade.
##
## 7. **The hub has five doors, in ContentDB order, inside the frame** - at the
##    Realme GT 7T's 1600x720 and at the 568x320 stress frame - with no player
##    banner, no printed STAGE label, and no door called QUIZ.
##
## 8. **No per-frame `_process` in the new decorative components.** The float
##    is a transform tween on four tiny children, not a redraw loop.
##
## ## HOW TO RUN IT
##
##     godot --headless --path . --game-ui-verify

const HUB_PATH := "res://scenes/choices/choices.tscn"
const DECOR_SOURCE := "res://scripts/ui/physics_decor.gd"
const KIT_SOURCE := "res://scripts/ui/game_ui.gd"

var _checks: int = 0
var _failures: int = 0


func _ready() -> void:
	if "--game-ui-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== GAME UI VERIFICATION ===")
	await _check_tiles(Vector2(297.0, 515.0), "1600x720 poster")
	await _check_tiles(Vector2(99.0, 227.0), "568x320 stress")
	await _check_locked_tile()
	await _check_best_chip()
	await _check_font_scale()
	await _check_decor()
	await _check_reduced_motion()
	await _check_hub(Vector2i(1600, 720), "1600x720")
	await _check_hub(Vector2i(568, 320), "568x320")
	_check_no_process_loops()

	print("")
	print("game-ui checks : %d" % _checks)
	print("failures       : %d" % _failures)
	if _failures == 0:
		print("GAME UI VERIFICATION PASSED")
	get_tree().quit(0 if _failures == 0 else 1)


# ------------------------------------------------------------- stage tiles

func _check_tiles(tile: Vector2, where: String) -> void:
	print("\n-- the stage tile distributes its space (%s) --" % where)
	var host := _host()
	await get_tree().process_frame
	var card := _tile(1, "recall", "Vocabulary", "Recall concepts", tile, {})
	host.add_child(card)
	await get_tree().process_frame
	await get_tree().process_frame

	_ok(card.size.x >= tile.x - 1.0 and card.size.y >= tile.y - 1.0,
		"the tile takes the size it was given (%.0fx%.0f)"
			% [card.size.x, card.size.y])
	_ok(card.size.x >= 44.0 and card.size.y >= 44.0,
		"the tile clears the 44 dp touch floor")

	var art: Control = _role(card, "stage_art")
	_ok(art != null, "the tile has an illustration frame")
	if art != null:
		var share: float = art.size.y / maxf(1.0, card.size.y)
		_ok(share >= 0.30,
			"the illustration owns %.0f%% of the tile's height (>= 30%%)"
				% (share * 100.0))

	var title: Control = _role(card, "stage_title")
	var foot: Control = _role(card, "stage_footer")
	_ok(title != null and foot != null, "the tile has a title and a footer")
	if foot != null:
		var gap: float = card.get_global_rect().end.y - foot.get_global_rect().end.y
		_ok(gap >= -1.0 and gap <= 16.0,
			"the action is pinned to the bottom edge (%.0f px from it)" % gap)
	if title != null and foot != null:
		_ok(title.get_global_rect().position.y < foot.get_global_rect().position.y,
			"the title sits above the action")

	# Nothing inside the tile may stick out of it. A door that clips its own
	# label is a door a learner cannot read.
	var outside: Array[String] = []
	var tile_rect := card.get_global_rect()
	_scan_outside(card, tile_rect, outside, card)
	_ok(outside.is_empty(), "every label stays inside the tile")
	for o in outside:
		print("      %s" % o)

	host.queue_free()
	await get_tree().process_frame


func _check_locked_tile() -> void:
	print("\n-- a locked door says so --")
	var host := _host()
	await get_tree().process_frame
	var card := _tile(4, "execute", "Progress Check", "Integrate ideas",
		Vector2(297.0, 515.0), {
			"activity": ContentDB.ACTIVITY_QUIZ,
			"lock_reason": GameState.LOCK_REASON_DISCUSSION,
		})
	host.add_child(card)
	await get_tree().process_frame
	await get_tree().process_frame

	_ok(card.disabled, "the tile is disabled")
	_ok(bool(card.get_meta("locked", false)), "the tile is tagged as locked")
	_ok(not card.tooltip_text.is_empty(), "it explains the lock in a tooltip")
	_ok(_has_label(card, Localization.t("locked")), "it shows the LOCKED label")
	_ok(_role(card, "stage_lock") != null, "it wears a padlock, not a chevron")
	_ok(card.size.x >= 44.0 and card.size.y >= 44.0,
		"the locked tile is still a valid touch target")

	host.queue_free()
	await get_tree().process_frame


func _check_best_chip() -> void:
	print("\n-- the Progress Check tile wears the best score --")
	var host := _host()
	await get_tree().process_frame
	var card := _tile(4, "execute", "Progress Check", "Integrate ideas",
		Vector2(297.0, 515.0), {
			"activity": ContentDB.ACTIVITY_QUIZ,
			"best": 95,
		})
	host.add_child(card)
	await get_tree().process_frame
	await get_tree().process_frame
	_ok(_has_label(card, "95%"), "the stored best score is shown")
	_ok(_has_label(card, Localization.t("best")), "and it is labelled as the best")
	host.queue_free()
	await get_tree().process_frame


func _check_font_scale() -> void:
	print("\n-- the tiles follow the text-size setting --")
	TextScale.apply("normal")
	var host := _host()
	await get_tree().process_frame
	var card := _tile(1, "recall", "Vocabulary", "Recall concepts",
		Vector2(297.0, 515.0), {})
	host.add_child(card)
	await get_tree().process_frame
	var title: Label = _role(card, "stage_title") as Label
	var before: int = 0 if title == null else title.get_theme_font_size("font_size")
	TextScale.apply("xlarge")
	await get_tree().process_frame
	await get_tree().process_frame
	var after: int = 0 if title == null else title.get_theme_font_size("font_size")
	_ok(after > before,
		"the tile's title grows with Extra Large (%d -> %d)" % [before, after])
	TextScale.apply("normal")
	host.queue_free()
	await get_tree().process_frame


# --------------------------------------------------------------- decoration

func _check_decor() -> void:
	print("\n-- the physics environment --")
	# The harness runs in the same process as the app's settings load, so the
	# stored quality preset can be LOW on a developer machine. The decor's
	# motes are deliberately gated on HIGH/MEDIUM; this check is about the
	# authored layer, so it pins the preset it is testing.
	Quality.set_level(Quality.Level.HIGH)
	Motion.set_enabled(true)
	var host := _host()
	await get_tree().process_frame
	WorldScene.field(host, 1.0, true, true)
	var probe := ColorRect.new()
	host.add_child(probe)
	await get_tree().process_frame

	var decor: PhysicsDecor = host.get_node_or_null("PhysicsDecor") as PhysicsDecor
	_ok(decor != null, "the full field adds a PhysicsDecor layer")
	if decor != null:
		_ok(decor.quiet == false, "the menu variant is the full one")
		_ok(decor.mouse_filter == Control.MOUSE_FILTER_IGNORE,
			"the decoration cannot swallow a tap")
		_ok(decor.get_index() < probe.get_index(),
			"the decoration is behind the screen's content")
		_ok(decor.get_combined_minimum_size() == Vector2.ZERO,
			"the decoration does not reserve layout space")
		_ok(decor.get_child_count() > 0,
			"the menu variant has floating motes (%d)" % decor.get_child_count())

	var quiet_host := _host()
	await get_tree().process_frame
	WorldScene.field(quiet_host, 1.0, false)
	var quiet: PhysicsDecor = quiet_host.get_node_or_null("PhysicsDecor") as PhysicsDecor
	_ok(quiet != null and quiet.quiet, "a reading page gets the quiet variant")
	_ok(quiet != null and quiet.get_child_count() == 0,
		"the quiet variant runs no animation at all")

	host.queue_free()
	quiet_host.queue_free()
	await get_tree().process_frame


func _check_reduced_motion() -> void:
	print("\n-- reduced motion --")
	Motion.set_enabled(false)
	_ok(not Motion.enabled(), "the animation switch is off")
	var host := _host()
	await get_tree().process_frame
	WorldScene.field(host, 1.0, true, true)
	var decor: PhysicsDecor = host.get_node_or_null("PhysicsDecor") as PhysicsDecor
	_ok(decor != null and decor.get_child_count() == 0,
		"no motes are spawned when animations are off")
	var probe := Control.new()
	host.add_child(probe)
	await get_tree().process_frame
	_ok(Motion.float_loop(probe, 4.0, 2.0) == null,
		"float_loop refuses to animate")

	var card := _tile(1, "recall", "Vocabulary", "Recall concepts",
		Vector2(297.0, 515.0), {})
	host.add_child(card)
	await get_tree().process_frame
	GameUI.entrance([card])
	await get_tree().process_frame
	_ok(is_equal_approx(card.modulate.a, 1.0),
		"the entrance leaves the card visible, not mid-fade (a=%.2f)"
			% card.modulate.a)
	Motion.set_enabled(true)
	host.queue_free()
	await get_tree().process_frame


# --------------------------------------------------------------------- hub

func _check_hub(res: Vector2i, where: String) -> void:
	print("\n-- the learning hub (%s) --" % where)
	_set_viewport(Vector2(res))
	await get_tree().process_frame
	await get_tree().process_frame
	if not ResourceLoader.exists(HUB_PATH):
		_fail("the hub scene is missing")
		return

	var seeded: bool = not GameState.has_profile
	if seeded:
		GameState.create_profile("UI Probe", "9A", "Grade 9")

	var host := CanvasLayer.new()
	host.layer = 200
	add_child(host)
	var inst: Node = load(HUB_PATH).instantiate()
	host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame

	var stages: Array[Button] = []
	_collect_stage_cards(inst, stages)
	_ok(stages.size() == 5, "there are five stage doors (%d)" % stages.size())

	var ids: Array[String] = []
	for b in stages:
		ids.append(str(b.get_meta("activity", "")))
	var expected: Array[String] = []
	for row in ContentDB.CHOICE_ROWS:
		expected.append(str((row as Dictionary).get("id", "")))
	_ok(ids == expected, "the doors are ContentDB's five activities, in order")

	var view := Vector2(res)
	var out: Array[String] = []
	var tiny: Array[String] = []
	for b in stages:
		var r: Rect2 = b.get_global_rect()
		if r.position.x < -1.0 or r.position.y < -1.0 \
				or r.end.x > view.x + 1.0 or r.end.y > view.y + 1.0:
			out.append("%s (%.0fx%.0f at %.0f,%.0f)" % [
				str(b.get_meta("activity", b.name)), r.size.x, r.size.y,
				r.position.x, r.position.y])
		if r.size.x < 44.0 or r.size.y < 44.0:
			tiny.append("%s (%.0fx%.0f)" % [
				str(b.get_meta("activity", b.name)), r.size.x, r.size.y])
	_ok(out.is_empty(), "every door is inside the frame")
	for o in out:
		print("      %s" % o)
	_ok(tiny.is_empty(), "every door is at least 44 dp")

	_ok(_find_role(inst, "player_banner") == null,
		"the hub carries no player banner")
	var indices: Array[int] = []
	for b in stages:
		indices.append(int(b.get_meta("stage_index", 0)))
	_ok(indices == [1, 2, 3, 4, 5],
		"the stage index survives as metadata on all five doors (%s)" % str(indices))

	# The fourth door is Progress Check, and nothing on the hub calls it QUIZ.
	var found: Array[String] = []
	_scan_labels(inst, func(t: String) -> void:
		found.append(t))
	var stage_labels: Array[String] = []
	for t in found:
		if t.strip_edges().to_upper().begins_with("STAGE "):
			stage_labels.append(t)
	_ok(stage_labels.is_empty(),
		"no door prints a STAGE label (%s)" % ", ".join(stage_labels))
	var progress_ok: bool = found.any(func(t: String) -> bool:
		return t.to_upper().contains("PROGRESS CHECK"))
	var quiz_named: bool = found.any(func(t: String) -> bool:
		return t.strip_edges().to_upper() == "QUIZ")
	_ok(progress_ok, "the official assessment door is called Progress Check")
	_ok(not quiz_named, "and is not renamed QUIZ")

	# The header keeps exactly the controls it needs: the XP badge, the
	# Progress/Statistics icon and the Settings gear. The redundant trophy
	# shortcut is gone, and the remaining controls stay aligned.
	var header_buttons: Array[Button] = []
	_all_buttons(inst, header_buttons)
	var gotos: Dictionary = {}
	for b in header_buttons:
		gotos[str(b.get_meta("goto", ""))] = true
	_ok(not gotos.has("practice_setup"),
		"the hub header has no trophy/Challenge shortcut")
	_ok(gotos.has("progress"),
		"the Progress/Statistics icon remains in the hub header")
	_ok(gotos.has("settings"),
		"the Settings gear remains in the hub header")
	var xp_badge: bool = found.any(func(t: String) -> bool:
		return t.to_upper().contains("XP"))
	_ok(xp_badge, "the XP badge remains in the hub header")
	var progress_btn: Button = null
	var settings_btn: Button = null
	for b in header_buttons:
		match str(b.get_meta("goto", "")):
			"progress":
				progress_btn = b
			"settings":
				settings_btn = b
	if progress_btn != null and settings_btn != null:
		var py: float = progress_btn.get_global_rect().get_center().y
		var sy: float = settings_btn.get_global_rect().get_center().y
		_ok(absf(py - sy) <= 2.0,
			"the Progress and Settings controls stay aligned (%.1f px)" % absf(py - sy))
	else:
		_ok(false, "the Progress and Settings controls could not be measured")

	host.queue_free()
	await get_tree().process_frame
	if seeded:
		GameState.reset_profile()
	await get_tree().process_frame


# --------------------------------------------------------------- source rules

func _check_no_process_loops() -> void:
	print("\n-- no per-frame decoration loops --")
	for path in [DECOR_SOURCE, KIT_SOURCE]:
		var body: String = FileAccess.get_file_as_string(path)
		_ok(body != "" and not body.contains("func _process("),
			"%s has no _process loop" % path.get_file())


# -------------------------------------------------------------------- helpers

func _tile(index: int, art: String, title_text: String, subtitle: String,
		size: Vector2, opts: Dictionary) -> Button:
	return GameUI.stage_card(index, art, title_text, subtitle, 1.0, size, opts)


func _host() -> Control:
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	return host


func _role(node: Node, role: String) -> Control:
	for c in node.get_children():
		if c is Control and str((c as Control).get_meta("role", "")) == role:
			return c as Control
		var found := _role(c, role)
		if found != null:
			return found
	return null


func _find_role(node: Node, role: String) -> Control:
	return _role(node, role)


func _has_label(node: Node, text: String) -> bool:
	for c in node.get_children():
		if c is Label and str((c as Label).text).contains(text):
			return true
		if _has_label(c, text):
			return true
	return false


func _scan_labels(node: Node, visit: Callable) -> void:
	for c in node.get_children():
		if c is Label:
			visit.call(str((c as Label).text))
		_scan_labels(c, visit)


func _scan_outside(node: Node, bounds: Rect2, out: Array[String],
		root: Control) -> void:
	for c in node.get_children():
		if c is Label or c is PanelContainer or c is HBoxContainer:
			var ctrl := c as Control
			if ctrl.visible:
				var r: Rect2 = ctrl.get_global_rect()
				if r.position.x < bounds.position.x - 1.0 \
						or r.position.y < bounds.position.y - 1.0 \
						or r.end.x > bounds.end.x + 1.0 \
						or r.end.y > bounds.end.y + 1.0:
					out.append("%s sticks out (%s)" % [ctrl.get_class(), str(r)])
		_scan_outside(c, bounds, out, root)


func _collect_stage_cards(node: Node, out: Array[Button]) -> void:
	for c in node.get_children():
		if c is Button and (c as Button).has_meta("stage_index"):
			out.append(c as Button)
		_collect_stage_cards(c, out)


func _all_buttons(node: Node, out: Array[Button]) -> void:
	for c in node.get_children():
		if c is Button:
			out.append(c as Button)
		_all_buttons(c, out)


func _set_viewport(v: Vector2) -> void:
	DisplayServer.window_set_size(Vector2i(v))
	get_tree().root.size = v
	get_tree().root.content_scale_size = v


func _ok(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  ok    %s" % message)
	else:
		print("FAIL  %s" % message)
		_failures += 1


func _fail(message: String) -> void:
	_checks += 1
	print("FAIL  %s" % message)
	_failures += 1
