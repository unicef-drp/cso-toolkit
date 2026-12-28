# dw_compare degenerate-case handling: warn (don't crash / don't silently
# report a mass delta) when a side is empty or the reference is absent.

test_that("dw_compare warns and reports all-added when reference is empty", {
  local_state()
  cur <- data.frame(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(1, 2),
                    stringsAsFactors = FALSE)
  ref <- cur[0, , drop = FALSE]
  expect_warning(
    res <- dw_compare(cur, ref, by = "REF_AREA"),
    "reference.*empty"
  )
  expect_equal(res$summary$added, 2)
  expect_equal(res$summary$removed, 0)
})

test_that("dw_compare warns and reports all-removed when current is empty", {
  local_state()
  ref <- data.frame(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(1, 2),
                    stringsAsFactors = FALSE)
  cur <- ref[0, , drop = FALSE]
  expect_warning(
    res <- dw_compare(cur, ref, by = "REF_AREA"),
    "current.*empty"
  )
  expect_equal(res$summary$added, 0)
  expect_equal(res$summary$removed, 2)
})

test_that("dw_compare treats a missing reference path as a first deposit", {
  local_state()
  cur <- data.frame(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(1, 2),
                    stringsAsFactors = FALSE)
  missing_ref <- file.path(local_tempdir(), "no_such_reference.csv")
  expect_warning(
    res <- dw_compare(cur, missing_ref, by = "REF_AREA"),
    "[cso_toolkit.dw_compare] `reference` is empty", fixed = TRUE
  )
  expect_equal(res$summary$added, 2)
  expect_equal(res$summary$removed, 0)
})

test_that("a missing current path still stops, with dw_use's envelope", {
  # #320: only a missing *reference* is a first deposit. A missing current
  # file is an error in the pipeline, not an empty side.
  local_state()
  ref <- data.frame(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(1, 2),
                    stringsAsFactors = FALSE)
  missing_cur <- file.path(local_tempdir(), "no_such_current.csv")
  err <- tryCatch(dw_compare(missing_cur, ref, by = "REF_AREA", verbose = FALSE),
                  error = function(e) e)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_use")
  expect_match(conditionMessage(err), "no_such_current.csv", fixed = TRUE)
})

test_that("dw_compare does not warn on a normal non-empty comparison", {
  local_state()
  cur <- data.frame(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(1, 2),
                    stringsAsFactors = FALSE)
  ref <- data.frame(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(1, 9),
                    stringsAsFactors = FALSE)
  expect_no_warning(
    res <- dw_compare(cur, ref, by = "REF_AREA",
                      numeric_value_cols = "OBS_VALUE")
  )
  expect_equal(res$summary$changed, 1)
})

test_that("dw_compare stops when both sides are empty/NULL", {
  local_state()
  err <- tryCatch(dw_compare(NULL, NULL, by = "REF_AREA"), error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_compare")
  expect_match(conditionMessage(err), "both `current` and `reference` are empty", fixed = TRUE)
})

test_that("a side with no columns, data.frame(), is treated like NULL", {
  # Review of #314: only a NULL side took the other side's columns, so
  # data.frame() warned "empty" and then stopped on "no `by` column".
  local_state()
  cur <- data.frame(REF_AREA = c("AGO", "BFA"), OBS_VALUE = c(1, 2),
                    stringsAsFactors = FALSE)
  expect_warning(res <- dw_compare(cur, data.frame(), by = "REF_AREA"),
                 "reference.*empty")
  expect_equal(c(res$summary$added, res$summary$removed), c(2, 0))
  expect_warning(res <- dw_compare(data.frame(), cur, by = "REF_AREA"),
                 "current.*empty")
  expect_equal(c(res$summary$added, res$summary$removed), c(0, 2))
  err <- tryCatch(dw_compare(data.frame(), NULL, by = "REF_AREA"), error = identity)
  expect_envelope(err, function_name = "dw_compare")
  expect_match(conditionMessage(err), "both `current` and `reference` are empty", fixed = TRUE)
})

test_that("REG-399: a double column matches an integer column of the same values", {
  # Python wrote 2020.0 as "2020.0"; R writes "2020". This pins R's side.
  local_state()
  cur <- data.frame(TIME_PERIOD = c(2020, 2021), OBS_VALUE = c(1, 2.5), x = c(0.1 + 0.2, 1))
  ref <- data.frame(TIME_PERIOD = c(2020L, 2021L), OBS_VALUE = c(1L, 2L), x = c(0.3, 1))
  res <- dw_compare(cur, ref, by = "TIME_PERIOD", value_cols = c("OBS_VALUE", "x"))
  expect_equal(c(res$summary$added, res$summary$removed, res$summary$changed), c(0, 0, 1))
  expect_identical(as.character(res$changed$TIME_PERIOD), "2021")
})

test_that("only a missing reference is a first deposit; one that cannot be read stops (#320)", {
  # Until #320 any reference that dw_use() could not read was a first
  # deposit, so a damaged deposit reported every current row as added.
  local_state()
  d <- local_tempdir()
  cur <- data.frame(k = c("a", "b"), v = c("1", "2"), stringsAsFactors = FALSE)
  unreadable <- function(ref) {
    err <- tryCatch(suppressWarnings(dw_compare(cur, ref, by = "k", verbose = FALSE)),
                    error = function(e) e)
    expect_s3_class(err, "error")
    expect_envelope(err, function_name = "dw_compare")
    expect_match(conditionMessage(err), "the reference file exists but cannot be read", fixed = TRUE)
    expect_match(conditionMessage(err), "Only a missing reference is a first deposit.", fixed = TRUE)
    err
  }
  zero <- file.path(d, "zero.csv")
  file.create(zero)
  expect_match(conditionMessage(unreadable(zero)), "no columns", fixed = TRUE)
  folder <- file.path(d, "folder.csv")
  dir.create(folder)
  unreadable(folder)
  bad <- file.path(d, "bad.csv")
  writeBin(as.raw(c(charToRaw("k,v\na,"), 0xff, 0xfe, charToRaw("\nb,2\n"))), bad)
  expect_match(conditionMessage(unreadable(bad)), "not UTF-8", fixed = TRUE)
  # A header with no rows is a file that reads: an empty reference.
  header <- file.path(d, "header.csv")
  writeLines("k,v", header)
  expect_warning(res <- dw_compare(cur, header, by = "k", verbose = FALSE),
                 "treating as a first deposit", fixed = TRUE)
  expect_equal(res$summary$added, 2)
})

test_that("the first-deposit warning says the file is missing, and why", {
  local_state()
  cur <- data.frame(k = c("a", "b"), v = c("1", "2"), stringsAsFactors = FALSE)
  missing_ref <- file.path(local_tempdir(), "no_such_reference.csv")
  expect_warning(dw_compare(cur, missing_ref, by = "k", verbose = FALSE),
                 "`reference` is empty (no file: [cso_toolkit.dw_use] File not found", fixed = TRUE)
  # dw_use()'s not-found error has a class of its own, which dw_compare() tests.
  err <- tryCatch(dw_use(missing_ref, verbose = FALSE), error = identity)
  expect_s3_class(err, "cso_toolkit_not_found")
  expect_envelope(err, function_name = "dw_use")
})

test_that("a current file that is not UTF-8 stops with the envelope", {
  local_state()
  d <- local_tempdir()
  bad <- file.path(d, "bad_current.csv")
  writeBin(as.raw(c(charToRaw("k,v\na,"), 0xff, charToRaw("\nb,2\n"))), bad)
  ref <- data.frame(k = c("a", "b"), v = c("1", "2"), stringsAsFactors = FALSE)
  # dw_use() itself warns that the string is invalid; the stop is the point.
  err <- tryCatch(suppressWarnings(dw_compare(bad, ref, by = "k", verbose = FALSE)), error = identity)
  expect_envelope(err, function_name = "dw_compare")
  expect_match(conditionMessage(err), "column `v` holds text that is not UTF-8", fixed = TRUE)
})
