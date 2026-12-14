# Line coverage of the R package by its own tests, for tools/coverage_gate.py.
#   Rscript tools/coverage.R <package dir> <out.json>
# Needs covr. covr installs the package in a temporary library and runs
# tests/testthat there, so a test that skips here is not counted. The package
# dir must sit in the repository (r/), whose root the script passes on.
# Writes {"language": "r", "percent": <total>, "files": {<file>: <percent>}},
# percentages of source lines run at least once, as covr::percent_coverage().
args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("usage: Rscript tools/coverage.R <package dir> <out.json>", call. = FALSE)
}
# Tests that compare with files at the repository root (templates/) find it
# through CSO_TOOLKIT_ROOT, since covr runs them outside the repository.
if (!nzchar(Sys.getenv("CSO_TOOLKIT_ROOT"))) {
  Sys.setenv(CSO_TOOLKIT_ROOT = normalizePath(file.path(args[[1]], ".."), winslash = "/"))
}
cv <- covr::package_coverage(args[[1]], type = "tests", quiet = TRUE)
lines <- covr::tally_coverage(cv, by = "line")
by_file <- split(lines$value > 0, lines$filename)
files <- lapply(by_file, function(hit) round(100 * mean(hit), 2))
out <- list(
  language = "r",
  percent = round(covr::percent_coverage(cv, by = "line"), 2),
  files = files
)
jsonlite::write_json(out, args[[2]], auto_unbox = TRUE, pretty = TRUE)
cat(sprintf("R line coverage: %.2f%%\n", out$percent))
