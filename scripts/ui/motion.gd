class_name Motion
extends RefCounted

## Centralised micro-animation library.
## Every interactive element in Newton's Playground animates through
## these helpers so the whole app shares one motion language.

const T_BUTTON_PRESS := 0.09
const T_BUTTON_RELEASE := 0.16
const T_POPUP := 0.26
const T_CARD := 0.22
const T_SCREEN := 0.30
const T_REWARD := 0.55

static func _kill(node: Node, prop: String) -> void:
	if node.has_meta("tw_" + prop):
		var t: Variant = node.get_meta("tw_" + prop)
		if is_instance_valid(t) and t is Tween:
			(t as Tween).kill()
		node.remove_meta("tw_" + prop)

static func _tween(node: Node, prop: String) -> Tween:
	_kill(node, prop)
	var tw := node.create_tween()
	if not _enabled:
		tw.set_speed_scale(60.0)
	node.set_meta("tw_" + prop, tw)
	return tw

# ---------------------------------------------------------------- buttons

## IDLE -> PRESSED. Squashes down quickly and holds.
static func button_press(btn: Control, amount: float = 0.96) -> void:
	if not _active(btn):
		return
	_ensure_pivot(btn)
	var tw := _tween(btn, "press")
	tw.set_trans(Tween.TRANS_QUAD)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(btn, "scale", Vector2(amount, amount), T_BUTTON_PRESS)

## PRESSED -> IDLE. Overshoots slightly then settles (spring feel).
static func button_release(btn: Control, amount: float = 0.96) -> void:
	if not _active(btn):
		return
	_ensure_pivot(btn)
	var tw := _tween(btn, "press")
	tw.set_trans(Tween.TRANS_ELASTIC)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(btn, "scale", Vector2.ONE, T_BUTTON_RELEASE)

## IDLE -> HOVER. Lifts and brightens slightly.
static func button_hover(btn: Control, amount: float = 1.04) -> void:
	if not _active(btn):
		return
	_ensure_pivot(btn)
	_kill(btn, "hover")
	var tw := _tween(btn, "hover")
	tw.set_trans(Tween.TRANS_QUAD)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(btn, "scale", Vector2(amount, amount), 0.12)

## HOVER -> IDLE.
static func button_unhover(btn: Control, pressed: bool = false) -> void:
	if not _active(btn):
		return
	_ensure_pivot(btn)
	_kill(btn, "hover")
	var tw := _tween(btn, "hover")
	tw.set_trans(Tween.TRANS_QUAD)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(btn, "scale", Vector2.ONE, 0.12)

## Gentle breathing loop for hero CTAs (START, PLAY).
static func idle_pulse(btn: Control, amount: float = 1.035, dur: float = 1.5) -> void:
	if not _active(btn):
		return
	_ensure_pivot(btn)
	_kill(btn, "pulse")
	var tw := btn.create_tween().set_loops()
	tw.set_trans(Tween.TRANS_SINE)
	tw.set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(btn, "scale", Vector2(amount, amount), dur)
	tw.tween_property(btn, "scale", Vector2.ONE, dur)
	btn.set_meta("tw_pulse", tw)

static func stop_pulse(btn: Control) -> void:
	_kill(btn, "pulse")
	if is_instance_valid(btn):
		btn.scale = Vector2.ONE

static func _ensure_pivot(c: Control) -> void:
	if c.pivot_offset == Vector2.ZERO:
		c.pivot_offset = c.size * 0.5

# ---------------------------------------------------------------- cards

## Cards rise slightly on hover.
static func card_hover(card: Control, lift: float = -4.0) -> void:
	if not _active(card):
		return
	_ensure_pivot(card)
	_kill(card, "hover")
	var target := card.position
	card.set_meta("rest_pos", target)
	var tw := _tween(card, "hover")
	tw.set_parallel(true)
	tw.tween_property(card, "position:y", target.y + lift, 0.14).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(card, "scale", Vector2(1.02, 1.02), 0.14).set_trans(Tween.TRANS_QUAD)

static func card_unhover(card: Control) -> void:
	if not _active(card):
		return
	_ensure_pivot(card)
	_kill(card, "hover")
	if card.has_meta("rest_pos"):
		var rest: Vector2 = card.get_meta("rest_pos")
		var tw := _tween(card, "hover")
		tw.set_parallel(true)
		tw.tween_property(card, "position:y", rest.y, 0.14).set_trans(Tween.TRANS_QUAD)
		tw.tween_property(card, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_QUAD)

## Selection feedback: quick squash then a soft glow pulse.
static func card_select(card: Control) -> void:
	if not _active(card):
		return
	_ensure_pivot(card)
	var tw := _tween(card, "select")
	tw.tween_property(card, "scale", Vector2(0.95, 0.95), 0.08).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(card, "scale", Vector2(1.06, 1.06), 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(card, "scale", Vector2.ONE, 0.10)

## Staggered entrance for lists/grids.
static func card_enter(card: Control, delay: float = 0.0) -> void:
	if not _active(card):
		return
	_ensure_pivot(card)
	card.modulate.a = 0.0
	card.scale = Vector2(0.94, 0.94)
	var tw := _tween(card, "enter")
	tw.set_parallel(true)
	if delay > 0.0:
		tw.tween_property(card, "modulate:a", 1.0, T_CARD).set_delay(delay)
		tw.tween_property(card, "scale", Vector2.ONE, T_CARD).set_delay(delay).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	else:
		tw.tween_property(card, "modulate:a", 1.0, T_CARD)
		tw.tween_property(card, "scale", Vector2.ONE, T_CARD).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

# ---------------------------------------------------------------- popups

static func popup_open(panel: Control) -> void:
	if not is_instance_valid(panel):
		return
	# A popup is usually built before it is added to the tree, so the animation
	# has to wait for it to actually enter. Without this the panel stays at
	# modulate.a == 0 and the popup renders as an invisible dim overlay.
	if not panel.is_inside_tree():
		var cb := _popup_open_deferred.bind(panel)
		panel.tree_entered.connect(cb, CONNECT_ONE_SHOT)
		return
	if not _active(panel):
		return
	panel.pivot_offset = panel.size * 0.5
	panel.scale = Vector2(0.90, 0.90)
	panel.modulate.a = 0.0
	var tw := _tween(panel, "popup")
	tw.set_parallel(true)
	tw.tween_property(panel, "scale", Vector2.ONE, T_POPUP).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(panel, "modulate:a", 1.0, T_POPUP * 0.8)

static func _popup_open_deferred(panel: Control) -> void:
	if is_instance_valid(panel) and panel.is_inside_tree():
		popup_open(panel)

static func popup_close(panel: Control, on_done: Callable = Callable()) -> void:
	if not is_instance_valid(panel) or not _active(panel):
		if on_done.is_valid():
			on_done.call()
		return
	panel.pivot_offset = panel.size * 0.5
	var tw := _tween(panel, "popup")
	tw.set_parallel(true)
	tw.tween_property(panel, "scale", Vector2(0.93, 0.93), 0.16).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(panel, "modulate:a", 0.0, 0.16)
	if on_done.is_valid():
		tw.chain().tween_callback(on_done)

# ---------------------------------------------------------------- screens

static func screen_enter(node: Control, dir: Vector2 = Vector2(0, 18), dur: float = T_SCREEN) -> void:
	if not _active(node):
		return
	node.modulate.a = 0.0
	node.position += dir
	var rest: Vector2 = node.position - dir
	var tw := _tween(node, "screen")
	tw.set_parallel(true)
	tw.tween_property(node, "modulate:a", 1.0, dur)
	tw.tween_property(node, "position", rest, dur).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

static func screen_scale_in(node: Control, dur: float = 0.34) -> void:
	if not _active(node):
		return
	node.pivot_offset = node.size * 0.5
	node.modulate.a = 0.0
	node.scale = Vector2(0.96, 0.96)
	var tw := _tween(node, "screen")
	tw.set_parallel(true)
	tw.tween_property(node, "modulate:a", 1.0, dur)
	tw.tween_property(node, "scale", Vector2.ONE, dur).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

# ---------------------------------------------------------------- rewards

## Scales and fades a control in. Used for guided content reveals, where the
## text must be left alone (reward_pop() rewrites label text with "+N XP").
static func reveal_in(node: Control, delay: float = 0.0, from_scale: float = 0.90) -> void:
	if node == null or not is_instance_valid(node) or not _active(node):
		return
	node.pivot_offset = node.size * 0.5
	node.scale = Vector2(from_scale, from_scale)
	node.modulate.a = 0.0
	var tw := _tween(node, "reveal")
	tw.set_parallel(true)
	tw.tween_property(node, "modulate:a", 1.0, 0.22).set_delay(delay)
	tw.tween_property(node, "scale", Vector2.ONE, 0.30).set_delay(delay) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

## "+10 XP" rises and fades.
static func reward_pop(label: Label, amount: int) -> void:
	if not _active(label):
		return
	label.text = "+%d XP" % amount
	label.modulate.a = 1.0
	label.scale = Vector2(1.0, 1.0)
	label.pivot_offset = label.size * 0.5
	var tw := _tween(label, "reward")
	tw.set_parallel(true)
	tw.tween_property(label, "position:y", label.position.y - 52, 0.72).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(label, "modulate:a", 0.0, 0.72).set_delay(0.22)
	tw.tween_property(label, "scale", Vector2(1.16, 1.16), 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

## Counts an integer label up from a -> b.
static func xp_count(label: Label, from_v: int, to_v: int, dur: float = 0.6,
		suffix: String = "") -> void:
	if not _active(label) or from_v == to_v:
		if is_instance_valid(label):
			label.text = str(to_v) + suffix
		return
	var tw := _tween(label, "count")
	tw.set_trans(Tween.TRANS_CUBIC)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_method(func(v: float) -> void:
		if is_instance_valid(label):
			label.text = str(int(round(v))) + suffix
	, float(from_v), float(to_v), dur)

static func badge_unlock_bounce(icon: Control) -> void:
	if not _active(icon):
		return
	icon.pivot_offset = icon.size * 0.5
	icon.scale = Vector2(0.3, 0.3)
	icon.rotation = -0.35
	var tw := _tween(icon, "badge")
	tw.set_parallel(true)
	tw.tween_property(icon, "scale", Vector2(1.12, 1.12), 0.34).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(icon, "rotation", 0.0, 0.34).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.chain().tween_property(icon, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_SINE)

static func shake(node: Control, strength: float = 8.0, dur: float = 0.30) -> void:
	if not _active(node):
		return
	var base: Vector2 = node.position
	var tw := _tween(node, "shake")
	for i in 5:
		var off := strength * (1.0 - float(i) / 5.0)
		var dir := 1.0 if i % 2 == 0 else -1.0
		tw.tween_property(node, "position:x", base.x + off * dir, dur / 5.0).set_trans(Tween.TRANS_SINE)
	tw.tween_property(node, "position:x", base.x, dur / 5.0).set_trans(Tween.TRANS_SINE)

# ---------------------------------------------------------------- ambient

## A gentle, infinite float for a small decorative node.
##
## Used only for the physics motes, which are tiny Control children of the
## decoration layer - never for anything inside a container, because a
## container owns its children's positions and would overwrite the tween.
##
## Returns null when there is nothing to animate: the Animations switch is off,
## the quality preset is LOW, or the node is not on screen. Nothing else in the
## app has to know about that rule.
static func float_loop(node: Control, amp: float = 5.0, dur: float = 2.6,
		delay: float = 0.0) -> Tween:
	if not _active(node) or not enabled() or not Quality.ambient_enabled:
		return null
	_kill(node, "float")
	var base: Vector2 = node.position
	var tw := node.create_tween().set_loops()
	tw.set_trans(Tween.TRANS_SINE)
	tw.set_ease(Tween.EASE_IN_OUT)
	if delay > 0.0:
		tw.tween_interval(delay)
	tw.tween_property(node, "position:y", base.y - amp, dur)
	tw.tween_property(node, "position:y", base.y, dur)
	node.set_meta("tw_float", tw)
	return tw

# ---------------------------------------------------------------- toast

static func toast_in(node: Control, from_top: bool = true) -> void:
	if not _active(node):
		return
	var dir := -1.0 if from_top else 1.0
	var target := node.position
	node.position = target + Vector2(0, -90.0 * dir)
	node.modulate.a = 0.0
	var tw := _tween(node, "toast")
	tw.set_parallel(true)
	tw.tween_property(node, "position", target, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(node, "modulate:a", 1.0, 0.22)

static func toast_out(node: Control, on_done: Callable = Callable()) -> void:
	if not _active(node):
		if on_done.is_valid():
			on_done.call()
		return
	var tw := _tween(node, "toast")
	tw.tween_property(node, "modulate:a", 0.0, 0.2)
	tw.tween_property(node, "position:y", node.position.y - 60.0, 0.2).set_trans(Tween.TRANS_QUAD)
	if on_done.is_valid():
		tw.tween_callback(on_done)

# ---------------------------------------------------------------- quiz

static func answer_correct(btn: Control) -> void:
	if not _active(btn):
		return
	_ensure_pivot(btn)
	var tw := _tween(btn, "answer")
	tw.tween_property(btn, "scale", Vector2(1.04, 1.04), 0.14).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(btn, "scale", Vector2.ONE, 0.12).set_trans(Tween.TRANS_SINE)

static func answer_wrong(btn: Control) -> void:
	if not _active(btn):
		return
	_ensure_pivot(btn)
	var base: Vector2 = btn.position
	var tw := _tween(btn, "answer")
	tw.tween_property(btn, "position:x", base.x + 7.0, 0.055).set_trans(Tween.TRANS_SINE)
	tw.tween_property(btn, "position:x", base.x - 6.0, 0.055).set_trans(Tween.TRANS_SINE)
	tw.tween_property(btn, "position:x", base.x + 4.0, 0.055).set_trans(Tween.TRANS_SINE)
	tw.tween_property(btn, "position:x", base.x, 0.055).set_trans(Tween.TRANS_SINE)

# ---------------------------------------------------------------- helpers

## Global kill switch so the player can turn animation off.
## When off, helpers still run but complete instantly.
static var _enabled: bool = true

static func set_enabled(on: bool) -> void:
	_enabled = on

static func enabled() -> bool:
	return _enabled

static func _active(c: Control) -> bool:
	return is_instance_valid(c) and c.is_inside_tree() and c.is_visible_in_tree()

## Installs hover/press/release feedback driven by both mouse and touch.
static func make_interactive(btn: Button, press_scale: float = 0.96, hover_scale: float = 1.035) -> void:
	if not is_instance_valid(btn):
		return
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_entered.connect(func() -> void: Motion.button_hover(btn, hover_scale))
	btn.mouse_exited.connect(func() -> void: Motion.button_unhover(btn))
	btn.button_down.connect(func() -> void: Motion.button_press(btn, press_scale))
	btn.button_up.connect(func() -> void: Motion.button_release(btn, press_scale))
