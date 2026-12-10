extends Node

## THE OFFLINE-FIRST UPLOAD QUEUE.
##
## ## WHAT IT IS FOR
##
## A learner finishes a Progress Check with no internet. The attempt is saved
## on the device FIRST, and this queue uploads it later, when a network
## exists. Nothing in the learning path ever waits for the network.
##
## ## THE STATES, AND WHY EACH EXISTS
##
##   pending    recorded on the device, waiting to be offered
##   syncing    a request is in flight RIGHT NOW
##   synced     the server said `stored` or `duplicate` - it has the record
##   failed     the server refused it in a way that retrying cannot fix
##   local_only the attempt is deliberately not for the server
##
## `syncing` is written to disk BEFORE the request leaves. That is the whole
## interrupted-upload story: if the process dies mid-request, the next launch
## finds `syncing` and returns it to `pending`, because the honest state of
## an unknown outcome is "not known to be uploaded".
##
## ## NOTHING IS MARKED SYNCED ON A GUESS
##
## Only an explicit per-record `stored` or `duplicate` from the server marks a
## record synced. A status code, a silent response, or a request that was
## merely SENT are not acknowledgements. A learner is never told their score
## reached the teacher when it did not.
##
## ## ONE AT A TIME, OLDEST FIRST
##
## One request in flight, oldest record first. A queue that fires twenty
## requests at once on a classroom connection does not get twenty uploads; it
## gets timeouts, and a retry storm on top.
##
## ## THE CREDENTIAL BELONGS TO THE RECORD
##
## Every attempt carries the profile that produced it, and every request uses
## THAT profile's credential. Switching students mid-upload cannot change the
## identity of the request in flight, and a student who is not linked cannot
## borrow another student's credential - there is no "current credential" to
## borrow.

signal sync_state_changed(profile_id: String)
signal sync_finished(profile_id: String, uploaded: int)

## The transport rules, loaded rather than named globally - see the note in
## `profiles.gd`.
const ApiClient := preload("res://scripts/core/api_client.gd")

## A request may be replaced by a test double. The signature is
## `(url: String, headers: Dictionary, body: String) -> Dictionary`, and it is
## AWAITED, so a replacement must be a coroutine - it stands in for a request
## that takes time, and the queue's "one at a time" rule is only meaningful
## against something that can actually be in flight.
var _transport: Callable = Callable()

var _running: bool = false
var _rerun_deferred: bool = false
var _rerun_manual: bool = false
var _periodic_timer: Timer
var _http: HTTPRequest
## The profile whose record is in flight, and its attempt id.
var _in_flight_profile: String = ""
var _in_flight_attempt: String = ""
var _last_error: String = ""
var _last_sync_at_ms: int = 0
var _uploaded_this_run: int = 0

## How many times one record may be offered automatically. After this many
## attempts it stays `pending` - never lost, never uploaded in a loop - and
## waits for a manual retry. The counter lives with the record, in
## `AttemptStore`, so the rule cannot disagree with the data it applies to.
const RETRY_COOLDOWN_MS := 60_000


func _ready() -> void:
	# A record left `syncing` by a process that died is not known to be
	# uploaded, so it goes back to `pending` and is offered again. The server
	# makes that safe: the attempt id is its idempotency key.
	AttemptStore.recover_interrupted()
	LearningActivityStore.recover_interrupted()
	# Bounded periodic retry while the app is running: a foreground
	# offline->online transition has no OS callback we can rely on across
	# devices, so a 60s timer re-offers whatever is due. Each drain is cheap
	# when nothing is pending (registrations honour their persisted backoff,
	# attempts their cooldown), so this cannot become a retry storm.
	_periodic_timer = Timer.new()
	_periodic_timer.wait_time = 60.0
	_periodic_timer.one_shot = false
	add_child(_periodic_timer)
	_periodic_timer.timeout.connect(_on_periodic_retry)
	_periodic_timer.start()
	# Offer the backlog once, quietly. A learner with no network sees nothing
	# happen, which is the correct behaviour.
	call_deferred("sync_now")


func _on_periodic_retry() -> void:
	if is_configured():
		sync_now()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED \
			or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		# The app came back to the foreground: this is the moment a phone
		# usually has a network again.
		call_deferred("sync_now")


## Whether a server address is configured and usable at all.
func is_configured() -> bool:
	var check: Dictionary = ApiClient.validate_base_url(ApiClient.configured_base_url())
	return bool(check.get("ok", false))


## Why synchronization is unavailable, in words a learner can read.
func unavailable_reason() -> String:
	var check: Dictionary = ApiClient.validate_base_url(ApiClient.configured_base_url())
	if bool(check.get("ok", false)):
		return ""
	return str(check.get("reason", "no server address is configured"))


## Offers every eligible pending record, oldest first.
##
## `manual` is true when a learner asked for it: manual retries ignore the
## automatic cooldown, because a person pressed the button.
##
## This function does NOT wait for anything. It starts the drain and returns,
## so the learner is never held up by a network - and so a caller never has to
## `await` a coroutine it does not care about (which Godot reports as an
## error). The drain itself is where the waiting happens.
func sync_now(manual: bool = false) -> void:
	if _running:
		# A drain is already running: remember the trigger instead of dropping
		# it, so records created mid-drain are offered when it finishes.
		_rerun_deferred = true
		_rerun_manual = _rerun_manual or manual
		return
	if not is_configured():
		_last_error = unavailable_reason()
		return
	_running = true
	_uploaded_this_run = 0
	call_deferred("_drain", manual)


## The drain: one request at a time, oldest record first.
func _drain(manual: bool) -> void:
	# Retry pending registrations first - confirmed registrations unlock sync.
	if is_configured():
		# Queued logout revocations ride along at the head of the drain:
		# a credential is forgotten only after the server acknowledges it.
		await Profiles.retry_pending_revocation()
		var newly_confirmed: int = await Profiles.retry_pending_registrations(manual)
		if newly_confirmed > 0:
			sync_state_changed.emit(Profiles.active_profile_id())
	# Promotion sweep: a student who gained a credential since their records
	# were written (registration just confirmed above, or linked in an
	# earlier session) gets their device-only records offered again. Matching
	# is by the profile stamped on each record, never the active profile.
	for pid_value in Profiles.registered_profile_ids():
		var pid: String = str(pid_value)
		AttemptStore.promote_local_only_for_profile(pid)
		if LearningActivityStore.has_method("promote_local_only_for_profile"):
			LearningActivityStore.promote_local_only_for_profile(pid)
	var eligible: Array = AttemptStore.eligible_records()
	for record in eligible:
		var rec: Dictionary = record as Dictionary
		var profile_id: String = str(rec.get("profile_local_id", ""))
		var attempt_id: String = str(rec.get("attempt_id", ""))
		if profile_id.is_empty() or attempt_id.is_empty():
			continue
		if not manual and not AttemptStore.is_due_for_retry(attempt_id, RETRY_COOLDOWN_MS):
			continue
		var credential: String = Profiles.credential_for(profile_id)
		if credential.is_empty():
			# The student is not linked any more. The record stays pending and
			# is never uploaded under somebody else's credential.
			continue
		# `syncing` is durable BEFORE the request leaves: a process killed
		# mid-flight leaves a record this queue will find and recover.
		if not AttemptStore.mark_syncing(attempt_id):
			continue
		_in_flight_profile = profile_id
		_in_flight_attempt = attempt_id
		sync_state_changed.emit(profile_id)
		var outcome: Dictionary = await _upload(rec, credential)
		_finish_record(rec, outcome)
		_in_flight_profile = ""
		_in_flight_attempt = ""
	# Separate Learning Activity Performance queue; one request at a time.
	await _drain_learning(manual)
	_running = false
	sync_finished.emit("", _uploaded_this_run)
	for p in Profiles.all_profiles():
		sync_state_changed.emit(str(p.get("id", "")))
	if _rerun_deferred:
		_rerun_deferred = false
		var rerun_manual: bool = _rerun_manual
		_rerun_manual = false
		sync_now(rerun_manual)


## One request for one record.
func _upload(record: Dictionary, credential: String) -> Dictionary:
	var check: Dictionary = ApiClient.validate_base_url(ApiClient.configured_base_url())
	if not bool(check.get("ok", false)):
		return {"outcome": "retryable", "reason": str(check.get("reason", ""))}
	var url: String = ApiClient.build_url(str(check["base"]), "/v1/attempts:record")
	var body: Dictionary = ApiClient.attempt_body(record)
	var payload: String = JSON.stringify(body)
	var headers := {
		"Content-Type": "application/json",
		"Accept": "application/json",
		"X-Device-Credential": credential,
	}
	var response: Dictionary = {}
	if _transport.is_valid():
		# The transport is an ASYNC callable: it awaits the network, so the
		# queue awaits it too. A test double is a coroutine for the same reason
		# - it stands in for a request that takes time.
		response = await _transport.call(url, headers, payload)
	else:
		response = await _post(url, headers, payload)
	return _classify(response)

## The real transport: one HTTPRequest, a twenty-second timeout, and no
## retry of its own. Every policy decision about what a response MEANS is
## made by `_classify`, so a test double exercises the same decisions.
func _post(url: String, headers: Dictionary, payload: String) -> Dictionary:
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = ApiClient.REQUEST_TIMEOUT_SECONDS
		add_child(_http)
	# `HTTPRequest.request()` takes its headers as a `PackedStringArray` of
	# "Name: value" lines, not a dictionary.
	var header_lines := PackedStringArray()
	for key: String in headers.keys():
		header_lines.append("%s: %s" % [key, str(headers[key])])
	var err: int = _http.request(url, header_lines, HTTPClient.METHOD_POST, payload)
	if err != OK:
		return {"status": 0, "ok": false, "reason": "the request could not be sent",
			"data": null}
	var response: Array = await _http.request_completed
	var result: int = int(response[0])
	var code: int = int(response[1])
	# ## THE BODY IS A BYTE ARRAY
	#
	# `HTTPRequest.request_completed` delivers the body as a `PackedByteArray`.
	# Converting it with `str()` produces the text of the ARRAY - "[123, 34,
	# ...]" - which is not the response, and which no JSON parser can read.
	# Every real answer would come back empty, so the enrollment would always
	# look like a failure and every upload would look unanswered.
	var raw: String = ""
	var body: Variant = response[3]
	if body is PackedByteArray:
		raw = (body as PackedByteArray).get_string_from_utf8()
	else:
		raw = str(body)
	var data: Variant = null
	if not raw.strip_edges().is_empty():
		data = JSON.parse_string(raw)
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"status": 0, "ok": false,
			"reason": "the server could not be reached", "data": null}
	return {"status": code, "ok": code >= 200 and code < 300, "data": data,
		"reason": ""}


## Error codes that DEFINITIVELY refuse the device credential itself (on a
## credential-authenticated route the server resolves identity from the
## credential alone, so an unknown/dead credential - a deleted or released
## account - is answered with one of these before any record is examined).
## Only these terminate the owning student's session; a bare HTTP status,
## a transport failure, a 5xx or a per-record validation refusal never does.
const DEAD_CREDENTIAL_CODES := ["ENROLLMENT_REQUIRED", "BAD_CREDENTIALS"]

## The learning screens' pre-authentication destinations. A dead-credential
## discovery during a drain that runs on one of these (boot, the launch pad,
## login, first-run form - or a verification harness, which never routes
## through the Router) needs no navigation: session termination already
## leaves the normal routing to land on Login.
const PRE_LOGIN_DESTINATIONS := [
	"",
	"res://scenes/splash/splash.tscn",
	"res://scenes/opening/opening.tscn",
	"res://scenes/student_login/student_login.tscn",
	"res://scenes/student_info/student_info.tscn",
]


## Turns an HTTP answer into one of four outcomes.
##
##   accepted         the server has the record (`stored` or `duplicate`)
##   permanent        the server refused THIS record and retrying cannot help
##   credential_dead  the server refused the CREDENTIAL itself, definitively
##                    (deleted/released account): the owning student's session
##                    ends and their pending records are quarantined
##   retryable        the server did not answer, or the answer was not usable
##
## The distinction is the important part. A record that was refused because
## its session is not assessable must not be retried forever, and a record
## that failed because the phone was in a tunnel must be retried.
func _classify(response: Dictionary) -> Dictionary:
	var status: int = int(response.get("status", 0))
	if status == 0:
		return {"outcome": "retryable",
			"reason": str(response.get("reason", "the server could not be reached"))}
	var data: Variant = response.get("data", null)
	if typeof(data) != TYPE_DICTIONARY:
		# A 200 that is not the envelope we expect is not an
		# acknowledgement. Treat it as retryable and say so.
		return {"outcome": "retryable",
			"reason": "the server's answer could not be read"}
	var body: Dictionary = data as Dictionary
	# A definitive credential refusal arrives as a whole-request error with
	# NO per-record results. It must be recognised BEFORE the empty-results
	# check below, which would otherwise misread it as a retryable "no record
	# result" and loop the dead student's queue forever while their session
	# stayed locally valid. The code - not the bare 401 - is the signal:
	# ENROLLMENT_REQUIRED/BAD_CREDENTIALS on a credential route mean the
	# credential resolves to no live student any more.
	var error: Variant = body.get("error", null)
	if typeof(error) == TYPE_DICTIONARY and status == 401:
		if DEAD_CREDENTIAL_CODES.has(str((error as Dictionary).get("code", ""))):
			return {"outcome": "credential_dead",
				"reason": "this student is no longer linked to the class"}
	var results: Variant = body.get("results", [])
	if typeof(results) != TYPE_ARRAY or (results as Array).is_empty():
		# An envelope with no per-record outcome cannot be read as "stored".
		return {"outcome": "retryable", "reason": "the server sent no record result"}
	var first: Dictionary = (results as Array)[0] as Dictionary
	var state: String = str(first.get("status", ""))
	if state == "stored" or state == "duplicate":
		return {"outcome": "accepted", "reason": ""}
	if state == "rejected":
		# A per-record refusal carrying a definitive credential code is still
		# a dead credential, not a record problem.
		if DEAD_CREDENTIAL_CODES.has(str(first.get("code", ""))):
			return {"outcome": "credential_dead",
				"reason": "this student is no longer linked to the class"}
		# The server named a reason. It refused on purpose, so retrying the
		# same payload cannot help: this is permanent.
		var reason: String = str(first.get("detail", "the server refused this attempt"))
		return {"outcome": "permanent", "reason": ApiClient.redact(reason)}
	if status == 401 or status == 403:
		# The credential was refused. The student must be linked again; the
		# record itself may be fine.
		return {"outcome": "permanent",
			"reason": "this student is no longer linked to the class"}
	return {"outcome": "retryable", "reason": "the server did not accept the record"}


## Separate Learning Activity Performance queue. One request at a time.
func _drain_learning(manual: bool) -> void:
	var eligible: Array = LearningActivityStore.eligible_records()
	for record in eligible:
		var rec: Dictionary = record as Dictionary
		var profile_id: String = str(rec.get("profile_local_id", ""))
		var attempt_id: String = str(rec.get("attempt_id", ""))
		if profile_id.is_empty() or attempt_id.is_empty():
			continue
		if not manual and not LearningActivityStore.is_due_for_retry(attempt_id, RETRY_COOLDOWN_MS):
			continue
		var credential: String = Profiles.credential_for(profile_id)
		if credential.is_empty():
			continue
		if not LearningActivityStore.mark_syncing(attempt_id):
			continue
		_in_flight_profile = profile_id
		_in_flight_attempt = attempt_id
		sync_state_changed.emit(profile_id)
		var outcome: Dictionary = await _upload_learning(rec, credential)
		_finish_learning(rec, outcome)
		_in_flight_profile = ""
		_in_flight_attempt = ""

func _upload_learning(record: Dictionary, credential: String) -> Dictionary:
	var check: Dictionary = ApiClient.validate_base_url(ApiClient.configured_base_url())
	if not bool(check.get("ok", false)):
		return {"outcome": "retryable", "reason": str(check.get("reason", ""))}
	var url: String = ApiClient.build_url(str(check["base"]), "/v1/learning-activity-attempts:record")
	var payload: String = JSON.stringify(ApiClient.learning_activity_body(record))
	var headers := {"Content-Type": "application/json", "Accept": "application/json", "X-Device-Credential": credential}
	var response: Dictionary = {}
	if _transport.is_valid():
		response = await _transport.call(url, headers, payload)
	else:
		response = await _post(url, headers, payload)
	return _classify(response)

func _finish_learning(record: Dictionary, outcome: Dictionary) -> void:
	var attempt_id: String = str(record.get("attempt_id", ""))
	var profile_id: String = str(record.get("profile_local_id", ""))
	var kind: String = str(outcome.get("outcome", "retryable"))
	var reason: String = str(outcome.get("reason", ""))
	match kind:
		"accepted":
			LearningActivityStore.set_sync_state(attempt_id, LearningActivityStore.SYNC_SYNCED, "")
			_uploaded_this_run += 1
			_last_error = ""
			_last_sync_at_ms = Time.get_ticks_msec()
		"credential_dead":
			# The credential itself is dead: this record is permanently
			# rejected and the owner's session ends (see _handle_dead_credential).
			LearningActivityStore.set_sync_state(attempt_id, LearningActivityStore.SYNC_FAILED, reason)
			_last_error = reason
			_handle_dead_credential(profile_id, reason)
		"permanent":
			LearningActivityStore.set_sync_state(attempt_id, LearningActivityStore.SYNC_FAILED, reason)
			_last_error = reason
		_:
			LearningActivityStore.set_sync_state(attempt_id, LearningActivityStore.SYNC_PENDING, reason)
			_last_error = reason
	if not profile_id.is_empty():
		sync_state_changed.emit(profile_id)

## Applies the outcome to the local record. This is the ONLY place a record's
## sync state changes, and it never deletes anything.
func _finish_record(record: Dictionary, outcome: Dictionary) -> void:
	var attempt_id: String = str(record.get("attempt_id", ""))
	var profile_id: String = str(record.get("profile_local_id", ""))
	var kind: String = str(outcome.get("outcome", "retryable"))
	var reason: String = str(outcome.get("reason", ""))
	match kind:
		"accepted":
			AttemptStore.set_sync_state(attempt_id, AttemptStore.SYNC_SYNCED, "")
			_uploaded_this_run += 1
			_last_error = ""
			_last_sync_at_ms = Time.get_ticks_msec()
		"credential_dead":
			# The credential itself is dead: this record is permanently
			# rejected and the owner's session ends (see _handle_dead_credential).
			AttemptStore.set_sync_state(attempt_id, AttemptStore.SYNC_FAILED, reason)
			_last_error = reason
			_handle_dead_credential(profile_id, reason)
		"permanent":
			AttemptStore.set_sync_state(attempt_id, AttemptStore.SYNC_FAILED, reason)
			_last_error = reason
		_:
			# Retryable: the record goes back to `pending` with the reason
			# recorded and the attempt counter raised. It is NOT deleted, and
			# it is NOT marked synced.
			AttemptStore.set_sync_state(attempt_id, AttemptStore.SYNC_PENDING, reason)
			_last_error = reason
	if not profile_id.is_empty():
		sync_state_changed.emit(profile_id)


## A definitive credential refusal for ONE student, discovered mid-drain:
## quarantine that student's pending records in both stores (kept locally,
## marked permanently rejected, still owner-stamped), forget the dead
## credential and end that student's session. Other students are untouched:
## the drain continues with their records under their own credentials, and
## this student's later records in the snapshot are skipped because their
## credential is now gone. Navigation to Login happens only when the dead
## credential held the active session.
func _handle_dead_credential(profile_id: String, reason: String) -> void:
	if profile_id.is_empty():
		return
	AttemptStore.quarantine_pending_for_profile(profile_id, reason)
	if LearningActivityStore.has_method("quarantine_pending_for_profile"):
		LearningActivityStore.quarantine_pending_for_profile(profile_id, reason)
	if Profiles.revoke_dead_credential(profile_id):
		call_deferred("_goto_login_after_revocation")


## Routes to Login after a session termination, deferred out of the drain.
## Skipped on pre-authentication screens (boot/launch pad/login/first-run -
## normal routing already lands on Login there once the session is cleared)
## and anywhere the Router is not presenting a learning screen.
func _goto_login_after_revocation() -> void:
	var router: Node = get_node_or_null("/root/Router")
	if router == null or not router.has_method("goto"):
		return
	var dest: String = ""
	if router.has_method("current_destination"):
		dest = str(router.call("current_destination"))
	if PRE_LOGIN_DESTINATIONS.has(dest):
		return
	router.call("goto", "res://scenes/student_login/student_login.tscn")


## What the UI shows for one student.
func status_for(profile_id: String) -> Dictionary:
	var counts: Dictionary = AttemptStore.sync_counts_for(profile_id)
	var state: String = "idle"
	if _running and _in_flight_profile == profile_id:
		state = "syncing"
	elif int(counts.get("pending", 0)) > 0:
		state = "waiting"
	elif int(counts.get("failed", 0)) > 0:
		state = "failed"
	elif int(counts.get("synced", 0)) > 0:
		state = "synced"
	return {
		"pending": int(counts.get("pending", 0)),
		"failed": int(counts.get("failed", 0)),
		"synced": int(counts.get("synced", 0)),
		"local_only": int(counts.get("local_only", 0)),
		"total": int(counts.get("total", 0)),
		"state": state,
		"last_error": _last_error,
		"last_sync_at_ms": _last_sync_at_ms,
		"configured": is_configured(),
		"unavailable_reason": unavailable_reason(),
		"in_flight": _running and _in_flight_profile == profile_id,
	}


## Replaces the transport, for a verification run. Pass an empty Callable to
## go back to the real one.
func set_transport(callable: Callable) -> void:
	_transport = callable


## Whether a drain is in progress. Read by the verification harness.
func is_running() -> bool:
	return _running
