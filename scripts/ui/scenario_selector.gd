extends VBoxContainer
class_name ScenarioSelector

## Reusable scenario selector (WP-10).
##
## A list of named scenario presets. The caller supplies the list of
## presets (each a Dictionary with at least "name"); selection emits
## `scenario_selected(index)`. The presets' *content* (what the learner should
## notice) is supplied by the caller / by Educ; this component only provides
## the mechanism and the data shape, so it commits to no rendering technology
## and no curriculum content.
##
## Data shape (one entry per scenario):
##   { "id": String, "name": String, "teaching_point": String (optional) }
##
## Selection is by index; the component never interprets the teaching point.
##
## It is a `VBoxContainer` rather than a plain `Control` so that it sizes
## itself to its buttons: a plain Control with an anchored child lays its
## children out at the child's own coordinates and OVERFLOWS into whatever
## follows it in the panel - which is exactly what the layout audit caught.

## The minimum height of a scenario button, px. The shared touch minimum, so
## the control is reachable with a thumb on a phone.
const BUTTON_MIN_H := 44.0

signal scenario_selected(index: int)

var _presets: Array = []
var _selected: int = -1
var _buttons: Array[Button] = []
## Number of selector columns. `1` preserves the original vertical list; `2`
## lets long laboratory lists fit beside their force controls without a
## scrollbar.
var columns: int = 1

## Builds the selector from a list of preset dictionaries.
func set_presets(presets: Array) -> void:
	_presets = presets.duplicate(true)
	_rebuild()

func _rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_buttons.clear()
	if _presets.is_empty():
		return
	add_theme_constant_override("separation", 4)
	var target: Control = self
	if columns > 1:
		var grid := GridContainer.new()
		grid.name = "ScenarioGrid"
		grid.columns = columns
		grid.add_theme_constant_override("h_separation", 4)
		grid.add_theme_constant_override("v_separation", 4)
		grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(grid)
		target = grid
	for i in _presets.size():
		var p: Dictionary = _presets[i] as Dictionary
		var name: String = str(p.get("name", "Scenario %d" % (i + 1)))
		var b := Button.new()
		b.text = name
		if columns > 1:
			b.tooltip_text = name
			b.clip_text = true
			b.autowrap_mode = TextServer.AUTOWRAP_OFF
		else:
			b.autowrap_mode = TextServer.AUTOWRAP_WORD
		b.custom_minimum_size = Vector2(0.0, BUTTON_MIN_H)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size",
			maxi(8, int(round(9.0 * TextScale.factor()))) if columns > 1 else 13)
		# The selected entry is shown `disabled` so it cannot be re-pressed;
		# without an override the theme greys it out and the learner cannot
		# tell the current experiment from the others. The disabled state is
		# therefore painted as a deliberate "SELECTED" chip in the accent blue.
		var sel := StyleBoxFlat.new()
		sel.bg_color = ThemeFactory.COLORS["blue_600"]
		sel.set_corner_radius_all(6)
		sel.content_margin_left = 10.0
		sel.content_margin_right = 10.0
		sel.content_margin_top = 6.0
		sel.content_margin_bottom = 6.0
		b.add_theme_stylebox_override("disabled", sel)
		b.add_theme_color_override("font_disabled_color", ThemeFactory.COLORS["white"])
		b.pressed.connect(_on_pressed.bind(i))
		target.add_child(b)
		_buttons.append(b)
	if _selected >= 0 and _selected < _buttons.size():
		_buttons[_selected].disabled = true

## Marks an entry as selected without emitting `scenario_selected`. The host
## that supplies an initial selection (the playground opens on a preset) uses
## this so the list agrees with the experiment actually on screen.
func select_index(index: int) -> void:
	if index < 0 or index >= _buttons.size():
		return
	_selected = index
	for i in _buttons.size():
		_buttons[i].disabled = (i == _selected)

func _on_pressed(index: int) -> void:
	if index < 0 or index >= _buttons.size():
		return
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
