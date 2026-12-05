# generate_markdown_report: a numeric grouping column (a year) is a label in
# its summary table, not a number to format: 2019, never "2,019".

test_that("a numeric year is printed as the year in its summary table", {
  skip_if_not_installed("dplyr")
  skip_if_not_installed("readr")
  skip_if_not_installed("rlang")
  d <- withr::local_tempdir()
  f <- file.path(d, "in.csv")
  writeLines(c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE",
               "AAA,2019,ED_1,12.5", "AAA,2020,ED_1,1234.25", "BBB,2020,ED_2,7"), f)
  generate_markdown_report(f, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
                           output_path = d, verbose = FALSE)
  md <- readLines(file.path(d, "in.md"))
  by_year <- md[(which(md == "## Summary by Year") + 4):length(md)]
  expect_true(any(startsWith(by_year, "| 2019 |")))
  expect_true(any(startsWith(by_year, "| 2020 |")))
  expect_false(any(grepl("2,019|2,020", by_year)))
  # The statistics are still formatted: 1,234.25 keeps its separator.
  expect_true(any(grepl("1,234", md[which(md == "## Summary by Country"):length(md)])))
})

test_that("a missing CSV stops with the envelope", {
  skip_if_not_installed("readr")
  d <- withr::local_tempdir()
  expect_error(
    generate_markdown_report(file.path(d, "absent.csv"), "REF_AREA", "TIME_PERIOD",
                             "INDICATOR", "OBS_VALUE", output_path = d, verbose = FALSE),
    "^\\[cso_toolkit\\.generate_markdown_report\\] Input CSV not found")
  expect_false(file.exists(file.path(d, "absent.md")))
})
