extends RefCounted

## THE DATA GUARD: the one mechanism that protects a developer's real files.
##
## ## WHAT IT PROTECTS
##
## Any file a test could destroy. The three that matter are the ones a learner's
## (or a developer's) actual work lives in:
##
##   user://attempts.json    append-only assessment history
##   user://savegame.json    progress
##   user://identity.json    the device uid, which orphans history if re-minted
##
## ## THE DESIGN
##
## **Arming MOVES the real files aside** into a guard directory, and writes a
## manifest naming where each one went. The tests then run against an EMPTY
## `user://` and cannot damage anything, because there is nothing there to
## damage. Disarming moves every file back.
##
## Moving rather than copying is deliberate: a copy can be out of step, and a
## test that fails halfway through a copy has produced a second, divergent copy
## of someone's save data. A move is atomic per file and leaves the real path
## empty.
##
## ## WHY THE SCOPE IS THE WHOLE RUN, NOT ONE SECTION
##
## Guarding only part of a run leaves the unguarded part able to delete a file
## the guarded part has just restored - which is precisely the bug that made
## `--runtime-verify` destroy the real `attempts.json` while reporting
## `phase2: the real user files were restored after testing` **PASS**. A guard
## that is armed and disarmed inside one section protects nothing outside that
## section. So the whole harness runs inside one arm.
##
## ## THE FOUR RULES
##
## 1. **Never delete a file the guard is holding.** A guarded file is the ONLY
##    copy. Deleting it is unrecoverable.
## 2. **Never treat an unreadable manifest as "nothing to restore".** An empty
##    list and a failed read look identical, and confusing them silently
##    deletes the originals. A manifest that exists but is not an object is an
##    error, not an empty set.
## 3. **A guard directory with files and no manifest is a stop, not a cleanup.**
##    That is a run that died between moving the files and writing the manifest.
##    Those files are the only copy; the right action is to refuse and say so.
## 4. **A crash is recoverable.** The manifest is written last-but-not-too-late,
##    and `recover()` is called at the start of every run, so a crashed run
##    repairs itself on the next launch.
##
## ## PATH PARAMETERISATION
##
## Every path is passed in and nothing is hard-coded, including the `user://`
## base. That is what lets this be tested in a throwaway directory instead of
## against a real one - which is the only honest way to prove a guard works by
## deliberately breaking it.

## A guard, armed and disarmed. One instance per protected run.
class Guard:
	extends RefCounted

	var guard_dir: String
	var manifest: String
	var _armed: bool = false

	func _init(p_guard_dir: String, p_manifest: String) -> void:
		guard_dir = p_guard_dir
		manifest = p_manifest

	func is_armed() -> bool:
		return _armed

	## Moves `paths` aside and records where they went.
	##
	## Returns false WITHOUT deleting anything if the guard cannot be trusted to
	## put them back. A caller that gets false must not run a single test.
	func arm(paths: Array) -> bool:
		# A previous run may have died holding files. Repair that first, or the
		# state it left would be treated as junk.
		if not _recover_dir():
			push_error("guard: a previous run left an unrecoverable state; refusing to arm")
			return false
		if DirAccess.dir_exists_absolute(guard_dir):
			if not _is_empty_dir(guard_dir):
				# RULE 3. Never tidy up a directory that might hold the only
				# copy of someone's save file.
				push_error("guard: %s still holds files and has no usable manifest. "
					% guard_dir + "They are your originals and have NOT been deleted. "
					+ "Move them back by hand, then re-run.")
				return false
			DirAccess.remove_absolute(guard_dir)

		# The directory has to exist before anything can be renamed into it.
		# Skipping this makes the first rename fail, which reads as a permissions
		# error rather than a missing mkdir.
		if DirAccess.make_dir_recursive_absolute(guard_dir) != OK:
			push_error("guard: could not create %s" % guard_dir)
			return false

		var moved: Array = []
		for path in paths:
			var real: String = str(path)
			if not FileAccess.file_exists(real):
				continue
			var guarded: String = "%s/%s" % [guard_dir, real.get_file()]
			if DirAccess.rename_absolute(real, guarded) != OK:
				# Put back what was already moved, and leave the directory for
				# the caller to inspect. RULE 1 applies here too: the files in it
				# ARE the originals.
				_restore_pairs(moved)
				return false
			moved.append({"real": real, "guarded": guarded})

		# Every moved file must be verifiably present before any test runs. A
		# guard that lost one silently is worse than no guard.
		for m in moved:
			if not FileAccess.file_exists(str((m as Dictionary).get("guarded", ""))):
				_restore_pairs(moved)
				return false

		# The manifest is an OBJECT, not a bare array. Writing a bare array
		# while the reader accepts only objects is the exact confusion that let
		# an earlier version of this guard restore nothing and then delete the
		# originals.
		if not _write_text(manifest, JSON.stringify({"moved": moved}, "  ")):
			_restore_pairs(moved)
			return false
		_armed = true
		return true

	## Puts every guarded file back and removes the guard.
	##
	## Reports every failure rather than stopping at the first, so one
	## unrestorable file does not hide the others.
	func disarm() -> bool:
		var pairs: Array = read_manifest()
		var ok: bool = _restore_pairs(pairs)
		if not ok:
			# RULE 1. A guarded file that could not go home is left in the guard.
			# Removing the directory would destroy the only copy.
			push_error("guard: not everything was restored; %s is left in place"
				% guard_dir)
			return false
		DirAccess.remove_absolute(manifest)
		DirAccess.remove_absolute(guard_dir)
		_armed = false
		return true

	## Restores anything a crashed run left behind. Called before arming.
	func recover() -> bool:
		return _recover_dir()

	## The file names currently held, per the manifest. Empty when the manifest
	## is missing or unusable - and the caller must then delete NOTHING.
	func original_names() -> Dictionary:
		return manifest_names(read_manifest())

	## True when every held file is back at its real path.
	func originals_survived() -> bool:
		var names: Dictionary = original_names()
		if names.is_empty():
			return true
		for entry in read_manifest():
			var d: Dictionary = entry
			if not FileAccess.file_exists(str(d.get("real", ""))):
				push_warning("guard: %s was not restored." % str(d.get("real", "")))
				return false
		return true

	## The manifest's contents, or [] when there is no usable manifest.
	##
	## The manifest is an OBJECT (`{"moved": [...]}`) so it can carry a version
	## later without a format change. A bare array is REFUSED rather than
	## accepted: an earlier version of this guard wrote a bare array while the
	## reader expected an object, so every restore read back "nothing to
	## restore" and then deleted the originals. Silently accepting either shape
	## is how that happened; the shape is now stated and checked.
	func read_manifest() -> Array:
		if not FileAccess.file_exists(manifest):
			return []
		var text: String = _read_text(manifest)
		if text.strip_edges().is_empty():
			return []
		var parsed: Variant = JSON.parse_string(text)
		if not (parsed is Dictionary):
			push_error("guard: %s is not a JSON object; refusing to treat it as "
				% manifest + "'nothing to restore'")
			return []
		var moved: Variant = (parsed as Dictionary).get("moved")
		if not (moved is Array):
			push_error("guard: %s has no 'moved' array; refusing to treat it as "
				% manifest + "'nothing to restore'")
			return []
		var out: Array = []
		for e in (moved as Array):
			if e is Dictionary:
				out.append(e)
		return out

	## The names of the files this manifest says are being held.
	static func manifest_names(pairs: Array) -> Dictionary:
		var names: Dictionary = {}
		for e in pairs:
			var d: Dictionary = e
			var real: String = str(d.get("real", ""))
			if not real.is_empty():
				names[real.get_file()] = true
		return names

	# ------------------------------------------------------------- internals

	## Moves each pair back, removing whatever the tests left at the real path.
	##
	## The real path is removed FIRST because a rename cannot replace an existing
	## file on every platform, and the file sitting there is the test's debris.
	func _restore_pairs(pairs: Array) -> bool:
		var ok: bool = true
		for e in pairs:
			var d: Dictionary = e
			var guarded: String = str(d.get("guarded", ""))
			var real: String = str(d.get("real", ""))
			if guarded.is_empty() or real.is_empty():
				continue
			if not FileAccess.file_exists(guarded):
				push_error("guard: %s is missing from the guard; it is the only "
					% guarded + "copy and has NOT been deleted")
				ok = false
				continue
			if FileAccess.file_exists(real):
				DirAccess.remove_absolute(real)
			if DirAccess.rename_absolute(guarded, real) != OK:
				push_error("guard: could not restore %s" % real)
				ok = false
		return ok

	func _recover_dir() -> bool:
		if not FileAccess.file_exists(manifest):
			# No manifest. A guard directory with anything in it is the
			# unrecoverable case and is handled by `arm`; here it is just empty.
			return true
		var pairs: Array = read_manifest()
		if pairs.is_empty() and not _is_empty_dir(guard_dir):
			push_error("guard: %s has files but its manifest is unreadable; "
				% manifest + "refusing to delete them. They are your originals.")
			return false
		if not _restore_pairs(pairs):
			return false
		# The manifest lives INSIDE the guard directory, so it has to go first:
		# removing a directory that still has a file in it fails, and a leftover
		# manifest is what makes the next `arm` refuse as "orphaned".
		DirAccess.remove_absolute(manifest)
		if DirAccess.dir_exists_absolute(guard_dir):
			DirAccess.remove_absolute(guard_dir)
		return true

	static func _is_empty_dir(path: String) -> bool:
		if not DirAccess.dir_exists_absolute(path):
			return true
		return (list_dir(path)).is_empty()

	## Every file directly inside a directory, by name.
	static func list_dir(path: String) -> Array:
		var out: Array = []
		var dir := DirAccess.open(path)
		if dir == null:
			return out
		dir.list_dir_begin()
		var name: String = dir.get_next()
		# `get_next()` returns a NAME and "" at the end. It is not an index.
		while not name.is_empty():
			if name != "." and name != "..":
				out.append(name)
			name = dir.get_next()
		dir.list_dir_end()
		return out

	static func _write_text(path: String, text: String) -> bool:
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return false
		f.store_string(text)
		f.close()
		return true

	static func _read_text(path: String) -> String:
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			return ""
		var t: String = f.get_as_text()
		f.close()
		return t

	## Deletes `paths` EXCEPT any named in `originals`.
	##
	## The single safe way to clean up after tests. Every "remove the test
	## artifacts" loop must go through here; a loop that deletes a fixed list is
	## exactly how a restored original gets deleted.
	static func sweep(paths: Array, originals: Dictionary) -> void:
		for p in paths:
			var real: String = str(p)
			if originals.has(real.get_file()):
				continue
			if FileAccess.file_exists(real):
				DirAccess.remove_absolute(real)
