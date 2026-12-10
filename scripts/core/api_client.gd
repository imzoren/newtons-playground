extends RefCounted

## THE ONE PLACE THAT KNOWS HOW TO REACH A SERVER.
##
## ## WHY IT IS ITS OWN FILE
##
## Two features need the network now - the enrollment call and the attempt
## upload - and they must agree about every rule that keeps student data safe:
## which addresses may be contacted, how a credential travels, how long a
## request may take, and what may ever be written to a log. Two copies of
## those rules would drift, and a drift there is a leak.
##
## So this file owns the RULES and the PAYLOAD SHAPE, and the two callers own
## only their own workflow.
##
## ## THE ADDRESS RULES
##
##  1. An empty base URL means "no server". The app then does nothing
##     network-shaped at all: every learner keeps working offline, and the
##     UI says so plainly rather than pretending a sync is happening.
##  2. A REMOTE address must be `https://`. Plain HTTP to a remote host would
##     put a device credential on the wire in clear text.
##  3. `http://` is allowed ONLY for loopback (127.0.0.1, localhost, and
##     10.0.2.2 - the Android emulator's alias for the host machine), so the
##     development server can be used without weakening anything else.
##  4. The address comes from, in order: an operator override for a debug
##     run, the build's project setting (so a release APK can carry its
##     server), and a device-level setting the teacher can enter once in
##     Settings. A learner's phone is never asked to type an address.
##
## ## WHAT IS NEVER LOGGED
##
## No credential, no PIN, no class code and no roster reference appears in
## any message this module produces. `redact()` is used for the one place a
## payload might otherwise be echoed.

## The project setting a build carries. Empty means "this build has no
## server", which is the safe default for an offline-first app.
const PROJECT_SETTING := "application/config/np_api_base_url"

## The device-level address, entered once in Settings. Global, because the
## server belongs to the SCHOOL, not to a learner.
const SETTING_KEY := "server_base_url"

## The operator override for a debug session.
const ENV_OVERRIDE := "NP_API_BASE_URL_OVERRIDE"

## How long a single request may take. Twenty seconds is long enough for a
## slow classroom connection and short enough that a dead network does not
## leave a spinner on the learner's screen.
const REQUEST_TIMEOUT_SECONDS := 20

## Hosts that may be reached over plain HTTP: the developer's own machine.
const LOOPBACK_HOSTS := ["127.0.0.1", "localhost", "10.0.2.2", "::1"]


## The address without a trailing slash, so a path can be appended to it.
static func _strip_trailing_slash(url: String) -> String:
	var out: String = url.strip_edges()
	if out.ends_with("/"):
		out = out.substr(0, out.length() - 1)
	return out


## The base URL this build should use, or "" when no server is configured.
##
## The order is deliberate: an explicit operator override beats everything (it
## is how a debug run points at a local server), the build's own setting
## comes next (a released APK carries its address), and the device setting is
## the fallback (a teacher configures a shared classroom device once).
static func configured_base_url() -> String:
	var override: String = str(OS.get_environment(ENV_OVERRIDE)).strip_edges()
	if not override.is_empty():
		return _strip_trailing_slash(override)
	var from_project: String = str(ProjectSettings.get_setting(PROJECT_SETTING, "")).strip_edges()
	if not from_project.is_empty():
		return _strip_trailing_slash(from_project)
	var from_device: String = str(SaveStore.get_setting(SETTING_KEY, "")).strip_edges()
	if not from_device.is_empty():
		return _strip_trailing_slash(from_device)
	return ""


## Whether `url` may be used at all, and why not when it may not.
##
## Returns {"ok": bool, "base": String, "reason": String}. The reason is
## written for a teacher or a learner to read, not for a log file.
static func validate_base_url(url: String) -> Dictionary:
	var text: String = url.strip_edges()
	if text.is_empty():
		return {"ok": false, "base": "", "reason": "no server address is configured"}
	var scheme: String = ""
	var host: String = ""
	if text.begins_with("https://"):
		scheme = "https"
		host = text.substr(8)
	elif text.begins_with("http://"):
		scheme = "http"
		host = text.substr(7)
	else:
		return {"ok": false, "base": "",
			"reason": "the server address must start with https://"}
	# The host ends at the first slash, a question mark or a hash.
	var cut: int = host.length()
	for i in range(host.length()):
		var ch: String = host[i]
		if ch == "/" or ch == "?" or ch == "#":
			cut = i
			break
	host = host.substr(0, cut)
	if host.is_empty():
		return {"ok": false, "base": "", "reason": "the server address has no host"}
	if scheme == "http" and not is_loopback(host):
		return {"ok": false, "base": "",
			"reason": "a remote server must be reached over https"}
	return {"ok": true, "base": _strip_trailing_slash(text), "reason": ""}


## Whether `host` is one of the loopback names that may be reached over HTTP.
##
## The PORT is not part of the name: `127.0.0.1:8787` is the same machine as
## `127.0.0.1`, and a development server is reached with a port. A bracketed
## IPv6 literal keeps its own colons, so it is handled before the port is
## split off.
static func is_loopback(host: String) -> bool:
	var name: String = host.strip_edges().to_lower()
	if name.begins_with("["):
		var close: int = name.find("]")
		if close > 0:
			name = name.substr(1, close - 1)
	elif name.find(":") >= 0:
		name = name.substr(0, name.rfind(":"))
	return name in LOOPBACK_HOSTS


## The full URL for an API path.
static func build_url(base: String, path: String) -> String:
	var root: String = base.strip_edges()
	if root.ends_with("/"):
		root = root.substr(0, root.length() - 1)
	if path.is_empty():
		return root
	if not path.begins_with("/"):
		path = "/" + path
	return root + path


## The request body for one official attempt, built from a LOCAL record.
##
## The server re-scores every attempt from its own bank and compares the
## client's claims against its own numbers; a disagreement is a rejection, not
## a correction. So the claims are sent only when they are exactly what the
## server would compute, and the fields that identify the learner (the
## student uid, the device uid) are deliberately NOT sent: the server
## resolves identity from the credential and must never be told who to believe.
##
## `xp_earned` IS sent: it is advisory metadata the server records and never
## ranks. It is not a score.
static func attempt_body(record: Dictionary) -> Dictionary:
	var answers: Array = []
	for a in (record.get("answers", []) as Array):
		if not (a is Dictionary):
			continue
		var qid: String = str((a as Dictionary).get("qid", "")).strip_edges()
		if qid.is_empty():
			continue
		var choice: Variant = (a as Dictionary).get("choice")
		if not (choice is int):
			continue
		answers.append({"qid": qid, "choice": int(choice)})
	var body := {
		"attempt_id": str(record.get("attempt_id", "")),
		"session": int(record.get("session", 0)),
		"law_id": str(record.get("law_id", "")),
		"answers": answers,
		"client_taken_at_ms": int(record.get("taken_at_ms", 0)),
		"app_version": str(record.get("app_version", "")),
	}
	var total: int = int(record.get("total", 0))
	var correct: int = int(record.get("correct", 0))
	if total > 0:
		body["claims"] = {
			"correct": correct,
			"total": total,
			"pct": int(record.get("pct", 0)),
			"perfect": 1 if int(record.get("perfect", 0)) == 1 else 0,
		}
	if record.has("xp_earned") and record.get("xp_earned") != null:
		body["xp_earned"] = int(record.get("xp_earned", 0))
	return {"attempt": body}


static func learning_activity_body(record: Dictionary) -> Dictionary:
	# Separate Learning Activity Performance. No student identity fields; server
	# resolves student from X-Device-Credential. No official Progress Check reuse.
	return {"activity": {
		"attempt_id": str(record.get("attempt_id", "")),
		"law_id": str(record.get("law_id", "")),
		"session_no": int(record.get("session_no", 0)),
		"activity_name": str(record.get("activity_name", "")),
		"activity_type": str(record.get("activity_type", "other")),
		"not_scored": bool(record.get("not_scored", true)),
		"score_earned": record.get("score_earned", null),
		"max_score": record.get("max_score", null),
		"correct_count": record.get("correct_count", null),
		"incorrect_count": record.get("incorrect_count", null),
		"completion_status": str(record.get("completion_status", "completed")),
		"started_at_ms": record.get("started_at_ms", null),
		"completed_at_ms": int(record.get("completed_at_ms", record.get("client_taken_at_ms", 0))),
		"client_taken_at_ms": int(record.get("client_taken_at_ms", 0)),
		"app_version": str(record.get("app_version", "")),
		"xp_earned": record.get("xp_earned", null),
		"profile_local_id": str(record.get("profile_local_id", "")),
		"metadata": record.get("metadata", {}),
	}}

## Replaces anything secret in a string with a fixed marker.
##
## Used before anything is printed or written to a log. It is deliberately
## blunt: a redactor that tries to be clever about what is secret fails
## exactly when it matters.
static func redact(value: String) -> String:
	var out: String = value
	for key in ["credential", "pin", "class_code", "roster_ref", "token",
			"access_token", "password"]:
		var needle: String = key.to_lower()
		var at: int = out.to_lower().find(needle)
		while at >= 0:
			# Replace the value that follows the key, up to a quote or a space.
			var value_start: int = at + needle.length()
			while value_start < out.length():
				var ch: String = out[value_start]
				if ch != " " and ch != "\"" and ch != ":":
					break
				value_start += 1
			var value_end: int = value_start
			while value_end < out.length():
				var ch: String = out[value_end]
				if ch == " " or ch == "\"" or ch == ",":
					break
				value_end += 1
			if value_end > value_start:
				out = out.substr(0, value_start) + "[redacted]" \
					+ out.substr(value_end)
			at = out.to_lower().find(needle, at + needle.length())
	return out
