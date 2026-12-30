# =============================================================================
# dw_log -- the run's records: each output written, each comparison made
# =============================================================================
#
# A sector conductor calls dw_log_output() after a step writes a file, and
# dw_log_compare() to compare that file with its canonical deposit. Each call
# prints what it found and keeps a record, from which the project conductor
# gives the run's verdict: clean, differs or unverified.
#
# Ported from DW-Production's project profile (profile_DW-Production.R at 4afab04,
# lines 697-719 and 748-862; #462), with the same names, arguments, records
# and counts. Two differences, both on purpose:
#   - the messages carry the toolkit's envelope, with Why and Fix lines;
#   - dw_log_compare() does not compare on `by` columns that are missing from
#     a side, or on keys that are not unique (#455). It records a comparison
#     that could not be made instead; dw_compare() itself now stops on both.
# One addition: dw_log_compare(indicators = ) compares only the indicators a
# partial run made, so it does not report the others as removed
# (DW-Production #447, point 3).
#
# The records go to two places:
#   - the run state below, while a run is on. dw_run() (dw_run.R) switches
#     it on and reads it per node (a sector, or a domain of one); outside a
#     dw_run() call nothing switches it on, and the records go to the globals
#     only;
#   - the project profile's four globals, dw_created_files, dw_compare_log,
#     dw_repro_problems and dw_output_records, each only when it already
#     exists in the global environment. DW-Production's project conductor
#     resets three of them before each sector conductor and collects them
#     after it, and its dw_run_summary() reads all four, so both keep working
#     while the records move. The mirroring goes once dw_run_summary() is a
#     toolkit function.
#
# Never fatal: a missing output, a missing reference, or a comparison that
# cannot be made or fails, is printed in a box of `!` rows and recorded as a
# problem, and the call returns. A difference also raises a warning.
#
# Mode contract: reads only. The output just written is read where it is,
# not through dw_use(): in reviewer mode dw_use() reads a sandbox path from
# the canonical deposit, and the comparison would report no change (#111).
#
# R only for now; Python follows (#462).

# ============================================================================
# The run state
# ============================================================================

# One environment a session, created only if it is absent. A consumer such as
# DW-Production sources the vendored files into the global environment, and
# some of its step scripts source the project profile, and with it this file,
# again in the middle of a run: an unconditional `<-` here would then replace
# the state with an empty one and lose every record made before. The guard
# runs where the file is evaluated: in the package's namespace once, when the
# package is built, so nothing is assigned into the locked namespace at call
# time (the functions below only change the environment's contents); in the
# global environment, or the environment a file is sourced into, at every
# source(), where it keeps the existing state. An option would also survive
# a source(), but it would be one more piece of session state outside the
# global environment.
if (!exists(".dw_run_state", inherits = FALSE)) .dw_run_state <- new.env(parent = emptyenv())

#' Switch the run state off and drop its records
#'
#' `dw_run()` calls it when a run ends, normally or on an
#' error, so that a later call outside a run records nothing there.
#'
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_run_state_clear <- function() {
	st <- .dw_run_state
	assign("active", FALSE, envir = st)
	assign("node", NULL, envir = st)
	Sys.unsetenv("CSO_RUN_NODE")
	for (k in c("outputs", "comparisons", "problems")) assign(k, list(), envir = st)
	invisible(NULL)
}

#' Switch the run state on, with no records and no node
#'
#' `dw_run()` calls it when a run starts. Records left from
#' an earlier run are dropped, so a nested run reads `.dw_run_state_read()$active`
#' first and leaves the state as it is.
#'
#' @return `TRUE`, invisibly.
#' @keywords internal
#' @noRd
.dw_run_state_activate <- function() {
	.dw_run_state_clear()
	assign("active", TRUE, envir = .dw_run_state)
	invisible(TRUE)
}

#' Set the node that is running
#'
#' Each record made while a run is on is tagged with this node.
#'
#' @param node One name, such as `"gn"` or `"cpd/cm"`, or `NULL` for none.
#' @return The node set before, invisibly.
#' @keywords internal
#' @noRd
.dw_run_state_set_node <- function(node = NULL) {
	if (!is.null(node) && (!is.character(node) || length(node) != 1L || is.na(node) || !nzchar(node))) {
		stop("[cso_toolkit.dw_run_state] `node` must be one name, such as \"gn\" or \"cpd/cm\", or NULL.\n",
		     "  Fix: pass the sector, or the sector and its domain, that is running.", call. = FALSE)
	}
	old <- .dw_run_state$node
	assign("node", node, envir = .dw_run_state)
	# For the lists of the files a run reads, also in a program a step starts.
	if (is.null(node)) Sys.unsetenv("CSO_RUN_NODE") else Sys.setenv(CSO_RUN_NODE = node)
	invisible(old)
}

#' Read the run state
#'
#' @param node `NULL` for every record, or a node's name for its records only.
#' @return A list: `active` (`TRUE` while a run is on), `node` (the node
#'   running, or `NULL`), and the records `outputs`, `comparisons` and
#'   `problems`, each a list of the records [dw_log_output()] and
#'   [dw_log_compare()] keep, with a `node` field when a node was set.
#' @keywords internal
#' @noRd
.dw_run_state_read <- function(node = NULL) {
	st <- .dw_run_state
	pick <- function(k) {
		recs <- st[[k]]
		if (is.null(recs)) recs <- list()
		if (is.null(node)) recs else Filter(function(r) identical(r$node, node), recs)
	}
	list(active = isTRUE(st$active), node = st$node,
	     outputs = pick("outputs"), comparisons = pick("comparisons"), problems = pick("problems"))
}

#' Add a record to the run state, when a run is on
#'
#' @param kind `"outputs"`, `"comparisons"` or `"problems"`.
#' @param record The record, a list.
#' @return `TRUE` when it was added, invisibly.
#' @keywords internal
#' @noRd
.dw_run_state_add <- function(kind, record) {
	st <- .dw_run_state
	if (!isTRUE(st$active)) return(invisible(FALSE))
	if (!is.null(st$node)) record$node <- st$node
	assign(kind, c(st[[kind]], list(record)), envir = st)
	invisible(TRUE)
}

# ============================================================================
# Records and lines
# ============================================================================

#' Append to one of the project profile's globals, when it exists there
#'
#' In the global environment itself, where the project profile creates the
#' globals and DW-Production's project conductor resets and collects them.
#' Never creates one.
#'
#' @param name The global's name.
#' @param value What to append: a path, or `list(record)`.
#' @return `TRUE` when it was appended, invisibly.
#' @keywords internal
#' @noRd
.dw_log_mirror <- function(name, value) {
	genv <- globalenv()
	if (!exists(name, envir = genv, inherits = FALSE)) return(invisible(FALSE))
	.dw_set_global(name, c(get(name, envir = genv, inherits = FALSE), value))
	invisible(TRUE)
}

#' Keep a record: in the project profile's globals that exist, and the run state
#'
#' @param kind `"outputs"`, `"comparisons"` or `"problems"`.
#' @param record The record, a list.
#' @param run_only Fields that only the run state keeps, a list or `NULL`:
#'   the globals keep the project profile's records as they are.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_log_keep <- function(kind, record, run_only = NULL) {
	switch(kind,
		outputs = {
			.dw_log_mirror("dw_created_files", record$path)
			.dw_log_mirror("dw_output_records", list(record))
		},
		comparisons = .dw_log_mirror("dw_compare_log", list(record)),
		problems = .dw_log_mirror("dw_repro_problems", list(record)))
	.dw_run_state_add(kind, c(record, run_only))
	invisible(NULL)
}

#' Print lines into the run log, or to the console
#'
#' A project conductor that logs defines `log_message()`, which stamps the
#' time, writes to its log and prints. Without one, or when it fails (its log
#' is closed once the project conductor has finished), a line goes to
#' [message()].
#'
#' @param lines Character. The lines, one call each.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_log_say <- function(lines) {
	lm <- get0("log_message", envir = globalenv(), mode = "function")
	for (ln in lines) {
		if (is.null(lm) || !isTRUE(tryCatch({ lm(ln); TRUE }, error = function(e) FALSE))) message(ln)
	}
	invisible(NULL)
}

#' Print a result: the first line in the envelope, the rest as they are
#'
#' @param fn The calling function's name.
#' @param lines Character. The first line, then indented continuation lines.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_log_lines <- function(fn, lines) .dw_log_say(c(paste0("[cso_toolkit.", fn, "] ", lines[1]), lines[-1]))

#' Print an alert in a box of `!` rows
#'
#' Rows of `!`, not a colour or an icon, so the alert reads the same in
#' RStudio, a terminal and the log file. Shown whatever `verbose` says, as a
#' warning is.
#'
#' @param fn The calling function's name.
#' @param title What happened.
#' @param lines The details, then the Why and Fix lines.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_log_alert <- function(fn, title, lines = character(0)) {
	bar <- strrep("!", 74)
	.dw_log_say(c(bar, paste0("!!! [cso_toolkit.", fn, "] ", title), paste0("!!!   ", lines), bar))
}

#' The run state in a few words, for the debug lines
#' @keywords internal
#' @noRd
.dw_log_state_txt <- function() {
	st <- .dw_run_state_read()
	if (!st$active) "run state off" else if (is.null(st$node)) "run state on, no node" else paste0("run state on, node ", st$node)
}

# ============================================================================
# dw_log_output
# ============================================================================

#' Log an output a step wrote, and record it
#'
#' For a sector conductor: call it after a step writes a file. It prints the
#' file's path and size and, for a CSV file, its rows and columns, and keeps a
#' record of the output for the run's verdict. A path with no file is printed
#' in a box of `!` rows ("OUTPUT MISSING") and recorded as a problem, which
#' makes the run unverified; the call carries on.
#'
#' A CSV file of up to 25 MB is read in full with `data.table::fread()`, for
#' its rows and columns and for the number of distinct indicators (the first
#' of the columns `INDICATOR`, `indicator`, `Shortind`) and reference areas
#' (`REF_AREA`, `ref_area`, `M49`, `iso3`). Of a larger CSV file only the
#' header is read, for the number of columns. Of any other file only the size
#' is taken.
#'
#' The lines go to `log_message()` when the project conductor defines one,
#' and so into the run log; otherwise to the console.
#'
#' @param path Character. The path of the file the step wrote.
#' @param note Character. A short note, printed after the line and kept in
#'   the record. Default `""`, no note.
#' @param compare Logical. `TRUE` (default): the output is meant to be
#'   compared with its canonical deposit, by [dw_log_compare()] or by the run
#'   plan, and a [dw_run()] node that logs it without comparing it is
#'   unverified. `FALSE`: the file is recorded but, on purpose, not compared,
#'   such as an input table or a diagnostics table that is not a deliverable.
#'   `note` must then say why. In a [dw_run()] run such a file does not count
#'   against its node, and the run summary lists it with its note; a node
#'   still has to compare at least one output to be clean. Outside a run,
#'   only the printed line changes.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()]. The
#'   OUTPUT MISSING box is shown either way.
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (how the size was read, the run state). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return `path`, invisibly.
#'
#' @section Records:
#' An output is recorded as a list with `file` (the file name), `path`,
#' `bytes`, `rows`, `cols`, `indicators`, `ref_areas` (`NA` when not read),
#' `dims_source` (`"full"`, `"header_only"`, `"unread"` for a CSV file that
#' could not be read, or `"non_csv"`) and `note`. A missing output is
#' recorded as a problem: `kind = "output_missing"`, `label` (the file name)
#' and `detail` (the path).
#'
#' Each record is appended to a global of the same purpose in the global
#' environment, when the project profile has created it: the path to
#' `dw_created_files` and the record to `dw_output_records`, a problem to
#' `dw_repro_problems`. DW-Production's project conductor gives its verdict
#' from these globals; the toolkit never creates them. While a toolkit run is
#' on, the record also goes into the run's own state, with the node that is
#' running; with `compare = FALSE`, that copy also has `compare = FALSE`. The
#' globals get the project profile's record, without it.
#'
#' @section Errors:
#' Stops with a `[cso_toolkit.dw_log_output]` envelope only when `path` is not
#' one string, `note` is not one value, `compare` is not `TRUE` or `FALSE`, or
#' `compare = FALSE` comes without a `note`.
#'
#' @seealso [dw_log_compare()] to compare the output with its canonical
#'   deposit; [dw_save()], which writes it.
#' @family io
#' @examples
#' d <- tempfile("dw_log_")
#' dir.create(d)
#' out <- file.path(d, "dw_xx.csv")
#' utils::write.csv(data.frame(INDICATOR = "XX_IND", REF_AREA = c("AAA", "BBB"),
#'                             OBS_VALUE = c(1, 2)), out, row.names = FALSE)
#'
#' # A project profile creates the run's records; the helper appends to them.
#' dw_created_files <- character(0)
#' dw_output_records <- list()
#' dw_log_output(out, note = "headline output")
#' dw_created_files
#' dw_output_records[[1]]$rows
#'
#' # A path with no file: an OUTPUT MISSING box, and no stop
#' dw_log_output(file.path(d, "not_written.csv"))
#'
#' # A diagnostics table: recorded, and on purpose not compared
#' diag <- file.path(d, "xx_diagnostics.csv")
#' utils::write.csv(data.frame(step = "aggregate", rows_in = 2L), diag, row.names = FALSE)
#' dw_log_output(diag, note = "diagnostics of the aggregation, not a deliverable",
#'               compare = FALSE)
#'
#' rm(dw_created_files, dw_output_records)
#' unlink(d, recursive = TRUE)
#' @export
dw_log_output <- function(path, note = "", compare = TRUE, verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (!is.character(path) || length(path) != 1L) {
		stop("[cso_toolkit.dw_log_output] `path` must be one file path.\n",
		     "  Fix: pass the path of the file the step wrote, as a single string.", call. = FALSE)
	}
	if (is.null(note)) note <- ""
	if (length(note) != 1L) {
		stop("[cso_toolkit.dw_log_output] `note` must be one string.\n",
		     "  Fix: pass a short note as a single string, or leave `note` out.", call. = FALSE)
	}
	if (!is.logical(compare) || length(compare) != 1L || is.na(compare)) {
		stop("[cso_toolkit.dw_log_output] `compare` must be TRUE or FALSE.\n",
		     "  Fix: leave `compare` out for an output that is compared, or pass compare = FALSE, with a note, ",
		     "for one that is not compared on purpose.", call. = FALSE)
	}
	if (!compare && (is.na(note) || !nzchar(trimws(as.character(note))))) {
		stop("[cso_toolkit.dw_log_output] `compare = FALSE` needs a `note` that says why the file is not compared.\n",
		     "  Why: the run summary lists every file that is not compared on purpose, with its note.\n",
		     "  Fix: pass note = \"<why>\", for example note = \"diagnostics of the aggregation, not a deliverable\".",
		     call. = FALSE)
	}
	if (!file.exists(path)) {
		.dw_log_alert("dw_log_output", sprintf("OUTPUT MISSING: expected output was not written: %s", path),
		              c("Why: this output was logged, but there is no file at that path.",
		                "Fix: check the step that writes it; until the file is there, the run is unverified."))
		.dw_log_keep("problems", list(kind = "output_missing", label = basename(path), detail = path))
		.dw_dbg("dw_log_output", "recorded output_missing | ", .dw_log_state_txt(), d = d)
		return(invisible(path))
	}
	bytes <- file.size(path)
	n_rows <- NA_integer_; n_cols <- NA_integer_
	n_ind <- NA_integer_; n_ref <- NA_integer_
	dims_source <- "non_csv"                                # full | header_only | unread | non_csv
	dims <- ""
	if (endsWith(tolower(path), ".csv")) {
		if (bytes <= 25 * 1024^2) {                           # full dims for modest files
			x <- tryCatch(data.table::fread(path, showProgress = FALSE), error = function(e) NULL)
			if (!is.null(x)) {
				n_rows <- nrow(x); n_cols <- ncol(x)
				ic <- intersect(c("INDICATOR", "indicator", "Shortind"), names(x))
				if (length(ic)) n_ind <- length(unique(x[[ic[1]]]))
				rc <- intersect(c("REF_AREA", "ref_area", "M49", "iso3"), names(x))
				if (length(rc)) n_ref <- length(unique(x[[rc[1]]]))
				dims <- sprintf(" [%d x %d]", n_rows, n_cols)
				dims_source <- "full"
			} else {
				dims_source <- "unread"                           # a CSV file that fread() could not read
			}
		} else {                                              # a large file: its header only, no full read
			nc <- tryCatch(ncol(data.table::fread(path, nrows = 0L, showProgress = FALSE)), error = function(e) NA_integer_)
			if (!is.na(nc)) { n_cols <- nc; dims <- sprintf(" [? x %d; dims partial: file >25MB]", nc) }
			dims_source <- "header_only"
		}
	}
	if (v) {
		.dw_log_lines("dw_log_output", sprintf("Output created: %s (%s bytes)%s%s", path,
		                                       format(bytes, big.mark = ","), dims,
		                                       if (!compare) paste0(" -- not compared, on purpose: ", note)
		                                       else if (nzchar(note)) paste0(" -- ", note) else ""))
	}
	.dw_log_keep("outputs", list(
		file = basename(path), path = path, bytes = bytes,
		rows = n_rows, cols = n_cols, indicators = n_ind, ref_areas = n_ref,
		dims_source = dims_source, note = note),
		run_only = if (!compare) list(compare = FALSE))
	.dw_dbg("dw_log_output", "dims_source=", dims_source, if (!compare) " compare=FALSE", " | ", .dw_log_state_txt(), d = d)
	invisible(path)
}

# ============================================================================
# dw_log_compare
# ============================================================================

#' What is wrong with the settings of dw_log_compare()'s report, if anything
#'
#' The folder and the pattern are checked here; the others by the check
#' [dw_compare()] makes, so the two functions refuse the same settings.
#'
#' @param report_to,by,unit_col,base_units,base_units_pattern,group_col,level_names,max_lines
#'   As given to [dw_log_compare()]; `by` is `NULL` when it was not given.
#' @return `NULL`, or a list with `what`, `why` and `fix`.
#' @keywords internal
#' @noRd
.dw_log_report_problem <- function(report_to, by, unit_col, base_units, base_units_pattern, group_col,
                                   level_names, max_lines, refresh = TRUE) {
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
	if (is.null(report_to)) {
		if (identical(refresh, FALSE)) {
			return(list(what = "`refresh` is about the report, and `report_to` was not given.",
			            why = "without the report it would be ignored without a message.",
			            fix = "add `report_to`, the folder for the report, or leave it out."))
		}
		if (is.null(unit_col) && is.null(base_units) && is.null(base_units_pattern) && is.null(group_col)) return(NULL)
		return(list(what = "`unit_col`, `base_units`, `base_units_pattern` and `group_col` describe the report, and `report_to` was not given.",
		            why = "without the report they would be ignored without a message.",
		            fix = "add `report_to`, the folder for the report, or leave them out."))
	}
	if (!one(report_to)) {
		return(list(what = "`report_to` must be one folder path.",
		            why = "the report and the rows that differ are written into it.",
		            fix = "pass a folder outside the repository's tracked files, as `report_to = file.path(\"logs\", \"compare\")`."))
	}
	if (!is.null(base_units_pattern)) {
		if (!is.null(base_units)) {
			return(list(what = "`base_units` and `base_units_pattern` were both given.",
			            why = "each says which units are the base units; together they could disagree.",
			            fix = "give the codes in `base_units`, or a regular expression in `base_units_pattern`."))
		}
		ok <- one(base_units_pattern) &&
			!inherits(tryCatch(grepl(base_units_pattern, ""), error = identity, warning = identity), "condition")
		if (!ok) {
			return(list(what = "`base_units_pattern` must be one regular expression.",
			            why = "the units whose code it matches are the base units.",
			            fix = "pass, for example, `base_units_pattern = \"^[A-Z]{3}$\"`."))
		}
		if (is.null(unit_col)) base_units <- character(0)    # so that the check below asks for `unit_col`
	}
	if (is.null(by)) return(NULL)                            # no keys: the comparison is refused later
	.dw_compare_report_problem(TRUE, by, unit_col, base_units, group_col, level_names, max_lines, refresh)
}

#' What stops a comparison of some indicators only, if anything
#'
#' The rows of the indicators are picked by `indicator_col` in each side, so
#' both sides must have been read, and both must have that column.
#'
#' @param current,reference A data frame, or a path (a side that could not
#'   be read).
#' @param codes Character. The indicator codes, cleaned: unique, no `NA`, no
#'   `""`.
#' @param indicator_col The column that holds the codes, as given.
#' @return `NULL`, or a list with `what`, `lines`, `why` and `fix`.
#' @keywords internal
#' @noRd
.dw_log_scope_problem <- function(current, reference, codes, indicator_col) {
	if (!is.character(indicator_col) || length(indicator_col) != 1L || is.na(indicator_col) || !nzchar(indicator_col)) {
		return(list(what = "`indicator_col` is not one column name", lines = character(0),
		            why = "the rows of the indicators are picked by the column that holds their codes.",
		            fix = "pass in `indicator_col` that column's name, such as \"INDICATOR\" (the default)."))
	}
	if (!length(codes)) {
		return(list(what = "`indicators` names no indicator", lines = character(0),
		            why = "a comparison of no indicator compares nothing, and would report the run as reproducing the deposit.",
		            fix = "pass the codes of the indicators the run made, or leave `indicators` out to compare every row."))
	}
	sides <- list(current = current, "the reference" = reference)
	# The first side not read: the reference is read only once current is.
	unread <- names(sides)[!vapply(sides, is.data.frame, logical(1))]
	if (length(unread)) {
		return(list(what = "a file was not read, so its rows of the indicators cannot be picked",
		            lines = sprintf("not read: %s", unread[1]),
		            why = "the rows are picked from the data, which needs both files read.",
		            fix = "check that the output can be read with data.table::fread() and the reference with dw_use()."))
	}
	gone <- names(sides)[!vapply(sides, function(x) indicator_col %in% names(x), logical(1))]
	if (length(gone)) {
		return(list(what = "the indicator column is not in both files",
		            lines = sprintf("missing from %s: %s", gone, indicator_col),
		            why = "without it the rows of the indicators cannot be picked, and a comparison of every row would report the indicators the run did not make as removed.",
		            fix = "pass in `indicator_col` the column that holds the indicator codes in both files."))
	}
	NULL
}

#' Compare an output with its canonical deposit, log the result and record it
#'
#' For a sector conductor: call it after [dw_log_output()], to check that the
#' file a run just wrote reproduces the one in the canonical deposit. It runs
#' [dw_compare()] and prints what was compared, the [dw_compare()] call that
#' gives the same result, and the counts of added, removed and changed rows.
#' The comparison is recorded for the run's verdict.
#'
#' Nothing here stops the run. A difference prints a box of `!` rows
#' ("REPRODUCIBILITY ALERT"), then where the differences are, from
#' [dw_profile_diff()], and raises a warning. A comparison that cannot be
#' made is printed in a box and recorded as a problem, which makes the run
#' unverified:
#' * "COMPARE SKIPPED": `reference` is a path with no file;
#' * "COMPARE FAILED": a `by` column is missing from either side, or the
#'   `by` keys are not unique in either; with `indicators`, a side could not
#'   be read, `indicator_col` is not in both, or neither has a row of the
#'   indicators; or [dw_compare()] stopped with an error.
#'
#' `current`, given as a path, is read where it is with
#' `data.table::fread()`, not through [dw_use()]: in reviewer mode
#' [dw_use()] reads a sandbox path from the canonical deposit, and the
#' comparison would report no change (#111). `reference` is read with
#' [dw_use()], as [dw_compare()] reads it.
#'
#' A `by` column that one side lacks, or keys that are not unique, make
#' [dw_compare()] stop (#455): on such keys the join matches rows that are
#' not the same, and its result can grow past the memory. This function
#' checks the same two things first, and records the comparison as failed
#' instead of stopping, so the run goes on.
#'
#' A run that makes only some of the indicators in the deposit, such as a
#' sector conductor run for one indicator, passes their codes in
#' `indicators`. Both sides are then cut to the rows whose `indicator_col` is
#' one of them before the keys are checked and the rows compared. Compared
#' whole, the deposit's other indicators would all count as removed, and the
#' run would look as if it had lost them (DW-Production #447, point 3). The
#' lines and the record say how many of the reference's indicators were
#' compared.
#'
#' @param current Character path of the file the run just wrote, or a data
#'   frame.
#' @param reference Character path of the canonical deposit of that file, or
#'   a data frame.
#' @param by Character. The columns that identify a row in both files.
#' @param ... Nothing is passed on. An argument after `by` is read only when
#'   it is named in full; one with no name, or with a name the function does
#'   not have, stops.
#' @param numeric_value_cols Character or `NULL`. The value columns to compare
#'   as numbers, within `tol`. `NULL`, the default, takes every column that
#'   holds numbers in both files. When you name some, the others are compared
#'   as text, so a difference in the 13th digit counts as a change.
#' @param value_cols Character or `NULL`. The columns to compare; `NULL`, the
#'   default, compares every column that is in both files and not in `by`.
#' @param tol Numeric. The tolerance for the columns compared as numbers.
#'   Default `1e-5`.
#' @param label Character or `NULL`. The name of the comparison in the lines
#'   and the record. Default: the file name of `current`, or `"current"` for a
#'   data frame.
#' @param indicators Character or `NULL`. The codes of the indicators the run
#'   made: only their rows are compared, in both files. `NULL`, the default,
#'   compares every row. Codes are matched exactly, as text.
#' @param indicator_col Character. The column that holds the indicator codes
#'   in both files. Default `"INDICATOR"`. Used only with `indicators`.
#' @param report_to Character or `NULL`. A folder for the detailed report of
#'   the comparison ([dw_compare()]'s `report = TRUE`): `<label>_compare.md`,
#'   with the rows that differ in CSV files beside it. It is written whether
#'   or not the files differ, so the folder never holds the report of an
#'   earlier run, unless `refresh` is `FALSE`. The report names who produced
#'   the reference and, in a reviewer's session, who reviewed it. `NULL`,
#'   the default, writes nothing.
#' @param unit_col,group_col,level_names,max_lines With `report_to`, passed
#'   to [dw_compare()]: the key column that names the unit of a row (such as
#'   the area), a second key column to break the units down by (such as the
#'   indicator), the names of the two levels of units, and the most lines a
#'   table of the report shows.
#' @param refresh Logical. With `report_to`, `TRUE`, the default, writes the
#'   report again; `FALSE` keeps a report that is there, and the files beside
#'   it, and says so.
#' @param base_units Character or `NULL`. With `unit_col`, the codes of the
#'   base units (the countries); the other units are the second level (the
#'   aggregates).
#' @param base_units_pattern Character or `NULL`. A regular expression in
#'   place of `base_units`: the units whose code it matches, in either file,
#'   are the base units. `"^[A-Z]{3}$"` takes every code of three capital
#'   letters. Give one of the two, not both.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()]. The
#'   boxes of `!` rows are shown either way.
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (how `current` was read, the run state). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return The list [dw_compare()] returns, invisibly; `NULL`, invisibly, when
#'   no comparison was made.
#'
#' @section Records:
#' A comparison is recorded as a list with `label`, `reference` (as given),
#' `call` (the [dw_compare()] call, as text) and `summary` (the one-row
#' summary [dw_compare()] returns, with `added`, `removed` and `changed`).
#' With `indicators`, it also has `scope`: a list with `indicator_col`,
#' `indicators` (the codes compared), `n_indicators` (their number) and
#' `n_reference_indicators` (the number of indicators in the whole
#' reference), and `call` reads only their rows. A comparison that could
#' not be made is recorded as a problem: `kind` is
#' `"compare_skipped"` (with `label` and `detail`, the reference) or
#' `"compare_failed"` (with `label`, `reference` and `detail`, what went
#' wrong). With `report_to`, a comparison also has `report`, the path of the
#' report.
#'
#' Each record is appended to a global of the same purpose in the global
#' environment, when the project profile has created it: a comparison to
#' `dw_compare_log`, a problem to `dw_repro_problems`. DW-Production's
#' project conductor gives its verdict from these globals; the toolkit never
#' creates them. While a toolkit run is on, the record also goes into the
#' run's own state, with the node that is running.
#'
#' @section Warnings:
#' A difference raises a `[cso_toolkit.dw_log_compare]` warning with the
#' counts. [dw_compare()]'s own warnings, for an empty side, pass through.
#'
#' @seealso [dw_compare()], which makes the comparison; [dw_profile_diff()],
#'   which finds where the differences are; [dw_log_output()].
#' @family io
#' @examples
#' d <- tempfile("dw_log_")
#' dir.create(d)
#' deposit <- file.path(d, "deposit.csv")
#' out <- file.path(d, "dw_xx.csv")
#' x <- data.frame(REF_AREA = c("AAA", "BBB"), TIME_PERIOD = 2020,
#'                 OBS_VALUE = c(1, 2))
#' utils::write.csv(x, deposit, row.names = FALSE)
#' utils::write.csv(x, out, row.names = FALSE)
#'
#' # A project profile creates the run's records; the helper appends to them.
#' dw_compare_log <- list()
#' dw_repro_problems <- list()
#' keys <- c("REF_AREA", "TIME_PERIOD")
#'
#' # The run reproduces the deposit: no differences
#' res <- dw_log_compare(out, deposit, by = keys, numeric_value_cols = "OBS_VALUE")
#' res$summary$changed
#'
#' # A changed value: a REPRODUCIBILITY ALERT box, and a warning
#' x$OBS_VALUE[2] <- 2.5
#' utils::write.csv(x, out, row.names = FALSE)
#' res <- suppressWarnings(
#'   dw_log_compare(out, deposit, by = keys, numeric_value_cols = "OBS_VALUE"))
#' res$summary$changed
#'
#' # A key column that is not in the files: nothing is compared
#' dw_log_compare(out, deposit, by = c(keys, "SEX"))
#' dw_repro_problems[[1]]$kind
#' length(dw_compare_log)
#'
#' rm(dw_compare_log, dw_repro_problems)
#' unlink(d, recursive = TRUE)
#' @export
dw_log_compare <- function(current, reference, by, ..., numeric_value_cols = NULL,
                           value_cols = NULL, tol = 1e-5, label = NULL,
                           indicators = NULL, indicator_col = "INDICATOR",
                           report_to = NULL, unit_col = NULL, base_units = NULL,
                           base_units_pattern = NULL, group_col = NULL,
                           level_names = c("units", "aggregates"), max_lines = 1000L,
                           refresh = TRUE, verbose = NULL, debug = NULL) {
	.dw_dots_named("dw_log_compare", substitute(list(...)), 'numeric_value_cols = "OBS_VALUE"')
	# Nothing here is passed on, so an argument it does not know is a mistake.
	if (...length()) {
		stop(sprintf(
			"[cso_toolkit.dw_log_compare] Unknown argument(s): %s.\n  Why: an argument after `by` is read only when its name is given in full.\n  Fix: use the full name, one of: %s.",
			paste0("`", names(substitute(list(...)))[-1L], "`", collapse = ", "),
			paste0("`", setdiff(names(formals(dw_log_compare)), c("current", "reference", "by", "...")), "`", collapse = ", ")),
			call. = FALSE)
	}
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (is.null(label)) label <- if (is.character(current)) basename(current) else "current"
	# The settings of the report are the caller's: a wrong one stops here,
	# before anything is read.
	rp <- .dw_log_report_problem(report_to, if (missing(by)) NULL else by, unit_col, base_units,
	                             base_units_pattern, group_col, level_names, max_lines, refresh)
	if (!is.null(rp)) {
		stop(sprintf("[cso_toolkit.dw_log_compare] %s\n  Why: %s\n  Fix: %s", rp$what, rp$why, rp$fix), call. = FALSE)
	}
	ref_lbl <- if (is.character(reference)) reference else "the supplied data frame"
	# The file compared, kept in the run state only: dw_run() checks with it
	# that every output a node logged was compared.
	run_only <- if (is.character(current) && length(current) == 1L) list(current = current)
	# A comparison that is not made: a box of `!` rows and a problem, no stop.
	refuse <- function(p) {
		.dw_log_alert("dw_log_compare", sprintf("COMPARE FAILED for %s: %s", label, p$what),
		              c(sprintf("reference: %s", ref_lbl), p$lines,
		                paste("Why:", p$why), paste("Fix:", p$fix)))
		.dw_log_keep("problems", list(kind = "compare_failed", label = label, reference = ref_lbl,
		                              detail = paste(c(p$what, p$lines), collapse = "; ")), run_only)
		invisible(NULL)
	}
	if (is.character(reference) && !file.exists(reference)) {
		.dw_log_alert("dw_log_compare", sprintf("COMPARE SKIPPED for %s: canonical reference not found", label),
		              c(sprintf("reference: %s", reference),
		                "Why: reproducibility cannot be verified without the deposit.",
		                "Fix: confirm the canonical path and the vintage."))
		.dw_log_keep("problems", list(kind = "compare_skipped", label = label, detail = reference), run_only)
		return(invisible(NULL))
	}
	# The output just written, read where it is (not through dw_use(), #111).
	cur_in <- if (is.character(current) && length(current) == 1 && file.exists(current))
		tryCatch(data.table::fread(current, showProgress = FALSE), error = function(e) current)
	else current
	# The reference, read here as dw_compare() would read it, so its keys can
	# be checked; left as a path for dw_compare() when it cannot be read, or
	# when `current` is still a path (dw_compare() then checks the two paths
	# are not one file, #111).
	ref_in <- reference
	if (is.data.frame(cur_in) && is.character(reference) && length(reference) == 1) {
		ref_in <- tryCatch(.dw_expecting(c("FILE_NOT_FOUND", "FORMAT_NOT_SUPPORTED"), .dw_unlisted(dw_use(reference, verbose = v, debug = d))),
		                   error = function(e) reference)
	}
	.dw_dbg("dw_log_compare", "current ", if (is.data.frame(cur_in)) "in memory" else "left to dw_compare()",
	        " | reference ", if (is.data.frame(ref_in)) "in memory" else "left to dw_compare()",
	        " | ", .dw_log_state_txt(), d = d)
	# Only the indicators the run made, when it names them: a run that made
	# some of a sector's indicators must not report the others as removed.
	scope <- NULL
	if (!is.null(indicators)) {
		codes <- if (is.atomic(indicators)) unique(as.character(indicators)) else character(0)
		codes <- codes[!is.na(codes) & nzchar(codes)]
		p <- .dw_log_scope_problem(cur_in, ref_in, codes, indicator_col)
		if (!is.null(p)) return(refuse(p))
		ref_codes <- setdiff(unique(as.character(ref_in[[indicator_col]])), c(NA, ""))
		n_rows <- c(nrow(cur_in), nrow(ref_in))
		cur_in <- cur_in[as.character(cur_in[[indicator_col]]) %in% codes, , drop = FALSE]
		ref_in <- ref_in[as.character(ref_in[[indicator_col]]) %in% codes, , drop = FALSE]
		.dw_dbg("dw_log_compare", sprintf("scope: current %d of %d rows, reference %d of %d rows",
		                                  nrow(cur_in), n_rows[1], nrow(ref_in), n_rows[2]), d = d)
		if (!nrow(cur_in) && !nrow(ref_in)) {
			return(refuse(list(what = "none of the indicators is in either file",
			                   lines = sprintf("indicators (%s): %s", indicator_col, paste(codes, collapse = ", ")),
			                   why = "there are no rows to compare, and an empty comparison would report the run as reproducing the deposit.",
			                   fix = "check the codes and `indicator_col`: pass the codes of the indicators the run made.")))
		}
		scope <- list(indicator_col = indicator_col, indicators = codes, n_indicators = length(codes),
		              n_reference_indicators = length(ref_codes))
		n_in <- sum(codes %in% ref_codes)
		n_out <- length(ref_codes) - n_in
		scope_txt <- paste0(
			sprintf("scope: %d of the %d indicators in the reference (%s)", n_in, length(ref_codes), indicator_col),
			if (n_out) sprintf("; the other %d %s not compared", n_out, if (n_out == 1L) "was" else "were") else "",
			if (length(codes) > n_in) sprintf("; %d more not in the reference", length(codes) - n_in) else "")
	}
	keys <- .dw_compare_keys_problem(cur_in, ref_in, if (missing(by)) NULL else by)
	if (!is.null(keys)) return(refuse(keys))
	cmp_args <- list(current = cur_in, reference = ref_in, by = by,
	                 value_cols = value_cols, numeric_value_cols = numeric_value_cols,
	                 tol = tol, label = label, verbose = v, debug = d)
	report_file <- NULL
	kept <- FALSE
	if (!is.null(report_to)) {
		# The record of the deposit names the producer in the report.
		if (is.data.frame(ref_in) && is.character(reference)) attr(cmp_args$reference, "dw_source") <- reference
		# The base units a pattern names, among the units of the two files.
		if (!is.null(base_units_pattern) && is.data.frame(cur_in) && is.data.frame(ref_in)) {
			units <- unique(trimws(c(as.character(cur_in[[unit_col]]), as.character(ref_in[[unit_col]]))))
			base_units <- units[!is.na(units) & grepl(base_units_pattern, units)]
		}
		cmp_args <- c(cmp_args, list(report = TRUE, write_report_to = report_to, unit_col = unit_col,
		                             base_units = base_units, group_col = group_col,
		                             level_names = level_names, max_lines = max_lines, refresh = refresh))
		report_file <- file.path(report_to, paste0(label, "_compare.md"))
		kept <- !refresh && file.exists(report_file)
	}
	report_txt <- if (!is.null(report_file)) {
		sprintf("report: %s%s", report_file, if (kept) " (of an earlier run, kept: `refresh` is FALSE)" else "")
	}
	res <- tryCatch(
		do.call(dw_compare, cmp_args),
		error = function(e) {
			.dw_log_alert("dw_log_compare", sprintf("COMPARE FAILED for %s: dw_compare() errored", label),
			              c(sprintf("reference: %s", ref_lbl),
			                sprintf("error: %s", conditionMessage(e)),
			                "Why: reproducibility cannot be verified; a key or schema mismatch, or a file that cannot be read, is the usual cause.",
			                "Fix: read the error; check that both files can be read and hold the `by` columns."))
			.dw_log_keep("problems", list(kind = "compare_failed", label = label, reference = ref_lbl,
			                              detail = conditionMessage(e)), run_only)
			NULL
		})
	if (is.null(res)) return(invisible(NULL))
	q <- function(x) paste(sprintf('"%s"', x), collapse = ", ")
	cur_txt <- if (is.character(current)) sprintf('"%s"', current) else "<data>"
	ref_txt <- if (is.character(reference)) reference else "<data frame>"
	ref_code <- if (is.character(reference)) sprintf('"%s"', reference) else "<data>"
	if (!is.null(scope)) {
		# The call that gives the same result reads the rows of the indicators.
		col_txt <- if (identical(make.names(indicator_col), indicator_col)) indicator_col else sprintf("`%s`", indicator_col)
		pick <- function(x) sprintf("subset(%s, %s %%in%% c(%s))", x, col_txt, q(scope$indicators))
		cur_txt <- pick(if (is.character(current)) sprintf('data.table::fread("%s")', current) else "<data>")
		ref_code <- pick(if (is.character(reference)) sprintf('dw_use("%s")', reference) else "<data>")
	}
	call_txt <- sprintf('dw_compare(current = %s, reference = %s, by = c(%s)%s%s, tol = %s)',
	                    cur_txt, ref_code, q(by),
	                    if (length(numeric_value_cols)) paste0(", numeric_value_cols = c(", q(numeric_value_cols), ")") else "",
	                    if (length(value_cols)) paste0(", value_cols = c(", q(value_cols), ")") else "",
	                    format(tol))
	s <- res$summary
	n_diff <- s$added + s$removed + s$changed
	rec <- list(label = label, reference = reference, call = call_txt, summary = s)
	if (!is.null(scope)) rec$scope <- scope
	if (!is.null(report_file)) rec$report <- report_file
	.dw_log_keep("comparisons", rec, run_only)
	if (v) {
		.dw_log_lines("dw_log_compare", c(
			sprintf("Compared %s against: %s", label, ref_txt),
			if (!is.null(scope)) paste0("  ", scope_txt),
			sprintf("  dw_compare code: %s", call_txt),
			sprintf("  result: added=%d removed=%d changed=%d (reference=%d rows, current=%d rows)",
			        s$added, s$removed, s$changed, s$reference_rows, s$current_rows),
			if (!is.null(report_file)) paste0("  ", report_txt)))
	}
	if (n_diff > 0) {
		ref_short <- if (is.character(reference)) basename(reference) else "the supplied data frame"
		.dw_log_alert("dw_log_compare", sprintf("REPRODUCIBILITY ALERT: %s DIFFERS from the canonical reference", label),
		              c(sprintf("%d added / %d removed / %d changed   (reference = %d rows, current = %d rows, tol = %s)",
		                        s$added, s$removed, s$changed, s$reference_rows, s$current_rows, format(tol)),
		                if (!is.null(scope)) scope_txt,
		                sprintf("reference: %s", ref_short),
		                report_txt,
		                "Why: the code or the input vintage may have moved since the deposit.",
		                if (!is.null(report_file) && !kept) "Fix: read the report, which lists the units that differ; take the differences to the sector lead."
		                else "Fix: investigate before relying on this output; take the differences to the sector lead."))
		.dw_warn("COMPARE_LOG_DIFFERS", "dw_log_compare",
			message = sprintf("%s DIFFERS from %s: %d added / %d removed / %d changed (tol=%s).",
				label, if (is.character(reference)) basename(reference) else "the reference",
				s$added, s$removed, s$changed, format(tol)),
			why = "the code or the input vintage may have moved since the deposit.",
			fix = "investigate before relying on this output; take the differences to the sector lead.")
		# Where the differences are, by key and column; never fatal.
		prof <- tryCatch(dw_profile_diff(res, by, numeric_value_cols)$text, error = function(e) character(0))
		if (v && length(prof)) .dw_log_say(c("  --- diff profile (where the differences are) ---", prof))
	} else if (v) {
		.dw_log_say(sprintf("  reproducibility: %s is IDENTICAL to the reference (no differences at tol=%s)",
		                    label, format(tol)))
	}
	invisible(res)
}
