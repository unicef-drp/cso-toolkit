# ============================================================================
# dw_review.R -- what a reviewer's dw_save() says about the deposit
#
# In reviewer mode dw_save() writes to the sandbox, never to the deposit. It
# then checks the file it wrote against the deposited file of the same place:
#
#   same            the two files have the same bytes;
#   same rows       the bytes differ, the rows and the columns do not (the
#                   rows compared by key);
#   differs         the bytes differ, and the rows or the columns differ, or
#                   the rows were not compared;
#   not deposited   the deposit has no such file;
#   not checked     the file could not be checked here: the deposit's folder
#                   is not on this machine (a library that is not synced),
#                   or the deposited file has no provenance record and could
#                   not be hashed (too large, or unreadable), or its record
#                   holds no SHA-256 and the file is not there.
#
# The deposited file is not read when it has a provenance record
# (<file>.provenance.json, which dw_save() writes beside every file it
# deposits): the record holds its SHA-256, its rows, its key columns and the
# user who deposited it.
#
# When the project profile sets `dw_records_dir`, each check is also written
# into a review file, <dw_records_dir>/<folder>/review.yml, one per folder of
# the working data, one entry per file. It is beside the folder's other
# records: dw_run() keeps each run's log and reports in
# <dw_records_dir>/<folder>/runs/, with a copy of this file as the run left
# it. The only date in the file is the deposit's, and it holds no path, so a
# rerun with the same result leaves it byte for byte as it was. It names the
# producer (from the deposit's record) and the reviewer (the user of the
# session) of each file. It covers the parts of the folder its entries are in
# (a vintage's subfolder, or `.` for the folder's own files): the deposited
# files of those parts that were not rerun are listed (`not_rerun`), and the
# deposit's other parts too (`not_covered`). An entry stays while its file is
# in the sandbox. The reviewer's report, report_reviewer.md, is made from its
# entries, beside it, and says when the review was made.
#
# The same check and the same file in Python (dw_review.py) and Stata
# (_dw_review.ado); parity case review_file.
# ============================================================================

.dw_review_statuses <- c("same", "same rows", "differs", "not deposited", "not checked")

#' Where a sandbox file's deposited counterpart is
#'
#' @return `NULL` when `path` is not under a sandbox root that has a canonical
#'   root of its own; else a list: `ref` (the deposited path), `root`
#'   (`"wrk"` or `"raw"`), `canon_root` (the canonical root), `canon_folder`,
#'   `sandbox_folder` (the same folder in the sandbox), `folder` (the first
#'   folder under the root, or `"_root"`) and `key` (the path under that
#'   folder).
#' @keywords internal
#' @noRd
.dw_review_target <- function(path) {
	pn <- .normalize_for_comparison(path)
	roots <- list(wrk = c(.try_get("teamsWrkData"), .try_get("teamsWrkDataCanonical")),
	              raw = c(.try_get("teamsRawData"), .try_get("teamsRawDataCanonical")))
	for (root in names(roots)) {
		local <- roots[[root]][1]; canon <- roots[[root]][2]
		if (is.na(local) || !nzchar(local) || is.na(canon) || !nzchar(canon)) next
		ln <- .dw_path_form(local)
		cn <- .dw_path_form(canon)
		rel <- .dw_rel_under(pn, ln)
		if (identical(.dw_rel_under(ln, cn), "") || is.na(rel) || !nzchar(rel)) next
		parts <- strsplit(rel, "/", fixed = TRUE)[[1]]
		one <- length(parts) == 1L
		return(list(ref = file.path(cn, rel), root = root, canon_root = cn,
		            canon_folder = if (one) cn else file.path(cn, parts[1]),
		            sandbox_folder = if (one) ln else file.path(ln, parts[1]),
		            folder = if (one) "_root" else parts[1],
		            key = if (one) rel else paste(parts[-1], collapse = "/")))
	}
	NULL
}

#' A sidecar's field as one non-empty string, or `NA`
#' @keywords internal
#' @noRd
.dw_review_str <- function(x) {
	if (is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)) x else NA_character_
}

#' A row count as one whole number, or `NA`
#' @keywords internal
#' @noRd
.dw_review_int <- function(x) {
	if (is.numeric(x) && length(x) == 1L && !is.na(x) && x >= 0 && x == floor(x)) as.numeric(x) else NA_real_
}

#' Check the file a reviewer's dw_save() wrote against the deposit
#'
#' @param path The file just written, in the sandbox.
#' @param rows Its rows, or `NA` when it is not a table.
#' @param isid The key columns given to `dw_save()`, or `NULL`.
#' @param sha The SHA-256 this save computed for the file, or `NULL`: the
#'   file is then read to hash it.
#' @return `NULL` when there is nothing to check against (no canonical root
#'   for this path, or no `digest` package); else the record: `folder`,
#'   `key`, `root`, `status`, `producer`, `reviewer`, `deposited` and
#'   `reviewed` (each `sha256` and `rows`), `rows` (`added`, `removed`,
#'   `changed`) when the rows were compared, and `columns` (`added`,
#'   `removed`) when the two files do not have the same columns.
#' @keywords internal
#' @noRd
.dw_review_check <- function(path, rows = NA_real_, isid = NULL, d = FALSE, sha = NULL) {
	target <- .dw_review_target(path)
	if (is.null(target) || !requireNamespace("digest", quietly = TRUE)) return(NULL)
	ref <- target$ref
	# The provenance record beside a file. Read here, not with
	# dw_provenance_read(), so that this file needs only zzz.R and dw_io.R.
	side <- function(p) {
		f <- paste0(p, ".provenance.json")
		if (!file.exists(f) || !requireNamespace("jsonlite", quietly = TRUE)) return(NULL)
		tryCatch(if (!.dw_made_by_read(f)) jsonlite::read_json(f, simplifyVector = TRUE), error = function(e) NULL)
	}
	# The hash of the file just written: the one this save computed, else its
	# bytes are read. Never the record beside it, which an earlier save leaves
	# in place when this one writes none (provenance = FALSE, or a record that
	# could not be written).
	cur_sha <- .dw_review_str(sha)
	if (is.na(cur_sha)) cur_sha <- .dw_sha256_file(path)
	# `why` and `canon_root` are for the line dw_save() says, and
	# `sandbox_folder` for the review file's entries; the file keeps none of them.
	rec <- list(folder = target$folder, key = target$key, root = target$root, canon_folder = target$canon_folder,
	            sandbox_folder = target$sandbox_folder,
	            canon_root = target$canon_root, status = "not deposited", why = NA_character_,
	            producer = NA_character_, reviewer = .dw_review_str(.dw_current_user()),
	            deposited = list(sha256 = NA_character_, rows = NA_real_, at = NA_character_),
	            reviewed = list(sha256 = tolower(cur_sha), rows = .dw_review_int(rows)), rows = NULL, columns = NULL)
	# The deposit's own folder is not on this machine (a library that is not
	# synced): nothing here says whether the file was deposited.
	if (!dir.exists(target$canon_root)) {
		rec$status <- "not checked"; rec$why <- "no deposit"
		return(rec)
	}
	dep <- side(ref)
	if (!file.exists(ref) && is.null(dep)) return(rec)

	rec$producer <- .dw_review_str(dep$user)
	rec$deposited$rows <- .dw_review_int(dep$schema$rows)
	rec$deposited$at <- .dw_review_str(dep$written_at)
	ref_sha <- .dw_review_str(dep$sha256)
	if (is.na(ref_sha) && !file.exists(ref)) {
		rec$why <- "no file"
	} else if (is.na(ref_sha) && file.size(ref) > getOption("dw.review_hash_max", 2^30)) {
		rec$why <- "too large"
	} else if (is.na(ref_sha)) {
		# No record of the deposited file: its bytes are read to hash them.
		ref_sha <- tryCatch(.dw_sha256_file(ref), error = function(e) NA_character_)
		if (is.na(ref_sha)) rec$why <- "unreadable"
	}
	.dw_dbg("dw_save", "review: reference ", ref, " | record ", if (is.null(dep)) "none" else "read", d = d)
	if (is.na(ref_sha)) { rec$status <- "not checked"; return(rec) }
	rec$deposited$sha256 <- tolower(ref_sha)
	if (identical(rec$deposited$sha256, rec$reviewed$sha256)) { rec$status <- "same"; return(rec) }

	# The bytes differ. The rows may still be the same (another order of rows,
	# another way of writing a number): compare them by key when that is cheap.
	rec$status <- "differs"
	keys <- if (length(isid)) as.character(isid) else as.character(unlist(dep$isid))
	ext <- tolower(tools::file_ext(path))
	small <- file.exists(ref) &&
		max(file.size(path), file.size(ref)) <= getOption("dw.review_compare_max", 200 * 1024^2)
	# A .dta holds the time it was written, so two saves of the same data never
	# have the same bytes: its rows are compared too, as in Stata.
	if (length(keys) && small && ext %in% c("csv", "tsv", "txt", "dta") &&
	    (ext != "dta" || requireNamespace("haven", quietly = TRUE)) &&
	    requireNamespace("data.table", quietly = TRUE) && requireNamespace("dplyr", quietly = TRUE)) {
		s <- tryCatch(.dw_quiet({
			# The file just written is read where it is, not through dw_use(): in
			# reviewer mode dw_use() reads a sandbox path from the deposit.
			cur <- if (identical(ext, "dta")) haven::read_dta(path) else data.table::fread(path, showProgress = FALSE)
			# stage = FALSE: with dw_autostage on, dw_use() would stage the
			# deposit into the sandbox, where the file just written is.
			old <- .dw_unlisted(dw_use(ref, verify_z = FALSE, stage = FALSE, verbose = FALSE, debug = FALSE))
			# dw_compare() compares the columns the two have in common: a column
			# that only one of them has is counted here.
			c(as.list(dw_compare(cur, old, by = keys, label = basename(path), verbose = FALSE, debug = FALSE)$summary),
			  list(cols_added = length(setdiff(names(cur), names(old))), cols_removed = length(setdiff(names(old), names(cur)))))
		}), error = function(e) NULL)
		if (!is.null(s)) {
			rec$rows <- list(added = as.numeric(s$added), removed = as.numeric(s$removed),
			                 changed = as.numeric(s$changed))
			if (s$cols_added || s$cols_removed) {
				rec$columns <- list(added = as.numeric(s$cols_added), removed = as.numeric(s$cols_removed))
			} else if (!rec$rows$added && !rec$rows$removed && !rec$rows$changed) rec$status <- "same rows"
		}
	}
	rec
}

#' The one line dw_save() says about a check
#' @keywords internal
#' @noRd
.dw_review_line <- function(rec) {
	who <- if (is.na(rec$producer)) "" else sprintf(" (deposited by %s)", rec$producer)
	file <- if (identical(rec$folder, "_root")) rec$key else paste(rec$folder, rec$key, sep = "/")
	switch(rec$status,
		"same" = sprintf("review: %s is the same as the deposit, byte for byte%s", file, who),
		"same rows" = sprintf("review: %s has the same rows as the deposit; the bytes differ%s", file, who),
		"differs" = if (is.null(rec$rows)) {
			sprintf("review: %s DIFFERS from the deposit; the rows were not compared%s", file, who)
		} else {
			sprintf("review: %s DIFFERS from the deposit: %s rows added, %s removed, %s changed%s%s", file,
			        format(rec$rows$added, scientific = FALSE), format(rec$rows$removed, scientific = FALSE),
			        format(rec$rows$changed, scientific = FALSE),
			        if (is.null(rec$columns)) "" else sprintf("; %s columns added, %s removed",
			                                                  format(rec$columns$added, scientific = FALSE),
			                                                  format(rec$columns$removed, scientific = FALSE)), who)
		},
		"not deposited" = sprintf("review: %s is not in the deposit, so there is nothing to compare it with", file),
		sprintf("review: %s was NOT CHECKED: %s", file, switch(
			if (is.null(rec$why) || is.na(rec$why)) "too large" else rec$why,
			"no deposit" = sprintf("the deposit's folder %s is not on this machine (is that library synced?), so nothing says whether the file was deposited",
			                       rec$canon_root),
			"no file" = "the deposit's provenance record of it holds no SHA-256, and the file is not there to hash",
			"unreadable" = "the deposit has no provenance record of it, and the file could not be read to hash it",
			"the deposit has no provenance record of it and the file is too large to hash (options(dw.review_hash_max = Inf) hashes it)")))
}

# ---------------------------------------------------------------------------
# The copy on Z:
# ---------------------------------------------------------------------------
# Z: is the mirror of the deposit. When a reviewer's run gives a deposited
# file again (`same` or `same rows`), the check also looks at the file's place
# on Z: (the same path below the other root, .dw_two_places()):
#
#   same            Z: has the same file and the same record;
#   filled          the same, and a review put it there: the record on Z: has
#                   the block `z_copy`, which says who, when and why;
#   differs         Z: has another file or another record. Nothing is replaced:
#                   the producer settles it;
#   missing         the file is not on Z:, and was not added (`fill_z` is
#                   "none", or the copy failed);
#   no record       the same file without its record, which was not added;
#   not checked     Z: is not connected, a file could not be read, or the file
#                   was not reproduced;
#   no Z:           the profile names no Z:, or the file has no place there.
#
# What is added is the deposit's file and record, never the reviewer's own.
# The mark `z_copy` is added to the record's text on Z: only; the producer's
# fields keep their bytes. The check replaces nothing on Z:, and nothing is
# written to the deposit. The verdict of the review does not depend on Z:.
# Only dw_replace_z() replaces a copy on Z:, for the one file it is given (#680).

.dw_z_statuses <- c("same", "filled", "differs", "missing", "no record", "not checked", "no Z:")

#' Copy a file to a place that has none, and check the copy
#'
#' Under another name first. Stops when the copy is not the file, or when a
#' file appeared at the place meanwhile.
#' @keywords internal
#' @noRd
.dw_z_put <- function(from, to, sha) {
	dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
	tmp <- paste0(to, ".", Sys.getpid(), ".tmp")
	on.exit(unlink(tmp), add = TRUE)
	ok <- tryCatch(file.copy(from, tmp, overwrite = TRUE, copy.date = TRUE), warning = function(w) FALSE, error = function(e) FALSE)
	if (!isTRUE(ok)) stop("the copy could not be written", call. = FALSE)
	if (!identical(tolower(.dw_sha256_file(tmp)), sha)) stop("the copy is not the same as the file", call. = FALSE)
	if (file.exists(to)) stop("another file appeared there meanwhile", call. = FALSE)
	if (!isTRUE(tryCatch(file.rename(tmp, to), warning = function(w) FALSE, error = function(e) FALSE))) {
		stop("the copy could not be given its name", call. = FALSE)
	}
	invisible(to)
}

#' The mark of a copy that a review adds to Z:
#' @keywords internal
#' @noRd
.dw_z_mark <- function(fn, file, sha, reason, review, reviewed_sha) {
	commit <- .dw_str1(.try_get("repoCommit"))
	project <- .dw_str1(.try_get("projectFolder"))
	if (is.na(commit)) commit <- .dw_git_info(file.path(if (is.na(project)) getwd() else project, ".git"))$commit
	run <- Sys.getenv("CSO_RUN_DIR", unset = "")
	list(what = "copied to Z: by a reviewer", reason = reason, copied_by = .dw_current_user(), copied_at = .dw_now_iso(),
	     dw_mode = .dw_str1(.try_get("dw_mode")), agent = identical(Sys.getenv("CLAUDE_CODE_CHILD_SESSION"), "1"),
	     copied_from = "Teams folder", file = file, sha256 = sha, review = review, reviewed_sha256 = reviewed_sha,
	     code_commit = commit, run = if (nzchar(run)) basename(run) else NA_character_, method = fn,
	     written_with = .dw_written_with())
}

#' Look at a file's place on Z:, and add the file if it is not there
#'
#' @param fn The function that checked the file, for the messages and the mark.
#' @param path The file just written, in the sandbox, or the file just read.
#' @param review `"same"` or `"same rows"`: what the check found; `"not
#'   reproduced"` for a file that the run only read.
#' @param reviewed_sha The SHA-256 of the reviewer's own file, or `NA`.
#' @param fill `.dw_fill_z()`.
#' @return List: `status` (one of `.dw_z_statuses`) and `filled_by`, who put
#'   the copy there, or `NA`. Never stops.
#' @keywords internal
#' @noRd
.dw_z_check <- function(fn, path, review, reviewed_sha, fill) {
	out <- function(status, by = NA_character_) list(status = status, filled_by = by)
	because <- if (identical(review, "not reproduced")) "the run only read the file, and dw_fill_z is all" else "the run reproduces the file"
	at <- .dw_two_places(path)
	if (identical(at$z_state, "none") || is.na(at$teams)) return(out("no Z:"))
	if (!identical(at$z_state, "here")) return(out("not checked"))
	if (is.na(at$z)) return(out("no Z:"))
	side <- function(p) paste0(p, ".provenance.json")
	hash <- function(p) tryCatch(tolower(.dw_sha256_file(p)), error = function(e) NA_character_)
	text <- function(p) tryCatch(enc2utf8(`Encoding<-`(rawToChar(readBin(p, "raw", n = file.size(p))), "UTF-8")), error = function(e) NA_character_)
	read <- function(p) { t <- text(p); if (is.na(t)) NULL else tryCatch(jsonlite::fromJSON(t, simplifyVector = FALSE), error = function(e) NULL) }
	name <- if (identical(at$folder, "_root")) at$key else paste(at$folder, at$key, sep = "/")
	differs <- function(what) {
		.dw_warn("REVIEW_Z_DIFFERS", fn, path = at$z, message = sprintf("%s: %s.", name, what),
			why = "Z: is the mirror of the deposit, and a review replaces nothing there by itself.",
			fix = "ask the producer which one is right; saving the file again with overwrite writes both places. If the deposit has the newer one, dw_replace_z() replaces the copy on Z:.")
		out("differs")
	}
	if (!file.exists(at$teams)) return(out("not checked"))
	big <- file.size(at$teams) > getOption("dw.review_hash_max", 2^30)
	has <- file.exists(at$z); has_side <- file.exists(side(at$z)); dep_side <- file.exists(side(at$teams))
	sha <- NA_character_
	if (has) {
		# SharePoint changes the size of an Excel file on upload, and not its content.
		workbook <- .dw_is_workbook(at$z)
		if (!identical(file.size(at$teams), file.size(at$z)) && !workbook) return(differs("Z: has a different file"))
		if (big) return(out("not checked"))
		sha <- hash(at$teams); other <- hash(at$z)
		if (is.na(sha) || is.na(other)) return(out("not checked"))
		if (!identical(sha, other) && !(workbook && .dw_same_record(at$teams, at$z))) return(differs("Z: has a different file"))
		if (has_side) {
			z_rec <- read(side(at$z))
			by <- .dw_str1(z_rec$z_copy$copied_by)
			ok <- if (dep_side) identical(text(side(at$teams)), text(side(at$z))) || .dw_same_record(side(at$teams), side(at$z))
			      else identical(names(z_rec), "z_copy")
			if (!ok) return(differs("Z: has the file with a different record"))
			return(if (is.list(z_rec$z_copy)) out("filled", by) else out("same"))
		}
		if (!dep_side) return(out("same"))
	} else if (has_side) {
		return(differs("Z: has a record of the file but not the file"))
	}
	lacks <- function() if (file.exists(at$z)) "no record" else "missing"
	if (identical(fill, "none")) return(out(lacks()))

	why <- tryCatch({
		if (big) stop("the file is too large to check the copy (options(dw.review_hash_max = Inf) allows it)", call. = FALSE)
		if (is.na(sha)) sha <- hash(at$teams)
		if (is.na(sha)) stop("the deposit's file could not be read", call. = FALSE)
		rec <- if (dep_side) text(side(at$teams)) else "{\n}\n"
		fits <- if (dep_side) .dw_fits_record(at$teams, read(side(at$teams)), sha) else "not known"
		# The review may have trusted the record: the copy is of the file itself.
		if (fits == "no" || (identical(review, "same") && !identical(tolower(reviewed_sha), sha))) {
			stop("the deposit's file is not the one its record describes", call. = FALSE)
		}
		rel <- .dw_rel_under(at$teams, .dw_str1(.try_get("teamsFolderCanonical")))
		mark <- .dw_z_mark(fn, rel, sha, if (has) "record not found on Z:" else "not found on Z:", review, reviewed_sha)
		new <- if (is.na(rec)) NULL else .dw_json_add(rec, "z_copy", mark)
		if (is.null(new)) stop("the deposit's record of the file could not be read", call. = FALSE)
		tmp <- tempfile("dw_z_", fileext = ".json")
		on.exit(unlink(tmp), add = TRUE)
		writeBin(charToRaw(enc2utf8(new)), tmp)
		if (!has) .dw_z_put(at$teams, at$z, sha)
		.dw_z_put(tmp, side(at$z), hash(tmp))
		NULL
	}, error = function(e) conditionMessage(e))
	if (is.null(why)) {
		.dw_warn("REVIEW_Z_FILLED", fn, path = at$z,
			message = sprintf("%s was not on Z:, so this review added the deposit's %s.", if (has) paste("The record of", name) else name,
			                  if (has) "record" else "copy and its record"),
			why = paste0(because, "; a file is published only when the deposit and Z: both have it."),
			fix = "nothing; the record on Z: says who added it. Set dw_fill_z to none for a run that must add nothing.")
		return(out("filled", .dw_current_user()))
	}
	.dw_warn("REVIEW_Z_NOT_FILLED", fn, path = at$z,
		message = sprintf("%s is not complete on Z:, and could not be added: %s.", name, why),
		why = paste0(because, "; a file is published only when the deposit and Z: both have it and its record."),
		fix = "check that Z: can be written to and call again, or ask the producer to save the file again.")
	out(lacks())
}

#' Replace an old copy on Z: with the deposit's file
#'
#' For a reviewer, when the producer saved a new version of a file and could
#' not reach Z:, so that Z: still has the old one. Replaces the copy of the one
#' file that the call names, and its record, with those of the deposit
#' (Teams). A review replaces nothing on Z: by itself; this call is the only
#' way, and it never takes a folder.
#'
#' The old copy and its record are kept beside it, in `_superseded`. The new
#' record on Z: is the producer's, with the block `z_copy`, which says who
#' replaced the copy, when and why, and where the old one is. Nothing is
#' written to the deposit.
#'
#' @section When it replaces:
#' The deposit's file must have the producer's record, be the one that this
#' record describes, and be newer than the copy on Z:. The dates are those
#' that the toolkit wrote, never those of the files, which copying can change:
#'
#' - the date in the producer's record on Z:, when that record describes the
#'   copy;
#' - else the date in the mark `z_copy`, when a reviewer's run put the copy
#'   there and it has not changed since;
#' - else there is no date. The call stops (`REVIEW_Z_NO_DATE`) and shows the
#'   size, the time and the SHA-256 of both files. Compare them, and call
#'   again with `no_record = TRUE` if the deposit has the right one.
#'
#' Any other case stops with `REVIEW_Z_NOT_REPLACED` and leaves Z: as it was,
#' also with `no_record = TRUE`. So does a file whose original is kept on Z:.
#'
#' @param path Character. One file, by its path in the sandbox, on Teams or on
#'   Z:.
#' @param ... Not used. Only `path` is read by position.
#' @param no_record Logical. `TRUE` replaces a copy that has neither a record
#'   nor a mark to compare dates with. It does not let a call replace a copy
#'   that is newer. Default `FALSE`.
#' @param dry_run Logical. `TRUE` only says what would be done. Default `FALSE`.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return Invisibly, a list: `file` (the path below the deposit's folder),
#'   `status` (`same`, when Z: has the deposit's file and record already, or
#'   `replaced`), `reason` (why it was replaced), `deposit_at` and `z_at` (the
#'   two dates compared) and `kept_as` (the old copy, from the file's folder).
#'   What does not apply is `NA`.
#'
#' @examples
#' # A deposit and Z:, in temporary folders. Z: has the older version.
#' teams <- tempfile("teams_"); z <- tempfile("z_")
#' put <- function(root, v, at) {
#'   f <- file.path(root, "wrk/ed/a.csv")
#'   dir.create(dirname(f), recursive = TRUE)
#'   writeLines(c("id,v", paste0("1,", v)), f)
#'   writeLines(sprintf('{"user": "ana", "written_at": "%s", "sha256": "%s"}', at,
#'     digest::digest(file = f, algo = "sha256")), paste0(f, ".provenance.json"))
#' }
#' put(teams, 2, "2026-12-30T10:00:00Z")
#' put(z, 1, "2026-12-01T10:00:00Z")
#' dw_mode <- "reviewer"; teamsFolderCanonical <- teams; dwZDrive <- z; dw_z_available <- TRUE
#' teamsWrkDataCanonical <- file.path(teams, "wrk")
#'
#' x <- dw_replace_z(file.path(teams, "wrk/ed/a.csv"), verbose = FALSE)
#' x$status
#' readLines(file.path(z, "wrk/ed/a.csv"))
#' rm(dw_mode, teamsFolderCanonical, dwZDrive, dw_z_available, teamsWrkDataCanonical)
#' @seealso [dw_save()] and [dw_use()], whose `fill_z` adds a file that Z:
#'   lacks; [dw_sync_places()] for a producer.
#' @family io
#' @export
dw_replace_z <- function(path, ..., no_record = FALSE, dry_run = FALSE, verbose = NULL, debug = NULL) {
	fn <- "dw_replace_z"
	.dw_dots_named(fn, substitute(list(...)), "no_record = TRUE")
	if (...length()) stop(sprintf("[cso_toolkit.%s] Unknown argument: %s.\n Fix: use no_record or dry_run.", fn, paste(...names(), collapse = ", ")), call. = FALSE)
	v <- .dw_vd(verbose, debug)$v
	plain <- function(what, why, fix) stop(sprintf("[cso_toolkit.%s] %s\n Why: %s\n Fix: %s", fn, what, why, fix), call. = FALSE)
	if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path)) {
		plain("`path` must be one file.", "a copy on Z: is replaced for one file at a time.", "pass the path of the file, such as file.path(teamsWrkData, \"ed/a.csv\").")
	}
	mode <- .dw_mode(fn)
	if (!identical(mode, "reviewer")) .dw_stop("WRITE_NOT_ALLOWED", sprintf(
		"[cso_toolkit.%s] Only a reviewer's session does this, and %s.\n Why: a producer's save writes both places, and a publisher writes no data.\n Fix: as the producer, save the file again with overwrite; else run this in a reviewer's session.",
		fn, if (is.na(mode)) "this session has no dw_mode" else sprintf("this one is a %s's", mode)))

	at <- .dw_two_places(path)
	if (is.na(at$teams)) plain(sprintf("%s has no place in the deposit.", path), "the copy on Z: is replaced with the deposit's file.", "give a file of the raw or the working data, by its path in the sandbox, on Teams or on Z:.")
	if (identical(at$z_state, "none")) plain("The profile names no Z:.", "there is no copy to replace.", "set dwZDrive in the profile, and load it again.")
	if (dir.exists(at$teams) || dir.exists(path)) plain(sprintf("%s is a folder.", path), "a copy on Z: is replaced for one file at a time, so that each is looked at.", "name the file.")
	if (!at$deposit || !identical(at$z_state, "here") || is.na(at$z)) .dw_stop("SAVE_PLACE_NOT_REACHED", sprintf(
		"[cso_toolkit.%s] %s cannot be reached, so nothing was replaced.\n Why: the file on Teams and the copy on Z: are compared first.\n Fix: %s, and load the profile again.",
		fn, if (at$deposit) "Z:" else "The Teams folder", if (at$deposit) "connect Z:" else "check that the Teams folder is synchronised on this computer"), path = path)
	name <- .dw_rel_under(at$teams, .dw_str1(.try_get("teamsFolderCanonical")))
	ext <- ".provenance.json"
	side <- function(p) paste0(p, ext)
	if (!file.exists(at$teams)) .dw_stop_not_found(sprintf(
		"[cso_toolkit.%s] The deposit does not have %s.\n Looked in:\n %s\n Fix: check the name, and that the Teams folder is synchronised on this computer.", fn, name, at$teams), path = path)
	# What Z: lacks is added, not replaced.
	lacks <- function(what, fix) .dw_stop_not_found(sprintf(
		"[cso_toolkit.%s] Z: %s, so there is no old copy to replace.\n Looked in:\n %s\n Fix: %s", fn, sprintf(what, name), at$z, fix), path = path)
	if (!file.exists(at$z)) {
		if (file.exists(side(at$z))) lacks("has a record of %s but not the file", "ask the producer to save the file again with overwrite, which writes both places.")
		lacks("does not have %s", "read the file with dw_use(path, fill_z = \"all\"), which adds it to Z: with its record.")
	}

	no <- function(what, why, fix) .dw_stop("REVIEW_Z_NOT_REPLACED", sprintf(
		"[cso_toolkit.%s] The copy of %s on Z: was not replaced: %s.\n Why: %s\n Fix: %s", fn, name, what, why, fix), path = at$z)
	ask <- "ask the producer to save the file again with overwrite, which writes both places."
	sha <- tolower(.dw_sha256_file(at$teams))
	z_sha <- tolower(.dw_sha256_file(at$z))
	rec <- .dw_read_record(at$teams)
	dep_at <- .dw_record_time(rec)
	out <- function(status, reason = NA_character_, z_at = NA_character_, kept_as = NA_character_) list(
		file = name, status = status, reason = reason, deposit_at = dep_at, z_at = z_at, kept_as = kept_as)
	raw <- function(p) if (file.exists(p)) readBin(p, "raw", n = file.size(p))
	same_file <- identical(sha, z_sha) || (.dw_is_workbook(at$z) && .dw_same_record(at$teams, at$z))
	if (same_file && file.exists(side(at$teams)) && !file.exists(side(at$z))) {
		lacks("has the same %s and lacks only its record", "read the file with dw_use(path, fill_z = \"all\"), which adds the record.")
	}
	if (same_file && (identical(raw(side(at$teams)), raw(side(at$z))) || .dw_same_record(side(at$teams), side(at$z)))) {
		.dw_msg(fn, "Z: already has the deposit's ", name, " and its record.", v = v)
		return(invisible(out("same")))
	}

	# The deposit's file: the producer's, the one its record describes, dated.
	if (is.null(rec)) no("the deposit has no record of who saved the file there", "without the producer's record nothing says that the deposit's file is the right one.", ask)
	home <- unlist(rec$places)
	home <- names(home)[home == "original"]
	if (!length(home)) home <- .dw_where(at$teams, fn = fn)$home
	if (identical(home, "z")) no("the project keeps the original of this file on Z:", "the deposit has the copy, so the file on Z: is the one that counts.", ask)
	if (!.dw_fits_record(at$teams, rec, sha) %in% c("yes", "same content")) no("the deposit's file is not the one its record describes", "somebody changed it after it was saved, or it was saved without a checksum.", ask)
	t <- .dw_parse_iso(dep_at)
	if (is.na(t)) no("the deposit's record does not say when the file was saved", "nothing shows that the deposit's file is the newer one.", ask)

	# How old the copy on Z: is.
	z_rec <- .dw_read_record(at$z)
	mark <- .dw_read_record(at$z, made_by_read = TRUE)$z_copy
	z_at <- if (.dw_fits_record(at$z, z_rec, z_sha) %in% c("yes", "same content")) .dw_record_time(z_rec) else NA_character_
	reason <- "older than the deposit's file"
	if (is.na(.dw_parse_iso(z_at))) {
		z_at <- if (is.list(mark) && identical(tolower(.dw_str1(mark$sha256)), z_sha)) .dw_str1(mark$copied_at) else NA_character_
		reason <- "a reviewer's copy, older than the deposit's file"
	}
	if (is.na(.dw_parse_iso(z_at))) {
		z_at <- NA_character_
		reason <- "no record to compare with; the reviewer compared the files"
		if (!isTRUE(no_record)) {
			says <- function(p, sha) sprintf("%s bytes, changed %s, SHA-256 %s", format(file.size(p), scientific = FALSE), .dw_iso(file.mtime(p)), sha)
			.dw_stop("REVIEW_Z_NO_DATE", sprintf(
				"[cso_toolkit.%s] The copy of %s on Z: has no record that says how old it is, so it was not replaced.\n Teams: %s, saved %s.\n Z: %s.\n Why: the copy on Z: may be the newer one, and copying can change the time of a file.\n Fix: compare the two files; if the deposit has the right one, call again with no_record = TRUE.",
				fn, name, says(at$teams, sha), dep_at, says(at$z, z_sha)), path = at$z)
		}
	} else if (t <= .dw_parse_iso(z_at)) no(sprintf("it is not older than the deposit's file (Z: %s, Teams %s)", z_at, dep_at),
		"only an old copy is replaced; the deposit may be the one that is behind.", "ask the producer which one is right; saving the file again with overwrite writes both places.")

	if (isTRUE(dry_run)) {
		.dw_msg(fn, "the copy of ", name, " on Z: would be replaced (", reason, "). Nothing was written (dry_run).", v = v)
		return(invisible(out("replaced", reason, z_at)))
	}
	cannot <- function(path, why) stop(why, call. = FALSE)
	why <- tryCatch({
		.dw_keep_folder(at$z, fail = cannot)
		kept <- .dw_keep_copy(at$z, ext = .dw_download_ext(name), fail = cannot)
		kept_as <- paste0(.DW_KEPT_DIR, "/", basename(kept$kept))
		block <- c(.dw_z_mark(fn, name, sha, reason, "not reproduced", NA_character_),
		           list(replaced_sha256 = z_sha, replaced_at = z_at, kept_as = kept_as))
		new <- .dw_json_add(enc2utf8(`Encoding<-`(rawToChar(raw(side(at$teams))), "UTF-8")), "z_copy", block)
		if (is.null(new)) stop("the deposit's record of the file could not be read", call. = FALSE)
		tmp <- tempfile("dw_z_", fileext = ".json")
		on.exit(unlink(tmp), add = TRUE)
		writeBin(charToRaw(enc2utf8(new)), tmp)
		if (!.dw_put_copy(at$teams, at$z, sha, TRUE, rec = tmp)) stop("the copy could not be made", call. = FALSE)
		NULL
	}, error = conditionMessage)
	if (!is.null(why)) no(why, "Z: is as it was; a copy that was kept stays in _superseded.", "check that Z: can be written to and that no program has the file open, then call again.")
	.dw_warn("REVIEW_Z_REPLACED", fn, path = at$z,
		message = sprintf("The copy of %s on Z: was replaced with the deposit's file and record.", name),
		why = sprintf("%s.", reason),
		fix = sprintf("nothing; the old copy is kept as %s, and the record on Z: says who replaced it.", kept_as))
	invisible(out("replaced", reason, z_at, kept_as))
}

#' The project's folder for records: the profile's `dw_records_dir`
#'
#' `NULL` when the profile does not set it. A value that is not one folder
#' name, or a relative one without `projectFolder`, warns and gives `NULL`:
#' the file was written already, and a setting must not undo a save.
#' @keywords internal
#' @noRd
.dw_records_dir <- function(fn = "dw_save", what = "review file") {
	if (!exists("dw_records_dir", envir = .GlobalEnv)) return(NULL)
	x <- get("dw_records_dir", envir = .GlobalEnv)
	if (!is.character(x) || length(x) != 1L || is.na(x) || !nzchar(trimws(x))) {
		.dw_warn("REVIEW_NO_FOLDER", fn,
			message = sprintf("`dw_records_dir` in the project profile must be one folder name; no %s was written.", what),
			why = sprintf("the %s goes to the project's folder for records.", what),
			fix = "set it to one path, such as dw_records_dir <- \"records\", or remove it.")
		return(NULL)
	}
	x <- trimws(x)
	if (grepl("^([A-Za-z]:|/|\\\\|~)", x)) return(x)
	root <- .try_get("projectFolder")
	if (!is.character(root) || length(root) != 1L || is.na(root) || !nzchar(root)) {
		.dw_warn("REVIEW_NO_FOLDER", fn,
			message = sprintf("`dw_records_dir` is a relative folder and `projectFolder` is not set; no %s was written.", what),
			why = sprintf("the %s goes to the project's folder for records.", what),
			fix = "source the project profile, or give `dw_records_dir` as a full path.")
		return(NULL)
	}
	file.path(root, x)
}

#' A string as a double-quoted YAML scalar, or `null`
#' @keywords internal
#' @noRd
.dw_review_q <- function(x) {
	if (is.null(x) || is.na(x)) return("null")
	paste0("\"", gsub("\"", "\\\"", gsub("\\", "\\\\", x, fixed = TRUE), fixed = TRUE), "\"")
}

#' A whole number as YAML, or `null`
#' @keywords internal
#' @noRd
.dw_review_n <- function(x) {
	if (is.null(x) || is.na(x)) "null" else format(x, scientific = FALSE, trim = TRUE)
}

#' The part of a folder each file is in
#'
#' A file's first subfolder (a vintage, as `dw_resolve_path()` writes one:
#' `<sector>/<vintage>/<name>`), or `"."` for a file directly in the folder.
#' @param key Character. Paths under the folder, with `/`.
#' @keywords internal
#' @noRd
.dw_review_part <- function(key) {
	part <- sub("/.*$", "", key)
	part[!grepl("/", key, fixed = TRUE)] <- "."
	part
}

#' A list of a review file, `name: []` or one quoted item a line
#' @keywords internal
#' @noRd
.dw_review_list <- function(name, x) {
	if (!length(x)) return(paste0(name, ": []"))
	c(paste0(name, ":"), sprintf("  - %s", vapply(sort(x, method = "radix"), .dw_review_q, "")))
}

#' The verdict of a review file's entries
#'
#' `differs` when a file differs; else `incomplete` when a file could not be
#' confirmed (not deposited, not checked) or a deposited file of a part the
#' review covers was not rerun; else `reproduces`. The parts it does not
#' cover are listed apart (`not_covered`), and do not change the verdict.
#' @keywords internal
#' @noRd
.dw_review_verdict <- function(statuses, n_not_rerun) {
	if (any(statuses == "differs")) "differs"
	else if (!length(statuses) || any(statuses %in% c("not deposited", "not checked")) || n_not_rerun > 0) "incomplete"
	else "reproduces"
}

#' The lines of a review file
#'
#' Written by hand, not by a YAML library, so that the file is the same
#' bytes whatever wrote it: keys in byte order, every string in double
#' quotes, LF line ends.
#' @param folder The folder of the working data the file is about.
#' @param files Named list of entries, each `status`, `producer`,
#'   `reviewer`, `deposited`, `reviewed`, when compared `rows`, when the
#'   columns differ `columns`, and `z` (`status`, `filled_by`).
#' @param not_rerun Character. Deposited files with a provenance record, in
#'   a part the review covers, that have no entry.
#' @param covers Character. The parts of the folder the entries are in
#'   ([.dw_review_part()]).
#' @param not_covered Character. The deposit's other parts: those that hold
#'   a file with a provenance record and no entry's file.
#' @keywords internal
#' @noRd
.dw_review_lines <- function(folder, files, not_rerun, covers = character(0), not_covered = character(0)) {
	keys <- sort(names(files), method = "radix")
	statuses <- vapply(files[keys], function(f) f$status, "")
	out <- c(sprintf("# Review of %s: does a reviewer's run give the deposited files?", folder),
	         "# Written by dw_save() in reviewer mode, one entry per file it wrote. Do not edit.",
	         paste("verdict:", .dw_review_verdict(statuses, length(not_rerun))),
	         .dw_review_list("covers", covers),
	         .dw_review_list("not_covered", not_covered),
	         if (length(keys)) "files:" else "files: {}")
	for (k in keys) {
		f <- files[[k]]
		out <- c(out,
			sprintf("  %s:", .dw_review_q(k)),
			sprintf("    status: %s", f$status),
			sprintf("    producer: %s", .dw_review_q(f$producer)),
			sprintf("    reviewer: %s", .dw_review_q(f$reviewer)),
			sprintf("    deposited: {sha256: %s, rows: %s, at: %s}", .dw_review_q(f$deposited$sha256),
			        .dw_review_n(f$deposited$rows), .dw_review_q(f$deposited$at)),
			sprintf("    reviewed: {sha256: %s, rows: %s}", .dw_review_q(f$reviewed$sha256), .dw_review_n(f$reviewed$rows)),
			if (!is.null(f$rows)) sprintf("    rows: {added: %s, removed: %s, changed: %s}",
			                              .dw_review_n(f$rows$added), .dw_review_n(f$rows$removed), .dw_review_n(f$rows$changed)),
			if (!is.null(f$columns)) sprintf("    columns: {added: %s, removed: %s}",
			                                 .dw_review_n(f$columns$added), .dw_review_n(f$columns$removed)),
			if (!is.null(f$z)) sprintf("    z: {status: %s, filled_by: %s}", .dw_review_q(f$z$status), .dw_review_q(f$z$filled_by)))
	}
	c(out, .dw_review_list("not_rerun", not_rerun))
}

#' The entries of a review file that is there, as `.dw_review_lines()` takes them
#'
#' An entry that does not have the fields of this file's format is dropped:
#' the file is rewritten from what can be read.
#' @keywords internal
#' @noRd
.dw_review_read <- function(file) {
	if (!file.exists(file) || !requireNamespace("yaml", quietly = TRUE)) return(list())
	y <- tryCatch(yaml::read_yaml(file), error = function(e) NULL)
	if (!is.list(y) || !is.list(y$files) || is.null(names(y$files))) return(list())
	files <- lapply(y$files, function(f) {
		if (!is.list(f) || !(.dw_review_str(f$status) %in% .dw_review_statuses)) return(NULL)
		rows <- if (is.list(f$rows)) list(added = .dw_review_int(f$rows$added), removed = .dw_review_int(f$rows$removed),
		                                  changed = .dw_review_int(f$rows$changed)) else NULL
		if (!is.null(rows) && anyNA(unlist(rows))) rows <- NULL
		columns <- if (is.list(f$columns)) list(added = .dw_review_int(f$columns$added),
		                                        removed = .dw_review_int(f$columns$removed)) else NULL
		if (!is.null(columns) && anyNA(unlist(columns))) columns <- NULL
		z <- if (is.list(f$z) && .dw_review_str(f$z$status) %in% .dw_z_statuses) {
			list(status = f$z$status, filled_by = .dw_review_str(f$z$filled_by))
		}
		list(status = f$status, producer = .dw_review_str(f$producer), reviewer = .dw_review_str(f$reviewer),
		     deposited = list(sha256 = .dw_review_str(f$deposited$sha256), rows = .dw_review_int(f$deposited$rows),
		                      at = .dw_review_str(f$deposited$at)),
		     reviewed = list(sha256 = .dw_review_str(f$reviewed$sha256), rows = .dw_review_int(f$reviewed$rows)),
		     rows = rows, columns = columns, z = z)
	})
	files[!vapply(files, is.null, logical(1))]
}

#' Put a check into its folder's review file
#'
#' The entry of the file replaces the one that was there. Another entry
#' stays while its file is in the sandbox; one whose file is gone (an output
#' renamed or removed) is dropped, and said, since it no longer describes
#' what the run writes.
#'
#' The review covers the parts of the folder its entries are in (a
#' vintage's subfolder, or `.` for the folder's own files): `covers`. A
#' deposited file of a covered part that has a provenance record and no
#' entry is listed as not rerun, so a run of some of a part's files cannot
#' read as a review of all of them; the deposit's other parts are listed as
#' `not_covered`, so a review of one vintage cannot read as a review of the
#' folder. A dropped entry's deposited file is listed again in one of the two.
#' @param dir The folder for review files.
#' @param rec A record of [.dw_review_check()].
#' @param v Logical. Say the entries dropped.
#' @return The review file's path, invisibly; `NULL` when the record is not
#'   of the working data, which is all the review files cover.
#' @keywords internal
#' @noRd
.dw_review_write <- function(dir, rec, v = FALSE) {
	if (!identical(rec$root, "wrk")) return(invisible(NULL))
	file <- file.path(dir, rec$folder, "review.yml")
	files <- .dw_review_read(file)
	had <- as.character(names(files))
	gone <- sort(setdiff(had[!file.exists(file.path(rec$sandbox_folder, had))], rec$key), method = "radix")
	files[gone] <- NULL
	for (k in gone) .dw_msg("dw_save", sprintf("review: %s is no longer in the sandbox, so its entry in the review file is dropped",
	                                           if (identical(rec$folder, "_root")) k else paste(rec$folder, k, sep = "/")), v = v)
	files[[rec$key]] <- rec[c("status", "producer", "reviewer", "deposited", "reviewed", "rows", "columns", "z")]
	deposited <- character(0)
	if (dir.exists(rec$canon_folder)) {
		# Under its own folder; for a file at the root, the root's own files only.
		side <- list.files(rec$canon_folder, pattern = "[.]provenance[.]json$",
		                   recursive = !identical(rec$folder, "_root"))
		deposited <- sub("[.]provenance[.]json$", "", side)
	}
	covers <- unique(.dw_review_part(names(files)))
	in_part <- .dw_review_part(deposited) %in% covers
	not_rerun <- setdiff(deposited[in_part], names(files))
	# A file whose record a read made is an input that was placed there, not an output.
	not_rerun <- not_rerun[!vapply(file.path(rec$canon_folder, paste0(not_rerun, ".provenance.json")[seq_along(not_rerun)]), .dw_made_by_read, NA)]
	not_covered <- unique(.dw_review_part(deposited[!in_part]))
	lines <- .dw_review_lines(rec$folder, files, not_rerun, covers, not_covered)
	old <- if (file.exists(file)) tryCatch(readLines(file, encoding = "UTF-8", warn = FALSE), error = function(e) NULL) else NULL
	put <- function(to, x) {
		con <- file(to, open = "wb")
		on.exit(close(con), add = TRUE)
		writeLines(enc2utf8(x), con, sep = "\n", useBytes = TRUE)
	}
	dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
	if (!identical(old, lines)) put(file, lines)
	put(file.path(dirname(file), "report_reviewer.md"),
	    .dw_review_report(rec$folder, files, not_rerun, not_covered, .dw_now_iso(),
	                      .dw_reads_read(file.path(dirname(file), "reads.yml"))))
	invisible(file)
}

#' The lines of the reviewer's report
#'
#' Made from the entries of the folder's review file and nothing else, but
#' for the time of the review.
#' @param folder,files,not_rerun,not_covered As in [.dw_review_lines()].
#' @param now The time of the review.
#' @param reads The entries of the folder's `reads.yml` ([.dw_reads_read()]).
#' @keywords internal
#' @noRd
.dw_review_report <- function(folder, files, not_rerun, not_covered, now, reads = list()) {
	by <- function(x) sort(x, method = "radix")
	keys <- by(names(files))
	s <- function(x) if (is.null(x) || is.na(x)) "" else as.character(x)
	n <- function(x) if (is.null(x) || is.na(x)) "" else .dw_review_n(x)
	some <- function(f) { x <- vapply(files[keys], f, ""); by(unique(x[nzchar(x)])) }
	made <- some(function(f) s(f$producer)); times <- some(function(f) s(f$deposited$at))
	seen <- some(function(f) s(f$reviewer))
	status <- vapply(files[keys], function(f) f$status, "")
	z <- vapply(files[keys], function(f) s(f$z$status), "")
	z[!nzchar(z)] <- "not checked"
	filler <- vapply(files[keys], function(f) s(f$z$filled_by), "")

	read <- vapply(reads[by(as.character(names(reads)))], function(f) s(f$status), "")

	# Z: is looked at for the files that are reproduced.
	seen_z <- z[status %in% c("same", "same rows")]
	count <- c("same" = "in place", "filled" = "added by a review", "differs" = "different", "missing" = "missing",
	           "no record" = "without its record", "not checked" = "not checked")
	parts <- unlist(lapply(names(count), function(k) if (any(seen_z == k)) paste(sum(seen_z == k), count[[k]])))
	mirror <- if (!length(seen_z)) "not checked (no file is reproduced)" else if (all(seen_z == "no Z:")) "the project names no Z:" else
		paste(parts, collapse = ", ")

	cell <- function(x) gsub("|", "\\|", x, fixed = TRUE)
	out <- c(paste("# Reviewer's report:", folder), "",
	         paste0("> - **Produced by:** ", if (length(made)) paste(c(paste(made, collapse = ", "), if (length(times)) times[length(times)]), collapse = ", ")
	                                         else "not recorded"),
	         paste0("> - **Reviewed by:** ", paste(c(if (length(seen)) paste(seen, collapse = ", ") else "not recorded", now), collapse = ", ")),
	         "> - **Mode:** reviewer", "",
	         paste("**Verdict:**", .dw_review_verdict(status, length(not_rerun))), "",
	         paste("**Copies on Z:**", mirror), "",
	         "| File | Result | Rows added | Rows removed | Rows changed | In the deposit | On Z: | Added to Z: by |",
	         "|---|---|---|---|---|---|---|---|")
	for (i in seq_along(keys)) {
		f <- files[[keys[i]]]
		out <- c(out, sprintf("| %s | %s | %s | %s | %s | %s | %s | %s |", cell(keys[i]), f$status,
			n(f$rows$added), n(f$rows$removed), n(f$rows$changed),
			switch(f$status, "not deposited" = "no", "not checked" = "not checked", "yes"), z[i], cell(filler[i])))
	}
	list_of <- function(title, x) c("", paste("##", title), "", if (length(x)) paste("-", x) else "Nothing.")
	each <- function(which, text) if (any(which)) paste0(keys[which], text) else character(0)
	differs <- unlist(lapply(keys[status == "differs"], function(k) {
		f <- files[[k]]
		paste0(k, ": it differs from the deposit; ", if (is.null(f$rows)) "the rows were not compared." else
			paste0(n(f$rows$added), " rows added, ", n(f$rows$removed), " removed, ", n(f$rows$changed), " changed",
			       if (is.null(f$columns)) "." else paste0("; ", n(f$columns$added), " columns added, ", n(f$columns$removed), " removed.")))
	}))
	c(out,
	  list_of("Not rerun, or not covered", c(
	    if (length(not_rerun)) paste0(by(not_rerun), ": in the deposit, not rerun."),
	    if (length(not_covered)) paste0(ifelse(by(not_covered) == ".", "The folder's own files", by(not_covered)), ": not covered by this review."))),
	  list_of("Only read, and not complete on Z:", c(
	    if (any(read == "missing")) paste0(names(read)[read == "missing"], ": it is not on Z:."),
	    if (any(read == "no record")) paste0(names(read)[read == "no record"], ": its record is not on Z:."),
	    if (any(read == "differs")) paste0(names(read)[read == "differs"], ": Z: has another file or another record."))),
	  list_of("Added to Z:", c(
	    if (any(z == "filled")) paste0(keys[z == "filled"], ": by ", ifelse(nzchar(filler[z == "filled"]), filler[z == "filled"], "somebody"), "."),
	    if (any(read == "filled")) paste0(names(read)[read == "filled"], ": by ",
	      vapply(reads[names(read)[read == "filled"]], function(f) if (is.na(f$filled_by)) "somebody" else f$filled_by, ""), "; only read, not reproduced."))),
	  list_of("Not confirmed", each(status == "not checked", ": it could not be compared with the deposit.")),
	  list_of("For the producer to settle", c(differs,
	    each(status == "not deposited", ": it is not in the deposit."),
	    each(z == "differs", ": Z: has another file or another record."),
	    each(z == "missing", ": it is not on Z:."),
	    each(z == "no record", ": its record is not on Z:."))),
	  .dw_reads_section(reads, "reviewer"))
}

#' The reviewer's check of dw_save(), with its line and its review file
#'
#' Never stops: the file is written by the time this runs, and a check that
#' fails is a warning, not a save undone.
#' @keywords internal
#' @noRd
.dw_review_after_save <- function(path, x, isid, v, d, sha = NULL, fill_z = "none") {
	tryCatch({
		rec <- .dw_review_check(path, rows = if (is.data.frame(x)) nrow(x) else NA_real_, isid = isid, d = d, sha = sha)
		if (!is.null(rec)) {
			line <- .dw_review_line(rec)
			# What reproduces is said like the rest of dw_save(); what does not is said always.
			if (rec$status %in% c("same", "same rows", "not deposited")) .dw_msg("dw_save", line, v = v)
			else if (exists(".dw_log_lines", mode = "function")) .dw_log_lines("dw_save", line)
			else .dw_msg("dw_save", line, v = TRUE)
			if (exists(".dw_manifest_look", mode = "function")) .dw_manifest_look("dw_save", .dw_two_places(path)$teams)
			rec$z <- if (rec$status %in% c("same", "same rows")) .dw_z_check("dw_save", path, rec$status, rec$reviewed$sha256, fill_z)
			         else list(status = "not checked", filled_by = NA_character_)
			dir <- .dw_records_dir()
			if (!is.null(dir)) {
				.dw_reads_note(path, "none", dir)       # the run writes this file, so it is not only read
				.dw_review_write(dir, rec, v = v)
			}
		}
		invisible(rec)
	}, error = function(e) {
		.dw_warn("REVIEW_CHECK_FAILED", "dw_save", path = path,
			message = sprintf("The review check of %s failed: %s. The file itself was written.", basename(path), conditionMessage(e)),
			why = "the deposited file, its record or the review file could not be read or written.",
			fix = "compare the file with the deposit yourself (dw_compare()), or save it again.")
		invisible(NULL)
	})
}

# ---------------------------------------------------------------------------
# The files a review only reads
# ---------------------------------------------------------------------------
# Every file of the deposit that dw_use() reads in a session with a mode is
# listed in <dw_records_dir>/<folder>/reads.yml: its content, its record, and
# who first read that content in each role. The section "Files read" of the
# folder's report for that role is made from it. Reading a file does not
# confirm it, so a reviewer's read of one that is not complete on Z: only says
# so there; with `dw_fill_z` "all" it is added to Z:, and the mark says "not
# reproduced". What the toolkit reads for itself is listed only when it is not
# complete on Z:. A zip that dw_unzip() extracts is listed as a file that was
# read; a file of that zip is then left out, so that one input has one line. The
# same in Python (dw_review.py) and Stata (_dw_review.ado); parity cases
# review_z, read_records and unzip_reads.

#' The entries of `reads.yml`, by path below the deposit's root
#' @keywords internal
#' @noRd
.dw_reads_read <- function(file) {
	if (!file.exists(file) || !requireNamespace("yaml", quietly = TRUE)) return(list())
	y <- tryCatch(yaml::read_yaml(file), error = function(e) NULL)
	if (!is.list(y) || !is.list(y$files) || is.null(names(y$files))) return(list())
	files <- lapply(y$files, function(f) if (is.list(f)) .dw_reads_entry(f))
	files[!vapply(files, is.null, logical(1))]
}

.dw_reads_roles <- c("producer", "reviewer", "publisher")

#' An entry of `reads.yml`; `status` is what Z: has
#' @keywords internal
#' @noRd
.dw_reads_entry <- function(f = list()) {
	out <- lapply(stats::setNames(nm = c("z", "filled_by", "record", "sha256", .dw_reads_roles)), function(k) .dw_review_str(f[[k]]))
	c(list(status = out$z), out[-1])
}

#' The lines of `reads.yml`, written by hand as those of the review file
#' @keywords internal
#' @noRd
.dw_reads_lines <- function(folder, files) {
	keys <- sort(as.character(names(files)), method = "radix")
	c(sprintf("# Files of %s that were read, and who first read this content in each role.", folder),
	  "# Written by dw_use(), one entry per file. Reading a file does not confirm it. Do not edit.",
	  if (length(keys)) "files:" else "files: {}",
	  unlist(lapply(keys, function(k) {
		f <- files[[k]]
		names(f)[1] <- "z"
		sprintf("  %s: {%s}", .dw_review_q(k), paste0(names(f), ": ", vapply(f, .dw_review_q, ""), collapse = ", "))
	  })))
}

#' The section "Files read" of a report, the last one of each
#' @param files The entries of `reads.yml`.
#' @param role Whose report it is: `producer`, `reviewer` or `publisher`.
#' @keywords internal
#' @noRd
.dw_reads_section <- function(files, role) {
	files <- Filter(function(f) !is.na(f[[role]]), files)
	keys <- sort(as.character(names(files)), method = "radix")
	out <- c("", "## Files read", "")
	if (!length(keys)) return(c(out, "Nothing."))
	said <- c(found = "there", read = "made by a read", differs = "of another content", none = "none")
	c(out, "Reading a file does not say that it was reproduced or compared.", "",
	  "| File | First read by | SHA-256 | Its record |", "|---|---|---|---|",
	  vapply(keys, function(k) {
		f <- files[[k]]
		sprintf("| %s | %s | %s | %s |", gsub("|", "\\|", k, fixed = TRUE), gsub("|", "\\|", f[[role]], fixed = TRUE),
		        if (is.na(f$sha256)) "not known" else substr(f$sha256, 1, 12),
		        if (f$record %in% names(said)) said[[f$record]] else "not known")
	  }, "", USE.NAMES = FALSE))
}

#' Bring the section "Files read" of a role's report up to date
#'
#' The rest of a report that is there stays as it was: it says when the files
#' were saved, reviewed or checked, and a read changes nothing of that.
#' @param base The folder of the reports.
#' @keywords internal
#' @noRd
.dw_reads_report <- function(base, folder, files, role) {
	file <- file.path(base, paste0("report_", role, ".md"))
	old <- if (file.exists(file)) readLines(file, encoding = "UTF-8", warn = FALSE)
	top <- old
	if (is.null(old)) {
		done <- c(producer = "saved", reviewer = "reviewed", publisher = "checked")[[role]]
		top <- c(sprintf("# %s's report: %s", c(producer = "Producer", reviewer = "Reviewer", publisher = "Publisher")[[role]], folder), "",
		         paste("> - **Mode:**", role), "", sprintf("No file was %s yet: this report has only the files that were read.", done))
	} else if (any(old == "## Files read")) top <- old[seq_len(which(old == "## Files read")[1] - 2L)]
	new <- c(top, .dw_reads_section(files, role))
	if (!identical(old, new)) .dw_reads_put(file, new)
}

#' @keywords internal
#' @noRd
.dw_reads_put <- function(file, lines) {
	dir.create(dirname(file), recursive = TRUE, showWarnings = FALSE)
	con <- suppressWarnings(file(file, open = "wb"))
	on.exit(close(con), add = TRUE)
	writeLines(enc2utf8(lines), con, sep = "\n", useBytes = TRUE)
}

#' The name of a file in `reads.yml`: its path below the deposit's root
#' @keywords internal
#' @noRd
.dw_reads_key <- function(teams) {
	key <- .dw_rel_under(teams, .dw_str1(.try_get("teamsFolderCanonical")))
	if (is.na(key)) .dw_place_name(teams) else key
}

#' Whether `reads.yml` has the zip that a file was extracted from
#'
#' Then the file needs no line of its own. The zip has to be listed for the same
#' role, with the content the file's record names. A file that was read and not
#' extracted by that role keeps its line, since nothing else names it.
#' @param rec The record of the file, which is the file it describes.
#' @param teams The file's path in the deposit, or `NA`.
#' @param mode The role.
#' @keywords internal
#' @noRd
.dw_reads_by_zip <- function(rec, teams, mode) {
	meta <- if (is.list(rec$metadata)) rec$metadata else list()
	zip <- .dw_str1(meta$zip); sha <- tolower(.dw_str1(meta$zip_sha256)); member <- .dw_str1(meta$zip_member)
	if (anyNA(c(teams, zip, sha, member)) || !endsWith(teams, paste0("/", member)) || !exists("dw_records_dir", envir = .GlobalEnv)) return(FALSE)
	# The zip is beside the folder its files are in.
	zip <- file.path(dirname(substr(teams, 1L, nchar(teams) - nchar(member) - 1L)), basename(zip))
	dir <- .dw_quiet(.dw_records_dir("dw_use", "list of the files read"))
	if (is.null(dir)) return(FALSE)
	e <- .dw_reads_read(file.path(dir, .dw_two_places(zip)$folder, "reads.yml"))[[.dw_reads_key(zip)]]
	!is.null(e) && identical(e$sha256, sha) && !is.na(e[[mode]])
}

#' List a file that was read, and look at Z: for it
#'
#' Says nothing of a file outside the deposit. What Z: has is not looked at
#' when Z: is not connected, nor for a file that a reviewer's run writes itself
#' (the sandbox has it, and not as a staged copy). Never stops: the file can be
#' read whatever this finds.
#' @param path The file read, or the one just written.
#' @param fill `.dw_fill_z()`.
#' @param dir The folder for records; `NULL` looks it up.
#' @param read What `dw_use()` or `dw_unzip()` found (`mode`, `sha`, `state`,
#'   `by_zip`, for a file whose zip is listed, and `failed()` to warn with);
#'   `NULL` for a read of the toolkit's own and for a save.
#' @param z_found `"same"` or `"differs"`, when the read compared the copy on Z:
#'   with the deposit's file; `NA` when it did not, and the entry says `there`.
#' @param fn The function that read the file, for the messages.
#' @keywords internal
#' @noRd
.dw_reads_note <- function(path, fill, dir = NULL, read = NULL, z_found = NA_character_, fn = "dw_use") {
	tryCatch({
		at <- .dw_two_places(path)
		seen <- !is.na(at$z) && identical(at$z_state, "here")
		if (is.na(at$teams) || !file.exists(at$teams) || (is.null(read) && !seen)) return(invisible(NULL))
		own <- FALSE
		for (k in c("Wrk", "Raw")) {
			canon <- .dw_str1(.try_get(paste0("teams", k, "DataCanonical"))); local <- .dw_str1(.try_get(paste0("teams", k, "Data")))
			if (is.na(canon) || is.na(local) || identical(.dw_rel_under(local, canon), "")) next
			mine <- .dw_swap_root(at$teams, canon, local)
			if (!is.na(mine) && file.exists(mine) && !file.exists(paste0(mine, ".staged.json"))) own <- TRUE
		}
		side <- function(p) file.exists(paste0(p, ".provenance.json"))
		z <- list(status = if (!seen) NA_character_ else if (!file.exists(at$z)) "missing" else if (side(at$teams) && !side(at$z)) "no record" else "there",
		          filled_by = NA_character_)
		lacks <- function() z$status %in% c("missing", "no record", "differs", "filled")
		if (!own && lacks() && identical(fill, "all")) z <- .dw_z_check(fn, at$teams, "not reproduced", NA_character_, fill)
		if (identical(z$status, "there") && !is.na(z_found)) z$status <- z_found
		if (!exists("dw_records_dir", envir = .GlobalEnv)) return(invisible(NULL))
		if (is.null(dir)) {
			# A folder that cannot be used is said only when there is a file to list.
			look <- function() .dw_records_dir(fn, "list of the files only read")
			dir <- if (own || !lacks()) .dw_quiet(look()) else look()
		}
		if (is.null(dir)) return(invisible(NULL))
		file <- file.path(dir, at$folder, "reads.yml")
		files <- .dw_reads_read(file)
		key <- .dw_reads_key(at$teams)
		e <- files[[key]]
		if (is.null(e)) e <- .dw_reads_entry()
		if (!is.null(read)) {
			# Another content: who read the one before says nothing of this one.
			if (!identical(e$sha256, read$sha)) e <- utils::modifyList(.dw_reads_entry(), e[c("status", "filled_by")])
			if (isTRUE(read$by_zip)) {
				e[[read$mode]] <- NA_character_
				if (all(is.na(unlist(e[.dw_reads_roles])))) e[c("sha256", "record")] <- NA_character_
			} else {
				e$sha256 <- read$sha
				e$record <- read$state
				who <- .dw_current_user()
				if (is.na(e[[read$mode]]) || !startsWith(e[[read$mode]], paste0(who, ", "))) e[[read$mode]] <- paste0(who, ", ", .dw_now_iso())
			}
		}
		if (own || !(z$status %in% c("same", "there") && identical(e$status, "filled"))) e[c("status", "filled_by")] <- if (own) NA_character_ else z
		# Without a reader, an entry is there only for what Z: lacks.
		keep <- !all(is.na(unlist(e[.dw_reads_roles]))) || (!own && e$status %in% c("missing", "no record", "differs", "filled"))
		files[[key]] <- if (keep) e
		if (!length(files) && !file.exists(file)) return(invisible(NULL))
		lines <- .dw_reads_lines(at$folder, files)
		old <- if (file.exists(file)) readLines(file, encoding = "UTF-8", warn = FALSE) else NULL
		if (!identical(old, lines)) .dw_reads_put(file, lines)
		if (!is.null(read)) .dw_reads_report(dirname(file), at$folder, files, read$mode)
		invisible(z)
	}, error = function(e) {
		if (!is.null(read)) return(invisible(read$failed("The list of the files read, or the report, with a line", e)))
		.dw_warn("REVIEW_CHECK_FAILED", fn, path = path,
			message = sprintf("The list of the files only read could not be brought up to date with %s: %s. The file itself was read.", basename(path), conditionMessage(e)),
			why = "Z: or the folder for records could not be read or written.",
			fix = "check the folder dw_records_dir names, then read the file again.")
		invisible(NULL)
	})
}

# ---------------------------------------------------------------------------
# The producer's report
# ---------------------------------------------------------------------------
# When the project profile sets `dw_records_dir`, a producer's dw_save() of a
# file of the working data puts an entry into
# <dw_records_dir>/<folder>/produced.yml: what was saved, by whom, whether it
# changed since the last deposit, whether it is in the deposit and on Z:, the
# codes of the warnings of that save, and the inputs its record names. The
# producer's report, report_producer.md, is made from the entries, beside it.
# The same in Python (dw_review.py) and Stata (_dw_review.ado); parity case
# produced_report.

#' What a producer's save must know before the file is written
#' @param from How many warnings and notes the session had when the save began.
#' @return `NULL` when no entry is to be written; else a list.
#' @keywords internal
#' @noRd
.dw_produced_before <- function(path, from) {
	if (!exists("dw_records_dir", envir = .GlobalEnv)) return(NULL)
	at <- .dw_two_places(path)
	if (is.na(at$teams) || !at$wrk) return(NULL)
	list(at = at, was = tolower(.dw_str1(.dw_read_record(at$teams)$sha256)), there = file.exists(at$teams), from = from)
}

#' How a copy of the file just saved stands: `in place`, `missing`,
#' `different`, `no record`, `not connected` or `no Z:`
#' @keywords internal
#' @noRd
.dw_produced_place <- function(path, copy, state) {
	if (!identical(state, "here")) return(if (identical(state, "none")) "no Z:" else "not connected")
	if (is.na(copy) || !file.exists(copy)) return("missing")
	side <- function(p) paste0(p, ".provenance.json")
	same <- function(a, b) isTRUE(file.size(a) == file.size(b))
	if (!same(path, copy)) return("different")
	if (!file.exists(side(path))) return("in place")
	if (!file.exists(side(copy))) return("no record")
	if (same(side(path), side(copy))) "in place" else "different"
}

#' Put a producer's save into the folder's `produced.yml`, and write its report
#'
#' Never stops: the file is saved by the time this runs.
#' @keywords internal
#' @noRd
.dw_produced_after <- function(path, before, rows, isid, sha = NULL) {
	if (is.null(before)) return(invisible(NULL))
	tryCatch({
		at <- before$at
		log <- .dw_warn_state$log
		codes <- sort(unique(vapply(log[seq_along(log) > before$from], `[[`, "", "code")), method = "radix")
		dir <- .dw_records_dir("dw_save", "producer's report")
		if (is.null(dir)) return(invisible(NULL))
		# The record beside the file is of an earlier save when this one wrote none.
		rec <- if (!is.null(sha)) .dw_read_record(path)
		sha <- tolower(.dw_str1(sha))
		if (is.na(sha)) sha <- tolower(.dw_sha256_file(path))
		when <- .dw_str1(rec$written_at)
		who <- .dw_str1(rec$user)
		inputs <- rec$metadata$inputs
		inputs <- if (is.list(inputs)) lapply(inputs, function(i) {
			if (is.list(i)) list(file = .dw_str1(i$file), sha256 = .dw_str1(i$sha256))
			else list(file = .dw_str1(i), sha256 = NA_character_)
		})
		inputs <- Filter(function(i) !is.na(i$file), inputs)
		with <- .dw_written_with()
		vintage <- .dw_str1(rec$vintage)
		if (is.na(vintage)) vintage <- .dw_str1(rec$metadata$vintage)
		entry <- list(saved_by = if (is.na(who)) .dw_str1(.dw_current_user()) else who,
		              saved_at = if (is.na(when)) .dw_now_iso() else when,
		              saved_with = paste0(with$language, " ", with$version, ", cso-toolkit ", with$toolkit),
		              sha256 = sha, rows = .dw_review_int(rows),
		              keys = if (length(isid)) paste(isid, collapse = ", ") else NA_character_,
		              vintage = vintage,
		              changed = if (!before$there) "first deposit" else if (is.na(before$was)) "not known" else if (identical(before$was, sha)) "no" else "yes",
		              deposit = .dw_produced_place(path, at$teams, if (at$deposit) "here" else "away"),
		              z = .dw_produced_place(path, at$z, at$z_state),
		              codes = if (length(codes)) paste(codes, collapse = " ") else NA_character_, inputs = inputs)
		base <- file.path(dir, at$folder)
		file <- file.path(base, "produced.yml")
		files <- .dw_produced_read(file)
		files[[at$key]] <- entry
		# An entry stays while its file is beside the one saved, or in the deposit.
		up <- function(p) substr(p, 1L, nchar(p) - nchar(at$key))
		there <- names(files) == at$key | file.exists(paste0(up(path), names(files))) | file.exists(paste0(up(at$teams), names(files)))
		files <- files[there]
		put <- function(to, x) {
			con <- suppressWarnings(file(to, open = "wb"))
			on.exit(close(con), add = TRUE)
			writeLines(enc2utf8(x), con, sep = "\n", useBytes = TRUE)
		}
		dir.create(base, recursive = TRUE, showWarnings = FALSE)
		put(file, .dw_produced_lines(at$folder, files))
		put(file.path(base, "report_producer.md"), .dw_produced_report(at$folder, files, .dw_reads_read(file.path(base, "reads.yml"))))
		invisible(file)
	}, error = function(e) {
		.dw_warn("REPORT_NOT_WRITTEN", "dw_save", path = path,
			message = sprintf("The producer's report could not be brought up to date with %s: %s. The file itself was saved.", basename(path), conditionMessage(e)),
			why = "the folder for records could not be read or written to.",
			fix = "check the folder `dw_records_dir` names, then save the file again.")
		invisible(NULL)
	})
}

.dw_produced_fields <- c("saved_by", "saved_at", "saved_with", "sha256", "keys", "vintage", "changed", "deposit", "z", "codes")

#' The entries of `produced.yml`; an entry without the format's fields is dropped
#' @keywords internal
#' @noRd
.dw_produced_read <- function(file) {
	if (!file.exists(file) || !requireNamespace("yaml", quietly = TRUE)) return(list())
	y <- tryCatch(yaml::read_yaml(file), error = function(e) NULL)
	if (!is.list(y) || !is.list(y$files) || is.null(names(y$files))) return(list())
	files <- lapply(y$files, function(f) {
		if (!is.list(f) || is.na(.dw_str1(f$sha256))) return(NULL)
		out <- lapply(stats::setNames(nm = .dw_produced_fields), function(k) .dw_str1(f[[k]]))
		out$rows <- .dw_review_int(f$rows)
		out$inputs <- Filter(function(i) !is.na(i$file), lapply(f$inputs, function(i)
			if (is.list(i)) list(file = .dw_str1(i$file), sha256 = .dw_str1(i$sha256)) else list(file = NA_character_)))
		out
	})
	files[!vapply(files, is.null, logical(1))]
}

#' The lines of `produced.yml`, written by hand as those of the review file
#' @keywords internal
#' @noRd
.dw_produced_lines <- function(folder, files) {
	keys <- sort(names(files), method = "radix")
	out <- c(sprintf("# What was saved in %s, and where it is.", folder),
	         "# Written by dw_save() in producer mode, one entry per file it saved. Do not edit.", "files:")
	for (k in keys) {
		f <- files[[k]]
		q <- function(x) sprintf("    %s: %s", x, .dw_review_q(f[[x]]))
		out <- c(out, sprintf("  %s:", .dw_review_q(k)), q("saved_by"), q("saved_at"), q("saved_with"), q("sha256"),
		         sprintf("    rows: %s", .dw_review_n(f$rows)), q("keys"), q("vintage"), q("changed"), q("deposit"), q("z"), q("codes"),
		         if (length(f$inputs)) c("    inputs:", vapply(f$inputs, function(i)
		           sprintf("      - {file: %s, sha256: %s}", .dw_review_q(i$file), .dw_review_q(i$sha256)), ""))
		         else "    inputs: []")
	}
	out
}

#' The lines of the producer's report, from the entries and nothing else
#' @param reads The entries of the folder's `reads.yml` ([.dw_reads_read()]).
#' @keywords internal
#' @noRd
.dw_produced_report <- function(folder, files, reads = list()) {
	by <- function(x) sort(x, method = "radix")
	files <- files[by(names(files))]
	keys <- names(files)
	of <- function(k) vapply(files, function(f) if (is.null(f[[k]]) || is.na(f[[k]])) "" else as.character(f[[k]]), "", USE.NAMES = FALSE)
	some <- function(k) { x <- of(k); by(unique(x[nzchar(x)])) }
	times <- some("saved_at")
	made <- c(some("saved_by"), times[length(times)], some("saved_with"))
	deposit <- of("deposit"); z <- of("z")
	left <- !(deposit == "in place" & z %in% c("in place", "no Z:"))
	cell <- function(x) gsub("|", "\\|", x, fixed = TRUE)
	places <- if (length(z) && all(z == "no Z:")) "in the deposit (the project names no Z:)" else "in the deposit and on Z:"
	out <- c(paste("# Producer's report:", folder), "",
	         paste("> - **Produced by:**", paste(made, collapse = ", ")),
	         "> - **Mode:** producer", "",
	         sprintf("**Files:** %d saved; %d in place %s, %d not", length(keys), sum(!left), places, sum(left)), "",
	         "| File | Rows | Keys | Vintage | Changed since the last deposit | In the deposit | On Z: |",
	         "|---|---|---|---|---|---|---|")
	rows <- vapply(files, function(f) if (is.na(f$rows)) "" else .dw_review_n(f$rows), "", USE.NAMES = FALSE)
	out <- c(out, sprintf("| %s | %s | %s | %s | %s | %s | %s |", cell(keys), rows, cell(of("keys")), cell(of("vintage")), of("changed"), deposit, z))
	list_of <- function(title, x) c("", paste("##", title), "", if (length(x)) paste("-", x) else "Nothing.")
	inputs <- unlist(lapply(keys, function(k) vapply(files[[k]]$inputs, function(i)
		paste0(k, ": from ", i$file, if (is.na(i$sha256)) "" else paste0(", SHA-256 ", substr(i$sha256, 1, 12)), "."), "")))
	codes <- of("codes")
	c(out,
	  list_of("Sources, as the files' records name them", inputs),
	  list_of("Warnings", if (any(nzchar(codes))) paste0(keys[nzchar(codes)], ": ", gsub(" ", ", ", codes[nzchar(codes)], fixed = TRUE), ".")),
	  list_of("Left for somebody", c(
	    if (any(deposit != "in place")) paste0(keys[deposit != "in place"], ": in the deposit it is ", deposit[deposit != "in place"], "."),
	    if (any(!z %in% c("in place", "no Z:"))) paste0(keys[!z %in% c("in place", "no Z:")], ": on Z: it is ", z[!z %in% c("in place", "no Z:")], "."))),
	  .dw_reads_section(reads, "producer"))
}
