extends Control
class_name LiveGraph

## Reusable real-time graph plotting surface (WP-12).
##
## Plots one or more named series of (x, y) samples on a 2D canvas.
## Independent of 2D/3D: it is a plotting surface. The caller supplies the
## samples, the axis labels and the ranges; the graph commits to no curriculum
## content and no rendering technology beyond 2D.
##
## The data comes from the caller, and the caller reads it out of the real
## bodies - so what is plotted is what the solver produced, not a restatement
## of the formula that was asked for.

## A series: { "name": String, "color": Color, "points": Array[Vector2] }
var series: Array = []
## X axis label, drawn under the plot.
var x_label: String = ""
## Y axis label, drawn beside the plot.
var y_label: String = ""
## The x range the plot covers.
var x_range: Vector2 = Vector2(0.0, 1.0)
## The y range the plot covers.
var y_range: Vector2 = Vector2(0.0, 1.0)
## How many samples a series keeps before the oldest is dropped.
var max_points: int = 240

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 4.0 or h <= 4.0:
		return
	var left: float = 30.0
	var right: float = 8.0
	# The y label is a title line above the plot, not a rotated label in the
	# left gutter: drawn in the gutter at 10 px it is wider than the 30 px
	# margin and runs across the traces.
	var top: float = 16.0 if not y_label.is_empty() else 6.0
	var bottom: float = 16.0
	var pw: float = maxf(1.0, w - left - right)
	var ph: float = maxf(1.0, h - top - bottom)
	draw_rect(Rect2(0.0, 0.0, w, h), Color(0.99, 0.99, 0.99))
	draw_rect(Rect2(0.0, 0.0, w, h), Color(0.35, 0.35, 0.40), false, 1.0)
	# The zero line, because a pair of equal-and-opposite traces is only
	# legible against it.
	var zero_y: float = top + ph * _vfrac(0.0)
	draw_line(Vector2(left, zero_y), Vector2(left + pw, zero_y),
		Color(0.6, 0.6, 0.65), 1.0)
	draw_line(Vector2(left, top), Vector2(left, top + ph), Color(0.2, 0.2, 0.25), 1.0)
	draw_line(Vector2(left, top + ph), Vector2(left + pw, top + ph),
		Color(0.2, 0.2, 0.25), 1.0)
	for s in series:
		var entry: Dictionary = s as Dictionary
		var pts: Array = entry.get("points", []) as Array
		if pts.size() < 2:
			continue
		var color: Color = entry.get("color", Color(0.1, 0.4, 0.8)) as Color
		var prev: Vector2 = _to_px(pts[0] as Vector2, left, top, pw, ph)
		for i in range(1, pts.size()):
			var cur: Vector2 = _to_px(pts[i] as Vector2, left, top, pw, ph)
			draw_line(prev, cur, color, 2.0)
			prev = cur
	if not x_label.is_empty():
		draw_string(ThemeDB.fallback_font, Vector2(left, h - 3.0), x_label,
			HORIZONTAL_ALIGNMENT_LEFT, pw, 10, Color(0.2, 0.2, 0.25))
	if not y_label.is_empty():
		draw_string(ThemeDB.fallback_font, Vector2(4.0, 11.0), y_label,
			HORIZONTAL_ALIGNMENT_LEFT, w - 8.0, 10, Color(0.2, 0.2, 0.25))

## Adds a series, or returns the one with this name.
func series_named(name: String) -> Dictionary:
	for s in series:
		var entry: Dictionary = s as Dictionary
		if str(entry.get("name", "")) == name:
			return entry
	return {}

## Creates a series if it is not there yet. Returns it either way.
func ensure_series(name: String, color: Color) -> Dictionary:
	var found: Dictionary = series_named(name)
	if not found.is_empty():
		return found
	var entry: Dictionary = {"name": name, "color": color, "points": []}
	series.append(entry)
	return entry

## Appends a sample to a named series, dropping the oldest past `max_points`.
func add_sample(name: String, x: float, y: float) -> void:
	var entry: Dictionary = ensure_series(name, Color(0.1, 0.4, 0.8))
	var pts: Array = entry["points"] as Array
	pts.append(Vector2(x, y))
	while pts.size() > max_points:
		pts.remove_at(0)
	queue_redraw()

## Empties every series.
func clear_samples() -> void:
	for s in series:
		var entry: Dictionary = s as Dictionary
		(entry["points"] as Array).clear()
	queue_redraw()

## The number of points a named series holds.
func sample_count(name: String) -> int:
	var entry: Dictionary = series_named(name)
	if entry.is_empty():
		return 0
	return (entry.get("points", []) as Array).size()

func _vfrac(v: float) -> float:
	var yr: float = maxf(y_range.y - y_range.x, 0.0001)
	return clampf((v - y_range.x) / yr, 0.0, 1.0)

func _to_px(p: Vector2, left: float, top: float, pw: float, ph: float) -> Vector2:
	var xr: float = maxf(x_range.y - x_range.x, 0.0001)
	var px: float = left + (p.x - x_range.x) / xr * pw
	var py: float = top + ph * (1.0 - _vfrac(p.y))
	return Vector2(px, py)
