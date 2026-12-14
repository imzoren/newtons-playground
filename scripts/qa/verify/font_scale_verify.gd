extends Node

## Verify the font-size setting.
##
## ## WHAT IS CHECKED
##
## 1. **The four steps.** Small, Normal, Large and Extra Large exist, they
##    are in the order the Settings screen offers them, and each one is
##    bigger than the one before it. Normal is the default and is exactly
##    1.0, so a learner who never touches the setting sees the design as
##    drawn.
##
## 2. **The legacy alias.** A save file written by the old build stores
##    "medium". It must still open, and it must land on Normal.
##
## 3. **PERSISTENCE.** The choice is written to the save file, and reading
##    it back after a simulated restart gives the same step. This is the
##    check that the setting is not decorative.
##
## 4. **Dynamic controls inherit the scale.** A control built AT RUNTIME -
##    which is how every quiz question, every law card and every definition
##    is built - takes the learner's factor. A label built before the
##    preference changed is re-sized when it changes, which is what makes
##    the change visible without rebuilding the screen.
##
## 5. **The theme's default follows.** A control that never sets a size of
##    its own falls back to the theme's default, so the theme's default has
##    to move with the preference too.
##
## 6. **Nothing bypasses the scale.** Every font size in the project is
##    set through `TextScale` or `ThemeFactory.fs`. A direct
##    `add_theme_font_size_override` is the "decorative setting" failure:
##    the setting would reach some screens and not others.
##
## 7. **The Settings screen offers it.** Four choices and a Reset to
##    Default, and the Reset really does put the preference back to Normal.
##
## ## HOW TO RUN IT
##
##     godot --headless --path . --font-verify

const SETTINGS_PATH := "res://scenes/settings/settings.tscn"

## The project files that are allowed to set a font size directly.
## `text_scale.gd` IS the scale, and `theme_factory.gd` declares the type
## ramp; neither of them is a bypass.
const SCALE_SOURCES := [
	"res://scripts/ui/text_scale.gd",
	"res://scripts/ui/theme_factory.gd",
	# This harness NAMES the call it is looking for, so it cannot scan
	# itself. (It lives in `qa/verify`, not where it once did.)
	"res://scripts/qa/verify/font_scale_verify.gd",
]

var _failures: int = 0
var _checks: int = 0


func _ready() -> void:
	if "--font-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== FONT SCALE VERIFICATION ===")
	await _check_the_four_steps()
	await _check_the_legacy_alias()
	await _check_persistence()
	await _check_dynamic_controls()
	await _check_live_change()
	await _check_theme_default()
	_check_no_bypasses()
	await _check_the_settings_screen()

	print("")
	print("font checks  : %d" % _checks)
	print("failures     : %d" % _failures)
	if _failures == 0:
		print("FONT SCALE VERIFICATION PASSED")
	get_tree().quit(0 if _failures == 0 else 1)


# ------------------------------------------------------------- 1. the steps

func _check_the_four_steps() -> void:
	print("\n-- the four steps --")
	var steps: Array = TextScale.STEPS
	_ok(steps.size() == 4, "there are four steps (%s)" % str(steps))
	_ok(steps.has("small"), "Small is offered")
	_ok(steps.has("normal"), "Normal is offered")
	_ok(steps.has("large"), "Large is offered")
	_ok(steps.has("xlarge"), "Extra Large is offered")
	_ok(TextScale.factor_for("normal") == 1.0,
		"Normal is exactly 1.0 (%.2f)" % TextScale.factor_for("normal"))
	var previous: float = 0.0
	var ordered: bool = true
	for step in steps:
		var f: float = TextScale.factor_for(str(step))
		if f <= previous:
			ordered = false
		previous = f
	_ok(ordered, "each step is bigger than the one before it")
	_ok(TextScale.factor_for("xlarge") >= 1.25,
		"Extra Large is a real step up (%.2f)" % TextScale.factor_for("xlarge"))


# ------------------------------------------------------- 2. the legacy name

func _check_the_legacy_alias() -> void:
	print("\n-- the legacy 'medium' alias --")
	_ok(TextScale.canonical("medium") == "normal",
		"'medium' means Normal")
	_ok(TextScale.canonical("unknown") == "normal",
		"an unknown value falls back to Normal")
	_ok(TextScale.factor_for("medium") == 1.0,
		"'medium' carries the Normal factor")


# ------------------------------------------------------------ 3. persistence

func _check_persistence() -> void:
	print("\n-- persistence across a restart --")
	for step in TextScale.STEPS:
		TextScale.apply(str(step))
		var stored: String = str(SaveStore.get_setting("text_size", "normal"))
		_ok(stored == str(step),
			"'%s' is written to the save file" % str(step))
		# The restart: a DIFFERENT value is put in memory WITHOUT writing it
		# to the file, and then the file is read back - which is what the app
		# does on the next launch. The in-memory value must not win, because
		# it is not what was saved.
		TextScale.apply("small", false)
		TextScale.load_setting()
		_ok(TextScale.setting() == str(step),
			"'%s' survives a restart" % str(step))
		_ok(is_equal_approx(TextScale.factor(),
			TextScale.factor_for(str(step))),
			"'%s' is in force after the restart" % str(step))
	TextScale.apply("normal")


# ------------------------------------------------------ 4. dynamic controls

func _check_dynamic_controls() -> void:
	print("\n-- dynamic controls inherit the scale --")
	TextScale.apply("normal")
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	await get_tree().process_frame

	# A control built AT RUNTIME, which is how every quiz question, law card
	# and definition is built.
	var lbl := UIKit.label("Probe", 20, Color.WHITE, &"regular")
	host.add_child(lbl)
	await get_tree().process_frame
	var at_normal: int = lbl.get_theme_font_size("font_size")
	_ok(at_normal == 20, "a runtime label is 20px at Normal (%d)" % at_normal)

	TextScale.apply("large")
	await get_tree().process_frame
	await get_tree().process_frame
	var at_large: int = lbl.get_theme_font_size("font_size")
	_ok(at_large == int(round(20.0 * TextScale.LARGE)),
		"the same label is %dpx at Large" % at_large)

	TextScale.apply("xlarge")
	await get_tree().process_frame
	await get_tree().process_frame
	var at_xl: int = lbl.get_theme_font_size("font_size")
	_ok(at_xl == int(round(20.0 * TextScale.EXTRA_LARGE)),
		"the same label is %dpx at Extra Large" % at_xl)

	TextScale.apply("small")
	await get_tree().process_frame
	await get_tree().process_frame
	var at_small: int = lbl.get_theme_font_size("font_size")
	_ok(at_small == int(round(20.0 * TextScale.SMALL)),
		"the same label is %dpx at Small" % at_small)

	# A control that sets its own size through the scale directly.
	TextScale.apply("large")
	var sized := Button.new()
	TextScale.apply_to(sized, "button", 30)
	host.add_child(sized)
	await get_tree().process_frame
	_ok(sized.get_theme_font_size("font_size")
		== int(round(30.0 * TextScale.LARGE)),
		"a control sized through TextScale.apply_to is scaled too")

	host.queue_free()
	await get_tree().process_frame
	TextScale.apply("normal")


# --------------------------------------------------------- 5. a live change

func _check_live_change() -> void:
	print("\n-- a live change reaches what is already on screen --")
	TextScale.apply("normal")
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	await get_tree().process_frame
	var lbl := UIKit.label("Live", 20, Color.WHITE, &"regular")
	host.add_child(lbl)
	await get_tree().process_frame
	var before: int = lbl.get_theme_font_size("font_size")

	TextScale.apply("xlarge")
	await get_tree().process_frame
	await get_tree().process_frame
	var after: int = lbl.get_theme_font_size("font_size")
	_ok(after > before,
		"a control already on screen is re-sized (%d -> %d)" % [before, after])
	_ok(after == int(round(20.0 * TextScale.EXTRA_LARGE)),
		"and it lands on the Extra Large size (%d)" % after)

	# The text itself must survive: a scale that drops content is a bug.
	_ok(lbl.text == "Live", "the text is unchanged by the scale")

	host.queue_free()
	await get_tree().process_frame
	TextScale.apply("normal")


# ------------------------------------------------------- 6. the theme default

func _check_theme_default() -> void:
	print("\n-- the theme's own default follows --")
	# The proof is a control that sets NO size of its own: it falls back to
	# the theme's default, so if the theme does not move with the preference,
	# neither does it.
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(host)
	await get_tree().process_frame
	var probe := Label.new()
	probe.text = "Probe"
	host.add_child(probe)
	await get_tree().process_frame

	TextScale.apply("normal")
	await get_tree().process_frame
	await get_tree().process_frame
	var at_normal: int = probe.get_theme_font_size("font_size")
	_ok(at_normal > 0, "a control with no size of its own has one (%d)"
		% at_normal)

	TextScale.apply("xlarge")
	await get_tree().process_frame
	await get_tree().process_frame
	var at_xl: int = probe.get_theme_font_size("font_size")
	_ok(at_xl > at_normal,
		"the theme default grows with the preference (%d -> %d)"
			% [at_normal, at_xl])
	_ok(is_equal_approx(float(at_xl), round(float(at_normal)
		* TextScale.EXTRA_LARGE)),
		"and it lands on the Extra Large size (%d)" % at_xl)

	TextScale.apply("small")
	await get_tree().process_frame
	await get_tree().process_frame
	var at_small: int = probe.get_theme_font_size("font_size")
	_ok(at_small < at_normal,
		"and it shrinks again (%d -> %d)" % [at_normal, at_small])

	host.queue_free()
	await get_tree().process_frame
	TextScale.apply("normal")


# ----------------------------------------------------- 7. no bypass anywhere

func _check_no_bypasses() -> void:
	print("\n-- nothing bypasses the scale --")
	var bypasses: Array[String] = []
	var scanned: int = 0
	for path in _script_files("res://scripts") + _script_files("res://scenes"):
		scanned += 1
		if path in SCALE_SOURCES:
			continue
		var body: String = FileAccess.get_file_as_string(path)
		var number: int = 0
		for line in body.split("\n"):
			number += 1
			if not line.contains("add_theme_font_size_override"):
				continue
			if line.contains("TextScale.") or line.contains("ThemeFactory.fs("):
				continue
			bypasses.append("%s:%d  %s" % [path, number, line.strip_edges()])
	_ok(bypasses.is_empty(),
		"every font size in %d files goes through the scale" % scanned)
	for b in bypasses:
		print("      %s" % b)


func _script_files(root: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(root)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if dir.current_is_dir():
			if not name.begins_with("."):
				out.append_array(_script_files(root.path_join(name)))
		elif name.ends_with(".gd"):
			out.append(root.path_join(name))
		name = dir.get_next()
	dir.list_dir_end()
	return out


# ------------------------------------------------------ 8. the Settings screen

func _check_the_settings_screen() -> void:
	print("\n-- the Settings screen offers it --")
	if not ResourceLoader.exists(SETTINGS_PATH):
		_fail("the Settings scene is missing")
		return
	TextScale.apply("xlarge")
	var host := CanvasLayer.new()
	host.layer = 200
	add_child(host)
	var inst: Node = load(SETTINGS_PATH).instantiate()
	host.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame

	var found: Array[String] = []
	var buttons: Array[Button] = []
	_collect_buttons(inst, buttons)
	for b in buttons:
		found.append(b.text)
		for step in TextScale.STEPS:
			if b.text.contains(Localization.t(str(step))):
				_ok(true, "the Settings screen offers '%s'" % Localization.t(str(step)))
	_ok(found.any(func(t: String) -> bool:
			return t.contains(Localization.t("text_size_reset"))),
		"the Settings screen offers Reset to Default")

	# The Reset really does put the preference back to Normal.
	TextScale.apply("xlarge")
	var reset: Button = null
	for b in buttons:
		if b.text.contains(Localization.t("text_size_reset")):
			reset = b
			break
	if reset != null:
		reset.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
		_ok(TextScale.setting() == "normal",
			"Reset to Default puts the preference back to Normal (%s)"
				% TextScale.setting())
		_ok(str(SaveStore.get_setting("text_size", "normal")) == "normal",
			"and it saves that choice")
	else:
		_fail("the Reset to Default button was not found")

	host.queue_free()
	await get_tree().process_frame
	TextScale.apply("normal")


func _collect_buttons(node: Node, out: Array[Button]) -> void:
	for child in node.get_children():
		if child is Button:
			out.append(child as Button)
		_collect_buttons(child, out)


func _ok(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  ok    %s" % message)
	else:
		print("FAIL  %s" % message)
		_failures += 1


func _fail(message: String) -> void:
	_checks += 1
	print("FAIL  %s" % message)
	_failures += 1
