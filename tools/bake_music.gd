extends SceneTree

## Bakes the "Newton's Playground" music beds to `assets/audio/music/*.wav`.
##
##     godot --headless --path <project> --script res://tools/bake_music.gd
##
## Run this after changing anything in `scripts/audio/music_director.gd`. The
## shipped app only ever loads these files; rendering at runtime is a fallback
## for a bed whose file is missing.
##
## It is a build step and takes minutes, not something the game does at startup -
## which is exactly the point. The old four-bar beds rendered in about five
## seconds of GDScript arithmetic on a desktop, and the comment in
## `audio_manager.gd` records what that same arithmetic cost on a mid-range
## Android phone, where it was an ANR-length block. These arrangements are
## several times heavier, so rendering them on-device is not an option at all.
## Baking moves the cost to the developer and leaves the device with a file read.
##
## Every bed is printed with its measured length, peak, RMS and loop-seam step,
## so "seamless" and "the beds are balanced against each other" are checked here
## rather than assumed.

const OUT_DIR := "res://assets/audio/music/"

var _failed: int = 0

func _init() -> void:
	print("=== Baking Newton's Playground music beds ===")
	print("")
	if not DirAccess.dir_exists_absolute(OUT_DIR):
		DirAccess.make_dir_recursive_absolute(OUT_DIR)

	var keys: Array = MusicDirector.FILES.keys()
	var rows: Array = []
	for key in keys:
		rows.append(_bake(str(key)))

	print("")
	print("=== Summary ===")
	print(_row(["bed", "length", "peak", "rms", "seam", "local slew"]))
	print("-".repeat(64))
	var worst_ratio: float = 0.0
	var worst_bed: String = ""
	for r in rows:
		var d: Dictionary = r
		var seam: float = float(d["seam_step"])
		var ref: float = float(d["seam_ref"])
		var ratio: float = seam / maxf(ref, 0.00001)
		if ratio > worst_ratio:
			worst_ratio = ratio
			worst_bed = str(d["key"])
		print(_row([str(d["key"]), "%.2fs" % float(d["seconds"]),
			"%.2f" % float(d["peak_dbfs"]), "%.2f" % float(d["rms_dbfs"]),
			"%.5f" % seam, "%.5f" % ref]))

	print("")
	# The seam is judged against the music's own slew at that point, not against
	# zero. `seam` is the jump from the last sample of the loop to the first;
	# `local slew` is the average jump between adjacent samples nearby. A ratio
	# near 1 means the loop point is no rougher than the music itself, which is
	# the best that a non-band-limited signal can do. Above ~4 the wrap would be
	# a click.
	var seam_ok: bool = worst_ratio <= 4.0
	print("worst seam / local slew: %.2fx  (%s)  -> %s" % [worst_ratio, worst_bed,
		"seamless" if seam_ok else "AUDIBLE CLICK, investigate"])
	if not seam_ok:
		_failed += 1

	# Relative loudness. The beds are background audio and play under narration,
	# so none of them should jump out. 6 dB of spread across the whole soundtrack
	# is a lot; 3 dB is a deliberate difference you can hear as character.
	#
	# Seeded from the first bed rather than from a sentinel: `minf` against a
	# -120 dBFS starting value never moves, which is how the first run reported a
	# 96 dB spread that was entirely an artefact of this loop.
	var lo: float = 999.0
	var hi: float = -999.0
	for r in rows:
		var d: Dictionary = r
		lo = minf(lo, float(d["rms_dbfs"]))
		hi = maxf(hi, float(d["rms_dbfs"]))
	var spread: float = hi - lo
	print("RMS spread across beds: %.2f dB (%.2f .. %.2f)" % [spread, lo, hi])
	if spread > 6.0:
		print("  WARNING: one bed will jump out. Adjust PEAKS[].trim.")
		_failed += 1

	# Ceiling. A bed that peaks at 0 dBFS is clipping the format and has no
	# headroom left for the bus or the player's own attenuation.
	var hottest: float = -120.0
	for r in rows:
		var d: Dictionary = r
		hottest = maxf(hottest, float(d["peak_dbfs"]))
	print("hottest peak: %.2f dBFS" % hottest)
	if hottest > -1.0:
		print("  WARNING: a bed is at or past full scale.")
		_failed += 1

	print("")
	if _failed == 0:
		print("BAKE_RESULT ok")
		quit(0)
	else:
		print("BAKE_RESULT problems=%d" % _failed)
		quit(1)

func _bake(key: String) -> Dictionary:
	print("[%s] rendering..." % key)
	var t0: int = Time.get_ticks_msec()

	# `measure()` reads the baked file, so bake first, then measure, rather than
	# reporting numbers for a buffer that never touched disk.
	var path: String = OUT_DIR + str(MusicDirector.FILES[key])
	var wav: AudioStreamWAV = MusicDirector.render_bed(key)
	if wav == null:
		print("  [%s] FAILED to render" % key)
		_failed += 1
		return {"key": key, "seconds": 0.0, "peak_dbfs": 0.0, "rms_dbfs": 0.0,
			"seam_step": 1.0}
	var ms: int = Time.get_ticks_msec() - t0

	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		print("  [%s] could not open %s for writing: %s" % [key, path,
			error_string(FileAccess.get_open_error())])
		_failed += 1
		return {"key": key, "seconds": 0.0, "peak_dbfs": 0.0, "rms_dbfs": 0.0,
			"seam_step": 1.0}
	f.store_buffer(_wav_bytes(wav))
	f.close()

	# Re-import so the file is usable as a resource in the very next run. The
	# loop points are set here rather than left to the importer's "detect" mode,
	# because the importer cannot know these files are meant to loop.
	print("  [%s] rendered in %d ms, %d KB" % [key, ms, wav.data.size() / 1024])
	var parts: Array = []
	for t in MusicDirector.last_timings:
		var row: Array = t
		parts.append("%s %dms" % [str(row[0]), int(row[1])])
	print("    layers: " + ", ".join(parts))

	# Measure what was written to disk, not the in-memory buffer: the import
	# step will QOA-compress these, so the shipped artifact is the file, and
	# measuring the same thing the tests measure keeps one source of truth.
	var m: Dictionary = MusicDirector.measure_file(key)
	if m.is_empty():
		# The file was just written, so this only fires if the container is
		# malformed - in which case every number below would be meaningless.
		push_error("bake_music: could not read back %s" % path)
		_failed += 1
		return {"key": key, "seconds": 0.0, "peak_dbfs": 0.0, "rms_dbfs": 0.0,
			"seam_step": 1.0, "seam_ref": 1.0}
	m["key"] = key
	return m

## Minimal RIFF/WAVE container for 16-bit mono PCM.
##
## Built with `encode_u16`/`encode_u32`/`encode_data` and one bulk
## `append_array`, rather than byte-at-a-time pointer arithmetic. The first
## version of this hand-rolled the header through helpers that both advanced an
## offset AND returned the advanced value, so every field landed four bytes past
## where it belonged: the file was 44 zero bytes followed by raw PCM, and Godot
## reported "Not a WAV file. File should start with 'RIFF', but found ''".
##
## Loop points are NOT written here. They live in the `.import` files as
## `edit/loop_mode=2`, which is the only place the importer actually honours -
## a `smpl` chunk with zero loops would be read as "this file does not loop",
## which is the opposite of what is wanted.
static func _wav_bytes(wav: AudioStreamWAV) -> PackedByteArray:
	var data: PackedByteArray = wav.data
	var body: int = data.size()
	var out := PackedByteArray()
	out.append_array("RIFF".to_ascii_buffer())
	out.append_array(_u32(36 + body))
	out.append_array("WAVE".to_ascii_buffer())
	out.append_array("fmt ".to_ascii_buffer())
	out.append_array(_u32(16))            # fmt chunk size, PCM only
	out.append_array(_u16(1))             # format: PCM
	out.append_array(_u16(1))             # channels: mono
	out.append_array(_u32(wav.mix_rate))
	out.append_array(_u32(wav.mix_rate * 2))  # byte rate
	out.append_array(_u16(2))             # block align
	out.append_array(_u16(16))            # bits per sample
	out.append_array("data".to_ascii_buffer())
	out.append_array(_u32(body))
	out.append_array(data)

	# Refuse to write a malformed container. The header being wrong is
	# invisible here - the bake reports success and the symptom appears later as
	# "Not a WAV file" during import, with the real fault hundreds of lines away
	# in this function. Cheap to check, and it names the actual problem.
	var expected: int = 44 + body
	if out.size() != expected:
		push_error("bake_music: header is %d bytes, expected %d" % [out.size(), expected])
		return PackedByteArray()
	if out.slice(0, 4).get_string_from_ascii() != "RIFF":
		push_error("bake_music: container does not start with RIFF")
		return PackedByteArray()
	return out

static func _u16(v: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(2)
	b.encode_u16(0, v)
	return b

static func _u32(v: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(4)
	b.encode_u32(0, v)
	return b

## A padded table row.
##
## Hand-padded rather than `"%-9s"`: GDScript's `%` operator has no
## left-justify flag, and `print("%-9s", "menu")` emits the format string
## verbatim rather than a padded cell.
static func _row(cells: Array) -> String:
	var widths: Array = [10, 9, 9, 9, 11, 12]
	var out: String = ""
	for i in cells.size():
		var w: int = int(widths[i]) if i < widths.size() else 10
		var s: String = str(cells[i])
		while s.length() < w:
			s += " "
		out += s + " "
	return out.rstrip(" ")


