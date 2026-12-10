extends Control

## Articulated 2D character - fallback and reference pose.
##
## A layered humanoid - head, hair, torso, upper/lower arms, hands, upper/lower
## legs and shoes - posed from joint angles rather than assembled from bare
## primitives. Every layer is a shaped, shaded form with an outline and a
## highlight, and the whole figure casts a contact shadow, so it reads as a
## character and not a stick mannequin.
##
## Used when the 3D rig is unavailable, and as the reference for the pose
## vocabulary shared with the 3D stage. Poses are driven by state (section 14/15):
##   idle  - gentle breathing sway, occasional weight shift
##   run   - full cycle with arm swing and forward lean
##   push  - both arms forward, body braced, front leg extended
##   throw - torso recoils backwards, arms trailing
##
## `lean` overrides the torso angle so callers can drive it from physics
## (for example the passenger being thrown forward in the First Law stage).

## idle | run | push | throw
var anim: String = "idle"
## Torso lean in radians, positive = leaning forward.
var lean: float = 0.0
## Skin tone index, so a screen can use different characters.
var variant: int = 0
## Shirt / trouser colours drawn from the reference palette.
var shirt: Color = Color("C4453F")
var trousers: Color = Color("2E3B57")
var skin: Color = Color("F2C6A0")
var hair: Color = Color("3A2A22")

var _t: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)
	set_process(true)

func _process(delta: float) -> void:
	_t += delta
	queue_redraw()

## Pose for the current animation at time t, as a set of joint angles.
func _pose() -> Dictionary:
	var cyc: float = _t * TAU
	match anim:
		"run":
			return {
				"torso": 0.22,
				"arm_l": sin(cyc * 2.0) * 0.95 - 0.25,
				"arm_r": -sin(cyc * 2.0) * 0.95 - 0.25,
				"leg_l": sin(cyc * 2.0) * 0.85,
				"leg_r": -sin(cyc * 2.0) * 0.85,
				"knee_l": maxf(0.0, -sin(cyc * 2.0)) * 0.9,
				"knee_r": maxf(0.0, sin(cyc * 2.0)) * 0.9,
				"bob": absf(sin(cyc * 2.0)) * 0.05,
				"arm_bend": 0.55,
			}
		"push":
			# Both arms extended forward toward the wall, front leg braced.
			return {
				"torso": 0.24,
				"arm_l": -1.40,
				"arm_r": -1.52,
				"leg_l": 0.28,
				"leg_r": -0.24,
				"knee_l": 0.08,
				"knee_r": 0.22,
				"bob": 0.02,
				"arm_bend": 0.16,
			}
		"throw":
			return {
				"torso": -0.34,
				"arm_l": 0.85,
				"arm_r": 0.85,
				"leg_l": -0.30,
				"leg_r": 0.36,
				"knee_l": 0.42,
				"knee_r": 0.10,
				"bob": 0.0,
				"arm_bend": 0.85,
			}
		# idle: breathing sway plus a slow weight shift
	var sway: float = sin(_t * 1.6)
	return {
		"torso": sway * 0.05,
		"arm_l": 0.10 + sway * 0.06,
		"arm_r": 0.10 - sway * 0.06,
		"leg_l": -0.06,
		"leg_r": 0.06,
		"knee_l": 0.06,
		"knee_r": 0.06,
		"bob": sway * 0.014,
		"arm_bend": 0.22,
	}

func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	var p := _pose()
	var h: float = sz.y
	var w: float = sz.x
	# Ground line and proportions, all relative to the control height.
	var ground: float = h * 0.98
	var hip_y: float = ground - h * 0.46 + float(p["bob"]) * h
	var torso_len: float = h * 0.30
	var head_r: float = h * 0.115
	var shoulder_w: float = w * 0.34
	var torso_w: float = w * 0.44

	var cx: float = w * 0.5
	# Physics-driven lean overrides the animation's own torso angle.
	var torso_ang: float = float(p["torso"]) + lean
	var hip := Vector2(cx, hip_y)
	var neck := hip + Vector2(sin(torso_ang), -cos(torso_ang)) * torso_len
	var head_c := neck + Vector2(sin(torso_ang), -cos(torso_ang)) * (head_r * 0.85)

	# Contact shadow under the feet.
	draw_set_transform(Vector2(cx, ground), 0.0, Vector2(1.0, 0.16))
	draw_circle(Vector2.ZERO, w * 0.42, Color(0, 0, 0, 0.24))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Far-side limbs first so the near side overlaps them.
	_leg(hip, torso_ang, float(p["leg_r"]), float(p["knee_r"]), ground, h, w,
		trousers.darkened(0.22), false)
	_arm(neck, torso_ang, float(p["arm_r"]), float(p["arm_bend"]), h, w,
		shirt.darkened(0.20), skin.darkened(0.10), false)

	# Torso
	_torso(hip, neck, torso_w, shirt)

	# Near-side limbs
	_leg(hip, torso_ang, float(p["leg_l"]), float(p["knee_l"]), ground, h, w,
		trousers, true)
	_arm(neck, torso_ang, float(p["arm_l"]), float(p["arm_bend"]), h, w,
		shirt, skin, true)

	# Neck + head last so they sit above the torso.
	draw_line(neck, neck + Vector2(sin(torso_ang), -cos(torso_ang)) * head_r * 0.30,
		skin.darkened(0.12), maxf(2.0, w * 0.10), true)
	_head(head_c, head_r, torso_ang)

## Layered torso: base shape, side shade, and a highlight band.
func _torso(hip: Vector2, neck: Vector2, tw: float, base: Color) -> void:
	var dir: Vector2 = (neck - hip).normalized()
	var perp := Vector2(dir.y, -dir.x)
	var pts := PackedVector2Array([
		hip + perp * tw * 0.42,
		neck + perp * tw * 0.50,
		neck - perp * tw * 0.50,
		hip - perp * tw * 0.42,
	])
	draw_colored_polygon(pts, base)
	# Shade on the trailing side for volume.
	draw_colored_polygon(PackedVector2Array([
		hip + perp * tw * 0.42,
		neck + perp * tw * 0.50,
		neck + perp * tw * 0.20,
		hip + perp * tw * 0.18,
	]), base.darkened(0.16))
	# Highlight.
	draw_line(hip - perp * tw * 0.26, neck - perp * tw * 0.32,
		Color(1, 1, 1, 0.20), maxf(1.5, tw * 0.10), true)

## Articulated leg: thigh, shin, shoe.
func _leg(hip: Vector2, torso_ang: float, thigh: float, knee: float,
		ground: float, h: float, w: float, col: Color, near: bool) -> void:
	var dir: Vector2 = Vector2(sin(torso_ang), -cos(torso_ang))
	var perp := Vector2(dir.y, -dir.x)
	var hip_off: Vector2 = perp * (w * 0.16 if near else -w * 0.16)
	var a: Vector2 = hip + hip_off
	var thigh_len: float = h * 0.24
	var knee_p: Vector2 = a + Vector2(sin(thigh), cos(thigh)) * thigh_len
	var shin_ang: float = thigh + knee
	var shin_len: float = h * 0.22
	var foot: Vector2 = knee_p + Vector2(sin(shin_ang), cos(shin_ang)) * shin_len
	# Keep the foot on the ground line rather than sinking below it.
	foot.y = minf(foot.y, ground)
	var lw: float = w * (0.20 if near else 0.16)
	draw_line(a, knee_p, col, lw, true)
	draw_line(knee_p, foot, col.darkened(0.10), lw * 0.86, true)
	# Shoe
	var toe: Vector2 = foot + Vector2(lw * 0.55, 0.0)
	draw_line(foot, toe, Color("2A2F3E"), lw * 0.92, true)

## Articulated arm: upper arm, forearm, hand.
func _arm(neck: Vector2, torso_ang: float, upper: float, bend: float,
		h: float, w: float, sleeve: Color, hand_col: Color, near: bool) -> void:
	var dir: Vector2 = Vector2(sin(torso_ang), -cos(torso_ang))
	var perp := Vector2(dir.y, -dir.x)
	var sh: Vector2 = neck + perp * (w * 0.34 if near else -w * 0.34) + dir * h * 0.03
	var upper_len: float = h * 0.19
	var elbow: Vector2 = sh + Vector2(sin(upper), cos(upper)) * upper_len
	var fore_ang: float = upper + bend
	var fore_len: float = h * 0.17
	var hand: Vector2 = elbow + Vector2(sin(fore_ang), cos(fore_ang)) * fore_len
	var aw: float = w * (0.155 if near else 0.13)
	draw_line(sh, elbow, sleeve, aw, true)
	draw_line(elbow, hand, sleeve.darkened(0.08), aw * 0.86, true)
	# Hand
	draw_circle(hand, aw * 0.52, hand_col)

## Head with hair, a simple face direction marker and a highlight.
func _head(c: Vector2, r: float, ang: float) -> void:
	# Hair behind
	draw_circle(c - Vector2(0.0, r * 0.18), r * 1.06, hair)
	# Face
	draw_circle(c, r * 0.92, skin)
	# Jaw / face shading on one side
	draw_circle(c + Vector2(r * 0.30, r * 0.10), r * 0.62, skin.darkened(0.10))
	# Fringe
	draw_colored_polygon(PackedVector2Array([
		c + Vector2(-r * 0.92, -r * 0.10),
		c + Vector2(-r * 0.30, -r * 0.92),
		c + Vector2(r * 0.86, -r * 0.62),
		c + Vector2(r * 0.92, -r * 0.06),
		c + Vector2(r * 0.30, -r * 0.44),
	]), hair)
	# Eye, offset with the torso angle so the gaze direction is readable.
	var eye := c + Vector2(cos(ang) * r * 0.34, -r * 0.06)
	draw_circle(eye, maxf(1.4, r * 0.13), Color("1F2937"))
	draw_circle(eye + Vector2(r * 0.05, -r * 0.05), maxf(0.6, r * 0.05),
		Color(1, 1, 1, 0.9))
	# Cheek highlight
	draw_circle(c + Vector2(-r * 0.34, r * 0.18), r * 0.22,
		Color(1, 1, 1, 0.16))