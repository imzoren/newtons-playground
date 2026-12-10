extends Control

## SELECT LAWS - the Newton's Playground adventure world map.
##
## This is the first stage of the learning flow, so there is deliberately no
## Back control: Back would replay the daily Concept the learner has just read.
## Android Back is handled by the Router as a root (exit confirmation).
##
## =========================================================================
## WHAT THE SCREEN IS
## =========================================================================
##
## One illustrated 2D world, not three floating menu cards:
##
##   AdventureWorldMap   the valley - teal sky, layered mountains, jungle
##                       shore, floating grassy islands, a fitted stone road
##                       and the foreground Newton stands on. Scenery only,
##                       every node ignores the mouse.
##   LawIslandCard       ONE per law: the painted sign on its island, with the
##                       ordinal banner, name, subtitle, physics illustration
##                       and state plate. It IS the Button; the tap target has
##                       not moved from where the old cards were.
##   header              the shared masthead mounted on an illustrated plaque,
##                       with the Settings gear unchanged.
##   mascot              the approved project-owned 2D Newton, on a foreground
##                       rock, gently breathing.
##
## The screen reads REAL game state through the same calls the old cards used:
## `GameState.is_law_unlocked` and `GameState.completed_laws`. Nothing about
## progression, unlocks, XP, sessions, storage or navigation is re-implemented
## here. Tapping an open destination does exactly what tapping an old card did:
## set the law and open that law's Session Select.
##
## Layout is computed from the viewport on every resize: the three signs sit in
## three columns, staggered like the reference (low, high, low), and their
## islands are hung from the same rectangles. That is what keeps the world and
## the controls together on 568x320 and on a 20:9 phone.

var _selected: String = ""
var _cards: Array[LawIslandCard] = []
var _map: Control
var _world: AdventureWorldMap
var _mascot: TextureRect
var _mascot_tween: Tween
var _traveling: bool = false

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_selected = _first_unlocked()
	_build()

func _k() -> float:
	return clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)

## The destination the map lights up.
##
## Prefer the first UNFINISHED law the learner can enter: after the First Law
## is complete, the map should point at the Second, not glow around the one
## already finished. This is presentation only - it never unlocks anything and
## never changes which laws the game considers open.
func _first_unlocked() -> String:
	var first_open: String = ""
	for law in ContentDB.LAWS:
		var law_id := str(law.id)
		if not GameState.is_law_unlocked(law_id):
			continue
		if first_open.is_empty():
			first_open = law_id
		if law_id not in GameState.completed_laws:
			return law_id
	return first_open if not first_open.is_empty() else "first"

func _build() -> void:
	var k: float = _k()

	# The shared light world stays underneath as the base material; the full
	# adventure painting is layered over it. Keeping the shared field means the
	# screen still inherits the same background language as the rest of the app.
	WorldScene.field(self, k, false, false)

	_world = AdventureWorldMap.new()
	_world.k = k
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_world)

	var page := VBoxContainer.new()
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	page.add_theme_constant_override("separation", 0)
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(page)

	var top := MarginContainer.new()
	top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var side: int = int(maxf(12.0, get_viewport_rect().size.x * 0.025))
	top.add_theme_constant_override("margin_left", side)
	top.add_theme_constant_override("margin_right", side)
	top.add_theme_constant_override("margin_top", int(maxf(7.0, 13.0 * k)))
	top.add_theme_constant_override("margin_bottom", 0)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(top)
	# No Back control: this is the first stage of the learning flow. The plaque
	# is the shared masthead mounted on the adventure board.
	var header_opts := {"back": false}
	header_opts["plaque"] = true
	top.add_child(WorldScene.masthead(Localization.t("select_laws"),
		Localization.t("app_name"), k, header_opts))

	# The map owns the destination signs and the mascot. It ignores the mouse
	# itself; its Button children do not.
	_map = Control.new()
	_map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_map.clip_contents = false
	page.add_child(_map)
	_map.resized.connect(_layout_map)

	_mascot = TextureRect.new()
	_mascot.texture = load("res://assets/branding/mascot/mascot_user_transparent.png")
	_mascot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mascot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_mascot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mascot.modulate.a = 0.96
	_map.add_child(_mascot)

	for i in ContentDB.LAWS.size():
		var law: Dictionary = ContentDB.LAWS[i]
		var law_id := str(law.id)
		var card := LawIslandCard.new()
		card.setup(law, law_id, int(_state_for(law_id)), law_id == _selected, k)
		card.set_meta("law_id", law_id)
		card.pressed.connect(_on_law_pressed.bind(law_id, card))
		# Small, coordinated press and hover feedback without taking away focus
		# or the pointer cursor the card already sets.
		card.button_down.connect(func() -> void: Motion.button_press(card, 0.975))
		card.button_up.connect(func() -> void: Motion.button_release(card, 0.975))
		card.mouse_entered.connect(func() -> void: Motion.button_hover(card, 1.012))
		card.mouse_exited.connect(func() -> void: Motion.button_unhover(card))
		_map.add_child(card)
		_cards.append(card)
		Motion.card_enter(card, 0.10 + float(i) * 0.09)

	# One frame for the VBox to give the map its real height, then place.
	await get_tree().process_frame
	if not is_inside_tree():
		return
	_layout_map()
	_animate_mascot()

## Places the three destinations, the mascot and the world's islands.
##
## Columns are derived, not hard-coded: the three signs can never overlap
## because they are never given overlapping rectangles. The stagger comes from
## the reference (first low, second high, third low). The mascot gets a reserved
## corner BELOW every sign's bottom edge, so it cannot cover a title, a state
## plate or a tap target at any aspect ratio.
func _layout_map() -> void:
	if _map == null or _cards.is_empty():
		return
	var area: Vector2 = _map.size
	if area.x < 80.0 or area.y < 60.0:
		return
	var k: float = _k()
	var w: float = area.x
	var h: float = area.y

	var pad_x: float = maxf(10.0, w * 0.035)
	# A real gap between destinations: the road has to be SEEN crossing it, not
	# hidden behind three signs placed shoulder to shoulder.
	var gap: float = maxf(10.0, w * 0.045)
	var usable: float = w - pad_x * 2.0
	var cell: float = usable / 3.0
	var card_w: float = minf(cell - gap, 410.0 * k)

	var mascot_d: float = clampf(minf(w, h) * 0.21, 50.0, 168.0)
	var mascot_margin: float = maxf(4.0, w * 0.012)
	var mascot_y: float = h - mascot_d - maxf(2.0, h * 0.006)
	_mascot.size = Vector2(mascot_d, mascot_d)
	_mascot.custom_minimum_size = Vector2(mascot_d, mascot_d)
	_mascot.position = Vector2(mascot_margin, mascot_y)

	var top_limit: float = maxf(3.0, h * 0.010)
	var bottom_limit: float = maxf(top_limit + 80.0,
		mascot_y - maxf(5.0, h * 0.012))
	# The lower third of the map belongs to the world: island ledges, the stone
	# road, the water and the foreground. The signs sit ABOVE it, so the map is
	# visible as a place rather than hidden behind three boards.
	var slot_bottom: float = minf(bottom_limit, h * 0.735)
	var band: float = maxf(80.0, slot_bottom - top_limit)
	# On a short frame the title wraps to two lines and the column needs more
	# height than the proportional size would give it; the compact floor is the
	# measured minimum, not a guess. There is always room for it in `band` at
	# the smallest supported landscape frame (568x320).
	var min_h: float = 174.0 if h < 400.0 else maxf(138.0, 140.0 * k)
	var card_h: float = clampf(band * 0.66, min_h, 320.0 * k)
	card_h = minf(card_h, band)

	var low_center: float = slot_bottom - card_h * 0.5
	var high_center: float = maxf(top_limit + card_h * 0.5 + h * 0.01,
		low_center - card_h * 0.23)
	var centers := [low_center, high_center, low_center]

	var rects: Array[Rect2] = []
	for i in _cards.size():
		var card: LawIslandCard = _cards[i]
		var cx: float = pad_x + cell * (float(i) + 0.5)
		card.size = Vector2(card_w, card_h)
		var actual: Vector2 = card.size
		var y: float = clampf(float(centers[i]) - actual.y * 0.5,
			top_limit, maxf(top_limit, bottom_limit - actual.y))
		card.position = Vector2(cx - actual.x * 0.5, y)
		rects.append(Rect2(card.position, card.size))

	var origin: Vector2 = _map.global_position
	var world_rects: Array[Rect2] = []
	for r in rects:
		world_rects.append(Rect2(origin + r.position, r.size))
	var mascot_world := Rect2(origin + _mascot.position, _mascot.size)
	var active: int = 0
	for i in _cards.size():
		if _cards[i].law_id == _selected:
			active = i
	_world.k = k
	_world.set_layout(world_rects, mascot_world, active)
	_animate_mascot()

## Gentle idle float + breath for the mascot.
##
## Position only, never scale: a tweened scale on the TextureRect would fight
## the layout on resize and can look like a pulse rather than breathing. The
## two properties are killed and rebuilt on every relayout, and skipped
## entirely when animations are off.
func _animate_mascot() -> void:
	if _mascot == null:
		return
	if _mascot_tween != null and _mascot_tween.is_valid():
		_mascot_tween.kill()
	if not Motion.enabled() or not Quality.ambient_enabled:
		return
	var base: float = _mascot.position.y
	_mascot_tween = create_tween().set_loops()
	_mascot_tween.set_trans(Tween.TRANS_SINE)
	_mascot_tween.set_ease(Tween.EASE_IN_OUT)
	_mascot_tween.tween_property(_mascot, "position:y", base - 4.0, 2.6)
	_mascot_tween.tween_property(_mascot, "position:y", base, 2.6)

func _state_for(law_id: String) -> RefKit.LawState:
	if law_id in GameState.completed_laws:
		return RefKit.LawState.COMPLETE
	if GameState.is_law_unlocked(law_id):
		return RefKit.LawState.UNLOCKED
	return RefKit.LawState.LOCKED

## Tapping a destination IS the selection. Locked islands do not navigate;
## they explain the real rule the app enforces, using the same rule string the
## Progress screen shows.
func _on_law_pressed(law_id: String, card: Button) -> void:
	if _traveling:
		return
	if not GameState.is_law_unlocked(law_id):
		AudioManager.sfx("lock")
		Motion.shake(card, 6.0, 0.28)
		# The compact blue LOCKED LESSON notice, naming the REAL requirement.
		# This used to be a generic toast whose only text was the rule sentence;
		# a learner could not tell how much of the previous law was left. The
		# notice is built from the same completion record the gate reads, so it
		# cannot disagree with what will actually unlock the sign.
		Popups.locked_notice(_locked_message(law_id), _k())
		return
	_proceed_to(law_id, card)

## What the learner still has to finish before this law opens.
##
## Reads the previous law from the content order, then counts that law's
## REQUIRED sessions against the saved completion record - the same two sources
## `GameState.is_law_unlocked` uses. Falls back to the plain rule sentence when
## there is no previous law (the First Law is always open, so this only covers a
## malformed route).
func _locked_message(law_id: String) -> String:
	var idx: int = -1
	for i in ContentDB.LAWS.size():
		if str(ContentDB.LAWS[i].id) == law_id:
			idx = i
			break
	if idx <= 0:
		return Localization.t("unlock_rule")
	var prev_id := str(ContentDB.LAWS[idx - 1].id)
	var required: Array = ContentDB.required_sessions_for_law(prev_id)
	if required.is_empty():
		return Localization.t("unlock_rule")
	var done: int = 0
	for s in required:
		if GameState.is_session_complete(int(s)):
			done += 1
	return Localization.tf3("unlock_needs_sessions", required.size(), done, required.size())

## Opens a law's session selection, carrying the law.
##
## Unchanged from the previous Select Laws screen: the session is chosen on the
## next screen, because a law is two or three different sessions.
func _proceed_to(law_id: String, card: Button) -> void:
	AudioManager.sfx("select")
	GameState.set_current_law(law_id)
	if card != null:
		Motion.card_select(card)
	_traveling = true
	await get_tree().create_timer(0.16).timeout
	if not is_inside_tree():
		return
	Router.goto("%s?law=%s" % [Router.SESSION_SELECT_PATH, law_id], "scale")
