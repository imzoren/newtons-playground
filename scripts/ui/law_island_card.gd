class_name LawIslandCard
extends Button

## One destination on the Select Laws adventure map.
##
## A destination is a hand-painted SIGN fixed to a floating island, not a
## rectangular menu card: a navy ordinal banner riding the top edge, a cream
## board with a gold inner rule and corner rivets, the law's own name and
## subtitle, a bespoke physics illustration, and a state plate at the base.
##
## It is still a Button, so keyboard focus, the touch target, the existing
## `law_id` metadata and the screen's navigation handler are unchanged. The
## plaque, glow, seals and press shading are drawn here; the labels and the
## state plate are real children so text scaling keeps working.
##
## Three visual states, exactly the three the app enforces:
##   LOCKED      muted board, slate banner, padlock seal + LOCKED plate
##   UNLOCKED    warm cream board, gold aura, PLAY plate
##   COMPLETE    cream board, green seal + COMPLETED plate
## `active` is the destination the screen has selected for this visit and gets
## the brighter, gently breathing aura.

const DEEP_TEAL := Color("153D50")
const NAVY := Color("172C46")
const SCIENCE_TEAL := Color("277F7D")
const MINT := Color("D8F0E9")
const CREAM := Color("FFF0D2")
const CREAM_LIGHT := Color("FFF9EC")
const GOLD := Color("FFC857")
const GOLD_DARK := Color("C88A1E")
const MUTED := Color("6E8183")
const GREEN := Color("2F8A62")

enum State { LOCKED, UNLOCKED, COMPLETE }

var law_id: String = ""
var law_state: int = State.LOCKED
var active: bool = false
var k: float = 1.0

var _banner_h: float = 24.0
var _ordinal: Label
var _title: Label
var _subtitle: Label
var _art: LawPhysicsArt
var _chip: PanelContainer
var _hover: bool = false
var _down: bool = false
var _glow: float = 0.0
var _glow_clock: float = 0.0
## A single deferred second pass repairs the first layout, when the wrapping
## labels have not yet been given their width by the container.
var _relayout_queued: bool = false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	resized.connect(_layout_children)
	button_down.connect(func() -> void:
		_down = true
		queue_redraw())
	button_up.connect(func() -> void:
		_down = false
		queue_redraw())
	mouse_entered.connect(func() -> void:
		_hover = true
		queue_redraw())
	mouse_exited.connect(func() -> void:
		_hover = false
		queue_redraw())
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	set_process(false)
	# The Button's own theme must never paint over the sign.
	for s in ["normal", "hover", "pressed", "focus", "disabled"]:
		add_theme_stylebox_override(s, StyleBoxEmpty.new())
	_layout_children()
	queue_redraw()

## Builds the destination. Called before the card is sized; `_layout_children`
## then places everything from the size the map layout gives the sign.
func setup(law: Dictionary, lid: String, state: int, is_active: bool,
		scale_k: float) -> void:
	law_id = lid
	law_state = state
	active = is_active
	k = scale_k

	_ordinal = UIKit.label("%s %s" % [str(law.get("number", "")).to_upper(),
		Localization.t("law_word").to_upper()],
		maxi(9, int(12.0 * k)),
		CREAM if state != State.LOCKED else Color(CREAM, 0.78), &"extrabold")
	_ordinal.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ordinal.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ordinal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ordinal.clip_text = true
	add_child(_ordinal)

	var col := VBoxContainer.new()
	col.name = "Content"
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 4)
	col.set_meta("content", true)
	add_child(col)

	_title = UIKit.label(ContentDB.law_title(law), maxi(13, ThemeFactory.fs("bar", k)),
		DEEP_TEAL if state != State.LOCKED else MUTED, &"black")
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_title)

	_subtitle = UIKit.label(str(law.get("subtitle", "")),
		maxi(10, int(float(_title.get_theme_font_size("font_size")) * 0.62)),
		Color(SCIENCE_TEAL, 0.95) if state != State.LOCKED
			else Color(MUTED, 0.90), &"bold")
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_subtitle)

	var art_row := CenterContainer.new()
	art_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(art_row)
	_art = LawPhysicsArt.new()
	_art.kind = lid
	_art.dim = state == State.LOCKED
	_art.k = k
	_art.custom_minimum_size = Vector2(64, 64)
	_art.size = Vector2(64, 64)
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art_row.add_child(_art)

	var chip_row := CenterContainer.new()
	chip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(chip_row)
	_chip = _build_chip(state, k)
	chip_row.add_child(_chip)

	tooltip_text = "%s - %s" % [ContentDB.law_title(law), _state_word(state)]
	set_process(active and state != State.LOCKED)

func _state_word(state: int) -> String:
	match state:
		State.LOCKED:
			return Localization.t("locked")
		State.COMPLETE:
			return Localization.t("completed")
	return Localization.t("play")

## Lays the real controls over the painted plaque.
##
## Everything is measured from the sign's own width and height, so the same
## component is legible on a 568x320 stress frame and on a 20:9 phone. The
## touch target is the whole sign; the plates inside it ignore the mouse.
func _layout_children() -> void:
	if _ordinal == null or _title == null:
		return
	var w: float = size.x
	var h: float = size.y
	if w < 40.0 or h < 40.0:
		return
	_banner_h = clampf(h * 0.155, 19.0, 30.0)
	var pad: float = clampf(w * 0.052, 7.0, 21.0)
	var inner_w: float = w - pad * 2.0

	_ordinal.position = Vector2(w * 0.16, 1.0)
	_ordinal.size = Vector2(w * 0.68, _banner_h - 2.0)
	var ord_fs: int = maxi(9, int(clampf(w * 0.034, 9.0, 13.0)))
	TextScale.apply_to(_ordinal, "small", ord_fs)

	var col: VBoxContainer = get_node_or_null("Content")
	if col == null:
		return

	var title_fs: int = maxi(13, int(clampf(w * 0.066, 13.0, 25.0)))
	var sub_fs: int = maxi(10, int(float(title_fs) * 0.62))
	TextScale.apply_to(_title, "section", title_fs)
	TextScale.apply_to(_subtitle, "small", sub_fs)
	# Everything that measures the text works in the size that will be drawn,
	# so the plaque keeps its height at every text-size setting.
	var title_px: int = TextScale.px("section", title_fs)
	var sub_px: int = TextScale.px("small", sub_fs)

	# A wrapping Label reports the height of its text at ONE CHARACTER wide
	# until a width is assigned, which made the column demand 646 px on a
	# 360 px sign. Pinning the label's own minimum to the measured wrap at the
	# real inner width gives the container an honest number to lay out.
	var title_h: float = _wrapped_h(_title.text, &"black", title_px, inner_w)
	var sub_h: float = _wrapped_h(_subtitle.text, &"bold", sub_px, inner_w)
	_title.custom_minimum_size = Vector2(inner_w, title_h)
	_subtitle.custom_minimum_size = Vector2(inner_w, sub_h)
	# Width FIRST: an autowrapping Label measures its minimum height against its
	# current width, so leaving it at the 1 px it was created with poisons the
	# column's minimum for as long as the container lives.
	_title.size = Vector2(inner_w, title_h)
	_subtitle.size = Vector2(inner_w, sub_h)

	var art_d: float = clampf(h * 0.36, 30.0, 124.0)
	art_d = minf(art_d, w * 0.52)
	_art.custom_minimum_size = Vector2(art_d, art_d)
	_art.size = Vector2(art_d, art_d)
	_art.queue_redraw()

	# The state plate is a drawing, not a button, so it does not have to meet
	# the 44 px control floor; the sign it sits on does.
	var chip_h: float = clampf(w * 0.085, 21.0, 34.0)
	_chip.custom_minimum_size = Vector2(0, chip_h)

	col.position = Vector2(pad, _banner_h + pad * 0.25)
	col.add_theme_constant_override("separation",
		maxi(2, int(clampf(w * 0.015, 2.0, 7.0))))
	var want_h: float = maxf(1.0, h - col.position.y - pad * 0.60)
	col.size = Vector2(inner_w, want_h)
	# First pass: the labels still report the height of one-character-wide
	# wrapping, so the column refuses to shrink to `want_h`. Once the container
	# has given them their real width their own minimum collapses; one deferred
	# pass is then enough to seat the content inside the plaque.
	if col.size.y > want_h + 1.0 and not _relayout_queued:
		_relayout_queued = true
		_layout_children.call_deferred()
	else:
		_relayout_queued = false
	queue_redraw()

## Height of `text` wrapped at `width`, measured with the label's own font.
##
## `get_multiline_string_size` uses the same WORD_SMART break the Label does,
## so the number is the height the label will actually need once it is given
## the width - without relying on the container's circular min-size pass.
func _wrapped_h(text: String, weight: StringName, fs: int, width: float) -> float:
	var font: Font = ThemeFactory.font(weight)
	if font == null:
		return float(fs) * 1.4
	var h: float = font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER,
		width, fs, -1, TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y
	return maxf(font.get_height(fs), h)

func _build_chip(state: int, scale_k: float) -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	match state:
		State.LOCKED:
			sb.bg_color = Color("4B5F65")
			sb.border_color = Color("35474C")
		State.COMPLETE:
			sb.bg_color = GREEN
			sb.border_color = Color("1E6546")
		_:
			sb.bg_color = GOLD
			sb.border_color = GOLD_DARK
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.content_margin_left = int(clampf(13.0 * scale_k, 8.0, 20.0))
	sb.content_margin_right = int(clampf(15.0 * scale_k, 9.0, 22.0))
	sb.content_margin_top = int(clampf(4.0 * scale_k, 2.0, 7.0))
	sb.content_margin_bottom = int(clampf(6.0 * scale_k, 3.0, 8.0))
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 2
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	p.add_theme_stylebox_override("panel", sb)
	p.set_meta("state_plate", true)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation",
		maxi(4, int(clampf(6.0 * scale_k, 4.0, 8.0))))
	p.add_child(row)

	var glyph := _PlateGlyph.new()
	glyph.kind = "check" if state == State.COMPLETE \
		else ("lock" if state == State.LOCKED else "play")
	glyph.tint = CREAM if state != State.UNLOCKED else DEEP_TEAL
	glyph.custom_minimum_size = Vector2(maxf(11.0, 14.0 * scale_k),
		maxf(11.0, 14.0 * scale_k))
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(glyph)

	var l := UIKit.label(_state_word(state),
		maxi(10, int(clampf(16.0 * scale_k, 10.0, 16.0))),
		CREAM if state != State.UNLOCKED else DEEP_TEAL, &"extrabold")
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(l)
	return p

# --------------------------------------------------------------------- paint

func _process(delta: float) -> void:
	if not active or law_state == State.LOCKED:
		return
	if not Motion.enabled() or not Quality.ambient_enabled:
		_glow = 0.0
		return
	_glow_clock += delta
	if _glow_clock < 0.06:
		return
	_glow_clock = 0.0
	_glow = 0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * 1.9)
	queue_redraw()

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 30.0 or h < 30.0:
		return
	var locked: bool = law_state == State.LOCKED
	var complete: bool = law_state == State.COMPLETE
	var rad: float = clampf(minf(w, h) * 0.075, 10.0, 22.0)

	if active and not locked:
		_aura(w, h, rad)

	# A cast shadow on the island grass, then the board itself. The shadow is
	# what seats the sign in the world instead of leaving it floating.
	RefArt.fill_round(self, Rect2(4.0, 9.0, w - 8.0, h - 2.0), rad,
		Color(0.05, 0.18, 0.20, 0.22))
	RefArt.fill_round(self, Rect2(0.0, 0.0, w, h - 6.0), rad,
		Color(NAVY, 1.0) if not locked else Color("40565B"))

	var inset := 3.5
	RefArt.fill_round(self, Rect2(inset, inset, w - inset * 2.0, h - 6.0 - inset),
		rad * 0.80, GOLD if not locked else Color("8FA5A2"))

	var face_rect := Rect2(inset + 2.0, inset + 2.0, w - inset * 2.0 - 4.0,
		h - 6.0 - inset * 2.0 - 4.0)
	var face_top: Color = CREAM_LIGHT if not locked else Color("E7ECE6")
	var face_bottom: Color = CREAM if not locked else Color("D9E1DA")
	RefArt.fill_round(self, face_rect, rad * 0.72, face_bottom)
	# A warm band across the upper half gives the board a lit surface without a
	# gradient shader (Compatibility renderer, lower-end Android).
	var lit := Rect2(face_rect.position, Vector2(face_rect.size.x,
		face_rect.size.y * 0.56))
	RefArt.fill_round(self, lit, rad * 0.72, face_top)

	# Mint wash and a fine inner rule.
	var wash := Rect2(face_rect.position.x + 6.0,
		face_rect.position.y + face_rect.size.y * 0.63,
		face_rect.size.x - 12.0, face_rect.size.y * 0.34)
	RefArt.fill_round(self, wash, rad * 0.5, Color(MINT, 0.35 if not locked else 0.20))
	RefArt.stroke_round(self, face_rect.grow(-3.0), rad * 0.62,
		Color(GOLD, 0.34 if not locked else 0.16), 1.0)
	# Pointer feedback tints the board itself, under the labels, so the sign
	# responds without the words moving or reflowing.
	if _down:
		RefArt.fill_round(self, face_rect, rad * 0.72, Color(NAVY, 0.08))
	elif _hover and not locked:
		RefArt.fill_round(self, face_rect, rad * 0.72, Color(1.0, 1.0, 1.0, 0.16))

	_banner(w, locked)
	_rivets(w, h, locked)
	if complete:
		_seal(Vector2(w - 20.0, _banner_h * 0.5 + 12.0), 11.0, GREEN, "check")
	elif locked:
		_seal(Vector2(w - 20.0, _banner_h * 0.5 + 12.0), 10.5,
			Color("3C4F54"), "lock")

	if _hover and not locked:
		RefArt.stroke_round(self, Rect2(0.5, 0.5, w - 1.0, h - 7.0), rad,
			Color(GOLD, 0.85), 2.0)
	if has_focus():
		RefArt.stroke_round(self, Rect2(-2.0, -2.0, w + 4.0, h + 1.0), rad + 2.0,
			Color(DEEP_TEAL, 0.85), 2.0)

## The navy ordinal banner riding the board's top edge, as in the reference.
func _banner(w: float, locked: bool) -> void:
	var x0: float = w * 0.16
	var bw: float = w * 0.68
	var bh: float = _banner_h
	var rad: float = bh * 0.34
	var fill: Color = NAVY if not locked else Color("41575C")
	RefArt.fill_round(self, Rect2(x0, 0.0, bw, bh), rad, fill)
	RefArt.stroke_round(self, Rect2(x0, 0.0, bw, bh), rad,
		GOLD if not locked else Color("7E9591"), 1.5)
	# Little shoulder plates, so the banner looks bolted to the sign.
	for side in [x0, x0 + bw]:
		draw_circle(Vector2(side, bh * 0.5), maxf(2.2, bh * 0.13),
			GOLD if not locked else Color("8FA5A2"))
	# A gold hairline under the banner.
	draw_line(Vector2(x0 + 8.0, bh + 1.0), Vector2(x0 + bw - 8.0, bh + 1.0),
		Color(GOLD, 0.50 if not locked else 0.22), 1.0, true)

func _rivets(w: float, h: float, locked: bool) -> void:
	var col: Color = GOLD_DARK if not locked else Color("7C918E")
	var r: float = maxf(1.7, minf(w, h) * 0.012)
	for p in [Vector2(11.0, 11.0), Vector2(w - 11.0, 11.0),
			Vector2(11.0, h - 17.0), Vector2(w - 11.0, h - 17.0)]:
		draw_circle(p + Vector2(0.0, 1.0), r, Color(0.06, 0.18, 0.20, 0.25))
		draw_circle(p, r, col)
		draw_circle(p + Vector2(-r * 0.25, -r * 0.25), r * 0.35,
			Color(1.0, 1.0, 1.0, 0.45))

## The warm halo on the destination the learner can enter now.
func _aura(w: float, h: float, rad: float) -> void:
	var pulse: float = 0.55 + 0.45 * _glow if _glow > 0.0 else 0.75
	for i in 4:
		var grow: float = 5.0 + float(i) * 5.0
		var a: float = (0.085 - float(i) * 0.016) * pulse
		RefArt.fill_round(self, Rect2(-grow, -grow, w + grow * 2.0, h + grow * 2.0),
			rad + grow, Color(GOLD, maxf(0.015, a)))

func _seal(at: Vector2, r: float, fill: Color, kind: String) -> void:
	draw_circle(at + Vector2(0.0, 1.5), r + 1.5, Color(0.05, 0.16, 0.18, 0.22))
	draw_circle(at, r, fill)
	draw_arc(at, r - 0.5, 0.0, TAU, 22, Color(1.0, 1.0, 1.0, 0.55), 1.2, true)
	if kind == "check":
		draw_line(at + Vector2(-r * 0.36, 0.0), at + Vector2(-r * 0.08, r * 0.32),
			CREAM, maxf(1.6, r * 0.20), true)
		draw_line(at + Vector2(-r * 0.08, r * 0.32), at + Vector2(r * 0.40, -r * 0.34),
			CREAM, maxf(1.6, r * 0.20), true)
	else:
		var bw: float = r * 0.74
		var bh: float = r * 0.52
		RefArt.fill_round(self, Rect2(at.x - bw * 0.5, at.y - bh * 0.10, bw, bh),
			maxf(1.2, r * 0.12), CREAM)
		draw_arc(at + Vector2(0.0, -bh * 0.10), r * 0.28, PI, TAU, 12,
			CREAM, maxf(1.4, r * 0.15), true)

## The tiny play / check / padlock glyph inside a state plate.
class _PlateGlyph extends Control:
	var kind: String = "play"
	var tint: Color = Color.WHITE

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 6.0:
			return
		var c: Vector2 = size * 0.5
		var u: float = d * 0.5
		match kind:
			"play":
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(-u * 0.52, -u * 0.70),
					c + Vector2(u * 0.72, 0.0),
					c + Vector2(-u * 0.52, u * 0.70),
				]), tint)
			"lock":
				var bw: float = u * 1.10
				var bh: float = u * 0.92
				RefArt.fill_round(self, Rect2(c.x - bw * 0.5, c.y - bh * 0.10,
					bw, bh), maxf(1.0, u * 0.16), tint)
				draw_arc(c + Vector2(0.0, -bh * 0.10), u * 0.42, PI, TAU, 12,
					tint, maxf(1.3, u * 0.22), true)
			_:
				draw_line(c + Vector2(-u * 0.62, 0.0), c + Vector2(-u * 0.12, u * 0.52),
					tint, maxf(1.6, u * 0.28), true)
				draw_line(c + Vector2(-u * 0.12, u * 0.52), c + Vector2(u * 0.66, -u * 0.52),
					tint, maxf(1.6, u * 0.28), true)
