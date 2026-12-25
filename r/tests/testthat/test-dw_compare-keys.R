# dw_compare() stops when a `by` column is missing from a side, or when the
# `by` keys do not identify the rows of a side, as Stata's dw_compare does
# (#455). Before, R left a missing column out of the key without a message
# and joined repeated keys many to many. The keys are checked after the
# folding dw_compare() applies, since that is what it joins on. Mirror of
# python/tests/test_dw_compare_keys.py; the parity case compare_bad_keys
# checks that the three languages agree.

cur <- data.frame(REF_AREA = c("AAA", "BBB", "CCC"), TIME_PERIOD = 2020,
                  OBS_VALUE = c(1, 2.5, 3), stringsAsFactors = FALSE)
ref <- data.frame(REF_AREA = c("AAA", "BBB", "DDD"), TIME_PERIOD = 2020,
                  OBS_VALUE = c(1, 2, 4), stringsAsFactors = FALSE)
dup <- data.frame(REF_AREA = c("AAA", "AAA", "BBB"), TIME_PERIOD = 2020,
                  OBS_VALUE = c(1, 2, 3), stringsAsFactors = FALSE)
keys <- c("REF_AREA", "TIME_PERIOD")

refusal <- function(expr) {
  e <- tryCatch({force(expr); NULL}, error = identity)
  expect_false(is.null(e))
  conditionMessage(e)
}

test_that("a `by` column missing from both sides stops, naming it and each side's columns", {
  local_state()
  msg <- refusal(dw_compare(cur, ref, by = c("REF_AREA", "NO_SUCH_KEY"), verbose = FALSE))
  expect_match(msg, "^\\[cso_toolkit\\.dw_compare\\] the `by` columns are not all in both files")
  expect_match(msg, "missing from current: NO_SUCH_KEY", fixed = TRUE)
  expect_match(msg, "missing from the reference: NO_SUCH_KEY", fixed = TRUE)
  expect_match(msg, "columns of current: REF_AREA, TIME_PERIOD, OBS_VALUE", fixed = TRUE)
  expect_match(msg, "\n Why: .*\n Fix: ")
})

test_that("a `by` column missing from one side stops and names only that side", {
  local_state()
  msg <- refusal(dw_compare(cbind(cur, X = 1), ref, by = c("REF_AREA", "X"), verbose = FALSE))
  expect_match(msg, "missing from the reference: X", fixed = TRUE)
  expect_false(grepl("missing from current", msg, fixed = TRUE))
})

test_that("repeated keys stop, naming the side, the count and one key", {
  local_state()
  msg <- refusal(dw_compare(dup, ref, by = keys, verbose = FALSE))
  expect_match(msg, "the `by` keys are not unique", fixed = TRUE)
  expect_match(msg, "in current, 1 row repeats a key; for example REF_AREA = \"AAA\", TIME_PERIOD = \"2020\" is on 2 rows",
               fixed = TRUE)
  msg <- refusal(dw_compare(cur, dup, by = keys, verbose = FALSE))
  expect_match(msg, "in the reference, 1 row repeats a key", fixed = TRUE)
  msg <- refusal(dw_compare(rbind(dup, dup), dup, by = keys, verbose = FALSE))
  expect_match(msg, "in current, 4 rows repeat a key", fixed = TRUE)
  expect_match(msg, "in the reference, 1 row repeats a key", fixed = TRUE)
})

test_that("keys that repeat only after folding stop too", {
  local_state()
  # "NA" and a blank both fold to "", and so does " AAA " to "AAA".
  msg <- refusal(dw_compare(data.frame(k = c("NA", ""), v = 1:2), data.frame(k = "a", v = 1),
                            by = "k", verbose = FALSE))
  expect_match(msg, "for example k = \"\" is on 2 rows", fixed = TRUE)
  msg <- refusal(dw_compare(data.frame(k = c(" AAA ", "AAA"), v = 1:2), data.frame(k = "a", v = 1),
                            by = "k", verbose = FALSE))
  expect_match(msg, "for example k = \"AAA\" is on 2 rows", fixed = TRUE)
})

test_that("unique keys, one empty key and a first deposit still compare", {
  local_state()
  res <- dw_compare(cur, ref, by = keys, value_cols = "OBS_VALUE", verbose = FALSE)
  expect_equal(c(res$summary$added, res$summary$removed, res$summary$changed), c(1, 1, 1))
  res <- dw_compare(data.frame(k = c(NA, "a"), v = 1:2), data.frame(k = c("a", ""), v = c(2, 1)),
                    by = "k", verbose = FALSE)
  expect_equal(c(res$summary$added, res$summary$removed, res$summary$changed), c(0, 0, 0))
  res <- suppressWarnings(dw_compare(cur, NULL, by = keys, verbose = FALSE))
  expect_equal(res$summary$added, 3)
})

test_that("no `by` columns stops with the envelope", {
  local_state()
  msg <- refusal(dw_compare(cur, ref, by = character(0), verbose = FALSE))
  expect_match(msg, "^\\[cso_toolkit\\.dw_compare\\] no `by` columns were given\\.")
})

test_that("the fold trims every Unicode space and folds only the five spellings (#320)", {
  # One rule in all three languages: "" "NA" "N/A" "NULL" "." are one
  # missing value; "nan", "None" and "na" are text. R trimmed only spaces,
  # tabs and line ends, so a no-break space was a change.
  local_state()
  verdict <- function(a, b) {
    r <- dw_compare(data.frame(k = "a", v = a), data.frame(k = "a", v = b),
                    by = "k", value_cols = "v", verbose = FALSE)
    if (nrow(r$changed)) "changed" else "same"
  }
  expect_identical(verdict("x", "x\u00a0"), "same")
  expect_identical(verdict("\u3000x\t", "x"), "same")
  expect_identical(verdict("\u00a0NA", ""), "same")
  expect_identical(verdict(".", ""), "same")
  expect_identical(verdict("N/A", "NULL"), "same")
  expect_identical(verdict("nan", ""), "changed")
  expect_identical(verdict("None", ""), "changed")
  expect_identical(verdict("na", ""), "changed")
  # A key with a no-break space is the same key.
  r <- dw_compare(data.frame(k = "AGO\u00a0", v = 1), data.frame(k = "AGO", v = 1),
                  by = "k", verbose = FALSE)
  expect_equal(c(r$summary$added, r$summary$removed), c(0, 0))
})
