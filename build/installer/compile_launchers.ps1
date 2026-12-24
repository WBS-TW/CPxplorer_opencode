# Compiles CPions.exe and CPquant.exe from AppLauncher.cs using the
# built-in .NET Framework csc.exe (no .NET SDK needed).
# Usage: powershell -NoProfile -File build\installer\compile_launchers.ps1 -OutDir <dir>

param(
    [string]$OutDir = (Join-Path $env:TEMP "CPxplorer-launchers")
)

$csc = @(
    "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
    "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $csc) {
    throw "csc.exe (built-in .NET Framework compiler) not found"
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

foreach ($app in @("CPions", "CPquant")) {
    $out = Join-Path $OutDir "$app.exe"
    & $csc /nologo /target:winexe /platform:x64 `
        /reference:System.Windows.Forms.dll `
        /reference:System.Net.dll `
        /reference:System.Drawing.dll `
        "/out:$out" "$PSScriptRoot\AppLauncher.cs"
    if ($LASTEXITCODE -ne 0) { throw "csc.exe failed for $app.exe" }
    if (-not (Test-Path $out) -or (Get-Item $out).Length -eq 0) {
        throw "$out was not created"
    }
    Write-Host "Built $out"
}
