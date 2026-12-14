class_name GameButtons
extends RefCounted

## The one button system for the whole game (sections 17, 18).
##
## Every control is built here so no screen invents its own style. Five roles:
##   primary   - BLUE      the main action on a screen
##   secondary - DARK NAVY white-outlined secondary action
##   danger    - CORAL     destructive / quit / reset
##   reward    - ORANGE    XP, confirm-forward, highlights
##   icon      - compact square for back / settings
##
## All of them share the same behaviour: 44px minimum touch target, a raised
## idle shadow, a lifted brighter hover, a compressed pressed state at
## PRESS_SCALE, a flat disabled state, and click SFX.

## Raised idle shadow depth, and how much it compresses on press. The depths
## themselves live in `ThemeFactory.SHADOW`; the names below are the elevation
## roles this kit uses, kept here so the two styles below read the same way.
const SHADOW_IDLE := "raised"
const SHADOW_HOVER := "hover"
const SHADOW_PRESSED := "pressed"

## Resolves a role to its base colour and border colour.
static func palette(role: String) -> Array:
	match role:
		"primary":
			return [ThemeFactory.COLORS["blue_600"], ThemeFactory.COLORS["blue_700"]]
		"secondary":
			return [ThemeFactory.COLORS["navy_700"], ThemeFactory.COLORS["white"]]
		"danger":
			return [ThemeFactory.COLORS["coral_500"], ThemeFactory.COLORS["coral_700"]]
		"reward":
			return [ThemeFactory.COLORS["orange_400"], ThemeFactory.COLORS["orange_600"]]
	return [ThemeFactory.COLORS["blue_600"], ThemeFactory.COLORS["blue_700"]]

## Builds a text button for the given role.
##
## font_colour lets a light button (orange, white-bordered navy) carry dark
## text while dark buttons keep white text.
static func make(role: String, text: String, k: float = 1.0,
		font_colour: Color = Color(-1, -1, -1, -1)) -> Button:
	var pair := palette(role)
	var base: Color = pair[0]
	var edge: Color = pair[1]
	var fg: Color = font_colour
	if fg.r < 0.0:
		fg = ThemeFactory.COLORS["navy_900"] if base.get_luminance() > 0.55 \
			else ThemeFactory.COLORS["white"]

	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 52.0 * k))
	b.clip_text = false
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "button", ThemeFactory.fs("button", k * 1.05))
	for st in ["font_color", "font_color_hover", "font_color_pressed",
			"font_focus_color"]:
		b.add_theme_color_override(st, fg)
	# The theme item is `font_disabled_color`, not `font_color_disabled`: the
	# latter is not a Button item at all, so the override was silently ignored
	# and every disabled button fell back to the theme's near-white 50% grey -
	# unreadable on the light chip this skin paints.
	b.add_theme_color_override("font_disabled_color",
		ThemeFactory.COLORS["text_muted"])

	b.add_theme_stylebox_override("normal", _style(base, edge, SHADOW_IDLE))
	b.add_theme_stylebox_override("hover",
		_style(base.lightened(0.06), edge.lightened(0.30), SHADOW_HOVER))
	b.add_theme_stylebox_override("pressed", _style(base.darkened(0.10), edge, SHADOW_PRESSED))
	b.add_theme_stylebox_override("focus",
		_style(base.lightened(0.06), ThemeFactory.COLORS["cyan_500"], SHADOW_HOVER))
	b.add_theme_stylebox_override("disabled",
		_style(ThemeFactory.COLORS["peach_300"],
			ThemeFactory.COLORS["peach_600"], "flat"))

	# Pressed scale + click SFX, shared by every role.
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.025)
	b.pressed.connect(func() -> void:
		if not b.disabled:
			AudioManager.sfx("click"))
	return b

## Builds one role skin. `elevation` is a `ThemeFactory.SHADOW` role rather than
## a pixel depth, so every button in the app sits at the same height for the
## same interaction state.
static func _style(base: Color, edge: Color, elevation: String) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = base
	sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	var w: int = ThemeFactory.stroke("hairline")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = edge
	ThemeFactory.apply_shadow(sb, elevation)
	return sb

static func primary(text: String, k: float = 1.0, base: Color = Color(-1, -1, -1, -1),
		edge: Color = Color(-1, -1, -1, -1)) -> Button:
	return _with_palette("primary", text, k, base, edge)

static func secondary(text: String, k: float = 1.0) -> Button:
	return make("secondary", text, k)

## A quiet, paper-faced action: white surface, hairline edge, dark text.
##
## Used where an action must stay reachable but must NOT compete with the
## primary action beside it - a worked example that is not selected, RESET next
## to START, a cargo counter that only adds or removes load. Solid navy for
## every one of those made the control rail read as a wall of buttons with no
## primary at all.
static func quiet(text: String, k: float = 1.0) -> Button:
	var b := make("primary", text, k)
	var base: Color = ThemeFactory.COLORS["paper"]
	var edge: Color = ThemeFactory.COLORS["paper_border"]
	var ink: Color = ThemeFactory.COLORS["text_dark"]
	for st in ["font_color", "font_color_hover", "font_color_pressed",
			"font_focus_color"]:
		b.add_theme_color_override(st, ink)
	b.add_theme_stylebox_override("normal", _style(base, edge, SHADOW_IDLE))
	b.add_theme_stylebox_override("hover",
		_style(ThemeFactory.COLORS["blue_50"], ThemeFactory.COLORS["blue_200"], SHADOW_HOVER))
	b.add_theme_stylebox_override("pressed",
		_style(ThemeFactory.COLORS["peach_300"], edge, SHADOW_PRESSED))
	b.add_theme_stylebox_override("focus",
		_style(base, ThemeFactory.COLORS["cyan_500"], SHADOW_HOVER))
	b.add_theme_stylebox_override("disabled",
		_style(ThemeFactory.COLORS["peach_200"],
			ThemeFactory.COLORS["peach_300"], "flat"))
	return b

static func danger(text: String, k: float = 1.0) -> Button:
	return make("danger", text, k)

## Cream/gold action for the secondary slot in a dialog or pause menu: the
## parchment plate from the reference, with navy text and a gold rim. It is a
## sibling of `secondary`, not a replacement, so dark chrome keeps its own tone.
static func cream(text: String, k: float = 1.0) -> Button:
	var base := Color("FFF3D6")
	var edge := Color("C98712")
	var b := make("primary", text, k)
	for st in ["font_color", "font_color_hover", "font_color_pressed",
			"font_focus_color"]:
		b.add_theme_color_override(st, Color("14304F"))
	b.add_theme_stylebox_override("normal", _style(base, edge, SHADOW_IDLE))
	b.add_theme_stylebox_override("hover",
		_style(base.lightened(0.04), edge.lightened(0.18), SHADOW_HOVER))
	b.add_theme_stylebox_override("pressed",
		_style(base.darkened(0.06), edge, SHADOW_PRESSED))
	b.add_theme_stylebox_override("focus",
		_style(base.lightened(0.04), ThemeFactory.COLORS["cyan_500"], SHADOW_HOVER))
	b.add_theme_stylebox_override("disabled",
		_style(Color("E9DFC6"), Color("B9A47A"), "flat"))
	return b

static func reward(text: String, k: float = 1.0) -> Button:
	return make("reward", text, k)

## Optional base/edge overrides, used where a screen needs a specific accent
## that still comes from the reference palette.
static func _with_palette(role: String, text: String, k: float, base: Color, edge: Color) -> Button:
	var b := make(role, text, k)
	if base.r >= 0.0:
		var fg := ThemeFactory.COLORS["navy_900"] if base.get_luminance() > 0.55 \
			else ThemeFactory.COLORS["white"]
		for st in ["font_color", "font_color_hover", "font_color_pressed",
				"font_focus_color"]:
			b.add_theme_color_override(st, fg)
		b.add_theme_stylebox_override("normal",
			_style(base, edge if edge.r >= 0.0 else base.darkened(0.25), SHADOW_IDLE))
		b.add_theme_stylebox_override("hover",
			_style(base.lightened(0.06),
				(edge if edge.r >= 0.0 else base.darkened(0.25)).lightened(0.30),
				SHADOW_HOVER))
		b.add_theme_stylebox_override("pressed",
			_style(base.darkened(0.10),
				edge if edge.r >= 0.0 else base.darkened(0.25), SHADOW_PRESSED))
		b.add_theme_stylebox_override("focus",
			_style(base.lightened(0.06), ThemeFactory.COLORS["cyan_500"], SHADOW_HOVER))
	return b

## The polished back control (brief sections 6 and 8): a rounded-square game
## button carrying the shared vector arrow, with a raised idle shadow, a lift
## on hover and a compressed press. Deliberately not a browser back button.
##
## `tone` selects the material, not the behaviour: `navy` for a dark chrome strip,
## `light` for the bright game world (Wave 3). Default is unchanged.
static func back(k: float = 1.0, tone: String = "navy") -> Button:
	var b := _icon_button("back", k, tone)
	b.tooltip_text = Localization.t("back")
	return b

## The single settings control (brief sections 7 and 8): one gear, one style,
## everywhere.
static func settings(k: float = 1.0, tone: String = "navy") -> Button:
	var b := _icon_button("settings", k, tone)
	b.tooltip_text = Localization.t("settings")
	return b

## Rounded-square icon button (brief section 9, "Icon" type).
##
## Every icon in the app is built here, so the body colour, corner radius,
## border, depth, hover lift and press compression cannot drift apart between
## the header, the settings rows and the home navigation.
static func icon_button(kind: String, k: float = 1.0, tone: String = "navy") -> Button:
	var b := _icon_button(kind, k, tone)
	b.tooltip_text = Localization.t(kind)
	return b

static func _icon_button(kind: String, k: float, tone: String = "navy") -> Button:
	var b := Button.new()
	# A square icon button is always a primary navigation control, so the
	# target is 48 dp - not the 44 floor. The GLYPH inside it is drawn from
	# the same 48 dp box, so the arrow and the gear both grew rather than
	# sitting in a bigger empty square.
	var side: float = maxf(ThemeFactory.TOUCH_PRIMARY, RefKit.sf(34.0, k))
	b.custom_minimum_size = Vector2(side, side)
	b.focus_mode = Control.FOCUS_ALL

	var light: bool = tone == "light"
	var base: Color = ThemeFactory.COLORS["blue_600"] if tone == "blue" \
		else ThemeFactory.COLORS["navy_700"]
	var glyph_tint: Color = ThemeFactory.COLORS["white"]

	if light:
		# A white "glass" disc on the bright field: navy glyph, soft blue rim,
		# a short warm-grey cast. The rim is what says interactive; no glow.
		var rest := ThemeFactory.COLORS["paper_deep"]
		var rim_rest: Color = ThemeFactory.COLORS["blue_300"]
		b.add_theme_stylebox_override("normal",
			_icon_style(rest, SHADOW_IDLE, rim_rest, 0.14))
		b.add_theme_stylebox_override("hover",
			_icon_style(ThemeFactory.COLORS["blue_50"], SHADOW_HOVER,
				ThemeFactory.COLORS["blue_400"], 0.16))
		b.add_theme_stylebox_override("pressed",
			_icon_style(ThemeFactory.COLORS["blue_100"], SHADOW_PRESSED,
				ThemeFactory.COLORS["blue_500"], 0.12))
		b.add_theme_stylebox_override("disabled",
			_icon_style(ThemeFactory.COLORS["off_white"], "flat",
				ThemeFactory.COLORS["paper_border"], 0.0))
		b.add_theme_stylebox_override("focus",
			_icon_style(ThemeFactory.COLORS["blue_50"], SHADOW_HOVER,
				ThemeFactory.COLORS["blue_600"], 0.16,
				ThemeFactory.stroke("thin")))
		glyph_tint = ThemeFactory.COLORS["navy_700"]
	else:
		var resting_rim := Color(ThemeFactory.COLORS["cyan_500"], 0.30)
		var live_rim := Color(ThemeFactory.COLORS["cyan_500"], 0.90)
		b.add_theme_stylebox_override("normal", _icon_style(base, SHADOW_IDLE, resting_rim))
		b.add_theme_stylebox_override("hover",
			_icon_style(base.lightened(0.08), SHADOW_HOVER, live_rim))
		b.add_theme_stylebox_override("pressed",
			_icon_style(base.darkened(0.10), SHADOW_PRESSED, live_rim))
		b.add_theme_stylebox_override("disabled",
			_icon_style(base.darkened(0.22), "flat",
				Color(ThemeFactory.COLORS["blue_300"], 0.22)))
		b.add_theme_stylebox_override("focus",
			_icon_style(base.lightened(0.08), SHADOW_HOVER,
				Color(ThemeFactory.COLORS["cyan_500"], 1.0)))

	# The glyph comes from the one icon set, so the arrow on Back, the gear on
	# Settings and every other icon share a stroke weight and a grid.
	var icon: Control = load("res://scripts/ui/game_icon.gd").new()
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Inset so the stroke never touches the button's border, and the same
	# fraction at every size, which keeps the arrow optically centred.
	var inset: int = int(round(side * 0.235))
	icon.offset_left = inset
	icon.offset_right = -inset
	icon.offset_top = inset
	icon.offset_bottom = -inset
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set("kind", kind)
	icon.set("tint", glyph_tint)
	b.add_child(icon)

	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.04)
	return b

## The shared navigation-control skin.
##
## A rounded square with a rim: quiet at rest, the rim and surface lift on
## hover/focus, and the whole control compresses on press. No glow, no gradient
## and no heavy cast - the rim is what says "interactive".
static func _icon_style(base: Color, elevation: String,
		rim: Color = Color(-1, -1, -1, -1), alpha: float = -1.0,
		width: int = -1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = base
	sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	var w: int = width if width >= 0 else ThemeFactory.stroke("hairline")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = rim if rim.r >= 0.0 \
		else Color(ThemeFactory.COLORS["cyan_500"], 0.30)
	ThemeFactory.apply_shadow(sb, elevation, alpha)
	return sb