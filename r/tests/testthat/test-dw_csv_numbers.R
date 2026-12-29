# The numbers dw_save() writes to a CSV, and the columns dw_compare() takes as
# numbers when none is named: the same rules as Python and Stata.

csv_of <- function(x, ...) {
	f <- withr::local_tempfile(fileext = ".csv")
	.write_csv(x, f, ...)
	readLines(f)
}

test_that("a number is written with 15 digits, no needless point and no needless exponent", {
	v <- c(2, 1e5, 999999999999999, 1e15, -1.5, 1 / 3, 1e-3, 1e-4, 1.5e-5, 1e-5, 1e-7, -0, NA)
	expect_equal(csv_of(data.frame(v = v)),
	             c("v", "2", "100000", "999999999999999", "1e+15", "-1.5", "0.333333333333333", "0.001",
	               "0.0001", "0.000015", "0.00001", "1e-07", "0", ""))
	expect_equal(csv_of(data.frame(v = c(2020, -0, NA, 1e6))), c("v", "2020", "0", "", "1000000"))
	expect_equal(csv_of(data.frame(v = c(5e9, 1e10))), c("v", "5000000000", "10000000000"))
})

test_that("other columns and the caller's own settings are left as they are", {
	x <- data.frame(d = as.Date("2026-01-02"), f = factor("a,b"), i = 100000L, s = "1e5", l = TRUE)
	expect_equal(csv_of(x), c("d,f,i,s,l", "2026-01-02,\"a,b\",100000,1e5,TRUE"))
	expect_equal(csv_of(data.frame(v = 1.5), dec = ",", sep = ";"), c("v", "1,5"))
	expect_equal(csv_of(data.frame(v = 1.5, s = "a"), quote = TRUE), c("\"v\",\"s\"", "1.5,\"a\""))
	for (as in list(data.table::as.data.table, tibble::as_tibble)) {
		y <- as(data.frame(`a b` = 1e5, check.names = FALSE))
		expect_equal(csv_of(y), c("a b", "100000"))
		expect_identical(y[["a b"]], 1e5)
	}
})

test_that("dw_compare() takes the columns that hold numbers on both sides as numbers", {
	changed <- function(cur, ref, ...) {
		dw_compare(data.frame(k = 1:3, v = cur), data.frame(k = 1:3, v = ref), by = "k", verbose = FALSE, ...)$summary$changed
	}
	expect_equal(changed(c(1, 2, 3 + 1e-10), c(1, 2, 3)), 0)
	expect_equal(changed(c(1, 2, 3.1), c(1L, 2L, 3L)), 1)
	expect_equal(changed(c(1, 2, 3 + 1e-10), c(1, 2, 3), numeric_value_cols = character(0)), 1)
	expect_equal(changed(c("1", "2", "3.0000000001"), c(1, 2, 3)), 1)     # text on one side
	expect_equal(changed(c(1, NA, 3), c(NA, NA, NA)), 2)                  # no value on one side
	expect_equal(changed(c(Inf, -Inf, 1), c(Inf, Inf, 1)), 1)
	expect_equal(changed(c(TRUE, FALSE, NA), c(TRUE, TRUE, NA)), 1)
})
