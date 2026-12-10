"""Read the package name and version out of a built APK.

The audit reads the manifest already; this asks it for the two attributes a
release note has to state: the package name and the version code.
"""

import os
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import apk_audit  # noqa: E402

apk = sys.argv[1]
with zipfile.ZipFile(apk) as archive:
    attributes, _ = apk_audit.parse_manifest(archive.read("AndroidManifest.xml"))

manifest = attributes.get("manifest", {})
application = attributes.get("application", {})
print("  package     : %s" % manifest.get("package"))
print("  versionCode : %s" % apk_audit._attr(manifest, application, "versionCode"))
print("  versionName : %s" % apk_audit._attr(manifest, application, "versionName"))
print("  debuggable  : %s" % apk_audit._attr(manifest, application, "debuggable"))
print("  allowBackup : %s" % apk_audit._attr(manifest, application, "allowBackup"))
