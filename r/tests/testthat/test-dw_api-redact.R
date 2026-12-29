# dw_api_fetch() must not write credentials into the cache's provenance.
#
# The fetch arguments go into the sidecar's metadata (fetch_args) so a
# reviewer can see how a cache was made. Python replaces the value of any
# key that looks like a credential with "<redacted>" (_redact_sensitive);
# R wrote fetch_args as given, so a token passed to an R fetch reached the
# deposit's .provenance.json. The fetcher is stubbed: nothing goes to the
# network.

test_that("dw_api_fetch redacts credentials in the provenance fetch_args", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_mode = "producer", dw_apis_allowed = TRUE)
  local_mocked_bindings(.api_fetch_csv = function(...) data.frame(a = 1:2))

  dw_api_fetch("csv", fetch_key = "k", url = "https://example.org/x.csv",
               token = "s3cret-token",
               headers = list(Authorization = "Bearer s3cret-bearer"),
               params = list(api_key = "s3cret-key", q = "kept"),
               verbose = FALSE)

  sidecar <- file.path(d, "_apis", "csv", "k.csv.provenance.json")
  expect_true(file.exists(sidecar))
  text <- paste(readLines(sidecar, warn = FALSE), collapse = "\n")
  expect_false(grepl("s3cret", text, fixed = TRUE))

  args <- jsonlite::read_json(sidecar)$metadata$fetch_args
  expect_equal(args$token, "<redacted>")
  expect_equal(args$headers, "<redacted>")
  expect_equal(args$params$api_key, "<redacted>")
  expect_equal(args$params$q, "kept")
  expect_equal(args$url, "https://example.org/x.csv")
})

test_that(".dw_redact_sensitive matches Python's key rule", {
  x <- list(Token = 1, oauth_client = 2, PASSWORD = 3, passwd = 4,
            my_secret = 5, apikey = 6, api_key = 7, Cookie = 8,
            bearer_x = 9, private_key = 10, headers = list(a = 1),
            nested = list(list(auth = "x", keep = "y")), indicator = "SP.POP.TOTL")
  r <- .dw_redact_sensitive(x)
  for (k in c("Token", "oauth_client", "PASSWORD", "passwd", "my_secret", "apikey",
              "api_key", "Cookie", "bearer_x", "private_key", "headers")) {
    expect_identical(r[[k]], "<redacted>", info = k)
  }
  expect_identical(r$nested[[1]]$auth, "<redacted>")
  expect_identical(r$nested[[1]]$keep, "y")
  expect_identical(r$indicator, "SP.POP.TOTL")
  expect_identical(.dw_redact_sensitive(list()), list())
  expect_identical(.dw_redact_sensitive("plain"), "plain")
})
