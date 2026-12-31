# cso_toolkit_check() target-version alert (#106 item 4): an offline
# comparison of the vendored copy against a target version, loud (warning +
# boxed alert) when behind, warn-only in reviewer mode; plus numeric version
# comparison against the upstream tag in producer mode.

local_manifest <- function(pulled, target = NULL, env = parent.frame()) {
  dir <- withr::local_tempdir(.local_envir = env)
  lines <- c('source: "unicef-drp/cso-toolkit"',
             sprintf('pulled_version: "%s"', pulled))
  if (!is.null(target)) lines <- c(lines, sprintf('target_version: "%s"', target))
  writeLines(lines, file.path(dir, ".toolkit_manifest.yml"))
  dir
}

test_that("T1: version helpers compare numerically and ignore non-versions", {
  expect_true(.cso_version_behind("v0.9.0", "v0.9.1"))
  expect_true(.cso_version_behind("v0.9.1", "v0.10.0"))     # not lexical
  expect_false(.cso_version_behind("v0.10.0", "v0.9.1"))
  expect_false(.cso_version_behind("0.9.1", "v0.9.1"))
  expect_false(.cso_version_behind("v1.0.0-rc1", "v1.0.0"))
  expect_true(is.na(.cso_version_behind("inrepo", "v0.9.1")))
  expect_identical(.cso_tag("0.9.1"), "v0.9.1")
  expect_identical(.cso_tag("v0.9.1"), "v0.9.1")
})

test_that("T2: reviewer mode, manifest target ahead -> warning envelope, no box when quiet", {
  local_state(dw_apis_allowed = FALSE, dwFunct = local_manifest("v0.9.0", "v0.9.1"))
  msgs <- character(0)
  w <- expect_warning(withCallingHandlers(
    res <- cso_toolkit_check(quiet = TRUE),
    message = function(m) { msgs <<- c(msgs, conditionMessage(m)); invokeRestart("muffleMessage") }
  ))
  expect_identical(msgs, character(0))   # quiet: the warning only, no box
  expect_envelope(w, "cso_toolkit_check")
  expect_match(conditionMessage(w), 'cso_toolkit_sync(target_version = "v0.9.1")', fixed = TRUE)
  expect_no_match(conditionMessage(w), "cso_toolkit_pull(", fixed = TRUE)   # #213
  expect_match(conditionMessage(w), "re-pins the manifest", fixed = TRUE)
  expect_match(conditionMessage(w), "a reviewer's session makes no network call")
  expect_s3_class(w, "SYNC_BEHIND_TARGET")
  expect_true(res$behind_target)
  expect_identical(res$target_source, "manifest")
  expect_true(is.na(res$upstream_version))
})

test_that("T3: quiet = FALSE prints the boxed alert with the exact commands", {
  local_state(dw_apis_allowed = FALSE, dwFunct = local_manifest("v0.9.0", "v0.9.1"))
  msgs <- character(0)
  withCallingHandlers(
    suppressWarnings(cso_toolkit_check(quiet = FALSE)),
    message = function(m) { msgs <<- c(msgs, conditionMessage(m)); invokeRestart("muffleMessage") }
  )
  box <- paste(msgs, collapse = "\n")
  expect_match(box, "BEHIND its target version", fixed = TRUE)
  expect_match(box, 'cso_toolkit_sync(target_version = "v0.9.1")', fixed = TRUE)
  expect_no_match(box, "cso_toolkit_pull(", fixed = TRUE)   # #213
  expect_match(box, "(?m)^\\+-+\\+$", perl = TRUE)   # ASCII box border line
})

test_that("T4: the target_version argument overrides the manifest", {
  local_state(dw_apis_allowed = FALSE, dwFunct = local_manifest("v0.9.1", "v0.9.2"))
  expect_no_warning(res <- cso_toolkit_check(quiet = TRUE, target_version = "v0.9.1"))
  expect_false(res$behind_target)
  expect_identical(res$target_source, "argument")
})

test_that("T5: at or ahead of target, or inrepo -> no warning", {
  local_state(dw_apis_allowed = FALSE, dwFunct = local_manifest("v0.10.0", "v0.9.1"))
  expect_no_warning(res <- cso_toolkit_check(quiet = TRUE))
  expect_false(res$behind_target)
  local_state(dw_apis_allowed = FALSE, dwFunct = local_manifest("inrepo", "v0.9.1"))
  expect_no_warning(res <- cso_toolkit_check(quiet = TRUE))
  expect_true(is.na(res$behind_target))
})

test_that("T6: reviewer mode without a target returns NULL, silently", {
  local_state(dw_apis_allowed = FALSE, dwFunct = local_manifest("v0.9.0"))
  expect_silent(res <- cso_toolkit_check(quiet = TRUE))
  expect_null(res)
})

test_that("T7: producer mode, newer upstream -> a note, no warning", {
  local_state(dw_apis_allowed = TRUE, dwFunct = local_manifest("v0.9.0"))
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) "v0.9.1")
  expect_no_warning(
    expect_message(res <- cso_toolkit_check(quiet = FALSE), "newer cso-toolkit release", class = "SYNC_NEWER_RELEASE")
  )
  expect_true(res$updates_available)
  expect_identical(res$upstream_version, "v0.9.1")
  expect_true(is.na(res$behind_target))
})

test_that("T8: producer mode, vendored ahead of upstream is not 'behind' (numeric compare)", {
  local_state(dw_apis_allowed = TRUE, dwFunct = local_manifest("v0.10.0"))
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) "v0.9.1")
  res <- cso_toolkit_check(quiet = TRUE)
  expect_false(res$updates_available)
})

test_that("T9: producer mode, behind both target and upstream -> warning cites target", {
  local_state(dw_apis_allowed = TRUE, dwFunct = local_manifest("v0.9.0", "v0.9.1"))
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) "v0.9.2")
  w <- expect_warning(res <- cso_toolkit_check(quiet = TRUE))
  expect_match(conditionMessage(w), 'target_version = "v0.9.1"', fixed = TRUE)
  expect_true(res$behind_target)
  expect_true(res$updates_available)
})

# ---- Lined up with python/tests/test_cso_toolkit_check_target.py (QA
# revisit, apis-aggregation-vendoring gaps 30 and 67) ----

test_that("T10: producer mode, upstream unreachable and no target -> NULL, silently with quiet = TRUE", {
  local_state(dw_apis_allowed = TRUE, dwFunct = local_manifest("v0.9.0"))
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) NULL)
  expect_silent(res <- cso_toolkit_check(quiet = TRUE))
  expect_null(res)
  expect_message(cso_toolkit_check(quiet = FALSE), "not reachable or has no tags", fixed = TRUE)
})

test_that("T11: a manifest without source: is not polled", {
  dir <- withr::local_tempdir()
  writeLines('pulled_version: "v0.9.0"', file.path(dir, ".toolkit_manifest.yml"))
  calls <- 0L
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) {
    calls <<- calls + 1L; "v0.9.1"
  })
  local_state(dw_apis_allowed = TRUE, dwFunct = dir)
  expect_null(cso_toolkit_check(quiet = TRUE))
  expect_message(cso_toolkit_check(quiet = FALSE), "manifest has no upstream source", fixed = TRUE)
  expect_identical(calls, 0L)
})

test_that("T12: quiet = TRUE prints nothing: behind target (warning only) or a newer upstream", {
  local_state(dw_apis_allowed = FALSE, dwFunct = local_manifest("v0.9.0", "v0.9.1"))
  expect_no_message(expect_warning(cso_toolkit_check(quiet = TRUE), "behind its target"))
  local_state(dw_apis_allowed = TRUE, dwFunct = local_manifest("v0.9.0"))
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) "v0.9.1")
  expect_silent(res <- cso_toolkit_check(quiet = TRUE))
  expect_true(res$updates_available)
})

# --- calls to removed names (#363) -----------------------------------------------
# With quiet = FALSE, a producer behind its target or the latest release gets
# the calls to the names that release removes. A project folder (not git)
# holds the vendored folder and a script; the list is mocked (no network).
local_scan_project <- function(pulled, target = NULL, env = parent.frame()) {
  base <- withr::local_tempdir(.local_envir = env)
  fd <- file.path(base, "00_functions")
  dir.create(fd)
  lines <- c('source: "unicef-drp/cso-toolkit"', sprintf('pulled_version: "%s"', pulled))
  if (!is.null(target)) lines <- c(lines, sprintf('target_version: "%s"', target))
  writeLines(lines, file.path(fd, ".toolkit_manifest.yml"))
  writeLines("old_a <- function(...) stop('removed')", file.path(fd, "vendored.R"))
  writeLines(c("x <- old_a(1)", "y <- dw_a(2)"), file.path(base, "use.R"))
  withr::local_dir(base, .local_envir = env)
  fd
}

SCAN_ROWS <- list(list(name = "old_a", replacement = "dw_a", removed_in = "0.2.0", languages = list("r")))

test_that("check lists the calls to names the newer release removes, with quiet = FALSE only (#363)", {
  fd <- local_scan_project("v0.1.0")
  local_state(dw_apis_allowed = TRUE, dwFunct = fd)
  asked <- character(0)
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) "v0.2.0",
                        .cso_removed_list_remote = function(source_repo, tag) { asked <<- c(asked, tag); SCAN_ROWS })
  res <- cso_toolkit_check(quiet = TRUE)
  expect_true("removed_calls" %in% names(res))
  expect_null(res$removed_calls)
  expect_identical(asked, character(0))       # quiet: no network read for the scan
  msgs <- character(0)
  expect_warning(res <- withCallingHandlers(cso_toolkit_check(quiet = FALSE),
    message = function(m) { msgs <<- c(msgs, conditionMessage(m)); invokeRestart("muffleMessage") }),
    "does not rename them", class = "SYNC_NAMES_REMOVED")
  expect_identical(asked, "v0.2.0")
  expect_identical(res$removed_calls$calls$file, "use.R")   # not the vendored copy
  expect_identical(res$removed_calls$calls$line, 1L)
  box <- paste(msgs, collapse = "\n")
  expect_match(box, "1 call(s) to names v0.2.0 removes", fixed = TRUE)
  expect_match(box, "use.R:1  old_a() -> dw_a()", fixed = TRUE)
})

test_that("check: behind a target, the target's list; reviewer mode skips; an unreadable list is said (#363)", {
  fd <- local_scan_project("v0.1.0", target = "v0.2.0")
  local_state(dw_apis_allowed = TRUE, dwFunct = fd)
  asked <- character(0)
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) "v0.3.0",
                        .cso_removed_list_remote = function(source_repo, tag) { asked <<- c(asked, tag); SCAN_ROWS })
  res <- suppressMessages(suppressWarnings(cso_toolkit_check(quiet = FALSE)))
  expect_identical(asked, "v0.2.0")
  expect_identical(nrow(res$removed_calls$calls), 1L)
  local_mocked_bindings(.cso_removed_list_remote = function(...) FALSE)
  expect_message(suppressWarnings(res <- cso_toolkit_check(quiet = FALSE)), "could not read the list of names v0.2.0 removes")
  expect_null(res$removed_calls)
  local_state(dw_apis_allowed = FALSE, dwFunct = fd)
  local_mocked_bindings(.cso_removed_list_remote = function(...) stop("no network in reviewer mode"))
  expect_message(suppressWarnings(res <- cso_toolkit_check(quiet = FALSE)), "skipped \\(reviewer mode")
  expect_null(res$removed_calls)
})

# One folder per language (#454).
lang_folders <- function(pins, env = parent.frame()) {
  root <- withr::local_tempdir(.local_envir = env)
  for (sub in names(pins)) {
    fd <- file.path(root, "00_functions", if (sub == "flat") "" else sub)
    dir.create(fd, recursive = TRUE, showWarnings = FALSE)
    writeLines(c('source: "unicef-drp/cso-toolkit"', sprintf('pulled_version: "%s"', pins[[sub]]),
                 "vendored:", "  - a.R"), file.path(fd, ".toolkit_manifest.yml"))
  }
  root
}

test_that("without dwFunct, 00_functions/R/ is read when 00_functions/ has no manifest", {
  root <- lang_folders(list(R = "v0.9.1", python = "v0.9.1"))
  withr::local_dir(root)
  if (exists("dwFunct", envir = .GlobalEnv, inherits = FALSE)) {
    old <- get("dwFunct", envir = .GlobalEnv)
    rm("dwFunct", envir = .GlobalEnv)
    withr::defer(assign("dwFunct", old, envir = .GlobalEnv))
  }
  expect_match(.cso_manifest_path(), "00_functions/R/.toolkit_manifest.yml", fixed = TRUE)
  # The flat layout comes first; with neither, the flat path is the one named.
  file.copy("00_functions/R/.toolkit_manifest.yml", "00_functions/.toolkit_manifest.yml")
  expect_no_match(.cso_manifest_path(), "/R/", fixed = TRUE)
  unlink(c("00_functions/R/.toolkit_manifest.yml", "00_functions/.toolkit_manifest.yml"))
  expect_no_match(.cso_manifest_path(), "/R/", fixed = TRUE)
})

test_that("different pins across the language folders warn, quiet or not, in both modes", {
  root <- lang_folders(list(R = "v0.9.1", python = "v0.10.0", stata = "0.9.1"))
  local_state(dw_apis_allowed = FALSE, dwFunct = file.path(root, "00_functions", "R"))
  w <- expect_warning(cso_toolkit_check(quiet = TRUE))
  expect_envelope(w, "cso_toolkit_check")
  expect_match(conditionMessage(w), "R/ v0.9.1, python/ v0.10.0, stata/ v0.9.1", fixed = TRUE)
  same <- lang_folders(list(R = "v0.9.1", python = "0.9.1", stata = "inrepo"))
  local_state(dw_apis_allowed = FALSE, dwFunct = file.path(same, "00_functions", "R"))
  expect_no_warning(cso_toolkit_check(quiet = TRUE))
  # A flat manifest has no sibling folders.
  flat <- lang_folders(list(flat = "v0.9.1", python = "v0.10.0"))
  local_state(dw_apis_allowed = FALSE, dwFunct = file.path(flat, "00_functions"))
  expect_no_warning(cso_toolkit_check(quiet = TRUE))
})

test_that("the scan for removed names leaves out every language's vendored folder", {
  root <- lang_folders(list(R = "v0.9.1", python = "v0.9.1"))
  withr::local_dir(root)
  sr <- .cso_scan_root(file.path(root, "00_functions", "R"), list(vendored = "a.R"))
  expect_identical(sr$exclude, c("00_functions/R", "00_functions/python"))
})
