# dw_compare(report = TRUE): the detailed report, with the units that differ
# by level. Mirror: python/tests/test_dw_compare_report.py. The expected text
# is a shared fixture, so the three languages are held to the same bytes.

rep_read <- function(x) utils::read.csv(fixture_path(x), colClasses = "character", stringsAsFactors = FALSE)
REP_KEYS <- c("REF_AREA", "INDICATOR", "TIME_PERIOD")
rep_run <- function(...) {
	dw_compare(rep_read("compare_report_current.csv"), rep_read("compare_report_reference.csv"),
	           by = REP_KEYS, numeric_value_cols = "OBS_VALUE", label = "compare_report",
	           report = TRUE, verbose = FALSE, ...)
}
rep_full <- function(...) {
	rep_run(unit_col = "REF_AREA", base_units = c("AAA", "BBB", "CCC", "DDD"), group_col = "INDICATOR",
	        level_names = c("countries", "aggregates"), ...)
}

test_that("the report is the expected text, byte for byte", {
	d <- file.path(tempfile("rep"))
	r <- rep_full(write_report_to = d)
	written <- file.path(d, "compare_report_compare.md")
	expect_true(file.exists(written))
	expect_identical(readBin(written, "raw", file.size(written)), fixture_bytes("expected", "compare_report.md"))
	expect_identical(paste0(paste(r$report$text, collapse = "\n"), "\n"),
	                 rawToChar(fixture_bytes("expected", "compare_report.md")))
	expect_true(file.exists(file.path(d, "compare_report_by_unit.csv")))
})

test_that("the counts add up, by level and in all", {
	r <- rep_full()$report
	n <- stats::setNames(r$counts$n, r$counts$rows)
	expect_equal(unname(n[c("reference", "current", "same", "changed", "added", "removed")]), c(16, 17, 5, 7, 5, 4))
	expect_equal(unname(n["same"] + n["changed"] + n["removed"]), unname(n["reference"]))
	expect_equal(unname(n["same"] + n["changed"] + n["added"]), unname(n["current"]))
	expect_identical(r$levels$level, c("countries", "aggregates"))
	expect_equal(sum(r$levels$changed), 7)
	expect_equal(sum(r$levels$added), 5)
	expect_equal(sum(r$levels$removed), 4)
	expect_equal(r$levels$units_reference, c(3, 3))
	expect_equal(r$levels$units_current, c(4, 3))
})

test_that("each unit that differs has its rows and the size of its changes", {
	r <- rep_full()$report
	cell <- function(u, s, g) r$cells[r$cells$unit == u & r$cells$status == s & r$cells$group == g, ]
	expect_equal(cell("REG_TWO", "changed", "POP")$rows, 2)
	expect_equal(cell("REG_TWO", "changed", "POP")$max_rel, 19)
	expect_equal(cell("REG_TWO", "changed", "POP")$median_rel, 9.525)
	expect_equal(cell("REG_ONE", "changed", "RATE")$median_rel, 0.04)
	expect_true(is.na(cell("BBB", "changed", "RATE")$median_rel))     # the reference is 0
	expect_true(is.na(cell("CCC", "added", "POP")$median_rel))
	expect_identical(r$units$unit, c("AAA", "BBB", "CCC", "DDD", "REG_NEW", "REG_OLD", "REG_ONE", "REG_TWO"))
	expect_identical(r$units$level[r$units$unit == "CCC"], "countries")
	expect_identical(r$units$level[r$units$unit == "REG_NEW"], "aggregates")
})

test_that("a changed value that lies halfway is rounded up, and the bands keep their lower limit", {
	r <- rep_full()$report
	expect_true(any(grepl("| REG_TWO | changed | 2 | 953% | 1,900% |", r$text, fixed = TRUE)))
	expect_true(any(grepl("| REG_ONE | changed | 3 | 4.00% | 10.0% |", r$text, fixed = TRUE)))
	b <- stats::setNames(r$bands$n, r$bands$band)
	expect_equal(unname(b["Under 0.01%"]), 1)
	expect_equal(unname(b["1% to 10%"]), 2)
	expect_equal(unname(b["10% and over"]), 2)                       # 10% itself is in this band
	expect_equal(unname(b["Not measured (the reference is 0 or not a number)"]), 1)
})

test_that("without unit_col the report has the counts, the columns and the sizes only", {
	r <- rep_run()$report
	expect_null(r$units)
	expect_null(r$cells)
	expect_false(any(grepl("that differ$", r$text) & !grepl("^## Columns", r$text)))
	expect_true("## Counts" %in% r$text)
})

test_that("without base_units every unit is in one level", {
	r <- rep_run(unit_col = "REF_AREA")$report
	expect_identical(unique(r$units$level), "units")
	expect_false("## Levels" %in% r$text)
	expect_true("## Units that differ" %in% r$text)
})

test_that("no difference: a report that says so", {
	ref <- rep_read("compare_report_reference.csv")
	r <- dw_compare(ref, ref, by = REP_KEYS, numeric_value_cols = "OBS_VALUE", report = TRUE,
	                unit_col = "REF_AREA", verbose = FALSE)$report
	expect_true("No column differs." %in% r$text)
	expect_true(any(grepl("^No row of the units differs", r$text)))
	expect_equal(nrow(r$bands), 0)
})

test_that("max_lines cuts a table and says so", {
	r <- rep_full(max_lines = 2)$report
	expect_true(any(grepl("^The first 2 of 6 lines\\.$", r$text)))
	expect_equal(nrow(r$cells), 11)                                   # the result keeps every line
})

test_that("a cell with a bar or a line break cannot break a table", {
	cur <- data.frame(K = c("a|b", "c\nd"), V = c("1", "2"), stringsAsFactors = FALSE)
	ref <- data.frame(K = c("a|b", "c\nd"), V = c("1", "3"), stringsAsFactors = FALSE)
	r <- dw_compare(cur, ref, by = "K", numeric_value_cols = "V", report = TRUE, unit_col = "K", verbose = FALSE)$report
	expect_true(any(grepl("| c d | changed | 1 |", r$text, fixed = TRUE)))
})

test_that("without report the result keeps its four elements", {
	r <- dw_compare(rep_read("compare_report_current.csv"), rep_read("compare_report_reference.csv"),
	                by = REP_KEYS, verbose = FALSE)
	expect_identical(names(r), c("summary", "added", "removed", "changed"))
})

test_that("settings that cannot work are refused, with the fix", {
	bad <- function(...) expect_error(rep_run(...), "[cso_toolkit.dw_compare]", fixed = TRUE)
	bad(unit_col = "OBS_VALUE")                                       # not a key column
	bad(base_units = "AAA")                                           # no unit column
	bad(unit_col = "REF_AREA", group_col = "REF_AREA")
	bad(unit_col = "REF_AREA", level_names = c("a", "a"))
	bad(unit_col = "REF_AREA", max_lines = 0)
	bad(unit_col = "REF_AREA", base_units = 1:3)
	expect_error(dw_compare(rep_read("compare_report_current.csv"), rep_read("compare_report_reference.csv"),
	                        by = REP_KEYS, unit_col = "REF_AREA", verbose = FALSE),
	             "`report` is not `TRUE`", fixed = TRUE)
})
