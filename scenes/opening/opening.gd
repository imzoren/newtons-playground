extends Control

## OPENING SCREEN - the Newton's Playground title screen.
##
## The composition is the reference's, built from parts rather than painted as
## one image:
##
##   left     the full Newton mascot, standing on the platform, idle-breathing
##   centre   the two-line game title over a soft drop shadow
##   under it the navy tagline ribbon, Learn / Explore / Accelerate
##   behind   a layered world: sky, clouds, three mountain ranges, a treeline,
##            the science academy and the blue foreground platform
##   right    Newton's cradle, a Physics textbook stack, an F = ma note and a
##            quiet atom emblem beside the title
##   lower    the golden START plate
##
## The mascot is `assets/branding/introicon.png`, drawn at its own aspect with
## STRETCH_KEEP_ASPECT_CENTERED, so the complete character (hair, raised hand,
## book, coat, feet) is always visible and nothing is cropped.
##
## Navigation is unchanged: START plays the same SFX/music duck, then routes a
## returning player to the Concept of the Day and a new player to Student
## Information through LoadingGate. No profile, progression or content code is
## touched.

const MASCOT_PATH := "res://assets/branding/introicon.png"
## Native aspect of the mascot art (481 x 519), used to keep every placement
## proportional instead of stretching the sprite into a square.
const MASCOT_ASPECT := 481.0 / 519.0

var _scenery: IntroScenery
var _props: IntroProps
var _mascot: TextureRect
var _title_a: Label
var _title_b: Label
var _title_a_shadow: Label
var _title_b_shadow: Label
var _ribbon: TagBanner
var _tagline: Label
var _start_btn: Button
var _music_toggle: Button
var _flash: ColorRect

var _name_a: String = "Newton's"
var _name_b: String = "Playground"

var _t: float = 0.0
var _mascot_rest_y: float = 0.0
var _mascot_h: float = 1.0
var _intro_tween: Tween
var _entrance_done: bool = false
var _busy: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_split_title()
	_build()
	_layout()
	resized.connect(_layout)
	# No bed is requested on this screen: the intro is silent by design.
	# START tap is what asks the music to begin.
	_animate_in()
	set_process(true)

func _exit_tree() -> void:
	AudioManager.home_screen_active = false
	if _intro_tween != null and _intro_tween.is_valid():
		_intro_tween.kill()
	if is_instance_valid(_start_btn):
		Motion.stop_pulse(_start_btn)

# ------------------------------------------------------------------ build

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

func _build() -> void:
	_scenery = IntroScenery.new()
	_scenery.name = "Scenery"
	add_child(_scenery)

	_props = IntroProps.new()
	_props.name = "PhysicsProps"
	add_child(_props)

	# ---- mascot ------------------------------------------------------
	_mascot = TextureRect.new()
	_mascot.name = "Newton"
	_mascot.texture = load(MASCOT_PATH)
	_mascot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mascot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_mascot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_mascot)

	# ---- title -------------------------------------------------------
	var navy := Color("#0A2A55")
	_title_a_shadow = _display_label(_name_a, Color("#08213F"), navy)
	_title_b_shadow = _display_label(_name_b, Color("#08213F"), navy)
	_title_a = _display_label(_name_a, Color.WHITE, navy)
	_title_b = _display_label(_name_b, Color("#FFD24F"), navy)
	for l in [_title_a_shadow, _title_b_shadow, _title_a, _title_b]:
		add_child(l)

	# ---- tagline ribbon ---------------------------------------------
	_ribbon = TagBanner.new()
	_ribbon.name = "TaglineRibbon"
	_ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ribbon)

	_tagline = Label.new()
	_tagline.name = "Tagline"
	_tagline.text = _tagline_text()
	_tagline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tagline.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_tagline.add_theme_font_override("font", ThemeFactory.font(&"semibold"))
	_tagline.add_theme_color_override("font_color", Color.WHITE)
	_tagline.add_theme_color_override("font_shadow_color",
		Color(0.02, 0.10, 0.22, 0.55))
	_tagline.add_theme_constant_override("shadow_offset_x", 0)
	_tagline.add_theme_constant_override("shadow_offset_y", 2)
	_tagline.add_theme_constant_override("shadow_outline_size", 2)
	_tagline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_tagline)

	# ---- START -------------------------------------------------------
	_start_btn = IntroButton.start(Localization.t("start"), 1.0)
	_start_btn.pressed.connect(_on_start)
	_start_btn.disabled = true
	add_child(_start_btn)

	# ---- music control (top-left) -------------------------------------
	# Small, quiet, and last in tree order so the flow tests keep finding the
	# START plate first. Reflects the persisted music preference at all times.
	_music_toggle = _build_music_toggle()
	add_child(_music_toggle)

	# ---- transition flash -------------------------------------------
	_flash = ColorRect.new()
	_flash.name = "GoldFlash"
	_flash.color = Color("#FFD166")
	_flash.modulate.a = 0.0
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_flash)

func _display_label(text: String, fill: Color, outline: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", ThemeFactory.font(&"black"))
	l.add_theme_color_override("font_color", fill)
	l.add_theme_color_override("font_outline_color", outline)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

## "Learn. Explore. Accelerate." -> "Learn • Explore • Accelerate", using the
## localised tagline rather than a hard-coded English string. Whatever the
## language, the sentence separators become the compact gold-free bullets.
func _tagline_text() -> String:
	var raw: String = Localization.t("tagline")
	var pieces: Array[String] = []
	for part in raw.split(".", false):
		var p: String = part.strip_edges()
		if p != "":
			pieces.append(p)
	if pieces.size() < 2:
		return raw
	return "  •  ".join(PackedStringArray(pieces))

# ------------------------------------------------------------------ layout

func _layout() -> void:
	if not is_instance_valid(_mascot) or size.x < 40.0 or size.y < 40.0:
		return
	var w: float = size.x
	var h: float = size.y
	var k: float = clampf(h / 720.0, 0.60, 1.30)
	var title_cx: float = w * 0.555
	var max_title_w: float = minf(w * 0.47, h * 1.05)

	# ---- music toggle (top-left, small and quiet) ---------------------
	var tw: float = 46.0
	_music_toggle.size = Vector2(tw, tw)
	_music_toggle.position = Vector2(8.0, 8.0)

	# ---- START plate, measured first so the mascot can clear it -------
	var bw: float = clampf(w * 0.30, 210.0, 400.0)
	var bh: float = clampf(h * 0.126, 56.0, 104.0)
	IntroButton.refit(_start_btn, k)
	_start_btn.size = Vector2(bw, bh)
	IntroButton.refit(_start_btn, k, _start_btn.size.x)
	_start_btn.size = Vector2(bw, bh)
	var actual: Vector2 = _start_btn.size
	var by: float = h * 0.775 - actual.y * 0.5
	_start_btn.position = Vector2(w * 0.5 - actual.x * 0.5, by)
	_start_btn.pivot_offset = actual * 0.5
	var button_left: float = _start_btn.position.x

	# ---- mascot: whole character, left side, feet on the platform -----
	var mh: float = h * 0.66
	var mw: float = mh * MASCOT_ASPECT
	var mx: float = w * 0.018
	var m_bottom: float = h * 0.988
	# Keep the sprite's box off the START plate. This only bites on the
	# narrowest frames, where the plate is proportionally widest.
	var m_right_limit: float = button_left - w * 0.02
	if mx + mw > m_right_limit:
		mw = maxf(m_right_limit - mx, w * 0.22)
		mh = mw / MASCOT_ASPECT
	_mascot_h = mh
	_mascot.size = Vector2(mw, mh)
	_mascot.position = Vector2(mx, m_bottom - mh)
	_mascot.pivot_offset = Vector2(mw * 0.5, mh)
	_mascot_rest_y = _mascot.position.y

	# ---- title: two lines, white over gold ---------------------------
	var title_font: Font = ThemeFactory.font(&"black")
	var fs_a: int = _fit_font(title_font, _name_a, max_title_w,
		int(clampf(h * 0.104, 26.0, 88.0)), 20)
	var fs_b: int = _fit_font(title_font, _name_b, max_title_w,
		int(clampf(h * 0.128, 30.0, 102.0)), 22)
	var box_w: float = minf(w, max_title_w * 1.24)
	var box_x: float = title_cx - box_w * 0.5
	if box_x < w * 0.01:
		box_x = w * 0.01
	if box_x + box_w > w * 0.995:
		box_w = w * 0.985 - box_x
	var top: float = h * 0.040
	var line_a_h: float = float(fs_a) * 1.18
	var line_b_h: float = float(fs_b) * 1.18
	var line_b_y: float = top + line_a_h * 0.90
	var depth: float = maxf(3.0, h * 0.0086)

	_place_title_line(_title_a_shadow, fs_a + 2, _navy_size(fs_a),
		Rect2(box_x, top + depth, box_w, line_a_h))
	_place_title_line(_title_b_shadow, fs_b + 2, _navy_size(fs_b),
		Rect2(box_x, line_b_y + depth, box_w, line_b_h))
	_place_title_line(_title_a, fs_a, _navy_size(fs_a),
		Rect2(box_x, top, box_w, line_a_h))
	_place_title_line(_title_b, fs_b, _navy_size(fs_b),
		Rect2(box_x, line_b_y, box_w, line_b_h))

	# ---- tagline banner ----------------------------------------------
	var tag_font: Font = ThemeFactory.font(&"semibold")
	var tag_base: int = int(clampf(h * 0.032, 13.0, 26.0))
	# The learner's text size is part of the fit, and the fit shrinks the
	# tagline again if the bigger type would overrun its ribbon.
	var tag_fs: int = _fit_font(tag_font, _tagline.text, w * 0.40,
		int(round(float(tag_base) * TextScale.factor())), 11)
	TextScale.apply_fitted(_tagline, tag_fs)
	var text_w: float = tag_font.get_string_size(_tagline.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, tag_fs).x
	var ribbon_w: float = minf(w * 0.52, text_w + maxf(44.0, h * 0.10))
	var ribbon_h: float = maxf(30.0, h * 0.060)
	var ribbon_y: float = line_b_y + line_b_h + h * 0.004
	_ribbon.position = Vector2(title_cx - ribbon_w * 0.5, ribbon_y)
	_ribbon.size = Vector2(ribbon_w, ribbon_h)
	_ribbon.queue_redraw()
	_tagline.position = _ribbon.position
	_tagline.size = _ribbon.size

	# ---- keep the plate clear of the tagline and the bottom edge ------
	var safe_by: float = ribbon_y + ribbon_h + h * 0.055
	var lowest: float = h - actual.y - maxf(6.0, h * 0.012)
	var final_y: float = clampf(by, safe_by, maxf(safe_by, lowest))
	_start_btn.position.y = final_y

func _place_title_line(l: Label, fs: int, outline: int, rect: Rect2) -> void:
	# The title is drawn art: it is fitted to the banner, not to the reading
	# setting, so a bigger setting does not push it off the plate.
	TextScale.apply_fitted(l, fs)
	l.add_theme_constant_override("outline_size", outline)
	l.position = rect.position
	l.size = rect.size

## The outline thickness for a given display size, in pixels.
func _navy_size(fs: int) -> int:
	return int(clampf(float(fs) * 0.105, 3.0, 11.0))

## Largest font size at which `text` still fits `max_w`, never below `floor_px`.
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
	if _intro_tween != null and _intro_tween.is_valid():
		_intro_tween.kill()
	_entrance_done = false
	_scenery.modulate.a = 0.0
	_props.modulate.a = 0.0
	_mascot.modulate.a = 0.0
	_mascot.scale = Vector2(0.94, 0.94)
	_start_btn.modulate.a = 0.0
	_start_btn.scale = Vector2(0.92, 0.92)
	for l in [_title_a_shadow, _title_b_shadow, _title_a, _title_b]:
		l.modulate.a = 0.0
	_ribbon.modulate.a = 0.0
	_tagline.modulate.a = 0.0

	var rise: float = maxf(10.0, size.y * 0.018)
	var rest := {
		_title_a_shadow: _title_a_shadow.position.y,
		_title_b_shadow: _title_b_shadow.position.y,
		_title_a: _title_a.position.y,
		_title_b: _title_b.position.y,
	}
	for l in rest.keys():
		(l as Label).position.y = float(rest[l]) + rise
	_intro_tween = create_tween()
	_intro_tween.set_parallel(true)
	_intro_tween.tween_property(_scenery, "modulate:a", 1.0, 0.50)
	_intro_tween.tween_property(_props, "modulate:a", 1.0, 0.50)
	_intro_tween.tween_property(_mascot, "modulate:a", 1.0, 0.40).set_delay(0.10)
	_intro_tween.tween_property(_mascot, "scale", Vector2.ONE, 0.55) \
		.set_delay(0.10).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	for l in [_title_a_shadow, _title_a]:
		_intro_tween.tween_property(l, "modulate:a", 1.0, 0.30).set_delay(0.16)
		_intro_tween.tween_property(l, "position:y", float(rest[l]), 0.34) \
			.set_delay(0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	for l in [_title_b_shadow, _title_b]:
		_intro_tween.tween_property(l, "modulate:a", 1.0, 0.30).set_delay(0.28)
		_intro_tween.tween_property(l, "position:y", float(rest[l]), 0.34) \
			.set_delay(0.28).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	_intro_tween.tween_property(_ribbon, "modulate:a", 1.0, 0.26).set_delay(0.34)
	_intro_tween.tween_property(_tagline, "modulate:a", 1.0, 0.26).set_delay(0.36)
	_intro_tween.tween_property(_start_btn, "modulate:a", 1.0, 0.28).set_delay(0.42)
	_intro_tween.tween_property(_start_btn, "scale", Vector2.ONE, 0.34) \
		.set_delay(0.42).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_intro_tween.chain().tween_callback(_on_entrance_done)

func _on_entrance_done() -> void:
	_entrance_done = true
	if not is_instance_valid(_start_btn):
		return
	# The Home/Start screen is now fully visible and ready for interaction:
	# this is the single moment the signature music starts. The intro, the
	# splash and the loading sequence above were silent by design, and the
	# START tap below only drives navigation now.
	AudioManager.home_screen_active = true
	if AudioManager.music_enabled:
		AudioManager.play_music(AudioManager.MUSIC_HOME)
	_start_btn.disabled = false
	_start_btn.scale = Vector2.ONE
	_mascot_rest_y = _mascot.position.y
	Motion.idle_pulse(_start_btn, 1.02, 1.9)

func _process(delta: float) -> void:
	_t += delta
	if not _entrance_done or not is_instance_valid(_mascot):
		return
	# Gentle float and breath, pivoted at the feet so he never leaves the
	# platform and never grows into the title.
	_mascot.position.y = _mascot_rest_y + sin(_t * 1.35) * _mascot_h * 0.010
	var breathe: float = sin(_t * 1.05)
	_mascot.scale = Vector2(1.0 - breathe * 0.003, 1.0 + breathe * 0.007)

# ------------------------------------------------------------------ START

func _on_start() -> void:
	if _busy or _start_btn.disabled:
		return
	_busy = true
	_start_btn.disabled = true
	Motion.stop_pulse(_start_btn)
	# Music began when the Home screen became visible (see `_on_entrance_done`);
	# the START tap now only drives navigation. Every later screen's Router
	# path-to-state mapping calls `play_music` idempotently, so the menu bed
	# takes over as the student walks into the app.
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	AudioManager.sfx("select")
	AudioManager.duck_music(true)

	# Press-in on the plate, and a brief gold flash before the navigation
	# transition takes over. The flash is decorative: input is already dead.
	var press := create_tween()
	press.set_parallel(true)
	press.tween_property(_start_btn, "scale", Vector2(0.955, 0.93), 0.09) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	var flash := create_tween()
	flash.tween_property(_flash, "modulate:a", 0.45, 0.09)
	flash.tween_property(_flash, "modulate:a", 0.0, 0.20)

	LoadingGate.run_and_then(func() -> void:
		AudioManager.duck_music(false)
		# Authentication first, always: a restart never silently resumes
		# the previous student. An authenticated session (set by login or
		# registration, and only then) goes straight to the daily concept;
		# everyone else logs in. No profiles at all means first-run
		# account creation.
		if Profiles.has_logged_in_session():
			Router.goto(Router.CONCEPT_DAY_PATH, "scale")
		elif Profiles.profile_count() > 0:
			Router.goto(Router.STUDENT_LOGIN_PATH, "scale")
		else:
			Router.goto("res://scenes/student_info/student_info.tscn", "slide")
	, 0.75)


# ------------------------------------------------------------------ music

## The music control on the Home screen: a small speaker-plate toggle at the
## top-left. Gold when music is on, coral when muted - a clear state pair on
## the app's navy/gold/coral palette. The student prefers via the same
## `music_enabled` setting the rest of the app uses, so it persists and is
## shared with Settings and every later screen.
func _build_music_toggle() -> Button:
	var b := Button.new()
	b.name = "MusicToggle"
	b.toggle_mode = true
	b.button_pressed = AudioManager.music_enabled
	b.custom_minimum_size = Vector2(46.0, 46.0)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.icon = load("res://assets/icons/lucide/music.svg") as Texture2D
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_set_music_toggle_skin(b)
	b.toggled.connect(_on_music_toggle)
	Motion.make_interactive(b, 0.92, 1.03)
	return b


## The two skins of the toggle: OFF is a coral-bordered plate, ON the same
## plate with a gold border - the state switch is the border colour plus the
## icon tint, both from one source of truth (`AudioManager.music_enabled`).
func _set_music_toggle_skin(b: Button) -> void:
	var on: bool = AudioManager.music_enabled
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["navy_600"]
	sb.set_corner_radius_all(10)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = (ThemeFactory.COLORS["orange_400"] if on
		else ThemeFactory.COLORS["coral_500"])
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.bg_color = ThemeFactory.COLORS["navy_600"].lightened(0.04)
	b.add_theme_stylebox_override("hover", hover)
	# Godot's toggle buttons show the "pressed" skin while pressed, so the ON
	# state lives there.
	var pressed := sb.duplicate()
	pressed.border_color = ThemeFactory.COLORS["orange_400"]
	b.add_theme_stylebox_override("pressed", pressed)
	var focus := sb.duplicate()
	focus.border_width_left = 3
	focus.border_width_right = 3
	focus.border_width_top = 3
	focus.border_width_bottom = 3
	focus.border_color = ThemeFactory.COLORS["cyan_500"]
	b.add_theme_stylebox_override("focus", focus)
	var disabled := sb.duplicate()
	disabled.bg_color = ThemeFactory.COLORS["navy_900"]
	disabled.border_color = ThemeFactory.COLORS["navy_900"]
	b.add_theme_stylebox_override("disabled", disabled)
	# Icon tint: gold when music is on, coral when muted - one colour per
	# state, so the switch reads as two different looks, not two buttons.
	var icon_color := ThemeFactory.COLORS["orange_400"] if on \
		else ThemeFactory.COLORS["coral_500"]
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color",
			"icon_hover_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(st, icon_color)
	b.add_theme_color_override("icon_disabled_color", Color(1.0, 1.0, 1.0, 0.45))


func _on_music_toggle(pressed: bool) -> void:
	AudioManager.set_music_enabled(pressed)
	AudioManager.sfx("toggle")
	_set_music_toggle_skin(_music_toggle)

# ------------------------------------------------------------------ ribbon

## The navy tagline banner: a chamfered plate with folded tails, a thin gold
## lower edge and a soft inner light. Drawn rather than assembled from panels
## so its silhouette stays a single shape at any width.
class TagBanner extends Control:
	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 12.0:
			return
		var dark := Color("#0B2C55")
		var face := Color("#123E74")
		var deep := Color("#08213F")
		var fold: float = h * 0.62
		# Folded tails, behind the plate.
		draw_colored_polygon(PackedVector2Array([
			Vector2(-fold, h * 0.34),
			Vector2(0.0, h * 0.16),
			Vector2(0.0, h * 0.84),
			Vector2(-fold, h * 0.66),
		]), deep)
		draw_colored_polygon(PackedVector2Array([
			Vector2(w + fold, h * 0.34),
			Vector2(w, h * 0.16),
			Vector2(w, h * 0.84),
			Vector2(w + fold, h * 0.66),
		]), deep)
		# Plate.
		draw_colored_polygon(PackedVector2Array([
			Vector2(0.0, h * 0.18),
			Vector2(w * 0.045, 0.0),
			Vector2(w * 0.955, 0.0),
			Vector2(w, h * 0.18),
			Vector2(w, h * 0.82),
			Vector2(w * 0.955, h),
			Vector2(w * 0.045, h),
			Vector2(0.0, h * 0.82),
		]), face)
		# The lit upper edge and the gold rule along the bottom.
		draw_line(Vector2(w * 0.06, h * 0.07), Vector2(w * 0.94, h * 0.07),
			Color(1.0, 1.0, 1.0, 0.14), maxf(1.0, h * 0.035), true)
		draw_line(Vector2(w * 0.05, h * 0.93), Vector2(w * 0.95, h * 0.93),
			Color(0.96, 0.76, 0.30, 0.80), maxf(1.0, h * 0.045), true)
		# A quiet navy cast, so the plate sits on the sky rather than floating.
		draw_line(Vector2(w * 0.05, h * 1.02), Vector2(w * 0.95, h * 1.02),
			Color(dark, 0.30), maxf(1.0, h * 0.07), true)
