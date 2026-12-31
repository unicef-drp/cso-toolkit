# A source of the caller's own: `fetch` and `request` (#608).
# The parity case fetch_own_source checks what the languages share; here are
# the messages, the errors of the caller's function and what the record keeps.
# Mirrors python/tests/test_dw_api_own.py and stata/tests/test_dw_api_own.do.

own_raw <- function(env = parent.frame()) {
  d <- withr::local_tempdir(.local_envir = env)
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE, .frame = env)
  withr::local_options(dw.verbose = FALSE, .local_envir = env)
  withr::local_envvar(CSO_RUN_DIR = NA, .local_envir = env)
  dw_warnings(clear = TRUE)
  file.path(d, "_apis", "mine")
}
own <- function(..., api = "mine", key = "k") suppressWarnings(suppressMessages(dw_api_fetch(api, key, ...)))
own_table <- function(v = 1.5) data.frame(iso = "AAA", v = v)

test_that("an error of the function is shown as it is, and nothing is frozen", {
  raw <- own_raw()
  e <- expect_error(own(fetch = function() stop("the source said 503")))
  expect_identical(conditionMessage(e), "the source said 503")
  expect_false(file.exists(file.path(raw, "k.csv")))
})

test_that("what is not a table is refused with its class", {
  raw <- own_raw()
  expect_error(own(fetch = function() list(v = 1)), "gave an object of class list for mine, not a table, so nothing was frozen")
  expect_false(file.exists(file.path(raw, "k.csv")))
})

test_that("wrong calls say what to give", {
  own_raw()
  expect_error(own(fetch = 3), "fetch must be a function without arguments")
  expect_error(own(fetch = own_table, request = c(2025)), "request must be a list in which every entry has a name")
  expect_error(own(fetch = own_table, url = "x"), "Not an argument of a source of your own: url")
  ran <- FALSE
  for (api in c("uis", "UIS")) expect_error(own(api = api, fetch = function() ran <<- TRUE), "uis is a source the toolkit fetches itself")
  expect_false(ran)
  expect_error(own(), "pass a function that returns its data as `fetch =`", fixed = TRUE)
})

test_that("the record keeps the request and the caller's metadata, without credentials", {
  raw <- own_raw()
  own(fetch = own_table, request = list(year = 2025, api_key = "s3cret"), metadata = list(note = "by hand"))
  f <- file.path(raw, "k.csv.provenance.json")
  expect_no_match(paste(readLines(f), collapse = ""), "s3cret")
  m <- jsonlite::read_json(f)$metadata
  expect_identical(m$request, list(year = "2025"))
  expect_identical(c(m$note, m$api), c("by hand", "mine"))
})

test_that("every name of the request is compared, and a name given twice is refused", {
  raw <- own_raw()
  names <- c("r:year", "k", "k.year", "python:year", "?:year")
  for (i in seq_along(names)) {
    ask <- function(v) own(key = paste0("k", i), fetch = own_table, request = stats::setNames(list(v), names[[i]]))
    ask(2025)
    expect_identical(nrow(ask(2025)), 1L)
    expect_error(ask(2024), class = "FETCH_REQUEST_DIFFERS", info = names[[i]])
  }
  expect_error(own(key = "x", fetch = own_table, request = list(area = "A", area = "B")), "more than one entry with the name area")
})

test_that("no credential inside a text reaches the record", {
  raw <- own_raw()
  own(fetch = own_table, request = list(query = "year=2025&api_key=s3cret", more = list("?token=s3cret&a=1"), filter = "v=1"))
  f <- file.path(raw, "k.csv.provenance.json")
  expect_no_match(paste(readLines(f), collapse = ""), "s3cret")
  r <- jsonlite::read_json(f)$metadata$request
  expect_identical(c(r$query, r$filter), c("year=2025&api_key=<redacted>", "v=1"))
})

test_that("a table without columns is refused, and one without rows is kept", {
  raw <- own_raw()
  expect_error(own(fetch = function() data.frame()), "gave a table without columns for mine, so nothing was frozen")
  expect_false(file.exists(file.path(raw, "k.csv")))
  out <- own(fetch = function() own_table()[0, ])
  expect_identical(names(out), c("iso", "v"))
  expect_identical(nrow(out), 0L)
})

test_that("the checks of any frozen copy hold: another request, an edited copy, the copy an overwrite replaces", {
  raw <- own_raw()
  own(fetch = own_table, request = list(year = 2025))
  expect_error(own(fetch = own_table, request = list(year = 2024)), "year", class = "FETCH_REQUEST_DIFFERS")
  own(fetch = function() own_table(2.5), request = list(year = 2025), overwrite = TRUE)
  expect_length(list.files(file.path(raw, "_superseded"), "[.]csv$"), 1L)
  expect_identical(as.numeric(own()$v), 2.5)
  writeLines(c("iso,v", "AAA,9"), file.path(raw, "k.csv"))
  expect_error(own(fetch = own_table), class = "FETCH_COPY_CHANGED")
})
