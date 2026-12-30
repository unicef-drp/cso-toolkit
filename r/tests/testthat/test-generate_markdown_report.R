# dw_generate_markdown_report: a numeric grouping column (a year) is a label in
# its summary table, not a number to format: 2019, never "2,019".

test_that("a numeric year is printed as the year in its summary table", {
  skip_if_not_installed("dplyr")
  skip_if_not_installed("readr")
  skip_if_not_installed("rlang")
  d <- withr::local_tempdir()
  f <- file.path(d, "in.csv")
  writeLines(c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE",
               "AAA,2019,ED_1,12.5", "AAA,2020,ED_1,1234.25", "BBB,2020,ED_2,7"), f)
  dw_generate_markdown_report(f, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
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
    dw_generate_markdown_report(file.path(d, "absent.csv"), "REF_AREA", "TIME_PERIOD",
                             "INDICATOR", "OBS_VALUE", output_path = d, verbose = FALSE),
    "^\\[cso_toolkit\\.dw_generate_markdown_report\\] FILE_NOT_FOUND: Input CSV not found")
  expect_false(file.exists(file.path(d, "absent.md")))
})

# ---- Lined up with python/tests/test_generate_markdown_report.py (QA
# revisit, apis-aggregation-vendoring gaps 54-56) ----
# The statistics themselves (format, NA in unique counts, the summary N, the
# SD of one value) follow Python since step 4, decision 11: see
# test-generate_markdown_report-stats.R.

MD_CSV <- c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE",
            "AAA,2019,ED_1,10", "AAA,2020,ED_1,20", "BBB,2020,ED_2,30")

md_report <- function(d, ..., csv = MD_CSV, name = "in.csv", output_path = d) {
  f <- file.path(d, name)
  writeLines(csv, f)
  dw_generate_markdown_report(f, ..., output_path = output_path, verbose = FALSE)
  readLines(file.path(if (is.null(output_path)) "." else output_path,
                      sub("\\.csv$", ".md", name)))
}

test_that("the preamble counts, the variable names and types, and the three sections", {
  skip_if_not_installed("readr")
  d <- withr::local_tempdir()
  md <- md_report(d, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE")
  expect_true(all(c("- **Filename**: in.csv",
                    "- **Number of Observations**: 3",
                    "- **Number of Unique Country Names**: 2",
                    "- **Number of Unique Years**: 2",
                    "- **Number of Unique Indicators**: 2",
                    "- **Number of Variables in the Database**: 4") %in% md))
  for (p in c("| REF_AREA | String | 2 |", "| TIME_PERIOD | Numeric | 2 |",
              "| INDICATOR | String | 2 |", "| OBS_VALUE | Numeric | 3 |")) {
    expect_true(any(startsWith(md, p)), info = p)
  }
  expect_identical(grep("^## ", md, value = TRUE),
                   c("## General Preamble", "## Variable Details Preamble", "## Summary by Country",
                     "## Summary by Year", "## Summary by Indicator"))
})

test_that("an absent country, year or indicator column gives N/A and no section", {
  skip_if_not_installed("readr")
  d <- withr::local_tempdir()
  md <- md_report(d, "ISO3", "TIME_PERIOD", "IND", "OBS_VALUE")
  expect_true("- **Number of Unique Country Names**: N/A" %in% md)
  expect_true("- **Number of Unique Indicators**: N/A" %in% md)
  expect_identical(grep("^## Summary", md, value = TRUE), "## Summary by Year")
})

test_that("an absent value column warns with the envelope and skips the summaries", {
  skip_if_not_installed("readr")
  d <- withr::local_tempdir()
  msgs <- character(0)
  md <- withCallingHandlers(
    md_report(d, "REF_AREA", "TIME_PERIOD", "INDICATOR", "nope"),
    warning = function(w) { msgs <<- c(msgs, conditionMessage(w)); invokeRestart("muffleWarning") })
  expect_length(msgs, 3)
  for (m in msgs) expect_envelope(m, "dw_generate_markdown_report")
  expect_match(msgs[1], "Column 'nope' not found in data. Skipping summary statistics for 'REF_AREA'.",
               fixed = TRUE)
  expect_match(msgs[1], "the data have these columns: REF_AREA, TIME_PERIOD, INDICATOR, OBS_VALUE", fixed = TRUE)
  expect_true("- **Number of Observations**: 3" %in% md)
  expect_false(any(grepl("^## Summary", md)))
})

test_that("the report goes to the working folder by default, and a missing output folder is created", {
  skip_if_not_installed("readr")
  d <- withr::local_tempdir()
  withr::local_dir(d)
  md <- md_report(d, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE", output_path = NULL)
  expect_true(file.exists(file.path(d, "in.md")))
  out <- file.path(d, "new", "sub")
  md <- md_report(d, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE", output_path = out)
  expect_true("- **Number of Observations**: 3" %in% md)
})

test_that("dw_process_all_csv_files writes one report per .csv in the folder, not below it", {
  skip_if_not_installed("readr")
  d <- withr::local_tempdir()
  src <- file.path(d, "src"); out <- file.path(d, "out")
  dir.create(file.path(src, "sub"), recursive = TRUE); dir.create(out)
  for (f in c("a.csv", "b.csv", "a.csv.bak", "notes.txt", file.path("sub", "c.csv"))) writeLines(MD_CSV, file.path(src, f))
  dw_process_all_csv_files(src, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
                        output_path = out, verbose = FALSE)
  expect_identical(sort(list.files(out)), c("a.md", "b.md"))
  expect_true("- **Filename**: b.csv" %in% readLines(file.path(out, "b.md")))
})

test_that("refresh = FALSE keeps a report that is there, for one file and for a folder (#615)", {
	d <- withr::local_tempdir()
	for (n in c("a", "b")) writeLines(c("REF_AREA,OBS_VALUE", "AAA,1"), file.path(d, paste0(n, ".csv")))
	rep1 <- function(...) dw_generate_markdown_report(file.path(d, "a.csv"), "REF_AREA", "Y", "I", "OBS_VALUE", output_path = d, ...)
	writeLines("kept", file.path(d, "a.md"))
	expect_message(rep1(refresh = FALSE, verbose = TRUE), "`refresh` is FALSE: kept the report", fixed = TRUE)
	dw_process_all_csv_files(d, "REF_AREA", "Y", "I", "OBS_VALUE", output_path = d, refresh = FALSE, verbose = FALSE)
	expect_identical(readLines(file.path(d, "a.md")), "kept")
	expect_true(file.exists(file.path(d, "b.md")))            # not there: written
	rep1(verbose = FALSE)
	expect_identical(readLines(file.path(d, "a.md"), warn = FALSE)[1:3],
	                 c("# Descriptive Statistics Report", "", "> - **Produced by:** not recorded"))
	e <- expect_error(rep1(refresh = "no", verbose = FALSE), "must be `TRUE` or `FALSE`", fixed = TRUE)
	expect_envelope(e, "dw_generate_markdown_report")
	e <- expect_error(dw_process_all_csv_files(d, "a", "b", "c", "d", refresh = NULL), "must be `TRUE` or `FALSE`", fixed = TRUE)
	expect_envelope(e, "dw_process_all_csv_files")
})

test_that("a key prints as in Python: blank when missing, a whole number without decimals (#615)", {
	d <- withr::local_tempdir()
	writeLines(c("K,OBS_VALUE", "1,1", "2.5,2", ",3"), file.path(d, "k.csv"))
	dw_generate_markdown_report(file.path(d, "k.csv"), "K", "Y", "I", "OBS_VALUE", output_path = d, verbose = FALSE)
	raw <- readBin(file.path(d, "k.md"), "raw", 1e5)
	expect_false(any(raw == as.raw(13L)))
	txt <- strsplit(rawToChar(raw), "\n", fixed = TRUE)[[1]]
	expect_true(all(c("| 1 | 1 | 1.00 |  | 1.00 | 1.00 |", "| 2.5 | 1 | 2.00 |  | 2.00 | 2.00 |",
	                  "|  | 1 | 3.00 |  | 3.00 | 3.00 |") %in% txt))
})

test_that("a CSV with no rows gives a report", {
	d <- withr::local_tempdir()
	writeLines("K,OBS_VALUE", file.path(d, "e.csv"))
	dw_generate_markdown_report(file.path(d, "e.csv"), "K", "Y", "I", "OBS_VALUE", output_path = d, verbose = FALSE)
	expect_true("- **Number of Observations**: 0" %in% readLines(file.path(d, "e.md"), warn = FALSE))
})
