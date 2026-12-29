# The use cases in examples/ run and give the agreed results (QA plan,
# section 7). Each folder examples/<letter>-<name>/ holds one task done end
# to end with the toolkit, in R (r.R), Python (python.py) and, where the
# functions exist, Stata (stata.do), with the result every version must give
# (expected.csv: two columns, step and value).
#
# Each r.R is sourced into the global environment, as Rscript would run it
# (the toolkit's session settings are global variables), from the
# repository root, with CSO_EXAMPLE_RESULT naming the file to write. The
# globals and options it leaves behind are removed afterwards. R CMD check
# runs the tests without the rest of the repository, so there they skip.
# Mirrors: python/tests/test_use_cases.py, stata/tests/test_use_cases.do.

.use_case_repo <- function() {
  repo <- normalizePath(testthat::test_path("..", "..", ".."), winslash = "/", mustWork = FALSE)
  if (!dir.exists(file.path(repo, "examples"))) testthat::skip("examples/ is not here (R CMD check)")
  repo
}

.use_case_rows <- function(path) {
  x <- utils::read.csv(path, colClasses = "character", na.strings = character())
  paste(x$step, x$value, sep = " = ")
}

.use_case_has_tag <- function(repo, tag) {
  out <- suppressWarnings(system2("git", c("-C", shQuote(repo), "rev-parse", "-q", "--verify",
                                           paste0("refs/tags/", tag)), stdout = FALSE, stderr = FALSE))
  identical(out, 0L)
}

# A warning a use case gives on purpose; any other warning fails the test.
.use_case_expected_warnings <- c(
  "f-keep-the-toolkit-current" = "is behind its target version"  # the point of step 2
)

.use_case_run <- function(repo, case) {
  result <- tempfile(fileext = ".csv")
  warned <- character()
  before <- ls(globalenv(), all.names = TRUE)
  saved <- mget(before, envir = globalenv())
  old_opts <- options()
  dw_warnings(clear = TRUE)  # a use case starts in a new session
  on.exit({
    rm(list = setdiff(ls(globalenv(), all.names = TRUE), before), envir = globalenv())
    for (n in before) assign(n, saved[[n]], envir = globalenv())
    added <- setdiff(names(options()), names(old_opts))
    options(stats::setNames(rep(list(NULL), length(added)), added))
    options(old_opts)
  }, add = TRUE)
  withr::with_dir(repo, withr::with_envvar(c(CSO_EXAMPLE_RESULT = result), {
    utils::capture.output(suppressMessages(withCallingHandlers(
      sys.source(file.path("examples", case, "r.R"), envir = globalenv()),
      warning = function(w) {
        warned <<- c(warned, conditionMessage(w))
        invokeRestart("muffleWarning")
      }
    )))
  }))
  list(result = result, warnings = warned)
}

test_that("every use case gives its expected result", {
  repo <- .use_case_repo()
  cases <- basename(dirname(Sys.glob(file.path(repo, "examples", "*", "r.R"))))
  expect_true(length(cases) > 0)
  for (case in cases) {
    if (startsWith(case, "f-") &&
        !(.use_case_has_tag(repo, "v0.14.0") && .use_case_has_tag(repo, "v0.15.0"))) {
      next  # F updates a project from v0.14.0 to v0.15.0: needs both git tags
    }
    run <- .use_case_run(repo, case)
    allowed <- .use_case_expected_warnings[case]
    unexpected <- if (is.na(allowed)) run$warnings else run$warnings[!grepl(allowed, run$warnings, fixed = TRUE)]
    expect_identical(unexpected, character(), label = paste(case, "warnings"))
    expect_identical(.use_case_rows(run$result),
                     .use_case_rows(file.path(repo, "examples", case, "expected.csv")),
                     label = case)
  }
})

test_that("the use cases call every exported function", {
  repo <- .use_case_repo()
  scripts <- Sys.glob(file.path(repo, "examples", "*", "r.R"))
  used <- unique(unlist(lapply(scripts, function(f)
    regmatches(readLines(f, warn = FALSE), gregexpr("[A-Za-z_.][A-Za-z0-9_.]*", readLines(f, warn = FALSE))))))
  exports <- getNamespaceExports("csotoolkit")
  exports <- exports[vapply(exports, function(n) is.function(getExportedValue("csotoolkit", n)), TRUE)]
  # An alias counts as its function: dw_aggregate_data is dw_aggregate_data.
  seen <- lapply(intersect(used, exports), function(n) getExportedValue("csotoolkit", n))
  covered <- vapply(exports, function(n) n %in% used ||
    any(vapply(seen, identical, TRUE, getExportedValue("csotoolkit", n))), TRUE)
  # The names removed since v0.20.0 (#363, ?csotoolkit-defunct) are stubs
  # that stop, so no example calls them.
  old_names <- c("dw_regions", "aggregate_data", "aggregate_data_v2", "apply_time_window",
                 "generate_agg_footnote", "generate_markdown_report", "process_all_csv_files",
                 "create_sector_script", "test_scripts", "create_profile", "dw_create_profile",
                 "review_profile", "dw_review_profile", "dw_read_provenance", "dw_diff_profile", "dw_api_cached")
  expect_identical(sort(setdiff(exports[!covered], old_names)), character())
})
