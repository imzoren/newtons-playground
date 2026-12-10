extends Control

## Round gold badge disc with a simple achievement glyph.
## Locked badges render muted, as in the reference grid.

@export var kind: String = "star"
@export var unlocked: bool = true

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()

func _draw() -> void:
	var c: Vector2 = size * 0.5
	var r: float = minf(size.x, size.y) * 0.5
	if not unlocked:
		# Silver, not peach: a locked badge has to read as a different metal
		# from an earned one at a glance, not as a paler version of it.
		draw_circle(c, r, Color("9FB0C2"))
		draw_circle(c, r * 0.86, Color("DCE3EA"))
		draw_circle(c, r * 0.78, Color("C3CEDA"))
		_lock(c, r)
		return

	# Earned: deep-gold rim, warm gold face, cream glyph.
	draw_circle(c, r, Color("B97C15"))
	draw_circle(c, r * 0.88, Color("F3B93D"))
	draw_circle(c, r * 0.76, Color("E0A93B"))
	_glyph(c, r)

func _glyph(c: Vector2, r: float) -> void:
	var col := Color("FFFDF6")
	match kind:
		"star":
			var pts := PackedVector2Array()
			for i in 10:
				var ang: float = -PI * 0.5 + float(i) * PI / 5.0
				var rad: float = r * (0.62 if i % 2 == 0 else 0.26)
				pts.append(c + Vector2(cos(ang), sin(ang)) * rad)
			draw_colored_polygon(pts, col)
		"atom", "learn":
			for i in 3:
				var a: float = float(i) * PI / 3.0
				draw_arc(c, r * 0.52, a, a + PI, 14, col, maxf(1.5, r * 0.11))
			draw_circle(c, r * 0.13, col)
		"flask", "beaker":
			draw_rect(Rect2(c.x - r * 0.16, c.y - r * 0.52, r * 0.32, r * 0.20),
				col, false, maxf(1.5, r * 0.10))
			draw_line(Vector2(c.x - r * 0.34, c.y + r * 0.42),
				Vector2(c.x - r * 0.10, c.y - r * 0.30), col, maxf(1.5, r * 0.10))
			draw_line(Vector2(c.x + r * 0.34, c.y + r * 0.42),
				Vector2(c.x + r * 0.10, c.y - r * 0.30), col, maxf(1.5, r * 0.10))
			draw_rect(Rect2(c.x - r * 0.36, c.y + r * 0.34, r * 0.72, r * 0.16), col)
		"trophy":
			draw_rect(Rect2(c.x - r * 0.30, c.y - r * 0.48, r * 0.60, r * 0.52),
				col, false, maxf(1.5, r * 0.11))
			draw_line(Vector2(c.x, c.y + r * 0.04),
				Vector2(c.x, c.y + r * 0.30), col, maxf(1.5, r * 0.11))
			draw_rect(Rect2(c.x - r * 0.26, c.y + r * 0.30, r * 0.52, r * 0.14), col)
		"check":
			draw_line(Vector2(c.x - r * 0.34, c.y),
				Vector2(c.x - r * 0.08, c.y + r * 0.28), col, maxf(2.0, r * 0.14))
			draw_line(Vector2(c.x - r * 0.08, c.y + r * 0.28),
				Vector2(c.x + r * 0.36, c.y - r * 0.30), col, maxf(2.0, r * 0.14))
		"rocket":
			draw_colored_polygon(PackedVector2Array([
				Vector2(c.x, c.y - r * 0.56),
				Vector2(c.x + r * 0.22, c.y + r * 0.20),
				Vector2(c.x - r * 0.22, c.y + r * 0.20),
			]), col)
			draw_rect(Rect2(c.x - r * 0.12, c.y + r * 0.20, r * 0.24, r * 0.26), col)
		"bolt":
			draw_colored_polygon(PackedVector2Array([
				Vector2(c.x + r * 0.14, c.y - r * 0.54),
				Vector2(c.x - r * 0.28, c.y + r * 0.06),
				Vector2(c.x - r * 0.02, c.y + r * 0.06),
				Vector2(c.x - r * 0.14, c.y + r * 0.54),
				Vector2(c.x + r * 0.28, c.y - r * 0.08),
				Vector2(c.x + r * 0.02, c.y - r * 0.08),
			]), col)
		_:
			draw_circle(c, r * 0.34, col)

func _lock(c: Vector2, r: float) -> void:
	var col := Color("52667A")
	draw_rect(Rect2(c.x - r * 0.24, c.y - r * 0.02, r * 0.48, r * 0.34), col)
	draw_arc(Vector2(c.x, c.y - r * 0.04), r * 0.17, PI, TAU, 12, col,
		maxf(1.2, r * 0.10))