extends Control

## PHYSICS LAB SELECTION
##
## =========================================================================
## WHAT THIS IS
## =========================================================================
##
## The premium adventure-game landing screen for Physics Lab (simulations).
## Reached from the Learning Hub via the SIMULATE tile, or from individual
## simulations via their MORE LABS button.
##
## Three large illustrated destination cards:
##   - 1st Law Simulation (Inertia)
##   - 2nd Law Simulation (Force & Acceleration)
##   - 3rd Law Simulation (Action & Reaction)
##
## Each card shows the simulation's objective and a large PLAY button.
## Uses existing activities and routes. Does not invent new experiments.
##
## ## DESIGN REFERENCE
##
## The visual direction comes from the client-approved mockups: a teal/cyan
## adventure world with illustrated physics laboratory elements (chalkboard,
## books, flask), green landscape, and three equally-sized destination cards
## arranged horizontally on a warm parchment selection board.

var _k: float = 1.0
var _world: Control


func _lab_data() -> Array:
	return [
		{
			"id": "first",
			"title": Localization.t("first_law_of_motion"),
			"subtitle": Localization.t("lab_first_subtitle"),
			"objective": Localization.t("objective_first"),
			"color": ThemeFactory.COLORS["green_600"],
			"color_light": ThemeFactory.COLORS["green_400"],
			"color_deep": ThemeFactory.COLORS["green_700"],
			"icon": "assets/icons/lucide/bus.svg",
			"illustration": "inertia",
			"completed_sessions": [1, 2],
			"route": "res://scenes/sim_first/sim_first.tscn",
		},
		{
			"id": "second",
			"title": Localization.t("second_law_of_motion"),
			"subtitle": Localization.t("lab_second_subtitle"),
			"objective": Localization.t("objective_second"),
			"color": ThemeFactory.COLORS["blue_600"],
			"color_light": ThemeFactory.COLORS["blue_400"],
			"color_deep": ThemeFactory.COLORS["blue_700"],
			"icon": "assets/icons/lucide/cart.svg",
			"illustration": "force_motion",
			"completed_sessions": [3, 4, 5],
			"route": "res://scenes/sim_second/sim_second.tscn",
		},
		{
			"id": "third",
			"title": Localization.t("third_law_of_motion"),
			"subtitle": Localization.t("lab_third_subtitle"),
			"objective": Localization.t("objective_third"),
			"color": ThemeFactory.COLORS["orange_500"],
			"color_light": ThemeFactory.COLORS["orange_300"],
			"color_deep": ThemeFactory.COLORS["orange_700"],
			"icon": "assets/icons/lucide/trophy.svg",
			"illustration": "action_reaction",
			"completed_sessions": [6, 7, 8],
			"route": "res://scenes/sim_lab/sim_lab.tscn",
		},
	]


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_k = clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build()


func _build() -> void:
	var k: float = _k

	# Full-screen background world
	_world = PhysicsLabWorld.new()
	_world.name = "PhysicsLabWorld"
	_world.k = k
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)

	# Foreground UI layer
	var ui_layer := Control.new()
	ui_layer.name = "UILayer"
	ui_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ui_layer)

	# Safe margins
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", int(16 * k))
	margin.add_theme_constant_override("margin_right", int(16 * k))
	margin.add_theme_constant_override("margin_top", int(12 * k))
	margin.add_theme_constant_override("margin_bottom", int(16 * k))
	ui_layer.add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", int(8 * k))
	margin.add_child(root)

	# ---- HEADER ----
	var back_plate := AdventureHud.back_plate(k)
	back_plate.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		Router.go_back("slide")
	)
	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", int(12 * k))
	root.add_child(header_row)

	var back_wrap := Control.new()
	back_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back_wrap.add_child(back_plate)
	header_row.add_child(back_wrap)

	var banner := AdventureHud.banner(
		Localization.t("physics_lab_title").to_upper(),
		Localization.t("physics_lab_subtitle"),
		k,
		"",
		""
	)
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	banner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header_row.add_child(banner)

	var right_row := HBoxContainer.new()
	right_row.add_theme_constant_override("separation", int(8 * k))
	right_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header_row.add_child(right_row)

	var xp_pill := AdventureHud.xp_pill(k)
	xp_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	right_row.add_child(xp_pill)

	var settings_btn := AdventureHud.icon_plate(
		"res://assets/icons/lucide/settings.svg",
		Localization.t("settings"),
		k
	)
	settings_btn.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide")
	)
	right_row.add_child(settings_btn)

	# ---- MAIN CONTENT: Three destination cards ----
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(spacer)

	var cards_container := CenterContainer.new()
	cards_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cards_container.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	root.add_child(cards_container)

	var cards_row := HBoxContainer.new()
	cards_row.add_theme_constant_override("separation", int(16 * k))
	cards_row.alignment = BoxContainer.ALIGNMENT_CENTER
	cards_container.add_child(cards_row)

	for lab in _lab_data():
		var card := _build_lab_card(lab, k)
		card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		cards_row.add_child(card)

	spacer = Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(spacer)


func _build_lab_card(lab: Dictionary, k: float) -> Control:
	var id: String = str(lab["id"])
	var completed_count: int = 0
	for session_no in lab["completed_sessions"]:
		if GameState.is_session_complete(session_no):
			completed_count += 1

	var total_sessions: int = lab["completed_sessions"].size()
	var is_unlocked: bool = GameState.is_law_unlocked(id)
	var is_completed: bool = (completed_count >= total_sessions)

	var card := PanelContainer.new()
	card.name = "LabCard_%s" % id
	card.mouse_filter = Control.MOUSE_FILTER_PASS

	var card_w: float = maxf(260.0, 300.0 * k)
	var card_h: float = maxf(380.0, 440.0 * k)
	card.custom_minimum_size = Vector2(card_w, card_h)

	var sb := StyleBoxFlat.new()
	if not is_unlocked:
		sb.bg_color = ThemeFactory.COLORS["peach_200"]
	else:
		sb.bg_color = ThemeFactory.COLORS["paper"]
	sb.set_corner_radius_all(int(16 * k))
	sb.content_margin_left = int(16 * k)
	sb.content_margin_right = int(16 * k)
	sb.content_margin_top = int(16 * k)
	sb.content_margin_bottom = int(16 * k)
	sb.border_width_left = 2
	sb.border_width_right = 2
	sb.border_width_top = 2
	sb.border_width_bottom = 2
	if not is_unlocked:
		sb.border_color = ThemeFactory.COLORS["peach_500"]
	else:
		sb.border_color = ThemeFactory.COLORS["paper_border"]
	ThemeFactory.apply_shadow(sb, "raised", 0.18)
	card.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", int(10 * k))
	card.add_child(vb)

	# Colored accent bar at top
	var accent := ColorRect.new()
	if not is_unlocked:
		accent.color = ThemeFactory.COLORS["peach_500"]
	else:
		accent.color = lab["color"]
	accent.custom_minimum_size = Vector2(0, int(6 * k))
	accent.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_child(accent)

	# Lock overlay if locked
	if not is_unlocked:
		var lock_wrap := CenterContainer.new()
		lock_wrap.custom_minimum_size = Vector2(0, int(140 * k))
		lock_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(lock_wrap)

		var lock_icon := TextureRect.new()
		lock_icon.texture = load("res://assets/icons/lucide/lock.svg")
		lock_icon.custom_minimum_size = Vector2(int(48 * k), int(48 * k))
		lock_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		lock_icon.modulate = ThemeFactory.COLORS["text_muted"]
		lock_wrap.add_child(lock_icon)

		var lock_label := UIKit.label(Localization.t("lab_locked"), maxi(12, int(15 * k)),
			ThemeFactory.COLORS["text_dark"], &"bold")
		lock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(lock_label)

		var lock_desc := UIKit.label(Localization.tf("lab_locked_desc", [total_sessions]),
			maxi(10, int(12 * k)), ThemeFactory.COLORS["text_muted"], &"regular")
		lock_desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lock_desc.autowrap_mode = TextServer.AUTOWRAP_WORD
		vb.add_child(lock_desc)
	else:
		# Illustration area
		var illus_wrap := CenterContainer.new()
		illus_wrap.custom_minimum_size = Vector2(0, int(140 * k))
		illus_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(illus_wrap)

		var illustration := _LabIllustration.new()
		illustration.k = k
		illustration.lab_type = id
		illustration.custom_minimum_size = Vector2(int(180 * k), int(120 * k))
		illustration.mouse_filter = Control.MOUSE_FILTER_IGNORE
		illus_wrap.add_child(illustration)

		# Title and subtitle
		var title := UIKit.label(lab["title"].to_upper(),
			maxi(18, int(24 * k)), lab["color_deep"], &"extrabold")
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(title)

		var subtitle := UIKit.label(lab["subtitle"],
			maxi(11, int(13 * k)), lab["color"], &"bold")
		subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vb.add_child(subtitle)

		# Objective
		var obj := UIKit.label(lab["objective"],
			maxi(10, int(12 * k)), ThemeFactory.COLORS["text_body"], &"regular")
		obj.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		obj.autowrap_mode = TextServer.AUTOWRAP_WORD
		obj.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(obj)

		# Progress badge
		var progress_wrap := CenterContainer.new()
		progress_wrap.custom_minimum_size = Vector2(0, int(36 * k))
		vb.add_child(progress_wrap)

		var progress_badge := PanelContainer.new()
		var psb := StyleBoxFlat.new()
		if is_completed:
			psb.bg_color = ThemeFactory.COLORS["green_600"]
		else:
			psb.bg_color = lab["color"]
		psb.set_corner_radius_all(ThemeFactory.radius("pill"))
		psb.content_margin_left = int(16 * k)
		psb.content_margin_right = int(16 * k)
		psb.content_margin_top = int(6 * k)
		psb.content_margin_bottom = int(6 * k)
		ThemeFactory.apply_shadow(psb, "raised", 0.12)
		progress_badge.add_theme_stylebox_override("panel", psb)
		progress_wrap.add_child(progress_badge)

		var progress_row := HBoxContainer.new()
		progress_row.add_theme_constant_override("separation", int(6 * k))
		progress_row.alignment = BoxContainer.ALIGNMENT_CENTER
		progress_badge.add_child(progress_row)

		var icon := TextureRect.new()
		if is_completed:
			icon.texture = load("res://assets/icons/lucide/check.svg")
		else:
			icon.texture = load("res://assets/icons/lucide/play.svg")
		icon.custom_minimum_size = Vector2(int(18 * k), int(18 * k))
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.modulate = ThemeFactory.COLORS["white"]
		progress_row.add_child(icon)

		var progress_text: String
		if is_completed:
			progress_text = Localization.t("lab_completed")
		else:
			progress_text = "%d / %d %s" % [completed_count, total_sessions, Localization.t("sessions_short").to_upper()]
		var progress_label := UIKit.label(progress_text,
			maxi(11, int(14 * k)), ThemeFactory.COLORS["white"], &"extrabold")
		progress_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		progress_row.add_child(progress_label)

		# PLAY button
		var play_btn := Button.new()
		if is_completed:
			play_btn.text = Localization.t("lab_replay").to_upper()
		else:
			play_btn.text = Localization.t("lab_play").to_upper()
		play_btn.custom_minimum_size = Vector2(maxf(180.0, 220.0 * k),
			maxf(48.0, 56.0 * k))
		play_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		play_btn.add_theme_font_override("font", ThemeFactory.font(&"extrabold"))
		TextScale.apply_to(play_btn, "button", maxi(14, int(17 * k)))
		play_btn.clip_text = false

		var play_base: Color = lab["color"]
		var play_edge: Color = lab["color_deep"]
		var play_fg: Color = ThemeFactory.COLORS["white"]

		var play_sb := StyleBoxFlat.new()
		play_sb.bg_color = play_base
		play_sb.set_corner_radius_all(ThemeFactory.radius("lg"))
		play_sb.content_margin_left = int(18 * k)
		play_sb.content_margin_right = int(18 * k)
		play_sb.content_margin_top = int(10 * k)
		play_sb.content_margin_bottom = int(10 * k)
		play_sb.border_width_left = 2
		play_sb.border_width_right = 2
		play_sb.border_width_top = 2
		play_sb.border_width_bottom = 2
		play_sb.border_color = play_edge
		ThemeFactory.apply_shadow(play_sb, "raised", 0.16)
		play_btn.add_theme_stylebox_override("normal", play_sb)

		var play_hover := play_sb.duplicate()
		play_hover.bg_color = play_base.lightened(0.08)
		play_hover.border_color = play_edge.lightened(0.2)
		ThemeFactory.apply_shadow(play_hover, "hover", 0.18)
		play_btn.add_theme_stylebox_override("hover", play_hover)

		var play_pressed := play_sb.duplicate()
		play_pressed.bg_color = play_base.darkened(0.10)
		play_pressed.border_color = play_edge
		ThemeFactory.apply_shadow(play_pressed, "pressed", 0.10)
		play_btn.add_theme_stylebox_override("pressed", play_pressed)

		var play_focus := play_sb.duplicate()
		play_focus.bg_color = play_base.lightened(0.08)
		play_focus.border_color = ThemeFactory.COLORS["cyan_500"]
		ThemeFactory.apply_shadow(play_focus, "hover", 0.18)
		play_btn.add_theme_stylebox_override("focus", play_focus)

		var play_disabled := play_sb.duplicate()
		play_disabled.bg_color = ThemeFactory.COLORS["peach_300"]
		play_disabled.border_color = ThemeFactory.COLORS["peach_600"]
		ThemeFactory.apply_shadow(play_disabled, "flat", 0.0)
		play_btn.add_theme_stylebox_override("disabled", play_disabled)

		for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			play_btn.add_theme_color_override(st, play_fg)
		play_btn.add_theme_color_override("font_disabled_color", ThemeFactory.COLORS["text_muted"])

		Motion.make_interactive(play_btn, ThemeFactory.PRESS_SCALE, 1.025)

		if not is_unlocked:
			play_btn.disabled = true

		play_btn.pressed.connect(func() -> void:
			if play_btn.disabled:
				AudioManager.sfx("error")
				return
			AudioManager.sfx("select")
			# Third Law opens the SESSION's own lab (S6 six-context, S7 pair
			# lab, S8 FBD studio), not one lab for the whole law.
			var route: String = str(lab["route"])
			if id == "third":
				match GameState.current_session:
					6:
						route = "res://scenes/sim_third_six/sim_third_six.tscn"
					8:
						route = "res://scenes/sim_fbd/sim_fbd.tscn"
					_:
						route = "res://scenes/sim_lab/sim_lab.tscn"
			Router.goto("%s?law=%s&session=%d" % [route, id, GameState.current_session], "scale")
		)

		vb.add_child(play_btn)

	return card


func _process(delta: float) -> void:
	if is_instance_valid(_world) and _world.has_method("advance_time"):
		_world.advance_time(delta)


class _LabIllustration extends Control:
	var k: float = 1.0
	var lab_type: String = "first"

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w < 8.0 or h < 8.0:
			return

		match lab_type:
			"first":
				_draw_first_law(w, h)
			"second":
				_draw_second_law(w, h)
			"third":
				_draw_third_law(w, h)

	func _draw_first_law(w: float, h: float) -> void:
		# Bus with passenger (inertia)
		var cx := w * 0.5
		var cy := h * 0.65
		var bus_w := minf(w, h) * 0.45
		var bus_h := minf(w, h) * 0.22
		var wheel_r := bus_h * 0.4

		# Ground
		draw_line(Vector2(w * 0.1, cy + bus_h * 0.5), Vector2(w * 0.9, cy + bus_h * 0.5),
			ThemeFactory.COLORS["green_600"], maxf(2.0, 3.0 * k))

		# Bus body
		draw_rect(Rect2(cx - bus_w * 0.5, cy - bus_h * 0.5, bus_w, bus_h),
			ThemeFactory.COLORS["amber_600"])
		draw_rect(Rect2(cx - bus_w * 0.5 + 2, cy - bus_h * 0.5 + 2, bus_w - 4, bus_h - 4),
			ThemeFactory.COLORS["amber_500"])

		# Windows
		for i in 4:
			var wx := cx - bus_w * 0.4 + float(i) * bus_w * 0.3
			draw_rect(Rect2(wx, cy - bus_h * 0.3, bus_w * 0.18, bus_h * 0.35),
				ThemeFactory.COLORS["cyan_100"])

		# Wheels
		draw_circle(Vector2(cx - bus_w * 0.35, cy + bus_h * 0.5), wheel_r, ThemeFactory.COLORS["navy_700"])
		draw_circle(Vector2(cx - bus_w * 0.35, cy + bus_h * 0.5), wheel_r * 0.6, ThemeFactory.COLORS["amber_100"])
		draw_circle(Vector2(cx + bus_w * 0.35, cy + bus_h * 0.5), wheel_r, ThemeFactory.COLORS["navy_700"])
		draw_circle(Vector2(cx + bus_w * 0.35, cy + bus_h * 0.5), wheel_r * 0.6, ThemeFactory.COLORS["amber_100"])

		# Passenger (circle on bus)
		var px := cx + bus_w * 0.25
		var py := cy - bus_h * 0.5 - 10
		draw_circle(Vector2(px, py), 12, ThemeFactory.COLORS["green_500"])
		draw_circle(Vector2(px, py), 8, ThemeFactory.COLORS["green_400"])
		# Passenger arrow (forward motion)
		draw_line(Vector2(px, py), Vector2(px + 20, py), ThemeFactory.COLORS["green_700"], maxf(2.0, 3.0 * k))
		draw_colored_polygon(PackedVector2Array([
			Vector2(px + 20, py - 5),
			Vector2(px + 25, py),
			Vector2(px + 20, py + 5),
		]), ThemeFactory.COLORS["green_700"])

		# "Inertia" label
		var label := "INERTIA"
		var font := ThemeFactory.font(&"extrabold")
		var fs := maxi(8, int(10 * k))
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(cx - ts.x * 0.5, cy + bus_h * 1.1),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["green_700"])

	func _draw_second_law(w: float, h: float) -> void:
		# Cart being pushed (F=ma)
		var cx := w * 0.5
		var cy := h * 0.65
		var cart_w := minf(w, h) * 0.35
		var cart_h := minf(w, h) * 0.16
		var wheel_r := cart_h * 0.45

		# Ground
		draw_line(Vector2(w * 0.1, cy + cart_h * 0.5), Vector2(w * 0.9, cy + cart_h * 0.5),
			ThemeFactory.COLORS["blue_600"], maxf(2.0, 3.0 * k))

		# Cart body
		var body_rect := Rect2(cx - cart_w * 0.5, cy - cart_h * 0.5, cart_w, cart_h)
		draw_rect(body_rect, ThemeFactory.COLORS["blue_500"])
		draw_rect(body_rect.grow(-maxf(1.0, 2.0 * k)), ThemeFactory.COLORS["blue_400"])

		# Cargo block
		draw_rect(Rect2(cx - cart_w * 0.3, cy - cart_h * 1.1, cart_w * 0.6, cart_h * 0.6),
			ThemeFactory.COLORS["orange_500"])
		draw_rect(Rect2(cx - cart_w * 0.3 + 2, cy - cart_h * 1.1 + 2, cart_w * 0.6 - 4, cart_h * 0.6 - 4),
			ThemeFactory.COLORS["orange_400"])
		var font := ThemeFactory.font(&"extrabold")
		var fs := maxi(7, int(9 * k))
		draw_string(font, Vector2(cx - fs * 1.5, cy - cart_h * 0.9), "m",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["white"])

		# Wheels
		draw_circle(Vector2(cx - cart_w * 0.3, cy + cart_h * 0.5), wheel_r, ThemeFactory.COLORS["navy_700"])
		draw_circle(Vector2(cx - cart_w * 0.3, cy + cart_h * 0.5), wheel_r * 0.6, ThemeFactory.COLORS["blue_300"])
		draw_circle(Vector2(cx + cart_w * 0.3, cy + cart_h * 0.5), wheel_r, ThemeFactory.COLORS["navy_700"])
		draw_circle(Vector2(cx + cart_w * 0.3, cy + cart_h * 0.5), wheel_r * 0.6, ThemeFactory.COLORS["blue_300"])

		# Force arrow (pushing from left)
		var arrow_x := cx - cart_w * 0.8
		var arrow_y := cy - cart_h * 0.2
		_draw_arrow(arrow_x, arrow_y, cart_w * 0.5, 0, ThemeFactory.COLORS["blue_600"])

		# F=ma label
		var label := "F = m x a"
		fs = maxi(8, int(11 * k))
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(cx - ts.x * 0.5, cy + cart_h * 1.2),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["blue_700"])

	func _draw_third_law(w: float, h: float) -> void:
		# Two objects with action-reaction arrows
		var cx := w * 0.5
		var cy := h * 0.65
		var obj_w := minf(w, h) * 0.22
		var obj_h := minf(w, h) * 0.22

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
		var font := ThemeFactory.font(&"extrabold")
		var fs := maxi(8, int(10 * k))
		draw_string(font, Vector2(ax - fs * 0.3, ay + fs * 0.3), "A",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["white"])

		# Object B (right)
		var bx := cx + obj_w * 1.3
		var by := cy
		draw_rect(Rect2(bx - obj_w * 0.5, by - obj_h * 0.5, obj_w, obj_h),
			ThemeFactory.COLORS["coral_500"])
		draw_rect(Rect2(bx - obj_w * 0.5 + maxf(1.0, 2.0 * k), by - obj_h * 0.5 + maxf(1.0, 2.0 * k),
			obj_w - maxf(2.0, 4.0 * k), obj_h - maxf(2.0, 4.0 * k)), ThemeFactory.COLORS["coral_400"])
		draw_string(font, Vector2(bx - fs * 0.3, by + fs * 0.3), "B",
			HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["white"])

		# Action force arrow (A -> B)
		_draw_arrow(ax + obj_w * 0.5, ay, (bx - ax - obj_w) * 0.5, 0, ThemeFactory.COLORS["orange_600"])
		# Reaction force arrow (B -> A)
		_draw_arrow(bx - obj_w * 0.5, by + obj_h * 0.3, -(bx - ax - obj_w) * 0.5, PI, ThemeFactory.COLORS["coral_600"])

		# F(A on B) = -F(B on A) label
		var label := "F(A->B) = -F(B->A)"
		fs = maxi(7, int(9 * k))
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2(cx - ts.x * 0.5, cy + obj_h * 1.1),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ThemeFactory.COLORS["orange_700"])

	func _draw_arrow(x: float, y: float, length: float, angle: float, color: Color) -> void:
		var end_x := x + cos(angle) * length
		var end_y := y + sin(angle) * length
		var head_len := minf(length * 0.25, maxf(8.0, 12.0 * k))
		var head_angle := PI / 6

		draw_line(Vector2(x, y), Vector2(end_x, end_y), color, maxf(3.0, 4.0 * k))
		draw_line(Vector2(end_x, end_y),
			Vector2(end_x - cos(angle - head_angle) * head_len,
				end_y - sin(angle - head_angle) * head_len), color, maxf(3.0, 4.0 * k))
		draw_line(Vector2(end_x, end_y),
			Vector2(end_x - cos(angle + head_angle) * head_len,
				end_y - sin(angle + head_angle) * head_len), color, maxf(3.0, 4.0 * k))