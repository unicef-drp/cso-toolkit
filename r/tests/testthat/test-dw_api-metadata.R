# dw_api_fetch(metadata = ): a key the toolkit sets itself (api, fetch_key,
# fetched_at, elapsed_secs, refresh_flag, fetch_args, previous_fetch) keeps
# the toolkit's value, with a warning in the envelope; the caller's other
# keys are kept (step 4, decision 4, docs/qa-audit-2026-12-05/decisions.md).
# R kept both copies in the list and Python let the caller's value win. The
# fetcher is stubbed: nothing goes to the network.

fetch_with_metadata <- function(d, metadata) {
  local_mocked_bindings(.api_fetch_csv = function(...) data.frame(a = 1:2))
  msgs <- character()
  withCallingHandlers(
    dw_api_fetch("csv", fetch_key = "k", url = "https://example.org/x.csv",
                 metadata = metadata, verbose = FALSE),
    warning = function(cnd) {
      msgs <<- c(msgs, conditionMessage(cnd))
      invokeRestart("muffleWarning")
    })
  sidecar <- file.path(d, "_apis", "csv", "k.csv.provenance.json")
  list(warnings = msgs, sidecar = sidecar,
       meta = jsonlite::read_json(sidecar)$metadata)
}

test_that("a metadata key the toolkit sets keeps the toolkit's value, with a warning", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  r <- fetch_with_metadata(d, list(api = "mine", note = "kept", fetch_key = "mine",
                                   refresh_flag = "mine"))
  hit <- grep("metadata", r$warnings, value = TRUE, fixed = TRUE)
  expect_length(hit, 1)
  expect_envelope(hit, "dw_api_fetch")
  expect_match(hit, "api, fetch_key, refresh_flag", fixed = TRUE)
  expect_identical(r$meta$api, "csv")
  expect_identical(r$meta$fetch_key, "k")
  expect_false(r$meta$refresh_flag)
  expect_identical(r$meta$note, "kept")
  # Each key is written once.
  text <- readLines(r$sidecar, warn = FALSE)
  expect_identical(sum(grepl('"api":', text, fixed = TRUE)), 1L)
  expect_identical(sum(grepl('"fetch_key":', text, fixed = TRUE)), 1L)
})

test_that("previous_fetch is reserved too; no clash, no warning", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  r <- fetch_with_metadata(d, list(previous_fetch = "mine"))
  expect_length(grep("previous_fetch", r$warnings, value = TRUE, fixed = TRUE), 1L)
  expect_null(r$meta$previous_fetch)

  d2 <- local_tempdir()
  local_state(teamsRawData = d2, teamsRawDataCanonical = d2, dw_mode = "producer")
  r2 <- fetch_with_metadata(d2, list(note = "kept", source = "test"))
  expect_length(grep("metadata", r2$warnings, value = TRUE, fixed = TRUE), 0L)
  expect_identical(r2$meta$note, "kept")
  expect_identical(r2$meta$source, "test")
})

test_that("every one of the seven reserved keys keeps the toolkit's value", {
  # Review of #312: the tests above name four of the seven. The list is
  # spelled out here, not read from .dw_api_reserved_keys, so dropping a key
  # from the package fails.
  for (key in c("api", "fetch_key", "fetched_at", "elapsed_secs",
                "refresh_flag", "fetch_args", "previous_fetch")) {
    d <- local_tempdir()
    local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
    r <- fetch_with_metadata(d, stats::setNames(list("mine"), key))
    hit <- grep("metadata", r$warnings, value = TRUE, fixed = TRUE)
    expect_length(hit, 1)
    expect_match(hit, key, fixed = TRUE, info = key)
    expect_false(identical(r$meta[[key]], "mine"), info = key)
  }
})

# #320: an entry without a name has no key to record under. R dropped it
# without a word (an all-unnamed list vanished); now it warns, as Python does.
test_that("metadata entries without a name are left out with a warning", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  r <- fetch_with_metadata(d, list("a", "b"))
  hit <- grep("without a name", r$warnings, value = TRUE, fixed = TRUE)
  expect_length(hit, 1)
  expect_envelope(hit, "dw_api_fetch")
  expect_match(hit, "2 entries", fixed = TRUE)
  expect_identical(r$meta$api, "csv")

  d2 <- local_tempdir()
  local_state(teamsRawData = d2, teamsRawDataCanonical = d2, dw_mode = "producer")
  r2 <- fetch_with_metadata(d2, list(note = "kept", "loose"))
  hit2 <- grep("without a name", r2$warnings, value = TRUE, fixed = TRUE)
  expect_length(hit2, 1)
  expect_match(hit2, "1 entry", fixed = TRUE)
  expect_identical(r2$meta$note, "kept")
  expect_false("loose" %in% unlist(r2$meta))
})

test_that("both metadata warnings indent Fix: by two spaces, as Python's", {
  # #320: the reserved-key warning had one space.
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  r <- fetch_with_metadata(d, list(api = "mine", "loose"))
  hits <- grep("metadata", r$warnings, value = TRUE, fixed = TRUE)
  expect_length(hits, 2)
  for (h in hits) expect_match(h, "\n  Fix: ", fixed = TRUE)
})
