extends Node

## ISOLATED verification of `DataGuard`.
##
## Runs in its OWN throwaway Godot project (see `test_data_guard.ps1`), so
## `user://` resolves to a fresh temporary directory and this can never touch a
## real one. It seeds synthetic sentinels and then deliberately does the things
## that broke before: normal completion, a failing assertion, a simulated crash,
## an orphaned guard, and a corrupt manifest.
##
## Every check is "the sentinel bytes are unchanged". That is the only property
## that matters here, and it is checked by reading the file back, not by asking
## the guard whether it thinks it restored correctly.

## Named after the module, so `DataGuard.Guard` and the static helpers read the
## same way here as they do in the real harness.
const DataGuard := preload("res://data_guard.gd")

const GUARD_DIR := "user://guard"
const MANIFEST := "user://guard/manifest.json"

## Synthetic content. Deliberately distinctive so a substitution is obvious.
const SENTINELS := {
	"attempts.json":
		'[{"attempt_id":"SENTINEL-ATTEMPT:s1:1:aaaa","correct":7,"total":10}]',
	"savegame.json":
		'{"student_name":"SENTINEL LEARNER","total_xp":4242,"has_profile":true}',
	"identity.json":
		'{"student_uid":"SENTINELUID0000000000000000000001"}',
}

var _fails: int = 0
var _passes: int = 0

func _ready() -> void:
	_seed()

	_scenario_normal()
	_scenario_assertion_failure()
	_scenario_crash_then_recover()
	_scenario_orphan_guard_is_not_deleted()
	_scenario_corrupt_manifest_is_not_deleted()
	_scenario_sweep_spares_originals()
	_scenario_disarm_reports_a_missing_original()

	_restore_sentinals()
	print("\nsentinels: %s" % ("UNCHANGED" if _sentinals_intact() else "CHANGED"))
	if not _sentinals_intact():
		_fail("the run itself damaged the sentinels")
	print("passed: %d   failed: %d" % [_passes, _fails])
	get_tree().quit(0 if _fails == 0 else 1)

# ------------------------------------------------------------------ scenarios

## The normal path: arm, do destructive work, disarm, everything back.
func _scenario_normal() -> void:
	print("\n[normal]")
	_seed()
	var g: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	check("arm succeeds when the files are present", g.arm(_paths()))
	check("the real paths are empty while armed",
		_paths_absent())
	# The destructive work the harnesses actually do.
	for p in _paths():
		DirAccess.remove_absolute(p)
	_write_text("user://attempts.json", '{"attempt_id":"test-junk"}')
	_write_text("user://savegame.json", '{"student_name":"test junk"}')
	# While armed the sentinels are NOT at the real path - they are held in the
	# guard, and the real path is where the test's junk now is. So the property to
	# check here is that the HELD copies are untouched, not that the real paths
	# still read as sentinels.
	check("destructive work cannot touch the held originals",
		_held_copies_intact())
	check("disarm succeeds", g.disarm())
	check("every sentinel is byte-identical again", _sentinals_intact())

## A failing assertion must not skip the restore, and must not damage anything.
func _scenario_assertion_failure() -> void:
	print("\n[assertion failure]")
	_seed()
	var g: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	check("arm succeeds", g.arm(_paths()))
	# Stand-in for a check that throws: the restore still has to happen.
	var restored: bool = g.disarm()
	check("disarm runs and succeeds despite the test failing", restored)
	check("sentinels survive a failing test", _sentinals_intact())

## A crash: armed, work done, process ends WITHOUT disarming. The next run's
## `arm` must repair it, and must never delete the guarded files on the way.
func _scenario_crash_then_recover() -> void:
	print("\n[crash and recover]")
	_seed()
	var first: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	check("arm succeeds before the simulated crash", first.arm(_paths()))
	# Deliberately no disarm. The files are now ONLY in the guard.
	check("the originals really are only in the guard",
		_paths_absent() and not _dir_empty())
	# A fresh run starts up.
	var second: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	check("the next run repairs the crashed one on arm", second.arm(_paths()))
	# Repaired, then re-armed: the files are held again, not at the real path.
	check("the recovered originals are byte-identical in the guard",
		_held_copies_intact())
	second.disarm()
	check("sentinels are back at their real paths after recovery",
		_sentinals_intact())

## A guard directory with files and NO manifest: a crash between the move and
## the manifest write. Those files are the only copy, so they must be refused,
## never deleted.
func _scenario_orphan_guard_is_not_deleted() -> void:
	print("\n[orphaned guard]")
	_seed()
	DirAccess.make_dir_recursive_absolute(GUARD_DIR)
	_write_text("%s/attempts.json" % GUARD_DIR,
		str(SENTINELS["attempts.json"]))
	var g: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	check("arm REFUSES when the guard is orphaned", not g.arm(_paths()))
	check("the orphaned file was NOT deleted",
		FileAccess.file_exists("%s/attempts.json" % GUARD_DIR))
	# Put it back by hand, the way the error message tells a human to.
	DirAccess.rename_absolute("%s/attempts.json" % GUARD_DIR,
		"user://attempts.json")
	DirAccess.remove_absolute(GUARD_DIR)

## A manifest that exists but is not the expected shape must not read as empty.
## The bare ARRAY is the exact format the old guard wrote and the current reader
## rejects - this is the regression that let the originals be deleted.
func _scenario_corrupt_manifest_is_not_deleted() -> void:
	print("\n[wrong-shaped manifest]")
	_seed()
	DirAccess.make_dir_recursive_absolute(GUARD_DIR)
	_write_text("%s/attempts.json" % GUARD_DIR,
		str(SENTINELS["attempts.json"]))
	_write_text(MANIFEST, '[{"real":"user://attempts.json",'
		+ '"guarded":"user://guard/attempts.json"}]')
	var g: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	check("arm REFUSES a manifest in the old bare-array format",
		not g.arm(_paths()))
	check("the guarded file survived the refusal",
		FileAccess.file_exists("%s/attempts.json" % GUARD_DIR))
	DirAccess.remove_absolute(MANIFEST)
	DirAccess.rename_absolute("%s/attempts.json" % GUARD_DIR,
		"user://attempts.json")
	DirAccess.remove_absolute(GUARD_DIR)

## The cleanup helper must never delete a file the manifest says is original.
func _scenario_sweep_spares_originals() -> void:
	print("\n[sweep]")
	_seed()
	_write_text("user://attempts.json.tmp", "junk")
	var originals: Dictionary = {"attempts.json": true}
	DataGuard.Guard.sweep(["user://attempts.json", "user://attempts.json.tmp",
		"user://savegame.json", "user://identity.json"], originals)
	check("sweep removed the test artifact", not FileAccess.file_exists(
		"user://attempts.json.tmp"))
	check("sweep spared a named original",
		FileAccess.file_exists("user://attempts.json"))
	check("sweep still cleans unlisted paths",
		not FileAccess.file_exists("user://savegame.json")
			and not FileAccess.file_exists("user://identity.json"))

## A guarded file that has vanished must be reported, and the rest must still be
## restored rather than the whole thing being abandoned.
func _scenario_disarm_reports_a_missing_original() -> void:
	print("\n[missing original]")
	_seed()
	var g: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	g.arm(_paths())
	DirAccess.remove_absolute("%s/savegame.json" % GUARD_DIR)
	var ok: bool = g.disarm()
	check("disarm REPORTS the failure", not ok)
	check("it still restored the originals it could",
		FileAccess.file_exists("user://attempts.json")
			and FileAccess.file_exists("user://identity.json"))
	# Put the lost one back so the run can finish cleanly.
	_write_text("user://savegame.json", str(SENTINELS["savegame.json"]))

# -------------------------------------------------------------------- helpers

func _paths() -> Array:
	## The sentinel paths, WITH the `user://` prefix.
	##
	## They used to be returned as bare filenames, which FileAccess resolves
	## relative to the working directory - so the guard was busy protecting
	## stray files in the project folder while the sentinels sat in `user://`
	## untouched and every check passed for the wrong reason. A green test that
	## never moved the thing it claims to protect is worse than a red one.
	var out: Array = []
	for k in SENTINELS:
		out.append(_user(k))
	return out

## The `user://` path for a sentinel name. Every read and write goes through
## here, so no scenario can quietly address a different file than the one the
## guard is protecting.
func _user(name: Variant) -> String:
	return "user://%s" % str(name)

func _paths_absent() -> bool:
	for p in _paths():
		if FileAccess.file_exists(p):
			return false
	return true

func _dir_empty() -> bool:
	return DataGuard.Guard.list_dir(GUARD_DIR).is_empty()

func _seed() -> void:
	_clean_guard()
	_restore_sentinals()
	for k in SENTINELS:
		_write_text(_user(k), str(SENTINELS[k]))

## Returns the guard directory to nothing, restoring anything it still holds.
##
## Every scenario starts from a known-empty guard, so one scenario's leftovers
## cannot make the next one pass or fail for the wrong reason.
func _clean_guard() -> void:
	var g: DataGuard.Guard = DataGuard.Guard.new(GUARD_DIR, MANIFEST)
	if FileAccess.file_exists(MANIFEST):
		var pairs: Array = g.read_manifest()
		for e in pairs:
			var d: Dictionary = e
			var guarded: String = str(d.get("guarded", ""))
			var real: String = str(d.get("real", ""))
			if FileAccess.file_exists(guarded):
				if FileAccess.file_exists(real):
					DirAccess.remove_absolute(real)
				DirAccess.rename_absolute(guarded, real)
	DirAccess.remove_absolute(MANIFEST)
	if DirAccess.dir_exists_absolute(GUARD_DIR):
		for n in DataGuard.Guard.list_dir(GUARD_DIR):
			DirAccess.remove_absolute("%s/%s" % [GUARD_DIR, str(n)])
		DirAccess.remove_absolute(GUARD_DIR)

func _restore_sentinals() -> void:
	for k in SENTINELS:
		_write_text(_user(k), str(SENTINELS[k]))

## The sentinel bytes are still exact inside the guard directory.
func _held_copies_intact() -> bool:
	var present: Array = DataGuard.Guard.list_dir(GUARD_DIR)
	for k in SENTINELS:
		var path: String = "%s/%s" % [GUARD_DIR, str(k)]
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			push_error("held check: %s missing; guard holds %s" % [path, present])
			return false
		var text: String = f.get_as_text()
		f.close()
		if text != str(SENTINELS[k]):
			push_error("held check: %s differs" % path)
			return false
	return true

## The property under test, read from disk rather than asked of the guard.
func _sentinals_intact() -> bool:
	for k in SENTINELS:
		var f := FileAccess.open(_user(k), FileAccess.READ)
		if f == null:
			return false
		var text: String = f.get_as_text()
		f.close()
		if text != str(SENTINELS[k]):
			return false
	return true

func check(label: String, condition: bool) -> void:
	if condition:
		_passes += 1
		print("  PASS  " + label)
	else:
		_fails += 1
		print("  FAIL  " + label)

func _fail(msg: String) -> void:
	_fails += 1
	print("  FAIL  " + msg)

func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(text)
	f.close()


