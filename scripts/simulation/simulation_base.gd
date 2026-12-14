extends Control

## Shared simulation frame.
##
## Reference composition (adventure game, board screens 10, 14, 15):
##   - teal/cyan adventure world behind the apparatus
##   - a compact premium gameplay HUD: Newton's Playground brand plate,
##     law title/subtitle banner, live XP pill, profile chip when the width
##     permits, Settings gear, and the ONE pause control used for exit
##   - LEFT  : a parchment control board under an EXPERIMENT CONTROLS plate
##   - CENTER: gold-framed simulation stage with the formula instrument and
##     live physics plates along the bottom edge
##   - RIGHT : a parchment learning panel with objective, inquiry challenges
##     and observation log sections
##   - START / RESET stay in the LEFT panel footer. There is no MARK COMPLETE
##     button: the lab's own completion condition records the result and opens
##     the game-style completion board by itself
##
## Subclasses only implement _build_controls_panel() and _build_challenges();
## physics remains owned by the law-specific classes.

var _time: float = 0.0
var _k: float = 1.0
var _compact_view: bool = false

## Explicit lab lifecycle (brief sections 27, 28, 30).
##
## ## Why the enum and not a bool
##
## There used to be a bare `running` flag *and* this enum, side by side, and
## they disagreed. sim_first's PUSH handler set the bool but never touched
## `state`, and `_physics_process` gates on `state == RUNNING` - so pressing
## PUSH silently did nothing. sim_third cleared the bool on completion without
## setting `COMPLETE`, so `_simulate` kept running.
##
## There is now exactly one source of truth. `state` is it. Nothing else in the
## project stores "is this lab running", and every transition goes through
## `_set_state()` so the button row and the body's freeze flag cannot fall out
## of step with it.
enum LabState { IDLE, RUNNING, PAUSED, COMPLETE }
var state: LabState = LabState.IDLE

## Raised on every lifecycle transition. Lets a test - or a subclass - observe
## the machine without reaching into private fields.
signal lab_state_changed(new_state: LabState)
## Raised exactly once per experiment, on the RUNNING -> COMPLETE edge.
signal lab_completed

# --- lifecycle diagnostics ---------------------------------------------
## Structured, low-volume lifecycle logging (`SIM_OPENED`, `SIM_STARTED`,
## `SIM_PAUSED`, `SIM_RESUMED`, `SIM_RESET`, `SIM_ERROR`, `SIM_CLEANUP`,
## `SIM_EXITED`). Off in a normal run; on in debug builds and whenever
## `--sim-log` is passed, which is what a crash report from a device needs.
## Nothing here logs per frame, and no student data is ever included.
var _sim_diag: bool = false
var _sim_id: String = "sim"
## Latched when the completion reward has been paid, so a replay or a resume
## cannot pay the same points twice.
var _rewarded: bool = false
## Latched once the automatic completion sequence has started, so a second
## trigger cannot run it - and its navigation - twice.
var _completing: bool = false

## Guards the completion edge. The old code called `_on_sim_finished()` from
## inside `_simulate`, which kept being called on the frame after completion,
## which fired `sim_complete` about sixty times a second and never stopped.
## Completion is now an edge: entering COMPLETE emits once, and only once.
var _completion_emitted: bool = false

var _stage: Control
var _stage_slot: Control
var _controls_slot: Control
var _challenges_slot: Control
var _formula_label: Label
## Live physics read-out chips. An `HFlowContainer` so a lab that publishes many
## chips wraps them instead of running off the stage.
var _hud: HFlowContainer

## Development-only physics overlay. Inert unless a run passes
## `--physics-debug`; see `scripts/simulation/physics_debug.gd`.
var _phys_debug: Control
var _world_node: LearningHubWorld
## Physics-sound layer. Created here so every lab gets identical loop budgets,
## cooldowns and lifecycle handling instead of five private implementations.
const SimAudioScript := preload("res://scripts/audio/sim_audio.gd")
var _sim_audio: Node

## Large live analysis read-out at the bottom of the learning panel. Assigned
## by `add_analysis_card()` during layout; subclasses write it from
## `_update_hud()` when their law's headline value changes.
var _analysis_value: Label
var _analysis_detail: Label
## The card that owns the two labels above. Hidden on a narrow learning panel,
## where there is no room for a second large read-out and it would push the
## observation log out of the scrolling strip.
var _analysis_card: Control

var _play_btn: Button
var _pause_btn: Button
var _reset_btn: Button

## The one in-game PAUSE overlay, shared with the quiz by `PauseMenu`.
##
## It lives on this screen rather than in the Router's popup layer because it is
## gameplay, not a dialog: it has to be able to freeze the bodies behind it, and
## it has to stay put while the learner restarts or leaves.
var _pause_menu: PauseMenu
## The gameplay HUD band, so a subclass can retitle its objective mid-run.
var _hud_band: Control
## True when the pause overlay is the thing that stopped the lab, so closing it
## resumes rather than leaving the lab paused with no way back.
var _paused_by_menu: bool = false

## Law this simulation belongs to, used for its back target (section 11).
var law_id: String = "first"

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_sim_diag = OS.is_debug_build() \
		or OS.get_cmdline_args().has("--sim-log") \
		or OS.get_cmdline_user_args().has("--sim-log")
	_k = clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	law_id = _detect_law()
	_sim_id = "%s(%s)" % [str(scene_file_path.get_file().get_basename()), law_id]
	_sim_log("SIM_OPENED", "session=%d viewport=%s"
		% [GameState.current_session, str(get_viewport_rect().size)])
	GameState.set_current_law(law_id)
	AudioManager.play_music(AudioManager.MUSIC_SIM)
	# NOTE: this node used to be PROCESS_MODE_ALWAYS so it would keep running
	# while the scene tree was paused. It no longer pauses the tree at all
	# (see `_freeze_bodies`), so it runs at the normal rate like everything
	# else and nothing has to be exempted.
	# Audio is created before `_setup()`: a lab may seat bodies and trigger a
	# first sound from its setup, and a null layer there would be a silent
	# special case.
	_sim_audio = SimAudioScript.new()
	_sim_audio.name = "SimAudio"
	add_child(_sim_audio)
	_sim_audio.preload_common()
	# BEFORE `_build_layout()`: the debug overlay's `_ready()` reads the flag
	# when the layout instantiates it.
	_enable_physics_debug()
	_build_layout()
	_setup()
	# The lab opens IDLE, so `_set_state(IDLE)` never fires on entry and the
	# footer plate keeps its creation word. Set the idle word now that the
	# lab has built its own controls, so the footer names the law's main
	# action (HOLD TO PUSH, RELEASE) from the first frame rather than START.
	if is_instance_valid(_play_btn) and state == LabState.IDLE:
		_play_btn.text = transport_primary_text()
	_update_hud()
	_sim_log("SIM_INITIALIZED", "state=%s" % LabState.keys()[state])

## One structured lifecycle line. Never called from `_simulate`/`_process`, so
## it cannot flood the log, and it prints nothing at all unless diagnostics are
## on. The detail carries state names and counts only - never student data.
func _sim_log(tag: String, detail: String = "") -> void:
	if not _sim_diag:
		return
	if detail.is_empty():
		print("[%s] %s" % [tag, _sim_id])
	else:
		print("[%s] %s %s" % [tag, _sim_id, detail])

## Turns the collider overlay on for this run if `--physics-debug` was passed.
##
## This has to happen BEFORE `_build_layout()`, because `_build_layout()`
## instantiates the overlay and its `_ready()` reads the flag and calls
## `set_process()`. It used to run afterwards, so the flag was set three lines
## too late and the overlay stayed invisible for the whole session.
func _enable_physics_debug() -> void:
	if OS.get_cmdline_user_args().has("--physics-debug"):
		(load("res://scripts/simulation/physics_debug.gd") as GDScript).set("enabled", true)

## Works out which law this simulation is, from the `?law=` route parameter or
## the active law context, so Back always returns to the right hub.
func _detect_law() -> String:
	var want := str(Router.nav_params.get("law", ""))
	if want.is_empty():
		want = GameState.current_law
	if want.is_empty():
		want = "first"
	return want

# ------------------------------------------------------------------ layout

func _build_layout() -> void:
	# Reuse the Learning Hub landscape so Simulation belongs to the same world.
	# This full-screen backdrop is behind every panel and ignores pointer input.
	_world_node = LearningHubWorld.new()
	_world_node.name = "SimulationWorld"
	_world_node.k = _k
	_world_node.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_world_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world_node)

	var view_w: float = get_viewport_rect().size.x
	var view_h: float = get_viewport_rect().size.y
	var compact: bool = view_w < 900.0 or view_h < 620.0
	_compact_view = compact
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", int(2 if compact else 4))
	margin.add_theme_constant_override("margin_right", int(2 if compact else 4))
	margin.add_theme_constant_override("margin_top", int(2 if compact else 4))
	margin.add_theme_constant_override("margin_bottom", int(2 if compact else 4))
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", int(2 * _k) if compact else int(4 * _k))
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(root)

	# ---- premium Simulation HUD -----------------------------------------
	# Simulation exit/navigation remains unified through Pause -> Exit Game.
	# The Settings gear opens the shared Settings screen and returns to gameplay;
	# no separate Back arrow is reintroduced.
	var hud := GameplayShell.hud(sim_title(), sim_objective(), _k, true, true,
		sim_subtitle(), sim_glyph(), _law_glyph_color(),
		get_viewport_rect().size.x)
	_hud_band = hud[0]
	_hud_band.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(_hud_band)
	var pause_btn: Button = hud[1]
	pause_btn.pressed.connect(open_pause_menu)
	var settings_btn: Button = _hud_band.find_child("SettingsButton", true, false) as Button
	if settings_btn != null:
		settings_btn.pressed.connect(_on_hud_settings)

	# ---- three columns ----------------------------------------------------
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", int(3 * _k) if compact else int(6 * _k))
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(cols)

	# LEFT: controls. The fixed EXPERIMENT CONTROLS plate stays outside the
	# scrolling body; the body scrolls when several experiments are visible at
	# once, so the board identity and footer actions never clip away.
	#
	# Client-update laboratories opt into `sim_wide_stage()`: the simulation is
	# the lesson there, so both side panels give the stage extra width instead
	# of keeping the generic three-equal-column proportions.
	var wide: bool = sim_wide_stage()
	var left_frac: float = 0.19 if wide else (0.255 if compact else 0.225)
	var right_frac: float = 0.165 if wide else (0.195 if compact else 0.205)
	var left_w: int = int(clampf(view_w * left_frac,
		148.0 if compact else 164.0, 292.0))
	var right_w: int = int(clampf(view_w * right_frac,
		100.0 if compact else 112.0, 272.0))
	_controls_slot = _add_adventure_panel(cols, left_w,
		Localization.t("experiment_controls"), "sliders", _law_accent(),
		"ExperimentControlBoard", wide or (compact and view_h < 330.0))
	_controls_slot.size_flags_stretch_ratio = 1.0
	_build_controls_panel(_controls_slot)

	# CENTER: stage. The stage remains transparent so the adventure world shows
	# through, while a painted frame makes it read as the instrument.
	_stage_slot = Control.new()
	_stage_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_slot.size_flags_stretch_ratio = 3.1 if wide else 2.35
	_stage_slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stage_slot.clip_contents = true
	cols.add_child(_stage_slot)

	_stage = Control.new()
	_stage.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_slot.add_child(_stage)

	# Formula instrument in the top-left of the stage.
	var readout := PanelContainer.new()
	readout.set_anchors_preset(Control.PRESET_TOP_LEFT)
	readout.position = Vector2(int(10 * _k), int(10 * _k))
	var rsb := StyleBoxFlat.new()
	rsb.bg_color = Color(AdventureHud.NAVY, 0.96)
	rsb.set_corner_radius_all(int(maxf(7.0, 9.0 * _k)))
	rsb.content_margin_left = int(10 * _k)
	rsb.content_margin_right = int(10 * _k)
	rsb.content_margin_top = int(7 * _k)
	rsb.content_margin_bottom = int(7 * _k)
	rsb.border_width_left = 2
	rsb.border_width_right = 2
	rsb.border_width_top = 2
	rsb.border_width_bottom = 2
	rsb.border_color = _law_accent()
	ThemeFactory.apply_shadow(rsb, "raised", 0.22)
	readout.add_theme_stylebox_override("panel", rsb)
	_stage_slot.add_child(readout)
	if compact:
		# The stage is the experiment. At extreme landscape sizes the formula is
		# hidden rather than lying over the bodies or swallowing the view.
		readout.visible = false
	_formula_label = UIKit.label(sim_formula(), int(11 * _k),
		AdventureHud.GOLD_LIGHT, &"black")
	_formula_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_formula_label.custom_minimum_size = Vector2(maxf(150.0, 175.0 * _k), 0)
	readout.add_child(_formula_label)

	# Live physics HUD: dark navy instrument plates along the bottom edge.
	_hud = HFlowContainer.new()
	_hud.add_theme_constant_override("h_separation", int(6 * _k))
	_hud.add_theme_constant_override("v_separation", int(4 * _k))
	_hud.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_hud.offset_left = int(10 * _k)
	_hud.offset_right = -int(10 * _k)
	_hud.offset_bottom = -int(8 * _k)
	_hud.offset_top = -int(30 * _k)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_slot.add_child(_hud)
	# Recompute the band height every time the flow container re-sorts (on chip
	# add and on resize), which is the only moment the row count can change.
	_hud.sort_children.connect(_fit_hud)

	# Development-only physics overlay.
	_phys_debug = preload("res://scripts/simulation/physics_debug.gd").new()
	_stage_slot.add_child(_phys_debug)

	var frame := StageFrame.new()
	frame.name = "StageFrame"
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.law_color = _law_accent()
	frame.k = _k
	_stage_slot.add_child(frame)

	# RIGHT: learning and inquiry panel.
	_challenges_slot = _add_adventure_panel(cols, right_w,
		Localization.t("learning_panel"), "bulb", _law_accent(),
		"LearningInquiryBoard", true)
	_challenges_slot.size_flags_stretch_ratio = 1.0
	_add_objective_card(_challenges_slot)
	_build_challenges(_challenges_slot)
	# Compact landscape has no spare column height: the learning panel is a
	# narrow scrolling strip there, and the card would push the observation
	# log out of view. It is a large-screen reading, so it appears only where
	# there is room for it.
	if sim_analysis_enabled():
		var card: Array[Label] = add_analysis_card(_challenges_slot)
		_analysis_value = card[0]
		_analysis_detail = card[1]
		get_window().size_changed.connect(_layout_analysis_card)
		_layout_analysis_card.call_deferred()

	# ---- the pause overlay, over everything on this screen ---------------
	_pause_menu = PauseMenu.new()
	_pause_menu.context_line = sim_title()
	_pause_menu.exit_label = Localization.t("exit_game")
	_pause_menu.on_pause_changed = _on_menu_pause_changed
	_pause_menu.resume_pressed.connect(_on_menu_resume)
	_pause_menu.restart_pressed.connect(_on_menu_restart)
	_pause_menu.settings_pressed.connect(_on_menu_settings)
	_pause_menu.exit_pressed.connect(_on_menu_exit)
	add_child(_pause_menu)

## One HUD chip. Values are written by `set_hud()` from the live body state.
##
## The chip sizes to its own text minimum, not to a fixed width. A fixed
## 64 px did not fit "p: +0.00 kg·m/s" at compact sizes, so the label cut the
## unit with an ellipsis and a learner could not read the momentum total.
## Sizing to content keeps every chip whole; the HFlowContainer wraps the
## row when the wider plates need a second line, and `_fit_hud` re-seats
## the band. Short chips stay short, so the row does not waste stage width
## on empty plate space.
func add_hud_chip(key: String) -> Label:
	var chip := PanelContainer.new()
	chip.custom_minimum_size = Vector2(0.0, 0.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(AdventureHud.NAVY, 0.96)
	sb.set_corner_radius_all(int(maxf(6.0, 8.0 * _k)))
	var margin_pad: int = 3 if _compact_view else int(8 * _k)
	sb.content_margin_left = margin_pad
	sb.content_margin_right = margin_pad
	sb.content_margin_top = int(4 * _k) if _compact_view else int(5 * _k)
	sb.content_margin_bottom = int(4 * _k) if _compact_view else int(5 * _k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = _law_accent()
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	var normalized_key := key.to_lower().trim_suffix(":").strip_edges()
	var compact_duplicate := _compact_view and normalized_key == "v mph"
	var compact_noise := _compact_view and normalized_key == "dist"
	var compact_second_accel := _compact_view and law_id == "second" \
		and normalized_key.begins_with("a ")
	var compact_second_trial_b := _compact_view and law_id == "second" \
		and (normalized_key == "m b" or normalized_key == "v b")
	var ultra_second := law_id == "second" \
		and get_viewport_rect().size.y <= 330.0 \
		and (normalized_key.begins_with("m ") or normalized_key.begins_with("v "))
	chip.visible = not (compact_duplicate or compact_noise or compact_second_accel \
		or compact_second_trial_b or ultra_second)
	chip.tooltip_text = key
	chip.add_theme_stylebox_override("panel", sb)
	var l := UIKit.label(key, maxi(10, int(12 * _k)), AdventureHud.GOLD_LIGHT, &"black")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.custom_minimum_size = Vector2(0, 0)
	# No clip and no ellipsis: the plate grows to hold the whole reading, so
	# a long unit such as kg·m/s is never cut at small sizes.
	l.clip_text = false
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	chip.add_child(l)
	_hud.add_child(chip)
	# Re-seat the band after every chip, because the number of ROWS it needs is
	# only known once the container has laid out, and a fixed height clipped the
	# second row on a short screen.
	_fit_hud.call_deferred()
	return l

## Grows the HUD band upwards by however many rows it actually needs.
##
## `get_combined_minimum_size()` on an HFlowContainer always reports ONE row,
## even when the chips have wrapped onto three. Reading the laid-out children
## instead is what stopped the second row from being cut off at 800x480.
var _fitting_hud: bool = false

func _fit_hud() -> void:
	if _fitting_hud or _hud == null or not is_instance_valid(_hud):
		return
	_fitting_hud = true
	var rows_bottom: float = 0.0
	for child in _hud.get_children():
		if child is Control and (child as Control).visible:
			var c := child as Control
			rows_bottom = maxf(rows_bottom, c.position.y + c.size.y)
	if rows_bottom <= 0.0:
		rows_bottom = _hud.get_combined_minimum_size().y
	# 10 px of breathing room under the last row keeps the plate border inside
	# the stage frame at every supported size.
	_hud.offset_top = -(rows_bottom + int(10 * _k))
	_fitting_hud = false

func _law_accent() -> Color:
	match law_id:
		"second":
			return ThemeFactory.COLORS["blue_500"]
		"third":
			return ThemeFactory.COLORS["orange_600"]
		_:
			return ThemeFactory.COLORS["green_600"]

func _law_glyph_color() -> Color:
	match law_id:
		"second":
			return ThemeFactory.COLORS["blue_600"]
		"third":
			return ThemeFactory.COLORS["orange_600"]
		_:
			return ThemeFactory.COLORS["green_600"]

## The law-specific subtitle printed inside the adventure banner. Subclasses
## override this only for presentation; the physics is unaffected.
func sim_subtitle() -> String:
	return Localization.t("experiment_playground")

## Client-update laboratories set this true so the simulation stage takes the
## largest reasonable share of the width and the controls stay compact.
func sim_wide_stage() -> bool:
	return false

## One shared layout, three law identities. The banner pictograms come from
## AdventurePanel's primitive glyph set.
func sim_glyph() -> String:
	match law_id:
		"second":
			return "cart"
		"third":
			return "arrows"
		_:
			return "bus"

## Settings from the HUD gear. Pause -> Exit Game remains the navigation route;
## this simply opens the shared Settings screen and returns to gameplay. A
## running lab is paused first so physics never continues behind Settings.
func _on_hud_settings() -> void:
	if state == LabState.RUNNING:
		pause_lab()
	AudioManager.sfx("click")
	Router.goto("res://scenes/settings/settings.tscn?return_to_gameplay=1", "slide")

## Shows or hides a whole HUD chip, including its navy plate.
##
## `add_hud_chip()` returns the inner Label, not the PanelContainer that owns
## the plate, so `label.visible = false` leaves an empty pill on the stage. A
## lab that swaps in a different read-out (Session 3's trials lab hides the
## race chips) needs the plate to go too.
func set_hud_chip_visible(label: Label, shown: bool) -> void:
	if not is_instance_valid(label):
		return
	var plate: Node = label.get_parent()
	if plate is Control:
		(plate as Control).visible = shown

## Writes a HUD chip's text. Safe to call every frame.
func set_hud(label: Label, text: String) -> void:
	if not is_instance_valid(label):
		return
	# Assigning `.text` forces a relayout even when nothing changed, and this
	# runs every physics tick. Skip the assignment when the string is the same.
	if label.text == text:
		return
	label.text = text

## Adds the warm parchment side panel to `parent` and returns its scrollable
## body. The fixed plate is the board's identity; the body is what subclasses
## fill. Transport controls are appended by the base class outside the scroll
## area, so Start/Reset/Complete remain reachable at every size.
func _add_adventure_panel(parent: Control, width: int, title: String,
		icon_kind: String, accent: Color, panel_name: String = "",
		allow_scroll: bool = false) -> VBoxContainer:
	var p := PanelContainer.new()
	if not panel_name.is_empty():
		p.name = panel_name
	p.clip_contents = true
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(maxf(10.0, 14.0 * _k)))
	sb.content_margin_left = int(6 * _k)
	sb.content_margin_right = int(6 * _k)
	sb.content_margin_top = int(5 * _k)
	sb.content_margin_bottom = int(5 * _k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 4
	sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size = Vector2(width, 0)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(p)

	var panel_content := VBoxContainer.new()
	panel_content.add_theme_constant_override("separation", int(2 * _k))
	panel_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_child(panel_content)
	panel_content.add_child(_section_header(title, icon_kind, accent))

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_SHRINK_BEGIN if allow_scroll else Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", int(2 * _k))
	if allow_scroll:
		var scroll := ScrollContainer.new()
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.follow_focus = true
		panel_content.add_child(scroll)
		scroll.add_child(vb)
	else:
		panel_content.add_child(vb)
	vb.set_meta("transport_footer", panel_content)
	return vb

## A fixed section plate used by the control and learning panels.
func _section_header(title: String, icon_kind: String, accent: Color) -> Control:
	var plate := PanelContainer.new()
	plate.custom_minimum_size = Vector2(0, maxf(32.0, 36.0 * _k))
	var sb := StyleBoxFlat.new()
	sb.bg_color = accent.darkened(0.08)
	sb.set_corner_radius_all(int(maxf(8.0, 11.0 * _k)))
	sb.content_margin_left = int(8 * _k)
	sb.content_margin_right = int(8 * _k)
	sb.content_margin_top = int(4 * _k)
	sb.content_margin_bottom = int(4 * _k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = accent.darkened(0.32)
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	plate.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(6 * _k))
	plate.add_child(row)
	var icon = IconGlyph.new()
	icon.kind = icon_kind
	icon.color = ThemeFactory.COLORS["white"]
	icon.stroke = maxf(1.6, 2.1 * _k)
	icon.custom_minimum_size = Vector2(maxf(20.0, 24.0 * _k), maxf(20.0, 24.0 * _k))
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var label := UIKit.label(title.to_upper(), maxi(12, int(13 * _k)),
		ThemeFactory.COLORS["white"], &"black")
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(label)
	return plate

# ------------------------------------------------------------------ shared widgets

func sim_title() -> String:
	return "SIMULATION"

func sim_formula() -> String:
	return "F = ma"

## One line under the HUD title saying what the learner is being asked to do.
## Empty by default, so a lab with no single objective simply shows its name.
func sim_objective() -> String:
	return ""

## Whether the learning panel ends with the large live analysis card. Every
## law has one headline quantity worth restating at arm's length; a lab whose
## panel already opens with its own analysis section (sessions 6-8) turns it
## off rather than printing the heading twice.
func sim_analysis_enabled() -> bool:
	return true

## Retitles the HUD's objective line. Subclasses call this when the scenario
## moves on ("give it a push" -> "now brake it"), so the thing being asked for is
## always on screen instead of in a panel the learner has to look away from.
func set_objective(text: String) -> void:
	GameplayShell.set_objective(_hud_band, text)

## Updates the objective the learner can actually SEE (the objective card in
## the learning panel) as well as the accessibility line. A lab whose activity
## changes in place needs both: the HUD's hidden Objective label alone left the
## visible card naming the activity the learner had already left.
func set_objective_card(text: String) -> void:
	set_objective(text)
	if _challenges_slot == null or not is_instance_valid(_challenges_slot):
		return
	var label := _challenges_slot.find_child("ObjectiveText", true, false) as Label
	if label != null:
		label.text = text

## LEFT panel content, implemented per simulation.
func _build_controls_panel(host: Control) -> void:
	pass

## RIGHT panel content, implemented per simulation.
func _build_challenges(host: Control) -> void:
	var t := UIKit.label(Localization.t("inquiry_challenges").to_upper(),
		int(11 * _k), ThemeFactory.COLORS["text_dark"], &"black")
	host.add_child(t)
	for i in 3:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 5)
		host.add_child(row)
		row.add_child(UIKit.label("%d." % (i + 1), int(11 * _k),
			ThemeFactory.COLORS["text_muted"], &"bold"))
		var l := UIKit.label("", int(11 * _k),
			ThemeFactory.COLORS["text_body"], &"regular")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)

## Numbered challenge line, used by subclasses.
func add_challenge(host: Control, index: int, text: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(8 * _k))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(row)

	var badge := PanelContainer.new()
	badge.custom_minimum_size = Vector2(maxf(28.0, 34.0 * _k), maxf(28.0, 34.0 * _k))
	badge.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var badge_sb := StyleBoxFlat.new()
	badge_sb.bg_color = _law_accent().darkened(0.08)
	badge_sb.set_corner_radius_all(int(maxf(14.0, 17.0 * _k)))
	badge_sb.content_margin_left = 0
	badge_sb.content_margin_right = 0
	badge_sb.content_margin_top = 0
	badge_sb.content_margin_bottom = 0
	badge_sb.border_width_left = 2
	badge_sb.border_width_right = 2
	badge_sb.border_width_top = 2
	badge_sb.border_width_bottom = 2
	badge_sb.border_color = AdventureHud.GOLD_DEEP
	badge.add_theme_stylebox_override("panel", badge_sb)
	var badge_label := UIKit.label(str(index), int(12 * _k),
		ThemeFactory.COLORS["white"], &"black")
	badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(badge_label)
	row.add_child(badge)

	var l := UIKit.label(text, maxi(11, int(12 * _k)), AdventureHud.NAVY, &"semibold")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(l)

func _add_objective_card(host: Control) -> void:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FFF8E8")
	sb.set_corner_radius_all(int(maxf(8.0, 10.0 * _k)))
	sb.content_margin_left = int(8 * _k)
	sb.content_margin_right = int(8 * _k)
	sb.content_margin_top = int(6 * _k)
	sb.content_margin_bottom = int(6 * _k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = AdventureHud.GOLD
	sb.border_width_left = maxi(2, int(6 * _k))
	ThemeFactory.apply_shadow(sb, "raised", 0.10)
	card.add_theme_stylebox_override("panel", sb)
	host.add_child(card)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", int(4 * _k))
	card.add_child(content)
	content.add_child(_mini_section_header(Localization.t("gameplay_objective"),
		"target", _law_accent()))
	var objective := UIKit.label(sim_objective(), int(11 * _k),
		AdventureHud.NAVY, &"bold")
	objective.name = "ObjectiveText"
	objective.autowrap_mode = TextServer.AUTOWRAP_WORD
	content.add_child(objective)
	# Guided steps: LOOK -> CHANGE -> PLAY -> WATCH. Short lines, one idea
	# each, in the scrollable learning panel (never the fixed left rail).
	# Highlight follows lab state: IDLE = step 3 (Play) is active; RUNNING =
	# step 4 (Watch); COMPLETE = all done. Compact keeps step 3 only.
	var steps := VBoxContainer.new()
	steps.add_theme_constant_override("separation", int(2 * _k))
	steps.name = "GuideSteps"
	content.add_child(steps)
	var s1 := _guide_step(steps, Localization.t("guide_look"))
	var s2 := _guide_step(steps, Localization.t("guide_change"))
	var s3 := _guide_step(steps, "3 · %s" % guide_play_text())
	var s4 := _guide_step(steps, Localization.t("guide_watch"))
	if _compact_view:
		s1.visible = false
		s2.visible = false
		s4.visible = false
	_guide_steps = [s1, s2, s3, s4]
	_refresh_guide_steps(state)
	lab_state_changed.connect(_refresh_guide_steps)

## The law's main action in child words, for guide step 3. Default is the
## shared transport START. Second Law overrides (hold to push); Third
## overrides (release the spring) — each names its real main action.
func guide_play_text() -> String:
	return Localization.t("tap_to_start")

var _guide_steps: Array[Label] = []

func _guide_step(host: Control, text: String) -> Label:
	var l := UIKit.label(text, maxi(10, int(11 * _k)),
		ThemeFactory.COLORS["text_muted"], &"bold")
	l.name = "GuideStep"
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	host.add_child(l)
	return l

func _refresh_guide_steps(s: LabState) -> void:
	var active: int = 2
	if s == LabState.RUNNING:
		active = 3
	elif s == LabState.COMPLETE:
		active = 4
	for i in _guide_steps.size():
		var l := _guide_steps[i]
		if not is_instance_valid(l):
			continue
		if i == active:
			l.add_theme_color_override("font_color", _law_accent().darkened(0.25))
		elif s == LabState.COMPLETE:
			l.add_theme_color_override("font_color", ThemeFactory.COLORS["text_body"])
		else:
			l.add_theme_color_override("font_color", ThemeFactory.COLORS["text_muted"])

## A quiet GROUP HEADING inside the experiment-control rail.
##
## The rail holds several kinds of control - worked examples, one block per
## trial, a shared surface - and without a heading they read as one undivided
## column of buttons. This draws a small law-coloured bar, the group name in
## upper case, and a hairline rule, so the eye can find "Trial B" without
## reading every label. It is deliberately quieter than `_section_header`:
## that one names the whole panel, this one splits the panel into parts.
##
## The heading is decorative: it takes no mouse input and no focus, so it can
## never become a control by accident.
func control_group(host: Control, title: String) -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", int(maxf(1.0, 2.0 * _k)))
	box.set_meta("role", "control_group")

	var top_gap := Control.new()
	top_gap.custom_minimum_size = Vector2(0, maxf(4.0, 5.0 * _k))
	top_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(top_gap)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * _k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)

	var bar := ColorRect.new()
	bar.color = _law_accent().darkened(0.10)
	bar.custom_minimum_size = Vector2(maxf(3.0, 4.0 * _k), maxf(11.0, 13.0 * _k))
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar)

	var label := UIKit.label(title.to_upper(), maxi(10, int(11 * _k)),
		AdventureHud.NAVY, &"black")
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(label)

	var rule := ColorRect.new()
	rule.color = Color(_law_accent().darkened(0.10), 0.35)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(rule)

	host.add_child(box)
	return box

## A compact heading for objective, inquiry and observation sections. It is
## inset on purpose: the panel owns the outer board, cards own the inner
## sections, so the copy remains short and readable on a narrow screen.
func _mini_section_header(title: String, icon_kind: String, accent: Color) -> Control:
	var plate := PanelContainer.new()
	plate.custom_minimum_size = Vector2(0, maxf(28.0, 30.0 * _k))
	var sb := StyleBoxFlat.new()
	sb.bg_color = accent.darkened(0.12)
	sb.set_corner_radius_all(int(maxf(6.0, 8.0 * _k)))
	sb.content_margin_left = int(6 * _k)
	sb.content_margin_right = int(6 * _k)
	sb.content_margin_top = int(2 * _k)
	sb.content_margin_bottom = int(2 * _k)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = accent.darkened(0.34)
	plate.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(5 * _k))
	plate.add_child(row)
	var icon = IconGlyph.new()
	icon.kind = icon_kind
	icon.color = ThemeFactory.COLORS["white"]
	icon.stroke = maxf(1.3, 1.7 * _k)
	icon.custom_minimum_size = Vector2(maxf(15.0, 18.0 * _k), maxf(15.0, 18.0 * _k))
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var label := UIKit.label(title.to_upper(), maxi(10, int(10 * _k)),
		ThemeFactory.COLORS["white"], &"black")
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	return plate

## Wraps a fully built compact control body in touch-sized tabs. `boundaries`
## carries the 0-based child count at the end of each tab; the final tab takes
## all remaining children.
func _wrap_compact_tabs_many(host: Control, content: Control,
		labels: Array[String], boundaries: Array[int]) -> void:
	var tabs := SegmentedTabs.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	host.add_child(tabs)
	var panes := tabs.build(labels)
	var pane_index := 0
	var index := 0
	for child in content.get_children():
		content.remove_child(child)
		if pane_index < boundaries.size() and index == boundaries[pane_index]:
			pane_index += 1
		# The boundary list is caller-supplied; a list longer than the tab
		# list must not index past the panes it has.
		pane_index = mini(pane_index, panes.size() - 1)
		panes[pane_index].add_child(child)
		index += 1
	# `content` was only a staging container: its children now live in the tab
	# panes and it was never added to the tree, so nothing else can ever free
	# it. Every compact rebuild used to leak one of these (measured: 22 orphan
	# nodes after a stress run at 568x320, 0 at 1280x720).
	content.free()

## Wraps a fully built compact control body in touch-sized tabs. The split
## index is based on the construction order used by the caller and is expressed
## in controls, so labels and sliders preceding it form the first tab.
func _wrap_compact_tabs(host: Control, content: Control, labels: Array[String],
		split_index: int) -> void:
	_wrap_compact_tabs_many(host, content, labels, [split_index])

## Large, readable slider row for touch screens.
##
## The handle texture is generated once per slider because Godot's HSlider
## theme requires a Texture2D for grabbers. It is a navy-rimmed parchment or
## law-coloured knob; the track and filled area use the same law accent.
func add_slider(host: Control, label: String, min_v: float, max_v: float,
		value: float, step: float, suffix: String, on_change: Callable,
		decimals: int = 0, hint: String = "") -> Control:
	# Compact widths put the caption and the reading on one line ABOVE a
	# full-width slider. The single-row layout needs caption + track + reading
	# to fit side by side, and on an 800 px-wide landscape phone the panel is
	# only ~200 px wide: the track's minimum plus the reading overflowed the
	# parchment board and the number was clipped off its right edge. Stacking
	# removes that minimum entirely, and gives the track the full panel width
	# and a taller touch target on the devices this build targets.
	# A control that carries a one-line explanation stacks as well: caption and
	# reading on the top line, the track under them, the explanation last.
	var stacked: bool = _compact_view or not hint.is_empty()
	var holder: Control
	var label_row: HBoxContainer
	if stacked:
		holder = VBoxContainer.new()
		holder.add_theme_constant_override("separation", int(2 * _k))
		label_row = HBoxContainer.new()
		label_row.add_theme_constant_override("separation", int(4 * _k))
		holder.add_child(label_row)
	else:
		holder = HBoxContainer.new()
		holder.add_theme_constant_override("separation", int(6 * _k))
		label_row = holder as HBoxContainer
	host.add_child(holder)

	# 11-12 px is the floor. The brief's readability requirement is met by
	# giving the caption its own line where it needs one, never by shrinking it
	# below a size a student can read on a phone.
	var caption := UIKit.label(label, maxi(11, int(12 * _k)),
		AdventureHud.NAVY, &"bold")
	caption.clip_text = true
	caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	caption.custom_minimum_size = Vector2(0.0 if stacked else 84.0, 0.0)
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if stacked:
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label_row.add_child(caption)

	var val := UIKit.label("%s%s" % [_fmt(value, decimals), suffix], maxi(11, int(12 * _k)),
		_law_accent().darkened(0.18), &"black")
	val.custom_minimum_size = Vector2(52.0, 0.0)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	val.size_flags_horizontal = Control.SIZE_SHRINK_END

	var s := HSlider.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(0, maxf(44.0, 44.0 * _k))
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.focus_mode = Control.FOCUS_NONE
	s.add_theme_stylebox_override("slider", _slider_track(false))
	s.add_theme_stylebox_override("grabber_area", _slider_track(true))
	s.add_theme_icon_override("grabber", _slider_grabber())
	s.add_theme_icon_override("grabber_highlight", _slider_grabber(true))
	s.value_changed.connect(func(v: float) -> void:
		val.text = "%s%s" % [_fmt(v, decimals), suffix]
		if on_change.is_valid():
			on_change.call(v))
	if stacked:
		# The track gets the full board width on its own line.
		var track_row := HBoxContainer.new()
		track_row.add_theme_constant_override("separation", int(4 * _k))
		track_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		track_row.add_child(s)
		holder.add_child(track_row)
		label_row.add_child(val)
	else:
		holder.add_child(s)
		holder.add_child(val)
	# A 4 px breathing space after the reading. The value label ends exactly on
	# the control board's content edge, so the panel's `clip_contents` shaved
	# the last glyph off readings like "4500 N" at the 800x480 capture scale.
	var reading_pad := Control.new()
	reading_pad.custom_minimum_size = Vector2(4.0, 0.0)
	reading_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if stacked:
		label_row.add_child(reading_pad)
	else:
		holder.add_child(reading_pad)

	# One short sentence saying what this control changes. Optional: only the
	# laboratories whose sliders are not self-explanatory pass one.
	if not hint.is_empty():
		var note := UIKit.label(hint, maxi(10, int(10 * _k)),
			ThemeFactory.COLORS["text_muted"], &"regular")
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		holder.add_child(note)
	return holder

func _slider_track(filled: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = _law_accent() if filled else Color("9CA8B4")
	if filled:
		sb.bg_color = _law_accent().darkened(0.10)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.18)
	sb.shadow_size = 1
	sb.shadow_offset = Vector2(0, 1)
	return sb

## Grabber textures, keyed "law|highlight". The 48x48 image costs 2,304
## `set_pixel` calls, and every slider asks for two of them on every control
## rebuild - which a preset press triggers - so they are built once per law.
static var _grabber_cache: Dictionary = {}

func _slider_grabber(highlight: bool = false) -> ImageTexture:
	var cache_key := "%s|%s" % [law_id, str(highlight)]
	if _grabber_cache.has(cache_key):
		return _grabber_cache[cache_key] as ImageTexture
	var size := 48
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var centre := Vector2(size * 0.5, size * 0.5)
	var rim := AdventureHud.GOLD_DEEP if not highlight else AdventureHud.GOLD_LIGHT
	var face := _law_accent() if not highlight else _law_accent().lightened(0.12)
	for y in size:
		for x in size:
			var p := Vector2(float(x) + 0.5, float(y) + 0.5)
			var d := p.distance_to(centre)
			var color := Color(0, 0, 0, 0)
			if d <= 22.0:
				color = rim
				if d <= 17.0:
					color = face
				elif d <= 12.0:
					color = face.lightened(0.28)
			image.set_pixel(x, y, color)
	var tex := ImageTexture.create_from_image(image)
	_grabber_cache[cache_key] = tex
	return tex

## A large live analysis card for the bottom of the LEARNING panel.
##
## The learning panel is a short list - an objective and three inquiry prompts -
## above a long parchment void at 1280x720. The card is appended after the
## prompts in the scrollable learning body, so it adds a restatement of the one
## number the law is about without ever forcing the fixed control board taller
## than the viewport (which is what an earlier attempt did, and it clipped the
## transport row).
##
## It is deliberately a LARGE restatement of the one number the law is about
## (a, or the momentum total) with a plain-language detail line. The small HUD
## chips above the asphalt remain the complete instrument; this is the reading
## a student can see from arm's length.
##
## Returns `[value_label, detail_label]` so a subclass can keep them live.
## Shows the analysis card only where the learning panel is wide enough for
## it (>= 215 px, i.e. the 1280x720 layout). At 800x480 the panel is ~156 px,
## and the card's text plus the observation log did not both fit: the log's
## body was squeezed out. The card is a large-screen convenience, never a
## reason to hide the lesson.
func _layout_analysis_card() -> void:
	if _analysis_card == null or not is_instance_valid(_analysis_card):
		return
	var win: Window = get_window()
	if win == null:
		return
	# Window width, not the panel's own width: at 800x480 the panel reports a
	# content minimum wide enough for the card even though its visible strip is
	# only ~156 px, so a panel-width test showed the card and squeezed out the
	# observation log. The real window is the honest measure.
	_analysis_card.visible = win.size.x >= 900

func add_analysis_card(host: Control) -> Array[Label]:
	var card := PanelContainer.new()
	_analysis_card = card
	card.visible = false
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FFF8E8")
	sb.set_corner_radius_all(int(maxf(8.0, 10.0 * _k)))
	sb.content_margin_left = int(8 * _k)
	sb.content_margin_right = int(8 * _k)
	sb.content_margin_top = int(6 * _k)
	sb.content_margin_bottom = int(6 * _k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = AdventureHud.GOLD
	ThemeFactory.apply_shadow(sb, "raised", 0.10)
	card.add_theme_stylebox_override("panel", sb)
	host.add_child(card)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", int(3 * _k))
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(col)
	col.add_child(_mini_section_header(Localization.t("lab_analysis"),
		"target", _law_accent()))

	var value := UIKit.label("—", maxi(12, int(17 * _k)),
		_law_accent().darkened(0.22), &"black")
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.autowrap_mode = TextServer.AUTOWRAP_WORD
	col.add_child(value)

	var detail := UIKit.label("", maxi(8, int(9 * _k)), AdventureHud.NAVY, &"regular")
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD
	col.add_child(detail)
	var out: Array[Label] = [value, detail]
	return out

## Very compact section marker for dense experiment panels. It gives the panel
## three clear groups without spending a full card-height header on each.
func add_section_line(host: Control, text: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(6 * _k))
	host.add_child(row)
	var line_l := ColorRect.new()
	line_l.color = Color(AdventureHud.GOLD_DEEP, 0.55)
	line_l.custom_minimum_size = Vector2(18.0, 2.0)
	line_l.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	line_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(line_l)
	var caption := UIKit.label(text.to_upper(), maxi(8, int(9 * _k)),
		AdventureHud.NAVY, &"black")
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(caption)
	var line_r := ColorRect.new()
	line_r.color = Color(AdventureHud.GOLD_DEEP, 0.55)
	line_r.custom_minimum_size = Vector2(0.0, 2.0)
	line_r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line_r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line_r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(line_r)

## Section caption inside a control panel, e.g. "Lane 1".
func add_caption(host: Control, text: String) -> void:
	host.add_child(UIKit.label(text, maxi(12, int(13 * _k)),
		ThemeFactory.COLORS["text_dark"], &"black"))

## A light, clearly interactive dropdown for the client-update labs.
##
## The shared theme painted OptionButton dark grey with white text, which reads
## as a disabled control in the middle of a cream board. This gives the select
## the same parchment face as the sliders and a law-coloured hover edge.
func style_select(opt: OptionButton) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("FFF8E8")
	normal.set_corner_radius_all(int(maxf(6.0, 7.0 * _k)))
	normal.border_width_left = 2
	normal.border_width_right = 2
	normal.border_width_top = 2
	normal.border_width_bottom = 2
	normal.border_color = AdventureHud.GOLD_DEEP
	normal.content_margin_left = int(10 * _k)
	normal.content_margin_right = int(8 * _k)
	normal.content_margin_top = int(4 * _k)
	normal.content_margin_bottom = int(4 * _k)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color("FFF1D6")
	hover.border_color = _law_accent()
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color("FFE8BE")
	pressed.border_color = _law_accent().darkened(0.15)
	opt.add_theme_stylebox_override("normal", normal)
	opt.add_theme_stylebox_override("hover", hover)
	opt.add_theme_stylebox_override("pressed", pressed)
	opt.add_theme_stylebox_override("focus", hover)
	opt.add_theme_color_override("font_color", AdventureHud.NAVY)
	opt.add_theme_color_override("font_hover_color", AdventureHud.NAVY)
	opt.add_theme_color_override("font_pressed_color", _law_accent().darkened(0.2))
	# Through TextScale, so the learner's text-size setting reaches the dropdowns
	# too. A direct override would ignore it.
	TextScale.apply_to(opt, "body", maxi(11, int(13 * _k)))

func _fmt(v: float, decimals: int = 0) -> String:
	if decimals > 0:
		return String.num(v, decimals)
	return str(int(round(v)))

# ------------------------------------------------------------------ transport

## START / RESET row, appended under the controls.
##
## There is deliberately no PAUSE button here any more. Pausing is the single
## control in the HUD's top corner, and two of them meant two answers to "how do
## I stop this", one of them buried in a scrolling side panel.
##
## There is deliberately no MARK COMPLETE button either. It asked the learner to
## claim a result the lab had already measured, and a lab that never showed it
## recorded nothing. The lab's own condition now records the completion and
## opens the board, so every laboratory completes the same way.
func add_transport(host: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(8 * _k))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var footer: Control = host
	if host.has_meta("transport_footer"):
		var footer_value: Variant = host.get_meta("transport_footer")
		if footer_value is Control and is_instance_valid(footer_value):
			footer = footer_value
			if footer.has_meta("transport_row"):
				var previous: Variant = footer.get_meta("transport_row")
				if previous is Control and is_instance_valid(previous):
					footer.remove_child(previous)
					previous.queue_free()
			footer.set_meta("transport_row", row)
	footer.add_child(row)

	_play_btn = RefUI.sim_button(Localization.t("start_sim"), "go", _k)
	_play_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_play_btn.custom_minimum_size = Vector2(0, maxf(48.0, 47.0 * _k))
	_play_btn.pressed.connect(_on_play)
	row.add_child(_play_btn)

	# RESET is a quiet action, not a red one. A red plate beside the green START
	# gave two equally loud buttons, so neither read as the primary action - and
	# on every screen RESET is NOT destructive: it only puts the same experiment
	# back to its opening state. Red is kept for the actions that really are
	# destructive (SUDDEN STOP, LOG OUT, EXIT).
	_reset_btn = GameButtons.quiet(Localization.t("reset"), _k)
	_reset_btn.custom_minimum_size = Vector2(maxf(96.0, 112.0 * _k),
		maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	_reset_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reset_btn.pressed.connect(_on_reset)
	row.add_child(_reset_btn)

# ------------------------------------------------------------------ pause menu

## Opens the pause overlay. Reachable from the HUD's corner control and from
## Android Back, and it is the ONLY way out of a running lab.
func open_pause_menu() -> void:
	if _pause_menu == null or not is_instance_valid(_pause_menu):
		return
	if _pause_menu.is_open():
		return
	_pause_menu.context_line = "%s  ·  %s" % [sim_title(), sim_objective()] \
		if not sim_objective().is_empty() else sim_title()
	_pause_menu.open()

## The overlay opened or closed. This is where "paused" is defined for a lab:
## the menu itself only draws, and the bodies stop here.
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
	# `PauseMenu` closes itself and calls `on_pause_changed(false)`, which is
	# what actually resumes. Nothing to do here beyond keeping the intent clear.
	pass

## RESTART puts the activity back to its opening state and closes the menu, so
## the learner is dropped straight back into a running-clean lab.
func _on_menu_restart() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		# `close()` only starts the close animation; its callback resumes the
		# lab later. The lines below already restart it, so release the latch
		# first or the lab starts twice (and the start sound plays twice).
		_paused_by_menu = false
		_pause_menu.close()
	_on_reset()
	start_lab()

## SETTINGS is the same Settings screen every other part of the app uses - one
## implementation, not a second trimmed copy for gameplay. It is told to come
## back HERE, so changing a text size mid-run does not eject the learner to a
## law hub and lose the experiment.
func _on_menu_settings() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		# Same as RESTART: the close callback must not resume the lab behind
		# the Settings screen that is opening.
		_paused_by_menu = false
		_pause_menu.close()
	AudioManager.sfx("click")
	Router.goto("res://scenes/settings/settings.tscn?return_to_gameplay=1", "slide")

## EXIT GAME asks first, then leaves the current simulation activity and returns
## directly to the correct Learning Hub for the active law/session. This is the
## single exit path for main simulations, More Labs, and in-place variant labs.
func _on_menu_exit() -> void:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		_pause_menu.close()
	var law := str(law_id) if not str(law_id).is_empty() else GameState.resolve_law()
	var session_no: int = int(Router.nav_params.get("session", 0))
	if session_no <= 0:
		session_no = GameState.resolve_session()
	session_no = ContentDB.resolve_session(law, session_no)
	var dest: String = Router.choices_path(law, session_no)
	var popup := Popups.confirm_dialog(
		Localization.t("exit_sim_title"),
		Localization.t("exit_sim_desc"),
		Localization.t("exit_game"),
		func() -> void:
			# Leave the simulation activity directly; do not unwind nested
			# in-sim screens one by one and do not close the app.
			Router.clear_dynamic_return_for(Router.current_destination())
			if GameState != null:
				GameState.clear_discussion_return()
			Router.goto(dest, "slide"),
		Localization.t("continue_experiment"),
		"quit",
		"coral"
	)
	Router.show_popup(popup)

## A fingerprint of whatever is MOVING right now, for the pause harness.
##
## The three labs each have a different pair of bodies, so instead of teaching the
## test about all of them this reports the FIRST live rigid body it finds plus the
## lab's own clock. It exists so "the simulation actually pauses" is a
## measurement rather than an opinion: the harness samples it before pausing,
## while paused and after resuming, and a screen whose body kept moving under the
## overlay fails.
##
## Scoped to this lab's own bodies. The `sim_physics_body` group is tree-global,
## and during a Router slide the outgoing lab is still in the tree for ~0.30 s -
## so an unscoped walk could sample the lab that is on its way out and report it
## as this one's.
func _activity_probe() -> Vector2:
	var first := Vector2(NAN, NAN)
	for rb in _own_bodies():
		first = Vector2(rb.position.x, rb.position.y)
		break
	return Vector2(first.x, _time)

## Android/system Back in simulations opens Pause (single exit/navigation control)
## instead of closing the app or bypassing Pause. If Pause is already open,
## Back resumes/closes it via the pause menu contract.
func handle_android_back() -> bool:
	if _pause_menu != null and is_instance_valid(_pause_menu):
		if _pause_menu.is_open():
			return bool(_pause_menu.handle_back())
		open_pause_menu()
		return true
	return true

# ------------------------------------------------------------------ loop

## The simulation advances on the FIXED physics tick, not the render frame
## (brief sections 3 and 23). Everything physical - forces, impulses, reading
## velocities - happens here, so the result is identical at 30, 60 or 120 fps.
## Only presentation is refreshed in `_process`.
## HUD refresh cadence: every 3rd physics tick (20 Hz). The chips re-shape
## their labels whenever the formatted numbers change, which on a slow phone
## is most ticks while anything moves; 20 Hz is far beyond readout legibility
## and cuts that shaping cost by two thirds. Event handlers still call
## `_update_hud()` directly for instant feedback.
var _hud_tick: int = 0


func _physics_process(delta: float) -> void:
	if state == LabState.RUNNING:
		_time += delta
		_simulate(delta)
		_hud_tick += 1
		if _hud_tick % 3 == 0:
			_update_hud()
		_guard_finite_state()

## Ticks between finite-state checks. A diverging body reaches Inf and then
## NaN within a fraction of a second, so a third-of-a-second cadence still
## catches it before the NaN has spread through the broadphase and every draw
## call - while costing one subtree walk every 20 ticks instead of 60 a second.
const FINITE_CHECK_TICKS := 20
var _finite_check_countdown: int = FINITE_CHECK_TICKS

## Last-resort recovery for the one failure that cannot be reasoned with: a
## non-finite body state from a solver blow-up. Continuing to step such a body
## floods the log (one error per draw call, per frame) until Android kills the
## app; returning the lab to a clean, seated state recovers instead. The cause
## is still fixed where it is found - this is the net, not the fix.
func _guard_finite_state() -> void:
	_finite_check_countdown -= 1
	if _finite_check_countdown > 0:
		return
	_finite_check_countdown = FINITE_CHECK_TICKS
	for rb in _own_bodies():
		if not rb.position.is_finite() or not rb.linear_velocity.is_finite() \
				or not is_finite(rb.angular_velocity):
			_sim_log("SIM_ERROR",
				"non-finite body state - resetting the lab")
			_on_reset()
			return

## Presentation refresh. Physics is never advanced from here.
func _process(delta: float) -> void:
	if is_instance_valid(_world_node):
		_world_node.advance_time(delta)
	if _phys_debug != null and _phys_debug.visible:
		_phys_debug.queue_redraw()

func _setup() -> void:
	pass

## One fixed physics step. Subclasses apply real forces to real bodies here.
func _simulate(delta: float) -> void:
	pass

func _update_hud() -> void:
	pass

# ------------------------------------------------------------------ lifecycle

## The ONLY way the lab changes state. Every transition routes through here so
## the transport buttons, the body freeze flags and the guard below can never
## disagree with `state`.
func _set_state(next: LabState) -> void:
	if state == next:
		return
	state = next
	match state:
		LabState.IDLE:
			_play_btn_set_enabled(true, transport_primary_text())
			_pause_btn_set_enabled(false, Localization.t("pause"))
			_freeze_bodies(false)
		LabState.RUNNING:
			_play_btn_set_enabled(false, Localization.t("running"))
			_pause_btn_set_enabled(true, Localization.t("pause"))
			_freeze_bodies(false)
		LabState.PAUSED:
			_play_btn_set_enabled(true, Localization.t("resume"))
			_pause_btn_set_enabled(false, Localization.t("pause"))
			_freeze_bodies(true)
		LabState.COMPLETE:
			# The scenario is finished. The bodies stop where the experiment ended
			# and `_reach_complete()` has already opened the completion board, so
			# neither START nor PAUSE is offered here.
			_play_btn_set_enabled(false, Localization.t("done"))
			_pause_btn_set_enabled(false, Localization.t("pause"))
			_freeze_bodies(true)
	if _sim_audio != null:
		_sim_audio.set_active(state == LabState.RUNNING)
	lab_state_changed.emit(state)

func transport_primary_text() -> String:
	return Localization.t("start_sim")

func _play_btn_set_enabled(enabled: bool, text: String) -> void:
	if is_instance_valid(_play_btn):
		_play_btn.disabled = not enabled
		_play_btn.text = text

func _pause_btn_set_enabled(enabled: bool, text: String) -> void:
	if is_instance_valid(_pause_btn):
		_pause_btn.disabled = not enabled
		_pause_btn.text = text

## True while the lab is stepping physics. Subclasses and tests use this
## instead of reading a second, competing flag.
func is_running() -> bool:
	return state == LabState.RUNNING

## Starts the lab from IDLE or PAUSED. Safe to call from a PUSH button, which
## is what makes pressing PUSH actually do something.
func start_lab() -> void:
	if state == LabState.COMPLETE:
		return
	AudioManager.sfx("sim_start")
	_sim_log("SIM_RESUMED" if state == LabState.PAUSED else "SIM_STARTED",
		"from=%s" % LabState.keys()[state])
	# Resuming from PAUSED must not re-run the setup, or the lab would restart.
	_set_state(LabState.RUNNING)

func pause_lab() -> void:
	if state != LabState.RUNNING:
		return
	AudioManager.sfx("click")
	_sim_log("SIM_PAUSED")
	_set_state(LabState.PAUSED)

## Stops the lab without claiming it finished. Used by PAUSE and by COMPLETE.
##
## It freezes the lab's OWN bodies instead of setting the scene tree's own pause
## flag. The old approach halted the entire process - every sibling scene, every
## autoload and, critically, the reward popup that was waiting to be shown -
## which deadlocked the completion flow: the popup could never be dismissed, so
## the code that unpaused never ran. Freezing the bodies stops exactly the thing
## that needs stopping and leaves the UI live.
##
## Velocities are saved on the way into the freeze and put back on the way out.
## Godot's default freeze mode is STATIC, and measured, coming back out of it
## left the bus at 0 m/s: RESUME restarted the lab from a dead stop instead of
## continuing it, which is the one thing a pause/resume control must not do.
func _freeze_bodies(frozen: bool) -> void:
	# Only `RigidBody2D` has a `freeze` flag. The road and the barrier are
	# `StaticBody2D`s and are inherently immovable, so there is nothing to do for
	# them - assigning `freeze` to one is a hard error, not a no-op.
	for rb in _own_bodies():
		if frozen:
			# Saved ONCE per freeze. Saving again on a second freeze call
			# (PAUSED -> COMPLETE, or a re-seat under the pause overlay)
			# overwrote the real pre-pause velocity with the already-frozen
			# one - often zero - and RESUME then restored that.
			if not _frozen_motion.has(rb.get_instance_id()):
				_frozen_motion[rb.get_instance_id()] = [rb.linear_velocity,
					rb.angular_velocity]
			# KINEMATIC rather than the default STATIC: a kinematic freeze is a
			# pause, not a reset.
			rb.freeze_mode = RigidBody2D.FREEZE_MODE_KINEMATIC
			rb.freeze = true
		else:
			rb.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
			rb.freeze = false
			var saved: Variant = _frozen_motion.get(rb.get_instance_id())
			if saved != null:
				# Consumed, not just read. Leaving it here re-injected the last
				# frozen velocity on every later IDLE -> RUNNING transition.
				_frozen_motion.erase(rb.get_instance_id())
				rb.linear_velocity = saved[0]
				rb.angular_velocity = saved[1]

## This screen's own `RigidBody2D`s - and ONLY its own.
##
## The `sim_physics_body` group is tree-global, and `Router` adds the incoming
## screen immediately while deferring `queue_free()` of the outgoing one to the
## end of a 0.30 s slide. For that whole window BOTH labs are in the same
## physics world: the outgoing one is still RUNNING and still applying forces,
## and any group walk from the incoming screen was reaching in and writing
## `freeze`, `linear_velocity` and `reset_physics_interpolation()` on bodies
## belonging to a screen that was already on its way out.
##
## Scoping to this subtree is the difference between a lab managing its own
## experiment and one editing another screen's physics as it is being destroyed.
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

## Body instance id -> [linear_velocity, angular_velocity] at the moment of the
## freeze. Keyed by instance id, not by object reference, so a body freed while
## the lab is paused cannot leave a dangling reference behind.
var _frozen_motion: Dictionary = {}

func _on_play() -> void:
	start_lab()

func _on_pause() -> void:
	pause_lab()

## Full reset (brief section 29): every body, the camera, the timers and the
## physics interpolation cache. Anything left over from the previous run is
## explicitly cleared rather than being overwritten by the next setup.
func _on_reset() -> void:
	AudioManager.sfx("reset")
	_sim_log("SIM_RESET", "from=%s" % LabState.keys()[state])
	_time = 0.0
	# Clearing the guard is what lets a second experiment complete again.
	_completion_emitted = false
	# ...and the reward sequence latch too: a board dismissed by Android Back
	# must not leave MARK COMPLETE permanently refused.
	_completing = false
	# The REWARD is deliberately NOT re-armed. Resetting and running the lab again
	# is practice, not a second completion, so the points are paid once per lab
	# per session - see `COMPLETE_XP`.
	_set_state(LabState.IDLE)
	_reset_sim()
	_update_hud()

## Enters COMPLETE. Idempotent and edge-triggered: the second and later calls
## in the same experiment do nothing at all.
##
## Subclasses call this the moment their scenario finishes. Because
## `_physics_process` gates on `RUNNING`, setting COMPLETE also stops
## `_simulate`, so nothing downstream can call this again - which is what
## finally stops the sixty-times-a-second `sim_complete`.
func _reach_complete() -> void:
	if _completion_emitted or state == LabState.COMPLETE:
		return
	_completion_emitted = true
	_set_state(LabState.COMPLETE)
	AudioManager.play_completion_sound()
	lab_completed.emit()
	# The record and the board open by themselves: the activity's own condition
	# has been met, so there is nothing for the learner to declare. Deferred,
	# because this is reached from inside the physics step and the board must be
	# built outside a solver callback.
	_on_complete.call_deferred()

## Subclasses call this after teleporting bodies, so the next rendered frame
## does not interpolate a long streak from the old position to the new one.
func settle_interpolation() -> void:
	# Scoped to this screen's own bodies for the same reason as `_freeze_bodies`:
	# the global group also contains the outgoing lab's bodies during a slide.
	for rb in _own_bodies():
		rb.reset_physics_interpolation()

## Releases everything this lab is holding, on the way out.
##
## There was no cleanup at all here. During a Router slide the outgoing screen is
## freed ~0.30 s after the incoming one is added, so for that window a RUNNING
## lab was still stepping physics and still holding bodies frozen - while a
## sibling lab was already trying to seat itself in the same road. Pausing and
## dropping the velocity record makes the exit deterministic and leaves no
## state behind for a re-entry to inherit.
func _exit_tree() -> void:
	_sim_log("SIM_CLEANUP", "state=%s" % LabState.keys()[state])
	if _sim_audio != null:
		_sim_audio.stop_all()
	_frozen_motion.clear()
	if state == LabState.RUNNING or state == LabState.PAUSED:
		state = LabState.IDLE
	# Walked directly rather than through `_own_bodies()`: that helper refuses
	# to walk outside the tree, and during EXIT_TREE the node may already be
	# reporting itself as outside it - which silently skipped the cleanup this
	# block exists for.
	var bodies: Array[RigidBody2D] = []
	_collect_bodies(self, bodies)
	for rb in bodies:
		rb.freeze = true
		rb.linear_velocity = Vector2.ZERO
		rb.angular_velocity = 0.0
	_sim_log("SIM_EXITED")

func _reset_sim() -> void:
	pass

## Points a lab awards for reaching its completion state.
const COMPLETE_XP := 15

## The completion sequence, and the board it shows.
##
## Runs automatically from `_reach_complete()`; it is still public so a
## verification harness can drive it directly.
##
## The popup used to read "+15 XP" while nothing was added: `add_xp` was never
## called from any simulation, so all three labs advertised a reward they did not
## pay. It is paid now.
##
## It is also idempotent. `_reach_complete` is edge-triggered, so the state is
## reached once per run, and `GameState.complete_simulation` and a `_rewarded`
## latch both refuse a second award - so replaying the lab, resetting it, or
## pausing and resuming cannot pay twice.
func _on_complete() -> void:
	# One sequence per completion. Without this latch the same double trigger
	# that a double-tap used to cause ran the whole sequence twice: two reward
	# boards stacked on the Router layer, and two independent waits that each
	# navigated away when their board closed - which destroyed whatever screen
	# the learner had actually moved on to.
	if _completing:
		return
	_completing = true
	# The lab is already COMPLETE, which means `_simulate` has stopped and the
	# bodies are frozen. There is nothing left to pause, so nothing is paused -
	# and the popup below stays fully interactive.
	_set_state(LabState.COMPLETE)
	# Whether this law's lab has EVER been completed has to be read BEFORE
	# `_mark_complete()` records it. `_rewarded` is per-screen-instance and
	# `Router` hands every visit a fresh one, so on its own it paid the 15 XP
	# again on every re-entry: complete, leave, come back, complete.
	var first_time: bool = not (law_id in GameState.completed_simulations)
	# Recorded ONCE per screen visit. REVIEW re-arms the board, and pressing
	# MARK COMPLETE again used to append another learning-activity record and
	# fire another sync on every cycle. `_rewarded` is the latch - it was set
	# here but never read anywhere.
	if not _rewarded:
		_mark_complete()
		_rewarded = true
	var paid: int = COMPLETE_XP if first_time else 0
	if first_time:
		GameState.add_xp(COMPLETE_XP)
	await get_tree().create_timer(0.2).timeout
	# Android Back can leave this screen inside that 200 ms beat, and
	# `Router.show_popup` parents the popup to an AUTOLOAD layer - so the popup
	# would survive the screen's death and the coroutine would resume on a freed
	# instance, injecting a dialog over the Choices screen. Bail out instead.
	if not is_inside_tree():
		_sim_log("SIM_ERROR", "completion resumed after the screen left the tree")
		return
	# The completion board replaces the old one-line reward popup. It reports
	# this experiment's own outcome (read from `completion_*()` below, which
	# subclasses fill with live measurements) and offers REVIEW / TRY AGAIN /
	# CONTINUE. It is built only after the lab's own completion condition has
	# fired and MARK COMPLETE was pressed, so nothing here can claim a reward
	# for an unfinished run.
	var popup := Popups.simulation_complete_popup(
		completion_experiment_title(), completion_summary(),
		completion_result(), completion_concept(), completion_takeaway(), paid,
		Callable(self, "_review_after_completion"),
		Callable(self, "_restart_after_completion"),
		Callable(self, "_continue_after_completion"))
	# Whatever dismisses the board - REVIEW / TRY AGAIN / CONTINUE, Android Back
	# (which frees the popup with no callback) or the screen itself - must
	# release the one-sequence latch. Back used to leave `_completing` true, so
	# MARK COMPLETE could never run again for the rest of the visit.
	popup.tree_exited.connect(func() -> void: _completing = false)
	Router.show_popup(popup)

## REVIEW closes the completion board and leaves the learner on the finished
## stage. The latch is released, so the board can be raised again without
## running the experiment again.
func _review_after_completion() -> void:
	_completing = false

## TRY AGAIN returns the laboratory to its opening state and starts a fresh
## run. The completion reward is deliberately not re-armed: a replay is
## practice, not a second payday (see `_on_reset`).
func _restart_after_completion() -> void:
	_completing = false
	if not is_inside_tree():
		return
	_on_reset()
	start_lab()

## CONTINUE returns to the CHOICES / Learning Hub for this law and session.
##
## It used to call `Router.leave_law_flow()`, which lands on SELECT A LAW and
## clears the law context. That is the wrong screen: the learner finished one
## activity inside a law, so the picker for that law's four activities
## (Vocabulary, Lecture, Simulation, Progress Check) is the destination. The
## destination is built from THIS lab's law and session, the same way the
## pause-menu EXIT above builds it, so a Third Law lab can never land on the
## First Law's hub. The stale dynamic-return entry for this lab is cleared
## on the way out, so a later Back cannot be sent into the finished lab
## again. Law context is kept: entering Choices sets it from the route.
func _continue_after_completion() -> void:
	if not is_inside_tree():
		return
	var law := str(law_id) if not str(law_id).is_empty() else GameState.resolve_law()
	var session_no: int = int(Router.nav_params.get("session", 0))
	if session_no <= 0:
		session_no = GameState.resolve_session()
	session_no = ContentDB.resolve_session(law, session_no)
	var dest: String = Router.choices_path(law, session_no)
	Router.clear_dynamic_return_for(Router.current_destination())
	if GameState != null:
		GameState.clear_discussion_return()
	Router.goto(dest, "slide")

# ------------------------------------------------------------------ completion copy
##
## The four lines the completion board shows. A lab overrides only what it can
## describe accurately; every default here is either neutral or derived from
## content the lab already publishes, so a new laboratory cannot accidentally
## claim an observation it never made.
##
## `completion_result()` is expected to be built from LIVE values at the moment
## of completion, not from a canned sentence - that is what makes the board an
## observation rather than a caption.

func completion_experiment_title() -> String:
	return sim_title()

func completion_summary() -> String:
	return ""

func completion_result() -> String:
	return ""

func completion_concept() -> String:
	return sim_objective()

func completion_takeaway() -> String:
	return ""

func _mark_complete() -> void:
	pass

## Painted frame around the live simulation stage. It ignores pointer input so
## every control below remains fully interactive.
## A small, explicit two-or-more-option touch tab strip for very dense control
## boards. It is deliberately not a ScrollContainer: both destinations are
## always visible and can be opened with a 44px target.
class SegmentedTabs extends VBoxContainer:
	var _buttons: Array[Button] = []
	var _panes: Array[VBoxContainer] = []

	func build(labels: Array[String]) -> Array[VBoxContainer]:
		custom_minimum_size = Vector2(0.0, 44.0)
		add_theme_constant_override("separation", 4)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(row)
		var group := ButtonGroup.new()
		for i in labels.size():
			var b := Button.new()
			b.text = labels[i]
			b.toggle_mode = true
			b.button_group = group
			b.button_pressed = i == 0
			b.focus_mode = Control.FOCUS_NONE
			b.custom_minimum_size = Vector2(0.0, 44.0)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
			# Through TextScale, so the setting reaches the tab strips as well.
			TextScale.apply_to(b, "button",
				maxi(11, int(12 * clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0))))
			b.pressed.connect(_select.bind(i))
			_style_button(b, i == 0)
			row.add_child(b)
			_buttons.append(b)
		var content := VBoxContainer.new()
		content.add_theme_constant_override("separation", 4)
		content.size_flags_vertical = Control.SIZE_EXPAND_FILL
		add_child(content)
		for i in labels.size():
			var pane := VBoxContainer.new()
			pane.add_theme_constant_override("separation", 4)
			pane.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pane.visible = i == 0
			content.add_child(pane)
			_panes.append(pane)
		return _panes

	func _select(index: int) -> void:
		for i in _panes.size():
			_panes[i].visible = i == index
			_buttons[i].set_pressed_no_signal(i == index)
			_style_button(_buttons[i], i == index)

	func _style_button(b: Button, active: bool) -> void:
		var bg := ThemeFactory.COLORS["blue_600"] if active \
			else ThemeFactory.COLORS["peach_100"]
		var fg := ThemeFactory.COLORS["white"] if active else AdventureHud.NAVY
		var border := AdventureHud.GOLD_DEEP if active else AdventureHud.GOLD
		for st in ["font_color", "font_hover_color", "font_pressed_color"]:
			b.add_theme_color_override(st, fg)
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.set_corner_radius_all(8)
		sb.content_margin_left = 8
		sb.content_margin_right = 8
		sb.content_margin_top = 4
		sb.content_margin_bottom = 4
		sb.border_width_left = 2
		sb.border_width_right = 2
		sb.border_width_top = 2
		sb.border_width_bottom = 2
		sb.border_color = border
		b.add_theme_stylebox_override("normal", sb)
		b.add_theme_stylebox_override("hover", sb)
		b.add_theme_stylebox_override("pressed", sb)

class StageFrame extends Control:
	var k: float = 1.0
	var law_color: Color = Color("2F9E4F")

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)
		queue_redraw()

	func _draw() -> void:
		if size.x < 32.0 or size.y < 32.0:
			return
		var outer := StyleBoxFlat.new()
		outer.bg_color = Color(1, 1, 1, 0.03)
		outer.set_corner_radius_all(int(maxf(12.0, 16.0 * k)))
		outer.border_width_left = 4
		outer.border_width_right = 4
		outer.border_width_top = 4
		outer.border_width_bottom = 5
		outer.border_color = AdventureHud.GOLD_DEEP
		draw_style_box(outer, Rect2(Vector2(2.0, 2.0), size - Vector2(4.0, 4.0)))

		var inner := StyleBoxFlat.new()
		inner.bg_color = Color(0, 0, 0, 0)
		inner.set_corner_radius_all(int(maxf(8.0, 11.0 * k)))
		inner.border_width_left = 2
		inner.border_width_right = 2
		inner.border_width_top = 2
		inner.border_width_bottom = 2
		inner.border_color = Color(law_color, 0.88)
		draw_style_box(inner, Rect2(Vector2(8.0, 8.0), size - Vector2(16.0, 16.0)))

		# Four small corner rivets keep the board from reading as a flat rectangle.
		var inset := maxf(13.0, 16.0 * k)
		var rivet := maxf(2.2, 3.0 * k)
		for p in [Vector2(inset, inset), Vector2(size.x - inset, inset),
				Vector2(inset, size.y - inset), Vector2(size.x - inset, size.y - inset)]:
			draw_circle(p, rivet, AdventureHud.GOLD_LIGHT)
			draw_circle(p, rivet * 0.52, AdventureHud.GOLD_DEEP)

## Small primitive pictogram used by fixed section plates. It is a Control so it
## sits in normal containers without reimplementing icon layout.
class IconGlyph extends Control:
	var kind: String = "star"
	var color: Color = Color.WHITE
	var stroke: float = 2.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)
		queue_redraw()

	func _draw() -> void:
		AdventurePanel.draw_glyph(self, kind, Rect2(Vector2.ZERO, size),
			color, stroke)
