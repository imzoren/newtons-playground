class_name ScienceClassroomBg
extends Control

## Lightweight teal science classroom background.

var _t: float = 0.0
var _particles: Array[Dictionary] = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for i in 10:
		_particles.append({"x": rng.randf(), "y": rng.randf(), "r": rng.randf_range(1.0, 2.5), "speed": rng.randf_range(4.0, 12.0), "a": rng.randf_range(0.08, 0.18)})
	set_process(true)

func _process(delta: float) -> void:
	_t += delta
	for p in _particles:
		p.y -= float(p.speed) * delta / 400.0
		if float(p.y) < -0.05:
			p.y = 1.05
			p.x = randf()
	queue_redraw()

func _draw() -> void:
	var sz := size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	# Deep teal gradient
	for i in 20:
		var t := float(i) / 19.0
		var col := Color("#153D50").lerp(Color("#277F7D"), t)
		draw_rect(Rect2(0.0, t * sz.y, sz.x, sz.y / 20.0 + 1.0), col)
	# Soft mint wall band
	draw_rect(Rect2(0.0, sz.y * 0.12, sz.x, sz.y * 0.55), Color("#D8F0E9", 0.18))
	# Warm cream floor
	draw_rect(Rect2(0.0, sz.y * 0.72, sz.x, sz.y * 0.28), Color("#FFF0D2", 0.35))
	# Windows
	for i in 3:
		var wx := sz.x * (0.12 + 0.28 * float(i))
		var wy := sz.y * 0.18
		draw_rect(Rect2(wx, wy, sz.x * 0.16, sz.y * 0.22), Color("#63C7E8", 0.25))
		draw_rect(Rect2(wx, wy, sz.x * 0.16, sz.y * 0.22), Color("#142B4A", 0.35), false, 2.0)
	# Bookshelf
	draw_rect(Rect2(sz.x * 0.04, sz.y * 0.45, sz.x * 0.12, sz.y * 0.27), Color("#142B4A", 0.55))
	for i in 4:
		draw_rect(Rect2(sz.x * 0.045, sz.y * (0.47 + 0.055 * float(i)), sz.x * 0.11, sz.y * 0.035), Color("#FFC857", 0.7))
	# Plant
	draw_rect(Rect2(sz.x * 0.88, sz.y * 0.55, sz.x * 0.03, sz.y * 0.17), Color("#3B8A6E"))
	draw_circle(Vector2(sz.x * 0.895, sz.y * 0.52), sz.y * 0.07, Color("#5FBF9A"))
	# Newton's cradle (simple)
	var cx := sz.x * 0.78
	var cy := sz.y * 0.30
	for i in 5:
		var bx := cx + float(i) * sz.x * 0.025
		draw_line(Vector2(bx, cy - sz.y * 0.08), Vector2(bx, cy), Color("#9CA3AF", 0.7), 1.5, true)
		draw_circle(Vector2(bx, cy), sz.y * 0.025, Color("#D9A441"))
	# Particles
	for p in _particles:
		draw_circle(Vector2(float(p.x) * sz.x, float(p.y) * sz.y), float(p.r), Color("#FFC857", float(p.a)))