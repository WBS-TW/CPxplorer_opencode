# CPquant Reusable Calibration (SQLite) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let CPquant save a run's standards + fitted calibration to a standalone SQLite file, and in a later run load that file to deconvolve unknowns, validating same-named standards.

**Architecture:** Add pure, testable R helpers in `R/CPquant_utils.R` (DB write/read, compatibility guard, validation frames) that the Shiny app in `R/CPquant.R` wires around the existing `go` observer. Normal (uncheck) path is untouched. Reuse branch builds the standard matrix from the stored calibration instead of refitting.

**Tech Stack:** R, shiny, dplyr/tidyr/purrr, RSQLite (new import), testthat 3e.

**Spec:** `docs/superpowers/specs/2026-10-14-cpquant-calibration-sqlite-design.md`

## Global Constraints

- Do not change the non-reuse quantification path when `usePrevStd` is FALSE (byte-for-byte behavior of existing `perform_deconvolution()` flow).
- Reuse is hard-blocked unless `input$correctWithRS == "Yes"` (both saved and current run).
- Area-scale mode (`quanSum`: `Quan only` vs `Sum Quan+Qual`) saved vs current: mismatch hard-blocks with a message.
- Join key for validation is `Batch_Name` (exact match).
- Do not hand-edit `NAMESPACE`/`man/*.Rd`; run `devtools::document()`.
- All new exported/used-from-app helpers live in `R/CPquant_utils.R`; UI/shiny wiring in `R/CPquant.R`.
- `schema_version` starts at `1L`.

## Review Focus

Failure modes the spec implies but whose tests are easy to forget; each is pinned to a task below.
- Stored rows with `RF_included == 0` (RF zero) must stay in the `combined_standard` matrix at RF=0 and not be dropped — owned by Task 4 (reuse build).
- Re-running a standard through the stored calibration must recover its nominal `Analyte_Concentration` within tolerance, not just non-error — owned by Task 5 (recovery).
- Multiple matched standards, mixed Pass/Fail, must yield an aggregate verdict (n/n pass, worst status) — owned by Task 5.
- An NA or zero `RS_Area` must be caught (refuse save / guard) rather than produce `0/0` or `Inf` normalized areas — owned by Task 3 (save input).
- Saving must capture `Area_norm` and `RS_Area` per replicate so validation is apples-to-apples (each side normalized by its own batch RS) — owned by Task 3.

---

### Task 1: SQLite dependency + write/read round-trip

**Files:**
- Modify: `DESCRIPTION:35` (Imports)
- Create: `R/CPquant_utils.R` (append new functions near `read_cpquant_skyline`)
- Test: `tests/testthat/test-cpquant-calibration.R` (create)

**Interfaces:**
- Consumes: none.
- Produces:
  - `create_calibration_db(path, standards_df, calibration_df, meta) -> invisible(path)`
    - `standards_df`: tibble, one row per standard observation
    - `calibration_df`: long tibble, one row per (Batch_Name x Molecule)
    - `meta`: list, written to `metadata` table
  - `read_calibration_db(path) -> list(standards_tibble, calibration_tibble, metadata_tibble, schema_version_integer)`
  - `cpquant_schema_version <- 1L`

- [ ] **Step 1.1: Add RSQLite to Imports in DESCRIPTION after `openxlsx`**

The `Imports:` block gains `RSQLite` (alphabetically after `purrr`... keep the existing alphabetical order: place `RSQLite` between `readxl` and `shiny`). Exact line added: `RSQLite,`

- [ ] **Step 1.2: Write the failing round-trip test**

```r
# tests/testthat/test-cpquant-calibration.R
test_that("create + read round-trips three tables and schema_version", {
  standards <- tibble(
    Batch_Name = "C10-C13_StdA",
    Molecule = c("M1", "M2"),
    Molecule_List = "std",
    Isotope_Label_Type = "Quan",
    Analyte_Concentration = c(1, 2),
    Area_raw = c(10, 20),
    RS_Area = c(5, 5),
    Area_norm = c(2, 4),
    Replicate_Name = "rep1",
    Sample_Dilution_Factor = c(1, 1),
    Chromatogram_Precursor_MZ = c(100, 200),
    C_number = c(10, 11),
    Cl_number = c(5, 6),
    C_homologue = c("C10H", "C11H"),
    Cl_homologue = c("Cl5", "Cl6"),
    PCA = c("C10H10", "C11H7"),
    C_min = 10, C_max = 11
  )
  calibration <- tibble(
    Batch_Name = "C10-C13_StdA",
    Molecule = c("M1", "M2"),
    Molecule_List = "std",
    Intercept = c(1.0, -0.5),
    RF = c(2.5, -0.3),
    Cal_R2 = c(0.99, 0.60),
    Sum_RF_group = c(2.5, 2.5),
    RF_included = c(TRUE, FALSE),
    C_number = c(10, 11),
    Cl_number = c(5, 6),
    PCA = c("C10H10", "C11H7"),
    C_min = 10, C_max = 11,
    Concentration_Unit = "ng/mL"
  )
  meta <- list(schema_version = 1L, created_at = "2026-10-14T00:00:00Z",
               source_file = "x.xlsx", standard_types = "Group Mixtures",
               rs_molecule = "RS1", rs_correction = TRUE,
               blank_subtraction = "No", quanti_unit = "ng/mL",
               n_standard_levels = 2L, n_molecules = 2L,
               cpversion = "1.0")

  path <- file.path(tempdir(), "cal.sqlite")
  unlink(path, force = TRUE)
  create_calibration_db(path, standards, calibration, meta)
  on.exit(unlink(path, force = TRUE), add = TRUE)

  expect_true(file.exists(path))
  db <- read_calibration_db(path)
  expect_equal(db$schema_version, 1L)
  expect_setequal(colnames(db$standards), colnames(standards))
  expect_setequal(colnames(db$calibration), colnames(calibration))
  expect_equal(db$standards$Molecule, standards$Molecule, ignore_order = TRUE)
  expect_true("Area_norm" %in% colnames(db$standards))
  expect_true("RF_included" %in% colnames(db$calibration))
})
```

- [ ] **Step 1.3: Run to confirm it fails**

Run: `devtools::test(filter = "cpquant-calibration")`
Expected: FAIL with `could not find function "create_calibration_db"`

- [ ] **Step 1.4: Implement `create_calibration_db` and `read_calibration_db` in `R/CPquant_utils.R`**

Both live below `read_cpquant_skyline` (line ~47). Use `RSQLite::dbConnect(RSQLite::SQLite(), path)`. Create tables `standards`, `calibration_curve`, `metadata` with the exact column order of the input tibbles; `create_calibration_db` writes each with `RSQLite::dbWriteTable(...)`, and on success leaves the file in place. On error, remove any partial file before re-signaling. `read_calibration_db` reads each table back, validates `metadata$schema_version == cpquant_schema_version` (else stop with the two versions in the message), and returns the list shape above. Define `cpquant_schema_version <- 1L` at the top of the function block.

- [ ] **Step 1.5: Run test to confirm it passes**

Run: `devtools::test(filter = "cpquant-calibration")`
Expected: PASS

- [ ] **Step 1.6: Commit**

```bash
git add DESCRIPTION R/CPquant_utils.R tests/testthat/test-cpquant-calibration.R
git commit -m "feat(cpquant): add SQLite calibration write/read helpers"
```
