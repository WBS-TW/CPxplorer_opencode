# CPxplorer standalone launcher.
# Invoked by CPions.exe / CPquant.exe as:
#   R.exe --vanilla --slave -f app\launch.R --args <CPions|CPquant> [port]
# (Rscript.exe -f crashes on R 4.6.1; see the design doc.)
# Never opens a browser itself: the .exe launcher opens the standalone
# browser window once the server answers on http://127.0.0.1:<port>/.

file_arg_from_command_args <- function(args = commandArgs(trailingOnly = FALSE)) {
    file_idx <- grep("^--file=", args)
    if (length(file_idx) > 0L) {
        return(sub("^--file=", "", args[file_idx[1L]]))
    }
    f_idx <- match("-f", args)
    if (!is.na(f_idx) && f_idx < length(args)) {
        return(args[f_idx + 1L])
    }
    NA_character_
}

get_install_root <- function() {
    home <- Sys.getenv("CPXPLORER_HOME")
    if (nzchar(home)) {
        return(home)
    }
    file_arg <- file_arg_from_command_args()
    if (!is.na(file_arg)) {
        return(dirname(dirname(normalizePath(file_arg))))
    }
    stop("cannot determine install root: set CPXPLORER_HOME or run via -f")
}

bundled_lib <- function(root) {
    file.path(root, "library")
}

find_free_port <- function(ports = 8765:8784) {
    # Client-connect probe: a free port refuses the connection, a listening
    # port accepts it. (A server socketConnection with server = TRUE blocks
    # waiting for a client even with open = "rb", so it cannot probe.)
    for (p in ports) {
        conn <- suppressWarnings(tryCatch(
            socketConnection(host = "127.0.0.1", port = p, server = FALSE,
                             blocking = FALSE, open = "r"),
            error = function(e) NULL
        ))
        if (is.null(conn)) {
            return(as.integer(p))
        }
        close(conn)
    }
    stop(sprintf("no free port in %d:%d", min(ports), max(ports)))
}

parse_app_arg <- function(args) {
    if (length(args) < 1L || length(args) > 2L ||
        !(args[1L] %in% c("CPions", "CPquant"))) {
        stop("usage: launch.R CPions|CPquant [port]")
    }
    args[1L]
}

parse_port_arg <- function(args) {
    if (length(args) < 2L) {
        return(NULL)
    }
    if (length(args) > 2L || !grepl("^[0-9]+$", args[2L])) {
        stop("usage: launch.R CPions|CPquant [port]")
    }
    port <- suppressWarnings(as.integer(args[2L]))
    if (is.na(port) || port < 1L || port > 65535L) {
        stop("usage: launch.R CPions|CPquant [port]")
    }
    port
}

launch_app <- function(app, root, port = NULL) {
    # Bundled library + R's base library only: no user/site library leaks in.
    .libPaths(c(bundled_lib(root), .Library))
    library(CPxplorer, quietly = TRUE)
    app_fn <- if (identical(app, "CPions")) CPions else CPquant
    chosen_port <- if (is.null(port)) find_free_port() else as.integer(port)
    cat(sprintf("Serving %s at http://127.0.0.1:%d\n", app, chosen_port))
    shiny::runApp(app_fn(), host = "127.0.0.1", port = chosen_port,
                  launch.browser = FALSE)
    invisible(chosen_port)
}

main <- function(args = commandArgs(trailingOnly = TRUE)) {
    tryCatch(
        launch_app(parse_app_arg(args), get_install_root(),
                   parse_port_arg(args)),
        error = function(e) {
            msg <- conditionMessage(e)
            root <- tryCatch(get_install_root(), error = function(...) NULL)
            log_path <- if (!is.null(root)) {
                file.path(root, "app", "launch-error.log")
            } else {
                file.path(tempdir(), "launch-error.log")
            }
            try(dir.create(dirname(log_path), recursive = TRUE,
                           showWarnings = FALSE), silent = TRUE)
            try(writeLines(c(paste(Sys.time(), msg)), log_path,
                           append = TRUE),
                silent = TRUE)
            cat(msg, "\n")
            quit(save = "no", status = 1L)
        }
    )
}

if (sys.nframe() == 0L) main()
