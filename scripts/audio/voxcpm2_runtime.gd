class_name VoxCPM2Runtime
extends RefCounted

## Runs the QnVoice Filipino VoxCPM2 neural voice for the app's narration.
##
## The model ships as two GGUF weight files (BaseLM + acoustic) plus QnVoice's
## synthetic voice reference, for the llama.cpp-omni `voxcpm2-cli` runtime.
##
## PHASE 2 HARDENED PERSISTENT COMMUNICATION
## -----------------------------------------
## When the CLI supports `--stdin` (persistent server), the runtime keeps one
## process loaded for the session, performs a `ready` HANDSHAKE, sends one JSON
## request line per utterance, and reads completion from a per-request RESPONSE
## FILE (not from a blocking pipe read). Falls back to one-shot
## process-per-sentence when stdin mode is unavailable/fails.
##
## PIPE SAFETY (the previous stall):
##  * BOTH child pipes are drained concurrently in background threads so a full
##    pipe buffer can never deadlock the CLI. Partial output is buffered until a
##    complete `\n`-terminated line is available.
##  * stdout is reserved for PROTOCOL JSON (`ready`/`done`/`error`, plus CLI
##    `chunk` events we currently IGNORE in Phase 2). Diagnostics go to stderr.
##    Malformed/non-JSON stdout lines are recorded, never trusted, never crash.
##  * Unexpected EOF, unexpected process exit, explicit INIT timeout, explicit
##    REQUEST timeout, and partial-write detection (stable size + JSON parse +
##    output file present + output size stable) are handled.
##  * Writes to child stdin are serialized; a stdin write error is a failure.
##  * Shutdown sends `quit`, gives a grace window, then kills ONLY our PID,
##    closes pipes, stops draining, and joins every thread. No deadlock, no
##    abandoned worker threads, no abandoned child processes.
##  * `_persistent_unusable` replaces the previously STICKY `_server_failed`.
##    A single failed request does NOT permanently disable persistent mode; we
##    retry persistent on the next call. Persistent is disabled only while the
##    process is genuinely unusable (no binary, cannot start, init failed,
##    init timeout) and is re-enabled automatically once it starts cleanly.
##  * Per-request `_mutex` + unique output names + remove-before-request +
##    response-file completion guarantee no duplicate/stale output. The
##    generation-token cancellation lives in `AudioManager` and is unchanged;
##    a stale result returned here is discarded by the caller and never played.
##  * Existing narration fallback is intact: any "" return lets `AudioManager`
##    fall through to bundled / platform narration.
##
## NOT in scope here: streaming PCM16 playback (Phase 3+). CLI `chunk` events,
## if any, are drained and ignored; completion is always the final WAV +
## `done`, i.e. we do not play partial audio.

const BIN_CANDIDATES := [
	"Z:\\llama.cpp-omni\\build\\bin\\voxcpm2-cli.exe",
	"C:\\llama.cpp-omni\\build\\bin\\voxcpm2-cli.exe",
	"Z:\\llama.cpp-omni\\voxcpm2-cli.exe",
	"Z:\\llama.cpp-omni\\build\\voxcpm2-cli.exe",
	"Z:\\llama.cpp-omni\\build\\Release\\voxcpm2-cli.exe",
	"Z:\\Projects\\llama.cpp-omni\\build\\bin\\voxcpm2-cli.exe",
	"Z:\\Projects\\llama.cpp-omni\\build\\voxcpm2-cli.exe",
	"tools/tts_research/qnvoice_voxcpm2/bin/voxcpm2-cli.exe",
	"tools/tts_research/qnvoice_voxcpm2/bin/voxcpm2-cli",
	"tools/tts_research/qnvoice_voxcpm2/build/bin/voxcpm2-cli.exe",
	"tools/tts_research/qnvoice_voxcpm2/build/bin/voxcpm2-cli",
]

# Desktop (res:// inside project / dev machine). Android uses app-private
# user://voxcpm2_models/ (2.08 GB, NOT bundled in APK) - see _model_* helpers.
const LANG_GGUF := "res://tools/tts_research/filipino_neural_eval/models/candidate_c_voxcpm2/voice-language.gguf"
const ACOUSTIC_GGUF := "res://tools/tts_research/filipino_neural_eval/models/candidate_c_voxcpm2/voice-acoustic.gguf"
const REFERENCE_WAV := "res://tools/tts_research/filipino_neural_eval/models/candidate_c_voxcpm2/voice-reference.wav"
const TOOLCHAIN_BIN := "Z:\\llama.cpp-omni\\toolchain\\mingw64\\bin"

# Android app-private model directory (user:// = app-private files). Models are
# NOT bundled in APK; user/dev pushes them here. Reused if already present.
const ANDROID_MODEL_DIR := "user://voxcpm2_models"
const ANDROID_MODEL_FILES := {
	"voice-language.gguf": 1002374880,
	"voice-acoustic.gguf": 1077740192,
	"voice-reference.wav": 143410,
}
# Native Android binary packaged as libvoxcpm2_cli.so in jniLibs/arm64-v8a.
# Android extracts it to nativeLibraryDir (executable). libomp.so is alongside.
const ANDROID_BIN_NAMES := ["libvoxcpm2_cli.so", "voxcpm2-cli"]

# Explicit timeouts (milliseconds).
const SERVER_INIT_TIMEOUT_MSEC := 60000      # startup + `ready` handshake
const REQUEST_TIMEOUT_MSEC := 900000         # one utterance
const ONE_SHOT_TIMEOUT_MSEC := 600000        # one-shot fallback
const POLL_MSEC := 50
const QUIT_GRACE_MSEC := 2000                # wait after `quit` before kill
const KILL_GRACE_MSEC := 1500                # wait after kill for exit
const RESP_STABLE_MSEC := 60                 # response-file stable window
const MAX_CAPTURED_LOG := 256                # bounded stderr/diagnostic capture

var _checked: bool = false
var _bin: String = ""
var _seq: int = 0
var _out_dir: String = ""

# Serializes generate() + lifecycle so one persistent session = one stdin writer.
var _mutex := Mutex.new()
var _stdin_mutex := Mutex.new()

# Persistent process state.
var _server_pid: int = -1
var _server_stdio: FileAccess = null         # child stdin (write) + child stdout (read)
var _server_stderr: FileAccess = null        # child stderr (read)
var _server_ready: bool = false
var _persistent_unusable: bool = false       # process genuinely unusable -> one-shot
var _shutting_down: bool = false
var _drain_threads: Array[Thread] = []

# Pipe buffers / status (guarded by _io_mutex).
var _io_mutex := Mutex.new()
var _stdout_partial: PackedByteArray = PackedByteArray()
var _stderr_partial: PackedByteArray = PackedByteArray()
var _stdout_lines: Array = []                # completed raw stdout lines
var _protocol_events: Array = []             # parsed protocol Dictionaries
var _diagnostic_log: Array = []              # bounded captured stderr + notes
var _stdout_eof: bool = false
var _stderr_eof: bool = false
var _io_error: String = ""
var _malformed_count: int = 0

# Phase-2 diagnostics (read via get_persistent_status()).
var _last_error: String = ""
var _last_persistent_failure: String = ""    # why persistent did/didn't engage
var _server_init_msec: int = -1
var _requests_served: int = 0
var _restarts: int = 0
var _last_request_msec: int = -1


# ---------------------------------------------------------------------------
# Availability
# ---------------------------------------------------------------------------

func available() -> bool:
	if not _checked:
		_checked = true
		_bin = _find_binary()
	return _bin != ""


func _find_binary() -> String:
	if _is_android():
		var b := _find_android_binary()
		if b != "":
			return b
		_set_persistent_failure("Android: voxcpm2 native binary not found (expected libvoxcpm2_cli.so in nativeLibraryDir). Filipino neural unavailable; fallback.")
		return ""
	for candidate in BIN_CANDIDATES:
		if FileAccess.file_exists(candidate):
			return candidate
	return ""

func _find_android_binary() -> String:
	# Packaged as libvoxcpm2_cli.so in jniLibs/arm64-v8a -> extracted by Android
	# to nativeLibraryDir. Also accept user://voxcpm2/bin/ for dev sideload.
	var candidates: Array[String] = []
	# user:// override (dev)
	var user_bin := ProjectSettings.globalize_path("user://voxcpm2/bin/libvoxcpm2_cli.so")
	candidates.append(user_bin)
	candidates.append(ProjectSettings.globalize_path("user://voxcpm2/bin/voxcpm2-cli"))
	# nativeLibraryDir via /proc/self/maps (best-effort, no JNI plugin needed)
	var nld := _android_native_lib_dir()
	if nld != "":
		for nm in ANDROID_BIN_NAMES:
			candidates.append(nld.path_join(nm))
	# common fallbacks
	for base in ["/data/app", "/data/data"]:
		# cannot walk reliably without DirAccess; try known package paths
		pass
	var pkg := _android_package_name()
	if pkg != "":
		for pat in [
			"/data/data/%s/lib" % pkg,
			"/data/data/%s/code_cache/lib" % pkg,
		]:
			for nm in ANDROID_BIN_NAMES:
				candidates.append(pat.path_join(nm))
	for c in candidates:
		if c != "" and FileAccess.file_exists(c):
			return c
	return ""

func _android_package_name() -> String:
	# ProjectSettings has package/unique_name in export; at runtime on Android
	# the app id is the package. Use OS.get_unique_id? not. Read /proc/self/cmdline.
	var f := FileAccess.open("/proc/self/cmdline", FileAccess.READ)
	if f == null:
		return "com.nemrutagbina.newtonsplayground"
	var b := f.get_buffer(256)
	f.close()
	var s2 := ""
	for i in b.size():
		if b[i] == 0:
			break
		s2 += char(b[i])
	s2 = s2.strip_edges()
	return s2 if s2 != "" else "com.nemrutagbina.newtonsplayground"

func _android_native_lib_dir() -> String:
	var f := FileAccess.open("/proc/self/maps", FileAccess.READ)
	if f == null:
		return ""
	var txt := f.get_as_text()
	f.close()
	# look for libvoxcpm2_cli.so or libgodot_android.so path
	for line in txt.split("\n"):
		for needle in ["libvoxcpm2_cli.so", "libgodot_android.so", "libgodot.so"]:
			var idx := line.find(needle)
			if idx >= 0:
				# path is last whitespace-separated token
				var parts := line.strip_edges().split(" ")
				var path := parts[parts.size() - 1].strip_edges()
				if path.begins_with("/") and path.find(needle) >= 0:
					return path.get_base_dir()
	return ""


func _model_dir() -> String:
	if _is_android():
		return ProjectSettings.globalize_path(ANDROID_MODEL_DIR)
	# desktop: res:// directory
	return ProjectSettings.globalize_path("res://tools/tts_research/filipino_neural_eval/models/candidate_c_voxcpm2")

func _model_path(name: String) -> String:
	if _is_android():
		return ProjectSettings.globalize_path(ANDROID_MODEL_DIR).path_join(name)
	# desktop canonical res://
	var m := {
		"voice-language.gguf": LANG_GGUF,
		"voice-acoustic.gguf": ACOUSTIC_GGUF,
		"voice-reference.wav": REFERENCE_WAV,
	}
	return ProjectSettings.globalize_path(str(m.get(name, "")))

func _android_model_status() -> Dictionary:
	var dir := ProjectSettings.globalize_path(ANDROID_MODEL_DIR)
	var missing: Array = []
	var bad: Array = []
	var present: Array = []
	for fn in ANDROID_MODEL_FILES.keys():
		var p := dir.path_join(str(fn))
		if not FileAccess.file_exists(p):
			missing.append(fn)
			continue
		var sz := _file_len(p)
		var want := int(ANDROID_MODEL_FILES[fn])
		# Exact byte count is the offline integrity gate (hashing ~2 GB on a
		# phone would take minutes); the importer also checks the file header.
		if sz != want:
			bad.append({"file": fn, "size": sz, "want": want})
		else:
			present.append(fn)
	var ok := missing.is_empty() and bad.is_empty() and present.size() == ANDROID_MODEL_FILES.size()
	return {"ok": ok, "dir": dir, "missing": missing, "bad": bad, "present": present}

func files_present() -> bool:
	if _is_android():
		return bool(_android_model_status().get("ok", false))
	return FileAccess.file_exists(LANG_GGUF) \
		and FileAccess.file_exists(ACOUSTIC_GGUF) \
		and FileAccess.file_exists(REFERENCE_WAV)


# ---------------------------------------------------------------------------
# Public: generate one utterance -> WAV path, or "" on failure/fallback.
# ---------------------------------------------------------------------------

func generate(text: String) -> String:
	if not available() or not files_present():
		_set_persistent_failure("runtime unavailable or model files missing")
		return ""
	var body := text.strip_edges()
	if body.is_empty():
		return ""
	_mutex.lock()
	var result := _generate_locked(body)
	_mutex.unlock()
	return result


func _generate_locked(text: String) -> String:
	_last_error = ""
	# Try persistent. A single failed request does NOT permanently disable it.
	if not _persistent_unusable:
		var out := _generate_persistent(text)
		if out != "":
			_requests_served += 1
			return out
		# Persistent request failed. Keep a still-alive ready server for next
		# time; only tear down if the process is actually gone/unusable.
		if not _server_process_alive() or not _server_ready:
			_shutdown_server_locked()
		# NOTE: no permanent disable here. Fall through to one-shot for THIS call.
	# One-shot fallback for THIS call (existing behavior preserved).
	return _generate_oneshot(text)


# ---------------------------------------------------------------------------
# Persistent (--stdin) server
# ---------------------------------------------------------------------------

func _generate_persistent(text: String) -> String:
	if not _ensure_server_locked():
		return ""
	var out := _output_path()
	var resp_path := out + ".json"
	if FileAccess.file_exists(resp_path):
		DirAccess.remove_absolute(resp_path)
	var req := JSON.stringify({
		"text": text,
		"output": ProjectSettings.globalize_path(out),
		"reference": _model_path("voice-reference.wav"),
		"response_path": ProjectSettings.globalize_path(resp_path)
		# NOTE Phase 2: no "stream_chunks". Streaming is NOT integrated yet.
	})
	if not _write_line_locked(req):
		_set_persistent_failure("stdin write failed / stream not open")
		_shutdown_server_locked()
		return ""

	var deadline := Time.get_ticks_msec() + REQUEST_TIMEOUT_MSEC
	var req_start := Time.get_ticks_msec()
	# Partial-write detection: require stable content across two reads.
	var pending_resp := ""
	var pending_len := -1
	var pending_since := -1

	while Time.get_ticks_msec() < deadline:
		# Unexpected process exit / EOF.
		if not _server_process_alive():
			_set_persistent_failure("CLI exited during request (pid=%d)" % _server_pid)
			_shutdown_server_locked()
			return ""
		var io_err := _get_io_error()
		if io_err != "":
			_set_persistent_failure("pipe io error: %s" % io_err)
			_shutdown_server_locked()
			return ""
		if _is_stdout_eof() and not FileAccess.file_exists(resp_path):
			_set_persistent_failure("unexpected stdout EOF before completion")
			_shutdown_server_locked()
			return ""

		# CLI-emitted `error` event (protocol) OR response-file `error`.
		var cli_err: Variant = _take_event("error")
		if cli_err != null:
			_set_persistent_failure("CLI error event: %s" % str(cli_err.get("error", "")))
			return ""                 # request-level; server may stay alive
		if FileAccess.file_exists(resp_path):
			var content := _read_file_safe(resp_path)
			if content != "":
				var parsed: Variant = null
				var _j := JSON.new()
				if _j.parse(content) == OK:
					parsed = _j.data
				if typeof(parsed) == TYPE_DICTIONARY and str(parsed.get("event", "")) != "":
					var ev := str(parsed.get("event", ""))
					if ev == "done":
						# partial-write: stable size window + output present + output stable
						var now := Time.get_ticks_msec()
						if content == pending_resp and content.length() == pending_len \
								and pending_since >= 0 and (now - pending_since) >= RESP_STABLE_MSEC:
							var p := str(parsed.get("output", ProjectSettings.globalize_path(out)))
							if _wav_output_ready(p) or _wav_output_ready(out):
								var chosen := p if _wav_output_ready(p) else out
								_last_request_msec = now - req_start
								_take_event("done")   # consume CLI `done`, avoid stale
								return chosen
							# output not fully written yet; keep waiting
						else:
							pending_resp = content
							pending_len = content.length()
							pending_since = now
					elif ev == "error":
						_set_persistent_failure("response-file error: %s" % str(parsed.get("error", "")))
						return ""     # request-level
				else:
					# Malformed / incomplete response-file JSON: record, keep polling.
					_note_malformed("response-file", content)
		OS.delay_msec(POLL_MSEC)

	_set_persistent_failure("request timeout after %d ms" % REQUEST_TIMEOUT_MSEC)
	_shutdown_server_locked()
	return ""


# PHASE 4 (additive; non-streaming _generate_persistent untouched): streaming.
func generate_streaming(text: String, on_chunk: Callable) -> String:
	if not available() or not files_present():
		return ""
	var body := text.strip_edges()
	if body.is_empty():
		return ""
	_mutex.lock()
	var result := _generate_persistent_streaming_locked(body, on_chunk)
	if result == "":
		# non-streaming persistent fallback; do NOT duplicate streaming output.
		result = _generate_persistent(body)
	_mutex.unlock()
	return result


func _generate_persistent_streaming_locked(text: String, on_chunk: Callable) -> String:
	if not _ensure_server_locked():
		return ""
	var out := _output_path()
	var resp_path := out + ".json"
	if FileAccess.file_exists(resp_path):
		DirAccess.remove_absolute(resp_path)
	var req := JSON.stringify({
		"text": text,
		"output": ProjectSettings.globalize_path(out),
		"reference": _model_path("voice-reference.wav"),
		"response_path": ProjectSettings.globalize_path(resp_path),
		"stream_chunks": true
	})
	if not _write_line_locked(req):
		_set_persistent_failure("stdin write failed / stream not open (streaming)")
		_shutdown_server_locked()
		return ""
	var deadline := Time.get_ticks_msec() + REQUEST_TIMEOUT_MSEC
	var idx := 0
	var stream_final := false
	while Time.get_ticks_msec() < deadline:
		if not _server_process_alive():
			_set_persistent_failure("CLI exited during streaming request (pid=%d)" % _server_pid)
			_shutdown_server_locked()
			return ""
		var io_err := _get_io_error()
		if io_err != "":
			_set_persistent_failure("pipe io error (streaming): %s" % io_err)
			_shutdown_server_locked()
			return ""
		var cli_err: Variant = _take_event("error")
		if cli_err != null:
			_set_persistent_failure("CLI error event (streaming): %s" % str(cli_err.get("error", "")))
			return ""  # caller falls back; no duplicate playback
		# Drain ALL queued chunk events in order; never drop valid ones.
		while true:
			var c: Variant = _take_event("chunk")
			if c == null:
				break
			if not _emit_chunk(c, idx, on_chunk):
				_note_malformed("chunk", JSON.stringify(c))
			else:
				if bool(c.get("final", false)):
					stream_final = true
				idx += 1
		# Completion: response-file `done` (authoritative) OR CLI `done`.
		if FileAccess.file_exists(resp_path):
			var content := _read_file_safe(resp_path)
			if content != "":
				var parsed: Variant = null
				var _j := JSON.new()
				if _j.parse(content) == OK:
					parsed = _j.data
				if typeof(parsed) == TYPE_DICTIONARY and str(parsed.get("event", "")) == "done":
					var p := str(parsed.get("output", ProjectSettings.globalize_path(out)))
					if _wav_output_ready(p) or _wav_output_ready(out):
						# final drain of any trailing chunk(s) then `done`.
						while true:
							var c2: Variant = _take_event("chunk")
							if c2 == null:
								break
							if _emit_chunk(c2, idx, on_chunk):
								if bool(c2.get("final", false)):
									stream_final = true
								idx += 1
						_take_event("done")
						var chosen := p if _wav_output_ready(p) else out
						return chosen
		OS.delay_msec(POLL_MSEC)
	_set_persistent_failure("streaming request timeout after %d ms" % REQUEST_TIMEOUT_MSEC)
	_shutdown_server_locked()
	return ""


func _emit_chunk(c: Variant, idx: int, on_chunk: Callable) -> bool:
	var b64 := str(c.get("pcm16_b64", ""))
	var ns := int(c.get("samples", -1))
	var sr := int(c.get("sample_rate", 48000))
	var raw := _decode_pcm16_b64(b64)
	# Malformed chunk safety: require valid base64 + even + len==samples*2 + sr>0.
	if raw.size() == 0 or (raw.size() % 2) != 0:
		return false
	if ns >= 0 and raw.size() != ns * 2:
		return false
	if sr <= 0:
		return false
	if on_chunk.is_valid():
		on_chunk.call(raw, raw.size() / 2, sr, bool(c.get("final", false)), idx)
	return true


func _decode_pcm16_b64(b64: String) -> PackedByteArray:
	var s := b64.strip_edges()
	if s.is_empty():
		return PackedByteArray()
	var raw := Marshalls.base64_to_raw(s)
	if raw == null:
		return PackedByteArray()
	return raw


func _ensure_server_locked() -> bool:
	if _server_ready and _server_process_alive():
		return true
	_shutdown_server_locked()
	_ensure_path()
	# PHASE 5: no Windows CLI on Android; require Android native; safe fallback.
	if _is_android() and not _android_native_available():
		_persistent_unusable = true
		_set_persistent_failure("Android: VoxCPM2 native runtime unavailable; not silent English; fallback")
		_shutdown_server_locked()
		return false
	if _bin.is_empty():
		_persistent_unusable = true
		_set_persistent_failure("voxcpm2-cli binary not found")
		return false
	if not files_present():
		_persistent_unusable = true
		var st := _android_model_status() if _is_android() else {}
		_set_persistent_failure("VoxCPM2 model missing/corrupt: %s" % str(st.get("missing", st.get("bad", "missing"))))
		return false
	var args: Array = ["--cpu", "--stdin", "-r", _model_path("voice-reference.wav"),
		_model_path("voice-language.gguf"), _model_path("voice-acoustic.gguf")]
	var pipe = OS.execute_with_pipe(_bin, args, false)
	if typeof(pipe) != TYPE_DICTIONARY or not pipe.has("pid"):
		_set_persistent_failure("OS.execute_with_pipe failed")
		return false
	_server_pid = int(pipe.get("pid", -1))
	_server_stdio = pipe.get("stdio", null)
	_server_stderr = pipe.get("stderr", null)
	_reset_pipe_state()
	_shutting_down = false
	if _server_pid <= 0 or _server_stdio == null or not _server_process_alive():
		_set_persistent_failure("CLI did not start (pid=%d)" % _server_pid)
		_shutdown_server_locked()
		return false
	# Drain BOTH pipes concurrently; keep stdout protocol-only.
	_start_drain_pipe(_server_stderr, true)
	_start_drain_pipe(_server_stdio, false)

	# Explicit initialization timeout + `ready` handshake.
	var init_start := Time.get_ticks_msec()
	var init_deadline := init_start + SERVER_INIT_TIMEOUT_MSEC
	while Time.get_ticks_msec() < init_deadline:
		# Protocol first: a queued `ready`/`error` wins over EOF ordering.
		var err: Variant = _take_event("error")
		if err != null:
			_set_persistent_failure("CLI `error` during init: %s" % str(err.get("error", "")))
			_shutdown_server_locked()
			return false
		var ready: Variant = _take_event("ready")
		if ready != null:
			_server_ready = true
			_server_init_msec = Time.get_ticks_msec() - init_start
			_persistent_unusable = false
			print("VoxCPM2Runtime: persistent server ready (pid %d, init %d ms)" % [_server_pid, _server_init_msec])
			return true
		# Unexpected EOF / process exit are fatal only if no protocol arrived
		# and the process is actually gone.
		if not _server_process_alive():
			_set_persistent_failure("CLI exited during init (pid=%d)" % _server_pid)
			_shutdown_server_locked()
			return false
		if _is_stdout_eof() and not _server_process_alive():
			_set_persistent_failure("unexpected stdout EOF during init")
			_shutdown_server_locked()
			return false
		var io_err := _get_io_error()
		if io_err != "":
			_set_persistent_failure("pipe io error during init: %s" % io_err)
			_shutdown_server_locked()
			return false
		OS.delay_msec(POLL_MSEC)
	_set_persistent_failure("init timeout after %d ms" % SERVER_INIT_TIMEOUT_MSEC)
	_shutdown_server_locked()
	return false


func _write_line_locked(line: String) -> bool:
	_stdin_mutex.lock()
	var ok := false
	if _server_stdio != null and _server_stdio.is_open():
		_server_stdio.store_line(line)
		_server_stdio.flush()
		var err := _server_stdio.get_error()
		ok = (err == OK or err == ERR_BUSY)
		if not ok:
			_set_io_error("stdin write error %d" % err)
	_stdin_mutex.unlock()
	return ok


# ---------------------------------------------------------------------------
# One-shot fallback (no pipes; cannot pipe-block)
# ---------------------------------------------------------------------------

func _generate_oneshot(text: String) -> String:
	_ensure_path()
	var out := _output_path()
	var args := _args_for(text, out)
	var pid := OS.create_process(_bin, args)
	if pid <= 0:
		_set_persistent_failure("failed to start one-shot CLI")
		print("VoxCPM2Runtime: failed to start CLI process")
		return ""
	var deadline := Time.get_ticks_msec() + ONE_SHOT_TIMEOUT_MSEC
	while Time.get_ticks_msec() < deadline:
		if not OS.is_process_running(pid):
			break
		OS.delay_msec(POLL_MSEC)
	if OS.is_process_running(pid):
		print("VoxCPM2Runtime: CLI timeout, killing pid %s" % pid)
		OS.kill(pid)
		return ""
	# Partial-write detection: present + non-trivial + stable + valid WAV.
	if not _wav_output_ready(out):
		var sz := _file_len(out)
		OS.delay_msec(POLL_MSEC)
		if not _wav_output_ready(out) or _file_len(out) != sz:
			print("VoxCPM2Runtime: CLI run failed (no/incomplete output)")
			return ""
	return out


func _args_for(text: String, out: String) -> Array:
	return ["--cpu", "-t", text, "-o", out, "--reference", _model_path("voice-reference.wav"),
		_model_path("voice-language.gguf"), _model_path("voice-acoustic.gguf")]


# ---------------------------------------------------------------------------
# Path / env
# ---------------------------------------------------------------------------

func _output_path() -> String:
	if _out_dir.is_empty():
		_out_dir = OS.get_user_data_dir().path_join("voxcpm2")
		DirAccess.make_dir_recursive_absolute(_out_dir)
	_seq += 1
	return _out_dir.path_join("out_%d.wav" % _seq)


func _ensure_path() -> void:
	if _is_android():
		# Ensure nativeLibraryDir is on LD_LIBRARY_PATH for libomp.so
		var nld := _android_native_lib_dir()
		if nld == "":
			var b := _find_android_binary()
			if b != "":
				nld = b.get_base_dir()
		if nld != "":
			var ld := OS.get_environment("LD_LIBRARY_PATH")
			if not ld.contains(nld):
				OS.set_environment("LD_LIBRARY_PATH", nld + (":" + ld if ld != "" else ""))
		return
	var cur := OS.get_environment("PATH")
	var tb := "Z:/llama.cpp-omni/toolchain/mingw64/bin"
	if tb != "" and not cur.to_lower().contains(tb.to_lower().replace("\\", "/")):
		OS.set_environment("PATH", tb.replace("/", "\\") + ";" + cur)


# ---------------------------------------------------------------------------
# Output validation (partial-write detection)
# ---------------------------------------------------------------------------

func _wav_output_ready(path: String) -> bool:
	if path == "" or not FileAccess.file_exists(path):
		return false
	var len1 := _file_len(path)
	if len1 < 44:                       # WAV header minimum
		return false
	# `RIFF`....`WAVE` sanity without loading the whole file.
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var header := f.get_buffer(12)
	f.close()
	if header.size() < 12:
		return false
	if header.slice(0, 4).get_string_from_ascii() != "RIFF":
		return false
	if header.slice(8, 12).get_string_from_ascii() != "WAVE":
		return false
	OS.delay_msec(1)
	var len2 := _file_len(path)
	return len1 == len2                  # stable size across a tiny window


func _file_len(path: String) -> int:
	if path == "" or not FileAccess.file_exists(path):
		return -1
	# Never load a model file into memory just to measure it: the Android
	# GGUFs are ~1 GB each, so `get_file_as_bytes().size()` would allocate the
	# whole file (and can OOM the app). `get_length()` asks the backend.
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var n := f.get_length()
	f.close()
	return int(n)


func _read_file_safe(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var s := f.get_as_text()
	f.close()
	return s


# ---------------------------------------------------------------------------
# Pipe draining (BOTH stdout + stderr), partial buffering, malformed handling
# ---------------------------------------------------------------------------

func _start_drain_pipe(pipe: FileAccess, is_stderr: bool) -> void:
	if pipe == null:
		return
	var t := Thread.new()
	var ref := [pipe, is_stderr]
	# Reads happen ONLY inside this drain thread so a full pipe buffer can
	# never block the caller. Godot pipe `get_line()` is NON-blocking and
	# returns "" + ERR_BUSY when no data is ready -> poll and CONTINUE; only
	# ERR_FILE_EOF / eof_reached ends the stream. Partial lines are buffered
	# until a complete `\n`-terminated line is available; a trailing partial
	# line at EOF is still processed.
	t.start(func():
		var p: FileAccess = ref[0]
		var err_stream: bool = ref[1]
		while p != null and not _shutting_down:
			var line: String = p.get_line()
			var perr: int = p.get_error()
			if line.is_empty() and (p.eof_reached() or perr == ERR_FILE_EOF):
				break
			if line.is_empty() and perr != OK and perr != ERR_BUSY and perr != ERR_FILE_CANT_READ:
				_set_io_error("%s stream error %d" % ["stderr" if err_stream else "stdout", perr])
				break
			if line.is_empty() and (perr == ERR_BUSY or perr == ERR_FILE_CANT_READ):
				OS.delay_msec(POLL_MSEC)
				continue
			if line.ends_with("\r"):
				line = line.trim_suffix("\r")
			_process_line(line, err_stream)
			if p.eof_reached():
				break
		_io_mutex.lock()
		if err_stream:
			_stderr_eof = true
		else:
			_stdout_eof = true
		_io_mutex.unlock()
	)
	_drain_threads.append(t)


func _find_byte(buf: PackedByteArray, byte_val: int) -> int:
	for i in buf.size():
		if buf[i] == byte_val:
			return i
	return -1


func _process_line(line: String, err_stream: bool) -> void:
	if line.strip_edges().is_empty():
		return
	_io_mutex.lock()
	if err_stream:
		_capture_diagnostic("stderr: %s" % line)
		_io_mutex.unlock()
		return
	# stdout is reserved for protocol JSON.
	_stdout_lines.append(line)
	var j := JSON.new()
	if j.parse(line) == OK:
		var parsed: Variant = j.data
		if typeof(parsed) == TYPE_DICTIONARY and parsed.has("event"):
			_protocol_events.append(parsed)
		else:
			_malformed_count += 1
			_capture_diagnostic("non-protocol stdout JSON: %s" % line)
	else:
		_malformed_count += 1
		_capture_diagnostic("malformed stdout (not protocol JSON): %s" % line)
	_io_mutex.unlock()


func _note_malformed(where: String, content: String) -> void:
	_io_mutex.lock()
	_malformed_count += 1
	_capture_diagnostic("malformed %s JSON: %s" % [where, content.substr(0, 200)])
	_io_mutex.unlock()


func _capture_diagnostic(msg: String) -> void:
	_diagnostic_log.append(msg)
	while _diagnostic_log.size() > MAX_CAPTURED_LOG:
		_diagnostic_log.remove_at(0)


func _take_event(kind: String) -> Variant:
	_io_mutex.lock()
	for i in _protocol_events.size():
		var ev = _protocol_events[i]
		if str(ev.get("event", "")) == kind:
			_protocol_events.remove_at(i)
			_io_mutex.unlock()
			return ev
	_io_mutex.unlock()
	return null


func _is_stdout_eof() -> bool:
	_io_mutex.lock()
	var v := _stdout_eof
	_io_mutex.unlock()
	return v


func _get_io_error() -> String:
	_io_mutex.lock()
	var v := _io_error
	_io_mutex.unlock()
	return v


func _set_io_error(msg: String) -> void:
	_io_mutex.lock()
	_io_error = msg
	_io_mutex.unlock()
	_last_error = msg


func _reset_pipe_state() -> void:
	_io_mutex.lock()
	_stdout_partial = PackedByteArray()
	_stderr_partial = PackedByteArray()
	_stdout_lines.clear()
	_protocol_events.clear()
	_diagnostic_log.clear()
	_stdout_eof = false
	_stderr_eof = false
	_io_error = ""
	_malformed_count = 0
	_io_mutex.unlock()


# ---------------------------------------------------------------------------
# Lifecycle
# ---------------------------------------------------------------------------

func _server_process_alive() -> bool:
	return _server_pid > 0 and OS.is_process_running(_server_pid)


func shutdown() -> void:
	_mutex.lock()
	_shutdown_server_locked()
	_mutex.unlock()


func _shutdown_server_locked() -> void:
	var was_active := _server_pid > 0 or _server_stdio != null or not _drain_threads.is_empty()
	_shutting_down = true
	# 1) Ask nicely. `quit`/`exit` breaks CLI `getline`.
	if _server_pid > 0 and _server_process_alive() and _server_stdio != null and _server_stdio.is_open():
		_stdin_mutex.lock()
		_server_stdio.store_line("{\"cmd\":\"quit\"}")
		_server_stdio.flush()
		_stdin_mutex.unlock()
	# 2) Grace window, then kill ONLY our PID.
	var t := Time.get_ticks_msec() + QUIT_GRACE_MSEC
	while _server_process_alive() and Time.get_ticks_msec() < t:
		OS.delay_msec(10)
	if _server_process_alive():
		OS.kill(_server_pid)
		var t2 := Time.get_ticks_msec() + KILL_GRACE_MSEC
		while _server_process_alive() and Time.get_ticks_msec() < t2:
			OS.delay_msec(10)
	# 3) Stop draining (loop checks _shutting_down), close pipes, then JOIN threads.
	#    Setting _shutting_down first lets readers exit; killing/closing yields EOF.
	var threads := _drain_threads.duplicate()
	_drain_threads.clear()
	if _server_stdio != null and _server_stdio.is_open():
		_server_stdio.close()
	if _server_stderr != null and _server_stderr.is_open():
		_server_stderr.close()
	_server_stdio = null
	_server_stderr = null
	for th in threads:
		if th != null and th.is_started():
			th.wait_to_finish()      # no abandoned worker threads
	# 4) Reset state. A fresh start is always allowed next time.
	_io_mutex.lock()
	_stdout_partial = PackedByteArray()
	_stderr_partial = PackedByteArray()
	_stdout_lines.clear()
	_protocol_events.clear()
	_stdout_eof = false
	_stderr_eof = false
	_io_error = ""
	_io_mutex.unlock()
	_server_pid = -1
	_server_ready = false
	_shutting_down = false
	_restarts += (1 if was_active else 0)


# ---------------------------------------------------------------------------
# Phase-2 diagnostics
# ---------------------------------------------------------------------------

func _set_persistent_failure(msg: String) -> void:
	_last_persistent_failure = msg
	_last_error = msg
	_capture_diagnostic("VoxCPM2Runtime: " + msg)
	print("VoxCPM2Runtime: %s" % msg)


func _note(msg: String) -> void:
	_capture_diagnostic(msg)


func get_persistent_status() -> Dictionary:
	_io_mutex.lock()
	var diag := _diagnostic_log.duplicate()
	var malformed := _malformed_count
	var eof_out := _stdout_eof
	var eof_err := _stderr_eof
	var io_err := _io_error
	var events := _protocol_events.duplicate()
	_io_mutex.unlock()
	return {
		"persistent_unusable": _persistent_unusable,        # was `_server_failed`
		"server_ready": _server_ready,
		"server_pid": _server_pid,
		"server_alive": _server_process_alive(),
		"bin": _bin,
		"last_error": _last_error,
		"last_persistent_failure": _last_persistent_failure, # why persistent did/didn't engage
		"server_init_msec": _server_init_msec,
		"requests_served": _requests_served,
		"restarts": _restarts,
		"last_request_msec": _last_request_msec,
		"stdout_eof": eof_out,
		"stderr_eof": eof_err,
		"io_error": io_err,
		"malformed_count": malformed,
		"protocol_events_pending": events.size(),
		"drain_threads": _drain_threads.size(),
		"diagnostic_log": diag,
	}


# PHASE 5 (additive): Android capability detection. Windows VoxCPM2CLI is NOT
# runnable on Android. Full on-device VoxCPM2 requires a separate Android
# ARM64 native (JNI) VoxCPM2 runtime + ~2.08 GB model; absent -> safe fallback.
func _is_android() -> bool:
	var n: String = OS.get_name().to_lower()
	return n == "android" or OS.has_feature("android")

# Android on-device VoxCPM2 native runtime present?
func _android_native_available() -> bool:
	if not _is_android():
		return false
	var b := _bin if _bin != "" else _find_android_binary()
	return b != "" and FileAccess.file_exists(b)

func android_capability() -> Dictionary:
	var st := _android_model_status() if _is_android() else {"ok": files_present()}
	return {
		"is_android": _is_android(),
		"android_native_available": _android_native_available(),
		"android_binary": _bin,
		"android_model_dir": ProjectSettings.globalize_path(ANDROID_MODEL_DIR) if _is_android() else "",
		"android_model_status": st,
		"windows_cli_on_android": false,
		"model_present": files_present(),
		"model_approx_bytes": 2080000000,
		"persistent_unusable": _persistent_unusable,
		"last_persistent_failure": _last_persistent_failure,
		"fallback": "bundled English preserved; Filipino NOT silently English; explicit unavailable + Filipino fallback; neural disabled when unavailable",
	}


# ---------------------------------------------------------------------------
# PHASE 7 FIX: ordinary-user model import (Android Storage Access Framework)
# ---------------------------------------------------------------------------
#
# Godot 4.7 routes `FileAccess` for `content://` URIs through Android's
# Storage Access Framework, and `FileDialog.use_native_dialog` opens the system
# ACTION_OPEN_DOCUMENT picker. A learner can therefore choose the approved
# files from Downloads/Documents; the app copies each one into app-private
# `user://voxcpm2_models`, checks the exact byte count and the file signature,
# and only then renames it into place. No root, no ADB, no manual copying into
# /data/data.

var _import_mutex := Mutex.new()
var _import_progress: Dictionary = {"active": false, "file": "", "copied": 0, "total": 0}

const IMPORT_CHUNK_BYTES := 4 * 1024 * 1024

func import_progress() -> Dictionary:
	_import_mutex.lock()
	var p := _import_progress.duplicate()
	_import_mutex.unlock()
	return p

func _set_import_progress(active: bool, file: String, copied: int, total: int) -> void:
	_import_mutex.lock()
	_import_progress = {"active": active, "file": file, "copied": copied, "total": total}
	_import_mutex.unlock()

## Copy one selected file (a SAF `content://` URI, or a plain path when the
## in-engine fallback picker is used) into app-private model storage.
## Returns {ok: bool, file, bytes, error}. Call off the main thread: the copy
## of a ~1 GB GGUF must not stall the render loop.
func import_model_file(source: String, target_name: String) -> Dictionary:
	if not _is_android():
		return {"ok": false, "error": "model import is Android-only"}
	if not ANDROID_MODEL_FILES.has(target_name):
		return {"ok": false, "error": "unexpected model file name: %s" % target_name}
	var expected := int(ANDROID_MODEL_FILES[target_name])
	var dir := ProjectSettings.globalize_path(ANDROID_MODEL_DIR)
	if not DirAccess.dir_exists_absolute(dir):
		var mk := DirAccess.make_dir_recursive_absolute(dir)
		if mk != OK and not DirAccess.dir_exists_absolute(dir):
			return {"ok": false, "error": "cannot create %s (err %d)" % [dir, mk]}

	var src := FileAccess.open(source, FileAccess.READ)
	if src == null:
		return {"ok": false, "error": "cannot read selected file (err %d)" % FileAccess.get_open_error()}
	# SAF providers usually report the exact size; when they do, reject a wrong
	# pick before writing a single byte. When they do not, the counted bytes at
	# the end are authoritative.
	var declared := src.get_length()
	if declared > 0 and int(declared) != expected:
		src.close()
		return {"ok": false, "error": "size mismatch: selected %d bytes, expected %d" % [int(declared), expected]}

	var dst_path := dir.path_join(target_name)
	var tmp_path := dst_path + ".part"
	DirAccess.remove_absolute(tmp_path)
	var dst := FileAccess.open(tmp_path, FileAccess.WRITE)
	if dst == null:
		src.close()
		return {"ok": false, "error": "cannot create %s (err %d)" % [tmp_path, FileAccess.get_open_error()]}

	var copied := 0
	var failed := ""
	_set_import_progress(true, target_name, 0, expected)
	while true:
		var buf := src.get_buffer(IMPORT_CHUNK_BYTES)
		if buf.is_empty():
			break
		copied += buf.size()
		if copied > expected:
			failed = "selected file is larger than the expected %d bytes" % expected
			break
		dst.store_buffer(buf)
		_set_import_progress(true, target_name, copied, expected)
		if dst.get_error() != OK:
			failed = "write failed at %d bytes (err %d)" % [copied, dst.get_error()]
			break
	var write_err := dst.get_error()
	dst.flush()
	dst.close()
	src.close()
	_set_import_progress(false, target_name, copied, expected)

	if failed == "" and write_err != OK:
		failed = "write failed (err %d)" % write_err
	if failed == "" and copied != expected:
		failed = "copied %d bytes, expected %d" % [copied, expected]
	if failed == "" and not _looks_like_model(target_name, tmp_path):
		failed = "selected file is not a valid %s" % ("GGUF model" if target_name.ends_with(".gguf") else "WAV reference")
	if failed != "":
		DirAccess.remove_absolute(tmp_path)
		return {"ok": false, "error": failed, "bytes": copied}

	DirAccess.remove_absolute(dst_path)
	var renamed := DirAccess.rename_absolute(tmp_path, dst_path)
	if renamed != OK or not FileAccess.file_exists(dst_path):
		DirAccess.remove_absolute(tmp_path)
		return {"ok": false, "error": "cannot finalize %s (err %d)" % [target_name, renamed]}
	var final_len := _file_len(dst_path)
	if final_len != expected:
		DirAccess.remove_absolute(dst_path)
		return {"ok": false, "error": "final size %d, expected %d" % [final_len, expected]}
	return {"ok": true, "file": target_name, "bytes": copied}

## Cheap header check so a wrong pick (a photo, a renamed text file) is
## rejected before it is treated as a model.
func _looks_like_model(target_name: String, path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var head := f.get_buffer(12)
	f.close()
	if target_name.ends_with(".gguf"):
		return head.size() >= 4 and head.slice(0, 4).get_string_from_ascii() == "GGUF"
	if target_name.ends_with(".wav"):
		return head.size() >= 12 \
			and head.slice(0, 4).get_string_from_ascii() == "RIFF" \
			and head.slice(8, 12).get_string_from_ascii() == "WAVE"
	return false
