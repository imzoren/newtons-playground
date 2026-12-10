class_name ThemeFactory
extends RefCounted

## The app's ONE colour-token table.
##
## The original values were transcribed from the client-approved `index.html`
## board (warm blush bodies, navy controls, an orange Concept board). The UI
## rebuild re-points the STRUCTURAL ramps to the approved midnight-blue /
## electric-blue / cyan / light-neutral direction while keeping every existing
## key, so the seventeen screens that already ask for `navy_*`, `blue_*` and
## `peach_*` move together instead of being edited one by one.
##
## The re-point is deliberately partial. Semantic material that owns its own
## redesign wave keeps its current values until that wave:
##
##   - lab furniture, lane/ground/crate colours      (simulation wave)
##   - quiz answer states and the worksheet pastels  (assessment wave)
##   - the Concept of the Day board orange/ink       (learning-screens wave)
##   - coral / orange / green semantic accents       (kept as accents)
##
## Nothing below is a new design system: these are the same keys, the same
## component builders and the same call sites with a coherent palette.

const COLORS := {
	# ---- navy framing / dark structure --------------------------------
	# Midnight page base and the two raised surfaces above it. The ramp is
	# deliberately close in value: depth comes from a 1-2px edge and a
	# restrained cast, not from large lightness jumps.
	"navy_900": Color("060D1B"),
	"navy_850": Color("0B1730"),
	"navy_800": Color("111C31"),
	"navy_700": Color("16294A"),
	"navy_600": Color("1F3A61"),
	"navy_500": Color("2B4A73"),
	"frame_edge": Color("040811"),

	# ---- blue primary / interactive -----------------------------------
	# `blue_600` is the canonical primary action. It is dark enough for white
	# button text to clear 4.5:1 (5.3:1) while still reading as electric blue.
	# `cyan_*` is the accent ramp: focus rims, current-level marks, progress.
	"navy_deep": Color("12294A"),
	"navy_pill_shadow": Color("0A1A30"),
	"navy_pill_shadow_deep": Color("06101F"),
	"blue_700": Color("0F5AAA"),
	"blue_600": Color("156BC8"),
	"blue_500": Color("2E86E0"),
	"blue_400": Color("57A3EE"),
	"blue_300": Color("7FBCF4"),
	"blue_200": Color("A9D2F8"),
	"blue_100": Color("D3E7FC"),
	"blue_50": Color("EDF5FE"),
	# A locked law card is the same navy, dimmed and desaturated.
	"blue_locked": Color("2A4A70"),
	"law_open_outline": Color("6FE3F0"),

	# ---- cyan accent (focus, current level, live readouts) ------------
	"cyan_700": Color("147A93"),
	"cyan_600": Color("1AA6BF"),
	"cyan_500": Color("35D6E8"),
	"cyan_400": Color("72E5F1"),
	"cyan_100": Color("D6F7FB"),

	# ---- teal onboarding environment ---------------------------------
	"teal_600": Color("2F6E69"),
	"teal_500": Color("3C8F88"),
	"teal_400": Color("5AA9A1"),
	"teal_300": Color("8AC4BC"),

	# ---- light-neutral content bodies --------------------------------
	# The former blush (`--pink`) ramp. Screens keep the key names; the values
	# are now the cool paper field the learning surfaces read on. `50/100` are
	# near-white, `500` is the page body, `600` is a border, not a fill.
	"peach_600": Color("C9D8E8"),
	"peach_500": Color("F1F6FC"),
	"peach_400": Color("E7EFF8"),
	"peach_300": Color("DCE7F3"),
	"peach_200": Color("F6FAFE"),
	"peach_100": Color("FBFDFF"),

	# ---- paper info cards ---------------------------------------------
	"paper": Color("FCFDFF"),
	"paper_border": Color("D5E1EE"),
	"paper_deep": Color("FFFFFF"),

	# ---- pale blue simulation workspace (--sky) -----------------------
	"pale_600": Color("C7DCF2"),
	"pale_500": Color("EAF2FA"),
	"pale_400": Color("EEF6FA"),
	"sky_panel": Color("EEF3F8"),
	"sky_panel_border": Color("9FB8CF"),
	"sky_control_border": Color("B9C7D2"),
	"sky_control_head": Color("DBE7EE"),
	"sky_inquiry": Color("E6EDF1"),
	"sky_play_top": Color("DCEBF3"),
	"grid_line": Color("D7E6F2"),

	# ---- charcoal / dark concept screen -------------------------------
	"charcoal_800": Color("1E2126"),
	"charcoal_700": Color("2E3138"),
	"charcoal_600": Color("3A3D44"),
	"charcoal_500": Color("565656"),
	# `.s4` is a deep navy gradient, not neutral charcoal.
	"concept_bg_top": Color("143867"),
	"concept_bg_bottom": Color("0C1D36"),
	# The Concept of the Day board itself.
	"board_orange": Color("E8964F"),
	"board_border": Color("7A3D10"),
	"board_ink": Color("2B1607"),
	"board_nail": Color("C2222C"),
	"board_rope": Color("1A1A1A"),

	# ---- road ----------------------------------------------------------
	"road_600": Color("2B2B2E"),
	"road_500": Color("3A3A3E"),
	"road_400": Color("4A4A50"),

	# ---- red accent (--red) --------------------------------------------
	# The ramp runs 700 -> 300 plus a `100` tint, which is the convention the
	# green ramp below already follows (700, 600, 500, 400, 300, 100).
	# `coral_100` was missing from the middle of the design system: the vehicle
	# renderer asked for it to draw a BRAKE LIGHT - brighter than the unlit
	# `coral_300` - and got `Invalid access to property or key 'coral_100'`
	# instead, once per redraw, on whichever screen happened to be driving a
	# braking vehicle. It is 50% toward white from `coral_300`, exactly as
	# `green_100` is 50% toward white from `green_300`.
	"coral_700": Color("B7363C"),
	"coral_600": Color("C23A41"),
	"coral_500": Color("D2434A"),
	"coral_400": Color("E06368"),
	"coral_300": Color("EE8C90"),
	"coral_100": Color("F7C6C8"),

	# ---- orange / gold highlights ---------------------------------------
	"orange_700": Color("D98030"),
	"orange_600": Color("E8964F"),
	"orange_500": Color("F2A857"),
	"orange_400": Color("F6C343"),
	"orange_300": Color("F8D277"),
	"orange_200": Color("FCE3A6"),
	"orange_100": Color("FDEBCB"),
	"badge_disc": Color("E8A33A"),

	# ---- green / states -------------------------------------------------
	"green_700": Color("1C7A34"),
	"green_600": Color("2F9E4F"),
	"green_500": Color("4CAF50"),
	"green_400": Color("8FE0A2"),
	"green_300": Color("B6E6A8"),
	"green_100": Color("D7F0D8"),

	# ---- quiz answer states (the reference's own ok / no pair) ---------
	"answer_ok_bg": Color("8FE0A2"),
	"answer_ok_border": Color("1C7A34"),
	"answer_no_bg": Color("FF9A9A"),
	"answer_no_border": Color("C9383F"),

	# ---- discussion worksheet pastels ----------------------------------
	# Five columns, one family, same lightness on purpose: the reference says so
	# in a comment and the columns are only separable because of it.
	"work_c1": Color("E4EDF7"),
	"work_c2": Color("E6F3E2"),
	"work_c3": Color("FBF2CF"),
	"work_c4": Color("FBE8D4"),
	"work_c5": Color("F1E4F0"),
	"work_problem": Color("FFF8EA"),
	"work_rule": Color("222222"),
	"work_answer_box": Color("FFF8D0"),

	# ---- lab furniture --------------------------------------------------
	"lane_grey": Color("51525A"),
	"lane_edge": Color("2B2B2E"),
	"lane_finish": Color("F4F4F4"),
	"ground_tan": Color("C9B48C"),
	"ground_edge": Color("6B5A3C"),
	"crate_brown": Color("B3773A"),
	"crate_edge": Color("6B3F14"),
	"ruler_ink": Color("3A2A10"),
	"terminal_bg": Color("0E1620"),
	"terminal_border": Color("555666"),
	"terminal_value": Color("7DFFB0"),
	"cart_a": Color("2A6FD6"),
	"cart_a_edge": Color("123F80"),
	"cart_b": Color("C9383F"),
	"cart_b_edge": Color("7F1218"),
	"car_red": Color("E0342B"),

	# ---- settings / switches --------------------------------------------
	"switch_off": Color("9AA7B3"),
	"switch_on": Color("2C8BE0"),
	"switch_knob": Color("FFFFFF"),

	# ---- illustration ---------------------------------------------------
	"bus_yellow": Color("F6C343"),
	"bus_yellow_dark": Color("D9A32B"),
	"bus_window": Color("BFE4F7"),
	"figure_blue": Color("3A7BC8"),
	"sky_top": Color("BBE3F5"),
	"grass": Color("6FC45A"),
	"grass_dark": Color("4E9C3C"),

	# ---- light-first game world (Wave 3) --------------------------------
	# The field every MENU screen sits on. Deliberately bright: the physics
	# identity comes from what is drawn on it, not from a dark backdrop.
	# Simulation viewports are the only place navy is allowed to dominate.
	"world_sky_top": Color("E8F5FF"),
	"world_sky_bottom": Color("FBFDFF"),
	"world_haze": Color("FFF3DA"),
	"world_orbit": Color("BEDFF7"),
	"world_orbit_soft": Color("D8ECFB"),
	"world_track": Color("CBE3F8"),
	"world_track_line": Color("8FBEE3"),
	"world_bench": Color("F1F7FD"),
	"world_bench_edge": Color("CFE2F3"),
	# Meaningful accents. `success` and `amber` are NOT the old lab `green_*`
	# and `orange_*` ramps: those stay owned by their own screens.
	"success_700": Color("1D7A4E"),
	"success_500": Color("2FA36B"),
	"success_100": Color("E4F6EC"),
	"amber_600": Color("C97A11"),
	"amber_500": Color("F2A33C"),
	"amber_100": Color("FFF2DE"),

	# ---- neutrals --------------------------------------------------------
	"white": Color("FFFFFF"),
	"cream": Color("F8FBFF"),
	"off_white": Color("F7FAFC"),
	"ink": Color("0F1B2D"),
	"ink_note": Color("16385F"),
	"text_dark": Color("0F1B2D"),
	"text_body": Color("16233A"),
	"text_muted": Color("56657C"),
	"text_light": Color("EDF2FA"),
	"text_on_dark": Color("F3F8F8"),
	"shadow": Color(0, 0, 0, 0.28),
}

const FONT_PATHS := {
	"regular": "res://assets/branding/fonts/Nunito-400.ttf",
	"semibold": "res://assets/branding/fonts/Nunito-600.ttf",
	"bold": "res://assets/branding/fonts/Nunito-700.ttf",
	"extrabold": "res://assets/branding/fonts/Nunito-800.ttf",
	"black": "res://assets/branding/fonts/Nunito-900.ttf",
}

## Targeted fallback for the codepoints Nunito does not carry.
##
## Nunito is Latin-only (230 glyphs). The Splash formula dressing uses Greek
## capitals (Σ, Δ) and subscripts (₁, ₂), and the app's wider corpus uses µ, π,
## λ, θ, × and ÷. Godot's `allow_system_fallback` does not rescue these in an
## exported build: it asks the HOST platform's font stack, and Android's
## fallback chain, while it usually covers Greek, is neither guaranteed nor
## versioned with this app - so the same formula could render in a different face
## on a different handset.
##
## This font is a subset (about 3 KB) of **Noto Sans**, a SIL OFL 1.1 design
## (see `assets/branding/fonts/OFL.txt`), built with:
##
##     pyftsubset NotoSans-Regular.ttf --output-file=GreekSymbols.ttf \
##         --unicodes='U+0394,U+03A3,U+03A9,U+03B8,U+03BB,U+03BC,U+03C0,\
## U+00D7,U+00F7,U+2081,U+2082'
##
## Noto Sans was chosen because its Greek metrics are designed for scientific
## use and it is freely redistributable - including subsets - under the SIL Open
## Font License, version 1.1, which the app can therefore ship without any
## additional obligation beyond retaining `OFL.txt`.
##
## Two rules keep this honest:
##   * It is wired as a *fallback* on the primary fonts only, and only those
##     fonts serve the formula dressing - the UI face does not change, and not a
##     single other glyph on any screen is affected.
##   * It is added by code (`font()`), never marked `fallbacks=[]` in an
##     `.import` file: Godot rewrites `.import` files on a full rescan, and a
##     fallback registered only there disappears the next time it does.
const GREEK_FALLBACK := "res://assets/branding/fonts/GreekSymbols.ttf"

## ---------------------------------------------------------------- typography
## Centralized type scale. Sizes are at the 1280x720 design height; screens scale
## them by their own `k` factor.
##   game_title   - Newton's Playground wordmark / splash title
##   screen_title - a screen's own name (INERTIA, QUIZ, SETTINGS)
##   bar          - the italic section bar (SELECT LAW'S, SETTINGS, lab titles)
##   section      - a block heading inside a screen
##   body         - running text and descriptions
##   button       - every button label
##   score        - XP / points / quiz score (heaviest weight)
##   pill         - the navy pill title on a definition / concept card
const FONT_SIZES := {
	"game_title": 54,
	"screen_title": 30,
	"bar": 22,
	"section": 21,
	"body": 16,
	"button": 15,
	"score": 19,
	"label": 15,
	"small": 13,
	"tiny": 11,
	"xp": 20,
	"pill": 30,
}

## Font weight that pairs with each role, so callers never guess.
const FONT_WEIGHTS := {
	"game_title": &"black",
	"screen_title": &"black",
	"bar": &"black",
	"section": &"bold",
	"body": &"regular",
	"button": &"extrabold",
	"score": &"black",
	"label": &"semibold",
	"small": &"regular",
	"tiny": &"bold",
	"xp": &"black",
	"pill": &"black",
}

## ------------------------------------------------------------- spacing scale
## Centralized spacing scale. Screens use these instead of hand-picked pixel
## values so density stays consistent.
const SPACE := {
	"xs": 4,
	"sm": 8,
	"md": 14,
	"lg": 22,
	"xl": 32,
	"xxl": 48,
}

## Screen-edge inset used by every full-screen page.
const SCREEN_MARGIN := 18

## Minimum touch target for any interactive control (Android + mouse).
##
## 44 px is the FLOOR. It is what every control must clear, and what the
## layout audit enforces on every button it finds.
const TOUCH_MIN := 44

## Touch target for a PRIMARY control: the back arrow, the gear, the
## speaker, the header's activity icons.
##
## These are the controls a learner aims at with a thumb while holding the
## phone in one hand, so they get 48 x 48 - the size the brief asks for -
## even when the drawn glyph inside them is smaller.
const TOUCH_PRIMARY := 48

## ------------------------------------------------------------- radius scale
## ONE corner-radius scale for the whole application.
##
## The approved reference is built from HARD colour blocks with deliberate
## outlines, so this scale deliberately stops short of "soft": `md` is the
## default for a control surface, `lg` is the canonical button skin, and only a
## genuinely circular shape (a switch track, a progress bar) uses `pill`.
##
## `none` is not "unstyled": a square-cornered plate is the reference's own
## default for label chips, worksheet cells and lab buttons.
##
## A component with a shape the scale cannot express - the reference's 34px law
## card, for instance - keeps that one number beside itself and is listed in
## `doc/ui-design-decisions.md`; inventing a scale entry for a single component
## would turn the scale into a list of exceptions.
const RADIUS := {
	"none": 0,
	"xs": 4,
	"sm": 6,
	"md": 8,
	"lg": 10,
	"xl": 14,
	"pill": 999,
}

## ------------------------------------------------------------- stroke scale
## Outline widths. In the reference the outline is part of a component's
## identity rather than a decoration - a plate is BOUNDED, a banner is RULED -
## so the widths are tokens as well.
const STROKE := {
	"none": 0,
	"hairline": 1,
	"thin": 2,
	"rule": 3,
	"heavy": 4,
	"focus": 5,
}

## ---------------------------------------------------------- elevation scale
## Depth is a HARD offset shadow, never a soft glow: a raised surface casts a
## short downward shadow and compresses towards the page when pressed.
##   size   - shadow radius in design pixels
##   offset - downward displacement in design pixels
##   alpha  - opacity of the shadow colour
## `flat` is the disabled / resting-on-the-page state.
##
## The alphas are restrained on purpose: on the midnight field a 0.28 cast reads
## as a black halo. Depth is carried mostly by surface value and a hairline.
const SHADOW := {
	"flat":    {"size": 0, "offset": 0.0, "alpha": 0.0},
	"raised":  {"size": 5, "offset": 2.0, "alpha": 0.20},
	"hover":   {"size": 7, "offset": 2.8, "alpha": 0.22},
	"pressed": {"size": 2, "offset": 0.6, "alpha": 0.16},
}

## ---------------------------------------------------------- semantic roles
## A semantic layer over COLORS: this is the contract a screen should ask for,
## so a role can be re-pointed in ONE place instead of editing every call site.
## Every value is a COLORS key, so this layer cannot invent a colour that the
## approved palette does not already own.
const ROLE := {
	# existing keys - repointed through COLORS, never removed
	"page": "peach_500",
	"page_lab": "pale_500",
	"panel": "paper",
	"panel_edge": "paper_border",
	"chrome": "navy_850",
	"bar": "blue_600",
	"bar_deep": "navy_deep",
	"text": "ink",
	"text_muted": "text_muted",
	"text_on_dark": "white",
	"action": "blue_600",
	"action_edge": "blue_700",
	"action_secondary": "navy_700",
	"action_danger": "coral_500",
	"action_danger_edge": "coral_700",
	"action_reward": "orange_400",
	"action_reward_edge": "orange_600",
	"focus": "blue_600",
	"locked": "blue_locked",
	# semantic surface roles added in the UI rebuild. These let a dark game
	# field and a readable light learning surface coexist without either one
	# calling a raw ramp key.
	"page_deep": "navy_900",
	"surface": "navy_850",
	"surface_raised": "navy_800",
	"surface_line": "navy_600",
	"accent": "blue_600",
	"accent_hover": "blue_500",
	"accent_soft": "cyan_500",
	"text_primary": "white",
	"text_secondary": "blue_100",
	"success": "green_400",
	"warning": "orange_400",
	"locked_surface": "navy_800",
	"locked_text": "blue_200",
	# light-first world roles (Wave 3). The names describe the ROLE on screen,
	# not a colour, so later waves can move the values without touching screens.
	"world": "world_sky_bottom",
	"world_field": "world_sky_top",
	"world_line": "world_bench_edge",
	"world_track": "world_track",
	"world_ink": "text_dark",
	"positive": "success_500",
	"positive_deep": "success_700",
	"positive_soft": "success_100",
	"attention": "amber_500",
	"attention_deep": "amber_600",
	"attention_soft": "amber_100",
}

## ------------------------------------------------- interactive press feedback
const PRESS_SCALE := 0.97

## Size of a square icon button (back arrow, gear).
##
## 48, not 44: a square icon button is always a primary navigation
## control, and the brief asks for 48 dp on those.
const ICON_BTN := 48

## Resolves a type role to its pixel size at design scale `k`.
static func fs(role: String, k: float = 1.0) -> int:
	return maxi(9, int(round(float(FONT_SIZES.get(role, FONT_SIZES["body"])) * k)))

## Resolves a type role to its paired font weight.
static func fw(role: String) -> StringName:
	return FONT_WEIGHTS.get(role, &"regular")

## Resolves a spacing role at design scale `k`.
static func sp(role: String, k: float = 1.0) -> int:
	return maxi(1, int(float(SPACE.get(role, SPACE["md"])) * k))

## Resolves a radius role to pixels. Radii are NOT scaled by `k`: a corner is
## an optical weight, and scaling it with the screen made the same button look
## sharper on a small phone than on a large one.
static func radius(role: String) -> int:
	return int(RADIUS.get(role, RADIUS["md"]))

## Resolves a stroke role to pixels (also unscaled, for the same reason).
static func stroke(role: String) -> int:
	return int(STROKE.get(role, STROKE["thin"]))

## Resolves an elevation role to its size/offset/alpha record.
static func shadow(role: String) -> Dictionary:
	return SHADOW.get(role, SHADOW["raised"])

## Applies one elevation role to a StyleBoxFlat and returns it, so a builder
## reads `ThemeFactory.apply_shadow(sb, "raised")` instead of restating the
## same three shadow properties differently. `alpha` overrides the role's
## opacity for the surfaces that need a heavier cast (icon buttons).
static func apply_shadow(sb: StyleBoxFlat, role: String, alpha: float = -1.0) -> StyleBoxFlat:
	var e: Dictionary = shadow(role)
	sb.shadow_size = int(e["size"])
	sb.shadow_offset = Vector2(0.0, float(e["offset"]))
	var a: float = float(e["alpha"]) if alpha < 0.0 else alpha
	sb.shadow_color = Color(0, 0, 0, a)
	return sb

## Resolves a semantic role to its colour. An unknown name falls through to
## COLORS, so `role("blue_600")` and `c("blue_600")` agree.
static func role(name: String) -> Color:
	return c(str(ROLE.get(name, name)))

static func c(key: String) -> Color:
	return COLORS.get(key, COLORS["text_dark"])

## Process-wide cache of loaded fonts so `font()` never touches the resource
## cache on the hot path. Every screen calls this; paying `load()` and the
## fallback-array rebuild on every call was real work on 60 fps screens.
static var _font_cache: Dictionary = {}

static func font(weight: StringName = &"regular") -> Font:
	if _font_cache.has(weight):
		return _font_cache[weight]
	var path: String = FONT_PATHS.get(weight, FONT_PATHS["regular"])
	var f := load(path) as Font
	if f != null:
		# The Greek/math fallback, attached in code. See GREEK_FALLBACK.
		f.fallbacks = [GreekFallback()]
	_font_cache[weight] = f
	return f

## The single instance of the subset, so `font()` does not hand out a new
## FontFile per call. Static because every weight shares it.
static var _greek_fallback: Font = null

static func GreekFallback() -> Font:
	if _greek_fallback == null:
		_greek_fallback = load(GREEK_FALLBACK) as Font
	return _greek_fallback

## The reference sets its section bars and lab titles in an ITALIC SERIF face
## ("italic 800 22px Georgia"), and that contrast against the sans body text is
## a deliberate part of the board's voice - a chalkboard heading over a printed
## worksheet.
##
## The project ships Nunito only, and it is not a redistributable-pairing with a
## serif, so the reference face is reproduced rather than approximated by a
## different family: the heaviest Nunito weight, emboldened slightly and
## sheared. A `FontVariation` is used instead of a second font file so there is
## exactly one typeface in the APK, the result is identical on every device, and
## nothing depends on a system serif being present (which is not guaranteed on
## Android and would silently fall back to a plain sans).
const SLANT := 0.20

static var _slab_cache: Dictionary = {}

## The italic-serif display face used by every section bar, law card and lab
## title. Cached because a FontVariation is expensive to build and these are
## asked for once per label.
static func font_slab(embolden: float = 0.06) -> Font:
	var key := "%.3f" % embolden
	if _slab_cache.has(key):
		return _slab_cache[key]
	var fv := FontVariation.new()
	fv.base_font = font(&"black")
	fv.variation_embolden = embolden
	fv.variation_transform = Transform2D(Vector2(1, 0), Vector2(SLANT, 1), Vector2.ZERO)
	_slab_cache[key] = fv
	return fv

static func build_theme() -> Theme:
	var t := Theme.new()
	t.default_font = font(&"regular")
	t.default_base_scale = 1.0
	t.set_color("font_color", "Label", COLORS["text_body"])
	t.set_color("font_color", "Button", COLORS["white"])
	t.set_color("font_color_hover", "Button", COLORS["white"])
	t.set_color("font_color_pressed", "Button", COLORS["white"])
	t.set_color("font_disabled_color", "Button", Color(1, 1, 1, 0.5))
	_style_buttons(t)
	_style_panels(t)
	_style_labels(t)
	return t

static func _style_buttons(t: Theme) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = COLORS["blue_600"]
	normal.set_corner_radius_all(8)
	normal.content_margin_left = 22
	normal.content_margin_right = 22
	normal.content_margin_top = 10
	normal.content_margin_bottom = 10
	normal.border_width_bottom = 3
	normal.border_color = COLORS["navy_pill_shadow"]

	var hover := normal.duplicate()
	hover.bg_color = COLORS["blue_500"]

	var pressed := normal.duplicate()
	pressed.bg_color = COLORS["navy_deep"]
	pressed.content_margin_top = 12
	pressed.content_margin_bottom = 8

	var disabled := normal.duplicate()
	disabled.bg_color = Color(0.45, 0.5, 0.62, 0.6)
	disabled.border_color = Color(0.45, 0.5, 0.62, 0.6)

	t.set_stylebox("normal", "Button", normal)
	t.set_stylebox("hover", "Button", hover)
	t.set_stylebox("pressed", "Button", pressed)
	t.set_stylebox("disabled", "Button", disabled)
	t.set_font("font", "Button", font(&"extrabold"))
	t.set_font_size("font_size", "Button", FONT_SIZES["button"])

static func _style_panels(t: Theme) -> void:
	var card := StyleBoxFlat.new()
	card.bg_color = COLORS["paper"]
	card.set_corner_radius_all(4)
	card.content_margin_left = 20
	card.content_margin_right = 20
	card.content_margin_top = 16
	card.content_margin_bottom = 16
	card.border_width_left = 2
	card.border_color = COLORS["paper_border"]
	t.set_stylebox("panel", "PanelContainer", card)

static func _style_labels(t: Theme) -> void:
	t.set_font("font", "Label", font(&"regular"))
	t.set_font_size("font_size", "Label", FONT_SIZES["body"])

static func make_panel(bg: Color, radius: int = 6, margin: int = 20,
		border: Color = Color(0, 0, 0, 0), border_w: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = margin
	sb.content_margin_right = margin
	sb.content_margin_top = margin - 4
	sb.content_margin_bottom = margin - 4
	if border_w > 0:
		sb.border_width_left = border_w
		sb.border_width_right = border_w
		sb.border_width_top = border_w
		sb.border_width_bottom = border_w
		sb.border_color = border
	return sb

static func make_button_style(bg: Color, border: Color, radius: int = 6) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	sb.border_width_bottom = 3
	sb.border_color = border
	return sb
