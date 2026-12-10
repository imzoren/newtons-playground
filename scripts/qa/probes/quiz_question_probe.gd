extends Node

## Development-only probe for the "blank question text on Android" report.
##
## Prints the real question label text and the size of every link in its
## chain (question label -> question card -> panel -> left -> answers) at
## each phone viewport, plus the measurements for the session's longest
## question, so the report says why the text is not on screen rather than
## guessing.
##
##   godot --path <project> --headless --quiz-question-probe

const QUIZ_PATH := "res://scenes/quiz/quiz.tscn"
const SESSION := 1

## Portrait frames the devices report (360x800, 360x780, 390x844, 412x915,
## 432x960 - the size list from the report).
var PORTRAIT := [Vector2i(360, 800), Vector2i(360, 780),
	Vector2i(390, 844), Vector2i(412, 915), Vector2i(432, 960)]
## The same sizes in landscape: the app renders into the axis that has room.
var LANDSCAPE := [Vector2i(800, 360), Vector2i(780, 360),
	Vector2i(844, 390), Vector2i(915, 412), Vector2i(960, 432)]

var _inst: Node = null
var _host: Node = null
var _started := false
var _fails := 0

func _save_screen(tag: String) -> void:
	var vt := get_tree().root.get_texture() as ViewportTexture
	if vt == null or not vt.has_method("get_image"):
		return
	var img := vt.get_image()
	if img == null:
		return
	var parts := tag.split("x", false)
	var dir := "Z:\\Projects\\physics_learning_appthisisit\\screenshots\\_quiz_probe"
	var d := DirAccess.open(dir)
	if d != null:
		d.make_dir_recursive(dir)
	img.save_png("%s/quiz_%s.png" % [dir, tag])

func _ready() -> void:
	if "--quiz-question-probe" not in OS.get_cmdline_args():
		set_process(false)
		return
	set_process(true)

func _process(_d: float) -> void:
	if _started:
		return
	_started = true
	_run()

func _run() -> void:
	print("\n=== QUIZ QUESTION VISIBILITY PROBE ===")
	SaveStore.begin_isolated()
	ProfileStore.begin_isolated()
	GameState.begin_isolated()
	var saved_law := GameState.current_law
	var saved_session := GameState.current_session
	GameState.set_current_law("first")
	GameState.set_current_session(SESSION)
	if not GameState.is_discussion_complete(SESSION):
		GameState.mark_discussion(SESSION)

	print("[q1] question 1 of the session, at every viewport:")
	for size_i in PORTRAIT.duplicate() + LANDSCAPE.duplicate():
		var size := Vector2(size_i)
		_open_quiz(size)
		_measure(str(size))
		if size == Vector2(Vector2i(360, 800)):
			_chain_dump()
		_close()

	print("[desktop] question 1 at 1280x720 for comparison:")
	_open_quiz(Vector2(1280, 720))
	_measure("desktop")
	_close()

	print("[longest] session %d questions, at 360x800:" % SESSION)
	_open_quiz(Vector2(Vector2i(360, 800)))
	await _measure_all()
	_close()

	GameState.set_current_law(saved_law)
	GameState.set_current_session(saved_session)
	_set_viewport(Vector2(1280, 720))
	print("=== QUIZ QUESTION VISIBILITY PROBE DONE: %d failures ===" % _fails)
	get_tree().quit(0)

func _set_viewport(v: Vector2) -> void:
	DisplayServer.window_set_size(v)
	get_tree().root.size = v
	get_tree().root.content_scale_size = v

func _open_quiz(size: Vector2) -> void:
	_set_viewport(size)
	_host = CanvasLayer.new()
	_host.layer = 200
	get_tree().root.add_child(_host)
	_inst = load(QUIZ_PATH).instantiate()
	_host.add_child(_inst)
	for _i in 6:
		await get_tree().process_frame
	await get_tree().create_timer(0.4).timeout

func _close() -> void:
	if _host != null and is_instance_valid(_host):
		_host.queue_free()
	_host = null
	_inst = null
	await get_tree().process_frame

func _clip(text: String, n: int = 48) -> String:
	var out := text.substr(0, n)
	return out.replace("\n", "\\n").replace("\r", "")

func _measure(tag: String) -> void:
	var inst: Node = _inst
	var label: Label = inst.get("_question_label")
	var card: Control = inst.get("_question_card")
	var left := card.get_parent() as Control
	var panel := left.get_parent() as Control
	var root_vbox := panel.get_parent() as Control
	var host := root_vbox.get_parent() as Control
	var answers_vb := inst.get("_answers_ref") as Control
	var scroll := answers_vb.get_parent() as Control
	var qrow := label.get_parent() as Control
	var say: Control = inst.get("_say_control")
	var tiles: Array[Button] = inst.get("_answer_buttons")
	var counter: Label = inst.get("_counter_label")
	var shown: Dictionary = inst.get("_shown")
	var font := label.get_theme_font("font")
	var fs: int = label.get_theme_font_size("font_size")
	var natural := -1.0
	if font != null:
		natural = font.get_string_size(label.text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var lines := -1
	for pl in label.get_property_list():
		if str(pl.get("name", "")) == "line_count":
			lines = label.line_count
			break
	print("  flags: EXPAND_FILL=%d SHRINK_CENTER=%d SHRINK_BEGIN=%d SHRINK_END=%d EXPAND=%d FILL=%d"
		% [Control.SIZE_EXPAND_FILL, Control.SIZE_SHRINK_CENTER,
			Control.SIZE_SHRINK_BEGIN, Control.SIZE_SHRINK_END,
			Control.SIZE_EXPAND, Control.SIZE_FILL])
	print("  [%s] view=%s k=%.2f question=%d" % [tag,
		DisplayServer.window_get_size(), inst._k(), inst._current + 1])
	print("    text  : '%s' (len %d, natural_w %.0f, lines %d, font_null %s)"
		% [_clip(label.text), label.text.length(), natural, lines, font == null])
	print("    shown : id=%s q_len=%d answers=%d" % [shown.get("id", ""),
		str(shown.get("q", "")).length(), shown.get("answers", []).size()])
	print("    label : size=%s global=%s visible=%s mod=%.2f clip=%s overrun=%d fs=%d"
		% [label.size, label.get_global_rect(), label.visible, label.modulate.a,
			label.clip_text, label.text_overrun_behavior, fs])
	print("    chain : card=%s mod=%.2f | left=%s | panel=%s"
		% [card.size, card.modulate.a, left.size, panel.size])
	print("    chain2: content=%s hf=%d vf=%d | rootvbox=%s hf=%d vf=%d parent=%s parent_size=%s custmin=%s | left=%s hf=%d vf=%d"
		% [root_vbox.size, root_vbox.size_flags_horizontal,
			root_vbox.size_flags_vertical, host.size,
			host.size_flags_horizontal, host.size_flags_vertical,
			host.get_parent().get_class(), host.get_parent().size,
			host.custom_minimum_size, left.size, left.size_flags_horizontal,
			left.size_flags_vertical])
	print("    answers_vb=%s scroll=%s" % [answers_vb.size, scroll.size])
	print("    flags: panel hf=%d vf=%d | card hf=%d vf=%d | qrow hf=%d vf=%d | label hf=%d vf=%d | say hf=%d vf=%d"
		% [panel.size_flags_horizontal, panel.size_flags_vertical,
			card.size_flags_horizontal, card.size_flags_vertical,
			qrow.size_flags_horizontal, qrow.size_flags_vertical,
			label.size_flags_horizontal, label.size_flags_vertical,
			say.size_flags_horizontal, say.size_flags_vertical])
	print("    qrow  : size=%s, say=%s, card_is_left_child0=%s"
		% [qrow.size, say.size, left.get_child_count() > 0
			and left.get_child(0) == card])
	if tiles.size() > 0:
		print("    tile0 : size=%s visible=%s" % [tiles[0].size, tiles[0].visible])
	print("    counter: '%s' label=%s" % [counter.text, counter.size])
	var hud: Control = inst.get("_hud_band")
	if hud != null and is_instance_valid(hud):
		var pause := hud.find_child("PauseButton", true, false) as Control
		print("    HUD   : band=%s min=%s | pause=%s right=%.1f"
			% [hud.size, hud.get_combined_minimum_size(), pause.size,
				pause.get_global_rect().end.x])
	# Verdict: the question label must be wide and tall enough to read, and
	# the text non-empty.
	var verdict := "FAIL"
	if label.text.length() > 0 and label.size.x >= 150.0 and label.size.y >= 20.0 \
			and card.size.x >= 100.0 and card.size.y >= 30.0:
		verdict = "PASS"
	if verdict == "FAIL":
		_fails += 1
	print("    VERDICT[%s] label_w=%.0f label_h=%.0f card=%s question='%s'..."
		% [verdict, label.size.x, label.size.y, card.size, _clip(label.text, 30)])
	_save_screen(tag)

func _chain_dump() -> void:
	var inst: Node = _inst
	var label: Label = inst.get("_question_label")
	var card: Control = inst.get("_question_card")
	var left := card.get_parent() as Control
	print("    say     : size=%s min=%s hf=%d vf=%d custmin=%s"
		% [(inst.get("_say_control") as Control).size,
			(inst.get("_say_control") as Control).get_minimum_size(),
			(inst.get("_say_control") as Control).size_flags_horizontal,
			(inst.get("_say_control") as Control).size_flags_vertical,
			(inst.get("_say_control") as Control).custom_minimum_size])
	print("    label   : size=%s min=%s hf=%d vf=%d custmin=%s autowrap=%d clip=%s"
		% [label.size, label.get_minimum_size(), label.size_flags_horizontal,
			label.size_flags_vertical, label.custom_minimum_size,
			label.autowrap_mode, label.clip_text])
	print("    card    : size=%s min=%s global=%s"
		% [card.size, card.get_minimum_size(), card.get_global_rect()])
	print("    left    : size=%s min=%s global=%s children=%d"
		% [left.size, left.get_minimum_size(), left.get_global_rect(),
			left.get_child_count()])

func _measure_all() -> void:
	var inst: Node = _inst
	var total: int = inst._total
	var worst_h := 999.0
	var worst_w := 0.0
	var worst_q := ""
	var longest_q := ""
	for i in total:
		inst._current = i
		inst._load_question()
		await get_tree().process_frame
		var label: Label = inst.get("_question_label")
		if label.size.y < worst_h:
			worst_h = label.size.y
			worst_w = label.size.x
			worst_q = "q%d" % (i + 1)
		if label.text.length() > longest_q.length():
			longest_q = label.text
	print("  all-questions summary: min label_h=%.0f (at %s), min label_w=%.0f"
		% [worst_h, worst_q, worst_w])
	print("  longest question: len=%d text='%s' label=%s"
		% [longest_q.length(), _clip(longest_q, 70),
			inst.get("_question_label").size])
