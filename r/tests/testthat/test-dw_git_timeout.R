# dw_save's git calls give up after a timeout.
#
# Under multi-producer, dw_save asks git whether the file and its sidecar
# arrived through git (.dw_git_settled, #178), and records the branch and
# commit (.dw_git_info). R's system2() had no timeout, so a slow or hung git
# could stall a save; Python gave up after 10 s and Stata's helper after 15 s.
# All three now give up after .dw_git_timeout() seconds: 60 by default, or
# the CSO_GIT_TIMEOUT environment variable. A timeout counts as "not
# settled", so the concurrent-write check still runs (fail closed).
# Python: python/tests/test_git_timeout.py; Stata's helper:
# stata/tests/test_dw_stata_helpers.py.

git_calls <- function(f) {
  found <- list()
  walk <- function(e) {
    if (!is.call(e)) return(invisible())
    if (identical(e[[1]], as.name("system2")) && identical(e[[2]], "git"))
      found[[length(found) + 1L]] <<- e
    for (i in seq_along(e)[-1]) {
      if (identical(e[[i]], quote(expr = ))) next
      walk(e[[i]])
    }
  }
  walk(body(f))
  found
}

test_that("G1: dw_save's git calls pass a timeout", {
  ns <- environment(dw_save)
  for (fn in c(".dw_git_info", ".dw_git_settled")) {
    calls <- git_calls(get(fn, envir = ns))
    expect_gt(length(calls), 0L)
    for (cl in calls) {
      expect_true("timeout" %in% names(cl), info = fn)
      expect_identical(cl[["timeout"]], quote(.dw_git_timeout()), info = fn)
    }
  }
})

test_that("G2: the timeout is 60 s unless CSO_GIT_TIMEOUT sets a positive number", {
  withr::local_envvar(CSO_GIT_TIMEOUT = NA)
  expect_identical(.dw_git_timeout(), 60)
  withr::local_envvar(CSO_GIT_TIMEOUT = "5")
  expect_identical(.dw_git_timeout(), 5)
  # system2() ignores fractions of a second and treats 0 as no timeout, so a
  # fraction rounds up to a whole second (0.5 would otherwise disable it).
  for (frac in list(c("0.5", 1), c("2.3", 3))) {
    withr::local_envvar(CSO_GIT_TIMEOUT = frac[[1]])
    expect_identical(.dw_git_timeout(), as.numeric(frac[[2]]), info = frac[[1]])
  }
  for (bad in c("", "abc", "0", "-3", "Inf")) {
    withr::local_envvar(CSO_GIT_TIMEOUT = bad)
    expect_identical(.dw_git_timeout(), 60, info = bad)
  }
})

test_that("G3: a git that hangs is given up on, and counts as not settled", {
  skip_on_os("windows")                 # the fake git below is a shell script
  bin <- local_tempdir()
  writeLines(c("#!/bin/sh", "sleep 5", "exit 0"), file.path(bin, "git"))
  Sys.chmod(file.path(bin, "git"), "755")
  withr::local_envvar(PATH = paste(bin, Sys.getenv("PATH"), sep = .Platform$path.sep),
                      CSO_GIT_TIMEOUT = "1")
  d <- local_tempdir()
  f <- file.path(d, "x.csv")
  writeLines("a", f)
  writeLines("{}", paste0(f, ".provenance.json"))
  t0 <- Sys.time()
  expect_false(.dw_git_settled(f, paste0(f, ".provenance.json")))
  expect_identical(.dw_git_info(f)$commit, NA_character_)
  expect_lt(as.numeric(difftime(Sys.time(), t0, units = "secs")), 4.5)
})
