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

# ---- a column of numbers, and a column of codes (v0.22.0) ------------------
# The parity cases are use_number_spellings and use_excel_codes.

test_that("a spelling of no number is missing in a number column, with a warning", {
  p <- file.path(local_tempdir(), "n.csv")
  writeLines(c("id,n,s,near", "1,1.5,a,1", "2,NaN,NaN,nAn", "3, #N/A ,b,3", "4,  ,c,4"), p)
  w <- expect_warning(x <- dw_use(p, verbose = FALSE), "USE_CELLS_AS_MISSING: 2 cell(s)", fixed = TRUE)
  expect_match(conditionMessage(w), "column(s) n: #N/A, NaN.", fixed = TRUE)
  expect_identical(is.na(x$n), c(FALSE, TRUE, TRUE, TRUE))
  expect_identical(x$s, c("a", "NaN", "b", "c"))
  expect_identical(x$near, c("1", "nAn", "3", "4"))
})

test_that("a missing number without such a cell, or a caller's own types, give no warning", {
  p <- file.path(local_tempdir(), "n.csv")
  writeLines(c("n,s", "1,NaN", ",b", "3,c"), p)
  expect_no_warning(x <- dw_use(p, verbose = FALSE))
  expect_identical(is.na(x$n), c(FALSE, TRUE, FALSE))
  writeLines(c("n", "1", "NaN"), p)
  expect_no_warning(x <- dw_use(p, colClasses = "character", verbose = FALSE))
  expect_identical(x$n, c("1", "NaN"))
})

test_that("a spelling is found in a compressed file, and across two blocks of it", {
  skip_if_not_installed("R.utils")
  p <- file.path(local_tempdir(), "n.csv.gz")
  con <- gzfile(p, "wb"); writeLines(c("n", "1", "#DIV/0!"), con); close(con)
  expect_warning(dw_use(p, verbose = FALSE), "USE_CELLS_AS_MISSING", fixed = TRUE)
  q <- file.path(dirname(p), "big.bin")
  writeBin(c(rep(as.raw(65), 16777216L - 3L), charToRaw("#DIV/0!")), q)
  expect_true(.dw_file_has(q, "#DIV/0!"))
  expect_false(.dw_file_has(q, "#N/A"))
})

test_that("an Excel column with a text cell is text, wherever the text is", {
  skip_if_not_installed("readxl")
  x <- dw_use(test_path("fixtures", "excel_codes.xlsx"), verbose = FALSE)
  expect_identical(x$code, c("01", "02", "010", "99"))
  expect_identical(x$mixed, c("1", "x", "0.5", "100000"))
  late <- test_path("fixtures", "excel_late_text.xlsx")
  expect_no_warning(y <- dw_use(late, verbose = FALSE)$late)
  expect_identical(c(sum(is.na(y)), y[1201]), c("0", "x1201"))
  # The caller can go by the first rows again.
  expect_true(is.numeric(suppressWarnings(dw_use(late, guess_max = 1000, verbose = FALSE))$late))
})
