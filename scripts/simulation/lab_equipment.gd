class_name LabEquipment
extends RefCounted

## The equipment the design's playground laboratories stand on the stage.
##
## ===========================================================================
## WHY THIS FILE EXISTS
## ===========================================================================
##
## The First Law, Second Law and Third Law laboratories already draw through
## one visual system: `LabScenery` paints the world, `LabProps` paints the cart
## and the wall, and both follow the treatment approved on the First Law bus
## (contact shadow -> solid body -> darker lower shade -> lighter top highlight
## -> no black outline on the object itself).
##
## The playground screen - sixteen variants across Sessions 1 to 5 - had never
## been brought into that system. It drew every object as the same grey box or
## the same orange circle, so a crate, a car, a bicycle and a sepak ball were
## four different experiments with one identical prop. This file is the rest of
## the system: one painter per kind of equipment, same layering, same palette
## family, same rule that nothing here computes physics.
##
## ===========================================================================
## THE RULES THIS FILE KEEPS
## ===========================================================================
##
## 1. PRESENTATION ONLY. Every number arrives as an argument. Nothing here
##    integrates, decides or remembers. The drawer hands over positions the
##    solver produced; if the body is not moving, the art is not moving.
## 2. NO CARTOON. No faces, no eyes, no smiles, no rubber-hose limbs, no
##    outlines around objects, no confetti. Equipment is drawn the way a
##    technical illustration draws it: silhouette, tonal separation, a contact
##    shadow, one highlight.
## 3. PROPORTION BEFORE DETAIL. A car is longer than a crate is longer than a
##    coin, and every silhouette is built from its real proportions first.
##    Detail (spokes, seams, planks) is added only where it identifies the
##    object.
## 4. NO NETWORK. Everything is vector geometry drawn in Godot. Nothing is
##    loaded, fetched or decoded at runtime.

## --- palette ---------------------------------------------------------------
## Neutral equipment greys and blues, so a prop never competes with the force
## arrows for attention. The arrows are the lesson; the equipment is the noun.
const STEEL := Color("B9C6D8")
const STEEL_TOP := Color("DCE6F2")
const STEEL_LOW := Color("8593A8")
const STEEL_EDGE := Color("5C6A80")
const DARK_METAL := Color("3A4356")
const WOOD := Color("C08A50")
const WOOD_TOP := Color("D9A86C")
const WOOD_LOW := Color("9A6A38")
const WOOD_EDGE := Color("7A5330")
const CRATE_GAP := Color("8A5F33")
const RUBBER := Color("1B1E27")
const GLASS := Color("2B4159")
const GLASS_HI := Color("5C7FA8")
const ORANGE_BODY := Color("E8563F")
const ORANGE_TOP := Color("F5795F")
const ORANGE_LOW := Color("B33A28")
const NAVY := Color("15406F")
const NAVY_LOW := Color("0E2C4C")
const SKIN_FREE := Color("2C3648")
## Ball families. Each is identified by its own surface, not by a face.
const BALL_BASE := Color("E8B34A")
const BALL_SEAM := Color("8A5F1E")
const TENNIS_BALL := Color("D7E94A")
const TENNIS_SEAM := Color("F2F7DC")
const BASKETBALL := Color("D4772C")
const BASKETBALL_SEAM := Color("2A1B10")
const SEPAK_BODY := Color("EDE6D2")
const SEPAK_WEAVE := Color("8FA37E")
const COIN := Color("E7C24B")
const COIN_EDGE := Color("B08E22")
const PAPER := Color("F5F1E6")
const PAPER_EDGE := Color("C9C2B0")

## ===========================================================================
## Wheeled and boxed equipment
## ===========================================================================

## A wooden shipping crate: plank face, darker return, batten cross.
## `cx` is the centre, `ground_y` the line it stands on.
static func draw_crate(ci: CanvasItem, cx: float, ground_y: float,
		w: float, h: float, load_blocks: int = 0) -> void:
	if ci == null or w <= 0.0 or h <= 0.0:
		return
	var left: float = cx - w * 0.5
	var top: float = ground_y - h
	RefUI.contact_shadow(ci, cx, ground_y, w * 0.54, h)

	# Load on top first, so the crate's top edge overlaps its base.
	if load_blocks > 0:
		var bw: float = w * 0.26
		var bh: float = h * 0.42
		for b in mini(load_blocks, 3):
			var bx: float = left + w * 0.10 + float(b) * (bw + 3.0)
			ci.draw_rect(Rect2(bx, top - bh, bw, bh), WOOD_TOP)
			ci.draw_rect(Rect2(bx, top - bh, bw, bh), WOOD_EDGE, false, 1.2)

	ci.draw_rect(Rect2(left, top, w, h), WOOD)
	ci.draw_rect(Rect2(left, top, w, h * 0.20), WOOD_TOP)
	ci.draw_rect(Rect2(left, ground_y - h * 0.16, w, h * 0.16), WOOD_LOW)
	# Right return: the single depth cue a box needs.
	ci.draw_rect(Rect2(left + w * 0.84, top, w * 0.16, h), WOOD_LOW)
	# Batten cross, the way a real crate is braced.
	ci.draw_line(Vector2(left + 2.0, top + 2.0),
		Vector2(left + w * 0.84 - 2.0, ground_y - 2.0), WOOD_EDGE, 3.0, true)
	ci.draw_line(Vector2(left + 2.0, ground_y - 2.0),
		Vector2(left + w * 0.84 - 2.0, top + 2.0), WOOD_EDGE, 3.0, true)
	ci.draw_rect(Rect2(left, top, w * 0.84, h), Color(0, 0, 0, 0.0), false, 1.5)

## A road vehicle, side view: bonnet, cabin, glass, two wheels, arch shadows.
## `braking` adds the lit brake lamp, which is a read-out of the lab's own
## braking state and never a timer.
static func draw_car(ci: CanvasItem, cx: float, ground_y: float,
		w: float, h: float, braking: bool = false) -> void:
	if ci == null or w <= 0.0 or h <= 0.0:
		return
	var left: float = cx - w * 0.5
	var wheel_r: float = h * 0.30
	var wheel_y: float = ground_y - wheel_r
	var body_top: float = wheel_y - h * 0.72

	RefUI.contact_shadow(ci, cx, ground_y, w * 0.52, h)

	# Wheels first, body over them: the arches then sit on the tyre, not behind.
	_wheel(ci, Vector2(left + w * 0.22, wheel_y), wheel_r, 0.0)
	_wheel(ci, Vector2(left + w * 0.78, wheel_y), wheel_r, 0.0)

	# Lower sills, then the main body, then the cabin - the same stacking order
	# LabProps uses for the cart.
	ci.draw_rect(Rect2(left, body_top + h * 0.52, w, h * 0.40), NAVY_LOW)
	ci.draw_rect(Rect2(left, body_top + h * 0.30, w, h * 0.44), NAVY)
	ci.draw_rect(Rect2(left, body_top + h * 0.30, w, h * 0.10),
		Color("2E5E9E"))
	# Soft sheen down the flank.
	ci.draw_rect(Rect2(left + w * 0.06, body_top + h * 0.42,
		w * 0.06, h * 0.30), Color(1, 1, 1, 0.14))

	# Cabin: a trapezoid roofline, so the silhouette reads as a car and not as
	# a second box stacked on the first.
	var cabin := PackedVector2Array([
		Vector2(left + w * 0.26, body_top + h * 0.32),
		Vector2(left + w * 0.36, body_top),
		Vector2(left + w * 0.70, body_top),
		Vector2(left + w * 0.80, body_top + h * 0.32),
	])
	ci.draw_colored_polygon(cabin, NAVY)
	ci.draw_line(Vector2(left + w * 0.36, body_top),
		Vector2(left + w * 0.70, body_top), Color("4E7BB4"), 2.0)
	# Glass: front and rear panes, separated by the B-pillar.
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(left + w * 0.30, body_top + h * 0.28),
		Vector2(left + w * 0.39, body_top + h * 0.05),
		Vector2(left + w * 0.52, body_top + h * 0.05),
		Vector2(left + w * 0.52, body_top + h * 0.28),
	]), GLASS)
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(left + w * 0.55, body_top + h * 0.28),
		Vector2(left + w * 0.55, body_top + h * 0.05),
		Vector2(left + w * 0.67, body_top + h * 0.05),
		Vector2(left + w * 0.75, body_top + h * 0.28),
	]), GLASS.lightened(0.12))
	ci.draw_rect(Rect2(left + w * 0.52, body_top + h * 0.05,
		w * 0.03, h * 0.23), NAVY_LOW)
	# Headlamp and brake lamp.
	ci.draw_rect(Rect2(left + w * 0.94, body_top + h * 0.44,
		w * 0.05, h * 0.13), Color("F3E7C6"))
	ci.draw_rect(Rect2(left, body_top + h * 0.44, w * 0.04, h * 0.13),
		Color("E2453B") if braking else Color("9E2C24"))

## A bicycle, side view: two wheels, frame triangles, fork, saddle, bar.
## No rider: the lab's subject is the machine and the forces on it, and a
## riderless bicycle keeps the picture honest about what is being measured.
static func draw_bike(ci: CanvasItem, cx: float, ground_y: float,
		w: float, h: float) -> void:
	if ci == null or w <= 0.0 or h <= 0.0:
		return
	var left: float = cx - w * 0.5
	var wheel_r: float = h * 0.42
	var wheel_y: float = ground_y - wheel_r
	var rear := Vector2(left + wheel_r, wheel_y)
	var front := Vector2(left + w - wheel_r, wheel_y)
	var bb := Vector2(lerpf(rear.x, front.x, 0.42), wheel_y - h * 0.12)
	var seat := Vector2(lerpf(rear.x, front.x, 0.30), wheel_y - h * 0.66)
	var head := Vector2(lerpf(rear.x, front.x, 0.80), wheel_y - h * 0.62)

	RefUI.contact_shadow(ci, cx, ground_y, w * 0.5, h * 0.6)
	_wheel(ci, rear, wheel_r, 0.0, 6)
	_wheel(ci, front, wheel_r, 0.0, 6)

	var tube: float = maxf(2.5, h * 0.09)
	# Frame: seat tube, down tube, top tube, chain stay, fork.
	ci.draw_line(bb, seat, ORANGE_BODY, tube, true)
	ci.draw_line(bb, head, ORANGE_BODY, tube, true)
	ci.draw_line(seat, head, ORANGE_BODY, tube, true)
	ci.draw_line(rear, bb, DARK_METAL, tube * 0.8, true)
	ci.draw_line(head, front, DARK_METAL, tube * 0.8, true)
	# Saddle and handlebar.
	ci.draw_line(seat + Vector2(-h * 0.12, -2.0),
		seat + Vector2(h * 0.14, -2.0), DARK_METAL, 4.0, true)
	ci.draw_line(head, head + Vector2(h * 0.10, -h * 0.12), DARK_METAL, 3.5, true)
	ci.draw_line(head + Vector2(h * 0.02, -h * 0.12),
		head + Vector2(h * 0.16, -h * 0.12), DARK_METAL, 3.5, true)
	# Chainring.
	ci.draw_circle(bb, h * 0.10, DARK_METAL)
	ci.draw_circle(bb, h * 0.04, STEEL)

## ===========================================================================
## Balls and small objects
## ===========================================================================

## One ball. `kind` picks the surface, because the surface IS the object:
## a sepak takraw ball is woven, a basketball has channels, a tennis ball has
## a curved seam, a plain ball is the generic laboratory body.
static func draw_ball(ci: CanvasItem, centre: Vector2, r: float,
		kind: String = "plain") -> void:
	if ci == null or r <= 1.0:
		return
	var base: Color = BALL_BASE
	var seam: Color = BALL_SEAM
	match kind:
		"basketball":
			base = BASKETBALL
			seam = BASKETBALL_SEAM
		"tennis":
			base = TENNIS_BALL
			seam = TENNIS_SEAM
		"sepak":
			base = SEPAK_BODY
			seam = SEPAK_WEAVE
		"coin":
			base = COIN
			seam = COIN_EDGE
		_:
			pass

	if kind == "coin":
		# A coin seen edge-on-ish: an ellipse with a milled rim, so it does not
		# read as a flat sticker.
		_draw_ellipse(ci, centre, r, r * 0.62, base)
		_draw_ellipse(ci, centre + Vector2(0.0, r * 0.14), r, r * 0.62,
			COIN_EDGE)
		_draw_ellipse(ci, centre, r * 0.98, r * 0.60, base)
		_draw_ellipse(ci, centre, r * 0.55, r * 0.32, base.lightened(0.22))
		return

	ci.draw_circle(centre, r, base)
	match kind:
		"basketball":
			# The four channels of a regulation ball.
			ci.draw_arc(centre, r, -PI * 0.5, PI * 0.5, 20, seam, maxf(1.5, r * 0.10))
			ci.draw_arc(centre, r, PI * 0.5, PI * 1.5, 20, seam, maxf(1.5, r * 0.10))
			ci.draw_line(centre + Vector2(-r, 0.0), centre + Vector2(r, 0.0),
				seam, maxf(1.4, r * 0.09), true)
		"tennis":
			# The curved felt seam, two arcs bending in opposite directions.
			ci.draw_arc(centre + Vector2(-r * 0.55, 0.0), r * 0.95,
				-PI * 0.42, PI * 0.42, 18, seam, maxf(1.4, r * 0.11))
			ci.draw_arc(centre + Vector2(r * 0.55, 0.0), r * 0.95,
				PI - PI * 0.42, PI + PI * 0.42, 18, seam, maxf(1.4, r * 0.11))
		"sepak":
			# Woven rattan panels: a hexagonal lattice over the sphere.
			for i in 6:
				var a: float = TAU * float(i) / 6.0
				ci.draw_arc(centre, r * 0.72, a, a + PI * 0.62, 12, seam,
					maxf(1.2, r * 0.09))
			ci.draw_arc(centre, r * 0.34, 0.0, TAU, 16, seam, maxf(1.2, r * 0.08))
		_:
			ci.draw_arc(centre, r, 0.0, TAU, 24, STEEL_EDGE, maxf(1.4, r * 0.08))
	# One highlight, upper left: the single light source the whole app uses.
	ci.draw_circle(centre + Vector2(-r * 0.32, -r * 0.34), r * 0.30,
		Color(1, 1, 1, 0.28))
	ci.draw_arc(centre, r, 0.0, TAU, 28, Color(0, 0, 0, 0.35),
		maxf(1.0, r * 0.06))

## The coin of the inertia bench, with its own turn and its landed attitude.
##
## `spin` is the angle the scene's presentation layer has turned the coin
## through. Mid-air the face is foreshortened by that angle, so the coin visibly
## turns over as it falls; once it has settled (`landed`) it is the flat milled
## disc the rest of the app already uses for a coin. Nothing here computes a
## position or a velocity - both arrive from the solver-facing snapshot.
static func draw_coin(ci: CanvasItem, centre: Vector2, r: float,
		spin: float = 0.0, landed: bool = false) -> void:
	if ci == null or r <= 1.0:
		return
	if landed:
		# Flat on the bottom of the glass: the same edge-on treatment as the
		# generic coin, so a resting coin is never a different object.
		_draw_ellipse(ci, centre, r, r * 0.62, COIN)
		_draw_ellipse(ci, centre + Vector2(0.0, r * 0.14), r, r * 0.62,
			COIN_EDGE)
		_draw_ellipse(ci, centre, r * 0.98, r * 0.60, COIN)
		_draw_ellipse(ci, centre, r * 0.55, r * 0.32, COIN.lightened(0.22))
		return
	# In the air the face is an ellipse whose width is the cosine of the turn:
	# face-on at 0, a thin sliver when edge-on. The minimum keeps the object
	# visible at 10-14 px, where a truly zero-width coin would disappear.
	var face_w: float = maxf(r * 0.16, r * absf(cos(spin)))
	var face_h: float = r * 0.92
	_draw_ellipse(ci, centre, face_w, face_h, COIN)
	_draw_ellipse(ci, centre + Vector2(0.0, r * 0.06), face_w * 0.86,
		face_h * 0.86, COIN.lightened(0.18))
	# The milled rim is only visible when the face is more than edge-on.
	if face_w > r * 0.30:
		ci.draw_arc(centre, face_w, 0.0, TAU, 24, COIN_EDGE,
			maxf(1.0, r * 0.10))
	# A single strike line so the turn reads at a glance.
	if face_w > r * 0.55:
		ci.draw_line(centre + Vector2(-face_w * 0.42, 0.0),
			centre + Vector2(face_w * 0.42, 0.0),
			Color(1.0, 0.95, 0.74, 0.55), 1.2)
	# One highlight, upper left, matching every other prop's light source.
	ci.draw_circle(centre + Vector2(-face_w * 0.30, -face_h * 0.34),
		maxf(1.0, r * 0.16), Color(1, 1, 1, 0.30))

## The lower body of a coupled pair: the card under a coin, the paper under a
## book. Drawn as a thin sheet lying on the contact line, because that is what
## it is - and its length is the model's own COUPLED_LENGTH_M.
static func draw_sheet(ci: CanvasItem, cx: float, ground_y: float,
		w: float, thickness: float = 6.0, label: String = "") -> void:
	if ci == null or w <= 0.0:
		return
	var left: float = cx - w * 0.5
	RefUI.contact_shadow(ci, cx, ground_y, w * 0.5, thickness * 4.0)
	ci.draw_rect(Rect2(left, ground_y - thickness, w, thickness), PAPER)
	ci.draw_rect(Rect2(left, ground_y - thickness, w, thickness), PAPER_EDGE,
		false, 1.0)
	ci.draw_rect(Rect2(left, ground_y - thickness, w, maxf(1.0, thickness * 0.3)),
		Color(1, 1, 1, 0.7))
	if not label.is_empty():
		plate(ci, Vector2(left, ground_y + 6.0), label, HORIZONTAL_ALIGNMENT_LEFT)

## A closed book standing in for the upper body of the object-at-rest lab.
static func draw_book(ci: CanvasItem, cx: float, ground_y: float,
		w: float, h: float) -> void:
	if ci == null or w <= 0.0 or h <= 0.0:
		return
	var left: float = cx - w * 0.5
	var top: float = ground_y - h
	RefUI.contact_shadow(ci, cx, ground_y, w * 0.52, h)
	# Pages between the boards.
	ci.draw_rect(Rect2(left, top, w, h), PAPER)
	ci.draw_rect(Rect2(left + w * 0.06, top, w * 0.94, h), Color("9E4A42"))
	ci.draw_rect(Rect2(left, top, w, h * 0.16), Color("B85A50"))
	ci.draw_rect(Rect2(left, top + h * 0.84, w, h * 0.16), Color("7E3A34"))
	# Spine band and a title rule: enough to read as a book, not a brick.
	ci.draw_rect(Rect2(left, top, maxf(3.0, w * 0.08), h), Color("7E3A34"))
	ci.draw_line(Vector2(left + w * 0.28, top + h * 0.34),
		Vector2(left + w * 0.80, top + h * 0.34), Color(1, 1, 1, 0.55), 2.0)
	ci.draw_line(Vector2(left + w * 0.28, top + h * 0.56),
		Vector2(left + w * 0.66, top + h * 0.56), Color(1, 1, 1, 0.35), 2.0)

## ===========================================================================
## Bodies in the air
## ===========================================================================

## The falling body of the vertical lab: a skydiver in a stable belly-down
## attitude, drawn as a technical figure (helmet, torso, limbs at fixed
## angles). No face - the lab measures weight and drag, not a character.
static func draw_skydiver(ci: CanvasItem, centre: Vector2, w: float) -> void:
	if ci == null or w <= 0.0:
		return
	var s: float = w
	RefUI.contact_shadow(ci, centre.x, centre.y + s * 0.62, s * 0.42, s * 0.5)
	# Canopy: a drogue chute above, which is what makes the drag arrow read as
	# acting on something physical rather than on a box.
	ci.draw_arc(Vector2(centre.x, centre.y - s * 0.66), s * 0.42, PI, TAU, 22,
		NAVY, 4.0)
	ci.draw_line(Vector2(centre.x - s * 0.40, centre.y - s * 0.66),
		Vector2(centre.x - s * 0.14, centre.y - s * 0.20), STEEL_EDGE, 1.5)
	ci.draw_line(Vector2(centre.x + s * 0.40, centre.y - s * 0.66),
		Vector2(centre.x + s * 0.14, centre.y - s * 0.20), STEEL_EDGE, 1.5)
	# Torso.
	ci.draw_rect(Rect2(centre.x - s * 0.20, centre.y - s * 0.22,
		s * 0.40, s * 0.44), SKIN_FREE)
	ci.draw_rect(Rect2(centre.x - s * 0.20, centre.y - s * 0.22,
		s * 0.40, s * 0.12), Color("3E4A60"))
	# Limbs, symmetric, spread against the air.
	for sign_x in [-1.0, 1.0]:
		ci.draw_line(Vector2(centre.x + sign_x * s * 0.16, centre.y - s * 0.12),
			Vector2(centre.x + sign_x * s * 0.46, centre.y - s * 0.02),
			SKIN_FREE, maxf(3.0, s * 0.10), true)
		ci.draw_line(Vector2(centre.x + sign_x * s * 0.14, centre.y + s * 0.20),
			Vector2(centre.x + sign_x * s * 0.38, centre.y + s * 0.40),
			SKIN_FREE, maxf(3.0, s * 0.11), true)
	# Helmet.
	ci.draw_circle(Vector2(centre.x, centre.y - s * 0.32), s * 0.14,
		Color("46536B"))
	ci.draw_arc(Vector2(centre.x, centre.y - s * 0.32), s * 0.14, 0.0, TAU, 18,
		Color(0, 0, 0, 0.4), 1.5)

## ===========================================================================
## Tug-of-war
## ===========================================================================

## Both teams and the rope, drawn from the ribbon's own position.
##
## `offset_m` is how far the ribbon has been pulled from centre; the figures are
## placed from it, so the picture moves only because the solver moved.
## The figures are signage pictograms - head, torso, planted legs - not
## characters: the lab is about the net force, and a cheering cartoon team
## would be decoration the physics does not support.
static func draw_tug(ci: CanvasItem, left_x: float, right_x: float,
		ground_y: float, offset_px: float, team_a_n: float, team_b_n: float,
		fig_h: float = 80.0) -> void:
	if ci == null or right_x <= left_x:
		return
	var h: float = fig_h
	# The rope, taut, with the marker ribbon at the knot.
	var rope_y: float = ground_y - h * 0.66
	ci.draw_line(Vector2(left_x, rope_y), Vector2(right_x, rope_y),
		Color("8B6B45"), 4.0, true)
	# Marker ribbon at the knot, which is the thing the whole lab measures.
	var ribbon_x: float = clampf((left_x + right_x) * 0.5 + offset_px,
		left_x + 8.0, right_x - 8.0)
	ci.draw_line(Vector2(ribbon_x, rope_y - h * 0.16),
		Vector2(ribbon_x, rope_y + h * 0.16), Color("E2453B"), 3.0, true)
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(ribbon_x, rope_y - h * 0.16),
		Vector2(ribbon_x + 18.0, rope_y - h * 0.06),
		Vector2(ribbon_x, rope_y + h * 0.04),
	]), Color("E2453B"))

	# Three figures a side, standing behind the rope with their arms on it:
	# a line of people holding a rope, drawn from the same pictogram alphabet
	# a wayfinding sign uses.
	for side in [-1.0, 1.0]:
		for i in 3:
			var base_x: float = ribbon_x + side * (34.0 + float(i) * 34.0)
			if base_x < left_x + 10.0 or base_x > right_x - 10.0:
				continue
			_pictogram_person(ci, Vector2(base_x, ground_y), h * 0.72,
				-side, 0.30)
	# The teams' sides match the arrows on the knot: Team A's pull is the
	# POSITIVE direction (the solver's F_net = F_A - F_B moves the ribbon
	# toward +x when Team A wins), so Team A stands on the +x end and Team B
	# on the -x end. With the plates the other way round the stronger team
	# visibly lost the ribbon - it slid toward the OTHER side's label.
	plate(ci, Vector2(left_x, ground_y + 12.0),
		"TEAM B  %.0f N" % team_b_n, HORIZONTAL_ALIGNMENT_LEFT)
	plate(ci, Vector2(right_x, ground_y + 12.0),
		"TEAM A  %.0f N" % team_a_n, HORIZONTAL_ALIGNMENT_RIGHT)

## One signage pictogram: head, torso, two planted legs, arms forward on the
## rope. `lean` tilts the whole figure into the pull.
static func _pictogram_person(ci: CanvasItem, at: Vector2, height: float,
		facing: float, lean: float) -> void:
	var hh: float = height
	var head_r: float = hh * 0.11
	var hip := Vector2(at.x, at.y - hh * 0.44)
	var shoulder := Vector2(at.x + facing * hh * 0.10 * tan(clampf(lean, 0.0, 0.6)),
		at.y - hh * 0.80)
	# Legs, braced.
	ci.draw_line(hip, Vector2(hip.x - facing * hh * 0.20, at.y), SKIN_FREE,
		maxf(3.0, hh * 0.12), true)
	ci.draw_line(hip, Vector2(hip.x + facing * hh * 0.22, at.y), SKIN_FREE,
		maxf(3.0, hh * 0.12), true)
	# Torso.
	ci.draw_line(hip, shoulder, SKIN_FREE, maxf(4.0, hh * 0.16), true)
	# Arms reaching to the rope.
	ci.draw_line(shoulder, Vector2(shoulder.x + facing * hh * 0.30,
		shoulder.y + hh * 0.14), SKIN_FREE, maxf(3.0, hh * 0.10), true)
	# Head.
	ci.draw_circle(Vector2(shoulder.x + facing * hh * 0.05,
		shoulder.y - head_r * 1.3), head_r, SKIN_FREE)

## ===========================================================================
## Shared primitives used by the painters above
## ===========================================================================

## Wheel: tyre, rim, spokes, hub. The same construction as `LabProps._wheel`,
## so a bicycle, a crate trolley and a bus on the road share one idea of what a
## wheel looks like.
static func _wheel(ci: CanvasItem, c: Vector2, r: float, roll: float,
		spokes: int = 4) -> void:
	if r <= 1.0:
		return
	ci.draw_circle(c, r, RUBBER)
	ci.draw_circle(c, r * 0.56, STEEL)
	for i in spokes:
		var a: float = roll + TAU * float(i) / float(spokes)
		var d := Vector2(cos(a), sin(a))
		ci.draw_line(c - d * r * 0.48, c + d * r * 0.48, STEEL_EDGE,
			maxf(1.2, r * 0.12), true)
	ci.draw_circle(c, r * 0.18, STEEL_EDGE)

## A road vehicle from directly above, for the plan view the circular-motion
## lab uses: body, glass, roof line, four wheels. `heading` is the direction it
## is pointing, radians, so the body can be shown aligned with its own path.
static func draw_car_plan(ci: CanvasItem, centre: Vector2, w: float, h: float,
		heading: float = 0.0) -> void:
	if ci == null or w <= 0.0 or h <= 0.0:
		return
	ci.draw_set_transform(centre, heading, Vector2.ONE)
	# Wheels, under the bodywork. Coordinates are relative to the transform's
	# origin, which is the car's own centre - not to its top-left corner, which
	# is what put two of them floating above the roof.
	for wx in [-w * 0.30, w * 0.30]:
		for wy in [-h * 0.38, h * 0.38]:
			ci.draw_rect(Rect2(wx - w * 0.08, wy - h * 0.10,
				w * 0.16, h * 0.20), RUBBER)
	# Body with a rounded nose and tail.
	var left := Vector2(-w * 0.5, -h * 0.5)
	var body := Rect2(left, Vector2(w, h))
	ci.draw_rect(body, NAVY)
	ci.draw_rect(Rect2(body.position.x, body.position.y, body.size.x,
		h * 0.22), Color("2E5E9E"))
	ci.draw_rect(Rect2(body.position.x, body.position.y + h * 0.78,
		body.size.x, h * 0.22), NAVY_LOW)
	# Windscreen and rear glass.
	ci.draw_rect(Rect2(left.x + w * 0.56, left.y + h * 0.10,
		w * 0.16, h * 0.80), GLASS)
	ci.draw_rect(Rect2(left.x + w * 0.26, left.y + h * 0.14,
		w * 0.10, h * 0.72), GLASS.lightened(0.10))
	# Roof panel and a single highlight down the near flank.
	ci.draw_rect(Rect2(left.x + w * 0.38, left.y + h * 0.16,
		w * 0.17, h * 0.68), NAVY_LOW)
	ci.draw_rect(Rect2(left.x + w * 0.04, left.y + h * 0.10,
		w * 0.18, h * 0.12), Color(1, 1, 1, 0.14))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

## A flat ellipse, used for coins and rounded forms.
static func _draw_ellipse(ci: CanvasItem, centre: Vector2, rx: float, ry: float,
		col: Color, steps: int = 26) -> void:
	var pts := PackedVector2Array()
	for i in steps:
		var a: float = TAU * float(i) / float(steps)
		pts.append(centre + Vector2(cos(a) * rx, sin(a) * ry))
	ci.draw_colored_polygon(pts, col)

## A dark read-out plate with light text, anchored by its top-left corner.
## Every label on a stage goes through this: text drawn straight onto a road or
## a sky is unreadable at 800x480, which is the resolution the layout audit
## measures.
static func plate(ci: CanvasItem, at: Vector2, text: String,
		align: int = HORIZONTAL_ALIGNMENT_LEFT, font_size: int = 11,
		col: Color = Color("EDF2FA")) -> void:
	if text.is_empty():
		return
	var font := ThemeFactory.font(&"bold")
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
		font_size).x
	var box := Rect2(at.x, at.y, w + 12.0, float(font_size) + 8.0)
	if align == HORIZONTAL_ALIGNMENT_RIGHT:
		box.position.x = at.x - box.size.x
	elif align == HORIZONTAL_ALIGNMENT_CENTER:
		box.position.x = at.x - box.size.x * 0.5
	ci.draw_rect(box, Color(0.06, 0.09, 0.16, 0.86))
	ci.draw_rect(box, Color(1, 1, 1, 0.22), false, 1.0)
	ci.draw_string(font, Vector2(box.position.x + 6.0,
		box.position.y + float(font_size) + 3.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)
