class_name PhysicsVisual
extends Control

## A declarative 2D physics picture.
##
## =========================================================================
## WHY A DATA-DRIVEN PANEL
## =========================================================================
##
## The Progress Check needs a different picture for each of its 150 questions,
## but 150 hand-written scene scripts would be unmaintainable and would drift
## apart in style. This panel draws ONE consistent visual language from a small
## scene description - an environment, a handful of objects and force arrows -
## so a bus is always the same bus, a ball the same ball, and a new question is
## a data entry rather than another file.
##
## A spec is a Dictionary:
##
##   {
##     "env": "road",                  background (see `_draw_env`)
##     "tag": "INERTIA",               optional chip, top-left
##     "caption": "Bus starting off",   optional bar along the bottom
##     "props": [ {..}, {..} ]          objects, arrows and labels, back to front
##   }
##
## Every prop is drawn from `{t: <type>, x, y, ...}` where x/y are fractions of
## the panel, and sizes are fractions of its short side. A prop may carry
## `"anim": {dx, dy, dur, delay, ease}`; before the demonstration plays it sits
## at its authored place, and `play_demo()` moves it once, which is the quiz's
## established rule: never animate the physics before the learner has answered.
##
## =========================================================================
## SCIENTIFIC ACCURACY
##
## Directions are authored, not derived: a friction arrow points against the
## motion, a gravity arrow points down, an action-reaction pair points away
## from each other on two bodies. Nothing here simulates; it illustrates. That
## is deliberate for a quiz panel - a simulation would be slow, unpredictable
## and would answer the question for the learner.

const PANEL_BG := Color("F7FAFD")
const PANEL_EDGE := Color("C3D8E8")
const SKY_TOP := Color("EAF4FB")
const SKY_BOTTOM := Color("D8EAF7")
const GRASS := Color("7FB77E")
const GRASS_DARK := Color("5E9C64")
const ROAD := Color("2E3648")
const ROAD_LINE := Color(0.96, 0.96, 0.92, 0.72)
const DIRT := Color("C9A57A")
const COURT := Color("5C9E6E")
const ICE := Color("DCEFF7")
const WATER := Color("2E7FA8")
const WATER_DARK := Color("1F6488")
const FLOOR := Color("C9B49A")

## Ground line as a fraction of the panel height. Environments and objects are
## authored against this line, so a ball at y=0.84 sits exactly on the floor.
const GROUND := 0.84

var spec: Dictionary = {}
## Demonstration clock. Public name because the quiz's pause probe reads it.
var _t: float = 0.0
var _playing: bool = false
var _shown: bool = false
var _duration: float = 1.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)

# --------------------------------------------------------------------- public

## Replaces the whole scene description and returns to the idle pose.
func set_spec(s: Dictionary) -> void:
	spec = s
	_t = 0.0
	_playing = false
	_shown = false
	_duration = _measure_duration()
	queue_redraw()

## Back to the authored idle pose. Called when a new question loads.
func reset_demo() -> void:
	_t = 0.0
	_playing = false
	_shown = false
	queue_redraw()

## Runs the scene's motion ONCE and holds the final pose.
##
## `correct` is accepted because the quiz engine and the older per-law panels
## call this signature. The scene itself is the same either way: a wrong answer
## still deserves to see the physics, and showing a different scene would make
## the panel a hint.
func play_demo(_correct: bool = true) -> void:
	if _duration <= 0.01:
		return
	_t = 0.0
	_playing = true
	_shown = false
	queue_redraw()

func is_animating() -> bool:
	return _playing

func _measure_duration() -> float:
	var d: float = 0.0
	for p in _props():
		var a: Variant = (p as Dictionary).get("anim", {})
		if a is Dictionary:
			d = maxf(d, float((a as Dictionary).get("delay", 0.0))
				+ float((a as Dictionary).get("dur", 0.0)))
	return d

func _process(delta: float) -> void:
	if not _playing:
		return
	_t += delta
	if _t >= _duration:
		_t = _duration
		_playing = false
		_shown = true
	queue_redraw()

# --------------------------------------------------------------------- helpers

func _props() -> Array:
	var p: Variant = spec.get("props", [])
	return p as Array if p is Array else []

func _u() -> float:
	return minf(size.x, size.y)

## Normalised point -> pixels.
func _pt(x: float, y: float) -> Vector2:
	return Vector2(x * size.x, y * size.y)

func _col(name: String, fallback: Color = Color("2E86E0")) -> Color:
	match name:
		"blue": return ThemeFactory.COLORS["blue_500"]
		"blue_dark": return ThemeFactory.COLORS["blue_700"]
		"red", "coral": return ThemeFactory.COLORS["coral_500"]
		"red_dark": return ThemeFactory.COLORS["coral_600"]
		"green": return ThemeFactory.COLORS["green_500"]
		"green_dark": return ThemeFactory.COLORS["green_700"]
		"orange": return ThemeFactory.COLORS["orange_500"]
		"orange_dark": return ThemeFactory.COLORS["orange_700"]
		"purple": return Color("7B5CE0")
		"navy": return ThemeFactory.COLORS["navy_700"]
		"navy_deep": return ThemeFactory.COLORS["navy_900"]
		"white": return Color.WHITE
		"paper": return Color("FCFDFF")
		"gray": return Color("8FA3B8")
		"dark": return Color("2E3648")
		"ink": return Color("16294A")
		"wood": return Color("B07A45")
		"wood_dark": return Color("8A5A2E")
		"yellow": return Color("F2C14E")
		"teal": return Color("3C8F88")
		"pink": return Color("E58BA0")
		"skin": return Color("E8B78F")
		"steel": return Color("9AA9BA")
		"mud": return Color("7A5A3A")
	return fallback

## Eased progress of a prop's own motion, 0 before the demo, 1 after it.
func _u_of(p: Dictionary) -> float:
	if not _playing and not _shown:
		return 0.0
	var a: Variant = p.get("anim", {})
	if not (a is Dictionary):
		return 1.0
	var ad: Dictionary = a as Dictionary
	var delay: float = float(ad.get("delay", 0.0))
	var dur: float = maxf(0.001, float(ad.get("dur", 0.6)))
	var u: float = clampf((_t - delay) / dur, 0.0, 1.0)
	match str(ad.get("ease", "out")):
		"in":
			u = u * u
		"linear":
			pass
		_:
			u = 1.0 - pow(1.0 - u, 2.0)
	return u

## The prop's anchor after its own motion is applied.
func _prop_pos(p: Dictionary) -> Vector2:
	var a: Variant = p.get("anim", {})
	if a is Dictionary and str((a as Dictionary).get("kind", "")) == "orbit":
		var ad: Dictionary = a as Dictionary
		var u: float = _u_of(p)
		# A full circle over the demonstration's duration, starting at the top.
		var ang: float = -PI * 0.5 + u * TAU * float(ad.get("turns", 1.0))
		var c: Vector2 = _pt(float(ad.get("cx", p.get("x", 0.5))),
			float(ad.get("cy", p.get("y", 0.5))))
		return c + Vector2(cos(ang) * float(ad.get("rx", 0.2)) * size.x,
			sin(ang) * float(ad.get("ry", 0.2)) * size.y)
	var pos: Vector2 = _pt(float(p.get("x", 0.5)), float(p.get("y", GROUND)))
	if a is Dictionary:
		var ad2: Dictionary = a as Dictionary
		var u2: float = _u_of(p)
		if str(ad2.get("kind", "move")) == "grow":
			return pos
		pos += Vector2(float(ad2.get("dx", 0.0)) * size.x * u2,
			float(ad2.get("dy", 0.0)) * size.y * u2)
	return pos

# ------------------------------------------------------------------- rendering

func _draw() -> void:
	if size.x < 30.0 or size.y < 30.0:
		return
	draw_rect(Rect2(Vector2.ZERO, size), PANEL_BG)
	_draw_env(str(spec.get("env", "grass")))
	for p in _props():
		if p is Dictionary:
			_draw_prop(p as Dictionary)
	_draw_tag()
	_draw_caption()
	draw_rect(Rect2(Vector2.ZERO, size), PANEL_EDGE, false, 2.0)

func _draw_env(kind: String) -> void:
	var w: float = size.x
	var h: float = size.y
	var ground: float = h * GROUND
	# Sky wash: two bands rather than a gradient, matching the app's flat fills.
	draw_rect(Rect2(0, 0, w, ground), SKY_TOP)
	draw_rect(Rect2(0, ground * 0.55, w, ground * 0.45), SKY_BOTTOM)
	match kind:
		"road":
			draw_rect(Rect2(0, ground, w, h - ground), GRASS)
			draw_rect(Rect2(0, ground, w, h - ground), Color(GRASS, 0.9))
			var lane_top: float = ground + h * 0.012
			draw_rect(Rect2(0, lane_top, w, h - lane_top), ROAD)
			draw_rect(Rect2(0, lane_top, w, maxf(1.0, h * 0.006)),
				Color("5A6A88"))
			var dash: float = w * 0.07
			var x: float = w * 0.02
			while x < w:
				draw_rect(Rect2(x, lane_top + (h - lane_top) * 0.48, dash,
					maxf(1.0, h * 0.005)), ROAD_LINE)
				x += dash * 1.9
		"grass", "field":
			draw_rect(Rect2(0, ground, w, h - ground), GRASS)
			draw_rect(Rect2(0, ground, w, maxf(1.0, h * 0.006)), GRASS_DARK)
		"court":
			draw_rect(Rect2(0, ground, w, h - ground), COURT)
			draw_rect(Rect2(0, ground, w, maxf(2.0, h * 0.008)),
				Color(1, 1, 1, 0.85))
			draw_arc(Vector2(w * 0.5, ground + h * 0.06), w * 0.12, 0.0, PI,
				24, Color(1, 1, 1, 0.5), maxf(1.5, h * 0.005), true)
		"ice":
			draw_rect(Rect2(0, ground, w, h - ground), Color("EAF7FC"))
			draw_rect(Rect2(0, ground, w, maxf(1.0, h * 0.005)), Color("B7DCEA"))
			draw_rect(Rect2(w * 0.12, ground + (h - ground) * 0.30, w * 0.76,
				maxf(1.0, h * 0.004)), Color("A9CFE0"))
		"market":
			draw_rect(Rect2(0, ground, w, h - ground), DIRT)
			draw_rect(Rect2(0, ground, w, maxf(1.0, h * 0.006)),
				Color("A9855C"))
		"classroom", "indoor":
			draw_rect(Rect2(0, 0, w, h), Color("FBF3E6"))
			draw_rect(Rect2(0, h * 0.62, w, h * 0.06), Color("E7D8C2"))
			draw_rect(Rect2(0, h * 0.68, w, h - h * 0.68), FLOOR)
		"lab":
			draw_rect(Rect2(0, 0, w, h), Color("F4F8FC"))
			for gx in range(1, 8):
				draw_line(Vector2(w * gx / 8.0, 0), Vector2(w * gx / 8.0, ground),
					ThemeFactory.COLORS["grid_line"], 1.0)
			for gy in range(1, 5):
				draw_line(Vector2(0, ground * gy / 5.0),
					Vector2(w, ground * gy / 5.0),
					ThemeFactory.COLORS["grid_line"], 1.0)
			draw_rect(Rect2(0, ground, w, h - ground), Color("DCE7F3"))
			draw_rect(Rect2(0, ground, w, maxf(1.0, h * 0.006)),
				Color("9FB8CF"))
		"space":
			draw_rect(Rect2(0, 0, w, h), ThemeFactory.COLORS["navy_900"])
			# A fixed star field: deterministic, so the same question always looks
			# the same and a redraw cannot make it twinkle.
			var seed_pts := [
				Vector2(0.08, 0.12), Vector2(0.22, 0.30), Vector2(0.35, 0.08),
				Vector2(0.48, 0.22), Vector2(0.60, 0.10), Vector2(0.72, 0.31),
				Vector2(0.86, 0.16), Vector2(0.93, 0.40), Vector2(0.14, 0.52),
				Vector2(0.30, 0.62), Vector2(0.52, 0.46), Vector2(0.68, 0.58),
				Vector2(0.81, 0.70), Vector2(0.40, 0.34), Vector2(0.58, 0.74),
			]
			for sp in seed_pts:
				draw_circle(_pt(sp.x, sp.y), maxf(1.0, h * 0.004),
					Color(1, 1, 1, 0.55))
		"sky":
			draw_rect(Rect2(0, ground, w, h - ground), Color("CFE3F2"))
			_cloud(Vector2(w * 0.18, h * 0.18), h * 0.06)
			_cloud(Vector2(w * 0.72, h * 0.10), h * 0.05)
		"water":
			draw_rect(Rect2(0, ground, w, h - ground), WATER)
			draw_rect(Rect2(0, ground, w, maxf(2.0, h * 0.010)),
				Color("9AD6EA"))
			var wy: float = ground + (h - ground) * 0.30
			var wx: float = 0.0
			while wx < w:
				draw_arc(Vector2(wx, wy), w * 0.045, 0.0, PI, 10,
					Color(1, 1, 1, 0.28), maxf(1.0, h * 0.005), true)
				wx += w * 0.10
		"slope":
			draw_rect(Rect2(0, ground, w, h - ground), GRASS)
			var hill := PackedVector2Array([
				Vector2(0, h), Vector2(0, h * 0.55), Vector2(w, h * 0.20),
				Vector2(w, h)])
			draw_colored_polygon(hill, Color("9CC9A2"))
			draw_line(Vector2(0, h * 0.55), Vector2(w, h * 0.20),
				Color("6E9B74"), maxf(2.0, h * 0.008), true)
		_:
			draw_rect(Rect2(0, ground, w, h - ground), Color("DCE7F3"))

## Closed outline for a filled polygon (draw_colored_polygon has no outline).
func _outline(pts: PackedVector2Array, c: Color, width: float) -> void:
	if pts.size() < 2:
		return
	var closed := pts.duplicate()
	closed.append(pts[0])
	draw_polyline(closed, c, maxf(1.0, width), true)

func _cloud(at: Vector2, r: float) -> void:
	var c := Color(1, 1, 1, 0.85)
	draw_circle(at, r, c)
	draw_circle(at + Vector2(r * 0.9, r * 0.10), r * 0.8, c)
	draw_circle(at + Vector2(-r * 0.9, r * 0.14), r * 0.7, c)

func _draw_tag() -> void:
	var tag: String = str(spec.get("tag", ""))
	if tag.is_empty():
		return
	var fs: int = maxi(9, int(_u() * 0.032))
	var font := ThemeFactory.font(&"extrabold")
	var tw: float = font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var pad_x: float = fs * 0.55
	var pad_y: float = fs * 0.30
	var box := Rect2(_u() * 0.035, _u() * 0.035, tw + pad_x * 2.0,
		fs + pad_y * 2.0)
	draw_rect(box, ThemeFactory.COLORS["navy_900"])
	draw_rect(box, ThemeFactory.COLORS["blue_400"], false, 1.0)
	draw_string(font, Vector2(box.position.x + pad_x,
		box.position.y + pad_y + fs * 0.84), tag,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)

func _draw_caption() -> void:
	var cap: String = str(spec.get("caption", ""))
	if cap.is_empty():
		return
	if not spec.has("caption_h"):
		pass
	var fs: int = maxi(10, int(_u() * 0.037))
	var font := ThemeFactory.font(&"bold")
	var pad: float = _u() * 0.030
	var total_w: float = size.x - pad * 2.0
	# Wrap to at most two lines; the caption is a label, not a paragraph.
	var words: PackedStringArray = cap.split(" ")
	var lines: Array[String] = []
	var cur: String = ""
	for word in words:
		var test: String = word if cur.is_empty() else cur + " " + word
		if font.get_string_size(test, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > total_w \
				and not cur.is_empty():
			lines.append(cur)
			cur = word
		else:
			cur = test
	if not cur.is_empty():
		lines.append(cur)
	if lines.size() > 2:
		lines.resize(2)
	var line_h: float = fs * 1.22
	var bar_h: float = line_h * float(lines.size()) + pad * 1.35
	var bar_y: float = size.y - bar_h
	draw_rect(Rect2(0, bar_y, size.x, bar_h), ThemeFactory.COLORS["navy_900"])
	for i in lines.size():
		var w: float = font.get_string_size(lines[i], HORIZONTAL_ALIGNMENT_LEFT,
			-1, fs).x
		draw_string(font, Vector2((size.x - w) * 0.5,
			bar_y + pad * 0.67 + line_h * (float(i) + 0.80)), lines[i],
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.93, 0.96, 1.0))

# ----------------------------------------------------------------------- props

func _draw_prop(p: Dictionary) -> void:
	var t: String = str(p.get("t", "ball"))
	var pos: Vector2 = _prop_pos(p)
	var u: float = _u()
	var anim: Variant = p.get("anim", {})
	var reveal: float = 1.0
	if anim is Dictionary and str((anim as Dictionary).get("kind", "")) == "grow":
		reveal = _u_of(p)
	match t:
		"ball":
			_ball(pos, float(p.get("r", 0.06)) * u, _col(str(p.get("c", "orange"))))
		"coin":
			_coin(pos, float(p.get("r", 0.035)) * u)
		"puck":
			_ball(pos + Vector2(0, -u * 0.006), float(p.get("r", 0.035)) * u,
				_col("dark"))
			draw_circle(pos + Vector2(0, -u * 0.006), float(p.get("r", 0.035)) * u,
				Color(0.1, 0.1, 0.12), false, 2.0)
		"box", "block":
			_box(pos, float(p.get("w", 0.16)) * u, float(p.get("h", 0.13)) * u,
				_col(str(p.get("c", "wood"))), str(p.get("label", "")))
		"crate":
			_crate(pos, float(p.get("w", 0.18)) * u, float(p.get("h", 0.15)) * u,
				str(p.get("label", "")))
		"table":
			_table(pos, float(p.get("w", 0.34)) * u, float(p.get("h", 0.16)) * u)
		"cart":
			_cart(pos, float(p.get("w", 0.22)) * u, float(p.get("h", 0.10)) * u,
				_col(str(p.get("c", "blue"))), str(p.get("label", "")))
		"car":
			_car(pos, float(p.get("w", 0.30)) * u, _col(str(p.get("c", "red"))))
		"van":
			_van(pos, float(p.get("w", 0.32)) * u, _col(str(p.get("c", "paper"))))
		"bus":
			_bus(pos, float(p.get("w", 0.40)) * u,
				_col(str(p.get("c", "yellow"))))
		"truck":
			_truck(pos, float(p.get("w", 0.38)) * u,
				_col(str(p.get("c", "blue"))), str(p.get("label", "")))
		"tricycle":
			_tricycle(pos, float(p.get("w", 0.26)) * u)
		"motorcycle":
			_motorcycle(pos, float(p.get("w", 0.24)) * u,
				_col(str(p.get("c", "dark"))))
		"bicycle":
			_bicycle(pos, float(p.get("w", 0.26)) * u)
		"tractor":
			_tractor(pos, float(p.get("w", 0.24)) * u)
		"trailer":
			_trailer(pos, float(p.get("w", 0.24)) * u)
		"horse", "dog":
			_quadruped(pos, float(p.get("h", 0.20)) * u,
				_col(str(p.get("c", "wood_dark"))), t == "dog")
		"person":
			_person(pos, float(p.get("h", 0.34)) * u,
				str(p.get("pose", "stand")), int(p.get("facing", 1)),
				_col(str(p.get("c", "blue"))), str(p.get("label", "")))
		"swimmer":
			_swimmer(pos, float(p.get("h", 0.16)) * u,
				_col(str(p.get("c", "blue"))), int(p.get("facing", 1)))
		"skater":
			_person(pos, float(p.get("h", 0.34)) * u, "stand",
				int(p.get("facing", 1)), _col(str(p.get("c", "blue"))),
				str(p.get("label", "")))
			_skates(pos, u)
		"rocket":
			_rocket(pos, float(p.get("h", 0.34)) * u, _shown or _playing)
		"balloon":
			_balloon(pos, float(p.get("h", 0.26)) * u,
				_col(str(p.get("c", "red"))))
		"boat":
			_boat(pos, float(p.get("w", 0.34)) * u, _col(str(p.get("c", "white"))))
		"tree":
			_tree(pos, float(p.get("h", 0.44)) * u)
		"glass":
			_glass(pos, float(p.get("h", 0.13)) * u)
		"card":
			_card(pos, float(p.get("w", 0.16)) * u)
		"satellite":
			_satellite(pos, float(p.get("s", 0.10)) * u)
		"earth":
			_earth(pos, float(p.get("r", 0.12)) * u)
		"magnet":
			_magnet(pos, float(p.get("w", 0.14)) * u)
		"wall":
			_wall(pos, float(p.get("w", 0.28)) * u,
				float(p.get("h", 0.30)) * u)
		"elevator":
			_elevator(pos, float(p.get("w", 0.26)) * u,
				float(p.get("h", 0.30)) * u)
		"fan":
			_fan(pos, float(p.get("s", 0.16)) * u)
		"lamp":
			_lamp(pos, float(p.get("h", 0.26)) * u)
		"spring_scale":
			_spring_scale(pos, float(p.get("h", 0.18)) * u,
				str(p.get("label", "")))
		"shoe":
			_shoe(pos, float(p.get("w", 0.12)) * u, int(p.get("facing", 1)))
		"incline":
			_incline(pos, float(p.get("w", 0.50)) * u,
				float(p.get("h", 0.30)) * u)
		"trolley":
			_trolley(pos, float(p.get("w", 0.10)) * u)
		"plane":
			_plane(pos, float(p.get("w", 0.30)) * u)
		"balance":
			_balance(pos, float(p.get("w", 0.22)) * u)
		"graph":
			_graph(pos, float(p.get("w", 0.46)) * u,
				float(p.get("h", 0.34)) * u, p)
		"formula":
			_formula(pos, p)
		"data":
			_data(pos, float(p.get("w", 0.46)) * u,
				float(p.get("h", 0.34)) * u, p)
		"label":
			_text_center(pos, str(p.get("text", "")),
				int_max(float(p.get("size", 0.045)) * u),
				_col(str(p.get("c", "ink"))), bool(p.get("bold", true)))
		"arrow":
			_arrow(pos,
				_pt(float(p.get("x2", p.get("x", 0.5))),
					float(p.get("y2", p.get("y", 0.5)))),
				_col(str(p.get("c", "blue"))), str(p.get("label", "")),
				reveal, float(p.get("width", 0.008)) * u)
		"rope":
			_rope(pos, _pt(float(p.get("x2", 0.5)), float(p.get("y2", GROUND))),
				_col(str(p.get("c", "wood_dark"))),
				maxf(1.5, u * float(p.get("width", 0.006))))
		"cable":
			draw_line(pos, _pt(float(p.get("x2", 0.5)),
				float(p.get("y2", 0.25))), _col("navy"), maxf(1.5, u * 0.005), true)
		"arc":
			var c := _pt(float(p.get("cx", 0.5)), float(p.get("cy", 0.5)))
			draw_arc(c, float(p.get("r", 0.24)) * u, float(p.get("a1", 0.0)),
				float(p.get("a2", TAU)), 40, _col(str(p.get("c", "gray"))),
				maxf(2.0, u * 0.008), true)
		"mountain":
			_mountain(pos, float(p.get("w", 0.5)) * u,
				float(p.get("h", 0.3)) * u)
		_:
			_box(pos, u * 0.14, u * 0.12, Color("B9C7D2"), "")

func int_max(v: float) -> int:
	return maxi(8, int(v))

# ---- simple objects --------------------------------------------------------

func _ball(p: Vector2, r: float, c: Color) -> void:
	draw_circle(p + Vector2(0, r * 0.92), r * 0.82, Color(0, 0, 0, 0.12))
	draw_circle(p + Vector2(0, -r * 0.62), r, c)
	draw_circle(p + Vector2(-r * 0.30, -r * 0.90), r * 0.28,
		Color(1, 1, 1, 0.42))

func _coin(p: Vector2, r: float) -> void:
	draw_circle(p + Vector2(0, -r * 0.4), r * 0.9, Color(0, 0, 0, 0.12))
	draw_circle(p + Vector2(0, -r), r, Color("F2C14E"))
	draw_circle(p + Vector2(0, -r), r, Color("C9971F"), false, maxf(1.0, r * 0.10))
	draw_circle(p + Vector2(-r * 0.25, -r * 1.2), r * 0.26, Color(1, 1, 1, 0.5))

func _box(p: Vector2, w: float, h: float, c: Color, label: String) -> void:
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), c)
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), c.darkened(0.28), false,
		maxf(1.0, h * 0.045))
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h * 0.20), c.lightened(0.18))
	if not label.is_empty():
		var fs: int = maxi(8, int(h * 0.30))
		_text_center(Vector2(p.x, p.y - h * 0.40), label, fs,
			Color("16294A"), true)

func _crate(p: Vector2, w: float, h: float, label: String) -> void:
	var c := Color("B07A45")
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), c)
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), Color("8A5A2E"), false,
		maxf(1.0, h * 0.035))
	var step: float = h * 0.26
	var y: float = p.y - h + step
	while y < p.y - 1.0:
		draw_line(Vector2(p.x - w * 0.5, y), Vector2(p.x + w * 0.5, y),
			Color("8A5A2E"), maxf(1.0, h * 0.02))
		y += step
	draw_line(Vector2(p.x - w * 0.5, p.y - h), Vector2(p.x + w * 0.5, p.y),
		Color(0.55, 0.35, 0.18, 0.5), maxf(1.0, h * 0.02))
	if not label.is_empty():
		_text_center(Vector2(p.x, p.y - h * 0.45), label, maxi(8, int(h * 0.18)),
			Color("2B1607"), true)

func _wheel(c: Vector2, r: float, rim: Color = Color("2E3648")) -> void:
	draw_circle(c, r, Color("1E2126"))
	draw_circle(c, r * 0.62, rim.lightened(0.35))
	draw_circle(c, r * 0.22, Color("CBD5E1"))

func _table(p: Vector2, w: float, h: float) -> void:
	var top: float = maxf(3.0, h * 0.14)
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, top), Color("B07A45"))
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, top), Color("8A5A2E"), false, 1.0)
	for side in [-1.0, 1.0]:
		var lx: float = p.x + side * (w * 0.5 - w * 0.06)
		draw_rect(Rect2(lx - w * 0.025, p.y - h + top, w * 0.05,
			h - top), Color("8A5A2E"))

func _cart(p: Vector2, w: float, h: float, c: Color, label: String) -> void:
	var wr: float = h * 0.42
	draw_rect(Rect2(p.x - w * 0.44, p.y - h - wr * 0.5, w * 0.88, h),
		c)
	draw_rect(Rect2(p.x - w * 0.44, p.y - h - wr * 0.5, w * 0.88, h),
		c.darkened(0.25), false, maxf(1.0, h * 0.05))
	draw_rect(Rect2(p.x - w * 0.44, p.y - h - wr * 0.5, w * 0.88, h * 0.22),
		c.lightened(0.2))
	draw_line(Vector2(p.x + w * 0.44, p.y - h + h * 0.2),
		Vector2(p.x + w * 0.54, p.y - h - h * 0.5), Color("2E3648"),
		maxf(1.5, h * 0.08))
	_wheel(Vector2(p.x - w * 0.28, p.y - wr * 0.6), wr)
	_wheel(Vector2(p.x + w * 0.28, p.y - wr * 0.6), wr)
	if not label.is_empty():
		_text_center(Vector2(p.x, p.y - h * 0.45), label, maxi(8, int(h * 0.30)),
			Color.WHITE, true)

func _car(p: Vector2, w: float, c: Color) -> void:
	var body_h: float = w * 0.20
	var roof_h: float = w * 0.15
	var y: float = p.y - body_h * 0.45
	var body := PackedVector2Array([
		Vector2(p.x - w * 0.5, y),
		Vector2(p.x - w * 0.42, y - body_h),
		Vector2(p.x - w * 0.20, y - body_h),
		Vector2(p.x - w * 0.12, y - body_h - roof_h),
		Vector2(p.x + w * 0.16, y - body_h - roof_h),
		Vector2(p.x + w * 0.26, y - body_h),
		Vector2(p.x + w * 0.5, y - body_h),
		Vector2(p.x + w * 0.46, y),
	])
	draw_colored_polygon(body, c)
	draw_rect(Rect2(p.x - w * 0.10, y - body_h - roof_h * 0.85,
		w * 0.24, roof_h * 0.72), Color("CDE7F7"))
	draw_rect(Rect2(p.x - w * 0.32, y - body_h * 0.85, w * 0.08,
		body_h * 0.32), Color(1, 1, 1, 0.55))
	draw_circle(Vector2(p.x + w * 0.40, y - body_h * 0.55), w * 0.028,
		Color("FFE9A8"))
	_wheel(Vector2(p.x - w * 0.28, y + w * 0.02), w * 0.075)
	_wheel(Vector2(p.x + w * 0.28, y + w * 0.02), w * 0.075)

func _van(p: Vector2, w: float, c: Color) -> void:
	var body_h: float = w * 0.34
	var y: float = p.y
	draw_rect(Rect2(p.x - w * 0.5, y - body_h - w * 0.05, w, body_h), c)
	draw_rect(Rect2(p.x - w * 0.5, y - body_h - w * 0.05, w, body_h), c.darkened(0.3),
		false, maxf(1.0, w * 0.01))
	draw_rect(Rect2(p.x + w * 0.22, y - body_h + w * 0.02, w * 0.22,
		body_h * 0.45), Color("CDE7F7"))
	draw_rect(Rect2(p.x - w * 0.46, y - body_h + w * 0.02, w * 0.20,
		body_h * 0.30), Color(1, 1, 1, 0.35))
	_wheel(Vector2(p.x - w * 0.30, y), w * 0.075)
	_wheel(Vector2(p.x + w * 0.30, y), w * 0.075)

func _bus(p: Vector2, w: float, c: Color) -> void:
	var body_h: float = w * 0.42
	var y: float = p.y - w * 0.06
	draw_rect(Rect2(p.x - w * 0.5, y - body_h, w, body_h), c)
	draw_rect(Rect2(p.x - w * 0.5, y - body_h, w, body_h), c.darkened(0.3),
		false, maxf(1.0, w * 0.012))
	draw_rect(Rect2(p.x - w * 0.5, y - body_h, w, body_h * 0.16),
		c.lightened(0.15))
	var wy: float = y - body_h * 0.62
	var ws: float = w * 0.13
	for i in 4:
		var wx: float = p.x - w * 0.40 + ws * 1.16 * float(i)
		draw_rect(Rect2(wx, wy, ws, body_h * 0.34), Color("CDE7F7"))
		draw_rect(Rect2(wx, wy, ws, body_h * 0.34), Color("5A6A88"), false, 1.0)
	draw_rect(Rect2(p.x - w * 0.47, y - body_h * 0.18, w * 0.94,
		body_h * 0.06), Color("16294A"))
	draw_circle(Vector2(p.x + w * 0.45, y - body_h * 0.35), w * 0.026,
		Color("FFE9A8"))
	_wheel(Vector2(p.x - w * 0.30, y), w * 0.085)
	_wheel(Vector2(p.x + w * 0.30, y), w * 0.085)

func _truck(p: Vector2, w: float, c: Color, label: String) -> void:
	var bh: float = w * 0.34
	var y: float = p.y
	draw_rect(Rect2(p.x - w * 0.50, y - bh - w * 0.08, w * 0.62, bh * 1.02),
		Color("E8EEF5"))
	draw_rect(Rect2(p.x - w * 0.50, y - bh - w * 0.08, w * 0.62, bh * 1.02),
		Color("9FB8CF"), false, 1.0)
	draw_rect(Rect2(p.x + w * 0.12, y - bh * 1.22, w * 0.30, bh * 1.10), c)
	draw_rect(Rect2(p.x + w * 0.16, y - bh * 1.10, w * 0.18, bh * 0.38),
		Color("CDE7F7"))
	_wheel(Vector2(p.x - w * 0.32, y), w * 0.08)
	_wheel(Vector2(p.x + w * 0.04, y), w * 0.08)
	_wheel(Vector2(p.x + w * 0.30, y), w * 0.08)
	if not label.is_empty():
		_text_center(Vector2(p.x - w * 0.19, y - bh * 0.55), label,
			maxi(8, int(bh * 0.22)), Color("2E3648"), true)

func _tricycle(p: Vector2, w: float) -> void:
	var c := Color("156BC8")
	var y: float = p.y
	draw_rect(Rect2(p.x - w * 0.30, y - w * 0.26, w * 0.46, w * 0.16), c)
	draw_rect(Rect2(p.x + w * 0.16, y - w * 0.34, w * 0.30, w * 0.26),
		Color("FCFDFF"))
	draw_rect(Rect2(p.x + w * 0.18, y - w * 0.30, w * 0.26, w * 0.12),
		Color("CDE7F7"))
	draw_rect(Rect2(p.x - w * 0.20, y - w * 0.30, w * 0.18, w * 0.06),
		Color("16294A"))
	draw_line(Vector2(p.x + w * 0.18, y - w * 0.34), Vector2(p.x + w * 0.10,
		y - w * 0.52), Color("16294A"), maxf(1.5, w * 0.02))
	_wheel(Vector2(p.x - w * 0.24, y), w * 0.075)
	_wheel(Vector2(p.x + w * 0.36, y), w * 0.075)
	_wheel(Vector2(p.x + w * 0.14, y - w * 0.05), w * 0.055)

func _motorcycle(p: Vector2, w: float, c: Color) -> void:
	var y: float = p.y
	draw_line(Vector2(p.x - w * 0.34, y - w * 0.14), Vector2(p.x + w * 0.14,
		y - w * 0.22), c, maxf(2.0, w * 0.05))
	draw_line(Vector2(p.x - w * 0.30, y - w * 0.14), Vector2(p.x + w * 0.06,
		y - w * 0.04), c, maxf(1.5, w * 0.035))
	draw_rect(Rect2(p.x - w * 0.06, y - w * 0.30, w * 0.22, w * 0.07),
		c.lightened(0.2))
	draw_line(Vector2(p.x + w * 0.22, y - w * 0.30), Vector2(p.x + w * 0.26,
		y - w * 0.12), Color("2E3648"), maxf(1.5, w * 0.02))
	draw_line(Vector2(p.x + w * 0.12, y - w * 0.34), Vector2(p.x + w * 0.22,
		y - w * 0.34), Color("2E3648"), maxf(1.5, w * 0.02))
	_wheel(Vector2(p.x - w * 0.34, y), w * 0.085)
	_wheel(Vector2(p.x + w * 0.30, y), w * 0.085)

func _bicycle(p: Vector2, w: float) -> void:
	var y: float = p.y
	var r: float = w * 0.16
	var rear := Vector2(p.x - w * 0.28, y - r)
	var front := Vector2(p.x + w * 0.28, y - r)
	_wheel(rear, r)
	_wheel(front, r)
	draw_line(rear, Vector2(p.x - w * 0.02, y - w * 0.34), Color("C94A4A"),
		maxf(2.0, w * 0.022))
	draw_line(Vector2(p.x - w * 0.02, y - w * 0.34), front,
		Color("C94A4A"), maxf(2.0, w * 0.022))
	draw_line(rear, Vector2(p.x - w * 0.02, y - w * 0.34), Color("C94A4A"),
		maxf(2.0, w * 0.022))
	draw_line(Vector2(p.x - w * 0.02, y - w * 0.34), Vector2(p.x - w * 0.10,
		y - w * 0.44), Color("2E3648"), maxf(2.0, w * 0.02))
	draw_line(Vector2(p.x - w * 0.14, y - w * 0.46), Vector2(p.x + w * 0.12,
		y - w * 0.46), Color("2E3648"), maxf(2.0, w * 0.02))

func _tractor(p: Vector2, w: float) -> void:
	var y: float = p.y
	draw_rect(Rect2(p.x - w * 0.10, y - w * 0.40, w * 0.44, w * 0.26),
		Color("2F6E69"))
	draw_rect(Rect2(p.x - w * 0.02, y - w * 0.56, w * 0.24, w * 0.20),
		Color("3C8F88"))
	draw_rect(Rect2(p.x + w * 0.03, y - w * 0.53, w * 0.15, w * 0.11),
		Color("CDE7F7"))
	_wheel(Vector2(p.x - w * 0.34, y - w * 0.10), w * 0.16)
	_wheel(Vector2(p.x + w * 0.30, y - w * 0.07), w * 0.10)

func _trailer(p: Vector2, w: float) -> void:
	var y: float = p.y
	draw_rect(Rect2(p.x - w * 0.5, y - w * 0.32, w, w * 0.26),
		Color("B07A45"))
	draw_rect(Rect2(p.x - w * 0.5, y - w * 0.32, w, w * 0.26),
		Color("8A5A2E"), false, 1.0)
	_wheel(Vector2(p.x - w * 0.24, y), w * 0.085)
	_wheel(Vector2(p.x + w * 0.24, y), w * 0.085)

func _quadruped(p: Vector2, h: float, c: Color, dog: bool) -> void:
	var body_w: float = h * (1.5 if not dog else 1.9)
	var body_h: float = h * 0.46
	var cy: float = p.y - h * 0.62
	draw_rect(Rect2(p.x - body_w * 0.5, cy - body_h * 0.5, body_w, body_h), c)
	# Head, neck and ears.
	var hx: float = p.x + body_w * 0.40
	draw_line(Vector2(hx - body_w * 0.06, cy - body_h * 0.2),
		Vector2(hx, cy - body_h * 0.95), c, maxf(4.0, h * 0.14))
	draw_circle(Vector2(hx + body_w * 0.06, cy - body_h * 0.95),
		h * 0.15, c)
	if dog:
		draw_colored_polygon(PackedVector2Array([
			Vector2(hx + body_w * 0.01, cy - body_h * 1.18),
			Vector2(hx + body_w * 0.10, cy - body_h * 0.98),
			Vector2(hx - body_w * 0.05, cy - body_h * 0.96)]), c.darkened(0.2))
	# Four legs.
	for i in 4:
		var lx: float = p.x - body_w * 0.38 + body_w * 0.25 * float(i)
		draw_line(Vector2(lx, cy + body_h * 0.35), Vector2(lx, p.y),
			c.darkened(0.12), maxf(3.0, h * 0.10))
	# Tail.
	draw_line(Vector2(p.x - body_w * 0.5, cy - body_h * 0.2),
		Vector2(p.x - body_w * 0.64, cy - body_h * 0.9),
		c.darkened(0.1), maxf(2.0, h * 0.07))

func _person(p: Vector2, h: float, pose: String, facing: int, c: Color,
		label: String) -> void:
	var f: float = 1.0 if facing >= 0 else -1.0
	var head_r: float = h * 0.10
	var hip := Vector2(p.x, p.y - h * 0.46)
	var shoulder := Vector2(p.x, p.y - h * 0.76)
	var head_c := Vector2(p.x, p.y - h * 0.88)
	# Torso.
	draw_line(hip, shoulder, c, maxf(4.0, h * 0.15))
	draw_circle(head_c, head_r, Color("E8B78F"))
	draw_arc(head_c, head_r, PI, TAU, 12, Color("6B4A32"),
		maxf(2.0, h * 0.045), true)
	# Arms and legs depend on the pose, because the pose is the physics.
	var arm_y: float = shoulder.y + h * 0.03
	match pose:
		"push", "pull":
			var reach: float = h * 0.30 if pose == "push" else h * 0.16
			draw_line(Vector2(shoulder.x, arm_y),
				Vector2(shoulder.x + f * reach, arm_y + h * 0.04), c,
				maxf(3.0, h * 0.075))
			draw_line(Vector2(shoulder.x, arm_y + h * 0.02),
				Vector2(shoulder.x + f * reach * 0.94, arm_y + h * 0.16), c,
				maxf(3.0, h * 0.075))
		"jump":
			draw_line(shoulder, shoulder + Vector2(-h * 0.13, -h * 0.18), c,
				maxf(3.0, h * 0.07))
			draw_line(shoulder, shoulder + Vector2(h * 0.13, -h * 0.18), c,
				maxf(3.0, h * 0.07))
		"hang":
			draw_line(shoulder, shoulder + Vector2(-h * 0.08, -h * 0.26), c,
				maxf(3.0, h * 0.07))
			draw_line(shoulder, shoulder + Vector2(h * 0.08, -h * 0.26), c,
				maxf(3.0, h * 0.07))
		"kick":
			draw_line(shoulder, shoulder + Vector2(-h * 0.14, h * 0.16), c,
				maxf(3.0, h * 0.07))
			draw_line(shoulder, shoulder + Vector2(h * 0.12, h * 0.10), c,
				maxf(3.0, h * 0.07))
		"lift":
			draw_line(shoulder, shoulder + Vector2(f * h * 0.10, -h * 0.22), c,
				maxf(3.0, h * 0.07))
			draw_line(shoulder, shoulder + Vector2(f * h * 0.18, -h * 0.22), c,
				maxf(3.0, h * 0.07))
		_:
			draw_line(shoulder, shoulder + Vector2(-h * 0.09, h * 0.24), c,
				maxf(3.0, h * 0.07))
			draw_line(shoulder, shoulder + Vector2(h * 0.09, h * 0.24), c,
				maxf(3.0, h * 0.07))
	# Legs.
	match pose:
		"jump":
			draw_line(hip, Vector2(p.x - h * 0.12, p.y - h * 0.12), c,
				maxf(4.0, h * 0.09))
			draw_line(hip, Vector2(p.x + h * 0.12, p.y - h * 0.12), c,
				maxf(4.0, h * 0.09))
		"kick":
			draw_line(hip, Vector2(p.x + f * h * 0.20, p.y - h * 0.22), c,
				maxf(4.0, h * 0.09))
			draw_line(hip, Vector2(p.x - f * h * 0.06, p.y), c,
				maxf(4.0, h * 0.09))
		"hang":
			draw_line(hip, Vector2(p.x - h * 0.05, p.y), c,
				maxf(4.0, h * 0.08))
			draw_line(hip, Vector2(p.x + h * 0.05, p.y - h * 0.02), c,
				maxf(4.0, h * 0.08))
		_:
			draw_line(hip, Vector2(p.x - h * 0.07, p.y), c,
				maxf(4.0, h * 0.09))
			draw_line(hip, Vector2(p.x + h * 0.07, p.y), c,
				maxf(4.0, h * 0.09))
	# Shoes.
	draw_line(Vector2(p.x - h * 0.10, p.y - 1.0),
		Vector2(p.x - h * 0.03, p.y - 1.0), Color("2E3648"),
		maxf(2.0, h * 0.05))
	draw_line(Vector2(p.x + h * 0.04, p.y - 1.0),
		Vector2(p.x + h * 0.11, p.y - 1.0), Color("2E3648"),
		maxf(2.0, h * 0.05))
	if not label.is_empty():
		_text_center(Vector2(p.x, p.y - h * 1.10), label, maxi(8, int(h * 0.17)),
			Color("16294A"), true)

func _skates(p: Vector2, u: float) -> void:
	draw_rect(Rect2(p.x - u * 0.055, p.y - u * 0.012, u * 0.045, u * 0.018),
		Color("2E3648"))
	draw_rect(Rect2(p.x + u * 0.010, p.y - u * 0.012, u * 0.045, u * 0.018),
		Color("2E3648"))

func _swimmer(p: Vector2, h: float, c: Color, facing: int) -> void:
	var f: float = 1.0 if facing >= 0 else -1.0
	var y: float = p.y - h * 0.10
	draw_circle(Vector2(p.x + f * h * 0.34, y - h * 0.08), h * 0.11,
		Color("E8B78F"))
	draw_line(Vector2(p.x - f * h * 0.34, y), Vector2(p.x + f * h * 0.24, y),
		c, maxf(4.0, h * 0.14))
	draw_line(Vector2(p.x + f * h * 0.18, y), Vector2(p.x + f * h * 0.42, y),
		Color("E8B78F"), maxf(3.0, h * 0.07))
	draw_line(Vector2(p.x - f * h * 0.30, y), Vector2(p.x - f * h * 0.48,
		y - h * 0.05), Color("E8B78F"), maxf(3.0, h * 0.06))
	# Splash behind the hands.
	draw_arc(Vector2(p.x + f * h * 0.46, y), h * 0.10, -0.9, 0.9, 8,
		Color(1, 1, 1, 0.65), maxf(1.5, h * 0.03), true)

func _rocket(p: Vector2, h: float, firing: bool) -> void:
	var w: float = h * 0.34
	var top: float = p.y - h
	var body := PackedVector2Array([
		Vector2(p.x, top),
		Vector2(p.x + w * 0.5, top + h * 0.30),
		Vector2(p.x + w * 0.5, p.y),
		Vector2(p.x - w * 0.5, p.y),
		Vector2(p.x - w * 0.5, top + h * 0.30),
	])
	draw_colored_polygon(body, Color("E8EEF5"))
	_outline(body, Color("9FB8CF"), maxf(1.0, h * 0.008))
	draw_circle(Vector2(p.x, p.y - h * 0.30), w * 0.22, ThemeFactory.COLORS["blue_500"])
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x - w * 0.5, p.y - h * 0.28),
		Vector2(p.x - w * 0.86, p.y),
		Vector2(p.x - w * 0.5, p.y)]), ThemeFactory.COLORS["coral_500"])
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x + w * 0.5, p.y - h * 0.28),
		Vector2(p.x + w * 0.86, p.y),
		Vector2(p.x + w * 0.5, p.y)]), ThemeFactory.COLORS["coral_500"])
	draw_rect(Rect2(p.x - w * 0.18, p.y, w * 0.36, h * 0.05),
		Color("565656"))
	if firing:
		draw_colored_polygon(PackedVector2Array([
			Vector2(p.x - w * 0.30, p.y + h * 0.04),
			Vector2(p.x, p.y + h * 0.30),
			Vector2(p.x + w * 0.30, p.y + h * 0.04)]), Color("F5A623"))
		draw_colored_polygon(PackedVector2Array([
			Vector2(p.x - w * 0.16, p.y + h * 0.04),
			Vector2(p.x, p.y + h * 0.19),
			Vector2(p.x + w * 0.16, p.y + h * 0.04)]), Color("FFE9A8"))

func _balloon(p: Vector2, h: float, c: Color) -> void:
	var cy: float = p.y - h * 0.72
	draw_circle(Vector2(p.x, cy), h * 0.34, c)
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x - h * 0.05, cy + h * 0.30),
		Vector2(p.x + h * 0.05, cy + h * 0.30),
		Vector2(p.x, cy + h * 0.38)]), c.darkened(0.15))
	draw_circle(Vector2(p.x - h * 0.11, cy - h * 0.11), h * 0.07,
		Color(1, 1, 1, 0.45))
	draw_arc(Vector2(p.x, cy + h * 0.42), h * 0.12, 0.2, 2.9, 10,
		Color("2E3648"), maxf(1.0, h * 0.02), true)

func _boat(p: Vector2, w: float, c: Color) -> void:
	var hull := PackedVector2Array([
		Vector2(p.x - w * 0.5, p.y - w * 0.16),
		Vector2(p.x + w * 0.5, p.y - w * 0.16),
		Vector2(p.x + w * 0.36, p.y),
		Vector2(p.x - w * 0.36, p.y)])
	draw_colored_polygon(hull, c)
	_outline(hull, Color("8FA3B8"), 1.5)
	draw_rect(Rect2(p.x - w * 0.16, p.y - w * 0.28, w * 0.32, w * 0.12),
		Color("E8EEF5"))
	draw_rect(Rect2(p.x - w * 0.40, p.y - w * 0.22, w * 0.10, w * 0.06),
		Color("33506E"))
	# Propeller wash at the stern.
	draw_arc(Vector2(p.x - w * 0.52, p.y - w * 0.05), w * 0.07, 0.4, 2.7, 8,
		Color(1, 1, 1, 0.55), maxf(1.5, w * 0.012), true)

func _tree(p: Vector2, h: float) -> void:
	draw_rect(Rect2(p.x - h * 0.035, p.y - h * 0.52, h * 0.07, h * 0.52),
		Color("8A5A2E"))
	draw_circle(Vector2(p.x, p.y - h * 0.62), h * 0.24, GRASS_DARK)
	draw_circle(Vector2(p.x - h * 0.18, p.y - h * 0.50), h * 0.18, GRASS)
	draw_circle(Vector2(p.x + h * 0.20, p.y - h * 0.52), h * 0.19, GRASS)
	draw_circle(Vector2(p.x + h * 0.02, p.y - h * 0.78), h * 0.17, GRASS)

func _glass(p: Vector2, h: float) -> void:
	var w: float = h * 0.58
	var glass := PackedVector2Array([
		Vector2(p.x - w * 0.5, p.y - h),
		Vector2(p.x + w * 0.5, p.y - h),
		Vector2(p.x + w * 0.38, p.y),
		Vector2(p.x - w * 0.38, p.y)])
	draw_colored_polygon(glass, Color(0.78, 0.90, 0.96, 0.55))
	_outline(glass, Color("9FB8CF"), 1.5)
	draw_rect(Rect2(p.x - w * 0.40, p.y - h * 0.30, w * 0.80, h * 0.28),
		Color(0.55, 0.80, 0.92, 0.55))

func _card(p: Vector2, w: float) -> void:
	draw_rect(Rect2(p.x - w * 0.5, p.y, w, w * 0.10), Color("F2C14E"))
	draw_rect(Rect2(p.x - w * 0.5, p.y, w, w * 0.10), Color("C9971F"), false, 1.0)

func _satellite(p: Vector2, s: float) -> void:
	draw_rect(Rect2(p.x - s * 0.5, p.y - s * 0.28, s * 0.36, s * 0.28),
		Color("E8EEF5"))
	draw_rect(Rect2(p.x - s * 0.5, p.y - s * 0.28, s * 0.36, s * 0.28),
		Color("9FB8CF"), false, 1.0)
	draw_rect(Rect2(p.x + s * 0.14, p.y - s * 0.28, s * 0.36, s * 0.28),
		Color("E8EEF5"))
	draw_rect(Rect2(p.x + s * 0.14, p.y - s * 0.28, s * 0.36, s * 0.28),
		Color("9FB8CF"), false, 1.0)
	draw_circle(Vector2(p.x, p.y - s * 0.14), s * 0.13,
		ThemeFactory.COLORS["blue_500"])
	draw_line(Vector2(p.x, p.y - s * 0.55), Vector2(p.x, p.y - s * 0.27),
		Color("9FB8CF"), maxf(1.0, s * 0.03))
	draw_circle(Vector2(p.x, p.y - s * 0.58), s * 0.06, Color("E8EEF5"))

func _earth(p: Vector2, r: float) -> void:
	draw_circle(p, r, ThemeFactory.COLORS["blue_500"])
	draw_circle(p + Vector2(-r * 0.30, -r * 0.24), r * 0.34, Color("6BBF7B"))
	draw_circle(p + Vector2(r * 0.28, r * 0.20), r * 0.26, Color("6BBF7B"))
	draw_circle(p + Vector2(r * 0.10, -r * 0.50), r * 0.18, Color("6BBF7B"))
	draw_circle(p, r, Color(0.70, 0.88, 0.98, 0.35), false, maxf(1.0, r * 0.04))

func _magnet(p: Vector2, w: float) -> void:
	var h: float = w * 0.9
	var left: float = p.x - w * 0.5
	var right: float = p.x + w * 0.5
	draw_rect(Rect2(left, p.y - h, w, h * 0.62), Color("B3352C"))
	draw_rect(Rect2(left, p.y - h * 0.42, w * 0.30, h * 0.42), Color("B3352C"))
	draw_rect(Rect2(right - w * 0.30, p.y - h * 0.42, w * 0.30, h * 0.42),
		Color("2E3648"))
	draw_rect(Rect2(left, p.y - h * 0.42, w * 0.30, h * 0.18), Color("E8EEF5"))
	draw_rect(Rect2(right - w * 0.30, p.y - h * 0.42, w * 0.30, h * 0.18),
		Color("E8EEF5"))
	_text_center(Vector2(left + w * 0.15, p.y - h * 0.10), "N", int_max(h * 0.16),
		Color("B3352C"), true)
	_text_center(Vector2(right - w * 0.15, p.y - h * 0.10), "S",
		int_max(h * 0.16), Color("2E3648"), true)

func _wall(p: Vector2, w: float, h: float) -> void:
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), Color("D9C4A3"))
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), Color("B39A76"), false, 1.0)
	var row: int = 0
	var y: float = p.y - h
	while y < p.y:
		draw_line(Vector2(p.x - w * 0.5, y), Vector2(p.x + w * 0.5, y),
			Color(0.70, 0.60, 0.46, 0.55), 1.0)
		var offset: float = 0.0 if row % 2 == 0 else w * 0.10
		var x: float = p.x - w * 0.5 + offset
		while x < p.x + w * 0.5:
			draw_line(Vector2(x, y), Vector2(x, minf(y + h * 0.13, p.y)),
				Color(0.70, 0.60, 0.46, 0.55), 1.0)
			x += w * 0.20
		y += h * 0.13
		row += 1

func _elevator(p: Vector2, w: float, h: float) -> void:
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), Color("DCE7F3"))
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), Color("33506E"), false, 2.0)
	draw_line(Vector2(p.x, p.y - h), Vector2(p.x, p.y),
		Color("33506E"), 2.0)
	draw_rect(Rect2(p.x - w * 0.30, p.y - h * 0.80, w * 0.16, h * 0.12),
		Color("9FB8CF"))
	draw_rect(Rect2(p.x + w * 0.14, p.y - h * 0.80, w * 0.16, h * 0.12),
		Color("9FB8CF"))

func _fan(p: Vector2, s: float) -> void:
	draw_rect(Rect2(p.x - s * 0.10, p.y - s * 0.12, s * 0.20, s * 0.12),
		Color("8FA3B8"))
	draw_circle(Vector2(p.x, p.y - s * 0.52), s * 0.36, Color(0.85, 0.92, 0.97))
	draw_arc(Vector2(p.x, p.y - s * 0.52), s * 0.36, 0.0, TAU, 24,
		Color("8FA3B8"), maxf(1.5, s * 0.035), true)
	for i in 3:
		var ang: float = TAU * float(i) / 3.0
		draw_line(Vector2(p.x, p.y - s * 0.52),
			Vector2(p.x + cos(ang) * s * 0.30,
			p.y - s * 0.52 + sin(ang) * s * 0.30), Color("33506E"),
			maxf(2.0, s * 0.06))
	draw_circle(Vector2(p.x, p.y - s * 0.52), s * 0.07, Color("2E3648"))

func _lamp(p: Vector2, h: float) -> void:
	draw_line(Vector2(p.x, p.y - h), Vector2(p.x, p.y - h * 0.55),
		Color("2E3648"), maxf(1.5, h * 0.03))
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x - h * 0.22, p.y - h * 0.30),
		Vector2(p.x + h * 0.22, p.y - h * 0.30),
		Vector2(p.x + h * 0.14, p.y - h * 0.55),
		Vector2(p.x - h * 0.14, p.y - h * 0.55)]), Color("E8B04B"))
	draw_circle(Vector2(p.x, p.y - h * 0.28), h * 0.05, Color("FFE9A8"))

func _spring_scale(p: Vector2, h: float, label: String) -> void:
	var w: float = h * 0.34
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h * 0.85), Color("FCFDFF"))
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h * 0.85), Color("8FA3B8"),
		false, 1.5)
	draw_line(Vector2(p.x, p.y - h * 0.15), Vector2(p.x, p.y), Color("8FA3B8"),
		maxf(2.0, h * 0.04))
	draw_line(Vector2(p.x - w * 0.20, p.y), Vector2(p.x + w * 0.20, p.y),
		Color("8FA3B8"), maxf(2.0, h * 0.03))
	draw_line(Vector2(p.x - w * 0.25, p.y - h * 0.72), Vector2(p.x + w * 0.25,
		p.y - h * 0.72), Color("33506E"), 1.5)
	for i in 5:
		var tx: float = p.x - w * 0.20 + w * 0.10 * float(i)
		draw_line(Vector2(tx, p.y - h * 0.72), Vector2(tx, p.y - h * 0.64),
			Color("33506E"), 1.0)
	if not label.is_empty():
		_text_center(Vector2(p.x, p.y - h * 0.38), label, int_max(h * 0.13),
			Color("16294A"), true)

func _shoe(p: Vector2, w: float, facing: int) -> void:
	var f: float = 1.0 if facing >= 0 else -1.0
	var h: float = w * 0.42
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w * 0.62, h * 0.55),
		Color("156BC8"))
	draw_rect(Rect2(p.x + f * w * 0.10, p.y - h * 0.35, w * 0.40, h * 0.35),
		Color("2E86E0"))
	draw_line(Vector2(p.x - w * 0.5, p.y), Vector2(p.x + w * 0.5, p.y),
		Color("2E3648"), maxf(2.0, w * 0.05))

func _incline(p: Vector2, w: float, h: float) -> void:
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x - w * 0.5, p.y),
		Vector2(p.x + w * 0.5, p.y),
		Vector2(p.x + w * 0.5, p.y - h)]), Color("9CC9A2"))
	draw_line(Vector2(p.x - w * 0.5, p.y), Vector2(p.x + w * 0.5, p.y - h),
		Color("5E9C64"), maxf(2.0, w * 0.008), true)

func _trolley(p: Vector2, w: float) -> void:
	draw_rect(Rect2(p.x - w * 0.5, p.y - w * 0.26, w, w * 0.26),
		Color("2E86E0"))
	_wheel(Vector2(p.x - w * 0.28, p.y - w * 0.30), w * 0.14)
	_wheel(Vector2(p.x + w * 0.28, p.y - w * 0.30), w * 0.14)
	draw_line(Vector2(p.x, p.y), Vector2(p.x, p.y + w * 0.40),
		Color("2E3648"), maxf(1.5, w * 0.05))

func _plane(p: Vector2, w: float) -> void:
	var body := PackedVector2Array([
		Vector2(p.x - w * 0.5, p.y),
		Vector2(p.x + w * 0.42, p.y - w * 0.09),
		Vector2(p.x + w * 0.50, p.y),
		Vector2(p.x + w * 0.42, p.y + w * 0.09),
	])
	draw_colored_polygon(body, Color("FCFDFF"))
	_outline(body, Color("9FB8CF"), 1.2)
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x - w * 0.02, p.y), Vector2(p.x + w * 0.16, p.y),
		Vector2(p.x - w * 0.06, p.y + w * 0.20),
		Vector2(p.x - w * 0.18, p.y + w * 0.18)]), Color("E8EEF5"))
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x + w * 0.30, p.y - w * 0.06),
		Vector2(p.x + w * 0.44, p.y - w * 0.26),
		Vector2(p.x + w * 0.38, p.y - w * 0.04)]), Color("E8EEF5"))
	draw_circle(Vector2(p.x + w * 0.40, p.y), w * 0.025, Color("33506E"))

func _balance(p: Vector2, w: float) -> void:
	draw_rect(Rect2(p.x - w * 0.10, p.y - w * 0.22, w * 0.20, w * 0.06),
		Color("8FA3B8"))
	draw_line(Vector2(p.x, p.y - w * 0.22), Vector2(p.x, p.y - w * 0.52),
		Color("8FA3B8"), maxf(2.0, w * 0.03))
	draw_line(Vector2(p.x - w * 0.40, p.y - w * 0.52), Vector2(p.x + w * 0.40,
		p.y - w * 0.52), Color("33506E"), maxf(2.0, w * 0.035))
	for side in [-1.0, 1.0]:
		var px: float = p.x + side * w * 0.38
		draw_line(Vector2(px, p.y - w * 0.52), Vector2(px, p.y - w * 0.36),
			Color("33506E"), 1.5)
		draw_arc(Vector2(px, p.y - w * 0.30), w * 0.10, 0.0, PI, 12,
			Color("33506E"), maxf(1.5, w * 0.025), true)
	draw_circle(Vector2(p.x, p.y - w * 0.10), w * 0.10, Color("156BC8"))

func _graph(p: Vector2, w: float, h: float, spec_p: Dictionary) -> void:
	var ox: float = p.x - w * 0.5
	var oy: float = p.y
	draw_line(Vector2(ox, oy), Vector2(ox, oy - h), Color("2E3648"),
		maxf(2.0, w * 0.008), true)
	draw_line(Vector2(ox, oy), Vector2(ox + w, oy), Color("2E3648"),
		maxf(2.0, w * 0.008), true)
	var x_lab: String = str(spec_p.get("xlabel", "Force (N)"))
	var y_lab: String = str(spec_p.get("ylabel", "Acceleration (m/s²)"))
	var fs: int = maxi(8, int(w * 0.048))
	_text_left(Vector2(ox + w * 0.30, oy + fs * 1.7), x_lab, fs,
		Color("16294A"), true)
	_text_left(Vector2(ox + w * 0.04, oy - h + fs * 0.3), y_lab, fs,
		Color("16294A"), true)
	if bool(spec_p.get("line", true)):
		draw_line(Vector2(ox + w * 0.04, oy - h * 0.04),
			Vector2(ox + w * 0.90, oy - h * 0.88),
			ThemeFactory.COLORS["blue_500"], maxf(2.0, w * 0.010), true)
	if bool(spec_p.get("slope", false)):
		var ax: float = ox + w * 0.50
		var ay: float = oy - h * 0.48
		draw_line(Vector2(ax, ay), Vector2(ax + w * 0.20, ay),
			ThemeFactory.COLORS["coral_500"], 2.0)
		draw_line(Vector2(ax + w * 0.20, ay), Vector2(ax + w * 0.20, ay - h * 0.20),
			ThemeFactory.COLORS["coral_500"], 2.0)
		_text_left(Vector2(ax + w * 0.23, ay - h * 0.06), "slope = 1/m",
			maxi(8, int(w * 0.050)), ThemeFactory.COLORS["coral_600"], true)

func _formula(p: Vector2, spec_p: Dictionary) -> void:
	var text: String = str(spec_p.get("text", "F = ma"))
	var fs: int = int(float(spec_p.get("size", 0.14)) * _u())
	var font := ThemeFactory.font(&"black")
	var highlight: String = str(spec_p.get("highlight", ""))
	var tw: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var start: float = p.x - tw * 0.5
	var y: float = p.y
	if not highlight.is_empty():
		var idx: int = text.find(highlight)
		if idx >= 0:
			var pre: String = text.substr(0, idx)
			var hw: float = font.get_string_size(highlight,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var pre_w: float = font.get_string_size(pre,
				HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_rect(Rect2(start + pre_w - fs * 0.10, y - fs * 0.95,
				hw + fs * 0.20, fs * 1.25),
				ThemeFactory.COLORS.get("yellow_200", Color("FFE9A8")))
	draw_string(font, Vector2(start, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
		fs, Color("16294A"))
	var sub: String = str(spec_p.get("sub", ""))
	if not sub.is_empty():
		_text_center(Vector2(p.x, y + fs * 0.85), sub, int_max(fs * 0.30),
			Color("33506E"), false)

func _data(p: Vector2, w: float, h: float, spec_p: Dictionary) -> void:
	var rows: Array = spec_p.get("rows", [])
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), Color("FCFDFF"))
	draw_rect(Rect2(p.x - w * 0.5, p.y - h, w, h), Color("9FB8CF"), false, 1.5)
	var n: int = maxi(1, rows.size())
	var rh: float = h / float(n)
	for i in rows.size():
		var row: Variant = rows[i]
		if i > 0:
			draw_line(Vector2(p.x - w * 0.5, p.y - h + rh * float(i)),
				Vector2(p.x + w * 0.5, p.y - h + rh * float(i)),
				Color("D5E1EE"), 1.0)
		_text_center(Vector2(p.x, p.y - h + rh * (float(i) + 0.68)),
			str(row), int_max(rh * 0.45), Color("16294A"), true)

func _mountain(p: Vector2, w: float, h: float) -> void:
	draw_colored_polygon(PackedVector2Array([
		Vector2(p.x - w * 0.5, p.y),
		Vector2(p.x + w * 0.10, p.y - h),
		Vector2(p.x + w * 0.5, p.y)]), Color("A7C4A4"))

# ---- arrows and text -------------------------------------------------------

## Draws a force/velocity arrow from `a` to `b`.
##
## `reveal` scales the arrow out of its tail, so a demonstration can grow an
## arrow into place without moving the body it acts on.
func _arrow(a: Vector2, b: Vector2, c: Color, label: String,
		reveal: float = 1.0, width: float = 4.0) -> void:
	var tip: Vector2 = a.lerp(b, clampf(reveal, 0.0, 1.0))
	if a.distance_to(tip) < 2.0:
		return
	var head: float = minf(11.0, maxf(5.0, a.distance_to(tip) * 0.28))
	var dir: Vector2 = (tip - a).normalized()
	draw_line(a, tip - dir * head * 0.7, c, width, true)
	# Keep the label on the upper side of the arrow whatever direction it
	# points, so a rightward arrow and a leftward arrow do not put their labels
	# on opposite sides of the line.
	var perp := Vector2(-dir.y, dir.x)
	if perp.y > 0.0:
		perp = -perp
	draw_colored_polygon(PackedVector2Array([
		tip,
		tip - dir * head + perp * head * 0.62,
		tip - dir * head - perp * head * 0.62]), c)
	if not label.is_empty():
		var fs: int = maxi(8, int(_u() * 0.034))
		var font := ThemeFactory.font(&"extrabold")
		var mid: Vector2 = (a + tip) * 0.5
		var tw: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT,
			-1, fs).x
		var lp: Vector2 = mid + perp * (fs * 0.95) - Vector2(tw * 0.5, 0)
		draw_rect(Rect2(lp.x - fs * 0.22, lp.y - fs * 0.88, tw + fs * 0.44,
			fs * 1.18), Color(1, 1, 1, 0.88))
		draw_string(font, Vector2(lp.x, lp.y), label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c.darkened(0.35))

func _rope(a: Vector2, b: Vector2, c: Color, width: float) -> void:
	draw_line(a, b, c, width, true)
	# A little sag so a rope reads as a rope rather than a force vector.
	var mid: Vector2 = (a + b) * 0.5 + Vector2(0, absf(b.x - a.x) * 0.04)
	draw_line(a, mid, c, width, true)
	draw_line(mid, b, c, width, true)

func _text_center(at: Vector2, text: String, fs: int, c: Color,
		bold: bool) -> void:
	if text.is_empty():
		return
	var font := ThemeFactory.font(&"extrabold" if bold else &"bold")
	var tw: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(font, Vector2(at.x - tw * 0.5, at.y), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)

func _text_left(at: Vector2, text: String, fs: int, c: Color,
		bold: bool) -> void:
	if text.is_empty():
		return
	var font := ThemeFactory.font(&"extrabold" if bold else &"bold")
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)
