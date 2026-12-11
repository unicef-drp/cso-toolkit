# =============================================================================
# dw_regions -- UNICEF regional-aggregate convenience wrapper
# =============================================================================
#
# Take the country-to-region map of the Country and Region Metadata
# release from [dw_region_map()] (every grouping by default) and use it
# to compute regional aggregates of a country-level dataset via
# [aggregate_data_v2()].
#
# Default workflow:
#   1. Resolve the country -> region map with `dw_region_map()`, which
#      reads the frozen release file at a pinned commit.
#   2. When `weight = "population"` (the default), pull population
#      denominators via `dw_pop()` and merge them into `data`.
#   3. For each region, run `aggregate_data_v2()` with
#      `method = method` and the user-supplied `by` columns.
#   4. Concatenate the original country-level rows with the new
#      regional rows so downstream consumers see a single tibble.
#
# TODO: Python sibling at `python/src/dw_regions.py`, Stata sibling
# at `stata/src/dw_regions.ado`.  R-only since v0.4.0 (issue #18,
# closed, shipped the R version only); the siblings are tracked in
# issue #339.  The source was redesigned in issue #40: the map now
# comes from the pinned release, not from one taxonomy file per call.

#' UNICEF regional aggregates appended to a country-level tibble
#'
#' Convenience wrapper that takes the country-to-region map from
#' [dw_region_map()], computes regional aggregates of `data` via
#' [aggregate_data_v2()], and returns the input tibble with the
#' regional rows appended.
#'
#' The map is the Country and Region Metadata release at a pinned
#' commit, the same for every sector.  By default every grouping of the
#' release is aggregated (UNICEF, UN SDG, World Bank, WHO, UNFPA,
#' African Union, the regional commissions and others), with the three
#' derived regions that [dw_region_map()] documents.  A country counts
#' once in each region it belongs to.  See [dw_region_map()] for where
#' the file is kept and how it is fetched.  The fetch follows the rule
#' of a frozen remote file: reviewer mode alone forbids it, and
#' `dw_apis_allowed` is not consulted (it still is for the population
#' denominators).
#'
#' Every grouping means about 17 regions for each country, so the
#' default takes several times longer than one grouping on a large
#' table.  Pass `taxonomy` when one grouping is all that is needed.
#'
#' When `weight = "population"` (the default), [dw_pop()] is called
#' to fetch World Bank total-population denominators and the result
#' is merged into `data` by `REF_AREA` + `TIME_PERIOD`.  Pass a
#' different string (matching a column already present in `data`) to
#' use a sector-specific weight instead.
#'
#' @param data A country-level tibble that includes at least
#'   `REF_AREA` (ISO3) and the column named in `value`.  May also
#'   include `TIME_PERIOD` and additional grouping columns referenced
#'   by `by`.
#' @param value Character.  Column to aggregate.
#' @param weight Character.  Weight column name.  Default
#'   `"population"` triggers a [dw_pop()] merge; any other string is
#'   treated as an existing column in `data`.
#' @param method Character.  Aggregation method forwarded to
#'   [aggregate_data_v2()].  Default `"weighted_mean"`.
#' @param taxonomy Character vector of grouping codes to aggregate to
#'   (for example `"UNICEF_REP_REG_GLOBAL"`), or `NULL` (default) for
#'   every grouping of the release.  See [dw_region_map()].
#' @param by Character vector.  Grouping columns inside the region
#'   that survive the aggregate (typically `INDICATOR` and
#'   `TIME_PERIOD`).  Default `c("INDICATOR", "TIME_PERIOD")`.
#' @param refresh_metadata Logical.  When `TRUE` and the session is
#'   in producer mode, fetch the region release again and overwrite
#'   the frozen copy.  Default `FALSE` (read the frozen copy).
#' @param ref Character.  Full commit hash of the region release to
#'   read.  `NULL` (default) reads the toolkit's default release.  See
#'   [dw_region_map()].
#'
#' @return A tibble containing the original country-level rows of
#'   `data` plus one row per region per `by` tuple.  Regional rows
#'   carry the region code in `REF_AREA`; coverage metadata columns
#'   from `aggregate_data_v2()` (`Pop_Covered`, `Country_Coverage`,
#'   ...) propagate.
#'
#' @examples
#' \dontrun{
#' # Country-level tibble with INDICATOR + TIME_PERIOD + OBS_VALUE
#' national <- dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")
#'
#' # Add a row for every region of every grouping (population-weighted means)
#' enriched <- dw_regions(national, value = "OBS_VALUE")
#'
#' # The UNICEF reporting regions only
#' unicef <- dw_regions(national, value = "OBS_VALUE",
#'                      taxonomy = "UNICEF_REP_REG_GLOBAL")
#'
#' # Use a sector-specific weight column already in the data
#' alt <- dw_regions(national, value = "OBS_VALUE", weight = "births_under5")
#' }
#' @seealso [dw_region_map()] (the region map); [dw_pop()] (population
#'   denominators); [aggregate_data_v2()] (the underlying aggregator).
#' @family demographics
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_regions <- function(data,
                       value,
                       weight           = "population",
                       method           = "weighted_mean",
                       taxonomy         = NULL,
                       by               = c("INDICATOR", "TIME_PERIOD"),
                       refresh_metadata = FALSE,
                       verbose          = NULL,
                       debug            = NULL,
                       ref              = NULL) {

	.cso_require(c("dplyr"), where = "dw_regions")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (!is.null(taxonomy) &&
	    (!is.character(taxonomy) || length(taxonomy) == 0L || anyNA(taxonomy))) {
		stop("[cso_toolkit.dw_regions] `taxonomy` must be a character vector of grouping codes, or NULL.\n  Fix: pass, for example, taxonomy = \"UNICEF_REP_REG_GLOBAL\", or leave it out for every grouping.",
		     call. = FALSE)
	}
	refresh_metadata <- .dw_region_flag(refresh_metadata, "refresh_metadata", fn = "dw_regions")
	scope <- if (is.null(taxonomy)) "every grouping" else paste(taxonomy, collapse = ", ")
	scope_any <- if (is.null(taxonomy)) "any grouping" else paste("grouping(s)", scope)
	.dw_msg("dw_regions", "aggregating value=", value, " | taxonomy=", scope, " | method=", method, v = v)

	if (!is.data.frame(data)) {
		stop("[cso_toolkit.dw_regions] `data` must be a data frame.\n  Fix: pass the tibble returned by your sector pipeline (e.g. dw_use(...)).",
		     call. = FALSE)
	}
	# Upfront validation: REF_AREA + `value` + every `by` column must be
	# present in `data` before the aggregator runs.  `aggregate_data_v2`
	# is called with `validate = FALSE` below for performance, so missing
	# `by` columns would otherwise surface as a low-level tidyselect
	# error instead of the toolkit envelope -- catch them here.
	required_cols <- unique(c("REF_AREA", value, by))
	missing <- setdiff(required_cols, names(data))
	if (length(missing) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_regions] Missing required column(s): %s\n  Data columns: %s\n  Fix: ensure your tibble has REF_AREA (ISO3), the column named in `value =`, and every column listed in `by =`.",
			paste(missing, collapse = ", "),
			paste(utils::head(names(data), 10), collapse = ", ")
		), call. = FALSE)
	}
	# Guard against the value-arg colliding with one of
	# aggregate_data_v2's hardcoded output column names. Without this
	# check, the collision would surface as an obscure dplyr::if_else()
	# error from inside the aggregator (because aggregate_data_v2 would
	# try to compute a metadata column under the same name as the value
	# column it's also referencing). Fire the envelope here, before the
	# aggregator gets called. (Copilot, PR #77.)
	aggregate_meta_cols <- c(
		"Aggregate", "Pop_Covered", "Country_Coverage", "Total_Countries",
		"Total_Population", "Data_Population", "Number_Affected"
	)
	if (value %in% aggregate_meta_cols) {
		stop(sprintf(
			"[cso_toolkit.dw_regions] `value = \"%s\"` collides with an aggregate_data_v2 metadata column.\n  Reserved names: %s\n  Fix: rename the value column on your input tibble before calling dw_regions(), then pass the new name as `value =`.",
			value,
			paste(aggregate_meta_cols, collapse = ", ")
		), call. = FALSE)
	}

	# --- 1. Region map ------------------------------------------------------
	# The pinned release, the same for every sector (#40, #361).  The
	# caller's verbosity is passed on, so a first fetch and the request to
	# deposit the frozen file are shown.  Only the two columns the join
	# needs are kept.
	region_map <- dw_region_map(
		groupings = taxonomy,
		ref       = ref,
		refresh   = refresh_metadata,
		verbose   = v,
		debug     = d
	)
	# A region code is one set of countries.  The default release has no
	# code in two groupings; another release might.
	n_groupings <- tapply(region_map$GROUPING, region_map$REGION, function(g) length(unique(g)))
	shared <- names(n_groupings)[n_groupings > 1L]
	if (length(shared) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_regions] %d region code(s) belong to more than one grouping of this release: %s\n  One code would then stand for two sets of countries.\n  Fix: pass `taxonomy` with the one grouping to aggregate to.",
			length(shared), paste(utils::head(shared, 10), collapse = ", ")
		), call. = FALSE)
	}
	region_map <- unique(region_map[, c("REF_AREA", "REGION")])

	# --- 2. Weight column ---------------------------------------------------
	working <- data
	if (identical(weight, "population")) {
		# Pull WB total population.  When `data` has TIME_PERIOD, merge by
		# REF_AREA + TIME_PERIOD; otherwise merge on REF_AREA (using the
		# latest year per country from dw_pop()).
		if ("TIME_PERIOD" %in% names(working)) {
			years_needed <- unique(working$TIME_PERIOD)
			pop_exact <- dw_pop(year = years_needed, verbose = FALSE, debug = d)
			# For any (country, year) pair where WB has no published
			# population yet (e.g. very recent sector vintage),
			# paint that country's latest-year value onto each
			# missing year so the merge on (REF_AREA, TIME_PERIOD)
			# actually attaches a denominator.  Country-years still
			# without any WB record at all drop out of the weighted
			# average naturally (NA propagates).
			latest_per_country <- dw_pop(verbose = FALSE, debug = d)
			latest_per_country$TIME_PERIOD <- NULL
			names(latest_per_country)[names(latest_per_country) == "OBS_VALUE"] <- "OBS_VALUE_LATEST"
			missing_keys <- expand.grid(
				REF_AREA    = unique(working$REF_AREA),
				TIME_PERIOD = as.integer(years_needed),
				stringsAsFactors = FALSE
			)
			# Drop pairs we already have an exact match for
			have <- paste(pop_exact$REF_AREA, pop_exact$TIME_PERIOD, sep = "::")
			want <- paste(missing_keys$REF_AREA, missing_keys$TIME_PERIOD, sep = "::")
			missing_keys <- missing_keys[!(want %in% have), , drop = FALSE]
			filled <- merge(missing_keys, latest_per_country,
			                by = "REF_AREA", all.x = TRUE)
			names(filled)[names(filled) == "OBS_VALUE_LATEST"] <- "OBS_VALUE"
			pop <- dplyr::bind_rows(pop_exact, filled)
			# Defensive de-dup; the merge above should already be unique.
			pop <- pop[!duplicated(pop[, c("REF_AREA", "TIME_PERIOD")]), ,
			           drop = FALSE]
			working <- merge(working,
			                 pop[, c("REF_AREA", "TIME_PERIOD", "OBS_VALUE")],
			                 by = c("REF_AREA", "TIME_PERIOD"),
			                 all.x = TRUE, suffixes = c("", ".pop"))
			weight_col <- "OBS_VALUE.pop"
			# When OBS_VALUE was the value column, the merge renamed pop to
			# OBS_VALUE.pop above.  Otherwise it's just OBS_VALUE.
			if (!weight_col %in% names(working)) weight_col <- "OBS_VALUE"
		}
		else {
			pop <- dw_pop(verbose = FALSE, debug = d)
			working <- merge(working, pop[, c("REF_AREA", "OBS_VALUE")],
			                 by = "REF_AREA",
			                 all.x = TRUE, suffixes = c("", ".pop"))
			weight_col <- "OBS_VALUE.pop"
			if (!weight_col %in% names(working)) weight_col <- "OBS_VALUE"
		}
	}
	else {
		if (!weight %in% names(working)) {
			stop(sprintf(
				"[cso_toolkit.dw_regions] Weight column '%s' not in data.\n  Available: %s\n  Fix: pass `weight = \"population\"` to fetch WB SP.POP.TOTL, or name an existing column.",
				weight, paste(utils::head(names(working), 10), collapse = ", ")
			), call. = FALSE)
		}
		weight_col <- weight
	}

	# --- 3. Join data to region map -----------------------------------------
	joined <- merge(working, region_map, by = "REF_AREA", all.x = TRUE)
	# Rows without a region map entry can't be aggregated; warn rather than
	# silently drop them.
	missing_region <- unique(joined$REF_AREA[is.na(joined$REGION)])
	if (length(missing_region) > 0) {
		warning(sprintf(
			"[cso_toolkit.dw_regions] %d country code(s) in no region of %s -- excluded from regional aggregates: %s\n  Fix: if they belong to a region, check the codes (ISO3) or the region map (dw_region_map()); otherwise nothing to do -- they stay in the output as country rows.",
			length(missing_region), scope_any,
			paste(utils::head(missing_region, 10), collapse = ", ")
		), call. = FALSE)
		joined <- joined[!is.na(joined$REGION), , drop = FALSE]
	}

	# --- 4. Aggregate per region --------------------------------------------
	# aggregate_data_v2 takes a single `by` and treats REGION as one of the
	# grouping vars.  We pass `c(by, "REGION")` so each region/by tuple
	# gets its own row.
	regional <- aggregate_data_v2(
		data               = joined,
		value              = value,
		weight             = weight_col,
		by                 = c("REGION", by),
		country_id         = "REF_AREA",
		global             = FALSE,            # the WORLD_UNICEF grouping gives the world row
		method             = method,
		coverage_threshold = NULL,
		validate           = FALSE
	)
	# Rename REGION -> REF_AREA so the output is shape-compatible with
	# country-level rows (a downstream consumer can `bind_rows()` without
	# renaming).
	if ("REGION" %in% names(regional)) {
		names(regional)[names(regional) == "REGION"] <- "REF_AREA"
	}
	# Rename Aggregate -> caller's `value` so regional rows carry the
	# regional value in the same column as the country-level rows. Pre-#27
	# `aggregate_data_v2()` always produces an output column literally
	# named "Aggregate"; without this rename, `bind_rows(data, regional)`
	# below would leave the caller's value column NA for regional rows
	# and stash the regional value in a parallel `Aggregate` column. The
	# upstream guard at the top of dw_regions() already refused the case
	# where `value` matches one of aggregate_data_v2's metadata names,
	# so this rename cannot create a duplicate column.
	if ("Aggregate" %in% names(regional)) {
		names(regional)[names(regional) == "Aggregate"] <- value
	}
	# Drop the merged .pop weight column from the regional rows so the
	# schema matches the input.
	if (weight_col == "OBS_VALUE.pop" && "OBS_VALUE.pop" %in% names(regional)) {
		regional[["OBS_VALUE.pop"]] <- NULL
	}

	# --- 5. Concatenate -----------------------------------------------------
	# bind_rows is forgiving about column mismatches (NA-fills); use it so
	# coverage metadata columns surface in the regional rows but not the
	# country-level rows.
	out <- dplyr::bind_rows(data, regional)
	.dw_msg("dw_regions", "returned ", nrow(out), " rows (", length(unique(out$REF_AREA)), " areas incl. regions)", v = v)
	out
}
