extends Node

## TEMPORARY synthetic-click crash probe. Not shipped.
## Boots the real app, navigates to Choices -> Challenge, and delivers a REAL
## mouse click (InputEventMouseButton) at each PLAY button's on-screen centre.

var _fails: int = 0


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	print("\n[SYNTHETIC CLICK PROBE]")
	await get_tree().create_timer(2.0).timeout
	print("boot screen: %s" % str(Router.current_destination()))
	# Land on the challenge setup screen the same way the Challenge door does.
	Router.goto(Router.PRACTICE_SETUP_PATH, "none")
	await get_tree().create_timer(0.8).timeout
	print("on setup: %s" % str(Router.current_destination()))

	for diff in ["easy", "medium", "hard"]:
		if str(Router.current_destination()) != Router.PRACTICE_SETUP_PATH:
			Router.goto(Router.PRACTICE_SETUP_PATH, "none")
			await get_tree().create_timer(0.8).timeout
		var btn := _find_play(Router.current_screen, diff)
		if btn == null:
			print("FAIL %s: button not found" % diff)
			_fails += 1
			continue
		var centre := btn.get_global_rect().get_center()
		print("clicking %s at %s (button text '%s')" % [diff, str(centre), btn.text])
		await _click(centre)
		await get_tree().create_timer(1.0).timeout
		print("after click %s: %s" % [diff, str(Router.current_destination())])
		if not str(Router.current_destination()).contains("practice_quiz"):
			print("FAIL %s: challenge did not open" % diff)
			_fails += 1
		else:
			print("PASS %s opened" % diff)
		# Leave the run behind and go back to Challenges so the next click is fresh.
		Router.goto(Router.PRACTICE_SETUP_PATH, "none")
		await get_tree().create_timer(0.8).timeout

	print("synthetic click probe failures: %d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _click(pos: Vector2) -> void:
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	down.global_position = pos
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.global_position = pos
	get_viewport().push_input(down)
	await get_tree().process_frame
	get_viewport().push_input(up)


func _find_play(node: Node, diff: String) -> Button:
	if node == null:
		return null
	if node is Button and node.has_meta("practice_difficulty") \
			and str(node.get_meta("practice_difficulty")) == diff:
		return node as Button
	for child in node.get_children():
		var found := _find_play(child, diff)
		if found != null:
			return found
	return null
