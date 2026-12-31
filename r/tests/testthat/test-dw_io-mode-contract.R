# Regression tests for the v0.4.0 producer / reviewer mode contract
# (issue #14).  Each test_that() block targets one behaviour change
# from the implementation plan's verification matrix:
#
#   1. dw_toolkit_version() returns the v0.4.0 stamp
#   2. Reviewer mode forbids canonical writes (v0.3.0 preserved)
#   3. Reviewer mode forbids Z: drive writes (v0.4.0 broadened)
#   4. Producer mode hard-stops with no mirrors
#   5. Producer mode happy path -- both mirrors written
#   6. Producer mode degraded -- Teams-only single-mirror write succeeds
#   7. Overwrite gate refuses when ANY destination already exists
#   8. Reviewer-mode network-first read prefers Teams over local
#   9. Reviewer-mode local fallback emits provenance warning
#  10. Reviewer-mode missing-everywhere hard-stop
#
# Dependencies: tests exercise the CSV write path only, so the suite
# requires only data.table (already in DESCRIPTION Imports) -- no
# skip_if_not_installed() guard is needed.

test_that("dw_toolkit_version() returns the current v0.23.0 stamp", {
  expect_identical(dw_toolkit_version(), "0.23.0")
})

test_that("reviewer mode forbids canonical writes (v0.3.0 preserved)", {
  d <- local_tempdir()
  canon_root <- file.path(d, "canon")
  dir.create(canon_root, recursive = TRUE)
  local_state(
    dw_mode = "reviewer",
    teamsWrkDataCanonical = canon_root,
    teamsRawDataCanonical = canon_root,
    teamsFolderCanonical = canon_root
  )
  df <- data.frame(a = 1:3)
  err <- tryCatch(
    dw_save(df, path = file.path(canon_root, "x.csv")),
    error = function(e) e
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_save")
  expect_match(conditionMessage(err), "canonical")
})

test_that("reviewer mode forbids Z: drive writes (v0.4.0 broadened)", {
  d <- local_tempdir()
  z_root <- file.path(d, "z_root")
  dir.create(z_root, recursive = TRUE)
  local_state(
    dw_mode = "reviewer",
    dwZDrive = z_root,
    dw_z_available = TRUE
  )
  df <- data.frame(a = 1:3)
  err <- tryCatch(
    dw_save(df, path = file.path(z_root, "x.csv")),
    error = function(e) e
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_save")
  expect_match(conditionMessage(err), "Z:")
})

for (target in c("canonical", "z")) {
  test_that(sprintf("reviewer default does not overwrite a %s file", target), {
    # Step 4, decision 1 (JP, 6 Dec, on the review of #309): overwrite = NULL
    # is TRUE in reviewer mode for sandbox targets only. A canonical or Z:
    # file needs an explicit overwrite, even with allow_canonical_write.
    d <- local_tempdir()
    root <- file.path(d, target)
    dir.create(root, recursive = TRUE)
    if (target == "canonical") {
      local_state(dw_mode = "reviewer", teamsWrkData = file.path(d, "wrk"),
                  teamsFolderCanonical = root)
    } else {
      local_state(dw_mode = "reviewer", teamsWrkData = file.path(d, "wrk"),
                  dwZDrive = root, dw_z_available = TRUE)
    }
    path <- file.path(root, "x.csv")
    dw_save(data.frame(a = 1), path = path, allow_canonical_write = TRUE)
    err <- tryCatch(dw_save(data.frame(a = 9), path = path, allow_canonical_write = TRUE),
                    error = function(e) e)
    expect_s3_class(err, "error")
    expect_envelope(err, function_name = "dw_save")
    expect_match(conditionMessage(err), "File exists")
    expect_identical(utils::read.csv(path)$a, 1L)
    dw_save(data.frame(a = 9), path = path, allow_canonical_write = TRUE, overwrite = TRUE)
    expect_identical(utils::read.csv(path)$a, 9L)
  })
}

test_that("producer mode hard-stops when neither Teams nor Z: is configured", {
  d <- local_tempdir()
  # No canonical roots, no Z: drive — primary path lives entirely
  # outside any configured Teams root, so .dw_remote_mirrors() returns
  # NA for both Teams and Z:.
  local_state(
    dw_mode = "producer",
    dw_z_available = FALSE
  )
  df <- data.frame(a = 1:3)
  err <- tryCatch(
    dw_save(df, path = file.path(d, "isolated.csv")),
    error = function(e) e
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_save")
  expect_match(conditionMessage(err), "Teams|Z:")
})

test_that("producer mode writes redundantly to both Teams and Z:", {
  d <- local_tempdir()
  primary_root <- file.path(d, "wrk-local")
  canon_root   <- file.path(d, "wrk-canon")
  z_root       <- file.path(d, "z_drive")
  dir.create(primary_root, recursive = TRUE)
  dir.create(canon_root, recursive = TRUE)
  dir.create(z_root, recursive = TRUE)
  local_state(
    dw_mode = "producer",
    teamsWrkData = primary_root,
    teamsWrkDataCanonical = canon_root,
    teamsFolderCanonical = canon_root,
    dwZDrive = z_root,
    dw_z_available = TRUE
  )
  df <- data.frame(REF_AREA = c("AGO", "BFA"), value = c(1, 2))
  out <- dw_save(df, path = file.path(primary_root, "sec/x.csv"),
                 isid = "REF_AREA", provenance = TRUE)
  # Primary
  expect_true(file.exists(out))
  # Teams canonical mirror
  teams_mirror <- file.path(canon_root, "sec", "x.csv")
  expect_true(file.exists(teams_mirror))
  # Z: drive mirror (derived from Teams structure)
  z_mirror <- file.path(z_root, "sec", "x.csv")
  expect_true(file.exists(z_mirror))
  # Provenance sidecars on all three
  expect_true(file.exists(paste0(out, ".provenance.json")))
  expect_true(file.exists(paste0(teams_mirror, ".provenance.json")))
  expect_true(file.exists(paste0(z_mirror, ".provenance.json")))
})

test_that("producer mode tolerates single-mirror availability (Teams only)", {
  # Teams-only configuration: Z: drive intentionally unmounted.
  # The producer pre-flight should pass (one mirror is enough), and
  # the fan-out should write to Teams but skip Z: silently.
  d <- local_tempdir()
  primary_root <- file.path(d, "wrk-local")
  canon_root   <- file.path(d, "wrk-canon")
  dir.create(primary_root, recursive = TRUE)
  dir.create(canon_root, recursive = TRUE)
  local_state(
    dw_mode = "producer",
    teamsWrkData = primary_root,
    teamsWrkDataCanonical = canon_root,
    teamsFolderCanonical = canon_root,
    dw_z_available = FALSE
  )
  df <- data.frame(REF_AREA = c("AGO"), value = 1)
  out <- dw_save(df, path = file.path(primary_root, "sec/x.csv"),
                 isid = "REF_AREA", provenance = TRUE)
  expect_true(file.exists(out))
  # Teams canonical mirror was written
  teams_mirror <- file.path(canon_root, "sec", "x.csv")
  expect_true(file.exists(teams_mirror))
  expect_true(file.exists(paste0(teams_mirror, ".provenance.json")))
})

test_that("overwrite gate refuses when ANY destination already exists", {
  d <- local_tempdir()
  primary_root <- file.path(d, "wrk-local")
  canon_root   <- file.path(d, "wrk-canon")
  z_root       <- file.path(d, "z_drive")
  dir.create(primary_root, recursive = TRUE)
  dir.create(canon_root, recursive = TRUE)
  dir.create(z_root, recursive = TRUE)
  local_state(
    dw_mode = "producer",
    teamsWrkData = primary_root,
    teamsWrkDataCanonical = canon_root,
    teamsFolderCanonical = canon_root,
    dwZDrive = z_root,
    dw_z_available = TRUE
  )
  df <- data.frame(REF_AREA = c("AGO"), value = 1)
  primary <- file.path(primary_root, "sec/x.csv")

  # First write succeeds
  dw_save(df, path = primary, isid = "REF_AREA")
  bytes <- function(p) readBin(p, "raw", file.size(p))
  teams_copy <- file.path(canon_root, "sec", "x.csv")
  z_copy <- file.path(z_root, "sec", "x.csv")
  before <- lapply(c(primary, teams_copy, z_copy), bytes)

  # Second write with overwrite=FALSE (the v0.4.0 default) refuses
  err <- tryCatch(
    dw_save(data.frame(REF_AREA = "BFA", value = 2), path = primary, isid = "REF_AREA"),
    error = function(e) e
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_save")
  expect_match(conditionMessage(err), "overwrite|exists")
  # ... and no copy was touched
  expect_identical(lapply(c(primary, teams_copy, z_copy), bytes), before)

  # Only a mirror exists (the primary was removed): still refused, the
  # mirror kept, and no new primary written.
  file.remove(primary, paste0(primary, ".provenance.json"))
  err2 <- tryCatch(
    dw_save(data.frame(REF_AREA = "BFA", value = 2), path = primary, isid = "REF_AREA"),
    error = function(e) e
  )
  expect_s3_class(err2, "error")
  expect_envelope(err2, function_name = "dw_save")
  expect_match(conditionMessage(err2), "wrk-canon", fixed = TRUE)  # names the mirror
  expect_false(file.exists(primary))
  expect_identical(bytes(teams_copy), before[[2]])

  # Same call with overwrite=TRUE + force=TRUE succeeds. A non-interactive
  # producer overwrite now requires force (interactive sessions are prompted);
  # suppress mirror info messages — they are not errors / warnings.
  suppressMessages({
    out <- dw_save(df, path = primary, isid = "REF_AREA",
                   overwrite = TRUE, force = TRUE)
  })
  expect_true(file.exists(out))
})

test_that("reviewer-mode read prefers Teams over the local copy", {
  d <- local_tempdir()
  primary_root <- file.path(d, "wrk-local")
  canon_root   <- file.path(d, "wrk-canon")
  dir.create(file.path(primary_root, "sec"), recursive = TRUE)
  dir.create(file.path(canon_root, "sec"), recursive = TRUE)

  # Two different contents — Teams is "good", local is "stale"
  writeLines("REF_AREA,value\nAGO,42", file.path(canon_root, "sec", "x.csv"))
  writeLines("REF_AREA,value\nAGO,99", file.path(primary_root, "sec", "x.csv"))

  local_state(
    dw_mode = "reviewer",
    teamsWrkData = primary_root,
    teamsWrkDataCanonical = canon_root,
    teamsFolderCanonical = canon_root,
    dw_z_available = FALSE
  )

  df <- dw_use(path = file.path(primary_root, "sec", "x.csv"), verify_z = FALSE)
  # If we got Teams (canonical), value == 42; if we got local, value == 99.
  expect_equal(as.integer(df$value), 42L)
})

test_that("reviewer-mode local fallback emits a provenance warning", {
  d <- local_tempdir()
  primary_root <- file.path(d, "wrk-local")
  canon_root   <- file.path(d, "wrk-canon")
  dir.create(file.path(primary_root, "sec"), recursive = TRUE)
  dir.create(canon_root, recursive = TRUE)  # exists but EMPTY

  writeLines("REF_AREA,value\nAGO,99", file.path(primary_root, "sec", "x.csv"))

  local_state(
    dw_mode = "reviewer",
    teamsWrkData = primary_root,
    teamsWrkDataCanonical = canon_root,
    teamsFolderCanonical = canon_root,
    dw_z_available = FALSE
  )

  expect_warning(
    df <- dw_use(path = file.path(primary_root, "sec", "x.csv"),
                 verify_z = FALSE),
    class = "USE_LOCAL_COPY"
  )
  expect_equal(as.integer(df$value), 99L)
})

test_that("reviewer-mode read hard-stops when file is missing everywhere", {
  d <- local_tempdir()
  canon_root <- file.path(d, "wrk-canon")
  local_state(
    dw_mode = "reviewer",
    teamsWrkData = file.path(d, "wrk-local"),
    teamsWrkDataCanonical = canon_root,
    teamsFolderCanonical = canon_root,
    dw_z_available = FALSE
  )

  err <- tryCatch(
    dw_use(path = file.path(d, "wrk-local", "missing.csv"),
           verify_z = FALSE),
    error = function(e) e
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_use")
  expect_match(conditionMessage(err), "(missing|not found|producer)")
})

test_that("a publisher's read is not called a reviewer's, and a read from Z: says so", {
  d <- normalizePath(local_tempdir(), winslash = "/")
  for (p in c("t/sec", "z/sec")) dir.create(file.path(d, p), recursive = TRUE)
  writeLines("a\n1", file.path(d, "z/sec/x.csv"))
  local_state(dw_mode = "publisher", teamsWrkData = file.path(d, "t"), teamsWrkDataCanonical = file.path(d, "t"),
              teamsFolderCanonical = file.path(d, "t"), dwZDrive = file.path(d, "z"), dw_z_available = TRUE)
  err <- tryCatch(dw_use(file.path(d, "t/sec/no.csv")), error = identity)
  expect_match(conditionMessage(err), "Publisher-mode read")
  w <- tryCatch(dw_use(file.path(d, "t/sec/x.csv")), USE_Z_COPY = identity)
  expect_match(conditionMessage(w), "The deposit does not have x[.]csv.*\n  File: .*z/sec/x[.]csv\n  Why: .*\n  Fix: ")
})

test_that("a producer does not save straight on Z:, and is told why a file has no place", {
  d <- normalizePath(local_tempdir(), winslash = "/")
  for (p in c("t", "z")) dir.create(file.path(d, p))
  local_state(dw_mode = "producer", teamsWrkData = file.path(d, "t"), teamsWrkDataCanonical = file.path(d, "t"),
              teamsFolderCanonical = file.path(d, "t"), dwZDrive = file.path(d, "z"), dw_z_available = TRUE)
  err <- tryCatch(dw_save(data.frame(a = 1), file.path(d, "z/x.csv")), error = identity)
  expect_envelope(err, function_name = "dw_save")
  expect_match(conditionMessage(err), "not saved straight on the Z: drive")
  err <- tryCatch(dw_save(data.frame(a = 1), file.path(d, "x.csv")), error = identity)
  expect_match(conditionMessage(err), "neither has a place for")
  expect_identical(list.files(d, recursive = TRUE), character(0))
})
