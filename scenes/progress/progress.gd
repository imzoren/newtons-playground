extends Control

## PROGRESS & BADGES - the learner's own chapter of the adventure world.
##
## The screen is composed from the same pieces as the Learning Hub, Select Laws,
## Session Select and Settings: the shared `LearningHubWorld` backdrop, the
## floating `AdventureHud` plates (BACK, parchment banner, XP pill, Settings
## gear) and two `AdventurePanel` parchment boards.
##
##   LEFT  "MY PROGRESS" - total points, the three laws with their own
##         illustration / percentage / bar / state, the actual next-law unlock
##         requirement, and the learner's level with its next XP threshold.
##   RIGHT "MY BADGES" - the real earned count, the six real badges as large
##         gold (earned) or silver (locked) tiles, and a decorative trophy
##         showcase that moves below the grid when the frame cannot hold it
##         beside.
##   FOOTER - the existing Discussion-gated assessment shortcut and the door to
##         the full badge board, as large game-style plates.
##
## ## What this screen may and may not do
##
## It is a READ-ONLY summary. Every number comes from `GameState` / `ContentDB`:
## `total_xp`, `law_progress`, `completed_laws`, `completed_sessions`,
## `unlocked_badges`, `LEVELS`. Nothing here adds XP, unlocks a badge, changes a
## threshold or invents a reward. The two footer actions keep their existing
## behaviour: the assessment plate obeys the Discussion gate, and the badge
## plate opens `badges.tscn`, whose Back returns here.

const CREAM := Color("FDF4DE")
const PAPER := Color("FFFDF6")
const GOLD := Color("E0A93B")
const GOLD_DEEP := Color("B97C15")
const NAVY := Color("12355B")
const ROYAL := Color("1D5FA8")
const ROYAL_DEEP := Color("11406F")
const GREEN := Color("2E8B57")
const GREEN_BOARD := Color("E9F7E2")
const CYAN := Color("35C6DD")
const CYAN_DEEP := Color("147A93")
const SILVER := Color("9FB0C2")
const SILVER_DEEP := Color("6E8093")
const SILVER_BOARD := Color("F0F4F8")
const SKY_INSET := Color("E8F6FB")
const AMBER := Color("C97A11")

var _world: LearningHubWorld

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	Localization.language_changed.connect(_on_language_changed)
	_build()

func _process(delta: float) -> void:
	if _world != null and is_instance_valid(_world):
		_world.advance_time(delta)

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

func _on_language_changed(_lang: String) -> void:
	# The language is a live setting, not a restart. Rebuild in place; the
	# learner keeps whatever they were looking at because this screen has no
	# selection state of its own.
	_rebuild_language.call_deferred()

func _rebuild_language() -> void:
	if not is_inside_tree():
		return
	_build()

# ------------------------------------------------------------------- layout

func _build() -> void:
	var sz: Vector2 = get_viewport_rect().size
	var k: float = _k()

	# Rebuilding for a language change must not stack a second copy of the
	# screen on top of the first.
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_world = null

	# ---- the world -------------------------------------------------------
	_world = LearningHubWorld.new()
	_world.k = k
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)

	# The air around the page. On a short frame it tightens rather than
	# shrinking the type or the touch targets.
	var pad_x: int = int(maxf(8.0, 14.0 * k))
	var pad_y: int = int(maxf(4.0, 16.0 * k)) if sz.y >= 420.0 \
		else int(maxf(3.0, 6.0 * k))

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", pad_x)
	margin.add_theme_constant_override("margin_right", pad_x)
	margin.add_theme_constant_override("margin_top", pad_y)
	margin.add_theme_constant_override("margin_bottom", pad_y)
	add_child(margin)

	var col := VBoxContainer.new()
	col.name = "ProgressPage"
	col.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	margin.add_child(col)

	col.add_child(_header(k))

	# The two boards live in a scroll container. On a 720p frame the body's
	# minimum height is the whole free area, so the panels fill it and no
	# scrollbar appears. On a short phone frame the same body simply grows and
	# scrolls BETWEEN the fixed header and the fixed actions, so no control is
	# ever clipped or pushed off screen.
	var sc := ScrollContainer.new()
	sc.name = "ProgressScroll"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.follow_focus = true
	col.add_child(sc)

	var body := HBoxContainer.new()
	body.name = "ProgressBody"
	body.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.custom_minimum_size = Vector2(0.0, _body_min_h(k, sz))
	sc.add_child(body)

	var left := _progress_panel(k)
	var right := _badges_panel(k)
	body.add_child(left)
	body.add_child(right)

	col.add_child(_footer(k))

	# Subtle entrance, staggered left then right. `card_enter` is a no-op when
	# the learner has turned animation off.
	Motion.card_enter(left, 0.02)
	Motion.card_enter(right, 0.08)

## The free height between the floating header and the action bar. Used as the
## body's minimum so the two boards fill a tall frame, while a short frame is
## allowed to grow past it and scroll.
func _body_min_h(k: float, sz: Vector2) -> float:
	var pad_y: float = float(int(maxf(4.0, 16.0 * k))) if sz.y >= 420.0 \
		else float(int(maxf(3.0, 6.0 * k)))
	var header_h: float = maxf(66.0, 82.0 * k)
	var footer_h: float = maxf(44.0, 52.0 * k)
	var sep: float = float(int(maxf(6.0, 9.0 * k)))
	return maxf(0.0, sz.y - pad_y * 2.0 - header_h - footer_h - sep * 2.0)

# ------------------------------------------------------------------- header

## The floating HUD: BACK, the parchment title board with its trophy and
## subtitle, the real XP pill, the learner's avatar/name, and Settings.
func _header(k: float) -> Control:
	var row := HBoxContainer.new()
	row.name = "ProgressHeader"
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var back: Button = AdventureHud.back_plate(k)
	back.set_meta("goto", "back")
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		Router.go_back("slide"))
	row.add_child(back)

	var banner: Control = AdventureHud.banner(Localization.t("progress_badges"),
		Localization.t("app_name"), k, "trophy",
		Localization.t("progress_journey"))
	banner.custom_minimum_size = Vector2(0, maxf(66.0, 82.0 * k))
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(banner)

	var xp: Control = AdventureHud.xp_pill(k)
	xp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(xp)

	# The reference puts the learner beside their XP. On a 568 px phone there
	# is not room for a name plate that is still readable, so the XP and the
	# gear win and the name is omitted rather than clipped.
	if get_viewport_rect().size.x >= 720.0:
		var chip := _identity_chip(k)
		if chip != null:
			chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(chip)

	var gear: Button = AdventureHud.icon_plate(
		"res://assets/icons/lucide/settings.svg", Localization.t("settings"), k)
	gear.set_meta("goto", "settings")
	gear.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide"))
	row.add_child(gear)
	return row

## A small cream/gold plate carrying the saved avatar and the learner's actual
## name, or null when there is no profile. The name is a real Label with an
## ellipsis overrun, so a long name shortens instead of pushing the header.
func _identity_chip(k: float) -> Control:
	if not GameState.has_profile \
			or GameState.student_name.strip_edges().is_empty():
		return null
	var chip := PanelContainer.new()
	chip.name = "IdentityChip"
	chip.tooltip_text = GameState.student_name
	chip.custom_minimum_size = Vector2(
		clampf(get_viewport_rect().size.x * 0.19, 150.0, 260.0),
		maxf(40.0, 46.0 * k))

	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(ThemeFactory.radius("pill"))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = AdventureHud.GOLD_DEEP
	sb.content_margin_left = int(maxf(4.0, 6.0 * k))
	sb.content_margin_right = int(maxf(6.0, 9.0 * k))
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	ThemeFactory.apply_shadow(sb, "raised", 0.12)
	chip.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	chip.add_child(row)

	var side: float = maxf(24.0, 30.0 * k)
	var avatar := TextureRect.new()
	avatar.custom_minimum_size = Vector2(side, side)
	avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	avatar.texture = ProfileStore.avatar_texture(GameState.student_avatar)
	avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	avatar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(avatar)

	var name_label := UIKit.label(GameState.student_name,
		maxi(9, int(round(12.0 * k))), AdventureHud.NAVY, &"bold")
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(name_label)
	return chip

# ---------------------------------------------------------------- my progress

func _progress_panel(k: float) -> Control:
	var p := AdventurePanel.make(Localization.t("my_progress"), "star", k)
	p.name = "ProgressPanel"
	p.custom_minimum_size = Vector2(_left_panel_w(k), 0)
	p.size_flags_horizontal = Control.SIZE_FILL
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	p.add_child(vb)

	vb.add_child(_points_hero(k))
	vb.add_child(_divider())
	vb.add_child(_section_label(Localization.t("law_progress"), k))

	for law in ContentDB.LAWS:
		vb.add_child(_law_row(law, k))

	vb.add_child(_unlock_box(k))

	# The level plate sits at the foot of the board on a tall frame; the
	# spacer collapses on a short one, so nothing is pushed out.
	var grow := Control.new()
	grow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(grow)
	vb.add_child(_level_box(k))
	return p

func _left_panel_w(k: float) -> float:
	var w: float = get_viewport_rect().size.x
	return clampf(w * 0.36, 200.0, 470.0)

## Total points: a gold medal and the real stored XP, as in the reference.
func _points_hero(k: float) -> Control:
	var box := _support_box(SKY_INSET, Color("8FD3E8"), k)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	box.add_child(row)

	var medal := MedalArt.new()
	medal.custom_minimum_size = Vector2(maxf(42.0, 56.0 * k),
		maxf(42.0, 56.0 * k))
	medal.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(medal)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 0)
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(vb)

	var value := UIKit.label(str(GameState.total_xp),
		maxi(26, int(round(40.0 * k))), NAVY, &"black")
	value.name = "TotalPointsValue"
	vb.add_child(value)

	var cap := UIKit.label(Localization.t("total_points"),
		maxi(9, int(round(11.0 * k))), Color("3C6B7A"), &"bold")
	cap.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(cap)
	return box

## One law: its own Select Laws illustration, the law name, its state, the
## actual completion percentage and the real bar.
func _law_row(law: Dictionary, k: float) -> Control:
	var law_id := str(law.get("id", ""))
	var completed: bool = law_id in GameState.completed_laws
	var unlocked: bool = GameState.is_law_unlocked(law_id)
	var locked: bool = not unlocked and not completed
	var frac: float = GameState.law_progress(law_id)

	var edge: Color = GREEN if completed else (SILVER if locked else GOLD)
	var card := _support_box(PAPER, edge, k)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(3.0, 4.0 * k)))
	card.add_child(vb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(5.0, 8.0 * k)))
	vb.add_child(row)

	var side: float = maxf(38.0, 46.0 * k)
	var art := LawPhysicsArt.new()
	art.kind = law_id
	art.dim = locked
	art.k = k
	art.custom_minimum_size = Vector2(side, side)
	art.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(art)

	var text := VBoxContainer.new()
	text.add_theme_constant_override("separation", 0)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(text)

	var title := UIKit.label("%s %s" % [str(law.get("number", "")),
		Localization.t("law_word")],
		maxi(9, int(round(12.0 * k))),
		Color("5E6E80") if locked else NAVY, &"bold")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD
	text.add_child(title)

	var state_text: String = Localization.t("state_completed") if completed \
		else (Localization.t("state_locked") if locked \
			else Localization.t("in_progress"))
	var state_color: Color = GREEN if completed \
		else (SILVER_DEEP if locked else AMBER)
	var state := UIKit.label(state_text, maxi(8, int(round(9.0 * k))),
		state_color, &"bold")
	state.autowrap_mode = TextServer.AUTOWRAP_WORD
	text.add_child(state)

	var pct := UIKit.label("%d%%" % int(round(frac * 100.0)),
		maxi(10, int(round(14.0 * k))),
		Color("5E6E80") if locked else NAVY, &"black")
	pct.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(pct)

	var fill: Color = GREEN if completed else (SILVER if locked else CYAN)
	vb.add_child(_progress_bar(frac, fill, k))
	return card

## A plain `Control` track with a coloured fill.
##
## The track is NOT a PanelContainer: a PanelContainer fits every child to the
## full content rect, which stretched the fill to 100% regardless of the real
## value. A plain Control does no child fitting, so the fill's own minimum width
## is what decides how much of the track is filled.
func _progress_bar(value: float, fill: Color, k: float) -> Control:
	var v: float = clampf(value, 0.0, 1.0)
	var height: float = maxf(8.0, 10.0 * k)
	var radius: int = maxi(3, int(6 * k))

	var track := Control.new()
	track.custom_minimum_size = Vector2(0, height)
	track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("C6D6E6")
	sb.set_corner_radius_all(radius)
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.border_color = Color(0.10, 0.24, 0.38, 0.24)
	track.draw.connect(func() -> void:
		track.draw_style_box(sb, Rect2(Vector2.ZERO, track.size)))

	var inner := Panel.new()
	var isb := StyleBoxFlat.new()
	isb.bg_color = fill
	isb.set_corner_radius_all(radius)
	inner.add_theme_stylebox_override("panel", isb)
	inner.custom_minimum_size = Vector2(0, height)
	inner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_child(inner)

	var apply := func() -> void:
		inner.custom_minimum_size = Vector2(track.size.x * v, height)
	track.resized.connect(apply)
	apply.call()
	return track

## The actual next-law requirement, with the learner's real session count.
func _unlock_box(k: float) -> Control:
	var next_law: String = GameState.next_locked_law()
	var all_open: bool = next_law.is_empty()
	var box := _support_box(Color("FFF6E0") if not all_open else GREEN_BOARD,
		GOLD if not all_open else Color("8CC084"), k)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	box.add_child(row)

	var glyph := AdventurePanel.Glyph.new()
	glyph.kind = "target" if not all_open else "check"
	glyph.color = GOLD_DEEP if not all_open else GREEN
	glyph.stroke = maxf(1.4, 2.0 * k)
	glyph.custom_minimum_size = Vector2(maxf(20.0, 24.0 * k),
		maxf(20.0, 24.0 * k))
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(glyph)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 1)
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(vb)

	if all_open:
		var done := UIKit.label(Localization.t("unlock_all_open"),
			maxi(9, int(round(10.0 * k))), GREEN, &"bold")
		done.autowrap_mode = TextServer.AUTOWRAP_WORD
		vb.add_child(done)
		return box

	var head := UIKit.label(Localization.t("next_unlock"),
		maxi(8, int(round(9.0 * k))), Color("8A5A00"), &"bold")
	head.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(head)

	var text: String = Localization.t("unlock_rule")
	var done_sessions: int = 0
	var total_sessions: int = 0
	var prev_i: int = GameState.LAW_ORDER.find(next_law)
	if prev_i > 0:
		var prev_law: String = str(GameState.LAW_ORDER[prev_i - 1])
		var required: Array = ContentDB.required_sessions_for_law(prev_law)
		total_sessions = required.size()
		for s in required:
			if GameState.is_session_complete(int(s)):
				done_sessions += 1
		# Three arguments: the law's total, how many are done, and the total.
		text = Localization.tf3("unlock_needs_sessions", total_sessions,
			done_sessions, total_sessions)

	var msg := UIKit.label(text, maxi(9, int(round(10.0 * k))), NAVY, &"regular")
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(msg)

	if total_sessions > 0:
		vb.add_child(_progress_bar(float(done_sessions) / float(total_sessions),
			GOLD, k))
	return box

## The learner's real level and the real XP threshold of the next one.
func _level_box(k: float) -> Control:
	var level: Dictionary = ContentDB.level_for_xp(GameState.total_xp)
	var next: Dictionary = ContentDB.next_level(GameState.total_xp)
	var level_no: int = int(level.get("level", 1))
	var next_no: int = int(next.get("level", level_no))
	var at_max: bool = next_no <= level_no

	var box := _support_box(Color("EAF3FC"), Color("8FB6DC"), k)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	box.add_child(row)

	var glyph := AdventurePanel.Glyph.new()
	glyph.kind = "cap"
	glyph.color = ROYAL
	glyph.stroke = maxf(1.4, 2.0 * k)
	glyph.custom_minimum_size = Vector2(maxf(20.0, 24.0 * k),
		maxf(20.0, 24.0 * k))
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(glyph)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 1)
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(vb)

	var head := UIKit.label("%s %d · %s" % [Localization.t("level"), level_no,
		ContentDB.level_title(level_no)],
		maxi(9, int(round(11.0 * k))), NAVY, &"bold")
	head.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(head)

	var line: String = Localization.t("level_max") if at_max \
		else Localization.tf3("level_next_line", next_no,
			ContentDB.level_title(next_no), int(next.get("xp", 0)))
	var hint := UIKit.label(line, maxi(8, int(round(9.0 * k))),
		Color("3C5A78"), &"regular")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(hint)

	var frac: float = 1.0
	if not at_max:
		var span: float = float(int(next.get("xp", 0)) - int(level.get("xp", 0)))
		if span > 0.0:
			frac = clampf((float(GameState.total_xp)
				- float(level.get("xp", 0))) / span, 0.0, 1.0)
	vb.add_child(_progress_bar(frac, GREEN if at_max else ROYAL, k))
	return box

# ------------------------------------------------------------------- badges

func _badges_panel(k: float) -> Control:
	var p := AdventurePanel.make(Localization.t("my_badges"), "trophy", k)
	p.name = "BadgesPanel"
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	p.add_child(vb)

	vb.add_child(_badges_head(k))

	var row := HBoxContainer.new()
	row.name = "BadgeShowcase"
	row.add_theme_constant_override("separation", int(maxf(8.0, 10.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(row)

	row.add_child(_badge_grid(k))

	if _trophy_beside(k):
		var trophy := _trophy_card(k, false)
		trophy.size_flags_vertical = Control.SIZE_EXPAND_FILL
		row.add_child(trophy)
	else:
		# Too narrow for a side-by-side showcase: the trophy moves BELOW the
		# grid, never over it.
		vb.add_child(_trophy_card(k, true))
	return p

func _badges_head(k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(5.0, 7.0 * k)))

	var star := AdventureHud.StarGlyph.new()
	star.custom_minimum_size = Vector2(maxf(13.0, 16.0 * k),
		maxf(13.0, 16.0 * k))
	star.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(star)

	var earned: int = 0
	for b in ContentDB.BADGES:
		if str(b.get("id", "")) in GameState.unlocked_badges:
			earned += 1

	var label := UIKit.label(Localization.tf2("badges_earned", earned,
		ContentDB.BADGES.size()), maxi(10, int(round(12.0 * k))), NAVY, &"bold")
	label.name = "BadgesEarnedCount"
	row.add_child(label)

	var grow := Control.new()
	grow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(grow)
	return row

func _badge_grid(k: float) -> GridContainer:
	var grid := GridContainer.new()
	grid.name = "BadgeGrid"
	grid.columns = _badge_columns(k)
	var gap: int = int(maxf(6.0, 9.0 * k))
	grid.add_theme_constant_override("h_separation", gap)
	grid.add_theme_constant_override("v_separation", gap)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.size_flags_vertical = Control.SIZE_EXPAND_FILL

	for i in ContentDB.BADGES.size():
		var badge: Dictionary = ContentDB.BADGES[i]
		var unlocked: bool = str(badge.get("id", "")) in GameState.unlocked_badges
		var tile := _badge_tile(badge, unlocked, k)
		grid.add_child(tile)
		Motion.card_enter(tile, 0.06 + float(i) * 0.035)
	return grid

## Three columns when the available width can hold three readable tiles, two
## when it cannot. The six badges therefore stay two rows on a landscape frame
## and three rows only on the narrowest phone frame.
func _badge_columns(k: float) -> int:
	var avail: float = _right_inner_est(k)
	if _trophy_beside(k):
		avail -= _trophy_w(k) + float(int(maxf(8.0, 10.0 * k)))
	var tile: float = maxf(92.0, 104.0 * k)
	var gap: float = float(int(maxf(8.0, 10.0 * k)))
	if avail >= tile * 3.0 + gap * 2.0:
		return 3
	return 2

func _right_inner_est(k: float) -> float:
	var w: float = get_viewport_rect().size.x
	var pad_x: float = float(int(maxf(8.0, 14.0 * k)))
	var gap: float = float(int(maxf(8.0, 12.0 * k)))
	var right: float = w - pad_x * 2.0 - gap - _left_panel_w(k)
	var inset: float = float(int(maxf(12.0, 17.0 * k))) + 3.0
	return maxf(0.0, right - inset * 2.0)

func _trophy_beside(k: float) -> bool:
	return get_viewport_rect().size.x >= 1180.0 and _right_inner_est(k) >= 600.0

func _trophy_w(k: float) -> float:
	return clampf(get_viewport_rect().size.x * 0.16, 180.0, 260.0)

func _badge_tile(badge: Dictionary, unlocked: bool, k: float) -> Control:
	var holder := PanelContainer.new()
	holder.name = "BadgeTile_%s" % str(badge.get("id", ""))
	holder.tooltip_text = ContentDB.badge_desc(badge)
	holder.custom_minimum_size = Vector2(maxf(92.0, 104.0 * k),
		maxf(112.0, 132.0 * k))
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	holder.mouse_filter = Control.MOUSE_FILTER_PASS

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("FFF6DC") if unlocked else SILVER_BOARD
	sb.set_corner_radius_all(int(maxf(10.0, 13.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = GOLD if unlocked else Color("B9C6D4")
	sb.content_margin_left = int(maxf(5.0, 8.0 * k))
	sb.content_margin_right = int(maxf(5.0, 8.0 * k))
	sb.content_margin_top = int(maxf(6.0, 9.0 * k))
	sb.content_margin_bottom = int(maxf(6.0, 9.0 * k))
	ThemeFactory.apply_shadow(sb, "raised" if unlocked else "none", 0.12)
	holder.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	holder.add_child(vb)

	var d: float = maxf(42.0, 54.0 * k)
	var disc := Control.new()
	disc.custom_minimum_size = Vector2(d, d)
	disc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.set_script(preload("res://scripts/ui/badge_disc.gd"))
	disc.set("kind", str(badge.get("icon", "star")))
	disc.set("unlocked", unlocked)
	vb.add_child(disc)

	var name_label := UIKit.label(ContentDB.badge_title(badge),
		maxi(9, int(round(11.0 * k))),
		Color("5E6E80") if not unlocked else NAVY, &"bold")
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(name_label)

	if unlocked:
		# The XP shown is the badge's own reward from ContentDB, not a value
		# invented here. A badge with no reward would simply show no line.
		var xp: int = int(badge.get("xp", 0))
		if xp > 0:
			var reward := UIKit.label("+%d XP" % xp,
				maxi(9, int(round(10.0 * k))), Color("A5650A"), &"bold")
			reward.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			vb.add_child(reward)
	else:
		var lock_row := HBoxContainer.new()
		lock_row.alignment = BoxContainer.ALIGNMENT_CENTER
		lock_row.add_theme_constant_override("separation", 3)
		vb.add_child(lock_row)

		var lock := Control.new()
		lock.custom_minimum_size = Vector2(maxf(12.0, 14.0 * k),
			maxf(12.0, 14.0 * k))
		lock.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lock.set_script(preload("res://scripts/ui/lock_icon.gd"))
		lock_row.add_child(lock)

		var locked_label := UIKit.label(Localization.t("locked"),
			maxi(8, int(round(9.0 * k))), Color("5E6E80"), &"bold")
		locked_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lock_row.add_child(locked_label)

	# A tile on this showcase opens the same SEE BADGE board the badge board
	# does, so a badge is never a dead surface. The button is transparent at
	# rest and adds nothing to the tile's minimum size: it sits inside the
	# panel's own content rect.
	var hit := Button.new()
	hit.name = "SeeBadgeButton"
	hit.text = ""
	hit.set_anchors_preset(Control.PRESET_FULL_RECT)
	hit.focus_mode = Control.FOCUS_ALL
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	hit.tooltip_text = "%s - %s" % [ContentDB.badge_title(badge),
		Localization.t("see_badge")]
	hit.add_theme_stylebox_override("normal",
		_tile_touch(Color(0, 0, 0, 0), k))
	hit.add_theme_stylebox_override("hover",
		_tile_touch(Color(1, 1, 1, 0.30), k))
	hit.add_theme_stylebox_override("pressed",
		_tile_touch(Color(GOLD, 0.24), k))
	hit.add_theme_stylebox_override("focus",
		_tile_touch(Color(1, 1, 1, 0.16), k,
			ThemeFactory.COLORS["blue_500"]))
	hit.pressed.connect(func() -> void:
		AudioManager.sfx("select")
		Router.show_popup(Popups.badge_detail(badge, unlocked)))
	holder.add_child(hit)
	return holder


## The transparent overlay a badge tile shows while it is hovered, pressed or
## focused. Shared by every tile on the showcase.
func _tile_touch(fill: Color, k: float,
		edge: Color = Color(0, 0, 0, 0)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(int(maxf(10.0, 13.0 * k)))
	var w: int = 3 if edge.a > 0.0 else 0
	sb.border_width_left = w
	sb.border_width_right = w
	sb.border_width_top = w
	sb.border_width_bottom = w
	sb.border_color = edge
	return sb

## The decorative showcase: trophy, books, greenery and one motivational line.
## It is presentation only - it reads no game state and never covers a tile.
func _trophy_card(k: float, compact: bool) -> Control:
	var card := PanelContainer.new()
	card.name = "TrophyShowcase"
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("EAF7F1")
	sb.set_corner_radius_all(int(maxf(10.0, 14.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = GOLD
	sb.content_margin_left = int(maxf(5.0, 8.0 * k))
	sb.content_margin_right = int(maxf(5.0, 8.0 * k))
	sb.content_margin_top = int(maxf(4.0, 7.0 * k))
	sb.content_margin_bottom = int(maxf(4.0, 7.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.10)
	card.add_theme_stylebox_override("panel", sb)

	if compact:
		card.custom_minimum_size = Vector2(0, maxf(70.0, 86.0 * k))
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
		card.add_child(row)

		var art := TrophyArt.new()
		art.custom_minimum_size = Vector2(maxf(54.0, 64.0 * k),
			maxf(54.0, 64.0 * k))
		art.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(art)

		var msg := UIKit.label(Localization.t("badge_motivation"),
			maxi(9, int(round(10.0 * k))), Color("1C5A4A"), &"bold")
		msg.autowrap_mode = TextServer.AUTOWRAP_WORD
		msg.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		msg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(msg)
		return card

	card.custom_minimum_size = Vector2(_trophy_w(k), maxf(180.0, 220.0 * k))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))
	card.add_child(vb)

	var art := TrophyArt.new()
	art.custom_minimum_size = Vector2(0, maxf(100.0, 120.0 * k))
	art.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(art)

	# The line sits on its own cream strip. The trophy art draws hills right to
	# the bottom of its box, and green type over green hills is unreadable - the
	# strip is what makes the sentence legible at every height.
	var strip := _support_box(Color("FFF6DC"), GOLD, k)
	var msg := UIKit.label(Localization.t("badge_motivation"),
		maxi(9, int(round(10.0 * k))), Color("1C5A4A"), &"bold")
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD
	strip.add_child(msg)
	vb.add_child(strip)
	return card

# ------------------------------------------------------------------- footer

## The two existing actions, as large game plates. The left plate keeps the
## assessment's Discussion gate exactly as it was; the right plate keeps the
## route to the full badge board.
func _footer(k: float) -> Control:
	var row := HBoxContainer.new()
	row.name = "ProgressActions"
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var lead := Control.new()
	lead.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lead.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(lead)

	var lock_session: int = GameState.resolve_session()
	var lock_reason: String = GameState.activity_lock_reason(
		lock_session, ContentDB.ACTIVITY_QUIZ)
	var locked: bool = not lock_reason.is_empty()
	var discussion_label: String = Localization.t("start_assessment")
	if locked:
		discussion_label = Localization.t("discussion_locked_short") \
			if lock_reason == GameState.LOCK_REASON_DISCUSSION \
			else Localization.t("locked")

	var discussion := _action_plate(discussion_label, "bulb", "cyan", k)
	discussion.name = "AssessmentPlate"
	discussion.set_meta("goto", "start_assessment")
	if locked:
		discussion.disabled = true
		discussion.modulate.a = 1.0
		discussion.tooltip_text = RefKit.activity_lock_message(lock_reason)
		discussion.set_meta("locked", true)
		discussion.set_meta("lock_reason", lock_reason)
	else:
		discussion.pressed.connect(func() -> void:
			AudioManager.sfx("select")
			var law_id: String = GameState.resolve_law()
			var session_no: int = GameState.resolve_session()
			Router.goto("res://scenes/quiz/quiz.tscn?law=%s&session=%d"
				% [law_id, session_no], "scale"))
	row.add_child(discussion)

	var view := _action_plate(Localization.t("view_all_badges"), "trophy",
		"royal", k)
	view.name = "AllBadgesPlate"
	view.set_meta("goto", "badges")
	view.pressed.connect(func() -> void:
		AudioManager.sfx("select")
		Router.goto("res://scenes/badges/badges.tscn", "slide"))
	row.add_child(view)
	return row

## One large footer plate. `tone` is "cyan" (the assessment action) or "royal"
## (the badge board).
func _action_plate(text: String, glyph_kind: String, tone: String,
		k: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(maxf(150.0, 190.0 * k),
		maxf(44.0, 52.0 * k))
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = false
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", ThemeFactory.font(&"black"))
	TextScale.apply_to(b, "button", maxi(10, int(round(15.0 * k))))

	var cyan: bool = tone == "cyan"
	var fg: Color = NAVY if cyan else Color("FFF6D6")
	for st in ["font_color", "font_hover_color", "font_pressed_color",
			"font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, fg)
	b.add_theme_color_override("font_disabled_color",
		Color("46636F") if cyan else Color("E8EEF5"))

	b.add_theme_stylebox_override("normal", _action_style(cyan, k, 0.0))
	b.add_theme_stylebox_override("hover", _action_style(cyan, k, 0.08))
	b.add_theme_stylebox_override("pressed", _action_style(cyan, k, -0.10))
	var focus := _action_style(cyan, k, 0.0)
	focus.border_color = CYAN_DEEP if cyan else Color("FFFFFF")
	b.add_theme_stylebox_override("focus", focus)
	var disabled := _action_style(cyan, k, 0.0)
	disabled.bg_color = Color("A9DCE8") if cyan else Color("9FB0C2")
	disabled.border_color = Color("7FB6C4") if cyan else Color("7D8FA3")
	b.add_theme_stylebox_override("disabled", disabled)

	var g := AdventurePanel.Glyph.new()
	g.kind = glyph_kind
	g.color = fg
	g.stroke = maxf(1.5, 2.0 * k)
	g.anchor_left = 0.0
	g.anchor_right = 0.0
	g.anchor_top = 0.5
	g.anchor_bottom = 0.5
	var side: float = maxf(15.0, 19.0 * k)
	g.offset_left = maxf(11.0, 15.0 * k)
	g.offset_right = g.offset_left + side
	g.offset_top = -side * 0.5
	g.offset_bottom = side * 0.5
	b.add_child(g)

	# The plate is never narrower than its own label at the current text size.
	var f: Font = b.get_theme_font("font")
	var fs: int = b.get_theme_font_size("font_size")
	if f != null and fs > 0:
		var tw: float = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			fs).x
		b.custom_minimum_size.x = maxf(b.custom_minimum_size.x,
			ceilf(tw) + side + maxf(28.0, 36.0 * k) + 14.0)
	Motion.make_interactive(b, 0.97, 1.02)
	return b

func _action_style(cyan: bool, k: float, lighten: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var bg: Color = CYAN if cyan else ROYAL
	if lighten > 0.0:
		bg = bg.lightened(lighten)
	elif lighten < 0.0:
		bg = bg.darkened(-lighten)
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(14.0, 20.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 3
	sb.border_color = CYAN_DEEP if cyan else GOLD
	sb.content_margin_left = int(maxf(30.0, 38.0 * k))
	sb.content_margin_right = int(maxf(10.0, 14.0 * k))
	sb.content_margin_top = int(maxf(4.0, 6.0 * k))
	sb.content_margin_bottom = int(maxf(4.0, 6.0 * k))
	ThemeFactory.apply_shadow(sb, "raised", 0.16)
	return sb

# ------------------------------------------------------------------ helpers

## A small rounded support card used inside the progress board.
func _support_box(bg: Color, edge: Color, k: float) -> PanelContainer:
	var box := PanelContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(int(maxf(8.0, 11.0 * k)))
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	sb.border_color = edge
	sb.content_margin_left = int(maxf(6.0, 9.0 * k))
	sb.content_margin_right = int(maxf(6.0, 9.0 * k))
	sb.content_margin_top = int(maxf(3.0, 5.0 * k))
	sb.content_margin_bottom = int(maxf(3.0, 5.0 * k))
	box.add_theme_stylebox_override("panel", sb)
	return box

func _divider() -> Control:
	var line := ColorRect.new()
	line.color = Color(AdventureHud.GOLD, 0.45)
	line.custom_minimum_size = Vector2(0, 2)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line

func _section_label(text: String, k: float) -> Control:
	var label := UIKit.label(text.to_upper(),
		maxi(9, int(round(11.0 * k))), Color("5A6B7E"), &"bold")
	label.name = "SectionLabel"
	return label

# --------------------------------------------------------------------- art

## A gold medal with a star face and two ribbons. Presentation only.
class MedalArt extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var d: float = minf(size.x, size.y)
		if d < 10.0:
			return
		var c: Vector2 = size * 0.5
		# Ribbons behind the disc.
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(-d * 0.30, -d * 0.34),
			c + Vector2(-d * 0.04, -d * 0.34),
			c + Vector2(-d * 0.16, d * 0.06),
			c + Vector2(-d * 0.36, d * 0.16),
		]), Color("1D5FA8"))
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(d * 0.04, -d * 0.34),
			c + Vector2(d * 0.30, -d * 0.34),
			c + Vector2(d * 0.36, d * 0.16),
			c + Vector2(d * 0.16, d * 0.06),
		]), Color("11406F"))
		# Disc.
		draw_circle(c + Vector2(0, d * 0.06), d * 0.35, Color("B97C15"))
		draw_circle(c + Vector2(0, d * 0.03), d * 0.35, Color("F3B93D"))
		draw_circle(c + Vector2(0, d * 0.03), d * 0.27, Color("FFE08A"))
		# Star face.
		var pts := PackedVector2Array()
		for i in 10:
			var a: float = -PI * 0.5 + TAU * float(i) / 10.0
			var rad: float = d * 0.17 if i % 2 == 0 else d * 0.072
			pts.append(c + Vector2(0, d * 0.03) + Vector2(cos(a), sin(a)) * rad)
		draw_colored_polygon(pts, Color("C98712"))
		# Glint.
		draw_arc(c + Vector2(0, d * 0.03), d * 0.23, PI * 1.10, PI * 1.55,
			12, Color(1, 1, 1, 0.55), maxf(1.2, d * 0.035), true)

## The decorative trophy scene: a gold cup, a stack of books, green hills,
## leaves and a few sparkles. It draws only; it is never interactive.
class TrophyArt extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		resized.connect(queue_redraw)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 30.0 or h < 30.0:
			return
		var d: float = minf(w, h)

		# Sun and rays.
		var sun := Vector2(w * 0.82, h * 0.17)
		for i in 8:
			var a: float = TAU * float(i) / 8.0
			draw_line(sun, sun + Vector2(cos(a), sin(a)) * d * 0.13,
				Color(1.0, 0.86, 0.42, 0.55), maxf(1.0, d * 0.012), true)
		draw_circle(sun, d * 0.055, Color("FFE08A"))

		# Layered green hills.
		draw_circle(Vector2(w * 0.20, h * 1.02), w * 0.50, Color("8CC084"))
		draw_circle(Vector2(w * 0.78, h * 1.06), w * 0.58, Color("5EA64E"))
		draw_circle(Vector2(w * 0.52, h * 1.12), w * 0.46, Color("3E8443"))

		# Books, bottom left.
		_book(Rect2(w * 0.06, h * 0.70, w * 0.32, h * 0.085),
			Color("2F86C8"))
		_book(Rect2(w * 0.10, h * 0.78, w * 0.36, h * 0.085),
			Color("E9695A"))
		_book(Rect2(w * 0.05, h * 0.86, w * 0.30, h * 0.080),
			Color("4CAF50"))

		# Trophy.
		var tw: float = minf(w * 0.52, h * 0.54)
		var tc := Vector2(w * 0.52, h * 0.46)
		draw_arc(tc + Vector2(-tw * 0.32, -tw * 0.18), tw * 0.20,
			PI * 0.45, PI * 1.55, 18, Color("B97C15"), maxf(1.5, tw * 0.07))
		draw_arc(tc + Vector2(tw * 0.32, -tw * 0.18), tw * 0.20,
			-PI * 0.55, PI * 0.55, 18, Color("B97C15"), maxf(1.5, tw * 0.07))

		var bowl := PackedVector2Array([
			tc + Vector2(-tw * 0.34, -tw * 0.34),
			tc + Vector2(tw * 0.34, -tw * 0.34),
			tc + Vector2(tw * 0.20, tw * 0.12),
			tc + Vector2(-tw * 0.20, tw * 0.12),
		])
		draw_colored_polygon(bowl, Color("E0A93B"))
		draw_colored_polygon(PackedVector2Array([
			tc + Vector2(-tw * 0.28, -tw * 0.30),
			tc + Vector2(-tw * 0.05, -tw * 0.30),
			tc + Vector2(-tw * 0.12, tw * 0.04),
			tc + Vector2(-tw * 0.28, tw * 0.04),
		]), Color(1.0, 0.94, 0.68, 0.55))
		draw_rect(Rect2(tc.x - tw * 0.38, tc.y - tw * 0.40,
			tw * 0.76, tw * 0.09), Color("FFE08A"))
		draw_rect(Rect2(tc.x - tw * 0.055, tc.y + tw * 0.10,
			tw * 0.11, tw * 0.20), Color("C98712"))
		draw_rect(Rect2(tc.x - tw * 0.22, tc.y + tw * 0.28,
			tw * 0.44, tw * 0.07), Color("E0A93B"))
		draw_rect(Rect2(tc.x - tw * 0.27, tc.y + tw * 0.35,
			tw * 0.54, tw * 0.08), Color("B97C15"))
		_star(tc + Vector2(0.0, -tw * 0.12), tw * 0.13, Color("FFF6D2"))

		# Greenery, bottom right.
		_leaf(Vector2(w * 0.88, h * 0.82), -1.0, d)
		_leaf(Vector2(w * 0.92, h * 0.92), 1.0, d)

		# A few celebratory sparks.
		for p in [Vector2(w * 0.24, h * 0.20), Vector2(w * 0.70, h * 0.10),
				Vector2(w * 0.90, h * 0.40)]:
			draw_circle(p, maxf(1.2, d * 0.018), Color(1, 0.90, 0.55, 0.9))

	func _book(r: Rect2, col: Color) -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = col
		sb.set_corner_radius_all(int(maxf(2.0, r.size.y * 0.25)))
		sb.border_width_left = 2
		sb.border_color = col.darkened(0.25)
		draw_style_box(sb, r)
		draw_line(Vector2(r.position.x + r.size.x * 0.16, r.position.y + 1.0),
			Vector2(r.position.x + r.size.x * 0.16, r.end.y - 1.0),
			col.lightened(0.25), maxf(1.0, r.size.y * 0.12), true)

	func _star(c: Vector2, r: float, col: Color) -> void:
		var pts := PackedVector2Array()
		for i in 10:
			var a: float = -PI * 0.5 + TAU * float(i) / 10.0
			var rad: float = r if i % 2 == 0 else r * 0.42
			pts.append(c + Vector2(cos(a), sin(a)) * rad)
		draw_colored_polygon(pts, col)

	func _leaf(c: Vector2, side: float, d: float) -> void:
		var s: float = d * 0.13
		draw_colored_polygon(PackedVector2Array([
			c, c + Vector2(side * s * 0.6, -s * 0.8),
			c + Vector2(side * s * 1.5, -s * 0.2),
			c + Vector2(side * s * 0.7, s * 0.5),
		]), Color("5EA64E"))
		draw_line(c, c + Vector2(side * s * 1.3, -s * 0.3),
			Color("2F6938"), maxf(1.0, d * 0.012), true)
