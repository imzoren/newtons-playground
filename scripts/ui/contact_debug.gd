extends Control

## DEVELOPMENT ONLY - contact overlay (brief section 35).
##
## Draws the ground line, wheel contact points, foot anchors, hand anchors and
## vehicle centre over a live scene, so "the car is floating" and "the feet
## are off the board" become measurable instead of arguable.
##
## Never added to a shipping screen. It is opt-in and inert unless
## `ContactDebug.enabled` is set, so it costs nothing in the build. The flow
## test asserts no scene references it.
##
## Enable with `ContactDebug.enabled = true` in a debug run, or from the
## capture harness with `--contact-debug`.

static var enabled: bool = false

## Ground line for a scene, drawn as a hard reference so any gap between a
## contact point and this line is immediately visible.
var ground_y: float = -1.0
## [x, y] contact points, in this control's coordinates.
var contacts: Array[Vector2] = []
## [x, y, radius] anchors that should sit ON something, e.g. feet on a deck.
var anchors: Array[Vector3] = []
## Optional vehicle centre marker.
var centre: Vector2 = Vector2.ZERO
var has_centre: bool = false
var caption: String = ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Fill the parent, otherwise `size` is zero and the ground line, which is
	# drawn across `size.x`, silently draws nothing.
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 4096
	visible = enabled
	set_process(enabled)

func _process(_delta: float) -> void:
	if enabled and not visible:
		visible = true
	if not enabled and visible:
		visible = false

func _draw() -> void:
	var col := Color(1, 1, 0.2, 0.9)
	if ground_y >= 0.0:
		# Ground: a hard magenta line plus a hatched band, so "on the ground"
		# is unambiguous.
		draw_line(Vector2(0.0, ground_y), Vector2(size.x, ground_y),
			Color(1, 0.2, 1, 0.95), 2.0)
		for i in int(size.x / 12.0):
			draw_line(Vector2(float(i) * 12.0, ground_y + 8.0),
				Vector2(float(i) * 12.0 + 8.0, ground_y), Color(1, 0.2, 1, 0.45), 1.0)
	for c in contacts:
		draw_line(c + Vector2(-7, 0), c + Vector2(7, 0), col, 2.0)
		draw_line(c + Vector2(0, -7), c + Vector2(0, 7), col, 2.0)
		draw_arc(c, 5.0, 0.0, TAU, 14, col, 1.5, true)
	for a in anchors:
		draw_arc(Vector2(a.x, a.y), maxf(a.z, 3.0), 0.0, TAU, 16,
			Color(0.3, 1.0, 0.4, 0.95), 2.0)
		draw_line(Vector2(a.x, a.y), Vector2(a.x, a.y - 14.0),
			Color(0.3, 1.0, 0.4, 0.6), 1.0)
	if has_centre:
		draw_arc(centre, 9.0, 0.0, TAU, 20, Color(1, 0.85, 0.1, 0.95), 2.0)
		draw_line(centre + Vector2(-13, 0), centre + Vector2(13, 0),
			Color(1, 0.85, 0.1, 0.8), 1.0)
		draw_line(centre + Vector2(0, -13), centre + Vector2(0, 13),
			Color(1, 0.85, 0.1, 0.8), 1.0)
	if caption != "":
		draw_string(ThemeFactory.font(&"bold"), Vector2(10.0, 22.0), caption,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.95))
