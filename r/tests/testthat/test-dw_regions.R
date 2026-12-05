# Regression tests for dw_regions() (#18).
#
# Strategy: drop fixture CSVs at the cache paths for both the WB
# population fetch and the GitHub-raw region taxonomy, then exercise
# the merge / aggregate / concatenate pipeline without hitting the
# network.

.dw_regions_pop_fixture <- function() {
  data.frame(
    iso3c    = c("BFA", "MLI", "NER", "TCD", "SEN"),
    country  = c("Burkina Faso", "Mali", "Niger", "Chad", "Senegal"),
    date     = rep(2023, 5),
    value    = c(23e6, 23e6, 27e6, 18e6, 17e6),
    stringsAsFactors = FALSE
  )
}

.dw_regions_taxonomy_fixture <- function() {
  data.frame(
    REF_AREA = c("BFA", "MLI", "NER", "TCD", "SEN", "AGO", "MOZ"),
    REGION   = c("WCA", "WCA", "WCA", "ESA", "WCA", "ESA", "ESA"),
    stringsAsFactors = FALSE
  )
}

.dw_regions_seed_caches <- function(root) {
  # WB population cache
  wb_dir <- file.path(root, "_apis", "wb")
  dir.create(wb_dir, recursive = TRUE)
  write.csv(.dw_regions_pop_fixture(),
            file = file.path(wb_dir, "wb_population_sp_pop_totl.csv"),
            row.names = FALSE)

  # github_raw default extension is rds, so saveRDS at the rds cache path
  gh_dir <- file.path(root, "_apis", "github_raw")
  dir.create(gh_dir, recursive = TRUE)
  saveRDS(.dw_regions_taxonomy_fixture(),
          file = file.path(gh_dir, "regions_unicef_rep_reg_global.rds"))
}

test_that("dw_regions appends regional aggregate rows to country-level input", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "MLI", "NER", "TCD", "SEN"),
    INDICATOR   = rep("MyInd", 5),
    TIME_PERIOD = rep(2023, 5),
    OBS_VALUE   = c(0.50, 0.45, 0.60, 0.30, 0.55),
    stringsAsFactors = FALSE
  )
  out <- dw_regions(national, value = "OBS_VALUE")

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

test_that("dw_regions renames Aggregate to caller's value column (#27)", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "MLI", "NER", "TCD", "SEN"),
    INDICATOR   = rep("MyInd", 5),
    TIME_PERIOD = rep(2023, 5),
    OBS_VALUE   = c(0.50, 0.45, 0.60, 0.30, 0.55),
    stringsAsFactors = FALSE
  )
  out <- dw_regions(national, value = "OBS_VALUE")

  # The caller's `value` column must exist on the output and carry the
  # regional aggregate values for the regional rows.
  expect_true("OBS_VALUE" %in% names(out))
  # The literal "Aggregate" column from aggregate_data_v2() must NOT
  # leak through to the dw_regions output (pre-#27 it stayed because
  # dw_regions never renamed it back to the caller's value name).
  expect_false("Aggregate" %in% names(out))

  region_rows <- out[out$REF_AREA %in% c("WCA", "ESA"), , drop = FALSE]
  # Anchor: the assertion below is meaningless without regional rows.
  # `any(is.na(empty))` returns FALSE and would vacuously pass; pin the
  # row count to the fixture's two regions (WCA + ESA) so future
  # taxonomy changes that drop regional rows fail this test loudly
  # rather than silently. (Copilot, PR #77.)
  expect_equal(nrow(region_rows), 2L)
  expect_false(
    any(is.na(region_rows$OBS_VALUE)),
    info = "Regional rows have NA in caller's value column (pre-#27 bug)"
  )
})

test_that("dw_regions errors on value-arg collision with metadata col (#27)", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "MLI"),
    INDICATOR   = c("A", "A"),
    TIME_PERIOD = c(2023, 2023),
    # User unwisely names their value column after aggregate_data_v2's
    # built-in metadata column.
    Pop_Covered = c(0.5, 0.5),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_regions(national, value = "Pop_Covered"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_regions")
  expect_match(conditionMessage(err), "Pop_Covered")
})

test_that("dw_regions errors when a `by` column is missing (Copilot #21.2)", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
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
    dw_regions(no_tp, value = "OBS_VALUE"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_regions")
  expect_match(conditionMessage(err), "TIME_PERIOD")
})

test_that("dw_regions errors when value column is missing", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  bad <- data.frame(
    REF_AREA  = c("BFA", "MLI"),
    INDICATOR = c("A", "B"),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_regions(bad, value = "OBS_VALUE"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_regions")
  expect_match(conditionMessage(err), "OBS_VALUE")
})

test_that("dw_regions warns when a country code is missing from the taxonomy", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE)

  national <- data.frame(
    REF_AREA    = c("BFA", "XXX"),   # XXX not in taxonomy
    INDICATOR   = rep("MyInd", 2),
    TIME_PERIOD = rep(2023, 2),
    OBS_VALUE   = c(0.50, 0.10),
    stringsAsFactors = FALSE
  )
  expect_warning(
    out <- dw_regions(national, value = "OBS_VALUE"),
    regexp = "taxonomy"
  )
  # XXX still appears as a country row in the input echo
  expect_true("XXX" %in% out$REF_AREA)
})

test_that("dw_regions accepts a sector-specific weight column", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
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
  out <- dw_regions(national, value = "OBS_VALUE",
                    weight = "births_under5")
  region_rows <- out[out$REF_AREA %in% c("WCA", "ESA"), , drop = FALSE]
  expect_equal(nrow(region_rows), 2L)
  # Weighted by births (1.0, 0.9, 1.1, 0.5 million in WCA), not by
  # population (47.4 / 90) and not unweighted (0.525).
  wca <- region_rows$OBS_VALUE[region_rows$REF_AREA == "WCA"]
  expect_equal(wca, 1.84 / 3.5, tolerance = 1e-9)
})

test_that("dw_regions errors on an unknown weight column name", {
  d <- local_tempdir()
  .dw_regions_seed_caches(d)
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
    dw_regions(national, value = "OBS_VALUE", weight = "no_such_column"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_regions")
  expect_match(conditionMessage(err), "no_such_column")
})

test_that("dw_regions reviewer-mode with empty caches raises the envelope", {
  d <- local_tempdir()
  # NO seeding -- caches are missing on purpose.
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_apis_allowed = FALSE,
              dw_mode = "reviewer")

  national <- data.frame(
    REF_AREA    = c("BFA"),
    INDICATOR   = c("A"),
    TIME_PERIOD = c(2023),
    OBS_VALUE   = c(0.5),
    stringsAsFactors = FALSE
  )
  err <- tryCatch(
    dw_regions(national, value = "OBS_VALUE"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_api")
  expect_match(conditionMessage(err), "Reviewer mode forbids live API calls", fixed = TRUE)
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

reg_setup <- function(taxonomy = NULL, env = parent.frame()) {
  d <- local_tempdir(.frame = env)
  .dw_regions_seed_caches(d)
  if (!is.null(taxonomy)) {
    saveRDS(taxonomy, file.path(d, "_apis", "github_raw", "regions_unicef_rep_reg_global.rds"))
  }
  local_state(teamsRawData = d, teamsRawDataCanonical = d, dw_apis_allowed = FALSE,
              .frame = env)
  d
}

reg_value <- function(out, area, col = "OBS_VALUE") out[[col]][out$REF_AREA == area]

test_that("dw_regions refuses a non-frame, and a taxonomy without recognised columns", {
  reg_setup()
  err <- expect_error(dw_regions(as.list(reg_national()), value = "OBS_VALUE", verbose = FALSE),
                      "`data` must be a data frame", fixed = TRUE)
  expect_envelope(err, "dw_regions")
  reg_setup(taxonomy = data.frame(code = "BFA", grp = "WCA"))
  err <- expect_error(dw_regions(reg_national(), value = "OBS_VALUE", verbose = FALSE),
                      "lacks recognised country / region columns", fixed = TRUE)
  expect_envelope(err, "dw_regions")
  expect_match(conditionMessage(err), "Got: code, grp", fixed = TRUE)
})

test_that("dw_regions reads alternate taxonomy column names and drops rows without a region", {
  reg_setup(taxonomy = data.frame(
    ISO3          = c("BFA", "MLI", "NER", "TCD", "SEN"),
    UNICEF_REGION = c("WCA", "WCA", "", "ESA", NA),
    stringsAsFactors = FALSE))
  w <- expect_warning(out <- dw_regions(reg_national(), value = "OBS_VALUE", verbose = FALSE),
                      "2 country code(s) not in taxonomy 'UNICEF_REP_REG_GLOBAL'", fixed = TRUE)
  expect_envelope(w, "dw_regions")
  expect_match(conditionMessage(w), "NER, SEN", fixed = TRUE)
  expect_setequal(setdiff(out$REF_AREA, reg_national()$REF_AREA), c("WCA", "ESA"))
  expect_equal(reg_value(out, "WCA"), (0.50 * 23 + 0.45 * 23) / 46, tolerance = 1e-9)
})

test_that("the unmapped-country warning carries the envelope and the count", {
  reg_setup()
  d <- reg_national()
  d$REF_AREA[2] <- "XXX"
  w <- expect_warning(out <- dw_regions(d, value = "OBS_VALUE", verbose = FALSE),
                      "1 country code(s) not in taxonomy", fixed = TRUE)
  expect_envelope(w, "dw_regions")
  expect_match(conditionMessage(w), "excluded from regional aggregates: XXX", fixed = TRUE)
  expect_equal(reg_value(out, "WCA"), (0.50 * 23 + 0.60 * 27 + 0.55 * 17) / 67, tolerance = 1e-9)
})

test_that("country rows come back unchanged, first; no weight or Aggregate column is added", {
  reg_setup()
  national <- reg_national()
  out <- as.data.frame(dw_regions(national, value = "OBS_VALUE", verbose = FALSE))
  expect_identical(out[seq_len(nrow(national)), names(national)], national)
  expect_identical(out$REF_AREA[-seq_len(nrow(national))], c("ESA", "WCA"))
  expect_false(any(c("Aggregate", "OBS_VALUE.pop") %in% names(out)))
  expect_true(all(names(national) %in% names(out)))
})

test_that("a year without population takes each country's latest", {
  # The population cache has 2023 only; data for 2024 uses it.
  reg_setup()
  d <- reg_national()
  d$TIME_PERIOD <- 2024
  out <- dw_regions(d, value = "OBS_VALUE", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 47.4 / 90, tolerance = 1e-9)
})

test_that("without TIME_PERIOD the population merges on REF_AREA alone", {
  reg_setup()
  d <- reg_national()
  d$TIME_PERIOD <- NULL
  out <- dw_regions(d, value = "OBS_VALUE", by = "INDICATOR", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 47.4 / 90, tolerance = 1e-9)
  expect_identical(nrow(out), 7L)
})

test_that("years given as text give the same regional values", {
  reg_setup()
  d <- reg_national()
  d$TIME_PERIOD <- as.character(d$TIME_PERIOD)
  out <- dw_regions(d, value = "OBS_VALUE", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 47.4 / 90, tolerance = 1e-9)
})

test_that("a value column other than OBS_VALUE is weighted by population, not by the data's OBS_VALUE", {
  reg_setup()
  d <- reg_national()
  names(d)[names(d) == "OBS_VALUE"] <- "rate"
  d$OBS_VALUE <- c(1, 1, 1, 1, 1000)   # an unrelated column in the data
  out <- dw_regions(d, value = "rate", verbose = FALSE)
  expect_equal(reg_value(out, "WCA", "rate"), 47.4 / 90, tolerance = 1e-9)
  # And with no OBS_VALUE in the data at all.
  d$OBS_VALUE <- NULL
  out <- dw_regions(d, value = "rate", verbose = FALSE)
  expect_equal(reg_value(out, "WCA", "rate"), 47.4 / 90, tolerance = 1e-9)
  expect_false("OBS_VALUE" %in% names(out))
})

test_that("method is passed on to aggregate_data_v2", {
  reg_setup()
  w <- c(1, 1, 1, 1, 1)
  out <- dw_regions(reg_national(units = w), value = "OBS_VALUE", weight = "units",
                    method = "mean", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 0.525, tolerance = 1e-9)
  out <- dw_regions(reg_national(units = w), value = "OBS_VALUE", weight = "units",
                    method = "total", verbose = FALSE)
  expect_equal(reg_value(out, "WCA"), 2.10, tolerance = 1e-9)
})
