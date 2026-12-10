class_name NewtonMark
extends Control

## The Newton brand mark, drawn as vector geometry.
##
## The shipped logo bitmap bakes the wordmark into the pixels, which is
## unreadable below ~150 px and cannot be localised or re-lit. This mark is
## original vector art, project-owned, drawn once here and reused everywhere:
##
##   variant "badge"  - the white circular badge only, transparent field.
##                      Splash, opening, menus and in-app brand moments.
##   variant "icon"   - full-bleed navy gradient square (rounded, for the
##                      store icon) with the badge centred on it.
##
## The badge keeps the portrait-in-gear silhouette the project already ships
## (Newton framed by a cog), loses the baked lettering, and adds the two
## things this brand is about: an orbit, and the orange force arrow.
##
## All coordinates are fractions of `u = min(size.x, size.y)`, so the mark
## is identical at 32 px and at 512 px.

@export var variant: String = "badge"

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 4.0 or h < 4.0:
		return
	var u: float = minf(w, h)
	var c := Vector2(w * 0.5, h * 0.5)

	if variant == "icon":
		_draw_icon_bg(w, h, u)
		# Store-icon safe zone: the badge sits inside the launcher's mask
		# circle, with navy field to spare on every side.
		u = minf(w, h) * 0.72
		c = Vector2(w * 0.5, h * 0.5)

	_draw_badge(c, u)

## Full-bleed navy field with a quiet orbit trace. Launchers mask the corners
## themselves, so the field goes to the edges; the bands keep it from being a
## flat swatch.
func _draw_icon_bg(w: float, h: float, u: float) -> void:
	draw_rect(Rect2(0.0, 0.0, w, h), ThemeFactory.COLORS["navy_900"])
	# A soft vertical gradient over the base: two translucent bands.
	draw_rect(Rect2(0.0, 0.0, w, h * 0.5), Color(1.0, 1.0, 1.0, 0.05))
	draw_rect(Rect2(0.0, h * 0.62, w, h * 0.38), Color(0.0, 0.0, 0.0, 0.12))
	# Quiet orbital arcs in the backdrop.
	for i in 3:
		var a_r: float = w * (0.44 + 0.16 * float(i))
		draw_arc(Vector2(w * 1.02, h * -0.06), a_r,
			deg_to_rad(95.0), deg_to_rad(165.0), 64,
			Color(ThemeFactory.COLORS["blue_400"], 0.16 - 0.05 * float(i)),
			maxf(1.2, 2.4 * (u / 256.0)), true)

## The white circular badge with Newton in his gear.
func _draw_badge(c: Vector2, u: float) -> void:
	var navy := ThemeFactory.COLORS["navy_800"]
	var white := ThemeFactory.COLORS["paper_deep"]

	# The badge itself: a steel rim, the white face plate, and a whisper of
	# shadow along the bottom inner edge for depth. No black ring - the rim
	# alone separates badge from field on both light and dark screens.
	draw_circle(c, u * 0.470, Color("8CA1B8"))
	draw_circle(c, u * 0.452, white)
	draw_arc(c, u * 0.449, deg_to_rad(20.0), deg_to_rad(160.0), 48,
		Color(ThemeFactory.COLORS["navy_800"], 0.14), u * 0.018, true)
	draw_arc(c, u * 0.449, deg_to_rad(200.0), deg_to_rad(340.0), 48,
		Color(1.0, 1.0, 1.0, 0.85), u * 0.016, true)
	draw_arc(c, u * 0.415, deg_to_rad(195.0), deg_to_rad(345.0), 64,
		Color(1.0, 1.0, 1.0, 0.9), u * 0.020, true)

	# The orbit, behind the gear: a thick two-tone swoosh entering from the
	# left and leaving upper-right, where the force arrow takes over.
	var o_c := Vector2(c.x, c.y - u * 0.035)
	var o_r := u * 0.315
	draw_arc(o_c, o_r, deg_to_rad(192.0), deg_to_rad(343.0), 72,
		ThemeFactory.COLORS["blue_500"], u * 0.052, true)
	draw_arc(o_c, o_r, deg_to_rad(192.0), deg_to_rad(343.0), 72,
		ThemeFactory.COLORS["cyan_400"], u * 0.018, true)

	# Two small bodies on the orbit, low-left and high-right.
	_planet(o_c + Vector2(cos(deg_to_rad(218.0)), sin(deg_to_rad(218.0))) * o_r,
		u * 0.030, ThemeFactory.COLORS["blue_600"], u)
	_planet(o_c + Vector2(cos(deg_to_rad(318.0)), sin(deg_to_rad(318.0))) * o_r,
		u * 0.024, ThemeFactory.COLORS["cyan_500"], u)

	# ---- gear ring ------------------------------------------------------
	var gear_c := Vector2(c.x, c.y + u * 0.015)
	var gear := PackedVector2Array()
	var teeth: int = 12
	var pitch: float = TAU / float(teeth)
	var tip_r: float = u * 0.300
	var root_r: float = u * 0.238
	for i in teeth:
		var a: float = float(i) * pitch - PI * 0.5
		var pts := [
			[a - pitch * 0.34, root_r],
			[a - pitch * 0.13, tip_r],
			[a + pitch * 0.13, tip_r],
			[a + pitch * 0.34, root_r],
		]
		for p in pts:
			gear.append(gear_c + Vector2(cos(float(p[0])), sin(float(p[0]))) * float(p[1]))
	draw_colored_polygon(gear, navy)
	# The hub opening the portrait sits in.
	draw_circle(gear_c, u * 0.215, white)

	# ---- the face --------------------------------------------------------
	# Hair mass behind the face: a great soft wave cap plus two hanging
	# side locks. Flat #E9EDF5 with a navy rim.
	var hair := ThemeFactory.COLORS["off_white"]
	var hair_rim := navy
	var hatch := Color(navy, 0.30)

	_draw_hair(gear_c, u, hair, hair_rim, hatch)

	# Face.
	var face_c := Vector2(gear_c.x, gear_c.y + u * 0.020)
	RefArt.fill_ellipse(self, face_c, u * 0.148, u * 0.166,
		Color("FFFFFF"))
	draw_arc(face_c, u * 0.152, 0.0, TAU, 48, hair_rim, u * 0.014, true)

	# Eyes, brows, spectacles, nose, smile.
	var eye_y: float = face_c.y - u * 0.025
	var eye_dx: float = u * 0.062
	for side in [-1.0, 1.0]:
		var ex: float = face_c.x + side * eye_dx
		# Brow: a short determined line.
		draw_line(Vector2(ex - u * 0.034, eye_y - u * 0.036),
			Vector2(ex + u * 0.034, eye_y - u * 0.043),
			hair_rim, u * 0.011, true)
		# Eye.
		draw_circle(Vector2(ex, eye_y), u * 0.0165, navy)
		# Spectacle rim.
		draw_arc(Vector2(ex, eye_y + u * 0.006), u * 0.0475,
			0.0, TAU, 32, hair_rim, u * 0.0135, true)
	# Bridge and temple stubs.
	draw_line(Vector2(face_c.x - eye_dx + u * 0.045, eye_y + u * 0.006),
		Vector2(face_c.x + eye_dx - u * 0.045, eye_y + u * 0.006),
		hair_rim, u * 0.0135, true)
	draw_line(Vector2(face_c.x - eye_dx - u * 0.045, eye_y),
		Vector2(face_c.x - u * 0.148, eye_y - u * 0.030),
		hair_rim, u * 0.0135, true)
	draw_line(Vector2(face_c.x + eye_dx + u * 0.045, eye_y),
		Vector2(face_c.x + u * 0.148, eye_y - u * 0.030),
		hair_rim, u * 0.0135, true)
	# Nose.
	draw_line(Vector2(face_c.x, face_c.y + u * 0.005),
		Vector2(face_c.x - u * 0.006, face_c.y + u * 0.038),
		hair_rim, u * 0.010, true)
	# Smile.
	draw_arc(Vector2(face_c.x, face_c.y + u * 0.048), u * 0.058,
		deg_to_rad(25.0), deg_to_rad(155.0), 32, navy, u * 0.0125, true)
	# Cheeks - the one warm touch on the face.
	var cheek := Color(ThemeFactory.COLORS["amber_500"], 0.38)
	draw_circle(Vector2(face_c.x - u * 0.088, face_c.y + u * 0.045), u * 0.016, cheek)
	draw_circle(Vector2(face_c.x + u * 0.088, face_c.y + u * 0.045), u * 0.016, cheek)

	# ---- the apple and the force arrow -----------------------------------
	# A small coral apple parked on the orbit's crest - Newton's own fruit,
	# no lettering required.
	var apple_a: float = deg_to_rad(262.0)
	var apple := o_c + Vector2(cos(apple_a), sin(apple_a)) * o_r
	draw_circle(apple + Vector2(0.0, u * 0.004), u * 0.021,
		ThemeFactory.COLORS["coral_600"])
	draw_circle(apple, u * 0.021, ThemeFactory.COLORS["coral_500"])
	draw_line(apple + Vector2(0.0, -u * 0.018),
		apple + Vector2(u * 0.006, -u * 0.034),
		Color("5B3A1E"), u * 0.008, true)
	RefArt.fill_ellipse(self,
		apple + Vector2(u * 0.016, -u * 0.030), u * 0.011, u * 0.0055,
		ThemeFactory.COLORS["green_500"])

	# The force arrow, upper right, striking down at the apple.
	var tail := Vector2(c.x + u * 0.345, c.y - u * 0.330)
	var head := Vector2(c.x + u * 0.235, c.y - u * 0.225)
	var coral := ThemeFactory.COLORS["coral_500"]
	draw_line(tail, head, coral, u * 0.026, true)
	var along: Vector2 = (head - tail).normalized()
	var perp: Vector2 = along.orthogonal()
	var ah: float = u * 0.045
	draw_colored_polygon(PackedVector2Array([
		head,
		head - along * ah + perp * ah * 0.55,
		head - along * ah - perp * ah * 0.55,
		]), coral)
	# The F, drawn as three strokes above the arrow tail.
	var fx: float = tail.x + u * 0.030
	var fy: float = tail.y - u * 0.028
	var fs: float = u * 0.034
	var fcol := ThemeFactory.COLORS["coral_600"]
	draw_line(Vector2(fx, fy), Vector2(fx, fy - fs), fcol, u * 0.0125, true)
	draw_line(Vector2(fx, fy - fs), Vector2(fx + fs * 0.72, fy - fs), fcol, u * 0.0125, true)
	draw_line(Vector2(fx, fy - fs * 0.52), Vector2(fx + fs * 0.52, fy - fs * 0.52), fcol, u * 0.0125, true)

## The hair: one great wave cap and two hanging locks with wavy hems.
func _draw_hair(c: Vector2, u: float, hair: Color, rim: Color,
		hatch: Color) -> void:
	# Cap: overlapping ellipses so the silhouette reads as one mass with a
	# wave break.
	var cap_c := Vector2(c.x, c.y - u * 0.105)
	RefArt.fill_ellipse(self, cap_c + Vector2(0.0, u * 0.012),
		u * 0.205, u * 0.158, rim)
	RefArt.fill_ellipse(self, cap_c, u * 0.190, u * 0.144, hair)
	# The centre wave: a soft notch that keeps the cap from being a helmet.
	RefArt.fill_ellipse(self, cap_c + Vector2(-u * 0.020, u * 0.062),
		u * 0.070, u * 0.040,
		Color(ThemeFactory.COLORS["off_white"]))

	# Side locks: wavy-edged sheets hanging from the cap's shoulders.
	for side in [-1.0, 1.0]:
		var x0: float = c.x + side * u * 0.148
		var top := c.y - u * 0.115
		var bot := c.y + u * 0.150
		var pts := PackedVector2Array()
		pts.append(Vector2(x0, top))
		pts.append(Vector2(x0 + side * u * 0.052, c.y - u * 0.055))
		pts.append(Vector2(x0 + side * u * 0.030, c.y + u * 0.020))
		pts.append(Vector2(x0 + side * u * 0.055, c.y + u * 0.075))
		pts.append(Vector2(x0 + side * u * 0.028, bot))
		# The hem: three scallops back to the skull.
		pts.append(Vector2(x0 - side * u * 0.018, bot - u * 0.030))
		pts.append(Vector2(x0 - side * u * 0.035, bot + u * 0.012))
		pts.append(Vector2(x0 - side * u * 0.052, c.y + u * 0.055))
		pts.append(Vector2(x0 - side * u * 0.030, c.y - u * 0.045))
		draw_colored_polygon(pts, hair)
		var closed := pts.duplicate()
		closed.append(pts[0])
		draw_polyline(closed, rim, u * 0.012, true)
		# Two hatch strokes inside each lock.
		for i in 2:
			var hy: float = c.y - u * 0.020 + float(i) * u * 0.085
			draw_line(Vector2(x0 + side * u * 0.008, hy),
				Vector2(x0 + side * u * 0.034, hy + u * 0.020),
				hatch, u * 0.008, true)

	# A few wave lines across the cap.
	for i in 3:
		var hy: float = c.y - u * 0.150 + float(i) * u * 0.052
		draw_arc(Vector2(c.x - u * 0.030 + float(i) * u * 0.030, hy),
			u * 0.075, deg_to_rad(195.0), deg_to_rad(345.0), 24,
			hatch, u * 0.0085, true)

## A small planet with a specular dot.
func _planet(pos: Vector2, r: float, col: Color, u: float) -> void:
	draw_circle(pos + Vector2(0.0, r * 0.22), r, Color(0.08, 0.20, 0.36, 0.18))
	draw_circle(pos, r, col)
	draw_circle(pos + Vector2(-r * 0.32, -r * 0.32), r * 0.32,
		Color(1.0, 1.0, 1.0, 0.75))
