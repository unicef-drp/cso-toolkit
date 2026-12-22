# dw_use() reads a blank cell in a text column as missing, as Python does
# (step 4, decision 2, docs/qa-audit-2026-12-05/decisions.md). fread() kept
# it as "", so the same file gave "" in R and NaN in Python, and an R round
# trip turned NA into "" (dw_save() writes NA as a blank). The parity case
# use_blank_text_cell checks that R, Python and Stata agree, the NA cell
# included (#478).

write_lines_raw <- function(path, lines) writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), path)

test_that("a blank, an empty quoted field and NA all read as missing text", {
  d <- local_tempdir()
  p <- file.path(d, "b.csv")
  write_lines_raw(p, c("id,s,n",
                       "1,,5",
                       '2,"",6',
                       "3,NA,7",
                       "4,x,8"))
  x <- dw_use(p, verbose = FALSE)
  expect_identical(x$s, c(NA, NA, NA, "x"))
  expect_identical(x$n, c(5L, 6L, 7L, 8L))
})

test_that("a text column read as a factor gets the same rules", {
  # #320: with stringsAsFactors = TRUE the column is a factor, which kept ""
  # as a level (and doubled quotes) where a character column has NA.
  d <- local_tempdir()
  p <- file.path(d, "f.csv")
  write_lines_raw(p, c("id,s", "1,", '2,""', "3,x", '4,"say ""hi"""', "5,x"))
  x <- dw_use(p, verbose = FALSE, stringsAsFactors = TRUE)
  expect_true(is.factor(x$s))
  expect_identical(as.character(x$s), c(NA, NA, "x", 'say "hi"', "x"))
  expect_false("" %in% levels(x$s))
})

test_that("a blank numeric cell stays NA and a TSV blank is missing too", {
  d <- local_tempdir()
  p <- file.path(d, "b.tsv")
  write_lines_raw(p, c("id\ts\tn", "1\t\t", "2\ty\t3"))
  x <- dw_use(p, verbose = FALSE)
  expect_identical(x$s, c(NA, "y"))
  expect_identical(x$n, c(NA, 3L))
})

test_that("a dw_save() / dw_use() round trip keeps NA as NA", {
  d <- local_tempdir()
  p <- file.path(d, "rt.csv")
  x <- data.frame(id = 1:3, s = c("a", NA, ""), stringsAsFactors = FALSE)
  dw_save(x, path = p, overwrite = TRUE, provenance = FALSE, verbose = FALSE)
  back <- as.data.frame(dw_use(p, verbose = FALSE))
  # NA and "" are both written as a blank, so both come back missing.
  expect_identical(back$s, c("a", NA, NA))
})

test_that("quote = \"\" turns off the unescaping but not the blank rule", {
  d <- local_tempdir()
  p <- file.path(d, "b.tsv")
  write_lines_raw(p, c("k\ta", "1\t", '2\t"x""y"'))
  raw <- csotoolkit:::.read_csv(p, sep = "\t", quote = "")
  expect_identical(raw$a, c(NA, '"x""y"'))
})

test_that("an explicit na.strings is passed through; quotes are still unescaped", {
  d <- local_tempdir()
  p <- file.path(d, "b.csv")
  write_lines_raw(p, c("id,s", "1,", "2,NA", '3,"say ""hi"""'))
  x <- dw_use(p, verbose = FALSE, na.strings = NULL)
  expect_identical(x$s, c("", "NA", 'say "hi"'))
})
