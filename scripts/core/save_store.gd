extends Node

## Two-file JSON persistence: progress in `savegame.json`, preferences in
## settings.json.
##
## Writes are coalesced. Every setter marks its file dirty and (re)starts a
## short timer, so a burst of changes - creating a profile touches a dozen
## keys - produces one write instead of a dozen full re-serialisations. The
## pending write is also flushed immediately when the app is about to go
## away, so nothing is lost to a background kill or a hard exit.
##
## ## WHY WRITES ARE NOT DIRECT ANY MORE
##
## `FileAccess.open(path, WRITE)` TRUNCATES the file and then streams the new
## contents into it. A process killed between those two steps - an Android
## low-memory kill, a crash, a power loss - leaves a truncated file on disk.
## The old `_read` then failed `JSON.parse_string`, returned `{}`, and the
## learner lost every completed session, badge and quiz score with no message.
##
## That was tolerable while the save held only game progress. It is not
## tolerable once a durable assessment-attempt queue lives beside it: an
## attempt cannot be re-earned, and losing it is losing a permanent record of
## work.
##
## ## The replacement, in three steps
##
##   1. write the new contents to `<path>.tmp`
##   2. if the current `<path>` parses, copy it to `<path>.bak` (last known good)
##   3. `DirAccess.rename_absolute(tmp, path)` - rename inside one directory
##
## `rename(2)` over an existing file is atomic on the filesystems Android uses
## for app-internal storage, so a reader sees either the old file or the new
## one, never a half-written one. The crash window shrinks from "the whole
## write" to "the rename syscall itself", and even then the `.bak` copy holds
## the previous good state.
##
## On load the order is primary, then backup, and only then empty. Empty is
## the LAST resort, never the first: a truncated file is recovered from its
## backup rather than silently read as a fresh game.

const SAVE_PATH := "user://savegame.json"
const SETTINGS_PATH := "user://settings.json"

## How long to wait after the last change before writing. Long enough to
## swallow a burst of setters, short enough that a crash costs almost nothing.
const FLUSH_DELAY := 0.75

var _cache: Dictionary = {}
var _settings_cache: Dictionary = {}
var _loaded: bool = false
var _isolated: bool = false
var _save_dirty := false
var _settings_dirty := false
var _timer: Timer

## WHICH student's progress this store is holding.
##
## The ORIGINAL student keeps `user://savegame.json` exactly as it has always
## been - that file is never moved or renamed, so an existing learner's
## progress is preserved byte for byte. Every additional student on the same
## phone has their own file beside it (`user://profiles/<id>.savegame.json`),
## chosen by `Profiles` when the active student changes.
##
## `settings.json` is NOT affected: sound, language and text size belong to
## the DEVICE, not to a student.
var _progress_path: String = SAVE_PATH
## The preferences file. Redirected by a verification run so a test cannot
## touch a developer's real settings.
var _settings_path: String = SETTINGS_PATH


## Points the preferences file at another one. Used by the verification
## harness; the app itself never calls it.
func set_settings_path_override(path: String) -> void:
	var wanted: String = path.strip_edges()
	if wanted.is_empty():
		wanted = SETTINGS_PATH
	if wanted == _settings_path:
		return
	flush()
	_settings_path = wanted
	_settings_cache = {}
	_loaded = false
	_ensure_loaded()


## Points the progress file at another student's own file.
##
## The pending write of the outgoing student is flushed FIRST: switching must
## never leave one student's last change unwritten in a file the app is about
## to stop using. The incoming file is then read from disk, so the app shows
## that student's own progress and nobody else's.
func set_progress_path(path: String) -> void:
	var wanted: String = path.strip_edges()
	if wanted.is_empty():
		wanted = SAVE_PATH
	if wanted == _progress_path:
		return
	flush()
	_progress_path = wanted
	# The cache is dropped and the files re-read, so the new path's contents
	# are what the app now sees.
	_cache = {}
	_loaded = false
	_ensure_loaded()


## The progress file this store is currently using.
func progress_path() -> String:
	return _progress_path

## Set when the last write could not be completed. Non-empty means the on-disk
## state is NOT what is in memory, and a diagnostic screen or the harness can
## say so instead of the learner discovering it later as lost work.
var last_write_error: String = ""

## True when the current state was recovered from a backup rather than read
## cleanly from the primary file. Kept for diagnostics: a learner whose save
## was just repaired should be told, not silently patched over.
var recovered_from_backup: bool = false

## Runs this process against memory only: no file is ever read or written.
##
## The harnesses drive the real autoloads and really do move XP, unlock laws and
## mark laws complete. Against a developer's `user://savegame.json` that makes
## the results depend on whatever the last run left behind - a check that
## asserts "earning past a threshold unlocks the next law" silently stops
## asserting anything once every law is already unlocked. Isolation is what
## makes a green run mean the same thing on every machine and every run.
func is_isolated() -> bool:
	return _isolated


func begin_isolated() -> void:
	_isolated = true
	_loaded = true
	_cache = {}
	_settings_cache = {}
	_save_dirty = false
	_settings_dirty = false

func _ready() -> void:
	_ensure_loaded()
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = FLUSH_DELAY
	# Keep the timer ticking even when the tree is paused, otherwise a pause
	# right after a change would strand the write.
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_timer)
	_timer.timeout.connect(_on_flush_timeout)

## Reads both files once, on first touch rather than on `_ready`.
##
## Autoload order is Router, SaveStore, GameState, so `Router._ready()` runs
## BEFORE this node's `_ready()` and any read from there saw an empty cache -
## `Motion.set_enabled(SaveStore.get_setting("animations_enabled", true))`
## silently fell back to the default and the stored preference was ignored for
## the whole session. Loading on first access makes the order irrelevant.
func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_load()
	_load_settings()

func _notification(what: int) -> void:
	# Anything that can end the process without another frame.
	if what == NOTIFICATION_WM_CLOSE_REQUEST \
			or what == NOTIFICATION_APPLICATION_PAUSED \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_EXIT_TREE \
			or what == NOTIFICATION_PREDELETE:
		flush()

## Leaves isolated mode and re-reads the real files.
##
## The dev-tools harness isolates every run, so results are reproducible on any
## machine and a developer's own `user://savegame.json` is never touched by a
## test. Phase 2's persistence tests are the one deliberate exception: they
## exist to prove the ON-DISK path - recoverable saves, atomic replacement,
## history that outlives a relaunch - and none of that can be asserted against
## a store that never touches a file.
##
## A caller that uses this must put the real files back afterwards, which
## `runtime_verify` does; see `_p2_backup_real_files` / `_p2_restore_real_files`.
func end_isolated() -> void:
	_isolated = false
	reload_files()

## Re-reads both files from disk, discarding the in-memory cache.
##
## This is what a cold launch does. Nothing in the app calls it - every write
## goes through the live cache - but a test that has just replaced the file
## underneath the autoload has no other way to prove the on-disk state is what
## the next launch will actually read. Without it, `GameState.load_game()`
## would answer from the cache and a test for "a surviving save file" would be
## testing nothing.
func reload_files() -> void:
	# Reset the recovery flag as well, or a second load can report a recovery
	# that happened during the first one and never did this time.
	recovered_from_backup = false
	# `SaveStore` is a coalescing writer: a setter marks the file dirty and a
	# 0.75 s timer flushes it. Re-reading must not throw those pending changes
	# away.
	#
	# Carrying only the DIRTY FLAGS across - as this did at first - is worse
	# than dropping them: the cache was cleared but the flag survived, so the
	# next `flush()` reported success while writing the RE-READ data and the
	# value the caller had set was silently lost. Preserving the flags without
	# preserving the data they stand for guarantees exactly that.
	#
	# So the pending values themselves are carried across and layered over the
	# freshly read ones: a key that was set but never flushed keeps the value it
	# was set to, and a key the caller never touched takes the on-disk value.
	# Merging rather than replacing also means a test that swapped the file on
	# disk still sees every key it did not write.
	var pending_save: Dictionary = _cache.duplicate() if _save_dirty else {}
	var pending_settings: Dictionary = _settings_cache.duplicate() if _settings_dirty else {}
	var was_dirty_save: bool = _save_dirty
	var was_dirty_settings: bool = _settings_dirty
	_cache = {}
	_settings_cache = {}
	_loaded = false
	_ensure_loaded()
	for k: Variant in pending_save:
		_cache[k] = pending_save[k]
	for k: Variant in pending_settings:
		_settings_cache[k] = pending_settings[k]
	_save_dirty = was_dirty_save
	_settings_dirty = was_dirty_settings

# ---------------------------------------------------------------- disk

func _load() -> void:
	# The label is the FILE's name, not a fixed word: with several students on
	# one phone there are several progress files, and a warning that says
	# "savegame" when it means one student's file is a warning that points at
	# the wrong thing.
	_cache = _read_with_recovery(_progress_path, _progress_path.get_file())

func _load_settings() -> void:
	_settings_cache = _read_with_recovery(_settings_path, "settings")

## Reads a JSON file, preferring it and then its backup, and only then empty.
##
## Returns `{}` only when neither the primary nor the backup holds anything
## usable. In that case - and only then - is a fresh start genuinely the
## answer.
##
## `label` is only used for the diagnostic message; the backup path is the one
## that reports, because an unreadable primary is the only case that reaches it.
func _read_with_recovery(path: String, label: String) -> Dictionary:
	if _isolated:
		return {}
	var primary: Dictionary = _try_read(path)
	if not primary.is_empty():
		return primary
	# The primary is missing, unparseable or not an object. Try the backup
	# BEFORE declaring the save empty.
	var backup: Dictionary = _try_read(path + ".bak")
	if not backup.is_empty():
		recovered_from_backup = true
		push_warning("SaveStore: %s was unreadable, recovered %s from its backup."
			% [label, path.get_file()])
		# NOTE: the primary is deliberately NOT rewritten here.
		#
		# Repairing on read meant a read could WRITE, and it did so before the
		# caller's in-memory cache had been repopulated - so any change the
		# caller was still holding was silently thrown away, and the next
		# `save()` wrote the RESTORED value rather than the new one. A test
		# caught this: a write issued straight after a recovery vanished.
		#
		# The repaired state is written by the next ordinary `save()`, which is
		# the same coalescing path every other write already uses. That costs
		# one extra load-time fall-through in the rare case where the app dies
		# between a recovery and the next change, and it keeps reads pure.
		return backup
	# An empty but VALID file is a legitimate fresh install; `{}` is right.
	return {}

## Parses a file as a JSON object, or returns {} when it is missing, truncated,
## malformed, or not an object at all.
func _try_read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	if text.strip_edges().is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) == TYPE_DICTIONARY:
		return parsed as Dictionary
	push_warning("SaveStore: %s did not parse as a JSON object." % path.get_file())
	return {}

## Writes `data` to `target` with a temporary file and a rename, but takes NO
## backup. This is the single level below `_write_atomic`, used for writing the
## backup itself so that backing up cannot recursively back up its own backup.
##
## A failure returns false, sets `last_write_error`, and leaves whatever was at
## `target` alone.
func _write_plain(target: String, data: Dictionary) -> bool:
	var payload: String = JSON.stringify(data, "  ")
	if payload.is_empty():
		last_write_error = "could not serialise %s" % target.get_file()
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

func _write_atomic(path: String, data: Dictionary) -> bool:
	if _isolated:
		return true
	last_write_error = ""

	# 1. Keep the last known-good contents before touching the real file.
	#    Done first AND validated, so a corrupt primary can never become the
	#    backup, and a failed backup update never damages the existing one.
	#
	#    The backup is written by the PLAIN writer, not by this function: the
	#    first version called `_write_atomic(path + ".bak", ...)` from here,
	#    which recursed - the backup write then backed up the backup to
	#    `.bak.bak`, and so on without end. A test found the wall of
	#    `.bak.bak.bak...` files. Backing up is a single level deep by design.
	if FileAccess.file_exists(path):
		var current: Dictionary = _try_read(path)
		if not current.is_empty():
			if not _write_plain(path + ".bak", current):
				# The previous good backup is still on disk; refusing to
				# continue means we never risk the primary either.
				last_write_error = "backup of %s could not be written, primary left untouched" \
					% path.get_file()
				return false

	# 2. Serialise BEFORE creating the temp file, so a serialisation failure
	# cannot leave a truncated temp file that a later rename would adopt.
	var payload: String = JSON.stringify(data, "  ")
	if payload.is_empty():
		last_write_error = "could not serialise %s" % path.get_file()
		return false

	# 3. Write the temp file in full, then close it. Closing is what makes the
	# bytes visible to a reader, so nothing is renamed before it is complete.
	var tmp := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if tmp == null:
		last_write_error = "could not open %s.tmp for writing" % path.get_file()
		return false
	tmp.store_string(payload)
	tmp.close()

	# 4. Swap it in. `rename` over an existing file is atomic, and both paths
	# are in the same directory so this is a filesystem rename rather than a
	# copy that could itself be interrupted halfway.
	#
	# NOTE: atomicity here relies on the platform's `rename(2)` within one
	# directory. It has NOT been verified on an Android device - see the review
	# report. Desktop testing of interrupted writes is what the suite covers.
	var err: int = DirAccess.rename_absolute(path + ".tmp", path)
	if err != OK:
		last_write_error = "rename failed for %s (error %d)" % [path.get_file(), err]
		# The tmp is worthless now; leaving it would only confuse a later probe.
		DirAccess.remove_absolute(path + ".tmp")
		return false
	return true

# ---------------------------------------------------------------- flushing

func _on_flush_timeout() -> void:
	flush()

## Writes any pending change immediately. Called automatically on quit, pause
## and focus loss, and available for anything that needs the file settled now.
func flush() -> void:
	if _timer != null:
		_timer.stop()
	if _save_dirty:
		# A failed write leaves `_save_dirty` set, so the next flush retries
		# rather than quietly believing the file is already on disk.
		if _write_atomic(_progress_path, _cache):
			_save_dirty = false
	if _settings_dirty:
		if _write_atomic(_settings_path, _settings_cache):
			_settings_dirty = false

func _mark_progress_dirty() -> void:
	_save_dirty = true
	# `_timer` only exists after this node's `_ready()`. A setter called from an
	# earlier-ordered autoload's `_ready()` would dereference null here.
	if _timer != null:
		_timer.start(FLUSH_DELAY)

func _mark_settings_dirty() -> void:
	_settings_dirty = true
	if _timer != null:
		_timer.start(FLUSH_DELAY)

## Forces the progress file to disk, bypassing the coalescing timer.
func save() -> void:
	_save_dirty = true
	flush()

## Forces the settings file to disk, bypassing the coalescing timer.
func save_settings() -> void:
	_settings_dirty = true
	flush()

# ---------------------------------------------------------------- accessors

func get_data(key: String, default):
	_ensure_loaded()
	return _cache.get(key, default)

func set_data(key: String, value) -> void:
	_ensure_loaded()
	_cache[key] = value
	_mark_progress_dirty()

func get_setting(key: String, default):
	_ensure_loaded()
	return _settings_cache.get(key, default)

func set_setting(key: String, value) -> void:
	_ensure_loaded()
	_settings_cache[key] = value
	_mark_settings_dirty()

func has_data(key: String) -> bool:
	_ensure_loaded()
	return _cache.has(key)

func has_setting(key: String) -> bool:
	_ensure_loaded()
	return _settings_cache.has(key)

## Forces every pending write and reports whether both files are on disk.
##
## Used by the attempts store and by anything about to record something that
## must not be lost to a later crash: the caller can tell whether the record
## is durable or still only in memory.
func flush_all() -> bool:
	flush()
	return not _save_dirty and not _settings_dirty