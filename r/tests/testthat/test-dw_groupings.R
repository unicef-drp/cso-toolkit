# Tests for dw_groupings() (#40, #361).
#
# The release file is private, so every test reads a synthetic file in its
# layout (helper-regions.R). No test goes to the network: the one fetch is
# replaced by a mock, and so is the request for the file's git blob id
# (#528).

rm_map <- function(...) data.frame(..., stringsAsFactors = FALSE)

rm_pairs <- function(out, region) sort(out$REF_AREA[out$GROUP == region])

# A synthetic release file, written once, for a mocked fetch to copy.
rm_release_file <- function(d, group = "A") {
  f <- file.path(d, paste0("release_", group, ".csv"))
  con <- file(f, open = "wb")
  utils::write.csv(region_release_frame(rm_map(REF_AREA = "KEN", GROUP = group)), con, row.names = FALSE)
  close(con)
  f
}

test_that("the map has one row per current region and country, sorted, with the release's codes", {
  local_region_release(rm_map(
    REF_AREA  = c("KEN", "AGO", "KEN", "BFA", "KEN", "FRA", "", "MLI"),
    GROUP    = c("R_ESA", "R_ESA", "R_SSA", "R_SSA", "R_ESA", "R_OLD", "R_ESA", ""),
    GROUPING  = c("G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF", "G_UNICEF"),
    is_latest = c("True", "True", "True", "True", "True", "False", "True", "True")
  ))
  out <- dw_groupings(verbose = FALSE)
  expect_s3_class(out, "tbl_df")
  expect_identical(names(out), c("GROUPING", "GROUP", "GROUP_NAME", "REF_AREA", "REF_AREA_NAME",
                                 "derived"))
  # KEN is in R_ESA twice in the file: one row. R_OLD is not current. The
  # rows without an ISO3 code or a region code are dropped.
  expect_identical(paste(out$GROUP, out$REF_AREA),
                   c("R_ESA AGO", "R_ESA KEN", "R_SSA BFA", "R_SSA KEN"))
  expect_identical(unique(out$GROUPING), "G_UNICEF")
  expect_identical(out$GROUP_NAME[1], "Region R_ESA")
  expect_false(any(out$derived))
})

test_that("codes are read as text", {
  # "NA" is a code, not a missing value, and "072" keeps its zero: both in
  # columns the map returns, and in columns it only reads past.
  raw <- region_release_frame(rm_map(REF_AREA = c("NAM", "BWA", "KEN"), GROUP = c("NA", "072", "NA"),
                                     GROUP_NAME = c("NA", "007", "NA"), GROUPING = "NA"))
  raw$country_iso2 <- c("NA", "BW", "KE")
  raw$country_m49 <- c("516", "072", "404")
  local_region_release(raw = raw)
  out <- dw_groupings(verbose = FALSE)
  expect_identical(paste(out$GROUPING, out$GROUP, out$GROUP_NAME, out$REF_AREA),
                   c("NA 072 007 BWA", "NA NA NA KEN", "NA NA NA NAM"))
  expect_identical(unname(vapply(out, class, character(1))),
                   c("character", "character", "character", "character", "character", "logical"))
})

test_that("the map is sorted byte by byte, whatever the session's locale", {
  # In byte order every capital letter comes before every small one; a
  # locale's order would put "a_low" first.
  local_region_release(rm_map(REF_AREA = c("KEN", "KEN", "KEN"), GROUP = c("a_low", "B_UP", "_under"),
                              GROUPING = c("g", "G", "G")))
  out <- dw_groupings(verbose = FALSE)
  expect_identical(paste(out$GROUPING, out$GROUP), c("G B_UP", "G _under", "g a_low"))
})

test_that("a region has one name, the words its names share at the start", {
  local_region_release(rm_map(
    REF_AREA    = c("AGO", "NPL", "HTI", "KEN", "FRA", "BRA", "PER"),
    GROUP      = c("R_LDC", "R_LDC", "R_LDC", "R_ONE", "R_ONE", "R_NONE", "R_NONE"),
    GROUP_NAME = c("LDC Africa", "LDC Asia", "LDC Americas", "Only name", "Only name", "North", "South")
  ))
  out <- dw_groupings(verbose = FALSE)
  names_of <- function(region) unique(out$GROUP_NAME[out$GROUP == region])
  expect_identical(names_of("R_LDC"), "LDC")
  expect_identical(names_of("R_ONE"), "Only name")
  expect_identical(names_of("R_NONE"), "")
  expect_identical(nrow(unique(out[, c("GROUP", "GROUP_NAME")])), 3L)
})

test_that("a country has its UNICEF name, the same on every row, and never a source's name", {
  # KEN has its UNICEF name on one row only, AGO's has spaces around it,
  # and BFA has none. Each source names the countries its own way.
  local_region_release(rm_map(
    REF_AREA    = c("KEN", "KEN", "AGO", "BFA"),
    GROUP       = c("R_ESA", "R_SSA", "R_ESA", "R_SSA"),
    GROUPING    = c("G_ONE", "G_TWO", "G_ONE", "G_TWO"),
    COUNTRY     = c("Kenya (source A)", "KENYA (source B)", "Angola (source A)", "Burkina (source B)"),
    UNICEF_NAME = c("Kenya", "", " Angola ", "")
  ))
  out <- dw_groupings(verbose = FALSE)
  expect_identical(out$REF_AREA_NAME[out$REF_AREA == "KEN"], c("Kenya", "Kenya"))
  expect_identical(out$REF_AREA_NAME[out$REF_AREA == "AGO"], "Angola")
  # No UNICEF name: "", as a group without a name, and not the source's.
  expect_identical(out$REF_AREA_NAME[out$REF_AREA == "BFA"], "")
  expect_false(anyNA(out$REF_AREA_NAME))
  # The name is taken over the whole release, so the groupings asked for
  # do not change it: KEN's only named row is in G_ONE.
  one <- dw_groupings("G_TWO", verbose = FALSE)
  expect_identical(paste(one$REF_AREA, one$REF_AREA_NAME), c("BFA ", "KEN Kenya"))
})

test_that("a code with two UNICEF names takes the first in byte order, with a warning", {
  local_region_release(rm_map(REF_AREA = c("KEN", "KEN", "AGO"), GROUP = c("R_A", "R_B", "R_A"),
                              UNICEF_NAME = c("Kenya", "KENYA", "Angola")))
  w <- expect_warning(out <- dw_groupings(verbose = FALSE), "more than one UNICEF name", fixed = TRUE)
  expect_match(conditionMessage(w), "^\\[cso_toolkit\\.dw_groupings\\] GROUP_SEVERAL_NAMES: 1 country code")
  expect_match(conditionMessage(w), "release: KEN\n", fixed = TRUE)
  expect_identical(unique(out$REF_AREA_NAME[out$REF_AREA == "KEN"]), "KENYA")
  expect_identical(out$REF_AREA_NAME[out$REF_AREA == "AGO"], "Angola")
})

test_that("a release file without the UNICEF names is refused", {
  raw <- region_release_frame(rm_map(REF_AREA = "KEN", GROUP = "R_A"))
  raw$unicef_country_name <- NULL
  local_region_release(raw = raw)
  err <- expect_error(dw_groupings(verbose = FALSE),
                      "lacks recognised columns: unicef_country_name", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
})

test_that("a region code in two groupings keeps its members in each", {
  local_region_release(rm_map(
    REF_AREA = c("KEN", "UGA", "KEN", "TZA"),
    GROUP   = "SHARED",
    GROUPING = c("G_A", "G_A", "G_B", "G_B")
  ))
  out <- dw_groupings(verbose = FALSE)
  expect_identical(paste(out$GROUPING, out$REF_AREA), c("G_A KEN", "G_A UGA", "G_B KEN", "G_B TZA"))
  expect_identical(dw_groupings("G_B", verbose = FALSE)$REF_AREA, c("KEN", "TZA"))
})

test_that("a file with no current membership is refused with the envelope", {
  header_only <- region_release_frame(rm_map(REF_AREA = "KEN", GROUP = "A"))[0, ]
  local_region_release(raw = header_only)
  for (derive in c(TRUE, FALSE)) {
    err <- expect_error(dw_groupings(derive = derive, verbose = FALSE),
                        "has no current membership", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
    expect_match(conditionMessage(err), "Rows: 0.", fixed = TRUE)
  }
  # Current rows are marked "True"; another spelling is not guessed at.
  local_region_release(rm_map(REF_AREA = c("KEN", "UGA"), GROUP = "A", is_latest = c("T", "1")))
  err <- expect_error(dw_groupings(verbose = FALSE), "has no current membership", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "Rows: 2. Rows with is_latest = True: 0.", fixed = TRUE)
  # Case and blanks around the mark do not matter.
  local_region_release(rm_map(REF_AREA = c("KEN", "UGA"), GROUP = "A", is_latest = c("TRUE", " true ")))
  expect_identical(dw_groupings(verbose = FALSE)$REF_AREA, c("KEN", "UGA"))
})

test_that("derive and overwrite must be TRUE or FALSE", {
  local_region_release(rm_map(REF_AREA = "KEN", GROUP = "A"))
  for (bad in list(1, "yes", NA, NULL, c(TRUE, FALSE))) {
    err <- expect_error(dw_groupings(derive = bad, verbose = FALSE), "`derive` must be TRUE or FALSE", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
    err <- expect_error(dw_groupings(overwrite = bad, verbose = FALSE), "`overwrite` must be TRUE or FALSE", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
  }
})

test_that("groupings keeps the groupings asked for and refuses one the release lacks", {
  local_region_release(rm_map(
    REF_AREA = c("KEN", "KEN", "FRA"),
    GROUP   = c("R_ESA", "INC_LM", "INC_H"),
    GROUPING = c("G_UNICEF", "G_INCOME", "G_INCOME")
  ))
  expect_identical(nrow(dw_groupings(verbose = FALSE)), 3L)
  one <- dw_groupings("G_INCOME", verbose = FALSE)
  expect_identical(one$GROUP, c("INC_H", "INC_LM"))
  both <- dw_groupings(c("G_INCOME", "G_UNICEF"), verbose = FALSE)
  expect_identical(nrow(both), 3L)
  err <- expect_error(dw_groupings(c("G_INCOME", "G_NONE"), verbose = FALSE),
                      "Unknown grouping(s): G_NONE", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "Groupings of this release: G_INCOME, G_UNICEF", fixed = TRUE)
  for (bad in list(character(0), 1L, NA_character_)) {
    err <- expect_error(dw_groupings(bad, verbose = FALSE), "`groupings` must be", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
  }
})

rm_gaps <- function() rm_map(
  REF_AREA = c("DZA", "EGY", "", "KEN", "AUS", "NZL", "FJI", "AUS", "NZL"),
  COUNTRY  = c("Algeria", "Egypt", "Sahrawi Republic", "Kenya", "Australia", "New Zealand", "Fiji",
               "Australia", "New Zealand"),
  GROUP   = c("AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_EASTERN_AFRICA",
               "UNSDG_OCEANIA", "UNSDG_OCEANIA", "UNSDG_OCEANIA",
               "UNSDG_AUSTRALIANEWZEALAND", "UNSDG_AUSTRALIANEWZEALAND"),
  GROUPING = c(rep("AU_AFRICA", 4), rep("UNSDG_REGION_GLOBAL", 5))
)

test_that("the three gaps of the release are filled by rule and marked as derived", {
  local_region_release(rm_gaps())
  out <- dw_groupings(verbose = FALSE)
  # 1. The Sahrawi Republic row has no ISO3 code: ESH.
  expect_identical(rm_pairs(out, "AU_NORTHERN_AFRICA"), c("DZA", "EGY", "ESH"))
  # 2. AU_AFRICA is every member of the African Union regions.
  expect_identical(rm_pairs(out, "AU_AFRICA"), c("DZA", "EGY", "ESH", "KEN"))
  expect_identical(unique(out$GROUPING[out$GROUP == "AU_AFRICA"]), "AU_AFRICA")
  expect_identical(unique(out$GROUP_NAME[out$GROUP == "AU_AFRICA"]), "African Union")
  # 3. Oceania without Australia and New Zealand.
  expect_identical(rm_pairs(out, "UNSDG_OCEANIAexAUSNZL"), "FJI")
  expect_identical(unique(out$GROUPING[out$GROUP == "UNSDG_OCEANIAexAUSNZL"]), "UNSDG_REGION_GLOBAL")
  # Only the rows made by a rule are marked.
  marked <- out[out$derived, ]
  expect_identical(sort(paste(marked$GROUP, marked$REF_AREA)),
                   sort(c("AU_NORTHERN_AFRICA ESH", paste("AU_AFRICA", c("DZA", "EGY", "ESH", "KEN")),
                          "UNSDG_OCEANIAexAUSNZL FJI")))
  expect_identical(rm_pairs(out, "UNSDG_OCEANIA"), c("AUS", "FJI", "NZL"))
})

test_that("the derived rows carry the name of the country's other rows", {
  gaps <- rm_gaps()
  gaps$UNICEF_NAME <- c("Algeria", "Egypt", "", "Kenya", "Australia", "New Zealand", "Fiji",
                        "Australia", "New Zealand")
  local_region_release(gaps)
  out <- dw_groupings(verbose = FALSE)
  au <- out[out$GROUP == "AU_AFRICA", ]
  expect_true(all(au$derived))
  # ESH has no row with a UNICEF name in this file.
  expect_identical(paste0(au$REF_AREA, "=", au$REF_AREA_NAME),
                   c("DZA=Algeria", "EGY=Egypt", "ESH=", "KEN=Kenya"))
  expect_identical(out$REF_AREA_NAME[out$GROUP == "UNSDG_OCEANIAexAUSNZL"], "Fiji")
  # One name per code over the whole map.
  expect_true(all(tapply(out$REF_AREA_NAME, out$REF_AREA, function(n) length(unique(n))) == 1L))
})

test_that("derive = FALSE returns the release as published", {
  local_region_release(rm_gaps())
  out <- dw_groupings(derive = FALSE, verbose = FALSE)
  expect_false(any(out$derived))
  expect_false(any(c("AU_AFRICA", "UNSDG_OCEANIAexAUSNZL") %in% out$GROUP))
  expect_false("ESH" %in% out$REF_AREA)
  expect_identical(nrow(out), 8L)
})

test_that("a rule stops once the release carries the code or the member", {
  filled <- rbind(
    rm_gaps(),
    rm_map(REF_AREA = c("ESH", "DZA", "PNG"),
           COUNTRY  = c("Western Sahara", "Algeria", "Papua New Guinea"),
           GROUP   = c("AU_NORTHERN_AFRICA", "AU_AFRICA", "UNSDG_OCEANIAexAUSNZL"),
           GROUPING = c("AU_AFRICA", "AU_AFRICA", "UNSDG_REGION_GLOBAL"))
  )
  local_region_release(filled)
  out <- dw_groupings(verbose = FALSE)
  expect_false(any(out$derived))
  expect_identical(rm_pairs(out, "AU_NORTHERN_AFRICA"), c("DZA", "EGY", "ESH"))
  expect_identical(rm_pairs(out, "AU_AFRICA"), "DZA")
  expect_identical(rm_pairs(out, "UNSDG_OCEANIAexAUSNZL"), "PNG")
})

test_that("a region file without the release's columns is refused", {
  local_region_release(raw = rm_map(code = "BFA", grp = "WCA"))
  err <- expect_error(dw_groupings(verbose = FALSE), "lacks recognised columns", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "Got: code, grp", fixed = TRUE)
})

test_that("the Sahrawi rule applies in the African Union grouping only, and to a respelled name", {
  local_region_release(rm_map(
    REF_AREA = c("DZA", "", "MAR", ""),
    COUNTRY  = c("Algeria", "Sahrawi Arab Democratic Republic", "Morocco", "Sahrawi Republic"),
    GROUP   = c("AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "OTHER_NORTH", "OTHER_NORTH"),
    GROUPING = c("AU_AFRICA", "AU_AFRICA", "G_OTHER", "G_OTHER")
  ))
  out <- dw_groupings(verbose = FALSE)
  expect_identical(rm_pairs(out, "AU_NORTHERN_AFRICA"), c("DZA", "ESH"))
  expect_identical(rm_pairs(out, "OTHER_NORTH"), "MAR")
})

test_that("AU_AFRICA is derived while the release gives that code no member with an ISO3 code", {
  local_region_release(rm_map(
    REF_AREA = c("DZA", "KEN", ""),
    COUNTRY  = c("Algeria", "Kenya", "African Union"),
    GROUP   = c("AU_NORTHERN_AFRICA", "AU_EASTERN_AFRICA", "AU_AFRICA"),
    GROUPING = "AU_AFRICA"
  ))
  out <- dw_groupings(verbose = FALSE)
  expect_identical(rm_pairs(out, "AU_AFRICA"), c("DZA", "KEN"))
  expect_true(all(out$derived[out$GROUP == "AU_AFRICA"]))
})

test_that("the Oceania rule follows Oceania's grouping and makes no empty region", {
  moved <- rm_gaps()
  moved$GROUPING[moved$GROUPING == "UNSDG_REGION_GLOBAL"] <- "G_MOVED"
  local_region_release(moved)
  out <- dw_groupings(verbose = FALSE)
  expect_identical(unique(out$GROUPING[out$GROUP == "UNSDG_OCEANIAexAUSNZL"]), "G_MOVED")
  expect_identical(dw_groupings("G_MOVED", verbose = FALSE)$REF_AREA[
    dw_groupings("G_MOVED", verbose = FALSE)$GROUP == "UNSDG_OCEANIAexAUSNZL"], "FJI")
  # Oceania with Australia and New Zealand alone: nothing is left to derive.
  only <- rm_gaps()
  only <- only[!(only$REF_AREA == "FJI"), ]
  local_region_release(only)
  out <- dw_groupings(verbose = FALSE)
  expect_false("UNSDG_OCEANIAexAUSNZL" %in% out$GROUP)
  expect_identical(rm_pairs(out, "UNSDG_OCEANIA"), c("AUS", "NZL"))
})

test_that("ref is a full commit hash, and the session option names the release to read", {
  d <- withr::local_tempdir()
  local_region_release(rm_map(REF_AREA = "KEN", GROUP = "A"), root = d, ref = grouping_ref("a"))
  local_region_release(rm_map(REF_AREA = "KEN", GROUP = "B"), root = d, ref = grouping_ref("b"))
  expect_identical(dw_groupings(verbose = FALSE)$GROUP, "B")            # the option, set last
  expect_identical(dw_groupings(ref = grouping_ref("a"), verbose = FALSE)$GROUP, "A")
  expect_identical(dw_groupings(ref = grouping_ref("A"), verbose = FALSE)$GROUP, "A")   # read in lower case
  # A branch, a tag, a short hash, a path and a hash with a dot are refused:
  # each could move, or name another folder for the same commit.
  for (bad in list("", "a/b", "a b", c("x", "y"), NA_character_, 7, "main", "v1.0", "efc7276", ".", "..",
                   paste0(grouping_ref("a"), "."), paste0(grouping_ref("a"), "\n"), strrep("g", 40))) {
    err <- expect_error(dw_groupings(ref = bad, verbose = FALSE), "`ref` must be the full commit hash", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
  }
  withr::local_options(list(dw.grouping_ref = "main"))
  expect_error(dw_groupings(verbose = FALSE), "`ref` must be the full commit hash", fixed = TRUE)
})

test_that("the default release is refused when its bytes are not the release's, in either mode", {
  d <- withr::local_tempdir()
  ref <- .DW_GROUPING_REF
  path <- local_region_release(rm_map(REF_AREA = "KEN", GROUP = "A"), root = d, ref = ref)
  withr::local_options(list(dw.grouping_ref = NULL))
  for (mode in c("producer", "reviewer")) {
    local_state(dw_mode = mode, dw_frozen_root = file.path(d, "_frozen"))
    err <- expect_error(dw_groupings(verbose = FALSE), "is not the release of 2026-12-22", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
    expect_match(conditionMessage(err), .DW_GROUPING_RELEASES[[ref]]$sha256, fixed = TRUE)
    expect_match(conditionMessage(err), digest::digest(file = path, algo = "sha256"), fixed = TRUE)
    # The same commit in capitals is the same release, with the same check.
    expect_error(dw_groupings(ref = toupper(ref), verbose = FALSE), "is not the release of 2026-12-22", fixed = TRUE)
  }
})

test_that("another release is read only against a provenance record that vouches for it", {
  path <- local_region_release(rm_map(REF_AREA = "KEN", GROUP = "A"), sidecar = FALSE)
  sidecar <- paste0(path, ".provenance.json")
  no_record <- function() {
    err <- expect_error(dw_groupings(verbose = FALSE), "has no provenance record to check it against", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
  }
  no_record()                                                      # no sidecar
  writeLines("not json {", sidecar); no_record()                   # a sidecar that is not JSON
  jsonlite::write_json(list(url = "x"), sidecar, auto_unbox = TRUE); no_record()      # no sha256
  jsonlite::write_json(list(sha256 = 12345), sidecar, auto_unbox = TRUE); no_record() # not a hash
  jsonlite::write_json(list(sha256 = ""), sidecar, auto_unbox = TRUE); no_record()
  jsonlite::write_json(list(sha256 = toupper(digest::digest(file = path, algo = "sha256"))), sidecar, auto_unbox = TRUE)
  expect_identical(dw_groupings(verbose = FALSE)$GROUP, "A")
  jsonlite::write_json(list(sha256 = strrep("0", 64)), sidecar, auto_unbox = TRUE)
  for (mode in c("producer", "reviewer")) {
    local_state(dw_mode = mode)
    err <- expect_error(dw_groupings(verbose = FALSE), "does not match its provenance record", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
  }
})

test_that("reviewer mode reads a frozen release and never fetches a missing one", {
  d <- withr::local_tempdir()
  local_region_release(rm_map(REF_AREA = "KEN", GROUP = "A"), root = d)
  local_state(dw_mode = "reviewer", dw_frozen_root = file.path(d, "_frozen"))
  local_mocked_bindings(.dw_grouping_download = function(...) stop("the network was used"),
                        .dw_grouping_remote_blob = function(...) stop("the network was used"))
  expect_identical(dw_groupings(verbose = FALSE)$GROUP, "A")
  expect_error(dw_groupings(overwrite = TRUE, verbose = FALSE),
               "A reviewer session does not replace the frozen region release", fixed = TRUE)
  err <- expect_error(dw_groupings(ref = grouping_ref("0"), verbose = FALSE),
                      "Reviewer mode forbids fetching from the network", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), paste0(grouping_ref("0"), "/country_region.csv"), fixed = TRUE)
})

test_that("producer mode fetches a missing release once, freezes it and writes its provenance", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.grouping_ref = grouping_ref("f")))
  calls <- 0L
  fetched <- NULL
  local_mocked_bindings(.dw_grouping_download = function(ref, dest) {
    calls <<- calls + 1L
    con <- file(dest, open = "wb")
    utils::write.csv(region_release_frame(rm_map(REF_AREA = "KEN", GROUP = paste0("FETCH", calls))),
                     con, row.names = FALSE)
    close(con)
    fetched <<- dest
    TRUE
  }, .dw_grouping_remote_blob = function(ref) .dw_git_blob_id(fetched))
  expect_identical(dw_groupings(verbose = FALSE)$GROUP, "FETCH1")
  path <- region_release_path(file.path(d, "_frozen"), grouping_ref("f"))
  expect_true(file.exists(path))
  prov <- jsonlite::fromJSON(paste0(path, ".provenance.json"))
  expect_identical(prov$url, paste0("https://raw.githubusercontent.com/unicef-drp/",
                                    "Country-and-Region-Metadata-API-DB/", grouping_ref("f"), "/country_region.csv"))
  expect_identical(prov$sha256, digest::digest(file = path, algo = "sha256"))
  expect_identical(prov$git_blob, .dw_git_blob_id(path))
  # A second call reads the frozen file; overwrite = TRUE fetches again.
  expect_identical(dw_groupings(verbose = FALSE)$GROUP, "FETCH1")
  expect_identical(calls, 1L)
  expect_identical(dw_groupings(overwrite = TRUE, verbose = FALSE)$GROUP, "FETCH2")
  expect_identical(calls, 2L)
  # The second fetch rewrote the record, so the new file reads against it.
  expect_identical(jsonlite::fromJSON(paste0(path, ".provenance.json"))$sha256,
                   digest::digest(file = path, algo = "sha256"))
  expect_identical(dw_groupings(verbose = FALSE)$GROUP, "FETCH2")
  expect_identical(calls, 2L)
})

test_that("a fetch that fails says how to get access, and leaves nothing frozen", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.grouping_ref = grouping_ref("e")))
  local_mocked_bindings(.dw_grouping_download = function(ref, dest) FALSE)
  err <- expect_error(dw_groupings(verbose = FALSE), "Could not fetch the region release", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "gh auth login", fixed = TRUE)
  expect_match(conditionMessage(err), "GH_TOKEN", fixed = TRUE)
  expect_false(file.exists(region_release_path(file.path(d, "_frozen"), grouping_ref("e"))))
})

test_that("a fetched file that is not the release file is not frozen, for any release", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  local_mocked_bindings(.dw_grouping_download = function(ref, dest) {
    writeLines("<html>blocked by a proxy</html>", dest)
    TRUE
  })
  for (ref in c(grouping_ref("d"), .DW_GROUPING_REF)) {
    err <- expect_error(dw_groupings(ref = ref, verbose = FALSE), "Could not fetch the region release", fixed = TRUE)
    expect_envelope(err, "dw_groupings")
    path <- region_release_path(file.path(d, "_frozen"), ref)
    expect_false(file.exists(path))
    expect_false(file.exists(paste0(path, ".provenance.json")))
  }
})

test_that("a fetched default release with the wrong bytes is refused and not frozen", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.grouping_ref = NULL))
  local_mocked_bindings(.dw_grouping_download = function(ref, dest) {
    con <- file(dest, open = "wb")
    utils::write.csv(region_release_frame(rm_map(REF_AREA = "KEN", GROUP = "A")), con, row.names = FALSE)
    close(con)
    TRUE
  }, .dw_grouping_remote_blob = function(ref) NULL)   # no blob id: the recorded SHA-256 decides
  err <- expect_error(dw_groupings(verbose = FALSE), "The fetched file is not the release of 2026-12-22", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "was not frozen", fixed = TRUE)
  expect_false(grepl("Rtmp", conditionMessage(err), fixed = TRUE))       # no path of a deleted temporary file
  path <- region_release_path(file.path(d, "_frozen"), .DW_GROUPING_REF)
  expect_false(file.exists(path))
  expect_false(file.exists(paste0(path, ".provenance.json")))
})

test_that("the git blob id is the one git computes", {
  d <- withr::local_tempdir()
  hello <- file.path(d, "hello.txt"); writeBin(charToRaw("hello\n"), hello)
  empty <- file.path(d, "empty.txt"); writeBin(raw(0), empty)
  # The ids `git hash-object` gives for these bytes.
  expect_identical(.dw_git_blob_id(hello), "ce013625030ba8dba906f756967f9e9ca394464a")
  expect_identical(.dw_git_blob_id(empty), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391")
})

test_that("GitHub's answer gives the blob id, also without the file's content", {
  sha <- strrep("ab", 20)
  answer <- function(...) jsonlite::toJSON(list(...), auto_unbox = TRUE)
  # A large file: the answer carries the id but not the content.
  expect_identical(.dw_grouping_blob_from_answer(answer(type = "file", name = "country_region.csv", sha = sha,
                                                        size = 5000000, content = "", encoding = "none")), sha)
  expect_identical(.dw_grouping_blob_from_answer(answer(type = "file", sha = sha, content = "aXNfbGF0ZXN0\n",
                                                        encoding = "base64")), sha)
  expect_null(.dw_grouping_blob_from_answer(answer(type = "dir", sha = sha)))
  expect_null(.dw_grouping_blob_from_answer(answer(type = "file", content = "")))
  expect_null(.dw_grouping_blob_from_answer(answer(type = "file", sha = toupper(sha))))
  expect_null(.dw_grouping_blob_from_answer(answer(type = "file", sha = substr(sha, 1, 7))))
  expect_null(.dw_grouping_blob_from_answer('[{"type": "file", "sha": "x"}]'))
  expect_null(.dw_grouping_blob_from_answer("<html>sign in</html>"))
  expect_null(.dw_grouping_blob_from_answer(character(0)))
})

test_that("a fetch whose git blob id is its commit's is frozen, with the id in its record", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  src <- rm_release_file(d)
  asked <- character(0)
  local_mocked_bindings(
    .dw_grouping_download = function(ref, dest) file.copy(src, dest, overwrite = TRUE),
    .dw_grouping_remote_blob = function(ref) {
      asked <<- c(asked, ref)
      .dw_git_blob_id(src)
    })
  expect_identical(dw_groupings(ref = grouping_ref("9"), verbose = FALSE)$GROUP, "A")
  expect_identical(asked, grouping_ref("9"))
  path <- region_release_path(file.path(d, "_frozen"), grouping_ref("9"))
  prov <- jsonlite::fromJSON(paste0(path, ".provenance.json"))
  expect_identical(prov$git_blob, .dw_git_blob_id(path))
  expect_identical(names(prov)[1:3], c("url", "sha256", "git_blob"))
})

test_that("a fetch whose git blob id is not its commit's is refused and not frozen, for any release", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  src <- rm_release_file(d)
  local_mocked_bindings(
    .dw_grouping_download = function(ref, dest) file.copy(src, dest, overwrite = TRUE),
    .dw_grouping_remote_blob = function(ref) strrep("0", 40))
  for (ref in c(grouping_ref("8"), .DW_GROUPING_REF)) {
    err <- expect_error(dw_groupings(ref = ref, verbose = FALSE), paste("is not the file of commit", ref), fixed = TRUE)
    expect_envelope(err, "dw_groupings")
    expect_match(conditionMessage(err), "was not frozen", fixed = TRUE)
    expect_match(conditionMessage(err), strrep("0", 40), fixed = TRUE)
    expect_match(conditionMessage(err), .dw_git_blob_id(src), fixed = TRUE)
    expect_false(grepl("Rtmp", conditionMessage(err), fixed = TRUE))     # no path of a deleted temporary file
    path <- region_release_path(file.path(d, "_frozen"), ref)
    expect_false(file.exists(path))
    expect_false(file.exists(paste0(path, ".provenance.json")))
  }
})

test_that("with no blob id from GitHub, a recorded release is checked against its SHA-256 and another commit stops", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  src <- rm_release_file(d)
  recorded <- grouping_ref("7")
  releases <- .DW_GROUPING_RELEASES
  releases[[recorded]] <- list(date = "2026-01-01", sha256 = digest::digest(file = src, algo = "sha256"))
  local_mocked_bindings(
    .DW_GROUPING_RELEASES = releases,
    .dw_grouping_download = function(ref, dest) file.copy(src, dest, overwrite = TRUE),
    .dw_grouping_remote_blob = function(ref) NULL)
  # Another commit: nothing to check the file against, so nothing is frozen.
  other <- grouping_ref("6")
  err <- expect_error(dw_groupings(ref = other, verbose = FALSE),
                      paste("could not be checked against commit", other), fixed = TRUE)
  expect_envelope(err, "dw_groupings")
  expect_match(conditionMessage(err), "gh auth login", fixed = TRUE)
  expect_match(conditionMessage(err), "GH_TOKEN", fixed = TRUE)
  path <- region_release_path(file.path(d, "_frozen"), other)
  expect_false(file.exists(path))
  expect_false(file.exists(paste0(path, ".provenance.json")))
  # A recorded release: checked against its SHA-256 and frozen, with no git_blob.
  expect_identical(dw_groupings(ref = recorded, verbose = FALSE)$GROUP, "A")
  path <- region_release_path(file.path(d, "_frozen"), recorded)
  expect_true(file.exists(path))
  expect_null(jsonlite::fromJSON(paste0(path, ".provenance.json"))$git_blob)
  # ... and refused when its bytes are not the recorded ones.
  releases[[recorded]]$sha256 <- strrep("0", 64)
  local_mocked_bindings(.DW_GROUPING_RELEASES = releases)
  err <- expect_error(dw_groupings(ref = recorded, overwrite = TRUE, verbose = FALSE),
                      "The fetched file is not the release of 2026-01-01", fixed = TRUE)
  expect_envelope(err, "dw_groupings")
})

test_that("a download counts only when it starts with the release's header", {
  d <- withr::local_tempdir()
  page <- file.path(d, "page.html"); writeLines(c("<html>", "sign in"), page)
  empty <- file.path(d, "empty.csv"); file.create(empty)
  good <- file.path(d, "good.csv")
  utils::write.csv(region_release_frame(rm_map(REF_AREA = "KEN", GROUP = "A")), good, row.names = FALSE)
  bare <- file.path(d, "bare.csv"); writeLines(paste(.DW_GROUPING_COLUMNS, collapse = ","), bare)
  short <- file.path(d, "short.csv"); writeLines("is_latest,unicef_root_code", short)
  expect_false(.dw_grouping_layout_ok(page))
  expect_false(.dw_grouping_layout_ok(empty))
  expect_false(.dw_grouping_layout_ok(short))
  expect_false(.dw_grouping_layout_ok(file.path(d, "missing.csv")))
  expect_true(.dw_grouping_layout_ok(good))
  expect_true(.dw_grouping_layout_ok(bare))
})
