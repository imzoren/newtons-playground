extends Control

## Shared simulation frame - Premium Adventure Game Visual Direction.
##
## This base class provides the physics laboratory infrastructure shared by all
## Newton's Playground simulations (sim_first, sim_second, sim_third, sim_lab,
## sim_playground). The physics logic is unchanged; only the LAYOUT is updated
## to use the premium adventure-game visual direction:
##   - Adventure world background (teal/cyan sky, green hills, lab decorations)
##   - Warm parchment panels with gold/coral borders
##   - Adventure-styled buttons (START, RESET, MARK COMPLETE)
##   - HUD with back arrow, title, pause control (unchanged)
##   - Live physics read-out chips (green/blue for easy reading)
##
## The previously used "pale blue graph-paper workspace" with "white panels and
## peach_600 borders" is replaced throughout. All physics calculations, body
## references, force applications, measurements and unit handling are PRESERVED.

enum LabState { IDLE, RUNNING, PAUSED, COMPLETE }
var state: LabState = LabState.IDLE
signal lab_state_changed(new_state: LabState)
signal lab_completed

var _rewarded: bool = false
var _completing: bool = false
var _completion_emitted: bool = false

var _k: float = 1.0
var _time: float = 0.0

var _world_node: Control  # The adventure world background
var _ui_layer: Control    # Foreground UI layer
var _margin: MarginContainer
var _root_vb: VBoxContainer

var _hud_band: Control
var _pause_btn: Button
var _pause_menu: PauseMenu
var _paused_by_menu: bool = false

var _left_panel: Control   # Center panel with controls
var _right_panel: Control  # Right panel with challenges

var _stage_slot: Control   # Center stage with physics playground
var _stage: Control
var _drawer: Control
var _formula_label: Label
var _hud: HFlowContainer

var _phys_debug: Control

var _play_btn: Button
var _reset_btn: Button
var _complete_btn: Button

var law_id: String = "first"


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_k = clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	law_id = _detect_law()
	GameState.set_current_law(law_id)
	AudioManager.play_music(AudioManager.MUSIC_SIM)
	_build_layout()
	_setup()
	_update_hud()
	_enable_physics_debug()


func _enable_physics_debug() -> void:
	if OS.get_cmdline_user_args().has("--physics-debug"):
		(load("res://scripts/simulation/physics_debug.gd") as GDScript).set("enabled", true)


func _detect_law() -> String:
	var want := str(Router.nav_params.get("law", ""))
	if want.is_empty():
		want = GameState.current_law
	if want.is_empty():
		want = "first"
	return want


# ====================================================================== LAYOUT

## Builds the complete adventure-game simulation layout.
## Overrides the base class's _build_layout which used RefUI.pale_body.
func _build_layout() -> void:
	# 1. ADVENTURE WORLD BACKGROUND (full screen, ambient animation)
	_world_node = SimulationWorld.new()
	_world_node.name = "SimulationWorld"
	_world_node.k = _k
	_world_node.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(__world_node)

	# 2. FOREGROUND UI LAYER (full screen, all interactive elements)
	_ui_layer = Control.new()
	_ui_layer.name = "UILayer"
	_ui_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ui_layer)

	_margin = MarginContainer.new()
	_margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	_margin.add_theme_constant_override("margin_left", int(8 * _k))
	_margin.add_theme_constant_override("margin_right", int(8 * _k))
	_margin.add_theme_constant_override("margin_top", int(8 * _k))
	_margin.add_theme_constant_override("margin_bottom", int(8 * _k))
	_ui_layer.add_child(_margin)

	_root_vb = VBoxContainer.new()
	_root_vb.add_theme_constant_override("separation", int(8 * _k))
	_margin.add_child(__root_vb)

	# 3. TOP HUD BAND - title, objective, pause control (LEFT-aligned, not centered)
	# Uses GameplayShell.hud which provides back arrow, title, objective, pause
	var hud := GameplayShell.hud(sim_title(), sim_objective(), _k, true)  # true = show back
	_hud_band = hud[0]
	_pause_btn = hud[1]
	_pause_btn.pressed.connect(open_pause_menu)
	_root_vb.add_child(_hud_band)

	# 4. THREE COLUMNS LAYOUT (controls | stage | challenges)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", int(8 * _k))
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root_vb.add_child(cols)

	# LEFT: Controls panel (wrapped in parchment panel)
	_left_panel = _make_parchment_panel(cols, "Controls")
	_build_controls_panel(_left_panel)

	# CENTER: Physics playground stage
_stage_slot = Control.new()
	_stage_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_slot.size_flags_stretch_ratio = 3
	_stage_slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stage_slot.clip_contents = true
	cols.add_child(_stage_slot)

	_stage = Control.new()
	_stage.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_slot.add_child(_stage)

	# Formula readout in top-left of stage (parchment-styled)
	var formula_panel := _make_formula_panel()
	formula_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	formula_panel.position = Vector2(int(10 * _k), int(10 * _k))
	_stage_slot.add_child(formula_panel)
	_formula_label = formula_panel.get_node("Label")
	_formula_label.autowrap_mode = TextServer.AUTOWRAP_WORD

	# Physics HUD chips (replaced from base - we use our own green/blue chips)
	_hud = HFlowContainer.new()
	_hud.add_theme_constant_override("h_separation", int(5 * _k))
	_hud.add_theme_constant_override("v_separation", int(3 * _k))
	_hud.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_hud.offset_left = int(8 * _k)
	_hud.offset_right = -int(8 * _k)
	_hud.offset_bottom = -int(8 * _k)
	_hud.offset_top = -int(30 * _k)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_slot.add_child(_hud)

	_phys_debug = Control.new()
	_phys_debug.set_anchors_preset(Control.PRESET_FULL_RECT)
	_phys_debug.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_slot.add_child(_phys_debug)
	if OS.get_cmdline_user_args().has("--physics-debug"):
		_phys_debug.set_script(load("res://scripts/simulation/physics_debug.gd"))

	# RIGHT: Challenges panel (wrapped in parchment panel)
	_right_panel = _make_parchment_panel(cols, "Challenges")
	_build_challenges(_right_panel)

	# 5. PAUSE MENU OVERLAY (covers everything on this screen)
	_pause_menu = PauseMenu.new()
	_pause_menu.context_line = sim_title()
	_pause_menu.on_pause_changed = _on_menu_pause_changed
	_pause_menu.resume_pressed.connect(_on_menu_resume)
	_pause_menu.restart_pressed.connect(_on_menu_restart)
	_pause_menu.settings_pressed.connect(_on_menu_settings)
	_pause_menu.exit_pressed.connect(_on_menu_exit)
	_ui_layer.add_child(_pause_menu)


## Creates a parchment-styled side panel for controls or challenges.
func _make_parchment_panel(parent: Control, title: String) -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(int(200 * _k), 0)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(int(12 * _k))
	sb.content_margin_left = int(12 * _k)
	sb.content_margin_right = int(12 * _k)
	sb.content_margin_top = int(12 * _k)
	sb.content_margin_bottom = int(12 * _k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = ThemeFactory.COLORS["gold"]
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	panel.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(8 * _k))
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	panel.add_child(vb)

	parent.add_child(panel)
	return vb


## Creates the formula panel with parchment styling.
func _make_formula_panel() -> Control:
	var panel := PanelContainer.new()
	panel.name = "FormulaPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["navy_900"]
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = int(10 * _k)
	sb.content_margin_right = int(10 * _k)
	sb.content_margin_top = int(7 * _k)
	sb.content_margin_bottom = int(7 * _k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["green_400"]
	ThemeFactory.apply_shadow(sb, "flat", 0.1)
	panel.add_theme_stylebox_override("panel", sb)

	var label := Label.new()
	label.name = "Label"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(label, "label", ThemeFactory.FONT_SIZE["xs"])
	label.add_theme_color_override("font_color", ThemeFactory.COLORS["green_300"])
	panel.add_child(label)

	return panel


## Creates a parchment-styled button (START, RESET, MARK COMPLETE).
func _make_adventure_button(text: String, type: String) -> Button:
	var btn := Button.new()
	btn.text = text.to_upper()
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	btn.custom_minimum_size = Vector2(0, maxf(48.0, 56.0 * _k))
	btn.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(btn, "button", ThemeFactory.FONT_SIZE["md"])

	var base_color: Color
	var edge_color: Color
	var fg_color := ThemeFactory.COLORS["white"]

	match type:
		"start":
		base_color = ThemeFactory.COLORS["green_600"]
		edge_color = ThemeFactory.COLORS["green_700"]
		"reset":
		base_color = ThemeFactory.COLORS["blue_600"]
		edge_color = ThemeFactory.COLORS["blue_700"]
		"complete":
		base_color = ThemeFactory.COLORS["orange_500"]
		edge_color = ThemeFactory.COLORS["orange_700"]
		_:
	base_color = ThemeFactory.COLORS["green_600"]
		edge_color = ThemeFactory.COLORS["green_700"]

	var normal_sb := StyleBoxFlat.new()
	normal_sb.bg_color = base_color
	normal_sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	normal_sb.content_margin_left = int(18 * _k)
	normal_sb.content_margin_right = int(18 * _k)
	normal_sb.content_margin_top = int(10 * _k)
	normal_sb.content_margin_bottom = int(10 * _k)
	normal_sb.border_width_left = 2
	normal_sb.border_width_right = 2
	normal_sb.border_width_top = 2
	normal_sb.border_width_bottom = 2
	normal_sb.border_color = edge_color
	ThemeFactory.apply_shadow(normal_sb, "raised", 0.16)
	btn.add_theme_stylebox_override("normal", normal_sb)

	var hover_sb := normal_sb.duplicate()
	hover_sb.bg_color = base_color.lightened(0.08)
	hover_sb.border_color = edge_color.lightened(0.2)
	ThemeFactory.apply_shadow(hover_sb, "hover", 0.18)
	btn.add_theme_stylebox_override("hover", hover_sb)

	var pressed_sb := normal_sb.duplicate()
	pressed_sb.bg_color = base_color.darkened(0.10)
	pressed_sb.border_color = edge_color
	ThemeFactory.apply_shadow(pressed_sb, "pressed", 0.10)
	btn.add_theme_stylebox_override("pressed", pressed_sb)

	var focus_sb := normal_sb.duplicate()
	focus_sb.bg_color = base_color.lightened(0.08)
	focus_sb.border_color = ThemeFactory.COLORS["cyan_500"]
	ThemeFactory.apply_shadow(focus_sb, "hover", 0.18)
	btn.add_theme_stylebox_override("focus", focus_sb)

	var disabled_sb := normal_sb.duplicate()
	disabled_sb.bg_color = ThemeFactory.COLORS["peach_300"]
	disabled_sb.border_color = ThemeFactory.COLORS["peach_600"]
	ThemeFactory.apply_shadow(disabled_sb, "flat", 0.0)
	btn.add_theme_stylebox_override("disabled", disabled_sb)

	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		btn.add_theme_color_override(st, fg_color)
	btn.add_theme_color_override("font_disabled_color", ThemeFactory.COLORS["text_muted"])

	Motion.make_interactive(btn, ThemeFactory.PRESS_SCALE, 1.025)
	return btn


# ==================================================================== TRANSPORT ROW

## Adds the START / RESET / MARK COMPLETE button row under the controls panel.
## This replaces the base class's add_transport which used RefUI.sim_button.
func add_transport(host: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(8 * _k))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(row)

	_play_btn = _make_adventure_button(Localization.t("start_sim"), "start")
	_play_btn.pressed.connect(_on_play)
	row.add_child(_play_btn)

	_reset_btn = _make_adventure_button(Localization.t("reset"), "reset")
	_reset_btn.pressed.connect(_on_reset)
	row.add_child(_reset_btn)

	_complete_btn = _make_adventure_button(Localization.t("mark_complete"), "complete")
	_complete_btn.disabled = true
	_complete_btn.pressed.connect(_on_complete)
	row.add_child(_complete_btn)


# ==================================================================== PAUSE MENU

func open_pause_menu() -> void:
	if _pause_menu == null or not is_instance_valid(_pause_menu):
		return
	if _pause_menu.is_open():
		return
	AudioManager.sfx("click")
	_pause_menu.context_line = "%s  ·  %s" % [sim_title(), sim_objective()] \
		if not sim_objective().is_empty() else sim_title()
	_pause_menu.open()

func _on_menu_pause_changed(paused: bool) -> void:
	if paused:
		if state == LabState.RUNNING:
			_paused_by_menu = true
			pause_lab()
		else:
			_paused_by_menu = false
	elif _paused_by_menu:
		_paused_by_menu = false
		start_lab()

func _on_menu_resume() -> void:
	pass

func _on_menu_restart() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	AudioManager.sfx("click")
	_on_reset()
	start_lab()

func _on_menu_settings() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	AudioManager.sfx("click")
	Router.goto("res://scenes/settings/settings.tscn?return_to_gameplay=1", "slide")

func _on_menu_exit() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	AudioManager.sfx("click")
	var popup := Popups.confirm_dialog(
		Localization.t("exit_lab_confirm"),
		Localization.t("exit_lab_desc"),
		Localization.t("exit_lab_confirm_go"),
		func() -> void:
			var dest: String = Router.back_destination()
			if dest.is_empty():
				dest = Router.choices_path()
			Router.clear_dynamic_return_for(Router.current_destination())
			if not dest.begins_with("res://scenes/discussion/"):
				if GameState != null:
					GameState.clear_discussion_return()
			Router.goto(dest, "slide"),
		Localization.t("cancel"),
		"quit",
		"coral"
	)
	Router.show_popup(popup)


# ==================================================================== ANDROID BACK

func handle_android_back() -> bool:
	return GameplayShell.handle_gameplay_back(_pause_menu)


# ==================================================================== PHYSICS LOOP

## Fixed physics tick: applies forces, reads velocities, updates HUD.
## GATED ON LabState.RUNNING - this is the ONLY place physics advances.
func _physics_process(delta: float) -> void:
	if state == LabState.RUNNING:
		_time += delta
		_simulate(delta)
		_update_hud()


## Presentation refresh - physics never advanced here.
func _process(delta: float) -> void:
	if is_instance_valid(_world_node) and _world_node.has_method("advance_time"):
		_world_node.advance_time(delta)


func _setup() -> void:
	pass


## One fixed physics step. SUBCLASS IMPLEMENTS - applies real forces to real bodies.
func _simulate(delta: float) -> void:
	pass


## Updates HUD chips from live body state. SUBCLASS IMPLEMENTS.
func _update_hud() -> void:
	pass


# ==================================================================== STATE MACHINE

## The ONLY way LabState changes. All transitions go through here.
func _set_state(next: LabState) -> void:
	if state == next:
		return
	state = next
	match state:
		LabState.IDLE:
			_play_btn_set_enabled(true, Localization.t("start_sim"))
			_pause_btn_set_enabled(false, Localization.t("pause"))
			_complete_btn_set_enabled(false)
			_freeze_bodies(false)
		LabState.RUNNING:
			_play_btn_set_enabled(false, Localization.t("start_sim"))
			_pause_btn_set_enabled(true, Localization.t("pause"))
			_freeze_bodies(false)
		LabState.PAUSED:
			_play_btn_set_enabled(true, Localization.t("resume"))
			_pause_btn_set_enabled(false, Localization.t("pause"))
			_freeze_bodies(true)
		LabState.COMPLETE:
			_play_btn_set_enabled(false, Localization.t("start_sim"))
			_pause_btn_set_enabled(false, Localization.t("pause"))
			_complete_btn_set_enabled(true)
			_freeze_bodies(true)
	lab_state_changed.emit(state)

func _play_btn_set_enabled(enabled: bool, text: String) -> void:
	if is_instance_valid(_play_btn):
		_play_btn.disabled = not enabled
		_play_btn.text = text

func _pause_btn_set_enabled(enabled: bool, text: String) -> void:
	if is_instance_valid(_pause_btn):
		_pause_btn.disabled = not enabled
		_pause_btn.text = text

func _complete_btn_set_enabled(enabled: bool) -> void:
	if is_instance_valid(_complete_btn):
		_complete_btn.disabled = not enabled

func is_running() -> bool:
	return state == LabState.RUNNING


## START lab from IDLE or PAUSED. Safe to call from PUSH button.
func start_lab() -> void:
	if state == LabState.COMPLETE:
		return
	AudioManager.sfx("sim_start")
	_set_state(LabState.RUNNING)


## PAUSE lab - freezes bodies instead of scene tree.
func pause_lab() -> void:
	if state != LabState.RUNNING:
		return
	AudioManager.sfx("click")
	_set_state(LabState.PAUSED)


## RESET lab - stops physics, clears velocity, re-seats bodies.
func _on_reset() -> void:
	AudioManager.sfx("reset")
	_time = 0.0
	_completion_emitted = false
	_set_state(LabState.IDLE)
	_reset_sim()
	_update_hud()


## COMPLETE lab - awards XP and shows reward popup.
## Idempotent: only pays once per lab per session.
const COMPLETE_XP := 15

func _on_complete() -> void:
	if is_instance_valid(_complete_btn) and _complete_btn.disabled:
		return
	if _completing:
		return
	_completing = true
	AudioManager.sfx("sim_complete")
	var first_time := not (law_id in GameState.completed_simulations)
	_mark_complete()
	var paid := COMPLETE_XP if first_time else 0
	if first_time:
		_rewarded = true
		GameState.add_xp(COMPLETE_XP)
	await get_tree().create_timer(0.2).timeout
	if not is_inside_tree():
		return
	var popup := Popups.reward_popup(Localization.t("sim_complete"),
		"+" + str(paid) + " XP" if paid > 0 else Localization.t("sim_already_done"),
		paid)
	Router.show_popup(popup)
	await popup.tree_exited
	if not is_inside_tree():
		return
	Router.leave_law_flow("slide")


## Subclass implements to record simulation completion.
func _mark_complete() -> void:
	pass


# ==================================================================== BODY FREEZE

## Freezes/Unfreezes this lab's OWN bodies. Velocities saved and restored.
var _frozen_motion: Dictionary = {}

func _freeze_bodies(frozen: bool) -> void:
	for rb in _own_bodies():
		if frozen:
		_frozen_motion[rb.get_instance_id()] = [rb.linear_velocity, rb.angular_velocity]
		rb.freeze_mode = RigidBody2D.FREEZE_MODE_KINEMATIC
		rb.freeze = true
	else:
		rb.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		rb.freeze = false
		var saved := _frozen_motion.get(rb.get_instance_id())
		if saved != null:
			_frozen_motion.erase(rb.get_instance_id())
			rb.linear_velocity = saved[0]
			rb.angular_velocity = saved[1]


## Returns ONLY this lab's RigidBody2D children.
func _own_bodies() -> Array[RigidBody2D]:
	var out: Array[RigidBody2D] = []
	if not is_inside_tree():
		return out
	_collect_bodies(self, out)
	return out

func _collect_bodies(node: Node, out: Array[RigidBody2D]) -> void:
	for n in node.get_children():
		if n is RigidBody2D:
			out.append(n as RigidBody2D)
		_collect_bodies(n, out)


## Helps physics interpolation settle after teleport (e.g., RESET).
func settle_interpolation() -> void:
	for rb in _own_bodies():
		rb.reset_physics_interpolation()


## Clean up on scene exit.
func _exit_tree() -> void:
	_frozen_motion.clear()
	if state == LabState.RUNNING or state == LabState.PAUSED:
		state = LabState.IDLE
	for rb in _own_bodies():
		rb.freeze = true
		rb.linear_velocity = Vector2.ZERO
		rb.angular_velocity = 0.0


# ==================================================================== SUBCLASS HOOKS

## Returns the simulation title for the HUD.
func sim_title() -> String:
	return "SIMULATION"


## Returns the simulation objective for the HUD (displayed under title).
func sim_objective() -> String:
	return ""


## Returns the formula string for the readout panel.
## Base returns "F = ma" - subclass overrides with law-specific formulas.
func sim_formula() -> String:
	return "F = ma"


## Sets the HUD objective text. Called by subclass when scenario changes.
func set_objective(text: String) -> void:
	if is_instance_valid(_hud_band):
		GameplayShell.set_objective(_hud_band, text)


## Builds the left control panel. SUBCLASS IMPLEMENTS.
func _build_controls_panel(host: Control) -> void:
	pass


## Builds the right challenges panel. Base provides default numbered lines.
func _build_challenges(host: Control) -> void:
	host.add_child(Label.new())
	pass


## Adds a challenge line to a panel. Used by subclasses.
func add_challenge(host: Control, index: int, text: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	host.add_child(row)
	var num := Label.new()
	num.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(num, "label", ThemeFactory.FONT_SIZE["xs"])
	num.add_theme_color_override("font_color", ThemeFactory.COLORS["text_muted"])
	num.text = "%d." % index
	num.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	num.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(num)
	var l := Label.new()
	l.add_theme_font_override("font", ThemeFactory.font(&"regular"))
	TextScale.apply_to(l, "label", ThemeFactory.FONT_SIZE["xs"])
	l.add_theme_color_override("font_color", ThemeFactory.COLORS["text_body"])
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.text = text
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	row.add_child(l)


## Creates a parchment-styled slider row. Replaces base class's add_slider.
## Returns the control hosting the slider (not the slider itself).
func add_slider(host: Control, label: String, min_v: float, max_v: float,
		value: float, step: float, suffix: String, on_change: Callable,
		decimals: int = 0) -> Control:
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 2)
	host.add_child(holder)

	var label_row := HBoxContainer.new()
	holder.add_child(label_row)
	label_row.add_child(Label.new().set("text", label)).add_theme_font_override("font", ThemeFactory.font(&"bold"))
	var grow := Control.new()
	grow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label_row.add_child(grow)
	var val := Label.new()
	val.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(val, "label", ThemeFactory.FONT_SIZE["xs"])
	val.add_theme_color_override("font_color", ThemeFactory.COLORS["blue_600"])
	val.text = "%s%s" % [_fmt(value, decimals), suffix]
	label_row.add_child(val)

	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(0, maxf(16.0, 20.0 * _k))
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(func(v: float) -> void:
		val.text = "%s%s" % [_fmt(v, decimals), suffix]
		if on_change.is_valid():
			on_change.call(v))
	holder.add_child(s)
	return holder


## Formats a float. Base rounds to int if decimals=0.
func _fmt(v: float, decimals: int = 0) -> String:
	if decimals > 0:
		return String.num(v, decimals)
	return str(int(round(v))


## Creates a HUD chip (green/blue labels for physics values).
func add_hud_chip(key: String) -> Label:
	var chip := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = int(8 * _k)
	sb.content_margin_right = int(8 * _k)
	sb.content_margin_top = int(4 * _k)
	sb.content_margin_bottom = int(4 * _k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["green_400"]
	ThemeFactory.apply_shadow(sb, "flat", 0.08)
	chip.add_theme_stylebox_override("panel", sb)
chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	chip.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_hud.add_child(chip)
	var l := Label.new()
	l.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(l, "label", ThemeFactory.FONT_SIZE["xs"])
	l.add_theme_color_override("font_color", ThemeFactory.COLORS["green_300"])
	l.text = key
chip.add_child(l)
	_fit_hud()
	return l


## Updates a HUD chip's text. Safe to call every physics tick.
func set_hud(label: Label, text: String) -> void:
	if is_instance_valid(label):
		label.text = text


func _fit_hud() -> void:
	if _hud == null or not is_instance_valid(_hud):
		return
var want := _hud.get_combined_minimum_size().y + int(8 * _k)
	_hud.offset_top = -want


## Activity probe for pause test - returns first body's position and lab time.
func _activity_probe() -> Vector2:
	var first := Vector2(NAN, NAN)
for rb in _own_bodies():
		first = rb.position
		break
return Vector2(first.x, _time)


# ==================================================================== SUBCLASS SUPPORT

## _on_play called when START is pressed. Base calls start_lab().
func _on_play() -> void:
	start_lab()


## _on_pause called when PAUSE is pressed. Base calls pause_lab().
func _on_pause() -> void:
	pause_lab()


## _reset_sim resets lab-specific physics. Base does nothing.
func _reset_sim() -> void:
	pass


## _simulate applies forces for this lab's scenario. Base does nothing.
func _simulate(delta: float) -> void:
	pass


## _update_hud updates chips for this lab's scenario. Base does nothing.
func _update_hud() -> void:
	pass


## _build_controls_panel builds left controls. Base does nothing.
func _build_controls_panel(host: Control) -> void:
	pass


## _build_challenges builds right panel. Base does nothing.
func _build_challenges(host: Control) -> void:
	pass


## Add a caption (section header) inside a control panel.
func add_caption(host: Control, text: String) -> void:
	host.add_child(Label.new().set("text", text).set("horizontal_alignment", HORIZONTAL_ALIGNMENT_LEFT)).add_theme_font_override("font", ThemeFactory.font(&"black")).add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])