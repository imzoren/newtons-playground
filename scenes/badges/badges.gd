extends Control

## BADGES
##
## Reference composition (board screen 16, badge grid): peach body, blue
## PROGRESS & BADGES header bar, a compact grid of achievement tiles with
## gold discs when unlocked and muted discs when locked, and a DONE plate.

var _done_btn: Button

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build()

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

func _build() -> void:
	var sz: Vector2 = get_viewport_rect().size
	var k: float = _k()

	var page := RefUI.fixed_page(k)
	add_child(page[0])
	var root: VBoxContainer = page[2]
	root.add_theme_constant_override("separation", int(10 * k))

	# Compact game header: back arrow + BADGES + gear (section 10).
	root.add_child(RefUI.game_header(Localization.t("badges"), "back", k, true, true))

	var unlocked_count := 0
	for b in ContentDB.BADGES:
		if b.id in GameState.unlocked_badges:
			unlocked_count += 1

	var summary := UIKit.label(
		Localization.tf2("badges_unlocked", unlocked_count, ContentDB.BADGES.size()),
		int(13 * k), ThemeFactory.COLORS["text_dark"], &"bold")
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(summary)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)

	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", int(12 * k))
	grid.add_theme_constant_override("v_separation", int(12 * k))
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(grid)

	for i in ContentDB.BADGES.size():
		var badge: Dictionary = ContentDB.BADGES[i]
		var unlocked: bool = badge.id in GameState.unlocked_badges
		grid.add_child(_tile(badge, unlocked, k))
		if unlocked:
			Motion.badge_unlock_bounce(grid.get_child(i))

	# CLOSE returns to Progress, which opened this screen.
	_done_btn = GameButtons.secondary(Localization.t("close"), k * 0.95)
	_done_btn.custom_minimum_size = Vector2(maxf(130.0, 150.0 * k),
		maxf(44.0, 50.0 * k))
	_done_btn.anchor_left = 1.0
	_done_btn.anchor_right = 1.0
	_done_btn.anchor_top = 1.0
	_done_btn.anchor_bottom = 1.0
	_done_btn.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_done_btn.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_done_btn.offset_right = -int(24 * k)
	_done_btn.offset_left = -int(24 * k) - _done_btn.custom_minimum_size.x
	_done_btn.offset_bottom = -int(16 * k)
	_done_btn.offset_top = -int(16 * k) - _done_btn.custom_minimum_size.y
	_done_btn.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.go_back("slide"))
	add_child(_done_btn)

func _tile(badge: Dictionary, unlocked: bool, k: float) -> Control:
	var holder := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = ThemeFactory.COLORS["cream"] if unlocked \
		else ThemeFactory.COLORS["peach_200"]
	sb.set_corner_radius_all(6)
	sb.content_margin_left = int(12 * k)
	sb.content_margin_right = int(12 * k)
	sb.content_margin_top = int(14 * k)
	sb.content_margin_bottom = int(14 * k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = ThemeFactory.COLORS["peach_600"]
	holder.add_theme_stylebox_override("panel", sb)
	holder.custom_minimum_size = Vector2(maxf(120.0, 150.0 * k), maxf(120.0, 140.0 * k))

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(7 * k))
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	holder.add_child(vb)

	var d: float = maxf(38.0, 48.0 * k)
	var disc := Control.new()
	disc.custom_minimum_size = Vector2(d, d)
	disc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disc.set_script(preload("res://scripts/ui/badge_disc.gd"))
	disc.set("kind", str(badge.icon))
	disc.set("unlocked", unlocked)
	vb.add_child(disc)

	var t := UIKit.label(ContentDB.badge_title(badge), int(13 * k),
		ThemeFactory.COLORS["text_dark"] if unlocked
			else ThemeFactory.COLORS["text_muted"], &"black")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(t)

	var dsc := UIKit.label(ContentDB.badge_desc(badge), int(10 * k),
		ThemeFactory.COLORS["text_muted"], &"regular")
	dsc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dsc.autowrap_mode = TextServer.AUTOWRAP_WORD
	vb.add_child(dsc)

	# XP is what the badge PAYS, so it is only advertised once the learner has
	# earned it. A locked tile showing "+20 XP" reads as a price tag on
	# something that is not for sale.
	if unlocked:
		var xp := UIKit.label("+%d XP" % int(badge.xp), int(11 * k),
			ThemeFactory.COLORS["orange_700"], &"bold")
		xp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(xp)
	else:
		var locked_l := UIKit.label(Localization.t("locked"), int(10 * k),
			ThemeFactory.COLORS["text_muted"], &"bold")
		locked_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(locked_l)
	return holder