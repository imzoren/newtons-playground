class_name IntroButton
extends RefCounted

## The hero PLAY plate on the title screen.
##
## =========================================================================
## WHY IT IS NOT `GameButtons.primary`
## =========================================================================
##
## The rest of the app is built from the shared button kit, and that is the
## right default. The title screen's START plate is the one control that has to
## carry the game's identity on its own: a thick golden body, a deep-navy rim,
## a raised cast shadow, a lit top edge and a play glyph. That is a different
## material from the blue in-app action, not a recolour of it - a gold plate
## through `GameButtons.primary` still paints the in-app surface's flat fill and
## 1px rim, which is exactly the "looks like a form" the redesign replaces.
##
## So the plate is authored once, here, using the project's own tokens, fonts
## and `Motion` helpers. Hover, press, release and the click SFX all come from
## the same shared motion language as every other control; only the skin is
## local.
##
## The BUTTON'S TEXT stays exactly `START` (localised). The automated gates
## find the control by that text, and the player reads it, so it is never
## padded with glyph characters. The play icon is a separate child Control
## drawn as vector geometry, and the label is offset with the stylebox's own
## content margin.

const GOLD := Color("#FFC845")
const GOLD_HOVER := Color("#FFD86B")
const GOLD_PRESSED := Color("#F0B02E")
const GOLD_DISABLED := Color("#E7CB93")
const NAVY := Color("#0B2B52")
const NAVY_EDGE := Color("#0A2547")
const CYAN := Color("#35D6E8")

## Builds the plate. `k` is the screen's layout scale; `refit` can update it
## when the logical viewport changes.
static func start(text: String, k: float = 1.0) -> Button:
	var b := Button.new()
	b.name = "StartButton"
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = false
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	for state in ["font_color", "font_color_hover", "font_color_pressed",
			"font_focus_color"]:
		b.add_theme_color_override(state, NAVY)
	b.add_theme_color_override("font_disabled_color", Color(NAVY, 0.55))

	_add_gloss(b)
	_add_glyph(b)
	refit(b, k)
	Motion.make_interactive(b, 0.955, 1.04)
	# Motion.make_interactive deliberately leaves buttons out of the keyboard
	# focus chain. The hero plate is the one control on this screen, so it also
	# answers focus with the same lift as hover - the focus stylebox alone would
	# be a rectangle change, not the motion language used everywhere else.
	b.focus_mode = Control.FOCUS_ALL
	b.focus_entered.connect(func() -> void: Motion.button_hover(b, 1.04))
	b.focus_exited.connect(func() -> void: Motion.button_unhover(b))
	return b

## Rebuilds the skin's metrics for a new layout scale. Safe to call often.
##
## When `width` is known, the label's content margins are solved so the play
## glyph and the word sit as ONE centred group (glyph, gap, START) instead of
## a centred word with an icon parked at the far left. `width <= 0` keeps the
## generic margins, for the moment before the plate has been laid out.
static func refit(b: Button, k: float, width: float = 0.0) -> void:
	if not is_instance_valid(b):
		return
	var base_fs: int = int(clampf(roundf(30.0 * k), 17.0, 42.0))
	TextScale.apply_to(b, "button", base_fs)
	var fs: int = b.get_theme_font_size("font_size")
	var font: Font = b.get_theme_font("font")
	var text_w: float = font.get_string_size(b.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var glyph_s: float = maxf(16.0, float(fs) * 1.15)
	var gap: float = maxf(8.0, float(fs) * 0.55)
	var left: int = int(maxf(58.0, 78.0 * k))
	var right: int = int(maxf(26.0, 34.0 * k))
	var glyph_x: float = maxf(20.0, float(left) * 0.40)
	if width > 1.0 and text_w > 0.0:
		var group: float = glyph_s + gap + text_w
		glyph_x = maxf(14.0, (width - group) * 0.5)
		left = int(round(glyph_x + glyph_s + gap))
		right = int(maxf(10.0, width - float(left) - text_w - 4.0))
	var pad_v: int = int(maxf(6.0, 10.0 * k))

	b.add_theme_stylebox_override("normal",
		_plate(GOLD, NAVY_EDGE, left, right, pad_v, 9.0, 0.40))
	b.add_theme_stylebox_override("hover",
		_plate(GOLD_HOVER, NAVY_EDGE.lightened(0.10), left, right, pad_v,
			12.0, 0.42))
	b.add_theme_stylebox_override("pressed",
		_plate(GOLD_PRESSED, NAVY_EDGE, left, right, pad_v, 4.0, 0.34))
	b.add_theme_stylebox_override("focus",
		_plate(GOLD_HOVER, CYAN, left, right, pad_v, 12.0, 0.42))
	b.add_theme_stylebox_override("disabled",
		_plate(GOLD_DISABLED, Color("#8EA8C4"), left, right, pad_v, 0.0, 0.0))

	var glyph: Control = b.get_node_or_null("PlayGlyph")
	if glyph != null:
		glyph.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
		glyph.offset_left = glyph_x
		glyph.offset_right = glyph_x + glyph_s
		glyph.offset_top = -glyph_s * 0.5
		glyph.offset_bottom = glyph_s * 0.5
		glyph.queue_redraw()

static func _plate(base: Color, edge: Color, left: int, right: int,
		pad_v: int, shadow: float, shadow_alpha: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = base
	sb.set_corner_radius_all(16)
	sb.border_width_left = 4
	sb.border_width_right = 4
	sb.border_width_top = 4
	sb.border_width_bottom = 6
	sb.border_color = edge
	sb.content_margin_left = left
	sb.content_margin_right = right
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v + 2
	if shadow > 0.0:
		sb.shadow_color = Color(0.02, 0.09, 0.20, shadow_alpha)
		sb.shadow_size = int(shadow)
		sb.shadow_offset = Vector2(0.0, shadow * 0.72)
	return sb

## The lit face of the plate: a white sheen across the upper half and a warm
## shadow along the lower edge. It is a child Control so the Button's own
## stylebox stays a single, simple material.
static func _add_gloss(b: Button) -> void:
	var gloss := Gloss.new()
	gloss.name = "Gloss"
	gloss.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gloss.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b.add_child(gloss)

static func _add_glyph(b: Button) -> void:
	var glyph := PlayGlyph.new()
	glyph.name = "PlayGlyph"
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(glyph)

## Soft lighting on the plate, inset so it can never touch the navy rim.
class Gloss extends Control:
	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 20.0 or h < 12.0:
			return
		var sheen := StyleBoxFlat.new()
		sheen.bg_color = Color(1.0, 1.0, 1.0, 0.20)
		sheen.set_corner_radius_all(12)
		draw_style_box(sheen, Rect2(6.0, 4.0, w - 12.0, h * 0.43))
		var warm := StyleBoxFlat.new()
		warm.bg_color = Color(0.62, 0.36, 0.03, 0.16)
		warm.set_corner_radius_all(10)
		draw_style_box(warm, Rect2(7.0, h * 0.76, w - 14.0, h * 0.19))

## The navy play triangle, drawn rather than typed so it cannot fall back to a
## missing-glyph box on a device without the font's geometric shapes.
class PlayGlyph extends Control:
	func _draw() -> void:
		var s: float = minf(size.x, size.y)
		if s < 4.0:
			return
		var c := size * 0.5
		var a := s * 0.40
		var pts := PackedVector2Array([
			c + Vector2(-a * 0.75, -a),
			c + Vector2(-a * 0.75, a),
			c + Vector2(a * 0.95, 0.0),
		])
		draw_colored_polygon(pts, IntroButton.NAVY)
