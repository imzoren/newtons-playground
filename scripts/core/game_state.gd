extends Node

signal xp_changed(new_xp: int)
signal badge_unlocked(badge_id: String)
signal law_completed(law_id: String)
signal profile_changed

var student_name: String = ""
var student_section: String = ""
var student_grade: String = "Grade 9"
## The bundled avatar the learner chose, as `avatar01` ... `avatar32`.
##
## Persisted in `user://student_profile.json` (see `ProfileStore`) and mirrored
## into `savegame.json` so nothing that still reads the old key sees a profile
## without an avatar. It is deterministic: a learner who never picked one gets
## the default, never a fresh random character on every launch.
var student_avatar: String = ProfileStore.DEFAULT_AVATAR
var total_xp: int = 0
var has_profile: bool = false

var completed_laws: Array[String] = []
var completed_simulations: Array[String] = []
## Law ids the learner may open. The First Law is always available.
##
## A law opens when every REQUIRED session of the law before it is complete. The
## reference Progress screen states a points rule ("Score 70 points or more"), and
## that rule was what was implemented first; it was farmable - replaying a session
## paid the marginal improvement each time, so attempts, not understanding, opened
## the next law. The points ladder is gone and completion is the gate.
##
## `refresh_unlocks()` is called from `complete_session`, so finishing a law's last
## required session is what opens the next one. Nothing else has to remember to do it.
var unlocked_laws: Array[String] = ["first"]
var unlocked_badges: Array[String] = []
var quiz_best: Dictionary = {}
## Sessions passed, by session number as a string. Drives the Progress screen's
## per-law bars and the badge conditions.
var completed_sessions: Array[String] = []
## Sessions whose completion celebration has already been presented. This is
## PRESENTATION state only; the authoritative completion record is
## `completed_sessions`, and the modal never changes either the record or the
## unlock rules.
var presented_completions: Array[String] = []
var word_of_day_done: Array[String] = []
var word_of_day_streak: int = 0
var last_word_day: String = ""
var concept_day_seen: bool = false
## Sessions whose Discussion has been completed, as session-number strings.
##
## This is the PROGRESSION gate for a session's assessment: the Quiz / Progress
## Check cannot be entered until `is_discussion_complete(session)` is true.
##
## The array predates page tracking, so a save written by an earlier build is
## trusted as-is: a Discussion recorded as completed before this build stays
## completed, rather than being reclosed because its page record is absent.
var discussion_completed: Array[String] = []

## Discussion pages read, by session-number string -> Array of page indices.
##
## A Discussion counts as complete only when every required page has been read,
## not when the reader was merely opened. The page list is persisted so a
## learner can close the app part way through a lesson and find the pages they
## had already read still recorded.
##
## Page indices are zero-based and run 0..DISCUSSION_PAGE_COUNT-1. The old
## `discussion_completed` key remains the single source of truth for whether a
## Discussion is complete; this dictionary records how far a partial one got.
var discussion_pages: Dictionary = {}

## Transient state for returning from a simulation opened from a Discussion
## lesson. Not persisted; cleared on restore and on reset.
var discussion_return_page: int = -1
var discussion_return_scroll: int = 0
var discussion_return_pending: bool = false

func clear_discussion_return() -> void:
	discussion_return_page = -1
	discussion_return_scroll = 0
	discussion_return_pending = false

## The required pages of every official Discussion.
##
## `discussion.gd` presents exactly this many pages. It is declared here rather
## than in the screen because it is a PROGRESSION rule: "read all pages" is
## what unlocks the assessment, and the rule must not change because a layout
## edit changed the reader.
const DISCUSSION_PAGE_COUNT := 5

## Lock reasons reported by `activity_lock_reason()`. UI code maps these to
## localised copy rather than GameState depending on the localisation table.
const LOCK_REASON_SESSION := "session"
const LOCK_REASON_DISCUSSION := "discussion"

signal law_unlocked(law_id: String)

## The law order the unlock threshold walks.
const LAW_ORDER := ["first", "second", "third"]

## Points needed for EACH step of the ladder, from the reference Progress screen:
## "Score 70 points or more to unlock the next law." Each law needs another 70
## beyond the last, so the ladder is 0 / 70 / 140 rather than 70 unlocking both.
const UNLOCK_POINTS := 70

## Percentage on a session's quiz that used to count as a pass.
##
## Retained only so old saves that reference it keep parsing. It gates NOTHING: a
## session is complete on a perfect score, which `is_perfect_run` and
## `complete_session` enforce, and this constant is no longer read by any live code
## path.
const SESSION_PASS_PCT := 60

## Points required to open `law_id`. The First Law is free.
static func unlock_threshold_for(law_id: String) -> int:
	var i: int = LAW_ORDER.find(law_id)
	return maxi(0, i) * UNLOCK_POINTS

## Total points the ladder needs before every law is open.
static func max_unlock_threshold() -> int:
	return maxi(0, LAW_ORDER.size() - 1) * UNLOCK_POINTS

## The law the learner is currently working inside (section 7). Set when a law is
## chosen on Select Laws, cleared on the way back out to the onboarding screens so
## nothing outside a law flow ever inherits a stale law context.
var current_law: String = ""
## The session inside that law. Every activity is per-session, so it travels with
## the law rather than being re-guessed on each screen.
var current_session: int = 0

## The learning approach the learner picked on the Choices screen, as one of the
## four reference labels' ids: `recall`, `integrate`, `synthesize`, `execute`.
##
## ## Why this is session state and not saved state
##
## It answers "what did this learner say they wanted to do on the way in?", which
## is true for the current visit and false tomorrow. Persisting it would mean
## arriving at a law's Law Hub days later and finding one card still flagged as
## the chosen approach from a run they have forgotten. So it is deliberately NOT
## written to `SaveStore`, and it is cleared on reset along with the law context.
var learning_mode: String = ""

## Records the approach chosen on the Choices screen.
##
## Ignores anything that is not one of the four known ids rather than storing it,
## so a bad route parameter cannot leave the Law Hub highlighting a card that
## does not exist.
func set_learning_mode(mode_id: String) -> void:
	for row in ContentDB.CHOICE_ROWS:
		if str((row as Dictionary).get("id", "")) == mode_id:
			learning_mode = mode_id
			return
	learning_mode = ""

## The approach to highlight on the Law Hub, or "" when the learner has not
## chosen one - in which case no card is emphasised.
func chosen_mode() -> String:
	return learning_mode

func clear_learning_mode() -> void:
	learning_mode = ""

# ---------------------------------------------------------------- identity
## Device identity that SURVIVES a progress reset.
##
## Kept in its own file, `user://identity.json`, and read through `SaveStore`'s
## settings channel for coalescing but with its own key namespace, so that
## `reset_progress()` - which clears every `savegame.json` game-state key -
## cannot wipe it.
##
## ## What belongs here
##
## The pseudonymous `student_uid` that assessment attempts are linked to, and
## (in a later phase) the class code and roster label a teacher issued. These
## are properties of the DEVICE and of the association a teacher made with it,
## not of the learner's game progress.
##
## ## Why it must not be in `savegame.json`
##
## If a learner's uid were written under `savegame.json`, "Reset progress" would
## delete it and the next run would mint a fresh one - orphaning every attempt
## already recorded against the old id, and making a teacher's roster silently
## split one student across two rows. Keeping it separate makes the reset
## boundary explicit and testable.
##
## Nothing in here is personal data: the uid is random and derived from
## nothing. A name entered on the Student Information screen stays in
## `savegame.json` and is NOT identity data.

const IDENTITY_PATH := "user://identity.json"

var _identity: Dictionary = {}
var _identity_loaded: bool = false

## True while this process must not read or write the real identity file.
##
## ## WHY THIS EXISTS - IT WAS A REAL INCIDENT, NOT A HYPOTHETICAL
##
## `SaveStore` and `AttemptStore` have each had an isolation flag since Phase 2
## and Phase 3C respectively. `identity.json` did not, and every write to it went
## straight to `user://`.
##
## That is harmless for the app itself - it is one file it owns. It is NOT
## harmless for a HARNESS: a headless run whose `user://` resolved to the real
## application directory overwrote the developer's own device uid with the test
## value the harness had set. The uid is a random 24-hex string, so the
## original was not recoverable from a hash of the file.
##
## The fix is the same shape as the other two stores: an isolation mode, armed by
## `DevTools` for every harness, that makes the in-memory dictionary the state
## and stops any file being touched. Nothing legitimate writes identity.json
## during a harness run - the value is set once and then read - so this costs no
## harness capability.
var _identity_isolated: bool = false

## Runs this process against memory only: identity.json is never read or written.
func begin_isolated() -> void:
	_identity_isolated = true

## Leaves isolated mode. Not called by any harness today; it exists so the
## persistence section of a future harness can prove the on-disk path the same way
## `AttemptStore.end_isolated` does.
func end_isolated() -> void:
	_identity_isolated = false
	_identity_loaded = false

## Identity values that belong to a TEST HARNESS and must never be used as a real
## device identity.
##
## ## WHY THIS LIST EXISTS
##
## A harness wrote `tst-uid-00000000000000000000000001` into a real installation's
## `identity.json` (see the incident note on `_identity_isolated`). The
## isolation flag now stops it happening again, but the file on that device still
## holds the value, and there is no way to recover the uid it replaced - it was
## random and only a hash of the old file was kept.
##
## So rather than leaving a test literal to sit in a learner's install being
## copied into every future attempt id, the app REJECTS a known test value on
## load and lets the existing generator mint a fresh random uid through the
## ordinary first-use path. Nothing is invented and nothing is hardcoded: the
## replacement is generated exactly the way a fresh install's would be.
##
## ## ATTEMPTS ALREADY ON THE DEVICE KEEP THEIR ORIGINAL VALUE
##
## Every attempt record carries the `student_uid` that was current when it was
## written, and the log is append-only - nothing rewrites a record. So the old
## attempts keep the ORIGINAL uid and the new uid starts from here. The log
## therefore contains two uids, which is a continuity break worth documenting
## rather than hiding. See doc/identity-continuity.md.
const TEST_IDENTITY_VALUES := [
	"tst-uid-00000000000000000000000001",
	"deadbeefcafe000011112222",
	"old-uid",
	"SENTINELUID0000000000000000000001",
]

## Prefixes a harness uses for a throwaway uid. Matched rather than enumerated,
## because a harness that invents a new literal each run would otherwise slip
## past a fixed list.
const TEST_IDENTITY_PREFIXES := ["tst-uid-", "tst-dev-uid-"]

## True when a stored uid is recognisably a harness value.
static func is_test_identity(value: String) -> bool:
	if value.is_empty():
		return false
	if TEST_IDENTITY_VALUES.has(value):
		return true
	for prefix in TEST_IDENTITY_PREFIXES:
		if value.begins_with(prefix):
			return true
	return false

## Set when a stored test identity was discarded on load. Diagnostics only, and
## deliberately a count rather than the value: this string is read by screens
## that get pasted into bug reports.
var discarded_test_identity: bool = false

func _ensure_identity_loaded() -> void:
	if _identity_loaded:
		return
	_identity_loaded = true
	if _identity_isolated:
		return
	if FileAccess.file_exists(IDENTITY_PATH):
		var file := FileAccess.open(IDENTITY_PATH, FileAccess.READ)
		if file != null:
			var text := file.get_as_text()
			file.close()
			if not text.strip_edges().is_empty():
				var parsed: Variant = JSON.parse_string(text)
				if typeof(parsed) == TYPE_DICTIONARY:
					_identity = parsed as Dictionary
	_discard_test_identity()

## Drops a harness-supplied uid from the loaded identity, IN MEMORY ONLY.
##
## Memory only on purpose: the file keeps whatever it had until the next
## `set_identity` writes, so simply running the app does not itself modify a
## file. The next first use of the identity - `AttemptStore._student_uid` -
## finds it empty and mints a proper random one through the ordinary path,
## which is what persists the repair.
##
## Any `device_credential` left in the file by an older build is ignored by
## this build and is left on disk untouched: it is not read anywhere anymore,
## and deleting data we no longer understand is not the right way to retire a
## feature.
func _discard_test_identity() -> void:
	var stored := str(_identity.get("student_uid", ""))
	if not is_test_identity(stored):
		return
	discarded_test_identity = true
	_identity.erase("student_uid")
	push_warning("GameState: the stored device identity was a test-harness "
		+ "value and has been discarded. A fresh random one will be generated "
		+ "on next use. Attempts already recorded keep the identity they were "
		+ "written with; see doc/identity-continuity.md.")

## An identity value, or `fallback` when it has not been set.
func get_identity(key: String, fallback):
	_ensure_identity_loaded()
	return _identity.get(key, fallback)

## Sets an identity value and writes the file immediately.
##
## Forced rather than coalesced: this is written once per device and never
## written again, so there is no burst to coalesce, and a crash before it hit
## the disk would mint a DIFFERENT uid on next launch - orphaning whatever had
## been recorded against the first one.
func set_identity(key: String, value) -> void:
	_ensure_identity_loaded()
	_identity[key] = value
	if _identity_isolated:
		# The in-memory dictionary IS the state. Writing here is what overwrote a
		# developer's real device uid from a harness run; see the isolation note
		# on `_identity_isolated`.
		return
	var payload: String = JSON.stringify(_identity, "  ")
	if payload.is_empty():
		push_warning("GameState: could not serialise identity.json.")
		return
	var tmp := FileAccess.open(IDENTITY_PATH + ".tmp", FileAccess.WRITE)
	if tmp == null:
		push_warning("GameState: could not open identity.json.tmp for writing.")
		return
	tmp.store_string(payload)
	tmp.close()
	if DirAccess.rename_absolute(IDENTITY_PATH + ".tmp", IDENTITY_PATH) != OK:
		DirAccess.remove_absolute(IDENTITY_PATH + ".tmp")
		push_warning("GameState: could not write identity.json.")

func _ready() -> void:
	load_game()
	# Session gate, evaluated after every autoload's _ready (DevTools sets
	# harness isolation in its own _ready, which runs after this one): in a
	# real run with no authenticated student, memory is cleared so a
	# restart never silently resumes whoever played last. Deferred so the
	# isolation check sees the final harness state. Internal reloads
	# (switch_to, file repairs) are ungated - their callers set the session.
	call_deferred("_apply_boot_session_gate")


func _apply_boot_session_gate() -> void:
	if SaveStore.is_isolated():
		return
	var profiles_node: Node = get_node_or_null("/root/Profiles")
	if profiles_node != null and profiles_node.has_method("has_logged_in_session") \
			and not bool(profiles_node.call("has_logged_in_session")):
		_clear_memory_state()
		profile_changed.emit()

## Makes `law_id` the active context for every subsequent activity screen.
func set_current_law(law_id: String) -> void:
	current_law = law_id
	if current_session <= 0:
		current_session = ContentDB.resolve_session(law_id, 1)

## Sets the session inside the active law, clamped to one that law owns.
func set_current_session(session_no: int) -> void:
	current_session = ContentDB.resolve_session(current_law, session_no)

## Leaves law context, returning to an onboarding or global screen.
func clear_current_law() -> void:
	current_law = ""
	current_session = 0

## The law an activity screen should treat as its parent. Falls back to the
## First Law so a screen can always resolve a back target.
func resolve_law(law_id: String = "") -> String:
	var want := law_id
	if want.is_empty():
		want = str(Router.nav_params.get("law", ""))
	if want.is_empty():
		want = current_law
	if want.is_empty():
		want = "first"
	return want

## The session an activity screen should use, from the route first and then the
## active context, clamped to one the resolved law actually owns.
func resolve_session(session_no: int = 0) -> int:
	var law: String = resolve_law()
	var want: int = session_no
	if want <= 0:
		want = int(Router.nav_params.get("session", 0))
	if want <= 0:
		want = current_session
	return ContentDB.resolve_session(law, want if want > 0 else 1)

## Creates the profile from the onboarding form.
##
## The signature is deliberately unchanged: nine screens and the harnesses call
## it, and onboarding is still the first-run path. What is new is that the same
## write now reaches `ProfileStore`, so a profile created here is the same object
## the Settings editor reads and edits. The grade is normalised (`9` and
## `Grade 9` both become `Grade 9`) because the selector only offers the latter.
func create_profile(p_name: String, p_section: String, p_grade: String = "Grade 9") -> void:
	student_name = p_name.strip_edges()
	student_section = p_section.strip_edges()
	student_grade = ProfileStore.normalize_grade(p_grade)
	if not ProfileStore.is_valid_avatar(student_avatar):
		student_avatar = ProfileStore.DEFAULT_AVATAR
	has_profile = true
	_persist_profile()
	profile_changed.emit()
	grant_badge("first_step")
	# The profile index is the canonical list of students on this device; keep
	# it in step with the profile that was just created.
	_sync_profile_index()

## Saves an edit made on the Student Profile screen. Called ONLY when the learner
## confirms; the screen keeps its working copy in the inputs until then.
##
## Returns false when the supplied data cannot form a profile (an empty name, in
## practice), leaving both the in-memory profile and the files untouched.
func update_profile(p_name: String, p_grade: String, p_section: String,
		p_avatar: String) -> bool:
	var clean: Dictionary = ProfileStore.sanitize({
		"student_name": p_name,
		"grade_level": p_grade,
		"section": p_section,
		"avatar_id": p_avatar,
	})
	if clean.is_empty():
		return false
	# File first. A failed write must not leave the screen showing a profile the
	# next launch will not find, so memory is only advanced once the file exists.
	if not ProfileStore.save_profile(str(clean["student_name"]),
			str(clean["grade_level"]), str(clean["section"]),
			str(clean["avatar_id"])):
		return false
	student_name = str(clean["student_name"])
	student_grade = str(clean["grade_level"])
	student_section = str(clean["section"])
	student_avatar = str(clean["avatar_id"])
	has_profile = true
	_persist_to_savegame()
	profile_changed.emit()
	_sync_profile_index()
	return true

## Clears the local profile while leaving progress, badges and XP alone.
##
## This is the profile screen's own RESET, and it is distinct from
## `reset_progress()` on purpose: a learner who wants to remove their name should
## not lose their lessons. `reset_progress()` calls this as one step of a much
## larger clearing operation.
func reset_profile() -> void:
	student_name = ""
	student_section = ""
	student_grade = ProfileStore.DEFAULT_GRADE
	student_avatar = ProfileStore.DEFAULT_AVATAR
	has_profile = false
	SaveStore.set_data("student_name", "")
	SaveStore.set_data("student_section", "")
	SaveStore.set_data("student_grade", ProfileStore.DEFAULT_GRADE)
	SaveStore.set_data("student_avatar", ProfileStore.DEFAULT_AVATAR)
	SaveStore.set_data("has_profile", false)
	ProfileStore.clear_profile()
	profile_changed.emit()

## Writes the current identity to both stores. Kept private so every mutator goes
## through one place and the two files cannot disagree about which profile exists.
func _persist_profile() -> void:
	_persist_to_savegame()
	if has_profile and not student_name.is_empty():
		ProfileStore.save_profile(student_name, student_grade, student_section,
			student_avatar)

## The savegame mirror of the profile. `ProfileStore` is authoritative, but these
## keys are still written because older screens and the reset contract read them;
## removing them would make two builds on one device disagree.
func _persist_to_savegame() -> void:
	SaveStore.set_data("student_name", student_name)
	SaveStore.set_data("student_section", student_section)
	SaveStore.set_data("student_grade", student_grade)
	SaveStore.set_data("student_avatar", student_avatar)
	SaveStore.set_data("has_profile", has_profile)


func add_xp(amount: int) -> void:
	total_xp += amount
	SaveStore.set_data("total_xp", total_xp)
	xp_changed.emit(total_xp)
	# Unlocking is a completion rule, not a points rule, so this is belt and
	# braces: `refresh_unlocks()` is called from `complete_session`, which is
	# where the gate actually moves. It is called here too because XP is still
	# shown alongside progress and a caller that only ever adds XP should not
	# leave the law list stale.
	refresh_unlocks()

## Opens every law whose prerequisite is met, and reports each one the first time
## it opens. Idempotent: calling it when nothing changed does nothing and
## persists nothing.
##
## ## The rule is completion, not points
##
## A law opens when every REQUIRED session of the law before it is complete. The
## First Law is always open.
##
## This replaced a POINTS ladder (0 / 70 / 140 XP). The points ladder was
## farmable: a learner who replayed a session three times earned the marginal
## improvement each time and opened all three laws without ever scoring perfectly
## on anything. Opening a law was never intended to be purchasable with attempts,
## so it is now gated on the thing that actually demonstrates learning.
func refresh_unlocks() -> void:
	var changed: bool = false
	for law_id in LAW_ORDER:
		if law_id in unlocked_laws:
			continue
		if not law_prereq_met(law_id):
			continue
		unlocked_laws.append(law_id)
		changed = true
		law_unlocked.emit(law_id)
	if changed:
		SaveStore.set_data("unlocked_laws", unlocked_laws)

## Whether the law BEFORE `law_id` has all its required sessions complete.
##
## The First Law has no predecessor and is always available, which is the existing
## onboarding rule and is unchanged.
func law_prereq_met(law_id: String) -> bool:
	var i: int = LAW_ORDER.find(law_id)
	if i <= 0:
		return true
	return law_sessions_complete(str(LAW_ORDER[i - 1]))

## Points still needed for the next locked law, or 0 when they are all open.
## Drives the Progress screen's "Score 70 points or more" line.
##
## Retained for the Progress screen's existing copy, but it no longer gates
## anything: `law_prereq_met` does. When the ladder is what blocks the learner it
## returns the real shortfall, and when it is a session that is unfinished it
## returns 0 so the screen can say so instead of naming a number that is not the
## obstacle.
func points_to_next_unlock() -> int:
	for law_id in LAW_ORDER:
		if law_id in unlocked_laws:
			continue
		if law_prereq_met(law_id):
			continue
		var prev_i: int = LAW_ORDER.find(law_id)
		if prev_i > 0:
			return 0
		return maxi(0, unlock_threshold_for(law_id) - total_xp)
	return 0

func next_locked_law() -> String:
	for law_id in LAW_ORDER:
		if not (law_id in unlocked_laws):
			return law_id
	return ""

func grant_badge(badge_id: String) -> void:
	if badge_id in unlocked_badges:
		return
	unlocked_badges.append(badge_id)
	SaveStore.set_data("unlocked_badges", unlocked_badges)
	var badge: Dictionary = _badge_def(badge_id)
	if badge.size() > 0:
		add_xp(int(badge.xp))
	badge_unlocked.emit(badge_id)

func _badge_def(badge_id: String) -> Dictionary:
	for b in ContentDB.BADGES:
		if b.id == badge_id:
			return b
	return {}

## Records a completed session and awards that law's badge the first time it
## is earned.
##
## ## A session is complete when the Progress Check is FINISHED, not when it is
## scored well.
##
## The rule is "every question answered, whatever the score". Ten of ten, seven
## of ten and one of ten all complete the session; a learner who exits before the
## last question does not. `is_complete_run()` is the check, and this function
## re-checks rather than trusting the caller's numbers.
##
## This replaced BOTH earlier rules. First a sixty-per-cent pass mark, which
## walked a learner through every session on partial marks; then perfect-only,
## which meant a single unlucky question could strand someone on the same ten
## questions indefinitely. Neither measured what the session is actually for:
## having engaged with the whole assessment.
##
## Note what this does NOT do. The SCORE is still recorded, the best score is
## still best-only, every answer - right and wrong - is still kept in the
## attempt history, and the perfect-score badge is still only for a clean run.
## Completion, score and history are three separate facts and they stay separate.
##
## Returns true when this call was the one that completed the session, so a
## caller paying a reward can tell a first completion from a repeat.
func complete_session(session_no: int, correct: int = -1, total: int = -1) -> bool:
	if not is_complete_run(session_no, correct, total):
		return false
	# THE LEARNING GATE. A session's assessment may only complete after that
	# session's Discussion is complete. The quiz screen refuses the route, the
	# cards show the lock, and this check is the third layer: a caller that
	# reaches the state directly still cannot bank an assessment it has not
	# earned.
	#
	# This is deliberately NOT `mark_discussion` here. Completing an assessment
	# must never manufacture a Discussion completion, which is what the old
	# call did: it marked the lecture as complete because the quiz had finished.
	if not is_discussion_complete(session_no):
		return false
	var key := str(session_no)
	if key in completed_sessions:
		# Replay. The attempt is still appended to the history and the best score
		# still updates; what must not happen is a second completion flag, a
		# second law badge or a second unlock.
		return false
	completed_sessions.append(key)
	SaveStore.set_data("completed_sessions", completed_sessions)
	var law_id: String = ContentDB.law_for_session(session_no)
	# The badge belongs to the LAW, so it is only awarded once that law's required
	# sessions are all complete.
	if law_sessions_complete(law_id):
		var badge: String = str(ContentDB.BADGE_BY_LAW.get(law_id, ""))
		if not badge.is_empty():
			grant_badge(badge)
		if not (law_id in completed_laws):
			completed_laws.append(law_id)
			SaveStore.set_data("completed_laws", completed_laws)
			law_completed.emit(law_id)
	# Completion is what opens laws, so the list is re-derived here rather than
	# being left for the next `add_xp` to notice.
	refresh_unlocks()
	return true

## Whether a run counts as a FINISHED Progress Check for its session.
##
## Three conditions, all required:
##
##   1. the session has questions at all - a session with no assessment can never
##      be completed, and must never unlock anything
##   2. the run answered exactly as many questions as the session has, which is
##      how "finished" is distinguished from "abandoned part way through"
##   3. the score is within range, so a malformed caller cannot complete a
##      session with a negative or impossible count
##
## The score itself is deliberately NOT a condition. That is the whole change.
func is_complete_run(session_no: int, correct: int, total: int) -> bool:
	var want: int = ContentDB.question_count_for_session(session_no)
	if want <= 0:
		# A session with no approved questions has no assessment to finish.
		return false
	if total != want:
		# Abandoned part way through, or a padded set that was not the real one.
		return false
	if correct < 0 or correct > total:
		return false
	return true

## Whether a run is a PERFECT score for its session: all ten, all correct.
##
## This is NOT the completion rule - see `is_complete_run()`. It is kept because
## the perfect-score badge and the stored attempt's `perfect` field are both
## about the SCORE, which is a different fact from having finished.
##
## `correct` and `total` are the run's own numbers when the caller has them. With
## no numbers this falls back to the session's recorded best, which is what a
## caller that only knows a session number uses - and re-checking against the
## recorded best keeps this function honest about what the save actually holds
## rather than what a caller claims.
func is_perfect_run(session_no: int, correct: int = -1, total: int = -1) -> bool:
	if correct < 0 or total <= 0:
		# No run supplied: the session's own best has to have been perfect.
		return quiz_best_for(session_no) >= 100
	var want: int = ContentDB.question_count_for_session(session_no)
	if want > 0 and total != want:
		# A short or padded question set is not a perfect assessment of anything.
		return false
	return correct == total and total > 0

## Whether every REQUIRED session of a law is complete.
##
## "Required" means the session has an assessment to complete. All eight
## official sessions do, so with the approved content this is every session of
## the law. The word "required" is still the right one: a session with no
## questions could never be completed, and gating a law on one would deadlock
## the progression - so a future data file that omitted a session would drop it
## from the requirement rather than lock the level behind it.
func law_sessions_complete(law_id: String) -> bool:
	for s in ContentDB.required_sessions_for_law(law_id):
		if not (str(int(s)) in completed_sessions):
			return false
	return true

func is_law_unlocked(law_id: String) -> bool:
	return law_id in unlocked_laws

func unlocked_law_count() -> int:
	return unlocked_laws.size()

func is_session_complete(session_no: int) -> bool:
	return str(session_no) in completed_sessions

## Whether every REQUIRED session of every law is complete.
##
## Used by the completion celebration to choose between "continue to the next
## session" and the final "all sessions complete" state. It reads the same
## required-session sets as the unlock rules, so it cannot disagree with them.
func all_sessions_complete() -> bool:
	for law_id in LAW_ORDER:
		for s in ContentDB.required_sessions_for_law(law_id):
			if not (str(int(s)) in completed_sessions):
				return false
	return true

## The session a learner should continue to after `session_no`, or 0 when the
## ladder is finished or no next session is currently eligible.
##
## This NEVER unlocks anything. It only reports a session that the existing
## progression rules already allow:
##
##   - the next content-bearing session of the same law, when it is playable
##     (which completing the current session is what makes it); then
##   - the first playable session of the next law, when that law is unlocked;
##   - 0 otherwise.
##
## The returned session is passed straight to `Router.choices_path`, so the
## shortcut lands on the next session's Learning Hub rather than on a quiz, and
## a learner still goes through Session Select's successors in the normal way.
func next_session_after(session_no: int) -> int:
	var law_id := ContentDB.law_for_session(session_no)
	var owned := ContentDB.sessions_for_law(law_id)
	var idx := owned.find(session_no)
	if idx >= 0:
		for i in range(idx + 1, owned.size()):
			var n := int(owned[i])
			if ContentDB.session_has_content(n) and is_session_playable(n):
				return n
	var law_idx := LAW_ORDER.find(law_id)
	if law_idx >= 0:
		for j in range(law_idx + 1, LAW_ORDER.size()):
			var next_law := str(LAW_ORDER[j])
			if not is_law_unlocked(next_law):
				continue
			var next_sessions := ContentDB.sessions_for_law(next_law)
			if next_sessions.is_empty():
				continue
			var first := int(next_sessions[0])
			if ContentDB.session_has_content(first) and is_session_playable(first):
				return first
	return 0

## Marks the completion celebration for `session_no` as shown. Idempotent:
## the second call returns false and writes nothing.
func mark_completion_presented(session_no: int) -> bool:
	var key := str(session_no)
	if key in presented_completions:
		return false
	presented_completions.append(key)
	SaveStore.set_data("presented_completions", presented_completions)
	return true

## Whether the completion celebration for `session_no` has already been shown.
func was_completion_presented(session_no: int) -> bool:
	return str(session_no) in presented_completions

## Whether a session may be entered at all.
##
## Two independent gates, both of which must pass:
##
##   1. The LAW it belongs to is unlocked. The First Law is always open; the Second
##      opens when the First's required sessions are all complete, and the Third the
##      same way after the Second.
##
##   2. Every REQUIRED session before it in the same law is complete. Session 1 of a
##      law has no predecessor, so it is available as soon as the law is.
##
## Derived from `completed_sessions` rather than stored separately, so it cannot
## drift from the record that drives the Progress bars, and it persists for free.
## Opening a session never unlocks the next one - only completing it does.
##
## The predecessor is the previous REQUIRED session, not simply `session_no - 1`.
## A session with no assessment can never be completed, so treating it as a
## prerequisite would deadlock the levels behind it: session 6 would never
## open, and with it the whole of the Third Law. With the official content every
## session has its assessment, so this skips nothing today.
func is_session_unlocked(session_no: int) -> bool:
	var law_id := ContentDB.law_for_session(session_no)
	if not is_law_unlocked(law_id):
		return false
	for s in ContentDB.sessions_for_law(law_id):
		var n := int(s)
		if n >= session_no:
			break
		if not ContentDB.session_has_content(n):
			continue
		if not is_session_complete(n):
			return false
	return true

## Whether a session can actually be PLAYED: unlocked, and carrying content.
##
## All eight official sessions carry their own Progress Check, so with the
## approved content this is the same as "unlocked". The content half of the
## test stays because a session with no questions would open an empty
## assessment.
func is_session_playable(session_no: int) -> bool:
	return is_session_unlocked(session_no) and ContentDB.session_has_content(session_no)

## The first session of a law that is both unlocked and playable - the level a
## learner lands on when they pick a law they have not finished.
func next_playable_session(law_id: String) -> int:
	for s in ContentDB.sessions_for_law(law_id):
		if is_session_playable(int(s)):
			return int(s)
	return int(ContentDB.sessions_for_law(law_id)[0])

## How much of a law the learner has finished, 0..1, across its two sessions.
## How much of a law the learner has finished, 0..1.
##
## Over the law's REQUIRED sessions, so the bar, `law_sessions_complete` and the
## unlock rule all read the same set. Mixing the two would let the bar claim 50%
## of a law whose progress had just opened the next one - a mismatch between what
## the Progress screen reports and what the progression actually does.
func law_progress(law_id: String) -> float:
	var owned: Array = ContentDB.required_sessions_for_law(law_id)
	if owned.is_empty():
		return 0.0
	var done: int = 0
	for s in owned:
		if is_session_complete(int(s)):
			done += 1
	return clampf(float(done) / float(owned.size()), 0.0, 1.0)

func complete_simulation(sim_id: String) -> void:
	# Separate completion-only learning-activity record. NOT official Progress
	# Check. No numerical score is invented; `not_scored=true`.
	var session_no: int = current_session
	var law_id: String = sim_id
	if not ["first", "second", "third"].has(law_id):
		law_id = ContentDB.law_for_session(session_no)
	var profile_local_id: String = current_profile_local_id()
	var linked: bool = false
	if has_node("/root/Profiles"):
		linked = Profiles.is_enrolled(profile_local_id)
	var attempt_id: String = LearningActivityStore.make_attempt_id(profile_local_id,
		law_id, session_no, "simulation", int(Time.get_unix_time_from_system() * 1000.0))
	LearningActivityStore.record_completion(attempt_id, law_id, session_no,
		sim_id, "simulation", profile_local_id,
		LearningActivityStore.SYNC_PENDING if linked else LearningActivityStore.SYNC_LOCAL_ONLY,
		-1, int(Time.get_unix_time_from_system() * 1000.0),
		{"sim_id": sim_id, "no_numerical_score": true})
	if linked and has_node("/root/SyncQueue"):
		(get_node("/root/SyncQueue") as Node).call("sync_now")
	if sim_id in completed_simulations:
		return
	completed_simulations.append(sim_id)
	SaveStore.set_data("completed_simulations", completed_simulations)

## Records a run's SCORE for a session, keeping the best. Completion is a
## separate fact and is NOT set here - see `complete_session()`.
##
## `perfect` is re-checked against the session rather than trusted, because the
## caller computes it as `correct == total` and that is `0 == 0` for a session
## with no questions, which would have handed out a perfect-score badge for an
## empty assessment. A session with no questions has nothing to be perfect at.
func record_quiz(session_no: int, score_pct: int, perfect: bool) -> void:
	var key := "quiz_s%d" % session_no
	var prev: int = int(quiz_best.get(key, 0))
	if score_pct > prev:
		quiz_best[key] = score_pct
		SaveStore.set_data("quiz_best", quiz_best)
	if perfect and ContentDB.session_has_content(session_no):
		grant_badge("perfect_score")

## Best percentage for a session, 0 if it has never been taken.
func quiz_best_for(session_no: int) -> int:
	return int(quiz_best.get("quiz_s%d" % session_no, 0))

## Best percentage for a law: the better of its two sessions. The Progress screen
## shows one bar per law, so it needs one number per law.
func quiz_best_for_law(law_id: String) -> int:
	var best: int = 0
	for s in ContentDB.sessions_for_law(law_id):
		best = maxi(best, quiz_best_for(int(s)))
	return best

func mark_concept_day() -> void:
	if concept_day_seen:
		return
	concept_day_seen = true
	SaveStore.set_data("concept_day_seen", true)
	grant_badge("equilibrium_explorer")

func mark_word_of_day(day_key: String) -> void:
	if day_key in word_of_day_done:
		return
	word_of_day_done.append(day_key)
	SaveStore.set_data("word_of_day_done", word_of_day_done)
	var today := _today_key()
	if last_word_day != _yesterday_key(today):
		word_of_day_streak = 1
	else:
		word_of_day_streak += 1
	last_word_day = today
	SaveStore.set_data("word_of_day_streak", word_of_day_streak)
	SaveStore.set_data("last_word_day", last_word_day)

## Whether a session's Discussion has been completed.
##
## The single read every progression check uses. A legacy save with this session
## in `discussion_completed` stays complete even if it has no per-page record.
func is_discussion_complete(session_no: int) -> bool:
	return str(session_no) in discussion_completed

## The page indices read so far for a session, in ascending order.
func discussion_pages_read(session_no: int) -> Array:
	var pages: Array = discussion_pages.get(str(session_no), [])
	return pages.duplicate()

## How many required pages a session's Discussion has left to read.
func discussion_pages_remaining(session_no: int) -> int:
	if is_discussion_complete(session_no):
		return 0
	return maxi(0, DISCUSSION_PAGE_COUNT - discussion_pages_read(session_no).size())

## Records one Discussion page as read.
##
## Returns true when THIS call made the Discussion complete. Completion is
## recorded as soon as the last required page is read, so the assessment unlocks
## without a separate "finish" step that a learner could forget or a route could
## skip. Marking a page twice is a no-op.
##
## Pages outside 0..DISCUSSION_PAGE_COUNT-1 are ignored rather than stored, so a
## malformed route parameter cannot invent a sixth page and complete a lesson.
func mark_discussion_page(session_no: int, page: int) -> bool:
	if page < 0 or page >= DISCUSSION_PAGE_COUNT:
		return false
	if is_discussion_complete(session_no):
		return false
	var key := str(session_no)
	var pages: Array = discussion_pages_read(session_no)
	if not (page in pages):
		pages.append(page)
		pages.sort()
		discussion_pages[key] = pages
		SaveStore.set_data("discussion_pages", discussion_pages)
	if pages.size() >= DISCUSSION_PAGE_COUNT:
		mark_discussion(session_no)
		return true
	return false

## Records a discussion as worked through.
##
## `session_no` is a SESSION number, not a page number - `discussion.gd` passes
## the session it is showing. It used to be written under two incompatible key
## shapes (`"s3"` from the session path, `"0"` from the page path), so the two
## could never collide and the array was unreadable. One shape now.
##
## Idempotent: a second call writes nothing and returns false, so a replay or a
## double DONE cannot create a duplicate progress record. The page record is
## completed alongside it, and the write is flushed immediately: the next screen
## reads this state to decide whether the assessment is open, and a crash between
## the two must not lose the unlock it just granted.
##
## Returns true only when this call recorded a NEW completion.
func mark_discussion(session_no: int) -> bool:
	var key := str(session_no)
	if key in discussion_completed:
		return false
	discussion_completed.append(key)
	var all_pages: Array = []
	for i in DISCUSSION_PAGE_COUNT:
		all_pages.append(i)
	discussion_pages[key] = all_pages
	SaveStore.set_data("discussion_completed", discussion_completed)
	SaveStore.set_data("discussion_pages", discussion_pages)
	SaveStore.flush()
	return true

## Why an activity is locked, or "" when it is open.
##
## Only the Quiz / Progress Check is gated by Discussion completion. The other
## activities keep the access they had; this rule is scoped to the assessment,
## which is the one whose result is recorded against the session.
##
## Session locking is reported first because it is the broader rule: a session
## the learner has not reached is closed regardless of its Discussion.
func activity_lock_reason(session_no: int, activity_id: String) -> String:
	if activity_id != ContentDB.ACTIVITY_QUIZ:
		return ""
	if not is_session_unlocked(session_no):
		return LOCK_REASON_SESSION
	if not is_discussion_complete(session_no):
		return LOCK_REASON_DISCUSSION
	return ""

## Whether an activity may be entered.
func is_activity_unlocked(session_no: int, activity_id: String) -> bool:
	return activity_lock_reason(session_no, activity_id).is_empty()

## Whether the Quiz / Progress Check for a session may be entered.
func is_quiz_unlocked(session_no: int) -> bool:
	return is_activity_unlocked(session_no, ContentDB.ACTIVITY_QUIZ)

# ---------------------------------------------------------------- favorites
##
## Vocabulary favorites, persisted in `settings.json` rather than `savegame.json`.
##
## They live with the preferences on purpose: "Reset progress" clears points,
## laws, sessions and badges, and a learner who starred a handful of terms should
## not lose that because they reset their game. `SaveStore` writes settings through
## the same coalesced timer as progress, so there is no extra write path here.
var favorite_terms: Array[String] = []

func is_term_favorite(term_id: String) -> bool:
	return term_id in favorite_terms

## Toggles a term's star. Returns the new state, so a control can reflect it
## without re-reading the list.
func toggle_term_favorite(term_id: String) -> bool:
	if term_id in favorite_terms:
		favorite_terms.erase(term_id)
		SaveStore.set_setting("favorite_terms", favorite_terms)
		return false
	favorite_terms.append(term_id)
	SaveStore.set_setting("favorite_terms", favorite_terms)
	return true

## The favorited term ids, in the module's own order rather than the order they
## were starred, so the Favorites tab reads like the rest of the browser.
func favorite_term_list() -> Array[String]:
	var out: Array[String] = []
	for t in ContentDB.terms():
		var id := str(t.get("id", ""))
		if not id.is_empty() and id in favorite_terms:
			out.append(id)
	return out

func _today_key() -> String:
	var d := Time.get_date_dict_from_system()
	return "%04d-%02d-%02d" % [d.year, d.month, d.day]

func _yesterday_key(today: String) -> String:
	var d := Time.get_date_dict_from_system()
	d.day -= 1
	var dt := Time.get_datetime_dict_from_unix_time(Time.get_unix_time_from_datetime_dict(d))
	return "%04d-%02d-%02d" % [dt.year, dt.month, dt.day]

## Resets every in-memory student field WITHOUT touching any file.
## Logout uses this: the files (progress, attempts, credentials) all stay
## exactly as they were for that student's next login; only the live
## session identity is cleared so no screen can show the previous
## student's data.
func _clear_memory_state() -> void:
	student_name = ""
	student_section = ""
	student_grade = ProfileStore.DEFAULT_GRADE
	student_avatar = ProfileStore.DEFAULT_AVATAR
	has_profile = false
	total_xp = 0
	completed_laws = []
	completed_sessions = []
	presented_completions = []
	completed_simulations = []
	unlocked_laws = ["first"]
	unlocked_badges = []
	quiz_best = {}
	word_of_day_done = []
	word_of_day_streak = 0
	last_word_day = ""
	concept_day_seen = false
	discussion_completed = []
	discussion_pages = {}


func clear_session_memory() -> void:
	_clear_memory_state()
	profile_changed.emit()


func load_game() -> void:
	student_name = str(SaveStore.get_data("student_name", ""))
	student_section = str(SaveStore.get_data("student_section", ""))
	student_grade = str(SaveStore.get_data("student_grade", ProfileStore.DEFAULT_GRADE))
	student_avatar = str(SaveStore.get_data("student_avatar",
		ProfileStore.DEFAULT_AVATAR))
	total_xp = _safe_int(SaveStore.get_data("total_xp", 0), 0)
	has_profile = bool(SaveStore.get_data("has_profile", false))
	_load_profile_file()
	# A save written by an earlier build may hold a `profile_sync_state` key.
	# It is ignored on purpose: this build persists profiles only.
	completed_laws = _str_array(SaveStore.get_data("completed_laws", []))
	completed_sessions = _str_array(SaveStore.get_data("completed_sessions", []))
	presented_completions = _str_array(SaveStore.get_data("presented_completions", []))
	completed_simulations = _str_array(SaveStore.get_data("completed_simulations", []))
	unlocked_laws = _str_array(SaveStore.get_data("unlocked_laws", ["first"]))
	if unlocked_laws.is_empty():
		unlocked_laws.append("first")
	# Law unlocking is now a COMPLETION rule, not a points rule, so the saved list
	# is trusted no further than the sessions behind it can justify. A save written
	# under the points ladder can hold laws the learner never completed a session
	# in; recomputing here makes `completed_sessions` the single source of truth
	# and closes those laws again rather than carrying the farm forward.
	refresh_unlocks()
	if unlocked_laws != _str_array(SaveStore.get_data("unlocked_laws", ["first"])):
		SaveStore.set_data("unlocked_laws", unlocked_laws)
	unlocked_badges = _str_array(SaveStore.get_data("unlocked_badges", []))
	quiz_best = SaveStore.get_data("quiz_best", {})
	if typeof(quiz_best) != TYPE_DICTIONARY:
		quiz_best = {}
	word_of_day_done = _str_array(SaveStore.get_data("word_of_day_done", []))
	word_of_day_streak = _safe_int(SaveStore.get_data("word_of_day_streak", 0), 0)
	last_word_day = str(SaveStore.get_data("last_word_day", ""))
	concept_day_seen = bool(SaveStore.get_data("concept_day_seen", false))
	discussion_completed = _str_array(SaveStore.get_data("discussion_completed", []))
	discussion_pages = _load_discussion_pages(SaveStore.get_data("discussion_pages", {}))
	favorite_terms = _str_array(SaveStore.get_setting("favorite_terms", []))
	_migrate_save()

## Applies the dedicated profile file on top of the savegame values.
##
## `user://student_profile.json` is the source of truth for name, grade, section
## and avatar. The savegame keys are still read first, because they are what an
## older build wrote and what `reset_progress()` clears; this function then
## upgrades a legacy save by writing the profile file once, and otherwise trusts
## the profile file over the older copy.
##
## A missing or malformed profile file is not an error: an older save is migrated
## from the savegame keys, and a device that has never had a profile simply keeps
## the empty values it already loaded.
func _load_profile_file() -> void:
	var saved: Dictionary = ProfileStore.load_profile()
	if saved.is_empty() and has_profile:
		# Migration path: profiles created before this build have no profile
		# file. Their grade may also be the raw `9` the old form stored, so the
		# sanitiser normalises it as it copies.
		saved = ProfileStore.sanitize({
			"student_name": student_name,
			"grade_level": student_grade,
			"section": student_section,
			"avatar_id": student_avatar,
		})
		if not saved.is_empty():
			student_avatar = str(saved["avatar_id"])
			student_grade = str(saved["grade_level"])
			SaveStore.set_data("student_grade", student_grade)
			SaveStore.set_data("student_avatar", student_avatar)
			ProfileStore.save_profile(student_name, student_grade,
				student_section, student_avatar)
	if saved.is_empty():
		return
	student_name = str(saved["student_name"])
	student_grade = str(saved["grade_level"])
	student_section = str(saved["section"])
	student_avatar = str(saved["avatar_id"])
	has_profile = true

func _str_array(val) -> Array[String]:
	var result: Array[String] = []
	if typeof(val) == TYPE_ARRAY:
		for v in val:
			result.append(str(v))
	return result

## Reads the per-page Discussion record without trusting the save file.
##
## `savegame.json` is only checked at the top level on load, so a truncated,
## hand-edited or foreign file can put any type here. Only valid session keys
## and in-range page indices survive, and duplicates are removed, so the record
## can never claim a page that does not exist or count one twice.
func _load_discussion_pages(val) -> Dictionary:
	var result: Dictionary = {}
	if typeof(val) != TYPE_DICTIONARY:
		return result
	for raw_key in (val as Dictionary).keys():
		var key := str(raw_key).strip_edges()
		if not key.is_valid_int() or int(key) <= 0:
			continue
		var raw_pages: Variant = (val as Dictionary)[raw_key]
		if typeof(raw_pages) != TYPE_ARRAY:
			continue
		var pages: Array = []
		for raw_page in (raw_pages as Array):
			var page: int = _safe_int(raw_page, -1)
			if page < 0 or page >= DISCUSSION_PAGE_COUNT:
				continue
			if not (page in pages):
				pages.append(page)
		if not pages.is_empty():
			pages.sort()
			result[str(int(key))] = pages
	return result

# ---------------------------------------------------------------- migration
## The save-file schema version.
##
## The Third Law grew from two sessions to three, which renumbered its levels
## 5 and 6 to 6 and 7. A save written before that change would otherwise show the
## Third Law with sessions 5 and 6 - neither of which is a real level any more -
## and the learner would lose work they had already done. The version key makes the
## remap run exactly once, on the first load after the upgrade, and never again.
const SAVE_VERSION := 2

func _migrate_save() -> void:
	var version := _safe_int(SaveStore.get_data("save_version", 1), 1)
	if version >= SAVE_VERSION:
		return
	if version < 2:
		_migrate_sessions_to_eight()
	SaveStore.set_data("save_version", SAVE_VERSION)

## Remaps the Third Law's old session numbers onto the new ones.
##
## Idempotent by construction: it only fires when `save_version` is absent or 1,
## and it writes the new version as its last act, so it cannot run twice. The
## mapping is positional rather than content-based - old session 5 becomes new
## session 6, old 6 becomes new 7 - because the two sessions kept their questions
## and only their position in the law changed.
func _migrate_sessions_to_eight() -> void:
	var remap := {"5": "6", "6": "7"}
	var done: Array[String] = []
	for s in completed_sessions:
		done.append(str(remap.get(str(s), str(s))))
	completed_sessions = done
	SaveStore.set_data("completed_sessions", completed_sessions)
	var best: Dictionary = {}
	for key in quiz_best.keys():
		if not str(key).begins_with("quiz_s"):
			continue
		var n := int(str(key).substr(6))
		best["quiz_s%d" % int(remap.get(str(n), str(n)))] = quiz_best[key]
	quiz_best = best
	SaveStore.set_data("quiz_best", quiz_best)

## Reads a number out of the save file without trusting its type.
##
## `savegame.json` is only type-checked at the top level, so a truncated write,
## a hand-edited file or a foreign one can put an Array or a Dictionary where a
## number belongs. `int()` accepts Strings silently but raises "Invalid type in
## function 'int'" on a container, which is an unhandled script error at load -
## i.e. before the first screen is even shown.
func _safe_int(val, fallback: int) -> int:
	match typeof(val):
		TYPE_INT, TYPE_FLOAT:
			return int(val)
		TYPE_STRING:
			if val.is_valid_int():
				return int(val)
			return fallback
		TYPE_BOOL:
			return int(val)
		_:
			return fallback

## Explicitly sets the unlocked law list and persists it.
## Used by the QA capture harness to force the reference padlock state.
func set_unlocked_laws(ids: Array) -> void:
	var clean: Array[String] = []
	for v in ids:
		var s := str(v)
		if not s.is_empty() and not (s in clean):
			clean.append(s)
	if clean.is_empty():
		clean.append("first")
	unlocked_laws = clean
	SaveStore.set_data("unlocked_laws", unlocked_laws)

## Clears the learner's GAME PROGRESS and starts a new run.
##
## ## WHAT A RESET CLEARS (all of `savegame.json`'s game-state keys)
##
##   student_name, student_section, student_grade
##   total_xp, completed_laws, completed_sessions, completed_simulations
##   unlocked_laws, unlocked_badges, quiz_best
##   word_of_day_done, word_of_day_streak, last_word_day
##   concept_day_seen, discussion_completed, has_profile
##
## ## WHAT A RESET LEAVES ALONE
##
##   ## identity.json - the pseudonymous `student_uid`
##   Attempts are linked to this id. If a reset wiped it, the next run would
##   mint a fresh one and orphan every attempt already recorded, silently
##   splitting one learner into two rows in a future teacher dashboard. So
##   identity is written by `GameState.set_identity`, in its own file, and is
##   deliberately NOT touched here. A teacher can re-link a device through the
##   class code rather than by deleting it.
##
##   ## attempts.json - the durable assessment history
##   A progress reset says "start the game again". It does not say "forget what
##   this learner demonstrably did". An attempt cannot be re-earned, and the
##   teacher's view of the class must not change because a learner pressed
##   Reset on their own phone. The attempt log is therefore untouched by this
##   function; `AttemptStore.clear()` is the explicit, separate way to discard
##   it and is NOT reachable from the learner.
##
##   ## settings.json - preferences and favourites
##   Unrelated to game progress by design (see `favorite_terms`).
func reset_progress() -> void:
	student_name = ""
	student_section = ""
	student_grade = ProfileStore.DEFAULT_GRADE
	student_avatar = ProfileStore.DEFAULT_AVATAR
	total_xp = 0
	has_profile = false
	# The profile has its own file, so clearing only the savegame keys would let
	# it come back on the next launch. This is also the shared RESET the Settings
	# panel promises: everything the learner put in is removed.
	ProfileStore.clear_profile()
	completed_laws = []
	completed_sessions = []
	presented_completions = []
	completed_simulations = []
	unlocked_laws = ["first"]
	unlocked_badges = []
	quiz_best = {}
	word_of_day_done = []
	word_of_day_streak = 0
	last_word_day = ""
	concept_day_seen = false
	discussion_completed = []
	discussion_pages = {}
	discussion_return_page = -1
	discussion_return_scroll = 0
	discussion_return_pending = false
	current_law = ""
	current_session = 0
	SaveStore.set_data("student_name", "")
	SaveStore.set_data("student_section", "")
	SaveStore.set_data("student_grade", ProfileStore.DEFAULT_GRADE)
	SaveStore.set_data("student_avatar", ProfileStore.DEFAULT_AVATAR)
	SaveStore.set_data("total_xp", 0)
	SaveStore.set_data("has_profile", false)
	SaveStore.set_data("completed_laws", [])
	SaveStore.set_data("completed_sessions", [])
	SaveStore.set_data("presented_completions", [])
	SaveStore.set_data("completed_simulations", [])
	SaveStore.set_data("unlocked_laws", ["first"])
	SaveStore.set_data("unlocked_badges", [])
	SaveStore.set_data("quiz_best", {})
	SaveStore.set_data("word_of_day_done", [])
	SaveStore.set_data("word_of_day_streak", 0)
	SaveStore.set_data("last_word_day", "")
	SaveStore.set_data("concept_day_seen", false)
	SaveStore.set_data("discussion_completed", [])
	SaveStore.set_data("discussion_pages", {})
	profile_changed.emit()
	# ## THE ACTIVE STUDENT ONLY
	#
	# Every key cleared above lives in the ACTIVE student's own progress file,
	# because `SaveStore` is pointed at that file. No other student's progress
	# is touched, and the shared `attempts.json` history is untouched as well -
	# an attempt is work that cannot be re-earned.
	#
	# The index entry for this student is cleared to match, so switching away
	# and back does not resurrect the name that was just reset.
	_clear_active_profile_index_fields()


## Clears the active student's display details in the profile index.
##
## Called from `reset_progress()` and from `reset_profile()`. It does NOT
## write the legacy profile file - the caller has already done that - it only
## keeps the index in step with it.
func _clear_active_profile_index_fields() -> void:
	if not has_node("/root/Profiles"):
		return
	var id: String = str(Profiles.active_profile_id())
	if id.is_empty():
		return
	Profiles.record_display_fields(id, "", ProfileStore.DEFAULT_GRADE, "",
		ProfileStore.DEFAULT_AVATAR)


## Applies a student's display details to the app's own profile state.
##
## This is what `Profiles` calls when the active student changes: the legacy
## profile file and the savegame mirror are brought in line with the index, so
## every existing screen shows the right student without any of them knowing
## that profiles exist.
func apply_profile_fields(p_name: String, p_grade: String, p_section: String,
		p_avatar: String) -> void:
	student_name = p_name.strip_edges()
	student_grade = ProfileStore.normalize_grade(p_grade)
	student_section = p_section.strip_edges()
	student_avatar = p_avatar if ProfileStore.is_valid_avatar(p_avatar) \
		else ProfileStore.DEFAULT_AVATAR
	has_profile = not student_name.is_empty()
	_persist_to_savegame()
	if has_profile:
		ProfileStore.save_profile(student_name, student_grade, student_section,
			student_avatar)
	else:
		ProfileStore.clear_profile()
	profile_changed.emit()


## Keeps the profile index in step with the profile the app just wrote.
##
## The index is the canonical list of students on this device; the legacy
## profile file is the mirror of the ACTIVE one. This is the one place the
## two are tied together, so they cannot drift apart.
func _sync_profile_index() -> void:
	if not has_node("/root/Profiles"):
		return
	var id: String = str(Profiles.active_profile_id())
	if id.is_empty():
		return
	Profiles.record_display_fields(id, student_name, student_grade,
		student_section, student_avatar)


## The local id of the student whose progress is loaded.
func current_profile_local_id() -> String:
	if not has_node("/root/Profiles"):
		return ""
	return str(Profiles.active_profile_id())
