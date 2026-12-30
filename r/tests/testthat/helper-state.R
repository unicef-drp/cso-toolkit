# Shared fixtures for the testthat suite.
#
# Session-level state in cso-toolkit lives as bindings in .GlobalEnv
# (set by the consumer's profile_<repo>.R at session start).  Tests
# need to (a) set known values before exercising a helper and
# (b) restore the previous state afterwards so test order is
# irrelevant.

# Globals the toolkit reads via `.try_get()` — kept in sync with the
# Python `_state._PUBLIC_KEYS`.
.STATE_KEYS <- c(
  "teamsWrkData", "teamsRawData", "dwMetaData",
  "teamsFolder", "teamsFolderCanonical",
  "teamsWrkDataCanonical", "teamsRawDataCanonical",
  "dw_mode", "dw_apis_allowed", "dw_autostage",
  "dwZDrive", "dw_z_available",
  "dwFunct", "dw_fetch_max_age", "dw_fetch_max_spread",
  "dw_url_allowlist", "dw_frozen_root", "githubFolder",
  "dw_record_reads",
  # Collaboration model (cso_project.yml), resolved once per session by
  # dw_collaboration(); dw_session_start dates the concurrent-write guard.
  "dw_collaboration_model", "dw_project_file", "dw_session_start",
  "rootFolder",
  # v0.4.4+: session-scoped sentinel for the once-per-session
  # frozen-root fallback notice. Kept in the state-reset list so
  # consecutive tests don't pollute each other when exercising the
  # `.dw_frozen_root_notify_once()` path.
  ".__cso_toolkit_frozen_root_notified__"
)

#' Snapshot current globals, assign new values, restore on test exit
#'
#' Used inside a `test_that()` block.  Pass keyword args matching the
#' state keys; the named globals are set in `.GlobalEnv` for the
#' duration of the test and restored on exit.  Unknown keys raise
#' immediately so typos surface.
local_state <- function(..., .frame = parent.frame()) {
  new <- list(...)
  unknown <- setdiff(names(new), .STATE_KEYS)
  if (length(unknown) > 0) {
    stop("local_state(): unknown state keys: ",
         paste(unknown, collapse = ", "), call. = FALSE)
  }
  # Snapshot current bindings (and whether they existed at all)
  snapshot <- lapply(.STATE_KEYS, function(k) {
    list(existed = exists(k, envir = .GlobalEnv, inherits = FALSE),
         value = if (exists(k, envir = .GlobalEnv, inherits = FALSE))
                   get(k, envir = .GlobalEnv) else NULL)
  })
  names(snapshot) <- .STATE_KEYS

  # Apply new bindings
  for (k in names(new)) {
    assign(k, new[[k]], envir = .GlobalEnv)
  }

  # Restore on exit of the calling test_that() frame
  withr::defer(
    {
      for (k in .STATE_KEYS) {
        snap <- snapshot[[k]]
        if (snap$existed) {
          assign(k, snap$value, envir = .GlobalEnv)
        } else if (exists(k, envir = .GlobalEnv, inherits = FALSE)) {
          rm(list = k, envir = .GlobalEnv)
        }
      }
    },
    envir = .frame
  )
  invisible(NULL)
}

#' Create a temp dir that is cleaned up at the end of the calling test
local_tempdir <- function(.frame = parent.frame()) {
  d <- tempfile("cso_test_")
  dir.create(d, recursive = TRUE)
  withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = .frame)
  d
}

#' Pattern that matches the cso-toolkit three-part error envelope
#' (allow `:suffix` as in `[cso_toolkit.dw_use:remote]`)
.envelope_pattern <- "^\\[cso_toolkit\\.[A-Za-z0-9_.]+([:/][A-Za-z_]+)?\\]"

#' Assert a message follows the WHAT/Why/Fix envelope.
expect_envelope <- function(message, function_name = NULL) {
  if (inherits(message, "condition")) {
    message <- conditionMessage(message)
  }
  testthat::expect_match(
    message, .envelope_pattern,
    info = paste0("expected `[cso_toolkit.<func>]` prefix; got: ",
                  substr(message, 1, 120))
  )
  testthat::expect_match(
    message, "Fix:",
    info = paste0("expected `Fix:` guidance; got: ",
                  substr(message, 1, 200))
  )
  if (!is.null(function_name)) {
    # function_name may contain a literal `:` (e.g. `dw_use:remote`) —
    # treat ANY non-alnum char as a regex metacharacter and escape it.
    fn_pat <- gsub("([^A-Za-z0-9_])", "\\\\\\1", function_name)
    testthat::expect_match(
      message,
      paste0("\\[cso_toolkit\\.", fn_pat, "\\]"),
      info = paste0("expected envelope for `", function_name,
                    "`; got: ", substr(message, 1, 120))
    )
  }
  invisible(TRUE)
}

#' What a mocked `httr::content()` returns, as httr would: the bytes for
#' `as = "raw"`, the text otherwise. A raw `body` stands for bytes off the
#' wire; asked for text, it gives `NA` when they are not valid UTF-8, as
#' `httr::content(as = "text", encoding = "UTF-8")` does.
mock_content_value <- function(body, as = NULL) {
  if (identical(as, "raw")) {
    return(if (is.character(body)) charToRaw(enc2utf8(body)) else body)
  }
  if (is.raw(body)) {
    txt <- rawToChar(body)
    return(if (validUTF8(txt)) txt else NA_character_)
  }
  body
}

#' A project with a file and its record in the deposit and on Z:
publish_project <- function(env = parent.frame()) {
	d <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
	wrk <- "teams/01/wrk"
	for (f in c(file.path(wrk, "s1/sub"), "z/01/wrk", "sand/wrk/s1/sub", "teams/01/raw")) dir.create(file.path(d, f), recursive = TRUE)
	local_state(dw_mode = "producer", teamsFolder = file.path(d, "teams"), teamsFolderCanonical = file.path(d, "teams"),
	            teamsWrkData = file.path(d, wrk), teamsWrkDataCanonical = file.path(d, wrk),
	            teamsRawData = file.path(d, "teams/01/raw"), teamsRawDataCanonical = file.path(d, "teams/01/raw"),
	            dwZDrive = file.path(d, "z"), dw_z_available = TRUE, .frame = env)
	assign("dw_records_dir", file.path(d, "records"), envir = .GlobalEnv)
	withr::defer(rm("dw_records_dir", envir = .GlobalEnv), envir = env)
	x <- file.path(d, wrk, "s1/sub/x.csv")
	suppressMessages(dw_save(data.frame(v = 1L), x))
	list(dir = d, teams = x, z = file.path(d, "z/01/wrk/s1/sub/x.csv"),
	     record = file.path(d, "records/s1/publish/sub/x.csv.json"), report = file.path(d, "records/s1/report_publisher.md"))
}
