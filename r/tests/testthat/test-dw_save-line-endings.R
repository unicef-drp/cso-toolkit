# dw_save() writes CSV, TSV and TXT with LF line endings on every system.
#
# data.table::fwrite() ends lines with "\r\n" on Windows and "\n" elsewhere,
# so the same data saved on two systems had different bytes, and so a
# different sha256 in its provenance sidecar. dw_save() now passes
# eol = "\n" unless the caller passes eol. dialect = "base" keeps its
# contract, the bytes of utils::write.csv() on the same system.
# Python mirror: python/tests/test_dw_save_line_endings.py; parity case
# conformance/cases/save_line_endings.json. On Windows these tests fail
# without the fix; CI runs them on Windows, macOS and Linux.

le_data <- function() data.frame(iso3 = c("AFG", "BGD"), value = c(1.5, NA),
                                 note = c("a, \"b\"", ""), stringsAsFactors = FALSE)

raw_of <- function(p) {
  con <- if (grepl("\\.gz$", p)) gzfile(p, "rb") else file(p, "rb")
  on.exit(close(con))
  readBin(con, "raw", n = 1e6)
}
n_cr <- function(b) sum(b == as.raw(0x0d))
n_lf <- function(b) sum(b == as.raw(0x0a))

test_that("L1: .csv, .tsv and .txt are written with LF only", {
  d <- local_tempdir()
  local_state(dw_mode = "reviewer")
  for (ext in c("csv", "tsv", "txt")) {
    p <- file.path(d, paste0("out.", ext))
    dw_save(le_data(), path = p, provenance = FALSE, verbose = FALSE)
    b <- raw_of(p)
    expect_identical(n_cr(b), 0L, info = ext)
    expect_identical(n_lf(b), 3L, info = ext)           # header and two rows
    expect_identical(b[length(b)], as.raw(0x0a), info = ext)
  }
})

test_that("L2: a gzipped CSV holds LF only", {
  d <- local_tempdir()
  local_state(dw_mode = "reviewer")
  p <- file.path(d, "out.csv.gz")
  dw_save(le_data(), path = p, provenance = FALSE, verbose = FALSE)
  b <- raw_of(p)
  expect_identical(n_cr(b), 0L)
  expect_identical(n_lf(b), 3L)
})

test_that("L3: the bytes do not depend on the system: the known file", {
  d <- local_tempdir()
  local_state(dw_mode = "reviewer")
  p <- file.path(d, "out.csv")
  dw_save(data.frame(a = 1:2, b = c("x", "y")), path = p, provenance = FALSE, verbose = FALSE)
  expect_identical(raw_of(p), charToRaw("a,b\n1,x\n2,y\n"))
})

test_that("L4: a caller's eol is honoured", {
  d <- local_tempdir()
  local_state(dw_mode = "reviewer")
  p <- file.path(d, "crlf.csv")
  dw_save(data.frame(a = 1:2), path = p, provenance = FALSE, verbose = FALSE, eol = "\r\n")
  expect_identical(raw_of(p), charToRaw("a\r\n1\r\n2\r\n"))
})

test_that("L5: the sidecar's sha256 is the hash of the LF bytes", {
  d <- local_tempdir()
  local_state(dw_mode = "reviewer")
  p <- file.path(d, "out.csv")
  dw_save(data.frame(a = 1:2, b = c("x", "y")), path = p, verbose = FALSE)
  sc <- jsonlite::read_json(paste0(p, ".provenance.json"))
  expect_identical(sc$sha256, digest::digest(charToRaw("a,b\n1,x\n2,y\n"),
                                             algo = "sha256", serialize = FALSE))
})

test_that("L6: values survive the round trip unchanged", {
  d <- local_tempdir()
  local_state(teamsWrkData = d)      # no mode: dw_use reads the path as given
  p <- file.path(d, "rt.csv")
  x <- le_data()
  dw_save(x, path = p, provenance = FALSE, verbose = FALSE)
  y <- as.data.frame(dw_use(p, verbose = FALSE))
  expect_identical(y$iso3, x$iso3)
  expect_equal(y$value, x$value)
  expect_identical(ifelse(is.na(y$note), "", y$note), x$note)
})
