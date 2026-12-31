# The block `places` of cso_project.yml: where each folder's original is kept.
# The parity case places_setting compares the three languages on 27 settings;
# here is what the message says, Windows line endings, and the project call.
# Mirrors: python/tests/test_places_setting.py, stata/tests/test_places_setting.do.

skip_if_not_installed("yaml")

project <- function(lines, eol = "\n", env = parent.frame()) {
	f <- file.path(withr::local_tempdir(.local_envir = env), "cso_project.yml")
	writeBin(charToRaw(paste0(paste(c("schema: cso_project/1", "collaboration: single-producer", lines), collapse = eol), eol)), f)
	f
}
good <- c("places:", "  default: repo", "  repo_raw: 01/raw", "  repo_wrk: 01/wrk", "  raw/big: teams")

test_that("Windows line endings read the same", {
	a <- .dw_read_project(project(good))$places
	expect_identical(.dw_read_project(project(good, "\r\n"))$places, a)
	expect_identical(.dw_home_of("raw/big/a.csv", a), "teams")
	expect_identical(.dw_home_of("raw/bigger/a.csv", a), "repo")
})

test_that("a mistake names the file, the mistake and the fix", {
	f <- project(c(good, "  wrk/ed: sharepoint"))
	e <- tryCatch(.dw_read_project(f), error = conditionMessage)
	for (part in c("[cso_toolkit.places]", "cso_project.yml", "`wrk/ed: sharepoint` is not a home", "Fix: use repo, teams or z.")) {
		expect_match(e, part, fixed = TRUE)
	}
})

test_that("a project without the block has no places", {
	p <- .dw_read_project(project(character(0)))$places
	expect_null(p)
	expect_identical(.dw_home_of("raw/big/a.csv", p), NA_character_)
})
