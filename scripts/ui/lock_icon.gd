extends Control

## Padlock glyph used on locked law cards in the reference.
## Positioned by explicit anchors/offsets and drawn from its own minimum
## size, so it never collapses to nothing inside a Button or container.

const DEFAULT_PX := 34.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)
	queue_redraw()

func _draw() -> void:
	var s: float = minf(size.x, size.y)
	if s <= 0.0:
		s = maxf(custom_minimum_size.x, maxf(custom_minimum_size.y, DEFAULT_PX))
	var cx: float = size.x * 0.5
	if cx <= 0.0:
		cx = s * 0.5
	var bottom: float = size.y
	if bottom <= 0.0:
		bottom = s

	var gold := ThemeFactory.COLORS["orange_400"]
	var gold_dark := ThemeFactory.COLORS["orange_700"]
	var body_w: float = s * 0.64
	var body_h: float = s * 0.46
	var body_top: float = bottom - body_h

	# Shackle
	var r: float = s * 0.21
	draw_arc(Vector2(cx, body_top), r, PI, TAU, 20, gold_dark, maxf(2.0, s * 0.13))

	# Body
	draw_rect(Rect2(cx - body_w * 0.5, body_top, body_w, body_h), gold)
	draw_rect(Rect2(cx - body_w * 0.5, body_top, body_w, s * 0.10), gold_dark)

	# Keyhole
	draw_circle(Vector2(cx, body_top + body_h * 0.46), maxf(1.5, s * 0.07), gold_dark)