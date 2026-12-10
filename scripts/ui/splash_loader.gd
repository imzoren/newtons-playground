class_name SplashLoader
extends Control

## The intro's honest loading rail: a small animated atom and a caption.
##
## =========================================================================
## WHY THERE IS NO PERCENTAGE
## =========================================================================
##
## The intro is not waiting on a download - everything it needs is already in
## the build - so a percentage would be invented. The rail therefore shows a
## looping science motif and the app's own "preparing" caption while the
## reveal completes. It is an ornament, not a progress claim.
##
## The atom is three tilted orbits with electrons, drawn with the project's
## cyan and gold. The caption is a real Label so it is localised and picks up
## the text-size setting; the orbit motion is ambient and gated by
## `Quality.should_animate`, so at LOW the atom is simply still.
##
## A soft navy capsule sits under the motif and caption. On short frames the
## title's orbit lines can pass close to the bottom edge; the capsule keeps the
## caption readable without turning the rail into a browser progress bar.

const CREAM := Color("FFF9E9")
const GOLD := Color("FFC247")
const CYAN := Color("75DDF5")
const GOLD_DEEP := Color("C9973F")

var active: bool = false
var base_text: String = ""

var _t: float = 0.0
var _dot_t: float = 0.0
var _label: Label
var _icon_center := Vector2.ZERO
var _icon_r: float = 12.0
var _text_w: float = 0.0
var _plate_rect := Rect2()
var _plate_style: StyleBoxFlat


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Positioned and sized by the splash, so the rail deliberately keeps the
	# default top-left anchors instead of stretching to the viewport.
	_plate_style = StyleBoxFlat.new()
	_plate_style.bg_color = Color(0.012, 0.055, 0.086, 0.50)
	_plate_style.set_corner_radius_all(18)
	_plate_style.border_width_left = 1
	_plate_style.border_width_right = 1
	_plate_style.border_width_top = 1
	_plate_style.border_width_bottom = 1
	_plate_style.border_color = Color(1.0, 0.76, 0.28, 0.22)
	_label = UIKit.label("", 13, CREAM, &"semibold")
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_label)
	resized.connect(_layout)
	_layout()
	_refresh()
	set_process(true)


func set_base_text(text: String) -> void:
	base_text = text
	_refresh()
	_layout()


func activate() -> void:
	active = true
	_t = 0.0
	_dot_t = 0.0
	_refresh()
	queue_redraw()


func _process(delta: float) -> void:
	if not active:
		return
	if not Quality.should_animate(self):
		return
	_t += delta
	_dot_t += delta
	if _dot_t >= 0.36:
		_dot_t = 0.0
		_refresh()
	queue_redraw()


func _refresh() -> void:
	if _label == null:
		return
	var dots: String = "..."
	if active and Quality.should_animate(self):
		var n: int = int(floor(_t * 2.8)) % 4
		dots = ".".repeat(n)
	_label.text = base_text + dots
	_layout()


func _layout() -> void:
	if _label == null or size.x < 20.0 or size.y < 8.0:
		return
	_icon_r = clampf(size.y * 0.30, 7.0, 21.0)
	# The caption grows with the rail rather than staying at one pixel size on
	# every display, but still goes through TextScale so the learner's text-size
	# preference is honoured.
	var base_px: int = int(clampf(size.y * 0.42, 13.0, 21.0))
	var fs: int = TextScale.px("body", base_px)
	_label.add_theme_font_size_override("font_size", fs)
	var font: Font = _label.get_theme_font("font")
	_text_w = font.get_string_size(base_text + "...",
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var icon_span: float = _icon_r * 2.5
	var gap: float = maxf(9.0, _icon_r * 0.9)
	var text_w: float = maxf(_text_w, 40.0)
	var total: float = icon_span + gap + text_w
	var x0: float = maxf(0.0, (size.x - total) * 0.5)
	_icon_center = Vector2(x0 + icon_span * 0.5, size.y * 0.5)
	_label.position = Vector2(x0 + icon_span + gap, 0.0)
	_label.size = Vector2(text_w + 6.0, size.y)
	var pad_x: float = maxf(12.0, _icon_r * 1.05)
	var plate_h: float = minf(size.y * 1.04, size.y)
	_plate_rect = Rect2(x0 - pad_x, (size.y - plate_h) * 0.5,
		total + pad_x * 2.0, plate_h)
	queue_redraw()


func _draw() -> void:
	if _icon_r < 2.0:
		return
	var animating: bool = Quality.should_animate(self)
	var spin: float = _t * 1.5 if animating else 0.65
	var c: Vector2 = _icon_center
	var r: float = _icon_r

	# The capsule first, so everything else sits on it.
	if _plate_rect.size.x > 4.0:
		draw_style_box(_plate_style, _plate_rect)

	# A very soft gold pool so the rail belongs to the halo's light.
	draw_circle(c, r * 2.4, Color(GOLD, 0.045))
	draw_circle(c, r * 1.5, Color(GOLD, 0.045))

	# Three tilted orbits.
	for i in 3:
		var rot: float = float(i) * PI / 3.0 + 0.32
		var pts := PackedVector2Array()
		for k in 34:
			var a: float = TAU * float(k) / 33.0
			var local := Vector2(cos(a) * r * 1.06, sin(a) * r * 0.38)
			pts.append(c + local.rotated(rot))
		draw_polyline(pts, Color(CYAN, 0.52), maxf(0.8, r * 0.055), true)

	# Electrons, one per orbit.
	for i in 3:
		var rot: float = float(i) * PI / 3.0 + 0.32
		var a: float = spin + TAU * float(i) / 3.0
		var local := Vector2(cos(a) * r * 1.06, sin(a) * r * 0.38)
		var pos: Vector2 = c + local.rotated(rot)
		draw_circle(pos, maxf(1.4, r * 0.16), Color(CYAN, 0.22))
		draw_circle(pos, maxf(0.9, r * 0.085), Color(CREAM, 0.92))

	# Nucleus: a gold bead with a cream core.
	draw_circle(c, maxf(2.0, r * 0.29), Color(GOLD_DEEP, 0.85))
	draw_circle(c, maxf(1.4, r * 0.21), Color(GOLD, 0.96))
	draw_circle(c + Vector2(-r * 0.05, -r * 0.06), maxf(0.9, r * 0.10),
		Color(CREAM, 0.90))
