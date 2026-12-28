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

test_that("a cell of whitespace only reads as missing, in text and number columns (#320)", {
  # Spaces, a tab, a no-break space and an ideographic space, quoted or not:
  # Python reads each as NaN and Stata as "" (parity case
  # use_whitespace_cell). fread() kept all but the unquoted spaces, and a
  # quoted "   " turned the number column into text.
  d <- local_tempdir()
  p <- file.path(d, "ws.csv")
  write_lines_raw(p, c("id,s,n",
                       "1,x,1",
                       "2,   ,2",
                       '3,"   ",3',
                       "4,\t,4",
                       "5,\u00a0,5",
                       "6,\u3000,6",
                       '7,x,"  "',
                       "8, a ,8"))
  x <- dw_use(p, verbose = FALSE)
  expect_identical(x$s, c("x", NA, NA, NA, NA, NA, "x", "a"))
  expect_identical(x$n, c(1L, 2L, 3L, 4L, 5L, 6L, NA, 8L))
})

test_that("a number column typed again after its whitespace cells keeps fread's type", {
  d <- local_tempdir()
  p <- file.path(d, "ws2.csv")
  write_lines_raw(p, c("id,dbl,day,txt",
                       '1,1.5,2020-01-02,"  "',
                       '2,"  ",2020-01-03,b',
                       '3,2.5,"\u00a0",c'))
  x <- dw_use(p, verbose = FALSE)
  expect_identical(x$dbl, c(1.5, NA, 2.5))
  expect_s3_class(x$day, "IDate")
  expect_identical(as.character(x$day), c("2020-01-02", "2020-01-03", NA))
  expect_identical(x$txt, c(NA, "b", "c"))
})

test_that("a column with a comma in a value stays text; colClasses and na.strings are kept", {
  d <- local_tempdir()
  p <- file.path(d, "ws3.csv")
  write_lines_raw(p, c("id,n", '1,"1,5"', '2,"  "'))
  x <- dw_use(p, verbose = FALSE)
  expect_identical(x$n, c("1,5", NA))
  p2 <- file.path(d, "ws4.csv")
  write_lines_raw(p2, c("id,n", '1,7', '2,"  "'))
  expect_identical(dw_use(p2, verbose = FALSE, colClasses = list(character = "n"))$n, c("7", NA))
  expect_identical(dw_use(p2, verbose = FALSE, na.strings = NULL)$n, c("7", "  "))
})

test_that("the whitespace class is the Unicode White_Space set, and no more (#320)", {
  ws <- c("\t", "\n", "\v", "\f", "\r", " ", "\u0085", "\u00a0", "\u1680",
          intToUtf8(0x2000:0x200a, multiple = TRUE), "\u2028", "\u2029",
          "\u202f", "\u205f", "\u3000")
  expect_true(all(csotoolkit:::.dw_is_blank(ws)))
  expect_true(csotoolkit:::.dw_is_blank(""))
  # Not White_Space: zero-width space, the ASCII separators that Python's
  # str.isspace() takes, and the byte-order mark.
  expect_false(any(csotoolkit:::.dw_is_blank(c("\u200b", "\x1c", "\x1f", "\ufeff", NA, "a"))))
  expect_identical(csotoolkit:::.dw_trim_ws(c("\u00a0a b\u3000", "\tx\n", NA)), c("a b", "x", NA))
  # A string that is not valid UTF-8 is left alone rather than stopping.
  bad <- rawToChar(as.raw(c(0x20, 0xff, 0x20)))
  expect_false(csotoolkit:::.dw_is_blank(bad))
  expect_identical(csotoolkit:::.dw_trim_ws(bad), bad)
})
