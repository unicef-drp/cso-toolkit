# dw_aggregate_data() (v1) must work without the caller attaching dplyr or tidyr:
# the package imports only `%>%`, so every dplyr / tidyr verb has to be
# namespace-qualified. Found by the parity case aggregate_v1.

test_that("dw_aggregate_data calls no dplyr or tidyr function unqualified", {
	# dplyr re-exports some base functions (setdiff, union, ...); those are fine.
	verbs <- setdiff(c(getNamespaceExports("dplyr"), getNamespaceExports("tidyr")),
	                 c("%>%", ls(baseenv())))
	used <- codetools::findGlobals(dw_aggregate_data, merge = FALSE)$functions
	expect_equal(intersect(used, verbs), character(0))
})

test_that("dw_aggregate_data gives means, weighted means and coverage by group and for the world", {
	x <- data.frame(REF_AREA = c("AAA", "BBB", "CCC", "DDD", "EEE"),
	                Region_Code = c("R1", "R1", "R1", "R2", "R2"),
	                value = c(10, 20, NA, 5, 8), weight = c(1, 3, 2, 2, 4))
	m <- as.data.frame(dw_aggregate_data(x, "value", "weight", "Region_Code", method = "mean",
	                                  pop.coverage = TRUE, country.coverage = TRUE, verbose = FALSE))
	w <- as.data.frame(dw_aggregate_data(x, "value", "weight", "Region_Code", method = "weighted_mean",
	                                  verbose = FALSE))
	expect_equal(m$Region_Code, c("R1", "R2", "World"))
	expect_equal(m$Aggregate, c(15, 6.5, 10.75))
	expect_equal(m$Pop_Covered, c(4 / 6, 1, 10 / 12))
	expect_equal(m$Country_Coverage, c(2, 2, 4))
	expect_equal(w$Aggregate, c(17.5, 7, 11.2))
	expect_equal(names(w), c("Region_Code", "Aggregate"))
})

# ---- Lined up with python/tests/test_aggregate_data.py (QA revisit, gaps 38, 39) ----

test_that("dw_aggregate_data drops rows without a group and sets every by column to World", {
	x <- data.frame(REF_AREA = c("AAA", "BBB", "CCC", "DDD"),
	                region = c("R1", "R1", "R2", NA), income = c("L", "H", "L", "L"),
	                value = c(10, 20, 30, 99), weight = c(1, 1, 1, 1),
	                stringsAsFactors = FALSE)
	out <- as.data.frame(dw_aggregate_data(x, "value", "weight", c("region", "income"),
	                                    method = "mean", verbose = FALSE))
	expect_equal(out$region, c("R1", "R1", "R2", "World"))
	expect_equal(out$income, c("H", "L", "L", "World"))
	expect_equal(out$Aggregate, c(20, 10, 30, 20))      # DDD (no region) is left out
})

test_that("dw_aggregate_data refuses an unknown method or a missing column with the envelope", {
	x <- data.frame(g = c("a", "b"), value = c(1, 2), weight = c(1, 1))
	err <- expect_error(dw_aggregate_data(x, "value", "weight", "g", method = "median"),
	                    "`method` must be 'mean' or 'weighted_mean'", fixed = TRUE)
	expect_envelope(err, "dw_aggregate_data")
	err <- expect_error(dw_aggregate_data(x, "nope", "weight", "g"),
	                    "Missing required column(s): nope", fixed = TRUE)
	expect_envelope(err, "dw_aggregate_data")
})

# A row whose weight is NA is left out of the weighted mean, as in Python
# (decided 2026-12-05; R gave NA). Same example as test-aggregate_data_v2.R.
test_that("dw_aggregate_data leaves a row whose weight is NA out of the weighted mean", {
	x <- data.frame(REF_AREA = c("A", "B", "C"), region = c("R1", "R1", "R2"),
	                value = c(5, 8, 20), weight = c(2, NA, 2))
	out <- as.data.frame(dw_aggregate_data(x, "value", "weight", "region",
	                                    method = "weighted_mean", verbose = FALSE))
	expect_equal(out$region, c("R1", "R2", "World"))
	expect_equal(out$Aggregate, c(5, 20, 12.5))
})
