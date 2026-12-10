class_name QuestionVisualData
extends RefCounted

## Question id -> illustration scene.
##
## =========================================================================
## ONE MAPPING FILE, ONE PLACE TO CHECK IT
## =========================================================================
##
## `data/question_visuals.json` holds a scene description for every official
## Progress Check question. Keeping it as data (rather than 150 Control
## subclasses) means the completeness check is a dictionary lookup, the scenes
## share one drawing language, and a future question can be illustrated without
## touching any drawing code.
##
## Each entry is a `PhysicsVisual` spec:
##   env      background: road / grass / court / ice / market / classroom /
##            lab / space / sky / water / slope / indoor
##   tag      short topic chip, top-left (optional)
##   caption  neutral description of the SETUP along the bottom (optional)
##   props    objects, force arrows and labels, drawn back to front
##
## A caption must not give the answer away. It names what is in the picture -
## "Bus starting from rest" - never the physics conclusion, because the same
## caption is on screen before the learner has answered.

const DATA_PATH := "res://data/question_visuals.json"

static var _mapping: Dictionary = {}
static var _loaded: bool = false

## Reads the mapping once. Subsequent calls are a dictionary hit.
static func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	_mapping = {}
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		push_error("QuestionVisualData: cannot read %s" % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		push_error("QuestionVisualData: %s is not a JSON object" % DATA_PATH)
		return
	var visuals: Variant = (parsed as Dictionary).get("visuals", {})
	if visuals is Dictionary:
		_mapping = (visuals as Dictionary).duplicate(true)

## Every mapped scene, keyed by question id.
static func all() -> Dictionary:
	_ensure()
	return _mapping

## The scene for `id`.
##
## A missing id returns a neutral card naming the question id rather than a
## picture belonging to another question. The official 150 are all mapped and
## the verify harness enforces that, so this is a visible failure mode, not a
## disguised one.
static func for_id(id: String) -> Dictionary:
	_ensure()
	var v: Variant = _mapping.get(id, null)
	if v is Dictionary:
		var d: Dictionary = (v as Dictionary).duplicate(true)
		if not d.has("env"):
			d["env"] = "grass"
		if not d.has("props"):
			d["props"] = []
		return d
	return {
		"env": "classroom",
		"tag": "SESSION %d" % _session_of(id),
		"caption": "Illustration missing for this question",
		"props": [
			{"t": "label", "x": 0.5, "y": 0.52, "text": id.to_upper(),
				"size": 0.10, "c": "navy"},
			{"t": "label", "x": 0.5, "y": 0.62, "text": "no visual mapped",
				"size": 0.05, "c": "gray"},
		],
	}

static func has(id: String) -> bool:
	_ensure()
	return _mapping.has(id)

static func count() -> int:
	_ensure()
	return _mapping.size()

## Drops the cache. Only a test or a hot-reload needs this.
static func reload() -> void:
	_loaded = false
	_mapping = {}
	_ensure()

static func _session_of(id: String) -> int:
	var s: String = id
	if s.begins_with("s"):
		s = s.substr(1)
	var cut: int = s.find("q")
	if cut > 0:
		return int(s.substr(0, cut))
	return 0
