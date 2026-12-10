class_name GameUI
extends RefCounted

## The GAME layer of the design system: the components that make the student
## app read as a premium educational game rather than a stack of web cards.
##
## =========================================================================
## WHAT IS HERE
## =========================================================================
##
##   stage_card()     a stage tile: an illustrated door with its name, its
##                    one-line promise and its own call to action. The art
##                    fills the tile, so a tall card is a POSTER rather than a
##                    short block of text with 300 px of nothing underneath.
##   section_rule()   a section heading with a measured accent rule, so the
##                    reading screens and the menus share one hierarchy.
##   entrance()       the shared staggered entrance: one tween per card, short,
##                    and it obeys the app's animation switch.
##
## =========================================================================
## WHAT IS NOT HERE
## =========================================================================
##
## No colours, radii, shadows or type sizes are declared in this file. Every
## value comes from `ThemeFactory` (the one palette and scale) and every label
## from `UIKit.label` (the one place `TextScale` is applied), so a tile cannot
## drift away from the rest of the app or from the learner's text-size setting.
##
## Animation is centralised in `Motion`, which is also the class that owns the
## "Animations" switch. A card built here therefore cannot bypass reduced
## motion: it calls the same helpers everything else does.

## A tile narrower than this cannot hold its own stage chip and a title; the
## door still exists at that width (the five doors must all stay reachable on a
## 568 px frame) but it drops its supporting text instead of overflowing.
const TIGHT_W := 120.0

## Below this height a tile drops its subtitle and its footer row, keeping the
## stage chip, the illustration and the title. Height, unlike width, is the
## resource a short landscape frame has least of.
const TIGHT_H := 196.0

## ---------------------------------------------------------------- stage card

## One stage tile / game destination card.
##
## opts:
##   activity   the activity id (meta for automation/harness lookup)
##   lock_reason "" for an open door, else a GameState lock constant
##   best       a best score percentage to wear as a chip (0 = none)
##
## The tile is a Button, preserving hover/focus/press/disabled semantics and
## metadata (`stage_index`, `activity`, `art`, `accent`, `locked`, `lock_reason`).
static func stage_card(index: int, art: String, title_text: String,
		subtitle: String, k: float, tile: Vector2, opts: Dictionary = {}) -> Button:
	var lock_reason: String = str(opts.get("lock_reason", ""))
	var locked: bool = not lock_reason.is_empty()
	var accent: Color = RefKit.choice_accent(art)
	var tight: bool = tile.x < TIGHT_W * k
	var short: bool = tile.y < TIGHT_H * k
	var chosen: bool = bool(opts.get("chosen", false))

	var card := Button.new()
	card.name = "StageCard%d" % index
	card.custom_minimum_size = tile
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	card.clip_text = false
	card.focus_mode = Control.FOCUS_ALL
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not locked else Control.CURSOR_FORBIDDEN
	card.set_meta("stage_index", index)
	card.set_meta("activity", str(opts.get("activity", "")))
	card.set_meta("art", art)
	card.set_meta("accent", accent.to_html(false))
	if chosen:
		card.set_meta("chosen", true)

	card.add_theme_stylebox_override("normal", _card_style(accent, locked, k, false, chosen))
	card.add_theme_stylebox_override("hover", _card_style(accent, locked, k, true, chosen))
	var pressed := _card_style(accent, locked, k, true, chosen)
	pressed.bg_color = ThemeFactory.COLORS["blue_50"]
	pressed.shadow_size = 2
	pressed.shadow_offset = Vector2(0.0, 1.0)
	card.add_theme_stylebox_override("pressed", pressed)
	var focus := _card_style(accent, locked, k, true, chosen)
	focus.border_color = ThemeFactory.COLORS["blue_600"]
	card.add_theme_stylebox_override("focus", focus)
	var off := _card_style(accent, true, k)
	off.bg_color = ThemeFactory.COLORS["off_white"]
	card.add_theme_stylebox_override("disabled", off)

	if locked:
		card.disabled = true
		card.tooltip_text = RefKit.activity_lock_message(lock_reason)
		card.set_meta("locked", true)
		card.set_meta("lock_reason", lock_reason)

	var pad: int = int(maxf(7.0, 9.0 * k))
	var vb := VBoxContainer.new()
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vb.offset_left = pad
	vb.offset_right = -pad
	vb.offset_top = pad
	vb.offset_bottom = -pad
	vb.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(vb)

	# --- top identity strip (destination badge / status) -----------------
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	vb.add_child(top)

	var badge := _destination_badge(str(opts.get("activity", art)), accent, locked, k)
	badge.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	top.add_child(badge)

	var top_spacer := Control.new()
	top_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(top_spacer)

	var status: Control = _status_chip(locked, opts, k, accent)
	if status != null:
		top.add_child(status)

	# --- illustration frame ----------------------------------------------
	var frame := PanelContainer.new()
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.custom_minimum_size = Vector2(0.0, maxf(44.0, 68.0 * k))
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.set_meta("role", "stage_art")
	frame.add_theme_stylebox_override("panel", _art_style(accent, locked, k))
	vb.add_child(frame)

	var dress := _StageDress.new()
	dress.k = k
	dress.accent = accent
	dress.dim = locked
	dress.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.add_child(dress)

	# Soft glow accent behind the art for a "portal" feel.
	if not locked:
		var glow := PanelContainer.new()
		glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		glow.set_anchors_preset(Control.PRESET_FULL_RECT)
		var gsb := StyleBoxFlat.new()
		gsb.bg_color = Color(accent, 0.08)
		gsb.set_corner_radius_all(ThemeFactory.radius("lg"))
		glow.add_theme_stylebox_override("panel", gsb)
		frame.add_child(glow)

	var inset := MarginContainer.new()
	inset.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var art_pad: int = int(maxf(8.0, 12.0 * k))
	inset.add_theme_constant_override("margin_left", art_pad)
	inset.add_theme_constant_override("margin_right", art_pad)
	inset.add_theme_constant_override("margin_top", art_pad)
	inset.add_theme_constant_override("margin_bottom", art_pad)
	frame.add_child(inset)

	var ar := AspectRatioContainer.new()
	ar.ratio = 1.0
	ar.stretch_mode = AspectRatioContainer.STRETCH_FIT
	ar.alignment_horizontal = AspectRatioContainer.ALIGNMENT_CENTER
	ar.alignment_vertical = AspectRatioContainer.ALIGNMENT_CENTER
	ar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inset.add_child(ar)

	var plate_script: GDScript = load("res://scripts/ui/ref_kit.gd") as GDScript
	var plate: Control = plate_script.get("ChoicePlate").new()
	plate.set("kind", art)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ar.add_child(plate)

	# --- title / description / action ------------------------------------
	vb.add_child(_hairline(accent, locked, k))

	var title_px: int = int(clampf(tile.x * 0.105, 13.0, 20.0))
	title_px = maxi(title_px, ThemeFactory.fs("label", k))
	var title_label := UIKit.label(title_text.to_upper(), title_px,
		ThemeFactory.COLORS["text_muted"] if locked else ThemeFactory.COLORS["text_dark"],
		&"black")
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.max_lines_visible = 2 if not short else 1
	title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_label.set_meta("role", "stage_title")
	vb.add_child(title_label)

	if not short and not subtitle.is_empty():
		var sub_label := UIKit.label(subtitle,
			maxi(10, ThemeFactory.fs("tiny", k)),
			ThemeFactory.COLORS["text_muted"], &"regular")
		sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub_label.max_lines_visible = 2 if not tight else 1
		sub_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(sub_label)

	if not short:
		vb.add_child(_footer(locked, accent, k))

	Motion.make_interactive(card, ThemeFactory.PRESS_SCALE, 1.02)
	return card


static func _status_chip(locked: bool, opts: Dictionary, k: float,
		accent: Color) -> Control:
	if locked:
		return _chip(Localization.t("locked"), ThemeFactory.COLORS["coral_600"],
			ThemeFactory.COLORS["coral_500"], k)
	var best: int = int(opts.get("best", 0))
	if best > 0:
		return _chip("%s %d%%" % [Localization.t("best"), best], accent, accent, k)
	return null


static func _chip(text: String, fg: Color, tint: Color, k: float) -> Control:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(tint, 0.13)
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = int(maxf(4.0, 6.0 * k))
	sb.content_margin_right = int(maxf(4.0, 6.0 * k))
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	p.add_theme_stylebox_override("panel", sb)
	var l := UIKit.label(text, maxi(9, ThemeFactory.fs("tiny", k)), fg, &"extrabold")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p


static func _hairline(accent: Color, locked: bool, k: float) -> Control:
	var line := ColorRect.new()
	line.color = Color(ThemeFactory.COLORS["text_muted"] if locked else accent, 0.22)
	line.custom_minimum_size = Vector2(0.0, maxf(1.0, 1.5 * k))
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


static func _footer(locked: bool, accent: Color, k: float) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_meta("role", "stage_footer")

	var mark := _FooterMark.new()
	mark.k = k
	mark.locked = locked
	mark.tint = ThemeFactory.COLORS["coral_600"] if locked else accent
	mark.custom_minimum_size = Vector2(
		maxf(12.0, 14.0 * k), maxf(12.0, 14.0 * k))
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if locked:
		mark.set_meta("role", "stage_lock")
	row.add_child(mark)

	var text: String = Localization.t("locked") if locked else Localization.t("play")
	var l := UIKit.label(text, maxi(9, ThemeFactory.fs("tiny", k)),
		ThemeFactory.COLORS["coral_600"] if locked else accent, &"extrabold")
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	return row


# ------------------------------------------------------------------ section rule

## A section heading with a measured accent rule, used by the reading screens so
## a "heading" looks the same on Settings, Progress and the practice screens.
static func section_rule(text: String, k: float, accent: Color = Color(-1, -1, -1, -1)) -> Control:
	var tint: Color = accent if accent.r >= 0.0 else ThemeFactory.COLORS["blue_600"]
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", int(maxf(2.0, 4.0 * k)))
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(5.0, 8.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar := ColorRect.new()
	bar.color = tint
	bar.custom_minimum_size = Vector2(maxf(3.0, 4.0 * k), 0.0)
	bar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar)
	var label := UIKit.label(text.to_upper(), maxi(10, ThemeFactory.fs("section", k)),
		ThemeFactory.COLORS["text_dark"], &"black")
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	col.add_child(row)
	return col


# -------------------------------------------------------------------- entrance

## The shared entrance: each control rises into place a beat after the one
## before it. Deliberately short (0.22 s per card, 0.05 s apart) so a learner is
## never waiting for the menu to finish performing, and it goes through Motion
## so the animation switch turns it off.
static func entrance(controls: Array, step: float = 0.05) -> void:
	var i := 0
	for c in controls:
		if c is Control:
			Motion.card_enter(c as Control, float(i) * step)
		i += 1


# --------------------------------------------------------------------- styles

static func _card_style(accent: Color, locked: bool, k: float,
		hover: bool = false, chosen: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var paper: Color = ThemeFactory.COLORS["paper"]
	sb.bg_color = paper
	sb.set_corner_radius_all(ThemeFactory.radius("xl"))
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	sb.border_width_left = ThemeFactory.stroke("hairline")
	sb.border_width_right = ThemeFactory.stroke("hairline")
	sb.border_width_top = maxi(3, int(4.0 * k))
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	if locked:
		sb.border_color = Color(ThemeFactory.COLORS["paper_border"], 0.95)
		sb.bg_color = ThemeFactory.COLORS["off_white"]
	else:
		var strength: float = 0.55
		if chosen:
			strength = 0.95
		elif hover:
			strength = 0.80
		sb.border_color = Color(accent, strength)
		if chosen and not hover:
			sb.bg_color = Color(accent, 0.05).blend(paper)
		elif hover:
			sb.bg_color = Color(accent, 0.08).blend(paper)
	ThemeFactory.apply_shadow(sb, "hover" if hover else "raised", 0.18 if hover else 0.12)
	if chosen and not locked:
		# Subtle outer glow/readiness cue for current destination.
		sb.shadow_color = Color(accent, 0.18)
		sb.shadow_size = maxi(sb.shadow_size, int(10 * k))
	return sb


static func _art_style(accent: Color, locked: bool, k: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(ThemeFactory.COLORS["text_muted"], 0.06) if locked \
		else Color(accent, 0.10)
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	sb.border_width_left = ThemeFactory.stroke("hairline")
	sb.border_width_right = ThemeFactory.stroke("hairline")
	sb.border_width_top = ThemeFactory.stroke("hairline")
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = Color(accent, 0.18) if not locked \
		else Color(ThemeFactory.COLORS["paper_border"], 0.9)
	return sb


static func _destination_badge(activity_id: String, accent: Color, locked: bool, k: float) -> Control:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	var tint: Color = ThemeFactory.COLORS["text_muted"] if locked else accent
	sb.bg_color = Color(tint, 0.14 if not locked else 0.10)
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = int(maxf(6.0, 8.0 * k))
	sb.content_margin_right = int(maxf(6.0, 8.0 * k))
	sb.content_margin_top = int(maxf(1.0, 2.0 * k))
	sb.content_margin_bottom = int(maxf(1.0, 2.0 * k))
	sb.border_width_left = ThemeFactory.stroke("hairline")
	sb.border_width_right = ThemeFactory.stroke("hairline")
	sb.border_width_top = ThemeFactory.stroke("hairline")
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = Color(tint, 0.22)
	p.add_theme_stylebox_override("panel", sb)

	var label_text := _activity_badge_label(activity_id)
	var l := UIKit.label(label_text, maxi(9, ThemeFactory.fs("tiny", k)),
		ThemeFactory.COLORS["text_muted"] if locked else ThemeFactory.COLORS["text_dark"],
		&"extrabold")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.custom_minimum_size = Vector2(0.0, 0.0)
	p.add_child(l)
	return p


static func _activity_badge_label(activity_id: String) -> String:
	# Short, stable labels keep the top strip readable on narrow cards and with
	# Extra Large text while preserving the activity's identity.
	match activity_id:
		ContentDB.ACTIVITY_TERMS:
			return "VOCAB"
		ContentDB.ACTIVITY_DISCUSS:
			return "LECTURE"
		ContentDB.ACTIVITY_SIM:
			return "SIM"
		ContentDB.ACTIVITY_QUIZ:
			return "CHECK"
		ContentDB.ACTIVITY_CHALLENGE:
			return "PRACTICE"
	return activity_id.replace("_", " ").to_upper().substr(0, 8)


# --------------------------------------------------------------- drawn marks

## The dressed stage plate: a wide orbit ring, four corner ticks and a faint
## baseline. Purely decorative, so it is one draw node rather than five nodes,
## and it never takes the mouse.
class _StageDress extends Control:
	var k: float = 1.0
	var accent: Color = Color.WHITE
	var dim: bool = false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 12.0 or h < 12.0:
			return
		var tint: Color = accent if not dim else ThemeFactory.COLORS["text_muted"]
		# The orbit: an ellipse around the plate, plus a moon on it. Drawn with
		# four arcs of the same ellipse so the ring reads as an orbit and not
		# as a border.
		var c := Vector2(w * 0.5, h * 0.5)
		var rx: float = w * 0.40
		var ry: float = h * 0.36
		for i in 4:
			var a0: float = float(i) * TAU / 4.0 + 0.20
			var pts := PackedVector2Array()
			for s in 13:
				var a: float = a0 + (TAU / 4.0) * float(s) / 12.0
				pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
			draw_polyline(pts, Color(tint, 0.16), maxf(1.0, 1.3 * k), true)
		draw_circle(c + Vector2(rx * 0.92, ry * 0.05), maxf(1.6, 2.6 * k),
			Color(tint, 0.30))
		# Corner ticks: a measured frame, like a stage plate in a game HUD.
		var arm: float = maxf(4.0, 7.0 * k)
		var inset: float = maxf(3.0, 5.0 * k)
		for corner in [Vector2(inset, inset), Vector2(w - inset, inset),
				Vector2(inset, h - inset), Vector2(w - inset, h - inset)]:
			var dx: float = 1.0 if corner.x < w * 0.5 else -1.0
			var dy: float = 1.0 if corner.y < h * 0.5 else -1.0
			draw_line(corner, corner + Vector2(dx * arm, 0.0),
				Color(tint, 0.30), maxf(1.0, 1.2 * k), true)
			draw_line(corner, corner + Vector2(0.0, dy * arm),
				Color(tint, 0.30), maxf(1.0, 1.2 * k), true)


## The footer mark: a chevron for a door that opens, a padlock for one that
## does not. Drawn rather than a glyph, so it cannot fall back to a box on a
## device whose font subset lacks the character.
class _FooterMark extends Control:
	var k: float = 1.0
	var locked: bool = false
	var tint: Color = Color.WHITE

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var s: float = minf(size.x, size.y)
		if s < 6.0:
			return
		var c := size * 0.5
		if locked:
			var body := Rect2(c + Vector2(-s * 0.30, -s * 0.04),
				Vector2(s * 0.60, s * 0.46))
			draw_rect(body, Color(tint, 0.16), true)
			draw_rect(body, tint, false, maxf(1.0, s * 0.08))
			draw_arc(c + Vector2(0.0, -s * 0.06), s * 0.20, PI, TAU, 12,
				tint, maxf(1.0, s * 0.08), true)
			return
		# Chevron.
		var pts := PackedVector2Array([
			c + Vector2(-s * 0.10, -s * 0.22),
			c + Vector2(s * 0.14, 0.0),
			c + Vector2(-s * 0.10, s * 0.22),
		])
		draw_polyline(pts, tint, maxf(1.4, s * 0.14), true)
