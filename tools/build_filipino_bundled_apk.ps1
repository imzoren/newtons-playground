# Final verification + packaging for the scoped Filipino bundled-audio APK.
# Run only AFTER tools/tts_research/qnvoice_voxcpm2/build_filipino_audio.py
# has finished and data/voice_manifest.json has been merged.

$ErrorActionPreference = 'Stop'
$project = 'Z:\Projects\physics_learning_appthisisit'
$godot = 'C:\dev\godot\Godot.exe'
# `Godot.exe` in `--headless` is SILENT on stdout, and step 1 below greps its
# output for FILIPINO_AUDIO_OK. `Godot_console.exe` spawns the SAME `Godot.exe`
# engine and forwards its output + exit code, which is what every other
# `--headless` check in this project uses. Used for step 1 only; steps 2-4 keep
# `Godot.exe`. No assertion, key, package, preset, or output change.
$godot_console = 'C:\dev\godot\Godot_console.exe'
$bt = 'C:\dev\android-sdk\build-tools\36.0.0'
$apk = Join-Path $project 'builds\android_dev\NewtonPlayground-dev-filipino-complete.apk'
$ks = 'C:\Users\mondi_ulerofm\keys\newtons-playground-dev.jks'
$pwf = 'C:\Users\mondi_ulerofm\keys\newtons-playground-dev.password.txt'
$tmp = Join-Path $project 'builds\android_dev\_filipino_complete.tmp.apk'

Write-Output '=== 1. audio + mapping verification ==='
# `$ErrorActionPreference = 'Stop'` + `2>&1` would turn a native stderr WARNING
# from the console wrapper into a terminating error; the verdict is the
# FILIPINO_AUDIO_OK marker AND `$LASTEXITCODE`, which are checked explicitly.
$ErrorActionPreference = 'Continue'
$verify = & $godot_console --headless --path $project --filipino-audio-verify 2>&1
$verify_exit = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
$verify | Select-Object -Last 30
if (-not ($verify -match 'FILIPINO_AUDIO_OK')) {
    throw 'Verification FAILED - APK not built.'
}
if ($verify_exit -ne 0) {
    throw ('Verification FAILED - exit code {0} - APK not built.' -f $verify_exit)
}

Write-Output '=== 2. reimport generated OGGs ==='
# No `2>&1`: native stderr WARNINGs must not become terminating errors under
# `$ErrorActionPreference = 'Stop'`; this step's output is not inspected.
& $godot --headless --path $project --editor --quit | Select-Object -Last 3

Write-Output '=== 3. export dev APK ==='
if (Test-Path $tmp) { Remove-Item $tmp -Force }
& $godot --headless --path $project --export-debug 'Android-dev-voxcpm2' $apk | Select-Object -Last 5

Write-Output '=== 4. sign with dedicated dev key ==='
$pw = (Get-Content $pwf -Raw).Trim()
& "$bt\apksigner.bat" sign --ks $ks --ks-key-alias newtons-playground-dev `
    --ks-pass "pass:$pw" --key-pass "pass:$pw" --out $tmp $apk 2>&1 | Select-Object -Last 5
Move-Item -Force $tmp $apk

Write-Output '=== 5. verify signed APK ==='
& "$bt\apksigner.bat" verify --verbose --print-certs $apk 2>&1 | Select-Object -First 12
& "$bt\aapt2.exe" dump badging $apk 2>&1 | Select-String 'package:|sdkVersion|native-code'
& "$bt\zipalign.exe" -c 4 $apk
if ($LASTEXITCODE -ne 0) { throw 'zipalign FAILED' }

Write-Output '=== 6. Filipino assets inside the actual APK ==='
& python (Join-Path $project 'tools\verify_apk_filipino_assets.py') $apk
if ($LASTEXITCODE -ne 0) { throw 'APK is missing Filipino clips or contains a GGUF model' }

Get-Item $apk | Select-Object FullName,Length,LastWriteTime
Write-Output ('sha256=' + (Get-FileHash $apk -Algorithm SHA256).Hash.ToLower())
