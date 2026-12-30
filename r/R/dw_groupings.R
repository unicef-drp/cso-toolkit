# =============================================================================
# dw_groupings -- the one map of groups and member countries every sector uses
# =============================================================================
#
# Reads `country_region.csv` of the Country and Region Metadata release at
# a pinned commit and returns one row per group and member country.  A
# group is a geographic region (a UNICEF or UN SDG region) or a thematic
# set of countries (a World Bank income group, the small island developing
# States); a grouping is one family of groups.
#
# Source and pinning:
#   - The file is read from the frozen-file store, at
#       <dw_frozen_root>/raw.githubusercontent.com/<repo>/<commit>/country_region.csv
#     the layout dw_use(<url>) gives a frozen remote file.  dw_use()
#     refuses this file's URL (#552), so that it never freezes an
#     unchecked copy at this path.
#   - The default commit is the release of 22 December 2026.  Its SHA-256 is
#     recorded below and checked on every read.  A file of another commit
#     is checked against the `sha256` of its provenance record, which it
#     must have.
#   - A fetched file is checked against its commit before it is frozen: its
#     git blob id must be the one GitHub gives for the file at that commit,
#     and it is written into the provenance record as `git_blob` (#528).
#     Without GitHub's answer, a recorded release is still checked against
#     its SHA-256, and any other commit stops.
#   - `ref` is a full commit hash, so that a pin cannot move and cannot be
#     spelled two ways.
#   - The repository is private.  In producer mode a missing file is fetched
#     with the GitHub CLI or a token; in reviewer mode it must already be
#     frozen.
#
# Temporary derivations (`derive = TRUE`), until the release carries them:
#   - ESH joins AU_NORTHERN_AFRICA: the release lists the Sahrawi Republic
#     without an ISO3 code.
#   - AU_AFRICA is the union of the African Union regions: the release has
#     AU_AFRICA only as the grouping's root.
#   - UNSDG_OCEANIAexAUSNZL is UNSDG_OCEANIA without the members of
#     UNSDG_AUSTRALIANEWZEALAND.
# Each rule applies only while the release gives the region or the member
# no ISO3 code, so it stops by itself once upstream fills the gap.
#
# Python sibling: python/src/dw_groupings.py (dw_groupings).
# Stata sibling: stata/src/dw_groupings.ado (reads the frozen file only; it
# does not fetch).

.DW_GROUPING_REPO <- "unicef-drp/Country-and-Region-Metadata-API-DB"
.DW_GROUPING_FILE <- "country_region.csv"
.DW_GROUPING_REF  <- "bcb388cbb101b21ae555e6a2222f6b1fefae6564"

# Releases whose bytes are known: commit -> release date and SHA-256.
.DW_GROUPING_RELEASES <- list(
	bcb388cbb101b21ae555e6a2222f6b1fefae6564 = list(
		date   = "2026-12-22",
		sha256 = "d9934a4bfab107da38fc834dded06f0d70ccadbf79261bdbe178eb85b94037ca"
	),
	efc7276f0592ef857caa4b2abd4cea10ff0d8c7f = list(
		date   = "2026-11-07",
		sha256 = "74a5512441d7e2b7d6c2402ed978fbe30ea71f8894eaa2a9701a2f8ed6a928bd"
	)
)

.DW_GROUPING_COLUMNS <- c("is_latest", "unicef_root_code", "unicef_aggregate_code",
                        "country_iso3", "native_aggregate_name", "native_country_name",
                        "unicef_country_name")

#' The commit of the region release to read
#'
#' `ref`, else `getOption("dw.grouping_ref")`, else the toolkit's default.
#' Only a full commit hash is accepted, and it is returned in lower case:
#' a branch or a tag can move, and a short or differently spelled hash
#' would name another folder of the frozen-file store and so escape the
#' check against the recorded SHA-256.
#' @keywords internal
#' @noRd
.dw_grouping_ref <- function(ref = NULL) {
	if (is.null(ref)) ref <- getOption("dw.grouping_ref", .DW_GROUPING_REF)
	ok <- is.character(ref) && length(ref) == 1L && !is.na(ref)
	if (ok) {
		ref <- tolower(ref)
		ok <- grepl("^[0-9a-f]{40}$", ref)
	}
	if (!ok) {
		stop("[cso_toolkit.dw_groupings] `ref` must be the full commit hash of a release (40 hexadecimal characters).\n  Fix: pass the full commit hash of a Country and Region Metadata release, not a branch, a tag or a short hash; or leave `ref` out to read the toolkit's default release.",
		     call. = FALSE)
	}
	ref
}

#' Stop unless a flag is `TRUE` or `FALSE`
#' @keywords internal
#' @noRd
.dw_grouping_flag <- function(x, name, fn = "dw_groupings") {
	if (!(is.logical(x) && length(x) == 1L && !is.na(x))) {
		stop(sprintf(
			"[cso_toolkit.%s] `%s` must be TRUE or FALSE.\n  Fix: pass %s = TRUE or %s = FALSE.",
			fn, name, name, name
		), call. = FALSE)
	}
	x
}

#' URL that names a release file in the frozen-file store
#' @keywords internal
#' @noRd
.dw_grouping_url <- function(ref) {
	sprintf("https://raw.githubusercontent.com/%s/%s/%s", .DW_GROUPING_REPO, ref, .DW_GROUPING_FILE)
}

#' Stop unless a release file has the bytes it should have
#'
#' A known release is checked against the SHA-256 recorded in the toolkit.
#' A frozen file of any other commit is checked against the `sha256` of
#' its provenance sidecar, and stops when it has none to check against.
#' `fetched = TRUE` is for a file just downloaded and not yet frozen: a
#' known release is checked, and another commit has no record yet (the
#' sidecar written at the freeze becomes its record).
#' @keywords internal
#' @noRd
.dw_grouping_verify <- function(path, ref, fetched = FALSE) {
	.require("digest")
	got <- tolower(.dw_sha256_file(path))
	known <- .DW_GROUPING_RELEASES[[ref]]
	if (!is.null(known)) {
		if (!identical(got, known$sha256) && isTRUE(fetched)) {
			.dw_stop("COPY_DAMAGED", sprintf(
				"[cso_toolkit.dw_groupings] The fetched file is not the release of %s, so it was not frozen.\n  SHA-256 expected: %s\n  SHA-256 found:    %s\n  Fix: fetch again. If the hash differs again, something between this computer and GitHub changes the download (a proxy or a sign-in page): copy the frozen file and its .provenance.json from the deposit.",
				known$date, known$sha256, got
			))
		}
		if (!identical(got, known$sha256)) {
			.dw_stop("COPY_DAMAGED", sprintf(
				"[cso_toolkit.dw_groupings] The region file is not the release of %s.\n  File: %s\n  SHA-256 expected: %s\n  SHA-256 found:    %s\n  Fix: delete the file and its .provenance.json, then fetch it again in producer mode, or copy the frozen file from the deposit.",
				known$date, path, known$sha256, got
			), path = path)
		}
		return(invisible(got))
	}
	if (isTRUE(fetched)) return(invisible(got))
	sidecar <- paste0(path, ".provenance.json")
	recorded <- NULL
	if (file.exists(sidecar)) {
		.require("jsonlite")
		recorded <- tryCatch(jsonlite::fromJSON(sidecar)$sha256, error = function(e) NULL)
	}
	if (!is.character(recorded) || length(recorded) != 1L || is.na(recorded) || !nzchar(recorded)) {
		.dw_stop("RECORD_NOT_READABLE", sprintf(
			"[cso_toolkit.dw_groupings] The region file has no provenance record to check it against.\n  File: %s\n  The toolkit records the SHA-256 of its default release only. A file of another commit is checked against the `sha256` in its .provenance.json, which is missing or cannot be read.\n  Fix: copy the file together with its .provenance.json from the deposit, or fetch it again in producer mode with overwrite = TRUE.",
			path
		), path = path)
	}
	if (!identical(tolower(recorded), got)) {
		.dw_stop("COPY_DAMAGED", sprintf(
			"[cso_toolkit.dw_groupings] The region file does not match its provenance record.\n  File: %s\n  SHA-256 recorded: %s\n  SHA-256 found:    %s\n  Fix: delete the file and its .provenance.json, then fetch it again in producer mode.",
			path, tolower(recorded), got
		), path = path)
	}
	invisible(got)
}

#' Does a file start with the header of `country_region.csv`?
#'
#' A cheap test that a download is the release file and not, say, a
#' sign-in page: the first line names every column the map needs.
#' @keywords internal
#' @noRd
.dw_grouping_layout_ok <- function(path) {
	first <- tryCatch(suppressWarnings(readLines(path, n = 1L, warn = FALSE)),
	                  error = function(e) character(0))
	length(first) == 1L &&
		all(vapply(.DW_GROUPING_COLUMNS, function(col) grepl(col, first, fixed = TRUE, useBytes = TRUE),
		           logical(1)))
}

#' Fetch a release file from the private repository into `dest`
#'
#' Tries the public URL (it answers once the repository is public), then
#' the GitHub CLI, then a token in `GH_TOKEN`, `GITHUB_TOKEN` or
#' `GITHUB_PAT`.  A route counts only when it leaves a file that starts
#' with the release's header, so an answer that is a web page passes the
#' turn to the next route.  Returns `TRUE` when `dest` holds the file.
#' @keywords internal
#' @noRd
.dw_grouping_download <- function(ref, dest) {
	api_path <- sprintf("repos/%s/contents/%s?ref=%s", .DW_GROUPING_REPO, .DW_GROUPING_FILE, ref)
	got_file <- function() file.exists(dest) && isTRUE(file.size(dest) > 0) &&
		.dw_grouping_layout_ok(dest)
	ok <- tryCatch(
		suppressWarnings(utils::download.file(.dw_grouping_url(ref), destfile = dest,
		                                      mode = "wb", quiet = TRUE)) == 0L && got_file(),
		error = function(e) FALSE
	)
	if (!ok && nzchar(Sys.which("gh"))) {
		status <- tryCatch(
			suppressWarnings(system2("gh",
			                         c("api", "-H", shQuote("Accept: application/vnd.github.raw"),
			                           shQuote(api_path)),
			                         stdout = dest, stderr = FALSE)),
			error = function(e) 1L
		)
		ok <- identical(as.integer(status), 0L) && got_file()
	}
	if (!ok && requireNamespace("httr", quietly = TRUE)) {
		token <- Sys.getenv(c("GH_TOKEN", "GITHUB_TOKEN", "GITHUB_PAT"))
		token <- token[nzchar(token)]
		if (length(token) > 0) {
			resp <- tryCatch(
				httr::GET(paste0("https://api.github.com/", api_path),
				          httr::add_headers(Authorization = paste("Bearer", token[[1]]),
				                            Accept = "application/vnd.github.raw"),
				          httr::write_disk(dest, overwrite = TRUE)),
				error = function(e) NULL
			)
			ok <- !is.null(resp) && httr::status_code(resp) == 200L && got_file()
		}
	}
	isTRUE(ok)
}

#' Git blob id of a file, as `git hash-object` computes it
#'
#' The SHA-1 of `blob <size>`, a zero byte, then the file's bytes.  A
#' commit's tree names each of its files by this id, so the id ties the
#' bytes to the commit.
#' @keywords internal
#' @noRd
.dw_git_blob_id <- function(path) {
	.require("digest")
	n <- file.size(path)
	bytes <- readBin(path, what = "raw", n = n)
	header <- c(charToRaw(sprintf("blob %.0f", n)), as.raw(0L))
	digest::digest(c(header, bytes), algo = "sha1", serialize = FALSE)
}

#' The git blob id in an answer of GitHub's contents API, or `NULL`
#'
#' GitHub's answer for a file carries the file's blob id as `sha`, also
#' when the file is too large for its content to be sent inline.  An
#' answer that is not about a file, or whose `sha` is not a lower-case
#' 40-character hash, gives `NULL`.
#' @keywords internal
#' @noRd
.dw_grouping_blob_from_answer <- function(txt) {
	.require("jsonlite")
	x <- tryCatch(jsonlite::fromJSON(paste(txt, collapse = "\n"), simplifyVector = FALSE),
	              error = function(e) NULL)
	if (!is.list(x) || is.null(names(x)) || !identical(x[["type"]], "file")) return(NULL)
	sha <- x[["sha"]]
	if (is.character(sha) && length(sha) == 1L && grepl("^[0-9a-f]{40}$", sha)) sha else NULL
}

#' Ask GitHub for the git blob id of the release file at a commit
#'
#' Routes like the fetch's: the API without a token (it answers once the
#' repository is public), the GitHub CLI, then a token in `GH_TOKEN`,
#' `GITHUB_TOKEN` or `GITHUB_PAT`.  Returns the id, or `NULL` when no route
#' gives one.
#' @keywords internal
#' @noRd
.dw_grouping_remote_blob <- function(ref) {
	api_path <- sprintf("repos/%s/contents/%s?ref=%s", .DW_GROUPING_REPO, .DW_GROUPING_FILE, ref)
	url <- paste0("https://api.github.com/", api_path)
	tmp <- tempfile(fileext = ".json")
	on.exit(unlink(tmp), add = TRUE)
	answer <- function() {
		if (!file.exists(tmp)) return(NULL)
		.dw_grouping_blob_from_answer(readLines(tmp, warn = FALSE))
	}
	blob <- tryCatch({
		status <- suppressWarnings(utils::download.file(url, destfile = tmp, mode = "wb", quiet = TRUE))
		if (identical(as.integer(status), 0L)) answer() else NULL
	}, error = function(e) NULL)
	if (is.null(blob) && nzchar(Sys.which("gh"))) {
		unlink(tmp)
		status <- tryCatch(
			suppressWarnings(system2("gh", c("api", shQuote(api_path)), stdout = tmp, stderr = FALSE)),
			error = function(e) 1L
		)
		if (identical(as.integer(status), 0L)) blob <- answer()
	}
	if (is.null(blob) && requireNamespace("httr", quietly = TRUE)) {
		token <- Sys.getenv(c("GH_TOKEN", "GITHUB_TOKEN", "GITHUB_PAT"))
		token <- token[nzchar(token)]
		if (length(token) > 0) {
			unlink(tmp)
			resp <- tryCatch(
				httr::GET(url,
				          httr::add_headers(Authorization = paste("Bearer", token[[1]]),
				                            Accept = "application/vnd.github+json"),
				          httr::write_disk(tmp, overwrite = TRUE)),
				error = function(e) NULL
			)
			if (!is.null(resp) && httr::status_code(resp) == 200L) blob <- answer()
		}
	}
	blob
}

#' Stop unless a fetched release file is the file of its commit
#'
#' Compares the git blob id of the fetched bytes with `remote`, the id
#' GitHub gives for the file at `ref`.  With no id from GitHub
#' (`remote = NULL`), a commit whose SHA-256 the toolkit records goes on to
#' that check, and any other commit stops.  Returns the blob id when the
#' file was checked against its commit, else `NULL`.
#' @keywords internal
#' @noRd
.dw_grouping_check_commit <- function(path, ref, remote, frozen) {
	if (is.null(remote)) {
		if (!is.null(.DW_GROUPING_RELEASES[[ref]])) return(invisible(NULL))
		stop(sprintf(
			"[cso_toolkit.dw_groupings] The fetched file could not be checked against commit %s, so it was not frozen: no route returned the file's git blob id.\n  A commit whose SHA-256 the toolkit does not record is checked against the commit itself, which needs GitHub's answer for the file.\n  Fix: any one of\n   1. Sign in to the GitHub CLI (`gh auth login`) with an account that can read the repository.\n   2. Set GH_TOKEN to a token that can read it.\n   3. Copy the frozen file and its .provenance.json from the deposit to: %s",
			ref, frozen
		), call. = FALSE)
	}
	got <- .dw_git_blob_id(path)
	if (!identical(got, remote)) {
		.dw_stop("COPY_DAMAGED", sprintf(
			"[cso_toolkit.dw_groupings] The fetched file is not the file of commit %s, so it was not frozen.\n  Git blob id at the commit: %s\n  Git blob id of the file:   %s\n  Fix: fetch again. If the id differs again, something between this computer and GitHub changes the download (a proxy or a sign-in page): copy the frozen file and its .provenance.json from the deposit.",
			ref, remote, got
		))
	}
	invisible(got)
}

#' Path of the frozen release file, fetching it once in producer mode
#' @keywords internal
#' @noRd
.dw_grouping_file <- function(ref, overwrite = FALSE, v = TRUE, d = FALSE) {
	url <- .dw_grouping_url(ref)
	resolved <- .dw_frozen_root_resolved()
	.dw_frozen_root_notify_once(resolved)
	frozen <- file.path(resolved$path, sub("^https?://", "", url))
	mode <- .dw_mode("dw_groupings")
	.dw_dbg("dw_groupings", "frozen file: ", frozen, d = d)
	if (file.exists(frozen) && !isTRUE(overwrite)) {
		.dw_grouping_verify(frozen, ref)
		.dw_run_fetch("dw_groupings", frozen, "frozen", url = url)
		return(frozen)
	}
	if (mode %in% c("reviewer", "publisher")) {
		.dw_stop("NETWORK_NOT_ALLOWED", sprintf(
			"[cso_toolkit.dw_groupings] %s mode forbids fetching from the network.\n  Missing frozen copy: %s\n  Fix:\n   1. If the path above is wrong, set `dw_frozen_root <- '<your-canonical-frozen-path>'` in your profile.\n   2. Otherwise, a producer must call dw_groupings() once and deposit the frozen file and its .provenance.json.",
			if (identical(mode, "publisher")) "Publisher" else "Reviewer", frozen
		))
	}
	tmp <- tempfile(fileext = ".csv")
	on.exit(unlink(tmp), add = TRUE)
	.dw_msg("dw_groupings", "fetching the region release at ", ref, v = v)
	if (!.dw_grouping_download(ref, tmp) || !.dw_grouping_layout_ok(tmp)) {
		.dw_stop("SOURCE_NO_ANSWER", sprintf(
			"[cso_toolkit.dw_groupings] Could not fetch the region release (%s at %s): no route returned a file with the header of %s.\n  The repository is private, so the fetch needs your GitHub access.\n  Fix: any one of\n   1. Sign in to the GitHub CLI (`gh auth login`) with an account that can read the repository.\n   2. Set GH_TOKEN to a token that can read it.\n   3. Copy the frozen file and its .provenance.json from the deposit to: %s",
			.DW_GROUPING_REPO, ref, .DW_GROUPING_FILE, frozen
		))
	}
	blob <- .dw_grouping_check_commit(tmp, ref, .dw_grouping_remote_blob(ref), frozen)
	if (!is.null(blob)) .dw_dbg("dw_groupings", "git blob id ", blob, " is the commit's", d = d)
	.dw_grouping_verify(tmp, ref, fetched = TRUE)
	dir.create(dirname(frozen), recursive = TRUE, showWarnings = FALSE)
	if (!file.copy(tmp, frozen, overwrite = TRUE)) {
		stop(sprintf(
			"[cso_toolkit.dw_groupings] Could not write the frozen region file.\n  Path: %s\n  Fix: check that the folder is writable, or set `dw_frozen_root` to one that is.",
			frozen
		), call. = FALSE)
	}
	sidecar <- .write_remote_provenance(url, frozen,
	                                    extra = if (!is.null(blob)) list(git_blob = blob))
	.dw_msg("dw_groupings", "frozen to ", frozen, "; deposit it with ", basename(sidecar),
	        " so that later runs read the same bytes", v = v)
	.dw_run_fetch("dw_groupings", frozen, "fetched", url = url)
	frozen
}

#' Apply the temporary derivations to the current rows of a release
#'
#' `x` has the columns GROUPING, GROUP, GROUP_NAME, REF_AREA and
#' `country_name`.  Returns `x` with a logical `derived` column and the
#' derived rows added.
#' @keywords internal
#' @noRd
.dw_grouping_derive <- function(x) {
	x$derived <- rep(FALSE, nrow(x))
	member <- function(code) x$REF_AREA[x$GROUP == code & nzchar(x$REF_AREA)]
	# 1. The Sahrawi Republic has no ISO3 code in the release.  The name is
	#    matched loosely, so a respelling does not switch the rule off.
	esh <- x$GROUPING == "AU_AFRICA" & !nzchar(x$REF_AREA) & nzchar(x$GROUP) &
		grepl("sahrawi|western sahara", tolower(x$country_name))
	for (i in which(esh)) {
		if (!"ESH" %in% member(x$GROUP[i])) {
			x$REF_AREA[i] <- "ESH"
			x$derived[i] <- TRUE
		}
	}
	# 2. AU_AFRICA: every member of the African Union regions.
	if (length(member("AU_AFRICA")) == 0L) {
		au <- unique(x$REF_AREA[x$GROUPING == "AU_AFRICA" & nzchar(x$REF_AREA) & nzchar(x$GROUP)])
		if (length(au) > 0) {
			x <- rbind(x, data.frame(
				GROUPING = "AU_AFRICA", GROUP = "AU_AFRICA", GROUP_NAME = "African Union",
				REF_AREA = au, country_name = "", derived = TRUE, stringsAsFactors = FALSE
			))
		}
	}
	# 3. Oceania without Australia and New Zealand, in Oceania's grouping.
	if (length(member("UNSDG_OCEANIAexAUSNZL")) == 0L) {
		oceania <- unique(member("UNSDG_OCEANIA"))
		ausnzl <- unique(member("UNSDG_AUSTRALIANEWZEALAND"))
		rest <- setdiff(oceania, ausnzl)
		if (length(rest) > 0 && length(ausnzl) > 0) {
			grouping <- sort(unique(x$GROUPING[x$GROUP == "UNSDG_OCEANIA" & nzchar(x$REF_AREA)]),
			                 method = "radix")[[1]]
			x <- rbind(x, data.frame(
				GROUPING = grouping, GROUP = "UNSDG_OCEANIAexAUSNZL",
				GROUP_NAME = "Oceania (excluding Australia and New Zealand)",
				REF_AREA = rest, country_name = "", derived = TRUE,
				stringsAsFactors = FALSE
			))
		}
	}
	x
}

#' One name per group
#'
#' The release names a group on every member row, and a few groups get
#' several names (`UNSDG_LDC` is "LDC Africa" on some rows and "LDC Asia"
#' on others).  A group with several names takes the words they share at
#' the start ("LDC"), or no name when they share none.
#' @keywords internal
#' @noRd
.dw_grouping_one_name <- function(x) {
	key <- paste(x$GROUPING, x$GROUP, sep = "\r")
	pick <- function(n) {
		n <- unique(n[nzchar(n)])
		if (length(n) == 0L) return("")
		if (length(n) == 1L) return(n)
		words <- strsplit(n, " ", fixed = TRUE)
		k <- 0L
		while (k < min(lengths(words)) &&
		       length(unique(vapply(words, function(w) w[[k + 1L]], character(1)))) == 1L) {
			k <- k + 1L
		}
		paste(words[[1]][seq_len(k)], collapse = " ")
	}
	chosen <- vapply(split(x$GROUP_NAME, key), pick, character(1))
	unname(chosen[key])
}

#' One name per country code
#'
#' The name is the release's `unicef_country_name`, the same on every row
#' of a country.  `native_country_name` is not used: it is the name each
#' source gives the country, and it differs between sources.  A code
#' without a UNICEF name gets none.  If a release gave a code several
#' UNICEF names, the first in byte order is used, with a warning.
#' @param code,name Character vectors of the same length: `country_iso3`
#'   and `unicef_country_name` of the current rows.
#' @return Named character vector: code -> name, for the codes that have
#'   a name.
#' @keywords internal
#' @noRd
.dw_grouping_country_names <- function(code, name) {
	name <- trimws(name)
	keep <- nzchar(code) & nzchar(name)
	by_code <- lapply(split(name[keep], code[keep]), function(n) sort(unique(n), method = "radix"))
	several <- names(by_code)[lengths(by_code) > 1L]
	if (length(several) > 0) {
		.dw_warn("GROUP_SEVERAL_NAMES", "dw_groupings",
			sprintf("%d country code(s) have more than one UNICEF name in this release: %s",
			        length(several), paste(utils::head(sort(several, method = "radix"), 10), collapse = ", ")),
			why = "one name is needed for each country, so the first in byte order is used.",
			fix = "read a commit of the release that gives each country one unicef_country_name, or report the rows to the release's maintainers.")
	}
	vapply(by_code, function(n) n[[1L]], character(1))
}

#' The groups of countries of the Country and Region Metadata release
#'
#' Returns one row per group and member country, for every grouping of
#' the release: UNICEF reporting and programme regions, UN SDG regions,
#' the regional commissions, World Bank regions and income groups, WHO,
#' UNFPA and African Union regions, and others.  A group is a geographic
#' region or a thematic set of countries (an income group, the small
#' island developing States); a grouping is one family of groups.  Every
#' sector aggregates with this one map, so that a group means the same
#' countries in every output.
#'
#' The map is read from `country_region.csv` at a pinned commit of the
#' release repository.  The default is the release of 22 December 2026, and
#' its SHA-256, recorded in the toolkit, is checked on every read.  A file
#' of another commit is checked on every read against the `sha256` of its
#' provenance record, and is refused when it has none.  The file is kept
#' in the frozen-file store, at
#' `<dw_frozen_root>/raw.githubusercontent.com/<repository>/<commit>/country_region.csv`,
#' with a `.provenance.json` beside it.  The repository is private: in
#' producer mode a missing file is fetched with the GitHub CLI (`gh`) or
#' with a token in `GH_TOKEN`, `GITHUB_TOKEN` or `GITHUB_PAT`; in reviewer
#' mode the file must already be frozen.  The fetch follows the rule of a
#' frozen remote file (as [dw_use()] with a URL): reviewer mode alone
#' forbids it, and `dw_apis_allowed` is not consulted.  Keep the frozen
#' folder out of git in a public repository; the project templates do.
#'
#' A fetched file is checked against its commit before it is frozen: its
#' git blob id, the SHA-1 that names the file in the commit's tree, must be
#' the one GitHub gives for `country_region.csv` at that commit, and it is
#' written into the provenance record as `git_blob`.  When no route gives
#' that id, a release whose SHA-256 the toolkit records is still checked
#' against it, and any other commit stops, with nothing frozen.
#' This is why [dw_use()] refuses the file's URL, at any ref and in
#' every mode, and names this function: it would freeze the file at the
#' same path without the check.
#'
#' Only current memberships are kept (`is_latest`), and only rows with a
#' group code and an ISO3 code; a member the release lists without an
#' ISO3 code is left out (the default release has 78 such rows, and the
#' first rule below fills one).  A grouping is the release's
#' `unicef_root_code` and a group its `unicef_aggregate_code`.  In the
#' default release no group code belongs to two groupings.  A country can
#' be in several groups of one grouping (`UNICEF_SSA` holds the countries
#' of `UNICEF_ESA` and `UNICEF_WCA`).  `GROUP_NAME` is one name per
#' group: where the release names a group differently on different rows
#' (`UNSDG_LDC` is "LDC Africa", "LDC Asia" and so on), the name is the
#' words those names share at the start ("LDC").
#'
#' `REF_AREA_NAME` is the country's name in the release's
#' `unicef_country_name`, one name per ISO3 code, the same on every row
#' of the country and on the derived rows.  The name each source gives a
#' country (`native_country_name`) is not used, because it differs
#' between sources.  A code the release gives no UNICEF name has `""`,
#' and no other name is put in its place: the default release has 16
#' such codes, and `unique(map$REF_AREA[map$REF_AREA_NAME == ""])` lists
#' them.
#'
#' With `derive = TRUE`, three gaps of the release are filled by rule, and
#' the rows are marked `derived`.  The rules are temporary: each applies
#' only while the release gives the group or the member no ISO3 code.
#' \itemize{
#'   \item `ESH` joins `AU_NORTHERN_AFRICA`: the release lists the Sahrawi
#'     Republic without an ISO3 code.
#'   \item `AU_AFRICA` is the union of the African Union regions.
#'   \item `UNSDG_OCEANIAexAUSNZL` is `UNSDG_OCEANIA` without the members
#'     of `UNSDG_AUSTRALIANEWZEALAND`.
#' }
#'
#' @param groupings Character vector of grouping codes to keep (for
#'   example `"WB_INCOME"`), or `NULL` (default) for every
#'   grouping.
#' @param ref Character.  Full commit hash (40 hexadecimal characters) of
#'   the release to read; a branch, a tag or a short hash is refused.
#'   `NULL` (default) reads `getOption("dw.grouping_ref")`, else the
#'   toolkit's default release.
#' @param derive Logical.  Fill the three gaps described above.  Default
#'   `TRUE`.
#' @param overwrite Logical.  In producer mode, fetch the file again and
#'   replace the frozen copy.  Default `FALSE`.  A reviewer session stops.
#' @param refresh Renamed `overwrite` in v0.21.0; a call that uses it stops.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return A tibble with one row per group and member country, sorted by
#'   grouping, group and country: `GROUPING`, `GROUP`, `GROUP_NAME`,
#'   `REF_AREA` (ISO3), `REF_AREA_NAME` (the country's UNICEF name, or
#'   `""`) and `derived` (`TRUE` for a row made by one of the three
#'   rules).
#'
#' @examples
#' # A made-up release with one grouping, frozen in a temporary folder (the
#' # real release is fetched once in producer mode and deposited)
#' root <- tempfile("release_")
#' ref <- strrep("a", 40)
#' f <- file.path(root, "raw.githubusercontent.com", "unicef-drp",
#'                "Country-and-Region-Metadata-API-DB", ref, "country_region.csv")
#' dir.create(dirname(f), recursive = TRUE)
#' write.csv(data.frame(is_latest = "True", unicef_root_code = "MY_REGIONS",
#'                      unicef_aggregate_code = c("NORTH", "NORTH", "SOUTH"),
#'                      country_iso3 = c("BFA", "MLI", "NER"),
#'                      native_aggregate_name = c("North", "North", "South"),
#'                      native_country_name = "",
#'                      unicef_country_name = c("Burkina Faso", "Mali", "Niger")),
#'           f, row.names = FALSE)
#' jsonlite::write_json(list(sha256 = digest::digest(file = f, algo = "sha256")),
#'                      paste0(f, ".provenance.json"), auto_unbox = TRUE)
#' dw_frozen_root <- root
#' old <- options(dw.grouping_ref = ref)
#'
#' dw_groupings(verbose = FALSE)
#' options(old)
#' rm(dw_frozen_root)
#'
#' \dontrun{
#' # With the default release
#' map <- dw_groupings()                              # every grouping
#' income <- dw_groupings("WB_INCOME")                # one grouping
#' as_released <- dw_groupings(derive = FALSE)        # without the derived rows
#'
#' # With a release pinned by its full commit hash, here the release of
#' # 7 November 2026 (the default before v0.19.1): the groups stay the same
#' # when the toolkit's default moves
#' nov <- "efc7276f0592ef857caa4b2abd4cea10ff0d8c7f"
#' income_nov <- dw_groupings("WB_INCOME", ref = nov)
#' options(dw.grouping_ref = nov)                     # or for every later call
#' }
#' @seealso [dw_aggregate_groupings()], which aggregates a country-level
#'   table with this map.
#' @family demographics
#' @export
dw_groupings <- function(groupings = NULL,
                          ref       = NULL,
                          derive    = TRUE,
                          overwrite = FALSE,
                          verbose   = NULL,
                          debug     = NULL,
                          refresh) {

	.dw_args_renamed("dw_groupings", c(refresh = "overwrite"), !missing(refresh))
	.cso_require(c("dplyr", "readr"), where = "dw_groupings")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (!is.null(groupings) &&
	    (!is.character(groupings) || length(groupings) == 0L || anyNA(groupings))) {
		stop("[cso_toolkit.dw_groupings] `groupings` must be a character vector of grouping codes, or NULL.\n  Fix: pass, for example, groupings = \"WB_INCOME\", or leave it out for every grouping.",
		     call. = FALSE)
	}
	derive <- .dw_grouping_flag(derive, "derive")
	overwrite <- .dw_grouping_flag(overwrite, "overwrite")
	.dw_reviewer_no_overwrite("dw_groupings", "the frozen region release", overwrite)
	ref <- .dw_grouping_ref(ref)
	path <- .dw_grouping_file(ref, overwrite = overwrite, v = v, d = d)

	raw <- readr::read_csv(path, col_types = readr::cols(.default = readr::col_character()),
	                       na = character(), progress = FALSE)
	lacking <- setdiff(.DW_GROUPING_COLUMNS, names(raw))
	if (length(lacking) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_groupings] The region file lacks recognised columns: %s\n  Got: %s\n  Fix: read a commit of the release whose country_region.csv has these columns: %s.",
			paste(lacking, collapse = ", "),
			paste(utils::head(names(raw), 12), collapse = ", "),
			paste(.DW_GROUPING_COLUMNS, collapse = ", ")
		), call. = FALSE)
	}
	n_rows <- nrow(raw)
	raw <- raw[tolower(trimws(raw$is_latest)) == "true", , drop = FALSE]
	n_current <- nrow(raw)
	# One name per country, taken over every grouping of the release, so
	# that `groupings` does not change a country's name.
	country_names <- .dw_grouping_country_names(raw$country_iso3, raw$unicef_country_name)
	x <- data.frame(
		GROUPING     = raw$unicef_root_code,
		GROUP       = raw$unicef_aggregate_code,
		GROUP_NAME  = raw$native_aggregate_name,
		REF_AREA     = raw$country_iso3,
		country_name = raw$native_country_name,
		stringsAsFactors = FALSE
	)
	if (derive) {
		x <- .dw_grouping_derive(x)
	} else {
		x$derived <- rep(FALSE, nrow(x))
	}
	x <- x[nzchar(x$GROUP) & nzchar(x$REF_AREA), , drop = FALSE]
	if (nrow(x) == 0L) {
		stop(sprintf(
			"[cso_toolkit.dw_groupings] The region file has no current membership.\n  Rows: %d. Rows with is_latest = True: %d. Of those, rows with a group code and an ISO3 code: 0.\n  Fix: read a commit of the release whose country_region.csv marks its current rows with is_latest = True and gives them unicef_aggregate_code and country_iso3.",
			n_rows, n_current
		), call. = FALSE)
	}
	x$GROUP_NAME <- .dw_grouping_one_name(x)
	# One row per grouping, group and country: the release repeats a pair
	# when two trees of a grouping hold the same group.
	# Sorted byte by byte (method = "radix"), so the order does not depend
	# on the session's locale.
	x <- x[order(x$GROUPING, x$GROUP, x$REF_AREA, method = "radix"), , drop = FALSE]
	x <- x[!duplicated(x[, c("GROUPING", "GROUP", "REF_AREA")]), , drop = FALSE]

	if (!is.null(groupings)) {
		unknown <- setdiff(groupings, x$GROUPING)
		if (length(unknown) > 0) {
			stop(sprintf(
				"[cso_toolkit.dw_groupings] Unknown grouping(s): %s\n  Groupings of this release: %s\n  Fix: pass one or more of the groupings listed above, or NULL for all of them.",
				paste(unknown, collapse = ", "),
				paste(sort(unique(x$GROUPING)), collapse = ", ")
			), call. = FALSE)
		}
		x <- x[x$GROUPING %in% groupings, , drop = FALSE]
	}
	# The derived rows take the name of the country's other rows.
	x$REF_AREA_NAME <- unname(country_names[x$REF_AREA])
	x$REF_AREA_NAME[is.na(x$REF_AREA_NAME)] <- ""
	out <- dplyr::as_tibble(x[, c("GROUPING", "GROUP", "GROUP_NAME", "REF_AREA", "REF_AREA_NAME",
	                              "derived")])
	n_derived <- length(unique(out$GROUP[out$derived]))
	.dw_msg("dw_groupings", "returned ", length(unique(out$GROUP)), " groups in ",
	        length(unique(out$GROUPING)), " groupings (", nrow(out), " memberships",
	        if (n_derived > 0) paste0("; ", sum(out$derived), " derived by rule") else "",
	        ")", v = v)
	out
}
