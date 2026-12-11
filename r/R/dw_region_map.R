# =============================================================================
# dw_region_map -- the one country-to-region map every sector uses
# =============================================================================
#
# Reads `country_region.csv` of the Country and Region Metadata release at
# a pinned commit and returns one row per region and member country.
#
# Source and pinning:
#   - The file is read from the frozen-file store, at
#       <dw_frozen_root>/raw.githubusercontent.com/<repo>/<commit>/country_region.csv
#     which is where dw_use(<url>) freezes a remote file, so a deposit made
#     for dw_use() is read here and the other way round.
#   - The default commit is the release of 7 November 2026.  Its SHA-256 is
#     recorded below and checked on every read.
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
# Each rule applies only while the release lacks the code or the member, so
# it stops by itself once upstream fills the gap.
#
# TODO: Python and Stata siblings (R only for now; tracked with the
# dw_regions ports in issue #339).

.DW_REGION_REPO <- "unicef-drp/Country-and-Region-Metadata-API-DB"
.DW_REGION_FILE <- "country_region.csv"
.DW_REGION_REF  <- "efc7276f0592ef857caa4b2abd4cea10ff0d8c7f"

# Releases whose bytes are known: commit -> release date and SHA-256.
.DW_REGION_RELEASES <- list(
	efc7276f0592ef857caa4b2abd4cea10ff0d8c7f = list(
		date   = "2026-11-07",
		sha256 = "74a5512441d7e2b7d6c2402ed978fbe30ea71f8894eaa2a9701a2f8ed6a928bd"
	)
)

.DW_REGION_COLUMNS <- c("is_latest", "unicef_root_code", "unicef_aggregate_code",
                        "country_iso3", "native_aggregate_name", "native_country_name")

#' The commit of the region release to read
#'
#' `ref`, else `getOption("dw.region_ref")`, else the toolkit's default.
#' @keywords internal
#' @noRd
.dw_region_ref <- function(ref = NULL) {
	if (is.null(ref)) ref <- getOption("dw.region_ref", .DW_REGION_REF)
	if (!is.character(ref) || length(ref) != 1L || is.na(ref) ||
	    !grepl("^[A-Za-z0-9._-]+$", ref)) {
		stop("[cso_toolkit.dw_region_map] `ref` must be one commit hash or tag name.\n  Fix: pass the full commit hash of a Country and Region Metadata release, or leave `ref` out to read the toolkit's default release.",
		     call. = FALSE)
	}
	ref
}

#' URL that names a release file in the frozen-file store
#' @keywords internal
#' @noRd
.dw_region_url <- function(ref) {
	sprintf("https://raw.githubusercontent.com/%s/%s/%s", .DW_REGION_REPO, ref, .DW_REGION_FILE)
}

#' Stop unless a release file has the bytes it should have
#'
#' A known release is checked against the SHA-256 recorded in the toolkit.
#' Any other commit is checked against its provenance sidecar when it has
#' one.
#' @keywords internal
#' @noRd
.dw_region_verify <- function(path, ref) {
	.require("digest")
	got <- tolower(.dw_sha256_file(path))
	known <- .DW_REGION_RELEASES[[ref]]
	if (!is.null(known)) {
		if (!identical(got, known$sha256)) {
			stop(sprintf(
				"[cso_toolkit.dw_region_map] The region file is not the release of %s.\n  File: %s\n  SHA-256 expected: %s\n  SHA-256 found:    %s\n  Fix: delete the file and its .provenance.json, then fetch it again in producer mode, or copy the frozen file from the deposit.",
				known$date, path, known$sha256, got
			), call. = FALSE)
		}
		return(invisible(got))
	}
	sidecar <- paste0(path, ".provenance.json")
	if (file.exists(sidecar)) {
		.require("jsonlite")
		recorded <- tryCatch(jsonlite::fromJSON(sidecar)$sha256, error = function(e) NULL)
		if (is.character(recorded) && length(recorded) == 1L && !identical(tolower(recorded), got)) {
			stop(sprintf(
				"[cso_toolkit.dw_region_map] The region file does not match its provenance record.\n  File: %s\n  SHA-256 recorded: %s\n  SHA-256 found:    %s\n  Fix: delete the file and its .provenance.json, then fetch it again in producer mode.",
				path, tolower(recorded), got
			), call. = FALSE)
		}
	}
	invisible(got)
}

#' Fetch a release file from the private repository into `dest`
#'
#' Tries the public URL (it answers once the repository is public), then
#' the GitHub CLI, then a token in `GH_TOKEN`, `GITHUB_TOKEN` or
#' `GITHUB_PAT`.  Returns `TRUE` when `dest` holds the file.
#' @keywords internal
#' @noRd
.dw_region_download <- function(ref, dest) {
	api_path <- sprintf("repos/%s/contents/%s?ref=%s", .DW_REGION_REPO, .DW_REGION_FILE, ref)
	got_file <- function() file.exists(dest) && isTRUE(file.size(dest) > 0)
	ok <- tryCatch(
		suppressWarnings(utils::download.file(.dw_region_url(ref), destfile = dest,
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

#' Path of the frozen release file, fetching it once in producer mode
#' @keywords internal
#' @noRd
.dw_region_file <- function(ref, refresh = FALSE, v = TRUE, d = FALSE) {
	url <- .dw_region_url(ref)
	resolved <- .dw_frozen_root_resolved()
	.dw_frozen_root_notify_once(resolved)
	frozen <- file.path(resolved$path, sub("^https?://", "", url))
	is_reviewer <- isTRUE(.try_get("dw_mode") == "reviewer")
	.dw_dbg("dw_region_map", "frozen file: ", frozen, d = d)
	if (file.exists(frozen) && (is_reviewer || !isTRUE(refresh))) {
		.dw_region_verify(frozen, ref)
		return(frozen)
	}
	if (is_reviewer) {
		stop(sprintf(
			"[cso_toolkit.dw_region_map] Reviewer mode forbids fetching from the network.\n  Missing frozen copy: %s\n  Fix:\n   1. If the path above is wrong, set `dw_frozen_root <- '<your-canonical-frozen-path>'` in your profile.\n   2. Otherwise, a producer must call dw_region_map() once and deposit the frozen file and its .provenance.json.",
			frozen
		), call. = FALSE)
	}
	tmp <- tempfile(fileext = ".csv")
	on.exit(unlink(tmp), add = TRUE)
	.dw_msg("dw_region_map", "fetching the region release at ", ref, v = v)
	if (!.dw_region_download(ref, tmp)) {
		stop(sprintf(
			"[cso_toolkit.dw_region_map] Could not fetch the region release (%s at %s).\n  The repository is private, so the fetch needs your GitHub access.\n  Fix: any one of\n   1. Sign in to the GitHub CLI (`gh auth login`) with an account that can read the repository.\n   2. Set GH_TOKEN to a token that can read it.\n   3. Copy the frozen file and its .provenance.json from the deposit to: %s",
			.DW_REGION_REPO, ref, frozen
		), call. = FALSE)
	}
	.dw_region_verify(tmp, ref)
	dir.create(dirname(frozen), recursive = TRUE, showWarnings = FALSE)
	if (!file.copy(tmp, frozen, overwrite = TRUE)) {
		stop(sprintf(
			"[cso_toolkit.dw_region_map] Could not write the frozen region file.\n  Path: %s\n  Fix: check that the folder is writable, or set `dw_frozen_root` to one that is.",
			frozen
		), call. = FALSE)
	}
	sidecar <- .write_remote_provenance(url, frozen)
	.dw_msg("dw_region_map", "frozen to ", frozen, "; deposit it with ", basename(sidecar),
	        " so that later runs read the same bytes", v = v)
	frozen
}

#' Apply the temporary derivations to the current rows of a release
#'
#' `x` has the columns GROUPING, REGION, REGION_NAME, REF_AREA and
#' `country_name`.  Returns `x` with a logical `derived` column and the
#' derived rows added.
#' @keywords internal
#' @noRd
.dw_region_derive <- function(x) {
	x$derived <- FALSE
	member <- function(code) x$REF_AREA[x$REGION == code & nzchar(x$REF_AREA)]
	# 1. The Sahrawi Republic has no ISO3 code in the release.
	esh <- x$GROUPING == "AU_AFRICA" & !nzchar(x$REF_AREA) &
		x$country_name == "Sahrawi Republic" & nzchar(x$REGION)
	for (i in which(esh)) {
		if (!"ESH" %in% member(x$REGION[i])) {
			x$REF_AREA[i] <- "ESH"
			x$derived[i] <- TRUE
		}
	}
	# 2. AU_AFRICA: every member of the African Union regions.
	if (!"AU_AFRICA" %in% x$REGION) {
		au <- unique(x$REF_AREA[x$GROUPING == "AU_AFRICA" & nzchar(x$REF_AREA) & nzchar(x$REGION)])
		if (length(au) > 0) {
			x <- rbind(x, data.frame(
				GROUPING = "AU_AFRICA", REGION = "AU_AFRICA", REGION_NAME = "African Union",
				REF_AREA = au, country_name = "", derived = TRUE, stringsAsFactors = FALSE
			))
		}
	}
	# 3. Oceania without Australia and New Zealand.
	if (!"UNSDG_OCEANIAexAUSNZL" %in% x$REGION) {
		oceania <- unique(member("UNSDG_OCEANIA"))
		ausnzl <- unique(member("UNSDG_AUSTRALIANEWZEALAND"))
		if (length(oceania) > 0 && length(ausnzl) > 0) {
			x <- rbind(x, data.frame(
				GROUPING = "UNSDG_REGION_GLOBAL", REGION = "UNSDG_OCEANIAexAUSNZL",
				REGION_NAME = "Oceania (excluding Australia and New Zealand)",
				REF_AREA = setdiff(oceania, ausnzl), country_name = "", derived = TRUE,
				stringsAsFactors = FALSE
			))
		}
	}
	x
}

#' The country-to-region map of the Country and Region Metadata release
#'
#' Returns one row per region and member country, for every regional
#' grouping of the release: UNICEF reporting and programme regions, UN SDG
#' regions, the regional commissions, World Bank regions and income
#' groups, WHO, UNFPA and African Union regions, and others.  Every sector
#' aggregates with this one map, so that a region means the same countries
#' in every output.
#'
#' The map is read from `country_region.csv` at a pinned commit of the
#' release repository.  The default is the release of 7 November 2026, and
#' its SHA-256 is checked on every read.  The file is kept in the
#' frozen-file store, at
#' `<dw_frozen_root>/raw.githubusercontent.com/<repository>/<commit>/country_region.csv`,
#' with a `.provenance.json` beside it.  The repository is private: in
#' producer mode a missing file is fetched with the GitHub CLI (`gh`) or
#' with a token in `GH_TOKEN`, `GITHUB_TOKEN` or `GITHUB_PAT`; in reviewer
#' mode the file must already be frozen.
#'
#' Only current memberships are kept (`is_latest`), and only rows with a
#' region code and an ISO3 code.  A grouping is the release's
#' `unicef_root_code` and a region its `unicef_aggregate_code`.  No region
#' code belongs to two groupings.  A country can be in several regions of
#' one grouping (`UNICEF_SSA` holds the countries of `UNICEF_ESA` and
#' `UNICEF_WCA`).
#'
#' With `derive = TRUE`, three gaps of the release are filled by rule, and
#' the rows are marked `derived`.  The rules are temporary: each applies
#' only while the release lacks the code or the member.
#' \itemize{
#'   \item `ESH` joins `AU_NORTHERN_AFRICA`: the release lists the Sahrawi
#'     Republic without an ISO3 code.
#'   \item `AU_AFRICA` is the union of the African Union regions.
#'   \item `UNSDG_OCEANIAexAUSNZL` is `UNSDG_OCEANIA` without the members
#'     of `UNSDG_AUSTRALIANEWZEALAND`.
#' }
#'
#' @param groupings Character vector of grouping codes to keep (for
#'   example `"UNICEF_REP_REG_GLOBAL"`), or `NULL` (default) for every
#'   grouping.
#' @param ref Character.  Commit hash of the release to read.  `NULL`
#'   (default) reads `getOption("dw.region_ref")`, else the toolkit's
#'   default release.
#' @param derive Logical.  Fill the three gaps described above.  Default
#'   `TRUE`.
#' @param refresh Logical.  In producer mode, fetch the file again even
#'   when a frozen copy exists.  Default `FALSE`.  Ignored in reviewer
#'   mode.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return A tibble with one row per region and member country, sorted by
#'   grouping, region and country: `GROUPING`, `REGION`, `REGION_NAME`,
#'   `REF_AREA` (ISO3) and `derived` (`TRUE` for a row made by one of the
#'   three rules).
#'
#' @examples
#' \dontrun{
#' # Every grouping
#' map <- dw_region_map()
#'
#' # The UNICEF reporting regions only
#' unicef <- dw_region_map("UNICEF_REP_REG_GLOBAL")
#'
#' # The release as published, without the derived rows
#' as_released <- dw_region_map(derive = FALSE)
#' }
#' @seealso [dw_regions()], which aggregates a country-level table with
#'   this map.
#' @family demographics
#' @export
dw_region_map <- function(groupings = NULL,
                          ref       = NULL,
                          derive    = TRUE,
                          refresh   = FALSE,
                          verbose   = NULL,
                          debug     = NULL) {

	.cso_require(c("dplyr", "readr"), where = "dw_region_map")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (!is.null(groupings) &&
	    (!is.character(groupings) || length(groupings) == 0L || anyNA(groupings))) {
		stop("[cso_toolkit.dw_region_map] `groupings` must be a character vector of grouping codes, or NULL.\n  Fix: pass, for example, groupings = \"UNICEF_REP_REG_GLOBAL\", or leave it out for every grouping.",
		     call. = FALSE)
	}
	ref <- .dw_region_ref(ref)
	path <- .dw_region_file(ref, refresh = refresh, v = v, d = d)

	raw <- readr::read_csv(path, col_types = readr::cols(.default = readr::col_character()),
	                       na = character(), progress = FALSE)
	lacking <- setdiff(.DW_REGION_COLUMNS, names(raw))
	if (length(lacking) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_region_map] The region file lacks recognised columns: %s\n  Got: %s\n  Fix: read a commit of the release whose country_region.csv has these columns: %s.",
			paste(lacking, collapse = ", "),
			paste(utils::head(names(raw), 12), collapse = ", "),
			paste(.DW_REGION_COLUMNS, collapse = ", ")
		), call. = FALSE)
	}
	raw <- raw[tolower(raw$is_latest) == "true", , drop = FALSE]
	x <- data.frame(
		GROUPING     = raw$unicef_root_code,
		REGION       = raw$unicef_aggregate_code,
		REGION_NAME  = raw$native_aggregate_name,
		REF_AREA     = raw$country_iso3,
		country_name = raw$native_country_name,
		stringsAsFactors = FALSE
	)
	x <- if (isTRUE(derive)) .dw_region_derive(x) else transform(x, derived = FALSE)
	x <- x[nzchar(x$REGION) & nzchar(x$REF_AREA), , drop = FALSE]
	# One row per region and country: the release repeats a pair when two
	# trees of a grouping hold the same region.
	# Sorted byte by byte (method = "radix"), so the order does not depend
	# on the session's locale.
	x <- x[order(x$GROUPING, x$REGION, x$REF_AREA, method = "radix"), , drop = FALSE]
	x <- x[!duplicated(x[, c("REGION", "REF_AREA")]), , drop = FALSE]

	if (!is.null(groupings)) {
		unknown <- setdiff(groupings, x$GROUPING)
		if (length(unknown) > 0) {
			stop(sprintf(
				"[cso_toolkit.dw_region_map] Unknown grouping(s): %s\n  Groupings of this release: %s\n  Fix: pass one or more of the groupings listed above, or NULL for all of them.",
				paste(unknown, collapse = ", "),
				paste(sort(unique(x$GROUPING)), collapse = ", ")
			), call. = FALSE)
		}
		x <- x[x$GROUPING %in% groupings, , drop = FALSE]
	}
	out <- dplyr::as_tibble(x[, c("GROUPING", "REGION", "REGION_NAME", "REF_AREA", "derived")])
	n_derived <- length(unique(out$REGION[out$derived]))
	.dw_msg("dw_region_map", "returned ", length(unique(out$REGION)), " regions in ",
	        length(unique(out$GROUPING)), " groupings (", nrow(out), " memberships",
	        if (n_derived > 0) paste0("; ", sum(out$derived), " derived by rule") else "",
	        ")", v = v)
	out
}
