class_name PauseMenu
extends Control

## The one in-game PAUSE overlay, shared by every gameplay screen.
##
## Presentation: the same cream board, gold trim and navy ribbon as every other
## dialog in the game. RESUME is the blue primary action; RESTART and SETTINGS
## are cream/gold secondaries; EXIT is red. The simulation stays visible behind
## a dim, so a learner can see what they are about to return to.
##
## The overlay owns its own presentation and nothing else. It never freezes a
## body, stops a timer or pauses the tree - it tells its host:
##
##   opened()  / resume_pressed / restart_pressed / settings_pressed / exit_pressed
##
## and the host decides what "paused" means for its own content. That is what
## lets the three simulations (rigid bodies) and the quiz (a scripted
## demonstration and a question) share one menu without either of them knowing
## about the other.
##
## The settings screen is reached by ROUTING, not by nesting, so it is the same
## Settings every other screen uses. `settings_return` tells it to come back
## here rather than to a law hub, which is what keeps a learner from falling out
## of a run they are in the middle of.

signal opened
signal closed
signal resume_pressed
signal restart_pressed
signal settings_pressed
signal exit_pressed

## Called by the host when the overlay opens / closes, so the host can freeze
## its own simulation. `Callable`, taking one bool: true = paused.
var on_pause_changed: Callable = Callable()
## Extra line under the title, so the learner can see WHICH activity they are
## pausing. Set by the host before `open()`.
var context_line: String = ""
## What the EXIT action says it will do. Empty keeps the shared default, which
## is correct for the labs and for Practice. The official Progress Check sets
## its own because its EXIT returns to Choices, not to Select Laws.
var exit_label: String = ""

var _dim: ColorRect
var _panel: PanelContainer
var _animating: bool = false

func _ready() -> void:
	# ANCHORS *AND OFFSETS*, not anchors alone.
	#
	# `set_anchors_preset(PRESET_FULL_RECT)` recomputes the offsets so the control
	# keeps the rect it already had. Added to a parent that is already laid out,
	# that means a fresh 0x0 overlay is handed offsets of (0, 0, -w, -h) and ends
	# up 0x0 - measured, and the overlay was invisible while reporting
	# `visible == true`. `set_anchors_and_offsets_preset` zeroes the offsets, which
	# is what "fill the parent" actually means, and it does not care what size the
	# parent happened to be at the moment.
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_build()

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

func _build() -> void:
	var k: float = _k()
	var compact: bool = get_viewport_rect().size.y < 420.0

	_dim = Popups.dim_layer(0.82)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var shell := Popups.cream_scaffold(maxf(292.0, 360.0 * k), k)
	_panel = shell[0]
	_panel.custom_minimum_size = Vector2(maxf(292.0, 360.0 * k), 0)
	center.add_child(_panel)
	var vb: VBoxContainer = shell[2]
	vb.add_theme_constant_override("separation",
		int(round((7.0 if compact else 10.0) * k)))

	# The navy ribbon is the title. It carries the pause glyph so the state is
	# legible before a single word is read.
	vb.add_child(Popups.banner(Localization.t("paused"), "navy",
		maxf(0.72, k), "pause"))

	# Which activity is paused. On a 320-px stress frame the four actions and
	# the ribbon matter more than the caption, so it is dropped there rather
	# than allowed to push EXIT off the board.
	if not compact:
		var card := Popups.content_card(k)
		vb.add_child(card)
		var sub := UIKit.label(context_line, maxi(10, int(12 * k)),
			AdventureHud.NAVY, &"extrabold")
		sub.name = "Context"
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_child(sub)
		vb.add_child(_rule(k))

	# RESUME is the primary action and reads first, because it is what almost
	# every press of the pause button actually wants.
	var resume := GameButtons.primary(Localization.t("resume"), k)
	resume.name = "Resume"
	resume.custom_minimum_size = Vector2(0, maxf(40.0, 52.0 * k))
	Popups.with_icon(resume, "play", k)
	resume.pressed.connect(_on_resume)
	vb.add_child(resume)

	var restart := GameButtons.cream(Localization.t("restart"), k)
	restart.name = "Restart"
	restart.custom_minimum_size = Vector2(0, maxf(38.0, 48.0 * k))
	restart.pressed.connect(func() -> void: _fire("restart"))
	vb.add_child(restart)

	var settings := GameButtons.cream(Localization.t("settings"), k)
	settings.name = "Settings"
	settings.custom_minimum_size = Vector2(0, maxf(38.0, 48.0 * k))
	settings.pressed.connect(func() -> void: _fire("settings"))
	vb.add_child(settings)

	# Names where it goes, not where it came from. This button leaves the law
	# flow, and the confirmation says so, so the two cannot drift apart.
	var exit := GameButtons.danger(exit_label if not exit_label.is_empty() \
		else Localization.t("exit_to_law_select"), k)
	exit.name = "Exit"
	exit.custom_minimum_size = Vector2(0, maxf(40.0, 52.0 * k))
	Popups.with_icon(exit, "quit", k)
	exit.pressed.connect(func() -> void: _fire("exit"))
	vb.add_child(exit)

func _rule(k: float) -> Control:
	var r := ColorRect.new()
	r.color = Color(AdventureHud.GOLD, 0.55)
	r.custom_minimum_size = Vector2(0, maxf(1.0, 2.0 * k))
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r

# ------------------------------------------------------------------ open/close

func is_open() -> bool:
	return visible

## Shows the overlay and tells the host to pause.
func open() -> void:
	if visible or _animating:
		return
	_animating = true
	var ctx := _find_context()
	if ctx != null:
		ctx.text = context_line
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_dim.modulate.a = 0.0
	_panel.modulate.a = 0.0
	_panel.scale = Vector2(0.94, 0.94)
	AudioManager.sfx("popup_open")
	# Pause IS an audio event: the bed drops to the ducked level so the menu
	# reads as "the world is on hold", without cutting the music off.
	AudioManager.duck_music(true)
	if on_pause_changed.is_valid():
		on_pause_changed.call(true)
	opened.emit()
	# The dim fades, the panel scales in. Both are on this node, so they stop the
	# instant `close()` hides it - there is nothing left running underneath.
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(_dim, "modulate:a", 1.0, 0.18)
	tw.tween_property(_panel, "modulate:a", 1.0, 0.15)
	tw.tween_property(_panel, "scale", Vector2.ONE, 0.26) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.chain().tween_callback(func() -> void: _animating = false)

## Hides the overlay and tells the host to resume.
func close() -> void:
	if not visible:
		return
	_animating = true
	AudioManager.sfx("popup_close")
	# The bed comes back up under the learner's attention.
	AudioManager.duck_music(false)
	Motion.popup_close(_panel, func() -> void:
		_animating = false
		visible = false
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		if on_pause_changed.is_valid():
			on_pause_changed.call(false)
		closed.emit()
	)
	var tw := create_tween()
	tw.tween_property(_dim, "modulate:a", 0.0, 0.16)

## RESUME, and the Android Back gesture inside gameplay. Returns true when it
## consumed the press, so `Router.handle_back()` can leave it to the pause menu
## instead of walking the learner out of a run.
func handle_back() -> bool:
	if not visible:
		return false
	_on_resume()
	return true

func _on_resume() -> void:
	resume_pressed.emit()
	close()

func _fire(which: String) -> void:
	match which:
		"restart":
			restart_pressed.emit()
		"settings":
			settings_pressed.emit()
		"exit":
			exit_pressed.emit()

func _find_context() -> Label:
	if _panel == null:
		return null
	return _panel.find_child("Context", true, false) as Label
