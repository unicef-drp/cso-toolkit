# The arguments renamed in v0.21.0 (#307, #615): a call that uses an old name
# stops and gives the new one, before anything is read or written. A reviewer
# session does not replace data. Mirror: python/tests/test_renamed_args.py.

.old_calls <- list(
  list("dw_api_fetch", "cache_key", "fetch_key", quote(dw_api_fetch("csv", cache_key = "k"))),
  list("dw_api_fetch", "refresh", "overwrite", quote(dw_api_fetch("csv", "k", refresh = TRUE))),
  list("dw_pop", "cache_key", "fetch_key", quote(dw_pop(cache_key = "k"))),
  list("dw_pop", "refresh", "overwrite", quote(dw_pop(refresh = FALSE))),
  list("dw_groupings", "refresh", "overwrite", quote(dw_groupings(refresh = TRUE))),
  list("dw_aggregate_groupings", "refresh_metadata", "overwrite",
       quote(dw_aggregate_groupings(data.frame(), "v", refresh_metadata = TRUE))),
  list("dw_download_raw", "replace", "overwrite", quote(dw_download_raw("u", "p", replace = TRUE))),
  list("dw_download_files", "replace", "overwrite", quote(dw_download_files(data.frame(), "s", replace = "k"))),
  list("dw_collaboration", "refresh", "reload", quote(dw_collaboration(refresh = TRUE))))

test_that("an argument's old name stops with the new one", {
  for (x in .old_calls) {
    err <- expect_error(eval(x[[4]]), class = "defunctError", label = deparse(x[[4]]))
    expect_identical(conditionMessage(err),
                     sprintf("[cso_toolkit.%s] ARGUMENT_RENAMED: `%s` was renamed `%s` in v0.21.0.\n  Fix: write `%s =` in place of `%s =`.",
                             x[[1]], x[[2]], x[[3]], x[[3]], x[[2]]))
  }
  # Two old names in one call: both are named.
  err <- expect_error(dw_api_fetch("csv", cache_key = "k", refresh = TRUE), class = "defunctError")
  expect_match(conditionMessage(err), "`cache_key` was renamed `fetch_key` and `refresh` was renamed `overwrite` in v0.21.0",
               fixed = TRUE)
})

test_that("a reviewer session does not replace data", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "reviewer", dw_apis_allowed = FALSE, teamsRawData = d, teamsRawDataCanonical = d,
              dw_url_allowlist = "^file://")
  dir.create(file.path(d, "_apis", "csv"), recursive = TRUE)
  writeLines(c("a", "1"), file.path(d, "_apis", "csv", "k.csv"))
  files <- data.frame(key = "k", url = "file:///x.csv.gz", rel_path = "x.csv.gz")
  calls <- list(
    list("dw_api_fetch", quote(dw_api_fetch("csv", "k", overwrite = TRUE))),
    list("dw_pop", quote(dw_pop(overwrite = TRUE))),
    list("dw_groupings", quote(dw_groupings(overwrite = TRUE))),
    list("dw_aggregate_groupings", quote(dw_aggregate_groupings(data.frame(), "v", overwrite = TRUE))),
    list("dw_download_raw", quote(dw_download_raw("file:///x.csv.gz", "x.csv.gz", overwrite = TRUE))),
    list("dw_download_files", quote(dw_download_files(files, "s", overwrite = "k"))))
  for (x in calls) {
    err <- expect_error(eval(x[[2]]), "A reviewer session does not replace", fixed = TRUE, label = x[[1]])
    expect_envelope(err, x[[1]])
  }
  # Without overwrite the same session reads the frozen copy.
  expect_identical(nrow(dw_api_fetch("csv", "k", verbose = FALSE)), 1L)
})
