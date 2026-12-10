class_name IvoryIntroBg
extends Control

## Soft ivory intro background with minimal, low-contrast scientific decoration.

var _t: float = 0.0
var _particles: Array[Dictionary] = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for i in 12:
		_particles.append({
			"x": rng.randf_range(0.0, 1.0),
			"y": rng.randf_range(0.0, 1.0),
			"r": rng.randf_range(1.2, 3.0),
			"speed": rng.randf_range(6.0, 16.0),
			"alpha": rng.randf_range(0.08, 0.18),
		})
	set_process(true)

func _process(delta: float) -> void:
	_t += delta
	for p in _particles:
		p.y -= (float(p.speed) * delta) / maxf(size.y, 1.0)
		if float(p.y) < -0.05:
			p.y = 1.05
			p.x = randf()
	queue_redraw()

func _draw() -> void:
	var sz := size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	# Base ivory.
	draw_rect(Rect2(Vector2.ZERO, sz), Color("#F7F9FC"))
	# Soft pale-blue wash, top-right.
	var wash_rects := 18
	for i in wash_rects:
		var t := float(i) / float(wash_rects - 1)
		var a := 0.05 * (1.0 - t)
		draw_rect(Rect2(sz.x * 0.45, 0.0, sz.x * 0.55, sz.y * 0.65),
			Color("#E8F3FF", a))
	# Faint orbital arcs.
	var c1 := Vector2(sz.x * 0.78, sz.y * 0.22)
	for i in 3:
		var r := sz.y * (0.16 + 0.09 * float(i))
		draw_arc(c1, r, deg_to_rad(200.0), deg_to_rad(340.0), 64,
			Color("#AFCBE8", 0.10 - 0.025 * float(i)), 1.5, true)
	var c2 := Vector2(sz.x * 0.20, sz.y * 0.78)
	for i in 2:
		var r := sz.y * (0.10 + 0.06 * float(i))
		draw_arc(c2, r, deg_to_rad(10.0), deg_to_rad(150.0), 48,
			Color("#C7D9EE", 0.08 - 0.02 * float(i)), 1.2, true)
	# Very light projectile-path illustration.
	var pts := PackedVector2Array()
	for i in 40:
		var x := sz.x * (0.55 + 0.35 * (float(i) / 39.0))
		var y := sz.y * 0.72 - sin(float(i) / 39.0 * PI) * sz.y * 0.06
		pts.append(Vector2(x, y))
	for i in pts.size() - 1:
		draw_line(pts[i], pts[i + 1], Color("#B8CCE6", 0.12), 1.2, true)
	# Floating particles.
	for p in _particles:
		var pos := Vector2(float(p.x) * sz.x, float(p.y) * sz.y)
		draw_circle(pos, float(p.r), Color("#7FA7D6", float(p.alpha)))