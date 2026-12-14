extends Node

## Probe for the REVIEW WRONG failure. It runs one short flow only.
## Run: godot --headless --review-wrong-probe
## It answers question 1 wrong on purpose. It then finishes the quiz.
## It prints the perfect flag and the meta buttons on Results.

func _ready() -> void:
	if "--review-wrong-probe" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)
	call_deferred("_run")

func _all_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for c in node.get_children():
		_all_buttons(c, out)

func _meta_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		if b.has_meta("goto"):
			out.append(b)
	for c in node.get_children():
		_meta_buttons(c, out)

func _answer_tiles(node: Node, out: Array[Button]) -> void:
	if node is Button:
		var b := node as Button
		if b.text.begins_with("A)") or b.text.begins_with("B)") \
				or b.text.begins_with("C)") or b.text.begins_with("D)"):
			out.append(b)
	for c in node.get_children():
		_answer_tiles(c, out)

func _wait_for_screen(frag: String, seconds: float) -> bool:
	var deadline: float = Time.get_ticks_msec() * 0.001 + seconds
	while Time.get_ticks_msec() * 0.001 < deadline:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and str(cs.scene_file_path).contains(frag):
			return true
		await get_tree().process_frame
	return false

func _run() -> void:
	print("PROBE_START")
	await get_tree().process_frame
	await get_tree().process_frame
	# Match the harness: First Law, session 1, quiz, question 1 wrong.
	# The Discussion gate must pass first, or _ready shows the lock screen.
	GameState.mark_discussion(1)
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	Router.nav_params = {"law": "first", "session": "1"}
	Router.goto("res://scenes/quiz/quiz.tscn?law=first&session=1", "none")
	await _wait_for_screen("quiz.tscn", 8.0)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var quiz_screen: Node = Router.current_screen
	if quiz_screen == null:
		print("PROBE_FAIL no quiz screen")
		get_tree().quit(2)
		return
	print("PROBE_QUIZ session_no=%s total=%s res=%s" % [
		str(quiz_screen.get("session_no")), str(quiz_screen.get("_total")),
		str(quiz_screen.scene_file_path)])
	var tiles: Array[Button] = []
	_answer_tiles(quiz_screen, tiles)
	print("PROBE_TILES count=%d" % tiles.size())
	for i in tiles.size():
		print("PROBE_TILE %d visible=%s disabled=%s text=%s" % [
			i, str(tiles[i].visible), str(tiles[i].disabled), tiles[i].text.substr(0, 30)])
	var shown: Dictionary = ContentDB.question(1, 0)
	var correct_bank: int = int(shown.get("correct", 0))
	var shown_var: Variant = quiz_screen.get("_shown")
	var shown_correct: int = (shown_var as Dictionary).get("correct", -1) \
		if shown_var is Dictionary else -999
	print("PROBE_KEYS bank_correct=%d shown_correct=%d" % [correct_bank, shown_correct])
	if tiles.size() >= 2:
		var wrong_index: int = 0 if correct_bank != 0 else 1
		print("PROBE_PRESS wrong_index=%d label=%s" % [
			wrong_index, tiles[wrong_index].text.substr(0, 30)])
		tiles[wrong_index].pressed.emit()
		await get_tree().create_timer(0.4).timeout
		print("PROBE_AFTER correct_count=%s wrong_list_size=%s state=%s answered=%s" % [
			str(quiz_screen.get("_correct_count")),
			str((quiz_screen.get("_wrong_answers") as Array).size()),
			str(quiz_screen.get("_state")), str(quiz_screen.get("_answered"))])
	# Finish the quiz the same way the harness does: correct tiles only.
	var deadline: float = 120.0
	var t0: float = Time.get_ticks_msec() * 0.001
	while deadline > 0.0:
		var cs: Node = Router.current_screen
		if is_instance_valid(cs) and str(cs.scene_file_path).contains("quiz_results"):
			break
		if not (is_instance_valid(cs) and str(cs.scene_file_path).contains("quiz.tscn")):
			print("PROBE_LOST_SCREEN path=%s" % str(cs.scene_file_path) if is_instance_valid(cs) else "PROBE_LOST_SCREEN invalid")
			break
		var done: bool = false
		for b in []:
			pass
		var allb: Array[Button] = []
		_all_buttons(Router.current_screen, allb)
		for b in allb:
			if b.visible and not b.disabled and (b.text.contains("NEXT") \
					or b.text.contains("RESULTS") or b.text.contains("SUSUNOD")):
				b.pressed.emit()
				done = true
				break
		if not done:
			var t2: Array[Button] = []
			_answer_tiles(Router.current_screen, t2)
			var pick: int = -1
			var sv: Variant = Router.current_screen.get("_shown")
			var want: int = -1
			if sv is Dictionary:
				want = int((sv as Dictionary).get("correct", -1))
			if want >= 0 and want < t2.size():
				pick = want
			else:
				for ii in t2.size():
					if t2[ii].visible and not t2[ii].disabled:
						pick = ii
						break
			if pick >= 0 and t2[pick].visible and not t2[pick].disabled:
				t2[pick].pressed.emit()
				done = true
		if not done:
			for b in allb:
				if b.visible and not b.disabled and b.text == Localization.t("continue"):
					b.pressed.emit()
					done = true
					break
		await get_tree().create_timer(0.3).timeout
		deadline -= 0.3
		if Time.get_ticks_msec() * 0.001 - t0 > 60.0:
			break
	var found: bool = await _wait_for_screen("quiz_results", 8.0)
	print("PROBE_RESULTS found=%s" % str(found))
	var rs: Node = Router.current_screen
	if is_instance_valid(rs):
		print("PROBE_RESULTS_PATH path=%s" % str(rs.scene_file_path))
		print("PROBE_RESULTS_VALUES total=%s correct=%s perfect=%s" % [
			str(rs.get("total")), str(rs.get("correct_count")), str(rs.get("perfect"))])
		var mb: Array[Button] = []
		_meta_buttons(rs, mb)
		for b in mb:
			print("PROBE_META goto=%s text=%s" % [str(b.get_meta("goto")), b.text])
	print("PROBE_DONE")
	get_tree().quit(0)
