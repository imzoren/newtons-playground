# Checks that an APK really carries the Android Keystore plugin.
#
# WHY THIS SCRIPT EXISTS
# ======================
#
# A plugin class being COMPILED into the APK is not enough. Godot only
# instantiates a v2 Android plugin if the app's AndroidManifest.xml carries
# the meta-data entry that names it, and only exposes its methods to GDScript
# if they are registered. A build can therefore contain the class and still
# leave the app with no keystore at all - silently, because the app then
# falls back to app-private storage.
#
# So this script checks the three things that have to be true, in the built
# artefact itself rather than in the source:
#
#   1. the plugin CLASS is in the dex,
#   2. the plugin's METHODS are in the dex (so they can be registered),
#   3. the manifest carries the meta-data entry that makes Godot load it.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\verify_keystore_apk.ps1 -Apk <path to apk>
#
# Exit code 0 means all three are true. Anything else is a build that will
# quietly run without a keystore.

param(
    [Parameter(Mandatory = $true)]
    [string]$Apk
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

$pluginClass = 'org/godotengine/godot/plugin/KeystorePlugin'
$metaName = 'org.godotengine.plugin.v2.Keystore'
$metaClass = 'org.godotengine.godot.plugin.KeystorePlugin'

if (-not (Test-Path $Apk)) {
    Write-Output "no APK at $Apk"
    exit 2
}

$apkPath = (Resolve-Path $Apk).Path
Write-Output "checking $apkPath"

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead($apkPath)

$failed = $false

# ---- 1 and 2: the class and its methods, in the dex --------------------

$dexEntries = @($zip.Entries | Where-Object { $_.FullName -match '^classes\d*\.dex$' })
if ($dexEntries.Count -eq 0) {
    Write-Output "  FAIL  the APK has no dex file"
    $failed = $true
}

$classFound = $false
$methodFound = $false
foreach ($entry in $dexEntries) {
    $stream = $entry.Open()
    $memory = New-Object System.IO.MemoryStream
    $stream.CopyTo($memory)
    $stream.Close()
    $text = [System.Text.Encoding]::ASCII.GetString($memory.ToArray())
    if ($text.Contains($pluginClass)) {
        $classFound = $true
    }
    # The method names are registered by name, so they have to be in the dex
    # as well as the class.
    if (($text.Contains('encrypt')) -and
            ($text.Contains('decrypt')) -and
            ($text.Contains('key_info'))) {
        $methodFound = $true
    }
}
$zip.Dispose()

if ($classFound) {
    Write-Output "  PASS  the plugin class is in the dex"
} else {
    Write-Output "  FAIL  the plugin class is NOT in the dex"
    $failed = $true
}
if ($methodFound) {
    Write-Output "  PASS  the plugin's methods are in the dex"
} else {
    Write-Output "  FAIL  the plugin's methods are NOT in the dex"
    $failed = $true
}

# ---- 3: the manifest entry --------------------------------------------

$aapt2 = $null
$sdkRoot = $env:ANDROID_SDK_ROOT
if (-not $sdkRoot) { $sdkRoot = $env:ANDROID_HOME }
if (-not $sdkRoot) { $sdkRoot = 'C:\dev\android-sdk' }
$buildTools = Join-Path $sdkRoot 'build-tools'
if (Test-Path $buildTools) {
    $found = Get-ChildItem $buildTools -Directory | Sort-Object Name -Descending | ForEach-Object {
        $candidate = Join-Path $_.FullName 'aapt2.exe'
        if (Test-Path $candidate) { $candidate }
    } | Select-Object -First 1
    $aapt2 = $found
}

$manifestOk = $false
if ($aapt2) {
    $dump = & $aapt2 dump xmltree $apkPath --file AndroidManifest.xml 2>&1 | Out-String
    $manifestOk = $dump.Contains($metaName) -and $dump.Contains($metaClass)
    if ($manifestOk) {
        Write-Output "  PASS  the manifest registers the plugin"
        Write-Output "        $metaName -> $metaClass"
    } else {
        Write-Output "  FAIL  the manifest does NOT register the plugin"
        Write-Output "        expected $metaName -> $metaClass"
        $failed = $true
    }
} else {
    # Without aapt2 the manifest can still be checked: the strings in a
    # binary Android manifest are stored as UTF-16.
    $zip = [System.IO.Compression.ZipFile]::OpenRead($apkPath)
    $entry = $zip.Entries | Where-Object { $_.FullName -eq 'AndroidManifest.xml' } | Select-Object -First 1
    if ($entry) {
        $stream = $entry.Open()
        $memory = New-Object System.IO.MemoryStream
        $stream.CopyTo($memory)
        $stream.Close()
        $utf16 = [System.Text.Encoding]::Unicode.GetString($memory.ToArray())
        $manifestOk = $utf16.Contains($metaName) -and $utf16.Contains($metaClass)
    }
    $zip.Dispose()
    if ($manifestOk) {
        Write-Output "  PASS  the manifest registers the plugin"
    } else {
        Write-Output "  FAIL  the manifest does NOT register the plugin"
        $failed = $true
    }
}

if ($failed) {
    Write-Output "RESULT: the APK does NOT carry a working Keystore plugin"
    exit 1
}
Write-Output "RESULT: the APK carries the Keystore plugin, and Godot will load it"
exit 0
