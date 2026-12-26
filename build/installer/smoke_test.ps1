# Smoke test for a staged (or installed) CPxplorer tree.
# Starts CPions.exe --smoke and CPquant.exe --smoke (no browser), polls
# localhost ports 8765:8784 for HTTP 200 with the expected <title>, then
# kills the launcher trees and asserts no new R process remains.
# Usage: powershell -NoProfile -File build\installer\smoke_test.ps1 -InstallRoot <dir> [-TimeoutSec 120]

param(
    [Parameter(Mandatory = $true)][string]$InstallRoot,
    [int]$TimeoutSec = 120
)

$ErrorActionPreference = "Stop"
$InstallRoot = [System.IO.Path]::GetFullPath($InstallRoot)

# Localhost polling must not go through a system proxy.
[System.Net.WebRequest]::DefaultWebProxy = $null

function Dump-LaunchLog {
    Write-Host "app\launch.log:" -ForegroundColor Yellow
    $log = Join-Path $InstallRoot "app\launch.log"
    if (Test-Path $log) { Get-Content $log } else { Write-Host "(no launch.log)" }
}

function Fail([string]$Message) {
    Write-Host "SMOKE TEST FAILED: $Message" -ForegroundColor Red
    exit 1
}

foreach ($required in @("CPions.exe", "CPquant.exe", "app\launch.R", "R\bin\R.exe")) {
    if (-not (Test-Path (Join-Path $InstallRoot $required))) {
        Fail "missing $required under $InstallRoot"
    }
}

$baselineR = @(Get-Process R, Rterm -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty Id)

$launchers = @()
$launcherByApp = @{}
function Stop-Launchers {
    foreach ($proc in $launchers) {
        if ($proc -and -not $proc.HasExited) {
            & taskkill.exe /PID $proc.Id /T /F | Out-Null
        }
    }
}

try {
    foreach ($app in @("CPions", "CPquant")) {
        $proc = Start-Process -FilePath (Join-Path $InstallRoot "$app.exe") `
            -ArgumentList "--smoke" -PassThru -WindowStyle Hidden
        if (-not $proc) { Fail "could not start $app.exe" }
        $launchers += $proc
        $launcherByApp[$app] = $proc
    }

    $found = @{ CPions = $false; CPquant = $false }
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline -and -not ($found.CPions -and $found.CPquant)) {
        # Fail fast: a launcher that exited before its app answered will
        # never answer, so don't wait out the full timeout for it.
        foreach ($app in @("CPions", "CPquant")) {
            if (-not $found[$app] -and $launcherByApp[$app].HasExited) {
                Dump-LaunchLog
                Fail "$app launcher exited before serving"
            }
        }
        if (@($launchers | Where-Object { -not $_.HasExited }).Count -gt 0) {
            foreach ($port in 8765..8784) {
                if ($found.CPions -and $found.CPquant) { break }
                try {
                    $resp = Invoke-WebRequest -Uri "http://127.0.0.1:$port/" `
                        -UseBasicParsing -TimeoutSec 3
                    if ($resp.StatusCode -ne 200) { continue }
                    foreach ($app in @("CPions", "CPquant")) {
                        if (-not $found[$app] -and
                            $resp.Content -like "*<title>$app</title>*") {
                            Write-Host "Found $app on port $port (HTTP 200)"
                            $found[$app] = $true
                        }
                    }
                } catch {
                    # not up yet / not this port
                }
            }
        } else {
            Dump-LaunchLog
            Fail "launcher exited before both apps answered"
        }
        if (-not ($found.CPions -and $found.CPquant)) {
            Start-Sleep -Seconds 2
        }
    }

    if (-not ($found.CPions -and $found.CPquant)) {
        Write-Host "Timed out after ${TimeoutSec}s." -ForegroundColor Yellow
        Dump-LaunchLog
        Fail "did not find both <title>CPions</title> and <title>CPquant</title>"
    }
} finally {
    Stop-Launchers
}

# Allow the killed R children to go away, then assert no new R remains.
$orphanDeadline = (Get-Date).AddSeconds(10)
do {
    $newR = @(Get-Process R, Rterm -ErrorAction SilentlyContinue |
        Where-Object { $baselineR -notcontains $_.Id })
    if ($newR.Count -eq 0) { break }
    Start-Sleep -Seconds 1
} while ((Get-Date) -lt $orphanDeadline)
if ($newR.Count -gt 0) {
    Fail "R processes survived the launcher kill: $($newR.Id -join ', ')"
}

Write-Host "Smoke test passed: CPions and CPquant served HTTP 200, no R process remains."
exit 0
