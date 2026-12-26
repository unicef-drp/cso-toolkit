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
#                      inclusive and ties keep the first (with a warning,
#                      #456: data order picked the row)
#   GGG 2015        -> dropped: before the window

TIE <- "more than one row in their latest year"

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
  expect_warning(out <- dw_apply_time_window(d, start_year = 2016, end_year = 2020,
                                             exemptions = "CCC", exclusions = "DDD",
                                             verbose = FALSE, ...),
                 TIE, fixed = TRUE)
  out <- as.data.frame(out)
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
  expect_warning(out <- dw_apply_time_window(d, country_col = "iso3", time_col = "year",
                                             start_year = 2016, end_year = 2020,
                                             exemptions = "CCC", exclusions = "DDD",
                                             verbose = FALSE),
                 TIE, fixed = TRUE)
  out <- as.data.frame(out)
  out <- out[order(out$iso3), ]
  expect_identical(out$iso3, c("AAA", "CCC", "EEE", "FFF"))
  expect_identical(out$OBS_VALUE, c(2, 5, 7, 8))
})

test_that("without exemptions an out-of-window country is dropped", {
  expect_warning(out <- dw_apply_time_window(tw_example(), start_year = 2016, end_year = 2020,
                                             verbose = FALSE),
                 TIE, fixed = TRUE)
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

# ---- by: one row per series, and the warning (#456) ----
# Several series per country: indicators X and Y, each with its own latest
# year, and BBB's X by sex, a female and a male row in 2017 and in 2022.
# Window 2015-2023. The same rows as conformance/fixtures/time_window_by_input.csv.

by_example <- function() {
  data.frame(
    REF_AREA    = c("AAA", "AAA", "AAA", "AAA", "BBB", "BBB", "BBB", "BBB", "BBB", "CCC", "CCC"),
    INDICATOR   = c("X", "X", "Y", "Y", "X", "X", "X", "X", "Y", "X", "X"),
    SEX         = c("_T", "_T", "_T", "_T", "F", "M", "F", "M", "_T", "_T", "_T"),
    TIME_PERIOD = c(2018, 2021, 2019, 2020, 2017, 2017, 2022, 2022, 2012, 2024, 2016),
    OBS_VALUE   = 1:11,
    stringsAsFactors = FALSE
  )
}

# The toolkit warnings a call gives, and its result.
tw_warnings <- function(...) {
  w <- character(0)
  out <- withCallingHandlers(dw_apply_time_window(..., verbose = FALSE), warning = function(c) {
    w <<- c(w, conditionMessage(c))
    invokeRestart("muffleWarning")
  })
  list(out = as.data.frame(out), warnings = w)
}

test_that("the issue's example: by keeps the latest year of each indicator", {
  d <- data.frame(REF_AREA = "AAA", INDICATOR = c("X", "X", "Y", "Y"),
                  TIME_PERIOD = c(2018, 2021, 2019, 2020), OBS_VALUE = 1:4)
  expect_no_warning(out <- dw_apply_time_window(d, start_year = 2015, end_year = 2023,
                                                by = "INDICATOR", verbose = FALSE))
  expect_identical(as.data.frame(out)$OBS_VALUE, c(2L, 4L))
  # Without by, Y was dropped with no message; now a warning says so
  r <- tw_warnings(d, start_year = 2015, end_year = 2023)
  expect_identical(r$out$OBS_VALUE, 2L)
  expect_length(r$warnings, 1)
  expect_match(r$warnings, "1 group(s) hold more than one INDICATOR (for example AAA)", fixed = TRUE)
})

test_that("by INDICATOR and SEX: one row per series, in data order, no warning", {
  expect_no_warning(out <- dw_apply_time_window(by_example(), start_year = 2015, end_year = 2023,
                                                by = c("INDICATOR", "SEX"), verbose = FALSE))
  out <- as.data.frame(out)
  expect_identical(names(out), names(by_example()))
  expect_identical(paste(out$REF_AREA, out$INDICATOR, out$SEX, out$TIME_PERIOD),
                   c("AAA X _T 2021", "AAA Y _T 2020", "BBB X F 2022", "BBB X M 2022"))
})

test_that("one warning per call, naming each signal and an example group", {
  r <- tw_warnings(by_example(), start_year = 2015, end_year = 2023)
  expect_identical(r$out$OBS_VALUE, c(2L, 7L))
  expect_length(r$warnings, 1)
  expect_match(r$warnings, "Only one row is kept per REF_AREA,", fixed = TRUE)
  expect_match(r$warnings, "2 group(s) hold more than one INDICATOR (for example AAA)", fixed = TRUE)
  expect_match(r$warnings, "1 kept group(s) have more than one row in their latest year", fixed = TRUE)
  expect_match(r$warnings, "(for example BBB)", fixed = TRUE)
  expect_match(r$warnings, "Fix: name the columns", fixed = TRUE)
  # by INDICATOR leaves BBB's 2022 female and male rows tied
  r <- tw_warnings(by_example(), start_year = 2015, end_year = 2023, by = "INDICATOR")
  expect_identical(r$out$OBS_VALUE, c(2L, 4L, 7L))
  expect_length(r$warnings, 1)
  expect_match(r$warnings, "per combination of REF_AREA, INDICATOR,", fixed = TRUE)
  expect_match(r$warnings, "(for example BBB/X)", fixed = TRUE)
  expect_false(grepl("more than one INDICATOR", r$warnings, fixed = TRUE))
})

test_that("exemptions and exclusions still apply by country", {
  out <- tw_warnings(by_example(), start_year = 2015, end_year = 2023,
                     by = c("INDICATOR", "SEX"), exemptions = "CCC", exclusions = "AAA")
  expect_identical(out$warnings, character(0))
  expect_identical(paste(out$out$REF_AREA, out$out$INDICATOR, out$out$SEX, out$out$TIME_PERIOD),
                   c("BBB X F 2022", "BBB X M 2022", "CCC X _T 2024"))
})

test_that("a tie in a group that is dropped, or no INDICATOR column, gives no warning", {
  d <- data.frame(REF_AREA = c("AAA", "ZZZ", "ZZZ"), TIME_PERIOD = c(2019, 2010, 2010),
                  OBS_VALUE = 1:3)
  expect_no_warning(out <- dw_apply_time_window(d, start_year = 2015, end_year = 2023,
                                                verbose = FALSE))
  expect_identical(as.data.frame(out)$REF_AREA, "AAA")
  # An exempt country keeps its tied latest year, so that tie is reported
  expect_warning(dw_apply_time_window(d, start_year = 2015, end_year = 2023,
                                      exemptions = "ZZZ", verbose = FALSE),
                 TIE, fixed = TRUE)
})

test_that("a missing by value is a group of its own; the country in by is ignored", {
  d <- data.frame(REF_AREA = "AAA", INDICATOR = "X", SEX = c(NA, "F", NA),
                  TIME_PERIOD = c(2019, 2020, 2018), OBS_VALUE = 1:3, stringsAsFactors = FALSE)
  expect_no_warning(out <- dw_apply_time_window(d, start_year = 2015, end_year = 2023,
                                                by = c("REF_AREA", "SEX"), verbose = FALSE))
  expect_identical(as.data.frame(out)$OBS_VALUE, c(1L, 2L))
})

test_that("by refuses a column that is not there, and the time column", {
  expect_error(dw_apply_time_window(by_example(), start_year = 2015, end_year = 2023,
                                    by = "NOPE", verbose = FALSE),
               "Column(s) 'NOPE' (passed as `by`) not found in data", fixed = TRUE)
  expect_error(dw_apply_time_window(by_example(), start_year = 2015, end_year = 2023,
                                    by = c("INDICATOR", "TIME_PERIOD"), verbose = FALSE),
               "cannot also be groups", fixed = TRUE)
  expect_error(dw_apply_time_window(by_example(), country_col = "iso3", start_year = 2015,
                                    end_year = 2023, verbose = FALSE),
               "Column(s) 'iso3' (passed as `country_col`) not found in data", fixed = TRUE)
})
