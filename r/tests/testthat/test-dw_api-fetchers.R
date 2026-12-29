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
  out <- .api_fetch_sdmx_codelist("UNICEF", "CL_X", version = "1.2")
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
  expect_identical(out$Value, "1.5")  # as sent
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
  }, content = function(x, as = NULL, ...) mock_content_value('"BODY"', as), .package = "httr")
  local_mocked_bindings(read_csv = function(file, ...) c("csv", file),
                        read_tsv = function(file, ...) c("tsv", file),
                        .package = "readr")
  raw <- "https://raw.githubusercontent.com/o/r/"
  # The body is parsed as literal data, not read from the URL again.
  gh <- function(ref, path) .api_fetch_github_raw("o/r", ref = ref, path = path)
  expect_identical(as.vector(gh("v1", "d/x.csv")), c("csv", '"BODY"'))
  expect_identical(seen, paste0(raw, "v1/d/x.csv"))
  expect_identical(gh("v1", "X.TSV")[1], "tsv")
  # Anything else is the text as it was sent, for the frozen copy.
  expect_identical(gh("v1", "a.json"), .dw_frozen_text('"BODY"'))
  expect_identical(gh("v1", "README.md"), .dw_frozen_text('"BODY"'))
  .api_fetch_github_raw("o/r", path = "a.csv")
  expect_identical(seen, paste0(raw, "main/a.csv"))
  err <- tryCatch(.api_fetch_github_raw("o/r", ref = "v1"), error = identity)
  expect_envelope(err, "dw_api/_fetch_github_raw")
})

test_that("json_get gives the text as it was sent, and refuses a body that is not JSON with the envelope", {
  skip_if_not_installed("httr")
  body <- '{"k": 1}'
  local_mocked_bindings(GET = function(url, ...) ok_response(),
                        content = function(x, as = NULL, ...) mock_content_value(body, as), .package = "httr")
  expect_identical(.api_fetch_json_get("https://example.org/good.json"), .dw_frozen_text('{"k": 1}'))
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
  expect_identical(out$a, c("1", "2"))  # as sent; the frozen copy is typed when it is read
  expect_identical(out$b, c("x", "y"))
})

test_that("a fetched CSV keeps its cells as sent, unless the caller passes an option about types", {
  skip_if_not_installed("readr")
  p <- file.path(local_tempdir(), "s.csv")
  writeLines(c("note", "a,b", "01,None", " x,NA"), p)
  out <- .api_fetch_csv(p, skip = 1)
  expect_true(attr(out, "dw_as_sent"))  # for the copy; dw_api_fetch() takes it off
  expect_identical(as.list(out)[c("a", "b")], list(a = c("01", " x"), b = c("None", "NA")))
  expect_identical(is.na(.api_fetch_csv(p, skip = 1, na = "None")$b), c(TRUE, FALSE))
})

test_that("wb asks for countries only by default, and its country is part of the request", {
  skip_if_not_installed("wbstats")
  seen <- NULL
  local_mocked_bindings(wb_data = function(...) { seen <<- list(...); data.frame(x = 1) }, .package = "wbstats")
  .api_fetch_wb("X")
  expect_identical(seen$country, "countries_only")
  .api_fetch_wb("X", country = "all")
  expect_identical(seen$country, "all")
  expect_identical(.dw_fetch_request("wb", list(indicator = "X", country = "all"))$country, "all")
  # Before v0.22.0 the record had it as an option of R's library.
  old <- list(metadata = list(request = list(indicator = "X", `r:country` = "all")))
  expect_identical(.dw_record_request(old, "wb"), list(country = "all", indicator = "X"))
})

sdmx_request <- function(code) {
  seen <- NULL
  local_mocked_bindings(.dw_read_sdmx = function(...) {
    seen <<- list(...)
    data.frame(x = 1)
  })
  force(code)
  seen
}

test_that("ilo asks ILO for version 1.0 inside flowRef, the only place rsdmx sends one", {
  seen <- sdmx_request(.api_fetch_ilo("DF_X", "A..B", start = "2010"))
  expect_identical(seen[c("providerId", "flowRef", "key", "start")],
                   list(providerId = "ILO", flowRef = "ILO,DF_X,1.0", key = "A..B", start = "2010"))
  expect_false("version" %in% names(seen))
})

test_that("REG-471: ilo sends a version the caller gives", {
  expect_identical(sdmx_request(.api_fetch_ilo("DF_X", "A..B", version = "1.2"))$flowRef, "ILO,DF_X,1.2")
  expect_identical(sdmx_request(.api_fetch_ilo("DF_X", "A..B", version = NULL))$flowRef, "DF_X")
  expect_identical(sdmx_request(.api_fetch_ilo("ILO,DF_X,2.0", "A..B"))$flowRef, "ILO,DF_X,2.0")
})

test_that("sdmx says that a version outside flowRef is not sent, as Python does", {
  expect_warning(seen <- sdmx_request(.api_fetch_sdmx("UNICEF", "FLOW", "all", version = "1.0")),
                 "UNICEF,FLOW,1.0", fixed = TRUE)
  expect_identical(seen$flowRef, "FLOW")
  expect_no_warning(sdmx_request(.api_fetch_sdmx("UNICEF", "FLOW", "all")))
  expect_no_warning(sdmx_request(.api_fetch_sdmx("UNICEF", "UNICEF,FLOW,1.0", "all", version = "1.0")))
})

test_that("an argument that abbreviates one of the fetcher's goes to the library (#607)", {
  seen <- sdmx_request(.api_fetch_sdmx("UNICEF", "FLOW", "all", ver = "x"))
  expect_identical(seen$ver, "x")
})

test_that("uis refuses an argument it does not know", {
  expect_error(.api_fetch_uis(indicator = "299905"), "uis takes endpoint and params; got indicator", fixed = TRUE)
})

test_that("a copy reads the same whatever its format", {
  # A text copy keeps the cells as sent; a format that has types holds the
  # types dw_use() gives them.
  raw <- withr::local_tempdir()
  local_state(teamsRawData = raw, teamsRawDataCanonical = raw, teamsWrkDataCanonical = raw,
              dw_mode = "producer", dw_apis_allowed = TRUE)
  src <- withr::local_tempfile(fileext = ".csv")
  writeLines(c("n,t,g", "1,x,1.5", "2,None,", "3,z,#N/A"), src)
  exts <- c("csv", if (requireNamespace("arrow", quietly = TRUE)) "parquet",
            if (requireNamespace("writexl", quietly = TRUE)) "xlsx", if (requireNamespace("haven", quietly = TRUE)) "dta")
  for (ext in exts) {
    out <- suppressWarnings(as.data.frame(dw_api_fetch("csv", paste0("k_", ext), url = src, ext = ext, verbose = FALSE)))
    expect_equal(as.numeric(out$n), 1:3, info = ext)
    expect_false(is.character(out$n), info = ext)
    expect_equal(as.character(out$t), c("x", "None", "z"), info = ext)
    expect_equal(as.numeric(out$g), c(1.5, NA, NA), info = ext)
  }
})
