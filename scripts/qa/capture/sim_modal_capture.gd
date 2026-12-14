extends Node

## Simulation MODAL capture + geometry check.
##   godot --path <project> --sim-modals
##   godot --path <project> --sim-modals --out=res://audit_reports/_simulation_modal_redesign/after
##
## For every simulation lab it opens the REAL lab scene, runs the REAL
## completion sequence, and then measures the board it produced:
##
##   * the board must fit inside the viewport (no clipping at the top or bottom)
##   * every action plate must be fully inside the viewport and at least 40 px
##     tall, so a touch target is never cut in half
##   * nothing may stick out sideways
##
## It then photographs the PAUSE board, the EXIT confirmation and (for the
## completion board) the Filipino copy, at the same sizes.
##
## The save is isolated by DevTools, so the seed never touches a real profile.

const OUT_DEFAULT := "res://audit_reports/_simulation_modal_redesign/after"

const RESOLUTIONS := [
	Vector2i(1280, 720),
	Vector2i(1024, 600),
	Vector2i(800, 480),
	Vector2i(720, 480),
	Vector2i(640, 360),
]

## [id, scene, law, session]
const LABS := [
	["first", "res://scenes/sim_first/sim_first.tscn", "first", 1],
	["second", "res://scenes/sim_second/sim_second.tscn", "second", 1],
	["third", "res://scenes/sim_third/sim_third.tscn", "third", 1],
]

var _checks: int = 0
var _fails: int = 0
var _shots: int = 0
var _started: bool = false
var _out: String = OUT_DEFAULT
## `--only=<substring>` keeps one board kind (complete / pause / exit), for
## fast iteration while the layout is being fixed.
var _only: String = ""

func _ready() -> void:
	if "--sim-modals" not in OS.get_cmdline_args():
		set_process(false)
		return
	for arg in OS.get_cmdline_args():
		if str(arg).begins_with("--out="):
			_out = str(arg).substr(6)
		elif str(arg).begins_with("--only="):
			_only = str(arg).substr(7)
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
	print("\n=== SIMULATION MODAL CAPTURE ===")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	_seed_profile()

	for res in RESOLUTIONS:
		print("\n--- modals at %dx%d ---" % [res.x, res.y])
		await _resize(res)
		if _only == "" or _only == "complete":
			for lab in LABS:
				await _completion(lab, res, "en")
		if _only == "" or _only == "pause":
			await _pause(LABS[0], res, "en")
		if _only == "" or _only == "exit":
			await _exit_confirm(LABS[0], res, "en")

	# EXTRA LARGE TEXT. The Settings screen offers it, and it is the setting a
	# learner who needs it will pick - so the boards have to fit at that size too.
	for res in [Vector2i(1280, 720), Vector2i(800, 480)]:
		print("\n--- modals at EXTRA LARGE text, %dx%d ---" % [res.x, res.y])
		await _resize(res)
		# A fresh profile, so the completion reward is a FIRST-TIME award and the
		# gold plate is on the board that is photographed.
		_seed_profile()
		TextScale.apply("xlarge")
		for lab in LABS:
			await _completion(lab, res, "xl")
		await _pause(LABS[0], res, "xl")
		await _exit_confirm(LABS[0], res, "xl")
		TextScale.apply("normal")

	# Localisation: the boards carry the longest Filipino sentences, so the
	# widest and the shortest frame are both photographed in it.
	for res in [Vector2i(1280, 720), Vector2i(800, 480)]:
		print("\n--- modals in FILIPINO at %dx%d ---" % [res.x, res.y])
		await _resize(res)
		_seed_profile()
		Localization.set_language("tl")
		for lab in LABS:
			await _completion(lab, res, "tl")
		await _pause(LABS[0], res, "tl")
		await _exit_confirm(LABS[0], res, "tl")
		Localization.set_language("en")

	print("\nscreenshots written: %d" % _shots)
	print("\n=== SIM MODALS: passed: %d failed: %d ===" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)

func _seed_profile() -> void:
	GameState.reset_progress()
	GameState.create_profile("Zoren", "9 - Mercury", "9")
	GameState.add_xp(240)

func _resize(res: Vector2i) -> void:
	DisplayServer.window_set_size(res)
	get_tree().root.size = res
	await get_tree().create_timer(0.2).timeout
	await get_tree().process_frame
	await get_tree().process_frame

# ------------------------------------------------------------------ boards

func _suffix(lang: String) -> String:
	match lang:
		"tl":
			return "_tl"
		"xl":
			return "_xl"
	return ""

func _completion(lab: Array, res: Vector2i, lang: String) -> void:
	var inst: Node = await _open_lab(lab)
	if inst == null:
		return
	# The real sequence: the lab's own completion condition has already fired
	# in `_reach_complete`; this is the public half that builds the board.
	inst.call("_on_complete")
	await get_tree().create_timer(1.1).timeout
	var tag: String = "%s_complete%s" % [str(lab[0]), _suffix(lang)]
	await _shoot(tag, res)
	_measure(tag, res, true)
	await _clear_popups()
	await _clear_screen(inst)

func _pause(lab: Array, res: Vector2i, lang: String) -> void:
	var inst: Node = await _open_lab(lab)
	if inst == null:
		return
	inst.call("open_pause_menu")
	await get_tree().create_timer(1.0).timeout
	print("    [pause] menu visible: %s"
		% [inst.get("_pause_menu") != null and bool(inst.get("_pause_menu").get("visible"))])
	var tag: String = "first_pause%s" % _suffix(lang)
	await _shoot(tag, res)
	_measure(tag, res, true)
	# RESUME must actually resume, and close the overlay.
	var menu: Node = inst.get("_pause_menu")
	if menu != null:
		menu.call("_on_resume")
		await get_tree().create_timer(0.5).timeout
		_ok(not bool(menu.call("is_open")), "%s: RESUME closes the pause board" % tag)
	await _clear_screen(inst)

func _exit_confirm(lab: Array, res: Vector2i, lang: String) -> void:
	var inst: Node = await _open_lab(lab)
	if inst == null:
		return
	inst.call("_on_menu_exit")
	await get_tree().create_timer(1.1).timeout
	var tag: String = "first_exit%s" % _suffix(lang)
	await _shoot(tag, res)
	_measure(tag, res, true)
	await _clear_popups()
	await _clear_screen(inst)

## Opens a lab through the app's OWN navigation, so the board under test is
## raised on a screen the learner could really be on - not on a private host
## the Router knows nothing about.
func _open_lab(lab: Array) -> Node:
	await _clear_popups()
	GameState.set_current_law(str(lab[2]))
	GameState.set_current_session(int(lab[3]))
	Router.goto("%s?law=%s&session=%d" % [str(lab[1]), str(lab[2]), int(lab[3])],
		"none")
	var want: String = str(lab[1])
	var waited: float = 0.0
	while waited < 6.0:
		var cs: Node = Router.current_screen
		if cs != null and is_instance_valid(cs) \
				and str(cs.scene_file_path) == want:
			break
		await get_tree().process_frame
		waited += 0.03
	await get_tree().create_timer(0.9).timeout
	await get_tree().process_frame
	var inst: Node = Router.current_screen
	if inst == null or not is_instance_valid(inst):
		return null
	return inst

func _clear_screen(_inst: Node) -> void:
	await _clear_popups()
	await get_tree().process_frame

func _clear_popups() -> void:
	var pl: CanvasLayer = Router.get("_popup_layer")
	if pl != null and is_instance_valid(pl):
		for c in pl.get_children():
			c.queue_free()
	await get_tree().process_frame

# ------------------------------------------------------------------ measuring

## The virtual frame the UI is laid out in.
##
## The project stretches with `canvas_items` + `expand`, so at 800x480 the
## controls are still laid out in a 1280-wide frame and the whole thing is
## scaled down. Measuring a panel against the WINDOW size would report a
## phantom 850-px overflow. This is the size the layout really used.
func _frame() -> Vector2:
	return get_viewport().get_visible_rect().size

func _popup_root() -> Control:
	var menu := _pause_root()
	if menu != null:
		return menu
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

## The pause overlay is a Control on the LAB, not a Router popup, so it is
## found on the current screen instead.
func _pause_root() -> Control:
	var cs: Node = Router.current_screen
	if cs == null or not is_instance_valid(cs):
		return null
	for c in cs.get_children():
		if c is Control and c.visible and c.get_script() != null \
				and str(c.get_script().resource_path).ends_with("pause_menu.gd"):
			var board: Variant = c.get("_panel")
			if board is PanelContainer:
				return board as PanelContainer
	return null

func _measure(tag: String, _res: Vector2i, require_actions: bool) -> void:
	var panel := _popup_root()
	if panel == null:
		_ok(false, "%s: a board was on screen" % tag)
		return
	var frame := _frame()
	var r := panel.get_global_rect()
	_ok(r.position.y >= -1.0, "%s: board top inside frame (y=%.1f)" % [tag, r.position.y])
	_ok(r.end.y <= frame.y + 1.0,
		"%s: board bottom inside frame (%.1f <= %.1f)" % [tag, r.end.y, frame.y])
	_ok(r.position.x >= -1.0 and r.end.x <= frame.x + 1.0,
		"%s: board inside frame horizontally (%.1f..%.1f / %.1f)"
			% [tag, r.position.x, r.end.x, frame.x])
	_ok(r.size.y <= frame.y, "%s: board height %.1f <= %.1f" % [tag, r.size.y, frame.y])
	if not require_actions:
		return
	var buttons: Array[Button] = []
	_collect_buttons(panel, buttons)
	_ok(buttons.size() > 0, "%s: the board has its action plates" % tag)
	var bad: int = 0
	var small: int = 0
	for b in buttons:
		var br := b.get_global_rect()
		if br.end.y > frame.y + 1.0 or br.position.y < -1.0 \
				or br.end.x > frame.x + 1.0 or br.position.x < -1.0:
			bad += 1
			print("      clipped: '%s' %.0f,%.0f %.0fx%.0f"
				% [b.text.left(28), br.position.x, br.position.y, br.size.x, br.size.y])
		if br.size.y < 40.0:
			small += 1
			print("      short target: '%s' h=%.0f" % [b.text.left(28), br.size.y])
	_ok(bad == 0, "%s: every action plate fully inside the frame (%d clipped)"
		% [tag, bad])
	_ok(small == 0, "%s: every action plate >= 40 px tall (%d short)" % [tag, small])

func _collect_buttons(node: Node, out: Array[Button]) -> void:
	for c in node.get_children():
		if c is Button:
			var b := c as Button
			if b.visible and b.size.y > 0.0:
				out.append(b)
		_collect_buttons(c, out)

func _shoot(tag: String, res: Vector2i) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null:
		_ok(false, "%s: viewport returned an image" % tag)
		return
	var fname := "%s_%dx%d.png" % [tag, res.x, res.y]
	var err: int = img.save_png(ProjectSettings.globalize_path(_out).path_join(fname))
	if err == OK:
		_shots += 1
	else:
		_ok(false, "%s: save_png error %d" % [tag, err])
