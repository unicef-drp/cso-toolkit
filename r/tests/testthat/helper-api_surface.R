# The R part of the API-surface lock: every exported function and its
# arguments, with their defaults, as test-api_surface.R compares them with
# tests/testthat/fixtures/expected/api_surface.json.
# tools/api_surface.py sources this file to write the "r" section, so the
# test and the writer read the signatures the same way.
# Mirror: api_surface_python() in python/tests/cso_test_helpers.py.

#' One function's arguments as text
#'
#' `"x"` for an argument with no default, `"path = NULL"` for one with a
#' default (deparsed on one line), `"..."` for dots.
#' @noRd
api_surface_args <- function(f) {
	fm <- formals(f)
	vapply(names(fm), function(a) {
		if (identical(fm[[a]], quote(expr = ))) return(a)
		paste0(a, " = ", paste(deparse(fm[[a]], width.cutoff = 500L), collapse = " "))
	}, character(1), USE.NAMES = FALSE)
}

#' Every export of a namespace and its arguments, sorted by name
#' @noRd
api_surface_r <- function(ns = asNamespace("csotoolkit")) {
	ex <- sort(getNamespaceExports(ns))
	stats::setNames(lapply(ex, function(e) api_surface_args(get(e, envir = ns))), ex)
}

#' What differs between two surfaces, one line each
#'
#' `have` is the live surface, `want` the one in the file. Both are named
#' lists of character vectors.
#' @noRd
api_surface_diff <- function(have, want) {
	out <- character(0)
	for (f in setdiff(names(have), names(want))) {
		out <- c(out, sprintf("new export, not in the file: %s(%s)", f, paste(have[[f]], collapse = ", ")))
	}
	for (f in setdiff(names(want), names(have))) {
		out <- c(out, sprintf("in the file, no longer exported: %s", f))
	}
	for (f in intersect(names(have), names(want))) {
		if (!identical(have[[f]], want[[f]])) {
			out <- c(out, sprintf("%s: the file has (%s), the code has (%s)", f,
			                      paste(want[[f]], collapse = ", "), paste(have[[f]], collapse = ", ")))
		}
	}
	out
}
