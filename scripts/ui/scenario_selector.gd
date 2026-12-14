extends VBoxContainer
class_name ScenarioSelector

## Reusable scenario picker, presented as selectable cards.
##
## The learner picks WHICH experiment is on the stage, so the picker has to read
## as a list of situations rather than as a row of buttons. Each entry is a card:
##
##   - the scenario's own title, in a size that survives a phone screen;
##   - one short line of context when the caller supplies it;
##   - an obvious SELECTED state (accent fill, white title, a tick) so the open
##     experiment is never a guess;
##   - a 44 px+ touch target for the whole card, not for the text inside it.
##
## Data shape (one entry per scenario). Only `name`/`title` is required:
##   { "id": String, "name": String, "title": String (alias for name),
##     "note"/"subtitle"/"blurb"/"summary"/"place": String (optional),
##     "teaching_point": String (optional, empty in the shipped content) }
##
## The component never interprets the context line and commits to no curriculum
## content: whatever the caller passes is what the card shows.
##
## It stays a `VBoxContainer` so it sizes itself to its cards. A plain Control
## with an anchored child lays its children out at the child's own coordinates
## and OVERFLOWS into whatever follows it in the panel.

signal scenario_selected(index: int)

## Minimum card height. Comfortably above the shared 44 px touch floor.
const CARD_MIN_H := 52.0

var _presets: Array = []
var _selected: int = -1
var _buttons: Array[Button] = []
var _cards: Array[PanelContainer] = []
var _titles: Array[Label] = []
var _notes: Array[Label] = []
var _ticks: Array[Label] = []
## Number of selector columns. `1` is the readable default; `2` lets a long
## laboratory list fit beside its force controls.
var columns: int = 1

## Layout scale. Read from the OS window rather than from this node's viewport,
## because `set_presets()` is normally called BEFORE the selector is added to
## the tree, and a control outside the tree has no viewport rect to ask.
## The result is floored at 0.75 so a short frame never produces tiny cards.
func _k() -> float:
	var height: int = DisplayServer.window_get_size().y
	if height <= 0:
		height = 720
	return clampf(float(height) / 720.0, 0.75, 1.0)

## Builds the cards from a list of preset dictionaries.
func set_presets(presets: Array) -> void:
	_presets = presets.duplicate(true)
	_rebuild()

func _rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_buttons.clear()
	_cards.clear()
	_titles.clear()
	_notes.clear()
	_ticks.clear()
	if _presets.is_empty():
		return
	var k: float = _k()
	add_theme_constant_override("separation", int(round(6.0 * k)))
	var target: Control = self
	if columns > 1:
		var grid := GridContainer.new()
		grid.name = "ScenarioGrid"
		grid.columns = columns
		grid.add_theme_constant_override("h_separation", int(round(6.0 * k)))
		grid.add_theme_constant_override("v_separation", int(round(6.0 * k)))
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(grid)
		target = grid
	for i in _presets.size():
		_add_card(target, i)
	_paint_selection()

## One selectable card. A transparent Button covers the whole card, so the
## target is the card and not the words on it; the text sits in a container
## that ignores the pointer, so the press always reaches that Button.
func _add_card(parent: Control, index: int) -> void:
	var k: float = _k()
	# On a short landscape frame every option still has to be visible at once,
	# so the context line is cut to ONE line instead of being dropped. Dropping
	# it left a card that says "Cycling Playground" and nothing about what the
	# learner would do in it.
	var compact: bool = k < 0.85
	var preset: Dictionary = _presets[index] as Dictionary
	var title_text: String = _title_of(preset, index)
	var note_text: String = _note_of(preset)

	var card := PanelContainer.new()
	card.name = "ScenarioCard%d" % index
	# The whole card is the tap target, and a PanelContainer gives its children
	# the CONTENT rect - the card height minus its vertical padding. The padding
	# is added back so the pressable area itself clears the 44 px touch floor.
	var vpad: int = 2 * int(round(7.0 * k))
	card.custom_minimum_size = Vector2(0.0,
		maxf(44.0 + vpad, CARD_MIN_H * k + vpad))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(card)

	var overlay := Button.new()
	overlay.name = "Choose"
	overlay.flat = true
	overlay.focus_mode = Control.FOCUS_ALL
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.tooltip_text = title_text if note_text.is_empty() \
		else "%s - %s" % [title_text, note_text]
	var empty := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		overlay.add_theme_stylebox_override(state, empty)
	overlay.pressed.connect(_on_pressed.bind(index))
	card.add_child(overlay)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", int(round(1.0 * k)))
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(body)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", int(round(4.0 * k)))
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(head)

	# A floor of 13 px, not 12: in the narrow playground pane the title wraps,
	# and the smallest size made a three-line title read as a paragraph. Three
	# lines is the cap, so a long title cannot make the card tower.
	var title := UIKit.label(title_text, maxi(13, int(round(15.0 * k))),
		AdventureHud.NAVY, &"extrabold")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = 3
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(title)

	var tick := UIKit.label("✓", maxi(13, int(round(15.0 * k))),
		ThemeFactory.COLORS["white"], &"black")
	tick.visible = false
	tick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(tick)

	var note: Label = null
	if not note_text.is_empty():
		# 12 px floor, not 10: this is the line that explains the scenario, so
		# it has to be read, not squinted at. Two lines is the cap and a longer
		# note ends in an ellipsis, which keeps one card from growing taller
		# than the ones beside it.
		note = UIKit.label(note_text, maxi(12, int(round(12.0 * k))),
			ThemeFactory.COLORS["text_muted"], &"regular")
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.max_lines_visible = 1 if compact else 2
		note.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body.add_child(note)

	card.add_theme_stylebox_override("panel", _card_style(false, k))
	_buttons.append(overlay)
	_cards.append(card)
	_titles.append(title)
	_notes.append(note)
	_ticks.append(tick)

## The two card faces. Idle is a parchment card with a gold rim; selected is
## the law-agnostic accent fill with white type, so it reads as "this one is
## open" from across the room rather than as a disabled control.
func _card_style(selected: bool, k: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["blue_600"] if selected else Color("FFF8E8")
	sb.set_corner_radius_all(int(round(8.0 * k)))
	sb.content_margin_left = int(round(9.0 * k))
	sb.content_margin_right = int(round(9.0 * k))
	sb.content_margin_top = int(round(7.0 * k))
	sb.content_margin_bottom = int(round(7.0 * k))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = AdventureHud.GOLD_DEEP if selected \
		else Color("E0C179")
	ThemeFactory.apply_shadow(sb, "flat" if selected else "raised", 0.10)
	return sb

func _title_of(preset: Dictionary, index: int) -> String:
	for key in ["title", "name"]:
		var value: String = str(preset.get(key, "")).strip_edges()
		if not value.is_empty():
			return value
	return "Scenario %d" % (index + 1)

func _note_of(preset: Dictionary) -> String:
	for key in ["note", "subtitle", "blurb", "summary", "place", "teaching_point"]:
		var value: String = str(preset.get(key, "")).strip_edges()
		if not value.is_empty():
			return value
	return ""

## Marks an entry as selected without emitting `scenario_selected`. The host
## that supplies an initial selection (every laboratory opens on one scenario)
## uses this so the list agrees with the experiment actually on screen.
func select_index(index: int) -> void:
	_selected = index
	_paint_selection()

func _paint_selection() -> void:
	var k: float = _k()
	for i in _cards.size():
		var chosen: bool = i == _selected
		_cards[i].add_theme_stylebox_override("panel", _card_style(chosen, k))
		_titles[i].add_theme_color_override("font_color",
			ThemeFactory.COLORS["white"] if chosen else AdventureHud.NAVY)
		if _notes[i] != null:
			_notes[i].add_theme_color_override("font_color",
				ThemeFactory.COLORS["blue_100"] if chosen
				else ThemeFactory.COLORS["text_muted"])
		_ticks[i].visible = chosen

func _on_pressed(index: int) -> void:
	if index < 0 or index >= _cards.size():
		return
	# A press on the scenario that is already open is not a change of scenario.
	# Emitting again would re-seed the experiment the learner is watching.
	if index == _selected:
		AudioManager.sfx("click")
		return
	AudioManager.sfx("select")
	select_index(index)
	scenario_selected.emit(index)

## Currently selected index, or -1 if none.
func selected_index() -> int:
	return _selected

## The selected preset dictionary, or {} if none.
func selected_preset() -> Dictionary:
	if _selected < 0 or _selected >= _presets.size():
		return {}
	return _presets[_selected] as Dictionary
