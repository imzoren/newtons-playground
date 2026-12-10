# Isolated verification of scripts/qa/support/data_guard.gd.
#
#   powershell -ExecutionPolicy Bypass -File backend\tests\test_data_guard.ps1
#
# ## WHY THIS RUNS IN ITS OWN PROJECT
#
# Godot has no --user-data-dir flag: `user://` is derived from the project's
# `config/name` at startup. So a test that wants a throwaway user directory has
# to be a throwaway PROJECT.
#
# That is what this builds: a minimal project in TEMP with a unique name, so
# `user://` resolves to a fresh directory that cannot be the real one. The
# project holds the guard and the test cases and nothing else.
#
# ## WHAT IT NEVER DOES
#
# It never points at the real `Newton's Playground` user directory, and it never
# runs --runtime-verify. The destructive paths are exercised inside the temp
# project only.

param(
    [string]$Godot = "C:\dev\godot\Godot_console.exe"
)

$ErrorActionPreference = "Continue"
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$TempRoot = Join-Path $env:TEMP ("np-guardtest-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$Project = Join-Path $TempRoot "project"
$Name = "NPGuardTest_" + (Split-Path $TempRoot -Leaf)

Write-Host "Isolated DataGuard verification" -ForegroundColor Cyan
Write-Host "  temp project : $Project"
Write-Host "  user dir name: $Name"

New-Item -ItemType Directory -Path $Project -Force | Out-Null

# A unique `config/name` is what gives this run its own `user://`. If it ever
# matched a real project, this script would be writing into real save data.
$projectFile = Join-Path $Project "project.godot"
@"
config_version=5

[application]

config/name="$Name"
config/features=PackedStringArray("4.7")
run/main_scene="res://main.tscn"
"@ | Set-Content -Path $projectFile -Encoding UTF8

# Copied at run time, so the test can never pass against a stale copy of the
# guard. A copy rather than a symlink: the temp project must be self-contained.
Copy-Item (Join-Path $Repo "scripts\qa\support\data_guard.gd") `
          (Join-Path $Project "data_guard.gd") -Force
Copy-Item (Join-Path $Repo "backend\tests\data_guard_cases.gd") `
          (Join-Path $Project "cases.gd") -Force

# A scene is required: a project with no main scene will not start.
@"
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://cases.gd" id="1"]

[node name="Cases" type="Node"]
script = ExtResource("1")
"@ | Set-Content -Path (Join-Path $Project "main.tscn") -Encoding UTF8

& $Godot --headless --path $Project 2>&1 |
    Where-Object { $_ -match "PASS|FAIL|passed:|sentinels:|SCRIPT ERROR|Parse Error" }
# Godot writes `push_error` to STDERR, and the negative scenarios EXPECT it.
# With `Stop` in force, PowerShell turns that into a terminating error and the
# run dies partway through - so the refusal checks would look like they had
# crashed the harness rather than passed. Only the exit code decides the result.
$code = $LASTEXITCODE

Write-Host ""
if ($code -eq 0) {
    Write-Host "DataGuard verified in an isolated project." -ForegroundColor Green
} else {
    Write-Host "DataGuard verification FAILED (exit $code)." -ForegroundColor Red
}

# The temp project is disposable, and `user://` for it lived under the Godot
# app_userdata tree. Remove both so nothing is left behind to be confused for
# real data later.
$UserDir = Join-Path "$env:APPDATA\Godot\app_userdata" $Name
Remove-Item -Recurse -Force $TempRoot -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force $UserDir -ErrorAction SilentlyContinue

Write-Host "  temp project removed: $(-not (Test-Path $TempRoot))"
Write-Host "  temp user dir removed: $(-not (Test-Path $UserDir))"

exit $code
