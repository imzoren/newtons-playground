extends Control

## NEWTON'S PLAYGROUND - the boot intro.
##
## =========================================================================
## WHAT THIS IS
## =========================================================================
##
## A six-second, 2.5D science-adventure opening built from the reference's
## composition rather than from the reference image:
##
##   upper-left   a night branch and leaves leaning into frame
##   left         a brass telescope on its tripod over a small book stack
##   centre       Newton on a glowing medallion, golden orbits around him
##   upper-right  the F = ma chalkboard
##   lower-right  Motion / Force / Energy volumes
##   title        "Newton's Playground" over a gold ribbon and tagline
##   bottom       the atom loading rail and the Skip Intro plate
##
## Every environment element is vector-drawn (see `splash_backdrop.gd`,
## `splash_decor.gd`, `splash_halo.gd`), and Newton is the project's existing
## transparent mascot at its native aspect, so nothing is stretched, replaced
## or cropped. No new art, audio, shader or dependency is introduced.
##
## =========================================================================
## THE SEQUENCE
## =========================================================================
##
##   phase 1  the sky, stars and props are revealed under a lifting veil
##   phase 2  the halo draws on, Newton settles in with one soft overshoot
##   phase 3  the title rises, the gold word catches a light sweep, tagline
##   phase 4  the atom rail runs while the scene fades, then the unchanged
##            branded LoadingGate hands over to `opening.tscn`
##
## The rail never claims a percentage: the intro is not downloading anything,
## so it is a transition ornament, not fake progress.
##
## =========================================================================
## BEHAVIOUR
## =========================================================================
##
## * Skip Intro is available immediately and does the same fade as the natural
##   end. Both paths go through one `_advanced` latch, so a tap and the timer
##   can never navigate twice.
## * The auto-advance is a tween on this node. `_exit_tree` kills it, so a
##   splash that is freed by a harness or a navigation cannot fire later.
## * The intro only exists as the project's main scene. No other screen routes
##   back to it, so moving between game screens never replays it.
## * All looping decoration is gated by `Quality.should_animate`, and the
##   entrance is a tween, so LOW quality keeps the same composition with less
##   per-frame work rather than a different intro.
##
## The hand-off itself is unchanged: LoadingGate -> the existing Opening
## title screen, with its music, START flow and navigation left untouched.

const MASCOT_PATH := "res://assets/branding/mascot/mascot_user_transparent.png"
const OPENING_PATH := "res://scenes/opening/opening.tscn"
## The mascot art is 500 x 500; the value is explicit so the sprite can never
## be squashed even if the source is replaced later.
const MASCOT_ASPECT := 1.0

const GOLD := Color("FFC247")
const CREAM := Color("FFF9E9")
const NAVY := Color("102F46")
const NAVY_DEEP := Color("081B29")

var _backdrop: SplashBackdrop
var _decor: SplashDecor
var _halo: SplashHalo
var _mascot: TextureRect
var _apple: AppleGlow
var _title_a: Label
var _title_b: Label
var _title_a_shadow: Label
var _title_b_shadow: Label
var _ribbon: GoldRibbon
var _tagline: Label
var _shine: ShineSweep
var _loader: SplashLoader
var _skip: Button
var _veil: ColorRect

var _intro_tween: Tween
var _fx_tween: Tween
var _finish_tween: Tween
var _advanced: bool = false
var _entrance_done: bool = false
var _portrait: bool = false
var _t: float = 0.0
var _mascot_home := Vector2.ZERO
var _mascot_h: float = 1.0

var _name_a: String = "Newton's"
var _name_b: String = "Playground"
var _tagline_text: String = ""


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	# The intro takes the whole frame. STOP is deliberate: a tap anywhere that
	# is not the Skip plate should not fall through to anything.
	mouse_filter = Control.MOUSE_FILTER_STOP
	_split_title()
	_build()
	_layout()
	resized.connect(_on_resized)
	_animate_in()
	set_process(true)


func _exit_tree() -> void:
	_intro_tween = _kill(_intro_tween)
	_fx_tween = _kill(_fx_tween)
	_finish_tween = _kill(_finish_tween)


func _kill(tween: Tween) -> Tween:
	if tween != null and tween.is_valid():
		tween.kill()
	return null


func _on_resized() -> void:
	_layout()
	if _entrance_done and is_instance_valid(_mascot):
		_mascot_home = _mascot.position
		_mascot_h = _mascot.size.y


## "Newton's Playground" -> the two display lines, from the same localised app
## name the rest of the app uses. A language without a space falls back to a
## single line on the second row.
func _split_title() -> void:
	var full: String = Localization.t("app_name")
	var parts: PackedStringArray = full.rsplit(" ", true, 1)
	if parts.size() == 2 and parts[0].strip_edges() != "" \
			and parts[1].strip_edges() != "":
		_name_a = parts[0].strip_edges()
		_name_b = parts[1].strip_edges()
	else:
		_name_a = full
		_name_b = ""
	_tagline_text = _tagline_string()


func _tagline_string() -> String:
	var raw: String = Localization.t("tagline")
	var pieces: Array[String] = []
	for part in raw.split(".", false):
		var p: String = part.strip_edges()
		if p != "":
			pieces.append(p)
	if pieces.size() < 2:
		return raw
	return "  \u2022  ".join(PackedStringArray(pieces))


# ------------------------------------------------------------------ build

func _build() -> void:
	# Layer order matters: environment, props, halo, Newton, his apple light,
	# type, shine, rail, controls, veil.
	_backdrop = SplashBackdrop.new()
	_backdrop.name = "NightScience"
	add_child(_backdrop)

	_decor = SplashDecor.new()
	_decor.name = "NightLabDecor"
	add_child(_decor)

	_halo = SplashHalo.new()
	_halo.name = "NewtonHalo"
	add_child(_halo)

	_mascot = TextureRect.new()
	_mascot.name = "Newton"
	_mascot.texture = load(MASCOT_PATH) as Texture2D
	_mascot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mascot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_mascot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_mascot)

	_apple = AppleGlow.new()
	_apple.name = "AppleGlow"
	add_child(_apple)

	# Title: a deep cast shadow under a soft-white line and a gold line.
	_title_a_shadow = _display_label(_name_a, Color("03101A"),
		Color("03101A"))
	_title_b_shadow = _display_label(_name_b, Color("03101A"),
		Color("03101A"))
	_title_a = _display_label(_name_a, CREAM, NAVY_DEEP)
	_title_b = _display_label(_name_b, GOLD, NAVY_DEEP)
	for label in [_title_a_shadow, _title_b_shadow, _title_a, _title_b]:
		add_child(label)

	_ribbon = GoldRibbon.new()
	_ribbon.name = "TitleRibbon"
	_ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ribbon)

	_tagline = Label.new()
	_tagline.name = "Tagline"
	_tagline.text = _tagline_text
	_tagline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tagline.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_tagline.add_theme_font_override("font", ThemeFactory.font(&"black"))
	_tagline.add_theme_color_override("font_color", NAVY)
	_tagline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_tagline)

	_shine = ShineSweep.new()
	_shine.name = "TitleShine"
	_shine.visible = false
	add_child(_shine)

	_loader = SplashLoader.new()
	_loader.name = "AtomLoader"
	_loader.set_base_text(Localization.t("intro_loading"))
	add_child(_loader)

	_skip = _build_skip()
	add_child(_skip)

	_veil = ColorRect.new()
	_veil.name = "Veil"
	_veil.color = Color(0.0, 0.0, 0.0, 1.0)
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_veil)


func _display_label(text: String, fill: Color, outline: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_override("font", ThemeFactory.font(&"black"))
	label.add_theme_color_override("font_color", fill)
	label.add_theme_color_override("font_outline_color", outline)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _build_skip() -> Button:
	var button := Button.new()
	button.name = "SkipIntro"
	button.text = Localization.t("intro_skip")
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	button.add_theme_color_override("font_color", CREAM)
	button.add_theme_color_override("font_color_hover", Color.WHITE)
	button.add_theme_color_override("font_color_pressed", Color("FFE7A8"))
	button.add_theme_color_override("font_focus_color", Color.WHITE)
	button.add_theme_stylebox_override("normal",
		_skip_style(Color(NAVY, 0.90), Color("C9973F"), 1.4, 3.0))
	button.add_theme_stylebox_override("hover",
		_skip_style(Color("1D506C", 0.96), GOLD, 1.8, 5.0))
	button.add_theme_stylebox_override("pressed",
		_skip_style(Color("0A2233", 0.98), GOLD, 1.8, 1.0))
	button.add_theme_stylebox_override("focus",
		_skip_style(Color("1D506C", 0.96), Color("75DDF5"), 2.0, 5.0))
	button.pressed.connect(_on_skip)
	button.modulate.a = 0.0
	Motion.make_interactive(button, 0.95, 1.04)
	return button


func _skip_style(base: Color, edge: Color, edge_width: float,
		shadow: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = base
	sb.set_corner_radius_all(20)
	sb.border_width_left = int(ceil(edge_width))
	sb.border_width_right = int(ceil(edge_width))
	sb.border_width_top = int(ceil(edge_width))
	sb.border_width_bottom = int(ceil(edge_width))
	sb.border_color = edge
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 9.0
	sb.content_margin_bottom = 9.0
	sb.shadow_size = int(round(shadow))
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.34)
	sb.shadow_offset = Vector2(0.0, 2.0)
	return sb


# ------------------------------------------------------------------ layout

func _layout() -> void:
	if not is_instance_valid(_mascot) or size.x < 80.0 or size.y < 80.0:
		return
	var w: float = size.x
	var h: float = size.y
	_portrait = h > w * 1.10
	var basis: float = w if _portrait else h
	_decor.portrait = _portrait
	# `_ready` in the decor can run its first draw before this flag is set, so
	# ask for a redraw explicitly rather than relying on a later resize.
	_decor.queue_redraw()

	# ---- title ---------------------------------------------------------
	var font: Font = ThemeFactory.font(&"black")
	var max_title_w: float = w * (0.84 if _portrait else 0.62)
	var fs_a: int = int(clampf(
		w * 0.102 if _portrait else h * 0.082, 20.0, 160.0))
	var fs_b: int = int(clampf(
		w * 0.146 if _portrait else h * 0.118, 26.0, 210.0))
	fs_a = _fit_font(font, _name_a, max_title_w, fs_a, 18)
	fs_b = _fit_font(font, _name_b, max_title_w, fs_b, 22)
	var a_h: float = float(fs_a) * 1.16
	var b_h: float = float(fs_b) * 1.16
	var a_y: float = h * (0.075 if _portrait else 0.020)
	var b_y: float = a_y + a_h * 0.90
	var box_w: float = minf(w * 0.96, max_title_w * 1.30)
	var box_x: float = (w - box_w) * 0.5
	var out_a: int = int(clampf(float(fs_a) * 0.085, 2.0, 13.0))
	var out_b: int = int(clampf(float(fs_b) * 0.085, 2.0, 15.0))
	_place_title(_title_a, _title_a_shadow, fs_a, out_a,
		Rect2(box_x, a_y, box_w, a_h))
	_place_title(_title_b, _title_b_shadow, fs_b, out_b,
		Rect2(box_x, b_y, box_w, b_h))

	# ---- gold tagline ribbon ------------------------------------------
	var tag_font: Font = ThemeFactory.font(&"semibold")
	var max_ribbon_w: float = w * (0.86 if _portrait else 0.52)
	var min_ribbon_w: float = w * (0.62 if _portrait else 0.34)
	# The learner's text size is part of this fit; the loop below shrinks the
	# tagline again if the bigger type would overrun the ribbon.
	var tag_fs: int = int(clampf(basis * 0.024 * TextScale.factor(), 10.0, 34.0))
	var pad: float = maxf(22.0, float(tag_fs) * 2.2)
	var text_w: float = tag_font.get_string_size(_tagline_text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, tag_fs).x
	while tag_fs > 9 and text_w + pad * 2.0 > max_ribbon_w:
		tag_fs -= 1
		text_w = tag_font.get_string_size(_tagline_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, tag_fs).x
	var ribbon_w: float = clampf(text_w + pad * 2.0,
		minf(min_ribbon_w, max_ribbon_w), max_ribbon_w)
	var ribbon_h: float = maxf(26.0, float(tag_fs) * 2.10)
	var ribbon_y: float = b_y + b_h + basis * 0.004
	var ribbon_x: float = (w - ribbon_w) * 0.5
	_ribbon.position = Vector2(ribbon_x, ribbon_y)
	_ribbon.size = Vector2(ribbon_w, ribbon_h)
	_ribbon.queue_redraw()
	_tagline.position = _ribbon.position
	_tagline.size = _ribbon.size
	TextScale.apply_fitted(_tagline, tag_fs)

	# ---- Newton, his halo and the apple light -------------------------
	var loader_h: float = clampf(h * 0.050, 24.0, 54.0)
	var loader_y: float = h - loader_h - maxf(8.0, h * 0.014)
	var ribbon_bottom: float = ribbon_y + ribbon_h
	var m_top: float
	var m_h: float
	if _portrait:
		m_h = minf(w * 0.62, h * 0.40)
		m_top = maxf(ribbon_bottom + h * 0.014, h * 0.440)
		var lowest: float = loader_y - h * 0.020
		if m_top + m_h > lowest:
			m_h = maxf(120.0, lowest - m_top)
	else:
		m_h = h * 0.575
		m_top = maxf(ribbon_bottom + h * 0.006, h * 0.315)
		var lowest: float = loader_y - h * 0.012
		if m_top + m_h > lowest:
			m_h = maxf(140.0, lowest - m_top)
	var m_w: float = m_h * MASCOT_ASPECT
	_mascot.size = Vector2(m_w, m_h)
	_mascot.position = Vector2((w - m_w) * 0.5, m_top)
	_mascot.pivot_offset = Vector2(m_w * 0.5, m_h)
	_mascot_h = m_h
	_mascot_home = _mascot.position

	_halo.center = _mascot.position + Vector2(m_w * 0.5, m_h * 0.5)
	_halo.radius = m_h * 0.47
	# The apple is at (0.305, 0.343) of the source art, measured from the
	# actual transparent PNG rather than guessed.
	_apple.point = _mascot.position + Vector2(0.305, 0.343) * Vector2(m_w, m_h)
	_apple.radius = m_w * 0.130

	# ---- loading rail --------------------------------------------------
	var rail_w: float = minf(w * (0.86 if _portrait else 0.56), 520.0)
	_loader.size = Vector2(rail_w, loader_h)
	_loader.position = Vector2((w - rail_w) * 0.5, loader_y)

	# ---- Skip Intro plate ---------------------------------------------
	var skip_fs: int = TextScale.px("button",
		int(clampf(h * 0.019, 11.0, 17.0)))
	TextScale.apply_fitted(_skip, skip_fs)
	var skip_font: Font = ThemeFactory.font(&"extrabold")
	var skip_text_w: float = skip_font.get_string_size(_skip.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, skip_fs).x
	var sk_w: float = clampf(skip_text_w + maxf(38.0, h * 0.050),
		108.0, w * 0.32)
	var sk_h: float = clampf(h * 0.052, 32.0, 58.0)
	_skip.size = Vector2(sk_w, sk_h)
	_skip.position = Vector2(w - sk_w - maxf(10.0, w * 0.018),
		maxf(8.0, h * 0.022))

	# ---- title shine bands ---------------------------------------------
	_shine.rect = Rect2(0.0, a_y, w,
		maxf(1.0, b_y + b_h - a_y))


func _place_title(label: Label, shadow: Label, fs: int, outline: int,
		rect: Rect2) -> void:
	# Drawn art: the title is fitted to the banner, not to the reading setting.
	TextScale.apply_fitted(label, fs)
	label.add_theme_constant_override("outline_size", outline)
	label.position = rect.position
	label.size = rect.size
	TextScale.apply_fitted(shadow, fs)
	shadow.add_theme_constant_override("outline_size", outline)
	shadow.position = rect.position + Vector2(0.0, maxf(2.0, float(fs) * 0.065))
	shadow.size = rect.size


func _fit_font(font: Font, text: String, max_w: float, base_px: int,
		floor_px: int) -> int:
	var fs: int = maxi(base_px, floor_px)
	while fs > floor_px:
		var width: float = font.get_string_size(text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		if width <= max_w:
			break
		fs -= 2
	return fs


# ------------------------------------------------------------------ motion

func _animate_in() -> void:
	_intro_tween = _kill(_intro_tween)
	_entrance_done = false
	_veil.color = Color(0.0, 0.0, 0.0, 1.0)
	_backdrop.reveal = 0.0
	_decor.modulate.a = 0.0
	_halo.modulate.a = 0.0
	var halo_target: float = _halo.radius
	_halo.radius = halo_target * 0.84
	_mascot.modulate.a = 0.0
	_mascot.scale = Vector2(0.86, 0.86)
	_apple.modulate.a = 0.0
	_skip.modulate.a = 0.0
	_loader.modulate.a = 0.0
	_loader.active = false
	_shine.visible = false

	var rise: float = maxf(9.0, size.y * 0.018)
	var risers: Array[Dictionary] = []
	for node in [_title_a_shadow, _title_b_shadow, _title_a, _title_b,
			_ribbon, _tagline]:
		var control := node as Control
		var rest: float = control.position.y
		control.position.y = rest + rise
		control.modulate.a = 0.0
		risers.append({"node": control, "y": rest})

	_intro_tween = create_tween()
	_intro_tween.set_parallel(true)
	# Phase 1 - the environment.
	_intro_tween.tween_property(_veil, "color:a", 0.0, 0.90) \
		.from(1.0).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro_tween.tween_property(_backdrop, "reveal", 1.0, 1.45) \
		.from(0.0).set_trans(Tween.TRANS_SINE)
	_intro_tween.tween_property(_decor, "modulate:a", 1.0, 1.10) \
		.set_delay(0.12).from(0.0)
	# Phase 2 - halo, then Newton.
	_intro_tween.tween_property(_halo, "modulate:a", 1.0, 0.75) \
		.set_delay(0.62).from(0.0)
	_intro_tween.tween_property(_halo, "radius", halo_target, 0.95) \
		.set_delay(0.62).from(halo_target * 0.84) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro_tween.tween_property(_halo, "progress", 1.0, 1.70) \
		.set_delay(0.92).from(0.0).set_trans(Tween.TRANS_SINE) \
		.set_ease(Tween.EASE_IN_OUT)
	_intro_tween.tween_property(_mascot, "modulate:a", 1.0, 0.52) \
		.set_delay(0.95).from(0.0)
	_intro_tween.tween_property(_mascot, "scale", Vector2.ONE, 0.86) \
		.set_delay(0.95).from(Vector2(0.86, 0.86)) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_intro_tween.tween_property(_apple, "modulate:a", 1.0, 0.60) \
		.set_delay(1.30).from(0.0)
	_intro_tween.tween_callback(_on_entrance_done).set_delay(1.82)
	# Phase 3 - title, shine, tagline.
	for i in risers.size():
		var entry: Dictionary = risers[i]
		var node: Control = entry["node"]
		var target_y: float = float(entry["y"])
		var delay: float = 1.72 + 0.10 * float(i / 2)
		_intro_tween.tween_property(node, "modulate:a", 1.0, 0.34) \
			.set_delay(delay)
		_intro_tween.tween_property(node, "position:y", target_y, 0.40) \
			.set_delay(delay).set_trans(Tween.TRANS_CUBIC) \
			.set_ease(Tween.EASE_OUT)
	_intro_tween.tween_callback(_play_shine).set_delay(2.72)
	_intro_tween.tween_callback(func() -> void:
		AudioManager.sfx("xp", 0.92)
	).set_delay(2.05)
	# Skip stays available from the top of the sequence.
	_intro_tween.tween_property(_skip, "modulate:a", 1.0, 0.32) \
		.set_delay(0.55).from(0.0)
	# Phase 4 - the rail, then the hand-off.
	_intro_tween.tween_property(_loader, "modulate:a", 1.0, 0.38) \
		.set_delay(3.16).from(0.0)
	_intro_tween.tween_callback(_loader.activate).set_delay(3.16)
	_intro_tween.tween_property(_skip, "modulate:a", 0.0, 0.28) \
		.set_delay(5.32)
	_intro_tween.tween_callback(_auto_finish).set_delay(5.82)


func _on_entrance_done() -> void:
	if _advanced or not is_inside_tree():
		return
	_entrance_done = true
	if is_instance_valid(_mascot):
		_mascot_home = _mascot.position
		_mascot_h = _mascot.size.y
	AudioManager.sfx("popup_open", 0.92)


func _play_shine() -> void:
	if _advanced or not is_inside_tree() or not is_instance_valid(_shine):
		return
	_fx_tween = _kill(_fx_tween)
	_shine.visible = true
	_shine.offset = -0.22
	_shine.intensity = 0.0
	_fx_tween = create_tween()
	_fx_tween.tween_property(_shine, "intensity", 1.0, 0.16)
	_fx_tween.parallel().tween_property(_shine, "offset", 1.22, 0.82) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_fx_tween.tween_property(_shine, "intensity", 0.0, 0.18)
	_fx_tween.tween_callback(func() -> void:
		if is_instance_valid(_shine):
			_shine.visible = false)


func _process(delta: float) -> void:
	if _advanced or not _entrance_done:
		return
	if not Quality.should_animate(self):
		return
	if not is_instance_valid(_mascot):
		return
	_t += delta
	# Gentle float, pivoted at the feet so he never leaves the medallion.
	_mascot.position.y = _mascot_home.y + sin(_t * 1.25) * _mascot_h * 0.008
	var breathe: float = sin(_t * 1.05)
	_mascot.scale = Vector2(1.0 - breathe * 0.003, 1.0 + breathe * 0.006)


# ------------------------------------------------------------------ hand-off

func _on_skip() -> void:
	if _advanced:
		return
	AudioManager.sfx("select")
	_finish_intro()


func _auto_finish() -> void:
	_finish_intro()


## One latch for both exits. Starts the only navigation tween this screen can
## create, so Skip pressed twice - or Skip and the timer in the same frame -
## still hands over exactly once.
func _finish_intro() -> void:
	if _advanced or not is_inside_tree():
		return
	_advanced = true
	_intro_tween = _kill(_intro_tween)
	_fx_tween = _kill(_fx_tween)
	if is_instance_valid(_skip):
		_skip.disabled = true
	if is_instance_valid(_loader):
		_loader.active = false
	_finish_tween = create_tween()
	_finish_tween.tween_property(_veil, "color:a", 1.0, 0.45) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_finish_tween.tween_callback(_hand_off)


func _hand_off() -> void:
	if not is_inside_tree():
		return
	LoadingGate.run_and_then(_open_opening, 0.85)


func _open_opening() -> void:
	if not is_inside_tree():
		return
	Router.goto(OPENING_PATH, "fade")


# ------------------------------------------------------------------ inner art

## The gold tagline ribbon: folded tails, a chamfered plate, a lit top edge
## and a thin cream rule. Drawn rather than assembled so its silhouette stays
## one shape at any width.
class GoldRibbon extends Control:
	const FACE_TOP := Color("FFD66F")
	const FACE_MID := Color("FFC247")
	const FACE_LOW := Color("F2A72C")
	const TEMPLE := Color("8A5E26")
	const CREAM := Color("FFF9E9")

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 12.0:
			return
		var fold: float = h * 0.62
		# Folded tails behind the plate.
		draw_colored_polygon(PackedVector2Array([
			Vector2(-fold, h * 0.30), Vector2(0.0, h * 0.12),
			Vector2(0.0, h * 0.88), Vector2(-fold, h * 0.70),
		]), TEMPLE)
		draw_colored_polygon(PackedVector2Array([
			Vector2(w + fold, h * 0.30), Vector2(w, h * 0.12),
			Vector2(w, h * 0.88), Vector2(w + fold, h * 0.70),
		]), TEMPLE)
		# Chamfered outer plate, then the golden face.
		var chamfer: float = minf(h * 0.28, w * 0.035)
		var outer := PackedVector2Array([
			Vector2(0.0, chamfer), Vector2(chamfer, 0.0),
			Vector2(w - chamfer, 0.0), Vector2(w, chamfer),
			Vector2(w, h - chamfer), Vector2(w - chamfer, h),
			Vector2(chamfer, h), Vector2(0.0, h - chamfer),
		])
		draw_colored_polygon(outer, TEMPLE)
		var inset: float = maxf(1.5, h * 0.055)
		# A shallow vertical ramp keeps the plate from looking like flat paint.
		var bands := 6
		for i in bands:
			var f0: float = float(i) / float(bands)
			var f1: float = float(i + 1) / float(bands)
			var color: Color = FACE_TOP.lerp(FACE_MID, f0 * 1.6) \
				if f0 < 0.5 else FACE_MID.lerp(FACE_LOW, (f0 - 0.5) * 2.0)
			var y0: float = h * f0
			draw_rect(Rect2(inset + 1.0, y0, w - (inset + 1.0) * 2.0,
				h * (f1 - f0) + 0.8), color)
		# The lit upper edge and the deep lower edge.
		draw_line(Vector2(w * 0.06, h * 0.10), Vector2(w * 0.94, h * 0.10),
			Color(CREAM, 0.55), maxf(1.0, h * 0.035), true)
		draw_line(Vector2(w * 0.05, h * 0.92), Vector2(w * 0.95, h * 0.92),
			Color(0.52, 0.32, 0.06, 0.55), maxf(1.0, h * 0.045), true)
		# A cream hairline inset, the "printed ribbon" detail.
		draw_polyline(PackedVector2Array([
			Vector2(w * 0.06, h * 0.18), Vector2(w * 0.94, h * 0.18),
		]), Color(CREAM, 0.30), maxf(1.0, h * 0.022), true)


## A soft diagonal light sweep over the title. Additive and only alive for the
## one-second sweep, so it cannot brighten the rest of the frame or cost
## anything after it finishes.
class ShineSweep extends Control:
	var offset: float = -0.22:
		set(value):
			offset = value
			queue_redraw()
	var intensity: float = 0.0:
		set(value):
			intensity = value
			queue_redraw()
	var rect: Rect2 = Rect2():
		set(value):
			rect = value
			queue_redraw()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		material = mat

	func _draw() -> void:
		if intensity <= 0.001 or rect.size.x < 4.0:
			return
		var bands := 18
		var band_w: float = rect.size.x * 0.16
		var centre_x: float = rect.position.x - band_w + \
			(rect.size.x + band_w * 2.0) * offset
		var slant: float = rect.size.y * 0.45
		for i in bands:
			var f: float = float(i) / float(bands)
			var alpha: float = intensity * 0.115 * sin(f * PI)
			var x: float = centre_x + (f - 0.5) * band_w
			var step: float = band_w / float(bands) * 1.35
			var poly := PackedVector2Array([
				Vector2(x, rect.position.y - slant),
				Vector2(x + step, rect.position.y - slant),
				Vector2(x + step + slant, rect.position.y + rect.size.y + slant),
				Vector2(x + slant, rect.position.y + rect.size.y + slant),
			])
			draw_colored_polygon(poly, Color(1.0, 0.96, 0.78, alpha))


## The warm additive light the red apple gives off. It is drawn ABOVE the
## sprite (the pale medallion behind Newton would hide a glow drawn below) and
## is deliberately small and soft: an apple catchlight, not a lamp.
class AppleGlow extends Control:
	var point: Vector2 = Vector2.ZERO:
		set(value):
			point = value
			queue_redraw()
	var radius: float = 30.0:
		set(value):
			radius = value
			queue_redraw()
	var _t: float = 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		material = mat
		set_process(true)

	func _process(delta: float) -> void:
		if not Quality.should_animate(self):
			return
		_t += delta
		queue_redraw()

	func _draw() -> void:
		if radius < 2.0:
			return
		var pulse: float = 0.5
		if Quality.should_animate(self):
			pulse = 0.5 + 0.5 * sin(_t * 2.1)
		for i in range(10, 0, -1):
			var f: float = float(i) / 10.0
			draw_circle(point, radius * (0.34 + f * 1.30),
				Color(1.0, 0.58, 0.26,
					0.010 + 0.012 * (1.0 - f) + 0.008 * pulse))
		draw_circle(point, radius * 0.32,
			Color(1.0, 0.86, 0.54, 0.10 + 0.06 * pulse))
