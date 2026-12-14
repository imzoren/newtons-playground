extends "res://scripts/simulation/simulation_base.gd"

## FIRST LAW OF MOTION - INERTIA (reference board screen 10)
##
## LEFT  : rolling-resistance switch, drive / braking / floor-grip controls,
##         PUSH < / PUSH >, BRAKE, then START / PAUSE / RESET / MARK COMPLETE
## CENTER: a bus rolling on a road with its passenger sliding forward when the
##         brakes are applied
## RIGHT : three numbered inquiry challenges
##
## =========================================================================
## PHYSICS ARCHITECTURE (repair pass, phases 4-8)
## =========================================================================
##
## There are exactly two bodies and both are real `RigidBody2D`s inside one
## metre-scaled `lab_world`:
##
##   LabBus       1500 kg, own colliders, own mass, own suspension
##   LabPassenger  70 kg, own collider, own mass
##
## They are SIBLINGS. The passenger is not parented to the bus and never reads
## the bus's transform. Nothing in this script assigns a position, a velocity
## or an offset - it hands forces to the solver and reads the result back:
##
##   _simulate()          apply_force() on both bodies, then read state back
##   _update_hud()        format numbers that came out of the bodies
##   _push_to_drawer()    metres -> pixels, ONE conversion, for presentation
##
## The old implementation was the opposite of all of that: the bus's x was
## advanced by hand from its speed, its speed was eased toward a magic number,
## and the passenger's forward throw was a third easing curve. Three curves, no
## laws. It could not be wrong about a = F/m because it never computed one.
##
## ## The worked example the lab is built around
##
##   m = 1500 kg, F_brake = 4500 N  ->  a = -3.00 m/s^2
##
## which is the default state. The passenger's floor can only hold them at
## `mu * g` = 0.25 * 9.8 = 2.45 m/s^2, so at 3.00 m/s^2 the floor saturates
## and they keep going. Raise FLOOR GRIP past 0.31 and they stop slipping -
## that threshold is the experiment, and nothing about it is special-cased.
##
## ## Units
##
## Metres, kg, newtons, via `LabUnits`. This file contains no pixel maths in
## its physics; the only pixel values it produces are for the drawer.

## Metres of road laid out. Wide enough that the road always fills the stage.
const SPAN_M := 60.0
## Where the bus waits before the run, m.
const BUS_START_M := 5.5
## Where the passenger stands relative to the bus origin, m. Toward the rear,
## so there is room ahead of them to slide into.
const STAND_OFFSET_M := -2.2
## Metres from the origin to the stop barrier, so a run cannot leave the stage.
const BARRIER_M := 30.0
## Metres the camera may scroll across: the barrier plus a margin, NOT the
## full road. Past the wall nothing happens, and a camera that scrolled to the
## far end would leave the bus off the left edge of the frame.
const CAMERA_SPAN_M := BARRIER_M + 3.0
## Initial floor friction, mirrored from the passenger body's own default. Used
## only to seed a slider before the body exists; the body's constant is the
## real single source and `_setup` pushes this value onto it.
const DEFAULT_FLOOR_MU := 0.25

## ## THE LEARNER'S MASS CONTROL
##
## The curriculum's simulation step asks the learner to "manipulate force,
## mass, and friction in real-time", and names the mass manipulable as
## "Add or remove weight from the object". Until now this laboratory could
## change the force and the friction but not the mass, so one of the three
## things the source asks for was missing.
##
## The default is the brief's own number - 1500 kg, which with the 4500 N
## brake is the 3.00 m/s^2 the worked example is built around - so the lab
## opens exactly as it always has. The range is a light bus to a loaded one,
## and 1500 kg sits on the step grid, so the default is a value the slider can
## actually show.
##
## Q12 in the decision sheet asks EDUC whether the control should be a slider
## or the source's "switching between light crates and heavy boxes". A slider
## is the smaller and more reversible of the two, it is the control the
## laboratory already uses for everything else, and it satisfies "add or
## remove weight" on its own - a two-position switch can be added on top of it
## later without changing the default. This is a development choice, not an
## approved one.
const DEFAULT_BUS_MASS_KG := 1500.0
const BUS_MASS_MIN_KG := 300.0
const BUS_MASS_MAX_KG := 3000.0
const BUS_MASS_STEP_KG := 50.0

## ## THE PASSENGER PRESETS AND THE SEATBELT (mockup image47.jpg)
##
## The approved DOCX's "INERTIA IN VEHICLES LAB" mockup prints three passenger
## presets - LOW MASS: 5 kg, MEDIUM MASS: 40 kg, HIGH MASS: 80 kg - and a
## SEATBELT OFF/ON control. The observation log in the same mockup opens on
## "Passenger: Child (40 kg). Seatbelt: OFF", so MEDIUM is the opening state.
##
## These are the mockup's own numbers, not new ones. The 70 kg adult that the
## lab used before remains reachable by the body's own setter, but it is not a
## preset in the design, so the learner is offered the three the design names.
const PASSENGER_PRESETS := [
	{"id": "low", "short": "LOW", "name": "Baby", "mass_kg": 5.0},
	{"id": "medium", "short": "MED", "name": "Child", "mass_kg": 40.0},
	{"id": "high", "short": "HIGH", "name": "Teen", "mass_kg": 80.0},
]
const DEFAULT_PASSENGER_MASS_KG := 40.0

## 30 mph, the speed the mockup's velocity gauge shows before a sudden stop.
## mph is the mockup's unit; the laboratory's physics stays in m/s and this is
## the one conversion used to present it.
const MOCKUP_SPEED_M_S := 13.41

## The mockup only labels the inertia meter Low / Medium / High and prints
## "Medium" for the 40 kg child at a sudden stop. These cut points in newtons
## reproduce that label for the three presets at the lab's default braking
## (40 kg x 2.9 m/s^2 = 117 N -> Medium; 80 kg -> 233 N -> High; 5 kg -> 15 N
## -> Low). They are engineering bands, not source numbers, and are documented
## as such in the traceability matrix.
const INERTIA_LOW_MAX_N := 60.0
const INERTIA_MEDIUM_MAX_N := 200.0

## Velocity change from one PUSH press, m/s. Expressed as a velocity rather
## than an impulse so it means the same thing whatever the masses are.
const PUSH_DELTA_V := 6.0
## Speed at which the lab decides the bus is demonstrably rolling, m/s. Below
## this the First Law demonstration has not started.
const ARM_SPEED := 2.5
## Speed under which the bus counts as stopped, m/s.
const STOPPED_SPEED := 0.30
## Passenger slip that counts as a completed demonstration, m.
const SLIP_TARGET := 0.20
## Seconds the bus must sit still to finish a run that was not braked.
const SETTLE_TIME := 2.0

## ---------------------------------------------------------------- audio only
##
## These constants feed `SimAudio`; none of them is read by the solver.
##
## Top of the speed range the engine note tracks, m/s. The mockup's gauge tops
## out at 30 mph, which is also what SUDDEN STOP reaches.
const ENGINE_MAX_SPEED := MOCKUP_SPEED_M_S * 1.05
## Acceleration, m/s^2, that counts as the engine pulling at full load. The
## default brake is 4500 N on 1540 kg = 3.0 m/s^2, so this is a launch-scale
## figure rather than a coast.
const ENGINE_LOAD_REF := 4.0
## Metres of the bus nose that count as being at the stop barrier. The bus is
## 9 m long and its origin is at the centre, so contact is at BARRIER_M - 4.5 m;
## the margin absorbs the solver's one-tick penetration.
const BARRIER_CONTACT_M := 0.4

## Learner controls.
var _rolling_resistance: bool = true
var _brake_force_n: float = 4500.0
var _drive_force_n: float = 0.0
var _braking: bool = false
var _brake_btn: Button
## The mass the learner has chosen, kg. The brief's 1500 kg until they change it.
var _bus_mass_kg: float = DEFAULT_BUS_MASS_KG
## The mass control itself, kept so the verification harness can drive the REAL
## control - the same number the learner moves - instead of setting the mass
## behind the panel's back.
var _mass_slider: HSlider

## Learner's passenger choice (mockup image47.jpg), kg, and the seatbelt state.
var _passenger_mass_kg: float = DEFAULT_PASSENGER_MASS_KG
var _seatbelt_on: bool = false
## The controls, kept so the harness can press the same buttons the learner
## presses rather than writing the state directly.
var _seatbelt_toggle: Button
var _preset_buttons: Dictionary = {}
var _inertia_bar: ProgressBar
var _inertia_label: Label
var _obs_label: Label
## The last action recorded in the observation log, e.g. "SUDDEN STOP".
var _last_action: String = ""

## Live body references.
var _world: Node2D
var _bus: RigidBody2D
var _passenger: RigidBody2D

## Presentation only.
var _drawer: Control
## The shared follow camera. Owned and stepped here, drawn by the drawer.
var _cam

## Scenario bookkeeping.
var _armed: bool = false
var _stopped_for: float = 0.0
var _prev_bus_v: float = 0.0
## Where the bus started, m. Slip is measured against this.
var _bus_start_x: float = 0.0
## True once the bus has actually rolled in this run, so the stop thud fires on
## the moving-to-rest edge and not on every idle tick.
var _rolling_seen: bool = false
var _prev_pax_v: float = 0.0

## Audio bookkeeping. Presentation only: none of these three values is read by
## the solver, they just keep edge-triggered events from firing every tick.
##   _engine_started  one starter crank per run, not per resume
##   _rev_armed       true once a launch rev has fired, cleared when the pull ends
##   _impact_sounded  the barrier contact is one impact, not a burst
var _engine_started: bool = false
var _rev_armed: bool = false
var _impact_sounded: bool = false

## HUD chips.
var _hud_m: Label
var _hud_v: Label
var _hud_a: Label
var _hud_f: Label
## Rider's own speed and their gain on the bus. The lesson in two numbers.
var _hud_vp: Label
var _hud_dx: Label
## mph is the mockup's velocity-gauge unit; the physics stays in m/s.
var _hud_mph: Label
## Run clock and distance covered, both read from the body and the lab's own
## clock - never recomputed for display.
var _hud_t: Label
var _hud_dist: Label

func sim_title() -> String:
	return Localization.t("first_law_of_motion").to_upper()

func sim_objective() -> String:
	return Localization.t("objective_first")

func sim_formula() -> String:
	return "F = m · a\na = F / m\nf_floor ≤ μ · m · g"

func sim_subtitle() -> String:
	return Localization.t("inertia_in_motion")

# ------------------------------------------------- completion board content

func completion_summary() -> String:
	return Localization.t("completion_first_summary")

## Built from the brake the learner dialled in and the solver's system mass,
## plus the passenger's measured slide. At completion the bus is already at
## rest, so reading the instantaneous acceleration would report zero; the
## deceleration that produced the run is F_brake / (bus + rider).
func completion_result() -> String:
	if not (is_instance_valid(_bus) and is_instance_valid(_passenger)):
		return ""
	var slide: float = absf(rider_slip_m())
	if _braking and _brake_force_n > 0.0:
		var a_brake: float = _brake_force_n / maxf(system_mass_kg(), 1.0)
		return Localization.t("completion_first_result") % [a_brake, slide]
	return Localization.t("completion_first_result_roll") % [slide]

func completion_concept() -> String:
	return Localization.t("completion_first_concept")

func completion_takeaway() -> String:
	return Localization.t("completion_first_takeaway")

# ------------------------------------------------------------------ setup

func _setup() -> void:
	# Layer order is explicit and load-bearing:
	#   1. lab_world  - the road backdrop, then the two rigid bodies. The road
	#      is an explicit first child of the world, so it always paints under
	#      the bodies no matter who was added first.
	#   2. the drawer - scenery ABOVE the road line, plus the passenger
	#      character. Added last so the figure is never behind the bus's own
	#      welded artwork.
	# The bus needs no entry here: its picture is welded to its rigid body.
	# The shared follow camera. Seated exactly on the bus before the stage
	# first paints; it is re-seated on every reset.
	_cam = preload("res://scripts/simulation/follow_camera.gd").new()
	_cam.reset(BUS_START_M, _stage.size.x if is_instance_valid(_stage) else 0.0,
		LabUnits.PX_PER_M, CAMERA_SPAN_M)

	_world = preload("res://scripts/simulation/lab_world.gd").new()
	_stage.add_child(_world)
	_world.call("build_ground", SPAN_M)
	_world.call("build_barrier", BARRIER_M)

	# Two real bodies, side by side in the same world. The bus owns its own
	# colliders and artwork; the passenger owns its own collider.
	_bus = preload("res://scripts/simulation/lab_bus.gd").new()
	# The controls panel is built BEFORE this, so the learner may already have
	# chosen a mass; the body is created afterwards and has to be given the
	# learner's mass, not its own default. The bus's setter clamps the value.
	_bus.set("bus_mass_kg", _bus_mass_kg)
	_world.add_child(_bus)
	_passenger = preload("res://scripts/simulation/lab_passenger.gd").new()
	# The learner may already have chosen a preset in the controls panel, which
	# is built before this. Apply both choices to the real body.
	_passenger.set("person_mass_kg", _passenger_mass_kg)
	_passenger.set("seatbelt_on", _seatbelt_on)
	_world.add_child(_passenger)

	_drawer = preload("res://scripts/simulation/inertia_drawer.gd").new()
	_drawer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drawer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drawer.set("px_per_m", LabUnits.PX_PER_M)
	_stage.add_child(_drawer)

	_hud_m = add_hud_chip("m:")
	_hud_v = add_hud_chip("v:")
	_hud_a = add_hud_chip("a:")
	_hud_f = add_hud_chip("F:")
	_hud_vp = add_hud_chip("v rider:")
	_hud_dx = add_hud_chip("dx:")
	_hud_mph = add_hud_chip("v mph:")
	_hud_t = add_hud_chip("t:")
	_hud_dist = add_hud_chip("dist:")

	if _phys_debug != null:
		_phys_debug.set("bodies", [_bus, _passenger] as Array[Node2D])
		_phys_debug.set("u_to_px", LabUnits.u_to_px(1.0))

	# Lay the road out and seat both bodies immediately, so the lab is correct
	# before START is ever pressed. Deferred one frame because the stage has no
	# size until the container has laid it out.
	_place_bodies.call_deferred()

# ------------------------------------------------------------------ controls

func _build_controls_panel(host: Control) -> void:
	if _compact_view:
		var content := VBoxContainer.new()
		content.add_theme_constant_override("separation", int(3 * _k))
		_build_controls_body(content)
		_wrap_compact_tabs_many(host, content, [Localization.t("experiment_setup"),
			Localization.t("passenger_setup"), Localization.t("experiment_actions")],
			[3, 6])
	else:
		_build_controls_body(host)

func _build_controls_body(host: Control) -> void:
	# The shared fixed plate already carries the EXPERIMENT CONTROLS title and
	# pictogram, so the body begins directly with the first control.
	if not _compact_view:
		control_group(host, Localization.t("experiment_setup"))

	# Rolling resistance switch. This is a real opposing force proportional to
	# the normal load, applied by the solver - not a per-frame speed decrement.
	var frow := HBoxContainer.new()
	frow.add_theme_constant_override("separation", int(6 * _k))
	host.add_child(frow)
	frow.add_child(UIKit.label(Localization.t("friction"), maxi(8, int(9 * _k)),
		AdventureHud.NAVY, &"black"))
	var tog := UIKit.toggle_switch(true)
	_rolling_resistance = true
	tog.toggled.connect(func(visual_on: bool) -> void:
		_rolling_resistance = visual_on
		_refresh_formula())
	frow.add_child(tog)
	var belt_spacer := Control.new()
	belt_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	belt_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frow.add_child(belt_spacer)
	frow.add_child(UIKit.label(Localization.t("seatbelt"), maxi(8, int(9 * _k)),
		AdventureHud.NAVY, &"black"))
	_seatbelt_toggle = UIKit.toggle_switch(_seatbelt_on)
	_seatbelt_toggle.toggled.connect(_on_seatbelt_toggled)
	frow.add_child(_seatbelt_toggle)

	add_slider(host, Localization.t("drive_force"), 0.0, 6000.0, _drive_force_n,
		100.0, " N", func(v: float) -> void:
			_drive_force_n = v
			_refresh_formula())
	add_slider(host, Localization.t("braking_force"), 0.0, 9000.0, _brake_force_n,
		250.0, " N", func(v: float) -> void:
			_brake_force_n = v
			_refresh_formula())
	# The mass. It is pushed onto the BODY, not just onto the read-out, so the
	# solver is running on the mass the learner chose: the braking force is
	# then divided by that mass and the bus really does accelerate differently.
	# The bus's own setter clamps the value, so nothing a slider can produce
	# can reach a zero or negative mass.
	var mass_holder := add_slider(host, Localization.t("bus_mass"),
		BUS_MASS_MIN_KG, BUS_MASS_MAX_KG, _bus_mass_kg, BUS_MASS_STEP_KG,
		" kg", func(v: float) -> void:
			_bus_mass_kg = v
			if is_instance_valid(_bus):
				_bus.set("bus_mass_kg", v)
			_refresh_formula())
	for child in mass_holder.get_children():
		if child is HSlider:
			_mass_slider = child
			break
	add_slider(host, Localization.t("floor_grip"), 0.05, 1.0,
		DEFAULT_FLOOR_MU, 0.05, " μ", func(v: float) -> void:
			# The passenger body does not exist yet: the controls panel is built
			# before `_setup()`. So the slider reads its initial value from the
			# constant and only touches the body once there is one. Reading
			# `_passenger` here used to abort the panel half-built, which is why
			# the transport row could go missing entirely.
			if is_instance_valid(_passenger):
				_passenger.set("floor_mu", v)
			_refresh_formula(), 2)

	# --- the PASSENGER SELECTOR (mockup image47.jpg) -----------------------
	# Three presets, exactly the three the design prints. A ButtonGroup makes
	# the choice exclusive, so one button is always the selected one.
	if not _compact_view:
		control_group(host, Localization.t("passenger_setup"))
	var preset_row := HBoxContainer.new()
	preset_row.add_theme_constant_override("separation", int(4 * _k))
	host.add_child(preset_row)
	var group := ButtonGroup.new()
	for preset in PASSENGER_PRESETS:
		var b := _preset_button(preset, group)
		preset_row.add_child(b)
		_preset_buttons[str(preset["id"])] = b

	# --- the mockup's VEHICLE ACTION button and INERTIA METER ------------------
	# These share one destructive-action row so the transport controls fit even
	# with Extra Large text enabled. Both remain fully visible and functional.
	if not _compact_view:
		control_group(host, Localization.t("experiment_actions"))
	var danger_row := HBoxContainer.new()
	danger_row.add_theme_constant_override("separation", int(6 * _k))
	danger_row.custom_minimum_size = Vector2(0, maxf(48.0, 48.0 * _k))
	host.add_child(danger_row)
	var sudden := RefUI.sim_button(Localization.t("sudden_stop"), "reset", _k)
	sudden.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sudden.custom_minimum_size.x = maxf(150.0, 180.0 * _k)
	sudden.pressed.connect(_sudden_stop)
	danger_row.add_child(sudden)
	var inertia_col := VBoxContainer.new()
	inertia_col.add_theme_constant_override("separation", int(2 * _k))
	inertia_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inertia_col.custom_minimum_size = Vector2(118.0, 0.0)
	danger_row.add_child(inertia_col)
	var inertia_title := UIKit.label(Localization.t("inertia_force").to_upper(),
		maxi(10, int(10 * _k)), AdventureHud.NAVY, &"black")
	inertia_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	inertia_col.add_child(inertia_title)
	var inertia_meter := HBoxContainer.new()
	inertia_meter.add_theme_constant_override("separation", int(3 * _k))
	inertia_col.add_child(inertia_meter)
	_inertia_bar = UIKit.progress_bar(ThemeFactory.COLORS["orange_500"],
		Color(0.85, 0.86, 0.90), maxf(12.0, 12.0 * _k))
	_inertia_bar.max_value = 300.0
	_inertia_bar.show_percentage = false
	_inertia_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inertia_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_inertia_bar.custom_minimum_size = Vector2(0, maxf(12.0, 12.0 * _k))
	inertia_meter.add_child(_inertia_bar)
	var inertia_value := UIKit.label("–", maxi(10, int(10 * _k)),
		AdventureHud.NAVY, &"black")
	inertia_value.custom_minimum_size.x = maxf(40.0, 46.0 * _k)
	inertia_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	inertia_value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_inertia_label = inertia_value
	inertia_meter.add_child(inertia_value)

	# PUSH is a discrete event, so it is an impulse (N.s), not a force. This is
	# the one place an instantaneous velocity change is the honest model.
	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", int(6 * _k))
	host.add_child(action_row)
	var left := RefUI.sim_button("< " + Localization.t("push"), "go", _k)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.pressed.connect(func() -> void: _push(-1.0))
	action_row.add_child(left)
	_brake_btn = RefUI.sim_button(Localization.t("brake"), "reset", _k)
	_brake_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_brake_btn.toggle_mode = true
	_brake_btn.text = Localization.t("brake_off")
	_brake_btn.toggled.connect(_on_brake_toggled)
	action_row.add_child(_brake_btn)
	var right := RefUI.sim_button(Localization.t("push") + " >", "go", _k)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.pressed.connect(func() -> void: _push(1.0))
	action_row.add_child(right)

	add_transport(host)

	# The design's other playgrounds for this law. The mockups in the approved
	# DOCX show them as variants of the same laboratory frame, so this opens the
	# playground for the learner's current law and session.
	var more := GameButtons.quiet(Localization.t("more_labs"), _k)
	more.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	more.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	more.pressed.connect(func() -> void:
		Router.goto("res://scenes/sim_playground/sim_playground.tscn?law=%s&session=%d"
			% ["first", GameState.current_session], "scale"))
	host.add_child(more)

## One passenger preset button. Compact on purpose: the controls panel is the
## narrow left column, so the design's "LOW MASS: 5 kg" labels become a two-line
## LOW / 5 kg button whose tooltip carries the full label and the mockup's role
## name (Baby, Child, Teen).
func _preset_button(preset: Dictionary, group: ButtonGroup) -> Button:
	var b := Button.new()
	b.text = "%s\n%d kg" % [preset["short"], int(preset["mass_kg"])]
	b.tooltip_text = "%s MASS: %s (%d kg)" % [
		preset["short"], preset["name"], int(preset["mass_kg"])]
	b.toggle_mode = true
	b.button_group = group
	b.button_pressed = is_equal_approx(float(preset["mass_kg"]), _passenger_mass_kg)
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The layout audit's 44 px touch minimum applies to these too. Their width
	# comes from the row; the height is the target.
	b.custom_minimum_size = Vector2(0, maxf(44.0, 46.0 * _k))
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "button", maxi(11, int(12 * _k)))
	for st in ["font_color", "font_hover_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["text_dark"])
	for st in ["font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["white"])
	var normal := _preset_style(ThemeFactory.COLORS["white"])
	var pressed := _preset_style(ThemeFactory.COLORS["blue_500"])
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", normal)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", pressed)
	b.pressed.connect(func() -> void: _select_passenger(float(preset["mass_kg"])))
	return b

func _preset_style(bg: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(5)
	sb.content_margin_left = 2
	sb.content_margin_right = 2
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = ThemeFactory.COLORS["blue_600"]
	return sb

## Applies one of the mockup's presets to the real body.
func _select_passenger(mass_kg: float) -> void:
	AudioManager.sfx("select")
	_passenger_mass_kg = mass_kg
	if is_instance_valid(_passenger):
		_passenger.set("person_mass_kg", mass_kg)
	_refresh_formula()
	_update_hud()

## The mockup's seatbelt switch. OFF leaves the floor to supply the only
## horizontal force on the occupant (the Coulomb cone); ON hands that job to
## the belt, whose much larger limit lets the occupant decelerate with the bus.
func _on_seatbelt_toggled(on: bool) -> void:
	AudioManager.sfx("toggle")
	_seatbelt_on = on
	if is_instance_valid(_passenger):
		_passenger.set("seatbelt_on", on)
		if not on:
			_passenger.call("release_seatbelt")
	_refresh_formula()
	_update_hud()

## The mockup's SUDDEN STOP action: bring the bus to the gauge's 30 mph if it is
## not there yet, then hold the brake. The occupant is given the same delta-v as
## the bus during the launch (the seat pushes the whole body during acceleration,
## and the lesson is about the stop), so the observation is caused by the brake
## and by the occupant's own inertia, not by a scripted throw.
func _sudden_stop() -> void:
	AudioManager.sfx("sim_action")
	if state == LabState.IDLE:
		start_lab()
	elif state != LabState.RUNNING:
		return
	if not (is_instance_valid(_bus) and is_instance_valid(_passenger)):
		return
	var v: float = float(_bus.call("speed_m_s"))
	if v < MOCKUP_SPEED_M_S - 0.5:
		var dv: float = MOCKUP_SPEED_M_S - v
		_bus.call("push_delta_v", dv)
		_passenger.call("push_delta_v", dv)
		# The launch is an impulse, not a force step. Re-anchor the measured
		# acceleration so the meter reports the BRAKE that follows rather than a
		# one-tick artefact of the instantaneous speed change.
		_prev_bus_v = float(_bus.call("speed_m_s"))
		# The impulse is re-anchored for the meter, so the measured acceleration
		# no longer carries the launch and the normal rev edge cannot see it.
		# Sonify the launch here instead, at the intensity the gain implies.
		if not _engine_started:
			_engine_started = true
			_sim_audio.engine_start()
		_sim_audio.engine_rev(1.0)
	_last_action = "SUDDEN STOP"
	_braking = true
	# The brake is the event, not the button. A stop that happens at rest is
	# only the UI click above; a stop from speed gets the mechanical sound.
	if v > 0.4:
		_sim_audio.brake(clampf(v / MOCKUP_SPEED_M_S, 0.25, 1.0))
	if is_instance_valid(_brake_btn):
		_brake_btn.set_pressed_no_signal(true)
		_brake_btn.text = Localization.t("brake_on")
	_refresh_formula()
	_update_hud()

## The force that has to be supplied to change the occupant's motion with the
## vehicle, N: m_passenger * |a_vehicle|. This is the quantity the mockup's
## INERTIA METER is showing a banded version of.
func inertia_force_n() -> float:
	if not (is_instance_valid(_bus) and is_instance_valid(_passenger)):
		return 0.0
	var a: float = absf(float(_bus.get("measured_accel_m_s2")))
	return float(_passenger.get("person_mass_kg")) * a

## Low / Medium / High, the mockup's three meter labels. The cut points are the
## documented engineering bands in the constants block.
func inertia_band(force_n: float) -> String:
	if force_n < INERTIA_LOW_MAX_N:
		return "LOW"
	if force_n < INERTIA_MEDIUM_MAX_N:
		return "MEDIUM"
	return "HIGH"

func _passenger_name() -> String:
	for preset in PASSENGER_PRESETS:
		if is_equal_approx(float(preset["mass_kg"]), _passenger_mass_kg):
			return str(preset["name"])
	return "Passenger"

## The mockup's observation log: passenger, seatbelt, action, result, band.
func _update_observation() -> void:
	if not is_instance_valid(_obs_label):
		return
	if _last_action.is_empty():
		var hint: String = Localization.t("observation_log_hint")
		if _obs_label.text != hint:
			_obs_label.text = hint
		return
	var f: float = inertia_force_n()
	var result: String = "Passenger flew forward" if rider_slip_m() > SLIP_TARGET \
		else "Passenger stayed in the seat"
	# Same-string guard: this runs every physics tick via `_update_hud`, and
	# assigning `.text` reshapes the wrapped label even when unchanged.
	var txt: String = "Passenger: %s (%d kg).  Seatbelt: %s.\nAction: %s.\nResult: %s.\nInertia force: %s (%d N)." % [
		_passenger_name(), int(_passenger_mass_kg),
		"ON" if _seatbelt_on else "OFF", _last_action, result,
		inertia_band(f), int(round(f))]
	if _obs_label.text != txt:
		_obs_label.text = txt

## Re-paints the meter. Called from `_update_hud`, so the bar is always the
## solver's latest acceleration times the chosen passenger mass.
func _update_inertia_meter() -> void:
	var f: float = inertia_force_n()
	if is_instance_valid(_inertia_bar):
		_inertia_bar.value = clampf(f, 0.0, _inertia_bar.max_value)
	if is_instance_valid(_inertia_label):
		var il: String = "%s · %d N" % [inertia_band(f), int(round(f))]
		if _inertia_label.text != il:
			_inertia_label.text = il
	_update_observation()

func _build_challenges(host: Control) -> void:
	host.add_child(_mini_section_header(Localization.t("inquiry_challenges"),
		"bulb", _law_accent()))
	add_challenge(host, 1, Localization.t("sim1_challenge_1"))
	add_challenge(host, 2, Localization.t("sim1_challenge_2"))
	add_challenge(host, 3, Localization.t("sim1_challenge_3"))

	# The mockup's OBSERVATION LOG, at the bottom of the right column exactly
	# where the design puts it. It records the last action and the measured
	# result, never a canned sentence: both values are read from the bodies.
	var rule := HSeparator.new()
	host.add_child(rule)
	host.add_child(_mini_section_header(Localization.t("observation_log"),
		"note", _law_accent()))
	_obs_label = UIKit.label(Localization.t("observation_log_hint"),
		int(9 * _k), AdventureHud.NAVY, &"regular")
	_obs_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	# At 960x540 the learning strip is ~175 px wide, and a wrapped Label there
	# reports a one-line minimum height: the log collapsed and most of the
	# paragraph was clipped. `fit_content` made it zero-height instead. A
	# reserved block tall enough for the five-line log at the narrowest strip is
	# the reliable fix; at 1280 the text uses two of those lines.
	_obs_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_obs_label.custom_minimum_size = Vector2(0, int(56 * maxf(_k, 0.9)))
	host.add_child(_obs_label)

# ------------------------------------------------------------------ transport

func _on_brake_toggled(on: bool) -> void:
	AudioManager.sfx("select")
	_braking = on
	if is_instance_valid(_brake_btn):
		_brake_btn.text = Localization.t("brake_on" if on else "brake_off")
	if on:
		_last_action = "BRAKE"
		var v: float = absf(float(_bus.call("speed_m_s"))) if is_instance_valid(_bus) else 0.0
		if v > 0.4:
			_sim_audio.brake(clampf(v / MOCKUP_SPEED_M_S, 0.25, 1.0))
	_refresh_formula()

## PUSH: an impulse, and the entry point into RUNNING.
##
## ## Both bodies get the same velocity change, and that matters
##
## A shove to a bus goes through the floor to everyone standing on it, so the
## passenger is given the same delta-v as the bus. The Coulomb coupling is
## deliberately NOT used to transmit it: an impulse is far too brief for a
## friction cone to bind, and modelling it as one would leave the passenger
## stranded at the back of a moving bus before the lesson even started.
##
## Applying it only to the bus was a real bug - the passenger began the run at
## rest while the bus was doing 6 m/s, so they were dragged forward from behind
## and the "inertia" they showed was the tail of the catch-up rather than the
## consequence of braking.
##
## The bug this replaced: the old handler set the legacy bool but never set the
## RUNNING state, and `_physics_process` gates on the state - so pressing PUSH
## moved nothing at all and the learner got no feedback.
func _push(dir: float) -> void:
	AudioManager.sfx("sim_action")
	if state == LabState.IDLE:
		start_lab()
	elif state != LabState.RUNNING:
		return
	if not (is_instance_valid(_bus) and is_instance_valid(_passenger)):
		return
	var dv: float = dir * PUSH_DELTA_V
	_bus.call("push_delta_v", dv)
	_passenger.call("push_delta_v", dv)
	_last_action = "PUSH"
	_sim_audio.push(0.55)

func _on_play() -> void:
	super._on_play()

## =========================================================================
## The physics step
## =========================================================================

## One fixed step. Hands forces to the solver and reads nothing else.
##
## Order matters and is deliberate:
##   1. read the velocity the solver produced on the previous step, so the
##      measured acceleration is a real measurement
##   2. give the passenger the force the floor can transmit - bounded by
##      Coulomb friction, which is the entire inertia lesson
##   3. hand the bus its drive / brake / rolling-resistance budget, plus the
##      equal-and-opposite reaction to (2)
func _simulate(delta: float) -> void:
	if not (is_instance_valid(_bus) and is_instance_valid(_passenger)):
		return
	if delta <= 0.0:
		return

	# --- 1. measure what actually happened last step ---------------------
	var v_now: float = float(_bus.call("speed_m_s"))
	# The velocity BEFORE this tick is what a collision has to be measured
	# against, so it is kept rather than overwritten in place.
	var v_before: float = _prev_bus_v
	_bus.set("measured_accel_m_s2", (v_now - v_before) / delta)
	_prev_bus_v = v_now

	# Sound follows the body's real state, read before this tick's forces. The
	# loops go silent by themselves at rest, so pausing or finishing needs no
	# special case here.
	_update_engine_audio(v_now, v_before)
	_sim_audio.update_rolling("bus", absf(v_now), ENGINE_MAX_SPEED)
	if is_instance_valid(_passenger):
		var pax_v: float = float(_passenger.call("speed_m_s"))
		var relative: float = absf(pax_v - v_now)
		if relative > 0.12:
			_sim_audio.update_sliding("rider", relative, MOCKUP_SPEED_M_S)
		else:
			_sim_audio.stop_loop("rider")

	# --- 2. the floor's grip or the belt's restraint on the passenger -----
	# `floor_speed` is the velocity of the surface under the feet. Inside the
	# friction cone this drags the passenger along with the bus; outside it the
	# cone caps the force and the passenger keeps their own velocity.
	#
	# With the seatbelt on, the belt is the member carrying that load. It has a
	# far larger limit, so the occupant decelerates with the bus. The reaction
	# is still applied to the bus either way, so the system's momentum balance
	# is unchanged - only the member and its limit change.
	var reaction: float = 0.0
	if _seatbelt_on:
		_passenger.call("apply_seatbelt", v_now, delta)
		reaction = float(_passenger.get("belt_force_n"))
	else:
		_passenger.call("apply_floor_friction", v_now, delta)
		reaction = float(_passenger.get("floor_force_n"))

	# --- 3. the bus's own force budget ------------------------------------
	var brake_mag: float = _brake_force_n if _braking else 0.0
	var resist_mag: float = 0.0
	if _rolling_resistance:
		resist_mag = LabUnits.rolling_resistance(float(_bus.call("crr")),
			float(_bus.call("total_mass_kg")))
	_bus.call("apply_horizontal_forces", _drive_force_n, brake_mag,
		resist_mag, -reaction, delta)

	_update_camera(delta)
	_check_scenario(delta)
	_push_to_drawer()
	_refresh_formula()

## Drives every sound that is not a plain rolling loop.
##
## Everything here is edge-triggered from values the solver already produced, so
## a stationary bus with the brake held is silent apart from the idle, and a
## launch makes one rev rather than sixty per second.
func _update_engine_audio(v_now: float, v_before: float) -> void:
	var accel: float = float(_bus.get("measured_accel_m_s2"))
	var load: float = clampf(absf(accel) / ENGINE_LOAD_REF, 0.0, 1.0)
	# One crank per run. A resume from PAUSE keeps `_engine_started` set, so it
	# does not crank again; RESET clears it, so the next run does.
	if not _engine_started:
		_engine_started = true
		_sim_audio.engine_start()
	_sim_audio.update_engine("engine", v_now, ENGINE_MAX_SPEED, load)

	# A launch is the engine taking load. The rev fires once as the pull starts
	# and re-arms only when the pull ends, so a long acceleration is one note
	# rather than a stutter.
	if accel > 1.4:
		if not _rev_armed:
			_rev_armed = true
			_sim_audio.engine_rev(clampf(0.45 + accel / 12.0, 0.45, 1.0))
	else:
		_rev_armed = false

	# Tyres only complain while the brake is actually on and the bus is still
	# moving. The rider's slip loop is a separate voice; together with the engine
	# and the roll they fit exactly inside `SimAudio.MAX_LOOPS`.
	if _braking and absf(v_now) > 0.9:
		_sim_audio.update_sliding("tyres", absf(v_now), MOCKUP_SPEED_M_S)
	else:
		_sim_audio.stop_loop("tyres")

	_check_barrier_impact(v_now, v_before)

## The barrier is a physical collider, so the solver already stops the bus. This
## only turns that stop into a sound: the nose has reached the wall and the body
## lost speed in the same tick. Proximity has to be part of the test because a
## 9000 N brake on a 305 kg system decelerates harder than the wall does.
func _check_barrier_impact(v_now: float, v_before: float) -> void:
	var nose_m: float = absf(float(_bus.call("x_m"))) \
		+ float(_bus.call("length_m")) * 0.5
	var at_wall: bool = nose_m >= BARRIER_M - BARRIER_CONTACT_M
	var lost: float = absf(v_before) - absf(v_now)
	if at_wall and lost > 0.6 and absf(v_before) > 1.0:
		if not _impact_sounded:
			_impact_sounded = true
			_sim_audio.impact(clampf(absf(v_before) / MOCKUP_SPEED_M_S, 0.35, 1.0))
	elif not at_wall:
		_impact_sounded = false

## Steps the shared follow camera against the bus's own measured state.
## Physics is never touched here: this reads the body after the step and moves
## the view, exactly like the drawer.
func _update_camera(delta: float) -> void:
	if _cam == null or not is_instance_valid(_bus):
		return
	var stage_w: float = _stage.size.x if is_instance_valid(_stage) else 0.0
	_cam.update(delta, float(_bus.call("x_m")), float(_bus.call("speed_m_s")),
		stage_w, LabUnits.PX_PER_M, CAMERA_SPAN_M)

## The experiment, evaluated from the bodies.
##
## Completion is a physical observation, not a timer: the bus must have been
## demonstrably rolling, and must then either come to rest under braking having
## pushed the passenger forward, or simply settle. `_reach_complete()` is
## edge-triggered, so however many steps still satisfy this, the reward fires
## exactly once.
func _check_scenario(delta: float) -> void:
	if state != LabState.RUNNING:
		return
	var speed: float = absf(float(_bus.call("speed_m_s")))
	var slip: float = absf(rider_slip_m())

	if not _armed and speed >= ARM_SPEED:
		_armed = true
		_stopped_for = 0.0

	if not _armed:
		return

	if speed <= STOPPED_SPEED:
		_stopped_for += delta
		if _rolling_seen:
			_sim_audio.stop_sound(clampf(absf(_prev_bus_v) / MOCKUP_SPEED_M_S, 0.2, 1.0))
			_rolling_seen = false
	else:
		_stopped_for = 0.0
		if speed > 1.0:
			_rolling_seen = true

	var braked_to_a_stop: bool = _braking and speed <= STOPPED_SPEED and slip >= SLIP_TARGET
	if braked_to_a_stop or _stopped_for >= SETTLE_TIME:
		_reach_complete()

# ------------------------------------------------------------------ read-out

## Mass of everything the brakes have to decelerate, kg: the bus plus the
## passenger riding on it.
##
## The brief's headline number is "1500 kg, 4500 N, so a = 3 m/s^2", and that is
## right for the bus ALONE. But the brakes act on the bus while the passenger's
## 70 kg is being carried along by the floor, so the system that actually
## decelerates is 1570 kg and reaches 4500/1570 = 2.87 m/s^2. Reporting 1500 kg
## beside the measured acceleration would make the HUD contradict F = ma on the
## screen that exists to teach it.
##
## So the MASS chip reports the braking system, and the formula readout breaks
## it down into bus + rider so the 1500 kg is still visible and traceable.
func system_mass_kg() -> float:
	var m: float = float(_bus.call("total_mass_kg")) if is_instance_valid(_bus) else 0.0
	if is_instance_valid(_passenger):
		m += float(_passenger.get("person_mass_kg"))
	return m

## Bus mass on its own, kg.
func bus_mass_kg() -> float:
	return float(_bus.call("total_mass_kg")) if is_instance_valid(_bus) else 0.0

## Live values, every one of them read out of the solver. Nothing here is
## recomputed for display: `m` is the mass of the bodies being braked, `v` is
## their velocity, `a` is the difference between two consecutive velocities,
## and `F` is the external force this script handed the solver last step.
func _update_hud() -> void:
	if not is_instance_valid(_bus):
		return
	var v: float = float(_bus.call("speed_m_s"))
	var a: float = float(_bus.get("measured_accel_m_s2"))
	var f: float = float(_bus.get("net_n"))
	set_hud(_hud_m, "m: %.0f kg" % system_mass_kg())
	set_hud(_hud_v, "v: %.1f m/s" % v)
	set_hud(_hud_a, "a: %.2f m/s²" % a)
	set_hud(_hud_f, "F: %.0f N" % f)
	# The two numbers that make the lesson visible rather than asserted: the
	# rider's OWN speed, and how far they have gained on the bus. Both are read
	# from the bodies - `travelled_m()` is the passenger's integrated travel and
	# `_bus_start_x` anchors the bus's - so neither can drift from the physics.
	# While they match, the two velocities are equal and the gap is zero; that is
	# the point.
	if is_instance_valid(_passenger):
		set_hud(_hud_vp, "v rider: %.2f m/s" % float(_passenger.call("speed_m_s")))
		set_hud(_hud_dx, "Δx: %+.2f m" % rider_slip_m())
	set_hud(_hud_mph, "v mph: %.0f" % (v * 2.236936))
	set_hud(_hud_t, "t: %.1f s" % _time)
	set_hud(_hud_dist, "dist: %.1f m" % maxf(0.0, float(_bus.call("x_m")) - _bus_start_x))
	# Same-string guard like `set_hud`: assigning `.text` reshapes the label
	# even when the string is unchanged, and this runs every physics tick.
	if is_instance_valid(_analysis_value):
		var av: String = "a = %+.2f m/s²" % a
		if _analysis_value.text != av:
			_analysis_value.text = av
	if is_instance_valid(_analysis_detail):
		var ad: String = "F %+.0f N  ÷  m %.0f kg\nrider slip %+.2f m" \
			% [f, system_mass_kg(), rider_slip_m()]
		if _analysis_detail.text != ad:
			_analysis_detail.text = ad
	_update_inertia_meter()

## Presentation-interpolation snapshots: the last two PHYSICS poses, in the
## same units `_push_to_drawer` hands the drawer. `_process` lerps the drawer
## between them so motion stays smooth when the render rate drops below the
## 60 Hz physics tick (the realme C15 renders this lab under 60 fps): without
## interpolation some tick poses display twice and others never, which is
## exactly the "choppy bus" judder. Purely presentational - the bodies, the
## forces and every readout keep the raw tick values.
var _ix_prev_bus_x: float = 0.0
var _ix_prev_passenger_x: float = 0.0
var _ix_prev_cam_x: float = 0.0
var _ix_prev_zoom: float = 1.0
var _ix_prev_wheel_roll: float = 0.0
var _ix_prev_speed: float = 0.0
var _ix_bus_x: float = 0.0
var _ix_passenger_x: float = 0.0
var _ix_cam_x: float = 0.0
var _ix_zoom: float = 1.0
var _ix_wheel_roll: float = 0.0
var _ix_speed: float = 0.0
var _ix_t: float = 0.0
var _ix_valid: bool = false


func _process(delta: float) -> void:
	super._process(delta)
	_ix_t += delta
	if state != LabState.RUNNING or not _ix_valid:
		return
	if not is_instance_valid(_drawer):
		return
	var f: float = clampf(_ix_t * float(Engine.physics_ticks_per_second), 0.0, 1.0)
	if f <= 0.0:
		return
	_drawer.set("cam_x_m", lerpf(_ix_prev_cam_x, _ix_cam_x, f))
	_drawer.set("zoom", lerpf(_ix_prev_zoom, _ix_zoom, f))
	_drawer.set("bus_x_m", lerpf(_ix_prev_bus_x, _ix_bus_x, f))
	_drawer.set("bus_wheel_roll", lerpf(_ix_prev_wheel_roll, _ix_wheel_roll, f))
	_drawer.set("bus_speed_m_s", lerpf(_ix_prev_speed, _ix_speed, f))
	_drawer.set("passenger_x_m", lerpf(_ix_prev_passenger_x, _ix_passenger_x, f))
	_drawer.call("refresh_layout")
	_drawer.call("request_redraw")


## Physics -> presentation. The one and only metres-to-pixels conversion in
## this lab, and it is pure: it reads the bodies' accessors and hands the drawer
## pixels. Nothing here decides anything the drawer then has to agree with.
func _push_to_drawer() -> void:
	if not is_instance_valid(_drawer) or not is_instance_valid(_bus) \
			or not is_instance_valid(_passenger) or not is_instance_valid(_world):
		return
	var k: float = LabUnits.PX_PER_M
	_drawer.set("px_per_m", k)
	var cam_x_new: float = _cam.cam_x_m if _cam != null else 0.0
	var zoom_new: float = _cam.zoom if _cam != null else 1.0
	_drawer.set("cam_x_m", cam_x_new)
	_drawer.set("zoom", zoom_new)
	_drawer.set("start_m", BUS_START_M)
	_drawer.set("stop_m", BARRIER_M)

	# Road surface, converted once by the world. The road itself is drawn by the
	# drawer in pixel space; only the collider lives in the metre world.
	_drawer.set("road_y_px", float(_world.call("road_y_px")))
	if _phys_debug != null and _phys_debug.visible:
		# The overlay works in this overlay's pixels, and the world's road line is
		# in the stage's. They differ by the stage slot's position, so it is
		# converted rather than copied.
		_phys_debug.set("ground_y_px", float(_world.call("road_y_px")))
		_phys_debug.set("caption", "bus %.2f m/s   a %.2f m/s2   F %.0f N   slip %+.2f m"
			% [float(_bus.call("speed_m_s")),
				float(_bus.get("measured_accel_m_s2")),
				float(_bus.get("net_n")), rider_slip_m()])

	var bus_x_new: float = float(_bus.call("x_m"))
	var wheel_new: float = float(_bus.call("wheel_roll"))
	var speed_new: float = float(_bus.call("speed_m_s"))
	var passenger_x_new: float = LabUnits.u_to_m(_passenger.position.x)
	# Snapshot for presentation interpolation (see the `_ix_*` vars). A jump
	# (reset/teleport) snaps instead of lerping across the stage.
	if _ix_valid and absf(bus_x_new - _ix_bus_x) < 2.0:
		_ix_prev_bus_x = _ix_bus_x
		_ix_prev_passenger_x = _ix_passenger_x
		_ix_prev_cam_x = _ix_cam_x
		_ix_prev_zoom = _ix_zoom
		_ix_prev_wheel_roll = _ix_wheel_roll
		_ix_prev_speed = _ix_speed
	else:
		_ix_prev_bus_x = bus_x_new
		_ix_prev_passenger_x = passenger_x_new
		_ix_prev_cam_x = cam_x_new
		_ix_prev_zoom = zoom_new
		_ix_prev_wheel_roll = wheel_new
		_ix_prev_speed = speed_new
	_ix_bus_x = bus_x_new
	_ix_passenger_x = passenger_x_new
	_ix_cam_x = cam_x_new
	_ix_zoom = zoom_new
	_ix_wheel_roll = wheel_new
	_ix_speed = speed_new
	_ix_t = 0.0
	_ix_valid = true
	_drawer.set("bus_x_m", bus_x_new)
	_drawer.set("bus_length_m", float(_bus.call("length_m")))
	_drawer.set("bus_height_m", float(_bus.call("total_height_m")))
	_drawer.set("bus_floor_to_ground_m", float(_bus.call("floor_to_ground_m")))
	_drawer.set("bus_wheel_roll", wheel_new)
	_drawer.set("bus_suspension_m", float(_bus.call("suspension_offset_m")))
	_drawer.set("bus_braking", bool(_bus.call("brake_lights_on")))
	_drawer.set("bus_speed_m_s", speed_new)
	# Literal body read (source contract): presentation interpolation in
	# `_process` lerps between snapshots taken from this same value; while
	# paused/idle this direct set is what the drawer shows.
	_drawer.set("passenger_x_m", LabUnits.u_to_m(_passenger.position.x))
	_drawer.set("passenger_accel_m_s2", float(_passenger.get("measured_accel_m_s2")))
	# Seats the bus and the rider from the values just pushed in, BEFORE the
	# stage repaints. This is a layout step and must not live in `_draw()`: see
	# `inertia_drawer.refresh_layout`.
	_drawer.call("refresh_layout")
	# Repaint only when the stage actually changed (see the drawer's
	# `request_redraw`): a stopped bus otherwise re-tessellates the whole
	# dynamic background every physics tick.
	_drawer.call("request_redraw")

## Formula readout: the numbers that decide whether the passenger slips, and
## the mass the brakes actually have to stop.
## Last signature of the printed numbers, so the label is rebuilt only when
## one of them changes - `_update_hud` calls this every physics tick.
var _formula_sig: PackedFloat64Array = PackedFloat64Array()

func _refresh_formula() -> void:
	if _formula_label == null or not is_instance_valid(_passenger):
		return
	var m_bus: float = bus_mass_kg()
	var m_sys: float = system_mass_kg()
	var mu: float = float(_passenger.get("floor_mu"))
	var a_expected: float = LabUnits.accel(-_brake_force_n, m_sys)
	var a_max: float = mu * LabUnits.GRAVITY_M_S2
	var verdict: String = "SLIP" if a_expected < -a_max else "HOLDS"
	var slip: float = rider_slip_m()
	# Rebuilt only when a printed number changes. The slip is rounded to the
	# two decimals the label shows, so a sub-pixel change does not repaint.
	var sig := PackedFloat64Array([m_bus, m_sys, _brake_force_n, mu,
		float(_seatbelt_on), snappedf(slip, 0.01)])
	if sig == _formula_sig:
		return
	_formula_sig = sig
	# Short lines on purpose. The readout sits in a narrow corner panel with
	# autowrap, and at ~28 characters it broke "4500 N" and "2.45 m/s" across
	# two lines each, which made the one display that has to be legible at a
	# glance the least legible thing on screen.
	var lines: Array[String] = [
		"m = %d + %d = %d kg" % [int(m_bus), int(m_sys - m_bus), int(m_sys)],
		"F = %d N" % int(_brake_force_n),
		"a = %.2f m/s²" % a_expected,
		"μ·g = %.2f  %s" % [a_max, verdict],
		"belt %s" % ("ON" if _seatbelt_on else "OFF"),
		"slip %+.2f m" % slip,
	]
	_formula_label.text = "\n".join(lines)

## How far the rider has slid ALONG THE BUS FLOOR, m. Signed: positive is
## forward, toward the front bulkhead.
##
## Slip is the rider's displacement MINUS the bus's, both measured from where
## they started. Measuring either against a fixed world position gets it wrong:
## an earlier version compared the rider's travel against the bus's absolute x,
## which reported a constant -7.7 m "slip" for a rider standing perfectly still
## on a moving bus, and an earlier one compared the rider against a fixed world
## anchor, which counted the bus's own 6 m/s as a metre of slip every six ticks.
##
## The correction is made here, in the lab, rather than inside the body, because
## the body must never hold a reference to the bus.
func rider_slip_m() -> float:
	if not (is_instance_valid(_bus) and is_instance_valid(_passenger)):
		return 0.0
	var bus_travel: float = float(_bus.call("x_m")) - _bus_start_x
	return float(_passenger.call("travelled_m")) - bus_travel

## True while the rider is measurably ahead of their standing place.
func rider_is_sliding() -> bool:
	return rider_slip_m() > SLIP_TARGET

# ------------------------------------------------------------------ reset

## Puts both bodies back on the road at rest, and re-arms the experiment.
##
## Both bodies are teleported and their velocities cleared, so RESET leaves no
## stale state anywhere: not on the bus, not on the passenger, and not in the
## measured-acceleration history that feeds the HUD.
func _place_bodies() -> void:
	if not (is_instance_valid(_world) and is_instance_valid(_bus)
			and is_instance_valid(_passenger) and is_instance_valid(_stage)):
		return
	# Put the road surface seventy per cent down the stage: enough sky for the
	# world, and a shallow asphalt band that reads as a road rather than a void. The world is at scale 1.0, so this only positions it.
	_world.call("place_road_at_px", _stage.size.y * 0.70)
	var road: float = float(_world.call("road_surface_m"))

	_bus.call("seat_at", BUS_START_M, road)
	_bus_start_x = BUS_START_M
	# The camera goes back to the start line with the bus - never a fly-in
	# from wherever the last run ended.
	if _cam != null:
		_cam.reset(BUS_START_M, _stage.size.x, LabUnits.PX_PER_M, CAMERA_SPAN_M)
	# The rider stands ON the bus floor, so their floor line is the bus's own
	# interior floor: the bus origin's y, because that node's y = 0 is the floor.
	var origin: Vector2 = _bus.call("origin_m")
	_passenger.call("seat_at", origin, STAND_OFFSET_M, origin.y)
	_passenger.call("set_anchor", origin.x + STAND_OFFSET_M)

	_armed = false
	_stopped_for = 0.0
	_rolling_seen = false
	_prev_bus_v = 0.0
	_prev_pax_v = 0.0
	settle_interpolation()
	_push_to_drawer()
	_refresh_formula()

func _reset_sim() -> void:
	_braking = false
	if is_instance_valid(_brake_btn):
		_brake_btn.set_pressed_no_signal(false)
		_brake_btn.text = Localization.t("brake_off")
	_last_action = ""
	# The next run is a new run: it cranks again and its barrier contact is a
	# fresh impact. `_sim_audio.set_active(false)` in the IDLE transition has
	# already stopped every loop, so nothing here needs to silence anything.
	_engine_started = false
	_rev_armed = false
	_impact_sounded = false
	_place_bodies()
	_update_inertia_meter()

func _mark_complete() -> void:
	GameState.complete_simulation("first")