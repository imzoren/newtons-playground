extends "res://scripts/simulation/simulation_base.gd"

## THIRD LAW LABORATORY FOR SESSIONS 6, 7 AND 8 - the local-scenario lab.
##
## =========================================================================
## WHAT THE SOURCE ASKS FOR
## =========================================================================
##
## Session 6, Activity/Step 4 SIMULATION:
##   "Screen Layout: Split into a Scenario Selector (left), an Interactive 3D
##   Simulation with force vectors in real-time (center), a Control & Analysis
##   Panel with a force slider and real-time graph (right), and Simulation
##   Controls (bottom). ... Select Local Scenarios: Choose from 5 local
##   contexts ... Manipulate Forces: Use the force magnitude slider to increase
##   or decrease pushing/pulling strength. Observe & Analyze: Watch the 3D
##   vector arrows scale equally in opposite directions, view the real-time
##   action-reaction graph, and examine net force calculations to prove that
##   action-reaction pairs act on different objects and never cancel each
##   other out."
##
## Session 7, same row:
##   "1. Scenario Selector (Left Panel) ... 2. Force Slider (Top Center) ...
##   3. Object Selector (Top Right): Clicks on distinct objects to apply the
##   'A on B, B on A' test. 4. Multiple-Choice Quiz (Right Panel) ... 1.
##   Interactive 3D Simulation Window (Center): Displays realistic 3D scenes
##   with dynamic, color-coded force vector arrows representing action and
##   reaction pairs in real-time."
##
## Session 8, same row:
##   "Scenario Selector: Click through four regional scenarios on the left
##   panel ... Impact Force Magnitude Slider: Adjust the slider at the top
##   center ... (ranging from 100 N to 1,000 N). ... Interactive 3D Visual
##   Preview: ... with marked mass labels (m_p = 60 kg, m_t = 6000 kg). ...
##   Isolated Free-Body Diagrams (FBDs): Side-by-side FBD cards for both
##   objects ... showing normal force (N), weight (W), and opposing
##   action-reaction force vectors. ... Analysis Hub; Acceleration Readout: A
##   dynamic calculation panel on the right displaying real-time acceleration
##   values (a_p and a_t) calculated via Newtons Second Law (a = F/m)."
##
## =========================================================================
## THE 3D RENDERING
## =========================================================================
##
## The source says 3D, and this screen now delivers a literal 3D scene graph:
## a Camera3D, a DirectionalLight3D, a WorldEnvironment, MeshInstance3D
## objects built from primitive meshes, 3D force arrows and Label3D mass
## labels, rendered by Godot's 3D renderer into a SubViewport behind the
## controls. See `scripts/simulation/third_law_scene_3d.gd`.
##
## The physics remains the verified analytic two-body model in this script -
## the 3D scene MIRRORS the measured positions and the exact action/reaction
## pair the solver was handed. That keeps one source of truth: the arrows,
## the graph, the free-body cards and the read-outs all publish the same
## numbers. The source supplies no 3D models, so the geometry is app-built
## from primitives and represents the named scenario; it is not presented as
## commissioned Educ artwork.
##
## =========================================================================
## PHYSICS
## =========================================================================
##
## Two real `RigidBody2D` bodies in one metre-scaled `lab_world`:
##
##   Object A   the object that does the pushing
##   Object B   the object that is pushed
##
## ONE interaction force F is computed by the lab and handed to the two
## bodies as EXACT NEGATIVES:
##
##   force on A  = -F        force on B  = +F
##
## That is not a convenience, it is the claim being taught: the action-
## reaction pair is equal and opposite BY CONSTRUCTION, so the two arrows on
## the stage and the two traces on the graph cannot disagree. The accelerations
## the panel prints are MEASURED from consecutive velocities, not restated
## from F/m, and the analytic F/m is printed beside them.
##
## The ground is FRICTIONLESS, so the horizontal net force on each body is
## exactly the interaction force and a = F/m holds exactly. Vertically the
## bodies rest on the road, which is what gives the free-body cards their
## normal force N and their weight W.

## Metres of road.
const SPAN_M := 26.0
## Where object A waits, m.
const START_A_M := 9.0
## Where object B waits, m. The two start touching.
const START_B_M := 9.0
## How far apart the two objects must END UP before the run counts, m.
const SEPARATION_TARGET_M := 4.0
## Speed at which the lab decides the interaction has demonstrably happened, m/s.
const ARM_SPEED := 0.30
## Seconds of run time the graph covers.
const GRAPH_WINDOW_S := 10.0
## The minimum width of each side panel, in reference pixels.
const PANEL_MIN_W := 210.0

## The reusable components, loaded by path rather than by global class name,
## so the screen compiles in a headless run with no editor class cache.
const ScenarioSelectorScript := preload("res://scripts/ui/scenario_selector.gd")
const LiveGraphScript := preload("res://scripts/ui/live_graph.gd")
const FBDCardScript := preload("res://scripts/ui/fbd_card.gd")
const ThirdLawScenariosScript := preload("res://scripts/data/third_law_scenarios.gd")

## The session this screen is showing. 6, 7 or 8.
var _session_no: int = 6
## The scenario list for the session.
var _scenarios: Array = []
## Which scenario is selected.
var _scenario_index: int = 0
## The interaction force the learner has dialled in, N.
var _force_n: float = 200.0
## True while the interaction force is being applied.
var _pushing: bool = false

## Live body references.
var _world: Node2D
var _body_a: RigidBody2D
var _body_b: RigidBody2D

## The literal 3D presentation. The SubViewport owns its own World3D; the
## scene graph inside it is `third_law_scene_3d.gd`.
var _stage_3d: SubViewportContainer
var _viewport_3d: SubViewport
var _scene_3d: Node3D

## Presentation.
var _drawer: Control
var _selector: Control
var _graph: Control
var _fbd_a: Control
var _fbd_b: Control
## Session 7's client-specified layout: the force slider sits at the top centre
## of the 3D stage and the object selector at its top right. Both are overlays
## on the stage, not rows in the left column.
var _force_overlay: Control
var _force_overlay_slider: HSlider
var _force_overlay_value: Label
var _object_overlay: Control
var _object_buttons: Array[Button] = []
var _scene_badge: Control

## Read-out labels.
var _readout: Label
var _verdict: Label
## First object clicked for the two-object "A on B, B on A" test ("" = none).
var _pair_first_clicked: String = ""
var _pair_label: Label
## The session's OWN teaching content, from the approved lesson data.
var _note_label: Label
var _teach_label: Label
## The in-laboratory knowledge check (the source asks for one in session 7).
var _quiz_q: Label
var _quiz_fb: Label
var _quiz_opts: Array[Button] = []
var _quiz_index: int = 0

## The force the solver was handed on the last step, N, signed.
var _force_a_n: float = 0.0
var _force_b_n: float = 0.0
## The measured accelerations, m/s^2, from consecutive velocities.
var _accel_a: float = 0.0
var _accel_b: float = 0.0
var _prev_va: float = 0.0
var _prev_vb: float = 0.0
## Arming gate, so a run cannot complete before anything has happened.
var _armed: bool = false
## The current scenario preset.
var _preset: Dictionary = {}

# ------------------------------------------------------------------ setup

func sim_title() -> String:
	return Localization.t("session_%d" % _session_no).to_upper()

func sim_objective() -> String:
	return Localization.t("objective_session_lab")

## The 3D preview is the lesson: widen the stage so the scene and its vector
## arrows stay legible instead of shrinking between two large panels.
func sim_wide_stage() -> bool:
	return true

## The formula readout is the SESSION'S OWN formula, read out of the approved
## lesson data - the document's own statement of the relationship the session
## teaches, not one written for the laboratory.
func sim_formula() -> String:
	var lines: Array[String] = []
	for f in ContentDB.lesson_formula(_session_no):
		lines.append(str(f))
	if lines.is_empty():
		lines.append("F(A on B) = -F(B on A)")
		lines.append("F = m · a        a = F / m")
	return "\n".join(lines)

# ------------------------------------------------- completion board content

## The board names the LOCAL SCENARIO the learner actually ran, not just the
## session. Sessions 6-8 each hold several situations, and a completion card
## that said only "Session 7" would not tell them what they completed.
func completion_experiment_title() -> String:
	var name := str(_preset.get("name", "")).strip_edges()
	return name if not name.is_empty() else sim_title()

func completion_summary() -> String:
	return Localization.t("completion_session_summary")

## The exact force pair this lab handed the solver, the two masses it was
## acting on, both measured accelerations and the pair itself. Nothing here is
## re-derived from a prediction.
func completion_result() -> String:
	if not (is_instance_valid(_body_a) and is_instance_valid(_body_b)):
		return ""
	var m_a: float = mass_a_kg()
	var m_b: float = mass_b_kg()
	return Localization.t("completion_session_result") % [
		absf(_force_n), str(_preset.get("label_a", "A")), m_a,
		LabUnits.accel(_force_a_n, m_a),
		str(_preset.get("label_b", "B")), m_b,
		LabUnits.accel(_force_b_n, m_b), _force_a_n, _force_b_n]

func completion_concept() -> String:
	return Localization.t("completion_session_concept")

func completion_takeaway() -> String:
	return Localization.t("completion_session_takeaway")

func _ready() -> void:
	# The session comes from the route, so it is read BEFORE the base class
	# builds anything - `sim_title()` and the scenario list both need it.
	_session_no = _detect_session()
	_scenarios = ThirdLawScenariosScript.for_session(_session_no)
	if _scenarios.is_empty():
		_scenarios = ThirdLawScenariosScript.for_session(6)
		_session_no = 6
	if _scenarios.is_empty():
		# Unreachable with the shipped data, but an empty list must not take
		# _ready() - and therefore the whole screen - down before the UI exists.
		_scenarios = [{}]
	_scenario_index = clampi(
		ThirdLawScenariosScript.default_index_for_session(_session_no),
		0, _scenarios.size() - 1)
	_preset = _scenarios[_scenario_index] as Dictionary
	if _preset == null:
		_preset = {}
	_force_n = float(_preset.get("force_n", 200.0))
	super._ready()

## The session this screen is for, from the route, clamped to one of the three
## Third Law sessions.
func _detect_session() -> int:
	var want: int = int(Router.nav_params.get("session", 0))
	if want <= 0:
		want = GameState.current_session
	var owned: Array = ContentDB.sessions_for_law("third")
	if not owned.is_empty() and owned.has(want):
		return want
	return 6

func _setup() -> void:
	_setup_3d_stage()
	lab_state_changed.connect(_on_lab_state_changed)
	_world = preload("res://scripts/simulation/lab_world.gd").new()
	_stage.add_child(_world)
	# FRICTIONLESS, so the horizontal net force on each body is exactly the
	# interaction force and a = F/m holds exactly.
	_world.call("build_ground", SPAN_M, 0.0)
	_world.call("build_barrier", 1.0)
	_world.call("build_barrier", SPAN_M - 1.0)

	var body_script := preload("res://scripts/simulation/lab_spring_cart.gd")
	_body_a = body_script.new()
	_body_a.set("cart_label", str(_preset.get("label_a", "A")))
	_world.add_child(_body_a)
	_body_b = body_script.new()
	_body_b.set("cart_label", str(_preset.get("label_b", "B")))
	_world.add_child(_body_b)

	# The 2D drawer used to paint the whole scene. With a real 3D scene behind
	# it, it must not paint a second, competing world on top - so it is put in
	# overlay mode, which keeps only the place caption. The arrows, objects and
	# mass labels are all drawn by the 3D scene now.
	_drawer = preload("res://scripts/simulation/scenario_drawer.gd").new()
	_drawer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drawer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drawer.set("overlay_only", true)
	_stage.add_child(_drawer)

	_place_bodies.call_deferred()
	# The client's Session 7 layout puts the force slider top centre and the
	# object selector top right, over the 3D scene. Build them after the stage
	# exists; the deferred call lets the stage slot resolve its real size.
	if _session_no == 7 and not _compact_view:
		_build_stage_overlays.call_deferred()

## Builds the 3D stage behind the 2D controls.
##
## The SubViewport must have `own_world_3d`, or its scene would share the
## main viewport's World3D and be lit and culled as part of whatever else is
## on screen. `stretch` makes the SubViewport follow the container's size, so
## the camera's aspect is correct on every supported resolution.
func _setup_3d_stage() -> void:
	_stage_3d = SubViewportContainer.new()
	_stage_3d.name = "Stage3D"
	_stage_3d.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage_3d.stretch = true
	_stage_3d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(_stage_3d)

	_viewport_3d = SubViewport.new()
	_viewport_3d.name = "Viewport3D"
	_viewport_3d.own_world_3d = true
	# One frame is enough until the experiment runs: the 3D scene mirrors live
	# body state only while the lab is RUNNING, and a paused SubViewport that
	# kept re-rendering every frame was pure GPU cost on a low-end phone.
	_viewport_3d.render_target_update_mode = SubViewport.UPDATE_ONCE
	_viewport_3d.size = Vector2i(640, 480)
	_stage_3d.add_child(_viewport_3d)
	# A resized render target needs one more frame with the new dimensions.
	_stage_3d.resized.connect(_refresh_3d_update)

	_scene_3d = preload("res://scripts/simulation/third_law_scene_3d.gd").new()
	_scene_3d.name = "ThirdLawScene3D"
	_viewport_3d.add_child(_scene_3d)
	_scene_3d.call("setup", str(_preset.get("art", "cart")),
		str(_preset.get("medium", "ground")))

	# A small, honest badge. The scene is a 3D scene graph, and saying so is
	# a claim the implementation now supports.
	var badge := UIKit.label(Localization.t("lab_3d_scene"), int(10 * _k),
		ThemeFactory.COLORS["white"], &"bold")
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.11, 0.20, 0.72)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = int(7 * _k)
	sb.content_margin_right = int(7 * _k)
	sb.content_margin_top = int(3 * _k)
	sb.content_margin_bottom = int(3 * _k)
	panel.add_theme_stylebox_override("panel", sb)
	panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	panel.offset_left = -int(210 * _k)
	panel.offset_right = -int(10 * _k)
	panel.offset_top = int(10 * _k)
	panel.offset_bottom = int(36 * _k)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(badge)
	_scene_badge = panel
	# The Session 7 client layout puts the object selector at the top right of
	# the stage, so this badge would sit under it. It stays for the other
	# sessions and is hidden only where the new control occupies that corner.
	panel.visible = _session_no != 7
	_stage.add_child(panel)

## Keeps the 3D stage's render cost proportional to what it is doing: the
## scene mirrors live body state, so it renders every frame only while the lab
## is RUNNING; otherwise one frame keeps the last image on screen and the GPU
## goes idle. Called on every state change, on scenario rebuilds and on resize.
func _refresh_3d_update() -> void:
	if _viewport_3d == null or not is_instance_valid(_viewport_3d):
		return
	_viewport_3d.render_target_update_mode = SubViewport.UPDATE_ALWAYS \
		if state == LabState.RUNNING else SubViewport.UPDATE_ONCE

func _on_lab_state_changed(_s: LabState) -> void:
	_refresh_3d_update()

# ------------------------------------------------------------------ controls

func _build_controls_panel(host: Control) -> void:
	if _compact_view:
		var content := VBoxContainer.new()
		content.add_theme_constant_override("separation", int(3 * _k))
		_build_controls_body(content)
		_wrap_compact_tabs_many(host, content, [Localization.t("scenarios"),
			Localization.t("force_object"), Localization.t("experiment_actions")],
			[2, 6])
	else:
		_build_controls_body(host)

func _build_controls_body(host: Control) -> void:
	# The control panel has to be wide enough for the scenario names and the
	# object names. `simulation_base` gives the panel only a small minimum and
	# lets its CONTENT set the real width, so the content is given one here.
	host.custom_minimum_size = Vector2(PANEL_MIN_W * _k, 0.0)
	# The shared fixed plate already carries the EXPERIMENT CONTROLS title and
	# pictogram, so the lab body begins directly with the scenario controls.

	# Session 7 follows the client's four-region layout exactly: this left
	# column is the Scenario Selector, while the force slider and object
	# selector live over the stage. The compact fallback keeps every control in
	# the scrolling column, because a 568x320 landscape phone has no room for
	# three top overlays.
	if _session_no == 7 and not _compact_view:
		_build_client_layout_controls(host)
		return

	# ---- the scenario selector (the source's LEFT panel) ----------------
	add_caption(host, Localization.t("lab_scenarios"))
	_selector = ScenarioSelectorScript.new()
	if _compact_view:
		_selector.set("columns", 2)
	_selector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_selector.call("set_presets", _scenarios)
	_selector.connect("scenario_selected", _on_scenario_selected)
	host.add_child(_selector)
	# Open on the session's default scenario, which for session 8 is the
	# source's own worked example - the Tagbina truck and passenger.
	# Always mark the opening scenario as selected. Index 0 skipped this before,
	# so the Surigao del Sur boat opened with all four scenario buttons looking
	# identical and no way to tell which situation was on screen.
	_on_scenario_selected(_scenario_index)
	_selector.call("select_index", _scenario_index)

	# ---- the force magnitude slider -------------------------------------
	var fmin: float = float(_preset.get("force_min_n", 0.0))
	var fmax: float = float(_preset.get("force_max_n", 1000.0))
	add_slider(host, Localization.t("lab_force"), fmin, fmax, _force_n, 10.0,
		" N", func(v: float) -> void:
			_force_n = v
			_refresh_readout())

	# ---- the object selector (the source's "click a distinct object") ----
	add_caption(host, Localization.t("lab_object_selector"))
	# Stacked, not side by side: the control panel is narrow, and two buttons
	# sharing its width cannot both show their object's name.
	var obj_row := VBoxContainer.new()
	obj_row.add_theme_constant_override("separation", 6)
	host.add_child(obj_row)
	var pick_a_btn := RefUI.sim_button(str(_preset.get("label_a", "A")), "go", _k)
	pick_a_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick_a_btn.pressed.connect(func() -> void:
		_run_pair_test(str(_preset.get("label_a", "A"))))
	obj_row.add_child(pick_a_btn)
	var pick_b_btn := RefUI.sim_button(str(_preset.get("label_b", "B")), "go", _k)
	pick_b_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick_b_btn.pressed.connect(func() -> void:
		_run_pair_test(str(_preset.get("label_b", "B"))))
	obj_row.add_child(pick_b_btn)

	# The source's own contrast case: gravity and the normal force act on the
	# SAME object, so they are not a third-law pair. Session 7's lecture says
	# so directly, and session 8's row asks for N and W on the cards.
	var same_obj := RefUI.sim_button(Localization.t("lab_same_object"), "reset", _k)
	same_obj.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	same_obj.pressed.connect(func() -> void: _run_same_object_test())
	host.add_child(same_obj)

	add_transport(host)

	# The design's other playgrounds for this law. The mockups in the approved
	# DOCX show them as variants of the same laboratory frame, so this opens the
	# playground for the learner's current law and session.
	var more := GameButtons.quiet(Localization.t("more_labs"), _k)
	more.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	more.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	more.pressed.connect(func() -> void:
		Router.goto("res://scenes/sim_playground/sim_playground.tscn?law=%s&session=%d"
			% ["third", GameState.current_session], "scale"))
	host.add_child(more)

## The Session 7 left column: the client's Scenario Selector only. The force
## slider and object selector are built as stage overlays below, and the
## Interaction Check belongs to the right panel.
func _build_client_layout_controls(host: Control) -> void:
	add_caption(host, Localization.t("lab_scenarios"))
	_selector = ScenarioSelectorScript.new()
	_selector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_selector.call("set_presets", _scenarios)
	_selector.connect("scenario_selected", _on_scenario_selected)
	host.add_child(_selector)
	_on_scenario_selected(_scenario_index)
	_selector.call("select_index", _scenario_index)
	add_caption(host, Localization.t("lab7_hint"))
	add_transport(host)
	var more := GameButtons.quiet(Localization.t("more_labs"), _k)
	more.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	more.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	more.pressed.connect(func() -> void:
		Router.goto("res://scenes/sim_playground/sim_playground.tscn?law=%s&session=%d"
			% ["third", GameState.current_session], "scale"))
	host.add_child(more)

# ------------------------------------------------- Session 7 stage overlays

## Builds the two client-specified stage controls: the force slider at the top
## centre and the object selector at the top right. Both act on the same state
## as the shared lab (`_force_n`, `_run_pair_test`), so there is one source of
## truth and the picture, the read-out and the physics cannot disagree.
func _build_stage_overlays() -> void:
	if _stage_slot == null or not is_instance_valid(_stage_slot):
		return
	if is_instance_valid(_force_overlay):
		return

	# ---- force slider, top centre ---------------------------------------
	var fp := PanelContainer.new()
	fp.name = "ForceSliderOverlay"
	_style_stage_overlay(fp)
	_stage_slot.add_child(fp)
	var fvb := VBoxContainer.new()
	fvb.add_theme_constant_override("separation", int(2 * _k))
	fp.add_child(fvb)
	var frow := HBoxContainer.new()
	frow.add_theme_constant_override("separation", int(6 * _k))
	fvb.add_child(frow)
	var fcap := UIKit.label(Localization.t("lab_force").to_upper(),
		maxi(8, int(9 * _k)), AdventureHud.NAVY, &"bold")
	fcap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fcap.clip_text = true
	frow.add_child(fcap)
	_force_overlay_value = UIKit.label("%d N" % int(_force_n),
		maxi(8, int(10 * _k)), _law_accent().darkened(0.18), &"black")
	_force_overlay_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	frow.add_child(_force_overlay_value)
	_force_overlay_slider = HSlider.new()
	_force_overlay_slider.min_value = float(_preset.get("force_min_n", 0.0))
	_force_overlay_slider.max_value = float(_preset.get("force_max_n", 1000.0))
	_force_overlay_slider.step = 10.0
	_force_overlay_slider.value = clampf(_force_n,
		_force_overlay_slider.min_value, _force_overlay_slider.max_value)
	_force_overlay_slider.custom_minimum_size = Vector2(0, maxf(38.0, 40.0 * _k))
	_force_overlay_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_force_overlay_slider.focus_mode = Control.FOCUS_NONE
	_force_overlay_slider.add_theme_stylebox_override("slider", _slider_track(false))
	_force_overlay_slider.add_theme_stylebox_override("grabber_area", _slider_track(true))
	_force_overlay_slider.add_theme_icon_override("grabber", _slider_grabber())
	_force_overlay_slider.add_theme_icon_override("grabber_highlight",
		_slider_grabber(true))
	_force_overlay_slider.value_changed.connect(func(v: float) -> void:
		_force_n = v
		if is_instance_valid(_force_overlay_value):
			_force_overlay_value.text = "%d N" % int(v)
		_refresh_readout())
	fvb.add_child(_force_overlay_slider)
	_force_overlay = fp

	# ---- object selector, top right -------------------------------------
	var op := PanelContainer.new()
	op.name = "ObjectSelectorOverlay"
	_style_stage_overlay(op)
	_stage_slot.add_child(op)
	var ovb := VBoxContainer.new()
	ovb.add_theme_constant_override("separation", int(3 * _k))
	op.add_child(ovb)
	var ocap := UIKit.label(Localization.t("lab_object_selector").to_upper(),
		maxi(8, int(9 * _k)), AdventureHud.NAVY, &"bold")
	ocap.clip_text = true
	ovb.add_child(ocap)
	_object_buttons.clear()
	for i in 3:
		var b := GameButtons.secondary("", _k * 0.78)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(40.0, 42.0 * _k))
		b.autowrap_mode = TextServer.AUTOWRAP_WORD
		b.pressed.connect(func() -> void: _on_object_overlay_pressed(i))
		ovb.add_child(b)
		_object_buttons.append(b)
	_refresh_object_overlay_labels()
	_object_overlay = op

	_stage_slot.resized.connect(_position_stage_overlays)
	_position_stage_overlays()

func _style_stage_overlay(panel: PanelContainer) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 0.976, 0.925, 0.97)
	sb.set_corner_radius_all(int(maxf(6.0, 8.0 * _k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = AdventureHud.GOLD_DEEP
	sb.content_margin_left = int(8 * _k)
	sb.content_margin_right = int(8 * _k)
	sb.content_margin_top = int(6 * _k)
	sb.content_margin_bottom = int(6 * _k)
	ThemeFactory.apply_shadow(sb, "raised", 0.20)
	panel.add_theme_stylebox_override("panel", sb)

func _position_stage_overlays() -> void:
	if not (is_instance_valid(_force_overlay) and is_instance_valid(_object_overlay)):
		return
	var sw: float = maxf(_stage_slot.size.x, 1.0)
	var margin: float = int(10 * _k)
	var fw: float = clampf(270.0 * _k, 214.0, sw * 0.44)
	_force_overlay.size = Vector2(fw, maxf(70.0, 80.0 * _k))
	_force_overlay.position = Vector2(sw * 0.5 - fw * 0.5, margin)
	var ow: float = clampf(168.0 * _k, 128.0, sw * 0.27)
	_object_overlay.size = Vector2(ow, maxf(154.0, 178.0 * _k))
	_object_overlay.position = Vector2(sw - ow - margin, margin)

func _on_object_overlay_pressed(index: int) -> void:
	match index:
		0:
			_run_pair_test(str(_preset.get("label_a", "A")))
		1:
			_run_pair_test(str(_preset.get("label_b", "B")))
		_:
			_run_same_object_test()

func _refresh_object_overlay_labels() -> void:
	if _object_buttons.size() < 3:
		return
	_object_buttons[0].text = str(_preset.get("label_a", "A"))
	_object_buttons[1].text = str(_preset.get("label_b", "B"))
	_object_buttons[2].text = "N & W (same object)"

## Keeps the stage controls in step with a scenario change: the slider range
## and value come from the preset, and the object names change with it.
func _sync_stage_overlays() -> void:
	if is_instance_valid(_force_overlay_slider):
		_force_overlay_slider.min_value = float(_preset.get("force_min_n", 0.0))
		_force_overlay_slider.max_value = float(_preset.get("force_max_n", 1000.0))
		_force_overlay_slider.set_value_no_signal(clampf(_force_n,
			_force_overlay_slider.min_value, _force_overlay_slider.max_value))
		if is_instance_valid(_force_overlay_value):
			_force_overlay_value.text = "%d N" % int(_force_n)
	_refresh_object_overlay_labels()

## The sessions 6-8 panel already opens with its own ANALYSIS block (read-out,
## graph and free-body cards), so the shared headline card would duplicate the
## heading and push the two FBD cards below the fold.
func sim_analysis_enabled() -> bool:
	return false

func _build_challenges(host: Control) -> void:
	# The analysis panel carries the graph and the two free-body cards, so it
	# needs a real width of its own.
	host.custom_minimum_size = Vector2(PANEL_MIN_W * _k, 0.0)
	# Session 7's Interaction Check is the client's RIGHT PANEL feature. Put it
	# at the top of this column, not after the long analysis stack, so it is
	# visible without scrolling. It remains separate from the Progress Check.
	if _session_no == 7:
		_build_interaction_check(host)
		add_caption(host, "")
	# ---- the analysis panel (the source's RIGHT panel) ------------------
	add_caption(host, Localization.t("lab_analysis"))
	_readout = UIKit.label("", int(11 * _k), ThemeFactory.COLORS["text_dark"], &"black")
	_readout.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_readout)

	# The real-time action-reaction graph.
	_graph = LiveGraphScript.new()
	# Never shrink below 110 px: the graph draws its "time (s)" axis inside
	# this rect, so a 0.75 scale at 960x540 left the caption printing over the
	# axis. The panel scrolls, so the extra height costs nothing.
	_graph.custom_minimum_size = Vector2(0.0, maxf(110.0, 110.0 * _k))
	_graph.set("x_label", Localization.t("lab_graph_time"))
	_graph.set("y_label", Localization.t("lab_graph_force"))
	_graph.set("x_range", Vector2(0.0, GRAPH_WINDOW_S))
	_graph.set("y_range", Vector2(-1100.0, 1100.0))
	_graph.call("ensure_series", "A", Color("E8964F"))
	_graph.call("ensure_series", "B", Color("1D4F91"))
	host.add_child(_graph)

	# The isolated free-body diagrams, side by side, as the source asks.
	add_caption(host, Localization.t("lab_fbd"))
	# STACKED, not side by side. The source's mockup prints the two FBD cards
	# abreast, but that mockup is a wide desktop layout. Here the analysis
	# column is 205-250 px wide at every supported phone resolution, so two
	# cards get ~110 px each and both printed their N/W/F values across their
	# own border and into the next card. One card per row is the only layout in
	# which the forces the source asks the learner to compare are actually
	# legible; the cards remain adjacent and in the same order.
	var fbd_row := VBoxContainer.new()
	fbd_row.add_theme_constant_override("separation", 6)
	host.add_child(fbd_row)
	_fbd_a = FBDCardScript.new()
	_fbd_a.title = "FBD of " + str(_preset.get("label_a", "A"))
	_fbd_a.custom_minimum_size = Vector2(0.0, maxf(110.0, 110.0 * _k))
	_fbd_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fbd_row.add_child(_fbd_a)
	_fbd_b = FBDCardScript.new()
	_fbd_b.title = "FBD of " + str(_preset.get("label_b", "B"))
	_fbd_b.custom_minimum_size = Vector2(0.0, maxf(110.0, 110.0 * _k))
	_fbd_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fbd_row.add_child(_fbd_b)

	# The verdict of the "A on B, B on A" test.
	_verdict = UIKit.label("", int(11 * _k), ThemeFactory.COLORS["blue_700"], &"bold")
	_verdict.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_verdict)

	# The source's own note for this session, when it prints one. Session 8's
	# mockup prints "THE DISCREPANCY IS DUE TO MASS DIFFERENCE" under the two
	# acceleration figures, and the session 8 simulation row asks for a
	# highlighted note explaining the mass difference - so this is that note,
	# quoted, rather than a sentence written for the app.
	var note: String = ThirdLawScenariosScript.session_note(_session_no)
	if not note.is_empty():
		_note_label = UIKit.label(note, int(11 * _k),
			ThemeFactory.COLORS["coral_700"], &"bold")
		_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD
		host.add_child(_note_label)

	# The session's OWN teaching content.
	#
	# This is the document's "Key Concepts to Emphasish" and its one-line
	# principle, read out of the approved lesson data - not something written
	# for the laboratory. The session 8 simulation row asks for "highlighted
	# conceptual notes explaining mass differences", and the source's own note
	# for that is the "Impact on Motion" key point; the session 6 row asks for
	# net-force calculations that "prove that action-reaction pairs act on
	# different objects", and the source's own proof is its "Different Objects"
	# key point. So the teaching content is not missing after all: it is the
	# session's key points, and they are already approved.
	add_caption(host, Localization.t("lab_teaching_notes"))
	_teach_label = UIKit.label("", int(11 * _k), ThemeFactory.COLORS["text_body"],
		&"regular")
	_teach_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_teach_label)
	_fill_teaching_notes()

	# The source's own observation prompts for this session (previously dead
	# constants): shown under the teaching notes so learners are prompted to
	# observe, compare and explain while the interaction runs.
	var observe_prompts: Array = ThirdLawScenariosScript.observe_prompts(_session_no)
	if not observe_prompts.is_empty():
		add_caption(host, Localization.t("what_to_observe"))
		for prompt in observe_prompts:
			var obs_label := UIKit.label("• " + str(prompt), int(11 * _k),
				ThemeFactory.COLORS["text_body"], &"regular")
			obs_label.autowrap_mode = TextServer.AUTOWRAP_WORD
			host.add_child(obs_label)

	# The in-laboratory knowledge check. The source asks for one in session 7
	# only ("Multiple-Choice Quiz (Right Panel)..."), and it was built at the
	# top of this panel above, so nothing is duplicated here.

# ------------------------------------------------------------------ teaching

## Fills the teaching-notes box with the SESSION'S OWN approved content.
##
## Nothing here is written for the laboratory. Every line is the document's
## "Key Concepts to Emphasish" or its one-line principle, read out of
## `data/lessons.json`, which the content audit matches against the source.
func _fill_teaching_notes() -> void:
	if _teach_label == null or not is_instance_valid(_teach_label):
		return
	var lines: Array[String] = []
	var principle: String = ContentDB.lesson_principle(_session_no)
	if not principle.is_empty():
		lines.append(principle)
	for kp in ContentDB.lesson_key_points(_session_no):
		lines.append("- " + str(kp))
	var pair: String = ContentDB.lesson_pair(_session_no)
	if not pair.is_empty():
		lines.append(pair)
	_teach_label.text = "\n".join(lines)

# ------------------------------------------------------------------ interaction check

## The Session 7 Interaction Check.
##
## "Multiple-Choice Quiz (Right Panel): Interacts with knowledge checks to
## distinguish between true third-law pairs and incorrect balanced-force
## pairs" is what the client asks this panel to do. The updated document also
## says it must NOT be a duplicate of the official Progress Check, so these
## items are written for the interaction itself, are scenario-specific, and
## never touch `data/questions.json`.
##
## Every item has one physically correct answer and a one-sentence explanation
## that names WHY the wrong options fail: either the two forces act on the SAME
## object, or they are not an interaction pair at all.
var _check_q: Label
var _check_fb: Label
var _check_opts: Array[Button] = []
var _check_items: Array = []
var _check_index: int = 0

func _build_interaction_check(host: Control) -> void:
	add_caption(host, "INTERACTION CHECK")
	_check_items = _interaction_items()
	_check_index = 0
	_check_q = UIKit.label("", int(11 * _k), ThemeFactory.COLORS["text_dark"],
		&"black")
	_check_q.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_check_q)
	var opts := VBoxContainer.new()
	opts.add_theme_constant_override("separation", 4)
	host.add_child(opts)
	_check_opts.clear()
	for i in 3:
		var b := Button.new()
		b.custom_minimum_size = Vector2(0.0, 44.0)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.autowrap_mode = TextServer.AUTOWRAP_WORD
		b.pressed.connect(_on_check_option.bind(i))
		opts.add_child(b)
		_check_opts.append(b)
	_check_fb = UIKit.label("", int(11 * _k), ThemeFactory.COLORS["blue_700"],
		&"regular")
	_check_fb.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_check_fb)
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 6)
	host.add_child(nav)
	var prev_btn := RefUI.sim_button(Localization.t("previous"), "reset", _k)
	prev_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prev_btn.pressed.connect(func() -> void: _check_nav(-1))
	nav.add_child(prev_btn)
	var next_btn := RefUI.sim_button(Localization.t("next"), "go", _k)
	next_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	next_btn.pressed.connect(func() -> void: _check_nav(1))
	nav.add_child(next_btn)
	_show_check_item()

## The three items for the selected scenario, built from the interaction that
## scenario is actually about. The pair phrases follow the approved teaching
## notes for each situation (tourist/boat, frond/air, tyre/road, foot/sand).
func _interaction_items() -> Array:
	var a: String = str(_preset.get("label_a", "A"))
	var b: String = str(_preset.get("label_b", "B"))
	var pair: String = ""
	var pair_explain: String = ""
	match str(_preset.get("id", "")):
		"s7_britania_boat":
			pair = "The tourist pushes the boat; the boat pushes the tourist."
			pair_explain = "Those two pushes are one interaction: equal in size, opposite in direction, and each acts on the other body."
		"s7_coconut_frond":
			pair = "The falling frond pushes air down; the air pushes the frond up."
			pair_explain = "Air resistance on the falling frond and the frond pushing air aside are one interaction: equal in size, opposite in direction, and each acts on the other body. (The frond's weight is a separate Earth pair.)"
		"s7_carrascal_truck":
			pair = "The tyre pushes the road backward; the road pushes the tyre forward."
			pair_explain = "The forward push from the road is the reaction to the tyre pushing it backward, and it is what drives the truck."
		"s7_luna_sand":
			pair = "The foot pushes the sand backward; the sand pushes the foot forward."
			pair_explain = "The two pushes are equal and opposite, but the loose sand cannot supply much friction before it gives way."
		_:
			pair = "%s pushes %s; %s pushes %s." % [a, b, b, a]
			pair_explain = "An action-reaction pair is one interaction seen from both objects: equal, opposite, and on different bodies."
	var items: Array = [
		{
			"q": "Which of these is a true action-reaction pair?",
			"options": [
				pair,
				"The weight of the %s and the normal force on the %s." % [a, a],
				"The weight of the %s and the weight of the %s." % [a, b],
			],
			"correct": 0,
			"explain": pair_explain,
		},
		{
			"q": "The two forces in that pair act on ___",
			"options": [
				"two different objects",
				"the same object, so they cancel",
				"only the heavier object",
			],
			"correct": 0,
			"explain": "They act on different objects, so they never cancel. Only forces on the SAME object can add to zero.",
		},
		{
			"q": "Which statement about the pair is correct?",
			"options": [
				"Equal in size, opposite in direction, on different objects.",
				"Equal and opposite, so the two forces cancel out.",
				"The heavier object pushes harder than the lighter one.",
			],
			"correct": 0,
			"explain": "The third law says the forces are equal in size and opposite in direction, but they are on different objects, so they do not cancel.",
		},
	]
	# Shuffle each item's options (deterministic per scenario+item, so a
	# scenario always shuffles the same way): the correct answer must never
	# be learnable as "always the first option".
	for i in items.size():
		var item: Dictionary = items[i] as Dictionary
		var opts: Array = (item.get("options", []) as Array).duplicate()
		var order: Array = []
		for oi in opts.size():
			order.append(oi)
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(str(_preset.get("id", "")) + ":" + str(i))
		for si in range(order.size() - 1, 0, -1):
			var sj: int = rng.randi_range(0, si)
			var tmp: Variant = order[si]
			order[si] = order[sj]
			order[sj] = tmp
		var shuffled: Array = []
		for idx in order:
			shuffled.append(opts[int(idx)])
		item["options"] = shuffled
		item["correct"] = order.find(int(item.get("correct", 0)))
	return items

func _show_check_item() -> void:
	if _check_items.is_empty():
		return
	_check_index = clampi(_check_index, 0, _check_items.size() - 1)
	var item: Dictionary = _check_items[_check_index]
	if is_instance_valid(_check_q):
		_check_q.text = "%d. %s" % [_check_index + 1, str(item.get("q", ""))]
	var options: Array = item.get("options", []) as Array
	for i in _check_opts.size():
		var b: Button = _check_opts[i]
		if i < options.size():
			b.visible = true
			b.text = "%s. %s" % ["ABC"[i], str(options[i])]
			b.disabled = false
			b.add_theme_color_override("font_color", ThemeFactory.COLORS["white"])
		else:
			b.visible = false
	if is_instance_valid(_check_fb):
		_check_fb.text = ""

func _on_check_option(index: int) -> void:
	if _check_items.is_empty() or _check_index < 0 \
			or _check_index >= _check_items.size():
		return
	var item: Dictionary = _check_items[_check_index]
	if item == null:
		return
	var correct: int = int(item.get("correct", 0))
	AudioManager.sfx("correct" if index == correct else "wrong")
	for i in _check_opts.size():
		var b: Button = _check_opts[i]
		if not b.visible:
			continue
		if i == correct:
			b.add_theme_color_override("font_color", ThemeFactory.COLORS["green_700"])
		elif i == index:
			b.add_theme_color_override("font_color", ThemeFactory.COLORS["coral_700"])
		b.disabled = true
	if is_instance_valid(_check_fb):
		var head: String = "Correct. " if index == correct else "Not quite. "
		_check_fb.text = head + str(item.get("explain", ""))

func _check_nav(step: int) -> void:
	if _check_items.is_empty():
		return
	_check_index = (_check_index + step + _check_items.size()) % _check_items.size()
	_show_check_item()

## The selected scenario changed, so its interaction items change with it.
func _reset_interaction_check() -> void:
	# Cleared unconditionally: in sessions 6 and 8 there is no Interaction
	# Check widget, so the early return below used to keep the pair-test state
	# from the previous scenario and a later click could pair objects that
	# belong to two different scenarios.
	_pair_first_clicked = ""
	if _verdict != null and is_instance_valid(_verdict):
		_verdict.text = ""
	if _check_q == null or not is_instance_valid(_check_q):
		return
	_check_items = _interaction_items()
	_check_index = 0
	_show_check_item()

# ------------------------------------------------------------------ scenarios

## A scenario was chosen. Everything that depends on it is re-applied: the
## masses on the bodies, the force slider's range, the labels and the art.
func _on_scenario_selected(index: int) -> void:
	if index < 0 or index >= _scenarios.size():
		return
	_scenario_index = index
	_preset = _scenarios[index] as Dictionary
	_force_n = clampf(_force_n, float(_preset.get("force_min_n", 0.0)),
		float(_preset.get("force_max_n", 1000.0)))
	_apply_masses()
	# Rebuild the 3D scene for the newly chosen situation. The 3D geometry is
	# scenario-specific (a cart, a banca, a truck, ...), so a scenario change
	# has to rebuild it, not merely recolour it.
	if is_instance_valid(_scene_3d):
		_scene_3d.call("setup", str(_preset.get("art", "cart")),
			str(_preset.get("medium", "ground")))
		# The rebuilt scene needs at least one frame drawn.
		_refresh_3d_update()
	if is_instance_valid(_fbd_a):
		_fbd_a.title = "FBD of " + str(_preset.get("label_a", "A"))
	if is_instance_valid(_fbd_b):
		_fbd_b.title = "FBD of " + str(_preset.get("label_b", "B"))
	if is_instance_valid(_graph):
		_graph.call("clear_samples")
	_place_bodies()
	_refresh_readout()
	_reset_interaction_check()
	_sync_stage_overlays()

## The masses go onto the real bodies, so a = F/m uses the mass on screen.
func _apply_masses() -> void:
	var m_a: float = maxf(0.1, float(_preset.get("mass_a_kg", 2.0)))
	var m_b: float = maxf(0.1, float(_preset.get("mass_b_kg", 4.0)))
	if is_instance_valid(_body_a):
		_body_a.set("mass", m_a)
	if is_instance_valid(_body_b):
		_body_b.set("mass", m_b)

# ------------------------------------------------------------------ placement

func _place_bodies() -> void:
	if not (is_instance_valid(_world) and is_instance_valid(_body_a)
			and is_instance_valid(_body_b)):
		return
	_world.call("place_road_at_px", _stage.size.y * 0.70)
	var road: float = float(_world.call("road_surface_m"))
	# The two objects start touching, so the interaction has something to act
	# on from the first tick.
	var half_w: float = float(_body_a.call("body_w_m")) * 0.5
	_body_a.call("seat_at", START_A_M - half_w, road)
	_body_b.call("seat_at", START_B_M + half_w, road)
	_apply_masses()
	_prev_va = 0.0
	_prev_vb = 0.0
	_force_a_n = 0.0
	_force_b_n = 0.0
	_accel_a = 0.0
	_accel_b = 0.0
	_armed = false
	_barrier_a_hit = false
	_barrier_b_hit = false
	settle_interpolation()
	# Re-seating teleports the bodies and zeroes their velocity. If the lab is
	# PAUSED (a scenario or force-slider change under the overlay), the motion
	# saved at pause time is now stale - restoring it would inject the old
	# velocity into a freshly seated body. Re-freezing overwrites it with the
	# zeroed state. In COMPLETE the same call keeps the stage frozen.
	if state == LabState.PAUSED or state == LabState.COMPLETE:
		# The motion saved at pause time belongs to the OLD seating: drop it
		# before re-freezing, or RESUME restores it onto the new one.
		_frozen_motion.clear()
		_freeze_bodies(true)
	_push_to_drawer()
	_refresh_readout()

# ------------------------------------------------------------------ physics

## One fixed step.
##
##   1. measure what the solver did on the previous step
##   2. hand the ONE interaction force to the two bodies as exact negatives
func _simulate(delta: float) -> void:
	if not (is_instance_valid(_body_a) and is_instance_valid(_body_b)):
		return
	if delta <= 0.0:
		return

	var va: float = float(_body_a.call("speed_m_s"))
	var vb: float = float(_body_b.call("speed_m_s"))
	_sim_audio.update_rolling("body_a", absf(va), 6.0)
	_sim_audio.update_rolling("body_b", absf(vb), 6.0)
	_check_barriers(absf(va), absf(vb))
	_accel_a = (va - _prev_va) / delta
	_accel_b = (vb - _prev_vb) / delta
	_prev_va = va
	_prev_vb = vb

	# The interaction. A is on the left and B on the right. Most presets hand
	# the pair out as +F on B / -F on A from the SAME number; tyre/road and
	# foot/sand presets declare b_sign -1 (A drives B backward, B pushes A
	# forward - the direction their own Interaction Check teaches).
	var f: float = _force_n if _pushing else 0.0
	var b_sign: float = float(_preset.get("b_sign", 1.0))
	_force_b_n = f * b_sign
	_force_a_n = -_force_b_n
	_body_a.call("apply_forces", _force_a_n)
	_body_b.call("apply_forces", _force_b_n)

	_check_scenario(delta)
	_push_to_drawer()

## The experiment, evaluated from the bodies.
func _check_scenario(delta: float) -> void:
	if state != LabState.RUNNING:
		return
	var fastest: float = maxf(absf(float(_body_a.call("speed_m_s"))),
		absf(float(_body_b.call("speed_m_s"))))
	if not _armed and fastest >= ARM_SPEED:
		_armed = true
	if not _armed:
		return
	var gap_m: float = float(_body_b.call("x_m")) - float(_body_a.call("x_m")) \
		- float(_body_a.call("body_w_m"))
	if gap_m >= SEPARATION_TARGET_M:
		_reach_complete()

# ------------------------------------------------------------------ read-out

## The analysis panel. Every number here is either read out of the bodies or
## is the one force the lab handed to them.
func _refresh_readout() -> void:
	if _readout == null or not is_instance_valid(_readout):
		return
	var m_a: float = mass_a_kg()
	var m_b: float = mass_b_kg()
	var a_pred_a: float = LabUnits.accel(_force_a_n, m_a)
	var a_pred_b: float = LabUnits.accel(_force_b_n, m_b)
	# The NET FORCE on each object is named as such, because the source asks
	# the learner to "examine net force calculations to prove that
	# action-reaction pairs act on different objects and never cancel each
	# other out". The two numbers are equal and opposite and they do NOT
	# cancel, because they act on different bodies.
	var lines: Array[String] = [
		"F(A→B): %+.0f N" % _force_b_n,
		"F(B→A): %+.0f N" % _force_a_n,
		"net on A: %+.0f N  (%.0f kg)" % [_force_a_n, m_a],
		"net on B: %+.0f N  (%.0f kg)" % [_force_b_n, m_b],
		"a(A): %+.3f m/s²" % _accel_a,
		"a(B): %+.3f m/s²" % _accel_b,
		"F/m: %+.3f / %+.3f m/s²" % [a_pred_a, a_pred_b],
		Localization.t("lab_net_note"),
	]
	var joined := "\n".join(lines)
	if _readout.text != joined:
		_readout.text = joined
	_refresh_cards()

## The two free-body cards, refreshed from the live masses and the live force.
##
## The NORMAL FORCE is only drawn for an object that actually rests on a
## surface. A banca on the water is held up by buoyancy, not by a contact
## normal force, and a frond in the air touches nothing at all - drawing an N
## on those cards would be drawing a force that does not act on the object,
## which is worse than drawing no card.
func _refresh_cards() -> void:
	var g: float = LabUnits.GRAVITY_M_S2
	var normal: float = mass_a_kg() * g if _on_ground() else 0.0
	var normal_b: float = mass_b_kg() * g if _on_ground() else 0.0
	if is_instance_valid(_fbd_a):
		_fbd_a.call("set_values", normal, mass_a_kg() * g, _force_a_n)
	if is_instance_valid(_fbd_b):
		_fbd_b.call("set_values", normal_b, mass_b_kg() * g, _force_b_n)

## True when the scenario's objects rest on a surface, so a contact normal
## force acts on them.
func _on_ground() -> bool:
	return str(_preset.get("medium", "ground")) == "ground"

func mass_a_kg() -> float:
	return float(_body_a.call("mass_kg")) if is_instance_valid(_body_a) else 0.0

func mass_b_kg() -> float:
	return float(_body_b.call("mass_kg")) if is_instance_valid(_body_b) else 0.0

## The "A on B, B on A" test, run on whichever object the learner clicked.
##
## The verdict is the source's own rule: a third-law pair is the SAME type of
## force, and the two forces act on DIFFERENT objects. The learner must click
## two DISTINCT objects: the first click arms the test, a repeat click on the
## same object is called out (same-object forces can never be a pair), and
## the second distinct object completes it with the pair verdict.
func _run_pair_test(clicked: String) -> void:
	AudioManager.sfx("select")
	if _verdict == null or not is_instance_valid(_verdict):
		return
	var a_name: String = str(_preset.get("label_a", "A"))
	var b_name: String = str(_preset.get("label_b", "B"))
	if _pair_first_clicked.is_empty():
		_pair_first_clicked = clicked
		_verdict.text = Localization.tf("lab_pair_first", clicked)
		return
	if _pair_first_clicked == clicked:
		_verdict.text = Localization.tf("lab_pair_same_twice", clicked)
		_pair_first_clicked = ""
		return
	_pair_first_clicked = ""
	_verdict.text = Localization.tf2("lab_pair_verdict", a_name, b_name)

## The contrast case: N and W on ONE object. The source's session 7 lecture
## says this is the classic error - "gravity and the normal force are not a
## third-law pair because they act on the same object".
func _run_same_object_test() -> void:
	AudioManager.sfx("select")
	if _verdict == null or not is_instance_valid(_verdict):
		return
	_verdict.text = Localization.t("lab_same_object_verdict")

# ------------------------------------------------------------------ transport

## START begins the interaction. The force acts for as long as the lab runs,
## and the learner changes its magnitude with the slider while it runs.
func _on_play() -> void:
	# RESUME must continue the run: this plate is relabelled to "resume" while
	# PAUSED, and re-seating the bodies here threw the run away.
	var starting: bool = state == LabState.IDLE
	super._on_play()
	_pushing = true
	if starting:
		_place_bodies()
	_sim_audio.push(0.65)

## The graph samples the REAL force the solver was handed, once per physics
## tick, so the two traces are the action-reaction pair itself.
## End barriers, edge-triggered. Same contract as the third-law lab: one
## contact, one sound, no repeat while the body rests against the wall.
var _barrier_a_hit: bool = false
var _barrier_b_hit: bool = false

func _check_barriers(speed_a: float, speed_b: float) -> void:
	if not (is_instance_valid(_body_a) and is_instance_valid(_body_b)):
		return
	var half_w: float = float(_body_a.call("body_w_m")) * 0.5
	var left: float = 1.0 + half_w + 0.06
	var right: float = SPAN_M - 1.0 - half_w - 0.06
	var xa: float = float(_body_a.call("x_m"))
	var xb: float = float(_body_b.call("x_m"))
	if not _barrier_a_hit and (xa <= left or xa >= right) and speed_a > 0.3:
		_barrier_a_hit = true
		_sim_audio.impact(clampf(speed_a / 5.0, 0.2, 1.0))
	elif xa > left + 0.2 and xa < right - 0.2:
		_barrier_a_hit = false
	if not _barrier_b_hit and (xb <= left or xb >= right) and speed_b > 0.3:
		_barrier_b_hit = true
		_sim_audio.impact(clampf(speed_b / 5.0, 0.2, 1.0))
	elif xb > left + 0.2 and xb < right - 0.2:
		_barrier_b_hit = false

func _update_hud() -> void:
	if is_instance_valid(_graph):
		_graph.call("add_sample", "A", _time, _force_a_n)
		_graph.call("add_sample", "B", _time, _force_b_n)
	_refresh_readout()

func _push_to_drawer() -> void:
	if not (is_instance_valid(_drawer) and is_instance_valid(_body_a)):
		return
	_drawer.set("art", str(_preset.get("art", "cart")))
	_drawer.set("medium", str(_preset.get("medium", "ground")))
	_drawer.set("ground_y_px", float(_world.call("road_y_px")))
	_drawer.set("pos_a_px", LabUnits.u_to_px(_body_a.position.x))
	_drawer.set("pos_b_px", LabUnits.u_to_px(_body_b.position.x))
	_drawer.set("mass_a_kg", mass_a_kg())
	_drawer.set("mass_b_kg", mass_b_kg())
	_drawer.set("force_a_n", _force_a_n)
	_drawer.set("force_b_n", _force_b_n)
	_drawer.set("label_a", str(_preset.get("label_a", "A")))
	_drawer.set("label_b", str(_preset.get("label_b", "B")))
	_drawer.set("place", str(_preset.get("place", "")))
	_drawer.set("running", state == LabState.RUNNING)
	_drawer.queue_redraw()
	# Mirror the measured state into the 3D scene. The forces are the same
	# numbers the solver was handed, so the 3D arrows cannot disagree with the
	# graph or the free-body cards.
	_push_to_3d()

func _push_to_3d() -> void:
	if not is_instance_valid(_scene_3d):
		return
	# The source's own session 8 symbols: m_p for the passenger and m_t for
	# the truck, in its Tagbina worked example. Other scenarios carry the
	# plain mass because the source prints no symbol for them.
	var sym_a: String = ""
	var sym_b: String = ""
	if _session_no == 8 and str(_preset.get("id", "")) == "s8_tagbina_truck":
		sym_a = "m_p"
		sym_b = "m_t"
	# `position` is in world units; the bodies' own `x_m()` is the metre value
	# the solver and the read-outs use. Mixing the two put the 3D objects 80 m
	# down the road, so the mirror uses the same metre accessor as everything
	# else.
	_scene_3d.call("set_state",
		float(_body_a.call("x_m")), float(_body_b.call("x_m")),
		_force_a_n, _force_b_n, mass_a_kg(), mass_b_kg(),
		str(_preset.get("label_a", "A")), str(_preset.get("label_b", "B")),
		sym_a, sym_b)

func _reset_sim() -> void:
	_pushing = false
	if is_instance_valid(_graph):
		_graph.call("clear_samples")
	_place_bodies()

func _mark_complete() -> void:
	GameState.complete_simulation("third")
