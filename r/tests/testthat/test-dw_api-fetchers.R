# Per-API fetchers behind dw_api_fetch(), with the HTTP layer mocked. Mirrors
# python/tests/test_dw_api_fetchers.py (QA revisit,
# apis-aggregation-vendoring gaps 48-49). Every URL goes through
# .dw_http_call() (httr), so the mocks answer httr::GET / httr::POST with a
# 200 response; HTTP errors and the UIS body shapes are tested in
# test-dw_api-http-errors.R.

UIS <- "https://api.uis.unesco.org/api/public/data/indicators"

ok_response <- function() structure(list(status_code = 200L), class = "response")

uis_url <- function(params) {
  seen <- NULL
  local_mocked_bindings(GET = function(url, ...) {
    seen <<- url
    ok_response()
  }, content = function(x, as = NULL, ...) mock_content_value('{"records": [{"x": 1}]}', as), .package = "httr")
  .api_fetch_uis(params = params)
  seen
}

test_that("uis URL-encodes query keys and values (B4)", {
  expect_identical(uis_url(list(q = "a&b=c/é", "k/1" = "v")),
                   paste0(UIS, "?q=a%26b%3Dc%2F%C3%A9&k%2F1=v"))
  expect_identical(uis_url(list()), UIS)
})

test_that("uis repeats the key for each value of a vector parameter", {
  expect_identical(uis_url(list(indicator = c("a", "b"), geoUnit = "BRA", year = 2020)),
                   paste0(UIS, "?indicator=a&indicator=b&geoUnit=BRA&year=2020"))
})

test_that("uis unwraps records", {
  local_mocked_bindings(GET = function(url, ...) ok_response(),
                        content = function(x, as = NULL, ...) mock_content_value('{"records": [{"x": 1}, {"x": 2}], "total": 2}', as),
                        .package = "httr")
  expect_identical(.api_fetch_uis(), data.frame(x = 1:2))
})

mock_httr_get <- function(body, seen_env, .env = parent.frame()) {
  local_mocked_bindings(
    GET = function(url, ...) {
      assign("url", url, envir = seen_env)
      ok_response()
    },
    content = function(x, as = NULL, ...) mock_content_value(body, as),
    .package = "httr", .env = .env)
}

test_that("sdmx_codelist builds the URL and reads code, name and each description variant", {
  skip_if_not_installed("httr")
  seen <- new.env()
  codes <- list(
    list(id = "A", names = list(en = "Alpha"), description = list(en = "Dict")),
    list(id = "B", names = list(en = "Beta"), description = "Plain"),
    list(id = "C", names = list(en = "Gamma")),
    list(id = "D", names = list(en = "Delta"), description = list(fr = "Seul"))
  )
  mock_httr_get(list(data = list(codelists = list(list(codes = codes)))), seen)
  out <- .api_fetch_sdmx_codelist("UNICEF", "CL_X", "1.2")
  expect_identical(seen$url, paste0("https://sdmx.data.unicef.org/ws/public/sdmxapi/rest/codelist/",
                                    "UNICEF/CL_X/1.2?format=sdmx-json&detail=full&references=none"))
  expect_identical(names(out), c("code", "name", "description"))
  expect_identical(out$code, c("A", "B", "C", "D"))
  expect_identical(out$name, c("Alpha", "Beta", "Gamma", "Delta"))
  expect_identical(out$description, c("Dict", "Plain", NA, NA))
})

test_that("sdmx_codelist refuses a body without codelists, with the envelope", {
  skip_if_not_installed("httr")
  mock_httr_get(list(data = list(codelists = list())), new.env())
  err <- tryCatch(.api_fetch_sdmx_codelist("UNICEF", "CL_NOPE"), error = identity)
  expect_envelope(err, "dw_api/_fetch_sdmx_codelist")
  expect_match(conditionMessage(err), "codelist='CL_NOPE'", fixed = TRUE)
})

test_that("unsd_sdg posts a form body and parses the CSV; empty series_codes refused", {
  skip_if_not_installed("httr")
  seen <- NULL
  local_mocked_bindings(
    POST = function(url, body, ...) {
      seen <<- list(url = url, body = body, headers = list(...)[[1]]$headers)
      ok_response()
    },
    content = function(x, as = NULL, ...) mock_content_value("GeoAreaCode,Value\n4,1.5\n", as),
    .package = "httr")
  out <- .api_fetch_unsd_sdg(c("SL_DOM_TSPD", "SG_LGL_GENEQEMP"))
  expect_identical(seen$url, "https://unstats.un.org/SDGAPI/v1/sdg/Series/DataCSV")
  expect_identical(seen$body, "seriesCodes=SL_DOM_TSPD&seriesCodes=SG_LGL_GENEQEMP")
  expect_identical(unname(seen$headers[["Content-Type"]]), "application/x-www-form-urlencoded")
  expect_identical(out$Value, 1.5)
  seen <- NULL
  err <- tryCatch(.api_fetch_unsd_sdg(character(0)), error = identity)
  expect_envelope(err, "dw_api/_fetch_unsd_sdg")
  expect_null(seen)
})

test_that("github_raw builds the raw URL and dispatches on the extension; path required", {
  skip_if_not_installed("httr")
  seen <- NULL
  local_mocked_bindings(GET = function(url, ...) {
    seen <<- url
    ok_response()
  }, content = function(x, as = NULL, ...) mock_content_value("BODY", as), .package = "httr")
  local_mocked_bindings(read_csv = function(file, ...) c("csv", file),
                        read_tsv = function(file, ...) c("tsv", file),
                        read_lines = function(file, ...) c("text", file),
                        .package = "readr")
  local_mocked_bindings(fromJSON = function(txt, ...) c("json", txt), .package = "jsonlite")
  raw <- "https://raw.githubusercontent.com/o/r/"
  # The body is parsed as literal data, not read from the URL again.
  expect_identical(unclass(.api_fetch_github_raw("o/r", "v1", "d/x.csv")), c("csv", "BODY"))
  expect_identical(seen, paste0(raw, "v1/d/x.csv"))
  expect_identical(.api_fetch_github_raw("o/r", "v1", "X.TSV")[1], "tsv")
  expect_identical(.api_fetch_github_raw("o/r", "v1", "a.json"), c("json", "BODY"))
  expect_identical(.api_fetch_github_raw("o/r", "v1", "README.md")[1], "text")
  .api_fetch_github_raw("o/r", path = "a.csv")
  expect_identical(seen, paste0(raw, "main/a.csv"))
  err <- tryCatch(.api_fetch_github_raw("o/r", "v1"), error = identity)
  expect_envelope(err, "dw_api/_fetch_github_raw")
})

test_that("json_get parses JSON, and refuses a body that is not JSON with the envelope", {
  skip_if_not_installed("httr")
  body <- '{"k": 1}'
  local_mocked_bindings(GET = function(url, ...) ok_response(),
                        content = function(x, as = NULL, ...) mock_content_value(body, as), .package = "httr")
  expect_identical(.api_fetch_json_get("https://example.org/good.json"), list(k = 1L))
  body <- "{bad"
  err <- tryCatch(.api_fetch_json_get("https://example.org/bad.json"), error = identity)
  expect_envelope(err, "dw_api/_fetch_json_get")
  expect_match(conditionMessage(err), "https://example.org/bad.json", fixed = TRUE)
})

test_that("csv parses the body as CSV", {
  skip_if_not_installed("httr")
  local_mocked_bindings(GET = function(url, ...) ok_response(),
                        content = function(x, as = NULL, ...) mock_content_value("a,b\n1,x\n2,y\n", as), .package = "httr")
  out <- .api_fetch_csv("https://example.org/x.csv")
  expect_identical(out$a, c(1, 2))
  expect_identical(out$b, c("x", "y"))
})

test_that("ilo fixes the provider to ILO and the version to 1.0", {
  skip_if_not_installed("rsdmx")
  seen <- NULL
  local_mocked_bindings(readSDMX = function(...) {
    seen <<- list(...)
    data.frame(x = 1)
  }, .package = "rsdmx")
  .api_fetch_ilo("DF_X", "A..B", start = "2010")
  expect_identical(seen[c("providerId", "flowRef", "key", "version", "start")],
                   list(providerId = "ILO", flowRef = "DF_X", key = "A..B", version = "1.0", start = "2010"))
})

test_that("REG-471: ilo sends a version the caller gives", {
  skip_if_not_installed("rsdmx")
  seen <- NULL
  local_mocked_bindings(readSDMX = function(providerId = NULL, resource = NULL, version = NULL,
                                            flowRef = NULL, key = NULL, start = NULL, end = NULL, ...) {
    seen <<- list(providerId = providerId, flowRef = flowRef, version = version)
    data.frame(x = 1)
  }, .package = "rsdmx")
  .api_fetch_ilo("DF_X", "A..B", version = "1.2")
  expect_identical(seen, list(providerId = "ILO", flowRef = "DF_X", version = "1.2"))
})

test_that("wb_indicators passes its arguments to wbstats::wb_indicators", {
  skip_if_not_installed("wbstats")
  local_mocked_bindings(wb_indicators = function(...) list(...), .package = "wbstats")
  expect_identical(.api_fetch_wb_indicators(lang = "es"), list(lang = "es"))
})
