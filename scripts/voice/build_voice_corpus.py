"""Build the dashboard's voice: synthesise every speakable unit, once, with
one male teacher voice, and bundle the result.

## WHY THE AUDIO IS BUILT HERE AND NOT ON THE DEVICE

The brief is a professional MALE teaching voice, on every screen, offline,
with one identity, with no model in the APK and no cloud.

That rules out every runtime engine:

  - the platform text-to-speech service is whatever the phone has, so the
    voice is female on one device and male on another, and it is the DEVICE's
    voice, not the app's;
  - a neural engine in the APK (Kokoro, Piper) would put a 90-310 MB model
    and an ONNX runtime in the package, on a phone with 4 cores, for audio
    that is the SAME every time.

So the speech is generated ONCE, here, from the app's own content, and the
APP SHIPS THE AUDIO. The result:

  - one voice, identical on every phone, forever;
  - nothing to initialise, no RAM, no CPU, no warm-up, no latency;
  - fully offline, because the audio is in the package;
  - a small APK cost, because the corpus is OGG Vorbis, not a model.

The corpus is exported by the app's own code (`scripts/core/voice_corpus_export.gd`),
so it cannot drift from the content.

## THE ENGINE AND THE VOICE

  engine  Kokoro-82M, ONNX build (`kokoro-onnx`), Apache-2.0
  voice   `am_michael`, Apache-2.0 with the model
  model   hexgrad/Kokoro-82M via the ONNX community export
  licence Apache-2.0. Permits commercial use, including commercial
          educational distribution. See THIRD_PARTY_NOTICES.md.

Kokoro was chosen over Piper after both were built and measured on the
app's own vocabulary: Piper's `en_US-joe-medium` (CC0) is a legal,
permissive voice, but it reads at about 7.7 words per second - rushed and
robotic, which is exactly the complaint the upgrade was raised to fix.
Kokoro's `am_michael` reads the same sentence at about 3.1 words per second,
with the pauses a teacher uses.

Piper voices that were checked and REJECTED on licence grounds:
  - `en_US-ryan-high`  - CC BY-NC-SA 4.0: NON-COMMERCIAL.
  - `en_US-hfc_male-medium` - CC BY-NC-SA 4.0: NON-COMMERCIAL.

## THE TAGALOG PATH

Kokoro's English phonemiser cannot pronounce Tagalog, and there is no open
Tagalog neural voice under a permissive licence. So:

  - every English unit, and every Tagalog unit whose text IS the English
    text (227 of them), is bundled with the Kokoro voice;
  - the Tagalog-only units are spoken by the DEVICE's own Filipino voice
    through the platform service, which is what the app already did for
    Tagalog, and which is now selected for MALE where the device has one.

  - SINCE THE VOICE OVERHAUL the platform path is language-strict: a Tagalog
    sentence is read by a Filipino voice or not at all. The old English
    fallback - an English voice reading Tagalog - is gone (`_voice_for`), the
    spoken text is shaped by the separate Filipino lexicon
    (`data/voice_pronunciation_tl.json`), and long passages are delivered one
    sentence at a time so the engine takes a natural pause between them.
    Because no Filipino clip is bundled, none of that changes this build:
    the English round trip below is unaffected.

This is reported honestly in the audit report rather than papered over.

## THE PRONUNCIATION LEXICON

`data/voice_pronunciation.json` is applied to the spoken text only. The
DISPLAYED lesson text is never changed. The same file is applied by the app
at runtime, so the fallback path and the bundled path say the same thing.

## USAGE

    python scripts/voice/build_voice_corpus.py --jobs 3
    python scripts/voice/build_voice_corpus.py --jobs 3 --apply
"""

from __future__ import annotations

import argparse
import json
import multiprocessing
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
CORPUS = ROOT / "data" / "voice_corpus.json"
LEXICON = ROOT / "data" / "voice_pronunciation.json"
MANIFEST = ROOT / "data" / "voice_manifest.json"
OUT_DIR = ROOT / "assets" / "audio" / "voice"

# The engine's model and voices, resolved from the local cache.
HUB = Path.home() / ".cache" / "huggingface" / "hub"
MODEL_REPO = "models--onnx-community--Kokoro-82M-v1.0-ONNX"
VOICE = "am_michael"
VOICE_ARCHIVE = Path(os.environ.get(
    "NP_KOKORO_VOICES",
    r"C:\Users\mondi_ulerofm\AppData\Local\Temp\opencode\kokoro\voices-v1.0.bin"))

# The OGG settings. 24 kbit/s mono at 22.05 kHz is transparent for speech
# and costs about 3 kB per second of narration.
OGG_QUALITY = 3


# --------------------------------------------------------------------------
# The lexicon
# --------------------------------------------------------------------------

class Lexicon:
    """The pronunciation rules, applied to the SPOKEN text only."""

    def __init__(self, data: dict) -> None:
        self.split_on = data.get("split_on", "|")
        self.phrases = data.get("phrases", [])
        self.abbreviations = data.get("abbreviations", [])
        self.symbols = data.get("symbols", [])
        self.strip = data.get("strip", [])
        sub = data.get("subscript_rule", {})
        self.brace_open = sub.get("brace_open", "_{")
        self.brace_open_replace = sub.get("brace_open_replace", " sub ")
        self.brace_close = sub.get("brace_close", "}")
        self.brace_close_replace = sub.get("brace_close_replace", "")
        self.underscore = sub.get("underscore", "_")
        self.underscore_replace = sub.get("underscore_replace", " sub ")
        self._abbr = [(re.compile(r"\b%s\b" % re.escape(item["find"])),
                       item["replace"]) for item in self.abbreviations]

    def split(self, text: str, lang: str) -> str:
        """Keep only the half of a bilingual string for this language.

        The lesson text carries `English | Tagalog` in one string. Speaking
        the whole thing reads the Tagalog half with an English voice, so the
        half that belongs to the current language is kept and the other is
        dropped.
        """
        if not self.split_on or self.split_on not in text:
            return text
        parts = text.split(self.split_on)
        if len(parts) < 2:
            return text
        if lang == "tl":
            return parts[-1].strip()
        return parts[0].strip()

    def apply(self, text: str) -> str:
        """The spoken form of `text`."""
        out = text
        for item in self.phrases:
            out = out.replace(item["find"], item["replace"])
        for pattern, replacement in self._abbr:
            out = pattern.sub(replacement, out)
        out = out.replace(self.brace_open, self.brace_open_replace)
        out = out.replace(self.brace_close, self.brace_close_replace)
        out = out.replace(self.underscore, self.underscore_replace)
        for item in self.symbols:
            out = out.replace(item["find"], item["replace"])
        for char in self.strip:
            out = out.replace(char, " ")
        # Tidy the spaces the replacements leave behind.
        out = re.sub(r"\s+", " ", out)
        out = re.sub(r"\s+([,.;:!?])", r"\1", out)
        return out.strip()


# --------------------------------------------------------------------------
# The corpus
# --------------------------------------------------------------------------

def load_corpus() -> list[dict]:
    data = json.loads(CORPUS.read_text(encoding="utf-8"))
    return data.get("units", [])


def build_units(corpus: list[dict], lexicon: Lexicon) -> list[dict]:
    """Every distinct (spoken text, language) the app can ask for.

    ## WHY ONLY THE ENGLISH CLIPS ARE BUNDLED

    The bundled voice is an ENGLISH teacher's voice, and the English clip for
    a string serves the Tagalog unit too when the two are the same text -
    which is most of them, because the Tagalog translation is incomplete.
    A learner reading a Tagalog definition that is still the English sentence
    hears the English sentence read by the teacher, which is exactly what is
    on their screen.

    The strings that are GENUINELY Tagalog are not bundled: an English
    phonemiser reading Tagalog is a worse pronunciation than the device's
    own Filipino voice, and there is no open Tagalog neural voice under a
    permissive licence. Those go to the platform service, which the app
    already used for Tagalog, and which is now chosen for MALE where the
    device has one.

    So the corpus is the English clips, and the manifest says so.
    """
    seen: dict = {}
    for unit in corpus:
        lang = unit.get("lang", "en")
        if lang != "en":
            continue
        text = lexicon.split(str(unit.get("text", "")), lang)
        spoken = lexicon.apply(text)
        if not spoken:
            continue
        key = "%s|%s" % (lang, spoken)
        if key in seen:
            continue
        seen[key] = True
        yield {"id": len(seen), "lang": lang, "text": spoken,
               "kind": unit.get("kind", "")}


# --------------------------------------------------------------------------
# The engine
# --------------------------------------------------------------------------

_ENGINE = None


def engine():
    """The Kokoro engine, once per process."""
    global _ENGINE
    if _ENGINE is not None:
        return _ENGINE
    from kokoro_onnx import Kokoro
    repo = HUB / MODEL_REPO / "snapshots"
    snapshot = repo / os.listdir(repo)[0]
    _ENGINE = Kokoro(str(snapshot / "onnx" / "model.onnx"), str(VOICE_ARCHIVE))
    return _ENGINE


def synth(text: str, speed: float = 1.0):
    audio, rate = engine().create(text, voice=VOICE, speed=speed, lang="en-us")
    return np.asarray(audio, dtype=np.float32), rate


## The level every clip is normalised to.
##
## A teacher speaks at one volume. A corpus of clips that differ by four
## decibels is not one teacher, it is a room, and the gain that would even
## it out has to leave headroom so that nothing clips.
TARGET_RMS = 0.09       # about -21 dBFS: a natural speaking level
PEAK_CEILING = 0.89     # about -1 dBFS: headroom below full scale


def normalise(audio: np.ndarray) -> np.ndarray:
    """Even the level out, with headroom.

    The gain is whatever brings the clip to the target, CAPPED so the
    loudest sample stays under the ceiling. A quiet clip therefore gets
    more gain than a loud one, and no clip is ever pushed into clipping.
    """
    if len(audio) == 0:
        return audio
    rms = float(np.sqrt(np.mean(audio ** 2)))
    if rms <= 1e-6:
        return audio
    gain = TARGET_RMS / rms
    peak = float(np.max(np.abs(audio)))
    if peak * gain > PEAK_CEILING:
        gain = PEAK_CEILING / peak
    return np.clip(audio * gain, -1.0, 1.0)


## The ceiling on what the LISTENER hears.
##
## Not on what goes into the encoder: the Vorbis decoder overshoots, so the
## decoded peak can be higher than the encoded one. This is the ceiling on
## the DECODED signal.
DECODED_CEILING = 0.95

## How many times the encoder will reduce the gain and try again.
MAX_ENCODING_ATTEMPTS = 4


def true_peak(path: Path) -> float:
    """The real peak of a file, decoded to raw floats.

    The measurement is done with ffmpeg's raw decode, which normalises
    nothing: what it reports is what a player will push out of the
    speaker.
    """
    ffmpeg = _ffmpeg()
    if ffmpeg is None:
        return 0.0
    with tempfile.TemporaryDirectory(prefix="np-voice-peak-") as directory:
        raw = Path(directory) / "clip.raw"
        result = subprocess.run(
            [ffmpeg, "-y", "-loglevel", "error", "-i", str(path),
             "-f", "f32le", "-ac", "1", "-ar", "22050", str(raw)],
            capture_output=True, text=True)
        if result.returncode != 0 or not raw.is_file():
            return 0.0
        data = np.frombuffer(raw.read_bytes(), dtype=np.float32)
        return float(np.max(np.abs(data))) if len(data) else 0.0


def write_ogg(audio: np.ndarray, rate: int, path: Path) -> int:
    """One clip, as OGG Vorbis, with a safe DECODED peak.

    ffmpeg's libvorbis is used when it is available: at quality 1 it is
    about 40 kbit/s for this speech, against libsndfile's 60, which is a
    third less to ship for the same sound. libsndfile is the fallback, so
    the build never depends on ffmpeg being installed.

    The encoding is repeated until the DECODED peak is under the ceiling,
    because the Vorbis decoder overshoots and a transient overshoots most.
    """
    import soundfile as sf
    path.parent.mkdir(parents=True, exist_ok=True)
    audio = np.clip(audio, -1.0, 1.0)
    ffmpeg = _ffmpeg()
    if ffmpeg is None:
        sf.write(str(path), audio, rate, format="OGG", subtype="VORBIS")
        return path.stat().st_size

    attempt = audio
    for _ in range(MAX_ENCODING_ATTEMPTS):
        with tempfile.TemporaryDirectory(prefix="np-voice-") as directory:
            wav_path = Path(directory) / "clip.wav"
            ogg_path = Path(directory) / "clip.ogg"
            # The samples are scaled HERE, so libsndfile is handed integers
            # and has nothing left to interpret.
            samples = np.round(attempt * 32767.0).astype(np.int16)
            sf.write(str(wav_path), samples, rate, subtype="PCM_16")
            result = subprocess.run(
                [ffmpeg, "-y", "-loglevel", "error", "-i", str(wav_path),
                 "-c:a", "libvorbis", "-q:a", "1", "-ac", "1",
                 "-ar", "22050", str(ogg_path)],
                capture_output=True, text=True)
            if result.returncode != 0 or not ogg_path.is_file():
                break
            path.write_bytes(ogg_path.read_bytes())
        peak = true_peak(path)
        if peak <= DECODED_CEILING or peak <= 0.0:
            break
        # The decoder overshot; take the overshoot off and try again.
        attempt = attempt * (DECODED_CEILING / peak)
    return path.stat().st_size


def _ffmpeg():
    """The ffmpeg binary, or None when there is not one."""
    if _FFMPEG_CACHE.get("done"):
        return _FFMPEG_CACHE.get("path")
    path = None
    try:
        import imageio_ffmpeg
        path = imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:  # noqa: BLE001 - ffmpeg is optional
        path = None
    if path is None:
        found = shutil.which("ffmpeg")
        path = found
    _FFMPEG_CACHE["path"] = path
    _FFMPEG_CACHE["done"] = True
    return path


_FFMPEG_CACHE: dict = {}


def clip_name(unit: dict) -> str:
    """The clip's file name.

    The extension matters: Godot decides how to import a file from it, so a
    clip without one is never imported and can never be played.
    """
    digest = hashlib_of("%s|%s" % (unit["lang"], unit["text"]))
    return "v_%s_%s.ogg" % (unit["lang"], digest)


def hashlib_of(text: str) -> str:
    import hashlib
    return hashlib.sha1(text.encode("utf-8")).hexdigest()[:16]


# --------------------------------------------------------------------------
# The build
# --------------------------------------------------------------------------

def build_worker(args) -> list[dict]:
    """Synthesise a shard of the corpus. Runs in its own process.

    A clip whose file already exists is KEPT. That is what makes the build
    resumable: a machine that is shut down halfway through does not throw
    the work away, and a re-run after a content change only re-synthesises
    what actually changed.
    """
    shard, out_dir, speed, force = args
    done = []
    for unit in shard:
        path = Path(out_dir) / clip_name(unit)
        if path.is_file() and path.stat().st_size > 0 and not force:
            done.append({"id": unit["id"], "lang": unit["lang"],
                         "text": unit["text"], "kind": unit["kind"],
                         "file": path.name, "bytes": path.stat().st_size,
                         "seconds": _clip_seconds(path)})
            continue
        try:
            audio, rate = synth(unit["text"], speed)
            audio = normalise(audio)
            size = write_ogg(audio, rate, path)
            done.append({"id": unit["id"], "lang": unit["lang"],
                         "text": unit["text"], "kind": unit["kind"],
                         "file": path.name, "bytes": size,
                         "seconds": round(len(audio) / float(rate), 3)})
        except Exception as error:  # noqa: BLE001 - the build reports it
            print("  FAILED %r: %s" % (unit["text"][:60], error))
    return done


def _clip_seconds(path: Path) -> float:
    """How long a clip is, for the manifest."""
    try:
        import soundfile as sf
        info = sf.info(str(path))
        return round(float(info.frames) / float(info.samplerate), 3)
    except Exception:  # noqa: BLE001 - the manifest carries a best effort
        return 0.0


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2)),
                        help="how many processes to synthesise in parallel")
    parser.add_argument("--speed", type=float, default=1.0,
                        help="the speaking speed; 1.0 is the natural pace")
    parser.add_argument("--apply", action="store_true",
                        help="write the clips; without it, only the plan is shown")
    parser.add_argument("--force", action="store_true",
                        help="re-synthesise clips that already exist")
    args = parser.parse_args()

    # One ONNX session per process, and the session is given ONE thread.
    #
    # The first attempt ran three processes, each with a session that wanted
    # all four cores: the machine was oversubscribed three times over and the
    # wall-clock rate fell to less than the single-process rate. One thread
    # per process and one process per core is the shape that scales.
    os.environ.setdefault("OMP_NUM_THREADS", "1")
    os.environ.setdefault("OMP_WAIT_POLICY", "PASSIVE")

    if not CORPUS.is_file():
        raise SystemExit("no corpus at %s - run the voice corpus export first"
                         % CORPUS)
    lexicon = Lexicon(json.loads(LEXICON.read_text(encoding="utf-8")))
    units = list(build_units(load_corpus(), lexicon))

    total_words = sum(len(u["text"].split()) for u in units)
    print("voice build - %d clips, %d words" % (len(units), total_words))
    by_lang: dict = {}
    for unit in units:
        by_lang[unit["lang"]] = by_lang.get(unit["lang"], 0) + 1
    for lang, count in sorted(by_lang.items()):
        print("  %-4s %d clips" % (lang, count))

    if not args.apply:
        print("\nDRY RUN. Run with --apply to synthesise.")
        return

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    shards: list[list[dict]] = [[] for _ in range(max(1, args.jobs))]
    for index, unit in enumerate(units):
        shards[index % len(shards)].append(unit)

    started = time.time()
    existing = sum(1 for unit in units
                   if (OUT_DIR / clip_name(unit)).is_file())
    print("\nsynthesising with %d process(es)... (%d clips already built)"
          % (len(shards), existing))
    payload = [(s, str(OUT_DIR), args.speed, args.force) for s in shards]
    if len(shards) == 1:
        results = [build_worker(payload[0])]
    else:
        with multiprocessing.Pool(len(shards)) as pool:
            results = pool.map(build_worker, payload)
    built = [item for shard in results for item in shard]
    elapsed = time.time() - started

    seconds = sum(item["seconds"] for item in built)
    size = sum(item["bytes"] for item in built)
    print("built %d clips in %.1f min (%.1f min of audio, %.1f MB)"
          % (len(built), elapsed / 60.0, seconds / 60.0, size / 1e6))

    manifest = {
        "version": 1,
        "voice": VOICE,
        "engine": "kokoro-onnx / Kokoro-82M",
        "voice_license": "Apache-2.0",
        "model_license": "Apache-2.0",
        "corpus": "data/voice_corpus.json",
        "lexicon": "data/voice_pronunciation.json",
        "clips": {str(item["id"]): {
            "file": "res://assets/audio/voice/" + item["file"],
            "lang": item["lang"],
            "text": item["text"],
            "kind": item["kind"],
        } for item in built},
        "total_seconds": round(seconds, 1),
        "total_bytes": size,
    }
    MANIFEST.write_text(json.dumps(manifest, indent=1, sort_keys=True) + "\n",
                        encoding="utf-8")
    print("wrote %s" % MANIFEST.relative_to(ROOT))


if __name__ == "__main__":
    main()
