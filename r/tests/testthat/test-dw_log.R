# dw_log_output() and dw_log_compare(), ported from DW-Production's project
# profile (#462). The project profile's own copies, at 4afab04, are kept verbatim in
# fixtures/dw_log/profile_dw_log_4afab04.R. The first test runs them and the
# toolkit's on the same inputs and checks that both keep the same records,
# give the project conductor the same counts and print the same lines, apart from the
# envelope and the Why and Fix lines. The others cover what the toolkit
# adds: the key checks (#455), which the project profile's copy does not make; the
# globals mirrored only when they exist, in the global environment; the run
# state; the run log; and the messages and errors.

.LOG_GLOBALS <- c("dw_created_files", "dw_compare_log", "dw_repro_problems", "dw_output_records")
KEYS <- c("REF_AREA", "TIME_PERIOD")

# The project profile's four globals, created empty in the global environment as the
# profile creates them (only those in `which`), and put back as they were
# when the test ends.
local_log_globals <- function(which = .LOG_GLOBALS, .frame = parent.frame()) {
	genv <- globalenv()
	old <- lapply(.LOG_GLOBALS, function(k)
		if (exists(k, envir = genv, inherits = FALSE)) list(get(k, envir = genv)) else NULL)
	names(old) <- .LOG_GLOBALS
	for (k in .LOG_GLOBALS) if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
	for (k in which) assign(k, if (k == "dw_created_files") character(0) else list(), envir = genv)
	withr::defer({
		for (k in .LOG_GLOBALS) {
			if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
			if (!is.null(old[[k]])) assign(k, old[[k]][[1]], envir = genv)
		}
	}, envir = .frame)
	invisible(NULL)
}
log_globals <- function() mget(.LOG_GLOBALS, envir = globalenv(), ifnotfound = list(NULL))

# A global log_message(), as a project conductor binds it, removed (or restored) after the test.
local_log_message <- function(fun, .frame = parent.frame()) {
	genv <- globalenv()
	old <- if (exists("log_message", envir = genv, inherits = FALSE)) list(get("log_message", envir = genv)) else NULL
	assign("log_message", fun, envir = genv)
	withr::defer({
		rm(list = "log_message", envir = genv)
		if (!is.null(old)) assign("log_message", old[[1]], envir = genv)
	}, envir = .frame)
}

# The run state, off at the start and at the end of a test.
local_run_state <- function(.frame = parent.frame()) {
	.dw_run_state_clear()
	withr::defer(.dw_run_state_clear(), envir = .frame)
}

# The messages and warnings of `expr`, muffled.
.capture <- function(expr) {
	msgs <- character(0)
	warns <- character(0)
	value <- withCallingHandlers(expr,
		message = function(m) {
			msgs <<- c(msgs, sub("\n$", "", conditionMessage(m)))
			invokeRestart("muffleMessage")
		},
		warning = function(w) {
			warns <<- c(warns, conditionMessage(w))
			invokeRestart("muffleWarning")
		})
	list(value = value, messages = msgs, warnings = warns)
}

# The project profile's helpers, sourced from the fixture into an environment of
# their own, where their four registries live and their `<<-` writes. The
# profile calls dw_diff_profile(), the old name of dw_profile_diff(), which
# was removed in v0.20.0 and now stops: bound here to the new name, as the
# fixture is a copy of a consumer's profile from before the removal.
.profile_helpers <- function() {
	e <- new.env(parent = asNamespace("csotoolkit"))
	e$dw_diff_profile <- dw_profile_diff
	sys.source(testthat::test_path("fixtures", "dw_log", "profile_dw_log_4afab04.R"), envir = e)
	e
}

# Small files in W: a deposit (ref.csv), a copy of it (same.csv) and a new
# output (cur.csv) with one row added (EEE), one removed (DDD) and one
# changed (BBB); a text file, a folder named like a CSV file, and, with
# big = TRUE, a CSV file of more than 25 MB.
REF <- data.frame(REF_AREA = c("AAA", "BBB", "CCC", "DDD"), INDICATOR = "XX_IND",
                  TIME_PERIOD = 2020L, OBS_VALUE = c(1, 2, 3, 4), stringsAsFactors = FALSE)
CUR <- data.frame(REF_AREA = c("AAA", "BBB", "CCC", "EEE"), INDICATOR = "XX_IND",
                  TIME_PERIOD = 2020L, OBS_VALUE = c(1, 2.5, 3, 5), stringsAsFactors = FALSE)
.log_files <- function(W, big = FALSE) {
	utils::write.csv(REF, file.path(W, "ref.csv"), row.names = FALSE)
	utils::write.csv(REF, file.path(W, "same.csv"), row.names = FALSE)
	utils::write.csv(CUR, file.path(W, "cur.csv"), row.names = FALSE)
	writeLines("not a table", file.path(W, "notes.txt"))
	dir.create(file.path(W, "folder.csv"))
	if (big) writeLines(c("REF_AREA,OBS_VALUE", rep("AAA,1.12345678901234567890123456789", 8e5)),
	                    file.path(W, "big.csv"))
	invisible(W)
}

# The same calls, made with either pair of helpers.
.scenario <- function(log_output, log_compare, W) {
	f <- function(n) file.path(W, n)
	log_output(f("cur.csv"))
	log_output(f("cur.csv"), note = "headline output")
	log_output(f("notes.txt"))                    # not a CSV file: its size only
	log_output(f("folder.csv"))                   # fread() cannot read it
	log_output(f("big.csv"))                      # over 25 MB: its header only
	log_output(f("not_written.csv"))              # missing
	log_compare(f("same.csv"), f("ref.csv"), by = KEYS, numeric_value_cols = "OBS_VALUE")
	log_compare(f("cur.csv"), f("ref.csv"), by = KEYS, numeric_value_cols = "OBS_VALUE",
	            value_cols = c("OBS_VALUE", "INDICATOR"), tol = 1e-6, label = "dw_xx")
	log_compare(CUR, REF, by = KEYS)              # data frames
	log_compare(f("cur.csv"), f("no_deposit.csv"), by = KEYS)       # skipped
	log_compare(f("not_written.csv"), f("ref.csv"), by = KEYS)      # dw_compare() fails
	invisible(NULL)
}

# The project conductor's counts (run_DW-Production.R at 4afab04).
.counts <- function(created, compare, problems) list(
	outputs = length(created), comparisons = length(compare),
	differing = sum(vapply(compare, function(x) (x$summary$added + x$summary$removed + x$summary$changed) > 0,
	                       logical(1))),
	unverified = length(problems))

# A comparison record without its time stamp.
.no_time <- function(log) lapply(log, function(x) { x$summary$completed_at <- NULL; x })

# The lines in substance: no envelope, and neither the project profile's "action:"
# lines nor the toolkit's Why and Fix lines.
.substance <- function(lines) {
	lines <- gsub("[cso_toolkit.dw_log_output] ", "", lines, fixed = TRUE)
	lines <- gsub("[cso_toolkit.dw_log_compare] ", "", lines, fixed = TRUE)
	lines[!grepl("^!!!   (action|Why|Fix):", lines)]
}

test_that("the same inputs give the project profile's records, counts and lines", {
	W <- .log_files(local_tempdir(), big = TRUE)
	withr::local_options(dw.verbose = TRUE, dw.debug = FALSE)
	local_run_state()
	prof <- .profile_helpers()
	p <- .capture(.scenario(prof$dw_log_output, prof$dw_log_compare, W))
	local_log_globals()
	t <- .capture(.scenario(dw_log_output, dw_log_compare, W))
	g <- log_globals()

	expect_identical(g$dw_created_files, prof$dw_created_files)
	expect_identical(g$dw_output_records, prof$dw_output_records)
	expect_identical(g$dw_repro_problems, prof$dw_repro_problems)
	expect_identical(.no_time(g$dw_compare_log), .no_time(prof$dw_compare_log))
	expect_identical(.counts(g$dw_created_files, g$dw_compare_log, g$dw_repro_problems),
	                 .counts(prof$dw_created_files, prof$dw_compare_log, prof$dw_repro_problems))
	expect_identical(.counts(g$dw_created_files, g$dw_compare_log, g$dw_repro_problems),
	                 list(outputs = 5L, comparisons = 3L, differing = 2L, unverified = 3L))
	# Each kind of output and problem was reached.
	expect_identical(vapply(g$dw_output_records, `[[`, "", "dims_source"),
	                 c("full", "full", "non_csv", "unread", "header_only"))
	expect_identical(vapply(g$dw_repro_problems, `[[`, "", "kind"),
	                 c("output_missing", "compare_skipped", "compare_failed"))
	expect_identical(g$dw_output_records[[1]][c("rows", "cols", "indicators", "ref_areas")],
	                 list(rows = 4L, cols = 4L, indicators = 1L, ref_areas = 4L))
	expect_identical(g$dw_output_records[[2]]$note, "headline output")
	expect_identical(g$dw_output_records[[1]]$note, "")

	expect_identical(.substance(t$messages), .substance(p$messages))
	expect_true(any(grepl("^\\[cso_toolkit\\.dw_log_output\\] Output created: ", t$messages)))
	expect_true(any(grepl("^!!! \\[cso_toolkit\\.dw_log_output\\] OUTPUT MISSING: ", t$messages)))
	diffs <- function(w) regmatches(w, regexpr(
		"\\S+ DIFFERS from \\S+: [0-9]+ added / [0-9]+ removed / [0-9]+ changed \\(tol=[^)]*\\)", w))
	expect_length(t$warnings, 2L)
	expect_identical(diffs(t$warnings), diffs(p$warnings))
	for (w in t$warnings) expect_envelope(w, "dw_log_compare")
})

test_that("a missing or repeated key is not compared, by this copy or, since dw_compare() refuses it, the project profile's (#455)", {
	W <- .log_files(local_tempdir())
	withr::local_options(dw.verbose = FALSE)
	local_run_state()
	prof <- .profile_helpers()
	f <- function(n) file.path(W, n)

	# The project profile's copy left SEX out of the key and compared on the
	# rest, until dw_compare() itself refused such a key (#455). Now it records
	# dw_compare()'s error as a failed comparison.
	suppressMessages(suppressWarnings(prof$dw_log_compare(f("cur.csv"), f("ref.csv"), by = c(KEYS, "SEX"))))
	expect_length(prof$dw_compare_log, 0L)
	expect_length(prof$dw_repro_problems, 1L)
	expect_match(prof$dw_repro_problems[[1]]$detail, "missing from current: SEX", fixed = TRUE)

	local_log_globals()
	r <- .capture(res <- dw_log_compare(f("cur.csv"), f("ref.csv"), by = c(KEYS, "SEX")))
	expect_null(res)
	g <- log_globals()
	expect_length(g$dw_compare_log, 0L)
	expect_length(g$dw_repro_problems, 1L)
	pr <- g$dw_repro_problems[[1]]
	expect_identical(pr[c("kind", "label", "reference")],
	                 list(kind = "compare_failed", label = "cur.csv", reference = f("ref.csv")))
	expect_match(pr$detail, "missing from current: SEX; missing from the reference: SEX", fixed = TRUE)
	alert <- paste(r$messages, collapse = "\n")
	expect_match(alert, "[cso_toolkit.dw_log_compare] COMPARE FAILED for cur.csv: the `by` columns are not all in both files",
	             fixed = TRUE)
	expect_match(alert, "!!!   Why: ")
	expect_match(alert, "!!!   Fix: ")
	expect_length(r$warnings, 0L)

	# A key on several rows: the project profile's copy joined every pair until
	# dw_compare() refused (#455); neither copy compares now.
	suppressMessages(suppressWarnings(prof$dw_log_compare(f("cur.csv"), f("ref.csv"), by = "TIME_PERIOD")))
	expect_length(prof$dw_compare_log, 0L)
	expect_match(prof$dw_repro_problems[[2]]$detail, "the `by` keys are not unique", fixed = TRUE)
	r <- .capture(dw_log_compare(f("cur.csv"), f("ref.csv"), by = "TIME_PERIOD"))
	g <- log_globals()
	expect_length(g$dw_compare_log, 0L)
	expect_match(g$dw_repro_problems[[2]]$detail,
	             "in current, 3 rows repeat a key; for example TIME_PERIOD = \"2020\" is on 4 rows", fixed = TRUE)
	expect_match(g$dw_repro_problems[[2]]$detail, "in the reference, 3 rows repeat a key", fixed = TRUE)

	# Keys that differ only in what dw_compare() folds away are the same key.
	cur <- data.frame(REF_AREA = c("AAA", "AAA ", "BBB"), TIME_PERIOD = 2020, OBS_VALUE = 1:3)
	suppressMessages(dw_log_compare(cur, cur[1, ], by = KEYS))
	expect_match(log_globals()$dw_repro_problems[[3]]$detail,
	             "in current, 1 row repeats a key; for example REF_AREA = \"AAA\", TIME_PERIOD = \"2020\" is on 2 rows",
	             fixed = TRUE)

	# No `by` at all: a problem, not an error.
	expect_no_error(suppressMessages(dw_log_compare(f("cur.csv"), f("ref.csv"))))
	expect_identical(log_globals()$dw_repro_problems[[4]]$detail, "no `by` columns were given")
	expect_length(log_globals()$dw_compare_log, 0L)
})

test_that("each global is appended to only when it exists, and never created", {
	W <- .log_files(local_tempdir())
	withr::local_options(dw.verbose = FALSE)
	local_run_state()
	local_log_globals(which = character(0))
	f <- function(n) file.path(W, n)
	suppressMessages(suppressWarnings({
		dw_log_output(f("cur.csv"))
		dw_log_output(f("not_written.csv"))
		dw_log_compare(f("cur.csv"), f("ref.csv"), by = KEYS)
	}))
	for (k in .LOG_GLOBALS) expect_false(exists(k, envir = globalenv(), inherits = FALSE), label = k)

	local_log_globals(which = "dw_created_files")
	dw_log_output(f("cur.csv"))
	expect_identical(get("dw_created_files", envir = globalenv()), f("cur.csv"))
	for (k in setdiff(.LOG_GLOBALS, "dw_created_files")) {
		expect_false(exists(k, envir = globalenv(), inherits = FALSE), label = k)
	}
})

test_that("the project conductor's reset and collect see every sector conductor's records", {
	# run_DW-Production.R at 4afab04: before each sector conductor, run_r() resets
	# three registries with `<<-`; after it, it collects them with get0() from
	# the global environment into the run totals. dw_output_records is not reset.
	W <- .log_files(local_tempdir())
	withr::local_options(dw.verbose = FALSE)
	local_run_state()
	local_log_globals()
	f <- function(n) file.path(W, n)
	# run_r() lives in an environment whose parent is the global one, as the
	# project conductor's does, so its `<<-` reaches the globals.
	project <- new.env(parent = globalenv())
	totals <- project$totals <- new.env()
	totals$created <- character(0); totals$compare <- list(); totals$problems <- list()
	run_r <- local(function(conductor) {
		dw_created_files <<- character(0)
		dw_compare_log <<- list()
		dw_repro_problems <<- list()
		conductor()
		totals$created <- c(totals$created, get0("dw_created_files", envir = globalenv(), inherits = FALSE,
		                                         ifnotfound = character(0)))
		totals$compare <- c(totals$compare, get0("dw_compare_log", envir = globalenv(), inherits = FALSE,
		                                         ifnotfound = list()))
		totals$problems <- c(totals$problems, get0("dw_repro_problems", envir = globalenv(), inherits = FALSE,
		                                           ifnotfound = list()))
	}, envir = project)
	conductor_a <- function() {
		dw_log_output(f("same.csv"))
		dw_log_compare(f("same.csv"), f("ref.csv"), by = KEYS, numeric_value_cols = "OBS_VALUE")
	}
	# Locals of the same names in the caller are not where the records go.
	conductor_b <- function() {
		dw_created_files <- "a local"
		dw_compare_log <- list("a local")
		dw_log_output(f("cur.csv"))
		dw_log_output(f("not_written.csv"))
		suppressWarnings(dw_log_compare(f("cur.csv"), f("ref.csv"), by = KEYS, numeric_value_cols = "OBS_VALUE"))
		expect_identical(dw_created_files, "a local")
		expect_identical(dw_compare_log, list("a local"))
	}
	suppressMessages({
		run_r(conductor_a)
		expect_length(get("dw_created_files", envir = globalenv()), 1L)
		run_r(conductor_b)
	})
	# The globals hold the last sector conductor's records; the totals hold both.
	expect_identical(get("dw_created_files", envir = globalenv()), f("cur.csv"))
	expect_identical(totals$created, c(f("same.csv"), f("cur.csv")))
	expect_identical(.counts(totals$created, totals$compare, totals$problems),
	                 list(outputs = 2L, comparisons = 2L, differing = 1L, unverified = 1L))
	expect_identical(vapply(totals$compare, `[[`, "", "label"), c("same.csv", "cur.csv"))
	expect_length(get("dw_output_records", envir = globalenv()), 2L)
})

test_that("outside a run the run state stays empty; inside, records carry the node", {
	W <- .log_files(local_tempdir())
	withr::local_options(dw.verbose = FALSE)
	local_run_state()
	local_log_globals()
	f <- function(n) file.path(W, n)

	dw_log_output(f("cur.csv"))
	st <- .dw_run_state_read()
	expect_false(st$active)
	expect_length(st$outputs, 0L)
	expect_length(get("dw_created_files", envir = globalenv()), 1L)   # the globals, as today

	expect_true(.dw_run_state_activate())
	dw_log_output(f("cur.csv"))
	expect_null(.dw_run_state_read()$outputs[[1]]$node)
	expect_null(.dw_run_state_set_node("gn"))
	dw_log_output(f("same.csv"))
	dw_log_compare(f("same.csv"), f("ref.csv"), by = KEYS)
	expect_identical(.dw_run_state_set_node("cpd/cm"), "gn")
	suppressMessages({
		dw_log_output(f("not_written.csv"))
		dw_log_compare(f("cur.csv"), f("no_deposit.csv"), by = KEYS)
	})

	st <- .dw_run_state_read()
	expect_true(st$active)
	expect_identical(st$node, "cpd/cm")
	expect_length(st$outputs, 2L)
	expect_length(st$comparisons, 1L)
	expect_length(st$problems, 2L)
	gn <- .dw_run_state_read(node = "gn")
	expect_identical(vapply(gn$outputs, `[[`, "", "file"), "same.csv")
	expect_length(gn$comparisons, 1L)
	expect_length(gn$problems, 0L)
	expect_identical(vapply(.dw_run_state_read(node = "cpd/cm")$problems, `[[`, "", "kind"),
	                 c("output_missing", "compare_skipped"))
	# The same records as the globals, with the node added.
	rec <- gn$outputs[[1]]
	expect_identical(rec$node, "gn")
	rec$node <- NULL
	expect_identical(rec, get("dw_output_records", envir = globalenv())[[3]])

	expect_envelope(expect_error(.dw_run_state_set_node(c("a", "b"))), "dw_run_state")
	.dw_run_state_clear()
	st <- .dw_run_state_read()
	expect_false(st$active)
	expect_null(st$node)
	expect_length(st$outputs, 0L)
	dw_log_output(f("cur.csv"))
	expect_length(.dw_run_state_read()$outputs, 0L)
})

test_that("the run state survives this file being sourced again", {
	# A consumer sources the vendored files into the global environment, and
	# DW-Production's step scripts source the project profile, and with it the files,
	# again during a run.
	src <- testthat::test_path("..", "..", "R")
	skip_if_not(file.exists(file.path(src, "dw_log.R")), "the R source files are not here (R CMD check)")
	W <- .log_files(local_tempdir())
	e <- new.env(parent = globalenv())
	for (g in c("zzz.R", "dw_io.R", "dw_log.R")) sys.source(file.path(src, g), envir = e)
	state <- e$.dw_run_state
	e$.dw_run_state_activate()
	e$.dw_run_state_set_node("gn")
	e$dw_log_output(file.path(W, "cur.csv"), verbose = FALSE)
	sys.source(file.path(src, "dw_log.R"), envir = e)
	expect_identical(e$.dw_run_state, state)
	st <- e$.dw_run_state_read()
	expect_true(st$active)
	expect_identical(st$node, "gn")
	expect_identical(vapply(st$outputs, `[[`, "", "file"), "cur.csv")
})

test_that("lines go to the project conductor's log_message(), or to message() when it fails", {
	W <- .log_files(local_tempdir())
	withr::local_options(dw.verbose = TRUE, dw.debug = FALSE)
	local_run_state()
	logged <- character(0)
	local_log_message(function(msg) logged <<- c(logged, msg))
	r <- .capture(dw_log_output(file.path(W, "cur.csv")))
	expect_length(r$messages, 0L)
	expect_match(logged, "^\\[cso_toolkit\\.dw_log_output\\] Output created: .*cur\\.csv \\([0-9,]+ bytes\\) \\[4 x 4\\]$")

	# The project conductor closed its log; its log_message() is still bound.
	local_log_message(function(msg) stop("invalid connection"))
	r <- .capture(dw_log_output(file.path(W, "not_written.csv")))
	expect_identical(r$messages[1], strrep("!", 74))
	expect_match(r$messages[2], "^!!! \\[cso_toolkit\\.dw_log_output\\] OUTPUT MISSING: expected output was not written: ")
})

test_that("verbose = FALSE keeps the boxes and the warning; debug adds detail", {
	W <- .log_files(local_tempdir())
	local_run_state()
	f <- function(n) file.path(W, n)
	expect_length(.capture(dw_log_output(f("cur.csv"), verbose = FALSE))$messages, 0L)
	r <- .capture(dw_log_output(f("not_written.csv"), verbose = FALSE))
	expect_true(any(grepl("OUTPUT MISSING", r$messages)))
	r <- .capture(dw_log_compare(f("cur.csv"), f("ref.csv"), by = KEYS, verbose = FALSE))
	expect_false(any(grepl("Compared cur.csv against", r$messages, fixed = TRUE)))
	expect_true(any(grepl("REPRODUCIBILITY ALERT: cur.csv DIFFERS", r$messages, fixed = TRUE)))
	expect_length(r$warnings, 1L)
	r <- .capture(dw_log_compare(f("same.csv"), f("ref.csv"), by = KEYS, verbose = FALSE))
	expect_length(r$messages, 0L)
	expect_s3_class(r$value$summary, "data.frame")

	r <- .capture(dw_log_output(f("cur.csv"), debug = TRUE))
	expect_true(any(grepl("^\\[cso_toolkit\\.dw_log_output:debug\\] dims_source=full \\| run state off$", r$messages)))
	r <- .capture(dw_log_compare(f("same.csv"), f("ref.csv"), by = KEYS, debug = TRUE))
	expect_true(any(grepl("[cso_toolkit.dw_log_compare:debug] current in memory | reference in memory",
	                      r$messages, fixed = TRUE)))
})

test_that("only a path or note that is not one value stops, in the envelope", {
	local_run_state()
	expect_envelope(expect_error(dw_log_output(c("a.csv", "b.csv"))), "dw_log_output")
	expect_envelope(expect_error(dw_log_output(NULL)), "dw_log_output")
	expect_envelope(expect_error(dw_log_output(tempfile(), note = c("a", "b"))), "dw_log_output")
	# As in the project profile: NA is a missing output, not an error.
	r <- .capture(dw_log_output(NA_character_, verbose = FALSE))
	expect_true(any(grepl("OUTPUT MISSING", r$messages)))
	# note = NULL is no note.
	local_log_globals()
	W <- .log_files(local_tempdir())
	dw_log_output(file.path(W, "cur.csv"), note = NULL, verbose = FALSE)
	expect_identical(get("dw_output_records", envir = globalenv())[[1]]$note, "")
})

test_that("compare = FALSE needs a note, prints it, and only the run state keeps the flag", {
	local_run_state()
	local_log_globals()
	W <- .log_files(local_tempdir())
	f <- file.path(W, "cur.csv")
	e <- expect_error(dw_log_output(f, compare = FALSE), "needs a `note` that says why", fixed = TRUE)
	expect_envelope(e, "dw_log_output")
	expect_envelope(expect_error(dw_log_output(f, note = "  ", compare = FALSE)), "dw_log_output")
	expect_envelope(expect_error(dw_log_output(f, note = NA_character_, compare = FALSE)), "dw_log_output")
	expect_envelope(expect_error(dw_log_output(f, compare = NA), "must be TRUE or FALSE", fixed = TRUE), "dw_log_output")
	expect_envelope(expect_error(dw_log_output(f, compare = "no")), "dw_log_output")
	expect_envelope(expect_error(dw_log_output(f, compare = c(TRUE, FALSE))), "dw_log_output")
	expect_length(get("dw_created_files", envir = globalenv()), 0L)   # a call that stopped recorded nothing

	r <- .capture(dw_log_output(f, note = "diagnostics", compare = FALSE))
	expect_match(r$messages, "[cso_toolkit.dw_log_output] Output created: ", fixed = TRUE, all = FALSE)
	expect_match(r$messages, " -- not compared, on purpose: diagnostics", fixed = TRUE, all = FALSE)
	plain <- get("dw_output_records", envir = globalenv())[[1]]
	expect_null(plain$compare)
	expect_identical(plain$note, "diagnostics")

	# Inside a run: the run state's copy carries compare = FALSE, the global's does not.
	expect_true(.dw_run_state_activate())
	expect_null(.dw_run_state_set_node("pv"))
	suppressMessages({
		dw_log_output(f, note = "diagnostics", compare = FALSE)
		dw_log_output(f)
	})
	st <- .dw_run_state_read(node = "pv")$outputs
	expect_false(st[[1]]$compare)
	expect_null(st[[2]]$compare)
	g <- get("dw_output_records", envir = globalenv())
	expect_length(g, 3L)
	expect_identical(g[[2]], plain)
	rec <- st[[1]]
	rec$node <- NULL
	rec$compare <- NULL
	expect_identical(rec, plain)
	# A missing file is still a problem, whatever compare says.
	suppressMessages(dw_log_output(file.path(W, "not_written.csv"), note = "diagnostics", compare = FALSE))
	expect_identical(.dw_run_state_read(node = "pv")$problems[[1]]$kind, "output_missing")
})

test_that("reviewer mode: the output is read where it is, not from the deposit (#111)", {
	sandbox <- local_tempdir()
	canon <- local_tempdir()
	local_state(dw_mode = "reviewer", teamsWrkData = sandbox, teamsWrkDataCanonical = canon)
	local_run_state()
	utils::write.csv(CUR, file.path(sandbox, "x.csv"), row.names = FALSE)
	utils::write.csv(REF, file.path(canon, "x.csv"), row.names = FALSE)
	r <- .capture(dw_log_compare(file.path(sandbox, "x.csv"), file.path(canon, "x.csv"), by = KEYS,
	                             numeric_value_cols = "OBS_VALUE", verbose = FALSE))
	expect_identical(unlist(r$value$summary[c("added", "removed", "changed")], use.names = FALSE), c(1L, 1L, 1L))
})

test_that("indicators: a run that made some indicators is compared on those only", {
	# DW-Production #447, point 3: compared whole, the indicators a partial
	# run did not make would all count as removed.
	W <- normalizePath(local_tempdir(), winslash = "/")
	withr::local_options(dw.verbose = TRUE, dw.debug = FALSE)
	local_run_state()
	local_log_globals()
	f <- function(n) file.path(W, n)
	ref <- data.frame(INDICATOR = rep(c("A", "B", "C"), each = 2), REF_AREA = rep(c("AAA", "BBB"), 3),
	                  TIME_PERIOD = 2020L, OBS_VALUE = c(1, 2, 3, 4, 5, 6))
	utils::write.csv(ref, f("ref.csv"), row.names = FALSE)
	utils::write.csv(ref[ref$INDICATOR == "A", ], f("cur.csv"), row.names = FALSE)
	keys <- c("INDICATOR", "REF_AREA", "TIME_PERIOD")
	counts <- function(res) unlist(res$summary[c("added", "removed", "changed")], use.names = FALSE)
	compare_log <- function() get("dw_compare_log", envir = globalenv())
	problems <- function() get("dw_repro_problems", envir = globalenv())

	# Compared whole, B and C are removed.
	whole <- .capture(dw_log_compare(f("cur.csv"), f("ref.csv"), by = keys, numeric_value_cols = "OBS_VALUE"))
	expect_identical(counts(whole$value), c(0L, 4L, 0L))
	expect_length(whole$warnings, 1L)

	# Compared on A only, the run reproduces the deposit.
	part <- .capture(dw_log_compare(f("cur.csv"), f("ref.csv"), by = keys, numeric_value_cols = "OBS_VALUE",
	                                indicators = "A"))
	expect_identical(counts(part$value), c(0L, 0L, 0L))
	expect_length(part$warnings, 0L)
	expect_true(any(grepl("  scope: 1 of the 3 indicators in the reference (INDICATOR); the other 2 were not compared",
	                      part$messages, fixed = TRUE)))
	expect_true(any(grepl("is IDENTICAL to the reference", part$messages, fixed = TRUE)))

	# The records: without indicators as before, with them a scope too.
	log <- compare_log()
	expect_length(log, 2L)
	expect_identical(names(log[[1]]), c("label", "reference", "call", "summary"))
	expect_identical(log[[2]]$scope, list(indicator_col = "INDICATOR", indicators = "A", n_indicators = 1L,
	                                      n_reference_indicators = 3L))
	expect_identical(.counts(character(0), log, problems()),
	                 list(outputs = 0L, comparisons = 2L, differing = 1L, unverified = 0L))
	# The recorded call reads the rows of A only, and gives the same result.
	expect_match(log[[2]]$call, sprintf('subset(data.table::fread("%s"), INDICATOR %%in%% c("A"))', f("cur.csv")),
	             fixed = TRUE)
	expect_identical(counts(suppressMessages(eval(parse(text = log[[2]]$call)))), c(0L, 0L, 0L))

	# A code the deposit does not have is said so; codes are matched as text.
	more <- .capture(dw_log_compare(f("cur.csv"), f("ref.csv"), by = keys, indicators = c("A", "Z", NA, "A")))
	expect_true(any(grepl("scope: 1 of the 3 indicators in the reference (INDICATOR); the other 2 were not compared; 1 more not in the reference",
	                      more$messages, fixed = TRUE)))
	expect_identical(compare_log()[[3]]$scope$indicators, c("A", "Z"))

	# The indicator column missing from a side: not compared, unverified, no stop.
	utils::write.csv(ref[ref$INDICATOR == "A", c("REF_AREA", "TIME_PERIOD", "OBS_VALUE")], f("no_ind.csv"),
	                 row.names = FALSE)
	r <- .capture(res <- dw_log_compare(f("no_ind.csv"), f("ref.csv"), by = c("REF_AREA", "TIME_PERIOD"),
	                                    indicators = "A"))
	expect_null(res)
	expect_length(r$warnings, 0L)
	expect_length(compare_log(), 3L)
	pr <- problems()
	expect_length(pr, 1L)
	expect_identical(pr[[1]][c("kind", "label", "reference")],
	                 list(kind = "compare_failed", label = "no_ind.csv", reference = f("ref.csv")))
	expect_identical(pr[[1]]$detail, "the indicator column is not in both files; missing from current: INDICATOR")
	expect_match(paste(r$messages, collapse = "\n"),
	             "[cso_toolkit.dw_log_compare] COMPARE FAILED for no_ind.csv: the indicator column is not in both files",
	             fixed = TRUE)

	# No row of the codes in either file, no code at all, a bad column name:
	# each is not compared.
	suppressMessages({
		dw_log_compare(f("cur.csv"), f("ref.csv"), by = keys, indicators = "Z")
		dw_log_compare(f("cur.csv"), f("ref.csv"), by = keys, indicators = character(0))
		dw_log_compare(f("cur.csv"), f("ref.csv"), by = keys, indicators = "A", indicator_col = c("a", "b"))
		dw_log_compare(f("not_written.csv"), f("ref.csv"), by = keys, indicators = "A")
		dir.create(f("folder.csv"))
		dw_log_compare(f("cur.csv"), f("folder.csv"), by = keys, indicators = "A")
	})
	expect_identical(vapply(problems(), `[[`, "", "detail")[-1],
	                 c("none of the indicators is in either file; indicators (INDICATOR): Z",
	                   "`indicators` names no indicator",
	                   "`indicator_col` is not one column name",
	                   "a file was not read, so its rows of the indicators cannot be picked; not read: current",
	                   "a file was not read, so its rows of the indicators cannot be picked; not read: the reference"))
	expect_length(compare_log(), 3L)

	# Without indicators, indicator_col is not looked at.
	suppressMessages(suppressWarnings(dw_log_compare(f("cur.csv"), f("ref.csv"), by = keys, indicator_col = 42)))
	expect_length(compare_log(), 4L)
	expect_null(compare_log()[[4]]$scope)

	# Data frames: the call says which rows were read.
	suppressMessages(dw_log_compare(ref[1:2, ], ref, by = keys, indicators = "A"))
	expect_identical(compare_log()[[5]]$call,
	                 'dw_compare(current = subset(<data>, INDICATOR %in% c("A")), reference = subset(<data>, INDICATOR %in% c("A")), by = c("INDICATOR", "REF_AREA", "TIME_PERIOD"), tol = 1e-05)')
})

test_that("report_to: the detailed report is written, recorded and named in the lines", {
	local_log_globals()
	local_run_state()
	d <- tempfile("dw_log_report_")
	dir.create(d)
	withr::defer(unlink(d, recursive = TRUE, force = TRUE))
	cur <- file.path(d, "cur.csv")
	ref <- file.path(d, "ref.csv")
	file.copy(fixture_path("compare_report_current.csv"), cur)
	file.copy(fixture_path("compare_report_reference.csv"), ref)
	keys <- c("REF_AREA", "INDICATOR", "TIME_PERIOD")
	rep_run <- function(out, ...) {
		.capture(dw_log_compare(cur, ref, by = keys, numeric_value_cols = "OBS_VALUE", label = "compare_report",
		                        report_to = out, unit_col = "REF_AREA", group_col = "INDICATOR",
		                        level_names = c("countries", "aggregates"), ...))
	}
	same_as_expected <- function(out) {
		md <- file.path(out, "compare_report_compare.md")
		# the file without its header (#615)
		text <- sub("(> [^\n]*\n)+\n", "", rawToChar(readBin(md, "raw", file.size(md))))
		identical(text, rawToChar(fixture_bytes("expected", "compare_report.md")))
	}

	# A pattern for the base units: three capital letters are AAA, BBB, CCC and DDD.
	out <- file.path(d, "by_pattern")
	r <- rep_run(out, base_units_pattern = "^[A-Z]{3}$")
	expect_true(same_as_expected(out))
	expect_true(file.exists(file.path(out, "compare_report_changed_rows.csv")))
	expect_true(file.exists(file.path(out, "compare_report_by_unit.csv")))
	expect_true(is.list(r$value$report))
	md <- file.path(out, "compare_report_compare.md")
	rec <- log_globals()$dw_compare_log[[1]]
	expect_identical(rec$report, md)
	expect_identical(.dw_run_state_read()$active, FALSE)
	expect_true(any(r$messages == paste0("  report: ", md)) || any(grepl(paste0("report: ", md), r$messages, fixed = TRUE)))
	alert <- paste(r$messages, collapse = "\n")
	expect_match(alert, "REPRODUCIBILITY ALERT: compare_report DIFFERS", fixed = TRUE)
	expect_match(alert, "Fix: read the report, which lists the units that differ", fixed = TRUE)
	for (w in r$warnings) expect_envelope(w, "dw_log_compare")

	# The codes themselves give the same file.
	out <- file.path(d, "by_codes")
	rep_run(out, base_units = c("AAA", "BBB", "CCC", "DDD"))
	expect_true(same_as_expected(out))

	# The header names who produced the deposit, from its record (#615).
	expect_true("> - **Produced by:** not recorded" %in% readLines(md))
	writeLines('{"user": "alice", "written_at": "2026-12-01T10:00:00Z"}', paste0(ref, ".provenance.json"))
	rep_run(out, base_units = c("AAA", "BBB", "CCC", "DDD"))
	md <- file.path(out, "compare_report_compare.md")
	expect_true("> - **Produced by:** alice, 2026-12-01T10:00:00Z" %in% readLines(md))
	rep_run(out, base_units = c("AAA", "BBB", "CCC", "DDD"), indicators = "POP", indicator_col = "INDICATOR")
	expect_true("> - **Produced by:** alice, 2026-12-01T10:00:00Z" %in% readLines(md))
	unlink(paste0(ref, ".provenance.json"))

	# refresh = FALSE keeps the report, and the lines say it is an earlier one.
	writeLines("kept", md)
	r <- rep_run(out, base_units = c("AAA", "BBB", "CCC", "DDD"), refresh = FALSE)
	expect_identical(readLines(md), "kept")
	expect_match(paste(r$messages, collapse = "\n"), "(of an earlier run, kept: `refresh` is FALSE)", fixed = TRUE)
	expect_no_match(paste(r$messages, collapse = "\n"), "Fix: read the report", fixed = TRUE)
	e <- expect_error(dw_log_compare(cur, ref, by = keys, refresh = FALSE), "`report_to` was not given", fixed = TRUE)
	expect_envelope(e, "dw_log_compare")

	# No difference: the report is written all the same, and says so.
	ref2 <- file.path(d, "ref2.csv")
	file.copy(ref, ref2)
	out <- file.path(d, "none")
	r <- .capture(dw_log_compare(ref2, ref, by = keys, numeric_value_cols = "OBS_VALUE", report_to = out,
	                             unit_col = "REF_AREA"))
	expect_length(r$warnings, 0L)
	txt <- readLines(file.path(out, "ref2.csv_compare.md"))
	expect_true("No column differs." %in% txt)
	expect_true("No row of the units differs (6 units)." %in% txt)

	# Without report_to: no report in the record.
	.capture(dw_log_compare(cur, ref, by = keys, numeric_value_cols = "OBS_VALUE"))
	expect_null(log_globals()$dw_compare_log[[7]]$report)
})

test_that("report_to: settings that cannot work stop before anything is read", {
	local_log_globals()
	keys <- c("REF_AREA", "INDICATOR", "TIME_PERIOD")
	d <- tempfile("dw_log_report_")
	bad <- function(..., what) {
		e <- expect_error(dw_log_compare("not_there.csv", "nor_this.csv", by = keys, ...), what, fixed = TRUE)
		expect_envelope(e, "dw_log_compare")
	}
	bad(unit_col = "REF_AREA", what = "`report_to` was not given")
	bad(base_units_pattern = "^A", what = "`report_to` was not given")
	bad(report_to = c("a", "b"), what = "`report_to` must be one folder path")
	bad(report_to = d, base_units = "AAA", what = "need `unit_col`")
	bad(report_to = d, base_units_pattern = "^A", what = "need `unit_col`")
	bad(report_to = d, unit_col = "REF_AREA", base_units = "AAA", base_units_pattern = "^A",
	    what = "`base_units` and `base_units_pattern` were both given")
	bad(report_to = d, unit_col = "REF_AREA", base_units_pattern = "(", what = "must be one regular expression")
	bad(report_to = d, unit_col = "OBS_VALUE", what = "`unit_col` must be one of the `by` columns")
	bad(report_to = d, unit_col = "REF_AREA", group_col = "REF_AREA", what = "same column as `unit_col`")
	bad(report_to = d, unit_col = "REF_AREA", max_lines = 0, what = "`max_lines` must be 1 or more")
	expect_false(dir.exists(d))
	g <- log_globals()
	expect_length(g$dw_compare_log, 0L)
	expect_length(g$dw_repro_problems, 0L)
})
