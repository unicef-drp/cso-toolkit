# dw_api_fetch(): `...` comes straight after `fetch_key`, so R takes the
# optional arguments only when they are named in full (#606). Before
# v0.20.1 they came before `...`, and R's matching by abbreviation took
# `ref = "<sha>"` for `refresh` (now `overwrite`): the ref never reached the github_raw
# fetcher, the default branch was fetched, and the record held no ref.
# The fetchers are stubbed: nothing goes to the network.

test_that("`...` follows fetch_key, ahead of every optional argument", {
  expect_identical(
    names(formals(dw_api_fetch)),
    c("api", "fetch_key", "...", "overwrite", "ext", "ignore_args", "fetched_at", "fetch", "request", "metadata", "takeover",
      "verbose", "debug"))
})

test_that("ref reaches the github_raw fetcher and the record, and is not read as overwrite", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  seen <- NULL
  local_mocked_bindings(.api_fetch_github_raw = function(owner_repo, ref = "main",
                                                         path = NULL, ...) {
    seen <<- list(owner_repo = owner_repo, ref = ref, path = path)
    data.frame(a = 1:2)
  })
  dw_api_fetch(api = "github_raw", fetch_key = "k", owner_repo = "o/r",
               ref = "0a1b2c3", path = "d/x.csv", verbose = FALSE)
  expect_identical(seen$ref, "0a1b2c3")
  expect_identical(seen$owner_repo, "o/r")
  expect_identical(seen$path, "d/x.csv")
  sidecar <- list.files(file.path(d, "_apis", "github_raw"),
                        pattern = "^k\\..*\\.provenance\\.json$", full.names = TRUE)
  expect_length(sidecar, 1)
  meta <- jsonlite::read_json(sidecar)$metadata
  expect_identical(meta$fetch_args$ref, "0a1b2c3")
  expect_false(meta$refresh_flag)
})

test_that("an argument that abbreviates an optional one goes to the fetcher", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  got <- NULL
  local_mocked_bindings(.api_fetch_csv = function(...) {
    got <<- list(...)
    data.frame(a = 1:2)
  })
  dw_api_fetch("csv", fetch_key = "k", url = "https://example.org/x.csv",
               ref = "r", ex = "e", meta = "m", take = "t", verb = "v", deb = "d",
               verbose = FALSE)
  expect_setequal(names(got), c("url", "ref", "ex", "meta", "take", "verb", "deb"))
  expect_identical(got$ref, "r")
  # None of them was taken for ext: the copy has the csv default.
  expect_true(file.exists(file.path(d, "_apis", "csv", "k.csv")))
  meta <- jsonlite::read_json(file.path(d, "_apis", "csv", "k.csv.provenance.json"))$metadata
  expect_false(meta$refresh_flag)
  expect_null(meta$m)
})

test_that("the optional arguments still work when named in full", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  calls <- 0L
  local_mocked_bindings(.api_fetch_csv = function(...) {
    calls <<- calls + 1L
    data.frame(a = calls)
  })
  dw_api_fetch("csv", fetch_key = "k", url = "https://example.org/x.csv", verbose = FALSE)
  dw_api_fetch("csv", fetch_key = "k", url = "https://example.org/x.csv", verbose = FALSE)
  expect_identical(calls, 1L)
  dw_api_fetch("csv", fetch_key = "k", url = "https://example.org/x.csv",
               overwrite = TRUE, metadata = list(note = "kept"), verbose = FALSE)
  expect_identical(calls, 2L)
  meta <- jsonlite::read_json(file.path(d, "_apis", "csv", "k.csv.provenance.json"))$metadata
  expect_true(meta$refresh_flag)
  expect_identical(meta$note, "kept")
})

test_that("an unnamed argument after fetch_key stops, before any fetch", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  local_mocked_bindings(.api_fetch_csv = function(...) stop("the fetcher was called"))
  err <- tryCatch(dw_api_fetch("csv", "k", TRUE, url = "https://example.org/x.csv"),
                  error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_api_fetch")
  expect_match(conditionMessage(err), "1 argument(s) after `fetch_key` have no name", fixed = TRUE)
  expect_match(conditionMessage(err), "overwrite = TRUE", fixed = TRUE)
  expect_false(file.exists(file.path(d, "_apis", "csv", "k.csv")))
})
