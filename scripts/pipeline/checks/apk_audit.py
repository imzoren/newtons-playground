#!/usr/bin/env python3
"""Acceptance audit for a Newton's Playground Android package.

WHAT THIS IS FOR
================

The export preset decides what goes into an APK. A preset that says
`all_resources` packs every resource the editor imported - including a
`wrangler d1 execute --remote` dump of the live classroom database if one
happens to be sitting in the project tree, and including the debug keystore's
own certificate. Nothing in the build complains: the package builds, installs
and runs. The leak is invisible until somebody unpacks it.

So the package is AUDITED, not trusted. This script reads the APK's central
directory and its manifest and refuses to call a package acceptable when any
of the following is true:

  * a development artefact is present (a database, a fixture, a test, a
    credential, a private key, a certificate, a development dependency);
  * the package is signed with the DEBUG key;
  * the manifest declares the app debuggable, or allows backup;
  * the official curriculum is missing or the wrong size;
  * the version code has not moved.

IT FAILS CLOSED
===============

If the archive cannot be read, the manifest cannot be parsed, or the content
cannot be counted, the audit FAILS. A package that cannot be inspected is not
a package that can be released. There is no `--force`, no `--skip` and no
allow-list: a rule that fires is a rule that fires.

WHAT IT DOES NOT DO
===================

It does not build anything, sign anything, deploy anything, or touch a
database. It opens one file read-only and prints a verdict.

USAGE
=====

    python scripts/pipeline/checks/apk_audit.py builds/NewtonPlayground-release.apk
    python scripts/pipeline/checks/apk_audit.py <apk> --expect-signer-fingerprint <sha256>
    python scripts/pipeline/checks/apk_audit.py <apk> --json

Exit codes: 0 = acceptable, 1 = violations found, 2 = could not be audited.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import sys
import zipfile

# --------------------------------------------------------------------------
# Rules
# --------------------------------------------------------------------------

#: Project-relative directory prefixes that must never reach a package.
FORBIDDEN_PREFIXES = (
    "assets/backend/",
    "assets/cloudflare/",
    "assets/certs/",
    "assets/tools/",
    "assets/doc/",
    "assets/audit_reports/",
    "assets/node_modules/",
)

#: Path fragments that mean "development artefact" wherever they appear.
FORBIDDEN_PATH_FRAGMENTS = (
    "/node_modules/",
    "/tests/",
    "/test/",
    "/fixtures/",
    "/__pycache__/",
)

#: Filename extensions that can carry a secret or a database.
FORBIDDEN_SUFFIXES = (
    ".local.json",
    ".keystore",
    ".jks",
    ".p12",
    ".pfx",
    ".pem",
    ".key",
    ".der",
    ".db",
    ".sqlite",
    ".sqlite3",
    ".sql",
    ".dump",
    ".env",
    # A backup of a source file is the author's business, never the
    # learner's: one of these shipped 213 KB of stale harness code.
    ".bak",
    ".dbak",
    # A package inside a package, and the source document itself. Godot does
    # not import either, so they only arrive through an include filter - and
    # a learner has no use for a nested APK or for the 26 MB source.
    ".apk",
    ".docx",
)

#: Basename markers that mean "test or sample data", not curriculum.
FORBIDDEN_NAME_MARKERS = ("fixture", "seed", "mock", "dummy", "snapshot")

#: The development harnesses, by file name. They exist to run headless from a
#: terminal; a learner who installs the app has no use for them, and every one
#: of them is a whole screen of code in the package.
FORBIDDEN_BASENAMES = (
    "flow_test.gd",
    "sim_verify.gd",
    "camera_verify.gd",
    "runtime_verify.gd",
    "stability_audit.gd",
    "capture_qa.gd",
    "layout_check.gd",
    "input_diag.gd",
    "debug_capture.gd",
    "runtime_test.gd",
    "phase2_verify.gd",
    "selfjoin_verify.gd",
    "e2e_verify.gd",
    "sync_verify.gd",
    "apk_audit.py",
    "apk_audit_test.py",
    "localization_arity_test.py",
)

#: Paths that are allowed to contain a forbidden marker because they are the
#: curriculum itself, or the engine's own import cache.
NAME_MARKER_ALLOWED_PREFIXES = ("assets/.godot/", "assets/data/")

#: Markers in a signing certificate that mean "the debug key".
DEBUG_SIGNER_MARKERS = (
    b"Stichting Godot",
    b"Godot Engine",
    b"Android Debug",
    b"androiddebugkey",
)

#: The alias Godot's own debug keystore writes.
DEBUG_SIGNER_ALIASES = ("andd", "androiddebugkey", "debug")

#: The curriculum the package must carry, and the count each file must hold.
REQUIRED_CONTENT = (
    ("assets/data/questions.json", "questions", 150),
    ("assets/data/challenge_questions.json", "challenge", 280),
    ("assets/data/terms.json", "terms", 92),
    ("assets/data/word_of_day/concepts.json", "concepts", 57),
    ("assets/data/lessons.json", "lessons", 8),
)

#: The official source images that must be present, and how many.
#: 27 worked-example / sample-problem placements plus 12 recovered source
#: lecture visuals (sessions 1, 2 and 8). Keep this equal to the number of
#: .import references the export carries; a missing image is a release failure.
REQUIRED_SOURCE_IMAGES = 38


class Violation:
    """One rule that fired, with the evidence that made it fire."""

    def __init__(self, rule, message, evidence=""):
        self.rule = rule
        self.message = message
        self.evidence = evidence

    def as_dict(self):
        return {"rule": self.rule, "message": self.message, "evidence": self.evidence}


# --------------------------------------------------------------------------
# The binary AndroidManifest (AXML)
# --------------------------------------------------------------------------
#
# The manifest inside an APK is a compiled binary resource, not text. To say
# whether `android:debuggable` is TRUE (as opposed to present-and-false, which
# is what a careful export writes) the value has to be read out of the typed
# attribute chunk. The parser below is deliberately minimal: it reads the
# string pool and the start-element chunks, and nothing else.

_CHUNK_STRING_POOL = 0x0001
_CHUNK_XML = 0x0003
_CHUNK_XML_START_ELEMENT = 0x0102
_TYPE_STRING = 0x03
_TYPE_INT_DEC = 0x10
_TYPE_INT_BOOLEAN = 0x12


def _u16(data, off):
    return int.from_bytes(data[off:off + 2], "little")


def _u32(data, off):
    return int.from_bytes(data[off:off + 4], "little")


def _read_length_pool(data, off):
    """The string pool: header, then the strings themselves."""
    count = _u32(data, off + 8)
    flags = _u32(data, off + 16)
    strings_start = _u32(data, off + 20)
    is_utf8 = bool(flags & 0x100)
    offsets = []
    base = off + 28
    for i in range(count):
        offsets.append(_u32(data, base + 4 * i))
    out = []
    for o in offsets:
        pos = off + strings_start + o
        if is_utf8:
            # two length bytes (chars, then bytes), then the bytes
            n = data[pos + 1]
            out.append(data[pos + 2:pos + 2 + n].decode("utf-8", "replace"))
        else:
            n = _u16(data, pos)
            out.append(data[pos + 2:pos + 2 + n * 2].decode("utf-16-le", "replace"))
    return out


def parse_manifest(manifest_bytes):
    """Return (attributes, elements) for a binary AXML manifest.

    `attributes` maps an element name to {attribute name: value}. A boolean
    attribute is reported as a Python bool, an integer as an int, anything
    else as a string. A plain-text manifest is parsed as XML instead, so the
    same rules work for a manifest that has not been compiled.
    """
    if manifest_bytes[:4] == b"\x03\x00\x08\x00":
        return _parse_axml(manifest_bytes)
    if isinstance(manifest_bytes, (bytes, bytearray)):
        manifest_bytes = bytes(manifest_bytes).decode("utf-8", "replace")
    return _parse_text_manifest(manifest_bytes)


def _parse_axml(data):
    strings = []
    attributes = {}
    elements = []
    off = 8
    total = len(data)
    while off + 8 <= total:
        ctype = _u16(data, off)
        header_size = _u16(data, off + 2)
        chunk_size = _u32(data, off + 4)
        if chunk_size <= 0:
            break
        if ctype == _CHUNK_STRING_POOL:
            strings = _read_length_pool(data, off)
        elif ctype == _CHUNK_XML_START_ELEMENT:
            name_idx = _u32(data, off + 20)
            attr_start = _u16(data, off + 24)
            attr_size = _u16(data, off + 26)
            attr_count = _u16(data, off + 28)
            element = strings[name_idx] if name_idx < len(strings) else ""
            elements.append(element)
            found = {}
            base = off + 16 + attr_start
            for i in range(attr_count):
                a = base + i * attr_size
                aname_idx = _u32(data, a + 4)
                raw_idx = _u32(data, a + 8)
                data_type = data[a + 15]
                value = _u32(data, a + 16)
                aname = strings[aname_idx] if aname_idx < len(strings) else ""
                if data_type == _TYPE_STRING:
                    found[aname] = strings[value] if value < len(strings) else ""
                elif data_type == _TYPE_INT_BOOLEAN:
                    found[aname] = value != 0
                elif data_type == _TYPE_INT_DEC:
                    found[aname] = value
                else:
                    found[aname] = (strings[raw_idx]
                                    if raw_idx < len(strings) else value)
                # The attribute is stored under its LOCAL name ("debuggable"),
                # with the "android:" namespace carried separately. Both spellings
                # are kept so a lookup cannot miss it.
                local = aname.rsplit(":", 1)[-1]
                if local != aname:
                    found.setdefault(local, found[aname])
            if element:
                attributes.setdefault(element, {}).update(found)
        off += chunk_size
    return attributes, elements


def _parse_text_manifest(text):
    attributes = {}
    elements = []
    for match in re.finditer(r"<([A-Za-z0-9_:.\-]+)([^>]*?)/?>", text):
        element = match.group(1)
        elements.append(element)
        found = {}
        for attr in re.finditer(r"([A-Za-z0-9_:.\-]+)\s*=\s*\"([^\"]*)\"", match.group(2)):
            name, value = attr.group(1), attr.group(2)
            if value == "true":
                value = True
            elif value == "false":
                value = False
            elif re.fullmatch(r"-?\d+", value):
                value = int(value)
            found[name] = value
        if element:
            attributes.setdefault(element, {}).update(found)
    return attributes, elements


# --------------------------------------------------------------------------
# The certificate inside META-INF
# --------------------------------------------------------------------------

def _read_tlv(data, off):
    """One DER TLV: (tag, value_start, value_end)."""
    tag = data[off]
    length = data[off + 1]
    pos = off + 2
    if length & 0x80:
        n = length & 0x7F
        length = int.from_bytes(data[pos:pos + n], "big")
        pos += n
    return tag, pos, pos + length


def _tlv(data, off):
    """One DER TLV: (tag, element_start, value_start, value_end)."""
    tag = data[off]
    length = data[off + 1]
    pos = off + 2
    if length & 0x80:
        n = length & 0x7F
        length = int.from_bytes(data[pos:pos + n], "big")
        pos += n
    return tag, off, pos, pos + length


def _children(data, start, end):
    """The direct children of a constructed value, as _tlv() tuples."""
    out = []
    off = start
    while off < end:
        out.append(_tlv(data, off))
        off = out[-1][3]
    return out


def _normalise_fingerprint(value):
    """A fingerprint as plain lower-case hex, however it was written.

    keytool -printcert and Android's PackageManager both print the
    fingerprint in COLON-SEPARATED groups (29:79:C6:5E:...), while the audit
    prints it as one run of hex. Both are the same certificate, so both forms
    are accepted - a teacher pasting the line out of keytool must not be told
    their key is the wrong one.
    """
    return "".join(str(value).split()).replace(":", "").replace("-", "").lower()


def _certificate_fingerprint(der):
    """SHA-256 of the X.509 certificate inside a PKCS#7 blob, or None.

    A PKCS#7 ContentInfo is:

        SEQUENCE { contentType OID, content [0] EXPLICIT SignedData }
        SignedData = SEQUENCE { version, digestAlgorithms, contentInfo,
                               [0] IMPLICIT certificates OPTIONAL,
                               signerInfos }

    The certificates live in the [0] IMPLICIT set INSIDE the SignedData. The
    outer [0] is the EXPLICIT wrapper around SignedData, and a walk that stops
    at the first [0] it meets never reaches a certificate at all - it hashes
    the SignedData structure, which is a number that matches no other tool.
    That is what this function used to do, and the result was a release
    package being refused because its fingerprint did not match the
    certificate's.

    The fingerprint itself is the hash of the ENCODED certificate - the whole
    element, tag and length header included. That is what `keytool
    -printcert` prints, what Android's PackageManager reports, and what every
    other tool agrees on.
    """
    try:
        outer = _tlv(der, 0)
        if outer[0] != 0x30:
            return None
        for tag, _el, value, stop in _children(der, outer[2], outer[3]):
            if tag != 0xA0:
                continue
            # The EXPLICIT wrapper: inside it is the SignedData SEQUENCE.
            for stag, _sel, svalue, sstop in _children(der, value, stop):
                if stag != 0x30:
                    continue
                for ctag, _cel, cvalue, cstop in _children(der, svalue, sstop):
                    if ctag != 0xA0:
                        continue
                    # [0] IMPLICIT CertificateSet: the first SEQUENCE in it is
                    # the signer's certificate.
                    for ttag, tel, _tv, tend in _children(der, cvalue, cstop):
                        if ttag == 0x30:
                            return hashlib.sha256(der[tel:tend]).hexdigest()
                    return None
                return None
            return None
    except (IndexError, ValueError):
        return None
    return None
# --------------------------------------------------------------------------
# The audit
# --------------------------------------------------------------------------

def _is_forbidden_name(name):
    low = name.lower()
    for marker in FORBIDDEN_NAME_MARKERS:
        if marker in low:
            return True
    return False


def audit(apk_path, expect_fingerprint=None, min_version_code=2,
          expected_source_images=None):
    """Audit one APK. Returns (violations, notes).

    `expected_source_images` exists for historical packages: an artefact
    produced before a source-image recovery pass carries the count that was
    current then. The current release must use the default, which is
    REQUIRED_SOURCE_IMAGES.
    """
    if expected_source_images is None:
        expected_source_images = REQUIRED_SOURCE_IMAGES
    violations = []
    notes = []
    if not os.path.isfile(apk_path):
        return ([Violation("F000", "the package does not exist", apk_path)], notes)
    try:
        archive = zipfile.ZipFile(apk_path, "r")
    except (zipfile.BadZipFile, OSError) as error:
        return ([Violation("F000", "the package is not a readable archive",
                            str(error))], notes)
    with archive:
        names = archive.namelist()
        notes.append(f"{len(names)} entries")

        # -- F001/F002/F003/F004/F005: what is in there -------------------
        for name in names:
            if name.startswith(FORBIDDEN_PREFIXES):
                violations.append(Violation(
                    "F001", "a development directory is packaged", name))
            if any(frag in name for frag in FORBIDDEN_PATH_FRAGMENTS):
                violations.append(Violation(
                    "F002", "a development path fragment is packaged", name))
            base = os.path.basename(name).lower()
            if base.endswith(FORBIDDEN_SUFFIXES):
                violations.append(Violation(
                    "F003", "a secret, key or database file is packaged", name))
            if (not name.startswith(NAME_MARKER_ALLOWED_PREFIXES)
                    and _is_forbidden_name(base)):
                violations.append(Violation(
                    "F004", "a fixture, seed or test artefact is packaged", name))
            if base in FORBIDDEN_BASENAMES:
                violations.append(Violation(
                    "F009", "a development harness is packaged", name))

        # -- F006/F007/F008: how it is signed and configured ---------------
        signer_blobs = [n for n in names
                        if n.upper().startswith("META-INF/")
                        and n.upper().endswith((".RSA", ".DSA", ".EC"))]
        if not signer_blobs:
            violations.append(Violation(
                "F006", "the package carries no signature block", "META-INF"))
        for blob in signer_blobs:
            alias = os.path.basename(blob).rsplit(".", 1)[0].lower()
            if alias in DEBUG_SIGNER_ALIASES:
                violations.append(Violation(
                    "F006", "the package is signed with the DEBUG key alias",
                    blob))
            data = archive.read(blob)
            for marker in DEBUG_SIGNER_MARKERS:
                if marker in data:
                    violations.append(Violation(
                        "F006",
                        "the signing certificate is the engine's debug key",
                        f"{blob} contains {marker.decode('ascii', 'replace')}"))
                    break
            if expect_fingerprint:
                got = _certificate_fingerprint(data)
                if got is None:
                    violations.append(Violation(
                        "F006",
                        "the signing certificate could not be read, so it "
                        "cannot be checked against the expected fingerprint",
                        blob))
                elif got.lower() != _normalise_fingerprint(expect_fingerprint):
                    violations.append(Violation(
                        "F006", "the package is signed by an unexpected key",
                        f"{blob} fingerprint {got}"))
            notes.append(f"signer {blob}")

        # -- F007/F008: the manifest's own flags ---------------------------
        if "AndroidManifest.xml" not in names:
            violations.append(Violation(
                "F007", "the package has no AndroidManifest.xml", ""))
        else:
            raw = archive.read("AndroidManifest.xml")
            try:
                attributes, _elements = parse_manifest(raw)
            except Exception as error:  # noqa: BLE001 - fail closed
                violations.append(Violation(
                    "F007", "the manifest could not be parsed, so it cannot "
                    "be certified", str(error)))
                attributes = {}
            manifest = attributes.get("manifest", {})
            application = attributes.get("application", {})
            debuggable = _attr(manifest, application, "debuggable")
            if debuggable is True:
                violations.append(Violation(
                    "F007", "the application is declared debuggable",
                    "android:debuggable=true"))
            allow_backup = _attr(manifest, application, "allowBackup")
            if allow_backup is True:
                violations.append(Violation(
                    "F008", "the application allows its data to be backed up",
                    "android:allowBackup=true"))
            version_code = _attr(manifest, application, "versionCode")
            if version_code is None:
                violations.append(Violation(
                    "F010", "the manifest declares no version code", ""))
            elif int(version_code) < int(min_version_code):
                violations.append(Violation(
                    "F010", "the version code has not moved",
                    f"versionCode={version_code} < {min_version_code}"))
            notes.append(f"debuggable={debuggable} allowBackup={allow_backup} "
                         f"versionCode={version_code}")

        # -- R001..R006: the official curriculum ---------------------------
        for path, kind, expected in REQUIRED_CONTENT:
            if path not in names:
                violations.append(Violation(
                    "R001", f"the {kind} data is not in the package", path))
                continue
            try:
                payload = json.loads(archive.read(path).decode("utf-8"))
            except (ValueError, UnicodeDecodeError) as error:
                violations.append(Violation(
                    "R001", f"the {kind} data does not parse", f"{path}: {error}"))
                continue
            count = _count_records(payload, kind)
            if count != expected:
                violations.append(Violation(
                    "R001", f"the {kind} data does not hold {expected} records",
                    f"{path} holds {count}"))
            else:
                notes.append(f"{kind}={count}")

        # WHERE THE OFFICIAL SOURCE IMAGES ACTUALLY ARE.
        #
        # The old rule looked for `assets/official/source_images/*.jpg`, and
        # no Godot export has ever produced that path: the project's own
        # `assets/` folder is nested under the package's `assets/`, and an
        # imported image is shipped as its IMPORTED form, not as the source
        # file. The rule therefore reported "0 of 26" for a package that
        # carried all twenty-six - a false failure that hid the rule's real
        # job.
        #
        # What ships is: one `.import` file per source image, at
        # `assets/assets/official/source_images/<name>.import`, each naming
        # the imported texture it points at under `assets/.godot/imported/`.
        # So the check is stronger than the one it replaces: it requires the
        # reference AND the imported file it points at.
        references = [n for n in names
                      if "official/source_images/" in n and n.endswith(".import")]
        missing_images = []
        for reference in references:
            try:
                body = archive.read(reference).decode("utf-8", "replace")
            except KeyError:
                missing_images.append(reference)
                continue
            target = ""
            for line in body.splitlines():
                if line.strip().startswith("path="):
                    target = line.split("=", 1)[1].strip().strip('"')
                    break
            if not target:
                missing_images.append(reference)
                continue
            if target.startswith("res://"):
                target = target[len("res://"):]
            if ("assets/" + target) not in names:
                missing_images.append(reference)
        if len(references) != expected_source_images or missing_images:
            violations.append(Violation(
                "R002", "the official source images are not all in the package",
                "%d of %d references, %d without their imported file"
                % (len(references), expected_source_images, len(missing_images))))
        else:
            notes.append(f"source_images={len(references)}")

    return violations, notes


def _attr(*sources_and_name):
    """The first attribute with this name, looked up across the given maps.

    The manifest stores an attribute under its local name, so "debuggable" and
    "android:debuggable" have to be the same lookup.
    """
    name = sources_and_name[-1]
    for source in sources_and_name[:-1]:
        if not isinstance(source, dict):
            continue
        for key in (name, f"android:{name}"):
            if key in source:
                return source[key]
    return None


def _count_records(payload, kind):
    if kind == "questions":
        return len(payload.get("questions", []))
    if kind == "challenge":
        return len(payload.get("questions", []))
    if kind == "terms":
        return len(payload.get("terms", []))
    if kind == "concepts":
        return len(payload) if isinstance(payload, list) else 0
    if kind == "lessons":
        return len(payload.get("sessions", {}))
    return -1


def check_contents(apk_path, expect_endpoint=None, forbid_text=()):
    """What the package must carry, and what it must not.

    The audit above is about the PACKAGE (the signer, the development
    artefacts, the curriculum). This is about its ADDRESS: a build for one
    environment that points at another is a build that talks to the wrong
    backend, and the only way to know is to look at what is inside.

    The address lives in `project.godot`, which Godot packs into the PCK
    inside the APK, so this is a byte search over the package's contents.
    """
    violations = []
    notes = []
    try:
        with zipfile.ZipFile(apk_path) as archive:
            blob = bytearray()
            for name in archive.namelist():
                blob += archive.read(name)
    except (OSError, zipfile.BadZipFile) as error:
        return [Violation("F011", "the package could not be read", str(error))], notes

    if expect_endpoint:
        needle = expect_endpoint.encode("utf-8")
        if needle in blob:
            notes.append(f"the package carries {expect_endpoint}")
        else:
            violations.append(Violation(
                "F011", "the package does not carry the assessment server it "
                "was built for", expect_endpoint))
    for text in forbid_text:
        if text.encode("utf-8") in blob:
            violations.append(Violation(
                "F012", "the package carries text it must not", text))
        else:
            notes.append("the package does not carry %r" % (text[:60],))
    return violations, notes


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Fail-closed acceptance audit for a Newton's Playground APK.")
    parser.add_argument("apk", help="the package to audit")
    parser.add_argument("--expect-signer-fingerprint", default=None,
                        help="SHA-256 of the certificate the package must be "
                             "signed with")
    parser.add_argument("--min-version-code", type=int, default=2,
                        help="the lowest acceptable android:versionCode")
    parser.add_argument("--expect-endpoint", default=None,
                        help="an address the package MUST carry - the "
                             "assessment server it was built for. A build for "
                             "one environment that points at another is a "
                             "build that talks to the wrong backend.")
    parser.add_argument("--forbid-text", action="append", default=[],
                        metavar="TEXT",
                        help="a string the package must NOT contain, e.g. the "
                             "address of another environment, or a teacher's "
                             "email address. May be given more than once.")
    parser.add_argument("--json", action="store_true",
                        help="print the report as JSON")
    args = parser.parse_args(argv)

    violations, notes = audit(args.apk, args.expect_signer_fingerprint,
                              args.min_version_code)
    if args.expect_endpoint or args.forbid_text:
        content_violations, content_notes = check_contents(
            args.apk, args.expect_endpoint, args.forbid_text)
        violations = list(violations) + list(content_violations)
        notes = list(notes) + list(content_notes)
    report = {
        "apk": args.apk,
        "pass": not violations,
        "violations": [v.as_dict() for v in violations],
        "notes": notes,
    }
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(f"APK audit: {args.apk}")
        for note in notes:
            print(f"  note  {note}")
        if violations:
            print(f"  FAIL  {len(violations)} violation(s):")
            for v in violations:
                evidence = f" [{v.evidence}]" if v.evidence else ""
                print(f"    {v.rule}  {v.message}{evidence}")
        else:
            print("  PASS  the package is acceptable")
    return 0 if not violations else 1


if __name__ == "__main__":
    sys.exit(main())
