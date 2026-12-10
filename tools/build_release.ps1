# Builds the signed release APK.
#
# WHY THIS SCRIPT EXISTS
# ======================
#
# Godot 4.7 does NOT read the release signing settings from the editor
# settings at export time. `_get_keystore_path()` looks at the preset's
# `keystore/release` and then at the environment:
#
#   GODOT_ANDROID_KEYSTORE_RELEASE_PATH
#   GODOT_ANDROID_KEYSTORE_RELEASE_USER
#   GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD
#
# and the environment wins. That is the supported way to keep a credential out
# of a project file: `export_presets.cfg` lives in the repository, so a
# password there would be a password in the repository.
#
# So the password is read from a file OUTSIDE the repository, handed to the
# export process through its environment only, and the environment is cleared
# when the export ends. The secret never appears in a command line, in the
# project, or in a log.
#
# It also refuses to overwrite an existing package: every release gets a new
# dated path.
#
# Run:
#   powershell -ExecutionPolicy Bypass -File tools\build_release.ps1
#   powershell -ExecutionPolicy Bypass -File tools\build_release.ps1 `
#       -Output builds\NewtonPlayground-release-20261022.apk
param(
    [string]$Preset = "Android",
    [string]$Output = "",
    [string]$Keystore = "",
    [string]$PasswordFile = "",
    [string]$Godot = "C:\dev\godot\Godot_console.exe",
    [string]$Alias = "newtons-playground"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)

if (-not $Keystore) {
    $Keystore = Join-Path $env:USERPROFILE "keys\newtons-playground-release.jks"
}
if (-not $PasswordFile) {
    $PasswordFile = Join-Path $env:USERPROFILE "keys\newtons-playground-release.password.txt"
}
if (-not $Output) {
    # The default is the PRESET's own output path, so the script and the
    # preset can never disagree about where a release is written.
    $presetFile = Join-Path $root "export_presets.cfg"
    $Output = ""
    $current = ""
    foreach ($line in Get-Content $presetFile) {
        if ($line -match '^\s*name\s*=\s*"([^"]+)"') { $current = $Matches[1] }
        if ($current -eq $Preset -and $line -match '^\s*export_path\s*=\s*"([^"]+)"') {
            $Output = $Matches[1]
            break
        }
    }
    if (-not $Output) {
        throw "no export_path for the preset '$Preset' in export_presets.cfg"
    }
    if (-not [System.IO.Path]::IsPathRooted($Output)) {
        $Output = Join-Path $root $Output
    }
}

if (-not (Test-Path $Keystore)) {
    throw "no keystore at $Keystore"
}
if (-not (Test-Path $PasswordFile)) {
    throw "no password file at $PasswordFile"
}
if (Test-Path $Output) {
    throw "refusing to overwrite an existing package: $Output"
}
if (-not (Test-Path $Godot)) {
    throw "no Godot at $Godot"
}

$password = (Get-Content -Raw -Encoding ascii $PasswordFile).Trim()
if (-not $password) {
    throw "the password file is empty"
}

$env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH = $Keystore
$env:GODOT_ANDROID_KEYSTORE_RELEASE_USER = $Alias
$env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = $password
Write-Host "building $Preset -> $Output"
Write-Host "signed with the release key (alias $Alias); the password is in the environment of this process only"
try {
    & $Godot --headless --path $root --export-release $Preset $Output
    $code = $LASTEXITCODE
}
finally {
    Remove-Item Env:\GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD -ErrorAction SilentlyContinue
    Remove-Item Env:\GODOT_ANDROID_KEYSTORE_RELEASE_USER -ErrorAction SilentlyContinue
    Remove-Item Env:\GODOT_ANDROID_KEYSTORE_RELEASE_PATH -ErrorAction SilentlyContinue
    $password = $null
}

if ($code -ne 0) {
    throw "the export failed with exit code $code"
}
$size = [int]((Get-Item $Output).Length / 1MB)
Write-Host "built: $Output ($size MB)"
