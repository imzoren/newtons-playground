extends Control

## Small red pin / rivet on the corner of the concept card.

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	var c: Vector2 = size * 0.5
	var r: float = minf(size.x, size.y) * 0.5
	draw_circle(c, r, ThemeFactory.COLORS["coral_500"].darkened(0.15))
	draw_circle(c, r * 0.78, ThemeFactory.COLORS["coral_500"])
	draw_circle(c - Vector2(r * 0.22, r * 0.22), r * 0.26,
		Color(1, 1, 1, 0.45))