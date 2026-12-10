extends Node
class_name VoxCPM2ModelDownloader

## Automatic first-launch download of the approved QnVoice Filipino VoxCPM2
## model. Bundling 2.08 GB of GGUF weights inside the APK is not safe (the
## zip/zipalign format is 32-bit offset based and Android installers reject
## multi-gigabyte APKs on older devices), so the model is fetched once from the
## model's own public Apache-2.0 repository and kept in app-private storage.
##
## The response is streamed straight to disk by HTTPRequest.download_file, so a
## 1 GB weight never occupies RAM. Every file is checked for its exact byte
## count and its pinned SHA-256 before it is renamed into place; a partial
## download is discarded, never treated as a model.

signal status(text: String)
signal progress(file: String, done: int, total: int)
signal finished(ok: bool, message: String)

const REPO := "CholoAsis/qnvoice-filipino-voxcpm2-gguf"
const BASE_URL := "https://huggingface.co/" + REPO + "/resolve/main/"
const MODEL_DIR := "user://voxcpm2_models"
## Pinned values from the repository's own SHA256SUMS (identical to the
## checksums audited in audit_reports/qnvoice_voxcpm2_integration/01_*).
const FILES: Array = [
	{
		"name": "voice-language.gguf",
		"size": 1002374880,
		"sha256": "75806a47e11d48499a9ebcb9c0ca0750117975d08364043ecf7229625aaa160d",
	},
	{
		"name": "voice-acoustic.gguf",
		"size": 1077740192,
		"sha256": "3c075e9b867fe0a43294c0d0880f72b2646b051faa01dca298f5e12c1826539b",
	},
	{
		"name": "voice-reference.wav",
		"size": 143410,
		"sha256": "082bd750066073c76f248efa63548e1c8662c086360eccc15cdcf8ae27209d50",
	},
]

var _active: bool = false
var _index: int = 0
var _request: HTTPRequest = null
var _part_path: String = ""
var _current: Dictionary = {}
var _last_done: int = -1
var _last_total: int = -1


func _ready() -> void:
	set_process(true)


func _process(_delta: float) -> void:
	if not _active or _request == null:
		return
	var done := int(_request.get_downloaded_bytes())
	var total := int(_request.get_body_size())
	if done != _last_done or total != _last_total:
		_last_done = done
		_last_total = total
		progress.emit(str(_current.get("name", "")), done, total)


## Total bytes that must be downloaded for a fresh install.
static func total_bytes() -> int:
	var n := 0
	for f in FILES:
		n += int(f.get("size", 0))
	return n


static func dir_path() -> String:
	return ProjectSettings.globalize_path(MODEL_DIR)


static func target_path(name: String) -> String:
	return dir_path().path_join(name)


## Checks exact size AND SHA-256. Returns "" when the file is good, otherwise
## a short reason suitable for a status line.
static func verify_file(path: String, expected_size: int, expected_sha: String) -> String:
	if not FileAccess.file_exists(path):
		return "missing"
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return "unreadable (err %d)" % FileAccess.get_open_error()
	var size := f.get_length()
	if int(size) != expected_size:
		f.close()
		return "size %d, expected %d" % [int(size), expected_size]
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		f.close()
		return "hashing unsupported"
	while not f.eof_reached():
		var chunk := f.get_buffer(4 * 1024 * 1024)
		if not chunk.is_empty():
			ctx.update(chunk)
	f.close()
	var digest := ctx.finish().hex_encode()
	if digest != expected_sha:
		return "checksum mismatch"
	return ""


static func all_present() -> bool:
	for f in FILES:
		if verify_file(target_path(str(f.get("name", ""))),
				int(f.get("size", 0)), str(f.get("sha256", ""))) != "":
			return false
	return true


func start() -> bool:
	if _active:
		return false
	if all_present():
		status.emit("Filipino voice model already installed.")
		finished.emit(true, "Filipino voice model is ready (verified).")
		return false
	_active = true
	_index = 0
	status.emit("Preparing Filipino voice model (%d MB)..."
		% (total_bytes() / 1048576))
	_download_next()
	return true


func cancel(reason: String = "") -> void:
	if not _active:
		return
	_active = false
	_free_request()
	# A partial file is never a valid model; remove it so a later start cannot
	# mistake it for a completed download.
	if _part_path != "":
		DirAccess.remove_absolute(_part_path)
		_part_path = ""
	status.emit("Filipino voice model download canceled%s."
		% (": " + reason if reason != "" else ""))


func _free_request() -> void:
	if _request != null and is_instance_valid(_request):
		_request.cancel_request()
		_request.queue_free()
	_request = null


func _download_next() -> void:
	if not _active:
		return
	if _index >= FILES.size():
		_active = false
		status.emit("Filipino voice model ready — offline speech enabled.")
		finished.emit(true, "Filipino voice model installed and verified.")
		return
	_current = FILES[_index]
	var name := str(_current.get("name", ""))
	var dest := target_path(name)
	var why := verify_file(dest, int(_current.get("size", 0)), str(_current.get("sha256", "")))
	if why == "":
		_index += 1
		_download_next()
		return
	# Reuse a correct partial file only if it is a prefix of the expected file.
	# HTTPRequest writes the body from byte 0, so any stale partial is removed.
	_part_path = dest + ".download"
	DirAccess.remove_absolute(_part_path)
	var mk := DirAccess.make_dir_recursive_absolute(dir_path())
	if mk != OK and not DirAccess.dir_exists_absolute(dir_path()):
		_fail("cannot create app-private model folder (err %d)" % mk)
		return
	_request = HTTPRequest.new()
	add_child(_request)
	_request.timeout = 0.0  # a 2 GB transfer must not use the short default
	_request.download_file = _part_path
	_request.request_completed.connect(_on_request_completed)
	_last_done = -1
	_last_total = -1
	status.emit("Downloading Filipino voice model: %s (%.0f MB)..." %
		[name, float(_current.get("size", 0)) / 1048576.0])
	var err := _request.request(BASE_URL + name,
		PackedStringArray(["User-Agent: NewtonPlayground-Dev/1.1"]),
		HTTPClient.METHOD_GET, "")
	if err != OK:
		_fail("cannot start download (err %d)" % err)


func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	if not _active:
		return
	var name := str(_current.get("name", ""))
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_fail("%s: download failed (result %d, HTTP %d)" % [name, result, response_code])
		return
	var why := verify_file(_part_path, int(_current.get("size", 0)),
		str(_current.get("sha256", "")))
	if why != "":
		DirAccess.remove_absolute(_part_path)
		_fail("%s: integrity check failed (%s)" % [name, why])
		return
	var dest := target_path(name)
	DirAccess.remove_absolute(dest)
	var renamed := DirAccess.rename_absolute(_part_path, dest)
	if renamed != OK:
		DirAccess.remove_absolute(_part_path)
		_fail("%s: cannot install file (err %d)" % [name, renamed])
		return
	_part_path = ""
	_free_request()
	_index += 1
	_download_next()


func _fail(message: String) -> void:
	_active = false
	_free_request()
	if _part_path != "":
		DirAccess.remove_absolute(_part_path)
		_part_path = ""
	status.emit(message)
	finished.emit(false, message)
