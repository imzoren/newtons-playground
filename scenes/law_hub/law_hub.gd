extends Control

## LAW HUB - one law's learning experience.
##
## =========================================================================
## WHY THIS SCREEN EXISTS AGAIN
## =========================================================================
##
##   CONCEPT OF THE DAY -> CHOICES -> SELECT LAWS -> LAW HUB
##
## When the learner arrives here they have chosen an APPROACH but the LAW has
## only just been named, and this screen is where the two meet. It is not a menu
## of ways out of the app; it is the four activities of the law they are
## actually studying, for the session they are actually on, with the approach
## they said they wanted marked so the choice is honoured rather than discarded.
##
## No Learn / Simulate / Progress / Settings rail. No PROCEED. Every card is
## itself the action.

const TOUCH_MIN_PX := 44.0

var law_id: String = "first"
var session_no: int = 1
var _k: float = 1.0

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_k = clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	law_id = GameState.resolve_law()
	GameState.set_current_law(law_id)
	session_no = GameState.resolve_session()
	GameState.set_current_session(session_no)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build()

func _build() -> void:
	var law: Dictionary = ContentDB.law_by_id(law_id)
	if law.is_empty():
		law = ContentDB.LAWS[0]
		law_id = str(law.id)
	var k: float = _k

	# The same bright physics world every menu sits in. This screen used to be
	# a blush page under a navy toolbar; it is now part of the same place.
	WorldScene.field(self, k)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", RefKit.s(34, k))
	margin.add_theme_constant_override("margin_right", RefKit.s(34, k))
	margin.add_theme_constant_override("margin_top", RefKit.s(12, k))
	margin.add_theme_constant_override("margin_bottom", RefKit.s(12, k))
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	# Scrollable, because the title bar, the session row and the activity grid
	# together need slightly more than 812x375 offers, and a VBox cannot shrink
	# below its children's minimum - the page simply ran off the bottom.
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(scroll)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", RefKit.s(12, k))
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	scroll.add_child(vb)

	# ---- masthead: back | law badge + name | gear -------------------------
	vb.add_child(WorldScene.masthead(ContentDB.law_title(law),
		ContentDB.session_title(session_no), k,
		{"badge": str(law.get("number", "")).to_upper(),
		 "back_action": func() -> void:
			AudioManager.sfx("back")
			Router.goto(Router.SELECT_LAWS_PATH, "slide")}))

	# ---- the active session, as a row of station chips ---------------------
	_build_session_switch(vb, k)

	# ---- the four activities, same cards as the Choices screen ------------
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(center)

	var grid := GridContainer.new()
	grid.columns = 2
	var gap_x: int = RefKit.s(20, k)
	var gap_y: int = RefKit.s(16, k)
	grid.add_theme_constant_override("h_separation", gap_x)
	grid.add_theme_constant_override("v_separation", gap_y)
	var pad: int = RefKit.s(44, k)
	var avail: float = get_viewport_rect().size.x - float((RefKit.s(34, k) + pad) * 2)
	var grid_w: float = minf(RefKit.s(720, k), avail)
	grid.custom_minimum_size.x = grid_w
	var col_w: float = (grid_w - float(gap_x)) * 0.5
	var art: float = clampf(RefKit.s(92, k), 56.0, col_w * 0.42)

	center.add_child(grid)

	var chosen: String = GameState.chosen_mode()
	var i: int = 0
	for a in ContentDB.activities_for(law_id):
		var activity_id := str(a.get("id", ""))
		var lock_reason := GameState.activity_lock_reason(session_no, activity_id)
		var card := _activity_card(a, k, activity_id == chosen, art, lock_reason)
		card.custom_minimum_size.x = col_w
		card.custom_minimum_size.y = art + float(RefKit.s(12, k)) * 2.0
		grid.add_child(card)
		Motion.card_enter(card, float(i) * 0.06)
		i += 1

## The two sessions this law owns, as a row of chips.
func _build_session_switch(host: VBoxContainer, k: float) -> void:
	var owned: Array = ContentDB.sessions_for_law(law_id)
	if owned.size() <= 1:
		return
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", RefKit.s(8, k))
	host.add_child(row)

	for s in owned:
		var n: int = int(s)
		var active: bool = n == session_no
		var b := Button.new()
		b.text = ContentDB.session_title(n)
		b.custom_minimum_size = Vector2(maxf(120.0, 140.0 * k),
			maxf(TOUCH_MIN_PX, 46.0 * k))
		b.clip_text = false
		b.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
		TextScale.apply_to(b, "button", ThemeFactory.fs("button", k))
		var fg: Color = ThemeFactory.COLORS["white"] if active \
			else ThemeFactory.COLORS["text_dark"]
		for st in ["font_color", "font_color_hover", "font_color_pressed",
				"font_focus_color"]:
			b.add_theme_color_override(st, fg)
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(ThemeFactory.radius("pill"))
		if active:
			sb.bg_color = ThemeFactory.COLORS["blue_600"]
			sb.border_color = ThemeFactory.COLORS["blue_700"]
		else:
			sb.bg_color = ThemeFactory.COLORS["paper"]
			sb.border_color = ThemeFactory.COLORS["paper_border"]
		var w: int = ThemeFactory.stroke("hairline")
		sb.border_width_left = w
		sb.border_width_right = w
		sb.border_width_top = w
		sb.border_width_bottom = w
		sb.content_margin_left = RefKit.s(16, k)
		sb.content_margin_right = RefKit.s(16, k)
		ThemeFactory.apply_shadow(sb, "raised" if active else "flat", 0.10)
		b.add_theme_stylebox_override("normal", sb)
		var hover := sb.duplicate() as StyleBoxFlat
		hover.bg_color = ThemeFactory.COLORS["blue_500"] if active \
			else ThemeFactory.COLORS["blue_50"]
		ThemeFactory.apply_shadow(hover, "hover", 0.14)
		b.add_theme_stylebox_override("hover", hover)
		var pressed := sb.duplicate() as StyleBoxFlat
		pressed.bg_color = ThemeFactory.COLORS["blue_700"] if active \
			else ThemeFactory.COLORS["blue_100"]
		b.add_theme_stylebox_override("pressed", pressed)
		b.add_theme_stylebox_override("focus", hover)
		Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.025)
		b.set_meta("session", n)
		if active:
			b.set_meta("chosen", true)
		b.pressed.connect(func() -> void:
			AudioManager.sfx("click")
			if n == session_no:
				return
			GameState.set_current_session(n)
			Router.goto(_self_path(), "scale"))
		row.add_child(b)

func _self_path() -> String:
	return "%s?law=%s&session=%d" % [Router.LAW_HUB_PATH, law_id, session_no]

## One activity card, the same red illustrated banner the Choices screen shows,
## with the approach the learner picked flagged in the corner.
func _activity_card(a: Dictionary, k: float, is_chosen: bool, art: float,
		lock_reason: String = "") -> Button:
	var kind: String = str(a.get("art", ""))
	var title: String = Localization.t(str(a.get("label", "")))
	# Client name on top, framework name beneath, exactly as the Choices screen
	# draws the same four rows.
	var framework: String = Localization.t(str(a.get("desc", "")))
	var lock_text: String = RefKit.activity_lock_message(lock_reason)
	var card := RefKit.choice_card(kind, title, framework, art, k, lock_text)
	card.tooltip_text = lock_text if not lock_text.is_empty() \
		else Localization.t(str(a.get("tip", "")))
	card.set_meta("category", str(a.get("id", "")))
	if not lock_text.is_empty():
		card.set_meta("locked", true)
		card.set_meta("lock_reason", lock_reason)
		return card
	if is_chosen:
		card.set_meta("chosen", true)
		# Honour the approach chosen on the Choices screen with a visible mark,
		# not just a meta the learner cannot see.
		var mark := Label.new()
		mark.text = Localization.t("your_choice")
		mark.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
		TextScale.apply_to(mark, "body", maxi(9, RefKit.s(11, k)))
		mark.add_theme_color_override("font_color", ThemeFactory.COLORS["orange_600"])
		mark.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		mark.offset_left = -RefKit.s(120, k)
		mark.offset_right = -RefKit.s(10, k)
		mark.offset_top = RefKit.s(5, k)
		mark.offset_bottom = RefKit.s(5, k) + RefKit.s(16, k)
		mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(mark)
	var target: String = ContentDB.activity_scene(law_id, str(a.get("id", "")), session_no)
	if target.is_empty():
		card.disabled = true
		return card
	card.pressed.connect(func() -> void:
		AudioManager.sfx("select")
		Router.goto(target, "scale"))
	return card

func _art_kind(a: Dictionary) -> String:
	return str(a.get("art", ""))