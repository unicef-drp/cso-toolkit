#-------------------------------------------------------------------
# 00_functions/dw_io.R
# Toolkit version: 0.25.0
# Purpose: Uniform read/write helpers for DW-Production R scripts.
# Auto-dispatch by file extension; supports every IO form the
# sector scripts currently use; enforces the reviewer/producer
# contract for writes; mirrors canonical writes to Z: AND
# Teams ( >= 1 required in producer mode); reviewer reads are
# network-first to prevent stale-local-cache provenance gaps.
#
# Mode is a SESSION property only -- set by `dw_mode` in
# ~/.config/user_config.yml and read by profile_DW-Production.R. It is
# NOT a per-call argument on dw_save/dw_use. Path globals (teamsWrkData,
# teamsRawData, dwWrkData, etc.) are already mode-aware in the profile;
# the helpers below resolve through them.
#
# Public entry points:
# dw_save(x, path|name, ..., isid = NULL, metadata = NULL,
# overwrite = FALSE, takeover = FALSE) # <- overwrite default flipped in v0.4.0
#   (takeover: multi-producer projects only; see dw_project.R)
# dw_use(path|name, ..., as = "tibble")
# dw_compare(current, reference, by, value_cols, ...)
# dw_resolve_path(name, sector, kind, vintage)
# dw_is_canonical(path)
# dw_verify_z(path, compare = "size" | "sha256")
# dw_merge(x, using, by, how)
# dw_toolkit_version() # <- new in v0.4.0
# dw_collaboration() # <- project collaboration model (cso_project.yml)
#
# Added: 2026-05-23 (reviewer-mode audit).
# v0.4.0 (2026-05-26): mode-contract tightening per issue #14 -- 
# producer dw_save writes to Z: + Teams ( >= 1 required); reviewer
# dw_use reads network-first; overwrite default flipped to FALSE.
#
# Auto-sourced by the profile via `dwFunct`; no per-script source()
# needed.
#-------------------------------------------------------------------

# ============================================================================
# Helpers
# ============================================================================

#' Null/NA coalescing operator
#'
#' Returns `b` when `a` is `NULL` or a length-1 `NA`; otherwise returns `a`.
#'
#' @param a Value to test.
#' @param b Fallback returned when `a` is `NULL` or scalar `NA`.
#'
#' @return Either `a` or `b`.
#'
#' @keywords internal
#' @noRd
`%||%` <- function(a, b) if (is.null(a) || (length(a) == 1 && is.na(a))) b else a

#' Ensure an optional package is installed
#'
#' Wrapper around `requireNamespace()` that emits a uniform install hint when
#' the package is missing. Internal helper used by every format-specific
#' branch of [dw_save()] / [dw_use()].
#'
#' @param pkg Character. Package name.
#'
#' @return Invisibly, `TRUE`. Stops if the package is not installed.
#'
#' @keywords internal
#' @noRd
# ============================================================================
# Verbosity convention (toolkit-wide)
# ============================================================================
# Two on-screen levels, with global defaults that any call can override:
#   verbose (default TRUE)  -- high-level progress + results ("what happened")
#   debug   (default FALSE) -- internals: resolved paths, params, dims, branch
#                              decisions ("how / why"); debug implies verbose.
# Session switches: options(dw.verbose = ..., dw.debug = ...) or dw_verbosity().
# Every public dw_* takes `verbose = NULL` / `debug = NULL` (NULL = inherit the
# session default); functions resolve once via .dw_vd() and emit with .dw_msg()
# (verbose) / .dw_dbg() (debug).

#' Resolve a function's `verbose` argument
#'
#' @param verbose `TRUE`, `FALSE`, or `NULL` to take the session default
#'   (`options(dw.verbose = )`, `TRUE` when unset).
#' @return `TRUE` or `FALSE`.
#' @keywords internal
#' @noRd
.dw_v <- function(verbose = NULL)
	if (is.null(verbose)) isTRUE(getOption("dw.verbose", TRUE)) else isTRUE(verbose)

#' Resolve a function's `debug` argument
#'
#' @param debug `TRUE`, `FALSE`, or `NULL` to take the session default
#'   (`options(dw.debug = )`, `FALSE` when unset).
#' @return `TRUE` or `FALSE`.
#' @keywords internal
#' @noRd
.dw_d <- function(debug = NULL)
	if (is.null(debug)) isTRUE(getOption("dw.debug", FALSE)) else isTRUE(debug)

#' Resolve `verbose` and `debug` at once
#'
#' Debug implies verbose.
#'
#' @param verbose,debug As in [.dw_v()] and [.dw_d()].
#' @return `list(v = , d = )`, both `TRUE` or `FALSE`.
#' @keywords internal
#' @noRd
.dw_vd <- function(verbose = NULL, debug = NULL) {
	d <- .dw_d(debug)
	list(v = (.dw_v(verbose) || d), d = d)
}

#' Emit a progress message in the toolkit's envelope
#'
#' @param fn The calling function's name, for the `[cso_toolkit.<fn>]` prefix.
#' @param ... The message parts, pasted as [message()] pastes them.
#' @param v The resolved verbose flag; nothing is emitted unless it is `TRUE`.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_msg <- function(fn, ..., v = TRUE)
	if (isTRUE(v)) message("[cso_toolkit.", fn, "] ", ...)

#' Emit a debug message in the toolkit's envelope
#'
#' @param fn The calling function's name, for the `[cso_toolkit.<fn>:debug]`
#'   prefix.
#' @param ... The message parts, pasted as [message()] pastes them.
#' @param d The resolved debug flag; nothing is emitted unless it is `TRUE`.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.dw_dbg <- function(fn, ..., d = FALSE)
	if (isTRUE(d)) message("[cso_toolkit.", fn, ":debug] ", ...)

#' Old names of functions, removed in v0.20.0 and v0.21.0
#'
#' Up to v0.15.0 these functions had other names, and up to v0.14.0
#' \code{dw_aggregate_groupings()} was \code{dw_regions()}. They were renamed so that
#' every exported function starts with \code{dw_} and a family of functions puts
#' the family first (\code{dw_profile_*}, \code{dw_provenance_*}). The old names
#' warned once a session from v0.16.0 (\code{dw_regions()} from v0.15.0) and were
#' removed in v0.20.0. Each is kept only as a stub that stops with a message
#' naming the function to call, instead of R's "could not find function". The
#' error has class \code{defunctError}, as the error from \code{.Defunct()}
#' does. Rename the call: the new name takes the same arguments, except that
#' \code{dw_aggregate_groupings()} takes \code{groupings} where
#' \code{dw_regions()} took \code{taxonomy}.
#'
#' \code{dw_api_cached()} was removed in v0.21.0. \code{\link[=dw_api_fetch]{dw_api_fetch()}} reads the
#' frozen copy with the same api and key, and in a reviewer session it never
#' calls the API.
#'
#' \tabular{ll}{
#'    Old name \tab New name \cr
#'    \code{dw_regions()} \tab \code{\link[=dw_aggregate_groupings]{dw_aggregate_groupings()}} \cr
#'    \code{aggregate_data()} \tab \code{\link[=dw_aggregate_data]{dw_aggregate_data()}} \cr
#'    \code{aggregate_data_v2()} \tab \code{\link[=dw_aggregate_data_v2]{dw_aggregate_data_v2()}} \cr
#'    \code{apply_time_window()} \tab \code{\link[=dw_apply_time_window]{dw_apply_time_window()}} \cr
#'    \code{generate_agg_footnote()} \tab \code{\link[=dw_generate_agg_footnote]{dw_generate_agg_footnote()}} \cr
#'    \code{generate_markdown_report()} \tab \code{\link[=dw_generate_markdown_report]{dw_generate_markdown_report()}} \cr
#'    \code{process_all_csv_files()} \tab \code{\link[=dw_process_all_csv_files]{dw_process_all_csv_files()}} \cr
#'    \code{create_sector_script()} \tab \code{\link[=dw_create_sector_script]{dw_create_sector_script()}} \cr
#'    \code{test_scripts()} \tab \code{\link[=dw_test_scripts]{dw_test_scripts()}} \cr
#'    \code{create_profile()} \tab \code{\link[=dw_profile_create]{dw_profile_create()}} \cr
#'    \code{dw_create_profile()} \tab \code{\link[=dw_profile_create]{dw_profile_create()}} \cr
#'    \code{review_profile()} \tab \code{\link[=dw_profile_review]{dw_profile_review()}} \cr
#'    \code{dw_review_profile()} \tab \code{\link[=dw_profile_review]{dw_profile_review()}} \cr
#'    \code{dw_read_provenance()} \tab \code{\link[=dw_provenance_read]{dw_provenance_read()}} \cr
#'    \code{dw_diff_profile()} \tab \code{\link[=dw_profile_diff]{dw_profile_diff()}} \cr
#'    \code{dw_api_cached()} \tab \code{\link[=dw_api_fetch]{dw_api_fetch()}} \cr
#' }
#'
#' @name csotoolkit-defunct
#' @keywords internal
NULL

#' Stop when an argument in `...` has no name
#'
#' In the functions that take `...`, it comes straight after the arguments
#' that are read by position, so R takes the optional ones only when they are
#' named in full (#606, #610). An argument with no name after those was meant
#' for an optional one by position, and would otherwise go unnoticed to
#' whatever `...` is passed on to.
#'
#' @param fn Character. The calling function, for the message.
#' @param dots The caller's `substitute(list(...))`: the names are read
#'   without evaluating the arguments.
#' @param example Character. An optional argument, named, for the message.
#' @return Invisibly `NULL`; stops when an argument has no name.
#' @keywords internal
#' @noRd
.dw_dots_named <- function(fn, dots, example) {
	n <- length(dots) - 1L
	if (n < 1L) return(invisible(NULL))
	nms <- names(dots)[-1L]
	unnamed <- if (is.null(nms)) n else sum(!nzchar(nms))
	if (unnamed == 0L) return(invisible(NULL))
	# The caller's own arguments: those ahead of `...` are read by position.
	all <- names(formals(sys.function(sys.parent())))
	at <- match("...", all)
	read <- paste0("`", all[seq_len(at - 1L)], "`")
	named <- paste0("`", all[-seq_len(at)], "`")
	k <- length(read)
	stop(sprintf(
		"[cso_toolkit.%s] %d argument(s) after %s have no name.\n  Why: only %s %s read by position. The others (%s) and the arguments passed on must be named in full.\n  Fix: name each one, for example `%s`.",
		fn, unnamed, read[k],
		if (k > 1L) paste(paste(read[-k], collapse = ", "), "and", read[k]) else read,
		if (k > 1L) "are" else "is",
		paste(c(named[seq_len(min(6L, length(named)))], if (length(named) > 6L) "..."), collapse = ", "),
		example
	), call. = FALSE)
}

#' Stop when a call uses an argument's old name (renamed in v0.21.0)
#'
#' The old names stay at the end of the argument list, without a default, so
#' that a call that uses one stops with the new name and not with R's
#' "unused argument" (#307, #615).
#'
#' @param fn Character. The calling function, for the message.
#' @param renamed Named character vector: the new name, named by the old one.
#' @param given Logical vector, one per name: whether the call used it.
#' @return Invisibly `NULL`; stops when an old name was used.
#' @keywords internal
#' @noRd
.dw_args_renamed <- function(fn, renamed, given) {
	if (!any(given)) return(invisible(NULL))
	used <- renamed[given]
	.dw_stop("ARGUMENT_RENAMED", class = "defunctError",
	         sprintf("[cso_toolkit.%s] %s in v0.21.0.\n  Fix: write %s.", fn,
	                 paste(sprintf("`%s` was renamed `%s`", names(used), used), collapse = " and "),
	                 paste(sprintf("`%s =` in place of `%s =`", used, names(used)), collapse = " and ")))
}

#' Stop when a reviewer or publisher session asks to replace data
#'
#' Only a producer replaces data; `overwrite = TRUE` in another session is
#' code meant for the producer (#307, #604, #615).
#' @param fn Character. The calling function, for the message.
#' @param what Character. What would be replaced.
#' @param overwrite Logical. Whether the call asks to replace it.
#' @return Invisibly `NULL`; stops in a reviewer or publisher session.
#' @keywords internal
#' @noRd
.dw_reviewer_no_overwrite <- function(fn, what, overwrite = TRUE) {
	mode <- .dw_mode(fn)
	if (!isTRUE(overwrite) || !mode %in% c("reviewer", "publisher")) return(invisible(NULL))
	.dw_stop("WRITE_NOT_ALLOWED", sprintf(
		"[cso_toolkit.%s] A %s session does not replace %s.\n  Why: `overwrite` is for the producer; a %s works from what the producer deposited.\n  Fix: call without `overwrite`, or ask the producer to replace it.",
		fn, mode, what, mode))
}

#' Stop: a function's old name was removed in v0.20.0
#'
#' Each removed old name is a stub, \code{function(...)}, that calls this, so a
#' call stops with a message naming the function to call. Each file with a
#' stub also carries a guarded copy of this function, so that a file sourced
#' on its own stops with the same message. The list of removed names that
#' consumers' updates read is conformance/removed_names.json; tests check
#' that the stubs follow it.
#'
#' @param old,new The old and the new name, without parentheses.
#' @param fix The text after "Fix:", or \code{NULL} for "rename the call to
#'   <new>()".
#' @param since The release that removed it.
#' @param same Whether the new name is the same function.
#' @return Does not return: signals an error of class \code{defunctError}.
#' @keywords internal
#' @noRd
.dw_defunct <- function(old, new, fix = NULL, since = "v0.20.0", same = TRUE) {
	if (is.null(fix)) fix <- sprintf("rename the call to %s().", new)
	stop(structure(class = c("defunctError", "error", "condition"), list(
		message = sprintf("[cso_toolkit.%s] %s() was removed in %s; use %s()%s.\n  Fix: %s",
		                  old, old, since, new, if (same) ", the same function under its new name" else "", fix),
		call = NULL)))
}

#' Set toolkit verbosity for the session
#'
#' @param verbose TRUE/FALSE -- show high-level progress + results (default TRUE).
#' @param debug TRUE/FALSE -- show internal troubleshooting detail (default
#'   FALSE; implies verbose). Pass NULL to leave a setting unchanged.
#' @return (invisibly) the *effective* `list(verbose=, debug=)` after the call.
#'   Because `debug` implies `verbose`, `verbose` reads `TRUE` whenever `debug`
#'   is `TRUE`, even if you passed `verbose = FALSE` alongside it.
#' @family io
#' @examples
#' # Quiet the progress messages for the session; keep what was in effect
#' old <- list(verbose = getOption("dw.verbose", TRUE),
#'             debug   = getOption("dw.debug", FALSE))
#' dw_verbosity(verbose = FALSE)
#'
#' # Troubleshooting detail (debug implies verbose)
#' dw_verbosity(debug = TRUE)
#'
#' # Put the session back
#' dw_verbosity(verbose = old$verbose, debug = old$debug)
#' @export
dw_verbosity <- function(verbose = NULL, debug = NULL) {
	if (!is.null(verbose)) options(dw.verbose = isTRUE(verbose))
	if (!is.null(debug)) options(dw.debug = isTRUE(debug))
	eff <- .dw_vd()  # effective state: debug implies verbose
	.dw_msg("dw_verbosity", "verbose=", eff$v, " | debug=", eff$d, v = TRUE)
	invisible(list(verbose = eff$v, debug = eff$d))
}

#' Stop unless a package needed for a file format is installed
#'
#' @param pkg The package name.
#' @return `TRUE`, invisibly; an error naming the package and the
#'   `install.packages()` call when it is not installed.
#' @keywords internal
#' @noRd
.require <- function(pkg) {
	if (!requireNamespace(pkg, quietly = TRUE)) {
		stop(sprintf(
			"[cso_toolkit.dw_io] Package '%s' is required for this file format but is not installed.\n Fix: install.packages('%s')",
			pkg, pkg
		), call. = FALSE)
	}
	invisible(TRUE)
}

#' SHA-256 of a file
#'
#' The one place the toolkit hashes a file. It reads the bytes and hashes
#' them, and gives the same digest as `digest::digest(file = )`.
#'
#' `digest::digest(file = )` is not called first because it checks the path
#' with `file.info()`, which on Windows also looks up the file's owner. On the
#' Z: drive (Azure Files) that lookup fails, so every hash raised the warning
#' "cannot resolve owner of file" and took longer. Here the size
#' comes from `file.info(extra_cols = FALSE)`, which skips the lookup.
#'
#' `digest::digest(file = )` still handles what the byte route cannot:
#' * a path that is missing, is a folder or cannot be read: it raises the
#'   error, in its own words;
#' * a file of `getOption("dw.sha256_read_max")` bytes or more (default
#'   1 GB): it does not load the file into memory. Such a file still warns
#'   on Z:;
#' * a file whose size changed while it was read.
#'
#' The caller checks that `digest` is installed, as each did before.
#'
#' @param path Character. File path.
#' @return Character. Lower-case hex digest.
#' @keywords internal
#' @noRd
.dw_sha256_file <- function(path) {
	by_file <- function() digest::digest(file = path, algo = "sha256")
	if (!is.character(path) || length(path) != 1L || is.na(path)) return(by_file())
	fi <- file.info(path, extra_cols = FALSE)
	size <- fi$size
	if (is.na(size) || isTRUE(fi$isdir) ||
	 size >= getOption("dw.sha256_read_max", 2^30)) {
		return(by_file())
	}
	# One byte more than the size, so that a file that grew is seen.
	bytes <- tryCatch(readBin(path, "raw", n = size + 1),
	 error = function(e) NULL, warning = function(w) NULL)
	if (is.null(bytes) || length(bytes) != size) return(by_file())
	digest::digest(bytes, algo = "sha256", serialize = FALSE)
}

#' Look up a global variable, falling back to `NA_character_`
#'
#' Safe accessor for session-level globals set by `profile_DW-Production.R`
#' (e.g. `teamsWrkData`, `dw_mode`, `dwZDrive`). Returns `NA_character_`
#' when the global is not defined, so downstream code can branch on
#' `is.na(...)` without wrapping every read in `tryCatch`.
#'
#' @param name Character. Name of the global to read from `.GlobalEnv`.
#'
#' @return The value bound to `name` in `.GlobalEnv`, or `NA_character_`
#' if it is not bound.
#'
#' @keywords internal
#' @noRd
.try_get <- function(name) tryCatch(get(name, envir = .GlobalEnv),
 error = function(e) NA_character_)

#' Bind a session-level global (the counterpart of `.try_get()`)
#'
#' Session state lives in the global environment, where the profile puts
#' `dw_mode` and the path globals and where `.try_get()` reads them. This is
#' the toolkit's one deliberate write there (session sentinels and the
#' collaboration-model cache); keep any new session state behind it.
#'
#' @param name Character. Name of the global.
#' @param value Value to bind.
#'
#' @return Invisibly, `value`.
#'
#' @keywords internal
#' @noRd
.dw_set_global <- function(name, value) {
	genv <- globalenv()
	genv[[name]] <- value
	invisible(value)
}

#' Filesystem root for a given data kind
#'
#' Reads the session-level globals that `profile_DW-Production.R` exports
#' (already mode-aware). Internal -- callers should use [dw_resolve_path()].
#'
#' @param kind Character. One of `"wrk"`, `"raw"`, or `"meta"`.
#'
#' @return Character path to the root directory, or `NA_character_` if the
#' relevant global is not defined.
#'
#' @keywords internal
#' @noRd
.dw_root_for <- function(kind = c("wrk", "raw", "meta")) {
	kind <- match.arg(kind)
	switch(kind,
		wrk = .try_get("teamsWrkData"),
		raw = .try_get("teamsRawData"),
		meta = .try_get("dwMetaData")
	)
}

#' Resolve the mode-aware repo / canonical root for a vendored kind
#'
#' Public wrapper around the internal `.dw_root_for()`. Sector scripts use
#' this to build paths like `file.path(dw_root("wrk"), "<sector>", "<vintage>")`
#' without needing to know the session's mode.
#'
#' @param kind One of "wrk", "raw", "meta" -- selects which of the three
#'   vendored data roots to return.
#' @return Character. Absolute path to the resolved root.
#' @seealso `.dw_root_for()` (internal helper, not exported);
#'   [dw_resolve_path()] for the full sector/vintage/name path.
#' @family io
#' @param debug Logical or `NULL`. Emit resolution detail for
#'   troubleshooting. `NULL` (default) inherits `getOption("dw.debug", FALSE)`.
#'   See [dw_verbosity()].
#' @examples
#' teamsWrkData <- file.path(tempdir(), "wrk")
#' dw_root("wrk")
#' rm(teamsWrkData)
#'
#' \dontrun{
#' # After the profile has run: the working-data root for this session's
#' # mode (the canonical deposit for a producer, the sandbox for a reviewer)
#' file.path(dw_root("raw"), "_apis")
#' }
#' @export
dw_root <- function(kind = c("wrk", "raw", "meta"), debug = NULL) {
	r <- .dw_root_for(kind)
	.dw_dbg("dw_root", "kind=", match.arg(kind), " -> ", r, d = .dw_d(debug))
	r
}

# ============================================================================
# Path resolution
# ============================================================================

#' Resolve a logical DW path to a filesystem path
#'
#' Two call styles are supported:
#' \itemize{
#' \item Path-string: `dw_resolve_path(path = "ed/dw_ed_edu.csv", kind = "wrk")`
#' \item Structured: `dw_resolve_path(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")`
#' }
#'
#' @param path Character. Literal subpath to append to the kind's root.
#' Mutually exclusive with `name` / `sector` / `vintage`.
#' @param name Character. File basename. Used together with `sector` and
#' optionally `vintage` to build the subpath.
#' @param sector Character. Sector folder name (e.g. `"ed"`, `"nt"`). Only
#' used when `name` is supplied.
#' @param kind Character. One of `"wrk"`, `"raw"`, `"meta"`. Selects which
#' profile-defined root to resolve against.
#' @param vintage Character. Optional subfolder (e.g. `"2026-05"` or
#' `"2026-05-23"`) inserted between `sector` and `name`.
#'
#' @return Character. Absolute filesystem path.
#'
#' @examples
#' teamsWrkData <- file.path(tempdir(), "wrk")
#' dw_resolve_path(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")
#' dw_resolve_path(path = "ed/dw_ed_edu.csv", kind = "wrk")
#' rm(teamsWrkData)
#' @seealso [dw_is_canonical()] to test whether a resolved path lies under
#' a canonical root; [dw_save()] and [dw_use()] which call this helper
#' internally.
#' @family io
#' @param debug Logical or `NULL`. Emit resolution detail for
#'   troubleshooting. `NULL` (default) inherits `getOption("dw.debug", FALSE)`.
#'   See [dw_verbosity()].
#' @export
dw_resolve_path <- function(path = NULL, name = NULL, sector = NULL,
 kind = c("wrk", "raw", "meta"),
 vintage = NULL,
 debug = NULL) {
	kind <- match.arg(kind)
	d <- .dw_d(debug)
	root <- .dw_root_for(kind = kind)
	if (is.na(root) || !nzchar(root)) {
		global_name <- switch(kind, wrk = "teamsWrkData",
		 raw = "teamsRawData",
		 meta = "dwMetaData")
		stop(sprintf(
			"[cso_toolkit.dw_resolve_path] %s global is not set.\n This usually means profile_<repo>.R has not been sourced yet.\n Fix: source('profile_<repo>.R') before calling dw_resolve_path(), or set %s <- '/path/to/%s' explicitly.",
			global_name, global_name, kind
		), call. = FALSE)
	}
	subpath <- if (!is.null(name)) {
		file.path(sector %||% "", if (!is.null(vintage)) vintage else "", name)
	} else if (!is.null(path)) {
		path
	} else {
		stop("[cso_toolkit.dw_resolve_path] Neither `path` nor `name` supplied.\n At least one is required to build a filesystem path.\n Fix: pass path = 'sector/file.csv' OR name = 'file.csv' + sector = '...'.",
		 call. = FALSE)
	}
	subpath <- gsub("/+", "/", subpath)
	subpath <- sub("^/", "", subpath)
	out <- file.path(root, subpath)
	.dw_dbg("dw_resolve_path", "kind=", kind, " root=", root, " -> ", out, d = d)
	out
}

#' Normalise a path for descendant comparison
#'
#' Internal. Resolves short 8.3 names to long names by normalising the
#' nearest *existing* parent directory and reattaching the missing
#' suffix. Without this, on Windows `normalizePath("/tmp/JDOE~1/file.csv")`
#' returns the SHORT name when `file.csv` doesn't exist but the LONG
#' name (e.g. `jdoe`) when it does -- making prefix comparisons
#' silently wrong.
#'
#' @keywords internal
#' @noRd
.normalize_for_comparison <- function(p) {
	if (length(p) == 0 || is.na(p) || !nzchar(p)) return(NA_character_)
	# The root of a drive (`Z:` or `Z:/`) or of the file system has nothing
	# above it to walk up to, whether or not the drive is connected.
	if (grepl("^[A-Za-z]:$", p) && identical(.Platform$OS.type, "windows")) p <- paste0(p, "/")
	if (file.exists(p) || grepl("^([A-Za-z]:)?[/\\\\]+$", p)) {
		return(normalizePath(p, winslash = "/", mustWork = FALSE))
	}
	# Walk up to the first existing ancestor.
	parent <- dirname(p)
	tail <- basename(p)
	while (!file.exists(parent) && parent != dirname(parent)) {
		tail <- file.path(basename(parent), tail)
		parent <- dirname(parent)
	}
	parent_n <- normalizePath(parent, winslash = "/", mustWork = FALSE)
	# The root ends in a slash already. With a second one, `/none/a.csv` would
	# read `//none/a.csv`, a network share.
	paste0(sub("/$", "", parent_n), "/", tail)
}

#' A path in one form, for comparing paths and building new ones
#'
#' As [.normalize_for_comparison()], with one slash between folders and none
#' at the end, except for the root of a drive (`Z:/`) or of the file system.
#'
#' @keywords internal
#' @noRd
.dw_path_form <- function(p) {
	n <- .normalize_for_comparison(p)
	if (is.na(n)) return(NA_character_)
	# A network share keeps its two leading slashes.
	lead <- if (grepl("^(//|\\\\\\\\)", n)) substr(n, 1L, 2L) else ""
	n <- paste0(lead, gsub("/+", "/", substring(n, nchar(lead) + 1L)))
	if (grepl("^([A-Za-z]:)?/$", n)) n else sub("/+$", "", n)
}

#' Where a path is below a folder
#'
#' The one rule for "is this path inside that folder", used wherever a path is
#' moved from one root to another (the sandbox, the deposit, Z:). Whole folder
#' names must match, so `.../deposit-old` is not inside `.../deposit`, and the
#' names are compared as text, so a `(` or a `+` in one means nothing special.
#' On Windows, where paths ignore letter case, so does the comparison.
#'
#' @param path,root Character. Neither has to exist.
#'
#' @return The part of `path` below `root`; `""` when `path` is `root`;
#'   `NA_character_` when it is not inside it.
#' @keywords internal
#' @noRd
.dw_rel_under <- function(path, root) {
	.dw_rel_form(.dw_path_form(path), .dw_path_form(root))
}

#' [.dw_rel_under()] for two paths already in [.dw_path_form()]'s form
#' @keywords internal
#' @noRd
.dw_rel_form <- function(p, r) {
	if (is.na(p) || is.na(r)) return(NA_character_)
	fold <- if (identical(.Platform$OS.type, "windows")) tolower else identity
	if (identical(fold(p), fold(r))) return("")
	stem <- if (endsWith(r, "/")) r else paste0(r, "/")
	if (!startsWith(fold(p), fold(stem))) return(NA_character_)
	substring(p, nchar(stem) + 1L)
}

#' The same place below another root
#'
#' @param path Character. A path inside `from`.
#' @param from,to Character. The two roots.
#'
#' @return The path below `to`, or `NA_character_` when `path` is not inside
#'   `from` or a root is not set.
#' @keywords internal
#' @noRd
.dw_swap_root <- function(path, from, to) {
	rel <- .dw_rel_under(path, from)
	t <- .dw_path_form(to)
	if (is.na(rel) || is.na(t)) return(NA_character_)
	if (!nzchar(rel)) return(t)
	paste0(if (endsWith(t, "/")) t else paste0(t, "/"), rel)
}

.DW_UNZIP_LIST <- "unzip_manifest.json"

#' Why the names of files in a zip cannot be used, or `NULL`
#'
#' A name with `..`, a drive or a root would save the file somewhere else, and
#' two names that differ only in case are one file on Windows.
#' @keywords internal
#' @noRd
.dw_unzip_names <- function(names) {
	x <- names
	parts <- strsplit(x, "/", fixed = TRUE)
	out <- grepl("^([A-Za-z]:|/|~)", x) | vapply(parts, function(p) any(p %in% c("..", ".", "")), NA) | grepl("[:*?\"<>|]", x)
	if (any(out)) return(sprintf("the name \"%s\" would save it outside the zip's folder, or cannot be a file's name", names[out][1]))
	if (anyDuplicated(tolower(x))) return(sprintf("two files have the same name, \"%s\"", names[duplicated(tolower(x))][1]))
	kept <- tolower(basename(x)) == .DW_UNZIP_LIST | endsWith(tolower(x), ".provenance.json") | vapply(parts, function(p) .DW_KEPT_DIR %in% p, NA)
	if (any(kept)) return(sprintf("the toolkit keeps the name \"%s\" for its own files", names[kept][1]))
	NULL
}

#' SHA-256 of what an Excel workbook says, without its packaging (issue 679)
#'
#' SharePoint rewrites a workbook that is uploaded: it adds properties of the
#' library and changes the lists of parts, so the file's SHA-256 changes and
#' its sheets do not. This checksum is taken over the parts under `xl/`
#' (sheets, shared texts, styles, the workbook) without the `.rels` files, in
#' the order of their names: for each, its name, its length and its bytes.
#' R, Python (`_content_sha256`) and Stata (`_dw_content_sha256`) agree.
#'
#' @param path Character. An `.xlsx` or `.xlsm` file, whatever its name.
#' @return 64 lower-case hex digits, or `NA` for a file that is not a workbook.
#' @keywords internal
#' @noRd
.dw_content_sha256 <- function(path) {
	if (!requireNamespace("digest", quietly = TRUE)) return(NA_character_)
	parts <- tryCatch(utils::unzip(path, list = TRUE)$Name, error = function(e) NULL, warning = function(w) NULL)
	# A part whose name would save it somewhere else is not unpacked (dw_unzip()'s rule).
	if (is.null(parts) || !is.null(.dw_unzip_names(sub("/$", "", gsub("\\", "/", parts, fixed = TRUE))))) return(NA_character_)
	parts <- sort(parts[startsWith(parts, "xl/") & !endsWith(parts, ".rels") & !endsWith(parts, "/")], method = "radix")
	if (!"xl/workbook.xml" %in% parts) return(NA_character_)
	tmp <- tempfile("dw_content_")
	on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
	ok <- tryCatch({ utils::unzip(path, files = parts, exdir = tmp); TRUE },
	               error = function(e) FALSE, warning = function(w) FALSE)
	if (!ok) return(NA_character_)
	bytes <- lapply(parts, function(p) {
		f <- file.path(tmp, p)
		b <- readBin(f, "raw", n = file.size(f))
		c(charToRaw(sprintf("%s\n%d\n", p, length(b))), b)
	})
	digest::digest(unlist(bytes), algo = "sha256", serialize = FALSE)
}

#' Whether two files with different bytes say the same
#'
#' Two records (`.provenance.json`) do when they differ only by `z_copy`, the
#' mark of a copy that a review adds to Z:, or by `places`, where the original
#' and the copies are: a place that was not connected cannot say so itself.
#' Records that differ in anything else, or with neither block and different
#' bytes, are different. Two Excel workbooks do when their contents are the
#' same ([.dw_content_sha256()]): SharePoint changes the rest on upload.
#'
#' @param a,b Character. Two files.
#' @return `TRUE` or `FALSE`; `FALSE` for any other kind of file.
#' @keywords internal
#' @noRd
.dw_same_record <- function(a, b) {
	if (!all(file.exists(c(a, b)))) return(FALSE)
	if (all(.dw_is_workbook(c(a, b)))) {
		x <- .dw_content_sha256(a)
		return(!is.na(x) && identical(x, .dw_content_sha256(b)))
	}
	if (!all(endsWith(tolower(c(a, b)), ".provenance.json"))) return(FALSE)
	read <- function(f) tryCatch(jsonlite::fromJSON(f, simplifyVector = FALSE), error = function(e) NULL)
	ra <- read(a); rb <- read(b)
	if (is.null(names(ra)) || is.null(names(rb))) return(FALSE)
	marks <- c("z_copy", "places")
	if (!any(marks %in% c(names(ra), names(rb)))) return(FALSE)
	# The order of the fields says nothing.
	by_name <- function(x) {
		if (!is.list(x)) return(x)
		x <- lapply(x, by_name)
		if (is.null(names(x))) x else x[order(names(x), method = "radix")]
	}
	identical(by_name(ra[!names(ra) %in% marks]), by_name(rb[!names(rb) %in% marks]))
}

.dw_is_workbook <- function(path) grepl("[.]xls[xm]$", path, ignore.case = TRUE)

#' Whether a file is the one its record describes
#'
#' @param path The file.
#' @param rec Its record, as read.
#' @param sha The file's SHA-256.
#' @return `"yes"`, `"same content"` (an Excel file whose packaging changed),
#'   `"no"`, or `"not known"`: no checksum on one side, or an Office file whose
#'   record has no checksum of the content, since SharePoint changes the file.
#' @keywords internal
#' @noRd
.dw_fits_record <- function(path, rec, sha) {
	said <- tolower(.dw_str1(rec$sha256))
	if (is.na(sha) || is.na(said)) return("not known")
	if (identical(said, tolower(sha))) return("yes")
	content <- if (.dw_is_workbook(path)) tolower(.dw_str1(rec$content_sha256)) else NA_character_
	if (!is.na(content)) return(if (identical(.dw_content_sha256(path), content)) "same content" else "no")
	"no"
}

#' A file's place in the deposit and on Z:, and its folder in the records
#'
#' @return List: `teams` and `z` (paths, or `NA`), `folder` (the first folder
#'   under the working or the raw data, or `"_root"`), `key` (the path under
#'   it), `wrk` (whether it is of the working data), `deposit` (whether the
#'   deposit's folder is on this machine) and `z_state` (`"none"` when the
#'   profile names no Z:, `"unreachable"`, or `"here"`).
#' @keywords internal
#' @noRd
.dw_two_places <- function(path) {
	root <- function(nm) .dw_str1(.try_get(nm))
	z_root <- root("dwZDrive"); teams_root <- root("teamsFolderCanonical")
	home <- .dw_in_repo(path)
	if (!is.null(home) && !is.na(home$teams)) path <- home$teams
	teams <- if (is.na(z_root) || is.na(teams_root)) NA_character_ else .dw_swap_root(path, z_root, teams_root)
	if (is.na(teams)) teams <- if (isTRUE(dw_is_canonical(path))) .dw_path_form(path) else .dw_remote_mirrors(path)$teams
	z <- if (is.na(teams) || is.na(z_root) || is.na(teams_root)) NA_character_ else .dw_swap_root(teams, teams_root, z_root)
	named <- !all(is.na(c(z_root, root("zDrive"), root("network_root")))) || is.logical(.try_get("dw_z_available")) &&
		!is.na(.try_get("dw_z_available"))
	out <- list(teams = teams, z = z, folder = "_root", key = basename(path), wrk = FALSE, deposit = FALSE,
	            z_state = if (!named) "none" else if (!is.na(z_root) && isTRUE(.try_get("dw_z_available")) && dir.exists(z_root)) "here"
	                      else "unreachable")
	if (is.na(teams)) return(out)
	for (nm in c("teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical")) {
		rel <- if (is.na(root(nm))) NA_character_ else .dw_rel_under(teams, root(nm))
		if (is.na(rel) || !nzchar(rel)) next
		parts <- strsplit(rel, "/", fixed = TRUE)[[1]]
		if (length(parts) > 1L) { out$folder <- parts[1]; out$key <- paste(parts[-1], collapse = "/") }
		else out$key <- rel
		out$wrk <- identical(nm, "teamsWrkDataCanonical")
		out$deposit <- dir.exists(root(nm))
		break
	}
	out
}

#' Add a member to a JSON object's text, and leave every other byte as it was
#'
#' @param txt One string, the text of a JSON object.
#' @param name The member's name.
#' @param value A list, written as one more object at the end.
#' @return The new text, or `NULL` when `txt` is not an object, has the member
#'   already, or would not read the same afterwards.
#' @keywords internal
#' @noRd
.dw_json_add <- function(txt, name, value) {
	parsed <- tryCatch(jsonlite::fromJSON(txt, simplifyVector = FALSE), error = function(e) NULL)
	if (!is.list(parsed) || (length(parsed) > 0 && is.null(names(parsed))) || name %in% names(parsed)) return(NULL)
	pos <- max(gregexpr("}", txt, fixed = TRUE)[[1]])
	if (pos < 1) return(NULL)
	nl <- if (grepl("\r\n", txt, fixed = TRUE)) "\r\n" else "\n"
	val <- function(x) {
		if (is.list(x)) return(paste0("{", paste(sprintf("\"%s\": %s", names(x), vapply(x, val, "")), collapse = ", "), "}"))
		if (is.null(x) || is.na(x)) "null" else as.character(jsonlite::toJSON(x, auto_unbox = TRUE))
	}
	members <- sprintf("    \"%s\": %s", names(value), vapply(value, val, ""))
	before <- sub("[[:space:]]+$", "", substr(txt, 1, pos - 1))
	out <- paste0(before, if (endsWith(before, "{")) nl else paste0(",", nl), "  \"", name, "\": {", nl,
	              paste(members, collapse = paste0(",", nl)), nl, "  }", nl, substr(txt, pos, nchar(txt)))
	chk <- tryCatch(jsonlite::fromJSON(out, simplifyVector = FALSE), error = function(e) NULL)
	if (is.null(chk) || !identical(chk[names(parsed)], parsed)) return(NULL)
	out
}

#' What a reviewer's run does with a file that Z: lacks: `fill_z`, `dw_fill_z`
#'
#' @param value The argument of the call, or `NULL` for the session's setting.
#' @return `"reproduced"` (the default), `"all"` or `"none"`; stops on another.
#' @keywords internal
#' @noRd
.dw_fill_z <- function(fn, value = NULL) {
	x <- if (is.null(value)) .try_get("dw_fill_z") else value
	if (is.null(x) || (is.null(value) && length(x) == 1L && is.na(x))) return("reproduced")
	if (is.character(x) && length(x) == 1L && x %in% c("reproduced", "all", "none")) return(x)
	stop(sprintf(paste0("[cso_toolkit.%s] Unknown %s \"%s\".\n  Why: it says which files a reviewer's run may add to Z:, ",
	                    "so another word is not guessed at.\n  Fix: use reproduced (the default), all or none."),
	             fn, if (is.null(value)) "dw_fill_z" else "fill_z", paste(format(x), collapse = " ")), call. = FALSE)
}

#' Test whether a path lives under a canonical deposit root
#'
#' Checks whether `path` is a descendant of any of the profile-defined
#' canonical roots (`teamsWrkDataCanonical`, `teamsRawDataCanonical`,
#' `teamsFolderCanonical`). Used by [dw_save()] to gate reviewer-mode writes
#' and by [dw_use()] to decide whether to run a Z: integrity check.
#'
#' @param path Character. Filesystem path to test (need not exist).
#'
#' @return Logical. `TRUE` if `path` lies under a canonical root, otherwise
#' `FALSE`.
#'
#' @seealso [dw_resolve_path()], [dw_verify_z()].
#' @family io
#' @param debug Logical or `NULL`. Emit resolution detail for
#'   troubleshooting. `NULL` (default) inherits `getOption("dw.debug", FALSE)`.
#'   See [dw_verbosity()].
#' @examples
#' # A temporary file is never under a canonical root
#' dw_is_canonical(tempfile(fileext = ".csv"))
#'
#' \dontrun{
#' # After the profile has run: TRUE in a producer session
#' dw_is_canonical(dw_resolve_path(name = "dw_ed_edu.csv", sector = "ed",
#'                                 kind = "wrk"))
#' }
#' @export
dw_is_canonical <- function(path, debug = NULL) {
	d <- .dw_d(debug)
	.dw_dbg("dw_is_canonical", "testing ", path, d = d)
	path_n <- .normalize_for_comparison(path)

	# OneDrive-mounted Teams Documents pattern: catches the per-user OneDrive
	# path that mirrors the Teams "060.DW-MASTER" Documents library. Pattern:
	#   <user-profile>/<org>/<library> - Documents/060.DW-MASTER/...
	# The earlier teamsFolder-prefix check misses this when the consumer's
	# profile sets teamsFolder via a different path (e.g., a Z: mirror).
	# Backslash variants (raw Windows paths) are normalised to forward
	# slashes first so the same regex catches both forms. Triggered #54:
	# HVA + ED reviewer-mode runs overwrote canonical Teams artifacts
	# because mode-lock missed this UNC pattern.
	onedrive_pattern <- "/UNICEF/[^/]+ - Documents/060\\.DW-MASTER/"
	if (!is.na(path_n) &&
	    grepl(onedrive_pattern, gsub("\\\\", "/", path_n), perl = TRUE)) {
		return(TRUE)
	}

	# The Z: drive is an exact carbon-copy mirror of the Teams canonical
	# deposit (the producer-mode redundant write target), so a path under it
	# is equally a canonical artifact: reviewer reads of an explicit Z: path
	# short-circuit (no repo-local fallback), and reviewer writes to it stay
	# barred. This is classification only: dw_verify_z() compares a Teams path
	# with its Z: copy, so for a Z: path it returns "no_z_mirror".
	# dwZDrive is NA when Z: is unmounted (filtered out below).
	canon_roots <- c(
		.try_get("teamsWrkDataCanonical"),
		.try_get("teamsRawDataCanonical"),
		.try_get("teamsFolderCanonical"),
		.try_get("dwZDrive")
	)
	canon_roots <- canon_roots[!is.na(canon_roots) & nzchar(canon_roots)]
	if (length(canon_roots) == 0) return(FALSE)
	# Whole folder names only: `/data/wrk-canary` is not under `/data/wrk-can`.
	# The path is put in form once: on a network drive each time costs.
	p <- .dw_path_form(path_n)
	any(!is.na(vapply(canon_roots, function(r) .dw_rel_form(p, .dw_path_form(r)), character(1))))
}

# ============================================================================
# Toolkit version stamp
# ============================================================================

#' Toolkit version that this `dw_io.R` was vendored from
#'
#' Returns the upstream `cso-toolkit` tag the current `dw_io.R` /
#' `dw_api.R` / `cso_toolkit_sync.R` triplet was lifted from. Sector
#' scripts use this to assert a minimum vendored version before they
#' rely on a v0.4.0+ contract (e.g. network-first reviewer reads,
#' mirror-to-both producer writes).
#'
#' @return Character. Currently `"0.25.0"`.
#'
#' @examples
#' if (utils::compareVersion(dw_toolkit_version(), "0.4.0") < 0) {
#' stop("This script requires cso-toolkit >= 0.4.0; ",
#' "found ", dw_toolkit_version(), ". Run cso_toolkit_pull('v0.4.0').")
#' }
#'
#' @seealso [cso_toolkit_check()] for upstream drift detection.
#' @family io
#' @param debug Logical or `NULL`. Emit resolution detail for
#'   troubleshooting. `NULL` (default) inherits `getOption("dw.debug", FALSE)`.
#'   See [dw_verbosity()].
#' @export
dw_toolkit_version <- function(debug = NULL) {
	.dw_dbg("dw_toolkit_version", "vendored tag = 0.25.0", d = .dw_d(debug))
	"0.25.0"
}

# ============================================================================
# Z: drive + Teams remote mirrors (producer-mode redundant writes,
# integrity check on reads)
# ============================================================================

#' Map a primary (repo-local sandbox) write path to its Teams + Z: equivalents
#'
#' Internal. Walks `teamsWrkData` / `teamsRawData` prefix matches to
#' derive the Teams canonical equivalent. The Z: equivalent is
#' derived from the Teams canonical via [.dw_z_mirror_path()] so the
#' Z: drive layout mirrors the Teams canonical layout (as it does in
#' DW-Production).
#'
#' Returns a named list with `teams` (Teams canonical path or
#' `NA_character_`) and `z` (Z: drive path or `NA_character_`). Any
#' destination not configured in the profile (or unavailable, in the
#' Z: case) resolves to NA.
#'
#' Map a canonical (Teams / Z:) path back to its sandbox / repo-local equivalent
#'
#' Internal. Inverse of the sandbox -> canonical mapping used by
#' [.dw_remote_mirrors()]. If `path` lies under a `*Canonical` root
#' (`teamsRawDataCanonical` / `teamsWrkDataCanonical` / `teamsFolderCanonical`),
#' returns the equivalent path under the corresponding local root
#' (`teamsRawData` / `teamsWrkData` / `teamsFolder`), which in reviewer mode
#' points at the sandbox. Otherwise returns the input unchanged.
#'
#' Needed by [dw_stage()]: callers (e.g. sector conductors that set
#' `inputdir <- file.path(teamsRawDataCanonical, ...)`) legitimately pass a
#' canonical-rooted path. Without this normalisation, dw_stage would treat the
#' canonical path AS the sandbox target -- writing the `.staged.json` sidecar
#' next to the Teams source and testing the Teams file for "present in sandbox".
#'
#' @keywords internal
#' @noRd
.dw_canonical_to_sandbox <- function(path) {
	pn <- .normalize_for_comparison(path)
	pairs <- list(
		c(.try_get("teamsRawDataCanonical"), .try_get("teamsRawData")),
		c(.try_get("teamsWrkDataCanonical"), .try_get("teamsWrkData")),
		c(.try_get("teamsFolderCanonical"),  .try_get("teamsFolder"))
	)
	for (p in pairs) {
		canon <- p[1]; local <- p[2]
		if (is.na(canon) || !nzchar(canon) || is.na(local) || !nzchar(local)) next
		if (identical(.dw_rel_under(canon, local), "")) next  # not redirected (e.g. producer mode); nothing to map
		out <- .dw_swap_root(pn, canon, local)
		if (!is.na(out)) return(out)
	}
	pn  # not canonical-rooted; already a sandbox / literal path
}

#' @keywords internal
#' @noRd
.dw_remote_mirrors <- function(primary_path) {
	pn <- .normalize_for_comparison(primary_path)

	# Canonical primary -> primary write IS the canonical Teams artifact;
	# only Z: needs a separate mirror (matches Python `_dw_remote_mirrors`).
	# This is the DBM-bootstrap path: when a producer writes directly
	# under `teamsFolderCanonical`, the v0.4.0 redundant-write contract
	# still applies via the Z: mirror.
	#
	# teams is returned as NA (not the primary path itself) so the
	# producer-mode mirror code in dw_save() does NOT try to file.copy()
	# the primary onto itself. The pre-#26 implementation returned
	# `teams = pn`, which on Windows produced a "file.copy() onto self"
	# warning that .dw_mirror_to_teams caught and re-emitted as
	# "[cso_toolkit.dw_save] Teams mirror FAILED" -- false alarm on every
	# canonical-direct write.
	if (dw_is_canonical(pn)) {
		z_mirror <- .dw_z_mirror_path(pn)
		if (is.null(z_mirror)) z_mirror <- NA_character_
		return(list(teams = NA_character_, z = z_mirror))
	}

	candidates <- list(
		list(local = .try_get("teamsWrkData"),
		 canonical = .try_get("teamsWrkDataCanonical")),
		list(local = .try_get("teamsRawData"),
		 canonical = .try_get("teamsRawDataCanonical"))
	)

	teams_mirror <- NA_character_
	for (c in candidates) {
		if (is.na(c$local) || !nzchar(c$local) ||
		 is.na(c$canonical) || !nzchar(c$canonical)) next
		if (identical(.dw_rel_under(c$local, c$canonical), "")) next # already canonical; no separate mirror
		teams_mirror <- .dw_swap_root(pn, c$local, c$canonical)
		if (!is.na(teams_mirror)) break
	}

	# Z: mirror is derived from the Teams canonical equivalent (which is
	# what the existing .dw_z_mirror_path expects as input).
	z_mirror <- NA_character_
	if (!is.na(teams_mirror)) {
		z_mirror <- .dw_z_mirror_path(teams_mirror)
		if (is.null(z_mirror)) z_mirror <- NA_character_
	}

	list(teams = teams_mirror, z = z_mirror)
}

#' Carbon-copy a primary write to the Teams canonical equivalent
#'
#' Internal. Companion to [.dw_copy_to_z()]. Non-blocking: warns
#' on copy failure, doesn't stop the primary write.
#'
#' @keywords internal
#' @noRd
.dw_mirror_to_teams <- function(primary_path, teams_path, verbose = TRUE) {
	if (is.na(teams_path) || !nzchar(teams_path)) {
		return(invisible(NA_character_))
	}
	tryCatch(
		dir.create(dirname(teams_path), recursive = TRUE, showWarnings = FALSE),
		error = function(e) NULL
	)
	ok <- tryCatch(
		file.copy(primary_path, teams_path, overwrite = TRUE, copy.date = TRUE),
		warning = function(w) FALSE,
		error = function(e) FALSE
	)
	if (isTRUE(ok)) {
		if (verbose) message("[dw_save] Teams mirror -> ", teams_path)
		return(invisible(teams_path))
	}
	.dw_warn("SAVE_MIRROR_FAILED", "dw_save", path = primary_path,
		message = sprintf("Teams mirror FAILED for: %s. The file itself was written.", teams_path),
		why = "the deposit now has an earlier version of the file, or none: the folder cannot be written to, or Teams is not in sync.",
		fix = "check that the Teams folder can be reached, then save again with overwrite = TRUE.")
	invisible(NA_character_)
}

#' Carbon-copy a primary write to a specific Z: drive path
#'
#' Internal.  Sibling of [.dw_mirror_to_teams()].  Used by `dw_save()`
#' for the Z: half of the redundant-write contract, where the Z:
#' destination has already been derived (via [.dw_remote_mirrors()]) --
#' this helper carbon-copies and emits "Z: mirror -> ..." log + warning
#' lines, distinct from the Teams mirror label.
#'
#' Non-blocking: warns on copy failure, doesn't stop the primary
#' write.
#'
#' @keywords internal
#' @noRd
.dw_copy_to_z <- function(primary_path, z_path, verbose = TRUE) {
	if (is.na(z_path) || !nzchar(z_path)) {
		return(invisible(NA_character_))
	}
	tryCatch(
		dir.create(dirname(z_path), recursive = TRUE, showWarnings = FALSE),
		error = function(e) NULL
	)
	ok <- tryCatch(
		file.copy(primary_path, z_path, overwrite = TRUE, copy.date = TRUE),
		warning = function(w) FALSE,
		error = function(e) FALSE
	)
	if (isTRUE(ok)) {
		if (verbose) message("[dw_save] Z: mirror -> ", z_path)
		return(invisible(z_path))
	}
	.dw_warn("SAVE_MIRROR_FAILED", "dw_save", path = primary_path,
		message = sprintf("Z: mirror FAILED for: %s. The file itself was written.", z_path),
		why = "Z: now has an earlier version of the file, or none: the drive is not mapped, or the folder cannot be written to.",
		fix = "check that Z: can be reached, then save again with overwrite = TRUE.")
	invisible(NA_character_)
}


#' Test whether a path is on Z: and in no root of the deposit
#'
#' The deposit itself can be on a network drive. Then a path under
#' `dwZDrive` is also under one of the `*Canonical` roots, and a producer
#' saves there.
#'
#' @keywords internal
#' @noRd
.dw_is_only_on_z <- function(path) {
	if (!.dw_path_is_under_z(path)) return(FALSE)
	for (g in c("teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical")) {
		root <- .try_get(g)
		if (is.na(root) || !nzchar(root)) next
		if (!is.na(.dw_rel_under(path, root))) return(FALSE)
	}
	TRUE
}

#' Test whether a path lies under the configured Z: drive root
#'
#' Internal helper used by the v0.4.0 reviewer-mode guard in
#' [dw_save()] to refuse writes that target Z: directly (in addition
#' to the canonical Teams test in [dw_is_canonical()]).
#'
#' @keywords internal
#' @noRd
.dw_path_is_under_z <- function(path) {
	z_root <- .try_get("dwZDrive")
	if (is.na(z_root) || !nzchar(z_root)) return(FALSE)
	!is.na(.dw_rel_under(path, z_root))
}

#' Translate a Teams-canonical path to its Z: drive equivalent
#'
#' Internal helper. Returns `NA_character_` when Z: is not available or
#' `path` does not lie under canonical.
#'
#' @param path Character. Filesystem path under `teamsFolderCanonical`.
#'
#' @return Character path on Z:, or `NA_character_`.
#'
#' @keywords internal
#' @noRd
.dw_z_mirror_path <- function(path) {
	if (!isTRUE(.try_get("dw_z_available"))) return(NA_character_)
	teams_canon <- .try_get("teamsFolderCanonical")
	z_root <- .try_get("dwZDrive")
	if (is.na(teams_canon) || is.na(z_root)) return(NA_character_)
	.dw_swap_root(path, teams_canon, z_root)
}

#' Verify a canonical Teams file matches its Z: drive mirror
#'
#' Compares the file at `path` against the corresponding Z: mirror via
#' either a fast file-size check or a deep sha256 hash. Non-blocking by
#' design: callers act on the returned `status` rather than seeing an
#' immediate `stop()`.
#'
#' @param path Character. Path to a file under `teamsFolderCanonical`.
#' @param compare Character. `"size"` (default, fast) or `"sha256"` (deep,
#' requires the `digest` package).
#'
#' @return A list with `status` and supporting fields. `status` is one of:
#' `"no_z_mirror"`, `"z_missing"`, `"match_size"`, `"size_mismatch"`,
#' `"match_sha256"`, `"sha256_mismatch"`, or `"verify_unavailable"`.
#' A provenance record (`.provenance.json`) that differs only by the block
#' `z_copy`, the mark of a copy that a review added to Z:, matches, and so does
#' an Excel workbook with the same content.
#'
#' @seealso [dw_save()] (carbon-copies on canonical writes) and [dw_use()]
#' (runs an automatic size check on canonical reads).
#' @family io
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @examples
#' # A Teams file and its Z: copy, both made here in a temporary folder
#' root <- tempfile("verify_z_")
#' for (side in c("teams", "z")) {
#'   dir.create(file.path(root, side), recursive = TRUE)
#'   writeLines(c("REF_AREA,OBS_VALUE", "AAA,1"),
#'              file.path(root, side, "dw_ed_edu.csv"))
#' }
#' teamsFolderCanonical <- file.path(root, "teams")
#' dwZDrive <- file.path(root, "z")
#' dw_z_available <- TRUE
#' p <- file.path(root, "teams", "dw_ed_edu.csv")
#' dw_verify_z(p, verbose = FALSE)$status
#' dw_verify_z(p, compare = "sha256", verbose = FALSE)$status
#' rm(teamsFolderCanonical, dwZDrive, dw_z_available)
#'
#' \dontrun{
#' # On a producer laptop, after the profile has run
#' p <- dw_resolve_path(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")
#' res <- dw_verify_z(p, compare = "sha256")
#' if (res$status == "sha256_mismatch") stop("Z: copy differs: ", p)
#' }
#' @export
dw_verify_z <- function(path, compare = c("size", "sha256"), verbose = NULL, debug = NULL) {
	compare <- match.arg(compare)
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	z_path <- .dw_z_mirror_path(path)
	.dw_msg("dw_verify_z", "checking Z: mirror (", compare, ") for ", basename(path), v = v)
	.dw_dbg("dw_verify_z", "z_path=", z_path, d = d)
	if (is.na(z_path)) {
		return(list(status = "no_z_mirror", path = path, z_path = NA_character_))
	}
	if (!file.exists(z_path)) {
		return(list(status = "z_missing", path = path, z_path = z_path))
	}
	if (compare == "size") {
		ps <- file.size(path)
		zs <- file.size(z_path)
		list(status = if (identical(ps, zs) || .dw_same_record(path, z_path)) "match_size" else "size_mismatch",
		 path = path, z_path = z_path,
		 primary_size = ps, z_size = zs)
	} else if (compare == "sha256") {
		if (!requireNamespace("digest", quietly = TRUE)) {
			return(list(status = "verify_unavailable",
			 reason = "digest package not installed"))
		}
		psha <- .dw_sha256_file(path)
		zsha <- .dw_sha256_file(z_path)
		list(status = if (identical(psha, zsha) || .dw_same_record(path, z_path)) "match_sha256" else "sha256_mismatch",
		 path = path, z_path = z_path,
		 primary_sha = psha, z_sha = zsha)
	}
}

# ============================================================================
# isid uniqueness check (Stata-style; inspired by edukit_save)
# ============================================================================

#' Stata-style uniqueness check on a key tuple
#'
#' Raises an informative error if `df` has duplicate rows on the supplied
#' key columns. Inspired by Stata's `isid` (and World Bank's `edukit_save`).
#' Used by [dw_save()] when an `isid =` argument is supplied.
#'
#' @param df Data frame to check.
#' @param keys Character vector of column names that should uniquely
#' identify rows.
#' @param where Character. Context label included in the error message
#' (typically the resolved output path).
#'
#' @return Invisibly, `TRUE` when the check passes. Stops with a sample
#' of duplicates when it fails.
#'
#' @examples
#' df <- data.frame(REF_AREA = c("AGO", "BFA"), value = c(1, 2))
#' dw_isid(df, keys = "REF_AREA")
#' @seealso [dw_save()] (auto-invokes `dw_isid` when an `isid =` argument
#' is passed).
#' @family io
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_isid <- function(df, keys, where = "<unknown>", verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_dbg("dw_isid", "checking ", nrow(df), " rows on [", paste(keys, collapse = ","), "]", d = d)
	missing_keys <- setdiff(keys, names(df))
	if (length(missing_keys) > 0) {
		present <- paste(utils::head(names(df), 10), collapse = ", ")
		if (length(names(df)) > 10) present <- paste0(present, "...")
		stop(sprintf(
			"[cso_toolkit.dw_isid] (%s) keys not in data: %s\n Data columns are: %s\n Fix: check spelling / casing on the key columns, or drop non-existent keys from your isid= argument.",
			where, paste(missing_keys, collapse = ", "), present
		), call. = FALSE)
	}
	if (nrow(df) == 0) return(invisible(TRUE))
	.require("vctrs")
	# Ask first whether any key is repeated, and look for the rows only then:
	# one group per row takes minutes on a table of millions of rows (#708).
	key_cols <- as.data.frame(df)[keys]
	if (vctrs::vec_duplicate_any(key_cols)) {
		.require("tibble")
		dup <- tibble::as_tibble(df)[vctrs::vec_duplicate_detect(key_cols), ]
		n_dup <- nrow(dup)
		sample_show <- utils::head(dup, 5)
		.dw_stop("KEYS_NOT_UNIQUE", sprintf(
			"[cso_toolkit.dw_isid] (%s) %d duplicate row(s) on key (%s).\n First duplicates:\n%s\n Fix: deduplicate before saving (`df <- dplyr::distinct(df, %s, .keep_all = TRUE)`) or extend the key set so the rows become unique.",
			where, n_dup, paste(keys, collapse = ", "),
			paste(utils::capture.output(print(sample_show)), collapse = "\n"),
			paste(keys, collapse = ", ")
		))
	}
	.dw_msg("dw_isid", "OK -- unique on [", paste(keys, collapse = ","), "] (", nrow(df), " rows)", v = v)
	invisible(TRUE)
}

# ============================================================================
# dw_save -- uniform write with auto-dispatch + Z: mirror
# ============================================================================

#' Save an object to disk, dispatching on the file extension
#'
#' Uniform writer for the DW-Production warehouse. Supported extensions:
#' \tabular{ll}{
#' `.csv`, `.tsv`, `.txt` \tab `data.table::fwrite` (default `na=""`,
#' `row.names=FALSE`) \cr
#' `.csv.gz` / `.tsv.gz` \tab `fwrite` with `compress = "gzip"` \cr
#' `.xlsx` \tab `writexl::write_xlsx` (data frame or
#' named list); `openxlsx::saveWorkbook`
#' for `Workbook` objects \cr
#' `.rds` \tab `saveRDS` \cr
#' `.RData` / `.Rdata` / `.rda` \tab `save()` with named-list expansion \cr
#' `.dta` \tab `haven::write_dta` \cr
#' `.parquet` \tab `arrow::write_parquet` \cr
#' `.json` \tab `jsonlite::write_json` \cr
#' `.yml` / `.yaml` \tab `yaml::write_yaml`
#' }
#'
#' **Path resolution** -- pick one:
#' \itemize{
#' \item `path = "..."` -- used as-is (absolute or relative).
#' \item `name = "..."` + optional `sector` / `kind` / `vintage` -- resolved
#' via [dw_resolve_path()] using session-default mode
#' (`teamsWrkData` / `teamsRawData` / `dwMetaData`; these are
#' mode-aware in the profile).
#' }
#'
#' **Mode contract (v0.4.0)** -- enforced at call site.
#' \itemize{
#' \item **Reviewer mode** -- writes resolving under the canonical Teams
#' deposit OR under the configured Z: drive root stop unless
#' `allow_canonical_write = TRUE` (Database Manager bootstrap).
#' The Z: branch is new in v0.4.0; v0.3.0 only refused canonical writes.
#' \item **Producer mode** -- the file must have a place in the deposit
#' (Teams) or on Z:, otherwise `dw_save()` stops. Every successful
#' producer write fans out redundantly to BOTH mirrors when both are
#' configured. When the profile says that Z: is not connected
#' (`dw_z_available` is `FALSE`), the save stands and warns
#' (`SAVE_NO_Z_COPY`). A path on Z: itself stops (`WRITE_NOT_ALLOWED`)
#' unless `allow_canonical_write = TRUE`: Z: is the copy of the deposit.
#' }
#'
#' **Overwrite gate (v0.4.0 strict, v0.4.1 mode-aware)** -- `overwrite =
#' NULL` is the new default sentinel: it resolves to `TRUE` in reviewer
#' mode (scratch writes are safe to re-run; the local repo sandbox under
#' `013_wrkdata/_local/` is gitignored) and `FALSE` in producer mode
#' (must be explicit; re-runs against the canonical deposit require
#' deliberate overwrite confirmation). When explicitly set to `FALSE`,
#' the check examines ALL destinations that will actually be written
#' (primary, Teams mirror, Z: mirror); `dw_save()` stops if any of them
#' already exists. Pass `overwrite = TRUE` to restore the unconditional
#' v0.3.0 behaviour.
#'
#' **Mirror behaviour (v0.4.0)** -- automatic and paired. In producer
#' mode, each successful primary write is carbon-copied to its derived
#' Teams canonical equivalent AND its Z: drive equivalent (whichever are
#' available), along with the `.provenance.json` sidecar. Each mirror is
#' non-blocking: failures emit envelope-shaped `warning()` lines tagged
#' "Teams mirror" or "Z: mirror" but do NOT roll back the primary
#' write. A write into the deposit itself, in producer mode or with
#' `allow_canonical_write = TRUE`, is copied to Z: only.
#'
#' **Quality contract** -- `isid = c("col1","col2",...)` runs [dw_isid()]
#' before writing.
#'
#' **Provenance sidecar** -- `provenance = TRUE` writes
#' `<path>.provenance.json` with timestamp, user, dw_mode, sha256, schema,
#' and the user-supplied `metadata = list(...)` (title, abstract, producer,
#' sources, contact, vintage, ...).
#'
#' **Collaboration model** -- in a project whose `cso_project.yml` sets
#' `collaboration: multi-producer` (see [dw_collaboration()]), a
#' non-reviewer write over an existing output that has a sidecar stops when
#' the file was changed outside `dw_save()` (out-of-band change) or was
#' written by another user after this session started (concurrent write),
#' unless `takeover = TRUE`. A write that simply follows another
#' producer's only prints a note. The sidecar gains the lineage fields
#' `collaboration`, `previous_sha256`, `previous_user`,
#' `previous_written_at`, `git_branch`, `git_commit` (and `takeover` when
#' used). Single-producer projects are unaffected.
#'
#' **Places (from v0.23.0)** -- in a project whose `cso_project.yml` sets
#' `places`, a producer's save goes first to where the original of the file is
#' kept (the repository, unless the file or `original` says Teams or Z:), and
#' is then copied to the other places. The record says where the original is and
#' where the copies are, and the repository always has a copy of the record.
#' `path` names the file: the same path in the repository, on Teams or on Z:
#' means the same file. A save stops when the deposit has a version that this
#' copy of the repository has not read (`FILE_DIFFERS`), when git would commit
#' the file (`SAVE_FILE_IN_GIT`), when Teams cannot be reached
#' (`SAVE_PLACE_NOT_REACHED`) and when the copy to Teams fails
#' (`SAVE_COPY_FAILED`). Without `places` nothing changes.
#'
#' @param x Object to write (data frame for tabular formats; `Workbook` or
#' named list of data frames for `.xlsx`; any R object for `.rds`).
#' @param path Character. Literal output path. Mutually exclusive with
#' `name`.
#' @param name Character. File basename, resolved via [dw_resolve_path()]
#' together with `sector` / `kind` / `vintage`.
#' @param sector Character. Sector folder (e.g. `"ed"`, `"nt"`).
#' @param kind Character. One of `"wrk"`, `"raw"`, `"meta"`. Default
#' `"wrk"`.
#' @param isid Character vector of key columns. If supplied, [dw_isid()] is
#' run before the write.
#' @param metadata Named list merged into the `.provenance.json` sidecar
#' (title, abstract, producer, sources, contact, vintage, ...).
#' @param compress Logical. For `.csv` / `.tsv` / `.txt`, when `TRUE` the
#' path is suffixed with `.gz` and `fwrite(compress = "gzip")` is used.
#' @param dialect Character. Writer dialect for `.csv` / `.tsv` / `.txt`:
#'   - `"fwrite"` (default) -- `data.table::fwrite` path: fast,
#'     `row.names = FALSE`, configurable separator/na.
#'   - `"base"` -- `utils::write.table(..., col.names = NA, qmethod =
#'     "double")` with the dispatched separator. For `.csv` this is
#'     byte-identical to `utils::write.csv(x, file = path)` (which is
#'     itself a wrapper around `write.table` with the same args);
#'     restored in v0.4.1 for backward compatibility with sector
#'     scripts that rely on legacy CSV byte output. For `.tsv` /
#'     `.txt`, produces correct tab-separated output with the same
#'     row.names / quoted-string defaults (rather than silent
#'     CSV-formatted content with a TSV extension; the v0.4.1
#'     implementation called `write.csv()` directly and so hardcoded
#'     comma -- fixed in v0.4.2). Incompatible with `compress = TRUE`
#'     (gzip is fwrite-only; raises an explanatory error).
#' @param overwrite Logical or `NULL` (sentinel). When `NULL` (the
#' v0.4.1 default), the value resolves to `TRUE` in reviewer mode
#' for a sandbox target (scratch writes under the local sandbox are safe
#' to re-run) and `FALSE` otherwise: in producer mode, with no mode set,
#' and for a canonical or Z: target even with `allow_canonical_write`
#' (must be explicit; re-runs against the canonical deposit require
#' deliberate overwrite confirmation). When
#' explicitly set, the check examines ALL destinations that will
#' actually be written (primary, Teams mirror, Z: mirror); `dw_save()`
#' stops if any of them already exists. Pass `TRUE` to replace existing
#' deposits.
#' @param force Logical. Default `FALSE`. Overwriting an EXISTING producer
#' deposit requires confirmation: interactively `dw_save()` prompts `[y/N]`;
#' non-interactively it stops. Pass `force = TRUE` to skip the prompt for a
#' deliberate automated re-deposit. Reviewer-mode sandbox writes are unaffected.
#' The rule is the same in Python and Stata.
#' @param provenance Logical. Whether to write the `.provenance.json`
#' sidecar. Default `TRUE` (skipped for `.RData` / `.rda`).
#' @param vintage Character. Optional vintage tag (e.g. `"2026-05"`)
#' recorded in the sidecar and used by [dw_resolve_path()].
#' @param allow_canonical_write Logical. Bypass the reviewer-mode guard
#' that forbids writes to canonical / Z: roots, and the producer-mode one
#' that forbids a save straight on Z:. The file and its record are also
#' copied to Z: when the path is in the deposit. Default `FALSE`.
#' @param takeover Logical. Multi-producer projects only (see
#' [dw_collaboration()]). Replace an existing output although it was
#' changed outside `dw_save()` (its SHA-256 no longer matches its sidecar)
#' or written by another user after this session started. The takeover is
#' recorded in the new sidecar (`takeover`: user, time, guards overridden).
#' Default `FALSE`. Ignored in single-producer projects. In a project that sets `places` it replaces,
#' whatever the collaboration model, a file of the deposit that has changed
#' since this copy of the repository last read or saved it.
#' @param original Character or `NULL`. `"teams"` or `"z"`: where the original of this file is
#' kept, for this call only, in a project whose `cso_project.yml` sets `places`
#' (from v0.23.0). `NULL` (the default) takes the home of the file's folder.
#' @param review Logical. Reviewer mode only. `TRUE` (the default) checks
#' the file just written against the deposited file of the same place,
#' says the result in one line and, when the project profile sets
#' `dw_records_dir`, writes it into that folder's review file (see the
#' section "The reviewer's check"). `FALSE` skips the check. Ignored in
#' producer mode, where the file written is the deposit.
#' @param fill_z Character or `NULL`. Reviewer mode only: which files the
#' check may add to Z: when they are not there (see the section "The
#' reviewer's check"). `"reproduced"` adds the deposit's copy of a file that
#' this run gives again and `"none"` adds nothing; `"all"` does the
#' same here as `"reproduced"`, and in [dw_use()] adds the files that a run only reads.
#' `NULL` (the default) takes the session's `dw_fill_z`, and `"reproduced"` when that is not set.
#' @param ... Format-specific arguments passed through to the underlying
#' writer (`fwrite`, `write_xlsx`, `saveRDS`, ...), for example `na = "NA"`
#' for a `.csv`. Name them in full: only `x` and `path` are read by
#' position, and an argument with no name after them stops. The legacy
#' `mirror_to_z` keyword (v0.3.0) is silently dropped with a
#' deprecation warning -- Z: mirror is now automatic and paired with
#' the Teams mirror.
#'
#' @section The reviewer's check:
#' In reviewer mode `dw_save()` writes to the sandbox and then checks the
#' file against the deposited file of the same place. The result is one of:
#' `same` (the same bytes), `same rows` (the bytes differ, the rows and
#' the columns do not), `differs`, `not deposited` (the deposit has no such
#' file) and `not checked`: the deposit's folder is not on this machine
#' (a library that is not synced), or the deposited file has no provenance
#' record and is too large to hash or cannot be read, or its record holds
#' no SHA-256 and the file is not there. The line says which. A file with
#' a column more or a column less than the deposited one differs, whatever
#' its rows.
#'
#' The deposited file is not read when it has a provenance record, which
#' holds its SHA-256, its rows, its key columns and the user who deposited
#' it. Without a record the file is hashed, up to
#' `getOption("dw.review_hash_max", 2^30)` bytes; a larger one is `not
#' checked`. When the bytes differ, the rows of a CSV, TSV or TXT file are
#' compared by key (`isid`, or the key columns of the deposit's record)
#' with [dw_compare()], when both files are at most
#' `getOption("dw.review_compare_max", 200 * 1024^2)` bytes.
#'
#' When the project profile sets `dw_records_dir` (a folder; a relative path
#' is taken from `projectFolder`), the result is also written into
#' `<dw_records_dir>/<folder>/review.yml`, one file per folder of the working data
#' and one entry per file: its status, the producer (from the deposit's
#' record), the reviewer (the user of the session), the two checksums and
#' row counts, the rows added, removed and changed when they were
#' compared, and the columns added and removed when the columns differ. The
#' file covers the parts of the folder the files written are in (`covers`:
#' each one's first subfolder, a vintage, or `.` for the folder's own files):
#' deposited files of those parts that have a provenance record and were not
#' written are listed under `not_rerun`, and the deposit's other parts under
#' `not_covered`. An entry stays while its file is in the sandbox; one whose
#' file is gone (an output renamed or removed) is dropped, and said. The
#' file's `verdict` is `differs` when a file differs; else `incomplete` when
#' a file is not deposited, not checked or not rerun; else `reproduces`: a
#' verdict on the parts covered, with the rest named. The only date
#' in it is the deposit's, and it holds no path, so a rerun with the same result leaves it as it was (but
#' for a `.dta`, whose checksum changes with the time it holds). The
#' reviewer's report, `report_reviewer.md`, is written beside it from the
#' same entries, with the time of the review. The
#' check never stops a save: if it fails, a warning says so.
#'
#' A file that is `same` or `same rows` is also looked for on Z:, at the same
#' path below `dwZDrive`. If it is not there, the deposit's file and its record
#' are copied to Z:, and the record there gets the block `z_copy`: who added the
#' copy, when and why (code `REVIEW_Z_FILLED`). Nothing on Z: is replaced:
#' another file or another record there warns (`REVIEW_Z_DIFFERS`), and so does a
#' copy that cannot be made (`REVIEW_Z_NOT_FILLED`). The entry's line `z` says
#' what Z: has, and the verdict does not depend on it.
#'
#' In producer mode, with `dw_records_dir` set, each save of the working data
#' puts an entry into `<dw_records_dir>/<folder>/produced.yml`: who saved the
#' file and when, its rows, keys and vintage, whether it changed since the last
#' deposit, whether it is in the deposit and on Z:, the codes of the warnings of
#' that save, and the inputs in its `metadata`. The producer's report,
#' `report_producer.md`, is written beside it from these entries. If they
#' cannot be written, the save stands and `REPORT_NOT_WRITTEN` warns.
#'
#' @return Invisibly, the resolved output `path`.
#'
#' @examples
#' teamsWrkData <- file.path(tempfile("save_"), "wrk")
#' out <- dw_save(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 2)),
#'                name = "dw_ed_edu.csv", sector = "ed", kind = "wrk",
#'                isid = "REF_AREA", metadata = list(vintage = "2026-05"),
#'                verbose = FALSE)
#' basename(out)
#' file.exists(paste0(out, ".provenance.json"))
#' rm(teamsWrkData)
#'
#' \dontrun{
#' dw_save(edu_sdg_uis,
#'         name = "dw_ed_edu.csv", sector = "ed", kind = "wrk",
#'         isid = c("DATAFLOW", "REF_AREA", "INDICATOR", "TIME_PERIOD"),
#'         metadata = list(
#'           title = "Education indicators -- UNICEF DW format",
#'           producer = "01_dw_prep/012_codes/ed/02_aggregate_uis_sdg.R",
#'           sources = c("UIS bulk SDG_092025", "WPP 2024"),
#'           vintage = "2026-05"
#'         ))
#' }
#' @seealso [dw_use()] for the read counterpart; [dw_isid()] for the
#' uniqueness check; [dw_verify_z()] for the Z: mirror integrity check;
#' [dw_resolve_path()] for the path-resolution rules.
#' @family io
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_save <- function(x,
 path = NULL,
 ...,
 name = NULL, sector = NULL,
 kind = c("wrk", "raw", "meta"),
 isid = NULL,
 metadata = NULL,
 compress = FALSE,
 dialect = c("fwrite", "base"),
 overwrite = NULL,
 force = FALSE,
 provenance = TRUE,
 vintage = NULL,
 allow_canonical_write = FALSE,
 takeover = FALSE,
 original = NULL,
 review = TRUE,
 fill_z = NULL,
 verbose = NULL,
 debug = NULL) {

	.dw_dots_named("dw_save", substitute(list(...)), 'name = "file.csv"')
	kind <- match.arg(kind)
	dialect <- match.arg(dialect)
	dots <- list(...)
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_not_publisher("dw_save", "saves no data")
	fill_z <- .dw_fill_z("dw_save", fill_z)
	said_before <- length(.dw_warn_state$log)

	# v0.4.0 deprecation: `mirror_to_z` is no longer a per-call flag.
	# Producer-mode mirroring to BOTH Z: and Teams is now automatic,
	# controlled by which remote roots the profile makes available.
	if ("mirror_to_z" %in% names(dots)) {
		.dw_warn("SAVE_ARGUMENT_IGNORED", "dw_save",
			message = "`mirror_to_z` is deprecated and ignored.",
			why = "since v0.4.0 a producer's save is copied to Teams and Z: by itself, whichever the profile makes available.",
			fix = "drop it from the call.")
		dots$mirror_to_z <- NULL
	}

	if (is.null(path)) {
		path <- dw_resolve_path(name = name, sector = sector, kind = kind,
		 vintage = vintage)
	}

	# Optional compression: append .gz for CSV/TSV/TXT, and auto-enable
	# compression when the path ALREADY ends in .gz (no caller foot-gun).
	# Applied BEFORE mirror destinations are computed so teams_mirror /
	# z_mirror carry the same `.gz` suffix as the primary write (fixes
	# #25: compressed bytes were previously copied to mirror filenames
	# without the .gz extension, and the overwrite check looked for the
	# uncompressed mirror name and missed any existing .gz mirror).
	# (Backported from DW-Production 00_functions/dw_io.R; see B2 in
	# docs/dw-production-alignment-2026-05-25.md.)
	fmt <- tolower(tools::file_ext(path))
	path_ends_in_gz <- grepl("\\.gz$", path, ignore.case = TRUE)
	if (isTRUE(compress) && fmt %in% c("csv", "tsv", "txt") && !path_ends_in_gz) {
		path <- paste0(path, ".gz")
	} else if (!isTRUE(compress) && path_ends_in_gz) {
		compress <- TRUE
	}

	# Compute remote mirror destinations once (NA if not applicable).
	mirrors <- .dw_remote_mirrors(path)
	teams_mirror <- mirrors$teams
	z_mirror <- mirrors$z

	is_canon <- dw_is_canonical(path)
	is_reviewer <- identical(.dw_mode("dw_save"), "reviewer")
	is_producer <- identical(.dw_mode("dw_save"), "producer")
	# A project that sets `places`: the original goes to its home, and this
	# clone's base is compared with the deposit before anything is written.
	at <- if (is_producer && !isTRUE(allow_canonical_write)) .dw_save_at(path, original, takeover)
	if (!is.null(at)) {
		path <- at$path
		teams_mirror <- at$teams_copy
		z_mirror <- at$z_copy
		is_canon <- FALSE
		if (!isTRUE(provenance)) {
			.dw_warn("SAVE_ARGUMENT_IGNORED", "dw_save",
				message = sprintf("`provenance = FALSE` is ignored for %s.", at$name),
				why = "the project sets `places`, and the record is what its repository keeps of a data file.",
				fix = "drop it from the call.")
			provenance <- TRUE
		}
	}
	.dw_msg("dw_save", "writing ", basename(path), v = v)
	.dw_dbg("dw_save", "path=", path, " | fmt=", fmt, d = d)
	.dw_dbg("dw_save", "mode=", .try_get("dw_mode"), " | canonical=", is_canon, " | teams=", teams_mirror, " | z=", z_mirror, d = d)

	# === Lenient overwrite default (v0.4.1) ===
	# Resolve the `overwrite = NULL` sentinel based on mode:
	#   reviewer mode -> TRUE  (scratch writes are safe to re-run; the local
	#                          repo sandbox under <wrk>/_local/ is gitignored
	#                          and easy to nuke + re-run by design), for a
	#                          sandbox target only: a canonical or Z: target
	#                          needs an explicit overwrite, even with
	#                          allow_canonical_write (step 4, decision 1)
	#   producer mode -> FALSE (must be explicit; re-runs against the canonical
	#                          deposit require deliberate overwrite confirmation)
	#   mode unset    -> FALSE (safe default; matches v0.4.0 strict for
	#                          backward compat when dw_mode is not set)
	#
	# Background: v0.4.0 shipped with `overwrite = FALSE` uniform across both
	# modes (strict). Reviewer-mode pipelines hit this on every re-run of
	# scratch outputs, which is friction without safety benefit. v0.4.1
	# relaxes only the reviewer side.
	# dw_is_canonical() counts a path under dwZDrive as canonical, so
	# is_canon covers the Z: target too.
	if (is.null(overwrite)) {
		overwrite <- isTRUE(is_reviewer) && !is_canon
	}

	# === Reviewer-mode write guard (v0.4.0: broadened) ===
	# Refuse any write whose primary path lands under a canonical root OR
	# under the Z: drive root. Local sandbox writes still allowed.
	if (is_reviewer && !isTRUE(allow_canonical_write)) {
		under_z <- .dw_path_is_under_z(path)
		if (is_canon || under_z) {
			where <- if (under_z) "Z: drive" else "canonical (Teams) deposit"
			.dw_stop("WRITE_NOT_ALLOWED", sprintf(
				"[cso_toolkit.dw_save] Reviewer mode forbids writes to %s: %s\n Reviewer sessions must keep canonical / Z: deposits read-only to preserve vintage permanence; writes go to the local repo sandbox.\n Fix:\n 1. Resolve a sandbox path instead (the profile's `teamsWrkData` should point there in reviewer mode), OR\n 2. If this is a deliberate Database Manager bootstrap, pass `allow_canonical_write = TRUE`.",
				where, path
			), path = path)
		}
	}

	# === A producer saves in the deposit; Z: is its copy ===
	# A file saved straight on Z: would not be in the deposit, or would
	# differ from the one there, and nothing would say so.
	if (is.null(at) && is_producer && !isTRUE(allow_canonical_write) && .dw_is_only_on_z(path)) {
		.dw_stop("WRITE_NOT_ALLOWED", sprintf(
			"[cso_toolkit.dw_save] A producer's file is not saved straight on the Z: drive: %s\n Why: Z: holds the copy of the deposit, which dw_save makes by itself. A file saved only there is missing from the deposit, or differs from the one it has.\n Fix: save it at its place in the deposit (under teamsWrkData or teamsRawData), or pass `allow_canonical_write = TRUE` to write on Z: alone on purpose.",
			path
		), path = path)
	}

	# === Producer-mode pre-flight (v0.4.0: at least one remote required) ===
	# When primary is a repo-local sandbox write (i.e. NOT itself the
	# canonical artifact), at least one of Teams or Z: must be reachable
	# so the deposit is recoverable. Skip when allow_canonical_write
	# bypasses the contract (rare DBM bootstrap path).
	if (is.null(at) && is_producer && !isTRUE(allow_canonical_write) && !is_canon) {
		if (is.na(teams_mirror) && is.na(z_mirror)) {
			stop(
				"[cso_toolkit.dw_save] A producer's file must also go to the ",
				"deposit (Teams) or to Z:, and neither has a place for ", path, "\n",
				" Why: a producer's output that is only on one computer cannot be ",
				"reviewed or recovered.\n",
				" Fix: write under `teamsWrkData` or `teamsRawData`, with ",
				"`teamsWrkDataCanonical` or `teamsRawDataCanonical` set, and ",
				"`dwZDrive` with `dw_z_available <- TRUE` for Z:. For a scratch file, ",
				"use a plain writer such as `write.csv()`.",
				call. = FALSE
			)
		}
	}

	# === Overwrite check (v0.4.0: destinations that will actually be written) ===
	# Refuse if primary OR (when the write will fan out) Teams/Z: mirror
	# already exists, unless caller passed `overwrite = TRUE`. Default
	# flipped from TRUE to FALSE in v0.4.0 (breaking change).
	will_fan_out <- is_producer || (is_canon && isTRUE(allow_canonical_write))
	if (!isTRUE(overwrite)) {
		existing <- character(0)
		if (file.exists(path)) existing <- c(existing, path)
		if (will_fan_out) {
			if (!is.na(teams_mirror) && file.exists(teams_mirror)) {
				existing <- c(existing, teams_mirror)
			}
			if (!is.na(z_mirror) && file.exists(z_mirror)) {
				existing <- c(existing, z_mirror)
			}
		}
		if (length(existing) > 0) {
			.dw_stop("FILE_EXISTS", paste0(
				"[cso_toolkit.dw_save] File exists at the following ",
				"destination(s) and `overwrite = FALSE`:\n ",
				paste(existing, collapse = "\n "),
				"\n Fix: pass `overwrite = TRUE` to confirm intentional ",
				"replacement, or write to a different path. ",
				"(Default flipped from TRUE to FALSE in v0.4.0; see NEWS.md ",
				"migration notes.)"
			), path = path)
		}
	}

	# === Multi-producer guards + lineage (cso_project.yml) ===
	# NULL in a single-producer project (no cso_project.yml, or
	# `collaboration: single-producer`): the sidecar is then unchanged. In a
	# multi-producer project, an existing output with a sidecar is refused
	# when it was changed outside dw_save() or written by another user after
	# this session started, unless `takeover = TRUE`; reviewer sessions write
	# to the sandbox and skip the guards. See dw_project.R.
	lineage <- .dw_collab_preflight(if (is.null(at)) path else at$deposit, takeover = takeover,
	                                is_reviewer = is_reviewer, based = !is.null(at), v = v, d = d)
	# With `places`, every project records what a takeover replaced.
	if (!is.null(at) && length(at$overrode)) {
		lineage$takeover <- list(user = .dw_current_user(), at = .dw_now_iso(), overrode = I(at$overrode))
	}

	# === Producer overwrite confirmation ===
	# Overwriting an EXISTING producer deposit is destructive, so it requires
	# explicit confirmation: an interactive [y/N] prompt, or `force = TRUE` for a
	# deliberate automated re-deposit. A non-interactive run without `force` stops
	# rather than silently clobbering canonical. Reviewer sandbox writes (which
	# default overwrite = TRUE) never reach here: is_producer is FALSE for them.
	if (isTRUE(overwrite) && is_producer && !isTRUE(force)) {
		overwriting <- character(0)
		if (file.exists(path)) overwriting <- c(overwriting, path)
		if (will_fan_out) {
			if (!is.na(teams_mirror) && file.exists(teams_mirror)) overwriting <- c(overwriting, teams_mirror)
			if (!is.na(z_mirror) && file.exists(z_mirror)) overwriting <- c(overwriting, z_mirror)
		}
		if (length(overwriting) > 0) {
			if (interactive()) {
				message("[cso_toolkit.dw_save] About to OVERWRITE existing deposit(s):\n ",
					paste(overwriting, collapse = "\n "))
				ans <- tolower(trimws(readline("  Overwrite? [y/N]: ")))
				if (!ans %in% c("y", "yes")) {
					.dw_stop("FILE_EXISTS", "[cso_toolkit.dw_save] Overwrite declined at the prompt -- nothing written.\n Fix: re-run and answer 'y' to overwrite, or write to a different path.", path = path)
				}
			} else {
				.dw_stop("FILE_EXISTS", sprintf(
					"[cso_toolkit.dw_save] Refusing to overwrite an existing producer deposit non-interactively:\n %s\n Fix: run interactively to confirm at the prompt, or pass `force = TRUE` for a deliberate automated re-deposit.",
					paste(overwriting, collapse = "\n ")), path = path)
			}
		}
	}

	# Quality contract -- isid before write
	if (!is.null(isid) && is.data.frame(x)) {
		dw_isid(x, keys = isid, where = path, verbose = FALSE, debug = d)
	}

	dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
	tmp_path <- paste0(path, ".tmp")
	if (file.exists(tmp_path)) file.remove(tmp_path)

	fmt_for_dispatch <- tolower(tools::file_ext(sub("\\.gz$", "", path,
	 ignore.case = TRUE)))
	if (inherits(x, "dw_frozen_text")) {
		# The text of a frozen fetch, kept as it was sent (dw_api.R).
		writeBin(charToRaw(enc2utf8(x$text)), tmp_path)
	# `dots`, not `...`: without the arguments that are ignored (mirror_to_z).
	} else do.call(function(...) switch(fmt_for_dispatch,
		csv = .write_csv(x, tmp_path, sep = ",",  compress = compress,
		                 dialect = dialect, ...),
		tsv = .write_csv(x, tmp_path, sep = "\t", compress = compress,
		                 dialect = dialect, ...),
		txt = .write_csv(x, tmp_path, sep = "\t", compress = compress,
		                 dialect = dialect, ...),
		xlsx = .write_xlsx(x, tmp_path, ...),
		xlsm = stop(sprintf(
			"[cso_toolkit.dw_save] A workbook with macros (.xlsm) is not written (path: %s).\n Why: the writer would drop the macros, and the file would say it has them.\n Fix: save as .xlsx.",
			path
		), call. = FALSE),
		rds = saveRDS(x, file = tmp_path, ...),
		rdata = .write_rdata(x, tmp_path, ...),
		"rda" = .write_rdata(x, tmp_path, ...),
		dta = { .require("haven"); haven::write_dta(x, path = tmp_path, ...) },
		parquet = { .require("arrow"); arrow::write_parquet(x, sink = tmp_path, ...) },
		json = { .require("jsonlite"); jsonlite::write_json(x, path = tmp_path,
		 auto_unbox = TRUE,
		 pretty = TRUE, ...) },
		yml = { .require("yaml"); yaml::write_yaml(x, file = tmp_path, ...) },
		yaml = { .require("yaml"); yaml::write_yaml(x, file = tmp_path, ...) },
		.dw_stop("FORMAT_NOT_SUPPORTED", sprintf(
			"[cso_toolkit.dw_save] Unsupported file extension '%s' (path: %s).\n Supported extensions: csv, tsv, txt, xlsx, rds, RData, rda, dta, parquet, json, yml, yaml\n Fix: rename the output so it has one of the supported extensions.",
			fmt_for_dispatch, path
		), path = path)
	), dots, quote = TRUE)

	# What the producer's report compares with (dw_review.R).
	produced <- if (is_producer && exists(".dw_produced_before", mode = "function")) .dw_produced_before(if (is.null(at)) path else at$teams, said_before)

	# The record first, then the file's final name.
	prov_sha <- .dw_commit(tmp_path, path, record = if (isTRUE(provenance) && (!is.null(at) || !fmt_for_dispatch %in% c("rdata", "rda"))) {
		function() .write_provenance(path, x, fmt = fmt_for_dispatch, vintage = vintage, metadata = metadata,
		                             isid = isid, lineage = lineage, file = tmp_path, at = at)
	})

	# === The reviewer's check against the deposit (dw_review.R) ===
	# A sandbox write only: with allow_canonical_write the file written is
	# the deposit itself. Never stops the save.
	if (is_reviewer && !is_canon && isTRUE(review)) {
		if (exists(".dw_review_after_save", mode = "function")) {
			.dw_review_after_save(path, x, isid, v, d, sha = prov_sha, fill_z = fill_z)
		} else if (!isTRUE(getOption("dw.review_missing_said"))) {
			# A project that vendors dw_io.R without dw_review.R: say so once.
			options(dw.review_missing_said = TRUE)
			.dw_msg("dw_save", "the reviewer's check against the deposit is skipped: dw_review.R is not sourced. ",
			        "Vendor it beside dw_io.R, or pass review = FALSE.", v = TRUE)
		}
	}

	# === Producer-mode redundant mirror writes (v0.4.0) ===
	# Mirror to Teams + Z: whenever the profile makes either available.
	# Single-mount scenarios (only Teams OR only Z:) succeed for that
	# one mirror; double-mount writes to both.  Reviewer-mode never
	# reaches here (guarded above).
	#
	# Copy semantics: Teams uses `.dw_mirror_to_teams()` (envelope-shaped
	# "Teams mirror -> ..." log + warning); Z: uses `.dw_copy_to_z()`
	# so a Z: copy failure is labelled "Z: mirror -> ..." in logs and
	# warnings.  Both helpers carbon-copy non-blocking.
	# A canonical primary has no Teams mirror, so only Z: gets a copy: a
	# producer's usual save, and one with allow_canonical_write in any mode.
	if (!is.null(at)) {
		.dw_save_copies(at, v = v)
	} else if (will_fan_out) {
		sidecar <- paste0(path, ".provenance.json")
		if (!is.na(teams_mirror)) {
			.dw_mirror_to_teams(path, teams_mirror, verbose = v)
			if (file.exists(sidecar)) {
				.dw_mirror_to_teams(sidecar,
				 paste0(teams_mirror, ".provenance.json"),
				 verbose = FALSE)
			}
		}
		if (!is.na(z_mirror)) {
			.dw_copy_to_z(path, z_mirror, verbose = v)
			if (file.exists(sidecar)) {
				.dw_copy_to_z(sidecar,
				 paste0(z_mirror, ".provenance.json"),
				 verbose = FALSE)
			}
		} else if (identical(.try_get("dw_z_available"), FALSE) && !.dw_is_only_on_z(path) &&
		           (is_canon || !is.na(teams_mirror))) {
			# Said only when the profile looked for Z: and did not find it: a
			# project that sets no `dw_z_available` has no Z: to miss.
			.dw_warn("SAVE_NO_Z_COPY", "dw_save", path = path,
				message = sprintf("Z: is not connected, so %s was saved without its copy there.", basename(path)),
				why = "Z: now has an earlier version of the file, or none, and dw_publish() does not accept a file that Z: lacks.",
				fix = "connect Z: and load the profile again, then save the file again with overwrite = TRUE (and force = TRUE in a script).")
		}
	}
	if (!is.null(produced)) .dw_produced_after(if (is.null(at)) path else at$teams, produced, if (is.data.frame(x)) nrow(x) else NA_real_, isid, prov_sha)

	invisible(path)
}

#' Where a producer's save goes in a project that sets `places`, and whether it may
#'
#' Compares what this clone last had with the deposit, so that a colleague's
#' file is never replaced without `takeover`. Nothing is written here.
#' @return `NULL`: no `places`, or not one of its files; the save goes on as
#'   without it. Else [.dw_where()]'s list with `path` (the original),
#'   `deposit` (the shared file it was compared with), `teams_copy` and
#'   `z_copy` (`NA`: none), `pending` (the block `places` while the copies are
#'   being made) and `overrode` (what a takeover passed).
#' @param compare `FALSE`: do not compare. For the downloads, which compare the
#'   content of every place themselves and replace nothing without `overwrite`.
#' @keywords internal
#' @noRd
.dw_save_at <- function(path, original = NULL, takeover = FALSE, compare = TRUE) {
	if (!is.null(original) && !(is.character(original) && length(original) == 1L && original %in% c("teams", "z", if (!compare) "repo"))) {
		stop("[cso_toolkit.dw_save] `original` must be \"teams\" or \"z\".\n Fix: leave it out to use the folder's home in cso_project.yml.", call. = FALSE)
	}
	at <- .dw_where(path, original)
	if (is.null(at)) {
		if (is.null(original)) return(NULL)
		stop(sprintf("[cso_toolkit.dw_save] `original` is for a file of the raw or the working data, and %s is neither.\n Fix: drop `original`, or save under teamsRawData or teamsWrkData.", path), call. = FALSE)
	}
	on_z <- at$home == "z"
	z_here <- !is.na(at$z) && dir.exists(.try_get("dwZDrive"))
	z_named <- !is.na(.dw_str1(.try_get("dwZDrive")))
	canon <- .try_get(if (startsWith(at$name, "raw/")) "teamsRawDataCanonical" else "teamsWrkDataCanonical")
	teams_here <- !is.na(at$teams) && dir.exists(canon)
	at$path <- switch(at$home, repo = at$repo, teams = at$teams, z = at$z)
	at$deposit <- if (on_z) at$z else at$teams
	reached <- teams_here && (!on_z || z_here)
	if (!reached) {
		.dw_stop("SAVE_PLACE_NOT_REACHED", sprintf(
			"[cso_toolkit.dw_save] %s cannot be reached, so %s was not saved.\n Why: %s.\n Fix: %s, load the profile again, and save again.",
			if (teams_here) "Z:" else "The Teams folder", at$name,
			if (teams_here) "the original of this file is kept on Z:" else "nobody can tell whether a colleague has changed the file there, and it would have no copy",
			if (teams_here) "connect Z:" else "check that the Teams folder is synchronised on this computer and that the profile points to it"),
			path = at$path)
	}
	if (at$home == "repo") .dw_save_not_in_git(at$repo)
	base <- .dw_base_get(at$root, at$name)
	do <- if (compare) .dw_base_decide(base, if (at$home == "repo") .dw_base_key(at$repo) else "", .dw_base_key(at$deposit))[["save"]] else "save"
	at$overrode <- character(0)
	if (do != "save") {
		rec <- if (file.exists(at$deposit)) .dw_read_record(at$deposit)
		by <- .dw_str1(rec$user)
		who <- if (is.na(by)) "" else sprintf(" The deposit's file was saved by %s%s.", by, if (is.na(.dw_str1(rec$written_at))) "" else paste0(" at ", rec$written_at))
		if (!isTRUE(takeover)) {
			.dw_stop("FILE_DIFFERS", sprintf(
				"[cso_toolkit.dw_save] %s was not saved: it would replace a file that this copy of the repository has not read.\n Why: %s.%s\n Fix: read it first with dw_use(), which brings the deposit's file here, and run the step again; or, if you have checked it and mean to replace it, pass `takeover = TRUE`, which the record keeps.",
				at$name,
				switch(do, stop_unread = "the deposit has a file with this name, and it was never read or saved from here",
				       stop_theirs = if (file.exists(at$deposit)) "the deposit's file has changed since it was last read or saved here" else "somebody has deleted the deposit's file since it was last read or saved here",
				       stop_both = "the file here and the deposit's file have both changed since they were last the same"),
				who), path = at$deposit)
		}
		at$overrode <- switch(do, stop_unread = "never_read", stop_theirs = "deposit_changed", stop_both = c("deposit_changed", "local_changed"))
	}
	at$teams_copy <- if (at$home == "teams") NA_character_ else at$teams
	at$z_copy <- if (on_z || !z_here) NA_character_ else at$z
	at$pending <- c(repo = if (at$home == "repo") "original" else "manifest only",
	                teams = if (at$home == "teams") "original" else "pending",
	                z = if (on_z) "original" else if (z_here) "pending" else if (z_named) "not connected" else "not used")
	at
}

#' Whether a rule ignores every one of these files, asked in one call
#' @keywords internal
#' @noRd
.dw_git_ignores_all <- function(paths) {
	dir <- dirname(paths[1])
	while (!dir.exists(dir) && !identical(dirname(dir), dir)) dir <- dirname(dir)
	ask <- tempfile("dw_git_")
	on.exit(unlink(ask))
	writeBin(charToRaw(paste0(paste(enc2utf8(paths), collapse = "\n"), "\n")), ask)
	out <- tryCatch(suppressWarnings(system2("git", c("-C", shQuote(dir), "check-ignore", "--stdin"), stdin = ask, stdout = TRUE,
	                                         stderr = FALSE, timeout = .dw_git_timeout())), error = function(e) character(0))
	is.null(attr(out, "status")) && length(out) == length(paths)
}

#' Stop when Git would track a file that a producer saves in the repository
#' @param more Other files of the same folder, as those of a zip, in one question.
#' @keywords internal
#' @noRd
.dw_save_not_in_git <- function(path, more = character(0)) {
	if (length(more) && .dw_git_ignores_all(c(path, more))) return(invisible(NULL))
	path <- Find(.dw_git_would_track, c(path, more))
	if (is.null(path)) return(invisible(NULL))
	.dw_stop("SAVE_FILE_IN_GIT", sprintf(
		"[cso_toolkit.dw_save] Git would track %s, so it was not saved.\n Why: the project keeps this folder's data out of Git; only the record of each file is committed.\n Fix: add the folder to .gitignore (templates/gitignore has the lines), and take the file out of Git if it is there already: git rm --cached.",
		path), path = path)
}

#' Whether Git would track a file: it does already, or no rule ignores it
#' @return `FALSE` also outside a repository and when git does not answer.
#' @keywords internal
#' @noRd
.dw_git_would_track <- function(path) identical(.dw_git_ignored(path), FALSE)

#' Whether a rule leaves a file out of Git
#' @return `FALSE` also for a file Git tracks already; `NA` outside a
#'   repository and when git does not answer.
#' @keywords internal
#' @noRd
.dw_git_ignored <- function(path) {
	dir <- dirname(path)
	while (!dir.exists(dir) && !identical(dirname(dir), dir)) dir <- dirname(dir)
	st <- tryCatch(suppressWarnings(system2("git", c("-C", shQuote(dir), "check-ignore", "-q", shQuote(path)),
	                                        stdout = FALSE, stderr = FALSE, timeout = .dw_git_timeout())), error = function(e) 127L)
	switch(as.character(st), "0" = TRUE, "1" = FALSE, NA)
}

#' Whether the record that is there says the same as a new one would
#'
#' The file's SHA-256, its keys, vintage and metadata are the same, and the
#' copies were made. Then it stays as it is, so that a run that changes
#' nothing leaves nothing to commit.
#' @keywords internal
#' @noRd
.dw_record_stands <- function(sidecar, new) {
	old <- if (file.exists(sidecar)) tryCatch(jsonlite::read_json(sidecar), error = function(e) NULL)
	if (!is.list(old) || .dw_made_by_read(old)) return(FALSE)
	new <- tryCatch(jsonlite::fromJSON(jsonlite::toJSON(new, auto_unbox = TRUE), simplifyVector = FALSE), error = function(e) NULL)
	if (is.null(new) || is.na(.dw_str1(old$sha256))) return(FALSE)
	for (k in c("path", "format", "sha256", "isid", "vintage", "metadata", "schema")) if (!identical(old[[k]], new[[k]])) return(FALSE)
	want <- unlist(new$places)
	had <- unlist(old$places)
	if (!identical(names(had), names(want))) return(FALSE)
	all(had == want | (want == "pending" & had == "copy") | (want == "not connected" & had == "copy"))
}

#' Write what became of the copies into a record, and leave every other byte
#' @param places Named character: `repo`, `teams`, `z`.
#' @keywords internal
#' @noRd
.dw_record_places <- function(sidecar, places) {
	txt <- rawToChar(readBin(sidecar, "raw", n = file.size(sidecar)))
	Encoding(txt) <- "UTF-8"
	out <- .dw_text_places(txt, places)
	if (!identical(out, txt)) writeBin(charToRaw(enc2utf8(out)), sidecar)
	invisible(NULL)
}

#' The text of a record, with another block `places`
#' @keywords internal
#' @noRd
.dw_text_places <- function(txt, places) {
	new <- sprintf("\"places\": {\n    \"repo\": \"%s\",\n    \"teams\": \"%s\",\n    \"z\": \"%s\"\n  }", places[["repo"]], places[["teams"]], places[["z"]])
	sub("\"places\": \\{[^}]*\\}", new, txt)
}

#' What became of the copies of a download, and what to say about it
#'
#' Teams must have the file, as for [dw_save()]: without it the call stops,
#' after the records say so.
#' @param at From [.dw_save_at()].
#' @param made Of `"teams"` and `"z"`, the copies that were made.
#' @param had The block in the record of the same file: a copy on Z: that was
#'   made before is still there when Z: is not connected.
#' @return The block `places`.
#' @keywords internal
#' @noRd
.dw_places_made <- function(at, made, had = NULL) {
	p <- at$pending
	if (p[["z"]] == "not connected" && identical(.dw_str1(as.list(had)$z), "copy")) p[["z"]] <- "copy"
	for (k in c("teams", "z")) if (p[[k]] == "pending") p[[k]] <- if (k %in% made) "copy" else "failed"
	p
}
.dw_places_say <- function(at, places, fn, what) {
	if (places[["teams"]] == "failed") .dw_stop("SAVE_COPY_FAILED", sprintf(
		"[cso_toolkit.%s] %s was saved, but its copy on Teams could not be made: %s\n Why: colleagues and reviewers read the file there, and would get the earlier one or none.\n Fix: check that the Teams folder can be written to and that the file is not open, then call again.",
		fn, what, at$teams), path = at$path)
	if (places[["z"]] == "not connected") .dw_warn("SAVE_NO_Z_COPY", fn, path = at$path,
		message = sprintf("Z: is not connected, so %s was saved without its copy there.", what),
		why = "Z: now has an earlier version of the file, or none, and dw_publish() does not accept a file that Z: lacks.",
		fix = "connect Z: and load the profile again, then call again; with overwrite = TRUE, if Z: has an earlier version.")
}

#' Copy a file and its record to another place, and check the copy
#'
#' The copy is made and checked under another name; then the record, then the
#' file's own name. If that fails, the record that was there is put back.
#' @param sha The SHA-256 the copy must have.
#' @param has_rec Whether the record goes with it.
#' @param rec The record that goes with it.
#' @return `TRUE`, or `FALSE` with everything as it was.
#' @keywords internal
#' @noRd
.dw_put_copy <- function(from, to, sha, has_rec, rec = paste0(from, ".provenance.json")) {
	ext <- ".provenance.json"
	dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
	tmp <- paste0(to, ".tmp")
	to_rec <- paste0(to, ext)
	before <- if (file.exists(to_rec)) tryCatch(readBin(to_rec, "raw", n = file.size(to_rec)), error = function(e) NULL)
	wrote <- FALSE
	ok <- tryCatch({
		good <- .dw_copy_file(from, tmp) && identical(.dw_sha256_file(tmp), sha)
		if (good && has_rec) {
			wrote <- TRUE
			good <- .dw_copy_file(rec, to_rec)
		}
		good && file.rename(tmp, to)
	}, warning = function(w) FALSE, error = function(e) FALSE)
	if (!isTRUE(ok)) {
		if (file.exists(tmp)) unlink(tmp)
		if (wrote) try(if (is.null(before)) unlink(to_rec) else writeBin(before, to_rec), silent = TRUE)
	}
	isTRUE(ok)
}

#' Make the copies of a saved original, check them, and finish the records
#'
#' In each place the copy is compared with the original by SHA-256 before it
#' takes the file's name, and the record goes before it. A failed copy on Teams stops, with the
#' original kept and the base as it was; one on Z: warns.
#' @param at From [.dw_save_at()].
#' @keywords internal
#' @noRd
.dw_save_copies <- function(at, v = TRUE) {
	ext <- ".provenance.json"
	rec <- paste0(at$path, ext)
	has_rec <- file.exists(rec)
	sha <- .dw_sha256_file(at$path)
	places <- at$pending
	if (has_rec) {
		had <- unlist(tryCatch(jsonlite::read_json(rec)$places, error = function(e) NULL))
		if (identical(places[["z"]], "not connected") && identical(unname(had["z"]), "copy")) places[["z"]] <- "copy"
	}
	finish <- function() {
		if (!has_rec) return(invisible(NULL))
		.dw_record_places(rec, places)
		to <- c(if (at$home != "repo") at$repo, if (places[["teams"]] == "copy") at$teams, if (places[["z"]] == "copy" && !is.na(at$z_copy)) at$z)
		for (f in paste0(to, rep(ext, length(to)))) {
			dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
			if (!isTRUE(tryCatch(.dw_copy_file(rec, f), warning = function(w) FALSE, error = function(e) FALSE))) {
				.dw_warn("SAVE_RECORD_INCOMPLETE", "dw_save", path = at$name,
					message = sprintf("The record could not be written: %s. The file itself was saved.", f),
					why = "the folder cannot be written to, or the record is open in another program.",
					fix = "check the folder, then save again with overwrite = TRUE.")
			}
		}
	}
	if (!is.na(at$teams_copy)) {
		ok <- .dw_put_copy(at$path, at$teams_copy, sha, has_rec)
		places[["teams"]] <- if (ok) "copy" else "failed"
		if (!ok) {
			finish()
			.dw_stop("SAVE_COPY_FAILED", sprintf(
				"[cso_toolkit.dw_save] %s was saved, but its copy on Teams could not be made or is not the same: %s\n Why: colleagues and reviewers read the file there, and would get the earlier one or none.\n Fix: check that the Teams folder can be written to and that the file is not open, then save again with overwrite = TRUE.",
				at$path, at$teams_copy), path = at$path)
		}
		if (v) message("[dw_save] Teams copy -> ", at$teams_copy)
	}
	if (!is.na(at$z_copy)) {
		ok <- .dw_put_copy(at$path, at$z_copy, sha, has_rec)
		places[["z"]] <- if (ok) "copy" else "failed"
		if (ok) {
			if (v) message("[dw_save] Z: copy -> ", at$z_copy)
		} else {
			.dw_warn("SAVE_MIRROR_FAILED", "dw_save", path = at$path,
				message = sprintf("The copy on Z: could not be made, or is not the same: %s. The file itself was saved.", at$z_copy),
				why = "Z: now has an earlier version of the file, or none: the drive is not mapped, or the folder cannot be written to.",
				fix = "check that Z: can be reached, then save again with overwrite = TRUE.")
		}
	} else if (at$pending[["z"]] == "not connected") {
		.dw_warn("SAVE_NO_Z_COPY", "dw_save", path = at$path,
			message = sprintf("Z: is not connected, so %s was saved without its copy there.", basename(at$path)),
			why = "Z: now has an earlier version of the file, or none, and dw_publish() does not accept a file that Z: lacks.",
			fix = "connect Z: and load the profile again, then save the file again with overwrite = TRUE (and force = TRUE in a script).")
	}
	finish()
	.dw_base_set(at$root, at$name, .dw_base_key(at$path))
	invisible(places)
}

#' Write a file's record, then give the file its final name
#'
#' The record goes first, so that a write cut short never leaves a file
#' without one (#607): what is left is a file that does not match its record,
#' which every check reports. If the file cannot take its name, the record
#' that was there before is put back.
#'
#' The rename is retried: on Windows it can fail for a moment while OneDrive
#' or a virus scan holds the destination.
#' @param tmp_path,path The file as written, and its final name.
#' @param record Function that writes the record and returns the file's
#'   SHA-256, or `NULL` for no record.
#' @return What `record()` returned, invisibly.
#' @keywords internal
#' @noRd
.dw_commit <- function(tmp_path, path, record = NULL) {
	sidecar <- paste0(path, ".provenance.json")
	had <- file.exists(sidecar)
	before <- if (!is.null(record) && had) {
		tryCatch(readBin(sidecar, "raw", n = file.size(sidecar)), error = function(e) NULL)
	}
	undo <- function() {
		if (file.exists(tmp_path)) file.remove(tmp_path)
		if (!is.null(before)) writeBin(before, sidecar)
		else if (!is.null(record) && !had && file.exists(sidecar)) file.remove(sidecar)
	}
	sha <- if (is.null(record)) NULL else tryCatch(record(), error = function(e) { undo(); stop(e) })

	max_attempts <- 5L
	ok <- FALSE
	for (attempt in seq_len(max_attempts)) {
		ok <- tryCatch(file.rename(tmp_path, path), warning = function(w) FALSE, error = function(e) FALSE)
		if (isTRUE(ok)) break
		if (attempt < max_attempts) Sys.sleep(0.25 * 2^(attempt - 1))   # 0.25, 0.5, 1, 2 s
	}
	if (!isTRUE(ok)) {
		undo()
		stop(sprintf(
			"[cso_toolkit.dw_save] Atomic rename %s -> %s failed after %d attempts.\n Fix: make sure the destination is not open in another process (Excel locks .xlsx files), then retry.",
			tmp_path, path, max_attempts
		), call. = FALSE)
	}
	invisible(sha)
}

# ---- internal writers ------------------------------------------------------

#' CSV/TSV/TXT writer (data.table::fwrite wrapper)
#'
#' Internal. Defaults match the warehouse convention (`na = ""`,
#' `row.names = FALSE`).
#'
#' @param x Data frame.
#' @param path Character. Output path.
#' @param sep Character. Field separator. Default `","`.
#' @param na Character. NA representation. Default `""`.
#' @param row.names Logical. Include row names. Default `FALSE`.
#' @param compress Logical. If `TRUE`, gzip output (passes
#' `compress = "gzip"` to `fwrite`).
#' @param ... Passed to `data.table::fwrite`.
#'
#' @return Invisibly, the result of `fwrite`.
#'
#' @keywords internal
#' @noRd
.write_csv <- function(x, path, sep = ",", na = "",
 compress = FALSE, dialect = "fwrite", ...) {
	# Note: `row.names` is intentionally NOT a named parameter here, so
	# that callers passing it via dw_save(..., row.names = TRUE) flow it
	# through `...` to data.table::fwrite (which honours it). Prior to
	# v0.4.2 row.names = FALSE was declared in the signature but never
	# plumbed to either writer, so the argument was silently ignored
	# (Copilot finding on PR #29). For the "base" dialect the call uses
	# the underlying write.table default (row.names = TRUE) which
	# preserves byte-parity with utils::write.csv().
	# v0.4.1 restore + v0.4.2 separator fix.
	#
	# v0.4.1 restored the `dialect` parameter that v0.4.0 silently dropped,
	# so callers depending on byte-parity with legacy utils::write.csv()
	# could keep that contract.
	#
	# v0.4.2 fixes a Copilot-flagged silent-CSV bug: v0.4.1's dialect="base"
	# branch called `utils::write.csv(x, file = path)`, which hardcodes a
	# comma separator. That meant `dw_save(x, "out.tsv", dialect = "base")`
	# silently produced CSV-formatted content with a .tsv extension.
	#
	# Fix: dispatch dialect="base" through utils::write.table() with the
	# caller's `sep`. write.csv is itself a wrapper around
	# write.table(..., sep = ",", col.names = NA, qmethod = "double"), so:
	#   - For .csv (sep = ",") the byte output is identical to write.csv()
	#     -- byte-parity guarantee preserved for callers that rely on it.
	#   - For .tsv / .txt (sep = "\t") the file contains correct tab
	#     separators with the same row.names / quoted-string defaults.
	if (identical(dialect, "base")) {
		if (isTRUE(compress)) {
			stop(
				"[cso_toolkit.dw_save] dialect = 'base' is incompatible ",
				"with compress = TRUE: utils::write.table() cannot gzip its ",
				"output, only data.table::fwrite() can.\n",
				" Fix:\n",
				"   1. Drop `compress = TRUE` to keep the base / write.csv ",
				"byte-parity contract, OR\n",
				"   2. Drop `dialect = \"base\"` (or set it to \"fwrite\") ",
				"to use the data.table::fwrite path with gzip support.",
				call. = FALSE
			)
		}
		return(utils::write.table(x, file = path,
		                          sep = sep,
		                          col.names = NA,
		                          qmethod = "double"))
	}
	if (!identical(dialect, "fwrite")) {
		stop(
			"[cso_toolkit.dw_save] dialect = '", dialect, "' is not ",
			"recognised.\n",
			" Fix: pass `dialect = \"fwrite\"` (default; data.table::fwrite) ",
			"or `dialect = \"base\"` (utils::write.table with col.names = NA + ",
			"qmethod = \"double\"; byte-parity with utils::write.csv() for ",
			".csv, correct tab-separated output for .tsv / .txt).",
			call. = FALSE
		)
	}
	.require("data.table")
	args <- list(x = x, file = path, sep = sep, na = na, ...)
	# A caller's own settings for numbers or quotes go to fwrite as they are.
	if (is.data.frame(x) && !any(c("quote", "dec", "scipen") %in% names(args))) args$x <- .dw_csv_numbers(x)
	# LF on every system, so the same data gives the same bytes, and the same
	# sha256, on Windows, macOS and Linux. fwrite's own default is CR LF on
	# Windows. A caller's `eol` wins. dialect = "base" above keeps
	# write.csv()'s bytes, CR LF on Windows included: that is its contract.
	if (is.null(args$eol)) args$eol <- "\n"
	if (isTRUE(compress)) args$compress <- "gzip"
	do.call(data.table::fwrite, args)
}

#' The numbers of a table as the text a CSV holds
#'
#' One rule in R, Python (`_csv_number()`) and Stata (`_dw_csv_write`), so the
#' same data gives the same bytes: up to 15 significant digits, no decimal
#' point after a whole number, and an exponent only from 1e15 up and below
#' 0.00001. `fwrite()` alone writes 100000 as `1e+05`.
#'
#' @param x A data frame. Dates, factors and `integer64` columns stay as they are.
#' @return `x`, with each column of doubles as integer or text.
#' @keywords internal
#' @noRd
.dw_csv_numbers <- function(x) {
	number <- vapply(x, function(v) is.double(v) && is.null(dim(v)) &&
	                 (!is.object(v) || inherits(v, "haven_labelled")), logical(1))
	if (!any(number)) return(x)
	x <- as.data.frame(x)
	for (j in which(number)) {
		v <- as.vector(unclass(x[[j]])) + 0                     # + 0: no minus before a zero
		there <- !is.na(v)
		if (all(v[there] == trunc(v[there]) & abs(v[there]) <= .Machine$integer.max)) {
			x[[j]] <- as.integer(v)
			next
		}
		s <- sprintf("%.15g", v)
		small <- there & abs(v) >= 1e-5 & abs(v) < 1e-4
		s[small] <- sub("0+$", "", sprintf("%.19f", v[small]))
		s[!there] <- NA_character_
		x[[j]] <- s
	}
	x
}

#' XLSX writer (writexl or openxlsx)
#'
#' Internal. Dispatches on the class of `x`: `Workbook` objects go through
#' `openxlsx::saveWorkbook`; data frames and named lists of data frames go
#' through `writexl::write_xlsx`.
#'
#' @param x Data frame, named list of data frames, or `openxlsx::Workbook`.
#' @param path Character. Output path.
#' @param sheet Character. Sheet name when `x` is a bare data frame.
#' Default `"Sheet1"`.
#' @param ... Passed to the underlying writer.
#'
#' @return Invisibly, the result of the underlying writer.
#'
#' @keywords internal
#' @noRd
.write_xlsx <- function(x, path, sheet = "Sheet1", ...) {
	if (inherits(x, "Workbook")) {
		.require("openxlsx")
		openxlsx::saveWorkbook(x, file = path, overwrite = TRUE)
	} else if (is.list(x) && !is.data.frame(x) && length(x) > 0 &&
	 all(vapply(x, is.data.frame, logical(1)))) {
		.require("writexl")
		writexl::write_xlsx(x, path = path, ...)
	} else {
		.require("writexl")
		if (is.data.frame(x)) {
			writexl::write_xlsx(setNames(list(x), sheet), path = path, ...)
		} else {
			stop("dw_save (xlsx): `x` must be a data.frame, named list of data.frames, ",
			 "or an openxlsx Workbook object.")
		}
	}
}

#' .RData / .rda writer
#'
#' Internal. Handles two shapes:
#' \itemize{
#' \item Named list -- each element saved under its own name.
#' \item Single object -- saved under the file's basename
#' (`tools::file_path_sans_ext`).
#' }
#'
#' @param x Object to save.
#' @param path Character. Output path.
#' @param name Character. Optional override for the in-file object name
#' when `x` is a single object.
#' @param ... Passed to `base::save`.
#'
#' @return Invisibly, `NULL`.
#'
#' @keywords internal
#' @noRd
.write_rdata <- function(x, path, name = NULL, ...) {
	env <- new.env(parent = emptyenv())
	if (is.list(x) && !is.null(names(x)) && length(x) > 0) {
		for (nm in names(x)) assign(nm, x[[nm]], envir = env)
		save(list = names(x), file = path, envir = env, ...)
	} else {
		nm <- name %||% tools::file_path_sans_ext(basename(path))
		assign(nm, x, envir = env)
		save(list = nm, file = path, envir = env, ...)
	}
}

#' Emit a `.provenance.json` sidecar alongside a saved file
#'
#' Internal. Writes a JSON sidecar at `<path>.provenance.json` containing
#' format, timestamp, user, `dw_mode`, sha256 (when `digest` is available),
#' schema (rows, cols, columns) for data frames, and any caller-supplied
#' metadata.
#'
#' @param path Character. Final path of the file.
#' @param x The object that was written.
#' @param fmt Character. Format key (`"csv"`, `"rds"`, `"parquet"`, ...).
#' @param vintage Character. Optional vintage tag.
#' @param metadata Named list of user-supplied metadata.
#' @param isid Character vector of key columns used (if any).
#' @param lineage Named list of multi-producer lineage fields from
#' `.dw_collab_preflight()`, or `NULL` (single-producer: nothing added).
#' @param file The file to hash: `path`, or the temporary file that is about
#' to take that name.
#'
#' @return Invisibly, the SHA-256.
#'
#' @keywords internal
#' @noRd
.write_provenance <- function(path, x, fmt, vintage = NULL,
 metadata = NULL, isid = NULL, lineage = NULL, file = path, at = NULL) {
	if (!requireNamespace("jsonlite", quietly = TRUE)) return(invisible(NULL))
	sha <- if (requireNamespace("digest", quietly = TRUE)) {
		.dw_sha256_file(file)
	} else NA_character_
	schema <- if (is.data.frame(x)) {
		list(rows = nrow(x), cols = ncol(x), columns = names(x))
	} else list()
	prov <- c(
		list(
			path = if (is.null(at)) path else at$name,
			format = fmt,
			written_at = .dw_now_iso(),
			user = .dw_current_user(),
			dw_mode = .try_get("dw_mode"),
			written_with = .dw_written_with(),
			vintage = vintage,
			sha256 = sha
		),
		# An Excel file only: SharePoint changes its bytes on upload (issue 679).
		if (.dw_is_workbook(path)) list(content_sha256 = .dw_content_sha256(file)),
		if (!is.null(at)) list(places = as.list(at$pending)),
		list(
			# I(): a one-column key stays a JSON array under auto_unbox, as
			# Python and Stata write it (review of #319).
			isid = if (is.null(isid)) NULL else I(as.character(isid)),
			schema = schema
		),
		# Multi-producer projects only (NULL otherwise, so single-producer
		# sidecars keep exactly the key set they always had).
		lineage,
		if (!is.null(metadata)) list(metadata = metadata) else list()
	)
	# Wrap the sidecar write so a non-JSON-serialisable metadata value
	# (rare but possible -- e.g. a Date class) emits a warning rather
	# than rolling back the primary file write. Sidecar is metadata;
	# the asset is what matters. Backported from DW-Production; see B3
	# in docs/dw-production-alignment-2026-05-25.md.
	sidecar <- paste0(path, ".provenance.json")
	# A record that Git keeps does not change when the file says the same.
	if (!is.null(at) && !length(at$overrode) && .dw_record_stands(sidecar, prov)) return(invisible(sha))
	tryCatch(
		if (is.null(at)) {
			jsonlite::write_json(prov, path = sidecar, auto_unbox = TRUE, pretty = TRUE)
		} else {
			# LF on every system: the record is committed.
			writeBin(charToRaw(paste0(enc2utf8(as.character(jsonlite::toJSON(prov, auto_unbox = TRUE, pretty = TRUE))), "\n")), sidecar)
		},
		error = function(e) {
			.dw_warn("SAVE_RECORD_INCOMPLETE", "dw_save", path = path,
				message = sprintf("Provenance sidecar write failed for %s: %s. The file itself was written.", path, conditionMessage(e)),
				why = "a value in `metadata` that JSON cannot hold, or a folder that cannot be written to.",
				fix = "give `metadata` numbers, text, dates as text, or named lists of them; then save again with overwrite = TRUE.")
		}
	)
	# The hash, for the reviewer's check (dw_review.R).
	invisible(sha)
}

# ============================================================================
# dw_use -- uniform read with auto-dispatch + Z: integrity check
# ============================================================================

#' Read a file from disk, dispatching on the file extension
#'
#' Companion to [dw_save()] with the same extension matrix and path
#' resolution. Adds a non-blocking Z: integrity check for canonical reads.
#'
#' **Z: integrity** -- automatic. When the resolved path is under canonical
#' AND `dw_z_available == TRUE`, a size-check (default; cheap) compares
#' Teams vs Z:. Mismatch emits a warning; the read still proceeds (with
#' the Teams data). Skip via `verify_z = FALSE`. Use
#' `verify_z = "sha256"` for a deep check.
#'
#' **Resolution order (v0.4.0)** -- mode-branched.
#' \itemize{
#' \item **Producer / unknown mode** (v0.3.0 preserved). Local-first:
#' try the literal path; if missing and `fallback_canonical = TRUE`,
#' walk the `teams*Data -> teams*DataCanonical` prefix map.
#' \item **Reviewer and publisher mode** (network-first; new in v0.4.0).
#' Tries the Teams canonical equivalent first, then the Z: drive mirror
#' (with the warning `USE_Z_COPY`), then falls back to the repo-local copy with an envelope-shaped
#' `warning()` flagging the provenance gap. If the file is missing in
#' all three locations, the helper raises an envelope-shaped `stop()`
#' pointing the reviewer to the sector producer. Disable the local
#' fallback with `fallback_canonical = FALSE`.
#' }
#'
#' @param path Character. Literal input path. Mutually exclusive with `name`.
#' @param name Character. File basename, resolved via [dw_resolve_path()].
#' @param sector Character. Sector folder (e.g. `"ed"`, `"nt"`).
#' @param kind Character. One of `"wrk"`, `"raw"`, `"meta"`. Default `"wrk"`.
#' @param cols Character vector. Optional column subset (for `.csv`, `.tsv`,
#' `.xlsx`, `.xlsm`, `.dta`, `.parquet`).
#' @param cols_lenient Logical. Default `FALSE`. When `TRUE` and `cols` is a
#' non-NULL character vector, dw_use introspects the file schema cheaply
#' (parquet metadata, dta header, csv / tsv / xlsx / xlsm zero-row read) and
#' intersects `cols` with the file's actual columns before the data read.
#' Use this to replicate the `dplyr::any_of()` "only-if-present" intent
#' without calling `any_of()` outside a tidyselect context (which errors
#' fatally in tidyselect >= 1.2.0). When the intersection is empty, dw_use
#' falls back to reading all columns and emits a warning. Supported
#' formats: `csv`, `tsv`, `txt`, `xlsx`, `xlsm`, `dta`, `parquet`.
#' @param as Character. Return type: `"tibble"` (default), `"data.frame"`,
#' or `"data.table"`.
#' @param fallback_canonical Logical. Default `TRUE`.
#' In **producer / unknown mode**, when the literal path is missing
#' the helper retries under the canonical root by substituting
#' `teamsRawData -> teamsRawDataCanonical`,
#' `teamsWrkData -> teamsWrkDataCanonical`, etc.
#' In **reviewer mode** (v0.4.0), this flag controls whether the
#' repo-local fallback is allowed when Teams + Z: are both missing
#' (with a provenance warning); set `FALSE` to fail fast instead.
#' @param verify_z `TRUE`, `FALSE`, or `"sha256"`. Controls the Z: integrity
#' check for canonical reads. Default `TRUE` (size compare).
#' @param stage Logical or `NULL`. Reviewer-mode auto-stage opt-in (new in
#' v0.4.9). When `TRUE`, the canonical input is copied into the sandbox
#' via [dw_stage()] with a hash-guard and the verified sandbox copy is
#' read. When `NULL` (default), falls back to the session global
#' `dw_autostage` (set via the profile); when that is also unset, staging
#' is OFF and `dw_use()` reads in place via the v0.4.0 reviewer-mode
#' fallback chain. Only applies in reviewer mode and only to local
#' (non-`http(s)://`) paths.
#' @param overwrite Logical. Default `FALSE`. Forwarded to [dw_stage()] when
#' `stage = TRUE` -- forces a re-copy of the sandbox file from the
#' canonical source and re-archives the hash sidecar. No effect when
#' `stage` is not active.
#' @param fill_z Character or `NULL`. Reviewer mode only. `"all"` adds a file of
#' the deposit that this run only reads to Z: when it is not there, with its
#' record and a mark that says it was not reproduced. `"reproduced"` and
#' `"none"` only list it, in the `reads.yml` of its folder of the profile's
#' `dw_records_dir` and in the reviewer's report. `NULL` (the default) takes
#' the session's `dw_fill_z`, and `"reproduced"` when that is not set.
#' @param record `TRUE`, `FALSE` or `NULL`. Whether the read leaves a record of
#' a file of the deposit; see the section on records. `NULL` (the default)
#' takes the session's `dw_record_reads`, and `TRUE` when that is not set.
#' @param ... Format-specific arguments passed through to the underlying
#' reader, for example `na = "N/A"` for an `.xlsx`. Name them in full: only
#' `path` is read by position, and an argument with no name after it stops.
#' For `.csv`, `.tsv` and `.txt` the reader is `data.table::fread()`; a
#' blank cell (`,,` or `,"",`) and a cell of whitespace only (spaces, tabs,
#' a no-break space or any other Unicode space, quoted or not) read as
#' `NA`, as in Python and Stata, and a number column with such a cell stays
#' a number column (#320). Pass `na.strings` to choose the missing strings
#' yourself: `na.strings = NULL` keeps a blank as `""`. In an `.xlsx` or
#' `.xlsm` the rule is the same, and a cell that is exactly `NA` is missing
#' too (#605); pass `na = ""` to keep it as text. A column with a text cell
#' anywhere is text, so a code such as `01` stays `01`.
#'
#' In a text file, `NaN` and Excel's error values such as `#N/A` are missing in
#' a column whose other cells are all numbers, and the read warns with the code
#' `USE_CELLS_AS_MISSING`; in a column of text they are text.
#'
#' @return The loaded object. Tabular formats are coerced to the requested
#' `as` shape. In a run of [dw_run()] that keeps records, the file is also
#' listed in `inputs.jsonl` in the run's folder, with its size, its SHA-256
#' and what its record says.
#'
#' @section What a read records:
#' In a session with a `dw_mode`, a read of a file of the deposit leaves:
#' \itemize{
#' \item **A record, when the file has none.** A producer's read writes
#' `<file>.provenance.json` beside the file, and on Z: when the copy there is
#' the same file. A reviewer or a publisher writes nothing in the deposit:
#' theirs is `<dw_records_dir>/<folder>/read/<file>.json`. It has the file's
#' SHA-256, size and date, its rows and columns (of the first sheet, for a
#' workbook; not when the read passed options to the reader), and who read it,
#' when and with what. Its `record_origin` is `"read"`, and `written_at` and
#' `user` are empty: nobody recorded who saved the file. Such a record does not
#' count as the producer's: [dw_publish()] still stops, and [dw_api_fetch()]
#' still warns. A record that is there is never changed; [dw_save()], a
#' download or a fetch writes its own in its place.
#' \item **A line in `<dw_records_dir>/<folder>/reads.yml`**, and in the
#' section "Files read" of that folder's report for the session's mode, which
#' is written when it is not there. Neither says that the file was reproduced
#' or compared. A file that [dw_unzip()] extracted gets no line when its zip is
#' listed for the same role.
#' }
#' When the file is not the one its record describes, the read warns with the
#' code `USE_FILE_CHANGED`. SharePoint changes Office files on upload, so an
#' Excel workbook is judged by the checksum of its content in the record
#' (`content_sha256`), and nothing is said of a workbook whose record has none,
#' or of another Office file. What cannot be written warns with `USE_RECORD_NOT_WRITTEN`,
#' and the data are returned.
#'
#' @section Reading in a project that sets places:
#' From cso-toolkit 0.23.0, in a project whose `cso_project.yml` sets `places`,
#' a producer reads the file of the repository. The path names the file: the
#' same path in the repository, on Teams or on Z: means the same file. First
#' the read compares it with the deposit's file and with the one last read or
#' saved here:
#' \itemize{
#' \item The deposit's file is new or has changed: it is copied into the
#' repository and read. An earlier one is kept in `_superseded` beside it, and
#' the read says so (`USE_COPY_UPDATED`).
#' \item The file here was changed by another program: it is read, with the
#' warning `USE_LOCAL_CHANGED`.
#' \item Both have changed, or the deposit has a different file that was never
#' read here: the read stops (`FILE_DIFFERS`).
#' \item Teams cannot be reached, or does not have the file: the one here is
#' read, with the warning `USE_LOCAL_COPY`. When neither has it, the copy on
#' Z: is read (`USE_Z_COPY`).
#' }
#' A file whose original is kept on Teams or on Z: is read there. A reviewer
#' and a publisher read the deposit, as in other projects.
#' `fallback_canonical = FALSE` reads the path as it is given. Without `places`
#' nothing changes.
#'
#' @examples
#' teamsWrkData <- file.path(tempfile("use_"), "wrk")
#' dw_save(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 2)),
#'         name = "dw_ed_edu.csv", sector = "ed", kind = "wrk", verbose = FALSE)
#' dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk", verbose = FALSE)
#'
#' # A strict column subset
#' names(dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk",
#'              cols = "OBS_VALUE", verbose = FALSE))
#' rm(teamsWrkData)
#'
#' \dontrun{
#' # Lenient column subset: intersect the request with the file's schema
#' df <- dw_use(name = "dw_nut_country_series.parquet", sector = "nt",
#'              cols = c("REF_AREA", "INDICATOR", "MAYBE_PRESENT_COL"),
#'              cols_lenient = TRUE)
#' }
#' @seealso [dw_save()] for the write counterpart; [dw_verify_z()] for
#' the underlying integrity check.
#' @family io
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_use <- function(path = NULL,
 ...,
 name = NULL, sector = NULL,
 kind = c("wrk", "raw", "meta"),
 cols = NULL,
 cols_lenient = FALSE,
 as = c("tibble", "data.frame", "data.table"),
 fallback_canonical = TRUE,
 verify_z = TRUE,
 stage = NULL,
 overwrite = FALSE,
 fill_z = NULL,
 record = NULL,
 verbose = NULL,
 debug = NULL) {
	.dw_dots_named("dw_use", substitute(list(...)), 'name = "file.csv"')
	kind <- match.arg(kind)
	as <- match.arg(as)
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	fill_z <- .dw_fill_z("dw_use", fill_z)
	record <- .dw_record_reads(record)

	if (is.null(path)) {
		path <- dw_resolve_path(name = name, sector = sector, kind = kind)
	}

	# v0.4.9 reviewer auto-stage. Opt-in: `stage = TRUE` per call, or
	# globally via `dw_autostage <- TRUE` in the profile. When on
	# (reviewer mode + local non-URL path), copy the canonical input
	# into the sandbox with a hash-guard and read the verified sandbox
	# copy. Default OFF -> existing read-in-place behaviour is unchanged.
	stage_on <- if (!is.null(stage)) isTRUE(stage) else isTRUE(.try_get("dw_autostage"))
	at <- NULL
	if (stage_on && identical(.dw_mode("dw_use"), "reviewer") &&
	 !is.null(path) && !grepl("^https?://", path)) {
		resolved <- dw_stage(path, overwrite = overwrite, verbose = v, debug = d)
	} else {
		at <- .dw_use_at(path, fallback_canonical, v = v)
		resolved <- if (is.null(at)) .resolve_for_read(path, fallback_canonical = fallback_canonical) else at$path
	}
	.dw_msg("dw_use", "reading ", basename(resolved), v = v)
	.dw_dbg("dw_use", "resolved=", resolved, d = d)
	# A reviewer or a publisher: is the deposit's file the one of this branch?
	if (exists(".dw_manifest_look", mode = "function") && !isTRUE(.dw_lists$off) && dw_is_canonical(resolved)) .dw_manifest_look("dw_use", resolved)

	# Z: integrity check for canonical reads (non-blocking)
	shared <- if (is.null(at)) resolved else at$shared
	z_found <- NA_character_
	if (!is.na(shared) && (isTRUE(verify_z) || identical(verify_z, "sha256"))) {
		if (dw_is_canonical(shared) && isTRUE(.try_get("dw_z_available"))) {
			cmp <- if (identical(verify_z, "sha256")) "sha256" else "size"
			res <- dw_verify_z(shared, compare = cmp, verbose = v, debug = d)
			if (!is.null(res)) z_found <- switch(res$status, match_sha256 = "same", size_mismatch = , sha256_mismatch = "differs", NA_character_)
			if (!is.null(res) && !res$status %in% c("match_size", "match_sha256", "no_z_mirror")) {
				.dw_warn("USE_COPIES_DIFFER", "dw_use", path = res$path,
					message = sprintf("Z: integrity check failed: %s. The Teams file was read; Z: %s", res$status, res$z_path %||% "<no z path>"),
					why = "the two shared stores should hold the same file; one was not updated, or was changed by hand.",
					fix = "find out which copy is right (dw_verify_z() with compare = \"sha256\"), then ask the producer to save the file again.")
			}
		}
	}

	fmt <- tolower(tools::file_ext(sub("\\.gz$", "", resolved, ignore.case = TRUE)))

	# v0.4.3+ lenient-cols: pre-intersect cols with the actual file schema so
	# callers can replicate the `dplyr::any_of()` "only-if-present" intent
	# without invoking tidyselect helpers outside a selecting context (which
	# error fatally under tidyselect >= 1.2.0). Schema introspection is
	# format-specific and reads metadata only -- not the data payload.
	if (isTRUE(cols_lenient) && !is.null(cols) && length(cols) > 0) {
		schema_names <- .dw_schema_cols(resolved, fmt)
		if (!is.null(schema_names)) {
			kept <- intersect(cols, schema_names)
			if (length(kept) == 0) {
				.dw_warn("USE_COLS_NOT_MATCHED", "dw_use", path = resolved,
					message = sprintf("cols_lenient = TRUE: none of the requested cols matched the file schema for %s (requested %d; schema has %d). Reading all columns.",
						basename(resolved), length(cols), length(schema_names)),
					why = "the names may differ in case or spelling, or the file is not the one you mean.",
					fix = "compare `cols` with the names of the file.")
				cols <- NULL
			} else {
				cols <- kept
			}
		}
	}

	x <- switch(fmt,
		csv = .read_csv(resolved, sep = ",", cols = cols, ...),
		tsv = .read_csv(resolved, sep = "\t", cols = cols, ...),
		txt = .read_csv(resolved, sep = "\t", cols = cols, ...),
		xlsx = ,
		xlsm = .read_xlsx(resolved, cols = cols, ...),
		rds = readRDS(resolved, ...),
		rdata = .read_rdata(resolved, ...),
		"rda" = .read_rdata(resolved, ...),
		dta = {
			.require("haven")
			if (is.null(cols)) haven::read_dta(resolved, ...)
			else                haven::read_dta(resolved, col_select = cols, ...)
		},
		parquet = {
			.require("arrow")
			if (is.null(cols)) arrow::read_parquet(resolved, ...)
			else                arrow::read_parquet(resolved, col_select = cols, ...)
		},
		json = { .require("jsonlite"); jsonlite::read_json(resolved, ...) },
		yml = { .require("yaml"); yaml::read_yaml(resolved, ...) },
		yaml = { .require("yaml"); yaml::read_yaml(resolved, ...) },
		.dw_stop("FORMAT_NOT_SUPPORTED", sprintf(
			"[cso_toolkit.dw_use] Unsupported file extension '%s' (path: %s).\n Supported extensions: csv, tsv, txt, xlsx, xlsm, rds, RData, rda, dta, parquet, json, yml, yaml\n Fix: ensure the file has one of the supported extensions.",
			fmt, resolved
		), path = resolved)
	)

	if (fmt %in% c("csv", "tsv", "txt", "xlsx", "xlsm", "dta", "parquet")) {
		# Resolve the coercion once -- run .require() a single time, not once
		# per sheet when read-all-sheets returns a list of frames.
		.coerce_as <- switch(as,
			"tibble"     = { .require("tibble");     function(z) tibble::as_tibble(z) },
			"data.frame" = function(z) as.data.frame(z),
			"data.table" = { .require("data.table"); function(z) data.table::as.data.table(z) }
		)
		# read-all-sheets (xlsx `sheet = NULL`) yields a named list of
		# frames -> coerce each; otherwise coerce the single frame.
		x <- if (is.list(x) && !is.data.frame(x)) lapply(x, .coerce_as) else .coerce_as(x)
	}
	.dw_read_keep(resolved, x, cols, plain = ...length() == 0L, fill = fill_z, record = record, warned = isTRUE(at$warned), z_found = z_found)
	.dw_run_input(resolved)
	.dw_msg("dw_use", "read ", if (is.data.frame(x)) paste0(nrow(x), " x ", ncol(x)) else class(x)[1], v = v)
	x
}

#' Which file a producer's read takes in a project that sets `places`
#'
#' The deposit's file, when it changed since this clone last read or saved it,
#' is brought into the repository first, and the one it replaces is kept. The
#' toolkit's own reads (the reference of a comparison) take the path as given,
#' and so does `fallback_canonical = FALSE`.
#' @return `NULL`: the read goes on as without `places`. Else a list: `path`
#'   (the file to read), `shared` (the deposit's file, when it is the same;
#'   `NA` otherwise) and `warned` (whether it said that the file was changed).
#' @keywords internal
#' @noRd
.dw_use_at <- function(path, fallback = TRUE, v = TRUE) {
	if (!isTRUE(fallback) || isTRUE(.dw_lists$off) || grepl("^https?://", path) ||
	    !identical(.dw_mode("dw_use"), "producer")) return(NULL)
	at <- .dw_where(path, fn = "dw_use")
	if (is.null(at)) return(NULL)
	# The file's own record says where its original is; else its folder does.
	said <- unlist(.dw_read_record(at$repo)$places)
	own <- intersect(names(said)[said == "original"], c("repo", "teams", "z"))
	if (length(own) == 1L) at$home <- own
	canon <- .try_get(if (startsWith(at$name, "raw/")) "teamsRawDataCanonical" else "teamsWrkDataCanonical")
	on_teams <- !is.na(at$teams) && dir.exists(canon)
	on_z <- !is.na(at$z) && dir.exists(.try_get("dwZDrive"))
	file <- basename(at$name)
	base <- .dw_base_get(at$root, at$name)
	has <- function(key) if (!identical(key, base)) .dw_base_set(at$root, at$name, key)
	looked <- c(if (at$home == "repo") at$repo, at$teams, if (at$home != "repo") at$z)
	not_found <- function() .dw_stop_not_found(sprintf(
		"[cso_toolkit.dw_use] %s was not found.\n Looked in:\n %s\n Fix: check the name%s; if a colleague makes the file, ask for it to be saved again.",
		at$name, paste(looked[!is.na(looked)], collapse = "\n "),
		if (!on_teams) ", and that the Teams folder is synchronised on this computer" else if (at$home == "z" && !on_z) ", and that Z: is connected" else ""), path = path)

	if (at$home != "repo") {
		main <- at[[at$home]]
		if (if (at$home == "z") on_z else on_teams) {
			if (!file.exists(main)) not_found()
			has(.dw_base_key(main, once = TRUE))
			return(list(path = main, shared = if (at$home == "teams") main else NA_character_))
		}
		# The other shared place, whose copy nothing here can compare.
		if (at$home == "z" && on_teams && file.exists(at$teams)) {
			.dw_warn("USE_LOCAL_COPY", "dw_use", path = at$teams,
				message = sprintf("Z: is not connected, and the original of %s is kept there: its copy on Teams was read.", file),
				why = "nothing here can tell whether the original has changed since the copy was made.",
				fix = "connect Z:, load the profile again, and read the file again.")
			return(list(path = at$teams, shared = NA_character_))
		}
		if (at$home == "teams" && on_z && file.exists(at$z)) {
			.dw_warn("USE_Z_COPY", "dw_use", path = at$z,
				message = sprintf("The deposit does not have %s, or cannot be reached: its copy on Z: was read, %s.", file, at$z),
				why = "the two shared stores should hold the same file, and only one has it.",
				fix = "check that Teams is in sync; if the file is not in the deposit, ask the producer to save it again.")
			return(list(path = at$z, shared = NA_character_))
		}
		not_found()
	}

	theirs <- if (on_teams) .dw_base_key(at$teams, once = TRUE) else NA_character_
	do <- .dw_base_decide(base, .dw_base_key(at$repo, once = TRUE), theirs)[["read"]]
	if (do == "none") {
		if (!on_z || !file.exists(at$z)) not_found()
		.dw_warn("USE_Z_COPY", "dw_use", path = at$z,
			message = sprintf("Neither the repository nor the deposit has %s: its copy on Z: was read, %s.", file, at$z),
			why = "the two shared stores should hold the same file, and only one has it.",
			fix = "check that Teams is in sync; if the file is not in the deposit, save it again.")
		return(list(path = at$z, shared = NA_character_))
	}
	if (do == "local") {
		has(theirs)
		return(list(path = at$repo, shared = at$teams))
	}
	if (do == "local_warn") {
		if (is.na(theirs) || !nzchar(theirs)) {
			.dw_warn("USE_LOCAL_COPY", "dw_use", path = at$repo,
				message = sprintf(if (is.na(theirs)) "The Teams folder cannot be reached: the copy of %s in the repository was read." else "The deposit does not have %s: the file in the repository was read.", file),
				why = if (is.na(theirs)) "nobody can tell whether a colleague has changed the file there."
				      else if (nzchar(base)) "somebody has deleted the deposit's file since it was last read or saved here." else "it was never saved with dw_save(), so nobody else has it.",
				fix = if (is.na(theirs)) "check that the Teams folder is synchronised on this computer, and read the file again." else "save it with dw_save(), if others need it.")
		} else {
			.dw_warn("USE_LOCAL_CHANGED", "dw_use", path = at$repo,
				message = sprintf("%s was changed in the repository since it was last read or saved: the changed file was read, and the deposit has the earlier one.", file),
				why = "a program other than dw_save() wrote it, so colleagues and reviewers do not have what this result is made from.",
				fix = sprintf("save it with dw_save(); or, to read the deposit's file, delete the one here (%s) and read again.", at$repo))
		}
		return(list(path = at$repo, shared = NA_character_, warned = !is.na(theirs) && nzchar(theirs)))
	}
	rec <- .dw_read_record(at$teams)
	by <- .dw_str1(rec$user)
	who <- if (is.na(by)) "" else sprintf(" The deposit's file was saved by %s%s.", by, if (is.na(.dw_str1(rec$written_at))) "" else paste0(" at ", rec$written_at))
	if (do %in% c("stop_unread", "stop_both")) {
		.dw_stop("FILE_DIFFERS", sprintf(
			"[cso_toolkit.dw_use] %s was not read: the file in the repository and the deposit's file are different, and nothing says which one is right.\n Why: %s.%s\n Fix: to read the deposit's file, rename or delete the one here (%s) and read again; to keep the one here, save it with dw_save(..., takeover = TRUE), which the record keeps.",
			at$name, if (do == "stop_both") "both have changed since they were last the same" else "the deposit's file was never read or saved from here", who, at$repo), path = at$repo)
	}
	# copy, copy_keep
	if (.dw_git_would_track(at$repo)) {
		.dw_stop("SAVE_FILE_IN_GIT", sprintf(
			"[cso_toolkit.dw_use] Git would track %s, so the deposit's file was not copied there and not read.\n Why: the project keeps this folder's data out of Git; only the record of each file is committed.\n Fix: add the folder to .gitignore (templates/gitignore has the lines), and take the file out of Git if it is there already: git rm --cached.",
			at$repo), path = at$repo)
	}
	failed <- function(p, why) .dw_stop("COPY_DAMAGED", sprintf(
		"[cso_toolkit.dw_use] The deposit's %s could not be brought into the repository: %s.\n Why: a read never uses a copy that is not the same as the deposit's file, and never drops the file it replaces.\n Fix: check the space on the disk, and that %s is not open in another program, then read again.",
		file, why, at$repo), path = at$repo)
	kept <- NULL
	if (do == "copy_keep") {
		.dw_keep_folder(at$repo, fail = failed)
		kept <- .dw_keep_copy(at$repo, ext = .dw_download_ext(file), fail = failed)
	}
	has_rec <- file.exists(paste0(at$teams, ".provenance.json"))
	if (!.dw_put_copy(at$teams, at$repo, .dw_sha256_file(at$teams), has_rec)) failed(at$repo, "the copy could not be made, or is not the same")
	if (!has_rec) unlink(paste0(at$repo, ".provenance.json"))
	has(.dw_base_key(at$repo))
	if (nzchar(base) && !identical(base, theirs)) {
		.dw_warn("USE_COPY_UPDATED", "dw_use", path = at$repo,
			message = sprintf("The deposit has a newer %s than the one last read or saved here: it was copied into the repository and read.%s", file, who),
			why = if (is.null(kept)) "the file was no longer in the repository." else sprintf("the earlier one is kept: %s", kept$kept),
			fix = "nothing, if the new file is what you mean to use; results made from the earlier one may change.")
	} else if (v) message("[dw_use] copied from Teams -> ", at$repo)
	list(path = at$repo, shared = at$teams)
}

#' A deposited file's place in the repository, or `NA` without `places`
#' @keywords internal
#' @noRd
.dw_use_home <- function(teams) {
	at <- tryCatch(.dw_where(teams, fn = "dw_use"), error = function(e) NULL)
	if (is.null(at)) NA_character_ else at$repo
}

#' A file of the repository by its place in a project that sets `places`
#'
#' For a producer: a reviewer's sandbox may be a folder of the repository.
#' @return [.dw_where()]'s list, or `NULL`.
#' @keywords internal
#' @noRd
.dw_in_repo <- function(path) {
	root <- .dw_str1(.try_get("rootFolder"))
	if (is.na(root) || !identical(.dw_mode("dw_use"), "producer") || is.na(.dw_rel_under(path, root))) return(NULL)
	tryCatch(.dw_where(path, fn = "dw_use"), error = function(e) NULL)
}

# ============================================================================
# The files a run reads and fetches
# ============================================================================
# While a run is on (dw_run() sets CSO_RUN_DIR), two lists are kept in its
# folder, a line of JSON for each file: inputs.jsonl has every file dw_use()
# read, and fetches.jsonl every file brought in from a source and every frozen
# copy of one that was read. run.json has both. A file the toolkit reads for
# itself (the reference of a comparison, a frozen copy that dw_api_fetch()
# reads) is no input of the step, so .dw_unlisted() keeps it out. The same in
# Python (dw_io.py) and Stata (_dw_run_list.ado); parity case run_files_read.

.dw_lists <- new.env(parent = emptyenv())
assign("off", FALSE, envir = .dw_lists)
assign("sha", list(), envir = .dw_lists)

#' The SHA-256 of a file, calculated once in a session
#'
#' It is calculated again when the size or the time of change is another, or
#' when the file had just been changed: a second change within the clock's step
#' would not show.
#' @keywords internal
#' @noRd
.dw_sha_once <- function(path) {
	path <- .dw_full_path(path)
	info <- file.info(path, extra_cols = FALSE)
	was <- .dw_lists$sha[[path]]
	if (!is.null(was) && identical(was$size, info$size) && identical(was$mtime, info$mtime)) return(was$sha)
	now <- Sys.time()
	sha <- tolower(.dw_sha256_file(path))
	.dw_lists$sha[[path]] <- if (isTRUE(info$mtime < now - 2)) list(size = info$size, mtime = info$mtime, sha = sha)
	sha
}

#' Read a file for the toolkit itself: not listed among the run's inputs
#' @keywords internal
#' @noRd
.dw_unlisted <- function(expr) {
	was <- .dw_lists$off
	assign("off", TRUE, envir = .dw_lists)
	on.exit(assign("off", was, envir = .dw_lists))
	force(expr)
}

#' The folder of the run that is on, or `NULL`
#' @keywords internal
#' @noRd
.dw_run_dir <- function() {
	dir <- Sys.getenv("CSO_RUN_DIR", unset = "")
	if (nzchar(dir) && dir.exists(dir)) dir else NULL
}

#' One of a run's lists, a list for each line that can be read
#' @param about Only the lines that hold this text.
#' @keywords internal
#' @noRd
.dw_run_lines <- function(dir, name, about = NULL) {
	file <- file.path(dir, name)
	if (!file.exists(file)) return(list())
	l <- readLines(file, encoding = "UTF-8", warn = FALSE)
	if (!is.null(about)) l <- l[grepl(enc2utf8(about), l, fixed = TRUE, useBytes = TRUE)]
	Filter(is.list, lapply(l, function(x) tryCatch(jsonlite::fromJSON(x, simplifyVector = FALSE), error = function(e) NULL)))
}

#' Say that a run's list lacks a file; the call itself goes on
#' @keywords internal
#' @noRd
.dw_run_list_failed <- function(fn, name, path, e) {
	.dw_warn("RUN_RECORD_INCOMPLETE", fn,
		sprintf("%s could not be added to the run's list %s: %s", basename(path), name, conditionMessage(e)),
		why = "the list says which files the run used, and it lacks this one. The file itself was read or saved.",
		fix = "check that you can write to the run's folder, then run again if the list matters.")
	NULL
}

#' Add a line to one of a run's lists
#' @keywords internal
#' @noRd
.dw_run_line <- function(dir, name, line) {
	.require("jsonlite")
	con <- file(file.path(dir, name), open = "ab")
	on.exit(close(con))
	writeLines(enc2utf8(as.character(jsonlite::toJSON(line, auto_unbox = TRUE, na = "null", digits = NA))), con, sep = "\n", useBytes = TRUE)
}

#' The node of the plan that is running, or `NA`
#' @keywords internal
#' @noRd
.dw_run_node <- function() .dw_str1(Sys.getenv("CSO_RUN_NODE", unset = ""))

#' A file's name from the project's folders, the same in every role
#'
#' `wrk/`, `raw/`, `deposit/` or `project/` and the path below that folder,
#' whether the file is in the deposit, on Z: or in a reviewer's sandbox, so
#' that a producer's list and a reviewer's can be compared. The full path for
#' a file that is in none of them.
#' @keywords internal
#' @noRd
.dw_place_name <- function(path) {
	home <- .dw_in_repo(path)
	if (!is.null(home)) return(home$name)
	at <- .dw_swap_root(path, .dw_str1(.try_get("dwZDrive")), .dw_str1(.try_get("teamsFolderCanonical")))
	if (is.na(at)) at <- path
	roots <- c(wrk = "teamsWrkDataCanonical", wrk = "teamsWrkData", raw = "teamsRawDataCanonical", raw = "teamsRawData",
	           deposit = "teamsFolderCanonical", deposit = "teamsFolder", project = "projectFolder", project = "rootFolder")
	for (i in seq_along(roots)) {
		root <- .dw_str1(.try_get(roots[[i]]))
		rel <- if (is.na(root)) NA_character_ else .dw_rel_under(at, root)
		if (!is.na(rel) && nzchar(rel)) return(paste0(names(roots)[[i]], "/", rel))
	}
	path
}

#' A path as a run's list writes it: whole, with `/`
#' @keywords internal
#' @noRd
.dw_full_path <- function(path) {
	path <- gsub("\\", "/", path, fixed = TRUE)
	if (grepl("^([A-Za-z]:|/|~)", path)) path else paste0(gsub("\\", "/", getwd(), fixed = TRUE), "/", path)
}

#' List a file that `dw_use()` read
#'
#' One line for each file, content and node. The SHA-256 is calculated once in
#' a run: a file with the same size and time of change is not read again,
#' unless it changed in the second in which it was listed or later.
#' @keywords internal
#' @noRd
.dw_run_input <- function(path, fn = "dw_use") {
	dir <- .dw_run_dir()
	if (is.null(dir) || isTRUE(.dw_lists$off)) return(invisible(NULL))
	tryCatch({
		.require("jsonlite")
		path <- .dw_full_path(path)
		now <- .dw_now_iso()
		bytes <- unname(file.size(path))
		changed <- .dw_iso(file.mtime(path))
		node <- .dw_run_node()
		before <- Filter(function(x) identical(x$path, path), .dw_run_lines(dir, "inputs.jsonl", basename(path)))
		sha <- NULL
		for (x in before) {
			if (isTRUE(x$bytes == bytes) && identical(x$modified_at, changed) && isTRUE(changed < x$read_at)) sha <- x$sha256
		}
		if (is.null(sha)) sha <- .dw_sha_once(path)
		if (any(vapply(before, function(x) identical(x$sha256, sha) && identical(.dw_str1(x$node), node), NA))) return(invisible(NULL))
		rec <- .dw_read_record(path)
		meta <- if (is.list(rec$metadata)) rec$metadata else list()
		first <- function(...) { x <- Filter(Negate(is.na), vapply(list(...), .dw_str1, "")); if (length(x)) x[[1]] else NA_character_ }
		.dw_run_line(dir, "inputs.jsonl", list(
			file = .dw_place_name(path), path = path, bytes = bytes, sha256 = sha,
			recorded_sha256 = tolower(first(rec$sha256)), saved_at = first(rec$written_at), saved_by = first(rec$user, rec$fetched_by),
			fetched_at = first(meta$fetched_at, rec$fetched_at),
			source = first(meta$url, rec$url, if (!is.na(first(meta$api))) paste0(meta$api, "/", first(meta$fetch_key))),
			node = node, read_at = now, modified_at = changed, language = "R"))
	}, error = function(e) .dw_run_list_failed(fn, "inputs.jsonl", path, e))
	invisible(NULL)
}

# What a read leaves behind: a record of a file that has none, a line in the
# folder's reads.yml and the section "Files read" of its report (dw_review.R).
# A zip that dw_unzip() extracts is read too. The same in Python (dw_io.py) and
# Stata (_dw_read_keep.ado); parity cases read_records and unzip_reads.

#' Whether reads leave a record: `record`, or the session's `dw_record_reads`
#' @keywords internal
#' @noRd
.dw_record_reads <- function(value = NULL, fn = "dw_use") {
	x <- if (is.null(value)) .try_get("dw_record_reads") else value
	if (is.null(x) || (is.null(value) && length(x) == 1L && is.na(x))) return(TRUE)
	if (is.logical(x) && length(x) == 1L && !is.na(x)) return(x)
	stop(sprintf("[cso_toolkit.%s] `%s` must be TRUE or FALSE.\n  Why: it says whether a read leaves a record of a file that has none.\n  Fix: use TRUE (the default) or FALSE.",
	             fn, if (is.null(value)) "dw_record_reads" else "record"), call. = FALSE)
}

#' The text of the record that a read makes
#'
#' Who saved the file, and when, is not known, so those fields are empty.
#' @param path,sha The file read, and its SHA-256.
#' @param x What was read.
#' @param cols The columns asked for, or `NULL`.
#' @param plain Whether the reader got no options of its own: with them, `x`
#'   may be a part of the file.
#' @keywords internal
#' @noRd
.dw_read_record_text <- function(path, sha, x, cols, plain, fn = "dw_use") {
	fmt <- tolower(tools::file_ext(sub("\\.gz$", "", path, ignore.case = TRUE)))
	names <- if (!is.data.frame(x) || !plain) NULL else if (is.null(cols)) names(x) else .dw_quiet(.dw_schema_cols(path, fmt))
	schema <- if (is.null(names)) NA else c(list(rows = nrow(x), cols = length(names), columns = I(names)),
	                                        if (fmt %in% c("xlsx", "xlsm")) list(sheet = 1L))
	paste0(jsonlite::toJSON(c(list(
		path = .dw_place_name(path), format = fmt, record_origin = "read", written_at = NA, user = NA, dw_mode = .dw_mode(fn),
		sha256 = sha), if (.dw_is_workbook(path)) list(content_sha256 = .dw_content_sha256(path)), list(
		bytes = unname(file.size(path)), file_modified_at = .dw_iso(file.mtime(path)), schema = schema,
		read_at = .dw_now_iso(), read_by = .dw_current_user(), read_with = .dw_written_with(),
		note = sprintf("Made by %s() for a file that had no record: who saved the file, when and from what is not known.", fn)
	)), auto_unbox = TRUE, pretty = 2, na = "null", null = "null", digits = NA), "\n")
}

# SharePoint changes an Office file when it is uploaded, with no change to its
# data, so another SHA-256 than the record's says nothing about such a file,
# unless the record has the checksum of a workbook's content.
.dw_publish_office <- function(file) grepl("[.](xls[xmb]?|doc[xm]?|ppt[xm]?)$", file, ignore.case = TRUE)

#' `.dw_reads_note()` of dw_review.R, for a session that may not have that file
#'
#' A project that vendors dw_io.R without dw_review.R reads as before; the list
#' of the files read is not kept, which is said once when it would have been.
#' @param path,fill,... As `.dw_reads_note()` takes them.
#' @keywords internal
#' @noRd
.dw_reads_keep <- function(path, fill, ..., fn = "dw_use") {
	if (exists(".dw_reads_note", mode = "function")) return(.dw_reads_note(path, fill, ..., fn = fn))
	if (exists("dw_records_dir", envir = .GlobalEnv) && !isTRUE(getOption("dw.reads_missing_said"))) {
		options(dw.reads_missing_said = TRUE)
		.dw_msg(fn, "the list of the files read is not kept: dw_review.R is not sourced. ",
		        "Vendor it beside dw_io.R, or remove `dw_records_dir` from the profile.", v = TRUE)
	}
	invisible(NULL)
}

#' Keep what a read of a file of the deposit says about it
#'
#' Never stops: the data were read. In a session without a mode, nothing.
#' @param fill `.dw_fill_z()`, for a reviewer.
#' @param record `.dw_record_reads()`.
#' @param warned The read said already that the file is not the recorded one.
#' @param z_found What the read found on Z: (`.dw_reads_note()`).
#' @param fn The function that read the file: `dw_use`, or `dw_unzip` for a zip.
#' @keywords internal
#' @noRd
.dw_read_keep <- function(path, x, cols, plain, fill, record, warned = FALSE, z_found = NA_character_, fn = "dw_use") {
	mode <- .dw_mode(fn)
	if (is.na(mode)) return(invisible(NULL))
	if (isTRUE(.dw_lists$off) || !record) {
		if (identical(mode, "reviewer")) .dw_reads_keep(path, fill, z_found = z_found, fn = fn)
		return(invisible(NULL))
	}
	failed <- function(what, e) .dw_warn("USE_RECORD_NOT_WRITTEN", fn, path = path,
		message = sprintf("%s of %s could not be written: %s. The file itself was read.", what, basename(path), conditionMessage(e)),
		why = "a folder that cannot be written to, or another program that holds the file.",
		fix = if (identical(fn, "dw_use")) "check the folder, then read the file again; or pass record = FALSE."
		      else "check the folder, then call again; or set dw_record_reads to FALSE.")
	put <- function(file, text) {
		dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
		if (!isTRUE(suppressWarnings(tryCatch({ writeBin(charToRaw(enc2utf8(text)), file); TRUE }, error = function(e) FALSE)))) stop("cannot write ", file, call. = FALSE)
	}
	side <- function(p) paste0(p, ".provenance.json")
	state <- "none"; sha <- NA_character_; by_zip <- FALSE
	tryCatch({
		.require("jsonlite")
		path <- .dw_full_path(path)
		sha <- .dw_sha_once(path)
		at <- .dw_two_places(path)
		here <- !is.na(at$teams) && file.exists(at$teams)
		found <- side(c(path, if (here) at$teams))
		found <- found[file.exists(found)]
		own <- NULL                       # where a reviewer's or a publisher's record goes
		if (!length(found) && here && !identical(mode, "producer")) {
			dir <- if (exists("dw_records_dir", envir = .GlobalEnv) && exists(".dw_records_dir", mode = "function")) .dw_quiet(.dw_records_dir(fn, "record of the read"))
			if (!is.null(dir)) own <- file.path(dir, at$folder, "read", paste0(at$key, ".json"))
			if (!is.null(own) && file.exists(own)) found <- own
		}
		if (length(found)) {
			rec <- tryCatch(jsonlite::read_json(found[1]), error = function(e) NULL)
			said <- tolower(.dw_str1(rec$sha256))
			state <- if (.dw_made_by_read(rec)) "read" else "found"
			checked <- !.dw_publish_office(path) || (.dw_is_workbook(path) && !is.na(.dw_str1(rec$content_sha256)))
			if (checked && identical(.dw_fits_record(path, rec, sha), "no") && !said %in% .dw_sha256_eol_variants(path)) {
				state <- "differs"
				if (!warned) .dw_warn("USE_FILE_CHANGED", fn, path = path,
					message = sprintf("%s is not the file its record describes: the SHA-256 differs. The data were read.", basename(path)),
					why = "the file was changed after its record was written.",
					fix = if (.dw_made_by_read(rec)) sprintf("find out who changed it; if the new file is the right one, delete the record an earlier read made (%s) and read it again.", found[1])
					      else "find out who changed it; the producer can save it again.")
			}
			if (identical(state, "found") && exists(".dw_reads_by_zip", mode = "function")) by_zip <- .dw_reads_by_zip(rec, at$teams, mode)
		} else if (identical(mode, "producer") && here && (identical(.dw_rel_under(path, at$teams), "") ||
		           (!is.null(.dw_in_repo(path)) && identical(.dw_sha_once(at$teams), sha)))) {
			text <- .dw_read_record_text(path, sha, x, cols, plain, fn)
			put(side(at$teams), text)
			# In a project that sets `places`, the repository has the record too.
			home <- .dw_use_home(at$teams)
			if (!is.na(home)) put(side(home), text)
			state <- "read"
			if (identical(at$z_state, "here") && !is.na(at$z) && file.exists(at$z) && !file.exists(side(at$z)) &&
			    identical(file.size(at$z), file.size(path)) && identical(tolower(.dw_sha256_file(at$z)), sha)) put(side(at$z), text)
		} else if (!is.null(own)) {
			put(own, .dw_read_record_text(path, sha, x, cols, plain, fn))
			state <- "read"
		}
	}, error = function(e) failed("The record", e))
	.dw_reads_keep(path, if (identical(mode, "reviewer")) fill else "none", read = list(mode = mode, sha = sha, state = state, failed = failed, by_zip = by_zip),
	               z_found = z_found, fn = fn)
	invisible(NULL)
}

#' List a file that was fetched, or a frozen copy that was read
#'
#' Every fetch is listed. A frozen copy is listed once for each node that reads
#' it, and not at all after this run's own fetch of it.
#' @param status `"fetched"`, `"new"`, `"same"` or `"replaced"` for a fetch;
#'   `"frozen"` for a copy that was there.
#' @param api,fetch_key The copy of an API's answer; `NA` for another file.
#' @param url The address, for a file that has one.
#' @return `NULL` outside a run; else a list: `mine` (the line), `before` (the
#'   lines that were there) and `seen` (whether they have this content).
#' @keywords internal
#' @noRd
.dw_run_fetch <- function(fn, path, status, api = NA_character_, fetch_key = NA_character_, url = NA_character_,
                          rec = .dw_read_record(path), chosen = FALSE) {
	dir <- .dw_run_dir()
	if (is.null(dir)) return(invisible(NULL))
	out <- tryCatch({
		.require("jsonlite")
		path <- .dw_full_path(path)
		sha <- tolower(.dw_sha256_file(path))
		at <- .dw_str1(rec$fetched_at)
		if (is.na(at)) at <- .dw_record_time(rec)
		live <- status != "frozen"
		by <- if (live) .dw_current_user() else if (!is.na(.dw_str1(rec$user))) rec$user else .dw_str1(rec$fetched_by)
		mine <- list(api = api, fetch_key = fetch_key, file = .dw_place_name(path), url = url, bytes = unname(file.size(path)), sha256 = sha,
		             fetched_at = at, fetched_by = by, age_days = .dw_age_days(at), chosen = isTRUE(chosen),
		             status = status, "function" = fn, node = .dw_run_node(), language = "R")
		before <- .dw_run_lines(dir, "fetches.jsonl")
		s <- function(x, k) .dw_str1(x[[k]])
		id <- function(x) if (is.na(s(x, "api"))) s(x, "file") else paste0(s(x, "api"), "/", s(x, "fetch_key"))
		same <- Filter(function(x) identical(id(x), id(mine)) && identical(s(x, "sha256"), sha), before)
		if (live || !any(vapply(same, function(x) identical(s(x, "node"), mine$node), NA))) .dw_run_line(dir, "fetches.jsonl", mine)
		list(mine = mine, before = before, seen = length(same) > 0L)
	}, error = function(e) .dw_run_list_failed(fn, "fetches.jsonl", path, e))
	invisible(out)
}

#' The age of a fetch in whole days
#' @param at Fetch times as text, as records hold them.
#' @return Integer vector; `NA` for a time that is not known.
#' @keywords internal
#' @noRd
.dw_age_days <- function(at) {
	vapply(as.character(at), function(x) {
		t <- if (is.na(x)) NA else .dw_parse_iso(x)
		if (is.na(t)) NA_integer_ else as.integer(max(0, floor(as.numeric(difftime(Sys.time(), t, units = "days")))))
	}, 0L, USE.NAMES = FALSE)
}

#' Stage a canonical input into the reviewer sandbox with hash-guard
#'
#' Reviewer-mode helper that copies a canonical input from Z: (or Teams)
#' into the local sandbox the first time the script needs it, then on
#' every later run verifies the sandbox copy still matches its archived
#' hash before letting the read proceed.
#'
#' The five-state lifecycle:
#' \enumerate{
#' \item **First stage**: file missing -> copy from first available
#' source (Z: > Teams) -> re-hash the staged copy against the source
#' hash (retry once, then STOP) -> archive the hash in a
#' `<path>.staged.json` sidecar.
#' \item **Second run** (`overwrite = FALSE`): sandbox + sidecar both
#' exist + sandbox sha matches archived sha -> no-op, return the
#' sandbox path.
#' \item **Tampered sandbox**: sandbox sha differs from archived sha
#' -> STOP with the SANDBOX DRIFT envelope.
#' \item **Forced re-stage** (`overwrite = TRUE`): unconditionally
#' re-copy from source, re-verify, re-archive. Bypasses both the
#' skip-on-match and the sandbox-drift check.
#' \item **Upstream changed**: sandbox matches its archive, but the
#' upstream Z:/Teams source no longer matches the archived hash
#' (detected via a size+mtime fast-path + sha-only-on-change) ->
#' WARN, return the sandbox path. Auto-re-copy is deliberately NOT
#' performed -- re-stage is the reviewer's explicit decision.
#' }
#'
#' Cross-mirror integrity: when both Z: and Teams hold the file, the
#' two are sha-compared before either is used; disagreement is a
#' canonical-integrity STOP. Reviewer-mode only; in producer mode the
#' function is a no-op (returns `path` unchanged).
#'
#' A target that is still inside the canonical deposit or its Z: copy
#' after the canonical-to-sandbox mapping (a session that does not
#' redirect `teamsFolder` to the sandbox, or a Z: path) is a STOP before
#' any I/O (#226): staging would write into the deposit.
#'
#' Sidecar suffix is `<path>.staged.json` (distinct from
#' [dw_save()]'s `.provenance.json` slot, so a sandbox file written by
#' dw_save and then staged by dw_stage carries both metadata blocks
#' side-by-side). The sidecar carries a `type: "dw_stage"` field; the
#' read path refuses to interpret sidecars with a wrong `type`.
#'
#' @param path Character. Sandbox path to stage. In reviewer mode this
#' is the same path the consumer script will pass to [dw_use()] /
#' downstream readers.
#' @param overwrite Logical. Default `FALSE`. When `TRUE`, the sandbox
#' file is re-copied from the canonical source regardless of whether
#' it already exists or matches its sidecar.
#'
#' @return Character. The (normalised) sandbox path. Outside reviewer
#' mode, returns `path` unchanged with no I/O.
#'
#' @section Side effects:
#' First stage: creates `dirname(path)` if missing, copies the source
#' file via an atomic `<path>.dw_stage.tmp` -> `file.rename(path)`,
#' writes `<path>.staged.json`. Drift / integrity failures emit a
#' \code{stop()} with an envelope-shaped message; upstream-changed
#' emits a \code{warning()}.
#'
#' @seealso [dw_use()] (which forwards `stage = TRUE` here when the
#' caller opts in); [dw_save()] (writes its own `.provenance.json`
#' sidecar with a different schema).
#' @family io
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @examples
#' # A reviewer session whose sandbox, Teams and Z: folders are made here
#' root <- tempfile("stage_")
#' for (side in c("teams", "z")) {
#'   dir.create(file.path(root, side, "ed"), recursive = TRUE)
#'   writeLines(c("REF_AREA,OBS_VALUE", "AAA,1"),
#'              file.path(root, side, "ed", "dw_ed_edu.csv"))
#' }
#' sandbox <- file.path(root, "sandbox")
#' teams   <- file.path(root, "teams")
#' dw_mode <- "reviewer"
#' dwZDrive <- file.path(root, "z")
#' dw_z_available <- TRUE
#' teamsFolder <- sandbox; teamsFolderCanonical <- teams
#' teamsRawData <- sandbox; teamsRawDataCanonical <- teams
#' teamsWrkData <- sandbox; teamsWrkDataCanonical <- teams
#'
#' # The first call copies the canonical file into the sandbox; later calls
#' # check its hash
#' p <- dw_stage(file.path(teams, "ed", "dw_ed_edu.csv"), verbose = FALSE)
#' readLines(p)
#' rm(dw_mode, dwZDrive, dw_z_available, teamsFolder, teamsFolderCanonical,
#'    teamsRawData, teamsRawDataCanonical, teamsWrkData, teamsWrkDataCanonical)
#'
#' \dontrun{
#' # Take the canonical file again after it changed upstream
#' p <- dw_stage(p, overwrite = TRUE)
#' }
#' @export
dw_stage <- function(path, overwrite = FALSE, verbose = NULL, debug = NULL) {
	if (!identical(.dw_mode("dw_stage"), "reviewer")) return(path)  # no-op outside reviewer
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.require("digest")
	.require("jsonlite")

	path_n <- .normalize_for_comparison(path)
	# Normalise the input to a SANDBOX target. Callers may pass either a
	# sandbox-rooted path (literal) OR a canonical-rooted path (e.g. a sector
	# conductor that sets inputdir <- file.path(teamsRawDataCanonical, ...)).
	# .dw_canonical_to_sandbox() maps the latter back to the sandbox; the
	# former passes through unchanged. Deriving mirrors + sidecar from the
	# SANDBOX path is essential: a canonical input would otherwise be flagged
	# canonical by .dw_remote_mirrors (teams = NA, no source) and the sidecar
	# would land next to the Teams source.
	sandbox_path <- .dw_canonical_to_sandbox(path_n)
	.dw_dbg("dw_stage", "sandbox=", sandbox_path, d = d)
	# #226: the mapping does not apply when the session does not redirect the
	# path's root to the sandbox (a hand-built reviewer session where
	# teamsFolder == teamsFolderCanonical, for a path outside the Raw/Wrk
	# roots), nor to a Z: path. The target is then the canonical deposit or
	# its Z: copy, and staging would write there: copy the Z: bytes over the
	# Teams file with overwrite = TRUE, and leave a .staged.json beside it.
	# Stop before any I/O. dw_is_canonical() counts dwZDrive paths too.
	if (isTRUE(dw_is_canonical(sandbox_path, debug = d))) {
		.dw_stop("WRITE_NOT_ALLOWED", sprintf(
			"[cso_toolkit.dw_stage] Refusing to stage '%s': the target is inside the canonical deposit or its Z: copy.\n Target: %s\n Why: dw_stage copies into the reviewer's sandbox, and this path does not map to one, so staging would write into the deposit.\n Fix: redirect teamsFolder, teamsRawData and teamsWrkData to the sandbox in reviewer mode (the standard profile does), or pass the sandbox path.",
			basename(sandbox_path), sandbox_path), path = sandbox_path)
	}
	# Derive the canonical source mirrors from the sandbox target.
	# In reviewer mode teams*Data == sandbox; *Canonical == the real source.
	mirrors <- .dw_remote_mirrors(sandbox_path)   # $teams (canonical), $z
	src_candidates <- c(z = mirrors$z, teams = mirrors$teams)
	src_candidates <- src_candidates[!is.na(src_candidates) & nzchar(src_candidates)]
	# A source that is the target itself is no source (as Python, #226).
	src_candidates <- src_candidates[vapply(src_candidates, function(p)
		!identical(.normalize_for_comparison(p), .normalize_for_comparison(sandbox_path)),
		logical(1))]

	# Distinct suffix from dw_save's `.provenance.json`: a sandbox file
	# can be both written by dw_save and staged by dw_stage, and the two
	# sidecar schemas differ. Use `.staged.json` for stage-side metadata
	# so the schemas can't overwrite each other on the next access.
	sidecar <- paste0(sandbox_path, ".staged.json")
	short <- function(h) if (is.na(h) || !nzchar(h)) "<na>" else substr(h, 1, 12)
	sha <- function(f) tryCatch(.dw_sha256_file(f),
	 error = function(e) NA_character_)
	first_src <- function() {
		for (k in c("z", "teams")) if (!is.na(src_candidates[k])) {
			p <- src_candidates[[k]]; if (file.exists(p)) return(list(path = p, root = k))
		}
		NULL
	}

	dir.create(dirname(sandbox_path), recursive = TRUE, showWarnings = FALSE)
	needs_copy <- !file.exists(sandbox_path) || isTRUE(overwrite)

	if (needs_copy) {
		src <- first_src()
		if (is.null(src)) {
			.dw_stop_not_found(sprintf(
				"[cso_toolkit.dw_stage] '%s' not found in sandbox, Z:, or Teams.\n Looked: %s\n Fix: ask the producer to deposit this input, or remount the missing canonical drive.",
				basename(sandbox_path),
				paste(unique(c(sandbox_path, unname(src_candidates))), collapse = "\n        ")
			), path = sandbox_path)
		}
		# cross-mirror integrity: if BOTH mirrors exist, they must agree
		if (!is.na(src_candidates["z"]) && !is.na(src_candidates["teams"]) &&
		 file.exists(src_candidates[["z"]]) && file.exists(src_candidates[["teams"]])) {
			zsha <- sha(src_candidates[["z"]]); tsha <- sha(src_candidates[["teams"]])
			if (!is.na(zsha) && !is.na(tsha) && zsha != tsha &&
			 !.dw_same_record(src_candidates[["z"]], src_candidates[["teams"]])) {
				.dw_stop("FILE_DIFFERS", sprintf(
					"[cso_toolkit.dw_stage] CANONICAL INTEGRITY: Z: and Teams disagree for '%s'.\n Z=%s Teams=%s\n Fix: re-deposit the canonical artifact on whichever mirror is stale and re-stage; the producer's deposit pipeline must converge Z: and Teams before any reviewer reads.",
					basename(sandbox_path), short(zsha), short(tsha)), path = sandbox_path)
			}
		}
		src_sha <- sha(src$path)
		# Atomic-rename copy: stage to `<sandbox>.dw_stage.tmp`, verify the
		# tmp's hash, then `file.rename()` it onto `sandbox_path`. Without
		# this, two parallel reviewer R sessions racing to stage the same
		# file could each see `!file.exists(sandbox_path)`, both copy, and
		# the second writer would clobber the first mid-stream. Matches
		# the atomic-rename pattern dw_save already uses on its writes.
		tmp_path <- paste0(sandbox_path, ".dw_stage.tmp")
		ok_copy <- FALSE
		for (attempt in 1:2) {
			if (file.exists(tmp_path)) file.remove(tmp_path)
			file.copy(src$path, tmp_path, overwrite = TRUE)
			if (identical(sha(tmp_path), src_sha)) {
				# Windows: file.rename() cannot overwrite an existing
				# target. When overwrite = TRUE and sandbox_path already
				# exists (e.g. a forced re-stage to refresh a drifted
				# copy), file.remove() the existing target before the
				# rename. The window between remove and rename is microseconds;
				# the integrity contract is preserved because the rename's
				# success/failure is captured in ok_rename.
				if (file.exists(sandbox_path)) file.remove(sandbox_path)
				ok_rename <- tryCatch(
					file.rename(tmp_path, sandbox_path),
					warning = function(w) FALSE,
					error   = function(e) FALSE
				)
				if (isTRUE(ok_rename)) { ok_copy <- TRUE; break }
			}
			if (file.exists(tmp_path)) file.remove(tmp_path)
			if (attempt == 1) message("[dw_stage] copy mismatch for ",
			 basename(sandbox_path), " -- retrying once ...")
		}
		if (!ok_copy) {
			.dw_stop("COPY_DAMAGED", sprintf(
				"[cso_toolkit.dw_stage] COPY INTEGRITY: sandbox copy of '%s' does not match source after re-copy (src %s != sandbox %s).\n Fix: investigate the filesystem between %s and the sandbox (disk full / antivirus / permission); re-stage with overwrite = TRUE once the filesystem is healthy.",
				basename(sandbox_path), short(src_sha), short(sha(sandbox_path)), toupper(src$root)), path = sandbox_path)
		}
		# Sidecar: use jsonlite (same writer dw_save's .write_provenance uses);
		# `type` discriminates this sidecar from dw_save's `.provenance.json`
		# schema so neither code path silently mis-reads the other's format.
		jsonlite::write_json(list(
			type               = "dw_stage",
			source             = unname(src$path),
			source_root        = unname(src$root),
			sha256             = unname(src_sha),
			size               = unname(file.size(src$path)),
			mtime              = .dw_iso(file.mtime(src$path)),
			staged_at          = .dw_now_iso(),
			dw_toolkit_version = tryCatch(dw_toolkit_version(), error = function(e) NA_character_)
		), path = sidecar, auto_unbox = TRUE, pretty = TRUE, na = "null")
		message(sprintf("[dw_stage] %s staged from %s + copy verified (sha256 %s)",
		 basename(sandbox_path), toupper(src$root), short(src_sha)))
		return(sandbox_path)
	}

	# ---- later run, overwrite = FALSE: verify, do NOT re-copy ----
	if (!file.exists(sidecar)) {
		.dw_stop("RECORD_NOT_READABLE", sprintf(
			"[cso_toolkit.dw_stage] '%s' present in sandbox but has no archived hash sidecar at %s.\n Fix: re-stage with overwrite = TRUE to establish the baseline.",
			basename(sandbox_path), sidecar), path = sandbox_path)
	}
	sc <- tryCatch(
		jsonlite::fromJSON(sidecar, simplifyVector = TRUE),
		error = function(e) NULL
	)
	# Schema-type guard: refuse to read a sidecar that wasn't written by
	# dw_stage (e.g. a renamed dw_save sidecar). A missing `type` field
	# is tolerated for backwards compatibility with sidecars written
	# during the v0.4.5-dev iterations before the schema was finalised.
	if (!is.null(sc) && nzchar(sc$type %||% "") && !identical(sc$type, "dw_stage")) {
		.dw_stop("RECORD_NOT_READABLE", sprintf(
			"[cso_toolkit.dw_stage] sidecar at %s has type='%s' (expected 'dw_stage').\n Fix: re-stage with overwrite = TRUE to refresh -- the sidecar was likely written by another tool (e.g. dw_save) and shouldn't be interpreted as a dw_stage archive.",
			sidecar, sc$type), path = sandbox_path)
	}
	live <- sha(sandbox_path)
	if (is.null(sc) || is.na(live) || !identical(live, sc$sha256)) {
		.dw_stop("FILE_DIFFERS", sprintf(
			"[cso_toolkit.dw_stage] SANDBOX DRIFT: '%s' no longer matches its archived hash (archived %s != live %s).\n The staged copy was modified out of band.\n Fix: re-stage with overwrite = TRUE to restore the canonical version, or investigate which tool wrote to the sandbox before re-running the review.",
			basename(sandbox_path), short(sc$sha256 %||% NA), short(live)), path = sandbox_path)
	}
	# optional upstream-drift check (size+mtime fast-path; sha256 only on change).
	# The times are compared as times, to the second: a sidecar written before
	# v0.21.0 has the mtime in local time with its offset.
	src <- first_src()
	if (!is.null(src)) {
		same_time <- identical(as.numeric(.dw_parse_iso(sc$mtime)), floor(as.numeric(file.mtime(src$path))))
		if (file.size(src$path) != (sc$size %||% -1) || !same_time) {
			if (!identical(sha(src$path), sc$sha256)) {
				.dw_warn("STAGE_SOURCE_CHANGED", "dw_stage", path = src$path,
					message = sprintf("UPSTREAM CHANGED: '%s' on %s differs from the staged copy, which is the one read.", basename(sandbox_path), toupper(src$root)),
					why = "the file was deposited again after you staged it. It is not refreshed by itself, so that a reviewer decides when an input moves.",
					fix = "stage it again with overwrite = TRUE to read the new version.")
			}
		}
	}
	.dw_msg("dw_stage", "verified staged copy of ", basename(sandbox_path), v = v)
	sandbox_path
}

#' CSV/TSV/TXT reader (data.table::fread wrapper)
#'
#' @param path Character. Input path.
#' @param sep Character. Field separator.
#' @param cols Character vector. Optional column subset.
#' @param ... Passed to `data.table::fread`.
#'
#' `fread()` keeps a doubled quote inside a quoted field as two characters:
#' the field `"say ""hi"""` reads as `say ""hi""`, not `say "hi"`
#' (data.table #1109, #4779, open upstream). Every `""` in a character column
#' is therefore turned back into `"`, the RFC 4180 value that Python and
#' Stata read, so a dw_save() / dw_use() round trip no longer doubles the
#' quotes each time (#192). Skipped when the caller turns quoting off
#' (`quote = ""`). A non-standard file with `""` in an unquoted field is
#' collapsed too.
#'
#' A blank cell in a text column, `,,` or `,"",`, reads as `NA`, as in
#' Python (pandas) and Stata, where it is the missing string (step 4,
#' decision 2, docs/qa-audit-2026-12-05/decisions.md). `fread()` keeps it as
#' `""`. So does a cell of whitespace only, quoted or not: spaces, tabs, a
#' no-break space or any other Unicode space (`.DW_WS_CLASS`), in every
#' column (#320). A column that `fread()` read as text only because of such
#' cells is typed again without them, so a number column with a `"  "` cell
#' stays a number column. Skipped when the caller passes `na.strings`; the
#' typing is also skipped when the caller passes `colClasses` or
#' `keepLeadingZeros`.
#'
#' @return A `data.table`.
#'
#' @keywords internal
#' @noRd
.read_csv <- function(path, sep, cols = NULL, ...) {
	.require("data.table")
	if (grepl("\\.gz$", path, ignore.case = TRUE)) .require("R.utils")   # data.table needs it for a .gz
	dt <- data.table::fread(input = path, sep = sep,
	 select = cols, showProgress = FALSE, ...)
	dots <- list(...)
	unescape <- !identical(dots$quote, "")
	blank_na <- !("na.strings" %in% names(dots))
	retype <- blank_na && !any(c("colClasses", "keepLeadingZeros") %in% names(dots))
	if (blank_na && !("colClasses" %in% names(dots))) .dw_say_missing_spellings(path, sep, dt, dots)
	if (!unescape && !blank_na) return(dt)
	for (j in which(vapply(dt, is.character, logical(1)))) {
		x <- dt[[j]]
		changed <- FALSE
		spaces <- FALSE
		if (unescape) {
			hit <- !is.na(x) & grepl('""', x, fixed = TRUE)
			if (any(hit)) {
				x[hit] <- gsub('""', '"', x[hit], fixed = TRUE)
				changed <- TRUE
			}
		}
		if (blank_na) {
			blank <- .dw_is_blank(x)
			if (any(blank)) {
				spaces <- any(x[blank] != "")
				x[blank] <- NA_character_
				changed <- TRUE
			}
		}
		if (spaces && retype) x <- .dw_retype(x, dots)
		if (changed) data.table::set(dt, j = j, value = x)
	}
	# A text column read as a factor (stringsAsFactors = TRUE) gets the same
	# two rules on its levels; it kept "" and doubled quotes (#320).
	for (j in which(vapply(dt, is.factor, logical(1)))) {
		x <- dt[[j]]
		lv <- levels(x)
		new <- lv
		if (unescape) new <- gsub('""', '"', new, fixed = TRUE)
		if (blank_na) new[.dw_is_blank(new)] <- NA_character_
		if (!identical(new, lv)) {
			levels(x) <- new
			data.table::set(dt, j = j, value = x)
		}
	}
	dt
}

# The spellings of no number that `fread()` reads as missing in a column of
# numbers. Python (_NO_NUMBER) and Stata (dw_use) have the same list.
.DW_NO_NUMBER <- "[+-]?(NaN|nan|NAN|NaNQ|NaN%|qNaN|sNaN|1\\.#(IND|QNAN|SNAN)|#(N/A|VALUE!|REF!|NUM!|NAME\\?|NULL!|DIV/0!))"

#' Say which cells of number columns `fread()` read as missing
#'
#' `fread()` reads `NaN`, `#N/A` and the like as missing in a column of numbers
#' without a word. The file is read again, as text and only the columns
#' concerned, when a number column has a missing value and the file holds one
#' of the spellings.
#'
#' @param path,sep As in `.read_csv()`.
#' @param dt What `fread()` read.
#' @param dots The arguments the caller passed to `fread()`.
#' @return Nothing; warns with `USE_CELLS_AS_MISSING`.
#' @keywords internal
#' @noRd
.dw_say_missing_spellings <- function(path, sep, dt, dots) {
	some <- names(dt)[vapply(dt, function(x) (is.numeric(x) || is.logical(x)) && anyNA(x), logical(1))]
	some <- setdiff(some, names(dt)[duplicated(names(dt))])
	if (!length(some) || !.dw_file_has(path, c("NaN", "nan", "NAN", "1.#", "#N/A", "#VALUE!", "#REF!", "#NUM!", "#NAME?", "#NULL!", "#DIV/0!"))) return(invisible())
	args <- c(list(input = path, sep = sep, select = some, colClasses = "character", na.strings = NULL, showProgress = FALSE),
	          dots[!names(dots) %in% c("na.strings", "colClasses", "select", "drop", "col.names", "stringsAsFactors", "key")])
	raw <- tryCatch(do.call(data.table::fread, args), error = function(e) NULL)
	if (is.null(raw)) return(invisible())
	hits <- lapply(raw, function(x) grep(paste0("^\\s*", .DW_NO_NUMBER, "\\s*$"), x, value = TRUE, perl = TRUE, useBytes = TRUE))
	hits <- hits[lengths(hits) > 0L]
	if (!length(hits)) return(invisible())
	.dw_warn("USE_CELLS_AS_MISSING", "dw_use", path = path,
		message = sprintf("%d cell(s) read as missing in the number column(s) %s: %s.", sum(lengths(hits)), paste(names(hits), collapse = ", "),
			paste(sort(unique(trimws(unlist(hits))), method = "radix"), collapse = ", ")),
		why = "the other cells of each column are numbers, and these spellings, such as NaN and Excel's error values, stand for no number.",
		fix = "nothing, if no value is what they mean; otherwise correct them in the file or where it comes from.")
	invisible()
}

#' Does a file, compressed with gzip or not, hold one of these ASCII strings?
#' @keywords internal
#' @noRd
.dw_file_has <- function(path, strings) {
	con <- gzfile(path, "rb")
	on.exit(close(con))
	tail <- raw(0)
	repeat {
		block <- readBin(con, "raw", 16777216L)
		if (!length(block)) return(FALSE)
		block <- c(tail, block)
		if (any(vapply(strings, function(s) length(grepRaw(s, block, fixed = TRUE)) > 0L, logical(1)))) return(TRUE)
		tail <- utils::tail(block, 8L)
	}
}

# The Unicode White_Space characters, as a regular-expression class for
# perl = TRUE: tab to carriage return, space, next line, no-break space,
# ogham space mark, en quad to hair space, the line and paragraph
# separators, narrow no-break space, medium mathematical space and
# ideographic space. Written out rather than left to each engine's \s, so
# that R, Python (_WS_CHARS) and Stata (dw_use, dw_compare) mean the same
# characters by "whitespace" (#320).
.DW_WS_CLASS <- "[\t-\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]"

#' Which strings hold only whitespace (#320)
#'
#' @param x A vector, read as text.
#' @return A logical vector: `TRUE` for `""` and for a string made only of
#'   `.DW_WS_CLASS` characters, `FALSE` for `NA` and for a string that is
#'   not valid UTF-8 (a regular expression cannot read it).
#' @keywords internal
#' @noRd
.dw_is_blank <- function(x) {
	x <- enc2utf8(as.character(x))
	ok <- !is.na(x) & validUTF8(x)
	out <- logical(length(x))
	out[ok] <- grepl(paste0("^", .DW_WS_CLASS, "*$"), x[ok], perl = TRUE)
	out
}

#' Strings with whitespace removed from both ends (#320)
#'
#' `trimws()` removes only spaces, tabs and line ends; this removes every
#' `.DW_WS_CLASS` character, as Python's and Stata's comparisons do.
#'
#' @param x A vector, read as text.
#' @return A character vector; `NA` and strings that are not valid UTF-8
#'   are returned as they are.
#' @keywords internal
#' @noRd
.dw_trim_ws <- function(x) {
	x <- enc2utf8(as.character(x))
	ok <- !is.na(x) & validUTF8(x)
	x[ok] <- gsub(paste0("^", .DW_WS_CLASS, "+|", .DW_WS_CLASS, "+$"), "",
	              x[ok], perl = TRUE)
	x
}

#' Type a text column again once its whitespace cells are `NA` (#320)
#'
#' `fread()` reads a column as text when one cell is `"  "`, even if every
#' other cell is a number. Reading the cleaned column again with `fread()`
#' gives the type it would have had, by `fread()`'s own rules. The column
#' stays text when a value holds a comma, quote or line end (the column is
#' re-read as one-column text, so such a value would split), or when the
#' read fails.
#'
#' @param x Character vector, its whitespace cells already `NA`.
#' @param dots The arguments the caller passed to `fread()`.
#' @return `x`, or the column `fread()` reads from it.
#' @keywords internal
#' @noRd
.dw_retype <- function(x, dots) {
	vals <- x[!is.na(x)]
	if (any(grepl("[,\"\r\n]", vals))) return(x)
	args <- c(list(text = c("v", ifelse(is.na(x), "", x)), sep = ",", quote = "",
	               header = TRUE, na.strings = "", strip.white = FALSE,
	               showProgress = FALSE),
	          dots[intersect(names(dots), c("dec", "integer64", "logical01", "logicalYN"))])
	got <- tryCatch(do.call(data.table::fread, args), error = function(e) NULL)
	if (is.null(got) || nrow(got) != length(x) || ncol(got) != 1L) return(x)
	y <- got[[1L]]
	if (is.character(y)) x else y
}

#' Cheap schema-only introspection for the `cols_lenient` path in dw_use
#'
#' Returns a character vector of column names by reading only the file
#' metadata / header -- never the data payload. Returns `NULL` when the
#' format does not support cheap schema introspection (the caller then
#' skips lenient intersection and passes cols through unchanged).
#'
#' Format dispatch:
#' \itemize{
#'   \item `parquet`: `arrow::open_dataset(path)$schema$names` (metadata-only; avoids loading the data payload)
#'   \item `csv` / `tsv` / `txt`: `data.table::fread(path, nrows = 0)` header read
#'   \item `dta`: `haven::read_dta(path, n_max = 0)` header read
#'   \item `xlsx`, `xlsm`: `readxl::read_xlsx(path, n_max = 0)` header read
#'   \item other: `NULL` (no introspection)
#' }
#'
#' @keywords internal
#' @noRd
.dw_schema_cols <- function(path, fmt) {
	tryCatch(
		switch(fmt,
			parquet = {
				.require("arrow")
				# Metadata-only read; avoids loading the data payload for
				# large parquet files (594K-row CMRS series, etc.).
				arrow::open_dataset(path)$schema$names
			},
			csv = ,
			tsv = ,
			txt = {
				.require("data.table")
				sep <- if (identical(fmt, "csv")) "," else "\t"
				names(data.table::fread(input = path, sep = sep,
				                        nrows = 0, showProgress = FALSE))
			},
			dta = {
				.require("haven")
				names(haven::read_dta(path, n_max = 0))
			},
			xlsx = ,
			xlsm = {
				.require("readxl")
				names(readxl::read_xlsx(path, n_max = 0))
			},
			NULL
		),
		error = function(e) {
			.dw_warn("USE_COLS_NOT_MATCHED", "dw_use", path = path,
				message = sprintf("cols_lenient schema introspect failed for %s (%s): %s. Skipping lenient intersection.", basename(path), fmt, conditionMessage(e)),
				why = "the column names could not be read before the data, so a column in `cols` that the file does not have stops the read.",
				fix = "check that the file opens; or name in `cols` only columns that it has.")
			NULL
		}
	)
}

#' XLSX and XLSM reader (readxl::read_xlsx wrapper)
#'
#' A blank cell, a cell that is exactly `NA` and a cell of whitespace only
#' (`.DW_WS_CLASS`) read as `NA`, as in a CSV and as in Python and Stata, and a
#' number column with such a cell stays a number column (#605). `readxl`
#' trims spaces but not a no-break space, so a sheet with such a cell is read
#' again with it named as missing. Skipped when the caller passes `na`.
#'
#' A column with a text cell anywhere is text, as in Python and Stata. Left to
#' itself, `readxl` goes by the first 1,000 rows and turns text further down
#' into `NA`, so every row is looked at unless the caller passes `guess_max`.
#'
#' @param path Character. Input path.
#' @param sheet Sheet name or index (default `1`), or `NULL` to read **all**
#'   sheets into a named list of tibbles (one per sheet).
#' @param cols Character vector. Optional column subset (applied post-read).
#' @param ... Passed to `readxl::read_xlsx`.
#'
#' @return A tibble, or (when `sheet = NULL`) a named list of tibbles.
#'
#' @keywords internal
#' @noRd
.read_xlsx <- function(path, sheet = 1, cols = NULL, ...) {
	.require("readxl")
	own_na <- "na" %in% names(list(...))
	# An Excel sheet has at most 1,048,576 rows.
	read <- function(..., guess_max = 1048576) readxl::read_xlsx(path, ..., guess_max = guess_max)
	read_one <- function(sh) {
		if (own_na) {
			x <- read(sheet = sh, ...)
		} else {
			x <- read(sheet = sh, na = c("", "NA"), ...)
			text <- unlist(lapply(x[vapply(x, is.character, logical(1))], unique), use.names = FALSE)
			blank <- text[.dw_is_blank(text)]
			if (length(blank)) x <- read(sheet = sh, na = c("", "NA", unique(blank)), ...)
		}
		if (!is.null(cols)) x <- x[, intersect(names(x), cols), drop = FALSE]
		x
	}
	# Explicit `sheet = NULL` -> read every sheet into a named list of data
	# frames (read-all-sheets). The default `sheet = 1` is unchanged, so
	# existing single-sheet callers are unaffected.
	if (is.null(sheet)) {
		sheets <- readxl::excel_sheets(path)
		out <- lapply(sheets, read_one)
		names(out) <- sheets
		return(out)
	}
	read_one(sheet)
}

#' .RData / .rda reader (load() into a fresh env, returned as a list)
#'
#' @param path Character. Input path.
#' @param ... Passed to `base::load`.
#'
#' @return Named list of the loaded objects.
#'
#' @keywords internal
#' @noRd
.read_rdata <- function(path, ...) {
	env <- new.env(parent = emptyenv())
	load(path, envir = env)
	as.list(env)
}

# Note: the canonical-fallback resolver group (`.resolve_for_read*`)
# is documented inline at each function's own block below (lines 1700+).
# An older orphan docstring used to sit here for a now-merged helper;
# removed in v0.4.4 (PR #41) because roxygenise() was attaching it to
# the next exported function in source order
# (`dw_default_unicef_allowlist`).

# ============================================================================
# Remote-URL freeze (B1 from DW-Production alignment audit, 2026-05-25)
#
# `dw_use("https://...")` is a first-class call site. The URL must be
# in `dw_url_allowlist` (set by the consumer's profile; empty by
# default so the toolkit ships consumer-neutral); the response is
# downloaded once into the frozen-cache root and read from that
# frozen path on every subsequent call. Reviewer mode rejects calls
# that haven't been frozen by a producer yet, mirroring the existing
# no-API contract.
# ============================================================================

#' Standard URL-allowlist patterns for UNICEF-owned reference data
#'
#' Returns a character vector of `^...`-anchored regex patterns covering
#' UNICEF DRP GitHub-raw and repository URLs. Consumers seed
#' `dw_url_allowlist` from this constant instead of re-deriving the
#' patterns per project. Extend with project-specific patterns via
#' `c(dw_default_unicef_allowlist(), ...)`.
#'
#' Surfaced empirically by the DW-Production reviewer-mode audit on
#' 2026-05-28 (IM `01_immunization.R`): every URL-using sector script
#' was hand-writing the same `^https://raw\\.githubusercontent\\.com/unicef-drp/`
#' pattern. The helper consolidates the duplication and lets future
#' UNICEF-DRP additions land in one place upstream rather than in each
#' consumer's profile.
#'
#' The helper is purely additive: consumers must opt in by composing
#' it into their `dw_url_allowlist` (the URL-freeze safety contract is
#' unchanged -- no URL is fetchable without explicit ratification).
#'
#' @return Character vector of regex patterns.
#'
#' @examples
#' # The patterns a remote URL must match before dw_use() freezes it
#' dw_default_unicef_allowlist()
#'
#' # Add project-specific ones in the profile
#' dw_url_allowlist <- c(dw_default_unicef_allowlist(),
#'                       "^https://yourorg\\.github\\.io/")
#' rm(dw_url_allowlist)
#' @seealso [dw_use()] for the consumer that reads `dw_url_allowlist`.
#' @family io
#' @param debug Logical or `NULL`. Emit resolution detail for
#'   troubleshooting. `NULL` (default) inherits `getOption("dw.debug", FALSE)`.
#'   See [dw_verbosity()].
#' @export
dw_default_unicef_allowlist <- function(debug = NULL) {
	pats <- c(
		"^https://raw\\.githubusercontent\\.com/unicef-drp/",
		"^https://github\\.com/unicef-drp/"
	)
	.dw_dbg("dw_default_unicef_allowlist", "returning ", length(pats), " patterns", d = .dw_d(debug))
	pats
}

#' Is the URL allowlisted for remote-URL freeze?
#'
#' Internal. Reads `dw_url_allowlist` from `.GlobalEnv` (set by the
#' consumer's profile). Each entry is a PCRE; the URL matches if any
#' pattern matches. Empty / unset allowlist => no remote URLs allowed.
#'
#' @keywords internal
#' @noRd
.is_allowlisted_url <- function(url) {
	allow <- .try_get("dw_url_allowlist")
	# Check length FIRST so a zero-length allowlist doesn't trip
	# `allow[[1]]` with a subscript-out-of-bounds error.
	if (length(allow) == 0 || (is.atomic(allow) && all(is.na(allow)))) {
		return(FALSE)
	}
	any(vapply(allow, function(p) grepl(p, url), logical(1)))
}

#' Frozen-cache root for remote-URL freezes
#'
#' Internal. Resolution order:
#' 1. `dw_frozen_root` global if set;
#' 2. `<githubFolder>/_frozen` if `githubFolder` is set;
#' 3. `<getwd()>/_frozen`.
#'
#' @return Character path to the frozen-cache root.
#' @keywords internal
#' @noRd
.dw_frozen_root <- function() {
	.dw_frozen_root_resolved()$path
}

#' Frozen-cache root with resolution-source tag (v0.4.4+)
#'
#' Same logic as `.dw_frozen_root()` but returns a 2-element list:
#' \itemize{
#'   \item `$path` - the resolved filesystem path
#'   \item `$source` - which tier of the resolution chain fired:
#'     `"dw_frozen_root"` (#1, opt-in), `"githubFolder"` (#2, fallback),
#'     `"getwd"` (#3, last-resort fallback)
#' }
#' Used by `.resolve_remote_url()` to surface the chosen tier in the
#' missing-frozen-copy error envelope, so consumers can diagnose
#' resolution mismatches without grepping the toolkit source.
#'
#' @keywords internal
#' @noRd
.dw_frozen_root_resolved <- function() {
	root <- .try_get("dw_frozen_root")
	if (!is.na(root) && nzchar(root)) {
		return(list(path = root, source = "dw_frozen_root"))
	}
	gh <- .try_get("githubFolder")
	if (!is.na(gh) && nzchar(gh)) {
		return(list(path = file.path(gh, "_frozen"),
		            source = "githubFolder"))
	}
	list(path = file.path(getwd(), "_frozen"), source = "getwd")
}

#' Warn once per session when `.dw_frozen_root()` falls back beyond tier #1
#'
#' Emits a `message()` on the first remote-URL resolution when the
#' `dw_frozen_root` global is unset and the helper falls back to
#' `<githubFolder>/_frozen` (tier #2). Emits a `warning()` on fall-
#' back to `<getwd()>/_frozen` (tier #3) since that path is much less
#' stable across consumer configurations. The notice is gated by a
#' session-local sentinel so it fires only once per R session.
#'
#' Consumers that explicitly set `dw_frozen_root` (tier #1) get no
#' notice (they've opted in).
#'
#' @keywords internal
#' @noRd
.dw_frozen_root_notify_once <- function(resolved) {
	if (identical(resolved$source, "dw_frozen_root")) return(invisible(NULL))
	sentinel <- ".__cso_toolkit_frozen_root_notified__"
	if (isTRUE(.try_get(sentinel))) return(invisible(NULL))
	.dw_set_global(sentinel, TRUE)
	if (identical(resolved$source, "getwd")) {
		.dw_warn("USE_FROZEN_ROOT_NOT_SET", "dw_use",
			message = sprintf("`dw_frozen_root` global not set; falling back to %s ('getwd' tier).", resolved$path),
			why = "a file frozen from the web would be kept under the working folder, where nobody else finds it.",
			fix = "set `dw_frozen_root <- '<path>'` in your profile.")
	} else {
		message(sprintf(
			"[dw_use:remote] `dw_frozen_root` global not set; falling back to %s ('%s' tier). %s",
			resolved$path,
			resolved$source,
			"Set `dw_frozen_root <- '<path>'` in your profile if this is not the canonical location."
		))
	}
	invisible(NULL)
}

#' Map a remote URL to its frozen-cache filesystem path
#'
#' @keywords internal
#' @noRd
.url_to_frozen_path <- function(url) {
	rel <- sub("^https?://", "", url)
	file.path(.dw_frozen_root(), rel)
}

#' Write a `.provenance.json` sidecar for a frozen remote file
#'
#' `extra`: a named list of fields written after `sha256`, such as the
#' `git_blob` of a region release checked against its commit.
#' @keywords internal
#' @noRd
.write_remote_provenance <- function(url, frozen_path, extra = NULL) {
	.require("digest")
	.require("jsonlite")
	prov <- list(
		url = url,
		sha256 = .dw_sha256_file(frozen_path),
		bytes = unname(file.size(frozen_path)),
		fetched_at = .dw_now_iso(),
		fetched_by = .dw_current_user(),
		dw_mode = .try_get("dw_mode") %||% "unknown",
		written_with = .dw_written_with()
	)
	if (length(extra) > 0) prov <- append(prov, extra, after = 2L)
	sidecar <- paste0(frozen_path, ".provenance.json")
	tryCatch(
		jsonlite::write_json(prov, sidecar, auto_unbox = TRUE, pretty = TRUE),
		error = function(e) {
			.dw_warn("SAVE_RECORD_INCOMPLETE", "dw_use", path = frozen_path,
				message = sprintf("Remote-freeze sidecar write failed for %s: %s. The file itself was frozen.", frozen_path, conditionMessage(e)),
				why = "the folder cannot be written to, or another program holds the record.",
				fix = "check the folder, then freeze the file again with overwrite = TRUE.")
		}
	)
	invisible(sidecar)
}

#' Download a URL once and freeze it to the local cache
#'
#' @keywords internal
#' @noRd
.download_and_freeze <- function(url, frozen_path, at = NULL) {
	dir.create(dirname(frozen_path), recursive = TRUE, showWarnings = FALSE)
	message("[dw_use:remote] Downloading: ", url)
	utils::download.file(url, destfile = frozen_path, mode = "wb", quiet = TRUE)
	sidecar <- .write_remote_provenance(url, frozen_path, if (!is.null(at)) list(places = as.list(at$pending)))
	message("[dw_use:remote] Frozen to: ", frozen_path)
	if (!is.null(at)) return(invisible(.dw_save_copies(at, v = FALSE)))
	message("[dw_use:remote] COMMIT the frozen file + ", basename(sidecar),
	 " so subsequent runs are deterministic.")
	invisible(frozen_path)
}

#' Is the URL the region release file that dw_groupings() reads?
#'
#' Internal. `country_region.csv` of the Country and Region Metadata
#' release, as a raw GitHub URL (`raw.githubusercontent.com/...` or
#' `github.com/.../raw|blob/...`), at any ref. Case is ignored, as GitHub
#' ignores it in the owner and the repository. The pattern is kept here,
#' not taken from dw_groupings.R, so that dw_io.R stands alone; a test
#' checks that it matches the URL dw_groupings() builds (#552).
#'
#' @keywords internal
#' @noRd
.dw_is_region_release_url <- function(url) {
	grepl(paste0(
		"^https?://(raw\\.githubusercontent\\.com/unicef-drp/country-and-region-metadata-api-db/",
		"|github\\.com/unicef-drp/country-and-region-metadata-api-db/(raw|blob)/)",
		"[^?#]*/country_region\\.csv([?#].*)?$"
	), url, ignore.case = TRUE, perl = TRUE)
}

#' Refuse the region release file in dw_use() (#552)
#'
#' Internal. dw_groupings() checks a fetched release file against its
#' commit before it freezes it; dw_use() would freeze the same file
#' unchecked, at the path dw_groupings() reads. So dw_use() refuses the
#' file's URL in every mode, fetching or reading, and names
#' dw_groupings(ref = ) instead.
#'
#' @keywords internal
#' @noRd
.dw_refuse_region_release_url <- function(url) {
	seg <- sub(paste0(
		"^https?://(raw\\.githubusercontent\\.com/[^/]+/[^/]+/",
		"|github\\.com/[^/]+/[^/]+/(raw|blob)/)([^/?#]+).*$"
	), "\\3", url, ignore.case = TRUE, perl = TRUE)
	ref <- if (grepl("^[0-9a-fA-F]{40}$", seg)) tolower(seg) else "<full commit hash>"
	stop(sprintf(paste0(
		"[cso_toolkit.dw_use] The region release file is read with dw_groupings(), not dw_use(): %s\n",
		" dw_groupings() checks the file against its commit before it freezes it; dw_use() would freeze it unchecked, at the path dw_groupings() reads.\n",
		" Fix: dw_groupings(ref = \"%s\"); ref is the full commit hash of the release, not a branch or a tag.",
		" For the file itself, read the copy dw_groupings() freezes, by its local path:",
		" <dw_frozen_root>/raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/<commit>/country_region.csv"
	), url, ref), call. = FALSE)
}

#' Resolve a remote URL -- freeze on first download, error in reviewer
#' mode if not yet frozen
#'
#' @keywords internal
#' @noRd
.resolve_remote_url <- function(url) {
	if (.dw_is_region_release_url(url)) .dw_refuse_region_release_url(url)
	if (!.is_allowlisted_url(url)) {
		allow <- .try_get("dw_url_allowlist")
		allow_str <- if (length(allow) == 0 ||
		 (is.atomic(allow) && all(is.na(allow)))) {
			"<empty>"
		} else {
			paste(allow, collapse = ", ")
		}
		.dw_stop("NETWORK_NOT_ALLOWED", sprintf(
			"[cso_toolkit.dw_use] URL not in `dw_url_allowlist`: %s\n Configured allowlist: %s\n Fix: extend dw_url_allowlist in the consumer's profile, e.g.\n dw_url_allowlist <- c(dw_url_allowlist, '^https://raw\\\\.githubusercontent\\\\.com/your-org/')",
			url, allow_str
		))
	}
	resolved <- .dw_frozen_root_resolved()
	.dw_frozen_root_notify_once(resolved)
	frozen_path <- file.path(resolved$path, sub("^https?://", "", url))
	# A frozen folder inside the raw data follows `places`, for a producer.
	at <- if (identical(.dw_mode("dw_use"), "producer")) .dw_where(frozen_path, fn = "dw_use")
	if (!is.null(at) && any(file.exists(c(at$repo, at$teams, at$z)))) {
		# A copy that Teams did not get when the address was read is made now.
		canon <- .try_get(if (startsWith(at$name, "raw/")) "teamsRawDataCanonical" else "teamsWrkDataCanonical")
		if (at$home == "repo" && !is.na(at$teams) && file.exists(at$repo) && !file.exists(at$teams) && dir.exists(canon) &&
		    !is.null(.dw_read_record(at$repo)$places) && !nzchar(.dw_base_get(at$root, at$name)))
			.dw_save_copies(.dw_save_at(frozen_path), v = FALSE)
		frozen_path <- .dw_use_at(frozen_path, v = FALSE)$path
	}
	if (.dw_reads_deposit("dw_use")) {
		# The deposit's copy: Git has the record only.
		its <- .dw_where(frozen_path, fn = "dw_use")
		canon <- .dw_swap_root(frozen_path, .dw_str1(.try_get("teamsRawData")), .dw_str1(.try_get("teamsRawDataCanonical")))
		if (is.null(its) && !is.na(canon)) its <- .dw_where(canon, fn = "dw_use")
		if (!is.null(its) && any(file.exists(c(its$teams, its$z)))) frozen_path <- .resolve_for_read_reviewer(its$teams, TRUE)
	}
	if (file.exists(frozen_path)) {
		message("[dw_use:remote] Reading frozen: ",
		 sub(resolved$path, "<dw_frozen_root>", frozen_path, fixed = TRUE))
		.dw_run_fetch("dw_use", frozen_path, "frozen", url = url)
		return(frozen_path)
	}
	mode <- .dw_mode("dw_use")
	if (mode %in% c("reviewer", "publisher")) {
		# v0.4.4+: surface the frozen-root resolution tier in the error
		# envelope so consumers can diagnose path mismatches without
		# grepping the toolkit source.
		root_hint <- switch(resolved$source,
			dw_frozen_root = "explicit `dw_frozen_root` global",
			githubFolder   = "fallback via `<githubFolder>/_frozen`",
			getwd          = "fallback via `<getwd()>/_frozen` (least reliable)"
		)
		.dw_stop("NETWORK_NOT_ALLOWED", sprintf(
			"[cso_toolkit.dw_use:remote] %s mode forbids fetching from the network.\n Missing frozen copy: %s\n URL: %s\n Frozen-root resolution: %s (%s)\n Fix:\n   1. If the path above is wrong, set `dw_frozen_root <- '<your-canonical-frozen-path>'` in your profile.\n   2. Otherwise, a producer must call dw_use('%s') once and commit the frozen file + sidecar before the reviewer pipeline can read it.",
			if (identical(mode, "publisher")) "Publisher" else "Reviewer", frozen_path, url, resolved$path, root_hint, url
		))
	}
	if (!is.null(at)) {
		at <- .dw_save_at(frozen_path)
		frozen_path <- at$path
	}
	.download_and_freeze(url, frozen_path, at)
	.dw_run_fetch("dw_use", frozen_path, "fetched", url = url)
	frozen_path
}

# ============================================================================

#' @keywords internal
#' @noRd
.resolve_for_read <- function(path, fallback_canonical) {
	# Remote URL? Hand off to the freeze resolver.
	if (grepl("^https?://", path)) {
		return(.resolve_remote_url(path))
	}

	# v0.4.0: branch by mode.
	if (.dw_reads_deposit("dw_use")) {
		return(.resolve_for_read_reviewer(path, fallback_canonical))
	}
	.resolve_for_read_producer(path, fallback_canonical)
}

#' Resolve a read path with NETWORK-FIRST order (reviewer and publisher mode)
#'
#' v0.4.0 (issue #14): for reviewer-mode reads we try canonical
#' destinations (Teams, then Z:) BEFORE falling back to the repo-local
#' copy. Rationale: reviewers must test against the producer-deposited
#' artifact, not a stale local cache that has drifted.
#'
#' Order:
#' 1. Canonical Teams path (substitute sandbox root -> canonical root).
#' 2. Z: drive mirror of the canonical Teams path (with `USE_Z_COPY`).
#' 3. Repo-local literal path (with `warning()` flagging provenance gap).
#' 4. `stop()` with "contact the sector producer" message.
#'
#' @keywords internal
#' @noRd
.resolve_for_read_reviewer <- function(path, fallback_canonical) {
	# Normalise the literal path once so equality / startsWith below
	# behave on Windows mixed-separator + 8.3 short-name inputs.
	path_n <- .normalize_for_comparison(path)

	# If the literal path IS canonical AND it exists, prefer it directly.
	if (dw_is_canonical(path_n) && file.exists(path_n)) {
		return(path_n)
	}

	mode <- .dw_mode("dw_use")
	who <- if (identical(mode, "publisher")) "Publisher" else "Reviewer"
	mirrors <- .dw_remote_mirrors(path_n)
	teams_alt <- mirrors$teams
	z_alt <- mirrors$z
	attempted <- character(0)

	# 1. Teams canonical
	if (!is.na(teams_alt) && nzchar(teams_alt)) {
		attempted <- c(attempted, teams_alt)
		if (file.exists(teams_alt)) {
			message("[dw_use:", mode, "] Reading canonical (Teams): ", teams_alt)
			return(teams_alt)
		}
	}

	# 2. Z: drive mirror (derived from Teams canonical)
	if (!is.na(z_alt) && nzchar(z_alt)) {
		attempted <- c(attempted, z_alt)
		if (file.exists(z_alt)) {
			.dw_warn("USE_Z_COPY", "dw_use", path = z_alt,
				message = sprintf("The deposit does not have %s, or cannot be reached: its copy on Z: was read, %s.", basename(path), z_alt),
				why = "the two shared stores should hold the same file, and only one has it.",
				fix = "check that Teams is in sync; if the file is not in the deposit, ask the producer to save it again.")
			return(z_alt)
		}
	}

	# 3. Repo-local fallback (with provenance warning)
	attempted <- c(attempted, path)
	if (isTRUE(fallback_canonical) && file.exists(path)) {
		.dw_warn("USE_LOCAL_COPY", "dw_use", path = path,
			message = sprintf("%s-mode canonical paths unavailable; falling back to repo-local copy at %s.", who, path),
			why = "nothing says that this copy is the deposited file, so a result made from it is not a review.",
			fix = "reconnect to Teams or Z: and run it again.")
		return(path)
	}

	# 4. Hard-stop
	.dw_stop_not_found(sprintf(
		"[cso_toolkit.dw_use] %s-mode read: file '%s' not found on Teams, Z:, or in the repo.\n Attempted:\n %s\n Fix: the producer has not deposited this artifact yet, or your network mount is missing. Contact the sector producer.",
		who, basename(path),
		paste(unique(attempted), collapse = "\n ")
	), path = path)
}

#' Resolve a read path with LOCAL-FIRST order (producer mode; v0.3.0
#' behaviour preserved)
#'
#' @keywords internal
#' @noRd
.resolve_for_read_producer <- function(path, fallback_canonical) {
	if (file.exists(path)) return(path)
	if (!isTRUE(fallback_canonical)) {
		.dw_stop_not_found(sprintf(
			"[cso_toolkit.dw_use] File not found and fallback_canonical = FALSE: %s\n Fix: drop the fallback_canonical = FALSE argument, or verify the path exists.",
			path
		), path = path)
	}
	swaps <- list(
		c(.try_get("teamsRawData"), .try_get("teamsRawDataCanonical")),
		c(.try_get("teamsWrkData"), .try_get("teamsWrkDataCanonical")),
		c(.try_get("teamsFolder"), .try_get("teamsFolderCanonical"))
	)
	attempted <- c(path)
	for (sw in swaps) {
		if (!any(is.na(sw)) && nzchar(sw[1]) && nzchar(sw[2]) &&
		 !identical(.dw_rel_under(sw[1], sw[2]), "") && !is.na(alt <- .dw_swap_root(path, sw[1], sw[2]))) {
			attempted <- c(attempted, alt)
			if (file.exists(alt)) {
				message("[dw_use] Falling back to canonical: ", alt)
				return(alt)
			}
		}
	}
	.dw_stop_not_found(sprintf(
		"[cso_toolkit.dw_use] File not found at literal path or under any configured canonical root.\n Attempted:\n %s\n Fix: confirm the file was produced by the upstream pipeline, or that team*Canonical globals are set to the right roots.",
		paste(attempted, collapse = "\n ")
	), path = path)
}

#' Stop because a file to read is not there (#320)
#'
#' As `stop(msg, call. = FALSE)`, with the class `cso_toolkit_not_found` on
#' the error, so that [dw_compare()] can tell a reference that is missing (a
#' first deposit) from one that exists but cannot be read (an error).
#'
#' @param msg The message, with its envelope.
#' @param path The file.
#' @keywords internal
#' @noRd
.dw_stop_not_found <- function(msg, path = NULL) {
	.dw_stop("FILE_NOT_FOUND", msg, path = path, class = "cso_toolkit_not_found")
}

# ============================================================================
# dw_compare -- generalised compare-vs-canonical (lifted from nt/5b)
# ============================================================================

# The folding dw_compare() applies to every column the two sides share
# before it joins them: text, trimmed of every Unicode space (#320), and the
# empty equivalents made "". Its keys are checked on the same folded values
# (#455).
.dw_compare_fold <- function(v) {
	v <- .dw_trim_ws(v)
	v[is.na(v) | v %in% c("NA", "N/A", "NULL", ".")] <- ""
	v
}

#' Whether a value column is compared as numbers when the caller names none
#'
#' It holds numbers on both sides, or on one with no value at all on the other.
#'
#' @param a,b The column in each side.
#' @keywords internal
#' @noRd
.dw_compare_numeric <- function(a, b) {
	none <- function(v) all(is.na(v))
	(is.numeric(a) && is.numeric(b)) || (is.numeric(a) && none(b)) || (is.numeric(b) && none(a))
}

#' Stop when a side read from a file holds text that is not UTF-8 (#320)
#'
#' Python cannot read such a file at all; R reads its bytes, and its
#' comparison then failed inside the fold with R's own error. A reference
#' file goes to `unreadable()`, as any reference that cannot be read does;
#' a current file stops with the same envelope.
#'
#' @param x The data frame read from the file.
#' @param side `"current"` or `"reference"`.
#' @param unreadable `NULL`, or the function that stops for the reference.
#' @keywords internal
#' @noRd
.dw_compare_check_utf8 <- function(x, side, unreadable) {
	if (!is.data.frame(x)) return(invisible(NULL))
	for (nm in names(x)) {
		col <- x[[nm]]
		if (is.factor(col)) col <- levels(col)
		if (!is.character(col)) next
		bad <- !is.na(col) & !validUTF8(enc2utf8(col))
		if (!any(bad)) next
		why <- sprintf("column `%s` holds text that is not UTF-8 (row %d is the first).",
		               nm, which(bad)[1])
		if (!is.null(unreadable)) unreadable(why)
		stop(sprintf(
			"[cso_toolkit.dw_compare] `%s` cannot be compared: %s\n Fix: save the file as UTF-8, or read it with dw_use(..., encoding = \"Latin-1\") and pass the data frame.",
			side, why), call. = FALSE)
	}
	invisible(NULL)
}

#' What is wrong with the `by` keys of a comparison, if anything (#455)
#'
#' Every `by` column must be in both sides, and the keys must be unique in
#' each after the folding [dw_compare()] applies, since that is what it
#' joins on. One row whose keys are all empty is a key like any other; two
#' such rows repeat it. A side that is not a data frame (a path that could
#' not be read) is not checked. [dw_compare()] stops on a problem;
#' [dw_log_compare()] records it and goes on.
#'
#' @param current,reference A data frame, or a path.
#' @param by The key columns, or `NULL` when none was given.
#' @return `NULL`, or a list with `kind` (`"no_by"`, `"missing"` or
#'   `"duplicated"`), `what`, `lines`, `why` and `fix`.
#' @keywords internal
#' @noRd
.dw_compare_keys_problem <- function(current, reference, by) {
	if (!is.character(by) || !length(by) || anyNA(by) || !all(nzchar(by))) {
		return(list(kind = "no_by", what = "no `by` columns were given", lines = character(0),
		            why = "a comparison needs the columns that identify a row.",
		            fix = "pass `by`, the key columns of the output, such as c(\"REF_AREA\", \"INDICATOR\", \"TIME_PERIOD\")."))
	}
	sides <- list(current = current, "the reference" = reference)
	sides <- sides[vapply(sides, is.data.frame, logical(1))]
	gone <- lapply(sides, function(x) setdiff(by, names(x)))
	gone <- gone[lengths(gone) > 0]
	if (length(gone)) {
		return(list(kind = "missing", what = "the `by` columns are not all in both files",
		            lines = sprintf("missing from %s: %s", names(gone), vapply(gone, paste, "", collapse = ", ")),
		            why = "a key without them would match rows that are not the same (#455).",
		            fix = "pass in `by` the columns that identify a row in both files."))
	}
	lines <- character(0)
	for (s in names(sides)) {
		x <- sides[[s]]
		cols <- lapply(by, function(b) .dw_compare_fold(x[[b]]))
		keys <- do.call(paste, c(cols, sep = "\037"))
		dup <- duplicated(keys)
		n <- sum(dup)
		if (!n) next
		i <- which(dup)[1]
		example <- paste(sprintf("%s = \"%s\"", by, vapply(cols, `[`, "", i)), collapse = ", ")
		lines <- c(lines, sprintf("in %s, %s; for example %s is on %d rows", s,
		                          if (n == 1L) "1 row repeats a key" else sprintf("%d rows repeat a key", n),
		                          example, sum(keys == keys[i])))
	}
	if (!length(lines)) return(NULL)
	list(kind = "duplicated", what = "the `by` keys are not unique", lines = lines,
	     why = "with a key on several rows, the join pairs each of them with each row of that key on the other side, so the counts are wrong, and on a large file the join can run out of memory (#455).",
	     fix = "add to `by` the columns that tell those rows apart (dw_isid() checks a key), or remove the repeated rows.")
}

#' Compare a current dataset against a reference (added / removed / changed)
#'
#' Three-way comparison of two data frames keyed on `by`, returning the
#' rows added on the current side, removed on the reference side, and
#' value-changed rows on the intersection. Numeric value columns can use a
#' tolerance-based equality. Before comparing, every column on both sides
#' is read as text and trimmed of every Unicode space (case is kept), and
#' the empty equivalents (`""`, `"NA"`, `"N/A"`, `"NULL"`, `"."`) are
#' folded together.
#'
#' @param current Data frame or character path. The "new" side. In REVIEWER
#'   mode prefer an **in-memory** data frame: a wrk-rooted path is resolved
#'   network-first and redirected to the canonical deposit, so a path can
#'   silently compare the deposit against itself. An empty/0-row `current`
#'   warns ("nothing loaded to compare").
#' @param reference Data frame or character path. The "old" side. A missing
#'   reference file (a first producer deposit -- nothing in Teams/Z yet) is
#'   treated as empty with a warning, not an error. A file that is there but
#'   cannot be read stops the comparison (see Errors).
#' @param by Character vector of key columns. Each must be in both sides,
#'   and together they must identify the rows of each side after the
#'   folding above; one row whose keys are all empty is a key like any
#'   other. Otherwise the comparison stops (see Errors).
#' @param value_cols Character vector of columns to value-compare. Default
#' `NULL` (= all non-key columns present on both sides).
#' @param numeric_value_cols Subset of `value_cols` to compare as numbers,
#' within `tol`; the others are compared as text. `NULL` (default) takes
#' the columns that hold numbers on both sides, as Stata does.
#' `character(0)` compares every column as text.
#' @param tol Numeric tolerance for numeric value comparisons. Default
#' `1e-5`.
#' @param label Character. Label used in the summary row and report
#' filenames. Default `"compare"`.
#' @param write_report_to Character. Directory to write
#' `<label>_summary.csv`, `<label>_added_rows.csv`,
#' `<label>_removed_rows.csv`, `<label>_changed_rows.csv` (and, with
#' `diagnose = TRUE`, `<label>_profile.txt`). Default `NULL` (don't write).
#' @param diagnose Logical. `TRUE` adds `profile`, from [dw_profile_diff()]:
#'   which columns differ, how far the numeric values moved, and which key
#'   values the changed, added and removed rows concentrate on; and prints
#'   it. Default `FALSE`.
#' @param report Logical. `TRUE` adds `report`, the detailed report: the
#'   counts, the columns that differ, the changes of each numeric column by
#'   size and, with `unit_col`, every unit that differs. With
#'   `write_report_to` it is also written as `<label>_compare.md`, and its
#'   lines by unit as `<label>_by_unit.csv`. Python and Stata write the same
#'   Markdown file, byte for byte. Default `FALSE`.
#' @param unit_col Character or `NULL`. With `report`, the key column that
#'   names the unit of a row, such as the area. The report then lists each
#'   unit with a changed, added or removed row: how many rows, and the
#'   median and the largest relative change of the first column of
#'   `numeric_value_cols`.
#' @param base_units Character vector or `NULL`. With `unit_col`, the codes
#'   of the base units, such as the countries; every other code is an
#'   aggregate. The report then has a section for each of the two levels.
#'   `NULL` (default) puts every unit in one level.
#' @param group_col Character or `NULL`. With `unit_col`, a second key
#'   column to break each unit down by, such as the indicator.
#' @param level_names Character, two names: the level of the units in
#'   `base_units` (of every unit, without `base_units`) and the level of the
#'   others. Default `c("units", "aggregates")`.
#' @param max_lines Number. The most lines a table by unit shows in the
#'   report; `report$cells` and the CSV file keep every line. Default 1000.
#' @param refresh Logical. With `report` and `write_report_to`, `TRUE`, the
#'   default, writes the report again; `FALSE` keeps a report that is there,
#'   and the files beside it, and says so. The comparison is made and
#'   returned either way.
#'
#' @return A list with `summary` (one-row tibble) and `added`, `removed`,
#' `changed` data frames; with `diagnose = TRUE` also `profile`; with
#' `report = TRUE` also `report`, a list of `counts` (`rows`, `n`),
#' `columns` (`column`, `n_changed`), `bands` (`column`, `band`, `n`),
#' `levels`, `units` and `cells` (`NULL` without `unit_col`; `cells` has
#' `level`, `unit`, `status`, `group`, `rows`, `median_rel`, `max_rel`), and
#' `text`, the lines of the Markdown report.
#'
#' @section The report:
#' A relative change is `abs(current - reference) / abs(reference)`; it is
#' not measured where the reference is 0 or either value is not a number.
#' Each size band holds its lower limit. A percentage is rounded half up:
#' two decimals below 10%, one below 100%, none above, and `<0.01%` for a
#' change that would print as 0.00%. Units, statuses (changed, added,
#' removed) and groups are listed in that order, the codes by their bytes.
#' `text` holds no date, path or user name, so the same data give the same
#' lines. The file has, below its title, a header that `text` leaves out:
#' who produced the reference and when, in which language and with which
#' version of the toolkit, read from the record beside the file (`not
#' recorded` when `reference` is a data frame or has no record); in a
#' reviewer's session, who reviewed it and when; and the mode.
#'
#' @section Errors:
#' When `current` and `reference` are both paths that resolve to the same
#' file (in reviewer mode a sandbox path is read network-first from the
#' canonical deposit, so `dw_compare(sandbox_path, canonical_path)` would
#' read the deposit twice and report a false `0 changed`), stops with a
#' `[cso_toolkit.dw_compare]` envelope (#111). Pass `current` as an
#' in-memory data frame.
#'
#' Also stops, with the same envelope, when a `by` column is missing from
#' either side (it names the column and lists each side's columns), and
#' when the `by` keys are not unique in either side (it names the side,
#' how many rows repeat a key and one such key). Until #455 a missing
#' column was left out of the key without a message, and repeated keys
#' were joined many to many, which can match rows that are not the same
#' and outgrow the memory.
#'
#' Also stops when `reference` is a path to a file that exists but cannot
#' be read: [dw_use()] fails on it, it reads with no columns (a zero-byte
#' file), or it holds text that is not UTF-8. Until #320 any such file was
#' a first deposit, so a damaged deposit reported every current row as
#' added. A missing file is still a first deposit.
#'
#' @seealso [dw_use()] (used to materialise the inputs when paths are
#' supplied); [dw_merge()] for a Stata-style join with cardinality
#' assertion.
#' @family io
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @examples
#' current   <- data.frame(REF_AREA = c("AAA", "BBB", "CCC"),
#'                         OBS_VALUE = c(1, 2.5, 3))
#' reference <- data.frame(REF_AREA = c("AAA", "BBB", "DDD"),
#'                         OBS_VALUE = c(1, 2, 4))
#'
#' # One row added (CCC), one removed (DDD), one changed (BBB)
#' res <- dw_compare(current, reference, by = "REF_AREA",
#'                   value_cols = "OBS_VALUE")
#' res$summary
#' res$changed
#' @export
dw_compare <- function(current, reference,
 by,
 value_cols = NULL,
 numeric_value_cols = NULL,
 tol = 1e-5,
 label = "compare",
 write_report_to = NULL,
 diagnose = FALSE,
 report = FALSE,
 unit_col = NULL,
 base_units = NULL,
 group_col = NULL,
 level_names = c("units", "aggregates"),
 max_lines = 1000L,
 refresh = TRUE,
 verbose = NULL,
 debug = NULL) {

	.require("dplyr")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	# Two paths that dw_use() would read from the same file: in reviewer mode
	# a sandbox path is resolved network-first to the canonical deposit, so
	# both sides would be the deposit and the result a false "0 changed" (#111).
	if (is.character(current) && length(current) == 1 &&
	    is.character(reference) && length(reference) == 1) {
		res_of <- function(p) tryCatch(.dw_quiet(
			.resolve_for_read(p, fallback_canonical = TRUE)), error = function(e) NA_character_)
		rc <- res_of(current)
		rr <- res_of(reference)
		.dw_dbg("dw_compare", "current resolves to ", rc, " | reference to ", rr, d = d)
		if (.dw_same_file(rc, rr)) {
			stop(sprintf(
				"[cso_toolkit.dw_compare] `current` and `reference` resolve to the same file, so the comparison would report no change whatever the data:\n current:   %s\n reference: %s\n resolved:  %s\n Why: %s\n Fix: read the new data yourself and pass it as a data frame, e.g. dw_compare(current = data.table::fread(\"%s\"), reference = \"%s\", ...).",
				current, reference, rc,
				if (.dw_reads_deposit("dw_compare"))
					sprintf("in %s mode dw_use() reads a sandbox path network-first from the canonical deposit, so the new output was replaced by the deposited one.", .dw_mode("dw_compare"))
				else "both arguments point at one file.",
				current, reference), call. = FALSE)
		}
	}
	if (is.character(current) && length(current) == 1) {
		current <- .dw_unlisted(dw_use(current, verbose = v, debug = d))
		.dw_compare_check_utf8(current, "current", NULL)
	}
	# The file the reference comes from, whose record names the producer in the
	# report. dw_log_compare() reads the reference first and leaves the path
	# in an attribute.
	ref_file <- if (is.data.frame(reference)) attr(reference, "dw_source", exact = TRUE) else reference
	if (is.data.frame(reference)) attr(reference, "dw_source") <- NULL
	ref_file <- if (isTRUE(report) && !is.null(write_report_to) && is.character(ref_file) && length(ref_file) == 1) {
		tryCatch(.dw_quiet(
			.resolve_for_read(ref_file, fallback_canonical = TRUE)), error = function(e) NULL)
	}
	# The reference (deposited "old" side) is absent on a first producer run:
	# a missing file becomes NULL, warned below as a first deposit. A file
	# that is there but cannot be read stops, as does one that reads with no
	# columns (a zero-byte file) or with text that is not UTF-8: treating it
	# as a first deposit would report every current row as added (#320).
	ref_missing <- NULL
	if (is.character(reference) && length(reference) == 1) {
		ref_path <- reference
		unreadable <- function(why) {
			stop(sprintf(
				"[cso_toolkit.dw_compare] the reference file exists but cannot be read, so there is nothing to compare against:\n reference: %s\n Why: %s\n Only a missing reference is a first deposit.\n Fix: repair or replace the file, or point `reference` at the deposited one.",
				ref_path, why), call. = FALSE)
		}
		reference <- tryCatch(
			.dw_expecting("FILE_NOT_FOUND", .dw_unlisted(dw_use(reference, verbose = v, debug = d))),
			cso_toolkit_not_found = function(e) { ref_missing <<- e$dw$message; NULL },
			error = function(e) unreadable(conditionMessage(e))
		)
		if (is.data.frame(reference) && ncol(reference) == 0L) {
			unreadable("it reads with no columns, as an empty (zero-byte) file does.")
		}
		.dw_compare_check_utf8(reference, "reference", unreadable)
	}

	# A frame with no columns (data.frame()) carries nothing to compare on:
	# treat it as NULL, so it takes the other side's columns below.
	if (is.data.frame(current) && ncol(current) == 0L) current <- NULL
	if (is.data.frame(reference) && ncol(reference) == 0L) reference <- NULL

	# Both sides absent -> genuinely nothing (not even columns) to compare;
	# stop with guidance before the per-side warnings below.
	if (is.null(current) && is.null(reference)) {
		stop("[cso_toolkit.dw_compare] both `current` and `reference` are empty -- nothing to compare.\n Fix: load the new data into `current` (and deposit/point at a reference) first.", call. = FALSE)
	}

	# Degenerate-side warnings: an empty/absent side makes added/removed
	# misleading (all-removed or all-added), so surface it explicitly rather
	# than silently reporting a mass delta.
	side_empty <- function(z) is.null(z) || (is.data.frame(z) && nrow(z) == 0L)
	if (side_empty(current)) {
		.dw_warn("COMPARE_CURRENT_EMPTY", "dw_compare",
			message = "`current` is empty: every `reference` row reports as removed.",
			why = "no data is in memory to compare, most often because an earlier step produced none.",
			fix = "pass the recomputed rows in `current` (a data frame), and check the step that makes them.")
	}
	if (side_empty(reference)) {
		.dw_warn("COMPARE_REFERENCE_EMPTY", "dw_compare",
			message = sprintf("`reference` is empty%s: every `current` row reports as added.",
				if (!is.null(ref_missing)) sprintf(" (no file: %s)", ref_missing) else ""),
			why = "it is treated as a first deposit: there is nothing to compare with.",
			fix = "nothing, for a first deposit. Otherwise check that the reference file is there and can be read.")
	}

	# Backfill a NULL side with a 0-row frame matching the other's columns so the
	# added/removed/changed machinery still returns a clean degenerate result.
	if (is.null(current) && is.data.frame(reference)) current <- reference[0, , drop = FALSE]
	if (is.null(reference) && is.data.frame(current)) reference <- current[0, , drop = FALSE]

	common <- intersect(names(current), names(reference))
	# Every `by` column in both sides, and keys that identify the rows of each:
	# a column left out, or a key on several rows, would match rows that are not
	# the same, and a many-to-many join can outgrow the memory (#455).
	kp <- .dw_compare_keys_problem(current, reference, if (missing(by)) NULL else by)
	if (!is.null(kp)) {
		lines <- kp$lines
		if (identical(kp$kind, "missing")) {
			cols_of <- function(x) {
				n <- names(x)
				paste0(paste(utils::head(n, 8), collapse = ", "), if (length(n) > 8) ", ..." else "")
			}
			lines <- c(lines, sprintf("columns of current: %s", cols_of(current)),
			           sprintf("columns of the reference: %s", cols_of(reference)))
		}
		text <- sprintf("[cso_toolkit.dw_compare] %s%s\n Why: %s\n Fix: %s", kp$what,
		                if (length(lines)) paste0(":\n ", paste(lines, collapse = "\n ")) else ".",
		                kp$why, kp$fix)
		if (identical(kp$kind, "duplicated")) .dw_stop("KEYS_NOT_UNIQUE", text)
		stop(text, call. = FALSE)
	}
	value_cols <- if (is.null(value_cols)) setdiff(common, by) else value_cols[value_cols %in% common]
	# The profile measures the drift of the columns the caller names.
	measured <- intersect(numeric_value_cols, value_cols)
	numeric_value_cols <- if (is.null(numeric_value_cols)) {
		value_cols[vapply(value_cols, function(vc) .dw_compare_numeric(current[[vc]], reference[[vc]]), logical(1))]
	} else measured
	# The report's settings, checked before the comparison is made.
	rp <- .dw_compare_report_problem(isTRUE(report), by, unit_col, base_units, group_col, level_names, max_lines, refresh)
	if (!is.null(rp)) {
		stop(sprintf("[cso_toolkit.dw_compare] %s\n Why: %s\n Fix: %s", rp$what, rp$why, rp$fix), call. = FALSE)
	}
	.dw_msg("dw_compare", sprintf(
	 "%s: current=%d rows vs reference=%d rows | keys [%s] | value cols [%s]",
	 label, nrow(current), nrow(reference),
	 paste(by, collapse = ", "), paste(value_cols, collapse = ", ")), v = v)

	current <- dplyr::mutate(current, dplyr::across(dplyr::all_of(common), .dw_compare_fold))
	reference <- dplyr::mutate(reference, dplyr::across(dplyr::all_of(common), .dw_compare_fold))

	added <- dplyr::anti_join(current, reference, by = by)
	removed <- dplyr::anti_join(reference, current, by = by)
	.dw_dbg("dw_compare", "anti-join added=", nrow(added), " removed=", nrow(removed), d = d)

	cur_sub <- dplyr::select(current, dplyr::all_of(c(by, value_cols)))
	ref_sub <- dplyr::select(reference, dplyr::all_of(c(by, value_cols)))
	joined <- dplyr::inner_join(ref_sub, cur_sub, by = by,
	 suffix = c("_reference", "_current"))

	values_equal <- function(a, b, numeric) {
		both_missing <- (a == "") & (b == "")
		if (numeric) {
			an <- suppressWarnings(as.numeric(a))
			bn <- suppressWarnings(as.numeric(b))
			both_numeric <- !is.na(an) & !is.na(bn)
			numeric_equal <- both_numeric & (an == bn | abs(an - bn) <= tol)
			both_str <- is.na(an) & is.na(bn)
			str_eq <- both_str & a == b
			both_missing | numeric_equal | str_eq
		} else {
			both_missing | a == b
		}
	}

	for (vc in value_cols) {
		joined[[paste0("changed_", vc)]] <- !values_equal(
			joined[[paste0(vc, "_reference")]],
			joined[[paste0(vc, "_current")]],
			numeric = vc %in% numeric_value_cols
		)
	}
	changed <- dplyr::filter(joined, dplyr::if_any(dplyr::starts_with("changed_"), ~ .x))

	summary_tbl <- tibble::tibble(
		label = label,
		reference_rows = nrow(reference),
		current_rows = nrow(current),
		row_delta = nrow(current) - nrow(reference),
		added = nrow(added),
		removed = nrow(removed),
		changed = nrow(changed),
		completed_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S")
	)

	.dw_msg("dw_compare", sprintf(
	 "%s: added=%d | removed=%d | changed=%d | row delta %+d",
	 label, nrow(added), nrow(removed), nrow(changed), nrow(current) - nrow(reference)), v = v)

	# With refresh = FALSE a report that exists is kept, and with it the files
	# written beside it, which belong to the same comparison (#615).
	if (!is.null(write_report_to) && isTRUE(report) && !refresh) {
		kept <- file.path(write_report_to, paste0(label, "_compare.md"))
		if (file.exists(kept)) {
			.dw_msg("dw_compare", "`refresh` is FALSE: kept the report that was there, and the files beside it: ", kept, v = v)
			write_report_to <- NULL
		}
	}
	if (!is.null(write_report_to)) {
		dir.create(write_report_to, recursive = TRUE, showWarnings = FALSE)
		prefix <- file.path(write_report_to, label)
		.require("data.table")
		data.table::fwrite(summary_tbl, paste0(prefix, "_summary.csv"))
		data.table::fwrite(added, paste0(prefix, "_added_rows.csv"))
		data.table::fwrite(removed, paste0(prefix, "_removed_rows.csv"))
		data.table::fwrite(changed, paste0(prefix, "_changed_rows.csv"))
	}

	out <- list(summary = summary_tbl, added = added, removed = removed, changed = changed)
	if (isTRUE(diagnose)) {
		out$profile <- dw_profile_diff(out, by = by, numeric_value_cols = measured)
		if (length(out$profile$text)) {
			.dw_msg("dw_compare", label, " profile:\n", paste(out$profile$text, collapse = "\n"), v = v)
		}
		if (!is.null(write_report_to)) {
			writeLines(out$profile$text, file.path(write_report_to, paste0(label, "_profile.txt")))
		}
	}
	if (isTRUE(report)) {
		out$report <- .dw_compare_report(current, reference, added, removed, joined, by, value_cols,
		                                 numeric_value_cols, tol, label, unit_col, base_units, group_col,
		                                 level_names, max_lines)
		if (!is.null(write_report_to)) {
			# The same bytes on every system: UTF-8, line feeds.
			con <- file(file.path(write_report_to, paste0(label, "_compare.md")), open = "wb")
			# The header goes below the title, in the file only.
			text <- append(out$report$text, c(.dw_report_header(ref_file), ""), after = 2L)
			writeLines(enc2utf8(text), con, sep = "\n", useBytes = TRUE)
			close(con)
			if (is.data.frame(out$report$cells) && nrow(out$report$cells)) {
				data.table::fwrite(out$report$cells, file.path(write_report_to, paste0(label, "_by_unit.csv")))
			}
		}
	}
	if (!is.null(write_report_to)) {
		.dw_msg("dw_compare", "report written to: ", write_report_to, v = v)
	}
	out
}

#' Are two resolved paths the same file? (`NA` never is)
#' @keywords internal
#' @noRd
.dw_same_file <- function(a, b) {
	if (length(a) != 1 || length(b) != 1 || is.na(a) || is.na(b)) return(FALSE)
	na <- normalizePath(a, winslash = "/", mustWork = FALSE)
	nb <- normalizePath(b, winslash = "/", mustWork = FALSE)
	if (.Platform$OS.type == "windows") identical(tolower(na), tolower(nb)) else identical(na, nb)
}

#' Profile where a dw_compare() mismatch comes from
#'
#' Turns the frames [dw_compare()] returns into a short diagnosis, so
#' "36,334 changed" becomes "the column `POP_COVERAGE`, all regional
#' aggregates, a median relative drift of 0.01%". Lifted from
#' DW-Production's `.dw_diff_profile()` (#111). `dw_compare(diagnose = TRUE)`
#' calls it.
#'
#' @param cmp The list [dw_compare()] returns (`changed`, `added`,
#'   `removed`).
#' @param by Character. The key columns of the comparison.
#' @param numeric_value_cols Character or `NULL`. Value columns whose drift
#'   is measured (absolute and relative quantiles).
#' @param top_n Integer. How many key values to list per key. Default 5.
#'
#' @return A list of data frames and the printable lines:
#'   \describe{
#'     \item{`columns`}{`column`, `n_changed`: which value columns differ,
#'       most first.}
#'     \item{`magnitude`}{`column`, then `abs_q50`, `abs_q90`, `abs_q99`,
#'       `abs_max` and `rel_q50` ... `rel_max`, over the rows where that
#'       column changed (relative to the reference value; `NA` where it is
#'       0).}
#'     \item{`keys`}{`key`, `value`, `n`, `pct`: the `top_n` values of each
#'       key among the changed rows.}
#'     \item{`added`, `removed`}{`key`, `value`, `n`: the same for added and
#'       removed rows.}
#'     \item{`text`}{Character: the profile as lines, empty when there is
#'       no difference.}
#'   }
#'
#' @seealso [dw_compare()]
#' @family io
#' @export
#' @examples
#' current   <- data.frame(REF_AREA = c("AAA", "BBB", "CCC"),
#'                         OBS_VALUE = c(1, 2.5, 3))
#' reference <- data.frame(REF_AREA = c("AAA", "BBB", "DDD"),
#'                         OBS_VALUE = c(1, 2, 4))
#' cmp <- dw_compare(current, reference, by = "REF_AREA",
#'                   numeric_value_cols = "OBS_VALUE")
#' cat(dw_profile_diff(cmp, by = "REF_AREA",
#'                     numeric_value_cols = "OBS_VALUE")$text, sep = "\n")
dw_profile_diff <- function(cmp, by, numeric_value_cols = NULL, top_n = 5L) {
	q <- function(x) {
		x <- x[is.finite(x)]
		if (!length(x)) return(rep(NA_real_, 4))
		unname(stats::quantile(x, c(0.5, 0.9, 0.99, 1), names = FALSE))
	}
	top <- function(df, k, n) {
		tt <- sort(table(as.character(df[[k]])), decreasing = TRUE)
		tt <- tt[seq_len(min(n, length(tt)))]
		data.frame(key = rep(k, length(tt)), value = names(tt), n = as.integer(tt),
		           stringsAsFactors = FALSE)
	}
	fmt <- function(x) paste(vapply(x, function(z) if (is.na(z)) "n/a" else format(signif(z, 3)),
	                                character(1)), collapse = " / ")
	ch <- cmp$changed
	columns <- data.frame(column = character(0), n_changed = integer(0), stringsAsFactors = FALSE)
	magnitude <- data.frame(column = character(0), stringsAsFactors = FALSE)
	keys <- data.frame(key = character(0), value = character(0), n = integer(0), pct = numeric(0),
	                   stringsAsFactors = FALSE)
	text <- character(0)
	if (is.data.frame(ch) && nrow(ch) > 0) {
		flags <- grep("^changed_", names(ch), value = TRUE)
		tally <- vapply(flags, function(f) sum(ch[[f]], na.rm = TRUE), numeric(1))
		columns <- data.frame(column = sub("^changed_", "", flags), n_changed = as.integer(tally),
		                      stringsAsFactors = FALSE)
		columns <- columns[columns$n_changed > 0, , drop = FALSE]
		columns <- columns[order(-columns$n_changed), , drop = FALSE]
		rownames(columns) <- NULL
		if (nrow(columns)) {
			text <- c(text, sprintf("  diff columns: %s",
			                        paste(sprintf("%s(%d)", columns$column, columns$n_changed), collapse = " ")))
		}
		mrows <- list()
		for (vc in intersect(numeric_value_cols, columns$column)) {
			rc <- paste0(vc, "_reference"); cc <- paste0(vc, "_current")
			if (!all(c(rc, cc) %in% names(ch))) next
			sel <- ch[[paste0("changed_", vc)]] %in% TRUE
			rv <- suppressWarnings(as.numeric(ch[[rc]][sel]))
			cv <- suppressWarnings(as.numeric(ch[[cc]][sel]))
			ad <- abs(cv - rv)
			rel <- ifelse(abs(rv) > 1e-9, ad / abs(rv), NA_real_)
			qa <- q(ad); qr <- q(rel)
			mrows[[vc]] <- data.frame(column = vc,
				abs_q50 = qa[1], abs_q90 = qa[2], abs_q99 = qa[3], abs_max = qa[4],
				rel_q50 = qr[1], rel_q90 = qr[2], rel_q99 = qr[3], rel_max = qr[4],
				stringsAsFactors = FALSE)
			text <- c(text, sprintf("  %s |abs| q50/q90/q99/max: %s | rel: %s", vc, fmt(qa), fmt(qr)))
		}
		if (length(mrows)) magnitude <- do.call(rbind, unname(mrows))
		krows <- list()
		for (k in intersect(by, names(ch))) {
			t <- top(ch, k, top_n)
			t$pct <- round(100 * t$n / nrow(ch), 1)
			krows[[k]] <- t
			text <- c(text, sprintf("  changed by %s (%d distinct): %s", k,
			                        length(unique(as.character(ch[[k]]))),
			                        paste(sprintf("%s(%s%%)", t$value, format(t$pct, trim = TRUE)), collapse = " ")))
		}
		if (length(krows)) { keys <- do.call(rbind, unname(krows)); rownames(keys) <- NULL }
	}
	side <- function(nm) {
		df <- cmp[[nm]]
		empty <- data.frame(key = character(0), value = character(0), n = integer(0), stringsAsFactors = FALSE)
		if (!is.data.frame(df) || nrow(df) == 0) return(empty)
		rows <- lapply(intersect(by, names(df)), function(k) top(df, k, top_n))
		if (!length(rows)) return(empty)
		out <- do.call(rbind, rows); rownames(out) <- NULL
		text <<- c(text, sprintf("  %s rows by key -- %s", nm, paste(vapply(split(out, factor(out$key, levels = unique(out$key))),
			function(g) sprintf("%s: %s", g$key[1], paste(sprintf("%s(%d)", g$value, g$n), collapse = ",")),
			character(1)), collapse = " | ")))
		out
	}
	added <- side("added")
	removed <- side("removed")
	list(columns = columns, magnitude = magnitude, keys = keys,
	     added = added, removed = removed, text = text)
}

#' What is wrong with the settings of dw_compare()'s report, or `NULL`
#' @keywords internal
#' @noRd
.dw_compare_report_problem <- function(report, by, unit_col, base_units, group_col, level_names, max_lines,
                                       refresh = TRUE) {
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
	if (!isTRUE(refresh) && !identical(refresh, FALSE)) {
		return(list(what = "`refresh` must be `TRUE` or `FALSE`.",
		            why = "it says whether a report that exists is written again.",
		            fix = "leave it out to write the report again, or pass `refresh = FALSE` to keep it."))
	}
	if (!report) {
		if (!refresh) {
			return(list(what = "`refresh` is about the report, and `report` is not `TRUE`.",
			            why = "without the report it would be ignored without a message.",
			            fix = "add `report = TRUE`, or leave it out."))
		}
		if (is.null(unit_col) && is.null(base_units) && is.null(group_col)) return(NULL)
		return(list(what = "`unit_col`, `base_units` and `group_col` describe the report, and `report` is not `TRUE`.",
		            why = "without the report they would be ignored without a message.",
		            fix = "add `report = TRUE`, or leave them out."))
	}
	if (is.null(unit_col)) {
		if (is.null(base_units) && is.null(group_col)) return(NULL)
		return(list(what = "`base_units` and `group_col` need `unit_col`.",
		            why = "they split and break down the units, and no column names the unit.",
		            fix = "name the column in `unit_col`, as `unit_col = \"REF_AREA\"`."))
	}
	for (nm in c("unit_col", "group_col")) {
		x <- if (nm == "unit_col") unit_col else group_col
		if (is.null(x)) next
		if (!one(x) || !(x %in% by)) {
			return(list(what = sprintf("`%s` must be one of the `by` columns (%s).", nm, paste(by, collapse = ", ")),
			            why = "a row is counted under the unit its key names; a column that is not in the key can differ between the two sides.",
			            fix = sprintf("pass one key column in `%s`.", nm)))
		}
	}
	if (!is.null(group_col) && identical(group_col, unit_col)) {
		return(list(what = "`group_col` is the same column as `unit_col`.",
		            why = "the breakdown would repeat the unit.",
		            fix = "pass another key column in `group_col`, or leave it out."))
	}
	if (!is.null(base_units) && !is.character(base_units)) {
		return(list(what = "`base_units` must be a character vector of codes.",
		            why = "the codes are matched with the values of `unit_col`, which are compared as text.",
		            fix = "pass the codes as text, as `base_units = c(\"AAA\", \"BBB\")`."))
	}
	if (!is.character(level_names) || length(level_names) != 2L || anyNA(level_names) ||
	    any(!nzchar(level_names)) || level_names[1] == level_names[2]) {
		return(list(what = "`level_names` must be two different names.",
		            why = "the first names the units in `base_units` (or every unit, without it), the second the others.",
		            fix = "pass, for example, `level_names = c(\"countries\", \"aggregates\")`."))
	}
	if (!is.numeric(max_lines) || length(max_lines) != 1L || is.na(max_lines) || max_lines < 1) {
		return(list(what = "`max_lines` must be 1 or more.",
		            why = "it is the number of lines a table of the report shows.",
		            fix = "pass `max_lines = 1000`, the default, or another positive number."))
	}
	NULL
}

#' The detailed report of a dw_compare() comparison
#'
#' Builds what `dw_compare(report = TRUE)` returns as `report`: the counts,
#' the columns that differ, the changes by size and, with `unit_col`, every
#' unit that differs, by level. The same lines are written by Python and
#' Stata, so every number is formatted by a rule all three can follow.
#' @keywords internal
#' @noRd
.dw_compare_report <- function(current, reference, added, removed, joined, by, value_cols,
                               numeric_value_cols, tol, label, unit_col, base_units, group_col,
                               level_names, max_lines) {
	big <- function(x) formatC(as.numeric(x), format = "f", digits = 0, big.mark = ",")
	# A change that was not measured reads "n/a" for a changed row, and is
	# left empty for an added or removed one, which has no change.
	pct <- function(r, status) {
		vapply(seq_along(r), function(i) {
			z <- r[i]
			if (is.na(z)) return(if (status[i] == "changed") "n/a" else "")
			# Rounded half up by hand, so that R, Python and Stata print one
			# text for a value that lies halfway.
			p <- z * 100
			if (p < 0.005) return("<0.01%")
			if (p < 10) return(sprintf("%.2f%%", floor(p * 100 + 0.5) / 100))
			if (p < 100) return(sprintf("%.1f%%", floor(p * 10 + 0.5) / 10))
			paste0(formatC(floor(p + 0.5), format = "f", digits = 0, big.mark = ","), "%")
		}, character(1))
	}
	esc <- function(x) gsub("|", "\\|", gsub("[\r\n]+", " ", as.character(x)), fixed = TRUE)
	code <- function(x) paste0("`", esc(x), "`")
	ord <- function(...) order(..., method = "radix")
	cap1 <- function(s) paste0(toupper(substr(s, 1, 1)), substr(s, 2, nchar(s)))
	flag <- function(vc) joined[[paste0("changed_", vc)]] %in% TRUE
	rel_of <- function(vc, sel) {
		rv <- suppressWarnings(as.numeric(joined[[paste0(vc, "_reference")]][sel]))
		cv <- suppressWarnings(as.numeric(joined[[paste0(vc, "_current")]][sel]))
		ifelse(is.finite(rv) & is.finite(cv) & abs(rv) > 1e-9, abs(cv - rv) / abs(rv), NA_real_)
	}
	# The middle value, or the mean of the two middle ones, written out so
	# that the three languages add and halve in the same order.
	med <- function(x) {
		x <- sort(x[!is.na(x)]); n <- length(x)
		if (!n) return(NA_real_)
		if (n %% 2) x[(n + 1) / 2] else (x[n / 2] + x[n / 2 + 1]) / 2
	}
	top <- function(x) { x <- x[!is.na(x)]; if (length(x)) max(x) else NA_real_ }

	any_changed <- rep(FALSE, nrow(joined))
	for (vc in value_cols) any_changed <- any_changed | flag(vc)
	counts <- data.frame(
		rows = c("reference", "current", "same", "changed", "added", "removed"),
		n = c(nrow(reference), nrow(current), nrow(joined) - sum(any_changed), sum(any_changed),
		      nrow(added), nrow(removed)),
		stringsAsFactors = FALSE)

	tally <- vapply(value_cols, function(vc) sum(flag(vc)), numeric(1))
	columns <- data.frame(column = value_cols, n_changed = as.numeric(tally), stringsAsFactors = FALSE)
	columns <- columns[columns$n_changed > 0, , drop = FALSE]
	columns <- columns[ord(-columns$n_changed, columns$column), , drop = FALSE]
	rownames(columns) <- NULL

	band_names <- c("Under 0.01%", "0.01% to 0.1%", "0.1% to 1%", "1% to 10%", "10% and over",
	                "Not measured (the reference is 0 or not a number)")
	bands <- data.frame(column = character(0), band = character(0), n = numeric(0), stringsAsFactors = FALSE)
	for (vc in intersect(numeric_value_cols, columns$column)) {
		rel <- rel_of(vc, flag(vc))
		# Each band holds its lower limit and not its upper one.
		n <- c(sum(rel < 1e-4, na.rm = TRUE), sum(rel >= 1e-4 & rel < 1e-3, na.rm = TRUE),
		       sum(rel >= 1e-3 & rel < 1e-2, na.rm = TRUE), sum(rel >= 1e-2 & rel < 1e-1, na.rm = TRUE),
		       sum(rel >= 1e-1, na.rm = TRUE), sum(is.na(rel)))
		bands <- rbind(bands, data.frame(column = vc, band = band_names, n = as.numeric(n), stringsAsFactors = FALSE))
	}

	tol_txt <- sub("\\.$", "", sub("0+$", "", sprintf("%.12f", tol)))
	text <- c(sprintf("# Comparison report: %s", esc(label)), "",
	          sprintf("- Key: %s", paste(code(by), collapse = ", ")),
	          sprintf("- Columns compared: %s", big(length(value_cols))),
	          sprintf("- Columns compared as numbers, with a tolerance of %s: %s", tol_txt,
	                  if (length(numeric_value_cols)) paste(code(numeric_value_cols), collapse = ", ") else "none"))
	if (!is.null(unit_col)) {
		text <- c(text, sprintf("- Unit column: %s", code(unit_col)))
		if (!is.null(group_col)) text <- c(text, sprintf("- Breakdown column: %s", code(group_col)))
	}
	count_names <- c("In the reference", "In the current data", "Same on both sides", "Changed",
	                 "Added (only in the current data)", "Removed (only in the reference)")
	text <- c(text, "", "## Counts", "", "| Rows | Count |", "|---|---:|",
	          sprintf("| %s | %s |", count_names, big(counts$n)),
	          "", "## Columns that differ", "")
	text <- c(text, if (nrow(columns)) c("| Column | Changed rows |", "|---|---:|",
	                                     sprintf("| %s | %s |", code(columns$column), big(columns$n_changed)))
	                else "No column differs.")
	for (vc in unique(bands$column)) {
		b <- bands[bands$column == vc, , drop = FALSE]
		text <- c(text, "", sprintf("## Size of the changes in %s", code(vc)), "",
		          "Relative to the reference value.", "",
		          "| Change | Rows |", "|---|---:|", sprintf("| %s | %s |", b$band, big(b$n)))
	}

	levels_tbl <- units <- cells <- NULL
	if (!is.null(unit_col)) {
		measured <- intersect(numeric_value_cols, value_cols)
		measured <- if (length(measured)) measured[1] else NULL
		rel <- rep(NA_real_, nrow(joined))
		if (!is.null(measured)) { sel <- flag(measured); rel[sel] <- rel_of(measured, sel) }
		grp <- function(df) if (is.null(group_col)) rep("", nrow(df)) else as.character(df[[group_col]])
		rows <- rbind(
			data.frame(unit = as.character(joined[[unit_col]])[any_changed], group = grp(joined)[any_changed],
			           status = rep("changed", sum(any_changed)), rel = rel[any_changed], stringsAsFactors = FALSE),
			data.frame(unit = as.character(added[[unit_col]]), group = grp(added),
			           status = rep("added", nrow(added)), rel = rep(NA_real_, nrow(added)), stringsAsFactors = FALSE),
			data.frame(unit = as.character(removed[[unit_col]]), group = grp(removed),
			           status = rep("removed", nrow(removed)), rel = rep(NA_real_, nrow(removed)), stringsAsFactors = FALSE))
		status_order <- c("changed", "added", "removed")
		summarise <- function(keys) {
			if (!nrow(rows)) return(data.frame())
			parts <- split(rows, rows[keys], drop = TRUE, sep = "\r")
			out <- do.call(rbind, lapply(parts, function(p) {
				data.frame(p[1, keys, drop = FALSE], rows = nrow(p), median_rel = med(p$rel), max_rel = top(p$rel),
				           stringsAsFactors = FALSE)
			}))
			rownames(out) <- NULL
			out
		}
		cells <- summarise(c("unit", "status", "group"))
		by_unit <- summarise(c("unit", "status"))
		ref_units <- table(as.character(reference[[unit_col]]))
		cur_units <- table(as.character(current[[unit_col]]))
		all_units <- sort(unique(c(names(ref_units), names(cur_units))), method = "radix")
		n_of <- function(tb, u) { x <- as.numeric(tb[u]); x[is.na(x)] <- 0; x }
		n_status <- function(s) {
			tb <- table(rows$unit[rows$status == s])
			n_of(tb, all_units)
		}
		units <- data.frame(unit = all_units,
		                    level = if (is.null(base_units)) level_names[1]
		                            else ifelse(all_units %in% base_units, level_names[1], level_names[2]),
		                    reference_rows = n_of(ref_units, all_units), current_rows = n_of(cur_units, all_units),
		                    changed = n_status("changed"), added = n_status("added"), removed = n_status("removed"),
		                    stringsAsFactors = FALSE)
		units$same <- units$reference_rows - units$removed - units$changed
		level_of <- stats::setNames(units$level, units$unit)
		lv <- if (is.null(base_units)) level_names[1] else level_names
		levels_tbl <- do.call(rbind, lapply(lv, function(l) {
			u <- units[units$level == l, , drop = FALSE]
			data.frame(level = l, units_reference = sum(u$reference_rows > 0), units_current = sum(u$current_rows > 0),
			           same = sum(u$same), changed = sum(u$changed), added = sum(u$added), removed = sum(u$removed),
			           stringsAsFactors = FALSE)
		}))
		if (length(lv) > 1) {
			text <- c(text, "", "## Levels", "",
			          "| Level | Units in the reference | Units in the current data | Same | Changed | Added | Removed |",
			          "|---|---:|---:|---:|---:|---:|---:|",
			          sprintf("| %s | %s | %s | %s | %s | %s | %s |", esc(levels_tbl$level), big(levels_tbl$units_reference),
			                  big(levels_tbl$units_current), big(levels_tbl$same), big(levels_tbl$changed),
			                  big(levels_tbl$added), big(levels_tbl$removed)))
		}
		name_list <- function(x) {
			if (length(x) > 50) paste0(paste(esc(x[1:50]), collapse = ", "), sprintf(", and %s more", big(length(x) - 50)))
			else paste(esc(x), collapse = ", ")
		}
		table_of <- function(tb, with_group) {
			if (!nrow(tb)) return(character(0))
			tb <- tb[ord(tb$unit, match(tb$status, status_order), if (with_group) tb$group else rep("", nrow(tb))), , drop = FALSE]
			shown <- utils::head(tb, max_lines)
			head_line <- if (with_group) sprintf("| %s | Status | %s | Rows | Median change | Largest change |", esc(unit_col), esc(group_col))
			             else sprintf("| %s | Status | Rows | Median change | Largest change |", esc(unit_col))
			rule <- if (with_group) "|---|---|---|---:|---:|---:|" else "|---|---|---:|---:|---:|"
			body <- if (with_group) sprintf("| %s | %s | %s | %s | %s | %s |", esc(shown$unit), shown$status, esc(shown$group),
			                                big(shown$rows), pct(shown$median_rel, shown$status), pct(shown$max_rel, shown$status))
			        else sprintf("| %s | %s | %s | %s | %s |", esc(shown$unit), shown$status, big(shown$rows),
			                     pct(shown$median_rel, shown$status), pct(shown$max_rel, shown$status))
			c(head_line, rule, body,
			  if (nrow(tb) > max_lines) c("", sprintf("The first %s of %s lines.", big(max_lines), big(nrow(tb)))))
		}
		for (l in lv) {
			u <- units[units$level == l, , drop = FALSE]
			differs <- u$unit[u$changed + u$added + u$removed > 0]
			text <- c(text, "", sprintf("## %s that differ", cap1(l)), "")
			if (!length(differs)) {
				text <- c(text, sprintf("No row of the %s differs (%s units).", esc(l), big(nrow(u))))
				next
			}
			text <- c(text, sprintf("Units with a row that differs: %s of %s.", big(length(differs)), big(nrow(u))))
			only_cur <- u$unit[u$reference_rows == 0]; only_ref <- u$unit[u$current_rows == 0]
			if (length(only_cur)) text <- c(text, "", sprintf("Only in the current data (%s): %s.", big(length(only_cur)), name_list(only_cur)))
			if (length(only_ref)) text <- c(text, "", sprintf("Only in the reference (%s): %s.", big(length(only_ref)), name_list(only_ref)))
			if (!is.null(measured)) text <- c(text, "", sprintf("The changes are those of %s, relative to the reference value.", code(measured)))
			text <- c(text, "", table_of(by_unit[level_of[by_unit$unit] == l, , drop = FALSE], FALSE))
			if (!is.null(group_col)) {
				text <- c(text, "", sprintf("### %s that differ, by %s", cap1(l), code(group_col)), "",
				          table_of(cells[level_of[cells$unit] == l, , drop = FALSE], TRUE))
			}
		}
		if (nrow(cells)) {
			cells$level <- unname(level_of[cells$unit])
			cells <- cells[ord(cells$unit, match(cells$status, status_order), cells$group),
			               c("level", "unit", "status", "group", "rows", "median_rel", "max_rel"), drop = FALSE]
			rownames(cells) <- NULL
		} else {
			cells <- data.frame(level = character(0), unit = character(0), status = character(0),
			                    group = character(0), rows = numeric(0), median_rel = numeric(0),
			                    max_rel = numeric(0), stringsAsFactors = FALSE)
		}
	}
	list(counts = counts, columns = columns, bands = bands, levels = levels_tbl, units = units,
	     cells = cells, text = text)
}

# ============================================================================
# dw_merge -- Stata-style merge with cardinality assert
# ============================================================================

#' Stata-style merge with cardinality assertion
#'
#' Thin wrapper around `dplyr::left_join` that warns when the actual
#' cardinality of `by` on the left or right side disagrees with the
#' declared `how`. Inspired by Stata's `merge m:1 / 1:1 / 1:m / m:m`.
#'
#' @param x Left-hand data frame.
#' @param using Right-hand data frame, OR a character path passed through
#' [dw_use()].
#' @param by Character vector of join keys.
#' @param how Character. One of `"m:1"`, `"1:1"`, `"1:m"`, `"m:m"`.
#' Default `"m:1"`.
#' @param ... Passed to `dplyr::left_join`. Name them in full: only `x`,
#' `using` and `by` are read by position, and an argument with no name after
#' them stops.
#'
#' @return The joined data frame. A column in both sides that is not a key
#' comes back twice, with the suffixes `_x` (from `x`) and `_y` (from
#' `using`), as in Python and Stata; before v0.21.0 they were dplyr's `.x`
#' and `.y`. Pass `suffix` to choose others.
#'
#' @seealso [dw_use()] (used to materialise `using` when a path is
#' supplied); [dw_compare()] for a row-level diff.
#' @family io
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @examples
#' obs <- data.frame(REF_AREA    = c("AAA", "AAA", "BBB"),
#'                   TIME_PERIOD = c(2020, 2021, 2020),
#'                   OBS_VALUE   = c(1, 2, 3))
#' regions <- data.frame(REF_AREA = c("AAA", "BBB"),
#'                       region   = c("North", "South"))
#'
#' # Many observations per country, one region per country
#' dw_merge(obs, regions, by = "REF_AREA", how = "m:1")
#' @export
dw_merge <- function(x, using, by, ..., how = c("m:1", "1:1", "1:m", "m:m"), verbose = NULL, debug = NULL) {
	.dw_dots_named("dw_merge", substitute(list(...)), 'how = "m:1"')
	how <- match.arg(how)
	.require("dplyr")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	y <- if (is.character(using) && length(using) == 1) dw_use(using, verbose = v, debug = d) else using
	.dw_msg("dw_merge", "merge ", how, " on [", paste(by, collapse = ","), "]", v = v)
	x_dup <- anyDuplicated(x[, by, drop = FALSE]) > 0
	y_dup <- anyDuplicated(y[, by, drop = FALSE]) > 0
	expected_x_dup <- how %in% c("m:1", "m:m")
	expected_y_dup <- how %in% c("1:m", "m:m")
	if (x_dup != expected_x_dup) {
		.dw_warn("MERGE_HOW_DIFFERS", "dw_merge",
			message = sprintf("left-side duplicates on `by` (%s) do not match how='%s': the left side has %s.",
				paste(by, collapse = ","), how, if (x_dup) "repeated keys" else "no repeated keys"),
			why = if (x_dup) "a key that is repeated where one row is expected multiplies the rows of the result."
				else "the merge is not of the kind `how` names; the result is right, the description is not.",
			fix = 'check that `by` names every key column; or pass the `how` that describes the data.')
	}
	if (y_dup != expected_y_dup) {
		.dw_warn("MERGE_HOW_DIFFERS", "dw_merge",
			message = sprintf("right-side duplicates on `by` (%s) do not match how='%s': the right side has %s.",
				paste(by, collapse = ","), how, if (y_dup) "repeated keys" else "no repeated keys"),
			why = if (y_dup) "a key that is repeated where one row is expected multiplies the rows of the result."
				else "the merge is not of the kind `how` names; the result is right, the description is not.",
			fix = 'check that `by` names every key column; or pass the `how` that describes the data.')
	}
	out <- if ("suffix" %in% names(substitute(list(...)))) dplyr::left_join(x, y, by = by, ...)
	       else dplyr::left_join(x, y, by = by, suffix = c("_x", "_y"), ...)
	.dw_msg("dw_merge", "result ", nrow(out), " x ", ncol(out), v = v)
	.dw_dbg("dw_merge", "x rows=", nrow(x), " y rows=", nrow(y), d = d)
	out
}

# ============================================================================
# Example usage
# ============================================================================
#
# source("00_functions/dw_io.R") # auto-sourced by profile
#
# # WRITE -- path resolution honours session mode (producer, reviewer or publisher)
# dw_save(edu_sdg_uis,
# name = "dw_ed_edu.csv", sector = "ed", kind = "wrk",
# isid = c("DATAFLOW","REF_AREA","INDICATOR","SEX",
# "WEALTH_QUINTILE","RESIDENCE","TIME_PERIOD"),
# metadata = list(
# title = "Education indicators -- UNICEF DW format",
# producer = "01_dw_prep/012_codes/ed/02_aggregate_uis_sdg.R",
# sources = c("UIS bulk SDG_092025", "WPP 2024"),
# contact = "@karavan88",
# vintage = "2026-05"
# ))
# # In producer session: writes to Teams + carbon copy to Z: + provenance sidecar.
# # In reviewer session: writes to sandbox + provenance sidecar (no Z: mirror;
# # sandbox is not under canonical).
#
# # READ -- automatic Z: integrity check on canonical reads
# warehouse <- dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")
# # If Teams vs Z: differ, a warning is emitted; the read still completes.
#
# # Database-Manager bootstrap in reviewer session (rare; explicit):
# dw_save(pop_school_age,
# name = "pop_school_age.csv", sector = "ed", kind = "raw",
# allow_canonical_write = TRUE) # bypasses reviewer-mode guard
#
# # Compare
# report <- dw_compare(
# current = dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk"),
# reference = dw_use(path = file.path(teamsWrkDataCanonical, "ed/dw_ed_edu.csv")),
# by = c("DATAFLOW","REF_AREA","INDICATOR","SEX","WEALTH_QUINTILE","TIME_PERIOD"),
# value_cols = c("OBS_VALUE", "DATA_SOURCE"),
# numeric_value_cols = "OBS_VALUE",
# tol = 1e-5
# )

# ============================================================================
# Collaboration model (cso_project.yml) -- read side + dw_save() guards
# ============================================================================
#
# Session MODES stay per person: `dw_mode` (producer | reviewer | publisher) comes from
# each user's ~/.config/user_config.yml. How many people may PRODUCE is a
# property of the PROJECT, committed in the repository as `cso_project.yml`:
#
#   schema: cso_project/1
#   collaboration: single-producer | multi-producer
#   collaboration_since: 2026-11-20
#   members:            # optional, informational
#     - jdoe
#
# An absent file means `single-producer`: the toolkit behaves exactly as it
# did before the file existed. In a `multi-producer` project, dw_save()
# guards an existing output against out-of-band changes and concurrent
# writes, and records the lineage (previous sha256 / user / time, git
# branch and commit) in the provenance sidecar.
#
# Session state (globals, like dw_mode):
#   dw_collaboration_model  "single-producer" | "multi-producer"
#   dw_project_file         path of the cso_project.yml in force, or NA
#   dw_session_start        ISO-8601 UTC time the session state was set up
#
# The model is cached as `dw_collaboration_model`, not `dw_collaboration`:
# vendored consumers source() this file into the global environment, where
# a global named `dw_collaboration` would overwrite the getter function.
#
# The setter, dw_set_collaboration(), lives in dw_project.R. Python sibling:
# python/src/dw_project.py. Stata: dw_collaboration.ado, dw_save.ado (#168).

.DW_COLLAB_MODELS <- c("single-producer", "multi-producer")
.DW_PROJECT_FILE <- "cso_project.yml"
.DW_PROJECT_SCHEMA <- "cso_project/1"

#' A time as every record writes it since v0.21.0 (#614): `YYYY-MM-DDTHH:MM:SSZ`
#' @keywords internal
#' @noRd
.dw_iso <- function(t) format(t, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

#' The current time, as a record writes it
#' @keywords internal
#' @noRd
.dw_now_iso <- function() .dw_iso(Sys.time())

#' Parse a record's time; `NA` when it does not parse
#'
#' `YYYY-MM-DDTHH:MM:SS` followed by `Z`, or by the offset records had before
#' v0.21.0 (`+0000`, or a local one).
#' @keywords internal
#' @noRd
.dw_parse_iso <- function(x) {
	if (is.null(x) || length(x) != 1 || is.na(x) || !is.character(x) || !nzchar(x)) {
		return(as.POSIXct(NA))
	}
	as.POSIXct(sub("Z$", "+0000", x), format = "%Y-%m-%dT%H:%M:%S%z", tz = "UTC")
}

#' The login name: the key of a user's block in `user_config.yml`
#'
#' `USERNAME` (Windows), then `LOGNAME`, `USER`, `LNAME` (macOS, Linux), then
#' the operating system's user: the order of Python's
#' `os.environ.get("USERNAME") or getpass.getuser()`, so R and Python find
#' the same name on every platform (#178); the generated profiles and Stata
#' follow the same order (step 4, decision 3). `""` only when nothing is set.
#' @keywords internal
#' @noRd
.dw_login <- function() {
	for (var in c("USERNAME", "LOGNAME", "USER", "LNAME")) {
		u <- Sys.getenv(var, unset = "")
		if (nzchar(u)) return(u)
	}
	u <- tryCatch(Sys.info()[["user"]], error = function(e) "")
	if (is.character(u) && length(u) == 1 && !is.na(u) && nzchar(u) && u != "unknown") u else ""
}

#' The identity a user chose to have recorded (#261), or `""`
#'
#' The environment variable `CSO_USER_ID`, trimmed. The generated profile
#' sets it from `dw_user_id` in the user's block of `user_config.yml`.
#' @keywords internal
#' @noRd
.dw_identity <- function() trimws(Sys.getenv("CSO_USER_ID", unset = ""))

#' The name recorded in every file the toolkit writes
#'
#' The identity when one is set, else the login. Sidecars, the
#' multi-producer guards, the pull record, publish payloads, report
#' preambles and generated headers all use it. What selects a user's block
#' or builds a path uses the login (`.dw_login()`).
#' @keywords internal
#' @noRd
.dw_current_user <- function() {
	id <- .dw_identity()
	if (nzchar(id)) id else .dw_login()
}

#' The name the toolkit records for you
#'
#' The toolkit writes a name into the files it makes: the provenance record
#' of each output, the record of a download, the records of a run, the
#' toolkit manifest, reports and generated scripts. That name is your login
#' unless you choose another one.
#'
#' To choose one, add `dw_user_id` to your block of
#' `~/.config/user_config.yml`; the project profile copies it into the
#' environment variable `CSO_USER_ID`. Or set `CSO_USER_ID` yourself, which
#' wins. Spaces around the value are dropped, and an empty value counts as
#' not set. Your login still selects your block in `user_config.yml` and
#' builds the paths.
#'
#' Use this function in a script that writes its own records, so that they
#' carry the same name.
#'
#' In a multi-producer project the guards of [dw_save()] compare this name.
#' After you set or change it, the first save over a file of yours may stop,
#' because the record holds your former name: check that the file is yours
#' and save once with `takeover = TRUE`.
#'
#' @return Character scalar; `""` when neither an identity nor a login can
#'   be found.
#' @examples
#' old <- Sys.getenv("CSO_USER_ID", unset = NA)
#' Sys.setenv(CSO_USER_ID = "Data team")
#' dw_current_user()
#' if (is.na(old)) Sys.unsetenv("CSO_USER_ID") else Sys.setenv(CSO_USER_ID = old)
#' @seealso [dw_save()], [dw_profile_create()]
#' @family io
#' @export
dw_current_user <- function() .dw_current_user()

#' What wrote a file: the language, its version and the toolkit's (#600)
#'
#' The `written_with` field of every sidecar.
#' @keywords internal
#' @noRd
.dw_written_with <- function() {
	list(language = "R",
	     version = paste(R.version$major, R.version$minor, sep = "."),
	     toolkit = dw_toolkit_version(debug = FALSE))
}

#' The header of a Markdown report: who produced the data, who reviewed it (#615)
#'
#' The producer comes from the record of the file the report is about, the
#' reviewer from the session. The lines go in a quote below the title, so
#' that they stay apart from the list that may follow, and so that a check
#' can take them out: the rest of the report is the same for the same data.
#' @param path The file, or `NULL` when it is not known.
#' @return Character vector, one element for each line.
#' @keywords internal
#' @noRd
.dw_report_header <- function(path = NULL) {
	rec <- if (!is.null(path)) .dw_read_record(path)
	if (!is.list(rec)) rec <- list()
	with <- if (is.list(rec$written_with)) rec$written_with else list()
	at <- .dw_str1(rec$written_at)
	t <- .dw_parse_iso(at)
	lang <- c(.dw_str1(with$language), .dw_str1(with$version))
	kit <- .dw_str1(with$toolkit)
	who <- c(.dw_str1(rec$user), if (is.na(t)) at else .dw_iso(t),
	         if (is.na(lang[1])) NA_character_ else paste(lang[!is.na(lang)], collapse = " "),
	         if (is.na(kit)) NA_character_ else paste("cso-toolkit", kit))
	who <- who[!is.na(who)]
	produced <- if (length(who)) paste(who, collapse = ", ") else "not recorded"
	sha <- .dw_str1(rec$sha256)
	if (length(who) && !is.na(sha)) {
		now <- tryCatch(.dw_sha256_file(path), error = function(e) NA_character_)
		if (!is.na(now) && !identical(tolower(now), tolower(sha))) {
			produced <- paste(produced, "(the file has changed since this record)")
		}
	}
	mode <- .dw_str1(.try_get("dw_mode"))
	c(paste("> - **Produced by:**", produced),
	  if (identical(mode, "reviewer")) paste0("> - **Reviewed by:** ", .dw_current_user(), ", ", .dw_now_iso()),
	  if (identical(mode, "publisher")) paste0("> - **Checked by:** ", .dw_current_user(), ", ", .dw_now_iso()),
	  paste("> - **Mode:**", if (is.na(mode)) "not set" else mode))
}

# ============================================================================
# The network gate (#607)
# ============================================================================

#' The session's mode: `"producer"`, `"reviewer"`, `"publisher"`, or `NA`
#'
#' Every function that asks for the mode asks here, so that a mode that is
#' none of the three stops, and is not taken for one that is allowed more
#' (#604). `NA` is a session that sets no mode.
#' @param fn Character. The calling function, for the message.
#' @keywords internal
#' @noRd
.dw_mode <- function(fn) {
	mode <- .dw_str1(.try_get("dw_mode"))
	if (is.na(mode) || mode %in% c("producer", "reviewer", "publisher")) return(mode)
	stop(sprintf(
		"[cso_toolkit.%s] Unknown dw_mode \"%s\".\n  Why: the mode decides what a session may read and write, so another word is not guessed at.\n  Fix: set dw_mode to producer, reviewer or publisher.",
		fn, mode), call. = FALSE)
}

#' Whether this session reads the deposit first and never the network
#' @keywords internal
#' @noRd
.dw_reads_deposit <- function(fn) .dw_mode(fn) %in% c("reviewer", "publisher")

#' Stop in a publisher's session (#604)
#'
#' A publisher checks what was deposited and writes the record of the
#' publication, nothing else.
#' @param fn Character. The calling function.
#' @param what Character. What the function does, as in "saves no data".
#' @keywords internal
#' @noRd
.dw_not_publisher <- function(fn, what) {
	if (!identical(.dw_mode(fn), "publisher")) return(invisible(NULL))
	.dw_stop("WRITE_NOT_ALLOWED", sprintf(
		"[cso_toolkit.%s] A publisher session %s.\n  Why: publishing checks what the producer deposited and a reviewer confirmed; the one thing it writes is the record of the publication (dw_publish()).\n  Fix: run this in a producer or a reviewer session (set dw_mode).",
		fn, what))
}

#' Why this session may not call an API, or `NULL` when it may
#'
#' A live call needs both: `dw_mode` is `producer`, and `dw_apis_allowed` is
#' `TRUE` (#607). The flag alone let a reviewer's session reach the network.
#' [dw_api_fetch()] and [dw_require_no_api()] ask here.
#' @keywords internal
#' @noRd
.dw_live_refusal <- function() {
	mode <- .dw_mode("dw_api")
	if (identical(mode, "reviewer")) return("Reviewer mode")
	if (identical(mode, "publisher")) return("Publisher mode")
	if (is.na(mode)) return("A session without dw_mode")
	if (!isTRUE(.try_get("dw_apis_allowed"))) return("A session where dw_apis_allowed is not TRUE")
	NULL
}

# -----------------------------------------------------------------------------
# What an overwrite of an input replaces is kept (#601)
# -----------------------------------------------------------------------------
# For dw_api_fetch() and dw_download_raw(): an input brought in from outside is
# never lost when a newer one replaces it.

# The folder beside a frozen copy or a download that holds the ones it
# replaced. The toolkit never deletes from it.
.DW_KEPT_DIR <- "_superseded"
.DW_KEPT_RE <- "^(.+)__([0-9]{8}T[0-9]{6}Z)__([0-9a-f]{8})\\.([A-Za-z0-9]+)$"

#' The record beside a file, or `NULL`
#'
#' A record that [dw_use()] made says nothing of who saved the file, so it is
#' none for every caller but the read itself (`made_by_read = TRUE`).
#' @keywords internal
#' @noRd
.dw_read_record <- function(path, made_by_read = FALSE) {
	f <- paste0(path, ".provenance.json")
	rec <- if (file.exists(f)) tryCatch(jsonlite::read_json(f), error = function(e) NULL)
	if (!is.list(rec) || !length(rec) || (!made_by_read && .dw_made_by_read(rec))) NULL else rec
}

#' Whether a record was made by a read
#' @param x A parsed record, or the path of one.
#' @keywords internal
#' @noRd
.dw_made_by_read <- function(x) {
	if (is.character(x)) x <- if (file.exists(x)) tryCatch(jsonlite::read_json(x), error = function(e) NULL)
	is.list(x) && identical(.dw_str1(x$record_origin), "read")
}

#' When the copy of a record was fetched
#' @keywords internal
#' @noRd
.dw_record_time <- function(rec) {
	at <- if (is.list(rec$metadata)) .dw_str1(rec$metadata$fetched_at) else NA_character_
	if (is.na(at)) .dw_str1(rec$written_at) else at
}

#' The fetch time as `20261229T053100Z`
#'
#' From the record, and without one, from the time of the file.
#' @keywords internal
#' @noRd
.dw_fetch_stamp <- function(rec, path) {
	at <- .dw_record_time(rec)
	digits <- if (is.na(at)) "" else gsub("[^0-9]", "", at)
	if (nchar(digits) < 14L) digits <- format(file.mtime(path), "%Y%m%d%H%M%S", tz = "UTC")
	paste0(substr(digits, 1L, 8L), "T", substr(digits, 9L, 14L), "Z")
}

.dw_keep_failed <- function(path, why) {
	stop(sprintf(
		"[cso_toolkit.dw_api_fetch] The copy that overwrite would replace could not be kept: %s\n  Underlying error: %s\n  Why: an overwrite never drops the data a result was made from, so nothing was replaced.\n  Fix: check that you can write to the %s folder beside it, and run the call again.",
		path, why, .DW_KEPT_DIR), call. = FALSE)
}

#' Make the folder of the kept copies, before the API is called
#' @param fail Called with the path and the reason when it cannot be done.
#' @keywords internal
#' @noRd
.dw_keep_folder <- function(path, fail = .dw_keep_failed) {
	dir <- file.path(dirname(path), .DW_KEPT_DIR)
	if (!dir.exists(dir) && !suppressWarnings(dir.create(dir))) fail(path, paste("cannot create", dir))
}

.dw_copy_file <- function(from, to) file.copy(from, to, overwrite = TRUE, copy.date = TRUE)

#' The end of a download's name: `csv.gz` for `population.csv.gz`
#' @keywords internal
#' @noRd
.dw_download_ext <- function(name) {
	at <- regexpr("(\\.[A-Za-z][A-Za-z0-9]{0,4})?\\.[Gg][Zz]$", name)
	if (at > 1L) substring(name, at + 1L) else tools::file_ext(name)
}

#' Copy a frozen copy or a download, and its record, to `_superseded/`
#'
#' A copy, not a move: until the new file takes its place, the current one is
#' where it was. The name carries the fetch time and the start of the SHA-256,
#' so keeping the same copy twice changes nothing.
#' @param ext The end of the file's name, which stays at the end.
#' @param fail Called with the path and the reason when it cannot be done.
#' @keywords internal
#' @noRd
.dw_keep_copy <- function(path, ext = tools::file_ext(path), fail = .dw_keep_failed) {
	rec <- .dw_read_record(path)
	sha <- tolower(.dw_sha256_file(path))
	# The file's own name: a key with a slash in it is a folder and a name.
	stem <- substr(basename(path), 1L, nchar(basename(path)) - nchar(ext) - 1L)
	name <- sprintf("%s__%s__%s.%s", stem, .dw_fetch_stamp(rec, path), substr(sha, 1L, 8L), ext)
	dest <- file.path(dirname(path), .DW_KEPT_DIR, name)
	made <- !(file.exists(dest) && identical(tolower(.dw_sha256_file(dest)), sha))
	for (end in c(".provenance.json", "")) {
		from <- paste0(path, end)
		to <- paste0(dest, end)
		if (!file.exists(from) || (file.exists(to) && !made)) next
		tmp <- paste0(to, ".tmp")
		ok <- suppressWarnings(.dw_copy_file(from, tmp) && file.rename(tmp, to))
		if (!isTRUE(ok)) fail(path, paste("cannot write", to))
	}
	if (!identical(tolower(.dw_sha256_file(dest)), sha)) fail(path, paste(dest, "is not the same as the original"))
	list(path = path, kept = dest, made = made, sha256 = sha,
	     user = .dw_str1(rec$user), fetched_at = .dw_record_time(rec))
}

# ============================================================================
# Warnings a program can read (#602)
# ============================================================================

# Every code, with its level in a producer's and in a reviewer's session, and
# whether the finding is about a file. The list, with the meaning of each code,
# is conformance/warning_codes.json; Python and Stata have the same table, and
# conformance/tests/test_warning_codes.py compares the four.
.dw_warning_codes <- list(
	AGGREGATE_NO_COUNTRY_COLUMN = list(producer = "warning", reviewer = "warning", file = FALSE),
	AGGREGATE_ROWS_DROPPED      = list(producer = "warning", reviewer = "warning", file = FALSE),
	ARGUMENT_RENAMED            = list(producer = "stop",    reviewer = "stop",    file = FALSE),
	COMPARE_CURRENT_EMPTY       = list(producer = "warning", reviewer = "warning", file = FALSE),
	COMPARE_LOG_DIFFERS         = list(producer = "warning", reviewer = "warning", file = FALSE),
	COMPARE_REFERENCE_EMPTY     = list(producer = "warning", reviewer = "warning", file = FALSE),
	COPY_DAMAGED                = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	DOWNLOAD_COPY_FAILED        = list(producer = "warning", reviewer = "warning", file = TRUE),
	DOWNLOAD_NO_MANIFEST        = list(producer = "warning", reviewer = "warning", file = FALSE),
	DOWNLOAD_RECORD_NOT_COPIED  = list(producer = "warning", reviewer = "warning", file = FALSE),
	DOWNLOAD_REPLACED           = list(producer = "note",    reviewer = "note",    file = TRUE),
	DRIVE_NOT_MAPPED            = list(producer = "warning", reviewer = "warning", file = FALSE),
	FETCH_COPY_CHANGED          = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	FETCH_COPY_NOT_CHECKED      = list(producer = "warning", reviewer = "warning", file = TRUE),
	FETCH_DATES_MIXED           = list(producer = "warning", reviewer = "note",    file = FALSE),
	FETCH_METADATA_RESERVED     = list(producer = "warning", reviewer = "warning", file = FALSE),
	FETCH_METADATA_UNNAMED      = list(producer = "warning", reviewer = "warning", file = FALSE),
	FETCH_NEW                   = list(producer = "note",    reviewer = "warning", file = TRUE),
	FETCH_NOT_DEPOSITED         = list(producer = "warning", reviewer = "warning", file = TRUE),
	FETCH_NOT_UTF8              = list(producer = "warning", reviewer = "warning", file = FALSE),
	FETCH_NO_RECORD             = list(producer = "warning", reviewer = "warning", file = TRUE),
	FETCH_OLD                   = list(producer = "warning", reviewer = "note",    file = TRUE),
	FETCH_OLD_FORMAT            = list(producer = "note",    reviewer = "warning", file = TRUE),
	FETCH_REPLACED              = list(producer = "note",    reviewer = "note",    file = TRUE),
	FETCH_REQUEST_DIFFERS       = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	FETCH_REQUEST_NOT_COMPARED  = list(producer = "note",    reviewer = "warning", file = TRUE),
	FETCH_VERSION_IGNORED       = list(producer = "warning", reviewer = "warning", file = FALSE),
	FILE_DIFFERS                = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	FILE_EXISTS                 = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	FILE_NOT_FOUND              = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	FORMAT_NOT_SUPPORTED        = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	GROUP_COUNTRY_OUTSIDE       = list(producer = "warning", reviewer = "warning", file = FALSE),
	GROUP_SEVERAL_NAMES         = list(producer = "warning", reviewer = "warning", file = FALSE),
	KEYS_NOT_UNIQUE             = list(producer = "stop",    reviewer = "stop",    file = FALSE),
	MANIFEST_NOT_COMMITTED      = list(producer = "stop",    reviewer = "stop",    file = FALSE),
	MANIFEST_NOT_FINISHED       = list(producer = "warning", reviewer = "warning", file = TRUE),
	MERGE_HOW_DIFFERS           = list(producer = "warning", reviewer = "warning", file = FALSE),
	NESTWEIGHT_MISSING_STRATUM  = list(producer = "warning", reviewer = "warning", file = FALSE),
	NETWORK_NOT_ALLOWED         = list(producer = "stop",    reviewer = "stop",    file = FALSE),
	PLACES_DIFFER               = list(producer = "warning", reviewer = "warning", file = TRUE),
	PLACES_NO_RECORD            = list(producer = "note",    reviewer = "note",    file = TRUE),
	POP_AGES_DIFFER             = list(producer = "warning", reviewer = "warning", file = FALSE),
	POP_OPTIONS                 = list(producer = "note",    reviewer = "note",    file = FALSE),
	POP_SCENARIOS_DIFFER          = list(producer = "warning", reviewer = "warning", file = FALSE),
	POP_SOURCE_DEFAULT          = list(producer = "warning", reviewer = "warning", file = FALSE),
	PROJECT_RECORD_NOT_UPDATED  = list(producer = "warning", reviewer = "warning", file = TRUE),
	PROVENANCE_OUTPUT_CHANGED   = list(producer = "warning", reviewer = "warning", file = FALSE),
	PUBLISH_COPIES_DIFFER       = list(producer = "warning", reviewer = "stop",    file = TRUE),
	PUBLISH_FILE_MISSING        = list(producer = "warning", reviewer = "stop",    file = TRUE),
	PUBLISH_MANIFEST_DIFFERS    = list(producer = "warning", reviewer = "stop",    file = TRUE),
	PUBLISH_MANIFEST_MISSING    = list(producer = "warning", reviewer = "stop",    file = TRUE),
	PUBLISH_NOT_CHECKED         = list(producer = "warning", reviewer = "stop",    file = TRUE),
	PUBLISH_RECORD_DIFFERS      = list(producer = "warning", reviewer = "stop",    file = TRUE),
	PUBLISH_RECORD_MISSING      = list(producer = "warning", reviewer = "stop",    file = TRUE),
	RECORD_NOT_READABLE         = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	REGISTER_FINDINGS           = list(producer = "warning", reviewer = "warning", file = FALSE),
	REPORT_COLUMN_NOT_FOUND     = list(producer = "warning", reviewer = "warning", file = FALSE),
	REPORT_NOT_WRITTEN          = list(producer = "warning", reviewer = "warning", file = TRUE),
	REVIEW_CHECK_FAILED         = list(producer = "warning", reviewer = "warning", file = TRUE),
	REVIEW_MANIFEST_DIFFERS     = list(producer = "warning", reviewer = "warning", file = TRUE),
	REVIEW_NO_FOLDER            = list(producer = "warning", reviewer = "warning", file = FALSE),
	REVIEW_Z_DIFFERS            = list(producer = "warning", reviewer = "warning", file = TRUE),
	REVIEW_Z_FILLED             = list(producer = "warning", reviewer = "warning", file = TRUE),
	REVIEW_Z_NOT_FILLED         = list(producer = "warning", reviewer = "warning", file = TRUE),
	REVIEW_Z_NOT_REPLACED       = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	REVIEW_Z_NO_DATE            = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	REVIEW_Z_REPLACED           = list(producer = "note",    reviewer = "note",    file = TRUE),
	RUN_OUTPUT_EMPTY            = list(producer = "warning", reviewer = "warning", file = FALSE),
	RUN_RECORD_INCOMPLETE       = list(producer = "warning", reviewer = "warning", file = FALSE),
	SAVE_ARGUMENT_IGNORED       = list(producer = "warning", reviewer = "warning", file = FALSE),
	SAVE_COPY_FAILED            = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	SAVE_FILE_IN_GIT            = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	SAVE_MIRROR_FAILED          = list(producer = "warning", reviewer = "warning", file = TRUE),
	SAVE_NO_Z_COPY              = list(producer = "warning", reviewer = "warning", file = TRUE),
	SAVE_PLACE_NOT_REACHED      = list(producer = "stop",    reviewer = "stop",    file = TRUE),
	SAVE_RECORD_INCOMPLETE      = list(producer = "warning", reviewer = "warning", file = TRUE),
	SOURCE_NO_ANSWER            = list(producer = "stop",    reviewer = "stop",    file = FALSE),
	SOURCE_REFUSED              = list(producer = "stop",    reviewer = "stop",    file = FALSE),
	STAGE_SOURCE_CHANGED        = list(producer = "warning", reviewer = "warning", file = TRUE),
	SYNC_BEHIND_TARGET          = list(producer = "warning", reviewer = "warning", file = FALSE),
	SYNC_FILES_REMOVED          = list(producer = "warning", reviewer = "warning", file = FALSE),
	SYNC_NAMES_REMOVED          = list(producer = "warning", reviewer = "warning", file = FALSE),
	SYNC_NEWER_RELEASE          = list(producer = "note",    reviewer = "note",    file = FALSE),
	SYNC_NO_YAML                = list(producer = "warning", reviewer = "warning", file = FALSE),
	SYNC_PINS_DIFFER            = list(producer = "warning", reviewer = "warning", file = FALSE),
	SYNC_TAG_MOVED              = list(producer = "warning", reviewer = "warning", file = FALSE),
	UNZIP_FILES_OLD             = list(producer = "warning", reviewer = "warning", file = FALSE),
	USE_CELLS_AS_MISSING        = list(producer = "warning", reviewer = "warning", file = TRUE),
	USE_COLS_NOT_MATCHED        = list(producer = "warning", reviewer = "warning", file = TRUE),
	USE_COPIES_DIFFER           = list(producer = "warning", reviewer = "warning", file = TRUE),
	USE_COPY_UPDATED            = list(producer = "note",    reviewer = "note",    file = TRUE),
	USE_FILE_CHANGED            = list(producer = "warning", reviewer = "warning", file = TRUE),
	USE_FROZEN_ROOT_NOT_SET     = list(producer = "warning", reviewer = "warning", file = FALSE),
	USE_LOCAL_CHANGED           = list(producer = "warning", reviewer = "warning", file = TRUE),
	USE_LOCAL_COPY              = list(producer = "warning", reviewer = "warning", file = TRUE),
	USE_RECORD_NOT_WRITTEN      = list(producer = "warning", reviewer = "warning", file = TRUE),
	USE_Z_COPY                  = list(producer = "warning", reviewer = "warning", file = TRUE),
	WRITE_NOT_ALLOWED           = list(producer = "stop",    reviewer = "stop",    file = FALSE)
)

.dw_warning_fields <- c("code", "level", "function", "mode", "user", "language", "toolkit_version", "at",
                        "message", "why", "fix", "path", "sha256", "fetched_at", "fetched_by", "fetched_with")

# The session's warnings. The guard keeps them when this file is sourced
# again, as a step of a run may do (see .dw_run_state in dw_log.R).
if (!exists(".dw_warn_state", inherits = FALSE)) .dw_warn_state <- new.env(parent = emptyenv())

#' What a warning says about a file: its hash, and who fetched or wrote it
#'
#' Read from the file's record. Without one, only the path and the hash; the
#' language is still known for `.rds` (R) and `.pkl` (Python).
#' @keywords internal
#' @noRd
.dw_warn_file <- function(path) {
	rec <- .dw_read_record(path)
	if (!is.list(rec)) rec <- list()
	meta <- if (is.list(rec$metadata)) rec$metadata else list()
	at <- .dw_str1(meta$fetched_at)
	# A copy converted to an open format (dw_api.R) was fetched by whoever
	# wrote the old one.
	from <- if (is.list(meta$converted_from)) .dw_str1(meta$converted_from$user) else NA_character_
	lang <- if (is.list(rec$written_with)) .dw_str1(rec$written_with$language) else NA_character_
	if (is.na(lang)) lang <- switch(tolower(tools::file_ext(path)), rds = "R", pkl = "Python", NA_character_)
	list(path = path,
	     sha256 = tryCatch(tolower(.dw_sha256_file(path)), error = function(e) NA_character_),
	     fetched_at = if (is.na(at)) .dw_str1(rec$written_at) else at,
	     fetched_by = if (is.na(from)) .dw_str1(rec$user) else from,
	     fetched_with = lang)
}

#' Run one of the toolkit's own inner calls without its warnings and messages
#'
#' What the caller is not shown is not kept either: neither [dw_warnings()] nor
#' the run's `warnings.jsonl` has it. A stop still stops, and is not kept: the
#' caller deals with it.
#' @keywords internal
#' @noRd
.dw_quiet <- function(expr) {
	was <- .dw_warn_state$quiet
	.dw_warn_state$quiet <- TRUE
	on.exit(.dw_warn_state$quiet <- was, add = TRUE)
	suppressWarnings(suppressMessages(expr))
}

#' Run an inner call whose stop `code` the caller deals with
#'
#' Such as a reference that is not there yet: that one is not kept.
#' @keywords internal
#' @noRd
.dw_expecting <- function(code, expr) {
	was <- .dw_warn_state$expected
	.dw_warn_state$expected <- c(was, code)
	on.exit(.dw_warn_state$expected <- was, add = TRUE)
	expr
}

#' A text without the credentials of the URLs in it: a record is written to a file
#' @keywords internal
#' @noRd
.dw_no_credentials <- function(s) {
	if (is.null(s)) return(s)
	s <- gsub("(://)[^/?#\\s]*@", "\\1<redacted>@", s, perl = TRUE)
	gsub(paste0("(?i)([?&](?:[^=&\\s]*(?:key|token|secret|passw|pwd|auth|signature|credential)[^=&\\s]*|sig)=)",
	            "[^&#\\s]+"), "\\1<redacted>", s, perl = TRUE)
}

#' The record of a finding: kept for [dw_warnings()] and in the run's folder
#'
#' Inside [.dw_quiet()] the record is made, not kept: the toolkit deals with
#' what its own inner calls find.
#' @return The record, a list with the fields of [dw_warnings()].
#' @keywords internal
#' @noRd
.dw_warn_keep <- function(code, level, fn, message, why, fix, path = NULL) {
	rec <- list(code = code, level = level,
	            "function" = fn, mode = .dw_str1(.try_get("dw_mode")), user = .dw_current_user(),
	            language = "R", toolkit_version = dw_toolkit_version(debug = FALSE),
	            at = .dw_now_iso(),
	            message = .dw_no_credentials(message), why = .dw_no_credentials(why), fix = .dw_no_credentials(fix))
	about <- if (is.null(path)) list() else .dw_warn_file(path)
	for (k in .dw_warning_fields[12:16]) rec[[k]] <- if (is.null(about[[k]])) NA_character_ else about[[k]]
	if (isTRUE(.dw_warn_state$quiet) || code %in% .dw_warn_state$expected) return(rec)
	.dw_warn_state$log <- c(.dw_warn_state$log, list(rec))

	run_dir <- Sys.getenv("CSO_RUN_DIR", unset = "")
	if (nzchar(run_dir) && dir.exists(run_dir)) tryCatch({
		con <- file(file.path(run_dir, "warnings.jsonl"), open = "ab")
		on.exit(close(con), add = TRUE)
		writeLines(enc2utf8(as.character(jsonlite::toJSON(rec, auto_unbox = TRUE, na = "null"))), con, sep = "\n", useBytes = TRUE)
	}, error = function(e) NULL)
	rec
}

#' Stop with an error that carries a code (#602)
#'
#' @param code A code of `conformance/warning_codes.json` whose level is stop.
#' @param text The whole message, with its `[cso_toolkit.<function>]`. The code
#'   goes after that prefix; the parts of the message go to the record.
#' @param path The file it is about, when there is one.
#' @param class Another class the error has, so that code which already
#'   catches that class still does.
#' @return Nothing: it stops, with the classes `code`, `class` and `dw_error`.
#' @keywords internal
#' @noRd
.dw_stop <- function(code, text, path = NULL, class = NULL) {
	tag <- regmatches(text, regexpr("^\\[cso_toolkit\\.[^]]+\\] ", text))
	if (is.null(.dw_warning_codes[[code]]) || !length(tag)) {
		stop(sprintf("[cso_toolkit] Not a stop with a code: %s, %s", code, substr(text, 1, 60)), call. = FALSE)
	}
	body <- substring(text, nchar(tag) + 1L)
	cut <- function(x, at) {   # what is before and after the first `at`
		m <- regexpr(at, x)
		if (m < 0) return(c(x, NA_character_))
		c(substr(x, 1L, m - 1L), substring(x, m + attr(m, "match.length")))
	}
	line <- function(x) if (is.na(x)) x else trimws(gsub("[[:space:]]+", " ", x))
	fix <- cut(body, "\n[[:space:]]*Fix:")
	why <- cut(fix[1], "\n[[:space:]]*(Why|Reason)[^:\n]*:")
	rec <- .dw_warn_keep(code, "stop", sub("^\\[cso_toolkit\\.([^]:/]+).*$", "\\1", tag),
	                     line(why[1]), line(why[2]), line(fix[2]), path)
	stop(structure(class = unique(c(code, class, "dw_error", if (is.null(class)) "simpleError", "error", "condition")),
	               list(message = paste0(tag, code, ": ", body), call = NULL, dw = rec)))
}

#' Raise a warning, or a note, that carries a code
#'
#' Shows it at once, whatever `verbose` is, keeps it for [dw_warnings()], and,
#' inside a run that keeps records, adds it to `warnings.jsonl` in the run's
#' folder. A warning is an R condition of class `dw_warning` and of the code's
#' own class; a note is a message of class `dw_note`; a stop is an error of
#' class `dw_error`. The fields are in the condition's `dw` element.
#' @param code One of `names(.dw_warning_codes)`.
#' @param fn The function that raises it.
#' @param message One sentence: what was found.
#' @param why,fix The "Why" and "Fix" lines.
#' @param path The file the finding is about, for a code about a file.
#' @return The fields, invisibly.
#' @keywords internal
#' @noRd
.dw_warn <- function(code, fn, message, why, fix, path = NULL) {
	def <- .dw_warning_codes[[code]]
	if (is.null(def)) stop(sprintf("[cso_toolkit.%s] Unknown warning code %s.", fn, code), call. = FALSE)
	mode <- .dw_str1(.try_get("dw_mode"))
	# A publisher's level is the reviewer's.
	level <- if (mode %in% c("reviewer", "publisher")) def$reviewer else def$producer
	if (isTRUE(.dw_warn_state$quiet) && level != "stop") return(invisible(NULL))   # .dw_quiet()
	rec <- .dw_warn_keep(code, level, fn, message, why, fix, path)

	known <- c(if (!is.na(rec$fetched_at)) rec$fetched_at,
	           if (!is.na(rec$fetched_by)) paste("by", rec$fetched_by),
	           if (!is.na(rec$fetched_with)) paste("with", rec$fetched_with))
	text <- paste0("[cso_toolkit.", fn, "] ", code, if (rec$level == "note") " (note)", ": ", message,
	               if (!is.na(rec$path)) paste0("\n  File: ", rec$path),
	               if (length(known)) paste0("\n  Fetched: ", paste(known, collapse = " ")),
	               "\n  Why: ", why, "\n  Fix: ", fix)
	if (rec$level == "stop") {
		stop(structure(class = c(code, "dw_error", "error", "condition"),
		               list(message = text, call = NULL, dw = rec)))
	} else if (rec$level == "note") {
		message(structure(class = c(code, "dw_note", "message", "condition"),
		                  list(message = paste0(text, "\n"), call = NULL, dw = rec)))
	} else {
		# R holds a warning back until the outermost call returns; warn = 1
		# shows it now. A session that turned warnings off, or into errors,
		# keeps its choice.
		if (getOption("warn") == 0) {
			old <- options(warn = 1)
			on.exit(options(old), add = TRUE)
		}
		warning(structure(class = c(code, "dw_warning", "warning", "condition"),
		                  list(message = text, call = NULL, dw = rec)))
	}
	invisible(rec)
}

#' Count warnings and notes by code: `"FETCH_NO_RECORD 2"`
#' @param from Count what came after this many entries of the session.
#' @keywords internal
#' @noRd
.dw_warn_counts <- function(level, from = 0L) {
	x <- .dw_warn_state$log
	x <- x[seq_along(x) > from]
	codes <- vapply(Filter(function(r) identical(r$level, level), x), `[[`, "", "code")
	n <- table(factor(codes, levels = sort(unique(codes), method = "radix")))
	stats::setNames(as.integer(n), names(n))
}

#' The warnings and notes of this session, as a table
#'
#' Some of the toolkit's warnings carry a code, so that a script, a check or a
#' language model can act on them without reading the sentence. The codes are
#' the same in R, Python and Stata. Each one is shown when it happens, whatever
#' `verbose` is, and kept; this function returns those kept.
#'
#' A finding is a warning, a note or a stop. A note is shown and kept but is
#' not a warning: a producer who fetches a new series sees `FETCH_NEW` as a
#' note. A stop is an error, of class `dw_error` and of its code's own class.
#'
#' To act on one as it happens, catch it by its code:
#' `tryCatch(dw_api_fetch(...), FETCH_NO_RECORD = function(w) w$dw$path)`.
#'
#' In a run of [dw_run()] that keeps records, the run's folder also has
#' `warnings.jsonl`, with one line of JSON for each warning or note.
#'
#' @param clear Logical. `TRUE` also forgets them, so that the next call
#'   returns only what came after.
#' @return A data frame, one row per warning or note in the order they came,
#'   with no row when there are none. Columns: `code`, `level` (`"warning"`,
#'   `"note"` or `"stop"`), `function`, `mode`, `user`, `language`, `toolkit_version`,
#'   `at` (UTC), `message`, `why`, `fix`, and, when it is about a file, `path`,
#'   `sha256`, `fetched_at`, `fetched_by` and `fetched_with` (the language);
#'   `NA` where a value is not known.
#' @examples
#' dw_warnings()
#' @seealso [dw_api_fetch()], [dw_verbosity()]
#' @family io
#' @export
dw_warnings <- function(clear = FALSE) {
	x <- .dw_warn_state$log
	out <- lapply(.dw_warning_fields, function(k) vapply(x, function(r) as.character(r[[k]]), "", USE.NAMES = FALSE))
	names(out) <- .dw_warning_fields
	if (isTRUE(clear)) .dw_warn_state$log <- NULL
	as.data.frame(out, stringsAsFactors = FALSE, optional = TRUE)
}

#' A non-empty character scalar, or NA_character_ (for sidecar fields that
#' may be missing, `{}` or null)
#' @keywords internal
#' @noRd
.dw_str1 <- function(x) {
	if (is.character(x) && length(x) == 1 && !is.na(x) && nzchar(x)) x else NA_character_
}

#' Session start time (ISO-8601 UTC); set on first use
#' @keywords internal
#' @noRd
.dw_session_start <- function() {
	s <- .try_get("dw_session_start")
	if (is.character(s) && length(s) == 1 && !is.na(s) && nzchar(s)) return(s)
	s <- .dw_now_iso()
	.dw_set_global("dw_session_start", s)
	s
}

#' Walk up from `start` to the first cso_project.yml
#'
#' Stops at the repository root (the first folder holding `.git`) so a
#' repository without the file never picks up a parent folder's.
#' @return The file path, or `NA_character_`.
#' @keywords internal
#' @noRd
.dw_find_project_file <- function(start) {
	dir <- normalizePath(start, winslash = "/", mustWork = FALSE)
	if (file.exists(dir) && !dir.exists(dir)) dir <- dirname(dir)
	repeat {
		cand <- file.path(dir, .DW_PROJECT_FILE)
		if (file.exists(cand)) return(cand)
		if (file.exists(file.path(dir, ".git"))) return(NA_character_)
		parent <- dirname(dir)
		if (identical(parent, dir)) return(NA_character_)
		dir <- parent
	}
}

#' Check the `places` block of a cso_project.yml: where each folder's
#' original is kept (from v0.23.0)
#'
#' `default` and the folders under `raw/` and `wrk/` name a home: `repo`,
#' `teams` or `z`. `repo_raw` and `repo_wrk` are the repository's own folders,
#' from its root. A mistake stops: read as something else, it would send data
#' to the wrong place. Python (`_check_places`) and Stata (`_dw_homes`) apply
#' the same rules.
#' @param x The block as read.
#' @param file The file it is from, for the messages.
#' @return `NULL` without a block; else a list: `default`, `repo_raw`,
#'   `repo_wrk` and `folders` (home by folder, a named character vector).
#' @keywords internal
#' @noRd
.dw_check_places <- function(x, file) {
	if (is.null(x)) return(NULL)
	bad <- function(what, fix) stop(sprintf("[cso_toolkit.places] %s: %s\n Fix: %s", file, what, fix), call. = FALSE)
	if (!is.list(x) || is.null(names(x)) || any(!nzchar(names(x)))) {
		bad("`places` must be a list of `folder: home` lines.", "write one folder per line, indented, as templates/cso_project.yml shows.")
	}
	# YAML reads a lone "." as a missing number.
	one <- function(v) { v <- unlist(v); paste(v[!is.na(v)], collapse = " ") }
	val <- vapply(x, one, "")
	for (k in c("default", "repo_raw", "repo_wrk")) {
		if (!k %in% names(val) || !nzchar(val[[k]])) bad(sprintf("`places` has no `%s`.", k), "add the line; templates/cso_project.yml has an example.")
	}
	own <- c("repo_raw", "repo_wrk")
	for (k in own) {
		v <- gsub("\\", "/", val[[k]], fixed = TRUE)
		v <- sub("/+$", "", sub("^(\\./)+", "", v))
		if (!nzchar(v) || v == "." || grepl("^(/|~|[A-Za-z]:)", v) || ".." %in% strsplit(v, "/", fixed = TRUE)[[1]]) {
			bad(sprintf("`%s: %s` is not a folder inside the repository.", k, val[[k]]), "give the path from the repository's root, such as 01_dw_prep/011_rawdata.")
		}
		val[[k]] <- v
	}
	a <- paste0(tolower(val[own]), "/")
	if (startsWith(a[1], a[2]) || startsWith(a[2], a[1])) {
		bad("`repo_raw` and `repo_wrk` are the same folder, or one is inside the other.", "give the raw and the working data a folder each.")
	}
	homes <- val[!names(val) %in% own]
	for (k in names(homes)) if (!homes[[k]] %in% c("repo", "teams", "z")) {
		bad(sprintf("`%s: %s` is not a home.", k, homes[[k]]), "use repo, teams or z.")
	}
	folders <- homes[names(homes) != "default"]
	names(folders) <- sub("/+$", "", gsub("\\", "/", names(folders), fixed = TRUE))
	for (k in names(folders)) if (!grepl("^(raw|wrk)/[^/]", k) || ".." %in% strsplit(k, "/", fixed = TRUE)[[1]]) {
		bad(sprintf("`%s` is not a folder of the raw or the working data.", k), "start it with raw/ or wrk/, such as raw/surveys.")
	}
	twice <- names(folders)[duplicated(tolower(names(folders)))]
	if (length(twice)) bad(sprintf("`%s` is there twice.", twice[1]), "keep one line for each folder.")
	list(default = homes[["default"]], repo_raw = val[["repo_raw"]], repo_wrk = val[["repo_wrk"]], folders = folders)
}

#' The home of a file by its project name (`raw/...` or `wrk/...`)
#'
#' The longest folder that holds it decides, else `default`. Upper and lower
#' case count as the same, as on Teams and Z:.
#' @keywords internal
#' @noRd
.dw_home_of <- function(name, places) {
	if (is.null(places)) return(NA_character_)
	f <- names(places$folders)
	hit <- f[startsWith(paste0(tolower(name), "/"), paste0(tolower(f), "/"))]
	if (!length(hit)) return(places$default)
	places$folders[[hit[which.max(nchar(hit))]]]
}

#' Where a file's original and its copies are, in a project that sets `places`
#'
#' A path given to [dw_save()] or [dw_use()] is a name: the same file by its
#' path in the repository, on Teams or on Z:. The name comes from the
#' `*Canonical` roots and from `repo_raw` and `repo_wrk`, never from
#' `teamsWrkData`: a conductor may point that at a run's own folder.
#'
#' @param path Character. A path in any of the three places.
#' @param original `NULL`, or `"teams"` or `"z"` for this call only. A path on
#'   Z: means `"z"`.
#' @return `NULL` when the project has no `places`, or the file is in none of
#'   its data folders: nothing changes for it. Else a list: `name`
#'   (`wrk/ed/a.csv`), `home` (`repo`, `teams` or `z`), `root`, and the paths
#'   `repo`, `teams` and `z` (`NA`: not set or not connected).
#' @keywords internal
#' @noRd
.dw_where <- function(path, original = NULL, fn = "dw_save") {
	root <- .dw_str1(.try_get("rootFolder"))
	file <- .dw_find_project_file(if (is.na(root)) getwd() else root)
	# A project file without the block is not parsed: nothing changes for it.
	has <- !is.na(file) && any(grepl("^[\"']?places[\"']?[[:space:]]*:", readLines(file, warn = FALSE), useBytes = TRUE))
	places <- if (has) .dw_read_project(file)$places
	if (is.null(places)) {
		if (is.null(original)) return(NULL)
		stop(sprintf(paste0("[cso_toolkit.%s] `original = \"%s\"` needs the block `places` in cso_project.yml, and this project has none.\n",
		                    " Fix: add the block (templates/cso_project.yml has an example), or drop `original`."), fn, original), call. = FALSE)
	}
	if (is.na(root)) stop(sprintf(paste0(
		"[cso_toolkit.places] %s sets `places`, and `rootFolder` is not set.\n Why: files are saved in the repository, and the working folder is no safe guide to where that is.\n",
		" Fix: run the project's profile first, which sets rootFolder."), file), call. = FALSE)
	root <- .dw_path_form(dirname(file))
	get <- function(nm) .dw_str1(.try_get(nm))
	canon <- c(raw = get("teamsRawDataCanonical"), wrk = get("teamsWrkDataCanonical"))
	repo <- c(raw = file.path(root, places$repo_raw), wrk = file.path(root, places$repo_wrk))
	under <- function(p, roots) {
		for (k in names(roots)) {
			rel <- if (is.na(p) || is.na(roots[[k]])) NA_character_ else .dw_rel_under(p, roots[[k]])
			if (!is.na(rel) && nzchar(rel)) return(c(k, rel))
		}
		NULL
	}
	on_z <- FALSE
	at <- under(path, repo)
	if (is.null(at)) at <- under(path, canon)
	if (is.null(at)) {
		at <- under(.dw_swap_root(path, get("dwZDrive"), get("teamsFolderCanonical")), canon)
		on_z <- !is.null(at)
	}
	if (is.null(at)) return(NULL)
	name <- paste(at, collapse = "/")
	teams <- if (is.na(canon[[at[1]]])) NA_character_ else file.path(canon[[at[1]]], at[2])
	z <- if (is.na(teams)) NA_character_ else .dw_z_mirror_path(teams) %||% NA_character_
	list(name = name, home = original %||% (if (on_z) "z" else .dw_home_of(name, places)), root = root,
	     repo = file.path(repo[[at[1]]], at[2]), teams = teams, z = z)
}

#' What a read and a save do, from the base, the local file and the deposit
#'
#' The base is what this clone last read or saved of a file
#' ([.dw_base_get()]). It decides; dates never do. Shared table:
#' `conformance/fixtures/places_decisions.csv` (parity case `places_base`).
#'
#' @param base,local,deposit Character. The key ([.dw_base_key()]) of each;
#'   `""` when there is none. `deposit = NA`: it cannot be reached.
#' @return Named character: `read` is `local`, `local_warn`, `copy`,
#'   `copy_keep` (the local file is kept first), `stop_unread`, `stop_both`
#'   or `none`; `save` is `save`, `stop_unread`, `stop_theirs`, `stop_both`
#'   or `stop_cut_off`.
#' @keywords internal
#' @noRd
.dw_base_decide <- function(base, local, deposit) {
	here <- nzchar(local)
	if (is.na(deposit)) return(c(read = if (here) "local_warn" else "none", save = "stop_cut_off"))
	if (here && local == deposit) return(c(read = "local", save = "save"))
	mine <- here && local != base
	theirs <- deposit != base
	read <- if (!nzchar(deposit)) {
		if (here) "local_warn" else "none"
	} else if (!here) {
		"copy"
	} else if (!nzchar(base)) {
		"stop_unread"
	} else if (mine && theirs) {
		"stop_both"
	} else if (theirs) "copy_keep" else "local_warn"
	save <- if (!theirs) {
		"save"
	} else if (!nzchar(base)) {
		"stop_unread"
	} else if (mine) "stop_both" else "stop_theirs"
	c(read = read, save = save)
}

#' What identifies a file's contents in the base: its SHA-256, or for an
#' Excel workbook that of its contents, since SharePoint rewrites the rest
#' @param once A read takes the SHA-256 this session calculated, when the file's
#'   size and time are the same ([.dw_sha_once()]); a save calculates it.
#' @return 64 lower-case hex digits, `""` when there is no file.
#' @keywords internal
#' @noRd
.dw_base_key <- function(path, once = FALSE) {
	if (!file.exists(path) || dir.exists(path)) return("")
	key <- if (.dw_is_workbook(path)) .dw_content_sha256(path) else NA_character_
	if (is.na(key)) key <- if (once) .dw_sha_once(path) else .dw_sha256_file(path)
	if (is.na(key)) stop(sprintf(
		"[cso_toolkit.places] %s cannot be read, so it cannot be compared.\n Fix: close it in other programs, install the package digest if it is missing, and run again.",
		path), call. = FALSE)
	tolower(key)
}

#' The base of one file: `.dw_base/<project name>.sha256` in the repository
#'
#' One small file for each data file, ignored by Git, so two sessions that
#' save different files never write the same one. A base that cannot be read
#' counts as none: a save then stops instead of replacing.
#' @keywords internal
#' @noRd
.dw_base_file <- function(root, name) file.path(root, ".dw_base", paste0(name, ".sha256"))

#' @keywords internal
#' @noRd
.dw_base_get <- function(root, name) {
	f <- .dw_base_file(root, name)
	if (!file.exists(f)) return("")
	x <- tryCatch(trimws(readLines(f, n = 1L, warn = FALSE)), error = function(e) "")
	if (length(x) == 1L && grepl("^[0-9a-f]{64}$", x)) x else ""
}

#' @keywords internal
#' @noRd
.dw_base_set <- function(root, name, key) {
	f <- .dw_base_file(root, name)
	dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
	tmp <- paste0(f, ".", Sys.getpid(), ".tmp")
	writeBin(charToRaw(paste0(key, "\n")), tmp)
	if (!file.rename(tmp, f)) {
		unlink(tmp)
		stop(sprintf("[cso_toolkit.places] %s cannot be written.\n Fix: check that the repository's folder can be written to, and run again.", f), call. = FALSE)
	}
	invisible(f)
}

#' Read and validate a cso_project.yml
#' @return A list (`schema`, `collaboration`, `collaboration_since`,
#'   `members`, `file`, plus any other keys).
#' @keywords internal
#' @noRd
.dw_read_project <- function(file) {
	.require("yaml")
	proj <- tryCatch(yaml::read_yaml(file), error = function(e) {
		stop(sprintf(
			"[cso_toolkit.dw_collaboration] %s is not valid YAML.\n Parser said: %s\n Fix: restore the file from version control, or rewrite it with dw_set_collaboration().",
			file, conditionMessage(e)), call. = FALSE)
	})
	if (is.null(proj)) proj <- list()
	if (!is.list(proj)) {
		stop(sprintf(
			"[cso_toolkit.dw_collaboration] %s must be a YAML mapping (key: value lines).\n Fix: start from templates/cso_project.yml, or rewrite it with dw_set_collaboration().",
			file), call. = FALSE)
	}
	schema <- proj$schema %||% .DW_PROJECT_SCHEMA
	if (!identical(as.character(schema), .DW_PROJECT_SCHEMA)) {
		stop(sprintf(
			"[cso_toolkit.dw_collaboration] %s declares schema '%s'; this toolkit reads '%s'.\n Fix: upgrade cso-toolkit, or correct the `schema:` line.",
			file, schema, .DW_PROJECT_SCHEMA), call. = FALSE)
	}
	collab <- proj$collaboration %||% "single-producer"
	if (!(is.character(collab) && length(collab) == 1 && collab %in% .DW_COLLAB_MODELS)) {
		stop(sprintf(
			"[cso_toolkit.dw_collaboration] %s sets `collaboration: %s`; it must be 'single-producer' or 'multi-producer'.\n Fix: correct the value, or set it with dw_set_collaboration().",
			file, paste(collab, collapse = " ")), call. = FALSE)
	}
	proj$schema <- .DW_PROJECT_SCHEMA
	proj$collaboration <- collab
	if (!is.null(proj$collaboration_since)) proj$collaboration_since <- as.character(proj$collaboration_since)
	if (!is.null(proj$members)) proj$members <- as.character(unlist(proj$members))
	proj$places <- .dw_check_places(proj$places, file)
	proj$file <- file
	proj
}

#' Resolve the collaboration model of the current project
#'
#' Returns whether the project is `"single-producer"` or `"multi-producer"`.
#' The model is a **project** property, committed in `cso_project.yml` at
#' the repository root, the same for every collaborator; the session
#' **mode** (`dw_mode`: producer, reviewer or publisher) stays per person. An absent
#' file means `"single-producer"`, the toolkit's behaviour before the file
#' existed.
#'
#' The model is resolved once per session and cached in the session state
#' (`dw_collaboration_model`, `dw_project_file`), together with the session
#' start time (`dw_session_start`) that [dw_save()] uses to detect
#' concurrent writes. Discovery walks up from `root` (default: the
#' profile's `rootFolder` global, else the working directory) to the first
#' `cso_project.yml`, stopping at the repository root (the first folder
#' holding `.git`).
#'
#' @param root Character or `NULL`. Folder to start the search from.
#'   Passing it (or `reload = TRUE`) re-resolves and re-caches the model.
#' @param reload Logical. Ignore the cached value and read the file again.
#'   Default `FALSE`.
#' @param refresh Renamed `reload` in v0.21.0; a call that uses it stops.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return Character: `"single-producer"` or `"multi-producer"`.
#'
#' @section Errors:
#' Stops with a `[cso_toolkit.dw_collaboration]` envelope when the file is
#' not valid YAML, declares another schema, or sets an unknown model.
#'
#' @seealso [dw_set_collaboration()] (writes the file); [dw_save()] (the
#'   multi-producer guards and lineage fields).
#' @family collaboration
#' @export
#' @examples
#' # A project without cso_project.yml is single-producer
#' dw_collaboration(root = tempfile("project_"), verbose = FALSE)
#'
#' \dontrun{
#' dw_collaboration(root = rootFolder)    # what a generated profile calls
#' }
dw_collaboration <- function(root = NULL, reload = FALSE, verbose = NULL, debug = NULL, refresh) {
	.dw_args_renamed("dw_collaboration", c(refresh = "reload"), !missing(refresh))
	vd <- .dw_vd(verbose, debug); d <- vd$d
	cached <- .try_get("dw_collaboration_model")
	if (is.null(root) && !isTRUE(reload) && is.character(cached) &&
	    length(cached) == 1 && cached %in% .DW_COLLAB_MODELS) {
		return(cached)
	}
	start <- root %||% .try_get("rootFolder") %||% getwd()
	file <- .dw_find_project_file(start)
	proj <- if (is.na(file)) NULL else .dw_read_project(file)
	model <- if (is.null(proj)) "single-producer" else proj$collaboration
	.dw_set_global("dw_collaboration_model", model)
	.dw_set_global("dw_project_file", file)
	.dw_session_start()
	.dw_dbg("dw_collaboration", "start=", start, " | file=", file, " | model=", model,
	        " | session_start=", .dw_session_start(), d = d)
	model
}

#' Seconds a git call on dw_save's path may take
#'
#' 60 by default, or the `CSO_GIT_TIMEOUT` environment variable when it is a
#' positive finite number, rounded up to a whole second: system2() ignores
#' fractions of a second and treats 0 as no timeout, so 0.5 would otherwise
#' disable it. Python's `dw_project._git_timeout()` and Stata's helper
#' `_git_timeout()` read the same variable the same way. A call that
#' runs out of time counts as failed: no branch or commit is recorded, and
#' the output is not "settled", so the concurrent-write check still runs.
#' @keywords internal
#' @noRd
.dw_git_timeout <- function() {
	v <- suppressWarnings(as.numeric(Sys.getenv("CSO_GIT_TIMEOUT", "")))
	if (length(v) == 1L && is.finite(v) && v > 0) ceiling(v) else 60
}

#' Best-effort git branch and commit of the folder holding `path`
#' @return list(branch, commit); NA for each when git is unavailable or
#'   does not answer within `.dw_git_timeout()` seconds.
#' @keywords internal
#' @noRd
.dw_git_info <- function(path) {
	dir <- dirname(normalizePath(path, winslash = "/", mustWork = FALSE))
	run <- function(args) {
		out <- tryCatch(
			suppressWarnings(system2("git", c("-C", shQuote(dir), args),
			                         stdout = TRUE, stderr = FALSE,
			                         timeout = .dw_git_timeout())),
			error = function(e) character(0))
		status <- attr(out, "status")
		if (length(out) != 1 || (!is.null(status) && status != 0) || !nzchar(out)) NA_character_ else out
	}
	list(branch = run(c("rev-parse", "--abbrev-ref", "HEAD")),
	     commit = run(c("rev-parse", "HEAD")))
}

#' Is an output settled in git (#178)?
#'
#' `TRUE` when `path` and its sidecar are both tracked and identical to
#' `HEAD` (no staged or unstaged change). The previous write then reached
#' this session through git (a pull, a merge, a checkout), so it is the
#' state this session builds on, not a concurrent write. `FALSE` outside a
#' repository, when git is missing or does not answer within
#' `.dw_git_timeout()` seconds (status 124), or when either file is
#' untracked or modified.
#' @keywords internal
#' @noRd
.dw_git_settled <- function(path, sidecar) {
	dir <- dirname(normalizePath(path, winslash = "/", mustWork = FALSE))
	files <- c(basename(path), basename(sidecar))
	run <- function(args) {
		out <- tryCatch(
			suppressWarnings(system2("git", c("-C", shQuote(dir), args),
			                         stdout = TRUE, stderr = FALSE,
			                         timeout = .dw_git_timeout())),
			error = function(e) structure(character(0), status = 127L))
		status <- attr(out, "status")
		if (is.null(status)) 0L else as.integer(status)
	}
	run(c("--literal-pathspecs", "ls-files", "--error-unmatch", "--", shQuote(files))) == 0L &&
		run(c("--literal-pathspecs", "diff", "--quiet", "HEAD", "--", shQuote(files))) == 0L
}

#' SHA-256 of a text file with its line endings converted (#178)
#'
#' A Windows clone with `core.autocrlf=true` checks a tracked output out with
#' CRLF line endings, so its bytes no longer match the sidecar written on a
#' machine with LF (and the other way round). Returns the hashes of the file
#' with every CRLF turned into LF and with every lone LF turned into CRLF;
#' `character(0)` for formats that are not line-based text.
#' @keywords internal
#' @noRd
.dw_sha256_eol_variants <- function(path) {
	ext <- tolower(tools::file_ext(path))
	if (!ext %in% c("csv", "tsv", "txt", "json", "md", "tex", "yml", "yaml", "xml", "html")) {
		return(character(0))
	}
	b <- tryCatch(readBin(path, "raw", n = file.size(path)), error = function(e) NULL)
	if (is.null(b)) return(character(0))
	n <- length(b)
	is_cr <- b == as.raw(0x0d)
	is_lf <- b == as.raw(0x0a)
	crlf_cr <- is_cr & c(is_lf[-1], FALSE)            # CR followed by LF
	lf <- b[!crlf_cr]                                  # CRLF -> LF
	lone_lf <- is_lf & !c(FALSE, is_cr[-n])            # LF not preceded by CR
	crlf <- if (any(lone_lf)) {
		idx <- rep(seq_len(n), times = 1L + lone_lf)
		out <- b[idx]
		out[c(which(lone_lf) + seq_along(which(lone_lf)) - 1L)] <- as.raw(0x0d)
		out
	} else b
	vapply(list(lf, crlf), function(x) digest::digest(x, algo = "sha256", serialize = FALSE),
	       character(1))
}

#' Multi-producer pre-flight for dw_save()
#'
#' Applies the out-of-band and concurrent-write guards (non-reviewer
#' sessions only) and returns the lineage fields for the new sidecar.
#' Returns `NULL` in a single-producer project, so the sidecar is unchanged.
#' @keywords internal
#' @noRd
.dw_collab_preflight <- function(path, takeover = FALSE, is_reviewer = FALSE, based = FALSE, v = TRUE, d = FALSE) {
	if (!identical(dw_collaboration(), "multi-producer")) return(NULL)
	me <- .dw_current_user()
	sidecar <- paste0(path, ".provenance.json")
	file_sha <- NA_character_
	prev <- NULL
	if (file.exists(path)) {
		file_sha <- .dw_sha256_file(path)
		prev <- .dw_read_record(path)
	}
	prev_sha <- .dw_str1(prev$sha256)
	prev_user <- .dw_str1(prev$user)
	prev_at <- .dw_str1(prev$written_at)
	fired <- character(0)

	if (!is_reviewer && !is.null(prev)) {
		why <- character(0)
		if (!is.na(prev_sha) && !is.na(file_sha) && !identical(prev_sha, file_sha)) {
			if (prev_sha %in% .dw_sha256_eol_variants(path)) {
				# Same content, other line endings: a CRLF checkout, not a change (#178).
				.dw_msg("dw_save", "note: ", basename(path), " differs from its sidecar only in line endings ",
				        "(a CRLF checkout of an LF file, or the reverse); not an out-of-band change. ",
				        "Keep tracked outputs byte-exact with `output/** -text` in .gitattributes.", v = v)
			} else {
				fired <- c(fired, "out_of_band")
				why <- c(why, sprintf(
					" Why (out-of-band change): the file's SHA-256 (%s) no longer matches its provenance sidecar (%s): someone changed it without dw_save(), so replacing it now would discard a change nobody recorded.",
					substr(file_sha, 1, 12), substr(prev_sha, 1, 12)))
			}
		}
		start <- .dw_session_start()
		if (!is.na(prev_user) && !identical(prev_user, me) &&
		    isTRUE(.dw_parse_iso(prev_at) > .dw_parse_iso(start)) &&
		    .dw_git_settled(path, sidecar)) {
			# Written after this session started, but committed and unmodified:
			# it arrived through git (a pull), so this write builds on it (#178).
			.dw_dbg("dw_save", basename(path), ": ", prev_user, "'s write at ", prev_at,
			        " is committed and unmodified (arrived through git); not concurrent", d = d)
		} else if (!based && !is.na(prev_user) && !identical(prev_user, me) &&
		    isTRUE(.dw_parse_iso(prev_at) > .dw_parse_iso(start))) {
			fired <- c(fired, "concurrent")
			why <- c(why, sprintf(
				" Why (concurrent write): %s wrote it at %s, after this session started (%s); two producers writing the same output in the same window would silently overwrite each other.",
				prev_user, prev_at, start))
		}
		.dw_dbg("dw_save", "multi-producer guards on ", basename(path), ": ",
		        if (length(fired)) paste(fired, collapse = ", ") else "none", d = d)
		if (length(fired) && !isTRUE(takeover)) {
			.dw_stop("FILE_DIFFERS", sprintf(
				"[cso_toolkit.dw_save] Multi-producer project: refusing to replace %s.\n%s\n Fix:\n 1. Reconcile first: sync or pull the other change, check the file's history (git log, the sidecar's user and written_at), and re-run, OR\n 2. If you have checked it and mean to replace it, pass `takeover = TRUE`; the takeover is recorded in the new sidecar.",
				path, paste(why, collapse = "\n")), path = path)
		}
		if (length(fired)) {
			.dw_msg("dw_save", "takeover: replacing ", basename(path), " despite ",
			        paste(fired, collapse = " + "), " (recorded in the sidecar)", v = v)
		} else if (!is.na(prev_user) && !identical(prev_user, me) && is.null(prev$baseline)) {
			.dw_msg("dw_save", "note: ", basename(path), " was last written by ", prev_user,
			        if (!is.na(prev_at)) paste0(" at ", prev_at) else "",
			        "; your write follows theirs in its lineage.", v = v)
		}
	}

	git <- .dw_git_info(path)
	lineage <- list(
		collaboration = "multi-producer",
		previous_sha256 = if (!is.na(file_sha)) file_sha else prev_sha,
		previous_user = prev_user,
		previous_written_at = prev_at,
		git_branch = git$branch,
		git_commit = git$commit
	)
	if (isTRUE(takeover)) {
		lineage$takeover <- list(user = me, at = .dw_now_iso(), overrode = I(fired))
	}
	lineage
}

# -----------------------------------------------------------------------------
# Old names (#363), removed in v0.20.0: each is a stub that stops with a
# message naming the function to call. Defined in this file so that a
# repository that vendors only this file gets the message too.
# -----------------------------------------------------------------------------

#' @rdname csotoolkit-defunct
#' @usage NULL
#' @export
dw_diff_profile <- function(...) .dw_defunct("dw_diff_profile", "dw_profile_diff")
