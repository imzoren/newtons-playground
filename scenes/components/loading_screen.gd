extends Control

## Branded full-screen loading moment.
## A bus drives along a road while loading dots cycle, then the screen
## fades out. Deliberately not a spinner or a browser progress bar.
## Duration is time-boxed (0.8-2.0s) rather than distance-based, so it stays
## quick on every screen size and can never feel stuck.

const MIN_SHOW := 0.80
const MAX_SHOW := 2.00

var _t: float = 0.0
var _vehicle_x: float = -160.0
var _running: bool = false
var _speed: float = 0.0
var _duration: float = 1.1
var _exit_x: float = 1500.0
var _on_done: Callable = Callable()
var _track: Control
var _fill: ColorRect
var _brand: Label
var _caption: Label
var _road: Control

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Development-only contact overlay (brief section 35). Inert unless the run
	# passes --contact-debug, so it costs nothing in a normal build. Reached
	# through the script's static var rather than an autoload, so nothing is
	# registered in project settings and shipped.
	if OS.get_cmdline_user_args().has("--contact-debug"):
		(load("res://scripts/ui/contact_debug.gd") as GDScript).set("enabled", true)
	_build()
	set_process(false)

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = ThemeFactory.COLORS["navy_800"]
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var road: Control = preload("res://scripts/ui/loading_road.gd").new()
	road.set_anchors_preset(Control.PRESET_FULL_RECT)
	road.mouse_filter = Control.MOUSE_FILTER_IGNORE
	road.set("vehicle_x", -160.0)
	add_child(road)
	_road = road

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 14)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(vb)

	_brand = UIKit.label(Localization.t("app_name"), 22, Color.WHITE, &"black")
	_brand.horizontal_alignment = 1
	vb.add_child(_brand)

	_caption = UIKit.label(Localization.t("preparing"), 16, ThemeFactory.COLORS["blue_200"], &"regular")
	_caption.horizontal_alignment = 1
	vb.add_child(_caption)

	_build_progress(vb)

## A game progress track rather than a spinner: a rounded track with a lit
## fill, matching the reference's dark pill on the road.
func _build_progress(host: VBoxContainer) -> void:
	_track = Control.new()
	_track.custom_minimum_size = Vector2(300, 16)
	_track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.add_child(_track)

	var bg := Panel.new()
	bg.name = "TrackBg"
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.34)
	sb.set_corner_radius_all(8)
	sb.border_color = Color(1, 1, 1, 0.16)
	sb.set_border_width_all(2)
	bg.add_theme_stylebox_override("panel", sb)
	_track.add_child(bg)

	_fill = ColorRect.new()
	_fill.name = "Fill"
	_fill.color = ThemeFactory.COLORS["orange_400"]
	_fill.position = Vector2(4, 4)
	_fill.size = Vector2(0, 8)
	_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_track.add_child(_fill)

func play(on_done: Callable = Callable(), min_time: float = 1.0) -> void:
	_on_done = on_done
	visible = true
	modulate.a = 0.0
	_running = true
	_t = 0.0
	_duration = clampf(min_time, MIN_SHOW, MAX_SHOW)
	# Drive the car exactly once across the visible road within the time box.
	var w: float = maxf(size.x, 640.0)
	var car_w: float = 300.0
	_vehicle_x = -car_w
	_exit_x = w + 12.0
	_speed = (_exit_x - _vehicle_x) / _duration
	_set_progress(0.0)
	set_process(true)
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.16)

## Grows the fill to `pct`, eased so it never jumps backwards.
func _set_progress(pct: float) -> void:
	if not is_instance_valid(_fill) or not is_instance_valid(_track):
		return
	var inner: float = maxf(_track.size.x - 8.0, 1.0)
	_fill.size = Vector2(inner * clampf(pct, 0.0, 1.0), maxf(_track.size.y - 8.0, 1.0))

func _process(delta: float) -> void:
	if not _running:
		return
	_t += delta
	_vehicle_x += _speed * delta
	if is_instance_valid(_road):
		_road.set("vehicle_x", _vehicle_x)
		_road.set("anim_t", _t)
		_road.queue_redraw()

	# The bar tracks the car's journey, so the indicator and the vehicle are
	# telling the same story.
	_set_progress(clampf(_t / maxf(_duration, 0.001), 0.0, 1.0))

	# Whichever comes first: the car clears the road, or the time box expires.
	if _vehicle_x >= _exit_x or _t >= _duration:
		_running = false
		_set_progress(1.0)
		_finish()

func _finish() -> void:
	set_process(false)
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.22)
	tw.tween_callback(_release)

func _release() -> void:
	visible = false
	if _on_done.is_valid():
		_on_done.call()