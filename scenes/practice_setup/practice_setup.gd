extends Control

## CHALLENGE DIFFICULTY SELECTION
##
## =========================================================================
## WHAT THIS IS
## =========================================================================
##
## The premium adventure-game landing screen for Physics Challenge.
## Reached from the Learning Hub via the CHALLENGE tile.
##
## Three equally-sized illustrated difficulty cards - EASY (green),
## MEDIUM (blue), HARD (orange/red) - arranged horizontally on the Challenge's
## own clearing in the adventure world. Each card is cream parchment with a
## deep-gold rim, a coloured header band carrying the difficulty name and its
## subtitle, an original vector illustration of the physics idea, the approved
## description, the ACTUAL number of questions in the challenge bank for that
## difficulty, and a large PLAY plate.
##
## The floating header is the same one the neighbouring chapters wear: the
## cream/gold BACK plate, the parchment CHALLENGES banner with its subtitle
## chip, the student's real XP total, and the Settings plate.
##
## There is deliberately no mascot and no human figure on this screen. The
## world and the illustrations are the subject.
##
## ## WHAT IT DOES NOT DO
##
## It does not filter by law - Challenge is always the full mixed bank across
## all three laws. The difficulty is the only choice. It does not award XP or
## touch the official assessment record; Practice hands that responsibility to
## nobody, by construction.
##
## ## NAVIGATION
##
## PLAY on a card -> PracticeQuiz (via Router.practice_data) -> PracticeResults.
## BACK returns to the Learning Hub. Settings opens Settings.

const CARD_FACE := Color("FFF8E7")
const CARD_FACE_DEEP := Color("F8E6BC")
const CARD_EDGE := Color("C98712")
const CARD_INK := Color("16233A")
const CARD_MUTED := Color("56657C")
const BADGE_FACE := Color("FFF3D6")

var _k: float = 1.0
var _compact: bool = false
var _world: Control
var _stage: Control
var _header: Control
var _back: Button
var _banner: Control
var _xp: Control
var _gear: Button
var _cards: Array[PanelContainer] = []
var _card_parts: Array[Dictionary] = []
var _card_rest: Array[Vector2] = []
var _entered: bool = false


func _difficulty_data() -> Array:
	return [
		{
			"id": "easy",
			"title": "EASY",
			"subtitle": Localization.t("challenge_easy_subtitle"),
			"description": Localization.t("challenge_easy_desc"),
			"color": ThemeFactory.COLORS["green_600"],
			"color_light": ThemeFactory.COLORS["green_400"],
			"color_deep": ThemeFactory.COLORS["green_700"],
			"icon": "assets/icons/lucide/play_circle.svg",
			"illustration": "inertia",
		},
		{
			"id": "medium",
			"title": "MEDIUM",
			"subtitle": Localization.t("challenge_medium_subtitle"),
			"description": Localization.t("challenge_medium_desc"),
			"color": ThemeFactory.COLORS["blue_600"],
			"color_light": ThemeFactory.COLORS["blue_400"],
			"color_deep": ThemeFactory.COLORS["blue_700"],
			"icon": "assets/icons/lucide/play_circle.svg",
			"illustration": "force_motion",
		},
		{
			"id": "hard",
			"title": "HARD",
			"subtitle": Localization.t("challenge_hard_subtitle"),
			"description": Localization.t("challenge_hard_desc"),
			# A red-orange band keeps white type readable on the hottest card;
			# the illustration still speaks in the orange ramp.
			"color": ThemeFactory.COLORS["coral_600"],
			"color_light": ThemeFactory.COLORS["orange_400"],
			"color_deep": ThemeFactory.COLORS["coral_700"],
			"icon": "assets/icons/lucide/play_circle.svg",
			"illustration": "complex_physics",
		},
	]


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var vp: Vector2 = get_viewport_rect().size
	_k = clampf(vp.y / 720.0, 0.62, 1.0)
	_compact = vp.y < 640.0 or vp.x < 1024.0
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build()


func _build() -> void:
	var k: float = _k

	# Full-screen background world. Unchanged: this is the Challenge's own
	# clearing, and it carries no human figure.
	_world = ChallengeWorld.new()
	_world.name = "ChallengeWorld"
	_world.k = k
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)

	# Foreground UI layer.
	_stage = Control.new()
	_stage.name = "UILayer"
	_stage.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)

	# ---- Luxury header -----------------------------------------------------
	_header = Control.new()
	_header.name = "Header"
	_header.set_anchors_preset(Control.PRESET_FULL_RECT)
	_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(_header)

	_back = AdventureHud.back_plate(k)
	_back.name = "BackPlate"
	_back.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		Router.go_back("slide")
	)
	_header.add_child(_back)

	# The banner keeps the app-wide sign and leaf-framed board. Its chip is
	# this screen's own instruction.
	_banner = AdventureHud.banner(
		Localization.t("challenge_select_title"),
		Localization.t("app_name"),
		k,
		"",
		Localization.t("challenge_select_subtitle")
	)
	_banner.name = "ChallengeBanner"
	_header.add_child(_banner)

	_xp = AdventureHud.xp_pill(k)
	_xp.name = "XpPill"
	_header.add_child(_xp)

	_gear = AdventureHud.icon_plate(
		"res://assets/icons/lucide/settings.svg",
		Localization.t("settings"),
		k
	)
	_gear.name = "SettingsPlate"
	_gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide")
	)
	_header.add_child(_gear)

	# ---- Three difficulty cards -------------------------------------------
	for diff in _difficulty_data():
		var built := _build_difficulty_card(diff, k)
		var card: PanelContainer = built["root"]
		_stage.add_child(card)
		var index: int = _cards.size()
		_cards.append(card)
		_card_parts.append(built)
		_card_rest.append(Vector2.ZERO)
		card.mouse_entered.connect(_on_card_hover.bind(index, true))
		card.mouse_exited.connect(_on_card_hover.bind(index, false))

	_stage.resized.connect(_layout)
	resized.connect(_layout)
	_layout.call_deferred()
	_animate_in.call_deferred()


func _build_difficulty_card(diff: Dictionary, k: float) -> Dictionary:
	var id: String = str(diff["id"])
	var count: int = ContentDB.challenge_available_count(ContentDB.PRACTICE_MIXED, id)
	var band_color: Color = diff["color"]
	var band_deep: Color = diff["color_deep"]
	# Extra-large text needs a taller description and a slightly smaller
	# illustration; otherwise the approved copy is cut mid-sentence even
	# though nothing has left the viewport.
	var xl: bool = TextScale.factor() > 1.2

	var card := PanelContainer.new()
	card.name = "DifficultyCard_%s" % id
	card.mouse_filter = Control.MOUSE_FILTER_PASS
	card.clip_contents = true

	var card_sb := StyleBoxFlat.new()
	card_sb.bg_color = CARD_FACE
	card_sb.set_corner_radius_all(int(20.0))
	card_sb.border_width_left = 3
	card_sb.border_width_right = 3
	card_sb.border_width_top = 3
	card_sb.border_width_bottom = 3
	card_sb.border_color = CARD_EDGE
	card_sb.content_margin_left = 0
	card_sb.content_margin_right = 0
	card_sb.content_margin_top = 0
	card_sb.content_margin_bottom = 0
	ThemeFactory.apply_shadow(card_sb, "raised", 0.24)
	card.add_theme_stylebox_override("panel", card_sb)

	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 0)
	card.add_child(frame)

	# ---- Coloured header band ---------------------------------------------
	var band := PanelContainer.new()
	band.name = "HeaderBand"
	band.custom_minimum_size = Vector2(0.0, int((46.0 if _compact else 64.0) * k))
	var band_sb := StyleBoxFlat.new()
	band_sb.bg_color = band_color
	band_sb.border_width_bottom = 3
	band_sb.border_color = band_deep
	band_sb.content_margin_left = int(maxf(8.0, 12.0 * k))
	band_sb.content_margin_right = int(maxf(8.0, 12.0 * k))
	band_sb.content_margin_top = int(maxf(5.0, 9.0 * k))
	band_sb.content_margin_bottom = int(maxf(5.0, 9.0 * k))
	band.add_theme_stylebox_override("panel", band_sb)
	frame.add_child(band)

	var band_box := VBoxContainer.new()
	band_box.add_theme_constant_override("separation", 1)
	band_box.alignment = BoxContainer.ALIGNMENT_CENTER
	band.add_child(band_box)

	var title := UIKit.label(
		str(diff["title"]).to_upper(),
		maxi(15, int(round((21.0 if _compact else 30.0) * k))),
		ThemeFactory.COLORS["white"],
		&"black"
	)
	title.name = "DifficultyTitle"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.18))
	title.add_theme_constant_override("shadow_offset_x", 0)
	title.add_theme_constant_override("shadow_offset_y", 1)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band_box.add_child(title)

	var subtitle := UIKit.label(
		str(diff["subtitle"]).to_upper(),
		maxi(8, int(round((9.0 if _compact else 11.0) * k))),
		Color(1, 1, 1, 0.90),
		&"extrabold"
	)
	subtitle.name = "DifficultySubtitle"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	subtitle.autowrap_mode = TextServer.AUTOWRAP_OFF
	subtitle.clip_text = true
	subtitle.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band_box.add_child(subtitle)

	# ---- Cream body --------------------------------------------------------
	var body := MarginContainer.new()
	body.name = "Body"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body_margin: int = int((12.0 if _compact else 18.0) * k)
	body.add_theme_constant_override("margin_left", body_margin)
	body.add_theme_constant_override("margin_right", body_margin)
	body.add_theme_constant_override("margin_top", int((10.0 if _compact else 16.0) * k))
	body.add_theme_constant_override("margin_bottom", int((10.0 if _compact else 16.0) * k))
	frame.add_child(body)

	var body_vb := VBoxContainer.new()
	var sep: int = int((8.0 if _compact else 10.0) * k)
	body_vb.add_theme_constant_override("separation", sep)
	body.add_child(body_vb)

	# Illustration. Hidden on frames too short to give it honest room.
	var illus_holder := Control.new()
	illus_holder.name = "IllustrationHolder"
	illus_holder.custom_minimum_size = Vector2(0.0, int((70.0 if _compact else (140.0 if xl else 176.0)) * k))
	illus_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	illus_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body_vb.add_child(illus_holder)

	var illustration := _DifficultyIllustration.new()
	illustration.name = "Illustration"
	illustration.k = k
	illustration.difficulty_type = id
	illustration.set_anchors_preset(Control.PRESET_FULL_RECT)
	illustration.mouse_filter = Control.MOUSE_FILTER_IGNORE
	illus_holder.add_child(illustration)

	# Description. The box is fixed so the three cards keep identical geometry
	# whatever the copy length; the label centres itself inside it.
	var desc_holder := Control.new()
	desc_holder.name = "DescriptionHolder"
	desc_holder.custom_minimum_size = Vector2(0.0, int((56.0 if _compact else (104.0 if xl else 76.0)) * k))
	desc_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	desc_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body_vb.add_child(desc_holder)

	var desc := UIKit.label(
		str(diff["description"]),
		maxi(10, int(round((11.0 if _compact else 12.0) * k))),
		CARD_MUTED,
		&"regular"
	)
	desc.name = "Description"
	desc.set_anchors_preset(Control.PRESET_FULL_RECT)
	desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	desc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD
	desc.clip_text = true
	desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	desc_holder.add_child(desc)

	# Elastic gap, so the badge and PLAY sit on one baseline across all cards.
	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body_vb.add_child(spacer)

	# ---- Question-count badge ---------------------------------------------
	var count_wrap := CenterContainer.new()
	count_wrap.name = "CountWrap"
	count_wrap.custom_minimum_size = Vector2(0.0, int(36.0 * k))
	count_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body_vb.add_child(count_wrap)

	var count_badge := PanelContainer.new()
	count_badge.name = "CountBadge"
	count_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var csb := StyleBoxFlat.new()
	csb.bg_color = BADGE_FACE
	csb.set_corner_radius_all(ThemeFactory.radius("pill"))
	csb.border_width_left = 2
	csb.border_width_right = 2
	csb.border_width_top = 2
	csb.border_width_bottom = 2
	csb.border_color = CARD_EDGE
	csb.content_margin_left = int(maxf(10.0, 14.0 * k))
	csb.content_margin_right = int(maxf(10.0, 14.0 * k))
	csb.content_margin_top = int(maxf(3.0, 5.0 * k))
	csb.content_margin_bottom = int(maxf(3.0, 5.0 * k))
	ThemeFactory.apply_shadow(csb, "raised", 0.10)
	count_badge.add_theme_stylebox_override("panel", csb)
	count_wrap.add_child(count_badge)

	var count_row := HBoxContainer.new()
	count_row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	count_row.alignment = BoxContainer.ALIGNMENT_CENTER
	count_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count_badge.add_child(count_row)

	var trophy := TextureRect.new()
	trophy.name = "Trophy"
	trophy.texture = load("res://assets/icons/lucide/trophy.svg")
	trophy.custom_minimum_size = Vector2(int(maxf(13.0, 17.0 * k)), int(maxf(13.0, 17.0 * k)))
	trophy.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	trophy.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	trophy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	trophy.modulate = band_color
	count_row.add_child(trophy)

	# "QUESTIONS AVAILABLE" on roomy frames; the short form when a small
	# screen is driving an extra-large text scale (which clips a wide pill).
	var count_key: String = "questions_short" if (_compact or xl) else "questions_available"
	var count_label := UIKit.label(
		"%d %s" % [count, Localization.t(count_key).to_upper()],
		maxi(10, int(round(12.5 * k))),
		AdventureHud.NAVY,
		&"black"
	)
	count_label.name = "CountLabel"
	count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count_row.add_child(count_label)

	# ---- PLAY --------------------------------------------------------------
	var play_btn := Button.new()
	play_btn.name = "PlayButton"
	play_btn.text = Localization.t("challenge_play").to_upper()
	play_btn.set_meta("practice_difficulty", id)
	play_btn.custom_minimum_size = Vector2(0.0, maxf(46.0, (50.0 if _compact else 58.0) * k))
	play_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_btn.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(play_btn, "button", maxi(14, int(round(18.0 * k))))
	play_btn.clip_text = false
	_dress_play(play_btn, band_color, band_deep)

	Motion.make_interactive(play_btn, ThemeFactory.PRESS_SCALE, 1.02)

	if count <= 0:
		play_btn.disabled = true

	play_btn.pressed.connect(func() -> void:
		if play_btn.disabled:
			AudioManager.sfx("error")
			return
		AudioManager.sfx("select")
		_on_play_difficulty(id)
	)
	body_vb.add_child(play_btn)

	return {
		"root": card,
		"band": band,
		"subtitle": subtitle,
		"illustration": illus_holder,
		"description": desc_holder,
		"play": play_btn,
	}


func _dress_play(btn: Button, base: Color, deep: Color) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = base
	normal.set_corner_radius_all(ThemeFactory.radius("lg"))
	normal.content_margin_left = 18
	normal.content_margin_right = 18
	normal.content_margin_top = 10
	normal.content_margin_bottom = 10
	normal.border_width_left = 2
	normal.border_width_right = 2
	normal.border_width_top = 2
	normal.border_width_bottom = 2
	normal.border_color = deep
	ThemeFactory.apply_shadow(normal, "raised", 0.18)
	btn.add_theme_stylebox_override("normal", normal)

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = base.lightened(0.10)
	hover.border_color = deep.lightened(0.18)
	ThemeFactory.apply_shadow(hover, "hover", 0.20)
	btn.add_theme_stylebox_override("hover", hover)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = base.darkened(0.10)
	pressed.border_color = deep
	ThemeFactory.apply_shadow(pressed, "pressed", 0.10)
	btn.add_theme_stylebox_override("pressed", pressed)

	var focus := normal.duplicate() as StyleBoxFlat
	focus.bg_color = base.lightened(0.10)
	focus.border_color = ThemeFactory.COLORS["cyan_500"]
	ThemeFactory.apply_shadow(focus, "hover", 0.20)
	btn.add_theme_stylebox_override("focus", focus)

	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = ThemeFactory.COLORS["peach_300"]
	disabled.border_color = ThemeFactory.COLORS["peach_600"]
	ThemeFactory.apply_shadow(disabled, "flat", 0.0)
	btn.add_theme_stylebox_override("disabled", disabled)

	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		btn.add_theme_color_override(st, ThemeFactory.COLORS["white"])
	btn.add_theme_color_override("font_disabled_color", ThemeFactory.COLORS["text_muted"])


# --------------------------------------------------------------------- layout

func _layout() -> void:
	if _stage == null or not is_instance_valid(_stage):
		return
	var w: float = size.x
	var h: float = size.y
	if w < 120.0 or h < 90.0 or _cards.is_empty():
		return
	var k: float = _k

	# ---- floating header ---------------------------------------------------
	var side: float = clampf(w * 0.014, 6.0, 22.0)
	var top: float = clampf(h * 0.012, 3.0, 10.0)
	var banner_h: float = clampf(h * 0.165, 52.0, 124.0)
	var plate_h: float = clampf(h * 0.075, 44.0, 54.0)
	var back_w: float = clampf(w * 0.115, 96.0, 168.0)
	var icon_side: float = clampf(h * 0.075, 44.0, 54.0)
	if _back != null:
		plate_h = maxf(plate_h, _back.get_combined_minimum_size().y)
		back_w = maxf(back_w, _back.get_combined_minimum_size().x)
	if _gear != null:
		icon_side = maxf(icon_side, _gear.get_combined_minimum_size().x)
		icon_side = maxf(icon_side, _gear.get_combined_minimum_size().y)
	var gap: float = clampf(w * 0.008, 4.0, 10.0)
	var xp_w: float = _xp.get_combined_minimum_size().x if _xp != null else 0.0
	xp_w = maxf(xp_w, 88.0)
	var right_w: float = icon_side + xp_w + gap
	var banner_w: float = clampf(w * 0.460, 236.0, 680.0)
	banner_w = minf(banner_w,
		w - 2.0 * (maxf(back_w, right_w) + side + gap) - 14.0)
	banner_w = maxf(banner_w, 150.0)

	_banner.position = Vector2((w - banner_w) * 0.5, top)
	_banner.size = Vector2(banner_w, banner_h)

	var row_y: float = top + banner_h * 0.30
	_back.position = Vector2(side, row_y + (banner_h * 0.62 - plate_h) * 0.5)
	_back.size = Vector2(back_w, plate_h)

	if _gear != null:
		_gear.position = Vector2(w - side - icon_side,
			row_y + (banner_h * 0.62 - icon_side) * 0.5)
		_gear.size = Vector2(icon_side, icon_side)
	if _xp != null:
		var xp_h: float = maxf(30.0, icon_side * 0.80)
		_xp.position = Vector2(w - side - icon_side - gap - xp_w,
			row_y + (banner_h * 0.62 - xp_h) * 0.5)
		_xp.size = Vector2(xp_w, xp_h)

	# ---- the three cards ---------------------------------------------------
	var stage_top: float = top + banner_h + clampf(h * 0.018, 3.0, 14.0)
	var stage_bottom: float = h - clampf(h * 0.028, 4.0, 22.0)
	var margin: float = maxf(side, clampf(w * 0.018, 8.0, 24.0))
	var avail: float = maxf(300.0, w - margin * 2.0)
	var row_gap: float = clampf(w * 0.020, 6.0, 30.0)
	var card_w: float = (avail - row_gap * 2.0) / 3.0
	card_w = clampf(card_w, 96.0, 360.0)
	var row_w: float = card_w * 3.0 + row_gap * 2.0
	var row_x: float = margin + (avail - row_w) * 0.5
	var region_h: float = maxf(120.0, stage_bottom - stage_top)
	var card_h: float = minf(region_h, 520.0)
	var y0: float = stage_top + maxf(0.0, (region_h - card_h) * 0.5)

	# Content that cannot be honest at this size is removed rather than
	# crushed. The card always keeps its band, count and PLAY.
	var xl: bool = TextScale.factor() > 1.2
	var show_subtitle: bool = card_w >= 214.0
	var show_illus: bool = card_h >= 330.0 and card_w >= 220.0
	var show_desc: bool = card_h >= 300.0 and card_w >= 200.0 \
		and not (_compact and xl)

	for i in _cards.size():
		var card: PanelContainer = _cards[i]
		var parts: Dictionary = _card_parts[i]
		var rest := Vector2(row_x + (card_w + row_gap) * float(i), y0)
		_card_rest[i] = rest
		card.position = rest
		card.size = Vector2(card_w, card_h)
		card.pivot_offset = card.size * 0.5
		card.scale = Vector2.ONE

		var subtitle: Control = parts["subtitle"]
		subtitle.visible = show_subtitle
		var illus: Control = parts["illustration"]
		illus.visible = show_illus
		var desc: Control = parts["description"]
		desc.visible = show_desc


# ------------------------------------------------------------------ animation

func _animate_in() -> void:
	if _entered:
		return
	_entered = true
	if not Motion.enabled() or not Quality.transitions_enabled:
		return

	# A short header glow-in, so the flotilla settles before the cards arrive.
	if _header != null:
		_header.modulate.a = 0.0
		var head_tw := create_tween()
		head_tw.tween_property(_header, "modulate:a", 1.0, 0.26)
	if _banner != null:
		_banner.pivot_offset = _banner.size * 0.5
		_banner.scale = Vector2(0.97, 0.97)
		var ban_tw := create_tween()
		ban_tw.tween_property(_banner, "scale", Vector2.ONE, 0.36) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	# Cards fade and rise into place, one after the other. The downward start
	# offset is capped by the room actually left under the card, so the entrance
	# can never push a card - or its PLAY plate - off a short viewport.
	for i in _cards.size():
		var card: Control = _cards[i]
		var rest: Vector2 = _card_rest[i]
		var room: float = maxf(0.0,
			(size.y - 1.0) - (rest.y + card.size.y))
		var rise: float = minf(18.0 * _k, room)
		card.modulate.a = 0.0
		card.scale = Vector2(0.97, 0.97)
		card.position = rest + Vector2(0.0, rise)
		var tw := create_tween().set_parallel(true)
		tw.tween_property(card, "modulate:a", 1.0, 0.26) \
			.set_delay(0.05 * float(i))
		tw.tween_property(card, "position", rest, 0.34) \
			.set_delay(0.05 * float(i)) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(card, "scale", Vector2.ONE, 0.34) \
			.set_delay(0.05 * float(i)) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _on_card_hover(index: int, hovered: bool) -> void:
	if index < 0 or index >= _cards.size():
		return
	if not Motion.enabled() or not Quality.transitions_enabled:
		return
	var card: Control = _cards[index]
	if not is_instance_valid(card) or not card.is_inside_tree():
		return
	card.pivot_offset = card.size * 0.5
	if card.has_meta("lift_tw"):
		var old: Variant = card.get_meta("lift_tw")
		if is_instance_valid(old) and old is Tween:
			(old as Tween).kill()
		card.remove_meta("lift_tw")
	var rest: Vector2 = _card_rest[index]
	var target_y: float = rest.y - 6.0 * _k if hovered else rest.y
	var tw := create_tween().set_parallel(true)
	tw.tween_property(card, "position:y", target_y, 0.14) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(card, "scale",
		Vector2(1.014, 1.014) if hovered else Vector2.ONE, 0.14) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	card.set_meta("lift_tw", tw)


# --------------------------------------------------------------------- routing

func _on_play_difficulty(difficulty: String) -> void:
	var safe_diff := str(difficulty).strip_edges().to_lower()
	if safe_diff != "easy" and safe_diff != "medium" and safe_diff != "hard":
		safe_diff = "easy"
	var questions: Array = []
	var ids: Array = []
	if ContentDB != null:
		var raw_ids: Variant = ContentDB.challenge_question_ids_for_difficulty(ContentDB.PRACTICE_MIXED, safe_diff)
		if raw_ids is Array:
			ids = (raw_ids as Array).duplicate()
	if not ids.is_empty():
		ids.shuffle()
		var take: Array = ids.slice(0, mini(10, ids.size()))
		for qid in take:
			if ContentDB == null:
				continue
			var qv: Variant = ContentDB.question_by_id(str(qid))
			if qv is Dictionary and not (qv as Dictionary).is_empty():
				questions.append((qv as Dictionary).duplicate(true))
	if questions.is_empty():
		if is_instance_valid(AudioManager) and AudioManager.has_method("sfx"):
			AudioManager.sfx("error")
		push_warning("[Challenge] No questions available for difficulty: %s" % safe_diff)
		return
	if is_instance_valid(Router):
		Router.practice_data = {
			"law_id": ContentDB.PRACTICE_MIXED,
			"difficulty": safe_diff,
			"length": questions.size(),
			"questions": questions,
			"short": ids.size() < 10,
			"delivered": questions.size(),
		}
		var path := "%s?law=%s&difficulty=%s&length=%d" % [Router.PRACTICE_QUIZ_PATH, ContentDB.PRACTICE_MIXED, safe_diff, questions.size()]
		Router.goto(path, "scale")
	else:
		push_warning("[Challenge] Router unavailable; cannot open quiz")


func _process(delta: float) -> void:
	if is_instance_valid(_world) and _world.has_method("advance_time"):
		_world.advance_time(delta)


class _DifficultyIllustration extends Control:
	var k: float = 1.0
	var difficulty_type: String = "easy"

	func _ready() -> void:
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return

		match difficulty_type:
			"easy":
				_draw_easy(w, h)
			"medium":
				_draw_medium(w, h)
			"hard":
				_draw_hard(w, h)

	func _draw_easy(w: float, h: float) -> void:
		# Simple motion: a ball rolling on a flat surface (Newton's First Law)
		var cx := w * 0.5
		var cy := h * 0.56
		var r := minf(w * 0.11, h * 0.22)

		# Ground line
		draw_line(Vector2(w * 0.1, cy + r), Vector2(w * 0.9, cy + r),
			ThemeFactory.COLORS["green_600"], maxf(2.0, 3.0 * k))

		# Ball
		draw_circle(Vector2(cx, cy), r, ThemeFactory.COLORS["green_500"])
		draw_circle(Vector2(cx, cy), r * 0.85, ThemeFactory.COLORS["green_400"])
		# Ball detail - rotation indicator
		draw_line(Vector2(cx, cy), Vector2(cx + r * 0.7, cy),
			ThemeFactory.COLORS["green_700"], maxf(2.0, 3.0 * k))
		draw_circle(Vector2(cx + r * 0.7, cy), maxf(2.0, 3.0 * k),
			ThemeFactory.COLORS["green_700"])

		# Motion arrow (rightward)
		var arrow_x := cx + r * 1.45
		var arrow_y := cy - r * 0.55
		_draw_arrow(arrow_x, arrow_y, r * 1.0, 0, ThemeFactory.COLORS["green_600"])

		# "Constant velocity" label
		var label := "CONSTANT VELOCITY"
		var font := ThemeFactory.font(&"extrabold")
		var fs := maxi(8, int(12 * k))
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(cx - ts.x * 0.5, cy + r * 1.95),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["green_700"])

	func _draw_medium(w: float, h: float) -> void:
		# Force and motion: a cart being pushed (Newton's Second Law)
		var cx := w * 0.5
		var cy := h * 0.54
		var cart_w := minf(w * 0.38, h * 0.66)
		var cart_h := cart_w * 0.26
		var wheel_r := cart_h * 0.42

		# Ground
		draw_line(Vector2(w * 0.1, cy + cart_h * 0.5), Vector2(w * 0.9, cy + cart_h * 0.5),
			ThemeFactory.COLORS["blue_600"], maxf(2.0, 3.0 * k))

		# Cart body
		var body_rect := Rect2(cx - cart_w * 0.5, cy - cart_h * 0.5, cart_w, cart_h)
		draw_rect(body_rect, ThemeFactory.COLORS["blue_500"])
		draw_rect(body_rect.grow(-maxf(1.0, 2.0 * k)), ThemeFactory.COLORS["blue_400"])

		# Wheels
		draw_circle(Vector2(cx - cart_w * 0.3, cy + cart_h * 0.5), wheel_r, ThemeFactory.COLORS["navy_700"])
		draw_circle(Vector2(cx - cart_w * 0.3, cy + cart_h * 0.5), wheel_r * 0.6, ThemeFactory.COLORS["blue_300"])
		draw_circle(Vector2(cx + cart_w * 0.3, cy + cart_h * 0.5), wheel_r, ThemeFactory.COLORS["navy_700"])
		draw_circle(Vector2(cx + cart_w * 0.3, cy + cart_h * 0.5), wheel_r * 0.6, ThemeFactory.COLORS["blue_300"])

		# Force arrow (pushing from left)
		var arrow_x := cx - cart_w * 0.72
		var arrow_y := cy - cart_h * 0.15
		_draw_arrow(arrow_x, arrow_y, cart_w * 0.44, 0, ThemeFactory.COLORS["blue_600"])

		# F=ma label
		var label := "F = m × a"
		var font := ThemeFactory.font(&"extrabold")
		var fs := maxi(8, int(13 * k))
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(cx - ts.x * 0.5, cy + cart_h * 1.9),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["blue_700"])

	func _draw_hard(w: float, h: float) -> void:
		# Complex physics: action-reaction pair (Newton's Third Law)
		var cx := w * 0.5
		var cy := h * 0.54
		var obj_w := minf(w * 0.20, h * 0.36)
		var obj_h := obj_w

		# Ground
		draw_line(Vector2(w * 0.1, cy + obj_h * 0.5), Vector2(w * 0.9, cy + obj_h * 0.5),
			ThemeFactory.COLORS["orange_600"], maxf(2.0, 3.0 * k))

		# Object A (left)
		var ax := cx - obj_w * 1.3
		var ay := cy
		draw_rect(Rect2(ax - obj_w * 0.5, ay - obj_h * 0.5, obj_w, obj_h),
			ThemeFactory.COLORS["orange_500"])
		draw_rect(Rect2(ax - obj_w * 0.5 + maxf(1.0, 2.0 * k), ay - obj_h * 0.5 + maxf(1.0, 2.0 * k),
			obj_w - maxf(2.0, 4.0 * k), obj_h - maxf(2.0, 4.0 * k)), ThemeFactory.COLORS["orange_400"])
		# A label
		var font := ThemeFactory.font(&"extrabold")
		var fs := maxi(8, int(12 * k))
		draw_string(font, Vector2(ax - fs * 0.3, ay + fs * 0.3), "A",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["white"])

		# Object B (right)
		var bx := cx + obj_w * 1.3
		var by := cy
		draw_rect(Rect2(bx - obj_w * 0.5, by - obj_h * 0.5, obj_w, obj_h),
			ThemeFactory.COLORS["coral_500"])
		draw_rect(Rect2(bx - obj_w * 0.5 + maxf(1.0, 2.0 * k), by - obj_h * 0.5 + maxf(1.0, 2.0 * k),
			obj_w - maxf(2.0, 4.0 * k), obj_h - maxf(2.0, 4.0 * k)), ThemeFactory.COLORS["coral_400"])
		# B label
		draw_string(font, Vector2(bx - fs * 0.3, by + fs * 0.3), "B",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["white"])

		# Action force arrow (A -> B)
		_draw_arrow(ax + obj_w * 0.5, ay, (bx - ax - obj_w) * 0.5, 0, ThemeFactory.COLORS["orange_600"])
		# Reaction force arrow (B -> A)
		_draw_arrow(bx - obj_w * 0.5, by + obj_h * 0.3, -(bx - ax - obj_w) * 0.5, PI, ThemeFactory.COLORS["coral_600"])

		# F(A on B) = -F(B on A) label
		var label := "F(A->B) = -F(B->A)"
		fs = maxi(7, int(11 * k))
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(cx - ts.x * 0.5, cy + obj_h * 1.15),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["orange_700"])

	func _draw_arrow(x: float, y: float, length: float, angle: float, color: Color) -> void:
		var end_x := x + cos(angle) * length
		var end_y := y + sin(angle) * length
		var head_len := minf(length * 0.25, maxf(8.0, 12.0 * k))
		var head_angle := PI / 6

		# Shaft
		draw_line(Vector2(x, y), Vector2(end_x, end_y), color, maxf(3.0, 4.0 * k))
		# Head
		draw_line(Vector2(end_x, end_y),
			Vector2(end_x - cos(angle - head_angle) * head_len,
				end_y - sin(angle - head_angle) * head_len), color, maxf(3.0, 4.0 * k))
		draw_line(Vector2(end_x, end_y),
			Vector2(end_x - cos(angle + head_angle) * head_len,
				end_y - sin(angle + head_angle) * head_len), color, maxf(3.0, 4.0 * k))
