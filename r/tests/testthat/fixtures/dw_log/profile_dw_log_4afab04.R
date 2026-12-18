# DW-Production's own run-record helpers, copied verbatim for the R tests.
#
# Source: unicef-drp/DW-Production, profile_DW-Production.R at commit 4afab04
# (dev, 18 December 2026): lines 697-719 (the four registries, .dw_runlog()
# and .dw_alert()) and lines 748-862 (dw_log_output() and dw_log_compare()).
# The two helpers' bodies are the same at f78635a (lines 684-706 and 735-849).
#
# r/tests/testthat/test-dw_log.R sources this file into an environment of its
# own, runs it and the toolkit's dw_log_output() and dw_log_compare() on the
# same inputs, and checks that both keep the same records and counts. It is
# the reference, so it is not edited: a change to the profile's copy is a new
# file with the new commit in its name. Everything below this header is the
# profile's text, byte for byte.

#----------------------------------------
# Provenance logging helpers (outputs + comparisons -> the active run log)
#----------------------------------------
# .dw_runlog targets run_DW's run log when it is driving (log_message exists),
# otherwise falls back to message(). The registries let run_DW report a summary.
.dw_runlog <- function(msg) if (exists("log_message", mode = "function")) log_message(msg) else message(msg)
dw_created_files <- character(0)
dw_compare_log   <- list()
dw_repro_problems <- list()   # comparisons/outputs that could NOT be evaluated (missing / skipped / failed)
dw_output_records <- list()   # per-output {file,path,bytes,rows,cols,indicators,ref_areas} for the run-summary JSON
dw_active_sectors <- character(0)  # sectors whose conductor ran (set by run_r) -> drives last_run_<sector>.json
.dw_run_start <- Sys.time()        # wall-clock start (profile load) for the run-summary wall_time_s

# Emit a visually unmissable, boxed alert to the run log. Structural prominence
# (a '!'-rule box), not ANSI colour, so it reads identically in the RStudio console
# (not a TTY), a headless run, and the plain-text log file.
.dw_alert <- function(title, lines = character(0)) {
  bar <- strrep("!", 74)
  .dw_runlog(bar)
  .dw_runlog(paste0("!!! ", title))
  for (ln in lines) .dw_runlog(paste0("!!!   ", ln))
  .dw_runlog(bar)
}

#' Log a created output file (path + size + dims) and record it.
dw_log_output <- function(path, note = "") {
  if (!file.exists(path)) {
    .dw_alert(sprintf("OUTPUT MISSING: expected output was not written: %s", path),
              "action: the conductor reported this output but it is not on disk -- investigate the write step.")
    dw_repro_problems[[length(dw_repro_problems) + 1]] <<- list(kind = "output_missing", label = basename(path), detail = path)
    return(invisible(path))
  }
  bytes  <- file.size(path)
  n_rows <- NA_integer_; n_cols <- NA_integer_
  n_ind  <- NA_integer_; n_ref  <- NA_integer_
  dims_source <- "non_csv"                                # full | header_only | unread | non_csv
  dims <- ""
  if (endsWith(tolower(path), ".csv")) {
    if (bytes <= 25 * 1024^2) {                           # full dims for modest files
      d <- tryCatch(data.table::fread(path, showProgress = FALSE), error = function(e) NULL)
      if (!is.null(d)) {
        n_rows <- nrow(d); n_cols <- ncol(d)
        # objective dashboard fields: distinct indicator + ref-area counts when present
        .ic <- intersect(c("INDICATOR", "indicator", "Shortind"), names(d))
        if (length(.ic)) n_ind <- length(unique(d[[.ic[1]]]))
        .rc <- intersect(c("REF_AREA", "ref_area", "M49", "iso3"), names(d))
        if (length(.rc)) n_ref <- length(unique(d[[.rc[1]]]))
        dims <- sprintf(" [%d x %d]", n_rows, n_cols)
        dims_source <- "full"
      } else {
        dims_source <- "unread"                           # CSV but fread failed
      }
    } else {                                              # large file: header-only ncol, skip a full re-read (DW-Production#285 A4)
      nc <- tryCatch(ncol(data.table::fread(path, nrows = 0L, showProgress = FALSE)), error = function(e) NA_integer_)
      if (!is.na(nc)) { n_cols <- nc; dims <- sprintf(" [? x %d; dims partial: file >25MB]", nc) }
      dims_source <- "header_only"
    }
  }
  .dw_runlog(sprintf("Output created: %s (%s bytes)%s%s", path,
                     format(bytes, big.mark = ","), dims,
                     if (nzchar(note)) paste0(" -- ", note) else ""))
  dw_created_files  <<- c(dw_created_files, path)
  dw_output_records[[length(dw_output_records) + 1]] <<- list(
    file = basename(path), path = path, bytes = bytes,
    rows = n_rows, cols = n_cols, indicators = n_ind, ref_areas = n_ref,
    dims_source = dims_source, note = note)
  invisible(path)
}

#' Run dw_compare AND log the reference compared against, the call, and the result.
dw_log_compare <- function(current, reference, by, numeric_value_cols = NULL,
                           value_cols = NULL, tol = 1e-5, label = NULL) {
  if (is.null(label)) label <- if (is.character(current)) basename(current) else "current"
  if (is.character(reference) && !file.exists(reference)) {
    .dw_alert(sprintf("COMPARE SKIPPED for %s: canonical reference not found", label),
              c(sprintf("reference: %s", reference),
                "action: reproducibility cannot be verified without the deposit -- confirm the canonical path / vintage."))
    dw_repro_problems[[length(dw_repro_problems) + 1]] <<- list(kind = "compare_skipped", label = label, detail = reference)
    return(invisible(NULL))
  }
  # Read a local `current` path directly so dw_compare's reviewer-mode dw_use()
  # does not emit a 'canonical paths unavailable / breaks provenance' warning for
  # the just-written sandbox output (which is intentionally local here).
  cur_in <- if (is.character(current) && length(current) == 1 && file.exists(current))
              tryCatch(data.table::fread(current, showProgress = FALSE), error = function(e) current)
            else current
  res <- tryCatch(
    dw_compare(current = cur_in, reference = reference, by = by,
               value_cols = value_cols, numeric_value_cols = numeric_value_cols,
               tol = tol, label = label),
    error = function(e) {
      .ref_lbl <- if (is.character(reference)) reference else "the supplied data frame"
      .dw_alert(sprintf("COMPARE FAILED for %s: dw_compare() errored", label),
                c(sprintf("reference: %s", .ref_lbl),
                  sprintf("error: %s", conditionMessage(e)),
                  "action: reproducibility cannot be verified -- likely a key / schema mismatch or unreadable file."))
      dw_repro_problems[[length(dw_repro_problems) + 1]] <<- list(kind = "compare_failed", label = label, reference = .ref_lbl, detail = conditionMessage(e))
      NULL
    })
  if (is.null(res)) return(invisible(NULL))
  q <- function(v) paste(sprintf('"%s"', v), collapse = ", ")
  cur_txt <- if (is.character(current)) sprintf('"%s"', current) else "<data>"
  ref_txt <- if (is.character(reference)) reference else "<data frame>"
  ref_code <- if (is.character(reference)) sprintf('"%s"', reference) else "<data>"
  call_txt <- sprintf('dw_compare(current = %s, reference = %s, by = c(%s)%s%s, tol = %s)',
                      cur_txt, ref_code, q(by),
                      if (length(numeric_value_cols)) paste0(", numeric_value_cols = c(", q(numeric_value_cols), ")") else "",
                      if (length(value_cols)) paste0(", value_cols = c(", q(value_cols), ")") else "",
                      format(tol))
  s <- res$summary
  .dw_runlog(sprintf("Compared %s against: %s", label, ref_txt))
  .dw_runlog(sprintf("  dw_compare code: %s", call_txt))
  .dw_runlog(sprintf("  result: added=%d removed=%d changed=%d (reference=%d rows, current=%d rows)",
                     s$added, s$removed, s$changed, s$reference_rows, s$current_rows))
  n_diff <- s$added + s$removed + s$changed
  if (n_diff > 0) {
    .dw_alert(sprintf("REPRODUCIBILITY ALERT: %s DIFFERS from the canonical reference", label),
              c(sprintf("%d added / %d removed / %d changed   (reference = %d rows, current = %d rows, tol = %s)",
                        s$added, s$removed, s$changed, s$reference_rows, s$current_rows, format(tol)),
                sprintf("reference: %s", if (is.character(reference)) basename(reference) else "the supplied data frame"),
                "action: investigate before relying on this output -- code or input vintage may have moved since the deposit."))
    warning(sprintf("[reproducibility] %s DIFFERS from %s: %d added / %d removed / %d changed (tol=%s). Investigate before relying on this output -- code or input vintage may have moved since the deposit.",
                    label, if (is.character(reference)) basename(reference) else "the reference",
                    s$added, s$removed, s$changed, format(tol)), call. = FALSE)
    # Deeper diagnostic: localise the mismatch by the `by` keys and the
    # columns that differ, with the toolkit's dw_diff_profile() (cso-toolkit
    # v0.11.0, lifted from this profile's former .dw_diff_profile()). It
    # post-processes the frames dw_compare() already returns; never fatal.
    .bd <- tryCatch(dw_diff_profile(res, by, numeric_value_cols)$text, error = function(e) character(0))
    if (length(.bd)) {
      .dw_runlog("  --- diff profile (where the differences are) ---")
      for (.ln in .bd) .dw_runlog(.ln)
    }
  } else {
    .dw_runlog(sprintf("  reproducibility: %s is IDENTICAL to the reference (no differences at tol=%s)", label, format(tol)))
  }
  dw_compare_log[[length(dw_compare_log) + 1]] <<- list(label = label, reference = reference, call = call_txt, summary = s)
  invisible(res)
}
