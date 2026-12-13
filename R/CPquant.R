#' CPquant: Shiny CPs Quantification for Skyline Output
#' @param ...
#'
#' @rawNamespace import(shiny, except=c(dataTableOutput, renderDataTable))
#' @import htmlwidgets
#' @rawNamespace import(ggplot2, except=c(last_plot))
#' @import readxl
#' @import nnls
#' @import dplyr
#' @import tibble
#' @import tidyr
#' @import DT
#' @import plotly
#' @import purrr
#' @import markdown
#' @import openxlsx
#' @import stringr
#' @importFrom stats lm
#' @export


CPquant <- function(...){


    # =========================================================
    # UI
    # =========================================================

    options(shiny.maxRequestSize = 500 * 1024^2)

    ui <- shiny::navbarPage(
        "CPquant",
        shiny::tabPanel(
            "Quantification Inputs",
            shiny::fluidPage(
                shiny::sidebarLayout(
                    shiny::sidebarPanel(
                        width = 3,
                        shiny::fileInput("fileInput", "Import excel file from Skyline",
                                         accept = c('xlsx')),
                        shiny::textInput("quanUnit", "(Optional) Concentration unit:"),
                        shiny::radioButtons("quanSum",
                                            label = "Choose ions for quantification",
                                            choices = c("Quan only", "Sum Quan+Qual"),
                                            selected = "Quan only"),
                        shiny::radioButtons("blankSubtraction",
                                            label = "Subtraction with blank?",
                                            choices = c("Yes, by avg area of blanks", "No"),
                                            selected = "No"),
                        shiny::radioButtons("correctWithRS",
                                            label = "Correct with RS area?",
                                            choices = c("Yes", "No"),
                                            selected = "No"),
                        shiny::uiOutput("correctionUI"), # render UI if correctwithRS == "Yes"
                        shiny::radioButtons("calculateRecovery",
                                            label = "Calculate recovery? (req QC samples)",
                                            choices = c("Yes", "No"),
                                            selected = "No"),
                        shiny::radioButtons("calculateMDL",
                                            label = "Calculate MDL? (req blank samples)",
                                            choices = c("Yes", "No"),
                                            selected = "No"),
                        shiny::radioButtons("standardTypes",
                                            label = "Types of standards",
                                            choices = c("Group Mixtures"),
                                            selected = "Group Mixtures"),
                        shiny::radioButtons("calibrationSource",
                                            label = "Calibration curve source",
                                            choices = c("From Skyline file",
                                                        "Upload saved calibration (.xlsx)"),
                                            selected = "From Skyline file"),
                        shiny::conditionalPanel(
                            condition = "input.calibrationSource == 'Upload saved calibration (.xlsx)'",
                            shiny::fileInput("calibrationFile",
                                             "Import saved calibration (.xlsx)",
                                             accept = c("xlsx", ".xlsx"))
                        ),
                        shiny::tags$div(
                            title = "Wait until import file is fully loaded before pressing!",
                            shiny::actionButton('go', 'Proceed', width = "100%")
                        ),
                        shiny::tags$hr(),
                        shiny::checkboxInput("usePrevStd", "Use a previously saved standard calibration", FALSE),
                        shiny::conditionalPanel(
                            condition = "input.usePrevStd == true",
                            shiny::fileInput("prevStdFile", "Choose the .sqlite calibration file",
                                             accept = c(".sqlite", ".db")),
                            shiny::tags$p("Requires RS correction in both the saved calibration and this run.",
                                          style = "font-size: 12px; color: #6b7280;")
                        ),
                        shiny::tags$hr(),
                        shiny::actionButton("saveCal", "Save calibration to SQLite", width = "100%"),
                        shiny::tags$p("Saves the standards + fitted curve of the last Proceed run (requires RS correction).",
                                      style = "font-size: 12px; color: #6b7280;"),
                        shiny::uiOutput("defineVariables")
                    ),
                    shiny::mainPanel(
                        width = 9,
                        plotly::plotlyOutput("plot_Skyline_output"),
                        DT::DTOutput("table_Skyline_output")
                    )
                )
            )
        ),
        shiny::tabPanel(
            "Input Summary",
            shiny::sidebarPanel(
                width = 2,
                shiny::radioButtons("navSummary", "Choose tab:",
                                    choices = c("Included Standards",
                                                "Removed from Calibration",
                                                "Quan to Qual ratio",
                                                "Measured vs Theor Quan/Qual ratio"),
                                    selected = "Included Standards"),
                shiny::tags$hr(),
                shiny::tags$p("'Quan to Qual ratio' and 'Measured vs Theor Quan/Qual ratio' only works for Quan only option",
                              style = "font-style: italic;")
            ),
            shiny::mainPanel(
                width = 10,
                shiny::conditionalPanel(
                    condition = "input.navSummary == 'Included Standards'",
                    shiny::tags$h3("Standards included in calibration curves"),
                    shiny::downloadButton("downloadCalibration", "Save Calibration Curve (.xlsx)"),
                    shiny::tags$br(), shiny::tags$br(),
                    DT::DTOutput("CalibrationIncluded")
                ),
                shiny::conditionalPanel(
                    condition = "input.navSummary == 'Removed from Calibration'",
                    shiny::tags$h3("Calibration series removed from quantification"),
                    DT::DTOutput("CalibrationRemoved")
                ),
                shiny::conditionalPanel(
                    condition = "input.navSummary == 'Quan to Qual ratio'",
                    shiny::tags$h3("Violin plots of Quant/Qual ions"),
                    plotly::plotlyOutput("RatioQuantToQual", height = "80vh", width = "100%")
                ),
                shiny::conditionalPanel(
                    condition = "input.navSummary == 'Measured vs Theor Quan/Qual ratio'",
                    shiny::tags$h3("Measured divided by Theoretical Quant/Qual ratios"),
                    plotly::plotlyOutput("MeasVSTheor", height = "80vh", width = "100%")
                )
            )
        ),
        shiny::tabPanel(
            "Quantification Summary",
            shiny::fluidPage(
                downloadButton("downloadResults", "Export all results to Excel"),
                shiny::tags$br(), shiny::tags$br(),
                DT::DTOutput("quantTable")
            )
        ),
        shiny::tabPanel(
            "Standard contributions",
            shiny::fluidPage(
                plotly::plotlyOutput("sampleContributionPlot")
            )
        ),
        shiny::tabPanel(
            "Homologue Group Patterns",
            shiny::fluidRow(
                shiny::column(
                    width = 2,
                    shiny::radioButtons("plotHomologueGroups", "Choose tab:",
                                        choices = c("All Samples Overview", "Samples Overlay", "Samples Panels"),
                                        selected = "All Samples Overview"),
                    shiny::conditionalPanel(
                        condition = "input.plotHomologueGroups == 'Samples Overlay'",
                        shiny::uiOutput("sampleSelectionUIOverlay")
                    ),
                    shiny::conditionalPanel(
                        condition = "input.plotHomologueGroups == 'Samples Panels'",
                        shiny::uiOutput("sampleSelectionUIComparisons")
                    ),
                    shiny::tags$div(
                        title = "WAIT after pressing..Might take some time before plot shows!",
                        shiny::actionButton('go2', 'Plot', width = "100%")
                    )
                ),
                shiny::column(
                    width = 10,
                    shiny::tags$div(
                        style = "margin-top: 20px;",
                        shiny::conditionalPanel(
                            condition = "input.plotHomologueGroups == 'All Samples Overview'",
                            shiny::plotOutput("plotHomologuePatternStatic", height = "80vh", width = "100%")
                        ),
                        shiny::conditionalPanel(
                            condition = "input.plotHomologueGroups == 'Samples Overlay'",
                            plotly::plotlyOutput("plotHomologuePatternOverlay", height = "80vh", width = "100%")
                        ),
                        shiny::conditionalPanel(
                            condition = "input.plotHomologueGroups == 'Samples Panels'",
                            plotly::plotlyOutput("plotHomologuePatternComparisons", height = "80vh", width = "100%")
                        )
                    )
                )
            )
        ),
        shiny::tabPanel(
            "QA/QC",
            shiny::sidebarLayout(
                shiny::sidebarPanel(
                    width = 2,
                    shiny::radioButtons(
                        "navQAQC",
                        "Choose tab:",
                        choices = c(
                            "Recovery and MDL",
                            "Calibration Validation",
                            "Calibration RF Check",
                            "Isotope Similarity Heatmap",
                            "Isotope QC Summary",
                            "Isotope Pattern Overlay"

                        ),
                        selected = "Recovery and MDL"
                    ),
                    shiny::conditionalPanel(
                        condition = "input.navQAQC == 'Isotope Pattern Overlay'",
                        shiny::uiOutput("isotopeQCSampleUI"),
                        shiny::uiOutput("isotopeQCMoleculeUI")
                    )
                ),
                shiny::mainPanel(
                    width = 10,
                    shiny::conditionalPanel(
                        condition = "input.navQAQC == 'Recovery and MDL'",
                        DT::DTOutput("table_recovery"),
                        shiny::br(),
                        DT::DTOutput("table_MDL")
                    ),
                    shiny::conditionalPanel(
                        condition = "input.navQAQC == 'Calibration Validation'",
                        shiny::uiOutput("calValidationUI")
                    ),
                    shiny::conditionalPanel(
                        condition = "input.navQAQC == 'Calibration RF Check'",
                        shiny::tags$h3("Batch QC — saved calibration RF vs current run"),
                        DT::DTOutput("table_cal_rf_batch_qc"),
                        shiny::tags$br(),
                        shiny::tags$h3("Homologue QC — saved calibration RF vs current run"),
                        DT::DTOutput("table_cal_rf_homologue_qc")
                    ),
                    shiny::conditionalPanel(
                        condition = "input.navQAQC == 'Isotope QC Summary'",
                        DT::DTOutput("table_isotope_qc")
                    ),
                    shiny::conditionalPanel(
                        condition = "input.navQAQC == 'Isotope Pattern Overlay'",
                        plotly::plotlyOutput("plotIsotopePatternOverlay", height = "80vh", width = "100%")
                    ),
                    shiny::conditionalPanel(
                        condition = "input.navQAQC == 'Isotope Similarity Heatmap'",
                        plotly::plotlyOutput("plotIsotopeSimilarityHeatmap", height = "80vh", width = "100%")
                    ),
                )
            )
        ),
        shiny::tabPanel(
            "Instructions",
            shiny::sidebarLayout(
                shiny::sidebarPanel(shiny::h3("Manual"), width = 3),
                shiny::mainPanel(
                    shiny::includeMarkdown(system.file("instructions_CPquant.md", package = "CPxplorer"))
                )
            )
        ),
        shiny::tabPanel(
            "Log",
            shiny::fluidPage(
                shiny::verbatimTextOutput("console_log"),
                shiny::tags$style("#console_log {max-height: 70vh;
                                    overflow-y: auto;
                                    background: #111827; /* dark */
                                    color: #e5e7eb;      /* light */
                                    font-family: monospace;
                                    font-size: 12px;
                                    padding: 12px;
                                    border-radius: 6px;}")
            )
        )
    )

    # =========================================================
    # Server
    # =========================================================

    server <- function(input, output, session) {



        # ---------------
        # In-memory console sink setup
        # ---------------
        log_buf <- character()
        tc <- textConnection("log_buf", open = "w", local = TRUE)
        sink(tc, append = TRUE)                     # stdout
        sink(tc, append = TRUE, type = "message")   # stderr (conditions)
        max_lines <- 600
        output$console_log <- shiny::renderText({
            shiny::invalidateLater(500, session)
            if (length(log_buf) > max_lines) {
                log_buf <<- tail(log_buf, max_lines)
            }
            paste(rev(log_buf), collapse = "\n")
        })
        # ---------------

        # ---- Quant unit passthrough ----
        quantUnit <- reactive({ input$quanUnit })

        # ---- 1) Load + minimal tidy (independent of removeSamples) ----
        base_df <- reactive({
            req(input$fileInput)

            df <- read_cpquant_skyline(input$fileInput$datapath, input$standardTypes)

            df
        })

        # ---- 2) Dynamic UI from base_df() ----
        output$defineVariables <- shiny::renderUI({
            req(base_df())
            defineVariablesUI(base_df())
        })

        output$correctionUI <- shiny::renderUI({
            req(base_df())
            if (input$correctWithRS == "Yes") {
                defineCorrectionUI(base_df())
            }
        })

        # ---- 3) Full processing with removal applied EARLY ----
        Skyline_output <- reactive({
            req(base_df())

            progress <- shiny::Progress$new()
            on.exit(progress$close())
            progress$set(message = "WAIT! Loading data...", value = 0)

            progress$set(value = 0.3, detail = "Starting from base data")
            df <- base_df()

            # Apply removal of samples BEFORE any downstream stats (RS, blanks, etc.)
            rmv <- input$removeSamples
            if (!is.null(rmv) && length(rmv) > 0) {
                df <- df |>
                    dplyr::filter(!Replicate_Name %in% rmv)
            }

            progress$set(value = 0.5, detail = "Applying quantification settings")

            # Sum all area of ions belong to same molecule if requested
            if (identical(input$quanSum, "Sum Quan+Qual")) {
                df <- df |>
                    dplyr::group_by(Replicate_Name, Molecule_List, Molecule) |>
                    dplyr::mutate(
                        Area = sum(Area, na.rm = TRUE),
                        Isotope_Label_Type = "Quan"
                    ) |>
                    dplyr::distinct(Replicate_Name, Molecule_List, Molecule, .keep_all = TRUE) |>
                    dplyr::ungroup()
            }

            # RS normalization — keep the per-replicate RS_Area so the
            # calibration save path can report Area_raw / Area_norm consistently.
            if (identical(input$correctWithRS, "Yes") && any(df$Molecule_List == "RS")) {
                if (!is.null(input$chooseRS) && nzchar(input$chooseRS)) {
                    df <- df |>
                        dplyr::group_by(Replicate_Name) |>
                        dplyr::mutate(
                            .rs_val = dplyr::first(Area[Molecule == input$chooseRS &
                                                            Molecule_List == "RS" &
                                                            Isotope_Label_Type == "Quan"]),
                            Area = dplyr::if_else(!is.na(.rs_val) & .rs_val > 0, Area / .rs_val, NA_real_)
                        ) |>
                        dplyr::ungroup() |>
                        dplyr::mutate(RS_Area = .rs_val) |>
                        dplyr::select(-.rs_val)
                }
            }

            # Blank subtraction — recompute after removal + RS correction
            if (identical(input$blankSubtraction, "Yes, by avg area of blanks")) {
                df_blank <- df |>
                    dplyr::filter(Sample_Type == "Blank") |>
                    dplyr::group_by(Molecule, Molecule_List, Isotope_Label_Type) |>
                    dplyr::summarise(AverageBlank = mean(Area, na.rm = TRUE), .groups = "drop") |>
                    dplyr::filter(!Molecule_List %in% c("IS", "RS", "VS"))

                df <- df |>
                    dplyr::left_join(df_blank,
                                     by = c("Molecule", "Molecule_List", "Isotope_Label_Type")) |>
                    dplyr::mutate(AverageBlank = tidyr::replace_na(AverageBlank, 0)) |>
                    dplyr::mutate(
                        Area = dplyr::case_when(
                            Sample_Type == "Unknown" ~ Area - AverageBlank,
                            TRUE ~ Area
                        ),
                        Area = ifelse(Area < 0, 0, Area)
                    )
            }

            if (identical(input$standardTypes, "Group Mixtures")) {
                df <- df |>
                    dplyr::mutate(
                        Quantification_Group = stringr::str_extract(Batch_Name, "^[^_]+")
                    )
            }

            progress$set(value = 1, detail = "Complete")
            print("Upload successful!")
            df
        })

        # ---- Event-gated input (for R^2) ----
        removeRsquared <- shiny::eventReactive(input$go, { as.numeric(input$removeRsquared) })
        Samples_Concentration <- reactiveVal() # store deconvolution for other tabs
        Isotope_QC <- reactiveVal(NULL)
        fittedCal <- reactiveVal(NULL)          # fitted CPs_standards from the last Proceed (refit path)
        Calibration_Validation <- reactiveVal(NULL)  # validation frames when reusing a stored calibration
        Calibration_RF_QC <- reactiveVal(NULL)       # XLSX saved-calibration RF check (batch + homologue)

        # ---- Raw table & plot (reflect auto removal) ----
        output$table_Skyline_output <- DT::renderDT({
            DT::datatable(Skyline_output(),
                          options = list(paging = TRUE, pageLength = 50))
        })

        output$plot_Skyline_output <- plotly::renderPlotly({
            plot_skyline_output(Skyline_output())
        })

        # =========================================================
        # Save the fitted calibration to a standalone SQLite file
        # =========================================================
        shiny::observeEvent(input$saveCal, {
            if (input$correctWithRS != "Yes") {
                showModal(modalDialog(
                    title = "Cannot save calibration",
                    "Saving a reusable calibration requires RS correction ('Correct with RS area' = Yes).",
                    easyClose = TRUE, footer = modalButton("OK")
                ))
                return(invisible())
            }
            if (is.null(fittedCal())) {
                showModal(modalDialog(
                    title = "Nothing to save",
                    "Press Proceed first (with RS correction) so a calibration curve is fitted.",
                    easyClose = TRUE, footer = modalButton("OK")
                ))
                return(invisible())
            }

            result <- tryCatch({
                standards_df <- build_calibration_standards(Skyline_output(), rs_applied = TRUE)
                calibration_df <- build_calibration_curve(fittedCal(), concentration_unit = input$quanUnit)
                meta <- build_calibration_meta(
                    quanSum = input$quanSum,
                    blankSubtraction = input$blankSubtraction,
                    rs_molecule = input$chooseRS,
                    rs_correction = "Yes",
                    quanti_unit = input$quanUnit,
                    n_standard_levels = length(unique(standards_df$Replicate_Name)),
                    n_molecules = length(unique(standards_df$Molecule)),
                    source_file = basename(input$fileInput$name)
                )
                path <- shiny::showSaveDialog("Save calibration",
                                              defaultfile = "CPquant_calibration.sqlite",
                                              filter = "SQLite database (*.sqlite)|*.sqlite")
                if (is.null(path) || !nzchar(path)) return("cancelled")
                create_calibration_db(path, standards_df, calibration_df, meta)
                path
            }, error = function(e) e)

            if (inherits(result, "error")) {
                showModal(modalDialog(title = "Save failed", conditionMessage(result),
                                      easyClose = TRUE, footer = modalButton("OK")))
            } else if (identical(result, "cancelled")) {
                NULL
            } else {
                showModal(modalDialog(title = "Calibration saved",
                                      paste("Saved to:", result),
                                      easyClose = TRUE, footer = modalButton("OK")))
            }
        })

        # =========================================================
        # Deconvolution pipeline — runs on Proceed button
        # =========================================================
        shiny::observeEvent(input$go, {

            progress <- shiny::Progress$new()
            on.exit(progress$close())

            progress$set(message = "WAIT! Processing data...", value = 0)

            # Skyline_output already reflects sample removals
            Skyline_output_filt <- Skyline_output()


            #######################################
            ##### PREPARE FOR DECONVOLUTION #######
            #######################################
            progress$set(value = 0.2, detail = "Preparing standards data")

            if (input$standardTypes == "Group Mixtures") {
                using_xlsx <- identical(input$calibrationSource, "Upload saved calibration (.xlsx)")
                use_prev <- identical(input$usePrevStd, TRUE) && !using_xlsx  # XLSX source takes precedence

                if (using_xlsx) {
                    # ---- Load a saved XLSX calibration ----
                    if (is.null(input$calibrationFile) || is.null(input$calibrationFile$datapath)) {
                        showModal(modalDialog(
                            title = "Missing saved calibration file",
                            "Please upload a saved calibration (.xlsx) file or switch 'Calibration curve source' to 'From Skyline file'.",
                            easyClose = TRUE, footer = modalButton("OK")
                        ))
                        return()
                    }
                    loaded_cal <- tryCatch({
                        read_cpquant_calibration_xlsx(
                            path = input$calibrationFile$datapath,
                            min_rsquared = removeRsquared(),
                            quan_sum = input$quanSum,
                            correct_with_rs = input$correctWithRS,
                            choose_rs = input$chooseRS,
                            standard_types = input$standardTypes
                        )
                    }, error = function(e) {
                        showModal(modalDialog(
                            title = "Error loading saved calibration file",
                            tagList(p("Could not load the uploaded calibration (.xlsx) file."),
                                    p("Details:"), tags$pre(conditionMessage(e))),
                            easyClose = TRUE, footer = modalButton("OK")
                        ))
                        NULL
                    })
                    if (is.null(loaded_cal)) {
                        return()
                    }
                    CPs_standards <- loaded_cal$standards
                    raw_standards_for_export <- if (nrow(loaded_cal$raw_standards) > 0) {
                        loaded_cal$raw_standards
                    } else {
                        Skyline_output_filt |>
                            dplyr::filter(Sample_Type == "Standard",
                                          !Replicate_Name %in% input$removeSamples)
                    }
                    fittedCal(CPs_standards)
                } else if (use_prev) {
                    # ---- Reuse a stored calibration (guards first) ----
                    if (input$correctWithRS != "Yes") {
                        showModal(modalDialog(
                            title = "RS correction required",
                            "Reusing a stored calibration requires RS correction ('Correct with RS area' = Yes) so signals are comparable across batches.",
                            easyClose = TRUE, footer = modalButton("OK")
                        ))
                        return()
                    }
                    if (is.null(input$prevStdFile)) {
                        showModal(modalDialog(
                            title = "No calibration file chosen",
                            "Choose the .sqlite calibration file to reuse.",
                            easyClose = TRUE, footer = modalButton("OK")
                        ))
                        return()
                    }
                    stored <- tryCatch(read_calibration_db(input$prevStdFile$datapath), error = function(e) e)
                    if (inherits(stored, "error")) {
                        showModal(modalDialog(title = "Cannot read calibration file", conditionMessage(stored),
                                              easyClose = TRUE, footer = modalButton("OK")))
                        return()
                    }
                    unknown_mols <- Skyline_output_filt |>
                        dplyr::filter(Sample_Type %in% c("Unknown", "Blank"),
                                      !Molecule_List %in% c("IS", "RS", "VS"),
                                      Isotope_Label_Type == "Quan") |>
                        dplyr::pull(Molecule) |> unique()
                    stored_mols <- unique(stored$calibration$Molecule)
                    compat <- tryCatch(
                        check_reuse_compatibility(stored$metadata, input$quanSum, stored_mols, unknown_mols),
                        error = function(e) e
                    )
                    if (inherits(compat, "error")) {
                        showModal(modalDialog(title = "Incompatible calibration", conditionMessage(compat),
                                              easyClose = TRUE, footer = modalButton("OK")))
                        return()
                    }
                    reuse_mat <- build_reuse_standard_matrix(stored$calibration)
                    combined_standard <- reuse_mat$combined_standard
                    CPs_standards_sum_RF <- reuse_mat$sum_RF
                } else {
                # All Molecule that does not meet RF, cal_rsquared criteria will be mutated to RF=0 (not included into calibration)
                CPs_standards <- Skyline_output_filt |>
                    dplyr::filter(Sample_Type == "Standard",
                                  !Molecule_List %in% c("IS", "RS"),
                                  Isotope_Label_Type == "Quan",
                                  Batch_Name != "NA") |>
                    dplyr::mutate(
                        C_range = stringr::str_extract_all(Quantification_Group, "\\d+"),
                        # No digits -> no C-range restriction (include all C_numbers)
                        C_min = purrr::map_dbl(C_range, ~ if (length(.x) > 0) as.numeric(.x[1]) else -Inf),
                        C_max = purrr::map_dbl(C_range, ~ if (length(.x) > 1) as.numeric(.x[2]) else if (length(.x) == 1) as.numeric(.x[1]) else Inf)
                    ) |>
                    dplyr::select(-C_range) |>
                    # Drop groups with an invalid C-range (C_min > C_max) explicitly
                    dplyr::filter(C_min <= C_max) |>
                    dplyr::group_by(Batch_Name, Sample_Type, Molecule, Molecule_List, C_number, Cl_number, PCA, Quantification_Group, C_min, C_max) |>
                    tidyr::nest() |>
                    dplyr::filter(C_number >= C_min & C_number <= C_max) |>
                    dplyr::mutate(models = purrr::map(data, ~ {
                        if (nrow(.x) >= 2) {
                            lm(Area ~ Analyte_Concentration, data = .x)
                        } else {
                            # <2 calibration points: slope is undefined -> NA (excluded downstream)
                            suppressWarnings(lm(Area ~ Analyte_Concentration, data = .x))
                        }
                    })) |>
                    dplyr::mutate(coef = purrr::map(models, coef)) |>
                    dplyr::mutate(RF = purrr::map_dbl(models, ~ coef(.x)["Analyte_Concentration"])) |>
                    dplyr::mutate(intercept = purrr::map(coef, purrr::pluck("(Intercept)"))) |>
                    dplyr::mutate(cal_rsquared = purrr::map(models, summary)) |>
                    dplyr::mutate(cal_rsquared = purrr::map(cal_rsquared, purrr::pluck("r.squared"))) |>
                    dplyr::select(-coef) |>
                    tidyr::unnest(c(RF, intercept, cal_rsquared)) |>
                    dplyr::mutate(RF = if_else(RF < 0, 0, RF)) |>
                    dplyr::mutate(cal_rsquared = ifelse(is.nan(cal_rsquared) | is.na(cal_rsquared), 0, cal_rsquared)) |>
                    dplyr::mutate(RF = if_else(cal_rsquared < removeRsquared(), 0, RF)) |>
                    dplyr::ungroup() |>
                    dplyr::group_by(Batch_Name) |>
                    dplyr::mutate(Sum_RF_group = sum(RF, na.rm = TRUE)) |>
                    dplyr::ungroup()
                fittedCal(CPs_standards)
                }

                # ---- Calibration RF QC (XLSX saved-calibration check; populated for XLSX + refit paths) ----
                if (exists("CPs_standards", inherits = FALSE) && !is.null(CPs_standards)) {
                    cal_rf_qc <- tryCatch(
                        compare_calibration_rf_qc(CPs_standards, Skyline_output_filt),
                        error = function(e) NULL
                    )
                    Calibration_RF_QC(cal_rf_qc)
                } else {
                    Calibration_RF_QC(NULL)
                }

                # ---- XLSX export (available for XLSX + refit paths where CPs_standards is set) ----
                if (exists("CPs_standards", inherits = FALSE) && !is.null(CPs_standards)) {
                    output$downloadCalibration <- shiny::downloadHandler(
                        filename = function() {
                            paste("CPquant_Calibration_", Sys.Date(), ".xlsx", sep = "")
                        },
                        content = function(file) {
                            raw_std <- if (exists("raw_standards_for_export", inherits = FALSE) && !is.null(raw_standards_for_export)) {
                                raw_standards_for_export
                            } else {
                                Skyline_output_filt |>
                                    dplyr::filter(Sample_Type == "Standard",
                                                  !Replicate_Name %in% input$removeSamples)
                            }
                            write_cpquant_calibration_xlsx(
                                path = file,
                                standards_tbl = CPs_standards,
                                raw_standards_df = raw_std,
                                metadata = list(
                                    created_date = as.character(Sys.Date()),
                                    standardTypes = input$standardTypes,
                                    quanSum = input$quanSum,
                                    blankSubtraction = input$blankSubtraction,
                                    correctWithRS = input$correctWithRS,
                                    chooseRS = if (identical(input$correctWithRS, "Yes") && !is.null(input$chooseRS)) input$chooseRS else "",
                                    removeRsquared = removeRsquared(),
                                    quanUnit = quantUnit()
                                )
                            )
                        }
                    )
                }

                progress$set(value = 0.6, detail = "Preparing sample data")

                CPs_samples <- Skyline_output_filt |>
                    dplyr::filter(
                        Sample_Type %in% c("Unknown", "Blank"),
                        !Molecule_List %in% c("IS", "RS", "VS"),
                        Isotope_Label_Type == "Quan"
                    ) |>
                    dplyr::group_by(Replicate_Name) |>
                    dplyr::mutate(Relative_Area = Area / sum(Area, na.rm = TRUE)) |>
                    dplyr::ungroup() |>
                    dplyr::select(-Mass_Error_PPM, -Isotope_Label_Type, -Chromatogram_Precursor_MZ, -Analyte_Concentration, -Batch_Name) |>
                    dplyr::mutate(dplyr::across(Relative_Area, ~ replace(., is.nan(.), 0)))

                # Combined sample (nested) for per-sample deconvolution
                combined_sample <- CPs_samples |>
                    dplyr::group_by(Replicate_Name, Sample_Type) |>
                    tidyr::nest() |>
                    dplyr::ungroup()

                ###### Table for Calibration Curves ######
                output$CalibrationIncluded <- DT::renderDT({
                    if (use_prev) {
                        stored$calibration |>
                            dplyr::select(Batch_Name, Molecule, Molecule_List, RF, Intercept, Cal_R2, Sum_RF_group, RF_included) |>
                            dplyr::mutate(
                                RF = round(as.numeric(RF), 7),
                                Intercept = round(as.numeric(Intercept), 3),
                                Cal_R2 = round(as.numeric(Cal_R2), 3)
                            ) |>
                            DT::datatable(options = list(pageLength = 40))
                    } else {
                        req(CPs_standards)

                        # Fully flatten CPs_standards (removes list-cols, ensures every column is atomic)
                        CPs_standards |>
                            dplyr::ungroup() |>
                            filter(RF > 0) |>
                            dplyr::select(
                                Batch_Name,
                                Quantification_Group,
                                Molecule_List,
                                Molecule,
                                C_number,
                                Cl_number,
                                PCA,
                                RF,
                                intercept,
                                cal_rsquared
                            ) |>
                            dplyr::mutate(
                                RF = round(as.numeric(RF), 7),
                                intercept = round(as.numeric(intercept), 3),
                                cal_rsquared = round(as.numeric(cal_rsquared), 3)
                            ) |>
                            DT::datatable(options = list(pageLength = 40))
                    }

                })


                output$CalibrationRemoved <- DT::renderDT({
                    if (use_prev) {
                        stored$calibration |>
                            dplyr::filter(RF_included == FALSE) |>
                            dplyr::select(Batch_Name, Molecule, Molecule_List, RF, Intercept, Cal_R2, Sum_RF_group) |>
                            DT::datatable(options = list(pageLength = 40))
                    } else if (using_xlsx) {
                        # XLSX path: standards have no fitted `models` column; show excluded rows directly
                        CPs_standards |>
                            dplyr::filter(RF <= 0) |>
                            dplyr::select(Batch_Name, Molecule, Quantification_Group, RF, intercept, cal_rsquared) |>
                            dplyr::mutate(across(where(is.numeric), ~ signif(.x, digits = 4))) |>
                            DT::datatable(options = list(pageLength = 40))
                    } else {
                        CPs_standards |>
                            dplyr::filter(RF <= 0) |>
                            dplyr::mutate(coef = purrr::map(models, coef)) |>
                            dplyr::mutate(RF = purrr::map_dbl(models, ~ coef(.x)["Analyte_Concentration"])) |>
                            dplyr::mutate(intercept = purrr::map(coef, purrr::pluck("(Intercept)"))) |>
                            dplyr::select(Batch_Name, Molecule, Quantification_Group, RF, intercept, cal_rsquared) |>
                            tidyr::unnest(c(RF, intercept)) |>
                            dplyr::mutate(across(where(is.numeric), ~ signif(.x, digits = 4))) |>
                            DT::datatable(options = list(pageLength = 40))
                    }
                })

                # ---- XLSX saved-calibration RF QC tables ----
                output$table_cal_rf_batch_qc <- DT::renderDT({
                    shiny::req(Calibration_RF_QC())
                    Calibration_RF_QC()$batch_qc |>
                        dplyr::mutate(
                            Sum_RF_saved = signif(Sum_RF_saved, 5),
                            Sum_RF_current = signif(Sum_RF_current, 5),
                            RF_ratio = round(RF_ratio, 3),
                            pct_diff = round(pct_diff, 1)
                        ) |>
                        DT::datatable(
                            filter = "top",
                            extensions = c("Buttons", "Scroller"),
                            options = list(
                                scrollY = 300, scrollX = 500, deferRender = TRUE, scroller = TRUE,
                                buttons = list(
                                    list(extend = "excel", filename = "Calibration_RF_Batch_QC", title = NULL,
                                         exportOptions = list(modifier = list(page = "all"))),
                                    list(extend = "csv", filename = "Calibration_RF_Batch_QC", title = NULL,
                                         exportOptions = list(modifier = list(page = "all")))
                                ),
                                dom = "lBfrtip"
                            ),
                            rownames = FALSE
                        ) |>
                        DT::formatStyle(
                            "qc_flag",
                            backgroundColor = DT::styleEqual(
                                c("Pass", "Review", "Fail", "No signal"),
                                c("#d1e7dd", "#fff3cd", "#f8d7da", "#e2e3e5")
                            ),
                            fontWeight = "600"
                        )
                })

                output$table_cal_rf_homologue_qc <- DT::renderDT({
                    shiny::req(Calibration_RF_QC())
                    Calibration_RF_QC()$homologue_qc |>
                        dplyr::mutate(
                            RF_saved = signif(RF_saved, 5),
                            RF_current = signif(RF_current, 5),
                            RF_ratio = round(RF_ratio, 3),
                            pct_diff = round(pct_diff, 1)
                        ) |>
                        DT::datatable(
                            filter = "top",
                            extensions = c("Buttons", "Scroller"),
                            options = list(
                                scrollY = 500, scrollX = 500, deferRender = TRUE, scroller = TRUE,
                                buttons = list(
                                    list(extend = "excel", filename = "Calibration_RF_Homologue_QC", title = NULL,
                                         exportOptions = list(modifier = list(page = "all"))),
                                    list(extend = "csv", filename = "Calibration_RF_Homologue_QC", title = NULL,
                                         exportOptions = list(modifier = list(page = "all")))
                                ),
                                dom = "lBfrtip"
                            ),
                            rownames = FALSE
                        ) |>
                        DT::formatStyle(
                            "qc_flag",
                            backgroundColor = DT::styleEqual(
                                c("Pass", "Review", "Fail", "No signal"),
                                c("#d1e7dd", "#fff3cd", "#f8d7da", "#e2e3e5")
                            ),
                            fontWeight = "600"
                        )
                })

                ###### Plots: Quan/Qual ratios ######
                output$RatioQuantToQual <- plotly::renderPlotly({
                    plot_quanqualratio(Skyline_output_filt)
                })
                output$MeasVSTheor <- plotly::renderPlotly({
                    plot_meas_vs_theor_ratio(Skyline_output_filt)
                })

                isotope_qc_input <- Skyline_output_filt
                rmv_qc <- input$removeSamples
                if (!is.null(rmv_qc) && length(rmv_qc) > 0) {
                    isotope_qc_input <- isotope_qc_input |>
                        dplyr::filter(!Replicate_Name %in% rmv_qc)
                }

                isotope_qc <- prepare_isotope_pattern_qc(isotope_qc_input)
                Isotope_QC(isotope_qc)

                output$table_isotope_qc <- DT::renderDT({
                    shiny::req(Isotope_QC())
                    Isotope_QC()$summary_qc |>
                        dplyr::mutate(
                            cosine_similarity = round(cosine_similarity, 3),
                            pearson_r = round(pearson_r, 3),
                            weighted_abs_percent_error = round(weighted_abs_percent_error, 2),
                            max_ion_ratio_error = round(max_ion_ratio_error, 2),
                            total_area = round(total_area, 0)
                        ) |>
                        DT::datatable(
                            filter = "top",
                            extensions = c("Buttons", "Scroller"),
                            options = list(
                                scrollY = 650, scrollX = 500, deferRender = TRUE, scroller = TRUE,
                                buttons = list(
                                    list(extend = "excel", filename = "Isotope_pattern_QC", title = NULL,
                                         exportOptions = list(modifier = list(page = "all"))),
                                    list(extend = "csv", filename = "Isotope_pattern_QC", title = NULL,
                                         exportOptions = list(modifier = list(page = "all"))),
                                    list(extend = "colvis", targets = 0, visible = FALSE)
                                ),
                                dom = "lBfrtip",
                                fixedColumns = TRUE
                            ),
                            rownames = FALSE
                        ) |>
                        DT::formatStyle(
                            "qc_flag",
                            backgroundColor = DT::styleEqual(c("Pass", "Review", "Fail", "No signal"),
                                                             c("#d1e7dd", "#fff3cd", "#f8d7da", "#e2e3e5")),
                            fontWeight = "600"
                        )
                })

                output$isotopeQCSampleUI <- shiny::renderUI({
                    req(Isotope_QC())
                    samples <- unique(Isotope_QC()$ion_qc$Replicate_Name)
                    req(length(samples) > 0)
                    shiny::selectInput("selectedIsotopeQCSample", "Sample:", choices = samples, selected = samples[[1]])
                })

                output$isotopeQCMoleculeUI <- shiny::renderUI({
                    req(Isotope_QC(), input$selectedIsotopeQCSample)
                    molecules <- Isotope_QC()$ion_qc |>
                        dplyr::filter(Replicate_Name == input$selectedIsotopeQCSample) |>
                        dplyr::pull(Molecule) |>
                        unique()
                    req(length(molecules) > 0)
                    shiny::selectInput("selectedIsotopeQCMolecule", "Molecule:", choices = molecules, selected = molecules[[1]])
                })

                output$plotIsotopePatternOverlay <- plotly::renderPlotly({
                    req(Isotope_QC(), input$selectedIsotopeQCSample, input$selectedIsotopeQCMolecule)
                    plot_isotope_pattern_overlay(
                        Isotope_QC()$ion_qc,
                        input$selectedIsotopeQCSample,
                        input$selectedIsotopeQCMolecule
                    )
                })

                output$plotIsotopeSimilarityHeatmap <- plotly::renderPlotly({
                    req(Isotope_QC())
                    plot_isotope_similarity_heatmap(Isotope_QC()$summary_qc)
                })

                # ---- DECONVOLUTION ----
                progress$set(value = 0.8, detail = "Performing deconvolution")

                # Refit path: build the standard matrix from the current fit.
                # Reuse path: combined_standard / CPs_standards_sum_RF already set above.
                if (!use_prev) {
                CPs_standards_input <- CPs_standards |>
                    dplyr::select(Molecule, Batch_Name, RF) |>
                    tidyr::pivot_wider(names_from = Batch_Name, values_from = "RF") |>
                    dplyr::mutate(across(everything(), ~ tidyr::replace_na(., 0)))

                CPs_standards_sum_RF <- CPs_standards |>
                    dplyr::select(Batch_Name, Sum_RF_group) |>
                    dplyr::distinct() |>
                    dplyr::ungroup() |>
                    tidyr::pivot_wider(names_from = Batch_Name, values_from = "Sum_RF_group") |>
                    dplyr::mutate(across(everything(), ~ tidyr::replace_na(., 0)))

                # Matrix with molecules as rows, batches as columns
                combined_standard <- CPs_standards_input |>
                    tibble::column_to_rownames(var = "Molecule") |>
                    as.matrix()
                }

                # ---- DECONVOLUTION with UI error popup ----
                deconvolution <- tryCatch({

                    combined_sample |>
                        dplyr::mutate(result = purrr::map2(
                            data,
                            Replicate_Name,
                            ~ perform_deconvolution(
                                dplyr::select(.x, Relative_Area),
                                combined_standard,
                                CPs_standards_sum_RF,
                                sample_name = .y,
                                sample_molecules = .x$Molecule
                            )
                        )) |>
                        dplyr::mutate(sum_Area = purrr::map_dbl(data, ~ sum(.x$Area))) |>
                        dplyr::mutate(sum_deconv_RF = as.numeric(purrr::map(result, purrr::pluck("sum_deconv_RF")))) |>
                        dplyr::mutate(Sample_Dilution_Factor = purrr::map_dbl(data, ~ dplyr::first(.x$Sample_Dilution_Factor))) |>
                        dplyr::mutate(
                            Concentration = dplyr::if_else(sum_deconv_RF > 0,
                                                           sum_Area / sum_deconv_RF * Sample_Dilution_Factor,
                                                           NA_real_)
                        ) |>
                        dplyr::mutate(Unit = quantUnit()) |>
                        dplyr::mutate(
                            deconv_coef = purrr::map(result, ~ tibble::tibble(
                                Batch_Name  = names(.x$deconv_coef),
                                deconv_coef = as.numeric(.x$deconv_coef)
                            )),
                            deconv_rsquared = as.numeric(purrr::map(result, purrr::pluck("deconv_rsquared"))),
                            deconv_resolved = purrr::map(result, ~ tibble::tibble(
                                Molecule         = names(.x$deconv_resolved),
                                deconv_resolved  = as.numeric(.x$deconv_resolved)
                            ))
                        ) |>
                        dplyr::select(-result)

                }, error = function(e) {

                    # Show the error as a popup in the Shiny UI
                    showModal(
                        modalDialog(
                            title = "Error during quantification / deconvolution",
                            tagList(
                                p("The quantification stopped due to an error in the deconvolution step."),
                                p("Details:"),
                                tags$pre(conditionMessage(e))
                            ),
                            easyClose = TRUE,
                            footer = modalButton("OK")
                        )
                    )

                    # Return NULL so we can handle it gracefully outside
                    return(NULL)
                })

                # If deconvolution failed, stop the rest of this observer
                if (is.null(deconvolution)) {
                    return()
                }

                progress$set(value = 0.9, detail = "Calculating final results")

                # Store for downstream tabs
                Samples_Concentration(deconvolution)

                # ---- Validate the stored calibration against re-run standards (reuse path) ----
                if (use_prev) {
                    new_std <- Skyline_output_filt |>
                        dplyr::filter(Sample_Type == "Standard",
                                      !Molecule_List %in% c("IS", "RS"),
                                      Isotope_Label_Type == "Quan",
                                      Batch_Name != "NA")
                    matched_std <- intersect(unique(new_std$Batch_Name), unique(stored$calibration$Batch_Name))
                    if (length(matched_std) > 0) {
                        new_std_m <- new_std |> dplyr::filter(Batch_Name %in% matched_std)
                        stored_std_m <- stored$standards |> dplyr::filter(Batch_Name %in% matched_std)
                        stored_cal_m <- stored$calibration |> dplyr::filter(Batch_Name %in% matched_std)
                        Calibration_Validation(list(
                            rf = build_validation_rf(stored_cal_m, new_std_m),
                            intensity = build_validation_intensity(stored_std_m, new_std_m),
                            recovery = build_validation_recovery(stored_cal_m, new_std_m)
                        ))
                    } else {
                        Calibration_Validation(NULL)
                    }
                }

                progress$set(value = 1, detail = "Complete")

                # ---- Download handler (Excel) ----
                output$downloadResults <- shiny::downloadHandler(
                    filename = function() {
                        paste("CPquant_Results_", Sys.Date(), ".xlsx", sep = "")
                    },
                    content = function(file) {
                        wb <- openxlsx::createWorkbook()

                        # Sheets
                        openxlsx::addWorksheet(wb, "Quantification")
                        openxlsx::addWorksheet(wb, "StandardsContribution")
                        openxlsx::addWorksheet(wb, "HomologueDistribution")

                        # Quantification
                        openxlsx::writeData(
                            wb, "Quantification",
                            deconvolution |>
                                dplyr::select(Replicate_Name, Sample_Type, Concentration, Unit, deconv_rsquared) |>
                                dplyr::mutate(deconv_rsquared = round(deconv_rsquared, 3))
                        )

                        # StandardsContribution
                        openxlsx::writeData(
                            wb, "StandardsContribution",
                            deconvolution |>
                                dplyr::select(Replicate_Name, deconv_coef) |>
                                tidyr::unnest(deconv_coef) |>
                                dplyr::mutate(deconv_coef = deconv_coef * 100) |>
                                tidyr::pivot_wider(names_from = Batch_Name, values_from = deconv_coef)
                        )

                        # HomologueDistribution
                        openxlsx::writeData(
                            wb, "HomologueDistribution",
                            deconvolution |>
                                dplyr::mutate(data = purrr::map2(data, deconv_resolved, ~ dplyr::inner_join(.x, .y, by = "Molecule"))) |>
                                dplyr::mutate(data = purrr::map(data, ~ .x |>
                                                                    dplyr::mutate(resolved_distribution = { s <- sum(deconv_resolved, na.rm = TRUE); if (s > 0) deconv_resolved / s else rep(0, length(deconv_resolved)) }))) |>
                                dplyr::select(-deconv_resolved, -Sample_Dilution_Factor) |>
                                tidyr::unnest(data) |>
                                dplyr::mutate(Deconvoluted_Distribution = as.numeric(resolved_distribution)) |>
                                dplyr::rename(Relative_Distribution = Relative_Area) |>
                                dplyr::mutate(Molecule_Concentration = Deconvoluted_Distribution * Concentration) |>
                                dplyr::select(
                                    Replicate_Name, Sample_Type, Molecule_List, Molecule, C_homologue, Cl_homologue, PCA,
                                    Relative_Distribution, Deconvoluted_Distribution, Molecule_Concentration, Unit
                                )
                        )

                        openxlsx::saveWorkbook(wb, file)
                    }
                )

                # ---- Quant table ----
                output$quantTable <- DT::renderDT({
                    deconvolution |>
                        dplyr::select(Replicate_Name, Sample_Type, Concentration, Unit, deconv_rsquared) |>
                        dplyr::mutate(deconv_rsquared = round(deconv_rsquared, 3)) |>
                        DT::datatable(
                            filter = "top", extensions = c("Buttons", "Scroller"),
                            options = list(
                                scrollY = 650, scrollX = 500, deferRender = TRUE, scroller = TRUE,
                                buttons = list(
                                    list(extend = "excel", filename = "Samples_concentration", title = NULL,
                                         exportOptions = list(modifier = list(page = "all"))),
                                    list(extend = "csv", filename = "Samples_concentration", title = NULL,
                                         exportOptions = list(modifier = list(page = "all"))),
                                    list(extend = "colvis", targets = 0, visible = FALSE)
                                ),
                                dom = "lBfrtip",
                                fixedColumns = TRUE
                            ),
                            rownames = FALSE
                        )
                })

                # ---- Contribution plot ----
                output$sampleContributionPlot <- plotly::renderPlotly({
                    plot_sample_contribution(deconvolution)
                })

                # ---------------- QA/QC ----------------
                QAQC <- deconvolution |>
                    dplyr::select(Replicate_Name, Sample_Type, deconv_rsquared) |>
                    dplyr::mutate(deconv_rsquared = round(deconv_rsquared, 3))

                if (input$calculateRecovery == "Yes") {
                    recovery_data <- Skyline_output_filt |>
                        dplyr::filter(Isotope_Label_Type == "Quan",
                                      Molecule_List %in% c("IS", "RS"))

                    # Split IS and RS tables (keeping key context columns)
                    IS_tbl <- recovery_data %>%
                        dplyr::filter(Molecule_List == "IS") %>%
                        dplyr::select(Replicate_Name, Sample_Type, Molecule_IS = Molecule, Area_IS = Area)

                    RS_tbl <- recovery_data %>%
                        dplyr::filter(Molecule_List == "RS") %>%
                        dplyr::select(Replicate_Name, Sample_Type, Molecule_RS = Molecule, Area_RS = Area)

                    # Cross-join IS and RS within each replicate
                    ratio_all_pairs <- IS_tbl %>%
                        dplyr::inner_join(RS_tbl, by = c("Replicate_Name", "Sample_Type")) %>%
                        dplyr::mutate(
                            RatioISRS = dplyr::if_else(Area_RS > 0, Area_IS / Area_RS, NA_real_)
                        )

                    # Calculate QC ratio
                    qc_ratio <- ratio_all_pairs |>
                        dplyr::filter(Sample_Type == "Quality Control") |>
                        dplyr::group_by(Molecule_IS, Molecule_RS) |>
                        dplyr::summarize(AverageRatio = mean(RatioISRS, na.rm = TRUE), .groups = "drop")

                    ratio_with_sample <- ratio_all_pairs %>%
                        dplyr::filter(Sample_Type %in% c("Unknown", "Blank")) %>%
                        dplyr::mutate(
                            Molecule_IS = as.character(Molecule_IS),
                            Molecule_RS = as.character(Molecule_RS)
                        ) %>%
                        dplyr::left_join(
                            qc_ratio %>%
                                dplyr::mutate(
                                    Molecule_IS = as.character(Molecule_IS),
                                    Molecule_RS = as.character(Molecule_RS)
                                ),
                            by = c("Molecule_IS", "Molecule_RS")
                        ) %>%
                        dplyr::mutate(
                            Recovery = dplyr::if_else(!is.na(AverageRatio) & AverageRatio != 0,
                                                      round(RatioISRS / AverageRatio * 100, 1),
                                                      NA_real_)
                        ) %>%
                        dplyr::select(Replicate_Name, Sample_Type, Molecule_IS, Molecule_RS, Recovery)

                    QAQC <- QAQC |>
                        dplyr::left_join(ratio_with_sample, by = c("Replicate_Name", "Sample_Type"))
                }

                # Recovery table
                output$table_recovery <- DT::renderDT({
                    DT::datatable(
                        QAQC,
                        filter = "top",
                        extensions = c("Buttons", "Scroller"),
                        options = list(
                            scrollY = 650, scrollX = 500, deferRender = TRUE, scroller = TRUE,
                            buttons = list(
                                list(extend = "excel", filename = "Samples_recovery", title = NULL,
                                     exportOptions = list(modifier = list(page = "all"))),
                                list(extend = "csv", filename = "Samples_recovery", title = NULL,
                                     exportOptions = list(modifier = list(page = "all"))),
                                list(extend = "colvis", targets = 0, visible = FALSE)
                            ),
                            dom = "lBfrtip",
                            fixedColumns = TRUE
                        ),
                        rownames = FALSE
                    )
                })

                # MDL
                if (input$calculateMDL == "Yes") {
                    if (input$blankSubtraction == "No") {
                        MDL_data <- deconvolution |>
                            dplyr::filter(Sample_Type == "Blank") |>
                            dplyr::summarize(
                                MDL_sumPCA = mean(Concentration, na.rm = TRUE) + 3 * tidyr::replace_na(stats::sd(Concentration, na.rm = TRUE), 0),
                                number_of_blanks = dplyr::n_distinct(Replicate_Name)
                            )
                    } else if (input$blankSubtraction == "Yes, by avg area of blanks") {
                        MDL_data <- deconvolution |>
                            dplyr::filter(Sample_Type == "Blank") |>
                            dplyr::summarize(
                                MDL_sumPCA = 3 * tidyr::replace_na(stats::sd(Concentration, na.rm = TRUE), 0),
                                number_of_blanks = dplyr::n_distinct(Replicate_Name)
                            )
                    }
                }

                # MDL table
                output$table_MDL <- DT::renderDT({
                    if (exists("MDL_data")) {
                        DT::datatable(MDL_data, options = list(pageLength = 10, dom = 't'), rownames = FALSE)
                    } else {
                        NULL
                    }
                })


                # --- success popup when everything is done ---
                showModal(
                    modalDialog(
                        title = "Quantification successful",
                        "Quantification successful.",
                        easyClose = TRUE,
                        footer = modalButton("OK")
                    )
                )


            } # end if (input$standardTypes == "Group Mixtures")
        })  # end observeEvent(input$go)

        # =========================================================
        # Calibration Validation panel (QA/QC tab, reuse path)
        # =========================================================
        output$calValidationUI <- shiny::renderUI({
            v <- Calibration_Validation()
            if (is.null(v)) {
                return(shiny::tags$p(
                    "No validation data. Reuse a stored calibration and re-run at least one of its standards to see validation results."
                ))
            }
            n_std <- length(unique(v$recovery$Batch_Name))
            n_pass_std <- length(unique(v$recovery$Batch_Name[v$recovery$Status == "Pass"]))
            shiny::tags$div(
                shiny::tags$h3("Stored calibration validation"),
                shiny::tags$p(sprintf("Overall: %d/%d re-run standards pass", n_pass_std, n_std)),
                DT::DTOutput("valVerdict"),
                shiny::tags$hr(),
                shiny::h4("Response factor agreement"),
                DT::DTOutput("valRF"),
                shiny::tags$hr(),
                shiny::h4("Normalized intensity agreement"),
                DT::DTOutput("valIntensity"),
                shiny::tags$hr(),
                shiny::h4("Recovery of re-run standards"),
                DT::DTOutput("valRecovery"),
                plotly::plotlyOutput("valRecoveryScatter", height = "50vh")
            )
        })

        output$valVerdict <- DT::renderDT({
            req(Calibration_Validation())
            v <- Calibration_Validation()
            tibble::tibble(
                family = c("Response factor", "Normalized intensity", "Recovery"),
                n_pass = c(
                    summarize_validation_verdict(v$rf)$n_pass,
                    summarize_validation_verdict(v$intensity)$n_pass,
                    summarize_validation_verdict(v$recovery)$n_pass
                ),
                n_total = c(
                    summarize_validation_verdict(v$rf)$n_total,
                    summarize_validation_verdict(v$intensity)$n_total,
                    summarize_validation_verdict(v$recovery)$n_total
                ),
                worst_status = c(
                    summarize_validation_verdict(v$rf)$worst_status,
                    summarize_validation_verdict(v$intensity)$worst_status,
                    summarize_validation_verdict(v$recovery)$worst_status
                )
            ) |>
                DT::datatable(rownames = FALSE, options = list(pageLength = 10))
        })

        output$valRF <- DT::renderDT({
            req(Calibration_Validation())
            Calibration_Validation()$rf |>
                DT::datatable(rownames = FALSE, options = list(pageLength = 40))
        })

        output$valIntensity <- DT::renderDT({
            req(Calibration_Validation())
            Calibration_Validation()$intensity |>
                DT::datatable(rownames = FALSE, options = list(pageLength = 40))
        })

        output$valRecovery <- DT::renderDT({
            req(Calibration_Validation())
            Calibration_Validation()$recovery |>
                DT::datatable(rownames = FALSE, options = list(pageLength = 40))
        })

        output$valRecoveryScatter <- plotly::renderPlotly({
            req(Calibration_Validation())
            rec <- Calibration_Validation()$recovery
            plotly::plot_ly(rec, x = ~Nominal_Concentration, y = ~Recovered_Concentration,
                            type = "scatter", mode = "markers",
                            color = ~Status, colors = c("Pass" = "#16a34a", "Review" = "#d97706", "Fail" = "#dc2626")) |>
                plotly::layout(title = "Recovery: nominal vs recovered concentration (1:1 ideal)",
                               xaxis = list(title = "Nominal concentration"),
                               yaxis = list(title = "Recovered concentration"))
        })

        # ---- Homologue Group Patterns tab ----
        output$sampleSelectionUIOverlay <- renderUI({
            req(Samples_Concentration())
            sample_names <- unique(Samples_Concentration()$Replicate_Name)
            selectInput("selectedSamples", "Select samples to compare:",
                        choices = sample_names,
                        multiple = TRUE,
                        selected = NULL)
        })

        output$sampleSelectionUIComparisons <- renderUI({
            req(Samples_Concentration())
            sample_names <- unique(Samples_Concentration()$Replicate_Name)
            selectInput("selectedSamples", "Select samples to compare:",
                        choices = sample_names,
                        multiple = TRUE,
                        selected = NULL)
        })

        shiny::observeEvent(input$go2, {
            req(Samples_Concentration())

            withProgress(message = 'Generating plot...', value = 0, {
                Sample_distribution <- Samples_Concentration() |>
                    dplyr::mutate(data = purrr::map2(data, deconv_resolved, ~ dplyr::inner_join(.x, .y, by = "Molecule"))) |>
                    dplyr::mutate(data = purrr::map(data, ~ .x |>
                                                        dplyr::mutate(resolved_distribution = { s <- sum(deconv_resolved, na.rm = TRUE); if (s > 0) deconv_resolved / s else rep(0, length(deconv_resolved)) }))) |>
                    dplyr::select(-deconv_resolved, -Sample_Dilution_Factor) |>
                    tidyr::unnest(data) |>
                    dplyr::mutate(resolved_distribution = as.numeric(resolved_distribution)) |>
                    dplyr::mutate(deconv_resolved = as.numeric(deconv_resolved)) |>
                    dplyr::mutate(Molecule_concentration = resolved_distribution * Concentration)

                incProgress(0.5)

                if (input$plotHomologueGroups == "All Samples Overview") {
                    output$plotHomologuePatternStatic <- shiny::renderPlot({
                        ggplot2::ggplot(Sample_distribution, aes(x = Molecule, y = Relative_Area, fill = C_homologue)) +
                            ggplot2::geom_col() +
                            ggplot2::facet_wrap(~ Replicate_Name) +
                            ggplot2::theme_minimal() +
                            ggplot2::theme(axis.text.x = element_blank()) +
                            ggplot2::labs(
                                title = "Relative Distribution (before deconvolution)",
                                x = "Homologue",
                                y = "Relative Distribution"
                            )
                    })
                } else if (input$plotHomologueGroups == "Samples Overlay") {
                    output$plotHomologuePatternOverlay <- plotly::renderPlotly({
                        req(input$selectedSamples)
                        req(Sample_distribution)

                        selected_samples <- Sample_distribution |>
                            dplyr::filter(Replicate_Name %in% input$selectedSamples) |>
                            dplyr::mutate(Molecule = factor(Molecule, levels = unique(Molecule[order(C_number, Cl_number)])))

                        req(nrow(selected_samples) > 0)

                        plotly::plot_ly(
                            data = selected_samples,
                            x = ~ Molecule,
                            y = ~ Relative_Area,   # switch to resolved_distribution if you prefer
                            color = ~ Replicate_Name,
                            type = "bar",
                            text = ~ paste(
                                "Sample:", Replicate_Name,
                                "<br>Homologue:", Molecule,
                                "<br>Distribution:", round(Relative_Area, 3),
                                "<br>C-atoms:", C_homologue
                            ),
                            hoverinfo = "text"
                        ) |>
                            layout(
                                xaxis = list(title = "Homologue", tickangle = 45),
                                yaxis = list(title = "Distribution"),
                                barmode = 'group',
                                showlegend = TRUE,
                                height = 600,
                                margin = list(b = 100)
                            )
                    })
                } else if (input$plotHomologueGroups == "Samples Panels") {
                    output$plotHomologuePatternComparisons <- plotly::renderPlotly({
                        req(input$selectedSamples)
                        plot_homologue_group_pattern_comparison(Sample_distribution, input$selectedSamples)
                    })
                }

                incProgress(1)
            })
        })

        # ---- Close the app when the session ends (non-interactive) ----
        if (!interactive()) {
            session$onSessionEnded(function() {
                stopApp()
                q("no")
            })
        }
    }

    # =========================================================
    # Run the application
    # =========================================================
    shinyApp(ui = ui, server = server)




}
