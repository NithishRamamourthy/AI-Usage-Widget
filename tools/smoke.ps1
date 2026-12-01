# Full test run for the AI Usage Taskbar Widget:
#   1. tools\unit-tests.ps1   - parsing, config, logging, cleanup (separate process)
#   2. widget.ps1 in smoke mode - renders the pill + every app card to PNG screenshots,
#      then runs tools\ui-tests.ps1 inside the live widget (clicks, menus, settings, alerts)
# The widget runs on a copy of config.json and logs to its own file, so your real
# settings and widget-error.log are never touched.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$outDir = Join-Path $env:TEMP "aiw-smoke-$PID"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

Write-Host "=== UNIT TESTS ==="
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\tools\unit-tests.ps1"
if ($LASTEXITCODE -ne 0) { throw "unit tests failed ($LASTEXITCODE failure(s))" }

$readyFile = Join-Path $outDir 'ready.json'
$errLog    = Join-Path $outDir 'smoke-error.log'
$cfgCopy   = Join-Path $outDir 'config.json'
if (Test-Path "$root\config.json") { Copy-Item "$root\config.json" $cfgCopy }

$env:AIW_SMOKE          = '1'
$env:AIW_READY_FILE     = $readyFile
$env:AIW_SCREENSHOT_DIR = $outDir
$env:AIW_LOG_FILE       = $errLog
$env:AIW_CONFIG_FILE    = $cfgCopy
$env:AIW_UI_TESTS       = Join-Path $root 'tools\ui-tests.ps1'

Write-Host "=== WIDGET SMOKE + UI TESTS ==="
& powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File "$root\widget.ps1"
if ($LASTEXITCODE -ne 0) {
    throw "widget.ps1 exited with code $LASTEXITCODE"
}

if (Test-Path $errLog) {
    $errContent = Get-Content $errLog -Raw
    throw "the widget logged errors or UI test failures ($errLog):`n$errContent"
}

if (-not (Test-Path $readyFile)) {
    throw "Smoke test exited without writing ready.json"
}

Write-Host "=== SMOKE REPORT ==="
Get-Content $readyFile -Raw | Write-Host
Write-Host "=== CAPTURED IMAGES ($outDir) ==="
Get-ChildItem $outDir -Filter *.png | Select-Object Name, Length | Format-Table -AutoSize
Write-Host "ALL TESTS PASSED"
