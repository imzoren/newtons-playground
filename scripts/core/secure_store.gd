extends RefCounted

## THE CREDENTIAL PROTECTION LAYER.
##
## ## WHY THIS IS ITS OWN MODULE
##
## One fact decides how a student's enrollment credential is stored, and it is
## not a GDScript decision: the Android Keystore is either there or it is not.
## This module is the single place that asks, and the single place that seals
## and opens a value. Everything else - the profiles, the queue, the screens -
## goes through here, so there is exactly one answer to "what protects this?"
## and exactly one place where a secret could leak.
##
## ## THE TWO PROVIDERS, AND WHAT THEY REALLY MEAN
##
##   android_keystore   The value is sealed with AES-256-GCM under a key held
##                       by the Android Keystore. The key never leaves the
##                       platform's protection; on a device with hardware
##                       backing the key sits in secure hardware, and
##                       `is_hardware_backed()` says so. This is the native
##                       plugin in `tools/android/keystore`.
##
##   app_private         There is NO keystore on this platform (the editor, a
##                       desktop run, or a device where the plugin was not
##                       built in). The value is then held in the app's own
##                       private storage, which the OS sandbox protects, and
##                       the app SAYS SO rather than claiming protection it
##                       does not have.
##
## ## NO FAKE ENCRYPTION
##
## There is deliberately no "obfuscation" fallback - no XOR with a key stored
## beside the data, no base64 called encryption. That would be a claim of
## protection the app cannot make, and a reader would believe it. The honest
## fallback is honest.
##
## ## A SEALED VALUE
##
##   { "v": 1, "p": "<provider>", "d": "<sealed data>" }
##
## The provider travels WITH the value, so a value sealed by the keystore is
## never handed to the file provider by mistake, and a value written by an
## older build (which had no keystore) is still readable after the app gains
## one.

const VERSION := 1
const PROVIDER_KEYSTORE := "android_keystore"
const PROVIDER_APP_PRIVATE := "app_private"

## The name of the native singleton the Android plugin registers.
const PLUGIN_SINGLETON := "Keystore"

## Set by a verification run so the queue and the profiles can be exercised
## against a stand-in keystore. Empty means "use the real provider".
static var _test_provider: Callable = Callable()


# ------------------------------------------------------------------ provider

## The name of the provider that would be used RIGHT NOW.
static func provider_name() -> String:
	if _test_provider.is_valid():
		return PROVIDER_KEYSTORE
	if _plugin() != null:
		return PROVIDER_KEYSTORE
	return PROVIDER_APP_PRIVATE


## Whether the NATIVE Android plugin is present.
##
## The stand-in provider is not the native one: a verification run on a
## desktop installs a stand-in, and one on a device uses the real keystore.
## This is how the harness tells the two apart.
static func has_native_provider() -> bool:
	return _plugin() != null


## Whether the provider is the Android Keystore.
static func is_keystore() -> bool:
	return provider_name() == PROVIDER_KEYSTORE


## Whether the KEY is held in hardware.
##
## This is a stronger claim than "the keystore is available": a device with a
## software-only keystore is still using the Android Keystore, but the key is
## not in a secure element. The plugin reports the key's security level, and
## this turns that into a plain answer.
##
## The answer is ALWAYS the provider's own. A stand-in provider is asked
## whether it is hardware-backed, and it may say yes or no - but the app never
## decides that for it, because a claim about hardware that the provider did
## not make is exactly the kind of claim that must not be made here.
static func is_hardware_backed() -> bool:
	if not is_keystore():
		return false
	if _test_provider.is_valid():
		var answer: Variant = _test_provider.call("hardware_backed", "")
		if typeof(answer) != TYPE_DICTIONARY:
			return false
		return str((answer as Dictionary).get("text", "false")) == "true"
	var plugin: Object = _plugin()
	if plugin == null:
		return false
	var info: Variant = plugin.call("key_info")
	if typeof(info) != TYPE_STRING:
		return false
	var parts: PackedStringArray = str(info).split("|")
	if parts.size() < 3:
		return false
	return parts[2] == "hardware"


## A human description of what protects the values, for the screen that shows
## it. It never mentions a secret.
static func protection_summary() -> String:
	if not is_keystore():
		return "app_private"
	if is_hardware_backed():
		return "android_keystore_hardware"
	return "android_keystore_software"


# ------------------------------------------------------------------- sealing

## Seals a value.
##
## Returns {"ok": bool, "value": Dictionary, "error": String}. A failure is
## reported as a failure - never as a half-sealed value, and never with the
## secret inside the message.
static func seal(plaintext: String) -> Dictionary:
	if plaintext.is_empty():
		return {"ok": false, "value": {}, "error": "nothing to seal"}
	if _test_provider.is_valid():
		var answer: Variant = _test_provider.call("seal", plaintext)
		return _as_seal_result(answer, PROVIDER_KEYSTORE)
	var plugin: Object = _plugin()
	if plugin != null:
		var sealed: Variant = plugin.call("encrypt", plaintext)
		if typeof(sealed) == TYPE_STRING and not str(sealed).is_empty():
			return {"ok": true, "error": "",
				"value": {"v": VERSION, "p": PROVIDER_KEYSTORE, "d": str(sealed)}}
		return {"ok": false, "value": {},
			"error": "the keystore did not seal the value"}
	# No keystore here. The value stays as it is, in app-private storage, and
	# the record says so.
	return {"ok": true, "error": "",
		"value": {"v": VERSION, "p": PROVIDER_APP_PRIVATE, "d": plaintext}}


## Opens a sealed value.
##
## Returns {"ok": bool, "text": String, "error": String}. A value that cannot
## be opened - a missing key, an altered value, a keystore wiped by a reinstall
## - is reported as a failure, and NEVER as an empty success, because an empty
## credential would look like "no credential" instead of "lost credential".
static func unseal(value: Variant) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		return {"ok": false, "text": "", "error": "the stored value is not readable"}
	var sealed: Dictionary = value as Dictionary
	var provider: String = str(sealed.get("p", PROVIDER_APP_PRIVATE))
	var data: String = str(sealed.get("d", ""))
	if data.is_empty():
		return {"ok": false, "text": "", "error": "the stored value is empty"}
	if provider == PROVIDER_APP_PRIVATE:
		return {"ok": true, "text": data, "error": ""}
	if _test_provider.is_valid():
		var answer: Variant = _test_provider.call("unseal", data)
		return _as_unseal_result(answer)
	var plugin: Object = _plugin()
	if plugin == null:
		return {"ok": false, "text": "",
			"error": "the value is sealed by the keystore, which is not available"}
	var opened: Variant = plugin.call("decrypt", data)
	if typeof(opened) != TYPE_STRING or str(opened).is_empty():
		return {"ok": false, "text": "",
			"error": "the value could not be opened (the key may be gone)"}
	return {"ok": true, "text": str(opened), "error": ""}


## Whether a sealed value can be opened RIGHT NOW.
##
## Used to tell a learner whose credential is lost from one whose credential is
## merely not needed.
static func can_open(value: Variant) -> bool:
	return bool(unseal(value).get("ok", false))


# ------------------------------------------------------------------ internal

## The native plugin, or null when there is none.
static func _plugin() -> Object:
	if not Engine.has_singleton(PLUGIN_SINGLETON):
		return null
	return Engine.get_singleton(PLUGIN_SINGLETON)


static func _as_seal_result(answer: Variant, provider: String) -> Dictionary:
	if typeof(answer) != TYPE_DICTIONARY:
		return {"ok": false, "value": {}, "error": "the provider answered strangely"}
	var data: Dictionary = answer as Dictionary
	if not bool(data.get("ok", false)):
		return {"ok": false, "value": {},
			"error": str(data.get("error", "the provider refused"))}
	return {"ok": true, "error": "", "value": data.get("value", {})}


static func _as_unseal_result(answer: Variant) -> Dictionary:
	if typeof(answer) != TYPE_DICTIONARY:
		return {"ok": false, "text": "", "error": "the provider answered strangely"}
	var data: Dictionary = answer as Dictionary
	if not bool(data.get("ok", false)):
		return {"ok": false, "text": "",
			"error": str(data.get("error", "the provider refused"))}
	return {"ok": true, "text": str(data.get("text", "")), "error": ""}


## Installs a stand-in provider, for a verification run.
##
## The callable receives an operation and a value, and answers
## {"ok": bool, ...}:
##
##   "seal"            -> {"ok": true, "value": {...}}
##   "unseal"          -> {"ok": true, "text": "..."}
##   "hardware_backed" -> {"ok": true, "text": "true" | "false"}
##
## This is a TEST DOUBLE: it is not encryption, and it is not hardware. It
## exists so the logic around it - separation, migration, retrieval - can be
## proved without a device.
static func set_test_provider(callable: Callable) -> void:
	_test_provider = callable


## Removes the stand-in provider.
static func clear_test_provider() -> void:
	_test_provider = Callable()
