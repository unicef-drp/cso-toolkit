# The API-surface lock: the exported functions, their arguments and their
# defaults must match tests/testthat/fixtures/expected/api_surface.json
# (copied from conformance/fixtures/expected/). A change to a signature is
# then a change to that file too, and shows in review.
# Mirror: python/tests/test_api_surface.py; Stata's part is checked by
# tools/test_api_surface_stata.py.

surface_file <- function() {
	jsonlite::fromJSON(fixture_path("expected", "api_surface.json"), simplifyVector = FALSE)
}

as_surface <- function(section) lapply(section, function(args) as.character(unlist(args)))

test_that("every export, argument and default matches the API-surface file", {
	# covr instruments the branches of a default such as dw_run()'s
	# `on_error = if (interactive()) "stop" else "continue"`, so under coverage
	# the deparsed default is covr's code, not ours. The lock runs in every
	# R CMD check job; the coverage job only measures.
	skip_on_covr()
	diff <- api_surface_diff(api_surface_r(), as_surface(surface_file()$r))
	expect(length(diff) == 0, paste0(
		"The R API differs from conformance/fixtures/expected/api_surface.json:\n  ",
		paste(diff, collapse = "\n  "),
		"\nIf the change is meant, run python tools/api_surface.py --write and say so in NEWS."))
})

test_that("the lock notices an added, a removed and a changed argument", {
	want <- list(f = c("x", "y = 1"), g = "z")
	expect_length(api_surface_diff(want, want), 0)
	d <- api_surface_diff(list(f = c("x", "y = 2"), h = character(0)), want)
	expect_true(any(grepl("^f: the file has \\(x, y = 1\\), the code has \\(x, y = 2\\)$", d)))
	expect_true(any(grepl("^new export, not in the file: h\\(\\)$", d)))
	expect_true(any(grepl("^in the file, no longer exported: g$", d)))
})

test_that("an argument with no default, a default and dots are written apart", {
	expect_identical(api_surface_args(function(x, path = NULL, kind = c("a", "b"), ...) NULL),
	                 c("x", "path = NULL", "kind = c(\"a\", \"b\")", "..."))
})

test_that("the dw_ aliases have the same arguments as the functions they alias", {
	s <- as_surface(surface_file()$r)
	pairs <- names(s)[startsWith(names(s), "dw_") & sub("^dw_", "", names(s)) %in% names(s)]
	expect_gt(length(pairs), 0)
	for (a in pairs) expect_identical(s[[a]], s[[sub("^dw_", "", a)]], info = a)
})
