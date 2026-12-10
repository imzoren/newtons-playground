extends Node

## Runtime stability test: navigates through the actual app flow
## and instantiates each activity scene to check for crashes.
## Run: godot --path <project> --headless --runtime-test

var _results: Array = []

func _ready() -> void:
	if "--runtime-test" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")

func _run() -> void:
	print("\n=== RUNTIME STABILITY TEST ===\n")
	await get_tree().process_frame

	# Simulate the exact user flow:
	# 1. Set law context (as Select Laws would)
	GameState.set_current_law("first")
	GameState.set_current_session(1)
	Router.nav_params = {"law": "first", "session": "1"}

	# 2. Test each activity for First Law
	await _test_activity("first", "terms", 1, "First Law / Recall Concepts")
	await _test_activity("first", "quiz", 1, "First Law / Integrate Knowledge")
	await _test_activity("first", "discuss", 1, "First Law / Synthesize Ideas")
	await _test_activity("first", "sim", 1, "First Law / Execute Skills")

	# 3. Test each activity for Second Law
	GameState.set_current_law("second")
	GameState.set_current_session(3)
	Router.nav_params = {"law": "second", "session": "3"}
	await _test_activity("second", "terms", 3, "Second Law / Recall Concepts")
	await _test_activity("second", "quiz", 3, "Second Law / Integrate Knowledge")
	await _test_activity("second", "discuss", 3, "Second Law / Synthesize Ideas")
	await _test_activity("second", "sim", 3, "Second Law / Execute Skills")

	# 4. Test each activity for Third Law
	GameState.set_current_law("third")
	GameState.set_current_session(5)
	Router.nav_params = {"law": "third", "session": "5"}
	await _test_activity("third", "terms", 5, "Third Law / Recall Concepts")
	await _test_activity("third", "quiz", 5, "Third Law / Integrate Knowledge")
	await _test_activity("third", "discuss", 5, "Third Law / Synthesize Ideas")
	await _test_activity("third", "sim", 5, "Third Law / Execute Skills")

	print("\n----------------------------------------")
	print("RESULTS:")
	for r in _results:
		print("  " + r)
	print("----------------------------------------\n")
	get_tree().quit(0)

func _test_activity(law_id: String, activity_id: String, session_no: int, label: String) -> void:
	var path := ContentDB.activity_scene(law_id, activity_id, session_no)
	if path.is_empty():
		_results.append("%s: SKIP (no scene path)" % label)
		return
	var base := path.split("?")[0]
	if not ResourceLoader.exists(base):
		_results.append("%s: FAIL (scene missing: %s)" % [label, base])
		return
	# Parse the query to set nav_params like Router would
	var q := {}
	if path.contains("?"):
		for pair in path.split("?")[1].split("&"):
			var kv := pair.split("=")
			if kv.size() == 2:
				q[kv[0]] = kv[1]
	Router.nav_params = q
	# `load()` returns a Variant Resource, so `:=` cannot infer a type through the
	# chained `.instantiate()` and the whole file fails to parse.
	var scene: Node = (load(base) as PackedScene).instantiate()
	if scene == null:
		_results.append("%s: FAIL (instantiate returned null)" % label)
		return
	# Add to tree so _ready runs
	get_tree().root.add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	# Clean up
	scene.queue_free()
	await get_tree().process_frame
	_results.append("%s: PASS" % label)
