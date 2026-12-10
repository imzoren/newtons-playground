extends "res://scripts/simulation/simulation_base.gd"

## SESSIONS 3-5 - NEWTON'S LAWS SIMULATION PLAYGROUND
##
## =========================================================================
## WHAT THE CLIENT ASKED FOR
## =========================================================================
##
## `Simulation_Parts_Only_Sessions_3-5.docx` repeats one set of simulation
## designs across Sessions 3, 4 and 5, and its four embedded mockups are the
## visual reference:
##
##   1. "Newton's Second Law Lab: Speeding Up and Slowing Down" - a car, a
##      force control, a friction control, speed and acceleration read-outs,
##      an Observation Log and Start / Pause / Reset.
##   2. "Change in Direction" - a body on a circular path, speed and radius
##      controls and the centre-seeking arrow.
##   3. "Balanced and Unbalanced Forces" - independent left and right forces,
##      a net-force read-out and Run / Reset.
##   4. "F = ma" - a cart with adjustable mass and force, a floor type,
##      +10 N and x2 force controls and the F = ma working.
##
## One scene holds all four, with a touch tab strip to switch between them.
## The session route chooses the opening activity (3 -> car, 4 -> cart,
## 5 -> balanced) and every activity stays available in all three sessions,
## because the client document repeats them.
##
## =========================================================================
## PHYSICS
## =========================================================================
##
## The integration is Newton's second law, step by step, in SI units:
##
##   F_net = F_applied - friction
##   a     = F_net / m
##   v    += a * dt
##   x    += v * dt
##
## The acceleration the plates show is MEASURED from consecutive velocities;
## the analytic F_net/m is printed beside it in the formula panel. Nothing here
## sets a speed directly, and the friction force is always mu * m * g - the same
## number the SURFACE control names.
##
## The circular activity integrates angular position, w = v / r, and reports
## the real centripetal acceleration v^2 / r.

const MotionStageScript := preload("res://scenes/sim_motion/motion_stage.gd")
const GRAVITY := 9.8

## The four activities, in the order the client document presents them.
enum Mode { CAR = 0, CIRCULAR = 1, BALANCE = 2, CART = 3 }

## Surfaces for the car, with the friction coefficient each one means.
const CAR_SURFACES := [
	{"name": "Ice (frictionless)", "mu": 0.0},
	{"name": "Wet road", "mu": 0.04},
	{"name": "Normal road", "mu": 0.12},
	{"name": "Rough road", "mu": 0.28},
]

## Floors for the Second Law cart.
const CART_FLOORS := [
	{"name": "Smooth Floor", "mu": 0.0},
	{"name": "Rough Floor", "mu": 0.12},
	{"name": "Concrete Floor", "mu": 0.30},
]

## The client asks the learner to add or remove weight from the object
## ("switching between light crates and heavy boxes"). Car Motion therefore has
## a real load control: the mass is not decorative, it is the `m` in
## F_net = F_applied - mu*m*g and a = F_net / m, and the stage shows the load.
const CAR_LOADS := [
	{"name": "Light load", "kg": 20.0},
	{"name": "Heavy load", "kg": 40.0},
]
## The default opening mass. Kept as a named constant because the opening
## formula and the harness's baseline 40 N / 20 kg case both refer to it.
const CAR_MASS := 20.0
const CAR_FINISH_M := 30.0
const BALANCE_MASS := 10.0
const BALANCE_TARGET_M := 2.0
const CART_FINISH_M := 15.0

var _mode: int = Mode.CAR
var _session_no: int = 4
var _stage_draw: Control
var _mode_buttons: Array[Button] = []
var _panel_pause_btn: Button
var _log_label: Label
var _log: Array[String] = []
## The Car Motion load read-out. Rebuilt with the controls, updated in place
## when the load dropdown changes so the friction figure follows the mass.
var _car_load_info: Label

## Car activity state.
var _car_surface: int = 2
var _car_force: float = 40.0
var _car_load: int = 0
var _car_mass: float = CAR_MASS
var _car_x: float = 0.0
var _car_v: float = 0.0
var _car_a: float = 0.0
var _car_friction: float = 0.0
var _car_cam: float = 0.0
var _car_lap_started: bool = false

## Circular activity state.
var _cir_speed: float = 2.0
var _cir_radius: float = 1.0
var _cir_angle: float = 0.0
var _cir_swept: float = 0.0
var _cir_a: float = 0.0

## Balanced / unbalanced state.
var _bal_left: float = 0.0
var _bal_right: float = 0.0
var _bal_x: float = 0.0
var _bal_v: float = 0.0
var _bal_a: float = 0.0
var _bal_net: float = 0.0

## Second Law cart state.
var _cart_mass: float = 10.0
var _cart_force: float = 50.0
var _cart_floor: int = 0
var _cart_x: float = 0.0
var _cart_v: float = 0.0
var _cart_a: float = 0.0
var _cart_friction: float = 0.0
## Session 4 investigation trials: one {force, accel} entry per completed
## cart run (net force at finish, measured acceleration). Panel + graph in
## _build_cart_controls render them; cleared on mode switch or by the button.
var _cart_trials: Array = []
var _cart_trial_recorded: bool = false
var _cart_trial_label: Label
var _cart_trial_graph: Control
var _cart_trials_shown: int = -1

var _hud_chips: Array[Label] = []

# ------------------------------------------------------------------ identity

func _detect_session() -> int:
	var want: int = int(Router.nav_params.get("session", 0))
	if want <= 0:
		want = GameState.current_session
	if want >= 3 and want <= 5:
		return want
	return 4

func _ready() -> void:
	_session_no = _detect_session()
	_mode = _opening_mode(_session_no)
	super._ready()

## Which activity a session opens on.
##
## The document repeats all four designs across the three sessions, so there is
## no single correct assignment. The opening activity follows the emphasis of
## each session's own lesson: Session 3 introduces acceleration and the car,
## Sessions 4 and 5 work the force/mass/acceleration comparison on the cart
## (S5's competency is F = ma itself). Every activity remains one tap away.
func _opening_mode(session_no: int) -> int:
	match session_no:
		3:
			return Mode.CAR
		_:
			return Mode.CART

func sim_title() -> String:
	return Localization.t("session_%d" % _session_no).to_upper()

func sim_objective() -> String:
	match _mode:
		Mode.CIRCULAR:
			return "Change the speed and radius. Which way is the body pulled?"
		Mode.BALANCE:
			return "Balance the two forces, then make them unequal."
		Mode.CART:
			return "Change m and F and measure the acceleration."
		_:
			return "Push the car, then change the surface and watch it slow."

func sim_subtitle() -> String:
	var names := ["Newton's Laws Playground · 1", "Newton's Laws Playground · 2",
		"Newton's Laws Playground · 3", "Newton's Laws Playground · 4"]
	return names[_mode]

func sim_glyph() -> String:
	return "cart"

## The stage is the lesson: give it the width instead of the generic
## three-equal-column proportions.
func sim_wide_stage() -> bool:
	return true

func sim_formula() -> String:
	match _mode:
		Mode.CIRCULAR:
			return "a_c = v² / r\nv = %.1f m/s   r = %.1f m\na_c = %.1f² / %.1f = %.2f m/s²" % [
				_cir_speed, _cir_radius, _cir_speed, _cir_radius, _cir_a]
		Mode.BALANCE:
			# Worked from the two forces, not from the live acceleration, so the
			# arithmetic on screen is right before START as well as after it.
			# Convention matches the drawing: Left Force pushes rightward (+),
			# Right Force pushes leftward (-), so F_net = F_left - F_right.
			return "F_net = F_left − F_right\nF_net = %d − %d = %+d N\na = F_net / m = %+.2f m/s²" % [
				int(_bal_left), int(_bal_right), int(round(_bal_net)),
				_bal_net / BALANCE_MASS]
		Mode.CART:
			var cart_net: float = maxf(0.0, _cart_force - _cart_friction)
			return "F = m · a\nF_net = %d − %.1f = %.1f N\na = %.1f / %.1f = %.2f m/s²" % [
				int(_cart_force), _cart_friction, cart_net,
				cart_net, _cart_mass, cart_net / maxf(0.1, _cart_mass)]
		_:
			var car_net: float = maxf(0.0, _car_force - _car_friction)
			return "F_net = F_applied − f\nF_net = %d − %.1f = %.1f N\na = %.1f / %.0f = %.2f m/s²" % [
				int(_car_force), _car_friction, car_net,
				car_net, _car_mass, car_net / maxf(0.1, _car_mass)]

# ------------------------------------------------- completion board content

func completion_experiment_title() -> String:
	match _mode:
		Mode.CIRCULAR:
			return "Change in Direction"
		Mode.BALANCE:
			return "Balanced and Unbalanced Forces"
		Mode.CART:
			return "F = ma Cart"
		_:
			return "Speeding Up and Slowing Down"

func completion_summary() -> String:
	return "You ran the %s activity in Session %d." % [
		completion_experiment_title(), _session_no]

func completion_result() -> String:
	match _mode:
		Mode.CIRCULAR:
			return "v = %.1f m/s, r = %.1f m, a_c = %.2f m/s²" % [
				_cir_speed, _cir_radius, _cir_a]
		Mode.BALANCE:
			return "F_net = %+d N on %.0f kg -> a = %+.2f m/s²" % [
				int(round(_bal_net)), BALANCE_MASS, _bal_a]
		Mode.CART:
			return "%d N on %.1f kg -> a = %.2f m/s²" % [
				int(_cart_force), _cart_mass, _cart_a]
		_:
			return "%d N on %.0f kg with %s -> a = %.2f m/s²" % [
				int(_car_force), _car_mass,
				str((CAR_SURFACES[_car_surface] as Dictionary)["name"]), _car_a]

func completion_concept() -> String:
	match _mode:
		Mode.CIRCULAR:
			return "A force at right angles to the velocity changes direction, not speed."
		Mode.BALANCE:
			return "Balanced forces give zero net force and no acceleration."
		Mode.CART:
			return "For the same force, more mass means less acceleration."
		_:
			return "Friction opposes motion, so the net force decides the acceleration."

func completion_takeaway() -> String:
	return "Change one quantity at a time and measure what the simulation does."

# ------------------------------------------------------------------ setup

func _setup() -> void:
	_stage_draw = MotionStageScript.new()
	_stage_draw.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage_draw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_draw.set("mode", _mode)
	_stage.add_child(_stage_draw)
	for key in ["F:", "a:", "v:", "f:"]:
		_hud_chips.append(add_hud_chip(key))
	_reset_state()
	_push_stage()

func _build_controls_panel(host: Control) -> void:
	# Mode selector: four tabs, two per row, at touch size. The client's
	# screenshots show the activity as a titled panel; this strip is the way to
	# reach the other three designs the same document supplies.
	add_caption(host, "ACTIVITY")
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", int(6 * _k))
	grid.add_theme_constant_override("v_separation", int(6 * _k))
	host.add_child(grid)
	_mode_buttons.clear()
	var names := ["Car Motion", "Circular Motion", "Balanced Forces", "F = ma Cart"]
	for i in 4:
		var b: Button = GameButtons.secondary(names[i], _k * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		b.pressed.connect(func() -> void: _request_mode(i))
		if i == _mode:
			b.add_theme_color_override("font_color", ThemeFactory.COLORS["blue_700"])
		grid.add_child(b)
		_mode_buttons.append(b)

	add_section_line(host, names[_mode])
	match _mode:
		Mode.CIRCULAR:
			_build_circular_controls(host)
		Mode.BALANCE:
			_build_balance_controls(host)
		Mode.CART:
			_build_cart_controls(host)
		_:
			_build_car_controls(host)

	add_transport(host)
	_add_pause_button()

## A PAUSE control in the panel, as the client mockups show Start / Pause /
## Reset together. It drives the SAME pause state as the HUD's pause control;
## there is still one `state`, so the two can never disagree.
func _add_pause_button() -> void:
	if not is_instance_valid(_play_btn):
		return
	var row: Node = _play_btn.get_parent()
	if row == null:
		return
	_panel_pause_btn = GameButtons.secondary("Pause", _k)
	_panel_pause_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel_pause_btn.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	_panel_pause_btn.disabled = state != LabState.RUNNING
	_panel_pause_btn.pressed.connect(func() -> void:
		if state == LabState.RUNNING:
			pause_lab())
	row.add_child(_panel_pause_btn)
	if not lab_state_changed.is_connected(_on_lab_state_changed):
		lab_state_changed.connect(_on_lab_state_changed)

func _on_lab_state_changed(_s: LabState) -> void:
	if is_instance_valid(_panel_pause_btn):
		_panel_pause_btn.disabled = state != LabState.RUNNING
		_panel_pause_btn.text = "Paused" if state == LabState.PAUSED else "Pause"

func _build_car_controls(host: Control) -> void:
	add_slider(host, "Applied Force", 0.0, 100.0, _car_force, 5.0, " N",
		func(v: float) -> void:
			_car_force = v
			_log_once("Force set to %d N" % int(v))
			_refresh())
	# The client's "Object Mass: add or remove weight" control. It is a real
	# load choice: the dropdown sets `_car_mass`, and that mass is the divisor
	# in a = F_net/m and the m in f = mu*m*g. Switching load also changes the
	# cargo drawn on the car, so the picture matches the arithmetic.
	add_caption(host, "Load (mass)")
	var load_opt := OptionButton.new()
	load_opt.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	load_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for load in CAR_LOADS:
		load_opt.add_item("%s — %.0f kg" % [
			str((load as Dictionary)["name"]), float((load as Dictionary)["kg"])])
	load_opt.selected = _car_load
	style_select(load_opt)
	load_opt.item_selected.connect(func(i: int) -> void:
		_car_load = clampi(i, 0, CAR_LOADS.size() - 1)
		_car_mass = float((CAR_LOADS[_car_load] as Dictionary)["kg"])
		_log_once("Load: %s (%.0f kg)" % [
			str((CAR_LOADS[_car_load] as Dictionary)["name"]), _car_mass])
		_update_car_load_info()
		_refresh())
	host.add_child(load_opt)
	_car_load_info = UIKit.label("", int(12 * _k),
		ThemeFactory.COLORS["text_dark"], &"black")
	host.add_child(_car_load_info)
	_update_car_load_info()
	add_caption(host, "Friction")
	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for s in CAR_SURFACES:
		opt.add_item(str((s as Dictionary)["name"]))
	opt.selected = _car_surface
	style_select(opt)
	opt.item_selected.connect(func(i: int) -> void:
		_car_surface = clampi(i, 0, CAR_SURFACES.size() - 1)
		_log_once("Surface: %s" % str((CAR_SURFACES[_car_surface] as Dictionary)["name"]))
		_update_car_load_info()
		_refresh())
	host.add_child(opt)
	add_caption(host, "Goal: reach 30 m.")

## Rewrites the mass / friction line in place. Both the load and the surface
## change it, so it cannot be a caption fixed at build time.
func _update_car_load_info() -> void:
	if _car_load_info == null or not is_instance_valid(_car_load_info):
		return
	var mu: float = float((CAR_SURFACES[_car_surface] as Dictionary)["mu"])
	_car_load_info.text = "m = %.0f kg  ·  μ = %.2f  ·  f = μmg = %.1f N" % [
		_car_mass, mu, mu * _car_mass * GRAVITY]

func _build_circular_controls(host: Control) -> void:
	add_slider(host, "Speed", 1.0, 5.0, _cir_speed, 0.5, " m/s",
		func(v: float) -> void:
			_cir_speed = v
			_refresh())
	add_slider(host, "Radius", 1.0, 4.0, _cir_radius, 0.5, " m",
		func(v: float) -> void:
			_cir_radius = v
			_refresh())
	add_caption(host, "w = v / r = %.2f rad/s" % (_cir_speed / maxf(_cir_radius, 0.1)))
	add_caption(host, "Goal: one full circle.")

func _build_balance_controls(host: Control) -> void:
	add_slider(host, "Left Force", 0.0, 100.0, _bal_left, 5.0, " N",
		func(v: float) -> void:
			_bal_left = v
			_refresh())
	add_slider(host, "Right Force", 0.0, 100.0, _bal_right, 5.0, " N",
		func(v: float) -> void:
			_bal_right = v
			_refresh())
	add_caption(host, "Crate: %.0f kg. Try 50/50, then 100/50." % BALANCE_MASS)
	add_caption(host, "Goal: move it 2 m with unequal forces.")

func _build_cart_controls(host: Control) -> void:
	add_slider(host, "Cart Mass", 5.0, 50.0, _cart_mass, 1.0, " kg",
		func(v: float) -> void:
			_cart_mass = v
			_refresh())
	add_slider(host, "Applied Force", 0.0, 100.0, _cart_force, 5.0, " N",
		func(v: float) -> void:
			_cart_force = v
			_refresh())
	add_caption(host, "Floor")
	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for f in CART_FLOORS:
		opt.add_item(str((f as Dictionary)["name"]))
	opt.selected = _cart_floor
	style_select(opt)
	opt.item_selected.connect(func(i: int) -> void:
		_cart_floor = clampi(i, 0, CART_FLOORS.size() - 1)
		_refresh())
	host.add_child(opt)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(6 * _k))
	host.add_child(row)
	var plus := GameButtons.secondary("+10 N", _k)
	plus.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	plus.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	plus.pressed.connect(func() -> void:
		_cart_force = clampf(_cart_force + 10.0, 0.0, 100.0)
		_rebuild_controls())
	row.add_child(plus)
	var twice := GameButtons.secondary("×2 Force", _k)
	twice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	twice.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	twice.pressed.connect(func() -> void:
		_cart_force = clampf(_cart_force * 2.0, 0.0, 100.0)
		_rebuild_controls())
	row.add_child(twice)
	add_caption(host, "DATA TABLE — repeat each force, then compare")
	_cart_trial_label = UIKit.label("", maxi(9, int(11 * _k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	_cart_trial_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_cart_trial_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(_cart_trial_label)
	_cart_trial_graph = _TrialGraph.new()
	_cart_trial_graph.custom_minimum_size = Vector2(0, int(120 * _k))
	_cart_trial_graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(_cart_trial_graph)
	var clear_trials := GameButtons.secondary("Clear trials", _k)
	clear_trials.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 40.0 * _k))
	clear_trials.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clear_trials.pressed.connect(func() -> void:
		_cart_trials.clear()
		_cart_trials_shown = -1
		_refresh_cart_trials())
	host.add_child(clear_trials)
	add_caption(host, "Goal: drive the cart 15 m.")

# ------------------------------------------------------------------ right panel

func _build_challenges(host: Control) -> void:
	# Only the client's Observation Log lives here. The earlier "TRY THIS"
	# cards were an app invention and, together with the analysis card, made
	# the learning panel read like a second lesson instead of a live read-out.
	host.add_child(_mini_section_header("OBSERVATION LOG", "bulb", _law_accent()))
	_log_label = UIKit.label("", maxi(8, int(10 * _k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	_log_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_log_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(_log_label)

func _log_once(text: String) -> void:
	if _log.size() > 0 and _log[0] == text:
		return
	_log.push_front(text)
	if _log.size() > 6:
		_log.resize(6)
	_refresh_log()

func _refresh_log() -> void:
	if _log_label == null or not is_instance_valid(_log_label):
		return
	var lines: Array[String] = []
	for l in _log:
		lines.append("• " + l)
	_log_label.text = "\n".join(lines)


## Session 4 investigation read-out: trials grouped by net force with their
## average acceleration, plus the slope estimate (delta-a / delta-F = 1/m).
## Rebuilt only when the trial count changes.
func _refresh_cart_trials() -> void:
	if _cart_trial_label == null or not is_instance_valid(_cart_trial_label):
		return
	if _cart_trials.size() == _cart_trials_shown:
		return
	_cart_trials_shown = _cart_trials.size()
	if _cart_trials.is_empty():
		_cart_trial_label.text = "No trials yet. Finish a run to the 15 m goal, then repeat with another force (same mass and floor)."
	else:
		var groups: Dictionary = {}
		var order: Array = []
		for t in _cart_trials:
			var f: float = float((t as Dictionary)["force"])
			var key: String = "%.1f" % f
			if not groups.has(key):
				groups[key] = {"force": f, "sum": 0.0, "n": 0}
				order.append(key)
			var g: Dictionary = groups[key] as Dictionary
			g["sum"] = float(g["sum"]) + float((t as Dictionary)["accel"])
			g["n"] = int(g["n"]) + 1
		var lines: Array[String] = []
		for key in order:
			var g2: Dictionary = groups[key] as Dictionary
			var avg: float = float(g2["sum"]) / maxf(1.0, float(g2["n"]))
			lines.append("Fnet %5.1f N -> a avg %.2f m/s² (n=%d)" % [
				float(g2["force"]), avg, int(g2["n"])])
		if order.size() >= 2:
			var first: Dictionary = groups[order[0]] as Dictionary
			var last: Dictionary = groups[order[order.size() - 1]] as Dictionary
			var df: float = float(last["force"]) - float(first["force"])
			if absf(df) > 0.01:
				var a_first: float = float(first["sum"]) / maxf(1.0, float(first["n"]))
				var a_last: float = float(last["sum"]) / maxf(1.0, float(last["n"]))
				var slope: float = (a_last - a_first) / df
				if slope > 0.001:
					lines.append("Slope Δa/ΔF = %.3f -> mass ≈ %.1f kg (1/slope)" % [
						slope, 1.0 / slope])
		_cart_trial_label.text = "\n".join(lines)
	if _cart_trial_graph != null and is_instance_valid(_cart_trial_graph):
		_cart_trial_graph.set("trials", _cart_trials)
		_cart_trial_graph.queue_redraw()


## The Session 4 investigation graph: net force (x, 0-100 N) against
## acceleration (y), one point per recorded trial.
class _TrialGraph:
	extends Control
	var trials: Array = []

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 60.0 or h < 40.0:
			return
		var left: float = 34.0
		var bottom: float = h - 20.0
		var top: float = 8.0
		var right: float = w - 8.0
		var ink := Color(0.25, 0.32, 0.45)
		draw_line(Vector2(left, top), Vector2(left, bottom), ink, 1.5)
		draw_line(Vector2(left, bottom), Vector2(right, bottom), ink, 1.5)
		var max_a: float = 6.0
		for t in trials:
			max_a = maxf(max_a, float((t as Dictionary)["accel"]) * 1.15)
		var font: Font = ThemeDB.fallback_font
		draw_string(font, Vector2(left - 14.0, bottom + 14.0), "0",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, ink)
		draw_string(font, Vector2(right - 44.0, bottom + 14.0), "Fnet (N)",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, ink)
		draw_string(font, Vector2(4.0, top + 8.0), "a",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, ink)
		for t in trials:
			var f: float = clampf(float((t as Dictionary)["force"]), 0.0, 100.0)
			var a: float = float((t as Dictionary)["accel"])
			var px: float = left + (f / 100.0) * (right - left)
			var py: float = bottom - (a / max_a) * (bottom - top)
			draw_circle(Vector2(px, py), 4.0, Color("B33A2B"))

# ------------------------------------------------------------------ mode switch

func _request_mode(m: int) -> void:
	if m == _mode:
		return
	_set_mode.call_deferred(m)

func _set_mode(m: int) -> void:
	_mode = clampi(m, 0, 3)
	if state != LabState.IDLE:
		_set_state(LabState.IDLE)
	# Switching activity starts a new experiment: clear the completion guard
	# (as a reset does) or no activity switched to after a completion could
	# ever reach COMPLETE again in this scene instance.
	_completion_emitted = false
	_time = 0.0
	_log.clear()
	# The array is the log; the label must be refreshed or the previous
	# activity's lines stay on screen.
	_refresh_log()
	_cart_trials.clear()
	_cart_trials_shown = -1
	_reset_state()
	if is_instance_valid(_stage_draw):
		_stage_draw.set("mode", _mode)
	_rebuild_controls()
	_push_stage()
	_refresh()
	if is_instance_valid(_hud_band):
		set_objective_card(sim_objective())
		GameplayShell.set_subtitle(_hud_band, sim_subtitle())
	_update_hud()

## Rebuilds the LEFT board for the new activity. Same shape as the Session 3/5
## rebuild in `sim_second`: remove the outgoing controls BEFORE freeing them,
## because a queued free leaves them parented for the rest of the frame and the
## new transport row would be added underneath the old one.
func _rebuild_controls() -> void:
	if _controls_slot == null or not is_instance_valid(_controls_slot):
		return
	for c in _controls_slot.get_children():
		_controls_slot.remove_child(c)
		c.queue_free()
	_build_controls_panel(_controls_slot)
	_refresh()

# ------------------------------------------------------------------ reset / physics

func _reset_state() -> void:
	_car_x = 0.0
	_car_v = 0.0
	_car_a = 0.0
	# At rest the surfaces hold the car with up to mu*m*g of static friction.
	# Showing that on the plates (rather than 0 N) is what makes the surface
	# control legible before the first run.
	var mu_car: float = float((CAR_SURFACES[_car_surface] as Dictionary)["mu"])
	_car_friction = minf(_car_force, mu_car * _car_mass * GRAVITY)
	_car_cam = 0.0
	_cir_angle = 0.0
	_cir_swept = 0.0
	_cir_a = _cir_speed * _cir_speed / maxf(_cir_radius, 0.1)
	_bal_x = 0.0
	_bal_v = 0.0
	_bal_a = 0.0
	_bal_net = _bal_left - _bal_right
	_cart_x = 0.0
	_cart_trial_recorded = false
	_cart_v = 0.0
	_cart_a = 0.0
	var mu_cart: float = float((CART_FLOORS[_cart_floor] as Dictionary)["mu"])
	_cart_friction = minf(_cart_force, mu_cart * _cart_mass * GRAVITY)

func _simulate(delta: float) -> void:
	if delta <= 0.0:
		return
	match _mode:
		Mode.CIRCULAR:
			_simulate_circular(delta)
		Mode.BALANCE:
			_simulate_balance(delta)
		Mode.CART:
			_simulate_cart(delta)
		_:
			_simulate_car(delta)
	# No `_push_stage()` here: `_update_hud()` runs immediately after every
	# `_simulate()` tick and pushes the stage itself, so this repainted the
	# whole scene twice per physics tick.

func _simulate_car(delta: float) -> void:
	var mu: float = float((CAR_SURFACES[_car_surface] as Dictionary)["mu"])
	# A rolling car is opposed by friction whenever it is moving. At rest, the
	# applied force has to exceed the static limit before anything moves -
	# without that, a 5 N push on a 0.28 surface would creep, which is not what
	# the surface is there to teach.
	var prev: float = _car_v
	var moving: bool = absf(_car_v) > 0.02
	if moving:
		_car_friction = mu * _car_mass * GRAVITY
	elif _car_force > mu * _car_mass * GRAVITY:
		_car_friction = mu * _car_mass * GRAVITY
	else:
		_car_friction = _car_force
	# Friction OPPOSES the direction of motion: while moving it subtracts
	# along the velocity's sign, so a weaker applied force decelerates the
	# car to a stop instead of pushing it backwards through zero.
	var friction_signed: float = _car_friction
	if moving:
		friction_signed = _car_friction if _car_v >= 0.0 else -_car_friction
	var net: float = _car_force - friction_signed
	var new_v: float = _car_v + (net / maxf(0.1, _car_mass)) * delta
	if prev > 0.0 and new_v <= 0.0 and _car_force <= mu * _car_mass * GRAVITY + 0.001:
		new_v = 0.0
	elif prev < 0.0 and new_v >= 0.0 and _car_force <= mu * _car_mass * GRAVITY + 0.001:
		new_v = 0.0
	_car_v = new_v
	if absf(_car_v) < 0.005 and _car_force <= _car_friction + 0.001:
		_car_v = 0.0
	_car_x += _car_v * delta
	_car_a = (_car_v - prev) / delta
	# The camera follows once the car passes a third of the stage.
	_car_cam = maxf(0.0, _car_x - 4.0)
	# Live observation: the run is worth a line in the log at each milestone.
	if not _car_lap_started:
		_car_lap_started = true
		_log_once("Run started at %d N on %s" % [int(_car_force),
			str((CAR_SURFACES[_car_surface] as Dictionary)["name"])])
	if _car_x >= 10.0 and not _has_log("10 m"):
		_log_once("Passed 10 m at %.1f m/s" % _car_v)
	if _car_x >= CAR_FINISH_M:
		_reach_complete()

func _simulate_circular(delta: float) -> void:
	var omega: float = _cir_speed / maxf(_cir_radius, 0.1)
	_cir_angle = fposmod(_cir_angle + omega * delta, TAU)
	_cir_swept += omega * delta
	_cir_a = _cir_speed * _cir_speed / maxf(_cir_radius, 0.1)
	if _cir_swept >= TAU:
		_reach_complete()

func _simulate_balance(delta: float) -> void:
	var prev: float = _bal_v
	_bal_net = _bal_left - _bal_right
	_bal_v += (_bal_net / BALANCE_MASS) * delta
	_bal_x += _bal_v * delta
	_bal_a = (_bal_v - prev) / delta
	if absf(_bal_net) < 0.5 and absf(_bal_v) < 0.01:
		_bal_v = 0.0
	if absf(_bal_x) >= BALANCE_TARGET_M:
		_reach_complete()

func _simulate_cart(delta: float) -> void:
	var mu: float = float((CART_FLOORS[_cart_floor] as Dictionary)["mu"])
	var prev: float = _cart_v
	var moving: bool = absf(_cart_v) > 0.02
	if moving:
		_cart_friction = mu * _cart_mass * GRAVITY
	elif _cart_force > mu * _cart_mass * GRAVITY:
		_cart_friction = mu * _cart_mass * GRAVITY
	else:
		_cart_friction = _cart_force
	# Friction opposes the direction of motion (same rule as the Car): a
	# weaker applied force slows the cart to a stop, never reverses it.
	var friction_signed: float = _cart_friction
	if moving:
		friction_signed = _cart_friction if _cart_v >= 0.0 else -_cart_friction
	var net: float = _cart_force - friction_signed
	var new_v: float = _cart_v + (net / maxf(_cart_mass, 0.1)) * delta
	if prev > 0.0 and new_v <= 0.0 and _cart_force <= mu * _cart_mass * GRAVITY + 0.001:
		new_v = 0.0
	elif prev < 0.0 and new_v >= 0.0 and _cart_force <= mu * _cart_mass * GRAVITY + 0.001:
		new_v = 0.0
	_cart_v = new_v
	if absf(_cart_v) < 0.005 and _cart_force <= _cart_friction + 0.001:
		_cart_v = 0.0
	_cart_x += _cart_v * delta
	_cart_a = (_cart_v - prev) / delta
	if _cart_x >= CART_FINISH_M:
		# Session 4 investigation: one recorded trial per completed run -
		# the NET force (applied minus friction) and the acceleration it
		# actually produced, so the data table/graph plot a vs Fnet.
		if not _cart_trial_recorded:
			_cart_trial_recorded = true
			_cart_trials.append({
				"force": maxf(0.0, _cart_force - _cart_friction),
				"accel": _cart_a,
			})
			_refresh_cart_trials()
		_reach_complete()

func _has_log(needle: String) -> bool:
	for l in _log:
		if l.contains(needle):
			return true
	return false

# ------------------------------------------------------------------ presentation

func _push_stage() -> void:
	if not is_instance_valid(_stage_draw):
		return
	_stage_draw.set("mode", _mode)
	_stage_draw.set("running", state == LabState.RUNNING)
	_stage_draw.set("car_x_m", _car_x)
	_stage_draw.set("car_v_m_s", _car_v)
	_stage_draw.set("car_force_n", _car_force)
	_stage_draw.set("car_friction_n", _car_friction)
	_stage_draw.set("car_mass_kg", _car_mass)
	_stage_draw.set("car_heavy", _car_load > 0)
	_stage_draw.set("car_a_m_s2", _car_a)
	_stage_draw.set("car_cam_m", _car_cam)
	_stage_draw.set("cir_speed_m_s", _cir_speed)
	_stage_draw.set("cir_radius_m", _cir_radius)
	_stage_draw.set("cir_angle_rad", _cir_angle)
	_stage_draw.set("cir_accel_m_s2", _cir_a)
	_stage_draw.set("bal_left_n", _bal_left)
	_stage_draw.set("bal_right_n", _bal_right)
	_stage_draw.set("bal_mass_kg", BALANCE_MASS)
	_stage_draw.set("bal_x_m", _bal_x)
	_stage_draw.set("bal_v_m_s", _bal_v)
	_stage_draw.set("bal_a_m_s2", _bal_a)
	_stage_draw.set("bal_net_n", _bal_net)
	_stage_draw.set("fma_mass_kg", _cart_mass)
	_stage_draw.set("fma_force_n", _cart_force)
	_stage_draw.set("fma_friction_n", _cart_friction)
	_stage_draw.set("fma_a_m_s2", _cart_a)
	_stage_draw.set("fma_x_m", _cart_x)
	_stage_draw.set("fma_v_m_s", _cart_v)
	_stage_draw.set("fma_floor", str((CART_FLOORS[_cart_floor] as Dictionary)["name"]))
	_stage_draw.queue_redraw()

func _update_hud() -> void:
	_push_stage()
	match _mode:
		Mode.CIRCULAR:
			_set_chip(0, "v: %.1f m/s" % _cir_speed)
			_set_chip(1, "a: %.2f m/s²" % _cir_a)
			_set_chip(2, "r: %.1f m" % _cir_radius)
			_set_chip(3, "ω: %.2f rad/s" % (_cir_speed / maxf(_cir_radius, 0.1)))
		Mode.BALANCE:
			_set_chip(0, "F_net: %+.0f N" % _bal_net)
			_set_chip(1, "a: %.2f m/s²" % _bal_a)
			_set_chip(2, "v: %.2f m/s" % _bal_v)
			_set_chip(3, "x: %.2f m" % _bal_x)
		Mode.CART:
			_set_chip(0, "F: %d N" % int(_cart_force))
			_set_chip(1, "a: %.2f m/s²" % _cart_a)
			_set_chip(2, "v: %.2f m/s" % _cart_v)
			_set_chip(3, "f: %.0f N" % _cart_friction)
		_:
			_set_chip(0, "F: %d N" % int(_car_force))
			_set_chip(1, "a: %.2f m/s²" % _car_a)
			_set_chip(2, "v: %.1f m/s" % _car_v)
			_set_chip(3, "f: %.0f N" % _car_friction)
	if _analysis_value != null and is_instance_valid(_analysis_value):
		match _mode:
			Mode.CIRCULAR:
				_analysis_value.text = "a_c = %.1f m/s²" % _cir_a
				_analysis_detail.text = "v %.1f m/s  ·  r %.1f m" % [
					_cir_speed, _cir_radius]
			Mode.BALANCE:
				_analysis_value.text = "F_net = %+.0f N" % _bal_net
				_analysis_detail.text = "%d N right  ·  %d N left" % [
					int(_bal_right), int(_bal_left)]
			Mode.CART:
				_analysis_value.text = "a = %.2f m/s²" % _cart_a
				var cart_net: float = maxf(0.0, _cart_force - _cart_friction)
				_analysis_detail.text = "%.1f N ÷ %.1f kg" % [cart_net, _cart_mass]
			_:
				_analysis_value.text = "a = %.2f m/s²" % _car_a
				_analysis_detail.text = "%d N ÷ %.0f kg" % [int(_car_force), _car_mass]

func _set_chip(i: int, text: String) -> void:
	if i < _hud_chips.size() and is_instance_valid(_hud_chips[i]):
		_hud_chips[i].text = text

func _refresh() -> void:
	# While the lab is idle the plates report the force the surface WOULD hold,
	# so the formula's net force is honest before START is pressed.
	if _mode == Mode.BALANCE:
		# The balance plates/formula must follow the sliders immediately, not
		# only once a run starts (stale-net defect): recompute on every refresh.
		_bal_net = _bal_left - _bal_right
	if _mode == Mode.CART:
		_refresh_cart_trials()
	if state != LabState.RUNNING:
		var mu_car: float = float((CAR_SURFACES[_car_surface] as Dictionary)["mu"])
		_car_friction = minf(_car_force, mu_car * _car_mass * GRAVITY)
		var mu_cart: float = float((CART_FLOORS[_cart_floor] as Dictionary)["mu"])
		_cart_friction = minf(_cart_force, mu_cart * _cart_mass * GRAVITY)
	if _formula_label != null and is_instance_valid(_formula_label):
		_formula_label.text = sim_formula()
	_push_stage()

# ------------------------------------------------------------------ lifecycle

func _on_play() -> void:
	# A run starts from the experiment's opening state, so pressing START after
	# a RESET is a clean run rather than a continuation of the last one.
	if _mode == Mode.CAR:
		_car_lap_started = false
	# The base already plays the start cue - a second one here doubled it.
	super._on_play()
	_log_once("Started: %s" % completion_experiment_title())
	_push_stage()

func _reset_sim() -> void:
	_reset_state()
	# The rebuilt trial widgets are fresh; without this the refresh thinks the
	# old count is already displayed and leaves them blank.
	_cart_trials_shown = -1
	_rebuild_controls()
	_push_stage()
	_refresh_log()

func _mark_complete() -> void:
	GameState.complete_simulation("second")


func sim_analysis_enabled() -> bool:
	return true
