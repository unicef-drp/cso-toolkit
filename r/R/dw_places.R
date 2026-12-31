# Synchronise the places of a file, and commit its manifests
#
# For a project whose cso_project.yml sets `places` (from v0.23.0): the
# original of each data file is in the repository, on Teams or on Z:, with
# copies in the others, and the record (`<file>.provenance.json`) is in all
# three. dw_save() keeps them together one file at a time. dw_sync_places()
# does it for a folder: files saved while Z: was not connected, files that were
# in the deposit before the project set `places`, and files somebody placed by
# hand (issue 680). dw_commit_manifests() commits the records.
#
# The same in Python (dw_places.py) and Stata (dw_sync_places.ado,
# dw_commit_manifests.ado); parity cases places_sync, places_commit and
# places_publish.

#' Bring the places of a file or a folder in step
#'
#' In a project that sets `places` in `cso_project.yml`, looks at each file of
#' a folder in the repository, on Teams and on Z:, makes the copies that are
#' missing, checks each by its SHA-256, and brings the record of the file
#' (`.provenance.json`) into every place, the repository included. The record
#' then says where the original and the copies are.
#'
#' Nothing that differs is replaced: such a file is listed, with the warning
#' `PLACES_DIFFER`. Two workbooks with the same content count as the same
#' file. A second call changes nothing.
#'
#' A file that somebody deleted from the deposit since this copy of the
#' repository last read or saved it is not put back when `path` is a folder.
#' Name the file itself to put it back.
#'
#' @section Files placed by hand:
#' A file that no function of the toolkit wrote has no record. It is copied to
#' the places that lack it, and the note `PLACES_NO_RECORD` says so. `by_hand`
#' says where the producer placed it, and writes the record: who, when, the
#' SHA-256, and `record_origin: "by hand"`.
#'
#' When `path` is one file, `by_hand` also settles a difference: the file of
#' that place replaces the others, which are kept in `_superseded`. It stops
#' when that would replace a file of the deposit that was never read here,
#' unless `takeover = TRUE`, which the record keeps.
#'
#' @param path Character. A folder or a file of the raw or the working data, by
#'   its path in the repository, on Teams or on Z:.
#' @param ... Not used. Only `path` is read by position.
#' @param by_hand `NULL` (the default), or where the producer placed the file:
#'   `"repo"`, `"teams"` or `"z"`.
#' @param takeover Logical. With `by_hand` and one file: replace a file of the
#'   deposit that was never read here. Default `FALSE`.
#' @param dry_run Logical. `TRUE` only says what would be done. Default `FALSE`.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return Invisibly, a data frame with one row per file: `file` (its name in
#'   the project, such as `raw/ed/a.csv`), `status`, `record`, `made` (the
#'   places that got the file) and `bytes`. `status` is `same`, `copied`,
#'   `replaced`, `differs`, `deleted` (from the deposit), `changed` (the file is
#'   not the one its record describes), `only here` (in the repository, although
#'   its folder keeps its files on Teams or Z:) or `failed`. `record` is `same`,
#'   `updated`, `by hand`, `none` or `not checked` (of a file that was left
#'   alone).
#'
#' @examples
#' # A project whose files are kept in the repository, in temporary folders
#' root <- tempfile("project_"); teams <- tempfile("teams_")
#' dir.create(root); dir.create(file.path(teams, "raw/ed"), recursive = TRUE)
#' writeLines(c("schema: cso_project/1", "places:", "  default: repo",
#'              "  repo_raw: raw", "  repo_wrk: wrk"), file.path(root, "cso_project.yml"))
#' rootFolder <- root; dw_mode <- "producer"; teamsFolderCanonical <- teams
#' teamsRawDataCanonical <- file.path(teams, "raw")
#' teamsWrkDataCanonical <- file.path(teams, "wrk")
#'
#' # A small table that the producer placed on Teams by hand
#' writeLines(c("id,v", "1,2"), file.path(teams, "raw/ed/targets.csv"))
#' x <- dw_sync_places(file.path(teams, "raw/ed"), by_hand = "teams", verbose = FALSE)
#' x[c("file", "status", "record", "made")]
#' rm(rootFolder, dw_mode, teamsFolderCanonical, teamsRawDataCanonical, teamsWrkDataCanonical)
#' @seealso [dw_commit_manifests()] to commit the records; [dw_save()].
#' @family places
#' @export
dw_sync_places <- function(path, ..., by_hand = NULL, takeover = FALSE, dry_run = FALSE, verbose = NULL, debug = NULL) {
	fn <- "dw_sync_places"
	.dw_dots_named(fn, substitute(list(...)), "dry_run = TRUE")
	if (...length()) stop(sprintf("[cso_toolkit.%s] Unknown argument: %s.\n Fix: use by_hand, takeover or dry_run.", fn, paste(...names(), collapse = ", ")), call. = FALSE)
	v <- .dw_vd(verbose, debug)$v
	if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path)) {
		stop(sprintf("[cso_toolkit.%s] `path` must be one folder or one file.\n Fix: pass one path, such as file.path(teamsWrkData, \"ed\").", fn), call. = FALSE)
	}
	if (!is.null(by_hand) && !(is.character(by_hand) && length(by_hand) == 1L && by_hand %in% c("repo", "teams", "z"))) {
		stop(sprintf("[cso_toolkit.%s] `by_hand` must be \"repo\", \"teams\" or \"z\".\n Why: it says where the file was placed, and that file is the one that counts.\n Fix: name the place, or leave it out.", fn), call. = FALSE)
	}
	.dw_places_producer(fn)
	set <- .dw_sync_files(fn, path)
	if (!is.na(set$z_root) && !set$z_here) {
		.dw_warn("SAVE_NO_Z_COPY", fn, path = path, message = "Z: is not connected, so nothing was compared with it or copied to it.",
			why = "Z: may have an earlier version of a file, or none, and dw_publish() does not accept a file that Z: lacks.",
			fix = "connect Z:, load the profile again, and call again.")
	}
	rows <- lapply(set$files, function(name) .dw_sync_one(fn, name, set, by_hand, isTRUE(takeover), isTRUE(dry_run)))
	out <- data.frame(file = vapply(rows, `[[`, "", "file"), status = vapply(rows, `[[`, "", "status"), record = vapply(rows, `[[`, "", "record"),
	                  made = vapply(rows, `[[`, "", "made"), bytes = vapply(rows, `[[`, 0, "bytes"), stringsAsFactors = FALSE)
	.dw_sync_say(fn, out, path, unlist(lapply(rows, `[[`, "why")), isTRUE(dry_run), v)
	invisible(out)
}

#' Only a producer synchronises and commits
#' @keywords internal
#' @noRd
.dw_places_producer <- function(fn) {
	mode <- .dw_mode(fn)
	if (identical(mode, "producer")) return(invisible(NULL))
	.dw_stop("WRITE_NOT_ALLOWED", sprintf(
		"[cso_toolkit.%s] Only a producer's session does this%s.\n Why: it writes in the places that keep a project's data, or commits their records.\n Fix: ask the producer, or run it in a producer session.",
		fn, if (is.na(mode)) ", and this session has no dw_mode" else sprintf(", and this one is a %s's", mode)))
}

.dw_places_none <- function(fn, what) stop(sprintf(
	"[cso_toolkit.%s] %s\n Why: the block `places` in cso_project.yml says where the original of each data file is kept, and this is for those files.\n Fix: give a folder or a file of the raw or the working data; templates/cso_project.yml has an example of the block.",
	fn, what), call. = FALSE)

#' The files of a folder in the three places, by their project names
#'
#' Leaves out records, kept copies (`_superseded`), files whose name starts
#' with a dot or `~$`, and unfinished ones (`.tmp`, `.part`).
#' @return List: `files`, `one` (whether `path` is one file), `z_here`,
#'   `z_root`.
#' @keywords internal
#' @noRd
.dw_sync_files <- function(fn, path) {
	path <- sub("/+$", "", .dw_path_form(path))
	probe <- .dw_where(paste0(path, "/x"), fn = fn)
	if (is.null(probe)) .dw_places_none(fn, sprintf("%s is not in the raw or the working data of a project that sets `places`.", path))
	at <- lapply(probe[c("repo", "teams", "z")], function(p) if (is.na(p)) NA_character_ else dirname(p))
	name <- dirname(probe$name)
	canon <- .dw_str1(.try_get(if (startsWith(probe$name, "raw/")) "teamsRawDataCanonical" else "teamsWrkDataCanonical"))
	if (is.na(canon) || !dir.exists(canon)) .dw_stop("SAVE_PLACE_NOT_REACHED", sprintf(
		"[cso_toolkit.%s] The Teams folder cannot be reached, so nothing was synchronised.\n Why: without it nobody can tell which files are missing or different.\n Fix: check that the Teams folder is synchronised on this computer and that the profile points to it, and load the profile again.", fn), path = path)
	z_root <- .dw_str1(.try_get("dwZDrive"))
	z_here <- !is.na(at$z) && !is.na(z_root) && dir.exists(z_root)
	places <- unlist(at)
	places <- places[!is.na(places) & (names(places) != "z" | z_here)]
	if (any(file.exists(places) & !dir.exists(places))) {
		return(list(files = name, one = TRUE, z_here = z_here, z_root = z_root))
	}
	if (!any(dir.exists(places))) .dw_stop_not_found(sprintf(
		"[cso_toolkit.%s] %s was not found.\n Looked in:\n %s\n Fix: check the name, and that the Teams folder is synchronised on this computer.", fn, name, paste(places, collapse = "\n ")), path = path)
	files <- unique(enc2utf8(as.character(unlist(lapply(places, list.files, recursive = TRUE, all.files = TRUE)))))
	files <- files[!grepl("(^|/)([.]|~[$])|(^|/)_superseded/|[.]provenance[.]json$|[.](tmp|part)$|(^|/)(Thumbs[.]db|desktop[.]ini)$", files, ignore.case = TRUE)]
	list(files = if (length(files)) paste(name, sort(files, method = "radix"), sep = "/") else character(0), one = FALSE, z_here = z_here, z_root = z_root)
}

#' Synchronise one file
#' @return List: the row of the answer.
#' @keywords internal
#' @noRd
.dw_sync_one <- function(fn, name, set, by_hand, takeover, dry) {
	ext <- ".provenance.json"
	canon <- .try_get(if (startsWith(name, "raw/")) "teamsRawDataCanonical" else "teamsWrkDataCanonical")
	at <- .dw_where(file.path(canon, sub("^(raw|wrk)/", "", name)), fn = fn)
	if (!set$z_here) at$z <- NA_character_
	# The record says where the original is; else the file's folder does.
	for (p in c(at$repo, at$teams, if (!is.na(at$z)) at$z)) {
		said <- unlist(.dw_read_record(p)$places)
		own <- intersect(names(said)[said == "original"], c("repo", "teams", "z"))
		if (length(own) == 1L) { at$home <- own; break }
	}
	# The data of a file kept on Teams or Z: are not in the repository.
	all <- unlist(at[c("repo", "teams", "z")])
	all <- all[!is.na(all)]
	key <- tryCatch(vapply(all, .dw_base_key, ""), error = conditionMessage)
	if (is.null(names(key))) return(list(file = name, status = "failed", record = "not checked", made = "", bytes = 0,
		why = sub("^\\[cso_toolkit[^]]*\\] ", "", strsplit(key, "\n", fixed = TRUE)[[1]][1])))
	if (at$home != "repo" && !identical(by_hand, "repo")) key[["repo"]] <- ""
	has <- names(key)[nzchar(key)]
	base <- .dw_base_get(at$root, name)
	deposit <- if (at$home == "z" && !is.na(at$z)) "z" else "teams"
	row <- function(status, record = "same", made = character(0), from = has[1]) list(file = name, status = status, record = record,
		made = paste(made, collapse = " "), bytes = if (is.na(from)) 0 else as.numeric(file.size(all[[from]])))
	# Only the repository has it, and its folder keeps its files elsewhere.
	if (!length(has)) return(row(if (nzchar(base) && !set$one) "deleted" else "only here", "not checked", from = NA_character_))

	hand <- !is.null(by_hand) && by_hand %in% has
	if (hand && at$home == "z" && is.na(at$z)) {
		if (set$one) .dw_stop("SAVE_PLACE_NOT_REACHED", sprintf(
			"[cso_toolkit.%s] The original of %s is on Z:, which is not connected, so nothing was written.\n Why: the record would describe a file that Z: does not have.\n Fix: connect Z:, load the profile again, and call again.", fn, name), path = name)
		hand <- FALSE
	}
	# Only for one file does by_hand settle anything.
	says <- hand && set$one
	if (!is.null(by_hand) && !hand && set$one) .dw_stop_not_found(sprintf(
		"[cso_toolkit.%s] %s is not in the place that `by_hand` names (%s).\n Fix: name the place where the file is: %s.", fn, name, by_hand, paste(has, collapse = ", ")), path = name)
	# The deposit decides, then the repository, then the other shared place.
	from <- if (hand) by_hand else intersect(c(deposit, "repo", "teams", "z"), has)[1]
	odd <- has[key[has] != key[[from]]]
	if (length(odd) && !says) return(row("differs", "not checked", from = from))
	if (!nzchar(key[[deposit]]) && nzchar(base) && !set$one) return(row("deleted", "not checked", from = from))
	overrode <- character(0)
	if (deposit %in% odd && !identical(key[[deposit]], base)) {
		if (!takeover) .dw_stop("FILE_DIFFERS", sprintf(
			"[cso_toolkit.%s] %s was not replaced: %s has a file that this copy of the repository has not read.\n Why: it may be a colleague's newer version.\n Fix: compare the two files; if the one placed by hand is right, pass `takeover = TRUE`, which the record keeps.",
			fn, name, if (deposit == "z") "Z:" else "the deposit"), path = all[[deposit]])
		overrode <- if (nzchar(base)) "deposit_changed" else "never_read"
	}

	# The record that describes the file, the deposit's first.
	sha <- tolower(.dw_sha256_file(all[[from]]))
	txt <- NULL
	other <- FALSE
	for (p in unique(c(deposit, "repo", names(all)))) {
		f <- paste0(all[[p]], ext)
		rec <- .dw_read_record(all[[p]])
		if (is.null(rec)) next
		fits <- .dw_fits_record(all[[from]], rec, sha)
		# Without a checksum of the content nobody can tell for an Office file;
		# then the producer who placed the file by hand decides.
		if (says && fits == "not known") next
		if (fits == "no" && !(!says && grepl("[.](xls[xmb]?|doc[xm]?|ppt[xm]?)$", name, ignore.case = TRUE) && is.na(.dw_str1(rec$content_sha256)))) { other <- TRUE; next }
		txt <- .dw_sync_text(f)
		break
	}
	record <- if (is.null(txt)) "none" else "same"
	if (is.null(txt) && !says && other) return(row("changed", "not checked", from = from))

	want <- c(if (at$home == "repo") "repo", "teams", if (!is.na(at$z)) "z")
	make <- setdiff(want, c(setdiff(has, odd), from))
	status <- if (length(odd)) "replaced" else if (length(make)) "copied" else "same"
	if (is.null(txt) && hand) record <- "by hand"
	if (dry) return(row(status, record, make, from))
	if ("repo" %in% want) .dw_save_not_in_git(at$repo)

	failed <- why <- character(0)
	cannot <- function(path, why) stop(why, call. = FALSE)
	for (p in make) {
		bad <- tryCatch({
			if (p %in% odd) {
				.dw_keep_folder(all[[p]], fail = cannot)
				.dw_keep_copy(all[[p]], ext = .dw_download_ext(name), fail = cannot)
			}
			if (.dw_put_copy(all[[from]], all[[p]], .dw_sha256_file(all[[from]]), FALSE)) NULL else "the copy could not be made"
		}, error = conditionMessage)
		if (!is.null(bad)) { failed <- c(failed, p); why <- c(why, sprintf("%s: %s", all[[p]], bad)) }
	}
	good <- setdiff(union(has, make), failed)

	places <- c(repo = if (at$home == "repo") "original" else "manifest only", teams = if ("teams" %in% good) "copy" else "failed",
	            z = if (is.na(set$z_root)) "not used" else if (!set$z_here) "not connected" else if ("z" %in% good) "copy" else "failed")
	if (at$home != "repo") places[[at$home]] <- "original"
	if (places[["z"]] == "not connected" && !is.null(txt)) {
		had <- .dw_str1(as.list(jsonlite::fromJSON(txt, simplifyVector = FALSE)$places)$z)
		if (had %in% c("copy", "original")) places[["z"]] <- had
	}
	if (record == "by hand") txt <- .dw_sync_by_hand(name, all[[from]], sha, by_hand, overrode)
	else if (length(overrode)) txt <- .dw_sync_takeover(txt, overrode)
	if (!is.null(txt)) {
		for (p in names(all)) {
			if (!p %in% good && !(p == "repo" && at$home != "repo")) next
			f <- paste0(all[[p]], ext)
			# The same record keeps its bytes, and on Z: the mark of a reviewer's copy.
			mine <- if (file.exists(f)) .dw_sync_text(f)
			keep <- !is.null(mine) && record != "by hand" && .dw_sync_same(mine, txt)
			new <- .dw_sync_places_text(if (keep) mine else txt, name, places)
			if (identical(new, if (file.exists(f)) rawToChar(readBin(f, "raw", n = file.size(f))))) next
			dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
			ok <- tryCatch({ writeBin(charToRaw(new), f); TRUE }, warning = function(w) FALSE, error = function(e) FALSE)
			if (!ok) { failed <- union(failed, p); why <- c(why, sprintf("%s: the record could not be written", f)) } else if (record == "same") record <- "updated"
		}
	}
	# What this clone knows now: the file it has, placed or was told of. A
	# colleague's file that stays on Teams or Z: was not read by this.
	if (!length(failed) && (says || record == "by hand" || "repo" %in% good || deposit %in% make)) .dw_base_set(at$root, name, key[[from]])
	c(row(if (length(failed)) "failed" else status, record, setdiff(make, failed), from), list(why = why))
}

# A record's text, in UTF-8 with LF, or NULL.
.dw_sync_text <- function(f) {
	x <- tryCatch(rawToChar(readBin(f, "raw", n = file.size(f))), error = function(e) NULL)
	if (is.null(x)) return(NULL)
	x <- gsub("\r\n", "\n", x, fixed = TRUE, useBytes = TRUE)
	Encoding(x) <- "bytes"
	Encoding(x) <- "unknown"
	x
}

# Whether two records say the same apart from `places`, `path` and `z_copy`.
.dw_sync_same <- function(a, b) {
	read <- function(x) { r <- tryCatch(jsonlite::fromJSON(`Encoding<-`(x, "UTF-8"), simplifyVector = FALSE), error = function(e) NULL); r[!names(r) %in% c("places", "path", "z_copy")] }
	a <- read(a); b <- read(b)
	!is.null(names(a)) && identical(a[order(names(a), method = "radix")], b[order(names(b), method = "radix")])
}

#' A record's text with the block `takeover`, instead of an earlier one
#' @keywords internal
#' @noRd
.dw_sync_takeover <- function(txt, overrode) {
	Encoding(txt) <- "UTF-8"
	new <- sprintf("\"takeover\": {\"user\": %s, \"at\": %s, \"overrode\": [%s]}", .dw_sync_q(.dw_current_user()), .dw_sync_q(.dw_now_iso()), .dw_sync_q(overrode))
	at <- regexpr("\"takeover\"[[:space:]]*:[[:space:]]*\\{[^}]*\\}", txt)
	if (at > 0L) return(paste0(substr(txt, 1L, at - 1L), new, substr(txt, at + attr(at, "match.length"), nchar(txt))))
	pos <- max(gregexpr("}", txt, fixed = TRUE)[[1]])
	paste0(sub("[[:space:]]+$", "", substr(txt, 1L, pos - 1L)), ",\n  ", new, "\n", substr(txt, pos, nchar(txt)))
}

#' A record's text with the file's project name and the block `places`
#' @keywords internal
#' @noRd
.dw_sync_places_text <- function(txt, name, places) {
	Encoding(txt) <- "UTF-8"
	txt <- sub("\"path\"[[:space:]]*:[[:space:]]*\"(\\\\.|[^\"\\\\])*\"", paste0("\"path\": ", gsub("\\", "\\\\", .dw_sync_q(name), fixed = TRUE)), txt, perl = TRUE)
	txt <- if (grepl("\"places\": \\{[^}]*\\}", txt)) .dw_text_places(txt, places) else {
		new <- .dw_json_add(txt, "places", as.list(places))
		if (is.null(new)) txt else new
	}
	`Encoding<-`(enc2utf8(txt), "unknown")
}
.dw_sync_q <- function(x) if (is.null(x) || is.na(x)) "null" else as.character(jsonlite::toJSON(x, auto_unbox = TRUE))

#' The record of a file placed by hand
#' @keywords internal
#' @noRd
.dw_sync_by_hand <- function(name, file, sha, place, overrode) {
	q <- .dw_sync_q
	with <- .dw_written_with()
	content <- if (.dw_is_workbook(name)) .dw_content_sha256(file) else NA_character_
	now <- .dw_now_iso()
	paste0(paste(c("{", sprintf("  \"path\": %s,", q(name)), sprintf("  \"format\": %s,", q(tolower(tools::file_ext(sub("[.]gz$", "", name, ignore.case = TRUE))))),
		"  \"record_origin\": \"by hand\",", sprintf("  \"written_at\": %s,", q(now)), sprintf("  \"user\": %s,", q(.dw_current_user())),
		"  \"dw_mode\": \"producer\",",
		sprintf("  \"written_with\": {\"language\": %s, \"version\": %s, \"toolkit\": %s},", q(with$language), q(with$version), q(with$toolkit)),
		"  \"vintage\": null,", sprintf("  \"sha256\": %s,", q(sha)), if (!is.na(content)) sprintf("  \"content_sha256\": %s,", q(content)),
		"  \"places\": {},",
		if (length(overrode)) sprintf("  \"takeover\": {\"user\": %s, \"at\": %s, \"overrode\": [%s]},", q(.dw_current_user()), q(now), q(overrode)),
		"  \"metadata\": {", sprintf("    \"placed_in\": %s,", q(place)), sprintf("    \"file_time\": %s,", q(.dw_iso(file.mtime(file)))),
		sprintf("    \"bytes\": %s", format(file.size(file), scientific = FALSE)), "  }", "}"), collapse = "\n"), "\n")
}

#' Say what was done, and stop when a copy could not be made
#' @keywords internal
#' @noRd
.dw_sync_say <- function(fn, out, path, why, dry, v) {
	some <- function(x) paste0(paste(utils::head(x, 5L), collapse = ", "), if (length(x) > 5L) sprintf(" and %d more", length(x) - 5L) else "")
	n <- table(factor(out$status, c("same", "copied", "replaced", "differs", "deleted", "changed", "only here", "failed")))
	n <- n[n > 0L]
	size <- sum(out$bytes[nzchar(out$made)] * lengths(strsplit(out$made[nzchar(out$made)], " ", fixed = TRUE)))
	.dw_msg(fn, sprintf("%d file(s) in %s%s%s%s", nrow(out), path, if (length(n)) paste0(": ", paste(n, names(n), collapse = ", ")) else "",
		if (size > 0) sprintf("; %.1f MB of copies", size / 1e6) else "", if (dry) ". Nothing was written (dry_run)." else "."), v = v)
	odd <- out$file[out$status %in% c("differs", "changed")]
	if (length(odd)) .dw_warn("PLACES_DIFFER", fn, path = odd[1],
		message = sprintf("%d file(s) are not the same in every place, or are not the ones their records describe, and were left as they are: %s.", length(odd), some(odd)),
		why = "nothing here says which version is right.",
		fix = "read the file with dw_use(), which brings the deposit's newer version here; or name the one file and where the right version is: dw_sync_places(<file>, by_hand = \"teams\").")
	here <- out$file[out$status == "only here"]
	if (length(here)) .dw_warn("PLACES_DIFFER", fn, path = here[1],
		message = sprintf("%d file(s) are only in the repository, although their folder keeps its files on Teams or Z:, and were left there: %s.", length(here), some(here)),
		why = "a function of the toolkit would have saved them there, so something else wrote them.",
		fix = "save them with dw_save(), or name each file and say that the one in the repository is right: dw_sync_places(<file>, by_hand = \"repo\").")
	gone <- out$file[out$status == "deleted"]
	if (length(gone)) .dw_warn("USE_LOCAL_COPY", fn, path = gone[1],
		message = sprintf("%d file(s) were deleted from the deposit since they were last read or saved here, and were not put back: %s.", length(gone), some(gone)),
		why = "somebody may have meant to delete them.", fix = "to put one back, name the file itself: dw_sync_places(<file>).")
	bare <- out$file[out$record == "none" & out$status != "failed"]
	if (length(bare)) .dw_warn("PLACES_NO_RECORD", fn, path = bare[1],
		message = sprintf("%d file(s) have no record of who saved them: %s.", length(bare), some(bare)),
		why = "no function of the toolkit wrote them, so nothing says where they come from, and dw_publish() stops on them.",
		fix = "if you placed them, say where, and their records are written: by_hand = \"teams\".")
	bad <- out$file[out$status == "failed"]
	if (length(bad)) .dw_stop("SAVE_COPY_FAILED", sprintf(
		"[cso_toolkit.%s] %d file(s) could not be copied to every place, or their record could not be written: %s.\n Why: %s.\n Fix: check that the folder can be written to, that no program has the file open and that the disk has room, then call again: what was done stays.", fn, length(bad), some(bad), paste(utils::head(why, 3L), collapse = "; ")), path = bad[1])
}

#' Commit the manifests of the data files, and nothing else
#'
#' In a project that sets `places`, the repository has the record of each data
#' file (`.provenance.json`) and not the data. This commits the records that
#' are new or changed under the raw and the working data, in one commit. Other
#' work is not touched: what was staged stays staged. It never pushes.
#'
#' A record that `.gitignore` leaves out is not committed. In a public
#' repository the template leaves out the records of the working data until
#' publication, because a checksum and a number of rows can confirm a figure
#' that is not published yet.
#'
#' A record whose copies are not finished, because Teams does not have the file,
#' is left out with the warning `MANIFEST_NOT_FINISHED`. A commit that fails
#' leaves what is staged as it was. The function stops while a merge is not
#' finished, and on a branch that has no commit yet.
#'
#' @param message Character or `NULL`. The commit's message. `NULL` (the
#'   default) names the number of records and their folders.
#' @param ... Not used. Only `message` is read by position.
#' @param dry_run Logical. `TRUE` only lists the records. Default `FALSE`.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return Invisibly, a list: `files` (the records, from the project's
#'   folder), `left_out`, `branch`, and `commit` (`NA` when nothing was
#'   committed).
#'
#' @examples
#' if (nzchar(Sys.which("git"))) {
#'   # A project under Git, with the record of one data file
#'   root <- tempfile("project_"); dir.create(file.path(root, "wrk"), recursive = TRUE)
#'   system2("git", c("init", "-q", shQuote(root)))
#'   writeLines(c("schema: cso_project/1", "places:", "  default: repo",
#'                "  repo_raw: raw", "  repo_wrk: wrk"), file.path(root, "cso_project.yml"))
#'   writeLines('{"user": "ana"}', file.path(root, "wrk/t.csv.provenance.json"))
#'   rootFolder <- root; dw_mode <- "producer"
#'   print(dw_commit_manifests(dry_run = TRUE, verbose = FALSE)$files)   # which ones
#'   rm(rootFolder, dw_mode)
#' }
#' \dontrun{
#' dw_commit_manifests("Manifests of the 2026 round")
#' }
#' @seealso [dw_sync_places()], [dw_save()].
#' @family places
#' @export
dw_commit_manifests <- function(message = NULL, ..., dry_run = FALSE, verbose = NULL, debug = NULL) {
	fn <- "dw_commit_manifests"
	.dw_dots_named(fn, substitute(list(...)), "dry_run = TRUE")
	if (...length()) stop(sprintf("[cso_toolkit.%s] Unknown argument: %s.\n Fix: use message or dry_run.", fn, paste(...names(), collapse = ", ")), call. = FALSE)
	v <- .dw_vd(verbose, debug)$v
	if (!is.null(message) && !(is.character(message) && length(message) == 1L && !is.na(message) && nzchar(trimws(message)))) {
		stop(sprintf("[cso_toolkit.%s] `message` must be one text.\n Fix: pass one, or leave it out.", fn), call. = FALSE)
	}
	.dw_places_producer(fn)
	found <- .dw_manifests_changed(fn)
	left <- found$files[!found$ready]
	files <- found$files[found$ready]
	if (length(left)) .dw_warn("MANIFEST_NOT_FINISHED", fn, path = left[1],
		message = sprintf("%d record(s) were left out: %s.", length(left), paste(utils::head(left, 5L), collapse = ", ")),
		why = "their copies are not finished: Teams does not have the file, so nobody else could find what the record describes.",
		fix = "run dw_sync_places() on the folder, then call again.")
	out <- list(files = files, left_out = left, branch = found$branch, commit = NA_character_)
	if (!length(files)) {
		.dw_msg(fn, "no record is new or changed.", v = v)
		return(invisible(out))
	}
	if (isTRUE(dry_run)) {
		.dw_msg(fn, sprintf("%d record(s) would be committed on %s: %s", length(files), found$branch, paste(files, collapse = ", ")), v = v)
		return(invisible(out))
	}
	fail <- function(what, fix) .dw_stop("MANIFEST_NOT_COMMITTED", sprintf("[cso_toolkit.%s] Nothing was committed: %s\n Why: a commit here has the records of the data and nothing else, on a branch that keeps it.\n Fix: %s", fn, what, fix))
	if (is.na(found$branch) || found$branch == "HEAD") fail("the repository is not on a branch, or has no commit yet.", "switch to the branch of your work, or make the first commit, and call again.")
	git <- function(...) .dw_places_git(found$root, c(...))
	if (git("rev-parse", "-q", "--verify", "MERGE_HEAD")$ok || git("rev-parse", "-q", "--verify", "CHERRY_PICK_HEAD")$ok ||
	    git("rev-parse", "-q", "--verify", "REVERT_HEAD")$ok || length(git("ls-files", "-u")$out)) {
		fail("a merge is not finished in this repository.", "finish it or abort it, and call again.")
	}
	if (is.null(message)) {
		at <- sort(unique(vapply(strsplit(found$names[found$ready], "/", fixed = TRUE), function(x) paste(utils::head(x[-length(x)], 2L), collapse = "/"), "")), method = "radix")
		message <- sprintf("Provenance manifests: %d file(s) in %s", length(files), paste(at, collapse = ", "))
	}
	list_file <- tempfile("dw_manifests_"); msg_file <- tempfile("dw_message_"); new_file <- tempfile("dw_new_")
	on.exit(unlink(c(list_file, msg_file, new_file)))
	put <- function(x, f) writeBin(charToRaw(paste0(paste(enc2utf8(x), collapse = "\n"), "\n")), f)
	from <- function(f) paste0("--pathspec-from-file=", shQuote(f))
	# Only what Git does not track goes into the index first: the commit takes
	# the others from the folder, and the index stays as it was if it fails.
	new <- setdiff(files, git("-c", "core.quotePath=false", "ls-files")$out)
	put(files, list_file); put(message, msg_file); put(new, new_file)
	run <- if (length(new)) git("--literal-pathspecs", "add", from(new_file)) else list(ok = TRUE)
	if (run$ok) run <- git("--literal-pathspecs", "commit", "--quiet", "--only", from(list_file), "-F", shQuote(msg_file))
	if (!run$ok && length(new)) git("--literal-pathspecs", "reset", "--quiet", from(new_file))
	if (!run$ok) fail(paste0("git says: ", paste(utils::tail(run$out, 5L), collapse = " ")), "settle what git says, and call again.")
	out$commit <- .dw_git_info(file.path(found$root, "cso_project.yml"))$commit
	.dw_msg(fn, sprintf("committed %d record(s) on %s (%s). Nothing was pushed.", length(files), found$branch, substr(out$commit, 1L, 8L)), v = v)
	invisible(out)
}

# One git command in a folder: its lines, and whether it succeeded.
.dw_places_git <- function(root, args) {
	out <- tryCatch(suppressWarnings(system2("git", c("-C", shQuote(root), args), stdout = TRUE, stderr = TRUE, timeout = max(60, .dw_git_timeout()))),
	                error = function(e) structure("git could not be run", status = 127L))
	list(out = `Encoding<-`(as.character(out), "UTF-8"), ok = is.null(attr(out, "status")))
}

#' The records that are new or changed and that Git would take
#' @return List: `root`, `branch`, `files` (from the root), `names` (project
#'   names) and `ready` (whether Teams has each file).
#' @keywords internal
#' @noRd
.dw_manifests_changed <- function(fn, ask = FALSE) {
	root <- .dw_str1(.try_get("rootFolder"))
	file <- .dw_find_project_file(if (is.na(root)) getwd() else root)
	places <- if (!is.na(file)) .dw_read_project(file)$places
	if (is.null(places)) .dw_places_none(fn, "This project does not set `places`.")
	root <- .dw_path_form(dirname(file))
	dirs <- c(raw = places$repo_raw, wrk = places$repo_wrk)
	here <- dirs[dir.exists(file.path(root, dirs))]
	files <- character(0)
	if (length(here)) {
		quiet <- c("-c", "core.quotePath=false")
		# Git tells `Data` from `data`, and Windows does not.
		here <- paste0(":(icase)", here)
		a <- .dw_places_git(root, c(quiet, "ls-files", "-m", "-o", "--exclude-standard", "--", shQuote(here)))
		b <- .dw_places_git(root, c(quiet, "diff", "--cached", "--name-only", "--relative", "--diff-filter=AMR", "--", shQuote(here)))
		gone <- .dw_places_git(root, c(quiet, "diff", "--cached", "--name-only", "--relative", "--diff-filter=D", "--", shQuote(here)))
		if (!a$ok && ask) return(list(files = character(0)))
		if (!a$ok) .dw_stop("MANIFEST_NOT_COMMITTED", sprintf("[cso_toolkit.%s] Nothing was committed: git does not answer in %s: %s\n Why: the records are kept in the project's Git repository.\n Fix: check that git is installed and that the folder is a repository.", fn, root, paste(utils::tail(a$out, 3L), collapse = " ")))
		# One that somebody is taking out of Git stays out.
		files <- setdiff(c(a$out, if (b$ok) b$out), if (gone$ok) gone$out)
		files <- files[endsWith(files, ".provenance.json") & !grepl("(^|/)_superseded/", files)]
		files <- sort(files[file.exists(file.path(root, files))], method = "radix")
		# A record that a read left says nothing of who saved the file.
		files <- files[!vapply(file.path(root, files), function(f) .dw_made_by_read(tryCatch(jsonlite::read_json(f), error = function(e) NULL)), NA)]
	}
	names <- files
	for (k in names(dirs)) {
		in_k <- startsWith(tolower(files), paste0(tolower(dirs[[k]]), "/"))
		names[in_k] <- paste0(k, "/", substring(files[in_k], nchar(dirs[[k]]) + 2L))
	}
	ready <- vapply(file.path(root, files), function(f) {
		rec <- tryCatch(jsonlite::read_json(f), error = function(e) NULL)
		length(names(rec)) > 0L && !.dw_str1(as.list(rec$places)$teams) %in% c("pending", "failed")
	}, NA, USE.NAMES = FALSE)
	list(root = root, branch = .dw_git_info(file.path(root, "cso_project.yml"))$branch, files = files, names = names, ready = as.logical(ready))
}

#' How many records wait for a commit, for the end of a run
#' @return A sentence, or `NULL`.
#' @keywords internal
#' @noRd
.dw_manifests_waiting <- function() {
	if (!identical(.dw_str1(.try_get("dw_mode")), "producer")) return(NULL)
	n <- tryCatch(length(.dw_manifests_changed("dw_run", ask = TRUE)$files), error = function(e) 0L)
	if (n) sprintf("%d manifest(s) of data files are not committed: dw_commit_manifests() commits them, and nothing else.", n)
}

#' What this branch's manifest says of a file of the deposit
#'
#' @param path A path in any of the three places.
#' @return `NULL` in a project without `places`, or for a file of none of its
#'   data folders. Else a list: `status` (`same`, `differs`, `missing`, `not
#'   committed`, `kept out of Git` when `.gitignore` leaves it out and the
#'   repository does not have it, or `not known` when git does not answer),
#'   `branch`, `commit` and `name`.
#' @keywords internal
#' @noRd
.dw_manifest_state <- function(path, git = TRUE) {
	if (is.na(.dw_str1(.try_get("rootFolder")))) return(NULL)
	at <- .dw_where(path, fn = "dw_publish")
	if (is.null(at)) return(NULL)
	ext <- ".provenance.json"
	mine <- paste0(at$repo, ext)
	info <- if (git) .dw_git_info(file.path(at$root, "cso_project.yml")) else list(branch = NA_character_, commit = NA_character_)
	out <- function(status) c(list(status = status, name = at$name), info)
	if (git) {
		ignored <- .dw_git_ignored(mine)
		if (is.na(ignored)) return(out("not known"))
		if (ignored) return(out("kept out of Git"))
	}
	if (!file.exists(mine)) return(out("missing"))
	shared <- if (!is.na(at$teams) && file.exists(at$teams)) at$teams else if (!is.na(at$z)) at$z else at$teams
	theirs <- if (is.na(shared)) NULL else .dw_sync_text(paste0(shared, ext))
	if (is.null(theirs) || !.dw_sync_same(.dw_sync_text(mine), theirs)) return(out("differs"))
	if (!git) return(out("same"))
	out(if (isTRUE(.dw_git_settled(mine, mine))) "same" else "not committed")
}

#' Say when the deposit has another version than this branch's manifest
#' @keywords internal
#' @noRd
.dw_manifest_look <- function(fn, path) {
	if (!.dw_str1(.try_get("dw_mode")) %in% c("reviewer", "publisher")) return(invisible(NULL))
	x <- .dw_manifest_state(path, git = FALSE)
	if (is.null(x) || x$status != "differs") return(invisible(NULL))
	# One that Git does not have cannot be pulled.
	if (isTRUE(.dw_git_ignored(paste0(.dw_where(path, fn = fn)$repo, ".provenance.json")))) return(invisible(NULL))
	.dw_warn("REVIEW_MANIFEST_DIFFERS", fn, path = path,
		message = sprintf("The deposit has another version of %s than the manifest of this branch describes.", x$name),
		why = "the branch is older or newer than the deposit, or the producer has not committed the manifest.",
		fix = "pull the branch; if it is up to date, ask the producer to run dw_commit_manifests() and push.")
}
