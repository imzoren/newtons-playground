extends Control

## SESSION SELECT — adventure progression map for one Newton's Law.
##
## UI/UX-only redesign: same progression/unlock/session ownership/content checks,
## same navigation destinations, same state semantics, and same interaction model
## as before. The whole stop remains the tappable Button carrying `session` meta.
##
## States (from existing GameState/ContentDB calls):
##   COMPLETED  green marker/check, completed status
##   NEXT       current/available highlighted level (blue/gold accent)
##   OPEN       unlocked/available level
##   LOCKED     muted marker/lock, tap shakes and explains lock

const TRACK_MIN_WIDTH := 880.0
const BENCH_RATIO := 0.07
const PARCHMENT := Color("FFF3D6")
const PARCHMENT_DEEP := Color("F8E6BC")
const PARCHMENT_EDGE := Color("E7C47A")
const GOLD := Color("F3B93D")
const GOLD_DEEP := Color("C98712")
const GOLD_LIGHT := Color("FFE08A")
const NAVY := Color("14304F")
const NAVY_SOFT := Color("284A6B")
const GREEN := Color("2FA65C")
const GREEN_DEEP := Color("1C7443")
const GREEN_LIGHT := Color("BDE8B0")
const BLUE := Color("1E7DCC")
const BLUE_DEEP := Color("125C9F")
const BLUE_LIGHT := Color("CDE9FF")
const LOCKED_CREAM := Color("E9E7DA")
const LOCKED_INK := Color("5F6B66")

var law_id: String = "first"

var _cards: Array[Button] = []
var _parts: Dictionary = {}
var _traveling: bool = false
var _going_back: bool = false
var _map: Control = null
var _track = null
var _mode: String = ""
var _laying_out: bool = false
var _entered: bool = false
var _world: SessionSelectWorld = null
var _mascot: TextureRect = null
var _mascot_t: float = 0.0
var _mascot_base: Vector2 = Vector2.ZERO
var _header: Control = null
var _back: Button = null
var _banner: Control = null
var _progress: Control = null
var _gear: Button = null
var _header_h: float = 0.0
var _banner_w: float = 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	law_id = GameState.resolve_law()
	if law_id.is_empty():
		law_id = "first"
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build_world()
	_build()


func _process(delta: float) -> void:
	# Lightweight ambient motion only; world clouds/mascot idle respect settings.
	if _world != null and is_instance_valid(_world) and _world.has_method("advance_time"):
		_world.call("advance_time", delta)
	if _mascot != null and is_instance_valid(_mascot):
		if Motion.enabled() and Quality.ambient_enabled:
			_mascot_t += delta
			_mascot.position.y = _mascot_base.y + sin(_mascot_t * 1.6) * 3.0 * _k()
		else:
			_mascot.position = _mascot_base


func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)


func _bench_h() -> float:
	return clampf(get_viewport_rect().size.y * BENCH_RATIO, 18.0, 42.0)


func _c(key: String) -> Color:
	return ThemeFactory.COLORS.get(key, Color.MAGENTA)


# ------------------------------------------------------------------- background

func _build_world() -> void:
	_world = SessionSelectWorld.new()
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_world.k = _k()
	add_child(_world)


# ---------------------------------------------------------------------- build

func _build() -> void:
	var k := _k()
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	var side: int = int(maxf(8.0, 14.0 * k))
	margin.add_theme_constant_override("margin_left", side)
	margin.add_theme_constant_override("margin_right", side)
	margin.add_theme_constant_override("margin_top", 0)
	margin.add_theme_constant_override("margin_bottom", 0)
	add_child(margin)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 0)
	margin.add_child(vb)

	_header_h = clampf(get_viewport_rect().size.y * 0.225, 88.0, 174.0)
	_header = _header_hud(k)
	vb.add_child(_header)

	_map = Control.new()
	_map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(_map)
	_map.resized.connect(func() -> void: _layout_map.call_deferred())
	_add_mascot(k)
	_layout_map.call_deferred()


func _header_hud(k: float) -> Control:
	# Floating HUD elements over the world: a big cream/gold BACK plate, one
	# prominent centred law banner with progress tucked underneath, and an
	# independent Settings plate. No full-width header container.
	var root := Control.new()
	root.custom_minimum_size = Vector2(0.0, _header_h)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE

	_back = _back_button(k)
	_back.pressed.connect(_on_back_pressed)
	root.add_child(_back)

	var law: Dictionary = ContentDB.law_by_id(law_id)
	_banner = _title_banner(law, k)
	root.add_child(_banner)

	_progress = _progress_row(k)
	root.add_child(_progress)

	_gear = _settings_button(k)
	_gear.set_meta("goto", "settings")
	_gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide"))
	root.add_child(_gear)

	root.resized.connect(_layout_header)
	_layout_header.call_deferred()

	if Motion.enabled():
		root.modulate.a = 0.0
		var tw := root.create_tween()
		tw.tween_property(root, "modulate:a", 1.0, 0.20)
	else:
		root.modulate.a = 1.0
	return root


func _layout_header() -> void:
	if _header == null or not is_instance_valid(_header):
		return
	var w: float = _header.size.x
	var h: float = _header.size.y
	if w < 40.0 or h < 20.0:
		return
	var side := clampf(w * 0.018, 8.0, 24.0)
	var top := maxf(3.0, h * 0.045)
	var banner_h := clampf(h * 0.585, 56.0, 96.0)
	var banner_w := clampf(w * 0.47, 264.0, 650.0)
	if _banner != null:
		_banner.position = Vector2((w - banner_w) * 0.5, top)
		_banner.size = Vector2(banner_w, banner_h)
	var back_w := clampf(w * 0.118, 98.0, 176.0)
	var back_h := clampf(h * 0.34, 44.0, 56.0)
	if _back != null:
		_back.position = Vector2(side, top + maxf(2.0, banner_h * 0.10))
		_back.size = Vector2(back_w, back_h)
	var gear_side := clampf(h * 0.34, 46.0, 56.0)
	if _gear != null:
		_gear.position = Vector2(w - side - gear_side,
			top + maxf(2.0, banner_h * 0.10))
		_gear.size = Vector2(gear_side, gear_side)
	var progress_h := clampf(h * 0.19, 22.0, 34.0)
	var progress_w := clampf(banner_w * 0.64, 205.0, 390.0)
	if _progress != null:
		_progress.position = Vector2((w - progress_w) * 0.5,
			top + banner_h + maxf(2.0, h * 0.012))
		_progress.size = Vector2(progress_w, progress_h)


func _title_banner(law: Dictionary, k: float) -> Control:
	var banner := _TitleBanner.new()
	banner.k = k
	banner.title_text = ContentDB.law_title(law).to_upper()
	banner.number_text = str(law.get("number", "")).to_upper()
	banner.app_text = Localization.t("app_name").to_upper()
	return banner


func _back_button(k: float) -> Button:
	# Chunky illustrated navigation plate: cream face, deep-gold rim, inner
	# bevel, arrow and extrabold label. 44dp minimum, 40 at the shortest frame.
	var b := Button.new()
	b.text = "  %s" % Localization.t("back").to_upper()
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = false
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = Vector2(maxf(98.0, 148.0 * k), maxf(40.0, 52.0 * k))
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "button", maxi(13, int(round(17.0 * k))))
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, NAVY)
	b.icon = _back_icon_tex()
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", int(maxf(17.0, 23.0 * k)))
	b.add_theme_constant_override("h_separation", int(maxf(6.0, 9.0 * k)))
	b.add_theme_stylebox_override("normal", _gold_plate(PARCHMENT, GOLD_DEEP, k, false))
	b.add_theme_stylebox_override("hover", _gold_plate(Color("FFF8E6"), GOLD_DEEP, k, false))
	b.add_theme_stylebox_override("pressed", _gold_plate(PARCHMENT_DEEP, GOLD_DEEP, k, true))
	b.add_theme_stylebox_override("focus", _gold_plate(Color("FFF8E6"), BLUE, k, false))
	b.add_theme_color_override("icon_normal_color", NAVY)
	b.add_theme_color_override("icon_hover_color", NAVY)
	b.add_theme_color_override("icon_pressed_color", NAVY)
	b.add_theme_color_override("icon_focus_color", NAVY)
	var art := _BackPlateArt.new()
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.k = k
	b.add_child(art)
	Motion.make_interactive(b, 0.97, 1.025)
	return b


func _gold_plate(bg: Color, border: Color, k: float, pressed: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(12.0, 15.0 * k)))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = border
	sb.content_margin_left = int(maxf(10.0, 16.0 * k))
	sb.content_margin_right = int(maxf(14.0, 20.0 * k))
	sb.content_margin_top = int(maxf(6.0, 9.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 9.0 * k))
	ThemeFactory.apply_shadow(sb, "pressed" if pressed else "raised", 0.16)
	return sb


var _back_icon_cache: Texture2D = null
func _back_icon_tex() -> Texture2D:
	if _back_icon_cache != null:
		return _back_icon_cache
	_back_icon_cache = load("res://assets/icons/lucide/back.svg")
	return _back_icon_cache


func _progress_row(k: float) -> Control:
	var owned: Array = ContentDB.sessions_for_law(law_id)
	var done: int = 0
	for s in owned:
		if GameState.is_session_complete(int(s)):
			done += 1
	var next_no: int = _current_session(owned)

	var wrap := PanelContainer.new()
	wrap.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var wsb := StyleBoxFlat.new()
	wsb.bg_color = PARCHMENT
	wsb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	wsb.border_width_left = 2
	wsb.border_width_right = 2
	wsb.border_width_top = 2
	wsb.border_width_bottom = 2
	wsb.border_color = Color(GOLD, 0.95)
	wsb.content_margin_left = int(maxf(8.0, 12.0 * k))
	wsb.content_margin_right = int(maxf(8.0, 12.0 * k))
	wsb.content_margin_top = int(maxf(2.0, 4.0 * k))
	wsb.content_margin_bottom = int(maxf(2.0, 4.0 * k))
	ThemeFactory.apply_shadow(wsb, "raised", 0.12)
	wrap.add_theme_stylebox_override("panel", wsb)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(row)

	var levels_word := Localization.t("levels")
	if levels_word == "levels" or levels_word.strip_edges().is_empty():
		levels_word = "LEVELS"
	var caption_text := "%d / %d %s" % [done, owned.size(), levels_word.to_upper()]
	var caption := UIKit.label(caption_text,
		maxi(9, int(round(12.0 * k))), NAVY, &"black")
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TextScale.apply_to_label(caption, "label", maxi(9, int(round(12.0 * k))))
	row.add_child(caption)

	var segs := HBoxContainer.new()
	segs.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))
	segs.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	segs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(segs)
	for s in owned:
		var n := int(s)
		var seg := PanelContainer.new()
		seg.custom_minimum_size = Vector2(maxf(15.0, 30.0 * k), maxf(7.0, 10.0 * k))
		seg.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		seg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := StyleBoxFlat.new()
		if GameState.is_session_complete(n):
			sb.bg_color = GREEN
			sb.border_color = Color(GREEN_DEEP, 0.85)
		elif n == next_no:
			sb.bg_color = BLUE
			sb.border_color = Color(BLUE_DEEP, 0.85)
		else:
			sb.bg_color = Color("FFF9E9")
			sb.border_color = Color(PARCHMENT_EDGE, 0.90)
		sb.border_width_left = 1
		sb.border_width_right = 1
		sb.border_width_top = 1
		sb.border_width_bottom = 1
		sb.set_corner_radius_all(ThemeFactory.radius("pill"))
		seg.add_theme_stylebox_override("panel", sb)
		segs.add_child(seg)
	return wrap


func _settings_button(k: float) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var side: float = maxf(42.0, 52.0 * k)
	b.custom_minimum_size = Vector2(side, side)
	b.tooltip_text = Localization.t("settings")
	b.icon = load("res://assets/icons/lucide/settings.svg")
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", int(maxf(18.0, 23.0 * k)))
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(st, NAVY)
	b.add_theme_stylebox_override("normal", _gold_plate(PARCHMENT, GOLD_DEEP, k, false))
	b.add_theme_stylebox_override("hover", _gold_plate(Color("FFF8E6"), GOLD_DEEP, k, false))
	b.add_theme_stylebox_override("pressed", _gold_plate(PARCHMENT_DEEP, GOLD_DEEP, k, true))
	b.add_theme_stylebox_override("focus", _gold_plate(Color("FFF8E6"), BLUE, k, false))
	var art := _BackPlateArt.new()
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.k = k
	b.add_child(art)
	Motion.make_interactive(b, 0.97, 1.025)
	return b


class _BackPlateArt extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x < 8.0 or size.y < 8.0:
			return
		var inset := maxf(4.0, 6.0 * k)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0)
		sb.border_width_left = 1
		sb.border_width_right = 1
		sb.border_width_top = 1
		sb.border_width_bottom = 1
		sb.border_color = Color(GOLD_LIGHT, 0.75)
		sb.set_corner_radius_all(int(maxf(8.0, 11.0 * k)))
		draw_style_box(sb, Rect2(inset, inset, size.x - inset * 2.0,
			size.y - inset * 2.0))
		# Three gold studs on the inner rim.
		var stud := maxf(1.5, 2.0 * k)
		for p in [Vector2(inset * 2.2, inset * 2.4),
				Vector2(size.x - inset * 2.2, inset * 2.4),
				Vector2(size.x * 0.5, size.y - inset * 2.2)]:
			draw_circle(p, stud, Color(GOLD, 0.80))


class _LawCrest extends Control:
	var number_text: String = ""
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 12.0 or h < 14.0:
			return
		var rim := maxf(2.0, 2.6 * k)
		var pts := PackedVector2Array([
			Vector2(w * 0.12, 0), Vector2(w * 0.88, 0),
			Vector2(w * 0.98, h * 0.10), Vector2(w * 0.98, h * 0.64),
			Vector2(w * 0.50, h * 0.99), Vector2(w * 0.02, h * 0.64),
			Vector2(w * 0.02, h * 0.10),
		])
		draw_colored_polygon(pts, Color(0.05, 0.16, 0.26, 0.18))
		var shield := PackedVector2Array()
		for p in pts:
			shield.append(p + Vector2(0, -maxf(1.0, 2.0 * k)))
		draw_colored_polygon(shield, GOLD)
		var inner := PackedVector2Array()
		for p in pts:
			inner.append(Vector2(w * 0.5, h * 0.5) + (p - Vector2(w * 0.5, h * 0.5)) * 0.86)
		draw_colored_polygon(inner, BLUE_DEEP)
		var gloss := PackedVector2Array([
			Vector2(w * 0.14, h * 0.10), Vector2(w * 0.86, h * 0.10),
			Vector2(w * 0.80, h * 0.38), Vector2(w * 0.20, h * 0.38),
		])
		draw_colored_polygon(gloss, Color(1, 1, 1, 0.12))
		draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3],
			pts[4], pts[5], pts[6], pts[0]]), GOLD_DEEP, rim, true)

		var f := ThemeFactory.font(&"black")
		var top_text := number_text.strip_edges()
		if top_text.is_empty():
			top_text = "?"
		var top_fs := int(clampf(h * 0.32, 10.0, 24.0))
		var bottom_fs := int(clampf(h * 0.18, 7.0, 13.0))
		var tw := f.get_string_size(top_text, HORIZONTAL_ALIGNMENT_LEFT, -1, top_fs).x
		draw_string(f, Vector2(w * 0.5 - tw * 0.5, h * 0.47), top_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, top_fs, Color.WHITE)
		var law_text := "LAW"
		var lw := f.get_string_size(law_text, HORIZONTAL_ALIGNMENT_LEFT, -1, bottom_fs).x
		draw_string(f, Vector2(w * 0.5 - lw * 0.5, h * 0.68), law_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, bottom_fs, GOLD_LIGHT)


class _AtomSeal extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 10.0:
			return
		var c := size * 0.5
		var r := d * 0.44
		var col := Color(GOLD_DEEP, 0.85)
		var w := maxf(1.0, 1.4 * k)
		for i in 3:
			var angle := float(i) * PI / 3.0
			var pts := PackedVector2Array()
			for j in 25:
				var t := TAU * float(j) / 24.0
				var p := Vector2(cos(t) * r, sin(t) * r * 0.40).rotated(angle)
				pts.append(c + p)
			draw_polyline(pts, col, w, true)
		draw_circle(c, maxf(2.0, d * 0.075), GOLD_DEEP)
		draw_circle(c, maxf(1.0, d * 0.035), Color("FFF0B8"))


class _TitleBanner extends Control:
	var k: float = 1.0
	var title_text: String = ""
	var number_text: String = ""
	var app_text: String = ""

	var _title: Label
	var _crest: _LawCrest
	var _atom: _AtomSeal
	var _tab_h: float = 18.0
	var _body_y: float = 16.0
	var _body_h: float = 60.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_title = Label.new()
		_title.text = title_text
		_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_title.add_theme_font_override("font", ThemeFactory.font(&"black"))
		_title.add_theme_color_override("font_color", NAVY)
		_title.add_theme_color_override("font_shadow_color", Color(1, 1, 1, 0.35))
		_title.add_theme_constant_override("shadow_offset_x", 1)
		_title.add_theme_constant_override("shadow_offset_y", 1)
		_title.clip_text = true
		_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_title)
		_crest = _LawCrest.new()
		_crest.number_text = number_text
		_crest.k = k
		_crest.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_crest)
		_atom = _AtomSeal.new()
		_atom.k = k
		_atom.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_atom)
		resized.connect(_layout)
		_layout()

	func _layout() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 24.0:
			return
		_tab_h = clampf(h * 0.22, 14.0, 24.0)
		_body_y = _tab_h * 0.82
		_body_h = h - _body_y
		if _crest != null:
			var side := clampf(_body_h * 0.82, 30.0, 66.0)
			_crest.position = Vector2(maxf(8.0, _body_h * 0.15),
				_body_y + (_body_h - side) * 0.48)
			_crest.size = Vector2(side, side)
		if _atom != null:
			var side := clampf(_body_h * 0.46, 18.0, 34.0)
			_atom.position = Vector2(w - side - maxf(8.0, _body_h * 0.16),
				_body_y + (_body_h - side) * 0.52)
			_atom.size = Vector2(side, side)
		if _title != null:
			var left := _crest.position.x + _crest.size.x + maxf(3.0, 6.0 * k) if _crest != null else 8.0
			var right := _atom.position.x - maxf(4.0, 6.0 * k) if _atom != null else w - 8.0
			var area := maxf(24.0, right - left)
			_title.position = Vector2(left, _body_y + _body_h * 0.10)
			_title.size = Vector2(area, _body_h * 0.72)
			var factor := TextScale.factor()
			var fs := int(clampf(_body_h * 0.56 * factor, 12.0, 42.0))
			var f := ThemeFactory.font(&"black")
			while fs > 12:
				var measured := f.get_string_size(title_text,
					HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
				if measured <= area - 4.0:
					break
				fs -= 1
			_title.add_theme_font_size_override("font_size", fs)
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 24.0:
			return
		var body := Rect2(0, _body_y, w, _body_h)
		# Leaf clusters peeking from the banner ends.
		_leaf_cluster(Vector2(body.position.x + 4.0, body.position.y + body.size.y * 0.48), -1.0)
		_leaf_cluster(Vector2(body.end.x - 4.0, body.position.y + body.size.y * 0.48), 1.0)

		var shadow := StyleBoxFlat.new()
		shadow.bg_color = Color(0.04, 0.16, 0.22, 0.28)
		shadow.set_corner_radius_all(int(maxf(12.0, 16.0 * k)))
		shadow.shadow_color = Color(0.04, 0.14, 0.20, 0.25)
		shadow.shadow_size = int(maxf(8.0, 14.0 * k))
		shadow.shadow_offset = Vector2(0, 4.0 * k)
		draw_style_box(shadow, Rect2(3.0, body.position.y + 4.0, w - 6.0, body.size.y))

		var body_box := StyleBoxFlat.new()
		body_box.bg_color = PARCHMENT
		body_box.set_corner_radius_all(int(maxf(12.0, 17.0 * k)))
		body_box.border_width_left = 3
		body_box.border_width_right = 3
		body_box.border_width_top = 3
		body_box.border_width_bottom = 3
		body_box.border_color = Color(GOLD_DEEP, 0.95)
		draw_style_box(body_box, body)

		# Inner cream/gold bevel.
		var bevel := StyleBoxFlat.new()
		bevel.bg_color = Color(0, 0, 0, 0)
		bevel.border_width_left = 1
		bevel.border_width_right = 1
		bevel.border_width_top = 1
		bevel.border_width_bottom = 1
		bevel.border_color = Color("FFF0B8", 0.85)
		bevel.set_corner_radius_all(int(maxf(9.0, 13.0 * k)))
		draw_style_box(bevel, body.grow(-5.0))

		# Sunlit top band.
		var shine := PackedVector2Array([
			Vector2(body.position.x + 18.0, body.position.y + 6.0),
			Vector2(body.end.x - 18.0, body.position.y + 6.0),
			Vector2(body.end.x - 28.0, body.position.y + body.size.y * 0.36),
			Vector2(body.position.x + 28.0, body.position.y + body.size.y * 0.36),
		])
		draw_colored_polygon(shine, Color(1, 1, 1, 0.18))

		# The little navy sign that carries the app name, overlapping the top.
		var tab_w := clampf(w * 0.52, 120.0, 300.0)
		var tab := Rect2((w - tab_w) * 0.5, 0.0, tab_w, _tab_h * 1.36)
		var tab_shadow := StyleBoxFlat.new()
		tab_shadow.bg_color = Color(0.03, 0.11, 0.24, 0.30)
		tab_shadow.set_corner_radius_all(int(maxf(6.0, 9.0 * k)))
		draw_style_box(tab_shadow, Rect2(tab.position + Vector2(0, 2.0),
			tab.size))
		var tab_box := StyleBoxFlat.new()
		tab_box.bg_color = Color("102C4E")
		tab_box.set_corner_radius_all(int(maxf(6.0, 9.0 * k)))
		tab_box.border_width_left = 2
		tab_box.border_width_right = 2
		tab_box.border_width_top = 2
		tab_box.border_width_bottom = 2
		tab_box.border_color = GOLD
		draw_style_box(tab_box, tab)
		var f := ThemeFactory.font(&"black")
		var fs := int(clampf(_tab_h * 0.68, 7.0, 12.0))
		var tw := f.get_string_size(app_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var ty := tab.position.y + tab.size.y * 0.5 + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
		draw_string(f, Vector2(w * 0.5 - tw * 0.5, ty), app_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, PARCHMENT)

	func _leaf_cluster(c: Vector2, side: float) -> void:
		var s := maxf(7.0, _body_h * 0.16)
		for i in 3:
			var dir := Vector2(side * (0.35 + 0.20 * float(i)), -0.55 + 0.35 * float(i))
			var tip := c + dir * s * 1.8
			draw_colored_polygon(PackedVector2Array([
				c, c + dir * s * 0.55 + Vector2(0, s * 0.30),
				tip, c + dir * s * 0.55 - Vector2(0, s * 0.22),
			]), Color("5EA64E") if i % 2 == 0 else Color("3E8443"))
			draw_line(c, tip, Color("2F6938"), maxf(1.0, 1.2 * k), true)

func _current_session(owned: Array) -> int:
	for s in owned:
		var n := int(s)
		if not GameState.is_session_complete(n) and GameState.is_session_unlocked(n):
			return n
	return 0


func _add_mascot(k: float) -> void:
	if _map == null:
		return
	_mascot = TextureRect.new()
	_mascot.texture = load("res://assets/branding/mascot/mascot_user_transparent.png")
	_mascot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mascot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_mascot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mascot.modulate = Color(1, 1, 1, 0.95)
	var d: float = clampf(minf(get_viewport_rect().size.x, get_viewport_rect().size.y) * 0.18, 42.0, 124.0)
	_mascot.size = Vector2(d, d)
	_mascot.custom_minimum_size = Vector2(d, d)
	_map.add_child(_mascot)
	_position_mascot()


func _position_mascot() -> void:
	if _map == null or _mascot == null:
		return
	var m: float = maxf(4.0, 7.0 * _k())
	var pos := Vector2(_map.size.x - _mascot.size.x - m, _map.size.y - _mascot.size.y - m)
	# Keep mascot out of the way on very short maps.
	if pos.y < _map.size.y * 0.45:
		pos.y = _map.size.y * 0.45
	_mascot_base = pos
	_mascot.position = pos


# ----------------------------------------------------------------- map layout

func _layout_map() -> void:
	if _laying_out or _map == null or not is_inside_tree():
		return
	if _map.size.x < 40.0 or _map.size.y < 40.0:
		return
	_laying_out = true
	var k := _k()
	var mode := "track"
	# The illustrated track is the composition at every normal landscape size.
	# Only a genuinely tiny/portrait frame falls back to the rail list.
	if _map.size.x < 520.0 or _map.size.y < 170.0:
		mode = "rail"
	if mode != _mode:
		_mode = mode
		_rebuild_map(k)
	_position_mascot()
	_place_map(k)
	_laying_out = false


func _rebuild_map(k: float) -> void:
	for c in _map.get_children():
		if c == _mascot:
			continue
		_map.remove_child(c)
		c.queue_free()
	_parts.clear()
	_cards.clear()

	_track = _TrackField.new()
	_track.set_anchors_preset(Control.PRESET_FULL_RECT)
	_track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_track.mode = _mode
	_map.add_child(_track)
	if _mascot != null:
		_map.move_child(_mascot, _map.get_child_count() - 1)

	var owned: Array = ContentDB.sessions_for_law(law_id)
	var next_up: int = _current_session(owned)
	for i in owned.size():
		var session_no := int(owned[i])
		var b := _make_stop(session_no, session_no == next_up, k)
		_map.add_child(b)
		_cards.append(b)
	if _mascot != null:
		_map.move_child(_mascot, _map.get_child_count() - 1)


func _make_stop(session_no: int, is_next: bool, k: float) -> Button:
	var unlocked: bool = GameState.is_session_unlocked(session_no)
	var complete: bool = GameState.is_session_complete(session_no)
	is_next = is_next and unlocked and not complete
	var open_state: bool = unlocked and not complete and not is_next

	var b := Button.new()
	b.set_meta("session", session_no)
	b.set_meta("unlocked", unlocked)
	b.set_meta("playable", unlocked)
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = false
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_apply_stop_styles(b)

	var state := "locked"
	if complete:
		state = "complete"
	elif is_next:
		state = "next"
	elif open_state or unlocked:
		state = "open"

	var hero := Control.new()
	hero.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(hero)

	var node := _LevelNode.new()
	node.state = state
	node.number = session_no
	node.k = k
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(node)

	var motif := PhysicsMotif.new()
	motif.kind = _motif_kind(session_no)
	motif.dim = state == "locked"
	motif.state = state
	motif.bubble = true
	motif.k = k
	motif.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(motif)

	# The old pedestal is retained only for the rail fallback; the track draws
	# its own island in the bridge layer.
	var pad := _StopPad.new()
	pad.state = state
	pad.k = k
	pad.visible = false
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(pad)

	var plate := _PlateArt.new()
	plate.state = state
	plate.mode = "track"
	plate.k = k
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(plate)

	var tag := UIKit.label(_level_tag(session_no),
		maxi(9, int(round(10.5 * k))),
		PARCHMENT if state != "locked" else Color("F7F4E8"), &"black")
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(tag)

	var title := UIKit.label(ContentDB.session_title(session_no).to_upper(),
		maxi(13, int(round(18.0 * k))),
		NAVY if state != "locked" else LOCKED_INK, &"black")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(title)

	var topic := UIKit.label(_topic_text(session_no),
		maxi(9, int(round(11.5 * k))),
		NAVY_SOFT if state != "locked" else Color(LOCKED_INK, 0.85), &"semibold")
	topic.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	topic.clip_text = true
	topic.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	topic.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	topic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(topic)

	var caption := UIKit.label(_caption_text(complete, unlocked, session_no, is_next),
		maxi(8, int(round(9.5 * k))),
		_caption_colour(complete, unlocked, is_next), &"bold")
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caption.clip_text = true
	caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(caption)

	var action := _ActionChip.new()
	action.state = state
	action.k = k
	action.text = _action_text(complete, unlocked, is_next)
	action.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(action)

	_parts[session_no] = {
		"hero": hero, "motif": motif, "node": node, "pad": pad, "plate": plate,
		"tag": tag, "title": title, "topic": topic, "caption": caption, "action": action,
		"state": state,
	}

	b.mouse_entered.connect(func() -> void: _lift(hero, true))
	b.mouse_exited.connect(func() -> void: _lift(hero, false))
	b.pressed.connect(_on_level_pressed.bind(session_no, b))
	return b


func _fit_card_font(text: String, weight: StringName, base: int,
		width: float, max_lines: int) -> int:
	var fs: int = maxi(8, base)
	while fs > 8:
		if _wrapped_lines(text, weight, fs, width, 99) <= max_lines:
			return fs
		fs -= 1
	return fs


func _apply_stop_styles(b: Button) -> void:
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var hv := StyleBoxFlat.new()
	hv.bg_color = Color(1.0, 1.0, 1.0, 0.18)
	hv.set_corner_radius_all(ThemeFactory.radius("xl"))
	hv.border_width_left = 1
	hv.border_width_right = 1
	hv.border_width_top = 1
	hv.border_width_bottom = 1
	hv.border_color = Color(_c("blue_400"), 0.18)
	b.add_theme_stylebox_override("hover", hv)
	var fc := hv.duplicate() as StyleBoxFlat
	fc.border_width_left = 2
	fc.border_width_right = 2
	fc.border_width_top = 2
	fc.border_width_bottom = 2
	fc.border_color = Color(_c("amber_500"), 0.9)
	b.add_theme_stylebox_override("focus", fc)
	var pr := hv.duplicate() as StyleBoxFlat
	pr.bg_color = Color(1.0, 1.0, 1.0, 0.28)
	b.add_theme_stylebox_override("pressed", pr)
	b.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())


func _place_map(k: float) -> void:
	var n: int = _cards.size()
	if n == 0:
		return
	if _mode == "track":
		_place_track(k, n, _map.size.x, _map.size.y)
	else:
		_place_rail(k, n, _map.size.x, _map.size.y)
	if not _entered:
		_entered = true
		_enter_stops()


func _place_track(k: float, n: int, w: float, h: float) -> void:
	var side := clampf(w * 0.012, 4.0, 15.0)
	var mascot_d: float = _mascot.size.x if _mascot != null else 48.0
	var mascot_margin := maxf(4.0, 8.0 * k)
	var right_reserve := mascot_d + mascot_margin * 2.0 + 6.0
	var content_w := maxf(200.0, w - side - right_reserve)
	var gap := clampf(w * 0.022, 10.0, 26.0)
	var cap := 500.0 * clampf(0.90 + 0.10 * k, 0.90, 1.0)
	if n >= 3:
		cap = 340.0 * clampf(0.88 + 0.12 * k, 0.88, 1.0)
	var card_w := minf(cap, (content_w - gap * float(n - 1)) / float(n))
	card_w = maxf(card_w, 118.0)
	var row_w := card_w * float(n) + gap * float(n - 1)
	var row_x := side + maxf(0.0, (content_w - row_w) * 0.5)
	# Leave the foreground strip visible under the cards on roomy frames, but
	# spend that height on the cards when the frame is genuinely short.
	var bottom_margin := 5.0 if h < 360.0 else clampf((h - 300.0) * 0.30, 6.0, 84.0)
	var card_bottom := h - bottom_margin

	var pad := clampf(11.0 * k, 6.0, 12.0)
	var tag_h := clampf(22.0 * k, 15.0, 23.0)
	var action_h := clampf(34.0 * k, 24.0, 36.0)
	var inner_w := card_w - pad * 2.0
	var title_base := TextScale.px("body", maxi(13, int(round(18.0 * k))))
	var topic_base := TextScale.px("body", maxi(9, int(round(11.5 * k))))
	var title_lines := 1
	var topic_lines := 1
	var cap_lines := 0
	var title_sizes: Dictionary = {}
	var topic_sizes: Dictionary = {}
	var cap_sizes: Dictionary = {}
	for b in _cards:
		var p: Dictionary = _parts[int(b.get_meta("session"))]
		var title_text: String = (p["title"] as Label).text
		var topic_text: String = (p["topic"] as Label).text
		var t_fs := _fit_card_font(title_text, &"black", title_base, inner_w, 3)
		var d_fs := _fit_card_font(topic_text, &"semibold", topic_base, inner_w, 4)
		title_sizes[int(b.get_meta("session"))] = t_fs
		topic_sizes[int(b.get_meta("session"))] = d_fs
		title_lines = maxi(title_lines, _wrapped_lines(title_text, &"black", t_fs, inner_w, 3))
		topic_lines = maxi(topic_lines, _wrapped_lines(topic_text, &"semibold", d_fs, inner_w, 4))
		var caption_text := ""
		if p["caption"] is Label:
			caption_text = (p["caption"] as Label).text
		if not caption_text.strip_edges().is_empty():
			var c_fs := TextScale.px("body", maxi(8, int(round(9.5 * k))))
			cap_sizes[int(b.get_meta("session"))] = c_fs
			cap_lines = maxi(cap_lines, _wrapped_lines(caption_text, &"bold", c_fs, inner_w, 2))
	var title_line_h := _line_h(&"black", title_base)
	var topic_line_h := _line_h(&"semibold", topic_base)
	var cap_line_h := _line_h(&"bold", TextScale.px("body", maxi(8, int(round(9.5 * k)))))
	# Measure at the widest fitted size so every card shares one height.
	title_line_h = 0.0
	topic_line_h = 0.0
	for b in _cards:
		var sid := int(b.get_meta("session"))
		title_line_h = maxf(title_line_h, _line_h(&"black", int(title_sizes[sid])))
		topic_line_h = maxf(topic_line_h, _line_h(&"semibold", int(topic_sizes[sid])))
	var title_h := title_line_h * float(title_lines)
	var topic_h := topic_line_h * float(topic_lines)
	var cap_h := cap_line_h * float(cap_lines) if cap_lines > 0 else 0.0
	var has_caption := cap_lines > 0
	var need_h := pad * 2.0 + tag_h + 6.0 + title_h + 4.0 + topic_h
	if has_caption:
		need_h += 4.0 + cap_h
	need_h += 6.0 + action_h
	var target_h := h * 0.36
	var node_min := clampf(card_w * 0.34, 46.0, 72.0)
	var max_card_h := maxf(110.0, card_bottom - node_min - 14.0)
	max_card_h = maxf(max_card_h, need_h + 1.0)
	var card_h := clampf(maxf(need_h, target_h), need_h, max_card_h)
	var card_top := card_bottom - card_h
	var node_d := clampf(card_w * 0.46, 54.0, 148.0)
	node_d = minf(node_d, maxf(44.0, card_top - h * 0.015 - 10.0))
	var node_gap := clampf(8.0 * k, 4.0, 9.0)
	var node_bottom := card_top - node_gap
	var node_top := node_bottom - node_d
	var entries: Array[Dictionary] = []

	for i in n:
		var b: Button = _cards[i]
		var sid := int(b.get_meta("session"))
		var p: Dictionary = _parts[sid]
		var cx := row_x + card_w * (float(i) + 0.5) + gap * float(i)
		b.position = Vector2(cx - card_w * 0.5, card_top)
		b.size = Vector2(card_w, card_h)

		var hero: Control = p["hero"]
		hero.size = Vector2(node_d, node_d)
		hero.position = Vector2((card_w - node_d) * 0.5, node_top - card_top)
		hero.set_meta("base_y", hero.position.y)

		var node: Control = p["node"]
		node.size = Vector2(node_d, node_d)
		node.position = Vector2.ZERO
		var motif: Control = p["motif"]
		var md := clampf(node_d * 0.38, 24.0, 54.0)
		motif.size = Vector2(md, md)
		motif.position = Vector2(-md * 0.34, -md * 0.24)

		var plate: Control = p["plate"]
		plate.size = Vector2(card_w, card_h)
		plate.position = Vector2.ZERO
		plate.set("tab_w", minf(card_w - 30.0, 154.0 * k))
		plate.set("tab_h", tag_h)
		plate.set("state", str(p["state"]))
		plate.queue_redraw()

		var tag: Label = p["tag"]
		var tag_w := minf(card_w - 28.0, 150.0 * k)
		var tag_fs := TextScale.px("body", maxi(9, int(round(10.5 * k))))
		tag.add_theme_font_size_override("font_size", tag_fs)
		_put(tag, (card_w - tag_w) * 0.5, 2.0, tag_w, tag_h - 2.0,
			HORIZONTAL_ALIGNMENT_CENTER, 1, false)

		var title: Label = p["title"]
		var t_fs := int(title_sizes[sid])
		title.add_theme_font_size_override("font_size", t_fs)
		var title_y := tag_h + 6.0 + pad * 0.20
		_put(title, pad, title_y, inner_w, title_h, HORIZONTAL_ALIGNMENT_CENTER,
			title_lines, true)

		var topic: Label = p["topic"]
		var d_fs := int(topic_sizes[sid])
		topic.add_theme_font_size_override("font_size", d_fs)
		var topic_y := title_y + title_h + 4.0
		_put(topic, pad, topic_y, inner_w, topic_h, HORIZONTAL_ALIGNMENT_CENTER,
			topic_lines, true)

		var action: Control = p["action"]
		var action_w := minf(inner_w, 208.0 * k)
		if str(p["state"]) == "complete":
			action_w = minf(inner_w, 194.0 * k)
		action.size = Vector2(action_w, action_h)
		action.position = Vector2((card_w - action_w) * 0.5,
			card_h - pad - action_h)
		action.visible = not str(action.text).strip_edges().is_empty()

		var caption: Label = p["caption"]
		if has_caption and not caption.text.strip_edges().is_empty():
			var c_fs := int(cap_sizes.get(sid, cap_line_h))
			caption.add_theme_font_size_override("font_size", c_fs)
			caption.visible = true
			var cap_y := topic_y + topic_h + 4.0
			var cap_room := maxf(0.0, action.position.y - cap_y - 3.0)
			_put(caption, pad, cap_y, inner_w, minf(cap_h, cap_room),
				HORIZONTAL_ALIGNMENT_CENTER, cap_lines, true)
		else:
			caption.visible = false

		entries.append({
			"center": Vector2(cx, node_top + node_d * 0.5),
			"node_d": node_d,
			"card_top": card_top,
			"island_w": minf(card_w * 0.84, (content_w / float(n)) - 8.0),
			"state": str(p["state"]),
		})

	_track.entries = entries
	_track.k = k
	_track.mode = "track"
	_track.queue_redraw()
	_position_mascot()

func _place_rail(k: float, n: int, w: float, h: float) -> void:
	var row_h: float = h / float(n)
	var d: float = minf(clampf(row_h * 0.62, 44.0, 92.0), maxf(40.0, row_h - 14.0))
	var gap: float = maxf(10.0, 14.0 * k)
	var pad_v: float = maxf(6.0, 8.0 * k)
	var pad_h: float = maxf(10.0, 13.0 * k)
	var d_m: float = maxf(28.0, d * 0.44)
	var badge_r: float = d_m * 0.5
	var reach: float = d * 0.5 + badge_r * 0.38
	var badge_off := Vector2(-0.74, -0.67).normalized() * reach
	var shift: float = maxf(0.0, badge_r - (d * 0.5 + badge_off.x))
	var plate_x: float = 4.0 + shift + d + gap
	var plate_w: float = maxf(150.0, w - plate_x - 2.0)
	var text_w: float = plate_w - pad_h * 2.0

	var fs_tag: int = maxi(10, ThemeFactory.fs("tiny", k))
	var fs_title: int = ThemeFactory.fs("bar", k)
	var fs_topic: int = maxi(11, ThemeFactory.fs("small", k))
	var fs_cap: int = maxi(11, ThemeFactory.fs("small", k))
	var tag_line: float = _line_h(&"black", fs_tag)
	var title_line: float = _line_h(&"black", fs_title)
	var topic_line: float = _line_h(&"regular", fs_topic)
	var cap_line: float = _line_h(&"bold", fs_cap)
	var action_h: float = maxf(28.0, 32.0 * k)
	var gap_l: float = 2.0

	for i in n:
		var b: Button = _cards[i]
		b.position = Vector2(0.0, row_h * float(i))
		b.size = Vector2(w, row_h)
		var p: Dictionary = _parts[int(b.get_meta("session"))]

		var p_title: int = _wrapped_lines(str((p["title"] as Label).text), &"black", fs_title, text_w, 2)
		var p_topic: int = _wrapped_lines(str((p["topic"] as Label).text), &"regular", fs_topic, text_w, 2)
		var caption_text: String = str((p["caption"] as Label).text) if p["caption"] is Label else ""
		var action_text: String = str((p["action"] as Control).get("text"))
		var show_caption: bool = not caption_text.strip_edges().is_empty()
		var show_action: bool = not action_text.strip_edges().is_empty()
		var show_tag: bool = true
		var room: float = row_h - pad_v * 2.0 - 2.0
		var need: float = tag_line + gap_l + title_line * float(p_title) + gap_l + topic_line * float(p_topic)
		if show_caption:
			need += gap_l + cap_line
		if show_action:
			need += gap_l + action_h
		if need > room and p_topic > 1:
			p_topic = 1
			need -= topic_line
		if need > room and p_title > 1:
			p_title = 1
			need -= title_line
		if need > room and show_tag:
			show_tag = false
			need -= tag_line + gap_l
		var stack: float = (tag_line + gap_l if show_tag else 0.0) + title_line * float(p_title) + gap_l + topic_line * float(p_topic)
		if show_caption:
			stack += gap_l + cap_line
		if show_action:
			stack += gap_l + action_h
		var plate_h: float = minf(row_h - 2.0, stack + pad_v * 2.0)
		var slack: float = maxf(0.0, plate_h - stack) * 0.5

		var hero: Control = p["hero"]
		hero.size = Vector2(d + shift, d)
		hero.position = Vector2(4.0, (row_h - d) * 0.5)
		hero.set_meta("base_y", hero.position.y)
		var node: Control = p["node"]
		node.size = Vector2(d, d)
		node.position = Vector2(shift, 0.0)
		var stop_pad: Control = p["pad"]
		stop_pad.size = Vector2(d * 1.45, d * 0.5)
		stop_pad.position = Vector2(node.position.x + d * 0.5 - stop_pad.size.x * 0.5, node.position.y + d * 0.72)
		var motif: Control = p["motif"]
		motif.size = Vector2(d_m, d_m)
		motif.position = node.position + Vector2(d, d) * 0.5 + badge_off - Vector2(d_m, d_m) * 0.5

		var plate: Control = p["plate"]
		plate.size = Vector2(plate_w, plate_h)
		plate.position = Vector2(plate_x, (row_h - plate_h) * 0.5)
		plate.set("hanger", gap)

		var tx: float = plate_x + pad_h
		var tw: float = maxf(90.0, plate_w - pad_h * 2.0)
		var y: float = plate.position.y + slack
		p["tag"].visible = show_tag
		if show_tag:
			_put(p["tag"], tx, y, tw, tag_line, HORIZONTAL_ALIGNMENT_LEFT, 1, true)
			y += tag_line + gap_l
		_put(p["title"], tx, y, tw, title_line * float(p_title), HORIZONTAL_ALIGNMENT_LEFT, p_title, true)
		y += title_line * float(p_title) + gap_l
		_put(p["topic"], tx, y, tw, topic_line * float(p_topic), HORIZONTAL_ALIGNMENT_LEFT, p_topic, true)
		y += topic_line * float(p_topic)
		var caption_lab: Control = p["caption"]
		var action: Control = p["action"]
		caption_lab.visible = show_caption
		action.visible = show_action
		if show_caption:
			y += gap_l
			_put(caption_lab, tx, y, tw, cap_line, HORIZONTAL_ALIGNMENT_LEFT, 2, true)
			y += cap_line
		if show_action:
			y += gap_l
			var aw: float = minf(tw, 170.0 * k)
			if str(p.get("state", "")) == "complete":
				aw = minf(tw, 150.0 * k)
			action.size = Vector2(aw, action_h)
			action.position = Vector2(tx, y)

	_track.points = _node_centres()
	_track.states = _states()
	_track.mode = "rail"
	_track.bow = maxf(4.0, 8.0 * k)
	_track.track_width = maxf(9.0, 12.0 * k)
	_track.k = k
	_track.queue_redraw()


func _enter_stops() -> void:
	for i in _cards.size():
		var b: Button = _cards[i]
		b.modulate.a = 0.0
		if Motion.enabled():
			var tw := create_tween()
			tw.tween_property(b, "modulate:a", 1.0, 0.24).set_delay(0.05 * float(i))
		else:
			b.modulate.a = 1.0


func _put(l: Control, x: float, y: float, w: float, h: float, align: int, max_lines: int, wrap: bool) -> void:
	l.position = Vector2(x, y)
	l.size = Vector2(maxf(0.0, w), maxf(0.0, h))
	var lab := l as Label
	if lab != null:
		lab.horizontal_alignment = align
		lab.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		if max_lines > 0:
			lab.max_lines_visible = max_lines
		lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wrap else TextServer.AUTOWRAP_OFF


func _vcenter(l: Control) -> void:
	var lab := l as Label
	if lab != null:
		lab.vertical_alignment = VERTICAL_ALIGNMENT_CENTER


func _node_centres() -> Array[Vector2]:
	var out: Array[Vector2] = []
	for b in _cards:
		var p: Dictionary = _parts[int(b.get_meta("session"))]
		var hero: Control = p["hero"]
		var node: Control = p["node"]
		out.append(b.position + hero.position + node.position + node.size * 0.5)
	return out


func _states() -> Array[String]:
	var out: Array[String] = []
	for b in _cards:
		out.append(str((_parts[int(b.get_meta("session"))] as Dictionary)["state"]))
	return out


func _line_h(weight: StringName, fs: int) -> float:
	return ceilf(ThemeFactory.font(weight).get_height(fs)) + 2.0


func _wrapped_lines(text: String, weight: StringName, fs: int, width: float, max_lines: int) -> int:
	if width <= 8.0 or text.strip_edges().is_empty():
		return 1
	var f := ThemeFactory.font(weight)
	var sz: Vector2 = f.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, width, fs, max_lines, TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE)
	var lh: float = maxf(1.0, f.get_height(fs))
	return clampi(int(ceil(sz.y / lh)), 1, maxi(1, max_lines))


func _level_tag(session_no: int) -> String:
	return ("%s %d" % [Localization.t("level"), session_no]).to_upper()


func _motif_kind(session_no: int) -> String:
	match session_no:
		1: return "rest"
		2: return "push"
		3: return "reaction"
		4: return "balance"
		5: return "friction"
		6: return "pulley"
		7: return "ramp"
		8: return "spring"
	return "rest"


func _topic_text(session_no: int) -> String:
	var topic: String = ContentDB.session_topic(session_no).strip_edges()
	var title: String = ContentDB.session_title(session_no).strip_edges()
	if title.is_empty():
		return topic
	var prefix: String = (title + ":").to_lower()
	if topic.to_lower().begins_with(prefix):
		topic = topic.substr((title + ":").length()).strip_edges()
	return topic


func _caption_text(complete: bool, unlocked: bool, session_no: int, is_next: bool) -> String:
	# Communicate state once. Locked: show unlock hint (or LOCKED) as the single indicator.
	if not unlocked and not complete:
		if session_no > 1:
			return Localization.tf("session_locked_hint", [session_no - 1])
		return Localization.t("locked")
	return ""


func _action_text(complete: bool, unlocked: bool, is_next: bool) -> String:
	# Completed: compact badge indicator (replay remains available by tapping card).
	if complete:
		return Localization.t("completed")
	if not unlocked:
		# A quiet pill keeps the card's action row visually balanced; the hint
		# above it already names the level that opens this one.
		return Localization.t("locked").to_upper()
	if is_next:
		var cont := Localization.t("continue")
		if cont == "continue" or cont.strip_edges().is_empty():
			cont = Localization.t("play")
		return cont
	return Localization.t("play")


func _accent(state: String, for_text: bool = false) -> Color:
	match state:
		"complete":
			return _c("success_700") if for_text else _c("success_500")
		"next":
			return _c("blue_700") if for_text else _c("blue_600")
		"open":
			return _c("blue_700") if for_text else _c("cyan_500")
	return _c("text_muted") if for_text else Color(_c("world_bench_edge"), 0.9)


func _caption_colour(complete: bool, unlocked: bool, is_next: bool) -> Color:
	if complete:
		return _c("success_700")
	if not unlocked:
		return _c("text_muted")
	return _c("blue_700")


func _lift(hero: Control, up: bool) -> void:
	if hero == null or not is_instance_valid(hero):
		return
	var base: float = float(hero.get_meta("base_y", hero.position.y))
	var target: float = base - (4.0 if up else 0.0)
	if Motion.enabled():
		var tw := create_tween()
		tw.tween_property(hero, "position:y", target, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	else:
		hero.position.y = target


# --------------------------------------------------------------------- pieces

class _TrackField extends Control:
	var entries: Array[Dictionary] = []
	var k: float = 1.0
	var mode: String = "track"

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		if entries.is_empty():
			return
		for e in entries:
			_island(e)
		for i in entries.size() - 1:
			_bridge(entries[i], entries[i + 1])
		# A soft foreground shadow grounds the islands against the grass.
		for e in entries:
			var c: Vector2 = e["center"]
			var d: float = float(e["node_d"])
			var card_top: float = float(e["card_top"])
			draw_circle(Vector2(c.x, card_top + 8.0 * k), d * 0.55,
				Color(0.05, 0.22, 0.12, 0.10))

	func _island(e: Dictionary) -> void:
		var c: Vector2 = e["center"]
		var d: float = float(e["node_d"])
		var iw: float = float(e["island_w"])
		var card_top: float = float(e["card_top"])
		var locked: bool = str(e["state"]) == "locked"
		var grass_top := c.y + d * 0.26
		var left := c.x - iw * 0.5
		var right := c.x + iw * 0.5
		var bottom := card_top - 1.0
		var body := SessionSelectWorld.GRASS_DARK if not locked else Color("829284")

		# Cliff body: a broad grassy shelf on a layered rock underside.
		var rock := SessionSelectWorld.ROCK if not locked else Color("8B938C")
		var rock_dark := SessionSelectWorld.ROCK_DARK if not locked else Color("68736C")
		var pts := PackedVector2Array([
			Vector2(left + iw * 0.07, grass_top + 3.0),
			Vector2(left + iw * 0.02, grass_top + 16.0),
			Vector2(left + iw * 0.12, bottom - 8.0),
			Vector2(left + iw * 0.28, bottom),
			Vector2(c.x - iw * 0.10, bottom - 6.0),
			Vector2(c.x + iw * 0.14, bottom - 1.0),
			Vector2(right - iw * 0.26, bottom - 9.0),
			Vector2(right - iw * 0.08, bottom - 2.0),
			Vector2(right - iw * 0.02, grass_top + 16.0),
			Vector2(right - iw * 0.07, grass_top + 3.0),
		])
		draw_colored_polygon(pts, rock)
		# Shadowed right face and one lighter stratum.
		draw_colored_polygon(PackedVector2Array([
			Vector2(c.x + iw * 0.05, grass_top + 7.0),
			Vector2(right - iw * 0.05, grass_top + 7.0),
			Vector2(right - iw * 0.13, bottom - 4.0),
			Vector2(c.x + iw * 0.12, bottom - 3.0),
		]), Color(rock_dark, 0.55))
		draw_polyline(PackedVector2Array([
			Vector2(left + iw * 0.07, grass_top + 13.0),
			Vector2(c.x - iw * 0.16, grass_top + 20.0),
			Vector2(c.x + iw * 0.10, grass_top + 25.0),
			Vector2(right - iw * 0.09, grass_top + 18.0),
		]), Color(rock_dark, 0.50), maxf(1.0, 1.4 * k), true)
		for i in 3:
			var sx := c.x - iw * 0.20 + iw * 0.22 * float(i)
			draw_line(Vector2(sx, grass_top + 28.0), Vector2(sx - iw * 0.03, bottom - 10.0),
				Color(rock_dark, 0.32), maxf(1.0, 1.2 * k), true)

		# Hanging vines.
		for i in 3:
			var x := c.x - iw * 0.24 + iw * 0.24 * float(i)
			var len := maxf(8.0, 15.0 * k) * (0.8 + 0.2 * float(i))
			var vine := PackedVector2Array([
				Vector2(x, grass_top + 6.0),
				Vector2(x - 2.0 * k, grass_top + 6.0 + len * 0.55),
				Vector2(x + 2.0 * k, grass_top + 6.0 + len),
			])
			draw_polyline(vine, Color("4F8B48") if not locked else Color("77867A"),
				maxf(1.0, 1.3 * k), true)
			draw_circle(Vector2(x + 2.0 * k, grass_top + 6.0 + len),
				maxf(1.4, 2.0 * k), Color("74B85E") if not locked else Color("8D9A8F"))

		# Grass cap with a lit lip and a fringe.
		_ellipse(Vector2(c.x, grass_top), iw * 0.50, maxf(8.0, d * 0.16), body)
		_ellipse(Vector2(c.x, grass_top - 1.5 * k), iw * 0.46,
			maxf(6.0, d * 0.12), SessionSelectWorld.GRASS)
		_ellipse(Vector2(c.x, grass_top - 3.0 * k), iw * 0.36,
			maxf(4.0, d * 0.075), SessionSelectWorld.GRASS_LIGHT)
		# Little grass tongues over the rock lip.
		var teeth := 7
		for i in teeth:
			var tx := left + iw * (0.10 + 0.80 * float(i) / float(teeth - 1))
			var ty := grass_top + maxf(2.0, d * 0.08)
			draw_colored_polygon(PackedVector2Array([
				Vector2(tx - 4.0 * k, ty - 3.0 * k),
				Vector2(tx, ty + maxf(3.0, 5.0 * k)),
				Vector2(tx + 4.0 * k, ty - 3.0 * k),
			]), body)

		# Small platform tufts / wildflowers.
		for i in 3:
			var fx := c.x - iw * 0.26 + iw * 0.26 * float(i)
			var fy := grass_top - maxf(3.0, d * 0.03)
			draw_line(Vector2(fx, fy), Vector2(fx - 2.0 * k, fy - 4.0 * k),
				Color("2F6B3B"), maxf(1.0, 1.2 * k), true)
			if i == 1:
				draw_circle(Vector2(fx, fy - 5.0 * k), maxf(1.5, 2.0 * k),
					Color("FFE08A"))

	func _bridge(a: Dictionary, b: Dictionary) -> void:
		var ca: Vector2 = a["center"]
		var cb: Vector2 = b["center"]
		var da: float = float(a["node_d"])
		var db: float = float(b["node_d"])
		var ya := ca.y + da * 0.26
		var yb := cb.y + db * 0.26
		var start := Vector2(ca.x + float(a["island_w"]) * 0.5 - 7.0, ya)
		var end := Vector2(cb.x - float(b["island_w"]) * 0.5 + 7.0, yb)
		if end.x <= start.x + 10.0:
			return
		var span := end.x - start.x
		var sag := clampf(span * 0.040, 5.0, 24.0)
		var ctrl := Vector2((start.x + end.x) * 0.5, maxf(start.y, end.y) + sag)
		var pts := PackedVector2Array()
		for i in 15:
			var t := float(i) / 14.0
			pts.append(_q(start, ctrl, end, t))

		# Shadow on the water/grass behind.
		var shadow := PackedVector2Array()
		for p in pts:
			shadow.append(p + Vector2(0, 5.0 * k))
		draw_polyline(shadow, Color(0.05, 0.18, 0.12, 0.18),
			maxf(6.0, 9.0 * k), true)

		# Rope handrails with a deeper sag than the deck.
		var rail_ctrl := ctrl + Vector2(0, 12.0 * k)
		var rail := PackedVector2Array()
		for i in 15:
			var t := float(i) / 14.0
			rail.append(_q(start + Vector2(0, -20.0 * k), rail_ctrl, end + Vector2(0, -20.0 * k), t))
		draw_polyline(rail, Color("A77C48"), maxf(1.4, 2.0 * k), true)
		var rail2 := PackedVector2Array()
		for p in rail:
			rail2.append(p + Vector2(0, 2.0 * k))
		draw_polyline(rail2, Color("6E4A2A", 0.55), maxf(1.0, 1.2 * k), true)

		# Deck body and planks.
		draw_polyline(pts, Color("5B3A22"), maxf(8.0, 10.0 * k), true)
		draw_polyline(pts, Color("A97445"), maxf(5.0, 7.0 * k), true)
		var step := maxf(9.0, 13.0 * k)
		var walked := 0.0
		var next_at := step * 0.5
		var plank_index := 0
		for i in pts.size() - 1:
			var p0 := pts[i]
			var p1 := pts[i + 1]
			var seg := p0.distance_to(p1)
			if seg < 0.01:
				continue
			var dir := (p1 - p0).normalized()
			var nrm := Vector2(-dir.y, dir.x)
			while next_at <= walked + seg:
				var t := (next_at - walked) / seg
				var p := p0.lerp(p1, t)
				var half := maxf(3.2, 4.4 * k)
				var wood := Color("C08A55") if plank_index % 3 != 0 else Color("B27A47")
				draw_line(p - nrm * half, p + nrm * half, wood,
					maxf(2.2, 3.2 * k), true)
				draw_line(p - nrm * half + Vector2(0, 1.0 * k),
					p + nrm * half + Vector2(0, 1.0 * k),
					Color(0.35, 0.22, 0.12, 0.35), maxf(1.0, 1.3 * k), true)
				# Hanger from deck to the near rail.
				draw_line(p, p + Vector2(0, -19.0 * k),
					Color("A77C48", 0.85), maxf(1.0, 1.3 * k), true)
				next_at += step
				plank_index += 1
			walked += seg

		# End posts with gold caps.
		for endp in [start, end]:
			var top: Vector2 = endp + Vector2(0, -25.0 * k)
			draw_line(endp + Vector2(0, 4.0 * k), top, Color("6E4A2A"),
				maxf(3.0, 4.0 * k), true)
			draw_line(endp + Vector2(-1.0 * k, 4.0 * k), top + Vector2(-1.0 * k, 0),
				Color("B88750"), maxf(1.4, 2.0 * k), true)
			draw_circle(top + Vector2(0, -2.0 * k), maxf(2.4, 3.0 * k), SessionSelectWorld.GOLD)
			draw_circle(top + Vector2(-0.7 * k, -2.7 * k), maxf(1.0, 1.3 * k),
				Color("FFE9A8"))
			# Knot / rope wrap.
			draw_line(top + Vector2(-3.0 * k, 3.0 * k), top + Vector2(3.0 * k, 5.0 * k),
				Color("D5B57C"), maxf(1.0, 1.6 * k), true)

	func _q(a: Vector2, c: Vector2, b: Vector2, t: float) -> Vector2:
		return a.lerp(c, t).lerp(c.lerp(b, t), t)

	func _ellipse(c: Vector2, rx: float, ry: float, col: Color) -> void:
		var pts := PackedVector2Array()
		for i in 24:
			var a := TAU * float(i) / 23.0
			pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
		draw_colored_polygon(pts, col)

class _StopPad extends Control:
	var state: String = "open"
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 6.0:
			return
		var top: Color = ThemeFactory.COLORS.get("white", Color.WHITE) as Color
		var edge: Color = ThemeFactory.COLORS.get("blue_300", Color("#7FBCEB")) as Color
		var glow := Color(0, 0, 0, 0.05)
		match state:
			"complete":
				top = Color(ThemeFactory.COLORS.get("success_100", Color("#DCF8E4"))).lerp(Color.WHITE, 0.35)
				edge = Color(ThemeFactory.COLORS.get("success_700", Color("#1C7A34")), 0.55)
				glow = Color(ThemeFactory.COLORS.get("success_500", Color("#39C463")), 0.12)
			"next":
				top = Color(ThemeFactory.COLORS.get("amber_100", Color("#FFF2DE"))).lerp(Color.WHITE, 0.25)
				edge = Color(ThemeFactory.COLORS.get("amber_500", Color("#F2A33C")), 0.70)
				glow = Color(ThemeFactory.COLORS.get("amber_500", Color("#F2A33C")), 0.16)
			"open":
				top = Color(ThemeFactory.COLORS.get("blue_50", Color("#EDF6FE")))
				edge = Color(ThemeFactory.COLORS.get("blue_400", Color("#57A3EE")), 0.55)
				glow = Color(ThemeFactory.COLORS.get("blue_500", Color("#2E86DE")), 0.10)
			_:
				top = ThemeFactory.COLORS.get("off_white", Color("#F7F9FC"))
				edge = Color(ThemeFactory.COLORS.get("text_muted", Color("#6F86A0")), 0.45)
				glow = Color(0, 0, 0, 0.04)
		draw_colored_polygon(PackedVector2Array([
			Vector2(w * 0.06, h * 0.78), Vector2(w * 0.94, h * 0.78), Vector2(w * 0.76, h * 0.16), Vector2(w * 0.24, h * 0.16)
		]), glow)
		var slab := PackedVector2Array([
			Vector2(w * 0.08, h * 0.74), Vector2(w * 0.92, h * 0.74), Vector2(w * 0.78, h * 0.22), Vector2(w * 0.22, h * 0.22)
		])
		draw_colored_polygon(slab, top)
		draw_polyline(PackedVector2Array([slab[0], slab[1], slab[2], slab[3], slab[0]]), edge, maxf(1.0, 1.6 * k), true)
		draw_colored_polygon(PackedVector2Array([
			Vector2(w * 0.28, h * 0.34), Vector2(w * 0.72, h * 0.34), Vector2(w * 0.68, h * 0.46), Vector2(w * 0.32, h * 0.46)
		]), Color(1, 1, 1, 0.22 if state != "locked" else 0.10))


class _LevelNode extends Control:
	var state: String = "open"
	var number: int = 1
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 8.0:
			return
		var c: Vector2 = size * 0.5
		var r: float = d * 0.5 - 3.0
		var fill: Color = BLUE
		var rim: Color = GOLD_DEEP
		var ink: Color = Color.WHITE
		match state:
			"complete":
				fill = GREEN
				rim = GOLD_DEEP
			"next":
				fill = BLUE
				rim = GOLD_DEEP
			"open":
				fill = Color("3B9AE0")
				rim = Color("B97A1A")
			_:
				fill = Color("D9D8CB")
				rim = Color("8E928A")
				ink = Color("6C7776")

		# A warm halo marks the one current destination.
		if state == "next":
			draw_circle(c, r + maxf(7.0, 9.0 * k), Color(GOLD, 0.10))
			draw_circle(c, r + maxf(4.0, 5.0 * k), Color(GOLD, 0.18))

		draw_circle(c + Vector2(0, 4.0 * k), r + maxf(3.0, 4.0 * k),
			Color(0.04, 0.15, 0.22, 0.20))
		# Gold ring, state rim, face.
		draw_circle(c, r + maxf(3.0, 4.0 * k), GOLD)
		draw_circle(c, r + maxf(1.0, 1.6 * k), GOLD_LIGHT)
		draw_circle(c, r, fill)
		draw_arc(c, r - maxf(1.0, 1.6 * k), 0, TAU, 64,
			Color(rim, 0.55), maxf(1.2, 1.8 * k), true)
		# Glass highlight.
		draw_arc(c, r * 0.82, deg_to_rad(205), deg_to_rad(292), 28,
			Color(1, 1, 1, 0.25 if state != "locked" else 0.35),
			maxf(1.4, d * 0.04), true)

		if state == "complete":
			_check(c + Vector2(0, -r * 0.02), r * 0.44, Color(1, 1, 1, 0.95))
			draw_circle(c + Vector2(-r * 0.46, -r * 0.44), maxf(2.0, r * 0.10),
				Color(1, 1, 1, 0.22))
		elif state == "locked":
			_lock(c + Vector2(0, r * 0.03), r * 0.42, ink)
		else:
			var f := ThemeFactory.font(&"black")
			var fs: int = int(r * (1.00 if number < 10 else 0.82))
			var ty: float = c.y + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
			draw_string(f, Vector2(c.x - r, ty), str(number),
				HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs, ink)
			draw_circle(c + Vector2(-r * 0.42, -r * 0.48), maxf(1.5, r * 0.07),
				Color(1, 1, 1, 0.20))
			if state == "next":
				var br := r * 0.31
				var bc := c + Vector2(r * 0.68, r * 0.67)
				draw_circle(bc + Vector2(0, 2.0 * k), br, Color(0.05, 0.16, 0.24, 0.22))
				draw_circle(bc, br, GOLD)
				draw_circle(bc, br * 0.82, GOLD_LIGHT)
				draw_colored_polygon(PackedVector2Array([
					bc + Vector2(-br * 0.22, -br * 0.40),
					bc + Vector2(-br * 0.22, br * 0.40),
					bc + Vector2(br * 0.52, 0.0),
				]), NAVY)
		# Two leaves tucked under the disc.
		if state != "locked":
			for side in [-1.0, 1.0]:
				var base := c + Vector2(side * r * 0.42, r * 0.94)
				draw_colored_polygon(PackedVector2Array([
					base, base + Vector2(side * r * 0.28, r * 0.02),
					base + Vector2(side * r * 0.36, r * 0.22),
					base + Vector2(side * r * 0.05, r * 0.20),
				]), Color(GREEN_DEEP, 0.55))

	func _check(c: Vector2, s: float, col: Color) -> void:
		var w: float = maxf(2.6, s * 0.36)
		draw_polyline(PackedVector2Array([
			c + Vector2(-s, 0.0), c + Vector2(-s * 0.28, s * 0.72),
			c + Vector2(s, -s * 0.78),
		]), Color(0.05, 0.22, 0.12, 0.20), w + maxf(2.0, 3.0 * k), true)
		draw_polyline(PackedVector2Array([
			c + Vector2(-s, 0.0), c + Vector2(-s * 0.28, s * 0.72),
			c + Vector2(s, -s * 0.78),
		]), col, w, true)

	func _lock(c: Vector2, s: float, col: Color) -> void:
		var w: float = maxf(2.0, s * 0.24)
		var body := Rect2(c + Vector2(-s * 0.62, -s * 0.02),
			Vector2(s * 1.24, s * 0.92))
		draw_rect(body, col, false, w)
		draw_arc(c + Vector2(0.0, -s * 0.02), s * 0.42, PI, TAU, 20, col, w, true)
		draw_circle(c + Vector2(0, s * 0.40), maxf(1.2, s * 0.10), col)

class _PlateArt extends Control:
	var state: String = "open"
	var mode: String = "track"
	var k: float = 1.0
	var hanger: float = 0.0
	var tab_w: float = 120.0
	var tab_h: float = 20.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		var locked := state == "locked"
		var accent := GREEN if state == "complete" else (BLUE if state != "locked" else Color("6E7A70"))
		var paper := PARCHMENT if not locked else LOCKED_CREAM
		var rim := GOLD_DEEP if not locked else Color("969B8F")
		var radius := int(maxf(12.0, 17.0 * k))

		# Cast shadow and the parchment board.
		var shadow := StyleBoxFlat.new()
		shadow.bg_color = Color(0.04, 0.14, 0.20, 0.26)
		shadow.set_corner_radius_all(radius)
		shadow.shadow_color = Color(0.04, 0.13, 0.18, 0.30)
		shadow.shadow_size = int(maxf(7.0, 12.0 * k))
		shadow.shadow_offset = Vector2(0, 5.0 * k)
		draw_style_box(shadow, Rect2(2.0, 3.0, w - 4.0, h - 4.0))

		var body := StyleBoxFlat.new()
		body.bg_color = paper
		body.set_corner_radius_all(radius)
		body.border_width_left = 3
		body.border_width_right = 3
		body.border_width_top = 3
		body.border_width_bottom = 3
		body.border_color = Color(rim, 0.98)
		draw_style_box(body, Rect2(Vector2.ZERO, Vector2(w, h)))

		# Inner bevel and a soft cream top-light.
		var inner := StyleBoxFlat.new()
		inner.bg_color = Color(0, 0, 0, 0)
		inner.border_width_left = 1
		inner.border_width_right = 1
		inner.border_width_top = 1
		inner.border_width_bottom = 1
		inner.border_color = Color("FFF7DD", 0.92) if not locked else Color("F5F1DF", 0.7)
		inner.set_corner_radius_all(maxi(6, radius - 5))
		draw_style_box(inner, Rect2(5.0, 5.0, w - 10.0, h - 10.0))
		draw_rect(Rect2(9.0, 8.0, w - 18.0, maxf(8.0, h * 0.14)),
			Color(1, 1, 1, 0.12 if not locked else 0.06))

		# Parchment grain / vignette at the foot of the card.
		draw_rect(Rect2(6.0, h - maxf(12.0, h * 0.16), w - 12.0, maxf(6.0, h * 0.14)),
			Color(0.58, 0.42, 0.18, 0.055 if not locked else 0.03))

		# A quiet gold divider takes up the breathing space above the action.
		if not locked and h > 120.0:
			var dy := h * 0.755
			var half := minf(w * 0.20, 86.0 * k)
			draw_line(Vector2(w * 0.5 - half, dy), Vector2(w * 0.5 + half, dy),
				Color(GOLD, 0.38), maxf(1.0, 1.3 * k), true)
			draw_circle(Vector2(w * 0.5, dy), maxf(1.5, 2.2 * k), Color(GOLD, 0.55))
			draw_circle(Vector2(w * 0.5 - half, dy), maxf(1.0, 1.4 * k), Color(GOLD, 0.45))
			draw_circle(Vector2(w * 0.5 + half, dy), maxf(1.0, 1.4 * k), Color(GOLD, 0.45))

		# Corner leaf flourishes.
		_corner_leaf(Vector2(12.0, 12.0), 1.0, locked)
		_corner_leaf(Vector2(w - 12.0, 12.0), -1.0, locked)
		# Gold studs.
		for p in [Vector2(7.0, h - 8.0), Vector2(w - 7.0, h - 8.0)]:
			draw_circle(p, maxf(1.4, 1.8 * k), Color(rim, 0.85))

		# Hanger / tab (the LEVEL ribbon).
		if mode == "track":
			var tw := minf(tab_w, w - 20.0)
			var th := minf(tab_h + 2.0, h * 0.20)
			var x := (w - tw) * 0.5
			var notch := minf(9.0, th * 0.30)
			var ribbon := PackedVector2Array([
				Vector2(x, 1.0), Vector2(x + tw, 1.0),
				Vector2(x + tw - notch, th * 0.55),
				Vector2(x + tw, th), Vector2(x, th),
				Vector2(x + notch, th * 0.55),
			])
			var ribbon_shadow := PackedVector2Array()
			for p in ribbon:
				ribbon_shadow.append(p + Vector2(0, 2.0 * k))
			draw_colored_polygon(ribbon_shadow, Color(0.05, 0.13, 0.20, 0.18))
			draw_colored_polygon(ribbon, accent)
			var edge := PackedVector2Array()
			for p in ribbon:
				edge.append(p)
			edge.append(ribbon[0])
			draw_polyline(edge, Color(rim, 0.95), maxf(1.2, 1.6 * k), true)
			draw_line(Vector2(x + notch + 2.0, 3.0 * k),
				Vector2(x + tw - notch - 2.0, 3.0 * k),
				Color(1, 1, 1, 0.22), maxf(1.0, 1.4 * k), true)
		elif hanger > 1.0:
			var stem := Color(accent, 0.45)
			draw_line(Vector2(w * 0.5, -hanger), Vector2(w * 0.5, 8.0),
				stem, maxf(2.0, 2.4 * k), true)

	func _corner_leaf(c: Vector2, side: float, locked: bool) -> void:
		var s := maxf(4.0, 6.0 * k)
		var col := Color("5E9E55") if not locked else Color("8B9489")
		var tips := [
			c + Vector2(side * s * 1.9, s * 0.35),
			c + Vector2(side * s * 1.4, -s * 0.55),
		]
		for i in 2:
			var tip: Vector2 = tips[i]
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(side * s * 0.35, s * 0.10),
				c + Vector2(side * s * 0.95, s * (0.65 - 0.45 * float(i))),
				tip,
				c + Vector2(side * s * 0.70, s * (-0.10 + 0.25 * float(i))),
			]), Color(col, 0.90))
			draw_line(c, tip, Color(col.darkened(0.25), 0.85),
				maxf(1.0, 1.1 * k), true)
		draw_circle(c, maxf(1.0, s * 0.22), Color(GOLD, 0.9))


class _ActionChip extends Control:
	var state: String = "open"
	var k: float = 1.0
	var text: String = ""

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 10.0 or h < 10.0 or text.strip_edges().is_empty():
			return
		var bg: Color = BLUE
		var bg2: Color = BLUE_DEEP
		var fg: Color = Color.WHITE
		var border: Color = BLUE_DEEP
		match state:
			"complete":
				bg = GREEN
				bg2 = GREEN_DEEP
				fg = Color.WHITE
				border = GREEN_DEEP
			"next":
				bg = GOLD_LIGHT
				bg2 = GOLD
				fg = NAVY
				border = GOLD_DEEP
			"open":
				bg = Color("5DBAFF")
				bg2 = BLUE
				fg = Color.WHITE
				border = BLUE_DEEP
			_:
				bg = Color("D5D7CC")
				bg2 = Color("BCBFB2")
				fg = Color("4B5652")
				border = Color("93998F")

		var radius := int(h * 0.50)
		var shadow := StyleBoxFlat.new()
		shadow.bg_color = Color(0.05, 0.14, 0.18, 0.22)
		shadow.set_corner_radius_all(radius)
		draw_style_box(shadow, Rect2(0, 2.0 * k, w, h))

		var pill := StyleBoxFlat.new()
		pill.bg_color = bg
		pill.set_corner_radius_all(radius)
		pill.border_width_left = 2
		pill.border_width_right = 2
		pill.border_width_top = 2
		pill.border_width_bottom = 2
		pill.border_color = border
		pill.shadow_color = Color(0.05, 0.14, 0.18, 0.16)
		pill.shadow_size = int(maxf(2.0, 4.0 * k))
		pill.shadow_offset = Vector2(0, 2.0 * k)
		draw_style_box(pill, Rect2(Vector2.ZERO, Vector2(w, h)))

		# Simple top-lit bevel.
		var shine := StyleBoxFlat.new()
		shine.bg_color = Color(0, 0, 0, 0)
		shine.border_width_left = 1
		shine.border_width_right = 1
		shine.border_width_top = 1
		shine.border_width_bottom = 1
		shine.border_color = Color(1, 1, 1, 0.35)
		shine.set_corner_radius_all(maxi(4, radius - 3))
		draw_style_box(shine, Rect2(3.0, 2.0 * k, w - 6.0, h - 4.0 * k))
		draw_colored_polygon(PackedVector2Array([
			Vector2(w * 0.10, 3.0 * k), Vector2(w * 0.90, 3.0 * k),
			Vector2(w * 0.84, h * 0.38), Vector2(w * 0.16, h * 0.38),
		]), Color(1, 1, 1, 0.10))

		# Leading icon: a check for completion, a play wedge for actions.
		var icon_c := Vector2(h * 0.52, h * 0.50)
		var icon_s := h * 0.22
		match state:
			"complete":
				draw_polyline(PackedVector2Array([
					icon_c + Vector2(-icon_s, 0), icon_c + Vector2(-icon_s * 0.25, icon_s * 0.72),
					icon_c + Vector2(icon_s, -icon_s * 0.72),
				]), fg, maxf(2.0, h * 0.085), true)
			"next", "open":
				draw_colored_polygon(PackedVector2Array([
					icon_c + Vector2(-icon_s * 0.45, -icon_s * 0.85),
					icon_c + Vector2(-icon_s * 0.45, icon_s * 0.85),
					icon_c + Vector2(icon_s * 1.0, 0),
				]), fg)

		var f := ThemeFactory.font(&"black")
		var fs: int = int(clampf(h * 0.48 * TextScale.factor(), 8.0, 19.0))
		var display := text.to_upper()
		var inner_w := w - h * 1.25
		var tw := f.get_string_size(display, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		while fs > 8 and tw > inner_w:
			fs -= 1
			tw = f.get_string_size(display, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var tx := h * 0.80 + (w - h * 1.05 - tw) * 0.5
		var ty := h * 0.5 + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
		draw_string(f, Vector2(tx, ty), display, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, fg)

		if state == "complete":
			# Restrained leafy ticks at the ends of the completed badge.
			for side in [-1.0, 1.0]:
				var c := Vector2((w - 8.0) if side > 0 else 8.0, h * 0.5)
				var tip := c + Vector2(side * 8.0 * k, -3.0 * k)
				draw_colored_polygon(PackedVector2Array([
					c, c + Vector2(0, 4.0 * k), tip,
					c + Vector2(side * 2.0 * k, -4.0 * k),
				]), Color(GREEN_LIGHT, 0.85))
		elif state == "next":
			for i in 3:
				var a := -0.9 + float(i) * 0.9
				var p := Vector2(w - 14.0 * k, h * 0.5) + Vector2.from_angle(a) * 9.0 * k
				draw_circle(p, maxf(0.8, 1.3 * k), Color("FFF0B8", 0.8))

# ------------------------------------------------------------------- handlers

## The sentence a locked level shows. It distinguishes the two real reasons a
## session is closed: the whole law is still gated, or the previous session in
## the same law is unfinished. Both are read from `GameState`; neither is
## guessed from the card's visual state.
func _locked_message(session_no: int) -> String:
	var law_id := ContentDB.law_for_session(session_no)
	if not GameState.is_law_unlocked(law_id):
		var idx: int = -1
		for i in ContentDB.LAWS.size():
			if str(ContentDB.LAWS[i].id) == law_id:
				idx = i
				break
		if idx > 0:
			var required: Array = ContentDB.required_sessions_for_law(
				str(ContentDB.LAWS[idx - 1].id))
			var done: int = 0
			for s in required:
				if GameState.is_session_complete(int(s)):
					done += 1
			if not required.is_empty():
				return Localization.tf3("unlock_needs_sessions",
					required.size(), done, required.size())
		return Localization.t("unlock_rule")
	# The law is open, so the blocker is the previous session of this law.
	return Localization.tf("session_locked_hint", [maxi(1, session_no - 1)])

func _on_back_pressed() -> void:
	if _going_back or _traveling:
		return
	_going_back = true
	AudioManager.sfx("back")
	if _back != null and is_instance_valid(_back):
		_back.disabled = true
	Router.go_back("slide")


func _on_level_pressed(session_no: int, card: Button) -> void:
	if _traveling:
		return
	if not GameState.is_session_unlocked(session_no):
		AudioManager.sfx("lock")
		Motion.shake(card, 6.0, 0.28)
		# A locked tap used to shake and play a sound and then say NOTHING. That
		# is the empty feedback a learner reads as a broken control. The compact
		# notice names the actual predecessor (or the previous law's remaining
		# sessions when the whole law is still closed).
		Popups.locked_notice(_locked_message(session_no), _k())
		return
	if not ContentDB.session_has_content(session_no):
		AudioManager.sfx("error")
		Motion.shake(card, 6.0, 0.28)
		Popups.toast(Localization.t("session_content_pending"))
		return
	AudioManager.sfx("select")
	_traveling = true
	Motion.card_select(card)
	await get_tree().create_timer(0.16).timeout
	if not is_inside_tree():
		return
	Router.goto("%s?law=%s&session=%d" % [Router.CHOICES_PATH, law_id, session_no], "scale")
