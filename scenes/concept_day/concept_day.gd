extends Control

## CONCEPT OF THE DAY - the physics classroom display board.
##
## One centered board on a deep-blue wall:
##
##   - a deep blue wall with a soft glow behind the board and a subtle grid
##   - a gold-framed pale paper board with a blue inner hairline
##   - a hanging ribbon: two visible ropes from two attachment pegs, a royal
##     blue body with gold borders, the concept term centred in it and its
##     pronunciation control at the right
##   - the official definition on a light-blue reading panel, large and dark
##     navy, centred in the panel, with physics keywords marked in soft yellow
##     or cyan highlighter
##   - Newton, the pointing mascot, standing to the LEFT of the board and
##     sliding in on entrance, slightly overlapping the board's left edge
##   - the CONCEPT OF THE DAY banner above the board
##   - one large blue-and-gold TAP TO CONTINUE plate below the board, with a
##     gold chevron badge and ray fans
##
## The board is the whole lesson: the official concept pool, the session/day
## selection, the language, the pronunciation voice and the manual Continue
## are unchanged. Nothing advances until the learner taps TAP TO CONTINUE.

## Unscaled layout reference height. All sizes are expressed against it and
## then multiplied by `_k`, which follows the real viewport height.
const BASE_H := 720.0

## The pointing mascot. Shipped once; its aspect is never squashed.
const MASCOT_PATH := "res://assets/branding/point.png"
## Height-to-width ratio of the shipped image (456x547).
const MASCOT_RATIO := 547.0 / 456.0

var _k: float = 1.0
## Guards the single exit, whichever route gets there first.
var _left: bool = false
## Guards the tap path while the release animation is playing.
var _transitioning: bool = false
## Whether the first entrance has already played.
var _entered: bool = false
## Drives the mascot's idle float.
var _idle_t: float = 0.0
## The looped idle swing of the hanging ribbon.
var _swing: Tween = null

var _backdrop: Control = null
var _board: Panel = null
var _inset: Control = null
var _rig: Control = null
var _rope_left: Rope = null
var _rope_right: Rope = null
var _peg_left: Peg = null
var _peg_right: Peg = null
var _ribbon: RibbonBody = null
var _ribbon_label: Label = null
var _speaker: Control = null
var _card: Panel = null
var _definition: RichTextLabel = null
var _title: TitleBanner = null
var _mascot: TextureRect = null
var _tap: Button = null
var _badge: ContinueBadge = null
var _rays: RayFans = null
var _divider: AtomDivider = null

## Live geometry, kept so a concept swap can re-fit without a rebuild.
var _board_rect := Rect2()
var _definition_pad := 20.0
var _definition_usable := Vector2.ZERO
var _ribbon_text_rect := Rect2()
var _ribbon_base_y := 0.0
var _mascot_base := Vector2.ZERO
var _definition_plain: String = ""
var _definition_core_plain: String = ""
var _term_plain: String = ""

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_k = clampf(get_viewport_rect().size.y / BASE_H, 0.52, 1.0)
	GameState.mark_concept_day()
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	# A concept that is being replaced must not keep talking over its
	# replacement. This also clears any speech a previous screen left running.
	AudioManager.stop_speech()
	_build()
	resized.connect(_layout)
	set_process(true)
	_layout()
	# The viewport can still be settling on the first frame; lay out again once
	# the real size is known, then play the quiet board entrance.
	_layout.call_deferred()
	_play_entrance.call_deferred()

## The one official concept for this visit: the ongoing session's concept when
## the learner is inside a law, otherwise today's entry from the calendar
## rotation.
func _concept_entry() -> Dictionary:
	if GameState.current_law != "":
		return ConceptBook.concept_for_session(GameState.resolve_session())
	return ConceptBook.today()

## Reads the term and definition for the active language, appending the
## example when the entry carries one. The definition itself is never
## rewritten or shortened. `definition_core` is the definition without the
## folded example: it is the text the bundled voice recordings cover, so it
## is what the narration reads (see `_concept_spoken_units`).
func _entry_texts(entry: Dictionary) -> Dictionary:
	var term: String = str(entry.get("term_" + Localization.current_language,
		entry.get("term_en", "")))
	var definition: String = str(entry.get("definition_" + Localization.current_language,
		entry.get("definition_en", "")))
	var example: String = str(entry.get("example_" + Localization.current_language,
		entry.get("example_en", "")))
	var core: String = definition
	if not example.is_empty():
		definition = "%s. %s%s" % [definition.strip_edges().trim_suffix("."),
			Localization.t("concept_example_prefix"), example]
	return {"term": term, "definition": definition,
		"definition_core": core, "example": example}

## The narration, in reading order: the concept term on the ribbon (e.g.
## "Equilibrium"), then the definition from the reading panel.
##
## The folded-in example is display text: it has no bundled recording, and
## the speech planner sends a whole passage to the device voice when any
## unit lacks a clip. Reading term + definition core keeps the bundled
## voices for the words that have them; the example stays readable on the
## panel beside the definition it illustrates.
##
## The speaker is re-pointed at THIS at press time, not at the term alone:
## a narration that stops at the word on the ribbon teaches nothing. Units
## that are empty are dropped, so a broken install reads what exists and
## never stumbles on a blank line.
func _concept_spoken_units() -> Array:
	var units: Array = []
	var term: String = _term_plain.strip_edges()
	if not term.is_empty():
		units.append(term)
	var definition: String = _definition_core_plain.strip_edges()
	if definition.is_empty():
		definition = _definition_plain.strip_edges()
	if not definition.is_empty():
		units.append(definition)
	return units

# ================================================================ BUILD

func _build() -> void:
	var entry: Dictionary = _concept_entry()
	var texts: Dictionary = _entry_texts(entry)
	_term_plain = str(texts.term)
	_definition_plain = str(texts.definition)
	_definition_core_plain = str(texts.get("definition_core", texts.definition))

	# ---------------------------------------------------------- background
	_backdrop = Backdrop.new()
	_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_backdrop)

	# ------------------------------------------------------------- board
	# The board carries everything that belongs to the display: the inner
	# hairline, the hanging ribbon rig and the reading panel. One `modulate`
	# fades the whole board at once.
	_board = Panel.new()
	# Top-left anchors: the board is positioned and sized explicitly against the
	# viewport. Full-rect anchors would override that size on the next resize.
	_board.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_board.position = Vector2.ZERO
	_board.size = Vector2(100, 100)
	_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_board)

	_inset = BoardInset.new()
	_inset.set_anchors_preset(Control.PRESET_FULL_RECT)
	_board.add_child(_inset)

	# ------------------------------------------------------- hanging ribbon
	_rig = Control.new()
	_rig.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_board.add_child(_rig)

	_rope_left = Rope.new()
	_rig.add_child(_rope_left)
	_rope_right = Rope.new()
	_rig.add_child(_rope_right)

	_ribbon = RibbonBody.new()
	_ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rig.add_child(_ribbon)

	_peg_left = Peg.new()
	_rig.add_child(_peg_left)
	_peg_right = Peg.new()
	_rig.add_child(_peg_right)

	# The pronunciation control lives in the ribbon body, at its right, so
	# it swings with the sign and never covers the definition panel. It is
	# built with the term as its placeholder and re-pointed at the COMPLETE
	# narration (term + definition) in `_apply_text()` before the screen is
	# shown, so the very first tap reads the whole concept.
	_speaker = RefKit.say_control(_term_plain, Localization.current_language, _k,
		"sound", AdventureHud.GOLD)
	_speaker.name = "Speaker"
	_ribbon.add_child(_speaker)

	# The quiet atom divider sitting between the banner and the reading panel.
	_divider = AtomDivider.new()
	_divider.set("k", _k)
	_divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_board.add_child(_divider)

	# ---------------------------------------------------- definition panel
	_card = Panel.new()
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_board.add_child(_card)

	_definition = RichTextLabel.new()
	_definition.bbcode_enabled = true
	_definition.fit_content = false
	_definition.scroll_active = false
	_definition.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_definition.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_definition.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_definition.add_theme_font_override("normal_font", ThemeFactory.font(&"semibold"))
	_definition.add_theme_font_override("bold_font", ThemeFactory.font(&"black"))
	_definition.add_theme_color_override("default_color", Color("102A47"))
	_card.add_child(_definition)

	# ------------------------------------------------------------- mascot
	# Newton stands to the LEFT of the board and slides in on entrance, just
	# overlapping the board's left edge.
	_mascot = TextureRect.new()
	_mascot.texture = load(MASCOT_PATH)
	_mascot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mascot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_mascot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_mascot)

	# ------------------------------------------------------------- title
	_title = TitleBanner.new()
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_title)

	# ---------------------------------------------------------- continue
	# The visible CONTINUE plate IS the screen's tap target. It carries the
	# destination, so the harness and the source contract agree on the one
	# control the learner presses.
	var tap := Button.new()
	_tap = tap
	_tap.text = Localization.t("tap_to_continue").to_upper()
	_tap.focus_mode = Control.FOCUS_NONE
	_tap.autowrap_mode = TextServer.AUTOWRAP_OFF
	_tap.add_theme_font_override("font", ThemeFactory.font(&"black"))
	tap.pressed.connect(_on_tap_continue)
	_tap.set_meta("goto", "select_laws")
	# The gold chevron badge at the right end of the plate and the two small
	# ray fans outside it - the reference's affordance. Clicks pass through to
	# the button, so the decoration never swallows a tap.
	_badge = ContinueBadge.new()
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tap.add_child(_badge)
	_rays = RayFans.new()
	_rays.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rays.z_index = 5
	_tap.add_child(_rays)
	_style_continue(clampf(_k * 52.0, 44.0, 60.0))
	add_child(_tap)

	_apply_text()
	_layout()

# ------------------------------------------------------------- content texts

func _apply_text() -> void:
	if _ribbon != null:
		_ribbon.set_title(_term_plain)
	if _definition != null:
		_definition.text = _highlighted(_definition_plain)
	if _title != null:
		_title.set_title(Localization.t("concept_of_day_short").to_upper())
	if _speaker != null and is_instance_valid(_speaker):
		RefKit.set_say_text(_speaker, _concept_spoken_units())
	_fit_text()

func _fit_text() -> void:
	if _title != null:
		_title.fit_title()
	if _ribbon != null:
		_ribbon.fit_title(_ribbon_text_rect.size)
	if _definition != null:
		_fit_definition()
	if _tap != null:
		_fit_continue_text()

## Soft keyword highlighter: up to three physics words get a soft yellow or
## cyan swath behind them, like marker on the page, keeping the surrounding
## definition in its calm dark navy. First occurrence of each word,
## case-insensitive, whole word only.
func _highlighted(raw: String) -> String:
	var esc: String = raw.replace("[", "[[")
	if esc.is_empty():
		return esc
	var pattern: String = "(?i)\\b(" + "|".join(RefKit.HIGHLIGHT_KEYWORDS) + ")\\b"
	var re := RegEx.new()
	if re.compile(pattern) != OK:
		return esc
	var matches := re.search_all(esc)
	if matches.is_empty():
		return esc
	var out: String = ""
	var cursor: int = 0
	var used: int = 0
	for m in matches:
		if used >= 3:
			break
		out += esc.substr(cursor, m.get_start() - cursor)
		var swath: String = "FFE58A" if used % 2 == 0 else "A8E9FF"
		out += "[bgcolor=#%s]%s[/bgcolor]" % [swath, m.get_string()]
		cursor = m.get_end()
		used += 1
	out += esc.substr(cursor)
	return out

# ================================================================ LAYOUT

func _layout() -> void:
	if _board == null or _tap == null:
		return
	var v: Vector2 = get_viewport_rect().size
	var w: float = v.x
	var h: float = v.y
	if w < 60.0 or h < 60.0:
		return
	_k = clampf(h / BASE_H, 0.52, 1.0)
	var k: float = _k
	var compact: bool = h < 430.0
	var margin: float = clampf(h * 0.022, 6.0, 16.0)

	# --------------------------------------------------------- title banner
	var title_w: float = clampf(w * 0.36, 236.0, 540.0)
	var title_h: float = clampf(h * 0.072, 32.0, 56.0)
	if compact:
		title_h = clampf(h * 0.105, 30.0, 38.0)
	_title.position = Vector2((w - title_w) * 0.5, margin)
	_title.size = Vector2(title_w, title_h)
	_title.set("k", k)

	# ------------------------------------------------------ continue plate
	# Bottom-centre, never right-anchored: the plate (label, chevron badge
	# and ray fans together) sits mid-screen so the eye lands on it after
	# reading, on every aspect ratio.
	var btn_h: float = clampf(h * 0.083, 48.0, 60.0)
	if compact:
		btn_h = clampf(h * 0.135, 48.0, 52.0)
	var btn_w: float = clampf(w * 0.46, 260.0, 460.0)
	var btn_y: float = h - margin - btn_h
	_tap.position = Vector2((w - btn_w) * 0.5, btn_y)
	_tap.size = Vector2(btn_w, btn_h)
	_tap.pivot_offset = _tap.size * 0.5
	_style_continue(btn_h)
	_fit_continue_text()

	# The chevron badge at the right end of the plate, and the ray fans just
	# outside both ends - drawn, not textures, so they stay sharp anywhere.
	if _badge != null and _rays != null:
		var badge_d: float = clampf(btn_h * 0.68, 26.0, 46.0)
		_badge.position = Vector2(btn_w - badge_d - maxf(10.0, 14.0 * k),
			(btn_h - badge_d) * 0.5)
		_badge.size = Vector2(badge_d, badge_d)
		_badge.set("k", k)
		var pad_ray: float = clampf(30.0 * k, 22.0, 34.0)
		_rays.position = Vector2(-pad_ray, 0.0)
		_rays.size = Vector2(btn_w + pad_ray * 2.0, btn_h)
		_rays.set("k", k)
		_rays.set("pad_ray", pad_ray)

	# -------------------------------------------------------------- board
	var board_top: float = margin + title_h + clampf(h * 0.024, 8.0, 18.0)
	var board_bottom: float = btn_y - clampf(h * 0.022, 7.0, 16.0)
	var board_w: float = clampf(w * 0.72, 356.0, 1100.0)
	var board_h: float = board_bottom - board_top
	if board_h < 120.0:
		return
	var board_x: float = (w - board_w) * 0.5
	_board_rect = Rect2(board_x, board_top, board_w, board_h)
	_board.position = _board_rect.position
	_board.size = _board_rect.size
	_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_board()
	# The inset fills the board through its full-rect anchors; no size to set.

	# ------------------------------------------------------ ribbon rig
	# The pegs hang on the board's own top gold border, the way the reference
	# hangs the sign from the frame itself, and the ropes reach further down
	# into the board than a purely decorative pull-cord would.
	var top_pad: float = 0.0
	var rig_w: float = minf(board_w * 0.80, 720.0)
	var rope_len: float = clampf(board_h * 0.115, 24.0, 62.0)
	var ribbon_h: float = clampf(board_h * 0.115, 48.0, 66.0)
	var ribbon_w: float = rig_w * 0.88
	var ribbon_x: float = (rig_w - ribbon_w) * 0.5
	var ribbon_y: float = rope_len
	_rig.position = Vector2((board_w - rig_w) * 0.5, top_pad)
	_rig.size = Vector2(rig_w, ribbon_y + ribbon_h)
	_rig.pivot_offset = Vector2(rig_w * 0.5, 0.0)
	_rig.rotation = 0.0

	_ribbon.position = Vector2(ribbon_x, ribbon_y)
	_ribbon.size = Vector2(ribbon_w, ribbon_h)
	_ribbon.pivot_offset = _ribbon.size * 0.5
	_ribbon.rotation = 0.0
	_ribbon_base_y = ribbon_y

	# The two attachment points, at the top corners of the ribbon's reach.
	var peg: float = clampf(ribbon_h * 0.26, 12.0, 18.0)
	var peg_left_x: float = ribbon_x + ribbon_w * 0.15
	var peg_right_x: float = ribbon_x + ribbon_w * 0.85
	for p in [[_peg_left, peg_left_x], [_peg_right, peg_right_x]]:
		var node: Peg = p[0]
		node.position = Vector2(p[1] - peg * 0.5, -peg * 0.55)
		node.size = Vector2(peg, peg)
	_rope_left.position = Vector2(peg_left_x, 0.0)
	_rope_left.rotation = 0.0
	_rope_left.modulate.a = 1.0
	_rope_left.tip = Vector2(-ribbon_w * 0.15, ribbon_y + 2.0)
	_rope_right.position = Vector2(peg_right_x, 0.0)
	_rope_right.rotation = 0.0
	_rope_right.modulate.a = 1.0
	_rope_right.tip = Vector2(ribbon_w * 0.15, ribbon_y + 2.0)

	# The title label and the speaker sit inside the ribbon body. The label
	# leaves the notched ends alone and the speaker stays clear of the notch.
	var notch: float = clampf(ribbon_h * 0.26, 10.0, 18.0)
	var sp: float = maxf(float(ThemeFactory.TOUCH_PRIMARY),
		ribbon_h - 6.0)
	sp = minf(sp, ribbon_h)
	var sp_x: float = ribbon_w - notch - sp - 5.0
	_speaker.position = Vector2(sp_x, (ribbon_h - sp) * 0.5)
	_speaker.size = Vector2(sp, sp)
	_speaker.custom_minimum_size = Vector2(sp, sp)
	var label_x: float = notch + 8.0
	_ribbon_text_rect = Rect2(label_x, 4.0,
		maxf(30.0, sp_x - 8.0 - label_x), ribbon_h - 8.0)
	_ribbon_label = _speaker.get_parent().get_node_or_null("Title") as Label
	if _ribbon_label == null:
		for child in _ribbon.get_children():
			if child is Label:
				_ribbon_label = child as Label
				break
	if _ribbon_label != null:
		_ribbon_label.position = _ribbon_text_rect.position
		_ribbon_label.size = _ribbon_text_rect.size

	# ---------------------------------------------------- definition panel
	# The card leaves room on the left for the mascot's overlap into the board,
	# so the character never covers the definition text.
	var mascot_overlap: float = clampf(w * 0.245, 150.0, 340.0) * 0.30
	var left_lead: float = mascot_overlap + maxf(6.0, 10.0 * _k)
	var right_pad: float = maxf(14.0, 20.0 * _k)
	var gap_bellow_ribbon: float = maxf(16.0, 22.0 * _k)
	var divider_h: float = clampf(22.0 * _k, 13.0, 22.0)
	var divider_w: float = minf(board_w * 0.62, 520.0)
	_divider.position = Vector2((board_w - divider_w) * 0.5,
		top_pad + ribbon_y + ribbon_h + (gap_bellow_ribbon - divider_h) * 0.5)
	_divider.size = Vector2(divider_w, divider_h)
	_divider.set("k", _k)
	var card_top: float = top_pad + ribbon_y + ribbon_h \
		+ gap_bellow_ribbon
	var card_bottom: float = board_h - clampf(board_h * 0.04, 6.0, 22.0)
	_card.position = Vector2(left_lead, card_top)
	_card.size = Vector2(maxf(80.0, board_w - left_lead - right_pad),
		maxf(60.0, card_bottom - card_top))
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_card()
	_definition_pad = clampf(_card.size.y * 0.055, 10.0, 30.0)
	_definition_usable = Vector2(_card.size.x - _definition_pad * 2.0,
		_card.size.y - _definition_pad * 2.0)

	# ------------------------------------------------------------- mascot
	# Newton stands to the LEFT of the board and slightly in front of its left
	# edge, pointing at the definition. Whole character, aspect preserved, never
	# covering the definition: his overlap always stays inside the clearance the
	# definition panel leaves for him.
	var mascot_w: float = clampf(w * 0.245, 150.0, 340.0)
	var mascot_h: float = mascot_w * MASCOT_RATIO
	var show_mascot: bool = board_h >= 150.0
	_mascot.visible = show_mascot
	if show_mascot:
		var overlap: float = mascot_overlap
		var mx: float = board_x + overlap - mascot_w
		mx = maxf(2.0, mx)
		# Anchored to the floor in front of the board, so the teacher stands on
		# the same line as the furniture, as in the reference - full body from
		# wig to shoes.
		var cy: float = clampf(h * 0.925, board_bottom, h - 16.0) - mascot_h
		cy = maxf(board_top, cy)
		_mascot.position = Vector2(mx, cy)
		_mascot.size = Vector2(mascot_w, mascot_h)
		_mascot_base = _mascot.position

	# -------------------------------------------------------------- fit
	_title.fit_title()
	_ribbon.fit_title(_ribbon_text_rect.size)
	_fit_definition()

# ------------------------------------------------------------- text fit

func _style_board() -> void:
	var radius: int = int(clampf(_board.size.y * 0.028, 8.0, 20.0))
	var rim: int = maxi(3, int(round(4.5 * _k)))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("F9FCFF")
	sb.set_corner_radius_all(radius)
	sb.border_width_left = rim
	sb.border_width_right = rim
	sb.border_width_top = rim
	sb.border_width_bottom = rim
	sb.border_color = AdventureHud.GOLD
	sb.shadow_color = Color(0.02, 0.05, 0.10, 0.45)
	sb.shadow_size = int(clampf(_board.size.y * 0.035, 8.0, 24.0))
	sb.shadow_offset = Vector2(0, int(clampf(_board.size.y * 0.010, 3.0, 8.0)))
	_board.add_theme_stylebox_override("panel", sb)

func _style_card() -> void:
	var radius: int = int(clampf(_card.size.y * 0.05, 10.0, 18.0))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("F1F8FF")
	sb.set_corner_radius_all(radius)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = Color("A9D3EF")
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	sb.shadow_color = Color(0.05, 0.15, 0.30, 0.14)
	sb.shadow_size = 8
	sb.shadow_offset = Vector2(0, 3)
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	_card.add_theme_stylebox_override("panel", sb)

func _style_continue(btn_h: float) -> void:
	if _tap == null:
		return
	var radius: int = int(clampf(btn_h * 0.38, 14.0, 24.0))
	var rim: int = maxi(3, int(round(4.0 * _k)))

	var normal := StyleBoxFlat.new()
	normal.bg_color = ThemeFactory.COLORS["blue_600"]
	normal.set_corner_radius_all(radius)
	normal.border_width_left = rim
	normal.border_width_right = rim
	normal.border_width_top = rim
	normal.border_width_bottom = rim + 1
	normal.border_color = AdventureHud.GOLD
	# Wide, symmetric margins: the label stays centred between them and the
	# drawn gold badge sits clear of it on the right.
	normal.content_margin_left = int(clampf(btn_h * 0.62, 30.0, 44.0))
	normal.content_margin_right = int(clampf(btn_h * 0.62, 30.0, 44.0))
	normal.content_margin_top = 2
	normal.content_margin_bottom = 2
	ThemeFactory.apply_shadow(normal, "raised", 0.34)

	var hover: StyleBoxFlat = normal.duplicate()
	hover.bg_color = ThemeFactory.COLORS["blue_500"]
	hover.border_color = AdventureHud.GOLD_LIGHT
	hover.shadow_size = int(normal.shadow_size * 1.3)

	var pressed: StyleBoxFlat = normal.duplicate()
	pressed.bg_color = ThemeFactory.COLORS["blue_700"]
	pressed.border_color = AdventureHud.GOLD_DEEP
	pressed.border_width_bottom = rim
	pressed.content_margin_top = 4
	pressed.content_margin_bottom = 0
	pressed.shadow_size = maxi(2, int(normal.shadow_size * 0.6))
	pressed.shadow_offset = Vector2(0, maxi(1, int(2.0 * _k)))

	_tap.add_theme_stylebox_override("normal", normal)
	_tap.add_theme_stylebox_override("hover", hover)
	_tap.add_theme_stylebox_override("pressed", pressed)
	_tap.add_theme_stylebox_override("focus", hover)
	_tap.add_theme_stylebox_override("disabled", normal)
	_tap.add_theme_color_override("font_color", Color("FFFFFF"))
	_tap.add_theme_color_override("font_hover_color", Color("FFF3C9"))
	_tap.add_theme_color_override("font_pressed_color", Color("FFE08A"))
	_tap.add_theme_color_override("font_focus_color", Color("FFF3C9"))
	_tap.add_theme_color_override("font_disabled_color", Color("FFF3C9"))

func _fit_continue_text() -> void:
	if _tap == null:
		return
	var font: Font = ThemeFactory.font(&"black")
	var sb: StyleBox = _tap.get_theme_stylebox("normal")
	var pad: float = 12.0
	if sb != null:
		pad = sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	# The gold chevron badge sits INSIDE the plate at its right end; the
	# label must stop clear of it or its last letters hide behind the badge
	# on narrow screens.
	var badge_reserve: float = 0.0
	if _badge != null:
		var badge_d: float = clampf(_tap.size.y * 0.68, 26.0, 46.0)
		badge_reserve = badge_d + maxf(10.0, 14.0 * _k) + 6.0
	var avail: float = maxf(40.0, _tap.size.x - pad - badge_reserve - 4.0)
	var base: int = int(round(clampf(_tap.size.y * 0.42, 16.0, 26.0)))
	var fs: int = maxi(11, int(round(base * clampf(TextScale.factor(), 0.8, 1.4))))
	while fs > 10:
		var need: float = font.get_string_size(_tap.text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		if need <= avail:
			break
		fs -= 1
	_tap.add_theme_font_size_override("font_size", fs)

## Fits the definition to the reading panel: large on a desktop board, and
## shrinking to fit a short phone frame and the largest text setting without
## ever clipping the official sentence.
func _fit_definition() -> void:
	if _definition == null:
		return
	var usable_w: float = maxf(40.0, _definition_usable.x)
	var usable_h: float = maxf(30.0, _definition_usable.y)
	if usable_w < 40.0 or usable_h < 20.0:
		return
	var font: Font = ThemeFactory.font(&"semibold")
	var base: int = int(round(clampf(_card.size.y * 0.115, 15.0, 40.0) \
		* clampf(TextScale.factor(), 0.8, 1.4)))
	var fs: int = maxi(11, base)
	while fs > 11:
		var sep: int = int(round(float(fs) * 0.30))
		var measured: Vector2 = font.get_multiline_string_size(_definition_plain,
			HORIZONTAL_ALIGNMENT_CENTER, usable_w, fs, -1,
			TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND)
		var lines: int = maxi(1, int(ceil(measured.y \
			/ maxf(1.0, font.get_height(fs)))))
		var total: float = measured.y + float((lines - 1) * sep)
		if total <= usable_h * 0.96:
			break
		fs -= 1
	var sep: int = int(round(float(fs) * 0.30))
	_definition.add_theme_font_size_override("normal_font_size", fs)
	_definition.add_theme_font_size_override("bold_font_size", fs)
	_definition.add_theme_constant_override("line_separation", sep)
	var measured: Vector2 = font.get_multiline_string_size(_definition_plain,
		HORIZONTAL_ALIGNMENT_CENTER, usable_w, fs, -1,
		TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND)
	var lines: int = maxi(1, int(ceil(measured.y \
		/ maxf(1.0, font.get_height(fs)))))
	var text_h: float = minf(usable_h,
		measured.y + float((lines - 1) * sep) + 6.0)
	_definition.position = Vector2(_definition_pad,
		maxf(_definition_pad, (_card.size.y - text_h) * 0.5))
	_definition.size = Vector2(usable_w, text_h)

# ================================================================ MOTION

func _play_entrance() -> void:
	if _entered or _board == null:
		return
	_entered = true
	if not Motion.enabled():
		return
	_board.modulate.a = 0.0
	_mascot.modulate.a = 0.0
	_title.modulate.a = 0.0
	_tap.modulate.a = 0.0
	# Newton slides in from off the left edge with a small bounce, as the
	# teacher arriving to guide the reading.
	_mascot.position.x = _mascot_base.x - clampf(
		get_viewport_rect().size.x * 0.055, 40.0, 70.0)
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(_board, "modulate:a", 1.0, 0.32)
	tw.tween_property(_mascot, "modulate:a", 1.0, 0.36).set_delay(0.08)
	tw.tween_property(_mascot, "position:x", _mascot_base.x, 0.44) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT).set_delay(0.06)
	tw.tween_property(_title, "modulate:a", 1.0, 0.28)
	tw.tween_property(_tap, "modulate:a", 1.0, 0.30).set_delay(0.10)
	# The quiet swing runs for as long as the concept is on screen, because
	# the screen has no other motion once the learner is reading.
	tw.tween_callback(_start_swing)

## The quiet idle swing of the hanging ribbon, around the line between its two
## attachment points. It is a looped pair of tweens, so the swing eases to a
## stop at each end instead of snapping back.
func _start_swing() -> void:
	if not Motion.enabled() or _left or _rig == null:
		return
	_stop_swing()
	_rig.rotation = 0.0
	var tw := create_tween()
	tw.set_loops()
	tw.tween_property(_rig, "rotation", 0.012, 2.4) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_property(_rig, "rotation", -0.012, 2.4) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_swing = tw

func _stop_swing() -> void:
	if _swing != null and is_instance_valid(_swing):
		_swing.kill()
	_swing = null

# ================================================================ FLOW

## The tap handler for TAP TO CONTINUE: the ribbon is released and the board
## hands over to Select Laws. This is the ONLY route onward from this screen -
## no timer, no animation finishing, no voice ending can trigger it. Rapid
## taps cannot start a second transition because the plate is disabled for the
## whole sequence.
func _on_tap_continue() -> void:
	if _transitioning or _left:
		return
	_transitioning = true
	_tap.disabled = true
	AudioManager.sfx("select")
	_stop_swing()
	# The concept stops speaking the moment the student decides to leave.
	AudioManager.stop_speech("concept_continue")
	# The release animation only plays after this valid press. With animations
	# off, the hand-over happens immediately instead.
	if Motion.enabled():
		await _animate_continue()
	_exit_to_laws()

## The one way out of this screen. Idempotent: one press, one navigation, and
## the button can never be answered twice.
func _exit_to_laws() -> void:
	if _left:
		return
	_left = true
	_stop_swing()
	AudioManager.stop_speech("leave_concept")
	if Motion.enabled():
		var tw := create_tween()
		tw.set_parallel(true)
		tw.tween_property(_board, "modulate:a", 0.0, 0.22)
		tw.tween_property(_mascot, "modulate:a", 0.0, 0.20)
		tw.tween_property(_title, "modulate:a", 0.0, 0.18)
		tw.tween_property(_tap, "modulate:a", 0.0, 0.16)
		await tw.finished
	Router.goto(Router.SELECT_LAWS_PATH, "slide")

func _process(delta: float) -> void:
	if _left:
		return
	if is_visible_in_tree():
		_idle_t += delta
		if _mascot != null and _mascot.visible and Motion.enabled():
			_mascot.position.y = _mascot_base.y + sin(_idle_t * 1.6) * 3.0

## The ~0.8 s release sequence: the plate presses, the ribbon winds up, the
## right rope lets go, the ribbon tilts and drops out of the board, and the
## reading panel clears. It plays only after a valid TAP TO CONTINUE press,
## and it ends with the board empty, ready for the navigation that follows.
func _animate_continue() -> void:
	var base_y: float = _ribbon_base_y
	var drop: float = _ribbon.size.y + 110.0
	var tw := create_tween()
	# Press.
	tw.tween_property(_tap, "scale", Vector2(0.965, 0.965), 0.08) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(_tap, "scale", Vector2.ONE, 0.14) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	# Wind the sign up, in parallel with the plate settling back.
	tw.parallel().tween_property(_rig, "rotation", 0.055, 0.16) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	# The reading panel clears while the ribbon is still held.
	tw.tween_property(_card, "modulate:a", 0.0, 0.12) \
		.set_trans(Tween.TRANS_SINE)
	# Release: the right rope lets go and swings away, the ribbon tilts and
	# falls out of the board, and the left rope follows it out of sight.
	tw.tween_property(_ribbon, "rotation", 0.22, 0.30) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(_ribbon, "position:y", base_y + drop, 0.30) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(_ribbon, "modulate:a", 0.0, 0.24).set_delay(0.06)
	tw.parallel().tween_property(_rope_right, "rotation", -0.7, 0.30) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(_rope_right, "modulate:a", 0.0, 0.30)
	tw.parallel().tween_property(_rope_left, "modulate:a", 0.0, 0.18) \
		.set_delay(0.12)
	await tw.finished

# ================================================================ BOARD ART

## The physics classroom: a polished blue room behind the lesson. Deep blue
## walls with a faint grid, two hanging pendant lamps, stars, a chalkboard with
## F = ma, a bookshelf of textbooks, an arched window, and a Newton's cradle
## resting on the desk. All of it is drawn at low contrast so the board stays
## the lesson, but it is drawn - not blanked out - because the room is part of
## the reference design.
class Backdrop extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w <= 0.0 or h <= 0.0:
			return
		var k: float = clampf(h / 720.0, 0.6, 1.0)
		# Deep blue walls, lit from the two lamps.
		var top := Color("0E2A4A")
		var mid := Color("143A63")
		var bot := Color("0A1F39")
		var bands: int = 40
		for i in bands:
			var t: float = float(i) / float(bands - 1)
			var col: Color = top.lerp(mid, clampf(t / 0.55, 0.0, 1.0)) \
				if t < 0.55 else mid.lerp(bot, (t - 0.55) / 0.45)
			draw_rect(Rect2(0.0, h * t, w, h / float(bands) + 1.0), col)
		# Soft glow behind the board.
		var c := Vector2(w * 0.5, h * 0.47)
		var r: float = minf(w, h) * 0.55
		draw_circle(c, r, Color(0.18, 0.44, 0.74, 0.12))
		draw_circle(c, r * 0.68, Color(0.22, 0.50, 0.82, 0.09))
		# Stars sprinkled high on the wall.
		for s in [Vector2(0.205, 0.075), Vector2(0.335, 0.045), Vector2(0.455, 0.085),
				Vector2(0.585, 0.055), Vector2(0.715, 0.095), Vector2(0.790, 0.035),
				Vector2(0.260, 0.180), Vector2(0.625, 0.165), Vector2(0.135, 0.125)]:
			draw_circle(Vector2(w * s.x, h * s.y), 1.4 + fposmod(s.x * 137.0, 1.6),
				Color(1, 1, 1, 0.55))
		for s in [Vector2(0.315, 0.115), Vector2(0.535, 0.125), Vector2(0.665, 0.045)]:
			var p := Vector2(w * s.x, h * s.y)
			var rr := 3.0 + fposmod(s.x * 251.0, 2.0)
			draw_line(p - Vector2(rr, 0.0), p + Vector2(rr, 0.0), Color(1, 1, 1, 0.5), 1.2)
			draw_line(p - Vector2(0.0, rr), p + Vector2(0.0, rr), Color(1, 1, 1, 0.5), 1.2)
		# Wall details in the corner, then the lamps hanging in front of them.
		_shelf(w * 0.030, h * 0.125, w * 0.150, h * 0.070, k)
		_chalkboard(w * 0.028, h * 0.210, w * 0.158, h * 0.150, k)
		_window(w * 0.845, h * 0.150, w * 0.118, h * 0.265, k)
		# Floor, desk curve, cradle area, and the warm floor reflections.
		_floor(w, h, k)
		# The lamps hang in front of the wall details.
		_lamp(w * 0.088, h * 0.082, k)
		_lamp(w * 0.887, h * 0.082, k)
		# Books bottom-left.
		_books(Vector2(w * 0.105, h * 0.875), k)
		# The cradle, bottom-right, on the desk.
		_cradle(w * 0.855, h * 0.585, w * 0.115, h * 0.165, k)

	func _lamp(x: float, drop: float, k: float) -> void:
		var sh_w: float = 26.0 * k
		var sh_h: float = 20.0 * k
		# Cord.
		draw_line(Vector2(x, 0.0), Vector2(x, drop - sh_h * 0.4),
			Color("3A5069"), 2.4 * k, true)
		# Shade: a flared navy bell with a gold rim.
		var pts := PackedVector2Array([
			Vector2(x - sh_w * 0.34, drop - sh_h * 0.4),
			Vector2(x + sh_w * 0.34, drop - sh_h * 0.4),
			Vector2(x + sh_w, drop + sh_h * 0.6),
			Vector2(x - sh_w, drop + sh_h * 0.6)])
		draw_colored_polygon(pts, Color("123152"))
		draw_polyline(PackedVector2Array([pts[0] + Vector2(0.0, -1.0), pts[1] + Vector2(0.0, -1.0)]),
			Color("D9A75E"), 1.2 * k, true)
		draw_line(Vector2(x - sh_w, drop + sh_h * 0.6),
			Vector2(x + sh_w, drop + sh_h * 0.6),
			Color("D9A75E"), 1.6 * k, true)
		# The warm glow beneath the shade, and its pool on the floor.
		draw_circle(Vector2(x, drop + sh_h * 0.8), sh_h * 1.7,
			Color(1.0, 0.82, 0.35, 0.10))
		draw_circle(Vector2(x, drop + sh_h * 0.8), sh_h * 0.75,
			Color(1.0, 0.86, 0.42, 0.14))
		draw_circle(Vector2(x, drop + sh_h * 3.1), sh_h * 2.6,
			Color(1.0, 0.78, 0.32, 0.05))

	func _shelf(x: float, y: float, w: float, h: float, k: float) -> void:
		var wood := Color("274705")
		var darkwood := Color("1C3A05")
		var cover := [
			Color("1E5AAA"), Color("8A3B12"), Color("3A2E72"), Color("0F6E63"),
			Color("7A2A3A"), Color("2C6E2E")]
		var bw: float = w / 6.6
		# Two boards: top and bottom of the shelf.
		draw_rect(Rect2(x - bw * 0.5, y, w + bw, h * 0.16), wood)
		draw_rect(Rect2(x - bw * 0.5, y + h * 0.84, w + bw, h * 0.16), darkwood)
		# Books between them.
		var palette: int = 0
		var bx: float = x
		for i in 5:
			var bh: float = h * (0.66 + 0.16 * fposmod(float(i) * 2.7, 1.0))
			var by: float = y + h * 0.84 - bh
			draw_rect(Rect2(bx, by, bw, bh), cover[palette])
			draw_line(Vector2(bx + bw * 0.5, by + bh * 0.12),
				Vector2(bx + bw * 0.5, by + bh * 0.88),
				Color(1, 1, 1, 0.16), 1.0, true)
			palette += 1
			bx += bw + bw * 0.14

	func _chalkboard(x: float, y: float, w: float, h: float, k: float) -> void:
		# Wood frame.
		draw_rect(Rect2(x, y, w, h), Color("6A4A20"))
		draw_rect(Rect2(x + 3.0, y + 3.0, w - 6.0, h - 6.0), Color("143B26"))
		# Chalk marks: F = ma, with a small arrow and squiggle.
		var f := ThemeFactory.font(&"regular")
		var fs: int = maxi(10, int(round(h * 0.34 * k)))
		var ink := Color(1.0, 1.0, 1.0, 0.82)
		var d := h * 0.36
		draw_string(f, Vector2(x + w * 0.14, y + h * 0.60), "F = ma",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)
		draw_line(Vector2(x + w * 0.13, y + h * 0.75),
			Vector2(x + w * 0.74, y + h * 0.66), ink, 1.6 * k, true)
		# The ledge and the eraser.
		draw_rect(Rect2(x - 2.0, y + h - 6.0 * k, w + 4.0, 6.0 * k),
			Color("8A6A30"))
		draw_rect(Rect2(x + w * 0.60, y + h - 10.0 * k, w * 0.16, 5.0 * k),
			Color("C9C3B2"))

	func _window(x: float, y: float, w: float, h: float, k: float) -> void:
		# Outer frame: an arched window, deep navy with a gold inner rim.
		_arch(x, y, w, h, Color("0B2340"))
		_arch(x + 4.0 * k, y + 4.0 * k, w - 8.0 * k, h - 8.0 * k, Color("D9A75E"))
		_arch(x + 8.0 * k, y + 8.0 * k, w - 16.0 * k, h - 16.0 * k, Color("6FB4E0"))
		# Panes: blue sky, a low sun, a soft hill, one cloud.
		var px: float = x + 8.0 * k
		var py: float = y + 8.0 * k
		var pw: float = w - 16.0 * k
		var ph: float = h - 16.0 * k
		# Sky wash.
		var bands: int = 16
		for i in bands:
			var t: float = float(i) / float(bands - 1)
			draw_rect(Rect2(px, py + ph * t, pw, ph / float(bands) + 1.0),
				Color("79C2EC").lerp(Color("2E6EA8"), pow(t, 0.8)))
		# The sun, half out of view, and a soft cloud.
		draw_circle(Vector2(px + pw * 0.30, py + ph * 0.72), pw * 0.16,
			Color(1.0, 0.85, 0.30, 0.95))
		draw_circle(Vector2(px + pw * 0.62, py + ph * 0.34), pw * 0.055,
			Color(1, 1, 1, 0.9))
		draw_circle(Vector2(px + pw * 0.52, py + ph * 0.38), pw * 0.075,
			Color(1, 1, 1, 0.85))
		draw_circle(Vector2(px + pw * 0.71, py + ph * 0.38), pw * 0.060,
			Color(1, 1, 1, 0.75))
		# A hill silhouette.
		var hill := PackedVector2Array([
			Vector2(px, py + ph),
			Vector2(px + pw * 0.34, py + ph * 0.62),
			Vector2(px + pw * 0.58, py + ph * 0.80),
			Vector2(px + pw * 0.82, py + ph * 0.58),
			Vector2(px + pw, py + ph * 0.74),
			Vector2(px + pw, py + ph)])
		draw_colored_polygon(hill, Color("3E7A45"))
		# Muntins: one vertical, two horizontal.
		draw_line(Vector2(px + pw * 0.5, py), Vector2(px + pw * 0.5, py + ph),
			Color("0B2340"), 2.6 * k, true)
		for t in [0.38, 0.66]:
			draw_line(Vector2(px, py + ph * t), Vector2(px + pw, py + ph * t),
				Color("0B2340"), 2.6 * k, true)
		# The sill.
		draw_rect(Rect2(x - 3.0 * k, y + h - 2.0 * k, w + 6.0 * k, 5.0 * k),
			Color("274705"))

	func _arch(x: float, y: float, w: float, h: float, col: Color) -> void:
		# An arched-top window shape: rectangle with a half-circle cap.
		var radius: float = w * 0.5
		var straight_h: float = h - radius
		draw_rect(Rect2(x, y + radius, w, straight_h), col)
		var pts := PackedVector2Array()
		for i in 25:
			var t: float = PI * float(i) / 24.0
			pts.append(Vector2(x + w * 0.5 + cos(t) * radius,
				y + radius - sin(t) * radius))
		draw_colored_polygon(pts, col)

	func _floor(w: float, h: float, k: float) -> void:
		# The floor band.
		var fy: float = h * 0.795
		draw_rect(Rect2(0.0, fy, w, h - fy), Color("1B3A5F"))
		draw_rect(Rect2(0.0, fy, w, h * 0.012), Color("2A4F7C"))
		# A long curved gold inlay sweeping across the right corner.
		var pts := PackedVector2Array()
		var rx: float = w * 1.05
		var ry: float = h * 1.30
		var rad: float = h * 0.48
		for i in 41:
			var t: float = lerp(-1.35, -0.42, float(i) / 40.0)
			pts.append(Vector2(rx + cos(t) * rad, ry + sin(t) * rad))
		for i in range(pts.size() - 1, -1, -1):
			pts.append(Vector2(rx + cos(lerp(-1.35, -0.42, float(i) / 40.0)) * rad,
				ry + sin(lerp(-1.35, -0.42, float(i) / 40.0)) * rad + h * 0.035))
		draw_colored_polygon(pts, Color("D9A75E"))
		# Warm floor reflections under the lamps.
		draw_circle(Vector2(w * 0.13, h * 0.94), h * 0.085,
			Color(1.0, 0.80, 0.35, 0.055))
		draw_circle(Vector2(w * 0.88, h * 0.94), h * 0.085,
			Color(1.0, 0.80, 0.35, 0.055))

	func _books(at: Vector2, k: float) -> void:
		var w2: float = 86.0 * k
		var h2: float = 15.0 * k
		# A navy book lying flat, and a gold-backed one on it.
		draw_rect(Rect2(at.x - w2 * 0.5, at.y - h2 * 0.5, w2, h2 * 0.55),
			Color("16335C"))
		draw_rect(Rect2(at.x - w2 * 0.42, at.y - h2 * 1.15, w2 * 0.84, h2 * 0.5),
			Color("B5761F"))
		draw_line(Vector2(at.x - w2 * 0.34, at.y - h2 * 0.9),
			Vector2(at.x + w2 * 0.34, at.y - h2 * 0.9),
			Color("FFE08A"), 1.6 * k, true)

	func _cradle(x: float, y: float, w: float, h: float, k: float) -> void:
		# The desk surface beneath the cradle.
		var desk_top: float = y + h
		draw_rect(Rect2(x - w * 0.15, desk_top, w * 1.32, h * 0.22),
			Color("12305A"))
		draw_rect(Rect2(x - w * 0.15, desk_top, w * 1.32, h * 0.045),
			Color("D9A75E"))
		# A-frame legs and the top bar.
		var leg_w: float = w * 0.075
		var leg_top: float = y + h * 0.03
		var leg_bottom: float = desk_top + h * 0.02
		for lx in [x, x + w - leg_w]:
			draw_rect(Rect2(lx - leg_w * 0.5, leg_top, leg_w, leg_bottom - leg_top),
				Color("C99B3F"))
		draw_rect(Rect2(x - leg_w * 0.5, leg_top, w + leg_w, h * 0.075),
			Color("E6BC5E"))
		# Five strings and five steel balls.
		var ball_d: float = h * 0.19
		var spacing: float = (w - ball_d * 1.4) / 4.0
		for i in 5:
			var bx: float = x + ball_d * 0.7 + spacing * float(i)
			var string_top: float = leg_top + h * 0.075
			var drop: float = h * 0.62 + (0.0 if i == 2 else (0.02 if i % 2 == 0 else -0.02) * h)
			var ball_y: float = string_top + drop
			draw_line(Vector2(bx, string_top), Vector2(bx, ball_y - ball_d * 0.5),
				Color("D8D8D8"), 1.2 * k, true)
			# Ball: grey sphere with a hotspot and a floor contact shadow.
			draw_circle(Vector2(bx, ball_y), ball_d * 0.5,
				Color("8A8F99"))
			draw_circle(Vector2(bx - ball_d * 0.13, ball_y - ball_d * 0.14),
				ball_d * 0.30, Color("D5D9DE"))
			draw_circle(Vector2(bx - ball_d * 0.20, ball_y - ball_d * 0.20),
				ball_d * 0.09, Color(1, 1, 1, 0.85))

## The thin blue inner hairline inside the board's gold frame.
class BoardInset extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var inset: float = clampf(size.y * 0.014, 4.0, 8.0)
		if size.x < 80.0 or size.y < 80.0:
			return
		RefArt.stroke_round(self,
			Rect2(inset, inset, size.x - inset * 2.0, size.y - inset * 2.0),
			clampf(size.y * 0.024, 6.0, 16.0),
			Color(0.10, 0.42, 0.78, 0.28), 2.0)

## One hanging rope. Its origin is the attachment peg; `tip` is the point on
## the ribbon it holds, in the rig's local space. Rotating the rope around its
## origin is how the right rope is released.
class Rope extends Control:
	var tip: Vector2 = Vector2.ZERO
	var ink: Color = Color("C9922F")
	var sheen: Color = Color("F2CE74")

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if tip.length() < 2.0:
			return
		draw_line(Vector2.ZERO, tip, Color(0.0, 0.0, 0.0, 0.35), 6.0)
		draw_line(Vector2.ZERO, tip, ink, 4.0)
		draw_line(Vector2.ZERO, tip, sheen, 1.5)
		var len: float = tip.length()
		var steps: int = maxi(3, int(len / 9.0))
		var dir: Vector2 = tip.normalized()
		var perp := Vector2(-dir.y, dir.x)
		for i in steps:
			var centre: Vector2 = dir * (len * (float(i) + 0.5) / float(steps))
			draw_line(centre - perp * 2.0, centre + perp * 2.0,
				ink.darkened(0.15), 1.4)
		# Knot at the end, where the rope meets the ribbon.
		draw_circle(tip, 3.0, ink.darkened(0.1))
		draw_circle(tip, 1.6, sheen)

## A brass attachment point on the top rail of the board.
class Peg extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x < 4.0 or size.y < 4.0:
			return
		var c: Vector2 = size * 0.5
		var r: float = minf(size.x, size.y) * 0.5
		draw_circle(c, r, Color("6F4505"))
		draw_circle(c, r * 0.84, AdventureHud.GOLD)
		draw_arc(c, r * 0.72, PI * 1.1, PI * 1.8, 12, AdventureHud.GOLD_LIGHT, 1.4)
		draw_circle(c, r * 0.34, Color("7A4E08"))

## The ribbon body: a royal-blue sign with gold borders and notched ends,
## carrying the concept term and (separately parented) its speaker control.
class RibbonBody extends Control:
	var k: float = 1.0
	var title: String = ""
	var _label: Label = null

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label = Label.new()
		_label.name = "Title"
		_label.text = title
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label.add_theme_font_override("font", ThemeFactory.font(&"black"))
		_label.add_theme_color_override("font_color", Color("FFF6D8"))
		_label.add_theme_color_override("font_outline_color", Color("5C3B04"))
		_label.add_theme_constant_override("outline_size", 3)
		add_child(_label)

	func set_title(value: String) -> void:
		title = value
		if _label != null:
			_label.text = value

	## Shrinks the term until it fits the ribbon's flat middle, so a long
	## term never runs into the notches or over the speaker.
	func fit_title(avail: Vector2) -> void:
		if _label == null or avail.x < 30.0 or avail.y < 16.0:
			return
		var font: Font = ThemeFactory.font(&"black")
		var fs: int = maxi(12, int(round(minf(avail.y * 0.54,
			avail.x * 0.16) * clampf(TextScale.factor(), 0.8, 1.4))))
		while fs > 11:
			var need: Vector2 = font.get_multiline_string_size(title,
				HORIZONTAL_ALIGNMENT_CENTER, avail.x, fs)
			if need.y <= avail.y and need.x <= avail.x + 1.0:
				break
			fs -= 1
		_label.add_theme_font_size_override("font_size", fs)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 40.0 or h < 12.0:
			return
		var notch: float = clampf(h * 0.26, 10.0, 18.0)
		var outer := PackedVector2Array([
			Vector2(0.0, 0.0), Vector2(w, 0.0),
			Vector2(w - notch, h * 0.5),
			Vector2(w, h), Vector2(0.0, h),
			Vector2(notch, h * 0.5),
		])
		# Shadow.
		var shadow := PackedVector2Array()
		for p in outer:
			shadow.append(p + Vector2(0.0, maxf(2.0, h * 0.06)))
		draw_colored_polygon(shadow, Color(0.0, 0.0, 0.0, 0.28))
		# Gold rim, then the blue body inset inside it.
		draw_colored_polygon(outer, Color("A96E05"))
		var b: float = clampf(h * 0.075, 3.0, 5.0)
		var inner := PackedVector2Array([
			Vector2(b, b), Vector2(w - b, b),
			Vector2(w - notch - b * 0.8, h * 0.5),
			Vector2(w - b, h - b), Vector2(b, h - b),
			Vector2(notch + b * 0.8, h * 0.5),
		])
		draw_colored_polygon(inner, ThemeFactory.COLORS["blue_600"])
		# A quiet gloss along the top and a shade along the bottom.
		draw_line(Vector2(b * 2.0 + 4.0, b * 1.35),
			Vector2(w - b * 2.0 - 4.0, b * 1.35),
			Color(1.0, 1.0, 1.0, 0.20), maxf(1.0, h * 0.045))
		draw_line(Vector2(b * 2.0 + 4.0, h - b * 1.35),
			Vector2(w - b * 2.0 - 4.0, h - b * 1.35),
			Color(0.0, 0.0, 0.0, 0.10), maxf(1.0, h * 0.04))

## The CONCEPT OF THE DAY banner above the board: a navy stadium with a gold
## rim, a lightbulb glyph inside its left end, a two-tone wordmark, and a
## short pair of gold wave lines trailing from its ends.
class TitleBanner extends Control:
	var k: float = 1.0
	var title: String = ""
	var _label: RichTextLabel = null

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label = RichTextLabel.new()
		_label.bbcode_enabled = true
		_label.fit_content = false
		_label.scroll_active = false
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_label.add_theme_font_override("normal_font", ThemeFactory.font(&"black"))
		_label.add_theme_color_override("default_color", Color("FFFFFF"))
		_label.add_theme_color_override("font_outline_color", Color("0A1A30"))
		_label.add_theme_constant_override("outline_size", 2)
		add_child(_label)
		set_title(title)

	func set_title(value: String) -> void:
		title = value
		if _label != null:
			_label.text = _colored_title(value)
		queue_redraw()

	## Two tones: the glue words are gold, the bookends are white, exactly as
	## the reference sets the wordmark.
	func _colored_title(text: String) -> String:
		var words := text.split(" ", false)
		if words.size() < 2:
			return "[color=#FFD84D]%s[/color]" % text
		var out := "[color=#FFFFFF]%s[/color]" % words[0]
		for i in range(1, words.size() - 1):
			out += " [color=#FFD84D]%s[/color]" % words[i]
		out += " [color=#FFFFFF]%s[/color]" % words[-1]
		return out

	func fit_title() -> void:
		if size.x < 60.0 or size.y < 14.0:
			return
		var bulb_pad: float = size.y * 0.62
		var avail_w: float = size.x - bulb_pad - 22.0
		var avail_h: float = size.y - 8.0
		var font: Font = ThemeFactory.font(&"black")
		var fs: int = maxi(11, int(round(size.y * 0.42 \
			* clampf(TextScale.factor(), 0.8, 1.4))))
		while fs > 10:
			var need: Vector2 = font.get_string_size(title,
				HORIZONTAL_ALIGNMENT_CENTER, -1, fs)
			if need.x <= avail_w and font.get_height(fs) <= avail_h:
				break
			fs -= 1
		_label.add_theme_font_size_override("normal_font_size", fs)
		_label.position = Vector2(bulb_pad * 0.5, 4.0)
		_label.size = Vector2(size.x - bulb_pad * 0.5, avail_h)

	func _draw() -> void:
		var r: float = minf(size.y * 0.44, 22.0)
		var body := Rect2(0.0, 0.0, size.x, size.y)
		if size.x < 60.0 or size.y < 14.0:
			return
		# Cast.
		RefArt.fill_round(self,
			Rect2(2.0, 4.0, size.x - 4.0, size.y - 4.0), r,
			Color(0.0, 0.0, 0.0, 0.30))
		# The two trailing wave lines, outside the pill.
		_squiggle(Vector2(0.0, size.y * 0.5), -1.0)
		_squiggle(Vector2(size.x, size.y * 0.5), 1.0)
		# Gold rim, then the navy body.
		RefArt.fill_round(self, body, r, AdventureHud.GOLD)
		RefArt.fill_round(self, body.grow(-maxf(2.5, 3.5 * k)),
			maxf(1.0, r - maxf(2.5, 3.5 * k)), Color("0F3A6B"))
		# A warm gloss along the top of the pill.
		var gloss := body.grow(-maxf(3.0, 4.5 * k))
		gloss.size.y = gloss.size.y * 0.40
		RefArt.fill_round(self, gloss, gloss.size.y * 0.5,
			Color(1.0, 1.0, 1.0, 0.10))
		# The lightbulb inside the left end of the pill.
		_bulb(size.y * 0.33, size.y * 0.5)

	func _squiggle(origin: Vector2, dir: float) -> void:
		var len: float = minf(size.x * 0.30, 64.0)
		if len < 12.0:
			return
		var pts := PackedVector2Array()
		var n: int = 20
		for i in n + 1:
			var t: float = float(i) / float(n)
			pts.append(Vector2(origin.x + dir * len * t,
				origin.y + sin(t * PI * 2.6) * 2.6))
		draw_polyline(pts, AdventureHud.GOLD, maxf(1.6, 2.2 * k), true)
		draw_circle(Vector2(origin.x + dir * (len + 5.0), origin.y), 2.2,
			AdventureHud.GOLD)

	func _bulb(cx: float, cy: float) -> void:
		var s: float = minf(size.y * 0.24, cy * 0.68)
		var c := Vector2(cx, cy)
		# Glass: a gold disc with an inner amber glow.
		draw_circle(c, s * 1.18, AdventureHud.GOLD)
		draw_circle(c, s, Color("FFE45C"))
		draw_circle(c + Vector2(-s * 0.22, -s * 0.22), s * 0.62,
			Color("FFF6C9"))
		# Filament: a small loop and stem.
		draw_arc(c + Vector2(0.0, -s * 0.18), s * 0.38, PI * 1.15, PI * 1.85,
			10, Color("B5761F"), maxf(1.2, 1.6 * k), true)
		draw_line(c + Vector2(0.0, s * 0.13), c + Vector2(0.0, s * 0.62),
			Color("B5761F"), maxf(1.2, 1.5 * k), true)
		# Base: two short bars, the screw thread.
		draw_line(c + Vector2(-s * 0.34, s * 0.78), c + Vector2(s * 0.34, s * 0.78),
			Color("B5761F"), maxf(1.5, 2.0 * k), true)
		draw_line(c + Vector2(-s * 0.22, s * 1.06), c + Vector2(s * 0.22, s * 1.06),
			Color("B5761F"), maxf(1.3, 1.7 * k), true)
		# Rays around the bulb.
		for i in 6:
			var a: float = -PI * 0.5 + (float(i) - 2.5) * 0.30
			var from := c + Vector2(cos(a), sin(a)) * s * 1.42
			var to := c + Vector2(cos(a), sin(a)) * s * 1.95
			draw_line(from, to, AdventureHud.GOLD, maxf(1.4, 1.7 * k), true)

## The atom divider between the banner and the reading panel.
class AtomDivider extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 80.0 or h < 8.0:
			return
		var cy: float = h * 0.55
		var c := Vector2(w * 0.5, cy)
		var line_col := Color(ThemeFactory.COLORS["blue_600"], 0.55)
		var r: float = maxf(6.5, h * 0.40)
		var gap: float = r * 2.5
		draw_line(Vector2(w * 0.05, cy), Vector2(c.x - gap, cy),
			line_col, maxf(1.0, 1.5 * k), true)
		draw_line(Vector2(c.x + gap, cy), Vector2(w * 0.95, cy),
			line_col, maxf(1.0, 1.5 * k), true)
		# Atom: three orbits at different angles + a gold nucleus.
		var orbit := Color(ThemeFactory.COLORS["blue_700"], 0.95)
		for rot in [0.0, 1.05, 2.09]:
			var u: float = cos(rot)
			var v: float = sin(rot)
			var pts := PackedVector2Array()
			for i in 36:
				var t: float = TAU * float(i) / 35.0
				var ex: float = cos(t) * r
				var ey: float = sin(t) * r * 0.42
				pts.append(c + Vector2(ex * u - ey * v, ex * v + ey * u))
			draw_polyline(pts, orbit, maxf(1.0, 1.3 * k), true)
		draw_circle(c, r * 0.20, AdventureHud.GOLD)

## The gold chevron badge at the right end of the Continue plate.
class ContinueBadge extends Control:
	var k: float = 1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 8.0:
			return
		var c: Vector2 = size * 0.5
		var r: float = d * 0.5
		draw_circle(c, r, AdventureHud.GOLD)
		draw_arc(c, r * 0.86, 0.0, TAU, 24, Color("B5790A"),
			maxf(1.1, 1.5 * k), true)
		# Navy chevron pointing right.
		var s: float = d * 0.30
		var lw: float = maxf(2.0, d * 0.135)
		var p0: Vector2 = c + Vector2(-s * 0.45, -s)
		var p1: Vector2 = c + Vector2(s * 0.58, 0.0)
		var p2: Vector2 = c + Vector2(-s * 0.45, s)
		draw_polyline(PackedVector2Array([p0, p1, p2]),
			ThemeFactory.COLORS["navy_700"], lw, true)

## Small fans of gold rays just outside both ends of the Continue plate.
class RayFans extends Control:
	var k: float = 1.0
	## Width of the strip outside the plate; the plate edges sit at
	## pad_ray and size.x - pad_ray in this control's local space.
	var pad_ray: float = 26.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var h: float = size.y
		if h < 10.0:
			return
		var cy: float = h * 0.5
		var pad: float = pad_ray
		var btn_w: float = size.x - pad * 2.0
		var lw: float = maxf(1.6, 2.3 * k)
		for side in [-1, 1]:
			var bx: float = pad if side < 0 else pad + btn_w
			for dy in [-1.0, 0.0, 1.0]:
				var reach: float = pad * (0.86 - 0.18 * absf(dy))
				var tip: Vector2 = Vector2(bx + side * reach,
					cy + dy * h * 0.34)
				var src: Vector2 = Vector2(bx + side * 2.0,
					cy + dy * h * 0.08)
				draw_line(src, tip, AdventureHud.GOLD, lw, true)
