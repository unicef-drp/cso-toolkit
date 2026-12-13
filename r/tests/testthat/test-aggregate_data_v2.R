# dw_aggregate_data_v2(): every method's value, the coverage columns, the
# threshold, the output flags and the refusals, against one hand-computed
# example. Mirrors python/tests/test_aggregate_data_v2.py (QA revisit,
# apis-aggregation-vendoring gaps 19-21, 32-37).
#
#   REF_AREA region value pop
#   A        R1     10    100
#   B        R1     20    300
#   C        R1     NA    100   (no value: counts in the population only)
#   D        R2     50    200
#   E        R2     30    200
#   F        NA     99   1000   (no region: dropped before anything)
#
# R1: mean 15, weighted mean (1000 + 6000) / 400 = 17.5, sum 30 / 500 * 100
#     = 6, total 30, proportion (10 + 60) / 400 * 100 = 17.5 with 70
#     affected; 400 of 500 covered (0.8); 2 of 3 countries.
# R2: mean 40, weighted mean 40, sum 80 / 400 * 100 = 20, total 80,
#     proportion 160 / 400 * 100 = 40 with 160 affected; covered 1; 2 of 2.
# WORLD (F dropped): mean 27.5, weighted mean 23000 / 800 = 28.75, sum
#     110 / 900 * 100, total 110, proportion 230 / 800 * 100 = 28.75 with
#     230 affected; covered 800 / 900; 4 of 5 countries.

agg_example <- function() {
  data.frame(
    REF_AREA = c("A", "B", "C", "D", "E", "F"),
    region   = c("R1", "R1", "R1", "R2", "R2", NA),
    value    = c(10, 20, NA, 50, 30, 99),
    pop      = c(100, 300, 100, 200, 200, 1000),
    stringsAsFactors = FALSE
  )
}

agg <- function(...) {
  out <- dw_aggregate_data_v2(agg_example(), value = "value", weight = "pop",
                           by = "region", verbose = FALSE, ...)
  as.data.frame(out)
}

row_of <- function(out, g) out[out$region == g, , drop = FALSE]

test_that("each method gives the hand-computed value per group and for the world", {
  want <- list(
    mean          = c(R1 = 15,   R2 = 40, WORLD = 27.5),
    weighted_mean = c(R1 = 17.5, R2 = 40, WORLD = 28.75),
    sum           = c(R1 = 6,    R2 = 20, WORLD = 110 / 900 * 100),
    total         = c(R1 = 30,   R2 = 80, WORLD = 110),
    proportion    = c(R1 = 17.5, R2 = 40, WORLD = 28.75)
  )
  for (m in names(want)) {
    out <- agg(method = m)
    expect_identical(out$region, c("R1", "R2", "WORLD"), info = m)
    expect_equal(out$Aggregate, unname(want[[m]]), tolerance = 1e-12, info = m)
  }
})

test_that("the coverage and population columns hold the hand-computed values", {
  out <- agg(method = "proportion", total.population = TRUE, number.affected = TRUE)
  expect_identical(names(out), c("region", "Aggregate", "Pop_Covered",
                                 "Country_Coverage", "Total_Countries",
                                 "Total_Population", "Data_Population",
                                 "Number_Affected"))
  expect_equal(out$Pop_Covered, c(0.8, 1, 800 / 900), tolerance = 1e-12)
  expect_equal(out$Country_Coverage, c(2, 2, 4))
  expect_equal(out$Total_Countries, c(3, 2, 5))
  expect_equal(out$Total_Population, c(500, 400, 900))
  expect_equal(out$Data_Population, c(400, 400, 800))
  expect_equal(out$Number_Affected, c(70, 160, 230))
})

test_that("a coverage threshold blanks groups and the world row below it", {
  out <- agg(coverage_threshold = 0.9)
  expect_true(is.na(row_of(out, "R1")$Aggregate))           # 0.8 covered
  expect_equal(row_of(out, "R2")$Aggregate, 40)              # 1.0 covered
  expect_true(is.na(row_of(out, "WORLD")$Aggregate))        # 0.889 covered
  out <- agg(coverage_threshold = 0.85)
  expect_true(is.na(row_of(out, "R1")$Aggregate))
  expect_equal(row_of(out, "WORLD")$Aggregate, 28.75)
  # The threshold applies to total too.
  out <- agg(method = "total", coverage_threshold = 0.9)
  expect_identical(is.na(out$Aggregate), c(TRUE, FALSE, TRUE))
})

test_that("total of a group with no values is 0", {
  d <- rbind(agg_example(),
             data.frame(REF_AREA = "G", region = "R3", value = NA, pop = 50))
  out <- as.data.frame(dw_aggregate_data_v2(d, "value", "pop", "region",
                                         method = "total", verbose = FALSE))
  expect_identical(row_of(out, "R3")$Aggregate, 0)
})

test_that("global = FALSE leaves out the world row; the flags pick the columns", {
  out <- agg(global = FALSE)
  expect_identical(out$region, c("R1", "R2"))
  out <- agg(pop.coverage = FALSE, country.coverage = FALSE)
  expect_identical(names(out), c("region", "Aggregate"))
  # Number_Affected only with proportion.
  out <- agg(method = "mean", number.affected = TRUE)
  expect_false("Number_Affected" %in% names(out))
  out <- agg(global_label = "Global")
  expect_identical(out$region[3], "Global")
})

test_that("without the country_id column it warns and counts rows", {
  d <- agg_example()
  d$REF_AREA <- NULL
  expect_warning(
    out <- as.data.frame(dw_aggregate_data_v2(d, "value", "pop", "region", verbose = FALSE)),
    "`country_id` column 'REF_AREA' not found", fixed = TRUE)
  expect_equal(out$Country_Coverage, c(3, 2, 5))   # rows, not countries with data
  expect_equal(out$Total_Countries, c(3, 2, 5))
})

test_that("a missing column, a threshold outside [0, 1] and an unknown method are refused with the envelope", {
  err <- expect_error(dw_aggregate_data_v2(agg_example(), "nope", "pop", "region"),
                      "Missing required column(s): nope", fixed = TRUE)
  expect_envelope(err, "dw_aggregate_data_v2")
  for (t in c(-0.1, 1.5)) {
    err <- expect_error(agg(coverage_threshold = t),
                        "`coverage_threshold` must be between 0 and 1", fixed = TRUE)
    expect_envelope(err, "dw_aggregate_data_v2")
  }
  err <- expect_error(agg(method = "count"), "`method` must be one of", fixed = TRUE)
  expect_envelope(err, "dw_aggregate_data_v2")
  expect_match(conditionMessage(err), "'count'", fixed = TRUE)
})

# ---- A row whose weight is NA is left out of the weighted mean ----
# R gave NA (weighted.mean() keeps such rows); Python dropped the row.
# Decided 2026-12-05: R follows Python. R1: values 5 and 8, weights 2 and
# NA -> 5. R2: 20 with weight 2. WORLD: (10 + 40) / 4 = 12.5.

test_that("a row whose weight is NA is left out of the weighted mean", {
  x <- data.frame(REF_AREA = c("A", "B", "C"), region = c("R1", "R1", "R2"),
                  value = c(5, 8, 20), pop = c(2, NA, 2), stringsAsFactors = FALSE)
  out <- as.data.frame(dw_aggregate_data_v2(x, value = "value", weight = "pop", by = "region",
                                         method = "weighted_mean", verbose = FALSE))
  expect_identical(out$region, c("R1", "R2", "WORLD"))
  expect_equal(out$Aggregate, c(5, 20, 12.5))
})
