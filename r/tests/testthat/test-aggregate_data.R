# aggregate_data() (v1) must work without the caller attaching dplyr or tidyr:
# the package imports only `%>%`, so every dplyr / tidyr verb has to be
# namespace-qualified. Found by the parity case aggregate_v1.

test_that("aggregate_data calls no dplyr or tidyr function unqualified", {
	# dplyr re-exports some base functions (setdiff, union, ...); those are fine.
	verbs <- setdiff(c(getNamespaceExports("dplyr"), getNamespaceExports("tidyr")),
	                 c("%>%", ls(baseenv())))
	used <- codetools::findGlobals(aggregate_data, merge = FALSE)$functions
	expect_equal(intersect(used, verbs), character(0))
})

test_that("aggregate_data gives means, weighted means and coverage by group and for the world", {
	x <- data.frame(REF_AREA = c("AAA", "BBB", "CCC", "DDD", "EEE"),
	                Region_Code = c("R1", "R1", "R1", "R2", "R2"),
	                value = c(10, 20, NA, 5, 8), weight = c(1, 3, 2, 2, 4))
	m <- as.data.frame(aggregate_data(x, "value", "weight", "Region_Code", method = "mean",
	                                  pop.coverage = TRUE, country.coverage = TRUE, verbose = FALSE))
	w <- as.data.frame(aggregate_data(x, "value", "weight", "Region_Code", method = "weighted_mean",
	                                  verbose = FALSE))
	expect_equal(m$Region_Code, c("R1", "R2", "World"))
	expect_equal(m$Aggregate, c(15, 6.5, 10.75))
	expect_equal(m$Pop_Covered, c(4 / 6, 1, 10 / 12))
	expect_equal(m$Country_Coverage, c(2, 2, 4))
	expect_equal(w$Aggregate, c(17.5, 7, 11.2))
	expect_equal(names(w), c("Region_Code", "Aggregate"))
})
