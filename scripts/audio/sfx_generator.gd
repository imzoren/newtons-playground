class_name SFXGenerator
extends RefCounted

const SAMPLE_RATE := 22050

static func _make_wav(samples: PackedFloat32Array, vol: float = 0.5, loop: bool = false) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	var data := PackedByteArray()
	for s in samples:
		var v := int(clamp(s * vol, -1.0, 1.0) * 32767.0)
		data.append(v & 0xFF)
		data.append((v >> 8) & 0xFF)
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = samples.size()
	return wav

static func _sine(freq: float, t: float) -> float:
	return sin(TAU * freq * t)

## Wraps a signal to an exact peak, so the mix level is a known quantity
## instead of an accident of how many layers happened to overlap.
##
## This is what makes "audible" testable: the test can assert the peak of
## the finished stream rather than guessing.
static func _make_wav_normalised(samples: PackedFloat32Array, target_peak: float,
		loop: bool) -> AudioStreamWAV:
	var peak: float = 0.0
	for s in samples:
		peak = maxf(peak, absf(s))
	var gain: float = (target_peak / peak) if peak > 0.0001 else 1.0
	return _make_wav(samples, gain, loop)

## Packs a finished arrangement, setting both its ceiling and its loudness.
##
## `peak` is the hard ceiling, `rms_target * trim` the average level the ear
## actually judges, and `trim` the bed's place in the mix.
##
## Fixing peak alone is not enough for background music: a dense kit and a sparse
## pad can share a peak and still differ by several dB of perceived level, and
## the busiest screen should not also be the loudest. So the per-sample gain is a
## straight line in amplitude between two anchors - `rms_target / rms` for the
## quietest samples, `peak / raw_peak` for the loudest - which drives the
## average level to target while making the ceiling exact.
##
## The curve is monotonic in amplitude, so the loudest sample always lands on
## `peak` exactly and nothing can overshoot it. An earlier version capped the
## gain at `trim` instead of scaling the mix down to the ceiling, which left the
## menu bed peaking at 0 dBFS - effectively clipping, and pointless headroom to
## give away when the whole point is that this plays quietly under narration.
static func pack_wav(samples: PackedFloat32Array, peak: float, rms_target: float,
		trim: float, loop: bool) -> AudioStreamWAV:
	var raw_peak: float = 0.0
	var sum: float = 0.0
	for s in samples:
		raw_peak = maxf(raw_peak, absf(s))
		sum += s * s
	if raw_peak <= 0.0001:
		return _make_wav(samples, 1.0, loop)
	var rms: float = sqrt(sum / float(maxi(1, samples.size())))
	var g_lo: float = (maxf(rms_target, 0.0005) * trim) / rms
	var g_hi: float = peak / raw_peak
	var span: float = raw_peak - rms
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		var a: float = absf(samples[i])
		var g: float = g_hi
		if span > 0.0001:
			var frac: float = clampf((a - rms) / span, 0.0, 1.0)
			g = lerpf(g_lo, g_hi, frac)
		var v: int = int(clampf(samples[i] * g, -1.0, 1.0) * 32767.0)
		data[i * 2] = v & 0xFF
		data[(i * 2) + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = samples.size()
	return wav

## Retained under its old name.
##
## The beds are no longer built here from a root note and a scale - they are
## composed in `scripts/audio/music_director.gd`, which has a drum kit, a written
## motif and sixteen bar forms. Kept as a forwarder so nothing that referenced
## the old entry point breaks.
static func music_bed(key: String = "menu") -> AudioStreamWAV:
	return MusicDirector.render_bed(key)

## ---------------------------------------------------------------------------
## BED SELECTION
## ---------------------------------------------------------------------------
## Every bed follows the same rule: use the file baked by
## `tools/bake_music.gd` when it is present, and only render one when it is not.
##
## That ordering is the whole performance story. The baked beds are ~1.4 MB of
## PCM each and cost nothing to load, whereas rendering the richer arrangements
## takes tens of seconds of GDScript arithmetic. `AudioManager` does this on a
## worker thread either way, so neither path can stall startup - but on a phone
## the baked path is the difference between music in the first frame and music in
## the first minute.

static func _bed(key: String) -> AudioStreamWAV:
	var bed: AudioStreamWAV = MusicDirector.load_bed(key)
	if bed != null:
		return bed
	return MusicDirector.render_bed(key)

## The bed for `key`, baked file if there is one and rendered if there is not.
## This is what `AudioManager` calls from its worker thread, and what the test
## suite calls directly.
static func bed(key: String) -> AudioStreamWAV:
	return _bed(key)

## Welcoming and curious: the theme stated outright, so this is the tune the
## app is remembered by. 118 BPM.
static func music_menu() -> AudioStreamWAV:
	return _bed("menu")

## Light, focused ambience for reading and listening. Everything sits out of the
## speech band and the kick is down to two per bar. 104 BPM, the slowest bed.
static func music_learn() -> AudioStreamWAV:
	return _bed("learn")

## Motion and impulse for the simulations: four on the floor, offbeat open hat,
## sixteenth bass. The busiest bed in the soundtrack, and deliberately trimmed
## so busy does not also mean loud. 126 BPM, the fastest.
static func music_sim() -> AudioStreamWAV:
	return _bed("simulate")

## Steady momentum with an edge: the motif fragmented over a pulsing ostinato.
## 120 BPM.
static func music_quiz() -> AudioStreamWAV:
	return _bed("quiz")

## Rewards. Uplifting rather than triumphant, because it plays while a score is
## being counted up. 120 BPM.
static func music_results() -> AudioStreamWAV:
	return _bed("results")
## ---------------------------------------------------------------- SFX


static func _envelope(t: float, dur: float, attack: float = 0.01, release: float = 0.08) -> float:
	if t < attack:
		return t / attack
	if t > dur - release:
		return max(0.0, (dur - t) / release)
	return 1.0

static func tone(freq: float, dur: float, vol: float = 0.4) -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var s := _sine(freq, t) * _envelope(t, dur)
		samples.append(s)
	return _make_wav(samples, vol)

static func click() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.08
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var s := _sine(880.0, t) * _envelope(t, dur, 0.001, 0.03)
		samples.append(s)
	return _make_wav(samples, 0.35)

## The countdown tick: a short rising electronic chirp, the same shape the
## bundled `countdown_tick.ogg` ships. Played once per number, 3-2-1, on the
## per-question countdown of the Progress Check and the Challenge/Practice
## quizzes.
static func countdown_tick() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.11
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 760.0 + (1290.0 - 760.0) * (t / dur)
		var s : float = _sine(f, t) * 0.86 + _sine(f * 2.0, t) * 0.14
		samples.append(s * _envelope(t, dur, 0.001, 0.08))
	return _make_wav(samples, 0.35)

## The countdown ended: two soft descending bell tones (E5 then C5). Soft,
## distinct and non-punishing - the clock ran out, that is all it says.
static func time_up() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var e5 := 659.25
	var c5 := 523.25
	var beat := 0.40
	var gap := 0.085
	var n := int((beat * 2.0 + gap) * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		if t < beat:
			var s := (_sine(e5, t) + 0.4 * _sine(e5 * 2.0, t)
					+ 0.15 * _sine(e5 * 3.0, t)) / 1.55
			samples.append(s * _envelope(t, beat, 0.004, 0.22))
		elif t < beat + gap:
			samples.append(0.0)
		else:
			var t2 := t - beat - gap
			var s := (_sine(c5, t2) + 0.4 * _sine(c5 * 2.0, t2)
					+ 0.15 * _sine(c5 * 3.0, t2)) / 1.55
			samples.append(s * _envelope(t2, beat, 0.004, 0.24))
	return _make_wav(samples, 0.4)

static func popup() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.18
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 440.0 + 440.0 * (t / dur)
		var s := _sine(f, t) * _envelope(t, dur, 0.005, 0.06)
		samples.append(s)
	return _make_wav(samples, 0.35)

static func correct() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.35
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 523.25 if t < dur * 0.5 else 659.25
		var s := _sine(f, t) * _envelope(t, dur, 0.005, 0.1)
		samples.append(s)
	return _make_wav(samples, 0.4)

static func wrong() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.35
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 300.0 - 100.0 * (t / dur)
		var s := _sine(f, t) * _envelope(t, dur, 0.005, 0.1)
		samples.append(s)
	return _make_wav(samples, 0.4)

static func xp_reward() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.5
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var s := (_sine(523.25, t) + _sine(659.25, t) + _sine(783.99, t)) / 3.0
		samples.append(s * _envelope(t, dur, 0.01, 0.15))
	return _make_wav(samples, 0.4)

static func badge_unlock() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.7
	var n := int(dur * SAMPLE_RATE)
	var notes: Array[float] = [523.25, 659.25, 783.99, 1046.5]
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var idx := int(t / (dur / notes.size()))
		idx = clamp(idx, 0, notes.size() - 1)
		var s := _sine(notes[idx], t) * _envelope(t, dur, 0.01, 0.2)
		samples.append(s)
	return _make_wav(samples, 0.4)

static func sim_start() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.4
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 220.0 + 220.0 * (t / dur)
		var s := _sine(f, t) * _envelope(t, dur, 0.01, 0.1)
		samples.append(s)
	return _make_wav(samples, 0.35)

static func sim_complete() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.6
	var n := int(dur * SAMPLE_RATE)
	var notes: Array[float] = [392.0, 523.25, 659.25]
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var idx := int(t / (dur / notes.size()))
		idx = clamp(idx, 0, notes.size() - 1)
		var s := _sine(notes[idx], t) * _envelope(t, dur, 0.01, 0.15)
		samples.append(s)
	return _make_wav(samples, 0.4)

static func transition() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.25
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 330.0 + 110.0 * sin(t * 4.0)
		var s := _sine(f, t) * _envelope(t, dur, 0.02, 0.08)
		samples.append(s)
	return _make_wav(samples, 0.25)

static func reset() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.3
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 440.0 - 220.0 * (t / dur)
		var s := _sine(f, t) * _envelope(t, dur, 0.005, 0.1)
		samples.append(s)
	return _make_wav(samples, 0.35)

static func select() -> AudioStreamWAV:
	return tone(660.0, 0.09, 0.32)

static func back() -> AudioStreamWAV:
	return tone(392.0, 0.11, 0.30)

static func popup_open() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.20
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 420.0 + 460.0 * (t / dur)
		samples.append(_sine(f, t) * _envelope(t, dur, 0.005, 0.07))
	return _make_wav(samples, 0.34)

static func popup_close() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.16
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 700.0 - 340.0 * (t / dur)
		samples.append(_sine(f, t) * _envelope(t, dur, 0.004, 0.06))
	return _make_wav(samples, 0.30)

static func sim_action() -> AudioStreamWAV:
	return tone(320.0, 0.06, 0.26)

static func quiz_complete() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.75
	var n := int(dur * SAMPLE_RATE)
	var notes: Array[float] = [392.0, 523.25, 659.25, 783.99]
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var idx: int = clamp(int(t / (dur / notes.size())), 0, notes.size() - 1)
		samples.append(_sine(notes[idx], t) * _envelope(t, dur, 0.01, 0.2))
	return _make_wav(samples, 0.4)

static func toggle() -> AudioStreamWAV:
	return tone(880.0, 0.05, 0.26)

static func lock() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.18
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var s := (_sine(300.0, t) + _sine(196.0, t)) * 0.5
		samples.append(s * _envelope(t, dur, 0.004, 0.07))
	return _make_wav(samples, 0.30)

static func error() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.26
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 240.0 if t < dur * 0.5 else 180.0
		samples.append(_sine(f, t) * _envelope(t, dur, 0.004, 0.1))
	return _make_wav(samples, 0.34)

static func type() -> AudioStreamWAV:
	return tone(1200.0, 0.025, 0.14)

## Quit confirmation: a two-note rising question that reads as "are you sure?".
static func confirm() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 0.34
	var n := int(dur * SAMPLE_RATE)
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var f := 523.25 if t < dur * 0.45 else 659.25
		samples.append((_sine(f, t) + _sine(f * 2.0, t) * 0.25)
			* _envelope(t, dur, 0.006, 0.12))
	return _make_wav(samples, 0.32)

static func background_music_legacy() -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	var dur := 8.0
	var n := int(dur * SAMPLE_RATE)
	var chords := [
		[261.63, 329.63, 392.0],
		[220.0, 261.63, 329.63],
		[174.61, 220.0, 261.63],
		[196.0, 246.94, 293.66],
	]
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var chord_idx := int(t / (dur / chords.size()))
		chord_idx = clamp(chord_idx, 0, chords.size() - 1)
		var chord: Array = chords[chord_idx]
		var s := 0.0
		for f in chord:
			s += _sine(f, t)
		s /= chord.size()
		var beat := 0.85 + 0.15 * sin(TAU * t * 0.5)
		samples.append(s * beat * 0.3)
	return _make_wav(samples, 0.5)
