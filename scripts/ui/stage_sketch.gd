extends RefCounted

## Small shared drawing primitives for the client-update simulation stages.
##
## The stages are `Control`s that paint in `_draw()`. These helpers take the
## canvas item rather than extending one, so several stages can share exactly
## the same arrow, plate and figure geometry instead of each carrying a private
## copy that drifts.

## An arrow from `from` in `dir`, `length` px long, with a label past the tip
## or, with `label_above`, centred above the shaft.
##
## `label_above` exists because the Third Law scenes put an action and a
## reaction arrow close together on a light background: a label past the tip of
## a rightward arrow runs straight into the next object, while a centred label
## over its own shaft stays with its arrow. The label is darkened rather than
## lightened so gold and orange stay legible on sky and grass.
static func arrow(ci: CanvasItem, from: Vector2, dir: Vector2, length: float,
		colour: Color, label: String = "", width: float = 5.0,
		font_size: int = 11, label_above: bool = false) -> void:
	if dir.length_squared() < 0.000001:
		dir = Vector2.RIGHT
	dir = dir.normalized()
	var tip: Vector2 = from + dir * maxf(16.0, length)
	ci.draw_line(from, tip, colour, width)
	var side := Vector2(-dir.y, dir.x)
	var head: float = 10.0 + width
	ci.draw_colored_polygon(PackedVector2Array([
		tip,
		tip - dir * head + side * head * 0.58,
		tip - dir * head - side * head * 0.58]), colour)
	if not label.is_empty():
		var font := ThemeDB.fallback_font
		var text_colour: Color = colour.darkened(0.30)
		if label_above:
			var text_w: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT,
				-1, font_size).x
			var mid: Vector2 = (from + tip) * 0.5
			ci.draw_string(font,
				Vector2(mid.x - text_w * 0.5, mid.y - 12.0), label,
				HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_colour)
			return
		var pos: Vector2 = tip + dir * 5.0 - side * 14.0
		if dir.x < -0.2:
			pos.x -= 26.0
		ci.draw_string(font, pos, label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_colour)

## A dark instrument plate with a caption and a value.
static func plate(ci: CanvasItem, pos: Vector2, caption: String, value: String,
		accent: Color, width: float = 118.0) -> void:
	var rect := Rect2(pos.x, pos.y, width, 38.0)
	ci.draw_rect(rect, Color(0.055, 0.085, 0.145, 0.90))
	ci.draw_rect(rect, accent, false, 2.0)
	ci.draw_string(ThemeDB.fallback_font, Vector2(pos.x + 8, pos.y + 14), caption,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.82, 0.86, 0.90))
	ci.draw_string(ThemeDB.fallback_font, Vector2(pos.x + 8, pos.y + 30), value,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, accent.lightened(0.25))

## A simple standing figure: head, body, legs and one working arm. Used for the
## student, the vendor and the two tug-of-war teams.
##
## With `both_arms` the figure also reaches behind, which is how the tug-of-war
## teams grip the rope: one arm toward the rope, one bracing back.
static func person(ci: CanvasItem, feet: Vector2, colour: Color, s: float = 1.0,
		facing: float = 1.0, both_arms: bool = false) -> void:
	var head_r: float = 8.0 * s
	var head_y: float = feet.y - 46.0 * s
	ci.draw_circle(Vector2(feet.x, head_y), head_r, colour)
	ci.draw_line(Vector2(feet.x, head_y + head_r),
		Vector2(feet.x, feet.y - 14.0 * s), colour, 5.0 * s)
	ci.draw_line(Vector2(feet.x, feet.y - 14.0 * s),
		Vector2(feet.x - 7.0 * s, feet.y), colour, 4.0 * s)
	ci.draw_line(Vector2(feet.x, feet.y - 14.0 * s),
		Vector2(feet.x + 7.0 * s, feet.y), colour, 4.0 * s)
	# The working arm reaches in the facing direction, at grip height.
	ci.draw_line(Vector2(feet.x, feet.y - 34.0 * s),
		Vector2(feet.x + 15.0 * s * facing, feet.y - 26.0 * s), colour, 4.0 * s)
	if both_arms:
		ci.draw_line(Vector2(feet.x, feet.y - 34.0 * s),
			Vector2(feet.x - 13.0 * s * facing, feet.y - 22.0 * s), colour, 4.0 * s)

## A four-wheeled cart with a tray, drawn from its centre-bottom point.
static func cart(ci: CanvasItem, foot: Vector2, width: float, colour: Color) -> void:
	var body_h: float = 26.0
	var rect := Rect2(foot.x - width * 0.5, foot.y - body_h - 12.0, width, body_h)
	ci.draw_rect(rect, colour)
	ci.draw_rect(rect, colour.darkened(0.35), false, 2.0)
	# Tray lip.
	ci.draw_rect(Rect2(rect.position.x - 4, rect.position.y - 6, width + 8, 6),
		colour.darkened(0.15))
	for wx in [foot.x - width * 0.32, foot.x + width * 0.32]:
		ci.draw_circle(Vector2(wx, foot.y - 6.0), 8.0, Color("20242C"))
		ci.draw_circle(Vector2(wx, foot.y - 6.0), 3.5, Color("B9C2CC"))

## A sack of rice / a supply box.
static func sack(ci: CanvasItem, base: Vector2, w: float, h: float) -> void:
	ci.draw_rect(Rect2(base.x - w * 0.5, base.y - h, w, h), Color("D8B678"))
	ci.draw_rect(Rect2(base.x - w * 0.5, base.y - h, w, h),
		Color("A07F42"), false, 1.5)
	ci.draw_line(Vector2(base.x - w * 0.5 + 2, base.y - h * 0.62),
		Vector2(base.x + w * 0.5 - 2, base.y - h * 0.62),
		Color(0.55, 0.42, 0.22, 0.6), 1.5)

## Water surface with two wave lines, for the banca scenario.
static func water(ci: CanvasItem, rect: Rect2) -> void:
	ci.draw_rect(rect, Color("3E7FA6"))
	ci.draw_rect(Rect2(rect.position, Vector2(rect.size.x, 4)), Color("8FC6DC"))
	for i in 3:
		var y: float = rect.position.y + 14.0 + float(i) * 16.0
		var x: float = rect.position.x + 10.0 + float(i) * 26.0
		ci.draw_line(Vector2(x, y), Vector2(x + 26.0, y),
			Color(1, 1, 1, 0.18), 2.0)
