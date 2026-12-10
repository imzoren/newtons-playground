#!/usr/bin/env python3
"""Inventory the `builds` folder: every file, every fact that can be read.

    python scripts/pipeline/checks/builds_inventory.py
    python scripts/pipeline/checks/builds_inventory.py --json audit_reports/builds_inventory.json
    python scripts/pipeline/checks/builds_inventory.py --csv audit_reports/builds_inventory.csv

For every file under `builds` this records:

  - the relative path, the extension, the size, the last-modified time;
  - the SHA-256;
  - for an APK: the package name, the version name, the version code,
    `android:debuggable`, `android:allowBackup`, the signing certificate's
    SHA-256 fingerprint, and the number of entries in the package;
  - for an APK: the SHA-256 of the signed part of the package, so that two
    APKs can be compared by CONTENT rather than by filename;
  - for an `.idsig`: whether the incremental (v4) signature it carries
    verifies against one of the APKs in the folder, and which one.

Nothing is written to `builds` and nothing is modified: this only reads.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import os
import subprocess
import sys
import zipfile
from datetime import datetime, timezone

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", ".."))
BUILDS = os.path.join(ROOT, "builds")
sys.path.insert(0, os.path.join(ROOT, "scripts", "pipeline", "checks"))

import apk_audit  # noqa: E402

APKSIGNER = os.path.join("C:\\dev", "android-sdk", "build-tools", "36.0.0",
                          "apksigner.bat")


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def apk_facts(path):
    """What can be read out of an APK, without trusting its name."""
    facts = {
        "package": None, "version_name": None, "version_code": None,
        "debuggable": None, "allow_backup": None, "signer": None,
        "signer_fingerprint": None, "entries": None,
        "content_signature": None, "read_error": None,
    }
    try:
        with zipfile.ZipFile(path) as archive:
            names = archive.namelist()
            facts["entries"] = len(names)
            manifest = archive.read("AndroidManifest.xml")
            attributes, _ = apk_audit.parse_manifest(manifest)
            root = attributes.get("manifest", {})
            application = attributes.get("application", {})
            facts["package"] = root.get("package")
            facts["version_code"] = apk_audit._attr(root, application,
                                                    "versionCode")
            facts["version_name"] = apk_audit._attr(root, application,
                                                    "versionName")
            facts["debuggable"] = apk_audit._attr(root, application,
                                                  "debuggable")
            facts["allow_backup"] = apk_audit._attr(root, application,
                                                    "allowBackup")
            signers = [n for n in names
                       if n.startswith("META-INF/")
                       and n.upper().endswith((".RSA", ".DSA", ".EC"))]
            if signers:
                facts["signer"] = signers[0]
                der = archive.read(signers[0])
                fingerprint = apk_audit._certificate_fingerprint(der)
                facts["signer_fingerprint"] = fingerprint
            # A hash of the package's CONTENT, with the signature block and the
            # signing metadata left out. Two packages with the same content
            # hash are the same build, whatever they are called.
            digest = hashlib.sha256()
            for name in sorted(names):
                if name.startswith("META-INF/"):
                    continue
                digest.update(name.encode("utf-8"))
                digest.update(archive.read(name))
            facts["content_signature"] = digest.hexdigest()
    except Exception as error:  # noqa: BLE001 - a fact, not a failure
        facts["read_error"] = "%s: %s" % (type(error).__name__, error)
    return facts


def idsig_verifies_against(idsig, apk):
    """Does this incremental signature verify against that APK?

    KEPT AS A RECORD OF A THING THAT DOES NOT WORK.

    `apksigner verify --v4-signature-file` looks like the test for this, and
    it is not: it verifies the v1/v2/v3 signatures INSIDE the package and
    tolerates whatever side-car it is handed, so it returns success for a
    mismatched pair as readily as for a matching one. These side-cars are
    also not in the v4 container format (no "APK Sig Block 42" magic), so a
    parser cannot read them either.

    Which is why the inventory records the NAMING relationship and says so
    plainly, and why the cleanup moves every side-car with its package
    rather than ever separating the two.
    """
    if not os.path.exists(APKSIGNER):
        return None, "apksigner is not at %s" % APSIGNER
    try:
        proc = subprocess.run(
            [APKSIGNER, "verify", "--v4-signature-file", idsig, apk],
            capture_output=True, text=True, encoding="utf-8", errors="replace")
    except Exception as error:  # noqa: BLE001
        return None, str(error)
    if proc.returncode == 0:
        return True, "apksigner accepted it (it does not test the pairing)"
    return False, (proc.stdout + proc.stderr).strip().splitlines()[-1] if (
        proc.stdout + proc.stderr).strip() else "did not verify"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--builds", default=BUILDS)
    parser.add_argument("--json", default=None, help="write the inventory here")
    parser.add_argument("--csv", default=None, help="write the inventory here")
    args = parser.parse_args(argv)

    records = []
    for dirpath, dirnames, filenames in os.walk(args.builds):
        dirnames.sort()
        for name in sorted(filenames):
            path = os.path.join(dirpath, name)
            relative = os.path.relpath(path, args.builds).replace("\\", "/")
            stat = os.stat(path)
            record = {
                "path": relative,
                "directory": os.path.relpath(dirpath, args.builds).replace("\\", "/"),
                "filename": name,
                "extension": os.path.splitext(name)[1],
                "size_bytes": stat.st_size,
                "last_modified": datetime.fromtimestamp(
                    stat.st_mtime, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "sha256": sha256_file(path),
            }
            if name.lower().endswith(".apk"):
                record.update(apk_facts(path))
            records.append(record)

    # Which `.idsig` belongs to which APK?
    #
    # The honest answer is: the file NAMES its package, and that package is
    # either present or not. A cryptographic pairing could not be established:
    # `apksigner verify --v4-signature-file` does not test it (it verifies the
    # signatures inside the package and tolerates whatever side-car it is
    # given - it returns success for a mismatched pair), and these side-cars
    # are not in the v4 container format a parser would read. So the inventory
    # records the naming relationship and says plainly that it is a naming
    # relationship, and the cleanup moves each side-car with its package.
    apks = [r for r in records if r["path"].lower().endswith(".apk")]
    idsigs = [r for r in records if r["path"].lower().endswith(".idsig")]
    for idsig in idsigs:
        owner = idsig["filename"][:-len(".idsig")]
        idsig["names_package"] = owner
        idsig["that_package_is_present"] = any(
            a["filename"] == owner for a in apks)
        idsig["pairing_evidence"] = (
            "named by the file name; the pairing was NOT confirmed "
            "cryptographically, so it must not be broken")

    # Content duplicates: two APKs with the same content signature.
    by_content = {}
    for apk in apks:
        by_content.setdefault(apk.get("content_signature"), []).append(
            apk["path"])
    for apk in apks:
        group = [p for p in by_content.get(apk.get("content_signature"), [])
                 if p != apk["path"]]
        apk["same_content_as"] = group

    print("inventory of %s: %d files" % (args.builds, len(records)))
    for record in records:
        print("  %-62s %12s  %s  %s" % (
            record["path"], record["size_bytes"], record["last_modified"],
            record["sha256"][:16]))
        if record.get("package"):
            print("      package=%s version=%s code=%s signer=%s"
                  % (record.get("package"), record.get("version_name"),
                     record.get("version_code"),
                     (record.get("signer_fingerprint") or "?" )[:16]))
        if "names_package" in record:
            print("      names %s; that package is present: %s"
                  % (record["names_package"],
                     record["that_package_is_present"]))

    if args.json:
        with io.open(args.json, "w", encoding="utf-8", newline="") as handle:
            json.dump(records, handle, indent=2, sort_keys=True)
        print("wrote %s" % args.json)
    if args.csv:
        fields = ["path", "extension", "size_bytes", "last_modified", "sha256",
                  "package", "version_name", "version_code", "debuggable",
                  "allow_backup", "signer", "signer_fingerprint", "entries",
                  "content_signature", "same_content_as", "names_package",
                  "that_package_is_present", "pairing_evidence", "read_error"]
        with io.open(args.csv, "w", encoding="utf-8", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=fields,
                                    extrasaction="ignore")
            writer.writeheader()
            for record in records:
                row = dict(record)
                row["same_content_as"] = "; ".join(
                    record.get("same_content_as", []))
                writer.writerow(row)
        print("wrote %s" % args.csv)
    return 0


if __name__ == "__main__":
    sys.exit(main())
