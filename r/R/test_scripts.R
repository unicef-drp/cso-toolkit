#---------------------------------------------------------------------
# cso-toolkit: contract test for sector / project scripts
#---------------------------------------------------------------------
# Purpose : Audit a directory of R scripts and flag any direct calls
#           to the raw IO or HTTP commands that cso-toolkit wraps
#           (dw_io.R wraps file IO; dw_api.R wraps external API
#           access). The contract is: scripts should call dw_save /
#           dw_use / dw_compare / dw_merge for file IO and
#           dw_api_fetch for external access -- never
#           the raw underlying calls. dw_test_scripts() reports
#           violations so reviewers can enforce the contract in CI.
#---------------------------------------------------------------------

# Rule registry --------------------------------------------------------
#
# Each rule is (id, pattern, family, message, suggested_replacement).
# Patterns are PCRE; they are matched against each source line after
# stripping trailing comments. Patterns deliberately match both
# unqualified and namespaced forms (e.g. `read_csv(` and `readr::read_csv(`).
# Add a `# cso-allow: <id>` trailing comment on a specific line to silence
# a particular rule for that line (escape hatch for the rare case where
# the raw call really is intentional).

.cso_test_rules <- list(
  # ---- IO commands wrapped by dw_io.R (use dw_save / dw_use) ----
  list(id = "io-read-csv",     family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:utils::|readr::)?(?:read\\.csv2?|read_csv|read_tsv|read_delim)\\s*\\(",
       message = "Direct CSV read.",
       suggest = "dw_use(name = ..., sector = ..., kind = ...)"),
  list(id = "io-write-csv",    family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:utils::|readr::)?(?:write\\.csv2?|write_csv|write_tsv|write_delim)\\s*\\(",
       message = "Direct CSV write.",
       suggest = "dw_save(x, name = ..., sector = ..., kind = ..., isid = ...)"),
  list(id = "io-table",        family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:utils::)?(?:read\\.(?:table|delim2?)|write\\.table)\\s*\\(",
       message = "Direct text-table read / write.",
       suggest = "dw_use(...) / dw_save(...)"),
  list(id = "io-lines",        family = "io",
       # writeLines(x) prints to the console: a second argument that is not
       # sep makes it a write. The group counts nested parentheses.
       pattern = "(?<![a-zA-Z0-9_.])(?:base::)?(?:readLines\\s*\\(|writeLines\\s*\\((?:[^(),]|(\\((?:[^()]|(?1))*\\)))*,(?!\\s*sep\\s*=))",
       message = "Direct read / write of a file's lines.",
       suggest = "dw_use(...) / dw_save(...); for a log or a scratch file, add `# cso-allow: io-lines`."),
  list(id = "io-fread",        family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:data\\.table::)?(?:fread|fwrite)\\s*\\(",
       message = "Direct data.table fread / fwrite.",
       suggest = "dw_use(...) or dw_save(...)"),
  list(id = "io-rds",          family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:saveRDS|readRDS)\\s*\\(",
       message = "Direct RDS read / write.",
       suggest = "dw_use(...) / dw_save(...) -- auto-dispatches on .rds."),
  list(id = "io-load-save",    family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:save|load)\\s*\\(",
       message = "Direct save() / load() for .RData.",
       suggest = "dw_save(... , ext = 'RData') / dw_use(... , ext = 'RData')."),
  list(id = "io-dta",          family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:haven::)?(?:read_dta|write_dta|read_stata|write_stata)\\s*\\(",
       message = "Direct Stata .dta read / write.",
       suggest = "dw_use(...) / dw_save(...) -- auto-dispatches on .dta."),
  list(id = "io-xlsx",         family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:readxl::|openxlsx::|writexl::)?(?:read_xlsx|read_excel|write_xlsx|write\\.xlsx|read\\.xlsx|getSheetNames|excel_sheets|loadWorkbook)\\s*\\(",
       message = "Direct Excel read / write / sheet-enumeration.",
       suggest = "dw_use(...) / dw_save(...) -- auto-dispatches on .xlsx; dw_use(sheet = NULL) reads all sheets (no getSheetNames loop)."),
  list(id = "io-parquet",      family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:arrow::)?(?:read_parquet|write_parquet)\\s*\\(",
       message = "Direct Parquet read / write.",
       suggest = "dw_use(...) / dw_save(...) -- auto-dispatches on .parquet."),
  list(id = "io-json-file",    family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:jsonlite::)?(?:read_json|write_json)\\s*\\(",
       message = "Direct JSON file read / write.",
       suggest = "dw_use(...) / dw_save(...) -- auto-dispatches on .json."),
  list(id = "io-yaml",         family = "io",
       pattern = "(?<![a-zA-Z0-9_.])(?:yaml::)?(?:read_yaml|write_yaml|yaml\\.load_file)\\s*\\(",
       message = "Direct YAML read / write.",
       suggest = "dw_use(...) / dw_save(...) -- auto-dispatches on .yaml / .yml. (Profile YAML config load is exempt -- add `# cso-allow: io-yaml`.)"),

  # ---- API commands wrapped by dw_api.R (use dw_api_fetch) ----
  list(id = "api-httr",        family = "api",
       pattern = "(?<![a-zA-Z0-9_.])(?:httr::|httr2::)?(?:GET|POST|PUT|PATCH|DELETE|request)\\s*\\(",
       message = "Direct HTTP call via httr / httr2.",
       suggest = "dw_api_fetch(api = 'http' | 'json_get' | ..., fetch_key = ..., ...)"),
  list(id = "api-fromjson-url", family = "api",
       pattern = "(?<![a-zA-Z0-9_.])(?:jsonlite::)?fromJSON\\s*\\(\\s*[\"'](?:https?|ftp)://",
       message = "fromJSON() called on a URL string (bypasses the cache).",
       suggest = "dw_api_fetch(api = 'json_get', fetch_key = ..., url = ...)",
       # The URL is a string literal, which every other rule sees scrubbed to
       # "": match this one against the raw line (comment removed) instead,
       # or it can never fire (#237).
       raw = TRUE),
  list(id = "api-sdmx",        family = "api",
       pattern = "(?<![a-zA-Z0-9_.])(?:rsdmx::)?readSDMX\\s*\\(",
       message = "Direct rsdmx::readSDMX call.",
       suggest = "dw_api_fetch(api = 'sdmx', providerId = ..., flowRef = ..., key = ..., fetch_key = ...)"),
  list(id = "api-wbstats",     family = "api",
       pattern = "(?<![a-zA-Z0-9_.])(?:wbstats::)?wb_(?:data|indicators|countries)\\s*\\(",
       message = "Direct wbstats call.",
       suggest = "dw_api_fetch(api = 'wb', indicator = ..., fetch_key = ...)"),
  list(id = "api-ilostat",     family = "api",
       pattern = "(?<![a-zA-Z0-9_.])(?:Rilostat::|ilostat::)?get_ilostat\\s*\\(",
       message = "Direct Rilostat::get_ilostat call.",
       suggest = "dw_api_fetch(api = 'ilo', flowRef = ..., key = ..., fetch_key = ...)"),
  list(id = "api-download",    family = "api",
       pattern = "(?<![a-zA-Z0-9_.])(?:(?:utils::)?download\\.file|(?:curl::)?curl_(?:download|fetch_memory|fetch_disk))\\s*\\(",
       message = "Direct file download bypasses the cache.",
       suggest = "dw_api_fetch(api = 'http', fetch_key = ...) and pass the cached bytes to your reader."),
  list(id = "api-mode",        family = "api",
       # Matched on the raw line, for the values and for assign("dw_mode");
       # the start of the pattern steps over whole string literals, so a name
       # inside another string does not count. "reviewer" and FALSE only take
       # away, so they are not flagged; nor is a profile (.cso_test_exempt).
       pattern = paste0("^(?:[^\"']|\"[^\"]*\"|'[^']*')*?(?<![a-zA-Z0-9_.$@])(?:",
                        "dw_mode\\s*<<?-(?!\\s*[\"']reviewer[\"'])|",
                        "(?<=^|[;{}])\\s*dw_mode\\s*=(?!=|\\s*[\"']reviewer[\"'])(?!.*[,)]\\s*$)|",
                        "assign\\s*\\(\\s*[\"']dw_mode[\"']\\s*,(?!\\s*[\"']reviewer[\"'])|",
                        "dw_apis_allowed\\s*<<?-(?!\\s*(?:FALSE|F)\\b)|",
                        "(?<=^|[;{}])\\s*dw_apis_allowed\\s*=(?!=|\\s*(?:FALSE|F)\\b)(?!.*[,)]\\s*$)|",
                        "assign\\s*\\(\\s*[\"']dw_apis_allowed[\"']\\s*,(?!\\s*(?:FALSE|F)\\b))"),
       message = "A script sets the session's mode, or switches live API calls on.",
       suggest = "leave both to the profile, which reads user_config.yml.",
       raw = TRUE)
)

# The profile is where the session's mode is set.
.cso_test_exempt <- function(rule, file) {
  identical(rule$id, "api-mode") && grepl("^profile", basename(file), ignore.case = TRUE)
}

#' Audit R scripts for direct calls to commands wrapped by cso-toolkit
#'
#' Recursively scans a directory of `.R` scripts and flags any line that
#' calls a raw file-IO or external-API function that `dw_io.R` or
#' `dw_api.R` is meant to wrap. The contract this enforces is:
#'
#' - File IO must go through `dw_save()` / `dw_use()` / `dw_compare()` /
#'   `dw_merge()` -- never `read_csv()`, `write_xlsx()`, `saveRDS()`, etc.
#' - External APIs must go through `dw_api_fetch()` --
#'   never `httr::GET()`, `rsdmx::readSDMX()`, `wbstats::wb_data()`, etc.
#'
#' Per-line escape hatch: add a trailing `# cso-allow: <rule-id>` comment
#' on the line you genuinely need to allow (e.g. the YAML config loader in
#' a project profile is exempt: `yaml::read_yaml(config_path)  # cso-allow: io-yaml`).
#' It counts in a comment only, not inside a string. Files and folders whose
#' name starts with a dot are not read.
#'
#' @param path Character. Directory (recursed) or single `.R` file to scan.
#' @param pattern Character. Regex of filenames to include. Default `"\\.R$"`.
#' @param recursive Logical. Recurse into subdirectories. Default `TRUE`.
#' @param ignore_files Character vector. Basenames to skip entirely (the
#'   toolkit's own implementation files are skipped by default since they
#'   must call the wrapped commands).
#' @param ignore_dirs Character vector. Directory basenames to skip (e.g.
#'   `"renv"`, `"packrat"`, `".git"`).
#' @param custom_rules Optional list of additional rules -- each element a
#'   list with `id`, `pattern`, `family`, `message`, `suggest`, and
#'   optionally `raw = TRUE` to match the pattern against the line before
#'   string literals are blanked (for a rule that looks inside a string, such
#'   as a URL). The comment is still removed first, from the first `#` on,
#'   even a `#` inside a string, so a match after such a `#` is missed.
#'   Merged with the built-in registry.
#' @param error_on_violation Logical. If `TRUE`, `stop()` after reporting
#'   when any `family == "io"` or `"api"` violation is found (useful in CI).
#'   The message counts those only.
#'   Default `FALSE`.
#' @param verbose Logical or `NULL`. Print a formatted summary. `NULL` (default)
#'   inherits `getOption("dw.verbose", TRUE)`, which [dw_verbosity()] sets;
#'   `TRUE`/`FALSE` overrides it for this call.
#' @param debug Logical or NULL. Print internal diagnostics (file count,
#'   rule count, per-family violation tallies). `NULL` (default) inherits
#'   `options(dw.debug)`. `TRUE` implies `verbose`. See [dw_verbosity()].
#'
#' @return A data frame with columns `file`, `line`, `rule`, `family`,
#'   `message`, `suggest`, `snippet`. Empty data frame if clean.
#'
#' @examples
#' # Audit a folder of scripts for reads and writes that bypass the toolkit
#' d <- tempfile("scripts_")
#' dir.create(d)
#' writeLines(c("library(readr)", "x <- read_csv(\"a.csv\")"), file.path(d, "run.R"))
#' res <- dw_test_scripts(d, verbose = FALSE)
#' res[, c("line", "rule")]
#'
#' \dontrun{
#' # CI mode: stop with a non-zero exit if any violation is found
#' dw_test_scripts("01_dw_prep/012_codes", error_on_violation = TRUE)
#' }
#' @seealso [dw_profile_review()] for the profile-level audit; [dw_save()] /
#'   [dw_use()] and [dw_api_fetch()] (the toolkit functions whose direct
#'   bypasses this auditor catches).
#' @family audit
#' @export
dw_test_scripts <- function(path,
                         pattern = "\\.R$",
                         recursive = TRUE,
                         ignore_files = c("dw_io.R", "dw_api.R",
                                          "cso_toolkit_sync.R",
                                          "profile_helpers.R",
                                          "test_scripts.R"),
                         ignore_dirs = c(".git", "renv", "packrat",
                                         "node_modules", ".Rproj.user"),
                         custom_rules = NULL,
                         error_on_violation = FALSE,
                         verbose = NULL,
                         debug = NULL) {
  if (!file.exists(path)) {
    stop(sprintf(
      "[cso_toolkit.dw_test_scripts] Path not found: %s\n  Fix: pass an existing file or directory. Relative paths resolve against %s.",
      path, getwd()
    ), call. = FALSE)
  }

  vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
  .dw_msg("dw_test_scripts", "auditing scripts under ", path, v = v)
  .dw_dbg("dw_test_scripts", "pattern=", pattern, " recursive=", recursive,
          " custom_rules=", length(if (is.null(custom_rules)) list() else custom_rules), d = d)

  # A custom rule lacking a key failed inside grepl() without the envelope;
  # refuse it up front, as Python does.
  rule_keys <- c("id", "family", "pattern", "message", "suggest")
  for (r in custom_rules) {
    missing_keys <- setdiff(rule_keys, names(r))
    if (length(missing_keys) > 0) {
      stop(sprintf(
        "[cso_toolkit.dw_test_scripts] A custom rule lacks %s.\n  Why: every rule needs %s.\n  Fix: pass custom_rules = list(list(id = ..., family = ..., pattern = ..., message = ..., suggest = ...)).",
        paste(missing_keys, collapse = ", "), paste(rule_keys, collapse = ", ")
      ), call. = FALSE)
    }
  }

  files <- if (dir.exists(path)) {
    # Match ignore_dirs against the folders below `path` only: matching the
    # whole path skipped every file of a project that sits under a folder
    # named, say, renv.
    rel <- list.files(path, pattern = pattern, recursive = recursive,
                      full.names = FALSE, ignore.case = TRUE)
    keep <- vapply(rel, function(f) {
      if (basename(f) %in% ignore_files) return(FALSE)
      parts <- strsplit(dirname(f), "[/\\\\]")[[1]]
      !any(parts %in% ignore_dirs)
    }, logical(1), USE.NAMES = FALSE)
    file.path(path, rel[keep])
  } else {
    path
  }

  rules <- c(.cso_test_rules, if (is.null(custom_rules)) list() else custom_rules)
  .dw_dbg("dw_test_scripts", "files=", length(files), " rules=", length(rules), d = d)

  violations <- vector("list", 0)

  for (f in files) {
    lines <- tryCatch(readLines(f, warn = FALSE),
                      error = function(e) character(0))
    if (length(lines) == 0) next

    for (i in seq_along(lines)) {
      raw <- lines[i]
      # Strip strings + trailing comment for matching. A `cso-allow` counts
      # in the comment only, not inside a string literal.
      no_str <- gsub("\"[^\"]*\"|'[^']*'", "\"\"", raw, perl = TRUE)
      allow_match <- regmatches(no_str, regexpr("#\\s*cso-allow:\\s*([A-Za-z0-9_-]+(?:\\s*,\\s*[A-Za-z0-9_-]+)*)",
                                                 no_str, perl = TRUE))
      allowed_ids <- if (length(allow_match) && nchar(allow_match)) {
        ids_str <- sub("^#\\s*cso-allow:\\s*", "", allow_match, perl = TRUE)
        trimws(strsplit(ids_str, ",")[[1]])
      } else character(0)
      no_comment <- sub("#.*$", "", no_str)
      raw_no_comment <- sub("#.*$", "", raw)

      for (rule in rules) {
        if (rule$id %in% allowed_ids || .cso_test_exempt(rule, f)) next
        target <- if (isTRUE(rule$raw)) raw_no_comment else no_comment
        if (grepl(rule$pattern, target, perl = TRUE)) {
          violations[[length(violations) + 1]] <- data.frame(
            file    = f,
            line    = i,
            rule    = rule$id,
            family  = rule$family,
            message = rule$message,
            suggest = rule$suggest,
            snippet = trimws(raw),
            stringsAsFactors = FALSE
          )
        }
      }
    }
  }

  out <- if (length(violations) > 0) {
    do.call(rbind, violations)
  } else {
    data.frame(file = character(0), line = integer(0), rule = character(0),
               family = character(0), message = character(0),
               suggest = character(0), snippet = character(0),
               stringsAsFactors = FALSE)
  }

  if (isTRUE(v)) {
    cat("\ncso-toolkit contract audit\n")
    cat(strrep("-", 72), "\n", sep = "")
    cat("Files scanned : ", length(files), "\n", sep = "")
    cat("Violations    : ", nrow(out), "\n", sep = "")
    if (nrow(out) > 0) {
      cat("\n")
      for (i in seq_len(nrow(out))) {
        cat(sprintf("[%s] %s:%d\n  %s\n  > %s\n  -> %s\n\n",
                    out$rule[i], out$file[i], out$line[i],
                    out$message[i], out$snippet[i], out$suggest[i]))
      }
    } else {
      cat("[OK] Clean.\n")
    }
    cat(strrep("-", 72), "\n", sep = "")
  }

  if (isTRUE(error_on_violation) &&
      any(out$family %in% c("io", "api"))) {
    failing <- out[out$family %in% c("io", "api"), , drop = FALSE]   # an advisory rule does not count
    n_files <- length(unique(failing$file))
    offenders <- utils::head(unique(failing$file), 5)
    more <- if (n_files > 5) sprintf(" (and %d more)", n_files - 5) else ""
    stop(sprintf(
      "[cso_toolkit.dw_test_scripts] Contract audit failed: %d io/api violation(s) across %d file(s).\n  Offending files%s:\n    %s\n  Fix: replace raw IO / HTTP calls with their cso-toolkit equivalents (`dw_save` / `dw_use` / `dw_api_fetch`). For the rare legitimate exceptions, append `# cso-allow: <rule-id>` to the offending line.",
      nrow(failing), n_files, more,
      paste(offenders, collapse = "\n    ")
    ), call. = FALSE)
  }

  .dw_msg("dw_test_scripts", "done: ", nrow(out), " violation(s) across ",
          length(unique(out$file)), " file(s)", v = v)
  .dw_dbg("dw_test_scripts", "by family: io=", sum(out$family == "io"),
          " api=", sum(out$family == "api"), d = d)

  invisible(out)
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
test_scripts <- function(...) .dw_defunct("test_scripts", "dw_test_scripts")
