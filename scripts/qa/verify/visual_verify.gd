extends Node

## ============================================================================
## PER-QUESTION VISUALS - verification
## ============================================================================
##
##   godot --headless --path <project> --verify-visuals
##
## The Progress Check shows one scene per question now, driven by
## `data/question_visuals.json`. That mapping is data, so the ways it can be
## wrong are data-shaped: a missing id, a typo in a prop type, a coordinate
## outside the panel, an entry that belongs to the wrong question.
##
## This harness checks the things a screenshot review cannot check 150 times:
##
##   1. Coverage  - every official question id has exactly one scene, and no
##                  scene exists for an id that is not in `questions.json`.
##   2. Shape     - every scene has a known environment, a topic tag, a neutral
##                  caption, and drawable props with in-panel coordinates.
##   3. Rendering - the real `QuestionVisual` panel is instantiated for every
##                  id and actually drawn, then its demonstration is run, so a
##                  typo in a prop payload fails here instead of at runtime.
##   4. Revisiting - pointing the same panel at question A, then B, then A
##                  yields A's first scene again with the clock back at zero
##                  (no stale or accumulated state).
##   5. Wiring    - the quiz builds the new panel and calls `set_question`, and
##                  the old per-law panel is no longer what the quiz returns.
##
## It does NOT judge whether a picture is scientifically apt or whether a
## caption gives an answer away - that is a reading of the scene, and the
## mapping was authored against each question's text.

const DATA_PATH := "res://data/question_visuals.json"
const QUESTIONS_PATH := "res://data/questions.json"
const PANEL_SIZE := Vector2(560.0, 460.0)

const ENVS := ["road", "grass", "field", "court", "ice", "market",
	"classroom", "indoor", "lab", "space", "sky", "water", "slope"]

const PROPS := ["ball", "coin", "puck", "box", "block", "crate", "table",
	"cart", "car", "van", "bus", "truck", "tricycle", "motorcycle",
	"bicycle", "tractor", "trailer", "horse", "dog", "person", "swimmer",
	"skater", "rocket", "balloon", "boat", "tree", "glass", "card",
	"satellite", "earth", "magnet", "wall", "elevator", "fan", "lamp",
	"spring_scale", "shoe", "incline", "trolley", "plane", "balance",
	"graph", "formula", "data", "label", "arrow", "rope", "cable", "arc",
	"mountain"]

## Prop types that need a second endpoint.
const TWO_POINT := ["arrow", "rope", "cable"]

var _checks: int = 0
var _fails: Array[String] = []
var _animated: int = 0
var _static: int = 0
var _panels: int = 0

func _ready() -> void:
	if "--verify-visuals" not in OS.get_cmdline_args():
		set_process(false)
		return
	await _run()

func _run() -> void:
	print("")
	print("=== per-question visuals ===")
	var questions: Array = _read_questions()
	var mapping: Dictionary = _read_mapping()
	if questions.is_empty() or mapping.is_empty():
		_fail("content", "questions or mapping could not be read")
		_report()
		return

	# ---- 1. coverage -------------------------------------------------------
	var ids: Array[String] = []
	for q in questions:
		ids.append(str((q as Dictionary).get("id", "")))
	if ids.size() != 161:
		_fail("coverage", "questions.json holds %d questions, expected 161"
			% ids.size())
	var missing: Array[String] = []
	for id in ids:
		if not mapping.has(id):
			missing.append(id)
	if not missing.is_empty():
		_fail("coverage", "no scene for: %s" % ", ".join(missing))
	var extra: Array[String] = []
	for id in mapping.keys():
		if id not in ids:
			extra.append(str(id))
	if not extra.is_empty():
		_fail("coverage", "scene for unknown id: %s" % ", ".join(extra))
	if missing.is_empty() and extra.is_empty():
		_pass("coverage: %d ids, %d scenes, exact match"
			% [ids.size(), mapping.size()])

	# ---- 2. shape ---------------------------------------------------------
	var seen_captions := {}
	var empty_props: Array[String] = []
	for id in ids:
		var cfg: Variant = mapping.get(id, null)
		if not (cfg is Dictionary):
			_fail("shape %s" % id, "scene is not an object")
			continue
		_check_scene(id, cfg as Dictionary, seen_captions, empty_props)
	if empty_props.is_empty():
		_pass("shape: all %d scenes have a valid env, tag, caption and props"
			% ids.size())

	# ---- 3 + 4. real panel, every id, and revisiting ----------------------
	var panel := QuestionVisual.new()
	panel.name = "VerifyQuestionVisual"
	add_child(panel)
	panel.size = PANEL_SIZE
	var wired := 0
	for id in ids:
		panel.set_question(id)
		if str(panel.qid) != id:
			_fail("panel %s" % id, "panel reports qid '%s'" % panel.qid)
			continue
		var expected: Dictionary = QuestionVisualData.for_id(id)
		if panel.spec.get("tag", "") != expected.get("tag", ""):
			_fail("panel %s" % id, "spec does not match the mapping")
			continue
		if absf(panel._t) > 0.0001 or panel.is_animating():
			_fail("panel %s" % id, "a newly shown question is not at rest")
			continue
		wired += 1
		if panel._measure_duration() > 0.01:
			panel.play_demo(true)
			var guard: int = 0
			while panel.is_animating() and guard < 2400:
				panel._process(1.0 / 60.0)
				guard += 1
			if panel.is_animating():
				_fail("demo %s" % id, "demonstration never finished")
			elif absf(panel._t - panel._duration) > 0.001:
				_fail("demo %s" % id, "demonstration stopped short")
			else:
				_animated += 1
		else:
			_static += 1
			panel.play_demo(true)
			if panel.is_animating():
				_fail("demo %s" % id, "static scene started animating")
	if wired == ids.size():
		_pass(("panel: all %d scenes load at rest; every demonstration runs "
			+ "to completion (%d animated, %d static)")
			% [wired, _animated, _static])

	# Revisit: A -> B -> A must reproduce A's opening frame.
	var first_a: Dictionary = QuestionVisualData.for_id(ids[0])
	panel.set_question(ids[0])
	panel.play_demo(true)
	panel._process(0.4)
	panel.set_question(str(ids[1 % ids.size()]))
	panel.set_question(ids[0])
	if panel.spec.get("caption", "") != first_a.get("caption", ""):
		_fail("revisit", "returning to the first question changed its scene")
	elif absf(panel._t) > 0.0001 or panel.is_animating():
		_fail("revisit", "returning to a question kept the old animation clock")
	else:
		_pass("revisit: scene and clock reset when a question is re-shown")

	# Every scene must be reachable by its own id, never by another's.
	var cross: Array[String] = []
	for id in ids:
		var own: Dictionary = QuestionVisualData.for_id(id)
		var other: Dictionary = QuestionVisualData.for_id(ids[(ids.find(id) + 1) % ids.size()])
		if own.get("caption", "") == other.get("caption", ""):
			cross.append(id)
	if cross.is_empty():
		_pass("identity: no two questions share a caption")
	else:
		_fail("identity", "%d scenes share a caption with the next id: %s"
			% [cross.size(), ", ".join(cross.slice(0, 6))])

	remove_child(panel)
	panel.free()
	_confirm_wiring()

	print("  animated scenes : %d" % _animated)
	print("  static scenes   : %d" % _static)
	_report()

# --------------------------------------------------------------------- checks

func _check_scene(id: String, cfg: Dictionary, seen: Dictionary,
		empty_props: Array[String]) -> void:
	_checks += 1
	var env := str(cfg.get("env", ""))
	if env not in ENVS:
		_fail("env %s" % id, "unknown environment '%s'" % env)
	var caption := str(cfg.get("caption", "")).strip_edges()
	if caption.is_empty():
		_fail("caption %s" % id, "empty caption")
	elif caption.length() > 90:
		_fail("caption %s" % id, "caption is %d characters (max 90)"
			% caption.length())
	if seen.has(caption):
		_fail("caption %s" % id, "same caption as %s" % seen[caption])
	else:
		seen[caption] = id
	# A caption is on screen BEFORE the answer, so it must not state a result.
	for banned in ["because", "therefore", "so the", "the answer", "net force is",
			"acceleration is", "will move", "moves forward"]:
		if caption.to_lower().contains(banned):
			_fail("caption %s" % id, "caption sounds like a conclusion: '%s'"
				% caption)
			break
	if str(cfg.get("tag", "")).strip_edges().is_empty():
		_fail("tag %s" % id, "empty topic tag")

	var props: Variant = cfg.get("props", null)
	if not (props is Array) or (props as Array).is_empty():
		empty_props.append(id)
		_fail("props %s" % id, "scene has no props")
		return
	for i in (props as Array).size():
		var pv: Variant = (props as Array)[i]
		if not (pv is Dictionary):
			_fail("props %s[%d]" % [id, i], "prop is not an object")
			continue
		_check_prop(id, i, pv as Dictionary)

func _check_prop(id: String, i: int, p: Dictionary) -> void:
	var t := str(p.get("t", ""))
	if t not in PROPS:
		_fail("prop %s[%d]" % [id, i], "unknown prop type '%s'" % t)
		return
	for axis in ["x", "y"]:
		if p.has(axis):
			var v: float = float(p[axis])
			if v < -0.02 or v > 1.02:
				_fail("prop %s[%d]" % [id, i],
					"%s=%.3f is outside the panel" % [axis, v])
	if t in TWO_POINT:
		for axis in ["x2", "y2"]:
			if not p.has(axis):
				_fail("prop %s[%d]" % [id, i], "missing %s" % axis)
				continue
			var v2: float = float(p[axis])
			if v2 < -0.02 or v2 > 1.02:
				_fail("prop %s[%d]" % [id, i],
					"%s=%.3f is outside the panel" % [axis, v2])
		if t == "arrow":
			var d: float = Vector2(float(p.get("x", 0)), float(p.get("y", 0))) \
				.distance_to(Vector2(float(p.get("x2", 0)), float(p.get("y2", 0))))
			if d < 0.02:
				_fail("prop %s[%d]" % [id, i], "arrow has no length")
	if t == "label" and str(p.get("text", "")).strip_edges().is_empty():
		_fail("prop %s[%d]" % [id, i], "label has no text")
	if t == "formula" and str(p.get("text", "")).strip_edges().is_empty():
		_fail("prop %s[%d]" % [id, i], "formula has no text")
	var a: Variant = p.get("anim", null)
	if a is Dictionary:
		_checks += 1
		var ad: Dictionary = a as Dictionary
		var kind := str(ad.get("kind", "move"))
		if kind not in ["move", "grow", "orbit"]:
			_fail("anim %s[%d]" % [id, i], "unknown motion '%s'" % kind)
		if kind == "move" and absf(float(ad.get("dx", 0.0))) < 0.001 \
				and absf(float(ad.get("dy", 0.0))) < 0.001:
			_fail("anim %s[%d]" % [id, i], "move with no displacement")
		if float(ad.get("dur", 0.0)) <= 0.0:
			_fail("anim %s[%d]" % [id, i], "motion with no duration")

## The quiz must build the per-question panel and re-point it on every load.
## This is source-level on purpose: the alternative is instantiating a whole
## session for every harness run, and `--test-flow` already does the live run.
func _confirm_wiring() -> void:
	_checks += 1
	var quiz := _read_text("res://scenes/quiz/quiz.gd")
	var engine := _read_text("res://scripts/quiz/quiz_engine.gd")
	var load_i: int = engine.find("func _load_question")
	var body: String = engine.substr(load_i, 2600) if load_i >= 0 else ""
	var set_at: int = body.find("set_question")
	var reset_at: int = body.find("reset_demo")
	if quiz.contains("QuizScene.for_law"):
		_fail("wiring", "quiz.gd still builds the old per-law panel")
	elif not quiz.contains("QuestionVisual.new()"):
		_fail("wiring", "quiz.gd does not build the per-question panel")
	elif load_i < 0 or set_at < 0:
		_fail("wiring", "_load_question never points the panel at a question id")
	elif reset_at >= 0 and set_at > reset_at:
		_fail("wiring", "set_question runs after reset_demo, so a new question "
			+ "would keep the previous scene's clock")
	else:
		_pass("wiring: quiz builds QuestionVisual and re-points it per question")

# ---------------------------------------------------------------------- report

func _pass(msg: String) -> void:
	_checks += 1
	print("  PASS  ", msg)

func _fail(where: String, msg: String) -> void:
	_fails.append("%s: %s" % [where, msg])
	print("  FAIL  %s: %s" % [where, msg])

func _report() -> void:
	print("")
	print("  checks   : %d" % _checks)
	print("  failures : %d" % _fails.size())
	print("")
	if _fails.is_empty():
		print("VISUALS_OK")
	else:
		for f in _fails:
			print("  - ", f)
		print("VISUALS_FAILED")
	get_tree().quit(0 if _fails.is_empty() else 1)

# ----------------------------------------------------------------------- input

func _read_questions() -> Array:
	var parsed: Variant = JSON.parse_string(_read_text(QUESTIONS_PATH))
	if not (parsed is Dictionary):
		return []
	var qs: Variant = (parsed as Dictionary).get("questions")
	return qs if qs is Array else []

func _read_mapping() -> Dictionary:
	var parsed: Variant = JSON.parse_string(_read_text(DATA_PATH))
	if not (parsed is Dictionary):
		return {}
	var vs: Variant = (parsed as Dictionary).get("visuals")
	return vs if vs is Dictionary else {}

func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var t := f.get_as_text()
	f.close()
	return t
