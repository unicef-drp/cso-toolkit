# Regression tests for dw_aggregate_groupings() (#18).
#
# Strategy: drop a fixture CSV at the cache path of the WB population
# fetch and freeze a synthetic region release (helper-regions.R), then
# exercise the merge / aggregate / concatenate pipeline without
# hitting the network.

.dw_aggregate_groupings_pop_fixture <- function() {
  data.frame(
    iso3c    = c("BFA", "MLI", "NER", "TCD", "SEN"),
    country  = c("Burkina Faso", "Mali", "Niger", "Chad", "Senegal"),
    date     = rep(2023, 5),
    value    = c(23e6, 23e6, 27e6, 18e6, 17e6),
    stringsAsFactors = FALSE
  )
}

.dw_aggregate_groupings_taxonomy_fixture <- function() {
  data.frame(
    REF_AREA = c("BFA", "MLI", "NER", "TCD", "SEN", "AGO", "MOZ"),
    GROUP   = c("WCA", "WCA", "WCA", "ESA", "WCA", "ESA", "ESA"),
    stringsAsFactors = FALSE
  )
}

.dw_aggregate_groupings_seed_caches <- function(root, groupings = NULL, env = parent.frame()) {
  # WB population cache
  wb_dir <- file.path(root, "_apis", "wb")
  dir.create(wb_dir, recursive = TRUE)
  write.csv(.dw_aggregate_groupings_pop_fixture(),
            file = file.path(wb_dir, "wb_population_sp_pop_totl.csv"),
            row.names = FALSE)

  # The region release, frozen for the calling test
  if (is.null(groupings)) groupings <- .dw_aggregate_groupings_taxonomy_fixture()
  local_region_release(groupings, root = root, .frame = env)
}

test_that("dw_aggregate_groupings appends regional aggregate rows to country-level input", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "MLI", "NER", "TCD", "SEN"),
    INDICATOR   = rep("MyInd", 5),
    TIME_PERIOD = rep(2023, 5),
    OBS_VALUE   = c(0.50, 0.45, 0.60, 0.30, 0.55),
    stringsAsFactors = FALSE
  )
  out <- dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb")

  expect_s3_class(out, "data.frame")
  expect_true(nrow(out) > nrow(national))
  # Two regions in the fixture: WCA + ESA
  region_rows <- out[out$REF_AREA %in% c("WCA", "ESA"), , drop = FALSE]
  expect_equal(nrow(region_rows), 2L)
  # Aggregates should be in [0, 1] (we passed proportions). Post-#27,
  # the regional values land in the caller's `value` column
  # (OBS_VALUE here), NOT in a parallel "Aggregate" column.
  expect_true(all(!is.na(region_rows$OBS_VALUE)))
  expect_true(all(region_rows$OBS_VALUE >= 0 & region_rows$OBS_VALUE <= 1))
  # Population-weighted (fixture populations 23, 23, 27, 17 million in
  # WCA): (0.50*23 + 0.45*23 + 0.60*27 + 0.55*17) / 90. The unweighted
  # mean would be 0.525. ESA has TCD only.
  wca <- region_rows$OBS_VALUE[region_rows$REF_AREA == "WCA"]
  expect_equal(wca, 47.4 / 90, tolerance = 1e-9)
  expect_equal(region_rows$OBS_VALUE[region_rows$REF_AREA == "ESA"], 0.30)
})

test_that("dw_aggregate_groupings renames Aggregate to caller's value column (#27)", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "MLI", "NER", "TCD", "SEN"),
    INDICATOR   = rep("MyInd", 5),
    TIME_PERIOD = rep(2023, 5),
    OBS_VALUE   = c(0.50, 0.45, 0.60, 0.30, 0.55),
    stringsAsFactors = FALSE
  )
  out <- dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb")

  # The caller's `value` column must exist on the output and carry the
  # regional aggregate values for the regional rows.
  expect_true("OBS_VALUE" %in% names(out))
  # The literal "Aggregate" column from dw_aggregate_data_v2() must NOT
  # leak through to the dw_aggregate_groupings output (pre-#27 it stayed because
  # dw_aggregate_groupings never renamed it back to the caller's value name).
  expect_false("Aggregate" %in% names(out))

  region_rows <- out[out$REF_AREA %in% c("WCA", "ESA"), , drop = FALSE]
  # Anchor: the assertion below is meaningless without regional rows.
  # `any(is.na(empty))` returns FALSE and would vacuously pass; pin the
  # row count to the fixture's two regions (WCA + ESA) so future
  # groupings changes that drop regional rows fail this test loudly
  # rather than silently. (Copilot, PR #77.)
  expect_equal(nrow(region_rows), 2L)
  expect_false(
    any(is.na(region_rows$OBS_VALUE)),
    info = "Regional rows have NA in caller's value column (pre-#27 bug)"
  )
})

test_that("dw_aggregate_groupings errors on value-arg collision with metadata col (#27)", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "MLI"),
    INDICATOR   = c("A", "A"),
    TIME_PERIOD = c(2023, 2023),
    # User unwisely names their value column after dw_aggregate_data_v2's
    # built-in metadata column.
    Pop_Covered = c(0.5, 0.5),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_aggregate_groupings(national, value = "Pop_Covered", pop_source = "wb"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_aggregate_groupings")
  expect_match(conditionMessage(err), "Pop_Covered")
})

test_that("dw_aggregate_groupings errors when a `by` column is missing (Copilot #21.2)", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  # `by` defaults to c("INDICATOR", "TIME_PERIOD") -- the input is
  # missing TIME_PERIOD, so the validation should fire with the
  # toolkit envelope rather than fall through to a tidyselect error.
  no_tp <- data.frame(
    REF_AREA  = c("BFA", "MLI"),
    INDICATOR = c("A", "A"),
    OBS_VALUE = c(0.5, 0.5),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_aggregate_groupings(no_tp, value = "OBS_VALUE", pop_source = "wb"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_aggregate_groupings")
  expect_match(conditionMessage(err), "TIME_PERIOD")
})

test_that("dw_aggregate_groupings errors when value column is missing", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  bad <- data.frame(
    REF_AREA  = c("BFA", "MLI"),
    INDICATOR = c("A", "B"),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_aggregate_groupings(bad, value = "OBS_VALUE", pop_source = "wb"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_aggregate_groupings")
  expect_match(conditionMessage(err), "OBS_VALUE")
})

test_that("dw_aggregate_groupings warns when a country code is in no region", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "XXX"),   # XXX is in no region
    INDICATOR   = rep("MyInd", 2),
    TIME_PERIOD = rep(2023, 2),
    OBS_VALUE   = c(0.50, 0.10),
    stringsAsFactors = FALSE
  )
  expect_warning(
    out <- dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb"),
    regexp = "in no group of any grouping"
  )
  # XXX still appears as a country row in the input echo
  expect_true("XXX" %in% out$REF_AREA)
})

test_that("dw_aggregate_groupings accepts a sector-specific weight column", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA       = c("BFA", "MLI", "NER", "TCD", "SEN"),
    INDICATOR      = rep("MyInd", 5),
    TIME_PERIOD    = rep(2023, 5),
    OBS_VALUE      = c(0.50, 0.45, 0.60, 0.30, 0.55),
    births_under5  = c(1.0e6, 0.9e6, 1.1e6, 0.6e6, 0.5e6),
    stringsAsFactors = FALSE
  )
  out <- dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb",
                    weight = "births_under5")
  region_rows <- out[out$REF_AREA %in% c("WCA", "ESA"), , drop = FALSE]
  expect_equal(nrow(region_rows), 2L)
  # Weighted by births (1.0, 0.9, 1.1, 0.5 million in WCA), not by
  # population (47.4 / 90) and not unweighted (0.525).
  wca <- region_rows$OBS_VALUE[region_rows$REF_AREA == "WCA"]
  expect_equal(wca, 1.84 / 3.5, tolerance = 1e-9)
})

test_that("dw_aggregate_groupings errors on an unknown weight column name", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "MLI"),
    INDICATOR   = c("A", "A"),
    TIME_PERIOD = c(2023, 2023),
    OBS_VALUE   = c(0.5, 0.5),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_aggregate_groupings(national, value = "OBS_VALUE", weight = "no_such_column"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_aggregate_groupings")
  expect_match(conditionMessage(err), "no_such_column")
})

test_that("dw_aggregate_groupings reviewer-mode with empty caches raises the envelope", {
  d <- local_tempdir()
  # NO seeding -- caches are missing on purpose.
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE,
              dw_frozen_root = file.path(d, "_frozen"),
              dw_mode = "reviewer")

  national <- data.frame(
    REF_AREA    = c("BFA"),
    INDICATOR   = c("A"),
    TIME_PERIOD = c(2023),
    OBS_VALUE   = c(0.5),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_groupings")
  expect_match(conditionMessage(err), "Reviewer mode forbids fetching from the network", fixed = TRUE)
})

# ---- QA revisit, apis-aggregation-vendoring gaps 27, 40, 41 and 73 ----
# Fixture arithmetic: WCA = BFA, MLI, NER, SEN with values 0.50, 0.45,
# 0.60, 0.55 and populations 23, 23, 27, 17 million -> 47.4 / 90; ESA = TCD.

reg_national <- function(...) {
  data.frame(
    REF_AREA    = c("BFA", "MLI", "NER", "TCD", "SEN"),
    INDICATOR   = rep("MyInd", 5),
    TIME_PERIOD = rep(2023, 5),
    OBS_VALUE   = c(0.50, 0.45, 0.60, 0.30, 0.55),
    ...,
    stringsAsFactors = FALSE
  )
}

reg_setup <- function(groupings = NULL, raw = NULL, env = parent.frame()) {
  d <- local_tempdir(.frame = env)
  .dw_aggregate_groupings_seed_caches(d, groupings = groupings, env = env)
  if (!is.null(raw)) local_region_release(raw = raw, root = d, .frame = env)
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_apis_allowed = FALSE,
              .frame = env)
  d
}

reg_value <- function(out, area, col = "OBS_VALUE") out[[col]][out$REF_AREA == area]

test_that("dw_aggregate_groupings refuses a non-frame, and a region file without recognised columns", {
  reg_setup()
  err <- expect_error(dw_aggregate_groupings(as.list(reg_national()), value = "OBS_VALUE", pop_source = "wb", verbose = FALSE),
                      "`data` must be a data frame", fixed = TRUE)
  expect_envelope(err, "dw_aggregate_groupings")
  reg_setup(raw = data.frame(code = "BFA", grp = "WCA"))
  err <- expect_error(dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", verbose = FALSE),
                      "lacks recognised columns", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "Got: code, grp", fixed = TRUE)
})

test_that("rows of the release without a region code are dropped, and their countries are named", {
  reg_setup(groupings = data.frame(
    REF_AREA = c("BFA", "MLI", "NER", "TCD", "SEN"),
    GROUP   = c("WCA", "WCA", "", "ESA", NA),
    stringsAsFactors = FALSE))
  w <- expect_warning(out <- dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", verbose = FALSE),
                      "2 country code(s) in no group of any grouping", fixed = TRUE)
  expect_envelope(w, "dw_aggregate_groupings")
  expect_match(conditionMessage(w), "NER, SEN", fixed = TRUE)
  expect_setequal(setdiff(out$REF_AREA, reg_national()$REF_AREA), c("WCA", "ESA"))
  expect_equal(reg_value(out, "WCA"), (0.50 * 23 + 0.45 * 23) / 46, tolerance = 1e-9)
})

test_that("every grouping is aggregated by default, and a country counts in each of its regions", {
  # WCA and ESA split the five countries; SSA, in the same grouping, holds
  # all of them; INC_LOW, in a second grouping, holds two.
  reg_setup(groupings = data.frame(
    REF_AREA = c("BFA", "MLI", "NER", "SEN", "TCD", "BFA", "MLI", "NER", "SEN", "TCD", "NER", "TCD"),
    GROUP   = c("WCA", "WCA", "WCA", "WCA", "ESA", rep("SSA", 5), "INC_LOW", "INC_LOW"),
    GROUPING = c(rep("TEST_REGIONS", 10), "TEST_INCOME", "TEST_INCOME"),
    stringsAsFactors = FALSE))
  out <- dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", verbose = FALSE)
  expect_setequal(setdiff(out$REF_AREA, reg_national()$REF_AREA), c("WCA", "ESA", "SSA", "INC_LOW"))
  expect_identical(nrow(out), 9L)
  expect_equal(reg_value(out, "WCA"), 47.4 / 90, tolerance = 1e-9)
  expect_equal(reg_value(out, "ESA"), 0.30, tolerance = 1e-9)
  expect_equal(reg_value(out, "SSA"), (47.4 + 0.30 * 18) / 108, tolerance = 1e-9)
  expect_equal(reg_value(out, "INC_LOW"), (0.60 * 27 + 0.30 * 18) / 45, tolerance = 1e-9)
  # One grouping only
  expect_warning(
    one <- dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", groupings = "TEST_INCOME", verbose = FALSE),
    "3 country code(s) in no group of grouping(s) TEST_INCOME", fixed = TRUE)
  expect_identical(setdiff(one$REF_AREA, reg_national()$REF_AREA), "INC_LOW")
  # A grouping the release does not have
  err <- expect_error(dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", groupings = "UNICEF_REP_REG_GLOBAL",
                                 verbose = FALSE), "Unknown grouping(s): UNICEF_REP_REG_GLOBAL", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "TEST_INCOME, TEST_REGIONS", fixed = TRUE)
})

test_that("ref reads another frozen release", {
  d <- reg_setup()
  local_region_release(data.frame(REF_AREA = c("BFA", "TCD"), GROUP = "OTHER", stringsAsFactors = FALSE),
                       root = d, ref = grouping_ref("d"))
  withr::local_options(list(dw.grouping_ref = grouping_ref("a")))
  expect_warning(
    out <- dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", ref = grouping_ref("d"), verbose = FALSE),
    "3 country code(s) in no group of any grouping", fixed = TRUE)
  expect_identical(setdiff(out$REF_AREA, reg_national()$REF_AREA), "OTHER")
  expect_equal(reg_value(out, "OTHER"), (0.50 * 23 + 0.30 * 18) / 41, tolerance = 1e-9)
})

test_that("the unmapped-country warning carries the envelope and the count", {
  reg_setup()
  d <- reg_national()
  d$REF_AREA[2] <- "XXX"
  w <- expect_warning(out <- dw_aggregate_groupings(d, value = "OBS_VALUE", pop_source = "wb", verbose = FALSE),
                      "1 country code(s) in no group of any grouping", fixed = TRUE)
  expect_envelope(w, "dw_aggregate_groupings")
  expect_match(conditionMessage(w), "excluded from the group aggregates: XXX", fixed = TRUE)
  expect_equal(reg_value(out, "WCA"), (0.50 * 23 + 0.60 * 27 + 0.55 * 17) / 67, tolerance = 1e-9)
})

test_that("country rows come back unchanged, first; no weight or Aggregate column is added", {
  reg_setup()
  national <- reg_national()
  out <- as.data.frame(dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb", verbose = FALSE))
  expect_identical(out[seq_len(nrow(national)), names(national)], national)
  expect_identical(out$REF_AREA[-seq_len(nrow(national))], c("ESA", "WCA"))
  expect_false(any(c("Aggregate", ".cso_population") %in% names(out)))
  expect_true(all(names(national) %in% names(out)))
})

test_that("a year without population takes each country's latest", {
  # The population cache has 2023 only; data for 2024 uses it.
  reg_setup()
  d <- reg_national()
  d$TIME_PERIOD <- 2024
  out <- dw_aggregate_groupings(d, value = "OBS_VALUE", pop_source = "wb", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 47.4 / 90, tolerance = 1e-9)
})

test_that("without TIME_PERIOD the population merges on REF_AREA alone", {
  reg_setup()
  d <- reg_national()
  d$TIME_PERIOD <- NULL
  out <- dw_aggregate_groupings(d, value = "OBS_VALUE", pop_source = "wb", by = "INDICATOR", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 47.4 / 90, tolerance = 1e-9)
  expect_identical(nrow(out), 7L)
})

test_that("years given as text give the same regional values", {
  reg_setup()
  d <- reg_national()
  d$TIME_PERIOD <- as.character(d$TIME_PERIOD)
  out <- dw_aggregate_groupings(d, value = "OBS_VALUE", pop_source = "wb", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 47.4 / 90, tolerance = 1e-9)
})

test_that("a value column other than OBS_VALUE is weighted by population, not by the data's OBS_VALUE", {
  reg_setup()
  d <- reg_national()
  names(d)[names(d) == "OBS_VALUE"] <- "rate"
  d$OBS_VALUE <- c(1, 1, 1, 1, 1000)   # an unrelated column in the data
  out <- dw_aggregate_groupings(d, value = "rate", pop_source = "wb", verbose = FALSE)
  expect_equal(reg_value(out, "WCA", "rate"), 47.4 / 90, tolerance = 1e-9)
  # And with no OBS_VALUE in the data at all.
  d$OBS_VALUE <- NULL
  out <- dw_aggregate_groupings(d, value = "rate", pop_source = "wb", verbose = FALSE)
  expect_equal(reg_value(out, "WCA", "rate"), 47.4 / 90, tolerance = 1e-9)
  expect_false("OBS_VALUE" %in% names(out))
})

test_that("method is passed on to dw_aggregate_data_v2", {
  reg_setup()
  w <- c(1, 1, 1, 1, 1)
  out <- dw_aggregate_groupings(reg_national(units = w), value = "OBS_VALUE", weight = "units",
                    method = "mean", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 0.525, tolerance = 1e-9)
  out <- dw_aggregate_groupings(reg_national(units = w), value = "OBS_VALUE", weight = "units",
                    method = "total", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 2.10, tolerance = 1e-9)
})

test_that("groupings and overwrite are validated under dw_aggregate_groupings' own name", {
  reg_setup()
  for (bad in list(character(0), 1L, NA_character_)) {
    err <- expect_error(dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", groupings = bad, verbose = FALSE),
                        "`groupings` must be a character vector of grouping codes", fixed = TRUE)
    expect_envelope(err, "dw_aggregate_groupings")
  }
  for (bad in list(1, "yes", NA, NULL)) {
    err <- expect_error(dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", overwrite = bad, verbose = FALSE),
                        "`overwrite` must be TRUE or FALSE", fixed = TRUE)
    expect_envelope(err, "dw_aggregate_groupings")
  }
})

test_that("overwrite fetches the release again in producer mode, and only then", {
  d <- reg_setup()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  calls <- 0L
  fetched <- NULL
  local_mocked_bindings(.dw_grouping_download = function(ref, dest) {
    calls <<- calls + 1L
    con <- file(dest, open = "wb")
    utils::write.csv(region_release_frame(data.frame(REF_AREA = c("BFA", "TCD"), GROUP = "FETCHED",
                                                     stringsAsFactors = FALSE)),
                     con, row.names = FALSE)
    close(con)
    fetched <<- dest
    TRUE
  }, .dw_grouping_remote_blob = function(ref) .dw_git_blob_id(fetched))
  out <- dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", verbose = FALSE)
  expect_identical(calls, 0L)                                      # the frozen copy is read
  expect_true("WCA" %in% out$REF_AREA)
  expect_warning(
    out <- dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", overwrite = TRUE, verbose = FALSE),
    "3 country code(s) in no group of any grouping", fixed = TRUE)
  expect_identical(calls, 1L)
  expect_identical(setdiff(out$REF_AREA, reg_national()$REF_AREA), "FETCHED")
})

test_that("a first fetch and the request to deposit are shown, and verbose = FALSE hides them", {
  d <- reg_setup()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  fetched <- NULL
  local_mocked_bindings(.dw_grouping_download = function(ref, dest) {
    con <- file(dest, open = "wb")
    utils::write.csv(region_release_frame(.dw_aggregate_groupings_taxonomy_fixture()), con, row.names = FALSE)
    close(con)
    fetched <<- dest
    TRUE
  }, .dw_grouping_remote_blob = function(ref) .dw_git_blob_id(fetched))
  shown <- testthat::capture_messages(
    dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", ref = grouping_ref("c"), verbose = TRUE))
  expect_true(any(grepl("fetching the region release", shown, fixed = TRUE)))
  expect_true(any(grepl("deposit it with country_region.csv.provenance.json", shown, fixed = TRUE)))
  quiet <- testthat::capture_messages(
    dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", ref = grouping_ref("9"), verbose = FALSE))
  expect_false(any(grepl("dw_groupings", quiet, fixed = TRUE)))
})

test_that("the release is fetched without dw_apis_allowed, and never in reviewer mode", {
  # A frozen remote file follows dw_use(<url>): reviewer mode alone forbids
  # the fetch. The population cache still needs no network here.
  d <- reg_setup()
  calls <- 0L
  fetched <- NULL
  local_mocked_bindings(.dw_grouping_download = function(ref, dest) {
    calls <<- calls + 1L
    con <- file(dest, open = "wb")
    utils::write.csv(region_release_frame(.dw_aggregate_groupings_taxonomy_fixture()), con, row.names = FALSE)
    close(con)
    fetched <<- dest
    TRUE
  }, .dw_grouping_remote_blob = function(ref) .dw_git_blob_id(fetched))
  local_state(dw_mode = "producer", dw_apis_allowed = FALSE, dw_frozen_root = file.path(d, "_frozen"))
  dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", ref = grouping_ref("c"), verbose = FALSE)
  expect_identical(calls, 1L)
  local_state(dw_mode = "reviewer", dw_apis_allowed = TRUE)
  err <- expect_error(dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", ref = grouping_ref("9"), verbose = FALSE),
                      "Reviewer mode forbids fetching from the network", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_identical(calls, 1L)
})

test_that("a region code in two groupings is refused until one grouping is named", {
  shared <- data.frame(
    REF_AREA = c("BFA", "MLI", "BFA", "TCD"),
    GROUP   = "SHARED",
    GROUPING = c("G_A", "G_A", "G_B", "G_B"),
    stringsAsFactors = FALSE
  )
  reg_setup(groupings = shared)
  err <- expect_error(dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", verbose = FALSE),
                      "1 group code(s) belong to more than one grouping of this release: SHARED", fixed = TRUE)
  expect_envelope(err, "dw_aggregate_groupings")
  expect_warning(
    out <- dw_aggregate_groupings(reg_national(), value = "OBS_VALUE", pop_source = "wb", groupings = "G_B", verbose = FALSE),
    "3 country code(s) in no group of grouping(s) G_B", fixed = TRUE)
  expect_equal(reg_value(out, "SHARED"), (0.50 * 23 + 0.30 * 18) / 41, tolerance = 1e-9)
})

test_that("the World Bank's weights are estimates without asking, and a projection of them stops", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_apis_allowed = FALSE)
  national <- data.frame(REF_AREA = c("BFA", "MLI"), INDICATOR = "X", TIME_PERIOD = 2025L, OBS_VALUE = c(1, 3))
  dw_warnings(clear = TRUE)
  suppressWarnings(dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb", verbose = FALSE))
  w <- dw_warnings(clear = TRUE)
  expect_identical(w$message[w$code == "POP_OPTIONS"],
                   "weight=population; pop_source=wb; pop_type=estimate (default); for 2025 each country has its latest population.")
  expect_error(suppressWarnings(dw_aggregate_groupings(national, value = "OBS_VALUE", pop_source = "wb", pop_type = "projection", verbose = FALSE)),
               "The World Bank source has no projections here", fixed = TRUE)
})

test_that("the UN's weights are estimates unless the call asks for a projection, and other years stop", {
  d <- local_tempdir()
  .dw_aggregate_groupings_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_apis_allowed = FALSE)
  dir.create(file.path(d, "_apis", "csv"))
  write.csv(data.frame(REF_AREA = rep(c("BFA", "MLI"), each = 2), INDICATOR = "DM_POP_TOT", RESIDENCE = "_T", SEX = "_T",
                       AGE = "_T", TIME_PERIOD = c(2023, 2025), OBS_VALUE = c(10, 10, 30, 10), UNIT_MULTIPLIER = 3,
                       OBS_STATUS = c("PRED", "PR")),
            file.path(d, "_apis", "csv", "un_population_total.csv"), row.names = FALSE)
  x <- function(...) data.frame(REF_AREA = rep(c("BFA", "MLI"), times = ...length()), INDICATOR = "X",
                                TIME_PERIOD = rep(c(...), each = 2), OBS_VALUE = c(1, 3))
  q <- function(data, ...) suppressWarnings(dw_aggregate_groupings(data, value = "OBS_VALUE", verbose = FALSE, ...))
  wca <- function(...) {out <- q(...); out$OBS_VALUE[out$REF_AREA == "WCA"]}
  both <- c("estimate", "projection")

  expect_equal(wca(x(2023)), 2.5)
  expect_equal(wca(x(2025), pop_type = "projection"), 2)
  expect_equal(sort(wca(x(2023, 2025), pop_type = both)), c(2, 2.5))
  # Without TIME_PERIOD: the latest estimate
  expect_equal(wca(x(2025)[-3], by = "INDICATOR"), 2.5)

  stops <- function(text, ...) expect_envelope(expect_error(q(...), text, fixed = TRUE), "dw_aggregate_groupings")
  ahead <- "The UN's last estimate is for 2023; 2025 would be a projection.\n  Fix: pass pop_type = \"projection\" to ask for it, or pop_type = c("
  stops(ahead, x(2025))
  stops(ahead, x(2023, 2025))
  stops("The UN has estimates, not projections, up to 2023; the call asks for 2023.\n  Fix: pass pop_type = \"estimate\"",
        x(2023, 2025), pop_type = "projection")
  stops("The UN has no population for 2101", x(2101), pop_type = both)
  stops("A projection needs a year.\n  Fix: give the data a TIME_PERIOD", x(2025)[-3], by = "INDICATOR", pop_type = "projection")
  stops("`pop_type` must be \"estimate\", \"projection\" or both", x(2023), pop_type = "actual")
  stops("`pop_source` must be \"un\" or \"wb\"", x(2023), pop_source = "who")
  # A row whose TIME_PERIOD is not a year has no weight, and does not stop
  y <- x(2023, NA)
  expect_equal(wca(y, by = "INDICATOR"), 2.5)
})
