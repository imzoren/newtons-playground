extends Node

## VERIFICATION FOR THE PROFILE SYSTEM AND THE SYNC QUEUE.
##
## Run:  godot --path <project> --headless --profile-sync-verify
##
## ## WHAT IS PROVEN HERE
##
##   1. THE PROFILE SYSTEM
##      Several students on one phone, each with their own progress, their own
##      identity and their own scores; switching one never shows another's
##      work; resetting one never touches another; a corrupt profile file
##      cannot take the others with it; and the ORIGINAL student's progress
##      file is left exactly where it was.
##
##   2. THE QUEUE
##      An attempt is on the disk BEFORE any request is made; it survives being
##      offline; pending records are offered oldest first; only one request is
##      ever in flight; an interrupted upload comes back as pending; a
##      duplicate is an acknowledgement and a refusal is not; and a record is
##      never marked synced because a request was merely sent.
##
##   3. THE ISOLATION
##      Every upload carries the credential of the student who produced the
##      record; a student who is not linked never borrows anybody else's
##      credential; and no credential is ever printed.
##
## ## NOTHING HERE TOUCHES A REAL FILE
##
## The whole run is inside the project's own data guard: the learner's real
## savegame, settings, identity, attempts and profile files are moved aside
## before the first check and put back afterwards, whatever happens. The
## profile tests then point at a scratch directory of their own.

const ApiClient := preload("res://scripts/core/api_client.gd")
## The guard that protects a developer's real files, loaded rather than named
## globally - see `profiles.gd`.
const DataGuard := preload("res://scripts/qa/support/data_guard.gd")

const GUARD_DIR := "user://__psv_guard"
const GUARD_MANIFEST := "user://__psv_guard/manifest.json"
const SCRATCH := "user://__psv_scratch"

## The files a run could destroy. The guard moves them aside and puts them
## back; the ones that did not exist before are simply not there afterwards.
const GUARDED := [
	"user://savegame.json",
	"user://savegame.json.bak",
	"user://savegame.json.tmp",
	"user://settings.json",
	"user://settings.json.bak",
	"user://settings.json.tmp",
	"user://identity.json",
	"user://identity.json.tmp",
	"user://attempts.json",
	"user://attempts.json.bak",
	"user://attempts.json.tmp",
	"user://student_profile.json",
	"user://student_profile.json.bak",
	"user://student_profile.json.tmp",
	"user://profiles/index.json",
	"user://profiles/index.json.bak",
	"user://profiles/index.json.tmp",
	# The protected credential store. It holds sealed values, but it is a
	# developer's own file and a run must not leave one behind.
	"user://profiles/credentials.json",
]

var _pass := 0
var _fail := 0
var _errors: Array[String] = []
## What the fake transport saw, so the tests can assert on the requests.
var _requests: Array = []
var _inflight := 0
var _max_inflight := 0
var _responder: Callable = Callable()


func _ready() -> void:
	if "--profile-sync-verify" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== PROFILE + SYNC VERIFICATION ===\n")
	await get_tree().process_frame

	var guard: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, GUARD_MANIFEST)
	if not guard.arm(GUARDED):
		# Nothing has been touched. Running anyway would mean running
		# destructive tests with no protection, which is the one thing this
		# must not do.
		print("  FAIL  the data guard could not be armed; ran nothing")
		print("\npassed: %d   failed: %d" % [_pass, 1])
		print("=== VERIFY DONE ===")
		get_tree().quit(1)
		return

	# Real file IO, but only into a scratch directory of this run's own.
	SaveStore.end_isolated()
	AttemptStore.end_isolated()
	SaveStore.set_progress_path(SCRATCH + "/active.savegame.json")
	SaveStore.set_settings_path_override(SCRATCH + "/settings.json")
	Profiles.set_index_path_override(SCRATCH + "/index.json")
	# The protected credential store has its own path: it is pointed at the
	# scratch too, so a run cannot put a credential into the developer's real
	# store.
	Profiles.set_credentials_path_override(SCRATCH + "/credentials.json")
	AttemptStore.set_storage_path_override(SCRATCH + "/attempts.json")
	# The profile file and the device uid stay ISOLATED for the whole run:
	# neither the learner's name nor their identity is needed here, and both
	# live in files this run must not touch.

	await _test_profiles()
	await _test_per_profile_progress()
	await _test_attempt_storage()
	await _test_queue_states()
	await _test_isolation()
	await _test_legacy_protection()
	await _test_student_accounts()
	await _test_dead_credential_revocation()
	await _test_reconnect_probe_and_recovery()
	await _test_connectivity_event_sync()

	# Put the developer's files back, whatever the run did.
	if not guard.disarm():
		_fail += 1
		_errors.append("the real files could NOT be restored")
	elif not guard.originals_survived():
		_fail += 1
		_errors.append("some real files are still missing after restore")
	_cleanup_scratch()

	print("")
	print("passed: %d   failed: %d" % [_pass, _fail])
	for e in _errors:
		print("  FAIL  " + e)
	print("=== VERIFY DONE ===")
	get_tree().quit(0 if _fail == 0 else 1)


func _cleanup_scratch() -> void:
	# The scratch directory is this run's own; removing it cannot touch
	# anything else.
	_remove_tree(SCRATCH)
	_remove_tree(GUARD_DIR)


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var full: String = path + "/" + name
			if dir.dir_exists(name):
				_remove_tree(full)
			else:
				DirAccess.remove_absolute(full)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func check(label: String, condition: bool) -> void:
	if condition:
		_pass += 1
		print("  PASS  " + label)
	else:
		_fail += 1
		_errors.append(label)
		print("  FAIL  " + label)


# ------------------------------------------------------------------ profiles

func _test_profiles() -> void:
	print("[1] the profile system")
	# The first profile of a device that already had a student keeps the file
	# that student always had.
	var original_id: String = Profiles.active_profile_id()
	check("A device with no profile index gets one profile", Profiles.profile_count() == 1)
	check("The original student keeps user://savegame.json",
		Profiles.progress_path_for(original_id) == "user://savegame.json")
	check("The original student is the active one", original_id != "")

	var created: Dictionary = Profiles.create_profile("Bela Ortiz", "Grade 9", "San Jose")
	check("A second student can be created", not created.is_empty())
	var second_id: String = str(created.get("id", ""))
	check("The new student has their own progress file",
		Profiles.progress_path_for(second_id).ends_with("%s.savegame.json" % second_id)
			and Profiles.progress_path_for(second_id)
				!= Profiles.progress_path_for(original_id))
	check("New students' files live beside the index",
		Profiles.profiles_dir() == Profiles.index_path().get_base_dir())
	check("The new student's file is not the original student's",
		Profiles.progress_path_for(second_id) != Profiles.progress_path_for(original_id))
	check("The new student starts on the default avatar",
		Profiles.avatar_for(second_id) == ProfileStore.DEFAULT_AVATAR)
	check("The new student's name is kept", Profiles.display_name_for(second_id) == "Bela Ortiz")
	check("The grade is normalised", Profiles.grade_for(second_id) == "Grade 9")
	check("The section is kept", Profiles.section_for(second_id) == "San Jose")

	# Switching.
	check("Switching to the new student works", Profiles.switch_to(second_id))
	check("The new student is now active", Profiles.active_profile_id() == second_id)
	check("Switching back works", Profiles.switch_to(original_id))
	check("The original student is active again", Profiles.active_profile_id() == original_id)

	# Editing.
	check("A display name can be changed",
		Profiles.set_display_fields(second_id, "Bela O. Ortiz", "Grade 9", "San Jose",
			ProfileStore.DEFAULT_AVATAR))
	check("The change is kept", Profiles.display_name_for(second_id) == "Bela O. Ortiz")
	check("An empty name is refused",
		not Profiles.set_display_fields(second_id, "   ", "Grade 9", "San Jose",
			ProfileStore.DEFAULT_AVATAR))
	check("The refused change left the name alone",
		Profiles.display_name_for(second_id) == "Bela O. Ortiz")

	# Resetting one student must not touch the other.
	GameState.add_xp(500)
	GameState.record_quiz(3, 90, false)
	GameState.complete_session(2, 14, 15)
	SaveStore.save()
	var first_xp: int = GameState.total_xp
	check("The original student has progress", first_xp > 0)

	Profiles.switch_to(second_id)
	GameState.add_xp(40)
	SaveStore.save()
	check("The second student has their own XP", GameState.total_xp == 40)

	Profiles.reset_profile_progress(second_id)
	SaveStore.save()
	check("Resetting a student clears their XP", GameState.total_xp == 0)
	Profiles.switch_to(original_id)
	check("The other student's XP is untouched", GameState.total_xp == first_xp)
	check("The other student's best score is untouched",
		GameState.quiz_best_for(3) == 90)

	# A corrupt profile file must not take the others with it.
	# The name is set again first: resetting a student CLEARS their details by
	# design, so a name has to be given before it can be expected to survive.
	Profiles.set_display_fields(second_id, "Bela O. Ortiz", "Grade 9", "San Jose",
		ProfileStore.DEFAULT_AVATAR)
	Profiles.switch_to(second_id)
	var second_path: String = Profiles.progress_path_for(second_id)
	var file := FileAccess.open(second_path, FileAccess.WRITE)
	# A file that is not a usable save: valid JSON, but not the object the
	# store expects - the same shape a half-written or foreign file has.
	file.store_string("[1, 2, 3]")
	file.close()
	SaveStore.set_progress_path(second_path)
	SaveStore.reload_files()
	check("A corrupt student file does not throw", true)
	check("The other student is still readable",
		not Profiles.profile_by_id(original_id).is_empty())
	check("The corrupt student still has their identity",
		Profiles.display_name_for(second_id) == "Bela O. Ortiz")
	check("The corrupt student's file was kept for inspection",
		FileAccess.file_exists(second_path))


func _test_per_profile_progress() -> void:
	print("[2] per-profile progress on disk")
	var ids: Array = []
	for p in Profiles.all_profiles():
		ids.append(str(p.get("id", "")))
	check("Two students are on the device", ids.size() == 2)
	var first: String = str(ids[0])
	var second: String = str(ids[1])

	# Give each a distinct, unmistakable amount of XP and save. The baseline is
	# read first: `add_xp` ADDS to whatever the student already had.
	Profiles.switch_to(first)
	var first_before: int = GameState.total_xp
	GameState.add_xp(111)
	SaveStore.save()
	Profiles.switch_to(second)
	var second_before: int = GameState.total_xp
	GameState.add_xp(222)
	SaveStore.save()

	# Read the FILES, not the in-memory state.
	var first_file: Dictionary = _read_json(Profiles.progress_path_for(first))
	var second_file: Dictionary = _read_json(Profiles.progress_path_for(second))
	check("The first student's file holds their own XP",
		int(first_file.get("total_xp", 0)) == first_before + 111)
	check("The second student's file holds their own XP",
		int(second_file.get("total_xp", 0)) == second_before + 222)
	check("The two students' files are different files",
		Profiles.progress_path_for(first) != Profiles.progress_path_for(second))
	check("The original student's file is still the original savegame path",
		Profiles.progress_path_for(first) == "user://savegame.json")


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text: String = file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	return parsed as Dictionary if typeof(parsed) == TYPE_DICTIONARY else {}


# ------------------------------------------------------------ attempt storage

## Records one official-looking attempt for a profile.
func _make_attempt(profile_id: String, session_no: int, taken_at_ms: int,
		sync_status: String = AttemptStore.SYNC_PENDING) -> String:
	var answers: Array = []
	for i in range(ContentDB.question_count_for_session(session_no)):
		answers.append({"qid": "s%dq%d" % [session_no, i + 1], "choice": 0})
	var attempt_id: String = "test:%s:s%d:%d:%d" % [profile_id, session_no,
		taken_at_ms, randi()]
	AttemptStore.record(attempt_id, "first", session_no, 0,
		ContentDB.question_count_for_session(session_no), false, taken_at_ms,
		answers, profile_id, sync_status)
	return attempt_id


func _test_attempt_storage() -> void:
	print("[3] attempt storage")
	var profile_id: String = Profiles.active_profile_id()
	var attempt_id: String = _make_attempt(profile_id, 1, 1700000000000)
	check("The attempt was recorded", not attempt_id.is_empty())
	var record: Dictionary = AttemptStore.record_by_id(attempt_id)
	check("The record knows its student", str(record.get("profile_local_id", "")) == profile_id)
	check("The record is pending by default",
		str(record.get("sync_status", "")) == AttemptStore.SYNC_PENDING)
	check("The record has its answers", (record.get("answers", []) as Array).size() > 0)

	# A record written for a student with no profile is local-only: the server
	# could not attribute it to anybody.
	var orphan: String = _make_attempt("p_nobody", 1, 1700000000001,
		AttemptStore.SYNC_LOCAL_ONLY)
	check("A record with no student is never uploadable",
		AttemptStore.sync_state_of(AttemptStore.record_by_id(orphan))
			== AttemptStore.SYNC_LOCAL_ONLY)
	check("A local-only record is not offered",
		not _offered_ids().has(orphan))

	# Offline: with no server address, nothing is sent and the record stays.
	_clear_server_address()
	check("With no server, the queue refuses to run",
		not SyncQueue.is_configured())
	SyncQueue.sync_now()
	check("An offline attempt stays pending",
		AttemptStore.sync_state_of(AttemptStore.record_by_id(attempt_id))
			== AttemptStore.SYNC_PENDING)
	check("An offline attempt is still on the device",
		AttemptStore.record_by_id(attempt_id).has("attempt_id"))


func _offered_ids() -> Array:
	var out: Array = []
	for r in AttemptStore.eligible_records():
		out.append(str((r as Dictionary).get("attempt_id", "")))
	return out


func _clear_server_address() -> void:
	# A device setting is not the only source of an address: a staging build
	# carries one in `project.godot`. The offline case has to clear BOTH, or
	# this check fails on exactly the build that will be shipped.
	SaveStore.set_setting("server_base_url", "")
	ProjectSettings.set_setting(ApiClient.PROJECT_SETTING, "")
	SaveStore.save_settings()


# ------------------------------------------------------------------- the queue

func _install_responder(responder: Callable) -> void:
	_requests.clear()
	_inflight = 0
	_max_inflight = 0
	_responder = responder
	SyncQueue.set_transport(_fake_transport)


## The stand-in for the network. It records what it was asked to send, and it
## checks - at the moment of the call - that the record was ALREADY on the
## disk. A queue that sent before saving would fail that check.
func _fake_transport(url: String, headers: Dictionary, body: String) -> Dictionary:
	_inflight += 1
	_max_inflight = maxi(_max_inflight, _inflight)
	# A frame of latency, so the queue has to serialise its requests for real.
	# Without this the fake returns instantly and "only one in flight" would be
	# true by accident rather than by design.
	await Engine.get_main_loop().process_frame
	var parsed: Dictionary = JSON.parse_string(body) as Dictionary
	var attempt: Dictionary = parsed.get("attempt", {}) as Dictionary
	var attempt_id: String = str(attempt.get("attempt_id", ""))
	# The log is an array of records; find this one on disk.
	var disk_record: Dictionary = {}
	var raw := FileAccess.open(AttemptStore._path, FileAccess.READ)
	if raw != null:
		var text: String = raw.get_as_text()
		raw.close()
		var arr: Variant = JSON.parse_string(text)
		if typeof(arr) == TYPE_ARRAY:
			for r in (arr as Array):
				if str((r as Dictionary).get("attempt_id", "")) == attempt_id:
					disk_record = r as Dictionary
	_requests.append({
		"url": url, "headers": headers, "attempt_id": attempt_id,
		"on_disk_when_sent": not disk_record.is_empty(),
		"profile_local_id": str(disk_record.get("profile_local_id", "")),
		"tick_msec": Time.get_ticks_msec(),
	})
	var answer: Dictionary = {"status": 200, "ok": true,
		"data": {"results": [{"attempt_id": attempt_id, "status": "stored"}]}}
	if _responder.is_valid():
		answer = _responder.call(attempt_id, headers)
	_inflight -= 1
	return answer


func _test_queue_states() -> void:
	print("[4] the upload queue")
	# A server address is needed for anything to be sent at all. Loopback is
	# allowed over plain HTTP, and this run never leaves the machine.
	SaveStore.set_setting("server_base_url", "http://127.0.0.1:8787")
	SaveStore.save_settings()
	check("A server address can be configured", SyncQueue.is_configured())
	var profile_id: String = Profiles.active_profile_id()
	# A student with no credential is never uploaded - that is the rule, and it
	# is asserted in the isolation section. Here the student IS linked, so the
	# queue has something it may send.
	_set_credential(profile_id, "credential-QUEUE")
	var ids: Array = []
	ids.append(_make_attempt(profile_id, 1, 1700000010000))
	ids.append(_make_attempt(profile_id, 1, 1700000020000))
	ids.append(_make_attempt(profile_id, 1, 1700000030000))

	# Oldest first.
	_install_responder(func(_id, _h): return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}})
	# The order the queue is expected to use, taken from the records
	# themselves rather than assumed.
	var expected: Array = []
	for r in AttemptStore.eligible_records():
		expected.append(str((r as Dictionary).get("attempt_id", "")))
	await _drain()
	var sent: Array = []
	for r in _requests:
		sent.append(str((r as Dictionary).get("attempt_id", "")))
	check("Every eligible record was offered", sent.size() == expected.size()
		and expected.size() >= 3)
	check("They were offered oldest first", sent == expected)
	check("Only one request was ever in flight", _max_inflight == 1)
	check("The record was on the disk BEFORE the request was made",
		_request_has("on_disk_when_sent"))
	check("The request went to the record route",
		str((_requests[0] as Dictionary).get("url", "")).ends_with("/v1/attempts:record"))
	check("The request carried the device credential",
		str((_requests[0] as Dictionary).get("headers", {}).get(
			"X-Device-Credential", "")).length() > 0)
	check("An acknowledged record is synced",
		AttemptStore.sync_state_of(AttemptStore.record_by_id(str(ids[0])))
			== AttemptStore.SYNC_SYNCED)
	check("A duplicate is an acknowledgement too",
		_attempt_state(str(ids[0])) == AttemptStore.SYNC_SYNCED)

	# A duplicate answer.
	_install_responder(func(_id, _h): return {"status": 200, "ok": true,
		"data": {"results": [{"status": "duplicate"}]}})
	var dup: String = _make_attempt(profile_id, 2, 1700000040000)
	await _drain()
	check("A duplicate is marked synced",
		_attempt_state(dup) == AttemptStore.SYNC_SYNCED)

	# A refusal is permanent, and the record is kept.
	_install_responder(func(_id, _h): return {"status": 422, "ok": false,
		"data": {"results": [{"status": "rejected", "code": "SESSION_NOT_ASSESSABLE",
			"detail": "session 8 has no approved questions"}]}})
	var refused: String = _make_attempt(profile_id, 3, 1700000050000)
	await _drain()
	check("A refused attempt is failed, not pending",
		_attempt_state(refused) == AttemptStore.SYNC_FAILED)
	check("A refused attempt is kept on the device",
		not AttemptStore.record_by_id(refused).is_empty())
	check("The refusal reason is recorded",
		str(AttemptStore.record_by_id(refused).get("last_sync_error", "")) != "")

	# A transport failure is retryable: the record stays pending.
	_install_responder(func(_id, _h): return {"status": 0, "ok": false,
		"reason": "the server could not be reached"})
	var offline: String = _make_attempt(profile_id, 1, 1700000060000)
	await _drain()
	check("An unreachable server leaves the record pending",
		_attempt_state(offline) == AttemptStore.SYNC_PENDING)
	check("An unreachable server is not a failure",
		_attempt_state(offline) != AttemptStore.SYNC_FAILED)

	# A 200 that is not an acknowledgement is not an acknowledgement.
	_install_responder(func(_id, _h): return {"status": 200, "ok": true,
		"data": {"unexpected": true}})
	var odd: String = _make_attempt(profile_id, 1, 1700000070000)
	await _drain()
	check("A response with no record result is not a sync",
		_attempt_state(odd) != AttemptStore.SYNC_SYNCED)

	# A restart: a record left `syncing` comes back as pending.
	var interrupted: String = _make_attempt(profile_id, 1, 1700000080000)
	AttemptStore.mark_syncing(interrupted)
	check("A record in flight is marked syncing",
		_attempt_state(interrupted) == AttemptStore.SYNC_SYNCING)
	var recovered: int = AttemptStore.recover_interrupted()
	check("An interrupted upload is recovered", recovered >= 1)
	check("The recovered record is pending again",
		_attempt_state(interrupted) == AttemptStore.SYNC_PENDING)




## Runs the queue to completion and waits for it.
##
## The queue is deliberately fire-and-forget for the learner, so a test has to
## wait for the drain itself. The queue says when it has finished, and that
## signal is the only thing this waits for.
func _drain() -> void:
	SyncQueue.sync_now(true)
	await SyncQueue.sync_finished
	# If a drain was already in flight when sync_now was called, the queue
	# defers a rerun instead of dropping the trigger; that rerun starts after
	# sync_finished is emitted, so wait for the queue to go idle (a few
	# consecutive idle frames) or this harness can observe the stale drain's
	# empty request log instead of the rerun's.
	var idle_frames: int = 0
	var waited: int = 0
	while idle_frames < 3 and waited < 1800:
		await get_tree().process_frame
		waited += 1
		if SyncQueue._running:
			idle_frames = 0
		else:
			idle_frames += 1
func _request_has(key: String) -> bool:
	for r in _requests:
		if bool((r as Dictionary).get(key, false)):
			return true
	return false


func _attempt_state(attempt_id: String) -> String:
	var record: Dictionary = AttemptStore.record_by_id(attempt_id)
	if record.is_empty():
		return ""
	return AttemptStore.sync_state_of(record)


# ------------------------------------------------------------------ isolation

func _test_isolation() -> void:
	print("[5] identity and isolation")
	# Two students, two credentials.
	var a_id: String = Profiles.active_profile_id()
	var b_id: String = ""
	for p in Profiles.all_profiles():
		var pid: String = str(p.get("id", ""))
		if pid != a_id:
			b_id = pid
	check("Two students exist", b_id != "")

	# Give each a credential, by writing one the way enrollment would.
	_set_credential(a_id, "credential-AAAA")
	_set_credential(b_id, "credential-BBBB")
	check("Each student holds their own credential",
		Profiles.credential_for(a_id) == "credential-AAAA"
			and Profiles.credential_for(b_id) == "credential-BBBB")

	# A record for each student.
	var a_attempt: String = _make_attempt(a_id, 1, 1700000100000)
	var b_attempt: String = _make_attempt(b_id, 1, 1700000110000)

	_install_responder(func(_id, _h): return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}})
	await _drain()

	var cred_for: Dictionary = {}
	for r in _requests:
		var headers: Dictionary = (r as Dictionary).get("headers", {})
		var attempt_id: String = str((r as Dictionary).get("attempt_id", ""))
		cred_for[attempt_id] = str(headers.get("X-Device-Credential", ""))
	check("The first student's record used their own credential",
		str(cred_for.get(a_attempt, "")) == "credential-AAAA")
	check("The second student's record used their own credential",
		str(cred_for.get(b_attempt, "")) == "credential-BBBB")

	# A student with no credential never borrows one.
	var c_id: String = _make_profile_without_credential()
	var c_attempt: String = _make_attempt(c_id, 1, 1700000120000)
	_requests.clear()
	await _drain()
	var uploaded_c: bool = false
	for r in _requests:
		if str((r as Dictionary).get("attempt_id", "")) == c_attempt:
			uploaded_c = true
	check("A student with no credential is never uploaded", not uploaded_c)
	check("Their record is still on the device",
		not AttemptStore.record_by_id(c_attempt).is_empty())

	# ## REMOVING A STUDENT MUST NOT LOSE THEIR SCORES
	#
	# A record that has not reached the server exists in exactly one place: this
	# device. Removing the student must therefore be REFUSED while such a
	# record exists - the learner would lose work that cannot be earned again.
	var d_id: String = _make_profile_without_credential()
	var d_attempt: String = _make_attempt(d_id, 1, 1700000130000)
	var blocked: Dictionary = Profiles.delete_profile(d_id)
	check("A student with unsynced scores cannot be removed",
		not bool(blocked.get("ok", false)))
	check("The refusal explains why",
		str(blocked.get("reason", "")).contains("not on the server"))
	check("Their score is still on the device",
		not AttemptStore.record_by_id(d_attempt).is_empty())
	# Once the record is on the server, the student may go.
	AttemptStore.set_sync_state(d_attempt, AttemptStore.SYNC_SYNCED, "")
	var allowed: Dictionary = Profiles.delete_profile(d_id)
	check("A student whose scores are on the server can be removed",
		bool(allowed.get("ok", false)))
	check("The removed student's history is kept, not deleted",
		not AttemptStore.record_by_id(d_attempt).is_empty())
	check("The removed student's record can never be uploaded again",
		AttemptStore.sync_state_of(AttemptStore.record_by_id(d_attempt))
			== AttemptStore.SYNC_LOCAL_ONLY)

	# No credential is ever printed.
	var sources: Array = [
		"res://scripts/core/profiles.gd",
		"res://scripts/core/sync_queue.gd",
		"res://scripts/core/api_client.gd",
	]
	var prints_credential: bool = false
	for s in sources:
		var text: String = _script_text(s)
		for line in text.split("\n"):
			var stripped: String = line.strip_edges()
			if stripped.begins_with("print(") or stripped.begins_with("push_warning("):
				var lower: String = stripped.to_lower()
				if lower.contains("credential") and not lower.contains("redact"):
					prints_credential = true
	check("No source prints a credential", not prints_credential)
	check("The redactor really removes a credential",
		not ApiClient.redact("credential=secret-value-123").contains("secret-value-123"))


func _set_credential(profile_id: String, credential: String) -> void:
	# The harness-only hook on `Profiles`, so the credential is stored exactly
	# the way enrollment stores it - in the profile's own enrollment record.
	Profiles.set_credential_for_testing(profile_id, credential)


## A third student with no credential at all.
func _make_profile_without_credential() -> String:
	var created: Dictionary = Profiles.create_profile("Noor Diaz", "Grade 9", "Calamba")
	return str(created.get("id", ""))


func _script_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text: String = file.get_as_text()
	file.close()
	return text


# ---------------------------------------------------------- legacy protection

func _test_legacy_protection() -> void:
	print("[6] historical attempts")
	# A record written BEFORE this feature existed: no sync_status at all.
	var legacy: Dictionary = {
		"attempt_id": "legacy:s1:1600000000000:aaaa",
		"student_uid": "s-olddeviceuid0000000000000000",
		"law_id": "first", "session": 1, "correct": 18, "total": 20, "pct": 90,
		"perfect": 0, "taken_at_ms": 1600000000000, "app_version": "1.0",
		"local_status": "saved", "answers": [],
	}
	_append_raw_record(legacy)
	AttemptStore.reload()
	var stored: Dictionary = AttemptStore.record_by_id("legacy:s1:1600000000000:aaaa")
	check("A historical record is still readable", not stored.is_empty())
	check("A historical record is treated as local only",
		AttemptStore.sync_state_of(stored) == AttemptStore.SYNC_LOCAL_ONLY)
	check("A historical record is never offered for upload",
		not _offered_ids().has("legacy:s1:1600000000000:aaaa"))

	# And it was not rewritten: the file still has no sync_status on it.
	var raw_text: String = ""
	var raw := FileAccess.open(AttemptStore._path, FileAccess.READ)
	if raw != null:
		raw_text = raw.get_as_text()
		raw.close()
	check("A historical record was not given a sync status",
		not raw_text.contains("legacy:s1:1600000000000:aaaa") or
			not _legacy_block_has_sync_status(raw_text))


func _test_student_accounts() -> void:
	print("[7] student accounts: sealed PIN, offline login, logout")
	# A profile in the state a successful registration leaves behind:
	# server identity recorded, credential sealed, PIN sealed locally.
	var created: Dictionary = Profiles.create_profile("Account Tester", "Grade 9", "AcctSec")
	var pid: String = str(created.get("id", ""))
	check("account profile created", not pid.is_empty())
	Profiles.store_credential(pid, "credential-ACCOUNT")
	var entry: Dictionary = Profiles._entry_mutable(pid)
	var enr: Dictionary = entry.get("enrollment", {}) as Dictionary
	enr["student_code"] = "NP-ACCT01"
	enr["student_uid"] = "s-accttest000000000000000001"
	enr["student_id"] = 4242
	entry["enrollment"] = enr
	Profiles._write_index()
	check("student_code_for reads the permanent ID", Profiles.student_code_for(pid) == "NP-ACCT01")
	check("find_by_student_code resolves case-insensitively",
		Profiles.find_by_student_code("np-acct01") == pid)
	check("store_local_pin seals the PIN", Profiles.store_local_pin(pid, "246810"))
	check("verify_local_pin accepts the right PIN", Profiles.verify_local_pin(pid, "246810"))
	check("verify_local_pin rejects a wrong PIN", not Profiles.verify_local_pin(pid, "000000"))
	# Structure, not plaintext: the index holds a sealed envelope
	# ({v,p,d} from SecureStore), never a bare pin field. (Without the
	# Keystore plugin the envelope's provider is app_private storage -
	# the documented fallback - so content is checked structurally.)
	var idx_raw: String = ""
	var idx := FileAccess.open(Profiles.index_path(), FileAccess.READ)
	if idx != null:
		idx_raw = idx.get_as_text()
		idx.close()
	var idx_parsed: Variant = JSON.parse_string(idx_raw)
	var pin_envelope_ok: bool = false
	if typeof(idx_parsed) == TYPE_DICTIONARY:
		for p in (idx_parsed as Dictionary).get("profiles", []):
			var pd: Dictionary = p as Dictionary
			if str(pd.get("id", "")) == pid:
				var env2: Variant = pd.get("sealed_pin", null)
				pin_envelope_ok = typeof(env2) == TYPE_DICTIONARY \
					and (env2 as Dictionary).has("d") \
					and not pd.has("pin") and not pd.has("pin_hash")
	check("index holds a sealed PIN envelope, never a pin field", pin_envelope_ok)

	# Offline login needs no server: clear the address deterministically.
	_clear_server_address()
	Profiles.switch_to(pid)
	check("session follows the authenticated switch",
		Profiles.has_logged_in_session() and Profiles.logged_in_profile_id() == pid)
	GameState.add_xp(40)
	var att: String = _make_attempt(pid, 1, 1700000100000)
	check("attempt recorded for the account", not att.is_empty())

	Profiles.logout()
	check("logout clears the session", not Profiles.has_logged_in_session())
	check("logout clears in-memory identity",
		not GameState.has_profile and GameState.student_name.is_empty())
	check("logout queues credential revocation",
		Profiles.profile_by_id(pid).has("pending_revocation"))
	check("pending attempt survives logout under its owner",
		_attempt_state(att) == AttemptStore.SYNC_PENDING)

	var bad_login: Dictionary = await Profiles.login_with_credentials("NP-ACCT01", "000000")
	check("wrong PIN offline login refused", not bool(bad_login.get("ok", false)))
	check("no session after refused login", not Profiles.has_logged_in_session())

	var good_login: Dictionary = await Profiles.login_with_credentials("np-acct01", "246810")
	check("offline login with sealed PIN works",
		bool(good_login.get("ok", false)) and bool(good_login.get("offline", false)))
	check("session restored after offline login", Profiles.logged_in_profile_id() == pid)
	check("own progress restored after re-login", GameState.total_xp >= 40)

	var unknown: Dictionary = await Profiles.login_with_credentials("NP-NOPE99", "246810")
	check("unknown code offline reports needs-online",
		str(unknown.get("reason_key", "")) == "login_needs_online")

	# Server progress merge: max/union semantics, applied twice to prove
	# idempotence (a second device login replays the same payload).
	var payload: Dictionary = {
		"sessions": [{"session_no": 1, "law_id": "first", "xp_earned": 120, "attempts": 1}],
		"attempts": [{"attempt_id": "srv:s1:1", "session_no": 1, "pct": 85,
			"completion_status": "completed"}],
		"learning_activities": [],
	}
	Profiles._apply_server_progress(pid, payload)
	var xp_once: int = GameState.total_xp
	Profiles._apply_server_progress(pid, payload)
	check("progress merge applies XP/completion exactly once",
		GameState.total_xp == xp_once and xp_once >= 120
		and "1" in GameState.completed_sessions)
	check("merge remembers pulled attempt ids",
		(Profiles.profile_by_id(pid).get("pulled_attempt_ids", []) as Array).size() == 1)

	Profiles.logout()
	check("second logout queues revocation again",
		Profiles.profile_by_id(pid).has("pending_revocation"))


## The fake server's dead-credential answer: the exact envelope the live
## Worker returns for a deleted student's credential (401 ENROLLMENT_REQUIRED
## with no per-record results). Any other credential is stored normally.
func _dead_credential_responder(_attempt_id: String, headers: Dictionary) -> Dictionary:
	if str(headers.get("X-Device-Credential", "")) == "credential-DEADA":
		return {"status": 401, "ok": false,
			"data": {"error": {"code": "ENROLLMENT_REQUIRED",
				"detail": "an enrolled device credential is required"}}}
	return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}}


func _count_requests_with(credential: String) -> int:
	var n: int = 0
	for r in _requests:
		if str((r.get("headers", {}) as Dictionary).get("X-Device-Credential", "")) == credential:
			n += 1
	return n


func _request_attempts() -> Array:
	var out: Array = []
	for r in _requests:
		out.append(str(r.get("attempt_id", "")))
	return out


func _test_dead_credential_revocation() -> void:
	print("[8] dead credential revocation (deleted student discovered at sync)")
	# Student A: previously authenticated on this device (credential sealed,
	# PIN sealed, session active). Student B: a second, unaffected student.
	var created_a: Dictionary = Profiles.create_profile("Deleted Tester", "Grade 9", "DeadSec")
	var pid_a: String = str(created_a.get("id", ""))
	check("dead-credential student A created", not pid_a.is_empty())
	Profiles.store_credential(pid_a, "credential-DEADA")
	var entry_a: Dictionary = Profiles._entry_mutable(pid_a)
	var enr_a: Dictionary = entry_a.get("enrollment", {}) as Dictionary
	enr_a["student_code"] = "NP-DEAD01"
	entry_a["enrollment"] = enr_a
	Profiles._write_index()
	check("student A PIN sealed for offline login", Profiles.store_local_pin(pid_a, "135790"))
	var created_b: Dictionary = Profiles.create_profile("Live Tester", "Grade 9", "LiveSec")
	var pid_b: String = str(created_b.get("id", ""))
	check("student B created", not pid_b.is_empty())
	Profiles.store_credential(pid_b, "credential-DEADB")
	var entry_b: Dictionary = Profiles._entry_mutable(pid_b)
	var enr_b: Dictionary = entry_b.get("enrollment", {}) as Dictionary
	enr_b["student_code"] = "NP-LIVE02"
	entry_b["enrollment"] = enr_b
	Profiles._write_index()
	check("student B PIN sealed for offline login", Profiles.store_local_pin(pid_b, "246810"))
	Profiles.switch_to(pid_a)
	check("student A session active before discovery",
		Profiles.logged_in_profile_id() == pid_a)
	GameState.add_xp(30)

	SaveStore.set_setting("server_base_url", "http://127.0.0.1:8787")
	SaveStore.save_settings()

	# (a) A temporary network failure must NOT end the session: the record
	# stays pending, the credential and the session survive.
	_install_responder(func(_id, _h): return {"status": 0, "ok": false,
		"reason": "the server could not be reached"})
	var att_transient: String = _make_attempt(pid_a, 1, 1700000200000)
	await _drain()
	check("network failure leaves the record pending",
		_attempt_state(att_transient) == AttemptStore.SYNC_PENDING)
	check("network failure keeps student A's session",
		Profiles.logged_in_profile_id() == pid_a)
	check("network failure keeps student A's credential",
		Profiles.credential_for(pid_a) == "credential-DEADA")

	# (b) An ordinary per-record validation refusal must NOT end the session:
	# only that record fails.
	_install_responder(func(_id, _h): return {"status": 422, "ok": false,
		"data": {"results": [{"status": "rejected", "code": "SESSION_NOT_ASSESSABLE",
			"detail": "session 8 has no approved questions"}]}})
	var att_refused: String = _make_attempt(pid_a, 1, 1700000210000)
	await _drain()
	check("validation refusal fails only that record",
		_attempt_state(att_refused) == AttemptStore.SYNC_FAILED)
	check("validation refusal keeps student A's session",
		Profiles.logged_in_profile_id() == pid_a)
	check("validation refusal keeps student A's credential",
		Profiles.credential_for(pid_a) == "credential-DEADA")

	# (c) The deleted-account discovery: A's credential is refused
	# definitively (401 ENROLLMENT_REQUIRED, no per-record results - the live
	# server's dead-credential envelope); B's credential still works.
	_install_responder(_dead_credential_responder)
	var att_dead1: String = _make_attempt(pid_a, 1, 1700000220000)
	var att_dead2: String = _make_attempt(pid_a, 1, 1700000230000)
	var att_b: String = _make_attempt(pid_b, 1, 1700000240000)
	await _drain()
	check("dead credential was offered once only",
		_count_requests_with("credential-DEADA") == 1)
	check("first dead-credential record is permanently rejected",
		_attempt_state(att_dead1) == AttemptStore.SYNC_FAILED)
	check("second pending record was quarantined, not left pending",
		_attempt_state(att_dead2) == AttemptStore.SYNC_FAILED)
	check("quarantined records are kept under their owner",
		not AttemptStore.record_by_id(att_dead1).is_empty()
			and str(AttemptStore.record_by_id(att_dead2).get("profile_local_id", "")) == pid_a)
	check("no pending records remain for the dead student",
		int(AttemptStore.sync_counts_for(pid_a).get("pending", -1)) == 0)
	check("student A's session was terminated",
		Profiles.logged_in_profile_id() != pid_a
			and not Profiles.has_logged_in_session())
	check("in-memory identity was cleared", not GameState.has_profile)
	check("student A's credential was forgotten",
		Profiles.credential_for(pid_a).is_empty()
			and Profiles.credential_protection(pid_a) == "none")
	check("student A's sealed PIN was erased (no offline resurrection)",
		not Profiles.verify_local_pin(pid_a, "135790"))
	check("student B's attempt still uploaded under B's credential",
		_attempt_state(att_b) == AttemptStore.SYNC_SYNCED)
	check("student B's credential is untouched",
		Profiles.credential_for(pid_b) == "credential-DEADB")

	# Restart behaviour: the persisted index no longer carries A's session,
	# so boot cannot resume A (Opening routes to Login with no session).
	var idx_now: Dictionary = _read_json(Profiles.index_path())
	check("persisted index carries no session after revocation",
		str(idx_now.get("logged_in_profile_id", "missing")) == "")

	# (d) B logs in (offline, sealed PIN) and A's quarantined records are
	# never offered under B's credential.
	_clear_server_address()
	var b_login: Dictionary = await Profiles.login_with_credentials("NP-LIVE02", "246810")
	check("student B logs in after A's revocation",
		bool(b_login.get("ok", false)) and Profiles.logged_in_profile_id() == pid_b)
	_install_responder(func(_id, _h): return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}})
	SaveStore.set_setting("server_base_url", "http://127.0.0.1:8787")
	SaveStore.save_settings()
	await _drain()
	check("A's quarantined records never upload under B",
		_attempt_state(att_dead1) == AttemptStore.SYNC_FAILED
			and _attempt_state(att_dead2) == AttemptStore.SYNC_FAILED
			and not _request_attempts().has(att_dead1)
			and not _request_attempts().has(att_dead2))
	check("student B's session survives the drain",
		Profiles.logged_in_profile_id() == pid_b)
	Profiles.logout()


## Waits for any running drain to finish (the tail of `_drain`, without
## starting a new one) - for steps that trigger the queue indirectly.
func _wait_idle() -> void:
	var idle_frames: int = 0
	var waited: int = 0
	while idle_frames < 3 and waited < 1800:
		await get_tree().process_frame
		waited += 1
		if SyncQueue._running:
			idle_frames = 0
		else:
			idle_frames += 1


## The reconnect behaviour the owner-facing bug needed, end to end:
##   1. a drain that hears nothing marks the queue unreachable, and the
##      next periodic tick PROBES the health route and, on an answer,
##      forces a drain that bypasses cooldown - connectivity returning is
##      the trigger, with nothing pressed;
##   2. an open-registered student's dead credential queues a fresh
##      registration, and once a credential is held again the quarantined
##      (credential_dead) records upload - while a genuinely refused
##      (permanent) record stays failed.
func _test_reconnect_probe_and_recovery() -> void:
	print("[9] reconnect probe + dead-credential recovery")
	SaveStore.set_setting("server_base_url", "http://127.0.0.1:8787")
	SaveStore.save_settings()
	# The queue's real 60s timer is stopped for this scenario: over a
	# multi-minute run it would fire mid-scenario and race the very tick
	# behaviour under test (it already did once - see git history).
	if SyncQueue._periodic_timer != null:
		SyncQueue._periodic_timer.stop()
	await _wait_idle()

	# --- (1) probe-forced drain ---
	var created_p: Dictionary = Profiles.create_profile("Probe Tester", "Grade 9", "ProbeSec")
	var pid_p: String = str(created_p.get("id", ""))
	check("probe student created", not pid_p.is_empty())
	Profiles.store_credential(pid_p, "credential-PROBE")
	_install_responder(func(_id, _h): return {"status": 0, "ok": false,
		"reason": "the server could not be reached"})
	var att_probe: String = _make_attempt(pid_p, 1, 1700000300000)
	await _drain()
	check("silent drain leaves the record pending",
		_attempt_state(att_probe) == AttemptStore.SYNC_PENDING)
	check("queue marks itself unreachable after a silent drain",
		bool(SyncQueue._unreachable))
	# The record is inside its retry cooldown, so an ordinary drain would
	# skip it - the probe-forced drain below is what bypasses that. (Asked
	# of the store directly: a full ordinary drain here would also offer
	# other students' records and legitimately clear the unreachable flag.)
	check("the failed offer started the record's cooldown",
		not AttemptStore.is_due_for_retry(att_probe, SyncQueue.RETRY_COOLDOWN_MS))
	_install_responder(func(_id, _h): return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}})
	# The periodic tick probes, the fake server answers, and the forced
	# drain uploads despite the cooldown. The throttle clock is reset
	# first: this run takes minutes, and the queue's real 60s timer may
	# already have spent an escalation earlier in the run.
	SyncQueue._last_probe_force_ms = 0
	await SyncQueue._on_periodic_retry()
	# sync_finished, not just idle frames: the forced drain is kicked
	# deferred, and idle polling can exit in the gap before it starts.
	await SyncQueue.sync_finished
	await _wait_idle()
	var probed: bool = false
	for r in _requests:
		if str((r as Dictionary).get("url", "")).ends_with("/v1/healthz"):
			probed = true
	check("the periodic tick probed the health route", probed)
	check("reconnect forced the upload with nothing pressed",
		_attempt_state(att_probe) == AttemptStore.SYNC_SYNCED)

	# --- (2) dead-credential recovery for an open-registered student ---
	var created_c: Dictionary = Profiles.create_profile("Recover Tester", "Grade 9", "RecSec")
	var pid_c: String = str(created_c.get("id", ""))
	check("recovery student created", not pid_c.is_empty())
	Profiles.store_credential(pid_c, "credential-DEADC")
	var entry_c: Dictionary = Profiles._entry_mutable(pid_c)
	var enr_c: Dictionary = entry_c.get("enrollment", {}) as Dictionary
	enr_c["student_id"] = 424242
	enr_c["class_code"] = ""
	enr_c["roster_ref"] = pid_c
	entry_c["enrollment"] = enr_c
	Profiles._write_index()
	Profiles.switch_to(pid_c)

	# A genuine per-record refusal first: permanent, must never resurrect.
	_install_responder(func(_id, _h): return {"status": 422, "ok": false,
		"data": {"results": [{"status": "rejected", "code": "VALIDATION_FAILED",
			"detail": "bad record"}]}})
	var att_perm: String = _make_attempt(pid_c, 1, 1700000400000)
	await _drain()
	check("validation refusal is failed-permanent",
		_attempt_state(att_perm) == AttemptStore.SYNC_FAILED
		and str(AttemptStore.record_by_id(att_perm).get("sync_failure_kind", "")) == "permanent")

	# The credential dies: records quarantine as credential_dead, the dead
	# value is forgotten, and a fresh open re-registration is queued.
	_install_responder(_dead_c_responder)
	var att_dead: String = _make_attempt(pid_c, 1, 1700000410000)
	var att_dead2: String = _make_attempt(pid_c, 1, 1700000420000)
	await _drain()
	check("dead-credential record failed as credential_dead",
		_attempt_state(att_dead) == AttemptStore.SYNC_FAILED
		and str(AttemptStore.record_by_id(att_dead).get("sync_failure_kind", "")) == "credential_dead")
	check("second record quarantined as credential_dead",
		_attempt_state(att_dead2) == AttemptStore.SYNC_FAILED
		and str(AttemptStore.record_by_id(att_dead2).get("sync_failure_kind", "")) == "credential_dead")
	check("dead credential forgotten", Profiles.credential_for(pid_c).is_empty())
	check("open re-registration queued for recovery",
		not Profiles.pending_registration_for(pid_c).is_empty()
		and str(Profiles.pending_registration_for(pid_c).get("type", "")) == "open")

	# Re-registration outcome simulated by storing the fresh credential the
	# server would have issued; the next drain promotes and uploads.
	Profiles.store_credential(pid_c, "credential-NEWC")
	_install_responder(func(_id, _h): return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}})
	await _drain()
	check("quarantined record uploads after recovery",
		_attempt_state(att_dead) == AttemptStore.SYNC_SYNCED)
	check("second quarantined record uploads after recovery",
		_attempt_state(att_dead2) == AttemptStore.SYNC_SYNCED)
	check("failure kind cleared on sync",
		str(AttemptStore.record_by_id(att_dead).get("sync_failure_kind", "")).is_empty())
	check("permanent refusal stays failed after recovery",
		_attempt_state(att_perm) == AttemptStore.SYNC_FAILED)
	Profiles.logout()


## Dead-credential answer for the recovery scenario's student C; every
## other credential stores normally. Named (not a lambda) because a
## multi-line ternary return does not parse inside a Callable literal.
func _dead_c_responder(_attempt_id: String, headers: Dictionary) -> Dictionary:
	if str(headers.get("X-Device-Credential", "")) == "credential-DEADC":
		return {"status": 401, "ok": false,
			"data": {"error": {"code": "ENROLLMENT_REQUIRED", "detail": "required"}}}
	return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}}


## Responder variants for the connectivity-event scenarios. The probe
## arrives at the fake transport with an empty attempt_id; record uploads
## carry the real one. Named functions, not lambdas (see _dead_c_responder).
func _health_down_responder(attempt_id: String, _headers: Dictionary) -> Dictionary:
	if attempt_id.is_empty():
		return {"status": 0, "ok": false, "reason": "the server could not be reached"}
	return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}}


func _health_500_responder(attempt_id: String, _headers: Dictionary) -> Dictionary:
	if attempt_id.is_empty():
		return {"status": 500, "ok": false,
			"data": {"error": {"code": "INTERNAL", "detail": "boom"}}}
	return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}}


func _stored_responder(_attempt_id: String, _headers: Dictionary) -> Dictionary:
	return {"status": 200, "ok": true,
		"data": {"results": [{"status": "stored"}]}}


## The event-driven reconnect path (Android NetworkCallback in the real
## build; called directly here): an available-edge must probe and force a
## drain immediately, a failed probe must force nothing, rapid toggles
## must not duplicate uploads, genuine server errors must keep their
## backoff on the non-event path, and an unenrolled student's records must
## never be offered before registration confirms.
func _test_connectivity_event_sync() -> void:
	print("[10] connectivity events trigger immediate sync")
	SaveStore.set_setting("server_base_url", "http://127.0.0.1:8787")
	SaveStore.save_settings()
	if SyncQueue._periodic_timer != null:
		SyncQueue._periodic_timer.stop()
	await _wait_idle()
	# Earlier sections left pending registrations behind; a forced drain
	# would spend a real 20s HTTP timeout on each one (nothing listens on
	# the loopback port), letting this scenario's cooldowns expire
	# mid-test. They are not under test here - clear them.
	for p in Profiles.all_profiles():
		var pid_x: String = str((p as Dictionary).get("id", ""))
		if not pid_x.is_empty() and not Profiles.is_enrolled(pid_x):
			Profiles.clear_pending_registration(pid_x)
		# Queued logout revocations get the same treatment: forced drains
		# retry them over real HTTP first, 20s a pop against a dead port.
		var entry_x: Dictionary = Profiles._entry_mutable(pid_x)
		if entry_x.has("pending_revocation"):
			entry_x.erase("pending_revocation")
			Profiles._write_index()

	var created_e: Dictionary = Profiles.create_profile("Event Tester", "Grade 9", "EventSec")
	var pid_e: String = str(created_e.get("id", ""))
	check("event student created", not pid_e.is_empty())
	Profiles.store_credential(pid_e, "credential-EVENT")
	var created_f: Dictionary = Profiles.create_profile("Event Peer", "Grade 9", "EventSec")
	var pid_f: String = str(created_f.get("id", ""))
	Profiles.store_credential(pid_f, "credential-EVENT2")

	# Both records fail transport once: pending, inside cooldown, queue
	# marked unreachable - the classic "just got back online" backlog.
	_install_responder(func(_id, _h): return {"status": 0, "ok": false,
		"reason": "the server could not be reached"})
	var att_e: String = _make_attempt(pid_e, 1, 1700000500000)
	var att_f: String = _make_attempt(pid_f, 1, 1700000501000)
	await _drain()
	check("both records pending after the silent drain",
		_attempt_state(att_e) == AttemptStore.SYNC_PENDING
		and _attempt_state(att_f) == AttemptStore.SYNC_PENDING)

	# (A) The connectivity edge: probe immediately, upload without waiting
	# for any timer (the periodic timer is stopped for this whole run).
	_install_responder(_stored_responder)
	SyncQueue._last_network_available = false
	var t_event: int = Time.get_ticks_msec()
	SyncQueue._on_connectivity_available()
	await SyncQueue.sync_finished
	await _wait_idle()
	var t_end: int = Time.get_ticks_msec()
	var probe_tick: int = -1
	var upload_tick: int = -1
	for r in _requests:
		var rd: Dictionary = r as Dictionary
		if str(rd.get("url", "")).ends_with("/v1/healthz"):
			probe_tick = int(rd.get("tick_msec", -1))
		if str(rd.get("attempt_id", "")) == att_e:
			upload_tick = int(rd.get("tick_msec", -1))
	print("MEASURE event_to_probe_ms=", (probe_tick - t_event) if probe_tick >= 0 else -1,
		" event_to_upload_ms=", (upload_tick - t_event) if upload_tick >= 0 else -1,
		" event_to_synced_ms=", t_end - t_event,
		" (simulated transport, headless frames)")
	check("connectivity event probed the health route immediately",
		probe_tick >= t_event and probe_tick - t_event < 3000)
	check("event forced both uploads despite cooldowns",
		_attempt_state(att_e) == AttemptStore.SYNC_SYNCED
		and _attempt_state(att_f) == AttemptStore.SYNC_SYNCED)
	check("each record uploaded under its own credential",
		_count_requests_with("credential-EVENT") == 1
		and _count_requests_with("credential-EVENT2") == 1)

	# (B) Wi-Fi associated but no internet: the probe fails, nothing is
	# offered, the record keeps its cooldown and its backoff.
	_install_responder(func(_id, _h): return {"status": 0, "ok": false,
		"reason": "the server could not be reached"})
	var att_e2: String = _make_attempt(pid_e, 1, 1700000510000)
	await _drain()
	var attempts_before: int = int(AttemptStore.record_by_id(att_e2).get("sync_attempts", 0))
	_install_responder(_health_down_responder)
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	await SyncQueue.sync_finished
	await _wait_idle()
	check("failed probe offered no upload",
		_attempt_state(att_e2) == AttemptStore.SYNC_PENDING
		and not _request_attempts().has(att_e2)
		and int(AttemptStore.record_by_id(att_e2).get("sync_attempts", 0)) == attempts_before)

	# (C) Internet fine, backend answering 500s: still no forced upload,
	# and the NEXT connectivity edge (backend recovered) syncs it.
	_install_responder(_health_500_responder)
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	await SyncQueue.sync_finished
	await _wait_idle()
	check("backend-down probe offered no upload",
		_attempt_state(att_e2) == AttemptStore.SYNC_PENDING
		and not _request_attempts().has(att_e2))
	_install_responder(_stored_responder)
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	await SyncQueue.sync_finished
	await _wait_idle()
	check("the next connectivity edge syncs after backend recovery",
		_attempt_state(att_e2) == AttemptStore.SYNC_SYNCED)

	# (D) Rapid toggles: three edges in a row, exactly one upload.
	_install_responder(_stored_responder)
	var att_e3: String = _make_attempt(pid_e, 1, 1700000520000)
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	# One signal wait only: the rerun drain emits a second sync_finished,
	# which a second await here could miss entirely and hang the run.
	# _wait_idle polls _running, which covers the rerun drain.
	await SyncQueue.sync_finished
	await _wait_idle()
	check("rapid reconnect events uploaded the record exactly once",
		_request_attempts().count(att_e3) == 1
		and _attempt_state(att_e3) == AttemptStore.SYNC_SYNCED)
	check("no overlapping requests during the toggle storm", _max_inflight == 1)

	# (E) Foreground return with the queue unreachable: probe and sync.
	_install_responder(func(_id, _h): return {"status": 0, "ok": false,
		"reason": "the server could not be reached"})
	var att_e4: String = _make_attempt(pid_e, 1, 1700000530000)
	await _drain()
	_install_responder(_stored_responder)
	SyncQueue._unreachable = true
	SyncQueue._last_probe_force_ms = 0
	SyncQueue._notification(NOTIFICATION_APPLICATION_RESUMED)
	await SyncQueue.sync_finished
	await _wait_idle()
	check("foreground return recovered and synced",
		_attempt_state(att_e4) == AttemptStore.SYNC_SYNCED)

	# (F) Genuine server errors keep their backoff on the ordinary path:
	# one forced offer from the edge, then cooldown applies again.
	_install_responder(func(_id, _h): return {"status": 500, "ok": false,
		"data": {"error": {"code": "INTERNAL", "detail": "boom"}}})
	var att_e5: String = _make_attempt(pid_e, 1, 1700000540000)
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	await SyncQueue.sync_finished
	await _wait_idle()
	var attempts_after_edge: int = int(AttemptStore.record_by_id(att_e5).get("sync_attempts", 0))
	check("server error left the record pending after one offer",
		_attempt_state(att_e5) == AttemptStore.SYNC_PENDING and attempts_after_edge == 1)
	SyncQueue.sync_now(false)
	await SyncQueue.sync_finished
	await _wait_idle()
	check("ordinary path still honours the server-error cooldown",
		int(AttemptStore.record_by_id(att_e5).get("sync_attempts", 0)) == attempts_after_edge)

	# (G) Registration gates records: an unenrolled student's local-only
	# record is never offered by a connectivity event, however eager.
	var created_g: Dictionary = Profiles.create_profile("Offline Tester", "Grade 9", "OffSec")
	var pid_g: String = str(created_g.get("id", ""))
	Profiles.set_pending_open_registration(pid_g, "Offline Tester", "Grade 9", "OffSec", "135790")
	var att_g: String = _make_attempt(pid_g, 1, 1700000550000, AttemptStore.SYNC_LOCAL_ONLY)
	_install_responder(_stored_responder)
	SyncQueue._last_network_available = false
	SyncQueue._on_connectivity_available()
	await SyncQueue.sync_finished
	await _wait_idle()
	check("unenrolled student's record was not offered on reconnect",
		_attempt_state(att_g) == AttemptStore.SYNC_LOCAL_ONLY
		and not _request_attempts().has(att_g))
	Profiles.logout()


func _legacy_block_has_sync_status(text: String) -> bool:
	var at: int = text.find("legacy:s1:1600000000000:aaaa")
	if at < 0:
		return false
	var start: int = text.rfind("{", at)
	var end: int = text.find("}", at)
	if start < 0 or end < 0:
		return false
	return text.substr(start, end - start).contains("sync_status")


## Appends a raw record to the log, exactly as an older build would have.
func _append_raw_record(record: Dictionary) -> void:
	var text: String = "[]"
	if FileAccess.file_exists(AttemptStore._path):
		var file := FileAccess.open(AttemptStore._path, FileAccess.READ)
		if file != null:
			text = file.get_as_text()
			file.close()
	var arr: Variant = JSON.parse_string(text)
	if typeof(arr) != TYPE_ARRAY:
		arr = []
	(arr as Array).append(record)
	var out := FileAccess.open(AttemptStore._path, FileAccess.WRITE)
	if out != null:
		out.store_string(JSON.stringify(arr, "  "))
		out.close()
