class_name NetForceIllustration
extends Control

## Simple Net Force illustration: crate with two forces and resultant.

var _k: float = 1.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 0.0 or h <= 0.0:
		return
	# Crate
	var crate := Rect2(w * 0.35, h * 0.35, w * 0.30, h * 0.30)
	draw_rect(crate, Color("#8B5A3C"))
	draw_rect(crate, Color("#5B3A1E"), false, 2.0)
	# Force arrows
	_draw_arrow(Vector2(w * 0.10, h * 0.50), Vector2(w * 0.35, h * 0.50), Color("#E74C3C"))
	_draw_arrow(Vector2(w * 0.65, h * 0.50), Vector2(w * 0.90, h * 0.50), Color("#3498DB"))
	# Net force arrow (longer)
	_draw_arrow(Vector2(w * 0.10, h * 0.78), Vector2(w * 0.90, h * 0.78), Color("#F1C40F"))

func _draw_arrow(from: Vector2, to: Vector2, col: Color) -> void:
	draw_line(from, to, col, 3.0, true)
	var dir: Vector2 = (to - from).normalized()
	var perp: Vector2 = dir.orthogonal()
	var ah: float = 10.0
	draw_colored_polygon(PackedVector2Array([
		to,
		to - dir * ah + perp * ah * 0.5,
		to - dir * ah - perp * ah * 0.5,
	]), col)