# R's fetchers wrap an HTTP failure in the envelope, as Python's _http_call
# does, and the UIS fetcher refuses a body that is not a table (step 4,
# decision 5, docs/qa-audit-2026-12-05/decisions.md). R showed httr's,
# curl's or jsonlite's own message, and returned a nested UIS body as
# parsed. The HTTP layer is mocked: nothing goes to the network.

fake_response <- function(status = 200L) structure(list(status_code = status), class = "response")

# Mock httr so GET and POST answer with `status` and `body`, or fail with
# `fail` (an error message from curl).
mock_http <- function(status = 200L, body = "", fail = NULL, .env = parent.frame()) {
  answer <- function(url, ...) {
    if (!is.null(fail)) stop(fail, call. = FALSE)
    fake_response(status)
  }
  local_mocked_bindings(GET = answer, POST = answer,
                        content = function(x, ...) body,
                        .package = "httr", .env = .env)
}

call_each_fetcher <- function() {
  list(
    uis = function() .api_fetch_uis(),
    sdmx_codelist = function() .api_fetch_sdmx_codelist("UNICEF", "CL_X"),
    unsd_sdg = function() .api_fetch_unsd_sdg("SL_DOM_TSPD"),
    github_raw = function() .api_fetch_github_raw("o/r", "v1", "a.csv"),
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
  mock_http(fail = "Timeout was reached: [x] Operation timed out after 10001 milliseconds")
  err <- tryCatch(.api_fetch_http("https://example.org/x"), error = identity)
  expect_envelope(err, "dw_api")
  expect_match(conditionMessage(err), "HTTP GET timed out: https://example.org/x", fixed = TRUE)
  expect_match(conditionMessage(err), "httr::timeout(", fixed = TRUE)

  mock_http(fail = "Could not resolve host: example.invalid")
  err <- tryCatch(.api_fetch_unsd_sdg("SL_DOM_TSPD"), error = identity)
  expect_envelope(err, "dw_api")
  expect_match(conditionMessage(err), "HTTP POST could not reach", fixed = TRUE)
  expect_match(conditionMessage(err), "Could not resolve host", fixed = TRUE)
})

test_that("uis refuses a nested body, pointing to json_get", {
  skip_if_not_installed("httr")
  mock_http(body = '{"meta": {"n": 2}, "values": [1, 2]}')
  err <- tryCatch(.api_fetch_uis("hierarchy"), error = identity)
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
  expect_identical(.api_fetch_uis("versions"), data.frame(version = "1.0", n = 3L))
})

test_that("uis refuses a body that is not JSON", {
  skip_if_not_installed("httr")
  mock_http(body = "<html>Not found</html>")
  err <- tryCatch(.api_fetch_uis("nope"), error = identity)
  expect_envelope(err, "dw_api/_fetch_uis")
  expect_match(conditionMessage(err), "non-JSON", fixed = TRUE)
  expect_match(conditionMessage(err), "<html>Not found</html>", fixed = TRUE)
})
