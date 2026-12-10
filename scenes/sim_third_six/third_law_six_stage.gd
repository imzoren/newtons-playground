extends Control

## Stage painter for the Session 6 Third Law activities.
##
## Three activities from `simulation_sessions_6-8.docx`, one at a time:
## Pushing a Kariton, Tug-of-War, and the Bangka Push-Off. Every arrow is drawn
## from the force the lab handed the physics model on that tick, so the picture
## and the numbers cannot disagree.

const Sketch := preload("res://scripts/ui/stage_sketch.gd")
const PX_PER_M := 26.0
const ROAD_FRAC := 0.78
const INK := Color("1B2430")
const GOLD := Color("E9B949")
const ORANGE := Color("E07A2F")
const BLUE := Color("2F6FB2")
const RED := Color("C7473B")
const GREEN := Color("2E7D4F")
const WHITE := Color("FFFFFF")

var mode: int = 0

## Kariton.
var cart_x_m: float = 0.0
var cart_v_m_s: float = 0.0
var cart_mass_kg: float = 20.0
var push_n: float = 0.0
var cart_friction_n: float = 0.0
var load_label: String = "Light load"

## Tug-of-war.
var rope_x_m: float = 0.0
var rope_v_m_s: float = 0.0
var team_a_n: float = 0.0
var team_b_n: float = 0.0
var team_a_count: int = 3
var team_b_count: int = 3

## Bangka.
var boat_x_m: float = 0.0
var boat_v_m_s: float = 0.0
var student_x_m: float = 0.0
var student_v_m_s: float = 0.0
var boat_mass_kg: float = 200.0
var student_mass_kg: float = 60.0
var bangka_force_n: float = 0.0
var push_right: bool = true

var running: bool = false

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 1.0 or h <= 1.0:
		return
	match mode:
		1:
			_draw_tug(w, h)
		2:
			_draw_bangka(w, h)
		_:
			_draw_kariton(w, h)

# ------------------------------------------------------------------ kariton

## `Pushing a Kariton`.
##
## COMPOSITION. The pair arrows are lifted to their own band well above the
## cart and the student, with thin connectors down to the body each one acts
## on. Drawing them at waist height (the first version did) put the reaction
## label through the student, ran its arrow off the left edge of the stage and
## printed the friction label over the road. The student now stands inside the
## frame, the cart sits right of centre, and every label has its own row.
func _draw_kariton(w: float, h: float) -> void:
	var ground_y: float = h * ROAD_FRAC
	_sky(w, h, ground_y)
	# Market street: road band and two stalls pushed to the back corners.
	draw_rect(Rect2(0, ground_y, w, h - ground_y), Color("9A8B72"))
	draw_rect(Rect2(0, ground_y, w, 4), Color("6E6250"))
	_stall(Vector2(6, ground_y), 60.0, 50.0)
	_stall(Vector2(w - 70, ground_y), 62.0, 44.0)
	var px: float = w * 0.60 + cart_x_m * PX_PER_M
	px = clampf(px, w * 0.42, w - 110.0)
	Sketch.cart(self, Vector2(px, ground_y), 168.0, Color("B5763C"))
	# Load: four 5 kg sacks on the light cart, eight on the heavy one.
	var sacks: int = 4 if cart_mass_kg < 30.0 else 8
	for i in sacks:
		var col: int = i % 4
		var row: int = i / 4
		Sketch.sack(self, Vector2(px - 54.0 + float(col) * 36.0,
			ground_y - 52.0 - float(row) * 22.0), 30.0, 22.0)
	# The student, facing the cart, wholly inside the stage.
	var student_x: float = px - 152.0
	Sketch.person(self, Vector2(student_x, ground_y), Color("2F4F6F"), 1.25, 1.0)
	# Action and reaction, both from the SAME number: one pair, two objects.
	var pair_y: float = ground_y - 188.0
	if push_n > 0.5:
		var len_px: float = 54.0 + clampf(push_n / 40.0, 0.0, 1.0) * 82.0
		# Connectors tie each arrow to the body it acts ON, so the pair is not
		# read as two forces on the cart.
		draw_line(Vector2(px + 38.0, pair_y + 8.0),
			Vector2(px + 38.0, ground_y - 74.0), Color(0.30, 0.35, 0.42, 0.55), 1.5)
		draw_line(Vector2(student_x + 5.0, pair_y + 8.0),
			Vector2(student_x + 5.0, ground_y - 62.0), Color(0.30, 0.35, 0.42, 0.55), 1.5)
		Sketch.arrow(self, Vector2(px + 38.0, pair_y), Vector2.RIGHT,
			len_px, GOLD, "", 5.0, 11)
		Sketch.arrow(self, Vector2(student_x + 5.0, pair_y), Vector2.LEFT,
			len_px, ORANGE, "", 5.0, 11)
		_chip("F on cart = %d N" % int(push_n),
			Vector2(px + 38.0 + len_px * 0.5, pair_y - 16.0), GOLD.darkened(0.28))
		_chip("F on student = %d N" % int(push_n),
			Vector2(student_x + 5.0 - len_px * 0.5, pair_y - 16.0), ORANGE)
	if cart_friction_n > 0.5:
		var flen: float = 26.0 + clampf(cart_friction_n / 40.0, 0.0, 1.0) * 40.0
		# From under the cart's rear wheel, kept shorter than the gap to the
		# student so it never crosses a body.
		Sketch.arrow(self, Vector2(px - 56.0, ground_y - 6.0), Vector2.LEFT,
			minf(flen, px - 56.0 - student_x - 54.0), Color("7A4B2A"), "", 4.0, 10)
		# Below the cart, on the road: on the cart itself the chip sat on the
		# load; above it, on the pair arrows.
		_chip("friction %d N" % int(round(cart_friction_n)),
			Vector2(px - 44.0, ground_y + 18.0), Color("7A4B2A"))
	Sketch.plate(self, Vector2(w - 278, 10), "LOAD", "%s · %.0f kg" % [
		load_label, cart_mass_kg], BLUE, 134.0)
	Sketch.plate(self, Vector2(w - 138, 10), "NET FORCE ON CART",
		"%+d N" % int(round(push_n - cart_friction_n)), GOLD.darkened(0.2), 128.0)
	Sketch.plate(self, Vector2(w - 278, 52), "CART SPEED",
		"%.1f m/s" % absf(cart_v_m_s), GREEN, 134.0)
	Sketch.plate(self, Vector2(w - 138, 52), "PAIR", "equal / opposite", ORANGE, 128.0)
	_note(w, h, "Touch PUSH to apply the force. The two arrows are one pair.")

# ------------------------------------------------------------------ tug of war

## `Tug-of-War`.
##
## Two groups pull a rope. The team totals stay above the scene, but the
## client's Third Law requirement is one level finer: "Equal and opposite
## interaction force arrows between each student and rope". So every student
## now gets TWO arrows:
##
##   - the force that student exerts ON THE ROPE, attached to their hand on
##     the rope, pointing their team's pull direction; and
##   - the reaction the ROPE exerts ON THAT STUDENT, attached to the student's
##     body, pointing the opposite way.
##
## Each student stands along the rope on their own half, with their hand on a
## grip point, so the pair is visibly tied to one student-rop interaction
## rather than floating over the team. The team-level totals remain because the
## client also asks for "force arrows showing each team's pull on the rope".
func _draw_tug(w: float, h: float) -> void:
	var ground_y: float = h * ROAD_FRAC
	_sky(w, h, ground_y)
	draw_rect(Rect2(0, ground_y, w, h - ground_y), Color("7FA36B"))
	draw_rect(Rect2(0, ground_y, w, 4), Color("577848"))
	# Centre line.
	var centre: float = w * 0.5
	draw_line(Vector2(centre, ground_y - 176), Vector2(centre, ground_y + 20),
		Color(1, 1, 1, 0.55), 2.0)

	# Each student's hand grips the rope at one of these points. The front pair
	# is nearest the centre; a bigger team extends further out, never offstage.
	var grips_a: Array[float] = _tug_grips(centre, team_a_count, 1.0, w)
	var grips_b: Array[float] = _tug_grips(centre, team_b_count, -1.0, w)
	var rope_y: float = ground_y - 30.0
	var rope_left: float = (grips_a[grips_a.size() - 1] if not grips_a.is_empty()
		else centre - 44.0) - 16.0
	var rope_right: float = (grips_b[grips_b.size() - 1] if not grips_b.is_empty()
		else centre + 44.0) + 16.0
	var marker_x: float = clampf(centre + rope_x_m * PX_PER_M,
		rope_left + 10.0, rope_right - 10.0)

	# Rope first, then the students, so their bodies occlude it at the grip and
	# it reads as a rope held in front of the line rather than through them.
	draw_line(Vector2(rope_left, rope_y), Vector2(rope_right, rope_y),
		Color("C8A165"), 5.0)
	draw_circle(Vector2(marker_x, rope_y), 9.0, Color("8C5A43"))
	draw_circle(Vector2(marker_x, rope_y), 4.0, Color("F2D9A8"))

	# Students, standing along their half and facing inward.
	_draw_tug_team(grips_a, 1.0, Color("2F4F6F"), ground_y, "A", rope_y)
	_draw_tug_team(grips_b, -1.0, Color("7A3B3B"), ground_y, "B", rope_y)

	# The per-student action-reaction pairs.
	var per_a: float = team_a_n / maxf(float(team_a_count), 1.0)
	var per_b: float = team_b_n / maxf(float(team_b_count), 1.0)
	_draw_tug_pairs(grips_a, 1.0, per_a, Color("2F6FB2"), ground_y, "A", rope_y)
	_draw_tug_pairs(grips_b, -1.0, per_b, Color("E07A2F"), ground_y, "B", rope_y)

	# The team-level totals the client also asks for, lifted above the pairs.
	var arrow_y: float = ground_y - 130.0
	if team_a_n > 0.5:
		var la: float = minf(40.0 + clampf(team_a_n / 300.0, 0.0, 1.0) * 120.0,
			marker_x - 24.0)
		Sketch.arrow(self, Vector2(marker_x - 10.0, arrow_y), Vector2.LEFT,
			la, BLUE, "", 5.0, 11)
		_chip("Team A = %d N" % int(team_a_n),
			Vector2(marker_x - 10.0 - la * 0.5, arrow_y - 16.0), BLUE)
	if team_b_n > 0.5:
		var lb: float = minf(40.0 + clampf(team_b_n / 300.0, 0.0, 1.0) * 120.0,
			w - 24.0 - marker_x)
		Sketch.arrow(self, Vector2(marker_x + 10.0, arrow_y), Vector2.RIGHT,
			lb, ORANGE, "", 5.0, 11)
		_chip("Team B = %d N" % int(team_b_n),
			Vector2(marker_x + 10.0 + lb * 0.5, arrow_y - 16.0), ORANGE)
	# Right-aligned plate grid, matching the kariton board and clearing the
	# teams and the moving rope marker at every stage width.
	Sketch.plate(self, Vector2(w - 320, 12), "TEAM A PULL",
		"%d N (%d × %d N)" % [int(team_a_n), team_a_count,
			int(team_a_n / maxf(team_a_count, 1))], BLUE, 152.0)
	Sketch.plate(self, Vector2(w - 160, 12), "TEAM B PULL",
		"%d N (%d × %d N)" % [int(team_b_n), team_b_count,
			int(team_b_n / maxf(team_b_count, 1))], ORANGE, 152.0)
	Sketch.plate(self, Vector2(w - 320, 58), "NET ON ROPE",
		"%+d N" % int(round(team_a_n - team_b_n)),
		GREEN if absf(team_a_n - team_b_n) < 0.5 else RED, 152.0)
	Sketch.plate(self, Vector2(w - 160, 58), "ROPE SPEED",
		"%.2f m/s" % absf(rope_v_m_s), INK, 152.0)
	_note(w, h, "Each student↔rope pair is equal and opposite: A %d N, B %d N." % [
		int(round(per_a)), int(round(per_b))])

## Grip points along one half of the rope. `facing` is +1 for Team A (left)
## and -1 for Team B (right).
func _tug_grips(centre: float, count: int, facing: float, w: float) -> Array[float]:
	var out: Array[float] = []
	var front: float = 62.0
	var back: float = clampf(w * 0.30, front + 30.0, 260.0)
	for i in maxi(count, 1):
		var t: float = 0.0 if count <= 1 else float(i) / float(count - 1)
		out.append(centre - facing * lerpf(front, back, t))
	return out

func _draw_tug_team(grips: Array[float], facing: float, colour: Color,
		ground_y: float, tag: String, rope_y: float) -> void:
	for i in grips.size():
		var grip: float = grips[i]
		var feet_x: float = grip - 15.0 * facing
		Sketch.person(self, Vector2(feet_x, ground_y), colour, 1.0, facing, true)
		# The hand actually grips the rope: draw the hand on top of the rope.
		draw_circle(Vector2(grip, rope_y), 3.8, colour.lightened(0.25))
		# A small identity tag so "each student" is countable on screen.
		draw_string(ThemeDB.fallback_font,
			Vector2(feet_x - 7.0, ground_y + 16.0), "%s%d" % [tag, i + 1],
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.12, 0.16, 0.20, 0.72))

## Draws one action-reaction pair per student:
##   ON THE ROPE  - attached to the student's hand on the rope, pointing the
##                  team's pull direction;
##   ON THE STUDENT - attached to the student's body, pointing the opposite way.
## Both arrows use the same length for the same per-student force, which is the
## equal magnitude the client asks the learner to see.
func _draw_tug_pairs(grips: Array[float], facing: float, force_n: float,
		accent: Color, ground_y: float, tag: String, rope_y: float) -> void:
	var len_px: float = 26.0 + clampf(force_n / 60.0, 0.0, 1.0) * 30.0
	var y_on_rope: float = ground_y - 66.0
	var y_on_student: float = ground_y - 90.0
	var on_rope_dir := Vector2.LEFT if facing > 0.0 else Vector2.RIGHT
	var on_student_dir := -on_rope_dir
	for i in grips.size():
		var grip: float = grips[i]
		var feet_x: float = grip - 15.0 * facing
		# Connectors tie each arrow to the exact object it acts on.
		draw_line(Vector2(grip, rope_y - 3.0), Vector2(grip, y_on_rope + 7.0),
			Color(accent, 0.55), 1.5)
		draw_line(Vector2(feet_x, ground_y - 34.0), Vector2(feet_x, y_on_student + 7.0),
			Color(accent, 0.55), 1.5)
		Sketch.arrow(self, Vector2(grip, y_on_rope), on_rope_dir, len_px,
			accent, "", 4.5, 10)
		Sketch.arrow(self, Vector2(feet_x, y_on_student), on_student_dir, len_px,
			accent, "", 4.5, 10)
		if i == 0:
			# Full wording on the front pair; the remaining pairs are identical
			# in length and direction, with their A2/A3 tags making the mapping.
			_chip("%s1 on rope %d N" % [tag, int(round(force_n))],
				Vector2(grip + on_rope_dir.x * len_px * 0.5, y_on_rope - 14.0),
				accent)
			_chip("rope on %s1 %d N" % [tag, int(round(force_n))],
				Vector2(feet_x + on_student_dir.x * len_px * 0.5,
					y_on_student - 14.0), accent)

## The per-student interaction pair, exposed so the verifier can assert the
## data the picture is drawn from rather than sampling pixels.
## Returns {on_rope: Vector2, on_student: Vector2, magnitude_n: float, count: int}.
func tug_student_pair(side: int) -> Dictionary:
	var total: float = team_a_n if side == 0 else team_b_n
	var count: int = team_a_count if side == 0 else team_b_count
	var on_rope := Vector2.LEFT if side == 0 else Vector2.RIGHT
	return {
		"count": count,
		"magnitude_n": total / maxf(float(count), 1.0),
		"on_rope": on_rope,
		"on_student": -on_rope,
	}

# ------------------------------------------------------------------ bangka

## `Bangka Push-Off`.
##
## The boat now sits clear of the right edge so its arrow and label have room,
## and the student stands well off to the left with the push arrow between
## them. Both force labels are cream chips: orange text on open water was not
## legible in the first capture, and the boat label ran into the stage border.
func _draw_bangka(w: float, h: float) -> void:
	var water_y: float = h * ROAD_FRAC
	_sky(w, h, water_y)
	Sketch.water(self, Rect2(0, water_y, w, h - water_y))
	# Shore edge on the left, so "push off" has a direction.
	draw_rect(Rect2(0, water_y - 22, w * 0.12, h), Color("C9B48C"))
	draw_rect(Rect2(w * 0.12, water_y - 22, 4, h), Color("A58F68"))
	var boat_base: float = w * 0.55 + boat_x_m * PX_PER_M
	var student_base: float = boat_base - 150.0 + student_x_m * PX_PER_M
	# Bangka: a long low hull with an outrigger line.
	var hull := Rect2(boat_base - 94, water_y - 34, 188, 34)
	draw_colored_polygon(PackedVector2Array([
		Vector2(hull.position.x - 14, hull.position.y),
		Vector2(hull.end.x + 14, hull.position.y),
		Vector2(hull.end.x - 8, hull.end.y),
		Vector2(hull.position.x + 8, hull.end.y)]), Color("8A5A32"))
	draw_line(Vector2(hull.position.x - 26, hull.position.y + 10),
		Vector2(hull.end.x + 26, hull.position.y + 10), Color("C8A165"), 3.0)
	Sketch.person(self, Vector2(boat_base + 4, water_y - 34), Color("2F4F6F"),
		1.0, -1.0)
	# The student in the water, having stepped off toward the shore.
	Sketch.person(self, Vector2(student_base, water_y + 42), Color("7A3B3B"),
		1.0, 1.0)
	draw_line(Vector2(student_base - 22, water_y + 38),
		Vector2(student_base + 22, water_y + 38), Color(1, 1, 1, 0.35), 2.0)
	if bangka_force_n > 0.5:
		# Away from the left shore means the BOAT is pushed right and the
		# student is pushed left; _simulate_bangka uses the same convention
		# (a_boat = -dir, a_stud = +dir), so the arrows must not invert it.
		var boat_dir: float = 1.0 if push_right else -1.0
		var len_px: float = 44.0 + clampf(bangka_force_n / 300.0, 0.0, 1.0) * 96.0
		# Student's arrow room on the side it actually points to.
		var stud_len: float = minf(len_px, student_base - 26.0 if boat_dir > 0.0
			else size.x - 26.0 - student_base)
		var boat_start := Vector2(boat_base + (100.0 if boat_dir > 0.0 else -100.0),
			water_y - 58.0)
		len_px = minf(len_px, size.x - 24.0 - boat_start.x if boat_dir > 0.0
			else boat_start.x - 24.0)
		var stud_start := Vector2(student_base + (-14.0 if boat_dir > 0.0 else 14.0),
			water_y + 6.0)
		Sketch.arrow(self, boat_start, Vector2(boat_dir, 0), len_px, BLUE, "", 5.0, 11)
		Sketch.arrow(self, stud_start, Vector2(-boat_dir, 0), stud_len, ORANGE, "", 5.0, 11)
		_chip("boat: %d N" % int(bangka_force_n),
			Vector2(boat_start.x + boat_dir * len_px * 0.5, boat_start.y - 16.0), BLUE)
		_chip("student: %d N" % int(bangka_force_n),
			Vector2(stud_start.x - boat_dir * stud_len * 0.5, stud_start.y - 16.0), ORANGE)
	Sketch.plate(self, Vector2(w - 296, 12), "BOAT MASS",
		"%.0f kg" % boat_mass_kg, BLUE, 140.0)
	Sketch.plate(self, Vector2(w - 150, 12), "STUDENT MASS",
		"%.0f kg" % student_mass_kg, ORANGE, 140.0)
	Sketch.plate(self, Vector2(w - 296, 58), "PUSH FORCE",
		"%d N %s" % [int(bangka_force_n), "→" if push_right else "←"], GOLD.darkened(0.2), 140.0)
	Sketch.plate(self, Vector2(w - 150, 58), "BOAT SPEED",
		"%.2f m/s" % absf(boat_v_m_s), GREEN, 140.0)
	Sketch.plate(self, Vector2(w - 296, 104), "STUDENT SPEED",
		"%.2f m/s" % absf(student_v_m_s), RED, 140.0)
	_note(w, h, "The push acts on both: equal forces, opposite directions, different masses.")

# ------------------------------------------------------------------ scenery

## Sky and distant hills.
##
## Built from a band gradient rather than two flat rectangles: the first
## capture showed a hard, pale seam across the middle of the hills where the
## two bands met, which read as a rendering fault behind every scene. The hills
## are sampled half-ellipses so their silhouette is curved rather than a flat
## triangle, and they stay low-contrast so the apparatus remains the subject.
func _sky(w: float, h: float, ground_y: float) -> void:
	var bands: int = 26
	var band_h: float = ground_y / float(bands)
	for i in bands:
		var t: float = float(i) / float(bands - 1)
		var c: Color = Color("9CD4EA").lerp(Color("EDF7F8"), t)
		draw_rect(Rect2(0.0, band_h * float(i), w, band_h + 1.0), c)
	# Sun and two soft clouds, so the empty upper third is not a blank field.
	draw_circle(Vector2(w * 0.84, ground_y * 0.17), 24.0, Color(1.0, 0.96, 0.78, 0.85))
	draw_circle(Vector2(w * 0.84, ground_y * 0.17), 16.0, Color(1.0, 0.99, 0.90, 0.9))
	for cl in [Vector2(w * 0.20, ground_y * 0.20), Vector2(w * 0.55, ground_y * 0.13)]:
		draw_circle(cl, 13.0, Color(1, 1, 1, 0.55))
		draw_circle(cl + Vector2(16, 4), 10.0, Color(1, 1, 1, 0.45))
		draw_circle(cl + Vector2(-15, 5), 9.0, Color(1, 1, 1, 0.40))
	_hill(w * 0.22, w * 0.34, ground_y * 0.34, ground_y, Color("AECFBC"))
	_hill(w * 0.62, w * 0.42, ground_y * 0.28, ground_y, Color("A6C6B2"))
	_hill(w * 0.95, w * 0.30, ground_y * 0.24, ground_y, Color("B2D1BE"))

## A sampled half-ellipse hill sitting on `base_y`.
func _hill(cx: float, rx: float, ry: float, base_y: float, colour: Color) -> void:
	var pts := PackedVector2Array()
	var steps: int = 30
	for i in steps + 1:
		var t: float = float(i) / float(steps)
		var x: float = cx - rx + 2.0 * rx * t
		var k: float = 1.0 - pow((x - cx) / maxf(rx, 1.0), 2.0)
		pts.append(Vector2(x, base_y - ry * sqrt(maxf(k, 0.0))))
	pts.append(Vector2(cx + rx, base_y))
	pts.append(Vector2(cx - rx, base_y))
	draw_colored_polygon(pts, colour)

## A small market stall in the back of the kariton scene.
func _stall(base: Vector2, body_w: float, body_h: float) -> void:
	draw_rect(Rect2(base.x, base.y - body_h, body_w, body_h), Color("B8A98E"))
	draw_colored_polygon(PackedVector2Array([
		Vector2(base.x - 5, base.y - body_h),
		Vector2(base.x + body_w * 0.5, base.y - body_h - 18),
		Vector2(base.x + body_w + 5, base.y - body_h)]), Color("8C5A43"))
	draw_rect(Rect2(base.x + 8, base.y - body_h + 8, body_w - 16, 12),
		Color("D9C9A8"))

## A cream chip with an accent border: force labels over busy scenery.
func _chip(text: String, centre: Vector2, accent: Color) -> void:
	var font := ThemeDB.fallback_font
	var tw: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
	var rw: float = tw + 12.0
	var rect := Rect2(
		clampf(centre.x - rw * 0.5, 4.0, size.x - rw - 4.0),
		centre.y - 10.0, rw, 19.0)
	draw_rect(rect, Color(1.0, 0.98, 0.92, 0.94))
	draw_rect(rect, accent, false, 1.5)
	draw_string(font, Vector2(rect.position.x + 6.0, rect.position.y + 14.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 11, accent.darkened(0.25))

func _note(w: float, h: float, text: String) -> void:
	# The bottom chip strip owns the last ~34 px, so the note sits above it.
	draw_string(ThemeDB.fallback_font, Vector2(14, h - 92), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("FFF8E8"))
