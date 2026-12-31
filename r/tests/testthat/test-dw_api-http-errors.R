# R's fetchers wrap an HTTP failure in the envelope, as Python's _http_call
# does, and the UIS fetcher refuses a body that is not a table (step 4,
# decision 5, docs/qa-audit-2026-12-05/decisions.md). R showed httr's,
# curl's or jsonlite's own message, and returned a nested UIS body as
# parsed. The HTTP layer is mocked: nothing goes to the network.

fake_response <- function(status = 200L, headers = list()) {
  structure(list(status_code = status, headers = headers), class = "response")
}

# A condition of curl's classes, as httr::GET raises them.
curl_condition <- function(message, class) {
  structure(class = c(class, "error", "condition"), list(message = message, call = NULL))
}
CURL_TIMEOUT <- c("curl_error_operation_timedout", "curl_error")
CURL_NO_HOST <- c("curl_error_couldnt_resolve_host", "curl_error")

# Mock httr so GET and POST answer with `status`, `headers` and `body`, or
# fail with `fail` (an error message) of class `fail_class`.
mock_http <- function(status = 200L, body = "", fail = NULL, fail_class = CURL_NO_HOST,
                      headers = list(), .env = parent.frame()) {
  answer <- function(url, ...) {
    if (!is.null(fail)) stop(curl_condition(fail, fail_class))
    fake_response(status, headers)
  }
  local_mocked_bindings(GET = answer, POST = answer,
                        content = function(x, as = NULL, ...) mock_content_value(body, as),
                        .package = "httr", .env = .env)
}

call_each_fetcher <- function() {
  list(
    uis = function() .api_fetch_uis(),
    sdmx_codelist = function() .api_fetch_sdmx_codelist("UNICEF", "CL_X"),
    unsd_sdg = function() .api_fetch_unsd_sdg("SL_DOM_TSPD"),
    github_raw = function() .api_fetch_github_raw("o/r", ref = "v1", path = "a.csv"),
    http = function() .api_fetch_http("https://example.org/x"),
    json_get = function() .api_fetch_json_get("https://example.org/x.json"),
    csv = function() .api_fetch_csv("https://example.org/x.csv")
  )
}

test_that("a status error is refused with the envelope, the status and the body", {
  skip_if_not_installed("httr")
  mock_http(status = 503L, body = "Service down for maintenance")
  for (nm in names(call_each_fetcher())) {
    err <- tryCatch(call_each_fetcher()[[nm]](), error = identity)
    expect_s3_class(err, "error")
    expect_envelope(err, "dw_api")
    msg <- conditionMessage(err)
    expect_match(msg, "returned status 503", fixed = TRUE, info = nm)
    expect_match(msg, "Service down for maintenance", fixed = TRUE, info = nm)
  }
})

test_that("a timeout and an unreachable host are refused with the envelope", {
  skip_if_not_installed("httr")
  mock_http(fail = "Timeout was reached: [x] Operation timed out after 10001 milliseconds",
            fail_class = CURL_TIMEOUT)
  err <- tryCatch(.api_fetch_http("https://example.org/x"), error = identity)
  expect_envelope(err, "dw_api")
  expect_match(conditionMessage(err), "HTTP GET timed out: https://example.org/x", fixed = TRUE)
  expect_match(conditionMessage(err), "config = httr::timeout(600)", fixed = TRUE)

  mock_http(fail = "Could not resolve host: example.invalid")
  err <- tryCatch(.api_fetch_unsd_sdg("SL_DOM_TSPD"), error = identity)
  expect_envelope(err, "dw_api")
  expect_match(conditionMessage(err), "HTTP POST could not reach", fixed = TRUE)
  expect_match(conditionMessage(err), "Could not resolve host", fixed = TRUE)
})

test_that("uis refuses a nested body, pointing to json_get", {
  skip_if_not_installed("httr")
  mock_http(body = '{"meta": {"n": 2}, "values": [1, 2]}')
  err <- tryCatch(.api_fetch_uis(endpoint = "hierarchy"), error = identity)
  expect_envelope(err, "dw_api/_fetch_uis")
  expect_match(conditionMessage(err), "'hierarchy' returned a non-tabular response", fixed = TRUE)
  expect_match(conditionMessage(err), 'api="json_get"', fixed = TRUE)
})

test_that("uis makes a table of records, a top-level array or a dict of scalars", {
  skip_if_not_installed("httr")
  mock_http(body = '{"records": [{"x": 1}, {"x": 2}], "total": 2}')
  expect_identical(.api_fetch_uis(), data.frame(x = 1:2))
  mock_http(body = '[{"x": 1}, {"x": 2}]')
  expect_identical(.api_fetch_uis(), data.frame(x = 1:2))
  mock_http(body = '{"version": "1.0", "n": 3}')
  expect_identical(.api_fetch_uis(endpoint = "versions"), data.frame(version = "1.0", n = 3L))
})

test_that("uis refuses a body that is not JSON", {
  skip_if_not_installed("httr")
  mock_http(body = "<html>Not found</html>")
  err <- tryCatch(.api_fetch_uis(endpoint = "nope"), error = identity)
  expect_envelope(err, "dw_api/_fetch_uis")
  expect_match(conditionMessage(err), "non-JSON", fixed = TRUE)
  expect_match(conditionMessage(err), "<html>Not found</html>", fixed = TRUE)
})

# Bytes that are not valid UTF-8: a cp1252 "ô" in "Côte d'Ivoire".
CP1252_CSV <- c(charToRaw("iso3,name\nCIV,C"), as.raw(0xF4), charToRaw("te d'Ivoire\nFRA,France\n"))

test_that("a body that is not valid UTF-8 is read as Latin-1, with a warning, not lost", {
  skip_if_not_installed("httr")
  mock_http(body = CP1252_CSV)
  civ <- c("Côte d'Ivoire", "France")
  expect_warning(out <- .api_fetch_csv("https://example.org/x.csv"), "not valid UTF-8")
  expect_identical(out$name, civ)
  expect_warning(out <- .api_fetch_github_raw("o/r", ref = "v1", path = "x.csv"), "not valid UTF-8")
  expect_identical(out$name, civ)
  expect_warning(out <- .api_fetch_unsd_sdg("SL_DOM_TSPD"), "not valid UTF-8")
  expect_identical(out$name, civ)
  expect_warning(txt <- .api_fetch_http("https://example.org/x"), "not valid UTF-8")
  expect_identical(txt$text, "iso3,name\nCIV,Côte d'Ivoire\nFRA,France\n")
})

test_that("a declared charset decodes the body; valid UTF-8 needs no charset", {
  skip_if_not_installed("httr")
  mock_http(body = CP1252_CSV, headers = list(`content-type` = "text/csv; charset=windows-1252"))
  expect_no_warning(out <- .api_fetch_csv("https://example.org/x.csv"))
  expect_identical(out$name, c("Côte d'Ivoire", "France"))
  mock_http(body = "a\né\n", headers = list(`content-type` = "text/csv"))
  expect_no_warning(txt <- .api_fetch_http("https://example.org/x"))
  expect_identical(txt$text, "a\né\n")
})

test_that("only curl's errors are network failures; an argument error is not", {
  skip_if_not_installed("httr")
  mock_http(fail = "is.character(headers) is not TRUE", fail_class = "simpleError")
  err <- tryCatch(.api_fetch_http("https://example.org/x"), error = identity)
  expect_identical(conditionMessage(err), "is.character(headers) is not TRUE")
  # A curl timeout whose text does not say "timeout" is still a timeout.
  mock_http(fail = "Operation too slow", fail_class = CURL_TIMEOUT)
  err <- tryCatch(.api_fetch_http("https://example.org/x"), error = identity)
  expect_match(conditionMessage(err), "HTTP GET timed out", fixed = TRUE)
})

test_that("config = httr::timeout() passes through dw_api_fetch to httr", {
  skip_if_not_installed("httr")
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
  seen <- list()
  local_mocked_bindings(
    GET = function(url, config = list(), ...) { seen[[url]] <<- config; fake_response() },
    POST = function(url, config = list(), ...) { seen[[url]] <<- config; fake_response() },
    content = function(x, as = NULL, ...) {
      if (identical(as, "parsed")) {
        return(list(data = list(codelists = list(list(codes = list(list(id = "A", names = list(en = "a"))))))))
      }
      mock_content_value("a,b\n1,2\n", as)
    },
    .package = "httr")
  to <- httr::timeout(600)
  dw_api_fetch(api = "http", fetch_key = "t_http", url = "https://example.org/x",
               config = to, verbose = FALSE)
  dw_api_fetch(api = "unsd_sdg", fetch_key = "t_sdg", series_codes = "SL_DOM_TSPD",
               config = to, verbose = FALSE)
  dw_api_fetch(api = "sdmx_codelist", fetch_key = "t_cl", agency = "UNICEF", codelist = "CL_X",
               config = to, verbose = FALSE)
  expect_length(seen, 3L)
  for (u in names(seen)) expect_identical(seen[[u]]$options$timeout_ms, 6e5, info = u)
})

test_that("uis makes a frame of any JSON array and of an object of scalars, as Python", {
  skip_if_not_installed("httr")
  mock_http(body = "[]")
  expect_identical(dim(.api_fetch_uis()), c(0L, 0L))
  mock_http(body = "[1, 2, 3]")
  expect_identical(.api_fetch_uis(), data.frame(`0` = 1:3, check.names = FALSE))
  mock_http(body = "[[1, 2], [3, 4]]")
  expect_identical(.api_fetch_uis(), data.frame(`0` = c(1L, 3L), `1` = c(2L, 4L), check.names = FALSE))
  mock_http(body = '{"a": 1, "b": null}')
  expect_identical(.api_fetch_uis(), data.frame(a = 1L, b = NA))
  mock_http(body = "{}")
  expect_identical(dim(.api_fetch_uis()), c(1L, 0L))
  mock_http(body = '{"records": []}')
  expect_identical(dim(.api_fetch_uis()), c(0L, 0L))
  # `records_total` is not `records`.
  mock_http(body = '{"records_total": 5}')
  expect_identical(.api_fetch_uis(), data.frame(records_total = 5L))
})

test_that("json_get refuses a local path with the envelope, not as a network failure", {
  skip_if_not_installed("httr")
  p <- tempfile(fileext = ".json")
  writeLines('{"k": 1}', p)
  err <- tryCatch(.api_fetch_json_get(p), error = identity)
  expect_envelope(err, "dw_api/_fetch_json_get")
  expect_match(conditionMessage(err), "http(s) URL", fixed = TRUE)
  expect_no_match(conditionMessage(err), "could not reach", fixed = TRUE)
})
