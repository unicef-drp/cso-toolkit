#' Stop a reviewer session before a live API call
#'
#' A reviewer reruns a pipeline from the producer's frozen caches, so a
#' script that is about to reach a live API calls `dw_require_no_api()`
#' first. In a reviewer session (`dw_mode` is `"reviewer"`) it stops with
#' the toolkit's error envelope; in any other session, a producer's or one
#' with no mode set, it returns and the script goes on. [dw_api_fetch()]
#' makes the same check itself; this is for a network call the toolkit does
#' not make, such as a direct download. Same behaviour as the Stata command
#' `dw_require_no_api` and Python's `dw_require_no_api()`.
#'
#' A profile written by [dw_profile_create()] defines its own
#' `dw_require_no_api(context = NULL)` for sessions that do not load the
#' package; it does the same.
#'
#' @param context Optional. Where the call is made, such as
#'   `"ed/06_pull_uis"`; shown in the error.
#' @return Invisibly, a list: `dw_mode` (the session's mode, `""` if none)
#'   and `context`.
#' @examples
#' # In a producer session the call returns and the script goes on
#' old <- if (exists("dw_mode", envir = globalenv())) get("dw_mode", envir = globalenv())
#' assign("dw_mode", "producer", envir = globalenv())
#' dw_require_no_api(context = "xx/01_pull")
#' # In a reviewer session it stops
#' assign("dw_mode", "reviewer", envir = globalenv())
#' try(dw_require_no_api(context = "xx/01_pull"))
#' if (is.null(old)) rm("dw_mode", envir = globalenv()) else assign("dw_mode", old, envir = globalenv())
#' @concept api
#' @export
dw_require_no_api <- function(context = NULL) {
	mode <- .try_get("dw_mode")
	mode <- if (is.null(mode) || length(mode) != 1L || is.na(mode)) "" else as.character(mode)
	if (identical(mode, "reviewer")) {
		ctx <- if (!is.null(context) && nzchar(context)) paste0(" (context: ", context, ")") else ""
		stop(paste0(
			"[cso_toolkit.dw_require_no_api] Reviewer mode forbids live API calls", ctx, ".\n",
			"  Why: reviewer sessions must read frozen producer caches to preserve vintage permanence; any live API call breaks provenance.\n",
			"  Fix: switch the call to dw_use() against the frozen cache, or re-run in producer mode."),
			call. = FALSE)
	}
	invisible(list(dw_mode = mode, context = context))
}
