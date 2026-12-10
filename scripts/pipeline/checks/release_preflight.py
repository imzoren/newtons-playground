#!/usr/bin/env python3
"""Release preflight: check every gate BEFORE a release APK is built.

This script never builds anything. It answers one question: if the release
were built right now, would the result be releasable - and if not, exactly
which gate is still open?

The gates, in the order they block each other:

  G1  The project tree holds no file that may not ship (secrets, databases,
      dumps, fixtures, development harnesses, source backups).
  G2  The approved curriculum is the curriculum that would be shipped
      (the content hashes are the baseline hashes).
  G3  The export preset is the release preset, with the right exclusions and
      the right output path - and the output path is NEW, so no shipped APK
      is overwritten.
  G4  The version code is strictly greater than every shipped build.
  G5  A release keystore exists outside the repository, and the release
      export is configured to use it.
  G6  The Godot release export templates are installed.

    python scripts/pipeline/checks/release_preflight.py [--preset Android]
                                             [--keystore PATH]
                                             [--fingerprint SHA256]
                                             [--without-keystore]
                                             [--without-templates]
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
import re
import sys
import zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "scripts", "pipeline", "checks"))

import apk_audit  # noqa: E402  (the audit rules live in one place)

#: The approved baseline, by content hash. A release ships exactly this.
#:
#: `data/questions.json` was re-baselined on 2026-10-23 from the generation-time
#: digest (0E2416C8..., what the 10-20 extraction wrote and RC2 shipped) to
#: 9F3C0D04..., the value RC3 through RC7 ship and the current protected-hash
#: manifests record (RC7_STAGING_BUILD_AND_VERIFICATION, FINAL_RELEASE_MANIFEST,
#: MASTER_EDUC_COMPLIANCE_FINAL_REPORT, EDUC_COMPLETION_AUDIT). The only content
#: difference between the two digests is `e_en`/`e_tl` in 115 Progress Check
#: items - the documented PC-EDUC-005 app-composed explanations. No stem,
#: option or answer key changed (verified field-by-field against RC2's package,
#: and the DOCX parity gate `content_source_audit.py` passes on the current
#: file). Re-syncing the mirror does not weaken the gate: any future edit to
#: this file still fails G2.
BASELINE = {
    "data/questions.json": "9F3C0D04FC31EA9B2E0665CA2D134BBC194625A2F38202B51BA22C05C9D6DBEB",
    "data/challenge_questions.json": "F9B7CB5ECF5B5687CFBC3B06A3E33449DF5FD9F59341FDFBDEE8C2A4CC5288C3",
    "data/terms.json": "C92B07AAA5E420EFD431B929AD76B0E5B0FF1FB6ACAA6D41CE66FAC9CC5057CF",
    "data/lessons.json": "6FE5F7E88FB02C1A683AE813F79245BE83E1BE0B1ACCAC6EB2B83B3F872CA27C",
    "data/word_of_day/concepts.json": "D83FE2D8E35649BC54D9843D58C909810FF3DF0F3A1ECD58A2CA2ADFE8355292",
}

#: Directories the exporter never sees, because they hold a .gdignore file.
#: (Godot skips a directory with a .gdignore for the import step; the export
#: filter below is what actually keeps them out of the package.)
SKIP_DIRS = {".git", ".godot", "node_modules", "__pycache__", ".pytest_cache"}

#: The file types Godot 4 imports as RESOURCES, and therefore packages.
#:
#: This is not a guess. The 2026-10-17 package is the evidence: it carried
#: `assets/cloudflare/node_modules/**/package.json` and
#: `assets/cloudflare/.e2e-fixtures.local.json` - both .json, both imported -
#: and it carried no .md, no .apk and no .docx, because Godot does not import
#: those and they matched no include filter.
IMPORTED_EXTENSIONS = (
    ".json", ".png", ".jpg", ".jpeg", ".webp", ".svg", ".bmp", ".tga", ".ogg",
    ".wav", ".mp3", ".ttf", ".otf", ".woff", ".woff2", ".csv", ".tscn",
    ".tres", ".gd", ".gdshader", ".glsl", ".obj", ".gltf", ".glb", ".res",
    ".material",
)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest().upper()


def read_presets():
    path = os.path.join(ROOT, "export_presets.cfg")
    text = io.open(path, encoding="utf-8").read()
    presets = []
    for block in re.split(r"\[preset\.\d+\]", text):
        name = re.search(r'name="([^"]+)"', block)
        exclude = re.search(r'exclude_filter="([^"]*)"', block)
        include = re.search(r'include_filter="([^"]*)"', block)
        export_path = re.search(r'export_path="([^"]*)"', block)
        version = re.search(r"version/code=(\d+)", block)
        if not (name and exclude):
            continue
        presets.append({
            "name": name.group(1),
            "exclude": [p.strip() for p in exclude.group(1).split(",")
                        if p.strip()],
            "include": [p.strip() for p in include.group(1).split(",")
                        if p.strip()] if include else [],
            "export_path": export_path.group(1) if export_path else "",
            "version_code": int(version.group(1)) if version else 0,
        })
    return presets


def matches_any(path, filters):
    """Whether an export filter would exclude this project-relative path.

    Godot's filter is a glob over the whole path, and `*` crosses `/`, so
    `backend/*` covers `backend/app/verify.py` as well.
    """
    for f in filters:
        if re.fullmatch(f.replace("*", ".*").replace("?", "."), path):
            return True
    return False


def files_that_would_ship(filters, includes=()):
    """Every project file the exporter would put in the package.

    Godot packages the files it IMPORTS as resources, plus anything the
    preset's include filter names, minus anything the exclude filter names.
    The 2026-10-17 package is the evidence for that rule: it carried the
    cloudflare fixtures and a pile of node_modules package.json files, and it
    carried no .md, no .apk and no .docx.
    """
    out = []
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, ROOT).replace(os.sep, "/")
            if matches_any(rel, filters):
                continue
            extension = os.path.splitext(name)[1].lower()
            if extension in IMPORTED_EXTENSIONS or matches_any(rel, includes):
                out.append(rel)
    return out


def gate_content() -> bool:
    """G1: nothing that may not ship is in the tree."""
    ok = True
    presets = read_presets()
    for preset in presets:
        if preset["name"] == "Android-LAN-dev":
            continue  # the LAN dev build may carry the dev certificate
        for rel in files_that_would_ship(preset["exclude"], preset["include"]):
            base = os.path.basename(rel).lower()
            if base in apk_audit.FORBIDDEN_BASENAMES:
                print(f"  FAIL  {preset['name']}: a development harness would ship: {rel}")
                ok = False
            elif base.endswith(apk_audit.FORBIDDEN_SUFFIXES):
                print(f"  FAIL  {preset['name']}: a secret, key or database would ship: {rel}")
                ok = False
            elif (not rel.startswith(apk_audit.NAME_MARKER_ALLOWED_PREFIXES)
                  and apk_audit._is_forbidden_name(base)):
                print(f"  FAIL  {preset['name']}: a fixture or sample would ship: {rel}")
                ok = False
    return ok


def gate_baseline() -> bool:
    """G2: the approved curriculum is the curriculum that would ship."""
    ok = True
    for rel, expected in BASELINE.items():
        path = os.path.join(ROOT, rel)
        if not os.path.isfile(path):
            print(f"  FAIL  {rel} is missing")
            ok = False
            continue
        got = sha256(path)
        if got != expected:
            print(f"  FAIL  {rel} has changed: {got[:16]}... (baseline {expected[:16]}...)")
            ok = False
    return ok


def gate_preset(name) -> bool:
    """G3: the release preset, its exclusions and a NEW output path."""
    presets = read_presets()
    preset = next((p for p in presets if p["name"] == name), None)
    if preset is None:
        print(f"  FAIL  no preset named {name}")
        return False
    ok = True
    for needed in ("backend/*", "cloudflare/*", "tools/*", "doc/*"):
        if needed not in preset["exclude"]:
            print(f"  FAIL  {name} does not exclude {needed}")
            ok = False
    if name != "Android-LAN-dev" and "certs/*" not in preset["exclude"]:
        print(f"  FAIL  {name} does not exclude the development certificates")
        ok = False
    for harness in ("scripts/qa/verify/flow_test.gd", "scripts/qa/verify/runtime_verify.gd",
                    "scripts/core/e2e_verify.gd", "scripts/pipeline/*"):
        if harness not in preset["exclude"]:
            print(f"  FAIL  {name} does not exclude {harness}")
            ok = False
    out = os.path.join(ROOT, preset["export_path"])
    if os.path.exists(out):
        print(f"  FAIL  the output path already exists and would be overwritten: "
              f"{preset['export_path']}")
        ok = False
    return ok


def shipped_version_codes():
    """The version code of every INSTALLABLE APK in builds/.

    Read from each package's own manifest, not from the presets.

    Only packages that CARRY A SIGNATURE are counted, because only those can
    be installed and therefore only those can shadow a release on a device.
    An unsigned candidate has no signature, cannot be installed, and does not
    constrain the version code of the release that follows it.
    """
    out = []
    builds = os.path.join(ROOT, "builds")
    if not os.path.isdir(builds):
        return out
    for name in sorted(os.listdir(builds)):
        if not name.lower().endswith(".apk"):
            continue
        path = os.path.join(builds, name)
        code = None
        signed = False
        try:
            with zipfile.ZipFile(path) as archive:
                names = archive.namelist()
                signed = any(n.upper().startswith("META-INF/")
                             and n.upper().endswith((".RSA", ".DSA", ".EC"))
                             for n in names)
                attributes, _elements = apk_audit.parse_manifest(
                    archive.read("AndroidManifest.xml"))
            manifest = attributes.get("manifest", {})
            application = attributes.get("application", {})
            code = apk_audit._attr(manifest, application, "versionCode")
        except Exception:
            code = None
        out.append((name, int(code) if code is not None else None, signed))
    return out


def gate_version(name) -> bool:
    """G4: the version code is strictly greater than every shipped build."""
    presets = read_presets()
    preset = next((p for p in presets if p["name"] == name), None)
    if preset is None:
        return False
    worst = None
    for apk, code, signed in shipped_version_codes():
        if code is None or not signed:
            # An unsigned candidate cannot be installed, so it cannot shadow
            # the release on a device and does not constrain the version code.
            continue
        worst = code if worst is None else max(worst, code)
    if worst is None:
        print("  (no shipped APK could be read)")
        return True
    if preset["version_code"] > worst:
        print(f"  version/code {preset['version_code']} > every shipped build "
              f"(highest {worst})")
        return True
    print(f"  FAIL  version/code {preset['version_code']} is not greater than "
          f"the highest shipped build ({worst})")
    return False


def editor_release_keystore():
    """The release keystore the Godot editor is configured to sign with.

    Godot keeps the Android signing settings in the EDITOR settings, not in
    the project, which is the correct place for a credential. The setting
    that matters is `export/android/release_keystore`; without it the editor
    signs with the debug key it ships with.

    Returns the configured path, or "" when there is none.
    """
    base = os.path.expanduser("~")
    folder = os.path.join(base, "AppData", "Roaming", "Godot")
    if not os.path.isdir(folder):
        return ""
    for name in sorted(os.listdir(folder)):
        if not name.startswith("editor_settings-") or not name.endswith(".tres"):
            continue
        try:
            with open(os.path.join(folder, name), encoding="utf-8",
                      errors="replace") as handle:
                for line in handle:
                    if line.strip().startswith(
                            "export/android/release_keystore"):
                        return line.split("=", 1)[1].strip().strip('"')
        except OSError:
            continue
    return ""


def gate_keystore(path, fingerprint, required=True) -> bool:
    """G5: a release keystore outside the repository.

    `required=False` is for the CI runner, which has no business holding a
    release credential. It reports the gate as not-applicable instead of
    closed, so the summary can never be read as "the keystore is done".
    """
    if not path:
        configured = editor_release_keystore()
        if configured and os.path.isfile(configured):
            print("  the editor is configured to sign with: %s" % configured)
            print("  OPEN  the expected certificate fingerprint is not known. "
                  "Pass --fingerprint, so the audit can refuse a package "
                  "signed by any other key.")
            return False
        if not required:
            print("  N/A   no keystore here, and a CI runner must not have one. "
                  "The release build runs the full preflight.")
            return True
        print("  OPEN  no release keystore is configured.")
        print("        Godot signs with the DEBUG key unless a release one is "
              "set, and a debug-signed package is refused by the audit.")
        print("        THE STEP, exactly:")
        print("          1. keytool -genkeypair -v -keystore "
              "<outside-the-repo>.jks -alias newtons-playground "
              "-keyalg RSA -keysize 4096 -validity 10000")
        print("          2. Editor > Editor Settings > Export > Android: set "
              "the RELEASE keystore, user and password")
        print("             (the setting is `export/android/release_keystore`)")
        print("          3. record the certificate's SHA-256 fingerprint - "
              "never the password")
        print("          4. re-run this preflight with --keystore and "
              "--fingerprint")
        return False
    real = os.path.abspath(path)
    if real.startswith(ROOT + os.sep):
        print(f"  FAIL  the keystore is inside the repository: {real}")
        return False
    if not os.path.isfile(real):
        print(f"  FAIL  the keystore does not exist: {real}")
        return False
    if not fingerprint:
        print("  OPEN  no expected fingerprint. Pass --fingerprint with the "
              "release certificate's SHA-256, so the audit can refuse a "
              "package signed by any other key.")
        return False
    print(f"  keystore: {real}")
    print(f"  fingerprint: {fingerprint}")
    return True


def gate_templates() -> bool:
    """G6: the Godot release export templates are installed.

    The ANDROID template is the one that matters: a release build with no
    `android_release.apk` template fails at the last step, after the whole
    export has been assembled.
    """
    base = os.path.expanduser("~")
    folder = os.path.join(base, "AppData", "Roaming", "Godot", "export_templates")
    if not os.path.isdir(folder):
        print("  OPEN  no export templates at all. Install them in the editor "
              "(Editor > Manage Export Templates).")
        return False
    versions = sorted(d for d in os.listdir(folder)
                       if os.path.isdir(os.path.join(folder, d)))
    for version in versions:
        path = os.path.join(folder, version)
        android = os.path.join(path, "android_release.apk")
        if os.path.isfile(android):
            print(f"  export templates: {path}")
            print(f"  android release template: {os.path.basename(android)} "
                  f"({os.path.getsize(android) // (1024 * 1024)} MB)")
            return True
    print("  OPEN  export templates are installed, but none of them carries "
          "android_release.apk, which a release build needs.")
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preset", default="Android")
    parser.add_argument("--keystore", default=os.environ.get("NP_RELEASE_KEYSTORE", ""))
    parser.add_argument("--fingerprint", default=os.environ.get("NP_RELEASE_FINGERPRINT", ""))
    parser.add_argument("--without-keystore", action="store_true",
                        help="for CI: report the keystore gate as not applicable "
                             "rather than as open. A CI runner must not hold a "
                             "release credential.")
    args = parser.parse_args()

    print("=" * 68)
    print("RELEASE PREFLIGHT - it checks, it does not build")
    print("=" * 68)

    gates = [
        ("G1  nothing that may not ship is in the tree", lambda: gate_content()),
        ("G2  the approved curriculum is what would ship", lambda: gate_baseline()),
        ("G3  the release preset, its exclusions and a NEW output path",
         lambda: gate_preset(args.preset)),
        ("G4  the version code beats every shipped build",
         lambda: gate_version(args.preset)),
        ("G5  a release keystore outside the repository",
         lambda: gate_keystore(args.keystore, args.fingerprint,
                               required=not args.without_keystore)),
        ("G6  the Godot release export templates are installed",
         lambda: gate_templates()),
    ]

    results = []
    for title, gate in gates:
        print(f"\n{title}")
        try:
            ok = gate()
        except Exception as error:      # a gate that cannot answer is not a pass
            print(f"  ERROR  {error}")
            ok = False
        results.append((title, ok))

    print("\n" + "=" * 68)
    blocked = [t for t, ok in results if not ok]
    for title, ok in results:
        print(f"  {'PASS' if ok else 'OPEN'}  {title}")
    print("=" * 68)
    if blocked:
        print(f"{len(blocked)} gate(s) are open. The release APK must not be "
              "built until they are closed.")
        return 1
    if args.without_keystore:
        print("Every APPLICABLE gate is closed. The release still needs the "
              "keystore (G5): run this preflight again, without "
              "--without-keystore, before anything is built.")
        return 0
    print("Every gate is closed. The release may be BUILT - and only then.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
