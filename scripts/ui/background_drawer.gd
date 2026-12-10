class_name BackgroundDrawer
extends Control

## The drawer's own Greek/subscript guard. It exists because the font check
## that matters (`Font.has_char`, which follows the fallback chain) is a
## shaping-independent answer, whereas the obvious probe (`TextLine.shape()`)
## hangs in a headless `--script` run - see `tools/analyze_music.py`'s note on
## why CI needs independent tooling. Declared as a class so the test suite can
## call it without instantiating the draw closure twice.
##
## Two facts shaped this design, and both were measured, not assumed:
##   * `Godot`'s import is `allow_system_fallback=true` on every font, so on
##     the developer's Windows desktop a missing glyph silently falls back to a
##     host font and the screen looks fine. The tofu only appears on a device
##     whose host stack does not cover Greek/subscripts. Hence a real subset.
##   * `draw_string` with a Font shapes through that font's fallback chain, so
##     the SAME font the app hands to labels also feeds the dressing - and the
##     fallback is attached by code (`ThemeFactory.font()`), never only in an
##     `.import` file, because a full rescan rewrites `.import` files and would
##     drop it.
##
## So: `_formulas_have_glyphs()` uses `Font.has_char` (fallback-aware, no
## shaping, no rendering, no hang) and the drawer degrades to ASCII-only
## formulas if the subset is ever absent from an export. The launch screen
## cannot show a tofu box by construction.

var _t: float = 0.0
var _particles: Array[Dictionary] = []
var _formulas: Array[Dictionary] = []
var _orbits: Array[Dictionary] = []

func _ready() -> void:
	custom_minimum_size = Vector2(1280, 720)
	_seed()

func _seed() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20240930
	for i in 26:
		_particles.append({
			"pos": Vector2(rng.randf_range(0, 1280), rng.randf_range(0, 720)),
			"r": rng.randf_range(1.5, 4.5),
			"speed": rng.randf_range(6, 22),
			"phase": rng.randf_range(0, TAU),
			"alpha": rng.randf_range(0.08, 0.3),
		})
	var formula_texts := ["F = ma", "a = F/m", "v = d/t", "p = mv", "W = Fd", "ΣF = 0",
		"F₁ = -F₂", "a = Δv/Δt"]
	# The centre band belongs to the brand mark and wordmark. Formulas drawn
	# under them at 4-10% alpha read as smudges on the wordmark rather than as
	# faint science dressing, so they are kept out of that rectangle and set at
	# an alpha that can actually be read at the edges.
	#
	# `background_drawer.gd` is registered with `class_name` for one reason: it
	# is what lets a probe (and the test suite) reach the formulas it drew.
	# Godot's `draw_string` does not shape the fallback itself in every path -
	# the Splash capture proved the fallback works through `Font.has_char` - so
	# the drawer carries its own check rather than relying on it.
	if not _formulas_have_glyphs(formula_texts):
		# The fallback is not attached (or the subset is missing from the
		# export): drop the four Greek/subscript formulas so the screen never
		# shows tofu boxes. ASCII-only formulas are still drawn.
		formula_texts = ["F = ma", "a = F/m", "v = d/t", "p = mv", "W = Fd"]
	var safe_centre := Rect2(360, 210, 560, 300)
	for i in formula_texts.size():
		var pos := Vector2(rng.randf_range(60, 1180), rng.randf_range(60, 660))
		var tries := 0
		while safe_centre.has_point(pos) and tries < 16:
			pos = Vector2(rng.randf_range(60, 1180), rng.randf_range(60, 660))
			tries += 1
		_formulas.append({
			"text": formula_texts[i],
			"pos": pos,
			"size": rng.randf_range(18, 32),
			"alpha": rng.randf_range(0.12, 0.20),
			"phase": rng.randf_range(0, TAU),
		})
	for i in 3:
		_orbits.append({
			"center": Vector2(rng.randf_range(200, 1080), rng.randf_range(150, 570)),
			"rx": rng.randf_range(120, 260),
			"ry": rng.randf_range(40, 90),
			"rot": rng.randf_range(0, TAU),
			"alpha": rng.randf_range(0.05, 0.1),
		})

func _process(delta: float) -> void:
	# Decorative only - gradient, orbits, drifting formulas, dust. Gated so it
	# costs nothing on the LOW preset or while the screen is hidden.
	if not Quality.should_animate(self):
		return
	_t += delta
	queue_redraw()

func _draw() -> void:
	_draw_gradient_sky(size, ThemeFactory.COLORS["navy_700"], ThemeFactory.COLORS["navy_900"])
	_draw_orbits()
	_draw_formulas()
	_draw_particles()

func _draw_gradient_sky(dim: Vector2, top: Color, bottom: Color) -> void:
	var strips := 48
	var strip_h := dim.y / strips
	for i in strips:
		var t := float(i) / float(strips - 1)
		var col := top.lerp(bottom, t)
		draw_rect(Rect2(0, i * strip_h, dim.x, strip_h + 1), col)

func _draw_orbits() -> void:
	for o in _orbits:
		var pts := PackedVector2Array()
		for i in 40:
			var a := TAU * i / 39.0
			var p := Vector2(cos(a) * float(o.rx), sin(a) * float(o.ry))
			p = p.rotated(float(o.rot))
			pts.append(Vector2(float(o.center.x), float(o.center.y)) + p)
		draw_polyline(pts, Color(0.35, 0.5, 0.85, float(o.alpha)), 1.5)

func _draw_formulas() -> void:
	var font := ThemeFactory.font(&"bold")
	for f in _formulas:
		var alpha: float = float(f.alpha) * (0.7 + 0.3 * sin(_t * 0.6 + float(f.phase)))
		var fsize: float = float(f.size)
		var fy: float = float(f.pos.y) + sin(_t * 0.5 + float(f.phase)) * 4
		# `draw_string` with a Font; the font carries the Greek fallback, so
		# Σ / Δ / subscripts come from it rather than from a host fallback.
		draw_string(font, Vector2(float(f.pos.x), fy), str(f.text), HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.6, 0.75, 1.0, alpha))

## Whether the shipped UI font can draw every codepoint in the formulas.
##
## This is the runtime guard for the ASCII-only fallback: Greek capitals and
## subscripts come from the `GreekSymbols.ttf` subset wired as a fallback in
## `ThemeFactory.font()`. If that font is missing from an export, or a rescan
## dropped it, `has_char` returns false and the drawer keeps to formulas the
## primary font can always draw - rather than painting tofu boxes on the
## launch screen. `Font.has_char` follows the fallback chain, which is exactly
## what `draw_string` does.
static func _formulas_have_glyphs(formulas: Array) -> bool:
	var f: Font = ThemeFactory.font(&"bold")
	for text in formulas:
		for ch in str(text):
			if not f.has_char(ord(ch)):
				return false
	return true

## The text the drawer actually drew, for tests and probes that cannot shape
## offline (TextLine shaping in a headless `--script` run hangs, so `has_char`
## is the reachable assertion).
func drawn_formulas() -> Array:
	var out: Array = []
	for f in _formulas:
		out.append(str(f.text))
	return out

func _draw_particles() -> void:
	for p in _particles:
		var y: float = fmod(float(p.pos.y) - _t * float(p.speed), size.y + 20)
		var x: float = float(p.pos.x) + sin(_t * 0.7 + float(p.phase)) * 12
		var twinkle: float = 0.6 + 0.4 * sin(_t * 2.0 + float(p.phase))
		draw_circle(Vector2(x, y - 10), float(p.r), Color(0.65, 0.8, 1.0, float(p.alpha) * twinkle))
