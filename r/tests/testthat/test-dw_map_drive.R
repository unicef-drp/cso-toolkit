# Tests for dw_map_drive(). Mirrors: python/tests/test_dw_map_drive.py;
# Stata: stata/tests/test_dw_map_drive.do, and the parity case
# map_drive_dryrun (Windows, dry runs only).
#
# `net use` and the drive check are replaced, so the tests run on every
# system and never map or remove a drive.

fake_drives <- function(drives = list(), calls = new.env()) {
  # drives: letter -> share ("" for a local disk). Records net use calls.
  calls$args <- list()
  local_mocked_bindings(
    .dw_is_windows = function() TRUE,
    .dw_drive_available = function(root, timeout = 3) root %in% names(drives),
    .dw_net_use = function(args) {
      calls$args[[length(calls$args) + 1L]] <- args
      share <- drives[[args[[1L]]]]
      if (length(args) == 1L && !is.null(share) && nzchar(share)) {
        c("Local name        ", paste0("Remote name       ", share, "\r"), "Resource type     Disk")
      } else {
        "The network connection could not be found."
      }
    },
    .env = parent.frame()
  )
  calls
}

write_cfg <- function(lines) {
  f <- withr::local_tempfile(fileext = ".yml", .local_envir = parent.frame())
  writeLines(lines, f)
  f
}

test_that("a dry run builds the net use command and maps nothing", {
  calls <- fake_drives()
  res <- dw_map_drive(letter = "y", unc = "\\\\host\\share", dryrun = TRUE, verbose = FALSE)
  expect_identical(res, list(status = "dryrun", letter = "Y:", unc = "\\\\host\\share"))
  # only the lookup of the current share ran, never a mapping
  expect_true(all(lengths(calls$args) == 1L))
})

test_that("the dry run says what it would run, persistent or not", {
  fake_drives()
  op <- options(dw.verbose = TRUE); on.exit(options(op), add = TRUE)
  expect_message(dw_map_drive(letter = "y", unc = "\\\\host\\share", dryrun = TRUE),
                 'net use Y: "\\\\host\\share" /persistent:yes', fixed = TRUE)
  expect_message(dw_map_drive(letter = "y", unc = "\\\\h\\s", persistent = FALSE, dryrun = TRUE),
                 "/persistent:no", fixed = TRUE)
})

test_that("a letter already there with the same share or no share is left alone", {
  fake_drives(list("C:" = "", "Z:" = "\\\\srv\\dw"))
  expect_identical(dw_map_drive(letter = "c", unc = "\\\\h\\s", verbose = FALSE)$status, "already-mapped")
  expect_identical(dw_map_drive(letter = "Z:", unc = "\\\\srv\\dw", verbose = FALSE)$status, "already-mapped")
})

test_that("a letter mapped elsewhere needs force; with it the dry run deletes first", {
  fake_drives(list("Z:" = "\\\\other\\x"))
  e <- expect_error(dw_map_drive(letter = "z", unc = "\\\\srv\\dw", verbose = FALSE))
  expect_envelope(e, "dw_map_drive")
  expect_match(conditionMessage(e), "different share", fixed = TRUE)
  op <- options(dw.verbose = TRUE); on.exit(options(op), add = TRUE)
  msgs <- testthat::capture_messages(
    res <- dw_map_drive(letter = "z", unc = "\\\\srv\\dw", force = TRUE, dryrun = TRUE))
  expect_identical(res$status, "dryrun")
  expect_match(msgs[[1L]], "net use Z: /delete /y", fixed = TRUE)
})

test_that("letter and share come from the user block, then the top level; options win", {
  fake_drives()
  withr::local_envvar(USERNAME = "tester")
  cfg <- write_cfg(c("tester:", "  dwZDriveUNC: '\\\\srv\\mine'", "dwZDrive: 'q:/'",
                     "dwZDriveUNC: '\\\\srv\\top'"))
  res <- dw_map_drive(config = cfg, dryrun = TRUE, verbose = FALSE)
  expect_identical(res[c("letter", "unc")], list(letter = "Q:", unc = "\\\\srv\\mine"))
  res <- dw_map_drive(config = cfg, letter = "c", dryrun = TRUE, verbose = FALSE)
  expect_identical(res$letter, "C:")
  expect_identical(res$unc, "\\\\srv\\mine")
  withr::local_envvar(USERNAME = "someone-else")
  expect_identical(dw_map_drive(config = cfg, dryrun = TRUE, verbose = FALSE)$unc, "\\\\srv\\top")
})

test_that("no share anywhere stops with the envelope; a missing config file too", {
  fake_drives()
  cfg <- write_cfg("dwZDrive: 'q:/'")
  e <- expect_error(dw_map_drive(config = cfg, dryrun = TRUE, verbose = FALSE))
  expect_envelope(e, "dw_map_drive")
  expect_match(conditionMessage(e), "No share to map", fixed = TRUE)
  expect_envelope(expect_error(dw_map_drive(config = file.path(tempdir(), "nope.yml"))), "dw_map_drive")
})

test_that("discover reports the share behind a letter, or none", {
  fake_drives(list("C:" = "", "Z:" = "\\\\srv\\dw"))
  expect_identical(dw_map_drive(discover = TRUE, verbose = FALSE),
                   list(status = "discover", letter = "Z:", unc = "\\\\srv\\dw"))
  expect_identical(dw_map_drive(letter = "c", discover = TRUE, verbose = FALSE)$unc, "")
})

test_that("a real run maps, or warns with what net use said", {
  calls <- new.env()
  local_mocked_bindings(
    .dw_is_windows = function() TRUE,
    .dw_drive_available = function(root, timeout = 3) length(calls$mapped) > 0,
    .dw_net_use = function(args) { if (length(args) == 3L) calls$mapped <- TRUE; "ok" }
  )
  calls$mapped <- NULL
  expect_identical(dw_map_drive(letter = "y", unc = "\\\\h\\s", verbose = FALSE)$status, "mapped")
  local_mocked_bindings(.dw_drive_available = function(root, timeout = 3) FALSE,
                        .dw_net_use = function(args) "System error 53 has occurred.")
  w <- expect_warning(res <- dw_map_drive(letter = "y", unc = "\\\\h\\s", verbose = FALSE))
  expect_identical(res$status, "failed")
  expect_envelope(w, "dw_map_drive")
  expect_match(conditionMessage(w), "DRIVE_NOT_MAPPED: ", fixed = TRUE)
  expect_match(conditionMessage(w), "System error 53", fixed = TRUE)
})

test_that("off Windows it refuses with the envelope", {
  local_mocked_bindings(.dw_is_windows = function() FALSE)
  e <- expect_error(dw_map_drive(letter = "y", unc = "\\\\h\\s", dryrun = TRUE))
  expect_envelope(e, "dw_map_drive")
  expect_match(conditionMessage(e), "Windows", fixed = TRUE)
})

test_that("the drive check has a time limit, and no answer in time counts as no drive (#617)", {
  skip_on_os(c("mac", "linux", "solaris"))
  expect_true(.dw_drive_available(substr(normalizePath(tempdir()), 1, 2)))
  # A command that never answers stands for a share that cannot be reached
  slow <- .dw_drive_available
  body(slow) <- do.call(substitute, list(body(slow), list(system2 = quote(function(command, args, ...) {
    base::system2("ping", c("-n", "30", "127.0.0.1"), ...)
  }))))
  took <- system.time(there <- slow("Q:", timeout = 1))[["elapsed"]]
  expect_false(there)
  expect_lt(took, 10)
})

test_that("the profile template holds the same drive check as the toolkit (#617)", {
  # Coverage adds its counters to the toolkit's copy, so the two differ there
  skip_on_covr()
  template <- system.file("templates", "profile", "deposit.R", package = "csotoolkit")
  skip_if(!nzchar(template), "the templates are not installed")
  probe <- Filter(function(e) is.call(e) && identical(e[[1]], as.name("<-")) &&
                    identical(e[[2]], as.name(".dw_drive_available")), as.list(parse(template, keep.source = FALSE)))
  expect_length(probe, 1L)
  copy <- eval(probe[[1L]][[3L]])
  expect_identical(formals(copy), formals(.dw_drive_available))
  expect_identical(deparse(body(copy)), deparse(body(.dw_drive_available)))
})
