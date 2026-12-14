extends Node

## ============================================================================
## CLIENT SIMULATION UPDATE - screenshot capture
## ============================================================================
##
##   godot --path <project> --client-capture
##
## Needs a real window (it reads the viewport texture), so it is NOT a headless
## harness. It mounts each new laboratory, selects each activity, waits for the
## frame to be painted and saves a PNG under
## `reports/client_updates/screenshots/` for the development log's comparison
## against the client's own mockups.

const OUT_DIR := "res://reports/client_updates/screenshots"

## Optional override so a later audit can capture into its own evidence folder
## without overwriting the screenshots an earlier report already cites.
func _out_dir() -> String:
	var override := OS.get_environment("CLIENT_CAPTURE_DIR")
	return override if not override.is_empty() else OUT_DIR

## Above the app's own screens: the labs are mounted here so the splash and
## opening screens cannot be drawn over the capture.
var _host: CanvasLayer

func _ready() -> void:
	var args: Array = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	if "--client-capture" not in args:
		set_process(false)
		return
	await _run()

func _run() -> void:
	var out_dir := _out_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	print("Capturing client-update simulations into ", out_dir)
	await _capture_first_law()
	await _capture_modes("res://scenes/sim_motion/sim_motion.tscn",
		["car_motion", "circular_motion", "balanced_forces", "fma_cart"], 0, 4)
	await _capture_modes("res://scenes/sim_third_six/sim_third_six.tscn",
		["kariton", "tug_of_war", "bangka_push_off"], 0, 3)
	await _capture_modes("res://scenes/sim_fbd/sim_fbd.tscn",
		["cart_draw_forces", "book_balance", "bangka_action_reaction", "independent_challenge"],
		0, 4)
	await _capture_bangka_compare()
	await _capture_session_seven()
	# Last, because it leaves a modal open on the Router's popup layer.
	await _capture_completion_board()
	print("Capture complete.")
	get_tree().quit(0)

## Mounts the Newton's First Law lab, captures idle and a real running frame
## after START. This is desktop GUI evidence only; it is not Android testing.
func _capture_first_law() -> void:
	var scene: Node = load("res://scenes/sim_first/sim_first.tscn").instantiate()
	_host.add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	for f in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await _save("sim_first_idle")
	if scene.has_method("_on_play"):
		scene.call("_on_play")
	for f in 12:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await _save("sim_first_running")
	scene.queue_free()
	await get_tree().process_frame

## Mounts `path`, walks `_set_mode` from 0..count-1 and saves one shot per
## activity. A `null` shot is reported rather than silently skipped.
func _capture_modes(path: String, names: Array, first: int, count: int) -> void:
	var scene: Node = load(path).instantiate()
	_host.add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	for i in count:
		var mode: int = first + i
		if scene.has_method("_set_mode"):
			scene.call("_set_mode", mode)
		elif scene.has_method("_set_task"):
			scene.call("_set_task", mode)
		for f in 3:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		await _save("%s_%s" % [path.get_file().get_basename(), str(names[i])])
	scene.queue_free()
	await get_tree().process_frame

func _capture_bangka_compare() -> void:
	var scene: Node = load("res://scenes/sim_fbd/sim_fbd.tscn").instantiate()
	_host.add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	if scene.has_method("_set_task"):
		scene.call("_set_task", 2)
	await get_tree().process_frame
	# Put a correct equal-opposite pair on the two isolated cards so the
	# comparison view has something real to show.
	var editor: Object = scene.get("_editor")
	var centre := Vector2(200.0, 250.0)
	var pair_len: float = 120.0
	if editor != null:
		editor.call("set_arrows", [
			{"tail": centre, "tip": centre + Vector2(pair_len, 0), "label": "Fpush",
				"dir": Vector2.RIGHT, "length": pair_len, "attached": true},
			{"tail": centre, "tip": centre + Vector2(0, -80), "label": "FN",
				"dir": Vector2.UP, "length": 80.0, "attached": true},
			{"tail": centre, "tip": centre + Vector2(0, 80), "label": "Fg",
				"dir": Vector2.DOWN, "length": 80.0, "attached": true},
		])
		scene.call("_switch_card", 1)
		await get_tree().process_frame
		editor.call("set_arrows", [
			{"tail": centre, "tip": centre + Vector2(-pair_len, 0), "label": "Fpush",
				"dir": Vector2.LEFT, "length": pair_len, "attached": true},
			{"tail": centre, "tip": centre + Vector2(0, -80), "label": "FN",
				"dir": Vector2.UP, "length": 80.0, "attached": true},
			{"tail": centre, "tip": centre + Vector2(0, 80), "label": "Fg",
				"dir": Vector2.DOWN, "length": 80.0, "attached": true},
		])
		scene.call("_switch_card", 0)
		await get_tree().process_frame
	if scene.has_method("_open_compare"):
		scene.call("_open_compare")
	for f in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await _save("sim_fbd_bangka_compare")
	scene.queue_free()
	await get_tree().process_frame

func _capture_session_seven() -> void:
	Router.nav_params = {"law": "third", "session": 7}
	GameState.set_current_law("third")
	GameState.set_current_session(7)
	var scene: Node = load("res://scenes/sim_lab/sim_lab.tscn").instantiate()
	_host.add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	for f in 4:
		await get_tree().process_frame
	# Run the interaction for a moment so the capture shows the real-time force
	# vectors on the 3D bodies, not just the idle poses. A third of a second is
	# long enough for both arrows and the first separation, short enough that
	# the bodies stay inside the follow camera's frame.
	if scene.has_method("_on_play"):
		scene.call("_on_play")
	for f in 20:
		await get_tree().process_frame
	# The check sits below the learning notes in the scrollable control panel;
	# without scrolling, the shot would claim to show it and show only the top.
	var q: Control = scene.get("_check_q")
	if q != null:
		var parent: Node = q.get_parent()
		while parent != null and not (parent is ScrollContainer):
			parent = parent.get_parent()
		if parent is ScrollContainer:
			(parent as ScrollContainer).ensure_control_visible(q)
			(parent as ScrollContainer).scroll_vertical = 1_000_000
	for f in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await _save("session_7_interaction_check")
	scene.queue_free()
	await get_tree().process_frame

## The completion board, captured as the app really reaches it: the First Law
## laboratory is mounted, its OWN completion condition is forced, and the board
## opens by itself - there is no MARK COMPLETE button to press.
##
## The board lives on its own CanvasLayer at 95, so the laboratory is mounted
## BELOW it for this one shot. At the harness's usual 200 the board would be
## painted behind the simulation.
func _capture_completion_board() -> void:
	# Isolated save state, like every other capture harness: the shot must not
	# depend on this machine's progress, and it must show what a FIRST completion
	# really pays. Runs last, so the earlier shots are already written.
	SaveStore.begin_isolated()
	GameState.begin_isolated()
	# The law is read from the route, and the session-7 shot above left the
	# context on "third". Without this the First Law laboratory is mounted in the
	# Third Law's context, so it asks whether "third" is complete instead of
	# "first".
	Router.nav_params = {"law": "first"}
	GameState.set_current_law("first")
	# A FIRST completion is what pays the 15 XP, and that is the state this shot
	# exists to show. The record is dropped in memory only: every write above is
	# isolated, so the save file on this machine is never touched.
	GameState.completed_simulations.erase("first")
	_host.layer = 80
	var scene: Node = load("res://scenes/sim_first/sim_first.tscn").instantiate()
	_host.add_child(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	if scene.has_method("_reach_complete"):
		scene.call("_reach_complete")
	# The board is raised after the reward sequence's own short beat.
	for f in 40:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await _save("sim_complete_board")
	_host.layer = 200
	scene.queue_free()
	await get_tree().process_frame

func _save(name: String) -> void:
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		print("  FAILED to read viewport for ", name)
		return
	var path := "%s/%s.png" % [_out_dir(), name]
	var err: int = img.save_png(path)
	print("  %s  %s" % ["saved" if err == OK else "ERROR %d" % err, path])
