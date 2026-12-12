# git for the tests: one wrapper, sourced by testthat before every test file.
# Mirror: python/tests/cso_test_helpers.py (git).

#' Run git in a test repository
#'
#' Runs `git -C <d> <...>` with a fixed identity (test, test@example.org)
#' and no line-ending conversion, so a test's commits are the same on every
#' machine. Stops with git's output when git fails; returns its output lines
#' otherwise. system2() does not quote, so quote any argument with spaces
#' or shell characters with shQuote().
#' @noRd
test_git <- function(d, ...) {
	out <- suppressWarnings(system2("git", c("-C", shQuote(d), "-c", "user.name=test",
	                                         "-c", "user.email=test@example.org",
	                                         "-c", "core.autocrlf=false", ...),
	                                stdout = TRUE, stderr = TRUE))
	if ((attr(out, "status") %||% 0L) != 0L) stop(paste(out, collapse = "\n"))
	out
}
