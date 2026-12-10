class_name AnimationManager
extends RefCounted

static func press_feedback(control: Control, scale_down: float = 0.94) -> void:
	var tw := control.create_tween()
	tw.set_trans(Tween.TRANS_BACK)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(control, "scale", Vector2(scale_down, scale_down), 0.07)
	tw.tween_property(control, "scale", Vector2.ONE, 0.12)

static func pop_in(control: Control, from_scale: float = 0.85, dur: float = 0.28) -> void:
	control.scale = Vector2(from_scale, from_scale)
	control.pivot_offset = control.size * 0.5
	var tw := control.create_tween()
	tw.set_trans(Tween.TRANS_BACK)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(control, "scale", Vector2.ONE, dur)

static func fade_in(control: Control, dur: float = 0.25, from: float = 0.0) -> void:
	control.modulate.a = from
	var tw := control.create_tween()
	tw.tween_property(control, "modulate:a", 1.0, dur)

static func fade_out(control: Control, dur: float = 0.2) -> void:
	var tw := control.create_tween()
	tw.tween_property(control, "modulate:a", 0.0, dur)

static func slide_in(control: Control, from_x: float, dur: float = 0.3) -> void:
	var target_x := control.position.x
	control.position.x = target_x + from_x
	var tw := control.create_tween()
	tw.set_trans(Tween.TRANS_CUBIC)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(control, "position:x", target_x, dur)

static func bounce(control: Control, strength: float = 0.12, dur: float = 0.4) -> void:
	control.pivot_offset = control.size * 0.5
	var tw := control.create_tween()
	tw.set_trans(Tween.TRANS_SINE)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(control, "scale", Vector2.ONE * (1.0 + strength), dur * 0.4)
	tw.tween_property(control, "scale", Vector2.ONE, dur * 0.6)

static func float_loop(control: Control, amplitude: float = 8.0, dur: float = 2.4) -> void:
	var tw := control.create_tween().set_loops()
	tw.set_trans(Tween.TRANS_SINE)
	tw.set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(control, "position:y", control.position.y - amplitude, dur)
	tw.tween_property(control, "position:y", control.position.y + amplitude, dur)

static func pulse(control: Control, scale: float = 1.06, dur: float = 0.9) -> void:
	var tw := control.create_tween().set_loops()
	tw.set_trans(Tween.TRANS_SINE)
	tw.set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(control, "scale", Vector2(scale, scale), dur)
	tw.tween_property(control, "scale", Vector2.ONE, dur)

static func xp_pop(label: Label, from_pos: Vector2) -> void:
	label.position = from_pos
	var tw := label.create_tween()
	tw.set_trans(Tween.TRANS_CUBIC)
	tw.set_ease(Tween.EASE_OUT)
	tw.tween_property(label, "position:y", from_pos.y - 46, 0.7)
	tw.parallel().tween_property(label, "modulate:a", 0.0, 0.7)
