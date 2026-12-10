class_name ChoicePortal
extends RefCounted

## One illustrated destination portal for the Learning Hub.
##
## The whole tile is a Button, so hover, focus, press and disabled semantics -
## and the harness lookup by `stage_index` / `activity` - are exactly what every
## other door in the app offers. Everything the learner SEES is drawn as native
## vector art on one canvas node inside that button; nothing is a bitmap and
## nothing is flattened into a screenshot.
##
## Anatomy, from the supplied reference:
##   * a deep-gold rim around a parchment board
##   * a circular activity medallion straddling the top edge
##   * a sunlit illustrated window painted per activity
##   * a coloured title ribbon with a gold edge
##   * the activity's one-line promise on the parchment
##   * a gold PLAY plate at the foot, replaced by a grey LOCKED plate when the
##     activity is not open yet
##   * optional BEST n% tag on the assessment door, from the score the app
##     already stores
##
## The copy is supplied by the caller, which is what keeps this component free of
## any first-law assumptions and lets the whole tile be reused by another menu.

const PARCHMENT := Color("FFF3D6")
const PARCHMENT_DEEP := Color("F8E6BC")
const GOLD := Color("F3B93D")
const GOLD_DEEP := Color("C98712")
const GOLD_LIGHT := Color("FFE08A")
const NAVY := Color("14304F")
const NAVY_SOFT := Color("284A6B")
const INK_MUTED := Color("5F6B66")
const LOCKED_CREAM := Color("EBE8DB")
const LOCKED_RIM := Color("9AA096")


## Builds one portal.
##
## opts:
##   lock_reason  "" when the door is open, else a GameState lock constant
##   best         a stored best score percentage to wear (0 = none)
##   chosen       the approach picked on the choices screen
static func card(index: int, activity_id: String, title_text: String,
		desc_text: String, art: String, k: float, tile: Vector2,
		opts: Dictionary = {}) -> Button:
	var p := Portal.new()
	p.index = index
	p.activity_id = activity_id
	p.title_text = title_text
	p.desc_text = desc_text
	p.art = art
	p.k = k
	p.accent = RefKit.choice_accent(art)
	p.lock_reason = str(opts.get("lock_reason", ""))
	p.locked = not p.lock_reason.is_empty()
	p.best = int(opts.get("best", 0))
	p.chosen = bool(opts.get("chosen", false))
	p.custom_minimum_size = tile
	return p


class Portal extends Button:
	var index: int = 1
	var activity_id: String = ""
	var title_text: String = ""
	var desc_text: String = ""
	var art: String = "recall"
	var accent: Color = Color("156BC8")
	var k: float = 1.0
	var locked: bool = false
	var lock_reason: String = ""
	var chosen: bool = false
	var best: int = 0

	var _paint: _Paint
	var _title: Label
	var _desc: Label
	var _play: Label
	var _best: PanelContainer
	var _best_label: Label

	func _ready() -> void:
		name = "Portal%d" % index
		clip_text = false
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if locked \
			else Control.CURSOR_POINTING_HAND
		set_meta("stage_index", index)
		set_meta("activity", activity_id)
		set_meta("art", art)
		set_meta("accent", accent.to_html(false))
		if chosen:
			set_meta("chosen", true)
		if locked:
			set_meta("locked", true)
			set_meta("lock_reason", lock_reason)
			disabled = true
			# No tooltip: the lock's explanation is printed in the card body, so a
			# floating box repeating it would only cover the door beside it.
		# The plate itself is drawn by _Paint, so the button's own boxes stay
		# empty apart from the keyboard focus ring, which is drawn there too.
		for state in ["normal", "hover", "pressed", "disabled", "focus"]:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())

		_paint = _Paint.new()
		_paint.set_anchors_preset(Control.PRESET_FULL_RECT)
		_paint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_paint.k = k
		_paint.accent = accent
		_paint.art = art
		_paint.locked = locked
		_paint.chosen = chosen
		add_child(_paint)

		_title = _make_label(title_text.to_upper(), &"black",
			ChoicePortal.PARCHMENT if locked else Color.WHITE)
		_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_title.autowrap_mode = TextServer.AUTOWRAP_OFF
		_title.clip_text = true
		_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.22))
		_title.add_theme_constant_override("shadow_offset_x", 1)
		_title.add_theme_constant_override("shadow_offset_y", 1)
		add_child(_title)

		_desc = _make_label(desc_text, &"semibold", ChoicePortal.NAVY_SOFT)
		_desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_desc.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_desc.max_lines_visible = 3
		_desc.clip_text = true
		_desc.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		add_child(_desc)

		_play = _make_label(_play_text(), &"black",
			ChoicePortal.NAVY if not locked else ChoicePortal.INK_MUTED)
		_play.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_play.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_play.clip_text = true
		_play.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		add_child(_play)

		if best > 0 and not locked:
			_best = PanelContainer.new()
			_best.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var sb := StyleBoxFlat.new()
			sb.bg_color = ChoicePortal.PARCHMENT
			sb.set_corner_radius_all(int(maxf(5.0, 7.0 * k)))
			sb.border_width_left = 2
			sb.border_width_right = 2
			sb.border_width_top = 2
			sb.border_width_bottom = 2
			sb.border_color = ChoicePortal.GOLD_DEEP
			sb.content_margin_left = int(maxf(4.0, 6.0 * k))
			sb.content_margin_right = int(maxf(4.0, 6.0 * k))
			sb.content_margin_top = 0
			sb.content_margin_bottom = 0
			ThemeFactory.apply_shadow(sb, "raised", 0.18)
			_best.add_theme_stylebox_override("panel", sb)
			_best_label = _make_label("%s %d%%" % [Localization.t("best").to_upper(), best],
				&"black", ChoicePortal.GOLD_DEEP)
			_best_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_best_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			_best.add_child(_best_label)
			add_child(_best)

		resized.connect(_lay_out)
		if not locked:
			mouse_entered.connect(_on_hover.bind(true))
			mouse_exited.connect(_on_hover.bind(false))
			button_down.connect(func() -> void: Motion.button_press(self, 0.965))
			button_up.connect(func() -> void: Motion.button_release(self, 0.965))
			focus_entered.connect(_on_focus.bind(true))
			focus_exited.connect(_on_focus.bind(false))
		_lay_out()

	func _make_label(text: String, weight: StringName, col: Color) -> Label:
		var l := UIKit.label(text, maxi(9, int(round(12.0 * k))), col, weight)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return l

	func _play_text() -> String:
		if locked:
			return Localization.t("locked").to_upper()
		return Localization.t("play").to_upper()

	func _on_hover(on: bool) -> void:
		if _paint != null:
			_paint.hovered = on
			_paint.queue_redraw()
		if on:
			Motion.button_hover(self, 1.022)
		else:
			Motion.button_unhover(self)

	func _on_focus(on: bool) -> void:
		if _paint != null:
			_paint.focused = on
			_paint.queue_redraw()

	# ----------------------------------------------------------------- layout

	func _lay_out() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 24.0 or h < 46.0 or _paint == null:
			return
		var pad: float = clampf(w * 0.048, 4.0, 12.0)
		var badge_r: float = clampf(w * 0.155, 13.0, 34.0)
		var ribbon_h: float = clampf(h * 0.078, 18.0, 36.0)
		var pill_h: float = clampf(h * 0.082, 21.0, 38.0)
		var scene_top: float = badge_r * 1.44
		var scene_h: float = maxf(28.0, h * 0.470)
		var scene := Rect2(pad, scene_top, w - pad * 2.0, scene_h)
		var ribbon := Rect2(pad * 0.42, scene.end.y + pad * 0.32,
			w - pad * 0.84, ribbon_h)
		var pill_w: float = minf(w - pad * 2.0, maxf(64.0, w * 0.74))
		var pill := Rect2((w - pill_w) * 0.5, h - pad * 0.85 - pill_h, pill_w, pill_h)
		var badge_c := Vector2(w * 0.5, badge_r * 0.88)

		_paint.rim_radius = clampf(w * 0.085, 9.0, 20.0)
		_paint.badge_c = badge_c
		_paint.badge_r = badge_r
		_paint.scene = scene
		_paint.ribbon = ribbon
		_paint.pill = pill
		_paint.queue_redraw()

		var title_fs: int = int(clampf(ribbon_h * 0.54, 8.0, 19.0))
		var f := ThemeFactory.font(&"black")
		var avail: float = ribbon.size.x - pad * 1.2
		var shown: String = _title.text
		while title_fs > 8 and f.get_string_size(shown,
				HORIZONTAL_ALIGNMENT_LEFT, -1, title_fs).x > avail:
			title_fs -= 1
		_title.add_theme_font_size_override("font_size",
			TextScale.px("body", title_fs))
		_title.position = ribbon.position + Vector2(pad * 0.6, 0.0)
		_title.size = Vector2(ribbon.size.x - pad * 1.2, ribbon.size.y)

		var desc_top: float = ribbon.end.y + pad * 0.55
		var desc_fs: int = TextScale.px("body", maxi(8, int(round(clampf(w * 0.060, 8.0, 12.0)))))
		var desc_line_h: float = ceilf(ThemeFactory.font(&"semibold").get_height(desc_fs)) + 2.0
		# Reserve a consistent description block (up to two lines) so PLAY buttons
		# and lower content anchors stay aligned across cards, while keeping the
		# action plate at its fixed bottom position.
		var reserved_desc_h: float = desc_line_h * 2.0
		var avail_desc_h: float = maxf(0.0, pill.position.y - desc_top - pad * 0.30)
		var desc_h: float = minf(reserved_desc_h, avail_desc_h)
		_desc.position = Vector2(pad * 0.9, desc_top)
		_desc.size = Vector2(w - pad * 1.8, desc_h)
		_desc.visible = desc_h > 10.0 and not desc_text.strip_edges().is_empty()
		_desc.add_theme_font_size_override("font_size", desc_fs)
		_desc.max_lines_visible = 2 if desc_h < desc_line_h * 2.6 else 3

		# The plate's glyph lives on the left, so the word sits beside it. The
		# padlock is wider than the play wedge, and "NAKAKANDADO" is a long word,
		# so a locked plate reserves more of its face for the mark - and the word
		# then shrinks until it fits rather than being cut with an ellipsis.
		var inset: float = pill_h * (0.80 if locked else 0.62)
		var face_w: float = maxf(24.0, pill.size.x - inset - pill_h * 0.24)
		var play_fs: int = maxi(8, int(round(clampf(pill_h * 0.46, 8.0, 17.0))))
		var f_play := ThemeFactory.font(&"black")
		while play_fs > 8 and f_play.get_string_size(_play.text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, TextScale.px("body", play_fs)).x > face_w:
			play_fs -= 1
		_play.add_theme_font_size_override("font_size",
			TextScale.px("body", play_fs))
		_play.position = pill.position + Vector2(inset, 0.0)
		_play.size = Vector2(face_w, pill.size.y)

		if _best != null:
			var tag_w: float = minf(w - pad * 2.0 - badge_r * 0.7,
				maxf(46.0, w * 0.44))
			_best.position = Vector2(w - pad - tag_w, scene_top + pad * 0.55)
			_best.size = Vector2(tag_w, maxf(15.0, h * 0.038))
			_best_label.add_theme_font_size_override("font_size",
				TextScale.px("body", maxi(8, int(round(clampf(w * 0.048, 8.0, 11.0))))))
		pivot_offset = size * 0.5


## Everything the portal is made of except its words.
##
## One canvas node rather than a stack of panels: the medallion, the window and
## the ribbon overlap each other, and drawing them in one place is what keeps
## the stacking order correct at every size without z-index juggling.
class _Paint extends Control:
	var k: float = 1.0
	var accent: Color = Color("156BC8")
	var art: String = "recall"
	var locked: bool = false
	var chosen: bool = false
	var hovered: bool = false
	var focused: bool = false

	var rim_radius: float = 16.0
	var badge_c: Vector2 = Vector2.ZERO
	var badge_r: float = 24.0
	var scene: Rect2 = Rect2()
	var ribbon: Rect2 = Rect2()
	var pill: Rect2 = Rect2()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 24.0 or h < 46.0 or scene.size.y < 8.0:
			return
		var paper: Color = ChoicePortal.LOCKED_CREAM if locked else ChoicePortal.PARCHMENT
		var rim: Color = ChoicePortal.LOCKED_RIM if locked else ChoicePortal.GOLD_DEEP
		var rim_lit: Color = Color("C6CBBE") if locked else ChoicePortal.GOLD_LIGHT
		var radius := int(rim_radius)

		# ---- cast shadow, then the gold rim and the parchment face -----------
		var shadow := StyleBoxFlat.new()
		shadow.bg_color = Color(0.04, 0.14, 0.20, 0.24)
		shadow.set_corner_radius_all(radius)
		shadow.shadow_color = Color(0.03, 0.12, 0.17, 0.30)
		shadow.shadow_size = int(maxf(6.0, (11.0 if not hovered else 16.0) * k))
		shadow.shadow_offset = Vector2(0, (5.0 if not hovered else 8.0) * k)
		draw_style_box(shadow, Rect2(2.0, 3.0, w - 4.0, h - 5.0))

		var body := StyleBoxFlat.new()
		body.bg_color = rim
		body.set_corner_radius_all(radius)
		draw_style_box(body, Rect2(Vector2.ZERO, Vector2(w, h)))

		var ring := StyleBoxFlat.new()
		ring.bg_color = paper
		ring.border_width_left = 3
		ring.border_width_right = 3
		ring.border_width_top = 3
		ring.border_width_bottom = 3
		ring.border_color = Color(rim_lit, 0.9)
		ring.set_corner_radius_all(maxi(6, radius - 3))
		draw_style_box(ring, Rect2(3.0, 3.0, w - 6.0, h - 8.0))

		# ---- the illustrated window ----------------------------------------
		_window()
		_scene_art()
		if locked:
			draw_rect(scene, Color(0.08, 0.14, 0.20, 0.46))
			_round_corners(scene, rim_radius * 0.62, paper)
			_padlock(scene.get_center(), minf(scene.size.x, scene.size.y) * 0.19)
		_round_corners(scene, rim_radius * 0.62, paper)
		RefArt.stroke_round(self, scene, rim_radius * 0.62,
			Color(1, 1, 1, 0.55) if not locked else Color(1, 1, 1, 0.28), 2.0)

		# ---- title ribbon ---------------------------------------------------
		_ribbon()
		# ---- the action plate ----------------------------------------------
		_pill()
		# ---- medallion straddling the top edge -----------------------------
		_medallion()
		# ---- parchment grain, corner leaves, studs -------------------------
		if not locked:
			draw_rect(Rect2(6.0, h - maxf(12.0, h * 0.14), w - 12.0,
				maxf(6.0, h * 0.11)), Color(0.58, 0.42, 0.18, 0.05))
		_corner_leaf(Vector2(11.0, h - 11.0), 1.0, -1.0)
		_corner_leaf(Vector2(w - 11.0, h - 11.0), -1.0, -1.0)
		for p in [Vector2(8.0, h - 9.0), Vector2(w - 8.0, h - 9.0)]:
			draw_circle(p, maxf(1.2, 1.7 * k), Color(rim, 0.85))

		# ---- interaction rings ---------------------------------------------
		if chosen and not locked:
			RefArt.stroke_round(self, Rect2(1.5, 1.5, w - 3.0, h - 4.0),
				rim_radius, ChoicePortal.GOLD_LIGHT, 2.5)
		if hovered and not locked:
			RefArt.stroke_round(self, Rect2(0.5, 0.5, w - 1.0, h - 2.0),
				rim_radius, Color(1, 1, 1, 0.72), 2.0)
		if focused:
			RefArt.stroke_round(self, Rect2(-1.0, -1.0, w + 2.0, h),
				rim_radius, ThemeFactory.COLORS["blue_600"], 2.0)

	func _window() -> void:
		var win := StyleBoxFlat.new()
		win.bg_color = accent.darkened(0.18)
		win.set_corner_radius_all(int(maxf(7.0, rim_radius * 0.62)))
		draw_style_box(win, scene)

	# ------------------------------------------------------- illustrated window

	## The picture in the window. Each activity gets its own little scene, the
	## way the reference gives every door its own illustration rather than one
	## shared glyph on five coloured cards.
	func _scene_art() -> void:
		if scene.size.x < 16.0 or scene.size.y < 16.0:
			return
		match art:
			"recall":
				_scene_recall(scene)
			"integrate":
				_scene_integrate(scene)
			"synthesize":
				_scene_synthesize(scene)
			"execute":
				_scene_execute(scene)
			_:
				_scene_challenge(scene)

	func _pt(r: Rect2, fx: float, fy: float) -> Vector2:
		return r.position + Vector2(r.size.x * fx, r.size.y * fy)

	func _sky_bands(r: Rect2, top: Color, bottom: Color, steps: int = 12) -> void:
		for i in steps:
			var t0 := float(i) / float(steps)
			var y0: float = r.position.y + r.size.y * t0
			var y1: float = r.position.y + r.size.y * float(i + 1) / float(steps) + 0.5
			draw_rect(Rect2(r.position.x, y0, r.size.x, y1 - y0), top.lerp(bottom, t0))

	func _rays(r: Rect2, from: Vector2, count: int, spread: float,
			col: Color) -> void:
		for i in count:
			var a0: float = spread * (0.5 - float(i) / float(maxi(1, count - 1))) + PI * 0.5
			var a1: float = a0 + 0.05
			var far: float = r.size.y * 2.2
			draw_colored_polygon(PackedVector2Array([
				from, from + Vector2.from_angle(a0) * far,
				from + Vector2.from_angle(a1) * far,
			]), col)

	func _puff(c: Vector2, s: float, alpha: float) -> void:
		var body := Color(1, 1, 1, alpha)
		draw_circle(c + Vector2(-s * 0.5, s * 0.16), s * 0.52, body)
		draw_circle(c, s * 0.72, body)
		draw_circle(c + Vector2(s * 0.52, s * 0.14), s * 0.46, body)
		draw_circle(c + Vector2(-s * 0.12, -s * 0.28), s * 0.38, body)

	func _sparkle(c: Vector2, s: float, col: Color) -> void:
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(0, -s), c + Vector2(s * 0.26, -s * 0.26),
			c + Vector2(s, 0), c + Vector2(s * 0.26, s * 0.26),
			c + Vector2(0, s), c + Vector2(-s * 0.26, s * 0.26),
			c + Vector2(-s, 0), c + Vector2(-s * 0.26, -s * 0.26),
		]), col)

	## VOCABULARY - an open book under a magnifier, with the word card above it.
	func _scene_recall(r: Rect2) -> void:
		var w: float = r.size.x
		var h: float = r.size.y
		_sky_bands(r, Color("3FAEF0"), Color("B7E8FB"))
		_rays(r, _pt(r, 0.16, -0.10), 4, 0.9, Color(1, 1, 1, 0.10))
		_puff(_pt(r, 0.16, 0.20), h * 0.09, 0.80)
		_puff(_pt(r, 0.86, 0.13), h * 0.07, 0.66)

		# The word card the learner is revising.
		var tag := Rect2(_pt(r, 0.27, 0.06), Vector2(w * 0.46, h * 0.22))
		RefArt.fill_round(self, tag, h * 0.050, Color("FFF8E6"))
		RefArt.stroke_round(self, tag, h * 0.050, Color("E0B45C"), maxf(1.0, h * 0.016))
		draw_line(tag.position + Vector2(tag.size.x * 0.12, tag.size.y * 0.34),
			tag.position + Vector2(tag.size.x * 0.60, tag.size.y * 0.34),
			Color("25405C"), maxf(1.2, h * 0.034), true)
		draw_line(tag.position + Vector2(tag.size.x * 0.12, tag.size.y * 0.68),
			tag.position + Vector2(tag.size.x * 0.80, tag.size.y * 0.68),
			Color("9FB6CB"), maxf(1.0, h * 0.024), true)

		# The open book: a blue cover under two cream leaves and a spine.
		var bc := _pt(r, 0.50, 0.72)
		var half: float = w * 0.36
		var th: float = h * 0.25
		draw_colored_polygon(PackedVector2Array([
			Vector2(bc.x - half, bc.y + th * 0.22),
			Vector2(bc.x - half * 0.06, bc.y - th * 0.62),
			Vector2(bc.x + half * 0.06, bc.y - th * 0.62),
			Vector2(bc.x + half, bc.y + th * 0.22),
			Vector2(bc.x, bc.y + th * 0.78),
		]), Color("1E5FA8"))
		draw_colored_polygon(PackedVector2Array([
			Vector2(bc.x - half * 0.94, bc.y + th * 0.16),
			Vector2(bc.x - half * 0.10, bc.y - th * 0.50),
			Vector2(bc.x - half * 0.02, bc.y + th * 0.10),
			Vector2(bc.x - half * 0.80, bc.y + th * 0.62),
		]), Color("FFF4D6"))
		draw_colored_polygon(PackedVector2Array([
			Vector2(bc.x + half * 0.94, bc.y + th * 0.16),
			Vector2(bc.x + half * 0.10, bc.y - th * 0.50),
			Vector2(bc.x + half * 0.02, bc.y + th * 0.10),
			Vector2(bc.x + half * 0.80, bc.y + th * 0.62),
		]), Color("F3E3BC"))
		draw_line(Vector2(bc.x, bc.y - th * 0.50),
			Vector2(bc.x, bc.y + th * 0.62),
			Color("2F6DA8"), maxf(1.2, h * 0.022), true)
		for i in 3:
			var t := 0.20 + 0.24 * float(i)
			draw_line(Vector2(bc.x - half * (0.86 - 0.16 * t), bc.y - th * (0.30 - 0.32 * t)),
				Vector2(bc.x - half * (0.16 + 0.02 * t), bc.y - th * (0.34 - 0.34 * t)),
				Color("9CC3DE"), maxf(1.0, h * 0.016), true)
			draw_line(Vector2(bc.x + half * (0.16 + 0.02 * t), bc.y - th * (0.34 - 0.34 * t)),
				Vector2(bc.x + half * (0.86 - 0.16 * t), bc.y - th * (0.30 - 0.32 * t)),
				Color("9CC3DE"), maxf(1.0, h * 0.016), true)

		# Magnifier lifted off the page.
		var mc := _pt(r, 0.71, 0.52)
		var mr: float = h * 0.125
		draw_circle(mc, mr, Color(0.78, 0.92, 1.0, 0.85))
		draw_circle(mc + Vector2(-mr * 0.30, -mr * 0.30), mr * 0.30, Color(1, 1, 1, 0.55))
		draw_arc(mc, mr, 0, TAU, 26, Color("1E5FA8"), maxf(2.0, h * 0.045), true)
		draw_arc(mc, mr * 1.22, 0, TAU, 26, Color(0.10, 0.26, 0.44, 0.20),
			maxf(1.0, h * 0.014), true)
		draw_line(mc + Vector2(mr * 0.68, mr * 0.68), mc + Vector2(mr * 1.55, mr * 1.55),
			Color("8A5A33"), maxf(2.0, h * 0.055), true)
		_sparkle(_pt(r, 0.14, 0.44), h * 0.055, Color(1, 1, 0.86, 0.85))
		_sparkle(_pt(r, 0.88, 0.40), h * 0.038, Color(1, 1, 0.86, 0.65))

	## LECTURE - Newton at the board, F = ma chalked across it.
	func _scene_integrate(r: Rect2) -> void:
		var w: float = r.size.x
		var h: float = r.size.y
		_sky_bands(r, Color("2FA391"), Color("63C3B0"))
		_rays(r, _pt(r, 0.5, -0.2), 4, 1.0, Color(1, 1, 1, 0.07))

		var board := Rect2(_pt(r, 0.09, 0.08), Vector2(w * 0.82, h * 0.52))
		draw_rect(board.grow(maxf(2.0, h * 0.030)), Color("7A4B22"))
		draw_rect(board, Color("1F5B4A"))
		draw_rect(board.grow(-maxf(1.0, h * 0.012)), Color("256B57"))
		RefArt.label_in(self, Rect2(board.position + Vector2(0, h * 0.06),
			Vector2(board.size.x, h * 0.22)), "F = m a", int(maxf(9.0, h * 0.15)),
			Color("FFFDF2"), &"black")
		draw_line(board.position + Vector2(board.size.x * 0.20, h * 0.34),
			board.position + Vector2(board.size.x * 0.80, h * 0.34),
			Color("D8E8DD"), maxf(1.0, h * 0.022), true)
		draw_line(board.position + Vector2(board.size.x * 0.34, h * 0.41),
			board.position + Vector2(board.size.x * 0.66, h * 0.41),
			Color("9FC3B2"), maxf(1.0, h * 0.016), true)
		# Chalk ledge.
		draw_rect(Rect2(board.position.x, board.end.y, board.size.x,
			maxf(2.0, h * 0.030)), Color("A97445"))

		# The teacher: white curls, brown jacket, pointer to the board.
		var head := _pt(r, 0.27, 0.735)
		var hr: float = h * 0.090
		draw_circle(head + Vector2(0, -hr * 0.35), hr * 1.28, Color("F4F3EC"))
		draw_circle(head + Vector2(-hr * 0.95, hr * 0.10), hr * 0.62, Color("F4F3EC"))
		draw_circle(head + Vector2(hr * 0.95, hr * 0.10), hr * 0.62, Color("F4F3EC"))
		draw_circle(head, hr, Color("F3C9A2"))
		draw_circle(head + Vector2(-hr * 0.34, -hr * 0.10), hr * 0.12, Color("2B2B2E"))
		draw_circle(head + Vector2(hr * 0.34, -hr * 0.10), hr * 0.12, Color("2B2B2E"))
		draw_arc(head + Vector2(0, hr * 0.20), hr * 0.42, deg_to_rad(20), deg_to_rad(160),
			12, Color("8A5A3A"), maxf(1.0, hr * 0.14), true)
		var shoulder := head + Vector2(0, hr * 1.15)
		draw_colored_polygon(PackedVector2Array([
			shoulder + Vector2(-hr * 1.10, hr * 0.30), shoulder + Vector2(hr * 1.10, hr * 0.30),
			shoulder + Vector2(hr * 1.35, hr * 2.10), shoulder + Vector2(-hr * 1.35, hr * 2.10),
		]), Color("8A5A33"))
		draw_colored_polygon(PackedVector2Array([
			shoulder + Vector2(-hr * 0.24, hr * 0.30), shoulder + Vector2(hr * 0.24, hr * 0.30),
			shoulder + Vector2(0, hr * 1.30),
		]), Color("F4F3EC"))
		draw_line(shoulder + Vector2(hr * 0.90, hr * 0.55),
			shoulder + Vector2(hr * 1.55, hr * 1.45), Color("8A5A33"),
			maxf(1.5, hr * 0.34), true)
		draw_line(shoulder + Vector2(hr * 1.55, hr * 1.45),
			board.position + Vector2(board.size.x * 0.62, board.size.y * 0.86),
			Color("D8C08A"), maxf(1.0, h * 0.018), true)
		for sx in [-1.0, 1.0]:
			draw_rect(Rect2(shoulder + Vector2(sx * hr * 0.52 - hr * 0.24, hr * 2.02),
				Vector2(hr * 0.48, hr * 0.60)), Color("5C3A21"))

	## SIMULATION - the red car on the road, pushed by a force arrow.
	func _scene_synthesize(r: Rect2) -> void:
		var w: float = r.size.x
		var h: float = r.size.y
		_sky_bands(r, Color("5FC2EE"), Color("D6F0FB"))
		_puff(_pt(r, 0.20, 0.16), h * 0.075, 0.75)
		_puff(_pt(r, 0.78, 0.11), h * 0.058, 0.60)
		draw_colored_polygon(PackedVector2Array([
			_pt(r, 0.0, 0.78), _pt(r, 0.18, 0.56), _pt(r, 0.40, 0.66),
			_pt(r, 0.66, 0.52), _pt(r, 0.86, 0.64), _pt(r, 1.0, 0.55),
			_pt(r, 1.0, 1.0), _pt(r, 0.0, 1.0),
		]), Color("4E9C3C"))
		draw_colored_polygon(PackedVector2Array([
			_pt(r, 0.0, 0.86), _pt(r, 0.30, 0.74), _pt(r, 0.62, 0.84),
			_pt(r, 1.0, 0.72), _pt(r, 1.0, 1.0), _pt(r, 0.0, 1.0),
		]), Color("6FC45A"))

		var road := Rect2(r.position.x, r.position.y + h * 0.760, w, h * 0.240)
		draw_rect(road, Color("4A4E55"))
		draw_rect(Rect2(road.position, Vector2(road.size.x, maxf(1.0, h * 0.020))),
			Color("2B2B2E"))
		var dash: float = maxf(6.0, w * 0.11)
		var x: float = road.position.x + dash * 0.3
		while x < road.end.x:
			draw_line(Vector2(x, road.position.y + road.size.y * 0.55),
				Vector2(x + dash * 0.5, road.position.y + road.size.y * 0.55),
				Color(0.96, 0.96, 0.96, 0.9), maxf(1.2, h * 0.020), true)
			x += dash

		RefArt.car(self, Rect2(_pt(r, 0.18, 0.50), Vector2(w * 0.56, h * 0.30)),
			Color("E0342B"))
		RefArt.arrow(self, _pt(r, 0.26, 0.30), Vector2.RIGHT, w * 0.44,
			maxf(2.0, h * 0.045), Color("C9383F"))
		draw_line(_pt(r, 0.30, 0.45), _pt(r, 0.30, 0.62), Color(0.78, 0.16, 0.20, 0.45),
			maxf(1.0, h * 0.014), true)

	## PROGRESS CHECK - the clip-board of ticks and its gold rosette.
	func _scene_execute(r: Rect2) -> void:
		var w: float = r.size.x
		var h: float = r.size.y
		_sky_bands(r, Color("EE9C3C"), Color("FFE3AF"))
		_rays(r, _pt(r, 0.22, -0.15), 5, 1.1, Color(1, 1, 1, 0.10))

		var sheet := Rect2(_pt(r, 0.13, 0.12), Vector2(w * 0.52, h * 0.74))
		var sheet_sh := StyleBoxFlat.new()
		sheet_sh.bg_color = Color(0.34, 0.20, 0.05, 0.16)
		sheet_sh.set_corner_radius_all(int(maxf(3.0, h * 0.035)))
		draw_style_box(sheet_sh, Rect2(sheet.position + Vector2(0, h * 0.014), sheet.size))
		RefArt.fill_round(self, sheet, h * 0.035, Color("FBFDFF"))
		RefArt.stroke_round(self, sheet, h * 0.035, Color("5D93BE"), maxf(1.2, h * 0.018))
		# Clip at the head of the board.
		RefArt.fill_round(self, Rect2(sheet.position + Vector2(sheet.size.x * 0.32, -h * 0.035),
			Vector2(sheet.size.x * 0.36, h * 0.085)), h * 0.018, Color("9AA7B3"))
		for i in 3:
			var y: float = sheet.position.y + sheet.size.y * (0.24 + 0.23 * float(i))
			var box := Rect2(Vector2(sheet.position.x + sheet.size.x * 0.10, y),
				Vector2(sheet.size.x * 0.16, sheet.size.x * 0.16))
			RefArt.stroke_round(self, box, h * 0.012, Color("2F9E4F"), maxf(1.2, h * 0.016))
			draw_polyline(PackedVector2Array([
				box.position + box.size * Vector2(0.14, 0.52),
				box.position + box.size * Vector2(0.42, 0.82),
				box.position + box.size * Vector2(0.92, 0.14),
			]), Color("2F9E4F"), maxf(1.4, h * 0.020), true)
			draw_line(Vector2(sheet.position.x + sheet.size.x * 0.34, y + sheet.size.x * 0.08),
				Vector2(sheet.end.x - sheet.size.x * 0.10, y + sheet.size.x * 0.08),
				Color("9CC3DE"), maxf(1.0, h * 0.016), true)

		# Rosette.
		var rc := _pt(r, 0.76, 0.66)
		var rr: float = h * 0.21
		draw_colored_polygon(PackedVector2Array([
			rc + Vector2(-rr * 0.62, -rr * 1.45), rc + Vector2(-rr * 0.05, -rr * 1.45),
			rc + Vector2(-rr * 0.10, -rr * 0.20), rc + Vector2(-rr * 0.80, -rr * 0.05),
		]), Color("D2434A"))
		draw_colored_polygon(PackedVector2Array([
			rc + Vector2(rr * 0.06, -rr * 1.45), rc + Vector2(rr * 0.62, -rr * 1.45),
			rc + Vector2(rr * 0.86, -rr * 0.02), rc + Vector2(rr * 0.12, -rr * 0.20),
		]), Color("E06368"))
		draw_circle(rc + Vector2(0, rr * 0.14), rr, Color(0.34, 0.20, 0.05, 0.20))
		draw_circle(rc, rr, Color("C98712"))
		draw_circle(rc, rr * 0.86, Color("E8A33A"))
		draw_circle(rc, rr * 0.70, Color("F6C343"))
		RefArt.star(self, rc, rr * 0.46, Color(1, 1, 1, 0.95))
		_sparkle(_pt(r, 0.10, 0.16), h * 0.045, Color(1, 1, 1, 0.55))

	## CHALLENGE - the gold trophy on a burst of blue.
	func _scene_challenge(r: Rect2) -> void:
		var w: float = r.size.x
		var h: float = r.size.y
		_sky_bands(r, Color("1B5FC4"), Color("4AA2E6"))
		var centre := _pt(r, 0.5, 0.52)
		for i in 12:
			var a0: float = TAU * float(i) / 12.0
			var a1: float = a0 + TAU / 24.0
			draw_colored_polygon(PackedVector2Array([
				centre, centre + Vector2.from_angle(a0) * w,
				centre + Vector2.from_angle(a1) * w,
			]), Color(1, 1, 1, 0.055))

		# Laurel branches either side of the cup.
		for side in [-1.0, 1.0]:
			for i in 5:
				var t := float(i) / 4.0
				var p: Vector2 = centre + Vector2(side * (h * (0.40 + 0.10 * t)),
					h * (0.34 - 0.62 * t))
				var leaf := h * (0.055 + 0.012 * t)
				draw_colored_polygon(PackedVector2Array([
					p, p + Vector2(side * -leaf, -leaf * 0.9),
					p + Vector2(side * -leaf * 1.7, -leaf * 0.1),
					p + Vector2(side * -leaf * 0.7, leaf * 0.7),
				]), Color("FFD870") if i % 2 == 0 else Color("F2B93D"))

		var cup := Rect2(centre + Vector2(-w * 0.22, -h * 0.40),
			Vector2(w * 0.44, h * 0.40))
		draw_colored_polygon(PackedVector2Array([
			cup.position,
			cup.position + Vector2(cup.size.x, 0),
			cup.position + Vector2(cup.size.x * 0.78, cup.size.y * 0.86),
			cup.position + Vector2(cup.size.x * 0.22, cup.size.y * 0.86),
		]), Color("E8A33A"))
		draw_colored_polygon(PackedVector2Array([
			cup.position + Vector2(cup.size.x * 0.14, cup.size.y * 0.06),
			cup.position + Vector2(cup.size.x * 0.86, cup.size.y * 0.06),
			cup.position + Vector2(cup.size.x * 0.70, cup.size.y * 0.44),
			cup.position + Vector2(cup.size.x * 0.30, cup.size.y * 0.44),
		]), Color(1, 1, 1, 0.22))
		for side in [-1.0, 1.0]:
			var hc: Vector2 = cup.position + Vector2(cup.size.x * (0.5 + side * 0.52),
				cup.size.y * 0.24)
			draw_arc(hc, cup.size.x * 0.20, PI * 0.35 if side < 0.0 else -PI * 0.65,
				PI * 1.35 if side < 0.0 else PI * 0.65, 14, Color("E8A33A"),
				maxf(1.6, h * 0.026), true)
		draw_rect(Rect2(centre + Vector2(-w * 0.055, -h * 0.02),
			Vector2(w * 0.11, h * 0.20)), Color("D98030"))
		draw_rect(Rect2(centre + Vector2(-w * 0.16, h * 0.17),
			Vector2(w * 0.32, h * 0.075)), Color("C98712"))
		draw_rect(Rect2(centre + Vector2(-w * 0.19, h * 0.17),
			Vector2(w * 0.38, h * 0.040)), Color("F6C343"))
		RefArt.star(self, centre + Vector2(0, -h * 0.20), h * 0.105, Color(1, 1, 1, 0.96))
		_sparkle(_pt(r, 0.15, 0.20), h * 0.045, Color(1, 1, 1, 0.55))
		_sparkle(_pt(r, 0.86, 0.26), h * 0.032, Color(1, 1, 1, 0.40))

	func _round_corners(r: Rect2, radius: float, col: Color) -> void:
		# Fill the four spandrels of the rounded window in the parchment colour,
		# so the art behind them cannot show a square corner. Each spandrel is
		# the corner point plus the quarter arc that cuts it off, traced from
		# one edge of the window to the other.
		var rad: float = minf(radius, minf(r.size.x, r.size.y) * 0.5)
		if rad <= 0.5:
			return
		var corners := [
			[r.position, Vector2(rad, rad), PI, PI * 1.5],
			[Vector2(r.end.x, r.position.y), Vector2(-rad, rad), PI * 1.5, TAU],
			[r.end, Vector2(-rad, -rad), 0.0, PI * 0.5],
			[Vector2(r.position.x, r.end.y), Vector2(rad, -rad), PI * 0.5, PI],
		]
		for row in corners:
			var corner: Vector2 = row[0]
			var offset: Vector2 = row[1]
			var a0: float = row[2]
			var a1: float = row[3]
			var centre: Vector2 = corner + offset
			var pts := PackedVector2Array()
			pts.append(corner)
			for i in 8:
				var a: float = lerpf(a0, a1, float(i) / 7.0)
				pts.append(centre + Vector2(cos(a), sin(a)) * rad)
			draw_colored_polygon(pts, col)

	func _ribbon() -> void:
		var fill: Color = accent
		var edge: Color = accent.darkened(0.35)
		var ink: Color = Color(1, 1, 1, 1)
		if locked:
			fill = Color("8B9188")
			edge = Color("6B7168")
			ink = Color("F4F2E8")
		var radius := int(minf(ribbon.size.y * 0.42, 12.0))
		var sh := StyleBoxFlat.new()
		sh.bg_color = Color(0.04, 0.14, 0.20, 0.22)
		sh.set_corner_radius_all(radius)
		draw_style_box(sh, Rect2(ribbon.position + Vector2(0, 2.0 * k), ribbon.size))
		var bar := StyleBoxFlat.new()
		bar.bg_color = fill
		bar.set_corner_radius_all(radius)
		bar.border_width_left = 2
		bar.border_width_right = 2
		bar.border_width_top = 2
		bar.border_width_bottom = 2
		bar.border_color = edge if locked else ChoicePortal.GOLD_DEEP
		draw_style_box(bar, ribbon)
		# Top light and a small fold at each end.
		draw_colored_polygon(PackedVector2Array([
			Vector2(ribbon.position.x + 8.0, ribbon.position.y + 3.0),
			Vector2(ribbon.end.x - 8.0, ribbon.position.y + 3.0),
			Vector2(ribbon.end.x - 12.0, ribbon.position.y + ribbon.size.y * 0.44),
			Vector2(ribbon.position.x + 12.0, ribbon.position.y + ribbon.size.y * 0.44),
		]), Color(1, 1, 1, 0.14))
		RefArt.stroke_round(self, ribbon.grow(-1.0), radius,
			Color(ChoicePortal.GOLD_LIGHT, 0.75) if not locked \
				else Color(1, 1, 1, 0.22), 1.0)
		# Gold studs on the ribbon's ends.
		for p in [Vector2(ribbon.position.x + 5.0, ribbon.get_center().y),
				Vector2(ribbon.end.x - 5.0, ribbon.get_center().y)]:
			draw_circle(p, maxf(1.2, 1.8 * k), Color(ChoicePortal.GOLD_LIGHT, 0.85))

	func _pill() -> void:
		var radius := int(pill.size.y * 0.5)
		var base: Color = ChoicePortal.GOLD_DEEP
		var face: Color = ChoicePortal.GOLD
		var ink: Color = ChoicePortal.NAVY
		if locked:
			base = Color("9AA096")
			face = Color("C9CCC3")
			ink = ChoicePortal.INK_MUTED
		var sh := StyleBoxFlat.new()
		sh.bg_color = Color(0.34, 0.20, 0.05, 0.26) if not locked \
			else Color(0.10, 0.14, 0.12, 0.20)
		sh.set_corner_radius_all(radius)
		draw_style_box(sh, Rect2(pill.position + Vector2(0, 2.0 * k), pill.size))
		var body := StyleBoxFlat.new()
		body.bg_color = base
		body.set_corner_radius_all(radius)
		draw_style_box(body, pill)
		var inset: float = maxf(1.5, 2.2 * k)
		var glow := StyleBoxFlat.new()
		glow.bg_color = face
		glow.set_corner_radius_all(maxi(3, radius - int(inset)))
		draw_style_box(glow, pill.grow(-inset))
		# Light along the top edge of the face.
		draw_colored_polygon(PackedVector2Array([
			Vector2(pill.position.x + radius * 0.7, pill.position.y + inset + 1.0),
			Vector2(pill.end.x - radius * 0.7, pill.position.y + inset + 1.0),
			Vector2(pill.end.x - radius * 0.9, pill.position.y + pill.size.y * 0.46),
			Vector2(pill.position.x + radius * 0.9, pill.position.y + pill.size.y * 0.46),
		]), Color(1, 1, 1, 0.30))
		# Leading glyph: a play wedge, or a padlock for a closed door.
		var c := Vector2(pill.position.x + pill.size.y * 0.52, pill.get_center().y)
		var s: float = pill.size.y * 0.21
		if locked:
			_lock_glyph(c, s * 1.25, ink)
		else:
			var tri := PackedVector2Array([
				c + Vector2(-s * 0.55, -s), c + Vector2(-s * 0.55, s),
				c + Vector2(s * 0.95, 0.0),
			])
			draw_colored_polygon(tri, ink)

	func _lock_glyph(c: Vector2, s: float, col: Color) -> void:
		var body := Rect2(c + Vector2(-s * 0.55, -s * 0.05), Vector2(s * 1.10, s * 0.82))
		RefArt.fill_round(self, body, s * 0.18, col)
		draw_arc(c + Vector2(0, -s * 0.05), s * 0.36, PI, TAU, 14, col,
			maxf(1.4, s * 0.20), true)

	func _padlock(c: Vector2, s: float) -> void:
		var col := Color(1, 1, 1, 0.92)
		var body := Rect2(c + Vector2(-s * 0.78, -s * 0.05), Vector2(s * 1.56, s * 1.15))
		RefArt.fill_round(self, body, s * 0.24, col)
		draw_arc(c + Vector2(0, -s * 0.05), s * 0.52, PI, TAU, 18, col,
			maxf(1.6, s * 0.20), true)
		draw_circle(c + Vector2(0, s * 0.42), maxf(1.6, s * 0.16),
			Color(0.16, 0.24, 0.28, 0.85))

	func _medallion() -> void:
		var r: float = badge_r
		var disc: Color = accent
		var ring: Color = ChoicePortal.GOLD
		var ring_deep: Color = ChoicePortal.GOLD_DEEP
		if locked:
			disc = Color("9AA096")
			ring = Color("C4C8BD")
			ring_deep = Color("8B9188")
		draw_circle(badge_c + Vector2(0, 3.0 * k), r + maxf(4.0, 5.0 * k),
			Color(0.04, 0.15, 0.20, 0.22))
		draw_circle(badge_c, r + maxf(3.5, 4.5 * k), ring_deep)
		draw_circle(badge_c, r + maxf(2.0, 3.0 * k), ring)
		draw_circle(badge_c, r + maxf(0.5, 1.0 * k), Color("FFF6DE"))
		draw_circle(badge_c, r, disc)
		draw_arc(badge_c, r * 0.94, deg_to_rad(20), deg_to_rad(160), 18,
			Color(0, 0, 0, 0.14), maxf(1.4, r * 0.10), true)
		draw_arc(badge_c, r * 0.80, deg_to_rad(200), deg_to_rad(290), 14,
			Color(1, 1, 1, 0.30), maxf(1.4, r * 0.09), true)
		_glyph(badge_c, r * 0.56, Color(1, 1, 1, 0.96) if not locked \
			else Color(1, 1, 1, 0.80))

	## The activity glyph inside the medallion: book, mortarboard, flask,
	## checklist, trophy. Drawn, not an icon font, so it scales with the tile.
	func _glyph(c: Vector2, s: float, col: Color) -> void:
		match art:
			"recall":
				var half := s * 0.92
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(-half, -s * 0.42), c + Vector2(0, -s * 0.66),
					c + Vector2(0, s * 0.62), c + Vector2(-half, s * 0.40),
				]), col)
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(half, -s * 0.42), c + Vector2(0, -s * 0.66),
					c + Vector2(0, s * 0.62), c + Vector2(half, s * 0.40),
				]), Color(col, 0.78))
				draw_line(c + Vector2(0, -s * 0.58), c + Vector2(0, s * 0.60),
					Color(0, 0, 0, 0.22), maxf(1.0, s * 0.10), true)
			"integrate":
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(-s, -s * 0.10), c + Vector2(0, -s * 0.56),
					c + Vector2(s, -s * 0.10), c + Vector2(0, s * 0.34),
				]), col)
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(-s * 0.62, s * 0.10), c + Vector2(0, s * 0.42),
					c + Vector2(s * 0.62, s * 0.10), c + Vector2(s * 0.62, s * 0.44),
					c + Vector2(0, s * 0.76), c + Vector2(-s * 0.62, s * 0.44),
				]), Color(col, 0.74))
				draw_line(c + Vector2(s * 0.92, -s * 0.10),
					c + Vector2(s * 0.92, s * 0.52), col, maxf(1.2, s * 0.12), true)
				draw_circle(c + Vector2(s * 0.92, s * 0.60), s * 0.16, col)
			"synthesize":
				draw_circle(c + Vector2(0, s * 0.24), s * 0.62, col)
				draw_rect(Rect2(c + Vector2(-s * 0.26, -s * 0.82),
					Vector2(s * 0.52, s * 0.50)), col)
				draw_rect(Rect2(c + Vector2(-s * 0.36, -s * 0.88),
					Vector2(s * 0.72, s * 0.16)), col)
				draw_circle(c + Vector2(-s * 0.18, s * 0.34), s * 0.12,
					Color(1, 1, 1, 0.7))
			"execute":
				var sheet := Rect2(c + Vector2(-s * 0.60, -s * 0.78),
					Vector2(s * 1.20, s * 1.58))
				RefArt.fill_round(self, sheet, s * 0.14, col)
				draw_rect(Rect2(c + Vector2(-s * 0.26, -s * 0.92),
					Vector2(s * 0.52, s * 0.24)), Color(col, 0.85))
				for i in 3:
					var y: float = sheet.position.y + sheet.size.y * (0.30 + 0.22 * float(i))
					var tick := Color(0.10, 0.42, 0.28, 0.92)
					draw_line(Vector2(sheet.position.x + s * 0.18, y),
						Vector2(sheet.position.x + s * 0.34, y + s * 0.14),
						tick, maxf(1.2, s * 0.12), true)
					draw_line(Vector2(sheet.position.x + s * 0.34, y + s * 0.14),
						Vector2(sheet.position.x + s * 0.62, y - s * 0.10),
						tick, maxf(1.2, s * 0.12), true)
					draw_line(Vector2(sheet.end.x - s * 0.34, y),
						Vector2(sheet.end.x - s * 0.12, y),
						Color(0.10, 0.28, 0.42, 0.22), maxf(1.0, s * 0.10), true)
			_:
				# Trophy: cup, handles, stem, foot, star.
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(-s * 0.62, -s * 0.62), c + Vector2(s * 0.62, -s * 0.62),
					c + Vector2(s * 0.40, s * 0.22), c + Vector2(-s * 0.40, s * 0.22),
				]), col)
				draw_arc(c + Vector2(-s * 0.62, -s * 0.24), s * 0.30,
					-PI * 0.5, PI * 0.5, 10, col, maxf(1.4, s * 0.12), true)
				draw_arc(c + Vector2(s * 0.62, -s * 0.24), s * 0.30,
					PI * 0.5, PI * 1.5, 10, col, maxf(1.4, s * 0.12), true)
				draw_rect(Rect2(c + Vector2(-s * 0.16, s * 0.20),
					Vector2(s * 0.32, s * 0.36)), col)
				RefArt.fill_round(self, Rect2(c + Vector2(-s * 0.50, s * 0.52),
					Vector2(s * 1.00, s * 0.26)), s * 0.10, col)
				RefArt.star(self, c + Vector2(0, -s * 0.14), s * 0.26,
					Color(1, 0.96, 0.80, 0.92))

	func _corner_leaf(c: Vector2, sx: float, sy: float) -> void:
		var s := maxf(4.0, 6.0 * k)
		var col := Color("5E9E55") if not locked else Color("8B9489")
		for i in 2:
			var tip := c + Vector2(sx * s * (1.9 - 0.5 * float(i)), sy * s * 1.4)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(sx * s * 0.30, sy * s * 0.10),
				c + Vector2(sx * s * 0.95, sy * s * (0.35 + 0.25 * float(i))),
				tip,
				c + Vector2(sx * s * 0.62, sy * s * (0.75 + 0.12 * float(i))),
			]), Color(col, 0.90))
		draw_circle(c, maxf(1.0, s * 0.22), Color(ChoicePortal.GOLD, 0.9))
