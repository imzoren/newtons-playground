extends Node

## DURABLE OFFICIAL ASSESSMENT ATTEMPTS.
##
## A local, append-only log of every completed official Progress Check run,
## written to `user://attempts.json`.
##
## ## WHY THIS IS NOT IN `savegame.json`
##
## `SaveStore` holds CURRENT state - the best score, the set of completed
## sessions, the unlocked laws. That is what the game reads. `attempts.json`
## holds HISTORY - one record per run - which nothing in the game currently
## reads but a future teacher dashboard and a Phase 4 sync queue will.
##
## Keeping them apart matters because their lifetimes differ:
##   - `savegame.json` is rewritten in place; its shape is whatever the current
##     version expects, and a migration that remaps session numbers
##     (`game_state.gd:_migrate_sessions_to_eight`) legitimately rewrites it.
##   - `attempts.json` is append-only. A record written once is never edited,
##     never merged, and never re-keyed when a migration runs.
##
## Sharing one file would mean every schema migration risked deleting
## assessment history that cannot be re-earned.
##
## ## NOT PRACTICE MODE
##
## This store holds OFFICIAL attempts only. Practice writes to
## `Router.practice_data`, which is memory and dies with the process, and
## touches neither `SaveStore` nor this file. That isolation is the whole
## safety property: a practice run cannot appear here, cannot award XP, and
## cannot complete a session.
##
## ## NO CLASSROOM SYNC
##
## This store keeps the local, append-only history of official Progress Checks.
## There is no network upload: the classroom-PIN component was removed entirely,
## so records never leave this device. `attempts.json` is the evidence of what
## the learner sat; it is kept local, like every other part of progress.

const ATTEMPTS_PATH := "user://attempts.json"

## The record's own durability on this device.
const LOCAL_SAVED := "saved"
const LOCAL_UNSAVED := "unsaved"

## The shape a record is expected to have, and the key it is deduplicated on.
## Written once and never edited.
const ATTEMPT_ID := "attempt_id"

## How many retries ONE LAUNCH will try to push unsaved attempts to disk.
##
## Bounded deliberately. A retry is one full re-serialisation and rename of
## `attempts.json`, and retrying a broken disk a hundred times would spend the
## learner's battery and block the main thread for no gain. After this many
## failures the store stops trying by itself and the UI says so; the records
## stay in memory and the NEXT successful write heals them, because the whole
## array is written whole.
const MAX_RETRIES := 5

## ## THE UPLOAD STATES
##
## A record's `sync_status` says what has happened to it on the way to the
## teacher's dashboard:
##
##   pending    saved here, waiting to be offered to the server
##   syncing    a request is in flight right now
##   synced     the server said `stored` or `duplicate`
##   failed     the server refused it in a way retrying cannot fix
##   local_only deliberately never for the server
##
## A record written BEFORE this feature existed has NO `sync_status` field at
## all. Such a record is treated as `local_only` and is never uploaded: it
## was sat before any enrollment existed, so there is no student on the
## server it could belong to, and guessing one would be worse than leaving it
## where it is. The absence is meaningful and is never "repaired" by writing
## a value into an old record.
const SYNC_PENDING := "pending"
const SYNC_SYNCING := "syncing"
const SYNC_SYNCED := "synced"
const SYNC_FAILED := "failed"
const SYNC_LOCAL_ONLY := "local_only"

## How many times one record may be offered automatically. After this many
## attempts it stays `pending` - never lost, never uploaded in a loop - and
## waits for a manual retry.
const MAX_AUTO_ATTEMPTS := 8

## Which file the log lives in. Redirected by a verification run so a test
## cannot touch a developer's real history.
var _path: String = ATTEMPTS_PATH


## Points the log at another file. Used by the verification harness.
func set_storage_path_override(path: String) -> void:
	_path = path if not path.strip_edges().is_empty() else ATTEMPTS_PATH
	_loaded = false
	_records = []

var _records: Array = []
var _loaded: bool = false

## True when this process must not read or write the real log.
##
## `SaveStore` has had this since Phase 2, and `AttemptStore` did not - which
## was a live hazard: several harness sections call `AttemptStore.clear()` to
## set up, and `clear()` DELETES `attempts.json`. Any such call made after the
## guarded persistence section had already restored the developer's own file
## destroyed it, with nothing reported.
##
## `clear()` is the dangerous one, which is why this is checked there and in
## the write path rather than being left to callers to remember.
var _isolated: bool = false

## Runs this process against memory only: no file is ever read or written.
##
## Called by the dev harnesses for everything EXCEPT the persistence section,
## which calls `end_isolated` because proving the on-disk path is the entire
## point of those tests.
func begin_isolated() -> void:
	_isolated = true
	_loaded = true
	_records = []

## Leaves isolated mode and re-reads the real file.
func end_isolated() -> void:
	_isolated = false
	_loaded = false
	_ensure_loaded()

## True while the in-memory log holds records that are NOT yet on disk.
##
## This is the honest state behind "we wrote it": `record()` appends and writes
## in one call, so a write failure leaves a record that exists ONLY in memory.
## Before this flag existed, that state was unobservable - the record was
## appended, the failure was pushed to a log nobody reads, and the Results
## screen showed a permanent-looking score for an attempt that would vanish on
## the next launch.
var _unsaved: bool = false

## How many retries this launch has already spent. Reset by any success.
var _retries_used: int = 0

func _ready() -> void:
	_ensure_loaded()

## A retry at the moments the OS actually gets control: the app going to the
## background or coming back, and a window close request.
##
## A write is one rename of a small file, so this is cheap - but it is still
## main-thread disk I/O, which is why it is gated on `_unsaved` and bounded by
## `MAX_RETRIES`. An app that is merely being closed will retry at most once
## here; an app that keeps failing stops rather than grinding.
##
## Note what this does NOT claim: a force-stop or a low-memory kill gives the
## process no chance to run this at all. Nothing that lives in memory survives
## that, and nothing here pretends otherwise - see `retry_pending`.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_IN \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _unsaved:
			retry_pending()

# ---------------------------------------------------------------- reading

## Re-reads the log from disk, recovering from the backup when the primary is
## unreadable.
##
## This is what a cold launch does, and it is the ONLY place the recovery
## guarantee is honoured: a truncated primary is restored from
## `attempts.json.bak` and the restoration is reported, rather than being
## quietly read as an empty log.
##
## When NEITHER can be read the damaged files are preserved under `.corrupt`
## and the log stays empty - reported, not silent. Starting over is the honest
## outcome; pretending nothing happened is not.
func reload() -> void:
	_loaded = false
	_ensure_loaded()
	_recover_if_needed()

func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_records = _read_with_recovery()
	_reconcile_loaded()

## Brings records written by an OLDER build up to the current shape.
##
## ## WHY THIS IS NOT OPTIONAL
##
## `attempts.json` holds assessments a learner has already sat. Phase 3C added
## `answers` and `local_status`, and a file written before that has neither. The
## `answers` default to `[]`, which is what makes such a record un-uploadable
## rather than malformed.
##
## The point of doing this ONCE, at load, is that every reader sees one shape.
## A field that is merely absent and a field that is present-and-empty mean the
## same thing here, and normalising them at the boundary means the record is
## consistent for whatever local code reads it later.
func _reconcile_loaded() -> int:
	var changed := 0
	for r in _records:
		var rec: Dictionary = r as Dictionary
		if not rec.has("local_status"):
			rec["local_status"] = LOCAL_SAVED
			changed += 1
		if not rec.has("answers"):
			# Absent means "written before answers were stored", which is
			# exactly the empty-array case. Said in the record so a diagnostics
			# code can explain it rather than shrugging.
			rec["answers"] = []
			changed += 1
	if changed > 0:
		# Written through the normal atomic path so the repaired state is
		# durable, and a crash here cannot leave half-reconciled records.
		_do_write()
	return changed

## Primary first, then backup, then empty - and reported at each step.
func _read_with_recovery() -> Array:
	if _isolated:
		return []
	var primary: Array = _try_read_array(_path)
	if not primary.is_empty():
		return primary
	var backup: Array = _try_read_array(_path + ".bak")
	if not backup.is_empty():
		push_warning("AttemptStore: attempts.json was unreadable; recovered %d "
			% backup.size() + "record(s) from its backup.")
		# Restore the primary so the next launch does not go through recovery.
		_records = backup
		last_write_error = ""
		if not _write_atomic(_path, JSON.stringify(backup, "  ")):
			push_warning("AttemptStore: could not restore the primary from the "
				+ "backup: %s" % last_write_error)
		return backup
	# Neither is usable. Only treat it as genuinely empty when there was nothing
	# to lose in the first place; otherwise preserve the evidence and say so.
	if FileAccess.file_exists(_path) or FileAccess.file_exists(_path + ".bak"):
		_preserve_corrupt_files()
	return []

## Called after a reload so a corrupt state is preserved even if the caller
## never re-reads. A no-op when the log loaded cleanly.
func _recover_if_needed() -> void:
	if _loaded and _records.is_empty():
		# `_ensure_loaded` already handled preservation on the way in, so there
		# is nothing left to do; this hook exists for a future repair prompt.
		pass

## The log, newest last. A copy, so a caller cannot mutate the store's state.
func all_attempts() -> Array:
	_ensure_loaded()
	return _records.duplicate()

## How many attempts are recorded.
func count() -> int:
	_ensure_loaded()
	return _records.size()

## Records by id, for local reads such as diagnostics or results review.
func record_by_id(attempt_id: String) -> Dictionary:
	_ensure_loaded()
	return _find(attempt_id)

## Whether an attempt id is already recorded. Used to guarantee that reopening
## Results can never append a second copy of the same run.
func has_attempt(attempt_id: String) -> bool:
	_ensure_loaded()
	for r in _records:
		if str((r as Dictionary).get("attempt_id", "")) == attempt_id:
			return true
	return false

# ------------------------------------------------- synchronization state

## The upload state of a record.
##
## An ABSENT `sync_status` means the record predates synchronization, and the
## answer is `local_only`. That is not a default that could be "repaired"
## later: the record sat before any enrollment existed, so there is no student
## on the server it could belong to.
func sync_state_of(record: Dictionary) -> String:
	var raw: String = str(record.get("sync_status", ""))
	if raw.is_empty():
		return SYNC_LOCAL_ONLY
	return raw


## Every record belonging to one student, oldest first.
func records_for_profile(profile_id: String) -> Array:
	_ensure_loaded()
	var out: Array = []
	for r in _records:
		var rec: Dictionary = r as Dictionary
		if str(rec.get("profile_local_id", "")) == profile_id:
			out.append(rec)
	out.sort_custom(func(a, b): return _taken_at(a) < _taken_at(b))
	return out


func _taken_at(record: Dictionary) -> int:
	return int(record.get("taken_at_ms", 0))


## The records that may be offered to the server, oldest first.
##
## A record qualifies only when it says so: it carries an explicit
## `sync_status` of `pending` (or `syncing`, which the queue recovers first),
## it belongs to a student, and it holds the answers the server needs to
## re-score it. Everything else - old records, local-only records, records
## with no verifiable answers - stays on the device.
func eligible_records() -> Array:
	_ensure_loaded()
	var out: Array = []
	for r in _records:
		var rec: Dictionary = r as Dictionary
		var state: String = sync_state_of(rec)
		if state != SYNC_PENDING and state != SYNC_SYNCING:
			continue
		if str(rec.get("profile_local_id", "")).is_empty():
			continue
		var answers: Variant = rec.get("answers", [])
		if typeof(answers) != TYPE_ARRAY or (answers as Array).is_empty():
			# The server re-scores from the answers. A record without them
			# cannot be verified, so it is not offered.
			continue
		out.append(rec)
	out.sort_custom(func(a, b): return _taken_at(a) < _taken_at(b))
	return out


## Whether a record may be offered again, or is still cooling down.
func is_due_for_retry(attempt_id: String, cooldown_ms: int) -> bool:
	var rec: Dictionary = record_by_id(attempt_id)
	if rec.is_empty():
		return false
	if int(rec.get("sync_attempts", 0)) >= MAX_AUTO_ATTEMPTS:
		# Offered too many times already. It stays `pending` and waits for a
		# manual retry - never uploaded in a loop, never deleted.
		return false
	var last: int = int(rec.get("last_sync_at_ms", 0))
	if last <= 0:
		return true
	# Wall-clock milliseconds (unix), NOT process ticks: ticks reset every
	# launch, so a persisted tick value would suppress retries after a
	# restart until the new process's ticks overtook the old value. Legacy
	# tick-valued stamps are tiny next to unix time, so old records read as
	# long-overdue and retry immediately - the safe direction.
	return int(Time.get_unix_time_from_system() * 1000.0) - last >= cooldown_ms


## Marks a record as being uploaded RIGHT NOW, durably, before the request
## leaves. A process killed after this leaves a `syncing` record, which the
## next launch recovers to `pending`.
func mark_syncing(attempt_id: String) -> bool:
	return _update_sync_state(attempt_id, SYNC_SYNCING, "", true)


## Sets a record's upload state and records why.
func set_sync_state(attempt_id: String, state: String, reason: String = "") -> bool:
	return _update_sync_state(attempt_id, state, reason, false)


## Stamps WHY a failed record failed, in machine-readable form.
##
## `credential_dead` means the record was refused only because its owner's
## credential was gone: once the student holds a credential again (open
## re-registration queued by `Profiles.revoke_dead_credential`), promotion
## resurrects exactly these records to `pending` for another offer.
## `permanent` refusals (the server rejected this record itself) stay failed
## forever. The distinction is what lets a credential death be recoverable
## without resurrecting genuinely refused attempts into a retry loop.
func set_failure_kind(attempt_id: String, kind: String) -> bool:
	_ensure_loaded()
	for i in range(_records.size()):
		var rec: Dictionary = _records[i] as Dictionary
		if str(rec.get("attempt_id", "")) != attempt_id:
			continue
		if kind.is_empty():
			rec.erase("sync_failure_kind")
		else:
			rec["sync_failure_kind"] = kind
		_do_write()
		return true
	return false


func _update_sync_state(attempt_id: String, state: String, reason: String,
		keep_counter: bool) -> bool:
	_ensure_loaded()
	for i in range(_records.size()):
		var rec: Dictionary = _records[i] as Dictionary
		if str(rec.get("attempt_id", "")) != attempt_id:
			continue
		rec["sync_status"] = state
		rec["last_sync_error"] = reason
		if state != SYNC_FAILED:
			rec.erase("sync_failure_kind")
		if state == SYNC_SYNCED:
			rec["last_sync_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
		elif state == SYNC_SYNCING:
			rec["last_sync_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
		elif state == SYNC_PENDING:
			# A retry counts, so a record that keeps failing stops being
			# offered automatically and waits for a person.
			rec["sync_attempts"] = int(rec.get("sync_attempts", 0)) + 1
			rec["last_sync_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
		_do_write()
		return true
	return false


## Sets the XP a run earned, on the record.
##
## The attempt is written BEFORE the XP is awarded - the record is the
## durable fact, and the reward is derived from it - so the device's own award
## is attached afterwards. It is ADVISORY metadata: the server records it and
## never ranks by it. A run with no XP recorded keeps NULL, which is not the
## same as zero.
func set_xp_earned(attempt_id: String, amount: int) -> bool:
	_ensure_loaded()
	for i in range(_records.size()):
		var rec: Dictionary = _records[i] as Dictionary
		if str(rec.get("attempt_id", "")) != attempt_id:
			continue
		rec["xp_earned"] = amount
		_do_write()
		return true
	return false


## Returns every interrupted `syncing` record to `pending`.
##
## A record that was being uploaded when the process died is not known to be
## on the server, so the honest state is "not uploaded yet". The server makes
## the re-offer safe: the attempt id is its idempotency key, so a record that
## DID arrive comes back as `duplicate` and the same row is kept.
func recover_interrupted() -> int:
	_ensure_loaded()
	var changed: int = 0
	for r in _records:
		var rec: Dictionary = r as Dictionary
		if str(rec.get("sync_status", "")) == SYNC_SYNCING:
			rec["sync_status"] = SYNC_PENDING
			rec["sync_attempts"] = int(rec.get("sync_attempts", 0)) + 1
			changed += 1
	if changed > 0:
		_do_write()
	return changed


## Promotes one student's device-only records to `pending`.
##
## A record sat before its student had a server credential is `local_only`:
## correctly identified (it carries that student's profile id, stamped at
## record time) but with nobody to upload it to. Once the student registers,
## that identity is established, and the record becomes offerable. Matching
## is on the stamped `profile_local_id` ONLY - a record with no profile id is
## never reassigned to whoever happens to be active now.
##
## The same sweep also resurrects records quarantined by a dead credential
## (`failed` with `sync_failure_kind == "credential_dead"`): the record was
## never refused on its own merits, only because there was no live
## credential to offer it under. With a credential held again it returns to
## `pending` with a fresh attempt budget. Genuinely refused records
## (`permanent`, or pre-dating the failure-kind stamp) stay failed.
func promote_local_only_for_profile(profile_id: String) -> int:
	_ensure_loaded()
	if profile_id.is_empty():
		return 0
	var changed: int = 0
	for r in _records:
		var rec: Dictionary = r as Dictionary
		if str(rec.get("profile_local_id", "")) != profile_id:
			continue
		var state: String = sync_state_of(rec)
		var resurrect: bool = state == SYNC_FAILED \
			and str(rec.get("sync_failure_kind", "")) == "credential_dead"
		if state != SYNC_LOCAL_ONLY and not resurrect:
			continue
		rec["sync_status"] = SYNC_PENDING
		rec["sync_attempts"] = 0
		rec["last_sync_at_ms"] = 0
		rec["last_sync_error"] = ""
		rec.erase("sync_failure_kind")
		changed += 1
	if changed > 0:
		_do_write()
	return changed


## How many records a student has in each state.
func sync_counts_for(profile_id: String) -> Dictionary:
	_ensure_loaded()
	var counts := {"pending": 0, "syncing": 0, "synced": 0, "failed": 0,
		"local_only": 0, "total": 0}
	for r in records_for_profile(profile_id):
		counts["total"] = int(counts["total"]) + 1
		var state: String = sync_state_of(r as Dictionary)
		if counts.has(state):
			counts[state] = int(counts[state]) + 1
	return counts


## How many of a student's records are not on the server yet.
func unsynced_count_for(profile_id: String) -> int:
	var counts: Dictionary = sync_counts_for(profile_id)
	return int(counts.get("pending", 0)) + int(counts.get("syncing", 0)) \
		+ int(counts.get("failed", 0))


## Quarantines one student's not-yet-uploaded records after the server
## definitively rejected that student's credential (deleted/released account
## discovered at sync time).
##
## Every `pending`/`syncing` record of THIS student - and only this student -
## becomes `failed` (permanently rejected) with the reason recorded. The
## records themselves are KEPT, still stamped with their owner: an attempt is
## work that cannot be re-earned, and a quarantined record can never be
## uploaded under another student's credential. `synced` records are server
## truth and stay synced; `local_only` records were never offered and stay
## exactly as they are. Returns how many records were quarantined.
func quarantine_pending_for_profile(profile_id: String, reason: String) -> int:
	_ensure_loaded()
	if profile_id.is_empty():
		return 0
	var changed: int = 0
	for r in _records:
		var rec: Dictionary = r as Dictionary
		if str(rec.get("profile_local_id", "")) != profile_id:
			continue
		var state: String = sync_state_of(rec)
		if state != SYNC_PENDING and state != SYNC_SYNCING:
			continue
		rec["sync_status"] = SYNC_FAILED
		rec["sync_failure_kind"] = "credential_dead"
		rec["last_sync_error"] = reason
		rec["last_sync_at_ms"] = int(Time.get_unix_time_from_system() * 1000.0)
		changed += 1
	if changed > 0:
		_do_write()
	return changed


## Marks a removed student's records so they can never be uploaded.
##
## The records are KEPT: an attempt is work that cannot be re-earned, and the
## server may already hold some of them. They are only made ineligible, so a
## later upload cannot attribute them to somebody else.
func mark_profile_removed(profile_id: String) -> int:
	_ensure_loaded()
	var changed: int = 0
	for r in _records:
		var rec: Dictionary = r as Dictionary
		if str(rec.get("profile_local_id", "")) != profile_id:
			continue
		if str(rec.get("sync_status", "")) == SYNC_LOCAL_ONLY:
			continue
		rec["sync_status"] = SYNC_LOCAL_ONLY
		rec["last_sync_error"] = "this student was removed from the device"
		changed += 1
	if changed > 0:
		_do_write()
	return changed

# ---------------------------------------------------------------- writing

## A stable, unique id for one run.
##
## `<session>:<epoch_ms>:<random>`:
##   - readable when a teacher or a developer is looking at the log by hand
##   - collision-safe: the millisecond timestamp and a random suffix make it
##     unique even for two runs on two devices inside the same second
##   - stable: the SAME id is reused on every retry of the same run, which is
##     what makes a Phase 4 upload idempotent
static func make_attempt_id(student_uid: String, session_no: int, taken_at_ms: int) -> String:
	var suffix: String = ""
	for i in 16:
		suffix += "0123456789abcdef"[randi() % 16]
	return "%s:s%d:%d:%s" % [student_uid, session_no, taken_at_ms, suffix]

## Records one official attempt.
##
## Returns the stored record, or {} when the run was not a recordable
## assessment. A run is not recordable when:
##   - it has no attempt id (a run that never completed)
##   - its session id does not resolve to a real session
##   - its totals are inconsistent (see below)
##   - its id is already in the log (a Results screen reopened, a double-finish,
##     a retry that reused an id)
##
## ## THE TOTAL IS CHECKED AGAINST THE VERIFIED BANK
##
## `ContentDB.question_count_for_session` is the project's single source of
## truth for how many questions a session actually has, and
## `GameState.is_perfect_run` already refuses a set that does not match it. The
## attempt log has to apply the SAME rule, or the log and the progression
## rules can disagree: a record could say `perfect: true` for a run that the
## official rules correctly refused to complete. A short, padded or missing
## total is therefore rejected here too.
##
## Reusing `GameState.is_perfect_run` rather than re-deriving the check is what
## keeps them consistent - there is one rule, stated once.
##
## Separation of durability from pipelines.
##
## `answers` is a list of `{qid, choice}` pairs in ORIGINAL bank index order,
## supplied by `QuizEngine.settled_answers()`. It remains in the record so a
## learner (or a re-created results review) can see precisely what was answered;
## no upload happens anywhere in this build.
##
## It is OPTIONAL at this level so that a record written by older code, or by a
## test, still saves. A record without verifiable answers is marked by its
## answers being empty rather than by a status field.
func record(attempt_id: String, law_id: String, session_no: int,
		correct: int, total: int, perfect: bool, taken_at_ms: int,
		answers: Array = [], profile_local_id: String = "",
		sync_status: String = "") -> Dictionary:
	_ensure_loaded()
	if attempt_id.strip_edges().is_empty():
		last_write_error = "no attempt id"
		return {}
	if session_no <= 0:
		# A session id is needed to know what the total SHOULD be. Without one
		# nothing can be validated, so nothing is recorded.
		last_write_error = "no session id"
		return {}
	var want: int = ContentDB.question_count_for_session(session_no)
	if want <= 0:
		# A session with no questions has no legitimate assessment to record, and
		# its law must not be gated on it either.
		last_write_error = "session %d has no questions" % session_no
		return {}
	if total <= 0 or total != want:
		last_write_error = "total %d does not match the %d questions in session %d" \
			% [total, want, session_no]
		return {}
	if correct < 0 or correct > total:
		last_write_error = "correct %d is outside 0..%d" % [correct, total]
		return {}
	# `perfect` is not taken from the caller: it is re-derived from the same
	# numbers the official rules use, so a caller cannot label a run perfect.
	var true_perfect: bool = (
		GameState.is_perfect_run(session_no, correct, total)
		and correct == total
	)
	if perfect and not true_perfect:
		# The caller claimed perfect on numbers that are not perfect. Record
		# what actually happened rather than what was claimed.
		push_warning("AttemptStore: rejecting a 'perfect' claim for session %d "
			% session_no + "(%d of %d)." % [correct, total])
	if has_attempt(attempt_id):
		# Already there. Re-recording would put the same run in twice, so the
		# second call is a no-op that reports what is stored.
		return _find(attempt_id)
	var normal_answers: Array = _normalise_answers(answers, want)
	var record_dict := {
		"attempt_id": attempt_id,
		# The pseudonymous device identifier. Stored on every record so the
		# schema is identical whether identity existed at the time or not.
		"student_uid": _student_uid(),
		"law_id": law_id,
		"session": session_no,
		"correct": correct,
		"total": total,
		"pct": int(round(float(correct) / float(maxi(1, total)) * 100.0)),
		"perfect": true_perfect,
		# Device clock. Untrusted for ordering - a student can change it - but
		# it is what the learner saw, so it is kept for display and a server
		# `server_received_at` will be the authoritative ordering key.
		"taken_at_ms": taken_at_ms,
		"app_version": _app_version(),
		# The record's durability on this device. There is no network state in
		# this build - attempts are local history.
		"local_status": LOCAL_SAVED,
		"answers": normal_answers,
	}
	# ## WHO THIS ATTEMPT BELONGS TO, AND WHETHER IT IS FOR THE SERVER
	#
	# `profile_local_id` names the student who sat this paper on this shared
	# phone. It is the reason two students can share a device without their
	# work being mixed, and the reason an upload can never use the wrong
	# student's credential.
	#
	# `sync_status` is EXPLICIT. A record with no status field is an old
	# record and is treated as `local_only`; a record written now always
	# carries one, so "may this be uploaded?" is answerable from the record
	# alone.
	var state: String = sync_status.strip_edges()
	if state.is_empty():
		state = SYNC_LOCAL_ONLY
	elif state != SYNC_PENDING and state != SYNC_SYNCING and state != SYNC_SYNCED \
			and state != SYNC_FAILED and state != SYNC_LOCAL_ONLY:
		state = SYNC_LOCAL_ONLY
	record_dict["profile_local_id"] = profile_local_id.strip_edges()
	record_dict["sync_status"] = state
	record_dict["sync_attempts"] = 0
	record_dict["last_sync_error"] = ""
	record_dict["last_sync_at_ms"] = 0
	if normal_answers.is_empty():
		# Said in the record so a diagnostics screen can explain exactly why,
		# rather than leave the caller to infer it from a missing field.
		record_dict["answers_error"] = (
			"no verifiable answers were captured for this run")
	_records.append(record_dict)
	_do_write()
	return record_dict

## Normalises an answer set, or returns [] when it could never be trusted.
##
## Checked HERE, at record time, rather than leaving it to be inferred later:
## a record written here is one the learner has just been shown a score for,
## and the log must not carry a fabricated "answers" array that no code could
## ever validate.
##
## Returns [] for "unusable", which is distinct from "an empty answer set", so
## the caller never confuses the two.
func _normalise_answers(answers: Array, want: int) -> Array:
	if answers.size() != want:
		return []
	var out: Array = []
	var seen: Dictionary = {}
	for a in answers:
		if not (a is Dictionary):
			return []
		var qid: String = str((a as Dictionary).get("qid", "")).strip_edges()
		var choice: Variant = (a as Dictionary).get("choice")
		if qid.is_empty() or seen.has(qid):
			return []
		# `choice` must be a real integer. JSON makes 1.0 a float, and the
		# server refuses a float outright, so a value that merely looks numeric
		# is not good enough. An integral float is accepted and coerced, because
		# a round-trip through JSON would otherwise make every stored value a
		# float and permanently unsyncable.
		if choice is float:
			if not is_equal_approx(choice, floor(choice)):
				return []
			choice = int(choice)
		if not (choice is int) or int(choice) < 0:
			return []
		seen[qid] = true
		out.append({"qid": qid, "choice": int(choice)})
	return out

func _find(attempt_id: String) -> Dictionary:
	for r in _records:
		if str((r as Dictionary).get("attempt_id", "")) == attempt_id:
			return r as Dictionary
	return {}

## The device's pseudonymous identifier.
##
## Generated on first use and kept in its own file so that a progress reset
## does not orphan attempts that are already linked to it. It is random and is
## derived from nothing personal - not the name, not the device id.
func _student_uid() -> String:
	var existing: String = str(GameState.get_identity("student_uid", ""))
	if not existing.is_empty():
		return existing
	var uid: String = ""
	for i in 24:
		uid += "0123456789abcdef"[randi() % 16]
	GameState.set_identity("student_uid", uid)
	return uid

## The app version, so a record can be traced to a build. Read from the
## engine's own build metadata rather than hardcoded, which would go stale.
func _app_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))

## Writes the log to disk, preserving the last known-good history.
##
## ## WHY THIS IS ITS OWN CODE, NOT SaveStore's
##
## The log is a JSON ARRAY, not an object, so `SaveStore._try_read` - which
## only accepts a Dictionary - cannot read it. So this duplicates the parts of
## that implementation which matter, deliberately and in one place:
##
##   - the primary is replaced atomically (write-to-tmp then rename)
##   - the backup is refreshed from the NEW primary, so the rollback point
##     always matches the newest durable state
##
## ## PRIMARY FIRST, THEN THE ROLLBACK POINT
##
## The order is primary-then-backup, not the reverse. Writing the backup first
## leaves it permanently one write behind, so a truncated primary restores only
## the state from *before* the most recent attempt - which loses that attempt,
## and an attempt cannot be re-earned. Primary-first means the data is safe and
## only the rollback point can be stale, and a stale rollback is corrected by
## the next successful write.
##
## If the primary is unreadable but the backup is good, the backup is restored
## and LOUDLY reported. If BOTH are bad, the store does NOT silently start over:
## the damaged files are moved aside under `.corrupt` so a human or a future
## repair flow can still look at them, and the failure is reported. An attempt
## cannot be re-earned, so "keep working and lose the history quietly" is the
## one outcome that must not happen.
func _do_write() -> void:
	# In isolation the in-memory state IS the state, and no file may be touched.
	# Checked here as well as in `clear()`, because every caller reaches the disk
	# through this one function.
	if _isolated:
		_unsaved = false
		last_write_error = ""
		return
	# NOTE the state this leaves behind on failure. A record that is in
	# `_records` but not in the file is the one state that used to be invisible:
	# the caller saw a returned record and moved on. `_unsaved` is what the UI
	# and the retry loop read.
	var payload: String = JSON.stringify(_records, "  ")
	if payload.is_empty():
		last_write_error = "could not serialise the attempt log"
		_unsaved = true
		push_warning("AttemptStore: %s." % last_write_error)
		return

	# 1. Replace the primary atomically. This is the authoritative state and
	#    it must land first: if the backup write fails afterwards, the data is
	#    still on disk and only the rollback point is stale.
	if not _write_atomic(_path, payload):
		push_warning("AttemptStore: could not write the attempt log. %s"
			% last_write_error)
		_unsaved = true
		return

	# 2. The primary now holds EVERY record, including any that failed
	#    earlier: the array is written whole, so one success heals all of them.
	_unsaved = false
	_retries_used = 0

	# 3. Refresh the rollback point from what is now on disk, so the backup
	#    always matches the newest durable state rather than lagging a write
	#    behind. A failure here is NOT fatal: the primary is already correct
	#    and the older backup is still a valid earlier state.
	#
	#    So this is the one failure that must NOT set `_unsaved` - the attempt
	#    IS durable at this point, and saying otherwise would tell the learner
	#    an attempt was lost when the only stale thing is the rollback point.
	#
	#    The previous version wrote the backup BEFORE the primary, which left
	#    it permanently one write behind - a truncated primary then restored
	#    only the state from before the most recent attempt, losing that
	#    attempt. An attempt cannot be re-earned, so "the newest durable state
	#    is always recoverable" is the property that must hold.
	var fresh: String = _file_text(_path)
	if not fresh.is_empty():
		if not _write_atomic(_path + ".bak", fresh):
			# The primary IS durable, so this is not a lost attempt - but the
			# rollback point is now stale, and that is exactly the state a
			# diagnostic has to be able to see.
			#
			# Clearing `last_write_error` unconditionally here - as this once
			# did - erased the very message the failed backup had just set, so
			# the store reported a clean write while holding a stale rollback
			# point. The flag is cleared only on the path where everything
			# actually succeeded.
			push_warning("AttemptStore: backup could not be refreshed: %s"
				% last_write_error)
			return
	last_write_error = ""

## The exact bytes of a file, or "" when it cannot be read. Used to copy the
## primary into the backup verbatim rather than re-serialising it, so the backup
## is a byte-for-byte record of a state that was known to work.
func _file_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var t: String = file.get_as_text()
	file.close()
	return t

## Serialises and atomically replaces `target` with `payload`.
##
## Shared by the primary and the backup so both get the same treatment. A
## failure returns false, sets `last_write_error`, and leaves whatever was at
## `target` alone.
func _write_atomic(target: String, payload: String) -> bool:
	if payload.is_empty():
		last_write_error = "refusing to write an empty %s" % target.get_file()
		return false
	var tmp := FileAccess.open(target + ".tmp", FileAccess.WRITE)
	if tmp == null:
		last_write_error = "could not open %s.tmp for writing" % target.get_file()
		return false
	tmp.store_string(payload)
	tmp.close()
	var err: int = DirAccess.rename_absolute(target + ".tmp", target)
	if err != OK:
		last_write_error = "rename failed for %s (error %d)" % [target.get_file(), err]
		DirAccess.remove_absolute(target + ".tmp")
		return false
	return true

## Reads a file as a JSON ARRAY, or returns [] when it is missing, truncated or
## not an array. The array counterpart of `SaveStore._try_read`.
func _try_read_array(path: String) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return []
	var text := file.get_as_text()
	file.close()
	if text.strip_edges().is_empty():
		return []
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) == TYPE_ARRAY:
		return parsed as Array
	push_warning("AttemptStore: %s did not parse as a JSON array." % path.get_file())
	return []

## Set when the last write could not be completed honestly. Read by the harness
## so a test can tell "not persisted" from "persisted", and by a diagnostics
## screen rather than being swallowed.
var last_write_error: String = ""

## Puts the damaged files aside instead of destroying them, and reports.
##
## Called when NEITHER the primary nor the backup can be read. The history is
## already gone at that point; the only thing left to do is preserve the
## evidence and say so loudly, rather than presenting a fresh empty log as if
## that were normal.
func _preserve_corrupt_files() -> void:
	var dir := DirAccess.open("user://")
	for suffix in ["", ".bak"]:
		var p: String = _path + suffix
		if not FileAccess.file_exists(p):
			continue
		var aside: String = p + ".corrupt"
		if dir != null:
			if dir.file_exists(aside.get_file()):
				dir.remove(aside.get_file())
			dir.rename(p.get_file(), aside.get_file())
		push_warning("AttemptStore: preserved damaged %s as %s."
			% [p.get_file(), aside.get_file()])

## Confirms the durable log on disk really matches the records in memory, and
## reports whether it does.
##
## `record()` already writes synchronously, so this is not needed to make an
## ordinary write reach the disk. It exists because "we wrote it" and "it is
## still there and still correct" are different claims: the first is made by
## the write, the second has to be re-checked afterwards, and the harness needs
## a way to assert it.
##
## It used to be a documented no-op that only called `_ensure_loaded()`, which
## meant a caller checking durability was checking nothing at all. It now
## actually compares what is on disk against what is in memory, and returns
## false - rather than quietly reporting success - if they have diverged.
func flush_to_disk() -> bool:
	_ensure_loaded()
	var expected: String = JSON.stringify(_records, "  ")
	if expected.is_empty():
		# An empty log is a legitimate state and is written as `[]`.
		expected = "[]"
	var actual: String = _file_text(_path)
	if actual == expected:
		return true
	# No file at all agrees with holding no records - that is a fresh install,
	# not a divergence. Reporting failure here would mean the check cries wolf on
	# the most ordinary state there is, and a check that cries wolf is ignored.
	if actual.strip_edges().is_empty() and _records.is_empty():
		return true
	last_write_error = "attempt log on disk does not match the records in memory"
	push_warning("AttemptStore: %s." % last_write_error)
	return false

# ---------------------------------------------------------------- retrying

## True while the log in memory holds attempts that are not on disk.
##
## This is the honest answer to "is the run I just took safe?". A Results
## screen that ignores it shows a permanent-looking score for an attempt that
## may never reach the disk.
func has_unsaved_attempts() -> bool:
	_ensure_loaded()
	return _unsaved

## How many AUTOMATIC retries this launch has already spent.
##
## Read by a diagnostic so "it gave up" is a fact somebody can look at rather
## than an inference from silence. The kill switch itself lives in
## `retry_pending`.
func retries_used() -> int:
	return _retries_used

## How many of the in-memory attempts are not yet on disk. A count rather
## than a flag so the UI can say "2 results" rather than "something".
func unsaved_attempt_count() -> int:
	_ensure_loaded()
	if not _unsaved:
		return 0
	return _records.size() - _count_on_disk()

func _count_on_disk() -> int:
	var on_disk: Array = _try_read_array(_path)
	var n := 0
	for r in on_disk:
		for m in _records:
			if str((m as Dictionary).get(ATTEMPT_ID, "")) == \
					str((r as Dictionary).get(ATTEMPT_ID, "")):
				n += 1
				break
	return n

## Tries to push the unsaved attempts to disk, and reports whether the log is
## durable afterwards.
##
## ## WHY THIS CANNOT PROMISE SURVIVAL
##
## The records are in MEMORY. A force-stop, a low-memory kill or a power loss
## ends the process without running this, and the attempt is gone - it was
## never on disk, and it cannot be re-earned. `attempts.json.bak` holds the
## last state that DID reach the disk, not the one that failed. What this
## mechanism buys is: the record is not lost to a transient failure the app
## can still recover from (a momentary full disk, a rename that lost a race),
## and the learner is TOLD the difference. It does not, and must not be
## described as, a durability guarantee.
##
## ## `ignore_budget`
##
## Automatic retries - the lifecycle ones in `_notification` - are bounded by
## `MAX_RETRIES` per launch, so a device that can never write does not spend
## its battery and block its main thread forever.
##
## An EXPLICIT retry is different in kind: it is one write, at a moment a
## caller has deliberately chosen (the learner has just reached the Results
## screen, the app is resuming), and it cannot loop because it performs a
## single write and returns. Those pass `ignore_budget = true`, so a retry that
## would actually succeed is never refused merely because five background ones
## already failed.
##
## A success resets the counter either way, so a later failure gets the full
## budget again.
##
## Non-recursive: `_do_write()` never calls back into here, so there is no
## path that can nest a retry inside a retry.
func retry_pending(ignore_budget: bool = false) -> bool:
	_ensure_loaded()
	if not _unsaved:
		return true
	if not ignore_budget and _retries_used >= MAX_RETRIES:
		# Out of automatic budget. The records stay in memory and keep the store
		# honest; they are still healed by the next successful write from
		# `record()`, and by an explicit retry.
		return false
	if ignore_budget:
		# Not budgeted: an explicit retry is a single write, so it needs no
		# allowance - but it must not consume the automatic budget either, or
		# one visit to the Results screen would exhaust five background ones.
		_do_write()
		return not _unsaved
	_retries_used += 1
	_do_write()
	return not _unsaved

## The recorded log, but only the attempts that are safe on disk. Used by a
## test to prove a retry does not resurrect or duplicate anything.
func durable_attempt_ids() -> Array:
	var out: Array = []
	for r in _try_read_array(_path):
		out.append(str((r as Dictionary).get(ATTEMPT_ID, "")))
	return out

## Drops every record and clears the log and its backup.
##
## NOT called by `reset_progress`. A progress reset clears game state, not the
## durable history of what a learner has done. This exists so that a developer
## or a future "deactivate device" flow has an explicit, deliberate way to
## discard the log.
##
## The backup goes too: leaving a good `.bak` behind would resurrect the
## supposedly-discarded history on the next recovery, which is not what a
## deliberate "forget this" asked for.
## Removes `path` whether it is a FILE or an EMPTY DIRECTORY.
##
## The file test alone is not enough: `FileAccess.file_exists()` returns FALSE
## for a directory, so a path that had somehow become a directory was skipped by
## every cleanup that used it - and the rename into it then kept failing forever,
## with nothing able to remove what stood in the way. A clear that leaves the
## obstacle standing is not a clear.
func _remove_any(path: String) -> void:
	if DirAccess.dir_exists_absolute(path):
		if DirAccess.remove_absolute(path) == OK:
			return
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

func clear() -> void:
	_ensure_loaded()
	_records.clear()
	# Nothing is outstanding any more: there is no in-memory copy to lose.
	_unsaved = false
	_retries_used = 0
	# The one genuinely destructive call in this file, so it is the one that
	# honours isolation. Every other write path already returns early from
	# `_do_write`.
	if _isolated:
		return
	for suffix in ["", ".bak", ".tmp", ".corrupt"]:
		_remove_any(_path + suffix)
	push_warning("AttemptStore: the attempt log was cleared.")
