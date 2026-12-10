class_name Cards
extends RefCounted

static func law_card(law: Dictionary, progress: float, locked: bool = false, k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["navy_700"] if locked else ThemeFactory.COLORS["blue_500"]
	sb.set_corner_radius_all(int(20 * k))
	sb.content_margin_left = int(18 * k)
	sb.content_margin_right = int(18 * k)
	sb.content_margin_top = int(16 * k)
	sb.content_margin_bottom = int(16 * k)
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_STOP

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", int(10 * k))
	p.add_child(vb)

	var number := UIKit.label(law.number, int(15 * k), Color(1, 1, 1, 0.7), &"bold")
	number.horizontal_alignment = 1
	vb.add_child(number)

	var icon := _law_icon(law.icon, locked, k)
	vb.add_child(icon)

	var title := UIKit.label(ContentDB.law_title(law), int(21 * k), Color.WHITE, &"black")
	title.horizontal_alignment = 1
	title.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(title)

	var sub := UIKit.label(ContentDB.law_subtitle(law), int(12 * k), Color(1, 1, 1, 0.75), &"regular")
	sub.horizontal_alignment = 1
	vb.add_child(sub)

	if locked:
		var lock := UIKit.label(Localization.t("locked"), int(13 * k), Color(1, 1, 1, 0.6), &"bold")
		lock.horizontal_alignment = 1
		vb.add_child(lock)
	else:
		var pb := UIKit.progress_bar(ThemeFactory.COLORS["orange_400"], Color(1, 1, 1, 0.2), 10)
		pb.value = progress * 100
		pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(pb)
		var pct := UIKit.label("%d%%" % int(progress * 100), int(12 * k), Color(1, 1, 1, 0.7), &"bold")
		pct.horizontal_alignment = 1
		vb.add_child(pct)

	return p

static func _law_icon(kind: String, locked: bool, k: float = 1.0) -> Control:
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(int(74 * k), int(74 * k))
	var icon := Control.new()
	icon.set_script(preload("res://scripts/ui/game_icon.gd"))
	icon.set("kind", kind)
	icon.set("locked", locked)
	icon.set("anchors_preset", 15)
	icon.set_anchors_preset(Control.PRESET_FULL_RECT)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(icon)
	return holder

static func feature_tile(title: String, subtitle: String, bg: Color, icon_kind: String, icon_size: int = 48) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(18)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_STOP

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_BEGIN
	vb.add_theme_constant_override("separation", 6)
	p.add_child(vb)

	var icon_holder := Control.new()
	icon_holder.custom_minimum_size = Vector2(icon_size, icon_size)
	icon_holder.set_script(preload("res://scripts/ui/game_icon.gd"))
	icon_holder.set("kind", icon_kind)
	icon_holder.set("tint", ThemeFactory.COLORS["blue_600"])
	vb.add_child(icon_holder)

	var title_label := UIKit.label(title, 18, ThemeFactory.COLORS["text_dark"], &"black")
	vb.add_child(title_label)

	var sub_label := UIKit.label(subtitle, 12, ThemeFactory.COLORS["text_muted"], &"regular")
	sub_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(sub_label)

	return p

static func concept_card(term: String, definition: String, example: String) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["orange_100"]
	sb.set_corner_radius_all(20)
	sb.content_margin_left = 28
	sb.content_margin_right = 28
	sb.content_margin_top = 24
	sb.content_margin_bottom = 24
	p.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	p.add_child(vb)

	var header := UIKit.label(Localization.t("concept_of_day"), 14, ThemeFactory.COLORS["coral_500"], &"bold")
	vb.add_child(header)

	var term_label := UIKit.label(term, 40, ThemeFactory.COLORS["text_dark"], &"black")
	vb.add_child(term_label)

	var def_label := UIKit.label(definition, 17, ThemeFactory.COLORS["text_body"], &"regular")
	def_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(def_label)

	var ex_label := UIKit.label(Localization.t("example") + example, 15, ThemeFactory.COLORS["text_muted"], &"regular")
	ex_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(ex_label)

	return p

static func definition_card(term: String, filipino: String, en: String, tl: String, example: String) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.WHITE
	sb.set_corner_radius_all(18)
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 20
	sb.content_margin_bottom = 20
	p.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	p.add_child(vb)

	var term_row := HBoxContainer.new()
	term_row.add_theme_constant_override("separation", 10)
	vb.add_child(term_row)

	var term_label := UIKit.label(term, 24, ThemeFactory.COLORS["blue_600"], &"black")
	term_row.add_child(term_label)

	var fil := UIKit.label("(" + filipino + ")", 16, ThemeFactory.COLORS["text_muted"], &"regular")
	fil.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	term_row.add_child(fil)

	var en_label := UIKit.label(Localization.t("english_label") + en, 16, ThemeFactory.COLORS["text_body"], &"regular")
	en_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(en_label)

	var tl_label := UIKit.label(Localization.t("tagalog_label") + tl, 16, ThemeFactory.COLORS["text_body"], &"regular")
	tl_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(tl_label)

	var ex_label := UIKit.label(Localization.t("example") + example, 14, ThemeFactory.COLORS["text_muted"], &"regular")
	ex_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(ex_label)

	return p

static func answer_card(text: String, index: int) -> Button:
	var letters := ["A", "B", "C", "D"]
	var b := Button.new()
	b.text = "%s)   %s" % [letters[index], text]
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, 56)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(b, "body", 19)
	b.add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])
	b.add_theme_color_override("font_color_hover", ThemeFactory.COLORS["text_dark"])
	b.add_theme_color_override("font_color_pressed", Color.WHITE)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.WHITE
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.border_width_left = 6
	sb.border_color = ThemeFactory.COLORS["blue_300"]
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.bg_color = ThemeFactory.COLORS["blue_50"]
	b.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate()
	pressed.bg_color = ThemeFactory.COLORS["blue_500"]
	pressed.border_color = ThemeFactory.COLORS["blue_600"]
	b.add_theme_stylebox_override("pressed", pressed)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b

static func badge_card(badge: Dictionary, unlocked: bool) -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(150, 170)
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["navy_700"] if not unlocked else ThemeFactory.COLORS["orange_100"]
	sb.set_corner_radius_all(18)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	p.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 8)
	p.add_child(vb)

	var icon_holder := Control.new()
	icon_holder.custom_minimum_size = Vector2(56, 56)
	icon_holder.set_script(preload("res://scripts/ui/game_icon.gd"))
	icon_holder.set("kind", str(badge.icon))
	icon_holder.set("locked", unlocked)
	icon_holder.set("tint", ThemeFactory.COLORS["orange_600"] if unlocked else Color(1, 1, 1, 0.9))
	vb.add_child(icon_holder)

	var title_label := UIKit.label(ContentDB.badge_title(badge), 15, Color.WHITE if not unlocked else ThemeFactory.COLORS["text_dark"], &"black")
	title_label.horizontal_alignment = 1
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(title_label)

	var desc := UIKit.label(ContentDB.badge_desc(badge), 11, Color(1, 1, 1, 0.7) if not unlocked else ThemeFactory.COLORS["text_muted"], &"regular")
	desc.horizontal_alignment = 1
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(desc)

	if not unlocked:
		var lock := UIKit.label(Localization.t("locked"), 11, Color(1, 1, 1, 0.5), &"bold")
		lock.horizontal_alignment = 1
		vb.add_child(lock)

	return p

static func progress_card(title: String, progress: float, color: Color) -> PanelContainer:
	var p := UIKit.panel(Color.WHITE, 16, 18)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	p.add_child(vb)
	var title_label := UIKit.label(title, 16, ThemeFactory.COLORS["text_dark"], &"bold")
	vb.add_child(title_label)
	var pb := UIKit.progress_bar(color, Color(0.85, 0.88, 0.93, 1.0), 12)
	pb.value = progress * 100
	vb.add_child(pb)
	var pct := UIKit.label("%d%%" % int(progress * 100), 13, ThemeFactory.COLORS["text_muted"], &"bold")
	vb.add_child(pct)
	return p
