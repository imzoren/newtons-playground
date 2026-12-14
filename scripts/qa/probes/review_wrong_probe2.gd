extends Node

## Probe 2: the harness route link by link.
## law_select -> tap first card -> wait session_select -> enter level 1
## -> mark discussion -> tap quiz card -> capture tiles immediately
## -> press a wrong tile -> print engine state after 0.4 s
## -> drive to results -> print perfect flag and meta buttons.
## Run: godot --headless --review-wrong-probe2

func _ready() -> void:
	if "--review-wrong-probe2" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)
	call_deferred("_run")

func _path() -> String:
	var cs: Node = Router.current_screen
	return str(cs.scene_file_path) if is_instance_valid(cs) else "<invalid>"

func _elapsed() -> float:
	return float(Time.get_ticks_msec()) * 0.001

func _wait_for_screen(frag: String, seconds: float) -> bool:
	var deadline := _elapsed() + seconds
	while _elapsed() < deadline:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and str(cs.scene_file_path).contains(frag):
			return true
		await get_tree().process_frame
	return false

func _collect_answers(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		if b.text.begins_with("A)") or b.text.begins_with("B)") \
				or b.text.begins_with("C)") or b.text.begins_with("D)"):
			out.append(b)
	for c in node.get_children():
		_collect_answers(c, out)

func _all_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_all_buttons(c, out)

func _find_meta(n: Node, key: String, value: String) -> Button:
	for c in n.get_children():
		if c is Button and (c as Button).has_meta(key) \
				and str((c as Button).get_meta(key)) == value:
			return c as Button
		var found := _find_meta(c, key, value)
		if found != null:
			return found
	return null

func _meta_goto_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		if b.has_meta("goto"):
			out.append(b)
	for c in node.get_children():
		_meta_goto_buttons(c, out)

func _goto_and_settle(path: String) -> void:
	Router.goto(path, "none")
	for i in 6:
		var deadline := _elapsed() + 8.0
		while _elapsed() < deadline:
			if not (bool(Router.get("_is_transitioning")) or LoadingGate.is_busy()):
				break
			await get_tree().process_frame
		await get_tree().process_frame

func _run() -> void:
	print("P2_START")
	await get_tree().process_frame
	await get_tree().process_frame
	GameState.set_unlocked_laws(["first", "second", "third"])
	await _goto_and_settle("res://scenes/law_select/law_select.tscn")
	print("P2_AFTER_LAW_SELECT path=%s" % _path())
	var card3 := _find_meta(Router.current_screen, "law_id", "first")
	print("P2_LAW_CARD found=%s" % str(card3 != null))
	if card3 != null:
		card3.pressed.emit()
		print("P2_WAIT_SESSION ok=%s path=%s" % [str(await _wait_for_screen("session_select", 10.0)), _path()])
		# _enter_level equivalent
		var cards: Array[Button] = []
		var all: Array[Button] = []
		_all_buttons(Router.current_screen, all)
		for b in all:
			if b.has_meta("session"):
				cards.append(b)
		print("P2_LEVEL_CARDS count=%d" % cards.size())
		# The harness marks discussion AFTER the doors are built. Mark it now,
		# before we enter the level, so the card builds unlocked (the fix).
		GameState.mark_discussion(GameState.resolve_session())
		print("P2_DISCUSSION_EARLY session=%d complete=%s law=%s" % [
			GameState.resolve_session(),
			str(GameState.is_discussion_complete(GameState.resolve_session())),
			GameState.resolve_law()])
		var found_early: Button = null
		var all_early: Array[Button] = []
		_all_buttons(Router.current_screen, all_early)
		for b in all_early:
			if b.has_meta("session") and int(b.get_meta("session", -1)) == 1:
				found_early = b
				break
		if found_early == null or found_early.disabled:
			print("P2_ABORT level card unavailable")
			get_tree().quit(2)
			return
		found_early.pressed.emit()
		print("P2_WAIT_CHOICES ok=%s path=%s" % [str(await _wait_for_screen("choices", 8.0)), _path()])
		var found: Button = null
		for b in cards:
			if int(b.get_meta("session", -1)) == 1:
				found = b
				break
		print("P2_LEVEL1 found=%s disabled=%s" % [str(found != null),
			str(found.disabled) if found != null else "n/a"])
		if found != null and not found.disabled:
			found.pressed.emit()
			print("P2_WAIT_CHOICES2 ok=%s path=%s" % [str(await _wait_for_screen("choices", 8.0)), _path()])
		else:
			print("P2_ABORT no enabled level card")
			get_tree().quit(2)
			return
		GameState.mark_discussion(GameState.resolve_session())
		print("P2_DISCUSSION session=%d complete=%s law=%s unlocked=%s lock_reason=%s" % [
			GameState.resolve_session(),
			str(GameState.is_discussion_complete(GameState.resolve_session())),
			GameState.resolve_law(),
			str(GameState.is_session_unlocked(GameState.resolve_session())),
			GameState.activity_lock_reason(GameState.resolve_session(), ContentDB.ACTIVITY_QUIZ)])
		var quiz_card := _find_meta(Router.current_screen, "category", ContentDB.ACTIVITY_QUIZ)
		print("P2_QUIZ_CARD found=%s disabled=%s locked=%s lock_reason=%s meta_locked=%s" % [str(quiz_card != null),
			str(quiz_card.disabled) if quiz_card != null else "n/a",
			str(quiz_card.get("locked")) if quiz_card != null else "n/a",
			str(quiz_card.get("lock_reason")) if quiz_card != null else "n/a",
			str(quiz_card.has_meta("locked")) if quiz_card != null else "n/a"])
		if quiz_card == null:
			print("P2_ABORT no quiz card")
			get_tree().quit(2)
			return
		quiz_card.pressed.emit()
		await get_tree().process_frame
		print("P2_AFTER_TAP_CHANCES path=%s" % _path())
	var ok_quiz: bool = await _wait_for_screen("quiz.tscn", 8.0)
	print("P2_QUIZ_SCREEN ok=%s path=%s" % [str(ok_quiz), _path()])
	var qs: Node = Router.current_screen
	print("P2_QUIZ_STATE locked_out=%s total=%s session_no=%s children=%d" % [
		str(qs.get("_locked_out")), str(qs.get("_total")),
		str(qs.get("session_no")), qs.get_child_count()])
	# capture tiles exactly like the harness now does
	var tiles: Array[Button] = []
	for attempt in 8:
		tiles.clear()
		_collect_answers(Router.current_screen, tiles)
		if tiles.size() >= 2:
			break
		await get_tree().process_frame
		print("P2_TILE_ATTEMPT %d count=%d path=%s" % [attempt, tiles.size(), _path()])
	print("P2_TILES count=%d" % tiles.size())
	if tiles.size() >= 2:
		var shown_var: Variant = Router.current_screen.get("_shown")
		var shown_correct: int = -1
		if shown_var is Dictionary:
			shown_correct = int((shown_var as Dictionary).get("correct", -1))
		print("P2_SHOWN correct=%d bank=%d state=%s answered=%s" % [shown_correct,
			int(ContentDB.question(1, 0).get("correct", -1)),
			str(qs.get("_state")), str(qs.get("_answered"))])
		for i in tiles.size():
			print("P2_TILE %d disabled=%s visible=%s text=%s" % [i,
				str(tiles[i].disabled), str(tiles[i].visible),
				tiles[i].text.substr(0, 40)])
		var wrong_index: int = 0 if shown_correct != 0 else 1
		print("P2_PRESS index=%d label=%s" % [wrong_index, tiles[wrong_index].text.substr(0, 40)])
		tiles[wrong_index].pressed.emit()
		await get_tree().create_timer(0.4).timeout
		print("P2_AFTER_PRESS correct_count=%s wrong=%d state=%s answered=%s" % [
			str(qs.get("_correct_count")),
			(qs.get("_wrong_answers") as Array).size(),
			str(qs.get("_state")), str(qs.get("_answered"))])
	# drive to results like _finish_quiz
	var deadline: float = 150.0
	var t0: float = _elapsed()
	while deadline > 0.0:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and str(cs.scene_file_path).contains("quiz_results"):
			break
		if not (is_instance_valid(cs) and str(cs.scene_file_path).contains("quiz.tscn")):
			print("P2_LOST path=%s" % _path())
			break
		var action: String = "wait"
		var buttons: Array[Button] = []
		_all_buttons(Router.current_screen, buttons)
		for b in buttons:
			if b.visible and not b.disabled and (b.text.contains("NEXT")
					or b.text.contains("RESULTS") or b.text.contains("SUSUNOD")):
				b.pressed.emit()
				action = "advanced"
				break
		if action == "wait":
			var t2: Array[Button] = []
			_collect_answers(Router.current_screen, t2)
			var pick: int = -1
			var shown: Variant = Router.current_screen.get("_shown")
			var want: int = -1
			if shown is Dictionary:
				want = int((shown as Dictionary).get("correct", -1))
			if want >= 0 and want < t2.size():
				pick = want
			else:
				for i in t2.size():
					if t2[i].visible and not t2[i].disabled:
						pick = i
						break
			if pick >= 0 and t2[pick].visible and not t2[pick].disabled:
				t2[pick].pressed.emit()
				action = "answered"
		for b in buttons:
			if b.visible and not b.disabled and b.text == Localization.t("continue"):
				b.pressed.emit()
				action = "advanced"
				break
		await get_tree().create_timer(0.3).timeout
		deadline -= 0.3
		if _elapsed() - t0 > 120.0:
			print("P2_DRIVE_TIMEOUT path=%s" % _path())
			break
	var found_results: bool = await _wait_for_screen("quiz_results", 8.0)
	print("P2_RESULTS found=%s path=%s" % [str(found_results), _path()])
	var rs: Node = Router.current_screen
	if is_instance_valid(rs):
		print("P2_VALUES total=%s correct=%s perfect=%s" % [
			str(rs.get("total")), str(rs.get("correct_count")), str(rs.get("perfect"))])
		var mb: Array[Button] = []
		_meta_goto_buttons(rs, mb)
		for b in mb:
			print("P2_META goto=%s text=%s" % [str(b.get_meta("goto")), b.text.substr(0, 40)])
	print("P2_DONE")
	get_tree().quit(0)
