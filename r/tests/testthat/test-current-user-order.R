# One current-user order everywhere: USERNAME, LOGNAME, USER, LNAME, then the
# operating system's user (step 4, decision 3,
# docs/qa-audit-2026-12-05/decisions.md). The sidecars already used it; the
# pull record, the publish payload, the frozen-URL sidecar, the report
# preamble and the generated headers each had their own order. The profile's
# user block is tested in test-create-profile-user-block.R.

local_user_env <- function(..., .env = parent.frame()) {
  vals <- c(USERNAME = "", LOGNAME = "", USER = "", LNAME = "")
  given <- c(...)
  vals[names(given)] <- given
  withr::local_envvar(vals, .local_envir = .env)
}

test_that("every internal user lookup takes LOGNAME before USER and LNAME", {
  local_user_env(LOGNAME = "lg", USER = "us", LNAME = "ln")
  expect_identical(csotoolkit:::.dw_current_user(), "lg")
  expect_identical(csotoolkit:::.cso_user(), "lg")
  expect_identical(csotoolkit:::.dw_publish_user_or_na(), "lg")
})

test_that("LNAME counts when the others are unset", {
  local_user_env(LNAME = "ln")
  expect_identical(csotoolkit:::.cso_user(), "ln")
  expect_identical(csotoolkit:::.dw_publish_user_or_na(), "ln")
})

test_that("with no variable set, the operating system's user", {
  local_user_env()
  os <- unname(Sys.info()[["user"]])
  skip_if(!nzchar(os) || identical(os, "unknown"), "no OS user on this system")
  expect_identical(csotoolkit:::.cso_user(), os)
  expect_identical(csotoolkit:::.dw_publish_user_or_na(), os)
})

test_that("the frozen-URL sidecar records the same user", {
  local_user_env(LOGNAME = "lg", USER = "us")
  d <- withr::local_tempdir()
  f <- file.path(d, "frozen.csv")
  writeLines("a,b", f)
  csotoolkit:::.write_remote_provenance("https://example.com/frozen.csv", f)
  prov <- jsonlite::read_json(paste0(f, ".provenance.json"))
  expect_identical(prov$fetched_by, "lg")
})

test_that("the report preamble and the generated headers name the same user", {
  skip_if_not_installed("dplyr")
  skip_if_not_installed("readr")
  skip_if_not_installed("rlang")
  local_user_env(LOGNAME = "lg", USER = "us")
  d <- withr::local_tempdir()
  f <- file.path(d, "in.csv")
  writeLines(c("REF_AREA,TIME_PERIOD,INDICATOR,OBS_VALUE", "AAA,2019,ED_1,12.5"), f)
  dw_generate_markdown_report(f, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
                           output_path = d, verbose = FALSE)
  expect_true(any(readLines(file.path(d, "in.md")) == "- **User**: lg"))

  s <- dw_create_sector_script("Water", "ws", base_dir = d, verbose = FALSE)
  expect_true(any(readLines(s) == "# Author   : lg"))

  p <- dw_profile_create("proj-x", output_path = d, verbose = FALSE)
  expect_true(any(readLines(p) == "# Author : lg"))
})
