# Tests for CPquant reusable standard calibration (SQLite)
# Spec: docs/superpowers/specs/2026-10-14-cpquant-calibration-sqlite-design.md

test_that("create + read round-trips three tables and schema_version", {
  standards <- tibble::tibble(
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
  calibration <- tibble::tibble(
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
  CPxplorer:::create_calibration_db(path, standards, calibration, meta)
  on.exit(unlink(path, force = TRUE), add = TRUE)

  expect_true(file.exists(path))
  db <- CPxplorer:::read_calibration_db(path)
  expect_equal(db$schema_version, 1L)
  expect_setequal(colnames(db$standards), colnames(standards))
  expect_setequal(colnames(db$calibration), colnames(calibration))
  expect_setequal(db$standards$Molecule, standards$Molecule)
  expect_true("Area_norm" %in% colnames(db$standards))
  expect_true("RF_included" %in% colnames(db$calibration))
})
