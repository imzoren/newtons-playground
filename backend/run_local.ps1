# Phase 3B — local prototype, one command.
#
#   cd Z:\Projects\physics_learning_appV2
#   powershell -ExecutionPolicy Bypass -File backend\run_local.ps1
#
# What it does, in order:
#   1. checks the Python version and the standard-library modules it needs
#   2. creates an isolated database backend\tmp\phase3a.db
#   3. applies the SQL migrations
#   4. rolls them back to prove the rollback scripts work
#   5. re-applies them and seeds the bank from data\questions.json
#   6. runs the automated suite
#
# Nothing here touches the network, the Godot project, the export settings, or
# any user data. It installs nothing.

param(
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
$Workspace = (Resolve-Path "$Root\..").Path

Write-Host "Phase 3B local prototype" -ForegroundColor Cyan
Write-Host "  workspace : $Workspace"
Write-Host "  backend   : $Root"

# --- 1. the runtime ---------------------------------------------------------
$py = (Get-Command python -ErrorAction SilentlyContinue).Source
if (-not $py) {
    Write-Host "FAIL: python is not on PATH." -ForegroundColor Red
    exit 1
}
$version = & python -c "import sys; print('%d.%d' % sys.version_info[:2])"
Write-Host "  python    : $version"
if ([version]$version -lt [version]"3.11") {
    Write-Host "FAIL: Python 3.11+ is required (this prototype uses the stdlib only)."
    exit 1
}

$modules = & python -c "import sqlite3, json, hashlib, hmac, secrets, http.server, unittest; print('ok')"
if ($modules -ne "ok") {
    Write-Host "FAIL: a required standard-library module is missing: $modules"
    exit 1
}

# Nothing may be installed into the app's environment.
$pip = & python -m pip --version 2>$null
if ($LASTEXITCODE -eq 0) {
    Write-Host "  pip       : present (NOT used by this prototype)"
}

Set-Location $Workspace

# --- 2..5 the database ------------------------------------------------------
& python -m backend.tools init_db
if ($LASTEXITCODE -ne 0) { Write-Host "FAIL: migration failed."; exit 1 }

Write-Host ""
Write-Host "Rolling back to prove the down-migrations..." -ForegroundColor Cyan
& python -m backend.tools down_db
if ($LASTEXITCODE -ne 0) { Write-Host "FAIL: rollback failed."; exit 1 }
& python -m backend.tools init_db | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host "FAIL: re-migration failed."; exit 1 }

Write-Host "Seeding the assessment bank from data\questions.json..." -ForegroundColor Cyan
& python -m backend.tools seed_db
if ($LASTEXITCODE -ne 0) { Write-Host "FAIL: seeding failed."; exit 1 }

# --- 6 the suite ------------------------------------------------------------
if (-not $SkipTests) {
    Write-Host ""
    Write-Host "Running the automated suite..." -ForegroundColor Cyan
    & python -m backend.tests.run_all
    $suiteResult = $LASTEXITCODE
} else {
    $suiteResult = 0
}

Write-Host ""
if ($suiteResult -eq 0) {
    Write-Host "Phase 3B prototype ready." -ForegroundColor Green
    Write-Host "  start the API : python -m backend.app           (127.0.0.1:8765)"
    Write-Host "  health check  : curl http://127.0.0.1:8765/v1/healthz"
    Write-Host "  submit a batch : see backend\docs\api.md"
    Write-Host "  teacher flow   : see backend\docs\api.md (Phase 3B section)"
} else {
    Write-Host "The suite reported failures. See the output above." -ForegroundColor Red
}

exit $suiteResult
