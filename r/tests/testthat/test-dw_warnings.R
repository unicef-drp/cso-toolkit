# Warnings with a code (#602). The parity case warning_codes checks the
# fields and the levels across languages; conformance/tests/
# test_warning_codes.py checks the tables. Mirror:
# python/tests/test_dw_warnings.py.

# A raw-data folder with one frozen copy that has no record.
local_raw <- function(mode = "producer", .frame = parent.frame()) {
  root <- withr::local_tempdir(.local_envir = .frame)
  dir.create(file.path(root, "_apis", "csv"), recursive = TRUE)
  writeLines(c("a", "1"), file.path(root, "_apis", "csv", "bare.csv"))
  local_state(teamsRawData = root, teamsRawDataCanonical = root, dw_mode = mode,
              dw_apis_allowed = identical(mode, "producer"), dw_z_available = FALSE, .frame = .frame)
  withr::local_envvar(CSO_RUN_DIR = NA, .local_envir = .frame)
  dw_warnings(clear = TRUE)
  withr::defer(dw_warnings(clear = TRUE), envir = .frame)
  root
}

test_that("a copy with no record is read, with a warning a program can catch", {
  root <- local_raw()
  expect_warning(x <- dw_api_fetch("csv", "bare", verbose = FALSE), class = "FETCH_NO_RECORD")
  expect_identical(x$a, 1L)
  w <- tryCatch(dw_api_fetch("csv", "bare", verbose = FALSE), dw_warning = identity)
  expect_identical(w$dw$code, "FETCH_NO_RECORD")
  expect_match(conditionMessage(w), "^\\[cso_toolkit.dw_api_fetch\\] FETCH_NO_RECORD: .*\n  File: .*bare[.]csv\n  Why: .*\n  Fix: ")
  seen <- dw_warnings()
  expect_identical(seen$code, rep("FETCH_NO_RECORD", 2L))
  expect_identical(seen$level, rep("warning", 2L))
  expect_match(seen$at, "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
  expect_identical(names(seen), .dw_warning_fields)
})

test_that("a new fetch is a note, which names who fetched it; an overwrite is not new", {
  root <- local_raw()
  withr::local_envvar(CSO_USER_ID = "Data team")
  local_mocked_bindings(.api_fetch_csv = function(...) data.frame(a = 1:2))
  got <- character(0)
  expect_no_warning(withCallingHandlers(
    dw_api_fetch("csv", "fresh", url = "u", verbose = FALSE),
    dw_note = function(m) {
      got <<- conditionMessage(m)
      invokeRestart("muffleMessage")
    }))
  expect_match(got, "FETCH_NEW \\(note\\): csv/fresh had no frozen copy.*Fetched: \\S+ by Data team with R")
  seen <- dw_warnings(clear = TRUE)
  expect_identical(c(seen$code, seen$level, seen$fetched_by), c("FETCH_NEW", "note", "Data team"))
  suppressMessages(dw_api_fetch("csv", "fresh", url = "u", verbose = FALSE))
  suppressMessages(dw_api_fetch("csv", "fresh", url = "u", overwrite = TRUE, verbose = FALSE))
  expect_identical(dw_warnings()$code, "FETCH_REPLACED")
})

test_that("a warning is shown when it happens, and a session's own choice about warnings stands", {
  local_raw()
  withr::local_options(warn = 0)
  at <- NULL
  suppressWarnings(withCallingHandlers(dw_api_fetch("csv", "bare", verbose = FALSE),
                                       warning = function(w) at <<- getOption("warn")))
  expect_equal(at, 1)
  expect_equal(getOption("warn"), 0)
  withr::local_options(warn = 2)
  expect_error(dw_api_fetch("csv", "bare", verbose = FALSE), "FETCH_NO_RECORD")
})

test_that("an unknown code stops, and a file sourced again keeps the session's list", {
  expect_error(.dw_warn("NOT_A_CODE", "f", "m", why = "w", fix = "f"), "Unknown warning code NOT_A_CODE")
  src <- testthat::test_path("..", "..", "R", "dw_io.R")
  skip_if_not(file.exists(src), "the R source files are not here (R CMD check)")
  src <- readLines(src, warn = FALSE)
  expect_true(any(grepl("if (!exists(\".dw_warn_state\", inherits = FALSE))", src, fixed = TRUE)))
})

test_that("a file's record gives who, when and the language; an old one gives what it has", {
  d <- withr::local_tempdir()
  f <- file.path(d, "old.rds"); saveRDS(1, f)
  expect_identical(.dw_warn_file(f)$fetched_with, "R")
  jsonlite::write_json(list(user = "jdoe", written_at = "2026-01-01T00:00:00+0000"),
                       paste0(f, ".provenance.json"), auto_unbox = TRUE)
  x <- .dw_warn_file(f)
  expect_identical(c(x$fetched_by, x$fetched_at), c("jdoe", "2026-01-01T00:00:00+0000"))
  writeLines("{not json", paste0(f, ".provenance.json"))
  expect_true(is.na(.dw_warn_file(f)$fetched_by))
})

test_that("what the toolkit silences in a call of its own is not kept, and a stop still stops", {
  local_raw()
  run <- withr::local_tempdir()
  withr::local_envvar(CSO_RUN_DIR = run)
  dw_warnings(clear = TRUE)
  warn <- function(code) .dw_warn(code, "f", "m", why = "w", fix = "x")
  expect_no_warning(out <- .dw_quiet({ warn("FETCH_NO_RECORD"); 7 }))
  expect_identical(out, 7)
  expect_error(.dw_quiet(warn("FETCH_COPY_CHANGED")), class = "FETCH_COPY_CHANGED")
  # Neither is kept: the caller deals with what its inner call finds.
  expect_identical(nrow(dw_warnings()), 0L)
  expect_false(file.exists(file.path(run, "warnings.jsonl")))
  # And the switch is off again, after the stop too.
  expect_warning(warn("FETCH_NO_RECORD"), class = "FETCH_NO_RECORD")
  dw_warnings(clear = TRUE)
})

test_that("an argument that is no longer used is a warning with a code", {
  local_state()
  p <- file.path(withr::local_tempdir(), "a.csv")
  w <- expect_warning(dw_save(data.frame(a = 1), path = p, mirror_to_z = TRUE, verbose = FALSE), class = "SAVE_ARGUMENT_IGNORED")
  expect_envelope(w, "dw_save")
  expect_true(file.exists(p))
})

test_that("a stop has its code, and the classes it had", {
  local_state()
  d <- withr::local_tempdir()
  dw_warnings(clear = TRUE)
  e <- tryCatch(dw_use(file.path(d, "none.csv"), verbose = FALSE), error = identity)
  expect_s3_class(e, c("FILE_NOT_FOUND", "cso_toolkit_not_found", "dw_error", "error", "condition"), exact = TRUE)
  expect_match(conditionMessage(e), "^\\[cso_toolkit\\.dw_use\\] FILE_NOT_FOUND: ")
  e <- tryCatch(dw_isid(data.frame(k = c(1, 1)), "k"), error = identity)
  expect_s3_class(e, c("KEYS_NOT_UNIQUE", "dw_error", "simpleError", "error", "condition"), exact = TRUE)
  w <- dw_warnings(clear = TRUE)
  expect_identical(w$code, c("FILE_NOT_FOUND", "KEYS_NOT_UNIQUE"))
  expect_true(all(w$level == "stop" & nzchar(w$fix)))
  expect_error(.dw_stop("NOT_A_CODE", "[cso_toolkit.f] m"), "Not a stop with a code")
})

test_that("a stop that the caller expects is not kept, and another one is", {
  local_state()
  d <- withr::local_tempdir()
  dw_warnings(clear = TRUE)
  expect_error(.dw_expecting("FILE_NOT_FOUND", dw_use(file.path(d, "none.csv"), verbose = FALSE)), class = "FILE_NOT_FOUND")
  expect_identical(nrow(dw_warnings()), 0L)
  writeLines("a", file.path(d, "a.xyz"))
  expect_error(.dw_expecting("FILE_NOT_FOUND", dw_use(file.path(d, "a.xyz"), verbose = FALSE)), class = "FORMAT_NOT_SUPPORTED")
  expect_identical(dw_warnings(clear = TRUE)$code, "FORMAT_NOT_SUPPORTED")
})

test_that("no credential of an address is kept", {
  dw_warnings(clear = TRUE)
  item <- paste0("?a=1&to", "ken=zz&design=2#x")
  expect_warning(.dw_warn("FETCH_NO_RECORD", "f", paste0("From https://h.org/x", item, " now."), why = "w", fix = "x"),
                 class = "FETCH_NO_RECORD")
  expect_identical(dw_warnings(clear = TRUE)$message, paste0("From https://h.org/x?a=1&to", "ken=<redacted>&design=2#x now."))
  login <- paste("jdoe", "pw", sep = ":")
  expect_identical(.dw_no_credentials(paste0("See ftp://", login, "@h.org/x")), "See ftp://<redacted>@h.org/x")
  same <- "write to a@b.org, not https://h.org/a@b"
  expect_identical(.dw_no_credentials(same), same)
})
