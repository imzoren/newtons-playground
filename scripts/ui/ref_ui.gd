class_name RefUI
extends RefCounted

## Reference-fidelity component kit.
##
## Every builder here mirrors a shape that appears on the supplied screen
## board: the blue section header bar, the small white action plate, the flat
## red feature button, the tall vertical law card, the input plate, the small
## red label chip, and the peach content body.
##
## Shapes are slightly-rounded rectangles with hard colour blocks and thin
## outlines - deliberately NOT floating glass cards or SaaS-style rounding.
##
## The back and settings controls live in GameButtons, so there is exactly one
## implementation of each across the whole app (sections 3 and 6).
##
## This is a compatibility FACADE, not a second design system: its radii,
## strokes and elevation come from `ThemeFactory`, so the shapes it builds cannot
## drift from the canonical kits. Its public signatures are deliberately frozen
## - 17 screens call it - and where it overlaps `RefKit` (`law_card`,
## `red_chip`) the two implementations are recorded in
## `doc/ui-design-decisions.md` rather than silently merged, because merging
## them is a visual change and belongs to a later wave.

# ================================================================== GAME SHELL
## Section 10: one reusable compact landscape header for nested screens.
##   LEFT   rounded navy back button (drawn arrow)
##   CENTER current screen / law name
##   RIGHT  optional XP chip, then the compact settings gear
##
## `back_action` overrides the back control for screens with internal paging
## (Discussion), so the visual Back and Android Back stay identical.

static func game_header(title: String, back: String = "", k: float = 1.0,
		gear: bool = true, xp: bool = false,
		title_color: Color = Color(1, 1, 1, 1),
		back_action: Callable = Callable(),
		extra: Control = null) -> PanelContainer:
	# The whole app is light-first now: this strip is a transparent band over the
	# bright game world, not a navy toolbar. Keeping the SAME builder and
	# signature means every nested screen adopts the light navigation language in
	# one place instead of ten hand edits.
	#
	# `title_color` is kept for callers that still pass it; on the light strip a
	# white title would vanish, so the tone is fixed to ink here.
	var h: int = maxi(44, RefKit.s(52, k))
	var wrap := PanelContainer.new()
	wrap.custom_minimum_size = Vector2(0, h)
	wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.0)
	sb.content_margin_left = ThemeFactory.sp("sm", k)
	sb.content_margin_right = ThemeFactory.sp("sm", k)
	sb.content_margin_top = int(5 * k)
	sb.content_margin_bottom = int(5 * k)
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = Color(ThemeFactory.COLORS["world_bench_edge"], 0.75)
	wrap.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(8 * k))
	wrap.add_child(row)

	if back != "":
		var bb := GameButtons.back(k, "light")
		bb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if back_action.is_valid():
			bb.pressed.connect(back_action)
		else:
			bb.pressed.connect(func() -> void:
				AudioManager.sfx("back")
				Router.go_back("slide")
			)
		row.add_child(bb)

	if title.is_empty():
		# Controls-only strip: the screen's own blue/peach header carries the
		# title, so repeating it here would show the same words twice.
		var fill := Control.new()
		fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(fill)
	else:
		# A short cyan tick is the shared "chapter" marker. It gives every menu
		# screen a game-side accent without adding a plate or a second title.
		var tick := ColorRect.new()
		tick.color = ThemeFactory.COLORS["blue_600"]
		tick.custom_minimum_size = Vector2(
			maxf(2.0, 3.0 * k), maxf(12.0, 18.0 * k))
		tick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(tick)

		# LEFT-aligned next to Back, not centred between two spacers: the title
		# now has the whole remaining width, so a long name is never squeezed by
		# the two navigation controls. Ellipsis is the graceful last resort.
		var label := UIKit.label(title, ThemeFactory.fs("bar", k),
			ThemeFactory.COLORS["text_dark"], ThemeFactory.fw("bar"))
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(label)

	if xp:
		row.add_child(xp_chip(k))
	# `extra` sits with the other compact controls, left of the gear. It is a
	# HEADER slot rather than a full-width plate on purpose: a screen whose
	# vertical space is already spoken for - Select Laws, for instance, where
	# three tall cards need every pixel - cannot afford a row of its own.
	if extra != null and is_instance_valid(extra):
		extra.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(extra)
	if gear:
		var g := GameButtons.settings(k, "light")
		g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		# Tagged so automation can find the gear by what it does. The Progress icon
		# added to the Choices header is tagged the same way, which is how the
		# harness proves the two are SEPARATE controls rather than one replacing
		# the other.
		g.set_meta("goto", "settings")
		g.pressed.connect(func() -> void:
			AudioManager.sfx("click")
			Router.goto("res://scenes/settings/settings.tscn", "slide")
		)
		row.add_child(g)

	return wrap

## Orange XP / points chip for the header's right side.
static func xp_chip(k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["orange_400"]
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = ThemeFactory.sp("sm", k)
	sb.content_margin_right = ThemeFactory.sp("sm", k)
	sb.content_margin_top = int(4 * k)
	sb.content_margin_bottom = int(4 * k)
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.size_flags_horizontal = Control.SIZE_SHRINK_END
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(UIKit.label("%d %s" % [GameState.total_xp,
		Localization.t("xp_short")], ThemeFactory.fs("label", k),
		ThemeFactory.COLORS["navy_900"], &"black"))
	return p

# ------------------------------------------------------------------ headers

## Full-width blue title bar with an optional small plate on the right.
## Used by Select Laws, Settings, Progress & Badges.
## Returns a PanelContainer whose single child holds the title and the plate.
static func header_bar(title: String, plate_text: String = "",
		k: float = 1.0, plate_bg: Color = Color(1, 1, 1, 0.94)) -> PanelContainer:
	var h: int = maxi(44, RefKit.s(52, k))
	var wrap := PanelContainer.new()
	wrap.custom_minimum_size = Vector2(0, h)
	wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["blue_600"]
	sb.content_margin_left = int(20 * k)
	sb.content_margin_right = int(14 * k)
	sb.content_margin_top = int(6 * k)
	sb.content_margin_bottom = int(6 * k)
	sb.border_width_bottom = ThemeFactory.stroke("rule")
	sb.border_color = ThemeFactory.COLORS["blue_700"]
	wrap.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	wrap.add_child(row)

	var label := UIKit.label(title, int(21 * k), ThemeFactory.COLORS["white"], &"black")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	if plate_text != "":
		var p := plate(plate_text, k, plate_bg)
		p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(p)

	return wrap

## The small white outlined action plate from the reference (DONE, CLOSE, and
## similar named actions).
static func plate(text: String, k: float = 1.0,
		bg: Color = Color(1, 1, 1, 0.94)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, float(ThemeFactory.TOUCH_MIN))
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "button", ThemeFactory.fs("button", k))
	b.clip_text = false
	b.add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])
	b.add_theme_color_override("font_color_hover", ThemeFactory.COLORS["text_dark"])
	b.add_theme_color_override("font_color_pressed", ThemeFactory.COLORS["text_dark"])

	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = ThemeFactory.COLORS["charcoal_500"]
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.bg_color = ThemeFactory.COLORS["cream"]
	b.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate()
	pressed.bg_color = ThemeFactory.COLORS["peach_300"]
	b.add_theme_stylebox_override("pressed", pressed)

	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.02)
	return b

# ------------------------------------------------------------------ bodies

## Dark navy application background behind the reference peach panels.
static func navy_body(node: Control) -> void:
	var cr := ColorRect.new()
	cr.color = ThemeFactory.COLORS["navy_800"]
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(cr)

## Peach content body colour used by every learning screen.
static func peach_body(node: Control) -> void:
	var cr := ColorRect.new()
	cr.color = ThemeFactory.COLORS["peach_500"]
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(cr)

## Pale blue simulation workspace.
static func pale_body(node: Control, grid: bool = true) -> void:
	var cr := ColorRect.new()
	cr.color = ThemeFactory.COLORS["pale_500"]
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(cr)
	if grid:
		var g: Control = preload("res://scripts/ui/grid_backdrop.gd").new()
		g.set_anchors_preset(Control.PRESET_FULL_RECT)
		g.mouse_filter = Control.MOUSE_FILTER_IGNORE
		node.add_child(g)

## Charcoal concept-screen background.
static func charcoal_body(node: Control) -> void:
	var cr := ColorRect.new()
	cr.color = ThemeFactory.COLORS["charcoal_600"]
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(cr)

## Teal opening/onboarding environment.
static func teal_body(node: Control) -> void:
	var cr := ColorRect.new()
	cr.color = ThemeFactory.COLORS["teal_500"]
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(cr)

# ------------------------------------------------------------------ panels

## A game-styled content panel: warm paper surface with dimensional border and
## soft shadow. Used by learning/utility screens as a readable "board" layer.
static func content_panel(bg: Color = Color(1, 1, 1, 0.94), margin: int = 18) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = margin - 4
	sb.content_margin_bottom = margin - 4
	var w: int = ThemeFactory.stroke("rule")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = maxi(w, ThemeFactory.stroke("thin"))
	sb.border_width_bottom = w
	# Warm accent top edge + subtle outline for a game card/board feel.
	sb.border_color = Color(ThemeFactory.COLORS["blue_200"], 0.85)
	ThemeFactory.apply_shadow(sb, "raised", 0.10)
	p.add_theme_stylebox_override("panel", sb)
	return p

## Small red label chip (DEFINITION TERMS, QUIZZES, REVIEW).
static func red_chip(text: String, k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["coral_500"]
	sb.set_corner_radius_all(ThemeFactory.radius("sm"))
	sb.content_margin_left = int(10 * k)
	sb.content_margin_right = int(10 * k)
	sb.content_margin_top = int(4 * k)
	sb.content_margin_bottom = int(4 * k)
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = ThemeFactory.COLORS["white"]
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var l := UIKit.label(text, int(11 * k), ThemeFactory.COLORS["white"], &"black")
	p.add_child(l)
	return p

# ------------------------------------------------------------------ buttons

## The reference feature button: solid red block, thin pale inner rule, white
## uppercase label. Used on Choices and the Law Hub categories.
static func feature_button(text: String, k: float = 1.0,
		bg: Color = ThemeFactory.COLORS["coral_500"]) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN + 8.0, 60.0 * k))
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "button", ThemeFactory.fs("button", k * 1.25))
	b.clip_text = false
	for st in ["font_color", "font_color_hover", "font_color_pressed", "font_focus_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["white"])

	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = ThemeFactory.COLORS["peach_300"]
	sb.shadow_color = Color(0, 0, 0, 0.22)
	sb.shadow_size = 5
	sb.shadow_offset = Vector2(0, 3)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.bg_color = bg.lightened(0.08)
	hover.shadow_size = 8
	b.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate()
	pressed.bg_color = bg.darkened(0.13)
	pressed.shadow_size = 2
	pressed.shadow_offset = Vector2(0, 1)
	b.add_theme_stylebox_override("pressed", pressed)
	var dis := sb.duplicate()
	dis.bg_color = ThemeFactory.COLORS["charcoal_500"]
	dis.shadow_size = 0
	b.add_theme_stylebox_override("disabled", dis)

	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.0)
	return b

## Green START / RELEASE and red RESET / DONE pairs in the simulations.
static func sim_button(text: String, kind: String, k: float = 1.0) -> Button:
	var bg: Color = ThemeFactory.COLORS["green_500"]
	if kind == "reset":
		bg = ThemeFactory.COLORS["coral_500"]
	elif kind == "navy":
		bg = ThemeFactory.COLORS["blue_600"]
	elif kind == "gold":
		bg = ThemeFactory.COLORS["orange_400"]
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(maxf(96.0, 112.0 * k), 44.0)
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "button", ThemeFactory.fs("button", k))
	b.clip_text = false
	var fg: Color = ThemeFactory.COLORS["white"] if kind != "gold" else AdventureHud.NAVY
	for st in ["font_color", "font_color_hover", "font_color_pressed"]:
		b.add_theme_color_override(st, fg)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = bg.darkened(0.25)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.bg_color = bg.lightened(0.08)
	b.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate()
	pressed.bg_color = bg.darkened(0.12)
	b.add_theme_stylebox_override("pressed", pressed)
	var dis := sb.duplicate()
	dis.bg_color = ThemeFactory.COLORS["charcoal_500"]
	b.add_theme_stylebox_override("disabled", dis)
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.02)
	return b

# ------------------------------------------------------------------ law card

## Tall vertical blue law card from the Select Laws screen:
## rounded top, flat bottom, ordinal near the top, lock at the base.
static func law_card(ordinal: String, law_name: String, locked: bool,
		selected: bool, k: float = 1.0, height: float = 0.0) -> Button:
	var b := Button.new()
	var h: float = height if height > 0.0 else maxf(240.0, 320.0 * k)
	b.custom_minimum_size = Vector2(maxf(96.0, 116.0 * k), h)

	var base: Color = ThemeFactory.COLORS["blue_600"]
	if locked:
		base = ThemeFactory.COLORS["blue_400"]

	var sb := StyleBoxFlat.new()
	sb.bg_color = base
	# 22 is this legacy card's own shape (the reference law card is 34 all
	# round); it is intentionally NOT added to the radius scale - see the
	# divergence register in `doc/ui-design-decisions.md`.
	sb.corner_radius_top_left = int(22 * k)
	sb.corner_radius_top_right = int(22 * k)
	sb.corner_radius_bottom_left = int(float(ThemeFactory.radius("md")) * k)
	sb.corner_radius_bottom_right = int(float(ThemeFactory.radius("md")) * k)
	if selected:
		var w: int = ThemeFactory.stroke("heavy")
		sb.border_width_left = w
		sb.border_width_right = w
		sb.border_width_top = w
		sb.border_width_bottom = w
		sb.border_color = ThemeFactory.COLORS["white"]
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.bg_color = base.lightened(0.10)
	b.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate()
	pressed.bg_color = base.darkened(0.14)
	b.add_theme_stylebox_override("pressed", pressed)

	# Ordinal + name stacked at the top of the card.
	var pad := int(18 * k)
	var top_margin := MarginContainer.new()
	# Anchors AND offsets: anchors alone would leave the node at zero size
	# inside the Button, hiding the ordinal.
	top_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	top_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_margin.add_theme_constant_override("margin_top", pad)
	top_margin.add_theme_constant_override("margin_left", int(6 * k))
	top_margin.add_theme_constant_override("margin_right", int(6 * k))
	b.add_child(top_margin)

	var stack := VBoxContainer.new()
	stack.alignment = BoxContainer.ALIGNMENT_BEGIN
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", 0)
	top_margin.add_child(stack)

	var ord := UIKit.label(ordinal, int(32 * k), ThemeFactory.COLORS["white"], &"black")
	ord.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ord.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.add_child(ord)

	var nm := UIKit.label(law_name, int(15 * k), ThemeFactory.COLORS["white"], &"semibold")
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.add_child(nm)

	if locked:
		# Anchored to the card base instead of laid out by a container, so it
		# always keeps real dimensions and draws.
		var fd: float = maxf(30.0, 38.0 * k)
		var lock: Control = preload("res://scripts/ui/lock_icon.gd").new()
		lock.custom_minimum_size = Vector2(fd, fd)
		lock.size = Vector2(fd, fd)
		lock.anchor_left = 0.5
		lock.anchor_right = 0.5
		lock.anchor_top = 1.0
		lock.anchor_bottom = 1.0
		lock.offset_left = -fd * 0.5
		lock.offset_right = fd * 0.5
		lock.offset_top = -fd - pad
		lock.offset_bottom = -pad
		lock.grow_horizontal = Control.GROW_DIRECTION_BOTH
		lock.grow_vertical = Control.GROW_DIRECTION_BEGIN
		b.add_child(lock)

	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.015)
	return b

# ------------------------------------------------------------------ inputs

## Reference input plate: white rectangle, thin dark border, flat.
static func input_plate(placeholder: String, k: float = 1.0) -> LineEdit:
	var le := LineEdit.new()
	le.placeholder_text = placeholder
	le.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 46.0 * k))
	le.alignment = HORIZONTAL_ALIGNMENT_CENTER
	le.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(le, "body", ThemeFactory.fs("body", k))
	le.add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])
	# Placeholder at a readable-but-distinct weight: the shared muted tone
	# washed out on white at phone sizes. (Theme item is
	# `font_placeholder_color`; the old `font_color_placeholder` name never
	# applied anywhere, so every field fell back to the pale theme default.)
	le.add_theme_color_override("font_placeholder_color", Color("42566B"))
	le.add_theme_color_override("caret_color", ThemeFactory.COLORS["blue_600"])

	var normal := _input_style(ThemeFactory.COLORS["white"], ThemeFactory.COLORS["charcoal_500"], k)
	le.add_theme_stylebox_override("normal", normal)
	var focus := _input_style(Color(1, 1, 1, 1), ThemeFactory.COLORS["blue_600"], k)
	le.add_theme_stylebox_override("focus", focus)
	var invalid := _input_style(Color(1, 0.93, 0.92, 1), ThemeFactory.COLORS["coral_500"], k)
	le.add_theme_stylebox_override("read_only", invalid)
	return le

## Restores an `input_plate` to its normal (unfocused) styling.
##
## Public counterpart to the private `_input_style`, so a screen that marks a
## field invalid can put it back. `UIKit.mark_input_valid` is not a substitute:
## it draws a different, more rounded plate, so swapping a `RefUI` input over to it
## changes the field's geometry mid-form.
static func input_plate_neutral(le: LineEdit, k: float = 1.0) -> void:
	if not is_instance_valid(le):
		return
	le.add_theme_stylebox_override("normal",
		_input_style(ThemeFactory.COLORS["white"],
			ThemeFactory.COLORS["charcoal_500"], k))
	le.add_theme_stylebox_override("focus",
		_input_style(Color(1, 1, 1, 1), ThemeFactory.COLORS["blue_600"], k))

## Marks an `input_plate` as rejected: a coral border on a warm background.
static func input_plate_invalid(le: LineEdit, k: float = 1.0) -> void:
	if not is_instance_valid(le):
		return
	le.add_theme_stylebox_override("normal",
		_input_style(Color(1, 0.93, 0.92, 1), ThemeFactory.COLORS["coral_500"], k))
	le.add_theme_stylebox_override("focus",
		_input_style(Color(1, 0.96, 0.95, 1), ThemeFactory.COLORS["coral_500"], k))

static func _input_style(bg: Color, border: Color, k: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(ThemeFactory.radius("sm"))
	sb.content_margin_left = int(14 * k)
	sb.content_margin_right = int(14 * k)
	sb.content_margin_top = int(9 * k)
	sb.content_margin_bottom = int(9 * k)
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = border
	return sb

# ------------------------------------------------------------------ layout

## Full-screen page: [ScrollContainer, VBoxContainer] with the given body
## colour already applied. Returns the VBox to fill.
static func peach_page(k: float = 1.0) -> Array:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	peach_body(root)
	# Every page built through this helper now sits in the same bright world as
	# the menu screens. `detail` is off: a reading page wants the sky wash and
	# horizon, not an instrument skyline behind its text.
	WorldScene.field(root, k, false)
	var sc := UIKit.scroll_page(VBoxContainer.new())
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(sc)
	var vb := sc.get_child(0) as VBoxContainer
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", int(10 * k))
	return [root, sc, vb]

## Non-scrolling variant for screens that must always fit exactly.
static func fixed_page(k: float = 1.0) -> Array:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	peach_body(root)
	WorldScene.field(root, k, false)
	var m := MarginContainer.new()
	m.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_theme_constant_override("margin_left",
		int(float(ThemeFactory.SCREEN_MARGIN) * k))
	m.add_theme_constant_override("margin_right",
		int(float(ThemeFactory.SCREEN_MARGIN) * k))
	m.add_theme_constant_override("margin_top", int(10 * k))
	m.add_theme_constant_override("margin_bottom", int(10 * k))
	root.add_child(m)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", ThemeFactory.sp("sm", k))
	m.add_child(vb)
	return [root, m, vb]

## Soft contact shadow cast by a vehicle onto the ground.
##
## Drawn as three stacked ellipses with falling alpha, which approximates a
## blurred contact patch far more cheaply than a real shadow. It is anchored to
## the same ground line the wheels are seated on and sized from the vehicle's
## contact span, so it cannot drift away from the tyres the way a fixed offset
## decoration does.
##
## The ellipse is built as an explicit polygon rather than a `draw_circle`
## under a squashed transform: that transform scales BOTH axes of the radius,
## which produced a blob several times too tall and offset upward.
static func contact_shadow(ci: CanvasItem, centre_x: float, ground_y: float,
		half_width: float, vehicle_h: float) -> void:
	if ci == null or half_width <= 0.0:
		return
	# Half-height: proportional to the vehicle, so a bus casts a broader patch
	# than a car, but always shallow - a contact shadow is a thin band.
	var base_h: float = clampf(vehicle_h * 0.048, 1.5, 7.0)
	# Widest and faintest first, then tightening and darkening towards the
	# contact line: that layering is what reads as a soft edge.
	var layers := [
		[1.00, 1.00, 0.09],
		[0.78, 0.74, 0.14],
		[0.50, 0.52, 0.20],
	]
	for l in layers:
		var w: float = half_width * float(l[0])
		var h: float = base_h * float(l[1])
		ci.draw_colored_polygon(
			_ellipse(Vector2(centre_x, ground_y - h * 0.35), w, h), Color(0, 0, 0, float(l[2])))

## Points of an axis-aligned ellipse, as a closed polygon.
static func _ellipse(centre: Vector2, half_w: float, half_h: float,
		steps: int = 22) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in steps:
		var a: float = TAU * float(i) / float(steps)
		pts.append(centre + Vector2(cos(a) * half_w, sin(a) * half_h))
	return pts

## Force arrow with a labelled magnitude, drawn into `ci`.
##
## Static and taking the target canvas item so the same primitive can be used
## from a screen's own `_draw()` and from a dedicated overlay node. The label
## is placed above the shaft's midpoint, clear of the arrowhead, so it stays
## legible where the arrow passes over a character.
static func force_arrow(ci: CanvasItem, from: Vector2, dir: Vector2,
		length: float, col: Color, label: String) -> void:
	if ci == null or length <= 0.0:
		return
	var d := dir.normalized()
	var head: float = length * 0.22
	var tip := from + d * length
	ci.draw_line(from, tip, col, 4.0, true)
	ci.draw_line(tip, tip - d * head + Vector2(-d.y, d.x) * head * 0.55, col, 4.0, true)
	ci.draw_line(tip, tip - d * head - Vector2(-d.y, d.x) * head * 0.55, col, 4.0, true)
	var mid := from + d * (length * 0.52)
	var font := ThemeFactory.font(&"black")
	var fs := 15
	var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	ci.draw_string(font, Vector2(mid.x - w * 0.5, mid.y - 9.0), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)