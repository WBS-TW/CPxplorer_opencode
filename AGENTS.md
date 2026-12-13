# CPxplorer — Agent Guide

Single R package (not a workspace). Two Shiny apps:
- **CPions** — generate isotope-pattern / ion lists for PCAs & analogues, interference filtering, Skyline transition export.
- **CPquant** — quantification of CPs by deconvolution from Skyline Excel reports (calibration + QC).

## File map — where to look

| File | What it is |
|---|---|
| `R/CPions.R` | CPions app. `CPions()` entry (L22); `CPions_server` top-level fn (L250) |
| `R/CPions_utils.R` | CPions helpers: adduct/isotope generation, interference, Skyline export, `tp_catalog` (L107), `write_tp_formula_xlsx` (L951), embedded `isotopes` table (L1471) |
| `R/CPquant.R` | CPquant app. `CPquant()` entry (L22); server defined inline (L289) |
| `R/CPquant_utils.R` | CPquant helpers: Skyline normalize, calibration (SQLite + XLSX), deconvolution, QC |
| `R/CPxplorer-package.R` | package doc |
| `inst/instructions_CPions.md` | in-app help (rendered via `includeMarkdown`) |
| `inst/instructions_CPquant.md` | in-app help |
| `inst/CPions_TP_formula.xlsx` | generated TP table (see Sync) |
| `inst/cpxplorer-demo_2026-04-01/{GC,LC}/` | demo/test data (see Test data) |
| `tests/testthat/` | testthat suite (edition 3) |
| `tests/testthat/_snaps/` | CPions snapshot expectations |

## Run & test

**Full suite** (from repo root):
```
Rscript -e 'devtools::test()'
```

**Subset** — `filter` matches the test-file name (e.g. `cpions-advanced`, `cpquant-calibration`):
```
devtools::test(filter = "cpions")            # all CPions tests
devtools::test(filter = "cpquant")           # all CPquant tests
devtools::test(filter = "cpions-advanced")   # one file
```

**Launch an app interactively:**
```
devtools::load_all(); CPions()
devtools::load_all(); CPquant()
```

**How tests reach the app** (matters when writing new tests):
- CPions: `shiny::testServer(CPxplorer:::CPions_server, {...})` — `CPions_server` is a top-level function.
- CPquant: `app <- CPquant(); shiny::testServer(app$serverFuncSource(), {...})` — the server is defined inline inside `CPquant()`, so grab it from the app object.

## Test data

- **CPquant** reads real Skyline reports from `inst/cpxplorer-demo_2026-04-01/`:
  - Inputs: `GC/SkylineReportGC_NCI_Orbi_demo.xlsx`, `LC/SkylineReportLC_APCI_Orbi_demo.xlsx`
  - Also present: `Skyline_transition_list_*.xlsx`, `CPquant_Results_*_demo.xlsx`, and `.sky`/`.skyd`/`.skyl`/`.sky.view` files
  - Resolved via `system.file("cpxplorer-demo_2026-04-01", ..., package = "CPxplorer")` — see `tests/testthat/helper-cpquant-fixtures.R` (`cpquant_demo_path()`).
- **CPions** does NOT use the demo data — it builds small inline fixtures in `tests/testthat/helper-cpions-fixtures.R` (e.g. `[PCA+Cl]-`, C10, Cl3).
- Snapshot expectations live in `tests/testthat/_snaps/`.

## Generated files — do not hand-edit

- `README.md` ← knit `README.Rmd`
- `NAMESPACE` + `man/*.Rd` ← roxygen2 (`devtools::document()`); edit the roxygen comments in `R/*.R`
- `inst/CPions_TP_formula.xlsx` ← `CPxplorer:::write_tp_formula_xlsx()`

## Constraints / gotchas

- **CPquant standards mode is `Group Mixtures` only** — treat as the supported path.
- **Skyline column aliases** are normalized up front in `normalize_cpquant_skyline()` (R/CPquant_utils.R); preserve them when touching import logic.
- **Cross-tab state (CPions):** `CP_allions_compl2` is populated by the interference step and consumed by the Skyline-export step. Changing tab behavior can break the flow — re-run the app-smoke test.
- **Embedded `isotopes` table** (R/CPions_utils.R:1471) drives isotope-pattern generation. Don't edit or duplicate it unless the mass table itself is the change.
- **Dead code:** `calculate_haloperc()` (R/CPions_utils.R:293) is defined but never called.

## Sync obligations (update together)

- **UI change in either app** → update the matching `inst/instructions_CPions.md` / `inst/instructions_CPquant.md` (rendered in-app).
- **`tp_catalog` change** (R/CPions_utils.R:107) → update the TP table in `inst/instructions_CPions.md` (Advanced settings) AND regenerate `inst/CPions_TP_formula.xlsx` via `CPxplorer:::write_tp_formula_xlsx()`.
- **README change** → edit `README.Rmd`, re-knit.
- **Doc/signature change** → edit roxygen comments, run `devtools::document()`.
