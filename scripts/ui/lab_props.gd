class_name LabProps
extends RefCounted

## The shared 2.5D props: the lab cart and the wall.
##
## =========================================================================
## WHY PROPS ARE SHARED
## =========================================================================
##
## The Second Law lab and the Second Law quiz were both going to need a cart,
## and the Third Law pair both needed a wall. Drawn twice, they would have
## drifted within a release - which is the "separate visual styles for each
## law" failure in miniature. So there is exactly one cart and one wall, and
## every surface that shows one calls the same function.
##
## The treatment is the approved First Law one, taken from `vehicle_renderer`:
##
##   contact shadow  ->  solid body colour  ->  darker lower shade
##                   ->  lighter top highlight  ->  rounded silhouette
##                   ->  wheels with hub and spokes
##
## No black outline on the props, because the approved bus has none and an
## outline on a vehicle reads as a sticker pasted over the scene. The figure
## keeps its outline (`passenger_art` draws one) so the character still reads
## against the bodywork it is standing against.

## Body colours. Deliberately in the bus's warm family so a cart and a bus are
## visibly the same world.
const CART_BODY := Color("E8563F")
const CART_TOP := Color("F5795F")
const CART_BOTTOM := Color("B33A28")
const CART_LIP := Color("FFE9C9")
const CART_RIM := Color("8A5A2E")
const CARGO_A := Color("E0A15C")
const CARGO_B := Color("D08A44")
const TYRE := Color("1B1E27")
const HUB := Color("9AA3B2")
const SPOKE := Color("5A6274")

const WALL_FACE := Color("B4705A")
const WALL_EDGE := Color("8E5340")
const WALL_MORTAR := Color("9A5C49")
const WALL_CAP := Color("C98C72")

## One cart, grounded on `ground_y`, centred on `cx`.
##
## `w`/`h` are the chassis box in pixels. `roll` is the wheel angle in radians
## and comes from the body's own displacement, so the wheels turn because the
## cart covered ground. `cargo` is how many blocks are stacked in the tray, which
## the lab takes from the cart's real mass so the picture and the inertia agree.
static func draw_cart(ci: CanvasItem, cx: float, ground_y: float, w: float, h: float,
		roll: float, cargo: int = 0, wheel_r: float = -1.0) -> void:
	if ci == null or w <= 0.0 or h <= 0.0:
		return
	var wr: float = wheel_r if wheel_r > 0.0 else h * 0.36
	# Wheel centres sit a wheel radius above the contact line, the same way the
	# bus renderer seats its own wheels off the drawn body rather than off the
	# control's bottom edge. Seating by the contact line is what stops a vehicle
	# hovering over the asphalt.
	var wheel_y: float = ground_y - wr
	var body_top: float = wheel_y - h
	var left: float = cx - w * 0.5

	RefUI.contact_shadow(ci, cx, ground_y, w * 0.52, h)

	# Cargo first, so the tray lip overlaps it and the blocks read as contained.
	if cargo > 0:
		var bw: float = w * 0.20
		var bh: float = h * 0.62
		for b in mini(cargo, 4):
			var bx: float = left + w * 0.16 + float(b) * (bw + 2.0)
			ci.draw_rect(Rect2(bx, body_top - bh, bw, bh),
				CARGO_A if b % 2 == 0 else CARGO_B)
			ci.draw_rect(Rect2(bx, body_top - bh, bw, bh), CART_RIM, false, 1.5)
	# Lower skirt first, then the body over it: that is the same layering the
	# bus uses and it is what gives the box volume without a gradient.
	ci.draw_rect(Rect2(left, body_top + h * 0.66, w, h * 0.34), CART_BOTTOM)
	ci.draw_rect(Rect2(left, body_top, w, h), CART_BODY)
	ci.draw_rect(Rect2(left, body_top, w, h * 0.28), CART_TOP)
	ci.draw_rect(Rect2(left, body_top, w, maxf(1.0, h * 0.06)), CART_LIP)
	# A soft vertical sheen, so the flat side is not a dead rectangle.
	ci.draw_rect(Rect2(left + w * 0.06, body_top + h * 0.30, w * 0.10, h * 0.34),
		Color(1, 1, 1, 0.16))
	# Push handle at the tail: the thing a student's hands are actually on. It
	# is what turns "a box next to a person" into "a person pushing a cart".
	var hy: float = body_top - h * 0.34
	ci.draw_rect(Rect2(left - w * 0.02, hy, maxf(1.5, w * 0.035), h * 0.34),
		ThemeFactory.COLORS["charcoal_700"])
	ci.draw_rect(Rect2(left - w * 0.09, hy - maxf(1.5, h * 0.10), w * 0.13,
		maxf(2.0, h * 0.11)), CART_BOTTOM)
	ci.draw_rect(Rect2(left - w * 0.09, hy - maxf(1.5, h * 0.10), w * 0.13,
		maxf(1.0, h * 0.04)), CART_LIP)

	_wheel(ci, Vector2(cx - w * 0.30, wheel_y), wr, roll)
	_wheel(ci, Vector2(cx + w * 0.30, wheel_y), wr, roll)

## Wheel with tyre, rim, spokes and hub. Same construction as the bus's wheel,
## so a cart on the road and a bus on the road are obviously the same game.
static func _wheel(ci: CanvasItem, c: Vector2, r: float, roll: float) -> void:
	ci.draw_circle(c, r, TYRE)
	ci.draw_circle(c, r * 0.54, HUB)
	for i in 4:
		var a: float = roll + TAU * float(i) / 4.0
		var d := Vector2(cos(a), sin(a))
		ci.draw_line(c - d * r * 0.46, c + d * r * 0.46, SPOKE,
			maxf(1.4, r * 0.13), true)
	ci.draw_circle(c, r * 0.20, CART_BOTTOM)

## The wall the Third Law student pushes, as a real object: a face, a shaded
## right return, a capping course and a contact shadow where it meets the
## ground. Flat brick rectangles alone read as a background tile.
static func draw_wall(ci: CanvasItem, x: float, top_y: float, w: float,
		h: float) -> void:
	if ci == null or w <= 0.0 or h <= 0.0:
		return
	var ground_y: float = top_y + h
	# Ambient occlusion where the wall meets the pavement, so it has weight.
	RefUI.contact_shadow(ci, x + w * 0.5, ground_y, w * 0.62, h)

	ci.draw_rect(Rect2(x, top_y, w, h), WALL_FACE)
	# Shaded return on the far side: the only depth cue a flat wall needs.
	ci.draw_rect(Rect2(x + w * 0.74, top_y, w * 0.26, h), WALL_EDGE)
	# Capping course.
	ci.draw_rect(Rect2(x - w * 0.05, top_y - h * 0.05, w * 1.10, h * 0.06), WALL_CAP)
	ci.draw_rect(Rect2(x - w * 0.05, top_y - h * 0.05, w * 1.10, maxf(1.0, h * 0.012)),
		WALL_EDGE)

	var rows := 6
	for r in rows:
		var y: float = top_y + h * float(r) / float(rows)
		ci.draw_line(Vector2(x, y), Vector2(x + w, y), WALL_MORTAR, 2.0)
		var off: float = 0.0 if r % 2 == 0 else w * 0.5
		ci.draw_line(Vector2(x + off, y), Vector2(x + off, y + h / float(rows)),
			WALL_MORTAR, 2.0)
	# Harsher mortar on the shaded return, so the two planes separate.
	ci.draw_line(Vector2(x + w * 0.74, top_y), Vector2(x + w * 0.74, ground_y),
		WALL_EDGE, 3.0)

## A force arrow with its magnitude, drawn on the body it acts ON.
##
## `RefUI.force_arrow` is the shared primitive; this wraps it so a lab can say
## "put an ACTION arrow on the wall, pointing away from the student" in one
## line and get the identical arrow the Third Law discussion page draws.
static func action_arrow(ci: CanvasItem, from: Vector2, dir: Vector2, length: float,
		col: Color, label: String) -> void:
	RefUI.force_arrow(ci, from, dir, length, col, label)

## Where the cart's push handle is, in the caller's coordinates, given the cart's
## centre x and chassis size. The student's hand is placed on this, so the two
## cannot disagree about where the cart is held.
static func handle_point(cx: float, body_top: float, w: float,
		h: float) -> Vector2:
	return Vector2(cx - w * 0.5 - w * 0.025, body_top - h * 0.34)

## The equal/opposite badge: a compact "= / =" plate that names the magnitude on
## BOTH bodies. It exists so the pair can be shown as one fact rather than two
## arrows the learner has to measure against each other with a ruler.
static func draw_pair_badge(ci: CanvasItem, centre: Vector2, force_n: float,
		font: Font, font_size: int = 13) -> void:
	var text := "%d N  =  %d N" % [int(force_n), int(force_n)]
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var box := Rect2(centre.x - w * 0.5 - 8.0, centre.y - font_size - 5.0,
		w + 16.0, float(font_size) + 10.0)
	ci.draw_rect(box, Color(0.08, 0.11, 0.20, 0.88))
	ci.draw_rect(box, Color(1, 1, 1, 0.28), false, 1.0)
	ci.draw_string(font, Vector2(centre.x - w * 0.5, centre.y), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(1, 0.86, 0.4))
