# T1-T6 regression suite for dw_stage() -- reviewer-mode auto-stage with
# hash-guard, the v0.4.9 headline feature. Five lifecycle states plus the
# cross-mirror integrity branch are each exercised against a self-contained
# sandbox/Z:/Teams tempdir fixture per test (no real Teams sync or Z: mount
# is touched).

setup_stage_fixture <- function(env = parent.frame(),
                                src_text = "id,value\nAFG,1\nBGD,2\n") {
  root <- tempfile("dwstage_")
  dir.create(root, recursive = TRUE)

  teams_root   <- file.path(root, "teams")
  z_root       <- file.path(root, "z")
  sandbox_root <- file.path(root, "sandbox")
  dir.create(teams_root); dir.create(z_root); dir.create(sandbox_root)

  rel <- file.path("nt", "input", "regions.csv")
  teams_path   <- file.path(teams_root,   rel)
  z_path       <- file.path(z_root,       rel)
  sandbox_path <- file.path(sandbox_root, rel)

  dir.create(dirname(teams_path),   recursive = TRUE)
  dir.create(dirname(z_path),       recursive = TRUE)
  dir.create(dirname(sandbox_path), recursive = TRUE)

  writeLines(src_text, teams_path)
  writeLines(src_text, z_path)

  # In reviewer mode the toolkit's path globals point at the sandbox; the
  # *Canonical globals point at the producer-side canonical Teams root.
  local_state(
    dw_mode               = "reviewer",
    teamsRawData          = sandbox_root,
    teamsRawDataCanonical = teams_root,
    teamsWrkData          = sandbox_root,
    teamsWrkDataCanonical = teams_root,
    teamsFolder           = sandbox_root,
    teamsFolderCanonical  = teams_root,
    dwZDrive              = z_root,
    dw_z_available        = TRUE,
    .frame                = env
  )
  withr::defer(unlink(root, recursive = TRUE, force = TRUE), envir = env)

  list(
    root = root, rel = rel,
    teams_path = teams_path, z_path = z_path,
    sandbox_path = sandbox_path,
    sidecar      = paste0(sandbox_path, ".staged.json"),
    src_text     = src_text
  )
}

test_that("T1: first stage -- copy + hash-verify + sidecar written (#dw_stage)", {
  fx <- setup_stage_fixture()
  out <- dw_stage(fx$sandbox_path)
  expect_true(file.exists(out))
  expect_true(file.exists(fx$sandbox_path))
  expect_true(file.exists(fx$sidecar))

  src_sha     <- digest::digest(file = fx$teams_path,   algo = "sha256")
  sandbox_sha <- digest::digest(file = fx$sandbox_path, algo = "sha256")
  expect_identical(sandbox_sha, src_sha)

  sc <- jsonlite::fromJSON(fx$sidecar, simplifyVector = TRUE)
  expect_identical(sc$type, "dw_stage")
  expect_identical(sc$sha256, src_sha)
  # Both mirrors hold the file; Z: is read first.
  expect_identical(sc$source_root, "z")
  expect_identical(normalizePath(sc$source, winslash = "/"),
                   normalizePath(fx$z_path, winslash = "/"))
})

test_that("T2: second run -- copy skipped, mtime preserved (no re-copy)", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  mtime_before <- file.mtime(fx$sandbox_path)
  Sys.sleep(1.1)
  dw_stage(fx$sandbox_path)
  mtime_after <- file.mtime(fx$sandbox_path)
  expect_equal(as.numeric(mtime_after), as.numeric(mtime_before))
  # Control: a re-copy does move the mtime, so the check above can fail.
  Sys.sleep(1.1)
  dw_stage(fx$sandbox_path, overwrite = TRUE)
  expect_gt(as.numeric(file.mtime(fx$sandbox_path)), as.numeric(mtime_after))
})

test_that("T3: tampered sandbox -- STOP with SANDBOX DRIFT envelope", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  writeLines("id,value\nXXX,9\n", fx$sandbox_path)
  err <- expect_error(dw_stage(fx$sandbox_path), regexp = "SANDBOX DRIFT")
  expect_envelope(err, "dw_stage")
  expect_match(conditionMessage(err), "re-stage with overwrite = TRUE", fixed = TRUE)
})

test_that("T4: overwrite = TRUE -- re-copies + restores from source", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  writeLines("id,value\nXXX,9\n", fx$sandbox_path)
  out <- dw_stage(fx$sandbox_path, overwrite = TRUE)
  expect_true(file.exists(out))
  src_sha     <- digest::digest(file = fx$teams_path,   algo = "sha256")
  sandbox_sha <- digest::digest(file = fx$sandbox_path, algo = "sha256")
  expect_identical(sandbox_sha, src_sha)
})

test_that("T5: upstream changed -- WARN, do NOT auto-re-copy", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  Sys.sleep(1.1)
  new_text <- "id,value\nAFG,9\nBGD,9\n"
  writeLines(new_text, fx$teams_path)
  writeLines(new_text, fx$z_path)
  sandbox_before <- digest::digest(file = fx$sandbox_path, algo = "sha256")
  w <- expect_warning(out <- dw_stage(fx$sandbox_path), regexp = "UPSTREAM CHANGED")
  expect_envelope(w, "dw_stage")
  expect_match(conditionMessage(w), "'regions.csv' on Z differs", fixed = TRUE)
  expect_true(file.exists(out))
  # Critical: stage copy is NOT auto-refreshed.
  sandbox_after <- digest::digest(file = fx$sandbox_path, algo = "sha256")
  expect_identical(sandbox_before, sandbox_after)
})

test_that("T6: cross-mirror disagreement -- STOP with CANONICAL INTEGRITY", {
  fx <- setup_stage_fixture()
  # Force Z: and Teams to disagree BEFORE any sandbox copy exists.
  writeLines("id,value\nDIFFERENT,1\n", fx$z_path)
  err <- expect_error(dw_stage(fx$sandbox_path), regexp = "CANONICAL INTEGRITY")
  expect_envelope(err, "dw_stage")
  expect_false(file.exists(fx$sidecar))
  expect_false(file.exists(paste0(fx$sandbox_path, ".dw_stage.tmp")))
})

test_that("dw_stage is a no-op outside reviewer mode", {
  fx <- setup_stage_fixture()
  # Override reviewer mode to producer; staging must not fire.
  local_state(dw_mode = "producer")
  # File doesn't exist in sandbox; dw_stage should NOT create it because
  # producer-mode is a deliberate no-op (returns the input path unchanged).
  expect_false(file.exists(fx$sandbox_path))
  out <- dw_stage(fx$sandbox_path)
  expect_identical(out, fx$sandbox_path)
  expect_false(file.exists(fx$sandbox_path))
})

test_that("T7: CANONICAL-rooted input is normalised to the sandbox (v0.4.9.1)", {
  # Regression for the v0.4.9 bug: a sector conductor that sets
  # `inputdir <- file.path(teamsRawDataCanonical, ...)` passes dw_stage a
  # canonical-rooted path. dw_stage must map it back to the sandbox, copy the
  # canonical source in, and write the sidecar SANDBOX-side -- NOT next to the
  # Teams source. (Before the fix, the file existed at the canonical path so
  # dw_stage reported "present in sandbox" and wrote `<teams>/...staged.json`.)
  fx <- setup_stage_fixture()

  # Pass the CANONICAL path (what the conductor builds), not the sandbox path.
  out <- dw_stage(fx$teams_path)

  # Returns the sandbox target, and the sandbox copy + sandbox sidecar exist.
  expect_identical(.normalize_for_comparison(out),
                   .normalize_for_comparison(fx$sandbox_path))
  expect_true(file.exists(fx$sandbox_path))
  expect_true(file.exists(fx$sidecar))                       # sandbox-side sidecar
  expect_false(file.exists(paste0(fx$teams_path, ".staged.json")))  # NOT Teams-side
  # Content copied through, canonical source untouched.
  expect_identical(readLines(fx$sandbox_path), readLines(fx$teams_path))
})

test_that("T8: canonical input is idempotent on the second call (skip copy)", {
  fx <- setup_stage_fixture()
  dw_stage(fx$teams_path)
  mt1 <- file.mtime(fx$sandbox_path)
  Sys.sleep(1.1)
  out <- dw_stage(fx$teams_path)               # second call, canonical input again
  expect_identical(file.mtime(fx$sandbox_path), mt1)  # copy skipped
  expect_identical(.normalize_for_comparison(out),
                   .normalize_for_comparison(fx$sandbox_path))
})

# ---- Ported from python/tests/test_dw_stage.py (QA revisit, step 3) ----

# A copy of dw_stage() whose base file.copy() is replaced by `stub`. The
# copy's environment holds the stub and has the namespace as its parent,
# so every other name dw_stage uses resolves as usual.
dw_stage_with_copy <- function(stub) {
  f <- dw_stage
  e <- new.env(parent = environment(f))
  e$file.copy <- stub
  environment(f) <- e
  f
}

test_that("Teams is the source when Z: lacks the file", {
  fx <- setup_stage_fixture()
  unlink(fx$z_path)
  dw_stage(fx$sandbox_path)
  sc <- jsonlite::fromJSON(fx$sidecar, simplifyVector = TRUE)
  expect_identical(sc$source_root, "teams")
  expect_identical(normalizePath(sc$source, winslash = "/"),
                   normalizePath(fx$teams_path, winslash = "/"))
})

test_that("missing in the sandbox, Z: and Teams: stops, names every place looked", {
  fx <- setup_stage_fixture()
  unlink(c(fx$z_path, fx$teams_path))
  err <- expect_error(dw_stage(fx$sandbox_path),
                      regexp = "not found in sandbox, Z:, or Teams", fixed = TRUE)
  expect_envelope(err, "dw_stage")
  expect_match(conditionMessage(err), "Looked:", fixed = TRUE)
  expect_false(file.exists(fx$sandbox_path))
  expect_false(file.exists(fx$sidecar))
})

test_that("a sandbox copy without a sidecar stops", {
  fx <- setup_stage_fixture()
  writeLines(fx$src_text, fx$sandbox_path)
  err <- expect_error(dw_stage(fx$sandbox_path),
                      regexp = "no archived hash sidecar", fixed = TRUE)
  expect_envelope(err, "dw_stage")
  expect_false(file.exists(fx$sidecar))
})

test_that("a sidecar of another type is refused", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  sc <- jsonlite::fromJSON(fx$sidecar, simplifyVector = TRUE)
  sc$type <- "dw_save"
  jsonlite::write_json(sc, fx$sidecar, auto_unbox = TRUE, pretty = TRUE)
  err <- expect_error(dw_stage(fx$sandbox_path),
                      regexp = "expected 'dw_stage'", fixed = TRUE)
  expect_envelope(err, "dw_stage")
})

test_that("a failed copy is retried once, then stops and leaves nothing behind", {
  fx <- setup_stage_fixture()
  calls <- character()
  failing_copy <- function(from, to, ...) {
    calls <<- c(calls, to)
    writeLines("partial", to)   # a truncated copy: its hash will not match
    TRUE
  }
  stage <- dw_stage_with_copy(failing_copy)
  err <- expect_error(suppressMessages(stage(fx$sandbox_path)),
                      regexp = "COPY INTEGRITY", fixed = TRUE)
  expect_envelope(err, "dw_stage")
  expect_length(calls, 2)        # one retry
  expect_false(file.exists(paste0(fx$sandbox_path, ".dw_stage.tmp")))
  expect_false(file.exists(fx$sandbox_path))
  expect_false(file.exists(fx$sidecar))
})

test_that("the copy stub is used: a working stub stages as the real copy does", {
  # Control for the test above: the environment trick reaches file.copy().
  fx <- setup_stage_fixture()
  calls <- 0L
  counting_copy <- function(from, to, ...) {
    calls <<- calls + 1L
    base::file.copy(from, to, ...)
  }
  stage <- dw_stage_with_copy(counting_copy)
  suppressMessages(stage(fx$sandbox_path))
  expect_identical(calls, 1L)
  expect_true(file.exists(fx$sidecar))
})

test_that("the sidecar holds exactly the eight keys Python writes", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  sc <- jsonlite::fromJSON(fx$sidecar, simplifyVector = TRUE)
  expect_setequal(names(sc), c("type", "source", "source_root", "sha256",
                               "size", "mtime", "staged_at",
                               "dw_toolkit_version"))
  expect_identical(as.numeric(sc$size), as.numeric(file.size(fx$z_path)))
  expect_identical(sc$dw_toolkit_version, dw_toolkit_version())
})

test_that("mtime is local time with a +HHMM offset; staged_at is UTC", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  sc <- jsonlite::fromJSON(fx$sidecar, simplifyVector = TRUE)
  expect_match(sc$mtime, "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}[+-]\\d{4}$")
  expect_identical(nchar(sc$mtime), 24L)
  expect_match(sc$staged_at, "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z$")
})

test_that("an unchanged source is not re-hashed on a later run", {
  # The size + mtime fast path must hold, or every read hashes the source.
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  hashed <- character()
  real <- .dw_sha256_file
  local_mocked_bindings(.dw_sha256_file = function(f) {
    hashed <<- c(hashed, .normalize_for_comparison(f))
    real(f)
  })
  expect_no_warning(dw_stage(fx$sandbox_path))
  expect_identical(hashed, .normalize_for_comparison(fx$sandbox_path))
})

test_that("no tmp file is left after an overwrite", {
  fx <- setup_stage_fixture()
  dw_stage(fx$sandbox_path)
  dw_stage(fx$sandbox_path, overwrite = TRUE)
  expect_false(file.exists(paste0(fx$sandbox_path, ".dw_stage.tmp")))
  expect_true(file.exists(fx$sidecar))
})

test_that("a sidecar written by Python is verified without a warning or a re-hash", {
  # The layout json.dumps(record, indent = 2) gives for Python's dw_stage
  # sidecar, with the source's real size and mtime.
  fx <- setup_stage_fixture()
  file.copy(fx$z_path, fx$sandbox_path)
  digest_z <- digest::digest(file = fx$z_path, algo = "sha256")
  mtime <- format(file.mtime(fx$z_path), "%Y-%m-%dT%H:%M:%S%z")
  src <- normalizePath(fx$z_path, winslash = "/")
  writeLines(c(
    "{",
    '  "type": "dw_stage",',
    sprintf('  "source": "%s",', src),
    '  "source_root": "z",',
    sprintf('  "sha256": "%s",', digest_z),
    sprintf('  "size": %d,', as.integer(file.size(fx$z_path))),
    sprintf('  "mtime": "%s",', mtime),
    '  "staged_at": "2026-11-23T23:00:14Z",',
    '  "dw_toolkit_version": "0.11.1"',
    "}"
  ), fx$sidecar)
  hashed <- character()
  real <- .dw_sha256_file
  local_mocked_bindings(.dw_sha256_file = function(f) {
    hashed <<- c(hashed, .normalize_for_comparison(f))
    real(f)
  })
  expect_no_warning(out <- dw_stage(fx$sandbox_path))
  expect_identical(.normalize_for_comparison(out),
                   .normalize_for_comparison(fx$sandbox_path))
  expect_identical(hashed, .normalize_for_comparison(fx$sandbox_path))
})

test_that("dw_use(stage = TRUE) stages and reads the staged copy", {
  fx <- setup_stage_fixture()
  df <- suppressMessages(dw_use(fx$teams_path, stage = TRUE, verify_z = FALSE))
  expect_identical(as.character(df$id), c("AFG", "BGD"))
  expect_true(file.exists(fx$sidecar))
  expect_true(file.exists(fx$sandbox_path))
})

test_that("dw_use follows dw_autostage", {
  fx <- setup_stage_fixture()
  local_state(dw_autostage = TRUE)
  suppressMessages(dw_use(fx$teams_path, verify_z = FALSE))
  expect_true(file.exists(fx$sidecar))
})

test_that("dw_use(stage = FALSE) overrides dw_autostage", {
  fx <- setup_stage_fixture()
  local_state(dw_autostage = TRUE)
  suppressMessages(dw_use(fx$teams_path, stage = FALSE, verify_z = FALSE))
  expect_false(file.exists(fx$sidecar))
  expect_false(file.exists(fx$sandbox_path))
})

test_that("dw_use does not stage by default", {
  fx <- setup_stage_fixture()
  local_state(dw_autostage = NULL)
  suppressMessages(dw_use(fx$teams_path, verify_z = FALSE))
  expect_false(file.exists(fx$sidecar))
  expect_false(file.exists(fx$sandbox_path))
})

# #226: a hand-built reviewer session where teamsFolder is not redirected
# (teamsFolder == teamsFolderCanonical) leaves a path under the canonical
# folder, outside the Raw/Wrk roots, unmapped: the target is the deposit
# itself. Staging must stop before any I/O, whatever Z: holds.
setup_unmapped_fixture <- function(env = parent.frame()) {
  root <- tempfile("dwstage226_")
  teams <- file.path(root, "teams"); z <- file.path(root, "z"); sb <- file.path(root, "sandbox")
  for (r in c(teams, z)) dir.create(file.path(r, "doc"), recursive = TRUE)
  dir.create(sb)
  writeLines(c("id", "A"), file.path(teams, "doc", "only_teams.csv"))
  writeLines(c("id", "A"), file.path(teams, "doc", "differs.csv"))
  writeLines(c("id", "B"), file.path(z, "doc", "differs.csv"))
  writeLines(c("id", "A"), file.path(z, "doc", "z_only.csv"))
  local_state(
    dw_mode = "reviewer",
    teamsRawData = sb, teamsRawDataCanonical = file.path(teams, "011_rawdata"),
    teamsWrkData = sb, teamsWrkDataCanonical = file.path(teams, "013_wrkdata"),
    teamsFolder = teams, teamsFolderCanonical = teams,
    dwZDrive = z, dw_z_available = TRUE,
    .frame = env
  )
  withr::defer(unlink(root, recursive = TRUE, force = TRUE), envir = env)
  list(teams = teams, z = z)
}

test_that("#226: an unmapped canonical target stops and writes nothing", {
  fx <- setup_unmapped_fixture()
  sha <- function(f) digest::digest(file = f, algo = "sha256")
  t_diff <- file.path(fx$teams, "doc", "differs.csv")
  before <- sha(t_diff)
  for (p in list(file.path(fx$teams, "doc", "only_teams.csv"),     # Z: lacks the file
                 t_diff,                                            # Z: differs
                 file.path(fx$z, "doc", "z_only.csv"))) {           # a Z: path
    for (ow in c(FALSE, TRUE)) {
      err <- tryCatch({ dw_stage(p, overwrite = ow); NULL }, error = identity)
      expect_s3_class(err, "error")
      msg <- conditionMessage(err)
      expect_match(msg, "[cso_toolkit.dw_stage] Refusing to stage", fixed = TRUE)
      expect_true(startsWith(msg, "[cso_toolkit.dw_stage]"))
      expect_match(msg, "Fix:", fixed = TRUE)
      expect_false(file.exists(paste0(p, ".staged.json")))
      expect_false(file.exists(paste0(p, ".dw_stage.tmp")))
    }
  }
  expect_identical(sha(t_diff), before)   # the deposit was not overwritten with Z:'s bytes
})
