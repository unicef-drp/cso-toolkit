# Frozen fetches: open formats, the check against the record, the network gate
# (#307, #607, #616). Mirrors python/tests/test_dw_api_frozen.py. The HTTP
# layer is a stand-in: nothing goes to the network.

BODY <- list(txt = "caf\u00e9 one\r\ntwo\n", json = '{"a": [1.5, 2], "b": null, "c": {"x": "004"}}\n',
             csv = "id,v\n004,1.0\nNA,2.5\n", md = "# T\n\nline\n")

frozen_roots <- function(env = parent.frame(), mode = "producer", allowed = identical(mode, "producer")) {
  sandbox <- withr::local_tempdir(.local_envir = env)
  canon <- withr::local_tempdir(.local_envir = env)
  local_state(teamsRawData = sandbox, teamsRawDataCanonical = canon, dw_mode = mode,
              dw_apis_allowed = allowed, .frame = env)
  calls <- new.env()
  calls$n <- 0L
  local_mocked_bindings(
    .dw_http_call = function(method, url, ...) { calls$n <- calls$n + 1L; url },
    .dw_http_text = function(resp) BODY[[tolower(tools::file_ext(sub("\\?.*$", "", resp)))]],
    .env = env)
  withr::local_options(dw.verbose = FALSE, .local_envir = env)
  dw_warnings(clear = TRUE)
  list(sandbox = sandbox, canon = canon, calls = calls)
}
quiet <- function(expr) suppressWarnings(suppressMessages(expr))
record <- function(f) jsonlite::read_json(paste0(f, ".provenance.json"))
codes <- function() dw_warnings()$code

test_that("the first call returns the copy read back, the same as every later call", {
  r <- frozen_roots()
  one <- function(..., file) {
    first <- quiet(dw_api_fetch(...))
    n <- r$calls$n
    expect_identical(quiet(dw_api_fetch(...)), first)
    expect_identical(r$calls$n, n)
    expect_true(file.exists(file.path(r$sandbox, "_apis", file)))
    first
  }
  expect_identical(one("http", "h", url = "https://x.org/a.txt", file = "http/h.txt"), BODY$txt)
  expect_identical(one("json_get", "j", url = "https://x.org/a.json", file = "json_get/j.json")$c$x, "004")
  tab <- one("csv", "c", url = "https://x.org/a.csv", file = "csv/c.csv")
  expect_identical(tab$v, c(1, 2.5))
  gh <- function(key, path, file) one("github_raw", key, owner_repo = "o/r", path = path, file = paste0("github_raw/", file))
  expect_identical(gh("g1", "a.csv", "g1.csv"), tab)
  expect_identical(gh("g2", "a.json", "g2.json")$a, c(1.5, 2))
  expect_identical(gh("g3", "a.md", "g3.txt"), c("# T", "", "line"))
})

test_that("a text copy holds the bytes that were sent", {
  r <- frozen_roots()
  quiet(dw_api_fetch("http", "h", url = "https://x.org/a.txt"))
  f <- file.path(r$sandbox, "_apis", "http", "h.txt")
  expect_identical(readBin(f, "raw", 1000), charToRaw(enc2utf8(BODY$txt)))
})

test_that("json_get's options are for the reader, on every read, and not part of the request", {
  r <- frozen_roots()
  quiet(dw_api_fetch("json_get", "j", url = "https://x.org/a.json"))
  out <- quiet(dw_api_fetch("json_get", "j", url = "https://x.org/a.json", simplifyVector = FALSE))
  expect_identical(out$a, list(1.5, 2L))
})

test_that("a call that asks for something else stops and names the argument, in any mode", {
  r <- frozen_roots()
  quiet(dw_api_fetch("github_raw", "g", owner_repo = "o/r", ref = "v1", path = "a.csv"))
  ask <- function(...) dw_api_fetch("github_raw", "g", owner_repo = "o/r", ...)
  err <- expect_error(ask(ref = "v2", path = "a.csv"), class = "FETCH_REQUEST_DIFFERS")
  expect_s3_class(err, "dw_error")
  expect_match(conditionMessage(err), "ref: frozen v1, asked v2", fixed = TRUE)
  expect_identical(err$dw$level, "stop")
  # A default that was not written out is part of the request.
  expect_error(ask(path = "a.csv"), "ref: frozen v1, asked main", fixed = TRUE)
  expect_no_error(ask(ref = "v2", path = "a.csv", ignore_args = "ref"))
  expect_error(ask(ref = "v2", path = "a.csv", ignore_args = "reff"), "ignore_args names reff", fixed = TRUE)
  expect_no_error(dw_api_fetch("github_raw", "g"))   # nothing asked, nothing compared
  assign("dw_mode", "reviewer", envir = globalenv())
  file.copy(file.path(r$sandbox, "_apis"), r$canon, recursive = TRUE)
  expect_error(quiet(ask(ref = "v2", path = "a.csv")), class = "FETCH_REQUEST_DIFFERS")
})

test_that("one request has one form, whatever the types and the order", {
  a <- .dw_fetch_request("wb", list(indicator = c("X", "Y"), start_date = 2000L))
  expect_identical(a, .dw_fetch_request("wb", list(start_date = "2000", indicator = list("X", "Y"))))
  expect_identical(a, list(country = "countries_only", end_date = "<default>", indicator = c("X", "Y"), start_date = "2000"))
  u <- function(p) .dw_fetch_request("uis", list(params = p))
  expect_identical(u(list(year = 2020, indicator = "a")), u(c(indicator = "a", year = "2020")))
  expect_identical(u(list()), list(endpoint = "indicators"))
  expect_identical(names(u(list(api_token = "s", b = TRUE))), c("endpoint", "params.b"))
  expect_identical(.dw_request_text(c(0.1, 1e6, NA, 2)), c("0.1", "1000000", "NA", "2"))
  expect_identical(.dw_request_text(as.Date("2026-01-02")), "2026-01-02")
  # A setting of the connection, and an object without a form in text.
  x <- .dw_fetch_request("csv", list(url = "u", timeout = 9, col_types = structure(list(), class = "col_spec"), skip = 2))
  expect_identical(x, list("r:col_types" = "<col_spec>", "r:skip" = "2", url = "u"))
})

test_that("no credential reaches the record, and a new one is not a new request", {
  r <- frozen_roots()
  user <- "someone"; word <- "hidden"
  url <- function(tok, w) paste0("https://", user, ":", w, "@x.org/a.txt?q=1&access_token=", tok, "&key=", tok, "&author=b")
  quiet(dw_api_fetch("http", "h", url = url("t1", word), headers = list(Authorization = "t1")))
  f <- file.path(r$sandbox, "_apis", "http", "h.txt")
  txt <- paste(readLines(paste0(f, ".provenance.json"), encoding = "UTF-8"), collapse = "")
  expect_false(grepl("t1|hidden|someone", txt))
  expect_identical(record(f)$metadata$request$url,
                   "https://<redacted>@x.org/a.txt?q=1&access_token=<redacted>&key=<redacted>&author=b")
  expect_no_error(dw_api_fetch("http", "h", url = url("t2", "other")))
})

test_that("a copy that is not the file of its record stops; one without a record warns", {
  r <- frozen_roots()
  quiet(dw_api_fetch("csv", "c", url = "https://x.org/a.csv"))
  f <- file.path(r$sandbox, "_apis", "csv", "c.csv")
  # A checkout may change the line endings: still the same file.
  writeBin(charToRaw(gsub("\n", "\r\n", rawToChar(readBin(f, "raw", 1000)), fixed = TRUE)), f)
  expect_no_error(dw_api_fetch("csv", "c"))
  cat("9,9\n", file = f, append = TRUE)
  expect_error(dw_api_fetch("csv", "c"), class = "FETCH_COPY_CHANGED")
  unlink(paste0(f, ".provenance.json"))
  expect_warning(dw_api_fetch("csv", "c", url = "https://x.org/other.csv"), class = "FETCH_NO_RECORD")
})

test_that("a live call needs the producer's mode and the flag", {
  live <- function(...) dw_api_fetch("csv", "new", url = "https://x.org/a.csv", ...)
  r <- frozen_roots(mode = "reviewer", allowed = TRUE)
  expect_error(live(), "Reviewer mode forbids live API calls", fixed = TRUE)
  local_state(dw_mode = "producer", dw_apis_allowed = FALSE)
  expect_error(live(), "dw_apis_allowed is not TRUE forbids live API calls", fixed = TRUE)
  local_state(dw_mode = NA_character_, dw_apis_allowed = TRUE)
  expect_error(live(), "without dw_mode forbids live API calls", fixed = TRUE)
  local_state(dw_mode = "produser", dw_apis_allowed = TRUE)
  expect_error(live(), "Unknown dw_mode \"produser\"", fixed = TRUE)
  expect_identical(r$calls$n, 0L)
})

old_copy <- function(root, api, key, x, args, ext = "rds") {
  d <- file.path(root, "_apis", api)
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  f <- file.path(d, paste0(key, ".", ext))
  saveRDS(x, f)
  writeLines(jsonlite::toJSON(list(sha256 = .dw_sha256_file(f), user = "Ana", written_at = "2026-01-02T00:00:00Z",
    metadata = list(api = api, cache_key = key, fetched_at = "2026-01-01T00:00:00Z", fetch_args = args)),
    auto_unbox = TRUE), paste0(f, ".provenance.json"))
  f
}

test_that("a producer's read converts an .rds, keeps it, and keeps its fetch time and request", {
  r <- frozen_roots()
  url <- list(url = "https://x.org/a.json")
  cases <- list(
    list("json_get", "j", list(a = c(1.5, 2), c = list(x = c("004", "008"))), url, "j.json"),
    list("http", "h", "one\ntwo", url, "h.txt"),
    list("github_raw", "t", data.frame(id = c("AFG", "ALB"), v = c(1, NA)), list(owner_repo = "o/r", path = "a.csv"), "t.csv"),
    list("github_raw", "m", c("# T", "", "line"), list(owner_repo = "o/r", path = "a.md"), "m.txt"))
  for (k in cases) {
    old <- old_copy(r$canon, k[[1]], k[[2]], k[[3]], k[[4]])
    out <- quiet(do.call(dw_api_fetch, c(list(k[[1]], k[[2]]), k[[4]])))
    expect_true(.dw_same_content(out, k[[3]]))
    new <- file.path(r$sandbox, "_apis", k[[1]], k[[5]])
    expect_true(all(file.exists(new, old)))
    expect_false(file.exists(file.path(r$canon, "_apis", k[[1]], k[[5]])))   # the deposit is not touched
    m <- record(new)$metadata
    expect_identical(m$fetched_at, "2026-01-01T00:00:00Z")
    expect_identical(m$fetch_key, k[[2]])
    expect_null(m$cache_key)
    expect_identical(m$converted_from[c("file", "user")], list(file = basename(old), user = "Ana"))
    expect_false(is.null(m$request))
    expect_identical(quiet(do.call(dw_api_fetch, c(list(k[[1]], k[[2]]), k[[4]]))), out)
  }
  expect_identical(r$calls$n, 0L)
  expect_identical(codes(), rep(c("FETCH_OLD_FORMAT", "FETCH_NOT_DEPOSITED"), 4))
  expect_identical(unique(dw_warnings()$fetched_by), "Ana")
})

test_that("an .rds that would not read back the same stays as it is", {
  r <- frozen_roots()
  old_copy(r$sandbox, "github_raw", "z", data.frame(code = c("004", "008")), list(owner_repo = "o/r", path = "a.csv"))
  expect_message(out <- dw_api_fetch("github_raw", "z"), "could not be converted", fixed = TRUE)
  expect_identical(out$code, c("004", "008"))
  expect_identical(list.files(file.path(r$sandbox, "_apis", "github_raw")), c("z.rds", "z.rds.provenance.json"))
})

test_that("a reviewer reads an .rds, writes nothing, and is still told of another request", {
  r <- frozen_roots(mode = "reviewer")
  old_copy(r$canon, "json_get", "j", list(a = 1L), list(url = "https://x.org/a.json"))
  expect_warning(out <- suppressMessages(dw_api_fetch("json_get", "j", url = "https://x.org/a.json")), class = "FETCH_OLD_FORMAT")
  expect_identical(out, list(a = 1L))
  expect_false(dir.exists(file.path(r$sandbox, "_apis")))
  expect_error(quiet(dw_api_fetch("json_get", "j", url = "https://x.org/b.json")), class = "FETCH_REQUEST_DIFFERS")
})

test_that("a copy only Python can read stops, and nothing is fetched", {
  r <- frozen_roots()
  old_copy(r$sandbox, "http", "h", "x", list(url = "https://x.org/a.txt"), ext = "pkl")
  expect_error(dw_api_fetch("http", "h", url = "https://x.org/a.txt"), "the format Python used before v0.21.0", fixed = TRUE)
  expect_identical(r$calls$n, 0L)
})

test_that("records from before v0.21.0 are compared when they can be", {
  spec <- function(args, api = "csv", lang = NULL) .dw_record_request(
    list(metadata = list(fetch_args = args), written_with = if (!is.null(lang)) list(language = lang)), api)
  expect_identical(spec("url=https://x.org/a.csv"), list(url = "https://x.org/a.csv"))
  expect_identical(spec("owner_repo=o/r, ref=main, path=a.csv", "github_raw"),
                   list(owner_repo = "o/r", path = "a.csv", ref = "main"))
  expect_null(spec("something else"))
  expect_identical(names(spec(list(url = "u", sep = ";"), lang = "Python")), c("python:sep", "url"))
  expect_identical(names(spec(list(url = "u", sep = ";"))), c("?:sep", "url"))

  r <- frozen_roots()
  d <- file.path(r$sandbox, "_apis", "csv"); dir.create(d, recursive = TRUE)
  put <- function(args) {
    writeLines("a\n1", file.path(d, "k.csv"))
    writeLines(jsonlite::toJSON(list(user = "Ana", metadata = list(fetch_args = args)), auto_unbox = TRUE),
               file.path(d, "k.csv.provenance.json"))
  }
  put(list(url = "u", sep = ";"))
  expect_message(dw_api_fetch("csv", "k", url = "u"), class = "FETCH_REQUEST_NOT_COMPARED")
  expect_error(dw_api_fetch("csv", "k", url = "v"), class = "FETCH_REQUEST_DIFFERS")
  put("free text")
  expect_message(dw_api_fetch("csv", "k", url = "v"), class = "FETCH_REQUEST_NOT_COMPARED")
})

test_that("an argument given several times is the same request as in an old record", {
  r <- frozen_roots()
  d <- file.path(r$sandbox, "_apis", "uis"); dir.create(d, recursive = TRUE)
  put <- function(meta) {
    writeLines("a\n1", file.path(d, "k.csv"))
    # jsonlite makes the repeated names unique, as in the records of that time.
    writeLines(jsonlite::toJSON(list(user = "Ana", written_with = list(language = "R"), metadata = meta), auto_unbox = TRUE),
               file.path(d, "k.csv.provenance.json"))
  }
  ask <- function(...) dw_api_fetch("uis", "k", params = list(...))
  put(list(fetch_args = list(params = list(indicator = "A", indicator = "B", indicator = "C", start = 2000))))
  expect_match(readLines(file.path(d, "k.csv.provenance.json")), "indicator.2", all = FALSE, fixed = TRUE)
  expect_no_error(ask(indicator = "A", indicator = "B", indicator = "C", start = 2000))
  expect_no_error(ask(indicator = c("A", "B", "C"), start = 2000))
  expect_error(ask(indicator = "A", indicator = "C", indicator = "B", start = 2000), "frozen A, B, C, asked A, C, B")
  expect_error(ask(indicator = "A", indicator = "B", start = 2000), "frozen A, B, C, asked A, B")
  # A name of the call's own, and a record that has the request, are taken as written.
  put(list(fetch_args = list(params = list(x = "A", x.1 = "B"))))
  expect_no_error(ask(x = "A", x.1 = "B"))
  put(list(request = list(params.x = "A", params.x.1 = "B")))
  expect_error(ask(x = "A", x = "B"), class = "FETCH_REQUEST_DIFFERS")
})

test_that("ext refuses a format one language alone reads, and another format for text", {
  frozen_roots()
  for (e in c("rds", ".RDS", "pkl")) expect_error(dw_api_fetch("csv", "k", ext = e), "is not used for a frozen fetch", fixed = TRUE)
  expect_error(dw_api_fetch("http", "k", ext = "csv"), "is kept as .txt", fixed = TRUE)
  expect_error(dw_api_fetch("github_raw", "k", path = "a.csv", ext = "txt"), "is kept as .csv", fixed = TRUE)
})

test_that("two copies under one github_raw key: the call has to say which", {
  r <- frozen_roots()
  quiet(dw_api_fetch("github_raw", "g", owner_repo = "o/r", path = "a.csv"))
  writeLines("{}", file.path(r$sandbox, "_apis", "github_raw", "g.json"))
  expect_error(dw_api_fetch("github_raw", "g"), "more than one frozen copy: g.csv, g.json", fixed = TRUE)
  expect_s3_class(dw_api_fetch("github_raw", "g", ext = "csv"), "data.frame")
})

test_that("a github_raw key is taken, whatever the type of the file", {
  r <- frozen_roots()
  quiet(dw_api_fetch("github_raw", "g", owner_repo = "o/r", path = "a.csv"))
  expect_error(dw_api_fetch("github_raw", "g", owner_repo = "o/r", path = "b.json"),
               "path: frozen a.csv, asked b.json", fixed = TRUE)
  expect_error(dw_api_fetch("github_raw", "g", owner_repo = "o/r", path = "b.json", overwrite = TRUE),
               "g is frozen as .csv, and this call asks for a .json", fixed = TRUE)
  expect_identical(r$calls$n, 1L)
})

test_that("an object with no text is not taken for the same request", {
  r <- frozen_roots()
  ask <- function(type, ...) dw_api_fetch("csv", "c", url = "https://x.org/a.csv", col_types = type, ...)
  quiet(ask(readr::cols(id = "c")))
  dw_warnings(clear = TRUE)
  expect_message(ask(readr::cols(id = "d")), "was not compared with this call: col_types", fixed = TRUE)
  expect_identical(codes(), "FETCH_REQUEST_NOT_COMPARED")
  expect_no_message(ask(readr::cols(id = "d"), ignore_args = "col_types"))
})

test_that("NULL in place of a default is another request", {
  r <- frozen_roots()
  seen <- NULL
  local_mocked_bindings(.dw_read_sdmx = function(...) { seen <<- list(...)$flowRef; data.frame(a = 1) })
  quiet(dw_api_fetch("ilo", "i", flowRef = "F", key = "all", version = NULL))
  expect_identical(seen, "F")
  expect_identical(record(file.path(r$sandbox, "_apis", "ilo", "i.csv"))$metadata$request$version, "<none>")
  expect_error(dw_api_fetch("ilo", "i", flowRef = "F", key = "all"), "version: frozen (none), asked 1.0", fixed = TRUE)
})

test_that("what http passes on to httr is part of the request", {
  r <- frozen_roots()
  quiet(dw_api_fetch("http", "h", url = "https://x.org/a.txt", query = list(id = 1)))
  expect_error(dw_api_fetch("http", "h", url = "https://x.org/a.txt", query = list(id = 2)),
               "query.id: frozen 1, asked 2", fixed = TRUE)
  expect_no_error(dw_api_fetch("http", "h", url = "https://x.org/a.txt", query = list(id = 1)))
  expect_identical(r$calls$n, 1L)
})

test_that("an option the reader of a text copy does not take stops, with a frozen copy too", {
  r <- frozen_roots()
  expect_error(dw_api_fetch("json_get", "j", url = "https://x.org/a.json", query = list(id = 2)), "got query.", fixed = TRUE)
  quiet(dw_api_fetch("json_get", "j", url = "https://x.org/a.json"))
  expect_error(dw_api_fetch("json_get", "j", url = "https://x.org/a.json", simplify = FALSE), "got simplify.", fixed = TRUE)
  expect_identical(r$calls$n, 1L)
})

# Every name here is taken for a credential, in a URL and as an argument.
CREDENTIALS <- c("token", "accessKey", "subscription-key", "providerKey", "X-Amz-Signature", "X-Amz-Credential", "api_key")
NOT_CREDENTIALS <- c("indicator", "author", "keyword", "design")

test_that("which names are credentials", {
  # The same lists in python/tests/test_dw_api_frozen.py and stata/tests/test_dw_api_frozen.do.
  expect_true(all(.dw_redact_hit(CREDENTIALS)))
  expect_false(any(.dw_redact_hit(c(NOT_CREDENTIALS, "key", "key.mode"))))
  for (n in c(CREDENTIALS, "key", "sig", "access%5Fkey")) {
    expect_identical(.dw_redact_url(paste0("https://x.org/a?q=1&", n, "=ABC#f")),
                     paste0("https://x.org/a?q=1&", n, "=<redacted>#f"))
  }
  for (n in NOT_CREDENTIALS) {
    expect_identical(.dw_redact_url(paste0("https://x.org/a?", n, "=ABC")), paste0("https://x.org/a?", n, "=ABC"))
  }
  who <- paste0("user", ":", "p@ss")
  expect_identical(.dw_redact_url(paste0("https://", who, "@x.org/a@b")), "https://<redacted>@x.org/a@b")
})

test_that("no credential in the message of a failed call", {
  skip_if_not_installed("httr")
  local_mocked_bindings(GET = function(url, ...) {
    stop(structure(class = c("curl_error", "error", "condition"), list(message = "Could not resolve host", call = NULL)))
  }, .package = "httr")
  err <- expect_error(.dw_http_call("GET", "https://x.org/a?q=1&token=ABC"), "https://x.org/a?q=1&token=<redacted>", fixed = TRUE)
  expect_no_match(conditionMessage(err), "ABC", fixed = TRUE)
})

test_that("the conversion hides a credential the old record shows", {
  r <- frozen_roots()
  old_copy(r$sandbox, "json_get", "k", list(a = c(1.5, 2)), list(url = "https://x.org/a.json?token=ABC"))
  quiet(dw_api_fetch("json_get", "k"))
  f <- file.path(r$sandbox, "_apis", "json_get", "k.json")
  expect_false(any(grepl("ABC", readLines(paste0(f, ".provenance.json")), fixed = TRUE)))
  expect_identical(record(f)$metadata$fetch_args$url, "https://x.org/a.json?token=<redacted>")
})

test_that("an .rds of JSON is converted only when it says what was sent", {
  amb <- .dw_json_ambiguous
  from <- function(s) jsonlite::fromJSON(s)
  expect_true(amb(from('{"id": ["004"]}')))
  expect_true(amb(from('{"a": [1, 2], "b": {"c": "x"}}')))
  expect_true(amb(from('[{"a": 1, "b": ["x"]}, {"a": 2, "b": ["x", "y"]}]')))
  expect_false(amb(from('{"a": [1, 2], "b": null, "c": {"d": ["x", "y"]}}')))
  expect_false(amb(from('[{"a": 1, "b": "x"}, {"a": 2, "b": "y"}]')))
  expect_false(amb(from("[[1, 2], [3, 4]]")))
  r <- frozen_roots()
  x <- from('{"id": ["004"], "flag": [true]}')
  old <- old_copy(r$sandbox, "json_get", "k", x, list(url = "https://x.org/a.json"))
  expect_message(out <- dw_api_fetch("json_get", "k"), "could not be converted", fixed = TRUE)
  expect_identical(out, x)
  expect_identical(list.files(dirname(old), "\\.json$"), "k.rds.provenance.json")
})

test_that("overwrite replaces a copy that is in the deposit only", {
  r <- frozen_roots()
  quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv"))
  file.copy(file.path(r$sandbox, "_apis"), r$canon, recursive = TRUE)
  unlink(file.path(r$sandbox, "_apis"), recursive = TRUE)
  expect_identical(nrow(quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv", overwrite = TRUE))), 2L)
  expect_true(file.exists(file.path(r$sandbox, "_apis", "csv", "k.csv")))
  expect_identical(r$calls$n, 2L)
})

test_that("an old record differs only when it shows a difference", {
  r <- frozen_roots()
  f <- file.path(r$sandbox, "_apis", "uis", "u.csv")
  dir.create(dirname(f), recursive = TRUE)
  writeLines(c("a", "1"), f)
  put <- function(params) {
    jsonlite::write_json(list(metadata = list(fetch_args = list(params = params))), paste0(f, ".provenance.json"), auto_unbox = TRUE)
  }
  put(list(lat = 12.345678))                    # written with four decimals
  quiet(dw_api_fetch("uis", "u", params = list(lat = 12.345678)))
  expect_error(dw_api_fetch("uis", "u", params = list(lat = 12.346)), "params.lat: frozen 12.3457, asked 12.346", fixed = TRUE)
  put(list(author = "<redacted>"))              # hidden by the old rule
  dw_warnings(clear = TRUE)
  quiet(dw_api_fetch("uis", "u", params = list(author = "WHO")))
  expect_identical(codes(), c("FETCH_REQUEST_NOT_COMPARED", "FETCH_NOT_DEPOSITED"))
})

test_that("a session that reads a copy the deposit does not have says so, on each read", {
  r <- frozen_roots()
  call <- function(...) quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv", ...))
  call()                                         # dw_save() puts it in the deposit too
  call()
  expect_identical(codes(), "FETCH_NEW")
  theirs <- file.path(r$canon, "_apis", "csv", "k.csv")
  mine <- file.path(r$sandbox, "_apis", "csv", "k.csv")
  writeBin(charToRaw(gsub("\n", "\r\n", paste0(paste(readLines(mine), collapse = "\n"), "\n"))), theirs)
  dw_warnings(clear = TRUE)
  call()                                         # other line endings are not other data
  expect_identical(nrow(dw_warnings()), 0L)

  writeLines(c("id,v", "004,9"), theirs)
  expect_warning(dw_api_fetch("csv", "k"), "FETCH_NOT_DEPOSITED: The copy of csv/k read here is not in the deposit: the deposit's is another one, fetched at ", fixed = TRUE)
  expect_match(dw_warnings()$fix, "with the folder _superseded; or, if the deposit's copy is the right one", fixed = TRUE)
  unlink(paste0(theirs, c("", ".provenance.json")))
  dw_warnings(clear = TRUE)
  for (i in 1:2) call()
  expect_identical(codes(), rep("FETCH_NOT_DEPOSITED", 2))
  expect_match(dw_warnings()$message[[1]], "the deposit does not have it", fixed = TRUE)
  expect_identical(dw_warnings()$level, rep("warning", 2))

  local_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)   # with no copy in the deposit, a reviewer reads the local one
  dw_warnings(clear = TRUE)
  call()
  expect_identical(codes(), c("FETCH_NOT_DEPOSITED", "USE_LOCAL_COPY"))

  local_state(teamsRawDataCanonical = r$sandbox)               # one folder: nothing to compare
  dw_warnings(clear = TRUE)
  call()
  expect_identical(nrow(dw_warnings()), 0L)
})

test_that("the deposit's file is not read when its record and its size settle it", {
  r <- frozen_roots()
  quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv"))
  theirs <- normalizePath(file.path(r$canon, "_apis", "csv", "k.csv"), winslash = "/")
  hash <- .dw_sha256_file
  read <- character()
  local_mocked_bindings(.dw_sha256_file = function(path, ...) {
    read <<- c(read, normalizePath(path, winslash = "/", mustWork = FALSE))
    hash(path, ...)
  })
  quiet(dw_api_fetch("csv", "k"))
  expect_false(theirs %in% read)
  writeLines(c("id,v", "004,9"), theirs)                       # another size: the record is not enough
  dw_warnings(clear = TRUE)
  quiet(dw_api_fetch("csv", "k"))
  expect_true(theirs %in% read)
  expect_identical(codes(), "FETCH_NOT_DEPOSITED")
})

test_that("a deposit that cannot be written leaves a new fetch with FETCH_NOT_DEPOSITED", {
  r <- frozen_roots()
  local_mocked_bindings(.dw_mirror_to_teams = function(...) FALSE)
  quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv"))
  expect_identical(codes(), c("FETCH_NEW", "FETCH_NOT_DEPOSITED"))
})

test_that("ignore_args takes a name with a dot", {
  expect_identical(.dw_arg_name(c("r:key.mode", "params.indicator"), c("key", "key.mode", "params")), c("key.mode", "params"))
})

test_that("a record that cannot be written leaves no file behind", {
  f <- file.path(withr::local_tempdir(), "a.csv")
  writeLines("a", paste0(f, ".tmp"))
  writeLines("old", paste0(f, ".provenance.json"))
  expect_error(.dw_commit(paste0(f, ".tmp"), f, record = function() stop("no record")), "no record", fixed = TRUE)
  expect_identical(list.files(dirname(f)), "a.csv.provenance.json")
  expect_identical(readLines(paste0(f, ".provenance.json")), "old")
})

test_that("wb_indicators stops, says what to use, and where an old copy is (#616)", {
  r <- frozen_roots()
  expect_error(dw_api_fetch("wb_indicators", "w"), "wbstats::wb_indicators()", fixed = TRUE)
  f <- old_copy(r$canon, "wb_indicators", "w", data.frame(a = 1), list())
  expect_error(dw_api_fetch("wb_indicators", "w"), basename(f), fixed = TRUE)
})

test_that("a save that cannot take its final name puts the old record back", {
  d <- withr::local_tempdir()
  local_state(dw_mode = NA_character_)
  f <- file.path(d, "a.csv")
  dw_save(data.frame(a = 1), f, verbose = FALSE)
  before <- readLines(paste0(f, ".provenance.json"))
  local_mocked_bindings(file.rename = function(...) FALSE, Sys.sleep = function(...) NULL, .package = "base")
  expect_error(dw_save(data.frame(a = 2), f, overwrite = TRUE, verbose = FALSE), "Atomic rename")
  expect_identical(readLines(paste0(f, ".provenance.json")), before)
  expect_error(dw_save(data.frame(a = 2), file.path(d, "b.csv"), verbose = FALSE), "Atomic rename")
  expect_identical(sort(list.files(d)), c("a.csv", "a.csv.provenance.json"))
})
