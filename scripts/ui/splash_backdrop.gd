class_name SplashBackdrop
extends Control

## The night-science sky behind the premium intro.
##
## =========================================================================
## WHY IT IS DRAWN, NOT A PICTURE
## =========================================================================
##
## The intro is the first frame of the game, so it has to look finished on
## every handset and at every size, offline, with no atlas to ship. The sky is
## therefore a vertical ramp, a few soft atmospheric blooms, a fixed star
## field and a small drift of magical motes - all vector, all procedural. There
## is no texture, no shader, no light and no particle system, so it costs no
## meaningful fill rate on the Compatibility renderer the app targets.
##
## The stars are seeded (not random per frame) and twinkle in place; the motes
## drift upward slowly and wrap. Both are gated by `Quality.should_animate`,
## which is the app's single switch for ambient decoration: at LOW the sky is
## still composed and lit, it simply holds still.
##
## Nothing here can take a tap. The intro's only control is the Skip plate,
## which lives on the splash screen itself.

## Sky ramp: the deepest navy at the top, the ocean blue of the reference at
## the horizon, then a darker floor so the loading rail reads against it.
const SKY_TOP := Color("04121D")
const SKY_UPPER := Color("081F2E")
const SKY_MID := Color("102F46")
const SKY_LOW := Color("1D506C")
const SKY_FLOOR := Color("081B29")

const STAR_WARM := Color("FFF9E9")
const STAR_CYAN := Color("75DDF5")
const GOLD := Color("FFC247")
const CYAN := Color("75DDF5")

## Multiplied into every star and mote. The intro tweens it from 0, so the
## environment is revealed rather than switched on.
var reveal: float = 1.0:
	set(value):
		reveal = value
		queue_redraw()

var _t: float = 0.0
var _stars: Array[Dictionary] = []
var _particles: Array[Dictionary] = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rng.seed = 0x4E455754  # "NEWT" - a stable field on every launch.
	_build_stars()
	_build_particles()
	resized.connect(queue_redraw)
	set_process(true)


func _process(delta: float) -> void:
	if not Quality.should_animate(self):
		return
	_t += delta
	for mote in _particles:
		mote["y"] = float(mote["y"]) - float(mote["speed"]) * delta
		if float(mote["y"]) < -0.04:
			mote["y"] = 1.04
			mote["x"] = _rng.randf_range(0.03, 0.97)
	queue_redraw()


func _build_stars() -> void:
	# 78 stars, seeded. The brightest few carry a cross flare, the rest are
	# simple points; that is enough to read as a night sky without becoming a
	# field of noise behind the title.
	for i in 78:
		var bright: bool = i % 13 == 0
		_stars.append({
			"x": _rng.randf_range(0.01, 0.99),
			"y": _rng.randf_range(0.015, 0.93),
			"r": _rng.randf_range(0.65, 1.9) * (1.55 if bright else 1.0),
			"phase": _rng.randf_range(0.0, TAU),
			"speed": _rng.randf_range(0.45, 1.55),
			"warm": _rng.randf() > 0.68,
			"cross": bright or i % 21 == 0,
		})


func _build_particles() -> void:
	# Twelve motes: sparse enough to stay "subtle magical particles", not a
	# snowfall. They are gold and cyan, matching the two orbit accents.
	for i in 12:
		_particles.append({
			"x": _rng.randf_range(0.04, 0.96),
			"y": _rng.randf_range(0.10, 0.96),
			"r": _rng.randf_range(1.1, 2.4),
			"speed": _rng.randf_range(0.010, 0.028),
			"phase": _rng.randf_range(0.0, TAU),
			"warm": i % 3 != 0,
		})


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 40.0 or h < 40.0:
		return
	_draw_sky(w, h)
	_draw_blooms(w, h)
	_draw_stars(w, h)
	_draw_particles(w, h)
	_draw_vignette(w, h)


func _draw_sky(w: float, h: float) -> void:
	# One flat colour per band. 64 bands is visually smooth even at 1080p and
	# costs 64 rectangles, not a gradient texture.
	var bands := 64
	for i in bands:
		var f0: float = float(i) / float(bands)
		var f1: float = float(i + 1) / float(bands)
		draw_rect(Rect2(0.0, h * f0 - 1.0, w, h * (f1 - f0) + 2.0),
			_sky_color(f0))


func _sky_color(f: float) -> Color:
	if f < 0.34:
		return SKY_TOP.lerp(SKY_UPPER, f / 0.34)
	if f < 0.66:
		return SKY_UPPER.lerp(SKY_MID, (f - 0.34) / 0.32)
	if f < 0.84:
		return SKY_MID.lerp(SKY_LOW, (f - 0.66) / 0.18)
	return SKY_LOW.lerp(SKY_FLOOR, (f - 0.84) / 0.16)


func _draw_blooms(w: float, h: float) -> void:
	# Soft atmosphere, not lights: each bloom is a short stack of translucent
	# circles, which is cheaper than a radial texture and cannot band visibly
	# behind the vignette.
	_bloom(Vector2(w * 0.50, h * 0.615), h * 0.50, Color("2E7C93"), 0.22)
	_bloom(Vector2(w * 0.10, h * 0.16), h * 0.30, Color("1B5A6E"), 0.18)
	_bloom(Vector2(w * 0.90, h * 0.26), h * 0.26, Color("123A50"), 0.22)
	# A whisper of gold where Newton will stand, so the halo feels reflected.
	_bloom(Vector2(w * 0.50, h * 0.66), h * 0.30, Color("8A6A24"), 0.10)


func _bloom(center: Vector2, radius: float, tint: Color, peak: float) -> void:
	var steps := 13
	for i in range(steps, 0, -1):
		var f: float = float(i) / float(steps)
		var rr: float = radius * (1.0 - f * 0.78)
		var a: float = peak * 0.055 * (1.0 - f) * reveal
		draw_circle(center, rr, Color(tint, a))


func _draw_stars(w: float, h: float) -> void:
	var animating: bool = Quality.should_animate(self)
	for star in _stars:
		var a: float = 1.0
		if animating:
			a = 0.50 + 0.50 * (0.5 + 0.5 * sin(
				_t * float(star["speed"]) + float(star["phase"])))
		a *= reveal
		if a <= 0.01:
			continue
		var pos := Vector2(float(star["x"]) * w, float(star["y"]) * h)
		var r: float = float(star["r"])
		var tint: Color = STAR_WARM if bool(star["warm"]) else STAR_CYAN
		if bool(star["cross"]):
			var reach: float = r * 3.4
			draw_line(pos - Vector2(reach, 0.0), pos + Vector2(reach, 0.0),
				Color(tint, 0.28 * a), 0.9, true)
			draw_line(pos - Vector2(0.0, reach), pos + Vector2(0.0, reach),
				Color(tint, 0.28 * a), 0.9, true)
		draw_circle(pos, r * 2.0, Color(tint, 0.07 * a))
		draw_circle(pos, r, Color(tint, 0.82 * a))


func _draw_particles(w: float, h: float) -> void:
	var animating: bool = Quality.should_animate(self)
	for mote in _particles:
		var pos := Vector2(float(mote["x"]) * w, float(mote["y"]) * h)
		var r: float = float(mote["r"])
		var pulse: float = 0.55
		if animating:
			pulse = 0.45 + 0.55 * (0.5 + 0.5 * sin(
				_t * 0.9 + float(mote["phase"])))
		var tint: Color = GOLD if bool(mote["warm"]) else CYAN
		draw_circle(pos, r * 3.6, Color(tint, 0.055 * pulse * reveal))
		draw_circle(pos, r, Color(tint, 0.42 * pulse * reveal))


func _draw_vignette(w: float, h: float) -> void:
	# Bottom weight so the loading rail has a floor; soft sides to keep the
	# eye on Newton. Both are simple stacked strips.
	var steps := 12
	for i in steps:
		var f: float = float(i) / float(steps)
		var a: float = 0.030 * (1.0 - f)
		draw_rect(Rect2(0.0, h * f * 0.10, w, h * 0.10 / float(steps) + 1.0),
			Color(0.01, 0.04, 0.07, a))
	for i in steps:
		var f: float = float(i) / float(steps)
		var a: float = 0.055 * f
		draw_rect(Rect2(0.0, h - h * 0.20 + h * 0.20 * f, w,
			h * 0.20 / float(steps) + 1.0), Color(0.01, 0.04, 0.07, a))
	var side := w * 0.055
	for i in 8:
		var f: float = float(i) / 8.0
		var a: float = 0.030 * (1.0 - f)
		draw_rect(Rect2(w * f * 0.055, 0.0, side / 8.0 + 1.0, h),
			Color(0.01, 0.04, 0.07, a))
		draw_rect(Rect2(w - w * f * 0.055 - side / 8.0, 0.0,
			side / 8.0 + 1.0, h), Color(0.01, 0.04, 0.07, a))
