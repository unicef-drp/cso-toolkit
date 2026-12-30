# .dw_sha256_file() is the one place the toolkit hashes a file. It reads the
# bytes and hashes them, because digest::digest(file = ) checks the path with
# file.info(), which on Windows also looks up the file's owner: on the Z:
# drive (Azure Files) that lookup fails, so every hash warned and took longer.
#
# These tests hold the helper to digest(file = )'s result, and hold the
# package to the helper. No test reads Z:; the fault itself only shows there.

sha_file <- function(p) csotoolkit:::.dw_sha256_file(p)
ref <- function(p) digest::digest(file = p, algo = "sha256")

# Runs `code` and returns how each digest::digest() call inside it was made:
# "file" for digest(file = <path>), "bytes" for digest(<raw>).
digest_routes <- function(code) {
  real <- digest::digest
  routes <- character(0)
  local_mocked_bindings(
    digest = function(object, ..., file = FALSE) {
      routes <<- c(routes, if (is.character(file) || isTRUE(file)) "file" else "bytes")
      if (missing(object)) real(..., file = file) else real(object, ..., file = file)
    },
    .package = "digest"
  )
  force(code)
  routes
}

# The byte files are the shared fixtures the parity case file_sha256 hashes
# (tests/testthat/fixtures/sha256/); copied, because some tests rename them.
sha_fixture <- function(env = parent.frame()) {
  d <- local_tempdir(.frame = env)
  for (f in c("all_bytes.bin", "crlf.csv", "empty.csv")) {
    file.copy(fixture_path("sha256", f), file.path(d, f))
  }
  list(dir = d, bin = file.path(d, "all_bytes.bin"), crlf = file.path(d, "crlf.csv"),
       empty = file.path(d, "empty.csv"))
}

test_that("S1: same hash as digest(file = ) for binary, CRLF text and an empty file", {
  fx <- sha_fixture()
  for (f in c(fx$bin, fx$crlf, fx$empty)) {
    expect_identical(sha_file(f), ref(f), info = basename(f))
  }
  # Known values, so the two routes cannot be wrong together.
  expect_identical(sha_file(fx$empty),
                   "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  abc <- file.path(fx$dir, "abc.txt")
  writeBin(charToRaw("abc"), abc)
  expect_identical(sha_file(abc),
                   "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
})

test_that("S2: a text file is hashed byte for byte: CRLF and LF differ", {
  fx <- sha_fixture()
  lf <- file.path(fx$dir, "lf.csv")
  writeBin(charToRaw("iso3,value\nAFG,1\nBGD,2\n"), lf)
  expect_false(identical(sha_file(lf), sha_file(fx$crlf)))
  expect_identical(sha_file(lf), ref(lf))
})

test_that("S3: a path with a space and a non-ASCII character is read", {
  fx <- sha_fixture()
  p <- file.path(fx$dir, "educação 2024.csv")
  skip_if_not(isTRUE(tryCatch(file.create(p), warning = function(w) FALSE)),
              "this file system cannot hold the test's file name")
  writeBin(charToRaw("abc"), p)
  expect_identical(sha_file(p),
                   "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
})

test_that("S4: a file is read and hashed as bytes, not through digest(file = )", {
  fx <- sha_fixture()
  expect_identical(digest_routes(sha_file(fx$bin)), "bytes")
  expect_identical(digest_routes(sha_file(fx$empty)), "bytes")
})

test_that("S5: a file at or over dw.sha256_read_max goes through digest(file = ), same hash", {
  fx <- sha_fixture()
  withr::local_options(dw.sha256_read_max = 256)   # the file's own size
  expect_identical(digest_routes(got <- sha_file(fx$bin)), "file")
  expect_identical(got, ref(fx$bin))
  withr::local_options(dw.sha256_read_max = 257)   # one byte above it
  expect_identical(digest_routes(sha_file(fx$bin)), "bytes")
})

test_that("S6: a missing file and a folder raise digest(file = )'s own error", {
  fx <- sha_fixture()
  msg <- function(expr) tryCatch({ expr; NA_character_ }, error = conditionMessage)
  absent <- file.path(fx$dir, "absent.csv")
  expect_error(sha_file(absent))
  expect_identical(msg(sha_file(absent)), msg(ref(absent)))
  expect_error(sha_file(fx$dir))
  expect_identical(msg(sha_file(fx$dir)), msg(ref(fx$dir)))
  expect_error(sha_file(NA_character_))
})

test_that("S7: no warning on local files", {
  fx <- sha_fixture()
  for (f in c(fx$bin, fx$crlf, fx$empty)) {
    expect_warning(sha_file(f), NA)
  }
})

# ---- the package is held to the helper --------------------------------------

# Every call to `fn` in the package's functions, with the name of the function
# it sits in. Walks the parsed code, so comments and strings do not count.
calls_to <- function(fn) {
  ns <- asNamespace("csotoolkit")
  found <- list()
  walk <- function(e, owner) {
    if (is.call(e)) {
      head <- e[[1]]
      name <- if (is.name(head)) as.character(head)
              else if (is.call(head) && length(head) == 3L &&
                       as.character(head[[1]]) %in% c("::", ":::")) as.character(head[[3]])
              else ""
      if (identical(name, fn)) found[[length(found) + 1L]] <<- list(owner = owner, call = e)
    }
    if (is.recursive(e) && !is.environment(e)) {
      for (x in as.list(e)) if (!missing(x)) walk(x, owner)
    }
  }
  for (nm in ls(ns, all.names = TRUE)) {
    f <- get(nm, envir = ns)
    if (is.function(f) && !is.primitive(f)) walk(body(f), nm)
  }
  found
}

test_that("S8: only .dw_sha256_file() calls digest(file = )", {
  # dw_unzip() takes the CRC-32 of files it has just extracted to the session's
  # temporary folder: no SHA-256, and never a file on Z:.
  with_file <- Filter(function(x) "file" %in% names(x$call) && !identical(x$call[["algo"]], "crc32"), calls_to("digest"))
  expect_identical(unique(vapply(with_file, function(x) x$owner, "")), ".dw_sha256_file")
})

test_that("S9: every file.info() call skips the owner lookup (extra_cols = FALSE)", {
  hits <- calls_to("file.info")
  expect_gt(length(hits), 0)
  bad <- Filter(function(x) !isFALSE(x$call[["extra_cols"]]), hits)
  expect_identical(vapply(bad, function(x) x$owner, ""), character(0))
})

test_that("S10: the helpers that hash a file go through .dw_sha256_file()", {
  users <- unique(vapply(calls_to(".dw_sha256_file"), function(x) x$owner, ""))
  expected <- c(".dw_deposit_sha", "dw_verify_z", ".write_provenance", "dw_stage",
                ".write_remote_provenance", ".dw_collab_preflight",
                ".dw_publish_sha256_or_na")
  expect_identical(setdiff(expected, users), character(0))
})
