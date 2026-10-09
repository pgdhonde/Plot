# Run Tijori on a USB-connected Android phone against the local backend.
#
#   .\run_phone.ps1            # first connected Android device
#
# The phone reaches the backend on this PC through an adb port forward
# (phone 127.0.0.1:8000 -> PC 127.0.0.1:8000). Android drops it when the
# phone reconnects, and `flutter run` can restart adb (which also drops it),
# so a background job re-applies it every few seconds while the app runs.

$ErrorActionPreference = 'Stop'
$adb = Join-Path $env:LOCALAPPDATA 'Android\sdk\platform-tools\adb.exe'
if (-not (Test-Path $adb)) { $adb = 'adb' }

$device = (& $adb devices | Select-String '\tdevice$' | Select-Object -First 1)
if (-not $device) {
    Write-Host 'No phone found. Plug it in and allow USB debugging.' -ForegroundColor Red
    exit 1
}
$serial = ($device.ToString() -split '\t')[0]

try {
    Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 http://127.0.0.1:8000/health | Out-Null
} catch {
    Write-Host 'Backend is not running on port 8000. Start it first:' -ForegroundColor Yellow
    Write-Host '  cd ..\backend; .venv\Scripts\uvicorn app.main:app --reload --port 8000'
    exit 1
}

& $adb -s $serial reverse tcp:8000 tcp:8000 | Out-Null
Write-Host "Port forward ready on $serial (kept alive while the app runs)" -ForegroundColor Green

# Keep the forward alive: cheap to re-apply, and fixes it within seconds if
# adb restarts or the phone reconnects.
$keepAlive = Start-Job -ArgumentList $adb, $serial -ScriptBlock {
    param($adb, $serial)
    while ($true) {
        & $adb -s $serial reverse tcp:8000 tcp:8000 2>$null | Out-Null
        Start-Sleep -Seconds 3
    }
}

try {
    flutter run -d $serial @args
} finally {
    Stop-Job $keepAlive -ErrorAction SilentlyContinue
    Remove-Job $keepAlive -Force -ErrorAction SilentlyContinue
}
