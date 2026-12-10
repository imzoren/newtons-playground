class_name WorldScene
extends RefCounted

## The shared light-first game world.
##
## Wave 3 proved the direction on Session Selection: a bright sky wash, a sun,
## orbit arcs, rolling ground with a faint instrument skyline, and a measured
## ruler bench along the bottom edge. This class is that scene, extracted so
## every screen sits in the SAME world instead of each one painting its own
## background or, worse, a navy application chrome.
##
## It provides three things and nothing else:
##
##   field()     the painted world behind a screen's content
##   masthead()  the shared light navigation strip (back / title / extras / gear)
##   station()   an illustrated destination: a paper plate with a physics motif,
##               used by Select Laws and Choices
##
## Screens still compose their own content. The shared layer only supplies the
## material: sky, paper, ink, accent and the navigation language, so a lesson is
## not forced into the same shape as a level map.

## Ratio of screen height taken by the ruler bench.
const BENCH_RATIO := 0.062

## Adds the world behind `node`'s content. Call before building anything else so
## it sits at the back; every layer ignores the mouse.
##
## `detail` false draws only the sky wash and horizon band - the quieter field
## used behind reading screens, where instruments behind text would be noise.
## `rich` adds the full bright-adventure dressing (sun rays, clouds, a star
## constellation and a Newton's cradle on the skyline). Menus only; it is
## deliberately opt-in so quieter screens are untouched.
##
## A `PhysicsDecor` layer is added last, so it sits behind anything the screen
## builds later. It is quiet on a reading page (a ruler and one formula ghost)
## and full on a menu (a velocity graph, an atom, formula plates and motion
## chevrons), and it is authored in ONE place so every screen shares the same
## physics environment.
static func field(node: Control, k: float, detail: bool = true,
		rich: bool = false) -> void:
	var g := RefArt.GradientBody.new()
	g.top_color = ThemeFactory.COLORS["world_sky_top"]
	g.bottom_color = ThemeFactory.COLORS["world_sky_bottom"]
	g.set_anchors_preset(Control.PRESET_FULL_RECT)
	node.add_child(g)

	var art := _Field.new()
	art.k = k
	art.detail = detail
	art.rich = rich
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	node.add_child(art)

	var decor := PhysicsDecor.new()
	decor.name = "PhysicsDecor"
	decor.k = k
	decor.quiet = not detail
	decor.set_anchors_preset(Control.PRESET_FULL_RECT)
	node.add_child(decor)

## The shared navigation strip for a light screen.
##
## Mirrors the Session Selection masthead because that is the screen the client
## approved: back control, optional chapter badge, eyebrow + screen title, any
## extra controls, then the one gear. The title block expands, so a long law or
## screen name can never be squeezed to nothing by centred spacers.
##
## opts:
##   badge        short text for the square badge (e.g. "1ST")
##   extras       Control added before the gear (a row of icon buttons)
##   back_action  Callable overriding back (Discussion paginates internally)
##   back         false omits the Back control AND its container entirely
##                (Select Laws is the start of the learning flow and must not
##                walk back into the daily concept)
##   plaque       true mounts the same strip on the illustrated adventure
##                plaque (Select Laws' world-map header) instead of a plain
##                flat row. Controls, title and gear are identical.
static func masthead(title: String, eyebrow: String, k: float,
		opts: Dictionary = {}) -> Control:
	var plaque: bool = bool(opts.get("plaque", false))
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 0)

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	col.add_child(row)

	if plaque:
		var atom := _AtomBadge.new()
		var side: float = maxf(34.0, 44.0 * k)
		atom.custom_minimum_size = Vector2(side, side)
		atom.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		atom.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(atom)

	if bool(opts.get("back", true)):
		var back := GameButtons.back(k, "light")
		back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var back_action: Callable = opts.get("back_action", Callable())
		if back_action.is_valid():
			back.pressed.connect(back_action)
		else:
			back.pressed.connect(func() -> void:
				AudioManager.sfx("back")
				Router.go_back("slide"))
		row.add_child(back)

	var badge_text := str(opts.get("badge", ""))
	if badge_text != "":
		row.add_child(chapter_badge(badge_text, k))

	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text.add_theme_constant_override("separation", 0)
	row.add_child(text)

	var eyebrow_col: Color = Color("277F7D") if plaque \
		else ThemeFactory.COLORS["blue_700"]
	if eyebrow != "":
		var eb := UIKit.label(eyebrow.to_upper(), maxi(11, ThemeFactory.fs("tiny", k)),
			eyebrow_col, &"extrabold")
		eb.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		eb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.add_child(eb)

	var headline_size: int = ThemeFactory.fs("screen_title", k)
	if plaque:
		headline_size = maxi(21, int(float(headline_size) * 1.12))
	var headline := UIKit.label(title.to_upper(), headline_size,
		Color("153D50") if plaque else ThemeFactory.COLORS["text_dark"], &"black")
	headline.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	headline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	headline.clip_text = true
	headline.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.add_child(headline)

	var extras: Control = opts.get("extras", null)
	if extras != null and is_instance_valid(extras):
		extras.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(extras)

	var gear := GameButtons.settings(k, "light")
	gear.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gear.set_meta("goto", "settings")
	gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide"))
	row.add_child(gear)

	if plaque:
		return _plaque_wrap(col, k)
	return col

## The adventure-plaque frame around the shared masthead content.
##
## A deep-teal outer frame, a warm-cream board with a gold rule and four corner
## studs: the same object language as the destination signs, so the header and
## the map read as one illustration. The content is untouched, only mounted.
static func _plaque_wrap(content: Control, k: float) -> Control:
	var outer := PanelContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var osb := StyleBoxFlat.new()
	osb.bg_color = Color("153D50")
	osb.set_corner_radius_all(ThemeFactory.radius("xl"))
	osb.content_margin_left = 3
	osb.content_margin_right = 3
	osb.content_margin_top = 3
	osb.content_margin_bottom = 3
	ThemeFactory.apply_shadow(osb, "floating", 0.18)
	outer.add_theme_stylebox_override("panel", osb)

	var inner := PanelContainer.new()
	var isb := StyleBoxFlat.new()
	isb.bg_color = Color("FFF0D2")
	isb.set_corner_radius_all(ThemeFactory.radius("lg"))
	isb.border_width_left = 2
	isb.border_width_right = 2
	isb.border_width_top = 2
	isb.border_width_bottom = 2
	isb.border_color = Color("FFC857")
	inner.add_theme_stylebox_override("panel", isb)
	outer.add_child(inner)

	var art := _HeaderPlateArt.new()
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(art)

	var margin := MarginContainer.new()
	var pad: int = int(maxf(8.0, 13.0 * k))
	margin.add_theme_constant_override("margin_left", pad + 4)
	margin.add_theme_constant_override("margin_right", pad)
	margin.add_theme_constant_override("margin_top", int(maxf(4.0, 7.0 * k)))
	margin.add_theme_constant_override("margin_bottom", int(maxf(4.0, 7.0 * k)))
	inner.add_child(margin)
	margin.add_child(content)
	outer.custom_minimum_size = Vector2(0.0, maxf(56.0, 74.0 * k))
	return outer

## The little gold-atom emblem at the head of the plaque.
class _AtomBadge extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 8.0:
			return
		var c: Vector2 = size * 0.5
		var r: float = d * 0.40
		draw_circle(c, d * 0.48, Color("277F7D"))
		draw_arc(c, d * 0.46, 0.0, TAU, 32, Color("FFC857", 0.9), 1.4, true)
		for a in [0.0, 1.05, 2.1]:
			draw_set_transform(c, a, Vector2.ONE)
			draw_arc(Vector2.ZERO, r, 0.0, TAU, 26, Color("FFF0D2", 0.92),
				maxf(1.0, d * 0.035), true)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		draw_circle(c, maxf(1.8, d * 0.075), Color("E9695A"))

## Gold inner rule and corner studs on the cream board.
class _HeaderPlateArt extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 20.0 or h < 16.0:
			return
		var r: float = ThemeFactory.radius("lg") - 4.0
		RefArt.stroke_round(self, Rect2(4.0, 4.0, w - 8.0, h - 8.0), r,
			Color("FFC857", 0.45), 1.0)
		for p in [Vector2(9.0, 9.0), Vector2(w - 9.0, 9.0),
				Vector2(9.0, h - 9.0), Vector2(w - 9.0, h - 9.0)]:
			draw_circle(p, 2.2, Color("C88A1E", 0.9))
			draw_circle(p + Vector2(-0.6, -0.6), 0.8, Color(1, 1, 1, 0.55))

## The law ordinal as a small blue flag, matching Session Selection.
static func chapter_badge(number: String, k: float) -> Control:
	var side: float = maxf(30.0, 38.0 * k)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(side, side)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["blue_600"]
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	p.add_theme_stylebox_override("panel", sb)

	var l := UIKit.label(number.to_upper(), maxi(11, ThemeFactory.fs("label", k)),
		ThemeFactory.COLORS["white"], &"black")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.add_child(l)
	return p

## An illustrated destination plate.
##
## `motif` is a PhysicsMotif kind. The plate is paper with a state/accent rule
## on its leading edge, the motif on a white disc that overlaps that edge, and
## the title over a supporting line. It is a button, so it keeps the app's
## hover lift, focus ring and press compression without being a dashboard card:
## the disc, the rule and the arrow make it read as a signpost in the world.
static func station(k: float, motif: String, title: String, subtitle: String,
		accent: Color, size: Vector2, vertical: bool = false,
		dim: bool = false) -> Button:
	var b := Button.new()
	b.custom_minimum_size = size
	b.clip_text = false
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.focus_mode = Control.FOCUS_ALL

	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(ThemeFactory.radius("xl"))
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = Color(ThemeFactory.COLORS["paper_border"], 0.95)
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	b.add_theme_stylebox_override("normal", sb)

	var hv := sb.duplicate() as StyleBoxFlat
	hv.border_color = Color(accent, 0.55)
	ThemeFactory.apply_shadow(hv, "hover", 0.16)
	b.add_theme_stylebox_override("hover", hv)

	var fc := hv.duplicate() as StyleBoxFlat
	fc.border_color = ThemeFactory.COLORS["blue_600"]
	fc.border_width_left = 2
	fc.border_width_right = 2
	fc.border_width_top = 2
	fc.border_width_bottom = 2
	b.add_theme_stylebox_override("focus", fc)

	var pr := sb.duplicate() as StyleBoxFlat
	pr.bg_color = ThemeFactory.COLORS["blue_50"]
	b.add_theme_stylebox_override("pressed", pr)

	var plate := _StationArt.new()
	plate.accent = accent
	plate.vertical = vertical
	plate.k = k
	plate.set_anchors_preset(Control.PRESET_FULL_RECT)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(plate)

	var d_art: float = maxf(46.0, (size.y if not vertical else size.x) * 0.30)
	d_art = minf(d_art, minf(size.x, size.y) * 0.52)

	var badge := PhysicsMotif.new()
	badge.kind = motif
	badge.state = "open"
	badge.dim = dim
	badge.k = k
	badge.size = Vector2(d_art, d_art)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(badge)

	var fs_title: int = ThemeFactory.fs("bar", k)
	var fs_sub: int = maxi(12, ThemeFactory.fs("small", k))
	var title_l := UIKit.label(title, fs_title,
		ThemeFactory.COLORS["text_dark"] if not dim
			else ThemeFactory.COLORS["text_muted"], &"black")
	title_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(title_l)

	var sub_l := UIKit.label(subtitle, fs_sub,
		ThemeFactory.COLORS["text_muted"], &"regular")
	sub_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(sub_l)

	if vertical:
		badge.position = Vector2((size.x - d_art) * 0.5, 14.0 * k)
		var top: float = badge.position.y + d_art + 10.0 * k
		title_l.position = Vector2(8.0, top)
		title_l.size = Vector2(size.x - 16.0, 0.0)
		title_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub_l.position = Vector2(10.0, top + _fit_h(title_l, fs_title, 2) + 2.0)
		sub_l.size = Vector2(size.x - 20.0, 0.0)
		sub_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	else:
		var pad: float = maxf(10.0, 14.0 * k)
		badge.position = Vector2(pad + d_art * 0.10, (size.y - d_art) * 0.5)
		var tx: float = badge.position.x + d_art + pad * 0.9
		var tw: float = size.x - tx - 16.0
		title_l.position = Vector2(tx, size.y * 0.5 - _fit_h(title_l, fs_title, 2) - 2.0)
		title_l.size = Vector2(tw, 0.0)
		sub_l.position = Vector2(tx, title_l.position.y + _fit_h(title_l, fs_title, 2) + 2.0)
		sub_l.size = Vector2(tw, 0.0)

	return b

## Wrapped height of a label at a given role size, so a station can stack its
## title and supporting line without a fixed reserve.
static func _fit_h(l: Label, fs: int, max_lines: int) -> float:
	var f := ThemeFactory.font(&"black")
	var w: float = l.size.x if l.size.x > 8.0 else 300.0
	var sz: Vector2 = f.get_multiline_string_size(l.text,
		HORIZONTAL_ALIGNMENT_LEFT, w, fs, max_lines,
		TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE)
	return maxf(f.get_height(fs), sz.y)

## A small status chip (XP, progress, badges) in the shared material.
static func chip(text: String, k: float, bg: Color = Color(-1, -1, -1, -1),
		fg: Color = Color(-1, -1, -1, -1)) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	var base: Color = bg if bg.r >= 0.0 else ThemeFactory.COLORS["blue_50"]
	sb.bg_color = base
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = Color(ThemeFactory.COLORS["blue_300"], 0.55)
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := UIKit.label(text, maxi(11, ThemeFactory.fs("small", k)),
		fg if fg.r >= 0.0 else ThemeFactory.COLORS["blue_700"], &"bold")
	p.add_child(l)
	return p

# --------------------------------------------------------------- the field

## Sky, sun, orbit arcs, rolling ground, a distant instrument skyline and the
## measured bench. Everything sits far enough back to read as depth.
class _Field extends Control:
	var k: float = 1.0
	var detail: bool = true
	var rich: bool = false

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 4.0 or h < 4.0:
			return
		var wide: bool = w >= 760.0
		_sky(w, h, wide)
		if rich:
			_clouds(w, h)
		_hills(w, h)
		if detail:
			_lab(w, h, wide)
		_bench(w, h)

	func _sky(w: float, h: float, wide: bool) -> void:
		var sun_c := Vector2(w * 0.885, h * 0.105)
		var warm := ThemeFactory.COLORS["amber_100"]
		for i in 3:
			draw_circle(sun_c, (15.0 + 14.0 * float(i)) * k,
				Color(warm, 0.30 - 0.08 * float(i)))
		draw_circle(sun_c, maxf(7.0, 9.0 * k),
			Color(ThemeFactory.COLORS["amber_500"], 0.30))
		if rich:
			_sun_rays(sun_c)

		var orbit := Color(ThemeFactory.COLORS["world_orbit"], 0.50)
		var orbit_soft := Color(ThemeFactory.COLORS["world_orbit_soft"], 0.80)
		draw_arc(sun_c, h * 0.32, deg_to_rad(120.0), deg_to_rad(250.0), 64,
			orbit, maxf(1.2, 1.8 * k), true)
		draw_arc(sun_c, h * 0.50, deg_to_rad(128.0), deg_to_rad(238.0), 64,
			orbit_soft, maxf(1.0, 1.5 * k), true)

		if wide and detail:
			var a := Vector2(w * 0.50, h * 0.06)
			var b := Vector2(w * 0.68, h * 0.17)
			var ctrl := Vector2(w * 0.58, -h * 0.02)
			var trail := ThemeFactory.COLORS["blue_400"]
			for s in 18:
				var t := float(s) / 17.0
				var p: Vector2 = a.lerp(ctrl, t).lerp(ctrl.lerp(b, t), t)
				var r: float = maxf(1.1, 2.2 * k) * (0.40 + t * 0.60)
				draw_circle(p, r, Color(trail, 0.07 + 0.26 * t))
		if rich:
			_constellation(w, h)

	## Short warm rays around the sun - a poster-game sun, not a glare.
	func _sun_rays(sun_c: Vector2) -> void:
		var ray := Color(ThemeFactory.COLORS["amber_500"], 0.42)
		for i in 10:
			var a: float = TAU * float(i) / 10.0 + 0.31
			var inner := sun_c + Vector2(cos(a), sin(a)) * (17.0 * k)
			var outer := sun_c + Vector2(cos(a), sin(a)) * (30.0 * k)
			draw_line(inner, outer, ray, maxf(1.4, 2.2 * k), true)

	## Three soft clouds drifting high in the frame. Low, wide ellipses -
	## depth, not weather.
	func _clouds(w: float, h: float) -> void:
		var col := Color(1.0, 1.0, 1.0, 0.82)
		var shade := Color(ThemeFactory.COLORS["blue_100"], 0.35)
		_cloud(Vector2(w * 0.155, h * 0.125), 26.0 * k, col, shade)
		_cloud(Vector2(w * 0.455, h * 0.062), 19.0 * k, col, shade)
		_cloud(Vector2(w * 0.705, h * 0.185), 22.0 * k, col, shade)

	func _cloud(c: Vector2, s: float, col: Color, shade: Color) -> void:
		var lobes := [
			Vector2(-1.15, 0.16), Vector2(-0.62, -0.18), Vector2(0.0, -0.34),
			Vector2(0.62, -0.18), Vector2(1.15, 0.16),
		]
		var radii := [0.52, 0.62, 0.72, 0.62, 0.52]
		for i in lobes.size():
			var p := c + Vector2(lobes[i].x * s, lobes[i].y * s * 0.62)
			RefArt.fill_ellipse(self, p, s * radii[i], s * radii[i] * 0.62, col)
		RefArt.fill_ellipse(self, c + Vector2(0.0, s * 0.34),
			s * 1.28, s * 0.16, shade)

	## A faint five-star constellation high on the left, between the pendulum
	## and the left rope. Hairline links only - it must not compete with the
	## instruments on the horizon, and it must not touch the board.
	func _constellation(w: float, h: float) -> void:
		var origin := Vector2(w * 0.075, h * 0.040)
		var span := Vector2(w * 0.140, h * 0.058)
		var stars := [
			Vector2(0.00, 0.52), Vector2(0.22, 0.28), Vector2(0.44, 0.46),
			Vector2(0.66, 0.10), Vector2(0.92, 0.26),
		]
		var line := Color(ThemeFactory.COLORS["blue_300"], 0.42)
		var dot := Color(1.0, 1.0, 1.0, 0.92)
		var pts := PackedVector2Array()
		for s in stars:
			pts.append(Vector2(origin.x + s.x * span.x, origin.y + s.y * span.y))
		draw_polyline(pts, line, maxf(0.7, 1.1 * k), true)
		for s in stars:
			var p := Vector2(origin.x + s.x * span.x, origin.y + s.y * span.y)
			draw_circle(p, maxf(1.1, 1.8 * k), dot)
			draw_circle(p, maxf(2.4, 3.6 * k), Color(dot, 0.22))
		for i in 4:
			var q := Vector2(origin.x + [0.08, 0.36, 0.56, 0.80][i] * span.x,
				origin.y + [0.86, 0.72, 0.70, 0.66][i] * span.y)
			draw_circle(q, maxf(0.7, 1.0 * k), Color(dot, 0.55))

	func _hills(w: float, h: float) -> void:
		var hz: float = h * 0.84
		var back := ThemeFactory.COLORS["world_orbit_soft"]
		var front := ThemeFactory.COLORS["world_bench"]

		var far := PackedVector2Array()
		far.append(Vector2(0.0, h))
		far.append(Vector2(0.0, hz - h * 0.012))
		var steps: int = 10
		for i in steps + 1:
			var t := float(i) / float(steps)
			far.append(Vector2(w * t, hz - h * 0.050
				- sin(t * PI * 1.35) * h * 0.040
				- sin(t * PI * 3.4 + 0.7) * h * 0.012))
		far.append(Vector2(w, h))
		draw_colored_polygon(far, Color(back, 0.50))

		var near := PackedVector2Array()
		near.append(Vector2(0.0, h))
		near.append(Vector2(0.0, hz + h * 0.018))
		for i in steps + 1:
			var t := float(i) / float(steps)
			near.append(Vector2(w * t, hz + h * 0.018
				- sin(t * PI * 1.7 + 1.1) * h * 0.020))
		near.append(Vector2(w, h))
		draw_colored_polygon(near, front)
		draw_polyline(near.slice(1, near.size() - 1),
			ThemeFactory.COLORS["world_bench_edge"], maxf(1.0, 1.6 * k), true)

	func _lab(_w: float, h: float, wide: bool) -> void:
		var hz: float = h * 0.852
		var line := Color(ThemeFactory.COLORS["blue_400"], 0.34)
		var fill := Color(ThemeFactory.COLORS["white"], 0.50)
		var wd: float = maxf(1.2, 1.7 * k)
		var s: float = maxf(18.0, h * 0.046)
		if wide:
			_pendulum(Vector2(size.x * 0.055, hz), s * 1.4, line, fill, wd)
			_ramp(Vector2(size.x * 0.315, hz), s, line, fill, wd)
			_pulley(Vector2(size.x * 0.520, hz), s * 1.05, line, fill, wd)
			_spring(Vector2(size.x * 0.715, hz), s, line, fill, wd)
			_weights(Vector2(size.x * 0.925, hz), s, line, fill, wd)
			if rich:
				_cradle(Vector2(size.x * 0.412, hz), s * 0.72, line, fill, wd)
		else:
			_pulley(Vector2(size.x * 0.82, hz), s, line, fill, wd)
			_spring(Vector2(size.x * 0.16, hz), s * 0.8, line, fill, wd)

	func _pendulum(b: Vector2, s: float, line: Color, fill: Color, wd: float) -> void:
		var top := b - Vector2(0.0, s * 1.9)
		draw_line(b, top, line, wd, true)
		draw_line(top - Vector2(s * 0.55, 0.0), top + Vector2(s * 0.55, 0.0),
			line, wd, true)
		var pivot := top + Vector2(s * 0.12, s * 0.05)
		var bob := pivot + Vector2(s * 0.55, s * 0.95)
		draw_line(pivot, bob, Color(line, 0.30), wd, true)
		draw_circle(bob, s * 0.24, fill)
		draw_arc(bob, s * 0.24, 0.0, TAU, 24, line, wd, true)

	func _cradle(b: Vector2, s: float, line: Color, fill: Color, wd: float) -> void:
		# Frame bar held by two posts, five strings, five balls - the classic
		# steel toy, drawn as faint horizon line art like the rest.
		var top := b - Vector2(0.0, s * 1.5)
		draw_line(b - Vector2(s * 0.62, 0.0), b + Vector2(s * 0.62, 0.0),
			line, wd, true)
		draw_line(top - Vector2(s * 0.62, 0.0), top + Vector2(s * 0.62, 0.0),
			line, wd, true)
		draw_line(top - Vector2(s * 0.62, 0.0), b - Vector2(s * 0.62, 0.0),
			line, wd, true)
		draw_line(top + Vector2(s * 0.62, 0.0), b + Vector2(s * 0.62, 0.0),
			line, wd, true)
		var n: int = 5
		for i in n:
			var x: float = top.x - s * 0.48 + s * 0.24 * float(i)
			# The outer two balls are drawn displaced, mid-swing, so the toy
			# reads as in use rather than at rest.
			var swing: float = 0.0
			if i == 0:
				swing = -0.30
			elif i == n - 1:
				swing = 0.30
			var string_top := Vector2(x, top.y)
			var ball := string_top + Vector2(sin(swing), cos(swing)) * (s * 0.92)
			draw_line(string_top, ball, Color(line, 0.55), wd * 0.85, true)
			draw_circle(ball, s * 0.115, fill)
			draw_arc(ball, s * 0.115, 0.0, TAU, 14, line, wd * 0.85, true)

	func _ramp(b: Vector2, s: float, line: Color, fill: Color, wd: float) -> void:
		var a := b + Vector2(-s * 0.9, 0.0)
		var c := b + Vector2(s * 0.9, 0.0)
		var apex := b + Vector2(s * 0.5, -s * 0.8)
		draw_colored_polygon(PackedVector2Array([a, c, apex]), fill)
		draw_polyline(PackedVector2Array([a, apex, c]), line, wd, true)
		var ball := a.lerp(apex, 0.62) + Vector2(0.0, -s * 0.10)
		draw_circle(ball, s * 0.15, Color(line, 0.70))

	func _pulley(b: Vector2, s: float, line: Color, fill: Color, wd: float) -> void:
		var post_top := b - Vector2(0.0, s * 1.8)
		draw_line(b, post_top, line, wd, true)
		draw_line(post_top, post_top + Vector2(s * 0.72, 0.0), line, wd, true)
		var wheel := post_top + Vector2(s * 0.72, s * 0.18)
		draw_circle(wheel, s * 0.22, fill)
		draw_arc(wheel, s * 0.22, 0.0, TAU, 24, line, wd, true)
		draw_line(wheel + Vector2(-s * 0.22, 0.0), b + Vector2(-s * 0.22, 0.0),
			Color(line, 0.42), wd, true)
		draw_line(wheel + Vector2(s * 0.22, 0.0),
			b + Vector2(s * 0.40, -s * 0.55), Color(line, 0.42), wd, true)
		draw_rect(Rect2(b + Vector2(s * 0.26, -s * 0.55), Vector2(s * 0.28, s * 0.55)),
			Color(line, 0.50), false, wd)

	func _spring(b: Vector2, s: float, line: Color, fill: Color, wd: float) -> void:
		draw_line(b + Vector2(-s * 0.9, 0.0), b + Vector2(-s * 0.9, -s * 0.35),
			line, wd, true)
		var x: float = -s * 0.9
		var y: float = -s * 1.05
		var pts := PackedVector2Array()
		pts.append(Vector2(b.x + x, b.y + y))
		for i in 5:
			x += s * 0.12
			pts.append(Vector2(b.x + x, b.y + y + (s * 0.20 if i % 2 == 0 else 0.0)))
		draw_polyline(pts, line, wd, true)
		draw_rect(Rect2(b + Vector2(s * 0.10, -s * 0.72), Vector2(s * 0.36, s * 0.72)),
			fill, true)
		draw_rect(Rect2(b + Vector2(s * 0.10, -s * 0.72), Vector2(s * 0.36, s * 0.72)),
			line, false, wd)

	func _weights(b: Vector2, s: float, line: Color, fill: Color, wd: float) -> void:
		draw_line(b + Vector2(-s * 0.8, 0.0), b + Vector2(s * 0.8, 0.0), line, wd, true)
		for i in 3:
			var hs: float = s * (0.42 - 0.09 * float(i))
			var r := Rect2(b + Vector2(-s * 0.75 + s * 0.42 * float(i), -hs),
				Vector2(s * 0.30, hs))
			draw_rect(r, fill, true)
			draw_rect(r, line, false, wd)

	func _bench(w: float, h: float) -> void:
		var bench_h: float = clampf(h * BENCH_RATIO, 18.0, 44.0)
		var y: float = h - bench_h
		draw_rect(Rect2(0.0, y - 8.0 * k, w, 8.0 * k),
			Color(ThemeFactory.COLORS["world_haze"], 0.30))
		draw_rect(Rect2(0.0, y, w, bench_h), ThemeFactory.COLORS["world_bench"])
		draw_line(Vector2(0.0, y), Vector2(w, y),
			ThemeFactory.COLORS["world_bench_edge"], maxf(1.0, 2.0 * k))
		var tick: float = maxf(9.0, 13.0 * k)
		var x: float = tick * 0.5
		while x < w:
			var major: bool = int(round(x / tick)) % 5 == 0
			var len: float = (9.0 if major else 5.0) * k
			draw_line(Vector2(x, y + 2.0), Vector2(x, y + len),
				ThemeFactory.COLORS["world_track_line"], maxf(1.0, 1.4 * k))
			x += tick

## The plate body: soft paper, an accent rule on the leading edge, and a small
## pointer wedge so the plate reads as fixed to the world rather than floating.
class _StationArt extends Control:
	var accent: Color = Color("156BC8")
	var vertical: bool = false
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		var r := ThemeFactory.radius("xl")
		if vertical:
			draw_rect(Rect2(14.0, 1.0, maxf(6.0, w - 28.0), maxf(2.0, 3.0 * k)), accent)
		else:
			draw_rect(Rect2(1.0, 16.0, maxf(2.0, 3.0 * k), maxf(6.0, h - 32.0)), accent)
