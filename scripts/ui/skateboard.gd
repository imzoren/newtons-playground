extends Control

## Reusable skateboard for the Third Law scene and the Discussion
## illustration (brief sections 8, 9, 10, 13, 14, 28).
##
## One board definition shared by both screens, so the lesson and the
## simulation cannot show different physics. It owns:
##
##   BOARD
##   |- Deck (grip surface, where the feet stand)
##   |- Front wheel  - rolls from displacement / radius
##   |- Rear wheel   - rolls from displacement / radius
##   `- Contact shadow, derived from the wheel contact points
##
## ## Rolling is never a constant
##
## `advance(dx)` integrates: `roll += dx / wheel_radius`. That is the real
## no-slip relation (theta = s / r), so a board that moves forward rolls
## forward, a board that rolls back rolls back, and a stationary board has
## stationary wheels. Driving the wheels with a fixed rotation rate instead
## made them spin while the board sat still, and spin backwards when it
## coasted away.

## Board length as a fraction of the control's width.
const LEN_FRAC := 0.30
## Wheel radius as a fraction of the board length.
const WHEEL_FRAC := 0.075
## Deck thickness.
const DECK_FRAC := 0.030
## How far the deck sits above the wheel contact line, as a fraction of the
## wheel radius. A real board's deck clears the ground by roughly the wheel
## radius; this keeps the trucks plausible instead of a floating plank.
const CLEAR_FRAC := 0.72

## Board length in PIXELS, when the caller knows it. Zero means "derive it from
## the control's width", which is what the two-pane diagram wants.
##
## It exists because `LEN_FRAC` scales with the CONTROL, and the Third Law stage
## gives this board a full-width control: the deck came out 198 px long, nearly
## a third of the screen and half again as long as the student standing on it. A
## board is about half a person's height, and only the caller knows the person's
## height, so the caller states the length.
var length_override: float = 0.0

## Horizontal position of the board's centre, in this control's coordinates.
var board_x: float = 0.0
## The ground line: the y the tyre bottoms rest on.
var ground_y: float = 0.0
## Accumulated wheel rotation, radians.
var roll: float = 0.0
## 0 = upright, positive = nose up. Used for the settle after a push.
var pitch: float = 0.0
## Painted deck colour.
var deck_color: Color = Color("2FA98F")

var _len: float = 0.0
var _r: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

## Board metrics for the current control size.
func _metrics() -> void:
	_len = length_override if length_override > 0.0 else size.x * LEN_FRAC
	_r = _len * WHEEL_FRAC

## The board's drawn length, px. Exposed so a caller can size a figure against it.
func length_px() -> float:
	_metrics()
	return _len

## Wheel radius in control pixels.
func wheel_radius() -> float:
	_metrics()
	return _r

## Distance from the board centre to a wheel's contact patch, in pixels.
func wheelbase() -> float:
	_metrics()
	return _len * 0.30

## Y of the deck's top surface - where a foot must be planted.
func deck_y() -> float:
	_metrics()
	return ground_y - _r * CLEAR_FRAC

## Moves the board and rolls the wheels by the true no-slip relation.
##
## `dx` is the signed horizontal displacement this frame, in pixels, and is
## expected to come from the simulation's velocity, never from a decorative
## timer.
func advance(dx: float) -> void:
	_metrics()
	board_x += dx
	# theta = s / r. Sign follows the direction of travel automatically.
	roll += dx / maxf(_r, 0.5)

## Resets to an exact initial state: position, wheel rotation and pitch all go
## to a known value, rather than being left wherever the last run ended.
func reset_to(x: float, gy: float) -> void:
	board_x = x
	ground_y = gy
	roll = 0.0
	pitch = 0.0
	queue_redraw()

## Where a foot should be planted for a given stance fraction along the deck.
## `t` = 0 is the tail (rear), 1 is the nose (front).
func foot_point(t: float) -> Vector2:
	_metrics()
	var half: float = _len * 0.5
	return Vector2(board_x - half + _len * t, deck_y())

func _draw() -> void:
	_metrics()
	# Guard on the ground line as well as the length: with a zero-height parent
	# the ground solves to 0 and the board drew itself along the very top of
	# the stage, leaving a second copy stranded above the real one.
	if _len <= 0.0 or ground_y <= 0.0 or size.y <= 0.0:
		return
	var half: float = _len * 0.5
	var deck_h: float = _len * DECK_FRAC
	var dy: float = deck_y() - ground_y
	# Pitch tips the deck about its centre; the wheels stay on the ground,
	# which is what a board settling on its trucks actually does.
	var lift: float = sin(pitch) * _len * 0.30

	# Contact shadow, anchored to the wheel contact points.
	RefUI.contact_shadow(self, board_x, ground_y, _len * 0.46, _len)

	# Rear wheel, deck, front wheel - back to front.
	_wheel(Vector2(board_x - wheelbase(), ground_y))
	_wheel(Vector2(board_x + wheelbase(), ground_y))

	# Deck: a tapered plank with a lighter grip top and a darker underside.
	var dy_pitch: float = lift
	draw_line(Vector2(board_x - half, dy_pitch - dy + deck_h * 0.5),
		Vector2(board_x + half, dy_pitch - dy + deck_h * 0.5),
		deck_color.darkened(0.34), deck_h * 0.55, true)
	draw_line(Vector2(board_x - half, dy_pitch - dy),
		Vector2(board_x + half, dy_pitch - dy), deck_color, deck_h, true)
	# Nose and tail kick up slightly, so the silhouette reads as a skateboard.
	draw_line(Vector2(board_x - half, dy_pitch - dy),
		Vector2(board_x - half * 1.04, dy_pitch - dy - deck_h * 0.9),
		deck_color, deck_h * 0.7, true)
	draw_line(Vector2(board_x + half, dy_pitch - dy),
		Vector2(board_x + half * 1.04, dy_pitch - dy - deck_h * 0.9),
		deck_color, deck_h * 0.7, true)

	# Trucks: a short axle stub under each wheel.
	for sx in [-1.0, 1.0]:
		var wx: float = board_x + sx * wheelbase()
		draw_line(Vector2(wx, dy_pitch - dy + deck_h * 0.4),
			Vector2(wx, ground_y - _r * 0.35), Color(1, 1, 1, 0.55), 2.0)

## One wheel, rotated by the accumulated roll so the spokes track travel.
func _wheel(c: Vector2) -> void:
	draw_circle(c, _r, Color("1B1E27"))
	draw_circle(c, _r * 0.58, Color("9AA3B2"))
	# Spokes: the visible proof that the wheel is rolling and by how much.
	for i in 4:
		var a: float = roll + TAU * float(i) / 4.0
		draw_line(c, c + Vector2(cos(a), sin(a)) * _r * 0.55,
			Color("5A6274"), maxf(1.0, _r * 0.16))
	draw_circle(c, _r * 0.16, Color("3A3F4C"))
