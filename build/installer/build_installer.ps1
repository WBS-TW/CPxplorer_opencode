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

# Writes library\package-versions.txt from the current staging library.
# Called after the CRAN installs (so -StageOnly still gets one) and again
# after the slim CPxplorer install, which is the only install that
# happens after the first call.
function Write-PackageVersions {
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
}

$RepoRoot = (Resolve-Path "$PSScriptRoot\..\..").Path
if ([string]::IsNullOrEmpty($WorkDir)) { $WorkDir = Join-Path $PSScriptRoot "staging" }
if ([string]::IsNullOrEmpty($DistDir)) { $DistDir = Join-Path $RepoRoot "dist" }
$WorkDir = [System.IO.Path]::GetFullPath($WorkDir)
$RHome = [System.IO.Path]::GetFullPath($RHome)
# The staging tree is deleted recursively below, so -WorkDir must be a
# subdirectory of this script's folder or of %TEMP% -- never the repo,
# its parent, a drive root, or anything overlapping -RHome.
$allowedRoots = @($PSScriptRoot, $env:TEMP) | Where-Object { $_ }
$workDirAllowed = @($allowedRoots | Where-Object {
    $WorkDir -ine $_.TrimEnd('\') -and (Test-PathEqualOrUnder $WorkDir $_)
}).Count -gt 0
if (-not $workDirAllowed -or (Test-PathEqualOrUnder $WorkDir $RHome) `
    -or (Test-PathEqualOrUnder $RHome $WorkDir)) {
    Stop-Build "Unsafe -WorkDir '$WorkDir' (must be strictly under '$PSScriptRoot' or '$env:TEMP', and must not overlap -RHome '$RHome')"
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
# Strip version constraints first: "pkg (>= 1.0, < 2.0)" contains a comma
# that would otherwise be mistaken for a package separator.
$importText = $importText -replace '\([^)]*\)', ''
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
# Downloads go through curl.exe, not R's download.file(): on this build
# machine R's embedded libcurl is throttled to ~20 KB/s (and wininet
# hangs), while curl.exe/.NET fetch the same files at ~900 KB/s. Stage 0
# downloads the PACKAGES index with curl.exe, stage 1 plans the package
# closure in R from that local file, PowerShell downloads the zips, and
# stage 2 installs from the local files.
$lib = Join-Path $WorkDir "library"
$pkgVector = ($imports | ForEach-Object { '"' + $_ + '"' }) -join ", "
$manifestPath = Join-Path $WorkDir "pkg-manifest.csv"
$packagesDir = Join-Path $WorkDir "packages-index"
$packagesPath = Join-Path $packagesDir "PACKAGES"
$zipDir = Join-Path $WorkDir "pkg-zips"

$curl = (Get-Command curl.exe -ErrorAction SilentlyContinue).Source
if (-not $curl) { Stop-Build "curl.exe not found (expected in Windows 10/11 System32)" }
New-Item -ItemType Directory -Force $packagesDir | Out-Null
Write-Host "Downloading CRAN win.binary package index ..."
for ($round = 1; $round -le 3; $round++) {
    & $curl -fsSL --retry 3 --max-time 300 -o $packagesPath `
        "https://cloud.r-project.org/bin/windows/contrib/4.6/PACKAGES"
    if ($LASTEXITCODE -eq 0 -and (Test-Path $packagesPath) `
        -and (Get-Item $packagesPath).Length -gt 100000) { break }
    Write-Host "PACKAGES download failed (round $round), retrying ..."
    Start-Sleep -Seconds 10
}
if (-not (Test-Path $packagesPath) -or (Get-Item $packagesPath).Length -lt 100000) {
    Stop-Build "Failed to download the CRAN win.binary PACKAGES index"
}

$planScript = Join-Path $WorkDir "plan_pkgs.R"
@"
pkgs <- c($pkgVector)
lib <- normalizePath("$($lib -replace '\\', '/')", mustWork = TRUE)
# Isolate from the build machine's libraries: --vanilla does not clear
# R_LIBS_USER, and install.packages() deems a dependency installed if it
# is found on any .libPaths() entry -- so without this, dependencies
# already present in the developer's user library are never copied here.
Sys.unsetenv(c("R_LIBS_USER", "R_LIBS_SITE", "R_LIBS"))
.libPaths(c(lib, .Library))
options(timeout = 180)
# Read the index downloaded by curl.exe: R's download.file() is unreliable
# on this build machine (throttled libcurl, hanging wininet).
available <- available.packages(paste0("file:///", "$($packagesDir -replace '\\', '/')"))
if (nrow(available) == 0) stop("CRAN win.binary package index is empty")
missing_in_index <- setdiff(pkgs, rownames(available))
if (length(missing_in_index) > 0) {
    stop("Direct imports not in the CRAN win.binary index: ",
         paste(missing_in_index, collapse = ", "))
}
deps <- tools::package_dependencies(pkgs, db = available, recursive = TRUE)
closure <- unique(c(pkgs, unlist(deps)))
closure <- setdiff(closure[!is.na(closure)], "R")
# Base/recommended packages are not published as win.binary binaries.
closure <- intersect(closure, rownames(available))
url <- contrib.url("https://cloud.r-project.org", type = "win.binary")
manifest <- data.frame(package = closure,
                       version = available[closure, "Version"],
                       stringsAsFactors = FALSE)
manifest`$url <- paste0(url, "/", manifest`$package, "_", manifest`$version, ".zip")
write.csv(manifest, "$($manifestPath -replace '\\', '/')",
          row.names = FALSE, quote = FALSE)
cat("Manifest:", nrow(manifest), "packages\n")
"@ | Set-Content $planScript -Encoding ASCII

Write-Host "Planning CRAN binary package closure ..."
& (Join-Path $WorkDir "R\bin\R.exe") --vanilla --slave -f $planScript
if ($LASTEXITCODE -ne 0) { Stop-Build "Package planning failed" }
Remove-Item $planScript -ErrorAction SilentlyContinue
Remove-Item $packagesDir -Recurse -Force -ErrorAction SilentlyContinue

New-Item -ItemType Directory -Force $zipDir | Out-Null
$manifest = Import-Csv $manifestPath
$pending = @($manifest)
$noProgress = 0
# Batches of 8 per round; keep going until drained. A round that makes
# no progress three times in a row means the network is down -- give up.
for ($round = 1; $round -le 40 -and $pending.Count -gt 0; $round++) {
    $beforeCount = $pending.Count
    Write-Host "Downloading package binaries (round $round, $($pending.Count) remaining) ..."
    $jobs = @()
    foreach ($row in @($pending | Select-Object -First 8)) {
        $dest = Join-Path $zipDir "$($row.package)_$($row.version).zip"
        Remove-Item $dest -ErrorAction SilentlyContinue
        $proc = Start-Process -FilePath $curl -ArgumentList @(
            "-fsSL", "--retry", "2", "--max-time", "600", "-o", $dest, $row.url) `
            -PassThru -WindowStyle Hidden
        $jobs += [pscustomobject]@{ Row = $row; Dest = $dest; Proc = $proc }
    }
    $jobs | ForEach-Object { $_.Proc } | Wait-Process
    $results = foreach ($job in $jobs) {
        $ok = $job.Proc.ExitCode -eq 0 -and (Test-Path $job.Dest) `
            -and (Get-Item $job.Dest).Length -gt 1000
        if ($ok) {
            # Reject truncated downloads: a zip starts with "PK".
            $bytes = [System.IO.File]::ReadAllBytes($job.Dest)[0..1]
            $ok = $bytes[0] -eq 0x50 -and $bytes[1] -eq 0x4B
        }
        [pscustomobject]@{ Row = $job.Row; Ok = $ok }
    }
    $done = @($results | Where-Object Ok | ForEach-Object { $_.Row.package })
    # Keep failed jobs and everything not attempted yet; only drop successes.
    $pending = @($pending | Where-Object { $_.package -notin $done })
    if ($pending.Count -lt $beforeCount) { $noProgress = 0 } else { $noProgress++ }
    if ($noProgress -ge 3) { break }
    if ($pending.Count -gt 0) { Start-Sleep -Seconds 5 }
}
if ($pending.Count -gt 0) {
    Stop-Build "Failed to download package binaries: $($pending.package -join ', ')"
}
Remove-Item $manifestPath -ErrorAction SilentlyContinue

$installScript = Join-Path $WorkDir "install_zips.R"
@"
pkgs <- c($pkgVector)
lib <- normalizePath("$($lib -replace '\\', '/')", mustWork = TRUE)
Sys.unsetenv(c("R_LIBS_USER", "R_LIBS_SITE", "R_LIBS"))
.libPaths(c(lib, .Library))
zips <- list.files("$($zipDir -replace '\\', '/')", pattern = "\\.zip$",
                   full.names = TRUE)
if (length(zips) == 0) stop("No downloaded package zips found")
# install.packages() from local files skips a package whose dependencies
# are not installed yet, so repeat passes until a pass installs nothing.
# Only attempt zips for packages not installed yet (reinstalling the
# whole set every pass is wasteful).
pkg_of_zip <- function(z) sub("_.*$", "", basename(z))
for (pass in 1:10) {
    installed <- rownames(installed.packages(lib.loc = lib))
    todo <- zips[!vapply(zips, function(z) pkg_of_zip(z) %in% installed,
                         logical(1))]
    if (length(todo) == 0) break
    tryCatch(install.packages(todo, repos = NULL, type = "win.binary", lib = lib),
             error = function(e) cat("install pass error:", conditionMessage(e), "\n"))
    after <- rownames(installed.packages(lib.loc = lib))
    cat("Install pass", pass, ":", length(todo), "attempted,",
        length(after), "installed total\n")
    if (length(after) <= length(installed)) break
}

# Direct imports plus the full transitive closure, minus base/recommended
# packages (those ship in .Library). install.packages() can skip a binary
# with a warning while the direct imports still install, so check both.
missing_packages <- function() {
    info <- installed.packages(lib.loc = lib)
    installed <- rownames(info)
    missing <- setdiff(pkgs, installed)
    if (length(missing) == 0) {
        deps <- tools::package_dependencies(pkgs, db = info, recursive = TRUE)
        required <- unique(unlist(deps))
        required <- setdiff(required[!is.na(required)], "R")
        base_pkgs <- rownames(installed.packages(lib.loc = .Library))
        required <- setdiff(required, base_pkgs)
        missing <- setdiff(required, installed)
    }
    missing
}
missing <- missing_packages()
if (length(missing) > 0) {
    stop("CRAN binary install missing: ", paste(missing, collapse = ", "))
}
cat("Installed", length(rownames(installed.packages(lib.loc = lib))),
    "packages into", lib, "\n")
"@ | Set-Content $installScript -Encoding ASCII

Write-Host "Installing downloaded binaries into $lib ..."
& (Join-Path $WorkDir "R\bin\R.exe") --vanilla --slave -f $installScript
if ($LASTEXITCODE -ne 0) {
    Stop-Build "Package install failed (see output above; no source fallback)"
}
Remove-Item $installScript -ErrorAction SilentlyContinue
Remove-Item $zipDir -Recurse -Force -ErrorAction SilentlyContinue

Write-PackageVersions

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
    # Use the staged R, not the build machine's: CMD INSTALL's dependency
    # check must consult only the staging library, never the dev library.
    $stagedR = Join-Path $WorkDir "R\bin\R.exe"
    & $stagedR CMD build --no-build-vignettes $pkgSrc
    if ($LASTEXITCODE -ne 0) { Stop-Build "R CMD build failed" }
    $tarball = Get-ChildItem -Path $WorkDir -Filter "CPxplorer_*.tar.gz" |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $tarball) { Stop-Build "CPxplorer tarball not found in $WorkDir" }
    Write-Host "Installing $($tarball.Name) into $lib ..."
    & $stagedR CMD INSTALL --build "--library=$lib" `
        $tarball.FullName
    if ($LASTEXITCODE -ne 0) { Stop-Build "R CMD INSTALL of CPxplorer failed" }
} finally { Pop-Location }
# Assert the installed package is actually slim: a silent deletion
# failure above would otherwise ship ~713 MB of demo data. Installed
# inst/ files merge into the package root.
$installedPkg = Join-Path $lib "CPxplorer"
$demoDir = Join-Path $installedPkg "cpxplorer-demo_2026-04-01"
if (@(Get-ChildItem -Path $demoDir -Recurse -Filter "*.sky*" `
        -ErrorAction SilentlyContinue).Count -ne 0) {
    Stop-Build "Slim build failed: *.sky* files remain in installed CPxplorer"
}
if (@(Get-ChildItem -Path $installedPkg -Recurse -Filter "*.mp4" `
        -ErrorAction SilentlyContinue).Count -ne 0) {
    Stop-Build "Slim build failed: *.mp4 remains in installed CPxplorer"
}
if (-not (Test-Path (Join-Path $demoDir "GC\SkylineReportGC_NCI_Orbi_demo.xlsx"))) {
    Stop-Build "Slim build failed: demo SkylineReportGC_NCI_Orbi_demo.xlsx missing"
}
$zip = Get-ChildItem -Path $WorkDir -Filter "CPxplorer_*.zip" |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $zip) { Stop-Build "CPxplorer binary zip not found in $WorkDir" }
# CPxplorer itself is installed only now; regenerate so the versions
# file includes it.
Write-PackageVersions

if (-not $SkipSmokeTest) {
    Write-Host "Smoke-testing staged tree..."
    & "$PSScriptRoot\smoke_test.ps1" -InstallRoot $WorkDir
    if ($LASTEXITCODE -ne 0) { Stop-Build "Smoke test failed" }
}

# The smoke test above writes app\launch*.log (and may leave a
# browser-profile-* dir) into the staging tree; Inno packs app\* wholesale,
# so purge those runtime artifacts or every shipped installer carries a
# stale build-machine log. launch.R recreates the logs on first launch.
Get-ChildItem -Path (Join-Path $WorkDir "app") -Filter "launch*.log" `
    -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue
Get-ChildItem -Path (Join-Path $WorkDir "app") -Directory `
    -Filter "browser-profile-*" -ErrorAction SilentlyContinue |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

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
# Ship the installation instructions next to the installer so users see
# them before installing (the installed tree carries README.txt instead).
Copy-Item "$PSScriptRoot\install_instructions.txt" $DistDir -Force
Write-Host "Installer: $setupExe ($([math]::Round((Get-Item $setupExe).Length / 1MB, 1)) MB)"
Write-Host "Build complete."
