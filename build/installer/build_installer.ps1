# Stages a self-contained CPxplorer install tree (bundled R + fresh CRAN
# binary packages + slim CPxplorer + native launchers) and, unless
# -StageOnly, builds the slim package, smoke-tests it, and compiles the
# Inno Setup installer. CRAN is used at build time only; the result is
# fully offline. R must be 4.6.x. See docs/superpowers/plans/...
#
# Usage:
#   powershell -NoProfile -File build\installer\build_installer.ps1 `
#       -RHome "C:\Program Files\R\R-4.6.1" [-StageOnly] [-SkipSmokeTest]

param(
    [Parameter(Mandatory = $true)][string]$RHome,
    [string]$WorkDir = "",
    [string]$DistDir = "",
    [string]$InnoSetup = "ISCC.exe",
    [switch]$StageOnly,
    [switch]$SkipSmokeTest
)

$ErrorActionPreference = "Stop"

function Stop-Build([string]$Message) {
    Write-Host "ERROR: $Message" -ForegroundColor Red
    exit 1
}

function Test-PathEqualOrUnder {
    param([string]$Child, [string]$Parent)
    $childNorm = $Child.TrimEnd('\') + '\'
    $parentNorm = $Parent.TrimEnd('\') + '\'
    return $childNorm -eq $parentNorm -or $childNorm.StartsWith($parentNorm, [System.StringComparison]::OrdinalIgnoreCase)
}

$RepoRoot = (Resolve-Path "$PSScriptRoot\..\..").Path
if ([string]::IsNullOrEmpty($WorkDir)) { $WorkDir = Join-Path $PSScriptRoot "staging" }
if ([string]::IsNullOrEmpty($DistDir)) { $DistDir = Join-Path $RepoRoot "dist" }
$WorkDir = [System.IO.Path]::GetFullPath($WorkDir)
$RHome = [System.IO.Path]::GetFullPath($RHome)
if ($WorkDir -match '^[A-Z]:\\?$' -or $WorkDir -eq $RepoRoot `
    -or (Test-PathEqualOrUnder $WorkDir $RHome) -or (Test-PathEqualOrUnder $RHome $WorkDir)) {
    Stop-Build "Unsafe -WorkDir '$WorkDir' (must not be the repo root, a drive root, or overlap with -RHome '$RHome')"
}
if (-not (Test-Path (Join-Path $RHome "bin\R.exe"))) {
    Stop-Build "R.exe not found under -RHome '$RHome'"
}

Write-Host "== CPxplorer installer build =="
Write-Host "RHome:   $RHome"
Write-Host "WorkDir: $WorkDir"
Write-Host "DistDir: $DistDir"

# --- R version gate: exactly 4.6.x ---------------------------------------
$version = & (Join-Path $RHome "bin\R.exe") --vanilla --slave -e `
    "cat(paste0(R.version`$major, '.', R.version`$minor))"
if ($LASTEXITCODE -ne 0) { Stop-Build "Could not read R version from $RHome" }
$version = $version.Trim()
if ($version -notmatch '^4\.6\.') {
    Stop-Build "R version is $version; this build requires R 4.6.x"
}
Write-Host "R version: $version (OK)"

# --- Install set: parse Imports: from DESCRIPTION -------------------------
$descLines = Get-Content (Join-Path $RepoRoot "DESCRIPTION")
$inImports = $false
$importText = ""
foreach ($line in $descLines) {
    if ($line -match '^Imports:\s*(.*)$') {
        $inImports = $true
        $importText += " " + $Matches[1]
    } elseif ($inImports) {
        if ($line -match '^\s+(\S.*)$') {
            $importText += " " + $Matches[1]
        } else { break }
    }
}
$imports = @($importText -split ',' | ForEach-Object {
    ($_.Trim() -split '\s+')[0]
} | Where-Object { $_ -ne "" })
if ($imports.Count -eq 0) { Stop-Build "No Imports parsed from DESCRIPTION" }
Write-Host "Imports ($($imports.Count)): $($imports -join ', ')"

# --- Fresh staging tree ----------------------------------------------------
if (Test-Path $WorkDir) { Remove-Item -Recurse -Force $WorkDir }
New-Item -ItemType Directory -Force -Path (Join-Path $WorkDir "library") | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $WorkDir "app") | Out-Null

Write-Host "Copying R tree (excluding user win-library)..."
& robocopy $RHome (Join-Path $WorkDir "R") /E `
    /XD "$RHome\library\win-library" /NFL /NDL /NJH /NJS /NP
if ($LASTEXITCODE -ge 8) { Stop-Build "robocopy of R failed (code $LASTEXITCODE)" }
if (-not (Test-Path (Join-Path $WorkDir "R\bin\R.exe"))) {
    Stop-Build "Staged R.exe missing after copy"
}

Copy-Item "$PSScriptRoot\launch.R" (Join-Path $WorkDir "app\launch.R")
Copy-Item "$PSScriptRoot\README.txt" (Join-Path $WorkDir "README.txt")
Write-Host "Compiling native launchers..."
& "$PSScriptRoot\compile_launchers.ps1" -OutDir $WorkDir
if ($LASTEXITCODE -ne 0) { Stop-Build "Launcher compilation failed" }

# --- Fresh CRAN binary installs into the staging library -------------------
$lib = Join-Path $WorkDir "library"
$pkgVector = ($imports | ForEach-Object { '"' + $_ + '"' }) -join ", "
$installScript = Join-Path $WorkDir "install_pkgs.R"
@"
pkgs <- c($pkgVector)
lib <- normalizePath("$($lib -replace '\\', '/')", mustWork = TRUE)
# Isolate from the build machine's libraries: --vanilla does not clear
# R_LIBS_USER, and install.packages() deems a dependency installed if it
# is found on any .libPaths() entry -- so without this, dependencies
# already present in the developer's user library are never copied here.
Sys.unsetenv(c("R_LIBS_USER", "R_LIBS_SITE", "R_LIBS"))
.libPaths(c(lib, .Library))
options(repos = c(CRAN = "https://cloud.r-project.org"), timeout = 600)
install.packages(pkgs, lib = lib, type = "win.binary",
                 dependencies = c("Depends", "Imports", "LinkingTo"),
                 Ncpus = as.integer(Sys.getenv("NUMBER_OF_PROCESSORS", "2")))
info <- installed.packages(lib.loc = lib)
installed <- rownames(info)
missing <- setdiff(pkgs, installed)
if (length(missing) > 0) {
    stop("CRAN binary install missing: ", paste(missing, collapse = ", "))
}
# Catch a missing transitive binary: install.packages() can skip one with
# a warning while the direct imports still install. Base/recommended
# packages ship in .Library, so only staging-library installs are required.
deps <- tools::package_dependencies(pkgs, db = info, recursive = TRUE)
required <- unique(unlist(deps))
required <- setdiff(required[!is.na(required)], "R")
base_pkgs <- rownames(installed.packages(lib.loc = .Library))
required <- setdiff(required, base_pkgs)
missing_dep <- setdiff(required, installed)
if (length(missing_dep) > 0) {
    stop("CRAN binary install missing dependency: ",
         paste(missing_dep, collapse = ", "))
}
cat("Installed", length(installed), "packages into", lib, "\n")
"@ | Set-Content $installScript -Encoding ASCII

Write-Host "Installing CRAN Windows binaries into $lib ..."
& (Join-Path $WorkDir "R\bin\R.exe") --vanilla --slave -f $installScript
if ($LASTEXITCODE -ne 0) {
    Stop-Build "Package install failed (see output above; no source fallback)"
}
Remove-Item $installScript -ErrorAction SilentlyContinue

$versionsScript = Join-Path $WorkDir "write_versions.R"
@"
lib <- normalizePath("$($lib -replace '\\', '/')", mustWork = TRUE)
info <- installed.packages(lib.loc = lib)
out <- data.frame(package = rownames(info), version = info[, "Version"],
                  stringsAsFactors = FALSE)
out <- out[order(out`$package), ]
write.csv(out, "$((Join-Path $lib 'package-versions.txt') -replace '\\', '/')",
          row.names = FALSE, quote = FALSE)
cat("Wrote", nrow(out), "rows to package-versions.txt\n")
"@ | Set-Content $versionsScript -Encoding ASCII
& (Join-Path $WorkDir "R\bin\R.exe") --vanilla --slave -f $versionsScript
if ($LASTEXITCODE -ne 0) { Stop-Build "Writing package-versions.txt failed" }
Remove-Item $versionsScript -ErrorAction SilentlyContinue

if ($StageOnly) {
    Write-Host "StageOnly: done."
    exit 0
}

# --- Slim CPxplorer build ---------------------------------------------------
# Copy the repo (minus .git, staging, dist) to package-src, drop the
# ~713 MB *.sky* demo data and the tutorial video, build a binary zip,
# and install it into the staging library. The repo's inst/ is untouched.
$pkgSrc = Join-Path $WorkDir "package-src"
Write-Host "Copying repo to $pkgSrc (slim build)..."
& robocopy $RepoRoot $pkgSrc /E `
    /XD "$RepoRoot\.git" "$RepoRoot\build\installer\staging" $WorkDir "$RepoRoot\dist" `
    /NFL /NDL /NJH /NJS /NP
if ($LASTEXITCODE -ge 8) { Stop-Build "robocopy of repo failed (code $LASTEXITCODE)" }
Get-ChildItem -Path (Join-Path $pkgSrc "inst\cpxplorer-demo_2026-04-01") -Recurse `
    -Filter "*.sky*" -Force -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue
Get-ChildItem -Path (Join-Path $pkgSrc "inst") -Filter "*.mp4" -Force `
    -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

# R CMD build --binary is not accepted by this R build (it builds a
# tar.gz and warns), so build the tar.gz then use INSTALL --build,
# which installs the package and leaves CPxplorer_*.zip in the cwd.
Write-Host "Building slim CPxplorer binary..."
Push-Location $WorkDir
try {
    & (Join-Path $RHome "bin\R.exe") CMD build --no-build-vignettes $pkgSrc
    if ($LASTEXITCODE -ne 0) { Stop-Build "R CMD build failed" }
    $tarball = Get-ChildItem -Path $WorkDir -Filter "CPxplorer_*.tar.gz" |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $tarball) { Stop-Build "CPxplorer tarball not found in $WorkDir" }
    Write-Host "Installing $($tarball.Name) into $lib ..."
    & (Join-Path $RHome "bin\R.exe") CMD INSTALL --build "--library=$lib" `
        $tarball.FullName
    if ($LASTEXITCODE -ne 0) { Stop-Build "R CMD INSTALL of CPxplorer failed" }
} finally { Pop-Location }
$zip = Get-ChildItem -Path $WorkDir -Filter "CPxplorer_*.zip" |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $zip) { Stop-Build "CPxplorer binary zip not found in $WorkDir" }

if (-not $SkipSmokeTest) {
    Write-Host "Smoke-testing staged tree..."
    & "$PSScriptRoot\smoke_test.ps1" -InstallRoot $WorkDir
    if ($LASTEXITCODE -ne 0) { Stop-Build "Smoke test failed" }
}

# --- Inno Setup compile ------------------------------------------------------
$innoExe = $null
$onPath = Get-Command $InnoSetup -ErrorAction SilentlyContinue
if ($onPath) {
    $innoExe = $onPath.Source
} else {
    foreach ($candidate in @(
            (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe"),
            "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
            "C:\Program Files\Inno Setup 6\ISCC.exe")) {
        if (Test-Path $candidate) { $innoExe = $candidate; break }
    }
}
if (-not $innoExe) {
    Stop-Build "Inno Setup compiler not found (-InnoSetup '$InnoSetup' not on PATH and no ISCC.exe in the usual install locations; install Inno Setup 6 or pass -InnoSetup <path to ISCC.exe>)"
}
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
Write-Host "Compiling Inno Setup installer with $innoExe ..."
& $innoExe "/DSourceRoot=$WorkDir" "/DOutputDir=$DistDir" `
    "$PSScriptRoot\CPxplorer.iss"
if ($LASTEXITCODE -ne 0) { Stop-Build "Inno Setup compile failed" }
$setupExe = Join-Path $DistDir "CPxplorer-1.0-Windows-Setup.exe"
if (-not (Test-Path $setupExe)) {
    Stop-Build "Installer not produced at $setupExe"
}
Write-Host "Installer: $setupExe ($([math]::Round((Get-Item $setupExe).Length / 1MB, 1)) MB)"
Write-Host "Build complete."
