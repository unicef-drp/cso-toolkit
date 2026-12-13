# dw_generate_markdown_report's statistics follow Python's (step 4, decision 11,
# docs/qa-audit-2026-12-05/decisions.md):
#   1. the format: two decimals with a thousands separator, three significant
#      digits below 1 (Python's `,.2f` / `.3g`);
#   2. a missing value is not a unique case;
#   3. a summary's N counts the non-missing values;
#   4. the SD of one value, and any statistic of no value, is blank.
# The expected lines are Python's report of REPORT_INPUT, the parity
# fixture conformance/fixtures/report_input.csv.

stats_report <- function(csv) {
  skip_if_not_installed("dplyr")
  skip_if_not_installed("readr")
  skip_if_not_installed("rlang")
  d <- withr::local_tempdir(.local_envir = parent.frame())
  f <- file.path(d, "in.csv")
  writeLines(csv, f)
  dw_generate_markdown_report(f, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
                           output_path = d, verbose = FALSE)
  readLines(file.path(d, "in.md"), encoding = "UTF-8")
}

REPORT_INPUT <- c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE,SOURCE",
                  "AAA,2019,ED_1,12.5,survey", "AAA,2020,ED_1,1234.25,survey",
                  "AAA,2020,ED_2,0.004,admin", "BBB,2019,ED_1,,survey",
                  "BBB,2020,ED_2,7,admin", "CCC,2020,ED_1,-3.75,")

test_that("the variable table: Python's format, and a missing value is not a unique case", {
  md <- stats_report(REPORT_INPUT)
  for (row in c("| REF_AREA | String | 3 |  |  |  |  |",
                "| TIME_PERIOD | Numeric | 2 | 2,019.67 | 0.516 | 2,019.00 | 2,020.00 |",
                "| INDICATOR | String | 2 |  |  |  |  |",
                "| OBS_VALUE | Numeric | 5 | 250.00 | 550.25 | -3.75 | 1,234.25 |",
                "| SOURCE | String | 2 |  |  |  |  |")) {
    expect_true(row %in% md, info = row)
  }
})

test_that("the summaries: N counts non-missing values, and the SD of one value is blank", {
  md <- stats_report(REPORT_INPUT)
  for (row in c("| AAA | 3 | 415.58 | 709.01 | 0.004 | 1,234.25 |",
                "| BBB | 1 | 7.00 |  | 7.00 | 7.00 |",
                "| CCC | 1 | -3.75 |  | -3.75 | -3.75 |",
                "| 2019 | 1 | 12.50 |  | 12.50 | 12.50 |",
                "| 2020 | 4 | 309.38 | 616.60 | -3.75 | 1,234.25 |",
                "| ED_1 | 3 | 414.33 | 710.12 | -3.75 | 1,234.25 |",
                "| ED_2 | 2 | 3.50 | 4.95 | 0.004 | 7.00 |")) {
    expect_true(row %in% md, info = row)
  }
})

test_that("the preamble does not count a missing value as a unique country, year or indicator", {
  md <- stats_report(c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE",
                       "AAA,2019,ED_1,1", ",,,2", "BBB,2020,ED_2,3"))
  expect_true(all(c("- **Number of Unique Country Names**: 2",
                    "- **Number of Unique Years**: 2",
                    "- **Number of Unique Indicators**: 2") %in% md))
})

test_that("a group with no value has N 0 and blank statistics, without a warning", {
  expect_no_warning(md <- stats_report(c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE",
                                         "AAA,2019,ED_1,1", "BBB,2019,ED_1,")))
  expect_true("| BBB | 0 |  |  |  |  |" %in% md)
})

test_that("the format: large, small, zero and negative values", {
  expect_identical(.dw_report_fmt(c(12345.678, 0.5, 0.0001234, 0, -0.25, -1234.5, NA, NaN)),
                   c("12,345.68", "0.5", "0.000123", "0.00", "-0.25", "-1,234.50", "", ""))
})

# Review of #318: R read text in the value column as a string column, so a
# summary counted the text in N and gave no mean; Python reads it as missing
# (pd.to_numeric(errors = "coerce")). And floating-point noise below 1e-9 of
# the column's largest value printed differently in each language; it is 0.

test_that("text in the value column is missing in the summaries, as in Python", {
  md <- stats_report(c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE",
                       "AAA,2019,ED_1,1", "AAA,2020,ED_1,<5", "AAA,2021,ED_1,3"))
  expect_true("| AAA | 2 | 2.00 | 1.41 | 1.00 | 3.00 |" %in% md)
})

test_that("floating-point noise is zero: a zero mean, a constant column's SD", {
  expect_identical(.dw_report_stats(c(0.1, 0.2, -0.3))[["mean"]], 0)
  expect_identical(.dw_report_stats(c(12.3, 12.3, 12.3))[["sd"]], 0)
  # One value still has a blank SD; a real small value is kept.
  expect_true(is.na(.dw_report_stats(12.3)[["sd"]]))
  expect_identical(.dw_report_fmt(.dw_report_stats(c(0.001, 0.002))[["mean"]]), "0.0015")
})

# #320: R printed an infinite value as "Inf", Python as "inf".
test_that("an infinite value prints as inf and -inf, as in Python", {
  expect_identical(.dw_report_fmt(c(Inf, -Inf)), c("inf", "-inf"))
  md <- stats_report(c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE",
                       "AAA,2019,ED_1,1.5", "AAA,2020,ED_1,Inf", "BBB,2020,ED_1,-Inf"))
  expect_true("| AAA | 2 | inf |  | 1.50 | inf |" %in% md)
  expect_true("| BBB | 1 | -inf |  | -inf | -inf |" %in% md)
})
