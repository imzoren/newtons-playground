## The physics idea a level or activity is about, drawn as a vector badge.
##
## Original geometry - no third-party illustration and no licence to track -
## so the same eight motifs can be reused on the level track, the law
## destinations and the activity stations. Presentation only: a motif
## illustrates a topic, it never adds or removes content.
##
## `state` colours the rim (complete / next / open / locked) so a badge on a
## node reads as part of that node; `dim` mutes the linework without erasing
## it, because a learner may see what a locked level is about.

## The floating motif badge: the level's physics idea on a small white disc.
## Original vector geometry - no third-party illustration, no licence to track.
class_name PhysicsMotif
extends Control
var kind: String = "rest"
var dim: bool = false
var state: String = "open"
var k: float = 1.0
## Draw the badge as a speech bubble instead of a plain disc. The session map
## uses this so the motif reads as a caption attached to the level medallion;
## other callers keep the compact disc by default.
var bubble: bool = false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)

func _draw() -> void:
	var d: float = minf(size.x, size.y)
	if d < 12.0:
		return
	var c: Vector2 = size * 0.5
	var r: float = d * 0.5 - 1.0

	if bubble:
		_bubble(c, r)
	else:
		draw_circle(c + Vector2(0.0, 2.5 * k), r, Color(0.08, 0.20, 0.36, 0.13))
		draw_circle(c, r, ThemeFactory.COLORS["white"])

	# The badge wears the level's own state colour on its rim, so the icon
	# reads as part of the token it is bolted to rather than a loose sticker
	# that happens to touch it.
	var rim: Color
	match state:
		"complete":
			rim = ThemeFactory.COLORS["success_500"]
		"next":
			rim = ThemeFactory.COLORS["blue_600"]
		"open":
			rim = ThemeFactory.COLORS["blue_300"]
		_:
			rim = ThemeFactory.COLORS["world_bench_edge"]
	var rim_w: float = maxf(1.6, 2.2 * k)
	if bubble:
		draw_arc(c, r - rim_w * 0.5, 0.0, TAU, 48, Color(rim, 0.55), rim_w, true)
	else:
		draw_arc(c, r - rim_w * 0.5, 0.0, TAU, 48, rim, rim_w, true)

	# A locked motif is muted, not erased: the learner is meant to see what
	# the level is about before it unlocks.
	var line: Color = ThemeFactory.COLORS["ink"] if not dim \
		else Color(ThemeFactory.COLORS["text_muted"], 0.92)
	var accent: Color = ThemeFactory.COLORS["blue_600"] if not dim \
		else Color(ThemeFactory.COLORS["blue_600"], 0.62)
	var warm: Color = ThemeFactory.COLORS["amber_500"] if not dim \
		else Color(ThemeFactory.COLORS["amber_600"], 0.55)
	var u: float = r * 0.52
	var w: float = maxf(1.2, 1.8 * k)

	match kind:
		"push":
			_push(c, u, line, accent, warm, w)
		"reaction":
			_reaction(c, u, line, accent, warm, w)
		"balance":
			_balance(c, u, line, accent, warm, w)
		"friction":
			_friction(c, u, line, accent, warm, w)
		"pulley":
			_pulley(c, u, line, accent, warm, w)
		"ramp":
			_ramp(c, u, line, accent, warm, w)
		"spring":
			_spring(c, u, line, accent, warm, w)
		_:
			_rest(c, u, line, accent, warm, w)

func _bubble(c: Vector2, r: float) -> void:
	# White speech bubble with a small tail aimed at the medallion.
	var shadow := Color(0.08, 0.20, 0.36, 0.15)
	draw_circle(c + Vector2(0.0, 2.5 * k), r, shadow)
	var tail := PackedVector2Array([
		c + Vector2(r * 0.36, r * 0.78),
		c + Vector2(r * 0.94, r * 1.12),
		c + Vector2(r * 0.74, r * 0.48),
	])
	draw_colored_polygon(tail, ThemeFactory.COLORS["white"])
	draw_circle(c, r, ThemeFactory.COLORS["white"])
	draw_circle(c + Vector2(-r * 0.24, -r * 0.30), r * 0.36,
		Color(1, 1, 1, 0.75))


func _ground(c: Vector2, u: float, line: Color, w: float) -> void:
	draw_line(c + Vector2(-u * 0.95, u * 0.62), c + Vector2(u * 0.95, u * 0.62),
		Color(line, 0.45), w, true)

## Inertia: a ball stays at rest against the push that would move it.
func _rest(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	_ground(c, u, line, w)
	var ball := c + Vector2(-u * 0.30, u * 0.62 - u * 0.30)
	draw_circle(ball, u * 0.30, accent)
	draw_circle(ball + Vector2(-u * 0.08, -u * 0.08), u * 0.09,
		Color(1.0, 1.0, 1.0, 0.65))
	for i in 3:
		var x: float = u * (0.22 + 0.20 * float(i))
		draw_circle(c + Vector2(x, u * 0.62 - u * 0.30), u * 0.055,
			Color(accent, 0.30 - 0.07 * float(i)))
	draw_line(c + Vector2(u * 0.90, u * 0.62), c + Vector2(u * 0.90, -u * 0.10),
		warm, maxf(1.6, u * 0.14), true)

## Unbalanced force: a crate with a force arrow into it.
func _push(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	_ground(c, u, line, w)
	var box := Rect2(c + Vector2(-u * 0.10, u * 0.62 - u * 0.66),
		Vector2(u * 0.62, u * 0.66))
	draw_rect(box, Color(warm, 0.25), true)
	draw_rect(box, warm, false, w)
	draw_line(box.position + Vector2(box.size.x * 0.5, 0.0),
		box.position + Vector2(box.size.x * 0.5, box.size.y),
		Color(warm, 0.55), w, true)
	var tip := box.position + Vector2(-u * 0.06, box.size.y * 0.5)
	var tail := tip + Vector2(-u * 0.70, 0.0)
	draw_line(tail, tip, accent, maxf(1.6, u * 0.16), true)
	draw_colored_polygon(PackedVector2Array([
		tip,
		tip + Vector2(-u * 0.26, -u * 0.14),
		tip + Vector2(-u * 0.26, u * 0.14),
		]), accent)

## Action-reaction: two carts pushing apart.
func _reaction(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	_ground(c, u, line, w)
	for side in [-1.0, 1.0]:
		var dir: Vector2 = Vector2(side, 0.0)
		var base := c + Vector2(dir.x * u * 0.18, u * 0.30)
		var box := Rect2(base + Vector2(-u * 0.24, 0.0), Vector2(u * 0.48, u * 0.32))
		draw_rect(box, Color(accent, 0.30), true)
		draw_rect(box, accent, false, w)
		var tip: Vector2 = base + Vector2(dir.x * u * 0.86, -u * 0.18)
		var tail: Vector2 = base + Vector2(dir.x * u * 0.28, -u * 0.18)
		draw_line(tail, tip, warm, maxf(1.4, u * 0.13), true)
		draw_colored_polygon(PackedVector2Array([
			tip,
			tip + Vector2(-dir.x * u * 0.22, -u * 0.11),
			tip + Vector2(-dir.x * u * 0.22, u * 0.11),
			]), warm)

## Balance: unequal masses on a beam, tilting.
func _balance(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	_ground(c, u, line, w)
	var pivot := c + Vector2(0.0, u * 0.62)
	draw_colored_polygon(PackedVector2Array([
		pivot + Vector2(-u * 0.30, 0.0),
		pivot + Vector2(u * 0.30, 0.0),
		pivot + Vector2(0.0, -u * 0.52),
		]), Color(line, 0.25))
	draw_polyline(PackedVector2Array([
		pivot + Vector2(-u * 0.30, 0.0),
		pivot + Vector2(0.0, -u * 0.52),
		pivot + Vector2(u * 0.30, 0.0),
		]), line, w, true)
	var beam_a := Vector2(-u * 0.88, -u * 0.60)
	var beam_b := Vector2(u * 0.88, -u * 0.38)
	draw_line(c + beam_a, c + beam_b, line, maxf(1.6, u * 0.13), true)
	draw_circle(c + beam_a, u * 0.22, warm)
	draw_circle(c + beam_b, u * 0.15, accent)

## Friction: a block sliding with the motion trail and friction ticks.
func _friction(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	_ground(c, u, line, w)
	var box := Rect2(c + Vector2(-u * 0.72, u * 0.62 - u * 0.50),
		Vector2(u * 0.64, u * 0.50))
	draw_rect(box, Color(accent, 0.28), true)
	draw_rect(box, accent, false, w)
	for i in 3:
		var x: float = box.position.x + box.size.x * (0.22 + 0.28 * float(i))
		draw_line(Vector2(x, c.y + u * 0.62),
			Vector2(x, c.y + u * 0.62 - u * 0.16), warm,
			maxf(1.2, u * 0.10), true)
	var arrow_a := c + Vector2(-u * 0.86, -u * 0.30)
	var arrow_b := c + Vector2(-u * 0.20, -u * 0.30)
	draw_line(arrow_a, arrow_b, Color(line, 0.55), w, true)
	draw_colored_polygon(PackedVector2Array([
		arrow_b,
		arrow_b + Vector2(-u * 0.16, -u * 0.10),
		arrow_b + Vector2(-u * 0.16, u * 0.10),
		]), Color(line, 0.55))

## Pulley: a rope over a wheel with a hanging mass.
func _pulley(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	var wheel := c + Vector2(0.0, -u * 0.44)
	draw_line(c + Vector2(u * 0.62, -u * 0.78), c + Vector2(u * 0.62, u * 0.30),
		Color(line, 0.55), w, true)
	draw_line(wheel, c + Vector2(u * 0.62, -u * 0.44), Color(line, 0.55), w, true)
	draw_circle(wheel, u * 0.30, Color(accent, 0.22))
	draw_arc(wheel, u * 0.30, 0.0, TAU, 24, accent, w, true)
	draw_line(wheel + Vector2(-u * 0.30, 0.0), c + Vector2(-u * 0.56, u * 0.42),
		Color(line, 0.55), w, true)
	draw_rect(Rect2(c + Vector2(-u * 0.74, u * 0.42), Vector2(u * 0.38, u * 0.34)),
		Color(warm, 0.35), true)
	draw_rect(Rect2(c + Vector2(-u * 0.74, u * 0.42), Vector2(u * 0.38, u * 0.34)),
		warm, false, w)

## Inclined plane: a ball on a ramp with the drop marked.
func _ramp(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	var a := c + Vector2(-u * 0.88, u * 0.58)
	var b := c + Vector2(u * 0.88, u * 0.58)
	var apex := c + Vector2(u * 0.30, -u * 0.56)
	draw_colored_polygon(PackedVector2Array([a, b, apex]),
		Color(accent, 0.16))
	draw_polyline(PackedVector2Array([a, apex, b]), line, w, true)
	var ball := a.lerp(apex, 0.55) + Vector2(0.0, -u * 0.13)
	draw_circle(ball, u * 0.16, accent)
	for i in 3:
		draw_circle(ball + Vector2(-u * (0.30 + 0.16 * float(i)),
			u * (0.10 + 0.12 * float(i))), u * 0.045,
			Color(warm, 0.45 - 0.10 * float(i)))

## Spring: a coil compressing against a block.
func _spring(c: Vector2, u: float, line: Color, accent: Color, warm: Color,
		w: float) -> void:
	var base := c + Vector2(0.0, u * 0.52)
	draw_line(base + Vector2(-u * 0.95, 0.0), base + Vector2(-u * 0.95, -u * 0.30),
		Color(line, 0.55), w, true)
	var pts := PackedVector2Array()
	pts.append(base + Vector2(-u * 0.62, -u * 0.30))
	for i in 5:
		pts.append(base + Vector2(-u * 0.62 + u * 0.15 * float(i + 1),
			-u * 0.30 + (u * 0.16 if i % 2 == 0 else 0.0)))
	pts.append(base + Vector2(u * 0.22, -u * 0.22))
	draw_polyline(pts, accent, maxf(1.4, u * 0.11), true)
	var box := Rect2(base + Vector2(u * 0.22, -u * 0.66), Vector2(u * 0.46, u * 0.66))
	draw_rect(box, Color(warm, 0.32), true)
	draw_rect(box, warm, false, w)
