# dw_apply_time_window(): each country's latest year if it falls in the window
# (bounds inclusive, the first of tied rows), exempt countries kept whatever
# their year, excluded countries dropped, and every user column kept.
# Mirrors python/tests/test_apply_time_window.py (QA revisit,
# apis-aggregation-vendoring gaps 8 and 9). Window 2016-2020:
#
#   AAA 2015, 2019  -> 2019 (latest, inside)
#   BBB 2018, 2021  -> dropped: the latest year is outside, even though
#                      2018 is inside
#   CCC 2013        -> kept: exempt
#   DDD 2019        -> dropped: excluded
#   EEE 2016        -> kept: the lower bound is inclusive
#   FFF 2020, 2020  -> the first of the two rows: the upper bound is
#                      inclusive and ties keep the first
#   GGG 2015        -> dropped: before the window

tw_example <- function() {
  data.frame(
    REF_AREA    = c("AAA", "AAA", "BBB", "BBB", "CCC", "DDD", "EEE", "FFF", "FFF", "GGG"),
    TIME_PERIOD = c(2015, 2019, 2018, 2021, 2013, 2019, 2016, 2020, 2020, 2015),
    OBS_VALUE   = c(1, 2, 3, 4, 5, 6, 7, 8, 9, 10),
    `_note`     = letters[1:10],
    `.note`     = LETTERS[1:10],
    check.names = FALSE, stringsAsFactors = FALSE
  )
}

tw <- function(d = tw_example(), ...) {
  out <- as.data.frame(dw_apply_time_window(d, start_year = 2016, end_year = 2020,
                                         exemptions = "CCC", exclusions = "DDD",
                                         verbose = FALSE, ...))
  out[order(out$REF_AREA), , drop = FALSE]
}

test_that("the latest year in the window, exempt kept, excluded dropped, ties keep the first", {
  out <- tw()
  expect_identical(out$REF_AREA, c("AAA", "CCC", "EEE", "FFF"))
  expect_identical(out$TIME_PERIOD, c(2019, 2013, 2016, 2020))
  expect_identical(out$OBS_VALUE, c(2, 5, 7, 8))
})

test_that("every user column is kept, and no helper column is added", {
  out <- tw()
  expect_identical(names(out), names(tw_example()))
  expect_identical(out$`_note`, c("b", "e", "g", "h"))
  expect_identical(out$`.note`, c("B", "E", "G", "H"))
})

test_that("other column names, and years given as text, work the same", {
  d <- tw_example()
  names(d)[1:2] <- c("iso3", "year")
  d$year <- as.character(d$year)
  out <- as.data.frame(dw_apply_time_window(d, country_col = "iso3", time_col = "year",
                                         start_year = 2016, end_year = 2020,
                                         exemptions = "CCC", exclusions = "DDD",
                                         verbose = FALSE))
  out <- out[order(out$iso3), ]
  expect_identical(out$iso3, c("AAA", "CCC", "EEE", "FFF"))
  expect_identical(out$OBS_VALUE, c(2, 5, 7, 8))
})

test_that("without exemptions an out-of-window country is dropped", {
  out <- as.data.frame(dw_apply_time_window(tw_example(), start_year = 2016, end_year = 2020,
                                         verbose = FALSE))
  expect_identical(sort(unique(out$REF_AREA)), c("AAA", "DDD", "EEE", "FFF"))
})

# ---- Fractional and non-numeric years (decided 2026-12-05: Python follows R) ----
# The window test uses the year rounded down; the ranking uses the year as
# given, so 2019.8 beats 2019.2. A year that is not a number ranks last, and
# an exempt country whose only year is not a number is kept.

test_that("fractional years: rounded down for the window, ranked as given", {
  d <- data.frame(REF_AREA = c("HHH", "HHH", "III", "JJJ"),
                  TIME_PERIOD = c(2019.2, 2019.8, 2015.9, 2020.5),
                  OBS_VALUE = c(1, 2, 3, 4), stringsAsFactors = FALSE)
  out <- as.data.frame(dw_apply_time_window(d, start_year = 2016, end_year = 2020,
                                         verbose = FALSE))
  expect_identical(out$REF_AREA, c("HHH", "JJJ"))
  expect_identical(out$TIME_PERIOD, c(2019.8, 2020.5))
})

test_that("a year that is not a number ranks last; an exempt country keeps it", {
  d <- data.frame(REF_AREA = c("AAA", "KKK", "LLL", "MMM", "MMM"),
                  TIME_PERIOD = c("2019", "unknown", "unknown", "2018", "unknown"),
                  OBS_VALUE = c(1, 2, 3, 4, 5), stringsAsFactors = FALSE)
  out <- suppressWarnings(as.data.frame(dw_apply_time_window(
    d, start_year = 2016, end_year = 2020, exemptions = "KKK", verbose = FALSE)))
  out <- out[order(out$REF_AREA), ]
  expect_identical(out$REF_AREA, c("AAA", "KKK", "MMM"))
  expect_identical(out$OBS_VALUE, c(1, 2, 4))
})
