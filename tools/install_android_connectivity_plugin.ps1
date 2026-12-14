# Adds the Android Connectivity plugin to the Godot Android build template.
#
# WHY THIS SCRIPT EXISTS
# ======================
#
# Same pattern as tools/install_android_keystore_plugin.ps1: the plugin
# SOURCE is versioned with the project in `tools/android/connectivity`
# (because `/android/` is git-ignored and holds the replaceable build
# template), and this script makes TWO changes to the template:
#
# 1. `android/build/build.gradle` gains one line:
#        main.java.srcDirs += ['../../tools/android/connectivity']
#
# 2. `android/build/src/main/AndroidManifest.xml` gains one entry:
#        <meta-data android:name="org.godotengine.plugin.v2.NewtonConnectivity"
#                   android:value="org.godotengine.godot.plugin.ConnectivityPlugin" />
#
# Without the manifest entry the class would be in the APK but never
# loaded. The meta-data name and getPluginName() must agree.
#
# The plugin reports OS network transitions (ConnectivityManager
# callbacks) so the offline sync queue can probe and drain within about
# a second of connectivity returning, instead of waiting for its 60s
# fallback timer. It DOES need android.permission.ACCESS_NETWORK_STATE:
# without it, getActiveNetwork()/registerNetworkCallback throw
# SecurityException and the engine silently drops the whole plugin
# (observed on-device 2026-12-11). The script therefore also adds that
# (normal, install-time) permission to the manifest. The Java side is
# additionally fully guarded so even a missing permission degrades to
# "state unknown" instead of failing registration.
#
# IDEMPOTENT, like the keystore installer.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\install_android_connectivity_plugin.ps1
#   powershell -ExecutionPolicy Bypass -File tools\install_android_connectivity_plugin.ps1 -Check

param(
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$gradleFile = Join-Path $root 'android\build\build.gradle'
$manifestFile = Join-Path $root 'android\build\src\main\AndroidManifest.xml'

$srcDirMarker = "main.java.srcDirs += ['../../tools/android/connectivity']"
$pluginName = 'NewtonConnectivity'
$pluginClass = 'org.godotengine.godot.plugin.ConnectivityPlugin'
$metaName = "org.godotengine.plugin.v2.$pluginName"
$metaMarker = "android:name=`"$metaName`""

if (-not (Test-Path $gradleFile)) {
    Write-Output "no Android build template at $gradleFile"
    Write-Output "install it from the Godot editor (Project > Install Android Build Template) and run this again"
    exit 2
}

# ------------------------------------------------------------------ the check

$permissionName = 'android.permission.ACCESS_NETWORK_STATE'
$permissionMarker = "android:name=`"$permissionName`""

$gradleText = Get-Content $gradleFile -Raw
$gradleOk = $gradleText.Contains($srcDirMarker)
$metaOk = $false
$permOk = $false
if (Test-Path $manifestFile) {
    $manifestTextCheck = Get-Content $manifestFile -Raw
    $metaOk = $manifestTextCheck.Contains($metaMarker)
    $permOk = $manifestTextCheck.Contains($permissionMarker)
}

if ($Check) {
    if ($gradleOk -and $metaOk -and $permOk) {
        Write-Output "the Connectivity plugin IS wired into the Android build"
        exit 0
    }
    if (-not $gradleOk) {
        Write-Output "the Connectivity plugin source is NOT in the Gradle build"
    }
    if (-not $metaOk) {
        Write-Output "the Connectivity plugin is NOT registered in the Android manifest"
    }
    if (-not $permOk) {
        Write-Output "ACCESS_NETWORK_STATE is NOT declared in the Android manifest"
    }
    exit 1
}

# ------------------------------------------------------------- the gradle file

if (-not $gradleOk) {
    $anchor = "        main.res.srcDirs += ['res']"
    if (-not $gradleText.Contains($anchor)) {
        throw "could not find the sourceSets block in $gradleFile"
    }
    $comment = @"
        // ## THE CONNECTIVITY PLUGIN
        //
        // Reports OS network transitions to the sync queue so reconnects
        // are reacted to immediately. Lives in the PROJECT
        // (tools/android/connectivity); added by
        // tools/install_android_connectivity_plugin.ps1 (idempotent).
"@
    $replacement = $anchor + "`n" + $comment + "`n        " + $srcDirMarker
    $gradleText = $gradleText.Replace($anchor, $replacement)
    [System.IO.File]::WriteAllText($gradleFile, $gradleText, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "the Connectivity plugin source is now part of the Gradle build"
} else {
    Write-Output "the Gradle build already includes the Connectivity plugin source"
}

# ----------------------------------------------------------- the manifest file

if (-not (Test-Path $manifestFile)) {
    throw "could not find the Android manifest at $manifestFile"
}

# ACCESS_NETWORK_STATE: required by ConnectivityManager queries and by
# registerNetworkCallback on the versions that matter here. Without it
# the plugin constructor throws SecurityException and Godot refuses to
# register the plugin at all (silent loss of event-driven reconnect).
# <uses-permission> must be a CHILD OF <manifest>, before <application> -
# placing it inside <application> is invalid and is silently ignored.
if (-not $permOk) {
    $manifestTextNow = Get-Content $manifestFile -Raw
    $permEntry = @"
    <!-- Connectivity plugin state queries (normal permission, granted
         at install; no runtime prompt). Without it the
         NewtonConnectivity plugin cannot load. -->
    <uses-permission android:name="$permissionName" />

"@
    $anchor2 = "    <application"
    if (-not $manifestTextNow.Contains($anchor2)) {
        throw "could not find the <application> element in $manifestFile"
    }
    $manifestTextNow = $manifestTextNow.Replace($anchor2, $permEntry + $anchor2)
    [System.IO.File]::WriteAllText($manifestFile, $manifestTextNow, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "ACCESS_NETWORK_STATE permission added to the Android manifest"
} else {
    Write-Output "the Android manifest already declares ACCESS_NETWORK_STATE"
}

if (-not $metaOk) {
    $manifestText = Get-Content $manifestFile -Raw
    $entry = @"

        <!-- The Android Connectivity plugin.
             Godot reads this at startup, instantiates the class named in
             it, and registers it as "NewtonConnectivity" - the name the
             sync queue asks for with Engine.has_singleton(...).

             Added by tools/install_android_connectivity_plugin.ps1. -->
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
    Write-Output "the Connectivity plugin is now registered in the Android manifest"
} else {
    Write-Output "the Android manifest already registers the Connectivity plugin"
}
