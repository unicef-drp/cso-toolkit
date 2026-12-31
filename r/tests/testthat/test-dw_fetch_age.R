# How old a frozen fetch is (#603).
# The parity cases fetch_age and publish_fetch_age check what the languages
# share; here are the messages, the forms the settings take, and which copy of
# a source is behind a file. Mirrors python/tests/test_dw_fetch_age.py and
# stata/tests/test_dw_fetch_age.do.

ago <- function(days) format(Sys.time() - days * 86400 - 300, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
put_bytes <- function(f, text) {
  dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
  con <- file(f, "wb"); on.exit(close(con))
  writeBin(charToRaw(text), con)
}
# A frozen copy fetched `days` ago, with its record; its SHA-256.
put_copy <- function(folder, name, value, days) {
  body <- sprintf("id,v\na,%s\n", value)
  put_bytes(file.path(folder, name), body)
  sha <- digest::digest(body, "sha256", serialize = FALSE)
  put_bytes(file.path(folder, paste0(name, ".provenance.json")),
            sprintf('{"sha256": "%s", "user": "ana", "metadata": {"fetched_at": "%s"}}', sha, ago(days)))
  sha
}
age_roots <- function(env = parent.frame()) {
  d <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
  local_state(teamsRawData = file.path(d, "raw"), teamsRawDataCanonical = file.path(d, "raw"), teamsWrkData = file.path(d, "wrk"),
              teamsWrkDataCanonical = file.path(d, "wrk"), teamsFolderCanonical = d,
              dw_mode = "producer", dw_apis_allowed = TRUE, dw_fetch_max_age = NULL, dw_fetch_max_spread = NULL, .frame = env)
  assign("dw_records_dir", file.path(d, "records"), envir = .GlobalEnv)
  withr::defer(rm("dw_records_dir", envir = .GlobalEnv), envir = env)
  withr::local_options(dw.verbose = FALSE, .local_envir = env)
  withr::local_envvar(CSO_RUN_DIR = NA, .local_envir = env)
  dw_warnings(clear = TRUE)
  d
}
quiet <- function(expr) suppressWarnings(suppressMessages(expr))

test_that("the age is whole days, never negative, and unknown without a time", {
  expect_identical(.dw_age_days(c(ago(3), ago(0), ago(-5), NA, "last week")), c(3L, 0L, 0L, NA, NA))
})

test_that("the limit can be one number, a number for each source, or not set", {
  age_roots()
  limit <- function(x) {local_state(dw_fetch_max_age = x); .dw_fetch_max_age("csv", "x")}
  expect_identical(limit(NULL), NA_real_)
  expect_identical(limit(365), 365)
  expect_identical(limit(c(csv = 0)), 0)
  expect_identical(limit(list(csv = 12.5, uis = 3)), 12.5)
  expect_identical(limit(c(uis = 1)), NA_real_)
})

test_that("a setting that is no number of days stops, by its name", {
  d <- age_roots()
  put_copy(file.path(d, "raw/_apis/csv"), "k.csv", 1, 3)
  for (bad in list(-1, c(csv = "a year"), "365 days", c(1, 2))) {
    local_state(dw_fetch_max_age = bad)
    expect_error(quiet(dw_api_fetch("csv", "k")), "The setting dw_fetch_max_age is not a number of days")
  }
  local_state(dw_fetch_max_age = NULL)
  for (bad in list(-1, c(1, 2), "x")) {
    local_state(dw_fetch_max_spread = bad)
    expect_error(quiet(dw_api_fetch("csv", "k")), "The setting dw_fetch_max_spread is not a number of days")
  }
})

test_that("the warning gives the age, the limit and the way out; a copy as old as the limit is not too old", {
  d <- age_roots()
  put_copy(file.path(d, "raw/_apis/csv"), "k.csv", 1, 400)
  put_copy(file.path(d, "raw/_apis/csv"), "same.csv", 1, 365)
  local_state(dw_fetch_max_age = c(csv = 365))
  quiet(dw_api_fetch("csv", "same"))
  expect_identical(nrow(dw_warnings()), 0L)
  quiet(dw_api_fetch("csv", "k"))
  w <- dw_warnings()
  expect_identical(w$code, "FETCH_OLD")
  expect_match(w$message, "The frozen copy of csv/k is 400 days old, and the project's limit for csv is 365.", fixed = TRUE)
  expect_match(w$fix, "overwrite = TRUE", fixed = TRUE)
})

test_that("a run lists a copy once, and says once that the dates are mixed", {
  d <- age_roots()
  for (k in c("a", "b", "c")) put_copy(file.path(d, "raw/_apis/csv"), paste0(k, ".csv"), k, c(a = 400, b = 100, c = 1)[[k]])
  dir.create(file.path(d, "run"))
  withr::local_envvar(CSO_RUN_DIR = file.path(d, "run"))
  for (k in c("a", "a", "b", "c")) quiet(dw_api_fetch("csv", k))
  expect_identical(vapply(.dw_run_lines(file.path(d, "run"), "fetches.jsonl"), `[[`, "", "fetch_key"), c("a", "b", "c"))
  w <- dw_warnings()
  expect_identical(w$code, "FETCH_DATES_MIXED")
  expect_match(w$message, "fetched 300 days apart: a on ", fixed = TRUE)
})

# A file to publish whose record names one input.
behind <- function(d, file = NULL, sha = NULL) {  # several: vectors of both
  f <- file.path(d, "wrk/s1/out.csv")
  put_bytes(f, "id,v\nx,1\n")
  inputs <- if (is.null(file)) "[]" else jsonlite::toJSON(data.frame(file = file, sha256 = sha))
  put_bytes(paste0(f, ".provenance.json"), sprintf('{"user": "ana", "sha256": "%s", "metadata": {"inputs": %s}}',
                                                   digest::digest("id,v\nx,1\n", "sha256", serialize = FALSE), inputs))
  f
}
publish <- function(f, ...) quiet(dw_publish(f, "IND", "2026", "s1", ...))$codes

test_that("the copy behind a file is the one with its SHA-256, also one that was replaced", {
  d <- age_roots()
  apis <- file.path(d, "raw/_apis/csv")
  new <- put_copy(apis, "k.csv", 2, 5)
  old <- put_copy(file.path(apis, "_superseded"), "k__20251101T000000Z__aaaaaaaa.csv", 1, 400)
  local_state(dw_fetch_max_age = 365)
  expect_length(publish(behind(d, "k.csv", new)), 0L)
  expect_identical(publish(behind(d, "C:\\somewhere\\k.csv", toupper(old))), "FETCH_OLD")
  expect_length(publish(behind(d, "k.csv", strrep("0", 64))), 0L)
})

# The publication record that a publisher's session left.
kept <- function(d) jsonlite::read_json(list.files(file.path(d, "records"), "^out[.]csv[.]json$", recursive = TRUE, full.names = TRUE))

test_that("a copy is found by its kept name, in a folder of the key, and when only a replaced one is left", {
  d <- age_roots()
  apis <- file.path(d, "raw/_apis/csv")
  name <- "k__20251101T000000Z__aaaaaaaa.csv"
  a <- put_copy(file.path(apis, "_superseded"), name, 1, 400)
  b <- put_copy(file.path(apis, "sub/deep"), "k.csv", 2, 500)
  f <- behind(d, c(name, "k.csv", "k.csv"), c(a, a, b))
  local_state(dw_fetch_max_age = 365, dw_fetch_max_spread = 1000, dw_mode = "publisher", dw_apis_allowed = FALSE)
  expect_length(publish(f, acknowledge = "FETCH_OLD"), 0L)
  got <- lapply(kept(d)$fetches, function(x) x[c("api", "fetch_key", "age_days")])
  expect_identical(got, list(list(api = "csv", fetch_key = "k", age_days = 400L), list(api = "csv", fetch_key = "sub/deep/k", age_days = 500L)))
})

test_that("a fetch that the deposit does not have is listed without a time", {
  d <- age_roots()
  put_copy(file.path(d, "raw/_apis/csv"), "other.csv", 1, 1)
  f <- behind(d, "raw/_apis/csv/sub/k.csv", strrep("0", 64))
  local_state(dw_mode = "publisher", dw_apis_allowed = FALSE)
  expect_length(publish(f), 0L)
  expect_identical(kept(d)$fetches, list(list(api = "csv", fetch_key = "sub/k")))
})

test_that("a raw data folder that is not there stops the publisher", {
  d <- age_roots()
  f <- behind(d, "k.csv", strrep("0", 64))
  local_state(dw_mode = "publisher", dw_apis_allowed = FALSE)
  expect_error(publish(f, acknowledge = "FETCH_OLD"), "the deposit's raw data folder was not found", fixed = TRUE, class = "PUBLISH_NOT_CHECKED")
  k <- kept(d)
  expect_true("fetches" %in% names(k))
  expect_null(k$fetches)
  report <- readLines(list.files(file.path(d, "records"), "^report_publisher", recursive = TRUE, full.names = TRUE))
  expect_true("- out.csv: not known, the deposit's raw data folder was not found." %in% report)
})

test_that("without a raw data folder in the project only a named fetch stops", {
  d <- age_roots()
  local_state(teamsRawDataCanonical = NULL)
  expect_length(publish(behind(d, "survey.csv", strrep("0", 64))), 0L)
  expect_identical(publish(behind(d, "raw/_apis/csv/k.csv", strrep("0", 64))), "PUBLISH_NOT_CHECKED")
})

test_that("both settings are checked with one fetch behind the file", {
  d <- age_roots()
  f <- behind(d, "k.csv", put_copy(file.path(d, "raw/_apis/csv"), "k.csv", 1, 3))
  local_state(dw_fetch_max_spread = -1)
  expect_error(publish(f), "The setting dw_fetch_max_spread is not a number of days")
})

test_that("a broken line in the list of a run is left out", {
  d <- age_roots()
  put_copy(file.path(d, "raw/_apis/csv"), "k.csv", 1, 3)
  run <- file.path(d, "run")
  dir.create(run)
  writeBin(c(charToRaw("{\"api\": \"csv\", \"fetch\n"), as.raw(c(0xff, 0xfe, 0x0a))), file.path(run, "fetches.jsonl"))
  withr::local_envvar(CSO_RUN_DIR = run)
  quiet(dw_api_fetch("csv", "k"))
  expect_identical(vapply(.dw_run_lines(run, "fetches.jsonl"), `[[`, "", "fetch_key"), "k")
})

test_that("a publisher is told how to accept, a producer only warned; no other code can be accepted", {
  d <- age_roots()
  f <- behind(d, "k.csv", put_copy(file.path(d, "raw/_apis/csv"), "k.csv", 1, 400))
  local_state(dw_fetch_max_age = c(csv = 365))
  expect_identical(publish(f), "FETCH_OLD")
  local_state(dw_mode = "publisher", dw_apis_allowed = FALSE)
  expect_error(publish(f), "acknowledge = c(\"FETCH_OLD\")", fixed = TRUE, class = "FETCH_OLD")
  expect_length(publish(f, acknowledge = "FETCH_OLD"), 0L)
  for (bad in list("PUBLISH_COPIES_DIFFER", c("FETCH_OLD", "x"), 1)) {
    expect_error(publish(f, acknowledge = bad), "acknowledge cannot accept")
  }
})
