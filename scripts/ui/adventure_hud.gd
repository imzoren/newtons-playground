class_name AdventureHud
extends RefCounted

## The floating adventure-game HUD pieces: a chunky cream/gold BACK plate, a
## square icon plate for Settings and Progress, the gold XP pill and the
## parchment title banner with its navy sign.
##
## These are the pieces Session Select and the Learning Hub both wear, drawn
## from one palette so the two chapters of the world cannot drift apart. They
## are builders, not a scene: each returns a plain Button or Control that the
## screen places and connects itself, which keeps navigation ownership on the
## screen that owns the route.
##
## Every plate keeps a 44 px minimum in its own axis. Nothing here reads or
## writes game data; the XP pill reads `GameState.total_xp` and nothing else.

const PARCHMENT := Color("FFF3D6")
const PARCHMENT_DEEP := Color("F8E6BC")
const PARCHMENT_EDGE := Color("E7C47A")
const GOLD := Color("F3B93D")
const GOLD_DEEP := Color("C98712")
const GOLD_LIGHT := Color("FFE08A")
const NAVY := Color("14304F")
const NAVY_TAB := Color("102C4E")
const BLUE := Color("1E7DCC")


## The plate face every navigation control wears: cream, deep-gold rim, inner
## bevel and a light cast.
static func plate_style(bg: Color, border: Color, k: float,
		pressed: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(12.0, 15.0 * k)))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = border
	sb.content_margin_left = int(maxf(10.0, 16.0 * k))
	sb.content_margin_right = int(maxf(12.0, 18.0 * k))
	sb.content_margin_top = int(maxf(6.0, 9.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 9.0 * k))
	ThemeFactory.apply_shadow(sb, "pressed" if pressed else "raised", 0.16)
	return sb


static func _dress(b: Button, k: float) -> void:
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = false
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_stylebox_override("normal", plate_style(PARCHMENT, GOLD_DEEP, k))
	b.add_theme_stylebox_override("hover", plate_style(Color("FFF8E6"), GOLD_DEEP, k))
	b.add_theme_stylebox_override("pressed", plate_style(PARCHMENT_DEEP, GOLD_DEEP, k, true))
	b.add_theme_stylebox_override("focus", plate_style(Color("FFF8E6"), BLUE, k))
	var art := PlateArt.new()
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.k = k
	b.add_child(art)
	Motion.make_interactive(b, 0.97, 1.025)


## The BACK control: cream plate, deep-gold rim, arrow glyph, extrabold label.
static func back_plate(k: float) -> Button:
	var b := Button.new()
	b.name = "BackPlate"
	b.tooltip_text = Localization.t("back")
	b.text = "  %s" % Localization.t("back").to_upper()
	b.custom_minimum_size = Vector2(maxf(96.0, 146.0 * k), maxf(44.0, 52.0 * k))
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "button", maxi(13, int(round(17.0 * k))))
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, NAVY)
	b.icon = load("res://assets/icons/lucide/back.svg")
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", int(maxf(17.0, 23.0 * k)))
	b.add_theme_constant_override("h_separation", int(maxf(6.0, 9.0 * k)))
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color",
			"icon_focus_color"]:
		b.add_theme_color_override(st, NAVY)
	_dress(b, k)
	return b


## A square cream/gold plate carrying one line icon: Settings or Progress.
static func icon_plate(icon_path: String, tooltip: String, k: float) -> Button:
	var b := Button.new()
	var side: float = maxf(44.0, 52.0 * k)
	b.custom_minimum_size = Vector2(side, side)
	b.tooltip_text = tooltip
	b.icon = load(icon_path)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", int(maxf(18.0, 23.0 * k)))
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color",
			"icon_focus_color"]:
		b.add_theme_color_override(st, NAVY)
	_dress(b, k)
	return b


## The gold XP pill: a star and the learner's stored total.
static func xp_pill(k: float) -> Control:
	var wrap := PanelContainer.new()
	wrap.name = "XpPill"
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.custom_minimum_size = Vector2(0.0, maxf(34.0, 40.0 * k))
	var sb := StyleBoxFlat.new()
	sb.bg_color = GOLD
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD_DEEP
	sb.content_margin_left = int(maxf(6.0, 9.0 * k))
	sb.content_margin_right = int(maxf(9.0, 13.0 * k))
	sb.content_margin_top = int(maxf(2.0, 4.0 * k))
	sb.content_margin_bottom = int(maxf(2.0, 4.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.14)
	wrap.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	wrap.add_child(row)

	var star := StarGlyph.new()
	star.custom_minimum_size = Vector2(maxf(12.0, 15.0 * k), maxf(12.0, 15.0 * k))
	star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	star.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(star)

	var label := UIKit.label("%d %s" % [GameState.total_xp,
		Localization.t("xp_short").to_upper()],
		maxi(10, int(round(13.0 * k))), NAVY, &"black")
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TextScale.apply_to_label(label, "label", maxi(10, int(round(13.0 * k))))
	row.add_child(label)
	return wrap


## A small cream/gold plate carrying the saved avatar and the learner's actual
## name, or null when there is no profile. The name is a real Label with an
## ellipsis overrun, so a long name shortens instead of widening the HUD.
static func identity_chip(k: float, available_width: float = 720.0) -> Control:
	if not GameState.has_profile \
			or GameState.student_name.strip_edges().is_empty():
		return null
	var chip := PanelContainer.new()
	chip.name = "IdentityChip"
	chip.tooltip_text = GameState.student_name
	chip.custom_minimum_size = Vector2(
		clampf(available_width * 0.18, 118.0, 224.0),
		maxf(38.0, 44.0 * k))
	var sb := StyleBoxFlat.new()
	sb.bg_color = PARCHMENT
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD_DEEP
	sb.content_margin_left = int(maxf(4.0, 6.0 * k))
	sb.content_margin_right = int(maxf(6.0, 9.0 * k))
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	chip.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(row)

	var side: float = maxf(24.0, 30.0 * k)
	var avatar := TextureRect.new()
	avatar.custom_minimum_size = Vector2(side, side)
	avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	avatar.texture = ProfileStore.avatar_texture(GameState.student_avatar)
	avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	avatar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(avatar)

	var name_label := UIKit.label(GameState.student_name,
		maxi(9, int(round(11.0 * k))), NAVY, &"bold")
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(name_label)
	return chip


## The parchment title banner: leaf-framed board, inner gold bevel, navy sign
## across the top carrying the app name, and the screen's question in black caps.
##
## Returns a Control whose size the caller sets; the board, sign and foliage are
## drawn, the question is a real Label so the text-size setting reaches it.
##
## `glyph` draws one pictogram to the left of the title (Settings wears its
## gear there), and `subtitle` adds the small gold-edged chip under the board.
## Both default to off, so the Learning Hub's banner is unchanged.
static func banner(title: String, tab_text: String, k: float,
		glyph: String = "", subtitle: String = "",
		glyph_color: Color = Color("2C6FB5")) -> Control:
	var b := Banner.new()
	b.name = "TitleBanner"
	b.k = k
	b.title_text = title.to_upper()
	b.tab_text = tab_text.to_upper()
	b.glyph_kind = glyph
	b.subtitle_text = subtitle.to_upper()
	b.glyph_color = glyph_color
	return b


## The inner bevel and studs every plate carries, so a plate is never a flat
## rounded rectangle.
class PlateArt extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x < 8.0 or size.y < 8.0:
			return
		var inset := maxf(4.0, 6.0 * k)
		var bevel := StyleBoxFlat.new()
		bevel.bg_color = Color(0, 0, 0, 0)
		bevel.border_width_left = 1
		bevel.border_width_right = 1
		bevel.border_width_top = 1
		bevel.border_width_bottom = 1
		bevel.border_color = Color(AdventureHud.GOLD_LIGHT, 0.75)
		bevel.set_corner_radius_all(int(maxf(8.0, 11.0 * k)))
		draw_style_box(bevel, Rect2(inset, inset, size.x - inset * 2.0,
			size.y - inset * 2.0))
		var stud := maxf(1.5, 2.0 * k)
		for p in [Vector2(inset * 2.2, inset * 2.4),
				Vector2(size.x - inset * 2.2, inset * 2.4),
				Vector2(size.x * 0.5, size.y - inset * 2.2)]:
			draw_circle(p, stud, Color(AdventureHud.GOLD, 0.80))


class StarGlyph extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 4.0:
			return
		var c: Vector2 = size * 0.5
		var pts := PackedVector2Array()
		for i in 10:
			var a := -PI * 0.5 + TAU * float(i) / 10.0
			var r: float = d * 0.5 if i % 2 == 0 else d * 0.22
			pts.append(c + Vector2(cos(a), sin(a)) * r)
		draw_colored_polygon(pts, Color(AdventureHud.GOLD_DEEP))
		var inner := PackedVector2Array()
		for i in 10:
			var a := -PI * 0.5 + TAU * float(i) / 10.0
			var r: float = d * 0.40 if i % 2 == 0 else d * 0.17
			inner.append(c + Vector2(cos(a), sin(a)) * r)
		draw_colored_polygon(inner, Color("FFF6D2"))


class Banner extends Control:
	var k: float = 1.0
	var title_text: String = ""
	var tab_text: String = ""
	var glyph_kind: String = ""
	var subtitle_text: String = ""
	var glyph_color: Color = Color("2C6FB5")

	var _title: Label
	var _tab_h: float = 18.0
	var _body_y: float = 16.0
	var _body_h: float = 60.0
	var _chip_h: float = 0.0
	var _gear_rect := Rect2()
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_title = Label.new()
		_title.text = title_text
		_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_title.add_theme_font_override("font", ThemeFactory.font(&"black"))
		_title.add_theme_color_override("font_color", AdventureHud.NAVY)
		_title.add_theme_color_override("font_shadow_color", Color(1, 1, 1, 0.35))
		_title.add_theme_constant_override("shadow_offset_x", 1)
		_title.add_theme_constant_override("shadow_offset_y", 1)
		_title.clip_text = true
		_title.autowrap_mode = TextServer.AUTOWRAP_OFF
		_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_title)
		resized.connect(_layout)
		_layout()

	func _layout() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 24.0:
			return
		var has_tab: bool = not tab_text.is_empty()
		_tab_h = clampf(h * 0.21, 12.0, 26.0) if has_tab else 0.0
		_body_y = _tab_h * 0.78 if has_tab else 0.0
		_chip_h = 0.0 if subtitle_text.is_empty() \
			else clampf(h * 0.24, 13.0, 22.0)
		_body_h = h - _body_y - _chip_h * 0.55
		if _title != null:
			var side := _body_h * 0.62
			var area: float = w - side * 1.10
			var factor := TextScale.factor()
			var fs := int(clampf(_body_h * 0.50 * factor, 11.0, 40.0))
			var f := ThemeFactory.font(&"black")
			var gear: float = _body_h * 0.50 if not glyph_kind.is_empty() else 0.0
			var gap: float = _body_h * 0.14 if gear > 0.0 else 0.0
			var measured := f.get_string_size(title_text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			while fs > 11 and measured + gear + gap > area - 6.0:
				fs -= 1
				measured = f.get_string_size(title_text,
					HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			TextScale.apply_fitted(_title, fs)
			# The gear and the title are ONE centred group, the way the reference
			# reads - so the pictogram is never stranded at the edge of the board.
			var group_w: float = measured + gear + gap
			var x0: float = (w - group_w) * 0.5
			_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			_title.position = Vector2(x0 + gear + gap, _body_y + _body_h * 0.12)
			_title.size = Vector2(measured + 6.0, _body_h * 0.74)
			var cy: float = _body_y + _body_h * 0.12 + _body_h * 0.37
			_gear_rect = Rect2(x0, cy - gear * 0.5, gear, gear)
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 24.0:
			return
		var body := Rect2(0, _body_y, w, _body_h)
		_leaf_cluster(Vector2(body.position.x + 3.0,
			body.position.y + body.size.y * 0.50), -1.0)
		_leaf_cluster(Vector2(body.end.x - 3.0,
			body.position.y + body.size.y * 0.50), 1.0)

		var shadow := StyleBoxFlat.new()
		shadow.bg_color = Color(0.04, 0.16, 0.22, 0.26)
		shadow.set_corner_radius_all(int(maxf(12.0, 16.0 * k)))
		shadow.shadow_color = Color(0.04, 0.14, 0.20, 0.25)
		shadow.shadow_size = int(maxf(8.0, 14.0 * k))
		shadow.shadow_offset = Vector2(0, 4.0 * k)
		draw_style_box(shadow, Rect2(3.0, body.position.y + 4.0,
			w - 6.0, body.size.y))

		var board := StyleBoxFlat.new()
		board.bg_color = AdventureHud.PARCHMENT
		board.set_corner_radius_all(int(maxf(12.0, 17.0 * k)))
		board.border_width_left = 3
		board.border_width_right = 3
		board.border_width_top = 3
		board.border_width_bottom = 3
		board.border_color = Color(AdventureHud.GOLD_DEEP, 0.95)
		draw_style_box(board, body)

		var bevel := StyleBoxFlat.new()
		bevel.bg_color = Color(0, 0, 0, 0)
		bevel.border_width_left = 1
		bevel.border_width_right = 1
		bevel.border_width_top = 1
		bevel.border_width_bottom = 1
		bevel.border_color = Color("FFF0B8", 0.85)
		bevel.set_corner_radius_all(int(maxf(9.0, 13.0 * k)))
		draw_style_box(bevel, body.grow(-5.0))

		draw_colored_polygon(PackedVector2Array([
			Vector2(body.position.x + 18.0, body.position.y + 6.0),
			Vector2(body.end.x - 18.0, body.position.y + 6.0),
			Vector2(body.end.x - 28.0, body.position.y + body.size.y * 0.36),
			Vector2(body.position.x + 28.0, body.position.y + body.size.y * 0.36),
		]), Color(1, 1, 1, 0.18))

		# The navy sign that carries the app name, overlapping the top edge.
		# Only drawn when the caller asked for one: the assessment banner is
		# title-only.
		if not tab_text.is_empty():
			var tab_w := clampf(w * 0.54, 110.0, 320.0)
			var tab := Rect2((w - tab_w) * 0.5, 0.0, tab_w, _tab_h * 1.34)
			var tab_shadow := StyleBoxFlat.new()
			tab_shadow.bg_color = Color(0.03, 0.11, 0.24, 0.30)
			tab_shadow.set_corner_radius_all(int(maxf(6.0, 9.0 * k)))
			draw_style_box(tab_shadow, Rect2(tab.position + Vector2(0, 2.0), tab.size))
			var tab_box := StyleBoxFlat.new()
			tab_box.bg_color = AdventureHud.NAVY_TAB
			tab_box.set_corner_radius_all(int(maxf(6.0, 9.0 * k)))
			tab_box.border_width_left = 2
			tab_box.border_width_right = 2
			tab_box.border_width_top = 2
			tab_box.border_width_bottom = 2
			tab_box.border_color = AdventureHud.GOLD
			draw_style_box(tab_box, tab)
			var tfont := ThemeFactory.font(&"black")
			var fs := int(clampf(_tab_h * 0.62, 7.0, 13.0))
			var tw := tfont.get_string_size(tab_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			while fs > 6 and tw > tab.size.x - 12.0:
				fs -= 1
				tw = tfont.get_string_size(tab_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var ty := tab.position.y + tab.size.y * 0.5 \
				+ (tfont.get_ascent(fs) - tfont.get_descent(fs)) * 0.5
			draw_string(tfont, Vector2(w * 0.5 - tw * 0.5, ty), tab_text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AdventureHud.PARCHMENT)

		if not glyph_kind.is_empty() and _gear_rect.size.x > 2.0:
			AdventurePanel.draw_glyph(self, glyph_kind, _gear_rect,
				glyph_color, maxf(1.6, 2.4 * k))

		if not subtitle_text.is_empty() and _chip_h > 2.0:
			_subtitle_chip(w, h, ThemeFactory.font(&"black"))

	## The small "PLAYER OPTIONS" chip that sits under the board's bottom edge.
	func _subtitle_chip(w: float, h: float, art_font: Font) -> void:
		var fs := int(clampf(_chip_h * 0.66, 8.0, 13.0))
		var tw: float = art_font.get_string_size(subtitle_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var pad: float = maxf(8.0, 12.0 * k)
		var max_tw: float = maxf(40.0, w - 12.0 - pad * 2.0)
		while fs > 6 and tw > max_tw:
			fs -= 1
			tw = art_font.get_string_size(subtitle_text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var cw: float = minf(w - 12.0, tw + pad * 2.0)
		var rect := Rect2((w - cw) * 0.5, h - _chip_h * 1.05, cw, _chip_h)
		var shadow := StyleBoxFlat.new()
		shadow.bg_color = Color(0.05, 0.16, 0.24, 0.22)
		shadow.set_corner_radius_all(int(_chip_h * 0.5))
		draw_style_box(shadow, Rect2(rect.position + Vector2(0, 2.0), rect.size))
		var box := StyleBoxFlat.new()
		box.bg_color = AdventureHud.PARCHMENT
		box.set_corner_radius_all(int(_chip_h * 0.5))
		box.border_width_left = 2
		box.border_width_right = 2
		box.border_width_top = 2
		box.border_width_bottom = 2
		box.border_color = AdventureHud.GOLD_DEEP
		draw_style_box(box, rect)
		var ty: float = rect.position.y + rect.size.y * 0.5 \
			+ (art_font.get_ascent(fs) - art_font.get_descent(fs)) * 0.5
		draw_string(art_font, Vector2(rect.position.x + pad, ty), subtitle_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AdventureHud.NAVY)

	func _leaf_cluster(c: Vector2, side: float) -> void:
		var s := maxf(7.0, _body_h * 0.17)
		for i in 3:
			var dir := Vector2(side * (0.35 + 0.20 * float(i)), -0.55 + 0.35 * float(i))
			var tip := c + dir * s * 1.8
			draw_colored_polygon(PackedVector2Array([
				c, c + dir * s * 0.55 + Vector2(0, s * 0.30),
				tip, c + dir * s * 0.55 - Vector2(0, s * 0.22),
			]), Color("5EA64E") if i % 2 == 0 else Color("3E8443"))
			draw_line(c, tip, Color("2F6938"), maxf(1.0, 1.2 * k), true)
