# Adds the Android Keystore plugin to the Godot Android build template.
#
# WHY THIS SCRIPT EXISTS
# ======================
#
# The plugin's SOURCE is versioned with the project, in `tools/android/keystore`
# - because `/android/` is git-ignored: it holds the Godot Android build
# TEMPLATE, which is installed from `android_source.zip` and can be replaced
# at any time by "Install Android Build Template" in the editor. Anything
# written only into `android/build/` would vanish the next time the template is
# reinstalled, and would never have been reviewed.
#
# So the source lives in the repository, and this script makes TWO changes to
# the template:
#
# 1. `android/build/build.gradle` gains one line, so the source directory is
#    part of the build:
#
#        main.java.srcDirs += ['../../tools/android/keystore']
#
# 2. `android/build/src/main/AndroidManifest.xml` gains one entry, so the
#    engine knows to load the plugin at all:
#
#        <meta-data android:name="org.godotengine.plugin.v2.Keystore"
#                   android:value="org.godotengine.godot.plugin.KeystorePlugin" />
#
#    Without this the class is in the APK but nothing ever instantiates it:
#    Godot reads this meta-data at startup, instantiates the class named in
#    it, and registers it under the name after the prefix - which is the name
#    GDScript asks for with `Engine.has_singleton("Keystore")`. The name in the
#    meta-data and the name the plugin returns from `getPluginName()` have to
#    agree, or the engine refuses the plugin.
#
# The script is IDEMPOTENT: running it twice changes nothing, and running it
# after a template reinstall restores the plugin.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\install_android_keystore_plugin.ps1
#   powershell -ExecutionPolicy Bypass -File tools\install_android_keystore_plugin.ps1 -Check
#
# -Check reports whether the plugin is wired in and exits non-zero if it is not.

param(
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$gradleFile = Join-Path $root 'android\build\build.gradle'
$manifestFile = Join-Path $root 'android\build\src\main\AndroidManifest.xml'

$srcDirMarker = "main.java.srcDirs += ['../../tools/android/keystore']"
$pluginName = 'Keystore'
$pluginClass = 'org.godotengine.godot.plugin.KeystorePlugin'
$metaName = "org.godotengine.plugin.v2.$pluginName"
$metaMarker = "android:name=`"$metaName`""

if (-not (Test-Path $gradleFile)) {
    Write-Output "no Android build template at $gradleFile"
    Write-Output "install it from the Godot editor (Project > Install Android Build Template) and run this again"
    exit 2
}

# ------------------------------------------------------------------ the check

$gradleText = Get-Content $gradleFile -Raw
$gradleOk = $gradleText.Contains($srcDirMarker)
$manifestOk = $false
if (Test-Path $manifestFile) {
    $manifestOk = (Get-Content $manifestFile -Raw).Contains($metaMarker)
}

if ($Check) {
    if ($gradleOk -and $manifestOk) {
        Write-Output "the Keystore plugin IS wired into the Android build"
        exit 0
    }
    if (-not $gradleOk) {
        Write-Output "the Keystore plugin source is NOT in the Gradle build"
    }
    if (-not $manifestOk) {
        Write-Output "the Keystore plugin is NOT registered in the Android manifest"
    }
    exit 1
}

# ------------------------------------------------------------- the gradle file

if (-not $gradleOk) {
    # Inserted next to the other source-set entries, so it reads as part of the
    # block it belongs to rather than as an append at the end of the file.
    $anchor = "        main.res.srcDirs += ['res']"
    if (-not $gradleText.Contains($anchor)) {
        throw "could not find the sourceSets block in $gradleFile"
    }
    $comment = @"
        # ## THE KEYSTORE PLUGIN
        #
        # The credential-protection plugin lives in the PROJECT
        # (tools/android/keystore), not in this template, so it is versioned
        # with the code it serves and survives a reinstall of the Android
        # build template. This line is what puts it into the APK.
        #
        # It is added by `tools/install_android_keystore_plugin.ps1`, which is
        # idempotent and can be re-run after the template is reinstalled.
"@
    $replacement = $anchor + "`n" + $comment + "        " + $srcDirMarker
    $gradleText = $gradleText.Replace($anchor, $replacement)
    [System.IO.File]::WriteAllText($gradleFile, $gradleText, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "the Keystore plugin source is now part of the Gradle build"
} else {
    Write-Output "the Gradle build already includes the Keystore plugin source"
}

# ----------------------------------------------------------- the manifest file

if (-not (Test-Path $manifestFile)) {
    throw "could not find the Android manifest at $manifestFile"
}

if (-not $manifestOk) {
    $manifestText = Get-Content $manifestFile -Raw
    $entry = @"

        <!-- The Android Keystore plugin.
             Godot reads this at startup, instantiates the class named in it,
             and registers it as "Keystore" - the name the app asks for with
             Engine.has_singleton("Keystore"). Without this entry the class
             would be in the APK but never loaded.

             Added by tools/install_android_keystore_plugin.ps1. -->
        <meta-data
            android:name="$metaName"
            android:value="$pluginClass" />
"@
    $anchor = "    </application>"
    if (-not $manifestText.Contains($anchor)) {
        throw "could not find the </application> element in $manifestFile"
    }
    $manifestText = $manifestText.Replace($anchor, $entry + "`n" + $anchor)
    [System.IO.File]::WriteAllText($manifestFile, $manifestText, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "the Keystore plugin is now registered in the Android manifest"
} else {
    Write-Output "the Android manifest already registers the Keystore plugin"
}
