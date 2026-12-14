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

	# Adventure scaffold: the learning-hub world and floating HUD plates every
	# modern screen uses, replacing the retired pale RefUI page. The badge
	# grid, texts and navigation below are unchanged.
	var world := LearningHubWorld.new()
	world.k = k
	world.set_anchors_preset(Control.PRESET_FULL_RECT)
	world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(world)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left",
		int(float(ThemeFactory.SCREEN_MARGIN) * k))
	margin.add_theme_constant_override("margin_right",
		int(float(ThemeFactory.SCREEN_MARGIN) * k))
	margin.add_theme_constant_override("margin_top", int(10 * k))
	margin.add_theme_constant_override("margin_bottom", int(10 * k))
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", int(10 * k))
	margin.add_child(root)

	root.add_child(_header(k))

	var unlocked_count := 0
	for b in ContentDB.BADGES:
		if b.id in GameState.unlocked_badges:
			unlocked_count += 1

	var summary := UIKit.label(
		Localization.tf2("badges_unlocked", unlocked_count, ContentDB.BADGES.size()),
		int(13 * k), ThemeFactory.COLORS["text_dark"], &"bold")
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(summary)

	# The board now opens a badge, so the screen has to SAY so. A tile that is
	# only tappable is a secret; one caption states the rule for all six.
	var hint := UIKit.label(Localization.t("badges_tap_hint"),
		maxi(10, int(12 * k)), ThemeFactory.COLORS["text_dark"], &"semibold")
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(hint)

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

## The floating HUD: BACK plate, parchment BADGES banner, XP pill, Settings gear.
func _header(k: float) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var back: Button = AdventureHud.back_plate(k)
	back.set_meta("goto", "back")
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		Router.go_back("slide"))
	row.add_child(back)

	var banner: Control = AdventureHud.banner(Localization.t("badges"),
		Localization.t("app_name"), k, "trophy", Localization.t("progress_journey"))
	banner.custom_minimum_size = Vector2(0, maxf(66.0, 82.0 * k))
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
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

## One badge tile: the artwork, the name, the state, and a SEE BADGE line.
##
## The tile is a plain Control so the PAPER stays a PanelContainer (it carries
## the rim, the bevel and the padding), with a transparent Button laid over the
## whole face. That keeps the tile's minimum size driven by its real content at
## every text size, while giving the face the button states a control needs:
## hover, pressed, focus and a pointing-hand cursor.
func _tile(badge: Dictionary, unlocked: bool, k: float) -> Control:
	var holder := Control.new()
	holder.name = "BadgeTile_%s" % str(badge.get("id", ""))
	holder.custom_minimum_size = Vector2(maxf(120.0, 150.0 * k),
		maxf(120.0, 140.0 * k))
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var face := PanelContainer.new()
	face.name = "Face"
	face.set_anchors_preset(Control.PRESET_FULL_RECT)
	face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(face)

	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT if unlocked \
		else Color(ThemeFactory.COLORS["paper"], 0.88)
	sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	sb.content_margin_left = int(12 * k)
	sb.content_margin_right = int(12 * k)
	sb.content_margin_top = int(14 * k)
	sb.content_margin_bottom = int(14 * k)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 3
	sb.border_color = AdventureHud.GOLD_DEEP if unlocked \
		else ThemeFactory.COLORS["paper_border"]
	face.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(7 * k))
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	face.add_child(vb)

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

	# The affordance. It is the smallest line on the tile on purpose: the name
	# and the state are what a learner reads first.
	var see := UIKit.label(Localization.t("see_badge"), int(9 * k),
		AdventureHud.GOLD_DEEP if unlocked else ThemeFactory.COLORS["text_muted"],
		&"bold")
	see.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	see.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(see)

	# --- the tappable face --------------------------------------------
	var hit := Button.new()
	hit.name = "SeeBadgeButton"
	hit.text = ""
	hit.set_anchors_preset(Control.PRESET_FULL_RECT)
	hit.focus_mode = Control.FOCUS_ALL
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	hit.tooltip_text = "%s - %s" % [ContentDB.badge_title(badge),
		Localization.t("see_badge")]
	hit.add_theme_stylebox_override("normal", _touch_style(Color(0, 0, 0, 0), k))
	hit.add_theme_stylebox_override("hover",
		_touch_style(Color(1, 1, 1, 0.30), k))
	hit.add_theme_stylebox_override("pressed",
		_touch_style(Color(AdventureHud.GOLD, 0.24), k))
	hit.add_theme_stylebox_override("focus",
		_touch_style(Color(1, 1, 1, 0.16), k,
			ThemeFactory.COLORS["blue_500"]))
	hit.pressed.connect(func() -> void: _open_badge(badge, unlocked))
	holder.add_child(hit)
	return holder


## The overlay a tile face shows while it is hovered, pressed or focused.
## Transparent at rest, so the parchment face underneath is what the learner
## sees; only the interaction adds anything.
func _touch_style(fill: Color, k: float, edge: Color = Color(0, 0, 0, 0)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	sb.border_width_left = 3 if edge.a > 0.0 else 0
	sb.border_width_right = 3 if edge.a > 0.0 else 0
	sb.border_width_top = 3 if edge.a > 0.0 else 0
	sb.border_width_bottom = 3 if edge.a > 0.0 else 0
	sb.border_color = edge
	return sb


## Opens the SEE BADGE board for this tile. Reads the live save state and the
## badge's own definition; nothing is written and nothing is awarded.
func _open_badge(badge: Dictionary, unlocked: bool) -> void:
	AudioManager.sfx("select")
	Router.show_popup(Popups.badge_detail(badge, unlocked))