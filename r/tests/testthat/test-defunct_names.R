# The old names were removed in v0.20.0 (#363) and v0.21.0 (#307). Each is
# kept only as an exported stub that stops with a message naming the
# function to call (an error of class defunctError), instead of R's "could
# not find function". Documented in ?csotoolkit-defunct; the list consumers'
# updates read is conformance/removed_names.json. Mirror:
# python/tests/test_defunct_names.py.

.removed <- c(
  aggregate_data = "dw_aggregate_data", aggregate_data_v2 = "dw_aggregate_data_v2",
  apply_time_window = "dw_apply_time_window", generate_agg_footnote = "dw_generate_agg_footnote",
  generate_markdown_report = "dw_generate_markdown_report",
  process_all_csv_files = "dw_process_all_csv_files", create_sector_script = "dw_create_sector_script",
  test_scripts = "dw_test_scripts", create_profile = "dw_profile_create",
  dw_create_profile = "dw_profile_create", review_profile = "dw_profile_review",
  dw_review_profile = "dw_profile_review", dw_read_provenance = "dw_provenance_read",
  dw_diff_profile = "dw_profile_diff", dw_regions = "dw_aggregate_groupings",
  dw_api_cached = "dw_api_fetch")

.fix <- function(old) {
  if (identical(old, "dw_regions"))
    "call dw_aggregate_groupings() and pass `groupings` where you passed `taxonomy`."
  else if (identical(old, "dw_api_cached"))
    "call dw_api_fetch() with the same api and key: it reads the frozen copy, and in a reviewer session it never calls the API."
  else sprintf("rename the call to %s().", .removed[[old]])
}

.message <- function(old) {
  # dw_api_fetch() is another function, not dw_api_cached() renamed.
  other <- identical(old, "dw_api_cached")
  sprintf("[cso_toolkit.%s] %s() was removed in %s; use %s()%s.\n  Fix: %s",
          old, old, if (other) "v0.21.0" else "v0.20.0", .removed[[old]],
          if (other) "" else ", the same function under its new name", .fix(old))
}

test_that("every removed name is exported, documented and has an exported replacement", {
  ex <- getNamespaceExports("csotoolkit")
  expect_true(all(names(.removed) %in% ex))
  expect_true(all(.removed %in% ex))
  # The source man/ in a checkout; the installed help under R CMD check,
  # where the tests run outside the source tree (as in test-examples.R).
  src <- testthat::test_path("..", "..")
  rd <- if (dir.exists(file.path(src, "man"))) tools::Rd_db(dir = src) else tools::Rd_db("csotoolkit")
  if (length(rd)) {
    expect_false("csotoolkit-deprecated.Rd" %in% names(rd))
    expect_false("dw_regions.Rd" %in% names(rd))
    topic <- rd[["csotoolkit-defunct.Rd"]]
    aliases <- vapply(Filter(function(x) identical(attr(x, "Rd_tag"), "\\alias"), topic),
                      function(x) as.character(x[[1]]), "")
    expect_setequal(setdiff(aliases, "csotoolkit-defunct"), names(.removed))
  }
})

test_that("a removed name is a stub that takes anything and stops with the message", {
  for (old in names(.removed)) {
    f <- getExportedValue("csotoolkit", old)
    expect_identical(names(formals(f)), "...", label = old)
    err <- expect_error(f(data.frame(x = 1), value = "x"), class = "defunctError", label = old)
    expect_identical(conditionMessage(err), .message(old), label = old)
    expect_null(conditionCall(err), label = old)
    # Called with no arguments too: the stub never reaches the function.
    expect_error(f(), class = "defunctError", label = old)
  }
})

test_that("the message starts with the toolkit's prefix and names the replacement", {
  err <- expect_error(aggregate_data_v2(), class = "defunctError")
  expect_match(conditionMessage(err),
               "^\\[cso_toolkit\\.aggregate_data_v2\\] aggregate_data_v2\\(\\) was removed in v0\\.20\\.0; use dw_aggregate_data_v2\\(\\)")
  err <- expect_error(dw_regions(), class = "defunctError")
  expect_match(conditionMessage(err), "pass `groupings` where you passed `taxonomy`", fixed = TRUE)
  # An ordinary error handler catches it.
  expect_identical(tryCatch(apply_time_window(), error = function(e) "caught"), "caught")
})

# The files with a stub. Each carries a guarded copy of the helper the stubs
# call, so a stub stops with its message without dw_io.R. Needs the source
# files, so it skips under R CMD check, where the tests run outside the
# source tree.
.stub_files <- c(
  aggregate_data = "aggregate_data.R", aggregate_data_v2 = "aggregate_data_v2.R",
  apply_time_window = "aggregate_data_v2.R", generate_agg_footnote = "aggregate_data_v2.R",
  generate_markdown_report = "generate_markdown_report.R",
  process_all_csv_files = "generate_markdown_report.R", create_sector_script = "create_sector_script.R",
  test_scripts = "test_scripts.R", create_profile = "profile_helpers.R",
  dw_create_profile = "profile_helpers.R", review_profile = "profile_helpers.R",
  dw_review_profile = "profile_helpers.R", dw_read_provenance = "dw_provenance.R",
  dw_diff_profile = "dw_io.R", dw_regions = "dw_aggregate_groupings.R",
  dw_api_cached = "dw_api.R")

.r_source <- function() {
  src <- testthat::test_path("..", "..", "R")
  skip_if_not(file.exists(file.path(src, "dw_io.R")), "the R source files are not here (R CMD check)")
  src
}

test_that("a stub stops with its message from its own file, without dw_io.R", {
  src <- .r_source()
  expect_setequal(names(.stub_files), names(.removed))
  for (old in names(.stub_files)) {
    # baseenv(), not the global environment, where load_all() can attach the
    # package's internal helpers: the file must bring its own.
    e <- new.env(parent = baseenv())
    sys.source(file.path(src, .stub_files[[old]]), envir = e)
    err <- expect_error(e[[old]](), class = "defunctError", label = old)
    expect_identical(conditionMessage(err), .message(old), label = old)
  }
})

test_that("the copies of the stop helper match dw_io.R", {
  src <- .r_source()
  ref <- new.env(parent = globalenv())
  sys.source(file.path(src, "dw_io.R"), envir = ref)
  for (f in setdiff(unique(.stub_files), "dw_io.R")) {
    e <- new.env(parent = globalenv())
    sys.source(file.path(src, f), envir = e)
    expect_identical(deparse(e$.dw_defunct, control = NULL),
                     deparse(ref$.dw_defunct, control = NULL), label = f)
  }
  # Nothing is left of the deprecation helpers.
  for (f in list.files(src, pattern = "[.]R$", full.names = TRUE)) {
    txt <- readLines(f, warn = FALSE)
    expect_false(any(grepl(".dw_deprecate_once|.dw_deprecated_seen", txt)), label = basename(f))
  }
})

test_that("the stubs follow conformance/removed_names.json", {
  path <- testthat::test_path("..", "..", "..", "conformance", "removed_names.json")
  skip_if_not(file.exists(path), "conformance/removed_names.json is not here (R CMD check)")
  spec <- jsonlite::fromJSON(path, simplifyVector = FALSE)$removed
  r_rows <- Filter(function(x) "r" %in% unlist(x$languages), spec)
  table <- vapply(r_rows, function(x) x$replacement, "")
  names(table) <- vapply(r_rows, function(x) x$name, "")
  expect_identical(table[order(names(table))], .removed[order(names(.removed))])
  for (x in r_rows) expect_identical(x$removed_in, if (x$name == "dw_api_cached") "0.21.0" else "0.20.0", label = x$name)
})
