#' Stop before a live API call unless this is a producer's session
#'
#' A reviewer reruns a pipeline from the producer's frozen fetches, so a
#' script that is about to reach a live API calls `dw_require_no_api()`
#' first. It returns, and the script goes on, only in a session that may call
#' an API: `dw_mode` is `"producer"` and `dw_apis_allowed` is `TRUE`, as the
#' profile sets them. In any other session it stops with the toolkit's error
#' envelope: a reviewer's, one with no mode set, and one where a script
#' switched live calls off with `dw_apis_allowed <- FALSE`.
#'
#' [dw_api_fetch()] follows the same rule when it is about to call an API; this
#' is for a network call the toolkit does not make, such as a direct download.
#' Same behaviour as the Stata command `dw_require_no_api` and Python's
#' `dw_require_no_api()`.
#'
#' A profile written by [dw_profile_create()] defines its own
#' `dw_require_no_api(context = NULL)` for sessions that do not load the
#' package. It stops a reviewer's session.
#'
#' @param context Optional. Where the call is made, such as
#'   `"ed/06_pull_uis"`; shown in the error.
#' @return Invisibly, a list: `dw_mode` (`"producer"`) and `context`.
#' @examples
#' # In a producer session the call returns and the script goes on
#' old <- mget(c("dw_mode", "dw_apis_allowed"), envir = globalenv(), ifnotfound = list(NULL))
#' assign("dw_mode", "producer", envir = globalenv())
#' assign("dw_apis_allowed", TRUE, envir = globalenv())
#' dw_require_no_api(context = "xx/01_pull")
#' # In a reviewer session it stops
#' assign("dw_mode", "reviewer", envir = globalenv())
#' try(dw_require_no_api(context = "xx/01_pull"))
#' for (k in names(old)) {
#'   if (is.null(old[[k]])) rm(list = k, envir = globalenv())
#'   else assign(k, old[[k]], envir = globalenv())
#' }
#' @concept api
#' @export
dw_require_no_api <- function(context = NULL) {
	refusal <- .dw_live_refusal()
	mode <- .dw_mode("dw_require_no_api")
	if (!is.null(refusal)) {
		ctx <- if (!is.null(context) && nzchar(context)) paste0(" (context: ", context, ")") else ""
		.dw_stop("NETWORK_NOT_ALLOWED", paste0(
			"[cso_toolkit.dw_require_no_api] ", refusal, " forbids live API calls", ctx, ".\n",
			if (identical(mode, "reviewer"))
				paste0("  Why: reviewer sessions must read frozen producer caches to preserve vintage permanence; any live API call breaks provenance.\n",
				       "  Fix: switch the call to dw_use() against the frozen cache, or re-run in producer mode.")
			else
				paste0("  Why: a live call needs a producer's session: dw_mode is producer and dw_apis_allowed is TRUE.\n",
				       "  Fix: run the profile, which sets both; or read a frozen copy with dw_api_fetch() or dw_use().")))
	}
	invisible(list(dw_mode = mode, context = context))
}
