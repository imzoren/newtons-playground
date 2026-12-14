extends Control

## SETTINGS
##
## The reference composition: the same illustrated adventure landscape the
## Learning Hub and Session Select stand in, a floating HUD across the top
## (BACK, the parchment title board with its gear, the XP pill), a column of
## cream/gold section boards with navy title ribbons, and a persistent action
## bar along the bottom holding RESET TO DEFAULT, MANAGE STUDENTS, SYNC
## PROGRESS and QUIT GAME.
##
## The content scrolls BETWEEN the header and the action bar, so the four
## actions are reachable at every size without scrolling to the end of a long
## page. Nothing is anchored over the scroll area, so no panel can hide a
## control.
##
## The header BACK plate is the screen's ONLY exit control. It returns to the
## screen that actually opened Settings (Router remembers that), falling back
## to Choices when no usable origin exists.

## The transport rules, loaded rather than named globally - see `profiles.gd`.
const ApiClient := preload("res://scripts/core/api_client.gd")
## The credential protection layer, loaded rather than named globally.
const SecureStore := preload("res://scripts/core/secure_store.gd")

## Ribbons that belong to one row, so a section board is a section board at any
## width: the pair sits side by side when the frame can hold two readable
## boards and stacks when it cannot.
const PAIR_MIN_W := 440.0
const TRIPLE_MIN_W := 340.0

var _world: LearningHubWorld
var _panels: Array[Control] = []
## The Android neural status line, so import progress can update in place
## without rebuilding (and freeing) the screen mid-copy.
var _neural_status_label: Label = null


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	# The import outlives this screen (AudioManager owns the dialog/thread),
	# so listen once here and update whichever status line is current.
	if not AudioManager.neural_import_status.is_connected(_on_neural_import_status):
		AudioManager.neural_import_status.connect(_on_neural_import_status)
	if not AudioManager.neural_import_finished.is_connected(_on_neural_import_finished):
		AudioManager.neural_import_finished.connect(_on_neural_import_finished)
	if not AudioManager.neural_download_status.is_connected(_on_neural_download_status):
		AudioManager.neural_download_status.connect(_on_neural_download_status)
	if not AudioManager.neural_download_progress.is_connected(_on_neural_download_progress):
		AudioManager.neural_download_progress.connect(_on_neural_download_progress)
	if not AudioManager.neural_download_finished.is_connected(_on_neural_download_finished):
		AudioManager.neural_download_finished.connect(_on_neural_download_finished)
	_build()


func _process(delta: float) -> void:
	if _world != null:
		_world.advance_time(delta)


func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)


func _view_w() -> float:
	return get_viewport_rect().size.x


func _build() -> void:
	_panels.clear()
	var k: float = _k()

	# ---- the world -------------------------------------------------------
	_world = LearningHubWorld.new()
	_world.k = k
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", int(maxf(8.0, 14.0 * k)))
	margin.add_theme_constant_override("margin_right", int(maxf(8.0, 14.0 * k)))
	margin.add_theme_constant_override("margin_top", int(maxf(6.0, 9.0 * k)))
	margin.add_theme_constant_override("margin_bottom", int(maxf(6.0, 9.0 * k)))
	add_child(margin)

	var col := VBoxContainer.new()
	col.name = "SettingsPage"
	col.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
	margin.add_child(col)

	col.add_child(_header(k))

	# ---- the scrolling content ------------------------------------------
	var sc := ScrollContainer.new()
	sc.name = "SettingsScroll"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(sc)

	var page := VBoxContainer.new()
	page.name = "SettingsContent"
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	sc.add_child(page)

	page.add_child(_row([_profile_card(k), _class_card(k)], k, PAIR_MIN_W))
	page.add_child(_row([_display_card(k), _voice_card(k)], k, 470.0))
	page.add_child(_row([_audio_card(k)], k, 470.0))
	page.add_child(_row([_progress_panel(k)], k, 470.0))
	page.add_child(_row([_about_card(k)], k, 470.0))

	col.add_child(_footer(k))

	# ---- entrance --------------------------------------------------------
	# Staggered, and only when Motion is on: `card_enter` returns immediately
	# when the learner has turned animation off.
	for i in _panels.size():
		Motion.card_enter(_panels[i], 0.035 * float(i))


## The floating HUD: BACK, the title board with its gear and subtitle, and the
## learner's XP. No oversized container - the three plates float on the sky.
func _header(k: float) -> Control:
	var row := HBoxContainer.new()
	row.name = "SettingsHeader"
	row.add_theme_constant_override("separation", int(maxf(6.0, 10.0 * k)))
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var back: Button = AdventureHud.back_plate(k)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.set_meta("goto", "back")
	back.pressed.connect(_on_back)
	var back_wrap := VBoxContainer.new()
	back_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back_wrap.add_child(back)
	row.add_child(back_wrap)

	var banner: Control = AdventureHud.banner(Localization.t("game_settings"),
		Localization.t("app_name"), k, "gear", Localization.t("player_options"))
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
	return row


## The persistent action bar. It lives OUTSIDE the scroll container, so the
## actions stay on screen whatever the content height. Two plates only:
## reset the text size (display default), and LOG OUT - the single session
## exit. There are deliberately no sync or student-management plates here:
## synchronization is automatic and invisible, and switching students is
## what logging out and back in is for.
func _footer(k: float) -> Control:
	var sep: int = int(maxf(6.0, 10.0 * k))
	# Under this width a pictogram plus a label no longer fits without
	# crowding the label, so the pictogram steps aside.
	var compact: bool = _view_w() < 700.0
	var marks: Array = ["", ""] if compact else ["reset", "quit"]

	var reset: Button = AdventurePanel.action(Localization.t("text_size_reset"),
		str(marks[0]), k)
	reset.set_meta("action", "reset_default")
	reset.pressed.connect(_on_reset_default)

	var logout: Button = AdventurePanel.action(Localization.t("logout_action"),
		str(marks[1]), k, "coral")
	logout.name = "LogoutButton"
	logout.set_meta("action", "logout")
	logout.pressed.connect(_on_logout)

	# The bar never squeezes a label: the column count comes from the plates
	# themselves, so a bigger text size wraps to two rows rather than
	# pushing a plate off the screen.
	var buttons: Array = [reset, logout]
	var need: float = 0.0
	for item in buttons:
		need = maxf(need, (item as Button).custom_minimum_size.x)
	var avail: float = _view_w() - 2.0 * maxf(8.0, 14.0 * k)
	var cols: int = clampi(int((avail + float(sep)) / (need + float(sep))), 1, buttons.size())

	var box: Container
	if cols >= buttons.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", sep)
		box = row
	else:
		var grid := GridContainer.new()
		grid.columns = cols
		grid.add_theme_constant_override("h_separation", sep)
		grid.add_theme_constant_override("v_separation", int(maxf(4.0, 6.0 * k)))
		box = grid
	box.name = "SettingsActions"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	for item in buttons:
		var btn := item as Button
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(btn)
	if cols >= buttons.size():
		logout.size_flags_stretch_ratio = 1.25
	return box


## A row of boards. The column count follows the frame, never the section, so a
## pair is a pair only where two boards still read.
func _row(panels: Array, k: float, min_w: float) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = clampi(int(_view_w() / min_w), 1, panels.size())
	grid.add_theme_constant_override("h_separation", int(maxf(6.0, 10.0 * k)))
	grid.add_theme_constant_override("v_separation", int(maxf(6.0, 10.0 * k)))
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for item in panels:
		var panel: Control = item as Control
		if panel == null:
			continue
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		grid.add_child(panel)
		if panel is AdventurePanel:
			_panels.append(panel)
	return grid


## The width one board's BODY actually gets, so a panel can decide whether its
## own contents sit in one row or two. Measured from the frame minus the page
## margins, the board's own rim and padding, and the gaps between boards -
## because the panel is built before the container has laid anything out, and an
## over-generous estimate here is what pushes a plate over the board's edge at
## the largest text size.
func _pane_w(min_w: float, count: int) -> float:
	var k: float = _k()
	var cols: int = clampi(int(_view_w() / min_w), 1, count)
	var page: float = 2.0 * maxf(8.0, 14.0 * k)
	var board: float = 2.0 * (maxf(12.0, 17.0 * k) + 3.0)
	var gaps: float = maxf(6.0, 10.0 * k) * float(maxi(cols - 1, 0))
	return _view_w() / float(cols) - page - board - gaps


func _caption(text: String, size: int, color: Color,
		weight: StringName = &"regular") -> Label:
	var l: Label = UIKit.label(text, size, color, weight)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## A row of option plates. `cols` is decided by the room the board has, not by
## how many options there are, so four text sizes never become four slivers.
func _plate_grid(plates: Array, cols: int, k: float) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = cols
	grid.add_theme_constant_override("h_separation", int(maxf(5.0, 8.0 * k)))
	grid.add_theme_constant_override("v_separation", int(maxf(5.0, 7.0 * k)))
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# One width for the whole row: a ticked plate must not be narrower than the
	# plain one beside it.
	var widest: float = 0.0
	for item in plates:
		var b: Button = item as Button
		if b != null:
			widest = maxf(widest, b.custom_minimum_size.x)
	for item in plates:
		var b: Button = item as Button
		if b == null:
			continue
		b.custom_minimum_size.x = widest
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(b)
	return grid


## The column count a row of plates can actually hold: measured from the plates
## themselves, so a larger text size drops to fewer, wider columns instead of
## clipping the longest label.
func _best_cols(plates: Array, avail: float, k: float) -> int:
	var need: float = 0.0
	for item in plates:
		var b: Button = item as Button
		if b != null:
			need = maxf(need, b.custom_minimum_size.x)
	var sep: float = maxf(5.0, 8.0 * k)
	if need <= 0.0 or plates.is_empty():
		return 1
	return clampi(int((avail + sep) / (need + sep)), 1, plates.size())


## ## PLAYER PROFILE
##
## The current avatar, name and grade/section, so opening the editor is a
## confirmation rather than a guess. With no profile it becomes the setup
## prompt in the same shape.
func _profile_card(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("student_profile"), "user", k)
	var sep: int = int(maxf(8.0, 12.0 * k))
	# Beside the name on a board with room, under it on a narrow one: a big
	# text size must not push the plate past the edge of the board.
	var stacked: bool = _pane_w(PAIR_MIN_W, 2) < 560.0

	var ident := HBoxContainer.new()
	ident.add_theme_constant_override("separation", sep)
	ident.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var has_profile: bool = GameState.has_profile \
		and not GameState.student_name.strip_edges().is_empty()

	var side: float = maxf(44.0, 56.0 * k)
	var ring := PanelContainer.new()
	ring.custom_minimum_size = Vector2(side, side)
	ring.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var rsb := StyleBoxFlat.new()
	rsb.bg_color = Color("FFFFFF")
	rsb.set_corner_radius_all(int(side * 0.5))
	rsb.border_width_left = 3
	rsb.border_width_right = 3
	rsb.border_width_top = 3
	rsb.border_width_bottom = 3
	rsb.border_color = AdventurePanel.BOARD_EDGE
	ThemeFactory.apply_shadow(rsb, "raised", 0.14)
	ring.add_theme_stylebox_override("panel", rsb)
	ident.add_child(ring)

	var avatar := TextureRect.new()
	avatar.custom_minimum_size = Vector2(side, side)
	avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	avatar.texture = ProfileStore.avatar_texture(GameState.student_avatar)
	avatar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not has_profile:
		avatar.modulate.a = 0.55
	ring.add_child(avatar)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override("separation", 0)
	ident.add_child(col)
	col.add_child(_caption(
		GameState.student_name if has_profile else Localization.t("profile_not_set"),
		ThemeFactory.fs("section", k), AdventurePanel.INK, &"black"))
	var meta := GameState.student_grade
	if has_profile and not GameState.student_section.strip_edges().is_empty():
		meta = "%s  \u2013  %s" % [GameState.student_grade, GameState.student_section]
	elif not has_profile:
		meta = Localization.t("profile_card_desc")
	var meta_label := _caption(meta, ThemeFactory.fs("small", k),
		Color("4E5F78"), &"regular")
	meta_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(meta_label)
	if has_profile:
		var my_code: String = Profiles.student_code_for(GameState.current_profile_local_id())
		if not my_code.is_empty():
			col.add_child(_caption("%s: %s" % [Localization.t("student_id_label"), my_code],
				ThemeFactory.fs("small", k), Color("4E5F78"), &"bold"))

	var b: Button = AdventurePanel.action(
		Localization.t("edit_profile") if has_profile
			else Localization.t("set_up_profile"), "pencil", k)
	b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, maxf(112.0, 138.0 * k))
	b.set_meta("goto", "student_profile")
	b.pressed.connect(_on_open_profile)
	if stacked:
		var stack := VBoxContainer.new()
		stack.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
		p.add_child(stack)
		stack.add_child(ident)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		stack.add_child(b)
	else:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", sep)
		p.add_child(row)
		row.add_child(ident)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(b)
	return p


func _on_open_profile() -> void:
	AudioManager.sfx("select")
	Router.goto(Router.STUDENT_PROFILE_PATH, "slide")


## ## MY ACCOUNT
##
## Who is signed in on this device, in student words: the name and the
## permanent Student ID used at login. No sync status, no connection
## plumbing - synchronization is automatic and invisible.
##
## The plate used to carry the SAME header as the profile plate beside it, and
## the same name and Student ID under it, so the row read as one card printed
## twice. It now carries the account title and says who is signed in, which is
## what it actually holds.
func _class_card(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("section_account"), "cloud", k)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	p.add_child(body)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", int(maxf(2.0, 3.0 * k)))
	body.add_child(col)

	var active_name: String = GameState.student_name.strip_edges()
	if active_name.is_empty():
		active_name = Localization.t("profile_not_set")
	# The name and the grade/section are the profile plate's job. This plate adds
	# the one fact that plate does not carry: which account the device is on.
	col.add_child(_caption(Localization.tf("signed_in_as", [active_name]),
		ThemeFactory.fs("small", k), Color("4E5F78"), &"regular"))

	var profile_id: String = GameState.current_profile_local_id()
	var code: String = Profiles.student_code_for(profile_id) \
		if not profile_id.is_empty() else ""
	var id_text: String = "%s: %s" % [Localization.t("student_id_label"), code] \
		if not code.is_empty() else Localization.t("setup_student_id")
	col.add_child(_caption(id_text,
		ThemeFactory.fs("small", k),
		ThemeFactory.COLORS["success_700"] if not code.is_empty() else Color("6B7A8F"),
		&"bold" if not code.is_empty() else &"regular"))
	return p


## ## DISPLAY
##
## Text size and language, side by side on a wide board and one above the other
## on a narrow one. Selected options are blue with a tick, as in the reference.
func _display_card(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("section_display"), "text_size", k)
	var pane_w: float = _pane_w(470.0, 2)
	var wide: bool = pane_w >= 545.0

	var body: BoxContainer
	if wide:
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
		body = hb
	else:
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", int(maxf(6.0, 9.0 * k)))
		body = vb
	p.add_child(body)

	var group_w: float = (pane_w - 20.0 * k) * 0.5 if wide else pane_w
	body.add_child(_text_size_group(k, group_w))
	if wide:
		body.add_child(_divider(k))
	body.add_child(_language_group(k, group_w))
	return p


func _text_size_group(k: float, group_w: float) -> VBoxContainer:
	var g := VBoxContainer.new()
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	g.add_child(head)
	head.add_child(_head_glyph("text_size", k))
	head.add_child(_caption(Localization.t("text_size"), ThemeFactory.fs("body", k),
		AdventurePanel.INK, &"black"))

	var current := TextScale.setting()
	var plates: Array = []
	for size in TextScale.STEPS:
		var selected: bool = str(size) == current
		var b: Button = AdventurePanel.option(Localization.t(size), selected, k)
		var want := str(size)
		b.pressed.connect(func() -> void:
			AudioManager.sfx("select")
			TextScale.apply(want)
			_rebuild())
		plates.append(b)
	var cols: int = _best_cols(plates, group_w, k)
	g.add_child(_plate_grid(plates, cols, k))
	return g


func _language_group(k: float, group_w: float) -> VBoxContainer:
	var g := VBoxContainer.new()
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	g.add_child(head)
	head.add_child(_head_glyph("language", k))
	head.add_child(_caption(Localization.t("language"), ThemeFactory.fs("body", k),
		AdventurePanel.INK, &"black"))

	var current := Localization.current_language
	var plates: Array = []
	for lang in ["en", "tl"]:
		var selected: bool = lang == current
		var label_text := Localization.t("english") if lang == "en" \
			else Localization.t("tagalog")
		var b: Button = AdventurePanel.option(label_text, selected, k)
		var want := str(lang)
		b.pressed.connect(func() -> void:
			AudioManager.sfx("select")
			Localization.set_language(want)
			_rebuild())
		plates.append(b)
	g.add_child(_plate_grid(plates, _best_cols(plates, group_w, k), k))
	return g


## ## TEACHER'S VOICE
##
## The narration runs at a teacher's pace by default; this is the one place a
## learner changes it, and the change applies to every word the app says.
func _voice_card(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("section_voice"), "speaker", k)
	var vb := VBoxContainer.new()
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	p.add_child(vb)

	var pane_w: float = _pane_w(470.0, 2)
	var plates: Array = []
	for entry in [["slow", "voice_slow"], ["normal", "voice_normal"],
			["fast", "voice_fast"]]:
		var key := str(entry[0])
		var selected: bool = key == AudioManager.speech_speed_key
		var b: Button = AdventurePanel.option(Localization.t(str(entry[1])),
			selected, k)
		b.pressed.connect(func() -> void:
			AudioManager.sfx("select")
			AudioManager.set_speech_speed(key)
			_rebuild())
		plates.append(b)
	vb.add_child(_plate_grid(plates,
		_best_cols(plates, pane_w - 40.0 * k, k), k))

	# The QnVoice Filipino neural voice. Turning it off sends Filipino
	# narration back to the platform fallback; the English teacher is
	# unaffected either way.
	var tgl: Button = AdventurePanel.option(Localization.t("qnvoice_toggle"),
		AudioManager.voxcpm_enabled(), k)
	tgl.pressed.connect(func() -> void:
		AudioManager.sfx("select")
		AudioManager.set_voxcpm_enabled(not AudioManager.voxcpm_enabled())
	)
	vb.add_child(tgl)
	var desc := _caption(Localization.t("qnvoice_desc"),
		ThemeFactory.fs("tiny", k), Color("6B7A8F"), &"regular")
	desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# This caption is a full sentence, and at the largest text size it is wider
	# than a short phone frame. Without wrapping it reports its whole sentence as
	# its MINIMUM width, which pushes the whole Settings page past the right edge
	# (and every control in it with it) instead of reflowing onto a second line.
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(desc)
	# Filipino pronunciation is a bundled recording bank generated with the
	# approved VoxCPM2 voice during development. No download, no model import,
	# no internet and no inference on the phone for fixed educational content.
	_neural_status_label = null
	var st: Dictionary = AudioManager.neural_android_status() if AudioManager.has_method("neural_android_status") else {}
	if bool(st.get("is_android", false)):
		var st_lbl := _caption(
			"Filipino pronunciation is bundled in this app — tap a Tagalog word or definition to hear it. No model download, no file import, no internet needed.",
			ThemeFactory.fs("tiny", k), Color("9AA6B2"), &"regular")
		st_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		st_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.add_child(st_lbl)
		_neural_status_label = st_lbl
	return p


func _on_neural_import_status(text: String) -> void:
	if is_instance_valid(_neural_status_label):
		_neural_status_label.text = text
		_neural_status_label.add_theme_color_override("font_color", Color("D97706"))


func _on_neural_import_finished(ok: bool, message: String) -> void:
	if is_instance_valid(_neural_status_label):
		_neural_status_label.text = message
		_neural_status_label.add_theme_color_override("font_color",
			Color("9AA6B2") if ok else Color("B91C1C"))
	# Refresh the card so the button returns to idle and the status line shows
	# the freshly verified files.
	if is_inside_tree():
		_rebuild()


func _on_neural_download_status(text: String) -> void:
	if is_instance_valid(_neural_status_label):
		_neural_status_label.text = text
		_neural_status_label.add_theme_color_override("font_color", Color("D97706"))


func _on_neural_download_progress(file: String, done: int, total: int) -> void:
	if not is_instance_valid(_neural_status_label):
		return
	var pct := 0
	if total > 0:
		pct = int(100.0 * float(done) / float(total))
	_neural_status_label.text = "Downloading %s: %d%% (%d / %d MB). Keep the app open." % [
		file, pct, done / 1048576, total / 1048576]


func _on_neural_download_finished(ok: bool, message: String) -> void:
	if is_instance_valid(_neural_status_label):
		_neural_status_label.text = message
		_neural_status_label.add_theme_color_override("font_color",
			Color("9AA6B2") if ok else Color("B91C1C"))
	if is_inside_tree():
		_rebuild()


## ## AUDIO & MOTION
##
## One wide board. First row: Music, Sound Effects, Animations and Graphics
## Quality, each with its own pictogram, a one-line description and its
## control. Second row: Master / Music / SFX volume sliders (applied live to
## the audio buses) and a MUTE ALL switch on the master bus. Every audio
## change applies immediately and is persisted. The quality picker keeps its
## existing three levels and their existing behaviour.
func _audio_card(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("section_audio"), "sliders", k)
	var pane_w: float = _view_w() - maxf(60.0, 90.0 * k)
	var cols: int = 4 if pane_w >= 980.0 else (2 if pane_w >= 520.0 else 1)
	var grid := GridContainer.new()
	grid.columns = cols
	grid.add_theme_constant_override("h_separation", int(maxf(8.0, 14.0 * k)))
	grid.add_theme_constant_override("v_separation", int(maxf(8.0, 12.0 * k)))
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_child(grid)

	grid.add_child(_toggle_column(Localization.t("music"),
		Localization.t("music_desc"), "music_enabled", "music", k))
	grid.add_child(_toggle_column(Localization.t("sound_effects"),
		Localization.t("sfx_desc"), "sfx_enabled", "speaker", k))
	grid.add_child(_toggle_column(Localization.t("animations"),
		Localization.t("anim_desc"), "animations_enabled", "animation", k))
	grid.add_child(_volume_column(Localization.t("master_volume"),
		Localization.t("master_volume_desc"), "master_volume", "sliders", k))
	grid.add_child(_volume_column(Localization.t("music_volume"),
		Localization.t("music_volume_desc"), "music_volume", "music", k))
	grid.add_child(_volume_column(Localization.t("sfx_volume"),
		Localization.t("sfx_volume_desc"), "sfx_volume", "speaker", k))
	grid.add_child(_volume_column(Localization.t("voice_volume"),
		Localization.t("voice_volume_desc"), "voice_volume", "speaker", k))
	grid.add_child(_quality_column(k))
	grid.add_child(_mute_column(k))
	return p


## A volume slider column: glyph + title + one-line description + an HSlider
## and a live percentage. Drags apply immediately through AudioManager, which
## persists them; releasing the drag plays a click so the SFX level can be
## auditioned. The slider is a real control, not a decoration - every change
## reaches the audio buses before the next frame is drawn.
func _volume_column(title: String, desc: String, key: String, glyph_kind: String,
		k: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	col.add_child(head)
	head.add_child(_head_glyph(glyph_kind, k))
	head.add_child(_caption(title, ThemeFactory.fs("body", k), AdventurePanel.INK,
		&"black"))

	var sub := _caption(desc, ThemeFactory.fs("tiny", k), Color("6B7A8F"), &"regular")
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(sub)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.custom_minimum_size = Vector2(0, 2)
	col.add_child(spacer)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(8.0, 10.0 * k)))
	col.add_child(row)
	var slider := HSlider.new()
	var start: float = AudioManager.master_volume()
	match key:
		"music_volume":
			start = AudioManager.music_volume()
		"sfx_volume":
			start = AudioManager.sfx_volume()
		"voice_volume":
			start = AudioManager.voice_volume()
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 1.0
	slider.value = start
	slider.custom_minimum_size = Vector2(0, maxf(18.0, 22.0 * k))
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	slider.focus_mode = Control.FOCUS_NONE
	row.add_child(slider)
	var val := _caption("%d%%" % int(round(start)),
		ThemeFactory.fs("tiny", k), ThemeFactory.COLORS["blue_600"], &"bold")
	val.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	val.custom_minimum_size = Vector2(maxf(34.0, 40.0 * k), 0)
	row.add_child(val)
	slider.value_changed.connect(func(v: float) -> void:
		val.text = "%d%%" % int(round(v))
		match key:
			"master_volume":
				AudioManager.set_master_volume(v)
			"music_volume":
				AudioManager.set_music_volume(v)
			"sfx_volume":
				AudioManager.set_sfx_volume(v)
			"voice_volume":
				AudioManager.set_voice_volume(v)
	)
	slider.drag_ended.connect(func(value_changed: bool) -> void:
		if value_changed:
			AudioManager.sfx("click")
	)
	return col


## The MUTE ALL toggle. Unlike the per-bus sliders it silences the master bus
## itself, so every sound - music, effects and narration - goes quiet while
## it is on. Persists immediately like every other audio setting.
func _mute_column(k: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	col.add_child(head)
	head.add_child(_head_glyph("quit", k))
	head.add_child(_caption(Localization.t("mute_all"), ThemeFactory.fs("body", k),
		AdventurePanel.INK, &"black"))

	var sub := _caption(Localization.t("mute_all_desc"), ThemeFactory.fs("tiny", k),
		Color("6B7A8F"), &"regular")
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(sub)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.custom_minimum_size = Vector2(0, 2)
	col.add_child(spacer)

	var mute_toggle := UIKit.toggle_switch(AudioManager.is_muted())
	mute_toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	mute_toggle.toggled.connect(func(pressed: bool) -> void:
		AudioManager.set_mute_all(pressed)
	)
	col.add_child(mute_toggle)
	return col


func _toggle_column(title: String, desc: String, key: String, glyph_kind: String,
		k: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	col.add_child(head)
	head.add_child(_head_glyph(glyph_kind, k))
	head.add_child(_caption(title, ThemeFactory.fs("body", k), AdventurePanel.INK,
		&"black"))

	var sub := _caption(desc, ThemeFactory.fs("tiny", k), Color("6B7A8F"), &"regular")
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(sub)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.custom_minimum_size = Vector2(0, 2)
	col.add_child(spacer)

	var enabled: bool = bool(SaveStore.get_setting(key, true))
	var toggle := UIKit.toggle_switch(enabled)
	toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	toggle.toggled.connect(func(pressed: bool) -> void:
		SaveStore.set_setting(key, pressed)
		if key == "music_enabled":
			AudioManager.set_music_enabled(pressed)
		elif key == "sfx_enabled":
			AudioManager.set_sfx_enabled(pressed)
		elif key == "animations_enabled":
			Motion.set_enabled(pressed)
	)
	col.add_child(toggle)
	return col


func _quality_column(k: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", int(maxf(3.0, 5.0 * k)))

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", int(maxf(4.0, 6.0 * k)))
	col.add_child(head)
	head.add_child(_head_glyph("trophy", k))
	head.add_child(_caption(Localization.t("quality"), ThemeFactory.fs("body", k),
		AdventurePanel.INK, &"black"))

	var sub := _caption(Localization.t("quality_desc"), ThemeFactory.fs("tiny", k),
		Color("6B7A8F"), &"regular")
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(sub)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.custom_minimum_size = Vector2(0, 2)
	col.add_child(spacer)

	var current: int = Quality.level()
	var picker: OptionButton = AdventurePanel.quality_picker(current, k)
	picker.name = "QualityPicker"
	for lv in [Quality.Level.LOW, Quality.Level.MEDIUM, Quality.Level.HIGH]:
		picker.add_item(Quality.label_for(int(lv)), int(lv))
	picker.select(current)
	picker.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	picker.item_selected.connect(func(index: int) -> void:
		var want: int = picker.get_item_id(index)
		if want == Quality.level():
			return
		AudioManager.sfx("select")
		Quality.set_level(want)
		_rebuild())
	col.add_child(picker)
	return col


## A painted vertical rule between two groups inside one board.
func _divider(k: float) -> ColorRect:
	var line := ColorRect.new()
	line.color = Color(AdventurePanel.BOARD_EDGE, 0.55)
	line.custom_minimum_size = Vector2(maxf(1.0, 1.5 * k), 0)
	line.size_flags_vertical = Control.SIZE_EXPAND_FILL
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line


func _head_glyph(kind: String, k: float) -> Control:
	var g := AdventurePanel.Glyph.new()
	g.kind = kind
	g.color = AdventurePanel.INK
	g.stroke = maxf(1.4, 1.8 * k)
	var side: float = maxf(14.0, 18.0 * k)
	g.custom_minimum_size = Vector2(side, side)
	g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return g


## PROGRESS & BADGES. Progress has TWO entry points by design: this row, and the
## header icon on the Learning Hub, which is why its back destination is
## remembered rather than declared - see `Router.DYNAMIC_RETURN`.
func _progress_panel(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("progress_badges"), "trophy", k)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(maxf(8.0, 12.0 * k)))
	p.add_child(row)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(col)
	var desc := _caption(Localization.t("progress_badges_desc"),
		ThemeFactory.fs("small", k), Color("4E5F78"), &"regular")
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(desc)

	var b: Button = AdventurePanel.action(Localization.t("view_progress"),
		"trophy", k)
	b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, maxf(104.0, 128.0 * k))
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.set_meta("goto", "progress")
	b.pressed.connect(_on_open_progress)
	row.add_child(b)
	return p


func _on_open_progress() -> void:
	AudioManager.sfx("select")
	Router.goto(Router.PROGRESS_PATH, "slide")





## WHAT THIS IS: the app's name and version, and the two facts a teacher or a
## parent asks for.
func _about_card(k: float) -> AdventurePanel:
	var p := AdventurePanel.make(Localization.t("section_about"), "star", k)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", int(maxf(1.0, 2.0 * k)))
	p.add_child(col)

	col.add_child(_caption(Localization.t("app_name"),
		ThemeFactory.fs("body", k), AdventurePanel.INK, &"black"))
	var version: String = str(ProjectSettings.get_setting(
		"application/config/version", "1.1"))
	var bank: String = str(ProjectSettings.get_setting(
		"application/config/np_bank_version", "v2-official-150"))
	var facts := _caption(
		"%s  %s  %s" % [Localization.t("about_version") % [version],
			Localization.t("about_bank") % [bank],
			Localization.t("about_voice_bundled")],
		ThemeFactory.fs("tiny", k), Color("6B7A8F"), &"regular")
	facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(facts)
	var note := _caption(Localization.t("about_offline"), ThemeFactory.fs("tiny", k),
		Color("6B7A8F"), &"regular")
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(note)
	# Required by the QnVoice voice-reference licence when its generated speech
	# is shipped. Keep this visible in the app, not only in an audit report.
	var cite := _caption(
		"Filipino voice: QnVoice VoxCPM2. Asis, O. P. (2026). Offline Filipino Speech on iOS with Quantized VoxCPM2 [Preprint]. Zenodo. https://doi.org/10.5281/zenodo.24022272",
		ThemeFactory.fs("tiny", k), Color("6B7A8F"), &"regular")
	cite.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cite.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(cite)
	return p


## The single exit control: leave Settings for the screen that opened it.
##
## `Router.go_back` resolves the remembered origin (and its own safe fallback),
## so this handler never needs to know which screen that was. The second branch
## is unreachable while the Router contract holds, but a menu with one exit must
## not be capable of doing nothing if that contract is ever broken.
func _on_back() -> void:
	AudioManager.sfx("back")
	var left: bool = await Router.go_back("slide")
	if not left:
		Router.goto(Router.SETTINGS_FALLBACK_PATH, "slide")


## RESET TO DEFAULT. It restores the text size - the one display preference a
## learner can move without noticing, and the one this plate has always reset.
## Progress is untouched.
func _on_reset_default() -> void:
	AudioManager.sfx("select")
	TextScale.apply("normal")
	_rebuild()


## Text size and language change the look of every screen, so this screen is
## rebuilt in place rather than routed away and back.
##
## The outgoing children are DETACHED, not merely freed. `queue_free()` leaves a
## node in its parent until the end of the frame, so the old page was still
## `get_child(0)` when `_find_vb` walked the children below.
func _rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_build()
	await get_tree().process_frame
	# Two plates in the same frame each start a rebuild, so the coroutine from
	# the first resumes against children the second already detached, and the
	# screen can be freed outright. Both are handled here rather than trusting
	# the resume.
	if not is_inside_tree():
		return
	var vb := _find_vb(self)
	if vb != null:
		Motion.screen_enter(vb)


func _find_vb(node: Node) -> VBoxContainer:
	for c in node.get_children():
		if c is VBoxContainer:
			return c as VBoxContainer
		var found := _find_vb(c)
		if found != null:
			return found
	return null


## LOG OUT confirmation. CANCEL keeps playing; LOG OUT clears the
## authenticated session (progress and pending uploads stay safely on
## this device under their owner) and returns to the login screen.
## Synchronization continues automatically in the background.
func _on_logout() -> void:
	AudioManager.sfx("confirm")
	var popup := Popups.confirm_dialog(
		Localization.t("logout_confirm_title"),
		Localization.t("logout_confirm_desc"),
		Localization.t("logout_action"),
		func() -> void:
			AudioManager.sfx("click")
			Profiles.logout()
			Router.reset_history()
			Router.goto(Router.STUDENT_LOGIN_PATH, "fade"),
		Localization.t("cancel"),
		"quit",
		"coral"
	)
	popup.set_meta("logout_dialog", true)
	Router.show_popup(popup)
