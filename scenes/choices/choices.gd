extends Control

## LEARNING HUB - the game-style destination screen for the learner's current
## law and session.
##
## This is a presentation redesign, not a behaviour change. Every route, lock
## rule, best score, chosen-approach mark, XP total and offline behaviour is the
## one the screen already had:
##
##   VOCABULARY      -> Definitions
##   LECTURE         -> Discussion
##   SIMULATION      -> the law/session simulation
##   PROGRESS CHECK  -> official assessment (Quiz)
##   CHALLENGE       -> Practice Mode setup
##
## What changed is the frame it lives in. The pale dashboard with five white
## cards is gone: the hub is now a clearing in the same 2D adventure world as
## Select Laws and Session Select - teal sky, mountains, forest, grass - with a
## floating parchment banner, cream/gold navigation plates, and five illustrated
## destination portals built from native nodes.
##
## The five doors are `ChoicePortal` cards. The header plates and the banner come
## from `AdventureHud`. The landscape is `LearningHubWorld`. None of the three
## knows anything about laws, sessions or routing; this file owns all of that.

const BACK_ACTION := "back"
const PROGRESS_ICON := "res://assets/icons/lucide/progress.svg"
const SETTINGS_ICON := "res://assets/icons/lucide/settings.svg"
const MASCOT := "res://assets/branding/mascot/mascot_user_transparent.png"

var _k: float = 1.0
var _world: LearningHubWorld
var _stage: Control
var _cards: Array[Button] = []
var _back: Button
var _banner: Control
var _xp: Control
var _progress: Button
var _gear: Button
var _mascot: TextureRect
var _mascot_t: float = 0.0
var _mascot_base: Vector2 = Vector2.ZERO
var _entered: bool = false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_k = clampf(get_viewport_rect().size.y / 720.0, 0.62, 1.0)
	AudioManager.play_music(AudioManager.MUSIC_MENU)
	_build_world()
	_build()
	_animate_in()


func _process(delta: float) -> void:
	if _world != null and is_instance_valid(_world):
		_world.advance_time(delta)
	if _mascot != null and is_instance_valid(_mascot):
		if Motion.enabled() and Quality.ambient_enabled:
			_mascot_t += delta
			_mascot.position.y = _mascot_base.y \
				+ sin(_mascot_t * 1.5) * 3.0 * _k
		else:
			_mascot.position = _mascot_base


# ----------------------------------------------------------------- background

func _build_world() -> void:
	_world = LearningHubWorld.new()
	_world.set_anchors_preset(Control.PRESET_FULL_RECT)
	_world.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_world.k = _k
	add_child(_world)


# ---------------------------------------------------------------------- build

func _build() -> void:
	var k: float = _k
	_stage = Control.new()
	_stage.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)

	_back = AdventureHud.back_plate(k)
	_back.pressed.connect(func() -> void:
		AudioManager.sfx("back")
		Router.go_back("slide"))
	_stage.add_child(_back)

	var greet_sub: String = Localization.t("choose_your_path_sub")
	if not GameState.student_name.strip_edges().is_empty():
		greet_sub = Localization.tf("welcome_back_name",
			GameState.student_name.strip_edges())
	_banner = AdventureHud.banner(Localization.t("choose_your_path"),
		Localization.t("app_name"), k, "", greet_sub)
	_stage.add_child(_banner)

	_xp = AdventureHud.xp_pill(k)
	_stage.add_child(_xp)

	_progress = AdventureHud.icon_plate(PROGRESS_ICON,
		Localization.t("progress_badges"), k)
	_progress.set_meta("goto", "progress")
	_progress.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto(Router.PROGRESS_PATH, "slide"))
	_stage.add_child(_progress)

	_gear = AdventureHud.icon_plate(SETTINGS_ICON, Localization.t("settings"), k)
	_gear.set_meta("goto", "settings")
	_gear.pressed.connect(func() -> void:
		AudioManager.sfx("click")
		Router.goto("res://scenes/settings/settings.tscn", "slide"))
	_stage.add_child(_gear)

	_build_doors(k)
	_build_mascot(k)

	_stage.resized.connect(_layout)
	resized.connect(_layout)
	_layout.call_deferred()


## The five destination portals, in ContentDB's order, with the lock rule, the
## chosen approach and the stored best score the screen has always honoured.
func _build_doors(k: float) -> void:
	var session_no: int = GameState.resolve_session()
	var chosen_mode: String = str(GameState.chosen_mode())
	var stage_no: int = 0
	for row in ContentDB.CHOICE_ROWS:
		var a: Dictionary = row
		stage_no += 1
		var activity_id := str(a.get("id", ""))
		var lock_reason := GameState.activity_lock_reason(session_no, activity_id)
		var lock_text: String = RefKit.activity_lock_message(lock_reason)
		# A sentence under each title, as the reference has: the longer of the two
		# strings the content table already carries for this activity, so the copy
		# stays localised rather than being re-authored in English here.
		var subtitle: String = lock_text if not lock_text.is_empty() \
			else Localization.t(str(a.get("tip", "")))
		var best: int = 0
		if activity_id == ContentDB.ACTIVITY_QUIZ and lock_text.is_empty():
			best = GameState.quiz_best_for(session_no)
		var opts := {
			"lock_reason": lock_reason,
			"best": best,
			"chosen": activity_id == chosen_mode and lock_text.is_empty(),
		}
		var card := ChoicePortal.card(stage_no, activity_id,
			Localization.t(str(a.get("label", ""))), subtitle,
			str(a.get("art", "")), k, Vector2(44.0, 44.0), opts)
		card.set_meta("category", activity_id)
		if lock_text.is_empty():
			card.pressed.connect(_on_door_pressed.bind(activity_id))
		_stage.add_child(card)
		_cards.append(card)


func _build_mascot(k: float) -> void:
	_mascot = TextureRect.new()
	_mascot.name = "Mascot"
	_mascot.texture = load(MASCOT)
	_mascot.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_mascot.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_mascot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mascot.modulate = Color(1, 1, 1, 0.97)
	_stage.add_child(_mascot)


func _animate_in() -> void:
	if _entered:
		return
	_entered = true
	for i in _cards.size():
		Motion.card_enter(_cards[i], 0.05 * float(i))


# --------------------------------------------------------------------- layout

func _layout() -> void:
	if _stage == null or not is_instance_valid(_stage):
		return
	var w: float = size.x
	var h: float = size.y
	if w < 120.0 or h < 90.0 or _cards.is_empty():
		return
	var k: float = _k

	# ---- floating header ---------------------------------------------------
	var side: float = clampf(w * 0.014, 6.0, 22.0)
	var top: float = clampf(h * 0.012, 3.0, 10.0)
	var banner_h: float = clampf(h * 0.165, 52.0, 124.0)
	var plate_h: float = clampf(h * 0.075, 44.0, 54.0)
	var back_w: float = clampf(w * 0.115, 92.0, 168.0)
	var icon_side: float = clampf(h * 0.075, 44.0, 54.0)
	if _back != null:
		plate_h = maxf(plate_h, _back.get_combined_minimum_size().y)
		back_w = maxf(back_w, _back.get_combined_minimum_size().x)
	if _gear != null:
		icon_side = maxf(icon_side, _gear.get_combined_minimum_size().x)
		icon_side = maxf(icon_side, _gear.get_combined_minimum_size().y)
	var gap: float = clampf(w * 0.008, 4.0, 10.0)
	var xp_w: float = _xp.get_combined_minimum_size().x if _xp != null else 0.0
	var right_w: float = icon_side * 2.0 + xp_w + gap * 2.0
	var banner_w: float = clampf(w * 0.460, 236.0, 680.0)
	# Keep a real gutter between the banner and the navigation plates on a
	# short phone frame, so the XP pill never sits under the banner's edge.
	banner_w = minf(banner_w, w - 2.0 * (maxf(back_w, right_w) + side + gap) - 14.0)
	banner_w = maxf(banner_w, 150.0)
	_banner.position = Vector2((w - banner_w) * 0.5, top)
	_banner.size = Vector2(banner_w, banner_h)

	var row_y: float = top + banner_h * 0.30
	_back.position = Vector2(side, row_y + (banner_h * 0.62 - plate_h) * 0.5)
	_back.size = Vector2(back_w, plate_h)

	if _gear != null:
		_gear.position = Vector2(w - side - icon_side, row_y + (banner_h * 0.62 - icon_side) * 0.5)
		_gear.size = Vector2(icon_side, icon_side)
	if _progress != null:
		_progress.position = Vector2(w - side - icon_side * 2.0 - gap,
			row_y + (banner_h * 0.62 - icon_side) * 0.5)
		_progress.size = Vector2(icon_side, icon_side)
	if _xp != null:
		var xp_h: float = maxf(30.0, icon_side * 0.80)
		_xp.position = Vector2(w - side - icon_side * 2.0 - gap * 2.0 - xp_w,
			row_y + (banner_h * 0.62 - xp_h) * 0.5)
		_xp.size = Vector2(xp_w, xp_h)

	# ---- the five portals --------------------------------------------------
	var mascot_d: float = clampf(minf(w, h) * 0.155, 38.0, 118.0)
	var stage_top: float = top + banner_h + clampf(h * 0.020, 3.0, 14.0)
	var stage_bottom: float = h - clampf(h * 0.072, 6.0, 54.0)
	var row_gap: float = clampf(w * 0.010, 5.0, 15.0)
	# Center the full five-card group within the usable width with symmetric
	# margins. The mascot sits in a corner and must not affect centering.
	var margin: float = maxf(side, clampf(w * 0.018, 8.0, 24.0))
	var avail: float = maxf(300.0, w - margin * 2.0)
	var count: int = _cards.size()
	var card_w: float = (avail - row_gap * float(count - 1)) / float(count)
	card_w = maxf(card_w, 62.0)
	var row_w: float = card_w * float(count) + row_gap * float(count - 1)
	var row_x: float = margin + (avail - row_w) * 0.5
	var card_h: float = maxf(120.0, stage_bottom - stage_top)
	card_h = minf(card_h, card_w * 2.95)
	var y0: float = stage_top + maxf(0.0, (stage_bottom - stage_top - card_h) * 0.5)

	for i in count:
		var card: Button = _cards[i]
		card.position = Vector2(row_x + (card_w + row_gap) * float(i), y0)
		card.size = Vector2(card_w, card_h)
		card.pivot_offset = card.size * 0.5

	if _mascot != null:
		_mascot.size = Vector2(mascot_d, mascot_d)
		_mascot.custom_minimum_size = Vector2(mascot_d, mascot_d)
		_mascot_base = Vector2(w - mascot_d - clampf(w * 0.004, 2.0, 6.0),
			h - mascot_d - clampf(h * 0.006, 2.0, 5.0))
		_mascot.position = _mascot_base


# -------------------------------------------------------------------- routing

## Opens one activity. The route, the mode mark and the session carried on it are
## exactly what this screen wrote before the redesign.
func _on_door_pressed(activity_id: String) -> void:
	AudioManager.sfx("select")
	GameState.set_learning_mode(activity_id)
	var law_id: String = GameState.resolve_law()
	var session_no: int = GameState.resolve_session()
	var target: String = ContentDB.activity_scene(law_id, activity_id, session_no)
	if target.is_empty():
		AudioManager.sfx("error")
		return
	Router.goto(target, "scale")
