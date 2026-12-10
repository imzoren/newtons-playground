extends Control

## Immersive lecture presentation.
##
## The one shared presentation component for Sessions 1-8. It shows the ORIGINAL
## EDUC lecture material - DOCX-extracted images for Sessions 1-5 and the full
## PowerPoint slide sequence for Sessions 6-8 - one slide at a time, as the only
## content of the screen.
##
## Design rules this file owns:
##   * the slide is the visual hierarchy; it is fitted to the LARGEST area the
##     screen allows, at its own aspect ratio, never cropped or stretched;
##   * the surround is a neutral brand-dark field, used only for the letterbox
##     bars an off-aspect slide needs;
##   * the controls are one compact overlay that fades out after inactivity and
##     comes back on tap, mouse motion or a key press;
##   * no synthesized text, no explanation panel, no teaching steps.
##
## Navigation is presentation navigation only: previous slide, next slide, a
## small current/total counter, a full-screen inspection view, and exit. On the
## last slide the next control becomes DONE, which lets the reader continue to
## the session's closing page.

signal step_changed(index: int)
## Emitted by DONE on the last slide: the presentation finished.
signal finished
## Emitted by the exit control: leave the presentation for the parent screen.
signal exit_requested

const BACKDROP := Color("0C1622")
const BACKDROP_LIFT := Color("11202E")
const GOLD := Color("F3B93D")
const GOLD_SOFT := Color("FFD166")
const INK := Color("F4F7FA")
const INK_DIM := Color(0.92, 0.95, 0.98, 0.72)

## Crossfade length between two slides. Short enough to feel immediate on a
## low-end handset, long enough that the change is a transition and not a cut.
const FADE := 0.16
## Seconds of inactivity before the overlay controls fade away.
const IDLE_HIDE := 3.2
## Swipe distance that counts as a slide change.
const SWIPE_MIN := 42.0
## Furthest a slide may be magnified with two fingers. Beyond this the source
## image resolution runs out and the page turns to mush.
const MAX_ZOOM := 4.0
## Below this the image counts as unzoomed: it snaps back to 1x and re-centres.
const ZOOM_EPSILON := 0.01

var steps: Array = []
var k: float = 1.0

var _index: int = -1
var _open_index: int = 0

# --- slide stage --------------------------------------------------------
var _view_a: TextureRect
var _view_b: TextureRect
## The layer currently showing a slide. Kept under the historical `_view` name
## so capture tooling can inspect the live texture.
var _view: TextureRect
var _using_a: bool = true
var _fade_tween: Tween = null

var _empty_label: Label

# --- overlay controls ---------------------------------------------------
var _chrome: Control
var _exit_btn: Button
var _prev_btn: Button
var _next_btn: Button
var _pos_label: Label
var _progress_fill: ColorRect
var _progress_bg: ColorRect

var _controls_a: float = 1.0
var _idle_time: float = 0.0
var _auto_hide: bool = true
var _chrome_tween: Tween = null
## The top row (exit / inspect) is the only part that fades with inactivity.
## The bottom navigation row stays visible while the learner reads: PREVIOUS
## and NEXT are the way through the deck and must never disappear under them.
var _top_row: Control = null
var _nav_row: Control = null
## Set once DONE has fired for the last slide, so a second tap cannot emit a
## duplicate `finished`. Cleared whenever the reader steps away from the end.
var _finished_emitted: bool = false

# --- pinch zoom / pan on the slide ---------------------------------------
## The stage that carries BOTH slide views; the zoom transform is applied to
## it, so the image scales and pans together and stays clipped to the screen.
var _stage: Control
## Current magnification and pan offset of the stage, in viewport pixels.
var _img_scale: float = 1.0
var _img_pan: Vector2 = Vector2.ZERO

# --- input --------------------------------------------------------------
var _surface: Control
var _touch_start: Vector2 = Vector2.ZERO
var _touch_last: Vector2 = Vector2.ZERO
var _swipe_consumed: bool = false
## Every finger currently down, index -> position. Multitouch is tracked by
## index so a pinch is two fingers moving, never a single long swipe.
var _touches: Dictionary = {}
var _pinch_active: bool = false
var _pinch_start_dist: float = 0.0
var _pinch_start_scale: float = 1.0
var _pinch_start_pan: Vector2 = Vector2.ZERO
## Midpoint between the two fingers when the pinch began: the content point
## under it must follow the midpoint as the fingers move together.
var _pinch_start_mid: Vector2 = Vector2.ZERO
## Set while a pinch or a pan owns the gesture: the release that follows
## must not be read as a tap (which would toggle the controls) and no swipe
## may fire navigation.
var _gesture_consumed: bool = false

# --- textures -----------------------------------------------------------
## Small rolling cache: the current slide and its two neighbours. Loading one
## image at a time keeps peak memory on a low-end Android handset to roughly
## three decoded slides instead of a whole session.
const CACHE_WINDOW := 1
var _cache: Dictionary = {}

# Compatibility stub for older callers.
var diagram_kind: String = ""

func configure(scale: float, model: Array, open_index: int = 0) -> void:
	k = clampf(scale, 0.55, 1.35)
	steps = model.duplicate()
	_open_index = clampi(open_index, 0, maxi(0, steps.size() - 1))

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	clip_contents = true
	_build()
	if steps.is_empty():
		_show_empty()
		return
	_apply_step(_open_index, false, true)
	resized.connect(_on_resized)

func _process(delta: float) -> void:
	if not _auto_hide or not _controls_visible():
		return
	_idle_time += delta
	if _idle_time >= IDLE_HIDE:
		_set_controls_visible(false)

# ------------------------------------------------------------------ build

func _build() -> void:
	var bg := ColorRect.new()
	bg.name = "Backdrop"
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = BACKDROP
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	# A barely-there lift in the middle of the field so an off-aspect slide's
	# letterbox bars read as a lit stage rather than a flat black frame.
	var glow := ColorRect.new()
	glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glow.color = Color(BACKDROP_LIFT, 0.55)
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(glow)

	_view_a = _make_view("SlideA")
	_view_b = _make_view("SlideB")
	_view_b.visible = false
	_view = _view_a

	_empty_label = Label.new()
	_empty_label.name = "EmptyNote"
	_empty_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_font_size_override("font_size", maxi(13, int(round(16.0 * k))))
	_empty_label.add_theme_color_override("font_color", INK_DIM)
	_empty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty_label.visible = false
	add_child(_empty_label)

	# Tap / swipe surface: above the slide, below the controls.
	_surface = Control.new()
	_surface.name = "PresentationSurface"
	_surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_surface.mouse_filter = Control.MOUSE_FILTER_STOP
	_surface.gui_input.connect(_on_surface_input)
	add_child(_surface)

	# Thin progress hairline: part of the stage, not part of the controls, so
	# the learner always has a quiet sense of position.
	_progress_bg = ColorRect.new()
	_progress_bg.name = "ProgressTrack"
	_progress_bg.color = Color(1, 1, 1, 0.10)
	_progress_bg.anchor_right = 1.0
	_progress_bg.offset_bottom = 2.0
	_progress_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_progress_bg)

	_progress_fill = ColorRect.new()
	_progress_fill.name = "ProgressFill"
	_progress_fill.color = Color(GOLD, 0.9)
	_progress_fill.anchor_bottom = 1.0
	_progress_fill.offset_bottom = 0.0
	_progress_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_bg.add_child(_progress_fill)

	add_child(_build_chrome())
	_update_chrome()

func _make_view(node_name: String) -> TextureRect:
	if _stage == null:
		# Both slide layers live on one stage so pinch zoom and pan transform
		# them as a unit, and `clip_contents` keeps a magnified slide inside
		# the presentation instead of spilling over the controls.
		_stage = Control.new()
		_stage.name = "SlideStage"
		_stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_stage.clip_contents = true
		add_child(_stage)
	var view := TextureRect.new()
	view.name = node_name
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	# The single most important line in this file: the original image is scaled
	# to the largest area that keeps its own aspect ratio. Nothing stretches and
	# nothing crops.
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(view)
	return view

func _build_chrome() -> Control:
	_chrome = Control.new()
	_chrome.name = "OverlayControls"
	_chrome.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_chrome.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var edge: int = int(maxf(6.0, 10.0 * k))
	margin.add_theme_constant_override("margin_left", edge)
	margin.add_theme_constant_override("margin_right", edge)
	margin.add_theme_constant_override("margin_top", edge)
	margin.add_theme_constant_override("margin_bottom", edge)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chrome.add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(col)

	# ---- top row: exit on the left, inspect on the right -------------------
	var top := HBoxContainer.new()
	_top_row = top
	top.name = "TopRow"
	top.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(top)

	# Back is the one control a learner reaches for by feel, so it is the
	# largest plate on the overlay: a 56 dp (60 dp at full scale) plate with a
	# 26-30 dp arrow inside it - the touch target, not just the glyph, is big.
	_exit_btn = _plate_button(maxf(56.0, 60.0 * k), "res://assets/icons/lucide/back.svg")
	_exit_btn.name = "ExitButton"
	_exit_btn.custom_minimum_size = Vector2(maxf(60.0, 64.0 * k), maxf(56.0, 60.0 * k))
	_exit_btn.add_theme_constant_override("icon_max_width", int(maxf(26.0, 30.0 * k)))
	_exit_btn.set_meta("goto", "exit_lecture")
	# The presentation's exit IS this screen's exit, so it is described as BACK
	# and it leaves for the same parent the reader's header arrow does. That
	# keeps one exit concept across the reader and the presentation.
	_exit_btn.tooltip_text = Localization.t("back")
	_exit_btn.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		exit_requested.emit())
	top.add_child(_exit_btn)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(spacer)

	# ---- bottom row: previous / counter / next -----------------------------
	var bottom := HBoxContainer.new()
	_nav_row = bottom
	bottom.name = "NavRow"
	bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(bottom)

	_prev_btn = _labeled_nav_button("‹  " + Localization.t("previous"),
		"res://assets/icons/lucide/previous.svg")
	_prev_btn.name = "PrevButton"
	_prev_btn.tooltip_text = Localization.t("previous")
	_prev_btn.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		goto_step(_index - 1))
	bottom.add_child(_prev_btn)

	_pos_label = Label.new()
	_pos_label.name = "PositionLabel"
	_pos_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pos_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pos_label.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	_pos_label.add_theme_font_size_override("font_size",
		maxi(13, int(round(16.0 * k))))
	_pos_label.add_theme_color_override("font_color", INK)
	_pos_label.add_theme_constant_override("outline_size", 4)
	_pos_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
	_pos_label.custom_minimum_size = Vector2(maxf(64.0, 84.0 * k), 0)
	_pos_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.add_child(_pos_label)

	_next_btn = _labeled_nav_button(Localization.t("next") + "  ›",
		"res://assets/icons/lucide/next.svg")
	_next_btn.name = "NextButton"
	_next_btn.tooltip_text = Localization.t("next")
	_next_btn.pressed.connect(func() -> void: _on_next_pressed())
	bottom.add_child(_next_btn)

	return _chrome

## One control plate for the overlay: a compact translucent pill with a gold
## rim on hover/press. The CALLER sets the size; the plate itself only styles
## the target it is given.
func _plate_button(d: float, icon_path: String = "") -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(d + 4.0, d)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if not icon_path.is_empty():
		var tex: Texture2D = load(icon_path)
		if tex != null:
			b.icon = tex
			b.expand_icon = true
			b.add_theme_constant_override("icon_max_width", int(maxf(17.0, 19.0 * k)))
			for st in ["icon_normal_color", "icon_hover_color",
					"icon_pressed_color", "icon_focus_color"]:
				b.add_theme_color_override(st, INK)

	# The pill has to stay legible on a dark blue PowerPoint slide AND on a
	# bright cream DOCX page, because the overlay sits directly on the source
	# material. Hence a fairly solid ink fill and a light rim at every state.
	for pair in [["normal", Color(0.04, 0.08, 0.13, 0.80), Color(1, 1, 1, 0.38)],
			["hover", Color(0.06, 0.11, 0.17, 0.92), Color(GOLD, 0.85)],
			["pressed", Color(0.11, 0.16, 0.22, 0.96), GOLD],
			["focus", Color(0.06, 0.11, 0.17, 0.92), GOLD],
			["disabled", Color(0.03, 0.06, 0.10, 0.62), Color(1, 1, 1, 0.18)]]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = pair[1]
		sb.border_color = pair[2]
		var w: int = 1
		sb.border_width_left = w
		sb.border_width_right = w
		sb.border_width_top = w
		sb.border_width_bottom = w
		sb.set_corner_radius_all(int(d * 0.5))
		sb.content_margin_left = int(6.0 * k)
		sb.content_margin_right = int(6.0 * k)
		ThemeFactory.apply_shadow(sb, "raised", 0.45)
		b.add_theme_stylebox_override(pair[0], sb)
	Motion.make_interactive(b, 0.94, 1.05)
	return b

## Height of the primary lecture navigation plates: at least 52 logical
## pixels so a thumb target stays comfortable on the smallest handsets.
func _nav_height() -> float:
	return maxf(52.0, 58.0 * k)


## One large labelled navigation plate (PREVIOUS / NEXT / DONE): arrow icon
## plus readable words, with hover, pressed, focus and disabled states.
## Both plates share the same minimum size so the row never jumps around
## when the last slide turns NEXT into the gold DONE completion action.
func _labeled_nav_button(label: String, icon_path: String = "") -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(maxf(120.0, 150.0 * k), _nav_height())
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.text = label
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	b.add_theme_font_size_override("font_size", maxi(12, int(round(15.0 * k))))
	b.add_theme_constant_override("h_separation", int(maxf(6.0, 8.0 * k)))
	if not icon_path.is_empty():
		var tex: Texture2D = load(icon_path)
		if tex != null:
			b.icon = tex
			b.expand_icon = true
			b.add_theme_constant_override("icon_max_width", int(maxf(18.0, 22.0 * k)))
	_style_nav_button(b, false)
	Motion.make_interactive(b, 0.96, 1.03)
	return b


## Paints a navigation plate. `primary` is the gold DONE completion style;
## otherwise the plate is solid dark navy with a light rim, legible on both
## dark slides and bright cream pages.
func _style_nav_button(b: Button, primary: bool) -> void:
	if b == null or not is_instance_valid(b):
		return
	var radius: int = int(maxf(12.0, 16.0 * k))
	var ink: Color = Color("10233A") if primary else INK
	var pairs: Array = []
	if primary:
		pairs = [
			["normal", Color(GOLD, 0.95), GOLD_SOFT],
			["hover", Color(GOLD, 1.0), GOLD_SOFT],
			["pressed", GOLD.darkened(0.12), GOLD_SOFT],
			["focus", Color(GOLD, 1.0), Color(1, 1, 1, 0.9)],
			["disabled", Color(GOLD, 0.45), Color(GOLD_SOFT, 0.5)],
		]
	else:
		pairs = [
			["normal", Color(0.04, 0.08, 0.13, 0.92), Color(1, 1, 1, 0.85)],
			["hover", Color(0.07, 0.13, 0.20, 0.97), GOLD],
			["pressed", Color(0.11, 0.16, 0.22, 0.98), GOLD],
			["focus", Color(0.07, 0.13, 0.20, 0.97), GOLD],
			["disabled", Color(0.03, 0.06, 0.10, 0.62), Color(1, 1, 1, 0.25)],
		]
	for pair in pairs:
		var sb := StyleBoxFlat.new()
		sb.bg_color = pair[1]
		sb.border_color = pair[2]
		sb.border_width_left = 2
		sb.border_width_right = 2
		sb.border_width_top = 2
		sb.border_width_bottom = 2
		sb.set_corner_radius_all(radius)
		sb.content_margin_left = int(maxf(10.0, 14.0 * k))
		sb.content_margin_right = int(maxf(10.0, 14.0 * k))
		sb.content_margin_top = int(maxf(6.0, 8.0 * k))
		sb.content_margin_bottom = int(maxf(6.0, 8.0 * k))
		ThemeFactory.apply_shadow(sb, "raised", 0.45)
		b.add_theme_stylebox_override(pair[0], sb)
	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(st, ink)
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(st, ink)
	b.add_theme_color_override("font_disabled_color",
		Color(ink, 0.55) if primary else Color(0.92, 0.95, 0.98, 0.55))
	b.add_theme_color_override("icon_disabled_color",
		Color(ink, 0.55) if primary else Color(0.92, 0.95, 0.98, 0.55))


# ------------------------------------------------------------------ slides

func _apply_step(index: int, emit_change: bool = true, instant: bool = false) -> void:
	if steps.is_empty():
		return
	var changed: bool = index != _index
	_index = clampi(index, 0, steps.size() - 1)
	# Every slide opens at 1x, centred: a zoom kept across slides would show
	# the next page already magnified at the previous page's pan offset.
	_reset_image()
	if _index < steps.size() - 1:
		_finished_emitted = false
	var step: Dictionary = steps[_index] if steps[_index] is Dictionary else {}
	var path: String = str(step.get("file", ""))
	var tex: Texture2D = _texture_for(path)

	_show_texture(tex, instant)
	# Warm the neighbours off the main path: one image on screen, two ready.
	_prefetch.call_deferred(_index + 1)
	_prefetch.call_deferred(_index - 1)
	if _empty_label != null:
		_empty_label.visible = tex == null
		if tex == null:
			_empty_label.text = "No lecture material available." if path.is_empty() \
				else "Lecture material unavailable: %s" % path.get_file()
	_update_chrome()
	if changed and emit_change:
		step_changed.emit(_index)

## True when a slide has just become visible: the presentation keeps its
## controls on screen for a moment and then lets them fade.
func _show_texture(tex: Texture2D, instant: bool = false) -> void:
	var incoming: TextureRect = _view_b if _using_a else _view_a
	var outgoing: TextureRect = _view
	if incoming == null:
		return
	incoming.texture = tex
	incoming.visible = tex != null
	incoming.modulate.a = 0.0 if not instant else 1.0
	_view = incoming
	_using_a = not _using_a

	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	if instant or outgoing == null or outgoing == incoming:
		if incoming != null:
			incoming.modulate.a = 1.0
		return
	_fade_tween = create_tween()
	_fade_tween.set_parallel(true)
	_fade_tween.tween_property(incoming, "modulate:a", 1.0, FADE) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_fade_tween.tween_property(outgoing, "modulate:a", 0.0, FADE) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	# Release the retired slide as soon as it is invisible: the stage holds at
	# most two textures at any moment, and only one once the fade completes.
	_fade_tween.chain().tween_callback(func() -> void:
		if is_instance_valid(outgoing) and outgoing != _view:
			outgoing.texture = null
			outgoing.visible = false)
	_reveal_controls()

func _texture_for(path: String) -> Texture2D:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	if _cache.has(path):
		return _cache[path] as Texture2D
	var res: Resource = load(path)
	var tex: Texture2D = res as Texture2D
	if tex != null:
		_cache[path] = tex
	return tex

## Warms the neighbouring slides without blocking the one on screen.
func _prefetch(index: int) -> void:
	if steps.is_empty() or index < 0 or index >= steps.size():
		return
	if not is_inside_tree():
		return
	var step: Dictionary = steps[index] if steps[index] is Dictionary else {}
	_texture_for(str(step.get("file", "")))
	_trim_cache()

func _trim_cache() -> void:
	var keep: Dictionary = {}
	for i in range(_index - CACHE_WINDOW, _index + CACHE_WINDOW + 1):
		if i < 0 or i >= steps.size():
			continue
		var s: Dictionary = steps[i] if steps[i] is Dictionary else {}
		var p: String = str(s.get("file", ""))
		if _cache.has(p):
			keep[p] = _cache[p]
	_cache = keep

func _update_chrome() -> void:
	var total: int = steps.size()
	if _pos_label != null:
		_pos_label.text = "%d / %d" % [maxi(_index, 0) + 1, total] if total > 0 else "0 / 0"
	if _prev_btn != null:
		# First slide: PREVIOUS is disabled (its disabled plate shows), never hidden.
		_prev_btn.disabled = _index <= 0
	if _next_btn != null:
		var last: bool = _index >= total - 1
		_next_btn.disabled = total == 0
		if last:
			# Completion action on the final slide: same plate size, gold style.
			_next_btn.text = Localization.t("done")
			_next_btn.icon = load("res://assets/icons/lucide/check.svg")
			_next_btn.tooltip_text = Localization.t("done")
			_style_nav_button(_next_btn, true)
		else:
			_next_btn.text = Localization.t("next") + "  ›"
			_next_btn.icon = load("res://assets/icons/lucide/next.svg")
			_next_btn.tooltip_text = Localization.t("next")
			_style_nav_button(_next_btn, false)
	_update_progress()

func _update_progress() -> void:
	if _progress_fill == null:
		return
	var total: int = maxi(steps.size(), 1)
	var frac: float = clampf(float(_index + 1) / float(total), 0.0, 1.0)
	_progress_fill.anchor_right = frac
	_progress_fill.offset_right = 0.0

func _on_next_pressed() -> void:
	if steps.is_empty():
		return
	if _index >= steps.size() - 1:
		if _finished_emitted:
			return
		_finished_emitted = true
		AudioManager.sfx("select")
		finished.emit()
		return
	AudioManager.sfx("click")
	goto_step(_index + 1)

# ------------------------------------------------------------------ public API

func goto_step(index: int, animate: bool = true) -> void:
	if steps.is_empty():
		return
	# Rapid taps during a slide fade are ignored, so one eager double-tap
	# cannot skip a slide. Instant jumps (captures, tests) bypass the guard.
	if animate and _fade_tween != null and _fade_tween.is_valid() \
			and _fade_tween.is_running():
		return
	_apply_step(index, true, not animate)
	_reveal_controls()

func next_step() -> void:
	goto_step(_index + 1)

func prev_step() -> void:
	goto_step(_index - 1)

func current_step() -> int:
	return _index

func step_count() -> int:
	return steps.size()

func current_title() -> String:
	return ""

func step_titles() -> Array[String]:
	var out: Array[String] = []
	for s in steps:
		out.append("")
	return out

func spoken_lines() -> Array[String]:
	# Source-only viewer: do not synthesize/read lecture explanations.
	return []

func is_animating() -> bool:
	return _fade_tween != null and _fade_tween.is_valid()

func guide_scan() -> float:
	return -1.0

func zoom_level() -> float:
	return _img_scale

func is_zoomed() -> bool:
	return _img_scale > 1.0 + ZOOM_EPSILON

## Capture/QA hook: pin the controls on screen (or let them auto-hide again).
func set_auto_hide(enabled: bool) -> void:
	_auto_hide = enabled
	if enabled:
		_idle_time = 0.0
	else:
		_set_controls_visible(true)

func controls_visible() -> bool:
	return _controls_visible()

func _controls_visible() -> bool:
	return _controls_a > 0.01

## Shows the overlay and restarts the inactivity timer.
func reveal_controls() -> void:
	_reveal_controls()

func _reveal_controls() -> void:
	_idle_time = 0.0
	if not _controls_visible():
		_set_controls_visible(true)

func _set_controls_visible(show: bool) -> void:
	# Only the TOP row fades. The bottom PREVIOUS / counter / NEXT row is the
	# way through the deck and stays visible while the learner reads.
	if _top_row == null:
		return
	var target: float = 1.0 if show else 0.0
	if show:
		# A revealed overlay gets its full idle window back; without this the
		# timer that had already expired would hide it again on the next frame
		# and a tap could never bring the controls back.
		_idle_time = 0.0
		_top_row.visible = true
	if absf(_controls_a - target) < 0.01:
		return
	_controls_a = target
	if _chrome_tween != null and _chrome_tween.is_valid():
		_chrome_tween.kill()
	_chrome_tween = create_tween()
	_chrome_tween.tween_property(_top_row, "modulate:a", target, 0.22) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if not show:
		_chrome_tween.tween_callback(func() -> void:
			if _top_row != null and is_instance_valid(_top_row) and _controls_a <= 0.01:
				_top_row.visible = false)

func shutdown() -> void:
	_reset_image()
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	if _chrome_tween != null and _chrome_tween.is_valid():
		_chrome_tween.kill()
	_cache.clear()
	if is_instance_valid(_view_a):
		_view_a.texture = null
	if is_instance_valid(_view_b):
		_view_b.texture = null

# ------------------------------------------------------------------ input

func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventMouseMotion:
		_reveal_controls()
		return
	if event is InputEventKey and (event as InputEventKey).pressed \
			and not (event as InputEventKey).echo:
		var key: InputEventKey = event
		match key.keycode:
			KEY_LEFT:
				goto_step(_index - 1)
				get_viewport().set_input_as_handled()
			KEY_RIGHT:
				goto_step(_index + 1)
				get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				AudioManager.sfx("back")
				exit_requested.emit()
				get_viewport().set_input_as_handled()

## Taps reveal the controls, horizontal swipes change slide, and two fingers
## pinch/pan the image. The three are deliberately exclusive: once a pinch or a
## pan owns the gesture, neither a tap nor a swipe can fire, so zooming the
## illustration can never change slides or dismiss the controls.
func _on_surface_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			# A click on the slide is a tap: it reveals hidden controls, or
			# clears the ones already on show, so the image stays unobstructed.
			_toggle_controls()
		return
	if event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event
		if st.pressed:
			if _touches.is_empty():
				_touch_start = st.position
				_touch_last = st.position
				_swipe_consumed = false
				_gesture_consumed = false
			_touches[st.index] = st.position
			if _touches.size() == 2:
				_begin_pinch()
			return
		var was_multi: bool = _touches.size() >= 2
		_touches.erase(st.index)
		if _pinch_active and _touches.size() < 2:
			_end_pinch()
		elif not was_multi and not _gesture_consumed:
			var total_dx: float = st.position.x - _touch_start.x
			var total_dy: float = st.position.y - _touch_start.y
			if not _swipe_consumed and absf(total_dx) < 14.0 \
					and absf(total_dy) < 14.0:
				_toggle_controls()
		return
	_reveal_controls()
	if event is InputEventScreenDrag:
		var sd: InputEventScreenDrag = event
		if _touches.has(sd.index):
			_touches[sd.index] = sd.position
		if _pinch_active and _touches.size() >= 2:
			_update_pinch()
			return
		if _img_scale > 1.0 + ZOOM_EPSILON and _touches.size() == 1:
			# One finger while magnified moves the image, never the interface.
			_gesture_consumed = true
			_img_pan += sd.relative
			_clamp_image()
			_apply_image_transform()
			return
		if _gesture_consumed:
			return
		var dx: float = sd.position.x - _touch_start.x
		var dy: float = sd.position.y - _touch_start.y
		if not _swipe_consumed and absf(dx) >= SWIPE_MIN \
				and absf(dx) > absf(dy) * 1.4:
			_swipe_consumed = true
			if dx < 0.0:
				AudioManager.sfx("click")
				goto_step(_index + 1)
			else:
				AudioManager.sfx("back")
				goto_step(_index - 1)
		_touch_last = sd.position

func _toggle_controls() -> void:
	if _controls_visible():
		_set_controls_visible(false)
	else:
		_set_controls_visible(true)

# ------------------------------------------------------------------ zoom

## Applies the current scale/pan to the slide stage. The stage's origin is its
## top-left, so a content point p is shown at `pan + p * scale`.
func _apply_image_transform() -> void:
	if _stage == null:
		return
	_stage.scale = Vector2(_img_scale, _img_scale)
	_stage.position = _img_pan

## Keeps the magnified stage covering the presentation: at scale >= 1 the pan
## may range from `size - size * scale` to 0 on each axis, so no edge of the
## image can be dragged inside the frame (nothing disappears off-screen), and
## at 1x the offset is exactly zero (the original centred position).
func _clamp_image() -> void:
	if _img_scale <= 1.0 + ZOOM_EPSILON:
		_img_scale = 1.0
		_img_pan = Vector2.ZERO
		return
	var limit: Vector2 = size - size * _img_scale
	_img_pan.x = clampf(_img_pan.x, minf(limit.x, 0.0), 0.0)
	_img_pan.y = clampf(_img_pan.y, minf(limit.y, 0.0), 0.0)

## Back to the centred, unzoomed slide. Called when a slide changes, when the
## deck is resized or shut down, and when a pinch returns to 1x.
func _reset_image() -> void:
	_img_scale = 1.0
	_img_pan = Vector2.ZERO
	_apply_image_transform()

## First two fingers down: remember the distance, midpoint-derived state.
func _begin_pinch() -> void:
	var pts: Array = _touch_positions()
	if pts.size() < 2:
		return
	_pinch_active = true
	_gesture_consumed = true
	_swipe_consumed = true
	_pinch_start_dist = maxf(1.0, (pts[0] as Vector2).distance_to(pts[1] as Vector2))
	_pinch_start_scale = _img_scale
	_pinch_start_pan = _img_pan
	_pinch_start_mid = (pts[0] as Vector2 + pts[1] as Vector2) * 0.5

## Fingers moved: scale proportionally to the distance change, centred on the
## midpoint between them, so the point under the fingers stays under them.
func _update_pinch() -> void:
	var pts: Array = _touch_positions()
	if pts.size() < 2 or _pinch_start_dist <= 0.0:
		return
	var a: Vector2 = pts[0]
	var b: Vector2 = pts[1]
	var dist: float = maxf(1.0, a.distance_to(b))
	var mid: Vector2 = (a + b) * 0.5
	var ratio: float = dist / _pinch_start_dist
	var new_scale: float = clampf(_pinch_start_scale * ratio, 1.0, MAX_ZOOM)
	# The content point under the ORIGINAL midpoint must land under the new
	# midpoint: pan = mid - p * scale, with p = (mid0 - pan0) / scale0.
	var anchor: Vector2 = (_pinch_start_mid - _pinch_start_pan) 		/ maxf(_pinch_start_scale, 0.001)
	_img_scale = new_scale
	_img_pan = mid - anchor * new_scale
	_clamp_image()
	_apply_image_transform()

## One finger up after a pinch: the gesture stays consumed until every finger
## is released, so the release cannot be read as a tap.
func _end_pinch() -> void:
	_pinch_active = false
	_pinch_start_dist = 0.0
	if _img_scale <= 1.0 + ZOOM_EPSILON:
		_reset_image()

func _touch_positions() -> Array:
	var out: Array = []
	for idx in _touches.keys():
		out.append(_touches[idx])
	return out

# ------------------------------------------------------------------ misc

func _on_resized() -> void:
	_update_progress()
	# A pan limit computed for the old viewport is meaningless in the new one.
	_clamp_image()
	_apply_image_transform()

func _show_empty() -> void:
	if _empty_label != null:
		_empty_label.visible = true
		_empty_label.text = "No lecture material available."
	if _view_a != null:
		_view_a.visible = false
	if _prev_btn != null:
		_prev_btn.disabled = true
	if _next_btn != null:
		_next_btn.disabled = true
	if _pos_label != null:
		_pos_label.text = "0 / 0"
