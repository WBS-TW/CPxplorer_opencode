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

# ---- Shared fixture: 2 standards (StdA: M1,M2; StdB: M3,M4), 3 levels, perfect lines ----
make_fixture <- function(scale = 1) {
  levels <- c(1, 2, 4)
  mk_std <- function(bn, mols, rfs) {
    tibble::tibble(
      Batch_Name = rep(bn, length(mols) * length(levels)),
      Molecule = rep(mols, times = length(levels)),
      Analyte_Concentration = rep(levels, each = length(mols)),
      Area_norm = unlist(lapply(levels, function(c) rfs * c)) * scale,
      RS_Area = 100,
      Replicate_Name = rep(paste0("L", levels), each = length(mols))
    )
  }
  standards <- dplyr::bind_rows(
    mk_std("StdA", c("M1", "M2"), c(10, 20)),
    mk_std("StdB", c("M3", "M4"), c(15, 5))
  ) |>
    dplyr::mutate(
      Molecule_List = "std", Isotope_Label_Type = "Quan",
      Area_raw = Area_norm * 100,
      Sample_Dilution_Factor = 1, Chromatogram_Precursor_MZ = 100,
      C_number = 10, Cl_number = 5,
      C_homologue = "C10", Cl_homologue = "Cl5", PCA = "C10Cl5",
      C_min = 10, C_max = 11
    )
  calibration <- tibble::tibble(
    Batch_Name = c("StdA", "StdA", "StdB", "StdB"),
    Molecule = c("M1", "M2", "M3", "M4"),
    Molecule_List = "std",
    Intercept = 0,
    RF = c(10, 20, 15, 5),
    Cal_R2 = 1,
    Sum_RF_group = c(30, 30, 20, 20),
    RF_included = TRUE,
    C_number = 10, Cl_number = 5, PCA = "C10Cl5",
    C_min = 10, C_max = 11,
    Concentration_Unit = "ng/mL"
  )
  meta <- list(schema_version = 1L, created_at = "2026-12-12T00:00:00Z",
               source_file = "x.xlsx", standard_types = "Group Mixtures",
               rs_molecule = "RS1", rs_correction = "Yes",
               quanSum = "Quan only", blank_subtraction = "No",
               quanti_unit = "ng/mL", n_standard_levels = "3",
               n_molecules = "4", cpversion = "1.0")
  list(standards = standards, calibration = calibration, meta = meta)
}

test_that("build_calibration_standards reconstructs Area_raw/RS_Area/Area_norm", {
  # post-normalization frame: Area already normalized, RS_Area captured
  df <- tibble::tibble(
    Batch_Name = c("C10-C13_StdA", "C10-C13_StdA"),
    Molecule = c("M1", "M2"),
    Molecule_List = "std",
    Isotope_Label_Type = "Quan",
    Sample_Type = "Standard",
    Analyte_Concentration = c(1, 1),
    Area = c(2, 4),          # raw 200/400 normalized by RS 100
    RS_Area = 100,
    Replicate_Name = "L1",
    Sample_Dilution_Factor = 1,
    Chromatogram_Precursor_MZ = 100,
    C_number = 10, Cl_number = 5,
    C_homologue = "C10", Cl_homologue = "Cl5", PCA = "C10Cl5",
    Quantification_Group = "C10-C13"
  )
  out <- CPxplorer:::build_calibration_standards(df)
  expect_equal(out$Area_raw, c(200, 400))
  expect_equal(out$RS_Area, c(100, 100))
  expect_equal(out$Area_norm, c(2, 4))
  expect_equal(out$C_min, c(10, 10))
  expect_equal(out$C_max, c(13, 13))
})

test_that("build_calibration_standards refuses without RS or with bad RS_Area", {
  df <- tibble::tibble(Batch_Name = "S", Molecule = "M1", Molecule_List = "std",
                       Isotope_Label_Type = "Quan", Sample_Type = "Standard",
                       Analyte_Concentration = 1, Area = 2, Replicate_Name = "L1")
  expect_error(CPxplorer:::build_calibration_standards(df, rs_applied = FALSE), "RS correction")
  expect_error(CPxplorer:::build_calibration_standards(df), "RS_Area")

  df_bad <- df; df_bad$RS_Area <- 0
  expect_error(CPxplorer:::build_calibration_standards(df_bad), "missing or zero RS")

  df_none <- df; df_none$Sample_Type <- "Unknown"
  expect_error(CPxplorer:::build_calibration_standards(df_none), "No standards")
})

test_that("build_calibration_curve reshapes fitted frame and sets RF_included", {
  cps <- tibble::tibble(
    Batch_Name = c("StdA", "StdA"),
    Molecule = c("M1", "M2"),
    Molecule_List = "std",
    RF = c(10, -3),
    intercept = c(0, 1),
    cal_rsquared = c(0.99, 0.5),
    Sum_RF_group = c(10, 10),
    C_number = 10, Cl_number = 5, PCA = "C10Cl5",
    C_min = 10, C_max = 11
  )
  out <- CPxplorer:::build_calibration_curve(cps)
  expect_true(all(c("Intercept", "Cal_R2", "RF_included", "Concentration_Unit") %in% colnames(out)))
  expect_equal(out$RF_included, c(TRUE, FALSE))
  expect_equal(out$Intercept, c(0, 1))
  expect_equal(out$Cal_R2, c(0.99, 0.5))
  expect_equal(out$Concentration_Unit, c("ng/mL", "ng/mL"))
})

test_that("build_calibration_meta records schema version and run settings", {
  meta <- CPxplorer:::build_calibration_meta("Quan only", "No", "RS1", "Yes", "ng/mL", 3L, 4L, "x.xlsx")
  expect_equal(meta$schema_version, 1L)
  expect_equal(meta$quanSum, "Quan only")
  expect_equal(meta$source_file, "x.xlsx")
  expect_true(grepl("^\\d{4}-", meta$created_at))
})

test_that("build_reuse_standard_matrix keeps RF=0 rows and builds sum_RF", {
  cal <- tibble::tibble(
    Batch_Name = c("StdA", "StdA", "StdB"),
    Molecule = c("M1", "M2", "M3"),
    RF = c(10, 0, 15),
    Sum_RF_group = c(10, 10, 15),
    RF_included = c(TRUE, FALSE, TRUE)
  )
  out <- CPxplorer:::build_reuse_standard_matrix(cal)
  expect_equal(dim(out$combined_standard), c(3L, 2L))
  expect_equal(rownames(out$combined_standard), c("M1", "M2", "M3"))
  expect_equal(out$combined_standard["M2", "StdA"], 0)   # RF=0 kept, not dropped
  expect_equal(out$combined_standard["M1", "StdA"], 10)
  expect_equal(out$combined_standard["M3", "StdA"], 0)   # filled, not NA
  expect_equal(out$sum_RF$StdA, 10)
  expect_equal(out$sum_RF$StdB, 15)
  expect_setequal(out$molecules, c("M1", "M2", "M3"))
})

test_that("check_reuse_compatibility blocks quanSum mismatch naming both modes", {
  stored <- list(quanSum = "Sum Quan+Qual")
  err <- tryCatch(CPxplorer:::check_reuse_compatibility(stored, "Quan only", c("M1"), c("M1")),
                  error = identity)
  expect_s3_class(err, "error")
  expect_match(conditionMessage(err), "Sum Quan\\+Qual")
  expect_match(conditionMessage(err), "Quan only")
})

test_that("check_reuse_compatibility blocks homologue-set mismatch listing molecules", {
  stored <- list(quanSum = "Quan only")
  err <- tryCatch(CPxplorer:::check_reuse_compatibility(stored, "Quan only", c("M1", "M2"), c("M1", "M3")),
                  error = identity)
  expect_s3_class(err, "error")
  expect_match(conditionMessage(err), "M2")
  expect_match(conditionMessage(err), "M3")
})

test_that("check_reuse_compatibility passes on identical settings", {
  stored <- list(quanSum = "Quan only")
  expect_true(CPxplorer:::check_reuse_compatibility(stored, "Quan only", c("M1", "M2"), c("M1", "M2")))
})

test_that("reuse path: unknown deconvolved against stored matrix resolves correctly", {
  fx <- make_fixture()
  mat <- CPxplorer:::build_reuse_standard_matrix(fx$calibration)
  # pure StdA pattern (M1:M2 = 1:2, StdB molecules absent)
  unknown <- tibble::tibble(Molecule = c("M1", "M2", "M3", "M4"), Area = c(10, 20, 0, 0))
  total <- sum(unknown$Area)
  unknown$Relative_Area <- unknown$Area / total
  res <- suppressMessages(CPxplorer:::perform_deconvolution(
    dplyr::select(unknown, Relative_Area), mat$combined_standard, mat$sum_RF,
    sample_name = "U1", sample_molecules = unknown$Molecule))
  expect_equal(unname(res$deconv_coef["StdA"]), 1)
  expect_equal(unname(res$deconv_coef["StdB"]), 0)
  expect_equal(total / res$sum_deconv_RF, 1)  # sum_Area / sum_deconv_RF
})

test_that("build_validation_rf: identical -> ratio 1 Pass; 50% shift Fail; 20% shift Review", {
  fx <- make_fixture()
  new_std <- fx$standards |> dplyr::rename(Area = Area_norm)
  out <- CPxplorer:::build_validation_rf(fx$calibration, new_std)
  expect_setequal(out$Batch_Name, c("StdA", "StdB"))
  expect_equal(out$RF_ratio, c(1, 1))
  expect_equal(out$RF_pct_diff, c(0, 0))
  expect_equal(out$Status, c("Pass", "Pass"))

  shifted <- fx$standards |> dplyr::mutate(Area_norm = Area_norm * 1.5) |> dplyr::rename(Area = Area_norm)
  out2 <- CPxplorer:::build_validation_rf(fx$calibration, shifted)
  expect_equal(out2$RF_pct_diff, c(50, 50))
  expect_equal(out2$Status, c("Fail", "Fail"))

  shifted3 <- fx$standards |> dplyr::mutate(Area_norm = Area_norm * 1.2) |> dplyr::rename(Area = Area_norm)
  out3 <- CPxplorer:::build_validation_rf(fx$calibration, shifted3)
  expect_equal(out3$Status, c("Review", "Review"))
})

test_that("build_validation_intensity: identical -> ratio 1 Pass; 50% shift -> Fail", {
  fx <- make_fixture()
  new_std <- fx$standards |> dplyr::rename(Area = Area_norm)
  out <- CPxplorer:::build_validation_intensity(fx$standards, new_std)
  expect_true(all(c("Batch_Name", "Molecule", "Analyte_Concentration",
                    "Area_norm_saved", "Area_norm_new") %in% colnames(out)))
  expect_equal(out$Intensity_ratio, rep(1, nrow(out)))
  expect_equal(out$Status, rep("Pass", nrow(out)))

  shifted <- fx$standards |> dplyr::mutate(Area_norm = Area_norm * 1.5) |> dplyr::rename(Area = Area_norm)
  out2 <- CPxplorer:::build_validation_intensity(fx$standards, shifted)
  expect_equal(out2$Intensity_pct_diff, rep(50, nrow(out2)))
  expect_equal(out2$Status, rep("Fail", nrow(out2)))
})

test_that("build_validation_recovery: identical recovers nominal (Pass); 50% shift -> 150% Fail", {
  fx <- make_fixture()
  new_std <- fx$standards |> dplyr::rename(Area = Area_norm)
  out <- CPxplorer:::build_validation_recovery(fx$calibration, new_std)
  expect_true(nrow(out) > 0)
  expect_true(all(out$Status == "Pass"))
  expect_equal(out$Recovery_pct, rep(100, nrow(out)))
  expect_true(all(out$Resolved_Standard == out$Batch_Name))
  expect_true(all(out$Deconv_R2 > 0.99))

  shifted <- fx$standards |> dplyr::mutate(Area_norm = Area_norm * 1.5) |> dplyr::rename(Area = Area_norm)
  out2 <- CPxplorer:::build_validation_recovery(fx$calibration, shifted)
  expect_equal(out2$Recovery_pct, rep(150, nrow(out2)))
  expect_true(all(out2$Status == "Fail"))
})

test_that("summarize_validation_verdict aggregates n/n pass and worst status", {
  f1 <- tibble::tibble(Status = c("Pass", "Pass", "Review", "Fail"))
  out <- CPxplorer:::summarize_validation_verdict(f1)
  expect_equal(out$n_pass, 2L)
  expect_equal(out$n_total, 4L)
  expect_equal(out$worst_status, "Fail")

  f2 <- tibble::tibble(Status = c("Pass", "Review"))
  expect_equal(CPxplorer:::summarize_validation_verdict(f2)$worst_status, "Review")

  f3 <- tibble::tibble(Status = c("Pass", "Pass"))
  expect_equal(CPxplorer:::summarize_validation_verdict(f3)$worst_status, "Pass")

  f4 <- tibble::tibble(Status = character())
  out4 <- CPxplorer:::summarize_validation_verdict(f4)
  expect_equal(out4$n_total, 0L)
  expect_equal(out4$worst_status, "No data")
})

test_that("end-to-end: fit -> save -> load -> reuse -> deconvolve -> validate", {
  # 1) Post-normalization standards frame, as Skyline_output would provide
  levels <- c(1, 2, 4)
  mk_std <- function(bn, mols, rfs) {
    tibble::tibble(
      Batch_Name = rep(bn, length(mols) * length(levels)),
      Molecule = rep(mols, times = length(levels)),
      Analyte_Concentration = rep(levels, each = length(mols)),
      Area = unlist(lapply(levels, function(c) rfs * c)),   # RS-normalized
      RS_Area = 100,
      Replicate_Name = rep(paste0("L", levels), each = length(mols))
    )
  }
  skyline <- dplyr::bind_rows(
    mk_std("StdA", c("M1", "M2"), c(10, 20)),
    mk_std("StdB", c("M3", "M4"), c(15, 5))
  ) |>
    dplyr::mutate(
      Molecule_List = "std", Isotope_Label_Type = "Quan", Sample_Type = "Standard",
      Sample_Dilution_Factor = 1, Chromatogram_Precursor_MZ = 100,
      C_number = 10, Cl_number = 5,
      C_homologue = "C10", Cl_homologue = "Cl5", PCA = "C10Cl5",
      Quantification_Group = "C10-C13"
    )

  # 2) Fit calibration the way the app does (lm per Batch_Name x Molecule)
  fitted <- skyline |>
    dplyr::group_by(Batch_Name, Molecule) |>
    dplyr::summarise(
      fit = list(lm(Area ~ Analyte_Concentration)),
      .groups = "drop"
    ) |>
    dplyr::mutate(
      RF = purrr::map_dbl(fit, ~ coef(.x)["Analyte_Concentration"]),
      intercept = purrr::map_dbl(fit, ~ coef(.x)["(Intercept)"]),
      cal_rsquared = suppressWarnings(purrr::map_dbl(fit, ~ summary(.x)$r.squared))
    ) |>
    dplyr::ungroup() |>
    dplyr::left_join(
      skyline |> dplyr::select(Batch_Name, Molecule, Molecule_List, C_number, Cl_number, PCA) |>
        dplyr::distinct(),
      by = c("Batch_Name", "Molecule")
    ) |>
    dplyr::mutate(C_min = 10, C_max = 13) |>
    dplyr::group_by(Batch_Name) |>
    dplyr::mutate(Sum_RF_group = sum(RF, na.rm = TRUE)) |>
    dplyr::ungroup()

  # 3) Save to SQLite (app saveCal flow)
  standards_df <- CPxplorer:::build_calibration_standards(skyline, rs_applied = TRUE)
  calibration_df <- CPxplorer:::build_calibration_curve(fitted, concentration_unit = "ng/mL")
  meta <- CPxplorer:::build_calibration_meta(
    quanSum = "Quan only", blankSubtraction = "No", rs_molecule = "RS1",
    rs_correction = "Yes", quanti_unit = "ng/mL",
    n_standard_levels = 3L, n_molecules = 4L, source_file = "e2e.xlsx")
  path <- file.path(tempdir(), "e2e_cal.sqlite")
  unlink(path, force = TRUE)
  CPxplorer:::create_calibration_db(path, standards_df, calibration_df, meta)
  on.exit(unlink(path, force = TRUE), add = TRUE)

  # 4) Load back (app reuse flow)
  stored <- CPxplorer:::read_calibration_db(path)
  expect_equal(stored$schema_version, 1L)
  expect_true(CPxplorer:::check_reuse_compatibility(
    stored$metadata, "Quan only",
    unique(stored$calibration$Molecule), c("M1", "M2", "M3", "M4")))

  # 5) Reuse matrix + deconvolve an unknown (pure StdA pattern)
  mat <- CPxplorer:::build_reuse_standard_matrix(stored$calibration)
  unknown <- tibble::tibble(Molecule = c("M1", "M2", "M3", "M4"), Area = c(20, 40, 0, 0))
  total <- sum(unknown$Area)
  unknown$Relative_Area <- unknown$Area / total
  res <- suppressMessages(CPxplorer:::perform_deconvolution(
    dplyr::select(unknown, Relative_Area), mat$combined_standard, mat$sum_RF,
    sample_name = "U1", sample_molecules = unknown$Molecule))
  expect_equal(unname(res$deconv_coef["StdA"]), 1)
  expect_equal(unname(res$deconv_coef["StdB"]), 0)
  expect_equal(total / res$sum_deconv_RF, 2)  # nominal level 2 recovered

  # 6) Validate the stored calibration against the re-run standards
  new_std <- skyline |> dplyr::filter(Batch_Name %in% c("StdA", "StdB"))
  v_rf <- CPxplorer:::build_validation_rf(stored$calibration, new_std)
  v_int <- CPxplorer:::build_validation_intensity(stored$standards, new_std)
  v_rec <- CPxplorer:::build_validation_recovery(stored$calibration, new_std)
  expect_true(all(v_rf$Status == "Pass"))
  expect_true(all(v_int$Status == "Pass"))
  expect_true(all(v_rec$Status == "Pass"))
  expect_equal(v_rec$Recovery_pct, rep(100, nrow(v_rec)))
  expect_equal(CPxplorer:::summarize_validation_verdict(v_rec)$n_pass, nrow(v_rec))
})
