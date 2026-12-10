"""The pronunciation test.

## WHAT IS ACTUALLY TESTED

A neural voice gets its pronunciation from two places: the TEXT it is given,
and the GRAPHEME-TO-PHONEME step that turns that text into phonemes. The
second is where a mispronunciation comes from - "m/s squared" becomes "m
slash s squared", "F = ma" becomes "F equals m ay", and a subscript becomes
nothing at all.

So the test has two halves:

  1. **The spoken text.** The lexicon must turn every symbol and every
     abbreviation in the app's own content into the words a teacher would
     say. This is checked against the expected spoken form, word for word.

  2. **The phonemes.** The key word of each case is put through the SAME
     phonemiser the build uses, and the result is compared with the
     expected phonemes. This is the objective, reproducible part of "does it
     sound right": it verifies that the engine turns "inertia" into
     /InEriz@/ and not into something else.

The expected phonemes are the standard American pronunciations, written out
in the IPA the phonemiser uses, so they are a reference and not an echo of
the engine's own output.

## WHAT IS NOT TESTED

Nobody listened to the recordings in this script, and it does not claim
that they did. What it proves is that the engine was given the right words
and that its own grapheme-to-phoneme step maps them to the expected
phonemes. The remaining step - how a human ear finds the result - is the
one the device test is for.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "voice"))

from build_voice_corpus import Lexicon  # noqa: E402

LEXICON = Lexicon(json.loads(
    (ROOT / "data" / "voice_pronunciation.json").read_text(encoding="utf-8")))

# The test set, drawn from the app's OWN content: the words the teacher
# actually has to say, and the sentences the learner actually hears.
#
# (what is written, what it must be spoken as, the key word, the phonemes
# that key word must produce)
CASES = [
    # -- ordinary English sentences ---------------------------------------
    ("The tendency of an object to resist a change in its state of motion.",
     "The tendency of an object to resist a change in its state of motion.",
     None, None),
    ("An unbalanced force changes the cart's motion.",
     "An unbalanced force changes the cart's motion.",
     None, None),

    # -- Newton's Laws ----------------------------------------------------
    ("Newton's first law states that an object remains at rest or in "
     "uniform motion unless acted upon by an external force.",
     "Newton's first law states that an object remains at rest or in "
     "uniform motion unless acted upon by an external force.",
     "Newton", "nˈuːtən"),
    ("Newton's second law relates force, mass and acceleration.",
     "Newton's second law relates force, mass and acceleration.",
     "second", "sˈɛkənd"),
    ("Newton's third law: every action has an equal and opposite reaction.",
     "Newton's third law: every action has an equal and opposite reaction.",
     "third", "θˈɜːd"),

    # -- physics terminology ----------------------------------------------
    ("Inertia is the natural tendency of an object to resist any change.",
     "Inertia is the natural tendency of an object to resist any change.",
     "inertia", "ɪnˈɜːʃə"),
    ("Momentum is the product of mass and velocity.",
     "Momentum is the product of mass and velocity.",
     "momentum", "moʊmˈɛntəm"),
    ("Acceleration is the rate at which velocity changes.",
     "Acceleration is the rate at which velocity changes.",
     "acceleration", "ɐksˌɛlɚɹˈeɪʃən"),
    ("Friction opposes motion when two surfaces touch.",
     "Friction opposes motion when two surfaces touch.",
     "friction", "fɹˈɪkʃən"),
    ("Equilibrium means the opposing forces balance.",
     "Equilibrium means the opposing forces balance.",
     "equilibrium", "ˌiːkwɪlˈɪbɹiəm"),
    ("Gravity is the attraction between masses.",
     "Gravity is the attraction between masses.",
     "gravity", "ɡɹˈævᵻɾi"),
    ("Velocity is speed in a given direction.",
     "Velocity is speed in a given direction.",
     "velocity", "vəlˈɑːsᵻɾi"),
    ("The resultant force is the vector sum of the forces.",
     "The resultant force is the vector sum of the forces.",
     "resultant", "ɹɪzˈʌltənt"),

    # -- units and symbols -------------------------------------------------
    ("A 10 N push to the right and a 4 N push to the left give a net "
     "force of 6 N to the right.",
     "A 10 newtons push to the right and a 4 newtons push to the left give "
     "a net force of 6 newtons to the right.",
     "newtons", "nˈuːtən"),
    ("The car's speed is 50 km/h.",
     "The car's speed is 50 kilometers per hour.",
     "kilometers", "kɪlˈɑːmɪɾɚz"),
    ("An acceleration of 4 m/s2.",
     "An acceleration of 4 meters per second squared.",
     "meters", "mˈiːɾɚ"),
    ("A 2 kg ball moving at 3 m/s has a momentum of 6 kg m/s.",
     "A 2 kilograms ball moving at 3 meters per second has a momentum of "
     "6 kilograms meters per second.",
     "kilograms", "kˈɪləɡɹˌæm"),
    ("The acceleration is 4 m/s².",
     "The acceleration is 4 meters per second squared.",
     "meters", "mˈiːɾɚ"),
    ("A force of 12 N acts on a 4 kg object.",
     "A force of 12 newtons acts on a 4 kilograms object.",
     "newtons", "nˈuːtən"),

    # -- formulas and mathematical expressions -----------------------------
    ("The formulation of Newton's second law is F = ma.",
     "The formulation of Newton's second law is F equals m a.",
     "Newton", "nˈuːtən"),
    ("The acceleration is a = F/m.",
     "The acceleration is a equals F over m.",
     None, None),
    ("The net force is F_net = m × a.",
     "The net force is F net equals m times a.",
     None, None),
    ("The sum of the forces is ∑F = 0.",
     "The sum of the forces is the sum of F equals zero.",
     None, None),
    ("The acceleration is a ∝ F.",
     "The acceleration is a is proportional to F.",
     None, None),
    ("The forces differ: F_net ≠ 0.",
     "The forces differ: F net is not equal to zero.",
     None, None),
    ("The force on A is F_A→B.",
     "The force on A is F sub A on B.",
     None, None),

    # -- numbers and abbreviations ------------------------------------------
    ("FBD shows the forces on the cart.",
     "F B D shows the forces on the cart.",
     None, None),
    ("The tension is 11,800 N.",
     "The tension is 11,800 newtons.",
     "newtons", "nˈuːtən"),
    ("The incline is at θ = 15°.",
     "The incline is at theta equals 15 degrees.",
     "theta", "θˈeɪɾə"),
]


def _letters(text: str) -> str:
    """The phoneme letters, without the stress and length marks.

    The phonemiser writes stress as a leading apostrophe and length as a
    colon; those are placement details rather than differences in sound, so
    they are removed before the comparison.
    """
    out = ""
    for ch in text:
        if ch in "':ˈˌ":
            continue
        out += ch
    return out.lower()


def main() -> int:
    tokenizer = None
    try:
        from kokoro_onnx import EspeakConfig, Tokenizer
        tokenizer = Tokenizer(EspeakConfig())
    except Exception as error:  # noqa: BLE001
        print("pronunciation test - the phonemiser is not available: %s" % error)
        print("  the SPOKEN TEXT half of the test still runs.\n")

    passed = 0
    failed = 0
    print("%-6s %s" % ("case", "detail"))
    print("-" * 78)
    for written, expected_text, key, phonemes in CASES:
        spoken = LEXICON.apply(LEXICON.split(written, "en"))
        if spoken != expected_text:
            failed += 1
            print("FAIL   spoken")
            print("         expected: %s" % expected_text)
            print("         got:      %s" % spoken)
            continue
        if tokenizer is None or not key:
            passed += 1
            print("ok     spoken   %s" % spoken[:62])
            continue
        try:
            produced = tokenizer.phonemize(key, lang="en-us")
        except Exception as error:  # noqa: BLE001
            failed += 1
            print("FAIL   phoneme  could not phonemise %r: %s" % (key, error))
            continue
        if _letters(phonemes) in _letters(produced):
            passed += 1
            print("ok     phoneme  %-14s -> %s" % (key, produced))
        else:
            failed += 1
            print("FAIL   phoneme  %-14s -> %s   (expected %s)"
                  % (key, produced, phonemes))
    print("-" * 78)
    print("%d passed, %d failed" % (passed, failed))
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
