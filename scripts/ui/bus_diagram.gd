extends Control

## First Law illustration for the quiz.
##
## ## One world, three screens
##
## This used to be a second, unrelated bus: flat rectangles, three painted
## windows, two navy circles for wheels and a stick figure with a "lurch!"
## caption. The lab and the Discussion had a real vehicle, so the quiz was
## quietly teaching the concept with different pictures.
##
## It now builds itself from the SAME parts as the other two:
##
##   vehicle_renderer.gd   the bus
##   bus_cabin.gd          the interior
##   passenger_art.gd      the person
##
## so a learner meets one bus in "see the concept", "think about the concept"
## and "experiment with the concept".
##
## ## It is NOT the simulation
##
## Nothing here is physics. The lab solves two `RigidBody2D`s; this plays a
## short scripted sequence so the learner can see the idea while answering. It
## is told explicitly what to show and when - it never invents motion on its own.
##
## ## Answer-driven, and it plays ONCE
##
## The whole point of Part 10 of the brief: before an answer is chosen the panel
## is IDLE - both buses still, both passengers standing, no arrows. Playing the
## braking before the learner has committed would give the answer away.
## `play_demo()` runs the sequence a single time and then holds the result, so
## the "passenger keeps going forward" picture stays on screen as the answer.

## "Moving together" | "Passenger keeps going"
const CAP_LEFT := "Moving together"
const CAP_RIGHT := "Passenger keeps going"

## Demo timing, s. Move, brake, then settle and HOLD.
const DEMO_MOVE := 0.55
const DEMO_BRAKE := 0.45
const DEMO_SETTLE := 1.10
const DEMO_LEN := DEMO_MOVE + DEMO_BRAKE + DEMO_SETTLE

var _t: float = 0.0
var _playing: bool = false
## True once the sequence has finished, so the result stays on screen.
var _shown: bool = false

# Derived pose, read by `_layout` when it places the panes.
var _speed: float = 0.0
var _slide: float = 0.0
var _lean: float = 0.0
var _wheel: float = 0.0
var _road: float = 0.0

## Per pane: {rect, bus, cabin, pax}. Two panes, side by side.
var _panes: Array = []
## Size the panes were last laid out for. See `_process`.
var _last_size: Vector2 = Vector2.ZERO

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)
	for i in 2:
		var bus: Control = preload("res://scripts/ui/vehicle_renderer.gd").new()
		bus.set("kind", "bus")
		bus.name = "Bus%d" % i
		bus.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(bus)
		var cabin: Control = preload("res://scripts/ui/bus_cabin.gd").new()
		cabin.name = "Cabin%d" % i
		cabin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cabin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(cabin)
		var pax: Control = preload("res://scripts/ui/passenger_art.gd").new()
		pax.name = "Pax%d" % i
		pax.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(pax)
		_panes.append({"bus": bus, "cabin": cabin, "pax": pax})
	resized.connect(_layout)

## Back to the idle pose. Called when a question loads, so a previous answer's
## demo is never left running under the next question.
func reset_demo() -> void:
	_t = 0.0
	_playing = false
	_shown = false
	_speed = 0.0
	_slide = 0.0
	_lean = 0.0
	_wheel = 0.0
	_road = 0.0
	_layout()

## Runs the sequence ONCE.
##
## `correct` picks which pane demonstrates: the braking pane plays the full
## demonstration and the other stays calm so the contrast is the lesson. The quiz
## passes whether the learner was RIGHT, so the panel is driven by the answer
## rather than by a fixed beat - but a wrong answer still gets the same physics,
## just as the other two laws' panels do.
func play_demo(correct: bool = true) -> void:
	_t = 0.0
	_playing = true
	_shown = false
	var braking_panel: int = 1 if correct else 0
	for i in _panes.size():
		var p: Dictionary = _panes[i]
		var bus: Control = p["bus"]
		# The calm pane still rolls gently; only the demo pane brakes.
		bus.set("braking", i == braking_panel and _playing)

## Kept so existing callers keep working. "second" plays the demonstration once.
func set_phase(which: String) -> void:
	if which == "second":
		play_demo(true)
	else:
		reset_demo()

func _process(delta: float) -> void:
	# Timing only. Placement happens in `_draw`, which is the one place that
	# reliably sees the panel's final size.
	if not _playing:
		return
	_t += delta
	if _t >= DEMO_LEN:
		_t = DEMO_LEN
		_playing = false
		_shown = true
		# Hold the result: bus stopped, passenger still forward.
		_speed = 0.0
		_slide = 1.0
		_lean = 0.14
	_derive()
	_wheel = fposmod(_wheel + _speed * delta * 7.0, TAU)
	_road = fposmod(_road + _speed * delta * 90.0, 1000.0)
	_layout()
	queue_redraw()

## The pose, as a function of the one-shot clock. Idle is a still pose; the
## demo is the bus shedding speed while the passenger keeps theirs.
func _derive() -> void:
	if not _playing and not _shown:
		_speed = 0.0
		_slide = 0.0
		_lean = 0.0
		return
	if _t < DEMO_MOVE:
		var u: float = _t / DEMO_MOVE
		_speed = lerpf(0.0, 1.0, smoothstep(0.0, 1.0, u))
		_slide = 0.0
		_lean = 0.0
	elif _t < DEMO_MOVE + DEMO_BRAKE:
		var u2: float = (_t - DEMO_MOVE) / DEMO_BRAKE
		_speed = lerpf(1.0, 0.06, smoothstep(0.0, 1.0, u2))
		_slide = smoothstep(0.0, 1.0, u2)
		_lean = lerpf(0.0, 0.38, smoothstep(0.0, 1.0, u2))
	else:
		var u3: float = clampf((_t - DEMO_MOVE - DEMO_BRAKE) / DEMO_SETTLE, 0.0, 1.0)
		_speed = lerpf(0.06, 0.0, u3)
		_slide = 1.0
		_lean = lerpf(0.38, 0.14, smoothstep(0.0, 1.0, u3))

## Places both panes: frames, road, and the three shared nodes per pane.
func _layout() -> void:
	var sz: Vector2 = size
	if sz.x < 40.0 or sz.y < 40.0:
		return
	var gap: float = maxf(2.0, sz.x * 0.008)
	var half: float = (sz.x - gap) * 0.5
	for i in _panes.size():
		var p: Dictionary = _panes[i]
		var r: Rect2 = Rect2(Vector2(0.0 if i == 0 else half + gap, 0.0),
			Vector2(half, sz.y))
		var cap_h: float = r.size.y * 0.13
		var road_band: float = r.size.y * 0.10
		var road_y: float = r.position.y + r.size.y - cap_h - road_band
		# Bus sized by WIDTH first: the shared renderer draws a 2.64:1 vehicle,
		# so sizing it by height overflows the pane sideways. Then clamped to the
		# height that is actually available above the road.
		var art_w: float = r.size.x * 0.84
		var art_h: float = art_w / 2.64
		var avail_h: float = road_y - r.position.y - r.size.y * 0.04
		var need_h: float = art_h * 1.0044
		if need_h > avail_h and need_h > 0.0:
			var fit: float = avail_h / need_h
			art_w *= fit
			art_h *= fit
		var bus_x: float = r.position.x + (r.size.x - art_w) * 0.5
		var bus_y: float = road_y - art_h * 1.0044
		var body_w: float = art_w * 0.86
		var body_h: float = art_h * 0.62
		var bx: float = bus_x + (art_w - body_w) * 0.5
		var by_rel: float = (art_h - body_h) * 0.62
		var braking: bool = _playing and i == 1
		# While the demo runs the demo pane leans; once it holds, the brakes stay
		# lit so the "bus stopped" half of the story is not lost.
		var braking_now: bool = braking or (_shown and i == 1)
		if braking_now:
			by_rel -= body_h * 0.035
		var hs: Dictionary = preload("res://scripts/ui/bus_cabin.gd").heights(
			body_h, by_rel)
		var floor_y: float = bus_y + float(hs["floor_y"])

		var bus: Control = p["bus"]
		bus.size = Vector2(art_w, art_h)
		bus.position = Vector2(bus_x, bus_y)
		bus.set("braking", braking_now)
		bus.set("moving", _speed > 0.05 and (i == 0 or braking))
		bus.set("_wheel_angle", fposmod(_wheel + float(i) * 0.6, TAU))
		bus.queue_redraw()

		var cabin: Control = p["cabin"]
		cabin.geom = {
			"bus_x": bus_x, "bus_y": bus_y, "bx": bx, "body_w": body_w,
			"glass_y": hs["glass_y"], "floor_y": hs["floor_y"],
			"rail_y": hs["rail_y"],
		}
		cabin.queue_redraw()

		# Only the demo pane shows the passenger sliding; the calm pane's rider
		# is there for the "moving together" comparison.
		var slide: float = _slide if i == 1 else 0.0
		var lean: float = _lean if i == 1 else 0.0
		var fig_h: float = minf(art_h * 0.44, body_h * 0.60)
		var px: float = bus_x + bx + body_w * 0.32 + body_w * 0.26 * slide
		var pax: Control = p["pax"]
		pax.size = Vector2(fig_h * 0.52, fig_h)
		pax.position = Vector2(px, floor_y - fig_h)
		pax.set("lean", lean)
		pax.set("brace", 0.0 if i == 0 else lean * 1.6)
		pax.set("recover", 0.0)
		pax.set("rail_point", Vector2(fig_h * 0.46, fig_h * 0.15))
		pax.set("reach", 1.0)
		pax.queue_redraw()
		p["rect"] = r
		p["road_y"] = road_y
		p["cap_h"] = cap_h
		p["art_h"] = art_h
		p["art_w"] = art_w
		p["bus_x"] = bus_x
		p["body_w"] = body_w

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x < 40.0 or sz.y < 40.0 or _panes.is_empty():
		return
	# Single layout path. `_draw` is guaranteed to run with the panel's FINAL
	# size, so the bus nodes are placed from the same numbers the captions and
	# road below are drawn from. Two earlier attempts kept a separate `_layout`
	# fed by the `resized` signal and by `_process`; both ran at an intermediate
	# width, the buses were sized for a panel ~40% wider than the real one and
	# hung outside it, and the captions stayed correct - which is what made it
	# look like a mystery.
	_layout()
	for i in _panes.size():
		var p: Dictionary = _panes[i]
		if not p.has("rect"):
			continue
		var r: Rect2 = p["rect"]
		var road_y: float = float(p["road_y"])
		var cap_h: float = float(p["cap_h"])
		# Frame. The demo pane is tinted warm so the eye goes there once the
		# sequence runs, and stays neutral until then.
		var warm: bool = _shown or _playing
		draw_rect(r, Color("F1F6FA") if not (warm and i == 1) else Color("FDF3EF"))
		draw_rect(r, Color("C3D8E8") if not (warm and i == 1) else Color("E9BFB6"),
			false, 2.0)
		# Ground: the same grass and asphalt bands as the lab and the Discussion.
		draw_rect(Rect2(r.position.x, road_y - r.size.y * 0.022, r.size.x,
			r.size.y * 0.022), Color("7FB77E"))
		draw_rect(Rect2(r.position.x, road_y, r.size.x,
			r.position.y + r.size.y - float(p["cap_h"]) - road_y), Color("2E3648"))
		draw_rect(Rect2(r.position.x, road_y, r.size.x, maxf(1.5, r.size.y * 0.008)),
			Color("5A6A88"))
		# Lane dashes, offset by the shared travelled distance so the road moves
		# with the bus.
		var dash: float = r.size.x * 0.11
		var gapw: float = r.size.x * 0.07
		var x: float = r.position.x - fposmod(_road, dash + gapw)
		while x < r.position.x + r.size.x:
			draw_rect(Rect2(x, road_y + r.size.y * 0.045, dash,
				maxf(1.5, r.size.y * 0.008)), Color(0.96, 0.96, 0.92, 0.72))
			x += dash + gapw
		# Caption bar.
		draw_rect(Rect2(r.position.x, r.position.y + r.size.y - cap_h, r.size.x,
			cap_h), ThemeFactory.COLORS["navy_900"])
		var fs: int = maxi(8, int(r.size.x * 0.038))
		_caption(r, cap_h, fs, CAP_RIGHT if i == 1 else CAP_LEFT)

		# The inertia indicator, drawn only once the passenger has actually slid.
		if i == 1 and _slide > 0.05:
			var ax: float = float(p["bus_x"]) + float(p["body_w"]) * (0.58 + 0.26 * _slide)
			var ay: float = road_y - float(p["art_h"]) * 1.0044 + float(p["art_h"]) * 0.62 * 0.86
			var l: float = r.size.x * 0.16 * _slide
			draw_line(Vector2(ax, ay), Vector2(ax + l, ay),
				ThemeFactory.COLORS["blue_500"], maxf(1.5, r.size.y * 0.012), true)
			draw_line(Vector2(ax + l, ay),
				Vector2(ax + l - l * 0.28, ay - l * 0.20),
				ThemeFactory.COLORS["blue_500"], maxf(1.5, r.size.y * 0.012), true)
			draw_line(Vector2(ax + l, ay),
				Vector2(ax + l - l * 0.28, ay + l * 0.20),
				ThemeFactory.COLORS["blue_500"], maxf(1.5, r.size.y * 0.012), true)

func _caption(r: Rect2, cap_h: float, fs: int, text: String) -> void:
	var font := ThemeFactory.font(&"bold")
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var x: float = r.position.x + (r.size.x - w) * 0.5
	var y: float = r.position.y + r.size.y - cap_h * 0.5 + fs * 0.36
	draw_string(font, Vector2(x, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
		ThemeFactory.COLORS["white"])
