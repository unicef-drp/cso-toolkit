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
	# the file has the header below the title (#615), and is otherwise the text
	got <- readLines(written, encoding = "UTF-8")
	expect_identical(got[3:5], c("> - **Produced by:** not recorded", "> - **Mode:** not set", ""))
	expect_identical(got[-(3:5)], r$report$text)
	expect_false(any(readBin(written, "raw", file.size(written)) == as.raw(13L)))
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

test_that("the header names the producer of the reference, and the reviewer in a reviewer's session (#615)", {
	d <- withr::local_tempdir()
	withr::local_envvar(CSO_USER_ID = "Reviewer One")
	withr::defer(suppressWarnings(rm("dw_mode", envir = globalenv())))
	ref <- file.path(d, "ref.csv")
	writeBin(charToRaw("k,v\nx,1\n"), ref)
	rec <- function(...) writeLines(jsonlite::toJSON(list(...), auto_unbox = TRUE), paste0(ref, ".provenance.json"))
	head_of <- function(reference = ref) {
		# (a reviewer without Teams or Z: reads the local file, with a warning)
		suppressWarnings(dw_compare(data.frame(k = "x", v = 1), reference, by = "k", label = "h", report = TRUE,
		                            write_report_to = d, verbose = FALSE))
		grep("^> ", readLines(file.path(d, "h_compare.md")), value = TRUE)
	}
	# a record from before the language was recorded: the name and the time
	rec(user = "alice", written_at = "2026-06-01T23:30:00-0200")
	assign("dw_mode", "producer", envir = globalenv())
	expect_identical(head_of(), c("> - **Produced by:** alice, 2026-06-02T01:30:00Z", "> - **Mode:** producer"))
	rec(user = "alice", written_at = "2026-06-01T23:30:00Z", written_with = list(language = "Stata", version = "17", toolkit = "0.21.0"))
	assign("dw_mode", "reviewer", envir = globalenv())
	h <- head_of()
	expect_identical(h[1], "> - **Produced by:** alice, 2026-06-01T23:30:00Z, Stata 17, cso-toolkit 0.21.0")
	expect_match(h[2], "^> - \\*\\*Reviewed by:\\*\\* Reviewer One, [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")
	expect_identical(h[3], "> - **Mode:** reviewer")
	# a time that does not parse is given as it is; a record that is not JSON is no record
	rec(user = "alice", written_at = "last week")
	expect_identical(head_of()[1], "> - **Produced by:** alice, last week")
	writeLines("not json", paste0(ref, ".provenance.json"))
	expect_identical(head_of()[1], "> - **Produced by:** not recorded")
	# a data frame has no record
	expect_identical(head_of(data.frame(k = "x", v = 1))[1], "> - **Produced by:** not recorded")
})

test_that("refresh = FALSE keeps the report and the files beside it, and says so (#615)", {
	d <- withr::local_tempdir()
	old <- rep_full(write_report_to = d)                      # no report yet: written
	files <- list.files(d, full.names = TRUE)
	for (f in files) writeLines("kept", f)
	msgs <- character()
	r <- withCallingHandlers(
		dw_compare(data.frame(k = "x", v = 1), data.frame(k = "x", v = 2), by = "k", label = "compare_report",
		           report = TRUE, write_report_to = d, diagnose = TRUE, refresh = FALSE, verbose = TRUE),
		message = function(m) { msgs <<- c(msgs, conditionMessage(m)); invokeRestart("muffleMessage") })
	expect_match(paste(msgs, collapse = ""), "`refresh` is FALSE: kept the report", fixed = TRUE)
	expect_setequal(list.files(d, full.names = TRUE), files)
	for (f in files) expect_identical(readLines(f), "kept")
	expect_equal(r$summary$changed, 1L)                       # the comparison is made all the same
	rep_full(write_report_to = d)
	expect_match(readLines(file.path(d, "compare_report_compare.md"))[1], "^# Comparison report")
	# no report there: written, whatever refresh says
	unlink(file.path(d, "compare_report_compare.md"))
	rep_full(write_report_to = d, refresh = FALSE)
	expect_true(file.exists(file.path(d, "compare_report_compare.md")))
	x <- data.frame(k = "x", v = 1)
	e <- expect_error(dw_compare(x, x, by = "k", refresh = FALSE), "`report` is not `TRUE`", fixed = TRUE)
	expect_envelope(e, "dw_compare")
	e <- expect_error(dw_compare(x, x, by = "k", report = TRUE, refresh = NA), "must be `TRUE` or `FALSE`", fixed = TRUE)
	expect_envelope(e, "dw_compare")
})
