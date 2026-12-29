# =============================================================================
# Aggregate Data Function v2.0 - PROPOSED IMPROVEMENTS
# =============================================================================
#
# This file contains the proposed improved version of dw_aggregate_data()
# designed to be relevant for ALL sectors in DW-Production.
#
# Author: D&A Team
# Date: December 2025
# Status: STABLE
# =============================================================================

# NOTE: `.cso_require()` lives in zzz.R as a single shared helper.
# Dependency checks happen INSIDE the public function bodies (see
# dw_aggregate_data_v2() below), not at file source-time, so vendoring
# this file into a consumer's 00_functions/ without dplyr installed
# only fails on first call -- not at source().
#
# v0.4.4 (#36): we also define a local fallback for `.cso_require()`
# so this file is safe to source STANDALONE (without `zzz.R` having
# been sourced first). Without the fallback, calling
# `dw_aggregate_data_v2(...)` after a bare `source("aggregate_data_v2.R")`
# errored with "could not find function .cso_require". The check is
# `exists(..., inherits = TRUE)`, so when `zzz.R` has already been
# sourced into `.GlobalEnv` the shared helper wins and nothing is
# redefined.
if (!exists(".cso_require", mode = "function", inherits = TRUE)) {
	.cso_require <- function(pkgs, where = "<unknown>") {
		for (p in pkgs) {
			if (!requireNamespace(p, quietly = TRUE)) {
				stop(sprintf(
					"[cso_toolkit.%s] Requires the '%s' package but it is not installed.\n  Fix: install.packages('%s')",
					where, p, p
				), call. = FALSE)
			}
		}
		invisible(TRUE)  # mirror the zzz.R return contract
	}
}

# v0.4.5 (#46): the file uses the magrittr pipe (`%>%`) on dplyr verbs
# below. In the installed-package context, `NAMESPACE` carries
# `importFrom(magrittr, "%>%")` so the pipe is bound inside the
# package. In STANDALONE-SOURCE mode (no NAMESPACE), `requireNamespace()`
# called by `.cso_require()` loads but does NOT attach exports — so
# `%>%` would still be unbound and `source("aggregate_data_v2.R")`
# would error at the first pipe call.
#
# Bind `%>%` locally when it isn't already in scope. The
# `exists(..., inherits = TRUE)` check makes this a no-op when the
# installed package already provides the pipe via its NAMESPACE
# importFrom.
if (!exists("%>%", mode = "function", inherits = TRUE)) {
	.cso_require("magrittr", where = "dw_aggregate_data_v2")
	`%>%` <- magrittr::`%>%`
}

# Weighted mean over the rows where both the value and the weight are
# known, as Python's _weighted_mean does: stats::weighted.mean(na.rm = TRUE)
# drops an NA value but gives NA for an NA weight. NA when nothing is left
# or the weights sum to 0. Guarded so each file still sources standalone.
if (!exists(".cso_wmean", mode = "function", inherits = TRUE)) {
	.cso_wmean <- function(v, w) {
		v <- suppressWarnings(as.numeric(v)); w <- suppressWarnings(as.numeric(w))
		keep <- !is.na(v) & !is.na(w)
		if (!any(keep) || sum(w[keep]) == 0) return(NA_real_)
		sum(v[keep] * w[keep]) / sum(w[keep])
	}
}

#' Aggregate Data v2.0 - Enhanced for Cross-Sector Use
#'
#' This function aggregates data by specified grouping variables with support for
#' multiple aggregation methods, coverage thresholds, and automatic metadata generation.
#'
#' @param data A data frame containing the data to be aggregated.
#' @param value Character. Column name containing values to aggregate.
#' @param weight Character. Column name containing population weights.
#' @param by Character vector. Column names to group by for aggregation.
#' @param country_id Character. Column name identifying countries (for country coverage). Default "REF_AREA".
#' @param global Logical. Include global aggregation? Default TRUE.
#' @param method Character. Aggregation method: "weighted_mean", "mean", "sum", "proportion", "total". Default "weighted_mean". Note: "sum" returns a population-weighted rate (sum(value)/sum(weight)*100); "total" returns an additive count/stock total (sum(value)) for person-count indicators (e.g. refugees, displaced persons, births) where the regional value is the sum of the country values.
#' @param coverage_threshold Numeric. Minimum population coverage (0-1) to report aggregate. Default NULL (no threshold).
#' @param pop.coverage Logical. Return population coverage? Default TRUE.
#' @param country.coverage Logical. Return country count? Default TRUE.
#' @param total.population Logical. Return total population in group? Default FALSE.
#' @param number.affected Logical. Return number affected (for proportion method)? Default FALSE.
#' @param global_label Character. Label for global aggregate row. Default "WORLD".
#' @param validate Logical. Perform input validation? Default TRUE.
#'
#' @return A data frame with aggregated data including requested metadata columns.
#' @seealso [dw_aggregate_data()] for the v1 signature kept for back-compat;
#'   [dw_generate_agg_footnote()] for the standard footnote string;
#'   [dw_apply_time_window()] to filter to the latest observation in a window.
#' @family aggregate
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail.
#'   `NULL` (default) inherits `getOption("dw.debug", FALSE)`; implies
#'   `verbose`. See [dw_verbosity()].
#' @examples
#' df <- data.frame(REF_AREA = c("AAA", "BBB", "CCC", "DDD"),
#'                  region   = c("North", "North", "South", "South"),
#'                  value    = c(10, 20, 30, 40),
#'                  pop      = c(1, 3, 2, 2))
#'
#' # Population-weighted mean per region, plus a WORLD row
#' dw_aggregate_data_v2(df, value = "value", weight = "pop", by = "region")
#'
#' # Plain totals per region, without the WORLD row
#' dw_aggregate_data_v2(df, value = "value", weight = "pop", by = "region",
#'                   method = "total", global = FALSE)
#' @export
dw_aggregate_data_v2 <- function(data,
                              value, 
                              weight, 
                              by, 
                              country_id = "REF_AREA",
                              global = TRUE, 
                              method = c("weighted_mean", "mean", "sum", "proportion", "total"),
                              coverage_threshold = NULL,
                              pop.coverage = TRUE, 
                              country.coverage = TRUE,
                              total.population = FALSE,
                              number.affected = FALSE,
                              global_label = "WORLD",
                              validate = TRUE,
                              verbose = NULL,
                              debug = NULL) {

  .cso_require(c("dplyr", "tidyr", "rlang"), where = "dw_aggregate_data_v2")

  if (validate) {
    required_cols <- unique(c(value, weight, by))
    missing_cols <- setdiff(required_cols, names(data))
    if (length(missing_cols) > 0) {
      present <- paste(utils::head(names(data), 10), collapse = ", ")
      if (length(names(data)) > 10) present <- paste0(present, "...")
      stop(sprintf(
        "[cso_toolkit.dw_aggregate_data_v2] Missing required column(s): %s\n  Data columns: %s\n  Fix: check column spelling / casing for `value =`, `weight =`, and each entry of `by =`.",
        paste(missing_cols, collapse = ", "), present
      ), call. = FALSE)
    }
    if (country.coverage && !country_id %in% names(data)) {
      .dw_warn("AGGREGATE_NO_COUNTRY_COLUMN", "dw_aggregate_data_v2",
        sprintf("`country_id` column '%s' not found. Country coverage will use row count instead, which may overcount when a country has multiple rows.",
                country_id),
        why = "the countries behind each aggregate are counted from this column.",
        fix = "name the column that holds the country codes in `country_id`, or pass country.coverage = FALSE.")
    }
    if (!is.null(coverage_threshold)) {
      if (coverage_threshold < 0 || coverage_threshold > 1) {
        stop(sprintf(
          "[cso_toolkit.dw_aggregate_data_v2] `coverage_threshold` must be between 0 and 1; got %s.\n  Fix: pass a fraction in [0, 1]; common UNICEF default is 0.5 (50%% population coverage required).",
          format(coverage_threshold)
        ), call. = FALSE)
      }
    }
  }

  # match.arg()'s own error has no envelope; give Python's.
  method <- tryCatch(match.arg(method), error = function(e) stop(sprintf(
    "[cso_toolkit.dw_aggregate_data_v2] `method` must be one of ('weighted_mean', 'mean', 'sum', 'proportion', 'total'); got '%s'.\n  Fix: pick the aggregation method that matches the indicator semantics -- weighted_mean for rates, total for additive counts (sum returns a population-weighted rate), proportion for indicators expressed as percentages.",
    paste(method, collapse = "', '")
  ), call. = FALSE))

  vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
  .dw_msg("dw_aggregate_data_v2", "aggregating '", value, "' by [", paste(by, collapse = ", "), "] (method=", method, ")", v = v)
  .dw_dbg("dw_aggregate_data_v2", "input ", nrow(data), " x ", ncol(data), " | weight=", weight, " | country_id=", country_id, " | global=", global, " | coverage_threshold=", if (is.null(coverage_threshold)) "NULL" else format(coverage_threshold), d = d)

  value_sym   <- rlang::sym(value)
  weight_sym  <- rlang::sym(weight)
  by_syms     <- rlang::syms(by)

  # Row-level helpers. They do not depend on the group, so they are made once.
  data_prep <- data %>%
    tidyr::drop_na(all_of(by)) %>%
    dplyr::ungroup() %>%
    dplyr::as_tibble() %>%
    dplyr::mutate(
      .weight_non_na = dplyr::if_else(!is.na(!!value_sym), !!weight_sym, 0),
      .num_affected = dplyr::if_else(!is.na(!!value_sym), (as.numeric(!!value_sym) / 100) * !!weight_sym, NA_real_)
    )

  # The groups. Each statistic is then one base-R call per group over the
  # split column: the same sum(), mean() and weighted mean as before, in the
  # same row order, so the results are unchanged; only the selected method and
  # the requested columns are computed, and the country counts are vectorised.
  # A grouped dplyr::summarise() evaluated every method for every group, which
  # is slow when there are many groups.
  grouped  <- dplyr::group_by(data_prep, dplyr::across(dplyr::all_of(by)))
  keys     <- dplyr::group_keys(grouped)
  gid      <- dplyr::group_indices(grouped)
  n_groups <- nrow(keys)
  group_f  <- structure(gid, levels = as.character(seq_len(n_groups)), class = "factor")
  by_group <- function(x, fun) {
    vapply(split(x, group_f), fun, numeric(1), na.rm = TRUE, USE.NAMES = FALSE)
  }
  value_raw  <- data_prep[[value]]
  weight_raw <- data_prep[[weight]]
  sum_value  <- function() by_group(as.numeric(value_raw), sum)
  sum_weight <- by_group(as.numeric(weight_raw), sum)
  need_non_na <- method == "proportion" || pop.coverage || total.population || !is.null(coverage_threshold)
  sum_weight_non_na <- if (need_non_na) by_group(data_prep$.weight_non_na, sum) else NULL

  aggregated_data <- keys
  aggregated_data$Aggregate <- switch(
    method,
    mean = by_group(as.numeric(value_raw), mean),
    weighted_mean = vapply(split(seq_along(gid), group_f),
                           function(i) .cso_wmean(value_raw[i], weight_raw[i]),
                           numeric(1), USE.NAMES = FALSE),
    sum = (sum_value() / sum_weight) * 100,
    total = sum_value(),
    proportion = dplyr::if_else(sum_weight_non_na > 0,
                                (by_group(data_prep$.num_affected, sum) / sum_weight_non_na) * 100,
                                NA_real_)
  )
  if (pop.coverage || !is.null(coverage_threshold)) {
    aggregated_data$Pop_Covered <- dplyr::if_else(sum_weight > 0, sum_weight_non_na / sum_weight, 0)
  }
  if (country.coverage) {
    # As in a grouped summarise, a `country_id` that is one of the `by`
    # columns does not count as a country column: rows are counted instead.
    if (country_id %in% setdiff(names(data_prep), by)) {
      ids <- data_prep[[country_id]]
      distinct_by_group <- function(codes, keep) {
        keep <- keep & !is.na(codes)
        pair <- (as.numeric(gid[keep]) - 1) * (max(c(codes, 0L), na.rm = TRUE) + 1) + codes[keep]
        tabulate(gid[keep][!duplicated(pair)], nbins = n_groups)
      }
      ids_chr <- as.character(ids)
      aggregated_data$Country_Coverage <- distinct_by_group(match(ids_chr, unique(ids_chr[!is.na(ids_chr)])),
                                                            !is.na(value_raw))
      aggregated_data$Total_Countries  <- distinct_by_group(match(ids, unique(ids[!is.na(ids)])),
                                                            rep(TRUE, length(gid)))
    } else {
      aggregated_data$Country_Coverage <- tabulate(gid, nbins = n_groups)
      aggregated_data$Total_Countries  <- aggregated_data$Country_Coverage
    }
  }
  if (total.population) {
    aggregated_data$Total_Population <- sum_weight
    aggregated_data$Data_Population  <- sum_weight_non_na
  }
  if (number.affected && method == "proportion") {
    aggregated_data$Number_Affected <- by_group(data_prep$.num_affected, sum)
  }

  if (!is.null(coverage_threshold)) {
    aggregated_data <- aggregated_data %>%
      dplyr::mutate(
        Aggregate = dplyr::if_else(Pop_Covered >= coverage_threshold, Aggregate, NA_real_)
      )
  }

  if (global) {
    global_aggregate <- data_prep %>%
      dplyr::summarise(
        Aggregate = dplyr::case_when(
          method == "mean" ~ mean(as.numeric(!!value_sym), na.rm = TRUE),
          method == "weighted_mean" ~ .cso_wmean(!!value_sym, !!weight_sym),
          method == "sum" ~ (sum(as.numeric(!!value_sym), na.rm = TRUE) / sum(as.numeric(!!weight_sym), na.rm = TRUE)) * 100,
          method == "total" ~ sum(as.numeric(!!value_sym), na.rm = TRUE),
          method == "proportion" ~ {
            datapop <- sum(.weight_non_na, na.rm = TRUE)
            popaffected <- sum(.num_affected, na.rm = TRUE)
            dplyr::if_else(datapop > 0, (popaffected / datapop) * 100, NA_real_)
          }
        ),
        Pop_Covered = if (sum(as.numeric(!!weight_sym), na.rm = TRUE) > 0) sum(.weight_non_na, na.rm = TRUE) / sum(as.numeric(!!weight_sym), na.rm = TRUE) else 0,
        Country_Coverage = if (country_id %in% names(dplyr::pick(dplyr::everything()))) dplyr::n_distinct(dplyr::if_else(!is.na(!!value_sym), as.character(!!rlang::sym(country_id)), NA_character_), na.rm = TRUE) else dplyr::n(),
        Total_Countries = if (country_id %in% names(dplyr::pick(dplyr::everything()))) dplyr::n_distinct(!!rlang::sym(country_id), na.rm = TRUE) else dplyr::n(),
        Total_Population = sum(as.numeric(!!weight_sym), na.rm = TRUE),
        Data_Population = sum(.weight_non_na, na.rm = TRUE),
        Number_Affected = sum(.num_affected, na.rm = TRUE)
      )

    if (!is.null(coverage_threshold)) {
      global_aggregate <- global_aggregate %>%
        dplyr::mutate(
          Aggregate = dplyr::if_else(Pop_Covered >= coverage_threshold, Aggregate, NA_real_)
        )
    }

    for (by_var in by) {
      global_aggregate[[by_var]] <- global_label
      aggregated_data[[by_var]] <- as.character(aggregated_data[[by_var]])
    }

    aggregated_data <- dplyr::bind_rows(aggregated_data, global_aggregate)
  }

  output_cols <- c(by, "Aggregate")
  if (pop.coverage) output_cols <- c(output_cols, "Pop_Covered")
  if (country.coverage) output_cols <- c(output_cols, "Country_Coverage", "Total_Countries")
  if (total.population) output_cols <- c(output_cols, "Total_Population", "Data_Population")
  if (number.affected && method == "proportion") output_cols <- c(output_cols, "Number_Affected")

  result <- aggregated_data %>% dplyr::select(dplyr::all_of(output_cols))
  .dw_dbg("dw_aggregate_data_v2", "output cols: ", paste(output_cols, collapse = ", "), d = d)
  .dw_msg("dw_aggregate_data_v2", "produced ", nrow(result), " x ", ncol(result), " aggregate row(s)", v = v)
  result
}

#' Generate standardized footnotes for aggregated estimates
#'
#' Builds the canonical footnote string used under aggregated tables
#' and charts: `"N/M countries (P % population coverage)"` with an
#' optional `"Based on latest estimates from YYYY to YYYY."` prefix and
#' optional exemption / exclusion suffixes.
#'
#' @param country_coverage Integer. Number of countries contributing
#'   non-missing observations.
#' @param total_countries Integer. Denominator for the country-coverage
#'   fraction.
#' @param pop_coverage Numeric in [0, 1]. Fraction of total population
#'   represented by the contributing countries; rendered as an integer
#'   percent.
#' @param start_year,end_year Optional integers. Inclusive bounds of the
#'   year window from which the latest estimate per country was drawn.
#' @param exemptions Optional character vector of country codes that
#'   were retained outside the window (e.g. fragile-state exceptions);
#'   appended as `"Exemptions: ..."`.
#' @param exclusions Optional character vector of country codes that
#'   were dropped before aggregation; appended as `"Exclusions: ..."`.
#'
#' @return Character. A single-line footnote.
#'
#' @seealso [dw_aggregate_data_v2()] (typically the producer of the
#'   coverage numbers fed into this footnote).
#' @family aggregate
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail.
#'   `NULL` (default) inherits `getOption("dw.debug", FALSE)`; implies
#'   `verbose`. See [dw_verbosity()].
#' @examples
#' dw_generate_agg_footnote(country_coverage = 42, total_countries = 54,
#'                       pop_coverage = 0.87,
#'                       start_year = 2018, end_year = 2023)
#'
#' # Name the countries kept outside the window, and those dropped
#' dw_generate_agg_footnote(42, 54, 0.87, 2018, 2023,
#'                       exemptions = "AAA", exclusions = c("BBB", "CCC"))
#' @export
dw_generate_agg_footnote <- function(country_coverage,
                                  total_countries,
                                  pop_coverage,
                                  start_year = NULL,
                                  end_year = NULL,
                                  exemptions = NULL,
                                  exclusions = NULL,
                                  verbose = NULL,
                                  debug = NULL) {
  vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
  .dw_msg("dw_generate_agg_footnote", "building footnote for ", country_coverage, "/", total_countries, " countries", v = v)
  .dw_dbg("dw_generate_agg_footnote", "pop_coverage=", round(pop_coverage * 100), "% | years=", if (is.null(start_year)) "NA" else start_year, "-", if (is.null(end_year)) "NA" else end_year, " | exemptions=", length(exemptions), " | exclusions=", length(exclusions), d = d)
  footnote <- paste0(
    country_coverage, "/", total_countries, " countries (",
    round(pop_coverage * 100), " % population coverage)"
  )
  if (!is.null(start_year) && !is.null(end_year)) {
    footnote <- paste0(
      "Based on latest estimates from ", start_year, " to ", end_year, ". ",
      footnote
    )
  }
  if (!is.null(exemptions) && length(exemptions) > 0) {
    footnote <- paste0(footnote, ". Exemptions: ", paste(exemptions, collapse = ", "))
  }
  if (!is.null(exclusions) && length(exclusions) > 0) {
    footnote <- paste0(footnote, ". Exclusions: ", paste(exclusions, collapse = ", "))
  }
  .dw_msg("dw_generate_agg_footnote", "footnote: ", footnote, v = v)
  footnote
}

#' Filter data to latest observation within a time window, with exemptions
#'
#' Within each country, keeps the row with the latest `time_col` value
#' provided that latest year falls within `[start_year, end_year]`.
#' Countries in `exemptions` keep their latest value regardless of the
#' window; countries in `exclusions` are dropped before ranking.
#'
#' With `by`, the latest row is chosen within each country and each
#' combination of the `by` columns, so a table that holds several series
#' per country (indicators, or breakdowns such as sex) keeps one row per
#' series. Exemptions and exclusions still apply by country.
#'
#' One row is kept per group, so the function warns when that is likely to
#' drop rows of another series: when a group holds more than one value of
#' an `INDICATOR` column that is not in `by`, or when a kept group has more
#' than one row in its latest year (the first, in data order, is kept).
#' The fix is to name the columns that tell the series apart in `by`.
#'
#' @param data Data frame.
#' @param country_col Character. Column identifying country.
#'   Defaults to `"REF_AREA"`.
#' @param time_col Character. Column holding year values.  Defaults to
#'   `"TIME_PERIOD"`.
#' @param start_year,end_year Integer. Inclusive window bounds.
#' @param exemptions Optional character vector of country codes whose
#'   latest observation is kept even when outside the window.
#' @param exclusions Optional character vector of country codes to drop
#'   before ranking.
#' @param by Optional character vector of columns that, with
#'   `country_col`, identify a series, for example
#'   `c("INDICATOR", "SEX")`. `NULL` (default) keeps one row per country.
#'   `by` cannot name `time_col`.
#'
#' @return A data frame with one row per country, or per country and `by`
#'   group (none for a group that failed both window and exemption tests).
#'
#' @seealso [dw_aggregate_data_v2()] (typical downstream consumer of the
#'   windowed slice).
#' @family aggregate
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail.
#'   `NULL` (default) inherits `getOption("dw.debug", FALSE)`; implies
#'   `verbose`. See [dw_verbosity()].
#' @examples
#' df <- data.frame(REF_AREA    = c("AAA", "AAA", "BBB", "CCC"),
#'                  TIME_PERIOD = c(2015, 2021, 2012, 2020),
#'                  OBS_VALUE   = c(1, 2, 3, 4))
#'
#' # Latest observation per country, if it falls in 2018-2023: BBB drops out
#' dw_apply_time_window(df, start_year = 2018, end_year = 2023)
#'
#' # Keep BBB's latest value although it is older; drop CCC altogether
#' dw_apply_time_window(df, start_year = 2018, end_year = 2023,
#'                   exemptions = "BBB", exclusions = "CCC")
#'
#' # Two indicators: the latest year of each, not of the country
#' two <- data.frame(REF_AREA    = "AAA",
#'                   INDICATOR   = c("X", "X", "Y", "Y"),
#'                   TIME_PERIOD = c(2018, 2021, 2019, 2020),
#'                   OBS_VALUE   = c(1, 2, 3, 4))
#' dw_apply_time_window(two, start_year = 2015, end_year = 2023,
#'                   by = "INDICATOR")
#' @export
dw_apply_time_window <- function(data,
                              country_col = "REF_AREA",
                              time_col = "TIME_PERIOD",
                              start_year,
                              end_year,
                              exemptions = NULL,
                              exclusions = NULL,
                              by = NULL,
                              verbose = NULL,
                              debug = NULL) {
  .cso_require(c("dplyr", "rlang"), where = "dw_apply_time_window")
  by <- setdiff(unique(as.character(unlist(by))), country_col)
  for (arg in c("country_col", "time_col", "by")) {
    cols <- switch(arg, country_col = country_col, time_col = time_col, by = by)
    miss <- setdiff(cols, names(data))
    if (length(miss) > 0) {
      stop(sprintf(paste0(
        "[cso_toolkit.dw_apply_time_window] Column(s) %s (passed as `%s`) not found in data.\n",
        "  Data columns: %s\n",
        "  Fix: check the spelling and case of the column, or pass its name in `%s`."),
        paste0("'", miss, "'", collapse = ", "), arg, paste(names(data), collapse = " "), arg),
        call. = FALSE)
    }
  }
  if (time_col %in% by) {
    stop(sprintf(paste0(
      "[cso_toolkit.dw_apply_time_window] `by` names the time column '%s': the latest row is ",
      "chosen across years, so the years cannot also be groups.\n",
      "  Fix: leave '%s' out of `by`."), time_col, time_col), call. = FALSE)
  }
  keys <- c(country_col, by)
  country_sym <- rlang::sym(country_col)
  time_sym <- rlang::sym(time_col)
  # The INDICATOR column, when there is one and `by` does not hold it: a
  # group with more than one of its values loses all but one series.
  has_ind <- "INDICATOR" %in% names(data) && !("INDICATOR" %in% keys)
  ind_sym <- rlang::sym(if (has_ind) "INDICATOR" else country_col)
  vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
  .dw_msg("dw_apply_time_window", "selecting latest obs per '", paste(keys, collapse = "' x '"), "' within [", start_year, ", ", end_year, "]", v = v)
  .dw_dbg("dw_apply_time_window", "input ", nrow(data), " rows | time_col=", time_col, " | exemptions=", length(exemptions), " | exclusions=", length(exclusions), d = d)
  ranked <- data %>%
    dplyr::filter(!(!!country_sym %in% exclusions)) %>%
    dplyr::group_by(!!!rlang::syms(keys)) %>%
    dplyr::mutate(
      .dw_t = as.numeric(!!time_sym),
      .year_rank = rank(-.dw_t, ties.method = "first"),
      .in_window = floor(.dw_t) >= start_year & floor(.dw_t) <= end_year,
      .is_exempt = !!country_sym %in% exemptions,
      .eligible = (.year_rank == 1 & .in_window) | (.year_rank == 1 & .is_exempt),
      # The rows that share the kept row's year (a missing year matches a
      # missing year): more than one, and data order picked the kept row.
      .dw_n_top = .dw_tw_n_top(.dw_t, .year_rank),
      .dw_n_ind = if (has_ind) dplyr::n_distinct(!!ind_sym, na.rm = TRUE) else 0L
    ) %>%
    dplyr::ungroup()
  ind_rows <- which(ranked$.dw_n_ind > 1)
  tie_rows <- which(ranked$.eligible %in% TRUE & ranked$.dw_n_top > 1)
  out <- ranked %>%
    dplyr::filter(.eligible) %>%
    # Drop only the helper columns: a user column whose name starts
    # with "." was dropped too (Python dropped "_" names the same way).
    dplyr::select(-dplyr::all_of(c(".dw_t", ".year_rank", ".in_window", ".is_exempt",
                                   ".eligible", ".dw_n_top", ".dw_n_ind")))
  if (length(ind_rows) > 0 || length(tie_rows) > 0) {
    example <- function(i) paste(vapply(keys, function(k) as.character(ranked[[k]][i]), ""), collapse = "/")
    parts <- character(0)
    if (length(ind_rows) > 0) {
      n_groups <- nrow(unique(as.data.frame(ranked)[ind_rows, keys, drop = FALSE]))
      parts <- c(parts, sprintf("%d group(s) hold more than one INDICATOR (for example %s)",
                                n_groups, example(ind_rows[1])))
    }
    if (length(tie_rows) > 0) {
      parts <- c(parts, sprintf(paste0("%d kept group(s) have more than one row in their latest ",
                                       "year, and only the first in data order was kept (for example %s)"),
                                length(tie_rows), example(tie_rows[1])))
    }
    per <- if (length(keys) == 1) keys else paste0("combination of ", paste(keys, collapse = ", "))
    .dw_warn("AGGREGATE_ROWS_DROPPED", "dw_apply_time_window",
      sprintf("Only one row is kept per %s, so rows of other series may have been dropped: %s.",
              per, paste(parts, collapse = "; ")),
      why = "the window keeps the latest row of each group, and `by` says what a group is.",
      fix = paste0("name the columns that tell the series apart in `by`, for example ",
                   "by = \"INDICATOR\" or by = c(\"INDICATOR\", \"SEX\")."))
  }
  .dw_msg("dw_apply_time_window", "kept ", nrow(out), " row(s) (", nrow(data), " in)", v = v)
  out
}

# The number of rows that share the year of the kept row (rank 1) in one
# group; a missing year matches a missing year, as in Python and Stata.
.dw_tw_n_top <- function(t, rank) {
  top <- t[rank == 1][1]
  if (is.na(top)) sum(is.na(t)) else sum(t == top, na.rm = TRUE)
}

## Note on `dw_aggregate_data()` (the v1 signature):
## A legacy `dw_aggregate_data()` is provided by `aggregate_data.R` (separate
## file). Defining it here too would shadow the legacy definition based on
## source order, which is fragile. If you want the v2 behaviour through the
## v1 signature, call `dw_aggregate_data_v2(..., global_label = "World",
## validate = FALSE)` explicitly.

# -----------------------------------------------------------------------------
# Old names (#363), removed in v0.20.0: each is a stub that stops with a
# message naming the function to call. Defined in this file so that a
# repository that vendors only this file gets the message too.
# -----------------------------------------------------------------------------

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
aggregate_data_v2 <- function(...) .dw_defunct("aggregate_data_v2", "dw_aggregate_data_v2")

#' @rdname csotoolkit-defunct
#' @usage NULL
#' @export
generate_agg_footnote <- function(...) .dw_defunct("generate_agg_footnote", "dw_generate_agg_footnote")

#' @rdname csotoolkit-defunct
#' @usage NULL
#' @export
apply_time_window <- function(...) .dw_defunct("apply_time_window", "dw_apply_time_window")
