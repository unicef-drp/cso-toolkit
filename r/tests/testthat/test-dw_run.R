# dw_run(), dw_run_indicators() and dw_run_scope() (#462, PR 2).
#
# Each test builds a repository in a temporary folder: the globals a project
# profile sets (projectFolder, the sandbox and the canonical working-data
# roots, dw_mode), a run plan and its step scripts, and a canonical deposit
# that a full run reproduces. The plan has
#   - gn: a sector whose two shared steps make GN_A and GN_B, with a
#     `compare:` block, and `selects: indicators`;
#   - cpd: a sector with a setup and a finish, and two domains:
#     - cm: a setup, three per-indicator scripts (B needs A; C is compared),
#       a finish that assembles CPD/PT_CM.csv, and a `compare:` block;
#     - pt: one step that writes nothing.
# Each script appends to `dw_test_trail` in the global environment what it
# was given: its name, dw_run_indicators() and dw_run_scope().
#
# Runs never quit R here: quit_on_failure = FALSE, and the test of the quit
# stands a mock in for .dw_run_quit().

# The globals a run reads or makes, put back as they were after each test.
.RUN_GLOBALS <- c("projectFolder", "repoBranch", "repoCommit", "USERNAME", "dw_run_plan", "dw_records_dir", "dw_records_mirror",
                  "teamsFolderCanonical", "dwZDrive", "dw_z_available",
                  "teamsWrkData", "teamsWrkDataCanonical", "dw_mode", "log_message",
                  "dw_test_trail", "dw_test_shared", "dw_test_nested", "dw_test_summary",
                  "dw_run_summary", "dw_created_files", "dw_compare_log", "dw_repro_problems",
                  "dw_output_records", "dw_test_env", "dw_test_src", "dw_test_extra", "dw_test_out")

local_run_globals <- function(.frame = parent.frame()) {
	genv <- globalenv()
	old <- lapply(.RUN_GLOBALS, function(k)
		if (exists(k, envir = genv, inherits = FALSE)) list(get(k, envir = genv)) else NULL)
	names(old) <- .RUN_GLOBALS
	for (k in .RUN_GLOBALS) if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
	wd <- getwd()
	withr::defer({
		.dw_run_cleanup()
		.dw_run_state_clear()
		setwd(wd)
		for (k in .RUN_GLOBALS) {
			if (exists(k, envir = genv, inherits = FALSE)) rm(list = k, envir = genv)
			if (!is.null(old[[k]])) assign(k, old[[k]][[1]], envir = genv)
		}
	}, envir = .frame)
	invisible(NULL)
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

.q <- function(x) paste0('"', x, '"', collapse = ", ")

# A step script: records what it was given; with `out`, writes the rows of
# `codes` (two areas each) to `out` under dw_root("wrk"), keeping only the
# codes dw_run_indicators() asks for.
.step <- function(name, out = NULL, codes = NULL, extra = NULL) {
	c(sprintf('dw_test_trail[[length(dw_test_trail) + 1L]] <- list(step = "%s", codes = dw_run_indicators(), scope = dw_run_scope())', name),
	  if (!is.null(out)) c(
	  	"local({",
	  	sprintf('  f <- file.path(dw_root("wrk"), "%s")', out),
	  	"  dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)",
	  	sprintf('  x <- data.frame(INDICATOR = rep(c(%s), each = 2L), REF_AREA = rep(c("AAA", "BBB"), %d), OBS_VALUE = rep(c(1, 2), %d))',
	  	        .q(codes), length(codes), length(codes)),
	  	"  sel <- dw_run_indicators()",
	  	"  if (!is.null(sel)) x <- x[x$INDICATOR %in% sel, , drop = FALSE]",
	  	"  utils::write.csv(x, f, row.names = FALSE)",
	  	"})"),
	  extra)
}

# The rows a script writes for `codes`.
.rows <- function(codes) data.frame(INDICATOR = rep(codes, each = 2L), REF_AREA = rep(c("AAA", "BBB"), length(codes)),
                                    OBS_VALUE = rep(c(1, 2), length(codes)), stringsAsFactors = FALSE)

.PLAN <- c(
	"code_root: code",
	"sectors:",
	"  gn:",
	"    selects: indicators",
	"    steps: [gn/01.R, gn/02.R]",
	"    compare:",
	"      - {output: gn/dw_gn.csv, reference: canonical, by: [INDICATOR, REF_AREA], numeric_value_cols: [OBS_VALUE]}",
	"  cpd:",
	"    setup: [cpd/setup.R]",
	"    domains:",
	"      cm:",
	"        setup: [cpd/cm/setup.R]",
	"        indicators:",
	"          - {code: A, script: cpd/cm/A.R, output: CPD/cm/A.csv}",
	"          - {code: B, script: cpd/cm/B.R, output: CPD/cm/B.csv, needs: [A]}",
	"          - {code: C, script: cpd/cm/C.R, output: CPD/cm/C.csv, reference: canonical, by: [INDICATOR, REF_AREA]}",
	"        finish: [cpd/cm/finish.R]",
	"        compare:",
	"          - {output: CPD/PT_CM.csv, reference: canonical, by: [INDICATOR, REF_AREA]}",
	"      pt:",
	"        steps: [cpd/pt/run.R]",
	"    finish: [cpd/finish.R]")

# Write a step script of the project.
put_script <- function(root, rel, lines) {
	f <- file.path(root, "code", rel)
	dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
	writeLines(lines, f)
}

# The project: scripts, plan, deposit, and the profile's globals (reviewer
# mode by default: the outputs go to the sandbox).
local_project <- function(plan = .PLAN, mode = "reviewer", .frame = parent.frame()) {
	local_run_globals(.frame = .frame)
	root <- tempfile("dw_run_test_")
	dir.create(root)
	withr::defer(unlink(root, recursive = TRUE, force = TRUE), envir = .frame)
	root <- normalizePath(root, winslash = "/")
	put_script(root, "gn/01.R", .step("gn/01"))
	put_script(root, "gn/02.R", .step("gn/02", "gn/dw_gn.csv", c("GN_A", "GN_B")))
	put_script(root, "cpd/setup.R", .step("cpd/setup"))
	put_script(root, "cpd/cm/setup.R", .step("cm/setup"))
	for (k in c("A", "B", "C")) put_script(root, sprintf("cpd/cm/%s.R", k), .step(paste0("cm/", k), sprintf("CPD/cm/%s.csv", k), k))
	put_script(root, "cpd/cm/finish.R", .step("cm/finish", extra = c(
		"local({",
		'  w <- dw_root("wrk")',
		'  x <- do.call(rbind, lapply(c("A", "B", "C"), function(k) utils::read.csv(file.path(w, "CPD", "cm", paste0(k, ".csv")))))',
		'  utils::write.csv(x, file.path(w, "CPD", "PT_CM.csv"), row.names = FALSE)',
		"})")))
	put_script(root, "cpd/pt/run.R", .step("pt/run"))
	put_script(root, "cpd/finish.R", .step("cpd/finish"))
	writeLines(plan, file.path(root, "run_plan.yml"))
	dep <- file.path(root, "deposit")
	put_dep <- function(rel, x) {
		f <- file.path(dep, rel)
		dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
		utils::write.csv(x, f, row.names = FALSE)
	}
	put_dep("gn/dw_gn.csv", .rows(c("GN_A", "GN_B")))
	for (k in c("A", "B", "C")) put_dep(sprintf("CPD/cm/%s.csv", k), .rows(k))
	put_dep("CPD/PT_CM.csv", .rows(c("A", "B", "C")))
	sandbox <- file.path(root, "sandbox")
	dir.create(sandbox)
	genv <- globalenv()
	assign("projectFolder", root, envir = genv)
	assign("USERNAME", "tester", envir = genv)
	assign("teamsWrkDataCanonical", dep, envir = genv)
	assign("teamsWrkData", if (identical(mode, "producer")) dep else sandbox, envir = genv)
	if (!is.null(mode)) assign("dw_mode", mode, envir = genv)
	assign("dw_test_trail", list(), envir = genv)
	root
}

# The steps that ran, by name, and what each was given.
trail <- function() get("dw_test_trail", envir = globalenv())
ran <- function() vapply(trail(), `[[`, "", "step")
given <- function(step) Filter(function(t) identical(t$step, step), trail())[[1]]
reset_trail <- function() assign("dw_test_trail", list(), envir = globalenv())

# A run, captured, that never quits.
run <- function(..., on_error = "continue", quit_on_failure = FALSE, log_file = FALSE) {
	.capture(dw_run(..., on_error = on_error, quit_on_failure = quit_on_failure, log_file = log_file))
}

# The run is over: nothing of it is left in the session.
expect_run_cleared <- function() {
	expect_false(exists("log_message", envir = globalenv(), inherits = FALSE))
	expect_null(dw_run_indicators())
	expect_false(isTRUE(.dw_run_state_read()$active))
	expect_setequal(setdiff(ls(.dw_run_ctx, all.names = TRUE), "scope_seen"), character(0))
}

# ---------------------------------------------------------------------------
# The plan template
# ---------------------------------------------------------------------------

test_that("the toolkit's plan template is a valid plan, and lists its steps in order", {
	tmpl <- testthat::test_path("..", "..", "..", "templates", "metadata", "run_plan.yml")
	skip_if_not(file.exists(tmpl), "the repository's templates are not here (R CMD check)")
	root <- local_project()
	file.copy(tmpl, file.path(root, "run_plan.yml"), overwrite = TRUE)
	txt <- readLines(tmpl)
	txt <- sub("#.*$", "", txt)
	scripts <- unique(unlist(regmatches(txt, gregexpr("[A-Za-z0-9_./-]+\\.R\\b", txt))))
	expect_gt(length(scripts), 5L)
	for (s in scripts) put_script(root, s, "invisible(NULL)")
	res <- .capture(dw_run(action = "plan"))
	df <- res$value
	expect_equal(unique(df$node), c("gn", "cpd", "cpd/cm", "cpd/pt"))
	expect_equal(df$kind, c("steps", "steps", "compare", "setup", "setup", "indicator", "indicator",
	                        "indicator", "finish", "compare", "steps"))
	# gn says `selects: indicators`, so one of its codes can be planned alone
	df1 <- .capture(dw_run(sector = "gn", indicator = "XX_CODE", action = "plan"))$value
	expect_equal(df1$kind, c("steps", "steps", "compare"))
	expect_equal(unique(df1$indicators), "XX_CODE")
	expect_length(trail(), 0L)
})

# ---------------------------------------------------------------------------
# What runs, level by level (plan section 3.6)
# ---------------------------------------------------------------------------

test_that("each level runs what section 3.6 says, in order", {
	root <- local_project()
	whole <- run()$value
	expect_equal(ran(), c("gn/01", "gn/02", "cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish",
	                      "pt/run", "cpd/finish"))
	# the comparisons come after the node's steps and finish
	st <- whole$steps
	expect_equal(st$step, c("gn/01.R", "gn/02.R", "gn/dw_gn.csv", "cpd/setup.R", "cpd/cm/setup.R", "cpd/cm/A.R",
	                        "cpd/cm/B.R", "cpd/cm/C.R", "cpd/cm/finish.R", "CPD/PT_CM.csv", "cpd/pt/run.R",
	                        "cpd/finish.R"))
	expect_true(all(st$status == "ok"))

	reset_trail()
	run(sector = "cpd")
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish", "pt/run", "cpd/finish"))

	reset_trail()
	res <- run(sector = "cpd", domain = "cm")$value
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish"))
	expect_equal(res$nodes$node, "cpd/cm")

	# an indicator with its own script: setups, its needs, then itself; no finish
	reset_trail()
	res <- run(indicator = "B")$value
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B"))
	expect_equal(given("cm/A")$codes, "A")
	expect_equal(given("cm/B")$codes, "B")
	expect_equal(given("cm/setup")$codes, c("A", "B"))
	expect_equal(res$rows, .rows("B"), ignore_attr = TRUE)

	# an indicator made by shared steps: the node's steps, given the code; no finish
	reset_trail()
	res <- run(sector = "gn", indicator = "GN_A")$value
	expect_equal(ran(), c("gn/01", "gn/02"))
	expect_equal(given("gn/01")$codes, "GN_A")
	expect_equal(given("gn/02")$codes, "GN_A")
	# the fresh rows are the ones just written, not the deposit's
	expect_equal(res$rows, .rows("GN_A"), ignore_attr = TRUE)
	# only the code that ran is compared, so the other is not reported removed
	expect_equal(res$verdict, "clean")
	cmp <- res$records$gn$comparisons[[1]]
	expect_equal(cmp$summary$removed, 0)
})

test_that("several values: each node's setup runs once, each `needs` once, in plan order", {
	root <- local_project()
	run(indicator = c("C", "B"))
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C"))

	reset_trail()
	run(indicator = c("B", "A"))
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B"))

	reset_trail()
	run(sector = c("cpd", "gn"))
	expect_equal(ran(), c("gn/01", "gn/02", "cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish",
	                      "pt/run", "cpd/finish"))

	reset_trail()
	run(sector = "cpd", domain = c("pt", "cm"))
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish", "pt/run"))

	reset_trail()
	res <- run(sector = "gn", indicator = c("GN_B", "GN_A"))$value
	expect_equal(ran(), c("gn/01", "gn/02"))
	expect_setequal(given("gn/02")$codes, c("GN_A", "GN_B"))
	expect_equal(nrow(res$rows), 4L)

	# a code with its own script and a code made by shared steps, in one call
	reset_trail()
	run(sector = c("gn", "cpd"), indicator = c("A", "GN_B"))
	expect_equal(ran(), c("gn/01", "gn/02", "cpd/setup", "cm/setup", "cm/A"))
})

test_that("the finish is skipped on a run of some indicators, and after a failed domain", {
	root <- local_project()
	res <- run(indicator = "A")$value
	expect_false("cm/finish" %in% ran())
	expect_match(res$notes, 'dw_run\\(sector = "cpd", domain = "cm"\\) remakes it', all = FALSE)
	expect_false("CPD/PT_CM.csv" %in% res$steps$step)

	put_script(root, "cpd/pt/run.R", c(.step("pt/run"), 'stop("pt broke")'))
	reset_trail()
	res <- run(sector = "cpd")$value
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish", "pt/run"))
	fin <- res$steps[res$steps$step == "cpd/finish.R", ]
	expect_equal(fin$status, "skipped")
	expect_equal(fin$message, "a domain of this sector failed")
	expect_equal(res$verdict, "errors")
	expect_equal(res$nodes$verdict[res$nodes$node == "cpd/pt"], "errors")
	expect_equal(res$nodes$verdict[res$nodes$node == "cpd/cm"], "clean")
})

# ---------------------------------------------------------------------------
# on_error, and the run state cleared whatever way a run ends
# ---------------------------------------------------------------------------

test_that("on_error = \"continue\" ends the node, logs the call stack, and goes on", {
	root <- local_project()
	put_script(root, "gn/01.R", c(.step("gn/01"), 'stop("gn broke")'))
	log <- file.path(root, "logs", "run.txt")
	res <- run(on_error = "continue", log_file = log)
	expect_equal(ran(), c("gn/01", "cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish", "pt/run", "cpd/finish"))
	st <- res$value$steps
	expect_equal(st$status[st$node == "gn"], c("error", "skipped", "skipped"))
	expect_equal(st$message[st$step == "gn/01.R"], "gn broke")
	expect_equal(res$value$verdict, "errors")
	expect_match(res$messages, "Error in gn/01.R \\| Message: gn broke", all = FALSE)
	txt <- readLines(log, encoding = "UTF-8")
	expect_match(txt, "Error in gn/01.R", all = FALSE)
	expect_match(txt, "call stack \\(most recent last\\)", all = FALSE)
	expect_match(txt, "completed WITH ERRORS", all = FALSE)
	# the stack is in the log, not on the console
	expect_false(any(grepl("call stack \\(most", res$messages)))
	expect_run_cleared()
})

test_that("on_error = \"stop\" logs the error, raises it again and clears the run", {
	root <- local_project()
	put_script(root, "cpd/cm/A.R", c(.step("cm/A"), 'dw_test_shared <- "made before the error"', 'stop("A broke")'))
	log <- file.path(root, "logs", "run.txt")
	wd <- getwd()
	expect_error(.capture(dw_run(sector = "cpd", domain = "cm", on_error = "stop", quit_on_failure = FALSE,
	                             log_file = log)), "A broke")
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A"))
	# the objects are still there for debugging
	expect_equal(get("dw_test_shared", envir = globalenv()), "made before the error")
	# the selection, the log_message() binding, the run state and the folder are cleared
	expect_run_cleared()
	expect_equal(getwd(), wd)
	# the log is closed, and says where the run stopped
	cons <- showConnections(all = FALSE)
	expect_false(any(normalizePath(cons[, "description"], winslash = "/", mustWork = FALSE) ==
	                 normalizePath(log, winslash = "/")))
	txt <- readLines(log, encoding = "UTF-8")
	expect_match(txt, "Error in cpd/cm/A.R \\| Message: A broke", all = FALSE)
	expect_match(txt, "dw_run\\(\\) stopped at cpd/cm/A.R", all = FALSE)
	# a later manual source() of a step inherits no selection
	reset_trail()
	.capture(source(file.path(root, "code", "gn", "02.R"), local = globalenv()))
	expect_null(given("gn/02")$codes)
	expect_equal(nrow(utils::read.csv(file.path(root, "sandbox", "gn", "dw_gn.csv"))), 4L)
})

test_that("an error before any step, inside the run, also clears it", {
	root <- local_project()
	# a step's dw_run() with a bad argument errors inside the outer run's step
	put_script(root, "gn/01.R", c(.step("gn/01"), 'dw_run(action = "nonsense")'))
	expect_error(.capture(dw_run(sector = "gn", on_error = "stop", quit_on_failure = FALSE, log_file = FALSE)),
	             "must be \"export\", \"load\" or \"plan\"")
	expect_run_cleared()
})

# ---------------------------------------------------------------------------
# log_message(), the run log and the lines
# ---------------------------------------------------------------------------

test_that("the run binds its own log_message(), and puts back the one that was there", {
	root <- local_project()
	put_script(root, "gn/01.R", c(.step("gn/01"), 'log_message("a line from a step")'))
	log <- file.path(root, "logs", "run.txt")
	run(sector = "gn", log_file = log)
	expect_match(readLines(log, encoding = "UTF-8"), "\\] a line from a step$", all = FALSE)
	expect_false(exists("log_message", envir = globalenv(), inherits = FALSE))

	# one bound before the run: not called during it, and put back after
	got <- character(0)
	assign("log_message", function(msg) got <<- c(got, msg), envir = globalenv())
	mine <- get("log_message", envir = globalenv())
	run(sector = "gn", log_file = log)
	expect_length(got, 0L)
	expect_match(readLines(log, encoding = "UTF-8"), "\\] a line from a step$", all = FALSE)
	expect_identical(get("log_message", envir = globalenv()), mine)
})

test_that("a log_message() left on a closed log, by a project conductor that ended, is not used", {
	# What run_DW-Production.R leaves in the session once it has ended: a
	# log_message() that writes to log_con, which it closed. R gives that
	# connection's number to the next file it opens, here the run log.
	root <- local_project()
	put_script(root, "gn/01.R", c(.step("gn/01"), 'log_message("a line from a step")'))
	e <- new.env()
	old <- file.path(root, "logs", "old_run.txt")
	dir.create(dirname(old), recursive = TRUE, showWarnings = FALSE)
	e$log_con <- file(old, open = "wt")
	stale <- function(msg) {
		writeLines(paste("[stale]", msg), con = log_con)
		message(msg)
	}
	environment(stale) <- e
	close(e$log_con)
	assign("log_message", stale, envir = globalenv())
	log <- file.path(root, "logs", "run.txt")
	res <- run(sector = "gn", log_file = log)$value
	expect_equal(res$steps$status, c("ok", "ok", "ok"))
	txt <- readLines(log, encoding = "UTF-8")
	expect_match(txt, "\\] a line from a step$", all = FALSE)
	expect_false(any(grepl("[stale]", txt, fixed = TRUE)))
	expect_identical(get("log_message", envir = globalenv()), stale)
})

test_that("the run log: the default name, a path of one's own, or none; and the lines", {
	root <- local_project()
	res <- .capture(dw_run(sector = "gn", on_error = "continue", quit_on_failure = FALSE))
	log <- file.path(root, "logs", "dw_run_nobranch_tester.txt")
	expect_true(file.exists(log))
	expect_equal(normalizePath(res$value$log_file, winslash = "/"), normalizePath(log, winslash = "/"))
	txt <- readLines(log, encoding = "UTF-8")
	expect_match(txt[1], "^\\[\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}\\] \U0001f680 Starting dw_run\\(sector = \"gn\"\\)$")
	expect_match(txt[2], "User: tester \\| Mode: reviewer")
	expect_match(txt, "\u25b6\ufe0f Running gn/01.R", all = FALSE)
	expect_match(txt, "\u2705 Completed gn/01.R \\| Duration: ", all = FALSE)
	expect_match(txt, "=== Sector gn ===", all = FALSE)
	expect_match(txt, "\U0001f3af dw_run\\(\\) completed -- all outputs reproduce the canonical reference.", all = FALSE)
	# the console has the same lines
	expect_match(res$messages, "\u25b6\ufe0f Running gn/02.R", all = FALSE)

	run(sector = "gn", log_file = "elsewhere/mine.txt")
	expect_true(file.exists(file.path(root, "elsewhere", "mine.txt")))

	unlink(file.path(root, "logs"), recursive = TRUE)
	res <- run(sector = "gn", log_file = FALSE)
	expect_false(dir.exists(file.path(root, "logs")))
	expect_null(res$value$log_file)

	# verbose = FALSE: the verdict still shows, the step lines do not
	res <- .capture(dw_run(sector = "gn", on_error = "continue", quit_on_failure = FALSE, log_file = FALSE,
	                       verbose = FALSE))
	expect_false(any(grepl("Running gn/01.R", res$messages)))
	expect_match(res$messages, "Run summary:", all = FALSE)
})

# ---------------------------------------------------------------------------
# Nesting
# ---------------------------------------------------------------------------

test_that("a dw_run() inside a step uses the run's log and records, gives no verdict and never quits", {
	root <- local_project()
	put_script(root, "cpd/pt/run.R", c(.step("pt/run"), 'stop("pt broke")'))
	put_script(root, "gn/02.R", c(.step("gn/02", "gn/dw_gn.csv", c("GN_A", "GN_B")),
		'dw_test_nested <- dw_run(sector = "cpd", domain = "pt", on_error = "continue", quit_on_failure = TRUE)'))
	quits <- integer(0)
	local_mocked_bindings(.dw_run_quit = function(status) quits <<- c(quits, status))
	log <- file.path(root, "logs", "run.txt")
	res <- run(sector = "gn", log_file = log)$value
	expect_equal(ran(), c("gn/01", "gn/02", "cpd/setup", "pt/run"))
	nested <- get("dw_test_nested", envir = globalenv())
	expect_true(nested$nested)
	expect_null(nested$verdict)
	expect_equal(nested$steps$step, c("cpd/setup.R", "cpd/pt/run.R"))
	# the outer run has the nested steps, their records and their error
	expect_true("cpd/pt/run.R" %in% res$steps$step)
	expect_equal(res$verdict, "errors")
	expect_setequal(res$nodes$node, c("gn", "cpd/pt"))
	# the gn node is still gn's after the nested run: its comparison is gn's
	expect_length(res$records$gn$comparisons, 1L)
	# one log: one start line, the nested lines in it
	txt <- readLines(log, encoding = "UTF-8")
	expect_equal(sum(grepl("Starting dw_run", txt)), 1L)
	expect_match(txt, "Error in cpd/pt/run.R", all = FALSE)
	expect_equal(sum(grepl("Run summary:", txt)), 1L)
	expect_length(quits, 0L)
	expect_run_cleared()
})

test_that("a step that runs its own node again is stopped", {
	root <- local_project()
	put_script(root, "gn/01.R", c(.step("gn/01"), 'dw_run(sector = "gn")'))
	res <- run(sector = "gn")$value
	expect_equal(res$steps$status[1], "error")
	expect_match(res$steps$message[1], "runs gn again, which would never end")
	expect_equal(ran(), "gn/01")
})

# ---------------------------------------------------------------------------
# Selections the plan cannot run, and plan rules: nothing runs
# ---------------------------------------------------------------------------

test_that("a selection the plan cannot run stops at the start, naming the node", {
	root <- local_project()
	stops <- function(..., pattern) {
		e <- expect_error(.capture(dw_run(..., on_error = "continue", quit_on_failure = FALSE, log_file = FALSE)), pattern)
		expect_envelope(e, "dw_run")
		e
	}
	stops(sector = "xx", pattern = "\"xx\" is not a sector of the run plan")
	stops(domain = "cm", pattern = "`domain` needs `sector`")
	stops(sector = "cpd", domain = "fgm", pattern = "\"fgm\" is not a domain of cpd")
	stops(sector = "gn", domain = "cm", pattern = "\"cm\" is not a domain of gn")
	stops(sector = c("gn", "cpd"), domain = "cm", pattern = "\"gn\" has none of the domains asked for")
	stops(indicator = "GN_A", pattern = "GN_A is not a per-indicator script in the run plan")
	stops(sector = "gn", indicator = "A", pattern = "A is a per-indicator script of cpd/cm, which is not in the selection")
	# a node that does not say `selects: indicators`: the calls that work
	writeLines(setdiff(.PLAN, "    selects: indicators"), file.path(root, "run_plan.yml"))
	e <- stops(sector = "gn", indicator = "GN_A", pattern = "gn does not say `selects: indicators`")
	expect_match(conditionMessage(e), 'dw_run\\(sector = "gn"\\)')
	expect_match(conditionMessage(e), 'dw_run\\(sector = "gn", indicator = "GN_A", action = "load"\\)')
	# the same selection can still be read
	got <- .capture(dw_run(sector = "gn", indicator = "GN_A", action = "load"))$value
	expect_equal(unique(got$INDICATOR), "GN_A")
	stops(sector = 1, pattern = "`sector` must be NULL or one or more names")
	stops(action = "check", pattern = "action = \"check\" is not available yet")
	e <- expect_error(dw_run(on_error = "maybe", quit_on_failure = FALSE), "`on_error` must be \"stop\" or \"continue\"")
	expect_envelope(e, "dw_run")
	expect_length(trail(), 0L)
	expect_length(list.files(file.path(root, "sandbox"), recursive = TRUE), 0L)
})

test_that("the plan rules stop the run before anything runs", {
	root <- local_project()
	bad <- function(plan, pattern) {
		writeLines(plan, file.path(root, "run_plan.yml"))
		e <- expect_error(.capture(dw_run(on_error = "continue", quit_on_failure = FALSE, log_file = FALSE)), pattern)
		expect_envelope(e, "dw_run")
		expect_match(conditionMessage(e), "The run plan has \\d+ problems?, so nothing was run")
		expect_length(trail(), 0L)
	}
	swap <- function(from, to) sub(from, to, .PLAN, fixed = TRUE)
	bad(swap("gn/02.R]", "gn/03.R]"), "gn: steps: gn/03.R: the file does not exist")
	put_script(root, "gn/02.do", "* a Stata step")
	bad(swap("gn/02.R]", "gn/02.do]"), "gn/02.do: a Stata do-file; dw_run\\(\\) runs R steps only")
	bad(append(.PLAN, c("      pt:", "        steps: [cpd/pt/run.R]"), after = match("        steps: [cpd/pt/run.R]", .PLAN)),
	    "two siblings share the name \"pt\"")
	bad(c(.PLAN, "  gn:", "    steps: [gn/01.R]"), "two siblings share the name \"gn\"")
	bad(swap("needs: [A]", "needs: [Z]"), "cpd/cm: indicator B: needs Z, which is not an indicator of cpd/cm")
	bad(swap("needs: [A]", "needs: [C]"), "needs C, which comes later in the list")
	bad(swap("needs: [A]", "needs: [B]"), "cpd/cm: indicator B: needs itself")
	bad(swap("{output: CPD/PT_CM.csv, reference: canonical, ", "{output: CPD/PT_CM.csv, "),
	    "cpd/cm: compare\\[1\\]: has no `reference`")
	bad(swap("{output: CPD/PT_CM.csv, reference: canonical, ", "{reference: canonical, "),
	    "cpd/cm: compare\\[1\\]: has no `output`")
	bad(swap("    selects: indicators", "    selects: everything"), "`selects` can only be `indicators`")
	bad(swap("    selects: indicators", "    choose: indicators"), "gn: unknown key \"choose\"")
	# the plan file itself
	e <- expect_error(.capture(dw_run(plan = "nope.yml", quit_on_failure = FALSE)), "The run plan is not there")
	expect_envelope(e, "dw_run")
	# the project profile is not loaded
	rm("projectFolder", envir = globalenv())
	expect_error(.capture(dw_run(quit_on_failure = FALSE)), "`projectFolder` is not set")
})

test_that("a record that cannot be completed is a warning, and the run stands (#602)", {
	local_project()
	assign("dw_records_dir", "work/records", envir = globalenv())
	on.exit(rm("dw_records_dir", envir = globalenv()), add = TRUE)
	local_mocked_bindings(.dw_run_records_mirror = function(...) stop("no space left"))
	r <- .capture(dw_run(sector = "gn"))
	expect_match(r$warnings, "RUN_RECORD_INCOMPLETE: The record of this run could not be completed: no space left", fixed = TRUE, all = FALSE)
	expect_true(file.exists(r$value$log_file))
})

test_that("the profile's dw_records_dir gives every run a folder of its own, by sector", {
	root <- local_project()
	assign("dw_records_dir", "work/records", envir = globalenv())
	a_run <- "[0-9]{8}T[0-9]{6}Z_reviewer_tester(_[0-9]+)?"
	in_dir <- function(folder) list.files(file.path(root, "work", "records", folder, "runs"))

	# one sector: its own folder, and in it the folder of the run
	res <- run(sector = "gn", log_file = NULL)$value
	expect_match(res$log_file, paste0("/work/records/gn/runs/", a_run, "/log[.]txt$"))
	expect_true(file.exists(res$log_file))
	expect_match(readLines(res$log_file, encoding = "UTF-8"), "=== Sector gn ===", all = FALSE)
	expect_false(dir.exists(file.path(root, "logs")))

	# a second run keeps the first one's folder, also when both began in the same second
	res2 <- run(sector = "gn", log_file = NULL)$value
	expect_false(identical(res2$log_file, res$log_file))
	expect_length(in_dir("gn"), 2L)
	now <- as.POSIXct("2026-01-02 03:04:05", tz = "UTC")
	rec <- file.path(root, "work", "records")
	first <- .dw_run_folder(rec, "gn", "reviewer", "tester", now)
	expect_identical(basename(first), "20260102T030405Z_reviewer_tester")
	dir.create(first, recursive = TRUE)
	expect_identical(basename(.dw_run_folder(rec, "gn", "reviewer", "tester", now)), "20260102T030405Z_reviewer_tester_2")
	dir.create(paste0(first, "_2"))
	expect_identical(basename(.dw_run_folder(rec, "gn", "reviewer", "tester", now)), "20260102T030405Z_reviewer_tester_3")
	# the time is UTC whatever the session's zone, and a name is made safe for a folder
	expect_identical(basename(.dw_run_folder("L", "gn", "producer", "a b/c", as.POSIXct("2026-01-02 03:04:05", tz = "Asia/Tokyo"))),
	                 "20260101T180405Z_producer_a-b-c")

	# a domain alone is still its sector's; more than one sector goes to _all
	res <- run(sector = "cpd", domain = "cm", log_file = NULL)$value
	expect_match(res$log_file, paste0("/work/records/cpd/runs/", a_run, "/log[.]txt$"))
	res <- run(log_file = NULL)$value
	expect_match(res$log_file, paste0("/work/records/_all/runs/", a_run, "/log[.]txt$"))
	expect_identical(.dw_run_folder("L", c("gn", "cpd", "cpd/cm"), "local", "u", now), "L/_all/runs/20260102T030405Z_local_u")
	expect_identical(.dw_run_folder("L", c("cpd", "cpd/cm"), "local", "u", now), "L/cpd/runs/20260102T030405Z_local_u")

	# the argument still wins, and FALSE still writes none
	res <- run(sector = "gn", log_file = "elsewhere/mine.txt")$value
	expect_equal(normalizePath(res$log_file, winslash = "/"),
	             normalizePath(file.path(root, "elsewhere", "mine.txt"), winslash = "/"))
	n <- length(in_dir("gn"))
	expect_null(run(sector = "gn", log_file = FALSE)$value$log_file)
	expect_length(in_dir("gn"), n)

	# an absolute folder is used as it is
	abs <- file.path(normalizePath(tempdir(), winslash = "/"), paste0("dwrecords_", as.integer(Sys.time())))
	on.exit(unlink(abs, recursive = TRUE), add = TRUE)
	assign("dw_records_dir", abs, envir = globalenv())
	res <- run(sector = "gn", log_file = NULL)$value
	expect_match(res$log_file, paste0("^", abs, "/gn/runs/", a_run, "/log[.]txt$"))

	# without the setting, the log is where it always was
	rm("dw_records_dir", envir = globalenv())
	res <- run(sector = "gn", log_file = NULL)$value
	expect_match(res$log_file, "/logs/dw_run_[^/]+[.]txt$")
})

test_that("a run's folder is closed with run.json and the current records of its folders", {
	skip_if_not_installed("jsonlite")
	root <- local_project()
	assign("dw_records_dir", "work/records", envir = globalenv())
	assign("repoBranch", "feat/x", envir = globalenv()); assign("repoCommit", "abc1234", envir = globalenv())
	sector_dir <- file.path(root, "work", "records", "gn")
	dir.create(sector_dir, recursive = TRUE)
	writeLines("files: {}", file.path(sector_dir, "manifest.yml"))
	writeLines("verdict: reproduces", file.path(sector_dir, "review.yml"))

	res <- run(sector = "gn", log_file = NULL)
	dir <- dirname(res$value$log_file)
	expect_match(res$messages, "Run record: ", all = FALSE, fixed = TRUE)
	kept <- c("records/gn/manifest.yml", "records/gn/review.yml")
	expect_setequal(list.files(dir, recursive = TRUE), c("log.txt", kept, "run.json"))
	expect_identical(readLines(file.path(dir, "records", "gn", "review.yml")), "verdict: reproduces")
	j <- jsonlite::read_json(file.path(dir, "run.json"))
	expect_identical(j$format, "dw_run.record/1")
	expect_identical(j$run, basename(dir))
	expect_identical(c(j$mode, j$user, j$branch, j$commit), c("reviewer", "tester", "feat/x", "abc1234"))
	expect_identical(unlist(j$nodes), "gn")
	expect_identical(unlist(j$folders), "gn")
	expect_identical(j$verdict, res$value$verdict)
	expect_identical(j$toolkit, dw_toolkit_version())
	expect_match(c(j$started, j$finished), "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")
	expect_identical(vapply(j$steps, `[[`, "", "step"), res$value$steps$step)
	expect_identical(vapply(j$steps, `[[`, "", "status"), res$value$steps$status)
	# every file of the folder but run.json itself, each with the SHA-256 it has now: the log was closed first
	expect_identical(vapply(j$files, `[[`, "", "file"), c("log.txt", kept))
	skip_if_not_installed("digest")
	expect_identical(vapply(j$files, `[[`, "", "sha256"),
	                 vapply(c("log.txt", kept),
	                        function(f) digest::digest(file = file.path(dir, f), algo = "sha256"), "", USE.NAMES = FALSE))

	# a run that stops is recorded as stopped
	put_script(root, "gn/01.R", "stop('boom')")
	stopped <- .capture(try(dw_run(sector = "gn", on_error = "stop", quit_on_failure = FALSE), silent = TRUE))
	last <- file.path(sector_dir, "runs", max(list.files(file.path(sector_dir, "runs"))))
	expect_false(identical(last, dir))
	expect_identical(jsonlite::read_json(file.path(last, "run.json"))$verdict, "STOPPED")

	# no folder, no record: a log of one's own, or none
	n <- length(list.files(file.path(sector_dir, "runs")))
	run(sector = "gn", log_file = "out/run.txt")
	run(sector = "gn", log_file = FALSE)
	expect_length(list.files(file.path(sector_dir, "runs")), n)
	expect_false(file.exists(file.path(root, "out", "run.json")))
})

test_that("a run keeps the records of every folder of the working data it writes to", {
	skip_if_not_installed("jsonlite")
	root <- local_project()
	assign("dw_records_dir", "work/records", envir = globalenv())
	# the sector cpd writes its working data into the folder CPD
	p <- .dw_run_read_plan(file.path(root, "run_plan.yml"), root)
	expect_identical(.dw_run_data_folders(p$nodes["gn"]), "gn")
	expect_identical(.dw_run_data_folders(p$nodes[c("cpd", "cpd/cm", "cpd/pt")]), c("CPD", "cpd"))
	expect_identical(.dw_run_data_folders(list(list(sector = "x", indicators = list(list(output = "top.csv")), compare = list()))),
	                 c("_root", "x"))
	data_dir <- file.path(root, "work", "records", "CPD")
	dir.create(data_dir, recursive = TRUE)
	writeLines("verdict: differs", file.path(data_dir, "review.yml"))
	writeLines("files: {}", file.path(data_dir, "manifest.yml"))

	res <- run(sector = "cpd", log_file = NULL)
	dir <- dirname(res$value$log_file)
	expect_match(dir, "/work/records/cpd/runs/[^/]+$")
	expect_identical(readLines(file.path(dir, "records", "CPD", "review.yml")), "verdict: differs")
	expect_identical(readLines(file.path(dir, "records", "CPD", "manifest.yml")), "files: {}")
	j <- jsonlite::read_json(file.path(dir, "run.json"))
	expect_identical(unlist(j$folders), c("CPD", "cpd"))
	expect_true(all(c("records/CPD/manifest.yml", "records/CPD/review.yml") %in% vapply(j$files, `[[`, "", "file")))

	# a producer's run copies the manifest of that folder to the shared store, not the review file
	teams <- file.path(root, "shared_teams")
	dir.create(teams)
	assign("teamsFolderCanonical", teams, envir = globalenv())
	assign("dw_mode", "producer", envir = globalenv())
	assign("teamsWrkData", get("teamsWrkDataCanonical", envir = globalenv()), envir = globalenv())
	run(sector = "cpd", log_file = NULL)
	expect_identical(readLines(file.path(teams, "work", "records", "CPD", "manifest.yml")), "files: {}")
	expect_false("review.yml" %in% list.files(file.path(teams, "work", "records", "CPD")))
})

test_that("a producer's finished runs are copied to the shared stores, nothing there is replaced, and a reviewer's run copies nothing", {
	skip_if_not_installed("jsonlite")
	root <- local_project()
	assign("dw_records_dir", "work/records", envir = globalenv())
	teams <- file.path(root, "shared_teams"); z <- file.path(root, "shared_z")
	dir.create(teams); dir.create(z)
	assign("teamsFolderCanonical", teams, envir = globalenv())
	assign("dwZDrive", z, envir = globalenv()); assign("dw_z_available", TRUE, envir = globalenv())
	runs_of <- function(store) list.files(file.path(store, "work", "records", "gn", "runs"))
	sector_dir <- file.path(root, "work", "records", "gn")
	dir.create(sector_dir, recursive = TRUE)
	writeLines("files: {}", file.path(sector_dir, "manifest.yml"))

	# a reviewer's run copies nothing to the stores (review of #575: dw_save()
	# writes nothing there in reviewer mode either)
	res0 <- run(sector = "gn", log_file = NULL)
	expect_true(file.exists(file.path(dirname(res0$value$log_file), "run.json")))
	expect_false(any(grepl("copied to", res0$messages, fixed = TRUE)))
	expect_false(dir.exists(file.path(teams, "work")))
	expect_false(dir.exists(file.path(z, "work")))

	# a producer's run: its folder in both stores, the same files, and the
	# manifest of the deposit it wrote; not the reviewer's run before it
	assign("dw_mode", "producer", envir = globalenv())
	assign("teamsWrkData", get("teamsWrkDataCanonical", envir = globalenv()), envir = globalenv())
	res <- run(sector = "gn", log_file = NULL)
	id <- basename(dirname(res$value$log_file))
	expect_true(grepl("_producer_tester", id, fixed = TRUE))
	expect_match(res$messages, "Run record copied to teams: ", all = FALSE, fixed = TRUE)
	expect_match(res$messages, "Run record copied to z: ", all = FALSE, fixed = TRUE)
	for (store in c(teams, z)) {
		expect_identical(runs_of(store), id)
		there <- file.path(store, "work", "records", "gn", "runs", id)
		expect_setequal(list.files(there, recursive = TRUE), list.files(dirname(res$value$log_file), recursive = TRUE))
		expect_identical(readLines(file.path(there, "run.json")), readLines(file.path(dirname(res$value$log_file), "run.json")))
		expect_setequal(list.files(file.path(store, "work", "records", "gn"), all.files = TRUE, no.. = TRUE), c("manifest.yml", "runs"))
		expect_identical(readLines(file.path(store, "work", "records", "gn", "manifest.yml")), "files: {}")
	}

	# a store that could not be reached is brought up to date by the next run that reaches it
	assign("dw_z_available", FALSE, envir = globalenv())
	res2 <- run(sector = "gn", log_file = NULL)
	id2 <- basename(dirname(res2$value$log_file))
	expect_setequal(runs_of(teams), c(id, id2))
	expect_identical(runs_of(z), id)
	assign("dw_z_available", TRUE, envir = globalenv())
	# what a store has is never replaced: a file changed there stays as it is
	writeLines("changed in the store", file.path(teams, "work", "records", "gn", "runs", id, "log.txt"))
	res3 <- run(sector = "gn", log_file = NULL)
	id3 <- basename(dirname(res3$value$log_file))
	expect_match(res3$messages, "Run record copied to z: .*\\(2 runs\\)", all = FALSE)
	expect_setequal(runs_of(z), c(id, id2, id3))
	expect_identical(readLines(file.path(teams, "work", "records", "gn", "runs", id, "log.txt")), "changed in the store")

	# a store that cannot be written: said, and the run is not affected
	assign("teamsFolderCanonical", file.path(root, "run_plan.yml", "not_a_folder"), envir = globalenv())
	res4 <- run(sector = "gn", log_file = NULL)
	expect_match(res4$messages, "Run record NOT copied to teams", all = FALSE, fixed = TRUE)
	expect_identical(res4$value$verdict, res$value$verdict)
	expect_true(file.exists(file.path(dirname(res4$value$log_file), "run.json")))
	assign("teamsFolderCanonical", teams, envir = globalenv())

	# the manifest of the deposit is copied over the store's copy
	writeLines("files: {shared: 1}", file.path(teams, "work", "records", "gn", "manifest.yml"))
	run(sector = "gn", log_file = NULL)
	expect_identical(readLines(file.path(teams, "work", "records", "gn", "manifest.yml")), "files: {}")

	# the profile's dw_records_mirror <- FALSE: local only
	assign("dw_records_mirror", FALSE, envir = globalenv())
	n <- length(runs_of(teams))
	res5 <- run(sector = "gn", log_file = NULL)
	expect_length(runs_of(teams), n)
	expect_false(any(grepl("copied to", res5$messages, fixed = TRUE)))
	rm("dw_records_mirror", envir = globalenv())

	# a records folder outside the repository has no place in the stores
	abs <- file.path(normalizePath(tempdir(), winslash = "/"), paste0("dwrecords_out_", as.integer(Sys.time())))
	on.exit(unlink(abs, recursive = TRUE), add = TRUE)
	assign("dw_records_dir", abs, envir = globalenv())
	expect_length(.dw_run_records_mirrors(abs, root), 0L)
	run(sector = "gn", log_file = NULL)
	expect_length(runs_of(teams), n)
})

test_that("the copies to the stores: a run.json cut short is not a finished run, a copy that another run made meanwhile leaves nothing behind, and the manifest goes in whole (#581)", {
	skip_if_not_installed("jsonlite")
	root <- local_project(mode = "producer")
	assign("dw_records_dir", "work/records", envir = globalenv())
	teams <- file.path(root, "shared_teams")
	dir.create(teams)
	assign("teamsFolderCanonical", teams, envir = globalenv())
	store_gn <- file.path(teams, "work", "records", "gn")
	local_runs <- file.path(root, "work", "records", "gn", "runs")
	dir.create(local_runs, recursive = TRUE)
	writeLines("files: {}", file.path(root, "work", "records", "gn", "manifest.yml"))

	# a producer's run whose run.json a crash cut short: not finished, not copied
	cut <- file.path(local_runs, "20261201T000000Z_producer_tester")
	dir.create(cut)
	writeLines(c("{", "  \"format\": \"dw_run.record/1\",", "  \"run\": \"20261201T000000Z_producer_tester\","), file.path(cut, "run.json"))
	expect_false(.dw_run_record_done(file.path(cut, "run.json")))
	res <- run(sector = "gn", log_file = NULL)
	id <- basename(dirname(res$value$log_file))
	expect_true(.dw_run_record_done(file.path(local_runs, id, "run.json")))
	expect_identical(list.files(file.path(store_gn, "runs"), all.files = TRUE, no.. = TRUE), id)

	# another run copies this run's folder between the listing and the rename:
	# the store has it, so nothing is said, and the copy under another name goes
	local_mocked_bindings(.dw_run_rename = function(from, to) {
		if (grepl("\\.copying$", from) && !grepl("manifest", from)) { dir.create(to); return(FALSE) }
		file.rename(from, to)
	})
	res2 <- run(sector = "gn", log_file = NULL)
	id2 <- basename(dirname(res2$value$log_file))
	expect_false(any(grepl("NOT copied", res2$messages, fixed = TRUE)))
	expect_setequal(list.files(file.path(store_gn, "runs"), all.files = TRUE, no.. = TRUE), c(id, id2))

	# the manifest goes in under another name first: when the rename fails, the
	# store keeps its copy whole, nothing else is left there, and it is said
	writeLines("files: {shared: 1}", file.path(store_gn, "manifest.yml"))
	local_mocked_bindings(.dw_run_rename = function(from, to) {
		if (grepl("manifest", from)) return(FALSE)
		file.rename(from, to)
	})
	res3 <- run(sector = "gn", log_file = NULL)
	expect_match(res3$messages, "Run record NOT copied to teams .*could not copy the manifest of gn", all = FALSE)
	expect_identical(readLines(file.path(store_gn, "manifest.yml")), "files: {shared: 1}")
	expect_setequal(list.files(store_gn, all.files = TRUE, no.. = TRUE), c("manifest.yml", "runs"))
})

test_that("a plan's output, label or sector cannot lead out of its folder (#581)", {
	root <- local_project()
	bad <- function(plan, pattern) {
		writeLines(plan, file.path(root, "run_plan.yml"))
		e <- expect_error(.capture(dw_run(on_error = "continue", quit_on_failure = FALSE, log_file = FALSE)), pattern)
		expect_match(conditionMessage(e), "The run plan has \\d+ problems?, so nothing was run")
		expect_length(trail(), 0L)
	}
	swap <- function(from, to) sub(from, to, .PLAN, fixed = TRUE)
	bad(swap("output: CPD/cm/A.csv", "output: ../CPD/cm/A.csv"),
	    "cpd/cm: indicator A: output ../CPD/cm/A.csv: must stay inside the working-data root: no `..`")
	bad(swap("output: CPD/PT_CM.csv,", "output: CPD\\..\\..\\PT_CM.csv,"), "must stay inside the working-data root")
	bad(swap("{output: gn/dw_gn.csv, ", "{output: gn/dw_gn.csv, label: ../gn, "),
	    "gn: compare: label ../gn: must be a name, not a path")
	bad(swap("  gn:", "  ..:"), "a sector's name must be a folder name, not \\. or \\.\\.")
	# a name with dots in it is a name
	writeLines(swap("{output: gn/dw_gn.csv, ", "{output: gn/dw_gn.csv, label: dw_gn.v2, "), file.path(root, "run_plan.yml"))
	expect_no_error(.dw_run_plan_load(file.path(root, "run_plan.yml"), root))
})

test_that("a dw_records_dir that is not one folder name stops before anything runs", {
	root <- local_project()
	for (bad in list(c("a", "b"), "", "  ", NA_character_, 3, TRUE, character(0))) {
		assign("dw_records_dir", bad, envir = globalenv())
		reset_trail()
		for (action in c("export", "plan")) {
			expect_error(.capture(dw_run(sector = "gn", action = action, quit_on_failure = FALSE)),
			             "`dw_records_dir` in the project profile must be one folder name; nothing was run")
		}
		expect_length(trail(), 0L)
	}
	expect_false(dir.exists(file.path(root, "logs")))
})

test_that("the plan file: the argument, else the profile's dw_run_plan, else run_plan.yml", {
	root <- local_project()
	dir.create(file.path(root, "meta"))
	writeLines(.PLAN[1:7], file.path(root, "meta", "plan_gn.yml"))
	assign("dw_run_plan", "meta/plan_gn.yml", envir = globalenv())
	df <- .capture(dw_run(action = "plan"))$value
	expect_equal(unique(df$node), "gn")
	df <- .capture(dw_run(action = "plan", plan = file.path(root, "run_plan.yml")))$value
	expect_true("cpd/cm" %in% df$node)
})

# ---------------------------------------------------------------------------
# Actions: plan and load
# ---------------------------------------------------------------------------

test_that("action = \"plan\" returns the steps invisibly and runs nothing", {
	root <- local_project()
	expect_invisible(suppressMessages(dw_run(sector = "cpd", domain = "cm", action = "plan")))
	res <- .capture(dw_run(indicator = "B", action = "plan"))
	df <- res$value
	expect_s3_class(df, "data.frame")
	expect_equal(df$step, c("cpd/setup.R", "cpd/cm/setup.R", "cpd/cm/A.R", "cpd/cm/B.R"))
	expect_equal(df$kind, c("setup", "setup", "indicator", "indicator"))
	expect_match(res$messages[1], "would run 4 step\\(s\\)")
	expect_match(res$messages, "its finish was not run", all = FALSE)
	expect_length(trail(), 0L)
	expect_length(list.files(file.path(root, "sandbox"), recursive = TRUE), 0L)
	expect_false(dir.exists(file.path(root, "logs")))
	expect_run_cleared()
})

test_that("action = \"load\" reads the deposit, keeps the codes asked for, and writes nothing", {
	root <- local_project()
	before <- list.files(root, recursive = TRUE, all.files = TRUE)
	x <- .capture(dw_run(sector = "gn", indicator = "GN_B", action = "load"))$value
	expect_equal(x, .rows("GN_B"), ignore_attr = TRUE)
	x <- .capture(dw_run(sector = "cpd", domain = "cm", action = "load"))$value
	expect_equal(nrow(x), 6L)
	x <- .capture(dw_run(indicator = c("C", "A"), action = "load"))$value
	expect_setequal(unique(x$INDICATOR), c("A", "C"))
	# a node with no output in the plan is said, not silently empty
	w <- .capture(dw_run(sector = "cpd", action = "load"))
	expect_match(w$warnings, "RUN_OUTPUT_EMPTY: The plan lists no output for cpd, cpd/pt, so nothing of them was read", all = FALSE)
	expect_equal(nrow(w$value), 6L)
	expect_length(trail(), 0L)
	expect_equal(list.files(root, recursive = TRUE, all.files = TRUE), before)
})

# ---------------------------------------------------------------------------
# Verdicts
# ---------------------------------------------------------------------------

test_that("the verdict: clean, differs, and unverified when a node logged nothing or compared nothing", {
	root <- local_project()
	res <- run(sector = "cpd", domain = "cm")$value
	expect_equal(res$verdict, "clean")
	# every per-indicator output is logged by dw_run() itself, once
	outs <- vapply(res$records[["cpd/cm"]]$outputs, function(r) basename(r$path), "")
	expect_equal(outs, c("A.csv", "B.csv", "C.csv", "PT_CM.csv"))

	# a domain whose step writes nothing logged no output
	res <- run(sector = "cpd", domain = "pt")$value
	expect_equal(res$verdict, "unverified")
	expect_equal(res$nodes$reason, "logged no output")

	# a per-indicator output without a reference: logged, compared with nothing
	res <- run(indicator = "B")
	expect_equal(res$value$verdict, "unverified")
	expect_equal(res$value$nodes$reason, "compared nothing")
	expect_match(res$messages, "1 node\\(s\\) logged no output or compared nothing \\(cpd/cm\\)", all = FALSE)

	# the deposit moved: differs
	utils::write.csv(transform(.rows(c("A", "B", "C")), OBS_VALUE = OBS_VALUE + 1),
	                 file.path(root, "deposit", "CPD", "PT_CM.csv"), row.names = FALSE)
	res <- run(sector = "cpd", domain = "cm")
	expect_equal(res$value$verdict, "differs")
	expect_match(res$messages, "1 output\\(s\\) DIFFER from the canonical reference", all = FALSE)
})

test_that("report: true writes the detailed report beside the run log, under the output's folder", {
	with_report <- function(extra) sub("numeric_value_cols: [OBS_VALUE]}", paste0("numeric_value_cols: [OBS_VALUE], ", extra, "}"), .PLAN, fixed = TRUE)
	plan <- with_report("report: true, unit_col: REF_AREA, base_units: [AAA], group_col: INDICATOR, level_names: [countries, aggregates]")
	root <- local_project(plan)
	md <- file.path(root, "logs", "compare", "gn", "dw_gn.csv_compare.md")
	# the plan says so, and writes nothing
	p <- run(sector = "gn", action = "plan")
	expect_match(p$messages, "gn/dw_gn.csv against canonical, with a report", all = FALSE, fixed = TRUE)
	expect_false(file.exists(md))

	# the deposit moved in one row of BBB, which is not a base unit
	utils::write.csv(transform(.rows(c("GN_A", "GN_B")), OBS_VALUE = OBS_VALUE + c(0, 1, 0, 0)),
	                 file.path(root, "deposit", "gn", "dw_gn.csv"), row.names = FALSE)
	res <- run(sector = "gn")                              # no run log: the default logs folder
	expect_equal(res$value$verdict, "differs")
	expect_true(file.exists(md))
	txt <- readLines(md)
	expect_true("# Comparison report: dw_gn.csv" %in% txt)
	expect_true("| countries | 1 | 1 | 2 | 0 | 0 | 0 |" %in% txt)
	expect_true("| aggregates | 1 | 1 | 1 | 1 | 0 | 0 |" %in% txt)
	expect_true("| BBB | changed | GN_A | 1 | 33.3% | 33.3% |" %in% txt)
	expect_true(file.exists(file.path(dirname(md), "dw_gn.csv_changed_rows.csv")))
	rec <- res$value$records[["gn"]]$comparisons[[1]]
	expect_equal(normalizePath(rec$report, winslash = "/"), normalizePath(md, winslash = "/"))
	expect_match(res$messages, "report: ", all = FALSE, fixed = TRUE)

	# refresh: false keeps the report that is there; without it each run writes it again (#615)
	writeLines("kept", md)
	writeLines(sub("report: true,", "report: true, refresh: false,", plan, fixed = TRUE), file.path(root, "run_plan.yml"))
	res <- run(sector = "gn")
	expect_identical(readLines(md), "kept")
	expect_match(res$messages, "kept: `refresh` is FALSE", all = FALSE, fixed = TRUE)
	writeLines(plan, file.path(root, "run_plan.yml"))
	run(sector = "gn")
	expect_true("# Comparison report: dw_gn.csv" %in% readLines(md))

	# with a run log of one's own, the reports go beside it
	res <- run(sector = "gn", log_file = "out/run.txt")
	expect_true(file.exists(file.path(root, "out", "compare", "gn", "dw_gn.csv_compare.md")))

	# a run with a folder of its own (the profile's dw_records_dir) keeps its reports there: compare/
	assign("dw_records_dir", "work/records", envir = globalenv())
	kept <- function(res) file.path(dirname(res$value$log_file), "compare", "gn", "dw_gn.csv_compare.md")
	res1 <- run(sector = "gn", log_file = NULL)
	res2 <- run(sector = "gn", log_file = NULL)
	expect_match(kept(res1), "/work/records/gn/runs/[0-9]{8}T[0-9]{6}Z_reviewer_tester(_[0-9]+)?/compare/gn/dw_gn.csv_compare.md$")
	expect_true(file.exists(kept(res1)))
	expect_true(file.exists(kept(res2)))
	expect_false(identical(kept(res1), kept(res2)))
	expect_true(file.exists(file.path(dirname(kept(res2)), "dw_gn.csv_changed_rows.csv")))
	expect_equal(normalizePath(res2$value$records[["gn"]]$comparisons[[1]]$report, winslash = "/"),
	             normalizePath(kept(res2), winslash = "/"))
	expect_length(list.files(file.path(root, "work", "records", "gn", "runs")), 2L)
	# with the setting, a log of one's own still has its reports beside it, and no log the default folder
	unlink(file.path(root, "out"), recursive = TRUE)
	unlink(file.path(root, "logs"), recursive = TRUE)
	run(sector = "gn", log_file = "out/run.txt")
	expect_true(file.exists(file.path(root, "out", "compare", "gn", "dw_gn.csv_compare.md")))
	run(sector = "gn")
	expect_true(file.exists(md))
	expect_length(list.files(file.path(root, "work", "records", "gn", "runs")), 2L)
	rm("dw_records_dir", envir = globalenv())

	# a pattern in place of the codes
	writeLines(with_report("report: true, unit_col: REF_AREA, base_units_pattern: \"^A\""), file.path(root, "run_plan.yml"))
	unlink(file.path(root, "logs"), recursive = TRUE)
	run(sector = "gn")
	expect_true("| units | 1 | 1 | 2 | 0 | 0 | 0 |" %in% readLines(md))

	# the plan rules: the settings are checked before anything runs
	bad <- function(extra, pattern) {
		writeLines(with_report(extra), file.path(root, "run_plan.yml"))
		reset_trail()
		e <- expect_error(.capture(dw_run(sector = "gn", on_error = "continue", quit_on_failure = FALSE, log_file = FALSE)),
		                  pattern, fixed = TRUE)
		expect_envelope(e, "dw_run")
		expect_length(trail(), 0L)
	}
	bad("unit_col: REF_AREA", "gn: compare[1]: has settings of the report (unit_col) but no `report: true`")
	bad("report: yes please", "gn: compare[1]: `report` must be true or false")
	bad("report: true, unit_col: OBS_VALUE", "gn: compare[1]: the report: `unit_col` must be one of the `by` columns")
	bad("report: true, base_units: [AAA]", "gn: compare[1]: the report: `base_units` and `group_col` need `unit_col`")
	bad("report: true, unit_col: REF_AREA, base_units: [AAA], base_units_pattern: \"^A\"", "were both given")
	bad("report: true, unit_col: REF_AREA, base_units_pattern: \"(\"", "`base_units_pattern` must be one regular expression")
	bad("report: true, unit_col: REF_AREA, level_names: [a, a]", "`level_names` must be two different names")
	bad("report: true, unit_col: REF_AREA, max_lines: 0", "gn: compare[1]: `max_lines` must be one whole number, 1 or more")
	bad("report: true, refresh: sometimes", "gn: compare[1]: `refresh` must be true or false")
	bad("refresh: false", "gn: compare[1]: has settings of the report (refresh) but no `report: true`")
	bad("report: true, columns: [x]", "gn: compare[1]: unknown key \"columns\"")
})

test_that("an output that a node logged and did not compare makes it unverified, never clean", {
	root <- local_project()
	# gn/02.R also writes extra.csv and logs it, without comparing it
	extra <- c(
		'dw_test_extra <- file.path(dw_root("wrk"), "gn", "extra.csv")',
		'utils::write.csv(data.frame(REF_AREA = "AAA", OBS_VALUE = 1), dw_test_extra, row.names = FALSE)',
		"dw_log_output(dw_test_extra)")
	gn02 <- .step("gn/02", "gn/dw_gn.csv", c("GN_A", "GN_B"))
	put_script(root, "gn/02.R", c(gn02, extra))
	res <- run(sector = "gn")
	expect_equal(res$value$verdict, "unverified")
	expect_equal(res$value$nodes$outputs, 2L)
	expect_equal(res$value$nodes$comparisons, 1L)
	expect_equal(res$value$nodes$uncompared, 1L)
	expect_equal(res$value$nodes$reason, "1 output not compared: extra.csv")
	expect_match(res$messages, "1 output\\(s\\) were logged but not compared \\(gn\\)", all = FALSE)
	expect_false(any(grepl("all outputs reproduce", res$messages)))

	# compared by its path: clean
	utils::write.csv(data.frame(REF_AREA = "AAA", OBS_VALUE = 1), file.path(root, "deposit", "gn", "extra.csv"),
	                 row.names = FALSE)
	put_script(root, "gn/02.R", c(gn02, extra,
		'dw_log_compare(dw_test_extra, file.path(teamsWrkDataCanonical, "gn", "extra.csv"), by = "REF_AREA")'))
	res <- run(sector = "gn")
	expect_equal(res$value$verdict, "clean")
	expect_equal(res$value$nodes$uncompared, 0L)

	# compared as a data frame, under the file's name: clean too
	put_script(root, "gn/02.R", c(gn02, extra,
		'dw_log_compare(utils::read.csv(dw_test_extra), file.path(teamsWrkDataCanonical, "gn", "extra.csv"),',
		'               by = "REF_AREA", label = "extra.csv")'))
	res <- run(sector = "gn")
	expect_equal(res$value$verdict, "clean")

	# as a data frame with another label: the file is not compared
	put_script(root, "gn/02.R", c(gn02, extra,
		'dw_log_compare(utils::read.csv(dw_test_extra), file.path(teamsWrkDataCanonical, "gn", "extra.csv"),',
		'               by = "REF_AREA", label = "the extra table")'))
	res <- run(sector = "gn")
	expect_equal(res$value$verdict, "unverified")
	expect_equal(res$value$nodes$reason, "1 output not compared: extra.csv")
})

test_that("REG-476: the run summary counts each kind of unverified finding, as the closing lines do", {
	headline <- function(res) grep("Run summary: ", res$messages, fixed = TRUE, value = TRUE)
	root <- local_project()
	# clean: every count is zero, and no node is counted
	h <- headline(run(sector = "cpd", domain = "cm"))
	expect_length(h, 1L)
	expect_match(h, "0 DIFFERING from canonical; UNVERIFIED: 0 comparison(s) failed or missing, 0 output(s) not compared",
	             fixed = TRUE)
	expect_false(grepl("node(s)", h, fixed = TRUE))
	# an output logged and not compared: the same count in the summary and in the closing line
	put_script(root, "gn/02.R", c(.step("gn/02", "gn/dw_gn.csv", c("GN_A", "GN_B")),
		'dw_test_extra <- file.path(dw_root("wrk"), "gn", "extra.csv")',
		'utils::write.csv(data.frame(REF_AREA = "AAA", OBS_VALUE = 1), dw_test_extra, row.names = FALSE)',
		"dw_log_output(dw_test_extra)"))
	res <- run(sector = "gn")
	expect_match(headline(res), "UNVERIFIED: 0 comparison(s) failed or missing, 1 output(s) not compared", fixed = TRUE)
	expect_match(res$messages, "1 output(s) were logged but not compared (gn)", fixed = TRUE, all = FALSE)
	# a node that compared nothing
	res <- run(indicator = "B")
	expect_match(headline(res), "0 output(s) not compared, 1 node(s) with no output or no comparison", fixed = TRUE)
	expect_match(res$messages, "1 node(s) logged no output or compared nothing (cpd/cm)", fixed = TRUE, all = FALSE)
})

test_that("an output logged with compare = FALSE is listed with its note and does not count against its node", {
	root <- local_project()
	gn02 <- .step("gn/02", "gn/dw_gn.csv", c("GN_A", "GN_B"))
	extra <- c(
		'dw_test_extra <- file.path(dw_root("wrk"), "gn", "extra.csv")',
		'utils::write.csv(data.frame(REF_AREA = "AAA", OBS_VALUE = 1), dw_test_extra, row.names = FALSE)')
	put_script(root, "gn/02.R", c(gn02, extra,
		'dw_log_output(dw_test_extra, note = "diagnostics, not a deliverable", compare = FALSE)'))
	res <- run(sector = "gn")
	expect_equal(res$value$verdict, "clean")
	expect_equal(res$value$nodes$outputs, 2L)
	expect_equal(res$value$nodes$uncompared, 0L)
	expect_equal(res$value$nodes$exempt, 1L)
	expect_equal(res$value$nodes$reason, "")
	expect_equal(res$value$exempt$node, "gn")
	expect_equal(res$value$exempt$file, "extra.csv")
	expect_equal(res$value$exempt$note, "diagnostics, not a deliverable")
	expect_match(res$messages, "gn: clean (2 output(s), 1 comparison(s); 1 not compared on purpose)", fixed = TRUE, all = FALSE)
	expect_match(res$messages, "Not compared, on purpose: gn: extra.csv -- diagnostics, not a deliverable",
	             fixed = TRUE, all = FALSE)
	expect_match(res$messages, paste("every compared output reproduces the canonical reference;",
	                                 "1 output(s) were not compared, on purpose (listed above)."), fixed = TRUE, all = FALSE)
	expect_false(any(grepl("all outputs reproduce", res$messages)))
	rec <- Filter(function(r) identical(r$file, "extra.csv"), res$value$records$gn$outputs)[[1]]
	expect_false(rec$compare)

	# the same path logged again without compare = FALSE: it asks for a comparison, so unverified
	put_script(root, "gn/02.R", c(gn02, extra,
		'dw_log_output(dw_test_extra, note = "diagnostics", compare = FALSE)',
		"dw_log_output(dw_test_extra)"))
	res <- run(sector = "gn")
	expect_equal(res$value$verdict, "unverified")
	expect_equal(res$value$nodes$uncompared, 1L)
	expect_equal(res$value$nodes$exempt, 0L)
	expect_equal(nrow(res$value$exempt), 0L)
	expect_equal(res$value$nodes$reason, "1 output not compared: extra.csv")

	# logged with compare = FALSE and compared all the same: compared, not exempt
	utils::write.csv(data.frame(REF_AREA = "AAA", OBS_VALUE = 1), file.path(root, "deposit", "gn", "extra.csv"),
	                 row.names = FALSE)
	put_script(root, "gn/02.R", c(gn02, extra,
		'dw_log_output(dw_test_extra, note = "diagnostics", compare = FALSE)',
		'dw_log_compare(dw_test_extra, file.path(teamsWrkDataCanonical, "gn", "extra.csv"), by = "REF_AREA")'))
	res <- run(sector = "gn")
	expect_equal(res$value$verdict, "clean")
	expect_equal(res$value$nodes$exempt, 0L)
	expect_match(res$messages, "all outputs reproduce the canonical reference", all = FALSE)

	# a node whose only output is not compared on purpose compared nothing: unverified
	put_script(root, "cpd/pt/run.R", c(.step("pt/run"),
		'dw_test_out <- file.path(dw_root("wrk"), "CPD", "pt_diag.csv")',
		"dir.create(dirname(dw_test_out), recursive = TRUE, showWarnings = FALSE)",
		'utils::write.csv(data.frame(step = "pt"), dw_test_out, row.names = FALSE)',
		'dw_log_output(dw_test_out, note = "diagnostics", compare = FALSE)'))
	res <- run(sector = "cpd", domain = "pt")
	expect_equal(res$value$verdict, "unverified")
	expect_equal(res$value$nodes$reason, "compared nothing")
	expect_equal(res$value$nodes$exempt, 1L)
	expect_match(res$messages, "Not compared, on purpose: cpd/pt: pt_diag.csv -- diagnostics", fixed = TRUE, all = FALSE)
	expect_match(res$messages, "1 node(s) logged no output or compared nothing (cpd/pt)", fixed = TRUE, all = FALSE)
})

test_that("a run that compares its output with itself (producer mode) is unverified, not clean", {
	root <- local_project(mode = "producer")
	res <- run(indicator = "C")
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/C"))
	expect_equal(res$value$verdict, "unverified")
	expect_equal(res$value$records[["cpd/cm"]]$problems[[1]]$kind, "compare_skipped")
	expect_match(res$messages, "COMPARE SKIPPED for C.csv: the output is its own reference", all = FALSE)
	# REG-476: the summary counts it, as the closing line does
	expect_match(res$messages, "UNVERIFIED: 1 comparison(s) failed or missing", fixed = TRUE, all = FALSE)
	expect_match(res$messages, "1 output(s)/comparison(s) could NOT be evaluated", fixed = TRUE, all = FALSE)
})

test_that("in producer mode a code made by shared steps is refused; a per-indicator script runs", {
	root <- local_project(mode = "producer")
	dep <- file.path(root, "deposit", "gn", "dw_gn.csv")
	before <- readLines(dep)
	e <- expect_error(.capture(dw_run(sector = "gn", indicator = "GN_A", quit_on_failure = FALSE, log_file = FALSE)),
	                  "In producer mode, GN_A cannot be made on its own")
	expect_envelope(e, "dw_run")
	expect_match(conditionMessage(e), "reviewer mode")
	expect_match(conditionMessage(e), "action = \"load\"")
	expect_length(trail(), 0L)
	expect_equal(readLines(dep), before)
	# the plan of it is still shown
	expect_equal(nrow(.capture(dw_run(sector = "gn", indicator = "GN_A", action = "plan"))$value), 3L)
	run(indicator = "A")
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A"))
})

test_that("the project profile's dw_run_summary() is called when one sector ran, with its globals", {
	root <- local_project()
	assign("dw_created_files", character(0), envir = globalenv())
	assign("dw_run_summary", function(sector, ...) {
		assign("dw_test_summary", list(sector = sector, files = get("dw_created_files", envir = globalenv())),
		       envir = globalenv())
		"summary.json"
	}, envir = globalenv())
	res <- run(sector = "gn")
	s <- get("dw_test_summary", envir = globalenv())
	expect_equal(s$sector, "gn")
	expect_equal(basename(s$files), "dw_gn.csv")
	expect_match(res$messages, "Run summary JSON: summary.json", all = FALSE)
	rm("dw_test_summary", envir = globalenv())
	run()
	expect_false(exists("dw_test_summary", envir = globalenv(), inherits = FALSE))
})

# ---------------------------------------------------------------------------
# dw_run_indicators() and dw_run_scope()
# ---------------------------------------------------------------------------

test_that("dw_run_indicators() and dw_run_scope() give each step its node's selection", {
	root <- local_project()
	expect_null(dw_run_indicators())
	run()
	expect_null(given("gn/01")$codes)
	expect_equal(given("gn/01")$scope, list(sector = "gn", domain = NULL, indicator = NULL))
	expect_equal(given("cm/A")$codes, "A")
	expect_equal(given("cm/A")$scope, list(sector = "cpd", domain = "cm", indicator = "A"))
	expect_equal(given("cpd/setup")$scope, list(sector = "cpd", domain = NULL, indicator = NULL))

	reset_trail()
	run(sector = "cpd", domain = "cm")
	expect_equal(given("cpd/setup")$scope, list(sector = "cpd", domain = "cm", indicator = NULL))
	expect_equal(given("cm/setup")$scope, list(sector = "cpd", domain = "cm", indicator = NULL))

	reset_trail()
	run(sector = "gn", indicator = "GN_B")
	expect_equal(given("gn/02")$scope, list(sector = "gn", domain = NULL, indicator = "GN_B"))
	expect_null(dw_run_indicators())
})

test_that("verbose and debug: debug shows the selection and the codes; verbose = FALSE keeps dw_run_scope() quiet", {
	root <- local_project()
	res <- .capture(dw_run(sector = "gn", indicator = "GN_A", action = "plan", debug = TRUE))
	expect_match(res$messages, "^\\[cso_toolkit.dw_run:debug\\] selection: indicator \\| nodes: gn \\(codes\\)", all = FALSE)
	put_script(root, "gn/01.R", c(.step("gn/01"), "dw_test_shared <- dw_run_indicators(debug = TRUE)"))
	res <- run(sector = "gn", indicator = "GN_A")
	expect_match(res$messages, "^\\[cso_toolkit.dw_run_indicators:debug\\] node gn: GN_A$", all = FALSE)
	expect_equal(get("dw_test_shared", envir = globalenv()), "GN_A")
	expect_length(.capture(dw_run_indicators(debug = TRUE))$messages, 1L)

	seen <- .dw_run_ctx$scope_seen
	.dw_run_ctx$scope_seen <- NULL
	withr::defer(.dw_run_ctx$scope_seen <- seen)
	withr::local_envvar(DW_SCOPE_DOMAINS = "cm", DW_SCOPE_INDICATORS = "")
	expect_length(.capture(dw_run_scope(verbose = FALSE))$messages, 0L)
	dbg <- .capture(dw_run_scope(verbose = FALSE, debug = TRUE))$messages
	expect_match(dbg, "^\\[cso_toolkit.dw_run_scope:debug\\] from DW_SCOPE_DOMAINS", all = FALSE)
})

test_that("outside a run, dw_run_scope() reads DW_SCOPE_*, says so the first time; dw_run() never reads them", {
	root <- local_project()
	seen <- .dw_run_ctx$scope_seen
	.dw_run_ctx$scope_seen <- NULL
	withr::defer(.dw_run_ctx$scope_seen <- seen)
	withr::local_envvar(DW_SCOPE_DOMAINS = "iod, wt", DW_SCOPE_INDICATORS = "")
	first <- .capture(dw_run_scope())
	expect_equal(first$value, list(sector = NULL, domain = c("iod", "wt"), indicator = NULL))
	expect_match(first$messages, "DW_SCOPE_DOMAINS = \"iod,wt\", DW_SCOPE_INDICATORS = \\(empty: everything\\)")
	expect_length(.capture(dw_run_scope())$messages, 0L)
	withr::local_envvar(DW_SCOPE_DOMAINS = "", DW_SCOPE_INDICATORS = "A,B")
	again <- .capture(dw_run_scope())
	expect_equal(again$value, list(sector = NULL, domain = NULL, indicator = c("A", "B")))
	expect_length(again$messages, 1L)

	# dw_run() ignores them: the whole domain runs
	withr::local_envvar(DW_SCOPE_DOMAINS = "pt", DW_SCOPE_INDICATORS = "A")
	run(sector = "cpd", domain = "cm")
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A", "cm/B", "cm/C", "cm/finish"))
	expect_equal(given("cm/setup")$scope$indicator, NULL)
})

# ---------------------------------------------------------------------------
# The checkout, steps in the global environment, and the quit
# ---------------------------------------------------------------------------

test_that("a checkout that moved since the profile was sourced stops the run; a profile without the fields skips the check", {
	skip_if(Sys.which("git") == "", "git is not installed")
	root <- local_project()
	writeLines(c("sandbox/", "deposit/", "logs/"), file.path(root, ".gitignore"))
	test_git(root, "init", "-q")
	test_git(root, "checkout", "-q", "-b", "main")
	test_git(root, "add", "-A")
	test_git(root, "commit", "-q", "-m", "first")
	sha <- test_git(root, "rev-parse", "HEAD")
	assign("repoBranch", "main", envir = globalenv())
	assign("repoCommit", substr(sha, 1, 7), envir = globalenv())
	res <- run(sector = "gn", log_file = file.path(root, "logs", "run.txt"))
	expect_equal(ran(), c("gn/01", "gn/02"))
	expect_match(readLines(file.path(root, "logs", "run.txt"), encoding = "UTF-8")[2],
	             sprintf("Branch: main \\| Commit: %s", substr(sha, 1, 7)))

	reset_trail()
	assign("repoCommit", "0000000", envir = globalenv())
	e <- expect_error(.capture(dw_run(sector = "gn", quit_on_failure = FALSE, log_file = FALSE)),
	                  "The checkout moved since the project profile was sourced \\(its commit\\)")
	expect_envelope(e, "dw_run")
	expect_length(trail(), 0L)
	assign("repoCommit", substr(sha, 1, 7), envir = globalenv())
	assign("repoBranch", "other", envir = globalenv())
	expect_error(.capture(dw_run(sector = "gn", action = "plan")), "\\(its branch\\)")
	# load reads only; it does not check
	expect_equal(nrow(.capture(dw_run(sector = "gn", action = "load"))$value), 4L)

	rm(list = c("repoBranch", "repoCommit"), envir = globalenv())
	res <- run(sector = "gn")
	expect_equal(ran(), c("gn/01", "gn/02"))
	expect_match(res$messages, "sets neither repoBranch nor repoCommit, so the check that the checkout has not moved was skipped",
	             all = FALSE)
})

test_that("steps run in the global environment, from the repository root", {
	root <- local_project()
	put_script(root, "gn/01.R", c(.step("gn/01"), "dw_test_shared <- getwd()"))
	put_script(root, "gn/02.R", c(.step("gn/02", "gn/dw_gn.csv", c("GN_A", "GN_B")),
	                              'dw_test_trail[[length(dw_test_trail)]]$shared <- dw_test_shared'))
	wd <- getwd()
	run(sector = "gn")
	expect_equal(normalizePath(given("gn/02")$shared, winslash = "/"), root)
	expect_equal(getwd(), wd)
})

test_that("quit_on_failure: only an outermost, unattended run that is not clean quits, after clearing the run", {
	expect_true(.dw_run_should_quit("errors", TRUE, nested = FALSE, is_interactive = FALSE))
	expect_true(.dw_run_should_quit("differs", TRUE, nested = FALSE, is_interactive = FALSE))
	expect_true(.dw_run_should_quit("unverified", TRUE, nested = FALSE, is_interactive = FALSE))
	expect_false(.dw_run_should_quit("clean", TRUE, nested = FALSE, is_interactive = FALSE))
	expect_false(.dw_run_should_quit("errors", FALSE, nested = FALSE, is_interactive = FALSE))
	expect_false(.dw_run_should_quit("errors", TRUE, nested = TRUE, is_interactive = FALSE))
	expect_false(.dw_run_should_quit("errors", TRUE, nested = FALSE, is_interactive = TRUE))
	expect_false(.dw_run_should_quit(NULL, TRUE, nested = FALSE, is_interactive = FALSE))

	root <- local_project()
	quits <- integer(0)
	at_quit <- NULL
	local_mocked_bindings(.dw_run_quit = function(status) {
		quits <<- c(quits, status)
		at_quit <<- list(log_message = exists("log_message", envir = globalenv(), inherits = FALSE),
		                 active = isTRUE(.dw_run_state_read()$active))
	})
	.capture(dw_run(sector = "gn", on_error = "continue", quit_on_failure = TRUE, log_file = FALSE))
	expect_length(quits, 0L)
	put_script(root, "gn/01.R", c(.step("gn/01"), 'stop("gn broke")'))
	.capture(dw_run(sector = "gn", on_error = "continue", quit_on_failure = TRUE, log_file = FALSE))
	expect_equal(quits, 1L)
	expect_false(at_quit$log_message)
	expect_false(at_quit$active)
})

test_that("the run's records mirror into the project profile's globals that exist", {
	root <- local_project()
	assign("dw_created_files", character(0), envir = globalenv())
	assign("dw_compare_log", list(), envir = globalenv())
	run(sector = "gn")
	expect_equal(basename(get("dw_created_files", envir = globalenv())), "dw_gn.csv")
	expect_length(get("dw_compare_log", envir = globalenv()), 1L)
	expect_false(exists("dw_repro_problems", envir = globalenv(), inherits = FALSE))
})

# ---------------------------------------------------------------------------
# A vendored consumer: the toolkit's files sourced again in the middle of a run
# ---------------------------------------------------------------------------

test_that("a run survives the toolkit's files being sourced again in the middle of it", {
	# DW-Production sources the vendored files into the global environment, and
	# the step scripts of some sectors source the project profile, and with it
	# dw_log.R and dw_run.R, again during a run. E stands for that global
	# environment; the steps reach it through `dw_test_env`.
	src <- testthat::test_path("..", "..", "R")
	skip_if_not(file.exists(file.path(src, "dw_run.R")), "the R source files are not here (R CMD check)")
	src <- normalizePath(src, winslash = "/")
	root <- local_project()
	E <- new.env(parent = globalenv())
	for (g in c("zzz.R", "dw_io.R", "dw_log.R", "dw_run.R")) sys.source(file.path(src, g), envir = E)
	ctx <- E$.dw_run_ctx
	state <- E$.dw_run_state
	assign("dw_test_env", E, envir = globalenv())
	assign("dw_test_src", src, envir = globalenv())
	log <- file.path(root, "logs", "resourced.txt")
	withr::defer({
		# A failed run of E's dw_run() may leave its log open; E's cleanup, not
		# the package's, would close it.
		cons <- showConnections(all = FALSE)
		hit <- normalizePath(cons[, "description"], winslash = "/", mustWork = FALSE) ==
			normalizePath(log, winslash = "/", mustWork = FALSE)
		for (i in as.integer(rownames(cons))[hit]) try(close(getConnection(i)), silent = TRUE)
		E$.dw_run_state_clear()
	})
	writeLines(c("code_root: code", "sectors:", "  gn:", "    steps: [gn/s1.R, gn/s2.R]"),
	           file.path(root, "run_plan.yml"))
	put_out <- function(name) c(
		sprintf('dw_test_out <- file.path(teamsWrkData, "%s")', name),
		'utils::write.csv(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 2)), dw_test_out, row.names = FALSE)',
		"dw_test_env$dw_log_output(dw_test_out)",
		sprintf('dw_test_env$dw_log_compare(dw_test_out, file.path(teamsWrkDataCanonical, "%s"), by = "REF_AREA")', name))
	put_script(root, "gn/s1.R", put_out("out1.csv"))
	put_script(root, "gn/s2.R", c(
		'for (g in c("dw_log.R", "dw_run.R")) sys.source(file.path(dw_test_src, g), envir = dw_test_env)',
		put_out("out2.csv"),
		'log_message("a line after the files were sourced again")'))
	for (n in c("out1.csv", "out2.csv")) {
		utils::write.csv(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 2)),
		                 file.path(root, "deposit", n), row.names = FALSE)
	}

	res <- .capture(E$dw_run(sector = "gn", on_error = "continue", quit_on_failure = FALSE, log_file = log))$value
	expect_equal(res$steps$status, c("ok", "ok"))
	expect_equal(res$verdict, "clean")
	# both outputs, and both comparisons, are in the run's records
	expect_equal(vapply(res$records$gn$outputs, `[[`, "", "file"), c("out1.csv", "out2.csv"))
	expect_length(res$records$gn$comparisons, 2L)
	# the run kept its context and its records: the guards held
	expect_identical(E$.dw_run_ctx, ctx)
	expect_identical(E$.dw_run_state, state)
	# the log connection still works after the files were sourced again
	txt <- readLines(log, encoding = "UTF-8")
	expect_match(txt, "\\] a line after the files were sourced again$", all = FALSE)
	expect_match(txt, "Output created: .*out2\\.csv", all = FALSE)
	expect_match(txt, "Completed gn/s2.R", all = FALSE)
	expect_match(txt, "dw_run\\(\\) completed -- all outputs reproduce the canonical reference", all = FALSE)
	# and the cleanup still ran
	expect_false(exists("log_message", envir = globalenv(), inherits = FALSE))
	expect_false(isTRUE(E$.dw_run_state_read()$active))
	expect_setequal(setdiff(ls(E$.dw_run_ctx, all.names = TRUE), "scope_seen"), character(0))
	expect_null(E$dw_run_indicators())
})

# ---------------------------------------------------------------------------
# The indicator register next to the plan (#462, PR 3)
# ---------------------------------------------------------------------------

# A register beside the project's plan, in register/: a schema of three
# fields, a master for gn (GN_A and GN_B, which its shared steps make) and
# one for cpd (A, B and C, in cm), and generated/ written, so that it reads
# with no finding.
.REG_SCHEMA <- c(
	"fields:",
	"  name:   {file: master, required: true, csv: NAME}",
	"  status: {file: master, required: true, values: [active, pending, retired], csv: STATUS}",
	"  domain: {file: master, required_if: sector_has_domains, csv: DOMAIN}")
.REG_GN <- c(
	"indicators:",
	"  GN_A: {name: Code A, status: active}",
	"  GN_B: {name: Code B, status: active}")
.REG_CPD <- c(
	"indicators:",
	"  A: {name: Code A, status: active, domain: cm}",
	"  B: {name: Code B, status: active, domain: cm}",
	"  C: {name: Code C, status: active, domain: cm}")

# Write the register (replacing one that is there), then its generated/
# (with the schema's enforcement left out, so that it is written).
put_register <- function(root, masters = list(gn = .REG_GN, cpd = .REG_CPD), schema = .REG_SCHEMA) {
	reg <- file.path(root, "register")
	unlink(c(reg, file.path(root, "generated")), recursive = TRUE)
	dir.create(reg)
	for (s in names(masters)) writeLines(masters[[s]], file.path(reg, paste0(s, ".yml")))
	writeLines(.REG_SCHEMA, file.path(reg, "_schema.yml"))
	suppressWarnings(dw_indicator_register(root, write = TRUE, verbose = FALSE))
	writeLines(schema, file.path(reg, "_schema.yml"))
	invisible(reg)
}

# gn's master, with GN_B's name taken out: one required_fields finding.
.REG_GN_NO_NAME <- sub("name: Code B, ", "", .REG_GN, fixed = TRUE)

test_that("the register next to the plan: its findings warn and the run goes on; a kind that stops, or strict, stops it at the start", {
	root <- local_project()
	put_register(root)
	res <- run(sector = "gn")
	expect_length(res$warnings, 0L)
	expect_equal(res$value$verdict, "clean")
	# One finding: a warning per kind, in the envelope, and the run goes on
	put_register(root, masters = list(gn = .REG_GN_NO_NAME, cpd = .REG_CPD))
	reset_trail()
	res <- run(sector = "gn")
	expect_length(res$warnings, 1L)
	expect_match(res$warnings, "^\\[cso_toolkit\\.dw_run\\] REGISTER_FINDINGS: 1 required_fields finding: ")
	expect_match(res$warnings, "GN_B: `name` is required and is not set", fixed = TRUE)
	expect_match(res$warnings, "under `enforcement:` in register/_schema.yml, or pass strict = TRUE", fixed = TRUE)
	expect_equal(ran(), c("gn/01", "gn/02"))
	expect_equal(res$value$verdict, "clean")
	# action = "plan" raises the findings too; load reads the register and raises none
	expect_length(.capture(dw_run(sector = "gn", action = "plan"))$warnings, 1L)
	expect_length(.capture(dw_run(sector = "gn", action = "load"))$warnings, 0L)
	# strict = TRUE: the same finding stops the run before anything runs
	reset_trail()
	e <- expect_error(run(sector = "gn", strict = TRUE), class = "dw_register_error")
	expect_match(conditionMessage(e), paste0("^\\[cso_toolkit\\.dw_run\\] The register has findings of kinds that stop, ",
	                                         "so nothing was run: required_fields \\(1\\)"))
	expect_equal(e$findings$indicator, "GN_B")
	expect_equal(e$findings$severity, "error")
	expect_length(trail(), 0L)
	expect_run_cleared()
	expect_error(.capture(dw_run(sector = "gn", action = "plan", strict = TRUE)), class = "dw_register_error")
	expect_equal(nrow(.capture(dw_run(sector = "gn", action = "load", strict = TRUE))$value), 4L)
	# the schema's enforcement: a kind set to error stops without strict
	put_register(root, masters = list(gn = .REG_GN_NO_NAME, cpd = .REG_CPD),
	             schema = c("enforcement:", "  required_fields: error", .REG_SCHEMA))
	expect_error(run(sector = "gn"), "kinds that stop, so nothing was run: required_fields (1)", fixed = TRUE)
	expect_length(trail(), 0L)
	# an argument that is not TRUE or FALSE
	e <- expect_error(dw_run(strict = "yes", quit_on_failure = FALSE), "`strict` must be TRUE or FALSE")
	expect_envelope(e, "dw_run")
	# a broken schema stops every action, load too
	writeLines(c(.REG_SCHEMA, "  owner: {file: elsewhere}"), file.path(root, "register", "_schema.yml"))
	expect_error(.capture(dw_run(sector = "gn", action = "load")), "The register's schema is broken", fixed = TRUE)
	expect_error(run(sector = "gn"), "[cso_toolkit.dw_run] The register's schema is broken", fixed = TRUE)
	# no register beside the plan: the run reads the plan alone
	unlink(file.path(root, "register"), recursive = TRUE)
	expect_length(run(sector = "gn")$warnings, 0L)
})

test_that("the run reads a register in _system/ next to the plan, and names it there", {
	root <- local_project()
	put_register(root, masters = list(gn = .REG_GN_NO_NAME, cpd = .REG_CPD))
	dir.create(file.path(root, "_system"))
	for (f in c("register", "generated")) stopifnot(file.rename(file.path(root, f), file.path(root, "_system", f)))
	suppressWarnings(dw_indicator_register(root, write = TRUE, verbose = FALSE))
	res <- run(sector = "gn")
	expect_length(res$warnings, 1L)
	expect_match(res$warnings, "GN_B: `name` is required and is not set", fixed = TRUE)
	expect_match(res$warnings, "under `enforcement:` in _system/register/_schema.yml", fixed = TRUE)
	expect_error(run(sector = "gn", strict = TRUE), class = "dw_register_error")
	# two registers: the run stops, and does not choose
	dir.create(file.path(root, "register"))
	writeLines(.REG_SCHEMA, file.path(root, "register", "_schema.yml"))
	expect_error(run(sector = "gn"), "[cso_toolkit.dw_run] There are two registers", fixed = TRUE)
})

test_that("the run reads a register laid out by the schema's layout:", {
	root <- local_project()
	put_register(root)
	lay <- c("layout:", "  master: \"{sector}/register.yml\"", "  deep_dive: \"{sector}/indicators/{code}.yml\"")
	move_masters <- function(masters) {
		for (s in names(masters)) {
			dir.create(file.path(root, s), showWarnings = FALSE)
			writeLines(masters[[s]], file.path(root, s, "register.yml"))
			unlink(file.path(root, "register", paste0(s, ".yml")))
		}
	}
	move_masters(list(gn = .REG_GN, cpd = .REG_CPD))
	writeLines(c(.REG_SCHEMA, lay), file.path(root, "register", "_schema.yml"))
	suppressWarnings(dw_indicator_register(root, write = TRUE, verbose = FALSE))
	res <- run(sector = "gn")
	expect_length(res$warnings, 0L)
	expect_equal(res$value$verdict, "clean")
	expect_equal(ran(), c("gn/01", "gn/02"))
	# A finding in a master that is not in register/ reaches the run
	move_masters(list(gn = .REG_GN_NO_NAME))
	reset_trail()
	res <- run(sector = "gn")
	expect_match(paste(res$warnings, collapse = "\n"), "GN_B: `name` is required and is not set", fixed = TRUE)
	expect_equal(res$value$verdict, "clean")
})

test_that("the register's warnings are counted by kind in the result and beside the verdict, which they do not change", {
	root <- local_project()
	put_register(root, masters = list(gn = .REG_GN_NO_NAME, cpd = .REG_CPD))
	res <- run(sector = "gn", log_file = "logs/run.txt")
	w <- res$value$warnings
	expect_named(w, .dw_reg_kinds)
	expect_equal(w[["required_fields"]], 1L)
	expect_equal(sum(w), 1L)
	expect_equal(res$value$verdict, "clean")
	expect_equal(res$value$nodes$verdict, "clean")
	line <- "Register: 1 warning(s) by kind: required_fields 1 -- they do not change the verdict."
	i <- grep("Register: ", res$messages, fixed = TRUE)
	expect_length(i, 1L)
	expect_match(res$messages[i], line, fixed = TRUE)
	expect_equal(i, grep("Run summary: ", res$messages, fixed = TRUE) + 1L)
	expect_true(any(grepl(line, readLines(file.path(root, "logs", "run.txt"), encoding = "UTF-8"), fixed = TRUE)))
	# beside the verdict with verbose = FALSE too
	quiet <- .capture(dw_run(sector = "gn", on_error = "continue", quit_on_failure = FALSE, log_file = FALSE, verbose = FALSE))
	expect_true(any(grepl(line, quiet$messages, fixed = TRUE)))
	# a register with no finding: every kind, at 0
	put_register(root)
	res <- run(sector = "gn")
	expect_named(res$value$warnings, .dw_reg_kinds)
	expect_equal(sum(res$value$warnings), 0L)
	expect_true(any(grepl("Register: no warnings.", res$messages, fixed = TRUE)))
	# no register: no counts, and no line
	unlink(file.path(root, "register"), recursive = TRUE)
	res <- run(sector = "gn")
	expect_length(res$value$warnings, 0L)
	expect_false(any(grepl("Register: ", res$messages, fixed = TRUE)))
})

test_that("the plan against the register: each plan_register rule is a finding, and the run follows the plan", {
	root <- local_project()
	# pt also compares cm's assembled file: one output listed by two nodes;
	# cm compares A's own output too: one node may list a file twice
	plan <- append(.PLAN, c("        compare:",
	                        "          - {output: CPD/PT_CM.csv, reference: canonical, by: [INDICATOR, REF_AREA]}"),
	               after = which(.PLAN == "        steps: [cpd/pt/run.R]"))
	plan <- append(plan, "          - {output: CPD/cm/A.csv, reference: canonical, by: [INDICATOR, REF_AREA]}",
	               after = grep("output: CPD/PT_CM.csv", plan, fixed = TRUE)[1])
	writeLines(plan, file.path(root, "run_plan.yml"))
	cpd <- c("indicators:",
	         "  A: {name: Code A, status: active, domain: pt}",   # the plan has A in cpd/cm
	         "  B: {name: Code B, status: active, domain: cm}",
	         "  C: {name: Code C, status: active}",               # no domain: not compared on it
	         "  D: {name: Code D, status: active, domain: cm}",   # no script, and cm has no steps
	         "  E: {name: Code E, status: active, domain: fgm}",  # fgm is not a domain of cpd
	         "  F: {name: Code F, status: active, domain: pt}",   # made by pt's steps
	         "  G: {name: Code G, status: retired, domain: fgm}", # retired: left out
	         "  H: {name: Code H, status: pending, domain: cm}")  # pending: needs no node yet
	gn <- c(.REG_GN, "  GN_C: {name: Code C, status: active}")      # made by gn's steps
	ed <- c("indicators:",
	        "  ED_X: {name: Ed X, status: active}",                # the plan has no sector ed
	        "  ED_P: {name: Ed P, status: pending}")
	put_register(root, masters = list(gn = gn, cpd = cpd, ed = ed))
	e <- expect_error(.capture(dw_run(action = "plan", strict = TRUE)), class = "dw_register_error")
	f <- e$findings[e$findings$kind == "plan_register", , drop = FALSE]
	expect_equal(f$indicator, c("A", "D", "E", "ED_X", NA))
	expect_equal(f$message, c(
		"A: the plan lists it under cpd/cm, the register under cpd/pt; the run follows the plan.",
		"D is active, but no node of the plan makes it: it is not a per-indicator script, and neither cpd/cm nor cpd has steps.",
		"E: its domain fgm is not a domain of cpd in the plan (cpd's domains: cm, pt).",
		"ED_X is active, but the plan has no sector ed, so no node of the plan makes it.",
		paste("CPD/PT_CM.csv is written by 2 nodes of the plan (cpd/cm, cpd/pt): many indicators may share a file,",
		      "but two nodes never write the same one.")))
	expect_equal(f$file, c("run_plan.yml", "register/cpd.yml", "register/cpd.yml", "register/ed.yml", "run_plan.yml"))
	cpd_lines <- readLines(file.path(root, "register", "cpd.yml"))
	expect_equal(f$line, c(grep("{code: A,", plan, fixed = TRUE), grep("^  D:", cpd_lines), grep("^  E:", cpd_lines), 2L,
	                       grep("output: CPD/PT_CM.csv", plan, fixed = TRUE)[2]))
	# Without strict they warn, and the run follows the plan: A runs in cm
	res <- run(sector = "cpd", domain = "cm")
	expect_equal(res$value$warnings[["plan_register"]], 5L)
	expect_true(any(grepl("5 plan_register findings: codes and files on which the run plan and the register disagree.",
	                      res$warnings, fixed = TRUE)))
	expect_true("cm/A" %in% ran())
	# A plan and a register that agree have none
	put_register(root, masters = list(gn = .REG_GN, cpd = .REG_CPD))
	writeLines(.PLAN, file.path(root, "run_plan.yml"))
	expect_equal(run(sector = "gn")$value$warnings[["plan_register"]], 0L)
})

test_that("sector_has_domains comes from the plan's domains for a sector the plan lists, in dw_run() and dw_indicator_register()", {
	root <- local_project()
	# The plan gives cpd domains, but its codes say none; it gives gn none, but
	# GN_A says one; ed is not in the plan, and ED_X says one.
	cpd <- c("indicators:", "  A: {name: Code A, status: active}", "  B: {name: Code B, status: active}",
	         "  C: {name: Code C, status: active}")
	gn <- c("indicators:", "  GN_A: {name: Code A, status: active, domain: x}", "  GN_B: {name: Code B, status: active}")
	ed <- c("indicators:", "  ED_X: {name: Ed X, status: active, domain: y}", "  ED_Y: {name: Ed Y, status: active}")
	put_register(root, masters = list(gn = gn, cpd = cpd, ed = ed))
	req <- function(f) sort(f$indicator[f$kind == "required_fields"], method = "radix")
	by_plan <- c("A", "B", "C", "ED_Y")
	by_register <- c("ED_Y", "GN_B")
	e <- expect_error(.capture(dw_run(action = "plan", strict = TRUE)), class = "dw_register_error")
	expect_equal(req(e$findings), by_plan)
	expect_match(e$findings$message[e$findings$indicator %in% "A" & e$findings$kind == "required_fields"],
	             "A: `domain` is required when sector has domains and is not set", fixed = TRUE)
	# dw_indicator_register() reads the plan next to the register too
	reg <- function() suppressWarnings(dw_indicator_register(root, verbose = FALSE))$findings
	expect_equal(req(reg()), by_plan)
	# the project profile's dw_run_plan, when it is in the register's folder
	file.rename(file.path(root, "run_plan.yml"), file.path(root, "plan_v2.yml"))
	assign("dw_run_plan", "plan_v2.yml", envir = globalenv())
	expect_equal(req(reg()), by_plan)
	# no plan next to the register: the register's own domains decide
	rm("dw_run_plan", envir = globalenv())
	expect_equal(req(reg()), by_register)
	# nor a plan that cannot be read
	writeLines("sectors: [", file.path(root, "run_plan.yml"))
	expect_equal(req(reg()), by_register)
})

# cpd's master with PT_X (made by pt's steps) and CPD_S (no domain), and a
# master for ed, which the plan does not list.
.REG_MORE <- list(gn = .REG_GN,
                  cpd = c(.REG_CPD, "  PT_X: {name: Pt X, status: active, domain: pt}",
                          "  CPD_S: {name: Cpd S, status: active}"),
                  ed = c("indicators:", "  ED_X: {name: Ed X, status: active}"))

test_that("through the register, dw_run(indicator = ) finds the node of a code made by shared steps, with no sector", {
	root <- local_project()
	put_register(root, masters = .REG_MORE)
	df <- .capture(dw_run(indicator = "GN_A", action = "plan"))$value
	expect_equal(df$node, c("gn", "gn", "gn"))
	expect_equal(df$kind, c("steps", "steps", "compare"))
	expect_equal(unique(df$indicators), "GN_A")
	res <- run(indicator = "GN_A")
	expect_equal(ran(), c("gn/01", "gn/02"))
	expect_equal(given("gn/02")$codes, "GN_A")
	expect_equal(unique(res$value$rows$INDICATOR), "GN_A")
	expect_equal(res$value$steps$status, c("ok", "ok", "ok"))
	# with a per-indicator script, in one call
	reset_trail()
	run(indicator = c("GN_A", "A"))
	expect_equal(ran(), c("gn/01", "gn/02", "cpd/setup", "cm/setup", "cm/A"))
	# read from the deposit
	got <- .capture(dw_run(indicator = "GN_B", action = "load"))$value
	expect_equal(unique(got$INDICATOR), "GN_B")
	# naming the sector as well finds the same node
	expect_equal(.capture(dw_run(sector = "gn", indicator = "GN_A", action = "plan"))$value, df)
	# the code's domain node, when it says selects; with no domain, its sector's one node that does
	plan <- append(.PLAN, "        selects: indicators", after = which(.PLAN == "        steps: [cpd/pt/run.R]"))
	writeLines(plan, file.path(root, "run_plan.yml"))
	reset_trail()
	run(indicator = "PT_X")
	expect_equal(ran(), c("cpd/setup", "pt/run"))
	expect_equal(given("pt/run")$codes, "PT_X")
	reset_trail()
	run(indicator = "CPD_S")
	expect_equal(ran(), c("cpd/setup", "pt/run"))
	expect_equal(given("pt/run")$codes, "CPD_S")
})

test_that("through the register, a code still needs a node that says selects: indicators, and stops clearly otherwise", {
	root <- local_project()
	put_register(root, masters = .REG_MORE)
	stops <- function(..., pattern) {
		e <- expect_error(run(...), pattern, fixed = TRUE)
		expect_envelope(e, "dw_run")
		e
	}
	# its node does not say selects: indicators
	e <- stops(indicator = "PT_X", pattern = "PT_X is not a per-indicator script, and cpd/pt does not say `selects: indicators`")
	expect_match(conditionMessage(e), "the indicator register puts PT_X in cpd, domain pt", fixed = TRUE)
	expect_match(conditionMessage(e), 'run the whole node, dw_run(sector = "cpd", domain = "pt")', fixed = TRUE)
	e <- stops(indicator = "CPD_S", pattern = "CPD_S is not a per-indicator script, and cpd does not say `selects: indicators`")
	expect_match(conditionMessage(e), 'run the whole node, dw_run(sector = "cpd")', fixed = TRUE)
	stops(indicator = "PT_X", action = "load", pattern = "PT_X is not a per-indicator script, and the plan lists no output for cpd/pt")
	# the register puts it in a sector the plan does not list, or outside the selection
	stops(indicator = "ED_X",
	      pattern = "The indicator register puts ED_X in ed, and the run plan has no sector ed, so nothing was run.")
	e <- stops(sector = "cpd", indicator = "GN_A",
	           pattern = "The indicator register puts GN_A in gn, which is not in the selection (sector = cpd), so nothing was run.")
	expect_match(conditionMessage(e), 'dw_run(indicator = "GN_A") finds its node through the register', fixed = TRUE)
	# neither a script nor in the register
	e <- stops(indicator = "ZZ", pattern = "ZZ is not a per-indicator script in the run plan, nor a code of the indicator register")
	expect_match(conditionMessage(e), "register it in its sector's master, with its domain", fixed = TRUE)
	# two nodes of its sector say selects, and the register gives it no domain
	plan <- append(.PLAN, "        selects: indicators", after = which(.PLAN == "        steps: [cpd/pt/run.R]"))
	plan <- append(plan, "        selects: indicators", after = which(plan == "        setup: [cpd/cm/setup.R]"))
	writeLines(plan, file.path(root, "run_plan.yml"))
	e <- stops(indicator = "CPD_S", pattern = "CPD_S could be made by more than one node that says `selects: indicators` (cpd/cm, cpd/pt)")
	expect_match(conditionMessage(e), "the indicator register gives CPD_S no domain of the plan", fixed = TRUE)
	expect_match(conditionMessage(e), "or set the code's `domain` in the register", fixed = TRUE)
	# its domain, in the register or named, picks the node
	expect_equal(unique(.capture(dw_run(indicator = "PT_X", action = "plan"))$value$node), c("cpd", "cpd/pt"))
	expect_equal(unique(.capture(dw_run(sector = "cpd", domain = "cm", indicator = "CPD_S", action = "plan"))$value$node),
	             c("cpd", "cpd/cm"))
	expect_length(trail(), 0L)
	expect_length(list.files(file.path(root, "sandbox"), recursive = TRUE), 0L)
})

test_that("in producer mode, a code whose node the register found is refused, as one of a node named", {
	root <- local_project(mode = "producer")
	put_register(root, masters = .REG_MORE)
	dep <- file.path(root, "deposit", "gn", "dw_gn.csv")
	before <- readLines(dep)
	e <- expect_error(run(indicator = "GN_A"), "In producer mode, GN_A cannot be made on its own", fixed = TRUE)
	expect_envelope(e, "dw_run")
	msg <- conditionMessage(e)
	expect_match(msg, "made by the shared steps of gn", fixed = TRUE)
	expect_match(msg, "found through the indicator register: GN_A", fixed = TRUE)
	expect_match(msg, "rerun it in reviewer mode", fixed = TRUE)
	expect_match(msg, 'read it from the deposit, dw_run(sector = "gn", indicator = "GN_A", action = "load")', fixed = TRUE)
	expect_match(msg, 'run the whole node, dw_run(sector = "gn")', fixed = TRUE)
	expect_length(trail(), 0L)
	expect_equal(readLines(dep), before)
	expect_run_cleared()
	# with a per-indicator code in the same call, the whole call is refused
	e <- expect_error(run(indicator = c("A", "GN_B")), "In producer mode, GN_B cannot be made on its own", fixed = TRUE)
	expect_length(trail(), 0L)
	# the plan of it is still shown, and a per-indicator script still runs
	expect_equal(nrow(.capture(dw_run(indicator = "GN_A", action = "plan"))$value), 3L)
	run(indicator = "A")
	expect_equal(ran(), c("cpd/setup", "cm/setup", "cm/A"))
	expect_equal(readLines(dep), before)
})

test_that("a run keeps its coded warnings in its folder and counts them in the summary", {
	skip_if_not_installed("jsonlite")
	root <- local_project(mode = "producer")
	assign("dw_records_dir", "work/records", envir = globalenv())
	assign("dw_records_mirror", "off", envir = globalenv())
	withr::local_envvar(CSO_RUN_DIR = NA)
	raise <- function(code) sprintf('%s("%s", "dw_api_fetch", "A finding.", why = "w", fix = "f")',
	                                "get('.dw_warn', envir = asNamespace('csotoolkit'))", code)
	put_script(root, "gn/01.R", .step("gn/01", extra = c(raise("FETCH_NO_RECORD"), raise("FETCH_NEW"), raise("FETCH_NO_RECORD"))))
	res <- run(sector = "gn", log_file = NULL)
	dir <- dirname(res$value$log_file)
	lines <- lapply(readLines(file.path(dir, "warnings.jsonl")), jsonlite::fromJSON)
	expect_identical(vapply(lines, `[[`, "", "code"), c("FETCH_NO_RECORD", "FETCH_NEW", "FETCH_NO_RECORD"))
	expect_match(res$messages, "Warnings with a code: FETCH_NO_RECORD 2", all = FALSE, fixed = TRUE)
	expect_match(res$messages, "Notes with a code: FETCH_NEW 1", all = FALSE, fixed = TRUE)
	files <- vapply(jsonlite::read_json(file.path(dir, "run.json"))$files, `[[`, "", "file")
	expect_true("warnings.jsonl" %in% files)
	expect_identical(Sys.getenv("CSO_RUN_DIR", unset = NA), NA_character_)
	# the next run counts its own only
	put_script(root, "gn/01.R", .step("gn/01"))
	expect_false(any(grepl("with a code", run(sector = "gn", log_file = NULL)$messages, fixed = TRUE)))
})

test_that("a run lists the files its steps read, by node: in inputs.jsonl, in run.json and in the summary", {
	skip_if_not_installed("jsonlite")
	root <- local_project(mode = "producer")
	assign("dw_records_dir", "work/records", envir = globalenv())
	assign("dw_records_mirror", "off", envir = globalenv())
	withr::local_envvar(CSO_RUN_DIR = NA, CSO_RUN_NODE = NA)
	f <- file.path(root, "in.csv")
	writeBin(charToRaw("id,v\nx,1\n"), f)
	read <- sprintf('get("dw_use", envir = asNamespace("csotoolkit"))("%s", verbose = FALSE)', f)
	put_script(root, "gn/01.R", .step("gn/01", extra = c(read, read)))
	res <- run(sector = "gn", log_file = NULL)
	j <- jsonlite::read_json(file.path(dirname(res$value$log_file), "run.json"))
	expect_length(j$inputs, 1L)
	expect_identical(j$inputs[[1]]$node, "gn")
	expect_identical(j$inputs[[1]]$bytes, 9L)
	expect_true("inputs.jsonl" %in% vapply(j$files, `[[`, "", "file"))
	expect_true(any(grepl("Files read with dw_use: 1", res$messages, fixed = TRUE)))
	expect_true(any(grepl(sprintf("in.csv: SHA-256 %s, with no record of when it was saved", substr(.dw_sha256_file(f), 1, 12)), res$messages, fixed = TRUE)))
	expect_identical(Sys.getenv("CSO_RUN_NODE", unset = NA), NA_character_)
})

test_that("a run lists the frozen fetches it read: in fetches.jsonl, in run.json and in the summary (#603)", {
	skip_if_not_installed("jsonlite")
	root <- local_project(mode = "producer")
	raw <- file.path(root, "raw")
	csv <- file.path(raw, "_apis", "csv")
	dir.create(csv, recursive = TRUE)
	local_state(teamsRawData = raw, teamsRawDataCanonical = raw)
	assign("dw_records_dir", "work/records", envir = globalenv())
	assign("dw_records_mirror", "off", envir = globalenv())
	withr::local_envvar(CSO_RUN_DIR = NA)
	at <- format(Sys.time() - 10 * 86400 - 300, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
	for (k in c("b", "a")) {
		writeLines(c("id,v", "x,1"), file.path(csv, paste0(k, ".csv")))
		writeLines(sprintf('{"sha256": "%s", "user": "ana", "metadata": {%s}}', .dw_sha256_file(file.path(csv, paste0(k, ".csv"))),
		                   if (k == "b") sprintf('"fetched_at": "%s"', at) else ""), file.path(csv, paste0(k, ".csv.provenance.json")))
	}
	read <- function(k) sprintf('get("dw_api_fetch", envir = asNamespace("csotoolkit"))("csv", "%s")', k)
	put_script(root, "gn/01.R", .step("gn/01", extra = c(read("b"), read("a"), read("b"))))
	res <- run(sector = "gn", log_file = NULL)
	j <- jsonlite::read_json(file.path(dirname(res$value$log_file), "run.json"))
	expect_identical(names(j)[match("steps", names(j)) + 1:2], c("inputs", "fetches"))
	expect_identical(vapply(j$fetches, `[[`, "", "fetch_key"), c("b", "a"))
	expect_identical(j$fetches[[1]]$age_days, 10L)
	expect_true("fetches.jsonl" %in% vapply(j$files, `[[`, "", "file"))
	said <- grep("Files fetched|csv/[ab]:", res$messages, value = TRUE)
	expect_length(said, 3L)
	expect_match(said[[1]], "Files fetched, or read from a frozen copy: 2", fixed = TRUE)
	expect_match(said[[2]], "csv/a: fetch time not known, by ana", fixed = TRUE)
	expect_match(said[[3]], sprintf("csv/b: fetched at %s, 10 days old, by ana", at), fixed = TRUE)
	# a run that reads none says nothing, and its record has an empty list
	put_script(root, "gn/01.R", .step("gn/01"))
	res <- run(sector = "gn", log_file = NULL)
	expect_false(any(grepl("Files fetched|Files read", res$messages)))
	expect_identical(jsonlite::read_json(file.path(dirname(res$value$log_file), "run.json"))$fetches, list())
})
