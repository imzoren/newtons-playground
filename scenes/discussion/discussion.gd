extends Control

## DISCUSSION - the official five-page lesson reader
##
## The lecture for each session comes from `data/lessons.json` and is presented
## as five pages:
##   1 OVERVIEW     - title, official competency and a topic diagram
##   2 OBJECTIVES   - official objectives plus the session's key terms
##   3 KEY CONCEPTS - the official formula/concept statements
##   4 DISCUSSION   - the official lecture text
##   5 SUMMARY      - the official summary and simulation instructions
##
## Navigation (section 25/27): SPEAKER / BACK / SIMULATION / NEXT (DONE on the
## last page), never PROCEED, with a five-dot progress indicator. The FOOTER's
## BACK steps back a page; the HEADER's back arrow leaves the reader for the
## declared parent - the Choices screen for this law and session. Android Back
## follows the footer's page-aware rule.

# The five page indices. The constant names are historical; the page headings
# shown to the learner are OVERVIEW / OBJECTIVES / KEY CONCEPTS / DISCUSSION /
# SUMMARY.
const PAGE_ILLUSTRATION := 0
const PAGE_GIVEN := 1
const PAGE_FORMULA := 2
const PAGE_CALCULATION := 3
const PAGE_EVALUATION := 4
const PAGE_COUNT := 5

# The Lecture wears the Vocabulary screen's material: a cream board with a
# gold rim on the shared teal world, navy ink and gold accents. These tints are
# the board's own, kept local so the shared AdventureHud palette is untouched.
const CREAM := Color("FDF4DE")
const PAPER := Color("FFFDF6")
const GOLD := Color("E0A93B")

var law_id: String = "first"
var session_no: int = 1
var _page: int = 0
var _k_scale: float = 1.0

var _content: PanelContainer
## The reader's cream board, its inner rule, its page margin and the two chrome
## bars. They are all kept, but on the lecture page they are put away: that page
## is an immersive presentation, not a page of the reader.
var _inset: PanelContainer
var _margin: MarginContainer
var _header: Control
var _footer: Control
var _content_style: StyleBoxFlat
var _inset_style: StyleBoxFlat
## The neutral field behind the presentation, so no part of the illustrated
## reader shows through the letterbox around an off-aspect slide.
var _present_bg: ColorRect
var _presenting: bool = false
var _base_margins: Dictionary = {}
var _page_host: ScrollContainer
## The fixed-view guided lecture on the DISCUSSION page. Rebuilt per page, so
## a page change can never leave a freed deck behind a live member reference.
var _lecture_deck: Control = null
## The illustrated teal world behind the reader (Vocabulary's field).
var _world: LearningHubWorld
## The speaker control for the page.
##
## The source's lecture spec asks for the body to be readable aloud, and a
## long physics page on a small screen is exactly the text a learner cannot
## read comfortably. It is a BUTTON, not an automatic reading: the page stays
## silent until the learner asks, and the control is built only on a platform
## that has a voice.
var _say_control: Control
var _counter_label: Label
var _back_btn: Button
var _sim_btn: Button
var _next_btn: Button
var _anim_token: int = 0

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_k_scale = clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	law_id = GameState.resolve_law()
	GameState.set_current_law(law_id)
	session_no = GameState.resolve_session()
	GameState.set_current_session(session_no)
	AudioManager.play_music(AudioManager.MUSIC_LEARN)
	# All eight sessions have a lecture, so the placeholder below is only
	# reachable if a future data file leaves one out.
	_no_problem = not ContentDB.session_has_discussion(session_no)
	_build()
	if _no_problem:
		_show_pending()
		return
	# Restore an exact lesson when returning from a simulation shortcut.
	var restore_page: int = -1
	var restore_scroll: int = 0
	if GameState.discussion_return_pending:
		restore_page = GameState.discussion_return_page
		restore_scroll = GameState.discussion_return_scroll
		GameState.discussion_return_pending = false
		GameState.discussion_return_page = -1
		GameState.discussion_return_scroll = 0
	# A deep link may open the lecture on a particular page. That is what the
	# capture harness uses to reach the worked examples and the sample
	# problems, which live on the DISCUSSION page.
	var want_page: int = int(Router.nav_params.get("page", 0))
	if restore_page >= 0:
		_page = clampi(restore_page, 0, PAGE_COUNT - 1)
	elif want_page > 0:
		_page = clampi(want_page, 0, PAGE_COUNT - 1)
	_show_page(_page, 0.0)
	if restore_page >= 0:
		call_deferred("_restore_discussion_scroll", restore_scroll)

## Shown inside the built reader when the session has no guided problem. The
## screen shell is already on show, so the placeholder is a note in the page
## area rather than a second, differently styled page.
func _show_pending() -> void:
	var k := _k_scale
	for c in _page_host.get_children():
		c.queue_free()
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	_page_host.add_child(vb)
	var note := UIKit.label(Localization.t("session_content_pending"),
		ThemeFactory.fs("body", k), ThemeFactory.COLORS["text_dark"], &"bold")
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(note)
	if _next_btn != null:
		_next_btn.disabled = true
	if _sim_btn != null:
		_sim_btn.disabled = true

## True when this session has no guided problem and the placeholder is on show.
var _no_problem: bool = false

## Advances the drifting clouds behind the board. The world stops itself when
## ambient motion is off, so this is a no-op on a still screen.
func _process(delta: float) -> void:
	if _world != null and is_instance_valid(_world):
		_world.advance_time(delta)

# ------------------------------------------------------------------ layout

func _build() -> void:
	var k: float = _k_scale

	# ---- the world --------------------------------------------------------
	# The lecture is a chapter of the same illustrated world as Vocabulary: teal
	# sky, hills and clouds behind a cream board with gold rims. The flat pale
	# field it used before belonged to no other screen in the app.
	_world = LearningHubWorld.new()
	_world.k = k
	_world.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)

	# The presentation field sits between the illustrated world and the reader,
	# and only shows while the lecture page owns the screen.
	_present_bg = ColorRect.new()
	_present_bg.name = "PresentationField"
	_present_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_present_bg.color = Color("0C1622")
	_present_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_present_bg.visible = false
	add_child(_present_bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var m: int = int(maxf(8.0, 12.0 * k))
	margin.add_theme_constant_override("margin_left", m)
	margin.add_theme_constant_override("margin_right", m)
	margin.add_theme_constant_override("margin_top", int(maxf(6.0, 9.0 * k)))
	margin.add_theme_constant_override("margin_bottom", int(maxf(6.0, 9.0 * k)))
	_margin = margin
	_base_margins = {
		"left": m, "right": m,
		"top": int(maxf(6.0, 9.0 * k)), "bottom": int(maxf(6.0, 9.0 * k)),
	}
	add_child(margin)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", int(maxf(4.0, 7.0 * k)))
	margin.add_child(root)

	# ---- header: BACK / LECTURE banner / XP / settings --------------------
	# The HEADER back arrow leaves the reader. It is the screen's exit, not its
	# pager: the footer's BACK is the page control. Keeping them separate means
	# the arrow always performs the navigation a learner expects from a header,
	# on every page, and can never be mistaken for a decorative control.
	_header = _header_row(k)
	root.add_child(_header)

	# ---- the cream lesson board -------------------------------------------
	# The page body SCROLLS inside this board, and that is the whole fix for the
	# clipped Lecture screen: a VBox cannot shrink below its children's combined
	# minimum height, so on any viewport shorter than that sum the whole screen
	# used to overflow and the footer was pushed off the bottom edge entirely.
	# Pinning the header and the footer and letting only the middle scroll means
	# no content is ever cropped and both controls are always reachable, at any
	# size, without shrinking the type.
	_content = PanelContainer.new()
	_content.name = "LessonBoard"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var board := _board_style(k)
	board.content_margin_left = int(maxf(3.0, 4.0 * k))
	board.content_margin_right = int(maxf(3.0, 4.0 * k))
	board.content_margin_top = int(maxf(3.0, 4.0 * k))
	board.content_margin_bottom = int(maxf(3.0, 4.0 * k))
	_content_style = board
	_content.add_theme_stylebox_override("panel", board)
	root.add_child(_content)

	# The fine inset rule just inside the gold border, the second edge the
	# Vocabulary boards carry. A container with no fill, so only the rule paints.
	var inset := PanelContainer.new()
	inset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inset.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var isb := StyleBoxFlat.new()
	isb.bg_color = Color(0, 0, 0, 0)
	isb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	isb.border_width_left = 1
	isb.border_width_right = 1
	isb.border_width_top = 1
	isb.border_width_bottom = 1
	isb.border_color = Color(AdventureHud.GOLD_LIGHT, 0.85)
	isb.content_margin_left = int(maxf(8.0, 13.0 * k))
	isb.content_margin_right = int(maxf(8.0, 13.0 * k))
	isb.content_margin_top = int(maxf(7.0, 11.0 * k))
	isb.content_margin_bottom = int(maxf(7.0, 11.0 * k))
	inset.add_theme_stylebox_override("panel", isb)
	_inset = inset
	_inset_style = isb
	_content.add_child(inset)

	_page_host = ScrollContainer.new()
	_page_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Horizontal scrolling is off so a long equation wraps in width rather than
	# disappearing off the right edge; only the page's height is scrollable.
	_page_host.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_page_host.follow_focus = true
	inset.add_child(_page_host)

	# ---- footer: progress + SPEAKER / BACK / SIMULATION / NEXT ------------
	# One navigation row: the simulation shortcut sits beside the page controls,
	# not inside the scrollable lesson, so it is always visible and never adds
	# an empty block at the bottom of the content.
	_footer = _footer_bar(k)
	root.add_child(_footer)

## The cream-and-gold board material shared by the lesson board, the banner and
## the footer, so the three cannot drift apart.
func _board_style(k: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = CREAM
	sb.set_corner_radius_all(int(maxf(12.0, 16.0 * k)))
	var w: int = maxi(2, int(round(3.0 * k)))
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = GOLD
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	return sb

## BACK, the LECTURE banner, the XP pill and the one settings gear - the
## Vocabulary header's arrangement, on this screen's own route.
func _header_row(k: float) -> Control:
	var row := HBoxContainer.new()
	row.name = "Header"
	row.custom_minimum_size = Vector2(0, maxf(50.0, 74.0 * k))
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))

	var back: Button = AdventureHud.back_plate(k)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(func() -> void: _on_header_back())
	row.add_child(back)

	var banner := _title_banner(k)
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_child(banner)

	var xp: Control = AdventureHud.xp_pill(k)
	xp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(xp)

	var gear: Button = AdventureHud.icon_plate(
		"res://assets/icons/lucide/settings.svg", Localization.t("settings"), k)
	gear.set_meta("goto", "settings")
	gear.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide"))
	row.add_child(gear)
	return row

## The cream banner with the navy app-name ribbon overlapping its top edge.
##
## The title is a real Label, not painted type: the language check reads the
## Label and the text-size setting has to reach it.
func _title_banner(k: float) -> Control:
	var host := Control.new()
	host.name = "TitleBanner"
	host.custom_minimum_size = Vector2(0, maxf(52.0, 76.0 * k))
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var ribbon_h: float = maxf(14.0, 19.0 * k)

	var ribbon := PanelContainer.new()
	ribbon.anchor_left = 0.31
	ribbon.anchor_right = 0.69
	ribbon.anchor_top = 0.0
	ribbon.anchor_bottom = 0.0
	ribbon.offset_bottom = ribbon_h
	ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rsb := StyleBoxFlat.new()
	rsb.bg_color = AdventureHud.NAVY_TAB
	rsb.set_corner_radius_all(int(maxf(5.0, 7.0 * k)))
	rsb.border_width_left = 2
	rsb.border_width_right = 2
	rsb.border_width_top = 2
	rsb.border_width_bottom = 2
	rsb.border_color = AdventureHud.GOLD
	rsb.content_margin_left = int(8.0 * k)
	rsb.content_margin_right = int(8.0 * k)
	ribbon.add_theme_stylebox_override("panel", rsb)
	var rlabel := UIKit.label(Localization.t("app_name").to_upper(),
		maxi(8, int(round(10.0 * k))), AdventureHud.PARCHMENT, &"black")
	rlabel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rlabel.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	rlabel.clip_text = true
	rlabel.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	ribbon.add_child(rlabel)

	var board := PanelContainer.new()
	board.anchor_left = 0.0
	board.anchor_right = 1.0
	board.anchor_top = 0.0
	board.anchor_bottom = 1.0
	board.offset_top = ribbon_h * 0.62
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bsb := _board_style(k)
	bsb.content_margin_left = int(maxf(10.0, 20.0 * k))
	bsb.content_margin_right = int(maxf(10.0, 20.0 * k))
	bsb.content_margin_top = int(ribbon_h * 0.62) + int(2.0 * k)
	bsb.content_margin_bottom = int(2.0 * k)
	board.add_theme_stylebox_override("panel", bsb)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(maxf(5.0, 9.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.add_child(row)

	var book := _Glyph.new()
	book.kind = "book"
	var bd: float = maxf(20.0, 29.0 * k)
	book.custom_minimum_size = Vector2(bd, bd)
	book.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	book.tint = AdventureHud.NAVY
	book.stroke = maxf(1.6, 2.4 * k)
	row.add_child(book)

	var title := UIKit.label(Localization.t("act_discuss_title"),
		ThemeFactory.fs("screen_title", k), AdventureHud.NAVY, &"black")
	title.name = "ScreenTitle"
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# NOT `clip_text`: a clipped Label reports a zero minimum width, and this one
	# is a shrink-to-fit child of a centred row, so it would collapse entirely.
	title.clip_text = false
	row.add_child(title)

	# Board first, ribbon second: the sign sits ON the banner's top edge, the way
	# the Vocabulary header draws it, instead of disappearing behind the fill.
	host.add_child(board)
	host.add_child(ribbon)
	return host

## The speaker and the three page controls pushed to the right, exactly
## as the reference footer arranges them. (The old five-dot row duplicated
## the heading counter and the deck counter, so it was removed.)
func _footer_bar(k: float) -> Control:
	var bar := PanelContainer.new()
	bar.name = "Footer"
	var sb := _board_style(k)
	sb.content_margin_left = int(maxf(8.0, 12.0 * k))
	sb.content_margin_right = int(maxf(8.0, 12.0 * k))
	sb.content_margin_top = int(maxf(4.0, 6.0 * k))
	sb.content_margin_bottom = int(maxf(4.0, 6.0 * k))
	bar.add_theme_stylebox_override("panel", sb)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# The speaker sits with the page controls, so it is reachable on every
	# page without scrolling.
	_say_control = RefKit.say_control("", "", k)
	_say_control.tooltip_text = Localization.t("read_aloud")

	var nav_h: float = maxf(48.0, 52.0 * k)

	# The three page controls are one group, so they stay together whichever
	# footer arrangement is used. The group is also the parent the automation
	# checks for the SIMULATION shortcut.
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", int(maxf(5.0, 9.0 * k)))

	_back_btn = _cream_action(Localization.t("back"), k,
		"res://assets/icons/lucide/back.svg")
	_back_btn.custom_minimum_size = Vector2(maxf(92.0, 132.0 * k), nav_h)
	_back_btn.pressed.connect(_on_back)
	actions.add_child(_back_btn)

	_sim_btn = GameButtons.primary("SIMULATION", k,
		ThemeFactory.COLORS["blue_600"], ThemeFactory.COLORS["blue_700"])
	_sim_btn.custom_minimum_size = Vector2(maxf(120.0, 170.0 * k), nav_h)
	var play_tex: Texture2D = load("res://assets/icons/lucide/play.svg")
	if play_tex != null:
		_sim_btn.icon = play_tex
		# The play mark follows the label, matching "SIMULATION >".
		_sim_btn.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_sim_btn.add_theme_constant_override("icon_max_width",
			int(maxf(14.0, 17.0 * k)))
	_sim_btn.set_meta("goto", "sim")
	_sim_btn.set_meta("try_simulation", true)
	_sim_btn.tooltip_text = "Open this lesson's simulation"
	_sim_btn.pressed.connect(_on_try_simulation)
	_add_inner_rim(_sim_btn, k)
	actions.add_child(_sim_btn)

	_next_btn = GameButtons.reward(Localization.t("next_step") + " >", k)
	_next_btn.custom_minimum_size = Vector2(maxf(112.0, 152.0 * k), nav_h)
	_next_btn.pressed.connect(_on_next)
	_add_inner_rim(_next_btn, k)
	actions.add_child(_next_btn)

	# At extra-large type on the smallest landscape the three plates no longer
	# fit beside the dots and the speaker. The footer then reflows to two rows -
	# progress and speaker above, the actions below - so every control stays on
	# screen and tappable instead of bleeding off the right edge.
	var vw: float = get_viewport_rect().size.x
	if vw < 900.0 * maxf(k, 0.62) * TextScale.factor():
		var rows := VBoxContainer.new()
		rows.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))
		bar.add_child(rows)
		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", int(maxf(5.0, 9.0 * k)))
		top.add_child(spacer)
		top.add_child(_say_control)
		rows.add_child(top)
		rows.add_child(actions)
		return bar

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", int(maxf(5.0, 9.0 * k)))
	foot.add_child(spacer)
	foot.add_child(_say_control)
	foot.add_child(actions)
	bar.add_child(foot)
	return bar

## The cream/gold action plate. It reuses `AdventureHud.plate_style` so its rim,
## radius and cast are the same material as the Vocabulary plates.
func _cream_action(text: String, k: float, icon_path: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.clip_text = false
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "button", maxi(11, int(round(15.0 * k))))
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, AdventureHud.NAVY)
	b.add_theme_color_override("font_disabled_color", Color("8A7A5C"))
	b.add_theme_stylebox_override("normal",
		AdventureHud.plate_style(AdventureHud.PARCHMENT,
			AdventureHud.GOLD_DEEP, k))
	b.add_theme_stylebox_override("hover",
		AdventureHud.plate_style(Color("FFF8E6"), AdventureHud.GOLD_DEEP, k))
	b.add_theme_stylebox_override("pressed",
		AdventureHud.plate_style(AdventureHud.PARCHMENT_DEEP,
			AdventureHud.GOLD_DEEP, k, true))
	b.add_theme_stylebox_override("focus",
		AdventureHud.plate_style(Color("FFF8E6"), AdventureHud.BLUE, k))
	# Page 1 has nowhere earlier to go, so BACK is disabled there. It keeps a
	# readable parchment plate rather than vanishing into the cream footer.
	b.add_theme_stylebox_override("disabled",
		AdventureHud.plate_style(Color("FFF6E2"), Color("D9BE7E"), k))
	if not icon_path.is_empty():
		b.icon = load(icon_path)
		b.expand_icon = true
		b.add_theme_constant_override("icon_max_width",
			int(maxf(14.0, 18.0 * k)))
		b.add_theme_constant_override("h_separation", int(maxf(5.0, 8.0 * k)))
		for st in ["icon_normal_color", "icon_hover_color", "icon_pressed_color",
				"icon_focus_color"]:
			b.add_theme_color_override(st, AdventureHud.NAVY)
	Motion.make_interactive(b, ThemeFactory.PRESS_SCALE, 1.02)
	return b

## The light inner rule the reference's blue plates carry. Border-only, because
## the button's fill still has to change with its state and palette.
func _add_inner_rim(b: Button, k: float) -> void:
	var rim := InnerRim.new()
	rim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rim.inset = maxf(2.0, 2.5 * k)
	rim.radius = maxi(3, int(maxf(4.0, 10.0 * k)) - int(rim.inset))
	rim.tint = Color(1, 1, 1, 0.42)
	b.add_child(rim)

func _k() -> float:
	return _k_scale

# ------------------------------------------------------------------ pages

## The problem for the law the learner is inside.
##
## This used to be `DISCUSSION[0]` unconditionally, so all three laws walked
## through the same skateboard problem. It now resolves through
## `ContentDB.DISCUSSION_BY_LAW`, which is what puts the bus-and-road scenario on
## the Third Law.
func _item() -> Dictionary:
	return ContentDB.discussion_for_session(session_no)

## Index of the resolved problem in `ContentDB.DISCUSSION`, so the completion
## marker records which problem was actually solved rather than always slot 0.
func _item_index() -> int:
	var id: String = str(_item().get("id", ""))
	for i in ContentDB.DISCUSSION.size():
		if str(ContentDB.DISCUSSION[i].get("id", "")) == id:
			return i
	return 0

## Rebuilds and animates the current page.
func _show_page(page: int, delay: float = 0.0) -> void:
	_page = clampi(page, 0, PAGE_COUNT - 1)
	# The lecture page is not a page OF the reader: it is a presentation. The
	# reader's board, margins and chrome are put away BEFORE the page is built,
	# so the original slide is laid out against the whole screen from its first
	# frame instead of growing into it.
	_set_presentation(_page == PAGE_CALCULATION)
	# Reading a page IS completing it; opening the reader is not. Completion is
	# recorded as soon as the fifth required page has been seen, so the
	# assessment unlocks from the same persistent record the rest of the game
	# reads - not from a scene variable that a restart would lose.
	GameState.mark_discussion_page(session_no, _page)
	_scroll_to_top()
	_lecture_deck = null
	for c in _page_host.get_children():
		c.queue_free()
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 0 if _page == PAGE_CALCULATION else ThemeFactory.sp("sm", _k_scale))
	_page_host.add_child(vb)
	# Lecture is a fixed full-view image viewer; no page scroll.
	var lecture_page: bool = _page == PAGE_CALCULATION
	_page_host.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_page_host.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED if lecture_page else ScrollContainer.SCROLL_MODE_AUTO

	match _page:
		PAGE_ILLUSTRATION:
			_build_illustration(vb)
		PAGE_GIVEN:
			_build_given(vb)
		PAGE_FORMULA:
			_build_formula(vb)
		PAGE_CALCULATION:
			_build_calculation(vb)
		PAGE_EVALUATION:
			_build_evaluation(vb)

	var spoken: Variant = [] if lecture_page else _spoken_text(vb)
	if is_instance_valid(_say_control):
		_say_control.visible = not lecture_page
	RefKit.set_say_text(_say_control, spoken)
	_update_footer()
	_animate_page(vb, delay)

## The LINES of a page, in reading order, for the speaker.
##
## A page is built from many small labels, so the only way to read it as
## prose rather than as a list of fragments is to gather them in order.
##
## They are spoken LINE BY LINE rather than as one joined sentence, because
## each line is a thing the app can ask for on its own - a lesson heading, an
## objective, a formula - and the bundled voice holds a clip for each of
## them. A joined page is a sentence the app never asked for, so it has no
## clip, and the page would fall back to the device's own voice while the
## rest of the app used the teacher's.
##
## The reading is capped, because a platform's speech engine has a practical
## limit and a truncated page that stops mid-sentence is worse than a page
## that reads its first part.
func _spoken_text(node: Node) -> Array[String]:
	var parts: Array[String] = []
	_collect_spoken(node, parts)
	var kept: Array[String] = []
	var length: int = 0
	for part in parts:
		if length >= 1500:
			break
		kept.append(part)
		length += part.length() + 1
	return kept

func _collect_spoken(node: Node, parts: Array[String]) -> void:
	if node is Label:
		var t: String = str((node as Label).text).strip_edges()
		if not t.is_empty():
			parts.append(t)
	for c in node.get_children():
		_collect_spoken(c, parts)

## Returns the page to its top.
##
## Called on every page change: without it, moving from a tall page to a short
## one leaves the viewport parked halfway down, so the learner lands on a page
## with its heading already scrolled out of sight.
func _scroll_to_top() -> void:
	if is_instance_valid(_page_host):
		_page_host.scroll_vertical = 0

## Page 1: the reference composition. The stage chip, title plate and counter
## sit on one line, the existing animated scene fills the blue-framed window,
## and its official competency is the one explanation panel below.
func _build_illustration(vb: VBoxContainer) -> void:
	var k: float = _k_scale
	var it := _item()
	var qid := str(it.id)
	var diagram := str(it.get("diagram", qid))

	# The stage letter comes first, as the reference board screen 8 columns it;
	# the lesson's own title is the plate in the centre of the same row.
	vb.add_child(_page_heading("I - %s" % Localization.t("lesson_overview"),
		ThemeFactory.COLORS["navy_800"], ContentDB.discussion_text(it, "title")))

	# ---- the illustration, in its blue-bordered window -------------------
	var frame := PanelContainer.new()
	frame.name = "IllustrationFrame"
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var fsb := StyleBoxFlat.new()
	fsb.bg_color = PAPER
	fsb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
	var fw: int = maxi(2, int(round(2.0 * k)))
	fsb.border_width_left = fw
	fsb.border_width_right = fw
	fsb.border_width_top = fw
	fsb.border_width_bottom = fw
	fsb.border_color = GOLD
	fsb.content_margin_left = int(maxf(3.0, 5.0 * k))
	fsb.content_margin_right = int(maxf(3.0, 5.0 * k))
	fsb.content_margin_top = int(maxf(3.0, 5.0 * k))
	fsb.content_margin_bottom = int(maxf(3.0, 5.0 * k))
	ThemeFactory.apply_shadow(fsb, "raised", 0.14)
	frame.add_theme_stylebox_override("panel", fsb)
	vb.add_child(frame)

	var window := PanelContainer.new()
	window.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	window.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var wsb := StyleBoxFlat.new()
	wsb.bg_color = Color("DCEEFB")
	wsb.set_corner_radius_all(int(maxf(7.0, 10.0 * k)))
	var ww: int = maxi(2, int(round(3.0 * k)))
	wsb.border_width_left = ww
	wsb.border_width_right = ww
	wsb.border_width_top = ww
	wsb.border_width_bottom = ww
	wsb.border_color = ThemeFactory.COLORS["blue_600"]
	var wp: int = int(maxf(3.0, 5.0 * k))
	wsb.content_margin_left = wp
	wsb.content_margin_right = wp
	wsb.content_margin_top = wp
	wsb.content_margin_bottom = wp
	window.add_theme_stylebox_override("panel", wsb)
	frame.add_child(window)

	# The SAME diagram node, still animating: the scene is drawn from its own
	# node and simply fills a wider, shorter window than before, so the bus, the
	# labels and the passenger slide are untouched.
	var art := Control.new()
	art.name = "Illustration"
	art.custom_minimum_size = Vector2(0, maxf(150.0, 300.0 * k))
	art.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	art.size_flags_vertical = Control.SIZE_EXPAND_FILL
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var d: Control = preload("res://scripts/ui/discussion_diagram.gd").new()
	d.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	d.set("kind", "disc_" + diagram)
	art.add_child(d)
	window.add_child(art)

	vb.add_child(_explanation_panel(it, k))

## Page 2: the given values in one clean coloured panel.
func _build_given(vb: VBoxContainer) -> void:
	var k: float = _k_scale
	var it := _item()
	# The five lesson pages carry a single-letter index: I - OVERVIEW,
	# O - OBJECTIVES, K - KEY CONCEPTS, D - DISCUSSION, S - SUMMARY. The letters
	# are a reading scaffold, so they are part of the heading rather than
	# decoration.
	vb.add_child(_page_heading("O - %s" % Localization.t("lesson_objectives"),
		ThemeFactory.COLORS["teal_600"]))

	var panel := PanelContainer.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(1, 1, 1, 0.86)
	psb.set_corner_radius_all(10)
	psb.content_margin_left = ThemeFactory.sp("lg", k)
	psb.content_margin_right = ThemeFactory.sp("lg", k)
	psb.content_margin_top = ThemeFactory.sp("lg", k)
	psb.content_margin_bottom = ThemeFactory.sp("lg", k)
	psb.border_width_left = 5
	psb.border_color = ThemeFactory.COLORS["teal_600"]
	panel.add_theme_stylebox_override("panel", psb)
	vb.add_child(panel)

	# One row per value, revealed in sequence. The source's own key-term line is
	# removed here because the next block renders those terms WITH their
	# definitions; leaving both would print the names twice.
	var lines: Array = []
	for line in ContentDB.discussion_text(it, "given").split("\n", false):
		if not str(line).begins_with("Key terms: "):
			lines.append(line)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", ThemeFactory.sp("md", k))
	panel.add_child(list)
	for li in lines.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", ThemeFactory.sp("sm", k))
		var bullet := PanelContainer.new()
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = ThemeFactory.COLORS["teal_600"]
		bsb.set_corner_radius_all(4)
		bullet.add_theme_stylebox_override("panel", bsb)
		bullet.custom_minimum_size = Vector2(10.0, 10.0)
		bullet.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(bullet)
		var l := UIKit.label(str(lines[li]), ThemeFactory.fs("body", k),
			ThemeFactory.COLORS["text_dark"], ThemeFactory.fw("section"))
		l.autowrap_mode = TextServer.AUTOWRAP_WORD
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		list.add_child(row)
		# Values appear one by one, as they would be read aloud.
		Motion.reveal_in(row, 0.08 * float(li), 0.94)
	vb.add_child(_key_terms_block(k))
	vb.add_child(_scene_strip("roll", k))

## The source's key-term block: every term the session teaches, with the
## definition the approved glossary gives it. The old page printed the names in
## one comma-separated line and left the definitions in a separate screen.
##
## This is presentation, not new content. The terms and definitions come from
## the same bundled official vocabulary the glossary uses; no example, category
## or "related" text is invented here.
func _key_terms_block(k: float) -> Control:
	# The session's key terms live in the official vocabulary map, not in the
	# worked problem dictionary. `terms_for_session` keeps the source's order and
	# resolves every extra official meaning of a repeated word.
	var terms: Array = ContentDB.terms_for_session(session_no)
	if terms.is_empty():
		return Control.new()
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.72)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = ThemeFactory.sp("lg", k)
	sb.content_margin_right = ThemeFactory.sp("lg", k)
	sb.content_margin_top = ThemeFactory.sp("md", k)
	sb.content_margin_bottom = ThemeFactory.sp("md", k)
	sb.border_width_left = 4
	sb.border_color = ThemeFactory.COLORS["teal_600"]
	panel.add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", ThemeFactory.sp("sm", k))
	panel.add_child(vb)
	var head := UIKit.label(Localization.t("act_terms_title"), ThemeFactory.fs("label", k),
		ThemeFactory.COLORS["teal_600"], &"bold")
	head.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(head)
	for t in terms:
		var fields: Dictionary = ContentDB.term_fields(t)
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", int(2 * k))
		var name := UIKit.label(str(fields.get("term", "")),
			ThemeFactory.fs("body", k), ThemeFactory.COLORS["text_dark"], &"bold")
		name.autowrap_mode = TextServer.AUTOWRAP_WORD
		row.add_child(name)
		var definition := UIKit.label(str(fields.get("definition", "")),
			ThemeFactory.fs("body", k), ThemeFactory.COLORS["text_body"], &"regular")
		definition.autowrap_mode = TextServer.AUTOWRAP_WORD
		row.add_child(definition)
		var unit := str(fields.get("unit", ""))
		if not unit.is_empty():
			var unit_label := UIKit.label(unit, ThemeFactory.fs("label", k),
				ThemeFactory.COLORS["text_muted"], &"regular")
			unit_label.autowrap_mode = TextServer.AUTOWRAP_WORD
			row.add_child(unit_label)
		vb.add_child(row)
	return panel

## A small, FROZEN frame of page 1's bus scene, so the five pages read as one
## story instead of an illustration followed by four text screens.
##
## `still_phase` parks the scene's clock on the moment the page is about - roll,
## brake, stop - so the strip never animates behind the reading, and it is a
## still rather than a loop precisely so it cannot distract. The pages are laid
## out unchanged: the strip is appended, and the panels above it are the ones
## that give up the space.
func _scene_strip(phase: String, k: float) -> Control:
	# Only the First Law has this scene. The cart and tire pages keep their own
	# single illustration and do not gain a second one.
	if str(_item().get("diagram", "")) != "bus":
		return Control.new()
	var frame := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.72)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = int(6 * k)
	sb.content_margin_right = int(6 * k)
	sb.content_margin_top = int(6 * k)
	sb.content_margin_bottom = int(6 * k)
	sb.border_width_bottom = 3
	sb.border_color = ThemeFactory.COLORS["orange_400"]
	frame.add_theme_stylebox_override("panel", sb)
	frame.size_flags_vertical = Control.SIZE_SHRINK_END
	var d: Control = preload("res://scripts/ui/discussion_diagram.gd").new()
	d.set("kind", "disc_bus")
	d.set("still_phase", phase)
	d.set("compact", true)
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	d.custom_minimum_size = Vector2(0, maxf(104.0, 132.0 * k))
	frame.add_child(d)
	return frame

## Page 3: the formula, visually dominant and animated.
func _build_formula(vb: VBoxContainer) -> void:
	var k: float = _k_scale
	var it := _item()
	vb.add_child(_page_heading("K - %s" % Localization.t("lesson_key_concepts"),
		ThemeFactory.COLORS["blue_600"]))

	var panel := PanelContainer.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(1, 1, 1, 0.9)
	psb.set_corner_radius_all(12)
	psb.content_margin_left = ThemeFactory.sp("lg", k)
	psb.content_margin_right = ThemeFactory.sp("lg", k)
	psb.content_margin_top = ThemeFactory.sp("lg", k)
	psb.content_margin_bottom = ThemeFactory.sp("lg", k)
	psb.border_width_left = 5
	psb.border_color = ThemeFactory.COLORS["blue_600"]
	panel.add_theme_stylebox_override("panel", psb)
	vb.add_child(panel)

	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", ThemeFactory.sp("md", k))
	panel.add_child(box)

	# The relationship itself, large; the law name above it as a caption.
	var lines := ContentDB.discussion_text(it, "formula").split("\n", false)
	for i in lines.size():
		var txt := str(lines[i])
		var big := i > 0
		var l := _equation_label(txt, big, k)
		box.add_child(l)
		Motion.reveal_in(l, float(i) * 0.10, 0.80)

	# Optional extra teaching, present only on the items that define it. On the
	# Third Law this is the part that matters most: the equation alone lets a
	# learner read `F_action = -F_reaction` as two forces cancelling on one
	# object, which is the standard misconception.
	if ContentDB.discussion_has(it, "pair"):
		box.add_child(_pair_panel(it, k))
	if ContentDB.discussion_has(it, "principle"):
		box.add_child(_principle_chips(it, k))
	vb.add_child(_scene_strip("brake", k))

## The pair written out as two rows, one per body.
##
## This exists to make "they act on DIFFERENT objects" impossible to miss: the
## two lines name a different subject on each, and the arrows point opposite
## ways. A learner who reads only this panel still cannot come away thinking the
## forces cancel.
func _pair_panel(item: Dictionary, k: float) -> Control:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["cream"]
	sb.set_corner_radius_all(8)
	sb.content_margin_left = ThemeFactory.sp("md", k)
	sb.content_margin_right = ThemeFactory.sp("md", k)
	sb.content_margin_top = int(7 * k)
	sb.content_margin_bottom = int(7 * k)
	sb.border_width_left = 4
	sb.border_color = ThemeFactory.COLORS["coral_500"]
	panel.add_theme_stylebox_override("panel", sb)

	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", int(5 * k))
	panel.add_child(list)
	var lines := ContentDB.discussion_text(item, "pair").split("\n", false)
	for i in lines.size():
		var l := UIKit.label(str(lines[i]), ThemeFactory.fs("section", k),
			ThemeFactory.COLORS["navy_800"], ThemeFactory.fw("section"))
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.add_child(l)
		Motion.reveal_in(l, 0.20 + float(i) * 0.09, 0.92)
	return panel

## The three consequences of the law, as a row of chips: equal magnitude,
## opposite direction, different objects.
func _principle_chips(item: Dictionary, k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(6 * k))
	# "Different objects" is the one that carries the misconception, so it is
	# given the accent colour and the others stay neutral.
	var accents := [ThemeFactory.COLORS["blue_600"],
		ThemeFactory.COLORS["teal_600"], ThemeFactory.COLORS["coral_600"]]
	var lines := ContentDB.discussion_text(item, "principle").split("\n", false)
	for i in lines.size():
		var chip := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1, 1, 1, 0.92)
		sb.set_corner_radius_all(8)
		sb.content_margin_left = int(7 * k)
		sb.content_margin_right = int(7 * k)
		sb.content_margin_top = int(5 * k)
		sb.content_margin_bottom = int(5 * k)
		sb.border_width_left = 3
		sb.border_color = accents[i] if i < accents.size() else accents[0]
		chip.add_theme_stylebox_override("panel", sb)
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# A floor of 10 px: at 480p the plain `11 * k` scaling lands on 7 px, which
		# is below readable for the one line that carries the misconception.
		var l := UIKit.label(str(lines[i]), maxf(10.0, 12.0 * k),
			ThemeFactory.COLORS["text_dark"], ThemeFactory.fw("section"))
		l.autowrap_mode = TextServer.AUTOWRAP_WORD
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chip.add_child(l)
		row.add_child(chip)
		Motion.reveal_in(chip, 0.40 + float(i) * 0.09, 0.90)
	return row

## One line of the equation, laid out from real Labels so the subscripts are
## ACTUAL subscripts.
##
## This used to be a single `RichTextLabel` fed `[sub]…[/sub]`. Godot 4 has no
## `[sub]` tag - its BBCode list has `[b]`, `[i]`, `[font_size=…]` and the rest,
## but not subscript - so the parser passed the tags straight through and the
## equation rendered as the literal string "F[sub]action[/sub] = -F[sub]".
##
## That was never seen, because the same label also had `fit_content` off, which
## gave it a minimum height of ZERO in the centred VBox. It drew nothing at all.
## The shipped QA capture of page 3 is a blank white panel, which is the two
## bugs stacked.
func _equation_label(text: String, big: bool, k: float,
		centered: bool = true) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER if centered \
		else BoxContainer.ALIGNMENT_BEGIN
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 0)

	var role: String = "game_title" if big else "section"
	var base_size: int = int(ThemeFactory.fs(role, k * (1.0 if big else 0.9)))
	var weight: String = ThemeFactory.fw(role)
	var sub_size: int = int(float(base_size) * 0.55)

	for seg in _split_subscripts(text):
		var word: String = str(seg[0])
		var is_sub: bool = bool(seg[1])
		var l := UIKit.label(word, sub_size if is_sub else base_size,
			ThemeFactory.COLORS["navy_800"],
			ThemeFactory.fw("section") if is_sub else weight)
		if is_sub:
			# Shrink the box and drop it to the baseline: the parent row is as tall
			# as the full-size text, so a bottom-aligned short label sits lower
			# than the surrounding glyphs, which is what a subscript is.
			l.size_flags_vertical = Control.SIZE_SHRINK_END
			var wrap := MarginContainer.new()
			wrap.size_flags_vertical = Control.SIZE_SHRINK_END
			wrap.add_theme_constant_override("margin_top", int(base_size * 0.16))
			wrap.add_child(l)
			row.add_child(wrap)
		else:
			row.add_child(l)
	return row

## True for characters allowed in a subscript word.
static func _is_word_char(ch: String) -> bool:
	return (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z")

## Splits `F_action = -F_reaction` into [text, is_subscript] segments.
##
## Returns real segments rather than BBCode, because Godot 4 has no `[sub]`
## tag to emit into.
func _split_subscripts(text: String) -> Array:
	var out: Array = []
	var i := 0
	var run: String = ""
	while i < text.length():
		var ch := text[i]
		if ch == "_" and i + 1 < text.length():
			var j := i + 1
			var word: String = ""
			while j < text.length() and _is_word_char(text[j]):
				word += text[j]
				j += 1
			if not word.is_empty():
				if not run.is_empty():
					out.append([run, false])
					run = ""
				out.append([word, true])
				i = j
				continue
		run += ch
		i += 1
	if not run.is_empty():
		out.append([run, false])
	return out

## Page 4: the guided lecture.
##
## The DISCUSSION page used to be a vertical gallery: the lecture text, every
## source illustration stacked in its own card, and a second scrolling PPT
## viewer at the bottom. On a phone that is a long page of pictures the learner
## has to scroll through, with the explanation for each one far from the image.
##
## It is now ONE fixed presentation viewport: a visual stage beside the current
## passage, and a single teaching-step control row that never scrolls away.
## Every original illustration is still here - one guided step each - and the
## stage can be zoomed without cropping the image's own frame.
## Page 4: the original lecture material, presented.
##
## Everything that used to surround it - the section chip, the page counter,
## the cream board, the reader's header and footer - is gone on this page. The
## one component below is the whole lecture experience for every session, and
## the only things it varies on are the source sequence and its length.
func _build_calculation(vb: VBoxContainer) -> void:
	var k: float = _k_scale

	# Source-only lecture viewer: original EDUC images/slides only.
	var deck_steps: Array = _lecture_steps()
	_lecture_deck = preload("res://scripts/ui/lecture_presentation.gd").new()
	_lecture_deck.name = "LecturePresentation"
	_lecture_deck.configure(k, deck_steps, 0)
	_lecture_deck.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lecture_deck.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_lecture_deck.step_changed.connect(_on_deck_step_changed)
	_lecture_deck.finished.connect(_on_deck_finished)
	_lecture_deck.exit_requested.connect(_on_deck_exit)
	vb.add_child(_lecture_deck)

## Authoritative lecture materials for this session.
## S1-5: original DOCX lecture images. S6-8: complete original PPT slides.
##
## Law 1 deck slide 1 is the truck/inertia illustration alone and is removed by
## content direction. The filter is exact - session 1, first step, that one
## file - so no other slide, law or reader page is affected. The reader's own
## page 1 illustration is a separate renderer and stays.
func _lecture_steps() -> Array:
	var steps: Array = ContentDB.lecture_materials_for_session(session_no)
	if session_no == 1 and not steps.is_empty():
		var first: Dictionary = steps[0] as Dictionary
		if str(first.get("file", "")).ends_with("s1_lec_01.jpeg"):
			steps.remove_at(0)
	return steps

## Re-points the screen speaker (lecture has no synthesized narration).
func _on_deck_step_changed(_index: int) -> void:
	if _say_control != null and is_instance_valid(_say_control):
		RefKit.set_say_text(_say_control, [])

## DONE on the last original slide: the presentation is over, so the reader
## moves on to the session's closing page. The deck owns no page navigation of
## its own - it only reports that it has finished.
func _on_deck_finished() -> void:
	if _page != PAGE_CALCULATION:
		return
	AudioManager.sfx("click")
	_show_page(PAGE_EVALUATION)

## The presentation's exit control is the screen's exit, exactly like the
## reader's header arrow: it leaves for the session's Choices screen.
func _on_deck_exit() -> void:
	_on_header_back()

## Shows or puts away the reader chrome. Called once per page change.
##
## In presentation mode the page has no margin, no board, no rim, no header and
## no footer: the lecture's image is laid out against the full screen and the
## presentation's own overlay is the only thing on top of it.
func _set_presentation(on: bool) -> void:
	if _presenting == on and _present_bg != null and _present_bg.visible == on:
		return
	_presenting = on
	if is_instance_valid(_present_bg):
		_present_bg.visible = on
	if is_instance_valid(_header):
		_header.visible = not on
	if is_instance_valid(_footer):
		_footer.visible = not on
	if is_instance_valid(_margin):
		for side in ["left", "right", "top", "bottom"]:
			_margin.add_theme_constant_override("margin_" + side,
				0 if on else int(_base_margins.get(side, 0)))
	if is_instance_valid(_content):
		_content.add_theme_stylebox_override("panel",
			StyleBoxEmpty.new() if on else _content_style)
	if is_instance_valid(_inset):
		_inset.add_theme_stylebox_override("panel",
			StyleBoxEmpty.new() if on else _inset_style)

## Page 5: the official simulation brief.
##
## The source has no summary for any session, so this page does not pretend to
## have one. It shows the session's official Simulation row - the instruction
## the curriculum gives for the simulation - under a heading that says exactly
## that. The competency is on page 1, and repeating it here under a "SUMMARY"
## heading dressed it up as something the source never wrote.
func _build_evaluation(vb: VBoxContainer) -> void:
	var k: float = _k_scale
	var it := _item()
	vb.add_child(_page_heading("S - %s" % Localization.t("lesson_simulation_brief"),
		ThemeFactory.COLORS["green_600"]))

	var panel := PanelContainer.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var psb := StyleBoxFlat.new()
	psb.bg_color = ThemeFactory.COLORS["green_100"]
	psb.set_corner_radius_all(12)
	psb.content_margin_left = ThemeFactory.sp("lg", k)
	psb.content_margin_right = ThemeFactory.sp("lg", k)
	psb.content_margin_top = ThemeFactory.sp("lg", k)
	psb.content_margin_bottom = ThemeFactory.sp("lg", k)
	psb.border_width_left = 5
	psb.border_color = ThemeFactory.COLORS["green_600"]
	panel.add_theme_stylebox_override("panel", psb)
	vb.add_child(panel)

	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", ThemeFactory.sp("md", k))
	panel.add_child(box)

	# The official simulation instruction, line by line, in source order.
	var brief := ContentDB.discussion_text(it, "solution")
	for line in brief.split("\n", false):
		var row := PanelContainer.new()
		var rsb := StyleBoxFlat.new()
		rsb.bg_color = Color(1, 1, 1, 0.75)
		rsb.set_corner_radius_all(6)
		rsb.content_margin_left = ThemeFactory.sp("md", k)
		rsb.content_margin_right = ThemeFactory.sp("md", k)
		rsb.content_margin_top = int(6 * k)
		rsb.content_margin_bottom = int(6 * k)
		row.add_theme_stylebox_override("panel", rsb)
		var body := UIKit.label(str(line), ThemeFactory.fs("body", k),
			ThemeFactory.COLORS["text_dark"], ThemeFactory.fw("body"))
		body.autowrap_mode = TextServer.AUTOWRAP_WORD
		body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(body)
		box.add_child(row)
	vb.add_child(_scene_strip("stop", k))

## The board's top row: the stage chip on the left, the lesson title plate in
## the centre (page 1 only) and the page counter on the right.
func _page_heading(text: String, accent: Color, title_text: String = "") -> Control:
	var k: float = _k_scale
	var counter := "%d / %d" % [_page + 1, PAGE_COUNT]

	# At extra-large type on the smallest landscape the chip, the title plate and
	# the counter cannot share one line, so the title drops onto its own centred
	# row. Nothing shrinks and nothing is clipped; the page simply gets taller.
	var vw: float = get_viewport_rect().size.x
	if not title_text.is_empty() \
			and vw < 760.0 * maxf(k, 0.62) * TextScale.factor():
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))
		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
		top.add_child(_section_chip(text, accent, k))
		var gap := Control.new()
		gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top.add_child(gap)
		top.add_child(_counter_pill(counter, k))
		col.add_child(top)
		var centre := CenterContainer.new()
		centre.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
		centre.add_child(_title_plate(title_text, k))
		col.add_child(centre)
		return col

	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0, maxf(42.0, 58.0 * k))
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))

	row.add_child(_section_chip(text, accent, k))

	var mid := CenterContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.size_flags_vertical = Control.SIZE_FILL
	mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not title_text.is_empty():
		mid.add_child(_title_plate(title_text, k))
	row.add_child(mid)

	row.add_child(_counter_pill(counter, k))
	return row

## Navy stage chip with the gold rim: "I - OVERVIEW", "O - OBJECTIVES".
func _section_chip(text: String, accent: Color, k: float) -> Control:
	var p := PanelContainer.new()
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = accent
	sb.set_corner_radius_all(int(maxf(8.0, 11.0 * k)))
	var w: int = maxi(2, int(round(2.0 * k)))
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(10.0, 16.0 * k))
	sb.content_margin_right = int(maxf(10.0, 16.0 * k))
	sb.content_margin_top = int(maxf(3.0, 5.0 * k))
	sb.content_margin_bottom = int(maxf(3.0, 5.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.14)
	p.add_theme_stylebox_override("panel", sb)
	var label := UIKit.label(text, ThemeFactory.fs("section", k),
		ThemeFactory.COLORS["white"], &"black")
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p.add_child(label)
	return p

## The "1 / 5" pill on the right edge of the heading row.
func _counter_pill(text: String, k: float) -> Control:
	var p := PanelContainer.new()
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = PAPER
	sb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	var w: int = maxi(2, int(round(2.0 * k)))
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(9.0, 14.0 * k))
	sb.content_margin_right = int(maxf(9.0, 14.0 * k))
	sb.content_margin_top = int(maxf(3.0, 5.0 * k))
	sb.content_margin_bottom = int(maxf(3.0, 5.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	p.add_theme_stylebox_override("panel", sb)
	var count := UIKit.label(text, ThemeFactory.fs("section", k),
		AdventureHud.NAVY, &"black")
	count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p.add_child(count)
	_counter_label = count
	return p

## The navy title plate with its atom mark and the two gold slash marks.
##
## The last word is set in gold italic serif and the head stays white sans, the
## way the reference splits "Concept of / Inertia": the subject word carries
## the accent while the rest of the title stays quiet.
func _title_plate(raw_title: String, k: float) -> Control:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(maxf(5.0, 8.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_slash_mark(k))

	var plate := PanelContainer.new()
	plate.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.NAVY
	sb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
	var w: int = maxi(2, int(round(3.0 * k)))
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = AdventureHud.GOLD
	sb.content_margin_left = int(maxf(11.0, 18.0 * k))
	sb.content_margin_right = int(maxf(11.0, 18.0 * k))
	sb.content_margin_top = int(maxf(4.0, 7.0 * k))
	sb.content_margin_bottom = int(maxf(4.0, 7.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.24)
	plate.add_theme_stylebox_override("panel", sb)
	row.add_child(plate)

	var content := HBoxContainer.new()
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(content)

	var atom := AtomGlyph.new()
	var d: float = maxf(22.0, 32.0 * k)
	atom.custom_minimum_size = Vector2(d, d)
	atom.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	content.add_child(atom)

	var cut := raw_title.rfind(" ")
	var head := ""
	var tail := raw_title
	if cut > 0:
		head = raw_title.substr(0, cut)
		tail = raw_title.substr(cut + 1)

	var vw: float = get_viewport_rect().size.x
	var room: float = maxf(120.0, minf(0.42 * vw, vw - 520.0 * k) - 100.0 * k)
	var base: int = maxi(14, int(round(40.0 * k)))
	var size: int = _fit_title_size(raw_title, base, room)

	if not head.is_empty():
		var l1 := UIKit.label(head, size, Color.WHITE, &"black")
		l1.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		content.add_child(l1)
	if not tail.is_empty():
		var l2 := UIKit.label(tail, size, AdventureHud.GOLD, &"black")
		l2.add_theme_font_override("font", RefKit.georgia(true))
		l2.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		content.add_child(l2)

	row.add_child(_slash_mark(k))
	return row

## Largest base size at which the title still fits its plate. The label kit
## applies the learner's text scale on top, so the measurement uses the SCALED
## pixel size rather than the base.
func _fit_title_size(text: String, base: int, room: float) -> int:
	var font := ThemeFactory.font(&"black")
	var scale: float = maxf(TextScale.factor(), 0.5)
	var size: int = base
	while size > 13:
		var px: int = int(round(float(size) * scale))
		if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= room:
			return size
		size -= 1
	return size

## Three slanted gold bars: the reference's energy mark beside the title plate.
func _slash_mark(k: float) -> Control:
	var s := SlashMark.new()
	s.custom_minimum_size = Vector2(maxf(24.0, 36.0 * k), maxf(30.0, 46.0 * k))
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.thickness = maxf(2.5, 4.0 * k)
	s.tint = AdventureHud.GOLD
	return s

## The single explanation panel under the illustration: a book mark, a rule, and
## the official competency with its own title picked out in gold.
##
## The sentence is the lesson's existing "problem" text, character for
## character. Only the title prefix is coloured, and nothing is added to it.
func _explanation_panel(it: Dictionary, k: float) -> Control:
	var panel := PanelContainer.new()
	panel.name = "Explanation"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(0, maxf(56.0, 78.0 * k))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FFFAEC")
	sb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	var w: int = maxi(2, int(round(2.0 * k)))
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(10.0, 16.0 * k))
	sb.content_margin_right = int(maxf(10.0, 16.0 * k))
	sb.content_margin_top = int(maxf(7.0, 11.0 * k))
	sb.content_margin_bottom = int(maxf(7.0, 11.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	panel.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(9.0, 14.0 * k)))
	panel.add_child(row)

	var book := _Glyph.new()
	book.kind = "book"
	var bd: float = maxf(44.0, 64.0 * k)
	book.custom_minimum_size = Vector2(bd, bd)
	book.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	book.tint = ThemeFactory.COLORS["blue_700"]
	book.stroke = maxf(2.0, 3.2 * k)
	row.add_child(book)

	var rule := ColorRect.new()
	rule.color = Color(AdventureHud.NAVY, 0.55)
	rule.custom_minimum_size = Vector2(maxf(2.0, 3.0 * k), 0)
	rule.size_flags_vertical = Control.SIZE_FILL
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(rule)

	var body := RichTextLabel.new()
	body.name = "ExplanationText"
	body.bbcode_enabled = true
	body.fit_content = true
	body.scroll_active = false
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_theme_font_override("normal_font", ThemeFactory.font(&"bold"))
	body.add_theme_font_override("bold_font", ThemeFactory.font(&"black"))
	body.add_theme_color_override("default_color", AdventureHud.NAVY)
	var base: int = maxi(13, int(round(23.0 * k)))
	body.add_theme_font_size_override("normal_font_size",
		TextScale.px("body", base))
	body.add_theme_font_size_override("bold_font_size",
		TextScale.px("body", base))
	# TextScale's tracker only writes "font_size", which a RichTextLabel
	# ignores, so its two sizes are re-applied when the preference changes.
	# Capture a WeakRef, not the node. TextScale keeps listeners for the life of
	# the process, so a lambda holding this RichTextLabel directly outlives the
	# screen and Godot reports "Lambda capture at index 0 was freed" on the next
	# text-size change (visible in --layout-check and --capture-qa runs).
	var body_ref: WeakRef = weakref(body)
	TextScale.on_change(func(f: float) -> void:
		var b: Variant = body_ref.get_ref()
		if b is RichTextLabel:
			var px: int = int(round(float(base) * f))
			(b as RichTextLabel).add_theme_font_size_override("normal_font_size", px)
			(b as RichTextLabel).add_theme_font_size_override("bold_font_size", px))
	body.text = _explanation_bbcode(it)
	row.add_child(body)
	return panel

## The competency with its title prefix marked in gold. The visible string is
## exactly `discussion_text(item, "problem")`; only colour and weight differ.
func _explanation_bbcode(it: Dictionary) -> String:
	var full := ContentDB.discussion_text(it, "problem").strip_edges()
	var title := ContentDB.discussion_text(it, "title").strip_edges()
	var prefix := title + ":"
	if not title.is_empty() and full.begins_with(prefix):
		var rest := full.substr(prefix.length()).strip_edges()
		return "[bgcolor=#F6C343][color=#12355B][b]%s[/b][/color][/bgcolor] [color=#12355B][b]%s[/b][/color]" % [
			_bb_escape(prefix), _bb_escape(rest)]
	return "[color=#12355B][b]%s[/b][/color]" % _bb_escape(full)

## Escapes literal square brackets so lesson copy can never be read as BBCode.
static func _bb_escape(text: String) -> String:
	return text.replace("[", "[lb]")

func _update_footer() -> void:
	# Lecture page: clean source-only viewer. Hide competing page-level
	# navigation; the lecture viewer has its own Prev/Next and position indicator.
	var lecture_page: bool = _page == PAGE_CALCULATION
	if _counter_label != null and is_instance_valid(_counter_label):
		_counter_label.visible = not lecture_page
	if _say_control != null and is_instance_valid(_say_control):
		_say_control.visible = not lecture_page
	_sim_btn.visible = not lecture_page
	_next_btn.visible = not lecture_page
	_back_btn.visible = true
	_back_btn.disabled = _page == PAGE_ILLUSTRATION
	_back_btn.modulate.a = 1.0
	if not lecture_page:
		if _page == PAGE_EVALUATION:
			_next_btn.text = Localization.t("done")
			_set_button_palette(_next_btn, ThemeFactory.COLORS["green_600"],
				ThemeFactory.COLORS["green_700"])
			var ready := GameState.is_discussion_complete(session_no)
			_next_btn.disabled = not ready
			_next_btn.modulate.a = 1.0
			_next_btn.tooltip_text = "" if ready \
				else Localization.t("discussion_incomplete")
		else:
			_next_btn.text = Localization.t("next_step") + " >"
			_next_btn.disabled = false
			_next_btn.modulate.a = 1.0
			_next_btn.tooltip_text = ""
			_set_button_palette(_next_btn, ThemeFactory.COLORS["blue_600"],
				ThemeFactory.COLORS["blue_700"])

func _set_button_palette(b: Button, base: Color, edge: Color) -> void:
	# The label has to follow the fill. This plate starts life as the gold reward
	# button, whose text is dark for a light fill; recolouring only the fill left
	# navy type on the blue STEP and on the green DONE plate.
	var fg: Color = ThemeFactory.COLORS["white"] if base.get_luminance() < 0.6 \
		else ThemeFactory.COLORS["navy_900"]
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color"]:
		b.add_theme_color_override(st, fg)
	for st in ["normal", "hover", "pressed", "disabled"]:
		var sb := b.get_theme_stylebox(st) as StyleBoxFlat
		if sb == null:
			continue
		if st == "normal":
			sb.bg_color = base
		elif st == "hover":
			sb.bg_color = base.lightened(0.10)
		elif st == "pressed":
			sb.bg_color = base.darkened(0.12)
		else:
			sb.bg_color = ThemeFactory.COLORS["peach_300"]
			sb.border_color = ThemeFactory.COLORS["peach_600"]
			continue
		sb.border_color = edge

# ------------------------------------------------------------------ motion

## Entrance animation for the page body.
##
## Alpha only. This used to tween `position:x` as well, but the page body now
## lives inside a ScrollContainer, which owns its child's position every frame -
## a position tween there fights the layout and leaves the page nudged sideways
## when it settles.
func _animate_page(vb: VBoxContainer, delay: float) -> void:
	_anim_token += 1
	vb.modulate.a = 0.0
	var tw := vb.create_tween()
	tw.tween_property(vb, "modulate:a", 1.0, 0.22).set_delay(delay)

## Fades a row in with a small rise, used for sequential reveals.
func _motion_reveal(node: Control, delay: float) -> void:
	Motion.reveal_in(node, delay, 0.94)

# ------------------------------------------------------------------ sim shortcut

## Saves the exact lesson context before opening the matching simulation. The
## control itself is built once in the footer, so no duplicate shortcut can
## exist inside the lesson body.
func _on_try_simulation() -> void:
	if is_instance_valid(_page_host):
		GameState.discussion_return_page = _page
		GameState.discussion_return_scroll = _page_host.scroll_vertical
		GameState.discussion_return_pending = true
	var sim_path: String = ContentDB.activity_scene(law_id, ContentDB.ACTIVITY_SIM,
		session_no)
	if sim_path.is_empty():
		sim_path = Router.law_lab_path(law_id)
	if sim_path.is_empty():
		AudioManager.sfx("error")
		GameState.clear_discussion_return()
		return
	Router.goto(sim_path, "slide")

func _restore_discussion_scroll(pos: int) -> void:
	if is_instance_valid(_page_host):
		_page_host.scroll_vertical = pos

# ------------------------------------------------------------------ nav

## Back steps one page; from the first page it leaves for the DECLARED parent,
## which is the Choices screen that opened this discussion.
func _on_back() -> void:
	if _page > PAGE_ILLUSTRATION:
		AudioManager.sfx("back")
		_show_page(_page - 1)
		return
	AudioManager.sfx("back")
	Router.go_back("slide")

## The header arrow leaves the reader for the Discussion's declared parent.
##
## Deliberately not `_on_back`: the header is the screen exit, so it must not
## turn into a page control on pages 2-5. The destination is built from THIS
## lesson's law and session, so leaving the Third Law can never land the learner
## on the First Law's Choices screen. `Router.goto` keeps the normal mechanism -
## no duplicate screen and no history reset - and the lesson itself is untouched,
## so a Simulation round-trip still restores the page it was left on.
func _on_header_back() -> void:
	AudioManager.sfx("back")
	Router.goto(Router.choices_path(law_id, session_no), "slide")

func _on_next() -> void:
	if _page < PAGE_EVALUATION:
		AudioManager.sfx("click")
		_show_page(_page + 1)
		return
	# DONE is the exit from a COMPLETED Discussion. Reaching the last page by a
	# deep link is not completion, so the same rule the footer renders is
	# enforced here as well: a disabled control is a UI state, not a guarantee.
	if not GameState.is_discussion_complete(session_no):
		AudioManager.sfx("error")
		_next_btn.disabled = true
		_next_btn.modulate.a = 1.0
		_next_btn.tooltip_text = Localization.t("discussion_incomplete")
		return
	AudioManager.sfx("select")
	Router.goto(Router.choices_path(law_id, session_no), "slide")

## Android Back must mirror the visual hierarchy exactly (section 5/27).
func handle_android_back() -> bool:
	if _page > PAGE_ILLUSTRATION:
		_on_back()
		return true
	return false

## Automation hook: jump straight to a page.
func goto_page(page: int) -> void:
	_show_page(page)

func current_page() -> int:
	return _page

# ------------------------------------------------------------------ chrome art

## A one-colour pictogram from the shared AdventurePanel set, so the header's
## book and the explanation's book are the app's icon language rather than two
## new drawings.
class _Glyph extends Control:
	var kind: String = "book"
	var tint: Color = Color("FFFFFF")
	var stroke: float = 2.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		if size.x < 4.0 or size.y < 4.0:
			return
		AdventurePanel.draw_glyph(self, kind, Rect2(Vector2.ZERO, size), tint, stroke)


## Three slanted gold bars: the energy mark beside the title plate.
class SlashMark extends Control:
	var tint: Color = Color("F3B93D")
	var thickness: float = 4.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return
		var lean: float = h * 0.26
		for i in 3:
			var x: float = w * (0.08 + 0.30 * float(i))
			var top: float = h * 0.12
			var bottom: float = h * 0.88
			draw_colored_polygon(PackedVector2Array([
				Vector2(x + lean, top), Vector2(x + lean + thickness, top),
				Vector2(x + thickness, bottom), Vector2(x, bottom)]), tint)


## An atom: a nucleus and three elliptical orbits, drawn rather than imported so
## it stays crisp at every scale and needs no new asset.
class AtomGlyph extends Control:
	var orbit: Color = Color("F3B93D")
	var nucleus: Color = Color("FFD166")
	var electron: Color = Color("8FE6F3")

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 8.0:
			return
		var c: Vector2 = size * 0.5
		var r: float = d * 0.42
		var lw: float = maxf(1.1, d * 0.05)
		var tilt: float = 0.5
		for i in 3:
			var a: float = tilt + PI * float(i) / 3.0
			var pts := PackedVector2Array()
			for s in 33:
				var t: float = TAU * float(s) / 32.0
				var p := Vector2(cos(t) * r, sin(t) * r * 0.38)
				pts.append(c + Vector2(p.x * cos(a) - p.y * sin(a),
					p.x * sin(a) + p.y * cos(a)))
			draw_polyline(pts, Color(orbit, 0.92), lw, true)
		draw_circle(c, d * 0.15, nucleus)
		draw_circle(c + Vector2(-d * 0.04, -d * 0.04), d * 0.075, Color("FFF3CE"))
		# A single electron, on the middle orbit.
		var ea: float = tilt + PI * 0.66
		var ep := Vector2(cos(ea) * r, sin(ea) * r * 0.38)
		draw_circle(c + Vector2(ep.x * cos(tilt) - ep.y * sin(tilt),
			ep.x * sin(tilt) + ep.y * cos(tilt)), maxf(1.6, d * 0.075), electron)


## The light inner rule on the blue action plates. Border-only, so the button's
## own fill and state colours show through.
class InnerRim extends Control:
	var radius: int = 7
	var inset: float = 2.0
	var tint: Color = Color(1, 1, 1, 0.42)

	func _draw() -> void:
		if size.x < 8.0 or size.y < 8.0:
			return
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0)
		sb.draw_center = false
		sb.border_width_left = 1
		sb.border_width_right = 1
		sb.border_width_top = 1
		sb.border_width_bottom = 1
		sb.border_color = tint
		sb.set_corner_radius_all(radius)
		draw_style_box(sb, Rect2(Vector2(inset, inset),
			size - Vector2(inset * 2.0, inset * 2.0)))
