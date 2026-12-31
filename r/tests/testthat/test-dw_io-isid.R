test_that("dw_isid passes on unique keys", {
  df <- data.frame(REF_AREA = c("AGO", "BFA", "CIV"), value = c(1, 2, 3))
  expect_true(dw_isid(df, keys = "REF_AREA"))
})

test_that("dw_isid passes silently on empty data frame", {
  df <- data.frame(REF_AREA = character(0), value = numeric(0))
  expect_true(dw_isid(df, keys = "REF_AREA"))
})

test_that("dw_isid passes on composite keys", {
  df <- data.frame(
    REF_AREA = c("AGO", "AGO", "BFA"),
    SEX      = c("F",   "M",   "F"),
    value    = c(1, 2, 3)
  )
  expect_true(dw_isid(df, keys = c("REF_AREA", "SEX")))
})

test_that("dw_isid errors on duplicate rows with the standard envelope", {
  df <- data.frame(REF_AREA = c("AGO", "AGO", "BFA"), value = c(1, 1, 2))
  err <- tryCatch(dw_isid(df, keys = "REF_AREA", where = "test"),
                  error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_isid")
  expect_match(conditionMessage(err), "duplicate row")
})

test_that("dw_isid counts two missing (NA) keys as duplicates", {
  # QA audit io-core gap 18; the parity case isid_keys checks it too.
  df <- data.frame(REF_AREA = c("AGO", NA, NA), value = 1:3)
  err <- tryCatch(dw_isid(df, keys = "REF_AREA", where = "test"),
                  error = identity)
  expect_envelope(err, function_name = "dw_isid")
  expect_match(conditionMessage(err), "2 duplicate row(s)", fixed = TRUE)
})

test_that("dw_isid errors when keys are missing from data", {
  df <- data.frame(a = 1:3, b = 4:6)
  err <- tryCatch(dw_isid(df, keys = "missing_col", where = "test"),
                  error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_isid")
  expect_match(conditionMessage(err), "missing_col")
})

# The check asks first whether any key is repeated, and looks for the rows only
# then (#708). The answers and the message stay those of grouping the rows.
isid_says <- function(df, keys) tryCatch(dw_isid(df, keys, where = "test", verbose = FALSE), error = conditionMessage)

test_that("dw_isid says which rows are repeated, in the same words for every kind of table", {
  df <- data.frame(REF_AREA = c("AGO", "BFA", "AGO"), value = 1:3)
  says <- paste0("[cso_toolkit.dw_isid] KEYS_NOT_UNIQUE: (test) 2 duplicate row(s) on key (REF_AREA).\n First duplicates:\n",
    paste(utils::capture.output(print(tibble::as_tibble(df)[c(1, 3), ])), collapse = "\n"),
    "\n Fix: deduplicate before saving (`df <- dplyr::distinct(df, REF_AREA, .keep_all = TRUE)`) or extend the key set so the rows become unique.")
  expect_identical(isid_says(df, "REF_AREA"), says)
  expect_identical(isid_says(tibble::as_tibble(df), "REF_AREA"), says)
  expect_identical(isid_says(data.table::as.data.table(df), "REF_AREA"), says)
  expect_identical(isid_says(dplyr::group_by(df, value), "REF_AREA"), says)
})

test_that("dw_isid compares list columns, dates with a time, missing values and encodings", {
  two <- function(...) { d <- data.frame(value = 1:3); d$key <- list(...)[[1]]; isid_says(d, "key") }
  expect_match(two(list(1, 1, 2:3)), "2 duplicate row(s)", fixed = TRUE)
  expect_true(two(list(1, "1", 2:3)))
  expect_match(two(as.POSIXlt(c("2020-01-01", "2020-01-01", "2021-01-01"), tz = "UTC")), "2 duplicate row(s)", fixed = TRUE)
  expect_match(two(c(NA, 1, NA)), "2 duplicate row(s)", fixed = TRUE)
  expect_true(two(c(NA, NaN, 1)))
  e <- "\u00e9"
  expect_match(two(c(e, iconv(e, "UTF-8", "latin1"), "e")), "2 duplicate row(s)", fixed = TRUE)
})
