# Tests for dw_mkdir(). Mirrors: python/tests/test_dw_mkdir.py; Stata's
# dw_mkdir is checked by the parity case mkdir_nested.

test_that("dw_mkdir creates every missing folder and returns the last one", {
  root <- withr::local_tempdir()
  out <- dw_mkdir(root, "a/b/c", verbose = FALSE)
  expect_true(dir.exists(file.path(root, "a", "b", "c")))
  expect_identical(out, paste0(sub("[/\\\\]+$", "", root), "/a/b/c"))
  expect_false(withVisible(dw_mkdir(root, "a/b/c", verbose = FALSE))$visible)
})

test_that("a second call and a sibling leave what exists alone", {
  root <- withr::local_tempdir()
  dw_mkdir(root, "a/b/c", verbose = FALSE)
  writeLines("keep", file.path(root, "a", "b", "c", "f.txt"))
  expect_no_error(dw_mkdir(root, "a/b/c", verbose = FALSE))
  dw_mkdir(root, "a/b/e", verbose = FALSE)
  expect_true(dir.exists(file.path(root, "a", "b", "e")))
  expect_identical(readLines(file.path(root, "a", "b", "c", "f.txt")), "keep")
})

test_that("backslashes and doubled or trailing slashes split into folders", {
  root <- withr::local_tempdir()
  out <- dw_mkdir(root, "x\\y//z/", verbose = FALSE)
  expect_true(dir.exists(file.path(root, "x", "y", "z")))
  expect_match(out, "/x/y/z$")
})

test_that("a missing parent is refused with the envelope and nothing is created", {
  root <- withr::local_tempdir()
  e <- expect_error(dw_mkdir(file.path(root, "absent"), "z", verbose = FALSE))
  expect_envelope(e, "dw_mkdir")
  expect_match(conditionMessage(e), "does not exist")
  expect_false(dir.exists(file.path(root, "absent")))
})

test_that("bad arguments are refused with the envelope", {
  root <- withr::local_tempdir()
  expect_envelope(expect_error(dw_mkdir(c(root, root), "a")), "dw_mkdir")
  expect_envelope(expect_error(dw_mkdir(root, NA_character_)), "dw_mkdir")
  expect_envelope(expect_error(dw_mkdir(root, "//")), "dw_mkdir")
  writeLines("", file.path(root, "afile"))
  e <- expect_error(dw_mkdir(root, "afile/b", verbose = FALSE))
  expect_envelope(e, "dw_mkdir")
  expect_match(conditionMessage(e), "Cannot create")
})

test_that("dw_mkdir follows the verbosity switch", {
  root <- withr::local_tempdir()
  op <- options(dw.verbose = TRUE, dw.debug = FALSE); on.exit(options(op), add = TRUE)
  expect_message(dw_mkdir(root, "m"), "[cso_toolkit.dw_mkdir] Folder [", fixed = TRUE)
  expect_silent(dw_mkdir(root, "m", verbose = FALSE))
  expect_message(dw_mkdir(root, "m/n", debug = TRUE), "[cso_toolkit.dw_mkdir:debug]", fixed = TRUE)
})
