# #552: dw_use() refuses the region release file's URL, in every mode, and
# names dw_groupings(ref = ) instead. dw_groupings() checks the file
# against its commit before it freezes it; dw_use() would freeze it
# unchecked, at the path dw_groupings() reads. No test here touches the
# network: the refusal comes before the allowlist, the frozen copy and any
# download.

.rr_sha <- "bcb388cbb101b21ae555e6a2222f6b1fefae6564"
.rr_url <- function(ref = .rr_sha) {
  sprintf(
    "https://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/%s/country_region.csv",
    ref
  )
}
.rr_refused <- function(err) {
  inherits(err, "error") &&
    grepl("read with dw_groupings(), not dw_use()", conditionMessage(err), fixed = TRUE)
}

test_that("dw_use refuses the region release file in producer mode and fetches nothing (#552)", {
  tdir <- local_tempdir()
  local_state(
    dw_url_allowlist = dw_default_unicef_allowlist(),
    dw_mode = "producer",
    dw_frozen_root = tdir
  )
  err <- tryCatch(dw_use(.rr_url()), error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_use")
  msg <- conditionMessage(err)
  expect_match(msg, "read with dw_groupings(), not dw_use()", fixed = TRUE)
  expect_match(msg, sprintf('dw_groupings(ref = "%s")', .rr_sha), fixed = TRUE)
  expect_length(list.files(tdir, recursive = TRUE, all.files = TRUE), 0)
})

test_that("dw_use refuses the region release file even when a frozen copy is on disk (#552)", {
  tdir <- local_tempdir()
  local_state(
    dw_url_allowlist = dw_default_unicef_allowlist(),
    dw_mode = "reviewer",
    dw_frozen_root = tdir
  )
  frozen <- file.path(tdir, "raw.githubusercontent.com", "unicef-drp",
                      "Country-and-Region-Metadata-API-DB", .rr_sha,
                      "country_region.csv")
  dir.create(dirname(frozen), recursive = TRUE)
  writeLines(c("a,b", "1,x"), con = frozen)
  err <- tryCatch(dw_use(.rr_url()), error = identity)
  expect_true(.rr_refused(err))
  expect_envelope(err, function_name = "dw_use")
})

test_that("every GitHub form of the release file is refused, before the allowlist (#552)", {
  local_state(dw_url_allowlist = character(0))
  urls <- c(
    .rr_url(),
    .rr_url("main"),
    .rr_url("refs/heads/staging"),
    "https://raw.githubusercontent.com/unicef-drp/country-and-region-metadata-api-db/main/country_region.csv",
    "https://RAW.GITHUBUSERCONTENT.COM/UNICEF-DRP/Country-and-Region-Metadata-API-DB/main/COUNTRY_REGION.CSV",
    "https://github.com/unicef-drp/Country-and-Region-Metadata-API-DB/raw/main/country_region.csv",
    "https://github.com/unicef-drp/Country-and-Region-Metadata-API-DB/blob/main/country_region.csv?raw=true",
    "http://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB/main/country_region.csv#top"
  )
  for (u in urls) {
    expect_true(.rr_refused(tryCatch(dw_use(u), error = identity)), info = u)
  }
  # A ref that is not a full commit hash: the fix shows a placeholder.
  err <- tryCatch(dw_use(.rr_url("main")), error = identity)
  expect_match(conditionMessage(err), 'dw_groupings(ref = "<full commit hash>")', fixed = TRUE)
  # A hash in upper case is shown in lower case, as ref takes it.
  err <- tryCatch(dw_use(.rr_url(toupper(.rr_sha))), error = identity)
  expect_match(conditionMessage(err), sprintf('dw_groupings(ref = "%s")', .rr_sha), fixed = TRUE)
})

test_that("other files and other repositories are left to the allowlist (#552)", {
  local_state(dw_url_allowlist = character(0))
  urls <- c(
    sub("country_region\\.csv$", "README.md", .rr_url()),
    paste0(.rr_url(), ".bak"),
    "https://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata/main/country_region.csv",
    "https://raw.githubusercontent.com/unicef-drp/Country-and-Region-Metadata-API-DB-fork/main/country_region.csv",
    "https://raw.githubusercontent.com/other-org/Country-and-Region-Metadata-API-DB/main/country_region.csv"
  )
  for (u in urls) {
    err <- tryCatch(dw_use(u), error = identity)
    expect_false(.rr_refused(err), info = u)
    expect_match(conditionMessage(err), "dw_url_allowlist", info = u)
  }
})

test_that("the rule matches every URL dw_groupings() builds (#552)", {
  refs <- c(csotoolkit:::.DW_GROUPING_REF, names(csotoolkit:::.DW_GROUPING_RELEASES))
  for (r in refs) {
    expect_true(csotoolkit:::.dw_is_region_release_url(csotoolkit:::.dw_grouping_url(r)), info = r)
  }
})
