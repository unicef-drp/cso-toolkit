# Local fallback of .cso_require so this file is safe to source standalone
# (vendored consumers may source the .R file without first attaching the
# package).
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
		invisible(TRUE)
	}
}

# v0.4.5 (#46): bind `%>%` locally in standalone-source mode. In the
# installed-package context this is a no-op (NAMESPACE has the
# importFrom). See the equivalent gate in `aggregate_data_v2.R` for
# the full rationale.
if (!exists("%>%", mode = "function", inherits = TRUE)) {
	.cso_require("magrittr", where = "dw_aggregate_data")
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

#' Aggregate Data with Optional Weighting and Global Aggregation
#'
#' This function aggregates data by specified grouping variables, with options for
#' weighted aggregation and global aggregation. It calculates coverage of non-NA
#' values and allows for mean or weighted mean aggregation methods.
#'
#' @param data A data frame containing the data to be aggregated.
#' @param value The name of the column in `data` that contains the values to aggregate.
#' @param weight The name of the column in `data` that contains the weights for weighted aggregation.
#' @param by A character vector of column names in `data` to group by for aggregation.
#' @param global Logical; if TRUE, includes a global aggregation ignoring the `by` groups.
#' @param pop.coverage Logical; if TRUE, shows share of child population in the reference group covered with data
#' @param country.coverage Logical; if TRUE, adds a column counting the number of non-NA observations contributing to each group.
#' @param method The method of aggregation; either "mean" for unweighted mean or "weighted_mean" for weighted mean.
#' @return A data frame with aggregated data.
#' @seealso [dw_aggregate_data_v2()] for the enhanced cross-sector variant;
#'   [dw_generate_agg_footnote()] for the standard footnote string.
#' @family aggregate
#' @export
#' @examples
#' df <- data.frame(region = rep(c("North", "South"), each = 5),
#'                  value  = 1:10,
#'                  weight = 5:14)
#' dw_aggregate_data(df, value = "value", weight = "weight", by = "region",
#'                global = TRUE, method = "mean")
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail.
#'   `NULL` (default) inherits `getOption("dw.debug", FALSE)`; implies
#'   `verbose`. See [dw_verbosity()].
dw_aggregate_data <- function(data, value, weight, by,
                           global = TRUE,
                           method = c("mean", "weighted_mean"),
                           pop.coverage = FALSE, country.coverage = FALSE,
                           verbose = NULL, debug = NULL) {
  
  # Ensure method is matched to allowed methods; match.arg()'s own error
  # has no envelope, so give Python's.
  method <- tryCatch(match.arg(method), error = function(e) stop(sprintf(
    "[cso_toolkit.dw_aggregate_data] `method` must be 'mean' or 'weighted_mean'; got '%s'.\n  Fix: pass method = 'weighted_mean' (population-weighted, the common UNICEF default) or method = 'mean' (unweighted).",
    paste(method, collapse = "', '")
  ), call. = FALSE))

  # A missing column failed inside dplyr with a tidyselect error; refuse it
  # up front with the envelope, as Python does.
  missing_cols <- setdiff(unique(c(value, weight, by)), names(data))
  if (length(missing_cols) > 0) {
    present <- paste(utils::head(names(data), 10), collapse = ", ")
    if (length(names(data)) > 10) present <- paste0(present, "...")
    stop(sprintf(
      "[cso_toolkit.dw_aggregate_data] Missing required column(s): %s.\n  Data columns: %s\n  Fix: check column spelling / casing; pass the correct names for `value =`, `weight =`, and each entry of `by =`.",
      paste(missing_cols, collapse = ", "), present
    ), call. = FALSE)
  }

  # Resolve verbosity once (debug implies verbose)
  vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
  .dw_msg("dw_aggregate_data", "Aggregating '", value, "' by ", paste(by, collapse = ", "), " (method=", method, ")", v = v)
  .dw_dbg("dw_aggregate_data", "input rows=", nrow(data), " weight='", weight, "' global=", global, " pop.coverage=", pop.coverage, " country.coverage=", country.coverage, d = d)

  # Convert character inputs to symbols for tidy evaluation
  value_sym   <- rlang::sym(value)
  weight_sym  <- rlang::sym(weight)

  # Calculate actual coverage as the ratio of sum of weights for non-NA values to total sum of weights
  data <- data %>%
    tidyr::drop_na(dplyr::all_of(by)) %>%
    dplyr::group_by(dplyr::across(dplyr::all_of(by))) %>%
    dplyr::mutate(total_weight = sum(!!weight_sym, na.rm = TRUE),  # Total weight per group
           weight_non_na = ifelse(!is.na(!!value_sym), !!weight_sym, 0),  # Weight for non-NA values
           coverage_actual = sum(weight_non_na, na.rm = TRUE) / total_weight, # Actual coverage
           non_na_count = ifelse(!is.na(!!value_sym), 1, 0)) %>%
    dplyr::ungroup()

  # Aggregation based on method
  aggregated_data <- data %>%
    dplyr::group_by(dplyr::across(dplyr::all_of(by))) %>%
    dplyr::summarise(
      Aggregate = dplyr::case_when(
        method == "mean" ~ mean(!!value_sym, na.rm = TRUE),
        method == "weighted_mean" ~ .cso_wmean(!!value_sym, !!weight_sym)
      ),
      Pop_Covered = mean(coverage_actual, na.rm = TRUE),  # Include population coverage if requested
      Country_Coverage = sum(non_na_count, na.rm = TRUE),  # Correctly count non-NA rows in value
      .groups = 'drop'
    )
  
  # Conditionally include coverage in the output
  if (!pop.coverage) {
    aggregated_data$Pop_Covered <- NULL
  }
  if (!country.coverage) {
    aggregated_data$Country_Coverage <- NULL
  }
  
  # Add global aggregation if requested
  if (global) {
    .dw_dbg("dw_aggregate_data", "appending global 'World' aggregate row", d = d)

    global_aggregate <- data %>%
      dplyr::summarise(
        Aggregate = dplyr::case_when(
          method == "mean" ~ mean(!!value_sym, na.rm = TRUE),
          method == "weighted_mean" ~ .cso_wmean(!!value_sym, !!weight_sym)
        ),
        Pop_Covered = sum(weight_non_na, na.rm = TRUE) / sum(!!weight_sym, na.rm = TRUE),  # Global population coverage
        Country_Coverage = sum(non_na_count, na.rm = TRUE)  # Correctly count non-NA rows globally
      )
    
    # Conditionally include coverage for the global aggregate
    if (!pop.coverage) {
      global_aggregate$Pop_Covered <- NULL
    }
    if (!country.coverage) {
      global_aggregate$Country_Coverage <- NULL
    }
    
    # Prepare global aggregate for binding — set every by-column to "World"
    # so multi-column grouping works (mutate(!!by := "World") would only set
    # the first column and leave the rest NA).
    for (by_var in by) {
      global_aggregate[[by_var]] <- "World"
      aggregated_data[[by_var]]  <- as.character(aggregated_data[[by_var]])
    }

    aggregated_data <- dplyr::bind_rows(aggregated_data, global_aggregate)
  }

  .dw_msg("dw_aggregate_data", "Produced ", nrow(aggregated_data), " aggregated row(s), ", ncol(aggregated_data), " column(s)", v = v)
  return(aggregated_data)
}

# -----------------------------------------------------------------------------
# Old names (#363): each is a copy of the function under its new name, whose
# body first warns once a session that the old name is deprecated. Defined in
# this file so that a repository that vendors only this file keeps them.
# -----------------------------------------------------------------------------

# The helper the old names call is defined in dw_io.R. Every file with an
# old name carries this same guarded copy, so the old names also work when
# the file is sourced on its own, without dw_io.R; when dw_io.R or another
# such file was loaded first, these lines change nothing. A test checks
# that the copies match dw_io.R.
if (!exists(".dw_deprecated_seen", inherits = FALSE)) .dw_deprecated_seen <- new.env(parent = emptyenv())
if (!exists(".dw_deprecate_once", mode = "function", inherits = FALSE)) {
	.dw_deprecate_once <- function(old, new) {
		if (!isTRUE(.dw_deprecated_seen[[old]])) {
			assign(old, TRUE, envir = .dw_deprecated_seen)
			warning(sprintf(paste0("[cso_toolkit.%s] %s() is deprecated; use %s(), the same function under its new name.\n",
			                       "  Fix: rename the call to %s(). %s() will be removed in a later minor release."),
			                old, old, new, new, old), call. = FALSE)
		}
		invisible(NULL)
	}
}

#' @rdname csotoolkit-deprecated
#' @usage NULL
#' @export
aggregate_data <- dw_aggregate_data
body(aggregate_data) <- call("{", quote(.dw_deprecate_once("aggregate_data", "dw_aggregate_data")), body(dw_aggregate_data))
