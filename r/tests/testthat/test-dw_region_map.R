# Tests for dw_region_map() (#40, #361).
#
# The release file is private, so every test reads a synthetic file in its
# layout (helper-regions.R). No test goes to the network: the one fetch is
# replaced by a mock.

rm_map <- function(...) data.frame(..., stringsAsFactors = FALSE)

rm_pairs <- function(out, region) sort(out$REF_AREA[out$REGION == region])

test_that("the map has one row per current region and country, sorted, with the release's codes", {
  local_region_release(rm_map(
    REF_AREA  = c("KEN", "AGO", "KEN", "BFA", "KEN", "FRA", "", "MLI"),
    REGION    = c("R_ESA", "R_ESA", "R_SSA", "R_SSA", "R_ESA", "R_OLD", "R_ESA", ""),
    GROUPING  = c("G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF"),
    is_latest = c("True", "True", "True", "True", "True", "False", "True", "True")
  ))
  out <- dw_region_map(verbose = FALSE)
  expect_s3_class(out, "tbl_df")
  expect_identical(names(out), c("GROUPING", "REGION", "REGION_NAME", "REF_AREA", "derived"))
  # KEN is in R_ESA twice in the file: one row. R_OLD is not current. The
  # rows without an ISO3 code or a region code are dropped.
  expect_identical(paste(out$REGION, out$REF_AREA),
                   c("R_ESA AGO", "R_ESA KEN", "R_SSA BFA", "R_SSA KEN"))
  expect_identical(unique(out$GROUPING), "G_UNICEF")
  expect_identical(out$REGION_NAME[1], "Region R_ESA")
  expect_false(any(out$derived))
})

test_that("codes are read as text", {
  # Namibia's ISO2 code is "NA"; a blank is a blank, not a missing value.
  raw <- region_release_frame(rm_map(REF_AREA = c("NAM", "BWA"), REGION = "R1"))
  raw$country_iso2 <- c("NA", "BW")
  raw$country_m49 <- c("516", "072")
  local_region_release(raw = raw)
  out <- dw_region_map(verbose = FALSE)
  expect_identical(out$REF_AREA, c("BWA", "NAM"))
})

test_that("groupings keeps the groupings asked for and refuses one the release lacks", {
  local_region_release(rm_map(
    REF_AREA = c("KEN", "KEN", "FRA"),
    REGION   = c("R_ESA", "INC_LM", "INC_H"),
    GROUPING = c("G_UNICEF", "G_INCOME", "G_INCOME")
  ))
  expect_identical(nrow(dw_region_map(verbose = FALSE)), 3L)
  one <- dw_region_map("G_INCOME", verbose = FALSE)
  expect_identical(one$REGION, c("INC_H", "INC_LM"))
  both <- dw_region_map(c("G_INCOME", "G_UNICEF"), verbose = FALSE)
  expect_identical(nrow(both), 3L)
  err <- expect_error(dw_region_map(c("G_INCOME", "G_NONE"), verbose = FALSE),
                      "Unknown grouping(s): G_NONE", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), "Groupings of this release: G_INCOME, G_UNICEF", fixed = TRUE)
  for (bad in list(character(0), 1L, NA_character_)) {
    err <- expect_error(dw_region_map(bad, verbose = FALSE), "`groupings` must be", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
  }
})

rm_gaps <- function() rm_map(
  REF_AREA = c("DZA", "EGY", "", "KEN", "AUS", "NZL", "FJI", "AUS", "NZL"),
  COUNTRY  = c("Algeria", "Egypt", "Sahrawi Republic", "Kenya", "Australia", "New Zealand", "Fiji",
               "Australia", "New Zealand"),
  REGION   = c("AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_EASTERN_AFRICA",
               "UNSDG_OCEANIA", "UNSDG_OCEANIA", "UNSDG_OCEANIA",
               "UNSDG_AUSTRALIANEWZEALAND", "UNSDG_AUSTRALIANEWZEALAND"),
  GROUPING = c(rep("AU_AFRICA", 4), rep("UNSDG_REGION_GLOBAL", 5))
)

test_that("the three gaps of the release are filled by rule and marked as derived", {
  local_region_release(rm_gaps())
  out <- dw_region_map(verbose = FALSE)
  # 1. The Sahrawi Republic row has no ISO3 code: ESH.
  expect_identical(rm_pairs(out, "AU_NORTHERN_AFRICA"), c("DZA", "EGY", "ESH"))
  # 2. AU_AFRICA is every member of the African Union regions.
  expect_identical(rm_pairs(out, "AU_AFRICA"), c("DZA", "EGY", "ESH", "KEN"))
  expect_identical(unique(out$GROUPING[out$REGION == "AU_AFRICA"]), "AU_AFRICA")
  expect_identical(unique(out$REGION_NAME[out$REGION == "AU_AFRICA"]), "African Union")
  # 3. Oceania without Australia and New Zealand.
  expect_identical(rm_pairs(out, "UNSDG_OCEANIAexAUSNZL"), "FJI")
  expect_identical(unique(out$GROUPING[out$REGION == "UNSDG_OCEANIAexAUSNZL"]), "UNSDG_REGION_GLOBAL")
  # Only the rows made by a rule are marked.
  marked <- out[out$derived, ]
  expect_identical(sort(paste(marked$REGION, marked$REF_AREA)),
                   sort(c("AU_NORTHERN_AFRICA ESH", paste("AU_AFRICA", c("DZA", "EGY", "ESH", "KEN")),
                          "UNSDG_OCEANIAexAUSNZL FJI")))
  expect_identical(rm_pairs(out, "UNSDG_OCEANIA"), c("AUS", "FJI", "NZL"))
})

test_that("derive = FALSE returns the release as published", {
  local_region_release(rm_gaps())
  out <- dw_region_map(derive = FALSE, verbose = FALSE)
  expect_false(any(out$derived))
  expect_false(any(c("AU_AFRICA", "UNSDG_OCEANIAexAUSNZL") %in% out$REGION))
  expect_false("ESH" %in% out$REF_AREA)
  expect_identical(nrow(out), 8L)
})

test_that("a rule stops once the release carries the code or the member", {
  filled <- rbind(
    rm_gaps(),
    rm_map(REF_AREA = c("ESH", "DZA", "PNG"),
           COUNTRY  = c("Western Sahara", "Algeria", "Papua New Guinea"),
           REGION   = c("AU_NORTHERN_AFRICA", "AU_AFRICA", "UNSDG_OCEANIAexAUSNZL"),
           GROUPING = c("AU_AFRICA", "AU_AFRICA", "UNSDG_REGION_GLOBAL"))
  )
  local_region_release(filled)
  out <- dw_region_map(verbose = FALSE)
  expect_false(any(out$derived))
  expect_identical(rm_pairs(out, "AU_NORTHERN_AFRICA"), c("DZA", "EGY", "ESH"))
  expect_identical(rm_pairs(out, "AU_AFRICA"), "DZA")
  expect_identical(rm_pairs(out, "UNSDG_OCEANIAexAUSNZL"), "PNG")
})

test_that("a region file without the release's columns is refused", {
  local_region_release(raw = rm_map(code = "BFA", grp = "WCA"))
  err <- expect_error(dw_region_map(verbose = FALSE), "lacks recognised columns", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), "Got: code, grp", fixed = TRUE)
})

test_that("ref is validated, and the session option names the release to read", {
  d <- withr::local_tempdir()
  local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"), root = d, ref = "release-a")
  local_region_release(rm_map(REF_AREA = "KEN", REGION = "B"), root = d, ref = "release-b")
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "B")            # the option, set last
  expect_identical(dw_region_map(ref = "release-a", verbose = FALSE)$REGION, "A")
  for (bad in list("", "a/b", "a b", c("x", "y"), NA_character_, 7)) {
    err <- expect_error(dw_region_map(ref = bad, verbose = FALSE), "`ref` must be one commit hash", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
  }
})

test_that("the default release is refused when its bytes are not the release's", {
  d <- withr::local_tempdir()
  ref <- .DW_REGION_REF
  path <- local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"), root = d, ref = ref)
  withr::local_options(list(dw.region_ref = NULL))
  err <- expect_error(dw_region_map(verbose = FALSE), "is not the release of 2026-11-07", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), .DW_REGION_RELEASES[[ref]]$sha256, fixed = TRUE)
  expect_match(conditionMessage(err), digest::digest(file = path, algo = "sha256"), fixed = TRUE)
})

test_that("another release is checked against its provenance record when it has one", {
  path <- local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"))
  sidecar <- paste0(path, ".provenance.json")
  jsonlite::write_json(list(sha256 = digest::digest(file = path, algo = "sha256")), sidecar, auto_unbox = TRUE)
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "A")
  jsonlite::write_json(list(sha256 = strrep("0", 64)), sidecar, auto_unbox = TRUE)
  err <- expect_error(dw_region_map(verbose = FALSE), "does not match its provenance record", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
})

test_that("reviewer mode reads a frozen release and never fetches a missing one", {
  d <- withr::local_tempdir()
  local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"), root = d)
  local_state(dw_mode = "reviewer", dw_frozen_root = file.path(d, "_frozen"))
  local_mocked_bindings(.dw_region_download = function(...) stop("the network was used"))
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "A")
  expect_identical(dw_region_map(refresh = TRUE, verbose = FALSE)$REGION, "A")   # refresh is ignored
  err <- expect_error(dw_region_map(ref = "notfrozen", verbose = FALSE),
                      "Reviewer mode forbids fetching from the network", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), "notfrozen/country_region.csv", fixed = TRUE)
})

test_that("producer mode fetches a missing release once, freezes it and writes its provenance", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.region_ref = "fetched"))
  calls <- 0L
  local_mocked_bindings(.dw_region_download = function(ref, dest) {
    calls <<- calls + 1L
    con <- file(dest, open = "wb")
    utils::write.csv(region_release_frame(rm_map(REF_AREA = "KEN", REGION = paste0("FETCH", calls))),
                     con, row.names = FALSE)
    close(con)
    TRUE
  })
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "FETCH1")
  path <- region_release_path(file.path(d, "_frozen"), "fetched")
  expect_true(file.exists(path))
  prov <- jsonlite::fromJSON(paste0(path, ".provenance.json"))
  expect_identical(prov$url, paste0("https://raw.githubusercontent.com/unicef-drp/",
                                    "Country-and-Region-Metadata-API-DB/fetched/country_region.csv"))
  expect_identical(prov$sha256, digest::digest(file = path, algo = "sha256"))
  # A second call reads the frozen file; refresh = TRUE fetches again.
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "FETCH1")
  expect_identical(calls, 1L)
  expect_identical(dw_region_map(refresh = TRUE, verbose = FALSE)$REGION, "FETCH2")
  expect_identical(calls, 2L)
})

test_that("a fetch that fails says how to get access, and leaves nothing frozen", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.region_ref = "unreachable"))
  local_mocked_bindings(.dw_region_download = function(ref, dest) FALSE)
  err <- expect_error(dw_region_map(verbose = FALSE), "Could not fetch the region release", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), "gh auth login", fixed = TRUE)
  expect_match(conditionMessage(err), "GH_TOKEN", fixed = TRUE)
  expect_false(file.exists(region_release_path(file.path(d, "_frozen"), "unreachable")))
})

test_that("a fetched default release with the wrong bytes is refused and not frozen", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.region_ref = NULL))
  local_mocked_bindings(.dw_region_download = function(ref, dest) {
    writeLines("not the release", dest)
    TRUE
  })
  err <- expect_error(dw_region_map(verbose = FALSE), "is not the release of 2026-11-07", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_false(file.exists(region_release_path(file.path(d, "_frozen"), .DW_REGION_REF)))
})
