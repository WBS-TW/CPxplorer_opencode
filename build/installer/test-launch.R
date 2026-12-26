# Tests for launch.R — run with:
#   R.exe --vanilla --slave -f build\installer\test-launch.R
# (NOT Rscript.exe -f: it crashes with 0xC0000005 on R 4.6.1.)
# Sources launch.R without triggering main() (main guard requires top level).

args_all <- commandArgs(trailingOnly = FALSE)
file_idx <- grep("^--file=", args_all)
if (length(file_idx) > 0L) {
    file_arg <- sub("^--file=", "", args_all[file_idx[1]])
} else {
    f_idx <- match("-f", args_all)
    if (is.na(f_idx) || f_idx == length(args_all)) {
        stop("cannot locate this test file: no --file= or -f argument")
    }
    file_arg <- args_all[f_idx + 1L]
}
test_dir <- dirname(normalizePath(file_arg))
source(file.path(test_dir, "launch.R"))

expect_error <- function(expr, label) {
    err <- tryCatch({ force(expr); NULL }, error = function(e) conditionMessage(e))
    if (is.null(err)) stop("expected error, got none: ", label)
    invisible(err)
}

# parse_app_arg: exact, case-sensitive; one app plus an optional port
stopifnot(identical(parse_app_arg("CPions"), "CPions"))
stopifnot(identical(parse_app_arg("CPquant"), "CPquant"))
stopifnot(identical(parse_app_arg(c("CPions", "8765")), "CPions"))
expect_error(parse_app_arg(character(0)), "no args")
expect_error(parse_app_arg("cpions"), "lowercase")
expect_error(parse_app_arg(c("CPions", "CPquant", "8765")), "three args")

# parse_port_arg: absent -> NULL; valid -> integer; junk -> error
stopifnot(is.null(parse_port_arg("CPions")))
stopifnot(identical(parse_port_arg(c("CPions", "8765")), 8765L))
stopifnot(identical(parse_port_arg(c("CPquant", "1")), 1L))
stopifnot(identical(parse_port_arg(c("CPquant", "65535")), 65535L))
expect_error(parse_port_arg(c("CPions", "abc")), "non-numeric port")
expect_error(parse_port_arg(c("CPions", "0")), "port zero")
expect_error(parse_port_arg(c("CPions", "70000")), "port too large")
expect_error(parse_port_arg(c("CPions", "8765.5")), "fractional port")

# bundled_lib
stopifnot(identical(bundled_lib("C:/x"), file.path("C:/x", "library")))

# file_arg_from_command_args: --file= and -f forms, and neither
stopifnot(identical(file_arg_from_command_args("--file=C:/x/app/launch.R"),
                    "C:/x/app/launch.R"))
stopifnot(identical(file_arg_from_command_args(c("-f", "C:/x/app/launch.R")),
                    "C:/x/app/launch.R"))
stopifnot(identical(file_arg_from_command_args(c("--vanilla", "-f", "C:/x/a.R", "--args", "CPions")),
                    "C:/x/a.R"))
stopifnot(is.na(file_arg_from_command_args(character(0))))
stopifnot(is.na(file_arg_from_command_args(c("--vanilla", "-e", "1"))))

# get_install_root: env var wins
Sys.setenv(CPXPLORER_HOME = "C:/fake-root")
stopifnot(identical(get_install_root(), "C:/fake-root"))

# get_install_root: falls back to --file= / -f (this test file itself)
Sys.unsetenv("CPXPLORER_HOME")
stopifnot(identical(get_install_root(),
                    dirname(dirname(normalizePath(file_arg)))))

# get_install_root: errors when neither env var nor --file=/-f is available
real_commandArgs <- commandArgs
commandArgs <- function(trailingOnly = FALSE) character(0)
expect_error(get_install_root(), "no root determinable")
commandArgs <- real_commandArgs

# find_free_port: in range, skips an occupied port. A real listener
# (PowerShell TcpListener, built into Windows -- no Python dependency)
# holds p1; the test kills only that PID afterwards. There is no skip
# path: if the holder never starts or never listens, the test fails.
# (system2(..., wait = FALSE) does not reliably return the child PID on
# Windows, so start the holder via PowerShell and record its PID.)
p1 <- find_free_port(8765:8770)
stopifnot(is.integer(p1), p1 %in% 8765:8770)
holder_pid <- NA_integer_
kill_holder <- function() {
    if (!is.na(holder_pid)) {
        system2("taskkill", c("/PID", as.character(holder_pid), "/T", "/F"),
                stdout = FALSE, stderr = FALSE)
        holder_pid <<- NA_integer_
    }
}
on.exit(kill_holder(), add = TRUE)
# Full path: powershell.exe is not in System32, and PATH is not guaranteed
# to include its directory.
powershell_exe <- file.path(Sys.getenv("SystemRoot"), "System32",
                            "WindowsPowerShell", "v1.0", "powershell.exe")
stopifnot(file.exists(powershell_exe))
pid_file <- file.path(tempdir(), "cpions-holder-pid.txt")
holder_listener <- file.path(tempdir(), "cpions-holder-listener.ps1")
writeLines(c(
    sprintf("$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, %s)", p1),
    "$listener.Start()",
    "while ($true) { Start-Sleep -Seconds 1 }"
), holder_listener)
holder_script <- file.path(tempdir(), "cpions-holder.ps1")
writeLines(c(
    sprintf("$p = Start-Process -FilePath '%s' -ArgumentList @('-NoProfile', '-File', '%s') -PassThru -WindowStyle Hidden -RedirectStandardOutput '%s' -RedirectStandardError '%s'",
            powershell_exe,
            holder_listener, file.path(tempdir(), "cpions-holder-out.txt"),
            file.path(tempdir(), "cpions-holder-err.txt")),
    sprintf("Set-Content -Path '%s' -Value $p.Id", pid_file)
), holder_script)
unlink(pid_file)
# wait = FALSE: system2(wait = TRUE) blocks on the inherited pipe even
# after PowerShell exits (the holder child holds the handles).
system2(powershell_exe, c("-NoProfile", "-File", holder_script),
        stdout = FALSE, stderr = FALSE, wait = FALSE)
for (i in seq_len(15L)) {
    if (file.exists(pid_file)) break
    Sys.sleep(1)
}
stopifnot(file.exists(pid_file))
holder_pid <- suppressWarnings(as.integer(readLines(pid_file)[1L]))
stopifnot(!is.na(holder_pid))
# Wait until the holder is actually listening (probe like find_free_port).
occupied <- FALSE
for (i in seq_len(15L)) {
    conn <- suppressWarnings(tryCatch(
        socketConnection(host = "127.0.0.1", port = p1, server = FALSE,
                         blocking = FALSE, open = "r"),
        error = function(e) NULL
    ))
    if (!is.null(conn)) {
        close(conn)
        occupied <- TRUE
        break
    }
    Sys.sleep(1)
}
stopifnot(occupied)
p2 <- find_free_port(8765:8770)
stopifnot(p2 %in% 8765:8770, p2 != p1)
kill_holder()
Sys.sleep(1)

cat("test-launch.R: all checks passed\n")
