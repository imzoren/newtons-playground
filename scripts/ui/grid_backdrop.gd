extends Control

## Pale blueprint grid behind simulation workspaces, matching the
## graph-paper look of the reference simulation screens.

var _cell: float = 32.0
var _major_every: int = 4

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# This backdrop is STATIC: the cell size, the palette and the two line
	# weights are all constants, and nothing in `_draw()` reads animation state,
	# a clock, or any body position.
	#
	# It used to call `queue_redraw()` from `_process`, which meant the whole
	# grid was re-rasterised on every frame for ever. At the simulation stage
	# size that is roughly 60 `draw_line` calls x 60 fps = ~3,700 redraw
	# operations a second, spent producing a pixel-identical picture. Godot
	# caches a canvas item's command list, so the first draw is cheap to keep -
	# it is the repeated `queue_redraw()` that throws the cache away and makes
	# the rasteriser do the work again. On a low-end mobile GPU that is
	# measurable frame time for zero visual change, and this backdrop sits
	# behind all three labs.
	#
	# So it is drawn once and then only when its size actually changes. `Control`
	# does not re-emit draw commands on resize on its own, hence the explicit
	# connection - the grid's line COUNT depends on `size`, so a resize does
	# genuinely require a new command list.
	resized.connect(_on_resized)
	queue_redraw()

func _on_resized() -> void:
	queue_redraw()

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	draw_rect(Rect2(Vector2.ZERO, sz), ThemeFactory.COLORS["pale_500"])

	var minor := ThemeFactory.COLORS["grid_line"]
	var major := ThemeFactory.COLORS["blue_200"]

	var i := 0
	var x := 0.0
	while x <= sz.x:
		var col: Color = major if i % _major_every == 0 else minor
		var w: float = 1.4 if i % _major_every == 0 else 1.0
		draw_line(Vector2(x, 0), Vector2(x, sz.y), col, w)
		x += _cell
		i += 1

	i = 0
	var y := 0.0
	while y <= sz.y:
		var col2: Color = major if i % _major_every == 0 else minor
		var w2: float = 1.4 if i % _major_every == 0 else 1.0
		draw_line(Vector2(0, y), Vector2(sz.x, y), col2, w2)
		y += _cell
		i += 1