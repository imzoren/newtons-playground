class_name RefKit
extends RefCounted

## The component library for the CLIENT-APPROVED UI/UX SPECIFICATION.
##
## Every builder here is a direct transcription of one shape in `index.html`.
## The file exists so that a screen is assembled from named parts instead of
## from hand-built StyleBoxes: the specification has seventeen screens and
## roughly forty distinct shapes, and re-deriving them per screen is exactly how
## a rebuild ends up with three slightly different red chips and a law card on
## one screen that is 6px narrower than the law card on another.
##
## ## Scale
##
## The specification composes each screen inside an 812x375 landscape frame -
## roughly a 2.17:1 letterbox. A 16:9 device is 1.78:1, so the frame is
## proportionally WIDER than the target and cannot be reproduced by scaling one
## axis. The conversion used throughout is:
##
##   `REF`  - reference px -> 1280x720 design px (812 -> 1280 on width)
##   `k`    - 1280x720 design px -> this device (`viewport height / 720`)
##
## so `s(px, k)` converts a measurement copied out of the stylesheet straight
## into this screen's pixels. Widths that would overflow are additionally capped
## by the caller; `k` alone would blow the 640px signboard past the screen edge.
##
## ## Shapes transcribed here
##
##   fnav          the navy NEXT/DONE plate            (.fnav)
##   section_bar   navy italic-serif title bar          (.top, .hd)
##   red_chip      skewed red label tag                 (.qtag, .ribbon)
##   choice_card   92px illustration + red banner       (.choices .banner.pic)
##   law_card      tall navy card, ordinal + lock       (.law)
##   concept_sign  ropes, head plate, orange board      (.sign)
##   definition_card  paper card, navy pill title       (.defcard)
##   quiz_option   answer plate, ok/no states           (.opts button)
##   quiz_scene    two-up illustrated panel + caption   (.scene)
##   quiz_timer    circular countdown                  (.timer)
##   work_sheet    five-column worksheet                (.cols)
##   lab_controls  LAB CONTROLS panel                  (.ctrl)
##   readout       black terminal value box             (.read)
##   inquiry_panel INQUIRY CHALLENGES panel             (.inq)
##   result_card   score summary + medal                (.sum)
##   badge_card    badge tile                           (.bd)
##   settings_row  label + control row                  (.si)
##   progress_bar  labelled rule                        (.bar)
##   toggle        sliding switch                       (.tg)
##   segment       joined button group                  (.seg)

## Reference pixels -> 1280x720 design pixels (the reference frame is 812 wide).
const REF := 1.577

## Converts a measurement copied out of the reference stylesheet into this
## screen's pixels.
static func s(px: float, k: float = 1.0) -> int:
	return int(round(px * REF * k))

## Same, as a float, for offsets inside a Control's rect properties.
static func sf(px: float, k: float = 1.0) -> float:
	return px * REF * k

# ================================================================== BACKGROUNDS

## The warm blush field every "game" screen sits on (`--pink`).
static func blush_body(node: Control) -> void:
	_fill(node, ThemeFactory.COLORS["peach_500"])

## The teal onboarding environment (`--teal`), used by opening + student info.
static func teal_body(node: Control) -> void:
	_fill(node, ThemeFactory.COLORS["teal_500"])

## The deep navy gradient behind the Concept of the Day
## (`linear-gradient(160deg, var(--navy-deep), #0c1d36)`).
static func concept_body(node: Control) -> void:
	var g: Control = RefArt.GradientBody.new()
	g.set_anchors_preset(Control.PRESET_FULL_RECT)
	node.add_child(g)

## The calm pale blue graph paper the lab and data screens sit on (`--sky`).
static func sky_body(node: Control) -> void:
	var g: Control = RefArt.GridBody.new()
	g.set_anchors_preset(Control.PRESET_FULL_RECT)
	node.add_child(g)

static func _fill(node: Control, col: Color) -> void:
	var cr := ColorRect.new()
	cr.color = col
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(cr)

# ======================================================================== BARS

## The navy italic-serif title bar (`.s5 .top`, `.s13 .top`, `.s16 .top`,
## and the narrower `.hd` on the lab screens).
##
## `left` and `right` are optional slots: Select Laws puts a spacer on the left
## and the settings gear on the right, exactly as the reference does, so the
## title stays optically centred instead of being pushed off-centre by a control.
static func section_bar(title: String, k: float = 1.0, height_ref: float = 44.0,
		left: Control = null, right: Control = null,
		deep: bool = false) -> PanelContainer:
	var h: int = s(height_ref, k)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(0, h)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["navy_deep"] if deep else ThemeFactory.COLORS["blue_600"]
	sb.content_margin_left = s(18, k)
	sb.content_margin_right = s(18, k)
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	p.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", s(8, k))
	p.add_child(row)

	var lead := Control.new()
	lead.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lead.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lead.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(lead)

	if left != null and is_instance_valid(left):
		left.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(left)

	var lbl := UIKit.label(title, maxi(10, s(20, k)), ThemeFactory.COLORS["white"],
		&"regular")
	lbl.add_theme_font_override("font", ThemeFactory.font_slab())
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.clip_text = true
	row.add_child(lbl)

	if right != null and is_instance_valid(right):
		right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(right)

	var tail := Control.new()
	tail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(tail)
	return p

## The navy lab title strip (`.hd`): italic serif, flush left, full width.
static func lab_bar(title: String, k: float = 1.0) -> PanelContainer:
	return section_bar(title, k, 22.0, null, null, true)

## The red label tag (`.qtag` / `.ribbon`): white 2px rule, white caps label,
## and the reference's slight skew.
static func red_chip(text: String, k: float = 1.0, skew: float = -8.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["coral_500"]
	sb.content_margin_left = s(10, k)
	sb.content_margin_right = s(10, k)
	sb.content_margin_top = maxi(2, s(4, k))
	sb.content_margin_bottom = maxi(2, s(4, k))
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = ThemeFactory.COLORS["white"]
	p.add_theme_stylebox_override("panel", sb)
	p.pivot_offset = Vector2(0, 0)
	var l := UIKit.label(text.to_upper(), maxi(9, s(12, k)),
		ThemeFactory.COLORS["white"], &"extrabold")
	p.add_child(l)
	if absf(skew) > 0.01:
		p.rotation_degrees = skew
	return p

# ====================================================================== BUTTONS

## The navy navigation plate (`.fnav`): navy fill, white label, 2px dark rule
## and a 3px solid drop, exactly as the reference unifies every NEXT/DONE.
##
## Used only for actions that DO something. Generic "go to the next screen"
## plates are not built by the flows - see the button policy in the screen
## scripts - so anything calling this is a real command.
static func fnav(text: String, k: float = 1.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, sf(40, k)))
	b.clip_text = false
	for st in ["font_color", "font_color_hover", "font_color_pressed", "font_focus_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["white"])
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "body", maxi(10, s(13, k)))
	b.add_theme_stylebox_override("normal", _navy_plate(ThemeFactory.COLORS["blue_600"]))
	b.add_theme_stylebox_override("hover", _navy_plate(ThemeFactory.COLORS["blue_500"]))
	b.add_theme_stylebox_override("pressed", _navy_plate(ThemeFactory.COLORS["navy_deep"]))
	b.add_theme_stylebox_override("disabled",
		_navy_plate(ThemeFactory.COLORS["charcoal_500"]))
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.02)
	b.pressed.connect(func() -> void: AudioManager.sfx("click"))
	return b

static func _navy_plate(bg: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(ThemeFactory.radius("md"))
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = ThemeFactory.COLORS["navy_pill_shadow"]
	sb.shadow_color = Color(0, 0, 0, 0.28)
	sb.shadow_size = 3
	sb.shadow_offset = Vector2(0, 3)
	return sb

## The reference's lab action buttons (`.pushrow button`): green for the command
## that starts something, salmon for the one that stops it.
static func lab_action(text: String, kind: String, k: float = 1.0) -> Button:
	var bg: Color = ThemeFactory.COLORS["green_400"]
	var edge: Color = ThemeFactory.COLORS["green_700"]
	if kind == "reset":
		bg = ThemeFactory.COLORS["answer_no_bg"]
		edge = ThemeFactory.COLORS["coral_700"]
	elif kind == "navy":
		bg = ThemeFactory.COLORS["blue_600"]
		edge = ThemeFactory.COLORS["navy_pill_shadow"]
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, sf(30, k)))
	b.clip_text = true
	var fg: Color = ThemeFactory.COLORS["charcoal_800"] if bg.get_luminance() > 0.55 \
		else ThemeFactory.COLORS["white"]
	for st in ["font_color", "font_color_hover", "font_color_pressed", "font_focus_color"]:
		b.add_theme_color_override(st, fg)
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "body", maxi(9, s(11, k)))
	b.add_theme_stylebox_override("normal", _flat_plate(bg, edge))
	b.add_theme_stylebox_override("hover", _flat_plate(bg.lightened(0.07), edge))
	b.add_theme_stylebox_override("pressed", _flat_plate(bg.darkened(0.10), edge))
	b.add_theme_stylebox_override("disabled",
		_flat_plate(ThemeFactory.COLORS["charcoal_500"],
			ThemeFactory.COLORS["charcoal_600"]))
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.02)
	b.pressed.connect(func() -> void: AudioManager.sfx("click"))
	return b

## Flat square-cornered plate with a 2px rule - the reference's control look.
static func _flat_plate(bg: Color, edge: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	var w: int = ThemeFactory.stroke("thin")
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = edge
	return sb

## The navy paging plates on the vocabulary screen (`.tabs button`).
static func pager(text: String, k: float = 1.0) -> Button:
	var b := fnav(text, k)
	TextScale.apply_to(b, "body", maxi(9, s(11, k)))
	return b

## The reference's sliding switch (`.tg`).
##
## `w`/`h` default to the Settings row's larger switch; the lab panel uses the
## smaller one, so both are available and neither screen invents its own.
static func toggle(on: bool, k: float = 1.0, big: bool = true) -> Button:
	var w: int = maxi(30, s(46 if big else 30, k))
	var h: int = maxi(18, s(24 if big else 16, k))
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = on
	b.custom_minimum_size = Vector2(w, h)
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = ""
	b.add_theme_stylebox_override("normal", _switch_body(on))
	b.add_theme_stylebox_override("hover", _switch_body(on))
	b.add_theme_stylebox_override("pressed", _switch_body(on))
	b.add_theme_stylebox_override("focus", _switch_body(on))
	b.pressed.connect(func() -> void: AudioManager.sfx("toggle"))
	return b

static func _switch_body(on: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["switch_on"] if on \
		else ThemeFactory.COLORS["switch_off"]
	# A switch track is circular at both ends, which is exactly `pill`: the
	# radius clamps to half the track's height, so the big and the small switch
	# share this one declaration.
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	return sb

## A switch's sliding knob, drawn by `SwitchKnob` so the travel animates.
static func switch_knob(on: bool, k: float = 1.0, big: bool = true) -> Control:
	var kn: Control = SwitchKnob.new()
	kn.set("big", big)
	kn.set("is_on", on)
	kn.custom_minimum_size = Vector2(maxi(30, s(46 if big else 30, k)),
		maxi(18, s(24 if big else 16, k)))
	kn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return kn

## The knob half of `toggle()`. Drawn rather than composed from child Controls so
## it can slide between the two positions with a tween.
class SwitchKnob extends Control:
	var big: bool = true
	var is_on: bool = false
	var _t: float = 0.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func set_state(on: bool, animate: bool = true) -> void:
		is_on = on
		var target: float = 1.0 if on else 0.0
		if not animate or not Motion.enabled():
			_t = target
			queue_redraw()
			return
		var tw := create_tween()
		tw.tween_method(func(v: float) -> void:
			_t = v
			queue_redraw(), _t, target, 0.15)

	func _draw() -> void:
		var d: float = maxf(6.0, size.y * (0.30 if big else 0.30))
		var r: float = d * 0.5
		var travel: float = maxf(0.0, size.x - d - 2.0 * r)
		var cx: float = r + travel * _t
		RefArt.dot(self, Vector2(cx, size.y * 0.5), r,
			ThemeFactory.COLORS["switch_knob"])

## The reference's joined button group (`.seg`): square plates, overlapping
## borders, the selected one filled navy.
##
## Returns the HBox; `selected` is the index that starts active.
static func segment(labels: Array, selected: int, k: float = 1.0,
		heights: float = 0.0) -> Array:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", -2)
	var h: float = maxf(ThemeFactory.TOUCH_MIN, sf(heights if heights > 0.0 else 26, k))
	var buttons: Array[Button] = []
	for i in labels.size():
		var b := Button.new()
		b.text = str(labels[i])
		b.toggle_mode = true
		b.button_pressed = i == selected
		b.custom_minimum_size = Vector2(0, h)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
		TextScale.apply_to(b, "body", maxi(9, s(12, k)))
		_style_segment(b, i == selected)
		b.pressed.connect(func() -> void:
			for other in buttons:
				if is_instance_valid(other):
					other.button_pressed = false
					_style_segment(other, false)
			b.button_pressed = true
			_style_segment(b, true)
			AudioManager.sfx("toggle")
		)
		buttons.append(b)
		box.add_child(b)
	return [box, buttons]

static func _style_segment(b: Button, on: bool) -> void:
	var bg: Color = ThemeFactory.COLORS["blue_600"] if on else ThemeFactory.COLORS["white"]
	var fg: Color = ThemeFactory.COLORS["white"] if on else ThemeFactory.COLORS["text_dark"]
	for st in ["font_color", "font_color_hover", "font_color_pressed", "font_focus_color"]:
		b.add_theme_color_override(st, fg)
	b.add_theme_stylebox_override("normal", _flat_plate(bg, ThemeFactory.COLORS["text_dark"]))
	b.add_theme_stylebox_override("hover",
		_flat_plate(bg.darkened(0.08), ThemeFactory.COLORS["text_dark"]))
	b.add_theme_stylebox_override("pressed",
		_flat_plate(bg.darkened(0.14), ThemeFactory.COLORS["text_dark"]))
	b.add_theme_stylebox_override("focus", _flat_plate(bg, ThemeFactory.COLORS["text_dark"]))

# ================================================================== CHOICE CARD

## One of the four illustrated approach cards on the Choices screen
## (`.choices .banner.pic`).
##
## Square-cornered red block, 2px white inner rule, an illustration plate on the
## left and the label on the right.
##
## `art_px` is the FINAL edge of the picture in this screen's pixels, not a
## reference measurement: the caller has already clamped it against the width
## actually available, and the card's minimum height is derived from it so the
## picture and the plate cannot end up different sizes.
## Meaningful accent per activity, shared by Choices and the Law Hub so the
## same door is the same colour everywhere.
static func choice_accent(kind: String) -> Color:
	match kind:
		"recall":
			return ThemeFactory.COLORS["blue_600"]
		"integrate":
			return ThemeFactory.COLORS["cyan_600"]
		"synthesize":
			return ThemeFactory.COLORS["success_500"]
		"execute":
			return ThemeFactory.COLORS["amber_600"]
	return ThemeFactory.COLORS["blue_600"]

## The card's supporting line when an activity is locked.
##
## The lock reason is a state constant from `GameState`, not display text, so
## the rule and the wording stay separate. Every surface that draws a locked
## activity maps it through here, which is what keeps Choices and the Law Hub
## from explaining the same lock differently.
static func activity_lock_message(reason: String) -> String:
	match reason:
		GameState.LOCK_REASON_SESSION:
			return Localization.t("session_locked")
		GameState.LOCK_REASON_DISCUSSION:
			return Localization.t("discussion_locked_activity")
	return ""

## One illustrated activity card.
##
## `locked_reason` is "" for an open activity. When it is not empty the card is
## disabled, its supporting line becomes the explanation, and a LOCKED marker
## is added above the title. The card keeps the same geometry, art and type;
## only the state treatment changes, so a locked door still belongs to the
## approved design rather than becoming a new screen or a generic dialog.
static func choice_card(kind: String, label_text: String, desc_text: String,
		art_px: float, k: float = 1.0, locked_reason: String = "") -> Button:
	var art: float = maxf(56.0, art_px)
	var pad: float = sf(14, k)
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, art + pad * 2.0)
	b.clip_text = false
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var accent: Color = choice_accent(kind)

	# A paper destination in the bright world, not a red banner: an accent rule
	# on the leading edge, the illustration on a soft tinted disc, ink type.
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(ThemeFactory.radius("xl"))
	sb.content_margin_left = int(pad)
	sb.content_margin_right = int(pad)
	sb.content_margin_top = int(pad)
	sb.content_margin_bottom = int(pad)
	sb.border_width_left = ThemeFactory.stroke("hairline")
	sb.border_width_right = ThemeFactory.stroke("hairline")
	sb.border_width_top = ThemeFactory.stroke("hairline")
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = Color(ThemeFactory.COLORS["paper_border"], 0.95)
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	b.add_theme_stylebox_override("normal", sb)

	var hover := sb.duplicate() as StyleBoxFlat
	hover.border_color = Color(accent, 0.55)
	ThemeFactory.apply_shadow(hover, "hover", 0.16)
	b.add_theme_stylebox_override("hover", hover)

	var pressed := sb.duplicate() as StyleBoxFlat
	pressed.bg_color = ThemeFactory.COLORS["blue_50"]
	b.add_theme_stylebox_override("pressed", pressed)

	var focus := hover.duplicate() as StyleBoxFlat
	focus.border_color = ThemeFactory.COLORS["blue_600"]
	focus.border_width_left = 2
	focus.border_width_right = 2
	focus.border_width_top = 2
	focus.border_width_bottom = 2
	b.add_theme_stylebox_override("focus", focus)

	var dis := sb.duplicate() as StyleBoxFlat
	dis.bg_color = ThemeFactory.COLORS["off_white"]
	b.add_theme_stylebox_override("disabled", dis)

	# Accent rule down the leading edge: what makes the plate read as a door in
	# the scene rather than a plain rounded card.
	var rule := ColorRect.new()
	rule.color = accent
	rule.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	rule.offset_left = 1.0
	rule.offset_right = 5.0
	rule.offset_top = pad
	rule.offset_bottom = -pad
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(rule)

	var disc := PanelContainer.new()
	disc.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	disc.offset_left = int(pad)
	disc.offset_right = int(pad + art)
	disc.offset_top = int(pad)
	disc.offset_bottom = -int(pad)
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dsb := StyleBoxFlat.new()
	dsb.bg_color = Color(accent, 0.10)
	dsb.set_corner_radius_all(ThemeFactory.radius("xl"))
	dsb.border_width_left = 1
	dsb.border_width_right = 1
	dsb.border_width_top = 1
	dsb.border_width_bottom = 1
	dsb.border_color = Color(accent, 0.22)
	disc.add_theme_stylebox_override("panel", dsb)
	b.add_child(disc)

	var plate := ChoicePlate.new()
	plate.set("kind", kind)
	plate.set_anchors_preset(Control.PRESET_FULL_RECT)
	plate.offset_left = int(art * 0.14)
	plate.offset_right = -int(art * 0.14)
	plate.offset_top = int(art * 0.14)
	plate.offset_bottom = -int(art * 0.14)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.add_child(plate)

	var texts := VBoxContainer.new()
	texts.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	texts.offset_left = int(pad * 2.0 + art)
	texts.offset_right = -int(pad)
	texts.offset_top = int(pad * 0.5)
	texts.offset_bottom = -int(pad * 0.5)
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	texts.add_theme_constant_override("separation", maxi(1, s(3, k)))
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(texts)

	if not locked_reason.is_empty():
		b.disabled = true
		b.tooltip_text = locked_reason
		b.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN
		var locked := UIKit.label(Localization.t("locked"),
			maxi(9, s(11, k)), ThemeFactory.COLORS["coral_600"], &"extrabold")
		locked.mouse_filter = Control.MOUSE_FILTER_IGNORE
		texts.add_child(locked)

	var l1 := UIKit.label(label_text.to_upper(), maxi(11, s(18, k)),
		ThemeFactory.COLORS["text_dark"], &"black")
	l1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	texts.add_child(l1)

	var body_text: String = locked_reason if not locked_reason.is_empty() \
		else desc_text
	if not body_text.is_empty():
		var l2 := UIKit.label(body_text, maxi(9, s(12, k)),
			ThemeFactory.COLORS["text_muted"], &"regular")
		l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l2.mouse_filter = Control.MOUSE_FILTER_IGNORE
		texts.add_child(l2)

	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.0)
	return b

## The illustration half of a choice card. A dedicated draw node so the picture
## is vector at every size rather than a scaled bitmap.
class ChoicePlate extends Control:
	var kind: String = ""

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		RefArt.choice_panel(self, Rect2(Vector2.ZERO, size), kind)

# ==================================================================== LAW CARD

## Law states, as the Select Laws screen has to distinguish them.
enum LawState { LOCKED, UNLOCKED, COMPLETE }

## The tall vertical law card (`.law`).
##
## Navy, 34px radius, ordinal set in the italic serif display face with "Law"
## beneath it, a 6px solid drop, and the state at the base: a padlock for LOCKED,
## a word for UNLOCKED, a gold disc for COMPLETE. Selecting the open card adds
## the reference's cream outline.
static func law_card(ordinal: String, law_word: String, state: LawState,
		k: float = 1.0, card_h: float = 0.0) -> Button:
	var w: int = maxi(84, s(120, k))
	var h: float = card_h if card_h > 0.0 else maxf(180.0, sf(240, k))
	var b := Button.new()
	b.custom_minimum_size = Vector2(w, h)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.clip_text = false

	var base: Color = ThemeFactory.COLORS["blue_600"]
	if state == LawState.LOCKED:
		base = ThemeFactory.COLORS["blue_locked"]
	var sb := StyleBoxFlat.new()
	sb.bg_color = base
	sb.set_corner_radius_all(maxi(10, s(34, k)))
	sb.shadow_color = Color(0, 0, 0, 0.20)
	sb.shadow_size = maxi(2, s(6, k))
	sb.shadow_offset = Vector2(0, maxi(1, s(6, k)))
	var stroke_w: int = ThemeFactory.stroke("heavy")
	sb.border_width_left = stroke_w
	sb.border_width_right = stroke_w
	sb.border_width_top = stroke_w
	sb.border_width_bottom = stroke_w
	# The reference outlines only the LAW THE LEARNER MAY ENTER (`.law.open`):
	# locked cards carry no cream rule, so an outline would contradict the lock.
	sb.border_color = ThemeFactory.COLORS["law_open_outline"] \
		if state != LawState.LOCKED else base
	b.add_theme_stylebox_override("normal", sb)
	var hover := sb.duplicate()
	hover.bg_color = base.lightened(0.09)
	b.add_theme_stylebox_override("hover", hover)
	var pressed := sb.duplicate()
	pressed.bg_color = base.darkened(0.13)
	pressed.shadow_size = 0
	b.add_theme_stylebox_override("pressed", pressed)
	var dis := sb.duplicate()
	dis.bg_color = ThemeFactory.COLORS["blue_locked"]
	dis.border_color = ThemeFactory.COLORS["blue_locked"]
	b.add_theme_stylebox_override("disabled", dis)

	var pad: int = maxi(8, s(26, k))

	var stack := VBoxContainer.new()
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stack.offset_left = 4
	stack.offset_right = -4
	stack.offset_top = pad
	stack.offset_bottom = -pad
	stack.alignment = BoxContainer.ALIGNMENT_BEGIN
	stack.add_theme_constant_override("separation", 0)
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(stack)

	# The reference sets the law ordinal and name in italic Georgia serif, so a
	# law card reads as a title card rather than a generic button. Georgia is the
	# board's typeface; on platforms that lack it the StyleBox fallback list
	# falls through to a generic serif.
	var serif: Font = georgia(true)

	var ord := UIKit.label(ordinal, maxi(16, s(34, k)),
		ThemeFactory.COLORS["white"], &"black")
	ord.add_theme_font_override("font", serif)
	ord.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ord.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.add_child(ord)

	var nm := UIKit.label(law_word, maxi(11, s(24, k)),
		ThemeFactory.COLORS["white"], &"black")
	nm.add_theme_font_override("font", serif)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.add_theme_constant_override("line_spacing", -int(s(4, k)))
	stack.add_child(nm)

	# The state is visible by shape and colour, not by a word: an unlocked law
	# wears a gold outline, a locked law is dimmed and carries the padlock, and a
	# completed law carries a gold disc. The old UNLOCKED/LOCKED/COMPLETED caption
	# beneath it was a second, redundant telling - and the reference board does not
	# use it. Keep the icon, drop the word.
	var foot := _law_state_plate(state, k)
	foot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	foot.offset_left = int(pad * 0.35)
	foot.offset_right = -int(pad * 0.35)
	foot.offset_top = -int(maxf(58.0, sf(96, k)))
	foot.offset_bottom = -int(pad * 0.8)
	b.add_child(foot)

	if state != LawState.LOCKED:
		Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.015)
	else:
		# The reference draws a locked law at 85% opacity over the blush body;
		# doing it with modulate keeps the card one navy fill at 85% rather than
		# inventing a separate lighter "blue_locked" tint the board does not use.
		b.modulate.a = 0.85
	return b

## Georgia, italic or regular, with a serif fallback. Georgia is the typeface the
## reference board uses for the section title and the law ordinal/name, which is
## what gives those cards their title-card weight. A bundled project font did not
## have a font of its own italics, so the system's Georgia is loaded fresh rather
## trying to fake italics on Nunito.
static func georgia(italic: bool = true) -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Georgia", "Times New Roman", "serif"])
	f.font_italic = italic
	return f

## The padlock / medal that tells the learner the card's state.
##
## Explicit rather than implied by opacity, because a locked law with no reason
## on it is just a refusal - and because the state has to survive being scaled
## down to 800x480 and still be readable.
static func _law_state_plate(state: LawState, k: float) -> Control:
	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_END
	vb.add_theme_constant_override("separation", maxi(2, s(6, k)))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cap_col: Color = Color(1, 1, 1, 0.80)

	match state:
		LawState.LOCKED:
			var lock: Control = preload("res://scripts/ui/lock_icon.gd").new()
			var d: float = maxf(28.0, sf(36, k))
			lock.set("tint", ThemeFactory.COLORS["orange_300"])
			lock.custom_minimum_size = Vector2(d, d * 0.84)
			lock.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vb.add_child(lock)
			cap_col = ThemeFactory.COLORS["peach_200"]
		LawState.COMPLETE:
			var disc := MedalDot.new()
			disc.custom_minimum_size = Vector2(maxf(28.0, sf(46, k)),
				maxf(28.0, sf(46, k)))
			disc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vb.add_child(disc)
			cap_col = ThemeFactory.COLORS["orange_200"]
		_:
			cap_col = ThemeFactory.COLORS["blue_100"]

	# No state WORD beneath the icon. The reference card carries only the
	# padlock (locked), the medal (completed), or nothing (open); state is read
	# from the colour and outline, so a caption ("UNLOCKED"...) was a second,
	# unused telling. The plate stays so the icon still sits at the card's base.
	return vb

static func _law_state_word(state: LawState) -> String:
	match state:
		LawState.LOCKED:
			return Localization.t("state_locked").to_upper()
		LawState.COMPLETE:
			return Localization.t("state_completed").to_upper()
	return Localization.t("state_unlocked").to_upper()

## The round earned-disc shown at the base of a COMPLETE law card.
class MedalDot extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var r: float = minf(size.x, size.y) * 0.5
		var c: Vector2 = size * 0.5
		RefArt.dot(self, c, r, ThemeFactory.COLORS["orange_600"])
		RefArt.dot(self, c, r * 0.78, ThemeFactory.COLORS["badge_disc"])
		# A tick, drawn as two strokes so it needs no glyph coverage.
		var w: float = r * 0.34
		var h: float = r * 0.62
		draw_line(c + Vector2(-w, -h * 0.10), c + Vector2(-w * 0.2, h * 0.42),
			Color(1, 1, 1, 0.96), maxf(2.0, r * 0.18), true)
		draw_line(c + Vector2(-w * 0.2, h * 0.42), c + Vector2(w, -h * 0.42),
			Color(1, 1, 1, 0.96), maxf(2.0, r * 0.18), true)

# ================================================================ CONCEPT SIGN

## The Concept of the Day: two ropes, a pink head plate reading the section
## name, and an orange board with two nail heads, a navy pill title and the
## definition.
##
## Faithful to `.sign` in the specification: the head plate is narrower than the
## board, the ropes drop from the very top of the screen, and the board is orange
## with a 3px brown rule and a hard drop.
##
## Laid out as a column rather than as free-floating children of a Control,
## because a plain Control reports a zero minimum size: its children would be
## laid out at zero height and the board would clip its own definition. The
## column sizes itself from the board's text and the ropes follow.
## `light` restyles the SAME hanging board for the light-first game world: the
## composition (ropes, head plate, board, nail heads, centred term and
## definition) is unchanged, only the material palette follows the current
## light-blue world instead of the retired navy/orange field.
static func concept_sign(term: String, definition: String, k: float = 1.0,
		width_px: float = 0.0, speak_term: String = "", light: bool = false) -> Control:
	var sign := HangingSign.new()
	sign.k = k
	sign.board_width = width_px if width_px > 0.0 else sf(580.0, k)
	sign.term = term
	sign.definition = definition
	sign.speak_term = speak_term
	return sign

## Vocabulary the definition panel highlights, in order. Whole word, case
## insensitive, first occurrence each, alternating blue and gold - the
## highlight decorates the physics word, it never targets other words.
const HIGHLIGHT_KEYWORDS := [
	"force", "forces", "mass", "motion", "velocity", "acceleration", "speed",
	"direction", "energy", "gravity", "gravitational", "inertia", "momentum",
	"friction", "work", "power", "pressure", "wave", "wavelength", "frequency",
	"current", "voltage", "resistance", "torque", "orbit", "matter", "atom",
	"molecule", "magnetic", "circuit", "kinetic", "potential", "net",
	"temperature", "heat", "charge", "object", "position", "static", "machine",
	"equilibrium", "vector", "scalar", "magnitude", "displacement",
	"puwersa", "pwersa", "galaw", "katawan", "tulak", "hatak", "bilis",
	"enerhiya", "init", "kuryente", "salungat", "objekto", "magnitud",
]

## The Concept of the Day board, over the app's own light-world palette:
##
##   cream panel with a thick rounded gold border (the page)
##   a pair of gold eyelets nailed to that border at the rope x positions
##   two hemp ropes hung from those eyelets, lashed to the ribbon shoulders
##   the blue ribbon with gold border, swallow-tail ends, term in white
##   speaker control inside the ribbon, on its right end
##   a hairline divider with a small atom
##   the definition in a white panel with a blue border and big navy type,
##   physics keywords highlighted in blue and gold
##
## Only the ribbon hangs. The ropes travel WITH the ribbon through the exit
## animation, with the LEFT rope holding the ribbon briefly after the right
## rope lets go.
class HangingSign extends Control:
	var k: float = 1.0
	var board_width: float = 580.0
	var term: String = ""
	var definition: String = ""
	var speak_term: String = ""

	var board: Control = null
	var eyelets: Control = null
	var banner: Control = null
	var divider: Control = null
	var definition_panel: PanelContainer = null
	var _entered: bool = false
	var figure_texture: Texture2D = null
	var _figure: TextureRect = null

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_TOP_LEFT)
		_build()
		resized.connect(_layout)
		_layout()

	# ---------------------------------------------------------------- build
	func _build() -> void:
		var kk := k

		# The page.
		board = PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = AdventureHud.PARCHMENT
		sb.set_corner_radius_all(int(maxf(14.0, 18.0 * kk)))
		sb.content_margin_top = 0
		sb.content_margin_bottom = 0
		sb.border_width_left = 5
		sb.border_width_right = 5
		sb.border_width_top = 5
		sb.border_width_bottom = 6
		sb.border_color = AdventureHud.GOLD_DEEP
		sb.shadow_color = Color(AdventureHud.GOLD_DEEP, 0.20)
		sb.shadow_size = maxi(6, RefKit.s(16, kk))
		sb.shadow_offset = Vector2(0, maxi(2, RefKit.s(8, kk)))
		board.add_theme_stylebox_override("panel", sb)
		board.set_anchors_preset(Control.PRESET_FULL_RECT)
		board.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(board)

		# The rope anchor eyelets nailed to the board's top border line.
		eyelets = BoardEyelets.new()
		eyelets.k = kk
		eyelets.set_anchors_preset(Control.PRESET_FULL_RECT)
		eyelets.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(eyelets)

		# The ribbon the ropes hold up.
		banner = HangingBanner.new()
		banner.k = kk
		banner.term = term
		banner.speak_term = speak_term
		banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(banner)

		# Hairline divider with a small atom.
		divider = AtomDivider.new()
		divider.k = kk
		divider.custom_minimum_size = Vector2(250.0 * kk, maxf(9.0, 11.0 * kk))
		divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(divider)

		# The definition. Large navy type, wrapped, keywords highlighted.
		definition_panel = PanelContainer.new()
		var dsb := StyleBoxFlat.new()
		dsb.bg_color = ThemeFactory.COLORS["white"]
		dsb.set_corner_radius_all(int(maxf(13.0, 17.0 * kk)))
		dsb.content_margin_left = int(maxf(18.0, 24.0 * kk))
		dsb.content_margin_right = int(maxf(18.0, 24.0 * kk))
		dsb.content_margin_top = int(maxf(12.0, 18.0 * kk))
		dsb.content_margin_bottom = int(maxf(12.0, 18.0 * kk))
		dsb.border_width_left = 2
		dsb.border_width_right = 2
		dsb.border_width_top = 2
		dsb.border_width_bottom = 3
		dsb.border_color = ThemeFactory.COLORS["blue_600"]
		dsb.shadow_color = Color(ThemeFactory.COLORS["blue_700"], 0.16)
		dsb.shadow_size = maxi(4, RefKit.s(10, kk))
		dsb.shadow_offset = Vector2(0, maxi(1, RefKit.s(5, kk)))
		definition_panel.add_theme_stylebox_override("panel", dsb)
		definition_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		definition_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
		add_child(definition_panel)

		var body := RichTextLabel.new()
		body.bbcode_enabled = true
		body.fit_content = false
		body.scroll_active = false
		body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		body.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.text = _highlighted(definition)
		body.mouse_filter = Control.MOUSE_FILTER_IGNORE
		body.add_theme_color_override("default_color", AdventureHud.NAVY)
		# A RichTextLabel reads `normal_font_size`, not `font_size`, so the size
		# goes through the property-aware route. TextScale tracks it, which is
		# why this screen no longer connects a listener of its own: a listener
		# that outlived the panel reported "Lambda capture was freed".
		var body_base: int = maxi(18, int(round(32.0 * kk)))
		TextScale.apply_to_prop(body, "normal_font_size", body_base)
		definition_panel.add_child(body)

		# Newton, standing on the left of the reading panel (optional).
		if figure_texture != null:
			var fig := TextureRect.new()
			fig.texture = figure_texture
			fig.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			fig.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			fig.mouse_filter = Control.MOUSE_FILTER_IGNORE
			fig.set_anchors_preset(Control.PRESET_TOP_LEFT)
			fig.modulate.a = 0.97
			add_child(fig)
			_figure = fig

	# ---------------------------------------------------------------- layout
	func _layout() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 60.0 or h < 60.0:
			return
		var kk := k

		# The two ribbon shoulder x positions (sign coordinates).
		var banner_w: float = minf(w * 0.46, 560.0 * kk)
		var banner_h: float = clampf(h * 0.155, 56.0, 92.0 * kk)
		var banner_x: float = (w - banner_w) * 0.5
		var banner_y: float = clampf(h * 0.125,
			72.0 * kk, 118.0 * kk)

		banner.position = Vector2(banner_x, banner_y)
		banner.size = Vector2(banner_w, banner_h)
		# The ribbon hangs from the LEFT rope: the pivot stays there through
		# the whole exit animation.
		var rope_l_offset: float = banner_w * 0.125
		banner.pivot_offset = Vector2(rope_l_offset, 0.0)

		# The shoulders, in sign coordinates.
		var rope_l_x: float = banner_x + rope_l_offset
		var rope_r_x: float = banner_x + banner_w * 0.875

		# The two ropes, children of the ribbon and therefore able to travel
		# with it through the whole exit animation.
		var rope_w: float = maxf(13.0, 17.0 * kk)
		var rope_top_local: float = -banner_y + 3.0
		var rope_bottom_local: float = banner_h * 0.40
		var rope_left: Control = banner.rope_left_node()
		var rope_right: Control = banner.rope_right_node()
		rope_left.position = Vector2(rope_l_offset - rope_w * 0.5, rope_top_local)
		rope_left.size = Vector2(rope_w, rope_bottom_local - rope_top_local)
		rope_right.position = Vector2(banner_w * 0.875 - rope_w * 0.5, rope_top_local)
		rope_right.size = Vector2(rope_w, rope_bottom_local - rope_top_local)

		# The eyelets nailed to the border line at the same x positions.
		eyelets.eyelets = [rope_l_x, rope_r_x]
		eyelets.queue_redraw()

		# The reading panel sits to the right of Newton when a teaching figure
		# is supplied, otherwise centred on the full board width.
		var figure_inset: float = 0.0
		if _figure != null:
			figure_inset = 232.0 * kk

		var def_top: float = banner.position.y + banner_h + divider.custom_minimum_size.y + 18.0
		var pad: float = 20.0 * kk
		var bottom: float = h - maxf(10.0, 14.0 * kk)
		definition_panel.position = Vector2(pad + figure_inset, def_top)
		definition_panel.size = Vector2(w - pad * 2.0 - figure_inset,
			bottom - def_top)

		# The divider centres on the reading panel, not the whole board.
		divider.position = Vector2(definition_panel.position.x
			+ (definition_panel.size.x - divider.custom_minimum_size.x) * 0.5,
			banner.position.y + banner_h + 12.0)
		divider.size = divider.custom_minimum_size

		if _figure != null:
			var fig_h: float = minf(bottom - def_top - 8.0 * kk, 292.0 * kk)
			var fig_w: float = figure_inset * 0.96
			var fig_x: float = pad + (figure_inset - fig_w) * 0.5
			var fig_y: float = def_top + (bottom - def_top - fig_h) * 0.62
			_figure.position = Vector2(fig_x, fig_y)
			_figure.size = Vector2(fig_w, fig_h)

		# The entrance drops the ribbon in from above the board. It must run
		# only after every layout assignment above, because it parks the
		# banner off-screen until the tween brings it down.
		if Motion.enabled() and not _entered and banner.size.x > 40.0:
			_entered = true
			_enter_from_above()

	# ------------------------------------------------------------- entrance
	func _enter_from_above() -> void:
		if banner == null:
			return
		var target := banner.position
		banner.position = Vector2(target.x, -banner.size.y - 24.0)
		banner.modulate.a = 0.0
		var tw := banner.create_tween()
		tw.set_parallel(true)
		tw.tween_property(banner, "position", target, 0.6) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(banner, "modulate:a", 1.0, 0.3)

	func banner_node() -> Control:
		return banner

	func rope_left_node() -> Control:
		return banner.rope_left_node()

	func rope_right_node() -> Control:
		return banner.rope_right_node()

	func burst_at(frac: Vector2) -> void:
		var burst := RopeBurst.new()
		burst.frac = frac
		burst.set_anchors_preset(Control.PRESET_FULL_RECT)
		burst.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(burst)

	# -------------------------------------------------------- highlighting
	func _highlighted(raw: String) -> String:
		var esc := raw.replace("[", "[[")
		if esc.is_empty():
			return esc
		var pattern := "(?i)\\b(" + "|".join(HIGHLIGHT_KEYWORDS) + ")\\b"
		var re := RegEx.new()
		if re.compile(pattern) != OK:
			return esc
		var matches := re.search_all(esc)
		if matches.is_empty():
			return esc
		var out := ""
		var cursor: int = 0
		var used: int = 0
		var cap := 3
		for m in matches:
			if used >= cap:
				break
			out += esc.substr(cursor, m.get_start() - cursor)
			var col: String = "0E5CB0" if used % 2 == 0 else "B87A0F"
			out += "[color=#" + col + "][b]" + m.get_string() + "[/b][/color]"
			cursor = m.get_end()
			used += 1
		out += esc.substr(cursor)
		return out

## The ribbon: blue board with a gold rim, swallow-tail notches at both ends,
## the term centered in white on the left, the speaker on the right end.
## The two ropes are children of the ribbon and hang from above it.
class HangingBanner extends Control:
	var k: float = 1.0
	var term: String = ""
	var speak_term: String = ""
	var rope_left: Control = null
	var rope_right: Control = null
	var _term_label: Label = null

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_TOP_LEFT)
		_build()
		resized.connect(_layout)
		_layout()

	func _build() -> void:
		var kk := k
		var rope_w: float = maxf(13.0, 17.0 * kk)
		rope_left = HempRope.new()
		rope_left.k = kk
		rope_left.name = "RopeLeft"
		rope_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rope_left.custom_minimum_size = Vector2(rope_w, 0.0)
		add_child(rope_left)
		rope_right = HempRope.new()
		rope_right.k = kk
		rope_right.name = "RopeRight"
		rope_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rope_right.custom_minimum_size = Vector2(rope_w, 0.0)
		add_child(rope_right)

		var row := HBoxContainer.new()
		row.name = "Row"
		row.add_theme_constant_override("separation", int(maxf(4.0, 7.0 * kk)))
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.set_anchors_preset(Control.PRESET_FULL_RECT)
		var pad_x: float = 58.0 * kk
		row.offset_left = pad_x
		row.offset_right = -pad_x
		add_child(row)

		var l := UIKit.label(term, maxi(15, int(round(28.0 * kk))),
			ThemeFactory.COLORS["white"], &"black")
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		_term_label = l

		if not speak_term.is_empty():
			var sp: Control = RefKit.say_control(speak_term,
				Localization.current_language, kk, "sound",
				ThemeFactory.COLORS["white"])
			sp.name = "Speaker"
			sp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			sp.custom_minimum_size = Vector2(maxf(48.0, 56.0 * kk),
				maxf(48.0, 56.0 * kk))
			row.add_child(sp)

	func rope_left_node() -> Control:
		return rope_left

	func rope_right_node() -> Control:
		return rope_right

	func _layout() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 20.0:
			return
		var kk := k

		var row: Control = get_node_or_null("Row")
		if row is Control:
			var pad_x: float = 58.0 * kk
			row.offset_left = pad_x
			row.offset_right = -pad_x
		if _term_label != null:
			var f := ThemeFactory.font(&"black")
			var fs: int = maxi(15, int(round(28.0 * kk)))
			var avail: float = maxf(40.0, w - 152.0 - 56.0 * kk)
			# The fit loop measures the size that will be DRAWN, so the term keeps
			# to its column at every text-size setting.
			while fs > 15 and f.get_string_size(term,
					HORIZONTAL_ALIGNMENT_LEFT, -1,
					TextScale.px("section", fs)).x > avail:
				fs -= 1
			_term_label.add_theme_font_override("font", f)
			TextScale.apply_to(_term_label, "section", fs)
		queue_redraw()

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 20.0:
			return
		var kk := k
		var notch: float = maxf(13.0, 18.0 * kk)
		var shoulder: float = h * 0.20
		var tip_y: float = h * 0.5
		var points := PackedVector2Array([
			Vector2(0.0, shoulder),
			Vector2(notch * 0.95, tip_y),
			Vector2(0.0, h - shoulder),
			Vector2(w, h - shoulder),
			Vector2(w - notch * 0.95, tip_y),
			Vector2(w, shoulder),
		])
		draw_colored_polygon(points, AdventureHud.GOLD_DEEP)
		var rim: float = maxf(2.2, 3.4 * kk)
		var center: Vector2 = Vector2(w * 0.5, h * 0.5)
		var inner := PackedVector2Array()
		for p in points:
			var d: float = maxf(1.0, p.distance_to(center))
			inner.append(center + (p - center) * ((d - rim) / d))
		draw_colored_polygon(inner, ThemeFactory.COLORS["blue_700"])
		var deep := PackedVector2Array()
		for p in inner:
			var d: float = maxf(1.0, p.distance_to(center))
			deep.append(center + (p - center) * ((d - rim * 0.42) / d))
		draw_colored_polygon(deep, ThemeFactory.COLORS["blue_600"])
		draw_line(Vector2(w * 0.13, h * 0.17), Vector2(w * 0.87, h * 0.17),
			Color(1.0, 1.0, 1.0, 0.22), maxf(1.2, 1.9 * kk), true)

## The two-tone hemp rope with an eyelet hole at the top and a lashed knot
## at its bottom end.
class HempRope extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_TOP_LEFT)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 3.0 or h < 8.0:
			return
		var kk := k
		# Eyelet end (the top, nailed through the board's border).
		draw_circle(Vector2(w * 0.5, w * 0.55), minf(w * 0.72, 6.0 * kk + 2.0),
			AdventureHud.GOLD_DEEP)
		draw_circle(Vector2(w * 0.5, w * 0.55), minf(w * 0.40, 3.4 * kk + 1.2),
			AdventureHud.GOLD_LIGHT)
		# Cord: dark base with a lighter strand down its flank.
		var cord_top: float = w * 0.95
		draw_rect(Rect2(w * 0.14, cord_top, w * 0.72, h - cord_top),
			Color("8A613B"))
		draw_rect(Rect2(w * 0.33, cord_top, w * 0.25, h - cord_top),
			Color("C89B5F"))
		draw_rect(Rect2(w * 0.14, cord_top, w * 0.18, h - cord_top),
			Color("6E4A2B"))
		# Lashed knot at the rope's bottom.
		draw_circle(Vector2(w * 0.5, h - w * 0.34),
			minf(w * 0.60, 5.0 * kk + 2.0), Color("6E4A2B"))

## The two eyelets nailed through the board's top border exactly where the
## rope x positions meet it. They stay behind when the ribbon falls.
class BoardEyelets extends Control:
	var k: float = 1.0
	var eyelets: Array = [0.28, 0.72]

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var kk := k
		var r: float = maxf(5.5, 8.0 * kk)
		for x in eyelets:
			var cx: float = float(x)
			var cy: float = 0.0
			draw_circle(Vector2(cx, cy), r, AdventureHud.GOLD_DEEP)
			draw_circle(Vector2(cx, cy), r * 0.62, AdventureHud.GOLD_LIGHT)

## The hairline divider between the ribbon and the definition, with a small
## atom in the centre.
class AtomDivider extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_TOP_LEFT)
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 30.0 or h < 4.0:
			return
		var cy: float = h * 0.5
		var half: float = w * 0.5
		var d: float = maxf(3.4, 4.6 * k)
		var line := Color(ThemeFactory.COLORS["blue_600"], 0.9)
		draw_line(Vector2(0.0, cy), Vector2(half - d * 1.9, cy), line,
			maxf(0.9, 1.2 * k), true)
		draw_line(Vector2(half + d * 1.9, cy), Vector2(w, cy), line,
			maxf(0.9, 1.2 * k), true)
		var c := AdventureHud.NAVY
		var orbit: float = d * 1.7
		draw_arc(Vector2(half, cy), orbit, 0.0, TAU, 40, c,
			maxf(1.2, 1.5 * k), true)
		draw_arc(Vector2(half, cy), orbit * 0.60, 0.0, TAU, 40, c,
			maxf(1.0, 1.2 * k), true)
		draw_circle(Vector2(half, cy), d * 0.4, AdventureHud.GOLD)

## The burst when a rope is cut: gold chips spray outward and fall, then
## the whole burst frees itself.
class RopeBurst extends Control:
	var frac: Vector2 = Vector2(0.5, 0.5)
	var _particles: Array[Dictionary] = []
	var _t: float = 0.0
	var _origin: Vector2 = Vector2.ZERO

	func _ready() -> void:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		_origin = Vector2(frac.x * size.x, frac.y * size.y)
		for i in 16:
			var angle: float = rng.randf_range(-PI * 0.78, -PI * 0.22)
			var speed: float = rng.randf_range(100.0, 280.0)
			_particles.append({
				"off": Vector2.ZERO,
				"vel": Vector2(cos(angle), sin(angle)) * speed,
				"age": 0.0,
				"life": rng.randf_range(0.5, 0.85),
				"size": rng.randf_range(2.1, 4.8),
				"color": [AdventureHud.GOLD_LIGHT, AdventureHud.GOLD,
					Color("C89B5F"), Color("FFF0C0")][i % 4],
			})
		set_process(true)

	func _process(delta: float) -> void:
		_t += delta
		var any_left := false
		for p in _particles:
			var age: float = float(p["age"]) + delta
			p["age"] = age
			if age < float(p["life"]):
				var vel: Vector2 = p["vel"] as Vector2
				vel.y += 640.0 * delta
				p["vel"] = vel
				p["off"] = (p["off"] as Vector2) + vel * delta
				any_left = true
		if any_left:
			queue_redraw()
		else:
			set_process(false)
			queue_free()

	func _draw() -> void:
		for p in _particles:
			var age: float = float(p["age"])
			var life: float = float(p["life"])
			var a: float = clampf(1.0 - age / life, 0.0, 1.0)
			var c: Color = p["color"] as Color
			c.a = a
			draw_circle(_origin + (p["off"] as Vector2), float(p["size"]), c)

static func pill_title(term: String, k: float = 1.0, speak_text: String = "",
		max_width: float = 0.0, accent_rim: bool = false, font_px: int = 0,
		speak_bg: Color = Color(1.0, 1.0, 1.0, 1.0)) -> PanelContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pad_x: int = s(26, k)
	var pad_y: int = maxi(2, s(8, k))
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["blue_600"]
	sb.set_corner_radius_all(maxi(4, s(10, k)))
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	sb.shadow_color = Color(0, 0, 0, 0.30)
	sb.shadow_size = maxi(1, s(3, k))
	sb.shadow_offset = Vector2(0, maxi(1, s(3, k)))
	if accent_rim:
		sb.border_width_left = 2
		sb.border_width_right = 2
		sb.border_width_top = 2
		sb.border_width_bottom = 2
		sb.border_color = ThemeFactory.COLORS["cyan_500"]
	p.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", s(8, k))
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(row)

	# The source asks for a speaker beside the term. It must exist even on a
	# device with no installed voice, where `say_control` opens the readable
	# fallback instead of silently leaving the learner with no control at all.
	# That is why this is whether the control is WANTED, not whether the
	# platform can currently speak.
	var show_speaker: bool = not speak_text.is_empty()
	var fs: int = maxi(11, font_px) if font_px > 0 else maxi(11, s(30, k))
	var f: Font = ThemeFactory.font(&"black")
	if max_width > 0.0:
		var reserve: float = float(pad_x * 2) + float(s(8, k))
		if show_speaker:
			reserve += maxf(22.0, sf(22, k)) + float(s(8, k))
		var avail: float = maxf(48.0, max_width - reserve)
		var natural: float = f.get_string_size(term, HORIZONTAL_ALIGNMENT_LEFT,
			-1, fs).x
		if natural > avail:
			fs = maxi(10, int(fs * avail / natural))

	var l := UIKit.label(term, fs, ThemeFactory.COLORS["white"], &"black")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	# NO clip_text: with clip_text the Label's minimum width collapses to 1px
	# and the surrounding container hands it that pixel instead of the measured
	# text, which clipped the term to a sliver (the exact defect that small
	# autowrapped label had on the Concept board).
	row.add_child(l)

	# The term on the board is in the active language, so its pronunciation
	# must use that language too. Passing EN here made a Tagalog term use an
	# English voice even when a Filipino voice was installed.
	if show_speaker:
		row.add_child(say_control(speak_text, Localization.current_language, k,
			"sound", speak_bg))
	return p

# ============================================================ DEFINITION CARD

## The vocabulary card (`.defcard`): warm paper, thin coral rule, centred navy
## pill title, then the English and Tagalog definitions as left-aligned prose
## with a heavy lead-in word.
##
## Returns the PanelContainer; the caller adds it to the page and positions it,
## because the reference gives this card explicit insets rather than letting a
## container lay it out.
static func definition_card(term: String, k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.content_margin_left = s(30, k)
	sb.content_margin_right = s(30, k)
	sb.content_margin_top = maxi(8, s(22, k))
	sb.content_margin_bottom = maxi(8, s(22, k))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["paper_border"]
	p.add_theme_stylebox_override("panel", sb)
	p.set_meta("term", term)
	return p

## One "English:" / "Tagalog:" paragraph inside the vocabulary card.
static func definition_line(lead: String, text: String, k: float = 1.0,
		speak_tag: String = "") -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", s(6, k))
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lead_l := UIKit.label(lead, maxi(11, s(18, k)),
		ThemeFactory.COLORS["text_dark"], &"black")
	head.add_child(lead_l)
	if not speak_tag.is_empty():
		head.add_child(say_button(speak_tag, k, "sound"))
	col.add_child(head)

	var body := UIKit.label(text, maxi(11, s(18, k)),
		ThemeFactory.COLORS["text_dark"], &"semibold")
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(body)
	return col

## The reference's round speaker control (`.say`): a bordered circle that
## speaks a term or a sentence, and turns green while it is speaking.
##
## The control is ALWAYS built, even when the device has no text-to-speech
## engine. It used to be omitted in that case, which left a learner on a phone
## without TTS with no control at all and no explanation. It now speaks where a
## voice exists and opens the same readable text as a fallback where it does
## not. A missing voice must not remove a control the source requires.
##
## `lang` selects the voice: "" is the current language, "en" and "tl" force one.
## A Tagalog sentence read by an English voice is worse than no pronunciation at
## all, so the language travels with the text rather than being inferred from
## the app's setting.
static func say_control(text: String, lang: String = "", k: float = 1.0,
		icon: String = "sound", bg: Color = ThemeFactory.COLORS["white"]) -> Control:
	return say_button(text, k, icon, bg, lang)

## The pronunciation button itself.
##
## Tints green while the voice is running, which is the `.say.speaking` state the
## reference describes. `AudioManager` gives no reliable "finished" callback, so
## the tint is refreshed on a timer rather than left on until the next press.
## `lang` is LAST, not second, on purpose. `say_button` predates per-language
## voices and was called as `say_button(text, k, icon, bg)` from two places; putting
## `lang` in second position silently rebinds those callers' `k` (a float) to a
## String parameter, which is a parse error rather than a wrong voice.
static func say_button(text: String, k: float = 1.0, icon: String = "sound",
		bg: Color = ThemeFactory.COLORS["white"], lang: String = "") -> Button:
	# An empty language means "the language the app is in". The controls
	# that are built once and re-pointed - the lesson page's and the quiz
	# question's - are built with an empty language, and the lesson text
	# carries the English and the Tagalog of one idea in a single string.
	# Leaving it empty would read the English half to a Filipino learner.
	if lang.is_empty():
		lang = Localization.current_language
	# The drawn circle was 22 px at the smallest screen scale, which is a
	# coin-sized mark on a phone. It is 26 px now, and the TARGET is 48 dp
	# rather than the 44 floor, because the speaker is a primary control a
	# learner aims at with a thumb.
	#
	# The layout audit cannot catch this: the control only exists on a
	# platform that has a text-to-speech voice, and the headless audit does
	# not have one.
	var d: float = maxf(26.0, sf(24.0 if icon == "sound" else 30.0, k))
	var touch: float = maxf(float(ThemeFactory.TOUCH_PRIMARY), d)
	var b := Button.new()
	b.custom_minimum_size = Vector2(touch, touch)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.focus_mode = Control.FOCUS_NONE
	# A voice is a platform capability, not a build-time constant: the same APK
	# may run on a phone with a TTS engine and on one without. The control is
	# built either way; only its behaviour and its tint differ.
	var has_voice: bool = AudioManager.can_speak(lang)
	var ink: Color = ThemeFactory.COLORS["text_dark"] if has_voice \
		else ThemeFactory.COLORS["text_muted"]
	b.tooltip_text = Localization.t("pronounce") if has_voice \
		else Localization.t("audio_unavailable_body")
	b.set_meta("say_text", text)
	b.set_meta("say_lang", lang)
	b.set_meta("say_unavailable", not has_voice)
	b.add_theme_stylebox_override("normal", _say_style(bg, ink))
	b.add_theme_stylebox_override("hover", _say_style(bg.lightened(0.04), ink))
	b.add_theme_stylebox_override("pressed", _say_style(bg.darkened(0.08), ink))
	var ic: Control = load("res://scripts/ui/game_icon.gd").new()
	ic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The ICON keeps the size the design calls for and is centred in the
	# larger target, so the control reads the same and can be hit with a thumb.
	var inset: float = (touch - d) * 0.5
	ic.offset_left = inset
	ic.offset_right = -inset
	ic.offset_top = inset
	ic.offset_bottom = -inset
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ic.set("kind", icon)
	ic.set("tint", ink)
	b.add_child(ic)
	b.pressed.connect(func() -> void:
		# No voice: open the readable fallback. The full text is reproduced in
		# the dialog (and is already on screen), so nothing the learner needs is
		# removed by a device limitation.
		if not AudioManager.can_speak(lang):
			_show_read_fallback(b)
			return
		# A SECOND TAP STOPS. One control, three behaviours: play, replay and
		# stop, with no extra buttons on a screen a child is looking at. It
		# also means a learner who starts a long narration and wants it gone can
		# make it gone with the button they already know.
		if AudioManager.is_speaking() and _say_is_mine(b, lang):
			# THE SAME BUTTON, TAPPED AGAIN: stop. A different button must
			# REPLACE the speech, not stop it (see _say_is_mine). speak()
			# cancels the old request itself, so falling through here would
			# play the new entry over - never under - the old one.
			AudioManager.stop_speaking()
			ic.set("tint", ink)
			b.add_theme_stylebox_override("normal", _say_style(bg, ink))
			return
		# The text is read from the button AT PRESS TIME, not captured when the
		# control was built: the same control then speaks whatever sentence it
		# was last given, which is what a quiz question needs - one control,
		# one hundred and fifty different questions.
		var spoken = b.get_meta("say_text", text)
		var said: bool = false
		if spoken is Array:
			said = AudioManager.speak_units(spoken, lang, b)
		else:
			said = AudioManager.speak(str(spoken), lang, b)
		if not said:
			# Nothing could be said - a language the device has no voice
			# for, and no bundled clip. The full text is reproduced in the
			# dialog (and is already on screen), so nothing the learner
			# needs is removed by a device limitation.
			_show_read_fallback(b)
			return
		_say_watch(b, ic, bg)
	)
	return b

## Whether `b` is the control currently speaking THIS text.
##
## Speech state is global (one voice), so "is anything speaking" cannot tell
## a second tap on the SAME entry (stop) from a tap on a DIFFERENT entry
## (replace). The speaking node is tracked by AudioManager; a press stops
## only when it comes from that node and carries the same text and language.
## Any other press falls through to speak(), which cancels the old request
## before starting the new one - so two entries never overlap, and tapping
## entry B while entry A plays now plays B instead of silencing both.
static func _say_is_mine(b: Button, lang: String) -> bool:
	if AudioManager.speaking_speaker() != b:
		return false
	var raw: Variant = b.get_meta("say_text", null)
	var now: String
	if raw is Array:
		var parts: Array[String] = []
		for item in raw:
			var piece: String = str(item).strip_edges()
			if not piece.is_empty():
				parts.append(piece)
		now = "
".join(parts)
	else:
		now = str(raw).strip_edges()
	return now == AudioManager.speaking_text() 		and str(b.get_meta("say_lang", lang)) == lang

## The no-voice fallback: a modal that says why the device cannot speak and
## shows the text the control would have read. Built at press time so it is
## never part of the screen's layout.
static func _show_read_fallback(b: Button) -> void:
	var tree := b.get_tree()
	if tree == null:
		return
	# A control may carry an Array of lines (the lesson pages and the Concept
	# of the Day read their text unit by unit). Reproduce every line, in
	# order, the way the voice would have said them.
	var raw: Variant = b.get_meta("say_text", "")
	var spoken: String
	if raw is Array:
		var parts: PackedStringArray = PackedStringArray()
		for item in raw:
			var piece: String = str(item).strip_edges()
			if not piece.is_empty():
				parts.append(piece)
		spoken = "\n".join(parts)
	else:
		spoken = str(raw).strip_edges()
	var dlg := AcceptDialog.new()
	dlg.title = Localization.t("audio_unavailable_title")
	if spoken.is_empty():
		# The no-text case: the learner still learns WHY there is nothing to
		# read, instead of a dialog trailing an empty paragraph.
		dlg.dialog_text = Localization.t("audio_unavailable_body")
	else:
		dlg.dialog_text = "%s\n\n%s" % [Localization.t("audio_unavailable_body"), spoken]
	dlg.ok_button_text = Localization.t("close")
	dlg.confirmed.connect(dlg.queue_free)
	dlg.canceled.connect(dlg.queue_free)
	tree.root.add_child(dlg)
	var vp: Vector2 = b.get_viewport_rect().size if b.is_inside_tree() else Vector2(800, 480)
	dlg.popup_centered(Vector2i(int(minf(460.0, vp.x * 0.82)), 0))

## Points an existing speaker control at a new sentence.
##
## The control is built once and re-pointed, so a screen that speaks a
## different sentence on every question needs one control, not a hundred and
## fifty. A control that does not exist (a platform with no voice) is left
## alone.
##
## `text` is either a String or an Array of Strings. A sequence is spoken as
## a sequence - one clip per line, each looked up on its own - because the
## lesson pages are read as their own lines and each line is a thing the app
## might also ask for by itself.
static func set_say_text(control: Control, text) -> void:
	if control == null or not is_instance_valid(control):
		return
	if control is Button:
		(control as Button).set_meta("say_text", text)
		return
	for child in control.get_children():
		set_say_text(child, text)

## Repaints a speaker while the voice runs and restores it afterwards.
##
## A one-shot timer rather than a per-frame poll: the engine reports no reliable
## speech-finished event across platforms, and a timer that fires a few times over
## the length of one word costs nothing and cannot leave the control stuck green.
## The ceiling is 600 x 0.1 s (a minute of polling): a short press breaks out of
## the loop on the first tick after `is_speaking()` flips, exactly as before, but
## a passage read over many seconds - the full Concept of the Day narration, for
## example - keeps the tint honestly in step with the voice instead of going
## dark halfway through the definition.
static func _say_watch(b: Button, ic: Control, bg: Color) -> void:
	var ticks: int = 0
	var tree := b.get_tree()
	while ticks < 600:
		await tree.create_timer(0.1).timeout
		ticks += 1
		# Re-check AFTER the await, every time. The loop spans up to four
		# seconds and Definitions renders the whole glossary, so pressing Back
		# mid-word frees both nodes while this coroutine is parked on the timer;
		# resuming and calling methods on them is an unhandled error.
		if not is_instance_valid(b) or not is_instance_valid(ic) \
				or not b.is_inside_tree():
			return
		var on: bool = AudioManager.is_speaking()
		var tint: Color = ThemeFactory.COLORS["green_600"] if on \
			else ThemeFactory.COLORS["text_dark"]
		ic.set("tint", tint)
		b.add_theme_stylebox_override("normal", _say_style(bg, tint))
		if not on:
			break

static func _say_style(bg: Color, edge: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(999)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = edge
	return sb

# =========================================================== QUIZ COMPONENTS

## The red QUIZZES tag, the circular countdown and the points read-out, laid
## across the top of the quiz screen exactly as `.s8` does.
##
## Returns [qtag, timer_host, points_host]; the quiz owns the timer and points
## nodes and updates them in place.
static func quiz_topbar(k: float = 1.0) -> Array:
	var qtag := red_chip(Localization.t("quizzes"), k)

	var timer_host := Control.new()
	timer_host.custom_minimum_size = Vector2(s(36, k), s(36, k))
	timer_host.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var pts_host := VBoxContainer.new()
	pts_host.add_theme_constant_override("separation", 0)
	pts_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cap := UIKit.label(Localization.t("points_acquired"),
		maxi(8, s(11, k)), ThemeFactory.COLORS["ink"], &"extrabold")
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	pts_host.add_child(cap)
	return [qtag, timer_host, pts_host]

## The circular countdown (`.timer`): 3px red ring on white, red heavy digits.
class QuizTimer extends Control:
	var seconds_left: int = 30
	var limit: int = 30

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var r: float = minf(size.x, size.y) * 0.5
		var c: Vector2 = size * 0.5
		RefArt.dot(self, c, r, ThemeFactory.COLORS["white"])
		draw_arc(c, r - 1.5, 0.0, TAU, 32, ThemeFactory.COLORS["coral_500"], 3.0, true)
		# A tick arc that unwinds as the clock runs down, so the ring is
		# readable at a glance from across a classroom.
		if limit > 0 and seconds_left > 0:
			var frac: float = clampf(float(seconds_left) / float(limit), 0.0, 1.0)
			draw_arc(c, r - 1.5, -PI * 0.5, -PI * 0.5 + TAU * frac, 32,
				ThemeFactory.COLORS["green_600"], 3.0, true)
		var f: Font = ThemeFactory.font(&"black")
		var fs: int = maxi(9, int(15.0 * REF * (size.x / maxf(1.0, 56.0))))
		var txt: String = str(seconds_left)
		var w: float = f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(f, Vector2(c.x - w * 0.5, c.y + f.get_ascent(fs) * 0.36), txt,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			ThemeFactory.COLORS["coral_500"] if seconds_left > 5
				else ThemeFactory.COLORS["coral_700"])

## One answer plate (`.opts button`): white, 2px dark rule, left-aligned bold
## text, and the reference's green / red answer states.
static func quiz_option(text: String, k: float = 1.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, sf(38, k)))
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = false
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "body", maxi(10, s(15, k)))
	for st in ["font_color", "font_color_hover", "font_color_pressed", "font_focus_color"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["text_dark"])
	b.add_theme_stylebox_override("normal",
		_flat_plate(ThemeFactory.COLORS["white"], ThemeFactory.COLORS["text_dark"]))
	b.add_theme_stylebox_override("hover",
		_flat_plate(ThemeFactory.COLORS["cream"], ThemeFactory.COLORS["text_dark"]))
	b.add_theme_stylebox_override("pressed",
		_flat_plate(ThemeFactory.COLORS["peach_200"], ThemeFactory.COLORS["text_dark"]))
	b.add_theme_stylebox_override("disabled",
		_flat_plate(ThemeFactory.COLORS["pale_400"], ThemeFactory.COLORS["text_dark"]))
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.01)
	return b

## Paints an answer plate as CORRECT (`.opts button.ok`).
static func mark_option_ok(b: Button) -> void:
	b.add_theme_stylebox_override("normal",
		_flat_plate(ThemeFactory.COLORS["answer_ok_bg"],
			ThemeFactory.COLORS["answer_ok_border"]))
	b.add_theme_stylebox_override("hover",
		_flat_plate(ThemeFactory.COLORS["answer_ok_bg"],
			ThemeFactory.COLORS["answer_ok_border"]))

## Paints an answer plate as WRONG (`.opts button.no`).
static func mark_option_no(b: Button) -> void:
	b.add_theme_stylebox_override("normal",
		_flat_plate(ThemeFactory.COLORS["answer_no_bg"],
			ThemeFactory.COLORS["answer_no_border"]))
	b.add_theme_stylebox_override("hover",
		_flat_plate(ThemeFactory.COLORS["answer_no_bg"],
			ThemeFactory.COLORS["answer_no_border"]))

## The two-up illustrated panel beside the answers (`.scene`): two pale halves,
## each with its own picture, and a dark caption bar along the bottom.
##
## `pictures` is a list of [draw Callable, caption String]. Anything without a
## picture - the questions the bank has no scene art for - falls back to a
## centred prompt, which is what the specification itself does.
static func quiz_scene(k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _flat_plate(ThemeFactory.COLORS["white"],
		ThemeFactory.COLORS["text_dark"]))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return p

## Splits the quiz scene panel into its two halves.
static func quiz_scene_halves(host: PanelContainer, k: float = 1.0) -> Array:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	host.add_child(row)
	var a := QuizSceneHalf.new()
	a.set("tint", ThemeFactory.COLORS["blue_50"])
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(a)
	var b := QuizSceneHalf.new()
	b.set("tint", ThemeFactory.COLORS["peach_200"])
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(b)
	return [a, b]

## One half of the quiz scene panel: pale ground, a caller-supplied picture, and
## the dark caption bar the reference puts at the bottom.
class QuizSceneHalf extends Control:
	var tint: Color = Color(1, 1, 1, 1)
	var caption: String = ""
	var picture: Callable = Callable()
	var fallback: String = ""

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), tint)
		var bar_h: float = maxf(16.0, size.y * 0.14)
		var art := Rect2(Vector2.ZERO, size - Vector2(0, bar_h))
		if picture.is_valid():
			picture.call(self, art)
		elif not fallback.is_empty():
			RefArt.label_in(self, art, fallback, maxi(9, int(art.size.y * 0.11)),
				ThemeFactory.COLORS["ink"], &"extrabold")
		draw_rect(Rect2(Vector2(0, size.y - bar_h), Vector2(size.x, bar_h)),
			Color("0D1B2E"))
		RefArt.label_in(self,
			Rect2(Vector2(4, size.y - bar_h), Vector2(size.x - 8.0, bar_h)),
			caption, maxi(8, int(bar_h * 0.62)),
			ThemeFactory.COLORS["white"], &"bold")

# ========================================================== DISCUSSION SHEET

## The five-column guided worksheet (`.cols`).
##
## ILLUSTRATION / GIVEN / FORMULA / EXECUTION / EVALUATION, each column a pastel
## from one family, separated by 2px rules, with the last column given extra
## width because it carries the final answer. This is the structural centrepiece
## of the Discussion screen and is not optional decoration: it is how the
## reference teaches the five-step procedure.
##
## Returns [frame, row]; `frame` carries the outer 2px rule so the sheet reads as
## one ruled table rather than five unrelated cards.
static func work_sheet(k: float = 1.0) -> Array:
	var frame := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["white"]
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["work_rule"]
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	frame.add_theme_stylebox_override("panel", sb)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(row)
	return [frame, row]

## One worksheet column: pastel ground, centred heavy heading, body content.
##
## `weight` is the reference's `grid-template-columns` fraction for this column,
## passed as an explicit stretch ratio so the proportions survive at any width.
static func work_column(heading: String, bg: Color, k: float = 1.0,
		weight: float = 1.0, last: bool = false) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.content_margin_left = s(10, k)
	sb.content_margin_right = s(10, k)
	sb.content_margin_top = maxi(4, s(7, k))
	sb.content_margin_bottom = maxi(4, s(7, k))
	sb.border_width_right = 0 if last else 2
	sb.border_width_left = 0
	sb.border_width_top = 0
	sb.border_width_bottom = 0
	sb.border_color = ThemeFactory.COLORS["work_rule"]
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_stretch_ratio = maxf(0.1, weight)
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", maxi(2, s(4, k)))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(vb)
	if not heading.is_empty():
		var h := UIKit.label(heading, maxi(9, s(12, k)),
			ThemeFactory.COLORS["text_dark"], &"black")
		h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vb.add_child(h)
	return p

## The white-bordered box the reference draws the final numeric answer in
## (`.cols .c4 span{border:2px solid #222;background:#fff8d0}`).
static func answer_box(text: String, k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _flat_plate(
		ThemeFactory.COLORS["work_answer_box"], ThemeFactory.COLORS["text_dark"]))
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var l := UIKit.label(text, maxi(10, s(14, k)), ThemeFactory.COLORS["text_dark"],
		&"black")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p

## The problem strip above the worksheet (`.prob`).
static func problem_strip(k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _flat_plate(
		ThemeFactory.COLORS["work_problem"], ThemeFactory.COLORS["work_rule"]))
	var l := UIKit.label("", maxi(9, s(12.5, k)), ThemeFactory.COLORS["text_dark"],
		&"semibold")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.set_meta("role", "problem")
	p.add_child(l)
	return p

## Sets the worksheet problem text, keeping the heavy lead-in.
static func set_problem(p: PanelContainer, lead: String, text: String) -> void:
	for c in p.get_children():
		if c is Label and str((c as Label).get_meta("role", "")) == "problem":
			(c as Label).text = "%s %s" % [lead, text]
			return

# ============================================================== LAB FURNITURE

## The LAB CONTROLS panel (`.ctrl`): near-white plate, thin blue-grey rule, a
## tinted heading bar and body content sized in the reference's small type.
static func lab_controls(k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.92)
	sb.content_margin_left = s(8, k)
	sb.content_margin_right = s(8, k)
	sb.content_margin_top = s(6, k)
	sb.content_margin_bottom = s(6, k)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = ThemeFactory.COLORS["sky_control_border"]
	p.add_theme_stylebox_override("panel", sb)
	return p

## The tinted `LAB CONTROLS` heading (`.ctrl h5`).
static func panel_heading(text: String, k: float = 1.0,
		bg: Color = ThemeFactory.COLORS["sky_control_head"]) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.content_margin_left = s(4, k)
	sb.content_margin_right = s(4, k)
	sb.content_margin_top = maxi(1, s(2, k))
	sb.content_margin_bottom = maxi(1, s(2, k))
	p.add_theme_stylebox_override("panel", sb)
	var l := UIKit.label(text, maxi(8, s(10.5, k)), ThemeFactory.COLORS["text_dark"],
		&"black")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p.add_child(l)
	return p

## A `label ............ value` row inside the lab panel (`.ctrl .row2`).
static func lab_row(name_text: String, value_text: String, k: float = 1.0,
		value_col: Color = ThemeFactory.COLORS["blue_600"]) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", s(4, k))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var a := UIKit.label(name_text, maxi(8, s(10.5, k)),
		ThemeFactory.COLORS["text_dark"], &"semibold")
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	a.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(a)
	var b := UIKit.label(value_text, maxi(8, s(10.5, k)), value_col, &"black")
	b.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(b)
	return row

## The INQUIRY CHALLENGES panel (`.inq`).
static func inquiry_panel(title: String, items: Array, k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["sky_inquiry"]
	sb.content_margin_left = s(8, k)
	sb.content_margin_right = s(8, k)
	sb.content_margin_top = s(6, k)
	sb.content_margin_bottom = s(6, k)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = ThemeFactory.COLORS["sky_control_border"]
	p.add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", maxi(2, s(4, k)))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(vb)
	vb.add_child(panel_heading(title, k))
	for i in items.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", s(4, k))
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var n := UIKit.label("%d." % (i + 1), maxi(8, s(10, k)),
			ThemeFactory.COLORS["ink_note"], &"black")
		row.add_child(n)
		var t := UIKit.label(str(items[i]), maxi(8, s(10, k)),
			ThemeFactory.COLORS["text_dark"], &"semibold")
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(t)
		vb.add_child(row)
	return p

## The black terminal value box (`.read`): dark plate, monospaced-feel labels,
## values in the reference's terminal green.
class Readout extends Control:
	var lines: Array = []
	var pad: float = 8.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	## `lines` is a list of [label, value, unit]; the unit is drawn dim.
	func set_lines(value: Array) -> void:
		lines = value
		queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		var sb := StyleBoxFlat.new()
		sb.bg_color = ThemeFactory.COLORS["terminal_bg"]
		sb.border_width_left = 2
		sb.border_width_right = 2
		sb.border_width_top = 2
		sb.border_width_bottom = 2
		sb.border_color = ThemeFactory.COLORS["terminal_border"]
		sb.draw(get_canvas_item(), r)
		var f: Font = ThemeFactory.font(&"bold")
		var vs: int = maxi(8, int(round(11.0 * REF * _unit())))
		var lh: float = vs * 1.55
		var y: float = pad + vs
		for l in lines:
			var lead: String = str(l[0])
			var val: String = str(l[1])
			var unit: String = str(l[2]) if l.size() > 2 else ""
			var name_w: float = f.get_string_size(lead, HORIZONTAL_ALIGNMENT_LEFT,
				-1, vs).x
			draw_string(f, Vector2(pad, y), lead, HORIZONTAL_ALIGNMENT_LEFT, -1, vs,
				Color(1, 1, 1, 0.92))
			var val_w: float = f.get_string_size(val, HORIZONTAL_ALIGNMENT_LEFT,
				-1, vs).x
			var vx: float = size.x - pad - val_w
			if not unit.is_empty():
				var uw: float = f.get_string_size(unit, HORIZONTAL_ALIGNMENT_LEFT,
					-1, vs).x
				vx -= uw + 4.0
				draw_string(f, Vector2(vx + val_w + 4.0, y), unit,
					HORIZONTAL_ALIGNMENT_LEFT, -1, vs, Color(1, 1, 1, 0.55))
			draw_string(f, Vector2(vx, y), val, HORIZONTAL_ALIGNMENT_LEFT, -1, vs,
				ThemeFactory.COLORS["terminal_value"])
			if vx - pad < name_w:
				# Too narrow for a two-column line: fall back to one column so
				# the value is never drawn on top of its own label.
				draw_string(f, Vector2(pad, y + lh * 0.85), val,
					HORIZONTAL_ALIGNMENT_LEFT, -1, vs,
					ThemeFactory.COLORS["terminal_value"])
				y += lh * 1.85
			else:
				y += lh

	func _unit() -> float:
		return clampf(size.x / 180.0, 0.55, 1.25)

## The play area behind the lab (`.play`): pale blue with a soft vertical wash.
static func play_area(k: float = 1.0) -> Control:
	var p: Control = RefArt.GradientBody.new()
	p.set("top_color", ThemeFactory.COLORS["sky_play_top"])
	p.set("bottom_color", ThemeFactory.COLORS["pale_400"])
	return p

## The ground the lab objects stand on (`.ground`): tan tarmac with a dark lip.
static func ground_height(k: float = 1.0) -> float:
	return sf(78, k)

# ================================================================= RESULTS

## One row of the score summary (`.sum li`): a coloured square glyph, a label,
## and the value in its own bordered box pushed to the right.
static func result_row(glyph: String, tint: Color, label_text: String,
		value_text: String, k: float = 1.0) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", s(12, k))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var dot_plate := PanelContainer.new()
	dot_plate.custom_minimum_size = Vector2(s(26, k), s(26, k))
	dot_plate.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var dsb := StyleBoxFlat.new()
	dsb.bg_color = tint
	dsb.set_corner_radius_all(7)
	dot_plate.add_theme_stylebox_override("panel", dsb)
	var g := UIKit.label(glyph, maxi(9, s(14, k)), Color(1, 1, 1, 1), &"black")
	g.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	g.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	dot_plate.add_child(g)
	row.add_child(dot_plate)

	var l := UIKit.label(label_text, maxi(10, s(17, k)), ThemeFactory.COLORS["ink"],
		&"extrabold")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)

	var v := PanelContainer.new()
	v.custom_minimum_size = Vector2(s(120, k), 0)
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var vsb := StyleBoxFlat.new()
	vsb.bg_color = ThemeFactory.COLORS["white"]
	vsb.content_margin_left = s(12, k)
	vsb.content_margin_right = s(12, k)
	vsb.content_margin_top = maxi(2, s(5, k))
	vsb.content_margin_bottom = maxi(2, s(5, k))
	vsb.border_width_left = 1
	vsb.border_width_right = 1
	vsb.border_width_top = 1
	vsb.border_width_bottom = 1
	vsb.border_color = Color("CDBFA8")
	v.add_theme_stylebox_override("panel", vsb)
	var vl := UIKit.label(value_text, maxi(11, s(19, k)),
		ThemeFactory.COLORS["text_dark"], &"black")
	vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(vl)
	row.add_child(v)
	return row

## The percentage medallion (`.medal`): white plate, huge navy percentage, a
## line of praise, and the review control beneath it.
static func medal(pct_text: String, praise_text: String, k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", _flat_plate(ThemeFactory.COLORS["white"],
		Color("CDBFA8")))
	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", maxi(2, s(6, k)))
	p.add_child(vb)

	var big := UIKit.label(pct_text, maxi(20, s(44, k)),
		ThemeFactory.COLORS["blue_600"], &"black")
	big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(big)

	var praise := UIKit.label(praise_text, maxi(9, s(14, k)),
		ThemeFactory.COLORS["ink"], &"extrabold")
	praise.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	praise.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(praise)
	return p

# ================================================================== SETTINGS

## One settings row (`.si`): label with an optional sub-line, and a control on
## the right. The control is passed in rather than chosen by a name so a row can
## carry a switch, a segment group or a button without the row knowing which.
static func settings_row(title: String, subtitle: String, k: float = 1.0) -> Array:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.content_margin_left = s(14, k)
	sb.content_margin_right = s(14, k)
	sb.content_margin_top = maxi(5, s(10, k))
	sb.content_margin_bottom = maxi(5, s(10, k))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["text_dark"]
	p.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", s(10, k))
	p.add_child(row)

	var texts := VBoxContainer.new()
	texts.add_theme_constant_override("separation", 1)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var t := UIKit.label(title, maxi(10, s(15, k)), ThemeFactory.COLORS["text_dark"],
		&"black")
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	texts.add_child(t)
	if not subtitle.is_empty():
		var st := UIKit.label(subtitle, maxi(8, s(11, k)),
			ThemeFactory.COLORS["text_muted"], &"semibold")
		st.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		texts.add_child(st)
	row.add_child(texts)
	return [p, row]

## The red RESET plate on the Reset Progress row.
static func reset_plate(text: String, k: float = 1.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, sf(30, k)))
	b.clip_text = true
	for st in ["font_color", "font_color_hover", "font_color_pressed"]:
		b.add_theme_color_override(st, ThemeFactory.COLORS["white"])
	b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(b, "body", maxi(9, s(11, k)))
	b.add_theme_stylebox_override("normal",
		_flat_plate(ThemeFactory.COLORS["coral_500"], ThemeFactory.COLORS["coral_500"]))
	b.add_theme_stylebox_override("hover",
		_flat_plate(ThemeFactory.COLORS["coral_600"], ThemeFactory.COLORS["coral_600"]))
	b.add_theme_stylebox_override("pressed",
		_flat_plate(ThemeFactory.COLORS["coral_700"], ThemeFactory.COLORS["coral_700"]))
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.02)
	b.pressed.connect(func() -> void: AudioManager.sfx("click"))
	return b

# =================================================================== PROGRESS

## The left-hand progress panel (`.pl`) with the big points figure.
static func progress_panel(k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["sky_panel"]
	sb.content_margin_left = s(16, k)
	sb.content_margin_right = s(16, k)
	sb.content_margin_top = maxi(6, s(12, k))
	sb.content_margin_bottom = maxi(6, s(12, k))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["sky_panel_border"]
	p.add_theme_stylebox_override("panel", sb)
	return p

## The big navy points figure (`.big b`).
static func points_figure(total: int, caption: String, k: float = 1.0) -> VBoxContainer:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var b := UIKit.label(str(total), maxi(20, s(46, k)),
		ThemeFactory.COLORS["blue_600"], &"black")
	b.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(b)
	var c := UIKit.label(caption, maxi(8, s(13, k)), ThemeFactory.COLORS["ink"],
		&"extrabold")
	c.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(c)
	return vb

## One labelled progress rule (`.bar`): name, then a track with a green fill.
static func progress_bar(name_text: String, fraction: float, k: float = 1.0) -> VBoxContainer:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", maxi(1, s(3, k)))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var n := UIKit.label(name_text, maxi(8, s(12, k)), ThemeFactory.COLORS["ink"],
		&"extrabold")
	n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(n)
	var pct := UIKit.label("%d%%" % int(round(clampf(fraction, 0.0, 1.0) * 100.0)),
		maxi(8, s(12, k)), ThemeFactory.COLORS["ink_note"], &"black")
	pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(pct)
	vb.add_child(row)

	var track := ProgressTrack.new()
	track.set("fraction", clampf(fraction, 0.0, 1.0))
	track.set("height_px", maxf(6.0, sf(12, k)))
	track.custom_minimum_size = Vector2(0, maxf(6.0, sf(12, k)))
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(track)
	return vb

## The fill inside `progress_bar`. Drawn so the track, the rounding and the
## fill share one node and cannot drift apart between laws.
class ProgressTrack extends Control:
	var fraction: float = 0.0
	var height_px: float = 12.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var h: float = minf(size.y, height_px)
		var y: float = (size.y - h) * 0.5
		RefArt.fill_round(self, Rect2(0, y, size.x, h), h * 0.5,
			ThemeFactory.COLORS["pale_600"])
		var w: float = size.x * clampf(fraction, 0.0, 1.0)
		if w > 1.0:
			RefArt.fill_round(self, Rect2(0, y, w, h), h * 0.5,
				ThemeFactory.COLORS["green_600"])

# ==================================================================== BADGES

## A badge tile (`.bd`): paper plate, round medallion, name. Dimmed at 55% while
## locked, full colour and gold once earned.
static func badge_card(title: String, glyph: String, earned: bool,
		k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.modulate = Color(1, 1, 1, 1.0 if earned else 0.55)
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.content_margin_left = s(6, k)
	sb.content_margin_right = s(6, k)
	sb.content_margin_top = s(6, k)
	sb.content_margin_bottom = s(6, k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["text_dark"]
	p.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", maxi(2, s(6, k)))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(vb)

	var disc := BadgeMedallion.new()
	disc.set("glyph", glyph)
	disc.set("earned", earned)
	var d: float = maxf(30.0, sf(46, k))
	disc.custom_minimum_size = Vector2(d, d)
	disc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(disc)

	var t := UIKit.label(title, maxi(9, s(12, k)), ThemeFactory.COLORS["text_dark"],
		&"extrabold")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(t)
	return p

## The round badge face: gold when earned, flat grey with a padlock when not.
class BadgeMedallion extends Control:
	var glyph: String = "star"
	var earned: bool = true

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var r: float = minf(size.x, size.y) * 0.5
		var c: Vector2 = size * 0.5
		RefArt.dot(self, c, r, ThemeFactory.COLORS["badge_disc"] if earned
			else Color(0.75, 0.75, 0.75))
		if not earned:
			# The padlock, drawn rather than composed: it has to sit inside the
			# disc, and a child Control could not be centred on a disc that has
			# not been laid out yet.
			var w: float = r * 0.82
			var h: float = r * 0.64
			var body_y: float = c.y - h * 0.5 + h * 0.18
			draw_arc(Vector2(c.x, body_y), w * 0.32, PI, TAU, 14,
				Color(1, 1, 1, 0.85), maxf(1.5, r * 0.11), true)
			RefArt.fill_round(self, Rect2(c.x - w * 0.5, body_y, w, h * 0.82),
				maxf(1.5, r * 0.10), Color(1, 1, 1, 0.85))
			return
		var fs: int = maxi(8, int(r * 0.90))
		var f: Font = ThemeFactory.font(&"black")
		var probe: String = RefKit.glyph_text(glyph)
		var w2: float = f.get_string_size(probe, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(f, Vector2(c.x - w2 * 0.5, c.y + f.get_ascent(fs) * 0.36), probe,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.96))

## Maps a badge id to a single glyph the medallion can draw with the one font.
static func glyph_text(glyph: String) -> String:
	match glyph:
		"star":
			return "*"
		"check":
			return "OK"
		"trophy":
			return "1st"
		"learn":
			return "="
		"scale":
			return "="
	return "OK"

# ================================================================ WRONG ANSWERS

## One review card (`.ri`): the question, your answer in red, the correct answer
## in green, the explanation, and a per-item review plate on the right.
static func review_card(k: float = 1.0) -> Array:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.content_margin_left = s(14, k)
	sb.content_margin_right = s(14, k)
	sb.content_margin_top = s(9, k)
	sb.content_margin_bottom = s(9, k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ThemeFactory.COLORS["text_dark"]
	p.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", s(12, k))
	p.add_child(row)

	var texts := VBoxContainer.new()
	texts.add_theme_constant_override("separation", maxi(1, s(3, k)))
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(texts)
	return [p, texts, row]

## Fills a review card's text column.
static func fill_review_card(texts: VBoxContainer, question: String,
		mine: String, correct: String, explain: String, k: float = 1.0) -> void:
	for c in texts.get_children():
		c.queue_free()
	texts.add_child(UIKit.label(question, maxi(10, s(13, k)),
		ThemeFactory.COLORS["text_dark"], &"black"))
	texts.add_child(UIKit.label("%s %s" % [Localization.t("your_answer"), mine],
		maxi(9, s(12.5, k)), ThemeFactory.COLORS["coral_500"], &"extrabold"))
	texts.add_child(UIKit.label("%s %s" % [Localization.t("correct_answer"), correct],
		maxi(9, s(12.5, k)), ThemeFactory.COLORS["green_700"], &"extrabold"))
	var ex := UIKit.label(explain, maxi(9, s(12.5, k)),
		ThemeFactory.COLORS["text_dark"], &"semibold")
	ex.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	texts.add_child(ex)

# ===================================================================== INPUTS

## The reference's white input plate: flat white rectangle, thin dark rule,
## centred bold text, and the orange focus ring the specification calls out.
static func input_plate(placeholder: String, k: float = 1.0) -> LineEdit:
	var le := LineEdit.new()
	le.placeholder_text = placeholder
	le.custom_minimum_size = Vector2(0, maxf(ThemeFactory.TOUCH_MIN, sf(38, k)))
	le.alignment = HORIZONTAL_ALIGNMENT_CENTER
	le.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(le, "body", maxi(10, s(13, k)))
	le.add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])
	le.add_theme_color_override("font_color_placeholder",
		Color(0.2, 0.2, 0.2, 0.75))
	le.add_theme_color_override("caret_color", ThemeFactory.COLORS["orange_600"])
	le.add_theme_stylebox_override("normal",
		_flat_plate(ThemeFactory.COLORS["white"], ThemeFactory.COLORS["text_dark"]))
	var focus := StyleBoxFlat.new()
	focus.bg_color = ThemeFactory.COLORS["white"]
	focus.content_margin_left = 10
	focus.content_margin_right = 10
	focus.content_margin_top = 8
	focus.content_margin_bottom = 8
	focus.border_width_left = 3
	focus.border_width_right = 3
	focus.border_width_top = 3
	focus.border_width_bottom = 3
	focus.border_color = ThemeFactory.COLORS["orange_600"]
	le.add_theme_stylebox_override("focus", focus)
	var bad := focus.duplicate()
	bad.border_color = ThemeFactory.COLORS["coral_500"]
	le.add_theme_stylebox_override("read_only", bad)
	return le

## Paints a field as REJECTED, the reference's orange-to-red focus rule.
static func mark_input_invalid(le: LineEdit) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 0.95, 0.94, 1)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = ThemeFactory.COLORS["coral_500"]
	le.add_theme_stylebox_override("normal", sb)
	le.add_theme_stylebox_override("focus", sb)

# ======================================================================= MISC

## The lower-third caption plate the reference puts over a lab's play area
## (`.pad2`): near-white, thin blue-grey rule, centred.
static func caption_plate(k: float = 1.0) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.90)
	sb.content_margin_left = s(6, k)
	sb.content_margin_right = s(6, k)
	sb.content_margin_top = maxi(2, s(4, k))
	sb.content_margin_bottom = maxi(2, s(4, k))
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = ThemeFactory.COLORS["sky_control_border"]
	p.add_theme_stylebox_override("panel", sb)
	var l := UIKit.label("", maxi(8, s(11, k)), ThemeFactory.COLORS["text_dark"],
		&"extrabold")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.set_meta("role", "caption")
	p.add_child(l)
	return p

static func set_caption(p: PanelContainer, text: String) -> void:
	for c in p.get_children():
		if c is Label and str((c as Label).get_meta("role", "")) == "caption":
			(c as Label).text = text
			return

## A full-rect Control used as a page host, with the given body already painted.
static func page_with_body(body: String) -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	match body:
		"blush":
			blush_body(root)
		"teal":
			teal_body(root)
		"concept":
			concept_body(root)
		"sky":
			sky_body(root)
	return root

## A margin container sized to the reference's page insets (44 left / 34 right).
static func page_margin(k: float = 1.0, top: float = 0.0, bottom: float = 0.0) -> MarginContainer:
	var m := MarginContainer.new()
	m.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_theme_constant_override("margin_left", s(44, k))
	m.add_theme_constant_override("margin_right", s(34, k))
	m.add_theme_constant_override("margin_top", int(top))
	m.add_theme_constant_override("margin_bottom", int(bottom))
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return m

