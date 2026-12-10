extends Control

## DEVELOPMENT ONLY - physics debug overlay (brief section 40).
##
## Draws the things that are impossible to eyeball in a still: collider
## outlines, contact points, force / velocity / acceleration vectors, centre of
## mass, wheel contact patches and the wall contact.
##
## It is inert unless a run passes `--physics-debug`, and it is never wired
## into a shipping screen beyond that flag. The flow test asserts no scene
## enables it unconditionally.

static var enabled: bool = false

## Bodies to inspect. The lab fills this in.
var bodies: Array[Node2D] = []
## Extra vectors to draw, in this overlay's pixels:
## [from_px, vector_px, colour, label].
var vectors: Array = []
## Extra contact points to mark, in this overlay's pixels: [x_px, y_px, label].
var contacts: Array = []
## Road surface y in THIS overlay's pixels, supplied by the lab so the line is
## the collider's surface rather than a re-derivation of it.
var ground_y_px: float = 0.0
## Pixels per WORLD UNIT. Collider sizes arrive in world units, so this is
## `LabUnits.u_to_px(1.0)` - not `PX_PER_M`. Getting that wrong scales every
## outline by 100x, which is what the old `px_per_m` field did once the world
## unit stopped being a metre.
var u_to_px: float = 0.26
## Optional caption.
var caption: String = ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 4096
	visible = enabled
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Only take a redraw slot when the overlay is actually on. It used to call
	# `set_process(enabled)` here while the flag was still false - the flag was
	# set a few lines later - so the overlay never woke up for the whole run.
	set_process(enabled)

func _process(_delta: float) -> void:
	if enabled != visible:
		visible = enabled
	queue_redraw()

## Body local position (metres, inside a scaled world) to this overlay's
## pixels.
##
## The old version drew every body at `Vector2.ZERO`, because the bodies live
## inside a `scale = 26` world node and this overlay is a sibling of that node
## in unscaled space. So every collider and every velocity arrow stacked up in
## the top-left corner. Going through `global_position` and `to_local()` uses
## the engine's own transforms, so the overlay is correct whatever scale or
## offset the lab gives its world.
func _to_px(world_point: Vector2) -> Vector2:
	# `Control` has no `to_local()`, so the inverse of the canvas transform is
	# applied by hand. `get_global_transform()` is the full chain, so this stays
	# correct whatever scale or offset the lab gave its world.
	return get_global_transform().affine_inverse() * world_point

func _draw() -> void:
	# Road surface, in the same pixel space as everything else below.
	if ground_y_px > 0.0:
		draw_line(Vector2(0.0, ground_y_px), Vector2(size.x, ground_y_px),
			Color(1, 0.2, 1, 0.9), 2.0)
		var hatch: float = 14.0
		var i: float = 0.0
		while i < size.x:
			draw_line(Vector2(i, ground_y_px + 9.0),
				Vector2(i + 9.0, ground_y_px), Color(1, 0.2, 1, 0.4), 1.0)
			i += hatch

	for b in bodies:
		if not is_instance_valid(b) or not (b is RigidBody2D):
			continue
		var rb := b as RigidBody2D
		var origin := _to_px(rb.global_position)

		# Collider outlines, taken from the real shapes rather than guessed, and
		# offset by the shape's own transform within the body.
		for child in rb.get_children():
			if not (child is CollisionShape2D):
				continue
			var cs := child as CollisionShape2D
			if not (cs.shape is RectangleShape2D):
				continue
			var s: Vector2 = (cs.shape as RectangleShape2D).size * u_to_px
			var centre: Vector2 = origin + cs.position * u_to_px
			draw_rect(Rect2(centre - s * 0.5, s).grow(1.0),
				Color(0.2, 1.0, 0.4, 0.95), false, 1.5)

		# Centre of mass.
		draw_circle(origin, 4.0, Color(1, 0.85, 0.1, 0.95))
		draw_line(origin + Vector2(-7, 0), origin + Vector2(7, 0),
			Color(1, 0.85, 0.1, 0.8), 1.0)
		draw_line(origin + Vector2(0, -7), origin + Vector2(0, 7),
			Color(1, 0.85, 0.1, 0.8), 1.0)

		# Velocity vector: one second of travel, in overlay pixels.
		var v: Vector2 = rb.linear_velocity
		if v.length() > 0.01:
			_arrow(origin, v * u_to_px, Color(0.35, 0.85, 1.0, 0.95),
				"v %.2f m/s" % v.length())

	for extra in vectors:
		_arrow(extra[0], extra[1], extra[2],
			str(extra[3]) if extra.size() > 3 else "")

	for c in contacts:
		var at: Vector2 = c[0]
		draw_circle(at, 5.0, Color(1, 0.55, 0.1, 0.95))
		draw_arc(at, 8.0, 0.0, TAU, 14, Color(1, 0.55, 0.1, 0.9), 2.0, true)

	if caption != "":
		draw_string(ThemeFactory.font(&"bold"), Vector2(10.0, size.y - 40.0),
			caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.95))

func _arrow(from: Vector2, v: Vector2, col: Color, label: String = "") -> void:
	if v.length() < 0.5:
		return
	draw_line(from, from + v, col, 2.5, true)
	var d := v.normalized()
	var head: float = minf(v.length() * 0.3, 12.0)
	draw_line(from + v, from + v - d * head + Vector2(-d.y, d.x) * head * 0.5,
		col, 2.5, true)
	draw_line(from + v, from + v - d * head - Vector2(-d.y, d.x) * head * 0.5,
		col, 2.5, true)
	if label != "":
		draw_string(ThemeFactory.font(&"bold"), from + Vector2(6.0, -6.0),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)