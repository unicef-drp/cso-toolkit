# dw_pop() with the UN population (#589).
#
# The parity case pop_un checks the figures, the messages and the stops in the
# three languages. Here: what a producer's session fetches and freezes, and
# frozen copies that cannot be used. Mirrors: python/tests/test_dw_pop_un.py
# and stata/tests/test_dw_pop.do.

.un_frozen <- function(env = parent.frame()) {
  d <- withr::local_tempdir(.local_envir = env)
  dir.create(file.path(d, "_apis", "csv"), recursive = TRUE)
  for (f in sprintf("un_population_%s.csv", c("total", "total_by_sex", "age_2023", "age_2025"))) {
    file.copy(fixture_path(f), file.path(d, "_apis", "csv", f))
  }
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE, .frame = env)
  d
}
.un_quiet <- function(...) suppressMessages(suppressWarnings(dw_pop(source = "un", ..., verbose = FALSE)))
.un_bytes <- function(f) readBin(f, "raw", file.size(f))

test_that("the UN file is fetched once and frozen as text", {
  d <- .un_frozen()
  calls <- 0L
  local_mocked_bindings(.dw_pop_wpp_file = function() {
    calls <<- calls + 1L
    to <- tempfile(fileext = ".csv.gz"); file.copy(fixture_path("un_population_wpp.csv.gz"), to); to
  })
  first <- .un_quiet(year = 2025, type = "projection", scenario = "high")
  copy <- file.path(d, "_apis", "un_wpp", "un_population_scenarios.csv")
  expect_identical(.un_bytes(copy), .un_bytes(fixture_path("un_population_scenarios.csv")))
  expect_match(paste(readLines(paste0(copy, ".provenance.json")), collapse = ""), "WPP2024_TotalPopulationBySex.csv.gz", fixed = TRUE)
  expect_identical(.un_quiet(year = 2025, type = "projection", scenario = "high"), first)
  expect_identical(calls, 1L)
  # The total is fetched again too: from the fixture, not from the network.
  local_mocked_bindings(.api_fetch_csv = function(url, ...) as.data.frame(.dw_cells_as_sent(fixture_path("un_population_total.csv"))))
  .un_quiet(year = 2025, type = "projection", scenario = "low", overwrite = TRUE)
  expect_identical(calls, 2L)
})

test_that("the medium scenario alone does not need the UN file", {
  .un_frozen()
  local_mocked_bindings(.dw_pop_wpp_file = function() stop("fetched"))
  medium <- .un_quiet(year = 2025, type = "projection", scenario = "medium")
  expect_equal(medium, .un_quiet(year = 2025, type = "projection"), ignore_attr = TRUE)
  # Estimates only: the scenario changes nothing, and nothing is fetched.
  out <- .un_quiet(year = 2023, type = c("estimate", "projection"), scenario = "high")
  expect_identical(unique(out$SCENARIO), "estimate")
})

test_that("the URLs name the year and the dataset", {
  d <- .un_frozen()
  seen <- list()
  local_mocked_bindings(dw_api_fetch = function(api, fetch_key, url, ...) {
    seen[[fetch_key]] <<- url
    utils::read.csv(file.path(d, "_apis", "csv", paste0(fetch_key, ".csv")))
  })
  .un_quiet(year = c(2023, 2025), type = c("estimate", "projection"), age = "5")
  expect_match(seen$un_population_age_2023, "UNPD_DEMOGRAPHY", fixed = TRUE)
  expect_match(seen$un_population_age_2025, "UNPD_DM_PROJECTIONS", fixed = TRUE)
  expect_match(seen$un_population_age_2025, "startPeriod=2025&endPeriod=2025", fixed = TRUE)
})

test_that("a missing single age stops the call", {
  d <- .un_frozen()
  p <- file.path(d, "_apis", "csv", "un_population_age_2023.csv")
  x <- readLines(p); writeLines(x[!startsWith(x, "AAA,DM_POP_TOT_AGE,_T,_T,Y07,")], p)
  expect_error(.un_quiet(year = 2023, age = "6-11"), "[cso_toolkit.dw_pop] Single ages are missing for AAA in 2023, so 6-11", fixed = TRUE)
  expect_identical(nrow(.un_quiet(year = 2023, age = "8-11")), 3L)
})

test_that("a copy without the columns stops and names them", {
  d <- .un_frozen()
  dir.create(file.path(d, "_apis", "un_wpp"))
  writeLines(c("a,b", "1,2"), file.path(d, "_apis", "un_wpp", "un_population_scenarios.csv"))
  expect_error(.un_quiet(year = 2025, type = "projection", scenario = "low"),
               "Unexpected answer from the UN Population Division: missing column", fixed = TRUE)
  writeLines(c("a,b", "1,2"), file.path(d, "_apis", "csv", "un_population_total.csv"))
  expect_error(.un_quiet(), "Unexpected answer from the UNICEF Data Warehouse: missing column", fixed = TRUE)
})

test_that("the options are in the result and in the warnings", {
  .un_frozen()
  dw_warnings(clear = TRUE)
  out <- suppressMessages(suppressWarnings(dw_pop(year = 2025, type = "projection", countries = c("AAA", "BBB"), verbose = FALSE)))
  expect_equal(attr(out, "dw_pop_options"), list(
    source = "un", type = "projection", scenario = "medium", year = 2025, age = "all ages", sex = "_T",
    countries = c("AAA", "BBB"), defaults = c("source", "scenario", "age", "sex")))
  got <- dw_warnings(clear = TRUE)
  expect_identical(got$level[startsWith(got$code, "POP_")], c("note", "warning"))
})

test_that("countries limits who is warned about", {
  .un_frozen()
  dw_warnings(clear = TRUE)
  .un_quiet(year = 2023, age = "0-4", countries = "AAA")
  expect_false("POP_AGES_DIFFER" %in% dw_warnings(clear = TRUE)$code)
})
