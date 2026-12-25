# CPxplorer standalone Windows installer — acceptance checklist

Run this on a **clean Windows 10 or 11 virtual machine** with a fresh user
profile and **no R installed**. Do not tick a box until it has actually been
observed. **No release claim until every box is ticked.**

Record the details below before starting:

- Date:
- VM image / Windows version (e.g. Windows 11 24H2):
- CPxplorer version / installer file (e.g. `CPxplorer-1.0-Windows-Setup.exe`):
- Installer size / SHA-256:
- Browser present (Edge / Chrome):

## Install

- [ ] Downloaded the installer from the GitHub Release (no other files needed).
- [ ] Double-clicked it and dismissed the SmartScreen prompt via
      **More info → Run anyway** (unsigned build).
- [ ] Install completed **without administrator rights**.
- [ ] `CPions`, `CPquant`, and `README` shortcuts appear in the Start Menu
      (CPxplorer group).

## Use

- [ ] Launched **CPions** from the Start Menu: a standalone browser window
      opened (no tabs or address bar, no console window), showing the CPions app.
- [ ] Ran one CPions calculation and got a result table.
- [ ] Launched **CPquant** from the Start Menu: a standalone browser window
      opened showing the CPquant app.
- [ ] Ran one CPquant quantification from the bundled demo file
      `SkylineReportGC_NCI_Orbi_demo.xlsx` and got results.
- [ ] Closed the browser window: the app stopped (no `R.exe`/`Rterm.exe`
      process remains, and the local port 8765–8784 it used is free).
- [ ] Relaunched an app after closing it (port is reused cleanly).

## Uninstall

- [ ] Uninstalled CPxplorer from **Settings → Apps** (or the Start Menu
      uninstaller) without administrator rights.
- [ ] The install directory (`%LOCALAPPDATA%\Programs\CPxplorer`) is gone.

## Notes

Anything observed that did not match the expected behaviour — record it here
rather than ticking the box.
