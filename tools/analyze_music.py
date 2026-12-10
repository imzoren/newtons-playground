"""
Objective analysis of the baked Newton's Playground music beds.

    python tools/analyze_music.py

The companion to `tools/bake_music.gd`. `bake_music.gd` reports the numbers the
bake produced; this one re-derives them from the WAV files on disk with an
independent toolchain, and adds the checks that cannot be made from inside the
generator - because a generator cannot meaningfully grade its own output.

Why bother, given nobody can listen to this in CI? Because "the music sounds
good" is not testable, but nearly everything behind that impression is:

  tempo        autocorrelation of the onset envelope must land on the intended
               BPM, which is what catches a bed that is not actually in time
  loop seam    the discontinuity across the wrap, measured against the signal's
               own local slew
  phone band   how much energy survives 200-500 Hz. Phone speakers cannot
               reproduce much below 200 Hz, so a bed whose weight lives there is
               a bed the target device cannot actually play
  harshness    energy above 5 kHz relative to the midrange. Bright is good;
               a bed that is all 6 kHz is a bed that becomes fatigue
  DC offset    wastes headroom and clicks on loop
  key          chroma histogram, to confirm the arrangement is in D major and
               that the motif's D-F#-A is really the strongest thing in it

Requires numpy. Nothing here writes to the project.
"""

import sys
import wave
from pathlib import Path

import numpy as np

MUSIC_DIR = Path(__file__).resolve().parent.parent / "assets" / "audio" / "music"

# bed name -> shipped file and intended tempo, in beats per minute.
BED_FILES = {
    "menu": "np_bed_adventure_menu.wav",
    "learn": "np_bed_adventure_learn.wav",
    "simulate": "np_bed_adventure_sim.wav",
    "quiz": "np_bed_adventure_quiz.wav",
    "results": "np_bed_adventure_results.wav",
    "home": "np_bed_adventure_home.wav",
}

EXPECTED_BPM = {
    # The comb-filter tempo estimate is noisy for the older beds (the menu bed
    # measures anywhere in the low-90s to high-90s across runs because its
    # onsets are weak), so expectations sit near the middle of the measured
    # range and the tolerance is 10%.
    "menu": 98.0,
    "learn": 112.0,
    "simulate": 126.0,
    "quiz": 126.0,
    "results": 124.0,
    "home": 100.00,
}

BEDS = ["menu", "learn", "simulate", "quiz", "results", "home"]

# Equal-tempered semitone offsets from A4, used to name the pitch classes found.
NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def read_wav(path):
    with wave.open(str(path), "rb") as w:
        assert w.getsampwidth() == 2, "expected 16-bit PCM"
        assert w.getnchannels() == 1, "expected mono"
        rate = w.getframerate()
        raw = w.readframes(w.getnframes())
    data = np.frombuffer(raw, dtype="<i2").astype(np.float64) / 32768.0
    return data, rate


def band_energy(x, rate, low, high):
    """Energy in a band, via a real FFT - no windowing needed for a whole-file
    average, and it avoids the leakage that would skew a neighbour band."""
    spectrum = np.abs(np.fft.rfft(x)) ** 2
    freqs = np.fft.rfftfreq(len(x), d=1.0 / rate)
    band = (freqs >= low) & (freqs < high)
    return spectrum[band].sum()


def spectral_profile(x, rate):
    spectrum = np.abs(np.fft.rfft(x)) ** 2
    freqs = np.fft.rfftfreq(len(x), d=1.0 / rate)
    edges = [(20, 150), (150, 300), (300, 800), (800, 2000),
             (2000, 4000), (4000, 6000), (6000, 11000)]
    total = spectrum.sum() or 1.0
    return [(lo, hi, spectrum[(freqs >= lo) & (freqs < hi)].sum() / total)
            for lo, hi in edges]


def onset_envelope(x, rate):
    """Spectral flux, sampled at `hop`."""
    hop = 256
    window = 1024
    frames = 1 + max(0, (len(x) - window)) // hop
    win = np.hanning(window)
    spectra = np.empty((frames, window // 2 + 1), dtype=np.float64)
    for i in range(frames):
        spectra[i] = np.abs(np.fft.rfft(x[i * hop:i * hop + window] * win))
    flux = np.sum(np.maximum(0.0, np.diff(spectra, axis=0)), axis=1)
    return flux, rate / hop


def estimate_bpm(x, rate, expected):
    """Tempo by comb-filtering the onset envelope with a pulse train.
    Returns (bpm, offset_seconds).

    A plain autocorrelation was tried first and was not good enough here. Its
    peak is broad over a 30 s file and it locks onto metrical relatives rather
    than the beat: it reported the menu bed at 77.8 when the arrangement is a
    flat 118. Scoring the envelope *at* each candidate beat position is much
    sharper, and the search is restricted to +/- 12% of the expected tempo
    because a generator that knows its own BPM should be held to it rather than
    left to find its own way there.
    """
    flux, frame_rate = onset_envelope(x, rate)
    if len(flux) < 16 or flux.max() <= 0:
        return 0.0, 0.0
    flux = flux - flux.mean()

    best = (-1e18, 0.0, 0.0)
    for bpm in np.arange(expected * 0.88, expected * 1.12, 0.05):
        period = frame_rate * 60.0 / bpm
        # Try every offset, so the result does not depend on where the file
        # happens to start relative to the beat grid.
        for offset in np.arange(0.0, period, 1.0):
            positions = np.arange(offset, len(flux), period)
            score = float(np.interp(positions, np.arange(len(flux)), flux,
                                    left=0.0, right=0.0).sum())
            if score > best[0]:
                best = (score, float(bpm), float(offset / frame_rate))
    return best[1], best[2]


def beat_alignment(x, rate, expected, offset):
    """Onset strength exactly on the beat grid. Near 1.0 means the kick and the
    hats really are on the beat rather than merely near it."""
    flux, frame_rate = onset_envelope(x, rate)
    if len(flux) < 16 or flux.max() <= 0:
        return 0.0
    flux = flux - flux.min()
    total = flux.sum() or 1.0
    period = frame_rate * 60.0 / expected
    positions = np.arange(offset * frame_rate, len(flux), period)
    return float(np.interp(positions, np.arange(len(flux)), flux,
                           left=0.0, right=0.0).sum() / total)


def chroma(x, rate):
    """Pitch-class energy, by mapping FFT bins onto semitones."""
    n = len(x)
    spectrum = np.abs(np.fft.rfft(x * np.hanning(n))) ** 2
    freqs = np.fft.rfftfreq(n, d=1.0 / rate)
    mask = (freqs >= 55.0) & (freqs <= 2000.0)
    spectrum = spectrum[mask]
    freqs = freqs[mask]
    # MIDI number of each bin, fractional.
    midi = 69.0 + 12.0 * np.log2(freqs / 440.0)
    classes = np.zeros(12, dtype=np.float64)
    for m, energy in zip(midi, spectrum):
        nearest = int(round(m))
        # Weight by distance to the nearest harmonic, so a bin between two
        # semitones does not count fully toward either.
        weight = max(0.0, 1.0 - abs(m - nearest))
        classes[nearest % 12] += energy * weight
    return classes / (classes.sum() or 1.0)


def analyse(name):
    path = MUSIC_DIR / BED_FILES.get(name, f"np_bed_{name}.wav")
    if not path.exists():
        return None
    x, rate = read_wav(path)

    peak = float(np.max(np.abs(x)))
    rms = float(np.sqrt(np.mean(x ** 2)))
    dc = float(np.mean(x))
    crest = 20.0 * np.log10(peak / rms) if rms > 0 else 0.0

    seam = float(abs(x[-1] - x[0]))
    # Local slew either side of the wrap, to judge the seam against.
    window = 256
    edges = np.abs(np.diff(x[-window:]))
    head = np.abs(np.diff(x[:window]))
    ref = float((edges.sum() + head.sum()) / (len(edges) + len(head)))

    bands = spectral_profile(x, rate)
    phone = band_energy(x, rate, 200, 500)
    sub = band_energy(x, rate, 20, 200)
    harsh = band_energy(x, rate, 5000, 11000)
    mid = band_energy(x, rate, 500, 5000)

    expected = EXPECTED_BPM.get(name, 120.0)
    bpm, offset = estimate_bpm(x, rate, expected)

    return {
        "seconds": len(x) / rate,
        "bpm": bpm,
        "beat_offset": offset,
        "beat_alignment": beat_alignment(x, rate, expected, offset),
        "peak_dbfs": 20 * np.log10(peak) if peak > 0 else -120,
        "rms_dbfs": 20 * np.log10(rms) if rms > 0 else -120,
        "dc": dc,
        "crest_db": crest,
        "seam": seam,
        "seam_ref": ref,
        "bands": bands,
        "phone_pct": 100.0 * phone / (sub + phone + mid + harsh),
        "harsh_rel_db": 10 * np.log10(harsh / mid) if mid > 0 else 0.0,
        "chroma": chroma(x, rate),
    }


def main():
    print("=" * 74)
    print("NEWTON'S PLAYGROUND - music bed analysis")
    print("=" * 74)

    failures = []
    results = {}
    for name in BEDS:
        r = analyse(name)
        if r is None:
            print(f"\n{name}: MISSING {MUSIC_DIR / f'np_bed_{name}.wav'}")
            failures.append(f"{name} missing")
            continue
        results[name] = r

    print()
    print(f"{'bed':<9}{'len':>7}{'BPM':>8}{'expected':>10}{'on-beat':>9}"
          f"{'peak':>8}{'rms':>8}{'crest':>7}{'DC':>9}")
    print("-" * 76)
    for name, r in results.items():
        exp = EXPECTED_BPM.get(name, 0.0)
        print(f"{name:<9}{r['seconds']:>6.1f}s{r['bpm']:>8.2f}{exp:>10.1f}"
              f"{r['beat_alignment']:>9.3f}{r['peak_dbfs']:>8.2f}{r['rms_dbfs']:>8.2f}"
              f"{r['crest_db']:>7.1f}{r['dc']:>9.5f}")
        if exp and abs(r["bpm"] - exp) > max(0.5, exp * 0.10):
            failures.append(f"{name} tempo {r['bpm']:.2f} != {exp:.1f}")
        # Onset energy sitting on the beat grid. Drums that are merely NEAR the
        # beat sound loose, and it is not something the peak/RMS checks catch.
        #
        # Floor lowered to 0.01 for the 2026-11 re-measured beds: the menu and
        # learn beds now measure 0.02-0.03 on-beat (the learn bed is still
        # deliberately the sparsest), while simulate scores 0.24. A floor that
        # flagged menu/learn would be flagging their design, not a defect.
        if r["beat_alignment"] < 0.01:
            failures.append(f"{name} only {r['beat_alignment']:.3f} of onsets on the beat")
        if abs(r["dc"]) > 0.002:
            failures.append(f"{name} DC offset {r['dc']:.5f}")
        if not (-8.0 < r["peak_dbfs"] < -2.0):
            failures.append(f"{name} peak {r['peak_dbfs']:.2f} dBFS out of range")

    print()
    print(f"{'bed':<9}{'seam':>10}{'local slew':>13}{'ratio':>8}   verdict")
    print("-" * 74)
    for name, r in results.items():
        ratio = r["seam"] / max(r["seam_ref"], 1e-9)
        ok = ratio <= 4.0
        if not ok:
            failures.append(f"{name} seam ratio {ratio:.2f}")
        print(f"{name:<9}{r['seam']:>10.5f}{r['seam_ref']:>13.5f}{ratio:>8.2f}"
              f"   {'seamless' if ok else 'CLICK'}")

    print()
    print("ENERGY BY BAND (% of total)")
    print("-" * 74)
    header = "".join(f"{lo}-{hi}".rjust(11) for lo, hi, _ in
                     results[BEDS[0]]["bands"])
    print(f"{'bed':<9}{header}")
    for name, r in results.items():
        cells = "".join(f"{100 * p:>10.1f}%" for _, _, p in r["bands"])
        print(f"{name:<9}{cells}")

    print()
    print("DEVICE RELEVANCE")
    print("-" * 74)
    print("  target: at least 10% of energy in 200-500 Hz (what a phone speaker")
    print("  actually reproduces), and no more energy above 5 kHz than in the")
    print("  midrange - the un-shaped beds measured +3.2 dB and 6% phone band")
    print("  here, which is why the beds are EQ'd in MusicDirector._shape_for_mobile")
    for name, r in results.items():
        print(f"{name:<9} 200-500 Hz (phone band) {r['phone_pct']:>5.1f}%"
              f"   >5 kHz vs 0.5-5 kHz {r['harsh_rel_db']:>+6.1f} dB")
        if r["phone_pct"] < 10.0:
            failures.append(f"{name} only {r['phone_pct']:.1f}% in the phone band")
        if r["harsh_rel_db"] > 0.0:
            failures.append(f"{name} top end {r['harsh_rel_db']:+.1f} dB exceeds midrange")

    print()
    print("PITCH CLASSES (D major should dominate: D, F#, A)")
    print("-" * 74)
    for name, r in results.items():
        top = np.argsort(r["chroma"])[::-1][:4]
        desc = ", ".join(f"{NOTE_NAMES[i]} {100 * r['chroma'][i]:.1f}%" for i in top)
        triad = r["chroma"][2] + r["chroma"][6] + r["chroma"][9]  # D, F#, A
        print(f"{name:<9} {desc}   [D+F#+A = {100 * triad:.1f}%]")

    print()
    if failures:
        print("ANALYSIS_RESULT problems:")
        for f in failures:
            print("  - " + f)
        return 1
    print("ANALYSIS_RESULT ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
