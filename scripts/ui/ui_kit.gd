class_name UIKit
extends RefCounted

## The LEGACY kit. Audited in Wave 1 and deliberately NOT retired.
##
## Two reasons it stays:
##
##   1. `UIKit.label` is the app's single label builder - 264 call sites - and
##      it is where `TextScale` is applied, so replacing it is a typography
##      migration, not a naming cleanup.
##   2. `game_button`, `toggle_switch` and `text_input` still have live callers
##      (13 / 4 / 1). Their geometry is product-visible: the button is the
##      rounded, extruded 16px-corner skin, which the approved reference does
##      not use. Replacing it is a VISUAL change and is registered for a later
##      wave in `doc/ui-design-decisions.md`, not done silently here.
##
## New screens should build from `GameButtons` / `RefKit` / `RefUI`.

## Primary game button: layered depth, top highlight, bottom shadow bar,
## press/hover/release animation, and touch+mouse parity.
static func game_button(text: String, bg: Color = ThemeFactory.COLORS["blue_500"], border: Color = ThemeFactory.COLORS["blue_600"], font_size: int = 22) -> Button:
	var b := Button.new()
	b.text = text
	TextScale.apply_to(b, "body", font_size)
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_color_hover", Color.WHITE)
	b.add_theme_color_override("font_color_pressed", Color.WHITE)
	b.add_theme_color_override("font_color_focus", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.45))

	# Body
	var normal := _btn_body(bg, border, 0.30)
	b.add_theme_stylebox_override("normal", normal)
	# Hover: brighter body, slightly deeper shadow
	var hover := _btn_body(bg.lightened(0.10), border, 0.34)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("focus", hover)
	# Pressed: shadow collapses (fake extrusion depth)
	var pressed := _btn_body(bg.darkened(0.12), border, 0.12)
	pressed.content_margin_top += 3
	pressed.content_margin_bottom -= 3
	b.add_theme_stylebox_override("pressed", pressed)
	# Disabled: flat and desaturated
	var disabled := _btn_body(Color(0.42, 0.47, 0.58, 0.55), Color(0.36, 0.40, 0.50, 0.55), 0.0)
	disabled.border_width_bottom = 0
	b.add_theme_stylebox_override("disabled", disabled)

	b.clip_contents = false
	Motion.make_interactive(b)
	# One place for click audio so no screen can forget it.
	b.pressed.connect(func() -> void: AudioManager.sfx("click"))
	return b

## Rounded body with a thicker bottom border used as an extruded shadow.
static func _btn_body(bg: Color, edge: Color, shadow: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(16)
	sb.content_margin_left = 28
	sb.content_margin_right = 28
	sb.content_margin_top = 13
	sb.content_margin_bottom = 15
	if shadow > 0.0:
		sb.border_width_bottom = int(round(shadow * 40.0))
		sb.border_color = edge
	else:
		sb.border_width_bottom = 0
	# Inner top highlight for a lit, dimensional surface.
	sb.border_width_top = 1
	sb.border_color = Color(1, 1, 1, 0.16)
	sb.corner_radius_top_left = 16
	sb.corner_radius_top_right = 16
	return sb

## Secondary (outlined) action button.
static func ghost_button(text: String, fg: Color = ThemeFactory.COLORS["blue_500"], font_size: int = 20) -> Button:
	var b := Button.new()
	b.text = text
	TextScale.apply_to(b, "button", font_size)
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_color_hover", Color.WHITE)
	b.add_theme_color_override("font_color_pressed", Color.WHITE)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(fg.r, fg.g, fg.b, 0.0)
	sb.set_corner_radius_all(16)
	sb.border_width_bottom = 2
	sb.border_width_left = 2
	sb.border_width_top = 2
	sb.border_width_right = 2
	sb.border_color = fg
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 10
	sb.content_margin_bottom = 12
	b.add_theme_stylebox_override("normal", sb)
	var hv := sb.duplicate()
	hv.bg_color = fg
	b.add_theme_stylebox_override("hover", hv)
	b.add_theme_stylebox_override("focus", hv)
	var pr := hv.duplicate()
	pr.bg_color = fg.darkened(0.1)
	b.add_theme_stylebox_override("pressed", pr)
	Motion.make_interactive(b)
	return b

static func label(text: String, size: int = 18, color: Color = ThemeFactory.COLORS["text_dark"], weight: StringName = &"regular") -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", ThemeFactory.font(weight))
	# Scaled centrally and registered, so the global text-size setting reaches
	# labels that are already on screen as well as new ones.
	TextScale.apply_to(l, "body", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

## Wraps content in a vertical ScrollContainer so short landscape screens
## (800x480, 960x540) never clip their bottom controls. Used as the standard
## safety net by every full page layout.
static func scroll_page(content: Control) -> ScrollContainer:
	var sc := ScrollContainer.new()
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	sc.follow_focus = true
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(content)
	return sc

static func page_root(margin_lr: int = 28, margin_vb: int = 16) -> Array:
	## [ScrollContainer, MarginContainer, VBoxContainer] laid out full-rect.
	var sc := scroll_page(MarginContainer.new())
	var margin := sc.get_child(0) as MarginContainer
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", margin_lr)
	margin.add_theme_constant_override("margin_right", margin_lr)
	margin.add_theme_constant_override("margin_top", margin_vb)
	margin.add_theme_constant_override("margin_bottom", margin_vb)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(vb)
	return [sc, margin, vb]

static func panel(bg: Color, radius: int = 20, margin: int = 24) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", ThemeFactory.make_panel(bg, radius, margin))
	return p

static func icon_button(icon: Texture2D, bg: Color = Color(1, 1, 1, 0.12), size: Vector2 = Vector2(48, 48)) -> Button:
	var b := Button.new()
	b.icon = icon
	b.icon_alignment = 1
	b.custom_minimum_size = size
	b.add_theme_stylebox_override("normal", ThemeFactory.make_panel(bg, 12, 0))
	b.add_theme_stylebox_override("hover", ThemeFactory.make_panel(bg.lightened(0.1), 12, 0))
	b.add_theme_stylebox_override("pressed", ThemeFactory.make_panel(bg.darkened(0.1), 12, 0))
	b.add_theme_stylebox_override("disabled", ThemeFactory.make_panel(Color(0.4, 0.4, 0.45, 0.5), 12, 0))
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(func() -> void: AudioManager.sfx("click"))
	return b

static func progress_bar(fill: Color = ThemeFactory.COLORS["blue_400"], bg: Color = Color(1, 1, 1, 0.18), height: int = 14) -> ProgressBar:
	var pb := ProgressBar.new()
	pb.min_value = 0
	pb.max_value = 100
	pb.value = 0
	pb.show_percentage = false
	pb.custom_minimum_size = Vector2(0, height)
	var bg_sb := StyleBoxFlat.new()
	bg_sb.bg_color = bg
	bg_sb.set_corner_radius_all(height / 2)
	pb.add_theme_stylebox_override("background", bg_sb)
	var fill_sb := StyleBoxFlat.new()
	fill_sb.bg_color = fill
	fill_sb.set_corner_radius_all(height / 2)
	pb.add_theme_stylebox_override("fg", fill_sb)
	return pb

## Pill toggle with animated knob, green ON / coral OFF.
static func toggle_switch(initial: bool = true) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = initial
	b.text = _toggle_text(initial)
	# 44px tall keeps the switch a comfortable touch target.
	b.custom_minimum_size = Vector2(90, 44)
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	b.add_theme_font_size_override("font_size", int(round(16.0 * TextScale.factor())))
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_color_hover", Color.WHITE)
	b.add_theme_color_override("font_color_pressed", Color.WHITE)
	b.add_theme_color_override("font_focus_color", Color.WHITE)

	# A toggle button renders its RESTING state with the "pressed" stylebox in
	# Godot 4, so "pressed" is not the moment of the press - it is what the
	# learner sees every time they look at a switch that is on. The press
	# feedback is the scale compression from Motion.make_interactive, so the
	# pressed skin must MATCH the current state, darkened for the tap.
	var sb := _toggle_body(initial, false)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", _toggle_body(initial, true))
	b.add_theme_stylebox_override("pressed", _toggle_body(initial, true))
	b.add_theme_stylebox_override("focus", _toggle_body(initial, false, true))

	b.toggled.connect(func(pressed: bool) -> void:
		b.text = _toggle_text(pressed)
		b.add_theme_stylebox_override("normal", _toggle_body(pressed, false))
		b.add_theme_stylebox_override("hover", _toggle_body(pressed, true))
		b.add_theme_stylebox_override("focus", _toggle_body(pressed, false, true))
		b.add_theme_stylebox_override("pressed", _toggle_body(pressed, true))
		AudioManager.sfx("toggle")
	)
	Motion.make_interactive(b, 0.92, 1.03)
	b.focus_mode = Control.FOCUS_ALL
	return b

static func _toggle_text(on: bool) -> String:
	return Localization.t("on") if on else Localization.t("off")

## The switch body. `press` darkens for the moment of the tap; `ring` draws
## the cyan focus rim keyboard users get. On = green (positive feedback),
## off = coral (the neutral/off state), always white extrabold text.
static func _toggle_body(on: bool, press: bool = false,
		ring: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var base: Color = ThemeFactory.COLORS["green_700"] if on \
		else ThemeFactory.COLORS["coral_500"]
	sb.bg_color = base.darkened(0.10) if press else base
	sb.set_corner_radius_all(22)
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	if ring:
		sb.border_width_bottom = 4
		sb.border_color = ThemeFactory.COLORS["cyan_500"]
	else:
		sb.border_width_bottom = 3
		sb.border_color = (ThemeFactory.COLORS["green_700"].darkened(0.32) if on
			else ThemeFactory.COLORS["coral_600"])
	sb.shadow_color = Color(0, 0, 0, 0.16)
	sb.shadow_size = 3
	sb.shadow_offset = Vector2(0, 2)
	return sb

## Game-styled text field: raised surface, focus glow, filled + invalid states.
static func text_input(placeholder: String = "") -> LineEdit:
	var le := LineEdit.new()
	le.placeholder_text = placeholder
	le.custom_minimum_size = Vector2(0, 54)
	le.add_theme_font_override("font", ThemeFactory.font(&"regular"))
	le.add_theme_font_size_override("font_size", int(round(19.0 * TextScale.factor())))
	le.add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])
	le.add_theme_color_override("font_color_placeholder",
		ThemeFactory.COLORS["text_muted"])
	le.add_theme_color_override("caret_color", ThemeFactory.COLORS["blue_500"])
	le.add_theme_stylebox_override("normal", _input_body(false))
	le.add_theme_stylebox_override("focus", _input_body(true))
	var read := _input_body(false)
	read.bg_color = ThemeFactory.COLORS["blue_50"]
	le.add_theme_stylebox_override("read_only", read)
	return le

static func _input_body(focused: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.WHITE
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 13
	sb.content_margin_bottom = 14
	sb.border_width_left = 5
	sb.border_width_bottom = 2
	if focused:
		sb.border_color = ThemeFactory.COLORS["blue_500"]
		sb.shadow_color = Color(0.18, 0.35, 0.68, 0.28)
		sb.shadow_size = 5
		sb.bg_color = Color(1, 1, 1, 1)
	else:
		sb.border_color = ThemeFactory.COLORS["blue_200"]
		sb.shadow_color = Color(0, 0, 0, 0.10)
		sb.shadow_size = 3
		sb.shadow_offset = Vector2(0, 2)
	return sb

## Paints the invalid state on a student-input field.
static func mark_input_invalid(le: LineEdit) -> void:
	if not is_instance_valid(le):
		return
	var sb := _input_body(false)
	sb.border_color = ThemeFactory.COLORS["coral_500"]
	sb.border_width_left = 5
	le.add_theme_stylebox_override("normal", sb)
	var fw := _input_body(true)
	fw.border_color = ThemeFactory.COLORS["coral_500"]
	le.add_theme_stylebox_override("focus", fw)

## Restores the normal state (used when the field becomes valid).
static func mark_input_valid(le: LineEdit) -> void:
	if not is_instance_valid(le):
		return
	le.add_theme_stylebox_override("normal", _input_body(false))
	le.add_theme_stylebox_override("focus", _input_body(true))

static func section_header(text: String, color: Color = ThemeFactory.COLORS["blue_500"]) -> Label:
	var l := label(text, 20, color, &"extrabold")
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

static func xp_chip(amount: int) -> PanelContainer:
	var p := panel(ThemeFactory.COLORS["orange_100"], 14, 10)
	var l := label("+%d XP" % amount, 16, ThemeFactory.COLORS["orange_600"], &"extrabold")
	l.horizontal_alignment = 1
	p.add_child(l)
	return p

static func back_button() -> Button:
	var b := game_button("BACK", ThemeFactory.COLORS["navy_600"], ThemeFactory.COLORS["navy_700"], 18)
	b.custom_minimum_size = Vector2(110, 48)
	return b

static func clickable(panel: Control, callback: Callable) -> Button:
	var btn := Button.new()
	btn.flat = true
	btn.set_anchors_preset(Control.PRESET_FULL_RECT)
	btn.mouse_filter = Control.MOUSE_FILTER_STOP
	btn.focus_mode = Control.FOCUS_NONE
	btn.self_modulate = Color(1, 1, 1, 0)
	var empty := StyleBoxEmpty.new()
	btn.add_theme_stylebox_override("normal", empty)
	btn.add_theme_stylebox_override("hover", empty)
	btn.add_theme_stylebox_override("pressed", empty)
	btn.add_theme_stylebox_override("focus", empty)
	btn.pressed.connect(callback)
	panel.add_child(btn)
	# Card-level feel: lift on hover, press feedback, works for mouse + touch.
	if panel is Control:
		btn.mouse_entered.connect(func() -> void: Motion.card_hover(panel))
		btn.mouse_exited.connect(func() -> void: Motion.card_unhover(panel))
		btn.button_down.connect(func() -> void:
			panel.pivot_offset = panel.size * 0.5
			var tw := panel.create_tween()
			tw.tween_property(panel, "scale", Vector2(0.975, 0.975), 0.09).set_trans(Tween.TRANS_QUAD)
		)
		btn.button_up.connect(func() -> void:
			var tw := panel.create_tween()
			tw.tween_property(panel, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
		)
	return btn

static func header(title: String, show_back: bool = true, back_action: Callable = Callable(), title_color: Color = ThemeFactory.COLORS["text_dark"]) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 16)
	if show_back:
		var back := back_button()
		if back_action.is_valid():
			back.pressed.connect(back_action)
		else:
			back.pressed.connect(func() -> void: Router.go_back())
		hb.add_child(back)
	var title_label := label(title, 26, title_color, &"black")
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hb.add_child(title_label)
	return hb
