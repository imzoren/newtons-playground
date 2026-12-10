class_name ProfileStore
extends RefCounted

## Local, offline student-profile persistence.
##
## The profile lives in its own small JSON file (`user://student_profile.json`)
## rather than in `savegame.json` for two reasons:
##
##   1. The profile survives a PROGRESS reset in the story it was written for -
##      a learner editing their name should not have to touch their progress -
##      while `reset_progress()` is the one action that deliberately clears it.
##      Keeping it in its own file makes both behaviours explicit.
##   2. The four profile fields are not part of the scoring record. Losing them
##      must never be able to damage the score, and a corrupt profile must never
##      block `savegame.json` from loading.
##
## ## Shape on disk
##
##   {
##     "student_name": "Ana Cruz",
##     "grade_level": "Grade 10",
##     "section": "10 - Rizal",
##     "avatar_id": "avatar07"
##   }
##
## Only these four keys are written. There is no email, phone number, address,
## birthdate, account id or device id in this file: the feature is deliberately
## local and pseudonymous.
##
## ## Why static
##
## Profile persistence has no per-frame state: every operation is "read the file"
## or "replace the file". A `RefCounted` utility with static functions gives the
## screens and `GameState` one entry point without adding a sixth autoload, and
## without a second object that could drift from the file.
##
## Tests point `_path_override` at a scratch file, exactly as `SaveStore` does
## with `begin_isolated()`, so a verification run can never touch a learner's real
## profile.

const STORAGE_PATH := "user://student_profile.json"

## The number of bundled avatars. `avatar_ids()` is derived from this, so adding
## an avatar means dropping in `avatar33.png` and bumping one constant.
const AVATAR_COUNT := 32
const DEFAULT_AVATAR := "avatar01"

const MAX_NAME_LENGTH := 40
const MAX_SECTION_LENGTH := 40

const DEFAULT_GRADE := "Grade 9"
const GRADES := [
	"Grade 7", "Grade 8", "Grade 9", "Grade 10", "Grade 11", "Grade 12",
]

## Set by the verification harness. Empty means the real `user://` file.
static var _path_override: String = ""
## Runs this process without any profile file I/O.
##
## The dev harnesses (`--test-flow`, `--runtime-verify`, `--capture-qa`, ad-hoc
## captures) drive the real autoloads, and `GameState.reset_progress()` now clears
## the profile file. Without isolation, running a capture or a test on a
## developer's machine would delete their real profile - exactly the incident
## `SaveStore.begin_isolated()` and `GameState.begin_isolated()` exist to prevent.
static var _isolated: bool = false
## The most recent write failure, for the same reason `SaveStore` reports one:
## an unwritable profile must be visible to the screen rather than silent.
static var last_error: String = ""

# ---------------------------------------------------------------- isolation

## Memory-only mode for harnesses: every read is empty and every write succeeds
## without touching disk. `end_isolated()` returns to the real file, which the
## persistence section is allowed to do because its own guard protects it.
static func begin_isolated() -> void:
	_isolated = true
	_path_override = ""
	last_error = ""

static func end_isolated() -> void:
	_isolated = false
	_path_override = ""
	last_error = ""

# ---------------------------------------------------------------- paths

static func storage_path() -> String:
	return _path_override if not _path_override.is_empty() else STORAGE_PATH

## Redirects every read and write to `path`. Tests call this before touching a
## profile and reset it with `clear_storage_override()` afterwards.
static func set_storage_path_override(path: String) -> void:
	_path_override = path

static func clear_storage_override() -> void:
	_path_override = ""

static func has_profile() -> bool:
	return not load_profile().is_empty()

# ---------------------------------------------------------------- avatars

## Every bundled avatar id, in display order: `avatar01` ... `avatar32`.
static func avatar_ids() -> Array[String]:
	var out: Array[String] = []
	for i in range(1, AVATAR_COUNT + 1):
		out.append("avatar%02d" % i)
	return out

static func is_valid_avatar(avatar_id: String) -> bool:
	return avatar_id in avatar_ids()

## Resource path for an avatar, falling back to the default for an unknown id.
## A stale id from a hand-edited file therefore shows a real character rather
## than a blank square or a crash.
static func avatar_path(avatar_id: String) -> String:
	var wanted: String = avatar_id if is_valid_avatar(avatar_id) else DEFAULT_AVATAR
	return "res://assets/avatars/%s.png" % wanted

static func avatar_texture(avatar_id: String) -> Texture2D:
	return load(avatar_path(avatar_id)) as Texture2D

# ---------------------------------------------------------------- grades

## Grade level as the app stores and displays it: `Grade 7` ... `Grade 12`.
##
## Earlier builds stored whatever was typed in the onboarding field - `9`,
## `Grade 9`, ` grade 9 ` were all possible - so loading a legacy save must
## normalise rather than reject. Anything outside the supported range falls back
## to `Grade 9`, the app's existing default, instead of writing a grade no
## selector offers.
static func normalize_grade(raw: String) -> String:
	var digits := ""
	for ch in raw.strip_edges():
		if ch >= "0" and ch <= "9":
			digits += ch
	if digits.is_empty():
		return DEFAULT_GRADE
	var number: int = int(digits)
	if number < 7 or number > 12:
		return DEFAULT_GRADE
	return "Grade %d" % number

# ---------------------------------------------------------------- load / save

## The saved profile, or an empty dictionary when there is none or it cannot be
## trusted. Never throws: a malformed file is treated the same as no file.
static func load_profile() -> Dictionary:
	if _isolated:
		return {}
	var primary: Dictionary = _read_profile(storage_path())
	if not primary.is_empty():
		return primary
	# A crash between the temp write and the rename can leave the primary
	# missing or truncated. The backup is the previous complete profile, so it is
	# a strictly better answer than "no profile" when the learner has one.
	var backup: Dictionary = _read_profile(storage_path() + ".bak")
	if not backup.is_empty():
		last_error = "recovered profile from backup"
		return backup
	return {}

## Writes a complete, validated profile. Returns false and sets `last_error` when
## the write could not be completed; the previous file is left intact.
static func save_profile(name: String, grade: String, section: String,
		avatar_id: String) -> bool:
	last_error = ""
	var data: Dictionary = sanitize({
		"student_name": name,
		"grade_level": grade,
		"section": section,
		"avatar_id": avatar_id,
	})
	if data.is_empty():
		last_error = "a profile needs a non-empty name"
		return false
	if _isolated:
		return true

	var path: String = storage_path()
	# Keep the last good copy before replacing the primary, mirroring SaveStore.
	if FileAccess.file_exists(path):
		var previous: Dictionary = _read_profile(path)
		if not previous.is_empty():
			_write_plain(path + ".bak", previous)
	return _write_plain(path, data)

## Removes the profile and every artefact this store can create beside it.
## Used by the profile screen's RESET and by `GameState.reset_progress()`.
static func clear_profile() -> void:
	last_error = ""
	if _isolated:
		return
	for path in [storage_path(), storage_path() + ".bak",
			storage_path() + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

# ---------------------------------------------------------------- validation

## Coerces an arbitrary dictionary into the exact four-field shape this feature
## owns, or returns `{}` when it does not describe a usable profile.
##
## A missing avatar is NOT a reason to discard the profile: older builds had no
## avatar field at all, and a learner's name and section are worth keeping. The
## default avatar is deterministic, never random.
static func sanitize(raw: Dictionary) -> Dictionary:
	if raw == null or raw.is_empty():
		return {}
	var name: String = str(raw.get("student_name",
		raw.get("name", ""))).strip_edges()
	if name.is_empty():
		return {}
	name = name.substr(0, MAX_NAME_LENGTH)
	var section: String = str(raw.get("section", "")).strip_edges()
	section = section.substr(0, MAX_SECTION_LENGTH)
	var grade_raw: String = str(raw.get("grade_level",
		raw.get("grade", DEFAULT_GRADE)))
	var avatar_raw: String = str(raw.get("avatar_id",
		raw.get("avatar", DEFAULT_AVATAR)))
	if not is_valid_avatar(avatar_raw):
		avatar_raw = DEFAULT_AVATAR
	return {
		"student_name": name,
		"grade_level": normalize_grade(grade_raw),
		"section": section,
		"avatar_id": avatar_raw,
	}

# ---------------------------------------------------------------- internals

static func _read_profile(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		last_error = "could not open %s for reading" % path.get_file()
		return {}
	var text: String = file.get_as_text()
	file.close()
	if text.strip_edges().is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return sanitize(parsed as Dictionary)

static func _write_plain(path: String, data: Dictionary) -> bool:
	var payload: String = JSON.stringify(data, "  ")
	if payload.is_empty():
		last_error = "could not serialise %s" % path.get_file()
		return false
	var tmp := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if tmp == null:
		last_error = "could not open %s.tmp for writing" % path.get_file()
		return false
	tmp.store_string(payload)
	tmp.close()
	var err: int = DirAccess.rename_absolute(path + ".tmp", path)
	if err != OK:
		last_error = "rename failed for %s (error %d)" % [path.get_file(), err]
		DirAccess.remove_absolute(path + ".tmp")
		return false
	return true
