extends "res://scripts/simulation/simulation_base.gd"

## SESSION 6 - NEWTON'S THIRD LAW SIMULATIONS
##
## =========================================================================
## WHAT THE CLIENT ASKED FOR
## =========================================================================
##
## `simulation_sessions_6-8.docx` names three separate activities for this
## session, and this screen implements all three:
##
##   1. Pushing a Kariton - touch force slider, light and heavy load,
##      Push / Pause / Reset, student and cart action-reaction arrows, cart
##      motion from the net force.
##   2. Tug-of-War - Team A and Team B pulling forces, students per team,
##      Start / Reset, opposing arrows, student-rope interaction pairs, rope
##      motion from the combined forces.
##   3. Bangka Push-Off - adjustable push direction and force, adjustable boat
##      load, Push / Reset, student and boat separating, equal and opposite
##      force indicators.
##
## =========================================================================
## PHYSICS
## =========================================================================
##
## Each activity integrates Newton's second law in SI units:
##
##   F_net = sum of the forces ON that object
##   a     = F_net / m
##   v    += a * dt
##   x    += v * dt
##
## The action and the reaction are the SAME number, handed to the two objects
## with opposite signs, which is precisely the rule the session teaches: the
## pair is equal and opposite and acts on DIFFERENT objects, so the two net
## forces never cancel. The kariton's cart also carries rolling friction, which
## is a force from the road - not the student - so the cart's net force is
## "push minus friction" while the student's is the reaction alone.

const StageScript := preload("res://scenes/sim_third_six/third_law_six_stage.gd")
const GRAVITY := 9.8

enum Mode { KARITON = 0, TUG = 1, BANGKA = 2 }

const KARITON_ROLL_MU := 0.06
const KARITON_TARGET_M := 5.0
const LIGHT_LOAD_KG := 20.0
const HEAVY_LOAD_KG := 40.0

## The rope-plus-teams system the tug's net force accelerates, kg.
const TUG_SYSTEM_KG := 80.0
const TUG_TARGET_M := 2.0

const STUDENT_KG := 60.0
const BANGKA_TARGET_M := 3.0
const BOAT_LOADS := [120.0, 200.0, 300.0]

var _mode: int = Mode.KARITON
var _session_no: int = 6
var _stage_draw: Control
var _log_label: Label
var _log: Array[String] = []
var _panel_pause_btn: Button
var _hud_chips: Array[Label] = []

## Kariton.
var _kart_force: float = 20.0
var _kart_heavy: bool = false
var _kart_x: float = 0.0
var _kart_v: float = 0.0
var _kart_friction: float = 0.0

## Tug-of-war.
var _a_force: float = 30.0
var _b_force: float = 30.0
var _a_count: int = 3
var _b_count: int = 3
var _rope_x: float = 0.0
var _rope_v: float = 0.0

## Bangka.
var _bangka_force: float = 120.0
var _bangka_right: bool = true
var _boat_load: int = 1
var _boat_x: float = 0.0
var _boat_v: float = 0.0
var _stud_x: float = 0.0
var _stud_v: float = 0.0
var _bangka_started: bool = false

func _ready() -> void:
	var want: int = int(Router.nav_params.get("session", 0))
	if want <= 0:
		want = GameState.current_session
	_session_no = 6
	super._ready()

func sim_title() -> String:
	return Localization.t("session_6").to_upper()

func sim_subtitle() -> String:
	return ["Third Law · Pushing a Kariton", "Third Law · Tug-of-War",
		"Third Law · Bangka Push-Off"][_mode]

func sim_glyph() -> String:
	return "rocket"

func sim_wide_stage() -> bool:
	return true

func sim_objective() -> String:
	match _mode:
		Mode.TUG:
			return "Pull from both sides. Which way does the rope move?"
		Mode.BANGKA:
			return "Push off the bangka. Who moves, and why?"
		_:
			return "Push the kariton. Compare the two arrows."

func sim_formula() -> String:
	match _mode:
		Mode.TUG:
			return "F(A on rope) = −F(rope on A)\nA = %d N   B = %d N\nF_net = %+d N\na = %.2f m/s²" % [
				int(_a_force * _a_count), int(_b_force * _b_count),
				int(round(_b_force * _b_count - _a_force * _a_count)),
				(_b_force * _b_count - _a_force * _a_count) / TUG_SYSTEM_KG]
		Mode.BANGKA:
			var dir: String = "right" if _bangka_right else "left"
			return "F(student on boat) = −F(boat on student)\nF = %d N (%s)\na_boat = %.2f m/s²\na_student = %.2f m/s²" % [
				int(_bangka_force), dir,
				_bangka_force / BOAT_LOADS[_boat_load],
				_bangka_force / STUDENT_KG]
		_:
			var m: float = _kart_mass()
			var net: float = maxf(0.0, _kart_force - _kart_friction)
			return "F_net = F_push - f\nF_net = %d - %.1f = %.1f N\na = %.1f / %.0f = %.2f m/s²" % [
				int(_kart_force), _kart_friction, net, net, m, net / m]

# ------------------------------------------------- completion board content

func completion_experiment_title() -> String:
	return ["Pushing a Kariton", "Tug-of-War", "Bangka Push-Off"][_mode]

func completion_summary() -> String:
	return "You completed the %s Third Law activity." % completion_experiment_title()

func completion_result() -> String:
	match _mode:
		Mode.TUG:
			return "Team A %d N, Team B %d N -> rope moved %.2f m" % [
				int(_a_force * _a_count), int(_b_force * _b_count), absf(_rope_x)]
		Mode.BANGKA:
			return "%d N push -> student %.2f m, bangka %.2f m apart" % [
				int(_bangka_force), absf(_stud_x), absf(_boat_x)]
		_:
			return "%d N push on %.0f kg -> cart moved %.2f m at %.2f m/s" % [
				int(_kart_force), _kart_mass(), absf(_kart_x), absf(_kart_v)]

func completion_concept() -> String:
	match _mode:
		Mode.TUG:
			return "Each student pulls the rope, and the rope pulls that student back with an equal and opposite force."
		Mode.BANGKA:
			return "The push acts on both bodies; the lighter one accelerates more."
		_:
			return "The action and reaction are equal and opposite but act on different objects."

func completion_takeaway() -> String:
	return "Action and reaction never cancel: they are always on two different objects."

# ------------------------------------------------------------------ setup

func _setup() -> void:
	_stage_draw = StageScript.new()
	_stage_draw.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage_draw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_draw.set("mode", _mode)
	_stage.add_child(_stage_draw)
	for key in ["F:", "net:", "a:", "v:"]:
		_hud_chips.append(add_hud_chip(key))
	_reset_state()
	_push_stage()

func _build_controls_panel(host: Control) -> void:
	add_caption(host, "ACTIVITY")
	var names := ["Pushing a Kariton", "Tug-of-War", "Bangka Push-Off"]
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", int(5 * _k))
	host.add_child(col)
	for i in 3:
		var b: Button = GameButtons.secondary(names[i], _k * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		b.pressed.connect(func() -> void: _request_mode(i))
		if i == _mode:
			b.add_theme_color_override("font_color", ThemeFactory.COLORS["orange_700"])
		col.add_child(b)

	add_section_line(host, names[_mode])
	match _mode:
		Mode.TUG:
			_build_tug_controls(host)
		Mode.BANGKA:
			_build_bangka_controls(host)
		_:
			_build_kariton_controls(host)

	add_transport(host)
	_add_pause_button()
	_retitle_play_button()

func _build_kariton_controls(host: Control) -> void:
	add_slider(host, "Push Force", 0.0, 40.0, _kart_force, 2.0, " N",
		func(v: float) -> void:
			_kart_force = v
			_refresh())
	var load := GameButtons.secondary(
		"Load: %s (%.0f kg)" % ["Heavy" if _kart_heavy else "Light", _kart_mass()], _k)
	load.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	load.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	load.pressed.connect(func() -> void:
		_kart_heavy = not _kart_heavy
		_rebuild_controls())
	host.add_child(load)
	add_caption(host, "Rolling friction f = μmg = %.0f N (μ = %.2f)" % [
		KARITON_ROLL_MU * _kart_mass() * GRAVITY, KARITON_ROLL_MU])
	add_caption(host, "Goal: move the kariton 5 m.")

func _build_tug_controls(host: Control) -> void:
	add_slider(host, "A Pull (each)", 0.0, 60.0, _a_force, 5.0, " N",
		func(v: float) -> void:
			_a_force = v
			_refresh())
	add_slider(host, "Team A Students", 1.0, 5.0, float(_a_count), 1.0, "",
		func(v: float) -> void:
			_a_count = int(v)
			_refresh())
	add_slider(host, "B Pull (each)", 0.0, 60.0, _b_force, 5.0, " N",
		func(v: float) -> void:
			_b_force = v
			_refresh())
	add_slider(host, "Team B Students", 1.0, 5.0, float(_b_count), 1.0, "",
		func(v: float) -> void:
			_b_count = int(v)
			_refresh())
	add_caption(host, "A = %d N   B = %d N" % [
		int(_a_force * _a_count), int(_b_force * _b_count)])
	add_caption(host, "Goal: move the rope 2 m off centre.")

func _build_bangka_controls(host: Control) -> void:
	add_slider(host, "Push Force", 0.0, 300.0, _bangka_force, 10.0, " N",
		func(v: float) -> void:
			_bangka_force = v
			_refresh())
	var dir := GameButtons.secondary(
		"Direction: %s" % ("Away from shore →" if _bangka_right else "← Toward shore"), _k)
	dir.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dir.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	dir.pressed.connect(func() -> void:
		_bangka_right = not _bangka_right
		_rebuild_controls())
	host.add_child(dir)
	add_caption(host, "Bangka Load")
	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for m in BOAT_LOADS:
		opt.add_item("%.0f kg" % float(m))
	opt.selected = _boat_load
	style_select(opt)
	opt.item_selected.connect(func(i: int) -> void:
		_boat_load = clampi(i, 0, BOAT_LOADS.size() - 1)
		_refresh())
	host.add_child(opt)
	add_caption(host, "Student: %.0f kg. Goal: separate by 3 m." % STUDENT_KG)

func _add_pause_button() -> void:
	if not is_instance_valid(_play_btn):
		return
	var row: Node = _play_btn.get_parent()
	if row == null:
		return
	_panel_pause_btn = GameButtons.secondary("Pause", _k)
	_panel_pause_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel_pause_btn.custom_minimum_size = Vector2(0,
		maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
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
	_retitle_play_button()

## The client names the action per activity (PUSH, START, PUSH OFF). The shared
## transport creates the button with START; this is the label it should carry
## here, and only while the lab is idle or paused.
func _retitle_play_button() -> void:
	if not is_instance_valid(_play_btn):
		return
	if state == LabState.PAUSED:
		_play_btn.text = "RESUME"
		return
	if state != LabState.IDLE:
		return
	match _mode:
		Mode.TUG:
			_play_btn.text = "START"
		Mode.BANGKA:
			_play_btn.text = "PUSH OFF"
		_:
			_play_btn.text = "PUSH"

# ------------------------------------------------------------------ right panel

func _build_challenges(host: Control) -> void:
	# Client-required live log only; the invented "INQUIRY CHALLENGES" cards
	# were removed so the learning panel does not compete with the stage.
	host.add_child(_mini_section_header("OBSERVATION LOG", "bulb", _law_accent()))
	_log_label = UIKit.label("", maxi(8, int(10 * _k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	_log_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_log_label)

func _log_once(text: String) -> void:
	if _log.size() > 0 and _log[0] == text:
		return
	_log.push_front(text)
	if _log.size() > 6:
		_log.resize(6)
	if _log_label != null and is_instance_valid(_log_label):
		var lines: Array[String] = []
		for l in _log:
			lines.append("• " + l)
		_log_label.text = "\n".join(lines)

# ------------------------------------------------------------------ mode

func _request_mode(m: int) -> void:
	if m == _mode:
		return
	_set_mode.call_deferred(m)

func _set_mode(m: int) -> void:
	_mode = clampi(m, 0, 2)
	if state != LabState.IDLE:
		_set_state(LabState.IDLE)
	# A new activity is a new experiment: its own completion edge. Without
	# this, completing one activity refused completion for every later one.
	_completion_emitted = false
	_time = 0.0
	_log.clear()
	_reset_state()
	if is_instance_valid(_stage_draw):
		_stage_draw.set("mode", _mode)
	_rebuild_controls()
	_push_stage()
	_refresh()
	set_objective_card(sim_objective())
	if is_instance_valid(_hud_band):
		GameplayShell.set_subtitle(_hud_band, sim_subtitle())
	_update_hud()

func _rebuild_controls() -> void:
	if _controls_slot == null or not is_instance_valid(_controls_slot):
		return
	for c in _controls_slot.get_children():
		_controls_slot.remove_child(c)
		c.queue_free()
	_build_controls_panel(_controls_slot)
	_refresh()

# ------------------------------------------------------------------ physics

func _kart_mass() -> float:
	return HEAVY_LOAD_KG if _kart_heavy else LIGHT_LOAD_KG

func _reset_state() -> void:
	_kart_x = 0.0
	_kart_v = 0.0
	# Rolling friction the road supplies at rest, capped by the push itself.
	_kart_friction = minf(_kart_force, KARITON_ROLL_MU * _kart_mass() * GRAVITY)
	_rope_x = 0.0
	_rope_v = 0.0
	_boat_x = 0.0
	_boat_v = 0.0
	_stud_x = 0.0
	_stud_v = 0.0
	_bangka_started = false

func _simulate(delta: float) -> void:
	if delta <= 0.0:
		return
	match _mode:
		Mode.TUG:
			_simulate_tug(delta)
		Mode.BANGKA:
			_simulate_bangka(delta)
		_:
			_simulate_kariton(delta)
	# No `_push_stage()` here: `_update_hud()` runs immediately after every
	# `_simulate()` tick and pushes the stage itself, so this repainted the
	# whole scene twice per physics tick.

func _simulate_kariton(delta: float) -> void:
	var m: float = _kart_mass()
	_kart_friction = KARITON_ROLL_MU * m * GRAVITY
	var net: float = maxf(0.0, _kart_force - _kart_friction)
	_kart_v += (net / m) * delta
	_kart_x += _kart_v * delta
	if _kart_x <= 0.0 and _kart_v < 0.0:
		_kart_v = 0.0
		_kart_x = 0.0
	if fmod(_kart_x, 1.0) < delta * maxf(_kart_v, 0.0) and _kart_x > 0.9:
		_log_once("Kariton at %.0f m, v = %.1f m/s" % [floorf(_kart_x), _kart_v])
	if _kart_x >= KARITON_TARGET_M:
		_reach_complete()

func _simulate_tug(delta: float) -> void:
	var a: float = _a_force * _a_count
	var b: float = _b_force * _b_count
	# Team A stands on the LEFT and pulls the rope leftward (-); Team B pulls
	# rightward (+). The stage draws A that way, so positive velocity is
	# toward Team B and the net is B - A.
	_rope_v += ((b - a) / TUG_SYSTEM_KG) * delta
	_rope_x += _rope_v * delta
	if absf(_a_force * _a_count - _b_force * _b_count) < 1.0 and absf(_rope_v) < 0.01:
		_rope_v = 0.0
	if absf(_rope_x) >= TUG_TARGET_M:
		_reach_complete()

func _simulate_bangka(delta: float) -> void:
	# The student pushes the boat one way; the boat pushes the student the
	# other way, with the same force. The lighter body accelerates more.
	var dir: float = -1.0 if _bangka_right else 1.0
	var force: float = _bangka_force
	var a_boat: float = (force * -dir) / BOAT_LOADS[_boat_load]
	var a_stud: float = (force * dir) / STUDENT_KG
	_boat_v += a_boat * delta
	_stud_v += a_stud * delta
	_boat_x += _boat_v * delta
	_stud_x += _stud_v * delta
	if not _bangka_started and force > 0.5:
		_bangka_started = true
		_log_once("Push %d N: boat %.2f m/s², student %.2f m/s²" % [
			int(force), absf(a_boat), absf(a_stud)])
	var separation: float = absf(_boat_x - _stud_x)
	if separation >= BANGKA_TARGET_M:
		_reach_complete()

# ------------------------------------------------------------------ presentation

func _push_stage() -> void:
	if not is_instance_valid(_stage_draw):
		return
	_stage_draw.set("mode", _mode)
	_stage_draw.set("running", state == LabState.RUNNING)
	_stage_draw.set("cart_x_m", _kart_x)
	_stage_draw.set("cart_v_m_s", _kart_v)
	_stage_draw.set("cart_mass_kg", _kart_mass())
	# Idle shows the dialled push and the friction it WOULD meet, so the
	# stage's net-force plate agrees with the formula and the chip strip
	# before PUSH is pressed instead of reading 0 - 0.
	_stage_draw.set("push_n", _kart_force)
	_stage_draw.set("cart_friction_n", _kart_friction)
	_stage_draw.set("load_label", "Heavy load" if _kart_heavy else "Light load")
	_stage_draw.set("rope_x_m", _rope_x)
	_stage_draw.set("rope_v_m_s", _rope_v)
	_stage_draw.set("team_a_n", _a_force * _a_count)
	_stage_draw.set("team_b_n", _b_force * _b_count)
	_stage_draw.set("team_a_count", _a_count)
	_stage_draw.set("team_b_count", _b_count)
	_stage_draw.set("boat_x_m", _boat_x)
	_stage_draw.set("boat_v_m_s", _boat_v)
	_stage_draw.set("student_x_m", _stud_x)
	_stage_draw.set("student_v_m_s", _stud_v)
	_stage_draw.set("boat_mass_kg", BOAT_LOADS[_boat_load])
	_stage_draw.set("student_mass_kg", STUDENT_KG)
	_stage_draw.set("bangka_force_n", _bangka_force)
	_stage_draw.set("push_right", _bangka_right)
	_stage_draw.queue_redraw()

func _update_hud() -> void:
	_push_stage()
	match _mode:
		Mode.TUG:
			_set_chip(0, "A: %d N" % int(_a_force * _a_count))
			_set_chip(1, "net: %+d N" % int(round(_b_force * _b_count - _a_force * _a_count)))
			_set_chip(2, "a: %.2f m/s²" % ((_b_force * _b_count - _a_force * _a_count) / TUG_SYSTEM_KG))
			_set_chip(3, "v: %.2f m/s" % _rope_v)
		Mode.BANGKA:
			_set_chip(0, "F: %d N" % int(_bangka_force))
			_set_chip(1, "net: pair" )
			_set_chip(2, "boat a: %.2f" % (_bangka_force / BOAT_LOADS[_boat_load]))
			_set_chip(3, "stud a: %.2f" % (_bangka_force / STUDENT_KG))
		_:
			_set_chip(0, "F: %d N" % int(_kart_force))
			_set_chip(1, "net: %d N" % int(round(maxf(0.0, _kart_force - _kart_friction))))
			_set_chip(2, "a: %.2f m/s²" % (maxf(0.0, _kart_force - _kart_friction) / _kart_mass()))
			_set_chip(3, "v: %.2f m/s" % _kart_v)
	if _analysis_value != null and is_instance_valid(_analysis_value):
		match _mode:
			Mode.TUG:
				_analysis_value.text = "F_net = %+d N" % int(round(
					_b_force * _b_count - _a_force * _a_count))
				_analysis_detail.text = "%d N vs %d N" % [
					int(_a_force * _a_count), int(_b_force * _b_count)]
			Mode.BANGKA:
				_analysis_value.text = "%d N pair" % int(_bangka_force)
				_analysis_detail.text = "boat %.0f kg · student %.0f kg" % [
					BOAT_LOADS[_boat_load], STUDENT_KG]
			_:
				_analysis_value.text = "a = %.2f m/s²" % (
					maxf(0.0, _kart_force - _kart_friction) / _kart_mass())
				_analysis_detail.text = "%d N push on %.0f kg" % [
					int(_kart_force), _kart_mass()]

func _set_chip(i: int, text: String) -> void:
	if i < _hud_chips.size() and is_instance_valid(_hud_chips[i]):
		_hud_chips[i].text = text

func _refresh() -> void:
	if state != LabState.RUNNING:
		_kart_friction = minf(_kart_force,
			KARITON_ROLL_MU * _kart_mass() * GRAVITY)
	if _formula_label != null and is_instance_valid(_formula_label):
		_formula_label.text = sim_formula()
	_push_stage()

# ------------------------------------------------------------------ lifecycle

func _on_play() -> void:
	super._on_play()
	AudioManager.sfx("sim_action")
	_log_once("%s started" % completion_experiment_title())
	_push_stage()

func _reset_sim() -> void:
	_reset_state()
	_rebuild_controls()
	_push_stage()
	# The array is the log: clearing only the label let the next event reprint
	# every old line.
	_log.clear()
	if _log_label != null and is_instance_valid(_log_label):
		_log_label.text = ""

func _mark_complete() -> void:
	GameState.complete_simulation("third")

func sim_analysis_enabled() -> bool:
	return true
