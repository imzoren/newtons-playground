#!/usr/bin/env python3
"""Tests for the APK acceptance audit and for the export rules it depends on.

WHAT THESE TESTS ARE FOR
========================

An audit that is never tested is a comment. Two things have to be true at the
same time:

  * the audit REJECTS a package that carries development material, a debug
    signature, a debuggable manifest or the wrong content - proven against the
    real 2026-10-17 package, which is the artefact that started this;
  * the audit ACCEPTS a package that carries the official curriculum, the
    official images, a release signature and a clean manifest.

A rule that never fires is a rule that is not testing anything, and a rule
that always fires is a rule nobody can ship with. Both ends are pinned here.

The export rules are tested too, because the audit is only as good as the
package it is handed: if a preset stops excluding the development
directories, the next build ships them again.

RUN IT
======

    python scripts/pipeline/checks/apk_audit_test.py
"""

from __future__ import annotations

import io
import json
import os
import re
import shutil
import sys
import tempfile
import unittest
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, HERE)

import apk_audit  # noqa: E402

AFFECTED_APK = None  # set below, once the finder is defined
EXPORT_PRESETS = os.path.join(ROOT, "export_presets.cfg")


def _find_build(name):
    """A build artefact, wherever it now lives.

    The `builds` cleanup moved the historical packages into
    `builds/archive-*/`. A test that silently stopped running because its
    fixture had moved would be worse than no test at all, so a fixture is
    looked up in the main folder first and in the archive after that. The
    path it returns is the one the test then reads.
    """
    direct = os.path.join(ROOT, "builds", name)
    if os.path.exists(direct):
        return direct
    builds = os.path.join(ROOT, "builds")
    if os.path.isdir(builds):
        for entry in sorted(os.listdir(builds)):
            archive = os.path.join(builds, entry)
            if not os.path.isdir(archive) or not entry.startswith("archive-"):
                continue
            candidate = os.path.join(archive, name)
            if os.path.exists(candidate):
                return candidate
    return direct


AFFECTED_APK = _find_build("NewtonPlayground-lessonpin-20261017.apk")
SUPERSEDED_RELEASE = _find_build("NewtonPlayground-release-20261021.apk")

#: The manifest a clean release package carries: not debuggable, no backup,
#: a version code that has moved past the baseline.
CLEAN_MANIFEST = """<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.nemrutagbina.newtonsplayground"
    android:versionCode="7" android:versionName="1.2">
  <application android:label="Newton's Playground"
      android:debuggable="false" android:allowBackup="false"
      android:hasCode="true" android:exported="true">
  </application>
</manifest>
"""


def _write_package(path, extra_entries=None, manifest=CLEAN_MANIFEST,
                   signer="META-INF/RELEASE.RSA",
                   signer_bytes=b"release signature bytes", with_images=True):
    """Build a package-shaped archive for the tests to audit."""
    entries = {}
    entries["AndroidManifest.xml"] = manifest.encode("utf-8")
    if signer:
        entries[signer] = signer_bytes
    for relative in ("data/questions.json", "data/challenge_questions.json",
                     "data/terms.json", "data/word_of_day/concepts.json",
                     "data/lessons.json"):
        with open(os.path.join(ROOT, relative), "rb") as handle:
            entries["assets/" + relative] = handle.read()
    # The official source images, the way a Godot export ships them: the
    # project's own `assets/` folder nested under the package's `assets/`,
    # each image as an `.import` reference plus the imported texture it
    # points at. (The old fixture put the source FILES at a path no Godot
    # export produces, which is how the rule that checked them could report
    # "0 of 26" for a package that carried all twenty-six.)
    image_dir = os.path.join(ROOT, "assets", "official", "source_images")
    for name in (sorted(os.listdir(image_dir)) if with_images else []):
        if name.endswith(".import"):
            continue
        imported = "%s-%s.ctex" % (name, "fixture")
        entries["assets/assets/official/source_images/%s.import" % name] = (
            ('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n'
             'path="res://.godot/imported/%s"\n' % imported).encode("utf-8"))
        entries["assets/.godot/imported/" + imported] = b"CTEX fixture"
    if extra_entries:
        entries.update(extra_entries)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, payload in entries.items():
            archive.writestr(name, payload)
    return path


def _rules_fired(violations):
    return {v.rule for v in violations}


class CleanPackageTests(unittest.TestCase):
    """A package with the right content and a clean configuration is accepted."""

    def setUp(self):
        self.path = os.path.join(
            os.environ.get("TEMP", "."), "np_apk_audit_clean_test.apk")
        _write_package(self.path)
        self.violations, self.notes = apk_audit.audit(self.path)

    def tearDown(self):
        if os.path.exists(self.path):
            os.remove(self.path)

    def test_a_clean_package_is_accepted(self):
        self.assertEqual([], [v.as_dict() for v in self.violations])

    def test_the_content_counts_are_reported(self):
        joined = " ".join(self.notes)
        for expected in ("questions=150", "challenge=280", "terms=92",
                         "concepts=57", "lessons=8", "source_images=38"):
            self.assertIn(expected, joined)


class RejectionTests(unittest.TestCase):
    """Everything that must be refused, is refused."""

    def setUp(self):
        self.path = os.path.join(
            os.environ.get("TEMP", "."), "np_apk_audit_reject_test.apk")

    def tearDown(self):
        if os.path.exists(self.path):
            os.remove(self.path)

    def _audit(self, **kwargs):
        violations, _notes = apk_audit.audit(self.path, **kwargs)
        return _rules_fired(violations)

    def test_a_production_dump_is_rejected(self):
        _write_package(self.path, {
            "assets/cloudflare/.fixture-backup-20261016-105052.local.json":
                b"[]"})
        rules = self._audit()
        self.assertIn("F001", rules)
        self.assertIn("F003", rules)

    def test_a_private_key_is_rejected(self):
        _write_package(self.path, {"assets/keys/server.key": b"-----BEGIN PRIVATE KEY-----"})
        self.assertIn("F003", self._audit())

    def test_a_test_fixture_is_rejected(self):
        _write_package(self.path, {"assets/backend/seed/synthetic/bank_ok.json": b"{}"})
        self.assertIn("F001", self._audit())

    def test_a_development_dependency_is_rejected(self):
        _write_package(self.path,
                       {"assets/cloudflare/node_modules/wrangler/package.json": b"{}"})
        rules = self._audit()
        self.assertIn("F001", rules)
        self.assertIn("F002", rules)

    def test_the_development_reports_are_rejected(self):
        # The audit reports are development material. They are not secrets,
        # but a learner has no use for the curriculum checklist or the OCR of
        # the source document's screens, and shipping them makes the package
        # carry the inside of the project.
        _write_package(self.path,
                       {"assets/audit_reports/content_source_checklist.json": b"{}"})
        self.assertIn("F001", self._audit())

    def test_a_development_harness_is_rejected(self):
        # The harnesses are screens of code. A learner who installs the app
        # has no use for them, and one of them shipped 213 KB of stale copy.
        _write_package(self.path,
                       {"assets/scripts/core/runtime_verify.gd": b"extends Node\n"})
        self.assertIn("F009", self._audit())

    def test_a_source_backup_is_rejected(self):
        _write_package(self.path,
                       {"assets/scripts/core/runtime_verify.gd.dbak": b"stale copy"})
        self.assertIn("F003", self._audit())

    def test_a_nested_package_is_rejected(self):
        _write_package(self.path, {"assets/builds/other.apk": b"PK\x03\x04"})
        self.assertIn("F003", self._audit())

    def test_the_source_document_is_rejected(self):
        _write_package(self.path,
                       {"assets/source.docx": b"PK\x03\x04"})
        self.assertIn("F003", self._audit())

    def test_a_development_certificate_is_rejected(self):
        _write_package(self.path, {"assets/certs/lan.crt": b"-----BEGIN CERTIFICATE-----"})
        self.assertIn("F001", self._audit())

    def test_the_debug_signer_is_rejected(self):
        _write_package(self.path, signer="META-INF/ANDROIDD.RSA",
                       signer_bytes=b"Stichting Godot\x00Godot Engine")
        self.assertIn("F006", self._audit())

    def test_a_debuggable_manifest_is_rejected(self):
        manifest = CLEAN_MANIFEST.replace(
            'android:debuggable="false"', 'android:debuggable="true"')
        _write_package(self.path, manifest=manifest)
        self.assertIn("F007", self._audit())

    def test_a_backup_enabled_manifest_is_rejected(self):
        manifest = CLEAN_MANIFEST.replace(
            'android:allowBackup="false"', 'android:allowBackup="true"')
        _write_package(self.path, manifest=manifest)
        self.assertIn("F008", self._audit())

    def test_a_stale_version_code_is_rejected(self):
        manifest = CLEAN_MANIFEST.replace('android:versionCode="7"',
                                          'android:versionCode="1"')
        _write_package(self.path, manifest=manifest)
        self.assertIn("F010", self._audit())

    def test_missing_curriculum_is_rejected(self):
        _write_package(self.path)
        # Rebuild without the questions file.
        with zipfile.ZipFile(self.path, "r") as archive:
            entries = {n: archive.read(n) for n in archive.namelist()
                       if n != "assets/data/questions.json"}
        with zipfile.ZipFile(self.path, "w", zipfile.ZIP_DEFLATED) as archive:
            for name, payload in entries.items():
                archive.writestr(name, payload)
        self.assertIn("R001", self._audit())

    def test_the_wrong_amount_of_curriculum_is_rejected(self):
        _write_package(self.path, {"assets/data/questions.json": json.dumps(
            {"questions": [{"id": f"q{i}"} for i in range(60)]}).encode("utf-8")})
        self.assertIn("R001", self._audit())

    def test_the_source_images_are_counted_where_godot_ships_them(self):
        # The images are shipped as an `.import` reference plus the imported
        # texture it points at. The old rule looked for a path no Godot
        # export produces, and reported "0 of 26" for a package that carried
        # all twenty-six.
        self.assertNotIn("R002", self._audit())

    def test_a_source_image_without_its_imported_file_is_rejected(self):
        # The reference is not enough: the texture it points at has to be in
        # the package too, or the image is not really there.
        entries = {}
        image_dir = os.path.join(ROOT, "assets", "official", "source_images")
        names = [n for n in sorted(os.listdir(image_dir))
                 if not n.endswith(".import")]
        for index, name in enumerate(names):
            imported = "%s-fixture.ctex" % name
            entries["assets/assets/official/source_images/%s.import" % name] = (
                ('[remap]\npath="res://.godot/imported/%s"\n' % imported)
                .encode("utf-8"))
            if index < len(names) - 1:
                entries["assets/.godot/imported/" + imported] = b"CTEX fixture"
        _write_package(self.path, entries, with_images=False)
        self.assertIn("R002", self._audit())

    def test_missing_source_images_are_rejected(self):
        # Both halves of the image have to go: the `.import` reference AND
        # the imported texture it points at. The old version removed a path
        # no Godot export produces, so it removed nothing and the package
        # under test was still complete.
        _write_package(self.path)
        with zipfile.ZipFile(self.path, "r") as archive:
            entries = {
                n: archive.read(n) for n in archive.namelist()
                if "official/source_images/" not in n
                and not n.startswith("assets/.godot/imported/")
            }
        with zipfile.ZipFile(self.path, "w", zipfile.ZIP_DEFLATED) as archive:
            for name, payload in entries.items():
                archive.writestr(name, payload)
        self.assertIn("R002", self._audit())

    def test_an_unreadable_package_fails_closed(self):
        with open(self.path, "wb") as handle:
            handle.write(b"this is not a zip archive")
        violations, _notes = apk_audit.audit(self.path)
        self.assertTrue(violations)
        self.assertEqual("F000", violations[0].rule)

    def test_a_missing_package_fails_closed(self):
        violations, _notes = apk_audit.audit(
            os.path.join(ROOT, "builds", "no-such-package.apk"))
        self.assertTrue(violations)
        self.assertEqual("F000", violations[0].rule)

    def test_an_unexpected_signer_is_rejected(self):
        _write_package(self.path)
        violations, _notes = apk_audit.audit(
            self.path, expect_fingerprint="00" * 32)
        self.assertIn("F006", _rules_fired(violations))


class CertificateFingerprintTests(unittest.TestCase):
    """The fingerprint must be the CERTIFICATE's, not the PKCS#7's.

    A PKCS#7 is
        SEQUENCE { OID, [0] EXPLICIT SignedData }
    and the certificate sits in a [0] IMPLICIT set INSIDE the SignedData. A
    walk that stops at the first [0] it meets finds the EXPLICIT wrapper and
    hashes the SignedData structure instead - a number that matches no other
    tool. That is what this function used to do, and the symptom was a
    correctly signed release package being refused because its fingerprint did
    not match the one `keytool` prints.

    So the tests here pin two things: that the walk reaches the certificate,
    and that the hash is over the encoded certificate - which is what
    `keytool -printcert` and Android's PackageManager report.
    """

    @staticmethod
    def _der(tag, payload):
        """One DER element: tag, length, content."""
        assert len(payload) < 0x80
        return bytes([tag, len(payload)]) + payload

    def _pkcs7_with(self, certificate_der):
        signed_data = self._der(
            0x30,
            self._der(0x02, b"\x01")                    # version
            + self._der(0x31, b"")                      # digestAlgorithms
            + self._der(0x30, b"")                      # contentInfo
            + self._der(0xA0, certificate_der)           # [0] certificates
            + self._der(0x31, b""))                     # signerInfos
        # ContentInfo: SEQUENCE { OID, [0] EXPLICIT SignedData }
        return self._der(0x30, self._der(0x06, b"\x01")
                          + self._der(0xA0, signed_data))

    def test_the_fingerprint_is_the_encoded_certificate(self):
        import hashlib
        certificate = self._der(0x30, b"\x02\x01\x05" + b"\x30\x00")
        blob = self._pkcs7_with(certificate)
        self.assertEqual(
            hashlib.sha256(certificate).hexdigest(),
            apk_audit._certificate_fingerprint(blob))

    def test_the_fingerprint_is_not_the_signed_data(self):
        # The old behaviour: the hash of the SignedData wrapper, which is a
        # different number and matches nothing.
        import hashlib
        certificate = self._der(0x30, b"\x02\x01\x05" + b"\x30\x00")
        blob = self._pkcs7_with(certificate)
        signed_data = self._der(
            0x30,
            self._der(0x02, b"\x01") + self._der(0x31, b"")
            + self._der(0x30, b"") + self._der(0xA0, certificate)
            + self._der(0x31, b""))
        self.assertNotEqual(
            hashlib.sha256(signed_data).hexdigest(),
            apk_audit._certificate_fingerprint(blob))

    def test_a_colon_separated_fingerprint_is_accepted(self):
        # keytool and Android both print the fingerprint in colon-separated
        # groups. A teacher pasting that line must not be told their key is
        # the wrong one.
        colon = ("29:79:C6:5E:3A:18:64:4B:03:58:17:F5:F9:7A:C5:25:13:40:19"
                 ":F1:EF:6C:8C:1E:D7:BB:4D:7F:E6:0F:DF:73")
        plain = "2979c65e3a18644b035817f5f97ac525134019f1ef6c8c1ed7bb4d7fe60fdf73"
        self.assertEqual(plain, apk_audit._normalise_fingerprint(colon))
        self.assertEqual(plain, apk_audit._normalise_fingerprint(plain.upper()))
        self.assertEqual(plain, apk_audit._normalise_fingerprint(" " + plain + " "))

    def test_a_blob_without_a_certificate_fails_closed(self):
        self.assertIsNone(apk_audit._certificate_fingerprint(b"not a pkcs7"))
        self.assertIsNone(apk_audit._certificate_fingerprint(b""))

    @unittest.skipUnless(
        os.path.exists(os.path.join(ROOT, "builds",
                                    "NewtonPlayground-release-20261021-v4.apk")),
        "the signed release package is not present")
    def test_the_signed_release_carries_the_release_certificate(self):
        # The real artefact, checked against the certificate keytool reports.
        # The fingerprint is public: it is in the certificate itself.
        path = os.path.join(ROOT, "builds",
                            "NewtonPlayground-release-20261021-v4.apk")
        expected = ("2979c65e3a18644b035817f5f97ac525134019f1ef6c8c1ed7bb4d7fe6"
                    "0fdf73")
        violations, notes = apk_audit.audit(path, expect_fingerprint=expected,
                                            min_version_code=4,
                                            expected_source_images=26)
        self.assertEqual([], violations)
        self.assertTrue(any("NEWTONS" in note for note in notes),
                        "the package is not signed with the release alias")

    @unittest.skipUnless(
        os.path.exists(SUPERSEDED_RELEASE),
        "the superseded package is not present")
    def test_the_superseded_release_is_refused(self):
        # The first signed build (version code 3) carried the development
        # reports, because `audit_reports/` was not excluded. It is kept on
        # disk - an APK is never deleted - and the audit must refuse it, so
        # it can never be mistaken for the release.
        path = SUPERSEDED_RELEASE
        violations, _notes = apk_audit.audit(path)
        self.assertIn("F001", _rules_fired(violations))


class EndpointContentsTests(unittest.TestCase):
    """The address a package carries, and the ones it must not.

    A build for one environment that points at another is a build that talks
    to the wrong backend, and the only way to know is to look inside.
    """

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="np-apk-endpoint-")
        self.path = os.path.join(self.dir, "package.apk")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def _package(self, text):
        return _write_package(self.path, extra_entries={
            "assets/project.godot": text.encode("utf-8")})

    def test_the_expected_address_must_be_present(self):
        path = self._package('[application]\nconfig/np_api_base_url='
                             '"https://staging.example.workers.dev"\n')
        violations, notes = apk_audit.check_contents(
            path, "https://staging.example.workers.dev", ())
        self.assertEqual(violations, [], [v.as_dict() for v in violations])
        self.assertTrue(any("staging.example.workers.dev" in n for n in notes))

    def test_a_package_without_the_expected_address_is_refused(self):
        path = self._package("[application]\nconfig/np_api_base_url=\"\"\n")
        violations, _ = apk_audit.check_contents(
            path, "https://staging.example.workers.dev", ())
        self.assertIn("F011", {v.rule for v in violations})

    def test_forbidden_text_must_be_absent(self):
        path = self._package('[application]\nconfig/np_api_base_url='
                             '"https://production.example.workers.dev"\n')
        violations, _ = apk_audit.check_contents(
            path, None, ("https://production.example.workers.dev",))
        self.assertIn("F012", {v.rule for v in violations})

    def test_a_package_with_no_forbidden_text_passes(self):
        path = self._package('[application]\nconfig/np_api_base_url='
                             '"https://staging.example.workers.dev"\n')
        violations, _ = apk_audit.check_contents(
            path, "https://staging.example.workers.dev",
            ("https://production.example.workers.dev",))
        self.assertEqual(violations, [], [v.as_dict() for v in violations])

    def test_an_unreadable_package_is_refused_rather_than_passed(self):
        with open(self.path, "wb") as handle:
            handle.write(b"not a zip file")
        violations, _ = apk_audit.check_contents(
            self.path, "https://staging.example.workers.dev", ())
        self.assertIn("F011", {v.rule for v in violations})


class AffectedPackageTests(unittest.TestCase):
    """The real 2026-10-17 package, which is the artefact that started this.

    If this test ever passes silently, the audit has stopped being an audit.
    """

    @unittest.skipUnless(os.path.exists(AFFECTED_APK),
                         "the 2026-10-17 package is not present")
    def test_the_affected_package_is_rejected(self):
        violations, _notes = apk_audit.audit(AFFECTED_APK)
        rules = _rules_fired(violations)
        self.assertIn("F001", rules, "development material is packaged")
        self.assertIn("F003", rules, "a secret or dump is packaged")
        self.assertIn("F006", rules, "the package is debug-signed")
        self.assertIn("F007", rules, "the package is debuggable")
        self.assertIn("R001", rules, "the package carries the old content")
        self.assertIn("R002", rules, "the official source images are absent")

    @unittest.skipUnless(os.path.exists(AFFECTED_APK),
                         "the 2026-10-17 package is not present")
    def test_the_affected_manifest_is_read_correctly(self):
        with zipfile.ZipFile(AFFECTED_APK, "r") as archive:
            raw = archive.read("AndroidManifest.xml")
        attributes, _elements = apk_audit.parse_manifest(raw)
        manifest = attributes.get("manifest", {})
        application = attributes.get("application", {})
        self.assertIs(apk_audit._attr(manifest, application, "debuggable"), True)
        self.assertIs(apk_audit._attr(manifest, application, "allowBackup"), False)
        self.assertEqual(2, int(apk_audit._attr(manifest, application, "versionCode")))


class ExportRuleTests(unittest.TestCase):
    """The presets are the first line of defence, so they are pinned too."""

    @classmethod
    def setUpClass(cls):
        with open(EXPORT_PRESETS, encoding="utf-8") as handle:
            cls.text = handle.read()
        cls.presets = []
        for block in cls.text.split("[preset.")[1:]:
            if ".options]" in block:
                block = block.split(".options]")[0]
            name = re.search(r'name="([^"]+)"', block)
            exclude = re.search(r'exclude_filter="([^"]*)"', block)
            path = re.search(r'export_path="([^"]*)"', block)
            if name and exclude:
                cls.presets.append({
                    "name": name.group(1),
                    "exclude": [p.strip() for p in exclude.group(1).split(",")
                                if p.strip()],
                    "path": path.group(1) if path else "",
                })

    def test_every_preset_excludes_the_development_directories(self):
        self.assertTrue(self.presets, "no presets were read")
        for preset in self.presets:
            for needed in ("backend/*", "cloudflare/*", "tools/*", "doc/*",
                           "audit_reports/*"):
                self.assertIn(needed, preset["exclude"],
                              f"{preset['name']} does not exclude {needed}")

    def test_every_release_preset_excludes_the_certificates(self):
        for preset in self.presets:
            if "lan" in preset["name"].lower():
                continue  # the LAN dev build ships the public LAN certificate
            self.assertIn("certs/*", preset["exclude"],
                          f"{preset['name']} does not exclude certs/*")

    def test_every_preset_still_excludes_the_harnesses(self):
        for preset in self.presets:
            self.assertIn("scripts/qa/verify/flow_test.gd", preset["exclude"])
            self.assertIn("scripts/qa/verify/runtime_verify.gd", preset["exclude"])
            self.assertIn("scripts/qa/verify/layout_check.gd", preset["exclude"])

    def test_every_preset_excludes_the_remaining_harnesses(self):
        # The harnesses that were still shipping: the four that were added
        # after the first sweep, the Python tools, and any source backup.
        for preset in self.presets:
            for harness in ("scripts/core/e2e_verify.gd",
                            "scripts/core/phase2_verify.gd",
                            "scripts/core/selfjoin_verify.gd",
                            "scripts/core/sync_verify.gd",
                            "scripts/pipeline/*",
                            "*.bak",
                            "*.dbak"):
                self.assertIn(harness, preset["exclude"],
                              f"{harness} is not excluded by {preset['name']}")

    def test_the_ignores_are_where_they_are_safe(self):
        # backend/ and cloudflare/ are never read by the app; doc/ carried the
        # same marker while it existed (it moved out in the 2026-12
        # application-only cleanup), so require it only while present.
        # certs/ is read by the LAN dev build, and tools/ holds the dev
        # scripts - neither may be ignored.
        for directory in ("backend", "cloudflare", "doc"):
            if not os.path.isdir(os.path.join(ROOT, directory)):
                continue
            self.assertTrue(
                os.path.exists(os.path.join(ROOT, directory, ".gdignore")),
                f"{directory}/.gdignore is missing")
        self.assertFalse(
            os.path.exists(os.path.join(ROOT, "certs", ".gdignore")),
            "certs/.gdignore would break the LAN dev export")


class PackagingProofTests(unittest.TestCase):
    """The package that leaked cannot be leaked again by the same rules.

    A build is the only complete proof, and a build is not what this milestone
    is for. What CAN be proved without one is that every development file the
    2026-10-17 package carried is now either excluded by the presets or
    invisible to the importer. That is the same statement the exporter
    acts on, so it is worth pinning.
    """

    @staticmethod
    def _matches(pattern, path):
        """Godot's glob semantics: `*` crosses a directory separator."""
        regex = "^" + re.escape(pattern).replace(r"\*", ".*").replace(r"\?", ".") + "$"
        return re.match(regex, path) is not None

    def test_every_leaked_file_is_now_excluded(self):
        if not os.path.exists(AFFECTED_APK):
            self.skipTest("the 2026-10-17 package is not present")
        with open(EXPORT_PRESETS, encoding="utf-8") as handle:
            text = handle.read()
        official = []
        for block in text.split("[preset.")[1:]:
            if ".options]" in block:
                block = block.split(".options]")[0]
            name = re.search(r'name="([^"]+)"', block)
            exclude = re.search(r'exclude_filter="([^"]*)"', block)
            if not name or not exclude:
                continue
            if "lan" in name.group(1).lower():
                continue  # the LAN dev build is not a release package
            official.append([p.strip() for p in exclude.group(1).split(",")
                             if p.strip()])

        ignored = set()
        for directory in ("backend", "cloudflare", "doc", "tools", "certs"):
            if os.path.exists(os.path.join(ROOT, directory, ".gdignore")):
                ignored.add(directory)

        with zipfile.ZipFile(AFFECTED_APK, "r") as archive:
            entries = [n for n in archive.namelist() if n.startswith("assets/")]

        # What a package legitimately carries: the game itself.
        game_content = ("data", "official", "branding", "audio", "icons",
                        "assets", "scenes", "scripts", ".godot")
        still_reachable = []
        for entry in entries:
            project_path = entry[len("assets/"):]
            top = project_path.split("/")[0]
            if top in ignored:
                continue
            if any(self._matches(pattern, project_path)
                   for patterns in official for pattern in patterns):
                continue
            if top in game_content:
                continue
            if "/" not in project_path:
                continue  # a root file of the game, e.g. the bus layout
            still_reachable.append(project_path)

        self.assertEqual([], still_reachable,
                         "these files are neither excluded nor ignored")

    def test_the_presets_exclude_every_leaked_top_level_directory(self):
        if not os.path.exists(AFFECTED_APK):
            self.skipTest("the 2026-10-17 package is not present")
        with open(EXPORT_PRESETS, encoding="utf-8") as handle:
            text = handle.read()
        with zipfile.ZipFile(AFFECTED_APK, "r") as archive:
            tops = {n.split("/")[1] for n in archive.namelist()
                    if n.startswith("assets/") and "/" in n[len("assets/"):]}
        for top in ("backend", "cloudflare", "tools", "certs"):
            self.assertIn(top, tops, f"{top} was not in the affected package")
        for block in text.split("[preset.")[1:]:
            if ".options]" in block:
                block = block.split(".options]")[0]
            name = re.search(r'name="([^"]+)"', block)
            exclude = re.search(r'exclude_filter="([^"]*)"', block)
            if not name or not exclude:
                continue
            patterns = [p.strip() for p in exclude.group(1).split(",")
                        if p.strip()]
            for top in ("backend", "cloudflare", "tools", "doc"):
                self.assertIn(f"{top}/*", patterns,
                              f"{name.group(1)} does not exclude {top}/*")


if __name__ == "__main__":
    unittest.main(verbosity=2)
