# =============================================================================
# dw_aggregate_groupings -- group aggregates appended to a country table
# =============================================================================
#
# Take the map of groups and member countries from [dw_groupings()] (every
# grouping by default) and use it to compute group aggregates of a
# country-level dataset via [dw_aggregate_data_v2()].  A group is a
# geographic region (a UNICEF or UN SDG region) or a thematic set of
# countries (a World Bank income group, the small island developing
# States), which is why the function says "groupings" and not "regions".
#
# Default workflow:
#   1. Resolve the group -> country map with `dw_groupings()`, which
#      reads the frozen release file at a pinned commit.
#   2. When `weight = "population"` (the default), pull population
#      denominators via `dw_pop()` and merge them into `data`.
#   3. For each group, run `dw_aggregate_data_v2()` with
#      `method = method` and the user-supplied `by` columns.
#   4. Concatenate the original country-level rows with the new
#      group rows so downstream consumers see a single tibble.
#
# `dw_regions()`, the name this function had from v0.4.0 to v0.14.0, was
# removed in v0.20.0: it is kept at the foot of this file as a stub that
# stops with a message naming this function (naming scheme: issue #363).
#
# Python sibling: python/src/dw_groupings.py (dw_aggregate_groupings;
# Python never had dw_regions).  Stata sibling: stata/src/dw_aggregate_groupings.ado
# (weight(population) reads the cached population with Stata's dw_pop).
# Issue #18 shipped the R version, in v0.4.0.  The source was redesigned in issue #40: the map now
# comes from the pinned release, not from one taxonomy file per call.

#' Group aggregates appended to a country-level tibble
#'
#' Takes the map of groups and member countries from [dw_groupings()],
#' computes the aggregate of `data` for each group via
#' [dw_aggregate_data_v2()], and returns the input tibble with the group
#' rows appended.  A group is a geographic region (a UNICEF or UN SDG
#' region) or a thematic set of countries (a World Bank income group,
#' the small island developing States).
#'
#' The map is the Country and Region Metadata release at a pinned
#' commit, the same for every sector.  By default every grouping of the
#' release is aggregated (UNICEF, UN SDG, World Bank, WHO, UNFPA,
#' African Union, the regional commissions and others), with the three
#' derived groups that [dw_groupings()] documents.  A country counts
#' once in each group it belongs to.  See [dw_groupings()] for where
#' the file is kept and how it is fetched.  The fetch follows the rule
#' of a frozen remote file: reviewer mode alone forbids it, and
#' `dw_apis_allowed` is not consulted (it still is for the population
#' denominators).
#'
#' Every grouping means about 17 groups for each country, so the
#' default takes several times longer than one grouping on a large
#' table.  Pass `groupings` when one grouping is all that is needed.
#'
#' When `weight = "population"` (the default), the weights are the total
#' population by the rules of [dw_pop()], merged into `data` by
#' `REF_AREA` + `TIME_PERIOD`.  They are the UN's by default, and
#' `pop_source = "wb"` takes the World Bank's, as up to v0.24.0.  The
#' years after the UN's latest estimate take its medium projection, and
#' the note `POP_OPTIONS` names them.  With `pop_type = "estimate"` they
#' take the country's latest estimate instead, and so does any year
#' without a population of its own.  Pass a different string (matching a
#' column already present in `data`) to use a sector-specific weight
#' instead.
#'
#' `dw_regions()` is the name this function had up to v0.14.0.  It was
#' removed in v0.20.0 and now stops with a message naming this
#' function; pass `groupings` where it took `taxonomy`.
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
#'   [dw_aggregate_data_v2()].  Default `"weighted_mean"`.
#' @param groupings Character vector of grouping codes to aggregate to
#'   (for example `"WB_INCOME"`), or `NULL` (default) for
#'   every grouping of the release.  See [dw_groupings()].
#' @param by Character vector.  Columns of `data` that survive the
#'   aggregate inside each group (typically `INDICATOR` and
#'   `TIME_PERIOD`).  Default `c("INDICATOR", "TIME_PERIOD")`.
#' @param overwrite Logical.  When `TRUE` and the session is
#'   in producer mode, fetch the release file again and overwrite
#'   the frozen copy.  Default `FALSE` (read the frozen copy).
#' @param ref Character.  Full commit hash of the release to read.
#'   `NULL` (default) reads the toolkit's default release.  See
#'   [dw_groupings()].
#' @param pop_source `"un"` (default) or `"wb"`: whose population
#'   `weight = "population"` takes.
#' @param pop_type What the years after the UN's latest estimate take:
#'   `"projection"` (default), the UN's medium projection for that year, or
#'   `"estimate"`, the country's latest estimate.  The World Bank has no
#'   projections, so with `pop_source = "wb"` it is `"estimate"`.
#' @param refresh_metadata Renamed `overwrite` in v0.21.0; a call that uses
#'   it stops.
#'
#' @return A tibble containing the original country-level rows of
#'   `data` plus one row per group per `by` tuple.  Group rows carry
#'   the group code in `REF_AREA`; coverage metadata columns from
#'   `dw_aggregate_data_v2()` (`Pop_Covered`, `Country_Coverage`, ...)
#'   propagate.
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
#' national <- data.frame(REF_AREA = c("BFA", "MLI", "NER"), INDICATOR = "X",
#'                        TIME_PERIOD = 2022, OBS_VALUE = c(10, 20, 30),
#'                        w = c(1, 3, 2))
#' out <- dw_aggregate_groupings(national, value = "OBS_VALUE", weight = "w",
#'                               verbose = FALSE)
#' out[, c("REF_AREA", "OBS_VALUE")]
#' options(old)
#' rm(dw_frozen_root)
#'
#' \dontrun{
#' # With the default release and the UN's population as weights
#' national <- dw_use(name = "dw_ed_edu.csv", sector = "ed", kind = "wrk")
#' enriched <- dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "un")
#' # With the World Bank's population, as up to v0.24.0
#' before <- dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb")
#' income <- dw_aggregate_groupings(national, value = "OBS_VALUE",
#'                                  groupings = "WB_INCOME")
#' }
#' @seealso [dw_groupings()] (the map of groups and countries); [dw_pop()]
#'   (population denominators); [dw_aggregate_data_v2()] (the underlying
#'   aggregator).
#' @family demographics
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @export
dw_aggregate_groupings <- function(data,
                                   value,
                                   weight           = "population",
                                   method           = "weighted_mean",
                                   groupings        = NULL,
                                   by               = c("INDICATOR", "TIME_PERIOD"),
                                   overwrite        = FALSE,
                                   verbose          = NULL,
                                   debug            = NULL,
                                   ref              = NULL,
                                   pop_source       = "un",
                                   pop_type         = "projection",
                                   refresh_metadata) {

	.dw_args_renamed("dw_aggregate_groupings", c(refresh_metadata = "overwrite"), !missing(refresh_metadata))
	.cso_require(c("dplyr"), where = "dw_aggregate_groupings")
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (!is.null(groupings) &&
	    (!is.character(groupings) || length(groupings) == 0L || anyNA(groupings))) {
		stop("[cso_toolkit.dw_aggregate_groupings] `groupings` must be a character vector of grouping codes, or NULL.\n  Fix: pass, for example, groupings = \"WB_INCOME\", or leave it out for every grouping.",
		     call. = FALSE)
	}
	overwrite <- .dw_grouping_flag(overwrite, "overwrite", fn = "dw_aggregate_groupings")
	.dw_reviewer_no_overwrite("dw_aggregate_groupings", "the frozen region release", overwrite)
	scope <- if (is.null(groupings)) "every grouping" else paste(groupings, collapse = ", ")
	scope_any <- if (is.null(groupings)) "any grouping" else paste("grouping(s)", scope)
	.dw_msg("dw_aggregate_groupings", "aggregating value=", value, " | groupings=", scope, " | method=", method, v = v)

	if (!is.data.frame(data)) {
		stop("[cso_toolkit.dw_aggregate_groupings] `data` must be a data frame.\n  Fix: pass the tibble returned by your sector pipeline (e.g. dw_use(...)).",
		     call. = FALSE)
	}
	# Upfront validation: REF_AREA + `value` + every `by` column must be
	# present in `data` before the aggregator runs.  `dw_aggregate_data_v2`
	# is called with `validate = FALSE` below for performance, so missing
	# `by` columns would otherwise surface as a low-level tidyselect
	# error instead of the toolkit envelope -- catch them here.
	required_cols <- unique(c("REF_AREA", value, by))
	missing <- setdiff(required_cols, names(data))
	if (length(missing) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_aggregate_groupings] Missing required column(s): %s\n  Data columns: %s\n  Fix: ensure your tibble has REF_AREA (ISO3), the column named in `value =`, and every column listed in `by =`.",
			paste(missing, collapse = ", "),
			paste(utils::head(names(data), 10), collapse = ", ")
		), call. = FALSE)
	}
	# Guard against the value-arg colliding with one of
	# dw_aggregate_data_v2's hardcoded output column names. Without this
	# check, the collision would surface as an obscure dplyr::if_else()
	# error from inside the aggregator (because dw_aggregate_data_v2 would
	# try to compute a metadata column under the same name as the value
	# column it's also referencing). Fire the envelope here, before the
	# aggregator gets called. (Copilot, PR #77.)
	aggregate_meta_cols <- c(
		"Aggregate", "Pop_Covered", "Country_Coverage", "Total_Countries",
		"Total_Population", "Data_Population", "Number_Affected"
	)
	if (value %in% aggregate_meta_cols) {
		stop(sprintf(
			"[cso_toolkit.dw_aggregate_groupings] `value = \"%s\"` collides with an dw_aggregate_data_v2 metadata column.\n  Reserved names: %s\n  Fix: rename the value column on your input tibble before calling dw_aggregate_groupings(), then pass the new name as `value =`.",
			value,
			paste(aggregate_meta_cols, collapse = ", ")
		), call. = FALSE)
	}

	# --- 1. Map of groups and countries -------------------------------------
	# The pinned release, the same for every sector (#40, #361).  The
	# caller's verbosity is passed on, so a first fetch and the request to
	# deposit the frozen file are shown.  Only the two columns the join
	# needs are kept.
	region_map <- dw_groupings(
		groupings = groupings,
		ref       = ref,
		overwrite = overwrite,
		verbose   = v,
		debug     = d
	)
	# A group code is one set of countries.  The default release has no
	# code in two groupings; another release might.
	n_groupings <- tapply(region_map$GROUPING, region_map$GROUP, function(g) length(unique(g)))
	shared <- names(n_groupings)[n_groupings > 1L]
	if (length(shared) > 0) {
		stop(sprintf(
			"[cso_toolkit.dw_aggregate_groupings] %d group code(s) belong to more than one grouping of this release: %s\n  One code would then stand for two sets of countries.\n  Fix: pass `groupings` with the one grouping to aggregate to.",
			length(shared), paste(utils::head(shared, 10), collapse = ", ")
		), call. = FALSE)
	}
	region_map <- unique(region_map[, c("REF_AREA", "GROUP")])

	# --- 2. Weight column ---------------------------------------------------
	working <- data
	if (identical(weight, "population")) {
		# Total population, by the rules of dw_pop().  When `data` has TIME_PERIOD, merge by
		# REF_AREA + TIME_PERIOD; otherwise merge on REF_AREA (using the
		# latest year per country from dw_pop()).
		if (!is.character(pop_type) || length(pop_type) != 1L || !pop_type %in% c("estimate", "projection")) {
			stop("[cso_toolkit.dw_aggregate_groupings] `pop_type` must be \"projection\" or \"estimate\".\n  Fix: pass pop_type = \"estimate\" to give the years after the last estimate each country's latest estimate.", call. = FALSE)
		}
		unset <- c(missing(pop_source), missing(pop_type))
		# The World Bank source has no projections.
		if (unset[2] && identical(pop_source, "wb")) pop_type <- "estimate"
		pop_of <- function(year = NULL, type = "estimate") {
			.dw_pop_get("dw_aggregate_groupings", pop_source, year, type = type, strict = FALSE, d = d)
		}
		late <- ahead <- NULL
		if ("TIME_PERIOD" %in% names(working)) {
			years_needed <- unique(working$TIME_PERIOD)
			pop_exact <- pop_of(suppressWarnings(as.integer(years_needed)),
			                    if (pop_type == "projection") c("estimate", "projection") else "estimate")
			# For any (country, year) pair without a published
			# population (e.g. very recent sector vintage),
			# paint that country's latest-year value onto each
			# missing year so the merge on (REF_AREA, TIME_PERIOD)
			# actually attaches a denominator.  Country-years still
			# without any record at all drop out of the weighted
			# average naturally (NA propagates).
			latest_per_country <- pop_of()
			late <- setdiff(as.integer(years_needed), pop_exact$TIME_PERIOD)
			ahead <- sort(unique(pop_exact$TIME_PERIOD[pop_exact$TYPE == "projection"]))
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
			pop <- pop_of()
			working <- merge(working, pop[, c("REF_AREA", "OBS_VALUE")],
			                 by = "REF_AREA",
			                 all.x = TRUE, suffixes = c("", ".pop"))
			weight_col <- "OBS_VALUE.pop"
			if (!weight_col %in% names(working)) weight_col <- "OBS_VALUE"
		}
	}
	if (identical(weight, "population")) {
		.dw_warn("POP_OPTIONS", "dw_aggregate_groupings",
		         paste0("weight=population; pop_source=", pop_source, if (unset[1]) " (default)",
		                "; pop_type=", pop_type, if (unset[2]) " (default)",
		                if (pop_type == "projection") paste0("; scenario=medium (default); projected years: ", if (length(ahead)) paste(ahead, collapse = ",") else "none"),
		                if (length(late)) paste0("; for ", paste(sort(late), collapse = ","), " each country has its latest population"), "."),
		         "The averages depend on these weights.",
		         "Nothing to fix. Name an option in the call to choose another value.")
		if (unset[1]) .dw_pop_unnamed("dw_aggregate_groupings", "pop_source")
	}
	else {
		if (!weight %in% names(working)) {
			stop(sprintf(
				"[cso_toolkit.dw_aggregate_groupings] Weight column '%s' not in data.\n  Available: %s\n  Fix: pass `weight = \"population\"` for the population of each country, or name an existing column.",
				weight, paste(utils::head(names(working), 10), collapse = ", ")
			), call. = FALSE)
		}
		weight_col <- weight
	}

	# --- 3. Join data to the map --------------------------------------------
	joined <- merge(working, region_map, by = "REF_AREA", all.x = TRUE)
	# Rows without a region map entry can't be aggregated; warn rather than
	# silently drop them.
	missing_region <- unique(joined$REF_AREA[is.na(joined$GROUP)])
	if (length(missing_region) > 0) {
		.dw_warn("GROUP_COUNTRY_OUTSIDE", "dw_aggregate_groupings",
			sprintf("%d country code(s) in no group of %s -- excluded from the group aggregates: %s",
			        length(missing_region), scope_any, paste(utils::head(missing_region, 10), collapse = ", ")),
			why = "the map of groups has no row for them, so no group can count them.",
			fix = "if they belong to a group, check the codes (ISO3) or the map (dw_groupings()); otherwise nothing to do -- they stay in the output as country rows.")
		joined <- joined[!is.na(joined$GROUP), , drop = FALSE]
	}

	# --- 4. Aggregate per group ---------------------------------------------
	# dw_aggregate_data_v2 takes a single `by` and treats GROUP as one of the
	# grouping vars.  We pass `c(by, "GROUP")` so each region/by tuple
	# gets its own row.
	regional <- dw_aggregate_data_v2(
		data               = joined,
		value              = value,
		weight             = weight_col,
		by                 = c("GROUP", by),
		country_id         = "REF_AREA",
		global             = FALSE,            # the WORLD_UNICEF grouping gives the world row
		method             = method,
		coverage_threshold = NULL,
		validate           = FALSE
	)
	# Rename GROUP -> REF_AREA so the output is shape-compatible with
	# country-level rows (a downstream consumer can `bind_rows()` without
	# renaming).
	if ("GROUP" %in% names(regional)) {
		names(regional)[names(regional) == "GROUP"] <- "REF_AREA"
	}
	# Rename Aggregate -> caller's `value` so regional rows carry the
	# regional value in the same column as the country-level rows. Pre-#27
	# `dw_aggregate_data_v2()` always produces an output column literally
	# named "Aggregate"; without this rename, `bind_rows(data, regional)`
	# below would leave the caller's value column NA for regional rows
	# and stash the regional value in a parallel `Aggregate` column. The
	# upstream guard at the top of dw_aggregate_groupings() already refused the case
	# where `value` matches one of dw_aggregate_data_v2's metadata names,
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
	.dw_msg("dw_aggregate_groupings", "returned ", nrow(out), " rows (", length(unique(out$REF_AREA)), " areas incl. groups)", v = v)
	out
}

# The helper the old-name stubs call is defined in dw_io.R. Every file with
# a stub carries this same guarded copy, so a stub also stops with its
# message when the file is sourced on its own, without dw_io.R; when
# dw_io.R or another such file was loaded first, these lines change
# nothing. A test checks that the copies match dw_io.R.
if (!exists(".dw_defunct", mode = "function", inherits = FALSE)) {
	.dw_defunct <- function(old, new, fix = NULL, since = "v0.20.0", same = TRUE) {
		if (is.null(fix)) fix <- sprintf("rename the call to %s().", new)
		stop(structure(class = c("defunctError", "error", "condition"), list(
			message = sprintf("[cso_toolkit.%s] %s() was removed in %s; use %s()%s.
  Fix: %s",
			                  old, old, since, new, if (same) ", the same function under its new name" else "", fix),
			call = NULL)))
	}
}

#' @rdname csotoolkit-defunct
#' @usage NULL
#' @export
dw_regions <- function(...) .dw_defunct("dw_regions", "dw_aggregate_groupings",
                                        fix = "call dw_aggregate_groupings() and pass `groupings` where you passed `taxonomy`.")
