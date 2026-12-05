test_that("cso_toolkit_check returns NULL with missing manifest", {
  local_state(dw_apis_allowed = TRUE, dwFunct = "/nonexistent/path")
  res <- cso_toolkit_check(quiet = TRUE)
  expect_null(res)
})

test_that("cso_toolkit_check makes no upstream call in reviewer mode (no-API rule)", {
  # A manifest with an upstream source and no target, so only the mode
  # decides whether the upstream is polled.
  dir <- withr::local_tempdir()
  writeLines(c('source: "unicef-drp/cso-toolkit"', 'pulled_version: "v0.9.0"'),
             file.path(dir, ".toolkit_manifest.yml"))
  calls <- 0L
  local_mocked_bindings(.cso_upstream_latest_tag = function(...) {
    calls <<- calls + 1L; "v0.9.1"
  })
  local_state(dw_apis_allowed = FALSE, dwFunct = dir)
  expect_null(cso_toolkit_check(quiet = TRUE))
  expect_identical(calls, 0L)
  # The same manifest in producer mode does poll, so the count above means something.
  local_state(dw_apis_allowed = TRUE, dwFunct = dir)
  res <- cso_toolkit_check(quiet = TRUE)
  expect_identical(calls, 1L)
  expect_identical(res$upstream_version, "v0.9.1")
})

test_that("cso_toolkit_diff returns NULL silently with no manifest", {
  local_state(dwFunct = "/nonexistent")
  expect_null(cso_toolkit_diff())
})

test_that("cso_toolkit_pull errors with envelope in reviewer mode", {
  local_state(dw_apis_allowed = FALSE)
  err <- tryCatch(cso_toolkit_pull("v0.4.0"), error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "cso_toolkit_pull")
})

test_that("cso_toolkit_pull errors with envelope on missing manifest", {
  local_state(dw_apis_allowed = TRUE, dwFunct = "/nonexistent/path")
  err <- tryCatch(cso_toolkit_pull("v0.4.0"), error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "cso_toolkit_pull")
})
