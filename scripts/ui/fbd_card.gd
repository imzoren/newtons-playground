extends Control
class_name FBDCard

## Reusable free-body diagram card (WP-11).
##
## A flat card showing, for ONE object: its weight W (down), the normal force
## N (up), and the force from its interaction partner. The source describes
## these as "cards" (session 8 row 7: "Isolated Free-Body Diagrams (FBDs):
## Side-by-side FBD cards for both objects ... showing normal force (N),
## weight (W), and opposing action-reaction force vectors"), so a flat
## diagram is exactly what the source asks for.
##
## The session 8 lecture is the rule this card obeys:
## "Isolate each object: Draw separate diagrams for Object A and Object B.
## Never put the action and reaction forces on the same single FBD if they act
## on different bodies!" - so a card shows ONLY the forces that act on its own
## object, and never the partner's.
##
## Every value on the card is handed in by the laboratory from the live bodies
## and the live force, so the picture cannot disagree with the physics.

## Title printed at the top of the card, e.g. "FBD of Passenger". A card is
## re-titled when the learner switches experiment, and a plain variable would
## change the string without repainting: the card kept the previous body's name.
var title: String = "":
	set(value):
		title = value
		queue_redraw()
## Weight magnitude, N (drawn downward).
var weight_n: float = 0.0
## Normal force magnitude, N (drawn upward).
var normal_n: float = 0.0
## The interaction force on THIS object, N. Its sign sets the direction:
## negative is leftward, positive is rightward.
var force_n: float = 0.0
## Caption printed under the diagram.
var caption: String = ""

const C_WEIGHT := Color("C23A41")
const C_NORMAL := Color("1D4F91")
const C_FORCE := Color("E8964F")
const C_FRAME := Color(0.20, 0.22, 0.30)
const C_INK := Color(0.12, 0.14, 0.20)

func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w <= 4.0 or h <= 4.0:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.97, 0.97, 0.99))
	draw_rect(Rect2(Vector2.ZERO, size), C_FRAME, false, 1.5)
	var font: Font = ThemeDB.fallback_font
	if not title.is_empty():
		draw_string(font, Vector2(4.0, 12.0), title,
			HORIZONTAL_ALIGNMENT_LEFT, w - 8.0, 10, C_FRAME)

	# The card is split into a title line, a drawing area and a values line.
	# The drawing area is what is left, so an arrow tag can never land on the
	# values: a raw px-per-newton scale put a truck's 58 800 N weight 32 000 px
	# below a 110 px card and its "W" tag over the numbers.
	var plot_top: float = 14.0
	# Side-by-side cards (the Third Law pairs) are about 85 px wide, which
	# cannot hold "N 58800 N   W 58800 N   F 500 N" on one line. Those cards
	# print the reading on two lines instead of clipping it.
	var narrow: bool = w < 200.0
	var values_h: float = 22.0 if narrow else 14.0
	var plot_bottom: float = h - values_h
	var cx: float = w * 0.5
	var cy: float = (plot_top + plot_bottom) * 0.5
	var bw: float = minf(w * 0.34, 30.0)
	var bh: float = minf(plot_bottom - plot_top - 8.0, 26.0)
	draw_rect(Rect2(cx - bw * 0.5, cy - bh * 0.5, bw, bh), Color(0.72, 0.76, 0.84))
	draw_rect(Rect2(cx - bw * 0.5, cy - bh * 0.5, bw, bh), C_FRAME, false, 1.0)

	# The arrow scale is AUTO-FITTED to this card: its largest vertical force
	# fills the drawing area and the others are drawn in proportion to it.
	# A fixed px-per-newton scale cannot serve bodies from a 10 g coin (0.1 N)
	# to a 6 t truck (58 800 N): at 0.55 px/N the coin's own weight was 0.05 px,
	# so the card printed "W 0.10 N" over an empty box, and the truck's arrows
	# were 32 000 px below the card. Within a card the lengths stay
	# proportional; across cards the printed values are the comparison, which
	# is why they are on the card.
	var avail_v: float = minf(cy - plot_top, plot_bottom - cy) - 16.0
	var avail_h: float = w * 0.5 - 30.0
	var max_v: float = maxf(weight_n, normal_n)
	var scale_v: float = 1.0
	if max_v > 0.0:
		scale_v = maxf(2.0, avail_v) / max_v
	var scale_h: float = 1.0
	if absf(force_n) > 0.5:
		scale_h = maxf(2.0, avail_h) / absf(force_n)
	# Weight, downward.
	_draw_arrow(Vector2(cx, cy), Vector2(0, 1), weight_n * scale_v, C_WEIGHT, "W")
	# Normal, upward.
	_draw_arrow(Vector2(cx, cy), Vector2(0, -1), normal_n * scale_v, C_NORMAL, "N")
	# The interaction force, sideways, only when there is one.
	if absf(force_n) > 0.5:
		_draw_arrow(Vector2(cx, cy), Vector2(signf(force_n), 0),
			absf(force_n) * scale_h, C_FORCE, "F")
	# The values, so the picture is also a reading. A coin's weight is 0.1 N,
	# and "W 0 N" would read as no weight at all, so small forces keep decimals.
	var biggest: float = maxf(max_v, absf(force_n))
	var decimals: int = 2 if biggest > 0.0 and biggest < 10.0 else 0
	var values: String = ("N %." + str(decimals) + "f N   W %." + str(decimals)
		+ "f N   F %." + str(decimals) + "f N") % [
			normal_n, weight_n, force_n]
	if narrow:
		values = ("N %." + str(decimals) + "f   W %." + str(decimals)
			+ "f\nF %." + str(decimals) + "f N") % [
				normal_n, weight_n, force_n]
		draw_multiline_string(font, Vector2(4.0, h - 14.0), values,
			HORIZONTAL_ALIGNMENT_LEFT, w - 8.0, 8, -1, C_INK)
	else:
		draw_string(font, Vector2(4.0, h - (5.0 if caption.is_empty() else 15.0)),
			values, HORIZONTAL_ALIGNMENT_LEFT, w - 8.0, 9, C_INK)
	# A narrow card has no room for a third line; its two value lines are the
	# reading and no caller on that layout supplies a caption.
	if not caption.is_empty() and not narrow:
		draw_string(font, Vector2(4.0, h - 2.0), caption,
			HORIZONTAL_ALIGNMENT_LEFT, w - 8.0, 8, C_INK)

func _draw_arrow(origin: Vector2, dir: Vector2, length: float, color: Color,
		tag: String) -> void:
	if length <= 0.5:
		return
	var tip: Vector2 = origin + dir * length
	draw_line(origin, tip, color, 2.0)
	var head: float = 6.0
	var perp: Vector2 = Vector2(-dir.y, dir.x)
	draw_colored_polygon(PackedVector2Array([
		tip, tip - dir * head + perp * (head * 0.45),
		tip - dir * head - perp * (head * 0.45)]), color)
	draw_string(ThemeDB.fallback_font,
		origin + dir * (length + 9.0) + Vector2(-4.0, 4.0), tag,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 9, color)

## Hands the card its live values.
func set_values(normal: float, weight: float, force: float) -> void:
	normal_n = normal
	weight_n = weight
	force_n = force
	queue_redraw()
