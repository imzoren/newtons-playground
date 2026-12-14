extends Node

## MULTI-PROFILE STUDENT IDENTITY FOR A SHARED PHONE.
##
## ## WHY THIS EXISTS
##
## One Android phone can be shared by several students. Before this, the device
## had exactly ONE student identity: a pseudonymous `student_uid` in
## `user://identity.json`, one profile (name/grade/section/avatar) in
## `user://student_profile.json`, and one progress file
## (`user://savegame.json`). Two siblings on one phone therefore shared every
## badge, every XP point and every unlock - and, once synchronization exists,
## every uploaded attempt would have carried one shared identity.
##
## This node is the authority for:
##   - WHICH student is active,
##   - what each student's local display details are,
##   - which enrollment credential each student holds,
##   - and WHERE each student's progress lives.
##
## ## THE STORAGE LAYOUT
##
##   user://profiles/index.json          the profile list and the active id
##   user://savegame.json                THE ORIGINAL student's progress
##   user://profiles/<id>.savegame.json  every additional student's progress
##
## The original student's progress file is NOT moved or renamed. It stays
## exactly where it is, byte for byte, and keeps the profile it always had.
## That is the whole migration story: there is no migration.
##
## ## WHO OWNS WHAT
##
## - `ProfileStore` (`user://student_profile.json`) remains the mirror of the
##   ACTIVE student's display details, because every existing screen reads
##   it. Switching students rewrites the mirror; the canonical copy for every
##   student lives in the index.
## - `SaveStore` keeps the GLOBAL settings (sound, language, text size) in
##   `user://settings.json`, and the PROGRESS of whichever student is active
##   in that student's own file.
## - `AttemptStore` keeps one append-only history for the device. Every record
##   carries the profile it belongs to, so a shared phone never mixes two
##   students' attempts and never uploads one student's work under another's
##   credential.
##
## ## THE SERVER IS THE IDENTITY AUTHORITY
##
## A typed name is never proof of who a learner is. The credential returned by
## `/v1/enroll/link` is what identifies a student to the server, and it is
## stored PER PROFILE. The teacher's roster - not the app - holds the grade
## and section that get reported.

signal profiles_changed
signal active_profile_changed
signal enrollment_changed(profile_id: String)

const INDEX_PATH := "user://profiles/index.json"
const PROFILES_DIR := "user://profiles"
const ORIGINAL_PROGRESS_PATH := "user://savegame.json"
const INDEX_VERSION := 1

## The original student's id. Fixed, so the attempts that carry it still
## belong to the same student after a restart.
const ORIGINAL_PROFILE_ID := "p_original"

## The transport rules, loaded rather than named globally: a `class_name`
## would put them in the project's global class cache, and a build that has
## not rescanned that cache would fail to compile. A preload always works.
const ApiClient := preload("res://scripts/core/api_client.gd")
## The credential protection layer, loaded rather than named globally: see the
## note in `profiles.gd`.
const SecureStore := preload("res://scripts/core/secure_store.gd")

## Set by a verification harness so a run cannot touch a developer's real
## profiles. Empty means the real file.
var _index_path_override: String = ""
## Runs this process without any profile file I/O.
var _isolated: bool = false

var _index: Dictionary = {}
var _loaded: bool = false
var _index_dirty: bool = false
var _http: HTTPRequest
## profile_id -> true while a register_open POST for it is in flight. One
## registration per profile at a time: two overlapping calls would rotate the
## server credential twice and the slower response could overwrite the newer
## sealed credential with a dead one.
var _register_open_in_flight: Dictionary = {}


func _ready() -> void:
	_ensure_loaded()
	# The progress file of the active student is the one the rest of the app
	# reads. Setting it here - before `GameState` loads - is what makes the
	# first screen show the right student's progress.
	_apply_active_progress_path()
	if not _isolated:
		# The queue lives in its own node; this one only owns identity. The
		# upload is started by the queue itself so that a learner who never
		# enrols never triggers a request.
		pass


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_CLOSE_REQUEST \
			or what == NOTIFICATION_EXIT_TREE \
			or what == NOTIFICATION_PREDELETE:
		SaveStore.flush()
		# The index is NOT flushed here on purpose. It is written when
		# something about it changes - a student is added, switched, linked
		# or renamed - and the original student's id is fixed, so nothing is
		# lost by a launch that never changes anything. A read-only launch
		# therefore leaves no file behind at all.


# ---------------------------------------------------------------- isolation

## Memory-only mode for harnesses: nothing is read from or written to disk.
func begin_isolated() -> void:
	_isolated = true
	_index_path_override = ""
	_index = {}
	_loaded = true
	# The protected store goes with everything else: an isolated run must not
	# read a sealed credential out of the developer's real store.
	_credentials_loaded = false
	_credentials_cache = {}
	_credentials_path_override = ""


## Leaves isolated mode and re-reads the real index.
func end_isolated() -> void:
	_isolated = false
	_index_path_override = ""
	_loaded = false
	_ensure_loaded()


## Redirects the index to another file, so a harness can use a scratch one.
##
## Pointing the index somewhere ELSE also lifts the memory-only mode: the caller
## has said, in as many words, "write it HERE, for real" - and a verification
## run says exactly that about a scratch file of its own.
func set_index_path_override(path: String) -> void:
	_index_path_override = path
	_isolated = false
	_loaded = false
	_index = {}
	_ensure_loaded()


func clear_index_path_override() -> void:
	_index_path_override = ""
	_loaded = false
	_index = {}
	_ensure_loaded()


# ---------------------------------------------------------------- the index

func index_path() -> String:
	return _index_path_override if not _index_path_override.is_empty() \
		else INDEX_PATH


## Where NEW students' progress files are written.
##
## Normally `user://profiles`. When a verification run points the index
## somewhere else, the new students' files follow it - so a test can never
## leave a stray student's progress file in a developer's real profile
## directory.
func profiles_dir() -> String:
	if _index_path_override.is_empty():
		return PROFILES_DIR
	return index_path().get_base_dir()


func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_index = _read_index()
	if _profiles().is_empty():
		# The very first launch of a multi-profile build on a device that
		# already has a student. That student keeps `user://savegame.json`
		# exactly as it was.
		_bootstrap_original_profile()
	# Session repair: a logged-in id that no longer exists is cleared, and
	# the active profile follows the session (every writer keeps them equal;
	# this only repairs a hand-edited or interrupted index).
	var session_pid: String = str(_index.get("logged_in_profile_id", ""))
	if not session_pid.is_empty() and profile_by_id(session_pid).is_empty():
		_index["logged_in_profile_id"] = ""
		session_pid = ""
	if not session_pid.is_empty():
		_index["active_profile_id"] = session_pid
	# A credential written by an older build is moved into the protected store
	# here, so the migration happens exactly once and before anything can ask
	# for a credential. A credential that cannot be sealed stays where it was.
	migrate_credentials()
	# A legacy student (the bootstrapped original) who predates open
	# registration now queues one, so their profile - and, via promotion, their
	# device-only scores - reach the server without re-entering their details.
	_ensure_original_registration_pending()


func _read_index() -> Dictionary:
	if _isolated:
		return {}
	var path: String = index_path()
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	if text.strip_edges().is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var data: Dictionary = parsed as Dictionary
	if typeof(data.get("profiles", [])) != TYPE_ARRAY:
		return {}
	return data


func _write_index() -> bool:
	if _isolated:
		return true
	var path: String = index_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var payload: String = JSON.stringify(_index, "  ")
	if payload.is_empty():
		return false
	var tmp := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if tmp == null:
		return false
	tmp.store_string(payload)
	tmp.close()
	if DirAccess.rename_absolute(path + ".tmp", path) != OK:
		DirAccess.remove_absolute(path + ".tmp")
		return false
	_index_dirty = false
	return true


## Creates the ORIGINAL profile from the profile that already exists on the
## device, and points it at the progress file that already exists.
##
## ## THE ID IS FIXED, NOT RANDOM
##
## The original student's id is `p_original` on every device, forever. It has
## to be: attempts carry the id of the student who produced them, and those
## ids must still match the profile after a restart. A random id that changed
## on every launch would leave last week's attempts attached to a student who
## no longer exists - unsyncable, and invisible to the teacher.
##
## Nothing is written here. The index is written when something changes (a
## student is added, switched, linked or removed) or when the app shuts down,
## so a read-only launch leaves no trace.
func _bootstrap_original_profile() -> void:
	var stored: Dictionary = ProfileStore.load_profile()
	var entry := {
		"id": ORIGINAL_PROFILE_ID,
		"display_name": str(stored.get("student_name", "")),
		"grade": str(stored.get("grade_level", ProfileStore.DEFAULT_GRADE)),
		"section": str(stored.get("section", "")),
		"avatar_id": str(stored.get("avatar_id", ProfileStore.DEFAULT_AVATAR)),
		"created_at_ms": Time.get_ticks_msec(),
		"is_original": true,
		"progress_path": ORIGINAL_PROGRESS_PATH,
		"enrollment": _empty_enrollment(),
	}
	_index = {
		"version": INDEX_VERSION,
		"active_profile_id": ORIGINAL_PROFILE_ID,
		"profiles": [entry],
	}
	_index_dirty = true


## Writes the index if it has changed. Called when something changes, and
## once more on the way out, so a first launch that only opened the app still
## leaves a stable index behind.
func flush_index() -> void:
	if _index_dirty:
		if _write_index():
			_index_dirty = false


func _empty_enrollment() -> Dictionary:
	return {
		"class_code": "",
		"roster_ref": "",
		"credential": "",
		"student_id": 0,
		"linked_at_ms": 0,
	}


func _new_id() -> String:
	# 32 hex chars (128 bits of randi output): the profile_id is also the
	# server-side idempotency key, and a new-device registration is authorised
	# by knowledge of it, so it must not be guessable at 48 bits.
	var out: String = "p_"
	for i in range(4):
		out += "%08x" % (randi() & 0xffffffff)
	return out


# ---------------------------------------------------------------- reading

func _profiles() -> Array:
	var list: Variant = _index.get("profiles", [])
	return list if typeof(list) == TYPE_ARRAY else []


## Every profile, in the order they were created.
func all_profiles() -> Array:
	_ensure_loaded()
	var out: Array = []
	for p in _profiles():
		out.append((p as Dictionary).duplicate())
	return out


func profile_by_id(profile_id: String) -> Dictionary:
	_ensure_loaded()
	for p in _profiles():
		if str((p as Dictionary).get("id", "")) == profile_id:
			return (p as Dictionary).duplicate()
	return {}


func active_profile_id() -> String:
	_ensure_loaded()
	var id: String = str(_index.get("active_profile_id", ""))
	if id.is_empty() or profile_by_id(id).is_empty():
		var list: Array = _profiles()
		if list.is_empty():
			return ""
		id = str((list[0] as Dictionary).get("id", ""))
		_index["active_profile_id"] = id
	return id


func active_profile() -> Dictionary:
	return profile_by_id(active_profile_id())


func profile_count() -> int:
	_ensure_loaded()
	return _profiles().size()


## The name shown for a student, wherever the app shows one.
func display_name_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ""
	return str(p.get("display_name", ""))


func grade_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ProfileStore.DEFAULT_GRADE
	return str(p.get("grade", ProfileStore.DEFAULT_GRADE))


func section_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ""
	return str(p.get("section", ""))


func avatar_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ProfileStore.DEFAULT_AVATAR
	return str(p.get("avatar_id", ProfileStore.DEFAULT_AVATAR))


## The credential this student holds, or "" when the student is not linked.
##
## The value is NOT read from the profile index: it is opened from the
## protected store, on demand, for THIS student alone. A caller that wants one
## student's credential cannot get another student's by asking for a different
## id - the lookup is by profile id, and the sealed value belongs to exactly
## one profile.
##
## NEVER logged, never shown in the UI, never sent anywhere but the server
## that issued it.
func credential_for(profile_id: String) -> String:
	if profile_id.is_empty():
		return ""
	var sealed: Variant = _sealed_credential(profile_id)
	if not sealed.is_empty() and typeof(sealed) == TYPE_DICTIONARY:
		var opened: Dictionary = SecureStore.unseal(sealed)
		if bool(opened.get("ok", false)):
			return str(opened.get("text", ""))
		# The sealed value exists but cannot be opened: the keystore key is
		# gone (a reinstall, or an invalidated key) or the value was altered.
		# If an older build's PLAINTEXT copy is still in the index - which
		# happens only if a run was interrupted between sealing and removing
		# it - the student keeps working from that. Otherwise the student must
		# link again; their scores are still on the server.
		return _plaintext_credential(profile_id)
	return _plaintext_credential(profile_id)


## The plaintext copy of a credential, if the index still has one.
##
## It is only there when an older build wrote it and the migration has not
## managed to seal it yet - or has not managed to remove it.
func _plaintext_credential(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ""
	var enrollment: Variant = p.get("enrollment", {})
	if typeof(enrollment) != TYPE_DICTIONARY:
		return ""
	return str((enrollment as Dictionary).get("credential", ""))


## What protects this student's credential right now.
##
##   "keystore"    sealed by the Android Keystore (hardware-backed or not)
##   "app_private"  no keystore on this platform; held in app-private storage
##   "plaintext"    an older build's value, not yet migrated
##   "unreadable"   sealed, but the key is gone - the student must link again
##   "none"         not linked
func credential_protection(profile_id: String) -> String:
	var sealed: Variant = _sealed_credential(profile_id)
	if not sealed.is_empty() and typeof(sealed) == TYPE_DICTIONARY:
		if SecureStore.can_open(sealed):
			var provider: String = str((sealed as Dictionary).get("p", ""))
			return "keystore" if provider == SecureStore.PROVIDER_KEYSTORE else "app_private"
		# The sealed value cannot be opened. If a plaintext copy is still
		# there, that copy is what the student is working from - and saying
		# "unreadable" would be a lie about the value in use.
		if not _plaintext_credential(profile_id).is_empty():
			return "plaintext"
		return "unreadable"
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return "none"
	var enrollment: Variant = p.get("enrollment", {})
	if typeof(enrollment) != TYPE_DICTIONARY:
		return "none"
	if not str((enrollment as Dictionary).get("credential", "")).is_empty():
		return "plaintext"
	return "none"


func is_enrolled(profile_id: String) -> bool:
	return not credential_for(profile_id).is_empty()


## Every profile that currently holds a server credential (class-linked or
## open-registered). The sync queue uses this to promote device-only records
## whose owner can now be identified confidently.
func registered_profile_ids() -> Array:
	_ensure_loaded()
	var out: Array = []
	for p in all_profiles():
		var pid: String = str((p as Dictionary).get("id", ""))
		if not pid.is_empty() and is_enrolled(pid):
			out.append(pid)
	return out


# ------------------------------------------------------------------ sessions

## The profile authenticated on this device, or "" when nobody is signed
## in. Restarting the app never resumes a student silently: boot applies
## the active progress path only for this profile, and Opening routes to
## the login screen when it is empty.
func logged_in_profile_id() -> String:
	_ensure_loaded()
	return str(_index.get("logged_in_profile_id", ""))


func has_logged_in_session() -> bool:
	var pid: String = logged_in_profile_id()
	return not pid.is_empty() and not profile_by_id(pid).is_empty()


func is_isolated() -> bool:
	return _isolated


func mark_logged_in(profile_id: String) -> void:
	_ensure_loaded()
	_index["logged_in_profile_id"] = profile_id
	_write_index()


## The permanent server Student ID (NP-XXXXXX) for a profile, or "" until
## the server has issued one (registration confirmed).
func student_code_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ""
	var enrollment: Variant = p.get("enrollment", {})
	if typeof(enrollment) != TYPE_DICTIONARY:
		return ""
	return str((enrollment as Dictionary).get("student_code", "")).strip_edges().to_upper()


func find_by_student_code(code: String) -> String:
	var want: String = code.strip_edges().to_upper()
	if want.is_empty():
		return ""
	for p in all_profiles():
		var d: Dictionary = p as Dictionary
		if student_code_for(str(d.get("id", ""))) == want:
			return str(d.get("id", ""))
	return ""


func _is_six_digit_pin(pin: String) -> bool:
	var t: String = pin.strip_edges()
	if t.length() != 6:
		return false
	for ch in t:
		if ch < "0" or ch > "9":
			return false
	return true


## Seals the student's PIN for OFFLINE login on this device only. Same
## protection story as credentials (Keystore when available, app-private
## sandbox otherwise): shared-phone privacy separation, never a server
## secret, never logged.
func store_local_pin(profile_id: String, pin: String) -> bool:
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty() or pin.strip_edges().is_empty():
		return false
	var sealed: Dictionary = SecureStore.seal(pin.strip_edges())
	if sealed.is_empty() or not bool(sealed.get("ok", false)):
		return false
	entry["sealed_pin"] = sealed.get("value", {})
	_write_index()
	return true


func verify_local_pin(profile_id: String, pin: String) -> bool:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return false
	var sealed: Variant = p.get("sealed_pin", null)
	if typeof(sealed) != TYPE_DICTIONARY or (sealed as Dictionary).is_empty():
		return false
	var opened: Dictionary = SecureStore.unseal(sealed)
	return bool(opened.get("ok", false)) and str(opened.get("text", "")) == pin.strip_edges()


func _clear_pending_revocation(profile_id: String) -> void:
	var entry: Dictionary = _entry_mutable(profile_id)
	if not entry.is_empty() and entry.has("pending_revocation"):
		entry.erase("pending_revocation")
		_write_index()


## Sets a student's credential without contacting the server.
##
## FOR THE VERIFICATION HARNESS ONLY. It exists so a test can give two
## students two different credentials and prove that each upload uses its own.
## The app itself never calls it: a credential comes from `/v1/enroll/link` and
## nowhere else, which is what makes it worth having.
func set_credential_for_testing(profile_id: String, credential: String) -> bool:
	return store_credential(profile_id, credential)


func class_code_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ""
	var enrollment: Variant = p.get("enrollment", {})
	if typeof(enrollment) != TYPE_DICTIONARY:
		return ""
	return str((enrollment as Dictionary).get("class_code", ""))


func roster_ref_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ""
	var enrollment: Variant = p.get("enrollment", {})
	if typeof(enrollment) != TYPE_DICTIONARY:
		return ""
	return str((enrollment as Dictionary).get("roster_ref", ""))


# ---------------------------------------------------------------- switching

## Points the progress store at the active student's own file and reloads
## everything that belongs to that student.
##
## The order matters and is not negotiable:
##   1. FLUSH the outgoing student's pending writes, so nothing they earned in
##      the last second is left behind in a file we are about to stop using.
##   2. Re-point `SaveStore` at the incoming student's progress file.
##   3. Reload from disk, so the incoming student's own data - not the
##      outgoing student's - is what the app now reads.
##   4. Reload the game state from that data.
##   5. Mirror the incoming student's display details into the legacy profile
##      file, so every existing screen shows the right student.
func switch_to(profile_id: String) -> bool:
	_ensure_loaded()
	var target: Dictionary = profile_by_id(profile_id)
	if target.is_empty():
		return false
	# Already active AND authenticated: nothing to do. Already active but
	# logged OUT (the re-login path): fall through - the session must be
	# restored and memory reloaded from this student's files.
	if active_profile_id() == profile_id and has_logged_in_session():
		return true
	SaveStore.flush()
	_index["active_profile_id"] = profile_id
	# Switching is only ever reached after authentication (login screen,
	# registration, or harness-internal calls), so the session follows the
	# switch. Logout clears it explicitly.
	_index["logged_in_profile_id"] = profile_id
	_write_index()
	_apply_active_progress_path()
	SaveStore.reload_files()
	GameState.load_game()
	_mirror_active_display()
	active_profile_changed.emit()
	profiles_changed.emit()
	return true


func _apply_active_progress_path() -> void:
	var id: String = active_profile_id()
	if id.is_empty():
		return
	# No authenticated session: never point the app at a student's progress
	# file as if they were signed in. Harnesses (isolated SaveStore) keep
	# the historical direct-load behavior tests rely on.
	if not SaveStore.is_isolated() and logged_in_profile_id() != id:
		return
	var path: String = progress_path_for(id)
	if not path.is_empty():
		SaveStore.set_progress_path(path)


## Where a student's progress lives. The original student keeps the file they
## have always had; every other student gets their own beside it.
func progress_path_for(profile_id: String) -> String:
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return ""
	var stored: String = str(p.get("progress_path", ""))
	if not stored.is_empty():
		return stored
	return ORIGINAL_PROGRESS_PATH


## Writes the active student's display details into the legacy profile file
## and the savegame mirror, which is what every existing screen reads.
func _mirror_active_display() -> void:
	var id: String = active_profile_id()
	if id.is_empty():
		return
	GameState.apply_profile_fields(
		display_name_for(id), grade_for(id), section_for(id), avatar_for(id))


# ---------------------------------------------------------------- editing

## Records a change to a student's display details.
##
## The canonical copy is the index; the active student is mirrored into the
## legacy profile file so the existing screens keep working unchanged.
func set_display_fields(profile_id: String, display_name: String, grade: String,
		section: String, avatar_id: String) -> bool:
	_ensure_loaded()
	var clean: Dictionary = ProfileStore.sanitize({
		"student_name": display_name,
		"grade_level": grade,
		"section": section,
		"avatar_id": avatar_id,
	})
	if clean.is_empty():
		return false
	for p in _profiles():
		var entry: Dictionary = p as Dictionary
		if str(entry.get("id", "")) != profile_id:
			continue
		entry["display_name"] = str(clean["student_name"])
		entry["grade"] = str(clean["grade_level"])
		entry["section"] = str(clean["section"])
		entry["avatar_id"] = str(clean["avatar_id"])
		_write_index()
		if profile_id == active_profile_id():
			GameState.apply_profile_fields(
				str(clean["student_name"]), str(clean["grade_level"]),
				str(clean["section"]), str(clean["avatar_id"]))
		profiles_changed.emit()
		return true
	return false


## Called by `GameState` after IT wrote the legacy profile file, so the index
## and the mirror cannot drift apart.
func record_display_fields(profile_id: String, display_name: String, grade: String,
		section: String, avatar_id: String) -> void:
	_ensure_loaded()
	if profile_id.is_empty():
		return
	for p in _profiles():
		var entry: Dictionary = p as Dictionary
		if str(entry.get("id", "")) != profile_id:
			continue
		entry["display_name"] = display_name
		entry["grade"] = grade
		entry["section"] = section
		entry["avatar_id"] = avatar_id
		_write_index()
		profiles_changed.emit()
		return


## Creates a new student profile with its own empty progress.
##
## The new student's progress file is created empty, so the first thing they
## do - play a lesson - writes their own file and nobody else's.
func create_profile(display_name: String, grade: String, section: String,
		avatar_id: String = ProfileStore.DEFAULT_AVATAR) -> Dictionary:
	_ensure_loaded()
	var clean: Dictionary = ProfileStore.sanitize({
		"student_name": display_name,
		"grade_level": grade,
		"section": section,
		"avatar_id": avatar_id,
	})
	if clean.is_empty():
		return {}
	var id: String = _new_id()
	# Never mint an id that already exists: a collision would append a second
	# entry with the same id and overwrite the first student's progress file.
	var guard: int = 0
	while not profile_by_id(id).is_empty() and guard < 16:
		id = _new_id()
		guard += 1
	if not profile_by_id(id).is_empty():
		return {}
	var path: String = "%s/%s.savegame.json" % [profiles_dir(), id]
	var entry := {
		"id": id,
		"display_name": str(clean["student_name"]),
		"grade": str(clean["grade_level"]),
		"section": str(clean["section"]),
		"avatar_id": str(clean["avatar_id"]),
		"created_at_ms": Time.get_ticks_msec(),
		"is_original": false,
		"progress_path": path,
		"enrollment": _empty_enrollment(),
	}
	var list: Array = _profiles()
	list.append(entry)
	_index["profiles"] = list
	_write_index()
	# An empty progress file, so the student starts from nothing rather than
	# from whatever another student left behind.
	if not _isolated:
		DirAccess.make_dir_recursive_absolute(profiles_dir())
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_string("{}")
			file.close()
	profiles_changed.emit()
	return entry.duplicate()


## Clears ONE student's progress. No other student is touched.
##
## The student's own attempts are NOT deleted: an attempt is a record of work
## that cannot be re-earned. They are kept, and they stay associated with this
## student, so a later upload still belongs to them.
func reset_profile_progress(profile_id: String) -> bool:
	_ensure_loaded()
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return false
	if profile_id == active_profile_id():
		GameState.reset_progress()
		# `reset_progress` clears the legacy profile file; the index keeps
		# this student's identity but with empty display details.
		var entry := _entry_mutable(profile_id)
		if not entry.is_empty():
			entry["display_name"] = ""
			entry["section"] = ""
			entry["grade"] = ProfileStore.DEFAULT_GRADE
			entry["avatar_id"] = ProfileStore.DEFAULT_AVATAR
			_write_index()
	else:
		var path: String = str(p.get("progress_path", ""))
		if not path.is_empty() and not _isolated:
			DirAccess.make_dir_recursive_absolute(path.get_base_dir())
			var file := FileAccess.open(path, FileAccess.WRITE)
			if file != null:
				file.store_string("{}")
				file.close()
	profiles_changed.emit()
	return true


## Removes a student profile.
##
## Refused when it is the last one, and refused when the student has
## attempts that are not on the server yet - deleting a profile with unsynced
## work would lose those scores for good, because the server has never seen
## them and the local record is the only copy.
func delete_profile(profile_id: String) -> Dictionary:
	_ensure_loaded()
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return {"ok": false, "reason": "no such profile"}
	if profile_count() <= 1:
		return {"ok": false, "reason": "the last student cannot be removed"}
	var unsynced: int = AttemptStore.unsynced_count_for(profile_id)
	if unsynced > 0:
		return {"ok": false, "reason":
			"this student has %d score(s) that are not on the server yet - "
			% unsynced + "sync them first, then remove the student"}
	var list: Array = _profiles()
	for i in range(list.size()):
		if str((list[i] as Dictionary).get("id", "")) == profile_id:
			list.remove_at(i)
			break
	_index["profiles"] = list
	if active_profile_id() == profile_id:
		var remaining: Array = _profiles()
		if not remaining.is_empty():
			_index["active_profile_id"] = str((remaining[0] as Dictionary).get("id", ""))
	_write_index()
	# The student's own progress file goes; their ATTEMPTS stay (they are
	# history), marked so they can never be uploaded under another student.
	AttemptStore.mark_profile_removed(profile_id)
	forget_credential(profile_id)
	var path: String = str(p.get("progress_path", ""))
	if not path.is_empty() and not _isolated and path != ORIGINAL_PROGRESS_PATH:
		_remove_file(path)
		_remove_file(path + ".bak")
		_remove_file(path + ".tmp")
	if active_profile_id() == profile_id:
		_apply_active_progress_path()
		SaveStore.reload_files()
		GameState.load_game()
		_mirror_active_display()
		active_profile_changed.emit()
	profiles_changed.emit()
	return {"ok": true, "reason": ""}


func _entry_mutable(profile_id: String) -> Dictionary:
	for p in _profiles():
		var entry: Dictionary = p as Dictionary
		if str(entry.get("id", "")) == profile_id:
			return entry
	return {}


func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


# ------------------------------------------------- protected credentials

## Where the sealed credentials live.
##
## Beside the index, in the app's private storage, and NEVER inside the index
## itself: the index is the file a teacher or a developer is most likely to
## open, and a credential has no business being in it.
##
## The store has its OWN path, separate from the index's, so that pointing the
## index somewhere else (a verification run) cannot silently move the real
## credential store - or read it.
const CREDENTIALS_PATH := "user://profiles/credentials.json"


func credentials_path() -> String:
	return _credentials_path_override if not _credentials_path_override.is_empty() \
		else CREDENTIALS_PATH


## Points the protected store at another file.
##
## Used by the verification harness, for the same reason the index has its own
## override: a test must be able to exercise the whole store without touching
## the developer's real one.
func set_credentials_path_override(path: String) -> void:
	_credentials_path_override = path.strip_edges()
	_credentials_loaded = false
	_credentials_cache = {}
	_ensure_credentials_loaded()


## The sealed values, one per student.
var _credentials_cache: Dictionary = {}
var _credentials_loaded: bool = false
var _credentials_path_override: String = ""


## Re-reads the protected store from disk, discarding what is in memory.
##
## This is what a cold launch does. The app itself never needs it - the store
## is read once and kept - but the keystore can change underneath the app
## (the key is invalidated, the app is reinstalled), and a test that has just
## replaced the file on disk has no other way to prove that what is on the
## disk is what the next launch will read.
func reload_credentials() -> void:
	_credentials_loaded = false
	_credentials_cache = {}
	_ensure_credentials_loaded()


func _ensure_credentials_loaded() -> void:
	if _credentials_loaded:
		return
	_credentials_loaded = true
	_credentials_cache = {}
	if _isolated:
		return
	var path: String = credentials_path()
	if not FileAccess.file_exists(path):
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return
	var text: String = file.get_as_text()
	file.close()
	if text.strip_edges().is_empty():
		return
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		# A damaged credential file is not fatal: the students' links are still
		# described in the index, and the migration below will seal them again.
		return
	var data: Dictionary = parsed as Dictionary
	var entries: Variant = data.get("credentials", {})
	if typeof(entries) == TYPE_DICTIONARY:
		_credentials_cache = (entries as Dictionary).duplicate()


## The sealed value for one student, or {} when there is none.
func _sealed_credential(profile_id: String) -> Variant:
	_ensure_credentials_loaded()
	if not _credentials_cache.has(profile_id):
		return {}
	return _credentials_cache[profile_id]


func _write_credentials() -> bool:
	if _isolated:
		return true
	var path: String = credentials_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var payload: String = JSON.stringify({
		"version": 1,
		"credentials": _credentials_cache,
	}, "  ")
	if payload.is_empty():
		return false
	var tmp := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if tmp == null:
		return false
	tmp.store_string(payload)
	tmp.close()
	if DirAccess.rename_absolute(path + ".tmp", path) != OK:
		DirAccess.remove_absolute(path + ".tmp")
		return false
	return true


## Stores a student's credential in the protected store.
##
## THE ORDER IS THE SAFETY PROPERTY:
##
##   1. seal it,
##   2. write the sealed store,
##   3. READ IT BACK and open it again - if that fails, the write is treated
##      as a failure,
##   4. and only then remove any plaintext copy from the index.
##
## So a failure at any step leaves the ORIGINAL credential exactly where it was.
## A credential is never deleted before its protected copy is proven to exist
## and to open.
##
## Returns true when the credential is in the protected store.
func store_credential(profile_id: String, credential: String) -> bool:
	_ensure_loaded()
	_ensure_credentials_loaded()
	if profile_id.is_empty() or credential.is_empty():
		return false
	var sealed: Dictionary = SecureStore.seal(credential)
	if not bool(sealed.get("ok", false)):
		# The keystore refused. The plaintext is left where it is, and the
		# student keeps working - the protection is what is missing, not the
		# student's access.
		return false
	var value: Variant = sealed.get("value", {})
	if typeof(value) != TYPE_DICTIONARY:
		return false
	_credentials_cache[profile_id] = value
	if not _write_credentials():
		# The write failed: put the store back the way it was, so a half-written
		# file cannot be mistaken for a stored credential.
		_credentials_cache.erase(profile_id)
		return false
	# Verify: open what was just written.
	_credentials_loaded = false
	_ensure_credentials_loaded()
	var stored: Variant = _sealed_credential(profile_id)
	if typeof(stored) != TYPE_DICTIONARY or not SecureStore.can_open(stored):
		_credentials_cache.erase(profile_id)
		_write_credentials()
		return false
	# The protected copy is proven to exist and to open. Only now is the
	# plaintext copy removed.
	_remove_plaintext_credential(profile_id)
	return true


## Removes the plaintext copy of a credential from the index, if it has one.
func _remove_plaintext_credential(profile_id: String) -> void:
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return
	var enrollment: Variant = entry.get("enrollment", {})
	if typeof(enrollment) != TYPE_DICTIONARY:
		return
	if not str((enrollment as Dictionary).get("credential", "")).is_empty():
		(enrollment as Dictionary).erase("credential")
		entry["enrollment"] = enrollment
		_write_index()


## Moves any credential written by an older build into the protected store.
##
## Called when the index is loaded. A credential that cannot be sealed - no
## keystore on this platform, or the keystore refusing - STAYS IN THE INDEX,
## and the student is marked "plaintext" so the screen can say so. Nothing is
## lost, and the migration is retried on the next launch.
##
## Returns how many credentials were moved.
func migrate_credentials() -> int:
	_ensure_loaded()
	_ensure_credentials_loaded()
	var moved: int = 0
	for p in _profiles():
		var entry: Dictionary = p as Dictionary
		var profile_id: String = str(entry.get("id", ""))
		var enrollment: Variant = entry.get("enrollment", {})
		if typeof(enrollment) != TYPE_DICTIONARY:
			continue
		var plaintext: String = str((enrollment as Dictionary).get("credential", ""))
		if plaintext.is_empty():
			continue
		if store_credential(profile_id, plaintext):
			moved += 1
	return moved


## Forgets a student's credential entirely - used when a student is unlinked
## or removed. The sealed value is deleted; nothing about it is left behind.
func forget_credential(profile_id: String) -> void:
	_ensure_credentials_loaded()
	if _credentials_cache.has(profile_id):
		_credentials_cache.erase(profile_id)
		_write_credentials()
	_remove_plaintext_credential(profile_id)


## Terminates one student's local authentication after the server has
## DEFINITIVELY rejected that student's device credential (the sync queue
## calls this only for a credential-refusal envelope - a deleted or released
## account - never for a transport failure, a server error or a per-record
## validation refusal).
##
## Effects, scoped to THIS student only:
##   - the sealed credential is forgotten (the dead value can never be
##     offered again, under any session);
##   - any queued logout revocation is dropped (meaningless against a dead
##     credential);
##   - the sealed local PIN is erased, so the previously-authenticated
##     offline-login fallback cannot resurrect the session until a successful
##     online login re-establishes it (which re-seals the PIN);
##   - if this student holds the active session, the session is cleared and
##     the in-memory identity dropped, so a restart routes to Login instead
##     of resuming their learning screens.
##
## RECOVERY (open-registered students only): a student whose enrollment came
## from open registration (`class_code` empty, server student id present)
## gets a FRESH pinless pending registration queued, so the very next drain
## re-registers idempotently by `profile_id`, receives a new credential, and
## promotion resurrects their quarantined records. The server keeps any
## existing PIN untouched when none is presented. Class-linked students
## are NOT queued an open registration - that would silently create a
## second, wrong server account - they re-link through the class screens.
##
## NOTHING is deleted: the profile, its progress file and every local record
## survive under their owner. Returns true when the terminated student held
## the active session (the caller may then route to Login).
func revoke_dead_credential(profile_id: String) -> bool:
	_ensure_loaded()
	var before: Dictionary = profile_by_id(profile_id)
	if profile_id.is_empty() or before.is_empty():
		return false
	var enrollment_before: Dictionary = before.get("enrollment", {}) \
		if typeof(before.get("enrollment", {})) == TYPE_DICTIONARY else {}
	var was_open: bool = str(enrollment_before.get("class_code", "")).is_empty() \
		and int(enrollment_before.get("student_id", 0)) > 0
	var display_name: String = str(before.get("display_name", ""))
	var grade: String = str(before.get("grade", ""))
	var section: String = str(before.get("section", ""))
	SaveStore.flush()
	forget_credential(profile_id)
	var entry: Dictionary = _entry_mutable(profile_id)
	if not entry.is_empty():
		entry.erase("pending_revocation")
		entry.erase("sealed_pin")
		if not was_open:
			entry.erase("pending_registration")
		_write_index()
	if was_open and not display_name.strip_edges().is_empty():
		# Fresh entry: attempts/backoff start clean so the next drain (or a
		# reconnect probe) re-registers immediately instead of honouring a
		# stale backoff earned against the dead credential.
		var existing: Dictionary = pending_registration_for(profile_id)
		if existing.is_empty():
			set_pending_open_registration(profile_id, display_name, grade, section, "")
	var terminated: bool = false
	if logged_in_profile_id() == profile_id:
		_index["logged_in_profile_id"] = ""
		_write_index()
		terminated = true
	if terminated or active_profile_id() == profile_id:
		GameState.clear_session_memory()
	profiles_changed.emit()
	enrollment_changed.emit(profile_id)
	return terminated


# ---------------------------------------------------------------- enrollment

## Links a student to a class, and stores the credential the server issued.
##
## The three inputs are what the teacher gives a learner: the class code, the
## learner's roster reference, and the learner's PIN. The server decides
## whether the link is allowed; the app never decides, and never treats the
## typed name as proof of anything.
##
## Returns {"ok": bool, "reason": String}. The reason is written to be shown
## to a learner, so it never contains a PIN or a credential.
func enroll(profile_id: String, class_code: String, roster_ref: String, pin: String) -> Dictionary:
	_ensure_loaded()
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return {"ok": false, "reason": "no such student"}
	var base: String = ApiClient.configured_base_url()
	var check: Dictionary = ApiClient.validate_base_url(base)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "no server address"))}
	if class_code.strip_edges().is_empty() or roster_ref.strip_edges().is_empty():
		return {"ok": false, "reason": "the class code and the student code are both needed"}
	if pin.strip_edges().is_empty():
		return {"ok": false, "reason": "the student PIN is needed"}
	var body := {
		"class_code": class_code.strip_edges(),
		"roster_ref": roster_ref.strip_edges(),
		"pin": pin.strip_edges(),
		# Each PROFILE is a separate installation as far as the server is
		# concerned, so each one needs its own device id: the server binds one
		# live device per student, and two students on one phone would
		# otherwise collide on the same row.
		"device_uid": _device_uid_for(profile_id),
		"app_version": str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
	}
	var response: Dictionary = await _post_json(
		ApiClient.build_url(str(check["base"]), "/v1/enroll/link"), body, "", {})
	if not bool(response.get("ok", false)):
		return {"ok": false, "reason": str(response.get("reason", "the server could not be reached"))}
	var data: Variant = response.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "reason": "the server's answer could not be read"}
	var payload: Dictionary = data as Dictionary
	var credential: String = str(payload.get("credential", ""))
	if credential.is_empty():
		return {"ok": false, "reason": "the server did not issue an enrollment"}
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return {"ok": false, "reason": "no such student"}
	var enrollment: Dictionary = _empty_enrollment()
	enrollment["class_code"] = class_code.strip_edges()
	enrollment["roster_ref"] = str(payload.get("roster_ref", roster_ref.strip_edges()))
	enrollment["student_id"] = int(payload.get("student_id", 0))
	enrollment["class_id"] = int(payload.get("class_id", 0))
	enrollment["linked_at_ms"] = Time.get_ticks_msec()
	entry["enrollment"] = enrollment
	# Canonical server profile wins over local placeholder if provided.
	var sn := str(payload.get("display_name", "")).strip_edges()
	var sg := str(payload.get("grade", "")).strip_edges()
	var ss := str(payload.get("section", "")).strip_edges()
	if not sn.is_empty():
		entry["display_name"] = sn
	if not sg.is_empty():
		entry["grade"] = ProfileStore.normalize_grade(sg)
	if not ss.is_empty():
		entry["section"] = ss
	_write_index()
	# The credential goes into the PROTECTED store, never into the index. If it
	# cannot be sealed, the student still gets it: the enrollment record keeps
	# it in the clear and the screen says the protection is missing.
	store_credential(profile_id, credential)
	enrollment_changed.emit(profile_id)
	profiles_changed.emit()
	return {"ok": true, "reason": ""}


## Self-enrollment: the student presents the class code, the class PIN, and the
## profile they already entered on this device. The server creates or links the
## roster entry and returns the credential. This is teacher-authorized by the
## class PIN - not a public open registration.
##
## Returns {"ok": bool, "reason": String, ...server fields...}.
func join(profile_id: String, class_code: String, pin: String, display_name: String,
		grade: String, section: String) -> Dictionary:
	_ensure_loaded()
	var p: Dictionary = profile_by_id(profile_id)
	if p.is_empty():
		return {"ok": false, "reason": "no such student"}
	var base: String = ApiClient.configured_base_url()
	var check: Dictionary = ApiClient.validate_base_url(base)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "no server address"))}
	if class_code.strip_edges().is_empty():
		return {"ok": false, "reason": "the class code is needed"}
	if pin.strip_edges().is_empty():
		return {"ok": false, "reason": "the class PIN is needed"}
	var clean_name: String = display_name.strip_edges()
	if clean_name.is_empty():
		return {"ok": false, "reason": "your name is needed"}
	var body := {
		"class_code": class_code.strip_edges(),
		"pin": pin.strip_edges(),
		"device_uid": _device_uid_for(profile_id),
		"display_name": clean_name,
		"grade": grade.strip_edges(),
		"section": section.strip_edges(),
		"app_version": str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
	}
	var response: Dictionary = await _post_json(
		ApiClient.build_url(str(check["base"]), "/v1/enroll/join"), body, "", {})
	if not bool(response.get("ok", false)):
		return {"ok": false, "reason": str(response.get("reason", "the server could not be reached"))}
	var data: Variant = response.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "reason": "the server's answer could not be read"}
	var payload: Dictionary = data as Dictionary
	var credential: String = str(payload.get("credential", ""))
	if credential.is_empty():
		return {"ok": false, "reason": "the server did not issue an enrollment"}
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return {"ok": false, "reason": "no such student"}
	var enrollment: Dictionary = _empty_enrollment()
	enrollment["class_code"] = str(payload.get("class_code", class_code.strip_edges()))
	enrollment["roster_ref"] = str(payload.get("roster_ref", ""))
	enrollment["student_id"] = int(payload.get("student_id", 0))
	enrollment["class_id"] = int(payload.get("class_id", 0))
	enrollment["linked_at_ms"] = Time.get_ticks_msec()
	entry["enrollment"] = enrollment
	var sn := str(payload.get("display_name", "")).strip_edges()
	var sg := str(payload.get("grade", "")).strip_edges()
	var ss := str(payload.get("section", "")).strip_edges()
	if not sn.is_empty():
		entry["display_name"] = sn
	if not sg.is_empty():
		entry["grade"] = ProfileStore.normalize_grade(sg)
	if not ss.is_empty():
		entry["section"] = ss
	_write_index()
	store_credential(profile_id, credential)
	enrollment_changed.emit(profile_id)
	profiles_changed.emit()
	var out: Dictionary = {"ok": true, "reason": ""}
	for k in ["student_id", "class_id", "class_code", "roster_ref", "teacher_id", "created", "display_name", "grade", "section", "created_at"]:
		if payload.has(k):
			out[k] = payload[k]
	return out


## Creates a local profile only AFTER the server confirms enrollment. This avoids
## false local success when registration is rejected or offline.
## Returns {"ok":bool,"reason":..., "profile_id":..., "student_id":..., ...}
func register_and_join(display_name: String, grade: String, section: String,
		class_code: String, pin: String) -> Dictionary:
	_ensure_loaded()
	var base: String = ApiClient.configured_base_url()
	var check: Dictionary = ApiClient.validate_base_url(base)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "no server address"))}
	var clean_name: String = display_name.strip_edges()
	if clean_name.is_empty() or class_code.strip_edges().is_empty() or pin.strip_edges().is_empty():
		return {"ok": false, "reason": "missing required fields"}
	# Reserve a profile id so the device_uid is stable for this enrollment attempt.
	var profile_id: String = _new_id()
	var body := {
		"class_code": class_code.strip_edges(),
		"pin": pin.strip_edges(),
		"device_uid": _device_uid_for(profile_id),
		"display_name": clean_name,
		"grade": grade.strip_edges(),
		"section": section.strip_edges(),
		"app_version": str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
	}
	var response: Dictionary = await _post_json(
		ApiClient.build_url(str(check["base"]), "/v1/enroll/join"), body, "", {})
	if not bool(response.get("ok", false)):
		return {"ok": false, "reason": str(response.get("reason", "the server could not be reached"))}
	var data: Variant = response.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "reason": "the server's answer could not be read"}
	var payload: Dictionary = data as Dictionary
	var credential: String = str(payload.get("credential", ""))
	if credential.is_empty():
		return {"ok": false, "reason": "the server did not issue an enrollment"}

	# Server accepted - now create local profile and store credential.
	var clean: Dictionary = ProfileStore.sanitize({
		"student_name": clean_name,
		"grade_level": grade,
		"section": section,
		"avatar_id": ProfileStore.DEFAULT_AVATAR,
	})
	if clean.is_empty():
		return {"ok": false, "reason": "invalid profile"}
	var path: String = "%s/%s.savegame.json" % [profiles_dir(), profile_id]
	var entry := {
		"id": profile_id,
		"display_name": str(clean["student_name"]),
		"grade": str(clean["grade_level"]),
		"section": str(clean["section"]),
		"avatar_id": str(clean["avatar_id"]),
		"created_at_ms": Time.get_ticks_msec(),
		"is_original": false,
		"progress_path": path,
		"enrollment": {
			"class_code": str(payload.get("class_code", class_code.strip_edges())),
			"roster_ref": str(payload.get("roster_ref", "")),
			"student_id": int(payload.get("student_id", 0)),
			"class_id": int(payload.get("class_id", 0)),
			"linked_at_ms": Time.get_ticks_msec(),
		},
	}
	var list: Array = _profiles()
	list.append(entry)
	_index["profiles"] = list
	_write_index()
	if not _isolated:
		DirAccess.make_dir_recursive_absolute(profiles_dir())
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_string("{}")
			file.close()
	store_credential(profile_id, credential)
	profiles_changed.emit()
	enrollment_changed.emit(profile_id)
	var out: Dictionary = {"ok": true, "reason": "", "profile_id": profile_id}
	for k in ["student_id", "class_id", "class_code", "roster_ref", "teacher_id", "created", "display_name", "grade", "section", "created_at"]:
		if payload.has(k):
			out[k] = payload[k]
	return out


## Stores a pending registration to be retried when connectivity returns.
## The PIN is sealed locally; the profile is NOT treated as enrolled.
func set_pending_registration(profile_id: String, class_code: String, pin: String,
		display_name: String, grade: String, section: String) -> bool:
	_ensure_loaded()
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return false
	var sealed: Dictionary = SecureStore.seal(pin.strip_edges())
	if sealed.is_empty():
		return false
	entry["pending_registration"] = {
		"class_code": class_code.strip_edges(),
		"display_name": display_name.strip_edges(),
		"grade": ProfileStore.normalize_grade(grade),
		"section": section.strip_edges(),
		"sealed_pin": sealed,
		"created_at_ms": Time.get_ticks_msec(),
	}
	_write_index()
	profiles_changed.emit()
	return true


func pending_registration_for(profile_id: String) -> Dictionary:
	var e: Dictionary = profile_by_id(profile_id)
	var p: Variant = e.get("pending_registration", null)
	return p as Dictionary if typeof(p) == TYPE_DICTIONARY else {}


func clear_pending_registration(profile_id: String) -> void:
	_ensure_loaded()
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return
	if entry.has("pending_registration"):
		entry.erase("pending_registration")
		_write_index()
		profiles_changed.emit()


## Retries pending registrations. Returns number of newly confirmed registrations.
func set_pending_open_registration(profile_id: String, display_name: String, grade: String, section: String, pin: String = "") -> bool:
	_ensure_loaded()
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return false
	var existing: Dictionary = pending_registration_for(profile_id)
	var pending := {
		"type": "open",
		"display_name": display_name.strip_edges(),
		"grade": ProfileStore.normalize_grade(grade),
		"section": section.strip_edges(),
		"created_at_ms": int(Time.get_unix_time_from_system() * 1000.0),
	}
	# The PIN enrolling this account is sealed beside the pending entry so
	# the retry can present it exactly once. It is erased when registration
	# confirms (register_open erases the whole pending entry).
	if not pin.strip_edges().is_empty():
		var sealed: Dictionary = SecureStore.seal(pin.strip_edges())
		if bool(sealed.get("ok", false)):
			pending["sealed_pin"] = sealed.get("value", {})
	# Re-marking an already-pending registration must not reset its backoff:
	# the retry bookkeeping survives, only the identity fields refresh.
	if str(existing.get("type", "")) == "open":
		pending["attempts"] = int(existing.get("attempts", 0))
		pending["next_retry_at_ms"] = int(existing.get("next_retry_at_ms", 0))
		pending["last_error"] = str(existing.get("last_error", ""))
		pending["created_at_ms"] = int(existing.get("created_at_ms", pending["created_at_ms"]))
	entry["pending_registration"] = pending
	_write_index()
	profiles_changed.emit()
	return true


## Queues an open registration for the legacy original student, once.
##
## Devices that already had a student before open registration existed have
## profile `p_original` with no credential and (until now) no pending entry,
## so nothing ever registered them. Queueing here - at load, not in a form
## they will never see again - is what lets their profile and scores sync.
## A fresh install has no display name yet and is skipped; the student-info
## form queues the registration when the profile is created.
func _ensure_original_registration_pending() -> void:
	if _isolated:
		return
	var entry: Dictionary = profile_by_id(ORIGINAL_PROFILE_ID)
	if entry.is_empty():
		return
	var display_name: String = str(entry.get("display_name", "")).strip_edges()
	if display_name.is_empty():
		return
	if is_enrolled(ORIGINAL_PROFILE_ID):
		return
	if not pending_registration_for(ORIGINAL_PROFILE_ID).is_empty():
		return
	set_pending_open_registration(ORIGINAL_PROFILE_ID, display_name,
		str(entry.get("grade", ProfileStore.DEFAULT_GRADE)),
		str(entry.get("section", "")))


## The id sent to the server for a profile.
##
## Every profile minted by `create_profile` carries its own random id and is
## sent as-is. The legacy original is the exception: `p_original` is the same
## on every device, so as a server idempotency key it would collide across
## phones. Its server id is derived from the per-profile device uid - stable
## on this device, unique to this device - while the local id (which attempts
## are stamped with) never changes.
func _server_profile_id_for(profile_id: String) -> String:
	if profile_id != ORIGINAL_PROFILE_ID:
		return profile_id
	return "p_" + _device_uid_for(profile_id)


func register_open(profile_id: String, display_name: String, grade: String, section: String, pin: String = "") -> Dictionary:
	_ensure_loaded()
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return {"ok": false, "reason": "no such student"}
	var base: String = ApiClient.configured_base_url()
	var check: Dictionary = ApiClient.validate_base_url(base)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "no server address"))}
	if bool(_register_open_in_flight.get(profile_id, false)):
		return {"ok": false, "reason": "registration already in progress"}
	_register_open_in_flight[profile_id] = true
	var server_pid: String = _server_profile_id_for(profile_id)
	var body := {
		"profile_id": server_pid,
		"display_name": display_name.strip_edges(),
		"grade": grade.strip_edges(),
		"section": section.strip_edges(),
		"device_uid": _device_uid_for(profile_id),
		"app_version": str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
	}
	if not pin.strip_edges().is_empty():
		body["pin"] = pin.strip_edges()
	var response: Dictionary = await _post_json(
		ApiClient.build_url(str(check["base"]), "/v1/students/register"), body, "", {})
	if not bool(response.get("ok", false)):
		_register_open_in_flight.erase(profile_id)
		return {"ok": false, "reason": str(response.get("reason", "the server could not be reached"))}
	var data: Variant = response.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		_register_open_in_flight.erase(profile_id)
		return {"ok": false, "reason": "the server's answer could not be read"}
	var payload: Dictionary = data as Dictionary
	var credential: String = str(payload.get("credential", ""))
	if credential.is_empty():
		_register_open_in_flight.erase(profile_id)
		return {"ok": false, "reason": "the server did not issue a credential"}
	var student_id: int = int(payload.get("student_id", 0))
	if student_id <= 0:
		_register_open_in_flight.erase(profile_id)
		return {"ok": false, "reason": "the server did not return a student identity"}
	var payload_pid: String = str(payload.get("profile_id", server_pid))
	if payload_pid != server_pid:
		_register_open_in_flight.erase(profile_id)
		return {"ok": false, "reason": "the server identity does not match this profile"}
	# The credential is sealed and PROVEN readable before anything else is
	# allowed to change. Erasing the pending entry first (the old order) meant
	# a sealing failure or a crash in between discarded the only copy of the
	# credential while reporting success - a permanently unenrolled profile
	# whose registration could never be retried.
	if not store_credential(profile_id, credential):
		_register_open_in_flight.erase(profile_id)
		return {"ok": false, "reason": "the credential could not be stored on this device"}
	var enrollment: Dictionary = _empty_enrollment()
	enrollment["student_id"] = student_id
	enrollment["student_code"] = str(payload.get("student_code", "")).strip_edges().to_upper()
	enrollment["student_uid"] = str(payload.get("student_uid", ""))
	enrollment["class_code"] = ""
	enrollment["roster_ref"] = payload_pid
	enrollment["linked_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
	entry["enrollment"] = enrollment
	var sn := str(payload.get("display_name", "")).strip_edges()
	var sg := str(payload.get("grade", "")).strip_edges()
	var ss := str(payload.get("section", "")).strip_edges()
	if not sn.is_empty(): entry["display_name"] = sn
	if not sg.is_empty(): entry["grade"] = ProfileStore.normalize_grade(sg)
	if not ss.is_empty(): entry["section"] = ss
	entry.erase("pending_registration")
	_write_index()
	# The PIN that just enrolled server-side also becomes this device's
	# offline login verifier (sealed, never plaintext outside the store).
	if not pin.strip_edges().is_empty():
		store_local_pin(profile_id, pin)
	_register_open_in_flight.erase(profile_id)
	# Records written while this student had no credential are device-only by
	# design; now that the server identity is proven, they belong to this
	# student and become uploadable. Promotion matches on the local profile
	# id stamped at record time - never on whoever is active now.
	var attempt_store: Node = get_node_or_null("/root/AttemptStore")
	if attempt_store != null and attempt_store.has_method("promote_local_only_for_profile"):
		attempt_store.promote_local_only_for_profile(profile_id)
	var la_store: Node = get_node_or_null("/root/LearningActivityStore")
	if la_store != null and la_store.has_method("promote_local_only_for_profile"):
		la_store.promote_local_only_for_profile(profile_id)
	enrollment_changed.emit(profile_id)
	profiles_changed.emit()
	var out: Dictionary = {"ok": true, "reason": "", "profile_id": profile_id, "server_profile_id": server_pid}
	for k in ["student_id", "student_uid", "student_code", "display_name", "grade", "section", "created_at"]:
		if payload.has(k):
			out[k] = payload[k]
	return out


func retry_pending_registrations(force: bool = false) -> int:
	_ensure_loaded()
	var confirmed: int = 0
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	for p in all_profiles():
		var d: Dictionary = p as Dictionary
		var pid: String = str(d.get("id", ""))
		if pid.is_empty() or is_enrolled(pid):
			continue
		var pending: Dictionary = pending_registration_for(pid)
		if pending.is_empty():
			continue
		if str(pending.get("type", "")) == "open":
			# Bounded exponential backoff (60s doubling, capped at 1h), persisted
			# with the pending entry so it survives restart. A manual sync
			# (force) ignores it - a person pressed the button.
			if not force and int(pending.get("next_retry_at_ms", 0)) > now_ms:
				continue
			var retry_pin: String = ""
			var sealed_retry: Variant = pending.get("sealed_pin", null)
			if typeof(sealed_retry) == TYPE_DICTIONARY and not (sealed_retry as Dictionary).is_empty():
				var opened_retry: Dictionary = SecureStore.unseal(sealed_retry)
				if bool(opened_retry.get("ok", false)):
					retry_pin = str(opened_retry.get("text", ""))
			var result: Dictionary = await register_open(pid,
				str(pending.get("display_name", d.get("display_name", ""))),
				str(pending.get("grade", d.get("grade", ""))),
				str(pending.get("section", d.get("section", ""))),
				retry_pin)
			if bool(result.get("ok", false)):
				confirmed += 1
			else:
				var attempts: int = int(pending.get("attempts", 0)) + 1
				var backoff_ms: int = mini(3600000, 60000 << mini(attempts - 1, 6))
				var entry_m: Dictionary = _entry_mutable(pid)
				if not entry_m.is_empty():
					var pend_m: Variant = entry_m.get("pending_registration", null)
					if typeof(pend_m) == TYPE_DICTIONARY:
						(pend_m as Dictionary)["attempts"] = attempts
						(pend_m as Dictionary)["last_error"] = str(result.get("reason", ""))
						(pend_m as Dictionary)["next_retry_at_ms"] = now_ms + backoff_ms
						_write_index()
			continue
		var sealed: Variant = pending.get("sealed_pin", null)
		var opened: Dictionary = SecureStore.unseal(sealed)
		if not bool(opened.get("ok", false)):
			continue
		var pin: String = str(opened.get("text", ""))
		var result2: Dictionary = await register_and_join_pending(pid, pending, pin)
		if bool(result2.get("ok", false)):
			confirmed += 1
	return confirmed


# ------------------------------------------------------------------ login

## Stable per-device uid for a code-first login (no local profile yet):
## derived from the device identity + the Student ID, exactly like
## _device_uid_for but keyed by the permanent code instead of a local id.
func _login_device_uid(code: String) -> String:
	var device: String = str(GameState.get_identity("student_uid", ""))
	if device.is_empty():
		device = "device"
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(("%s:login:%s" % [device, code]).to_utf8_buffer())
	return context.finish().hex_encode().substr(0, 32)


## One login attempt against the server. Returns
## {"state": "ok"|"rejected"|"unreachable", "data": Dictionary}.
## "rejected" is a definitive refusal (401: wrong PIN, unknown code,
## locked, archived - indistinguishable by design). Anything else that
## is not a success (no server, 429, 5xx, transport) is "unreachable"
## and may fall back to the sealed local PIN.
func _server_login(code: String, pin: String, device_uid: String) -> Dictionary:
	var base: String = ApiClient.configured_base_url()
	var check: Dictionary = ApiClient.validate_base_url(base)
	if not bool(check.get("ok", false)):
		return {"state": "unreachable", "data": {}}
	if bool(_register_open_in_flight.get("__login__", false)):
		return {"state": "unreachable", "data": {}}
	_register_open_in_flight["__login__"] = true
	var body := {
		"student_code": code,
		"pin": pin,
		"device_uid": device_uid,
		"app_version": str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
	}
	var response: Dictionary = await _post_json(
		ApiClient.build_url(str(check["base"]), "/v1/students/login"), body, "", {})
	_register_open_in_flight.erase("__login__")
	if bool(response.get("ok", false)):
		var data: Variant = response.get("data", {})
		if typeof(data) == TYPE_DICTIONARY and not str((data as Dictionary).get("credential", "")).is_empty():
			return {"state": "ok", "data": data}
		return {"state": "unreachable", "data": {}}
	if int(response.get("status", 0)) == 401:
		return {"state": "rejected", "data": {}}
	return {"state": "unreachable", "data": {}}


func _get_json(url: String, credential: String) -> Dictionary:
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = ApiClient.REQUEST_TIMEOUT_SECONDS
		add_child(_http)
	var header_lines := PackedStringArray()
	if not credential.is_empty():
		header_lines.append("X-Device-Credential: %s" % credential)
	var err: int = _http.request(url, header_lines, HTTPClient.METHOD_GET)
	if err != OK:
		return {"ok": false, "reason": "the request could not be sent", "status": 0, "data": null}
	var response: Array = await _http.request_completed
	var result: int = int(response[0])
	var code: int = int(response[1])
	var raw: String = ""
	var payload_bytes: Variant = response[3]
	if payload_bytes is PackedByteArray:
		raw = (payload_bytes as PackedByteArray).get_string_from_utf8()
	else:
		raw = str(payload_bytes)
	var data: Variant = null
	if not raw.strip_edges().is_empty():
		data = JSON.parse_string(raw)
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "reason": "the server could not be reached", "status": 0, "data": null}
	if code >= 200 and code < 300:
		return {"ok": true, "reason": "", "status": code, "data": data}
	return {"ok": false, "reason": "the server refused the request", "status": code, "data": data}


func _set_enrollment_identity(profile_id: String, payload: Dictionary) -> void:
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return
	var enrollment: Dictionary = {}
	if typeof(entry.get("enrollment", {})) == TYPE_DICTIONARY:
		enrollment = entry["enrollment"] as Dictionary
	else:
		enrollment = _empty_enrollment()
	enrollment["student_code"] = str(payload.get("student_code", enrollment.get("student_code", ""))).strip_edges().to_upper()
	enrollment["student_uid"] = str(payload.get("student_uid", enrollment.get("student_uid", "")))
	enrollment["student_id"] = int(payload.get("student_id", enrollment.get("student_id", 0)))
	enrollment["linked_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
	entry["enrollment"] = enrollment
	var sn: String = str(payload.get("display_name", "")).strip_edges()
	if not sn.is_empty():
		entry["display_name"] = sn
	var sg: String = str(payload.get("grade", "")).strip_edges()
	if not sg.is_empty():
		entry["grade"] = ProfileStore.normalize_grade(sg)
	var ss: String = str(payload.get("section", "")).strip_edges()
	if not ss.is_empty():
		entry["section"] = ss
	_write_index()


## Merges server-synchronized progress into the just-activated student's
## local progress. Deterministic and idempotent: XP takes the max, session
## completions union, quiz best takes the max pct, and pulled attempt ids
## are remembered so a second login changes nothing. Local unsynchronized
## records are never touched (they are not part of this payload).
func _pull_and_merge_progress(profile_id: String, credential: String) -> void:
	if credential.is_empty():
		return
	var check: Dictionary = ApiClient.validate_base_url(ApiClient.configured_base_url())
	if not bool(check.get("ok", false)):
		return
	var response: Dictionary = await _get_json(
		ApiClient.build_url(str(check["base"]), "/v1/students/me/progress"), credential)
	if not bool(response.get("ok", false)):
		return
	var data: Variant = response.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		return
	var payload: Dictionary = data as Dictionary
	_apply_server_progress(profile_id, payload)


## Applies one server progress payload to the just-activated student's
## in-memory + persisted progress. Idempotent: XP/completions/quiz-best
## only ever grow, and pulled attempt ids are remembered.
func _apply_server_progress(profile_id: String, payload: Dictionary) -> void:
	var changed: bool = false
	var server_xp: int = 0
	for row_v in (payload.get("sessions", []) as Array):
		var row: Dictionary = row_v as Dictionary
		server_xp += int(row.get("xp_earned", 0))
	if server_xp > GameState.total_xp:
		GameState.total_xp = server_xp
		SaveStore.set_data("total_xp", server_xp)
		changed = true
	var entry_before: Dictionary = profile_by_id(profile_id)
	var seen: Dictionary = {}
	for aid_v in (entry_before.get("pulled_attempt_ids", []) as Array):
		seen[str(aid_v)] = true
	var new_ids: Array = (entry_before.get("pulled_attempt_ids", []) as Array).duplicate()
	for att_v in (payload.get("attempts", []) as Array):
		var att: Dictionary = att_v as Dictionary
		var aid: String = str(att.get("attempt_id", ""))
		if aid.is_empty() or seen.has(aid):
			continue
		seen[aid] = true
		new_ids.append(aid)
		var sess: int = int(att.get("session_no", 0))
		if sess < 1 or sess > 8:
			continue
		var key: String = str(sess)
		if str(att.get("completion_status", "")) == "completed" and not (key in GameState.completed_sessions):
			GameState.completed_sessions.append(key)
			changed = true
		var qkey: String = "quiz_s%d" % sess
		var best: int = int(GameState.quiz_best.get(qkey, 0))
		var pct: int = int(att.get("pct", 0))
		if pct > best:
			GameState.quiz_best[qkey] = pct
			changed = true
	if changed:
		SaveStore.set_data("completed_sessions", GameState.completed_sessions)
		SaveStore.set_data("quiz_best", GameState.quiz_best)
		GameState.refresh_unlocks()
		SaveStore.set_data("unlocked_laws", GameState.unlocked_laws)
		SaveStore.flush()
	var entry: Dictionary = _entry_mutable(profile_id)
	if not entry.is_empty():
		entry["pulled_attempt_ids"] = new_ids
		_write_index()


## Authenticate by permanent Student ID + six-digit PIN.
##
## Online success links/creates the local profile, seals the credential
## and PIN, activates the session and merges server progress. A
## definitive server refusal (wrong PIN / unknown code / locked /
## archived - indistinguishable) always fails, even if a stale local PIN
## copy matches. Only when the server is unreachable may a previously
## authenticated profile open with its sealed local PIN.
func login_with_credentials(student_code: String, pin: String) -> Dictionary:
	_ensure_loaded()
	var code: String = student_code.strip_edges().to_upper()
	var pin_text: String = pin.strip_edges()
	if code.is_empty() or not _is_six_digit_pin(pin_text):
		return {"ok": false, "reason_key": "login_failed"}
	var local_pid: String = find_by_student_code(code)
	var local_ok: bool = not local_pid.is_empty() and verify_local_pin(local_pid, pin_text)
	var device_uid: String = _device_uid_for(local_pid) if not local_pid.is_empty() else _login_device_uid(code)
	var server: Dictionary = await _server_login(code, pin_text, device_uid)
	if str(server.get("state", "")) == "ok":
		var data: Dictionary = server.get("data", {}) as Dictionary
		var target_pid: String = local_pid
		var newly_linked: bool = false
		if target_pid.is_empty():
			var created: Dictionary = create_profile(
				str(data.get("display_name", "")),
				str(data.get("grade", "")),
				str(data.get("section", "")))
			if created.is_empty():
				return {"ok": false, "reason_key": "login_failed"}
			target_pid = str(created.get("id", ""))
			newly_linked = true
		if not store_credential(target_pid, str(data.get("credential", ""))):
			return {"ok": false, "reason_key": "login_failed"}
		_set_enrollment_identity(target_pid, data)
		store_local_pin(target_pid, pin_text)
		_clear_pending_revocation(target_pid)
		switch_to(target_pid)
		await _pull_and_merge_progress(target_pid, str(data.get("credential", "")))
		return {"ok": true, "profile_id": target_pid, "newly_linked": newly_linked}
	if str(server.get("state", "")) == "rejected":
		return {"ok": false, "reason_key": "login_failed"}
	if local_ok:
		_clear_pending_revocation(local_pid)
		switch_to(local_pid)
		return {"ok": true, "profile_id": local_pid, "offline": true}
	if local_pid.is_empty():
		return {"ok": false, "reason_key": "login_needs_online"}
	return {"ok": false, "reason_key": "login_failed"}


## Log the active student out: flush, queue the server-side credential
## revocation (sent by the sync drain when connectivity allows), clear
## the session + in-memory identity. NOTHING is deleted: the profile,
## progress file, sealed credential copy and every pending attempt
## (still stamped with this student's id) survive for their next login.
func logout() -> void:
	_ensure_loaded()
	SaveStore.flush()
	var pid: String = active_profile_id()
	if not pid.is_empty() and is_enrolled(pid):
		var entry: Dictionary = _entry_mutable(pid)
		if not entry.is_empty():
			entry["pending_revocation"] = {
				"queued_at_ms": int(Time.get_unix_time_from_system() * 1000.0),
			}
			_write_index()
	_index["logged_in_profile_id"] = ""
	_write_index()
	GameState.clear_session_memory()
	profiles_changed.emit()
	if not pid.is_empty():
		enrollment_changed.emit(pid)


## Sends queued logout revocations. A credential is forgotten only after
## the server acknowledges its revocation; offline logouts stay queued
## (and the credential inert behind the login gate) until then.
func retry_pending_revocation() -> int:
	_ensure_loaded()
	var revoked: int = 0
	var check: Dictionary = ApiClient.validate_base_url(ApiClient.configured_base_url())
	if not bool(check.get("ok", false)):
		return 0
	for p in all_profiles():
		var d: Dictionary = p as Dictionary
		var pid: String = str(d.get("id", ""))
		if pid.is_empty() or not d.has("pending_revocation"):
			continue
		var credential: String = credential_for(pid)
		if credential.is_empty():
			var entry0: Dictionary = _entry_mutable(pid)
			if not entry0.is_empty():
				entry0.erase("pending_revocation")
				_write_index()
			continue
		var response: Dictionary = await _post_json(
			ApiClient.build_url(str(check["base"]), "/v1/students/logout"), {}, credential, {})
		if bool(response.get("ok", false)):
			forget_credential(pid)
			var entry: Dictionary = _entry_mutable(pid)
			if not entry.is_empty():
				entry.erase("pending_revocation")
				_write_index()
			revoked += 1
	return revoked


## Confirms a pending registration for an existing local profile. On success,
## stores credential and clears pending state; no duplicate profile is created.
func register_and_join_pending(profile_id: String, pending: Dictionary, pin: String) -> Dictionary:
	_ensure_loaded()
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return {"ok": false, "reason": "no such student"}
	var base: String = ApiClient.configured_base_url()
	var check: Dictionary = ApiClient.validate_base_url(base)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "no server address"))}
	var body := {
		"class_code": str(pending.get("class_code", "")).strip_edges(),
		"pin": pin.strip_edges(),
		"device_uid": _device_uid_for(profile_id),
		"display_name": str(pending.get("display_name", entry.get("display_name", ""))).strip_edges(),
		"grade": str(pending.get("grade", entry.get("grade", ""))).strip_edges(),
		"section": str(pending.get("section", entry.get("section", ""))).strip_edges(),
		"app_version": str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
	}
	var response: Dictionary = await _post_json(
		ApiClient.build_url(str(check["base"]), "/v1/enroll/join"), body, "", {})
	if not bool(response.get("ok", false)):
		return {"ok": false, "reason": str(response.get("reason", "the server could not be reached"))}
	var data: Variant = response.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "reason": "the server's answer could not be read"}
	var payload: Dictionary = data as Dictionary
	var credential: String = str(payload.get("credential", ""))
	if credential.is_empty():
		return {"ok": false, "reason": "the server did not issue an enrollment"}
	var enrollment: Dictionary = _empty_enrollment()
	enrollment["class_code"] = str(payload.get("class_code", body["class_code"]))
	enrollment["roster_ref"] = str(payload.get("roster_ref", ""))
	enrollment["student_id"] = int(payload.get("student_id", 0))
	enrollment["class_id"] = int(payload.get("class_id", 0))
	enrollment["linked_at_ms"] = Time.get_ticks_msec()
	entry["enrollment"] = enrollment
	var sn := str(payload.get("display_name", "")).strip_edges()
	var sg := str(payload.get("grade", "")).strip_edges()
	var ss := str(payload.get("section", "")).strip_edges()
	if not sn.is_empty(): entry["display_name"] = sn
	if not sg.is_empty(): entry["grade"] = ProfileStore.normalize_grade(sg)
	if not ss.is_empty(): entry["section"] = ss
	entry.erase("pending_registration")
	_write_index()
	store_credential(profile_id, credential)
	enrollment_changed.emit(profile_id)
	profiles_changed.emit()
	return {"ok": true, "reason": "", "profile_id": profile_id}


## Removes this student's link to the class.
##
## The SERVER keeps the student's history; this only forgets the credential on
## this device, so the next attempt is not uploaded under a link the teacher
## has ended. A teacher who wants the binding itself gone uses the dashboard's
## release-device action.
func unenroll(profile_id: String) -> void:
	_ensure_loaded()
	var entry: Dictionary = _entry_mutable(profile_id)
	if entry.is_empty():
		return
	entry["enrollment"] = _empty_enrollment()
	_write_index()
	# The sealed credential goes with the link: keeping it would leave a secret
	# on the device for a link the teacher has ended.
	forget_credential(profile_id)
	enrollment_changed.emit(profile_id)
	profiles_changed.emit()


## A stable, unique device id for this student on this phone.
##
## The server binds one live device per student, so two students sharing a
## phone must present different ids. The value is derived from the device's
## own pseudonymous uid and the profile id, so it is stable for that student,
## different for every other student, and carries nothing personal.
func _device_uid_for(profile_id: String) -> String:
	var device: String = str(GameState.get_identity("student_uid", ""))
	if device.is_empty():
		device = "device"
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(("%s:%s" % [device, profile_id]).to_utf8_buffer())
	return context.finish().hex_encode().substr(0, 32)


## One POST, with the rules this module owns: the address was validated, the
## body is JSON, the credential travels in a header, and NOTHING secret is
## ever printed - not here, not in the error path.
func _post_json(url: String, body: Dictionary, credential: String,
		headers: Dictionary) -> Dictionary:
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = ApiClient.REQUEST_TIMEOUT_SECONDS
		add_child(_http)
	var all_headers: Dictionary = {
		"Content-Type": "application/json",
		"Accept": "application/json",
	}
	for key: String in headers.keys():
		all_headers[key] = str(headers[key])
	if not credential.is_empty():
		all_headers["X-Device-Credential"] = credential
	# `HTTPRequest.request()` takes its headers as a `PackedStringArray` of
	# "Name: value" lines, not a dictionary.
	var header_lines := PackedStringArray()
	for key: String in all_headers.keys():
		header_lines.append("%s: %s" % [key, str(all_headers[key])])
	var err: int = _http.request(url, header_lines, HTTPClient.METHOD_POST,
		JSON.stringify(body))
	if err != OK:
		return {"ok": false, "reason": "the request could not be sent",
			"status": 0, "data": null}
	var response: Array = await _http.request_completed
	var result: int = int(response[0])
	var code: int = int(response[1])
	# The body arrives as a BYTE ARRAY. `str()` on it gives the text of the
	# array, not the response, and nothing can parse that - so every answer
	# would look like an empty one.
	var raw: String = ""
	var payload_bytes: Variant = response[3]
	if payload_bytes is PackedByteArray:
		raw = (payload_bytes as PackedByteArray).get_string_from_utf8()
	else:
		raw = str(payload_bytes)
	var data: Variant = null
	if not raw.strip_edges().is_empty():
		data = JSON.parse_string(raw)
	if result != HTTPRequest.RESULT_SUCCESS:
		# A transport failure: no route, no DNS, a timeout, a refused
		# connection. This is what "offline" looks like from here.
		return {"ok": false, "reason": "the server could not be reached",
			"status": 0, "data": null}
	if code >= 200 and code < 300:
		return {"ok": true, "reason": "", "status": code, "data": data}
	# The server refused on purpose. Say what it said, in its own words,
	# with anything secret removed.
	var reason: String = "the server refused the request"
	if typeof(data) == TYPE_DICTIONARY:
		var error: Variant = (data as Dictionary).get("error", {})
		if typeof(error) == TYPE_DICTIONARY:
			reason = str((error as Dictionary).get("detail", reason))
	return {"ok": false, "reason": ApiClient.redact(reason), "status": code,
		"data": data}
