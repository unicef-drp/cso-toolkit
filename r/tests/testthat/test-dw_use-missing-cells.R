# dw_use(): only a blank, an empty quoted field, NA and whitespace are missing,
# in a text file and in an Excel file (#605); .xlsm is read, not written (#358).
# Mirror of python/tests/test_dw_use_missing_cells.py. The parity cases are
# use_na_spellings and use_excel_missing.

book <- function(ext = "xlsx") test_path("fixtures", paste0("excel_missing.", ext))

test_that("None, NULL, N/A and nan are text in a CSV", {
  p <- file.path(local_tempdir(), "s.csv")
  writeLines(c("id,s,n", "1,None,1", "2,N/A,NULL", "3,nan,3", "4,NA,4"), p)
  x <- dw_use(p, verbose = FALSE)
  expect_identical(x$s, c("None", "N/A", "nan", NA))
  expect_identical(x$n, c("1", "NULL", "3", "4"))
})

test_that("a blank, NA and whitespace are missing in an .xlsx and an .xlsm, and nothing else", {
  skip_if_not_installed("readxl")
  for (ext in c("xlsx", "xlsm")) {
    x <- dw_use(book(ext), verbose = FALSE)
    expect_identical(x$s, c("x", NA, NA, NA, NA, "y"), label = ext)
    expect_identical(x$n, c(1, NA, NA, NA, NA, 6.5))
    expect_identical(x$none, c("1", "2", "None", "4", "5", "6"))
    expect_identical(x$null, c("a", "b", "NULL", "nan", "N/A", "c"))
    expect_s3_class(x$d, "POSIXct")
    expect_identical(is.na(x$d), c(FALSE, TRUE, TRUE, TRUE, TRUE, FALSE))
  }
})

test_that("a caller's `na` replaces the rule, and every sheet follows it", {
  skip_if_not_installed("readxl")
  expect_identical(dw_use(book(), na = "", verbose = FALSE)$s, c("x", NA, "NA", NA, "\u00a0", "y"))
  all <- dw_use(book(), sheet = NULL, verbose = FALSE)
  expect_named(all, "Data")
  expect_identical(all$Data$n, c(1, NA, NA, NA, NA, 6.5))
})

test_that("an .xlsm is read with cols, and is not written", {
  skip_if_not_installed("readxl")
  expect_named(dw_use(book("xlsm"), cols = c("id", "zz"), cols_lenient = TRUE, verbose = FALSE), "id")
  local_state()
  p <- file.path(local_tempdir(), "out.xlsm")
  err <- expect_error(dw_save(data.frame(a = 1), p, verbose = FALSE), "(.xlsm) is not written", fixed = TRUE)
  expect_match(conditionMessage(err), "Fix: save as .xlsx", fixed = TRUE)
  expect_identical(list.files(dirname(p)), character())
})
