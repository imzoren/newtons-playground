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
##   - Student Information: full name, a three-by-two grade selector, section
##   - Avatar Selection: a centred grid of all bundled characters
##   - SAVE CHANGES / CANCEL, and a separate RESET PROFILE
##
## Every surface, plate and field here is built from the same pieces Settings
## and the Learning Hub use: `LearningHubWorld` for the sky, `AdventurePanel`
## for the ribbon cards, `AdventureHud` for the header and `GameButtons` for
## the actions. Nothing on this screen invents a colour of its own.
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

	# Adventure scaffold: the learning-hub world and floating HUD plates every
	# modern screen uses, replacing the retired pale RefUI page. The scroll
	# structure, form, avatar grid and save behaviour below are unchanged;
	# Back still routes through _on_back's discard-confirmation.
	var world := LearningHubWorld.new()
	world.k = k
	world.set_anchors_preset(Control.PRESET_FULL_RECT)
	world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(world)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Narrower than the shared page margin: at XL text the wide layout's two
	# cards (form + 8-column avatar grid) need the extra width, and the old
	# full-bleed scroll page had none.
	margin.add_theme_constant_override("margin_left", int(maxf(8.0, 8.0 * k)))
	margin.add_theme_constant_override("margin_right", int(maxf(8.0, 8.0 * k)))
	margin.add_theme_constant_override("margin_top", int(10 * k))
	margin.add_theme_constant_override("margin_bottom", int(10 * k))
	add_child(margin)
	var sc := UIKit.scroll_page(VBoxContainer.new())
	margin.add_child(sc)
	_scroll = sc
	var root: VBoxContainer = sc.get_child(0) as VBoxContainer
	root.add_theme_constant_override("separation", int(maxf(9.0, 14.0 * k)))

	root.add_child(_header(k))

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

## A plain parchment board, for the hero card only: it already carries the
## learner's own name, so a second ribbon title above it would say nothing.
## The colours are `AdventurePanel`'s, so this board and every ribbon board
## beside it are the same material.
func _card(k: float) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventurePanel.BOARD
	sb.set_corner_radius_all(ThemeFactory.radius("lg") + 2)
	sb.content_margin_left = int(maxf(14.0, 20.0 * k))
	sb.content_margin_right = int(maxf(14.0, 20.0 * k))
	sb.content_margin_top = int(maxf(12.0, 16.0 * k))
	sb.content_margin_bottom = int(maxf(12.0, 16.0 * k))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = AdventurePanel.BOARD_EDGE
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p

## The floating HUD: BACK plate (through _on_back's discard-confirmation,
## exactly as the old game_header's back_action did), banner, XP pill.
func _header(k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var back: Button = AdventureHud.back_plate(k)
	back.set_meta("goto", "back")
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(_on_back)
	row.add_child(back)

	# The banner names the job, not the screen it is reached from: the learner
	# pressed EDIT PROFILE on the profile card, so this header says the same.
	var banner: Control = AdventureHud.banner(
		Localization.t("edit_profile"), Localization.t("app_name"), k)
	banner.custom_minimum_size = Vector2(0, maxf(66.0, 82.0 * k))
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(banner)

	var xp: Control = AdventureHud.xp_pill(k)
	xp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(xp)
	return row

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
	rsb.border_color = AdventureHud.GOLD_DEEP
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
		maxi(20, int(27 * k)), AdventurePanel.INK, &"black")
	_hero_name.clip_text = true
	_hero_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_hero_name)

	_hero_meta = UIKit.label(_meta_text(), maxi(11, ThemeFactory.fs("body", k)),
		ThemeFactory.COLORS["text_muted"], &"regular")
	_hero_meta.clip_text = true
	_hero_meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(_hero_meta)

	# A quiet cream plate, not a second gold primary: SAVE CHANGES below is the
	# screen's one gold action. This plate only moves focus to the first field.
	var edit := GameButtons.cream(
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

func _build_form_card(k: float) -> AdventurePanel:
	# The same ribbon board Settings wears, so the form does not read as a
	# separate white form dropped onto the world.
	var p := AdventurePanel.make(Localization.t("profile_details"), "pencil", k)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	p.add_child(vb)

	vb.add_child(_field_label(Localization.t("full_name"), k))
	_name_input = _field(Localization.t("profile_name_placeholder"), k)
	_name_input.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_name_input.max_length = ProfileStore.MAX_NAME_LENGTH
	_name_input.text = GameState.student_name
	_name_input.text_changed.connect(_on_text_changed)
	_name_input.text_submitted.connect(func(_t: String) -> void:
		_section_input.grab_focus())
	vb.add_child(_name_input)

	vb.add_child(_field_label(Localization.t("grade_level"), k))
	# Three columns, not six: at Extra Large text a six-across row of these
	# plates was 75 px per plate against the 86 px the label needs, so the
	# grade the learner had already chosen could clip on the widest frame.
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", int(5 * k))
	grid.add_theme_constant_override("v_separation", int(5 * k))
	vb.add_child(grid)
	for grade in ProfileStore.GRADES:
		var b := Button.new()
		b.text = grade
		b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 44.0 * k))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_ALL
		b.clip_text = true
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_override("font", ThemeFactory.font(&"bold"))
		TextScale.apply_to(b, "button", maxi(11, int(round(15.0 * k))))
		b.set_meta("grade", grade)
		b.pressed.connect(_on_grade_pressed.bind(grade))
		grid.add_child(b)
		_grade_buttons[grade] = b

	vb.add_child(_field_label(Localization.t("section"), k))
	_section_input = _field(Localization.t("profile_section_placeholder"), k)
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

	# SAVE is the one gold action on the screen: the same deep-gold rim and
	# gold face the adventure plates use, with navy type for contrast. CANCEL
	# stays a cream plate so it never competes with it.
	var save := GameButtons.primary(Localization.t("save_changes"), k,
		AdventureHud.GOLD, AdventureHud.GOLD_DEEP)
	save.custom_minimum_size = Vector2(0, maxf(46.0, 52.0 * k))
	save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save.set_meta("goto", "profile_save")
	save.pressed.connect(_on_save)
	actions.add_child(save)

	var cancel := GameButtons.cream(Localization.t("cancel"), k)
	cancel.custom_minimum_size = Vector2(0, maxf(46.0, 52.0 * k))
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
		rule.color = Color(AdventurePanel.CREAM_EDGE, 0.55)
		rule.custom_minimum_size = Vector2(0, 1)
		vb.add_child(rule)
		var reset := GameButtons.danger(Localization.t("reset_profile"), k * 0.9)
		reset.custom_minimum_size = Vector2(0,
			maxf(ThemeFactory.TOUCH_MIN, 46.0 * k))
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

## A parchment text field: cream face, warm gold rim, navy type. The white
## plate with the near-black border that used to sit here belonged to the
## retired RefUI page and read as a form from a different application.
func _field(placeholder: String, k: float) -> LineEdit:
	var le := LineEdit.new()
	le.placeholder_text = placeholder
	le.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 46.0 * k))
	le.alignment = HORIZONTAL_ALIGNMENT_CENTER
	le.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(le, "body", ThemeFactory.fs("body", k))
	le.add_theme_color_override("font_color", AdventurePanel.INK)
	le.add_theme_color_override("font_placeholder_color", Color("6B6350"))
	le.add_theme_color_override("caret_color", AdventurePanel.SELECT)
	_field_neutral(le, k)
	return le

## The resting and focused skins of a field, shared with `_fail` so a rejected
## field and a clean one keep exactly the same geometry.
func _field_neutral(le: LineEdit, k: float) -> void:
	if not is_instance_valid(le):
		return
	le.add_theme_stylebox_override("normal",
		_field_style(AdventurePanel.CREAM, AdventurePanel.CREAM_EDGE, k))
	le.add_theme_stylebox_override("focus",
		_field_style(Color("FFFFFF"), AdventurePanel.SELECT, k))

func _field_invalid(le: LineEdit, k: float) -> void:
	if not is_instance_valid(le):
		return
	le.add_theme_stylebox_override("normal",
		_field_style(Color("FFF0EC"), ThemeFactory.COLORS["coral_500"], k))
	le.add_theme_stylebox_override("focus",
		_field_style(Color("FFF8F6"), ThemeFactory.COLORS["coral_500"], k))

func _field_style(bg: Color, border: Color, k: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(8.0, 9.0 * k)))
	sb.content_margin_left = int(14 * k)
	sb.content_margin_right = int(14 * k)
	sb.content_margin_top = int(9 * k)
	sb.content_margin_bottom = int(9 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = border
	return sb

func _field_label(text: String, k: float) -> Label:
	var l := UIKit.label(text, maxi(11, ThemeFactory.fs("label", k)),
		AdventurePanel.INK, &"bold")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	return l

# ---------------------------------------------------------------- avatars

func _avatar_card(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("choose_avatar"), "star", k)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	p.add_child(vb)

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

## The selected grade wears the same filled blue plate a chosen Settings
## option wears; the rest stay cream with the gold rim.
func _refresh_grade_buttons() -> void:
	for grade in _grade_buttons:
		var b: Button = _grade_buttons[grade]
		if not is_instance_valid(b):
			continue
		_paint_grade(b, str(grade) == _selected_grade)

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
	_field_neutral(_name_input, _k())
	_field_neutral(_section_input, _k())
	_field_invalid(field, _k())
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

## The selectable plate `AdventurePanel.option` uses (cream with a gold rim
## when idle, blue with white type when chosen), without its fixed minimum
## width: six of these share one row, so the grid must stay flexible on the
## narrowest phone.
func _paint_grade(b: Button, selected: bool, lighten: float = 0.0) -> void:
	var bg: Color = AdventurePanel.SELECT if selected else AdventurePanel.CREAM
	if lighten > 0.0:
		bg = bg.lightened(lighten)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(7.0, 9.0 * _k())))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = AdventurePanel.SELECT_DEEP if selected \
		else AdventurePanel.CREAM_EDGE
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	b.add_theme_stylebox_override("normal", sb)
	var h := sb.duplicate() as StyleBoxFlat
	h.bg_color = bg.lightened(0.06)
	b.add_theme_stylebox_override("hover", h)
	var pr := sb.duplicate() as StyleBoxFlat
	pr.bg_color = bg.darkened(0.10)
	b.add_theme_stylebox_override("pressed", pr)
	var foc := sb.duplicate() as StyleBoxFlat
	foc.border_color = ThemeFactory.COLORS["blue_500"]
	foc.set_border_width_all(3)
	b.add_theme_stylebox_override("focus", foc)
	var fg: Color = AdventurePanel.CREAM if selected else AdventurePanel.INK
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, fg)
