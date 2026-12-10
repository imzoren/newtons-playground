class_name GameplayShell
extends RefCounted

## The gameplay screen shell: one compact HUD, one pause control, no website.

## The HUD title is truncated with ellipsis, never clipped silently.
#
# Added during UI/UX review so long localized titles degrade gracefully.
#
# v2.
#
# .
# ..
# ...
# ....
#
# .....
# ......
# .......
# ........
#
# END
# .
# ..
# ...
# ....
# .....
# ......
# .......



















##
## =========================================================================
## THE GAME / MENU SPLIT
## =========================================================================
##
## The app is two kinds of screen and they do not share chrome.
##
##   MENU screens - Home, Law Selection, Law Hub, Learn, Progress, Settings -
##                 are navigation. They get `RefUI.game_header()`: a back arrow,
##                 a settings gear, a title bar. That is correct for them.
##
##   GAMEPLAY screens - the three simulations and the quiz - are activities.
##                 They get this: a compact HUD and a single pause control in
##                 the top corner. No back arrow, no gear, no header bar.
##
## Why: a back arrow in the corner of a running simulation reads as a web page
## that happens to have a canvas on it. Everything the learner can do to the
## simulation itself belongs in one place, and leaving is one of those things -
## so leaving sits behind Pause, next to Restart, where a game puts it.
##
## `GameplayShell` builds that strip. It is a `RefCounted` factory rather than a
## node because the HUD is a static band: nothing about it changes per frame.

## Builds the gameplay HUD band.
##
## Returns `[band, pause_button]`. The pause button is handed back rather than
## wired here because only the host knows what pausing MEANS for its content -
## the three labs freeze rigid bodies, the quiz stops a demonstration - and that
## difference is the whole reason the shell does not own the behaviour.
##
## `objective` is an optional short line under the title: the thing the learner
## is currently trying to do. Pass "" and the band is title-only.
##
## `include_utility` is opt-in and used only by the premium Simulation HUD:
## it adds the Newton's Playground brand plate, the law banner, the learner's
## XP/identity and a Settings gear while retaining the single Pause control as
## the navigation/exit route. Quiz callers keep the default contract unchanged.
static func hud(title: String, objective: String = "", k: float = 1.0,
		show_xp: bool = true, include_utility: bool = false,
		subtitle: String = "", glyph: String = "",
		glyph_color: Color = Color("2C6FB5"), available_width: float = -1.0) -> Array:
	if include_utility:
		return _simulation_hud(title, objective, k, show_xp,
			subtitle, glyph, glyph_color, available_width)

	var band := PanelContainer.new()
	band.custom_minimum_size = Vector2(0, maxi(40, int(52 * k)))
	band.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# The same light material as the menu masthead: the app no longer switches to
	# a dark toolbar the moment an activity starts. The band stays quiet - a
	# translucent paper strip with one hairline - so it reads as an overlay on
	# the running experiment, not as a page title.
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.42)
	sb.set_corner_radius_all(ThemeFactory.radius("lg"))
	sb.content_margin_left = int(14 * k)
	sb.content_margin_right = int(10 * k)
	sb.content_margin_top = int(4 * k)
	sb.content_margin_bottom = int(4 * k)
	sb.border_width_bottom = ThemeFactory.stroke("hairline")
	sb.border_color = Color(ThemeFactory.COLORS["world_bench_edge"], 0.75)
	band.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(10 * k))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.add_child(row)

	# --- left: what this activity is, and what it is asking for ----------
	var titles := VBoxContainer.new()
	titles.alignment = BoxContainer.ALIGNMENT_CENTER
	titles.add_theme_constant_override("separation", 0)
	titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(titles)

	var t := UIKit.label(title, ThemeFactory.fs("screen_title", k * 0.82),
		ThemeFactory.COLORS["text_dark"], &"black")
	t.name = "Title"
	t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	titles.add_child(t)

	if not objective.is_empty():
		var o := UIKit.label(objective, maxf(9.0, ThemeFactory.fs("small", k)),
			ThemeFactory.COLORS["blue_700"], &"bold")
		o.name = "Objective"
		o.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		o.clip_text = true
		o.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		titles.add_child(o)

	# --- right: score, then the ONE control that leaves the activity ------
	if show_xp:
		row.add_child(RefUI.xp_chip(k))

	var pause := GameButtons.icon_button("pause", k, "light")
	pause.name = "PauseButton"
	pause.tooltip_text = Localization.t("pause")
	pause.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(pause)

	return [band, pause]

## The premium Progress Check adventure HUD, deliberately minimal.
##
## This is the official assessment chrome and nothing else: the law title as
## a parchment scroll, a small XP pill, and the Pause control. Assessment
## Settings live INSIDE the Pause menu, the way the simulations do it - the
## learner is never one tap from a run-losing shortcut. No assessment-name
## plate, no subtitle tab, no profile chip, no Settings gear.
static func progress_check_hud(title: String, k: float, law_id: String,
		available_width: float = -1.0) -> Array:
	var band := PanelContainer.new()
	band.name = "ProgressCheckHUD"
	band.custom_minimum_size = Vector2(0, maxi(40, int(50 * k)))
	band.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.set_corner_radius_all(0)
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	band.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.add_child(row)

	var view_w: float = available_width if available_width > 0.0 \
		else float(DisplayServer.window_get_size().x)

	# The law banner is the only assessment identity. It draws the law, the
	# way the colour-coded lab doors do - a bounded parchment scroll centred
	# in the row, flanked by the world, earning its place.
	var glyph: String = "bus"
	var glyph_color: Color = ThemeFactory.COLORS["green_600"]
	match law_id:
		"second":
			glyph = "cart"
			glyph_color = ThemeFactory.COLORS["blue_600"]
		"third":
			glyph = "arrows"
			glyph_color = Color("F06A3D")
	var pad_l := Control.new()
	pad_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(pad_l)
	var banner: Control = AdventureHud.banner(title, "", k, glyph, "",
		glyph_color)
	banner.name = "ProgressCheckBanner"
	# The XP pill, the pause button and the row gaps are fixed chrome. On a
	# narrow phone the banner has to give up width so the row stays inside the
	# screen instead of clipping the pause button: the old fixed 220 px floor
	# made the band 377 px wide on a 356 px content column.
	var banner_min := clampf(view_w * 0.42, 220.0, 540.0)
	banner_min = clampf(minf(banner_min, view_w - 165.0), 130.0, 540.0)
	banner.custom_minimum_size = Vector2(banner_min,
		maxf(46.0, 52.0 * k))
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	banner.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(banner)
	var pad_r := Control.new()
	pad_r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad_r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(pad_r)

	var xp: Control = AdventureHud.xp_pill(k)
	xp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(xp)

	var pause := GameButtons.icon_button("pause", k, "light")
	pause.name = "PauseButton"
	pause.tooltip_text = Localization.t("pause")
	pause.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(pause)

	return [band, pause]

## The premium Simulation adventure HUD.
##
## This is deliberately not the default quiz chrome: simulations are learning
## activities with a named law, a short theatrical subtitle and a visible
## Settings shortcut. Pause remains the only way out of the activity.
static func _simulation_hud(title: String, objective: String, k: float,
		show_xp: bool, subtitle: String, glyph: String,
		glyph_color: Color, available_width: float) -> Array:
	var band := PanelContainer.new()
	band.name = "SimulationHUD"
	band.custom_minimum_size = Vector2(0, maxi(52, int(60 * k)))
	band.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var sb := StyleBoxFlat.new()
	sb.bg_color = AdventureHud.PARCHMENT
	sb.set_corner_radius_all(int(maxf(12.0, 16.0 * k)))
	sb.content_margin_left = int(maxf(6.0, 8.0 * k))
	sb.content_margin_right = int(maxf(6.0, 8.0 * k))
	sb.content_margin_top = int(maxf(3.0, 4.0 * k))
	sb.content_margin_bottom = int(maxf(3.0, 4.0 * k))
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = 4
	sb.border_color = AdventureHud.GOLD_DEEP
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	band.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.add_child(row)

	# The law banner is the primary visual focus. The brand wordmark is kept
	# out of the gameplay chrome so the title gets the full width.
	var view_w: float = available_width if available_width > 0.0 \
		else float(DisplayServer.window_get_size().x)

	# Center: law identity. The banner is shared with the adventure screens, so
	# the tab, parchment board, foliage and subtitle chip come from one system.
	var tab_text := Localization.t("newton_laws").to_upper()
	var banner: Control = AdventureHud.banner(title, tab_text, k,
		glyph, subtitle, glyph_color)
	banner.name = "SimulationBanner"
	banner.custom_minimum_size = Vector2(0, maxf(48.0, 56.0 * k))
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(banner)
	if not objective.is_empty():
		var accessible := Label.new()
		accessible.name = "Objective"
		accessible.text = objective
		accessible.visible = false
		accessible.mouse_filter = Control.MOUSE_FILTER_IGNORE
		band.add_child(accessible)

	# Right: real progress, real profile, then the two game actions.
	if show_xp:
		var xp: Control = AdventureHud.xp_pill(k)
		xp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(xp)

	if view_w >= 760.0:
		var identity: Control = AdventureHud.identity_chip(k, view_w)
		if identity != null:
			identity.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(identity)

	var settings := GameButtons.icon_button("settings", k, "light")
	settings.name = "SettingsButton"
	settings.tooltip_text = Localization.t("settings")
	settings.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(settings)

	var pause := GameButtons.icon_button("pause", k, "light")
	pause.name = "PauseButton"
	pause.tooltip_text = Localization.t("pause")
	pause.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(pause)

	return [band, pause]

## Sets the HUD's objective line in place, for a lab whose objective changes
## with its scenario (First Law asks for a push, then for a brake).
static func set_objective(band: Control, text: String) -> void:
	if band == null or not is_instance_valid(band):
		return
	var o := band.find_child("Objective", true, false) as Label
	if o != null:
		o.text = text

## Sets the HUD's title in place, for a lab whose NAME changes with its
## scenario (the playground hosts thirteen differently-named experiments on one
## screen, so a title fixed at build time would name the wrong one). Renames the
## band's own title label; does not rebuild the band.
## Sets the banner's subtitle chip in place. The chip is DRAWN by the banner
## Control, not built from a Label, so this updates its property and repaints.
static func set_subtitle(band: Control, text: String) -> void:
	if band == null or not is_instance_valid(band):
		return
	var banner := band.find_child("SimulationBanner", true, false)
	if banner != null:
		banner.set("subtitle_text", text.to_upper())
		banner.queue_redraw()

static func set_title(band: Control, text: String) -> void:
	if band == null or not is_instance_valid(band):
		return
	var t := band.find_child("Title", true, false) as Label
	if t != null:
		t.text = text

## Android Back inside gameplay: pause first, never leave straight away.
##
## The Router asks the current screen before it pops the navigation stack, so a
## gameplay screen returns true here and the learner is shown the pause menu
## instead of losing an in-progress run to a stray back gesture.
static func handle_gameplay_back(pause: PauseMenu) -> bool:
	if pause != null and is_instance_valid(pause):
		return pause.handle_back()
	return false
