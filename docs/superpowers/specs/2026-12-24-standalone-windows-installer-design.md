# CPxplorer — Standalone Windows Installer (Design)

Date: 2026-12-24
Status: approved by owner 2026-12-24 (all defaults accepted) — not yet built.

## Intent / why

CPxplorer today is only usable by people who already have R + RStudio and can
run `devtools::install_github("WBS-TW/CPxplorer")` (README.Rmd). The intended
users for this installer are **other people who do not have R or RStudio and do
not know how to manually install and use it**. For them, installing must be
"download one file, double-click, pick a shortcut" and using it must be
"click CPions or CPquant, the browser opens".

## Goals

- Single Windows installer (`.exe`) containing everything needed: R, all
  package dependencies, and CPxplorer itself. No internet required at install
  or run time.
- No RStudio and no need to type R commands for the end user; no manual
  package installation. No console window: the launcher `.exe` runs the
  server hidden and shows plain-language error dialogs (see Launcher).
- No administrator rights required for install or use.
- Double-clicking a Start Menu / Desktop shortcut (`CPions.exe` /
  `CPquant.exe`) opens the app in a **standalone browser window** on
  `127.0.0.1` only (localhost, no network exposure): an Edge/Chrome
  `--app` window with its own title and no tabs or address bar. Falls back
  to the default browser if neither Edge nor Chrome is installed.
- Closing the standalone window stops the app (the launcher kills the
  server it started; closing a default-browser tab also ends the Shiny
  session, which calls `stopApp()` when non-interactive).
- Uninstaller removes the whole installation cleanly.

## Non-goals

- macOS / Linux builds.
- ARM Windows (R 4.6 binaries are x64 only; see Risks).
- Auto-updates, accounts, telemetry, or multi-user / server deployment.
- Replacing the existing `devtools::install_github()` path for developers.
- Bundling Skyline (separate free software; CPquant only reads its Excel
  reports) or the demo `.skyd`/`.skyl`/`.sky` files (see Slimming).

## Anti-goals (failure even if it "works")

- A launcher that silently dies on a clean machine with no visible error.
- An installer that needs admin rights or internet at install time.
- An installer that leaves a second copy of R shadowing the user's own R
  (the bundled R must live in its own tree and be invoked by absolute path).
- Shipping the 732 MB `inst/` demo data to make the installer ~1.2 GB.

## Constraints (verified 2026-12-24, this machine: Windows 10 x64)

- Both apps are plain `shinyApp` objects: `CPions()` at `R/CPions.R:245` and
  `CPquant()` at `R/CPquant.R:1427`. Verified by serving them with
  `shiny::runApp(app, host = "127.0.0.1", port = ..., launch.browser = TRUE)`
  outside RStudio: CPions HTTP 200 (43,110 bytes), CPquant HTTP 200 (43,435
  bytes), correct UI rendered.
- `DESCRIPTION`: 18 `Imports`; 97 packages in the transitive closure, ~243 MB
  in the library. Compiled packages ship as CRAN Windows binaries, so no
  Rtools / Visual Studio / system libraries are needed. No `system()` /
  `pandoc` / Python calls anywhere in `R/`. Only runtime packaged files are
  `inst/instructions_CPions.md` and `inst/instructions_CPquant.md` (via
  `system.file()`).
- CRAN offers R 4.6.2 for Windows (64-bit, requires UCRT — Windows 10+).
  The `bin/windows/contrib/4.6/` directory contains binaries for all direct
  imports (e.g. `enviPat_2.8.zip`, `RSQLite`, `shiny`, `nnls`, `openxlsx`,
  `readxl`, `plotly`). CRAN ships R only as an `.exe` installer, not a zip.
- `DESCRIPTION` currently says `R (>= 2.10)`; the real tested baseline is
  R 4.6.1. The installer pins one R version (4.6.x).
- No installer tooling exists in the repo yet. Inno Setup 6.7.3 is available
  via `winget install JRSoftware.InnoSetup` but is not installed.
- Current machine has R 4.6.1 installed at `C:\Program Files\R\R-4.6.1`
  (~190 MB) with all 18 imports + closure present. This is a dev machine, not
  evidence of a clean-machine install.

## Design

### Installer

- **Tool:** Inno Setup 6 (open-source, per-user installs, silent install /
  uninstall support for testing, uninstaller included).
- **Privileges:** `PrivilegesRequired=lowest`. Installs to
  `%LOCALAPPDATA%\Programs\CPxplorer` by default; the user may change the
  folder, but it never requires elevation. This is the key decision for
  non-technical users on shared lab PCs.
- **Shortcuts:** Start Menu entries `CPions` and `CPquant` (plus optional
  Desktop icons, off by default or prompted). No shortcut ever points at
  `Rscript` directly in a way that depends on `PATH`.
- **Uninstaller:** removes the install tree; does not touch the user's own R
  (if any) or documents.

### Installed layout

```
%LOCALAPPDATA%\Programs\CPxplorer\
  R\            # complete copy of R 4.6.x (x64), invoked by absolute path
  library\      # bundled third-party packages + CPxplorer (installed once,
                #   at build time, from CRAN Windows binaries)
  app\
    launch.R    # the only R code the user ever runs
  CPions.exe    # native launcher (C#/.NET Framework, compiled at build time);
                #   starts the server hidden, opens a standalone browser window
  CPquant.exe   # same binary source, app name taken from the exe file name
  README.txt    # plain-language: what to click, how to stop, where downloads go
```

> **Change 2026-12-24 (owner):** supersedes the `.bat` + default-browser-tab
> design below. The launcher is now a real `.exe`; `launch.R` never opens a
> browser itself (`launch.browser = FALSE`).

### Launcher (`app/launch.R` + native `CPions.exe`/`CPquant.exe`)

- The native launcher (single C# source, `build/installer/AppLauncher.cs`,
  compiled with the built-in `csc.exe` — no .NET SDK needed) determines the
  app from its own file name, finds a free localhost port (8765–8784), and
  starts the server hidden:
  `R\bin\R.exe --vanilla --slave -f app\launch.R --args <App> <port>` with
  `CPXPLORER_HOME` set to the install root. (`Rscript.exe -f` crashes with
  0xC0000005 on R 4.6.1 — verified 2026-12-24 — so `R.exe` is required.)
  Server stdout/stderr go to `app\launch.log`.
- It polls `http://127.0.0.1:<port>/` until HTTP 200 with the app's
  `<title>`, then opens a standalone window: Edge or Chrome
  `--app=<url> --user-data-dir=<install>\app\browser-profile-<App>`
  (dedicated profile so the window is a separate process whose exit the
  launcher can wait on), falling back to the default browser. When the
  window closes, the launcher kills the server process tree and exits.
  `--smoke` skips the browser (used by the build smoke test).
  On server failure it shows a plain-language message box naming
  `app\launch.log` and exits non-zero — never a silent death.
- `launch.R` takes `CPions|CPquant` plus an optional explicit port
  (falling back to its own free-port probe). It sets `.libPaths()` to the
  bundled `library\` plus only R's base `.Library` (no user/site library
  can leak in), loads `CPxplorer` with `library()` (never
  `devtools::load_all()`), and calls
  `shiny::runApp(<App>(), host = "127.0.0.1", port = <port>,
  launch.browser = FALSE)`. On error it writes `app\launch-error.log`
  and exits non-zero.
- Firewall: binding to `127.0.0.1` only, so Windows Firewall must not prompt.

### Slimming the package (build-time only)

- The source package's `inst/cpxplorer-demo_2026-04-01/` is 732 MB, of which
  ~713 MB is `.skyd`/`.skyl`/`.sky` Skyline data that neither app reads.
- Build step copies the source tree to a staging area and removes the
  `.sky*` files (and the 15 MB tutorial video, also unused at runtime) before
  `R CMD build --binary`. The demo `SkylineReport*.xlsx` files (~5 MB) may be
  kept if a demo-data tab is wanted later; default: keep them, they are cheap.
- The repo itself is unchanged by this; slimming happens only in staging.
- The built CPxplorer Windows binary zip is installed into `library\` with
  `R CMD INSTALL`.

### Build process (`build/installer/build_installer.ps1` + `CPxplorer.iss`)

1. Build machine prerequisites (documented, dev-only): R 4.6.x on `PATH`
   (or an explicit `-RHome`), Inno Setup 6 (`ISCC.exe`), internet access to
   CRAN (build-time only).
2. Stage `R\` by copying the build machine's R tree (version-pinned; the
   script refuses to run if the major.minor does not match the pinned
   version). Copying avoids depending on R's `.exe` installer supporting
   silent extraction into the staging tree.
3. Stage `library\`: `install.packages(<Imports>, lib = staging\library,
   type = "win.binary", repos = "https://cloud.r-project.org")`, then install
   the slim CPxplorer binary zip into the same library.
4. Run a smoke check against the *staged* tree (not the build machine's
   library): start both apps on ephemeral ports, `curl` both for HTTP 200,
   kill them. Abort the build if either fails.
5. Compile `CPxplorer.iss` with `ISCC.exe` → `dist/CPxplorer-1.0-Windows-Setup.exe`.
6. Acceptance test on a clean Windows VM / freshly created user profile:
   install with `/SILENT /DIR=...`, launch both shortcuts, confirm the browser
   opens, run one CPions calculation and one CPquant demo quantification,
   uninstall, confirm the tree is gone. This step is not automatable from
   this dev machine and must be done before any release claim.

### Version pinning

- Pin `R_VERSION = 4.6.2` (or the 4.6.x available at build time) and record
  the installed package versions in a `library\package-versions.txt` generated
  during the build, so a shipped installer is reproducible/auditable.
- Do not use `install_latest()` / dev versions.

## Risks / open items

- **Unsigned installer** → SmartScreen / AV warnings for non-technical users.
  Mitigation: sign with a code-signing certificate if one becomes available;
  until then, the README/download page must explain the "More info → Run
  anyway" step. (Builder call: ship unsigned initially, or block until signed?)
- **ARM Windows** unsupported (x64 R only). Accept and state it.
- **CRAN binary availability** for a future pinned R (e.g. 4.7) must be
  re-verified for `enviPat` et al. at build time; the build script fails
  loudly if a binary is missing instead of compiling from source.
- **Startup time** on first launch (R + 97 packages) — measure on the clean
  VM; if slow, keep the console banner informative rather than optimizing
  prematurely.
- **Windows < 10** lacks UCRT for R 4.6.2 — out of scope (Win 10/11 only).

## Builder check (self-review, 2026-12-24)

The builder-check subagent failed to connect (ECONNREFUSED), so this check was
done by reading the design as a fresh builder. Findings sorted:

- **Answered already by the conversation / project:** RStudio-free launch
  (verified by HTTP probe), no Rtools/system libs needed, per-user install
  (non-technical users on shared PCs), demo-data slimming.
- **Minor — settled here as my calls:**
  - Superseded 2026-12-24 by the owner's standalone-`.exe` requirement:
    hidden server, standalone `--app` browser window, error dialogs.
    (Originally: visible console window while an app runs.)
  - First build pins the R 4.6.x actually installed on the build machine
    (currently 4.6.1); the build script refuses any other minor version.
    Bump to 4.6.2 once it is installed and freshly verified on the build
    machine. Packages are installed fresh from CRAN into the staging
    library — never copied from the build machine's dev library.
  - Launchers use `R.exe --vanilla --slave` (not `Rscript.exe -f`, which
    crashes on R 4.6.1) with `.libPaths()` restricted to the bundled
    `library\` + base `.Library`, so a user's own R / personal library
    cannot leak in.
  - No lockfile for v1 (see Theirs #5).
- **Theirs:** items 1–5 below.

## Left to the builder

- Exact port range, console banner wording, Desktop-icon default, whether
  demo `*.xlsx` files are kept, installer welcome-page text, and the exact
  staging directory layout. None of these change the plan's shape.

## Owner decisions (answered 2026-12-24 — all defaults accepted)

1. **Offline:** fully offline single `.exe` (~500 MB), no internet at
   install or run time.
2. **Unsigned:** ship unsigned for v1; the README / GitHub Release notes
   must explain the "More info → Run anyway" SmartScreen step.
3. **GitHub Release:** host the `.exe` as a release asset on
   `WBS-TW/CPxplorer` (file name `CPxplorer-1.0-Windows-Setup.exe`).
4. **Windows scope:** x64 Windows 10/11 only.
5. **Latest-at-build:** ship whatever CRAN Windows binaries are latest at
   build time, smoke-tested, with versions recorded in
   `package-versions.txt`. No lockfile for v1.
