# Standalone Windows Installer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship CPxplorer for Windows users who have no R/RStudio as one fully offline, unsigned, per-user (no-admin) `.exe` installer on GitHub Releases, whose CPions/CPquant shortcuts open both apps in the default browser on localhost.

**Architecture:** Inno Setup bundles a copy of R 4.6.x, a prebuilt package library (18 `Imports` + transitive closure + a slimmed CPxplorer), and a single R launcher (`app/launch.R`). Two native `.exe` launchers (`CPions.exe`, `CPquant.exe`, one C# source compiled with built-in `csc.exe`) start the server hidden via `R.exe --vanilla --slave -f app\launch.R --args <App> <port>`, wait for HTTP 200, then open a standalone Edge/Chrome `--app` window and kill the server when it closes. A PowerShell build script stages that tree from the build machine's R, smoke-tests the staged tree over HTTP before compiling the installer, and a silent-install test verifies the compiled installer end to end.

> **Revised 2026-12-24 (owner):** standalone `.exe` + standalone browser window replaces the `.bat` + default-browser-tab design. `Rscript.exe -f` crashes (0xC0000005) on R 4.6.1 — launchers must use `R.exe`.

**Tech Stack:** R 4.6.x (x64, Windows 10/11), Shiny, CRAN Windows binaries, Inno Setup 6, PowerShell 5.1+.

**Spec:** `docs/superpowers/specs/2026-12-24-standalone-windows-installer-design.md` (approved 2026-12-24, all defaults accepted).

## Global Constraints

- Offline: no internet at install or run time; CRAN is build-time only.
- Unsigned installer for v1; document the SmartScreen "More info → Run anyway" step.
- Distribution: GitHub Release asset `CPxplorer-1.0-Windows-Setup.exe` on `WBS-TW/CPxplorer`.
- Platform: x64 Windows 10/11 only (R 4.6 requires UCRT; no ARM, no Windows < 10).
- R pinned to 4.6.x on the build machine; build script refuses any other minor version.
- Install target: `%LOCALAPPDATA%\Programs\CPxplorer`, `PrivilegesRequired=lowest`, never elevation.
- Apps bind to `127.0.0.1` only; ports probed from 8765:8784, never hard-coded.
- Bundled library only at run time: `R.exe --vanilla --slave`, `.libPaths()` restricted to the bundled `library\` + base `.Library`; no `devtools::load_all()`. Never `Rscript.exe -f` (crashes on R 4.6.1).
- Package versions: latest CRAN Windows binaries at build time, smoke-tested, recorded in `library\package-versions.txt`; no lockfile.
- Slimming is build-time only (staging copy): remove `*.sky*` demo files and the tutorial `.mp4` from the staging copy; the repo's `inst/` is never modified.
- The 18 `Imports` in `DESCRIPTION` are the install set; `Suggests` (testthat, shinytest2, waldo) are never installed for end users.

## Review Focus

- Two apps (or the same app twice) launched at once → second launch must not fail on a busy port; `find_free_port()` must skip occupied ports and return distinct ports.
- User already has R / a personal library → bundled-library-only launch must not leak the user's `R_LIBS_USER` or site library into the app.
- A CRAN Windows binary missing for a dependency → build must fail loudly, never silently compile from source (or hang for a non-technical user).
- Launcher invoked with a missing/invalid app argument or from an unknown location → plain-language error + log file, non-zero exit, no silent death.
- Closing the console window while the app runs → the server must stop (no orphaned `Rscript` holding the port).

---

### Task 1: Launcher (`app/launch.R`) with unit tests

**Files:**
- Create: `build/installer/launch.R`
- Test: `build/installer/test-launch.R`

**Interfaces:**
- Produces (all in `launch.R`, sourced by tests without side effects):
  - `file_arg_from_command_args(args = commandArgs(trailingOnly = FALSE))` → `character(1)`: the file from `--file=X` **or** the argument after `-f`; `NA_character_` if neither.
  - `get_install_root()` → `character(1)`: `Sys.getenv("CPXPLORER_HOME")` if non-empty; else `dirname(dirname(normalizePath(file_arg)))`; else `stop("cannot determine install root: set CPXPLORER_HOME or run via -f")`.
  - `bundled_lib(root)` → `file.path(root, "library")`.
  - `find_free_port(ports = 8765:8784)` → `integer(1)`: first port in `ports` on which a server socket can be bound on `127.0.0.1`; `stop("no free port in 8765:8784")` if none. Must close the probe socket before returning.
  - `parse_app_arg(args)` → `"CPions"` or `"CPquant"`: `args[1]` must be exactly one of those; otherwise `stop("usage: launch.R CPions|CPquant [port]")`. Extra args beyond a second are rejected.
  - `parse_port_arg(args)` → `integer(1)` or `NULL`: `NULL` if `length(args) < 2`; else `args[2]` must be a single integer in `1:65535`; otherwise `stop("usage: launch.R CPions|CPquant [port]")`.
  - `launch_app(app, root, port = NULL)` → invisible `integer(1)` port. Sets `.libPaths(c(bundled_lib(root), .Library))` (bundled library + base only), loads `CPxplorer` with `library(CPxplorer, quietly = TRUE)`, calls `shiny::runApp(app_fn(), host = "127.0.0.1", port = if (is.null(port)) find_free_port() else port, launch.browser = FALSE)` where `app_fn()` is `CPions` or `CPquant`. Prints `Serving <app> at http://127.0.0.1:<port>` before serving. (Browser opening is the `.exe` launcher's job, Task 2.)
  - `main(args = commandArgs(trailingOnly = TRUE))`: `tryCatch(launch_app(parse_app_arg(args), get_install_root(), parse_port_arg(args)), error = handler)` where the handler writes the condition message to `file.path(root, "app", "launch-error.log")` when a root is determinable (otherwise `tempdir()`), prints the message, and calls `quit(save = "no", status = 1L)`.
  - Main guard at the bottom: `if (sys.nframe() == 0L) main()`.
- Consumes: nothing from later tasks. Task 2's exe calls `R.exe --vanilla --slave -f app\launch.R --args <App> <port>`.

- [ ] **Step 1: Write the failing test** `build/installer/test-launch.R`: locate `launch.R` via `file_arg_from_command_args()`-equivalent logic handling both `--file=` and `-f <path>`, source it, then assert: `parse_app_arg("CPions") == "CPions"`, `parse_app_arg("CPquant") == "CPquant"`, empty / `"cpions"` / 3 args error; `parse_port_arg("CPions")` is `NULL`, `parse_port_arg(c("CPions", "8765"))` is `8765L`, `"abc"` / `"0"` / `"70000"` error; `bundled_lib("C:/x") == "C:/x/library"`; `file_arg_from_command_args` handles `--file=X`, `-f X`, and neither; `CPXPLORER_HOME` wins, `--file=`/`-f` fallback, error when neither; `find_free_port(8765:8770)` returns an integer in range and skips an occupied port.

- [ ] **Step 2: Run it to verify it fails**

Run: `& "C:\Program Files\R\R-4.6.1\bin\R.exe" --vanilla --slave -f build\installer\test-launch.R` (NOT `Rscript.exe -f` — crashes on R 4.6.1.)
Expected: FAIL — `launch.R` does not exist.

- [ ] **Step 3: Implement `build/installer/launch.R`** with the interfaces above. `find_free_port()` uses a client-connect probe (`server = FALSE, blocking = FALSE, open = "r"`): connection refused = free, accepted = occupied (close it and try the next). A `server = TRUE` probe blocks waiting for a client even with `open = "rb"` (verified on R 4.6.1).

- [ ] **Step 4: Run the test to verify it passes**

Run: same command as Step 2. Expected: exit 0, `test-launch.R: all checks passed`.

- [ ] **Step 5: Commit**

```bash
git add build/installer/launch.R build/installer/test-launch.R
git commit -m "feat(installer): add localhost launcher with free-port probing"
```

---

### Task 2: Native `.exe` launchers and installed README

**Files:**
- Create: `build/installer/AppLauncher.cs` (single source; app name from the exe file name)
- Create: `build/installer/README.txt`
- Create: `build/installer/compile_launchers.ps1` (compiles both exes with built-in `csc.exe`)

**Interfaces:**
- Consumes: Task 1's `launch.R` (`app\launch.R` in the install tree).
- Produces: `CPions.exe` and `CPquant.exe` at the install root. Behaviour: install root = exe's own directory; probe first free port 8765:8784 with `TcpListener`; start `R\bin\R.exe --vanilla --slave -f "<root>\app\launch.R" --args <App> <port>` hidden (`CreateNoWindow`, stdout/stderr → `app\launch.log`, env `CPXPLORER_HOME=<root>`); poll `http://127.0.0.1:<port>/` (≤120 s) for HTTP 200 containing `<title><App></title>`, bailing early if the server exits; open a standalone window via Edge/Chrome `--app=<url> --user-data-dir="<root>\app\browser-profile-<App>" --window-size=1366,900` (dedicated profile so exit is waitable), falling back to `Process.Start(url)`; when the window closes (or, fallback, when the server exits) kill the server tree via `taskkill /T /F` and exit 0; on any failure show a `MessageBox` naming `app\launch.log` and exit 1. `--smoke` (argv) skips the browser and waits for the server. No console window, no `.bat`.
- `compile_launchers.ps1`: finds `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`, compiles `/target:win32exe /platform:x64 /reference:System.Windows.Forms.dll,System.Net.dll,System.Drawing.dll` to `$OutDir\CPions.exe` and `CPquant.exe`; asserts both exist and are non-empty. `README.txt`: plain language, no R jargon — double-click CPions/CPquant (Start Menu), a window opens by itself, close the window to stop, downloads go wherever the browser saves them, uninstall via Start Menu / Windows Settings, SmartScreen "More info → Run anyway".

- [ ] **Step 1: Write `AppLauncher.cs` and `README.txt`**.

- [ ] **Step 2: Compile and verify statically**: `powershell -NoProfile -File build\installer\compile_launchers.ps1 -OutDir $env:TEMP\launchers-test`; assert both exes exist; assert source contains `--vanilla --slave`, `launch.R`, `--app`, `taskkill`, `CPXPLORER_HOME`, and no `Rscript`.

- [ ] **Step 3: Commit**

```bash
git add build/installer/AppLauncher.cs build/installer/README.txt build/installer/compile_launchers.ps1
git commit -m "feat(installer): add native CPions/CPquant exe launchers opening a standalone browser window"
```

---

### Task 3: Build script — stage R and packages

**Files:**
- Create: `build/installer/build_installer.ps1`
- Modify: `.gitignore` (append `build/installer/staging/`, `dist/`, `*.exe`)

**Interfaces:**
- `build_installer.ps1` parameters: `[string]$RHome` (required, e.g. `C:\Program Files\R\R-4.6.1`), `[string]$WorkDir = "$PSScriptRoot\staging"`, `[string]$DistDir = (repo root)\dist`, `[string]$InnoSetup = "ISCC.exe"`, `[switch]$StageOnly`, `[switch]$SkipSmokeTest`.
- Produces staging tree: `$WorkDir\R\` (copy of `$RHome` except `library\win-library\*` user packages — keep the base `library` as shipped with R), `$WorkDir\library\` (fresh CRAN installs + CPxplorer, Task 4), `$WorkDir\app\launch.R`, `$WorkDir\CPions.exe`, `$WorkDir\CPquant.exe` (compiled via `compile_launchers.ps1`), `$WorkDir\README.txt`, `$WorkDir\library\package-versions.txt`.
- R version gate: run `& "$RHome\bin\R.exe" --vanilla --slave -e 'cat(R.version$major, ".", R.version$minor)'`; abort unless major/minor is exactly `4.6`.
- Install set: parse the `Imports:` block from the repo `DESCRIPTION` (commas, strip whitespace), install with `install.packages(pkgs, lib = $WorkDir\library, type = "win.binary", repos = "https://cloud.r-project.org", dependencies = c("Depends", "Imports", "LinkingTo"), Ncpus = $env:NUMBER_OF_PROCESSORS)` via a staged `R.exe --vanilla --slave -f` helper script; afterwards assert every parsed package is in `installed.packages(lib.loc = $WorkDir\library)` and abort on any miss (no source fallback).
- `-StageOnly` stops after the R copy + package install + versions file, before Tasks 4–5 steps.

- [ ] **Step 1: Write the failing verification** — a one-liner run against a fresh staging tree that must fail before the script exists:

Run: `powershell -NoProfile -File build\installer\build_installer.ps1 -RHome "C:\Program Files\R\R-4.6.1" -StageOnly`
Expected: FAIL — script file not found.

- [ ] **Step 2: Implement the R-version gate, R copy, and package install** in `build_installer.ps1` (with the `.gitignore` additions). Print each stage; abort with a clear message on any failure. Write `package-versions.txt` (CSV: `package,version`) from `installed.packages(lib.loc = $WorkDir\library)` filtered to the parsed `Imports` closure.

- [ ] **Step 3: Run with `-StageOnly`** and verify: `$WorkDir\R\bin\R.exe` exists; `& $WorkDir\R\bin\R.exe --vanilla --slave -e '.libPaths("'"$WorkDir\library"'"); stopifnot(all(c("shiny","dplyr","readxl","openxlsx","RSQLite","enviPat","plotly","DT") %in% rownames(installed.packages(lib.loc = "'"$WorkDir\library"'"))))'` exits 0; `package-versions.txt` exists and has ≥ 97 rows (18 direct + closure).

- [ ] **Step 4: Commit**

```bash
git add build/installer/build_installer.ps1 .gitignore
git commit -m "feat(installer): stage bundled R and CRAN binary packages"
```

---

### Task 4: Slim CPxplorer build + staged-tree smoke test

**Files:**
- Create: `build/installer/smoke_test.ps1`
- Modify: `build/installer/build_installer.ps1` (add slim-build, binary install, smoke-test invocation after Task 3 steps; `-SkipSmokeTest` skips only the HTTP probe)

**Interfaces:**
- Consumes: Task 3 staging tree; Task 1 `launch.R`; Task 2 exes.
- `smoke_test.ps1` parameters: `[string]$InstallRoot` (staging dir), `[int]$TimeoutSec = 120`. Starts `$InstallRoot\CPions.exe --smoke` and `$InstallRoot\CPquant.exe --smoke` via `Start-Process` (no browser, no console). Polls ports 8765:8784 (every 2 s until timeout) for HTTP 200 whose body contains `<title>CPions</title>` and `<title>CPquant</title>`; on success kills both launcher processes with `taskkill /T /F` and asserts no `R.exe`/`Rterm.exe` child remains, then exits 0; on timeout dumps `$InstallRoot\app\launch.log` and exits 1. (A `--smoke` root without `app\launch.R` must exit 1 quickly.)
- Build script slim step: copy the repo (excluding `.git`, `build/installer/staging`, `dist`) to `$WorkDir\package-src`; delete `$WorkDir\package-src\inst\cpxplorer-demo_2026-04-01\**\*.sky*` and `$WorkDir\package-src\inst\*.mp4`; build with `& "$RHome\bin\R.exe" CMD build --binary --no-build-vignettes $WorkDir\package-src` (output zip in `$WorkDir\`); install with `& "$RHome\bin\R.exe" CMD INSTALL --library=$WorkDir\library $WorkDir\CPxplorer_*.zip`; then invoke `smoke_test.ps1` against `$WorkDir` unless `-SkipSmokeTest`.

- [ ] **Step 1: Write `smoke_test.ps1`** as specified, then run it against a hand-made root that has no `app\launch.R` and verify it exits 1 within a short timeout (`-TimeoutSec 10`).

- [ ] **Step 2: Implement the slim-build + install + smoke invocation** in `build_installer.ps1`.

- [ ] **Step 3: Run the full build script** (no switches) and verify: exit 0; `& $WorkDir\R\bin\R.exe --vanilla --slave -e '.libPaths("'"$WorkDir\library"'"); library(CPxplorer); stopifnot(is.function(CPions), is.function(CPquant))'` exits 0; both smoke titles were found; no `R.exe` process remains after the run; `$WorkDir\library\CPxplorer\inst\cpxplorer-demo_2026-04-01\GC\*.skyd` does **not** exist while `.../SkylineReportGC_NCI_Orbi_demo.xlsx` does.

- [ ] **Step 4: Commit**

```bash
git add build/installer/build_installer.ps1 build/installer/smoke_test.ps1
git commit -m "feat(installer): build slim CPxplorer binary and smoke-test staged tree"
```

---

### Task 5: Inno Setup script + silent-install end-to-end test

**Files:**
- Create: `build/installer/CPxplorer.iss`

**Interfaces:**
- Consumes: Task 4 staging tree (`$WorkDir`).
- `CPxplorer.iss` defines: `MyAppName "CPxplorer"`, `MyAppVersion "1.0"`, `AppId {7E3A91C2-4F5B-4D8E-9A1C-2B6D5E4F3A01}`, `DefaultDirName {localappdata}\Programs\CPxplorer`, `PrivilegesRequired lowest`, `ArchitecturesAllowed x64`, `ArchitecturesInstallIn64BitMode x64`, `OutputBaseFilename CPxplorer-1.0-Windows-Setup`, `Compression lzma2/max`, `UninstallDisplayName CPxplorer`. `[Files]`: `Source: "{#SourceRoot}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs` (SourceRoot passed as `/DSourceRoot=...`). `[Icons]`: `CPions.exe` and `CPquant.exe` in `{autostart}`-free `{group}` (Start Menu) with `WorkingDir: "{app}"`, plus `README.txt` in `{group}`.
- Build script compiles it: `& $InnoSetup "/DSourceRoot=$WorkDir" "$PSScriptRoot\CPxplorer.iss"`, output to `$DistDir\CPxplorer-1.0-Windows-Setup.exe`.

- [ ] **Step 1: Install Inno Setup** if missing: `winget install --exact JRSoftware.InnoSetup --accept-package-agreements --accept-source-agreements`; verify `ISCC.exe` on `PATH` (else pass `-InnoSetup "C:\Program Files (x86)\Inno Setup 6\ISCC.exe"`).

- [ ] **Step 2: Write `CPxplorer.iss`** and the compile invocation in `build_installer.ps1`; run the full build script and verify `$DistDir\CPxplorer-1.0-Windows-Setup.exe` exists and is < 600 MB.

- [ ] **Step 3: Silent-install test** (no UI, standard user): `& $DistDir\CPxplorer-1.0-Windows-Setup.exe /SILENT /DIR="$env:TEMP\CPxplorer-e2e" /NORESTART`; verify `$env:TEMP\CPxplorer-e2e\R\bin\R.exe`, `library\CPxplorer`, `app\launch.R`, and both `.exe` launchers exist; run `smoke_test.ps1 -InstallRoot "$env:TEMP\CPxplorer-e2e"` (exit 0); then uninstall with `& "$env:TEMP\CPxplorer-e2e\unins000.exe" /SILENT` and verify the directory is gone.

- [ ] **Step 4: Commit**

```bash
git add build/installer/CPxplorer.iss build/installer/build_installer.ps1
git commit -m "feat(installer): compile Inno Setup installer and verify silent install"
```

---

### Task 6: Documentation and clean-VM acceptance

**Files:**
- Create: `build/installer/ACCEPTANCE.md`
- Modify: `README.Rmd` (Installation section), then re-knit `README.md`
- Modify: `NEWS.md`

**Interfaces:**
- `ACCEPTANCE.md`: checklist for a clean Windows 10/11 VM with a fresh user profile, no R installed: download the GitHub Release `.exe`, install (no admin), dismiss SmartScreen via "More info → Run anyway", launch CPions and CPquant from Start Menu, run one CPions calculation, run one CPquant quantification from the demo `SkylineReportGC_NCI_Orbi_demo.xlsx`, close the console and confirm the port is freed, uninstall. Record date/VM/versions; no release claim until all boxes are ticked.
- `README.Rmd`: new "Standalone Windows installer (no R needed)" subsection before the GitHub/`devtools` path — link to the GitHub Release, SmartScreen note, per-user install, x64 Windows 10/11 only. Keep the developer install path unchanged. Re-knit with `Rscript -e 'rmarkdown::render("README.Rmd")'`; `git diff README.md` must show only the Installation section.
- `NEWS.md`: add a `## CPxplorer 1.0` entry noting the standalone Windows installer (GitHub Release) — do not bump `DESCRIPTION` version (already `1.0`).

- [ ] **Step 1: Write `ACCEPTANCE.md`** and the `README.Rmd`/`NEWS.md` edits; re-knit and inspect the diff.

- [ ] **Step 2: Run the existing test suite** to confirm nothing in `R/` changed: `Rscript -e 'devtools::test()'`. Expected: all pass (308+).

- [ ] **Step 3: Commit**

```bash
git add build/installer/ACCEPTANCE.md README.Rmd README.md NEWS.md
git commit -m "docs(installer): GitHub Release download instructions and acceptance checklist"
```

---

## Self-Review

- Spec coverage: offline/unsigned/GitHub/x64/Win10-11/latest-at-build → Global Constraints + Tasks 3–6; per-user/no-admin → Task 5 `PrivilegesRequired`; localhost browser launch → Tasks 1–2; slimming → Task 4; clean-VM acceptance → Task 6. No spec requirement lacks a task.
- Review Focus mapping: port collision → Task 1 `find_free_port` test + Task 4 `smoke_test.ps1` (both apps at once); library leak → Task 1 `--vanilla`/`.libPaths` + Task 3 staged-only verification; missing CRAN binary → Task 3 abort-on-miss; bad launcher args → Task 1 `parse_app_arg`/`main` error-log tests; orphaned server on console close → `runApp` in the foreground of the `.bat` (Task 2) + Task 6 checklist item.
- Type consistency: `launch.R` functions, `smoke_test.ps1` parameter names, and `build_installer.ps1` staging paths are used identically across Tasks 3–5.
- Proportion: plan is ~half the size of the spec's content; code bodies appear only where the signature leaves a choice (port probe, Inno defines).
