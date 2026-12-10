<#
    Stability audit driver.

    Runs each audit cell in its OWN Godot process and decides PASS / CRASH / FAIL
    from what that process actually managed to print.

    This distinction is the whole point. A GDScript runtime error prints a
    backtrace and unwinds; the process survives and the harness prints its
    AUDIT_RESULT line. A real crash - null deref in _ready, a freed node touched
    by a stray signal, a native abort - kills the process before it can print
    anything. A single long-running process cannot tell those apart, because in
    both cases the harness simply stops.

    Verdicts:
      CRASH  process died / no AUDIT_RESULT line   <- the thing being hunted
      FAIL   harness ran, reported failed>0
      PASS   harness ran, reported failed=0
      WARN   harness ran clean but the engine logged errors anyway
#>

param(
    [string]$Godot    = "C:\dev\godot\Godot_console.exe",
    [string]$Project  = "Z:\Projects\physics_learning_appV2",
    [string]$OutDir   = "$env:TEMP\npaudit\logs",
    [int]   $CellTimeoutSec = 200,
    [switch]$Fast,            # only the cells that are part of the crash hunt
    [switch]$LockedProfile    # do NOT force-unlock laws; test the real new-learner state
)

$ErrorActionPreference = "Continue"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

# Error signatures that mean "the engine complained inside this cell".
$ErrorPattern = 'SCRIPT ERROR|USER ERROR|Cannot call method|Invalid call|Nil|null instance|Invalid access|Attempt to call function|Condition .* is true|ObjectDB instances were leaked|RID allocations'

function Invoke-Cell {
    param([string]$Name, [string[]]$Extra)

    $log = Join-Path $OutDir ("{0}.log" -f ($Name -replace '[:\\/]', '_'))
    # NOTE: not `$args`. That is PowerShell's automatic variable for a function's
    # unbound arguments, and reusing it here shadows the real one.
    #
    # The flag is also built in its OWN variable first, deliberately. Inside an
    # array literal PowerShell splits `'--audit-cell=' + $Name` into two separate
    # elements, so Godot was handed a bare `--audit-cell=` and a stray
    # `first:sim`. The harness then saw an empty cell, never armed itself, and
    # the process sat there running the ordinary app until the driver's timeout
    # killed it - which looked exactly like a crash in the audited code and was
    # nothing of the sort.
    $cellFlag = '--audit-cell=' + $Name
    $godotArgs = @('--headless', '--path', $Project, $cellFlag) + $Extra
    Write-Host ("      > `"{0}`" {1}" -f $Godot, ($godotArgs -join ' '))
    Add-Content -Path (Join-Path $OutDir 'commands.txt') `
                -Value ("`"{0}`" {1}" -f $Godot, ($godotArgs -join ' '))
    $sw = [Diagnostics.Stopwatch]::StartNew()

    # The child is started detached and waited on with a TIMEOUT. A deadlocked
    # await inside the app produces no output and no exit, and a plain -Wait
    # would stall the whole audit with no verdict at all - which is exactly the
    # failure mode the watchdog in the harness exists to catch, so the driver
    # needs the same belt.
    $p = Start-Process -FilePath $Godot -ArgumentList $godotArgs -NoNewWindow -PassThru `
                       -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $exited = $p.WaitForExit($CellTimeoutSec * 1000)
    $timedOut = -not $exited
    if ($timedOut) {
        try { $p.Kill() } catch { }
        Start-Sleep -Milliseconds 400
    }
    $sw.Stop()

    $out = ''
    if (Test-Path $log)     { $out += (Get-Content $log -Raw -ErrorAction SilentlyContinue) }
    if (Test-Path "$log.err") { $out += (Get-Content "$log.err" -Raw -ErrorAction SilentlyContinue) }

    $hasResult = $out -match 'AUDIT_RESULT passed=(\d+) failed=(\d+)'
    $errLines  = @()
    foreach ($line in ($out -split "`r?`n")) {
        if ($line -match $ErrorPattern) { $errLines += $line.Trim() }
    }

    if ($timedOut) {
        $verdict = 'HANG'
    }
    elseif (-not $hasResult) {
        $verdict = 'CRASH'
    }
    elseif ([int]$Matches[2] -gt 0) {
        $verdict = 'FAIL'
    }
    elseif ($errLines.Count -gt 0) {
        $verdict = 'WARN'
    }
    else {
        $verdict = 'PASS'
    }

    [pscustomobject]@{
        Cell     = $Name
        Verdict  = $verdict
        ExitCode = if ($exited) { $p.ExitCode } else { 'n/a' }
        Seconds  = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        Passed   = if ($hasResult) { $Matches[1] } else { '' }
        Failed   = if ($hasResult) { $Matches[2] } else { '' }
        Errors   = $errLines
        Log      = $log
    }
}

$cells = @()
foreach ($law in @('first', 'second', 'third')) {
    foreach ($act in @('terms', 'quiz', 'discuss', 'sim')) {
        $cells += "$law`:$act"
    }
}
$cells += @('onboarding', 'settings', 'progress', 'quizflow', 'androidback')

if ($Fast) { $cells = @($cells | Where-Object { $_ -like '*:sim' }) + @('onboarding') }

$rows = @()
$i = 0
foreach ($c in $cells) {
    $extra = @('--audit-clean')
    if ($LockedProfile) { $extra += '--audit-locked' }
    $i++
    Write-Host ("[{0,2}/{1}] {2,-24}" -f $i, $cells.Count, $c) -NoNewline
    $r = Invoke-Cell -Name $c -Extra $extra
    Write-Host ("  {0,-5} exit={1,-4} {2}s" -f $r.Verdict, $r.ExitCode, $r.Seconds)
    $rows += $r
}

Write-Host ""
Write-Host "================= STABILITY AUDIT RESULTS ================="
$rows | Format-Table -AutoSize Cell, Verdict, ExitCode, Seconds, Passed, Failed

Write-Host ""
Write-Host "--- failures and engine errors ---"
$bad = $rows | Where-Object { $_.Verdict -ne 'PASS' }
if (-not $bad) { Write-Host "(none)" }
foreach ($r in $bad) {
    Write-Host ("### {0}  [{1}]  exit={2}" -f $r.Cell, $r.Verdict, $r.ExitCode)
    if ($r.Errors) { $r.Errors | Select-Object -Unique -First 12 | ForEach-Object { "    $_" } }
    else {
        Write-Host "    (process died before printing a result -- see the log tail)"
        if (Test-Path $r.Log)      { Get-Content $r.Log     -Tail 25 | ForEach-Object { "    | $_" } }
        if (Test-Path "$($r.Log).err") { Get-Content "$($r.Log).err" -Tail 25 | ForEach-Object { "    ! $_" } }
    }
    Write-Host ""
}

$crash = @($rows | Where-Object { $_.Verdict -eq 'CRASH' }).Count
$fail  = @($rows | Where-Object { $_.Verdict -eq 'FAIL' }).Count
$warn  = @($rows | Where-Object { $_.Verdict -eq 'WARN' }).Count
$hang  = @($rows | Where-Object { $_.Verdict -eq 'HANG' }).Count
$pass  = @($rows | Where-Object { $_.Verdict -eq 'PASS' }).Count
Write-Host ("PASS={0}  FAIL={1}  CRASH={2}  HANG={3}  WARN={4}  TOTAL={5}" -f $pass, $fail, $crash, $hang, $warn, $rows.Count)
$rows | Export-Csv -NoTypeInformation -Encoding UTF8 (Join-Path $OutDir 'summary.csv')
if ($crash -gt 0 -or $fail -gt 0 -or $hang -gt 0) { exit 1 } else { exit 0 }
