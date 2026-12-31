# =============================================================================
# dw_download -- save original source files, as published, in the raw data folder
# =============================================================================
#
# Some sources are files published at a web address that a project keeps as
# they are: a statistical office's bulk files, for example. Until now such a
# file was downloaded by hand and placed in the raw data folder, with no
# record of where it came from or when.
#
#   dw_download_raw()    downloads one file, checks it, and saves it with its
#                        provenance;
#   dw_download_files()  downloads a list of files, and leaves a manifest of
#                        the download in the records of the runs;
#   dw_unzip()           extracts a zip beside it, with a record of each file.
#
# None is part of a pipeline run: they are called by hand, when a source
# publishes a new edition. A run reads the raw data folder and never the
# network.
#
# Mode contract: the file goes to `teamsRawData`. In a producer session that
# is the deposit, and the file is also copied to the Z: drive when it is
# available. In a reviewer session it is the reviewer's sandbox: a reviewer
# may download, to check that the deposited files are still the publisher's,
# but never into the deposit or onto Z:. This is the one place where a
# reviewer session reaches the network; dw_use(<url>) and dw_api_fetch() do
# not.
#
# Which addresses: only those the profile lists in `dw_url_allowlist`, the
# rule dw_use(<url>) has.
#
# Provenance: <file>.provenance.json has the fields dw_save() writes, so
# dw_provenance_read() reads it. metadata$downloads has one entry for every
# completed download, oldest first, also when the file had not changed.
#
# R, Python (python/src/dw_download.py) and Stata (stata/src/dw_download_raw.ado,
# dw_download_files.ado). Parity case: conformance/cases/download_raw.json.

# The types of file that can be checked after a download.
.dw_download_types <- c("gz", "zip", "xlsx")

# -----------------------------------------------------------------------------
# Internal helpers
# -----------------------------------------------------------------------------

#' Stop in the toolkit's envelope, with a code when a script can act on it
#' @keywords internal
#' @noRd
.dw_download_stop <- function(fn, what, why, fix, code = NULL, path = NULL) {
	text <- paste0("[cso_toolkit.", fn, "] ", what, "\n  Why: ", why, "\n  Fix: ", fix)
	if (!is.null(code)) .dw_stop(code, text, path = path)
	stop(text, call. = FALSE)
}

#' Save an address to a file, and return what the server says about it
#'
#' The one place that reaches the network, so that the tests and the parity
#' case can stand in for it.
#' @param url Character. The address (`http://`, `https://` or `file://`).
#' @param path Character. Where to save it.
#' @return A list: `bytes`, `md5` (hex) and `last_modified`; `NA` for what the
#'   server does not say.
#' @keywords internal
#' @noRd
.dw_download_fetch <- function(url, path) {
	.require("httr")
	resp <- httr::GET(url, httr::write_disk(path, overwrite = TRUE), httr::timeout(1800))
	if (httr::http_error(resp)) {
		stop(sprintf("the server answered %s", httr::status_code(resp)), call. = FALSE)
	}
	headers <- httr::headers(resp)
	if (is.raw(headers)) {
		# A local file (file://): the header lines come as they are.
		lines <- strsplit(rawToChar(headers), "\r?\n")[[1]]
		lines <- lines[grepl("^[^:]+:", lines)]
		headers <- stats::setNames(as.list(trimws(sub("^[^:]+:", "", lines))), tolower(trimws(sub(":.*$", "", lines))))
	}
	said <- function(name) {
		x <- if (is.list(headers)) headers[[name]]
		if (is.null(x) || !nzchar(x[1])) NA_character_ else as.character(x[1])
	}
	md5 <- said("content-md5")
	if (!is.na(md5)) {
		.require("jsonlite")
		md5 <- tryCatch(paste(jsonlite::base64_dec(md5), collapse = ""), error = function(e) NA_character_)
	}
	bytes <- suppressWarnings(as.numeric(said("content-length")))
	# A body that the server encoded for the transfer has another size and
	# checksum than the file.
	if (!is.na(said("content-encoding"))) {
		bytes <- NA_real_
		md5 <- NA_character_
	}
	list(bytes = bytes, md5 = md5, last_modified = said("last-modified"))
}

#' Whether a gzip file reads to its end
#'
#' `gzfile()` reads a file that was cut short without complaint, so the
#' end of the file is checked against what was read. A gzip file ends with
#' the checksum (CRC-32) and the size (modulo 2^32) of the content of its
#' last member. A file of one member passes when the bytes read are that
#' size, as before. A file of several members (the UN publishes such
#' files) passes when its last bytes are the size and the checksum of the
#' last bytes read; R has no CRC-32 of its own, so those bytes are written
#' through `gzfile()` and the checksum is read from what it wrote.
#' @param path The file.
#' @param size Its size in bytes.
#' @return `TRUE` or `FALSE`.
#' @keywords internal
#' @noRd
.dw_download_gz_ends <- function(path, size) {
	if (size < 18) return(FALSE)
	con <- gzfile(path, "rb")
	read <- tryCatch({
		n <- 0
		while (length(piece <- readBin(con, "raw", 2^24))) n <- n + length(piece)
		n
	}, error = function(e) NA_real_, warning = function(w) NA_real_)
	close(con)
	if (is.na(read)) return(FALSE)
	raw_con <- file(path, "rb")
	seek(raw_con, size - 8)
	last <- readBin(raw_con, "raw", 8L)
	close(raw_con)
	end <- sum(as.numeric(last[5:8]) * 256^(0:3))
	if (read %% 2^32 == end) return(TRUE)
	if (end > read) return(FALSE)
	# Several members: the last `end` bytes read are the content of the last
	# member when the file is whole, and then their checksum is the file's.
	copy <- tempfile(fileext = ".gz")
	on.exit(unlink(copy), add = TRUE)
	same <- tryCatch({
		con <- gzfile(path, "rb")
		out <- gzfile(copy, "wb", compression = 1L)
		skip <- read - end
		while (skip > 0) skip <- skip - length(readBin(con, "raw", min(skip, 2^24)))
		while (length(piece <- readBin(con, "raw", 2^24))) writeBin(piece, out)
		close(out); close(con)
		copy_con <- file(copy, "rb")
		seek(copy_con, file.size(copy) - 8)
		copy_last <- readBin(copy_con, "raw", 8L)
		close(copy_con)
		identical(copy_last, last)
	}, error = function(e) FALSE, warning = function(w) FALSE)
	isTRUE(same)
}

#' Why a downloaded file cannot be kept, or `NULL` when it can
#'
#' The size and checksum the server gave, then the content: a gzip file must
#' read to its end, and a zip or Excel file must list its contents. The
#' first bytes are read first, because an error page saved under the file's
#' name opens as text without complaint.
#' @param path Character. The downloaded file.
#' @param type Character. `"gz"`, `"zip"` or `"xlsx"`.
#' @param said List. What [.dw_download_fetch()] returned.
#' @keywords internal
#' @noRd
.dw_download_problem <- function(path, type, said) {
	size <- file.size(path)
	if (is.na(size) || size == 0) return("nothing was received")
	if (isTRUE(size != said$bytes)) {
		return(sprintf("the download is incomplete (%s bytes of %s)", format(size, scientific = FALSE),
									 format(said$bytes, scientific = FALSE)))
	}
	if (!is.null(said$md5) && !is.na(said$md5) &&
			!identical(tolower(said$md5), tolower(unname(tools::md5sum(path))))) {
		return("the download is damaged (its checksum is not the server's)")
	}
	starts <- readBin(path, "raw", 2L)
	if (type == "gz") {
		if (!identical(starts, as.raw(c(0x1f, 0x8b)))) return("what the server sent is not a gzip file")
		if (!.dw_download_gz_ends(path, size)) return("the gzip file cannot be read to its end")
	} else {
		what <- if (type == "xlsx") "an Excel file" else "a zip file"
		if (!identical(starts, as.raw(c(0x50, 0x4b)))) return(paste("what the server sent is not", what))
		inside <- tryCatch(suppressWarnings(utils::unzip(path, list = TRUE)$Name), error = function(e) NULL)
		if (!length(inside)) return(paste0(sub("^an? ", "the ", what), " cannot be opened"))
		if (type == "xlsx" && !"[Content_Types].xml" %in% inside) return("what the server sent is not an Excel file")
	}
	NULL
}

#' The provenance of a file that is already there
#'
#' Stops when it cannot be used, so that a record of earlier downloads is
#' repaired and not lost.
#' @param side Character. Path of the `.provenance.json` file.
#' @return The record as a list; an empty list when there is none.
#' @keywords internal
#' @noRd
.dw_download_record <- function(side) {
	if (!file.exists(side)) return(list())
	has_names <- function(x) is.list(x) && (!length(x) || !is.null(names(x)))
	tryCatch({
		old <- jsonlite::read_json(side)
		if (is.null(old) || .dw_made_by_read(old)) old <- list()   # a read's record is replaced
		meta <- old$metadata
		if (!has_names(old) || !(is.null(meta) || has_names(meta))) stop("it is not a provenance record")
		done <- meta$downloads
		if (is.list(done) && !is.null(names(done))) done <- list(done)   # one download, not in a list
		if (!(is.null(done) || (is.list(done) && all(vapply(done, has_names, NA))))) stop("its downloads cannot be read")
		if (length(done)) old$metadata$downloads <- done
		old
	}, error = function(e) {
		.dw_download_stop("dw_download_raw", sprintf("The provenance file cannot be read: %s (%s). Nothing was saved.",
																							 side, conditionMessage(e)),
											why = "it holds the record of the earlier downloads of this file, which a new record would replace.",
											fix = "repair it, or move it away to start a new record; then call again.",
											code = "RECORD_NOT_READABLE", path = sub("\\.provenance\\.json$", "", side))
	})
}

#' The SHA-256 of a file that is there; `sha` when only SharePoint changed it
#'
#' SharePoint changes the bytes of an Excel file on upload, so a workbook with
#' the same content is the same file (issue 679).
#' @param sha,content Of the file it is compared with; `content` is `NA` when
#'   that is no workbook.
#' @return `NA` when there is no file.
#' @keywords internal
#' @noRd
.dw_sha_there <- function(f, sha, content = NA_character_) {
	if (!file.exists(f)) return(NA_character_)
	own <- tolower(.dw_sha256_file(f))
	if (own != sha && !is.na(content) && identical(.dw_content_sha256(f), content)) sha else own
}

#' Whether a record is that of a file that is there: by its SHA-256, or, for a
#' workbook, its content
#' @keywords internal
#' @noRd
.dw_rec_is_of <- function(rec, shas, content = NA_character_) {
	tolower(.dw_str1(rec$sha256)) %in% shas[!is.na(shas)] || (!is.na(content) && identical(.dw_str1(rec$content_sha256), content))
}

#' The place of the original, as the messages of a download name it
#' @keywords internal
#' @noRd
.dw_home_label <- function(at) c(repo = "the repository", teams = "the deposit", z = "Z:")[[at$home]]

#' Copy a file beside its target, then rename it
#'
#' So that a copy that stops half way never has the file's name.
#' @keywords internal
#' @noRd
.dw_download_put <- function(from, to) {
	part <- paste0(to, ".part")
	on.exit(if (!dir.exists(part)) unlink(part))
	ok <- suppressWarnings({
		dir.create(dirname(to), recursive = TRUE, showWarnings = FALSE)
		file.copy(from, part, overwrite = TRUE) && identical(file.size(part), file.size(from)) && file.rename(part, to)
	})
	if (!isTRUE(ok)) stop("could not write ", to, call. = FALSE)
	invisible(to)
}

# -----------------------------------------------------------------------------
# dw_download_raw
# -----------------------------------------------------------------------------

#' Download an original source file into the raw data folder
#'
#' Saves a file that a source publishes at a web address, unchanged, under
#' `teamsRawData`, with a provenance record beside it. For files a project
#' keeps as published, such as a statistical office's bulk files. It is
#' called by hand when there is a new edition, never by a pipeline run.
#'
#' The download goes to a temporary file first and is checked there: its
#' size and checksum, when the server gives them, and its content (a gzip
#' file must read to its end; a zip or Excel file must list its contents).
#' A download that fails a check never reaches the folder.
#'
#' A file that is already there with the same content is kept, and the
#' download is added to its record. One with a different content stops the
#' call, unless `overwrite = TRUE`. Only a producer may ask for that.
#'
#' The file that `overwrite = TRUE` replaces is never lost. It is kept first,
#' with its record, in the folder `_superseded` beside it, in each place that
#' is overwritten, as `<name>__<fetch time>__<start of its SHA-256>.<ext>`.
#' The call shows the note `DOWNLOAD_REPLACED`, which says where and how large
#' it is (see [dw_warnings()]). A file that cannot be kept is not replaced: in
#' the raw data folder the call stops, and in the deposit or on Z: it warns.
#' The toolkit never deletes a kept file.
#'
#' In a producer session the file is saved in the deposit and copied to the
#' Z: drive when it is available. Each place gets the file and then, at
#' once, its record. When only the copy fails, the call warns and the file
#' stays saved; the next call completes the copy. In a reviewer session
#' `teamsRawData` is the reviewer's sandbox, and the call stops if it is the
#' deposit: a reviewer may download, to check that the deposited files are
#' still the publisher's, but never into the deposit.
#'
#' In a project whose `cso_project.yml` sets `places` (from v0.23.0), a
#' producer's download is kept in the repository, on Teams and on Z:, as
#' [dw_save()] keeps a file. The call stops when the copy on Teams cannot be
#' made (`SAVE_COPY_FAILED`); the original and its record stay. An Excel
#' workbook is compared by its content, in every project, since SharePoint
#' changes the rest of a file that is uploaded.
#'
#' @section The record:
#' `<file>.provenance.json` has the fields [dw_save()] writes (`path`,
#' `format`, `written_at`, `user`, `dw_mode`, `vintage`, `sha256`), so
#' [dw_provenance_read()] reads it. Under `metadata` it has the address
#' (`url`), the size (`bytes`), the time of the last download
#' (`fetched_at`) and `downloads`: one entry for every completed download,
#' oldest first, with its time, user, size, checksum, status, the date of
#' the file on the server (`last_modified`) and, when the download replaced
#' a file, the checksum of that file (`replaced_sha256`) and the name it is
#' kept under (`kept_as`). `written_at`, `user` and `dw_mode` say who saved the file that is there now; they are
#' empty for a file that was placed by hand.
#'
#' @param url Character. The address of the file: `http://`, `https://` or
#'   `file://`. It must match `dw_url_allowlist`, which the project profile
#'   sets.
#' @param rel_path Character. Where to save it, relative to `teamsRawData`
#'   and inside it: no `..`, drive or root. The name ends in `.gz`, `.zip`
#'   or `.xlsx`, the types that can be checked.
#' @param vintage Character or `NULL`. The edition, such as `"2024"`.
#' @param overwrite Logical. Replace a file whose content is different, and
#'   keep the one it replaces. A reviewer session stops.
#' @param fill_z Character or `NULL`. Reviewer mode only: whether a file that
#'   equals the deposit's and is not on Z: is added there, as in [dw_save()].
#'   `NULL` (the default) takes the session's `dw_fill_z`.
#' @param replace Renamed `overwrite` in v0.21.0; a call that uses it stops.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return A data frame with one row: `file` (`rel_path`), `status`
#'   (`"new"`, `"same"` or `"replaced"`), `bytes`, `sha256`, `last_modified`
#'   (the date of the file on the server, `NA` when it gives none) and
#'   `same_as_deposit` (does the file equal the one at the same place under
#'   `teamsRawDataCanonical`; `NA` when the deposit does not have it), and
#'   `z` and `z_filled_by` (in a reviewer session, for a file equal to the
#'   deposit's: what Z: has at its place, and who put it there if a review
#'   did; else `NA`).
#'
#' @examples
#' # A source file, here a local one, stands for the publisher's site
#' site <- tempfile("site_"); raw <- tempfile("raw_")
#' dir.create(site)
#' con <- gzfile(file.path(site, "population.csv.gz"), "wb")
#' writeLines(c("area,value", "BFA,22"), con); close(con)
#' address <- paste0("file:///", gsub("\\\\", "/", normalizePath(site)), "/population.csv.gz")
#'
#' teamsRawData <- raw; teamsRawDataCanonical <- raw
#' dw_url_allowlist <- "^file://"
#' dw_download_raw(address, "census/2024/population.csv.gz", vintage = "2024", verbose = FALSE)
#' # A second download finds the same file, and adds itself to the record
#' dw_download_raw(address, "census/2024/population.csv.gz", vintage = "2024", verbose = FALSE)$status
#' rm(teamsRawData, teamsRawDataCanonical, dw_url_allowlist)
#' @seealso [dw_download_files()] for a list of files with a manifest;
#'   [dw_provenance_read()] to read the record; [dw_use()] for small
#'   reference files frozen from a web address.
#' @family io
#' @export
dw_download_raw <- function(url, rel_path, vintage = NULL, overwrite = FALSE, fill_z = NULL, verbose = NULL, debug = NULL, replace) {
	fn <- "dw_download_raw"
	.dw_args_renamed(fn, c(replace = "overwrite"), !missing(replace))
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
	if (!one(url) || !grepl("^(https?|file)://", url)) {
		.dw_download_stop(fn, "`url` must be one address that starts with http://, https:// or file://.",
											why = "it is where the file is published.",
											fix = "pass the full address of one file.")
	}
	if (!one(rel_path)) {
		.dw_download_stop(fn, "`rel_path` must be one path.", why = "it says where the file is saved, under teamsRawData.",
											fix = "pass a path from the raw data folder, such as \"source/2024/file.csv.gz\".")
	}
	if (!is.null(vintage) && !one(vintage)) {
		.dw_download_stop(fn, "`vintage` must be one string, or NULL.", why = "it names the edition in the file's record.",
											fix = "pass the edition, such as vintage = \"2024\", or leave it out.")
	}
	if (!is.logical(overwrite) || length(overwrite) != 1L || is.na(overwrite)) {
		.dw_download_stop(fn, "`overwrite` must be TRUE or FALSE.",
											why = "it says whether a file with a different content may be replaced.",
											fix = "pass overwrite = TRUE only after finding out what changed.")
	}
	.dw_not_publisher(fn, "downloads nothing")
	fill_z <- .dw_fill_z(fn, fill_z)
	.dw_reviewer_no_overwrite(fn, "a downloaded file", overwrite)
	rel <- gsub("\\\\", "/", rel_path)
	if (grepl("^([A-Za-z]:|/|~)", rel) || any(strsplit(rel, "/", fixed = TRUE)[[1]] == "..")) {
		.dw_download_stop(fn, sprintf("The place must be inside the raw data folder: %s", rel_path),
											why = "a path with \"..\", a drive or a root would save the file somewhere else.",
											fix = "give a path from the raw data folder, without \"..\".")
	}
	name <- basename(rel)
	type <- tolower(tools::file_ext(name))
	if (!type %in% .dw_download_types) {
		.dw_download_stop(fn, sprintf("%s: a file of this type cannot be checked, so it is not downloaded.", name),
											why = "a download is kept only when its content can be checked: .gz, .zip and .xlsx files.",
											fix = "download the compressed file the source publishes, or place this file by hand.",
											code = "FORMAT_NOT_SUPPORTED")
	}
	if (!.is_allowlisted_url(url)) {
		allow <- .try_get("dw_url_allowlist")
		.dw_download_stop(fn, sprintf("This address is not in `dw_url_allowlist`: %s", url),
											why = sprintf("the toolkit fetches only from the sites the project profile lists (now: %s).",
																		if (!length(allow) || all(is.na(allow))) "<empty>" else paste(allow, collapse = ", ")),
											fix = "add the site to dw_url_allowlist in the project profile.",
											code = "NETWORK_NOT_ALLOWED")
	}
	raw_root <- .try_get("teamsRawData")
	if (!one(raw_root)) {
		.dw_download_stop(fn, "The project profile is not loaded: `teamsRawData` is not set, so nothing was downloaded.",
											why = "the file is saved under the raw data folder that the profile sets.",
											fix = "source the project profile, then call again.")
	}
	.require("digest")
	.require("jsonlite")
	dest <- file.path(raw_root, rel)
	mode <- .dw_mode(fn)
	if (is.na(mode)) mode <- "unknown"
	reviewer <- identical(mode, "reviewer")
	if (reviewer && (isTRUE(dw_is_canonical(dest)) || isTRUE(.dw_path_is_under_z(dest)))) {
		.dw_download_stop(fn, sprintf("A reviewer session does not download into the deposit: %s", dest),
											why = "only a producer session writes to the deposit and to Z:.",
											fix = "use the profile's reviewer mode, where teamsRawData is your sandbox.",
											code = "WRITE_NOT_ALLOWED", path = dest)
	}
	# The places: the raw data folder and, for a producer only, the copies
	# that dw_save() also makes.
	# In a project that sets `places`, the original's place first.
	at <- if (identical(mode, "producer")) .dw_save_at(dest, compare = FALSE)
	if (!is.null(at)) dest <- at$path
	mirrors <- if (!is.null(at)) list(teams = at$teams_copy, z = at$z_copy) else if (identical(mode, "producer")) .dw_remote_mirrors(dest) else list()
	places <- c("the raw data folder" = dest, "the deposit" = mirrors$teams %||% NA_character_,
							"Z:" = mirrors$z %||% NA_character_)
	if (!is.null(at)) names(places)[1] <- .dw_home_label(at)
	places <- places[!is.na(places) & nzchar(places)]
	sides <- stats::setNames(paste0(places, ".provenance.json"), names(places))
	records <- lapply(sides, .dw_download_record)   # read before anything is written
	.dw_dbg(fn, "places: ", paste(places, collapse = " | "), d = d)

	.dw_msg(fn, "Downloading ", name, v = v)
	tmp <- tempfile("dw_download_", fileext = paste0("_", name))
	on.exit(unlink(tmp), add = TRUE)
	said <- tryCatch(.dw_download_fetch(url, tmp), error = function(e) {
		.dw_download_stop(fn, sprintf("%s could not be downloaded: %s. Nothing was saved.", name, conditionMessage(e)),
											why = sprintf("the address is %s", url),
											fix = "check the address and the connection, then call again.",
											code = if (startsWith(conditionMessage(e), "the server answered")) "SOURCE_REFUSED" else "SOURCE_NO_ANSWER")
	})
	problem <- .dw_download_problem(tmp, type, said)
	if (!is.null(problem)) {
		.dw_download_stop(fn, sprintf("%s: %s. Nothing was saved.", name, problem),
											why = "a file that is incomplete or of another type would be read as the source's.",
											fix = "call again; if it happens again, open the address in a browser to see what the site sends.",
											code = "COPY_DAMAGED")
	}
	bytes <- unname(file.size(tmp))
	sha <- tolower(.dw_sha256_file(tmp))

	# Every place is looked at before any of them is written to.
	content <- if (.dw_is_workbook(tmp)) .dw_content_sha256(tmp) else NA_character_
	was <- vapply(places, .dw_sha_there, "", sha = sha, content = content)
	has <- !is.na(was)
	same <- has & was == sha
	different <- has & !same
	if (any(different) && !isTRUE(overwrite)) {
		.dw_download_stop(fn, sprintf("%s is different from the file already in %s. Nothing was saved.\n  %s", name,
																	paste(names(places)[different], collapse = " and "),
																	paste(places[different], collapse = "\n  ")),
											why = "a file that is there is never replaced unless asked: the source may have corrected it, or the file there may be another one.",
											fix = if (reviewer) "find out what changed. A reviewer session does not replace the file: delete the sandbox copy, then call again."
											else "find out what changed; then call again with overwrite = TRUE.",
											code = "FILE_DIFFERS", path = unname(places[different][1]))
	}
	# With `places`, a file that a colleague already saved is not new.
	first_same <- if (is.null(at)) same[[1]] else any(same) && !any(different)
	status <- if (any(different)) "replaced" else if (first_same) "same" else "new"

	# Each file that is about to be replaced is kept first, where it is (#601).
	# Where that cannot be done, the file is not replaced: in the raw data
	# folder the call stops, and elsewhere it warns, as for a failed copy.
	cannot <- function(path, why) stop(why, call. = FALSE)
	kept <- stats::setNames(vector("list", length(places)), names(places))   # NULL: nothing replaced
	for (place in names(places)[different]) {
		kept[[place]] <- tryCatch({
			.dw_keep_folder(places[[place]], fail = cannot)
			.dw_keep_copy(places[[place]], ext = .dw_download_ext(name), fail = cannot)
		}, error = function(e) conditionMessage(e))
		if (is.character(kept[[place]]) && place == names(places)[1]) {
			.dw_download_stop(fn, sprintf("The file that would be replaced could not be kept: %s (%s). Nothing was replaced.",
																		places[[place]], kept[[place]]),
												why = "an overwrite never drops a file that a result may have been made from.",
												fix = sprintf("check that you can write to the %s folder beside it, then call again.", .DW_KEPT_DIR))
		}
	}
	kept_as <- function(place) paste0(.DW_KEPT_DIR, "/", basename(kept[[place]]$kept))
	first <- names(places)[different][1]

	now <- .dw_now_iso()
	user <- .dw_current_user()
	text <- function(x) if (is.null(x) || !length(x)) NA_character_ else as.character(x)[1]

	# The earlier downloads recorded in any place, once each, oldest first.
	history <- unique(unlist(lapply(unname(records), function(r) r$metadata$downloads), recursive = FALSE))
	history <- history[order(vapply(history, function(x) text(x$fetched_at), ""), method = "radix")]

	# A file that stays is described as it is: a workbook with the same content
	# can have other bytes than the ones that came now. Its record is the first
	# that describes it: the one of the repository can be that of an earlier file.
	own_sha <- sha
	own_bytes <- bytes
	from <- tmp
	own <- NULL
	if (first_same) {
		there <- places[[which(same)[1]]]
		its_sha <- tolower(.dw_sha256_file(there))
		own <- Find(function(r) .dw_rec_is_of(r, c(sha, its_sha), content), records)
		own_sha <- if (is.null(own)) its_sha else tolower(text(own$sha256))
		if (own_sha != sha) {
			own_bytes <- unname(file.size(there))
			from <- there
			if (own_sha != its_sha && is.numeric(own$metadata$bytes)) own_bytes <- own$metadata$bytes[1]
		}
	}

	# Fields that this function does not set, such as a note, are kept.
	prov <- if (is.null(own)) Find(length, records) else own
	if (is.null(prov)) prov <- list()
	had <- own$places
	# Who saved these bytes, and when. Not known for a file placed by hand.
	known <- !is.null(own)
	saved <- if (!first_same) list(now, user, mode)
		else if (known) lapply(prov[c("written_at", "user", "dw_mode")], text)
		else list(NA_character_, NA_character_, NA_character_)
	# What saved them; a record from before v0.21.0 does not say (#600).
	with <- if (!first_same) .dw_written_with() else if (known && is.list(prov$written_with)) prov$written_with else NA_character_
	fields <- list(path = if (is.null(at)) dest else at$name, format = type, written_at = saved[[1]], user = saved[[2]], dw_mode = saved[[3]],
								 written_with = with, vintage = text(vintage), sha256 = own_sha)
	prov[names(fields)] <- fields
	prov$content_sha256 <- if (!is.na(content)) content   # NULL also drops the earlier file's
	prov$z_copy <- NULL   # the mark of a copy that a review put on Z: this is the producer's file
	if (is.null(prov$metadata)) prov$metadata <- list()
	prov$metadata$url <- url
	prov$metadata$bytes <- own_bytes
	prov$metadata$fetched_at <- now
	prov$metadata$downloads <- c(history, list(list(
		fetched_at = now, user = user, last_modified = text(said$last_modified),
		bytes = bytes, sha256 = sha, status = status,
		replaced_sha256 = if (any(different)) unname(was[[first]]) else NA_character_,
		kept_as = if (any(different) && is.list(kept[[first]])) kept_as(first) else NA_character_)))
	prov$places <- NULL
	prov <- c(prov[names(prov) != "metadata"], if (!is.null(at)) list(places = as.list(at$pending)), prov["metadata"])
	side_tmp <- tempfile("dw_download_", fileext = ".json")
	on.exit(unlink(side_tmp), add = TRUE)
	record <- function() {
		txt <- jsonlite::toJSON(prov, auto_unbox = TRUE, pretty = TRUE, na = "null", null = "null", digits = NA)
		if (is.null(at)) writeLines(txt, side_tmp, useBytes = TRUE)
		else writeBin(charToRaw(paste0(enc2utf8(as.character(txt)), "\n")), side_tmp)   # LF: Git keeps it
	}
	record()

	save_in <- function(place) {
		if (is.character(kept[[place]])) stop("the file there could not be kept: ", kept[[place]], call. = FALSE)
		if (!same[[place]]) .dw_download_put(from, places[[place]])
		.dw_download_put(side_tmp, sides[[place]])
	}
	tryCatch(save_in(1L), error = function(e) {
		.dw_download_stop(fn, sprintf("%s: %s", name, conditionMessage(e)),
											why = "the file or its record could not be written in the raw data folder.",
											fix = "close the file if it is open, check the folder, then call again.")
	})
	written <- names(places)[1]
	for (place in names(places)[-1]) tryCatch({
		save_in(place)
		written <- c(written, place)
	}, error = function(e) {
		.dw_warn("DOWNLOAD_COPY_FAILED", fn, path = dest,
			message = sprintf("%s is saved in the raw data folder, but the copy to %s failed: %s", name, place, conditionMessage(e)),
			why = sprintf("%s has an earlier version of the file, or none, or not its record.", place),
			fix = sprintf("when %s can be reached, call again; the call completes the copy.", place))
	})

	if (!is.null(at)) {
		made <- .dw_places_made(at, c("the deposit" = "teams", "Z:" = "z")[written], had)
		prov$places <- as.list(made)
		record()
		for (f in c(sides[written], if (at$home != "repo") paste0(at$repo, ".provenance.json"))) .dw_download_put(side_tmp, f)
	}
	replaced <- intersect(names(places)[different], written)
	if (length(replaced)) {
		as <- vapply(replaced, kept_as, "")
		where <- vapply(unique(as), function(x) paste(replaced[as == x], collapse = " and "), "")
		.dw_warn("DOWNLOAD_REPLACED", fn, path = places[[replaced[1]]],
						 sprintf("%s was replaced in %s by a file that is different.", name, paste(replaced, collapse = " and ")),
						 why = "overwrite was given, and what the address sends now is not the file that was there.",
						 fix = sprintf("nothing, if you meant to bring the new file. The earlier one is kept beside it: %s.",
													 paste(sprintf("%s (%.0f bytes)%s", unique(as),
																				 vapply(unique(as), function(x) file.size(kept[[replaced[as == x][1]]]$kept), 0),
																				 if (length(where) > 1L) paste0(" in ", where) else ""), collapse = ", ")))
	}

	.dw_msg(fn, name, ": ", status, if (length(replaced)) paste0(" (in ", paste(replaced, collapse = " and "), ")"),
					v = v)
	.dw_run_fetch(fn, dest, status, url = url, rec = prov)
	if (!is.null(at)) {
		.dw_places_say(at, made, fn, name)
		.dw_base_set(at$root, at$name, .dw_base_key(at$path))
	}
	canonical <- .try_get("teamsRawDataCanonical")
	deposit <- if (one(canonical)) file.path(canonical, rel) else NA_character_
	as_deposit <- if (!is.na(deposit) && file.exists(deposit)) identical(.dw_sha_there(deposit, sha, content), sha) else NA
	# A reviewer's download that gives the deposit's file again also looks at
	# the file's place on Z: (dw_review.R).
	z <- if (reviewer && isTRUE(as_deposit) && exists(".dw_z_check", mode = "function")) .dw_z_check(fn, dest, if (identical(tolower(.dw_sha256_file(deposit)), sha)) "same" else "same rows", sha, fill_z)
	data.frame(file = rel, status = status, bytes = bytes, sha256 = sha,
						 last_modified = text(said$last_modified),
						 same_as_deposit = as_deposit,
						 z = if (is.null(z)) NA_character_ else z$status, z_filled_by = if (is.null(z)) NA_character_ else z$filled_by,
						 stringsAsFactors = FALSE)
}

# -----------------------------------------------------------------------------
# dw_download_files
# -----------------------------------------------------------------------------

#' Copy the folder of a download to the shared stores, if they lack it
#'
#' Add-only, as for the folder of a run: a folder that a store has is never
#' written into. Under another name first, then renamed. A copy that fails
#' warns and stops nothing.
#' @keywords internal
#' @noRd
.dw_download_mirror <- function(records_dir, root, dir, v = TRUE) {
	sector <- basename(dirname(dirname(dir)))
	mirrors <- .dw_run_records_mirrors(records_dir, root)
	for (m in names(mirrors)) {
		dest <- file.path(mirrors[[m]], sector, "runs", basename(dir))
		res <- tryCatch({
			if (dir.exists(dest)) return(invisible(NULL))
			tmp <- file.path(dirname(dest), paste0(".", basename(dir), ".copying"))
			unlink(tmp, recursive = TRUE)
			if (!dir.create(tmp, recursive = TRUE, showWarnings = FALSE)) stop("the folder could not be made")
			for (f in list.files(dir, recursive = TRUE, all.files = TRUE, no.. = TRUE)) {
				dir.create(dirname(file.path(tmp, f)), recursive = TRUE, showWarnings = FALSE)
				if (!file.copy(file.path(dir, f), file.path(tmp, f))) {
					unlink(tmp, recursive = TRUE)
					stop("could not copy ", f)
				}
			}
			if (!.dw_run_rename(tmp, dest)) {
				unlink(tmp, recursive = TRUE)
				if (!dir.exists(dest)) stop("could not name the copy")
			}
			"copied"
		}, error = function(e) {
			.dw_warn("DOWNLOAD_RECORD_NOT_COPIED", "dw_download_files",
				message = sprintf("The record of this download was not copied to %s: %s", mirrors[[m]], conditionMessage(e)),
				why = "the folder for records there cannot be written to; the download itself is not affected.",
				fix = sprintf("copy the folder %s there by hand.", dir))
			NULL
		})
		if (identical(res, "copied")) .dw_msg("dw_download_files", "Record copied to ", dest, v = v)
	}
	invisible(NULL)
}

#' Download a list of source files, and keep a manifest of the download
#'
#' Calls [dw_download_raw()] for each file of a list, such as the files of
#' one edition of a source. A file that fails does not stop the others: the
#' errors come together at the end.
#'
#' @section The manifest:
#' When the project profile sets `dw_records_dir`, the download leaves
#' `download.json` in a folder of its own beside the folders of the runs:
#' `<dw_records_dir>/<sector>/runs/<run>/`, where `<run>` is the time the
#' download began (UTC), the mode and the user, as for [dw_run()]. It says
#' who downloaded, when, in which mode and from which commit, and has one
#' entry for every file of the list, also for one that failed: its `key`,
#' `file`, `url`, `status` (`new`, `same`, `replaced` or `failed`), `bytes`,
#' `sha256`, `last_modified`, `same_as_deposit`, `z`, `z_filled_by`, and the
#' `error` of a file that failed. It is written before the errors stop the call. A producer's
#' download copies the folder to the shared stores, where it is added and
#' never replaced; a reviewer's stays on the reviewer's computer. Without
#' `dw_records_dir` no manifest is written, and the call says so.
#'
#' @param files Data frame with one row per file and the columns `key` (a
#'   short name, different for each file), `url` and `rel_path`, as
#'   [dw_download_raw()] takes them.
#' @param sector Character. The sector the files belong to: the manifest
#'   goes to its folder of the records.
#' @param vintage Character or `NULL`. The edition, written to each file's
#'   record and to the manifest.
#' @param overwrite Character. The `key` of each file that may replace a file
#'   with a different content. None by default; a reviewer session stops.
#' @param fill_z Character or `NULL`. Reviewer mode only: whether a file that
#'   equals the deposit's and is not on Z: is added there, as in [dw_save()].
#'   `NULL` (the default) takes the session's `dw_fill_z`.
#' @param replace Renamed `overwrite` in v0.21.0; a call that uses it stops.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return A data frame with one row per file that was downloaded, as
#'   [dw_download_raw()] returns them, with `key` first. Its attribute
#'   `"record"` is the path of the manifest, or `NULL` when none was
#'   written.
#'
#' @examples
#' # Two source files, here local ones, stand for the publisher's site
#' site <- tempfile("site_"); raw <- tempfile("raw_")
#' dir.create(site)
#' for (f in c("population", "births")) {
#'   con <- gzfile(file.path(site, paste0(f, ".csv.gz")), "wb")
#'   writeLines(c("area,value", "BFA,22"), con); close(con)
#' }
#' at <- paste0("file:///", gsub("\\\\", "/", normalizePath(site)), "/")
#' files <- data.frame(key = c("pop", "births"),
#'                     url = paste0(at, c("population.csv.gz", "births.csv.gz")),
#'                     rel_path = paste0("census/2024/", c("population.csv.gz", "births.csv.gz")))
#'
#' teamsRawData <- raw; teamsRawDataCanonical <- raw
#' dw_url_allowlist <- "^file://"
#' dw_download_files(files, sector = "census", vintage = "2024", verbose = FALSE)
#' rm(teamsRawData, teamsRawDataCanonical, dw_url_allowlist)
#' @seealso [dw_download_raw()] for one file; [dw_run()] for the folders of
#'   the runs.
#' @family io
#' @export
dw_download_files <- function(files, sector, vintage = NULL, overwrite = character(0), fill_z = NULL, verbose = NULL, debug = NULL, replace) {
	fn <- "dw_download_files"
	.dw_args_renamed(fn, c(replace = "overwrite"), !missing(replace))
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
	cols <- c("key", "url", "rel_path")
	if (!is.data.frame(files) || !all(cols %in% names(files)) || !nrow(files)) {
		.dw_download_stop(fn, "`files` must be a data frame with at least one row and the columns key, url and rel_path.",
											why = "it lists the files to download: a short name, the address and the place of each.",
											fix = "pass one row per file, for example read from a CSV file kept with the project's metadata.")
	}
	files <- data.frame(lapply(files[cols], as.character), stringsAsFactors = FALSE)
	if (anyNA(files) || any(!nzchar(as.matrix(files))) || anyDuplicated(files$key) || anyDuplicated(files$rel_path)) {
		.dw_download_stop(fn, "`files` has an empty value, or the same key or rel_path twice.",
											why = "each file is named by its key and saved in a place of its own.",
											fix = "give every row a key, an address and a place, each key and place once.")
	}
	if (!one(sector) || !identical(sector, .dw_run_safe_name(sector))) {
		.dw_download_stop(fn, "`sector` must be one name, of letters, digits, dots, dashes and underscores.",
											why = "the manifest of the download goes to the sector's folder of the records.",
											fix = "pass the sector's short name, such as sector = \"census\".")
	}
	if (!is.null(vintage) && !one(vintage)) {
		.dw_download_stop(fn, "`vintage` must be one string, or NULL.", why = "it names the edition in the records.",
											fix = "pass the edition, such as vintage = \"2024\", or leave it out.")
	}
	overwrite <- as.character(overwrite)
	.dw_not_publisher(fn, "downloads nothing")
	fill_z <- .dw_fill_z(fn, fill_z)
	.dw_reviewer_no_overwrite(fn, "a downloaded file", length(overwrite) > 0L)
	unknown <- setdiff(overwrite, files$key)
	if (length(unknown)) {
		.dw_download_stop(fn, sprintf("`overwrite` names a file that is not in the list: %s", paste(unknown, collapse = ", ")),
											why = sprintf("it takes the keys of the files that may replace a different file (the keys are: %s).",
																		paste(files$key, collapse = ", ")),
											fix = "name the files by their key.")
	}

	# The folder of this download in the records of the runs, when the
	# profile says where they are.
	mode <- .dw_run_global_str("dw_mode")
	if (is.na(mode)) mode <- "local"
	user <- .dw_run_user()
	root <- .dw_run_global_str("projectFolder")
	records_dir <- if (!is.na(root) && dir.exists(root)) tryCatch(
		.dw_run_records_dir(normalizePath(root, winslash = "/")),
		error = function(e) {
			.dw_download_stop(fn, "`dw_records_dir` in the project profile must be one folder name; nothing was downloaded.",
			                  why = "it names the folder that keeps the records of the runs, one sub-folder per sector.",
			                  fix = "set it to one path, such as dw_records_dir <- \"records\", or remove it.")
		})
	run_dir <- if (!is.null(records_dir)) .dw_run_folder(records_dir, sector, mode, if (nzchar(user)) user else "unknown")
	record <- if (!is.null(run_dir)) file.path(run_dir, "download.json")
	if (is.null(record)) {
		.dw_msg(fn, "No manifest of this download is written: the project profile does not set dw_records_dir.", v = v)
	}
	started <- .dw_now_iso()

	failed <- character(0)
	done <- list()
	listed <- vector("list", nrow(files))
	for (i in seq_len(nrow(files))) {
		entry <- list(key = files$key[i], file = gsub("\\\\", "/", files$rel_path[i]), url = files$url[i])
		tryCatch({
			r <- dw_download_raw(files$url[i], files$rel_path[i], vintage = vintage, overwrite = files$key[i] %in% overwrite,
													 fill_z = fill_z, verbose = v, debug = d)
			done[[i]] <- cbind(key = files$key[i], r, stringsAsFactors = FALSE)
			listed[[i]] <- c(entry, as.list(r[1, setdiff(names(r), "file"), drop = FALSE]))
		}, error = function(e) {
			failed <<- c(failed, paste0(files$key[i], ": ", conditionMessage(e)))
			listed[[i]] <<- c(entry, list(status = "failed", error = conditionMessage(e)))
		})
	}
	result <- do.call(rbind, done)
	if (is.null(result)) {
		result <- data.frame(key = character(0), file = character(0), status = character(0), bytes = numeric(0),
												 sha256 = character(0), last_modified = character(0), same_as_deposit = logical(0),
												 z = character(0), z_filled_by = character(0),
												 stringsAsFactors = FALSE)
	}
	rownames(result) <- NULL

	if (!is.null(record)) {
		written <- tryCatch({
			.require("jsonlite")
			git <- .dw_git_info(file.path(root, ".git"))
			branch <- .dw_run_global_str("repoBranch"); if (is.na(branch)) branch <- git$branch
			commit <- .dw_run_global_str("repoCommit"); if (is.na(commit) && !is.na(git$commit)) commit <- substr(git$commit, 1L, 7L)
			out <- list(format = "dw_download.record/1", run = basename(run_dir), started = started, finished = .dw_now_iso(),
									sector = sector, vintage = if (is.null(vintage)) NA_character_ else vintage,
									mode = mode, user = user, branch = branch, commit = commit, toolkit = dw_toolkit_version(),
									files_listed = nrow(files), files_failed = length(failed), files = listed)
			dir.create(run_dir, recursive = TRUE, showWarnings = FALSE)
			con <- file(record, open = "wb")
			writeLines(enc2utf8(jsonlite::toJSON(out, auto_unbox = TRUE, null = "null", na = "null", pretty = TRUE, digits = NA)),
								 con, sep = "\n", useBytes = TRUE)
			close(con)
			TRUE
		}, error = function(e) {
			.dw_warn("DOWNLOAD_NO_MANIFEST", fn,
				message = sprintf("The manifest of this download could not be written: %s", conditionMessage(e)),
				why = "the records folder cannot be written to; the files themselves are not affected.",
				fix = sprintf("check the records folder (%s), then call again.", run_dir))
			FALSE
		})
		if (isTRUE(written)) {
			.dw_msg(fn, "Manifest: ", record, v = v)
			if (identical(mode, "producer")) .dw_download_mirror(records_dir, normalizePath(root, winslash = "/"), run_dir, v = v)
		} else {
			record <- NULL
		}
	}
	if (length(failed)) {
		.dw_download_stop(fn, sprintf("%d of %d files failed:\n  %s%s", length(failed), nrow(files),
																	paste(gsub("\n", "\n    ", failed), collapse = "\n  "),
																	if (!is.null(record)) paste0("\n  Manifest: ", record) else ""),
											why = "the other files were downloaded; each error above says what stopped its file.",
											fix = "deal with each error, then call again: a file that is already there is kept.")
	}
	attr(result, "record") <- record
	result
}

# -----------------------------------------------------------------------------
# dw_unzip
# -----------------------------------------------------------------------------
# The files of a zip, beside it: raw/x/pop.zip gives the folder raw/x/pop. Each
# file has a record that names the zip and its SHA-256, and unzip_manifest.json
# lists them. dw_use() then reads them as any other file. The same in Python
# (dw_download.py) and Stata (dw_unzip.ado); parity case unzip.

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

#' The checksum (CRC-32) that a zip gives for each of its files
#'
#' `utils::unzip()` does not say when a file's bytes are not those it was made
#' from, so the zip's own list is read: the end of the file says where it is.
#' @return Hex strings without leading zeros, in the order of
#'   `utils::unzip(list = TRUE)`; `NULL` when the list cannot be read.
#' @keywords internal
#' @noRd
.dw_unzip_crc <- function(path) {
	con <- file(path, "rb")
	on.exit(close(con))
	total <- file.size(path)
	bytes <- function(at, n) { seek(con, at); readBin(con, "raw", n) }
	num <- function(b, at, n) sum(as.numeric(b[at + seq_len(n)]) * 256^(seq_len(n) - 1))
	find <- function(b, sig) { i <- which(b == as.raw(0x50)); i <- i[i + 3L <= length(b)]; i[b[i + 1L] == as.raw(0x4b) & b[i + 2L] == sig[1] & b[i + 3L] == sig[2]] }
	from <- max(0, total - 65577)
	end <- bytes(from, total - from)
	at <- find(end, as.raw(c(5, 6)))
	if (!length(at)) return(NULL)
	at <- at[length(at)] - 1L
	n <- num(end, at + 12, 4); start <- num(end, at + 16, 4)
	if (n == 2^32 - 1 || start == 2^32 - 1 || num(end, at + 10, 2) == 65535) {       # zip64: the list's place is in a second record
		if (at < 20L || !identical(end[at - 20L + 1:4], as.raw(c(0x50, 0x4b, 6, 7)))) return(NULL)
		big <- bytes(num(end, at - 20L + 8, 8), 56)
		n <- num(big, 40, 8); start <- num(big, 48, 8)
	}
	b <- bytes(start, n)
	v <- as.integer(b)
	at <- integer(length(v) %/% 46L); k <- 0L; p <- 0L
	while (p + 46L <= length(v) && v[p + 1L] == 0x50L && v[p + 2L] == 0x4bL && v[p + 3L] == 1L && v[p + 4L] == 2L) {
		k <- k + 1L; at[k] <- p
		p <- p + 46L + v[p + 29L] + v[p + 31L] + v[p + 33L] + 256L * (v[p + 30L] + v[p + 32L] + v[p + 34L])
	}
	if (p != n) return(NULL)                    # the list is not whole
	at <- at[seq_len(k)]
	sub("^0+(?=.)", "", sprintf("%02x%02x%02x%02x", v[at + 20L], v[at + 19L], v[at + 18L], v[at + 17L]), perl = TRUE)
}

#' Extract a zip file of the raw data folder, with a record of each file
#'
#' Saves the files of a zip that a source publishes in a folder beside it, with
#' the zip's name: `census/pop.zip` gives `census/pop/`. The zip stays as the
#' source sent it. Call it in the step that brings the data in, after
#' [dw_download_raw()] or for a zip that is in the deposit already, and read the
#' files with [dw_use()]. A file such as `.csv.gz` needs none of this:
#' [dw_use()] reads it as it is.
#'
#' A file that is there with the same content is kept. One with a different
#' content stops the call, unless `overwrite = TRUE`, which only a producer may
#' ask for; the file it replaces is kept first, with its record, in the folder
#' `_superseded` beside it, and the call shows the note `DOWNLOAD_REPLACED`.
#' Nothing is saved before every file has been extracted and looked at.
#'
#' In a producer session the files go to the deposit, and to the Z: drive when
#' it is available. In a reviewer session they go to the reviewer's sandbox,
#' and `same_as_deposit` says whether the deposit has the same files. A
#' publisher's session stops.
#'
#' In a project whose `cso_project.yml` sets `places` (from v0.23.0), a
#' producer's zip is read by the rule of [dw_use()], and its files are kept in
#' the repository, on Teams and on Z:, or where the folder's home is.
#'
#' @section What says where a file came from:
#' Each file has a record, `<file>.provenance.json`, with the fields
#' [dw_save()] writes. Its `metadata` names the zip (`zip`), the zip's SHA-256
#' (`zip_sha256`) and the file's name in it (`zip_member`), and has the address
#' and the time of the download (`url`, `fetched_at`) when the zip's own record
#' has them. The folder's `unzip_manifest.json` lists every file, with its size,
#' its SHA-256 and that of the zip it came from.
#'
#' When the zip has been replaced since, its SHA-256 is not the manifest's: the
#' next call says which files are still of the earlier zip, with the code
#' `UNZIP_FILES_OLD`.
#'
#' @section What the call records of the zip:
#' The zip is a file that was read, so a session with a `dw_mode` keeps what
#' [dw_use()] keeps: a line in the `reads.yml` of its folder and in the section
#' "Files read" of the report, and a record when the zip has none. A file of
#' that zip then gets no line of its own. `dw_record_reads` set to `FALSE`
#' turns this off, and `dw_fill_z` says what a reviewer's call does with a zip
#' that Z: lacks.
#'
#' @param path Character. The zip: a path from `teamsRawData`, or a full path
#'   inside the raw data folder or the deposit's.
#' @param files Character or `NULL`. The files to extract, by their names in the
#'   zip, folders included. `NULL` (the default) extracts all of them.
#' @param overwrite Logical. Replace files whose content is different, and keep
#'   the ones it replaces. A reviewer session stops.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return A data frame with one row for each file, in the order of their names:
#'   `file` (its path from `teamsRawData`), `status` (`"new"`, `"same"` or
#'   `"replaced"`), `bytes`, `sha256`, `same_as_deposit` (`NA` when the deposit
#'   does not have it) and `path`, the full path to give to [dw_use()].
#'
#' @examples
#' # A zip in the raw data folder, here a temporary one
#' raw <- tempfile("raw_"); dir.create(raw)
#' csv <- file.path(tempdir(), "population.csv")
#' writeLines(c("area,value", "BFA,22"), csv)
#' if (nzchar(Sys.which("zip"))) {
#'   utils::zip(file.path(raw, "census.zip"), csv, flags = "-jq")
#'   teamsRawData <- raw; teamsRawDataCanonical <- raw
#'   got <- dw_unzip("census.zip", verbose = FALSE)
#'   got$file
#'   dw_use(got$path[1], verbose = FALSE)
#'   rm(teamsRawData, teamsRawDataCanonical)
#' }
#' @seealso [dw_download_raw()] to download the zip; [dw_use()] to read the
#'   files; [dw_provenance_read()] to read a file's record.
#' @family io
#' @export
dw_unzip <- function(path, files = NULL, overwrite = FALSE, verbose = NULL, debug = NULL) {
	fn <- "dw_unzip"
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	one <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
	if (!one(path)) {
		.dw_download_stop(fn, "`path` must be one path.", why = "it says which zip file to extract.",
											fix = "pass a path from the raw data folder, such as \"source/2024/file.zip\".")
	}
	if (!is.null(files) && (!is.character(files) || !length(files) || anyNA(files) || !all(nzchar(files)))) {
		.dw_download_stop(fn, "`files` must be names of files in the zip, or NULL.", why = "NULL extracts all of them.",
											fix = "pass the names as the zip has them, folders included, or leave it out.")
	}
	if (!is.logical(overwrite) || length(overwrite) != 1L || is.na(overwrite)) {
		.dw_download_stop(fn, "`overwrite` must be TRUE or FALSE.",
											why = "it says whether a file with a different content may be replaced.",
											fix = "pass overwrite = TRUE only after finding out what changed.")
	}
	.dw_not_publisher(fn, "extracts nothing")
	.dw_reviewer_no_overwrite(fn, "an extracted file", overwrite)
	record <- .dw_record_reads(fn = fn)
	fill_z <- .dw_fill_z(fn)
	raw_root <- .try_get("teamsRawData")
	if (!one(raw_root)) {
		.dw_download_stop(fn, "The project profile is not loaded: `teamsRawData` is not set, so nothing was extracted.",
											why = "the files are saved under the raw data folder that the profile sets.",
											fix = "source the project profile, then call again.")
	}
	.require("digest")
	.require("jsonlite")

	# The zip's path from the raw data folder, whichever of its places was given.
	rel <- gsub("\\\\", "/", path)
	if (grepl("^([A-Za-z]:|/|~)", rel)) {
		canonical <- .dw_str1(.try_get("teamsRawDataCanonical"))
		z <- if (is.na(canonical)) NA_character_ else .dw_swap_root(canonical, .dw_str1(.try_get("teamsFolderCanonical")), .dw_str1(.try_get("dwZDrive")))
		under <- vapply(c(raw_root, canonical, z), function(r) if (is.na(r)) NA_character_ else .dw_rel_under(rel, r), "")
		rel <- c(under[!is.na(under) & nzchar(under)], NA_character_)[[1]]
		if (is.na(rel) && identical(.dw_mode(fn), "producer")) {   # its place in the repository, with `places`
			named <- .dw_where(path, fn = fn)$name %||% ""
			if (startsWith(named, "raw/")) rel <- substring(named, 5L)
		}
	}
	if (is.na(rel) || any(strsplit(rel, "/", fixed = TRUE)[[1]] == "..")) {
		.dw_download_stop(fn, sprintf("The zip must be inside the raw data folder: %s", path),
											why = "its files are saved beside it, in the raw data folder.",
											fix = "give a path from the raw data folder, without \"..\".")
	}
	name <- basename(rel)
	if (!identical(tolower(tools::file_ext(name)), "zip")) {
		.dw_download_stop(fn, sprintf("%s is not a zip file.", name), why = "only .zip files are extracted.",
											fix = "read a .csv.gz or an Excel file with dw_use(), as it is.", code = "FORMAT_NOT_SUPPORTED")
	}
	mode <- .dw_mode(fn)
	reviewer <- identical(mode, "reviewer")
	dir <- file.path(raw_root, substr(rel, 1L, nchar(rel) - 4L))
	if (reviewer && (isTRUE(dw_is_canonical(dir)) || isTRUE(.dw_path_is_under_z(dir)))) {
		.dw_download_stop(fn, sprintf("A reviewer session does not extract into the deposit: %s", dir),
											why = "only a producer session writes to the deposit and to Z:.",
											fix = "use the profile's reviewer mode, where teamsRawData is your sandbox.",
											code = "WRITE_NOT_ALLOWED", path = dir)
	}
	zip <- .dw_use_at(file.path(raw_root, rel), v = FALSE)$path %||% .resolve_for_read(file.path(raw_root, rel), fallback_canonical = TRUE)
	.dw_dbg(fn, "zip=", zip, " folder=", dir, d = d)
	.dw_run_input(zip, fn)
	zip_sha <- .dw_sha_once(zip)
	# What is known of the zip. A record of another content says nothing of this one.
	rec <- .dw_read_record(zip)
	changed <- !is.null(rec) && !is.na(.dw_str1(rec$sha256)) && !identical(tolower(.dw_str1(rec$sha256)), zip_sha)
	if (changed) {
		.dw_warn("USE_FILE_CHANGED", fn, path = zip,
			message = sprintf("%s is not the file its record describes: the SHA-256 differs. Its files were extracted.", name),
			why = "the zip was changed after its record was written.",
			fix = "find out who changed it; the producer can download it again.")
		rec <- NULL
	}
	meta <- if (is.list(rec$metadata)) rec$metadata else list()

	damaged <- function(what) .dw_download_stop(fn, sprintf("%s: %s. Nothing was saved.", name, what),
		why = "a zip that is damaged, or protected with a password, does not give the files the source sent.",
		fix = "download it again, or extract it by hand to see what is wrong.", code = "COPY_DAMAGED", path = zip)
	inside <- tryCatch(suppressWarnings(utils::unzip(zip, list = TRUE)), error = function(e) NULL)
	crc <- tryCatch(.dw_unzip_crc(zip), error = function(e) NULL)
	if (is.null(inside) || length(crc) != nrow(inside)) damaged("the zip file cannot be opened")
	inside$crc <- crc
	inside$at <- gsub("\\\\", "/", inside$Name)
	inside <- inside[!endsWith(inside$at, "/"), , drop = FALSE]
	if (!nrow(inside)) damaged("the zip file has no files")
	want <- unique(if (is.null(files)) inside$at else gsub("\\\\", "/", files))
	absent <- setdiff(want, inside$at)
	if (length(absent)) {
		.dw_download_stop(fn, sprintf("%s has no file \"%s\". Nothing was saved.", name, absent[1]),
											why = sprintf("it has: %s.", paste(c(utils::head(sort(inside$at, method = "radix"), 10L), if (nrow(inside) > 10L) "..."), collapse = ", ")),
											fix = "give the name as the zip has it, folders included.", code = "FILE_NOT_FOUND", path = zip)
	}
	want <- sort(want, method = "radix")
	problem <- .dw_unzip_names(inside$at[inside$at %in% want])
	if (!is.null(problem)) {
		.dw_download_stop(fn, sprintf("%s: %s. Nothing was saved.", name, problem), why = "each file is saved under the name it has in the zip.",
											fix = "name in `files` only the files you need, or extract the zip by hand.")
	}

	.dw_msg(fn, "Extracting ", length(want), " of ", nrow(inside), " file(s) of ", name, v = v)
	work <- tempfile("dw_unzip_")
	dir.create(work)
	on.exit(unlink(work, recursive = TRUE), add = TRUE)
	inside <- inside[match(want, inside$at), , drop = FALSE]
	bad <- tryCatch({ utils::unzip(zip, files = inside$Name, exdir = work, unzip = "internal"); NULL },
									error = conditionMessage, warning = conditionMessage)
	got <- file.path(work, want)
	whole <- file.exists(got)
	whole[whole] <- file.size(got[whole]) == inside$Length[whole]
	whole[whole] <- vapply(got[whole], function(f) sub("^0+(?=.)", "", digest::digest(file = f, algo = "crc32"), perl = TRUE), "") == inside$crc[whole]
	if (!is.null(bad) || !all(whole)) damaged(sprintf("the file \"%s\" cannot be extracted", c(want[!whole], want)[1]))
	sha <- vapply(got, function(f) tolower(.dw_sha256_file(f)), "", USE.NAMES = FALSE)
	size <- unname(file.size(got))

	# The places of the folder: the raw data folder and, for a producer only,
	# the copies that dw_save() also makes. All are looked at before any is
	# written to.
	# In a project that sets `places`, the original's place first: the folder's,
	# for all of its files.
	of <- if (identical(mode, "producer")) .dw_where(file.path(dir, .DW_UNZIP_LIST), fn = fn)
	at <- if (!is.null(of)) .dw_save_at(file.path(dir, want[1]), of$home, compare = FALSE)
	if (!is.null(at) && at$home == "repo") {
		.dw_save_not_in_git(at$repo, paste0(rep(substr(at$repo, 1L, nchar(at$repo) - nchar(want[1])), length(want) - 1L), want[-1]))
	}
	if (is.null(at)) mirrors <- if (identical(mode, "producer")) .dw_remote_mirrors(dir) else list()
	else {
		folder <- function(f) if (is.na(f)) NA_character_ else substr(f, 1L, nchar(f) - nchar(want[1]) - 1L)
		dir <- folder(at$path)
		mirrors <- list(teams = folder(at$teams_copy), z = folder(at$z_copy))
	}
	places <- c("the raw data folder" = dir, "the deposit" = mirrors$teams %||% NA_character_, "Z:" = mirrors$z %||% NA_character_)
	if (!is.null(at)) names(places)[1] <- .dw_home_label(at)
	places <- places[!is.na(places) & nzchar(places)]
	content <- vapply(got, function(f) if (.dw_is_workbook(f)) .dw_content_sha256(f) else NA_character_, "", USE.NAMES = FALSE)
	was <- lapply(places, function(p) mapply(.dw_sha_there, file.path(p, want), sha, content, USE.NAMES = FALSE))
	different <- lapply(was, function(w) !is.na(w) & w != sha)
	odd <- Reduce(`|`, different)
	lists <- file.path(places, .DW_UNZIP_LIST)
	manifest <- tryCatch(jsonlite::read_json(if (is.null(at)) lists[1] else c(lists[file.exists(lists)], lists)[1]), error = function(e) NULL, warning = function(w) NULL)
	old <- Filter(function(e) is.list(e) && !is.na(.dw_str1(e$file)), as.list(manifest$files))
	names(old) <- vapply(old, function(e) .dw_str1(e$file), "")
	if (any(odd) && !overwrite) {
		k <- which(vapply(different, any, NA))[1]
		.dw_download_stop(fn, sprintf("%d of the %d files are different from those already in %s. Nothing was saved.\n  %s", sum(odd), length(want),
																	paste(names(places)[vapply(different, any, NA)], collapse = " and "), paste(utils::head(want[odd], 10L), collapse = "\n  ")),
											why = if (!is.null(manifest) && !identical(.dw_str1(manifest$zip_sha256), zip_sha)) "the zip was replaced since they were extracted."
											else "a file that is there is never replaced unless asked: it may have been changed by hand.",
											fix = if (reviewer) "find out what changed. A reviewer session does not replace the files: delete the sandbox copies, then call again."
											else "find out what changed; then call again with overwrite = TRUE.",
											code = "FILE_DIFFERS", path = file.path(places[[k]], want[different[[k]]][1]))
	}
	# With `places`, a file that a colleague already saved is not new.
	nowhere <- if (is.null(at)) is.na(was[[1]]) else Reduce(`&`, lapply(was, is.na))
	status <- ifelse(odd, "replaced", ifelse(nowhere, "new", "same"))

	now <- .dw_now_iso()
	user <- .dw_current_user()
	null <- function(x) if (is.na(x)) NULL else x
	zip_rel <- .dw_place_name(file.path(raw_root, rel))
	side <- function(f) paste0(f, ".provenance.json")
	text <- function(x) paste0(jsonlite::toJSON(x, auto_unbox = TRUE, pretty = 2, na = "null", null = "null", digits = NA), "\n")
	# A file that stays is described as it is, by the first record that is its
	# own, as in dw_download_raw().
	from <- got
	sha_rec <- sha
	size_rec <- size
	had <- vector("list", length(want))
	records <- vapply(seq_along(want), function(i) {
		has <- file.path(places, want[i])
		there <- NULL
		known <- FALSE
		if (identical(status[i], "same")) {
			stays <- has[!vapply(was, function(w) is.na(w[i]), NA)][1]
			its_sha <- tolower(.dw_sha256_file(stays))
			for (f in if (is.null(at)) has[1] else has) {
				there <- .dw_read_record(f)
				known <- .dw_rec_is_of(there, c(sha[i], its_sha), content[i])
				if (known) {
					has <- f
					break
				}
			}
			own_sha <- if (known) tolower(.dw_str1(there$sha256)) else its_sha
			if (own_sha != sha[i]) {
				sha_rec[i] <<- own_sha
				from[i] <<- stays
				size_rec[i] <<- if (known && own_sha != its_sha && is.numeric(there$metadata$bytes)) there$metadata$bytes[1] else unname(file.size(stays))
			}
			if (known) had[i] <<- list(there$places)
		}
		# The same file of the same zip: its record stays as it was.
		if (known && identical(.dw_str1(there$metadata$zip_sha256), zip_sha) &&
		    is.null(at) == is.null(there$places)) {
			f <- side(has[1])
			return(enc2utf8(`Encoding<-`(rawToChar(readBin(f, "raw", n = file.size(f))), "UTF-8")))
		}
		# Who saved these bytes. Not known for a file that was placed by hand.
		saved <- if (!identical(status[i], "same")) list(now, user, if (is.na(mode)) "unknown" else mode, .dw_written_with())
			else if (known) list(.dw_str1(there$written_at), .dw_str1(there$user), .dw_str1(there$dw_mode), if (is.list(there$written_with)) there$written_with else NA)
			else list(NA, NA, NA, NA)
		text(c(list(path = .dw_place_name(file.path(dir, want[i])), format = tolower(tools::file_ext(sub("\\.gz$", "", want[i], ignore.case = TRUE))),
			written_at = saved[[1]], user = saved[[2]], dw_mode = saved[[3]], written_with = saved[[4]], vintage = .dw_str1(rec$vintage), sha256 = sha_rec[i]),
			if (!is.na(content[i])) list(content_sha256 = content[i]),
			if (!is.null(at)) list(places = as.list(at$pending)),
			list(metadata = list(zip = zip_rel, zip_sha256 = zip_sha, zip_member = want[i], bytes = size_rec[i], url = .dw_str1(meta$url), fetched_at = .dw_str1(meta$fetched_at)))))
	}, "")
	# Files of earlier calls stay in the list, each with the zip it came from.
	entries <- old
	entries[want] <- lapply(seq_along(want), function(i) list(file = want[i], bytes = size_rec[i], sha256 = sha_rec[i], zip_sha256 = zip_sha))
	entries <- unname(entries[sort(names(entries), method = "radix")])
	listed <- list(format = "dw_unzip.manifest/1", zip = zip_rel, zip_sha256 = zip_sha, zip_bytes = unname(file.size(zip)), url = .dw_str1(meta$url),
								 fetched_at = .dw_str1(meta$fetched_at), unzipped_at = now, unzipped_by = user, written_with = .dw_written_with(), files = entries)
	same_list <- function(a, b) identical(text(a[c("zip_sha256", "url", "fetched_at", "files")]), text(b[c("zip_sha256", "url", "fetched_at", "files")]))
	if (!is.null(manifest) && all(c("zip_sha256", "url", "fetched_at", "files") %in% names(manifest)) && same_list(manifest, listed)) listed <- manifest

	cannot <- function(path, why) stop(why, call. = FALSE)
	put <- function(f, x) {
		tmp <- file.path(work, "_record")
		writeBin(charToRaw(enc2utf8(x)), tmp)
		.dw_download_put(tmp, f)
	}
	save_in <- function(place) {
		at <- places[[place]]
		swap <- different[[place]]
		# Every file that is about to be replaced is kept first (#601).
		for (f in file.path(at, want[swap])) {
			.dw_keep_folder(f, fail = cannot)
			.dw_keep_copy(f, ext = .dw_download_ext(basename(f)), fail = cannot)
		}
		for (i in seq_along(want)) {
			f <- file.path(at, want[i])
			if (is.na(was[[place]][i]) || swap[i]) .dw_download_put(from[i], f)
			put(side(f), records[i])
		}
		put(file.path(at, .DW_UNZIP_LIST), text(listed))
		if (any(swap)) .dw_warn("DOWNLOAD_REPLACED", fn, path = file.path(at, want[swap][1]),
			message = sprintf("%d of the files of %s were replaced in %s by files that are different.", sum(swap), name, place),
			why = "overwrite was given, and what the zip has now is not what was there.",
			fix = sprintf("nothing, if you meant to bring the new files. The earlier ones are kept beside them, in %s.", .DW_KEPT_DIR))
	}
	tryCatch(save_in(names(places)[1]), error = function(e) {
		.dw_download_stop(fn, sprintf("%s: %s", name, conditionMessage(e)),
											why = "a file, its record or the copy of the file it replaces could not be written in the raw data folder.",
											fix = "close the file if it is open, check the folder, then call again.")
	})
	written <- names(places)[1]
	for (place in names(places)[-1]) tryCatch({
		save_in(place)
		written <- c(written, place)
	}, error = function(e) {
		.dw_warn("DOWNLOAD_COPY_FAILED", fn, path = dir,
			message = sprintf("The files of %s are saved in the raw data folder, but the copy to %s failed: %s", name, place, conditionMessage(e)),
			why = sprintf("%s has earlier versions of the files, or not all of them.", place),
			fix = sprintf("when %s can be reached, call again; the call completes the copy.", place))
	})
	if (!is.null(at)) {
		each <- lapply(had, function(h) .dw_places_made(at, c("the deposit" = "teams", "Z:" = "z")[written], h))
		records <- mapply(.dw_text_places, records, each, USE.NAMES = FALSE)
		# What is said is true of every file: "copy" only when all have one.
		made <- c(Filter(function(p) p[["z"]] == "not connected", each), each)[[1]]
		repo_dir <- folder(at$repo)
		for (i in seq_along(want)) {
			for (p in unique(c(places[written], if (at$home != "repo") repo_dir))) put(side(file.path(p, want[i])), records[i])
		}
		.dw_places_say(at, made, fn, sprintf("the content of %s", name))
		stem <- substr(at$name, 1L, nchar(at$name) - nchar(want[1]) - 1L)
		for (i in seq_along(want)) .dw_base_set(at$root, paste0(stem, "/", want[i]), .dw_base_key(file.path(dir, want[i])))
	}
	left <- vapply(Filter(function(e) !identical(.dw_str1(e$zip_sha256), zip_sha), entries), function(e) .dw_str1(e$file), "")
	if (length(left)) {
		.dw_warn("UNZIP_FILES_OLD", fn, path = dir,
			message = sprintf("%d file(s) in the folder of %s are of an earlier zip: %s.", length(left), name, paste(c(utils::head(left, 10L), if (length(left) > 10L) "..."), collapse = ", ")),
			why = "the zip was replaced since they were extracted, and this call did not extract them again.",
			fix = "call again with these files, or with none named, and overwrite = TRUE; or stop reading them if the zip no longer has them.")
	}
	# The zip is a file that was read, as one that dw_use() reads.
	.dw_read_keep(zip, NULL, NULL, plain = FALSE, fill = fill_z, record = record, warned = changed, fn = fn)
	n <- table(factor(status, c("new", "same", "replaced")))
	.dw_msg(fn, name, ": ", paste(n[n > 0], names(n)[n > 0], collapse = ", "), ", in ", dir, v = v)

	canonical <- .dw_str1(.try_get("teamsRawDataCanonical"))
	out <- paste(substr(rel, 1L, nchar(rel) - 4L), want, sep = "/")
	as_deposit <- vapply(seq_along(out), function(i) {
		f <- if (is.na(canonical)) NA_character_ else file.path(canonical, out[i])
		if (!is.na(f) && file.exists(f)) identical(.dw_sha_there(f, sha[i], content[i]), sha[i]) else NA
	}, NA)
	data.frame(file = out, status = status, bytes = size, sha256 = sha, same_as_deposit = as_deposit, path = file.path(dir, want), stringsAsFactors = FALSE)
}
