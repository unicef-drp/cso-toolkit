# =============================================================================
# dw_publish -- API-only submission to the UNICEF Helix data platform
# =============================================================================
#
# STUB ONLY (v0.4.0).  Ships the public signature + a dry-run validation
# path; live submission (`dry_run = FALSE`) raises an envelope-shaped
# stop() pointing the caller at issue #15 where the Helix endpoint
# contract is still being negotiated with sector leads.
#
# Scope boundary -- intentionally REPEATED in the helper body so future
# maintainers don't conflate the two contracts:
#   * `dw_save()` -- writes to Teams folder + Z: drive mirror (filesystem).
#   * `dw_publish()` -- submits an existing artifact to Helix (API).
# A common confusion in DW-Production sector scripts has been to call
# the local-canonical write step "publish", which has never been what
# the toolkit means.  This helper exists to make the distinction
# concrete.
#
# Mode contract (#604): a publisher's session runs the check of the two
# places, keeps its record and may submit; a producer's (and a session with no
# mode) gets the same problems as warnings and may only do the dry run; a
# reviewer's is refused BEFORE any I/O.
#
# When the real Helix integration lands (planned v0.5.0), the
# `dry_run = TRUE` branch already validates the inputs; the
# `dry_run = FALSE` branch only needs to:
#   1. Acquire an auth token via the configured credential source.
#   2. Build the HTTP / SDMX request from the validated payload.
#   3. POST to the configured endpoint.
#   4. Parse + return the response, including the submission ID.
#   5. Update the sibling `.provenance.json` with `published_at`,
#      `published_by`, and `helix_submission_id`.

#' Submit a warehouse artifact to the UNICEF Helix data platform (STUB)
#'
#' @description
#' Publishes a local warehouse artifact to the Helix data platform via
#' API.  This is **NOT** a filesystem copy -- see [dw_save()] for the
#' Teams + Z: drive mirroring contract.
#'
#' v0.4.0 ships this helper as a STUB: only `dry_run = TRUE` is
#' supported.  A live submission (`dry_run = FALSE`) raises an
#' envelope-shaped error pointing at GitHub issue
#' [#15](https://github.com/unicef-drp/cso-toolkit/issues/15) where the
#' Helix endpoint contract is being finalised with sector leads.
#'
#' The dry-run path validates the call-site arguments (presence,
#' shape, path exists, endpoint allowlist) and assembles the payload
#' the v0.5.0 live branch will POST -- it does NOT check Helix
#' network reachability or credentials.  Live reachability + auth
#' checks land with the live-submission branch.
#'
#' @section The check of the two places:
#' A file is ready to be published when the deposit and Z: both hold it and
#' its record (`<file>.provenance.json`), and the two copies are the same: the
#' files byte for byte, or two Excel files with the same content, and the
#' records apart from the mark of a copy that a review added to Z: (`z_copy`). The script that made the file is not run
#' again, and nothing is copied. The codes are `PUBLISH_NOT_CHECKED`,
#' `PUBLISH_FILE_MISSING`, `PUBLISH_RECORD_MISSING`, `PUBLISH_COPIES_DIFFER`
#' and `PUBLISH_RECORD_DIFFERS` (the record has another SHA-256 than the
#' file, so the file was changed after it was saved). SharePoint changes an
#' Office file on upload. An Excel workbook is therefore judged by the checksum
#' of its content in the record (`content_sha256`, from v0.23.0). For a record
#' without one, and for other Office files, another SHA-256 does not stop the
#' file, and the report says so. A project whose profile names no Z: is checked
#' in the deposit only, and the report says so too.
#'
#' In a project that sets `places` (from v0.23.0) the branch must also have the
#' file's manifest, committed, and it must say the same as the deposit's record:
#' `PUBLISH_MANIFEST_MISSING` and `PUBLISH_MANIFEST_DIFFERS`. See
#' [dw_commit_manifests()]. A manifest that `.gitignore` leaves out is not asked
#' for.
#'
#' @section How old the data behind the file are:
#' When the record names inputs that are frozen fetches of [dw_api_fetch()],
#' the check looks at their dates too: `FETCH_OLD` for one that is older than
#' the project's limit for its source (`dw_fetch_max_age`; not set, no limit),
#' and `FETCH_DATES_MIXED` when those of one source were fetched more than
#' `dw_fetch_max_spread` days apart (90 when not set). They stop a publisher
#' like the codes above, unless `acknowledge` names them. The report lists the
#' fetches behind each file with their age, or says that the record names no
#' inputs. When the project's raw data folder in the deposit is not there, the
#' dates cannot be looked at: `PUBLISH_NOT_CHECKED`.
#'
#' @section By mode:
#' \describe{
#'   \item{publisher}{A problem stops. When the profile sets
#'     `dw_records_dir`, each check is kept, also when it stops, in
#'     `<dw_records_dir>/<folder>/publish/<file>.json`, and
#'     `report_publisher.md` in the same folder is written from all of them.}
#'   \item{producer, or no mode}{The same problems are warnings, nothing is
#'     written, and only the dry run is allowed.}
#'   \item{reviewer}{Stops before anything else.}
#' }
#'
#' @section Scope boundary:
#' \itemize{
#'   \item [dw_save()] -- writes to Teams folder + Z: drive (filesystem
#'     mirror).
#'   \item `dw_publish()` (this helper) -- submits the saved artifact
#'     to Helix (API).
#' }
#' If you want a local-or-Teams copy, you want `dw_save()`; if you want
#' a Helix submission ID, you want `dw_publish()`.
#'
#' @param path Character.  Path to the file: in the working or raw data
#'   folder, in the deposit or on Z:.  Typically the output of a `dw_save()`
#'   call.  In a publisher's session the deposit's copy is the one described.
#' @param indicator Character.  Indicator code (e.g. `"U5MR"`).
#' @param vintage Character.  Vintage tag (e.g. `"2025"`).
#' @param sector Character.  Sector code (e.g. `"hva"`, `"ed"`).
#' @param endpoint Character.  Submission endpoint.  Currently only
#'   `"helix"` is recognised.  Default `"helix"`.
#' @param dry_run Logical.  When `TRUE` (the v0.4.0 default), validate
#'   the call-site arguments (presence + shape + path exists +
#'   endpoint allowlist), assemble the v0.5.0 submission payload, and
#'   return it without contacting any network.  When `FALSE`, raise
#'   an envelope-shaped `"Live submission not yet implemented"`
#'   stop until the v0.5.0 live-submission branch lands.  Note:
#'   neither branch performs an actual reachability or credential
#'   check in v0.4.0 -- that ships with the live branch in v0.5.0.
#' @param acknowledge Character. Codes the publisher accepts for this file:
#'   `"FETCH_OLD"`, `"FETCH_DATES_MIXED"` or both. Without it, a frozen fetch
#'   older than the project's limit, or fetches of one source made far apart,
#'   among the inputs the file's record names, stop a publisher's session. The
#'   publication record and the report keep what was accepted, and by whom. No
#'   other code can be accepted.
#' @param ... Forwarded to the underlying HTTP client (currently
#'   unused; reserved for the v0.5.0 live-submission branch).  Only
#'   `path`, `indicator`, `vintage` and `sector` are read by position;
#'   an argument with no name after them stops.
#'
#' @return A list with elements:
#'   \describe{
#'     \item{`submission_id`}{Character.  `NA_character_` in dry-run.}
#'     \item{`status`}{Character.  `"dry_run"` in dry-run.}
#'     \item{`response_body`}{List.  Echoes the validated payload in
#'       dry-run (useful for unit tests that want to assert the call
#'       site builds the right structure).}
#'     \item{`idempotent`}{Logical.  `NA` in dry-run.  In v0.5.0 will
#'       be `TRUE` when re-submitting the same `(indicator, vintage,
#'       sha256)` triple returns an existing submission ID.}
#'     \item{`decision`}{Character. `"ready"`, or `"stopped"` when a
#'       publisher's session would stop.}
#'     \item{`codes`}{Character vector. The codes of the problems found, without
#'       those that `acknowledge` accepted.}
#'     \item{`report`}{Character. The publisher's report, or `NA` when none
#'       was written.}
#'   }
#'
#' @examples
#' # A dry run checks the file and returns the submission it would send
#' f <- file.path(tempfile("publish_"), "dw_hva_u5mr.csv")
#' dir.create(dirname(f))
#' write.csv(data.frame(REF_AREA = "AAA", OBS_VALUE = 1), f, row.names = FALSE)
#' out <- dw_publish(path = f, indicator = "U5MR", vintage = "2025", sector = "hva",
#'                   verbose = FALSE)
#' out$status
#'
#' \dontrun{
#' # Live submission is not available yet: it stops with the error envelope
#' dw_publish(path = f, indicator = "U5MR", vintage = "2025", sector = "hva",
#'            dry_run = FALSE)
#' }
#' @seealso [dw_save()] (the filesystem write counterpart);
#'   [dw_api_fetch()] (the mode-contract sibling for fetch-direction
#'   external calls).
#' @family api
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_publish <- function(path,
                       indicator,
                       vintage,
                       sector,
                       ...,
                       endpoint = "helix",
                       dry_run  = TRUE,
                       acknowledge = NULL,
                       verbose  = NULL,
                       debug    = NULL) {

	# --- 1. Mode contract (raises BEFORE any I/O) --------------------------
	mode <- .dw_mode("dw_publish")
	publisher <- identical(mode, "publisher")
	if (identical(mode, "reviewer")) {
		.dw_stop("NETWORK_NOT_ALLOWED",
		paste0("[cso_toolkit.dw_publish] Reviewer mode forbids API submissions ",
			"to '", endpoint, "'.\n",
			"  Why: publishing is a step of its own, after the review: a ",
			"publisher session checks what was deposited and submits it.\n",
			"  Fix: run this in a publisher session (set dw_mode to publisher ",
			"in your user_config.yml).")
		)
	}

	# --- 2. Argument validation --------------------------------------------
	.dw_dots_named("dw_publish", substitute(list(...)), "dry_run = TRUE")

	# Positional + named are all required; default values that would
	# silently slip an empty submission past validation are NOT
	# acceptable for an API-submission helper.
	#
	# `missing()` lets us check whether the caller passed the argument
	# at all WITHOUT forcing evaluation, so an omitted required arg
	# does not trigger base-R's "argument 'x' is missing, with no
	# default" message and bypass our envelope.  We also normalise
	# length-pathological inputs (NULL, length 0, length > 1) so the
	# existence + endpoint checks below don't blow up on a multi-length
	# condition.
	missing_args  <- character(0)
	invalid_shape <- character(0)
	if (missing(path))      missing_args <- c(missing_args, "path")
	if (missing(indicator)) missing_args <- c(missing_args, "indicator")
	if (missing(vintage))   missing_args <- c(missing_args, "vintage")
	if (missing(sector))    missing_args <- c(missing_args, "sector")

	if (length(missing_args) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_publish] Missing required argument(s): %s\n  Fix: pass non-empty single-string values for path, indicator, vintage, and sector.",
			paste(missing_args, collapse = ", ")
		), call. = FALSE)
	}

	# Now that every arg is present, force evaluation and check shape.
	check_shape <- function(nm, value) {
		if (is.null(value) || length(value) == 0L) return("empty")
		if (length(value) != 1L) return("invalid_shape")
		if (is.character(value) && !nzchar(value)) return("empty")
		"ok"
	}
	empty_args <- character(0)
	for (pair in list(list("path", path),
	                  list("indicator", indicator),
	                  list("vintage", vintage),
	                  list("sector", sector))) {
		status <- check_shape(pair[[1]], pair[[2]])
		if (status == "empty")          empty_args    <- c(empty_args,    pair[[1]])
		if (status == "invalid_shape")  invalid_shape <- c(invalid_shape, pair[[1]])
	}
	if (length(empty_args) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_publish] Empty required argument(s): %s\n  Fix: pass non-empty single-string values for path, indicator, vintage, and sector.",
			paste(empty_args, collapse = ", ")
		), call. = FALSE)
	}
	if (length(invalid_shape) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_publish] Argument(s) must be single strings (length 1): %s\n  Fix: pass a scalar character for each of path, indicator, vintage, sector -- not a vector.",
			paste(invalid_shape, collapse = ", ")
		), call. = FALSE)
	}

	# Path must exist (and be a file, not a directory). For a publisher, a
	# file with a place in the deposit is looked for there, by the check.
	at <- .dw_two_places(path)
	if ((!file.exists(path) || dir.exists(path)) && !(publisher && !is.na(at$teams))) {
		.dw_stop("FILE_NOT_FOUND", sprintf(
			"[cso_toolkit.dw_publish] Local artifact not found at path: %s\n  Why: dw_publish() submits an EXISTING file -- it does not write one. Call dw_save() first if the artifact has not been deposited yet.\n  Fix: confirm the path, OR call dw_save(...) first to produce the file.",
			path
		), path = path)
	}

	# Endpoint must be a recognised value (only "helix" today)
	if (!identical(endpoint, "helix")) {
		stop(sprintf(
			"[cso_toolkit.dw_publish] Unsupported endpoint '%s'.\n  Supported: 'helix' (only).\n  Fix: drop the endpoint() argument to take the default, or pass 'helix' explicitly.",
			endpoint
		), call. = FALSE)
	}

	# Only a publisher's session submits
	if (!isTRUE(dry_run) && !publisher) {
		.dw_stop("NETWORK_NOT_ALLOWED", paste0(
			"[cso_toolkit.dw_publish] Only a publisher session submits to '", endpoint, "'.\n",
			"  Why: publishing is a step of its own, after the review: it checks the deposit and Z: and keeps the record of the publication.\n",
			"  Fix: pass dry_run = TRUE (the default) here, or run this in a publisher session (set dw_mode to publisher in your user_config.yml)."
		))
	}

	bad <- if (is.null(acknowledge)) character(0) else if (is.character(acknowledge)) setdiff(acknowledge, .dw_publish_accept) else "(not text)"
	if (length(bad)) {
		stop(sprintf("[cso_toolkit.dw_publish] acknowledge cannot accept %s.\n  Why: only the age of a frozen fetch is a matter of judgement; any other problem has to be settled.\n  Fix: use %s.",
		             paste(bad, collapse = ", "), paste(.dw_publish_accept, collapse = ", ")), call. = FALSE)
	}

	# The deposit and Z: hold the same file and the same record
	check <- .dw_publish_check(path, acknowledge)
	report <- NULL
	if (publisher) {
		report <- .dw_publish_keep(check, list(indicator = as.character(indicator), vintage = as.character(vintage),
		                                       sector = as.character(sector), endpoint = endpoint, dry_run = isTRUE(dry_run)))
	}
	.dw_publish_say(check, path, publisher, report)
	source <- if (publisher) at$teams else path

	# --- 3. Build the validated payload ------------------------------------
	# This is the shape the v0.5.0 live branch will POST.  We assemble
	# it now so dry-run callers see the exact structure their call site
	# will produce.
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_msg("dw_publish", "preparing ", endpoint, " submission for ", indicator, " (", vintage, ")", v = v)
	.dw_dbg("dw_publish", "path=", path, " sector=", sector, " dry_run=", dry_run, d = d)
	payload <- list(
		path       = path,
		indicator  = indicator,
		vintage    = vintage,
		sector     = sector,
		endpoint   = endpoint,
		sha256     = .dw_publish_sha256_or_na(source),
		bytes      = .dw_publish_bytes_or_na(source),
		built_at   = .dw_now_iso(),
		built_by   = .dw_publish_user_or_na(),
		toolkit    = dw_toolkit_version()
	)

	# --- 4. Dry-run vs live branch ------------------------------------------
	if (isTRUE(dry_run)) {
		.dw_msg("dw_publish", "DRY RUN -- payload validated, nothing submitted (sha256 ", substr(payload$sha256, 1, 12), ")", v = v)
		return(list(
			submission_id = NA_character_,
			status        = "dry_run",
			response_body = payload,
			idempotent    = NA,
			decision      = check$decision,
			codes         = check$codes,
			report        = if (is.null(report)) NA_character_ else report
		))
	}

	# Live submission -- not yet implemented (#15).
	stop(
		"[cso_toolkit.dw_publish] Live submission not yet implemented ",
		"(endpoint = '", endpoint, "').\n",
		"  Why: the Helix endpoint contract is still being negotiated ",
		"with sector leads (see issue #15).  dw_publish is a dry-run ",
		"stub until then, so call sites can be wired today and the live ",
		"branch lights up when #15 lands.\n",
		"  Fix: pass dry_run = TRUE (the default) to validate ",
		"the payload now.  Track live-submission progress at ",
		"https://github.com/unicef-drp/cso-toolkit/issues/15.",
		call. = FALSE
	)
}

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

#' Best-effort sha256 of a file; NA on failure
#' @keywords internal
#' @noRd
.dw_publish_sha256_or_na <- function(path) {
	if (requireNamespace("digest", quietly = TRUE) && file.exists(path)) {
		tryCatch(
			.dw_sha256_file(path),
			error = function(e) NA_character_
		)
	}
	else {
		NA_character_
	}
}

#' File size in bytes; NA on failure
#' @keywords internal
#' @noRd
.dw_publish_bytes_or_na <- function(path) {
	tryCatch(as.numeric(file.size(path)), error = function(e) NA_real_)
}

#' Current user from env (cross-platform) or NA
#' @keywords internal
#' @noRd
.dw_publish_user_or_na <- function() {
	u <- .dw_current_user()
	if (!nzchar(u)) NA_character_ else u
}

# ---------------------------------------------------------------------------
# The publisher's check (#604)
# ---------------------------------------------------------------------------
# A file may be published when the deposit and Z: both have it and its record
# (<file>.provenance.json), and the two copies are the same: the files byte
# for byte, the records apart from the mark of a copy that a review added to
# Z: (`z_copy`). The record must be the file's own: the same SHA-256. The script
# that made the file is not run again. Nothing is copied. In a publisher's session each check is kept in
# <dw_records_dir>/<folder>/publish/<file>.json, also when it stops, and
# <dw_records_dir>/<folder>/report_publisher.md is made from those files.
# The same in Python (dw_publish.py) and Stata (_dw_publish_check.ado);
# parity cases publish_check and publish_report.

#' Look at the two places of a file
#'
#' @return The record of the check: the fields of the publication record, and
#'   `problems`, a list of `code`, `text` and `who` (who can settle it).
#' @keywords internal
#' @noRd
.dw_publish_check <- function(path, accept = NULL) {
	at <- .dw_two_places(path)
	problems <- list()
	accepted <- list()
	add <- function(code, text, who) problems[[length(problems) + 1L]] <<- list(code = code, text = text, who = who)
	file <- if (identical(at$folder, "_root")) at$key else paste(at$folder, at$key, sep = "/")
	side <- function(p) paste0(p, ".provenance.json")
	# A record that a read made is not the producer's: nobody recorded who saved the file.
	there <- function(p) if (!file.exists(p)) "missing" else if (endsWith(p, ".provenance.json") && .dw_made_by_read(p)) "made by a read" else "found"
	teams <- z <- list(file = "not checked", record = "not checked")
	if (identical(at$z_state, "none")) z <- list(file = "no Z:", record = "no Z:")
	sha <- NA_character_

	if (is.na(at$teams)) {
		add("PUBLISH_NOT_CHECKED", sprintf("%s has no place in the deposit", file), "the producer")
	} else if (!at$deposit) {
		add("PUBLISH_NOT_CHECKED", "the deposit's folder is not on this computer", "whoever publishes: connect it and call again")
	} else {
		teams <- list(file = there(at$teams), record = there(side(at$teams)))
	}
	if (!is.na(at$teams) && !identical(at$z_state, "none")) {
		if (identical(at$z_state, "unreachable")) {
			add("PUBLISH_NOT_CHECKED", "Z: cannot be reached", "whoever publishes: connect it and call again")
		} else if (is.na(at$z)) {
			add("PUBLISH_NOT_CHECKED", sprintf("%s has no place on Z:", file), "the producer")
		} else {
			z <- list(file = there(at$z), record = there(side(at$z)))
		}
	}
	on_z <- "a reviewer's run, or the producer"
	if (teams$file == "missing") add("PUBLISH_FILE_MISSING", sprintf("%s is not in the deposit", file), "the producer")
	if (z$file == "missing") add("PUBLISH_FILE_MISSING", sprintf("%s is not on Z:", file), on_z)
	if (teams$record == "missing") add("PUBLISH_RECORD_MISSING", sprintf("the record of %s is not in the deposit", file), "the producer")
	if (z$record == "missing") add("PUBLISH_RECORD_MISSING", sprintf("the record of %s is not on Z:", file), on_z)
	if ("made by a read" %in% c(teams$record, z$record)) {
		add("PUBLISH_RECORD_MISSING", sprintf("the record of %s was made by a read, so nothing says who saved the file", file), "the producer")
	}

	hash <- function(p) tryCatch(tolower(.dw_sha256_file(p)), error = function(e) NA_character_)
	if (teams$file == "found") {
		sha <- hash(at$teams)
		if (is.na(sha)) add("PUBLISH_NOT_CHECKED", sprintf("%s could not be read in the deposit", file), "whoever publishes: call again when the file is free")
	}
	same <- "not checked"
	if (identical(at$z_state, "none")) same <- "no Z:"
	if (teams$file == "found" && z$file == "found" && !is.na(sha)) {
		other <- hash(at$z)
		if (is.na(other)) {
			add("PUBLISH_NOT_CHECKED", sprintf("%s could not be read on Z:", file), "whoever publishes: call again when the file is free")
		} else {
			same <- if (identical(sha, other) || .dw_same_record(at$teams, at$z)) "yes" else "no"
			if (same == "no") add("PUBLISH_COPIES_DIFFER", sprintf("the deposit and Z: hold different versions of %s", file), "the producer")
		}
	}
	if (teams$record == "found" && z$record == "found") {
		a <- side(at$teams); b <- side(at$z)
		if (!identical(hash(a), hash(b)) && !.dw_same_record(a, b)) {
			if (same == "yes") same <- "no"
			add("PUBLISH_COPIES_DIFFER", sprintf("the deposit and Z: hold different records of %s", file), "the producer")
		}
	} else if (same == "yes") same <- "not checked"

	rec <- if (is.na(at$teams)) NULL else .dw_read_record(at$teams)
	with <- if (is.list(rec$written_with)) rec$written_with else list()
	tool <- c(paste(c(.dw_str1(with$language), .dw_str1(with$version))[!is.na(c(.dw_str1(with$language), .dw_str1(with$version)))], collapse = " "),
	          if (is.na(.dw_str1(with$toolkit))) "" else paste("cso-toolkit", with$toolkit))
	written <- .dw_parse_iso(.dw_str1(rec$written_at))
	describes <- if (is.na(at$teams)) "not known" else .dw_fits_record(at$teams, rec, sha)
	# Of an Office file, only a workbook whose record has the content's checksum can be judged.
	if (describes == "no" && (!.dw_publish_office(at$key) || (.dw_is_workbook(at$key) && !is.na(.dw_str1(rec$content_sha256))))) add("PUBLISH_RECORD_DIFFERS", sprintf("%s is not the file its record describes: the record has another SHA-256", file), "the producer")
	# In a project that sets `places`, Git has the record as well.
	manifest <- if (exists(".dw_manifest_state", mode = "function")) .dw_manifest_state(path)
	pull <- "the producer (dw_commit_manifests(), then push) or whoever publishes (pull the branch)"
	if (identical(manifest$status, "not known")) add("PUBLISH_NOT_CHECKED", sprintf("git does not answer, so nothing says whether the manifest of %s is committed", file), "whoever publishes (check that git is installed and that the project is a Git repository)")
	if (identical(manifest$status, "missing")) add("PUBLISH_MANIFEST_MISSING", sprintf("this branch has no manifest of %s", file), pull)
	if (identical(manifest$status, "not committed")) add("PUBLISH_MANIFEST_MISSING", sprintf("the manifest of %s is not committed", file), pull)
	if (identical(manifest$status, "differs")) add("PUBLISH_MANIFEST_DIFFERS", sprintf("the manifest of %s in this branch describes another version than the deposit has", file), pull)
	# How old the frozen fetches are that the record names as inputs (#603).
	look <- if (!is.null(rec) && exists(".dw_fetch_behind", mode = "function")) .dw_fetch_behind(rec) else list(state = "no inputs", fetches = list())
	behind <- look$fetches
	if (look$state == "unreachable") {
		add("PUBLISH_NOT_CHECKED", sprintf("the deposit's raw data folder was not found, so the age of the frozen fetches behind %s is not known", file), "whoever publishes: connect it and call again")
	}
	who <- "the producer (with a new fetch) or whoever publishes (with acknowledge)"
	judge <- function(code, text) {
		if (code %in% accept) accepted[[length(accepted) + 1L]] <<- list(code = code, text = text) else add(code, text, who)
	}
	spread <- if (length(behind)) .dw_fetch_max_spread("dw_publish")
	for (f in behind) {
		limit <- .dw_fetch_max_age(f$api, "dw_publish")
		if (!is.na(f$age_days) && !is.na(limit) && f$age_days > limit) {
			judge("FETCH_OLD", sprintf("the frozen fetch %s/%s behind %s is %d days old, and the project's limit for %s is %s", f$api, f$fetch_key, file, f$age_days, f$api, format(limit, digits = 15, scientific = FALSE)))
		}
	}
	for (a in unique(vapply(behind, `[[`, "", "api"))) {
		apart <- .dw_fetch_spread(Filter(function(f) identical(f$api, a), behind))
		if (!is.null(apart) && apart$days > spread) {
			judge("FETCH_DATES_MIXED", sprintf("the frozen fetches of %s behind %s were made %d days apart (%s)", a, file, apart$days, apart$text))
		}
	}
	review <- .dw_publish_review(at, sha)
	codes <- unique(vapply(problems, `[[`, "", "code"))
	list(file = at$key, folder = at$folder, manifest = manifest, decision = if (length(problems)) "stopped" else "ready",
	     codes = codes[order(match(codes, .dw_publish_order))],
	     sha256 = sha, record_describes_file = describes,
	     produced_by = .dw_str1(rec$user), produced_at = if (is.na(written)) .dw_str1(rec$written_at) else .dw_iso(written),
	     produced_with = { t <- paste(tool[nzchar(tool)], collapse = ", "); if (nzchar(t)) t else NA_character_ },
	     review = review$status, reviewed_by = review$reviewer,
	     teams = teams, z = z, same = same, inputs_named = look$state != "no inputs",
	     fetches = if (look$state %in% c("no inputs", "checked")) behind else NA,
	     acknowledged = accepted, problems = problems)
}

# SharePoint changes an Office file when it is uploaded, with no change to its
# data, so another SHA-256 than the record's says nothing about such a file,
# unless the record has the checksum of a workbook's content.
.dw_publish_office <- function(file) grepl("[.](xls[xmb]?|doc[xm]?|ppt[xm]?)$", file, ignore.case = TRUE)

# The order of the codes: the one that stops the call is the first.
.dw_publish_order <- c("PUBLISH_NOT_CHECKED", "PUBLISH_FILE_MISSING", "PUBLISH_RECORD_MISSING", "PUBLISH_COPIES_DIFFER",
                       "PUBLISH_RECORD_DIFFERS", "PUBLISH_MANIFEST_MISSING", "PUBLISH_MANIFEST_DIFFERS", "FETCH_OLD", "FETCH_DATES_MIXED")
# The codes that `acknowledge` can accept.
.dw_publish_accept <- c("FETCH_OLD", "FETCH_DATES_MIXED")

#' What the review file says about the file
#' @keywords internal
#' @noRd
.dw_publish_review <- function(at, sha) {
	none <- list(status = "no review found", reviewer = NA_character_)
	if (!isTRUE(at$wrk) || !exists(".dw_review_read", mode = "function")) return(none)
	dir <- suppressWarnings(.dw_quiet(.dw_records_dir()))
	if (is.null(dir)) return(none)
	e <- .dw_review_read(file.path(dir, at$folder, "review.yml"))[[at$key]]
	if (is.null(e)) return(none)
	was <- tolower(.dw_str1(e$deposited$sha256))
	if (!is.na(sha) && !identical(was, sha)) return(list(status = "of another version", reviewer = e$reviewer))
	list(status = e$status, reviewer = e$reviewer)
}

#' Keep the check, and write the folder's report from all that are kept
#'
#' @return The report's path, or `NULL` without a records folder.
#' @keywords internal
#' @noRd
.dw_publish_keep <- function(check, call) {
	dir <- if (exists(".dw_records_dir", mode = "function")) .dw_records_dir("dw_publish", "publication record")
	if (is.null(dir)) return(NULL)
	null <- function(x) if (is.null(x) || is.na(x)) NULL else x
	record <- list(format = "dw_publish.record/1", file = check$file, folder = check$folder, decision = check$decision,
	               codes = I(check$codes), indicator = call$indicator, vintage = call$vintage, sector = call$sector,
	               endpoint = call$endpoint, dry_run = call$dry_run, submitted = FALSE,
	               checked_by = .dw_current_user(), checked_at = .dw_now_iso(), written_with = .dw_written_with(),
	               sha256 = null(check$sha256), record_describes_file = check$record_describes_file,
	               produced_by = null(check$produced_by), produced_at = null(check$produced_at),
	               produced_with = null(check$produced_with), review = check$review, reviewed_by = null(check$reviewed_by),
	               teams = check$teams, z = check$z, same = check$same, inputs_named = check$inputs_named,
	               fetches = if (is.list(check$fetches)) lapply(check$fetches, function(f) f[!vapply(f, is.na, NA)]) else NA,
	               acknowledged = check$acknowledged, problems = check$problems)
	m <- check$manifest
	if (!is.null(m)) record$manifest <- list(status = m$status, branch = null(m$branch), commit = null(m$commit))
	put <- function(file, text) {
		dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
		writeBin(charToRaw(enc2utf8(text)), file)
	}
	base <- file.path(dir, check$folder)
	put(file.path(base, "publish", paste0(check$file, ".json")),
	    paste0(jsonlite::toJSON(record, auto_unbox = TRUE, pretty = 2, null = "null"), "\n"))
	kept <- sort(list.files(file.path(base, "publish"), pattern = "[.]json$", recursive = TRUE), method = "radix")
	records <- lapply(file.path(base, "publish", kept), function(f) tryCatch(jsonlite::read_json(f), error = function(e) NULL))
	records <- Filter(function(r) is.list(r) && identical(r$format, "dw_publish.record/1"), records)
	report <- file.path(base, "report_publisher.md")
	reads <- .dw_reads_section(.dw_reads_read(file.path(base, "reads.yml")), "publisher")
	put(report, paste0(paste(c(.dw_publish_report(check$folder, records), reads), collapse = "\n"), "\n"))
	report
}

#' The lines of the publisher's report
#'
#' Made from the publication records of a folder and nothing else.
#' @keywords internal
#' @noRd
.dw_publish_report <- function(folder, records) {
	s <- function(r, k) { x <- .dw_str1(r[[k]]); if (is.na(x)) "" else x }
	of <- function(k) vapply(records, s, "", k = k)
	some <- function(x) if (is.null(x)) character(0) else sort(unique(x[nzchar(x)]), method = "radix")
	who <- function(names, times, none) {
		if (!length(some(names))) return(none)
		t <- some(times)
		paste(c(paste(some(names), collapse = ", "), if (length(t)) t[length(t)]), collapse = ", ")
	}
	stopped <- some(unlist(lapply(records, function(r) unlist(r$codes))))
	stopped <- .dw_publish_order[.dw_publish_order %in% stopped]
	made <- some(of("produced_with"))
	out <- c(paste("# Publisher's report:", folder), "",
	         paste0("> - **Produced by:** ", paste(c(who(of("produced_by"), of("produced_at"), "not recorded"), made), collapse = ", ")),
	         paste0("> - **Reviewed by:** ", who(of("reviewed_by"), character(0), "no review found")),
	         paste0("> - **Checked by:** ", who(of("checked_by"), of("checked_at"), "not recorded")),
	         "> - **Mode:** publisher", "",
	         paste0("**Decision:** ", if (length(stopped)) paste("stopped:", paste(stopped, collapse = ", ")) else "ready"), "",
	         "**Script rerun:** no (the check reads the two places)", "",
	         "| File | Checksum | File on Teams | Record on Teams | File on Z: | Record on Z: | Same |",
	         "|---|---|---|---|---|---|---|")
	cell <- function(x) gsub("|", "\\|", x, fixed = TRUE)
	for (r in records) out <- c(out, sprintf("| %s | %s | %s | %s | %s | %s | %s |", cell(s(r, "file")),
		if (nzchar(s(r, "sha256"))) substr(s(r, "sha256"), 1, 12) else "not known",
		s(r$teams, "file"), s(r$teams, "record"), s(r$z, "file"), s(r$z, "record"), s(r, "same")))
	out <- c(out, "", "## Review", "")
	for (r in records) out <- c(out, sprintf("- %s: %s%s", s(r, "file"), s(r, "review"),
		if (nzchar(s(r, "reviewed_by"))) paste0(", by ", s(r, "reviewed_by")) else ""))
	odd <- Filter(function(r) identical(s(r, "record_describes_file"), "no"), records)
	if (length(odd)) {
		out <- c(out, "", "## Records that do not describe their file", "")
		for (r in odd) out <- c(out, sprintf("- %s: its record has another SHA-256%s.", s(r, "file"),
			if (.dw_publish_office(s(r, "file")) && !"PUBLISH_RECORD_DIFFERS" %in% unlist(r$codes)) "; SharePoint changes an Office file on upload, so this does not stop it" else ", so the file was changed after it was saved"))
	}
	if (any(vapply(records, function(r) is.list(r$manifest), NA))) {
		out <- c(out, "", "## Manifests in Git", "")
		for (r in records) if (is.list(r$manifest)) {
			on <- c(if (nzchar(s(r$manifest, "branch"))) paste("branch", s(r$manifest, "branch")), if (nzchar(s(r$manifest, "commit"))) paste("commit", substr(s(r$manifest, "commit"), 1, 8)))
			out <- c(out, sprintf("- %s: %s.", s(r, "file"), paste(c(s(r$manifest, "status"), on), collapse = ", ")))
		}
	}
	out <- c(out, "", "## Frozen fetches behind the files", "")
	for (r in records) {
		if (!length(r$fetches)) {
			out <- c(out, sprintf("- %s: %s.", s(r, "file"), if (!isTRUE(r$inputs_named)) "not known, its record names no inputs"
			                                                         else if (is.null(r$fetches)) "not known, the deposit's raw data folder was not found"
			                                                         else "none among the inputs its record names"))
		}
		for (f in r$fetches) out <- c(out, sprintf("- %s: %s/%s, %s.", s(r, "file"), s(f, "api"), s(f, "fetch_key"),
			if (is.null(f$age_days)) "fetch time not known" else sprintf("fetched at %s, %d days old", s(f, "fetched_at"), as.integer(f$age_days))))
	}
	if (any(vapply(records, function(r) length(r$acknowledged) > 0L, NA))) {
		out <- c(out, "", "## Accepted by the publisher", "")
		for (r in records) for (p in r$acknowledged) out <- c(out, sprintf("- %s: %s. Accepted by %s, %s.", s(p, "code"), s(p, "text"), s(r, "checked_by"), s(r, "checked_at")))
	}
	out <- c(out, "", "## Submitted", "")
	for (r in records) out <- c(out, sprintf("- %s: %s; indicator %s, vintage %s, sector %s, endpoint %s", s(r, "file"),
		if (isTRUE(r$submitted)) "submitted" else if (identical(s(r, "decision"), "ready")) "not submitted (dry run)" else "not submitted (stopped)",
		s(r, "indicator"), s(r, "vintage"), s(r, "sector"), s(r, "endpoint")))
	out <- c(out, "", "## What stops it, and who can settle it", "")
	n <- length(out)
	for (r in records) for (p in r$problems) out <- c(out, sprintf("- %s: %s. Who can settle it: %s.", s(p, "code"), s(p, "text"), s(p, "who")))
	if (length(out) == n) out <- c(out, "Nothing.")
	out
}

#' Say what the check found: a stop for a publisher, warnings for a producer
#' @keywords internal
#' @noRd
.dw_publish_say <- function(check, path, publisher, report = NULL) {
	for (code in check$codes) {
		# A publisher's stop names everything, so that one call is enough.
		p <- Filter(function(x) publisher || identical(x$code, code), check$problems)
		text <- paste0(paste(vapply(p, `[[`, "", "text"), collapse = "; "), ".")
		who <- paste(unique(vapply(p, `[[`, "", "who")), collapse = "; ")
		why <- if (code %in% .dw_publish_accept) "a frozen fetch never expires, so whether data of that age can go out is for a person to say."
		       else "a file is published only when the deposit and Z: hold the same file and the same record, and the record is that file's."
		fix <- paste0(who, " can settle it.", if (publisher && code %in% .dw_publish_accept) sprintf(" To accept it: acknowledge = c(%s).", paste0('"', check$codes, '"', collapse = ", ")), if (is.null(report)) "" else paste0(" The report is ", report, "."))
		if (publisher) {
			.dw_stop(code, sprintf("[cso_toolkit.dw_publish] Not published: %s\n  Why: %s\n  Fix: %s", text, why, fix), path = path)
		}
		.dw_warn(code, "dw_publish", paste("A publisher's session would stop here:", text), why = why, fix = fix, path = path)
	}
}
