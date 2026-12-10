extends Control

## STUDENT LOGIN - Student ID + six-digit PIN.
##
## The only door into the learning screens. There is no profile picking
## here: tapping one of this device's accounts only fills its Student ID
## in - the PIN still has to be typed and verified (online, or offline
## against the sealed local copy for a previously authenticated profile).
## A legacy local profile with no Student ID yet offers the one-time
## "set up your Student ID" path instead of a PIN it does not have.
##
## Visually this screen is the companion of the Create Account screen in
## scenes/student_info: same sky and wave decor, same pill header, same
## white gold-bordered card, same blue-and-gold primary plate. The form
## scrolls and the action strip is pinned above the usable bottom edge;
## when the on-screen keyboard appears the strip lifts so LOG IN stays
## reachable and the focused field is scrolled into view.

var _id_input: LineEdit
var _pin_input: LineEdit
var _error_label: Label
var _login_btn: Button
var _create_btn: Button
var _busy: bool = false
## The LOG IN plate's idle label, restored after a login attempt finishes.
const EYE_ICON_PATH := "res://assets/icons/lucide/eye.svg"
const EYE_OFF_ICON_PATH := "res://assets/icons/lucide/eye-off.svg"

var _cta_default_text: String = ""
var _pin_eye_btn: Button
var _foot: MarginContainer
var _scroll: ScrollContainer
## Current keyboard lift applied to the pinned action strip, in logical
## pixels. Zero unless the on-screen keyboard is covering the strip.
var _kb_lift: float = 0.0
## Largest viewport height seen at the current orientation. Distinguishes
## "the window shrank for the IME" (already accommodated) from "the IME is
## overlaying the window" (the strip must be lifted by hand).
var _max_view_h: float = 0.0
var _max_view_w: float = 0.0
## Learned KB-px-per-logical-px conversion from a moment when both
## keyboard signals were observable at once (see _effective_kb_lift).
var _kb_scale_hint: float = 0.0
var _kb_last_change_ms: int = 0
var _kb_settle_pending: bool = false
var _kb_seen_open: bool = false
var _kb_confirmed_closed: bool = false
var _kb_closed_since_ms: int = 0
## Last diagnostic line emitted by _kb_diag (never contains field text).
var _kb_diag_last: String = ""

const _PIN_LEN := 6


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build()
	var prefilled: String = str(Router.nav_params.get("student_code", ""))
	if not prefilled.is_empty() and is_instance_valid(_id_input):
		_id_input.text = prefilled.strip_edges().to_upper()
		if is_instance_valid(_pin_input):
			_pin_input.grab_focus()
	_update_login_state()
	if not Localization.language_changed.is_connected(_on_language_changed):
		Localization.language_changed.connect(_on_language_changed)
	if not get_viewport().size_changed.is_connected(_on_viewport_resized):
		get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()
	# On short screens the card is taller than the scroll viewport: open
	# scrolled just enough that the PIN field sits fully above the action
	# strip instead of straddling its top edge.
	_reveal_pin_at_open.call_deferred()


## Scrolls so the PIN field (and its label) sit fully inside the scroll
## viewport. A no-op when the whole card already fits.
func _reveal_pin_at_open() -> void:
	if not is_instance_valid(_scroll) or not is_instance_valid(_pin_input):
		return
	var content_top: float = _scroll.global_position.y - float(_scroll.scroll_vertical)
	var pin_bottom: float = _pin_input.global_position.y + _pin_input.size.y - content_top
	var need: float = pin_bottom + 56.0 - _scroll.size.y
	if need > 0.0:
		_scroll.scroll_vertical = int(float(_scroll.scroll_vertical) + need)


func _on_language_changed(_lang: String) -> void:
	_busy = false
	_kb_lift = 0.0
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_build()
	_update_login_state()


func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)


## Reflows for the viewport we actually have.
func _on_viewport_resized() -> void:
	if not is_inside_tree():
		return
	var view: Vector2 = get_viewport_rect().size
	if view.y <= 1.0:
		return
	if view.x > _max_view_w * 1.5 or view.x < _max_view_w / 1.5:
		_max_view_h = 0.0
	_max_view_w = maxf(_max_view_w, view.x)
	_max_view_h = maxf(_max_view_h, view.y)
	_apply_bottom_insets()
	_ensure_focus_visible()


## Bottom margin of the pinned action strip, kept clear of the Android
## gesture/navigation area at the screen edge.
func _foot_bottom_margin() -> float:
	return maxf(18.0, 22.0 * _k())


## Positions the pinned action strip (CREATE ACCOUNT over LOG IN) and
## reserves its space at the bottom of the scroll area. The strip lifts by
## `_kb_lift` when the on-screen keyboard covers it.
func _apply_bottom_insets() -> void:
	if not is_instance_valid(_foot):
		return
	var k: float = _k()
	var primary_h: float = maxf(52.0, 58.0 * k)
	var secondary_h: float = maxf(48.0, 52.0 * k)
	var gap: float = maxf(8.0, 10.0 * k)
	var strip_h: float = primary_h + secondary_h + gap + maxf(6.0, 8.0 * k)
	var bottom_off: float = -_foot_bottom_margin() - _kb_lift
	_foot.offset_bottom = bottom_off
	_foot.offset_top = bottom_off - strip_h
	if is_instance_valid(_scroll):
		_scroll.offset_bottom = _foot.offset_top


## How far the action strip must rise so the keyboard cannot cover it.
## Zero when no keyboard is up, and zero when the viewport already shrank
## for the IME (the resize handler has accounted for it): lifting again
## How far the action strip (and the scroll area above it) must rise so the
## keyboard cannot cover the focused field or the submit plate, in LOGICAL
## pixels. Two signals, maximum taken (never summed):
##
##   - resize shrink: baseline viewport height minus the current height.
##     When Android resizes the surface for the IME this IS the keyboard
##     height in logical pixels, measured directly.
##   - reported IME height converted by the stretch scale (or by the
##     learned hint below). When the IME overlays without resizing, only
##     this signal exists.
##
## The previous implementation converted through `get_window().size` in
## physical pixels; under canvas_items stretch + expand that coordinate
## mixing could collapse the computed overlap to ~0 on device while looking
## How far the action strip (and the scroll area above it) must rise so the
## keyboard cannot cover the focused field or the submit plate, in LOGICAL
## pixels.
##
## Two platform behaviours exist and they must not be summed:
##   - RESIZE: the surface shrinks for the IME. Bottom-anchored controls
##     already ride the new bottom edge; the shrink amount
##     (baseline height minus current height) measures the keyboard.
##   - OVERLAY: the surface is unchanged and the IME floats over it. Only
##     the reported IME height (converted by the stretch scale, or by the
##     learned hint) measures it.
## The lift is the UNACCOUNTED remainder: kb_logical - shrink, clamped at
## zero. Resize case: both signals agree, remainder ~0 (anchors did the
## work). Overlay case: shrink is 0, lift is the full converted height.
## Summing or maxing the two (an earlier version) double-counted the
## How far the action strip (and the scroll area above it) must rise so the
## keyboard cannot cover the focused field or the submit plate, in LOGICAL
## pixels.
##
## The shipped manifest uses adjustNothing: Android neither resizes nor
## pans the window for the IME, so the viewport height does not change and
## the ONLY signals are the reported IME height and the focused field
## itself. (Compensating at the window level would need a custom Gradle
## manifest template; see the task report.) The lift is therefore the
## UNACCOUNTED remainder of the keyboard over the usable area:
##
##   lift = max(0, kb_logical - shrink)
##
## where `shrink` is the viewport-height drop from baseline (resize case:
## anchors already ride the new bottom, remainder ~0) and `kb_logical` is
## the IME height converted by the stretch scale or by the learned hint.
## While a field is focused and the keyboard is believed open, kb_logical
## is floored at 42% of the baseline height: if the platform reports no
## usable height at all (kb query returning 0 under adjustNothing), the
## focused field still gets a guaranteed-visible zone above the assumed
## keyboard. The floor releases when the keyboard is confirmed closed
## (both signals quiet for 900ms after having been open) or focus leaves
## the fields.
func _effective_kb_lift() -> float:
	var view: Vector2 = get_viewport_rect().size
	var shrink: float = maxf(0.0, _max_view_h - view.y) if _max_view_h > 0.0 else 0.0
	var focused: Control = get_viewport().gui_get_focus_owner()
	var focused_le: bool = focused is LineEdit
	var kb_px: int = DisplayServer.virtual_keyboard_get_height()
	var signal_open: bool = kb_px > 0 or shrink > 8.0
	var now_ms: int = Time.get_ticks_msec()
	if focused_le and signal_open:
		_kb_seen_open = true
		_kb_confirmed_closed = false
		_kb_closed_since_ms = 0
	elif focused_le and _kb_seen_open and not _kb_confirmed_closed:
		if kb_px == 0 and shrink <= 8.0:
			if _kb_closed_since_ms == 0:
				_kb_closed_since_ms = now_ms
			elif now_ms - _kb_closed_since_ms > 900:
				_kb_confirmed_closed = true
		else:
			_kb_closed_since_ms = 0
	if not focused_le:
		_kb_seen_open = false
		_kb_confirmed_closed = false
		_kb_closed_since_ms = 0
	var kb_logical: float = 0.0
	if kb_px > 0:
		if shrink > 8.0:
			_kb_scale_hint = float(kb_px) / shrink
			kb_logical = shrink
		elif _kb_scale_hint > 0.0:
			kb_logical = float(kb_px) / _kb_scale_hint
		else:
			var scale_y: float = get_viewport().get_stretch_transform().y.length()
			kb_logical = float(kb_px) / scale_y if scale_y > 0.001 else 0.0
	if focused_le and not _kb_confirmed_closed:
		kb_logical = maxf(kb_logical, _max_view_h * 0.42)
	return maxf(0.0, kb_logical - shrink)


## Diagnostic snapshot for on-device keyboard verification. Logs sizes and
## rectangles only — never field text or PIN values.
func _kb_diag(reason: String) -> void:
	var view: Vector2 = get_viewport_rect().size
	var focused: Control = get_viewport().gui_get_focus_owner()
	var field_name: String = "none"
	var field_rect: String = "none"
	var inside: bool = true
	if focused is LineEdit and focused.is_inside_tree():
		var f := focused as Control
		field_name = f.name
		var fr: Rect2 = f.get_global_rect()
		field_rect = "(%.0f,%.0f %.0fx%.0f)" % [fr.position.x, fr.position.y, fr.size.x, fr.size.y]
		if is_instance_valid(_scroll):
			var sr: Rect2 = _scroll.get_global_rect()
			inside = fr.position.y >= sr.position.y - 1.0 and fr.end.y <= sr.end.y + 1.0
	var usable_bottom: float = view.y - _kb_lift
	_kb_diag_last = "KBDIAG %s reason=%s view=%.0fx%.0f max_h=%.0f kb_px=%d lift=%.0f usable_bottom=%.0f field=%s rect=%s scroll=%d inside=%s" % [
		name, reason, view.x, view.y, _max_view_h,
		DisplayServer.virtual_keyboard_get_height(), _kb_lift, usable_bottom,
		field_name, field_rect,
		_scroll.scroll_vertical if is_instance_valid(_scroll) else -1, str(inside)]
	print(_kb_diag_last)


func _process(_delta: float) -> void:
	if not is_instance_valid(_foot):
		return
	_update_login_state()
	var focused: Control = get_viewport().gui_get_focus_owner()
	var lift: float = _effective_kb_lift()
	if absf(lift - _kb_lift) > 3.0:
		_kb_lift = lift
		_kb_last_change_ms = Time.get_ticks_msec()
		_kb_settle_pending = true
		_apply_bottom_insets()
		_ensure_focus_visible.call_deferred()
		_kb_diag.call_deferred("lift")
	elif _kb_settle_pending and focused is LineEdit \
			and Time.get_ticks_msec() - _kb_last_change_ms > 350:
		# The IME finished animating: one final scroll with settled geometry,
		# instead of chasing every animation frame.
		_kb_settle_pending = false
		_ensure_focus_visible.call_deferred()
		_kb_diag.call_deferred("settle")


## Scrolls the given field (or the focused field) fully into the scroll
## viewport: its bottom sits just above the viewport's bottom edge (and
## therefore above the pinned strip and any lifted keyboard zone). The
## field's bottom edge has priority over keeping its label in frame at
## extreme shrink. Awaits one frame so geometry is post-layout, and takes
## Scrolls the given field (or the focused field) fully into the scroll
## viewport. Uses the container's own ensure logic (correct under its
## internal layout timing) after one settled frame; the field is passed
## explicitly from focus_entered so a deferred call cannot measure a
## stale focus owner.
func _ensure_focus_visible(field: Control = null) -> void:
	if not is_instance_valid(_scroll):
		return
	var target_field: Control = field
	if target_field == null:
		var owner: Control = get_viewport().gui_get_focus_owner()
		if owner is LineEdit:
			target_field = owner
	if target_field == null or not target_field.is_inside_tree():
		return
	await get_tree().process_frame
	if is_instance_valid(target_field) and is_instance_valid(_scroll):
		_scroll.ensure_control_visible(target_field)


func _build() -> void:
	var sz: Vector2 = get_viewport_rect().size
	var k: float = _k()
	var short: bool = sz.y < 400.0

	# ---- poster sky with soft clouds and the wave (Create Account's world)
	var sky := _SkyGradient.new()
	sky.top_color = Color("73BCE6")
	sky.bottom_color = Color("EAF6FC")
	sky.set_anchors_preset(Control.PRESET_FULL_RECT)
	sky.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(sky)

	var decor := SetupDecor.new()
	decor.k = k
	decor.set_anchors_preset(Control.PRESET_FULL_RECT)
	decor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(decor)

	# ---- pinned action strip: CREATE ACCOUNT (secondary) over LOG IN -----
	# Built first, like the registration screen's submit plate, and lifted
	# above the keyboard by _apply_bottom_insets when the IME is up.
	_create_btn = _secondary_btn(Localization.t("submit_profile"), "users", k)
	_create_btn.pressed.connect(func() -> void:
		AudioManager.sfx("select")
		Router.goto(Router.STUDENT_INFO_PATH, "slide"))
	_login_btn = _primary_cta(k)
	_cta_default_text = _login_btn.text
	_login_btn.pressed.connect(_on_login)
	# Both plates share the registration CTA's centred measure instead of
	# stretching edge to edge.
	var foot_btn_w: float = clampf(sz.x * 0.36, 320.0, 460.0 * k + 160.0)
	for b in [_create_btn, _login_btn]:
		(b as Button).custom_minimum_size.x = foot_btn_w
		(b as Button).size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_foot = MarginContainer.new()
	_foot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	var side: int = int(maxf(12.0, 18.0 * k))
	_foot.add_theme_constant_override("margin_left", side)
	_foot.add_theme_constant_override("margin_right", side)
	_foot.add_theme_constant_override("margin_bottom", 0)
	# Above the scroll content in draw order, like the registration screen.
	_foot.z_index = 20
	_foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_foot)
	var foot_col := VBoxContainer.new()
	foot_col.alignment = BoxContainer.ALIGNMENT_END
	foot_col.add_theme_constant_override("separation", int(maxf(8.0, 10.0 * k)))
	foot_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_foot.add_child(foot_col)
	foot_col.add_child(_create_btn)
	foot_col.add_child(_login_btn)

	# ---- the form, in a scroll view ---------------------------------------
	_scroll = ScrollContainer.new()
	_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	add_child(_scroll)
	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_left", side)
	pad.add_theme_constant_override("margin_right", side)
	pad.add_theme_constant_override("margin_top", int(8 * k))
	pad.add_theme_constant_override("margin_bottom", int(8 * k))
	_scroll.add_child(pad)

	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_BEGIN
	column.add_theme_constant_override("separation", 0)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pad.add_child(column)
	var spacer_top := Control.new()
	spacer_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(spacer_top)

	# ---- pill header overlapping the card ----------------------------------
	var card_w: float = clampf(sz.x * (0.78 if short else 0.54), 300.0, 620.0)
	var pill_w: float = clampf(card_w * 0.72, 220.0, 420.0)
	var pill_h: float = clampf(56.0 * k + 12.0, 44.0 if short else 56.0, 76.0)
	var blue_edge: int = ThemeFactory.stroke("thin") + 2
	var overlap_in: float = pill_h * 0.46
	var field_gap: int = (4 if short else int(maxf(8.0, 13.0 * k)))
	var row_gap: int = (2 if short else int(maxf(4.0, 6.0 * k)))

	var pill := HeaderPill.new()
	pill.k = k
	pill.overlap = overlap_in
	pill.show_plus = false
	pill.text = Localization.t("login_title").to_upper()
	pill.z_index = 5
	pill.custom_minimum_size = Vector2(pill_w, pill_h - overlap_in)
	pill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(pill)

	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FDFEFE")
	sb.set_corner_radius_all(int(maxf(16.0, 26.0 * k)))
	sb.content_margin_left = int(maxf(16.0 if short else 22.0, 30.0 * k))
	sb.content_margin_top = int(overlap_in + maxf(6.0, 8.0 * k))
	sb.content_margin_right = int(maxf(16.0 if short else 22.0, 30.0 * k))
	sb.content_margin_bottom = int(maxf(10.0 if short else 18.0, 24.0 * k))
	sb.border_width_left = blue_edge
	sb.border_width_right = blue_edge
	sb.border_width_top = blue_edge
	sb.border_width_bottom = blue_edge
	sb.border_color = AdventureHud.GOLD
	ThemeFactory.apply_shadow(sb, "raised", 0.22)
	card.add_theme_stylebox_override("panel", sb)
	card.custom_minimum_size = Vector2(card_w, 0)
	card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	card.z_index = 2
	column.add_child(card)

	var spacer_bottom := Control.new()
	spacer_bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(spacer_bottom)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(2.0, 3.0 * k)))
	card.add_child(vb)

	# ---- Student ID ---------------------------------------------------------
	vb.add_child(_field_label(Localization.t("student_id_label"), &"user", k))
	_id_input = RefUI.input_plate(Localization.t("student_id_placeholder"), k)
	_id_input.name = "StudentIdField"
	_id_input.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_id_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Typed text is never rewritten while typing; the code is normalised
	# (trimmed, upper-cased) at submit time, matching server validation.
	_id_input.text_changed.connect(func(_t: String) -> void: _on_field_changed())
	_id_input.text_submitted.connect(func(_t: String) -> void:
		if is_instance_valid(_pin_input):
			_pin_input.grab_focus())
	vb.add_child(_id_input)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, field_gap)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(gap)

	# ---- PIN -----------------------------------------------------------------
	vb.add_child(_field_label(Localization.t("enter_pin"), &"star", k))
	_pin_input = RefUI.input_plate(Localization.t("pin_placeholder"), k)
	_pin_input.name = "PinField"
	_pin_eye_btn = _attach_pin_eye(_pin_input, k)
	_pin_input.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pin_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pin_input.secret = true
	_pin_input.max_length = _PIN_LEN
	# Numeric pad for the PIN (LineEdit virtual keyboard type 2 = Number).
	_pin_input.set("virtual_keyboard_type", 2)
	_pin_input.text_changed.connect(func(_t: String) -> void: _on_pin_changed())
	_pin_input.text_submitted.connect(func(_t: String) -> void: _on_login())
	vb.add_child(_pin_input)

	gap = Control.new()
	gap.custom_minimum_size = Vector2(0, row_gap)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(gap)

	_error_label = _label("", maxi(12, ThemeFactory.fs("small", k)),
		ThemeFactory.COLORS["coral_700"], &"bold")
	_error_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_error_label.visible = false
	vb.add_child(_error_label)

	# Accounts already on this device: tapping one only fills its Student
	# ID (or starts its one-time ID setup). The PIN is still required.
	var device_profiles: Array = Profiles.all_profiles()
	if not device_profiles.is_empty():
		gap = Control.new()
		gap.custom_minimum_size = Vector2(0, field_gap)
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(gap)
		vb.add_child(_label(Localization.t("already_have_account"),
			maxi(11, ThemeFactory.fs("label", k)), ThemeFactory.COLORS["text_muted"], &"regular"))
		for p in device_profiles:
			var d: Dictionary = p as Dictionary
			var pid: String = str(d.get("id", ""))
			if pid.is_empty():
				continue
			var code: String = Profiles.student_code_for(pid)
			var name: String = str(d.get("display_name", "")).strip_edges()
			if name.is_empty():
				name = Localization.t("profile_not_set")
			var btn := _device_chip(k)
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if code.is_empty():
				btn.text = "%s · %s" % [name, Localization.t("setup_student_id")]
				btn.pressed.connect(func() -> void:
					AudioManager.sfx("select")
					Router.goto("%s?claim_profile_id=%s" % [Router.STUDENT_INFO_PATH, pid], "slide"))
			else:
				btn.text = "%s · %s" % [name, code]
				btn.pressed.connect(func() -> void:
					AudioManager.sfx("select")
					_id_input.text = code
					_on_field_changed()
					_pin_input.grab_focus())
			vb.add_child(btn)

	# Scroll the focused field into view the moment it takes focus.
	for f in [_id_input, _pin_input]:
		(f as LineEdit).focus_entered.connect(func() -> void:
			_ensure_focus_visible.call_deferred(f))

	# ---- back plate (top-left, above the scroll) -----------------------------
	var back_btn := _secondary_btn(Localization.t("back"), "back", k)
	back_btn.icon = load("res://assets/icons/lucide/back.svg") as Texture2D
	back_btn.expand_icon = true
	back_btn.add_theme_constant_override("icon_max_width", int(maxf(18.0, 22.0 * k)))
	back_btn.tooltip_text = Localization.t("back")
	back_btn.custom_minimum_size = Vector2(maxf(96.0, 124.0 * k), maxf(48.0, 52.0 * k))
	back_btn.set_anchors_preset(Control.PRESET_TOP_LEFT)
	back_btn.position = Vector2(maxf(10.0, 14.0 * k), maxf(10.0, 14.0 * k))
	back_btn.z_index = 30
	back_btn.pressed.connect(_on_back)
	add_child(back_btn)

	_apply_bottom_insets()


## The filled field label with its small glyph, in the small-caps label role
## the rest of the app uses (mirrors the registration screen).
func _field_label(text: String, glyph: StringName, k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var icon := AdventurePanel.Glyph.new()
	icon.kind = str(glyph)
	icon.color = AdventureHud.NAVY
	icon.stroke = maxf(1.4, 2.0 * k)
	var side: float = maxf(20.0, 24.0 * k)
	icon.custom_minimum_size = Vector2(side, side)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	var lab := UIKit.label(text, maxi(11, ThemeFactory.fs("label", k)),
		ThemeFactory.COLORS["text_dark"], &"black")
	lab.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(lab)
	return row


## The primary LOG IN plate: the registration screen's blue-and-gold CTA.
func _primary_cta(k: float) -> Button:
	var b := Button.new()
	b.text = Localization.t("login_title").to_upper()
	b.icon = load("res://assets/icons/lucide/next.svg") as Texture2D
	b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", int(maxf(22.0, 26.0 * k)))
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "button", maxi(13, int(round(21.0 * k))))
	b.custom_minimum_size = Vector2(0, maxf(52.0, 58.0 * k))
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.clip_text = true
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color", "font_disabled_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["white"])
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["blue_600"]
	sb.set_corner_radius_all(int(maxf(13.0, 16.0 * k)))
	sb.content_margin_left = int(maxf(14.0, 18.0 * k))
	sb.content_margin_right = int(maxf(14.0, 18.0 * k))
	sb.content_margin_top = int(maxf(5.0, 7.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 8.0 * k))
	sb.border_width_left = ThemeFactory.stroke("thin") + 2
	sb.border_width_right = ThemeFactory.stroke("thin") + 2
	sb.border_width_top = ThemeFactory.stroke("thin") + 2
	sb.border_width_bottom = ThemeFactory.stroke("thin") + 2
	sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	b.add_theme_stylebox_override("normal", sb)
	var hv := sb.duplicate() as StyleBoxFlat
	hv.bg_color = ThemeFactory.COLORS["blue_500"]
	b.add_theme_stylebox_override("hover", hv)
	var pr := sb.duplicate() as StyleBoxFlat
	pr.bg_color = ThemeFactory.COLORS["blue_700"]
	b.add_theme_stylebox_override("pressed", pr)
	var foc := sb.duplicate() as StyleBoxFlat
	foc.border_color = ThemeFactory.COLORS["cyan_500"]
	b.add_theme_stylebox_override("focus", foc)
	var dis := sb.duplicate() as StyleBoxFlat
	dis.bg_color = ThemeFactory.COLORS["charcoal_500"]
	dis.border_color = ThemeFactory.COLORS["charcoal_600"] if ThemeFactory.COLORS.has("charcoal_600") else ThemeFactory.COLORS["charcoal_500"]
	b.add_theme_stylebox_override("disabled", dis)
	b.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.0)
	return b


## The secondary plate (CREATE ACCOUNT / BACK): warm white with a blue
## border and navy text, so the primary action keeps the visual weight.
func _secondary_btn(text: String, _kind: String, k: float) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "button", maxi(12, int(round(17.0 * k))))
	b.custom_minimum_size = Vector2(0, maxf(48.0, 52.0 * k))
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.clip_text = true
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["blue_700"])
	b.add_theme_color_override("font_disabled_color", ThemeFactory.COLORS["text_muted"])
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FFFFFF")
	sb.set_corner_radius_all(int(maxf(13.0, 16.0 * k)))
	sb.content_margin_left = int(maxf(14.0, 18.0 * k))
	sb.content_margin_right = int(maxf(14.0, 18.0 * k))
	sb.content_margin_top = int(maxf(5.0, 7.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 8.0 * k))
	sb.border_width_left = ThemeFactory.stroke("thin") + 2
	sb.border_width_right = ThemeFactory.stroke("thin") + 2
	sb.border_width_top = ThemeFactory.stroke("thin") + 2
	sb.border_width_bottom = ThemeFactory.stroke("thin") + 2
	sb.border_color = ThemeFactory.COLORS["blue_600"]
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	b.add_theme_stylebox_override("normal", sb)
	var hv := sb.duplicate() as StyleBoxFlat
	hv.bg_color = Color("E3F0FF")
	b.add_theme_stylebox_override("hover", hv)
	var pr := sb.duplicate() as StyleBoxFlat
	pr.bg_color = Color("CFE4FF")
	b.add_theme_stylebox_override("pressed", pr)
	var foc := sb.duplicate() as StyleBoxFlat
	foc.border_color = ThemeFactory.COLORS["cyan_500"]
	b.add_theme_stylebox_override("focus", foc)
	var dis := sb.duplicate() as StyleBoxFlat
	dis.bg_color = Color("EEF1F5")
	dis.border_color = ThemeFactory.COLORS["charcoal_500"]
	b.add_theme_stylebox_override("disabled", dis)
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.0)
	return b


## One on-device account row: a quiet outlined chip that only fills the
## Student ID field (the PIN is still required).
func _device_chip(k: float) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, maxf(48.0, 52.0 * k))
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size", maxi(13, ThemeFactory.fs("small", k)))
	b.add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])
	b.add_theme_color_override("font_hover_color", ThemeFactory.COLORS["blue_700"])
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FFFFFF")
	sb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
	sb.content_margin_left = int(maxf(12.0, 16.0 * k))
	sb.content_margin_right = int(maxf(12.0, 16.0 * k))
	sb.content_margin_top = int(maxf(5.0, 7.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 8.0 * k))
	sb.border_width_left = ThemeFactory.stroke("thin")
	sb.border_width_right = ThemeFactory.stroke("thin")
	sb.border_width_top = ThemeFactory.stroke("thin")
	sb.border_width_bottom = ThemeFactory.stroke("thin")
	sb.border_color = ThemeFactory.COLORS["charcoal_500"]
	b.add_theme_stylebox_override("normal", sb)
	var hv := sb.duplicate() as StyleBoxFlat
	hv.bg_color = Color("E3F0FF")
	hv.border_color = ThemeFactory.COLORS["blue_600"]
	b.add_theme_stylebox_override("hover", hv)
	var pr := sb.duplicate() as StyleBoxFlat
	pr.bg_color = Color("CFE4FF")
	b.add_theme_stylebox_override("pressed", pr)
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.0)
	return b


## Attaches the show/hide eye toggle inside the right edge of a PIN field.
## The PIN stays masked by default; toggling only flips `secret` (text and
## caret are untouched) and never takes keyboard focus from the field.
func _attach_pin_eye(field: LineEdit, k: float) -> Button:
	var b := Button.new()
	b.name = field.name + "Eye"
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = Localization.t("show_pin")
	b.icon = load(EYE_ICON_PATH)
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", int(maxf(20.0, 24.0 * k)))
	for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color",
			"icon_focus_color", "icon_disabled_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["blue_700"])
	var side: float = maxf(44.0, 48.0 * k)
	b.anchor_left = 1.0
	b.anchor_right = 1.0
	b.anchor_top = 0.0
	b.anchor_bottom = 1.0
	b.offset_left = -side - 4.0
	b.offset_right = -4.0
	b.offset_top = 0.0
	b.offset_bottom = 0.0
	b.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	for pair in [["normal", Color(1, 1, 1, 0.0)], ["hover", Color("E3F0FF")],
			["pressed", Color("CFE4FF")], ["focus", Color(1, 1, 1, 0.0)]]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = pair[1]
		sb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
		b.add_theme_stylebox_override(pair[0], sb)
	b.pressed.connect(func() -> void: _toggle_pin_eye(field, b))
	field.add_child(b)
	return b


## Flips one PIN field between masked and revealed, swapping the eye icon
## to match. The entered digits are never altered.
func _toggle_pin_eye(field: LineEdit, btn: Button) -> void:
	field.secret = not field.secret
	btn.icon = load(EYE_OFF_ICON_PATH if not field.secret else EYE_ICON_PATH)
	btn.tooltip_text = Localization.t("hide_pin") if not field.secret \
		else Localization.t("show_pin")


func _on_pin_changed() -> void:
	if not is_instance_valid(_pin_input):
		return
	var digits: String = ""
	for ch in _pin_input.text:
		if ch >= "0" and ch <= "9":
			digits += ch
	if digits != _pin_input.text:
		_pin_input.text = digits
		_pin_input.caret_column = digits.length()
	_on_field_changed()


func _on_field_changed() -> void:
	if is_instance_valid(_error_label):
		_error_label.visible = false
	for f in [_id_input, _pin_input]:
		if is_instance_valid(f) and f is LineEdit:
			RefUI.input_plate_neutral(f, _k())
	_update_login_state()


## A Student ID in the issued permanent format (NP-XXXXXX, case-insensitive
## as typed; normalised only at submit time) plus a six-digit PIN.
func _login_form_is_valid() -> bool:
	if _id_input == null or _pin_input == null:
		return false
	var code: String = _id_input.text.strip_edges().to_upper()
	if code.length() != 9 or not code.begins_with("NP-"):
		return false
	for ch in code.substr(3):
		if not ((ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")):
			return false
	return _is_six_digit_pin(_pin_input.text)


func _is_six_digit_pin(pin: String) -> bool:
	var t: String = pin.strip_edges()
	if t.length() != _PIN_LEN:
		return false
	for ch in t:
		if ch < "0" or ch > "9":
			return false
	return true


## LOG IN is enabled only for a well-formed ID + six-digit PIN with no
## request already in flight. Submission itself still validates and shows
## the field-specific message (e.g. when attempted from the keyboard).
func _update_login_state() -> void:
	if _login_btn == null:
		return
	_login_btn.disabled = _busy or not _login_form_is_valid()


## Shows the in-flight label while a login request runs; restores the idle
## label (and the valid-only enable state) afterwards.
func _set_login_busy(busy: bool) -> void:
	if _login_btn == null:
		return
	_login_btn.text = Localization.t("logging_in").to_upper() if busy else _cta_default_text
	_update_login_state()


func _fail(field: LineEdit, message: String) -> void:
	_error_label.text = message
	_error_label.visible = true
	for f in [_id_input, _pin_input]:
		if is_instance_valid(f) and f is LineEdit:
			RefUI.input_plate_neutral(f, _k())
	if is_instance_valid(field):
		RefUI.input_plate_invalid(field, _k())
		Motion.shake(field, 7.0, 0.30)
		field.grab_focus()
	AudioManager.sfx("error")


func _on_login() -> void:
	if _busy:
		return
	var code: String = _id_input.text.strip_edges().to_upper()
	var pin_text: String = _pin_input.text.strip_edges()
	if code.is_empty():
		_fail(_id_input, Localization.t("login_failed"))
		return
	if pin_text.length() != _PIN_LEN:
		_fail(_pin_input, Localization.t("pin_invalid"))
		return
	_busy = true
	_set_login_busy(true)
	AudioManager.sfx("select")
	var result: Dictionary = await Profiles.login_with_credentials(code, pin_text)
	_busy = false
	_set_login_busy(false)
	if bool(result.get("ok", false)):
		AudioManager.sfx("confirm")
		Popups.toast(Localization.t("login_success"), _k())
		Router.goto(Router.CONCEPT_DAY_PATH, "scale")
		return
	var reason_key: String = str(result.get("reason_key", "login_failed"))
	_fail(_pin_input, Localization.t(reason_key))


func _on_back() -> void:
	AudioManager.sfx("back")
	var left: bool = await Router.go_back("slide")
	if not left:
		Router.goto("res://scenes/opening/opening.tscn", "slide")


func _label(text: String, size: int, color: Color, weight: StringName) -> Label:
	return UIKit.label(text, size, color, weight)


## Authentication decor, shared with the Create Account screen
## (scenes/student_info/student_info.gd): sky gradient, wave-and-cloud
## backdrop and the pill header, so both screens wear one identity.
class _SkyGradient extends TextureRect:
	var top_color: Color = Color("73BCE6")
	var bottom_color: Color = Color("EAF6FC")

	func _ready() -> void:
		stretch_mode = TextureRect.STRETCH_SCALE
		expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.45, 0.82, 1.0])
		g.colors = PackedColorArray([
			top_color.darkened(0.02),
			top_color.lerp(bottom_color, 0.35),
			top_color.lerp(bottom_color, 0.78),
			bottom_color])
		var tex := GradientTexture2D.new()
		tex.gradient = g
		tex.width = 8
		tex.height = 256
		texture = tex

## The decor layer: soft white cloud clusters and the blue wave along the
## bottom edge, rimmed with a thin gold crest. Quiet by construction - the
## form is the point of the screen.
class SetupDecor extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 80.0 or h < 80.0:
			return
		# Soft white cloud clusters, tucked into the corners.
		_cloud(Rect2(w * 0.065, h * 0.075, w * 0.185, h * 0.105), 0.85)
		_cloud(Rect2(w * 0.405, h * 0.055, w * 0.135, h * 0.085), 0.72)
		_cloud(Rect2(w * 0.715, h * 0.075, w * 0.225, h * 0.115), 0.80)
		_cloud(Rect2(w * 0.050, h * 0.425, w * 0.125, h * 0.075), 0.55)
		_cloud(Rect2(w * 0.815, h * 0.430, w * 0.145, h * 0.080), 0.60)
		# Two broad, soft white arcs so the sky reads as light, not as wallpaper.
		draw_arc(Vector2(w * 1.02, -h * 0.04), h * 0.32, PI * 0.75, PI * 1.20,
			32, Color(1, 1, 1, 0.30), h * 0.038, true)
		draw_arc(Vector2(-w * 0.02, h * 0.16), h * 0.30, -0.30, 0.55,
			32, Color(1, 1, 1, 0.28), h * 0.034, true)

		# The bottom wave: a wide blue band with a faint instrument grid.
		var wave_h: float = maxf(h * 0.135, 34.0 * k)
		var top_y: float = h - wave_h
		var pts6 := PackedVector2Array()
		pts6.append(Vector2(0.0, h))
		pts6.append(Vector2(0.0, top_y + wave_h * 0.35))
		pts6.append(Vector2(w * 0.20, top_y + wave_h * 0.10))
		pts6.append(Vector2(w * 0.42, top_y + wave_h * 0.28))
		pts6.append(Vector2(w * 0.63, top_y + wave_h * 0.02))
		pts6.append(Vector2(w * 0.84, top_y + wave_h * 0.22))
		pts6.append(Vector2(w, top_y + wave_h * 0.06))
		pts6.append(Vector2(w, h))
		draw_colored_polygon(pts6, Color("#2B82D6"))
		# A thin gold line riding the wave crest.
		var crest := PackedVector2Array([
			Vector2(0.0, top_y + wave_h * 0.35),
			Vector2(w * 0.20, top_y + wave_h * 0.10),
			Vector2(w * 0.42, top_y + wave_h * 0.28),
			Vector2(w * 0.63, top_y + wave_h * 0.02),
			Vector2(w * 0.84, top_y + wave_h * 0.22),
			Vector2(w, top_y + wave_h * 0.06)])
		for i in crest.size() - 1:
			draw_line(crest[i], crest[i + 1], AdventureHud.GOLD_LIGHT,
				maxf(1.5, 2.0 * k), true)
		# The grid, low enough to read as texture on the wave.
		var grid_step: float = maxf(18.0, 26.0 * k)
		var grid := Color(1, 1, 1, 0.10)
		var gx := 0.0
		while gx < w:
			draw_line(Vector2(gx, top_y + 6.0), Vector2(gx, h), grid, 1.0)
			gx += grid_step
		var gy := top_y + grid_step
		while gy < h:
			draw_line(Vector2(0.0, gy), Vector2(w, gy), grid, 1.0)
			gy += grid_step

	func _cloud(box: Rect2, alpha: float) -> void:
		var c := Color(1, 1, 1, alpha)
		draw_circle(Vector2(box.position.x + box.size.x * 0.30, box.position.y + box.size.y * 0.62), box.size.y * 0.55, c)
		draw_circle(Vector2(box.position.x + box.size.x * 0.52, box.position.y + box.size.y * 0.38), box.size.y * 0.72, c)
		draw_circle(Vector2(box.position.x + box.size.x * 0.74, box.position.y + box.size.y * 0.62), box.size.y * 0.55, c)
		draw_circle(Vector2(box.position.x + box.size.x * 0.52, box.position.y + box.size.y * 0.72), box.size.y * 0.52, c)

## The pill-shaped CREATE ACCOUNT header: a blue stadium with a gold border, a
## badge at the left edge (a blue disc in a gold ring with a white user-plus
## glyph), the CREATE ACCOUNT word centred, and two quiet fans of gold rays
## either side - all drawn so the control keeps the same type treatment as
## the rest of the world.
class HeaderPill extends Control:
	var k: float = 1.0
	var text: String = "CREATE ACCOUNT"
	## The badge plus-glyph: shown for account creation, hidden for login.
	var show_plus: bool = true
	## Pixels drawn below the control's layout height, so the pill can
	## overhang the card's top border while still taking minimal space in
	## the column that lays it out.
	var overlap: float = 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y + overlap
		if w < 80.0 or h < 24.0:
			return
		var pill := Rect2(0.0, 0.0, w, h)
		var radius: float = h * 0.5
		# Cast.
		RefArt.fill_round(self, Rect2(2.0, 4.0, w - 4.0, h - 4.0), radius,
			Color(0.0, 0.0, 0.0, 0.30))
		# Gold rim, then the blue body inset inside it.
		RefArt.fill_round(self, pill, radius, AdventureHud.GOLD)
		RefArt.fill_round(self, pill.grow(-maxf(2.5, 3.5 * k)),
			maxf(1.0, radius - maxf(2.5, 3.5 * k)),
			ThemeFactory.COLORS["blue_600"])
		# Warm highlight along the top of the pill.
		var gloss := pill.grow(-maxf(3.0, 4.5 * k))
		gloss.size.y = gloss.size.y * 0.40
		RefArt.fill_round(self, gloss, gloss.size.y * 0.5,
			Color(1.0, 1.0, 1.0, 0.10))
		# Gold rays fanning out on both sides.
		for dir in [-1, 1]:
			var bx: float = 0.0 if dir < 0 else w
			for dy in [-1.5, -0.55, 0.0, 0.55, 1.5]:
				draw_line(Vector2(bx, h * 0.5),
					Vector2(bx + dir * (h * 0.30 + absf(dy) * h * 0.10),
						h * 0.5 + dy * h * 0.28),
					AdventureHud.GOLD, maxf(1.8, 2.4 * k), true)
		# The badge, seated over the pill's left edge.
		var badge_d: float = h * 0.92
		var badge_c := Vector2(w * 0.085 + badge_d * 0.42, h * 0.5)
		var badge_r: float = badge_d * 0.5
		draw_circle(badge_c, badge_r + maxf(1.6, 2.0 * k), AdventureHud.GOLD)
		draw_circle(badge_c, badge_r, ThemeFactory.COLORS["blue_600"])
		draw_arc(badge_c, badge_r * 0.86, PI * 1.05, PI * 1.95, 10,
			AdventureHud.GOLD_LIGHT, maxf(1.1, 1.4 * k), true)
		var white := Color(1, 1, 1, 0.96)
		var s: float = badge_r * 0.46
		var lw: float = maxf(1.6, 2.0 * k)
		# Head and shoulders glyph.
		draw_circle(badge_c + Vector2(0.0, -s * 0.40), s * 0.38, white)
		var body := PackedVector2Array([
			badge_c + Vector2(-s * 0.72, s * 0.68),
			badge_c + Vector2(-s * 0.72, s * 0.16),
			badge_c + Vector2(-s * 0.20, -s * 0.22),
			badge_c + Vector2(s * 0.20, -s * 0.22),
			badge_c + Vector2(s * 0.72, s * 0.16),
			badge_c + Vector2(s * 0.72, s * 0.68)])
		draw_polyline(body, white, lw, true)
		if show_plus:
			# Plus glyph to the badge's upper right.
			var plus_c := badge_c + Vector2(s * 0.86, -s * 0.70)
			var plus_r: float = s * 0.30
			draw_line(plus_c + Vector2(0.0, -plus_r), plus_c + Vector2(0.0, plus_r),
				white, lw, true)
			draw_line(plus_c + Vector2(-plus_r, 0.0), plus_c + Vector2(plus_r, 0.0),
				white, lw, true)
		# The word, centred in the pill body past the badge.
		var f := ThemeFactory.font(&"black")
		var fs: int = maxi(14, int(round(21.0 * k)))
		var text_w: float = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var max_w: float = w - (badge_c.x + badge_r) - w * 0.055
		while fs > 11 and text_w > max_w:
			fs -= 1
			text_w = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var x: float = badge_c.x + badge_r + (w - (badge_c.x + badge_r) - text_w) * 0.5
		var ty: float = h * 0.5 + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
		draw_string(f, Vector2(x, ty), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			ThemeFactory.COLORS["white"])

