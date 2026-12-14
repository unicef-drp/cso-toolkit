# The old names of renamed functions (#363) still work and warn once a
# session. Each is exported, takes the same arguments as its new name, warns
# once a session with the toolkit's envelope and then runs the new name's
# code. Documented in ?csotoolkit-deprecated. Mirror:
# python/tests/test_deprecated_names.py.

.renamed <- c(
  aggregate_data = "dw_aggregate_data", aggregate_data_v2 = "dw_aggregate_data_v2",
  apply_time_window = "dw_apply_time_window", generate_agg_footnote = "dw_generate_agg_footnote",
  generate_markdown_report = "dw_generate_markdown_report",
  process_all_csv_files = "dw_process_all_csv_files", create_sector_script = "dw_create_sector_script",
  test_scripts = "dw_test_scripts", create_profile = "dw_profile_create",
  dw_create_profile = "dw_profile_create", review_profile = "dw_profile_review",
  dw_review_profile = "dw_profile_review", dw_read_provenance = "dw_provenance_read",
  dw_diff_profile = "dw_profile_diff")

.forget_warnings <- function() {
  seen <- csotoolkit:::.dw_deprecated_seen
  rm(list = ls(seen, all.names = TRUE), envir = seen)
}

test_that("every old name is exported, documented and has an exported new name", {
  ex <- getNamespaceExports("csotoolkit")
  expect_true(all(names(.renamed) %in% ex))
  expect_true(all(.renamed %in% ex))
  # The source man/ in a checkout; the installed help under R CMD check,
  # where the tests run outside the source tree (as in test-examples.R).
  src <- testthat::test_path("..", "..")
  rd <- if (dir.exists(file.path(src, "man"))) tools::Rd_db(dir = src) else tools::Rd_db("csotoolkit")
  if (length(rd)) {
    topic <- rd[["csotoolkit-deprecated.Rd"]]
    aliases <- vapply(Filter(function(x) identical(attr(x, "Rd_tag"), "\\alias"), topic),
                      function(x) as.character(x[[1]]), "")
    expect_setequal(setdiff(aliases, "csotoolkit-deprecated"), names(.renamed))
  }
})

test_that("an old name takes the same arguments and runs the new name's code", {
  for (old in names(.renamed)) {
    f_old <- getExportedValue("csotoolkit", old)
    f_new <- getExportedValue("csotoolkit", .renamed[[old]])
    expect_identical(formals(f_old), formals(f_new), label = old)
    b <- body(f_old)
    expect_identical(b[[2]], call(".dw_deprecate_once", old, .renamed[[old]]), label = old)
    expect_identical(b[[3]], body(f_new), label = old)
    expect_identical(environment(f_old), environment(f_new), label = old)
  }
})

test_that("an old name warns once a session with the envelope", {
  .forget_warnings()
  withr::defer(.forget_warnings())
  d <- data.frame(REF_AREA = c("A", "A", "B"), TIME_PERIOD = c(2016, 2021, 2019),
                  OBS_VALUE = c(1, 2, 3))
  expect_warning(old <- apply_time_window(d, start_year = 2018, end_year = 2023, verbose = FALSE),
                 "^\\[cso_toolkit\\.apply_time_window\\] apply_time_window\\(\\) is deprecated; use dw_apply_time_window\\(\\)")
  expect_no_warning(again <- apply_time_window(d, start_year = 2018, end_year = 2023, verbose = FALSE))
  new <- dw_apply_time_window(d, start_year = 2018, end_year = 2023, verbose = FALSE)
  expect_identical(old, new)
  expect_identical(again, new)
})

test_that("each old name's warning names it and its new name", {
  for (old in names(.renamed)) {
    .forget_warnings()
    expect_warning(csotoolkit:::.dw_deprecate_once(old, .renamed[[old]]),
                   paste0("Fix: rename the call to ", .renamed[[old]], "()"), fixed = TRUE)
    expect_no_warning(csotoolkit:::.dw_deprecate_once(old, .renamed[[old]]))
  }
  .forget_warnings()
})

# A file with an old name, sourced on its own without dw_io.R: consumers
# that vendor the files source them one by one. Each such file carries a
# guarded copy of the helper the old names call. Needs the source files, so
# it skips under R CMD check, where the tests run outside the source tree.
.old_name_files <- c(
  aggregate_data = "aggregate_data.R", aggregate_data_v2 = "aggregate_data_v2.R",
  apply_time_window = "aggregate_data_v2.R", generate_agg_footnote = "aggregate_data_v2.R",
  generate_markdown_report = "generate_markdown_report.R",
  process_all_csv_files = "generate_markdown_report.R", create_sector_script = "create_sector_script.R",
  test_scripts = "test_scripts.R", create_profile = "profile_helpers.R",
  dw_create_profile = "profile_helpers.R", review_profile = "profile_helpers.R",
  dw_review_profile = "profile_helpers.R", dw_read_provenance = "dw_provenance.R",
  dw_regions = "dw_aggregate_groupings.R")

.r_source <- function() {
  src <- testthat::test_path("..", "..", "R")
  skip_if_not(file.exists(file.path(src, "dw_io.R")), "the R source files are not here (R CMD check)")
  src
}

test_that("an old name warns once, then runs, when its file is sourced on its own", {
  src <- .r_source()
  for (old in names(.old_name_files)) {
    # baseenv(), not the global environment, where load_all() can attach the
    # package's internal helpers: the file must bring its own.
    e <- new.env(parent = baseenv())
    sys.source(file.path(src, .old_name_files[[old]]), envir = e)
    warned <- character(0)
    call_it <- function() withCallingHandlers(
      tryCatch(e[[old]](), error = function(err) conditionMessage(err)),
      warning = function(w) {warned <<- c(warned, conditionMessage(w)); invokeRestart("muffleWarning")})
    err <- call_it()
    # Called with no arguments it stops on a missing one, never on the helper.
    expect_false(isTRUE(grepl("dw_deprecate_once|dw_deprecated_seen", err)), label = old)
    expect_length(grep(sprintf("^\\[cso_toolkit\\.%s\\] %s\\(\\) is deprecated", old, old), warned), 1L)
    call_it()
    expect_length(grep("is deprecated", warned), 1L)
  }
})

test_that("the copies of the deprecation helper match dw_io.R, and none empties the list", {
  src <- .r_source()
  ref <- new.env(parent = globalenv())
  sys.source(file.path(src, "dw_io.R"), envir = ref)
  for (f in unique(.old_name_files)) {
    e <- new.env(parent = globalenv())
    sys.source(file.path(src, f), envir = e)
    expect_identical(deparse(e$.dw_deprecate_once, control = NULL),
                     deparse(ref$.dw_deprecate_once, control = NULL), label = f)
    # A file loaded after another keeps the list of names that have warned.
    assign("x", TRUE, envir = e$.dw_deprecated_seen)
    sys.source(file.path(src, "dw_io.R"), envir = e)
    expect_true(isTRUE(e$.dw_deprecated_seen$x), label = f)
  }
})
