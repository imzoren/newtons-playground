extends Control

## Interactive Free Body Diagram editor.
##
## =========================================================================
## WHAT IT DOES
## =========================================================================
##
## The client's Session 8 design asks the learner to DRAW forces rather than
## read them: drag arrows onto an isolated object, rotate them, resize them and
## attach the labels Fpush, Ffriction, FN and Fg.
##
## This control owns that editing surface and nothing else. It stores arrows as
## `{tail: Vector2, tip: Vector2, label: String}` in its own pixel space, draws
## the isolated object, and lets the learner:
##
##   - tap an arrow to select it
##   - drag the shaft to MOVE it
##   - drag the tip handle to ROTATE and RESIZE it
##
## The host lab decides what a correct diagram is; this control only reports
## what was drawn, through `arrows()`. That separation is deliberate: the
## checker is physics, not a picture comparison.
##
## =========================================================================
## ONE OBJECT PER DIAGRAM
## =========================================================================
##
## The editor draws exactly ONE isolated object. The Session 8 specification is
## explicit that action and reaction must never share a diagram, so the
## bangka activity uses two editors (one per object) rather than one editor
## holding both bodies.

signal changed
signal selection_changed(index: int)

const INK := Color("1B2430")
const GOLD := Color("E9B949")
const BLUE := Color("2F6FB2")
const ORANGE := Color("E07A2F")
const RED := Color("C7473B")
const GREEN := Color("2E7D4F")
const PAPER := Color("FFF9EC")
const MUTED := Color("5C6672")

## What the isolated object is, so the stage reads as the named situation.
var object_kind: String = "cart"
## A short line under the object ("School-supply cart").
var object_caption: String = ""

## `{tail: Vector2, tip: Vector2, label: String}`.
var _arrows: Array = []
var _selected: int = -1
var _drag := ""
var _drag_index: int = -1
## Where inside the dragged arrow the pointer grabbed it, so MOVE does not
## snap the arrow's tail to the finger.
var _grab_offset := Vector2.ZERO

const TIP_HIT := 20.0
const SHAFT_HIT := 15.0
## How far from the object's centre an arrow's tail may sit and still count as
## attached to that object. The object art is drawn at `OBJECT_SCALE`, so this
## radius is that scale's half-width plus a margin; when the art was 112 px wide
## a 96 px radius already reached past every edge, and growing the art without
## growing the radius would have failed arrows whose tails sat correctly on the
## object's corner.
const ATTACH_RADIUS := 165.0
## The isolated object is drawn at this scale. At 1.0 the cart was 112 px wide
## on a ~500 px canvas - a postage stamp in the middle of empty grid paper,
## where the client's mockup shows the object filling the diagram. This scale
## makes the object the subject of the canvas, which is what the arrows point
## at.
const OBJECT_SCALE := 1.95
## Reference length of a newly added arrow, px.
const NEW_ARROW_PX := 96.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(240.0, 220.0)
	focus_mode = Control.FOCUS_ALL

# ------------------------------------------------------------------ API

func clear_arrows() -> void:
	_arrows.clear()
	_selected = -1
	queue_redraw()
	changed.emit()
	selection_changed.emit(-1)

## Adds an arrow at the object's centre pointing up, with no label yet. The
## learner then labels it and drags it into place.
func add_arrow() -> int:
	var c := _centre()
	_arrows.append({"tail": c, "tip": c + Vector2(0, -NEW_ARROW_PX), "label": ""})
	_selected = _arrows.size() - 1
	queue_redraw()
	changed.emit()
	selection_changed.emit(_selected)
	return _selected

func remove_selected() -> void:
	if _selected < 0 or _selected >= _arrows.size():
		return
	_arrows.remove_at(_selected)
	_selected = -1
	queue_redraw()
	changed.emit()
	selection_changed.emit(-1)

func set_selected_label(label: String) -> void:
	if _selected < 0 or _selected >= _arrows.size():
		return
	(_arrows[_selected] as Dictionary)["label"] = label
	queue_redraw()
	changed.emit()

## Rotates the selected arrow about its tail, keeping its length.
func rotate_selected(degrees: float) -> void:
	if _selected < 0 or _selected >= _arrows.size():
		return
	var a: Dictionary = _arrows[_selected]
	var v: Vector2 = a["tip"] - a["tail"]
	if v.length_squared() < 0.01:
		return
	v = v.rotated(deg_to_rad(degrees))
	a["tip"] = a["tail"] + v
	queue_redraw()
	changed.emit()

## Scales the selected arrow about its tail, keeping its direction.
func scale_selected(factor: float) -> void:
	if _selected < 0 or _selected >= _arrows.size():
		return
	var a: Dictionary = _arrows[_selected]
	var v: Vector2 = a["tip"] - a["tail"]
	var nv: Vector2 = v * factor
	if nv.length() < 22.0:
		nv = v.normalized() * 22.0 if v.length_squared() > 0.01 else Vector2(0, -22)
	if nv.length() > 240.0:
		nv = nv.normalized() * 240.0
	a["tip"] = a["tail"] + nv
	queue_redraw()
	changed.emit()

func selected_index() -> int:
	return _selected

## Every arrow, copied, with lengths in pixels. The host's checker reads this.
func arrows() -> Array:
	var out: Array = []
	for a in _arrows:
		var d: Dictionary = a
		out.append({
			"tail": d["tail"],
			"tip": d["tip"],
			"label": str(d["label"]),
			"dir": (d["tip"] - d["tail"]).normalized() if (d["tip"] - d["tail"]).length_squared() > 0.01 else Vector2.ZERO,
			"length": (d["tip"] - d["tail"]).length(),
			"attached": (d["tail"] - _centre()).length() <= ATTACH_RADIUS,
		})
	return out

## Puts the editor back to an earlier set of arrows (used when switching
## between the Student and Boat diagrams).
func set_arrows(list: Array) -> void:
	_arrows.clear()
	for a in list:
		var d: Dictionary = a
		_arrows.append({
			"tail": d.get("tail", _centre()),
			"tip": d.get("tip", _centre() + Vector2(0, -NEW_ARROW_PX)),
			"label": str(d.get("label", "")),
		})
	_selected = -1
	queue_redraw()
	changed.emit()
	selection_changed.emit(-1)

# ------------------------------------------------------------------ input

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_press(mb.position)
		else:
			_drag = ""
			_drag_index = -1
		accept_event()
	elif event is InputEventMouseMotion and _drag != "" \
			and (event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT:
		_drag_to((event as InputEventMouseMotion).position)
		accept_event()

func _press(pos: Vector2) -> void:
	# Tips first: they are the smaller target and the one the learner reaches
	# for to change direction.
	for i in range(_arrows.size() - 1, -1, -1):
		var a: Dictionary = _arrows[i]
		if pos.distance_to(a["tip"]) <= TIP_HIT:
			_selected = i
			_drag = "tip"
			_drag_index = i
			queue_redraw()
			selection_changed.emit(i)
			return
	for i in range(_arrows.size() - 1, -1, -1):
		var a: Dictionary = _arrows[i]
		if _distance_to_segment(pos, a["tail"], a["tip"]) <= SHAFT_HIT:
			_selected = i
			_drag = "move"
			_drag_index = i
			_grab_offset = a["tail"] - pos
			queue_redraw()
			selection_changed.emit(i)
			return
	_selected = -1
	queue_redraw()
	selection_changed.emit(-1)

func _drag_to(pos: Vector2) -> void:
	if _drag_index < 0 or _drag_index >= _arrows.size():
		return
	var a: Dictionary = _arrows[_drag_index]
	if _drag == "tip":
		var v: Vector2 = pos - a["tail"]
		if v.length() < 22.0:
			v = v.normalized() * 22.0 if v.length_squared() > 0.01 else Vector2(0, -22)
		if v.length() > 240.0:
			v = v.normalized() * 240.0
		a["tip"] = a["tail"] + v
	elif _drag == "move":
		var delta: Vector2 = pos + _grab_offset - a["tail"]
		a["tail"] = pos + _grab_offset
		a["tip"] = a["tip"] + delta
	queue_redraw()
	changed.emit()

func _distance_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab: Vector2 = b - a
	var len2: float = ab.length_squared()
	if len2 < 0.001:
		return p.distance_to(a)
	var t: float = clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	return p.distance_to(a + ab * t)

# ------------------------------------------------------------------ drawing

func _centre() -> Vector2:
	return size * 0.5 + Vector2(0, 10)

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), PAPER)
	# Grid paper: faint, so the diagram reads as work rather than decoration.
	# Slightly wider squares than the first version: at 24 px and 12% alpha the
	# grid was a dense texture that competed with the object.
	for x in range(0, int(size.x), 32):
		draw_line(Vector2(x, 0), Vector2(x, size.y), Color(0.55, 0.62, 0.70, 0.10), 1.0)
	for y in range(0, int(size.y), 32):
		draw_line(Vector2(0, y), Vector2(size.x, y), Color(0.55, 0.62, 0.70, 0.10), 1.0)
	var c := _centre()
	_draw_object(c)
	# A dashed isolation ring: the boundary the arrows belong inside.
	draw_arc(c, ATTACH_RADIUS, 0.0, TAU, 48, Color(0.25, 0.35, 0.45, 0.16), 1.5, true)
	for i in _arrows.size():
		_draw_arrow(i)
	if not object_caption.is_empty():
		draw_string(ThemeDB.fallback_font, Vector2(10, size.y - 12),
			object_caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, MUTED)

func _draw_object(c: Vector2) -> void:
	var body := Color("B5763C")
	var s := OBJECT_SCALE
	match object_kind:
		"book":
			# A desk under an isolated book, drawn large enough to own the canvas.
			draw_rect(Rect2(c.x - 66.0 * s, c.y - 12.0 * s, 132.0 * s, 10.0 * s),
				Color("9A7B4F"))
			draw_rect(Rect2(c.x - 44.0 * s, c.y - 36.0 * s, 88.0 * s, 24.0 * s),
				Color("3D6FA8"))
			draw_rect(Rect2(c.x - 40.0 * s, c.y - 33.0 * s, 80.0 * s, 4.0 * s),
				Color("D9E6F2"))
			draw_line(Vector2(c.x - 44.0 * s, c.y - 36.0 * s),
				Vector2(c.x - 44.0 * s, c.y - 12.0 * s), Color("254A73"), 2.0)
			draw_string(ThemeDB.fallback_font,
				Vector2(c.x - 24.0 * s, c.y - 18.0 * s), "SCIENCE",
				HORIZONTAL_ALIGNMENT_LEFT, -1, int(9.0 * s), Color("EAF2FA"))
		"bag":
			var pts := PackedVector2Array([
				Vector2(c.x - 38.0 * s, c.y - 8.0 * s),
				Vector2(c.x - 30.0 * s, c.y - 52.0 * s),
				Vector2(c.x + 30.0 * s, c.y - 52.0 * s),
				Vector2(c.x + 38.0 * s, c.y - 8.0 * s)])
			draw_colored_polygon(pts, Color("7A5FA8"))
			draw_polyline(pts, Color("4E3C73"), 2.0)
			draw_arc(Vector2(c.x, c.y - 52.0 * s), 14.0 * s, PI, TAU, 12,
				Color("4E3C73"), 3.0)
			draw_line(Vector2(c.x - 66.0 * s, c.y - 8.0 * s),
				Vector2(c.x + 66.0 * s, c.y - 8.0 * s), Color("9A7B4F"), 6.0)
		"bangka_student":
			_draw_person(c)
			draw_line(Vector2(c.x - 56.0 * s, c.y + 46.0 * s),
				Vector2(c.x + 56.0 * s, c.y + 46.0 * s), Color("6E7A88"), 3.0)
		"bangka_boat":
			draw_colored_polygon(PackedVector2Array([
				Vector2(c.x - 74.0 * s, c.y - 6.0 * s),
				Vector2(c.x + 74.0 * s, c.y - 6.0 * s),
				Vector2(c.x + 62.0 * s, c.y + 26.0 * s),
				Vector2(c.x - 62.0 * s, c.y + 26.0 * s)]), Color("8A5A32"))
			draw_line(Vector2(c.x - 92.0 * s, c.y + 4.0 * s),
				Vector2(c.x + 92.0 * s, c.y + 4.0 * s), Color("C8A165"), 3.0)
			draw_line(Vector2(c.x - 90.0 * s, c.y + 40.0 * s),
				Vector2(c.x + 90.0 * s, c.y + 40.0 * s),
				Color(0.30, 0.50, 0.62, 0.35), 3.0)
		_:
			draw_rect(Rect2(c.x - 56.0 * s, c.y - 36.0 * s, 112.0 * s, 30.0 * s), body)
			draw_rect(Rect2(c.x - 56.0 * s, c.y - 36.0 * s, 112.0 * s, 30.0 * s),
				body.darkened(0.35), false, 2.0)
			for i in 3:
				var bx: float = c.x - 42.0 * s + float(i) * 28.0 * s
				draw_rect(Rect2(bx, c.y - 56.0 * s, 22.0 * s, 20.0 * s), Color("D8B678"))
				draw_rect(Rect2(bx, c.y - 56.0 * s, 22.0 * s, 20.0 * s),
					Color("A07F42"), false, 1.5)
			for wx in [c.x - 38.0 * s, c.x + 38.0 * s]:
				draw_circle(Vector2(wx, c.y - 3.0 * s), 11.0 * s, Color("20242C"))
				draw_circle(Vector2(wx, c.y - 3.0 * s), 5.0 * s, Color("B9C2CC"))

func _draw_person(c: Vector2) -> void:
	var col := Color("2F4F6F")
	var s := OBJECT_SCALE
	draw_circle(Vector2(c.x, c.y - 36.0 * s), 10.0 * s, col)
	draw_line(Vector2(c.x, c.y - 26.0 * s), Vector2(c.x, c.y + 10.0 * s), col, 6.0 * s)
	draw_line(Vector2(c.x, c.y + 10.0 * s), Vector2(c.x - 9.0 * s, c.y + 42.0 * s),
		col, 5.0 * s)
	draw_line(Vector2(c.x, c.y + 10.0 * s), Vector2(c.x + 9.0 * s, c.y + 42.0 * s),
		col, 5.0 * s)
	draw_line(Vector2(c.x, c.y - 20.0 * s), Vector2(c.x + 16.0 * s, c.y - 8.0 * s),
		col, 5.0 * s)

func _draw_arrow(i: int) -> void:
	var a: Dictionary = _arrows[i]
	var tail: Vector2 = a["tail"]
	var tip: Vector2 = a["tip"]
	var label: String = str(a["label"])
	var colour: Color = _label_colour(label)
	if i == _selected:
		draw_circle(tail, 8.0, Color(1, 1, 1, 0.9))
		draw_arc(tail, 8.0, 0, TAU, 20, GOLD, 3.0)
	var d: Vector2 = tip - tail
	if d.length_squared() < 0.01:
		return
	var dir: Vector2 = d.normalized()
	draw_line(tail, tip, colour, 5.0)
	var side := Vector2(-dir.y, dir.x)
	draw_colored_polygon(PackedVector2Array([
		tip, tip - dir * 14.0 + side * 7.0, tip - dir * 14.0 - side * 7.0]), colour)
	if i == _selected:
		draw_circle(tip, 10.0, Color(1, 1, 1, 0.92))
		draw_arc(tip, 10.0, 0, TAU, 20, GOLD.darkened(0.1), 3.0)
	# Label chip at the tail: the place a physics diagram puts it.
	if not label.is_empty():
		var font := ThemeDB.fallback_font
		var tw: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var r := Rect2(tail + Vector2(10, -20), Vector2(tw + 12, 18))
		draw_rect(r, Color(1, 1, 1, 0.92))
		draw_rect(r, colour, false, 1.5)
		draw_string(font, Vector2(r.position.x + 6, r.position.y + 13), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12, colour)

func _label_colour(label: String) -> Color:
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
			return MUTED
