# The files a run reads and fetches (inputs.jsonl, fetches.jsonl). What the
# three languages must do alike is parity case run_files_read; here is what only
# a unit test can see. The Python sibling is test_dw_run_lists.py.

run_dir <- function(env = parent.frame()) {
  d <- withr::local_tempdir(.local_envir = env)
  d <- normalizePath(d, winslash = "/")
  dir.create(file.path(d, "run"))
  withr::local_envvar(CSO_RUN_DIR = file.path(d, "run"), CSO_RUN_NODE = NA, .local_envir = env)
  dw_warnings(clear = TRUE)
  d
}
put_csv <- function(d, name, body = "id,v\nx,1\n") {
  f <- file.path(d, name)
  writeBin(charToRaw(enc2utf8(body)), f)
  f
}
listed <- function(d, name = "inputs.jsonl") .dw_run_lines(file.path(d, "run"), name)
use <- function(f) suppressWarnings(dw_use(f, verbose = FALSE))

test_that("the files of a comparison are not inputs, and the next read is", {
  d <- run_dir()
  a <- put_csv(d, "a.csv"); b <- put_csv(d, "b.csv", "id,v\nx,2\n")
  invisible(capture.output(dw_compare(a, b, by = "id", verbose = FALSE)))
  expect_length(listed(d), 0L)
  use(a)
  expect_identical(basename(listed(d)[[1]]$path), "a.csv")
})

test_that("a read that fails leaves the list on", {
  d <- run_dir()
  expect_error(.dw_unlisted(use(file.path(d, "none.csv"))))
  use(put_csv(d, "a.csv"))
  expect_length(listed(d), 1L)
})

test_that("an unchanged file is hashed once in a run, and a changed one again", {
  d <- run_dir()
  f <- put_csv(d, "a.csv")
  Sys.setFileTime(f, as.POSIXct(1700000000, origin = "1970-01-01", tz = "UTC"))
  n <- 0L
  real <- .dw_sha256_file
  local_mocked_bindings(.dw_sha256_file = function(path) { n <<- n + 1L; real(path) })
  use(f)
  withr::local_envvar(CSO_RUN_NODE = "gn")
  use(f)
  expect_identical(n, 1L)
  expect_identical(lapply(listed(d), `[[`, "node"), list(NULL, "gn"))
  put_csv(d, "a.csv", "id,v\nx,2\n")   # the same size
  use(f)
  expect_identical(n, 2L)
  expect_length(unique(vapply(listed(d), `[[`, "", "sha256")), 2L)
})

test_that("a list that cannot be written warns, and the file is read", {
  d <- run_dir()
  dir.create(file.path(d, "run", "inputs.jsonl"))
  x <- suppressWarnings(dw_use(put_csv(d, "a.csv"), verbose = FALSE))
  expect_identical(nrow(x), 1L)
  w <- dw_warnings()
  expect_identical(w$code, "RUN_RECORD_INCOMPLETE")
  expect_match(w$message, "a.csv could not be added", fixed = TRUE)
})

test_that("a name with accents and a relative path are listed whole, once", {
  d <- run_dir()
  name <- "S\u00e3o Tom\u00e9.csv"
  put_csv(d, name)
  withr::local_dir(d)
  use(name); use(name)
  got <- listed(d)
  expect_length(got, 1L)
  expect_identical(basename(got[[1]]$path), name)
  expect_true(startsWith(got[[1]]$file, substr(d, 1, 3)))
})

test_that("a large size is written as a whole number", {
  d <- run_dir()
  .dw_run_line(file.path(d, "run"), "x.jsonl", list(bytes = 100000, more = 5e9, none = NA_character_))
  expect_identical(readLines(file.path(d, "run", "x.jsonl")), '{"bytes":100000,"more":5000000000,"none":null}')
})

test_that("every fetch is listed, and the copy read after it is not", {
  d <- run_dir()
  local_state(teamsRawData = file.path(d, "raw"), teamsRawDataCanonical = file.path(d, "raw"), dw_mode = "producer", dw_apis_allowed = TRUE)
  get <- function() data.frame(id = "x", v = 1)
  go <- function(...) suppressWarnings(dw_api_fetch("mine", "k", fetch = get, verbose = FALSE, ...))
  go(); go(); go(overwrite = TRUE)
  got <- listed(d, "fetches.jsonl")
  expect_identical(vapply(got, `[[`, "", "status"), c("fetched", "fetched"))
  expect_identical(vapply(got, `[[`, "", "file"), rep("raw/_apis/mine/k.csv", 2))
  expect_length(listed(d), 0L)
})
