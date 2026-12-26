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

# Regression guards on the launcher source (plan Task 2): the launchers
# must drive R.exe --vanilla --slave against app\launch.R, open a
# standalone --app browser window, kill the server tree with taskkill,
# and set CPXPLORER_HOME. Rscript.exe crashes with -f on R 4.6.1, so no
# code (non-comment) line may reference it.
# Check code lines only: a mention in a // comment must not satisfy a
# guard (e.g. the header comment itself says "--app" and "Rscript.exe").
$codeLines = Get-Content -Path "$PSScriptRoot\AppLauncher.cs" |
    Where-Object { $_ -notmatch '^\s*//' }
$codeText = $codeLines -join "`n"
foreach ($required in @("--vanilla --slave", "launch.R", "--app",
                        "taskkill", "CPXPLORER_HOME")) {
    if ($codeText -notmatch [regex]::Escape($required)) {
        throw "AppLauncher.cs is missing required launcher behavior: $required"
    }
}
if ($codeLines -match 'Rscript') {
    throw "AppLauncher.cs code references Rscript (use R.exe --vanilla --slave)"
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
