# =============================================================================
# dw_run -- one function for every level of a repository's pipeline
# =============================================================================
#
# dw_run() runs any part of a repository's pipeline from its run plan,
# run_plan.yml: the whole of it, one sector, one domain of a sector, some
# indicators or one indicator, the same way at every level, in RStudio or
# unattended. It can also read what was deposited instead of running
# (action = "load"), and list what a call would run (action = "plan"). It is
# the function that will replace the project conductor's run_r() lines and
# DW-Production's `make run-sector` target (#462; DW-Production #447 is the
# list of requirements it answers, plan section 3.14).
#
# The plan says what each node (a sector, or a domain of one) runs, in five
# parts: setup, steps, indicators (one script per indicator), finish and
# compare. dw_run() checks the plan, the selection and the checkout before
# anything runs; runs the steps with source() in the global environment, as
# the project conductor does; logs every per-indicator output and every
# output of a `compare:` block itself, through dw_log_output() and
# dw_log_compare() (dw_log.R), whose records it reads per node from the run
# state; and gives a verdict per node and for the run: errors, differs,
# unverified or clean. A node that logged no output, or logged an output it
# did not compare, is unverified, never clean.
#
# The run's own state lives in .dw_run_ctx, an environment created only if
# it is absent, so it survives this file being sourced again mid-run (as
# dw_log.R's .dw_run_state does; DW-Production's step scripts source the
# project profile, and with it the vendored toolkit, again). Whatever way a
# run ends, an on.exit() clears the selection, closes the log and puts back
# the log_message() that was bound before the run (or removes the run's), so
# a later source() of a step never inherits a selection.
#
# The indicator register (dw_indicator_register.R) sits next to the plan:
# register/ in the plan's folder, or in its _system/. When it is there, dw_run() reads it with
# the plan before anything runs and raises its findings, by kind, with the
# plan-against-register rules (plan_register): each kind warns, unless the
# schema's `enforcement:` sets it to error, or strict = TRUE makes every kind
# an error for one call; then the run stops at the start. An export counts
# the warnings by kind beside its verdict, which they do not change. The
# register also says which node makes a code that shared steps make, so
# dw_run(indicator = "<code>") needs no sector. A plan with no register
# beside it runs on the plan alone.
#
# Not here yet (#462): action = "check" and the findings only it, or the end
# of an export, can make (deposit, after_export, script_scan; PR 5).
# R and Stata (`dw_run.ado`) for now; Python follows.

# ============================================================================
# The run's context
# ============================================================================

# One environment a session, created only if it is absent (see the header,
# and the guard on .dw_run_state in dw_log.R). While a run is on it holds
# the selection of the node that is running, the log connection, the steps
# done so far and the nesting depth; between runs only `scope_seen`, the
# DW_SCOPE_* values dw_run_scope() has announced.
if (!exists(".dw_run_ctx", inherits = FALSE)) .dw_run_ctx <- new.env(parent = emptyenv())

# The console icons, as escapes: R package code stays ASCII. They mean what
# "Reading the console" in the handbook says they mean.
.dw_run_icons <- c(start = "\U0001f680", run = "\u25b6\ufe0f", ok = "\u2705", err = "\u274c",
                   warn = "\u26a0\ufe0f", clean = "\U0001f3af", info = "\u2139\ufe0f",
                   fix = "\U0001f449", json = "\U0001f4dd", log = "\U0001f4c4")

# What a plan's parts may hold.
.dw_run_node_keys <- c("setup", "steps", "indicators", "finish", "compare", "selects")
.dw_run_rep_keys <- c("unit_col", "base_units", "base_units_pattern", "group_col", "level_names", "max_lines", "refresh")
.dw_run_ind_keys <- c("code", "script", "output", "needs", "reference", "by",
                      "numeric_value_cols", "value_cols", "tol", "indicator_col", "report", .dw_run_rep_keys)
.dw_run_cmp_keys <- c("output", "reference", "by", "numeric_value_cols", "value_cols", "tol",
                      "label", "indicator_col", "report", .dw_run_rep_keys)

#' Stop in the toolkit's envelope
#'
#' @param what The first line: what happened.
#' @param lines Detail lines, indented under it.
#' @param why,fix The Why and Fix lines.
#' @param fn The function the message is for.
#' @return Nothing: it stops.
#' @keywords internal
#' @noRd
.dw_run_stop <- function(what, lines = character(0), why, fix, fn = "dw_run") {
	stop(.dw_run_envelope(fn, what, lines, why, fix), call. = FALSE)
}
.dw_run_envelope <- function(fn, what, lines, why, fix) {
	paste0("[cso_toolkit.", fn, "] ", what,
	       paste0("\n  ", lines, collapse = "")[length(lines) > 0],
	       "\n  Why: ", why, "\n  Fix: ", fix)
}

#' Is a path absolute (a drive, a root, a share or the home folder)?
#' @keywords internal
#' @noRd
.dw_run_is_abs <- function(p) grepl("^([A-Za-z]:|/|\\\\|~)", p)

#' Does a path go up a folder (a `..` segment)?
#'
#' An output that does is written outside the working-data root, and its
#' first folder names the records folder and the store's copy of the
#' manifest, so the plan refuses it (#581).
#' @keywords internal
#' @noRd
.dw_run_goes_up <- function(p) any(strsplit(gsub("\\\\", "/", p), "/", fixed = TRUE)[[1]] == "..")

#' Is a name one folder name: no slash or backslash, and not `.` or `..`?
#'
#' A sector's name names its folder of records, and a label names a report
#' file (#581).
#' @keywords internal
#' @noRd
.dw_run_one_name <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x) &&
	!grepl("[/\\\\]", x) && !x %in% c(".", "..")

#' Quote names for a message: `"a"`, `"b"`
#' @keywords internal
#' @noRd
.dw_run_q <- function(x) paste(sprintf('"%s"', x), collapse = ", ")

#' A name made safe for a file name, as DW-Production's profile makes it
#' @keywords internal
#' @noRd
.dw_run_safe_name <- function(s) {
	s <- gsub("[^A-Za-z0-9._-]+", "-", s)
	s <- gsub("^-+|-+$", "", s)
	if (nzchar(s)) s else "unknown"
}

#' Who runs it: the identity when one is set (#261), else the profile's
#' `USERNAME`, else the login
#' @keywords internal
#' @noRd
.dw_run_user <- function() {
	id <- .dw_identity()
	if (nzchar(id)) return(id)
	user <- .dw_run_global_str("USERNAME")
	if (is.na(user)) .dw_login() else user
}

#' One global, read only when it is one non-empty string
#' @keywords internal
#' @noRd
.dw_run_global_str <- function(name) {
	x <- .try_get(name)
	if (is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)) x else NA_character_
}

# ============================================================================
# Lines: the console and the run log
# ============================================================================

#' Print a run line, with its time, and write it to the run log
#'
#' Lines go to the console with [message()] and, while a run's log is open,
#' to the log file. With `verbose = FALSE` the console gets only the lines
#' marked `always` (errors and the verdict); the log gets every line.
#'
#' @param msg The line, without its time.
#' @param always Print it to the console whatever `verbose` says.
#' @param console `FALSE`: the log only (the call stack of an error).
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_run_say <- function(msg, always = FALSE, console = TRUE) {
	ctx <- .dw_run_ctx
	line <- paste0("[", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "] ", msg)
	con <- ctx$log_con
	if (!is.null(con)) tryCatch({ writeLines(line, con); flush(con) }, error = function(e) NULL)
	if (console && (always || !isTRUE(ctx$quiet))) message(line)
	invisible(NULL)
}

#' The `log_message()` a run binds while it is on
#'
#' Scripts that call `log_message()`, and [dw_log_output()] and
#' [dw_log_compare()], then write into the run log.
#'
#' @param msg The line.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_run_log_message <- function(msg) .dw_run_say(msg)

# ============================================================================
# Arguments, the profile and the checkout
# ============================================================================

#' A selection argument: `NULL`, or one or more names
#' @keywords internal
#' @noRd
.dw_run_arg_names <- function(x, name) {
	if (is.null(x)) return(NULL)
	if (!is.character(x) || !length(x) || anyNA(x) || !all(nzchar(trimws(x)))) {
		.dw_run_stop(sprintf("`%s` must be NULL or one or more names, as text.", name),
		             why = "the selection names the sectors, domains or indicator codes the plan lists.",
		             fix = sprintf("pass, for example, %s = \"%s\", or %s = c(\"%s\", \"%s\"); leave it out for everything.",
		                           name, if (name == "indicator") "<code>" else "<name>", name,
		                           if (name == "indicator") "<code 1>" else "<name 1>",
		                           if (name == "indicator") "<code 2>" else "<name 2>"))
	}
	unique(trimws(x))
}

#' `action`, `on_error`, `log_file`, `quit_on_failure` and `strict`, checked
#' @keywords internal
#' @noRd
.dw_run_args <- function(action, on_error, log_file, quit_on_failure, strict = FALSE) {
	if (identical(action, c("export", "load", "plan"))) action <- "export"
	if (identical(action, "check")) {
		.dw_run_stop("action = \"check\" is not available yet.",
		             why = "the check of scripts, deposit, plan and register is a later step of #462.",
		             fix = "use action = \"plan\" to check the plan and list what would run.")
	}
	if (!is.character(action) || length(action) != 1L || !(action %in% c("export", "load", "plan"))) {
		.dw_run_stop("`action` must be \"export\", \"load\" or \"plan\".",
		             why = "export runs the selection, load reads what was deposited, plan lists what would run.",
		             fix = "pass one of the three, or leave `action` out to run (export).")
	}
	if (!is.character(on_error) || length(on_error) != 1L || !(on_error %in% c("stop", "continue"))) {
		.dw_run_stop("`on_error` must be \"stop\" or \"continue\".",
		             why = "a failed step either stops the run, with the error raised again, or ends its node and the run goes on.",
		             fix = "pass on_error = \"stop\" (the default in RStudio) or \"continue\" (the default unattended).")
	}
	if (!is.null(log_file) && !isFALSE(log_file) &&
	    (!is.character(log_file) || length(log_file) != 1L || is.na(log_file) || !nzchar(log_file))) {
		.dw_run_stop("`log_file` must be NULL, FALSE or one file path.",
		             why = "NULL names the log after the branch and the user, a path names it, FALSE writes no log.",
		             fix = "pass one of the three.")
	}
	if (!is.logical(quit_on_failure) || length(quit_on_failure) != 1L || is.na(quit_on_failure)) {
		.dw_run_stop("`quit_on_failure` must be TRUE or FALSE.",
		             why = "it says whether an unattended run that fails ends R with exit status 1.",
		             fix = "pass TRUE or FALSE, or leave it out (TRUE when R is not interactive).")
	}
	if (!is.logical(strict) || length(strict) != 1L || is.na(strict)) {
		.dw_run_stop("`strict` must be TRUE or FALSE.",
		             why = "with TRUE, every finding of the indicator register stops the run before it starts, for this call only.",
		             fix = "pass strict = TRUE or strict = FALSE, or leave it out (FALSE: the findings warn, unless the schema's `enforcement:` makes a kind stop).")
	}
	action
}

#' The repository root the project profile set, or a stop
#' @keywords internal
#' @noRd
.dw_run_root <- function() {
	root <- .dw_run_global_str("projectFolder")
	if (is.na(root)) {
		.dw_run_stop("The project profile is not loaded: `projectFolder` is not set, so nothing was run.",
		             why = "dw_run() finds the plan, the steps and the run log from the repository root that the project profile sets.",
		             fix = "source the project profile (source(\"profile_<repo>.R\")) from the repository root, then call dw_run() again.")
	}
	if (!dir.exists(root)) {
		.dw_run_stop(sprintf("`projectFolder` is not a folder: %s", root),
		             why = "dw_run() finds the plan, the steps and the run log from the repository root that the project profile sets.",
		             fix = "source the project profile again from the repository root, or set projectFolder to the repository's folder.")
	}
	normalizePath(root, winslash = "/")
}

#' The project's folder for run records: the profile's `dw_records_dir`
#'
#' `NULL` when the profile does not set it. A value that is not one folder
#' name stops the call, so a mistyped setting cannot send the records to the
#' default place unnoticed. A relative path is taken from the root.
#' @keywords internal
#' @noRd
.dw_run_records_dir <- function(root) {
	# Not .try_get(): it cannot tell a setting that is missing from one that is NA.
	if (!exists("dw_records_dir", envir = .GlobalEnv)) return(NULL)
	x <- get("dw_records_dir", envir = .GlobalEnv)
	if (!is.character(x) || length(x) != 1L || is.na(x) || !nzchar(trimws(x))) {
		.dw_run_stop("`dw_records_dir` in the project profile must be one folder name; nothing was run.",
		             why = "it names the folder that keeps the records of the runs, one sub-folder per sector.",
		             fix = "set it to one path, such as dw_records_dir <- \"records\", or remove it to use logs/ in the repository root.")
	}
	x <- trimws(x)
	if (.dw_run_is_abs(x)) x else file.path(root, x)
}

#' The folder of a run under the project's records folder
#'
#' `<records>/<sector>/runs/<run>` for a run of one sector,
#' `<records>/_all/runs/<run>` for a run of more than one. `<run>` is the
#' time the run began (UTC), the mode and the user:
#' `20261226T152937Z_reviewer_alice`. A name that exists already (two runs
#' begun in the same second) gets `_2`, `_3`, ..., so no run writes into
#' the folder of another.
#' @param nodes The names of the selected nodes (`sector` or
#'   `sector/domain`).
#' @param mode,user The session's mode (`"local"` when it has none) and user.
#' @param now The time the run began.
#' @keywords internal
#' @noRd
.dw_run_folder <- function(records_dir, nodes, mode, user, now = Sys.time()) {
	sectors <- unique(sub("/.*$", "", nodes))
	folder <- if (length(sectors) == 1L) .dw_run_safe_name(sectors) else "_all"
	stem <- sprintf("%s_%s_%s", format(now, "%Y%m%dT%H%M%SZ", tz = "UTC"),
	                .dw_run_safe_name(mode), .dw_run_safe_name(user))
	f <- file.path(records_dir, folder, "runs", stem)
	k <- 1L
	while (file.exists(f)) {
		k <- k + 1L
		f <- file.path(records_dir, folder, "runs", sprintf("%s_%d", stem, k))
	}
	f
}

#' The folders of the working data a run's nodes write to
#'
#' Records are kept by folder of the working data (`manifest.yml`,
#' `review.yml`), and a sector may write into a folder of another name.
#' So: each node's sector, and the first folder of every output the plan
#' lists for the nodes (per indicator and `compare:`). An output at the
#' root of the working data counts as `_root`, as in a review file.
#' @param nodes The plan's nodes that the run selected.
#' @return Character, in byte order.
#' @keywords internal
#' @noRd
.dw_run_data_folders <- function(nodes) {
	outs <- unlist(lapply(nodes, function(n) c(vapply(n$indicators, `[[`, "", "output"),
	                                           vapply(n$compare, `[[`, "", "output"))), use.names = FALSE)
	outs <- sub("^\\./", "", gsub("\\\\", "/", as.character(outs)))
	first <- ifelse(grepl("/", outs, fixed = TRUE), sub("/.*$", "", outs), "_root")
	sort(unique(c(vapply(nodes, function(n) n$sector, ""), first)), method = "radix")
}

#' The files of a run's folder, each with its SHA-256
#' @keywords internal
#' @noRd
.dw_run_folder_files <- function(dir) {
	f <- setdiff(sort(list.files(dir, recursive = TRUE, all.files = TRUE, no.. = TRUE), method = "radix"), "run.json")
	lapply(f, function(p) list(file = p, sha256 = tryCatch(tolower(.dw_sha256_file(file.path(dir, p))),
	                                                         error = function(e) NA_character_)))
}

#' Say which files a run fetched and read, with their dates (#603)
#' @param dir The run's folder.
#' @keywords internal
#' @noRd
.dw_run_say_files <- function(dir) {
	s <- function(x) if (is.null(x) || is.na(x)) "" else as.character(x)
	by <- function(x) if (nzchar(s(x))) paste0(", by ", x) else ""
	say <- function(what, lines) {
		lines <- unique(sort(lines, method = "radix"))
		if (!length(lines)) return(invisible())
		.dw_run_say(sprintf("%s: %d", what, length(lines)))
		for (l in lines) .dw_run_say(paste0("   ", l))
	}
	say("Files fetched, or read from a frozen copy", vapply(.dw_run_lines(dir, "fetches.jsonl"), function(f) sprintf("%s: %s%s (%s, %s)",
		if (nzchar(s(f$api))) paste(s(f$api), s(f$fetch_key), sep = "/") else s(f$file),
		if (nzchar(s(f$fetched_at))) sprintf("fetched at %s, %s days old", s(f$fetched_at), s(f$age_days)) else "fetch time not known",
		by(f$fetched_by), s(f[["function"]]), s(f$status)), ""))
	say("Files read with dw_use", vapply(.dw_run_lines(dir, "inputs.jsonl"), function(f) sprintf("%s: SHA-256 %s, %s", s(f$file), substr(s(f$sha256), 1L, 12L),
		if (nzchar(s(f$saved_at))) paste0("saved at ", f$saved_at, by(f$saved_by))
		else if (nzchar(s(f$fetched_at))) paste0("fetched at ", f$fetched_at, by(f$saved_by))
		else "with no record of when it was saved"), ""))
}

#' Close a run's folder: the current records, `run.json`, and the copies
#'
#' Called once the log is closed. Copies the `manifest.yml` and
#' `review.yml` of each folder of the working data the run writes to, and
#' the producer's and the reviewer's report with `produced.yml` and `reads.yml`, as
#' they are now, into `records/<folder>/` in the run's folder, writes
#' `run.json` (who, when, the commit, the verdict, the steps, and the
#' folder's files with their SHA-256), and then copies the folder to the
#' shared stores (see [.dw_run_records_mirror()]). Never stops: the run is
#' over, and a record that fails is a warning.
#' @param rec What the run knows: `records_dir`, `dir`, `started`, `call`,
#'   `nodes`, `folders` (see [.dw_run_data_folders()]), `mode`, `user`,
#'   `branch`, `commit`, and, for a run that finished, `verdict`,
#'   `node_verdicts` and `steps`.
#' @keywords internal
#' @noRd
.dw_run_records_finish <- function(rec, v = TRUE) {
	tryCatch({
		dir <- rec$dir
		for (folder in rec$folders) {
			for (f in c("manifest.yml", "review.yml", "reads.yml", "produced.yml", "report_producer.md", "report_reviewer.md")) {
				from <- file.path(rec$records_dir, folder, f)
				if (!file.exists(from)) next
				dir.create(file.path(dir, "records", folder), recursive = TRUE, showWarnings = FALSE)
				file.copy(from, file.path(dir, "records", folder, f), overwrite = TRUE)
			}
		}
		rows <- function(df, cols) {
			if (!is.data.frame(df) || !nrow(df)) return(list())
			lapply(seq_len(nrow(df)), function(i) as.list(df[i, intersect(cols, names(df)), drop = FALSE]))
		}
		out <- list(format = "dw_run.record/1", run = basename(dir), started = .dw_iso(rec$started), finished = .dw_now_iso(),
		            call = rec$call, nodes = as.list(rec$nodes), folders = as.list(rec$folders),
		            mode = rec$mode, user = rec$user,
		            branch = rec$branch, commit = rec$commit, toolkit = dw_toolkit_version(),
		            verdict = if (is.null(rec$verdict)) "STOPPED" else rec$verdict,
		            node_verdicts = rows(rec$node_verdicts, names(rec$node_verdicts)),
		            steps = rows(rec$steps, c("order", "node", "kind", "step", "status", "duration_s")),
		            inputs = .dw_run_lines(dir, "inputs.jsonl"),
		            fetches = .dw_run_lines(dir, "fetches.jsonl"),
		            files = .dw_run_folder_files(dir))
		.require("jsonlite")
		con <- file(file.path(dir, "run.json"), open = "wb")
		writeLines(enc2utf8(jsonlite::toJSON(out, auto_unbox = TRUE, null = "null", na = "null", pretty = TRUE, digits = NA)),
		           con, sep = "\n", useBytes = TRUE)
		close(con)
		.dw_msg("dw_run", "Run record: ", dir, v = v)
		.dw_run_records_mirror(rec$records_dir, dir, producer = identical(rec$mode, "producer"), v = v,
		                       folders = rec$folders)
	}, error = function(e) {
		.dw_warn("RUN_RECORD_INCOMPLETE", "dw_run",
			sprintf("The record of this run could not be completed: %s", conditionMessage(e)),
			why = sprintf("a file could not be written in the run's folder, %s, or copied to the shared stores. The run itself is not affected.", rec$dir),
			fix = "check that you can write there; the next run writes its own record.")
	})
	invisible(NULL)
}

#' Where the records folder is in the shared stores
#'
#' The records folder under the repository root has the same place under
#' each shared root the profile gives: `teamsFolderCanonical`, and `dwZDrive`
#' when `dw_z_available` is `TRUE`. None when the profile sets
#' `dw_records_mirror <- FALSE`, when the records folder is not under the
#' root, or when a shared root is the root itself.
#' @return Named character vector (`teams`, `z`) of folders; may be empty.
#' @keywords internal
#' @noRd
.dw_run_records_mirrors <- function(records_dir, root) {
	if (isFALSE(.try_get("dw_records_mirror"))) return(character(0))
	rel <- .dw_rel_under(records_dir, root)
	if (is.na(rel) || !nzchar(rel)) return(character(0))
	roots <- c(teams = .dw_run_global_str("teamsFolderCanonical"),
	           z = if (isTRUE(.try_get("dw_z_available"))) .dw_run_global_str("dwZDrive") else NA_character_)
	roots <- roots[!is.na(roots)]
	roots <- roots[vapply(roots, function(r) !identical(.dw_rel_under(r, root), ""), logical(1))]
	if (!length(roots)) return(character(0))
	stats::setNames(file.path(roots, rel), names(roots))
}

#' Rename a file or a folder (a seam, so the tests can stand for another
#' run that copies the same folder meanwhile)
#' @keywords internal
#' @noRd
.dw_run_rename <- function(from, to) file.rename(from, to)

#' Is a run finished: does its `run.json` parse, with the time it finished?
#'
#' A `run.json` cut short by a crash does not, so that run is not copied
#' to the stores, where it would stay for good (#581).
#' @param f The path of the run's `run.json`.
#' @keywords internal
#' @noRd
.dw_run_record_done <- function(f) {
	if (!file.exists(f)) return(FALSE)
	x <- tryCatch(jsonlite::fromJSON(f, simplifyVector = FALSE), error = function(e) NULL)
	is.list(x) && is.character(x$finished) && length(x$finished) == 1L && nzchar(x$finished)
}

#' Copy the folders of finished runs to the shared stores
#'
#' Add-only: a run's folder is copied to a shared store that does not have
#' it, and never into one that does, so nothing there is replaced. Every
#' finished producer run of the same sector that a store lacks is copied, not only
#' this one, so a store that could not be reached is brought up to date by
#' the next run that reaches it. A producer's run also copies the
#' `manifest.yml` of each folder of the working data it writes to
#' (`folders`), which describes the deposit it wrote, in place of the
#' store's copy: under another name first, then renamed, so the store never
#' holds half a manifest.
#' A reviewer's run copies nothing, as `dw_save()` writes nothing to the
#' stores in reviewer mode. A copy that fails is said and does not
#' stop anything.
#' @keywords internal
#' @noRd
.dw_run_records_mirror <- function(records_dir, dir, producer, v = TRUE, folders = character(0)) {
	# A reviewer's run copies nothing to the stores, and a producer's run none
	# of a reviewer's runs: dw_save() keeps a reviewer's writes out of the
	# stores too (decided in the review of #575).
	if (!isTRUE(producer)) return(invisible(0L))
	root <- .dw_run_ctx$root
	if (is.null(root)) root <- .dw_run_root()
	mirrors <- .dw_run_records_mirrors(records_dir, root)
	sector <- basename(dirname(dirname(dir)))
	local_runs <- file.path(records_dir, sector, "runs")
	done <- Filter(function(r) grepl("^[0-9]{8}T[0-9]{6}Z_producer_", r) &&
	                 .dw_run_record_done(file.path(local_runs, r, "run.json")), list.files(local_runs))
	for (m in names(mirrors)) {
		dest <- file.path(mirrors[[m]], sector, "runs")
		res <- tryCatch({
			if (!dir.exists(dest) && !dir.create(dest, recursive = TRUE, showWarnings = FALSE)) stop("the folder could not be made")
			n <- 0L
			for (r in setdiff(done, list.files(dest))) {
				# Under another name first, so a copy that stops half way is not
				# taken for a run's folder.
				tmp <- file.path(dest, paste0(".", r, ".copying"))
				unlink(tmp, recursive = TRUE)
				dir.create(tmp)
				files <- list.files(file.path(local_runs, r), recursive = TRUE, all.files = TRUE, no.. = TRUE)
				for (f in files) {
					dir.create(dirname(file.path(tmp, f)), recursive = TRUE, showWarnings = FALSE)
					if (!file.copy(file.path(local_runs, r, f), file.path(tmp, f))) {
						unlink(tmp, recursive = TRUE)
						stop("could not copy ", f)
					}
				}
				if (!.dw_run_rename(tmp, file.path(dest, r))) {
					unlink(tmp, recursive = TRUE)
					# Another run copied it meanwhile: the store has it.
					if (dir.exists(file.path(dest, r))) next
					stop("could not name the copy of ", r)
				}
				n <- n + 1L
			}
			if (producer) for (folder in folders) {
				from <- file.path(records_dir, folder, "manifest.yml")
				if (!file.exists(from)) next
				dir.create(file.path(mirrors[[m]], folder), recursive = TRUE, showWarnings = FALSE)
				to <- file.path(mirrors[[m]], folder, "manifest.yml")
				part <- tempfile(".manifest.", tmpdir = dirname(to), fileext = ".copying")
				if (!file.copy(from, part) || !.dw_run_rename(part, to)) {
					unlink(part)
					stop("could not copy the manifest of ", folder)
				}
			}
			n
		}, error = function(e) e)
		if (inherits(res, "error")) {
			.dw_msg("dw_run", "Run record NOT copied to ", m, " (", dest, "): ", conditionMessage(res),
			        ". The next run that reaches it copies it.", v = TRUE)
		} else if (res > 0L) {
			.dw_msg("dw_run", "Run record copied to ", m, ": ", dest, if (res > 1L) sprintf(" (%d runs)", res) else "", v = v)
		}
	}
	invisible(NULL)
}

#' The plan file: the argument, else the profile's `dw_run_plan`, else
#' `<projectFolder>/run_plan.yml`; a relative path is taken from the root
#' @keywords internal
#' @noRd
.dw_run_plan_file <- function(plan, root) {
	if (!is.null(plan) && (!is.character(plan) || length(plan) != 1L || is.na(plan) || !nzchar(plan))) {
		.dw_run_stop("`plan` must be NULL or one file path.",
		             why = "it names the run plan; NULL takes the project profile's dw_run_plan, else run_plan.yml in the repository root.",
		             fix = "pass the path of run_plan.yml, or leave `plan` out.")
	}
	from <- if (!is.null(plan)) "the `plan` argument" else "the project profile's dw_run_plan"
	if (is.null(plan)) plan <- .dw_run_global_str("dw_run_plan")
	if (is.na(plan)) { plan <- "run_plan.yml"; from <- "the default, run_plan.yml in the repository root" }
	path <- if (.dw_run_is_abs(plan)) plan else file.path(root, plan)
	if (!file.exists(path)) {
		.dw_run_stop(sprintf("The run plan is not there: %s", path),
		             lines = sprintf("from %s", from),
		             why = "dw_run() runs what the plan lists, and nothing without one.",
		             fix = "pass `plan`, set dw_run_plan in the project profile, or start one from the toolkit's templates/metadata/run_plan.yml.")
	}
	normalizePath(path, winslash = "/")
}

#' Has the checkout moved since the project profile was sourced?
#'
#' Compares the profile's `repoBranch` and `repoCommit` with the checkout
#' now (`.dw_git_info()`). A short commit matches the full one it starts
#' with; a detached checkout matches the profile's `"HEAD"` or
#' `"detached-<sha>"`.
#'
#' @param root The repository root.
#' @return A list: `status` (`"same"`, or `"skipped"` with a `note`), and
#'   `branch`, the branch now (`NA` when git did not answer). Stops when the
#'   checkout moved.
#' @keywords internal
#' @noRd
.dw_run_checkout <- function(root) {
	pb <- .dw_run_global_str("repoBranch")
	pc <- .dw_run_global_str("repoCommit")
	if (is.na(pb) && is.na(pc)) {
		return(list(status = "skipped", branch = NA_character_,
		            note = "the project profile sets neither repoBranch nor repoCommit, so the check that the checkout has not moved was skipped."))
	}
	now <- .dw_git_info(file.path(root, ".git"))
	if (is.na(now$branch) && is.na(now$commit)) {
		return(list(status = "skipped", branch = NA_character_,
		            note = "git did not answer in the repository root, so the check that the checkout has not moved was skipped."))
	}
	moved <- character(0)
	if (!is.na(pb) && !is.na(now$branch)) {
		same <- if (identical(now$branch, "HEAD")) pb == "HEAD" || startsWith(pb, "detached") else identical(pb, now$branch)
		if (!same) moved <- "branch"
	}
	if (!is.na(pc) && !is.na(now$commit) && nchar(pc) >= 4L && pc != "unknown") {
		a <- tolower(pc); b <- tolower(now$commit)
		if (!(startsWith(b, a) || startsWith(a, b))) moved <- c(moved, "commit")
	}
	if (length(moved)) {
		.dw_run_stop(sprintf("The checkout moved since the project profile was sourced (its %s), so nothing was run.",
		                     paste(moved, collapse = " and ")),
		             lines = c(sprintf("profile sourced on: %s @ %s", if (is.na(pb)) "?" else pb, if (is.na(pc)) "?" else pc),
		                       sprintf("repository now on:  %s @ %s", now$branch, substr(now$commit, 1L, 7L))),
		             why = "the project profile records the branch and the commit in the run log and in every sidecar, so a run now would label its outputs with the wrong commit.",
		             fix = "source the project profile again (source(\"profile_<repo>.R\")), then call dw_run() again.")
	}
	list(status = "same", branch = now$branch, note = NULL)
}

# ============================================================================
# The plan: reading it, and the rules that stop a run
# ============================================================================

#' Read a YAML file with every scalar kept as text
#'
#' The `yaml` package would read `012` as 12, `1.10` as 1.1, and `yes`,
#' `no`, `y` and `on` (as values and as keys) as `TRUE` or `FALSE`; a code
#' or a node named so would change. `~` stays `NULL`.
#' @keywords internal
#' @noRd
.dw_run_yaml <- function(path) {
	keep <- function(x) x
	types <- c("bool#yes", "bool#no", "int", "int#hex", "int#oct", "int#base60", "float", "float#fix",
	           "float#base60", "float#nan", "float#inf", "float#neginf", "timestamp#iso8601",
	           "timestamp#spaced", "timestamp#ymd")
	yaml::read_yaml(path, handlers = stats::setNames(rep(list(keep), length(types)), types))
}

#' Read the run plan into nodes, and find what is wrong with it
#'
#' @param file The plan file.
#' @param root The repository root.
#' @return A list: `file`, `root`, `code_root` (as written), `code_dir`
#'   (absolute), `sectors` (the sector names, in plan order) and `nodes`
#'   (one per sector and per domain, in plan order: a sector, then its
#'   domains), and `errors`, the plan's problems as lines.
#' @keywords internal
#' @noRd
.dw_run_read_plan <- function(file, root) {
	errs <- character(0)
	err <- function(where, msg) errs <<- c(errs, if (nzchar(where)) paste0(where, ": ", msg) else msg)
	raw <- tryCatch(.dw_run_yaml(file), error = function(e) e)
	if (inherits(raw, "error")) {
		m <- sub("^\\([^)]*\\) ", "", conditionMessage(raw))
		dup <- regmatches(m, regexpr("(?<=Duplicate map key: ')[^']*", m, perl = TRUE))
		if (length(dup)) {
			err("", sprintf("two siblings share the name \"%s\": two sectors, or two domains of one sector, have one name (a sector and a domain of another sector may share one)", dup))
		} else {
			err("", sprintf("the file is not valid YAML: %s", m))
		}
		return(list(file = file, root = root, nodes = list(), sectors = character(0), errors = errs))
	}
	if (!is.list(raw) || is.null(names(raw))) {
		err("", "the file must be a map with `sectors:` (and, optionally, `code_root:`)")
		return(list(file = file, root = root, nodes = list(), sectors = character(0), errors = errs))
	}
	extra <- setdiff(names(raw), c("code_root", "sectors"))
	if (length(extra)) err("", sprintf("unknown top-level key%s %s (a plan has code_root and sectors)",
	                                   if (length(extra) > 1) "s" else "", .dw_run_q(extra)))
	code_root <- raw$code_root
	if (is.null(code_root)) code_root <- "."
	if (!is.character(code_root) || length(code_root) != 1L || !nzchar(code_root)) {
		err("code_root", "must be one folder, relative to the repository root"); code_root <- "."
	} else if (.dw_run_is_abs(code_root)) {
		err("code_root", sprintf("must be relative to the repository root, so the plan can move: %s", code_root))
	}
	code_dir <- if (.dw_run_is_abs(code_root)) code_root else file.path(root, code_root)
	if (!dir.exists(code_dir)) err("code_root", sprintf("the folder does not exist: %s", code_dir))
	secs <- raw$sectors
	if (!is.list(secs) || !length(secs) || is.null(names(secs))) {
		err("sectors", "must be a map of the plan's sectors, such as `gn:` and `cpd:`, each with its parts")
		return(list(file = file, root = root, code_root = code_root, code_dir = code_dir,
		            nodes = list(), sectors = character(0), errors = errs))
	}
	is_map <- function(x) is.null(x) || (is.list(x) && !is.null(names(x)))
	empty <- function(n) !length(c(n$steps, n$indicators, n$finish, n$compare, n$children))
	nodes <- list()
	ord <- character(0)                               # plan order: each sector, then its domains
	for (s in names(secs)) {
		if (!.dw_run_one_name(s)) err(s, "a sector's name must be a folder name, not . or .., and without a slash or a backslash: it names the sector's folder of records")
		x <- secs[[s]]
		n <- .dw_run_read_node(x, s, NULL, err)
		doms <- if (is.list(x) && !is.null(names(x))) x$domains else NULL
		kids <- character(0)
		if (!is.null(doms)) {
			if (!is.list(doms) || is.null(names(doms))) {
				err(s, "`domains` must be a map of the sector's domains, such as `cm:`, each with its parts")
			} else {
				for (dn in names(doms)) {
					m <- .dw_run_read_node(doms[[dn]], s, dn, err)
					if (is_map(doms[[dn]]) && empty(m)) {
						err(m$id, "has nothing to run: give it steps, indicators, a finish or a compare block")
					}
					kids <- c(kids, m$id)
					nodes[[m$id]] <- m
				}
			}
		}
		n$children <- kids
		if (is_map(x) && empty(n)) err(s, "has nothing to run: give it steps, indicators, a finish, a compare block or domains")
		nodes[[s]] <- n
		ord <- c(ord, s, kids)
	}
	nodes <- nodes[ord]
	# A code is made by one script in the whole plan.
	codes <- unlist(lapply(nodes, function(n) vapply(n$indicators, `[[`, "", "code")), use.names = FALSE)
	owner <- unlist(lapply(nodes, function(n) rep(n$id, length(n$indicators))), use.names = FALSE)
	for (cd in unique(codes[duplicated(codes)])) {
		err("", sprintf("the indicator %s is listed in more than one node (%s): a code is made by one per-indicator script",
		                cd, paste(unique(owner[codes == cd]), collapse = ", ")))
	}
	list(file = file, root = root, code_root = code_root, code_dir = code_dir,
	     sectors = names(secs), nodes = nodes, errors = errs)
}

#' Read one node of the plan: a sector, or a domain of one
#'
#' @param x The node as YAML gave it.
#' @param sector,domain The node's sector, and its domain (`NULL` for a
#'   sector).
#' @param err The function that records a problem: `err(where, msg)`.
#' @return The node: `id` (`"gn"`, `"cpd/cm"`), `sector`, `domain`,
#'   `parent`, `setup`, `steps`, `finish` (character), `indicators` (a list
#'   of `code`, `script`, `output`, `needs` and `cmp`), `compare` (a list of
#'   entries) and `selects` (logical).
#' @keywords internal
#' @noRd
.dw_run_read_node <- function(x, sector, domain, err) {
	id <- if (is.null(domain)) sector else paste0(sector, "/", domain)
	n <- list(id = id, sector = sector, domain = domain, parent = if (is.null(domain)) NULL else sector,
	          setup = character(0), steps = character(0), finish = character(0),
	          indicators = list(), compare = list(), selects = FALSE, children = character(0))
	if (is.null(x)) return(n)
	if (!is.list(x) || is.null(names(x))) {
		err(id, "must be a map of its parts: setup, steps, indicators, finish, compare")
		return(n)
	}
	allowed <- c(.dw_run_node_keys, if (is.null(domain)) "domains")
	extra <- setdiff(names(x), allowed)
	if (length(extra)) {
		err(id, sprintf("unknown key%s %s (a %s has %s)", if (length(extra) > 1) "s" else "", .dw_run_q(extra),
		                if (is.null(domain)) "sector" else "domain", paste(allowed, collapse = ", ")))
	}
	files <- function(k) {
		v <- x[[k]]
		if (is.null(v)) return(character(0))
		if (is.list(v) && all(vapply(v, function(e) is.character(e) && length(e) == 1L, logical(1)))) v <- unlist(v)
		if (!is.character(v) || anyNA(v) || !all(nzchar(v))) {
			err(id, sprintf("`%s` must be a list of script paths, relative to code_root", k))
			return(character(0))
		}
		v
	}
	n$setup <- files("setup"); n$steps <- files("steps"); n$finish <- files("finish")
	if (!is.null(x$selects)) {
		if (identical(x$selects, "indicators")) n$selects <- TRUE
		else err(id, "`selects` can only be `indicators`: its steps read dw_run_indicators() and make only the codes asked for")
	}
	# One value of text, or NULL.
	str1 <- function(e, k, where, required = FALSE) {
		v <- e[[k]]
		if (is.null(v)) { if (required) err(where, sprintf("has no `%s`", k)); return(NULL) }
		if (!is.character(v) || length(v) != 1L || !nzchar(v)) { err(where, sprintf("`%s` must be one value", k)); return(NULL) }
		v
	}
	strs <- function(e, k, where) {
		v <- e[[k]]
		if (is.null(v)) return(NULL)
		if (is.list(v)) v <- unlist(v)
		if (!is.character(v) || !length(v) || anyNA(v) || !all(nzchar(v))) { err(where, sprintf("`%s` must be a list of names", k)); return(NULL) }
		v
	}
	# A comparison's settings, from an indicator entry or a compare entry.
	cmp_of <- function(e, where, need_output) {
		out <- if (need_output) str1(e, "output", where, required = TRUE) else NULL
		ref <- str1(e, "reference", where, required = need_output)
		by <- strs(e, "by", where)
		if (!is.null(ref) && is.null(by) && is.null(e$by)) err(where, "has no `by`: the columns that identify a row in both files")
		tol <- e$tol
		if (!is.null(tol)) {
			tol <- suppressWarnings(as.numeric(tol))
			if (length(tol) != 1L || is.na(tol) || tol < 0) { err(where, "`tol` must be one number, 0 or more"); tol <- NULL }
		}
		# The detailed report of the comparison: `report: true`, and its settings.
		# (the plan's values are read as text, so `true` arrives as "true")
		report <- e$report
		if (!is.null(report)) {
			txt <- if (length(report) == 1L && (is.character(report) || is.logical(report))) tolower(as.character(report)) else NA
			if (!(txt %in% c("true", "false"))) err(where, "`report` must be true or false")
			report <- identical(txt, "true")
		}
		report <- isTRUE(report)
		given <- intersect(names(e), .dw_run_rep_keys)
		rs <- list(unit_col = str1(e, "unit_col", where), base_units = strs(e, "base_units", where),
		           base_units_pattern = str1(e, "base_units_pattern", where), group_col = str1(e, "group_col", where),
		           level_names = strs(e, "level_names", where), max_lines = e$max_lines)
		if (!is.null(rs$max_lines)) {
			ml <- suppressWarnings(as.numeric(rs$max_lines))
			if (length(ml) != 1L || is.na(ml) || ml < 1 || ml != floor(ml)) {
				err(where, "`max_lines` must be one whole number, 1 or more")
				ml <- NULL
			}
			rs$max_lines <- ml
		}
		if (!is.null(e$refresh)) {
			txt <- if (length(e$refresh) == 1L && (is.character(e$refresh) || is.logical(e$refresh))) tolower(as.character(e$refresh)) else NA
			if (!(txt %in% c("true", "false"))) err(where, "`refresh` must be true or false")
			rs$refresh <- !identical(txt, "false")
		}
		if (!report && length(given)) {
			err(where, sprintf("has settings of the report (%s) but no `report: true`", paste(given, collapse = ", ")))
		} else if (report && !is.null(ref)) {
			rp <- .dw_log_report_problem("x", by, rs$unit_col, rs$base_units, rs$base_units_pattern, rs$group_col,
			                             if (is.null(rs$level_names)) c("units", "aggregates") else rs$level_names,
			                             if (is.null(rs$max_lines)) 1000 else rs$max_lines)
			if (!is.null(rp)) err(where, paste0("the report: ", rp$what))
		}
		c(list(output = out, reference = ref, by = by,
		       numeric_value_cols = strs(e, "numeric_value_cols", where), value_cols = strs(e, "value_cols", where),
		       tol = tol, label = if (need_output) str1(e, "label", where) else NULL,
		       indicator_col = str1(e, "indicator_col", where), report = report),
		  if (report) rs[!vapply(rs, is.null, logical(1))])
	}
	inds <- x$indicators
	if (!is.null(inds)) {
		if (!is.list(inds) || !is.null(names(inds))) {
			err(id, "`indicators` must be a list of entries, each {code: , script: , output: }")
		} else {
			for (i in seq_along(inds)) {
				e <- inds[[i]]
				where <- sprintf("%s: indicators[%d]", id, i)
				if (!is.list(e) || is.null(names(e))) { err(where, "must be an entry {code: , script: , output: }"); next }
				code <- str1(e, "code", where, required = TRUE)
				if (!is.null(code)) where <- sprintf("%s: indicator %s", id, code)
				extra <- setdiff(names(e), .dw_run_ind_keys)
				if (length(extra)) err(where, sprintf("unknown key%s %s", if (length(extra) > 1) "s" else "", .dw_run_q(extra)))
				script <- str1(e, "script", where, required = TRUE)
				output <- str1(e, "output", where, required = TRUE)
				cmp <- cmp_of(e, where, need_output = FALSE)
				set <- intersect(names(e), c("by", "numeric_value_cols", "value_cols", "tol", "indicator_col",
				                             "report", .dw_run_rep_keys))
				if (is.null(e$reference) && length(set)) {
					err(where, sprintf("has comparison settings (%s) but no `reference`", paste(set, collapse = ", ")))
				}
				if (is.null(code) || is.null(script) || is.null(output)) next
				n$indicators[[length(n$indicators) + 1L]] <- list(
					code = code, script = script, output = output, needs = strs(e, "needs", where),
					cmp = if (is.null(cmp$reference)) NULL else cmp)
			}
		}
	}
	codes <- vapply(n$indicators, `[[`, "", "code")
	for (cd in unique(codes[duplicated(codes)])) err(id, sprintf("the indicator %s is listed twice", cd))
	for (i in seq_along(n$indicators)) {
		e <- n$indicators[[i]]
		for (nd in e$needs) {
			j <- match(nd, codes)
			where <- sprintf("%s: indicator %s", id, e$code)
			if (identical(nd, e$code)) err(where, "needs itself")
			else if (is.na(j)) err(where, sprintf("needs %s, which is not an indicator of %s (`needs` names codes of the same node)", nd, id))
			else if (j > i) err(where, sprintf("needs %s, which comes later in the list: list it earlier (the list order is the run order)", nd))
		}
	}
	cmps <- x$compare
	if (!is.null(cmps)) {
		if (!is.list(cmps) || !is.null(names(cmps))) {
			err(id, "`compare` must be a list of entries, each {output: , reference: , by: }")
		} else {
			for (i in seq_along(cmps)) {
				e <- cmps[[i]]
				where <- sprintf("%s: compare[%d]", id, i)
				if (!is.list(e) || is.null(names(e))) { err(where, "must be an entry {output: , reference: , by: }"); next }
				extra <- setdiff(names(e), .dw_run_cmp_keys)
				if (length(extra)) err(where, sprintf("unknown key%s %s", if (length(extra) > 1) "s" else "", .dw_run_q(extra)))
				cm <- cmp_of(e, where, need_output = TRUE)
				if (!is.null(cm$output) && !is.null(cm$reference) && !is.null(cm$by)) n$compare[[length(n$compare) + 1L]] <- cm
			}
		}
	}
	n
}

#' The rules about files: every step and script exists and is `.R`
#'
#' Outputs are relative to the working-data root, steps to `code_root`.
#'
#' @param p The plan, from `.dw_run_read_plan()`.
#' @return The problems, as lines.
#' @keywords internal
#' @noRd
.dw_run_check_files <- function(p) {
	errs <- character(0)
	chk <- function(where, f) {
		if (.dw_run_is_abs(f)) { errs <<- c(errs, sprintf("%s: %s: must be relative to code_root (%s)", where, f, p$code_root)); return() }
		ext <- tolower(tools::file_ext(f))
		if (ext == "do") {
			errs <<- c(errs, sprintf("%s: %s: a Stata do-file; dw_run() runs R steps only, for now (#462, D9)", where, f))
		} else if (ext != "r") {
			errs <<- c(errs, sprintf("%s: %s: not an R script (.R)", where, f))
		}
		path <- file.path(p$code_dir, f)
		if (!file.exists(path) || dir.exists(path)) errs <<- c(errs, sprintf("%s: %s: the file does not exist (%s)", where, f, path))
	}
	out_ok <- function(where, o) {
		if (.dw_run_is_abs(o)) errs <<- c(errs, sprintf("%s: output %s: must be relative to the working-data root, dw_root(\"wrk\")", where, o))
		else if (.dw_run_goes_up(o)) errs <<- c(errs, sprintf("%s: output %s: must stay inside the working-data root: no `..`", where, o))
	}
	for (n in p$nodes) {
		for (k in c("setup", "steps", "finish")) for (f in n[[k]]) chk(sprintf("%s: %s", n$id, k), f)
		for (e in n$indicators) { chk(sprintf("%s: indicator %s", n$id, e$code), e$script); out_ok(sprintf("%s: indicator %s", n$id, e$code), e$output) }
		for (e in n$compare) {
			out_ok(sprintf("%s: compare", n$id), e$output)
			if (!is.null(e$label) && !.dw_run_one_name(e$label)) {
				errs <- c(errs, sprintf("%s: compare: label %s: must be a name, not a path: it names the report file", n$id, e$label))
			}
		}
	}
	errs
}

#' Read the plan and stop on any of its problems
#' @keywords internal
#' @noRd
.dw_run_plan_load <- function(file, root) {
	p <- .dw_run_read_plan(file, root)
	errs <- p$errors
	if (length(p$nodes)) errs <- c(errs, .dw_run_check_files(p))
	if (length(errs)) {
		.dw_run_stop(sprintf("The run plan has %d problem%s, so nothing was run: %s",
		                     length(errs), if (length(errs) > 1) "s" else "", file),
		             lines = paste("-", errs),
		             why = "a plan error found halfway would stop the run after some steps had written their outputs.",
		             fix = "correct the plan, then call dw_run() again; dw_run(action = \"plan\") checks it and runs nothing.")
	}
	p$errors <- NULL
	p
}

# ============================================================================
# The indicator register, next to the plan
# ============================================================================

#' The plan as the register's rules read it
#'
#' For `.dw_register_load(plan = )`: the plan's file name and lines, each
#' sector's domains, and each node's id, sector, domain, whether it has
#' `steps`, its per-indicator codes and its outputs (per-indicator and
#' `compare:`).
#' @keywords internal
#' @noRd
.dw_run_plan_view <- function(p) {
	clean <- function(o) sub("^\\./", "", gsub("\\\\", "/", o))
	nodes <- lapply(p$nodes, function(n) list(
		id = n$id, sector = n$sector, domain = if (is.null(n$domain)) NA_character_ else n$domain,
		steps = length(n$steps) > 0L,
		codes = vapply(n$indicators, `[[`, "", "code"),
		outputs = unique(clean(c(vapply(n$indicators, `[[`, "", "output"), vapply(n$compare, `[[`, "", "output"))))))
	list(file = basename(p$file), lines = readLines(p$file, warn = FALSE, encoding = "UTF-8"),
	     domains = stats::setNames(lapply(p$sectors, function(s) sub("^[^/]*/", "", p$nodes[[s]]$children)), p$sectors),
	     nodes = unname(nodes))
}

#' Read the indicator register next to the plan, and raise its findings
#'
#' The register is `register/` in the plan's folder, or in its `_system/`
#' (#462, plan section 3.1); a plan with neither runs on the plan alone. A
#' broken schema stops the call, whatever the action. The findings are
#' raised for `export` and `plan`, the validation before a run (plan
#' section 3.9): one warning per kind that warns, then one error, of class
#' `dw_register_error`, for the kinds the schema's `enforcement:` sets to
#' error, or for every kind with `strict = TRUE`, so the run stops before
#' anything runs. `load`, and a run inside a step, read the register only
#' to find codes, and raise nothing. The register is read with the plan, so
#' the plan-against-register rules run too (`plan_register` findings).
#'
#' @param p The plan.
#' @param root The repository root.
#' @param strict `TRUE`: every finding is an error, for this call.
#' @param raise Raise the findings.
#' @param d The resolved debug flag.
#' @return The register, as `.dw_register_load()` returns it, or `NULL`
#'   when the plan's folder has none.
#' @keywords internal
#' @noRd
.dw_run_register <- function(p, root, strict, raise, d) {
	dir <- dirname(p$file)
	base <- .dw_reg_base(dir, "dw_run")
	if (is.na(base)) {
		.dw_dbg("dw_run", "register: none next to the plan, in ", dir, ", so the run reads the plan alone", d = d)
		return(NULL)
	}
	x <- .dw_register_load(dir, strict = strict, check_generated = TRUE, fn = "dw_run", d = d,
	                       plan = .dw_run_plan_view(p))
	schema <- file.path(dir, paste0(base, "register/_schema.yml"))
	if (startsWith(schema, paste0(root, "/"))) schema <- substring(schema, nchar(root) + 2L)
	.dw_dbg("dw_run", "register: ", dirname(file.path(dir, paste0(base, "register/_schema.yml"))), " | ", nrow(x$register), " code(s), ",
	        nrow(x$findings), " finding(s)", if (isTRUE(strict)) " (strict: every one an error)" else "", d = d)
	if (raise) .dw_register_raise(x$findings, fn = "dw_run", schema_file = schema, stopped = ", so nothing was run", base = base)
	x
}

# ============================================================================
# The selection: which nodes, and which codes
# ============================================================================

#' Resolve a call's selection against the plan
#'
#' Each selected node gets a mode: `"whole"` (all of it), `"setup"` (only
#' its setup, for a domain or an indicator below it) or `"codes"` (some of
#' its indicators: `scripts`, the per-indicator scripts to run with their
#' `needs`, in list order; `shared`, the codes its shared steps make, read
#' through `dw_run_indicators()`; `chosen`, the codes asked for). A
#' selection the plan cannot run stops here, before anything runs.
#'
#' @param p The plan.
#' @param sector,domain,indicator The selection, checked.
#' @param action `"export"`, `"plan"` or `"load"`. A load may read a code
#'   from a node that does not say `selects: indicators`.
#' @param codes `NULL`, or the indicator register's codes
#'   (`.dw_register_codes()`): a code that is not a per-indicator script is
#'   found through its sector, and domain, in the register, so no `sector`
#'   is needed; its node must still say `selects: indicators`.
#' @return A list: `type` (`"whole"`, `"sector"`, `"domain"` or
#'   `"indicator"`), `nodes`, one entry per selected node id, in plan
#'   order, and `found`, the codes whose node the register found.
#' @keywords internal
#' @noRd
.dw_run_select <- function(p, sector, domain, indicator, action, codes = NULL) {
	kids <- function(s) p$nodes[[s]]$children
	dname <- function(id) sub("^[^/]*/", "", id)
	if (!is.null(sector)) {
		bad <- setdiff(sector, p$sectors)
		if (length(bad)) {
			.dw_run_stop(sprintf("%s %s not a sector of the run plan, so nothing was run.", .dw_run_q(bad),
			                     if (length(bad) > 1) "are" else "is"),
			             lines = sprintf("the plan's sectors: %s", paste(p$sectors, collapse = ", ")),
			             why = "dw_run() runs only what the plan lists.",
			             fix = sprintf("pass a sector the plan lists, or add the sector to %s.", p$file))
		}
		sector <- p$sectors[p$sectors %in% sector]
	}
	dom_ids <- NULL
	if (!is.null(domain)) {
		where_d <- function(d) {
			ids <- unlist(lapply(p$sectors, kids))
			hit <- ids[dname(ids) == d]
			if (length(hit)) sprintf("%s is a domain of %s", d, paste(sub("/.*$", "", hit), collapse = ", ")) else sprintf("no sector of the plan has a domain %s", d)
		}
		if (is.null(sector) && is.null(indicator)) {
			.dw_run_stop("`domain` needs `sector`, so nothing was run.",
			             lines = vapply(domain, where_d, ""),
			             why = "a domain name, such as wt, can belong to more than one sector.",
			             fix = sprintf("name the sector too, for example dw_run(sector = \"<sector>\", domain = %s).",
			                           if (length(domain) == 1) sprintf('"%s"', domain) else sprintf("c(%s)", .dw_run_q(domain))))
		}
		pool <- if (is.null(sector)) p$sectors else sector
		ids <- unlist(lapply(pool, kids))
		dom_ids <- ids[dname(ids) %in% domain]
		missing <- setdiff(domain, dname(dom_ids))
		if (length(missing)) {
			.dw_run_stop(sprintf("%s %s not a domain of %s in the run plan, so nothing was run.", .dw_run_q(missing),
			                     if (length(missing) > 1) "are" else "is", paste(pool, collapse = ", ")),
			             lines = c(vapply(pool, function(s) sprintf("%s's domains: %s", s,
			                       if (length(kids(s))) paste(dname(kids(s)), collapse = ", ") else "none"), ""),
			                       vapply(missing, where_d, "")),
			             why = "dw_run() runs a domain only when the plan lists it under the sector's `domains:`.",
			             fix = "pass a domain the plan lists, or add it to the sector's `domains:` in the plan.")
		}
		if (!is.null(sector)) {
			none <- sector[!vapply(sector, function(s) any(dname(kids(s)) %in% domain), logical(1))]
			if (length(none)) {
				.dw_run_stop(sprintf("%s %s none of the domains asked for (%s), so nothing was run.", .dw_run_q(none),
				                     if (length(none) > 1) "have" else "has", paste(domain, collapse = ", ")),
				             why = "with `domain`, each sector named runs only those of its domains.",
				             fix = "run that sector in a call of its own, without `domain`.")
			}
		}
	}
	scope <- if (!is.null(dom_ids)) dom_ids
		else if (!is.null(sector)) unlist(lapply(sector, function(s) c(s, kids(s))))
		else names(p$nodes)
	nodes <- list()
	found <- character(0)                                 # the codes whose node the register found
	node_of <- function(id) list(mode = "whole", scripts = character(0), shared = character(0), chosen = character(0))
	if (is.null(indicator)) {
		if (!is.null(dom_ids)) {
			for (id in dom_ids) {
				s <- sub("/.*$", "", id)
				if (is.null(nodes[[s]])) nodes[[s]] <- utils::modifyList(node_of(s), list(mode = "setup"))
				nodes[[id]] <- node_of(id)
			}
			type <- "domain"
		} else {
			for (s in if (is.null(sector)) p$sectors else sector) for (id in c(s, kids(s))) nodes[[id]] <- node_of(id)
			type <- if (is.null(sector)) "whole" else "sector"
		}
	} else {
		type <- "indicator"
		script_at <- stats::setNames(
			as.character(unlist(lapply(p$nodes, function(n) rep(n$id, length(n$indicators))), use.names = FALSE)),
			as.character(unlist(lapply(p$nodes, function(n) vapply(n$indicators, `[[`, "", "code")), use.names = FALSE)))
		sel_txt <- paste(c(if (!is.null(sector)) sprintf("sector = %s", paste(sector, collapse = ", ")),
		                   if (!is.null(domain)) sprintf("domain = %s", paste(domain, collapse = ", "))), collapse = ", ")
		picks <- list()                                   # id -> list(scripts, shared)
		call_of <- function(id) if (grepl("/", id, fixed = TRUE)) sprintf("sector = \"%s\", domain = \"%s\"", sub("/.*$", "", id), dname(id))
			else sprintf("sector = \"%s\"", id)
		add <- function(id, k, code) {
			if (is.null(picks[[id]])) picks[[id]] <<- list(scripts = character(0), shared = character(0))
			picks[[id]][[k]] <<- c(picks[[id]][[k]], code)
		}
		for (code in indicator) {
			at <- script_at[names(script_at) == code]
			if (length(at) && at[[1]] %in% scope) { add(at[[1]], "scripts", code); next }
			if (length(at)) {
				.dw_run_stop(sprintf("%s is a per-indicator script of %s, which is not in the selection (%s), so nothing was run.",
				                     code, at[[1]], sel_txt),
				             why = "dw_run() runs a code only within the sectors and domains asked for.",
				             fix = sprintf("drop `sector` and `domain` (dw_run(indicator = \"%s\") finds its node), or name %s.", code, at[[1]]))
			}
			sel_nodes <- names(Filter(function(n) isTRUE(n$selects), p$nodes))
			in_reg <- !is.null(codes) && code %in% codes$indicator
			if (in_reg) {
				# The register says which sector, and domain, makes the code; the
				# plan says which of that sector's nodes run it.
				rr <- codes[codes$indicator == code, , drop = FALSE]
				rs <- rr$sector[1]
				rdm <- rr$domain[1]
				put <- if (is.na(rdm)) rs else sprintf("%s, domain %s", rs, rdm)
				if (!(rs %in% p$sectors)) {
					.dw_run_stop(sprintf("The indicator register puts %s in %s, and the run plan has no sector %s, so nothing was run.",
					                     code, put, rs),
					             lines = sprintf("the plan's sectors: %s", paste(p$sectors, collapse = ", ")),
					             why = "the register says which sector makes a code, and the plan how it runs; dw_run() runs only what the plan lists.",
					             fix = sprintf("add the sector %s to the plan, or correct the code's sector in the register.", rs))
				}
				home <- if (!is.na(rdm) && paste0(rs, "/", rdm) %in% names(p$nodes)) paste0(rs, "/", rdm) else c(rs, kids(rs))
				pool <- home[home %in% scope]
				if (!length(pool)) {
					.dw_run_stop(sprintf("The indicator register puts %s in %s, which is not in the selection (%s), so nothing was run.",
					                     code, put, sel_txt),
					             why = "dw_run() runs a code only within the sectors and domains asked for.",
					             fix = sprintf("drop `sector` and `domain` (dw_run(indicator = \"%s\") finds its node through the register), or name %s.",
					                           code, if (length(home) == 1L) home else rs))
				}
				named <- if (length(pool) == 1L) pool else rs
				found <- c(found, code)
			} else {
				if (is.null(sector) && is.null(domain)) {
					if (is.null(codes)) {
						.dw_run_stop(sprintf("%s is not a per-indicator script in the run plan, so dw_run() cannot tell which node makes it; nothing was run.", code),
						             lines = sprintf("nodes whose steps read dw_run_indicators() (selects: indicators): %s",
						                             if (length(sel_nodes)) paste(sel_nodes, collapse = ", ") else "none"),
						             why = "a code that a node's shared steps make is found through the indicator register next to the plan, and the plan's folder has no register/, nor has its _system/; without one, name the node.",
						             fix = sprintf("name its node: dw_run(sector = \"<sector>\", indicator = \"%s\"), or add it to the plan as a per-indicator script.", code))
					}
					.dw_run_stop(sprintf("%s is not a per-indicator script in the run plan, nor a code of the indicator register, so dw_run() cannot tell which node makes it; nothing was run.", code),
					             lines = sprintf("nodes whose steps read dw_run_indicators() (selects: indicators): %s",
					                             if (length(sel_nodes)) paste(sel_nodes, collapse = ", ") else "none"),
					             why = "the register says which sector, and domain, makes a code that a node's shared steps make.",
					             fix = sprintf(paste0("register it in its sector's master, with its domain; or name its node: ",
					                                  "dw_run(sector = \"<sector>\", indicator = \"%s\"); or add it to the plan as a per-indicator script."), code))
				}
				pool <- scope
				named <- if (!is.null(dom_ids)) dom_ids else sector
			}
			has_cmp <- function(id) length(p$nodes[[id]]$compare) > 0
			cand <- if (action == "load") pool[vapply(pool, has_cmp, logical(1))]
				else pool[vapply(pool, function(id) isTRUE(p$nodes[[id]]$selects), logical(1))]
			if (!length(cand) && action == "load") {
				.dw_run_stop(sprintf("%s is not a per-indicator script, and the plan lists no output for %s, so there is nothing to read it from.",
				                     code, paste(named, collapse = ", ")),
				             why = "action = \"load\" reads the outputs the plan lists: per-indicator outputs and the outputs of `compare:` blocks.",
				             fix = "add a `compare:` block with the node's output to the plan, or read the file with dw_use().")
			}
			if (!length(cand)) {
				call_sel <- call_of(named[1])
				has_out <- any(vapply(pool, has_cmp, logical(1)))
				load_txt <- if (has_out) sprintf("read the code from the deposit, dw_run(%s, indicator = \"%s\", action = \"load\")", call_sel, code)
					else "add the node's output to a `compare:` block, so action = \"load\" can read the code from the deposit"
				.dw_run_stop(sprintf("%s is not a per-indicator script, and %s %s not say `selects: indicators`, so its steps would make every code; nothing was run.",
				                     code, paste(named, collapse = ", "), if (length(named) > 1) "do" else "does"),
				             lines = if (in_reg) sprintf("the indicator register puts %s in %s", code, put) else character(0),
				             why = "a run of one indicator through steps that ignore the selection would make every indicator of the node (DW-Production #447).",
				             fix = sprintf(paste0("run the whole node, dw_run(%s); or %s; or have the node's steps read ",
				                                  "dw_run_indicators() and add `selects: indicators` to the node in the plan."),
				                           call_sel, load_txt))
			}
			if (length(cand) > 1 && action != "load") {
				.dw_run_stop(sprintf("%s could be made by more than one node that says `selects: indicators` (%s); nothing was run.",
				                     code, paste(cand, collapse = ", ")),
				             why = if (in_reg) sprintf("dw_run() gives a code to one node's steps, and the indicator register gives %s no domain of the plan.", code)
				                   else if (is.null(codes)) "dw_run() gives a code to one node's steps; without the indicator register next to the plan it cannot tell which."
				                   else sprintf("dw_run() gives a code to one node's steps; the indicator register does not have %s, so it cannot tell which.", code),
				             fix = sprintf("name the node's domain: dw_run(sector = \"%s\", domain = \"<domain>\", indicator = \"%s\")%s.",
				                           sub("/.*$", "", cand[1]), code, if (!is.null(codes)) ", or set the code's `domain` in the register" else ""))
			}
			for (id in cand) add(id, "shared", code)
		}
		for (id in names(p$nodes)) {
			pk <- picks[[id]]
			if (is.null(pk)) next
			n <- p$nodes[[id]]
			inds <- n$indicators
			byc <- stats::setNames(inds, vapply(inds, `[[`, "", "code"))
			need <- character(0)
			grab <- function(cd) {
				if (cd %in% need) return(invisible())
				for (nd in byc[[cd]]$needs) grab(nd)
				need <<- c(need, cd)
			}
			for (cd in pk$scripts) grab(cd)
			s <- n$sector
			if (!is.null(n$parent) && is.null(picks[[s]]) && is.null(nodes[[s]])) {
				nodes[[s]] <- utils::modifyList(node_of(s), list(mode = "setup"))
			}
			nodes[[id]] <- list(mode = "codes", scripts = names(byc)[names(byc) %in% need],
			                    shared = unique(pk$shared), chosen = unique(c(pk$scripts, pk$shared)))
		}
	}
	list(type = type, nodes = nodes[intersect(names(p$nodes), names(nodes))], found = unique(found))
}

# ============================================================================
# The steps a call runs, in order
# ============================================================================

#' List the steps a selection runs, in order
#'
#' Per node: `setup`, `steps`, `indicators` (list order), then its domains,
#' then `finish` and `compare` (plan section 3.6). A run of some
#' indicators runs no `finish`, and compares only what it remade.
#'
#' @param p The plan.
#' @param sel The selection, from `.dw_run_select()`.
#' @return A list: `rows`, one list per step (`node`, `sector`, `kind`,
#'   `step`, `file`, `code`, `output`, `indicators`, `scope_domain`,
#'   `cmp`), and `notes`, one line per node with what was not run.
#' @keywords internal
#' @noRd
.dw_run_build <- function(p, sel) {
	rows <- list()
	notes <- character(0)
	# `after_finish`: a compare row of a whole node, which compares what its
	# finish assembled, so it is skipped when the finish did not run.
	add <- function(n, kind, step = NA_character_, code = NA_character_, output = NA_character_,
	                indicators = NULL, scope_domain = NULL, cmp = NULL, after_finish = FALSE) {
		rows[[length(rows) + 1L]] <<- list(
			node = n$id, sector = n$sector, kind = kind, step = step,
			file = if (kind %in% c("setup", "steps", "indicator", "finish")) file.path(p$code_dir, step) else NA_character_,
			code = code, output = output, indicators = indicators, scope_domain = scope_domain, cmp = cmp,
			after_finish = after_finish)
	}
	dname <- function(id) sub("^[^/]*/", "", id)
	# A node's own part: its steps and indicators, in its mode.
	own <- function(n, info, scope_domain) {
		if (info$mode == "whole") {
			for (f in n$steps) add(n, "steps", f, scope_domain = scope_domain)
			for (e in n$indicators) add(n, "indicator", e$script, e$code, e$output, indicators = e$code,
			                            scope_domain = scope_domain, cmp = e$cmp)
		} else if (info$mode == "codes") {
			if (length(info$shared)) for (f in n$steps) add(n, "steps", f, indicators = info$shared, scope_domain = scope_domain)
			for (e in n$indicators) if (e$code %in% info$scripts) {
				add(n, "indicator", e$script, e$code, e$output, indicators = e$code, scope_domain = scope_domain, cmp = e$cmp)
			}
		}
	}
	# A node's end: finish and compare, in its mode.
	end <- function(n, info, scope_domain) {
		if (info$mode == "whole") {
			for (f in n$finish) add(n, "finish", f, scope_domain = scope_domain)
			for (e in n$compare) add(n, "compare", step = e$output, output = e$output, scope_domain = scope_domain, cmp = e,
			                         after_finish = length(n$finish) > 0)
		} else if (info$mode == "codes") {
			ran <- vapply(Filter(function(e) e$code %in% info$scripts, n$indicators), `[[`, "", "output")
			skipped <- character(0)
			for (e in n$compare) {
				if (e$output %in% ran) {
					add(n, "compare", step = e$output, output = e$output, scope_domain = scope_domain, cmp = e)
				} else if (length(info$shared)) {
					add(n, "compare", step = e$output, output = e$output, scope_domain = scope_domain, cmp = e,
					    indicators = unique(c(info$shared, intersect(info$chosen, info$scripts))))
				} else {
					skipped <- c(skipped, e$output)
				}
			}
			msg <- character(0)
			if (length(n$finish)) {
				call_sel <- if (is.null(n$domain)) sprintf("sector = \"%s\"", n$sector)
					else sprintf("sector = \"%s\", domain = \"%s\"", n$sector, n$domain)
				msg <- sprintf("its finish was not run (a run of some indicators), so its assembled output%s %s not remade; dw_run(%s) remakes %s.",
				               if (length(n$compare) > 1) "s" else "", if (length(n$compare) > 1) "were" else "was", call_sel,
				               if (length(n$compare) > 1) "them" else "it")
			}
			if (length(skipped)) msg <- c(msg, sprintf("not compared on this run: %s.", paste(skipped, collapse = ", ")))
			if (length(msg)) notes <<- c(notes, paste0(n$id, ": ", paste(msg, collapse = " ")))
		}
	}
	for (s in p$sectors) {
		si <- sel$nodes[[s]]
		if (is.null(si)) next
		S <- p$nodes[[s]]
		doms <- intersect(S$children, names(sel$nodes))
		sd <- if (si$mode == "whole") NULL else dname(doms)
		if (!length(sd)) sd <- NULL
		under <- unique(unlist(lapply(c(s, doms), function(id) {
			i <- sel$nodes[[id]]
			if (i$mode == "codes") c(i$scripts, i$shared) else NULL
		})))
		sub_whole <- all(vapply(c(s, doms), function(id) sel$nodes[[id]]$mode != "codes", logical(1)))
		for (f in S$setup) add(S, "setup", f, indicators = if (sub_whole) NULL else under, scope_domain = sd)
		own(S, si, sd)
		for (id in doms) {
			di <- sel$nodes[[id]]
			D <- p$nodes[[id]]
			dcodes <- if (di$mode == "codes") unique(c(di$scripts, di$shared)) else NULL
			for (f in D$setup) add(D, "setup", f, indicators = dcodes, scope_domain = D$domain)
			own(D, di, D$domain)
			end(D, di, D$domain)
		}
		end(S, si, sd)
	}
	list(rows = rows, notes = notes)
}

#' The steps as a data frame, for `action = "plan"` and the result
#' @keywords internal
#' @noRd
.dw_run_rows_df <- function(rows) {
	chr <- function(k) vapply(rows, function(r) { x <- r[[k]]; if (is.null(x) || !length(x)) NA_character_ else paste(x, collapse = ", ") }, "")
	ref <- vapply(rows, function(r) if (is.null(r$cmp) || is.null(r$cmp$reference)) NA_character_ else r$cmp$reference, "")
	data.frame(order = seq_along(rows), node = chr("node"), kind = chr("kind"), step = chr("step"),
	           code = chr("code"), indicators = chr("indicators"), output = chr("output"),
	           reference = ref, stringsAsFactors = FALSE)
}

#' One step as a line, for the plan and the log
#' @keywords internal
#' @noRd
.dw_run_row_txt <- function(r) {
	switch(r$kind,
		indicator = paste0(r$step, " -> ", r$output,
		                   if (!is.null(r$cmp)) sprintf(" (compared with %s%s)", r$cmp$reference,
		                                                if (isTRUE(r$cmp$report)) ", with a report" else "") else ""),
		compare = paste0(r$output, " against ", r$cmp$reference,
		                 if (length(r$indicators)) sprintf(" (only %s)", paste(r$indicators, collapse = ", ")) else "",
		                 if (isTRUE(r$cmp$report)) ", with a report" else ""),
		paste0(r$step, if (r$kind %in% c("setup", "steps") && length(r$indicators))
			sprintf("  [dw_run_indicators(): %s]", paste(r$indicators, collapse = ", ")) else ""))
}

# ============================================================================
# Running a step, logging, comparing
# ============================================================================

#' Run one step, with its lines and `on_error`
#'
#' `"stop"`: the error is logged, then raised again unchanged, so
#' `traceback()` shows where it happened. `"continue"`: the error and its
#' call stack go into the log, and the step is marked failed.
#'
#' @param label The step, as the lines name it.
#' @param fun A function of no arguments that runs the step.
#' @param on_error `"stop"` or `"continue"`.
#' @param lines `FALSE`: no Running and Completed lines (a comparison).
#' @return A list: `ok`, `message` (the error's, or `NA`) and
#'   `duration_s`.
#' @keywords internal
#' @noRd
.dw_run_exec <- function(label, fun, on_error, lines = TRUE) {
	ic <- .dw_run_icons
	t0 <- Sys.time()
	if (lines) .dw_run_say(paste(ic[["run"]], "Running", label))
	dur <- function() round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1)
	stack_lines <- function(calls) {
		txt <- vapply(calls, function(cl) paste(deparse(cl, width.cutoff = 200L, nlines = 1L), collapse = ""), "")
		paste0("     ", seq_along(txt), ": ", substr(txt, 1L, 200L))
	}
	fail <- function(e, calls) {
		.dw_run_say(sprintf("%s Error in %s | Message: %s", ic[["err"]], label, conditionMessage(e)), always = TRUE)
		if (length(calls)) {
			.dw_run_say("   call stack (most recent last):", console = FALSE)
			for (l in stack_lines(calls)) .dw_run_say(l, console = FALSE)
		}
	}
	if (identical(on_error, "stop")) {
		withCallingHandlers(fun(), error = function(e) {
			fail(e, sys.calls())
			.dw_run_ctx$stopped_at <- label
		})
	} else {
		calls <- NULL
		res <- tryCatch(withCallingHandlers(fun(), error = function(e) calls <<- sys.calls()),
		                error = function(e) e)
		if (inherits(res, "error")) {
			fail(res, calls)
			if (!is.null(.dw_run_ctx$log_con)) .dw_run_say("   the call stack is in the run log", console = TRUE)
			return(list(ok = FALSE, message = conditionMessage(res), duration_s = dur()))
		}
	}
	d <- dur()
	if (lines) .dw_run_say(sprintf("%s Completed %s | Duration: %s seconds", ic[["ok"]], label, format(d, nsmall = 1)))
	list(ok = TRUE, message = NA_character_, duration_s = d)
}

#' Where a comparison's reference is
#'
#' `canonical` is the same path under the canonical working-data root
#' (`teamsWrkDataCanonical`); any other relative path is taken from that
#' root too; an absolute path is used as it is.
#' @return The path, or `NA` when the canonical root is not set.
#' @keywords internal
#' @noRd
.dw_run_ref_path <- function(reference, output) {
	if (.dw_run_is_abs(reference)) return(reference)
	canon <- .dw_run_global_str("teamsWrkDataCanonical")
	if (is.na(canon)) return(NA_character_)
	file.path(canon, if (identical(reference, "canonical")) output else reference)
}

#' Log an output, then compare it, as the plan says
#'
#' The output is logged once per node a run. A comparison is not made, and
#' is recorded as one that could not be checked, when the canonical root is
#' not set or the output is its own reference (in producer mode the run
#' writes the deposit, so `canonical` is the file just written).
#'
#' @param node The node id.
#' @param output The output, relative to the working-data root.
#' @param cmp The comparison's settings, or `NULL` to log only.
#' @param indicators The codes to compare, or `NULL` for every row.
#' @param v,d Verbose and debug.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_run_log_compare <- function(node, output, cmp, indicators, v, d) {
	ctx <- .dw_run_ctx
	cur <- file.path(ctx$wrk, output)
	key <- paste0(node, "|", normalizePath(cur, winslash = "/", mustWork = FALSE))
	if (!(key %in% ctx$logged)) {
		dw_log_output(cur, verbose = v, debug = d)
		ctx$logged <- c(ctx$logged, key)
	}
	if (is.null(cmp) || !file.exists(cur)) return(invisible(NULL))
	ref <- .dw_run_ref_path(cmp$reference, output)
	skip <- function(title, why, fix) {
		.dw_log_alert("dw_run", sprintf("COMPARE SKIPPED for %s: %s", basename(cur), title),
		              c(sprintf("output: %s", cur), paste("Why:", why), paste("Fix:", fix)))
		.dw_log_keep("problems", list(kind = "compare_skipped", label = basename(cur),
		                              detail = sprintf("%s (%s)", title, if (is.na(ref)) cmp$reference else ref)),
		             run_only = list(current = cur))
		invisible(NULL)
	}
	if (is.na(ref)) {
		return(skip("the canonical working-data root is not set",
		            "`teamsWrkDataCanonical`, which the project profile sets, is where the reference is.",
		            "source the project profile, or give the reference as an absolute path in the plan."))
	}
	if (.dw_same_file(cur, ref)) {
		return(skip("the output is its own reference",
		            "the run wrote the reference itself (in producer mode the output is the deposit), so a comparison would find no change whatever the data.",
		            "check a rerun in reviewer mode, which writes to the sandbox and compares with the deposit."))
	}
	args <- list(current = cur, reference = ref, by = cmp$by, numeric_value_cols = cmp$numeric_value_cols,
	             value_cols = cmp$value_cols, verbose = v, debug = d)
	if (!is.null(cmp$tol)) args$tol <- cmp$tol
	if (!is.null(cmp$label)) args$label <- cmp$label
	if (length(indicators)) {
		args$indicators <- indicators
		if (!is.null(cmp$indicator_col)) args$indicator_col <- cmp$indicator_col
	}
	if (isTRUE(cmp$report)) {
		# Beside the run log, in the folders of the working data: two outputs
		# of one name, in two folders, keep their own reports. A dated log
		# has a folder of its own for them, so the next run leaves them.
		base <- if (!is.null(ctx$report_dir)) ctx$report_dir
			else file.path(if (!is.null(ctx$log_file)) dirname(ctx$log_file) else file.path(ctx$root, "logs"), "compare")
		sub <- dirname(output)
		args$report_to <- if (identical(sub, ".")) base else file.path(base, sub)
		for (k in .dw_run_rep_keys) if (!is.null(cmp[[k]])) args[[k]] <- cmp[[k]]
	}
	do.call(dw_log_compare, args)
	invisible(NULL)
}

#' Whether a run that ended with `verdict` quits R
#'
#' Only an outermost run that was not clean, with `quit_on_failure`, in a
#' session that is not interactive: RStudio is never closed, and a nested
#' run never quits.
#' @keywords internal
#' @noRd
.dw_run_should_quit <- function(verdict, quit_on_failure, nested, is_interactive = interactive()) {
	isTRUE(quit_on_failure) && !isTRUE(nested) && !isTRUE(is_interactive) &&
		!is.null(verdict) && !identical(verdict, "clean")
}

#' Quit R with an exit status (a function of its own, so tests can stand in)
#' @keywords internal
#' @noRd
.dw_run_quit <- function(status) quit(save = "no", status = status, runLast = TRUE)

# ============================================================================
# Verdicts
# ============================================================================

#' The verdict of each node, and of the run
#'
#' A node's verdict is the worst of: errors (a step of the node failed),
#' differs (a comparison found added, removed or changed rows), unverified
#' (a comparison could not be made, or the node logged no output, or an
#' output it logged was not compared) and clean. A node that only ran its
#' setup, and kept no record, has no verdict.
#'
#' An output counts as compared when a comparison of the node read that
#' file, or tried to and could not (that is counted as a problem), or, for a
#' comparison of a data frame, carries the file's name as its label. A
#' per-indicator output also counts as compared when the node's assembled
#' file, an output of its `compare:` block, was compared on the run: its
#' rows are in that file. An output logged with `dw_log_output(compare =
#' FALSE)`, and not compared, is exempt: it is listed, with its note, and
#' does not count against the node. A path logged twice counts as exempt
#' only when neither record asks for a comparison.
#'
#' @param steps The run's steps, as a list of rows with `status`.
#' @return A list: `nodes` (a data frame), `exempt` (a data frame: `node`,
#'   `file`, `path`, `note` of each exempt output), `verdict`, and `errors`.
#' @keywords internal
#' @noRd
.dw_run_verdicts <- function(steps) {
	ids <- unique(c(vapply(steps, `[[`, "", "node"),
	                unlist(lapply(c("outputs", "comparisons", "problems"), function(k)
	                	vapply(.dw_run_state_read()[[k]], function(r) if (is.null(r$node)) NA_character_ else r$node, "")))))
	ids <- ids[!is.na(ids)]
	is_diff <- function(x) (x$summary$added + x$summary$removed + x$summary$changed) > 0
	wrk <- .dw_run_ctx$wrk
	has_wrk <- is.character(wrk) && length(wrk) == 1L && !is.na(wrk)
	norm <- function(p) {
		if (!length(p)) return(character(0))
		n <- normalizePath(p, winslash = "/", mustWork = FALSE)
		if (.Platform$OS.type == "windows") tolower(n) else n
	}
	# The file each record read, when it read one; the label of those that did not.
	paths_of <- function(rs) unlist(lapply(rs, function(r) if (is.character(r$current) && length(r$current) == 1L) r$current),
	                                use.names = FALSE)
	labels_of <- function(rs) unlist(lapply(rs, function(r) if (is.null(r$current)) as.character(r$label)[1]),
	                                 use.names = FALSE)
	out <- list()
	ex <- list()
	for (id in ids) {
		st <- Filter(function(r) identical(r$node, id), steps)
		rec <- .dw_run_state_read(id)
		n_out <- length(rec$outputs); n_cmp <- length(rec$comparisons); n_prob <- length(rec$problems)
		n_diff <- sum(vapply(rec$comparisons, is_diff, logical(1)))
		errors <- any(vapply(st, function(r) identical(r$status, "error"), logical(1)))
		producing <- any(vapply(st, function(r) r$kind %in% c("steps", "indicator", "finish", "compare") &&
		                        !identical(r$status, "skipped"), logical(1)))
		if (!producing && !errors && !(n_out + n_cmp + n_prob)) next
		# Every output the node logged, and whether it was compared.
		tried <- c(rec$comparisons, rec$problems)
		cmp_paths <- norm(paths_of(tried))
		rel_of <- function(kind) unlist(lapply(Filter(function(r) identical(r$kind, kind), st), `[[`, "output"),
		                                use.names = FALSE)
		per_ind <- if (has_wrk) norm(file.path(wrk, rel_of("indicator"))) else character(0)
		assembled <- if (has_wrk) norm(file.path(wrk, rel_of("compare"))) else character(0)
		out_paths <- vapply(rec$outputs, function(r) as.character(r$path)[1], "")
		covered <- norm(out_paths) %in% cmp_paths | basename(out_paths) %in% labels_of(tried) |
			(any(assembled %in% cmp_paths) & norm(out_paths) %in% per_ind)
		# Logged with compare = FALSE: not compared on purpose, unless another record of the path asks for it.
		on_purpose <- vapply(rec$outputs, function(r) isFALSE(r$compare), logical(1))
		left <- out_paths[!covered & !on_purpose]
		left <- left[!duplicated(norm(left))]
		n_left <- length(left)
		keep <- !covered & on_purpose & !(norm(out_paths) %in% norm(left)) & !duplicated(norm(out_paths))
		n_exempt <- sum(keep)
		if (n_exempt) {
			ex[[id]] <- data.frame(node = id, file = basename(out_paths[keep]), path = out_paths[keep],
			                       note = vapply(rec$outputs[keep], function(r) as.character(r$note)[1], ""),
			                       stringsAsFactors = FALSE)
		}
		left_txt <- if (n_left) paste0(paste(basename(utils::head(left, 3L)), collapse = ", "),
		                               if (n_left > 3L) sprintf(" and %d more", n_left - 3L) else "")
		reason <- c(if (errors) "a step failed",
		            if (n_diff) sprintf("%d comparison%s differ%s", n_diff, if (n_diff > 1) "s" else "", if (n_diff > 1) "" else "s"),
		            if (n_prob) sprintf("%d could not be checked", n_prob),
		            if (!n_out) "logged no output" else if (!n_cmp) "compared nothing"
		            else if (n_left) sprintf("%d output%s not compared: %s", n_left, if (n_left > 1) "s" else "", left_txt))
		unverified <- n_prob > 0 || n_out == 0 || n_cmp == 0 || n_left > 0
		verdict <- if (errors) "errors" else if (n_diff) "differs" else if (unverified) "unverified" else "clean"
		out[[id]] <- data.frame(node = id, verdict = verdict, outputs = n_out, comparisons = n_cmp,
		                        uncompared = n_left, exempt = n_exempt, differing = n_diff, problems = n_prob,
		                        errors = errors, unverified = unverified,
		                        reason = if (length(reason)) paste(reason, collapse = "; ") else "",
		                        stringsAsFactors = FALSE)
	}
	nodes <- if (length(out)) do.call(rbind, out) else
		data.frame(node = character(0), verdict = character(0), outputs = integer(0), comparisons = integer(0),
		           uncompared = integer(0), exempt = integer(0), differing = integer(0), problems = integer(0),
		           errors = logical(0), unverified = logical(0), reason = character(0), stringsAsFactors = FALSE)
	rownames(nodes) <- NULL
	exempt <- if (length(ex)) do.call(rbind, ex) else
		data.frame(node = character(0), file = character(0), path = character(0), note = character(0),
		           stringsAsFactors = FALSE)
	rownames(exempt) <- NULL
	errors <- any(vapply(steps, function(r) identical(r$status, "error"), logical(1)))
	verdict <- if (errors) "errors" else if (any(nodes$differing > 0)) "differs"
		else if (!nrow(nodes) || any(nodes$unverified)) "unverified" else "clean"
	list(nodes = nodes, exempt = exempt, verdict = verdict, errors = errors)
}

#' The register's warnings, counted by kind
#'
#' @param rx The register, or `NULL` when the plan's folder has none.
#' @return A named integer, one per kind of finding, of the findings that
#'   warned; empty when there is no register.
#' @keywords internal
#' @noRd
.dw_run_warn_counts <- function(rx) {
	if (is.null(rx)) return(stats::setNames(integer(0), character(0)))
	.dw_register_counts(rx$findings[rx$findings$severity == "warn", , drop = FALSE])
}

#' Print the verdict, with the project conductor's wording
#'
#' The register's warning counts, when there is a register, go on the line
#' after the run summary; they do not change the verdict.
#'
#' The run summary counts each kind of unverified finding, and the lines
#' that close the log repeat the same counts (#476): comparisons that could
#' not be made, outputs that were logged but not compared, and nodes that
#' logged no output or compared nothing.
#' @keywords internal
#' @noRd
.dw_run_say_verdict <- function(vv, notes, warns = integer(0)) {
	ic <- .dw_run_icons
	st <- .dw_run_state_read()
	is_diff <- function(x) (x$summary$added + x$summary$removed + x$summary$changed) > 0
	nd <- sum(vapply(st$comparisons, is_diff, logical(1)))
	n <- vv$nodes
	quiet <- n$node[n$verdict == "unverified" & n$problems == 0 & (n$outputs == 0 | n$comparisons == 0)]
	part <- n$outputs > 0 & n$comparisons > 0 & n$uncompared > 0
	n_left <- sum(n$uncompared[part])
	.dw_run_say(sprintf("Run summary: %d output(s) created, %d comparison(s) logged, %d DIFFERING from canonical; UNVERIFIED: %d comparison(s) failed or missing, %d output(s) not compared%s",
	                    length(st$outputs), length(st$comparisons), nd, length(st$problems), n_left,
	                    if (length(quiet)) sprintf(", %d node(s) with no output or no comparison", length(quiet))
	                    else if (!nrow(n)) ", nothing was logged" else ""), always = TRUE)
	if (length(warns)) {
		w <- warns[warns > 0L]
		.dw_run_say(if (!length(w)) "Register: no warnings."
		            else sprintf("Register: %d warning(s) by kind: %s -- they do not change the verdict.",
		                         sum(w), paste(sprintf("%s %d", names(w), w), collapse = ", ")), always = TRUE)
	}
	from <- .dw_run_ctx$warn_from
	for (level in c("warning", "note")) {
		w <- .dw_warn_counts(level, if (is.null(from)) 0L else from)
		if (length(w)) .dw_run_say(sprintf("%s with a code: %s", if (level == "warning") "Warnings" else "Notes",
		                                   paste(names(w), w, collapse = ", ")), always = TRUE)
	}
	for (i in seq_len(nrow(n))) {
		.dw_run_say(sprintf("   %s: %s (%d output(s), %d comparison(s)%s%s)", n$node[i], n$verdict[i], n$outputs[i],
		                    n$comparisons[i], if (nzchar(n$reason[i])) paste0("; ", n$reason[i]) else "",
		                    if (n$exempt[i] > 0) sprintf("; %d not compared on purpose", n$exempt[i]) else ""),
		            always = TRUE)
	}
	ex <- vv$exempt
	for (i in seq_len(nrow(ex))) {
		.dw_run_say(sprintf("%s Not compared, on purpose: %s: %s -- %s", ic[["info"]], ex$node[i], ex$file[i], ex$note[i]),
		            always = TRUE)
	}
	for (nt in notes) .dw_run_say(paste(ic[["info"]], nt), always = TRUE)
	if (identical(vv$verdict, "clean")) {
		.dw_run_say(paste(ic[["clean"]], if (nrow(ex))
			sprintf("dw_run() completed -- every compared output reproduces the canonical reference; %d output(s) were not compared, on purpose (listed above).", nrow(ex))
			else "dw_run() completed -- all outputs reproduce the canonical reference."), always = TRUE)
		return(invisible(NULL))
	}
	bar <- strrep("!", 74)
	.dw_run_say(bar, always = TRUE)
	if (vv$errors) .dw_run_say(paste(ic[["err"]], "dw_run() completed WITH ERRORS -- see the messages above."), always = TRUE)
	if (nd > 0) {
		.dw_run_say(sprintf("%s  %d output(s) DIFFER from the canonical reference -- reproducibility SIGNAL (not a crash).", ic[["warn"]], nd), always = TRUE)
		lbl <- vapply(Filter(is_diff, st$comparisons), function(x) as.character(x$label)[1], "")
		.dw_run_say(paste("   differing:", paste(lbl, collapse = ", ")), always = TRUE)
	}
	if (length(st$problems)) {
		.dw_run_say(sprintf("%s  %d output(s)/comparison(s) could NOT be evaluated (missing output / skipped or failed comparison) -- reproducibility UNVERIFIED.",
		                    ic[["warn"]], length(st$problems)), always = TRUE)
	}
	if (length(quiet)) {
		.dw_run_say(sprintf("%s  %d node(s) logged no output or compared nothing (%s) -- reproducibility UNVERIFIED.",
		                    ic[["warn"]], length(quiet), paste(quiet, collapse = ", ")), always = TRUE)
	}
	if (any(part)) {
		.dw_run_say(sprintf("%s  %d output(s) were logged but not compared (%s) -- reproducibility UNVERIFIED.",
		                    ic[["warn"]], n_left, paste(n$node[part], collapse = ", ")), always = TRUE)
	}
	if (!nrow(n)) .dw_run_say(sprintf("%s  nothing was logged -- reproducibility UNVERIFIED.", ic[["warn"]]), always = TRUE)
	.dw_run_say(sprintf("%s  See the flagged messages above and escalate to the sector lead.", ic[["warn"]]), always = TRUE)
	.dw_run_say(bar, always = TRUE)
	invisible(NULL)
}

# ============================================================================
# The actions
# ============================================================================

#' The working-data root, or a stop
#' @keywords internal
#' @noRd
.dw_run_wrk <- function() {
	w <- .dw_run_global_str("teamsWrkData")
	if (is.na(w)) {
		.dw_run_stop("`teamsWrkData` is not set, so nothing was run.",
		             why = "the outputs in the plan are relative to the working-data root, dw_root(\"wrk\"), which the project profile sets.",
		             fix = "source the project profile, which sets teamsWrkData for this session's mode, then call dw_run() again.")
	}
	w
}

#' `action = "plan"`: print the steps, run nothing
#' @keywords internal
#' @noRd
.dw_run_show_plan <- function(b, call_txt, p, checkout, v) {
	df <- .dw_run_rows_df(b$rows)
	if (v) {
		lines <- c(sprintf("[cso_toolkit.dw_run] %s would run %d step(s), from %s; nothing was run:",
		                   call_txt, nrow(df), p$file))
		w <- max(c(4L, nchar(df$node)))
		for (i in seq_along(b$rows)) {
			r <- b$rows[[i]]
			lines <- c(lines, sprintf("  %3d  %-*s %-9s %s", i, w, r$node, r$kind, .dw_run_row_txt(r)))
		}
		if (length(b$rows) && any(df$kind %in% c("indicator", "compare"))) {
			lines <- c(lines, "  Every per-indicator output, and every output of a compare block, is logged with dw_log_output().")
		}
		for (nt in b$notes) lines <- c(lines, paste0("  Note: ", nt))
		if (!is.null(checkout$note)) lines <- c(lines, paste0("  Note: ", checkout$note))
		for (l in lines) message(l)
	}
	invisible(df)
}

#' `action = "load"`: read the selection's deposited outputs
#'
#' For a node asked for whole, its `compare:` outputs, or else its
#' per-indicator outputs; for some codes, each code's own output, or the
#' rows of those codes in the node's `compare:` outputs. Read with
#' [dw_use()], which in reviewer mode reads the canonical deposit.
#' @keywords internal
#' @noRd
.dw_run_load <- function(p, sel, v, d) {
	wrk <- .dw_run_wrk()
	reads <- list()                                   # output -> list(codes, col); codes NULL = whole
	want <- function(output, codes = NULL, col = "INDICATOR") {
		r <- reads[[output]]
		if (is.null(r)) { reads[[output]] <<- list(codes = codes, col = col, whole = is.null(codes)); return() }
		reads[[output]] <<- list(codes = unique(c(r$codes, codes)), col = r$col, whole = r$whole || is.null(codes))
	}
	empty <- character(0)
	for (id in names(sel$nodes)) {
		info <- sel$nodes[[id]]
		n <- p$nodes[[id]]
		if (info$mode == "whole") {
			outs <- if (length(n$compare)) vapply(n$compare, `[[`, "", "output") else vapply(n$indicators, `[[`, "", "output")
			if (!length(outs) && (length(n$steps) || length(n$finish))) empty <- c(empty, id)
			for (o in outs) want(o)
		} else if (info$mode == "codes") {
			for (e in n$indicators) if (e$code %in% info$chosen) want(e$output)
			if (length(info$shared)) for (e in n$compare) {
				want(e$output, info$shared, if (is.null(e$indicator_col)) "INDICATOR" else e$indicator_col)
			}
		}
	}
	if (length(empty)) {
		.dw_warn("RUN_OUTPUT_EMPTY", "dw_run", sprintf("The plan lists no output for %s, so nothing of %s was read.", paste(empty, collapse = ", "),
		                     if (length(empty) > 1) "them" else "it"),
		             why = "action = \"load\" reads the outputs the plan lists: per-indicator outputs and the outputs of `compare:` blocks.",
		             fix = "add a `compare:` block with the node's outputs to the plan.")
	}
	if (!length(reads)) {
		.dw_run_stop("The selection has no output in the plan to read.",
		             why = "action = \"load\" reads the outputs the plan lists: per-indicator outputs and the outputs of `compare:` blocks.",
		             fix = "add the outputs to the plan, or read the files with dw_use().")
	}
	frames <- list()
	for (o in names(reads)) {
		r <- reads[[o]]
		x <- as.data.frame(.dw_unlisted(dw_use(file.path(wrk, o), verbose = v, debug = d)))
		if (!r$whole) {
			if (!(r$col %in% names(x))) {
				.dw_run_stop(sprintf("%s has no column %s, so the rows of %s cannot be picked.", o, r$col, paste(r$codes, collapse = ", ")),
				             why = "the codes' rows are picked by the column that holds the indicator codes.",
				             fix = "set `indicator_col` in the plan's compare entry for this output.")
			}
			x <- x[as.character(x[[r$col]]) %in% r$codes, , drop = FALSE]
			if (!nrow(x)) {
				.dw_warn("RUN_OUTPUT_EMPTY", "dw_run", sprintf("%s has no row of %s.", o, paste(r$codes, collapse = ", ")),
				             why = "the deposited file holds none of those codes.",
				             fix = "check the codes, and that the node makes them.")
			}
		}
		.dw_dbg("dw_run", sprintf("load: %s, %d rows", o, nrow(x)), d = d)
		frames[[o]] <- x
	}
	out <- dplyr::bind_rows(frames)
	.dw_msg("dw_run", sprintf("Loaded %d row(s) from %d file(s): %s", nrow(out), length(frames),
	                          paste(names(frames), collapse = ", ")), v = v)
	out
}

#' The rows a run of some indicators just made, read where they were written
#'
#' Not through [dw_use()]: in reviewer mode it would return the canonical
#' copy, not the rows just made.
#' @keywords internal
#' @noRd
.dw_run_fresh_rows <- function(p, sel, steps, v) {
	failed <- unique(vapply(Filter(function(r) !identical(r$status, "ok"), steps), `[[`, "", "node"))
	frames <- list()
	for (id in names(sel$nodes)) {
		info <- sel$nodes[[id]]
		if (info$mode != "codes" || id %in% failed) next
		n <- p$nodes[[id]]
		for (e in n$indicators) if (e$code %in% info$chosen) {
			f <- file.path(.dw_run_ctx$wrk, e$output)
			x <- tryCatch(as.data.frame(data.table::fread(f, showProgress = FALSE)), error = function(e) NULL)
			if (!is.null(x)) { frames[[f]] <- x; .dw_msg("dw_run", sprintf("Fresh rows of %s: %d, read from %s (the file just written)", e$code, nrow(x), f), v = v) }
		}
		if (length(info$shared)) for (e in n$compare) {
			f <- file.path(.dw_run_ctx$wrk, e$output)
			col <- if (is.null(e$indicator_col)) "INDICATOR" else e$indicator_col
			x <- tryCatch(as.data.frame(data.table::fread(f, showProgress = FALSE)), error = function(e) NULL)
			if (is.null(x) || !(col %in% names(x))) next
			x <- x[as.character(x[[col]]) %in% info$shared, , drop = FALSE]
			frames[[f]] <- x
			.dw_msg("dw_run", sprintf("Fresh rows of %s: %d, read from %s (the file just written)",
			                          paste(info$shared, collapse = ", "), nrow(x), f), v = v)
		}
	}
	if (!length(frames)) return(NULL)
	tryCatch(dplyr::bind_rows(frames), error = function(e) {
		.dw_msg("dw_run", "The fresh rows are in files whose columns do not bind into one frame; `rows` is a list of them, by file.", v = v)
		frames
	})
}

#' Clear the run: the selection, the log, the `log_message()` binding,
#' the working folder and the run state
#'
#' Called by `on.exit()` of the outermost run, whatever way it ends, and
#' before a quit (which runs no `on.exit()`). Doing it twice is harmless.
#' @keywords internal
#' @noRd
.dw_run_cleanup <- function() {
	ctx <- .dw_run_ctx
	if (!isTRUE(ctx$depth > 0)) return(invisible(NULL))
	if (!isTRUE(ctx$finished)) {
		at <- if (is.null(ctx$stopped_at)) "" else sprintf(" at %s", ctx$stopped_at)
		.dw_run_say(sprintf("%s dw_run() stopped%s: the error is raised again; the objects the steps made are in the global environment.",
		                    .dw_run_icons[["err"]], at), always = TRUE)
		if (!is.null(ctx$log_file)) .dw_run_say(paste(.dw_run_icons[["log"]], "Log saved to:", ctx$log_file), always = TRUE)
	}
	genv <- globalenv()
	if (isTRUE(ctx$bound_log_message) && exists("log_message", envir = genv, inherits = FALSE) &&
	    identical(get("log_message", envir = genv), ctx$log_fn)) {
		if (isTRUE(ctx$had_log_message)) assign("log_message", ctx$old_log_message, envir = genv)
		else rm(list = "log_message", envir = genv)
	}
	if (!is.null(ctx$log_con)) try(close(ctx$log_con), silent = TRUE)
	if (!is.null(ctx$old_run_dir)) {
		if (is.na(ctx$old_run_dir)) Sys.unsetenv("CSO_RUN_DIR") else Sys.setenv(CSO_RUN_DIR = ctx$old_run_dir)
	}
	# The run's folder is closed once its log is: run.json, then the copies.
	if (!is.null(ctx$run_record)) .dw_run_records_finish(ctx$run_record, v = !isTRUE(ctx$quiet))
	if (!is.null(ctx$old_wd)) try(setwd(ctx$old_wd), silent = TRUE)
	.dw_run_state_clear()
	seen <- ctx$scope_seen
	rm(list = ls(ctx, all.names = TRUE), envir = ctx)
	if (!is.null(seen)) ctx$scope_seen <- seen
	invisible(NULL)
}

#' `action = "export"`: run the steps, log, compare, give the verdict
#' @keywords internal
#' @noRd
.dw_run_export <- function(p, sel, b, call_txt, root, checkout, on_error, log_file, quit_on_failure, v, d,
                           rx = NULL, log_dir = NULL) {
	ctx <- .dw_run_ctx
	ic <- .dw_run_icons
	nested <- isTRUE(ctx$depth > 0)
	# Producer mode: a code made by shared steps, whether its node was named or
	# found through the register, would leave a partial file in the deposit.
	.dw_not_publisher("dw_run", "runs no code")
	if (identical(.dw_mode("dw_run"), "producer")) {
		shared <- unique(unlist(lapply(sel$nodes, `[[`, "shared"), use.names = FALSE))
		if (length(shared)) {
			at <- names(Filter(function(i) length(i$shared) > 0, sel$nodes))
			found <- intersect(shared, sel$found)
			node_call <- function(id) if (grepl("/", id, fixed = TRUE)) sprintf("sector = \"%s\", domain = \"%s\"", sub("/.*$", "", id), sub("^[^/]*/", "", id))
				else sprintf("sector = \"%s\"", id)
			many <- length(shared) > 1
			loads <- vapply(at, function(id) sub("^dw_run\\(", sprintf("dw_run(%s, ", node_call(id)),
			                                     .dw_run_call_txt(NULL, NULL, sel$nodes[[id]]$shared, "load")), "")
			.dw_run_stop(sprintf("In producer mode, %s cannot be made on %s own: %s made by a node's shared steps; nothing was run.",
			                     paste(shared, collapse = ", "), if (many) "their" else "its", if (many) "they are" else "it is"),
			             lines = c(sprintf("made by the shared steps of %s", paste(at, collapse = ", ")),
			                       if (length(found)) sprintf("found through the indicator register: %s", paste(found, collapse = ", "))),
			             why = "the filtered steps would write a file with only these codes over the full one in the canonical deposit (#462, D5).",
			             fix = sprintf("rerun %s in reviewer mode, which writes to the sandbox; read %s from the deposit, %s; or run the whole node, %s.",
			                           if (many) "them" else "it", if (many) "them" else "it", paste(loads, collapse = " and "),
			                           paste(sprintf("dw_run(%s)", vapply(at, node_call, "")), collapse = " and ")))
		}
	}
	wrk <- .dw_run_wrk()
	if (nested) {
		running <- c(ctx$stack, ctx$node)
		again <- intersect(names(Filter(function(i) i$mode != "setup", sel$nodes)), running)
		if (length(again)) {
			.dw_run_stop(sprintf("A dw_run() inside a step of %s runs %s again, which would never end; nothing was run.",
			                     ctx$node, paste(again, collapse = ", ")),
			             why = "a step that runs its own node runs itself again, and again.",
			             fix = "in the step, run other nodes only, or move the step out of the node.")
		}
		saved <- mget(c("node", "sector", "codes", "scope_domain", "stack"), envir = ctx, ifnotfound = list(NULL))
		ctx$stack <- running
		ctx$depth <- ctx$depth + 1L
		on.exit({
			for (k in names(saved)) assign(k, saved[[k]], envir = ctx)
			ctx$depth <- ctx$depth - 1L
			.dw_run_state_set_node(saved$node)
		}, add = TRUE)
	} else {
		ctx$depth <- 1L
		ctx$steps <- list()
		ctx$logged <- character(0)
		ctx$finished <- FALSE
		ctx$quiet <- !v
		ctx$wrk <- wrk
		ctx$root <- root
		ctx$report_dir <- NULL
		ctx$warn_from <- length(.dw_warn_state$log)
		on.exit(.dw_run_cleanup(), add = TRUE)
		.dw_run_state_activate()
		ctx$old_wd <- setwd(root)
		br <- .dw_run_global_str("repoBranch")
		cm <- .dw_run_global_str("repoCommit")
		if (is.na(br) || is.na(cm)) {
			git <- .dw_git_info(file.path(root, ".git"))
			if (is.na(br)) br <- git$branch
			if (is.na(cm) && !is.na(git$commit)) cm <- substr(git$commit, 1L, 7L)
		}
		user <- .dw_run_user()
		if (!isFALSE(log_file)) {
			dated <- is.null(log_file) && !is.null(log_dir)
			if (is.null(log_file)) {
				if (dated) {
					mode <- .dw_run_global_str("dw_mode")
					if (is.na(mode)) mode <- "local"
					run_dir <- .dw_run_folder(log_dir, names(sel$nodes), mode, if (nzchar(user)) user else "unknown")
					ctx$run_record <- list(records_dir = log_dir, dir = run_dir, started = Sys.time(), call = call_txt,
					                       nodes = names(sel$nodes), folders = .dw_run_data_folders(p$nodes[names(sel$nodes)]),
					                       mode = mode, user = user, branch = br, commit = cm)
				}
				log_file <- if (dated) file.path(run_dir, "log.txt")
					else file.path(root, "logs", sprintf("dw_run_%s_%s.txt",
					                                     .dw_run_safe_name(if (is.na(br)) "nobranch" else br),
					                                     .dw_run_safe_name(user)))
			} else if (!.dw_run_is_abs(log_file)) {
				log_file <- file.path(root, log_file)
			}
			dir.create(dirname(log_file), recursive = TRUE, showWarnings = FALSE)
			ctx$log_con <- file(log_file, open = "wt", encoding = "UTF-8")
			ctx$log_file <- log_file
			# A run with a folder of its own keeps its reports there: compare/.
			if (dated) ctx$report_dir <- file.path(dirname(log_file), "compare")
			# Warnings with a code are added to warnings.jsonl there (#602), by
			# this session and by any program a step starts.
			if (dated) {
				ctx$old_run_dir <- Sys.getenv("CSO_RUN_DIR", unset = NA)
				Sys.setenv(CSO_RUN_DIR = normalizePath(run_dir, winslash = "/"))
			}
		}
		# The run's own log_message(), whatever is there: a project conductor's,
		# left from a run that has ended, writes to a closed log, and R gives
		# that log's connection number to the next file it opens, so its lines
		# would go into another file. What was there is put back at the end.
		genv <- globalenv()
		ctx$had_log_message <- exists("log_message", envir = genv, inherits = FALSE)
		if (ctx$had_log_message) ctx$old_log_message <- get("log_message", envir = genv, inherits = FALSE)
		ctx$log_fn <- .dw_run_log_message
		assign("log_message", ctx$log_fn, envir = genv)
		ctx$bound_log_message <- TRUE
		.dw_run_say(sprintf("%s Starting %s", ic[["start"]], call_txt), always = TRUE)
		mode <- .dw_run_global_str("dw_mode")
		.dw_run_say(sprintf("Branch: %s | Commit: %s | User: %s | Mode: %s | R: %s | Plan: %s",
		                    if (is.na(br)) "unknown" else br, if (is.na(cm)) "unknown" else cm,
		                    user, if (is.na(mode)) "not set" else mode, getRversion(), p$file))
		if (!is.null(checkout$note)) .dw_run_say(paste(ic[["info"]], "Note:", checkout$note))
	}
	mine <- integer(0)
	own_failed <- character(0); child_failed <- character(0); finish_ran <- character(0)
	last_node <- ""
	for (r in b$rows) {
		n <- p$nodes[[r$node]]
		if (!identical(r$node, last_node)) {
			.dw_run_say(sprintf("=== %s %s ===", if (is.null(n$domain)) "Sector" else "Domain", r$node))
			last_node <- r$node
		}
		skip <- if (r$node %in% own_failed) "an earlier step of this node failed"
			else if (!is.null(n$parent) && n$parent %in% own_failed) sprintf("a step of %s failed", n$parent)
			else if (r$kind == "finish" && r$node %in% child_failed) "a domain of this sector failed"
			else if (isTRUE(r$after_finish) && !(r$node %in% finish_ran)) "its finish did not run"
			else NULL
		row <- c(r[c("node", "kind", "step", "code", "output")], list(indicators = r$indicators, status = "skipped",
		         duration_s = NA_real_, message = if (is.null(skip)) NA_character_ else skip))
		i <- length(ctx$steps) + 1L
		ctx$steps[[i]] <- row
		mine <- c(mine, i)
		if (!is.null(skip)) {
			.dw_run_say(sprintf("   skipped %s %s: %s", r$kind, .dw_run_row_txt(r), skip))
			next
		}
		ctx$node <- r$node; ctx$sector <- r$sector; ctx$codes <- r$indicators; ctx$scope_domain <- r$scope_domain
		.dw_run_state_set_node(r$node)
		ctx$steps[[i]]$status <- "running"
		res <- if (r$kind == "compare") {
			.dw_run_exec(r$output, function() .dw_run_log_compare(r$node, r$output, r$cmp, r$indicators, v, d),
			             on_error, lines = FALSE)
		} else {
			file <- r$file
			.dw_run_exec(r$step, function() source(file, local = globalenv()), on_error)
		}
		if (res$ok && r$kind == "indicator") {
			res2 <- .dw_run_exec(r$output, function() .dw_run_log_compare(r$node, r$output, r$cmp, NULL, v, d),
			                     on_error, lines = FALSE)
			if (!res2$ok) res <- res2
		}
		ctx$steps[[i]]$status <- if (res$ok) "ok" else "error"
		ctx$steps[[i]]$duration_s <- res$duration_s
		ctx$steps[[i]]$message <- res$message
		if (!res$ok) {
			own_failed <- c(own_failed, r$node)
			if (!is.null(n$parent)) child_failed <- c(child_failed, n$parent)
		} else if (r$kind == "finish") {
			finish_ran <- c(finish_ran, r$node)
		}
	}
	ctx$node <- NULL; ctx$codes <- NULL; ctx$sector <- NULL; ctx$scope_domain <- NULL
	.dw_run_state_set_node(NULL)
	to_df <- function(rows) {
		if (!length(rows)) return(data.frame(order = integer(0), node = character(0), kind = character(0),
		                                     step = character(0), code = character(0), indicators = character(0),
		                                     output = character(0), status = character(0), duration_s = numeric(0),
		                                     message = character(0), stringsAsFactors = FALSE))
		chr <- function(k) vapply(rows, function(r) { x <- r[[k]]; if (is.null(x) || !length(x)) NA_character_ else paste(x, collapse = ", ") }, "")
		data.frame(order = seq_along(rows), node = chr("node"), kind = chr("kind"), step = chr("step"), code = chr("code"),
		           indicators = chr("indicators"), output = chr("output"), status = chr("status"),
		           duration_s = vapply(rows, function(r) as.numeric(r$duration_s), 0), message = chr("message"),
		           stringsAsFactors = FALSE)
	}
	if (nested) {
		return(invisible(list(call = call_txt, action = "export", nested = TRUE,
		                      steps = to_df(ctx$steps[mine]), verdict = NULL)))
	}
	vv <- .dw_run_verdicts(ctx$steps)
	rows <- if (sel$type == "indicator") .dw_run_fresh_rows(p, sel, ctx$steps, v) else NULL
	warns <- .dw_run_warn_counts(rx)
	.dw_run_say_verdict(vv, c(b$notes, if (exists(".dw_manifests_waiting", mode = "function")) .dw_manifests_waiting()), warns)
	recs <- lapply(stats::setNames(vv$nodes$node, vv$nodes$node), .dw_run_state_read)
	# One sector ran: the project profile's run summary, as the project
	# conductor writes it, from its globals set to this run's records.
	ran <- unique(vapply(Filter(function(r) !identical(r$status, "skipped"), ctx$steps), function(r) sub("/.*$", "", r$node), ""))
	if (length(ran) == 1L && exists("dw_run_summary", envir = globalenv(), mode = "function")) {
		st <- .dw_run_state_read()
		genv <- globalenv()
		set <- list(dw_created_files = as.character(vapply(st$outputs, `[[`, "", "path")),
		            dw_output_records = st$outputs, dw_compare_log = st$comparisons, dw_repro_problems = st$problems)
		for (k in names(set)) if (exists(k, envir = genv, inherits = FALSE)) assign(k, set[[k]], envir = genv)
		js <- tryCatch(get("dw_run_summary", envir = genv)(ran),
		               error = function(e) { .dw_run_say(paste(ic[["warn"]], "run-summary JSON failed for", ran, "--", conditionMessage(e)), always = TRUE); NULL })
		if (!is.null(js)) .dw_run_say(paste(ic[["json"]], "Run summary JSON:", js))
	}
	if (!is.null(ctx$run_record)) .dw_run_say_files(ctx$run_record$dir)
	if (!is.null(ctx$log_file)) .dw_run_say(paste(ic[["log"]], "Log saved to:", ctx$log_file), always = TRUE)
	res <- list(call = call_txt, action = "export", nested = FALSE, steps = to_df(ctx$steps),
	            nodes = vv$nodes, exempt = vv$exempt, records = recs,
	            warnings = warns,
	            verdict = vv$verdict, rows = rows, notes = b$notes,
	            log_file = if (is.null(ctx$log_file)) NULL else ctx$log_file)
	if (!is.null(ctx$run_record)) {
		ctx$run_record$verdict <- vv$verdict
		ctx$run_record$node_verdicts <- vv$nodes
		ctx$run_record$steps <- res$steps
	}
	ctx$finished <- TRUE
	.dw_run_cleanup()
	if (.dw_run_should_quit(vv$verdict, quit_on_failure, nested = FALSE)) .dw_run_quit(1L)
	invisible(res)
}

#' The call, as text, for the lines
#' @keywords internal
#' @noRd
.dw_run_call_txt <- function(sector, domain, indicator, action) {
	one <- function(k, x) if (is.null(x)) NULL else if (length(x) == 1) sprintf('%s = "%s"', k, x)
		else sprintf("%s = c(%s)", k, .dw_run_q(x))
	a <- c(one("sector", sector), one("domain", domain), one("indicator", indicator),
	       if (action != "export") sprintf('action = "%s"', action))
	sprintf("dw_run(%s)", paste(a, collapse = ", "))
}

# ============================================================================
# The public functions
# ============================================================================

#' Run any part of the pipeline from the run plan
#'
#' One function for every level of a repository's pipeline: the whole of
#' it, one sector, one domain of a sector, some indicators, or one
#' indicator, the same way at each level, in RStudio or unattended. It runs
#' what the run plan (`run_plan.yml`) lists for the selection, logs and
#' compares the outputs the plan names, and gives a verdict for each node
#' (a sector, or a domain of one) and for the run. It can also read what
#' was deposited instead of running (`action = "load"`), and list what a
#' call would run without running it (`action = "plan"`). It is the
#' function that will replace the project conductor's `run_r()` lines.
#'
#' @section The plan file:
#' The plan is a YAML file whose paths are relative to the repository
#' root: `code_root` (default the root itself), and `sectors:`, a map of
#' nodes. A node has up to five parts, and a sector may also have
#' `domains:`, a map of nodes of its own:
#' * `setup`: scripts that run whenever anything under the node runs;
#' * `steps`: the node's own work (multi-indicator scripts, or an existing
#'   sector conductor as one step);
#' * `indicators`: one entry per per-indicator script,
#'   `{code: , script: , output: }`, run in list order; `needs` names codes
#'   of the same node that must run first; `reference`, `by` and the other
#'   settings of a `compare:` entry, when the output is to be compared too;
#' * `finish`: the assembly, after a full run of the node, only if no domain
#'   of it failed;
#' * `compare`: the outputs `dw_run()` logs and compares itself after the
#'   node has run, each `{output: , reference: , by: }`, optionally with
#'   `numeric_value_cols`, `value_cols`, `tol`, `label` and
#'   `indicator_col`. `report: true` also writes the detailed report of the
#'   comparison ([dw_compare()]'s `report = TRUE`) as `<label>_compare.md`,
#'   in the folder `compare` beside the run log, under the output's own
#'   folder, with the rows that differ in CSV files beside it; `unit_col`,
#'   `base_units` or `base_units_pattern`, `group_col`, `level_names` and
#'   `max_lines` are its settings, as in [dw_log_compare()]. Each run
#'   replaces those files; `refresh: false` keeps a report that is there.
#'   Nothing is replaced when the profile's `dw_records_dir` gives each
#'   run a folder of its own (see `log_file`): the reports of a run are
#'   then kept in that folder, in `compare/`.
#'
#' Steps and scripts are relative to `code_root`; outputs to the
#' working-data root ([dw_root()] `"wrk"`). `reference: canonical` is the
#' same output in the canonical deposit (`teamsWrkDataCanonical`); another
#' relative path is taken from that root, an absolute one as it is. A node
#' that says `selects: indicators` has steps that read
#' [dw_run_indicators()] and make only the codes asked for, so those codes
#' can be selected one or several at a time. The toolkit's template is
#' `templates/metadata/run_plan.yml`.
#'
#' @section What runs:
#' \tabular{ll}{
#'   Selection \tab Runs \cr
#'   whole \tab every sector, in plan order \cr
#'   sector \tab its `setup`, `steps` and `indicators`, each domain in order,
#'     its `finish` (if no domain failed), its `compare` \cr
#'   domain \tab the sector's `setup`, then the domain's `setup`, `steps`,
#'     `indicators`, `finish` and `compare` \cr
#'   an indicator with its own script \tab the `setup` of its sector and
#'     domain, the scripts of its `needs`, then its script; no `finish` \cr
#'   an indicator made by shared steps \tab the sector's `setup`, then the
#'     node's `setup` and `steps`, with [dw_run_indicators()] giving the
#'     codes; no `finish`; the `compare` entries for those codes only \cr
#' }
#' Several values of one argument run node by node: each node's `setup`
#' runs once. Steps run with [source()] in the global environment, as the
#' project conductor runs its sector conductors, from the repository root.
#' After an `export` of some indicators, the result holds their fresh rows,
#' read from the files just written, not through [dw_use()], which in
#' reviewer mode would return the canonical copy.
#'
#' @section What stops a run before it starts:
#' * the project profile is not loaded (`projectFolder` is not set);
#' * the checkout moved since the project profile was sourced: its
#'   `repoBranch` and `repoCommit` against the checkout now (`export` and
#'   `plan`; a profile that sets neither gets a note, and the check is
#'   skipped);
#' * a plan error: the file is missing or not valid YAML, a step or script
#'   is missing or is not an `.R` file (a `.do` file is refused for now),
#'   two siblings share a name, a code is listed twice, a `needs` code is
#'   not an earlier indicator of the same node, a `compare` entry has no
#'   `output`, `reference` or `by`, a key is unknown, an output is absolute
#'   or goes up a folder (`..`), a `label` is a path, or a sector's name is
#'   `.` or `..` or holds a slash or a backslash;
#' * a selection the plan cannot run: a sector or domain the plan does not
#'   list; `domain` without `sector`; a code that is neither a
#'   per-indicator script nor made by the steps of a node that says
#'   `selects: indicators`, whose node neither the register (below) nor
#'   the `sector` and `domain` named can tell, or that the register puts in
#'   a sector the plan does not list or outside the sectors and domains
#'   asked for (the message names the node and the calls that work: the
#'   whole node, or `action = "load"`);
#' * in producer mode, a code made by a node's shared steps, whether its
#'   node was named or found through the register: the filtered steps would
#'   write a partial file into the canonical deposit (the message gives the
#'   calls that work: reviewer mode, `action = "load"`, or the whole node);
#' * the indicator register (below): a broken schema, or findings of a kind
#'   that stops.
#'
#' @section The indicator register:
#' When the plan's folder, or its `_system/`, holds `register/`, the
#' indicator register that
#' [dw_indicator_register()] reads, `dw_run()` reads it too, before anything
#' runs; a plan with neither runs on the plan alone. Each
#' kind of finding is a warning, one per kind, unless the schema's
#' `enforcement:` sets the kind to `error`, or `strict = TRUE` makes every
#' kind an error for this call: then the run stops before it starts, with
#' one error of class `dw_register_error` that carries the findings. A
#' broken schema always stops. The register is checked against the plan
#' too (`plan_register` findings): a code the plan lists under another
#' sector or domain than the register (for running, the plan wins), an
#' `active` code that no node of the plan makes, a `domain` that is not in
#' the plan, and one output file listed by two nodes.
#'
#' The register also says which sector, and domain, makes each code, so
#' `dw_run(indicator = "<code>")` finds the node of a code made by shared
#' steps without `sector`: its domain's node, when the register gives it a
#' domain the plan has; else the node of its sector that says
#' `selects: indicators` (two such nodes stop the run: give the code its
#' domain). The node found must say `selects: indicators`; otherwise the
#' run stops with the calls that work, as for a node named.
#'
#' `export` and `plan` raise the findings; `load`, and a `dw_run()` inside
#' a step, read the register without raising them. An `export` counts the
#' warnings by kind in its result (`warnings`) and on the line after its
#' run summary; they do not change the verdict.
#'
#' @section The records of a run:
#' With `dw_records_dir` set in the project profile, the folder of a run
#' holds `log.txt` (the run log), `compare/` (the reports of its
#' comparisons), and, written when the run ends, `run.json`: the run's
#' name, when it began and ended (UTC), the call, the nodes, the mode, the
#' user, the branch and commit, the toolkit version, every file [dw_use()]
#' read (`inputs`, also in `inputs.jsonl`) and every file fetched or read
#' from a frozen copy (`fetches`, also in `fetches.jsonl`), both also at the
#' end of the log, the verdict
#' (`STOPPED` for a run an error ended), the steps with their status and
#' time, and every other file of the folder with its SHA-256. The run's
#' folder also gets `records/<folder>/manifest.yml` and
#' `records/<folder>/review.yml`, copies of the files
#' `<dw_records_dir>/<folder>/` has when the run ends (`review.yml` is the
#' file a reviewer's [dw_save()] keeps), and of `reads.yml`, `produced.yml`,
#' `report_producer.md` and `report_reviewer.md` when they are there. `<folder>` is each folder of the
#' working data the run writes to: the sector's own, and the first folder
#' of every output the plan lists for the nodes that ran, since a sector
#' may write into a folder of another name. `run.json` lists them as
#' `folders`.
#'
#' The folder of a producer's run is then copied to the shared stores: the
#' same path as under the repository root, under `teamsFolderCanonical`, and
#' under `dwZDrive` when `dw_z_available` is `TRUE`. Run folders are only
#' added. A store that already has a run's folder keeps it as it is, and a
#' store that lacks the folders of earlier finished producer runs of the
#' sector gets them too, so a store that could not be reached is brought up
#' to date by the next run that reaches it. A run is finished when its
#' `run.json` reads, with the time it ended: a run whose `run.json` a crash
#' cut short is not copied. The run also copies the `manifest.yml` of each
#' of its folders in place of the store's copy, under another name first
#' and then renamed, so a store never holds half a manifest. A
#' reviewer's run copies nothing to the stores, as `dw_save()` writes
#' nothing there in reviewer mode. A copy that fails is said and stops nothing. `dw_records_mirror <- FALSE`
#' in the profile keeps the records in the repository only, and a records
#' folder outside the repository is not copied.
#'
#' @section The console, the log and the verdict:
#' Each step prints `[time] ` and `Running <step>`, then
#' `Completed <step> | Duration` or `Error in <step> | Message`, marked with
#' the icons of "Reading the console" in the handbook, each node a heading
#' line, and the run a start line. The lines go to the console with
#' [message()] and to the run log. While a run is on, the run binds its own
#' `log_message()` in the global environment, so scripts that call it, and
#' [dw_log_output()] and [dw_log_compare()], write into the run log. A
#' `log_message()` that was there before, such as the one a project
#' conductor left when it ended, is put back at the end.
#'
#' The verdict, for each node and for the run, is the worst of four:
#' * errors: a step failed;
#' * differs: a comparison found added, removed or changed rows;
#' * unverified: a comparison could not be made, or the node ran and
#'   logged no output, or logged an output that it did not compare;
#' * clean: every output that was logged was compared, and none differs.
#'
#' An output counts as compared when a comparison read that file, or, for a
#' comparison of a data frame, has the file's name as its `label`. A
#' per-indicator output also counts as compared when its node's assembled
#' file, an output of the node's `compare:` block, was compared on the run.
#' An output logged with `dw_log_output(compare = FALSE)`, whose `note` says
#' why, is not compared on purpose: it does not count against its node, and
#' the summary lists it with its note. A node must still compare at least
#' one output to be clean.
#'
#' A `dw_run()` called inside a step uses the run's log and records, gives
#' no verdict and never quits. Whatever way a run ends, the selection and
#' the log connection are cleared and `log_message()` is put back as it
#' was, so a later [source()] of a step never inherits a selection. When
#' one sector ran and the project profile defines `dw_run_summary()`, it is
#' called, after the profile's four record globals (those it created) are
#' set to this run's records.
#'
#' @param sector,domain,indicator Character or `NULL`. The selection: one
#'   value or several each, and `NULL` for everything. `domain` needs
#'   `sector`, unless `indicator` finds it. `dw_run()` never reads the
#'   selection from environment variables.
#' @param action One of `"export"` (the default: run the selection),
#'   `"load"` (run nothing; read the selection's deposited outputs with
#'   [dw_use()]: a node's `compare:` outputs, or else its per-indicator
#'   outputs, and for some codes only their rows; write nothing) or
#'   `"plan"` (the dry run: check, print the steps `export` would run, run
#'   nothing).
#' @param on_error `"stop"` (the default in an interactive session) logs a
#'   failed step's error, then raises it again, so [traceback()] works and
#'   the objects the steps made are still in the session. `"continue"`
#'   (the default otherwise) writes the error and its call stack into the
#'   log, ends that node, and goes on with the next domain or sector.
#' @param plan Character or `NULL`. The plan file. `NULL` takes the project
#'   profile's `dw_run_plan`, else `run_plan.yml` in the repository root
#'   (`projectFolder`); a relative path is taken from that root.
#' @param strict Logical. Default `FALSE`: the indicator register's findings
#'   warn, except the kinds its schema's `enforcement:` sets to `error`.
#'   `TRUE` makes every finding an error, for this call only, so any finding
#'   stops an `export` or a `plan` before anything runs.
#' @param log_file `NULL` (the default) writes the run log to
#'   `logs/dw_run_<branch>_<user>.txt` under the repository root, a
#'   different name from the project conductor's `dw_run_log_...`, and each
#'   run replaces the one before it. When the project profile sets
#'   `dw_records_dir` (a folder; a relative path is taken from the
#'   repository root), `NULL` gives each run a folder of its own instead:
#'   `<dw_records_dir>/<sector>/runs/<run>/` for a run of one sector and
#'   `<dw_records_dir>/_all/runs/<run>/` for a run of more than one, where
#'   `<run>` is the time the run began (UTC), the mode and the user, as in
#'   `20261226T152937Z_reviewer_alice`. See the section "The records of a
#'   run". A path names the log, and `FALSE` writes none; neither makes a
#'   folder for the run.
#' @param quit_on_failure Logical. Default `!interactive()`. When `TRUE`, an
#'   `export` whose verdict is not clean ends R with exit status 1, so a
#'   scheduled task or CI can tell; only when R is not interactive, never
#'   in a nested call.
#' @param verbose Logical or `NULL`. Show the run's lines and the plan on
#'   the console. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   see [dw_verbosity()]. With `FALSE`, errors and the verdict still show,
#'   and the log gets every line.
#' @param debug Logical or `NULL`. Show internal troubleshooting detail.
#'   `NULL` (default) inherits `getOption("dw.debug", FALSE)`; implies
#'   `verbose`. See [dw_verbosity()].
#'
#' @return
#' * `export`: invisibly, a list with `call`, `steps` (a data frame: each
#'   step's `node`, `kind`, `step`, `code`, `indicators`, `output`,
#'   `status` (`"ok"`, `"error"` or `"skipped"`), `duration_s` and
#'   `message`), `nodes` (each node's `verdict`, its counts of outputs,
#'   comparisons, `uncompared` outputs, `exempt` outputs (logged with
#'   `dw_log_output(compare = FALSE)` and not compared), differing
#'   comparisons and problems, and `reason`), `exempt` (each exempt output's
#'   `node`, `file`, `path` and `note`),
#'   `records` (each node's outputs, comparisons and problems, as
#'   [dw_log_output()] and [dw_log_compare()] keep them), `warnings` (the
#'   indicator register's warnings, counted by kind: a named integer with
#'   every kind; empty when the plan's folder has no register),
#'   `verdict` (`"clean"`, `"differs"`, `"unverified"` or `"errors"`),
#'   `rows` (for a run of some indicators, their fresh rows; otherwise
#'   `NULL`), `notes` and `log_file`. A nested call returns `call`, `steps`
#'   and `verdict = NULL`.
#' * `load`: one data frame, the rows read.
#' * `plan`: invisibly, a data frame of the steps `export` would run, in
#'   order: `order`, `node`, `kind`, `step`, `code`, `indicators`, `output`
#'   and `reference`.
#'
#' @section Errors:
#' Everything that stops a run before it starts (above) stops with a
#' `[cso_toolkit.dw_run]` envelope, and so does an argument that is not
#' what it should be; the register's findings that stop come as one error
#' of class `dw_register_error`, with the findings in `$findings`.
#' `action = "check"` is not available yet (#462).
#'
#' @seealso [dw_run_indicators()] and [dw_run_scope()], which a step reads;
#'   [dw_log_output()] and [dw_log_compare()], the run's records;
#'   [dw_indicator_register()], the register next to the plan;
#'   [dw_use()], which `action = "load"` reads with.
#' @family run
#' @examples
#' # A repository with one sector, gn, in a temporary folder: a step that
#' # writes gn/dw_gn.csv, and a plan that compares it with the deposit.
#' root <- tempfile("dw_run_")
#' dir.create(file.path(root, "codes", "gn"), recursive = TRUE)
#' writeLines(c(
#'   "code_root: codes",
#'   "sectors:",
#'   "  gn:",
#'   "    steps: [gn/01_gn_make.R]",
#'   "    compare:",
#'   "      - {output: gn/dw_gn.csv, reference: canonical, by: [REF_AREA]}"),
#'   file.path(root, "run_plan.yml"))
#' writeLines(c(
#'   "x <- data.frame(REF_AREA = c('AAA', 'BBB'), OBS_VALUE = c(1, 2))",
#'   "dir.create(file.path(dw_root('wrk'), 'gn'), showWarnings = FALSE)",
#'   "utils::write.csv(x, file.path(dw_root('wrk'), 'gn', 'dw_gn.csv'), row.names = FALSE)"),
#'   file.path(root, "codes", "gn", "01_gn_make.R"))
#'
#' # What a project profile sets: the repository root, the mode, and a
#' # reviewer's working-data roots (the sandbox, and the canonical deposit)
#' projectFolder <- root
#' dw_mode <- "reviewer"
#' teamsWrkData <- file.path(root, "sandbox")
#' teamsWrkDataCanonical <- file.path(root, "deposit")
#' dir.create(teamsWrkData)
#' dir.create(file.path(teamsWrkDataCanonical, "gn"), recursive = TRUE)
#' utils::write.csv(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 2)),
#'                  file.path(teamsWrkDataCanonical, "gn", "dw_gn.csv"), row.names = FALSE)
#'
#' # The dry run: what dw_run(sector = "gn") would run
#' dw_run(sector = "gn", action = "plan")
#'
#' # The run: the step, then the comparison with the deposit
#' res <- dw_run(sector = "gn", on_error = "continue", log_file = FALSE,
#'               quit_on_failure = FALSE)
#' res$verdict
#' res$nodes
#'
#' # Read what was deposited, running nothing: in reviewer mode, dw_use()
#' # reads the canonical copy of a sandbox path
#' dw_run(sector = "gn", action = "load")
#'
#' rm(projectFolder, dw_mode, teamsWrkData, teamsWrkDataCanonical)
#' unlink(root, recursive = TRUE)
#' @export
dw_run <- function(sector = NULL, domain = NULL, indicator = NULL,
                   action = c("export", "load", "plan"),
                   on_error = if (interactive()) "stop" else "continue",
                   plan = NULL, strict = FALSE, log_file = NULL, quit_on_failure = !interactive(),
                   verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	action <- .dw_run_args(action, on_error, log_file, quit_on_failure, strict)
	sector <- .dw_run_arg_names(sector, "sector")
	domain <- .dw_run_arg_names(domain, "domain")
	indicator <- .dw_run_arg_names(indicator, "indicator")
	root <- .dw_run_root()
	nested <- isTRUE(.dw_run_ctx$depth > 0)
	plan_file <- .dw_run_plan_file(plan, root)
	log_dir <- .dw_run_records_dir(root)
	.dw_dbg("dw_run", "root=", root, " | plan=", plan_file, " | action=", action, " | nested=", nested, d = d)
	checkout <- if (action == "load" || nested) list(status = "skipped", branch = NA_character_, note = NULL)
		else .dw_run_checkout(root)
	.dw_dbg("dw_run", "checkout: ", checkout$status, d = d)
	p <- .dw_run_plan_load(plan_file, root)
	rx <- .dw_run_register(p, root, strict, raise = action != "load" && !nested, d)
	sel <- .dw_run_select(p, sector, domain, indicator, action, codes = if (is.null(rx)) NULL else .dw_register_codes(rx))
	.dw_dbg("dw_run", "selection: ", sel$type, " | nodes: ",
	        paste(sprintf("%s (%s)", names(sel$nodes), vapply(sel$nodes, `[[`, "", "mode")), collapse = ", "),
	        if (length(sel$found)) paste0(" | found through the register: ", paste(sel$found, collapse = ", ")) else "", d = d)
	call_txt <- .dw_run_call_txt(sector, domain, indicator, action)
	if (action == "load") return(.dw_run_load(p, sel, v, d))
	b <- .dw_run_build(p, sel)
	if (action == "plan") return(.dw_run_show_plan(b, call_txt, p, checkout, v))
	.dw_run_export(p, sel, b, call_txt, root, checkout, on_error, log_file, quit_on_failure, v, d, rx,
	               log_dir = log_dir)
}

#' The indicator codes a run asks a step for
#'
#' For a step that `dw_run()` runs: the codes it is asked to make, so that
#' a step that supports it keeps only those rows. A node says in the plan
#' that its steps do this (`selects: indicators`).
#'
#' Inside a run, it returns the codes selected for the node that is running
#' (`NULL` when the whole node runs, so the step makes every code). While a
#' per-indicator script runs, it returns that script's own code. Outside a
#' run it returns `NULL`, so a step sourced by hand makes everything, and
#' never a partial file from a selection left behind.
#'
#' @param verbose Logical or `NULL`. Accepted for the toolkit's convention;
#'   nothing is printed. `NULL` (default) inherits
#'   `getOption("dw.verbose", TRUE)`. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show the node and the codes. `NULL`
#'   (default) inherits `getOption("dw.debug", FALSE)`. See
#'   [dw_verbosity()].
#'
#' @return Character, the codes; or `NULL` for every code.
#'
#' @seealso [dw_run()], which sets the selection; [dw_run_scope()], the
#'   whole selection, with its bridge for sector conductors.
#' @family run
#' @examples
#' # Outside a run: NULL, every code
#' dw_run_indicators()
#'
#' # A step of a node that says `selects: indicators` keeps the codes asked for
#' x <- data.frame(INDICATOR = c("XX_A", "XX_B"), OBS_VALUE = c(1, 2))
#' codes <- dw_run_indicators()
#' if (!is.null(codes)) x <- x[x$INDICATOR %in% codes, ]
#' nrow(x)
#' @export
dw_run_indicators <- function(verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug); d <- vd$d
	ctx <- .dw_run_ctx
	if (!isTRUE(ctx$depth > 0) || is.null(ctx$node)) {
		.dw_dbg("dw_run_indicators", "not in a dw_run() step: NULL (every code)", d = d)
		return(NULL)
	}
	codes <- ctx$codes
	.dw_dbg("dw_run_indicators", "node ", ctx$node, ": ", if (is.null(codes)) "NULL (every code)" else paste(codes, collapse = ", "), d = d)
	codes
}

#' The scope a run gives a step: sector, domains and indicators
#'
#' The one accessor for the run scope of DW-Production #447, so that a
#' sector conductor written against it works the same whether it runs on
#' its own or as a node's step under [dw_run()].
#'
#' Inside a run, it returns the selection as it applies to the node that is
#' running: its `sector`; `domain`, the domains of that sector that run
#' (`NULL` when the whole sector runs; a domain's own name in a domain's
#' steps); and `indicator`, as [dw_run_indicators()] gives it.
#'
#' Outside a run, it is the bridge for sector conductors that adopt #447
#' before [dw_run()]: `domain` and `indicator` come from the environment
#' variables `DW_SCOPE_DOMAINS` and `DW_SCOPE_INDICATORS` (comma-separated;
#' empty or unset means `NULL`), and `sector` is `NULL` (a sector conductor
#' knows its own). The first time it reads a set of values in a session, it
#' says so in a message: a variable set and forgotten would scope a later
#' run of a sector conductor. [dw_run()] itself never reads them.
#'
#' @param verbose Logical or `NULL`. Show the message that says the scope
#'   came from the environment. `NULL` (default) inherits
#'   `getOption("dw.verbose", TRUE)`. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show where the scope came from. `NULL`
#'   (default) inherits `getOption("dw.debug", FALSE)`; implies `verbose`.
#'   See [dw_verbosity()].
#'
#' @return A list with `sector`, `domain` and `indicator`, each character or
#'   `NULL`; `NULL` means everything.
#'
#' @seealso [dw_run()]; [dw_run_indicators()];
#'   [dw_log_compare()], whose `indicators` takes `dw_run_scope()$indicator`.
#' @family run
#' @examples
#' # Outside a run, a sector conductor reads the scope from the environment
#' old <- Sys.getenv(c("DW_SCOPE_DOMAINS", "DW_SCOPE_INDICATORS"), unset = NA)
#' Sys.setenv(DW_SCOPE_DOMAINS = "iod", DW_SCOPE_INDICATORS = "")
#' scope <- dw_run_scope()
#' scope$domain
#' is.null(scope$indicator)
#'
#' # Put the environment back
#' for (k in names(old)) {
#'   if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k]))
#' }
#' @export
dw_run_scope <- function(verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	ctx <- .dw_run_ctx
	if (isTRUE(ctx$depth > 0) && !is.null(ctx$node)) {
		.dw_dbg("dw_run_scope", "inside dw_run(), node ", ctx$node, d = d)
		return(list(sector = ctx$sector, domain = ctx$scope_domain, indicator = ctx$codes))
	}
	read <- function(var) {
		x <- trimws(strsplit(Sys.getenv(var, ""), ",", fixed = TRUE)[[1]])
		x <- unique(x[nzchar(x)])
		if (length(x)) x else NULL
	}
	dom <- read("DW_SCOPE_DOMAINS")
	ind <- read("DW_SCOPE_INDICATORS")
	key <- paste(paste(dom, collapse = ","), paste(ind, collapse = ","), sep = "|")
	if (!(key %in% ctx$scope_seen)) {
		ctx$scope_seen <- c(ctx$scope_seen, key)
		show <- function(x) if (is.null(x)) "(empty: everything)" else sprintf('"%s"', paste(x, collapse = ","))
		.dw_msg("dw_run_scope", sprintf(paste0("Outside a dw_run() call, the scope comes from the environment: ",
		                                       "DW_SCOPE_DOMAINS = %s, DW_SCOPE_INDICATORS = %s. A variable set and forgotten ",
		                                       "scopes every later run of a sector conductor; dw_run() itself never reads them."),
		                                show(dom), show(ind)), v = v)
	}
	.dw_dbg("dw_run_scope", "from DW_SCOPE_DOMAINS and DW_SCOPE_INDICATORS", d = d)
	list(sector = NULL, domain = dom, indicator = ind)
}
