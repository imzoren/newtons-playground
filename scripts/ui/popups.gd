class_name Popups
extends RefCounted

## All game dialogs, in one material.
##
## Every modal is built from the same four pieces:
##
##   cream board      warm parchment, thick gold rim, inset gold rule, cast shadow
##   banner           navy / green / coral plate with a white glyph and title
##   content card     lighter parchment well for body copy
##   action row       blue primary, cream + gold secondary, red destructive
##
## This file owns those pieces so a pause menu, a confirmation, an answer
## verdict and an unlock notice cannot drift apart. Screens still own their
## content and their callbacks; they only borrow the material.
##
## Every popup: dim -> scale 0.90->1.00 -> fade in, and on dismiss scale-down
## + fade out, with matching SFX. Motion honours the Graphics Quality setting.

const MODAL_RADIUS: int = 22
const GOLD_RIM := Color("C98712")
const CREAM := Color("FFF3D6")
const CREAM_DEEP := Color("F8E6BC")
const INK := Color("14304F")

static func dim_layer(alpha: float = 0.78) -> ColorRect:
	var cr := ColorRect.new()
	cr.color = Color(0.02, 0.05, 0.12, alpha)
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_STOP
	return cr

static func base_panel(bg: Color, radius: int = 24) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 34
	sb.content_margin_right = 34
	sb.content_margin_top = 28
	sb.content_margin_bottom = 30
	# Dimensional game-dialog panel: soft cast shadow, warm/steel rim, and a
	# subtle accent edge so dialogs feel like in-world boards, not flat modals.
	var dark_panel := bg.get_luminance() < 0.35
	sb.shadow_color = Color(0.06, 0.12, 0.24, 0.42)
	sb.shadow_size = 18
	sb.shadow_offset = Vector2(0, 8)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 3
	sb.border_width_bottom = 2
	if dark_panel:
		sb.border_color = Color(ThemeFactory.COLORS["blue_300"], 0.55)
	else:
		sb.border_color = Color(ThemeFactory.COLORS["amber_100"], 0.85)
	p.add_theme_stylebox_override("panel", sb)
	return p

# ---------------------------------------------------------------- material

## The shared cream board. Returns [outer, inner, vbox].
##
## The outer plate carries the thick gold rim and the cast shadow; the inner
## plate carries the fine inset rule from the reference. Content goes in the
## returned VBox, so callers never have to rebuild the material.
static func cream_scaffold(min_width: float = 0.0, k: float = -1.0) -> Array:
	if k <= 0.0:
		k = _k()
	var outer := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(round(MODAL_RADIUS * k)))
	sb.content_margin_left = int(round(10.0 * k))
	sb.content_margin_right = int(round(10.0 * k))
	sb.content_margin_top = int(round(9.0 * k))
	sb.content_margin_bottom = int(round(10.0 * k))
	sb.border_width_left = maxi(3, int(round(4.0 * k)))
	sb.border_width_right = maxi(3, int(round(4.0 * k)))
	sb.border_width_top = maxi(3, int(round(4.0 * k)))
	sb.border_width_bottom = maxi(4, int(round(5.0 * k)))
	sb.border_color = AdventureHud.GOLD_DEEP
	sb.shadow_color = Color(0.04, 0.10, 0.22, 0.46)
	sb.shadow_size = int(round(22.0 * k))
	sb.shadow_offset = Vector2(0, int(round(10.0 * k)))
	outer.add_theme_stylebox_override("panel", sb)
	if min_width > 0.0:
		outer.custom_minimum_size = Vector2(min_width, 0)

	var inner := PanelContainer.new()
	var isb := StyleBoxFlat.new()
	isb.bg_color = Color(1.0, 0.99, 0.94, 0.72)
	isb.set_corner_radius_all(int(round(15.0 * k)))
	isb.content_margin_left = int(round(18.0 * k))
	isb.content_margin_right = int(round(18.0 * k))
	isb.content_margin_top = int(round(15.0 * k))
	isb.content_margin_bottom = int(round(17.0 * k))
	isb.border_width_left = maxi(1, int(round(2.0 * k)))
	isb.border_width_right = maxi(1, int(round(2.0 * k)))
	isb.border_width_top = maxi(1, int(round(2.0 * k)))
	isb.border_width_bottom = maxi(1, int(round(2.0 * k)))
	isb.border_color = Color(AdventureHud.GOLD, 0.55)
	inner.add_theme_stylebox_override("panel", isb)
	outer.add_child(inner)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", int(round(14.0 * k)))
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner.add_child(vb)
	return [outer, inner, vb]

## A lighter parchment well for body copy, so a sentence reads as content
## rather than as another heading.
static func content_card(k: float = -1.0, tone: String = "") -> PanelContainer:
	if k <= 0.0:
		k = _k()
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	match tone:
		"green":
			sb.bg_color = Color("EAF7E8")
			sb.border_color = Color(ThemeFactory.COLORS["green_500"], 0.85)
		"coral":
			sb.bg_color = Color("FDEEEC")
			sb.border_color = Color(ThemeFactory.COLORS["coral_500"], 0.82)
		"blue":
			sb.bg_color = Color("EAF3FD")
			sb.border_color = Color(ThemeFactory.COLORS["blue_400"], 0.85)
		_:
			sb.bg_color = Color("FFF9E9")
			sb.border_color = Color(AdventureHud.GOLD, 0.75)
	sb.set_corner_radius_all(int(round(12.0 * k)))
	sb.content_margin_left = int(round(16.0 * k))
	sb.content_margin_right = int(round(16.0 * k))
	sb.content_margin_top = int(round(12.0 * k))
	sb.content_margin_bottom = int(round(12.0 * k))
	sb.border_width_left = maxi(2, int(round(3.0 * k)))
	sb.border_width_right = maxi(2, int(round(3.0 * k)))
	sb.border_width_top = maxi(2, int(round(3.0 * k)))
	sb.border_width_bottom = maxi(2, int(round(3.0 * k)))
	sb.shadow_color = Color(0.20, 0.13, 0.04, 0.10)
	sb.shadow_size = int(round(4.0 * k))
	sb.shadow_offset = Vector2(0, int(round(2.0 * k)))
	p.add_theme_stylebox_override("panel", sb)
	return p

## Tone pair: [fill, edge]. Green = success, coral = destructive/incorrect,
## navy = pause/neutral heading, gold = reward, blue = information.
static func _tone_colors(tone: String) -> Array:
	match tone:
		"green":
			return [Color("2E9B4F"), Color("1B6B37")]
		"coral":
			return [Color("CE3B44"), Color("8E1F28")]
		"blue":
			return [ThemeFactory.COLORS["blue_600"], ThemeFactory.COLORS["blue_700"]]
		"gold":
			return [ThemeFactory.COLORS["amber_500"], ThemeFactory.COLORS["amber_600"]]
		"orange":
			return [ThemeFactory.COLORS["orange_500"], ThemeFactory.COLORS["orange_700"]]
		_:
			return [AdventureHud.NAVY, Color("0A1E36")]

## The title plate: a saturated ribbon with a white glyph and a bold label.
## This is the PAUSED / CORRECT / UNLOCKED banner from the reference.
static func banner(text: String, tone: String, k: float = -1.0,
		icon: String = "") -> PanelContainer:
	if k <= 0.0:
		k = _k()
	var pair := _tone_colors(tone)
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = pair[0]
	sb.set_corner_radius_all(int(round(13.0 * k)))
	sb.content_margin_left = int(round(14.0 * k))
	sb.content_margin_right = int(round(14.0 * k))
	sb.content_margin_top = int(round(8.0 * k))
	sb.content_margin_bottom = int(round(9.0 * k))
	sb.border_width_left = maxi(2, int(round(3.0 * k)))
	sb.border_width_right = maxi(2, int(round(3.0 * k)))
	sb.border_width_top = maxi(2, int(round(3.0 * k)))
	sb.border_width_bottom = maxi(3, int(round(4.0 * k)))
	sb.border_color = AdventureHud.GOLD
	sb.shadow_color = Color(0.05, 0.12, 0.22, 0.28)
	sb.shadow_size = int(round(8.0 * k))
	sb.shadow_offset = Vector2(0, int(round(4.0 * k)))
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size = Vector2(0, maxf(44.0, 58.0 * k))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(round(9.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(row)
	if not icon.is_empty():
		row.add_child(_banner_glyph(icon, k))

	var l := UIKit.label(text, maxi(15, int(round(25.0 * k))),
		ThemeFactory.COLORS["white"], &"black")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(l)
	return p

static func _banner_glyph(kind: String, k: float) -> Control:
	var px: float = maxf(16.0, 22.0 * k)
	if kind == "cross":
		var cross := CrossGlyph.new()
		cross.tint = ThemeFactory.COLORS["white"]
		cross.custom_minimum_size = Vector2(px, px)
		cross.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		return cross
	var holder := TextureRect.new()
	holder.custom_minimum_size = Vector2(px, px)
	holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	holder.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	holder.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	holder.set_script(preload("res://scripts/ui/game_icon.gd"))
	holder.set("kind", kind)
	holder.set("tint", ThemeFactory.COLORS["white"])
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return holder

## A round emblem: coloured disc, gold rim, white glyph. The reference uses this
## for the check, padlock, exit and reset marks that sit above a dialog title.
static func icon_disc(kind: String, tint: Color, px: float = 54.0,
		k: float = -1.0) -> Control:
	if k <= 0.0:
		k = _k()
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = tint
	sb.set_corner_radius_all(int(px * 0.5))
	sb.border_width_left = maxi(2, int(round(3.0 * k)))
	sb.border_width_right = maxi(2, int(round(3.0 * k)))
	sb.border_width_top = maxi(2, int(round(3.0 * k)))
	sb.border_width_bottom = maxi(3, int(round(4.0 * k)))
	sb.border_color = Color(AdventureHud.GOLD_LIGHT, 1.0)
	sb.shadow_color = Color(0.05, 0.12, 0.22, 0.34)
	sb.shadow_size = int(round(10.0 * k))
	sb.shadow_offset = Vector2(0, int(round(5.0 * k)))
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size = Vector2(px, px)
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(center)
	if kind == "cross":
		var cross := CrossGlyph.new()
		cross.tint = ThemeFactory.COLORS["white"]
		cross.custom_minimum_size = Vector2(px * 0.46, px * 0.46)
		center.add_child(cross)
	else:
		var g := TextureRect.new()
		g.custom_minimum_size = Vector2(px * 0.50, px * 0.50)
		g.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		g.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		g.set_script(preload("res://scripts/ui/game_icon.gd"))
		g.set("kind", kind)
		g.set("tint", ThemeFactory.COLORS["white"])
		g.mouse_filter = Control.MOUSE_FILTER_IGNORE
		center.add_child(g)
	return p

## Puts a white Lucide glyph on a button whose text is already white. Cream
## buttons deliberately keep text only: tinting a white SVG navy is not
## possible through `Button.icon`, and a mis-coloured glyph is worse than none.
static func with_icon(btn: Button, kind: String, k: float = -1.0) -> Button:
	if btn == null or not is_instance_valid(btn):
		return btn
	if k <= 0.0:
		k = _k()
	var path := "res://assets/icons/lucide/%s.svg" % kind
	if not ResourceLoader.exists(path):
		return btn
	btn.icon = load(path)
	# Do NOT set `expand_icon`: it stretches the icon slot to the whole button
	# and pushes the label away from its glyph. At the native icon size the two
	# stay centred together, which is the reference's button composition.
	btn.add_theme_constant_override("icon_max_width", int(maxf(16.0, 20.0 * k)))
	btn.add_theme_constant_override("h_separation", int(maxf(6.0, 10.0 * k)))
	return btn

## A compact filled pill, used for "+20 XP" and other short rewards.
static func pill(text: String, fill: Color, ink: Color, k: float = -1.0) -> Control:
	if k <= 0.0:
		k = _k()
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = int(round(14.0 * k))
	sb.content_margin_right = int(round(14.0 * k))
	sb.content_margin_top = int(round(3.0 * k))
	sb.content_margin_bottom = int(round(4.0 * k))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = Color(AdventureHud.GOLD_DEEP, 0.90)
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := UIKit.label(text, maxi(12, int(round(18.0 * k))), ink, &"black")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p

## A small white cross for the incorrect banner and the answer emblem.
class CrossGlyph extends Control:
	var tint: Color = Color.WHITE

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var s := minf(size.x, size.y)
		if s < 4.0:
			return
		var o := size * 0.5
		var w := maxf(2.0, s * 0.16)
		draw_line(o + Vector2(-s * 0.24, -s * 0.24),
			o + Vector2(s * 0.24, s * 0.24), tint, w, true)
		draw_line(o + Vector2(s * 0.24, -s * 0.24),
			o + Vector2(-s * 0.24, s * 0.24), tint, w, true)

# ---------------------------------------------------------------- scaffold

## Builds the standard popup scaffold: dim + centred cream board.
static func scaffold(_bg: Color, min_width: float = 0.0) -> Array:
	# Any dialog is a takeover: the learner has been asked to look at it, so the
	# teacher's voice must not continue underneath. Idempotent, so the Router can
	# also stop when it adds the layer.
	AudioManager.stop_speech("modal")
	var k := _k()
	var layer := CanvasLayer.new()
	layer.layer = 95
	layer.add_child(dim_layer())
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(center)

	var shell := cream_scaffold(min_width, k)
	var panel: PanelContainer = shell[0]
	var vb: VBoxContainer = shell[2]
	center.add_child(panel)
	panel.modulate.a = 0.0
	panel.scale = Vector2(0.90, 0.90)
	AudioManager.sfx("popup_open")
	# NOTE: the layer is not in the tree yet - Router.show_popup() adds it.
	# Motion.popup_open() defers itself until the node actually enters.
	return [layer, panel, vb]

static func dismiss(layer: CanvasLayer, panel: Control) -> void:
	AudioManager.sfx("popup_close")
	Motion.popup_close(panel, func() -> void:
		if is_instance_valid(layer):
			layer.queue_free()
	)

static func avatar(kind: String, tint: Color, px: float = 92.0) -> Control:
	# `game_icon.gd` inherits TextureRect, so the host has to BE a TextureRect.
	# This used to build a plain `Control` and `set_script()` on it, which Godot
	# rejects outright ("Script inherits from native type 'TextureRect', so it
	# can't be assigned to an object of type 'Control'"). The assignment silently
	# failed, the two `set()` calls then hit a Control with no such properties,
	# and every welcome / reward / badge popup drew its icon as an empty box.
	var holder := TextureRect.new()
	holder.custom_minimum_size = Vector2(px, px)
	holder.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	holder.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	holder.pivot_offset = Vector2(px, px) * 0.5
	holder.set_script(preload("res://scripts/ui/game_icon.gd"))
	holder.set("kind", kind)
	holder.set("tint", tint)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return holder

# ------------------------------------------------------------- status banner

## The width a status message gets, in pixels.
##
## 62% of the viewport, floored so a message is always readable and capped so it
## never claims a desktop screen. Scaled by `k` with the rest of the UI so it
## moves with the text size the learner chose.
static func _banner_width(k: float) -> float:
	var viewport := DisplayServer.window_get_size()
	if viewport.x <= 0:
		viewport = Vector2i(1280, 720)
	return clampf(float(viewport.x) * 0.62 * k, 240.0 * k, 560.0 * k)


## A status banner a screen keeps in its layout, rather than a popup over it.
##
## Used for the things a learner must be able to read AND keep reading - the state
## of their profile, an attempt that could not be saved to disk - where a toast
## that fades after 1.6 seconds is the wrong instrument: the answer to "is my
## score saved?" cannot expire while they are still looking at it.
##
## `tone` is `info`, `ok`, `warn` or `error`, and decides only the colour. The
## structure, padding and wrapping are identical in all four so a screen never has
## to style its own message differently.
##
## Returns a PanelContainer; the caller adds it to its own layout and calls
## `set_banner_text` on it to update in place (see below).
static func status_banner(message: String, k: float = 1.0,
		tone: String = "info") -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(_banner_width(k), 0)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _banner_stylebox(k, tone))

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", int(14 * k))
	margin.add_theme_constant_override("margin_right", int(14 * k))
	margin.add_theme_constant_override("margin_top", int(10 * k))
	margin.add_theme_constant_override("margin_bottom", int(10 * k))
	panel.add_child(margin)

	var label := UIKit.label(message, ThemeFactory.fs("label", k),
		ThemeFactory.COLORS["text_body"], &"regular")
	label.name = "BannerLabel"
	# WORD_SMART, and the panel's minimum width above, are the pair that keeps a
	# long sentence on two or three lines instead of one word per line.
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size = Vector2(_banner_width(k) - 28.0 * k, 0)
	margin.add_child(label)
	return panel


static func _banner_stylebox(k: float, tone: String) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.set_corner_radius_all(int(12 * k))
	sb.content_margin_left = int(4 * k)
	sb.content_margin_right = int(4 * k)
	match tone:
		"ok":
			sb.bg_color = ThemeFactory.COLORS["green_100"]
			sb.border_color = Color(ThemeFactory.COLORS["success_500"], 0.85)
		"warn":
			sb.bg_color = ThemeFactory.COLORS["orange_100"]
			sb.border_color = Color(ThemeFactory.COLORS["amber_600"], 0.85)
		"error":
			sb.bg_color = ThemeFactory.COLORS["coral_100"]
			sb.border_color = Color(ThemeFactory.COLORS["coral_500"], 0.90)
		_:
			sb.bg_color = ThemeFactory.COLORS["blue_50"]
			sb.border_color = Color(ThemeFactory.COLORS["blue_400"], 0.85)
	sb.border_width_left = int(3 * k)
	sb.border_width_right = int(2 * k)
	sb.border_width_top = int(2 * k)
	sb.border_width_bottom = int(2 * k)
	sb.shadow_color = Color(0.08, 0.16, 0.28, 0.10)
	sb.shadow_size = int(4 * k)
	sb.shadow_offset = Vector2(0, int(2 * k))
	return sb


## Replaces a banner's text and tone in place. Safe to call on a node that is not
## a banner: it then does nothing, because a caller that lost its banner should
## not crash the screen that was trying to report a network failure.
static func set_banner_text(banner: Control, message: String, k: float = 1.0,
		tone: String = "info") -> void:
	if banner == null:
		return
	var label := banner.get_node_or_null("MarginContainer/BannerLabel") as Label
	if label == null:
		label = banner.find_child("BannerLabel", true, false) as Label
	if label != null:
		label.text = message
	banner.add_theme_stylebox_override("panel", _banner_stylebox(k, tone))

# ---------------------------------------------------------------- toast

## A transient, self-dismissing message - the lightest thing in this file.
##
## For "that is not available yet" and nothing else. It is deliberately NOT a
## dialog: no dim, no blocker, no button to press. A learner who taps a level
## that is still being prepared should be told and then left alone, not asked to
## acknowledge it.
##
## It is a cream/gold plate now, so it belongs to the same material as the
## dialogs. An empty message is never shown: the call returns and nothing is
## added, because a blank plate is worse than no plate.
static func toast(message: String, k: float = 1.0) -> void:
	var text := message.strip_edges()
	if text.is_empty():
		return
	var layer := CanvasLayer.new()
	layer.layer = 90
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(center)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(round(12.0 * k)))
	sb.content_margin_left = int(round(22.0 * k))
	sb.content_margin_right = int(round(22.0 * k))
	sb.content_margin_top = int(round(12.0 * k))
	sb.content_margin_bottom = int(round(13.0 * k))
	sb.border_width_left = maxi(2, int(round(3.0 * k)))
	sb.border_width_right = maxi(2, int(round(3.0 * k)))
	sb.border_width_top = maxi(2, int(round(3.0 * k)))
	sb.border_width_bottom = maxi(3, int(round(4.0 * k)))
	sb.border_color = AdventureHud.GOLD
	sb.shadow_color = Color(0.04, 0.10, 0.20, 0.38)
	sb.shadow_size = int(round(14.0 * k))
	sb.shadow_offset = Vector2(0, int(round(6.0 * k)))
	panel.add_theme_stylebox_override("panel", sb)
	center.add_child(panel)

	var label := UIKit.label(text, maxi(12, int(round(15.0 * k))),
		INK, &"bold")
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	# ## WHY THE PANEL NEEDS AN EXPLICIT WIDTH
	#
	# A CenterContainer sizes its child to that child's MINIMUM size, and an
	# autowrapping Label's minimum size is the width of its LONGEST WORD, not its
	# full text - that is what makes a Label able to shrink at all. So the panel
	# above was sized to one short word and the sentence wrapped to one word per line:
	# a tall narrow column standing over the form it was meant to explain. It was
	# most visible on the student-information form, whose messages are the longest.
	#
	# So the width is stated here instead of inferred. It is a fraction of the
	# viewport with a floor and a ceiling: never narrower than a readable
	# sentence, never wider than the screen it is on.
	panel.custom_minimum_size = Vector2(_banner_width(k), 0)
	# A line longer than this is broken on a space; a single word longer than it
	# (a pasted class code, a long code the learner typed) still overflows rather
	# than being clipped away silently.
	label.custom_minimum_size = Vector2(0, 0)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	panel.add_child(label)

	# Added to the tree here rather than returned for the caller to add, because a
	# toast has no caller-side lifecycle: it appears, waits, and removes itself.
	# `create_tween()` needs the layer inside the tree, which is why this cannot
	# simply follow the return-a-layer pattern the dialogs use.
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	tree.root.add_child(layer)

	# Fade the CONTROL, not the layer: `CanvasLayer` is not a `CanvasItem` and
	# has no `modulate`, so the previous `layer.modulate` raised and the toast
	# never appeared. The centred container is full-rect, so fading it fades the
	# whole plate.
	center.modulate.a = 0.0
	if Motion.enabled():
		var tw := center.create_tween()
		tw.tween_property(center, "modulate:a", 1.0, 0.18)
		tw.tween_interval(1.8)
		tw.tween_callback(func() -> void:
			var fade := center.create_tween()
			fade.tween_property(center, "modulate:a", 0.0, 0.25)
			fade.tween_callback(func() -> void: layer.queue_free()))
	else:
		center.modulate.a = 1.0
		tree.create_timer(1.8).timeout.connect(func() -> void:
			if is_instance_valid(layer):
				layer.queue_free())

# ------------------------------------------------------- locked notification

## The compact blue "Locked Lesson" notice from the reference.
##
## Deliberately NOT a dialog: a locked tap needs one sentence, not a board to
## acknowledge. It slides in under the header, holds long enough to read, and
## fades away. There is no dim and no blocker, so the learner can keep looking
## at the locked card the message is about.
##
## The message can never be blank: a missing string falls back to the real
## unlock rule, which is why every locked tap now says something.
static var _locked_layer: CanvasLayer = null

static func locked_notice(message: String, k: float = 1.0,
		title: String = "") -> void:
	var text := message.strip_edges()
	if text.is_empty():
		text = Localization.t("unlock_rule")
	if title.strip_edges().is_empty():
		title = Localization.t("locked_lesson_title")
	if _locked_layer != null and is_instance_valid(_locked_layer):
		_locked_layer.queue_free()

	var layer := CanvasLayer.new()
	layer.layer = 97
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	# Below the shared header rather than over it; the notice is about the
	# cards underneath, so it must not cover the back and settings controls.
	center.offset_top = int(round(78.0 * k))
	center.offset_bottom = int(round(78.0 * k)) + int(round(104.0 * k))
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(center)

	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["blue_600"]
	sb.set_corner_radius_all(int(round(13.0 * k)))
	sb.content_margin_left = int(round(16.0 * k))
	sb.content_margin_right = int(round(18.0 * k))
	sb.content_margin_top = int(round(10.0 * k))
	sb.content_margin_bottom = int(round(11.0 * k))
	sb.border_width_left = maxi(2, int(round(3.0 * k)))
	sb.border_width_right = maxi(2, int(round(3.0 * k)))
	sb.border_width_top = maxi(2, int(round(3.0 * k)))
	sb.border_width_bottom = maxi(3, int(round(4.0 * k)))
	sb.border_color = Color("A9D4FF", 0.95)
	sb.shadow_color = Color(0.03, 0.09, 0.20, 0.42)
	sb.shadow_size = int(round(16.0 * k))
	sb.shadow_offset = Vector2(0, int(round(7.0 * k)))
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(
		clampf(float(DisplayServer.window_get_size().x) * 0.34, 280.0, 470.0) * k, 0)
	center.add_child(panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(round(12.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(row)

	var disc := PanelContainer.new()
	var dsb := StyleBoxFlat.new()
	dsb.bg_color = Color(0.05, 0.16, 0.34, 0.55)
	dsb.set_corner_radius_all(int(round(24.0 * k)))
	dsb.border_width_left = 2
	dsb.border_width_right = 2
	dsb.border_width_top = 2
	dsb.border_width_bottom = 2
	dsb.border_color = Color(1, 1, 1, 0.55)
	disc.add_theme_stylebox_override("panel", dsb)
	disc.custom_minimum_size = Vector2(maxf(38.0, 46.0 * k), maxf(38.0, 46.0 * k))
	disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(disc)
	var dc := CenterContainer.new()
	dc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.add_child(dc)
	var lock := TextureRect.new()
	lock.custom_minimum_size = Vector2(maxf(18.0, 23.0 * k), maxf(18.0, 23.0 * k))
	lock.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	lock.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	lock.set_script(preload("res://scripts/ui/game_icon.gd"))
	lock.set("kind", "lock")
	lock.set("tint", ThemeFactory.COLORS["white"])
	lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dc.add_child(lock)

	var copy := VBoxContainer.new()
	copy.add_theme_constant_override("separation", int(round(2.0 * k)))
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(copy)

	var head := UIKit.label(title.to_upper(), maxi(11, int(round(15.0 * k))),
		ThemeFactory.COLORS["white"], &"black")
	head.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	copy.add_child(head)

	var body := UIKit.label(text, maxi(11, int(round(13.0 * k))),
		Color(0.86, 0.94, 1.0, 0.98), &"semibold")
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.custom_minimum_size = Vector2(0, 0)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	copy.add_child(body)

	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	tree.root.add_child(layer)
	_locked_layer = layer

	panel.modulate.a = 0.0
	if Motion.enabled():
		panel.scale = Vector2(0.94, 0.94)
		panel.pivot_offset = panel.size * 0.5
		var tw := panel.create_tween()
		tw.set_parallel(true)
		tw.tween_property(panel, "modulate:a", 1.0, 0.20)
		tw.tween_property(panel, "scale", Vector2.ONE, 0.24) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		var hold := panel.create_tween()
		hold.tween_interval(2.9)
		hold.tween_property(panel, "modulate:a", 0.0, 0.28)
		hold.tween_callback(func() -> void:
			if is_instance_valid(layer):
				if _locked_layer == layer:
					_locked_layer = null
				layer.queue_free())
	else:
		panel.modulate.a = 1.0
		tree.create_timer(2.9).timeout.connect(func() -> void:
			if is_instance_valid(layer):
				if _locked_layer == layer:
					_locked_layer = null
				layer.queue_free())

# ---------------------------------------------------------------- welcome

static func welcome_popup(is_returning: bool, name: String) -> CanvasLayer:
	var s := scaffold(Color.WHITE, 430.0)
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]
	var k := _k()

	# Newton greets them - the mark is the brand moment, not a generic glyph.
	var mark := NewtonMark.new()
	mark.custom_minimum_size = Vector2(124, 124)
	mark.pivot_offset = Vector2(62, 62)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(mark)

	var title := UIKit.label(
		Localization.t("welcome_back") if is_returning else Localization.t("welcome_explorer"),
		maxi(20, int(28 * k)), INK, &"black")
	title.horizontal_alignment = 1
	title.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(title)

	if is_returning and name != "":
		var greet := UIKit.label(Localization.tf("welcome_back_name", name),
			maxi(15, int(20 * k)), ThemeFactory.COLORS["orange_600"], &"black")
		greet.horizontal_alignment = 1
		greet.autowrap_mode = TextServer.AUTOWRAP_WORD
		vb.add_child(greet)
	else:
		var sub := UIKit.label(Localization.t("ready_explore"),
			maxi(12, int(16 * k)), ThemeFactory.COLORS["text_body"], &"regular")
		sub.horizontal_alignment = 1
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD
		vb.add_child(sub)

	# CLOSE, not CONTINUE. Every button on this screen does the same single thing -
	# dismiss the popup - so a label promising "continue" was both inaccurate and
	# exactly the generic-navigation wording the final direction removes. A
	# dismissal is a real action and CLOSE is on the list of controls that stay.
	var btn := GameButtons.primary(Localization.t("close"), k)
	btn.custom_minimum_size = Vector2(230, maxf(52, 60 * k))
	btn.pressed.connect(func() -> void: dismiss(layer, panel))
	vb.add_child(btn)

	Motion.popup_open(panel)
	return layer

# ---------------------------------------------------------------- reward

## The post-experiment completion board for a physics laboratory.
##
## Presentation only, exactly like the Progress Check celebration above: the
## lab decides WHEN it has been completed and pays its own XP, and this board
## simply reports that state. `on_review` keeps the learner on the finished
## stage, `on_retry` restarts the experiment, and `on_continue` leaves the lab
## through the same flow MARK COMPLETE already used.
##
## Every line of copy is supplied by the calling laboratory, so the board can
## never describe an experiment that did not just happen. The result line is
## built from live values in that lab, not from a canned sentence.
static func simulation_complete_popup(experiment_title: String, summary: String,
		result_text: String, concept: String, takeaway: String, xp_earned: int,
		on_review: Callable, on_retry: Callable, on_continue: Callable) -> CanvasLayer:
	# THE BOARD IS SIZED AGAINST THE FRAME, NOT AGAINST A FIXED 720.
	#
	# The old board reserved `viewport_h - 290` for its scroll pane and then added
	# a gold ribbon, a title, a summary, an XP pill and three action plates on
	# top of that allowance. On a 720-px frame that came to 785 px, so CONTINUE
	# was cut off at the bottom edge - the one thing a completion board must
	# never do. The chrome is measured below, and the scroll pane gets exactly
	# what is left.
	var frame := _frame_size()
	var k := clampf(frame.y / 720.0, 0.62, 1.0)
	var compact: bool = frame.y < 660.0
	# This board carries three short paragraphs. A 500-px plate made every one
	# of them wrap twice and made the board tall; it now takes a share of the
	# frame's width, within limits, so a wide screen is a SHORT board.
	var want_w: float = clampf(frame.x * 0.45, 340.0, 620.0)
	want_w = minf(want_w, maxf(300.0, frame.x - 48.0))
	var s := scaffold(Color.WHITE, want_w)
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]
	panel.custom_minimum_size.x = want_w
	vb.add_theme_constant_override("separation", int(round((6.0 if compact else 8.0) * k)))

	# HEADER. One gold ribbon with the achievement glyph: the state reads before
	# a word is read, exactly like the PAUSED and UNLOCKED ribbons.
	vb.add_child(banner(Localization.t("experiment_completed"), "gold", k, "star"))

	# TITLE. The experiment's own name, on the board's own surface.
	var title := UIKit.label(experiment_title, maxi(16, int(round(21.0 * k))),
		INK, &"black")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_child(title)

	if not summary.strip_edges().is_empty():
		var sub := UIKit.label(summary, maxi(11, ThemeFactory.fs("body", k)),
			ThemeFactory.COLORS["text_body"], &"regular")
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(sub)

	# BODY. Only this part scrolls. The header above and the reward and the
	# actions below are pinned, so a long observation can never push a button
	# out of reach.
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", int(round(5.0 * k)))
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(scroll)
	scroll.add_child(body)

	if not result_text.strip_edges().is_empty():
		body.add_child(_completion_block(
			Localization.t("what_you_observed"), result_text, "blue", k))
	if not concept.strip_edges().is_empty():
		body.add_child(_completion_block(
			Localization.t("what_you_learned"), concept, "green", k))
	if not takeaway.strip_edges().is_empty():
		body.add_child(_completion_block(
			Localization.t("your_takeaway"), takeaway, "amber", k))

	# REWARD. A gold plate with its star, outside the scroll pane: the prize
	# stays on screen on every frame and at every text size.
	if xp_earned > 0:
		vb.add_child(_xp_plate(xp_earned, k))

	# --- actions -----------------------------------------------------------
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", int(round(6.0 * k)))
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_child(actions)

	# The brief's order: review first, retry second, leave last. REVIEW and TRY
	# AGAIN share one row at every size now - stacking them cost the body 60 px
	# on the frames that had the least to spare. CONTINUE keeps its own primary
	# plate underneath, because it is the action that moves the lesson on.
	var review := GameButtons.cream(Localization.t("review_experiment"), k)
	review.name = "Review"
	review.focus_mode = Control.FOCUS_ALL
	review.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		dismiss(layer, panel)
		if on_review.is_valid():
			on_review.call_deferred())

	var retry := GameButtons.cream(Localization.t("try_again"), k)
	retry.name = "Retry"
	retry.focus_mode = Control.FOCUS_ALL
	retry.pressed.connect(func() -> void:
		AudioManager.sfx("select")
		dismiss(layer, panel)
		if on_retry.is_valid():
			on_retry.call_deferred())

	var row := HBoxContainer.new()
	row.name = "SecondaryRow"
	row.add_theme_constant_override("separation", int(round(6.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for b in [review, retry]:
		b.custom_minimum_size = Vector2(0, maxf(44.0, 48.0 * k))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(b)
	actions.add_child(row)

	var cont := GameButtons.primary(Localization.t("continue_after_experiment"), k)
	cont.name = "Continue"
	cont.custom_minimum_size = Vector2(0, maxf(46.0, 54.0 * k))
	cont.focus_mode = Control.FOCUS_ALL
	with_icon(cont, "next", k)
	cont.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		dismiss(layer, panel)
		if on_continue.is_valid():
			on_continue.call_deferred())
	actions.add_child(cont)

	# A completion board is read at arm's length on a phone; floor the action
	# label size so a short frame does not shrink CONTINUE into a caption.
	for b in [review, retry, cont]:
		TextScale.apply_to(b, "button", maxi(13, int(round(15.0 * k))))

	# Fit the board inside the frame. The scroll pane is the only flexible
	# part, so it takes what the chrome leaves and nothing more.
	var fit := func() -> void:
		await body.get_tree().process_frame
		if not (is_instance_valid(body) and is_instance_valid(scroll) \
				and is_instance_valid(panel)):
			return
		var inner: Control = panel.get_child(0) if panel.get_child_count() > 0 else null
		var vp: Vector2 = body.get_viewport().get_visible_rect().size
		if vp.y <= 0.0:
			vp = _frame_size()
		# The board's own padding, read from the material itself rather than
		# estimated, so a change to the scaffold's margins cannot make this
		# arithmetic wrong.
		var outer_pad: float = 0.0
		var inner_pad: float = 0.0
		if inner != null:
			outer_pad = panel.get_combined_minimum_size().y \
				- inner.get_combined_minimum_size().y
			inner_pad = inner.get_combined_minimum_size().y \
				- vb.get_combined_minimum_size().y
		var fixed: float = -scroll.get_combined_minimum_size().y
		for ch in vb.get_children():
			if ch is Control:
				fixed += (ch as Control).get_combined_minimum_size().y
		fixed += float(vb.get_theme_constant("separation")) \
			* float(maxi(0, vb.get_child_count() - 1))
		# The board keeps a small stand-off from the edge of the frame. The app
		# does not read the display's safe area anywhere, so this margin is the
		# only guard a rounded corner or a cutout gets; it is deliberately
		# bigger than the 8 px the old fixed allowance happened to leave.
		var margin: float = maxf(10.0, 16.0 * k)
		var allow: float = vp.y - 2.0 * margin - outer_pad - inner_pad - fixed
		allow = maxf(48.0, allow)
		var want_h: float = body.get_combined_minimum_size().y + 2.0
		scroll.custom_minimum_size.y = clampf(want_h, 48.0, allow)
		panel.reset_size()
		if is_instance_valid(cont):
			cont.grab_focus()
	if body.is_inside_tree():
		fit.call()
	else:
		body.tree_entered.connect(fit, CONNECT_ONE_SHOT)

	Motion.popup_open(panel)
	return layer

## The virtual frame the UI is laid out in.
##
## The project stretches with `canvas_items` + `expand`, so the control space can
## be WIDER OR SHORTER than the window: at 800x480 the layout still runs in a
## 1280-wide frame and the whole thing is scaled. Sizing a board against the
## window size would reserve the wrong amount of room on every phone that is not
## exactly 16:9.
static func _frame_size() -> Vector2:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.root != null:
		var r: Vector2 = tree.root.get_visible_rect().size
		if r.x > 0.0 and r.y > 0.0:
			return r
	var s := DisplayServer.window_get_size()
	return Vector2(maxf(640.0, float(s.x)), maxf(360.0, float(s.y)))

## The reward plate: a gold pill with its star, so "+15 XP" reads as a prize
## rather than as another line of text.
static func _xp_plate(xp: int, k: float) -> Control:
	var plate := PanelContainer.new()
	plate.name = "Reward"
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["amber_500"]
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = int(round(14.0 * k))
	sb.content_margin_right = int(round(16.0 * k))
	sb.content_margin_top = int(round(4.0 * k))
	sb.content_margin_bottom = int(round(4.0 * k))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = AdventureHud.GOLD_DEEP
	sb.shadow_color = Color(0.20, 0.13, 0.04, 0.26)
	sb.shadow_size = int(round(6.0 * k))
	sb.shadow_offset = Vector2(0, int(round(3.0 * k)))
	plate.add_theme_stylebox_override("panel", sb)
	plate.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(round(8.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(row)
	var glyph := _banner_glyph("star", k)
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	glyph.custom_minimum_size = Vector2(maxf(15.0, 19.0 * k), maxf(15.0, 19.0 * k))
	row.add_child(glyph)
	var l := UIKit.label("+%d XP" % xp, maxi(13, int(round(17.0 * k))), INK, &"black")
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(l)
	return plate

## One labelled block inside the completion board: a small caps caption and a
## readable paragraph. Uses the same parchment wells as every other dialog.
static func _completion_block(caption: String, copy: String, tone: String,
		k: float) -> Control:
	var card := content_card(k, tone)
	# Tighter than the generic card: three of these stack on one board, and the
	# board has to leave room for a pinned reward and three action plates. The
	# horizontal margins stay, because the copy needs its breathing room there.
	var base := card.get_theme_stylebox("panel") as StyleBoxFlat
	if base != null:
		var tight := base.duplicate() as StyleBoxFlat
		tight.content_margin_top = int(round(9.0 * k))
		tight.content_margin_bottom = int(round(9.0 * k))
		card.add_theme_stylebox_override("panel", tight)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", int(round(2.0 * k)))
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)
	var head := UIKit.label(caption.to_upper(), maxi(10, int(round(11.0 * k))),
		ThemeFactory.COLORS["text_muted"], &"bold")
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(head)
	var body := UIKit.label(copy, maxi(13, ThemeFactory.fs("body", k)),
		INK, &"regular")
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(body)
	return card

static func reward_popup(title: String, message: String, xp: int) -> CanvasLayer:
	var s := scaffold(ThemeFactory.COLORS["orange_100"], 420.0)
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]
	var k := _k()

	# A gold banner carries the reward's name; the star beneath is the emblem.
	vb.add_child(banner(title, "gold", k, "star"))

	var icon := avatar("star", AdventureHud.GOLD_DEEP, maxf(74.0, 92.0 * k))
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vb.add_child(icon)

	var m := UIKit.label(message, maxi(12, int(15 * k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	m.horizontal_alignment = 1
	m.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(m)

	if xp > 0:
		vb.add_child(pill("+%d XP" % xp, ThemeFactory.COLORS["amber_500"], INK, k))
		AudioManager.sfx("xp")

	var btn := GameButtons.primary(Localization.t("close"), k)
	btn.custom_minimum_size = Vector2(210, maxf(44, 52 * k))
	btn.pressed.connect(func() -> void: dismiss(layer, panel))
	vb.add_child(btn)

	Motion.popup_open(panel)
	Motion.badge_unlock_bounce(icon)
	return layer

# ---------------------------------------------------------------- badge

static func badge_popup(badge: Dictionary) -> CanvasLayer:
	var s := scaffold(Color.WHITE, 420.0)
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]
	var k := _k()

	vb.add_child(banner(Localization.t("badge_unlocked"), "gold", k, "trophy"))

	var icon := avatar(str(badge.icon), AdventureHud.GOLD_DEEP,
		maxf(92.0, 116.0 * k))
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	vb.add_child(icon)

	var t := UIKit.label(ContentDB.badge_title(badge), maxi(18, int(24 * k)),
		INK, &"black")
	t.horizontal_alignment = 1
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(t)

	var d := UIKit.label(ContentDB.badge_desc(badge), maxi(11, int(14 * k)),
		ThemeFactory.COLORS["text_muted"], &"regular")
	d.horizontal_alignment = 1
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(d)

	vb.add_child(pill("+%d XP" % int(badge.xp),
		ThemeFactory.COLORS["amber_500"], INK, k))

	var btn := GameButtons.primary(Localization.t("close"), k)
	btn.custom_minimum_size = Vector2(210, maxf(44, 52 * k))
	btn.pressed.connect(func() -> void: dismiss(layer, panel))
	vb.add_child(btn)

	Motion.popup_open(panel)
	Motion.badge_unlock_bounce(icon)
	AudioManager.sfx("badge")
	return layer

# ------------------------------------------------------ badge detail

## The SEE BADGE board: what a badge is, whether it has been earned, and - for
## a locked one - what the learner has to do to earn it.
##
## Every line comes from the live save and from ContentDB: the title and the
## requirement are the badge's own localised strings, the reward is the badge's
## own `xp`, and the status is `GameState.unlocked_badges` as it stands when the
## board opens. Opening the board changes nothing - it awards no badge, adds no
## XP and writes no save.
##
## The save does not record a date earned or a progress count for a badge, so
## this board shows neither. A made-up date or a "2 of 3" would be a claim the
## app cannot support.
##
## The artwork gets a plate of its own at 118 px, large enough to recognise;
## the requirement and the reward sit in the same parchment well every other
## dialog uses, and the whole middle scrolls on a short frame or at Extra
## Large text.
static func badge_detail(badge: Dictionary, unlocked: bool) -> CanvasLayer:
	var k := _k()
	var s := scaffold(Color.WHITE, maxf(340.0, 430.0 * k))
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]
	vb.add_theme_constant_override("separation", int(round(9.0 * k)))

	vb.add_child(banner(
		Localization.t("badge_detail_earned") if unlocked
			else Localization.t("badge_detail_locked"),
		"gold" if unlocked else "blue", k))

	# --- the artwork ---------------------------------------------------
	var plate := PanelContainer.new()
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color("FFF9E9")
	psb.set_corner_radius_all(int(round(18.0 * k)))
	psb.content_margin_left = int(round(14.0 * k))
	psb.content_margin_right = int(round(14.0 * k))
	psb.content_margin_top = int(round(12.0 * k))
	psb.content_margin_bottom = int(round(12.0 * k))
	psb.border_width_left = maxi(2, int(round(3.0 * k)))
	psb.border_width_right = maxi(2, int(round(3.0 * k)))
	psb.border_width_top = maxi(2, int(round(3.0 * k)))
	psb.border_width_bottom = maxi(3, int(round(4.0 * k)))
	psb.border_color = AdventureHud.GOLD_DEEP if unlocked else Color("9FB0C2")
	ThemeFactory.apply_shadow(psb, "raised", 0.14)
	plate.add_theme_stylebox_override("panel", psb)
	plate.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var d: float = maxf(84.0, 118.0 * k)
	var disc := Control.new()
	disc.custom_minimum_size = Vector2(d, d)
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.set_script(preload("res://scripts/ui/badge_disc.gd"))
	disc.set("kind", str(badge.get("icon", "star")))
	disc.set("unlocked", unlocked)
	plate.add_child(disc)
	vb.add_child(plate)

	# --- name and status -----------------------------------------------
	var title := UIKit.label(ContentDB.badge_title(badge),
		maxi(17, ThemeFactory.fs("screen_title", k)), INK, &"black")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(title)

	vb.add_child(pill(
		Localization.t("badge_status_earned") if unlocked
			else Localization.t("locked"),
		Color("2E9B4F") if unlocked else Color("6B7C8F"),
		ThemeFactory.COLORS["white"], k))

	# --- requirement, reward, and the locked hint ----------------------
	# One scroll pane, so a short frame or the largest text setting scrolls the
	# middle of the board instead of pushing CLOSE off the screen.
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", int(round(8.0 * k)))
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var viewport_h: int = DisplayServer.window_get_size().y
	if viewport_h <= 0:
		viewport_h = 720
	# A starting height, then the real content height once it is known. A fixed
	# 320 px left a tall empty band between the reward and CLOSE on a desktop
	# frame, which read as missing content.
	scroll.custom_minimum_size = Vector2(0,
		clampf(float(viewport_h) - 300.0, 90.0, 320.0))
	vb.add_child(scroll)
	scroll.add_child(body)

	# The requirement IS the badge's description: "Completed the First Law
	# quiz" is both what the badge describes and what earns it. No second
	# sentence is invented for it.
	body.add_child(_completion_block(
		Localization.t("badge_earned_caption") if unlocked
			else Localization.t("badge_requirement_caption"),
		ContentDB.badge_desc(badge), "green" if unlocked else "blue", k))

	if unlocked:
		var xp: int = int(badge.get("xp", 0))
		if xp > 0:
			var row := HBoxContainer.new()
			row.alignment = BoxContainer.ALIGNMENT_CENTER
			row.add_theme_constant_override("separation", int(round(8.0 * k)))
			var cap := UIKit.label(
				Localization.t("badge_reward_caption"),
				maxi(10, int(round(11.0 * k))),
				ThemeFactory.COLORS["text_muted"], &"bold")
			row.add_child(cap)
			row.add_child(pill("+%d XP" % xp,
				ThemeFactory.COLORS["amber_500"], INK, k))
			body.add_child(row)
	else:
		var hint := UIKit.label(Localization.t("badge_locked_hint"),
			maxi(11, ThemeFactory.fs("body", k)),
			ThemeFactory.COLORS["text_body"], &"regular")
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body.add_child(hint)

	# --- the one action -------------------------------------------------
	var close_btn := GameButtons.primary(Localization.t("close"), k)
	close_btn.custom_minimum_size = Vector2(maxf(180.0, 220.0 * k),
		maxf(44.0, 52.0 * k))
	close_btn.pressed.connect(func() -> void: dismiss(layer, panel))
	vb.add_child(close_btn)

	# Shrink the pane to its content, never past the frame. On a short frame or
	# at Extra Large text the cap wins and the middle scrolls instead.
	var fit := func() -> void:
		await body.get_tree().process_frame
		if not (is_instance_valid(body) and is_instance_valid(scroll)):
			return
		var h: float = body.get_combined_minimum_size().y
		scroll.custom_minimum_size.y = clampf(h + 4.0, 90.0,
			maxf(120.0, float(viewport_h) - 300.0))
		panel.reset_size()
	if body.is_inside_tree():
		fit.call()
	else:
		body.tree_entered.connect(fit, CONNECT_ONE_SHOT)

	Motion.popup_open(panel)
	return layer

# ---------------------------------------------------------------- confirm

## A destructive/confirmation card.
##
## `icon` is a Lucide concept ("quit", "reset", "back") drawn in a coloured
## disc above the heading; `tone` picks its colour and defaults to destructive.
## Both are optional so every existing call keeps working, but the shared exit,
## reset and profile dialogs pass them.
static func confirm_dialog(title: String, desc: String, confirm_text: String = "",
		on_confirm: Callable = Callable(), cancel_text: String = "",
		icon: String = "", tone: String = "coral") -> CanvasLayer:
	var k := _k()
	var s := scaffold(Color.WHITE, maxf(330.0, 410.0 * k))
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]

	if not icon.is_empty():
		var pair := _tone_colors(tone)
		vb.add_child(icon_disc(icon, pair[0], maxf(48.0, 56.0 * k), k))

	var t := UIKit.label(title.to_upper(), maxi(18, int(26 * k)), INK, &"black")
	t.horizontal_alignment = 1
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(t)

	var card := content_card(k)
	vb.add_child(card)
	var d := UIKit.label(desc, maxi(12, int(15 * k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	d.horizontal_alignment = 1
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(d)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(round(12.0 * k)))
	vb.add_child(row)

	# CANCEL is the blue, safe action in the reference - not the destructive one.
	var cancel_btn := GameButtons.primary(
		cancel_text if cancel_text != "" else Localization.t("cancel"), k)
	cancel_btn.custom_minimum_size = Vector2(maxf(120, 160 * k), maxf(48, 56 * k))
	cancel_btn.pressed.connect(func() -> void: dismiss(layer, panel))
	row.add_child(cancel_btn)

	var confirm_btn := GameButtons.danger(
		confirm_text if confirm_text != "" else Localization.t("confirm"), k)
	confirm_btn.custom_minimum_size = Vector2(maxf(120, 160 * k), maxf(48, 56 * k))
	confirm_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	confirm_btn.pressed.connect(func() -> void:
		dismiss(layer, panel)
		if on_confirm.is_valid():
			on_confirm.call()
	)
	row.add_child(confirm_btn)

	Motion.popup_open(panel)
	return layer

## An informational card: one heading, one body well, one blue action.
##
## The help card on the Vocabulary screen used `confirm_dialog`, which gave a
## "GOT IT" help message a red destructive button and a CANCEL next to it. An
## explanation is not a decision, so it gets its own shape - no red, no second
## button.
static func info_dialog(title: String, message: String, cta_text: String = "",
		icon: String = "", tone: String = "blue") -> CanvasLayer:
	var k := _k()
	var s := scaffold(Color.WHITE, maxf(320.0, 410.0 * k))
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]

	if not icon.is_empty():
		var pair := _tone_colors(tone)
		vb.add_child(icon_disc(icon, pair[0], maxf(46.0, 54.0 * k), k))

	var t := UIKit.label(title.to_upper(), maxi(18, int(25 * k)), INK, &"black")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(t)

	var card := content_card(k, "blue")
	vb.add_child(card)
	var d := UIKit.label(message, maxi(11, int(14 * k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(d)

	var btn := GameButtons.primary(
		cta_text if not cta_text.is_empty() else Localization.t("close"), k)
	btn.custom_minimum_size = Vector2(maxf(170.0, 220.0 * k), maxf(50.0, 58.0 * k))
	with_icon(btn, "check", k)
	btn.pressed.connect(func() -> void: dismiss(layer, panel))
	vb.add_child(btn)

	Motion.popup_open(panel)
	return layer

# ------------------------------------------------------- session completion

## The completion celebration for a finished Progress Check.
##
## This is presentation only. It is shown by the Results screen when the quiz's
## own `_finish_quiz` reported a FIRST completion (`GameState.complete_session`
## returned true), and it changes no score, no XP, no completion record and no
## unlock. `on_continue` receives the session the learner should move to; the
## caller decides that through `GameState.next_session_after`, so the button can
## never unlock or open a session the progression rules do not already allow.
##
## `unlocked_law` / `unlocked_session_no` are READ FROM THE RUN, never computed
## here: the quiz snapshotted the unlock state around its own completion call and
## stored what changed. They only choose which green line to show.
static func session_complete_popup(session_no: int, session_title: String,
		score_text: String, pct: int, xp_earned: int, next_session_no: int,
		all_complete: bool, on_continue: Callable, on_hub: Callable,
		unlocked_law: String = "", unlocked_session_no: int = 0) -> CanvasLayer:
	var k := _k()
	var s := scaffold(Color.WHITE, maxf(340.0, 480.0 * k))
	var layer: CanvasLayer = s[0]
	var panel: Control = s[1]
	var vb: VBoxContainer = s[2]
	vb.add_theme_constant_override("separation", int(round(8.0 * k)))

	# --- the medal: a physics reward, not a generic icon ------------------
	var art := SessionCompleteArt.new()
	art.custom_minimum_size = Vector2(maxf(112.0, 132.0 * k), maxf(112.0, 132.0 * k))
	art.pivot_offset = art.custom_minimum_size * 0.5
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(art)

	# --- heading ----------------------------------------------------------
	var heading := UIKit.label(
		Localization.t("session_completed_all_title") if all_complete
			else Localization.t("session_completed_title"),
		maxi(19, ThemeFactory.fs("screen_title", k)), INK, &"black")
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(heading)

	# --- session identity: number and title -------------------------------
	var chips := HBoxContainer.new()
	chips.alignment = BoxContainer.ALIGNMENT_CENTER
	chips.add_theme_constant_override("separation", int(6))
	chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(chips)
	chips.add_child(_completion_chip("SESSION %d" % session_no,
		ThemeFactory.COLORS["blue_600"], k))
	if not session_title.strip_edges().is_empty():
		chips.add_child(_completion_chip(session_title.to_upper(),
			ThemeFactory.COLORS["navy_800"], k))

	# --- supporting message -----------------------------------------------
	var message: String = Localization.t("session_completed_message")
	if all_complete:
		message = Localization.t("session_completed_all_message")
	elif next_session_no <= 0:
		message = Localization.t("session_completed_next_unavailable")
	var msg := UIKit.label(message,
		maxi(11, ThemeFactory.fs("body", k)),
		ThemeFactory.COLORS["text_body"], &"regular")
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(msg)

	# --- what this completion opened --------------------------------------
	# A green success strip, not a second modal: the learner is already looking
	# at the completion board, so the new content belongs on it. The strip is
	# only built when the quiz reported a real state change on a FIRST pass.
	var unlock: Control = null
	if not unlocked_law.strip_edges().is_empty():
		var law_name := ContentDB.law_title(ContentDB.law_by_id(unlocked_law))
		unlock = _unlock_strip(
			Localization.t("unlock_law_title"),
			Localization.tf("unlock_law_message", law_name), k)
	elif unlocked_session_no > 0:
		unlock = _unlock_strip(
			Localization.t("unlock_session_title"),
			Localization.tf("unlock_session_message",
				[session_title_for(unlocked_session_no)]), k)
	if unlock != null:
		vb.add_child(unlock)

	# --- the actual score --------------------------------------------------
	var score_panel := content_card(k, "blue")
	vb.add_child(score_panel)

	var sv := VBoxContainer.new()
	sv.alignment = BoxContainer.ALIGNMENT_CENTER
	sv.add_theme_constant_override("separation", int(2))
	sv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_panel.add_child(sv)

	var score_caption := UIKit.label(
		Localization.t("session_completed_score").to_upper(),
		maxi(9, ThemeFactory.fs("tiny", k)),
		ThemeFactory.COLORS["blue_700"], &"bold")
	score_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sv.add_child(score_caption)

	var score_value := UIKit.label("%s   %d%%" % [score_text, pct],
		ThemeFactory.fs("score", k), ThemeFactory.COLORS["navy_800"], &"black")
	score_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sv.add_child(score_value)

	# XP only when it was actually awarded. A zero award is not a reward and
	# is not shown as one.
	if xp_earned > 0:
		var xp := pill("+%d XP" % xp_earned,
			ThemeFactory.COLORS["amber_500"], INK, k)
		sv.add_child(xp)

	# --- actions ----------------------------------------------------------
	if not all_complete and next_session_no > 0:
		var keep := UIKit.label(Localization.t("session_completed_keep_going"),
			maxi(10, ThemeFactory.fs("small", k)),
			ThemeFactory.COLORS["text_muted"], &"regular")
		keep.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		keep.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vb.add_child(keep)

		var primary := GameButtons.primary(
			Localization.t("continue_next_session"), k)
		primary.custom_minimum_size = Vector2(
			maxf(210.0, 250.0 * k), maxf(44.0, 54.0 * k))
		with_icon(primary, "next", k)
		primary.pressed.connect(func() -> void:
			AudioManager.sfx("select")
			dismiss(layer, panel)
			if on_continue.is_valid():
				on_continue.call_deferred())
		vb.add_child(primary)

		var secondary := GameButtons.cream(
			Localization.t("back_to_learning_hub"), k)
		secondary.custom_minimum_size = Vector2(
			maxf(190.0, 230.0 * k), maxf(40.0, 50.0 * k))
		secondary.pressed.connect(func() -> void:
			AudioManager.sfx("click")
			dismiss(layer, panel)
			if on_hub.is_valid():
				on_hub.call_deferred())
		vb.add_child(secondary)
	else:
		# Final session, or a completion whose next session is not eligible:
		# the only honest action is back to the hub. No phantom next button.
		var primary := GameButtons.primary(
			Localization.t("back_to_learning_hub"), k)
		primary.custom_minimum_size = Vector2(
			maxf(210.0, 250.0 * k), maxf(44.0, 54.0 * k))
		primary.pressed.connect(func() -> void:
			AudioManager.sfx("click")
			dismiss(layer, panel)
			if on_hub.is_valid():
				on_hub.call_deferred())
		vb.add_child(primary)

	# A short frame or Extra Large text must not push the celebration off the
	# screen. The content becomes one scroll pane with a height that fits the
	# current viewport; on the usual 720 px landscape frame it is tall enough to
	# show everything without scrolling, and on a 320 px stress frame it scrolls.
	var viewport_h: int = DisplayServer.window_get_size().y
	if viewport_h <= 0:
		viewport_h = 720
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", int(round(8.0 * k)))
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(scroll)
	scroll.add_child(body)
	for child in vb.get_children():
		if child == scroll:
			continue
		vb.remove_child(child)
		body.add_child(child)

	# One pane tall enough for the whole celebration on a 720-px frame, capped
	# so a short frame scrolls instead of overflowing. The body centres inside
	# it, so a shorter card (no unlock strip) shares the spare height above and
	# below rather than leaving a band of blank parchment at the bottom.
	scroll.custom_minimum_size = Vector2(0,
		clampf(float(viewport_h) - 120.0, 220.0, 600.0))

	Motion.popup_open(panel)
	# The celebration's own motion waits until the layer is actually in the
	# tree. `Node.create_tween()` needs a tree-bound node, and this popup is
	# BUILT before `Router.show_popup` adds it - so creating the sway tween here
	# used to be a no-op at best and an error at worst.
	var entered := func() -> void:
		if not is_instance_valid(art):
			return
		# Lay out once, then shrink the pane to the content it actually holds.
		# The build-time measurement is unreliable because the labels have not
		# been laid out yet; after a frame it is exact, so the card ends where
		# the buttons end instead of carrying a band of empty parchment.
		await art.get_tree().process_frame
		if is_instance_valid(body) and is_instance_valid(scroll):
			var h: float = body.get_combined_minimum_size().y
			scroll.custom_minimum_size.y = clampf(h + 4.0, 220.0,
				maxf(220.0, float(viewport_h) - 110.0))
			panel.reset_size()
		if not is_instance_valid(art):
			return
		Motion.badge_unlock_bounce(art)
		if unlock != null and is_instance_valid(unlock):
			Motion.card_enter(unlock, 0.18)
		if Motion.enabled() and Quality.ambient_enabled:
			var tw := art.create_tween().set_loops()
			tw.tween_property(art, "rotation", deg_to_rad(2.0), 1.6) \
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
			tw.tween_property(art, "rotation", deg_to_rad(-2.0), 1.6) \
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	if art.is_inside_tree():
		entered.call()
	else:
		art.tree_entered.connect(entered, CONNECT_ONE_SHOT)
	return layer

## "Session 2 - Moving with Force" for the unlock strip. Falls back to the
## number alone if the bank has no title for it, so the line is never blank.
static func session_title_for(session_no: int) -> String:
	var title := ContentDB.session_title(session_no).strip_edges()
	if title.is_empty():
		return "Session %d" % session_no
	return "Session %d - %s" % [session_no, title]

## The green "what just unlocked" plate. One line names the achievement, the
## second names the actual content that opened.
static func _unlock_strip(caption: String, name: String, k: float) -> Control:
	var card := content_card(k, "green")
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(round(10.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(row)
	var disc := icon_disc("check", Color("2E9B4F"), maxf(34.0, 38.0 * k), k)
	disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(disc)
	var copy := VBoxContainer.new()
	copy.add_theme_constant_override("separation", int(0))
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	copy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(copy)
	var head := UIKit.label(caption.to_upper(), maxi(10, int(round(13.0 * k))),
		Color("1B6B37"), &"black")
	head.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	copy.add_child(head)
	var body := UIKit.label(name, maxi(12, int(round(16.0 * k))),
		INK, &"extrabold")
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	copy.add_child(body)
	return card

## A small rounded identity chip used by the completion modal.
static func _completion_chip(text: String, tint: Color, k: float) -> Control:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(tint, 0.12)
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = int(maxf(8.0, 12.0 * k))
	sb.content_margin_right = int(maxf(8.0, 12.0 * k))
	sb.content_margin_top = int(maxf(2.0, 4.0 * k))
	sb.content_margin_bottom = int(maxf(2.0, 4.0 * k))
	p.add_theme_stylebox_override("panel", sb)
	var l := UIKit.label(text, maxi(10, ThemeFactory.fs("tiny", k)),
		tint, &"extrabold")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p

static func _k() -> float:
	var h: int = DisplayServer.window_get_size().y
	if h <= 0:
		h = 720
	return clampf(float(h) / 720.0, 0.62, 1.0)

## The medal illustration: ribbons, a gold disc, a white star and a ring of
## confetti. Drawn procedurally, so it ships in the APK at no asset cost.
class SessionCompleteArt extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var side := minf(size.x, size.y)
		if side < 8.0:
			return
		var c := size * 0.5
		var r := side * 0.27

		# Confetti ring. Alternating brand colours, kept clear of the medal.
		var confetti := [
			ThemeFactory.COLORS["blue_500"],
			ThemeFactory.COLORS["coral_500"],
			ThemeFactory.COLORS["amber_500"],
			ThemeFactory.COLORS["success_500"],
		]
		for i in 10:
			var ang := -PI * 0.5 + float(i) * TAU / 10.0
			var rad := r * (1.42 if i % 2 == 0 else 1.62)
			var p := c + Vector2(cos(ang), sin(ang)) * rad
			var col: Color = confetti[i % confetti.size()]
			if i % 3 == 0:
				draw_circle(p, maxf(2.0, side * 0.012), col)
			else:
				var d := maxf(4.0, side * 0.022)
				draw_colored_polygon(PackedVector2Array([
					p + Vector2(0.0, -d * 0.5),
					p + Vector2(d * 0.5, 0.0),
					p + Vector2(0.0, d * 0.5),
					p + Vector2(-d * 0.5, 0.0),
				]), col)

		# Ribbons behind the medal, in the two brand blues/coral.
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(-r * 0.66, -r * 1.62),
			c + Vector2(-r * 0.12, -r * 0.42),
			c + Vector2(-r * 0.46, -r * 0.18),
		]), ThemeFactory.COLORS["blue_600"])
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(r * 0.66, -r * 1.62),
			c + Vector2(r * 0.12, -r * 0.42),
			c + Vector2(r * 0.46, -r * 0.18),
		]), ThemeFactory.COLORS["coral_500"])

		# Medal: cast shadow, gold disc, inner disc, rim and a soft highlight.
		draw_circle(c + Vector2(0.0, r * 0.12), r * 1.04,
			Color(0.08, 0.20, 0.36, 0.14))
		draw_circle(c, r, ThemeFactory.COLORS["amber_600"])
		draw_circle(c, r * 0.88, ThemeFactory.COLORS["amber_500"])
		draw_circle(c, r * 0.70, ThemeFactory.COLORS["amber_100"])
		draw_arc(c, r * 0.95, 0.0, TAU, 64,
			ThemeFactory.COLORS["amber_600"], maxf(1.5, side * 0.008), true)
		draw_arc(c - Vector2(r * 0.22, r * 0.24), r * 0.62,
			deg_to_rad(200.0), deg_to_rad(320.0), 24,
			Color(1.0, 1.0, 1.0, 0.55), maxf(1.2, side * 0.010), true)

		# The star on the medal.
		_star(c, r * 0.44, ThemeFactory.COLORS["white"])

	func _star(c: Vector2, radius: float, col: Color) -> void:
		var pts := PackedVector2Array()
		for i in 10:
			var ang := -PI * 0.5 + float(i) * PI / 5.0
			var rad := radius * (1.0 if i % 2 == 0 else 0.44)
			pts.append(c + Vector2(cos(ang), sin(ang)) * rad)
		draw_colored_polygon(pts, col)
