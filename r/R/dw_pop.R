# =============================================================================
# dw_pop -- convenience wrapper for World Bank population indicators
# =============================================================================
#
# Thin wrapper around `dw_api_fetch(api = "wb")` for the World Bank
# total-population indicator (`SP.POP.TOTL`).  Every UNICEF sector needs
# a population denominator for weighted regional aggregates; pulling it
# directly via `dw_api_fetch` requires the caller to remember the
# indicator code, the fetch key, and the column names.  `dw_pop()`
# wraps all three and returns a tidy `(REF_AREA, TIME_PERIOD,
# OBS_VALUE)` tibble.
#
# Mode contract: inherits whatever `dw_api_fetch()` enforces -- producer
# sessions can hit the network (and freeze the result via `dw_save`),
# reviewer sessions read the frozen deposit only (no live fetch).
#
# Python sibling ships at `python/src/dw_pop.py`.
# Stata sibling ships at `stata/src/dw_pop.ado`; it reads the copy
# only (a producer fetches it with R or Python).

#' Latest country-level population numbers
#'
#' Convenience wrapper around [dw_api_fetch()] for the World Bank
#' total-population indicator (`SP.POP.TOTL`).  Returns a tidy tibble
#' suitable for use as a weight column in [dw_aggregate_data_v2()] or for
#' merging directly into a country-level dataset.
#'
#' When `year` is `NULL` (the default), only the latest available year
#' per country is returned.  When a specific year (or vector of years)
#' is supplied, the tibble is filtered to that subset.
#'
#' @param year Numeric or `NULL`.  Year (or years) to keep.  Default
#'   `NULL` returns the latest year per country.
#' @param indicator Character.  World Bank indicator code.  Default
#'   `"SP.POP.TOTL"` (total population).
#' @param countries Character or `NULL`.  ISO3 / M49 country codes to
#'   keep.  Default `NULL` returns every country in the World Bank
#'   response.
#' @param overwrite Logical.  When `TRUE` and the session is in producer
#'   mode, force a live fetch and replace the frozen copy.  Default
#'   `FALSE` (the frozen copy first).
#' @param fetch_key Character.  The file name, without its extension, forwarded to
#'   [dw_api_fetch()].  Default `"wb_population_sp_pop_totl"`.
#' @param refresh,cache_key Renamed `overwrite` and `fetch_key` in v0.21.0;
#'   a call that uses them stops.
#'
#' @return A tibble with columns `REF_AREA`, `TIME_PERIOD`,
#'   `OBS_VALUE`.  Sorted by `REF_AREA`, `TIME_PERIOD` (ascending).
#'
#' @examples
#' # Read the frozen World Bank population; here the copy is written by
#' # hand in a temporary root, and the network is off
#' root <- tempfile("pop_")
#' dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
#' write.csv(data.frame(iso3c = c("BFA", "MLI", "BFA"), date = c(2022, 2022, 2023),
#'                      value = c(22e6, 22e6, 23e6)),
#'           file.path(root, "_apis", "wb", "wb_population_sp_pop_totl.csv"),
#'           row.names = FALSE)
#' teamsRawData <- root; teamsRawDataCanonical <- root; dw_apis_allowed <- FALSE
#'
#' # The latest year per country, then one year and one country
#' dw_pop(verbose = FALSE)
#' dw_pop(year = 2022, countries = "MLI", verbose = FALSE)
#' rm(teamsRawData, teamsRawDataCanonical, dw_apis_allowed)
#'
#' \dontrun{
#' # In a producer session with dw_apis_allowed, a missing copy is fetched
#' pop <- dw_pop()
#' pop_sahel <- dw_pop(countries = c("BFA", "MLI", "NER", "TCD"))
#' }
#' @seealso [dw_aggregate_groupings()] for the standard group-aggregate
#'   workflow that consumes `dw_pop()` output;
#'   [dw_api_fetch()] for the frozen copies underneath.
#' @family demographics
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_pop <- function(year      = NULL,
                   indicator = "SP.POP.TOTL",
                   countries = NULL,
                   overwrite = FALSE,
                   fetch_key = "wb_population_sp_pop_totl",
                   verbose   = NULL,
                   debug     = NULL,
                   refresh, cache_key) {

	.dw_args_renamed("dw_pop", c(refresh = "overwrite", cache_key = "fetch_key"),
	                 c(!missing(refresh), !missing(cache_key)))
	.dw_reviewer_no_overwrite("dw_pop", "a frozen fetch", overwrite)
	.cso_require("dplyr", where = "dw_pop")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	.dw_msg("dw_pop", "population: indicator=", indicator, if (is.null(year)) " (latest/country)" else paste0(" year=", paste(year, collapse = ",")), v = v)

	# Resolve via the frozen API fetches.
	raw <- dw_api_fetch(
		api       = "wb",
		fetch_key = fetch_key,
		overwrite = overwrite,
		indicator = indicator,
		verbose   = v,
		debug     = d
	)

	# The wbstats response shape (post-2021):
	#   columns include `iso3c`, `country`, `date`, `value`,
	#   `unit`, `obs_status`, `indicator_id`.
	# Some older `wbstats` returns `iso2c` only; guard for both.
	col_iso  <- intersect(c("iso3c", "iso2c"), names(raw))[1]
	col_date <- intersect(c("date", "TIME_PERIOD"), names(raw))[1]
	col_val  <- intersect(c("value", "OBS_VALUE", indicator), names(raw))[1]
	if (any(is.na(c(col_iso, col_date, col_val)))) {
		stop(sprintf(
			"[cso_toolkit.dw_pop] Unexpected wbstats response shape: missing one of (iso, date, value) columns.\n  Got columns: %s\n  Fix: re-run with `overwrite = TRUE` to fetch it again, or open the frozen file.",
			paste(names(raw), collapse = ", ")
		), call. = FALSE)
	}

	# A year or value that is not a number becomes NA and its row is
	# dropped below, as in Python; the coercion warning would only repeat
	# that, without the envelope.
	tidy <- dplyr::tibble(
		REF_AREA    = raw[[col_iso]],
		TIME_PERIOD = suppressWarnings(as.integer(raw[[col_date]])),
		OBS_VALUE   = suppressWarnings(as.numeric(raw[[col_val]]))
	)
	# Drop rows missing the key triplet; WB sometimes returns sparse
	# obs (e.g. regional aggregates with NA for some years). A blank
	# country code reads back from the frozen CSV as "", not NA: it is
	# missing too (Python reads it as missing and drops the row).
	tidy$REF_AREA[!is.na(tidy$REF_AREA) & !nzchar(tidy$REF_AREA)] <- NA
	tidy <- tidy[stats::complete.cases(tidy), , drop = FALSE]

	# Country filter
	if (!is.null(countries)) {
		tidy <- tidy[tidy$REF_AREA %in% countries, , drop = FALSE]
	}

	# Year filter (or latest-per-country fallback)
	if (!is.null(year)) {
		tidy <- tidy[tidy$TIME_PERIOD %in% as.integer(year), , drop = FALSE]
	} else {
		# Latest year per country
		tidy <- tidy[order(tidy$REF_AREA, -tidy$TIME_PERIOD), , drop = FALSE]
		tidy <- tidy[!duplicated(tidy$REF_AREA), , drop = FALSE]
	}

	# Stable sort: country, year ascending
	tidy <- tidy[order(tidy$REF_AREA, tidy$TIME_PERIOD), , drop = FALSE]
	rownames(tidy) <- NULL
	.dw_msg("dw_pop", "returned ", nrow(tidy), " rows", v = v)
	tidy
}
