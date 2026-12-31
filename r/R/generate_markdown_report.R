################################################################################
# Script Name: Generate Markdown Reports for CSV Files
# Author: Joao Pedro Azevedo
# Date: 20240409 (original); 2026-05-24 (cso-toolkit hygiene pass)
# Version: 1.1
#
# Description:
# This script processes all CSV files in a specified folder, generates summary
# statistics and descriptive statistics reports in Markdown format for each file.
# The reports include general preamble information, variable details, and optional
# summaries by country, year, and indicator if the necessary columns are present.
#
# Usage:
# - Set the folder path containing CSV files and the output path for saving Markdown reports.
# - Define the column names for country, year, indicator, and value.
# - Call the `dw_process_all_csv_files` function with the specified parameters.
#
# Dependencies:
# - R packages: dplyr, readr, rlang (all calls are namespace-qualified; the
#   helper does NOT attach packages at source-time).
#
# Notes:
# - The script handles missing columns gracefully by skipping summaries if columns
#   are not found and still outputs the preambles.
# - Ensure that the folder paths and column names are correctly specified.
#
# Example:
# folder_path <- "path/to/csv/folder"
# output_path <- "path/to/output/directory"
# dw_process_all_csv_files(folder_path, "countrycode", "year", "indicator", "value", output_path)
#
################################################################################

# NOTE: `.cso_require()` lives in zzz.R as a single shared helper.
# Dependency checks happen INSIDE the public function body
# (dw_generate_markdown_report) below, not at file source-time, so
# vendoring this file does not force the dependency at source().

#' Format the report's statistics
#'
#' The report's statistics follow Python's (step 4, decision 11,
#' docs/qa-audit-2026-12-05/decisions.md): two decimals with a thousands
#' separator, three significant digits below 1 (Python's `,.2f` / `.3g`),
#' blank for a missing value (NA, NaN), and "inf" / "-inf" as Python prints
#' an infinite value (#320).
#'
#' @param x Numeric vector (or values `as.numeric()` can read).
#' @return Character vector, one formatted value per element of `x`.
#' @keywords internal
#' @noRd
.dw_report_fmt <- function(x) {
  vapply(as.numeric(x), function(v) {
    if (is.na(v)) return("")
    if (is.infinite(v)) return(if (v > 0) "inf" else "-inf")
    if (abs(v) >= 1 || v == 0) formatC(v, format = "f", digits = 2, big.mark = ",")
    else sprintf("%.3g", v)
  }, character(1), USE.NAMES = FALSE)
}

#' Mean, SD, min and max of the non-missing values
#'
#' `NA` (printed blank) when there are none; `stats::sd()` of one value is
#' `NA`, as pandas gives.
#'
#' @param x Numeric vector.
#' @return Named numeric vector: `mean`, `sd`, `min`, `max`.
#' @keywords internal
#' @noRd
.dw_report_stats <- function(x) {
  x <- x[!is.na(x)]
  if (!length(x)) return(c(mean = NA_real_, sd = NA_real_, min = NA_real_, max = NA_real_))
  .dw_report_tidy(c(mean = mean(x), sd = stats::sd(x),
                    min = min(x), max = max(x)))
}

#' Set floating-point noise in the mean and SD to 0
#'
#' Floating-point noise is 0, as Python's `_tidy()` makes it: a mean or SD
#' below 1e-9 of the largest absolute value. R's and pandas' arithmetic leave
#' different noise (9.25e-18 and 1.85e-17 for the mean of 0.1, 0.2, -0.3),
#' which printed differently. The SD of equal values is such noise (about
#' 1e-16 of the value), so it is 0 too; one value's SD stays NA (blank).
#'
#' @param s Named numeric vector with `mean`, `sd`, `min` and `max`.
#' @return `s`, with a noise-level `mean` or `sd` replaced by 0.
#' @keywords internal
#' @noRd
.dw_report_tidy <- function(s) {
  scale <- max(abs(s[["min"]]), abs(s[["max"]]))
  for (k in c("mean", "sd")) {
    if (!is.na(s[[k]]) && abs(s[[k]]) < 1e-9 * scale) s[[k]] <- 0
  }
  s
}

#' Generate a descriptive-statistics Markdown report from a single CSV file
#'
#' Reads the CSV at `csv_file_path` and writes a Markdown report that
#' includes:
#' \itemize{
#'   \item A general preamble (filename, timestamp, user, number of
#'         observations, number of unique countries / years / indicators,
#'         number of variables).
#'   \item A variable-details table (type, unique cases, mean / SD / min /
#'         max for numerics).
#'   \item Optional summary tables by country, year, and indicator (only
#'         when those columns are present in the input).
#' }
#'
#' Below the title, a header says who produced the CSV and when, in which
#' language and with which version of the toolkit, read from the record
#' [dw_save()] writes beside the file (`not recorded` without one); in a
#' reviewer's session, who reviewed it and when; and the mode.
#'
#' Columns that are not present are skipped silently — the preamble still
#' renders.
#'
#' The statistics are printed as in Python's `dw_generate_markdown_report()`:
#' two decimals with a thousands separator, three significant digits below
#' 1. A missing value is not counted as a unique case, a summary's `N` counts
#' the non-missing values, and a statistic with too few values (the SD of
#' one value) is left blank. Text in the value column (`"<5"`) is missing in
#' the summaries, and a mean or SD below 1e-9 of the column's largest
#' absolute value prints as 0, so floating-point noise reads the same in
#' both languages.
#'
#' @param csv_file_path Character. Path to the input CSV.
#' @param country_column Character. Column name holding country identifiers.
#' @param year_column Character. Column name holding year values.
#' @param indicator_column Character. Column name holding indicator codes.
#' @param value_column Character. Column name holding the numeric value to
#'   summarise.
#' @param output_path Character. Directory to write `<basename>.md` into; a missing folder is
#'   created. Default `NULL` writes the file in the current working directory.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @param refresh Logical. `TRUE`, the default, writes the report again;
#'   `FALSE` keeps a report that is there, and says so.
#'
#' @return Invisibly, `NULL`. Side effect: writes a `.md` file.
#'
#' @examples
#' d <- tempfile("report_")
#' dir.create(d)
#' write.csv(data.frame(countrycode = c("AAA", "AAA", "BBB"), year = c(2020, 2021, 2020),
#'                      indicator = "X", value = c(1, 2, 3)),
#'           file.path(d, "input.csv"), row.names = FALSE)
#' dw_generate_markdown_report(file.path(d, "input.csv"), country_column = "countrycode",
#'                          year_column = "year", indicator_column = "indicator",
#'                          value_column = "value", output_path = d)
#' file.exists(file.path(d, "input.md"))
#' @seealso [dw_process_all_csv_files()] to loop over a folder of CSVs.
#' @family reporting
#' @export
dw_generate_markdown_report <- function(csv_file_path, country_column, year_column, indicator_column, value_column, output_path = NULL, verbose = NULL, debug = NULL, refresh = TRUE) {

  .cso_require(c("dplyr", "readr", "rlang"), where = "dw_generate_markdown_report")

  vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
  .dw_msg("dw_generate_markdown_report", "reading ", basename(csv_file_path), v = v)
  .dw_dbg("dw_generate_markdown_report", "csv_file_path=", csv_file_path, " output_path=", if (is.null(output_path)) "<cwd>" else output_path, d = d)

  if (!file.exists(csv_file_path)) {
    .dw_stop("FILE_NOT_FOUND", sprintf(
      "[cso_toolkit.dw_generate_markdown_report] Input CSV not found: %s\n  Fix: confirm the path; relative paths are resolved against the current working directory (%s).",
      csv_file_path, getwd()
    ), path = csv_file_path)
  }

  .dw_report_refresh_ok("dw_generate_markdown_report", refresh)

  # The output file: the CSV's name, in the output folder.
  output_file <- paste0(tools::file_path_sans_ext(basename(csv_file_path)), ".md")
  if (!is.null(output_path)) output_file <- file.path(output_path, output_file)
  if (!refresh && file.exists(output_file)) {
    .dw_msg("dw_generate_markdown_report", "`refresh` is FALSE: kept the report that was there: ", output_file, v = v)
    return(invisible(NULL))
  }

  # Read the CSV file (generic helper accepting an arbitrary path; dw_use
  # is not applicable because the file is not part of the warehouse layout).
  data <- readr::read_csv(csv_file_path, show_col_types = FALSE)  # cso-allow: io-read-csv

  # Calculate general preamble information
  time_date <- Sys.time()
  user <- .dw_current_user()
  filename <- basename(csv_file_path)
  # A missing value is not a unique case, as in Python.
  num_unique_countries <- if (country_column %in% names(data)) dplyr::n_distinct(data[[country_column]], na.rm = TRUE) else NA
  num_unique_years <- if (year_column %in% names(data)) dplyr::n_distinct(data[[year_column]], na.rm = TRUE) else NA
  num_unique_indicators <- if (indicator_column %in% names(data)) dplyr::n_distinct(data[[indicator_column]], na.rm = TRUE) else NA
  num_variables <- ncol(data)
  num_observations <- nrow(data)  # Number of observations (rows) in the dataset
  .dw_dbg("dw_generate_markdown_report", "rows=", num_observations, " cols=", num_variables, " countries=", num_unique_countries, " years=", num_unique_years, " indicators=", num_unique_indicators, d = d)

  # Function to get variable details
  get_variable_details <- function(data) {
    details <- lapply(names(data), function(var_name) {
      var_data <- data[[var_name]]
      var_type <- if (is.numeric(var_data)) "Numeric" else "String"
      num_unique <- dplyr::n_distinct(var_data, na.rm = TRUE)

      if (var_type == "Numeric") {
        c(var_name, var_type, num_unique, .dw_report_fmt(.dw_report_stats(var_data)))
      } else {
        c(var_name, var_type, num_unique, "", "", "", "")
      }
    })

    # Convert list to data frame
    details_df <- as.data.frame(do.call(rbind, details))
    names(details_df) <- c("Variable Name", "Type", "Unique Cases", "Mean", "SD", "Min", "Max")
    details_df
  }

  # Get variable details
  variable_details <- get_variable_details(data)

  # Function to summarize data — `N` counts the group's non-missing values,
  # as in Python (it was the row count).
  summarize_data <- function(data, group_var, value_var) {
    if (value_var %in% names(data)) {
      # Text in the value column ("<5", "..") is missing, as Python's
      # pd.to_numeric(errors = "coerce"); readr reads such a column as text.
      data[[value_var]] <- suppressWarnings(as.numeric(data[[value_var]]))
      data |>
        dplyr::group_by(!!rlang::sym(group_var)) |>
        dplyr::summarise(
          N    = sum(!is.na(!!rlang::sym(value_var))),
          Mean = .dw_report_stats(!!rlang::sym(value_var))[["mean"]],
          SD   = .dw_report_stats(!!rlang::sym(value_var))[["sd"]],
          Min  = .dw_report_stats(!!rlang::sym(value_var))[["min"]],
          Max  = .dw_report_stats(!!rlang::sym(value_var))[["max"]],
          .groups = "drop"
        ) |>
        # Format the statistics, not the grouping column: a year is a label
        # (2019), not a number to print with a separator ("2,019"). N is a
        # count, printed as is.
        dplyr::mutate(dplyr::across("N", as.character),
                      dplyr::across(c("Mean", "SD", "Min", "Max"), .dw_report_fmt))
    } else {
      .dw_warn("REPORT_COLUMN_NOT_FOUND", "dw_generate_markdown_report",
        sprintf("Column '%s' not found in data. Skipping summary statistics for '%s'.", value_var, group_var),
        why = sprintf("the data have these columns: %s.", paste(names(data), collapse = ", ")),
        fix = "pass value_column as one of the data columns; the preamble and the variable table are still written.")
      return(NULL)
    }
  }

  # Summarize by Country (if available)
  summary_by_country <- if (country_column %in% names(data)) {
    summarize_data(data, country_column, value_column)
  } else {
    NULL
  }

  # Summarize by Year (if available)
  summary_by_year <- if (year_column %in% names(data)) {
    summarize_data(data, year_column, value_column)
  } else {
    NULL
  }

  # Summarize by Indicator (if available)
  summary_by_indicator <- if (indicator_column %in% names(data)) {
    summarize_data(data, indicator_column, value_column)
  } else {
    NULL
  }

  # The report, line by line: the same bytes as Python's and Stata's below
  # the header, for the same data, but for the date and the user (#615).
  row <- function(x) paste0("| ", paste(x, collapse = " | "), " |")
  # Each cell by itself: a column of 1 and 2.5 prints as 1 and 2.5; a missing
  # key is blank.
  cells <- function(col) {
    out <- if (is.numeric(col)) vapply(as.numeric(col), format, character(1), scientific = FALSE, digits = 15) else as.character(col)
    ifelse(is.na(col), "", out)
  }
  table <- function(x) {
    # A CSV with no columns or no rows has no table, as in Python.
    if (!nrow(x)) return(c("", ""))
    m <- do.call(cbind, lapply(x, cells))
    c(row(names(x)), paste0("|", strrep("---|", ncol(x))), apply(m, 1, row), "")
  }
  or_na <- function(n) if (is.na(n)) "N/A" else n
  lines <- c(
    "# Descriptive Statistics Report", "",
    .dw_report_header(csv_file_path), "",
    "## General Preamble", "",
    paste0("- **Filename**: ", filename),
    paste0("- **Date and Time**: ", format(time_date, "%Y-%m-%d %H:%M:%S")),
    paste0("- **User**: ", user),
    paste0("- **Number of Observations**: ", num_observations),
    paste0("- **Number of Unique Country Names**: ", or_na(num_unique_countries)),
    paste0("- **Number of Unique Years**: ", or_na(num_unique_years)),
    paste0("- **Number of Unique Indicators**: ", or_na(num_unique_indicators)),
    paste0("- **Number of Variables in the Database**: ", num_variables), "",
    "## Variable Details Preamble", "", table(variable_details),
    if (!is.null(summary_by_country)) c("## Summary by Country", "", table(summary_by_country)),
    if (!is.null(summary_by_year)) c("## Summary by Year", "", table(summary_by_year)),
    if (!is.null(summary_by_indicator)) c("## Summary by Indicator", "", table(summary_by_indicator)))

  # Create a missing output folder, as Python does.
  if (!is.null(output_path)) dir.create(output_path, recursive = TRUE, showWarnings = FALSE)
  # The same bytes on every system: UTF-8, line feeds.
  con <- file(output_file, open = "wb")
  on.exit(close(con), add = TRUE)
  cat(enc2utf8(paste(lines, collapse = "\n")), file = con, sep = "")
  .dw_msg("dw_generate_markdown_report", "report saved to ", output_file, v = v)
  invisible(NULL)
}

#' Stop unless `refresh` is one `TRUE` or `FALSE`
#' @keywords internal
#' @noRd
.dw_report_refresh_ok <- function(fn, refresh) {
  if (isTRUE(refresh) || identical(refresh, FALSE)) return(invisible(TRUE))
  stop(sprintf(paste0("[cso_toolkit.%s] `refresh` must be `TRUE` or `FALSE`.\n",
                      "  Why: it says whether a report that exists is written again.\n",
                      "  Fix: leave it out to write the report again, or pass `refresh = FALSE` to keep it."), fn), call. = FALSE)
}

#' Generate descriptive-statistics Markdown reports for every CSV in a folder
#'
#' Lists every `.csv` file in `folder_path` and calls
#' [dw_generate_markdown_report()] on each. A thin convenience wrapper.
#'
#' @param folder_path Character. Directory containing input CSVs (not
#'   recursed).
#' @param country_column,year_column,indicator_column,value_column
#'   Column names — see [dw_generate_markdown_report()].
#' @param output_path Character. Output directory for `.md` files. Default
#'   `NULL` writes into the current working directory.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#' @param refresh Logical. `TRUE`, the default, writes the report again;
#'   `FALSE` keeps a report that is there, and says so.
#'
#' @return Invisibly, `NULL`.
#'
#' @examples
#' d <- tempfile("reports_")
#' dir.create(d)
#' for (name in c("ed.csv", "nt.csv")) {
#'   write.csv(data.frame(countrycode = "AAA", year = 2020, indicator = "X", value = 1),
#'             file.path(d, name), row.names = FALSE)
#' }
#' dw_process_all_csv_files(d, country_column = "countrycode", year_column = "year",
#'                       indicator_column = "indicator", value_column = "value",
#'                       output_path = file.path(d, "reports"))
#' list.files(file.path(d, "reports"))
#' @seealso [dw_generate_markdown_report()] (single-file engine).
#' @family reporting
#' @export
dw_process_all_csv_files <- function(folder_path, country_column, year_column, indicator_column, value_column, output_path = NULL, verbose = NULL, debug = NULL, refresh = TRUE) {
  .dw_report_refresh_ok("dw_process_all_csv_files", refresh)
  # List all CSV files in the folder
  csv_files <- list.files(path = folder_path, pattern = "\\.csv$", full.names = TRUE)

  # Loop through each CSV file and generate a Markdown report
  vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
  .dw_msg("dw_process_all_csv_files", "found ", length(csv_files), " CSV file(s) in ", folder_path, v = v)
  .dw_dbg("dw_process_all_csv_files", "folder_path=", folder_path, " output_path=", if (is.null(output_path)) "<cwd>" else output_path, d = d)

  for (csv_file in csv_files) {
    .dw_msg("dw_process_all_csv_files", "processing ", csv_file, v = v)
    dw_generate_markdown_report(csv_file, country_column, year_column, indicator_column, value_column, output_path, refresh = refresh, verbose = v, debug = d)
  }
}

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
generate_markdown_report <- function(...) .dw_defunct("generate_markdown_report", "dw_generate_markdown_report")

#' @rdname csotoolkit-defunct
#' @usage NULL
#' @export
process_all_csv_files <- function(...) .dw_defunct("process_all_csv_files", "dw_process_all_csv_files")
