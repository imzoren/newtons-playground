extends Node

## CAMERA VERIFICATION — the shared follow camera, tested reproducibly.
##
##   godot --headless --path <project> --camera-verify
##
## `sim_verify.gd` proves the physics does what it says. This harness proves
## the CAMERA does: FollowCamera is pure logic, so every case here is a
## deterministic stepping of the same update() the labs call every physics
## tick - same velocities, same stage widths, same tick rate. No window, no
## solver, no wall clock.
##
## Every case is run at five stage widths: 380 (small landscape), 500
## (800x480 centre column), 800 (1024x600), 960 (1280x720), 1280 (1920x1080
## centre). A camera that only works at 1280 is not a camera.

const DT := 1.0 / 60.0
const SPAN_M := 60.0
const WORLD_PPM := 26.0
const WIDTHS := [380.0, 500.0, 800.0, 960.0, 1280.0]

var _passed: int = 0
var _fails: Array[String] = []

func _ready() -> void:
	if "--camera-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	print("CAMERA VERIFY")
	for w in WIDTHS:
		_case_bus_run(w)
		_case_reset_seats_camera(w)
		_case_frame_both(w)
		_case_world_clamp(w)
		_case_rest_stability(w)
		_case_speed_zoom(w)
		_case_lookahead_in_frame(w)
	_case_narrow_world_centred()
	_case_barrier_clamp(33.0, 29.7)
	_case_zero_stage_width_safe()
	print("CAMERA_VERIFY passed %d failed %d" % [_passed, _fails.size()])
	for f in _fails:
		print("  FAILED: ", f)
	get_tree().quit(0 if _fails.is_empty() else 1)

func ok(label: String) -> void:
	_passed += 1
	print("  PASS  ", label)

func bad(label: String, detail: String = "") -> void:
	_fails.append(label if detail.is_empty() else "%s - %s" % [label, detail])
	print("  FAIL  ", label)
	if detail != "":
		print("        ", detail)

## Steps a synthetic bus through a full run: launch, cruise at speed, brake to
## a stop, then reverse. Every tick, the subject's screen fraction must stay
## inside the stage.
func _case_bus_run(w: float) -> void:
	var cam: RefCounted = _mk()
	var x: float = 5.5
	var v: float = 0.0
	var phase: int = 0  # 0 launch, 1 cruise, 2 brake, 3 reverse, 4 settle
	var t: float = 0.0
	cam.reset(x, w, WORLD_PPM, SPAN_M)
	var worst_frac := 0.0
	for tick in range(60 * 40):
		t += DT
		match phase:
			0:  # accelerate toward 15 m/s at ~1.1 m/s^2
				v = minf(v + 1.1 * DT, 15.0)
				if v >= 15.0:
					phase = 1
			1:
				if t > 14.0:
					phase = 2
			2:  # brake at -3 m/s^2 to a stop
				v = maxf(v - 3.0 * DT, 0.0)
				if v == 0.0 and t > 18.0:
					phase = 3
					t = 0.0
			3:  # reverse at 4 m/s
				v = -4.0
				if t > 3.0:
					phase = 4
			4:
				v = 0.0
		x += v * DT
		# The barrier stops the bus in the real world; the synthetic run caps
		# the same way, or the test would drive into open world the lab does
		# not have.
		if x > 29.7:
			x = 29.7
			v = minf(v, 0.0)
		cam.update(DT, x, v, w, WORLD_PPM, SPAN_M)
		var vis: float = w / (WORLD_PPM * cam.zoom)
		var frac: float = (x - cam.cam_x_m) / vis
		worst_frac = maxf(worst_frac, absf(frac - 0.5))
		if frac < -0.02 or frac > 1.02:
			bad("bus run @%dpx tick %d: subject left the stage" % [int(w), tick],
				"frac %.3f x %.2f v %.2f cam %.2f zoom %.2f" % [
					frac, x, v, cam.cam_x_m, cam.zoom])
			return
	ok("bus run stays visible @%dpx (max |frac-0.5| = %.2f)" % [int(w), worst_frac])

## After reset the camera is ON the subject, exactly, at every width.
func _case_reset_seats_camera(w: float) -> void:
	var cam: RefCounted = _mk()
	cam.reset(5.5, w, WORLD_PPM, SPAN_M)
	var vis: float = w / WORLD_PPM
	# Expected seat, with the same clamping rules: never scrolled before the
	# world's left edge, never scrolled past its right, and centred when the
	# view is wider than the world.
	var want: float = 0.0
	if SPAN_M - vis < 0.0:
		want = (SPAN_M - vis) * 0.5
	else:
		want = clampf(5.5 - vis * 0.36, 0.0, SPAN_M - vis)
	var seated: float = cam.cam_x_m
	cam.zoom = 0.8  # a mid-run zoom must not survive a reset
	cam.reset(5.5, w, WORLD_PPM, SPAN_M)
	if absf(seated - want) > 0.001 or absf(cam.cam_x_m - want) > 0.001 \
			or cam.zoom != 1.0:
		bad("reset seats the camera @%dpx" % int(w),
			"cam %.3f / %.3f, expected %.3f, zoom %.2f" % [
				seated, cam.cam_x_m, want, cam.zoom])
		return
	ok("reset seats the camera @%dpx (cam %.2f, zoom 1.0)" % [int(w), seated])

## The two-cart labs: both actors must be inside the frame at every tick,
## from the closest coil-wound start to the full separation.
func _case_frame_both(w: float) -> void:
	var cam: RefCounted = _mk()
	var a: float = 8.0
	var b: float = 11.0
	var va: float = 0.0
	var vb: float = 0.0
	cam.reset((a + b) * 0.5, w, WORLD_PPM, SPAN_M)
	for tick in range(60 * 20):
		# A and B accelerate away from each other after RELEASE - and stop at
		# the barriers the real lab has at 1 m and 19 m.
		if tick == 30:
			va = -2.2
			vb = 3.1
		a += va * DT
		b += vb * DT
		if a < 1.0:
			a = 1.0
			va = 0.0
		if b > 19.0:
			b = 19.0
			vb = 0.0
		var sep: float = absf(b - a)
		cam.update(DT, (a + b) * 0.5, (va + vb) * 0.5, w, WORLD_PPM,
			SPAN_M, sep + 3.0)
		var vis: float = w / (WORLD_PPM * cam.zoom)
		var fa: float = (a - cam.cam_x_m) / vis
		var fb: float = (b - cam.cam_x_m) / vis
		if fa < -0.02 or fb > 1.02:
			bad("frame-both @%dpx tick %d: an actor left the stage" % [int(w), tick],
				"fa %.2f fb %.2f sep %.2f cam %.2f zoom %.2f" % [
					fa, fb, sep, cam.cam_x_m, cam.zoom])
			return
	ok("frame-both keeps both actors visible @%dpx" % int(w))

## The camera never scrolls the world past its own edges.
func _case_world_clamp(w: float) -> void:
	var cam: RefCounted = _mk()
	# Push a fast subject to the far end of the world.
	cam.cam_x_m = 0.0
	cam.zoom = 1.0
	for tick in range(60 * 30):
		cam.update(DT, 58.0, 12.0, w, WORLD_PPM, SPAN_M)
	var vis: float = w / (WORLD_PPM * cam.zoom)
	var limit: float = SPAN_M - vis
	if cam.cam_x_m > limit + 0.001 or cam.cam_x_m < -0.001:
		bad("world clamp @%dpx" % int(w),
			"cam %.3f outside [0, %.3f]" % [cam.cam_x_m, limit])
		return
	ok("camera clamps to the world bounds @%dpx" % int(w))

## A settled subject must not make the camera crawl or jitter.
func _case_rest_stability(w: float) -> void:
	var cam: RefCounted = _mk()
	cam.reset(5.5, w, WORLD_PPM, SPAN_M)
	var first: float = -1.0
	for tick in range(60 * 3):
		cam.update(DT, 5.5, 0.0, w, WORLD_PPM, SPAN_M)
		if tick == 60:
			first = cam.cam_x_m
	var drift: float = absf(cam.cam_x_m - first)
	if drift > 0.0001:
		bad("rest stability @%dpx" % int(w), "drifted %.6f m in 2 s" % drift)
		return
	ok("camera is dead still at rest @%dpx" % int(w))

## At 22 m/s the camera has zoomed all the way out, and never below the floor.
func _case_speed_zoom(w: float) -> void:
	var cam: RefCounted = _mk()
	cam.reset(5.5, w, WORLD_PPM, SPAN_M)
	for tick in range(60 * 4):
		cam.update(DT, 20.0 + tick * 0.3, 22.0, w, WORLD_PPM, SPAN_M)
	if cam.zoom > 0.80 or cam.zoom < 0.719:
		bad("speed zoom @%dpx" % int(w), "zoom %.3f after 4 s at 22 m/s" % cam.zoom)
		return
	ok("speed zoom eases out at 22 m/s @%dpx (zoom %.2f)" % [int(w), cam.zoom])

## The lookahead point ahead of a fast subject is inside the frame.
func _case_lookahead_in_frame(w: float) -> void:
	var cam: RefCounted = _mk()
	cam.reset(5.5, w, WORLD_PPM, SPAN_M)
	for tick in range(60 * 2):
		cam.update(DT, 12.0, 18.0, w, WORLD_PPM, SPAN_M)
	var vis: float = w / (WORLD_PPM * cam.zoom)
	var ahead: float = 12.0 + 18.0 * 0.85
	var frac: float = (ahead - cam.cam_x_m) / vis
	if frac < 0.0 or frac > 1.0:
		bad("lookahead in frame @%dpx" % int(w),
			"lookahead %.1f m is outside the frame (frac %.2f)" % [ahead, frac])
		return
	ok("lookahead stays inside the frame @%dpx (frac %.2f)" % [int(w), frac])

## The First Law lab's real camera span is the barrier plus a margin (33 m),
## not the full 60 m road: scrolling a metre past the wall would put the bus
## off the LEFT edge of the stage. Subject pinned at the barrier must remain
## inside every frame.
func _case_barrier_clamp(camera_span: float, at_barrier: float) -> void:
	for w in WIDTHS:
		var cam: RefCounted = _mk()
		cam.reset(5.5, w, WORLD_PPM, camera_span)
		for tick in range(60 * 3):
			cam.update(DT, at_barrier, 0.0, w, WORLD_PPM, camera_span)
		var vis: float = w / (WORLD_PPM * cam.zoom)
		var frac: float = (at_barrier - cam.cam_x_m) / vis
		if frac < 0.0 or frac > 1.0:
			bad("barrier clamp @%dpx" % int(w),
				"subject at the barrier is outside the frame (frac %.2f)" % frac)
			return
		ok("subject at the barrier stays in frame @%dpx (frac %.2f)" % [int(w), frac])

## A world narrower than the view is centred, not clamped to a negative left
## edge that hides the left half of the scene.
func _case_narrow_world_centred() -> void:
	var cam: RefCounted = _mk()
	var tiny_span: float = 5.0
	var wide: float = 1280.0
	cam.reset(2.5, wide, WORLD_PPM, tiny_span)
	cam.update(DT, 2.5, 0.0, wide, WORLD_PPM, tiny_span)
	var vis: float = wide / WORLD_PPM
	var want: float = (tiny_span - vis) * 0.5
	if absf(cam.cam_x_m - want) > 0.001:
		bad("narrow world centred", "cam %.3f, expected %.3f" % [cam.cam_x_m, want])
		return
	ok("narrow world is centred (cam %.2f)" % cam.cam_x_m)

## A zero-size stage (before the first layout pass) must not produce NaN.
func _case_zero_stage_width_safe() -> void:
	var cam: RefCounted = _mk()
	cam.cam_x_m = 3.0
	cam.zoom = 0.9
	var out: Dictionary = cam.update(DT, 4.0, 6.0, 0.0, WORLD_PPM, SPAN_M)
	if is_nan(float(out["cam_x_m"])) or is_nan(float(out["zoom"])):
		bad("zero stage width safe", "NaN leaked into the camera state")
		return
	ok("zero stage width leaves the camera untouched")

func _mk() -> RefCounted:
	return load("res://scripts/simulation/follow_camera.gd").new()
