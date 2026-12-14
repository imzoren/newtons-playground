extends Control

## VOCABULARY - the Physics Discovery Dictionary.
##
## ## The world, not a worksheet
##
## The screen is built as a chapter of the adventure world, the way Settings and
## Choices are: the shared LearningHubWorld is the full-screen backdrop, the
## shared AdventureHud plates carry BACK / title / XP / Help / Settings, and the
## content sits on parchment boards with gold rims. Nothing here is a white web
## card floating on a pale page.
##
## ## What the screen has to do
##
## The learner can browse all official terms (A-Z), the current session's own
## terms (Topics), and their starred terms (Favorites); search across both
## languages; open any term; read the English definition, the Tagalog
## definition, and the worked example; listen to any of them in its own
## language; jump to a related term; and page through the current list with
## Previous / Next.
##
## ## What the data supports, and what it does not
##
## `data/terms.json` gives the glossary terms, each with an English name, a
## Tagalog name and a definition in both languages; a unit is present only
## where the official vocabulary supplies one. Examples come from
## `data/educ_overlay/examples.json`, which carries an example in both
## languages for every term. "Topics" is the module's own session map. "Related" chips
## come from that same session map (terms taught together), never from invented
## links: when the source has no companion terms the strip is omitted.
##
## Nothing on this screen is invented to fill space.

## Which of the three tabs is showing.
const TAB_AZ := 0
const TAB_CATEGORIES := 1
const TAB_FAVORITES := 2

## Board palette. The shared AdventurePanel defaults stay untouched so Settings
## keeps its look; these tints are passed explicitly to the three concept
## boards below.
const CREAM := Color("FDF4DE")
const CREAM_DEEP := Color("F8EBCB")
const PAPER := Color("FFFDF6")
const GOLD := Color("E0A93B")
const GOLD_DEEP := Color("B97C15")
const NAVY := Color("12355B")
const ROYAL := Color("1D5FA8")
const ROYAL_DEEP := Color("11406F")
const GREEN := Color("2E8B57")
const GREEN_BOARD := Color("E9F7E2")
const GREEN_EDGE := Color("8CC084")
const PURPLE := Color("6B4FA8")
const PURPLE_BOARD := Color("F2ECFB")
const PURPLE_EDGE := Color("B39DDB")
const CYAN_STRIP := Color("147A93")
const CYAN_INK := Color("0C4A57")
const SKY_INSET := Color("E4F6F2")

var law_id: String = "first"
var session_no: int = 1

## The whole glossary, resolved once in `_ready`.
var _all: Array = []
## The terms after the tab and the search are applied.
var _visible: Array = []
## The selected term's id.
var _selected: String = ""
var _tab: int = TAB_AZ

var _world: LearningHubWorld
var _list_scroll: ScrollContainer
var _list_grid: VBoxContainer
var _detail: ScrollContainer
var _detail_host: VBoxContainer
var _counter_label: Label
var _search_field: LineEdit
var _star_btn: Button
var _tabs: Array[Button] = []
var _prev_btn: Button
var _next_btn: Button

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	law_id = GameState.resolve_law()
	GameState.set_current_law(law_id)
	session_no = GameState.resolve_session()
	GameState.set_current_session(session_no)
	_all = ContentDB.all_terms_in_order()
	# The glossary is specified strictly A-Z: sort the full list once at load
	# (search results keep this order too - alphabetical is the honest order
	# for a glossary, and the session tab keeps its own teaching order).
	_all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("term_en", "")).to_lower() < str(b.get("term_en", "")).to_lower())
	AudioManager.play_music(AudioManager.MUSIC_LEARN)
	Localization.language_changed.connect(_on_language_changed)
	_build()
	_apply_filter()
	# A deep link can open the glossary on a particular word. That is what a
	# reviewer and the capture harness use to reach a word the source defines
	# more than once.
	var want_term: String = str(Router.nav_params.get("term", ""))
	if not want_term.is_empty() and not ContentDB.term_by_id(want_term).is_empty():
		_on_term_pressed(want_term)

func _process(delta: float) -> void:
	if _world != null and is_instance_valid(_world):
		_world.advance_time(delta)

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

func _on_language_changed(_lang: String) -> void:
	# The language is a live setting, not a restart. Rebuild in place and keep
	# the learner's tab and word.
	_rebuild_language.call_deferred()

func _rebuild_language() -> void:
	if not is_inside_tree():
		return
	_build()
	_apply_filter()

# -------------------------------------------------------------------- layout

func _build() -> void:
	var k := _k()

	# Rebuilding for a language change must not stack a second copy of the
	# screen on top of the first.
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_tabs.clear()
	_prev_btn = null
	_next_btn = null
	_counter_label = null
	_search_field = null

	# ---- the world -------------------------------------------------------
	_world = LearningHubWorld.new()
	_world.k = k
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	var m: int = int(maxf(8.0, 13.0 * k))
	margin.add_theme_constant_override("margin_left", m)
	margin.add_theme_constant_override("margin_right", m)
	margin.add_theme_constant_override("margin_top", int(maxf(6.0, 9.0 * k)))
	margin.add_theme_constant_override("margin_bottom", int(maxf(6.0, 9.0 * k)))
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	margin.add_child(vb)

	vb.add_child(_header_row(k))

	# The discovery list and the concept board. The left board is fixed-width
	# and compact on purpose, so the concept always gets the rest of the
	# landscape; both sides scroll internally only when their content needs it.
	var split := HBoxContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", int(maxf(8.0, 11.0 * k)))
	vb.add_child(split)

	split.add_child(_list_panel(k))
	split.add_child(_concept_panel(k))

	vb.add_child(_footer(k))

## BACK, the parchment banner, XP, Help, Settings.
func _header_row(k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))

	var back: Button = AdventureHud.back_plate(k)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		Router.go_back("slide"))
	row.add_child(back)

	var banner: Control = AdventureHud.banner(Localization.t("vocabulary"),
		Localization.t("app_name"), k, "book", Localization.t("vocabulary_subtitle"))
	banner.custom_minimum_size = Vector2(0, maxf(58.0, 82.0 * k))
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(banner)

	var xp: Control = AdventureHud.xp_pill(k)
	xp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var xp_wrap := VBoxContainer.new()
	xp_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	xp_wrap.add_child(xp)
	row.add_child(xp_wrap)

	var help := _glyph_plate("help", Localization.t("term_help"), k, _on_help)
	help.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(help)

	var gear: Button = AdventureHud.icon_plate(
		"res://assets/icons/lucide/settings.svg", Localization.t("settings"), k)
	gear.set_meta("goto", "settings")
	gear.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide"))
	row.add_child(gear)
	return row

## The left discovery board: three tabs, search, and the scrolling term list.
func _list_panel(k: float) -> Control:
	var board := PanelContainer.new()
	board.custom_minimum_size = Vector2(_list_panel_width(k), 0)
	board.size_flags_horizontal = Control.SIZE_FILL
	board.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = CREAM
	sb.set_corner_radius_all(int(maxf(12.0, 16.0 * k)))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(7.0, 10.0 * k))
	sb.content_margin_right = int(maxf(7.0, 10.0 * k))
	sb.content_margin_top = int(maxf(7.0, 10.0 * k))
	sb.content_margin_bottom = int(maxf(7.0, 10.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	board.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(5.0, 7.0 * k)))
	board.add_child(vb)

	vb.add_child(_tab_row(k))
	vb.add_child(_search_box(k))

	_list_scroll = ScrollContainer.new()
	_list_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_list_scroll.follow_focus = true
	vb.add_child(_list_scroll)

	# A VBox, not a one-column GridContainer: a GridContainer sizes its column
	# to the widest cell's MINIMUM width, and an empty Button's minimum width is
	# about twelve pixels, so every term row in the glossary was twelve pixels
	# wide. A VBox stretches its children to the width it is given.
	_list_grid = VBoxContainer.new()
	_list_grid.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	_list_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.add_child(_list_grid)
	return board

## The discovery board is only as wide as its three tab captions actually need.
## A fixed 280 px board clipped "Favorites" at Extra Large text and stole width
## from the concept board at Normal, which pushed the related chips below the
## fold at 720p. Measuring the captions at the size they will draw lets the
## board stay at its 250 px minimum normally and grow only when the text does.
func _list_panel_width(k: float) -> float:
	var base: float = maxf(210.0, 250.0 * k)
	var font: Font = ThemeFactory.font(&"bold")
	var fs: int = maxi(9, int(round(11.0 * k * TextScale.factor())))
	var tabs: float = 2.0
	for key in ["tab_az", "tab_categories", "tab_favorites"]:
		tabs += font.get_string_size(Localization.t(str(key)),
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 6.0
	tabs += 2.0 * maxf(4.0, 6.0 * k)
	tabs += 2.0 * maxf(7.0, 10.0 * k) + 6.0
	return clampf(maxf(base, tabs), base, 320.0)

## A-Z / Topics / Favorites. Each tab is a real 44 px plate; its caption is a
## Label child so a long translation shortens with an ellipsis instead of
## widening the discovery board.
func _tab_row(k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))

	var specs := [
		["tab_az", TAB_AZ],
		["tab_categories", TAB_CATEGORIES],
		["tab_favorites", TAB_FAVORITES],
	]
	for spec in specs:
		var b := Button.new()
		b.set_meta("tab", int(spec[1]))
		b.custom_minimum_size = Vector2(0, maxf(44.0, 46.0 * k))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_ALL
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_stylebox_override("normal", _tab_style(false, k))
		b.add_theme_stylebox_override("hover", _tab_style(false, k, true))
		b.add_theme_stylebox_override("pressed", _tab_style(true, k))
		b.add_theme_stylebox_override("focus", _tab_style(false, k, true))

		var label := UIKit.label(Localization.t(str(spec[0])),
			maxi(9, int(round(11.0 * k))), NAVY, &"bold")
		label.name = "TabLabel"
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		label.offset_left = 3
		label.offset_right = -3
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.add_child(label)

		b.pressed.connect(_on_tab_pressed.bind(b))
		row.add_child(b)
		_tabs.append(b)
	return row

func _tab_style(active: bool, k: float, hover: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = ROYAL if active else (Color("FFF4D8") if hover else PAPER)
	sb.set_corner_radius_all(int(maxf(7.0, 9.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = ROYAL_DEEP if active else GOLD
	return sb

## The search field, wrapped so it reads as a carved cream slot rather than a
## default LineEdit slab.
func _search_box(k: float) -> Control:
	var wrap := PanelContainer.new()
	wrap.custom_minimum_size = Vector2(0, maxf(42.0, 46.0 * k))

	var sb := StyleBoxFlat.new()
	sb.bg_color = PAPER
	sb.set_corner_radius_all(int(maxf(8.0, 11.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(7.0, 9.0 * k))
	sb.content_margin_right = int(maxf(7.0, 9.0 * k))
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	wrap.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	wrap.add_child(row)

	var glass := AdventurePanel.Glyph.new()
	glass.kind = "search"
	glass.color = ROYAL
	glass.stroke = maxf(1.4, 2.0 * k)
	glass.custom_minimum_size = Vector2(maxf(16.0, 19.0 * k), maxf(16.0, 19.0 * k))
	glass.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(glass)

	_search_field = LineEdit.new()
	_search_field.placeholder_text = Localization.t("search_terms")
	_search_field.clear_button_enabled = true
	_search_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_field.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_search_field.add_theme_font_override("font", ThemeFactory.font(&"regular"))
	TextScale.apply_to(_search_field, "body", maxi(11, int(round(14.0 * k))))
	_search_field.add_theme_color_override("font_color", ThemeFactory.COLORS["text_dark"])
	_search_field.add_theme_color_override("font_color_placeholder",
		ThemeFactory.COLORS["text_muted"])
	_search_field.add_theme_color_override("caret_color", ROYAL)
	_search_field.add_theme_color_override("font_color_selection", Color(1, 1, 1, 1))
	var flat := StyleBoxFlat.new()
	flat.bg_color = Color(0, 0, 0, 0)
	flat.content_margin_left = 2
	flat.content_margin_right = 2
	flat.content_margin_top = 2
	flat.content_margin_bottom = 2
	_search_field.add_theme_stylebox_override("normal", flat)
	_search_field.add_theme_stylebox_override("focus", flat)
	_search_field.text_changed.connect(_on_search_changed)
	row.add_child(_search_field)
	return wrap

## The right board: one scrolling column - the concept's title ribbon, its
## illustration, three colour-coded meaning panels and the related strip.
func _concept_panel(k: float) -> Control:
	var board := PanelContainer.new()
	board.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = CREAM
	sb.set_corner_radius_all(int(maxf(13.0, 18.0 * k)))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(8.0, 12.0 * k))
	sb.content_margin_right = int(maxf(8.0, 12.0 * k))
	sb.content_margin_top = int(maxf(8.0, 12.0 * k))
	sb.content_margin_bottom = int(maxf(8.0, 12.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	board.add_theme_stylebox_override("panel", sb)

	_detail = ScrollContainer.new()
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_detail.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	board.add_child(_detail)

	_detail_host = VBoxContainer.new()
	_detail_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# `ScrollContainer` stretches an expanding child to its own size when the
	# content is shorter than the viewport, which is what lets the empty-state
	# board fill the frame instead of collapsing to a strip at the top.
	_detail_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_host.add_theme_constant_override("separation", int(maxf(7.0, 10.0 * k)))
	_detail.add_child(_detail_host)
	return board

## Persistent navigation: Previous / Term n of m / Next, in a parchment bar so
## the copy stays readable over the grass.
func _footer(k: float) -> Control:
	var bar := PanelContainer.new()

	var sb := StyleBoxFlat.new()
	sb.bg_color = CREAM
	sb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(5.0, 8.0 * k))
	sb.content_margin_right = int(maxf(5.0, 8.0 * k))
	sb.content_margin_top = int(maxf(4.0, 6.0 * k))
	sb.content_margin_bottom = int(maxf(4.0, 6.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.14)
	bar.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	bar.add_child(row)

	_prev_btn = RefUI.plate(Localization.t("prev_term"), k)
	_prev_btn.custom_minimum_size = Vector2(0, maxf(44.0, 46.0 * k))
	_paint_action(_prev_btn, Color("FFF4D8"), NAVY, k)
	_prev_btn.pressed.connect(func() -> void: _step(-1))
	row.add_child(_prev_btn)

	_counter_label = UIKit.label("", maxi(10, int(round(13.0 * k))), NAVY, &"bold")
	_counter_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_counter_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_counter_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_counter_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_counter_label)

	_next_btn = RefUI.plate(Localization.t("next_term"), k)
	_next_btn.custom_minimum_size = Vector2(0, maxf(44.0, 46.0 * k))
	_paint_action(_next_btn, ROYAL, CREAM, k)
	_next_btn.pressed.connect(func() -> void: _step(1))
	row.add_child(_next_btn)
	return bar

# --------------------------------------------------------------------- filter

func _on_search_changed(_new: String) -> void:
	_apply_filter()

func _on_tab_pressed(b: Button) -> void:
	AudioManager.sfx("click")
	_tab = int(b.get_meta("tab", TAB_AZ))
	_apply_filter()

func _on_help() -> void:
	AudioManager.sfx("click")
	var line: String = "%s - %s" % [Localization.t("tab_az"),
		Localization.t("all_terms")]
	var body: String = "%s\n%s\n%s" % [line,
		Localization.t("tab_categories"), Localization.t("tab_favorites")]
	var box := Popups.info_dialog(Localization.t("term_help"), body,
		Localization.t("got_it"), "definitions", "blue")
	Router.show_popup(box)

## Recomputes the visible list and re-renders both boards.
func _apply_filter() -> void:
	var query: String = "" if _search_field == null else _search_field.text
	var base: Array = _all
	match _tab:
		TAB_FAVORITES:
			var favs: Array = []
			for t in _all:
				var id := str(t.get("id", ""))
				if GameState.is_term_favorite(id):
					favs.append(t)
			base = favs
		TAB_CATEGORIES:
			# The module's own session grouping. The tab used to copy the whole
			# glossary, which made it a second A-Z list; it now shows the terms
			# the current session actually teaches, in the source's order.
			base = ContentDB.terms_for_session(session_no)
		TAB_AZ, _:
			base = _all

	var q := query.strip_edges()
	if not q.is_empty():
		var searched: Array = ContentDB.search_terms(query)
		if _tab == TAB_AZ:
			_visible = searched
		else:
			# Search stays inside the tab: a term not in this session's group
			# (or not favorited) must not appear just because it matches text.
			# The tab's own entry is appended, not the A-Z record, so a
			# session-resolved meaning survives the search.
			var allowed := {}
			for t in base:
				allowed[str((t as Dictionary).get("id", ""))] = t
			var inside: Array = []
			for t in searched:
				var key := str((t as Dictionary).get("id", ""))
				if allowed.has(key):
					inside.append(allowed[key])
			_visible = inside
	else:
		_visible = base.duplicate()

	# Keep the selection if it is still visible; otherwise take the first.
	if not _visible.any(func(t: Dictionary) -> bool:
			return str(t.get("id", "")) == _selected) and not _visible.is_empty():
		_selected = str(_visible[0].get("id", ""))
	if _visible.is_empty():
		_selected = ""

	_render_list()
	_render_detail()
	_sync_tabs()
	_sync_nav()
	_sync_footer()

# --------------------------------------------------------------------- render

## The term rows. One row per visible term, with its book icon, name and star.
func _render_list() -> void:
	for c in _list_grid.get_children():
		remove_child_if_any(c)
	if _visible.is_empty():
		var note := UIKit.label(_empty_message(), maxi(10, int(round(12.0 * _k()))),
			ThemeFactory.COLORS["text_muted"], &"regular")
		note.autowrap_mode = TextServer.AUTOWRAP_WORD
		note.custom_minimum_size = Vector2(0, maxf(44.0, 56.0 * _k()))
		note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_list_grid.add_child(note)
		return

	var selected_row: Button = null
	# Records that share one name (the per-session meanings of "Acceleration"
	# and kin) need a distinguishing sublabel; count names once per render.
	var name_counts := {}
	for t in _visible:
		var nm := str(ContentDB.term_fields(
			t, Localization.current_language)["term"]).strip_edges().to_lower()
		name_counts[nm] = int(name_counts.get(nm, 0)) + 1
	for t in _visible:
		var row := _term_row(t, _k(), name_counts)
		_list_grid.add_child(row)
		if str(t.get("id", "")) == _selected:
			selected_row = row
	if selected_row != null and _list_scroll != null:
		_list_scroll.call_deferred("ensure_control_visible", selected_row)

func remove_child_if_any(c: Node) -> void:
	_list_grid.remove_child(c)
	c.queue_free()

func _empty_message() -> String:
	if _tab == TAB_FAVORITES:
		return Localization.t("no_favorites")
	return Localization.t("no_results")

func _term_row(t: Dictionary, k: float, name_counts: Dictionary = {}) -> Button:
	var term_id := str(t.get("id", ""))
	var primary: Dictionary = ContentDB.term_fields(t, Localization.current_language)
	var other_lang: String = Localization.LANG_TL \
		if Localization.current_language == Localization.LANG_EN else Localization.LANG_EN
	var other: Dictionary = ContentDB.term_fields(t, other_lang)
	var chosen: bool = term_id == _selected

	var b := Button.new()
	b.set_meta("term", term_id)
	# 44 pixels is the smallest tap target a thumb can hit reliably, and the
	# glossary is used on cheap phones held in one hand.
	b.custom_minimum_size = Vector2(0, maxf(44.0, 48.0 * k))
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = str(primary["term"])

	var sb := StyleBoxFlat.new()
	sb.bg_color = ROYAL if chosen else PAPER
	sb.set_corner_radius_all(int(maxf(7.0, 9.0 * k)))
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.border_width_left = 4 if chosen else 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD_DEEP if chosen else Color("EFDDB4")
	b.add_theme_stylebox_override("normal", sb)
	var hov := sb.duplicate() as StyleBoxFlat
	hov.bg_color = ROYAL_DEEP if chosen else Color("FFF4D8")
	b.add_theme_stylebox_override("hover", hov)
	var prs := sb.duplicate() as StyleBoxFlat
	prs.bg_color = Color("0E4E8A") if chosen else Color("F6E7C2")
	b.add_theme_stylebox_override("pressed", prs)

	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = int(maxf(6.0, 8.0 * k))
	row.offset_right = -int(maxf(4.0, 6.0 * k))
	row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)

	var icon: Control = load("res://scripts/ui/game_icon.gd").new()
	icon.set("kind", "definitions")
	icon.set("tint", CREAM if chosen else ROYAL)
	icon.custom_minimum_size = Vector2(maxf(20.0, 23.0 * k), maxf(20.0, 23.0 * k))
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(col)

	var name_label := UIKit.label(str(primary["term"]),
		maxi(10, int(round(14.0 * k))), CREAM if chosen else NAVY, &"bold")
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(name_label)
	# Sublabel: the other language's name when it differs. When it does not
	# (same word in both columns) but several records share this name, show
	# the session this record belongs to, so the rows - four different
	# "Acceleration" entries at the top of the list - can actually be told
	# apart before they are opened.
	var sub_text := ""
	if not str(other["term"]).is_empty() \
			and str(other["term"]).to_lower() != str(primary["term"]).to_lower():
		sub_text = str(other["term"])
	elif int(name_counts.get(str(primary["term"]).strip_edges().to_lower(), 0)) > 1:
		# Prefer the session the record belongs to (the id prefix, s3_/s4_/…):
		# short, always visible in the row width, and unambiguous - two
		# records can share a definition's first thirty characters. The
		# definition preview remains the fallback for ids without a prefix.
		var sess_no := 0
		if term_id.length() > 2 and term_id.begins_with("s"):
			var digits := ""
			for ch in term_id.substr(1):
				if ch.is_valid_int():
					digits += ch
				else:
					break
			sess_no = int(digits) if not digits.is_empty() else 0
		if sess_no > 0:
			sub_text = Localization.tf("session_number_label", sess_no)
		else:
			var preview := str(primary["definition"]).strip_edges()
			if preview.length() > 42:
				preview = preview.substr(0, 42).strip_edges() + "…"
			sub_text = preview
	if not sub_text.is_empty():
		var sub := UIKit.label(sub_text,
			maxi(9, int(round(10.5 * k))),
			Color("D6EAFB") if chosen else ThemeFactory.COLORS["text_muted"],
			&"regular")
		sub.clip_text = true
		sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		col.add_child(sub)

	row.add_child(_star_button(term_id, k, chosen))

	b.pressed.connect(_on_term_pressed.bind(term_id))
	return b

## The favourite control, shared by the row and the concept title ribbon.
func _star_button(term_id: String, k: float, on_dark: bool = false) -> Button:
	var on: bool = GameState.is_term_favorite(term_id)
	var b := Button.new()
	b.set_meta("favourite", term_id)
	b.focus_mode = Control.FOCUS_NONE
	# The star sits at the far end of the row, where a thumb lands last and
	# least accurately, so it gets the full 44x44 rather than a decorative
	# 30x30.
	b.custom_minimum_size = Vector2(maxf(44.0, 44.0 * k), maxf(44.0, 44.0 * k))
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.tooltip_text = Localization.t("add_favorite") if not on \
		else Localization.t("remove_favorite")

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.set_corner_radius_all(int(maxf(10.0, 13.0 * k)))
	b.add_theme_stylebox_override("normal", sb)
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(1, 1, 1, 0.22) if on_dark else Color("F6E7C2")
	hov.set_corner_radius_all(int(maxf(10.0, 13.0 * k)))
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)

	var icon: Control = load("res://scripts/ui/game_icon.gd").new()
	icon.set("kind", "star")
	var idle: Color = CREAM if on_dark else ROYAL
	icon.set("tint", Color("FFD76A") if on else idle)
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	icon.offset_left = int(maxf(9.0, 11.0 * k))
	icon.offset_right = -int(maxf(9.0, 11.0 * k))
	icon.offset_top = int(maxf(9.0, 11.0 * k))
	icon.offset_bottom = -int(maxf(9.0, 11.0 * k))
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(icon)

	b.pressed.connect(_on_star_pressed.bind(term_id))
	return b

func _on_star_pressed(term_id: String) -> void:
	var now: bool = GameState.toggle_term_favorite(term_id)
	AudioManager.sfx("xp" if now else "click")
	if _tab == TAB_FAVORITES:
		# A term unstarred in the Favorites tab must leave the list at once.
		_apply_filter()
		return
	_render_list()
	_render_detail()
	_sync_nav()
	_sync_footer()

func _on_term_pressed(term_id: String) -> void:
	AudioManager.sfx("select")
	_selected = term_id
	_render_list()
	_render_detail()
	_sync_nav()
	_sync_footer()

## The concept area: title ribbon, illustration, the three meaning boards and
## the related strip, all in one internal scroll column.
func _render_detail() -> void:
	for c in _detail_host.get_children():
		_detail_host.remove_child(c)
		c.queue_free()
	var k := _k()
	var t := _selected_term()
	if t.is_empty():
		_detail_host.add_child(_empty_detail(k))
		_detail.scroll_vertical = 0
		return

	_detail_host.add_child(_title_ribbon(t, k))
	_detail_host.add_child(_concept_body(t, k))
	_detail.scroll_vertical = 0

func _empty_detail(k: float) -> Control:
	var box := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PAPER
	sb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = Color("EFDDB4")
	sb.content_margin_left = int(maxf(14.0, 22.0 * k))
	sb.content_margin_right = int(maxf(14.0, 22.0 * k))
	sb.content_margin_top = int(maxf(16.0, 26.0 * k))
	sb.content_margin_bottom = int(maxf(16.0, 26.0 * k))
	box.add_theme_stylebox_override("panel", sb)
	# Fill the board instead of shrinking to a thin strip at the top: an empty
	# list should look like a deliberately empty board, not a broken layout.
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var col := VBoxContainer.new()
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", int(maxf(8.0, 13.0 * k)))
	box.add_child(col)

	var glyph := _glyph("star" if _tab == TAB_FAVORITES else "search",
		maxf(40.0, 56.0 * k), Color("D9B24A"), maxf(2.0, 2.6 * k))
	glyph.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(glyph)

	var note := UIKit.label(_empty_message(), maxi(12, int(round(16.0 * k))),
		ThemeFactory.COLORS["text_muted"], &"bold")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(note)
	return box

## The concept's name on its parchment ribbon, with the favourite control in
## the upper-right corner.
func _title_ribbon(t: Dictionary, k: float) -> Control:
	var ribbon := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = CREAM_DEEP
	sb.set_corner_radius_all(int(maxf(10.0, 13.0 * k)))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = GOLD_DEEP
	sb.content_margin_left = int(maxf(9.0, 13.0 * k))
	sb.content_margin_right = int(maxf(7.0, 10.0 * k))
	sb.content_margin_top = int(maxf(6.0, 9.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 9.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.13)
	ribbon.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	ribbon.add_child(row)

	var glyph := _glyph("book", maxf(22.0, 30.0 * k), ROYAL,
		maxf(1.6, 2.2 * k))
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(glyph)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override("separation", 1)
	row.add_child(col)

	var primary: Dictionary = ContentDB.term_fields(t, Localization.current_language)
	var other_lang: String = Localization.LANG_TL \
		if Localization.current_language == Localization.LANG_EN else Localization.LANG_EN
	var other: Dictionary = ContentDB.term_fields(t, other_lang)

	var name_label := UIKit.label(str(primary["term"]),
		maxi(17, int(round(26.0 * k))), NAVY, &"black")
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	col.add_child(name_label)
	if not str(other["term"]).is_empty() \
			and str(other["term"]).to_lower() != str(primary["term"]).to_lower():
		var sub := UIKit.label(str(other["term"]),
			maxi(11, int(round(14.0 * k))), ThemeFactory.COLORS["text_muted"], &"bold")
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD
		col.add_child(sub)

	if not str(primary["unit"]).is_empty() or not str(other["unit"]).is_empty():
		col.add_child(_unit_line(str(primary["unit"]), str(other["unit"]), k))

	_star_btn = _star_button(str(t.get("id", "")), k, false)
	_star_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(_star_btn)
	return ribbon

## Illustration, Definition, Example / Tagalog meaning. Side by side on a wide
## landscape; stacked on a narrow one so the reading column never becomes a
## sliver.
func _concept_body(t: Dictionary, k: float) -> Control:
	var wrap := VBoxContainer.new()
	wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrap.add_theme_constant_override("separation", int(maxf(7.0, 10.0 * k)))

	var wide: bool = get_viewport_rect().size.x >= 1150.0
	if wide:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", int(maxf(8.0, 11.0 * k)))
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		# Left column: the picture with the definition in the UI language under it.
		var left := VBoxContainer.new()
		left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		left.size_flags_stretch_ratio = 1.0
		left.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
		left.add_child(_illustration(t, k, false))
		left.add_child(_definition_panel(t, k))
		row.add_child(left)

		# Right column: the worked example and the other-language meaning. Putting
		# the two short boards side by side is what keeps the whole concept - and
		# therefore the related strip - on one 720p screen; stacking all three
		# boards in one column made the row ~100 px taller than the board.
		var right := VBoxContainer.new()
		right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		right.size_flags_stretch_ratio = 1.25
		right.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
		right.add_child(_example_panel(t, k))
		right.add_child(_translation_panel(t, k))
		row.add_child(right)

		wrap.add_child(row)
	else:
		wrap.add_child(_illustration(t, k, true))
		wrap.add_child(_definition_panel(t, k))
		wrap.add_child(_example_panel(t, k))
		wrap.add_child(_translation_panel(t, k))

	# Related concepts first: the chips are a navigation control the learner is
	# meant to use, so they stay above the supplementary provenance blocks.
	# "Other official meanings" then follows, and the board scrolls internally
	# when a word carries both.
	var related := _related_strip(t, k)
	if related != null:
		wrap.add_child(related)

	var meanings := _meanings_block(t, k)
	if meanings != null:
		wrap.add_child(meanings)
	return wrap

## The large law illustration, framed as an inset picture. `strip` is the
## short-banner form used when the board is too narrow for two columns.
func _illustration(t: Dictionary, k: float, strip: bool) -> Control:
	var frame := PanelContainer.new()
	if strip:
		frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		frame.custom_minimum_size = Vector2(0, maxf(86.0, 126.0 * k))
		frame.size_flags_vertical = Control.SIZE_FILL
	else:
		# A fixed-width picture column beside the three meaning panels. It takes
		# the row's height (the panels decide that), so there is no dead band
		# under it, but its WIDTH stays a picture rather than half the board -
		# a half-width frame made the art float in a wide empty sky inset.
		frame.size_flags_horizontal = Control.SIZE_FILL
		frame.custom_minimum_size = Vector2(maxf(190.0, 268.0 * k),
			maxf(170.0, 210.0 * k))
		frame.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = SKY_INSET
	sb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	frame.add_theme_stylebox_override("panel", sb)

	# `LawPhysicsArt` is composed for a landscape canvas: the inertia cradle's
	# motion arcs reach ~0.62 * min(w, h) either side of centre. In a tall frame
	# that would cut the arcs off. The aspect host fits the drawing inside the
	# frame at its natural 1.32:1 shape and centres it in the sky inset, so a
	# portrait picture column shows the whole toy rather than a cropped one.
	var host := AspectRatioContainer.new()
	host.ratio = 1.32
	host.stretch_mode = AspectRatioContainer.STRETCH_FIT
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.add_child(host)

	var art := LawPhysicsArt.new()
	var kind := str(t.get("law", "first"))
	if kind != "first" and kind != "second" and kind != "third":
		kind = "first"
	art.kind = kind
	art.k = k
	art.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	art.size_flags_vertical = Control.SIZE_EXPAND_FILL
	host.add_child(art)
	return frame

## The primary official definition: blue ribbon, cream board. It follows the UI
## language, so a Tagalog learner reads the Tagalog definition under a
## "Kahulugan" ribbon rather than English text under a Tagalog heading.
func _definition_panel(t: Dictionary, k: float) -> Control:
	var lang: String = Localization.current_language
	var p := AdventurePanel.make(Localization.t("definition_title"), "book", k,
		Color("FFF8E8"), GOLD, ROYAL)
	var body := ContentDB.term_fields(t, lang)
	p.add_child(_speech_line(str(body["definition"]), lang, k,
		Color("FFF8E8"), false))
	return p

## The other official language's definition: purple ribbon, pale lavender board.
## In English UI that is the Tagalog meaning; in Tagalog UI it is the English
## meaning, and the ribbon says which. The read-aloud control speaks the same
## language as the paragraph beside it.
func _translation_panel(t: Dictionary, k: float) -> Control:
	var other: String = Localization.LANG_TL \
		if Localization.current_language == Localization.LANG_EN \
		else Localization.LANG_EN
	var title: String = Localization.t("tagalog_meaning_title") \
		if other == Localization.LANG_TL else Localization.t("english_meaning_title")
	var p := AdventurePanel.make(title, "language", k,
		PURPLE_BOARD, PURPLE_EDGE, PURPLE)
	var body := ContentDB.term_fields(t, other)
	p.add_child(_speech_line(str(body["definition"]), other, k,
		PURPLE_BOARD, false))
	return p

## The worked example: green ribbon, pale green board. Both languages are
## kept together with compact EN / TL chips.
func _example_panel(t: Dictionary, k: float) -> Control:
	var p := AdventurePanel.make(Localization.t("example_title"), "bulb", k,
		GREEN_BOARD, GREEN_EDGE, GREEN)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))

	var term_id := str(t.get("id", ""))
	var en := ContentDB.term_example(term_id, Localization.LANG_EN)
	var tl := ContentDB.term_example(term_id, Localization.LANG_TL)
	if en.strip_edges().is_empty():
		var note := UIKit.label(Localization.t("no_examples"),
			maxi(10, int(round(12.0 * k))), ThemeFactory.COLORS["text_muted"],
			&"regular")
		note.autowrap_mode = TextServer.AUTOWRAP_WORD
		vb.add_child(note)
		p.add_child(vb)
		return p

	vb.add_child(_speech_line(en, Localization.LANG_EN, k, GREEN_BOARD, true))
	if not tl.strip_edges().is_empty():
		vb.add_child(_speech_line(tl, Localization.LANG_TL, k, GREEN_BOARD, true))

	p.add_child(vb)
	return p

## One read-aloud paragraph: speaker control, a small language chip for the
## example lines, and the text. The spoken language is always explicit, so the
## English and Tagalog voices can never be confused.
func _speech_line(text: String, lang: String, k: float, bg: Color,
		with_chip: bool) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	if with_chip:
		row.add_child(_lang_chip("EN" if lang == Localization.LANG_EN else "TL", k))
	var speaker := RefKit.say_control(text, lang, k, "sound", bg)
	if is_instance_valid(speaker) and speaker is Control:
		(speaker as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(speaker)

	var body := UIKit.label(text, maxi(11, int(round(15.0 * k))),
		ThemeFactory.COLORS["text_body"], &"regular")
	body.autowrap_mode = TextServer.AUTOWRAP_WORD
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(body)
	return row

func _lang_chip(text: String, k: float) -> Control:
	var wrap := PanelContainer.new()
	wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.72)
	sb.set_corner_radius_all(int(maxf(4.0, 6.0 * k)))
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = Color(GREEN, 0.45)
	sb.content_margin_left = int(maxf(3.0, 5.0 * k))
	sb.content_margin_right = int(maxf(3.0, 5.0 * k))
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	wrap.add_theme_stylebox_override("panel", sb)
	wrap.add_child(UIKit.label(text, maxi(8, int(round(9.5 * k))),
		GREEN, &"black"))
	return wrap

## The other official meanings of this word, when the source gives it more than
## one. Each keeps its provenance label so no official sentence is attributed
## to the wrong place.
func _meanings_block(t: Dictionary, k: float) -> Control:
	var shown := str(t.get("meaning_id", ""))
	var meanings: Array = []
	if not shown.is_empty():
		var own: Dictionary = ContentDB.term_by_id(str(t.get("id", "")))
		if not own.is_empty():
			meanings.append(own)
	for v in ContentDB.term_variants_for(str(t.get("id", ""))):
		if str((v as Dictionary).get("id", "")) == shown:
			continue
		meanings.append(v)
	if meanings.is_empty():
		return null

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	vb.add_child(UIKit.label(Localization.t("other_official_meanings"),
		maxi(10, int(round(12.0 * k))), NAVY, &"black"))

	for v in meanings:
		var entry: Dictionary = v
		var row := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = ThemeFactory.COLORS["blue_50"]
		sb.set_corner_radius_all(int(maxf(7.0, 9.0 * k)))
		sb.border_width_left = 2
		sb.border_width_right = 2
		sb.border_width_top = 2
		sb.border_width_bottom = 2
		sb.border_color = ThemeFactory.COLORS["blue_200"]
		sb.content_margin_left = int(maxf(8.0, 11.0 * k))
		sb.content_margin_right = int(maxf(8.0, 11.0 * k))
		sb.content_margin_top = int(maxf(5.0, 7.0 * k))
		sb.content_margin_bottom = int(maxf(5.0, 7.0 * k))
		row.add_theme_stylebox_override("panel", sb)

		var inner := VBoxContainer.new()
		inner.add_theme_constant_override("separation", 2)
		row.add_child(inner)

		var head := UIKit.label(_meaning_where(entry),
			maxi(9, int(round(11.0 * k))), ThemeFactory.COLORS["teal_600"], &"bold")
		head.autowrap_mode = TextServer.AUTOWRAP_WORD
		inner.add_child(head)
		var en := UIKit.label(str(entry.get("definition_en", "")),
			maxi(10, int(round(13.0 * k))), ThemeFactory.COLORS["text_body"],
			&"regular")
		en.autowrap_mode = TextServer.AUTOWRAP_WORD
		inner.add_child(en)
		var tl := UIKit.label(str(entry.get("definition_tl", "")),
			maxi(10, int(round(13.0 * k))), ThemeFactory.COLORS["text_muted"],
			&"regular")
		tl.autowrap_mode = TextServer.AUTOWRAP_WORD
		inner.add_child(tl)
		vb.add_child(row)
	return vb

## Where one official meaning comes from, in the learner's language.
func _meaning_where(entry: Dictionary) -> String:
	if str(entry.get("source", "")) == "concept_of_the_day":
		return Localization.tf("meaning_concept_session",
			[int(entry.get("session", 0))])
	return Localization.t("meaning_shared_vocabulary")

func _selected_term() -> Dictionary:
	for t in _visible:
		if str(t.get("id", "")) == _selected:
			return t
	return {}

func _unit_line(en: String, tl: String, k: float) -> Control:
	var line: String = "%s: %s" % [Localization.t("unit_of_measurement"), en]
	if not tl.is_empty() and tl != en:
		line += "   ·   %s" % tl
	var node := UIKit.label(line, maxi(9, int(round(12.0 * k))),
		ThemeFactory.COLORS["teal_600"], &"bold")
	node.autowrap_mode = TextServer.AUTOWRAP_WORD
	return node

## Related concepts, drawn from the module's own session map. If the source has
## no verified companion terms, the strip is omitted rather than filled with a
## placeholder or an invented link.
func _related_strip(t: Dictionary, k: float) -> Control:
	var related: Array = ContentDB.related_terms(str(t.get("id", "")))
	if related.is_empty():
		return null

	var strip := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = CYAN_STRIP
	sb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(8.0, 11.0 * k))
	sb.content_margin_right = int(maxf(8.0, 11.0 * k))
	sb.content_margin_top = int(maxf(6.0, 8.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 8.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	strip.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	strip.add_child(vb)
	vb.add_child(UIKit.label(Localization.t("related_concepts"),
		maxi(10, int(round(12.0 * k))), CREAM, &"black"))

	var flow := FlowContainer.new()
	flow.add_theme_constant_override("h_separation", int(maxf(4.0, 6.0 * k)))
	flow.add_theme_constant_override("v_separation", int(maxf(4.0, 6.0 * k)))
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_child(flow)

	for r in related:
		var rid := str((r as Dictionary).get("id", ""))
		var label: String = str(ContentDB.term_fields(
			(r as Dictionary), Localization.LANG_EN)["term"])
		var chip := Button.new()
		chip.text = label
		chip.set_meta("term", rid)
		chip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		chip.focus_mode = Control.FOCUS_ALL
		chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		chip.add_theme_font_override("font", ThemeFactory.font(&"bold"))
		var chip_base := maxi(10, int(round(13.0 * k)))
		TextScale.apply_to(chip, "button", chip_base)
		# FlowContainer gives a child its MINIMUM width. With autowrap on and
		# no explicit width a Button reports only its stylebox padding, which
		# collapsed every chip to a 24 px sliver (one letter per line). Measure
		# the real label at the current text scale and cap it: a chip is as wide
		# as its name, unless that name is longer than the strip, in which case
		# it wraps between words instead of leaving the board.
		var chip_font: Font = ThemeFactory.font(&"bold")
		var scaled_fs: int = int(round(float(chip_base) * TextScale.factor()))
		var pad_x: float = float(maxf(8.0, 12.0 * k)) * 2.0
		var natural: float = chip_font.get_string_size(label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, scaled_fs).x + pad_x + 2.0
		var cap: float = maxf(150.0, get_viewport_rect().size.x * 0.42)
		var chip_w: float = clampf(natural, 96.0, cap)
		chip.custom_minimum_size = Vector2(chip_w, maxf(44.0, 44.0 * k))
		chip.add_theme_color_override("font_color", NAVY)
		chip.add_theme_color_override("font_hover_color", ROYAL)
		chip.add_theme_color_override("font_pressed_color", ROYAL_DEEP)

		var csb := StyleBoxFlat.new()
		csb.bg_color = CREAM
		csb.set_corner_radius_all(int(maxf(9.0, 12.0 * k)))
		csb.content_margin_left = int(maxf(8.0, 12.0 * k))
		csb.content_margin_right = int(maxf(8.0, 12.0 * k))
		csb.content_margin_top = 2
		csb.content_margin_bottom = 2
		csb.border_width_left = 2
		csb.border_width_right = 2
		csb.border_width_top = 2
		csb.border_width_bottom = 2
		csb.border_color = GOLD_DEEP
		chip.add_theme_stylebox_override("normal", csb)
		var chov := csb.duplicate() as StyleBoxFlat
		chov.bg_color = Color("FFF4D8")
		chip.add_theme_stylebox_override("hover", chov)
		var cprs := csb.duplicate() as StyleBoxFlat
		cprs.bg_color = Color("F6E7C2")
		chip.add_theme_stylebox_override("pressed", cprs)

		chip.pressed.connect(_on_related_pressed.bind(rid))
		flow.add_child(chip)
	return strip

func _on_related_pressed(term_id: String) -> void:
	AudioManager.sfx("select")
	# A related term is in the glossary, so show all of it: the chip is a jump,
	# not a filter.
	_tab = TAB_AZ
	if _search_field != null and is_instance_valid(_search_field):
		_search_field.text = ""
	_selected = term_id
	_apply_filter()

# ------------------------------------------------------------------ navigation

## Steps through the VISIBLE list, so paging follows what is on screen. Wrapping
## at both ends is deliberate for a browser: a learner reading terms should not
## hit a dead control.
func _step(delta: int) -> void:
	if _visible.size() <= 1:
		return
	AudioManager.sfx("click")
	var i: int = _index_of(_selected)
	if i < 0:
		i = 0
	else:
		i = posmod(i + delta, _visible.size())
	_selected = str(_visible[i].get("id", ""))
	_render_list()
	_render_detail()
	_sync_nav()
	_sync_footer()

func _index_of(term_id: String) -> int:
	for i in _visible.size():
		if str(_visible[i].get("id", "")) == term_id:
			return i
	return -1

func _sync_tabs() -> void:
	for b in _tabs:
		if not is_instance_valid(b):
			continue
		var active: bool = int(b.get_meta("tab", TAB_AZ)) == _tab
		b.add_theme_stylebox_override("normal", _tab_style(active, _k()))
		b.add_theme_stylebox_override("hover", _tab_style(active, _k(), true))
		b.add_theme_stylebox_override("pressed", _tab_style(active, _k()))
		var label := b.get_node_or_null("TabLabel") as Label
		if label != null:
			label.add_theme_color_override("font_color", CREAM if active else NAVY)

func _sync_nav() -> void:
	var has: bool = _visible.size() > 1
	if _prev_btn != null and is_instance_valid(_prev_btn):
		_prev_btn.disabled = not has
	if _next_btn != null and is_instance_valid(_next_btn):
		_next_btn.disabled = not has

func _sync_footer() -> void:
	if _counter_label == null or not is_instance_valid(_counter_label):
		return
	if _visible.is_empty():
		_counter_label.text = ""
		return
	var i: int = _index_of(_selected)
	_counter_label.text = Localization.tf("term_x_of_y", [
		(i if i >= 0 else 0) + 1, _visible.size()])

# ------------------------------------------------------------------- controls

## A 44+ px cream plate carrying one drawn pictogram, matching AdventureHud's
## icon plates. Used for Help, which has no Lucide file in the vendored set.
func _glyph_plate(kind: String, tooltip: String, k: float, cb: Callable) -> Button:
	var b := Button.new()
	var side: float = maxf(44.0, 52.0 * k)
	b.custom_minimum_size = Vector2(side, side)
	b.tooltip_text = tooltip
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_stylebox_override("normal",
		AdventureHud.plate_style(AdventureHud.PARCHMENT, AdventureHud.GOLD_DEEP, k))
	b.add_theme_stylebox_override("hover",
		AdventureHud.plate_style(Color("FFF8E6"), AdventureHud.GOLD_DEEP, k))
	b.add_theme_stylebox_override("pressed",
		AdventureHud.plate_style(AdventureHud.PARCHMENT_DEEP,
			AdventureHud.GOLD_DEEP, k, true))
	b.add_theme_stylebox_override("focus",
		AdventureHud.plate_style(Color("FFF8E6"), AdventureHud.BLUE, k))

	var art := AdventureHud.PlateArt.new()
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.k = k
	b.add_child(art)

	var glyph := _glyph(kind, side * 0.52, AdventureHud.NAVY, maxf(1.5, 2.0 * k))
	glyph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glyph.offset_left = side * 0.24
	glyph.offset_right = -side * 0.24
	glyph.offset_top = side * 0.24
	glyph.offset_bottom = -side * 0.24
	b.add_child(glyph)

	Motion.make_interactive(b, 0.97, 1.025)
	b.pressed.connect(cb)
	return b

func _glyph(kind: String, side: float, color: Color, stroke: float) -> Control:
	var g := AdventurePanel.Glyph.new()
	g.kind = kind
	g.color = color
	g.stroke = stroke
	g.custom_minimum_size = Vector2(side, side)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g

## Cream / blue / gold action plate for Previous and Next.
func _paint_action(b: Button, bg: Color, fg: Color, k: float) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(8.0, 11.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD_DEEP if bg == ROYAL else GOLD
	sb.content_margin_left = int(maxf(8.0, 12.0 * k))
	sb.content_margin_right = int(maxf(8.0, 12.0 * k))
	b.add_theme_stylebox_override("normal", sb)
	var h := sb.duplicate() as StyleBoxFlat
	h.bg_color = bg.lightened(0.10)
	b.add_theme_stylebox_override("hover", h)
	var p := sb.duplicate() as StyleBoxFlat
	p.bg_color = bg.darkened(0.10)
	b.add_theme_stylebox_override("pressed", p)
	var d := sb.duplicate() as StyleBoxFlat
	d.bg_color = Color("E8DDC2")
	d.border_color = Color("D8C79E")
	b.add_theme_stylebox_override("disabled", d)
	for st in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(st, fg)
	b.add_theme_color_override("font_disabled_color", Color("9C8F6E"))
