# Runs every project gate and writes the result of each to a log.
#
#   powershell -File tools/run_all_gates.ps1
#
# The gates are the project's own; this only runs them and records what
# happened, so a release decision is based on the run rather than on a
# remembered number.
$ErrorActionPreference = "Continue"
$root = Split-Path -Parent $PSScriptRoot
$godot = "C:\dev\godot\Godot.exe"
$outdir = Join-Path $root "audit_reports\_gates"
New-Item -ItemType Directory -Force -Path $outdir | Out-Null

$gates = @(
    @{ name = "verify-sim";    flag = "--verify-sim";    timeout = 300 },
    @{ name = "test-flow";     flag = "--test-flow";     timeout = 600 },
    @{ name = "layout-check";  flag = "--layout-check";  timeout = 600 },
    @{ name = "audio-verify";  flag = "--audio-verify";  timeout = 600 },
    @{ name = "input-diag";    flag = "--input-diag";    timeout = 600 },
    @{ name = "runtime-verify"; flag = "--runtime-verify"; timeout = 1800 }
)

$summary = @()
foreach ($g in $gates) {
    $log = Join-Path $outdir ("{0}.log" -f $g.name)
    Write-Host ("=== running {0} ===" -f $g.name)
    $p = Start-Process -FilePath $godot -ArgumentList @("--headless", "--path", $root, $g.flag) `
        -NoNewWindow -Wait -PassThru -RedirectStandardOutput $log -RedirectStandardError ($log + ".err")
    $code = $p.ExitCode
    $tail = (Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 4) -join " | "
    $summary += [pscustomobject]@{
        Gate = $g.name; ExitCode = $code; Tail = $tail
    }
    Write-Host ("    exit {0}" -f $code)
}

Write-Host ""
Write-Host "=== python gates ==="
$py = @(
    @{ name = "content_source_audit"; script = "scripts/pipeline/content/content_source_audit.py" },
    @{ name = "notification_static_check"; script = "scripts/pipeline/checks/notification_static_check.py" },
    @{ name = "reminder_schedule_rule_test"; script = "scripts/pipeline/checks/reminder_schedule_rule_test.py" },
    @{ name = "localization_arity_test"; script = "scripts/pipeline/checks/localization_arity_test.py" },
    @{ name = "apk_audit_test"; script = "scripts/pipeline/checks/apk_audit_test.py" },
    @{ name = "seed_artifact_audit_test"; script = "scripts/pipeline/checks/seed_artifact_audit_test.py" },
    @{ name = "content_source_audit_test"; script = "scripts/pipeline/content/content_source_audit_test.py" }
)
foreach ($g in $py) {
    $log = Join-Path $outdir ("{0}.log" -f $g.name)
    Write-Host ("=== running {0} ===" -f $g.name)
    $p = Start-Process -FilePath "python" -ArgumentList @($g.script) `
        -NoNewWindow -Wait -PassThru -RedirectStandardOutput $log -RedirectStandardError ($log + ".err") `
        -WorkingDirectory $root
    $code = $p.ExitCode
    $tail = (Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 3) -join " | "
    $summary += [pscustomobject]@{
        Gate = $g.name; ExitCode = $code; Tail = $tail
    }
    Write-Host ("    exit {0}" -f $code)
}

$summary | Format-Table -AutoSize | Out-String -Width 200 | Set-Content (Join-Path $outdir "summary.txt")
Write-Host "summary written to $outdir\summary.txt"
