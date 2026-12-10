extends Node

## TEMPORARY diagnostic: print the laid-out rect of every control in a scene
## at a given resolution, so a layout defect can be fixed with the numbers
## rather than by guessing.
##
##   godot --headless --path . --measure=res://scenes/law_select/law_select.tscn@568x320

func _ready() -> void:
	var arg: String = ""
	for a in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if str(a).begins_with("--measure="):
			arg = str(a).substr(10)
			break
	if arg.is_empty():
		print("no --measure=path:WxH given")
		get_tree().quit(1)
		return
	var parts: PackedStringArray = arg.split("@")
	var path: String = parts[0]
	var dims: PackedStringArray = parts[1].split("x")
	var res := Vector2i(int(dims[0]), int(dims[1]))
	DisplayServer.window_set_size(Vector2(res))
	get_tree().root.size = Vector2(res)
	get_tree().root.content_scale_size = Vector2(res)
	await get_tree().process_frame
	await get_tree().process_frame
	var params: Dictionary = {}
	if parts.size() >= 3 and not (parts[2] as String).is_empty():
		for pair in (parts[2] as String).split("&"):
			var kv = pair.split("=")
			if kv.size() == 2:
				params[kv[0]] = kv[1]
	Router.nav_params = params
	if str(params.get("discuss", "")) == "1":
		GameState.mark_discussion(1)
		GameState.set_current_law("first")
		GameState.set_current_session(1)
	var host := CanvasLayer.new()
	host.layer = 200
	add_child(host)
	var inst: Node = load(path).instantiate()
	host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	print("=== %s at %dx%d ===" % [path, res.x, res.y])
	_dump(inst, 0)
	get_tree().quit(0)

func _dump(n: Node, depth: int) -> void:
	if n is Control:
		var c := n as Control
		var r: Rect2 = c.get_global_rect()
		var extra: String = ""
		if c is Button:
			extra = "  [%s]" % str((c as Button).text).substr(0, 24)
		elif c is Label:
			extra = "  [%s]" % str((c as Label).text).substr(0, 28)
		print("%s%s  x=%.0f y=%.0f w=%.0f h=%.0f  min=%s%s" % [
			"  ".repeat(depth), c.name, r.position.x, r.position.y,
			r.size.x, r.size.y, str(c.get_combined_minimum_size()), extra])
	for child in n.get_children():
		_dump(child, depth + 1)
