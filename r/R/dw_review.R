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
# it. The file holds no date and no path, so a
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
		tryCatch(jsonlite::read_json(f, simplifyVector = TRUE), error = function(e) NULL)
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
			old <- dw_use(ref, verify_z = FALSE, stage = FALSE, verbose = FALSE, debug = FALSE)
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
# fields keep their bytes. Nothing on Z: is ever replaced, and nothing is
# written to the deposit. The verdict of the review does not depend on Z:.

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

#' Look at a reproduced file's place on Z:, and add the file if it is not there
#'
#' @param fn The function that checked the file, for the messages and the mark.
#' @param path The file just written, in the sandbox.
#' @param review `"same"` or `"same rows"`: what the check found.
#' @param reviewed_sha The SHA-256 of the reviewer's own file.
#' @param fill `.dw_fill_z()`.
#' @return List: `status` (one of `.dw_z_statuses`) and `filled_by`, who put
#'   the copy there, or `NA`. Never stops.
#' @keywords internal
#' @noRd
.dw_z_check <- function(fn, path, review, reviewed_sha, fill) {
	out <- function(status, by = NA_character_) list(status = status, filled_by = by)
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
			why = "Z: is the mirror of the deposit, and a review replaces nothing there.",
			fix = "ask the producer which one is right; saving the file again with overwrite writes both places.")
		out("differs")
	}
	if (!file.exists(at$teams)) return(out("not checked"))
	big <- file.size(at$teams) > getOption("dw.review_hash_max", 2^30)
	has <- file.exists(at$z); has_side <- file.exists(side(at$z)); dep_side <- file.exists(side(at$teams))
	sha <- NA_character_
	if (has) {
		if (!identical(file.size(at$teams), file.size(at$z))) return(differs("Z: has a different file"))
		if (big) return(out("not checked"))
		sha <- hash(at$teams); other <- hash(at$z)
		if (is.na(sha) || is.na(other)) return(out("not checked"))
		if (!identical(sha, other)) return(differs("Z: has a different file"))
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
		said <- if (dep_side) .dw_str1(read(side(at$teams))$sha256) else NA_character_
		# The review may have trusted the record: the copy is of the file itself.
		if ((!is.na(said) && !identical(tolower(said), sha)) || (identical(review, "same") && !identical(tolower(reviewed_sha), sha))) {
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
			why = "the run reproduces the file, and a file is published only when the deposit and Z: both have it.",
			fix = "nothing; the record on Z: says who added it. Set dw_fill_z to none for a run that must add nothing.")
		return(out("filled", .dw_current_user()))
	}
	.dw_warn("REVIEW_Z_NOT_FILLED", fn, path = at$z,
		message = sprintf("%s is not complete on Z:, and could not be added: %s.", name, why),
		why = "the run reproduces the file, but a file is published only when the deposit and Z: both have it and its record.",
		fix = "check that Z: can be written to and call again, or ask the producer to save the file again.")
	out(lacks())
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
	    .dw_review_report(rec$folder, files, not_rerun, not_covered, .dw_now_iso()))
	invisible(file)
}

#' The lines of the reviewer's report
#'
#' Made from the entries of the folder's review file and nothing else, but
#' for the time of the review.
#' @param folder,files,not_rerun,not_covered As in [.dw_review_lines()].
#' @param now The time of the review.
#' @keywords internal
#' @noRd
.dw_review_report <- function(folder, files, not_rerun, not_covered, now) {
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
	  list_of("Added to Z:", if (any(z == "filled")) paste0(keys[z == "filled"], ": by ", ifelse(nzchar(filler[z == "filled"]), filler[z == "filled"], "somebody"), ".")),
	  list_of("Not confirmed", each(status == "not checked", ": it could not be compared with the deposit.")),
	  list_of("For the producer to settle", c(differs,
	    each(status == "not deposited", ": it is not in the deposit."),
	    each(z == "differs", ": Z: has another file or another record."),
	    each(z == "missing", ": it is not on Z:."),
	    each(z == "no record", ": its record is not on Z:."))))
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
			rec$z <- if (rec$status %in% c("same", "same rows")) .dw_z_check("dw_save", path, rec$status, rec$reviewed$sha256, fill_z)
			         else list(status = "not checked", filled_by = NA_character_)
			dir <- .dw_records_dir()
			if (!is.null(dir)) .dw_review_write(dir, rec, v = v)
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
