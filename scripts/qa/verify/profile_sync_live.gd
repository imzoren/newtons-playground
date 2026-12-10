extends Node

## A REAL ROUND TRIP TO THE STAGING BACKEND.
##
## Run:  godot --path <project> --headless --profile-sync-live
##
## ## WHAT THIS IS FOR
##
## The rest of the verification suite proves the queue's DECISIONS with a fake
## transport. A fake cannot prove that the request the app actually builds is
## one the server accepts. This harness sends the app's OWN request - the same
## body `ApiClient.attempt_body()` builds, over the same HTTP path - to the
## real staging Worker, and checks what the server says.
##
## It is deliberately OPT-IN and it refuses to run without an explicit address
## and explicit credentials, so a normal run of the app can never reach a
## server by accident.
##
## ## WHAT IT TOUCHES
##
## Staging only, and only synthetic records it creates itself: one throwaway
## class, one roster entry with a PIN, one enrolment, and two official
## attempts. It never touches production, and it never touches Attendance Sync.
##
## The credentials come from the ENVIRONMENT, never from a file in the
## repository and never from a command line.

const ApiClient := preload("res://scripts/core/api_client.gd")

const ENV_URL := "NP_LIVE_BASE_URL"
const ENV_EMAIL := "NP_LIVE_TEACHER_EMAIL"
const ENV_PASSWORD := "NP_LIVE_TEACHER_PASSWORD"

var _pass := 0
var _fail := 0
var _errors: Array[String] = []
var _http: HTTPRequest
var _base: String = ""


func _ready() -> void:
	if "--profile-sync-live" not in OS.get_cmdline_args():
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== LIVE STAGING ROUND TRIP ===\n")
	await get_tree().process_frame

	_base = str(OS.get_environment(ENV_URL)).strip_edges()
	var email: String = str(OS.get_environment(ENV_EMAIL)).strip_edges()
	var password: String = str(OS.get_environment(ENV_PASSWORD))
	if _base.is_empty() or email.is_empty() or password.is_empty():
		_fail += 1
		_errors.append("no address or credentials: set %s, %s and %s"
			% [ENV_URL, ENV_EMAIL, ENV_PASSWORD])
		_report()
		get_tree().quit(1)
		return
	var check: Dictionary = ApiClient.validate_base_url(_base)
	if not bool(check.get("ok", false)):
		_fail += 1
		_errors.append("the address was refused: %s" % str(check.get("reason", "")))
		_report()
		get_tree().quit(1)
		return

	# A scratch area of this run's own: the developer's real files are not
	# touched, and the run leaves nothing behind. It is CLEARED first, so
	# every run starts from nothing - a device that was enrolled by an earlier
	# run must not be enrolled again, and the server is right to refuse that.
	_clear_scratch("user://__live_scratch")
	SaveStore.set_progress_path("user://__live_scratch/active.savegame.json")
	SaveStore.set_settings_path_override("user://__live_scratch/settings.json")
	Profiles.set_index_path_override("user://__live_scratch/index.json")
	# The protected credential store has its own path, so it is pointed at the
	# scratch too: a live run must not put its credentials into the
	# developer's real store.
	Profiles.set_credentials_path_override("user://__live_scratch/credentials.json")
	AttemptStore.set_storage_path_override("user://__live_scratch/attempts.json")

	# The server address for this run, taken from the environment so no address
	# is baked into the app.
	SaveStore.set_setting(ApiClient.SETTING_KEY, _base)
	SaveStore.save_settings()
	check("The staging address is configured", SyncQueue.is_configured())

	# 1. A teacher session, over the same HTTP path the app uses.
	var login: Dictionary = await _post("/v1/teacher/login",
		{"email": email, "password": password}, "")
	print("      [live] login keys: %s" % str(login.keys()))
	check("A teacher can sign in to the staging server", not login.is_empty()
		and str(login.get("access_token", "")) != "")
	var token: String = str(login.get("access_token", ""))
	if token.is_empty():
		_report()
		get_tree().quit(1)
		return

	# 2. A throwaway class and roster entry, so there is somebody to teach.
	var created: Dictionary = await _post("/v1/classes",
		{"display_name": "Phase 2/3 live check"}, token)
	var class_body: Dictionary = created.get("class", {}) as Dictionary
	var class_id: int = int(class_body.get("id", 0))
	var class_code: String = str(class_body.get("class_code", ""))
	check("A synthetic class was created", class_id > 0 and not class_code.is_empty())

	var roster: Dictionary = await _post("/v1/classes/%d/roster" % class_id,
		{"display_name": "Live Check Learner", "grade": "9",
			"section": "St. Lucia"}, token)
	var entry: Dictionary = roster.get("roster_entry", {}) as Dictionary
	var roster_ref: String = str(entry.get("roster_ref", ""))
	var pin: String = str(entry.get("pin", ""))
	check("A synthetic roster entry was created", not roster_ref.is_empty()
		and not pin.is_empty())

	# 3. A local student, linked to that class. The credential the server
	#    issued is the student's identity from here on.
	var profile_id: String = Profiles.active_profile_id()
	if profile_id.is_empty():
		var made: Dictionary = Profiles.create_profile("Live Check Learner",
			"Grade 9", "St. Lucia")
		profile_id = str(made.get("id", ""))
		Profiles.switch_to(profile_id)
	var enrollment: Dictionary = await _post("/v1/enroll/link", {
		"class_code": class_code,
		"roster_ref": roster_ref,
		"pin": pin,
		# A fresh device id for every run: the server binds one device to one
		# student, and it is RIGHT to refuse a second enrollment for a device it
		# has already bound.
		"device_uid": "livecheck%s%d" % [profile_id.substr(0, 6),
			Time.get_ticks_msec()],
		"app_version": "phase2-live",
	}, "")
	var credential: String = str(enrollment.get("credential", ""))
	check("The student is enrolled and holds a credential", not credential.is_empty())
	if credential.is_empty():
		_report()
		get_tree().quit(1)
		return
	Profiles.set_credential_for_testing(profile_id, credential)

	# 4. Two REAL attempts through the app's own recording path: one ordinary
	#    session, and one with the withheld Session 8 item answered by its
	#    official key - the case where the device and the server must agree on
	#    19/20.
	var one: String = _record_attempt(1)
	var eight: String = _record_attempt(8)
	check("Two attempts were recorded on the device", not one.is_empty()
		and not eight.is_empty())

	# 5. The queue sends them, for real.
	SyncQueue.sync_now(true)
	await SyncQueue.sync_finished

	var record_one: Dictionary = AttemptStore.record_by_id(one)
	var record_eight: Dictionary = AttemptStore.record_by_id(eight)
	check("The first attempt was acknowledged by the server",
		AttemptStore.sync_state_of(record_one) == AttemptStore.SYNC_SYNCED)
	check("The Session 8 attempt was acknowledged by the server",
		AttemptStore.sync_state_of(record_eight) == AttemptStore.SYNC_SYNCED)
	check("The first attempt is 20/20", int(record_one.get("correct", 0)) == 20)
	check("The Session 8 attempt is 19/20, as the withheld policy requires",
		int(record_eight.get("correct", 0)) == 19)
	check("The Session 8 attempt is not perfect",
		int(record_eight.get("perfect", 0)) == 0)
	check("The first attempt carries its XP award",
		int(record_one.get("xp_earned", 0)) == 20)
	print("      attempt ids: %s  %s" % [one, eight])

	_report()
	# This run's scratch area goes with it: nothing it wrote may be mistaken
	# for a learner's data later.
	_clear_scratch("user://__live_scratch")
	get_tree().quit(0 if _fail == 0 else 1)


## Records one attempt exactly as the quiz does: every answer is the bank's
## own key, and a WITHHELD item (`under_review`) is answered but NOT credited -
## which is what the device does, and what the server must agree with.
func _record_attempt(session_no: int) -> String:
	var ids: Array = ContentDB.question_ids_for_session(session_no)
	var answers: Array = []
	var correct: int = 0
	for i in range(ids.size()):
		var q: Dictionary = ContentDB.question(session_no, i)
		if q.is_empty():
			continue
		var choice: int = int(q.get("correct", 0))
		answers.append({"qid": str(q.get("id", "")), "choice": choice})
		if bool(q.get("under_review", false)):
			# The withheld item: the answer is recorded, and no point is
			# awarded for it - on the device or on the server.
			continue
		correct += 1
	var total: int = ids.size()
	var attempt_id: String = AttemptStore.make_attempt_id(
		str(GameState.get_identity("student_uid", "live")), session_no,
		int(Time.get_unix_time_from_system() * 1000.0))
	AttemptStore.record(attempt_id, str(ContentDB.law_for_session(session_no)),
		session_no, correct, total, correct == total,
		int(Time.get_unix_time_from_system() * 1000.0), answers,
		Profiles.active_profile_id(),
		AttemptStore.SYNC_PENDING)
	# The quiz attaches the run's award to the record AFTER it is written, and
	# does so BEFORE it offers the record for upload. This does the same, so
	# the round trip proves the XP field travels too.
	AttemptStore.set_xp_earned(attempt_id, maxi(1, correct))
	return attempt_id


## One POST to the staging server, over the app's own address rules.
func _post(path: String, body: Dictionary, token: String) -> Dictionary:
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = ApiClient.REQUEST_TIMEOUT_SECONDS
		add_child(_http)
	var headers := {"Content-Type": "application/json", "Accept": "application/json"}
	if not token.is_empty():
		headers["Authorization"] = "Bearer " + token
	var lines := PackedStringArray()
	for key: String in headers.keys():
		lines.append("%s: %s" % [key, str(headers[key])])
	var err: int = _http.request(ApiClient.build_url(_base, path), lines,
		HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		print("      [live] request error %d for %s" % [err, path])
		return {}
	var response: Array = await _http.request_completed
	var result: int = int(response[0])
	var code: int = int(response[1])
	# The body is a BYTE ARRAY, not a string.
	var raw: String = ""
	var payload_bytes: Variant = response[3]
	if payload_bytes is PackedByteArray:
		raw = (payload_bytes as PackedByteArray).get_string_from_utf8()
	else:
		raw = str(payload_bytes)
	print("      [live] %s -> result=%d code=%d bytes=%d" % [path, result, code,
		raw.length()])
	if result != HTTPRequest.RESULT_SUCCESS:
		return {}
	if code >= 400:
		print("      [live] %s -> %d %s" % [path, code, raw.substr(0, 160)])
	var data: Variant = JSON.parse_string(raw)
	if typeof(data) != TYPE_DICTIONARY:
		return {}
	var payload: Dictionary = data as Dictionary
	if code >= 200 and code < 300:
		return payload
	# The server's own words, with anything secret removed.
	var error: Dictionary = payload.get("error", {}) as Dictionary
	return {"error": str(error.get("detail", "refused")),
		"code": str(error.get("code", ""))}


func check(label: String, condition: bool) -> void:
	if condition:
		_pass += 1
		print("  PASS  " + label)
	else:
		_fail += 1
		_errors.append(label)
		print("  FAIL  " + label)


func _report() -> void:
	print("")
	print("passed: %d   failed: %d" % [_pass, _fail])
	for e in _errors:
		print("  FAIL  " + e)
	print("=== LIVE DONE ===")


## Removes a directory tree, so a run starts from nothing.
func _clear_scratch(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var full: String = path + "/" + name
			if dir.dir_exists(name):
				_clear_scratch(full)
			else:
				DirAccess.remove_absolute(full)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
