extends "res://scripts/simulation/simulation_base.gd"

## THE DESIGN'S PLAYGROUND LABORATORIES
##
## =========================================================================
## WHAT THIS SCREEN IS
## =========================================================================
##
## The approved DOCX contains, beside each session's prose, a set of mockups
## showing the laboratory screens the design intends. Several of them are
## complete laboratories with their own parameters, their own control list and
## their own worked observation log - for example `image8.jpg`:
##
##   SKYDIVING PLAYGROUND / CURRENT MASS (kg): 70.0 / Air resistance 200 N /
##   686 N / Net = 486 N down / "Mass: 70 kg. Gravity: 686 N down. Air
##   Resistance: 200 N up. Net Force: 486 N (down). Acceleration: 6.9 m/s2"
##
## This screen implements those laboratories as variants of ONE laboratory,
## because that is what the mockups are: the same five control blocks under a
## different playground title. The variant table is
## `scripts/data/playground_variants.gd`; every parameter there is read off the
## mockup, and every printed answer was checked against F = ma before it was
## adopted.
##
## =========================================================================
## WHY THE NUMBERS ON SCREEN ARE MEASUREMENTS
## =========================================================================
##
## Nothing here is a tween. Each physics tick the screen computes the net force
## from the forces the learner has dialled in, divides by the mass it is
## actually using, integrates the velocity from that acceleration, and prints
## the acceleration it MEASURED from consecutive velocities. `sim_verify`
## checks that the measured value equals F/m for every variant.
##
## The one deliberate exception is the circular-motion variant: uniform
## circular motion is defined by a fixed centripetal force, so the body is
## carried round the arc at v = sqrt(a * r) and `a` is still F/m. That is the
## physics of the setup, not an animation pretending to be physics.
##
## =========================================================================
## REACHABILITY
##
## The playground is opened from the laboratory it extends: the First Law lab
## offers MORE LABS for sessions 1-2, the Second Law lab for sessions 3-5, and
## the Third Law lab offers the tug-of-war. The route carries `law` and
## `session`, so Back returns where the learner came from.

## The minimum width of each side panel, in reference pixels.
const PANEL_MIN_W := 210.0
## Metres of road a variant runs before it reaches the end of its track.
## A variant may declare its own (`span_m`); a coin-drop card that had forty
## metres of highway under it was the clearest sign that one stage had been
## sized for the car and reused for everything else.
const SPAN_M := 40.0
## Metres of track the stage SHOWS when a variant does not say. The camera
## anchors the body at 30% of this window, so a long run never drives the
## subject off the edge and every object is drawn at the same scale as the
## ruler beside it.
const DEFAULT_VIS_M := 12.0
## Seconds the graph covers.
const GRAPH_WINDOW_S := 10.0
## The height the skydiving variant falls through, m.
const FALL_HEIGHT_M := 100.0
## The radius of the circular-motion track, m.
const ORBIT_RADIUS_M := 50.0
## Length of the card or paper the second body sits on, m.
const COUPLED_LENGTH_M := 0.30
## Gravity, m/s². Kept here so the vertical variant and the friction limit use
## exactly the same value as the rest of the application.
const G := 9.8

## ---------------------------------------------------------------------------
## THE COIN'S GLASS (sound and stage pass)
## ---------------------------------------------------------------------------
##
## The source activity is a coin on a card over the mouth of a glass: flick the
## card and the coin falls straight down into the glass. Until this pass the
## coin fell for as long as the run lasted, because nothing in the model gave it
## a floor. These constants give the fall a floor to reach. They do NOT touch
## the taught model: the coin still leaves the card with only the horizontal
## velocity friction gave it (zero in the quick flick), and while it falls its
## vertical acceleration is still `G`. The glass only decides where the fall
## ends and how the landing looks and sounds.
##
## Height of the glass, m. The mockup's bench is marked in 10 cm boxes and the
## glass is a 8 cm tumbler, so the drop is one number that can be read off the
## stage's own ruler.
const COIN_DROP_M := 0.08
## Coefficient of restitution of a coin landing on glass. Metal on glass rings
## and hops once or twice; 0.35 leaves a visible second hop and then rest.
const COIN_RESTITUTION := 0.35
## A rebound slower than this, m/s, is the coin settling rather than bouncing.
const COIN_REST_SPEED := 0.24
## Bounces counted before the coin is treated as settled, as a hard stop for a
## pathological restitution value.
const COIN_MAX_BOUNCES := 4
## Spin speed the coin picks up when the card is pulled out, rad/s. Presentation
## only: it is drawn and heard, never fed back into the physics, so the taught
## "falls straight down" result stays exact.
const COIN_SPIN_MAX_RAD_S := 24.0
## Spin decay, rad/s².
const COIN_SPIN_DAMP := 3.0


const ScenarioSelectorScript := preload("res://scripts/ui/scenario_selector.gd")
const LiveGraphScript := preload("res://scripts/ui/live_graph.gd")
const FBDCardScript := preload("res://scripts/ui/fbd_card.gd")
const VariantsScript := preload("res://scripts/data/playground_variants.gd")

## Which family of variants this screen is showing: "first" or "second".
var _lab: String = "second"
## The session, from the route.
var _session_no: int = 3
## The variant list for the family, and the chosen one.
var _variants: Array = []
var _variant_index: int = 0
var _variant: Dictionary = {}

## Live physical state. SI units throughout.
var _mass_kg: float = 50.0
var _force_n: float = 200.0
var _resist_n: float = 120.0
var _x_m: float = 0.0
var _y_m: float = 0.0
var _v_mps: float = 0.0
var _vx_mps: float = 0.0
var _vy_mps: float = 0.0
var _a_mps2: float = 0.0
var _theta: float = 0.0
var _t: float = 0.0
## The second body of a coupled experiment (the coin, or the book).
var _aux_x_m: float = 0.0
var _aux_v_mps: float = 0.0
var _aux_y_m: float = 0.0
## Vertical velocity of the coin, m/s, positive downward. Integrated from `G`
## and reversed by the bounce at the bottom of the glass; never used by the
## horizontal model.
var _aux_vy_mps: float = 0.0
## Coin spin for the stage and the sound, radians and rad/s. Presentation only.
var _aux_spin: float = 0.0
## Total angle the circular variant has swept, radians. Completion is an
## observation of motion (half a lap), not a start-up timer.
var _orbit_total_rad: float = 0.0
## Where the tug-of-war ribbon started, m, so completion measures displacement
## against its own starting position.
var _tug_start_x: float = 0.0
var _aux_spin_v: float = 0.0
## Where the glass stands, m. Captured when the card first slips out from under
## the coin, so the glass is a fixed prop rather than a thing that follows the
## coin down.
var _glass_x_m: float = 0.0
## The fall's current kinematic phase: start height, start velocity (positive
## down) and start time. Re-based at every bounce, which keeps the drop exactly
## `y0 + v0·t + ½gt²` throughout instead of integrating a cumulative parabola.
var _fall_y0_m: float = 0.0
var _fall_v0_mps: float = 0.0
var _fall_phase_t: float = 0.0
## Bounces counted in the current fall, and true once the coin is lying at the
## bottom. Both are read by the stage and by the sound edges.
var _coin_bounces: int = 0
var _coin_rested: bool = false
var _slipped: bool = false
## When the falling body left the card, s. Negative until then: the fall is
## measured from the moment it actually started, not from the start of the run.
var _fall_t: float = -1.0
## True once the impulse variant has been struck.
var _struck: bool = false
## True once the falling variant has reached the end of its drop, so the
## landing thud is one event rather than one per tick at the floor.
var _landed: bool = false

## Recent positions of the main body, metres, oldest first. A short motion trail
## is drawn from this so the learner can see where the body has been - the
## trail is a rendering of the solver's actual positions, never an animation.
var _trail: Array = []

## The stage snapshot is one dictionary, reused every tick.
##
## It used to be rebuilt from scratch on every physics tick: a 30-key
## Dictionary plus a copy of the 40-point trail, 60 times a second, for a
## painter that reads it and throws it away in the same frame. The painter
## never keeps the dictionary, and both sides run on the main thread, so
## refilling one dictionary in place is the same picture for none of the
## allocation.
var _snapshot: Dictionary = {}

## Last three forces handed to the free-body card, so an unchanged card is not
## repainted. See `_refresh_fbd`.
var _fbd_sig: Vector3 = Vector3(NAN, NAN, NAN)

## Presentation.
## Short names for the object standing on the stage. The variant's own title is
## a sentence ("Crate Acceleration Playground") and printing it over the body
## ran the label across the whole scene; the card and the header already carry
## the full name.
const STAGE_LABELS := {
	"cart": "Cart", "coin": "Coin", "book": "Book", "ball": "Ball",
	"bike": "Bike", "tug": "Rope", "crate": "Crate", "car": "Car",
	"skydive": "Skydiver", "circular": "Car", "tennis": "Ball",
}

var _drawer: Control
var _selector: Control
## Sliders that belong to the CURRENT variant's experiment. Every variant has
## its own ranges (a coin's force is a few newtons, a truck's thousands), so
## they are rebuilt on selection instead of being built once with the first
## variant's limits and left to govern the next one.
var _variant_controls: VBoxContainer
var _graph: Control
var _fbd: Control
var _readout: Label
var _challenge_box: VBoxContainer
var _guide_box: VBoxContainer
var _log_label: Label
var _teach_label: Label
var _chip_a: Label
var _chip_v: Label
var _chip_f: Label

func sim_title() -> String:
	return str(_variant.get("title", "Playground"))

func sim_objective() -> String:
	return str(_variant.get("objective", ""))

func sim_formula() -> String:
	return str(_variant.get("formula", "F = m × a"))

# ------------------------------------------------- completion board content
##
## The playground is a family of experiments, so the board reports the variant
## that just finished. Its `objective`, `why` and `law_link` are the design's
## own words for that mockup and are already what the laboratory teaches, so
## the completion board repeats them rather than inventing a second account.

func completion_summary() -> String:
	return str(_variant.get("objective", ""))

func completion_result() -> String:
	var kind: String = str(_variant.get("kind", "forward"))
	if kind == "coupled" and bool(_variant.get("falls", false)):
		return Localization.t("completion_playground_coin") % [COIN_DROP_M * 100.0]
	if kind == "coast":
		return Localization.t("completion_playground_coast") % [_x_m]
	return Localization.t("completion_playground_result") % [
		_a_mps2, _completion_net_force(kind), _mass_kg]

## The horizontal force the variant's own model was using at completion. This
## is the same arithmetic `_step_*` applies, kept in one place so the board
## cannot report a force the solver was not using.
func _completion_net_force(kind: String) -> float:
	match kind:
		"vertical":
			return _mass_kg * G - _force_n
		"circular", "impulse":
			return _force_n
		"coupled":
			if _slipped:
				return _force_n - _resist_n * _mass_kg * G
			return _force_n
		_:
			return _force_n - _resist_n

func completion_concept() -> String:
	return str(_variant.get("why", ""))

func completion_takeaway() -> String:
	return str(_variant.get("law_link", ""))

func _ready() -> void:
	_lab = _detect_lab()
	_session_no = _detect_session()
	_variants = VariantsScript.for_lab(_lab)
	if _variants.is_empty():
		_variants = VariantsScript.for_lab("second")
	if _variants.is_empty():
		# Unreachable with the shipped data; an empty list must not abort
		# _ready() before the screen exists.
		_variants = [{}]
	_variant_index = clampi(VariantsScript.default_index_for_lab(_lab),
		0, _variants.size() - 1)
	# Arriving from the Third Law laboratory means the learner asked for the
	# tug-of-war, which is the design's balanced-forces experiment.
	if str(Router.nav_params.get("law", "")) == "third":
		for i in _variants.size():
			var vd := _variants[i] as Dictionary
			if vd != null and str(vd.get("id", "")) == "tug":
				_variant_index = i
	# Session 2's Step 4 simulation is the balanced/unbalanced experiment, so
	# it opens on the tug variant (an explicit `variant` route param below
	# still wins when a caller names one).
	if _session_no == 2:
		for i in _variants.size():
			var vd2 := _variants[i] as Dictionary
			if vd2 != null and str(vd2.get("id", "")) == "tug":
				_variant_index = i
	# The route may also NAME the experiment to open. The laboratory still
	# defaults to its family's own choice when it does not, so nothing about
	# ordinary navigation changes; this is how the verification harness and the
	# screenshot capture reach the coin-drop bench without driving the menu.
	var want_variant: String = str(Router.nav_params.get("variant", ""))
	if not want_variant.is_empty():
		for i in _variants.size():
			var vd3 := _variants[i] as Dictionary
			if vd3 != null and str(vd3.get("id", "")) == want_variant:
				_variant_index = i
	_variant = _variants[_variant_index] as Dictionary
	if _variant == null:
		_variant = {}
	_apply_variant()
	super._ready()

## Which family, from the route. The goal is that a learner who walks in from
## the First Law hub gets the First Law playgrounds even if the route forgot
## its parameter, so the session decides when `lab` is absent.
func _detect_lab() -> String:
	var want := str(Router.nav_params.get("lab", ""))
	# The Third Law laboratory's MORE LABS opens the tug-of-war, which the
	# source places in the balanced-forces work, so it lives in this family.
	if want == "third":
		return "first"
	if want == "first" or want == "second":
		return want
	var session: int = _detect_session()
	return "second" if session >= 3 and session <= 5 else "first"

func _detect_session() -> int:
	var want: int = int(Router.nav_params.get("session", 0))
	if want <= 0:
		want = GameState.current_session
	if want <= 0:
		want = 3
	return want

## Copies the variant's parameters into the live state and re-seeds the run.
func _apply_variant() -> void:
	_mass_kg = float(_variant.get("mass_kg", 50.0))
	_force_n = float(_variant.get("force_n", 0.0))
	_resist_n = float(_variant.get("resistance_n", 0.0))
	_seed_run()

## Puts the bodies back where the variant's experiment starts.
func _seed_run() -> void:
	_t = 0.0
	_x_m = 0.0
	_y_m = 0.0
	_v_mps = 0.0
	_vx_mps = 0.0
	_vy_mps = 0.0
	_a_mps2 = 0.0
	_theta = 0.0
	_aux_x_m = 0.0
	_aux_v_mps = 0.0
	_aux_y_m = 0.0
	_aux_vy_mps = 0.0
	_aux_spin = 0.0
	_aux_spin_v = 0.0
	_orbit_total_rad = 0.0
	_glass_x_m = 0.0
	_fall_y0_m = 0.0
	_fall_v0_mps = 0.0
	_fall_phase_t = 0.0
	_coin_bounces = 0
	_coin_rested = false
	_slipped = false
	_fall_t = -1.0
	_struck = false
	_landed = false
	if is_instance_valid(_sim_audio):
		_sim_audio.stop_all()
	_trail = []
	match str(_variant.get("kind", "forward")):
		"coast":
			# The mockup's "INITIAL VELOCITY GAUGE" is the initial kick, so the
			# kick slider IS the starting speed of this variant.
			_v_mps = _force_n
		"impulse":
			# The ball is served toward the racket from the net.
			_x_m = 1.0
			_y_m = 0.9
			_vx_mps = 24.0
			_vy_mps = 0.0
			# The speed read-out is the magnitude of the velocity vector: with
			# v_x = 24 m/s it used to print "speed = 0.00 m/s" next to
			# "vx = 24.00 m/s", a contradiction on the resting screen.
			_v_mps = Vector2(_vx_mps, _vy_mps).length()
		"tug":
			# The ribbon starts on the CENTRE line, which is the only starting
			# position a tug-of-war has: starting it at the end of the rope said
			# one team had already won before anything was pulled.
			_x_m = _span() * 0.5
			_tug_start_x = _x_m
		"vertical":
			_y_m = 0.0
	# A car that is braking was already moving. The mockup draws it under way
	# ("Braking Car", "Motion"); the design does not print the speed, so 20 m/s
	# (72 km/h) is the app's documented choice for the starting speed.
	var start_speed: float = float(_variant.get("start_speed_mps", 0.0))
	if start_speed > 0.0:
		_v_mps = start_speed
	if is_instance_valid(_graph):
		_graph.call("clear_samples")

func _setup() -> void:
	_drawer = preload("res://scripts/simulation/playground_drawer.gd").new()
	_drawer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drawer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(_drawer)
	_push_to_drawer()

# ------------------------------------------------------------------ controls

func _build_controls_panel(host: Control) -> void:
	host.custom_minimum_size = Vector2(PANEL_MIN_W * _k, 0.0)
	# The shared fixed plate already carries the EXPERIMENT CONTROLS title and
	# pictogram, so the variant selector is the first control in the body.

	var tabs := SegmentedTabs.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	host.add_child(tabs)
	var panes := tabs.build([Localization.t("scenarios"),
		Localization.t("parameters")])
	var scenario_tab: VBoxContainer = panes[0]
	var params_tab: VBoxContainer = panes[1]

	var presets: Array = []
	for v in _variants:
		# Each card carries the lab's own mass range as its one line of context,
		# so the learner can tell a 10 g coin from a 6 t truck before opening
		# either. Both numbers come from the variant data itself.
		presets.append({
			"name": str((v as Dictionary).get("title", "")),
			"note": _variant_note(v as Dictionary),
		})
	if _compact_view:
		# At narrow logical sizes the full 9-item grid would be taller than the
		# panel. One 44px dropdown remains explicit, touch-friendly and leaves
		# the experiment parameters and transport controls reachable without a
		# hidden scrollbar.
		var dropdown := OptionButton.new()
		dropdown.name = "ScenarioDropdown"
		dropdown.custom_minimum_size = Vector2(0, 44)
		dropdown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for i in presets.size():
			dropdown.add_item(str((presets[i] as Dictionary).get("name", "Scenario %d" % (i + 1))), i)
		dropdown.select(_variant_index)
		dropdown.item_selected.connect(func(index: int) -> void:
			_on_variant_selected(index))
		scenario_tab.add_child(dropdown)
	else:
		_selector = ScenarioSelectorScript.new()
		_selector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_selector.set("columns", 2)
		_selector.call("set_presets", presets)
		_selector.connect("scenario_selected", _on_variant_selected)
		scenario_tab.add_child(_selector)
		_selector.call("select_index", _variant_index)

	# Somewhere for the current experiment's own controls to live. They are
	# rebuilt on every selection; START / RESET sit below and are built once.
	_variant_controls = VBoxContainer.new()
	_variant_controls.add_theme_constant_override("separation", int(7 * _k))
	_variant_controls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_variant_controls.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	params_tab.add_child(_variant_controls)
	_build_variant_controls()

	add_transport(host)

## The mass / force / resistance controls of the variant that is open now.
## `add_slider` prints the label itself, so there is no caption before a slider:
## doing both was how "PUSH (RIGHT)" came out twice. Each slider also gets one
## short sentence from the localisation table explaining what it changes.
##
## One line of context for a scenario card: the mass range this lab opens with.
## Both numbers are the variant's own, so a card cannot advertise a range the
## slider does not offer.
func _variant_note(variant: Dictionary) -> String:
	var lo: float = float(variant.get("mass_min_kg", 0.0))
	var hi: float = float(variant.get("mass_max_kg", 0.0))
	if hi <= 0.0:
		return ""
	return "%s - %s kg" % [_short_num(lo), _short_num(hi)]

## Two decimals below 1 kg, whole numbers above it, so a 10 g coin is not
## printed as "0 kg".
func _short_num(v: float) -> String:
	if v < 1.0:
		return String.num(v, 2)
	return String.num(v, 1 if v < 10.0 else 0)
func _build_variant_controls() -> void:
	if _variant_controls == null or not is_instance_valid(_variant_controls):
		return
	for c in _variant_controls.get_children():
		_variant_controls.remove_child(c)
		c.queue_free()

	# Decimals follow the scale of the quantity: a coin's mass is grams, a
	# truck's is tonnes, and a read-out of "0 kg" for a 10 g coin would be a
	# lie about the experiment.
	var mass_dec: int = 3 if _mass_kg < 0.02 else (2 if _mass_kg < 1.0 else 1)
	add_slider(_variant_controls, Localization.t("lab_mass"),
		float(_variant.get("mass_min_kg", 1.0)),
		float(_variant.get("mass_max_kg", 100.0)),
		_mass_kg,
		float(_variant.get("mass_step_kg", 1.0)), " kg",
		_on_mass_slider, mass_dec)

	# ---- the primary force ----------------------------------------------
	var flabel: String = str(_variant.get("force_label", ""))
	if not flabel.is_empty():
		var is_coast: bool = str(_variant.get("kind", "")) == "coast"
		var fmax: float = float(_variant.get("force_max_n", 100.0))
		# A flick is 0.01 N: printing it to whole newtons would read as zero.
		var fdec: int = 2 if is_coast or fmax < 10.0 else 0
		add_slider(_variant_controls, flabel,
			float(_variant.get("force_min_n", 0.0)),
			fmax,
			_force_n, maxf(0.01, (fmax
				- float(_variant.get("force_min_n", 0.0))) / 40.0),
			" m/s" if is_coast else " N",
			_on_force_slider, fdec)

	# ---- the opposing force / resistance --------------------------------
	var rlabel: String = str(_variant.get("resistance_label", ""))
	var rmax: float = float(_variant.get("resistance_max_n", 0.0))
	if not rlabel.is_empty() and rmax > 0.0:
		# Not every "resistance" is a force in newtons: the coin's card
		# friction, the paper's grip and the friction surface are coefficients,
		# and the tennis swing is an angle - the label names the degree unit.
		# Those print with decimals and no "N"; the rest are forces.
		# Tested on "degree", not on "(": the crate's own sliders are labelled
		# "PUSH (RIGHT)" and "PUSH (LEFT)" and they are newtons.
		var unitless: bool = rmax < 10.0 \
			or rlabel.to_lower().contains("degree")
		add_slider(_variant_controls, rlabel,
			float(_variant.get("resistance_min_n", 0.0)),
			rmax,
			_resist_n, maxf(0.01, (rmax
				- float(_variant.get("resistance_min_n", 0.0))) / 40.0),
			"" if unitless else " N", _on_resist_slider,
			2 if unitless else 0)

	# The design's own action buttons for the coupled experiments: a slow pull
	# and a rapid one. Two taps are how the source teaches the difference, so
	# the slider is not the only way in.
	var action_presets: Array = _variant.get("presets", []) as Array
	if not action_presets.is_empty():
		add_caption(_variant_controls, Localization.t("lab_actions"))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", int(6 * _k))
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_variant_controls.add_child(row)
		for p in action_presets:
			var b := RefUI.sim_button(str((p as Dictionary).get("label", "")),
				"go", _k)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.pressed.connect(_on_preset.bind(p as Dictionary))
			row.add_child(b)

## A preset sets the force, re-seeds the run and starts it.
func _on_preset(preset: Dictionary) -> void:
	_force_n = float(preset.get("force", _force_n))
	# A preset is a NEW run. From COMPLETE the transport refuses to start, so
	# the fresh run used to sit frozen while the screen still looked finished.
	if state == LabState.COMPLETE:
		_on_reset()
	_seed_run()
	_refresh_readout()
	_push_to_drawer()
	_on_play()

func _on_mass_slider(v: float) -> void:
	_mass_kg = maxf(0.001, v)
	_refresh_readout()

func _on_force_slider(v: float) -> void:
	_force_n = v
	# For the coasting variant the kick IS the starting speed, so changing it
	# re-seeds the run rather than nudging a body that is already moving.
	if str(_variant.get("kind", "")) == "coast":
		_seed_run()
	_refresh_readout()

func _on_resist_slider(v: float) -> void:
	_resist_n = v
	_refresh_readout()

func _build_challenges(host: Control) -> void:
	host.custom_minimum_size = Vector2(PANEL_MIN_W * _k, 0.0)
	# WHAT TO NOTICE (teaching notes) and the guided experiment open the
	# panel: at 800x480 the graph + FBD below them are ~260 px tall, so
	# putting the teaching text after them pushed its tail off the fold and
	# the scrollbar was the only way to reach it. The whole panel still
	# scrolls (same ScrollContainer), but the text a learner must read first
	# now sits in view; the exhibits follow below it.
	add_caption(host, Localization.t("lab_teaching_notes"))
	_teach_label = UIKit.label("", int(11 * _k),
		ThemeFactory.COLORS["text_body"], &"regular")
	_teach_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_teach_label)
	_fill_teaching_notes()
	_build_guide(host)
	add_caption(host, Localization.t("lab_analysis"))
	_readout = UIKit.label("", int(11 * _k), ThemeFactory.COLORS["text_dark"],
		&"black")
	_readout.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_readout)

	# The live graph: the quantity the variant is about.
	_graph = LiveGraphScript.new()
	# Keep the axis label inside its own rect at 960x540; see the same fix in
	# sim_lab. The panel scrolls, so a floor is safe.
	_graph.custom_minimum_size = Vector2(0.0, maxf(110.0, 110.0 * _k))
	_graph.set("x_label", Localization.t("lab_graph_time"))
	_graph.set("y_label", Localization.t("lab_graph_speed"))
	_graph.set("x_range", Vector2(0.0, GRAPH_WINDOW_S))
	_graph.set("y_range", Vector2(-60.0, 60.0))
	_graph.call("ensure_series", "v", Color("1D4F91"))
	_graph.call("ensure_series", "a", Color("E8964F"))
	host.add_child(_graph)

	# The free-body card for the single body this variant studies.
	add_caption(host, Localization.t("lab_fbd"))
	_fbd = FBDCardScript.new()
	_fbd.title = "FBD of " + _stage_label()
	_fbd.custom_minimum_size = Vector2(0.0, maxf(150.0, 150.0 * _k))
	_fbd.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(_fbd)

	# The observation log. Its specimen lines are printed by the source.
	add_caption(host, Localization.t("lab_observation_log"))
	_log_label = UIKit.label("", int(11 * _k),
		ThemeFactory.COLORS["text_body"], &"regular")
	_log_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	host.add_child(_log_label)
	_fill_log()

	# The session's own approved teaching content, exactly as the Third Law
	# laboratory does it. (Built at the top of this panel - see above.)

	# The design's own "CHALLENGES" list, and the source's physical classroom
	# challenge where it prints one. Both belong to the VARIANT, not the screen,
	# so they live in their own box and are rebuilt on every selection.
	_challenge_box = VBoxContainer.new()
	_challenge_box.add_theme_constant_override("separation", int(4 * _k))
	_challenge_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(_challenge_box)
	_fill_challenges()

## ------------------------------------------------------------------ guide

## Builds the guided-experiment block for whichever variant is open. It is
## rebuilt on every selection for the same reason the challenges are: the
## crate's procedure under the skydiver is worse than no procedure at all.
func _build_guide(host: Control) -> void:
	_guide_box = VBoxContainer.new()
	_guide_box.add_theme_constant_override("separation", int(4 * _k))
	_guide_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.add_child(_guide_box)
	_fill_guide()

## One wrapped paragraph in the guide.
func _guide_body(text: String) -> Label:
	var l := UIKit.label(text, int(11 * _k), ThemeFactory.COLORS["text_body"],
		&"regular")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l

func _guide_caption(key: String) -> void:
	_guide_box.add_child(UIKit.label(Localization.t(key).to_upper(),
		int(11 * _k), ThemeFactory.COLORS["text_dark"], &"black"))

## Fills the guided-experiment block for the variant that is open now.
##
## The guide block (equipment, procedure, why, law link, reflection) is
## presented as ordinary learning content.
## Where the SOURCE does print its own explanation (the coin-drop lab's
## "THE SCIENCE BEHIND THE CHALLENGE"), the variant has no `why` and the
## official panel above is the only explanation shown.
func _fill_guide() -> void:
	if _guide_box == null or not is_instance_valid(_guide_box):
		return
	for c in _guide_box.get_children():
		_guide_box.remove_child(c)
		c.queue_free()

	var equip: String = str(_variant.get("equipment", ""))
	var steps: Array = _variant.get("procedure", []) as Array
	var why: String = str(_variant.get("why", ""))
	var law: String = str(_variant.get("law_link", ""))
	var reflect: String = str(_variant.get("reflection", ""))
	if equip.is_empty() and steps.is_empty() and why.is_empty() \
			and law.is_empty() and reflect.is_empty():
		return

	if not equip.is_empty():
		_guide_caption("lab_equipment")
		_guide_box.add_child(_guide_body(equip))
	if not steps.is_empty():
		_guide_caption("lab_procedure")
		var i: int = 1
		for s in steps:
			add_challenge(_guide_box, i, str(s))
			i += 1
	if not why.is_empty():
		_guide_caption("lab_why")
		_guide_box.add_child(_guide_body(why))
	if not law.is_empty():
		_guide_caption("lab_law_link")
		_guide_box.add_child(_guide_body(law))
	if not reflect.is_empty():
		_guide_caption("lab_reflect")
		_guide_box.add_child(_guide_body(reflect))

## Repaints the numbered challenge list for the current variant. The classroom
## challenge is only printed by the variants that have one, so leaving the old
## rows in place would show a coin-drop procedure under the crate.
func _fill_challenges() -> void:
	if _challenge_box == null or not is_instance_valid(_challenge_box):
		return
	for c in _challenge_box.get_children():
		_challenge_box.remove_child(c)
		c.queue_free()
	_challenge_box.add_child(UIKit.label(
		Localization.t("inquiry_challenges").to_upper(),
		int(11 * _k), ThemeFactory.COLORS["text_dark"], &"black"))
	var i: int = 1
	for c in _variant.get("challenges", []) as Array:
		add_challenge(_challenge_box, i, str(c))
		i += 1
	var steps: Array = _variant.get("activity_steps", []) as Array
	if not steps.is_empty():
		_challenge_box.add_child(UIKit.label(
			Localization.t("classroom_challenge").to_upper(),
			int(11 * _k), ThemeFactory.COLORS["text_dark"], &"black"))
		var n: int = 1
		for step in steps:
			add_challenge(_challenge_box, n, str(step))
			n += 1
	# The source's own "THE SCIENCE BEHIND THE CHALLENGE" panel, when the
	# mockup prints one. It is the source's explanation of the activity, so it
	# is shown as the source's words and not as the app's.
	var science: String = str(_variant.get("science_note", ""))
	if not science.is_empty():
		_challenge_box.add_child(UIKit.label(
			Localization.t("science_behind_challenge").to_upper(),
			int(11 * _k), ThemeFactory.COLORS["text_dark"], &"black"))
		var note := UIKit.label(science, int(10 * _k),
			ThemeFactory.COLORS["text_body"], &"regular")
		note.autowrap_mode = TextServer.AUTOWRAP_WORD
		_challenge_box.add_child(note)

## The source's own observation-log lines for this playground. They are quoted,
## not written: the mockup prints them beside the live data panel as the worked
## reading the learner should arrive at.
func _fill_log() -> void:
	var lines: Array = _variant.get("log", []) as Array
	if lines.is_empty():
		# The design gives some playgrounds a rule instead of a specimen log;
		# the objective is then the honest thing to show.
		_log_label.text = str(_variant.get("objective", ""))
		return
	var out: Array[String] = []
	for ln in lines:
		out.append("- " + str(ln))
	_log_label.text = "\n".join(out)

func _fill_teaching_notes() -> void:
	if _teach_label == null or not is_instance_valid(_teach_label):
		return
	var lines: Array[String] = []
	var principle: String = ContentDB.lesson_principle(_session_no)
	if not principle.is_empty():
		lines.append(principle)
	for kp in ContentDB.lesson_key_points(_session_no):
		lines.append("- " + str(kp))
	_teach_label.text = "\n".join(lines)

## The learner picked another playground.
func _on_variant_selected(index: int) -> void:
	index = clampi(index, 0, _variants.size() - 1)
	# Selecting a variant starts a new experiment; from COMPLETE the transport
	# would refuse to run it and MARK COMPLETE could describe a run that never
	# happened.
	if state == LabState.COMPLETE:
		_on_reset()
	_variant_index = index
	_variant = _variants[index] as Dictionary
	if is_instance_valid(_selector):
		_selector.call("select_index", index)
	_apply_variant()
	# The header named the first experiment forever before this: the HUD is
	# built once, so the title, objective and formula have to be re-stated.
	if is_instance_valid(_hud_band):
		GameplayShell.set_title(_hud_band, sim_title())
		GameplayShell.set_objective(_hud_band, sim_objective())
	if is_instance_valid(_formula_label):
		_formula_label.text = sim_formula()
	_build_variant_controls()
	if is_instance_valid(_fbd):
		_fbd.title = "FBD of " + _stage_label()
	if is_instance_valid(_graph):
		_graph.call("clear_samples")
	if is_instance_valid(_log_label):
		_fill_log()
	_fill_challenges()
	_fill_guide()
	_refresh_readout()
	_push_to_drawer()

## The short name of the body the stage MOVES, for the body's label and the
## free-body card's title.
##
## In a coupled experiment the body that moves under the learner's force is the
## sheet - the card or the paper - and the thing riding on it is the coin or
## the book. The card is also the body whose free-body diagram this lab shows
## (a pull one way, the friction the other body gives back the other way,
## weight and normal force cancelling), so naming the moved body is what keeps
## the diagram, the read-out and the picture about the same object.
func _stage_label() -> String:
	var kind: String = str(_variant.get("kind", "forward"))
	if kind == "coupled":
		return "Card" if str(_variant.get("id", "")) == "coin_drop" else "Paper"
	return str(STAGE_LABELS.get(str(_variant.get("art", "")), "Body"))

## The short name of what rides on the sheet in a coupled experiment.
func _aux_label_text() -> String:
	match str(_variant.get("id", "")):
		"coin_drop": return "Coin"
		"object_rest": return "Book"
		_: return ""

## The track this variant runs on, metres.
func _span() -> float:
	return maxf(float(_variant.get("span_m", SPAN_M)), 0.2)

## The window of track the stage shows, metres.
func _vis() -> float:
	return clampf(float(_variant.get("vis_m", DEFAULT_VIS_M)), 0.3, _span())

## Which painter the body needs. The coupled experiments are the exception the
## old stage got wrong: there the PULLED body is a sheet of card or paper and
## the thing riding on it is the coin or the book, and the stage used to draw
## them the other way round - a ball rolling where the card should be, and a
## thin sheet where the coin should be.
func _stage_art() -> String:
	var kind: String = str(_variant.get("kind", "forward"))
	if kind == "coupled":
		return "sheet"
	if kind == "tug":
		return "tug"
	match str(_variant.get("art", "")):
		"cart": return "cart"
		"crate": return "crate"
		"car": return "car"
		"bike": return "bike"
		"ball", "tennis": return "ball"
		_: return "box"

## What rides on the sheet in a coupled experiment.
func _aux_art() -> String:
	match str(_variant.get("id", "")):
		"coin_drop": return "ball"
		"object_rest": return "book"
		_: return ""

## The ball's own surface: a sepak ball is woven, a basketball has channels.
func _ball_kind() -> String:
	match str(_variant.get("id", "")):
		"sepak": return "sepak"
		"basketball": return "basketball"
		"tennis": return "tennis"
		_: return "plain"

## Load blocks in the cart or crate tray, from how far the mass slider sits
## above this variant's own empty mass - so the picture and the number agree.
func _cargo_blocks() -> int:
	var lo: float = float(_variant.get("mass_min_kg", 1.0))
	var step_kg: float = maxf(float(_variant.get("mass_step_kg", 1.0)), 0.0001)
	return clampi(int(round((_mass_kg - lo) / step_kg)), 0, 3)

# ------------------------------------------------------------------ physics

## One fixed physics step. The net force is computed from what the learner has
## dialled in; the acceleration is that force divided by the mass actually in
## use; the velocity is integrated from it. Nothing is assigned directly.
func _simulate(delta: float) -> void:
	_t += delta
	var kind: String = str(_variant.get("kind", "forward"))
	match kind:
		"forward":
			_step_forward(delta)
		"vertical":
			_step_vertical(delta)
		"circular":
			_step_circular(delta)
		"impulse":
			_step_impulse(delta)
		"tug":
			_step_tug(delta)
		"coupled":
			_step_coupled(delta)
		"coast":
			_step_coast(delta)
		_:
			_step_forward(delta)

	_update_motion_audio(kind)
	_check_variant_completion(kind)
	# Record the body's actual path for the motion trail. This is appended after
	# the step, so the trail is always the solver's positions, never a tween.
	_trail.append(Vector2(_x_m, _y_m))
	if _trail.size() > 40:
		_trail.remove_at(0)

## Completion for the variants that do not end at the end of a track.
##
## `forward` and `coast` already complete when their body reaches the end of
## the run. The other kinds are open-ended by construction, so each gets a
## PHYSICAL observation of its own phenomenon instead of a stopwatch:
##
##   vertical  the skydiver has reached the ground (100 m of fall)
##   circular  half a lap has swept past, so the direction change is visible
##   impulse   the struck ball has crossed the court
##   tug       the ribbon has moved a metre from the centre line
##   coupled   the upper body has slipped (and, for the coin, settled in the
##             glass)
##
## `_reach_complete()` is edge-triggered in the base class, so re-satisfying
## any of these conditions cannot fire a second completion.
func _check_variant_completion(kind: String) -> void:
	match kind:
		"vertical":
			if _landed:
				_reach_complete()
		"circular":
			if _orbit_total_rad >= PI:
				_reach_complete()
		"impulse":
			if _x_m >= _span():
				_reach_complete()
		"tug":
			if absf(_x_m - _tug_start_x) >= 1.0:
				_reach_complete()
		"coupled":
			if bool(_variant.get("falls", false)):
				if _coin_rested:
					_reach_complete()
			elif _slipped:
				_reach_complete()

## Chooses the one continuous sound the current variant actually makes.
## A wheeled body rolls; a crate, paper or card slides; a skydiver hears air;
## a tug rope creaks in short events rather than a loop.
func _update_motion_audio(kind: String) -> void:
	if not is_instance_valid(_sim_audio):
		return
	var speed: float = absf(_v_mps)
	match kind:
		"vertical":
			_sim_audio.update_wind("body", speed, 50.0)
		"coupled":
			_sim_audio.update_sliding("body", speed, 12.0)
			# The coin leaves the card and falls into the glass. The wind voice
			# follows the fall's own vertical speed and stops when the coin is
			# lying at the bottom, so it cannot outlive the motion - the old
			# version stopped on a timer whether the coin had landed or not.
			if bool(_variant.get("falls", false)) and _fall_t >= 0.0 \
					and not _coin_rested:
				_sim_audio.update_wind("rider", absf(_aux_vy_mps), 3.0)
			else:
				_sim_audio.stop_loop("rider")
		"tug":
			_sim_audio.update_sliding("body", speed, 2.0)
			if speed > 0.05:
				_sim_audio.rope(0.45)
		"impulse":
			_sim_audio.update_rolling("body", speed, 30.0)
		"circular":
			_sim_audio.update_rolling("body", speed, 25.0)
		"coast":
			_sim_audio.update_rolling("body", speed, 12.0)
		_:
			var art: String = str(_variant.get("art", "cart"))
			if art == "crate":
				_sim_audio.update_sliding("body", speed, 12.0)
			else:
				_sim_audio.update_rolling("body", speed, 25.0)

func _on_play() -> void:
	super._on_play()
	# The learner's applied force starts the motion; the strike variant has its
	# own, harder contact sound when the racket actually connects.
	var kind: String = str(_variant.get("kind", "forward"))
	if kind != "vertical" and kind != "impulse":
		_sim_audio.push(0.55)
	if str(_variant.get("id", "")) == "car":
		_sim_audio.brake(0.65)

func _step_forward(delta: float) -> void:
	# The bicycle's brake is a resistance that only acts while moving; the
	# car's braking force is the whole story and it has no drive force.
	var net: float = _force_n - _resist_n
	if bool(_variant.get("brakes_only", false)) or _force_n <= 0.0 \
			and _resist_n > 0.0 and str(_variant.get("id", "")) == "car":
		net = -_resist_n if _v_mps > 0.0 else 0.0
	_a_mps2 = net / maxf(_mass_kg, 0.001)
	var prev: float = _v_mps
	_v_mps += _a_mps2 * delta
	# A braked car stops; it does not reverse. The other variants may reverse,
	# which is what an opposing force bigger than the push really does.
	if str(_variant.get("id", "")) == "car" and prev > 0.0 and _v_mps < 0.0:
		_v_mps = 0.0
		_sim_audio.stop_sound(0.5)
	_x_m += _v_mps * delta
	if _x_m > _span():
		_x_m = _span()
		_v_mps = 0.0
		_a_mps2 = 0.0
		_sim_audio.stop_sound(0.45)
		_reach_complete()
	if _x_m < 0.0:
		_x_m = 0.0
		_v_mps = 0.0
		_a_mps2 = 0.0
	# The measured acceleration is what the solver delivered, not the
	# prediction - so a clamp shows up honestly.
	_measured(prev, delta)

func _step_vertical(delta: float) -> void:
	var weight: float = _mass_kg * G
	var net: float = weight - _force_n
	_a_mps2 = net / maxf(_mass_kg, 0.001)
	var prev: float = _v_mps
	_v_mps += _a_mps2 * delta
	_y_m += _v_mps * delta
	if _y_m >= FALL_HEIGHT_M:
		_y_m = FALL_HEIGHT_M
		_v_mps = 0.0
		if not _landed:
			_landed = true
			_sim_audio.stop_loop("body")
			_sim_audio.land(0.75)
	_measured(prev, delta)

func _step_circular(delta: float) -> void:
	# The centripetal force is the net force here, so a = F/m toward the centre.
	# The SPEED is constant by the definition of uniform circular motion, so the
	# tangential acceleration is zero and the measured-speed shortcut would
	# report 0. The reported acceleration is therefore the computed F/m, and the
	# speed is derived from it: v = sqrt(a * r).
	_a_mps2 = _force_n / maxf(_mass_kg, 0.001)
	var speed: float = sqrt(maxf(0.0, _a_mps2 * ORBIT_RADIUS_M))
	var sweep: float = speed / ORBIT_RADIUS_M * delta
	_theta = fmod(_theta + sweep, TAU)
	_orbit_total_rad += sweep
	_v_mps = speed

func _step_impulse(delta: float) -> void:
	# The strike happens once, at the start of the run: the racket's force acts
	# for a short contact time, and the change in velocity is F * t / m along
	# the swing angle.
	if not _struck:
		_struck = true
		_sim_audio.impact(0.95)
		var contact: float = 0.004
		var angle: float = deg_to_rad(_resist_n)
		var dv: float = _force_n * contact / maxf(_mass_kg, 0.001)
		_vx_mps += cos(angle) * dv
		_vy_mps += sin(angle) * dv
	var prev: float = _v_mps
	var speed_before: float = Vector2(_vx_mps, _vy_mps).length()
	# A struck ball decelerates slowly under gravity; the court is a top-down
	# view, so gravity only pulls the ball back down the screen.
	_vy_mps -= 3.0 * delta
	_x_m += _vx_mps * delta
	_y_m += _vy_mps * delta
	if _y_m < 0.0:
		_y_m = 0.0
		_vy_mps = 0.0
	_v_mps = Vector2(_vx_mps, _vy_mps).length()
	_a_mps2 = (_v_mps - speed_before) / maxf(delta, 0.0001)
	_measured(prev, delta)

func _step_tug(delta: float) -> void:
	var net: float = _force_n - _resist_n
	_a_mps2 = net / maxf(_mass_kg, 0.001)
	var prev: float = _v_mps
	_v_mps += _a_mps2 * delta
	# The ribbon's travel is shown at six times the body's own displacement: at
	# the real rate a 100 N imbalance moved the marker by a few millimetres a
	# second and the picture said "nothing is happening" while the read-out said
	# 0.5 m/s². The rate is a display constant and the read-out is not.
	_x_m = clampf(_x_m + _v_mps * delta * 6.0, 0.0, _span())
	_measured(prev, delta)

func _step_coast(delta: float) -> void:
	# No drive force: the only horizontal force is the surface's friction, and
	# it acts only while the ball is moving.
	var mu_a: float = _resist_n
	if absf(_v_mps) > 0.01:
		_a_mps2 = -signf(_v_mps) * mu_a
	else:
		_a_mps2 = 0.0
		_v_mps = 0.0
	var prev: float = _v_mps
	_v_mps += _a_mps2 * delta
	if signf(prev) != signf(_v_mps):
		_v_mps = 0.0
	_x_m += _v_mps * delta
	# The track ENDS. The old behaviour wrapped the body back to zero, which put
	# a position discontinuity in the middle of a motion trail and showed a ball
	# teleporting across the stage - a picture that contradicts the solver it is
	# supposed to be reporting. Reaching the end now stops it, and the learner
	# reads the stopping distance off the ruler.
	if _x_m >= _span():
		_x_m = _span()
		_v_mps = 0.0
		_a_mps2 = 0.0
		_sim_audio.stop_sound(0.4)
		_reach_complete()
	_measured(prev, delta)

## The coupled pair: a card and a coin, or a paper and a book.
##
## The card/paper is pulled with the learner's force. The second body rides on
## it only while the friction between them can supply the acceleration the ride
## needs; the most friction can supply is mu * g. Past that the surfaces slip,
## the second body keeps only the small acceleration friction gave it, and the
## first body shoots out from under it - which is precisely the "coin fell
## straight down" of the mockup.
func _step_coupled(delta: float) -> void:
	# The friction between the two surfaces can give the upper body at most
	# mu * g of acceleration. While the pair can share one acceleration below
	# that limit they move together; above it the lower body shoots out and the
	# upper body is left to its own inertia.
	var limit: float = _resist_n * G
	var m_pulled: float = float(_variant.get("pulled_mass_kg", 0.005))
	var a_together: float = _force_n / maxf(m_pulled + _mass_kg, 0.000001)

	if not _slipped and a_together > limit:
		_slipped = true
		_glass_x_m = _aux_x_m
		if bool(_variant.get("falls", false)):
			# The card leaves the coin behind. The coin rings as it starts to
			# turn; the fall itself is sonified by its contact with the glass.
			_sim_audio.coin_spin(clampf(
				a_together / maxf(limit * 4.0, 0.001), 0.35, 1.0))
		else:
			_sim_audio.slip(clampf(a_together / maxf(limit, 0.001) / 4.0, 0.35, 1.0))

	var contact: bool = absf(_x_m - _aux_x_m) < COUPLED_LENGTH_M
	if _slipped:
		# The rider's friction acts BACK on the card, exactly the third-law
		# pair of the force that carries the rider: µ · m_rider · g against
		# the pull. Without it the card's acceleration was F/m_card - over
		# twice the real value with the coin-drop defaults (30 against
		# 15 m/s² at a 0.06 N flick), on a screen whose whole claim is that
		# the motion IS the calculation.
		var back: float = _resist_n * _mass_kg * G
		_a_mps2 = (_force_n - back) / maxf(m_pulled, 0.000001)
		# Friction resists motion, it does not create it: a stopped card
		# under a pull weaker than the friction stays stopped.
		if _v_mps <= 0.0 and _a_mps2 < 0.0:
			_a_mps2 = 0.0
		_v_mps += _a_mps2 * delta
		# The upper body only feels friction while the lower one is still under
		# it.
		_aux_v_mps += (limit if contact else 0.0) * delta
	else:
		_a_mps2 = a_together
		_v_mps += _a_mps2 * delta
		_aux_v_mps = _v_mps
	_x_m += _v_mps * delta
	_aux_x_m += _aux_v_mps * delta
	# The rider never leaves the bench either: the camera is tracking the card,
	# so an unclamped rider would be left behind off the left edge.
	_aux_x_m = clampf(_aux_x_m, 0.0, _span())

	# The coin falls once the card is no longer under it. The book does not.
	#
	# The fall is measured from the MOMENT it began. Adding 0.5*g*t^2 every tick
	# (t = time since the run started) integrated the parabola into itself and
	# reported a drop that grew like t^3 - a coin that was falling faster than
	# free fall, on a screen whose whole claim is that it shows what the
	# calculation says.
	if _slipped and not contact and bool(_variant.get("falls", false)):
		_step_coin_fall(delta)
	elif bool(_variant.get("falls", false)):
		# The coin is still on the card, so it turns with it. Advancing the spin
		# here keeps the drawn face moving before the flick as well as after it.
		_advance_coin_spin(delta)
	# The card or piece of paper runs out of bench at its own span, not at the
	# playground's forty-metre track: a coin flicked off a 1.5 m bench must
	# stay in the picture.
	if _x_m > _span():
		_x_m = _span()
		_v_mps = 0.0

## One tick of the coin's vertical fall, its spin, and its contact with the glass.
##
## The horizontal model above is untouched: the coin's x still comes only from
## the friction the slipping card can give it. This is the vertical integrator
## with a floor. The fall is kept as a closed-form `y = y0 + v0·t + ½gt²` and
## re-based at each bounce, so the free-fall result the lab teaches stays exact
## up to the moment of contact, and the bounce is a real restitution rather than
## a decaying animation.
func _step_coin_fall(delta: float) -> void:
	if _fall_t < 0.0:
		_fall_t = _t
		_fall_phase_t = _t
		_fall_y0_m = 0.0
		_fall_v0_mps = 0.0
		_aux_y_m = 0.0
		_aux_vy_mps = 0.0
		# Spin picked up from the card sliding out. Captured once, then only
		# damped, so the sound and the drawn turn agree.
		_aux_spin_v = COIN_SPIN_MAX_RAD_S \
			* clampf(absf(_v_mps) / 2.0, 0.15, 1.0)
	_advance_coin_spin(delta)
	if _coin_rested:
		return
	var dt: float = maxf(_t - _fall_phase_t, 0.0)
	_aux_y_m = _fall_y0_m + _fall_v0_mps * dt + 0.5 * G * dt * dt
	_aux_vy_mps = _fall_v0_mps + G * dt
	if _aux_y_m < COIN_DROP_M:
		return
	# Contact with the bottom of the glass.
	var impact: float = _aux_vy_mps
	_aux_y_m = COIN_DROP_M
	_aux_vy_mps = 0.0
	_coin_bounces += 1
	if impact > 0.35:
		_sim_audio.coin_bounce(clampf(impact / 1.6, 0.30, 1.0))
		if _coin_bounces == 1:
			# The first contact is a ring plus the coin chattering on its rim.
			_sim_audio.coin_roll(0.55)
	var rebound: float = impact * COIN_RESTITUTION
	if rebound < COIN_REST_SPEED or _coin_bounces >= COIN_MAX_BOUNCES:
		_coin_rested = true
		_sim_audio.coin_rest(0.5)
	else:
		_fall_y0_m = COIN_DROP_M
		_fall_v0_mps = -rebound
		_fall_phase_t = _t
		_aux_vy_mps = -rebound

## Turns the coin and slows the turn. Positive spins clockwise on screen.
func _advance_coin_spin(delta: float) -> void:
	_aux_spin = fmod(_aux_spin + _aux_spin_v * delta, TAU)
	_aux_spin_v = move_toward(_aux_spin_v, 0.0, COIN_SPIN_DAMP * delta)

## Records the acceleration the integrator actually produced.
func _measured(prev_v: float, delta: float) -> void:
	if delta > 0.00001:
		_a_mps2 = (_v_mps - prev_v) / delta

# ------------------------------------------------------------------ read-out

func _refresh_readout() -> void:
	if _readout == null or not is_instance_valid(_readout):
		return
	var kind: String = str(_variant.get("kind", "forward"))
	var lines: Array[String] = []
	match kind:
		"vertical":
			var weight: float = _mass_kg * G
			lines.append("mass: %.1f kg" % _mass_kg)
			lines.append("W = %.0f N down" % weight)
			lines.append("air resistance = %.0f N up" % _force_n)
			lines.append("F_net = %.0f N down" % (weight - _force_n))
			lines.append("a = %.2f m/s²" % _a_mps2)
			lines.append("v = %.2f m/s" % _v_mps)
		"circular":
			lines.append("mass: %.0f kg" % _mass_kg)
			lines.append("F = %.0f N toward centre" % _force_n)
			lines.append("a = %.3f m/s²" % _a_mps2)
			lines.append("v = %.2f m/s" % _v_mps)
			lines.append("r = %.0f m" % ORBIT_RADIUS_M)
		"impulse":
			lines.append("mass: %.2f kg" % _mass_kg)
			lines.append("swing force: %.0f N" % _force_n)
			lines.append("swing angle: %.0f°" % _resist_n)
			lines.append("vx = %.2f m/s" % _vx_mps)
			lines.append("vy = %.2f m/s" % _vy_mps)
			lines.append("speed = %.2f m/s" % _v_mps)
		"tug":
			lines.append("Team A: %.0f N" % _force_n)
			lines.append("Team B: %.0f N" % _resist_n)
			lines.append("F_net = %+.0f N" % (_force_n - _resist_n))
			lines.append("Balanced — rope does not move" if absf(_force_n - _resist_n) < 0.5 \
				else "Unbalanced — rope moves toward Team %s" % ("A" if _force_n > _resist_n else "B"))
			lines.append("a = %+.3f m/s²" % _a_mps2)
		"coupled":
			# The PULLED body is the sheet, and its mass is the sheet's own:
			# the coin's mass only decides whether the friction can carry it.
			var sheet_mass: float = float(_variant.get("pulled_mass_kg", 0.005))
			lines.append("%s: %.3f kg" % [_stage_label().to_lower(), sheet_mass])
			lines.append("pull force: %.3f N" % _force_n)
			lines.append("a = %.2f m/s²" % _a_mps2)
			lines.append("v = %.2f m/s" % _v_mps)
			lines.append("friction limit = %.2f m/s²" % (_resist_n * G))
			lines.append("%s: %s" % [_aux_label_text().to_lower(),
				"slipped" if _slipped else "rides along"])
			if bool(_variant.get("falls", false)):
				var state: String = "on card" if _fall_t < 0.0 \
					else "at rest" if _coin_rested else "falling"
				lines.append("state: %s   fall = %.1f cm"
					% [state, _aux_y_m * 100.0])
				lines.append("glass = %.0f cm" % (COIN_DROP_M * 100.0))
		"coast":
			lines.append("mass: %.2f kg" % _mass_kg)
			lines.append("surface: %s" % _surface_name())
			lines.append("friction: %.2f m/s²" % _resist_n)
			lines.append("v = %.2f m/s" % _v_mps)
			lines.append("momentum = %.2f kg·m/s" % (_mass_kg * _v_mps))
			# v^2 = 2 a s, so the distance it will take to stop under the
			# friction actually selected. With no friction the answer is
			# "never", which is the whole point of the vacuum setting.
			if _resist_n <= 0.001:
				lines.append("stopping distance = none (no friction)")
			else:
				lines.append("stopping distance = %.2f m"
					% (_v_mps * _v_mps / (2.0 * _resist_n)))
		_:
			var net: float = _force_n - _resist_n
			lines.append("mass: %.2f kg" % _mass_kg)
			lines.append("push: %+.0f N" % _force_n)
			# "-0 N" is a rounding artefact of negating zero, not a force:
			# the sepak and ball variants open with no opposing force at all.
			lines.append("opposing: %.0f N" % -_resist_n
				if _resist_n > 0.0 else "opposing: 0 N")
			lines.append("F_net = %+.0f N" % net)
			lines.append("a = %+.3f m/s²" % _a_mps2)
			lines.append("v = %+.2f m/s" % _v_mps)
	# Building the string is cheap; assigning it is not (forces relayout).
	# Only assign when the joined text changed.
	var joined := "\n".join(lines)
	if _readout.text != joined:
		_readout.text = joined
	_refresh_fbd()

## Puts the live forces on the free-body card. Called whenever the forces
## change as well as every frame, so a card that has just been handed a new
## experiment's body never shows the previous experiment's numbers.
##
## The three numbers are compared with what the card already shows before it is
## told them, because `FbdCard.set_values` queues a redraw unconditionally and
## this runs on every physics tick. In a coasting or coupled experiment the
## forces are constant for the whole run, so the card is now painted once
## instead of sixty times a second.
func _refresh_fbd() -> void:
	if _fbd == null or not is_instance_valid(_fbd):
		return
	var normal: float = _mass_kg * G
	var net: float = _force_n - _resist_n
	var sig := Vector3.ZERO
	match str(_variant.get("kind", "forward")):
		"vertical":
			# Weight and drag are the two vertical forces; there is no
			# contact normal in mid-air, so the card must not show one.
			sig = Vector3(0.0, _mass_kg * G, _force_n)
		"circular":
			# The card shows the centripetal force alone; the weight and the
			# track's normal force cancel vertically and are not drawn.
			sig = Vector3(0.0, 0.0, _force_n)
		"coupled":
			# The card carries its OWN mass plus the rider's: the surface
			# pushes up against both (m_card + m_rider) · g, not only the
			# rider's weight. The pull is the card's horizontal force.
			var sheet_mass: float = float(_variant.get("pulled_mass_kg", 0.005))
			var both: float = (_mass_kg + sheet_mass) * G
			sig = Vector3(both, both, _force_n)
		"coast":
			# `_force_n` is this variant's INITIAL SPEED (m/s), not a force:
			# a coasting body has no drive, only the surface's friction. The
			# card therefore shows m·a of the chosen surface (343 N for the
			# 70 kg basketball at 4.90 m/s²), pointing against the motion -
			# the default branch would have printed the meaningless 8 - 4.9.
			sig = Vector3(normal, normal, _ground_opposing_n("coast"))
		"impulse":
			# The card is horizontal-only, so it carries the horizontal part of
			# the racket's strike: F·cos(θ), which is the component the solver
			# actually integrates into v_x. The default branch would have
			# subtracted the swing ANGLE in degrees from the force in newtons
			# (120 - 30 = 90) and called the result a force. The ball is in
			# flight, so there is no surface to push back: normal is zero and
			# weight is the unbalanced force bending the trajectory.
			sig = Vector3(0.0, normal, _force_n * cos(deg_to_rad(_resist_n)))
		_:
			sig = Vector3(normal, normal, net)
	if sig == _fbd_sig:
		return
	_fbd_sig = sig
	_fbd.call("set_values", sig.x, sig.y, sig.z)

## The surface a coasting body is on, read off the friction the learner chose.
func _surface_name() -> String:
	if _resist_n <= 0.001:
		return "VACUUM (no friction)"
	if _resist_n <= 0.4:
		return "ICE (low friction)"
	return "CONCRETE (high friction)"

func _update_hud() -> void:
	if is_instance_valid(_graph):
		_graph.call("add_sample", "v", _t, _v_mps)
		_graph.call("add_sample", "a", _t, _a_mps2)
	_refresh_readout()
	_push_to_drawer()

func _push_to_drawer() -> void:
	if _drawer == null or not is_instance_valid(_drawer):
		return
	var kind: String = str(_variant.get("kind", "forward"))
	var mode := "ground"
	match kind:
		"vertical":
			mode = "vertical"
		"circular":
			mode = "orbit"
		"impulse":
			mode = "court"
	# The vertical mode wants the drop expressed as a fraction of the fall
	# height, which is what the painter maps onto its frame.
	var y_value: float = _y_m / FALL_HEIGHT_M if mode == "vertical" else _y_m
	var body_label: String = _stage_label()
	var aux_label: String = _aux_label_text()
	_fill_snapshot(mode, kind, y_value, body_label, aux_label)
	_drawer.set("snapshot", _snapshot)
	_drawer.queue_redraw()

## Fills the reused stage snapshot.
##
## Values, not formatting: the painter does its own converting. Every key is
## written on every tick, so a stale key can never survive a variant change.
func _fill_snapshot(mode: String, kind: String, y_value: float,
		body_label: String, aux_label: String) -> void:
	_snapshot["mode"] = mode
	_snapshot["stage"] = str(_variant.get("stage", "road"))
	_snapshot["x_m"] = _x_m
	_snapshot["y_m"] = y_value
	_snapshot["span_m"] = _span()
	_snapshot["vis_m"] = _vis()
	_snapshot["fall_m"] = FALL_HEIGHT_M
	_snapshot["radius_m"] = ORBIT_RADIUS_M
	_snapshot["mass_kg"] = _mass_kg
	_snapshot["force_n"] = 0.0 if kind == "coast" else _force_n
	_snapshot["force2_n"] = _ground_opposing_n(kind) if mode == "ground" else 0.0
	_snapshot["weight_n"] = _mass_kg * G
	_snapshot["speed_mps"] = _v_mps
	_snapshot["accel_mps2"] = _a_mps2
	_snapshot["label"] = body_label
	_snapshot["art"] = _stage_art()
	_snapshot["aux_art"] = _aux_art()
	_snapshot["aux_label"] = aux_label
	_snapshot["ball_kind"] = _ball_kind()
	_snapshot["aux_ball_kind"] = "coin"
	_snapshot["cargo"] = _cargo_blocks()
	_snapshot["braking"] = str(_variant.get("id", "")) == "car" and _v_mps > 0.01
	_snapshot["aux_visible"] = kind == "coupled"
	_snapshot["aux_x_m"] = _aux_x_m
	_snapshot["aux_y_m"] = _aux_y_m
	_snapshot["aux_spin"] = _aux_spin
	_snapshot["aux_falls"] = bool(_variant.get("falls", false))
	_snapshot["aux_landed"] = _coin_rested
	_snapshot["aux_bounces"] = _coin_bounces
	_snapshot["coin_drop_m"] = COIN_DROP_M
	_snapshot["glass_x_m"] = _glass_x_m
	_snapshot["theta"] = _theta
	_snapshot["angle_deg"] = _resist_n if kind == "impulse" else 0.0
	_snapshot["surface_label"] = _surface_name() if kind == "coast" else ""
	_snapshot["surface"] = "bench" if kind == "coupled" else "road"
	_snapshot["running"] = state == LabState.RUNNING
	# The trail is handed over by reference, not copied. `_draw` reads it and
	# copies it into its own PackedVector2Array in the same frame, and the
	# simulation only appends to it from `_physics_process`, so nothing can
	# observe it half-written.
	_snapshot["trail"] = _trail

## The horizontal force the SURFACE exerts on the body, in newtons, for the
## stage's force arrows.
##
## Every other ground variant stores an opposing force in newtons. Two do
## not, and passing their raw numbers to the arrow painter put wrong UNITS on
## a force arrow:
##   - the coasting variant stores its INITIAL SPEED (m/s) in `_force_n` and
##     its DECELERATION (m/s²) in `_resist_n`, which printed a "+8 N" drive
##     force for an experiment that has none and "-5 N" of friction for a
##     70 kg body whose real friction is m·a = 343 N;
##   - the coupled variant stores the COEFFICIENT of friction in
##     `_resist_n`, which printed "-0.300 N" where 0.30 is a dimensionless
##     µ.
## An arrow labelled in newtons is given newtons here, and kinetic friction
## is drawn only while the body still moves - it stops with the motion,
## exactly as the solver does.
func _ground_opposing_n(kind: String) -> float:
	if kind == "coast":
		if _resist_n <= 0.001 or absf(_v_mps) <= 0.01:
			return 0.0
		return -_mass_kg * _resist_n * signf(_v_mps)
	if kind == "coupled":
		var rider: float = float(_variant.get("pulled_mass_kg", 0.005))
		if _slipped:
			# Kinetic: µ · N of the rider = µ · m_rider · g.
			return -_resist_n * _mass_kg * G
		# Static: the share of the pull the rider's inertia demands to keep
		# riding (m_rider · a with a = F / m_total) - always smaller than the
		# pull itself, which is why the card moves at all.
		return -_force_n * _mass_kg / maxf(_mass_kg + rider, 0.000001)
	return -_resist_n

func _reset_sim() -> void:
	_seed_run()
	_refresh_readout()
	_push_to_drawer()

func _mark_complete() -> void:
	# Same law the reward gate reads (`law_id`), or the record and the gate
	# disagree: opened from the Third Law lab this recorded "first" while the
	# gate checked "third", so the 15 XP could be paid twice.
	GameState.complete_simulation(law_id)
