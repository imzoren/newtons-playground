class_name AdventurePanel
extends PanelContainer

## The parchment settings board the Settings screen is built from.
##
## One panel is: a warm cream board with a gold rim and a soft cast, a navy-blue
## title ribbon across its top-left carrying a white pictogram and the section
## name, and the caller's own content in the body below the ribbon.
##
## It is a PanelContainer so the body is laid out by the engine (the stylebox
## carries the margins, including the band the ribbon occupies), and the ribbon
## is drawn in `_draw`, over that stylebox. That keeps every panel a real
## container - the content can be any control tree - while the ribbon is art
## rather than another layout box.
##
## The two plate builders here are the two control shapes the screen uses
## repeatedly: `option` (a cream or blue selectable plate, checkmark when
## selected) and `action` (a rounded footer action, cream or coral). The
## pictograms are drawn from primitives in `draw_glyph`, so the whole screen
## speaks one icon language without adding any new image assets.
##
## Nothing here reads game data, and nothing animates on its own.

const BOARD := Color("FDF4DE")
const BOARD_EDGE := Color("E0A93B")
const BOARD_EDGE_DEEP := Color("B97C15")
const BOARD_BEVEL := Color("FFF3C6")
const RIBBON := Color("1D5FA8")
const RIBBON_DEEP := Color("11406F")
const RIBBON_LIGHT := Color("2E78C4")
const INK := Color("12355B")
const CREAM := Color("FFFBEE")
const CREAM_EDGE := Color("C9A15A")
const SELECT := Color("1467B4")
const SELECT_DEEP := Color("0E4E8A")

var k: float = 1.0
var title_text: String = ""
var glyph: String = ""
var header_h: float = 30.0

## Board tints. Settings keeps the defaults; the Vocabulary concept boards pass
## their own cream/green/lavender palette so Definition, Example and Tagalog
## meaning read as three different kinds of information at a glance while every
## board still shares the same bevel, ribbon and shadow construction.
var board_color: Color = BOARD
var board_edge: Color = BOARD_EDGE
var board_bevel: Color = BOARD_BEVEL
var ribbon_color: Color = RIBBON
var ribbon_deep: Color = RIBBON_DEEP
var ribbon_light: Color = RIBBON_LIGHT

var _title_font: Font
var _title: Label
var _title_wrap: Control
var _content_top: float = 40.0
var _content_left: float = 17.0
var _ribbon_rect := Rect2()
var _icon_rect := Rect2()


## The board, with its ribbon and margins already applied. The caller adds ONE
## content child (usually a VBoxContainer) and it lands inside the body.
##
## `board`, `edge` and `ribbon` are optional tints for boards that need to say
## something with colour (Definition blue, Example green, Tagalog purple). The
## defaults reproduce the Settings board exactly.
static func make(title: String, glyph_kind: String, kk: float,
		board: Color = BOARD, edge: Color = BOARD_EDGE,
		ribbon: Color = RIBBON) -> AdventurePanel:
	var p := AdventurePanel.new()
	p.k = kk
	p.title_text = title
	p.glyph = glyph_kind
	p.header_h = maxf(24.0, 31.0 * kk)
	p.board_color = board
	p.board_edge = edge
	p.board_bevel = board.lightened(0.42)
	p.ribbon_color = ribbon
	p.ribbon_deep = ribbon.darkened(0.28)
	p.ribbon_light = ribbon.lightened(0.16)

	var sb := StyleBoxFlat.new()
	sb.bg_color = p.board_color
	sb.set_corner_radius_all(int(maxf(11.0, 15.0 * kk)))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = p.board_edge
	sb.content_margin_left = int(maxf(12.0, 17.0 * kk))
	sb.content_margin_right = int(maxf(12.0, 17.0 * kk))
	sb.content_margin_top = int(p.header_h + maxf(7.0, 9.0 * kk))
	sb.content_margin_bottom = int(maxf(10.0, 13.0 * kk))
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	p._content_left = float(sb.content_margin_left)
	p._content_top = float(sb.content_margin_top)
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	_title_font = ThemeFactory.font(&"black")
	# The ribbon title lives inside a plain Control, NOT directly inside this
	# PanelContainer: a container lays every child into its content rect, which
	# would drag the title out of the ribbon and into the body. The wrapper is
	# laid out (harmlessly) while the Label inside it keeps the rect the ribbon
	# layout gives it, in the band above the body.
	_title_wrap = Control.new()
	_title_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_title_wrap)
	# The section name is a real Label, not drawn text: it reaches the text-size
	# setting and it is readable, which drawn text would not be.
	_title = Label.new()
	_title.text = title_text
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.clip_text = true
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_title.add_theme_font_override("font", _title_font)
	TextScale.apply_to(_title, "section",
		maxi(10, int(clampf(header_h * 0.50, 9.0, 19.0))))
	_title.add_theme_color_override("font_color", CREAM)
	_title.add_theme_color_override("font_shadow_color", Color(0.04, 0.13, 0.24, 0.5))
	_title.add_theme_constant_override("shadow_offset_x", 1)
	_title.add_theme_constant_override("shadow_offset_y", 1)
	_title_wrap.add_child(_title)
	resized.connect(_layout_ribbon)
	_layout_ribbon()


## Fits the ribbon and its label to the current width, shrinking the title
## rather than letting a long localised name run past the ribbon.
func _layout_ribbon() -> void:
	if _title == null or size.x < 40.0 or size.y < 24.0:
		return
	var hh: float = header_h
	var pad: float = maxf(7.0, 9.0 * k)
	var icon_s: float = hh * 0.64
	var avail: float = size.x - maxf(14.0, 20.0 * k)
	# The band is taller than the type, so the learner's text size applies
	# here too; the loop below still shrinks a long name until it fits.
	var fs := int(clampf(hh * 0.50 * TextScale.factor(), 9.0, 19.0))
	var tw: float = _title_font.get_string_size(title_text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	while fs > 8 and pad * 2.0 + icon_s + 7.0 + tw > avail:
		fs -= 1
		tw = _title_font.get_string_size(title_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var rw: float = minf(avail, pad * 2.0 + icon_s + 7.0 + tw)
	_ribbon_rect = Rect2(maxf(7.0, 9.0 * k) - 4.0, 2.0, rw, hh)
	_icon_rect = Rect2(_ribbon_rect.position.x + pad - 2.0,
		_ribbon_rect.position.y + (hh - icon_s) * 0.5, icon_s, icon_s)
	var tx: float = _icon_rect.end.x + 7.0
	TextScale.apply_fitted(_title, fs)
	# The wrapper sits at the content rect, so the ribbon's band is a negative
	# offset from it.
	_title.position = Vector2(tx - _content_left,
		_ribbon_rect.position.y - _content_top)
	_title.size = Vector2(maxf(10.0, _ribbon_rect.end.x - tx - 5.0), hh)
	queue_redraw()


func _draw() -> void:
	if size.x < 40.0 or size.y < 30.0:
		return
	# Inner light bevel, so the board is a carved plaque rather than a filled
	# rounded rectangle.
	var bevel := StyleBoxFlat.new()
	bevel.bg_color = Color(0, 0, 0, 0)
	bevel.border_width_left = 1
	bevel.border_width_right = 1
	bevel.border_width_top = 1
	bevel.border_width_bottom = 1
	bevel.border_color = board_bevel
	bevel.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	draw_style_box(bevel, Rect2(5.0, 5.0, size.x - 10.0, size.y - 10.0))

	if title_text.is_empty() or _ribbon_rect.size.x < 20.0:
		return
	_ribbon()


## The section ribbon: navy capsule and white pictogram (the title itself is
## the Label laid out by `_layout_ribbon`).
func _ribbon() -> void:
	var hh: float = _ribbon_rect.size.y
	var rr: Rect2 = _ribbon_rect

	var shadow := StyleBoxFlat.new()
	shadow.bg_color = Color(0.05, 0.16, 0.28, 0.22)
	shadow.set_corner_radius_all(int(hh * 0.34))
	draw_style_box(shadow, Rect2(rr.position + Vector2(0.0, 2.0), rr.size))

	var body := StyleBoxFlat.new()
	body.bg_color = ribbon_color
	body.set_corner_radius_all(int(hh * 0.34))
	body.border_width_left = 2
	body.border_width_right = 2
	body.border_width_top = 2
	body.border_width_bottom = 2
	body.border_color = ribbon_deep
	draw_style_box(body, rr)

	var gloss := StyleBoxFlat.new()
	gloss.bg_color = Color(ribbon_light, 0.85)
	gloss.set_corner_radius_all(int(hh * 0.26))
	draw_style_box(gloss, Rect2(rr.position + Vector2(3.0, 2.0),
		Vector2(rr.size.x - 6.0, hh * 0.34)))

	if not glyph.is_empty():
		draw_glyph(self, glyph, _icon_rect, Color(1, 1, 1, 0.95),
			maxf(1.3, 1.7 * k))


## A selectable setting plate: cream with a gold rim when idle, filled blue with
## a white tick when chosen.
static func option(text: String, selected: bool, kk: float) -> Button:
	var b := Button.new()
	b.text = ("\u2713  %s" if selected else "%s") % text
	b.custom_minimum_size = Vector2(maxf(74.0, 96.0 * kk), maxf(44.0, 46.0 * kk))
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = true
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(b, "button", maxi(12, int(round(16.0 * kk))))
	# The plate is never narrower than its own label, at any text size: the
	# text-size setting must not turn a selectable plate into a clipped stub.
	_fit_width(b, 2.0 * maxf(6.0, 9.0 * kk) + 10.0)
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, CREAM if selected else INK)

	b.add_theme_stylebox_override("normal", _option_style(selected, kk, 0.0))
	b.add_theme_stylebox_override("hover", _option_style(selected, kk, 0.06))
	b.add_theme_stylebox_override("pressed", _option_style(selected, kk, -0.10))
	var focus := _option_style(selected, kk, 0.0)
	focus.border_color = ThemeFactory.COLORS["blue_500"]
	focus.set_border_width_all(3)
	b.add_theme_stylebox_override("focus", focus)
	b.add_theme_stylebox_override("disabled", _option_style(selected, kk, 0.0))
	Motion.make_interactive(b, 0.96, 1.03)
	return b


static func _option_style(selected: bool, kk: float, lighten: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var bg: Color = SELECT if selected else CREAM
	if lighten > 0.0:
		bg = bg.lightened(lighten)
	elif lighten < 0.0:
		bg = bg.darkened(-lighten)
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(7.0, 9.0 * kk)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = SELECT_DEEP if selected else CREAM_EDGE
	sb.content_margin_left = int(maxf(6.0, 9.0 * kk))
	sb.content_margin_right = int(maxf(6.0, 9.0 * kk))
	sb.content_margin_top = int(maxf(3.0, 5.0 * kk))
	sb.content_margin_bottom = int(maxf(3.0, 5.0 * kk))
	return sb


## A footer action: rounded, dimensional, with a pictogram at its leading edge.
## `tone` is "cream" (the three quiet actions) or "coral" (Quit Game).
static func action(text: String, glyph_kind: String, kk: float,
		tone: String = "cream") -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(maxf(96.0, 132.0 * kk), maxf(44.0, 46.0 * kk))
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = true
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "button", maxi(11, int(round(15.0 * kk))))
	var danger: bool = tone == "coral"
	var fg: Color = Color("FFFFFF") if danger else INK
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, fg)
	b.add_theme_stylebox_override("normal", _action_style(danger, kk, 0.0))
	b.add_theme_stylebox_override("hover", _action_style(danger, kk, 0.07))
	b.add_theme_stylebox_override("pressed", _action_style(danger, kk, -0.10))
	var focus := _action_style(danger, kk, 0.0)
	focus.border_color = Color("FFFFFF") if danger \
		else ThemeFactory.COLORS["blue_500"]
	b.add_theme_stylebox_override("focus", focus)
	# Room for the pictogram at the leading edge, so the label never sits on it.
	b.add_theme_constant_override("icon_max_width", int(maxf(15.0, 19.0 * kk)))
	if glyph_kind.is_empty():
		for st in ["normal", "hover", "pressed", "focus"]:
			var box := b.get_theme_stylebox(st) as StyleBoxFlat
			if box != null:
				box.content_margin_left = int(maxf(10.0, 14.0 * kk))
	if not glyph_kind.is_empty():
		var g := Glyph.new()
		g.kind = glyph_kind
		g.color = Color(1, 1, 1, 0.95) if danger else INK
		g.stroke = maxf(1.5, 2.0 * kk)
		g.anchor_left = 0.0
		g.anchor_right = 0.0
		g.anchor_top = 0.5
		g.anchor_bottom = 0.5
		var side: float = maxf(15.0, 19.0 * kk)
		g.offset_left = maxf(11.0, 15.0 * kk)
		g.offset_right = g.offset_left + side
		g.offset_top = -side * 0.5
		g.offset_bottom = side * 0.5
		b.add_child(g)
	# Minimum widths below the touch floor would fail the layout audit, so the
	# floor wins at every scale.
	b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, 96.0)
	# ...and the label wins over the floor, at every text size.
	_fit_width(b, (maxf(30.0, 38.0 * kk) if not glyph_kind.is_empty()
		else maxf(10.0, 14.0 * kk)) + maxf(10.0, 14.0 * kk) + 10.0)
	Motion.make_interactive(b, 0.97, 1.02)
	return b


## Grows a plate to its own label, measured with the font and size it will
## actually draw with (the text-size setting has already been applied by the
## time this runs). `extra` is the horizontal chrome the stylebox adds.
static func _fit_width(b: Button, extra: float) -> void:
	var f: Font = b.get_theme_font("font")
	var fs: int = b.get_theme_font_size("font_size")
	if f == null or fs <= 0:
		return
	var tw: float = f.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, ceilf(tw) + extra)


static func _action_style(danger: bool, kk: float, lighten: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var bg: Color = Color("E4543C") if danger else Color("DCEAFA")
	if lighten > 0.0:
		bg = bg.lightened(lighten)
	elif lighten < 0.0:
		bg = bg.darkened(-lighten)
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(14.0, 20.0 * kk)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = Color("A32C1E") if danger else Color("8FB6DC")
	sb.content_margin_left = int(maxf(30.0, 38.0 * kk))
	sb.content_margin_right = int(maxf(10.0, 14.0 * kk))
	sb.content_margin_top = int(maxf(4.0, 6.0 * kk))
	sb.content_margin_bottom = int(maxf(4.0, 6.0 * kk))
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	return sb


## The graphics-quality value chip. An OptionButton keeps the existing three
## levels and their existing behaviour, and reads as the reference's dropdown;
## its default arrow is replaced by a drawn chevron so the whole control is one
## visual family.
static func quality_picker(current: int, kk: float) -> OptionButton:
	var b := OptionButton.new()
	b.custom_minimum_size = Vector2(maxf(110.0, 132.0 * kk), maxf(44.0, 44.0 * kk))
	b.fit_to_longest_item = true
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = true
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(b, "button", maxi(11, int(round(15.0 * kk))))
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, INK)
	var sb := StyleBoxFlat.new()
	sb.bg_color = CREAM
	sb.set_corner_radius_all(int(maxf(7.0, 9.0 * kk)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = CREAM_EDGE
	sb.content_margin_left = int(maxf(8.0, 11.0 * kk))
	sb.content_margin_right = int(maxf(22.0, 26.0 * kk))
	sb.content_margin_top = int(maxf(3.0, 5.0 * kk))
	sb.content_margin_bottom = int(maxf(3.0, 5.0 * kk))
	b.add_theme_stylebox_override("normal", sb)
	var hv := sb.duplicate() as StyleBoxFlat
	hv.bg_color = Color("FFFFFF")
	b.add_theme_stylebox_override("hover", hv)
	var pr := sb.duplicate() as StyleBoxFlat
	pr.bg_color = Color("F1E3C2")
	b.add_theme_stylebox_override("pressed", pr)
	var foc := sb.duplicate() as StyleBoxFlat
	foc.border_color = ThemeFactory.COLORS["blue_500"]
	b.add_theme_stylebox_override("focus", foc)
	# A 1x1 transparent texture retires the theme arrow, and the chevron below
	# takes its place.
	var blank := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	blank.fill(Color(0, 0, 0, 0))
	b.add_theme_icon_override("arrow", ImageTexture.create_from_image(blank))
	var chev := Glyph.new()
	chev.kind = "chevron"
	chev.color = INK
	chev.stroke = maxf(1.5, 2.0 * kk)
	chev.anchor_left = 1.0
	chev.anchor_right = 1.0
	chev.anchor_top = 0.5
	chev.anchor_bottom = 0.5
	var side: float = maxf(9.0, 11.0 * kk)
	chev.offset_left = -side - maxf(8.0, 11.0 * kk)
	chev.offset_right = -maxf(8.0, 11.0 * kk)
	chev.offset_top = -side * 0.6
	chev.offset_bottom = side * 0.6
	b.add_child(chev)
	# The popup is the same parchment family as the chip.
	var popup := b.get_popup()
	popup.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_fitted(popup,
		TextScale.px("body", maxi(11, int(round(15.0 * kk)))))
	popup.add_theme_color_override("font_color", INK)
	popup.add_theme_color_override("font_hover_color", INK)
	popup.add_theme_stylebox_override("panel", _option_style(false, kk, 0.0))
	popup.add_theme_stylebox_override("hover", _option_style(true, kk, 0.0))
	return b


## Pictograms, drawn from primitives in a unit box so one implementation serves
## the ribbon, the footer actions and the quality chevron.
static func draw_glyph(ci: CanvasItem, kind: String, box: Rect2, col: Color,
		lw: float = 2.0) -> void:
	if box.size.x < 6.0 or box.size.y < 6.0:
		return
	var d: float = minf(box.size.x, box.size.y)
	var o: Vector2 = box.position + (box.size - Vector2(d, d)) * 0.5
	var p := func(x: float, y: float) -> Vector2:
		return o + Vector2(x, y) * d
	var w: float = maxf(1.2, lw)
	match kind:
		"user":
			ci.draw_arc(p.call(0.5, 0.30) as Vector2, d * 0.17, 0.0, TAU, 20, col, w)
			ci.draw_arc(p.call(0.5, 0.92) as Vector2, d * 0.30, PI, TAU, 20, col, w)
		"users":
			ci.draw_arc(p.call(0.34, 0.32) as Vector2, d * 0.14, 0.0, TAU, 16, col, w)
			ci.draw_arc(p.call(0.34, 0.92) as Vector2, d * 0.26, PI, TAU, 16, col, w)
			ci.draw_arc(p.call(0.74, 0.38) as Vector2, d * 0.12, 0.0, TAU, 16, col, w)
			ci.draw_arc(p.call(0.74, 0.96) as Vector2, d * 0.22, PI, TAU, 16, col, w)
		"monitor":
			ci.draw_rect(Rect2(p.call(0.10, 0.16) as Vector2, Vector2(d * 0.80, d * 0.50)),
				col, false, w)
			ci.draw_line(p.call(0.50, 0.66), p.call(0.50, 0.80), col, w, true)
			ci.draw_line(p.call(0.30, 0.82), p.call(0.70, 0.82), col, w, true)
		"speaker":
			ci.draw_colored_polygon(PackedVector2Array([
				p.call(0.12, 0.40), p.call(0.30, 0.40), p.call(0.50, 0.20),
				p.call(0.50, 0.80), p.call(0.30, 0.60), p.call(0.12, 0.60)]), col)
			ci.draw_arc(p.call(0.54, 0.50) as Vector2, d * 0.15, -0.9, 0.9, 16, col, w)
			ci.draw_arc(p.call(0.54, 0.50) as Vector2, d * 0.28, -0.8, 0.8, 16, col, w)
		"note":
			ci.draw_line(p.call(0.66, 0.16), p.call(0.66, 0.68), col, w, true)
			ci.draw_circle(p.call(0.53, 0.72) as Vector2, d * 0.14, col)
			ci.draw_polyline(PackedVector2Array([p.call(0.66, 0.16),
				p.call(0.84, 0.26)]), col, w, true)
		"sliders":
			for i in 3:
				var y: float = 0.26 + 0.24 * float(i)
				ci.draw_line(p.call(0.10, y), p.call(0.90, y), col, w, true)
				var x: float = 0.34 if i == 0 else (0.66 if i == 1 else 0.48)
				ci.draw_circle(p.call(x, y) as Vector2, d * 0.09, col)
		"reset":
			ci.draw_arc(p.call(0.5, 0.52) as Vector2, d * 0.30, -PI * 0.55,
				PI * 1.15, 28, col, w)
			ci.draw_colored_polygon(PackedVector2Array([
				p.call(0.18, 0.20), p.call(0.42, 0.26), p.call(0.22, 0.44)]), col)
		"cloud":
			ci.draw_circle(p.call(0.36, 0.56) as Vector2, d * 0.17, col)
			ci.draw_circle(p.call(0.56, 0.46) as Vector2, d * 0.21, col)
			ci.draw_circle(p.call(0.76, 0.58) as Vector2, d * 0.15, col)
			ci.draw_rect(Rect2(p.call(0.20, 0.56) as Vector2,
				Vector2(d * 0.56, d * 0.18)), col, true)
		"quit":
			ci.draw_polyline(PackedVector2Array([p.call(0.56, 0.14),
				p.call(0.16, 0.14), p.call(0.16, 0.86), p.call(0.56, 0.86)]),
				col, w, true)
			ci.draw_line(p.call(0.44, 0.50), p.call(0.86, 0.50), col, w, true)
			ci.draw_polyline(PackedVector2Array([p.call(0.70, 0.34),
				p.call(0.86, 0.50), p.call(0.70, 0.66)]), col, w, true)
		"chevron":
			ci.draw_polyline(PackedVector2Array([p.call(0.28, 0.38),
				p.call(0.50, 0.62), p.call(0.72, 0.38)]), col, w, true)
		"check":
			ci.draw_polyline(PackedVector2Array([p.call(0.24, 0.52),
				p.call(0.44, 0.74), p.call(0.78, 0.28)]), col, w, true)
		"text_size":
			ci.draw_line(p.call(0.18, 0.24), p.call(0.82, 0.24), col, w, true)
			ci.draw_line(p.call(0.50, 0.24), p.call(0.50, 0.86), col, w, true)
			ci.draw_line(p.call(0.34, 0.86), p.call(0.66, 0.86), col, w, true)
		"language":
			ci.draw_polyline(PackedVector2Array([p.call(0.12, 0.18),
				p.call(0.88, 0.18), p.call(0.88, 0.64), p.call(0.54, 0.64),
				p.call(0.36, 0.84), p.call(0.38, 0.64), p.call(0.12, 0.64),
				p.call(0.12, 0.18)]), col, w, true)
			ci.draw_polyline(PackedVector2Array([p.call(0.32, 0.52),
				p.call(0.50, 0.30), p.call(0.68, 0.52)]), col, w, true)
			ci.draw_line(p.call(0.39, 0.44), p.call(0.61, 0.44), col, w, true)
		"pencil":
			ci.draw_polyline(PackedVector2Array([p.call(0.22, 0.78),
				p.call(0.70, 0.30), p.call(0.80, 0.40), p.call(0.32, 0.88),
				p.call(0.16, 0.92), p.call(0.22, 0.78)]), col, w, true)
		"gear":
			ci.draw_arc(p.call(0.5, 0.5) as Vector2, d * 0.20, 0.0, TAU, 24, col, w)
			ci.draw_arc(p.call(0.5, 0.5) as Vector2, d * 0.07, 0.0, TAU, 16, col, w)
			for i in 8:
				var a: float = TAU * float(i) / 8.0
				ci.draw_line(p.call(0.5, 0.5) + Vector2(cos(a), sin(a)) * d * 0.24,
					p.call(0.5, 0.5) + Vector2(cos(a), sin(a)) * d * 0.36,
					col, w, true)
		"trophy":
			ci.draw_polyline(PackedVector2Array([p.call(0.32, 0.16),
				p.call(0.68, 0.16), p.call(0.64, 0.46), p.call(0.50, 0.60),
				p.call(0.36, 0.46), p.call(0.32, 0.16)]), col, w, true)
			ci.draw_line(p.call(0.50, 0.60), p.call(0.50, 0.80), col, w, true)
			ci.draw_line(p.call(0.34, 0.86), p.call(0.66, 0.86), col, w, true)
		"music":
			ci.draw_line(p.call(0.40, 0.18), p.call(0.40, 0.70), col, w, true)
			ci.draw_line(p.call(0.78, 0.10), p.call(0.78, 0.62), col, w, true)
			ci.draw_line(p.call(0.40, 0.18), p.call(0.78, 0.10), col, w, true)
			ci.draw_circle(p.call(0.31, 0.72) as Vector2, d * 0.10, col)
			ci.draw_circle(p.call(0.69, 0.64) as Vector2, d * 0.10, col)
		"animation":
			ci.draw_colored_polygon(PackedVector2Array([
				p.call(0.38, 0.26), p.call(0.72, 0.50), p.call(0.38, 0.74)]), col)
			ci.draw_line(p.call(0.14, 0.34), p.call(0.24, 0.34), col, w, true)
			ci.draw_line(p.call(0.10, 0.50), p.call(0.22, 0.50), col, w, true)
			ci.draw_line(p.call(0.14, 0.66), p.call(0.24, 0.66), col, w, true)
		"star":
			var pts := PackedVector2Array()
			for i in 10:
				var a: float = -PI * 0.5 + TAU * float(i) / 10.0
				var rad: float = 0.40 if i % 2 == 0 else 0.18
				pts.append(p.call(0.5, 0.5) + Vector2(cos(a), sin(a)) * d * rad)
			ci.draw_colored_polygon(pts, col)
		"book":
			# An open book: two page outlines with a spine down the middle.
			ci.draw_polyline(PackedVector2Array([p.call(0.50, 0.29),
				p.call(0.22, 0.22), p.call(0.10, 0.26), p.call(0.10, 0.72),
				p.call(0.22, 0.68), p.call(0.50, 0.77)]), col, w, true)
			ci.draw_polyline(PackedVector2Array([p.call(0.50, 0.29),
				p.call(0.78, 0.22), p.call(0.90, 0.26), p.call(0.90, 0.72),
				p.call(0.78, 0.68), p.call(0.50, 0.77)]), col, w, true)
			ci.draw_line(p.call(0.50, 0.30), p.call(0.50, 0.78), col, w, true)
		"search":
			ci.draw_arc(p.call(0.42, 0.42) as Vector2, d * 0.24, 0.0, TAU, 24,
				col, w)
			ci.draw_line(p.call(0.60, 0.60), p.call(0.84, 0.84), col, w, true)
		"help":
			# A question mark is type, so it is drawn as type rather than
			# approximated from arcs - it stays legible at every size.
			var hf: Font = ThemeFactory.font(&"black")
			var hfs: int = maxi(8, int(d * 0.92))
			ci.draw_string(hf, o + Vector2(0.0, d * 0.84), "?",
				HORIZONTAL_ALIGNMENT_CENTER, d, hfs, col)
		"bulb":
			# A lightbulb with three rays: the "worked example" pictogram.
			ci.draw_arc(p.call(0.50, 0.40) as Vector2, d * 0.22,
				PI * 0.82, PI * 2.18, 24, col, w)
			ci.draw_line(p.call(0.40, 0.58), p.call(0.42, 0.72), col, w, true)
			ci.draw_line(p.call(0.60, 0.58), p.call(0.58, 0.72), col, w, true)
			ci.draw_line(p.call(0.42, 0.74), p.call(0.58, 0.74), col, w, true)
			ci.draw_line(p.call(0.45, 0.83), p.call(0.55, 0.83), col, w, true)
			for i in 3:
				var a: float = -PI * 0.5 + (float(i) - 1.0) * 0.55
				ci.draw_line(p.call(0.50, 0.40) + Vector2(cos(a), sin(a)) * d * 0.30,
					p.call(0.50, 0.40) + Vector2(cos(a), sin(a)) * d * 0.38,
					col, w, true)
		"bus":
			# First Law vehicle: one rounded body, two windows and two wheels.
			ci.draw_rect(Rect2(p.call(0.10, 0.27) as Vector2,
				Vector2(d * 0.80, d * 0.43)), col, false, w)
			ci.draw_line(p.call(0.10, 0.47) as Vector2,
				p.call(0.90, 0.47) as Vector2, col, w, true)
			ci.draw_line(p.call(0.28, 0.34) as Vector2,
				p.call(0.42, 0.34) as Vector2, col, w, true)
			ci.draw_line(p.call(0.52, 0.34) as Vector2,
				p.call(0.70, 0.34) as Vector2, col, w, true)
			ci.draw_circle(p.call(0.29, 0.72) as Vector2, d * 0.075, col)
			ci.draw_circle(p.call(0.72, 0.72) as Vector2, d * 0.075, col)
		"cart":
			# Second Law trial cart: chassis, push handle and wheels.
			ci.draw_rect(Rect2(p.call(0.16, 0.48) as Vector2,
				Vector2(d * 0.58, d * 0.20)), col, false, w)
			ci.draw_polyline(PackedVector2Array([p.call(0.72, 0.48),
				p.call(0.88, 0.22), p.call(0.94, 0.22)]), col, w, true)
			ci.draw_line(p.call(0.24, 0.68) as Vector2,
				p.call(0.70, 0.68) as Vector2, col, w, true)
			ci.draw_circle(p.call(0.35, 0.74) as Vector2, d * 0.065, col)
			ci.draw_circle(p.call(0.60, 0.74) as Vector2, d * 0.065, col)
		"arrows":
			# Third Law pair: equal-magnitude arrows in opposite directions.
			ci.draw_line(p.call(0.12, 0.34) as Vector2,
				p.call(0.68, 0.34) as Vector2, col, w, true)
			ci.draw_polyline(PackedVector2Array([p.call(0.56, 0.20),
				p.call(0.78, 0.34), p.call(0.56, 0.48)]), col, w, true)
			ci.draw_line(p.call(0.88, 0.66) as Vector2,
				p.call(0.32, 0.66) as Vector2, col, w, true)
			ci.draw_polyline(PackedVector2Array([p.call(0.44, 0.52),
				p.call(0.22, 0.66), p.call(0.44, 0.80)]), col, w, true)
		"target":
			# A target: the "next unlock" pictogram.
			ci.draw_arc(p.call(0.50, 0.50) as Vector2, d * 0.36, 0.0, TAU, 30,
				col, w)
			ci.draw_arc(p.call(0.50, 0.50) as Vector2, d * 0.21, 0.0, TAU, 24,
				col, w)
			ci.draw_circle(p.call(0.50, 0.50) as Vector2, d * 0.075, col)
		"cap":
			# A graduation cap: the learner-level pictogram.
			ci.draw_colored_polygon(PackedVector2Array([
				p.call(0.50, 0.14), p.call(0.94, 0.34),
				p.call(0.50, 0.54), p.call(0.06, 0.34)]), col)
			ci.draw_line(p.call(0.22, 0.43), p.call(0.22, 0.64), col, w, true)
			ci.draw_line(p.call(0.78, 0.43), p.call(0.78, 0.64), col, w, true)
			ci.draw_line(p.call(0.22, 0.64), p.call(0.78, 0.64), col, w, true)
			ci.draw_line(p.call(0.78, 0.44), p.call(0.86, 0.62), col, w, true)
			ci.draw_circle(p.call(0.86, 0.65) as Vector2, d * 0.045, col)
		_:
			ci.draw_circle(p.call(0.5, 0.5) as Vector2, d * 0.28, col)


## A standalone drawn pictogram, for places a plain Control is easier than a
## Button. Its colour and stroke can be changed after construction.
class Glyph extends Control:
	var kind: String = "user"
	var color: Color = Color(1, 1, 1, 0.95)
	var stroke: float = 2.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		AdventurePanel.draw_glyph(self, kind, Rect2(Vector2.ZERO, size), color, stroke)
