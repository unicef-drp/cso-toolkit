#-------------------------------------------------------------------
# 00_functions/dw_api.R
# Purpose: Uniform mode-aware wrapper around external API fetches.
#          Companion to dw_io.R. Sector scripts call dw_api_fetch()
#          instead of fromJSON / readSDMX / wbstats::wb_data / httr::GET /
#          httr::POST directly. The wrapper:
#            - Producer session: hit the live API, cache to deposit
#              (via dw_save -> Z: mirror + provenance sidecar), return
#            - Reviewer session: read from deposit cache; if missing, stop
#              with the standard provenance-contract message
#              (via .dw_require_no_api())
#            - Records every fetch in the cache's .provenance.json sidecar
#              (endpoint, params, fetched_at, user, mode, sha256)
#
# Cache layout in the deposit:
#   teamsRawData/_apis/<api>/<cache_key>.<ext>
#   teamsRawData/_apis/<api>/<cache_key>.<ext>.provenance.json
#
# Cache freshness: never expires automatically. Refresh is explicit
# (`refresh = TRUE`). The DBM owns refresh cadence per cache.
#
# Mode is a SESSION property (set in user_config.yml -> dw_mode, read by
# profile_DW-Production.R). dw_api_fetch has no `mode` argument.
#
# Public entry points:
#   dw_api_fetch(api, cache_key, ..., refresh = FALSE)
#   dw_api_cached(api, cache_key)         # always read cache; never fetch
#   dw_api_inventory(api = NULL)          # list cached fetches for an api
#
# Supported `api` values (from cross-sector audit 2026-05-23):
#   "uis"            UNESCO UIS indicators / generic JSON endpoints
#   "sdmx"           SDMX data fetch via rsdmx (any provider + flowRef)
#   "sdmx_codelist"  SDMX codelist GET + JSON parse to (code, name, description)
#   "wb"             World Bank wbstats::wb_data
#   "wb_indicators"  World Bank indicator catalogue (wbstats::wb_indicators)
#   "ilo"            ILO SDMX via rsdmx (provider = "ILO")
#   "unsd_sdg"       UNSD SDG API: httr::POST with form-encoded seriesCodes
#   "github_raw"     Pinned-commit raw.githubusercontent.com fetch
#   "http"           Generic HTTP GET returning text
#   "json_get"       Generic JSON GET -> parsed object
#   "csv"            Flat CSV-at-a-URL: SDMX REST-CSV, Data360, ILOSTAT rplumber
#-------------------------------------------------------------------

# ============================================================================
# Cache path resolution
# ============================================================================

#' Sandbox cache path for an API fetch
#'
#' Internal. Builds the cache path under `teamsRawData/_apis/<api>/`.
#'
#' @param api Character. API identifier (see file header for supported
#'   values).
#' @param cache_key Character. Short snake_case identifier; becomes the
#'   cache filename basename.
#' @param ext Character. File extension. Default `"csv"`.
#'
#' @return Character path under the sandbox raw-data root.
#'
#' @keywords internal
#' @noRd
.dw_api_cache_path <- function(api, cache_key, ext = "csv") {
	root <- .try_get("teamsRawData")
	if (is.na(root)) {
		stop("[cso_toolkit.dw_api] teamsRawData global is not set.\n  This usually means profile_<repo>.R has not been sourced yet.\n  Fix: source('profile_<repo>.R') first, or set teamsRawData <- '/path/to/raw' explicitly.",
		     call. = FALSE)
	}
	file.path(root, "_apis", api, paste0(cache_key, ".", ext))
}

# Key substrings that mark a credential; the same list as Python's
# _REDACT_SUBSTRINGS (dw_api.py).
.DW_REDACT_SUBSTRINGS <- c("token", "auth", "password", "passwd", "secret",
                           "api_key", "apikey", "client_secret", "headers", "cookie",
                           "bearer", "private")

#' Replace credential values with "<redacted>"
#'
#' Internal. The fetch arguments go into the cache's provenance sidecar;
#' a value whose name (case-insensitive) contains one of
#' `.DW_REDACT_SUBSTRINGS` is replaced with `"<redacted>"`, at any depth.
#' The R counterpart of Python's `_redact_sensitive()`. A named atomic
#' vector holding such a name becomes a list, so the other values keep
#' their names.
#'
#' @param x Usually the list of fetch arguments.
#' @return `x` with credential values replaced.
#' @keywords internal
#' @noRd
.dw_redact_sensitive <- function(x) {
	if (is.atomic(x) && !is.null(names(x)) && length(x) > 0) {
		if (!any(.dw_redact_hit(names(x)))) return(x)
		x <- as.list(x)
	}
	if (!is.list(x) || length(x) == 0) return(x)
	nm <- names(x)
	for (i in seq_along(x)) {
		if (!is.null(nm) && .dw_redact_hit(nm[[i]])) {
			x[i] <- list("<redacted>")
		} else if (!is.null(x[[i]])) {
			x[i] <- list(.dw_redact_sensitive(x[[i]]))
		}
	}
	x
}

#' Which names look like credentials
#'
#' @param keys Character vector of argument or list names.
#' @return Logical, one per name: `TRUE` when the name, lower-cased, contains
#'   one of `.DW_REDACT_SUBSTRINGS`. `NA` names give `FALSE`.
#' @keywords internal
#' @noRd
.dw_redact_hit <- function(keys) {
	k <- tolower(keys)
	vapply(k, function(s) !is.na(s) && any(vapply(.DW_REDACT_SUBSTRINGS, grepl, logical(1),
	                                              x = s, fixed = TRUE)),
	       logical(1), USE.NAMES = FALSE)
}

#' Per-API default cache extension
#'
#' Internal. Some APIs return data shapes that don't serialise cleanly to
#' CSV (e.g. `wbstats::wb_indicators` has list-columns), so they default to
#' RDS. Callers can still override via the `ext =` argument to
#' [dw_api_fetch()].
#'
#' @param api Character. API identifier.
#'
#' @return Character. Default extension (`"csv"`, `"rds"`, ...).
#'
#' @keywords internal
#' @noRd
.dw_api_default_ext <- function(api) {
	switch(api,
		"wb_indicators" = "rds",
		"json_get"      = "rds",   # returns nested lists
		"http"          = "rds",   # plain text; CSV would mis-shape
		"github_raw"    = "rds",   # arbitrary text / binary by ref
		# everything else flat-tabular -> csv
		"csv"
	)
}

#' Canonical cache path for an API fetch
#'
#' Internal. Mirrors [.dw_api_cache_path()] but resolves against
#' `teamsRawDataCanonical` (the read-side fallback for reviewers).
#'
#' @param api Character. API identifier.
#' @param cache_key Character. Cache filename basename.
#' @param ext Character. File extension. Default `"csv"`.
#'
#' @return Character path under the canonical raw-data root.
#'
#' @keywords internal
#' @noRd
.dw_api_canonical_cache_path <- function(api, cache_key, ext = "csv") {
	root <- .try_get("teamsRawDataCanonical")
	if (is.na(root)) {
		stop("[cso_toolkit.dw_api] teamsRawDataCanonical global is not set.\n  Reviewer-mode reads fall back to this canonical root when the sandbox cache is missing.\n  Fix: set teamsRawDataCanonical to the read-only Teams root that holds the deposit's _apis/ folder.",
		     call. = FALSE)
	}
	file.path(root, "_apis", api, paste0(cache_key, ".", ext))
}

#' Stop with the reviewer-mode lockout envelope
#'
#' Internal. R analogue of Python's `_dw_require_no_api()`. It used to call
#' `dw_require_no_api(api_name =, reason =)`, which only a profile defines,
#' and as `function(context = NULL)`: without a profile the stop said
#' "could not find function", with one "unused arguments" (#190).
#'
#' @keywords internal
#' @noRd
.dw_require_no_api <- function(api_name, reason) {
	stop(paste0(
		"[cso_toolkit.dw_api] Reviewer mode forbids live API calls.\n",
		"  Call:   ", api_name, "\n",
		"  Reason: ", reason, "\n",
		"  Fix:\n",
		"    1. The expected workflow is that a Database Manager has already populated the cache under teamsRawDataCanonical/_apis/. Verify the cache file exists at the path above.\n",
		"    2. If you ARE the producer, switch modes: set dw_mode: producer in user_config.yml and re-source the profile."),
		call. = FALSE)
}

# ============================================================================
# dw_api_fetch — main entry point
# ============================================================================

# The metadata keys dw_api_fetch() sets itself; a caller's metadata= cannot
# replace them (step 4, decision 4, docs/qa-audit-2026-12-05/decisions.md).
.dw_api_reserved_keys <- c("api", "cache_key", "fetched_at", "elapsed_secs",
                           "refresh_flag", "fetch_args", "previous_fetch")

#' The caller's metadata= without the keys the toolkit sets, with a warning
#' naming any that were dropped
#' @keywords internal
#' @noRd
.dw_api_caller_metadata <- function(metadata) {
	if (is.null(metadata) || !length(metadata)) return(NULL)
	# An entry without a name has no key to record under: it was dropped
	# without a word (#320). Python warns the same way.
	nm <- names(metadata)
	unnamed <- if (is.null(nm)) rep(TRUE, length(metadata)) else is.na(nm) | nm == ""
	if (any(unnamed)) {
		warning(sprintf(
			"[cso_toolkit.dw_api_fetch] metadata= has %d entr%s without a name; the cache's provenance leaves %s out.\n  Fix: name every entry, e.g. metadata = list(note = \"...\").",
			sum(unnamed), if (sum(unnamed) > 1) "ies" else "y",
			if (sum(unnamed) > 1) "them" else "it"), call. = FALSE)
		metadata <- metadata[!unnamed]
		if (!length(metadata)) return(NULL)
	}
	clash <- intersect(names(metadata), .dw_api_reserved_keys)
	if (length(clash)) {
		warning(sprintf(
			"[cso_toolkit.dw_api_fetch] metadata key(s) %s are set by the toolkit; the cache's provenance keeps the toolkit's value%s.\n  Fix: rename your key(s), e.g. %s.",
			paste(clash, collapse = ", "), if (length(clash) > 1) "s" else "",
			paste0("my_", clash[[1]])), call. = FALSE)
	}
	metadata[!names(metadata) %in% .dw_api_reserved_keys]
}

#' Fetch from an external API, mode-aware, with deposit cache
#'
#' Behaviour by session mode:
#' \itemize{
#'   \item **Producer**, cache present, `refresh = FALSE` — reads the cache.
#'   \item **Producer**, `refresh = TRUE` OR cache missing — hits the live
#'         API, writes the cache via [dw_save()] (which mirrors to Z: when
#'         mapped and emits a `.provenance.json` sidecar), and returns the
#'         result.
#'   \item **Reviewer** — reads the cache from the canonical deposit; if
#'         missing, stops via `.dw_require_no_api()` (the reviewer-mode envelope).
#' }
#'
#' Cache layout: `teamsRawData/_apis/<api>/<cache_key>.<ext>` with a
#' sibling `.provenance.json` recording endpoint, params, `fetched_at`,
#' user, mode, and sha256.
#'
#' @param api Character. API identifier. One of `"uis"`, `"sdmx"`,
#'   `"sdmx_codelist"`, `"wb"`, `"wb_indicators"`, `"ilo"`, `"unsd_sdg"`,
#'   `"github_raw"`, `"http"`, `"json_get"`, `"csv"`. See file header for details.
#' @param cache_key Character. Short snake_case identifier used as the
#'   cache filename basename.
#' @param refresh Logical. If `TRUE`, hit the API even when a cache exists
#'   and replace that cache (producer only). Default `FALSE`: an existing
#'   cache is read and never replaced.
#' @param ext Character. Cache file extension. Default `NULL` (= per-API
#'   default via `.dw_api_default_ext`).
#' @param metadata Named list merged into the cache's
#'   `.provenance.json` sidecar. A key the toolkit sets itself (`api`,
#'   `cache_key`, `fetched_at`, `elapsed_secs`, `refresh_flag`, `fetch_args`,
#'   `previous_fetch`) keeps the toolkit's value, with a warning.
#' @param takeover Logical. Multi-producer projects only: forwarded to
#'   [dw_save()] to replace a cache that was changed outside `dw_save()` or
#'   fetched by another user after this session started. Default `FALSE`.
#'   In a multi-producer project a cache fetched by another user is only
#'   ever replaced through `refresh = TRUE`; the new provenance keeps the
#'   previous fetch (`metadata$previous_fetch`: sha256, user, fetched_at).
#' @param ... API-specific arguments — see the per-API helpers
#'   (`.api_fetch_uis`, `.api_fetch_sdmx`, etc.). Each must be named. Only
#'   `api` and `cache_key` are read by position: `refresh`, `ext`,
#'   `metadata`, `takeover`, `verbose` and `debug` come after `...`, so R
#'   takes them only when they are named in full. Before v0.20.1 they came
#'   before `...`, and R took an argument that abbreviated one of them for
#'   it: `ref = "<sha>"` was read as `refresh`, never reached the
#'   `github_raw` fetcher, and the default branch was fetched (#606).
#'
#' @return The fetched (or cached) object, typed per the API's shape
#'   (tibble / data frame / list).
#'
#' @examples
#' # A cached response is read without the network; here the cache is
#' # written by hand in a temporary root
#' root <- tempfile("apis_")
#' dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
#' write.csv(data.frame(iso3c = "BFA", date = 2022, value = 22e6),
#'           file.path(root, "_apis", "wb", "wb_population.csv"), row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root; dw_apis_allowed <- FALSE
#' dw_api_fetch(api = "wb", cache_key = "wb_population", verbose = FALSE)
#' rm(teamsRawData, teamsRawDataCanonical, dw_apis_allowed)
#'
#' \dontrun{
#' # A first fetch needs a producer session with dw_apis_allowed (network)
#' entrance_age_primary <- dw_api_fetch(
#'   api      = "uis",
#'   endpoint = "indicators",
#'   params   = list(indicator = "299905"),
#'   cache_key = "uis_entrance_age_primary"
#' )
#' }
#' @seealso [dw_api_cached()] for cache-only reads; [dw_api_inventory()]
#'   to list existing caches; [dw_save()] (used to write the cache);
#'   [dw_use()] (used to read it back).
#' @family api
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_api_fetch <- function(api,
                         cache_key,
                         ...,
                         refresh = FALSE,
                         ext = NULL,
                         metadata = NULL,
                         takeover = FALSE,
                         verbose = NULL,
                         debug = NULL) {

	# Resolve per-api default extension if caller didn't override.
	if (is.null(ext)) ext <- .dw_api_default_ext(api)

	cache_path           <- .dw_api_cache_path(api, cache_key, ext)
	canonical_cache_path <- .dw_api_canonical_cache_path(api, cache_key, ext)
	args <- list(...)
	# `...` comes straight after `cache_key` (#606), so anything unnamed in
	# it was meant for `refresh` or another optional argument by position
	# and would otherwise travel to the fetcher.
	if (length(args) > 0 && (is.null(names(args)) || !all(nzchar(names(args))))) {
		stop(sprintf(
			"[cso_toolkit.dw_api_fetch] %d argument(s) after `cache_key` have no name.\n  Reason: only `api` and `cache_key` are read by position. `refresh`, `ext`, `metadata`, `takeover`, `verbose`, `debug` and the API's own arguments must be named in full (#606).\n  Fix: name each one, for example `refresh = TRUE`.",
			if (is.null(names(args))) length(args) else sum(!nzchar(names(args)))
		), call. = FALSE)
	}
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_dbg("dw_api_fetch", "api=", api, " cache_key=", cache_key, " refresh=", refresh, " ext=", ext, d = d)

	# Try cache first (sandbox or canonical fallback) unless explicit refresh.
	if (!isTRUE(refresh)) {
		hit_path <- if (file.exists(cache_path)) cache_path
		            else if (file.exists(canonical_cache_path)) canonical_cache_path
		            else NA_character_
		if (!is.na(hit_path)) {
			.dw_msg("dw_api_fetch", api, "/", cache_key, " cache hit: ", hit_path, v = v)
			return(dw_use(hit_path, verbose = FALSE, debug = d))
		}
	}

	# No cache hit (or refresh). Producer mode required to fetch.
	if (!isTRUE(.try_get("dw_apis_allowed"))) {
		cached <- file.exists(cache_path) || file.exists(canonical_cache_path)
		.dw_require_no_api(
			api_name = sprintf("dw_api_fetch('%s', cache_key='%s')", api, cache_key),
			reason = if (isTRUE(refresh) && cached)
				sprintf("refresh requested; the cache at %s is read without refresh", canonical_cache_path)
			else sprintf("cache missing at %s", canonical_cache_path)
		)
		return(invisible(NULL))  # defensive; .dw_require_no_api already stop()'d
	}

	# Producer mode: dispatch on api
	.dw_msg("dw_api_fetch", api, "/", cache_key, " fetching live...", v = v)
	t0 <- Sys.time()
	result <- switch(api,
		"uis"            = do.call(.api_fetch_uis,            args),
		"sdmx"           = do.call(.api_fetch_sdmx,           args),
		"sdmx_codelist"  = do.call(.api_fetch_sdmx_codelist,  args),
		"wb"             = do.call(.api_fetch_wb,             args),
		"wb_indicators"  = do.call(.api_fetch_wb_indicators,  args),
		"ilo"            = do.call(.api_fetch_ilo,            args),
		"unsd_sdg"       = do.call(.api_fetch_unsd_sdg,       args),
		"github_raw"     = do.call(.api_fetch_github_raw,     args),
		"http"           = do.call(.api_fetch_http,           args),
		"json_get"       = do.call(.api_fetch_json_get,       args),
		"csv"            = do.call(.api_fetch_csv,            args),
		stop(sprintf(
			"[cso_toolkit.dw_api_fetch] Unsupported api '%s'.\n  Supported: uis, sdmx, sdmx_codelist, wb, wb_indicators, ilo, unsd_sdg, github_raw, http, json_get, csv\n  Fix: pass one of the supported strings as `api =`, or add a new branch to the switch() in dw_api.R.",
			api
		), call. = FALSE)
	)
	elapsed <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
	.dw_dbg("dw_api_fetch", "fetched in ", round(elapsed, 2), "s; rows=", if (is.data.frame(result)) nrow(result) else NA, d = d)

	# `refresh = TRUE` over an existing cache is the explicit confirmation to
	# replace it: pass overwrite + force so dw_save()'s producer overwrite gate
	# (overwrite = NULL -> FALSE in producer mode) does not refuse the
	# documented refresh. Without refresh an existing cache is a hit (above)
	# and is never replaced.
	replacing <- isTRUE(refresh) && file.exists(cache_path)

	# Multi-producer projects (cso_project.yml): replacing a cache only ever
	# happens through that explicit refresh. When the cache was fetched by
	# another user, say so and keep the previous fetch in the new provenance
	# (`metadata$previous_fetch`; dw_save() adds `previous_sha256` too).
	# dw_save()'s out-of-band / concurrent guards still apply (`takeover`).
	previous_fetch <- NULL
	if (replacing && identical(dw_collaboration(), "multi-producer")) {
		prev <- tryCatch(jsonlite::read_json(paste0(cache_path, ".provenance.json")),
		                 error = function(e) NULL)
		if (!is.null(prev)) {
			previous_fetch <- list(
				sha256 = .dw_str1(prev$sha256),
				user = .dw_str1(prev$user),
				fetched_at = .dw_str1(prev$metadata$fetched_at %||% prev$written_at))
			if (!is.na(previous_fetch$user) && !identical(previous_fetch$user, .dw_current_user())) {
				.dw_msg("dw_api_fetch", "refresh replaces ", api, "/", cache_key, " fetched by ",
				        previous_fetch$user, " at ", previous_fetch$fetched_at,
				        "; its sha256 is kept as previous_fetch in the new provenance", v = v)
			}
		}
	}

	# Cache to deposit (writes via dw_save -> mode-aware path + Z: mirror +
	# provenance sidecar).
	api_metadata <- c(
		list(
			api           = api,
			cache_key     = cache_key,
			fetched_at    = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z", tz = "UTC"),
			elapsed_secs  = elapsed,
			refresh_flag  = isTRUE(refresh),
			# Credentials passed to the fetcher (token, headers, api_key, ...)
			# never reach the sidecar, as in Python.
			fetch_args    = .dw_redact_sensitive(args)
		),
		if (!is.null(previous_fetch)) list(previous_fetch = previous_fetch)
	)
	api_metadata <- c(api_metadata, .dw_api_caller_metadata(metadata))
	dw_save(result, path = cache_path, metadata = api_metadata,
	        overwrite = if (replacing) TRUE else NULL, force = replacing,
	        takeover = takeover, verbose = v, debug = d)

	.dw_msg("dw_api_fetch", "done: ", api, "/", cache_key, " (", if (is.data.frame(result)) paste0(nrow(result), " rows") else class(result)[1], ")", v = v)
	result
}

# ============================================================================
# dw_api_cached — explicit cache-only read
# ============================================================================

#' Read an API cache without fetching
#'
#' Cache-only counterpart to [dw_api_fetch()]. Always reads from the
#' canonical cache root and stops if no cache exists — useful in analysis
#' scripts that must remain reproducible without network access.
#'
#' @param api Character. API identifier.
#' @param cache_key Character. Cache filename basename.
#' @param ext Character. File extension. Default `"csv"`.
#'
#' @return The cached object.
#'
#' @seealso [dw_api_fetch()] (populates the cache); [dw_api_inventory()]
#'   (lists all caches).
#' @family api
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @examples
#' # Read a cache that an earlier dw_api_fetch() stored; this never touches
#' # the network. Here the cache is written by hand in a temporary root.
#' root <- tempfile("apis_")
#' dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
#' write.csv(data.frame(iso3c = "AAA", date = 2020, value = 1),
#'           file.path(root, "_apis", "wb", "wb_population.csv"), row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root
#' dw_api_cached("wb", cache_key = "wb_population", verbose = FALSE)
#' rm(teamsRawData, teamsRawDataCanonical)
#' @export
dw_api_cached <- function(api, cache_key, ext = "csv", verbose = NULL, debug = NULL) {
	cache_path <- .dw_api_canonical_cache_path(api, cache_key, ext)
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_msg("dw_api_cached", "reading cache ", api, "/", cache_key, v = v)
	.dw_dbg("dw_api_cached", "cache_path=", cache_path, d = d)
	if (!file.exists(cache_path)) {
		stop(sprintf(
			"[cso_toolkit.dw_api_cached] No cache at %s\n  Reason: the cached fetch has not been produced yet (or the wrong api / cache_key / ext was passed).\n  Fix:\n    1. Ask the Database Manager to run dw_api_fetch('%s', cache_key = '%s', ...) in producer mode, OR\n    2. Verify api/cache_key/ext spelling: an `ext` mismatch is a common cause.",
			cache_path, api, cache_key
		), call. = FALSE)
	}
	out <- dw_use(cache_path, verbose = FALSE, debug = d)
	.dw_msg("dw_api_cached", "loaded ", if (is.data.frame(out)) paste0(nrow(out), " rows") else class(out)[1], v = v)
	out
}

# ============================================================================
# dw_api_inventory — list cached fetches
# ============================================================================

#' List all cached API fetches under the canonical root
#'
#' Walks `teamsRawDataCanonical/_apis/<api>/` and returns a row per cache
#' file (excluding `.provenance.json` sidecars). When a sidecar is present,
#' its `metadata$fetched_at` is pulled into the result for auditability.
#'
#' @param api Character. Optional API filter; default `NULL` lists all.
#'
#' @return A data frame with columns `api`, `cache_key`, `ext`, `size_bytes`,
#'   `mtime`, `fetched_at`. Empty data frame when no caches exist.
#'
#' @seealso [dw_api_fetch()] (populates caches); [dw_api_cached()] (reads
#'   a single cache).
#' @family api
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @examples
#' # Every cache under the canonical raw-data root
#' root <- tempfile("apis_")
#' dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
#' write.csv(data.frame(iso3c = "AAA", value = 1),
#'           file.path(root, "_apis", "wb", "wb_population.csv"), row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root
#' dw_api_inventory(verbose = FALSE)[, c("api", "cache_key", "ext")]
#' nrow(dw_api_inventory(api = "unsd_sdg", verbose = FALSE))
#' rm(teamsRawData, teamsRawDataCanonical)
#' @export
dw_api_inventory <- function(api = NULL, verbose = NULL, debug = NULL) {
	root <- file.path(.try_get("teamsRawDataCanonical"), "_apis")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_msg("dw_api_inventory", "scanning ", if (is.null(api)) "all APIs" else api, v = v)
	.dw_dbg("dw_api_inventory", "root=", root, d = d)
	if (!dir.exists(root)) return(data.frame())
	apis <- if (is.null(api)) list.dirs(root, recursive = FALSE, full.names = FALSE)
	        else api
	rows <- list()
	for (a in apis) {
		dir <- file.path(root, a)
		if (!dir.exists(dir)) next
		# Exclude .provenance.json sidecars from inventory
		files <- list.files(dir, full.names = TRUE)
		files <- files[!grepl("\\.provenance\\.json$", files)]
		for (f in files) {
			ext <- tools::file_ext(f)
			fi  <- file.info(f, extra_cols = FALSE)
			prov_path <- paste0(f, ".provenance.json")
			fetched_at <- NA_character_
			if (file.exists(prov_path) && requireNamespace("jsonlite", quietly = TRUE)) {
				prov <- tryCatch(jsonlite::read_json(prov_path), error = function(e) NULL)
				fetched_at <- prov$metadata$fetched_at %||% prov$written_at %||% NA_character_
			}
			rows[[length(rows) + 1]] <- data.frame(
				api = a,
				cache_key = tools::file_path_sans_ext(basename(f)),
				ext = ext,
				size_bytes = fi$size,
				mtime = format(fi$mtime),
				fetched_at = fetched_at,
				stringsAsFactors = FALSE
			)
		}
	}
	if (length(rows) == 0) return(data.frame())
	out <- do.call(rbind, rows)
	.dw_msg("dw_api_inventory", "found ", nrow(out), " cache file(s)", v = v)
	out
}

# ============================================================================
# Per-API fetchers (internal)
# ============================================================================

#' HTTP GET / POST with the toolkit's error envelope
#'
#' Internal. R's counterpart of Python's `_http_call()`: every fetcher that
#' reads a URL goes through it, so a timeout, an unreachable host and an
#' HTTP status error say the same thing in both languages (step 4,
#' decision 5, docs/qa-audit-2026-12-05/decisions.md). Before, R showed
#' httr's, curl's or jsonlite's own message.
#'
#' @param method Character. `"GET"` or `"POST"`.
#' @param url Character. URL.
#' @param ... Passed to `httr::GET` / `httr::POST` (e.g.
#'   `config = httr::timeout(600)`).
#'
#' @return The `httr` response, when its status is below 400.
#'
#' @keywords internal
#' @noRd
.dw_http_call <- function(method, url, ...) {
	.require("httr")
	method <- toupper(method)
	verb <- switch(method, GET = httr::GET, POST = httr::POST)
	# Only curl's own errors are network failures, as Python catches only
	# requests' Timeout / ConnectionError; an argument error passes through
	# unchanged rather than being reported as an unreachable host.
	resp <- tryCatch(verb(url, ...), curl_error = function(e) {
		why <- conditionMessage(e)
		if (inherits(e, "curl_error_operation_timedout")) {
			stop(sprintf(
				"[cso_toolkit.dw_api] HTTP %s timed out: %s\n  Underlying error: %s\n  Fix: retry later, or, for the sources that hand extra arguments to httr (sdmx_codelist, unsd_sdg, http), pass config = httr::timeout(600) to dw_api_fetch() (named: unnamed, it lands in another argument). If this is a UNICEF-laptop corporate-network issue, try a different network -- corporate proxies sometimes block long-lived API calls invisibly.",
				method, url, why), call. = FALSE)
		}
		stop(sprintf(
			"[cso_toolkit.dw_api] HTTP %s could not reach: %s\n  Underlying error: %s\n  Fix: verify network reachability; if on the UNICEF corporate network, try a personal hotspot or VPN. The corporate proxy may silently block this host.",
			method, url, why), call. = FALSE)
	})
	if (httr::http_error(resp)) {
		body <- tryCatch(suppressWarnings(.dw_http_text(resp)), error = function(e) "")
		stop(sprintf(
			"[cso_toolkit.dw_api] HTTP %s %s returned status %s.\n  Body (truncated): %s\n  Fix: check the API's docs for that status code; common causes are bad query parameters (400), missing auth (401/403), a wrong path or cache_key (404), or rate limiting (429).",
			method, url, httr::status_code(resp), substr(body, 1, 300)), call. = FALSE)
	}
	resp
}

#' The body of a response as UTF-8 text
#'
#' Decodes the bytes by the charset the `Content-Type` header declares;
#' without one, as UTF-8 when they are valid UTF-8, and otherwise as Latin-1
#' with a warning (Python's `requests` also falls back to Latin-1 for text).
#' It never returns `NA`: `httr::content(as = "text", encoding = "UTF-8")`
#' did on one invalid byte, and the fetcher then returned, and cached, an
#' empty table.
#'
#' `resp` is forced first, so the request runs even when `content()` does not
#' look at its argument (as a test's mock may not).
#' @keywords internal
#' @noRd
.dw_http_text <- function(resp) {
	force(resp)
	bytes <- httr::content(resp, as = "raw")
	if (!length(bytes)) return("")
	txt <- rawToChar(bytes)
	ctype <- httr::headers(resp)[["content-type"]]
	charset <- if (length(ctype) == 1L && grepl("charset=", ctype, ignore.case = TRUE)) {
		sub("^.*charset=[\"']?([^;\"' ]+).*$", "\\1", ctype, ignore.case = TRUE)
	} else ""
	if (nzchar(charset)) {
		out <- suppressWarnings(tryCatch(iconv(txt, from = charset, to = "UTF-8"),
		                                 error = function(e) NA_character_))
		if (!is.na(out)) return(out)
	}
	if (validUTF8(txt)) {
		Encoding(txt) <- "UTF-8"
		return(txt)
	}
	warning(sprintf(
		"[cso_toolkit.dw_api] The body from %s is not valid UTF-8%s; read as Latin-1.\n  Fix: check the text (accented names especially); if the source uses another encoding, read it with api = \"http\" and convert with iconv().",
		resp$url %||% "the server", if (nzchar(charset)) paste0(" nor ", charset) else ""), call. = FALSE)
	iconv(txt, from = "latin1", to = "UTF-8")
}

#' UNESCO UIS API fetcher
#'
#' Internal. Builds the URL as `<base>/<endpoint>?key1=val1&...` and parses
#' the JSON response into a data frame, as Python does: the `records` member
#' when present, any top-level array (an empty one is a 0-row frame), or an
#' object of scalars (nulls included) as one row. Any other body is refused,
#' pointing to `api = "json_get"`.
#'
#' @param endpoint Character. UIS endpoint (e.g. `"indicators"`).
#' @param params Named list. Query parameters.
#' @param ... Reserved for forward compatibility.
#'
#' @return Data frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_uis <- function(endpoint = "indicators", params = list(), ...) {
	.require("jsonlite")
	.require("httr")
	base <- "https://api.uis.unesco.org/api/public/data/"
	url <- paste0(base, endpoint)
	if (length(params) > 0) {
		# URL-encode both keys and values so a param value containing
		# `&` / `=` / space / non-ASCII doesn't corrupt the query.
		# Backported from DW-Production; see B4 in
		# docs/dw-production-alignment-2026-05-25.md. A vector value repeats
		# its key (indicator=a&indicator=b), as requests does in Python;
		# recycling the names instead sent a value under the next key.
		vals <- lapply(params, as.character)
		qs <- paste(
			utils::URLencode(rep(names(params), lengths(vals)), reserved = TRUE),
			vapply(unlist(vals, use.names = FALSE), utils::URLencode, character(1), reserved = TRUE),
			sep = "=", collapse = "&"
		)
		url <- paste0(url, "?", qs)
	}
	txt <- .dw_http_text(.dw_http_call("GET", url))
	body <- tryCatch(jsonlite::fromJSON(txt), error = function(e) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_uis] UIS API returned non-JSON body (URL: %s).\n  First 300 chars: %s\n  Fix: verify the endpoint name; the UIS API redirects bad endpoints to an HTML error page.",
			url, substr(txt, 1, 300)), call. = FALSE)
	})
	# jsonlite tells an object from an array by its names: `{}` has
	# character(0), `[]` has NULL.
	is_object <- is.list(body) && !is.data.frame(body) && !is.null(names(body))
	frame <- NULL
	if (is_object && !is.null(body[["records"]])) {
		frame <- .dw_uis_frame(body[["records"]])
	} else if (!is_object) {
		frame <- .dw_uis_frame(body)
	} else if (all(vapply(body, function(v) is.null(v) || (is.atomic(v) && length(v) == 1L),
	                      logical(1)))) {
		# An object of scalars is one row (a null is NA); `{}` is one row with
		# no columns, as pandas makes it.
		row <- lapply(body, function(v) if (is.null(v)) NA else v)
		frame <- if (length(row)) {
			as.data.frame(row, stringsAsFactors = FALSE, check.names = FALSE)
		} else {
			structure(list(), names = character(0), row.names = 1L, class = "data.frame")
		}
	}
	if (!is.null(frame)) return(frame)
	stop(sprintf(
		"[cso_toolkit.dw_api/_fetch_uis] UIS endpoint '%s' returned a non-tabular response (top-level type %s).\n  Fix: fetch it with api=\"json_get\" and the full URL (cached as .rds), then build the frame from the parsed body. A different ext= does not help here: this fetcher only returns frames.",
		endpoint, if (is.list(body)) "object" else class(body)[[1]]), call. = FALSE)
}

#' A parsed JSON array as a data frame, as `pandas.DataFrame(list)` makes it
#'
#' Objects are rows; scalars are one column named `"0"`; arrays of arrays are
#' columns `"0"`, `"1"`, ...; an empty array is a 0 x 0 frame. `NULL` when
#' the array is none of these (it is refused by the caller).
#' @keywords internal
#' @noRd
.dw_uis_frame <- function(x) {
	if (is.data.frame(x)) return(x)
	if (is.list(x) && !length(x)) return(data.frame())
	if (is.matrix(x)) {
		out <- as.data.frame(x, stringsAsFactors = FALSE)
		names(out) <- as.character(seq_len(ncol(out)) - 1L)
		return(out)
	}
	if (is.atomic(x)) return(data.frame(`0` = x, check.names = FALSE, stringsAsFactors = FALSE))
	NULL
}

#' SDMX data fetcher (rsdmx)
#'
#' Internal. Generic SDMX data fetch via `rsdmx::readSDMX`. Returns a flat
#' data frame.
#'
#' @param providerId Character. SDMX provider id (e.g. `"UNICEF"`,
#'   `"OECD"`).
#' @param flowRef Character. Dataflow reference.
#' @param key Character. SDMX key (slash-separated dimension values).
#' @param version Character. SDMX version. Default `"1.0"`.
#' @param start,end Character. Optional time bounds.
#' @param ... Passed to `rsdmx::readSDMX`.
#'
#' @return Data frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_sdmx <- function(providerId, flowRef, key,
                            version = "1.0", start = NULL, end = NULL, ...) {
	.require("rsdmx")
	as.data.frame(rsdmx::readSDMX(providerId = providerId, resource = "data",
	                              flowRef = flowRef, version = version,
	                              key = key, start = start, end = end,
	                              verbose = FALSE, ...))
}

#' SDMX codelist fetcher (httr GET + JSON parse)
#'
#' Internal. Fetches an SDMX codelist and reshapes it to a
#' `(code, name, description)` tibble. Replaces the 14 hand-coded GETs in
#' `nt/00_fetch_codebook.R`.
#'
#' @param agency Character. SDMX agency (e.g. `"UNICEF"`).
#' @param codelist Character. Codelist id (e.g. `"CL_RESIDENCE"`).
#' @param version Character. Codelist version. Default `"1.0"`.
#' @param ... Passed to `httr::GET`.
#'
#' @return Tibble with `code`, `name`, `description`.
#'
#' @keywords internal
#' @noRd
.api_fetch_sdmx_codelist <- function(agency, codelist, version = "1.0", ...) {
	.require("httr")
	.require("tibble")
	url <- sprintf(
		"https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/codelist/%s/%s/%s?format=sdmx-json&detail=full&references=none",
		agency, codelist, version
	)
	resp <- .dw_http_call("GET", url, ...)
	body <- httr::content(resp, as = "parsed", type = "application/json")
	codes <- tryCatch(body$data$codelists[[1]]$codes, error = function(e) NULL)
	if (is.null(codes)) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_sdmx_codelist] Unexpected response shape (agency='%s', codelist='%s', version='%s').\n  Fix: verify agency / codelist / version spelling against https://sdmx.data.unicef.org/ -- a 200 OK with no codelists usually means the codelist doesn't exist at that version.",
			agency, codelist, version
		), call. = FALSE)
	}
	tibble::tibble(
		code = vapply(codes, function(x) x$id, character(1)),
		name = vapply(codes, function(x) x$names$en, character(1)),
		description = vapply(codes, function(x) {
			d <- x$description
			if (is.null(d))                              NA_character_
			else if (is.list(d) && !is.null(d$en))       d$en
			else if (is.character(d))                    d[1]
			else                                          NA_character_
		}, character(1))
	)
}

#' World Bank data fetcher (wbstats::wb_data)
#'
#' Internal.
#'
#' @param indicator Character. WDI indicator code(s).
#' @param start_date Numeric. Start year. Default `2000`.
#' @param end_date Numeric. End year. Default current year.
#' @param ... Passed to `wbstats::wb_data`.
#'
#' @return Tibble of WB indicator data.
#'
#' @keywords internal
#' @noRd
.api_fetch_wb <- function(indicator, start_date = 2000,
                          end_date = as.numeric(format(Sys.Date(), "%Y")), ...) {
	.require("wbstats")
	wbstats::wb_data(indicator = indicator,
	                 start_date = start_date, end_date = end_date, ...)
}

#' World Bank indicator catalogue fetcher (wbstats::wb_indicators)
#'
#' Internal.
#'
#' @param ... Passed to `wbstats::wb_indicators`.
#'
#' @return Tibble of indicator metadata.
#'
#' @keywords internal
#' @noRd
.api_fetch_wb_indicators <- function(...) {
	.require("wbstats")
	wbstats::wb_indicators(...)
}

#' ILO SDMX fetcher
#'
#' Internal. Thin wrapper around `rsdmx::readSDMX(providerId = "ILO")`.
#'
#' @param flowRef Character. ILO dataflow reference.
#' @param key Character. SDMX key.
#' @param version Character. Dataflow version. Default `"1.0"`; a version
#'   the caller gives is sent instead.
#' @param start,end Character. Optional time bounds.
#' @param ... Passed to `rsdmx::readSDMX`.
#'
#' @return Data frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_ilo <- function(flowRef, key, version = "1.0", start = NULL, end = NULL, ...) {
	.require("rsdmx")
	as.data.frame(rsdmx::readSDMX(providerId = "ILO", resource = "data",
	                              flowRef = flowRef, version = version,
	                              key = key, start = start, end = end,
	                              verbose = FALSE, ...))
}

#' UNSD SDG API fetcher (httr POST with form-encoded seriesCodes)
#'
#' Internal. Posts an `application/x-www-form-urlencoded` body of
#' `seriesCodes=...` to the UNSD SDG API and parses the CSV response.
#'
#' @param series_codes Character vector. SDG series codes
#'   (e.g. `c("SL_DOM_TSPD", "SG_LGL_GENEQEMP")`).
#' @param endpoint Character. API endpoint. Default
#'   `"https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV"`.
#' @param ... Passed to `httr::POST`.
#'
#' @return Tibble parsed from the CSV response.
#'
#' @keywords internal
#' @noRd
.api_fetch_unsd_sdg <- function(series_codes,
                                endpoint = "https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV",
                                ...) {
	.require("httr")
	.require("readr")
	if (length(series_codes) == 0) {
		stop("[cso_toolkit.dw_api/_fetch_unsd_sdg] `series_codes` is empty.\n  Fix: pass at least one SDG series code, e.g. series_codes = \"SL_DOM_TSPD\".",
		     call. = FALSE)
	}
	body_str <- paste0("seriesCodes=", series_codes, collapse = "&")
	resp <- .dw_http_call(
		"POST", endpoint,
		body = body_str,
		httr::add_headers(`Content-Type`   = "application/x-www-form-urlencoded",
		                  `Accept`         = "application/octet-stream"),
		...
	)
	readr::read_csv(I(.dw_http_text(resp)), show_col_types = FALSE)
}

#' Pinned-commit GitHub raw fetcher
#'
#' Internal. Fetches `https://raw.githubusercontent.com/<owner>/<repo>/<ref>/<path>`
#' and parses based on the file extension (`.csv` -> `read_csv`, `.tsv` ->
#' `read_tsv`, `.json` -> `fromJSON`, otherwise `read_lines`).
#'
#' @param owner_repo Character. `"owner/repo"` slug.
#' @param ref Character. Branch name, tag, or commit sha. Default `"main"`.
#' @param path Character. File path within the repo.
#' @param ... Passed to the underlying reader.
#'
#' @return Tibble / list / character vector depending on file extension.
#'
#' @keywords internal
#' @noRd
.api_fetch_github_raw <- function(owner_repo, ref = "main", path = NULL, ...) {
	if (is.null(path)) {
		stop("[cso_toolkit.dw_api/_fetch_github_raw] `path` is required.\n  Fix: pass path = \"AU.csv\" (or similar) -- the file path within the repo at the pinned ref.",
		     call. = FALSE)
	}
	.require("readr")
	url <- sprintf("https://raw.githubusercontent.com/%s/%s/%s",
	               owner_repo, ref, path)
	ext <- tolower(tools::file_ext(path))
	txt <- .dw_http_text(.dw_http_call("GET", url))
	switch(ext,
		csv  = readr::read_csv(I(txt), show_col_types = FALSE, ...),
		tsv  = readr::read_tsv(I(txt), show_col_types = FALSE, ...),
		json = { .require("jsonlite"); jsonlite::fromJSON(txt, ...) },
		# default: the text, one element per line
		readr::read_lines(I(txt), ...)
	)
}

#' Generic HTTP GET returning text
#'
#' Internal.
#'
#' @param url Character. URL to GET.
#' @param headers Named list. HTTP headers.
#' @param ... Passed to `httr::GET`.
#'
#' @return Character. Response body decoded as UTF-8 text.
#'
#' @keywords internal
#' @noRd
.api_fetch_http <- function(url, headers = list(), ...) {
	.require("httr")
	.dw_http_text(.dw_http_call("GET", url, do.call(httr::add_headers, headers), ...))
}

#' Generic JSON GET returning a parsed object
#'
#' Internal.
#'
#' @param url Character. URL to GET.
#' @param ... Passed to `jsonlite::fromJSON`.
#'
#' @return Parsed JSON (list, data frame, ...).
#'
#' @keywords internal
#' @noRd
.api_fetch_json_get <- function(url, ...) {
	.require("jsonlite")
	if (!grepl("^https?://", url, ignore.case = TRUE)) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_json_get] json_get reads an http(s) URL; got '%s'.\n  Fix: read a local JSON file with jsonlite::fromJSON() (or dw_use() for a cached .rds); json_get, as in Python, only fetches over HTTP.",
			url), call. = FALSE)
	}
	txt <- .dw_http_text(.dw_http_call("GET", url))
	tryCatch(jsonlite::fromJSON(txt, ...), error = function(e) {
		stop(sprintf(
			"[cso_toolkit.dw_api/_fetch_json_get] Could not read JSON from %s.\n  Underlying error: %s\n  Fix: verify the URL and that it returns JSON; some endpoints redirect to HTML when bad parameters are sent.",
			url, conditionMessage(e)
		), call. = FALSE)
	})
}

#' Generic CSV-at-a-URL GET returning a parsed data frame
#'
#' Internal. For flat CSV endpoints that `github_raw` (GitHub-only) and
#' `http` (raw text, no round-trip) do not cover -- SDMX REST-CSV, World
#' Bank Data360 file URLs, ILOSTAT rplumber `format=.csv`. Caches as a
#' parsed frame (`.dw_api_default_ext("csv") == "csv"`).
#'
#' @param url Character. URL returning CSV.
#' @param ... Passed to `readr::read_csv`.
#'
#' @return data.frame.
#'
#' @keywords internal
#' @noRd
.api_fetch_csv <- function(url, ...) {
	.require("readr")
	# An http(s) URL goes through .dw_http_call() for the error envelope; a
	# local path is read directly, as in Python.
	source <- if (grepl("^https?://", url, ignore.case = TRUE)) {
		I(.dw_http_text(.dw_http_call("GET", url)))
	} else url
	as.data.frame(readr::read_csv(source, show_col_types = FALSE, ...))
}

# ============================================================================
# Example usage (in a sector script)
# ============================================================================
#
# # source() is unnecessary; profile auto-loads dw_io.R + dw_api.R.
#
# # UIS entrance ages (replaces fromJSON("...uis...indicator=299905"))
# entrance_age_primary <- dw_api_fetch(
#   api      = "uis",
#   endpoint = "indicators",
#   params   = list(indicator = "299905"),
#   cache_key = "uis_entrance_age_primary"
# )
#
# # SDMX codelist (replaces the 14 hand-coded GETs in nt/00_fetch_codebook.R)
# codebook_residence <- dw_api_fetch(
#   api       = "sdmx_codelist",
#   agency    = "UNICEF",
#   codelist  = "CL_RESIDENCE",
#   version   = "1.0",
#   cache_key = "sdmx_codelist_UNICEF_CL_RESIDENCE_1_0"
# )
#
# # World Bank Learning Poverty (replaces wb_data)
# lp_data <- dw_api_fetch(
#   api        = "wb",
#   indicator  = c("SE.LPV.PRIM","SE.LPV.PRIM.FE","SE.LPV.PRIM.MA"),
#   start_date = 2000,
#   end_date   = 2025,
#   cache_key  = "wb_learning_poverty_primary"
# )
#
# # UNSD SDG API
# sdg_series <- dw_api_fetch(
#   api          = "unsd_sdg",
#   series_codes = c("SG_XPD_PR", "SG_XPD_PR_EDUC"),
#   cache_key    = "unsd_sdg_xpd_pr"
# )
#
# # Pinned-commit GitHub regional metadata
# regions <- dw_api_fetch(
#   api        = "github_raw",
#   owner_repo = "unicef-drp/Country-and-Region-Metadata",
#   ref        = "main",
#   path       = "output/UNICEF_REP_REG_GLOBAL.csv",
#   cache_key  = "github_unicef_regions_global"
# )
#
# # Inventory all cached fetches:
# dw_api_inventory()
# # api  cache_key                                       ext  size   mtime               fetched_at
# # wb   wb_learning_poverty_primary                     csv  142136 2026-05-23 16:42    2026-05-23T16:42:31+0000
# # sdmx_codelist  sdmx_codelist_UNICEF_CL_RESIDENCE_1_0 csv  528    2026-05-23 16:43    2026-05-23T16:43:02+0000
# # ...
#
# # Producer-side refresh (DBM workflow):
# lp_data <- dw_api_fetch(api = "wb", indicator = c(...), refresh = TRUE,
#                        cache_key = "wb_learning_poverty_primary")
