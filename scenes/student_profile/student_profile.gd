extends Control

## STUDENT PROFILE
##
## The Settings editor for the local student identity. It is opened from the
## full-width profile card at the top of Settings and is the only place a learner
## can change their name, grade, section or avatar after onboarding.
##
## Composition, in the same light world and paper-card language as Settings:
##
##   - shared game header with Back and the title
##   - a hero card: large circular avatar, name, grade/section, EDIT PROFILE
##   - Student Information: full name, a six-plate grade selector, section
##   - Avatar Selection: a centred grid of all bundled characters
##   - SAVE CHANGES / CANCEL, and a separate RESET PROFILE
##
## ## Working copy
##
## Nothing here writes until SAVE CHANGES is pressed. The inputs, the chosen
## grade and the highlighted avatar are a working copy; `GameState.update_profile`
## is called once, on confirm, and the profile file is replaced atomically. Back
## and CANCEL ask before discarding edits, so the "save only on confirm" rule is
## visible to the learner rather than hidden in the implementation.

## Grid columns: eight is the widest that still fits all five supported widths
## (the narrowest is 800x480), and 32 avatars divide evenly into four rows.
const AVATAR_COLUMNS := 8

var _scroll: ScrollContainer
var _name_input: LineEdit
var _section_input: LineEdit
var _grade_buttons: Dictionary = {}
var _avatar_buttons: Dictionary = {}
var _avatar_checks: Dictionary = {}
var _hero_avatar: TextureRect
var _hero_name: Label
var _hero_meta: Label
var _error_label: Label
var _saved_label: Label
var _form_card: Control
var _selected_grade: String = ProfileStore.DEFAULT_GRADE
var _selected_avatar: String = ProfileStore.DEFAULT_AVATAR
var _dirty: bool = false
var _saving: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build()
	if not get_viewport().size_changed.is_connected(_on_viewport_resized):
		get_viewport().size_changed.connect(_on_viewport_resized)

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

func _has_profile() -> bool:
	return GameState.has_profile and not GameState.student_name.strip_edges().is_empty()

func _build() -> void:
	var sz: Vector2 = get_viewport_rect().size
	var k: float = _k()

	_dirty = false
	_saving = false
	_grade_buttons.clear()
	_avatar_buttons.clear()
	_avatar_checks.clear()

	_selected_grade = ProfileStore.normalize_grade(GameState.student_grade)
	_selected_avatar = GameState.student_avatar
	if not ProfileStore.is_valid_avatar(_selected_avatar):
		_selected_avatar = ProfileStore.DEFAULT_AVATAR

	var page := RefUI.peach_page(k)
	add_child(page[0])
	var root: VBoxContainer = page[2]
	_scroll = page[1] as ScrollContainer
	root.add_theme_constant_override("separation", int(maxf(9.0, 14.0 * k)))

	root.add_child(RefUI.game_header(Localization.t("student_profile"),
		"back", k, false, true, Color(1, 1, 1, 1), _on_back))

	root.add_child(_hero_card(k))

	# Wide landscape gets the form and the avatar grid side by side: at 1280x720
	# the whole editor then fits without scrolling. Phone widths stack them, so
	# neither card is squeezed into a column too narrow for its inputs.
	var wide: bool = sz.x >= 1000.0
	var body: Container = HBoxContainer.new() if wide else VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", int(maxf(10.0, 14.0 * k)))
	root.add_child(body)

	_form_card = _build_form_card(k)
	if wide:
		_form_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_form_card.size_flags_stretch_ratio = 1.0
	body.add_child(_form_card)

	var avatars := _avatar_card(k)
	if wide:
		avatars.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		avatars.size_flags_stretch_ratio = 1.15
	body.add_child(avatars)

	# Entrance is deliberately short: this is a utility screen reached from
	# Settings, not a new chapter.
	root.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(root, "modulate:a", 1.0, 0.18)

# ---------------------------------------------------------------- cards

func _card(k: float) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(ThemeFactory.radius("lg") + 2)
	sb.content_margin_left = int(maxf(14.0, 20.0 * k))
	sb.content_margin_right = int(maxf(14.0, 20.0 * k))
	sb.content_margin_top = int(maxf(12.0, 16.0 * k))
	sb.content_margin_bottom = int(maxf(12.0, 16.0 * k))
	sb.border_width_left = ThemeFactory.stroke("hairline")
	sb.border_width_right = ThemeFactory.stroke("hairline")
	sb.border_width_top = ThemeFactory.stroke("hairline")
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = ThemeFactory.COLORS["paper_border"]
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p

func _hero_card(k: float) -> PanelContainer:
	var p := _card(k)
	p.set_meta("profile_hero", true)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(12.0, 18.0 * k)))
	p.add_child(row)

	# The ring is a Panel with a circular border; the texture sits inside it with
	# a small inset. The avatar PNGs are already circular, but the ring makes the
	# "this is your face" control read as a deliberate disc rather than a square
	# image that happens to be transparent at the corners.
	var side: float = maxf(78.0, 112.0 * k)
	var ring := Panel.new()
	ring.custom_minimum_size = Vector2(side, side)
	ring.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rsb := StyleBoxFlat.new()
	rsb.bg_color = ThemeFactory.COLORS["white"]
	rsb.set_corner_radius_all(int(side * 0.5))
	rsb.border_width_left = maxi(2, int(3 * k))
	rsb.border_width_right = maxi(2, int(3 * k))
	rsb.border_width_top = maxi(2, int(3 * k))
	rsb.border_width_bottom = maxi(2, int(3 * k))
	rsb.border_color = ThemeFactory.COLORS["blue_600"]
	ThemeFactory.apply_shadow(rsb, "raised", 0.14)
	ring.add_theme_stylebox_override("panel", rsb)
	row.add_child(ring)

	_hero_avatar = TextureRect.new()
	_hero_avatar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var inset: int = maxi(3, int(4 * k))
	_hero_avatar.offset_left = inset
	_hero_avatar.offset_top = inset
	_hero_avatar.offset_right = -inset
	_hero_avatar.offset_bottom = -inset
	_hero_avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hero_avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_hero_avatar.texture = ProfileStore.avatar_texture(_selected_avatar)
	_hero_avatar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ring.add_child(_hero_avatar)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override("separation", int(2 * k))
	row.add_child(col)

	_hero_name = UIKit.label(
		GameState.student_name if _has_profile()
		else Localization.t("profile_not_set"),
		maxi(20, int(27 * k)), ThemeFactory.COLORS["text_dark"], &"black")
	_hero_name.clip_text = true
	_hero_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_hero_name)

	_hero_meta = UIKit.label(_meta_text(), maxi(11, ThemeFactory.fs("body", k)),
		ThemeFactory.COLORS["text_muted"], &"regular")
	_hero_meta.clip_text = true
	_hero_meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_hero_meta)

	var edit := GameButtons.primary(
		Localization.t("edit_profile") if _has_profile()
		else Localization.t("set_up_profile"), k * 0.92)
	edit.custom_minimum_size = Vector2(maxf(150.0, 180.0 * k),
		maxf(ThemeFactory.TOUCH_MIN, 48.0 * k))
	edit.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	edit.set_meta("goto", "profile_form")
	edit.pressed.connect(_on_edit_pressed)
	col.add_child(edit)
	return p

func _meta_text() -> String:
	if not _has_profile():
		return Localization.t("profile_card_desc")
	var section: String = GameState.student_section.strip_edges()
	if section.is_empty():
		return GameState.student_grade
	return "%s  ·  %s" % [GameState.student_grade, section]

# ---------------------------------------------------------------- form

func _build_form_card(k: float) -> PanelContainer:
	var p := _card(k)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(5.0, 8.0 * k)))
	p.add_child(vb)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	vb.add_child(head)
	head.add_child(_icon("settings", k))
	head.add_child(UIKit.label(Localization.t("profile_details"), int(16 * k),
		ThemeFactory.COLORS["text_dark"], &"bold"))
	vb.add_child(_field_label(Localization.t("full_name"), k))
	_name_input = RefUI.input_plate(Localization.t("profile_name_placeholder"), k)
	_name_input.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_name_input.max_length = ProfileStore.MAX_NAME_LENGTH
	_name_input.text = GameState.student_name
	_name_input.text_changed.connect(_on_text_changed)
	_name_input.text_submitted.connect(func(_t: String) -> void:
		_section_input.grab_focus())
	vb.add_child(_name_input)

	vb.add_child(_field_label(Localization.t("grade_level"), k))
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", int(5 * k))
	grid.add_theme_constant_override("v_separation", int(5 * k))
	vb.add_child(grid)
	for grade in ProfileStore.GRADES:
		var b := RefUI.plate(grade, k * 0.9)
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 40.0 * k))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.set_meta("grade", grade)
		b.pressed.connect(_on_grade_pressed.bind(grade))
		grid.add_child(b)
		_grade_buttons[grade] = b

	vb.add_child(_field_label(Localization.t("section"), k))
	_section_input = RefUI.input_plate(Localization.t("profile_section_placeholder"), k)
	_section_input.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_section_input.max_length = ProfileStore.MAX_SECTION_LENGTH
	_section_input.text = GameState.student_section
	_section_input.text_changed.connect(_on_text_changed)
	_section_input.text_submitted.connect(func(_t: String) -> void: _on_save())
	vb.add_child(_section_input)

	_error_label = UIKit.label("", maxi(11, ThemeFactory.fs("label", k)),
		ThemeFactory.COLORS["coral_700"], &"bold")
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.visible = false
	vb.add_child(_error_label)

	_saved_label = UIKit.label(Localization.t("profile_saved"),
		maxi(11, ThemeFactory.fs("label", k)),
		ThemeFactory.COLORS["success_700"], &"bold")
	_saved_label.visible = false
	vb.add_child(_saved_label)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", int(8 * k))
	vb.add_child(actions)

	var save := GameButtons.primary(Localization.t("save_changes"), k)
	save.custom_minimum_size = Vector2(0, maxf(44.0, 50.0 * k))
	save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save.set_meta("goto", "profile_save")
	save.pressed.connect(_on_save)
	actions.add_child(save)

	var cancel := GameButtons.secondary(Localization.t("cancel"), k)
	cancel.custom_minimum_size = Vector2(0, maxf(44.0, 50.0 * k))
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.pressed.connect(_on_cancel)
	actions.add_child(cancel)

	var privacy := UIKit.label(Localization.t("profile_privacy"),
		maxi(10, ThemeFactory.fs("small", k)),
		ThemeFactory.COLORS["text_muted"], &"regular")
	privacy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(privacy)

	# RESET is separated from the everyday actions by a rule, because it removes
	# data rather than changing it. It is absent when there is nothing to reset.
	if _has_profile():
		var rule := ColorRect.new()
		rule.color = ThemeFactory.COLORS["paper_border"]
		rule.custom_minimum_size = Vector2(0, 1)
		vb.add_child(rule)
		var reset := RefUI.plate(Localization.t("reset_profile"), k * 0.9)
		_paint(reset, ThemeFactory.COLORS["coral_500"], ThemeFactory.COLORS["white"])
		reset.custom_minimum_size = Vector2(0,
			maxf(ThemeFactory.TOUCH_MIN, 44.0 * k))
		reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		reset.set_meta("goto", "profile_reset")
		reset.pressed.connect(_on_reset)
		vb.add_child(reset)

	_refresh_grade_buttons()
	# Focus movement is the other half of the keyboard story: `follow_focus` on
	# the page's ScrollContainer brings each field into view as it takes focus.
	for f in [_name_input, _section_input]:
		(f as LineEdit).focus_entered.connect(_on_field_focus)
	return p

func _field_label(text: String, k: float) -> Label:
	var l := UIKit.label(text, maxi(11, ThemeFactory.fs("label", k)),
		ThemeFactory.COLORS["blue_700"], &"bold")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	return l

func _icon(kind: String, k: float) -> Control:
	var icon: Control = load("res://scripts/ui/game_icon.gd").new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set("kind", kind)
	icon.set("tint", ThemeFactory.COLORS["blue_600"])
	# The glyph beside a field has to be RECOGNISABLE. At 22 * k it was
	# 14 px on the smallest phone, which is a smudge rather than an icon.
	var side: float = maxf(24.0, 28.0 * k)
	icon.custom_minimum_size = Vector2(side, side)
	icon.size = Vector2(side, side)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return icon

# ---------------------------------------------------------------- avatars

func _avatar_card(k: float) -> PanelContainer:
	var p := _card(k)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	p.add_child(vb)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	vb.add_child(head)
	head.add_child(_icon("star", k))
	head.add_child(UIKit.label(Localization.t("choose_avatar"), int(16 * k),
		ThemeFactory.COLORS["text_dark"], &"bold"))

	var hold := CenterContainer.new()
	hold.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_child(hold)
	var grid := GridContainer.new()
	grid.columns = AVATAR_COLUMNS
	grid.add_theme_constant_override("h_separation", int(6 * k))
	grid.add_theme_constant_override("v_separation", int(6 * k))
	hold.add_child(grid)

	var cell: float = maxf(46.0, 62.0 * k)
	for avatar_id in ProfileStore.avatar_ids():
		grid.add_child(_avatar_button(avatar_id, cell, k))
	_refresh_avatar_selection()
	return p

func _avatar_button(avatar_id: String, cell: float, k: float) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(cell, cell)
	b.icon = ProfileStore.avatar_texture(avatar_id)
	b.expand_icon = true
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_constant_override("icon_max_width", int(cell - maxf(8.0, 10.0 * k)))
	b.focus_mode = Control.FOCUS_ALL
	b.tooltip_text = avatar_id
	b.set_meta("avatar_id", avatar_id)
	b.pressed.connect(_on_avatar_pressed.bind(avatar_id))
	_avatar_buttons[avatar_id] = b

	var check := PanelContainer.new()
	var csb := StyleBoxFlat.new()
	csb.bg_color = ThemeFactory.COLORS["blue_600"]
	csb.set_corner_radius_all(9)
	check.add_theme_stylebox_override("panel", csb)
	check.custom_minimum_size = Vector2(18, 18)
	check.anchor_left = 1.0
	check.anchor_right = 1.0
	check.offset_left = -22
	check.offset_right = -4
	check.offset_top = 4
	check.offset_bottom = 22
	check.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	check.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tick := UIKit.label("✓", 11, ThemeFactory.COLORS["white"], &"black")
	tick.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tick.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tick.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	check.add_child(tick)
	check.visible = false
	b.add_child(check)
	_avatar_checks[avatar_id] = check

	_style_avatar_button(b, avatar_id == _selected_avatar, cell)
	return b

func _style_avatar_button(b: Button, selected: bool, cell: float) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["white"]
	sb.set_corner_radius_all(int(cell * 0.5))
	var w: int = maxi(2, int(3.0 * _k())) if selected else ThemeFactory.stroke("hairline")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = ThemeFactory.COLORS["blue_600"] if selected \
		else ThemeFactory.COLORS["paper_border"]
	sb.content_margin_left = 2
	sb.content_margin_right = 2
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	if selected:
		ThemeFactory.apply_shadow(sb, "raised", 0.18)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.border_color = ThemeFactory.COLORS["blue_500"]
	b.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate()
	pressed.bg_color = ThemeFactory.COLORS["peach_500"]
	b.add_theme_stylebox_override("pressed", pressed)
	var focus := sb.duplicate()
	focus.border_color = ThemeFactory.COLORS["cyan_500"]
	b.add_theme_stylebox_override("focus", focus)

func _refresh_avatar_selection() -> void:
	var cell: float = maxf(46.0, 62.0 * _k())
	for avatar_id in _avatar_buttons:
		var b: Button = _avatar_buttons[avatar_id]
		if not is_instance_valid(b):
			continue
		_style_avatar_button(b, avatar_id == _selected_avatar, cell)
		var check: Control = _avatar_checks.get(avatar_id, null)
		if check != null and is_instance_valid(check):
			check.visible = avatar_id == _selected_avatar

func _refresh_grade_buttons() -> void:
	for grade in _grade_buttons:
		var b: Button = _grade_buttons[grade]
		if not is_instance_valid(b):
			continue
		if str(grade) == _selected_grade:
			_paint(b, ThemeFactory.COLORS["blue_600"], ThemeFactory.COLORS["white"])
		else:
			_paint(b, ThemeFactory.COLORS["white"], ThemeFactory.COLORS["text_dark"])

# ---------------------------------------------------------------- events

func _on_text_changed(_text: String) -> void:
	_dirty = true
	_error_label.visible = false
	_saved_label.visible = false
	if is_instance_valid(_hero_name):
		_hero_name.text = _name_input.text.strip_edges() \
			if not _name_input.text.strip_edges().is_empty() \
			else Localization.t("profile_not_set")
	if is_instance_valid(_hero_meta):
		_hero_meta.text = _working_meta_text()

func _on_grade_pressed(grade: String) -> void:
	AudioManager.sfx("select")
	_selected_grade = ProfileStore.normalize_grade(grade)
	_dirty = true
	_error_label.visible = false
	_saved_label.visible = false
	_refresh_grade_buttons()
	if is_instance_valid(_hero_meta):
		_hero_meta.text = _working_meta_text()

## The hero's subtitle while editing, so the preview matches the working copy
## rather than the last saved profile.
func _working_meta_text() -> String:
	var section: String = GameState.student_section
	if is_instance_valid(_section_input):
		section = _section_input.text.strip_edges()
	if section.is_empty():
		return _selected_grade
	return "%s  ·  %s" % [_selected_grade, section]

func _on_avatar_pressed(avatar_id: String) -> void:
	AudioManager.sfx("select")
	_selected_avatar = avatar_id if ProfileStore.is_valid_avatar(avatar_id) \
		else ProfileStore.DEFAULT_AVATAR
	_dirty = true
	_error_label.visible = false
	_saved_label.visible = false
	_refresh_avatar_selection()
	if is_instance_valid(_hero_avatar):
		_hero_avatar.texture = ProfileStore.avatar_texture(_selected_avatar)

func _on_edit_pressed() -> void:
	AudioManager.sfx("click")
	_name_input.grab_focus()
	if is_instance_valid(_scroll) and is_instance_valid(_form_card):
		await get_tree().process_frame
		if is_instance_valid(_scroll) and is_instance_valid(_form_card):
			_scroll.ensure_control_visible(_form_card)

func _on_save() -> void:
	if _saving:
		return
	var name: String = _name_input.text.strip_edges()
	var section: String = _section_input.text.strip_edges()
	if name.is_empty():
		_fail(_name_input, Localization.t("enter_name"))
		return
	if section.is_empty():
		_fail(_section_input, Localization.t("select_section"))
		return
	_saving = true
	var ok: bool = GameState.update_profile(name, _selected_grade, section,
		_selected_avatar)
	_saving = false
	if not ok:
		_error_label.text = Localization.t("profile_save_failed")
		_error_label.visible = true
		AudioManager.sfx("error")
		return
	_dirty = false
	_name_input.text = GameState.student_name
	_section_input.text = GameState.student_section
	_refresh_hero_identity()
	_saved_label.visible = true
	AudioManager.sfx("confirm")
	# Confirmations fade rather than switching the layout around: the learner may
	# want to keep editing, and a routed "saved!" screen would take that away.
	var tw := create_tween()
	tw.tween_interval(2.2)
	tw.tween_property(_saved_label, "modulate:a", 0.0, 0.35)
	tw.tween_callback(func() -> void:
		if is_instance_valid(_saved_label):
			_saved_label.visible = false
			_saved_label.modulate.a = 1.0)

func _refresh_hero_identity() -> void:
	if is_instance_valid(_hero_name):
		_hero_name.text = GameState.student_name
	if is_instance_valid(_hero_meta):
		_hero_meta.text = _meta_text()
	if is_instance_valid(_hero_avatar):
		_hero_avatar.texture = ProfileStore.avatar_texture(GameState.student_avatar)

func _fail(field: LineEdit, message: String) -> void:
	_error_label.text = message
	_error_label.visible = true
	_saved_label.visible = false
	RefUI.input_plate_neutral(_name_input, _k())
	RefUI.input_plate_neutral(_section_input, _k())
	RefUI.input_plate_invalid(field, _k())
	Motion.shake(field, 7.0, 0.30)
	AudioManager.sfx("error")
	field.grab_focus()

func _on_cancel() -> void:
	AudioManager.sfx("back")
	_request_leave()

func _on_back() -> void:
	AudioManager.sfx("back")
	_request_leave()

## Android Back mirrors the header arrow, including the discard prompt. Returning
## false lets the Router walk to Settings when there is nothing unsaved.
func handle_android_back() -> bool:
	if not _dirty:
		return false
	_request_leave()
	return true

## Back and CANCEL both land here. An untouched form leaves immediately; a form
## with edits asks first, because "save only on confirm" also means a learner
## should not lose a name they just typed by grazing the Back arrow.
func _request_leave() -> void:
	if not _dirty:
		Router.go_back("slide")
		return
	var popup := Popups.confirm_dialog(
		Localization.t("discard_changes_title"),
		Localization.t("discard_changes_desc"),
		Localization.t("discard"),
		func() -> void:
			AudioManager.sfx("click")
			Router.go_back("slide"),
		Localization.t("cancel"),
		"back",
		"blue"
	)
	popup.set_meta("profile_discard", true)
	Router.show_popup(popup)

func _on_reset() -> void:
	AudioManager.sfx("click")
	var popup := Popups.confirm_dialog(
		Localization.t("confirm_reset_profile"),
		Localization.t("confirm_reset_profile_desc"),
		Localization.t("reset_profile"),
		func() -> void:
			AudioManager.sfx("reset")
			GameState.reset_profile()
			_rebuild(),
		Localization.t("cancel"),
		"reset",
		"coral"
	)
	popup.set_meta("profile_reset", true)
	Router.show_popup(popup)

# ---------------------------------------------------------------- layout

func _on_field_focus() -> void:
	_on_viewport_resized.call_deferred()

func _on_viewport_resized() -> void:
	if not is_inside_tree() or not is_instance_valid(_scroll):
		return
	var focused := get_viewport().gui_get_focus_owner()
	if focused is LineEdit and focused.is_inside_tree():
		_scroll.ensure_control_visible(focused as Control)

func _rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_build()

# ---------------------------------------------------------------- painting

## The same flat plate skin Settings uses for its selected segmented controls.
func _paint(b: Button, bg: Color, fg: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["blue_600"] if bg != ThemeFactory.COLORS["white"] \
		else ThemeFactory.COLORS["charcoal_500"]
	b.add_theme_stylebox_override("normal", sb)
	var h := sb.duplicate()
	h.bg_color = bg.lightened(0.10)
	b.add_theme_stylebox_override("hover", h)
	var pr := sb.duplicate()
	pr.bg_color = bg.darkened(0.12)
	b.add_theme_stylebox_override("pressed", pr)
	for st in ["font_color", "font_color_hover", "font_color_pressed"]:
		b.add_theme_color_override(st, fg)
