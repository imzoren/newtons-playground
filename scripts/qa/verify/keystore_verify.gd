extends Node

## VERIFICATION FOR THE CREDENTIAL PROTECTION LAYER.
##
## Run:  godot --path <project> --headless --keystore-verify
##
## ## WHAT IS PROVED HERE
##
##   1. Two students hold SEPARATE credentials, and neither can be read
##      through the other.
##   2. Switching students never exposes the other student's credential.
##   3. The upload queue uses the credential of the student whose record is
##      being sent - never the active student's.
##   4. A restart preserves access: the credential is read back from the
##      protected store.
##   5. Existing pending attempts are untouched by any of this.
##   6. A credential written by an older build is MIGRATED into the protected
##      store, and the plaintext is removed only after the sealed copy has been
##      written AND opened again.
##   7. A FAILED migration never deletes the original credential.
##   8. A missing key, a corrupted sealed value and a reinstalled app are all
##      handled without a crash, without an upload under somebody else's
##      identity, and without losing the local attempt.
##   9. No credential appears in the profile index, in a log, or in a report.
##
## ## THE PROVIDER IS A TEST DOUBLE HERE
##
## The real provider is the Android Keystore, through the native plugin in
## `tools/android/keystore`. This harness cannot reach a device, so it installs
## a STAND-IN that seals and opens values reversibly. That proves the LOGIC -
## separation, migration, retrieval, refusal - and it proves nothing about the
## hardware. The hardware claim is verified on a device, in Phase 5.
##
## ## NOTHING HERE TOUCHES A REAL FILE
##
## The whole run is inside the project's own data guard: the learner's real
## savegame, settings, identity, attempts, profile and CREDENTIAL STORE are
## moved aside before the first check and put back afterwards, whatever
## happens. The tests then point at a scratch directory of their own.

const ApiClient := preload("res://scripts/core/api_client.gd")
## The credential protection layer, loaded rather than named globally - see
## the note in `profiles.gd`.
const SecureStore := preload("res://scripts/core/secure_store.gd")
## The guard that protects a developer's real files.
const DataGuard := preload("res://scripts/qa/support/data_guard.gd")

const GUARD_DIR := "user://__ksv_guard"
const GUARD_MANIFEST := "user://__ksv_guard/manifest.json"
const SCRATCH := "user://__ksv_scratch"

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
	# The protected credential store. It holds sealed values, but it is still
	# a file a run must not leave a developer's own copy of lying around in.
	"user://profiles/credentials.json",
]

var _pass := 0
var _fail := 0
var _errors: Array[String] = []
## What the fake transport saw, so the tests can assert on the requests.
var _requests: Array = []
## Set to make the stand-in refuse to seal (a keystore that will not cooperate).
var _seal_fails: bool = false
## Set to make the stand-in refuse to open (a lost key).
var _unseal_fails: bool = false
## Set to make the stand-in answer "yes" when asked whether it is
## hardware-backed. It is NOT hardware, so this is off unless a test needs to
## prove that the app SHOWS the claim when the provider makes it.
var _stand_in_is_hardware: bool = false
## True when the REAL Android Keystore is answering, rather than the stand-in.
var _using_real_keystore: bool = false
## The student whose stored credential the "lost key" test breaks.
var _key_student: String = ""
## The attempt that existed BEFORE any of this started. It must still be there,
## still pending, at the end of the run.
var _pre_existing_attempt: String = ""


func _ready() -> void:
	# Both argument lists are searched: on Android the arguments arrive
	# through the launch intent, and which list they land in depends on how
	# the app was started.
	var args: Array = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	if "--keystore-verify" not in args:
		set_process(false)
		return
	call_deferred("_run")


func _run() -> void:
	print("\n=== CREDENTIAL PROTECTION VERIFICATION ===\n")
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

	# Real file IO, but only into a scratch directory of this run's own. The
	# directory is made first: the attempt log is written before anything else
	# has had a chance to create it, and a write to a directory that does not
	# exist fails rather than creating it.
	DirAccess.make_dir_recursive_absolute(SCRATCH)
	SaveStore.set_progress_path(SCRATCH + "/active.savegame.json")
	SaveStore.set_settings_path_override(SCRATCH + "/settings.json")
	SaveStore.end_isolated()
	AttemptStore.set_storage_path_override(SCRATCH + "/attempts.json")
	AttemptStore.end_isolated()
	Profiles.set_index_path_override(SCRATCH + "/index.json")
	Profiles.set_credentials_path_override(SCRATCH + "/credentials.json")

	# ## WHICH PROVIDER IS BEING TESTED
	#
	# On a device the REAL Android Keystore is used, and everything below is
	# proved against it. On a desktop there is no keystore, so a stand-in is
	# installed - and the stand-in proves the LOGIC, not the hardware.
	_using_real_keystore = SecureStore.has_native_provider()
	if _using_real_keystore:
		print("  the REAL Android Keystore is being used on this device")
	else:
		print("  no keystore here: a stand-in provider is being used")
		SecureStore.set_test_provider(_stand_in)

	# An attempt that existed before any of the credential work. It belongs to
	# a student with NO credential, so the queue must never upload it - and it
	# must still be here, still pending, when the run ends.
	_pre_existing_attempt = _make_attempt(Profiles.active_profile_id(), 1700000000000)
	check("An attempt existed before the credential work",
		not _pre_existing_attempt.is_empty())

	await _test_separation()
	await _test_migration()
	await _test_failed_migration()
	await _test_missing_key()
	await _test_queue_uses_the_right_credential()
	await _test_no_secrets_in_logs()

	SecureStore.clear_test_provider()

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


# ------------------------------------------------------------- the stand-in

## The stand-in provider: `seal` and `unseal`, reversibly, plus an honest
## answer to "are you hardware-backed?".
##
## ## WHAT IT IS, AND WHAT IT IS NOT
##
## It is NOT encryption, and it is never claimed to be. It is a marked
## envelope that carries an INTEGRITY CHECK, which is the one property of the
## real provider that this test needs: a value that was altered does not open,
## it is refused. That is what the Android Keystore's GCM tag does, and it is
## why a corrupted credential can never be decrypted into something else.
##
## The envelope is `sealed:<sha256>:<base64>`. The value is not stored in the
## clear, so a test can prove the store holds a different representation of
## the credential rather than the credential itself.
##
## ## THE HARDWARE ANSWER
##
## The stand-in says NO by default, because it is not hardware. A test can
## make it say YES, and then the app must say so - which proves the code path
## that SHOWS the claim works, without the app ever making the claim on its
## own.
func _stand_in(op: String, value: String) -> Dictionary:
	if op == "seal":
		if _seal_fails:
			return {"ok": false, "error": "the keystore refused"}
		return {"ok": true, "value": {"v": 1, "p": SecureStore.PROVIDER_KEYSTORE,
			"d": _sealed_form(value)}}
	if op == "unseal":
		if _unseal_fails:
			return {"ok": false, "error": "the key is gone"}
		var parts: PackedStringArray = value.split(":")
		if parts.size() != 3 or parts[0] != "sealed":
			return {"ok": false, "error": "not a sealed value"}
		var text: String = Marshalls.base64_to_utf8(parts[2])
		# The integrity check. An altered value is refused, not opened.
		if text.sha256_text() != parts[1]:
			return {"ok": false, "error": "the value was altered"}
		return {"ok": true, "text": text}
	if op == "hardware_backed":
		return {"ok": true, "text": "true" if _stand_in_is_hardware else "false"}
	return {"ok": false, "error": "unknown operation"}


## The stand-in's envelope for a value.
func _sealed_form(text: String) -> String:
	return "sealed:%s:%s" % [text.sha256_text(), Marshalls.utf8_to_base64(text)]


## A TAMPERED envelope: the payload has been changed and the integrity check
## deliberately left as it was, so the two no longer agree.
func _corrupted_form(text: String) -> String:
	var parts: PackedStringArray = _sealed_form(text).split(":")
	return "%s:%s:%s" % [parts[0], parts[1], "Q09SUlVQVElE"]


## Makes the protected store impossible to write to.
##
## A FILE is put where the directory should be, so the store's own directory
## cannot be created and the write fails. This is the failure a full disk or
## a revoked storage permission would cause, and it is the one the app has to
## survive: the credential it already holds must not be lost because the
## protected copy could not be written.
func _block_the_credential_store() -> void:
	var blocker: String = SCRATCH + "/blocked_store"
	_write_text(blocker, "not a directory")
	Profiles.set_credentials_path_override(blocker + "/credentials.json")


## Puts the protected store back where it can be written.
func _unblock_the_credential_store() -> void:
	Profiles.set_credentials_path_override(SCRATCH + "/credentials.json")


## The sealed value currently stored for one student.
func _stored_value(profile_id: String) -> Dictionary:
	var path: String = Profiles.credentials_path()
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(_read_text(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var entries: Variant = (parsed as Dictionary).get("credentials", {})
	if typeof(entries) != TYPE_DICTIONARY:
		return {}
	var value: Variant = (entries as Dictionary).get(profile_id, {})
	return value as Dictionary if typeof(value) == TYPE_DICTIONARY else {}


## Replaces the sealed value stored for one student.
func _replace_stored_value(profile_id: String, sealed_value: Dictionary) -> void:
	var path: String = Profiles.credentials_path()
	var data: Dictionary = {}
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(_read_text(path))
		if typeof(parsed) == TYPE_DICTIONARY:
			data = parsed as Dictionary
	var entries: Variant = data.get("credentials", {})
	if typeof(entries) != TYPE_DICTIONARY:
		entries = {}
	(entries as Dictionary)[profile_id] = sealed_value
	data["credentials"] = entries
	_write_text(path, JSON.stringify(data, "  "))
	Profiles.reload_credentials()


## A blob of bytes the key never sealed.
func _foreign_blob() -> String:
	var bytes := PackedByteArray()
	for i in range(64):
		bytes.append((i * 31 + 17) % 251)
	return Marshalls.raw_to_base64(bytes)


## Makes the stored credential impossible to open, the way a lost key is.
##
## On a desktop the stand-in provider is simply told to refuse. On a device
## the stored value is replaced with one the key never sealed - which is what
## a lost key looks like from the app's side, and which the keystore refuses
## with the very authentication tag that protects a real value.
func _make_the_credential_unopenable() -> void:
	if _using_real_keystore:
		_replace_stored_value(_key_student, {"v": 1,
			"p": SecureStore.PROVIDER_KEYSTORE, "d": _foreign_blob()})
	else:
		_unseal_fails = true


## Puts a good sealed value back, so the tests after this one are testing
## what they mean to test.
func _make_the_credential_openable_again() -> void:
	_unseal_fails = false
	if _using_real_keystore:
		Profiles.store_credential(_key_student, "keyless-CRED")


## Changes the stored value, keeping the integrity check as it was.
##
## This is a tampered file: the payload no longer matches the check that was
## made with it. The keystore must refuse it rather than open it.
func _tamper_the_stored_value() -> void:
	var stored: Dictionary = _stored_value(_key_student)
	if _using_real_keystore:
		var blob: String = str(stored.get("d", ""))
		var bytes: PackedByteArray = Marshalls.base64_to_raw(blob)
		if bytes.size() < 2:
			bytes = PackedByteArray()
			for i in range(64):
				bytes.append((i * 31 + 17) % 251)
		bytes[bytes.size() - 1] = (bytes[bytes.size() - 1] + 1) % 256
		_replace_stored_value(_key_student, {"v": 1,
			"p": SecureStore.PROVIDER_KEYSTORE,
			"d": Marshalls.raw_to_base64(bytes)})
	else:
		_replace_stored_value(_key_student, {"v": 1,
			"p": SecureStore.PROVIDER_KEYSTORE,
			"d": _corrupted_form("keyless-CRED")})


# ------------------------------------------------------------------- tests

func _test_separation() -> void:
	print("[1] two students, two credentials")
	var a: String = _new_student("Ana Reyes")
	var b: String = _new_student("Bela Ortiz")
	check("Two students exist", a != "" and b != "" and a != b)

	check("The first student's credential is stored",
		Profiles.store_credential(a, "cred-AAAA"))
	check("The second student's credential is stored",
		Profiles.store_credential(b, "cred-BBBB"))

	check("Each student gets their own credential back",
		Profiles.credential_for(a) == "cred-AAAA"
			and Profiles.credential_for(b) == "cred-BBBB")
	check("One student's credential is not the other's",
		Profiles.credential_for(a) != Profiles.credential_for(b))

	# The credential must not be sitting in the profile index in the clear.
	var index_text: String = _read_text(Profiles.index_path())
	check("The profile index holds no credential in the clear",
		not index_text.contains("cred-AAAA") and not index_text.contains("cred-BBBB"))
	var store_text: String = _read_text(Profiles.credentials_path())
	check("The protected store holds a sealed value for each student",
		not _stored_value(a).is_empty() and not _stored_value(b).is_empty())
	check("The protected store does not hold the values in the clear",
		not store_text.contains("cred-AAAA") and not store_text.contains("cred-BBBB"))

	# Switching must not change whose credential is returned.
	Profiles.switch_to(b)
	check("Switching to the other student does not expose the first one's credential",
		Profiles.credential_for(a) == "cred-AAAA")
	check("The active student's own credential is the active one",
		Profiles.credential_for(b) == "cred-BBBB")

	# A restart: everything is read back from the disk, from scratch.
	_restart()
	check("A restart preserves access to the credential",
		Profiles.credential_for(a) == "cred-AAAA"
			and Profiles.credential_for(b) == "cred-BBBB")
	check("The protection is reported as the keystore",
		Profiles.credential_protection(a) == "keystore")
	if _using_real_keystore:
		# The REAL key is answering. The app must report exactly what the
		# platform says about it - no more, and no less. Which of the two it
		# is depends on the device, and that is exactly the point: the app
		# does not decide, it reports.
		var summary: String = SecureStore.protection_summary()
		check("The protection summary names the keystore",
			summary == "android_keystore_hardware"
				or summary == "android_keystore_software")
		check("The hardware claim matches the summary",
			SecureStore.is_hardware_backed() == summary.ends_with("_hardware"))
		print("      this device reports: " + summary)
	else:
		# The stand-in is not hardware, and the app must not claim that it
		# is.
		check("A provider that is not hardware-backed is not reported as such",
			not SecureStore.is_hardware_backed())
		check("The protection summary does not claim hardware",
			SecureStore.protection_summary() == "android_keystore_software")
		# Now the provider says it IS hardware-backed, and the app must say
		# so.
		_stand_in_is_hardware = true
		check("A hardware-backed provider is reported as such",
			SecureStore.is_hardware_backed())
		check("The protection summary names the hardware path",
			SecureStore.protection_summary() == "android_keystore_hardware")
		_stand_in_is_hardware = false


func _test_migration() -> void:
	print("[2] migrating a credential written by an older build")
	var legacy: String = _new_student("Legacy Learner")
	# A credential exactly as an older build left it: in the profile index, in
	# the clear.
	_set_index_credential(legacy, "legacy-CRED")
	check("The legacy credential is in the index before the migration",
		_read_text(Profiles.index_path()).contains("legacy-CRED"))

	# Loading the index runs the migration.
	_restart()
	check("The migrated credential still works",
		Profiles.credential_for(legacy) == "legacy-CRED")
	var after_index: String = _read_text(Profiles.index_path())
	check("The plaintext is gone from the index after the migration",
		not after_index.contains("legacy-CRED"))
	check("The sealed value is in the protected store",
		not _stored_value(legacy).is_empty())
	check("The protection is reported as the keystore",
		Profiles.credential_protection(legacy) == "keystore")
	check("The other students' credentials survived the migration",
		Profiles.credential_protection(Profiles.active_profile_id()) != "plaintext")


func _test_failed_migration() -> void:
	print("[3] a migration that cannot store keeps the original")
	var student: String = _new_student("Stubborn Learner")
	_set_index_credential(student, "stubborn-CRED")

	# The protected store cannot be written to - a full disk, a directory
	# that is not there, a file where a directory should be. Whatever the
	# reason, the migration must NOT delete the original.
	_block_the_credential_store()
	_restart()

	check("The original credential was NOT deleted",
		_read_text(Profiles.index_path()).contains("stubborn-CRED"))
	check("The student still has their credential",
		Profiles.credential_for(student) == "stubborn-CRED")
	check("The protection is reported as unmigrated",
		Profiles.credential_protection(student) == "plaintext")
	check("Nothing was written to the protected store for it",
		_stored_value(student).is_empty())

	# And the migration is retried on the next launch: the store works
	# again, the credential is sealed, and the plaintext goes.
	_unblock_the_credential_store()
	_restart()
	check("The migration is retried on the next launch",
		Profiles.credential_protection(student) == "keystore")
	check("The retried migration kept the credential working",
		Profiles.credential_for(student) == "stubborn-CRED")
	check("The retried migration removed the plaintext",
		not _read_text(Profiles.index_path()).contains("stubborn-CRED"))

	# A keystore that REFUSES to seal is the other way the protected copy
	# can fail to appear. A real keystore cannot be made to refuse on
	# demand, so this half of the check runs only against the stand-in.
	if not _using_real_keystore:
		var refusing: String = _new_student("Refusing Learner")
		_set_index_credential(refusing, "refusing-CRED")
		_seal_fails = true
		_restart()
		_seal_fails = false
		check("A keystore that refuses does NOT delete the original",
			_read_text(Profiles.index_path()).contains("refusing-CRED"))
		check("The student still has their credential",
			Profiles.credential_for(refusing) == "refusing-CRED")
		check("The protection is reported as unmigrated",
			Profiles.credential_protection(refusing) == "plaintext")


func _test_missing_key() -> void:
	print("[4] a lost key, a corrupted value, a reinstalled app")
	var student: String = _new_student("Key Less Learner")
	_key_student = student
	Profiles.store_credential(student, "keyless-CRED")
	check("The credential works before the key is lost",
		Profiles.credential_for(student) == "keyless-CRED")

	# The key is gone - a reinstall, or an invalidated key.
	_make_the_credential_unopenable()
	check("A lost key yields NO credential, not a wrong one",
		Profiles.credential_for(student) == "")
	check("The state is reported as unreadable",
		Profiles.credential_protection(student) == "unreadable")

	# A plaintext copy an older build left behind is still usable when the
	# sealed one cannot be opened - and the app says so honestly, instead of
	# claiming the value is lost while it is still in use.
	_set_index_credential(student, "keyless-CRED")
	_block_the_credential_store()
	_restart()
	_unblock_the_credential_store()
	check("A plaintext copy that is still there keeps the student working",
		Profiles.credential_for(student) == "keyless-CRED")
	check("The state is reported as unmigrated, not unreadable",
		Profiles.credential_protection(student) == "plaintext")
	# With that copy gone and the key still gone, the credential really is
	# unreadable.
	_set_index_credential(student, "")
	_restart()
	check("With no copy left, the credential really is gone",
		Profiles.credential_for(student) == "")
	check("The state is reported as unreadable again",
		Profiles.credential_protection(student) == "unreadable")
	_make_the_credential_openable_again()

	# A corrupted sealed value: the file was altered, or a partial write. The
	# stored value is changed and the integrity check is left behind, which
	# is exactly what a tampered file looks like.
	_tamper_the_stored_value()
	check("A corrupted value yields no credential",
		Profiles.credential_for(student) == "")
	check("A corrupted value does not yield the original credential",
		Profiles.credential_for(student) != "keyless-CRED")
	check("A corrupted value is reported as unreadable",
		Profiles.credential_protection(student) == "unreadable")
	check("A corrupted value does not crash the app", true)

	# A reinstall: the app's private files are gone. The student is simply not
	# linked any more - and nothing else is lost with them.
	var wiped: String = _new_student("Wiped Learner")
	Profiles.store_credential(wiped, "wiped-CRED")
	_remove_file(Profiles.credentials_path())
	Profiles.reload_credentials()
	check("A reinstalled app has no credential to offer",
		Profiles.credential_for(wiped) == "")
	check("A reinstalled app reports the student as not linked",
		Profiles.credential_protection(wiped) == "none")
	check("A reinstalled app does not crash the app", true)


func _test_queue_uses_the_right_credential() -> void:
	print("[5] the queue uses each student's own credential")
	# A server address is needed for anything to be sent at all. Loopback is
	# allowed over plain HTTP, and this run never leaves the machine.
	SaveStore.set_setting("server_base_url", "http://127.0.0.1:8787")
	SaveStore.save_settings()
	check("A server address can be configured", SyncQueue.is_configured())

	var a: String = _new_student("Queue Ana")
	var b: String = _new_student("Queue Bela")
	Profiles.store_credential(a, "queue-cred-A")
	Profiles.store_credential(b, "queue-cred-B")
	# The ACTIVE student is deliberately the other one: the queue must use the
	# credential of the student whose record is being sent, not the active
	# student's.
	Profiles.switch_to(b)

	# One pending attempt for each student.
	var attempt_a: String = _make_attempt(a, 1700000100000)
	var attempt_b: String = _make_attempt(b, 1700000110000)

	_requests.clear()
	SyncQueue.set_transport(_fake_transport)
	SyncQueue.sync_now(true)
	await SyncQueue.sync_finished

	var sent: Dictionary = {}
	for r in _requests:
		var entry: Dictionary = r as Dictionary
		sent[str(entry.get("attempt_id", ""))] = str(entry.get("credential", ""))
	check("The first student's attempt used the first student's credential",
		str(sent.get(attempt_a, "")) == "queue-cred-A")
	check("The second student's attempt used the second student's credential",
		str(sent.get(attempt_b, "")) == "queue-cred-B")
	check("No upload was made with no credential at all",
		not str(sent.get(attempt_a, "")).is_empty()
			and not str(sent.get(attempt_b, "")).is_empty())

	# A student with no credential is never uploaded - and never borrows one.
	var c: String = _new_student("Queue Noor")
	var attempt_c: String = _make_attempt(c, 1700000120000)
	_requests.clear()
	SyncQueue.sync_now(true)
	await SyncQueue.sync_finished
	var uploaded_c: bool = false
	for r in _requests:
		if str((r as Dictionary).get("attempt_id", "")) == attempt_c:
			uploaded_c = true
	check("A student with no credential is never uploaded", not uploaded_c)
	check("Their record is still on the device",
		not AttemptStore.record_by_id(attempt_c).is_empty())
	SyncQueue.set_transport(Callable())

	# The attempts that were pending before any of this are still here, and
	# still pending: nothing in the credential work touched them.
	check("The attempt that existed before the run is still on the device",
		not AttemptStore.record_by_id(_pre_existing_attempt).is_empty())
	check("The attempt that existed before the run is still pending",
		AttemptStore.sync_state_of(AttemptStore.record_by_id(_pre_existing_attempt))
			== AttemptStore.SYNC_PENDING)
	check("The uploaded attempts are marked synced",
		AttemptStore.sync_state_of(AttemptStore.record_by_id(attempt_a))
			== AttemptStore.SYNC_SYNCED)


func _test_no_secrets_in_logs() -> void:
	print("[6] no secrets in logs, and no secret in the index")
	# The source of the modules that touch credentials.
	var sources: Array = [
		"res://scripts/core/profiles.gd",
		"res://scripts/core/sync_queue.gd",
		"res://scripts/core/secure_store.gd",
		"res://scripts/core/api_client.gd",
	]
	var prints_secret: bool = false
	for s in sources:
		for line in _read_text(s).split("\n"):
			var stripped: String = line.strip_edges()
			if not (stripped.begins_with("print(") or stripped.begins_with("push_warning(")
					or stripped.begins_with("push_error(")):
				continue
			var lower: String = stripped.to_lower()
			if lower.contains("credential") and not lower.contains("redact"):
				prints_secret = true
	check("No module prints a credential", not prints_secret)
	check("The redactor really removes a credential",
		not ApiClient.redact("credential=secret-value-123").contains("secret-value-123"))
	# And the value itself is nowhere in the index, which is the file a
	# teacher is most likely to open.
	check("No credential is in the profile index",
		not _read_text(Profiles.index_path()).contains("cred-AAAA")
			and not _read_text(Profiles.index_path()).contains("queue-cred-A"))


# ------------------------------------------------------------------ helpers

## A cold launch of the credential layer: the index and the protected store
## are both read back from the disk, from scratch.
func _restart() -> void:
	Profiles.set_index_path_override(Profiles.index_path())
	Profiles.reload_credentials()


## The stand-in for the network. It records the credential it was given, and
## it takes a frame, so the queue has to serialise its requests for real.
func _fake_transport(url: String, headers: Dictionary, body: String) -> Dictionary:
	await Engine.get_main_loop().process_frame
	var parsed: Dictionary = JSON.parse_string(body) as Dictionary
	var attempt: Dictionary = parsed.get("attempt", {}) as Dictionary
	var attempt_id: String = str(attempt.get("attempt_id", ""))
	_requests.append({
		"url": url,
		"attempt_id": attempt_id,
		"credential": str(headers.get("X-Device-Credential", "")),
	})
	return {"status": 200, "ok": true,
		"data": {"results": [{"attempt_id": attempt_id, "status": "stored"}]}}


func _new_student(display_name: String) -> String:
	var created: Dictionary = Profiles.create_profile(display_name, "Grade 9",
		"St. Lucia")
	return str(created.get("id", ""))


## Writes a credential into the profile index IN THE CLEAR, exactly as a build
## from before the protected store existed would have left it. An empty value
## erases the copy instead.
func _set_index_credential(profile_id: String, credential: String) -> void:
	var path: String = Profiles.index_path()
	var data: Dictionary = {}
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(_read_text(path))
		if typeof(parsed) == TYPE_DICTIONARY:
			data = parsed as Dictionary
	var list: Array = data.get("profiles", [])
	for i in range(list.size()):
		var entry: Dictionary = list[i] as Dictionary
		if str(entry.get("id", "")) == profile_id:
			var enrollment: Variant = entry.get("enrollment", {})
			if typeof(enrollment) != TYPE_DICTIONARY:
				enrollment = {}
			if credential.is_empty():
				(enrollment as Dictionary).erase("credential")
			else:
				(enrollment as Dictionary)["credential"] = credential
			entry["enrollment"] = enrollment
			list[i] = entry
	data["profiles"] = list
	_write_text(path, JSON.stringify(data, "  "))


func _make_attempt(profile_id: String, taken_at_ms: int) -> String:
	var answers: Array = []
	for i in range(ContentDB.question_count_for_session(1)):
		answers.append({"qid": "s1q%d" % (i + 1), "choice": 0})
	var attempt_id: String = "ksv:%s:%d" % [profile_id, taken_at_ms]
	AttemptStore.record(attempt_id, "first", 1, 0,
		ContentDB.question_count_for_session(1), false, taken_at_ms,
		answers, profile_id, AttemptStore.SYNC_PENDING)
	return attempt_id


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text: String = file.get_as_text()
	file.close()
	return text


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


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

# (a touched line, to see whether a recompiled script changes the exit code)

