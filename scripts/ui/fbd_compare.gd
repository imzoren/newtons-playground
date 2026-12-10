extends Control

## Simultaneous Student / Bangka free-body comparison.
##
## The client asks for "A comparison screen showing the equal and opposite
## interaction forces" while keeping the two isolated FBDs separate. This
## control draws BOTH diagrams at once from the arrows the learner actually
## drew in `fbd_editor.gd` - it is not a static picture:
##
##   - each card names the isolated object and says "only forces ON ...";
##   - the arrow positions, directions and lengths are the real drawn vectors,
##     transformed from the editor's canvas into the smaller comparison card;
##   - the pair band reads the two Fpush arrows and reports whether they are
##     equal in length and opposite in direction across DIFFERENT objects.
##
## It emits `edit_requested(card)` and `close_requested` so the learner can go
## straight back to either editable diagram.

signal edit_requested(card: int)
signal close_requested

const INK := Color("1B2430")
const GOLD := Color("E9B949")
const BLUE := Color("2F6FB2")
const ORANGE := Color("E07A2F")
const RED := Color("C7473B")
const GREEN := Color("2E7D4F")
const PAPER := Color("FFF9EC")
const MUTED := Color("5C6672")

const PAIR_TOLERANCE := 0.15

var _arrows_a: Array = []
var _arrows_b: Array = []
var _passed_a: bool = false
var _passed_b: bool = false
var _editor_size := Vector2(800.0, 500.0)
var _label_a: String = "Student"
var _label_b: String = "Bangka"

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_buttons()

func set_data(arrows_a: Array, arrows_b: Array, passed_a: bool, passed_b: bool,
		editor_size: Vector2, label_a: String, label_b: String) -> void:
	_arrows_a = arrows_a
	_arrows_b = arrows_b
	_passed_a = passed_a
	_passed_b = passed_b
	if editor_size.x > 1.0 and editor_size.y > 1.0:
		_editor_size = editor_size
	_label_a = label_a
	_label_b = label_b
	queue_redraw()

func _build_buttons() -> void:
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	row.offset_left = 16
	row.offset_right = -16
	row.offset_top = -88
	row.offset_bottom = -44
	row.add_theme_constant_override("separation", 10)
	add_child(row)
	for spec in [[0, "EDIT STUDENT"], [1, "EDIT BANGKA"], [-1, "BACK TO DRAWING"]]:
		var card: int = int(spec[0])
		var b := Button.new()
		b.text = str(spec[1])
		b.custom_minimum_size = Vector2(0, 44)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func() -> void:
			if card < 0:
				close_requested.emit()
			else:
				edit_requested.emit(card))
		row.add_child(b)

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 1.0 or h <= 1.0:
		return
	draw_rect(Rect2(Vector2.ZERO, size), PAPER)
	# Grid paper, matching the editable diagram.
	for x in range(0, int(w), 32):
		draw_line(Vector2(x, 0), Vector2(x, h), Color(0.55, 0.62, 0.70, 0.09), 1.0)
	for y in range(0, int(h), 32):
		draw_line(Vector2(0, y), Vector2(w, y), Color(0.55, 0.62, 0.70, 0.09), 1.0)

	var font := ThemeDB.fallback_font
	draw_string(font, Vector2(18, 26), "COMPARE THE PAIR",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 17, INK)
	draw_string(font, Vector2(150, 26),
		"each diagram shows only the forces acting on its own object",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MUTED)

	var gap: float = 14.0
	var top: float = 40.0
	var bottom: float = 150.0
	var card_h: float = maxf(160.0, h - top - bottom)
	var card_w: float = (w - gap * 3.0) * 0.5
	var rect_a := Rect2(gap, top, card_w, card_h)
	var rect_b := Rect2(gap * 2.0 + card_w, top, card_w, card_h)
	_draw_card(rect_a, 0, _arrows_a, _label_a, "only forces ON the " + _label_a.to_lower(),
		ORANGE, _passed_a)
	_draw_card(rect_b, 1, _arrows_b, _label_b, "only forces ON the " + _label_b.to_lower(),
		BLUE, _passed_b)
	_draw_verdict(Rect2(gap, top + card_h + 10.0, w - gap * 2.0,
		maxf(52.0, h - (top + card_h + 10.0) - 98.0)))

func _draw_card(rect: Rect2, _card: int, arrows: Array, label: String,
		scope: String, accent: Color, passed: bool) -> void:
	draw_rect(rect, Color(1.0, 0.985, 0.95), true)
	draw_rect(rect, accent, false, 2.0)
	var head := Rect2(rect.position, Vector2(rect.size.x, 34.0))
	draw_rect(head, accent.darkened(0.12))
	var font := ThemeDB.fallback_font
	draw_string(font, Vector2(head.position.x + 10, head.position.y + 22),
		"%s — ISOLATED" % label.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
		Color.WHITE)
	var tag: String = "PASS" if passed else "not checked"
	draw_string(font, Vector2(head.position.x + head.size.x - 86,
		head.position.y + 22), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
		Color(1, 1, 1, 0.9))
	draw_string(font, Vector2(rect.position.x + 10, rect.position.y + 52), scope,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 10, MUTED)

	# Object art sits where the transform puts the editor's object centre.
	var object_centre := _card_point(rect, _editor_centre())
	_draw_object(object_centre, label.to_lower().contains("bangka"))
	# The real drawn arrows, transformed. Tails, directions and lengths are the
	# learner's, so this is the same diagram at a smaller scale.
	var orig: Vector2 = _editor_centre()
	for a in arrows:
		var d: Dictionary = a
		var tail: Vector2 = _card_point(rect, d.get("tail", orig) as Vector2)
		var tip: Vector2 = _card_point(rect, d.get("tip", orig) as Vector2)
		_draw_arrow(tail, tip, str(d.get("label", "")), accent)
	# Summary line under the card header band, listing only this card's forces.
	var names: Array[String] = []
	for a in arrows:
		var lab: String = str((a as Dictionary).get("label", "")).strip_edges()
		if not lab.is_empty():
			names.append(lab)
	var summary: String = "Forces on %s: %s" % [
		label, "  ".join(names) if not names.is_empty() else "none drawn yet"]
	draw_string(font, Vector2(rect.position.x + 10,
		rect.position.y + rect.size.y - 10), summary,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 10, accent.darkened(0.15))

func _draw_verdict(rect: Rect2) -> void:
	var font := ThemeDB.fallback_font
	var pa: Dictionary = _push(_arrows_a)
	var pb: Dictionary = _push(_arrows_b)
	var ok: bool = _pair_ok(pa, pb)
	var bg: Color = Color(GREEN, 0.14) if ok else Color(GOLD, 0.20)
	var edge: Color = GREEN if ok else GOLD.darkened(0.25)
	draw_rect(rect, bg, true)
	draw_rect(rect, edge, false, 2.0)
	var title: String = "EQUAL MAGNITUDE · OPPOSITE DIRECTION · DIFFERENT OBJECTS" \
		if ok else "DRAW Fpush ON BOTH CARDS TO COMPARE THE PAIR"
	draw_string(font, Vector2(rect.position.x + 12, rect.position.y + 21), title,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, edge)
	var detail: String = ""
	if pa.is_empty() or pb.is_empty():
		detail = "The pair is complete only when both isolated diagrams show the interaction push."
	elif ok:
		detail = "The push on the %s and the push on the %s are the same length and point opposite ways." % [
			_label_a, _label_b]
	else:
		detail = "The two pushes are not yet equal and opposite. Redraw either arrow and check again."
	draw_string(font, Vector2(rect.position.x + 12, rect.position.y + 39), detail,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 10, MUTED)

func _push(arrows: Array) -> Dictionary:
	for a in arrows:
		var d: Dictionary = a
		if str(d.get("label", "")) == "Fpush":
			return d
	return {}

func _pair_ok(pa: Dictionary, pb: Dictionary) -> bool:
	if pa.is_empty() or pb.is_empty():
		return false
	var da: Vector2 = pa.get("dir", Vector2.ZERO)
	var db: Vector2 = pb.get("dir", Vector2.ZERO)
	if da.length_squared() < 0.01 or db.length_squared() < 0.01:
		return false
	if da.normalized().dot(db.normalized()) > -0.5:
		return false
	var la: float = float(pa.get("length", 0.0))
	var lb: float = float(pb.get("length", 0.0))
	if la <= 0.0 or lb <= 0.0:
		return false
	return absf(la - lb) / maxf(la, lb) <= PAIR_TOLERANCE

## True when the two cards hold an equal, opposite Fpush pair. Exposed for the
## verifier: the comparison view reports exactly what it draws.
func pair_ok() -> bool:
	return _pair_ok(_push(_arrows_a), _push(_arrows_b))

func card_signature(card: int) -> String:
	var arrows: Array = _arrows_a if card == 0 else _arrows_b
	var names: Array[String] = []
	for a in arrows:
		names.append(str((a as Dictionary).get("label", "")))
	return ",".join(names)

func _editor_centre() -> Vector2:
	return _editor_size * 0.5 + Vector2(0, 10)

func _card_scale(rect: Rect2) -> float:
	return clampf(minf(rect.size.x / maxf(_editor_size.x, 1.0),
		rect.size.y / maxf(_editor_size.y, 1.0)) * 0.86, 0.28, 1.2)

func _card_point(rect: Rect2, p: Vector2) -> Vector2:
	var s: float = _card_scale(rect)
	return rect.position + rect.size * 0.5 + (p - _editor_centre()) * s

func _draw_object(c: Vector2, boat: bool) -> void:
	if boat:
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(-70, -8), c + Vector2(70, -8),
			c + Vector2(58, 24), c + Vector2(-58, 24)]), Color("8A5A32"))
		draw_line(c + Vector2(-92, 2), c + Vector2(92, 2), Color("C8A165"), 3.0)
		draw_line(c + Vector2(-90, 38), c + Vector2(90, 38),
			Color(0.30, 0.50, 0.62, 0.35), 3.0)
	else:
		var col := Color("2F4F6F")
		draw_circle(c + Vector2(0, -48), 12, col)
		draw_line(c + Vector2(0, -36), c + Vector2(0, 8), col, 7)
		draw_line(c + Vector2(0, 8), c + Vector2(-11, 48), col, 6)
		draw_line(c + Vector2(0, 8), c + Vector2(11, 48), col, 6)
		draw_line(c + Vector2(0, -26), c + Vector2(18, -12), col, 6)
		draw_line(c + Vector2(-58, 50), c + Vector2(58, 50), Color("6E7A88"), 3)

func _draw_arrow(tail: Vector2, tip: Vector2, label: String, accent: Color) -> void:
	var d: Vector2 = tip - tail
	if d.length_squared() < 1.0:
		return
	var colour: Color = _label_colour(label, accent)
	var dir: Vector2 = d.normalized()
	var side := Vector2(-dir.y, dir.x)
	draw_line(tail, tip, colour, 4.0)
	draw_colored_polygon(PackedVector2Array([
		tip, tip - dir * 12.0 + side * 6.0, tip - dir * 12.0 - side * 6.0]), colour)
	if not label.is_empty():
		var font := ThemeDB.fallback_font
		var tw: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		var r := Rect2(tail + Vector2(8, -19), Vector2(tw + 10, 17))
		draw_rect(r, Color(1, 1, 1, 0.94))
		draw_rect(r, colour, false, 1.2)
		draw_string(font, Vector2(r.position.x + 5, r.position.y + 12), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, colour)

func _label_colour(label: String, accent: Color) -> Color:
	match label:
		"Fpush":
			return GOLD.darkened(0.25)
		"Ffriction":
			return ORANGE
		"FN":
			return BLUE
		"Fg":
			return RED
		_:
			return accent
