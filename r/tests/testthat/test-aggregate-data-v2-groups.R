# dw_aggregate_data_v2() computes each statistic with one base-R call per
# group, not with a grouped dplyr::summarise(). These tests hold the results
# to a reference worked out by hand with tapply(), for every method, and
# cover the cases where the grouped engine has to behave as summarise() did.

make_groups_input <- function(n = 600, seed = 11) {
  set.seed(seed)
  d <- data.frame(
    REF_AREA = sample(sprintf("C%02d", 1:25), n, replace = TRUE),
    region   = sample(c("North", "South", "East"), n, replace = TRUE),
    year     = sample(2001:2004, n, replace = TRUE),
    value    = round(stats::runif(n, 0, 100), 2),
    pop      = round(stats::runif(n, 1, 900), 1),
    stringsAsFactors = FALSE
  )
  d$value[sample(n, 80)] <- NA
  d
}

test_that("every method gives, for each group, the value worked out by hand", {
  d   <- make_groups_input()
  key <- paste(d$region, d$year)
  ref <- function(f) {
    r <- vapply(split(seq_len(nrow(d)), key), f, numeric(1))
    r[order(names(r))]
  }
  expected <- list(
    total         = ref(function(i) sum(d$value[i], na.rm = TRUE)),
    mean          = ref(function(i) mean(d$value[i], na.rm = TRUE)),
    sum           = ref(function(i) sum(d$value[i], na.rm = TRUE) / sum(d$pop[i]) * 100),
    weighted_mean = ref(function(i) { ok <- !is.na(d$value[i]); sum(d$value[i][ok] * d$pop[i][ok]) / sum(d$pop[i][ok]) }),
    proportion    = ref(function(i) { ok <- !is.na(d$value[i]); sum(d$value[i][ok] / 100 * d$pop[i][ok]) / sum(d$pop[i][ok]) * 100 })
  )
  for (m in names(expected)) {
    out <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = c("region", "year"),
                                method = m, global = FALSE, verbose = FALSE)
    out <- out[order(paste(out$region, out$year)), ]
    expect_equal(out$Aggregate, unname(expected[[m]]), info = m)
    expect_equal(nrow(out), length(unique(key)), info = m)
  }
})

test_that("the coverage columns count what they say, for each group", {
  d   <- make_groups_input()
  key <- paste(d$region, d$year)
  out <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = c("region", "year"),
                              method = "total", global = FALSE, total.population = TRUE, verbose = FALSE)
  out <- out[order(paste(out$region, out$year)), ]
  by_key <- function(f) { r <- vapply(split(seq_len(nrow(d)), key), f, numeric(1)); unname(r[order(names(r))]) }
  expect_equal(out$Country_Coverage, by_key(function(i) length(unique(d$REF_AREA[i][!is.na(d$value[i])]))))
  expect_equal(out$Total_Countries,  by_key(function(i) length(unique(d$REF_AREA[i]))))
  expect_equal(out$Total_Population, by_key(function(i) sum(d$pop[i])))
  expect_equal(out$Data_Population,  by_key(function(i) sum(d$pop[i][!is.na(d$value[i])])))
  expect_equal(out$Pop_Covered, out$Data_Population / out$Total_Population)
  expect_type(out$Country_Coverage, "integer")
  expect_type(out$Total_Countries, "integer")
  expect_s3_class(out, "tbl_df")
})

test_that("a group with no value has a total of 0, a mean of NaN and no country covered", {
  d <- make_groups_input()
  d$value[d$region == "East" & d$year == 2002] <- NA
  tot <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = c("region", "year"),
                              method = "total", global = FALSE, verbose = FALSE)
  row <- tot$region == "East" & tot$year == 2002
  expect_equal(tot$Aggregate[row], 0)
  expect_equal(tot$Country_Coverage[row], 0L)
  expect_gt(tot$Total_Countries[row], 0L)
  avg <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = c("region", "year"),
                              method = "mean", global = FALSE, verbose = FALSE)
  expect_true(is.nan(avg$Aggregate[avg$region == "East" & avg$year == 2002]))
})

test_that("a country_id that is one of the `by` columns counts rows, as before", {
  d   <- make_groups_input()
  out <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = c("region", "REF_AREA"),
                              method = "total", global = FALSE, verbose = FALSE)
  rows <- table(paste(d$region, d$REF_AREA))
  out  <- out[order(paste(out$region, out$REF_AREA)), ]
  expect_equal(out$Total_Countries, as.integer(rows[order(names(rows))]))
  expect_equal(out$Country_Coverage, out$Total_Countries)
})

test_that("rows with a missing country id are not counted as a country", {
  d <- make_groups_input()
  d$REF_AREA[sample(nrow(d), 60)] <- NA
  out <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = "region",
                              method = "total", global = FALSE, verbose = FALSE)
  out <- out[order(out$region), ]
  n_ids <- vapply(split(d, d$region), function(x) length(unique(stats::na.omit(x$REF_AREA))), integer(1))
  expect_equal(out$Total_Countries, unname(n_ids[order(names(n_ids))]))
})

test_that("only the requested columns come back, and the threshold works without Pop_Covered", {
  d <- make_groups_input()
  d$value[d$region == "South"][-1] <- NA                  # South: almost no coverage
  out <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = "region", method = "weighted_mean",
                              global = FALSE, pop.coverage = FALSE, country.coverage = FALSE,
                              coverage_threshold = 0.5, verbose = FALSE)
  expect_named(out, c("region", "Aggregate"))
  expect_true(is.na(out$Aggregate[out$region == "South"]))
  expect_false(anyNA(out$Aggregate[out$region != "South"]))
})

test_that("grouped input, a factor `by` and the global row behave as with plain input", {
  d     <- make_groups_input()
  plain <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = "region", verbose = FALSE)
  grp   <- dw_aggregate_data_v2(dplyr::group_by(d, year), value = "value", weight = "pop", by = "region", verbose = FALSE)
  expect_identical(grp, plain)
  expect_identical(plain$region[nrow(plain)], "WORLD")
  d$region <- factor(d$region, levels = c("South", "North", "East", "Unused"))
  fac <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = "region", global = FALSE, verbose = FALSE)
  expect_identical(as.character(fac$region), c("South", "North", "East"))    # level order, unused level dropped
})

test_that("many small groups: the totals are those of rowsum()", {
  set.seed(3)
  n <- 60000
  d <- data.frame(REF_AREA = sample(sprintf("C%03d", 1:200), n, replace = TRUE),
                  g1 = sample(1:300, n, replace = TRUE), g2 = sample(1:100, n, replace = TRUE),
                  value = sample(0:1000, n, replace = TRUE), pop = 1)
  out <- dw_aggregate_data_v2(d, value = "value", weight = "pop", by = c("g1", "g2"),
                              method = "total", global = FALSE, verbose = FALSE)
  ref <- rowsum(d$value, paste(d$g1, d$g2))
  expect_equal(nrow(out), nrow(ref))
  expect_equal(out$Aggregate, unname(ref[paste(out$g1, out$g2), 1]))        # whole numbers: exact
})
