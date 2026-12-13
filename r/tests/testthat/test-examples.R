# Every exported function is shown in use by an example that runs
# (QA plan, section 5.5). R CMD check runs the examples; this test checks
# that each export has one, outside \dontrun{}. Mirror:
# python/tests/test_examples.py.

# Need the network or a checkout of the toolkit: shown in \dontrun{} only.
.examples_network_only <- c("cso_toolkit_diff", "cso_toolkit_pull",
                            "cso_toolkit_sync", "cso_toolkit_update",
                            # deprecated name, shown with its replacement
                            "dw_regions")

.examples_rd_db <- function() {
  src <- testthat::test_path("..", "..")
  if (dir.exists(file.path(src, "man"))) tools::Rd_db(dir = src) else tools::Rd_db("csotoolkit")
}

.examples_runnable_lines <- function(rd) {
  out <- tempfile(fileext = ".R")
  on.exit(unlink(out))
  tools::Rd2ex(rd, out, commentDontrun = TRUE)
  if (!file.exists(out)) return(character())
  l <- trimws(readLines(out, warn = FALSE))
  l[nzchar(l) & !startsWith(l, "#")]
}

test_that("every export has an example that runs outside \\dontrun{}", {
  db <- .examples_rd_db()
  aliases <- lapply(db, function(rd) {
    a <- Filter(function(x) identical(attr(x, "Rd_tag"), "\\alias"), rd)
    vapply(a, function(x) as.character(x[[1]]), "")
  })
  exports <- sort(getNamespaceExports("csotoolkit"))
  exports <- exports[vapply(exports, function(n) is.function(getExportedValue("csotoolkit", n)), TRUE)]
  # Old names of renamed functions (?csotoolkit-deprecated): shown by their
  # new names' examples.
  deprecated <- aliases[["csotoolkit-deprecated.Rd"]]
  missing <- character()
  for (n in setdiff(exports, c(.examples_network_only, deprecated))) {
    hit <- names(aliases)[vapply(aliases, function(a) n %in% a, TRUE)]
    if (length(hit) == 0 || length(.examples_runnable_lines(db[[hit[1]]])) == 0) missing <- c(missing, n)
  }
  expect_identical(missing, character())
})
