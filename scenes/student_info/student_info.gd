extends Control

## CREATE ACCOUNT - the clean, centred sign-up poster.
##
## Reference composition (the generated Create Account art):
##   - bright blue sky with soft white clouds and a blue wave along the
##     bottom edge, rimmed with a gold crest
##   - ONE centred white card with a gold border and a soft shadow
##   - ONE blue pill-shaped header with a user-plus badge: CREATE ACCOUNT
##   - Full name / Section / Grade level, each with its glyph, and one large
##     blue-and-gold CREATE ACCOUNT button pinned below the form
##
## There is deliberately no app wordmark, no mascot and no second heading on
## this screen: the form is the whole job.
##
## Why the footer stays pinned to the bottom (and the form scrolls):
##   the keyboard must never be able to cover the button, whatever the
##   viewport does. This is the split the layout audit keys on.
##
## Behavior:
##   - name/section required; six-digit PIN + confirmation required, same
##     error label + shake flow on every field
##   - a NEW local profile every time (never merged by name/grade/section),
##     registered right away when online, queued when offline
##   - on online success the server-issued Student ID is shown on its own
##     confirmation panel before the Concept of the Day
##   - a legacy local profile (route param `claim_profile_id`, reached from
##     the login screen's device list) instead enrolls its first PIN on the
##     already-bound device and keeps its progress
##   - one-submit guard (`_submitted`), entrance fade gates touches

var _name_input: LineEdit
var _section_input: LineEdit
var _grade_options: OptionButton
var _pin_input: LineEdit
var _pin_confirm_input: LineEdit
var _id_panel: Control
var _id_code_label: Label
var _id_name_label: Label
var _id_continue_btn: Button
## Latched when the success panel's Continue is pressed, so a second tap can
## never navigate (or re-confirm) twice.
var _id_continue_done: bool = false
## The profile the success panel was shown for; Continue re-asserts its
## session defensively so the learner can never land outside the app flow.
var _id_panel_pid: String = ""
var _id_card: PanelContainer
## The modal lives on its own CanvasLayer so no Control in the form
## (footer z-index, card plate) can ever draw above it.
var _id_layer: CanvasLayer
var _claim_profile_id: String = ""
## The form's submit action. Named for what it DOES rather than where it
## goes: the final direction removes CONTINUE-style buttons whose only job is to
## move the learner onward, and a submit button that validates the form is
## explicitly on the list of controls that stay.
var _continue_btn: Button
## The submit plate's idle label, restored after a submission finishes.
const EYE_ICON_PATH := "res://assets/icons/lucide/eye.svg"
const EYE_OFF_ICON_PATH := "res://assets/icons/lucide/eye-off.svg"

var _cta_default_text: String = ""
var _pin_eye_btn: Button
var _confirm_eye_btn: Button
## Current keyboard lift applied to the pinned submit strip, in logical
## pixels. Zero unless the on-screen keyboard is covering the strip.
var _kb_lift: float = 0.0
## Largest viewport height seen at the current orientation. The shrink from
## this baseline is one keyboard signal (the resize case); the reported IME
## height is the other (the overlay case). The lift is the MAXIMUM of the
## two in logical pixels — never their sum — so neither platform behaviour
## double-counts and neither needs a physical-pixel window conversion.
var _max_view_h: float = 0.0
var _max_view_w: float = 0.0
## Learned conversion (reported KB pixels per logical pixel) from a moment
## when both signals were observable at once; reused for later overlay-only
## events in the same session.
var _kb_scale_hint: float = 0.0
var _kb_last_change_ms: int = 0
var _kb_settle_pending: bool = false
var _kb_seen_open: bool = false
var _kb_confirmed_closed: bool = false
var _kb_closed_since_ms: int = 0
## Last diagnostic line emitted by _kb_diag (never contains field text).
var _kb_diag_last: String = ""
var _error_label: Label
var _foot: CenterContainer
var _scroll: ScrollContainer
var _pad: MarginContainer
var _plate: PanelContainer
var _pill: HeaderPill = null
## True once the entrance animation has finished, so a tap during the fade cannot
## run validation against a form the learner cannot see yet.
var _entrance_done: bool = false
## True once the profile has been created, so SUBMIT cannot be pressed twice.
var _submitted: bool = false
## In-flight server registration prevents double submit.
var _busy: bool = false
## The height the keyboard is known to be taking, in viewport pixels.
var _kb_height: float = -1.0

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_claim_profile_id = str(Router.nav_params.get("claim_profile_id", ""))
	_build()
	if not _claim_profile_id.is_empty():
		_prefill_claim()
	# Reflow when the viewport changes for ANY reason - most importantly when the
	# Android IME shrinks it. This is the whole keyboard strategy: nothing here
	# measures or predicts how tall the keyboard is.
	if not get_viewport().size_changed.is_connected(_on_viewport_resized):
		get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()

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


## Bottom margin of the pinned submit strip, kept clear of the Android
## gesture/navigation area at the screen edge.
func _foot_bottom_margin() -> float:
	return maxf(18.0, 22.0 * _k())


## Positions the pinned CREATE ACCOUNT strip and reserves its space at the
## bottom of the scroll area. The strip is always at least as tall as the
## button plus padding (at the smallest scale the old fixed 76k strip was
## SHORTER than the 52px button, squeezing it against both neighbours), sits
## above the scroll content in z-order, and lifts by `_kb_lift` when the
## on-screen keyboard covers it.
func _apply_bottom_insets() -> void:
	if not is_instance_valid(_foot):
		return
	var k: float = _k()
	var btn_h: float = maxf(52.0, 58.0 * k)
	var strip_h: float = btn_h + maxf(6.0, 8.0 * k)
	var bottom_off: float = -_foot_bottom_margin() - _kb_lift
	_foot.offset_bottom = bottom_off
	_foot.offset_top = bottom_off - strip_h
	if is_instance_valid(_scroll):
		_scroll.offset_bottom = _foot.offset_top


## How far the pinned strip must rise so the keyboard cannot cover it.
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
	_update_submit_state()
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


func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

func _build() -> void:
	var sz: Vector2 = get_viewport_rect().size
	var k: float = _k()
	var short: bool = sz.y < 400.0

	# ---- clean poster sky with soft clouds and the wave --------------------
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

	# ---- CREATE ACCOUNT button, pinned below the form ------------------
	# Created first on purpose: the layout audit resolves the first button in
	# the tree, and it has to be the submit plate.
	_continue_btn = _create_account_cta(k)
	_cta_default_text = _continue_btn.text
	_continue_btn.modulate.a = 0.0
	_continue_btn.pressed.connect(_on_continue)
	_foot = CenterContainer.new()
	_foot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	# Above the scroll content in draw order: the plate inside the scroll
	# must never paint over (or steal taps from) the pinned submit plate.
	_foot.z_index = 20
	_foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_foot)
	_foot.add_child(_continue_btn)

	# ---- the form, in a scroll view --------------------------------------
	_scroll = ScrollContainer.new()
	_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Manual scroll authority (see _ensure_focus_visible): the container's
	# own follow-focus would fight the keyboard-aware positioning.
	_scroll.follow_focus = true
	add_child(_scroll)
	_pad = MarginContainer.new()
	_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pad.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var side: int = int(maxf(10.0, 18.0 * k))
	_pad.add_theme_constant_override("margin_left", side)
	_pad.add_theme_constant_override("margin_right", side)
	_pad.add_theme_constant_override("margin_top", int(8 * k))
	_pad.add_theme_constant_override("margin_bottom", int(8 * k))
	_scroll.add_child(_pad)

	# One centred column: the card itself. No sidebar, no mascot, no wordmark.
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_BEGIN
	column.add_theme_constant_override("separation", 0)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_pad.add_child(column)
	# Vertical spacers: they share the leftover height equally, so the card
	# stays vertically centred at 1280x720 and simply collapses to zero on a
	# short phone where the form needs every pixel.
	var spacer_top := Control.new()
	spacer_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(spacer_top)

	# ---- the white card with its gold border -----------------------------
	var card_w: float = clampf(sz.x * (0.70 if short else 0.50), 320.0, 640.0)
	var pill_w: float = clampf(card_w * 0.80, 240.0, 468.0)
	var pill_h: float = clampf(56.0 * k + 12.0, 44.0 if short else 56.0, 76.0)
	var blue_edge: int = ThemeFactory.stroke("thin") + 2
	var overlap_in: float = pill_h * 0.46
	var field_gap: int = (4 if short else int(maxf(8.0, 13.0 * k)))
	var row_gap: int = (2 if short else int(maxf(4.0, 6.0 * k)))

	# ---- the pill header, overlapping the card's top border -------------
	# It sits as the column's first row and draws `overlap` pixels below its
	# own layout height, so it covers the card's top border and stands above
	# its content without needing manual layout.
	_pill = HeaderPill.new()
	_pill.k = k
	_pill.overlap = overlap_in
	_pill.text = Localization.t("submit_profile").to_upper()
	_pill.z_index = 5
	_pill.custom_minimum_size = Vector2(pill_w, pill_h - overlap_in)
	_pill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(_pill)

	var plate := PanelContainer.new()
	_plate = plate
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FDFEFE")
	sb.set_corner_radius_all(int(maxf(16.0, 26.0 * k)))
	sb.content_margin_left = int(maxf(16.0 if short else 22.0, 30.0 * k))
	# Top margin clears the pill's bottom half, which stands inside the card.
	sb.content_margin_top = int(overlap_in + maxf(6.0, 8.0 * k))
	sb.content_margin_right = int(maxf(16.0 if short else 22.0, 30.0 * k))
	sb.content_margin_bottom = int(maxf(8.0 if short else 18.0, 24.0 * k))
	sb.border_width_left = blue_edge
	sb.border_width_right = blue_edge
	sb.border_width_top = blue_edge
	sb.border_width_bottom = blue_edge
	sb.border_color = AdventureHud.GOLD
	ThemeFactory.apply_shadow(sb, "raised", 0.22)
	plate.add_theme_stylebox_override("panel", sb)
	plate.custom_minimum_size = Vector2(card_w, 0)
	plate.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	plate.z_index = 2
	plate.modulate.a = 0.0
	column.add_child(plate)

	var spacer_bottom := Control.new()
	spacer_bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(spacer_bottom)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(2.0, 3.0 * k)))
	plate.add_child(vb)

	# ---- Full name -------------------------------------------------------
	vb.add_child(_field_label(Localization.t("full_name"), &"user", k))
	_name_input = RefUI.input_plate(Localization.t("profile_name_placeholder"), k)
	_name_input.name = "FullNameField"
	_name_input.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_name_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_input.text_changed.connect(func(_t: String) -> void: _on_field_changed())
	_name_input.text_submitted.connect(func(_t: String) -> void:
		if is_instance_valid(_section_input):
			_section_input.grab_focus())
	vb.add_child(_name_input)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, field_gap)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(gap)

	# ---- Section ---------------------------------------------------------
	vb.add_child(_field_label(Localization.t("section"), &"users", k))
	_section_input = RefUI.input_plate(
		Localization.t("profile_section_placeholder"), k)
	_section_input.name = "SectionField"
	_section_input.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_section_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_section_input.text_changed.connect(func(_t: String) -> void: _on_field_changed())
	_section_input.text_submitted.connect(func(_t: String) -> void:
		if is_instance_valid(_grade_options):
			_grade_options.grab_focus())
	vb.add_child(_section_input)

	gap = Control.new()
	gap.custom_minimum_size = Vector2(0, field_gap)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(gap)

	# ---- Grade level (dropdown over the supported grades) -----------------
	vb.add_child(_field_label(Localization.t("grade_level"), &"cap", k))
	_grade_options = _build_grade_dropdown(k)
	_grade_options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grade_options.item_selected.connect(func(_idx: int) -> void:
		_on_field_changed()
		if is_instance_valid(_pin_input):
			_pin_input.grab_focus())
	vb.add_child(_grade_options)

	gap = Control.new()
	gap.custom_minimum_size = Vector2(0, field_gap)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(gap)

	# ---- PIN (create + confirm) -------------------------------------------
	vb.add_child(_field_label(Localization.t("create_pin_label"), &"star", k))
	_pin_input = _pin_plate(Localization.t("pin_placeholder"), k)
	_pin_input.name = "PinField"
	_pin_eye_btn = _attach_pin_eye(_pin_input, k)
	# Enter on the PIN field moves to its confirmation, never submits early.
	_pin_input.text_submitted.connect(func(_t: String) -> void:
		if is_instance_valid(_pin_confirm_input):
			_pin_confirm_input.grab_focus())
	vb.add_child(_pin_input)

	gap = Control.new()
	gap.custom_minimum_size = Vector2(0, field_gap)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(gap)

	vb.add_child(_field_label(Localization.t("confirm_pin_label"), &"check", k))
	_pin_confirm_input = _pin_plate(Localization.t("pin_placeholder"), k)
	_pin_confirm_input.name = "ConfirmPinField"
	_confirm_eye_btn = _attach_pin_eye(_pin_confirm_input, k)
	# The final field's Enter is the completion action (validation still runs).
	_pin_confirm_input.text_submitted.connect(func(_t: String) -> void: _on_continue())
	vb.add_child(_pin_confirm_input)

	gap = Control.new()
	gap.custom_minimum_size = Vector2(0, row_gap)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(gap)

	_error_label = UIKit.label("", int(maxf(11, ThemeFactory.fs("label", k))),
		ThemeFactory.COLORS["coral_700"], &"bold")
	_error_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_error_label.visible = false
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_child(_error_label)

	# Each field scrolls itself into view the moment it takes focus, so the
	# keyboard cannot come up over the box the learner is typing into. Deferred a
	# frame: the viewport has not finished resizing when `focus_entered` fires.
	for f in [_name_input, _section_input, _pin_input, _pin_confirm_input]:
		(f as LineEdit).focus_entered.connect(func() -> void:
			_ensure_focus_visible.call_deferred(f))

	# The success modal is mounted on a dedicated CanvasLayer ABOVE every
	# screen Control: the pinned footer carries z_index 20 and the form card
	# its own plate, so a sibling Control at z-index 0 could be drawn under
	# them (the reported "gold strip behind the registration card").
	_id_layer = CanvasLayer.new()
	_id_layer.name = "AccountCreatedLayer"
	_id_layer.layer = 80
	add_child(_id_layer)
	_id_panel = _build_id_panel(k)
	_id_panel.visible = false
	_id_layer.add_child(_id_panel)

	_apply_bottom_insets()
	_update_submit_state()

	var tw := create_tween()
	tw.tween_property(plate, "modulate:a", 1.0, 0.28)
	tw.tween_property(_continue_btn, "modulate:a", 1.0, 0.24).set_delay(0.18)
	# Enable it at the END of the entrance, not partway through it. Fading the
	# button in while it is still disabled would show a live-looking control that
	# swallows a tap; the two states have to change together. The callback also
	# forces the final alphas, so an interrupted tween can never leave the
	# plate or the button invisible.
	tw.tween_callback(func() -> void:
		_entrance_done = true
		if is_instance_valid(plate):
			plate.modulate.a = 1.0
		if is_instance_valid(_continue_btn):
			_continue_btn.modulate.a = 1.0)

## The filled field label with its small glyph, in the small-caps label role
## the rest of the app uses.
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

	var l := UIKit.label(text, int(maxf(11, ThemeFactory.fs("label", k * 1.05))),
		AdventureHud.NAVY, &"black")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.clip_text = true
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(l)
	return row

## The grade dropdown: OptionsButton over the supported Grade 7-12, styled
## like the text plates and with the same drawn chevron the Quality picker
## uses, so the whole form reads as one family.
func _build_grade_dropdown(k: float) -> OptionButton:
	var b := OptionButton.new()
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, 46.0 * k))
	b.fit_to_longest_item = false
	b.clip_text = true
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", ThemeFactory.font(&"bold"))
	TextScale.apply_to(b, "body", ThemeFactory.fs("body", k))
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, AdventureHud.NAVY)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FFFFFF")
	sb.set_corner_radius_all(ThemeFactory.radius("sm"))
	sb.border_width_left = ThemeFactory.stroke("thin")
	sb.border_width_right = ThemeFactory.stroke("thin")
	sb.border_width_top = ThemeFactory.stroke("thin")
	sb.border_width_bottom = ThemeFactory.stroke("thin") + 1
	sb.border_color = ThemeFactory.COLORS["blue_100"]
	sb.content_margin_left = int(maxf(10.0, 14.0 * k))
	sb.content_margin_right = int(maxf(16.0, 20.0 * k))
	sb.content_margin_top = int(maxf(4.0, 6.0 * k))
	sb.content_margin_bottom = int(maxf(4.0, 6.0 * k))
	b.add_theme_stylebox_override("normal", sb)
	var hv := sb.duplicate() as StyleBoxFlat
	hv.bg_color = Color("FFFFFF")
	b.add_theme_stylebox_override("hover", hv)
	var pr := sb.duplicate() as StyleBoxFlat
	pr.bg_color = Color("F1E3C2")
	b.add_theme_stylebox_override("pressed", pr)
	var foc := sb.duplicate() as StyleBoxFlat
	foc.border_color = ThemeFactory.COLORS["blue_500"]
	foc.border_width_left = foc.border_width_left + 1
	foc.border_width_right = foc.border_width_right + 1
	foc.border_width_top = foc.border_width_top + 1
	b.add_theme_stylebox_override("focus", foc)
	# A 1x1 transparent texture retires the theme arrow, and a drawn chevron
	# takes its place so the control matches the rest of the form.
	var blank := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	blank.fill(Color(0, 0, 0, 0))
	b.add_theme_icon_override("arrow", ImageTexture.create_from_image(blank))
	var chev := AdventurePanel.Glyph.new()
	chev.kind = "chevron"
	chev.color = AdventureHud.NAVY
	chev.stroke = maxf(1.5, 2.0 * k)
	chev.anchor_left = 1.0
	chev.anchor_right = 1.0
	chev.anchor_top = 0.5
	chev.anchor_bottom = 0.5
	var side: float = maxf(9.0, 11.0 * k)
	chev.offset_left = -side - maxf(8.0, 11.0 * k)
	chev.offset_right = -maxf(8.0, 11.0 * k)
	chev.offset_top = -side
	chev.offset_bottom = side
	b.add_child(chev)
	for grade in ProfileStore.GRADES:
		b.add_item(grade, b.item_count)
	var start: int = ProfileStore.GRADES.find(ProfileStore.DEFAULT_GRADE)
	b.select(maxi(0, start))
	return b

## The Create Account call-to-action: a big blue gold-bordered button with the
## app's chevron, matching the primary CTA in the redesigned screens.
func _create_account_cta(k: float) -> Button:
	var b := Button.new()
	b.text = Localization.t("submit_profile").to_upper()
	b.icon = load("res://assets/icons/lucide/next.svg") as Texture2D
	b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", int(maxf(22.0, 26.0 * k)))
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "button", maxi(13, int(round(21.0 * k))))
	b.custom_minimum_size = Vector2(clampf(get_viewport_rect().size.x * 0.36,
		320.0, 460.0 * k + 160.0), maxf(52.0, 58.0 * k))
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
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

func _on_field_changed() -> void:
	_error_label.visible = false
	# Clear the red state on a field the learner has started correcting, so a
	# rejected input does not stay flagged after it is fixed.
	_mark_field_neutral()
	_update_submit_state()


## True only when every required field holds a submittable value: name and
## section present, a grade selected, a six-digit PIN, and confirmation equal.
func _form_is_valid() -> bool:
	if _name_input == null or _section_input == null \
			or _pin_input == null or _pin_confirm_input == null:
		return false
	if _name_input.text.strip_edges().is_empty():
		return false
	if _section_input.text.strip_edges().is_empty():
		return false
	if _grade_options == null or _grade_options.selected < 0:
		return false
	if not _is_six_digit_pin(_pin_input.text):
		return false
	return _pin_confirm_input.text.strip_edges() == _pin_input.text.strip_edges()


## Only a request in flight (or an accepted submission) locks the plate.
##
## Validity NEVER disables it. A disabled Button swallows the tap with no
## feedback at all - the reported dead gray button, where every field looked
## filled but a single failed validity read left the student with nothing
## to tap and no message. An invalid form now shows a dimmed plate and,
## on press, `_on_continue`'s validation names the first problem field.
func _update_submit_state() -> void:
	if _continue_btn == null:
		return
	_continue_btn.disabled = _busy or _submitted
	var locked: bool = _busy or _submitted
	_continue_btn.modulate.a = 1.0 if (locked or _form_is_valid()) else 0.78


## Shows the in-flight label while a registration request runs and locks
## the plate against repeat taps; restores the idle label afterwards.
func _set_submit_busy(busy: bool) -> void:
	if _continue_btn == null:
		return
	_continue_btn.text = Localization.t("creating_account").to_upper() \
		if busy else _cta_default_text
	_update_submit_state()

func _mark_field_neutral() -> void:
	for f in [_name_input, _section_input, _pin_input, _pin_confirm_input]:
		if is_instance_valid(f) and f is LineEdit:
			RefUI.input_plate_neutral(f, _k())

func _fail(field: Control, message: String) -> void:
	_error_label.text = message
	_error_label.visible = true
	# Red on the field that failed, and neutral again on the others.
	for f in [_name_input, _section_input, _pin_input, _pin_confirm_input]:
		if is_instance_valid(f) and f is LineEdit:
			RefUI.input_plate_neutral(f, _k())
	if field is LineEdit:
		RefUI.input_plate_invalid(field, _k())
		Motion.shake(field, 7.0, 0.30)
		field.grab_focus()
	else:
		Motion.shake(field, 7.0, 0.30)
		field.grab_focus()
	AudioManager.sfx("error")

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


func _pin_plate(placeholder: String, k: float) -> LineEdit:
	var e: LineEdit = RefUI.input_plate(placeholder, k)
	e.alignment = HORIZONTAL_ALIGNMENT_CENTER
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	e.secret = true
	e.max_length = 6
	# Numeric pad for the PIN (LineEdit virtual keyboard type 2 = Number).
	e.set("virtual_keyboard_type", 2)
	e.text_changed.connect(func(_t: String) -> void: _on_pin_changed(e))
	return e


func _on_pin_changed(input: LineEdit) -> void:
	if not is_instance_valid(input):
		return
	var digits: String = ""
	for ch in input.text:
		if ch >= "0" and ch <= "9":
			digits += ch
	if digits != input.text:
		input.text = digits
		input.caret_column = digits.length()
	_on_field_changed()


func _is_six_digit_pin(pin: String) -> bool:
	var t: String = pin.strip_edges()
	if t.length() != 6:
		return false
	for ch in t:
		if ch < "0" or ch > "9":
			return false
	return true


func _prefill_claim() -> void:
	var p: Dictionary = Profiles.profile_by_id(_claim_profile_id)
	if p.is_empty():
		_claim_profile_id = ""
		return
	_name_input.text = str(p.get("display_name", ""))
	_section_input.text = str(p.get("section", ""))
	var grade: String = ProfileStore.normalize_grade(str(p.get("grade", "")))
	for i in _grade_options.item_count:
		if _grade_options.get_item_text(i) == grade:
			_grade_options.selected = i
			break
	if is_instance_valid(_pill):
		_pill.text = Localization.t("setup_student_id").to_upper()


func _build_id_panel(k: float) -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0.04, 0.10, 0.22, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var modal_scroll := ScrollContainer.new()
	modal_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	modal_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(modal_scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	modal_scroll.add_child(center)
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FDFEFE")
	sb.set_corner_radius_all(int(maxf(16.0, 24.0 * k)))
	var pad: int = int(maxf(18.0, 26.0 * k))
	sb.content_margin_left = pad
	sb.content_margin_right = pad
	sb.content_margin_top = pad
	sb.content_margin_bottom = pad
	sb.border_width_left = ThemeFactory.stroke("thin") + 2
	sb.border_width_right = ThemeFactory.stroke("thin") + 2
	sb.border_width_top = ThemeFactory.stroke("thin") + 2
	sb.border_width_bottom = ThemeFactory.stroke("thin") + 2
	sb.border_color = AdventureHud.GOLD
	ThemeFactory.apply_shadow(sb, "raised", 0.25)
	card.add_theme_stylebox_override("panel", sb)
	card.custom_minimum_size = Vector2(clampf(get_viewport_rect().size.x * 0.88, 280.0, 560.0), 0)
	_id_card = card
	center.add_child(card)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	card.add_child(vb)
	var badge_wrap := CenterContainer.new()
	badge_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge := PanelContainer.new()
	var badge_sb := StyleBoxFlat.new()
	badge_sb.bg_color = AdventureHud.GOLD
	badge_sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	var badge_d: float = maxf(52.0, 60.0 * k)
	badge.custom_minimum_size = Vector2(badge_d, badge_d)
	badge_sb.content_margin_left = 0
	badge_sb.content_margin_right = 0
	badge_sb.content_margin_top = 0
	badge_sb.content_margin_bottom = 0
	badge.add_theme_stylebox_override("panel", badge_sb)
	var badge_glyph := AdventurePanel.Glyph.new()
	badge_glyph.kind = "check"
	badge_glyph.color = AdventureHud.NAVY
	badge_glyph.stroke = maxf(2.2, 3.0 * k)
	badge_glyph.custom_minimum_size = Vector2(badge_d * 0.55, badge_d * 0.55)
	badge_glyph.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	badge_glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	badge_glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(badge_glyph)
	badge_wrap.add_child(badge)
	vb.add_child(badge_wrap)
	var title := UIKit.label(Localization.t("account_created_title"),
		int(maxf(18, ThemeFactory.fs("section", k))), AdventureHud.NAVY, &"black")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(title)
	var support := UIKit.label(Localization.t("account_created_support"),
		int(maxf(12, ThemeFactory.fs("body", k))), ThemeFactory.COLORS["text_body"], &"regular")
	support.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	support.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(support)
	_id_name_label = UIKit.label("", int(maxf(15, ThemeFactory.fs("body", k) * 1.15)),
		ThemeFactory.COLORS["blue_700"], &"bold")
	_id_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_id_name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_id_name_label)
	var caption := UIKit.label(Localization.t("student_id_saved_title"),
		int(maxf(12, ThemeFactory.fs("body", k) * 0.95)),
		ThemeFactory.COLORS["text_muted"], &"regular")
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(caption)
	var code_plate := PanelContainer.new()
	var code_sb := StyleBoxFlat.new()
	code_sb.bg_color = Color("E3F0FF")
	code_sb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
	code_sb.content_margin_left = int(maxf(12.0, 18.0 * k))
	code_sb.content_margin_right = int(maxf(12.0, 18.0 * k))
	code_sb.content_margin_top = int(maxf(8.0, 12.0 * k))
	code_sb.content_margin_bottom = int(maxf(8.0, 12.0 * k))
	code_sb.border_width_left = 2
	code_sb.border_width_right = 2
	code_sb.border_width_top = 2
	code_sb.border_width_bottom = 2
	code_sb.border_color = Color("2F6FBD")
	code_plate.add_theme_stylebox_override("panel", code_sb)
	_id_code_label = UIKit.label("NP-XXXXXX", int(maxf(26, ThemeFactory.fs("section", k) * 2)),
		ThemeFactory.COLORS["blue_700"], &"black")
	_id_code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	code_plate.add_child(_id_code_label)
	vb.add_child(code_plate)
	var remember := UIKit.label(Localization.t("student_id_remember"),
		int(maxf(13, ThemeFactory.fs("body", k))), ThemeFactory.COLORS["text_body"], &"regular")
	remember.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	remember.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(remember)
	_id_continue_btn = RefUI.sim_button(Localization.t("continue"), "check", k)
	_id_continue_btn.custom_minimum_size = Vector2(0, maxi(48, int(56 * k)))
	_id_continue_btn.pressed.connect(func() -> void: _on_id_continue())
	vb.add_child(_id_continue_btn)
	return root


func _on_id_continue() -> void:
	if _id_continue_done:
		return
	_id_continue_done = true
	if _id_continue_btn != null:
		_id_continue_btn.disabled = true
	# Registration established this student's session before the panel was
	# shown; re-assert it so Continue can never strand the learner outside
	# the authenticated flow (e.g. if a background sync pass intervened).
	if not Profiles.has_logged_in_session() and not _id_panel_pid.is_empty() \
			and not Profiles.profile_by_id(_id_panel_pid).is_empty():
		Profiles.switch_to(_id_panel_pid)
	AudioManager.sfx("confirm")
	Router.goto(Router.CONCEPT_DAY_PATH, "scale")


## Online success shows the permanent Student ID on its own panel; the
## learner acknowledges it before continuing. The code is resolved from the
## server answer first and from the stored enrollment second, so a missing
## field in one answer can never skip the confirmation. Only if no code
## exists anywhere does it fall through to the usual navigation.
func _finish_with_id(code: String, player_name: String = "") -> void:
	if _id_panel != null and _id_panel.visible:
		# One success modal per registration, never a duplicate.
		return
	var clean: String = code.strip_edges().to_upper()
	if clean.is_empty():
		clean = Profiles.student_code_for(Profiles.active_profile_id())
	if clean.is_empty():
		Popups.toast(Localization.t("registration_success"), _k())
		Router.goto(Router.CONCEPT_DAY_PATH, "scale")
		return
	_id_code_label.text = clean
	_id_panel_pid = Profiles.active_profile_id()
	if _id_name_label != null:
		var shown_name: String = player_name.strip_edges()
		if shown_name.is_empty():
			shown_name = str(Profiles.profile_by_id(Profiles.active_profile_id()).get("display_name", ""))
		_id_name_label.text = "%s: %s" % [Localization.t("account_created_for"), shown_name] \
			if not shown_name.is_empty() else ""
	_id_panel.visible = true
	print("SUCCESS_MODAL_OPENED")
	_animate_id_panel.call_deferred()


## Gentle scale/fade entrance for the success card. Runs only after the
## panel is on screen; a missing card (early rebuild) is a no-op.
func _animate_id_panel() -> void:
	if not is_instance_valid(_id_card):
		return
	await get_tree().process_frame
	if not is_instance_valid(_id_card) or not _id_panel.visible:
		return
	_id_card.pivot_offset = _id_card.size * 0.5
	_id_card.scale = Vector2(0.85, 0.85)
	_id_card.modulate.a = 0.0
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(_id_card, "scale", Vector2.ONE, 0.28) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(_id_card, "modulate:a", 1.0, 0.22)


## While the Student ID confirmation is on screen, Back must not dismiss it:
## the learner reads and keeps the ID, then presses Continue. The dimmed
## panel itself already swallows taps; this closes the hardware-back path.
func _unhandled_input(event: InputEvent) -> void:
	if _id_panel != null and _id_panel.visible \
			and event.is_action_pressed("ui_back"):
		get_viewport().set_input_as_handled()


func _on_continue() -> void:
	# One submission at a time, and never a second one. The entrance fade is
	# NOT a gate here: validation below protects a too-early tap, while a
	# gate on the fade left the button silently dead whenever its tween was
	# interrupted.
	print("SUBMIT_PRESSED")
	if _busy or _submitted:
		print("FORM_VALIDATION ignored busy=%s submitted=%s" % [_busy, _submitted])
		return
	var player_name := _name_input.text.strip_edges()
	var section := _section_input.text.strip_edges()
	if player_name == "":
		print("FORM_VALIDATION fail field=name")
		_fail(_name_input, Localization.t("enter_name"))
		return
	if section == "":
		print("FORM_VALIDATION fail field=section")
		_fail(_section_input, Localization.t("select_section"))
		return
	var pin_text: String = _pin_input.text.strip_edges()
	if not _is_six_digit_pin(pin_text):
		print("FORM_VALIDATION fail field=pin length=%d" % pin_text.length())
		_fail(_pin_input, Localization.t("pin_invalid"))
		return
	if pin_text != _pin_confirm_input.text.strip_edges():
		print("FORM_VALIDATION fail field=confirm")
		_fail(_pin_confirm_input, Localization.t("pin_mismatch"))
		return
	var grade: String = str(_grade_options.get_item_text(_grade_options.selected))
	print("FORM_VALIDATION ok")
	_busy = true
	_set_submit_busy(true)
	print("SUBMIT_STARTED")
	AudioManager.sfx("select")

	# Claim mode: an existing local profile (from the login screen's device
	# list) enrolls its first PIN on this already-bound device and keeps
	# every bit of its progress. Accounts are NEVER merged by name matching.
	if not _claim_profile_id.is_empty() and not Profiles.profile_by_id(_claim_profile_id).is_empty():
		var claim_pid: String = _claim_profile_id
		Profiles.switch_to(claim_pid)
		GameState.load_game()
		Profiles.store_local_pin(claim_pid, pin_text)
		Profiles.set_pending_open_registration(claim_pid, player_name, grade, section, pin_text)
		print("REGISTRATION_REQUESTED path=claim")
		var claim_result: Dictionary = await Profiles.register_open(claim_pid, player_name, grade, section, pin_text)
		print("REGISTRATION_%s path=claim" % ("SUCCEEDED" if bool(claim_result.get("ok", false)) else "FAILED"))
		_submitted = true
		_busy = false
		_set_submit_busy(false)
		SyncQueue.sync_now()
		AudioManager.sfx("confirm")
		if bool(claim_result.get("ok", false)):
			_finish_with_id(str(claim_result.get("student_code", "")), player_name)
		else:
			_submitted = false
			_set_submit_busy(false)
			Popups.toast(Localization.t("registration_offline"), _k())
			Router.goto(Router.CONCEPT_DAY_PATH, "scale")
		return

	# Create local profile immediately (local-first). PIN enrolls server-side
	# on registration; offline it stays sealed in the pending entry.
	var created: Dictionary = Profiles.create_profile(player_name, grade, section)
	if created.is_empty():
		_busy = false
		_set_submit_busy(false)
		_fail(_name_input, Localization.t("enter_name"))
		return
	var profile_id: String = str(created.get("id", ""))
	Profiles.switch_to(profile_id)
	GameState.create_profile(player_name, section, grade)
	Profiles.set_pending_open_registration(profile_id, player_name, grade, section, pin_text)

	# Try to register/sync now. If offline, keep pending and proceed - no false success.
	print("REGISTRATION_REQUESTED path=create")
	var result: Dictionary = await Profiles.register_open(profile_id, player_name, grade, section, pin_text)
	print("REGISTRATION_%s path=create" % ("SUCCEEDED" if bool(result.get("ok", false)) else "FAILED"))
	_submitted = true
	_busy = false
	_set_submit_busy(false)
	SyncQueue.sync_now()
	if bool(result.get("ok", false)):
		AudioManager.sfx("confirm")
		_finish_with_id(str(result.get("student_code", "")), player_name)
	else:
		_submitted = false
		_set_submit_busy(false)
		var reason_l: String = str(result.get("reason", "")).to_lower()
		var offlineish: bool = reason_l.find("could not be reached") >= 0 or reason_l.find("could not be sent") >= 0 or reason_l.find("offline") >= 0 or reason_l.find("no server address") >= 0 or reason_l.find("timed out") >= 0
		AudioManager.sfx("confirm")
		if offlineish:
			Popups.toast(Localization.t("registration_offline"), _k())
		else:
			# Keep local profile pending; report clearly without false server success.
			Popups.toast("Profile saved locally. Server registration pending: " + str(result.get("reason", "unknown error")), _k())
		Router.goto(Router.CONCEPT_DAY_PATH, "scale")


## A free vertical sky gradient. Softly lit at the top-left; the clouds and
## the wave are what do the drawing work.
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

