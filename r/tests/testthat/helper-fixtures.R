# The shared test fixtures: conformance/fixtures/ at the repository root,
# copied byte for byte to tests/testthat/fixtures/ by tools/sync_fixtures.py,
# because R CMD check runs these tests without the rest of the repository.
# conformance/fixtures/manifest.json says what each file is for.
# Mirror: python/tests/cso_test_helpers.py (fixture_path), stata/tests/_helpers.do
# ($cso_fixtures).

#' Path to a shared fixture
#'
#' A missing fixture is an error, never a skip: a test that cannot find its
#' input must fail, or a deleted fixture would pass silently.
#' @noRd
fixture_path <- function(...) {
	p <- testthat::test_path("fixtures", ...)
	if (!file.exists(p)) {
		stop("fixture not found: ", file.path(...),
		     " (the copy in tests/testthat/fixtures/ comes from conformance/fixtures/; ",
		     "run python tools/sync_fixtures.py)", call. = FALSE)
	}
	p
}

#' The bytes of a shared fixture
#' @noRd
fixture_bytes <- function(...) {
	p <- fixture_path(...)
	readBin(p, "raw", file.size(p))
}

#' The text of a shared fixture, as written (no line-ending conversion)
#' @noRd
fixture_text <- function(...) rawToChar(fixture_bytes(...))
