extends "res://scripts/simulation/simulation_base.gd"

## SESSION 8 - INTERACTIVE FREE BODY DIAGRAM SYSTEM
##
## =========================================================================
## WHAT THE CLIENT ASKED FOR
## =========================================================================
##
## `simulation_sessions_6-8.docx` gives this session three guided FBD
## activities and one independent challenge:
##
##   1. School-Supply Cart - Draw the Forces
##      Drag force arrows onto the isolated cart, rotate and resize them,
##      label them Fpush / Ffriction / FN / Fg, then Submit / Reset / Check
##      with feedback for missing, misplaced, wrongly directed or wrongly
##      labelled forces. Corrections and resubmission are allowed.
##
##   2. Book on a Classroom Desk - Balance the Forces
##      Add upward FN and downward Fg, equal-length arrows, attach labels,
##      Check and Reset, with feedback about balanced forces and equilibrium.
##
##   3. Stepping Off a Bangka - Action & Reaction
##      Select the Student FBD or the Boat FBD, draw each object's OWN forces,
##      and compare the equal and opposite pair across the two diagrams.
##
##   4. Independent FBD Challenge
##      A bag resting on a desk, or a cart being pushed along a flat road.
##      No hints while drawing; automatic checking of labels, directions and
##      object association; feedback and resubmission.
##
## =========================================================================
## PHYSICS RULES THE CHECKER ENFORCES
## =========================================================================
##
##   - Every force must act ON the isolated object, so the arrow's tail has to
##     sit on that object.
##   - A required force must be present, correctly labelled and pointing the
##     way the physics says it points.
##   - Where the situation is equilibrium (the book), FN and Fg must be equal
##     in length as well as opposite.
##   - The bangka's two diagrams must never hold both members of one pair.
##     Each card is checked separately for that: the student card expects the
##     boat's push on the student, the boat card expects the student's push on
##     the boat, and their magnitudes must match.
##
## The checker is a force-vector rule engine. It does not compare the drawing
## with a picture, so any diagram that is physically right passes.

const FBDEditorScript := preload("res://scripts/ui/fbd_editor.gd")
const FBDCompareScript := preload("res://scripts/ui/fbd_compare.gd")

enum Task { CART = 0, BOOK = 1, BANGKA = 2, CHALLENGE = 3 }

const DIRS := {
	"right": Vector2.RIGHT,
	"left": Vector2.LEFT,
	"up": Vector2.UP,
	"down": Vector2.DOWN,
}

## Minimum arrow length that counts as a drawn force, px.
const MIN_ARROW_PX := 26.0
## How far a direction may be off before it is wrong: 30 degrees.
const DIR_DOT_MIN := 0.866
## FN and Fg on the balanced book must agree to this fraction.
const EQUAL_TOLERANCE := 0.15
## The two bangka diagrams' horizontal pair must agree to this fraction.
const PAIR_TOLERANCE := 0.15

var _task: int = Task.CART
var _challenge_variant: int = 0
var _bangka_card: int = 0

var _editor: Control
var _feedback_label: Label
var _instruction_label: Label
var _status_label: Label
var _hud_chips: Array[Label] = []
var _card_buttons: Array[Button] = []
var _panel_pause_btn: Button

## The two bangka diagrams' arrows, kept apart by design.
var _bangka_arrows: Array = [[], []]
## Whether each bangka card passed its own check.
var _bangka_passed: Array = [false, false]
## The client also asks for "A comparison screen showing the equal and opposite
## interaction forces". This overlay draws BOTH diagrams at once from the very
## arrows the learner drew, and reports whether the pair is equal, opposite and
## on two different objects. It never replaces the editable cards.
var _compare: Control

func _ready() -> void:
	var want: int = int(Router.nav_params.get("session", 0))
	if want <= 0:
		want = GameState.current_session
	_task = Task.CART
	super._ready()

func sim_title() -> String:
	return Localization.t("session_8").to_upper()

func sim_subtitle() -> String:
	return ["Session 8 · Draw the Forces", "Session 8 · Balance the Forces",
		"Session 8 · Action & Reaction FBD",
		"Session 8 · Independent Challenge"][_task]

func sim_glyph() -> String:
	return "rocket"

## The FBD canvas is the lesson: widen the stage so the grid and the object
## stay large while the two side panels stay compact.
func sim_wide_stage() -> bool:
	return true

func sim_objective() -> String:
	match _task:
		Task.BOOK:
			return "Draw the two forces that keep the book at rest."
		Task.BANGKA:
			return "Draw each object's own forces. Keep the pair on separate cards."
		Task.CHALLENGE:
			return "Draw every force on the object. No hints — check when ready."
		_:
			return "Draw and label every force acting on the cart."

func sim_formula() -> String:
	match _task:
		Task.BOOK:
			return "Balanced forces:\nΣF = FN − Fg = 0\nFN = Fg"
		Task.BANGKA:
			return "F(student on boat) = −F(boat on student)\nEqual magnitude, opposite direction,\nDIFFERENT objects."
		_:
			return "ΣF = Fpush − Ffriction\na = ΣF / m\nFN and Fg are vertical and balance."

# ------------------------------------------------- completion board content

func completion_experiment_title() -> String:
	match _task:
		Task.BOOK:
			return "Book on a Classroom Desk"
		Task.BANGKA:
			return "Stepping Off a Bangka"
		Task.CHALLENGE:
			return "Independent FBD Challenge"
		_:
			return "School-Supply Cart"

func completion_summary() -> String:
	return "You drew the free-body diagram for the %s." % completion_experiment_title()

func completion_result() -> String:
	if _task == Task.BANGKA:
		return "Student and bangka diagrams both checked; the force pair is equal and opposite."
	if _task == Task.BOOK:
		return "FN and Fg drawn equal and opposite: the book is in equilibrium."
	return "All required forces drawn, labelled and correctly directed."

func completion_concept() -> String:
	if _task == Task.BANGKA:
		return "Action and reaction are equal and opposite, and act on different objects."
	if _task == Task.BOOK:
		return "Balanced forces give zero net force, so the object stays at rest."
	return "A free-body diagram shows only the forces acting on ONE object."

func completion_takeaway() -> String:
	return "Never put both members of an action-reaction pair on one diagram."

# ------------------------------------------------------------------ setup

func _setup() -> void:
	_editor = FBDEditorScript.new()
	_editor.name = "FBDEditor"
	_editor.set_anchors_preset(Control.PRESET_FULL_RECT)
	_editor.offset_left = 8
	_editor.offset_top = 8
	_editor.offset_right = -8
	_editor.offset_bottom = -8
	_editor.connect("selection_changed", _on_selection_changed)
	_stage.add_child(_editor)
	for key in ["arrows:", "selected:", "check:"]:
		_hud_chips.append(add_hud_chip(key))
	_apply_task()
	_update_hud()

func _build_controls_panel(host: Control) -> void:
	add_caption(host, "ACTIVITY")
	var names := ["School-Supply Cart", "Book on a Desk", "Stepping Off a Bangka",
		"Independent Challenge"]
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", int(4 * _k))
	host.add_child(col)
	for i in 4:
		var b: Button = GameButtons.secondary(names[i], _k * 0.86)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		b.pressed.connect(func() -> void: _request_task(i))
		if i == _task:
			b.add_theme_color_override("font_color", ThemeFactory.COLORS["blue_700"])
		col.add_child(b)

	if _task == Task.BANGKA:
		add_caption(host, "WHICH OBJECT'S DIAGRAM?")
		var tabs := HBoxContainer.new()
		tabs.add_theme_constant_override("separation", int(4 * _k))
		host.add_child(tabs)
		_card_buttons.clear()
		for i in 2:
			var label: String = "Student" if i == 0 else "Boat"
			var b: Button = GameButtons.secondary(label, _k)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
			b.pressed.connect(func() -> void: _switch_card(i))
			if i == _bangka_card:
				b.add_theme_color_override("font_color", ThemeFactory.COLORS["orange_700"])
			tabs.add_child(b)
			_card_buttons.append(b)
		# The simultaneous view the client asks for. It opens over the stage and
		# shows both isolated diagrams side by side, each labelled with its own
		# object, so the two halves of the action-reaction pair can be compared
		# without ever combining them on one card.
		var cmp := GameButtons.primary("Compare both diagrams", _k)
		cmp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cmp.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 46.0 * _k))
		cmp.pressed.connect(func() -> void: _open_compare())
		host.add_child(cmp)

	if _task == Task.CHALLENGE:
		var variant := GameButtons.secondary(
			"Case: %s" % ("Bag on a desk" if _challenge_variant == 0 else "Cart pushed on a road"),
			_k)
		variant.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		variant.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		variant.pressed.connect(func() -> void:
			_challenge_variant = 1 - _challenge_variant
			# `_on_reset`, not `_reset_sim`: the reset path also returns the
			# state machine to IDLE and clears the completion edge, so the new
			# case can actually be checked and completed.
			_on_reset()
			_rebuild_controls())
		host.add_child(variant)

	add_section_line(host, "DRAW")
	var add := GameButtons.primary("Add force arrow", _k)
	add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.custom_minimum_size = Vector2(0, maxf(48.0, 50.0 * _k))
	add.pressed.connect(func() -> void:
		_editor.add_arrow()
		AudioManager.sfx("select"))
	host.add_child(add)

	add_caption(host, "Label the selected arrow")
	var labels := GridContainer.new()
	labels.columns = 2
	labels.add_theme_constant_override("h_separation", int(4 * _k))
	labels.add_theme_constant_override("v_separation", int(4 * _k))
	host.add_child(labels)
	for lab in ["Fpush", "Ffriction", "FN", "Fg", "FB"]:
		var b: Button = GameButtons.secondary(lab, _k * 0.9)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		var l: String = lab
		b.pressed.connect(func() -> void: _label_selected(l))
		labels.add_child(b)

	var rot := HBoxContainer.new()
	rot.add_theme_constant_override("separation", int(4 * _k))
	host.add_child(rot)
	for txt in ["↺ 15°", "↻ 15°", "Longer", "Shorter"]:
		var b: Button = GameButtons.secondary(txt, _k * 0.84)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
		var t: String = txt
		b.pressed.connect(func() -> void: _transform_selected(t))
		rot.add_child(b)

	var del := GameButtons.secondary("Delete selected arrow", _k * 0.9)
	del.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	del.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * _k))
	del.pressed.connect(func() -> void:
		_editor.remove_selected()
		AudioManager.sfx("click"))
	host.add_child(del)

	add_transport(host)
	_add_pause_button()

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
	if not is_instance_valid(_panel_pause_btn):
		return
	_panel_pause_btn.disabled = state != LabState.RUNNING
	_panel_pause_btn.text = "Paused" if state == LabState.PAUSED else "Pause"

# ------------------------------------------------------------------ right panel

func _build_challenges(host: Control) -> void:
	_instruction_label = UIKit.label("", maxi(8, int(10 * _k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	_instruction_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_instruction_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_instruction_label.custom_minimum_size = Vector2(0, 0)
	host.add_child(_instruction_label)
	host.add_child(_mini_section_header("FEEDBACK", "target", _law_accent()))
	_feedback_label = UIKit.label("", maxi(8, int(10 * _k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	_feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_feedback_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feedback_label.custom_minimum_size = Vector2(0, 0)
	host.add_child(_feedback_label)
	_status_label = UIKit.label("", maxi(8, int(10 * _k)),
		ThemeFactory.COLORS["blue_700"], &"bold")
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.custom_minimum_size = Vector2(0, 0)
	host.add_child(_status_label)
	host.add_child(_mini_section_header("HOW TO CHECK", "bulb", _law_accent()))
	add_challenge(host, 1, "Tap an arrow to select it. Drag the shaft to move it.")
	add_challenge(host, 2, "Drag the round tip handle to rotate and resize it.")
	add_challenge(host, 3, "Every tail must sit on the object, then press CHECK.")

func _refresh_instructions() -> void:
	if _instruction_label == null or not is_instance_valid(_instruction_label):
		return
	match _task:
		Task.BOOK:
			_instruction_label.text = "Add FN upward and Fg downward. Make the two arrows the same length: that is equilibrium."
		Task.BANGKA:
			_instruction_label.text = ("Draw only the forces ON the student." if _bangka_card == 0
				else "Draw only the forces ON the bangka.") \
				+ " The other body's push belongs on this card; its reaction belongs on the other."
		Task.CHALLENGE:
			_instruction_label.text = "No hints. Isolate the object, draw every force that acts on it, label each arrow, and check your work."
		_:
			_instruction_label.text = "Four forces act on the cart: the push, friction, the normal force and weight. Drag each arrow so its tail sits on the cart."
	_refresh_status()

func _refresh_status() -> void:
	if _status_label == null or not is_instance_valid(_status_label):
		return
	if _task == Task.BANGKA:
		_status_label.text = "Student diagram: %s   ·   Boat diagram: %s" % [
			"PASS" if _bangka_passed[0] else "not checked",
			"PASS" if _bangka_passed[1] else "not checked"]
	else:
		_status_label.text = ""

# ------------------------------------------------------------------ task switching

func _request_task(t: int) -> void:
	if t == _task:
		return
	_set_task.call_deferred(t)

func _set_task(t: int) -> void:
	# The comparison overlay hides the editor. Left up across a task switch, the
	# new activity ran underneath a stale drawing with no way back to the editor.
	if is_instance_valid(_compare) and _compare.visible:
		_close_compare()
	if _task == Task.BANGKA:
		_bangka_arrows[_bangka_card] = _editor.arrows()
	_task = clampi(t, 0, 3)
	_bangka_card = 0
	_bangka_passed = [false, false]
	# A new activity is a new experiment: its own completion edge, and its own
	# claim on the completion state. Without this, finishing the cart and then
	# switching to the bangka left the screen COMPLETE, so the second activity
	# could never be checked to a verdict.
	if state != LabState.IDLE:
		_set_state(LabState.IDLE)
	_completion_emitted = false
	_reset_sim()
	_rebuild_controls()
	# The formula instrument is built once with the first task's text. Switch
	# tasks and it must be rewritten, or the Book and Bangka cards would keep
	# showing the cart's ΣF = Fpush − Ffriction working.
	if is_instance_valid(_formula_label):
		_formula_label.text = sim_formula()
	if is_instance_valid(_editor):
		_apply_task()
	set_objective_card(sim_objective())
	if is_instance_valid(_hud_band):
		GameplayShell.set_subtitle(_hud_band, sim_subtitle())
	_update_hud()

func _apply_task() -> void:
	if not is_instance_valid(_editor):
		return
	match _task:
		Task.BOOK:
			_editor.set("object_kind", "book")
			_editor.set("object_caption", "Book on a classroom desk")
		Task.BANGKA:
			_editor.set("object_kind", "bangka_student" if _bangka_card == 0 else "bangka_boat")
			_editor.set("object_caption", "Student (isolated)" if _bangka_card == 0
				else "Bangka (isolated)")
			_editor.set_arrows(_bangka_arrows[_bangka_card])
		Task.CHALLENGE:
			_editor.set("object_kind", "bag" if _challenge_variant == 0 else "cart")
			_editor.set("object_caption", "Bag resting on a desk" if _challenge_variant == 0
				else "Cart pushed along a flat road")
		_:
			_editor.set("object_kind", "cart")
			_editor.set("object_caption", "School-supply cart (isolated)")
	_refresh_instructions()
	_refresh_feedback([])
	_update_hud()

func _switch_card(i: int) -> void:
	if _task != Task.BANGKA or i == _bangka_card:
		return
	_bangka_arrows[_bangka_card] = _editor.arrows()
	_bangka_card = i
	_editor.set_arrows(_bangka_arrows[i])
	_editor.set("object_kind", "bangka_student" if i == 0 else "bangka_boat")
	_editor.set("object_caption", "Student (isolated)" if i == 0
			else "Bangka (isolated)")
	for idx in _card_buttons.size():
		_card_buttons[idx].add_theme_color_override("font_color",
			ThemeFactory.COLORS["orange_700"] if idx == i
			else ThemeFactory.COLORS["white"])
	_refresh_instructions()
	_refresh_feedback([])

# ------------------------------------------------------------------ compare view

## Opens the simultaneous comparison. It is deliberately non-destructive: the
## current card's arrows are saved first, and the editable diagrams are left
## untouched underneath so closing the view returns to exactly the same drawing.
func _open_compare() -> void:
	if _task != Task.BANGKA or not is_instance_valid(_editor):
		return
	_bangka_arrows[_bangka_card] = _editor.arrows()
	if not is_instance_valid(_compare):
		_compare = FBDCompareScript.new()
		_compare.name = "FBDCompare"
		_compare.set_anchors_preset(Control.PRESET_FULL_RECT)
		_compare.offset_left = 8
		_compare.offset_top = 8
		_compare.offset_right = -8
		_compare.offset_bottom = -8
		_stage.add_child(_compare)
		_compare.connect("edit_requested", _on_compare_edit)
		_compare.connect("close_requested", _close_compare)
	var size_now: Vector2 = _editor.size
	if size_now.x < 10.0 or size_now.y < 10.0:
		size_now = Vector2(800.0, 500.0)
	_compare.call("set_data", _bangka_arrows[0], _bangka_arrows[1],
		_bangka_passed[0], _bangka_passed[1], size_now, "Student", "Bangka")
	_compare.visible = true
	_editor.visible = false
	AudioManager.sfx("select")
	_refresh_feedback([])

func _close_compare() -> void:
	if is_instance_valid(_compare):
		_compare.visible = false
	if is_instance_valid(_editor):
		_editor.visible = true
	AudioManager.sfx("click")

## Jump from a comparison card straight back to that editable diagram.
func _on_compare_edit(card: int) -> void:
	_close_compare()
	_switch_card(clampi(card, 0, 1))

## The live comparison node, exposed so the behavioural verifier can assert
## what the screen reports instead of sampling pixels.
func compare_view() -> Control:
	return _compare

func compare_open() -> bool:
	return is_instance_valid(_compare) and _compare.visible


func _rebuild_controls() -> void:
	if _controls_slot == null or not is_instance_valid(_controls_slot):
		return
	for c in _controls_slot.get_children():
		_controls_slot.remove_child(c)
		c.queue_free()
	_build_controls_panel(_controls_slot)

# ------------------------------------------------------------------ editing helpers

func _label_selected(label: String) -> void:
	if _editor.selected_index() < 0:
		_editor.add_arrow()
	_editor.set_selected_label(label)
	AudioManager.sfx("click")
	_refresh_feedback([])

func _transform_selected(action: String) -> void:
	match action:
		"↺ 15°":
			_editor.rotate_selected(-15.0)
		"↻ 15°":
			_editor.rotate_selected(15.0)
		"Longer":
			_editor.scale_selected(1.2)
		"Shorter":
			_editor.scale_selected(0.83)
	AudioManager.sfx("click")

func _on_selection_changed(_i: int) -> void:
	_update_hud()

# ------------------------------------------------------------------ checking

## The forces that MUST be on the diagram, with the direction physics gives
## each one. For the bangka each card is checked as its own isolated object.
func _expectations() -> Array:
	match _task:
		Task.BOOK:
			return [
				{"label": "FN", "dir": DIRS["up"]},
				{"label": "Fg", "dir": DIRS["down"]},
			]
		Task.BANGKA:
			# Directions follow the Session 6 away-from-shore convention: the
			# student pushes the boat rightward, so the boat's push on the
			# student is LEFTWARD and vice versa. The boat floats: its upward
			# force is BUOYANCY (FB), not a contact normal force (FN).
			if _bangka_card == 0:
				return [
					{"label": "Fpush", "dir": DIRS["left"]},
					{"label": "FN", "dir": DIRS["up"]},
					{"label": "Fg", "dir": DIRS["down"]},
				]
			return [
				{"label": "Fpush", "dir": DIRS["right"]},
				{"label": "FB", "dir": DIRS["up"]},
				{"label": "Fg", "dir": DIRS["down"]},
			]
		Task.CHALLENGE:
			if _challenge_variant == 0:
				# A bag at rest on a desk: weight and the desk's normal force.
				return [
					{"label": "FN", "dir": DIRS["up"]},
					{"label": "Fg", "dir": DIRS["down"]},
				]
			return _cart_expectations()
		_:
			return _cart_expectations()

func _cart_expectations() -> Array:
	return [
		{"label": "Fpush", "dir": DIRS["right"]},
		{"label": "Ffriction", "dir": DIRS["left"]},
		{"label": "FN", "dir": DIRS["up"]},
		{"label": "Fg", "dir": DIRS["down"]},
	]

## Checks one diagram against the expectations and returns human feedback.
##
## Every message names exactly what to fix, which is the client's requirement:
## missing, misplaced, wrongly directed or wrongly labelled.
func _check_arrows(list: Array, expected: Array) -> Array:
	var problems: Array = []
	var by_label: Dictionary = {}
	for a in list:
		var d: Dictionary = a
		var label: String = str(d.get("label", "")).strip_edges()
		if not bool(d.get("attached", true)):
			problems.append("%s is not attached to the object — move its tail onto it." %
				(label if not label.is_empty() else "An arrow"))
		if label.is_empty():
			continue
		if not by_label.has(label):
			by_label[label] = []
		(by_label[label] as Array).append(d)
	var required_labels: Array = []
	for e in expected:
		required_labels.append(str((e as Dictionary)["label"]))
	for e in expected:
		var exp: Dictionary = e
		var label: String = str(exp["label"])
		if not by_label.has(label):
			problems.append("Missing %s." % label)
			continue
		var found: Array = by_label[label]
		if found.size() > 1:
			problems.append("%s is drawn %d times — one force, one arrow." % [
				label, found.size()])
		var d: Dictionary = found[0]
		var dir: Vector2 = d.get("dir", Vector2.ZERO)
		var want: Vector2 = exp["dir"]
		if dir.length_squared() < 0.01:
			problems.append("%s has no length — drag its tip out." % label)
		elif dir.dot(want) < DIR_DOT_MIN:
			problems.append("%s points %s; it should point %s." % [
				label, _dir_word(dir), _dir_word(want)])
		if float(d.get("length", 0.0)) < MIN_ARROW_PX:
			problems.append("%s is too short to read — make it longer." % label)
	# Extra labels are wrong here: a free-body diagram shows only real forces.
	for label in by_label.keys():
		if not required_labels.has(label):
			problems.append("%s does not act on this object in this situation — remove it." % label)
	# Equilibrium: FN and Fg must be equal in length.
	if required_labels.has("FN") and required_labels.has("Fg") \
			and by_label.has("FN") and by_label.has("Fg"):
		var ln: float = float((by_label["FN"] as Array)[0].get("length", 0.0))
		var lg: float = float((by_label["Fg"] as Array)[0].get("length", 0.0))
		if ln > 0.0 and lg > 0.0 and absf(ln - lg) / maxf(ln, lg) > EQUAL_TOLERANCE:
			problems.append("FN and Fg are not equal length: balanced forces must be equal and opposite.")
	# The floating bangka balances the same way: buoyancy FB against weight Fg.
	if required_labels.has("FB") and required_labels.has("Fg") \
			and by_label.has("FB") and by_label.has("Fg"):
		var lb: float = float((by_label["FB"] as Array)[0].get("length", 0.0))
		var lg2: float = float((by_label["Fg"] as Array)[0].get("length", 0.0))
		if lb > 0.0 and lg2 > 0.0 and absf(lb - lg2) / maxf(lb, lg2) > EQUAL_TOLERANCE:
			problems.append("FB and Fg are not equal length: a floating bangka's buoyancy must balance its weight.")
	return problems

func _dir_word(d: Vector2) -> String:
	if absf(d.x) >= absf(d.y):
		return "right" if d.x > 0.0 else "left"
	return "down" if d.y > 0.0 else "up"

func _on_check() -> void:
	AudioManager.sfx("click")
	var problems: Array = []
	if _task == Task.BANGKA:
		_bangka_arrows[_bangka_card] = _editor.arrows()
		problems = _check_arrows(_bangka_arrows[_bangka_card], _expectations())
		if problems.is_empty():
			_bangka_passed[_bangka_card] = true
		else:
			# A card that once passed and was then edited into an invalid
			# diagram must not keep counting as passed.
			_bangka_passed[_bangka_card] = false
		# The pair must be equal and opposite ACROSS the two cards.
		if _bangka_passed[0] and _bangka_passed[1]:
			var f_student: float = _push_length(_bangka_arrows[0])
			var f_boat: float = _push_length(_bangka_arrows[1])
			if f_student <= 0.0 or f_boat <= 0.0 \
					or absf(f_student - f_boat) / maxf(f_student, f_boat) > PAIR_TOLERANCE:
				problems.append("The two pushes must be the same size: the pair is equal and opposite.")
				_bangka_passed[0] = false
				_bangka_passed[1] = false
	else:
		problems = _check_arrows(_editor.arrows(), _expectations())
	_refresh_feedback(problems)
	_refresh_status()
	var complete_ok: bool = problems.is_empty()
	if _task == Task.BANGKA:
		# One card is half the answer. The activity is complete only when BOTH
		# isolated diagrams pass and the pair has been compared across them.
		complete_ok = complete_ok and _bangka_passed[0] and _bangka_passed[1]
	if complete_ok:
		AudioManager.sfx("correct")
		_set_status_text("Correct. The diagram matches the physics.", true)
		_reach_complete()
	elif problems.is_empty():
		# A single bangka card can be right while the other is still blank.
		AudioManager.sfx("correct")
		_set_status_text("This diagram is correct. Now check the other object's diagram.", true)
	else:
		AudioManager.sfx("wrong")
		_set_status_text("Not yet — fix the points above and check again.", false)

func _push_length(list: Array) -> float:
	for a in list:
		var d: Dictionary = a
		if str(d.get("label", "")) == "Fpush":
			return float(d.get("length", 0.0))
	return 0.0

func _refresh_feedback(problems: Array) -> void:
	if _feedback_label == null or not is_instance_valid(_feedback_label):
		return
	if problems.is_empty():
		_feedback_label.text = ""
		return
	var lines: Array[String] = []
	for p in problems:
		lines.append("• " + str(p))
	_feedback_label.text = "\n".join(lines)

func _set_status_text(text: String, ok: bool) -> void:
	if _status_label == null or not is_instance_valid(_status_label):
		return
	_status_label.text = text
	_status_label.add_theme_color_override("font_color",
		ThemeFactory.COLORS["green_700"] if ok else ThemeFactory.COLORS["coral_700"])

# ------------------------------------------------------------------ lifecycle

func _simulate(_delta: float) -> void:
	# This lab has no clock: the diagram is the experiment, and it is edited
	# while the lab is idle. The base class still owns pause/completion.
	pass

func _update_hud() -> void:
	if _hud_chips.size() < 3:
		return
	if is_instance_valid(_editor):
		var n: int = _editor.arrows().size()
		_hud_chips[0].text = "arrows: %d" % n
		var sel: int = _editor.selected_index()
		_hud_chips[1].text = "selected: %s" % ("none" if sel < 0 else str(sel + 1))
	if state == LabState.COMPLETE:
		_hud_chips[2].text = "check: PASS"
	elif _task == Task.BANGKA and (_bangka_passed[0] or _bangka_passed[1]):
		_hud_chips[2].text = "check: %d/2" % (int(_bangka_passed[0]) + int(_bangka_passed[1]))
	else:
		_hud_chips[2].text = "check: —"

func _on_play() -> void:
	# CHECK is the experiment's action here; the transport's START runs the same
	# check so the shared completion flow still has a start.
	if state == LabState.IDLE:
		start_lab()
	_on_check()
	# This lab has no clock: after the check the editor must stay usable, so
	# hand control back instead of sitting in RUNNING with the plate disabled -
	# which is what made CHECK unreachable after RESTART or TRY AGAIN.
	if state == LabState.RUNNING:
		_set_state(LabState.IDLE)

func _on_reset() -> void:
	super._on_reset()

func _reset_sim() -> void:
	# A reset while the comparison is open must put the editor back, or the
	# reset activity is invisible underneath the stale overlay.
	if is_instance_valid(_compare) and _compare.visible:
		_compare.visible = false
		if is_instance_valid(_editor):
			_editor.visible = true
	_bangka_arrows = [[], []]
	_bangka_passed = [false, false]
	if is_instance_valid(_editor):
		_editor.clear_arrows()
	_refresh_feedback([])
	if _status_label != null and is_instance_valid(_status_label):
		_status_label.text = ""
	_apply_task()

func _mark_complete() -> void:
	GameState.complete_simulation("third")

func sim_analysis_enabled() -> bool:
	return false
