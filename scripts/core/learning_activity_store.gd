extends Node

## SEPARATE LEARNING-ACTIVITY PERFORMANCE — NOT official Progress Check.
##
## Official Progress Check remains `AttemptStore` -> `/v1/attempts:record` ->
## `official_attempts`. This store is a separate append-only local log
## `user://learning_activity_attempts.json`, uploaded to staging Worker
## `/v1/learning-activity-attempts:record` -> `learning_activity_attempts`.
##
## Scored records are recorded ONLY when a real scoring mechanism exists. No
## numerical score is invented. Completion-only simulations use
## `not_scored=true`, `score_earned=null`, `max_score=null`, `pct=null`,
## `correct_count=null`, `incorrect_count=null`, `completion_status='completed'`.
##
## Student identity is local `profile_local_id`; server resolves authoritative
## `student_id` from `X-Device-Credential`. Shared device UID is not identity.

const ACTIVITIES_PATH := "user://learning_activity_attempts.json"
const SYNC_PENDING := "pending"
const SYNC_SYNCING := "syncing"
const SYNC_SYNCED := "synced"
const SYNC_FAILED := "failed"
const SYNC_LOCAL_ONLY := "local_only"
const MAX_RETRIES := 5
const MAX_AUTO_ATTEMPTS := 8

var _records: Array = []
var _loaded: bool = false
var _unsaved: bool = false
var _isolated: bool = false
var _path: String = ACTIVITIES_PATH
var _retries_used: int = 0
var last_write_error: String = ""

func _ready() -> void:
	_ensure_loaded()

func begin_isolated() -> void:
	_isolated = true
	_loaded = true
	_records = []
func end_isolated() -> void:
	_isolated = false
	_loaded = false
	_ensure_loaded()
func set_storage_path_override(path: String) -> void:
	_path = path if not path.strip_edges().is_empty() else ACTIVITIES_PATH
	_loaded = false
	_records = []
func clear() -> void:
	_records = []
	_unsaved = true
	if not _isolated:
		_do_write()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _unsaved:
			retry_pending()

func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_records = _read()
	_reconcile_loaded()

func _read() -> Array:
	if _isolated:
		return []
	var path := ProjectSettings.globalize_path(_path)
	if not FileAccess.file_exists(path):
		return []
	var raw := FileAccess.get_file_as_string(path)
	if raw.strip_edges().is_empty():
		return []
	var parsed: Variant = JSON.parse_string(raw)
	return parsed if parsed is Array else []

func _reconcile_loaded() -> void:
	for r in _records:
		var d: Dictionary = r
		if not d.has("sync_status"):
			d["sync_status"] = SYNC_LOCAL_ONLY
		if not d.has("sync_attempts"):
			d["sync_attempts"] = 0
		if not d.has("last_sync_error"):
			d["last_sync_error"] = ""
		if not d.has("last_sync_at_ms"):
			d["last_sync_at_ms"] = 0

func make_attempt_id(profile_id: String, law_id: String, session_no: int, activity_type: String, taken_at_ms: int) -> String:
	var suffix := ""
	for i in 8:
		suffix += "0123456789abcdef"[randi() % 16]
	return "la:%s:%s:s%d:%s:%d:%s" % [profile_id, law_id, session_no, activity_type, taken_at_ms, suffix]

## Record a scored learning activity. No claims about official Progress Check.
func record_scored(attempt_id: String, law_id: String, session_no: int,
		activity_name: String, activity_type: String,
		score_earned: float, max_score: float, correct_count: int, incorrect_count: int,
		profile_local_id: String = "", sync_status: String = "",
		started_at_ms: int = -1, completed_at_ms: int = -1, xp_earned: int = -1,
		metadata: Dictionary = {}) -> Dictionary:
	var total: int = correct_count + incorrect_count
	var pct: int = -1
	if max_score > 0.0:
		pct = int(round(score_earned / max_score * 100.0))
	elif total > 0:
		pct = int(round(float(correct_count) / float(total) * 100.0))
	return _record(attempt_id, law_id, session_no, activity_name, activity_type,
		false, score_earned, max_score, pct, correct_count, incorrect_count,
		"completed", profile_local_id, sync_status, started_at_ms, completed_at_ms, xp_earned, metadata)

## Record completion-only activity. NOT a numerical score.
func record_completion(attempt_id: String, law_id: String, session_no: int,
		activity_name: String, activity_type: String,
		profile_local_id: String = "", sync_status: String = "",
		started_at_ms: int = -1, completed_at_ms: int = -1,
		metadata: Dictionary = {}) -> Dictionary:
	return _record(attempt_id, law_id, session_no, activity_name, activity_type,
		true, -1.0, -1.0, -1, -1, -1, "completed",
		profile_local_id, sync_status, started_at_ms, completed_at_ms, -1, metadata)

func _record(attempt_id: String, law_id: String, session_no: int,
		activity_name: String, activity_type: String, not_scored: bool,
		score_earned: float, max_score: float, pct: int, correct_count: int, incorrect_count: int,
		completion_status: String, profile_local_id: String, sync_status: String,
		started_at_ms: int, completed_at_ms: int, xp_earned: int, metadata: Dictionary) -> Dictionary:
	_ensure_loaded()
	if attempt_id.strip_edges().is_empty():
		last_write_error = "no attempt id"
		return {}
	var existing: Dictionary = _find(attempt_id)
	if not existing.is_empty():
		return existing
	var now_ms: int = int(Time.get_unix_time_from_system() * 1000.0)
	var completed_ms: int = completed_at_ms if completed_at_ms >= 0 else now_ms
	var state: String = sync_status.strip_edges()
	if state.is_empty():
		state = SYNC_LOCAL_ONLY
	elif not [SYNC_PENDING, SYNC_SYNCING, SYNC_SYNCED, SYNC_FAILED, SYNC_LOCAL_ONLY].has(state):
		state = SYNC_LOCAL_ONLY
	var rec := {
		"attempt_id": attempt_id,
		"profile_local_id": profile_local_id,
		"law_id": law_id,
		"session_no": session_no,
		"session_title": _session_title(session_no),
		"activity_name": activity_name,
		"activity_type": activity_type,
		"not_scored": not_scored,
		"score_earned": null if not_scored or score_earned < 0.0 else score_earned,
		"max_score": null if not_scored or max_score <= 0.0 else max_score,
		"pct": null if not_scored or pct < 0 else pct,
		"correct_count": null if not_scored or correct_count < 0 else correct_count,
		"incorrect_count": null if not_scored or incorrect_count < 0 else incorrect_count,
		"completion_status": completion_status,
		"started_at_ms": null if started_at_ms < 0 else started_at_ms,
		"completed_at_ms": completed_ms,
		"client_taken_at_ms": completed_ms,
		"app_version": str(ProjectSettings.get_setting("application/config/version", "0.0.0")),
		"xp_earned": null if xp_earned < 0 else xp_earned,
		"metadata": metadata,
		"sync_status": state,
		"sync_attempts": 0,
		"last_sync_error": "",
		"last_sync_at_ms": 0,
		"server_received_at": "",
	}
	_records.append(rec)
	_do_write()
	return rec

func _session_title(session_no: int) -> String:
	var s = ContentDB.session_by_id(session_no)
	if s is Dictionary and not s.is_empty():
		return str(s.get("title", s.get("title_en", "Session %d" % session_no)))
	return "Session %d" % session_no

func records() -> Array:
	_ensure_loaded()
	return _records.duplicate(true)
func records_for_profile(profile_id: String) -> Array:
	var out: Array = []
	for r in records():
		if str((r as Dictionary).get("profile_local_id", "")) == profile_id:
			out.append(r)
	return out
func record_by_id(attempt_id: String) -> Dictionary:
	for r in records():
		if str((r as Dictionary).get("attempt_id", "")) == attempt_id:
			return r as Dictionary
	return {}
func has_attempt(attempt_id: String) -> bool:
	return not record_by_id(attempt_id).is_empty()
func sync_state_of(rec: Dictionary) -> String:
	return str(rec.get("sync_status", SYNC_LOCAL_ONLY))
func mark_syncing(attempt_id: String) -> bool:
	var r: Dictionary = _find(attempt_id)
	if r.is_empty():
		return false
	r["sync_status"] = SYNC_SYNCING
	r["sync_attempts"] = int(r.get("sync_attempts", 0)) + 1
	_do_write()
	return true
func set_sync_state(attempt_id: String, state: String, reason: String = "") -> void:
	var r: Dictionary = _find(attempt_id)
	if r.is_empty():
		return
	r["sync_status"] = state
	r["last_sync_error"] = reason
	if state != SYNC_FAILED:
		r.erase("sync_failure_kind")
	if state == SYNC_SYNCED or state == SYNC_PENDING or state == SYNC_SYNCING:
		r["last_sync_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
	_do_write()
## Stamps WHY a failed record failed (`credential_dead` vs `permanent`).
## Mirrors AttemptStore.set_failure_kind: promotion resurrects only
## credential-dead failures, once the owner holds a credential again.
func set_failure_kind(attempt_id: String, kind: String) -> void:
	var r: Dictionary = _find(attempt_id)
	if r.is_empty():
		return
	if kind.is_empty():
		r.erase("sync_failure_kind")
	else:
		r["sync_failure_kind"] = kind
	_do_write()
func set_server_received_at(attempt_id: String, stamp: String) -> void:
	var r: Dictionary = _find(attempt_id)
	if not r.is_empty():
		r["server_received_at"] = stamp
		_do_write()
func recover_interrupted() -> void:
	for r in _records:
		if str((r as Dictionary).get("sync_status", "")) == SYNC_SYNCING:
			(r as Dictionary)["sync_status"] = SYNC_PENDING
	_do_write()
## Promotes one student's device-only learning records to `pending` once the
## student holds a server credential. Same rule as the official store:
## match on the stamped profile id only, never on the active profile.
## Also resurrects `failed` records whose only refusal was a dead
## credential (`sync_failure_kind == "credential_dead"`); permanent
## refusals stay failed. Mirrors AttemptStore.promote_local_only_for_profile.
func promote_local_only_for_profile(profile_id: String) -> int:
	_ensure_loaded()
	if profile_id.is_empty():
		return 0
	var changed: int = 0
	for r in _records:
		var d: Dictionary = r as Dictionary
		if str(d.get("profile_local_id", "")) != profile_id:
			continue
		var state: String = str(d.get("sync_status", SYNC_LOCAL_ONLY))
		var resurrect: bool = state == SYNC_FAILED \
			and str(d.get("sync_failure_kind", "")) == "credential_dead"
		if state != SYNC_LOCAL_ONLY and not resurrect:
			continue
		d["sync_status"] = SYNC_PENDING
		d["sync_attempts"] = 0
		d["last_sync_at_ms"] = 0
		d["last_sync_error"] = ""
		d.erase("sync_failure_kind")
		changed += 1
	if changed > 0:
		_do_write()
	return changed
## Quarantines one student's not-yet-uploaded learning records after a
## definitive credential rejection, mirroring AttemptStore: this student's
## `pending`/`syncing` records become `failed` with the reason recorded and
## are kept under their owner; nobody else's records are touched.
func quarantine_pending_for_profile(profile_id: String, reason: String) -> int:
	_ensure_loaded()
	if profile_id.is_empty():
		return 0
	var changed: int = 0
	for r in _records:
		var d: Dictionary = r as Dictionary
		if str(d.get("profile_local_id", "")) != profile_id:
			continue
		var st: String = str(d.get("sync_status", SYNC_LOCAL_ONLY))
		if st != SYNC_PENDING and st != SYNC_SYNCING:
			continue
		d["sync_status"] = SYNC_FAILED
		d["sync_failure_kind"] = "credential_dead"
		d["last_sync_error"] = reason
		d["last_sync_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
		changed += 1
	if changed > 0:
		_do_write()
	return changed
func eligible_records() -> Array:
	_ensure_loaded()
	var out: Array = []
	for r in _records:
		var d: Dictionary = r as Dictionary
		var st: String = str(d.get("sync_status", SYNC_LOCAL_ONLY))
		if st != SYNC_PENDING and st != SYNC_FAILED and st != SYNC_SYNCING:
			continue
		if int(d.get("sync_attempts", 0)) >= MAX_AUTO_ATTEMPTS and st != SYNC_FAILED:
			continue
		out.append(d.duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("completed_at_ms", 0)) < int(b.get("completed_at_ms", 0)))
	return out
func is_due_for_retry(attempt_id: String, cooldown_ms: int) -> bool:
	var r: Dictionary = record_by_id(attempt_id)
	if r.is_empty():
		return false
	var last_ms: int = int(r.get("last_sync_at_ms", 0))
	if last_ms <= 0:
		return true
	return int(Time.get_unix_time_from_system() * 1000.0) - last_ms >= cooldown_ms
func retry_pending(ignore_budget: bool = false) -> bool:
	_ensure_loaded()
	if not _unsaved:
		return true
	if not ignore_budget and _retries_used >= MAX_RETRIES:
		return false
	if ignore_budget:
		_do_write()
		return not _unsaved
	_retries_used += 1
	_do_write()
	return not _unsaved
func sync_counts_for(profile_id: String) -> Dictionary:
	var out := {"pending":0,"syncing":0,"synced":0,"failed":0,"local_only":0,"total":0}
	for r in records_for_profile(profile_id):
		var st: String = sync_state_of(r)
		if out.has(st):
			out[st] = int(out[st]) + 1
		out["total"] = int(out["total"]) + 1
	return out

func _find(attempt_id: String) -> Dictionary:
	for r in _records:
		if str((r as Dictionary).get("attempt_id", "")) == attempt_id:
			return r as Dictionary
	return {}

func _do_write() -> void:
	if _isolated:
		_unsaved = false
		return
	var data := JSON.stringify(_records, "  ")
	if _write_atomic(ProjectSettings.globalize_path(_path), data):
		_unsaved = false
		_retries_used = 0
		last_write_error = ""
	else:
		_unsaved = true

func _write_atomic(path: String, data: String) -> bool:
	var dir := path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var tmp := path + ".tmp"
	var bak := path + ".bak"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		last_write_error = "could not open tmp"
		return false
	f.store_string(data)
	f.close()
	if FileAccess.file_exists(path):
		DirAccess.rename_absolute(path, bak)
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		if FileAccess.file_exists(bak):
			DirAccess.rename_absolute(bak, path)
		last_write_error = "rename failed"
		return false
	return true
