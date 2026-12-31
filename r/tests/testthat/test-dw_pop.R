# Regression tests for dw_pop() (#17).
#
# Strategy: drop a fixture CSV at the cache path the helper looks up,
# then exercise the latest-year, year-filter, and country-filter branches
# without hitting the network.

.dw_pop_fixture <- function() {
  # Three countries x three years, with one missing-row case so the
  # complete-case filter is exercised.
  data.frame(
    iso3c        = c("BFA", "BFA", "BFA",
                     "MLI", "MLI", "MLI",
                     "NER", "NER", "NER",
                     "XXX"),
    country      = c("Burkina Faso", "Burkina Faso", "Burkina Faso",
                     "Mali", "Mali", "Mali",
                     "Niger", "Niger", "Niger",
                     "Bogus"),
    date         = c(2021, 2022, 2023,
                     2021, 2022, 2023,
                     2021, 2022, 2023,
                     2023),
    value        = c(22.1e6, 22.6e6, 23.2e6,
                     21.9e6, 22.6e6, 23.3e6,
                     25.1e6, 26.2e6, 27.2e6,
                     NA),
    stringsAsFactors = FALSE
  )
}

test_that("dw_pop returns latest year per country by default", {
  d <- local_tempdir()
  cache_dir <- file.path(d, "_apis", "wb")
  dir.create(cache_dir, recursive = TRUE)
  write.csv(.dw_pop_fixture(),
            file = file.path(cache_dir, "wb_population_sp_pop_totl.csv"),
            row.names = FALSE)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  out <- dw_pop(source = "wb")
  expect_s3_class(out, "data.frame")
  expect_equal(names(out), c("REF_AREA", "TIME_PERIOD", "OBS_VALUE"))
  # Three countries with valid rows; bogus XXX has NA OBS_VALUE -> dropped
  expect_equal(nrow(out), 3L)
  # Every row should be from 2023 (latest)
  expect_true(all(out$TIME_PERIOD == 2023L))
  expect_setequal(out$REF_AREA, c("BFA", "MLI", "NER"))
})

test_that("dw_pop with year=2022 returns one year per country", {
  d <- local_tempdir()
  cache_dir <- file.path(d, "_apis", "wb")
  dir.create(cache_dir, recursive = TRUE)
  write.csv(.dw_pop_fixture(),
            file = file.path(cache_dir, "wb_population_sp_pop_totl.csv"),
            row.names = FALSE)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  out <- dw_pop(source = "wb", year = 2022)
  expect_equal(nrow(out), 3L)
  expect_true(all(out$TIME_PERIOD == 2022L))
})

test_that("dw_pop with countries filter returns only the named ISO3 codes", {
  d <- local_tempdir()
  cache_dir <- file.path(d, "_apis", "wb")
  dir.create(cache_dir, recursive = TRUE)
  write.csv(.dw_pop_fixture(),
            file = file.path(cache_dir, "wb_population_sp_pop_totl.csv"),
            row.names = FALSE)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  out <- dw_pop(source = "wb", countries = c("BFA", "MLI"))
  expect_setequal(out$REF_AREA, c("BFA", "MLI"))
})

test_that("dw_pop reviewer-mode with empty cache raises the envelope", {
  d <- local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE,
              dw_mode = "reviewer")

  err <- tryCatch(
    dw_pop(source = "wb", fetch_key = "never_cached_pop_key"),
    error = identity
  )
  expect_s3_class(err, "error")
  # dw_api_fetch's reviewer lock (.dw_require_no_api) raises the envelope.
  expect_envelope(err, function_name = "dw_api")
  expect_match(conditionMessage(err), "Reviewer mode forbids live API calls", fixed = TRUE)
})

test_that("dw_pop drops a row with a blank country code, as Python does", {
  # A blank cell in a cached CSV reads back as "" in R and as missing in
  # Python. Both mean the row has no country code, so neither is a country.
  d <- local_tempdir()
  cache_dir <- file.path(d, "_apis", "wb")
  dir.create(cache_dir, recursive = TRUE)
  writeBin(charToRaw("iso3c,country,date,value\nBFA,Burkina Faso,2023,23.2\n,Region,2023,999\n"),
           file.path(cache_dir, "wb_population_sp_pop_totl.csv"))
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  out <- dw_pop(source = "wb", verbose = FALSE)
  expect_equal(out$REF_AREA, "BFA")
  expect_equal(nrow(dw_pop(source = "wb", year = 2023, verbose = FALSE)), 1L)
})

test_that("dw_pop sorts output by REF_AREA + TIME_PERIOD ascending", {
  d <- local_tempdir()
  cache_dir <- file.path(d, "_apis", "wb")
  dir.create(cache_dir, recursive = TRUE)
  write.csv(.dw_pop_fixture(),
            file = file.path(cache_dir, "wb_population_sp_pop_totl.csv"),
            row.names = FALSE)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  out <- dw_pop(source = "wb", year = c(2021, 2022, 2023))
  # 3 countries x 3 years = 9 rows
  expect_equal(nrow(out), 9L)
  expect_equal(out$REF_AREA, sort(out$REF_AREA))
})

# ---- Lined up with python/tests/test_dw_pop.py (QA revisit,
# apis-aggregation-vendoring gaps 26, 50-52, 71) ----

# Write the cache as CSV text, so R and Python read the same bytes.
pop_cache <- function(text, env = parent.frame()) {
  d <- local_tempdir(.frame = env)
  dir.create(file.path(d, "_apis", "wb"), recursive = TRUE)
  f <- file.path(d, "_apis", "wb", "wb_population_sp_pop_totl.csv")
  writeBin(charToRaw(text), f)
  jsonlite::write_json(list(sha256 = digest::digest(file = f, algo = "sha256")),
                       paste0(f, ".provenance.json"), auto_unbox = TRUE)
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_apis_allowed = FALSE,
              .frame = env)
  d
}

test_that("rows come back by country, then year, whatever the cache order", {
  pop_cache("iso3c,date,value\nMLI,2023,3\nBFA,2022,2\nMLI,2021,4\nBFA,2021,1\n")
  out <- dw_pop(source = "wb", year = c(2021, 2022, 2023), verbose = FALSE)
  expect_identical(out$REF_AREA, c("BFA", "BFA", "MLI", "MLI"))
  expect_identical(out$TIME_PERIOD, c(2021L, 2022L, 2021L, 2023L))
  expect_identical(out$OBS_VALUE, c(1, 2, 4, 3))
  expect_identical(names(out), c("REF_AREA", "TIME_PERIOD", "OBS_VALUE"))
})

test_that("a scalar country, and countries or years given as a factor or other vector", {
  pop_cache("iso3c,date,value\nBFA,2022,2\nMLI,2023,3\nNER,2023,5\n")
  expect_identical(dw_pop(source = "wb", countries = "NER", verbose = FALSE)$REF_AREA, "NER")
  out <- dw_pop(source = "wb", countries = factor(c("MLI", "NER")), year = c(2023L), verbose = FALSE)
  expect_identical(out$REF_AREA, c("MLI", "NER"))
})

test_that("a row whose year or value is not a number is dropped, without a warning", {
  pop_cache("iso3c,date,value\nBFA,2023,2\nMLI,20x3,3\nNER,2023,n/a\n")
  expect_no_warning(out <- dw_pop(source = "wb", verbose = FALSE))
  expect_identical(out$REF_AREA, "BFA")
})

test_that("a value column named after the indicator, and iso2c codes, are read", {
  pop_cache("iso3c,date,SP.POP.TOTL\nBFA,2023,2\n")
  expect_identical(dw_pop(source = "wb", verbose = FALSE)$OBS_VALUE, 2)
  pop_cache("iso2c,date,value\nBF,2023,2\n")
  expect_identical(dw_pop(source = "wb", verbose = FALSE)$REF_AREA, "BF")
})

test_that("an unexpected cache shape is refused with the envelope", {
  pop_cache("a,b\n1,2\n")
  err <- expect_error(dw_pop(source = "wb", verbose = FALSE), "missing one of (iso, date, value) columns", fixed = TRUE)
  expect_envelope(err, "dw_pop")
  expect_match(conditionMessage(err), "Got columns: a, b", fixed = TRUE)
})

test_that("overwrite, indicator and fetch_key reach dw_api_fetch", {
  seen <- NULL
  local_mocked_bindings(dw_api_fetch = function(...) {
    seen <<- list(...)
    data.frame(iso3c = "BFA", date = 2023, SP.DYN.LE00.IN = 61, check.names = FALSE)
  })
  out <- dw_pop(source = "wb", indicator = "SP.DYN.LE00.IN", overwrite = TRUE, fetch_key = "k", verbose = FALSE)
  expect_identical(seen[c("api", "fetch_key", "overwrite", "indicator")],
                   list(api = "wb", fetch_key = "k", overwrite = TRUE, indicator = "SP.DYN.LE00.IN"))
  expect_identical(out$OBS_VALUE, 61)
})
