# REG-411: dw_profile_review() and dw_test_scripts() took verbose = TRUE and
# printed after dw_verbosity(FALSE). With verbose left out they now follow
# the session (getOption("dw.verbose")); verbose = TRUE still overrides it.
# dw_nestweight() already followed it and is checked alongside.
# Mirror: python/tests/test_verbosity_defaults.py.

.printed <- function(expr) {
  msgs <- character()
  # invisible(): capture.output() would also record an auto-printed result.
  out <- utils::capture.output(withCallingHandlers(
    invisible(expr),
    message = function(m) {
      msgs <<- c(msgs, conditionMessage(m))
      invokeRestart("muffleMessage")
    }
  ))
  c(out, msgs)
}

test_that("REG-411: verbose left out follows the session; TRUE overrides it", {
  d <- withr::local_tempdir()
  profile <- dw_profile_create("proj-x", output_path = d, verbose = FALSE)
  scripts <- file.path(d, "scripts")
  dir.create(scripts)
  writeLines("x <- 1", file.path(scripts, "a.R"))
  data <- data.frame(v = c(1, NA, 3), s = c("a", "a", "b"), w = c(1, 1, 1))
  calls <- list(
    dw_profile_review = function(...) dw_profile_review(profile, ...),
    dw_test_scripts = function(...) dw_test_scripts(scripts, ...),
    dw_nestweight = function(...) dw_nestweight(data, "v", "s", weight = "w", ...)
  )
  for (fn in names(calls)) {
    withr::with_options(list(dw.verbose = FALSE, dw.debug = FALSE), {
      expect_length(.printed(calls[[fn]]()), 0)
      expect_gt(length(.printed(calls[[fn]](verbose = TRUE))), 0)
    })
    withr::with_options(list(dw.verbose = TRUE, dw.debug = FALSE), {
      expect_gt(length(.printed(calls[[fn]]())), 0)
    })
  }
})
