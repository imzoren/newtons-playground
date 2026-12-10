extends CanvasLayer

var dim: ColorRect
var label: Label
var status_label: Label
var ball: Node2D
var fade_root: Control
var track_points: PackedVector2Array = []
var _t: float = 0.0
var _visible := false

func _ready() -> void:
	layer = 200
	visible = false
	_build()

func _build() -> void:
	fade_root = Control.new()
	fade_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(fade_root)

	dim = ColorRect.new()
	dim.color = Color(0.043, 0.067, 0.149, 0.9)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade_root.add_child(center)

	var vbox := VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 28)
	center.add_child(vbox)

	var track_holder := Control.new()
	track_holder.custom_minimum_size = Vector2(240, 90)
	track_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(track_holder)

	ball = Node2D.new()
	ball.position = Vector2(120, 45)
	track_holder.add_child(ball)
	ball.add_child(_make_ball())

	label = Label.new()
	label.text = "Preparing the Playground..."
	label.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
	TextScale.apply_to(label, "screen_title", 30)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(label)

	status_label = Label.new()
	status_label.text = ""
	status_label.add_theme_font_override("font", ThemeFactory.font(&"regular"))
	TextScale.apply_to(status_label, "body", 16)
	status_label.add_theme_color_override("font_color", Color(0.72, 0.8, 0.92, 1))
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(status_label)

	_build_track()

func _make_ball() -> Node2D:
	var root := Node2D.new()
	root.add_child(_circle(Vector2(0, 10), 16, Color(0, 0, 0, 0.25)))
	root.add_child(_circle(Vector2.ZERO, 15, ThemeFactory.COLORS["orange_500"]))
	root.add_child(_circle(Vector2(-5, -5), 5, Color(1, 1, 1, 0.55)))
	return root

func _circle(pos: Vector2, r: float, col: Color) -> Polygon2D:
	var poly := Polygon2D.new()
	var pts := PackedVector2Array()
	for i in 20:
		var a := TAU * i / 20.0
		pts.append(pos + Vector2(cos(a), sin(a)) * r)
	poly.polygon = pts
	poly.color = col
	return poly

func _build_track() -> void:
	track_points.clear()
	var cx := 120.0
	var cy := 45.0
	var rx := 92.0
	var ry := 30.0
	for i in 49:
		var a := TAU * i / 48.0
		track_points.append(Vector2(cx + cos(a) * rx, cy + sin(a) * ry))

func _process(delta: float) -> void:
	if not _visible:
		return
	_t += delta * 1.6
	if track_points.size() > 1:
		var idx := int(fmod(_t, 1.0) * (track_points.size() - 1))
		ball.position = track_points[idx]
	ball.rotation += delta * 5.0

func show_overlay(message: String = "Preparing the Playground...") -> void:
	label.text = message
	visible = true
	_visible = true
	_t = 0.0
	fade_root.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(fade_root, "modulate:a", 1.0, 0.2)

func hide_overlay() -> void:
	_visible = false
	var tw := create_tween()
	tw.tween_property(fade_root, "modulate:a", 0.0, 0.2)
	tw.tween_callback(func() -> void:
		visible = false
	)
