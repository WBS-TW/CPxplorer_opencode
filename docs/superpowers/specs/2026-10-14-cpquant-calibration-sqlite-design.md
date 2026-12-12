# CPquant: Reusable Standard Calibration via SQLite

Date: 2026-10-14

## Problem

CPquant fits a fresh calibration curve from the standards inside the current Skyline Excel (`R/CPquant.R` `input$go` observer → `perform_deconvolution()`). When a user later runs a new batch of **unknowns** but only has a few of the **same** standards available, they currently cannot reuse the earlier calibration: the app re-fits and, if the new file lacks standards or the homologue set differs, deconvolution either fails or gives inconsistent results.

We want to (a) freeze a batch's standard peak integrations + fitted curve into a standalone **SQLite** file, and (b) in a later run, apply that stored calibration to the new unknowns while **validating** it against the same-named standards re-run in the new file.

## Goals

- **Save:** export the current run's standard peak integrations (raw + RS-normalized) and the fitted calibration curve (slope/RF, intercept, R², summed RF) into a standalone `.sqlite` file whose standard table uses the **same normalized column names as CPquant's Skyline input**, so it can be read back and treated as input data.
- **Reuse:** a checkbox + file picker on the **Quantification Inputs** tab lets CPquant use a previously saved calibration as the deconvolution standard matrix instead of re-fitting from the current file's standards.
- **Validate:** when reuse is on and the new file contains same-named standards, add conditional panels to the **QA/QC** tab showing three agreement families (response factor, normalized intensity, re-quantification/recovery) with Pass/Review/Fail flags and y=x scatters + sortable tables.
- **RS is required** in both the saved file and the reuse run; peak signals are RS-normalized (Area ÷ that replicate's RS quan area) so batch-to-batch comparisons are apples-to-apples.
- Update `inst/instructions_CPquant.md` to document the new workflow.
- Cover the new logic with focused unit tests.

## Non-goals

- Do not change normal (non-reuse) quantification: when the checkbox is off, the existing refit-from-standards path is byte-for-byte unchanged.
- Do not add a second standards mode; keep `Group Mixtures` the only supported mode.
- Do not store *unknown* (blank/unknown) results in the SQLite — standards and calibration only.
- Do not introduce calibration merging/blending across multiple saved files; one `.sqlite` = one calibration. A user can pick only one.
- Do not change `CPions`.
- Do not hand-edit `NAMESPACE` / `man/*.Rd`; regenerate with roxygen2.

## Data model (SQLite schema)

Add **`RSQLite`** to `DESCRIPTION` `Imports` (it ships as a dependency with the R package `sqlite3`). Three tables in one file. A `metadata` contract/version is recorded so future readers can detect format drift.

### Table `standards`
One row per standard observation (same shape/column names as the normalized input). Columns (all optional unless marked):
- `Batch_Name` (character) — calibration-series + standard name (e.g. `C10-C13_StandardA`). **Primary join key** for validation; must exactly match names in a later file.
- `Molecule` (character), `Molecule_List` (character)
- `Isotope_Label_Type` (character) — `Quan`/`Qual`
- `Analyte_Concentration` (numeric) — nominal standard level
- `Area_raw` (numeric) — integrated area as exported from Skyline
- `RS_Area` (numeric) — the RS quan-molecule area used to normalize this replicate (per Replicate_Name)
- `Area_norm` (numeric) — RS-normalized area = `Area_raw / RS_Area` (the value the calibration RF was fit on)
- `Replicate_Name` (character) — standard level/replicate (Skyline `Replicate Name`)
- `Sample_Dilution_Factor` (numeric), `Chromatogram_Precursor_MZ` (numeric)
- Derived homologue keys: `C_number`, `Cl_number`, `C_homologue`, `Cl_homologue`, `PCA`
- `C_min`, `C_max` (integer) — carbon range the standard covers

### Table `calibration_curve`
One row per (Batch_Name × Molecule) fitted curve:
- `Batch_Name`, `Molecule`, `Molecule_List`
- `Intercept` (numeric), `RF` (numeric, slope of `Area_norm ~ Analyte_Concentration`), `Cal_R2` (numeric)
- `Sum_RF_group` (numeric) — summed RF over the molecules of this standard, the value deconvolution divides `Area` by
- `RF_included` (logical/integer) — whether this curve passed the R² cutoff and contributes to deconvolution
- `C_number`, `Cl_number`, `PCA`, `C_min`, `C_max`
- `Concentration_Unit` (character) — the unit chosen in that run (context for RF scale)

### Table `metadata`
Single row / key-value: `schema_version` (integer, start at 1), `created_at` (ISO-8601), `source_file` (character), `standard_types` (`Group Mixtures`), `rs_molecule` (character), `rs_correction` (logical), `quanSum` (character, `Quan only` or `Sum Quan+Qual`), `blank_subtraction` (character, which option), `quanti_unit` (character), `n_standard_levels`, `n_molecules` (integers), `cpversion` (character, package version).

Reading back: a helper `read_cpquant_calibration(path)` opens the file, reads the three tables, checks `schema_version`, and returns a list. The `standards` and `calibration_curve` frames reuse the **same normalized column conventions** as `normalize_cpquant_skyline()` so they slot into the existing deconvolution path.

## Architecture

### Save path
- New pure functions in `R/CPquant_utils.R`:
  - `build_calibration_db(standards_df, calibration_df, meta)` → returns a `RSQLite` connection/populated in-memory then writes to disk; or directly `create_calibration_db(path, standards_df, calibration_df, meta)`. Keep the DB-writing in one function for testability (write to a temp file in tests).
  - `cpquant_calibration_schema_version <- 1L`.
- The `standards_df` passed in = the current `Skyline_output` restricted to `Sample_Type == "Standard"` (post RS-normalization, blank-subtraction per the run's settings) with the `Area`, `Area_norm` (reconstructed as `Area / RS_Area`) and `RS_Area` columns; `calibration_df` = the current `CPs_standards_input` (RF, intercept, Cal_R2, Sum_RF_group, RF_included) reshaped long.
- **Proceed-anchored:** the fit + R² cutoff live inside the `input$go` observer, so at the end of that observer capture the fitted long frame into a new `reactiveVal` (`fittedCal`); the save must reflect exactly the calibration reviewed in the Included/Removed tabs, so R²-slider drift before re-Pressing is not saved.
- UI: a **"Save calibration to SQLite"** button on the **Quantification Inputs** tab, just below Proceed. **Present/enabled only when `input$correctWithRS == "Yes"` AND `fittedCal()` is non-null**; otherwise show a one-line note (select RS correction and run Proceed first). It calls `create_calibration_db()` on `fittedCal()`; a `shiny::validate` guard covers the empty case (no standards).

- **Reconstructing `Area_norm`/`RS_Area`:** current code computes RS normalization inline in `Skyline_output`. Capture the per-replicate `RS_Area` there so both the Excel export and the DB save can report `Area_norm` consistently (see "Code changes" below).

### Reuse path
- New UI on **Quantification Inputs** (in `defineVariablesUI()` or a new `definePreviousStdUI()`):
  - `checkboxInput("usePrevStd", "Use a previously saved standard calibration", FALSE)`.
  - When checked: a `fileInput("prevStdFile", "Choose the .sqlite calibration", accept = c(".sqlite",".db"))` and a note that RS correction is required.
- When `usePrevStd` is TRUE, the `input$go` observer **branches**:
  - Load the calibration (`read_cpquant_calibration`) → build `combined_standard`, `combined_sample`-style standard matrix, and `CPs_standards_sum_RF` **from the stored `calibration_curve`**, not by refitting.
  - The **unknowns still come from the current Excel input** and still go through the same RS-normalization/blank-subtraction using the **new batch's RS**.
  - Run the existing `perform_deconvolution()` on those unknowns against the stored standard matrix.
  - **Validation** (only if `usePrevStd` and the current file contains ≥1 `Sample_Type == "Standard"` with a `Batch_Name` present in the stored calibration) → produce the three validation frames (below).
- **Compatibility guards (run at `go` time when `usePrevStd`):**
  1. *Area scale:* stored `metadata$quanSum` must equal the current `quanSum`, else **hard-block** and show a message naming the stored vs current mode (different modes put the RF on a different area scale → every concentration biased; validation won't catch it when zero standards are re-run).
  2. *Homologue set:* the new unknown's `Molecule` set must be compatible with the stored calibration's molecules, else error listing missing/extra molecules (`perform_deconvolution()` assumes `nrow(combined_standard) == length(df_vector)`).

### Validation (three QC families, per matching standard)
Match key: `Batch_Name`. For each standard name present in both the stored calibration (`calibration_curve`/`standards`) and the new file's standards:

1. **Response factor agreement** — refit `RF_new` = slope of new file `Area_norm ~ Analyte_Concentration` for that standard; compare to stored `RF`. Report `RF_saved`, `RF_new`, `RF_ratio = RF_new/RF_saved`, `RF_pct_diff`.
2. **Normalized intensity agreement** — at each matched `Analyte_Concentration` level, `Area_norm_new / Area_norm_saved`, plus % diff. (Same RS-normalized frame on both sides because each side is normalized by its own batch's RS.)
3. **Re-quantification / recovery** — push the new standard **through the same deconvolution used for unknowns** against the stored calibration (treat it like an Unknown). Report recovered concentration vs the standard's nominal `Analyte_Concentration` → `Recovery_pct`, the **standard it resolved to** (its dominant `Batch_Name` from `deconv_coef`), and deconvolution `R2`.

Each family gets a `Status` = `Pass` / `Review` / `Fail`. Default cutoffs (configurable later):
- Ratio/%diff families: |diff| ≤ 15% → Pass; ≤ 30% → Review; else Fail.
- Recovery: 85–115% → Pass; 70–130% → Review; else Fail. Resolved-to-different-standard or deconv R² < 0.9 → Review regardless.

New QA/QC reactive views (added inside the existing `tabItem("tabQAQC", ...)`), each wrapped in a conditional block visible only when reuse + matching standards exist: one **summary table** (DT) per family, and one **y=x scatter** (stored vs new) for RF and for recovery, plus a one-line overall verdict (e.g. "3/4 standards pass").

### Code changes (planned touches)
- `DESCRIPTION`: add `RSQLite` to `Imports`.
- `R/CPquant_utils.R`: add `read_cpquant_calibration()`, `create_calibration_db()`, `build_validation_*` helpers, and a `definePreviousStdUI()` builder (mirroring `defineVariablesUI()`/`defineCorrectionUI()`). Optionally lift per-replicate `RS_Area` out of `Skyline_output` so `Area_norm` is a first-class column.
- `R/CPquant.R`:
  - `defineVariablesUI`/sidebar: add the `usePrevStd` checkbox + `prevStdFile` file input, and the **"Save calibration to SQLite"** button (gated on `correctWithRS == "Yes"` and `fittedCal()`).
  - `input$go` observer: when `usePrevStd`, run the two compatibility guards (hard-block + message on area-scale mismatch), then load the stored calibration (vs refit); on the refit path capture the frame into `fittedCal`; build validation frames.
  - `tabQAQC`: add the conditional validation views.
  - Save button wired to the current reactives.
- `inst/instructions_CPquant.md`: new "Reusing a standard calibration" section (save button, required RS, reuse checkbox, the three validation metrics and Pass/Review/Fail meaning) per the AGENTS.md instruction-maintenance rule.

## Testing

Add focused testthat tests (construct small tibbles; no real Skyline file needed) in a new `tests/testthat/test-cpquant-calibration.R`:
1. **Round-trip schema:** `create_calibration_db()` to a temp path → `read_cpquant_calibration()` returns 3 tables, correct `schema_version`, and the standard table's columns include the required normalized names.
2. **Reuse equivalence:** for a constructed standards/unknowns set, loading the stored calibration and deconvolving an unknown gives the **same** `concentration`/`deconv_coef` as the in-memory `perform_deconvolution()` on the identical standard matrix (guards against the branch regressing).
3. **RF agreement:** two standards that are identical after RS-normalization → `RF_ratio` ≈ 1, `Status` = Pass; a shifted standard → non-Pass.
4. **Recovery:** quantifying a stored standard through the stored calibration recovers its nominal concentration within tolerance → Pass; a corrupted standard → non-Pass.
5. **RS required:** when `correctWithRS` is off, the save path is refused (helper returns a validation error, not a file).
6. **Homologue guard:** a new unknown containing a molecule absent from the stored calibration produces the dedicated guard error, not a dimension error.
7. **Area-scale guard:** a calibration saved under `Sum Quan+Qual` reused under `Quan only` (and vice versa) hard-blocks with a stored-vs-current message; same mode proceeds.

Verification: `devtools::test(filter = "cpquant")` and a manual launch check (`devtools::load_all(); CPquant()`) with a demo file to exercise save → new file → reuse + validation.

## Error handling

- Reuse on, but `.sqlite` not chosen / unreadable / `schema_version` mismatch → `shiny::validate()` with a specific message; quantification does not run.
- Reuse on, but the new file has **no RS** (or `correctWithRS != "Yes"`) → hard error explaining RS normalization is required to make signals comparable across batches.
- **Area-scale (Quan only vs Sum Quan+Qual) mismatch** between saved calibration and current run → **hard-block** quantification and show a message naming the stored vs current mode.
- Save on with **no standards** in the current file → validation error (nothing to save).
- Molecule-set mismatch between stored calibration and new unknowns → explicit "incompatible homologue set" message listing the offending molecules.
- All DB writes are wrapped so a failure leaves no half-written file (write to a temp path, then `file.rename` into place on success).

## Open decisions
- **Save is Proceed-anchored** (captured in a `fittedCal` `reactiveVal` at the end of the `go` observer) so the saved file matches exactly the calibration reviewed in the Included/Removed tabs; the Save button additionally requires `correctWithRS == "Yes"`.
- **Quan-only vs Sum-Quan+Qual** is recorded in `metadata` and checked at reuse; a mismatch **hard-blocks** and reports the stored vs current mode, because it rescales the stored RF and would otherwise bias every concentration silently.
- Threshold constants stay centralized; `schema_version` starts at 1 for additive migrations.
