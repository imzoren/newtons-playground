extends Node

## DESKTOP FRAME-TIME PROBE (development harness, never shipped).
##
##   godot --path <project> --perf-probe --perf-label=before
##
## ## Why this exists
##
## Every other harness in `scripts/core/` runs HEADLESS, and headless Godot
## uses the dummy renderer: `_draw()` is never executed, the 3D
## `SubViewport` never rasterises, and frame rate says nothing. A performance
## claim measured there would be fiction.
##
## This harness opens a REAL window, disables vsync, drives the actual
## laboratory scenes through their own start handlers, and records the
## wall-clock interval between consecutive frames - so it measures the same
## work the app does on a desktop GPU. It is the before/after instrument for
## the optimisation pass; it is excluded from every export preset.
##
## ## What it does NOT measure
##
## Android. A desktop GL compatibility frame time is not a phone frame time:
## the GPU, the thermal envelope and the CPU are different. These numbers are
## a REGRESSION INSTRUMENT (did this change make the frame cheaper?), not an
## Android acceptance result. See the report for what stays unmeasured.
##
## ## Method
##
##   warm-up   30 frames after the lab is started (shader/pipeline compile,
##             first label shaping) - discarded
##   sample   180 frames - kept
##   report   avg / p50 / p95 / p99 / max frame time in ms, plus the count of
##            frames over the 16.7 ms (60 fps) and 33.3 ms (30 fps) budgets
##
## The sample is taken with vsync OFF and `Engine.max_fps = 0`, so frame time
## is throughput, not the display's refresh interval. A vsync-locked run would
## report 16.67 ms for every frame whether the frame cost 2 ms or 15 ms.

## Frames discarded before sampling, and frames sampled.
const WARMUP_FRAMES := 30
const SAMPLE_FRAMES := 180
## Frame budgets the report counts against, ms.
const BUDGET_60 := 1000.0 / 60.0
const BUDGET_30 := 1000.0 / 30.0
const OUT_DIR := "res://audit_reports/_perf"

var _label: String = "run"
var _host: CanvasLayer
var _lab: Node
var _lines: Array[String] = []
## Frame counts, overridable from the command line for a quick smoke run:
##   --perf-warmup=5 --perf-frames=30
var _warmup: int = WARMUP_FRAMES
var _frames: int = SAMPLE_FRAMES
## `--perf-ablate` adds the per-child ablation samples (see `_measure`). It is a
## separate flag because the ablation multiplies the run time, and a plain
## before/after measurement must not pay for it.
var _ablate: bool = false

func _ready() -> void:
	if not OS.get_cmdline_args().has("--perf-probe"):
		set_process(false)
		return
	for arg in OS.get_cmdline_args():
		var a := str(arg)
		if a.begins_with("--perf-label="):
			_label = a.substr("--perf-label=".length())
		elif a.begins_with("--perf-warmup="):
			_warmup = int(a.substr("--perf-warmup=".length()))
		elif a.begins_with("--perf-frames="):
			_frames = int(a.substr("--perf-frames=".length()))
		elif a == "--perf-ablate":
			_ablate = true
	if DisplayServer.get_name() == "headless":
		# A headless run cannot measure drawing. Say so instead of printing a
		# number that would be read as a measurement.
		print("PERF ABORT: --perf-probe needs a real window (do not pass --headless).")
		get_tree().quit(2)
		return
	await _run()

func _run() -> void:
	print("=== DESKTOP FRAME-TIME PROBE (%s) ===" % _label)
	print("engine=%s renderer=%s driver=%s"
		% [Engine.get_version_info().get("string", "?"),
			ProjectSettings.get_setting("rendering/renderer/rendering_method", "?"),
			DisplayServer.get_name()])
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	get_window().size = Vector2i(1280, 720)

	# Stop the app's own boot flow. The probe runs inside the real app, and the
	# splash screen would otherwise keep animating behind every measurement and
	# be charged to whichever lab happened to be loading.
	_clear_app()
	await get_tree().process_frame

	# The window itself, with nothing in it: the floor every scene pays for.
	await _measure_idle()
	# The same lab, loaded, laid out and PAINTED, but never started: this
	# separates "the scene costs this much to show" from "the run costs this
	# much to advance", which is the difference between a drawing problem and a
	# per-tick problem.
	await _measure("sim_first(idle)", "first", 1, &"")
	await _measure("sim_first", "first", 1, &"_on_play", false, _ablate)
	await _measure("sim_second", "second", 3, &"_on_play", false, _ablate)
	await _measure("sim_third", "third", 6, &"_on_release")
	await _measure("sim_playground(first/s1)", "first", 1, &"_on_play", true)
	await _measure("sim_playground(second/s3)", "second", 3, &"_on_play", true)

	print("--- SUMMARY (%s) ---" % _label)
	for l in _lines:
		print(l)
	_write_report()
	get_tree().quit(0)

## Frees whatever the app booted into, so only the probe's own labs draw.
func _clear_app() -> void:
	var cur: Node = get_tree().current_scene
	if is_instance_valid(cur):
		get_tree().root.remove_child(cur)
		cur.queue_free()
	get_tree().current_scene = null

# ------------------------------------------------------------------ measuring

## Frame time with an empty tree, i.e. the cost of presenting a window.
func _measure_idle() -> void:
	await get_tree().process_frame
	await _settle(_warmup)
	var t: Array[float] = await _sample(_frames)
	var line := "PERF target=idle %s" % _stats(t)
	_lines.append(line)
	print(line)

## Loads one laboratory, starts it through its own handler, measures frames.
func _measure(name: String, law: String, session_no: int, start: StringName,
		playground: bool = false, diagnose_draw: bool = false) -> void:
	print("PERF loading %s ..." % name)
	var t_load := Time.get_ticks_usec()
	_host = CanvasLayer.new()
	_host.layer = 200
	add_child(_host)
	Router.nav_params = {"law": law, "session": session_no}
	GameState.set_current_law(law)
	GameState.set_current_session(session_no)
	var packed: PackedScene = load("res://scenes/sim_playground/sim_playground.tscn" if playground
		else "res://scenes/sim_%s/sim_%s.tscn" % [_short(law), _short(law)])
	if packed == null:
		print("PERF FAIL %s: scene did not load" % name)
		return
	_lab = packed.instantiate()
	_host.add_child(_lab)
	# Two idle frames to lay the stage out, then a few physics ticks so the
	# bodies are seated and the solver has run at least once.
	await get_tree().process_frame
	await get_tree().process_frame
	var load_ms := (Time.get_ticks_usec() - t_load) / 1000.0
	await _settle(6)

	# Start the run the way the screen's own control does.
	if start != &"":
		if _lab.has_method(start):
			_lab.call(start)
		else:
			print("PERF WARN %s: no %s handler" % [name, start])
	if playground and start != &"":
		# The playground needs its preset bank seeded before PLAY does anything;
		# `_on_play` is inherited and reads the seeded run.
		if _lab.has_method("_seed_run"):
			_lab.call("_seed_run")
			_lab.call("_on_play")

	await _settle(_warmup)
	print("PERF sampling %s ..." % name)
	var t: Array[float] = await _sample(_frames)
	var line := "PERF target=%s %s load_ms=%.1f" % [name, _stats(t), load_ms]
	_lines.append(line)
	print(line)
	print("PERF_MON target=%s process_ms=%.2f physics_ms=%.2f draw_calls=%d objects=%d video_mem_mb=%.1f object_count=%d"
		% [name,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
			int(Performance.get_monitor(Performance.OBJECT_COUNT))])
	if diagnose_draw:
		# Ablation: hide one part of the stage at a time and re-measure. The
		# difference from the sample above is what that part costs to paint, so
		# this says which painter to optimise instead of guessing.
		var drawer: Node = _lab.get("_drawer")
		if drawer is CanvasItem:
			var kids: Array[Node] = drawer.get_children()
			for k in kids:
				if k is CanvasItem:
					(k as CanvasItem).visible = false
					await _settle(3)
					var tc: Array[float] = await _sample(_frames)
					var label := "%s(-%s)" % [name, k.name]
					print("PERF target=%s %s" % [label, _stats(tc)])
					_lines.append("PERF target=%s %s" % [label, _stats(tc)])
					(k as CanvasItem).visible = true
			for k in kids:
				if k is CanvasItem:
					(k as CanvasItem).visible = false
			await _settle(3)
			var tk: Array[float] = await _sample(_frames)
			print("PERF target=%s(-children) %s" % [name, _stats(tk)])
			_lines.append("PERF target=%s(-children) %s" % [name, _stats(tk)])
			for k in kids:
				if k is CanvasItem:
					(k as CanvasItem).visible = true
			(drawer as CanvasItem).visible = false
			await _settle(3)
			var t2: Array[float] = await _sample(_frames)
			print("PERF target=%s(nodraw) %s" % [name, _stats(t2)])
			_lines.append("PERF target=%s(nodraw) %s" % [name, _stats(t2)])
	_teardown()

func _short(law: String) -> String:
	return law

## Skips `n` frames without recording them.
func _settle(n: int) -> void:
	for i in n:
		await get_tree().process_frame

## Wall-clock interval between consecutive frame starts.
##
## `process_frame` fires once per idle frame, immediately before `_process`,
## so the interval between two of them is one complete frame INCLUDING the
## previous frame's drawing and buffer swap. `Performance.TIME_PROCESS` would
## miss the GPU/driver wait that is the actual cost of a heavy `_draw()`.
func _sample(n: int) -> Array[float]:
	var out: Array[float] = []
	var last := Time.get_ticks_usec()
	for i in n:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		out.append(float(now - last) / 1000.0)
		last = now
	return out

func _stats(t: Array[float]) -> String:
	if t.is_empty():
		return "frames=0"
	var sorted := t.duplicate()
	sorted.sort()
	var total := 0.0
	var over60 := 0
	var over30 := 0
	for v in t:
		total += v
		if v > BUDGET_60:
			over60 += 1
		if v > BUDGET_30:
			over30 += 1
	var n := t.size()
	return "frames=%d avg_ms=%.2f p50_ms=%.2f p95_ms=%.2f p99_ms=%.2f max_ms=%.2f over16.7=%d over33.3=%d" % [
		n, total / float(n), _pct(sorted, 50.0), _pct(sorted, 95.0), _pct(sorted, 99.0),
		sorted[n - 1], over60, over30]

func _pct(sorted: Array[float], p: float) -> float:
	if sorted.is_empty():
		return 0.0
	var idx := int(round(p / 100.0 * float(sorted.size() - 1)))
	return sorted[clampi(idx, 0, sorted.size() - 1)]

func _teardown() -> void:
	if is_instance_valid(_host):
		_host.free()
		_host = null
	_lab = null
	# Let the frame the freed lab was drawn in finish before the next load, so
	# one lab's cost cannot be charged to the next one.
	for i in 6:
		await get_tree().process_frame

func _write_report() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var path := "%s/%s.txt" % [OUT_DIR, _label]
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("PERF WARN: could not write %s" % path)
		return
	f.store_line("=== DESKTOP FRAME-TIME PROBE (%s) ===" % _label)
	f.store_line("engine=%s renderer=%s driver=%s os=%s cpu=%s gpu=%s" % [
		Engine.get_version_info().get("string", "?"),
		ProjectSettings.get_setting("rendering/renderer/rendering_method", "?"),
		DisplayServer.get_name(),
		OS.get_name(), OS.get_processor_name(),
		RenderingServer.get_video_adapter_name()])
	f.store_line("vsync=disabled max_fps=0 window=1280x720 warmup=%d sample=%d" % [_warmup, _frames])
	for l in _lines:
		f.store_line(l)
	f.close()
	print("PERF REPORT: %s" % path)
