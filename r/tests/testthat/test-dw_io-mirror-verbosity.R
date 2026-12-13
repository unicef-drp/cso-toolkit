# #412: dw_save() passes its resolved verbosity to the Teams and Z: mirror
# helpers. With verbosity off, a producer write that mirrors prints no
# "mirror ->" progress message; a mirror copy that fails still warns.

.mirror_state <- function(primary, canonical, zdir, .frame = parent.frame()) {
  local_state(
    teamsWrkData          = primary,
    teamsWrkDataCanonical = canonical,
    teamsFolder           = primary,
    teamsFolderCanonical  = canonical,
    dw_mode               = "producer",
    dw_z_available        = TRUE,
    dwZDrive              = zdir,
    .frame                = .frame
  )
}

.mirror_messages <- function(expr) {
  msgs <- character()
  withCallingHandlers(expr, message = function(m) {
    msgs <<- c(msgs, conditionMessage(m))
    invokeRestart("muffleMessage")
  })
  msgs[grepl("mirror ->", msgs, fixed = TRUE)]
}

test_that("REG-412: a producer write mirrors to Teams and Z: without printing when verbose = FALSE", {
  primary <- local_tempdir(); canonical <- local_tempdir(); zdir <- local_tempdir()
  .mirror_state(primary, canonical, zdir)
  df <- data.frame(a = 1:2)

  quiet <- .mirror_messages(
    dw_save(df, path = file.path(primary, "s", "q.csv"), verbose = FALSE))
  expect_length(quiet, 0)
  expect_true(file.exists(file.path(canonical, "s", "q.csv")))
  expect_true(file.exists(file.path(zdir, "s", "q.csv")))

  loud <- .mirror_messages(
    dw_save(df, path = file.path(primary, "s", "l.csv"), verbose = TRUE))
  expect_true(any(grepl("Teams mirror ->", loud, fixed = TRUE)))
  expect_true(any(grepl("Z: mirror ->", loud, fixed = TRUE)))
})

test_that("REG-412: the mirrors follow dw_verbosity(FALSE) when verbose is not given", {
  primary <- local_tempdir(); canonical <- local_tempdir(); zdir <- local_tempdir()
  .mirror_state(primary, canonical, zdir)
  withr::local_options(list(dw.verbose = FALSE, dw.debug = FALSE))
  out <- .mirror_messages(
    dw_save(data.frame(a = 1), path = file.path(primary, "s", "v.csv")))
  expect_length(out, 0)
})

test_that("REG-412: a canonical write mirrors to Z: without printing when verbose = FALSE", {
  primary <- local_tempdir(); canonical <- local_tempdir(); zdir <- local_tempdir()
  .mirror_state(primary, canonical, zdir)
  out <- .mirror_messages(
    dw_save(data.frame(a = 1), path = file.path(canonical, "s", "c.csv"),
            allow_canonical_write = TRUE, verbose = FALSE))
  expect_length(out, 0)
  expect_true(file.exists(file.path(zdir, "s", "c.csv")))
})

test_that("REG-412: a failed mirror copy still warns when verbose = FALSE", {
  primary <- local_tempdir(); base <- local_tempdir(); zdir <- local_tempdir()
  blocker <- file.path(base, "blocker")
  writeLines("not a folder", blocker)
  # The canonical root lies under a file, so the Teams copy cannot be made.
  .mirror_state(primary, file.path(blocker, "canonical"), zdir)
  warns <- character()
  msgs <- withCallingHandlers(
    .mirror_messages(
      dw_save(data.frame(a = 1), path = file.path(primary, "s", "f.csv"), verbose = FALSE)),
    warning = function(w) {
      warns <<- c(warns, conditionMessage(w))
      invokeRestart("muffleWarning")
    })
  expect_length(msgs, 0)
  # The file and its sidecar each warn.
  expect_length(grep("Teams mirror FAILED", warns, fixed = TRUE), 2)
})
