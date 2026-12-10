"""Inspect a built APK for the complete Filipino audio bank.

Godot packs imported resources into `assets/assets.sparsepck` inside the APK,
so a plain ZIP listing does not show individual OGG files. The PCK directory
does contain every resource path, so we read the PCK and require an exact
match for every target ID.

    python tools/verify_apk_filipino_assets.py <apk> [--manifest PATH]
"""

from __future__ import annotations

import argparse
import json
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_MANIFEST = (ROOT / "tools" / "tts_research" / "filipino_neural_eval"
                    / "filipino_audio_manifest.json")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("apk")
    ap.add_argument("--manifest", default=str(DEFAULT_MANIFEST))
    args = ap.parse_args()

    apk = Path(args.apk)
    if not apk.exists() or apk.stat().st_size == 0:
        print(json.dumps({"ok": False, "error": "APK missing or empty"}))
        return 2
    entries = json.loads(Path(args.manifest).read_text(encoding="utf-8"))["entries"]
    expected = [f"tl_{e['id']}.ogg".encode() for e in entries]

    with zipfile.ZipFile(apk) as z:
        bad = z.testzip()
        names = z.namelist()
        # Godot packs `assets/assets.sparsepck` in a Godot 4 project (and
        # `assets/*.pck` in others); `.sparsepck` does NOT end with `.pck`.
        # Matching only `.pck` made this check report "no PCK in APK" on a
        # correctly built, correctly signed APK. This does not weaken any
        # assertion - the PCK named in the docstring is now found.
        pcks = [n for n in names if n.endswith(".pck") or n.endswith(".sparsepck")]
        if not pcks:
            print(json.dumps({"ok": False, "error": "no PCK in APK"}))
            return 3
        pck_name = "assets/assets.sparsepck" if "assets/assets.sparsepck" in pcks \
            else pcks[0]
        blob = z.read(pck_name)

    found = sum(1 for name in expected if name in blob)
    missing = [e["id"] for e, name in zip(entries, expected) if name not in blob]
    gguf = [n for n in names if n.lower().endswith(".gguf")]
    result = {
        "ok": found == len(expected) and not gguf,
        "apk": str(apk),
        "apk_bytes": apk.stat().st_size,
        "zip_integrity": "ok" if bad is None else f"bad entry {bad}",
        "pck": pck_name,
        "expected_filipino_clips": len(expected),
        "found_filipino_clips": found,
        "missing_filipino_clips": len(missing),
        "missing_ids": missing[:50],
        "gguf_in_apk": gguf,
    }
    print(json.dumps(result, indent=2))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
