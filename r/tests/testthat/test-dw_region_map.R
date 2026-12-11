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
  # "NA" is a code, not a missing value, and "072" keeps its zero: both in
  # columns the map returns, and in columns it only reads past.
  raw <- region_release_frame(rm_map(REF_AREA = c("NAM", "BWA", "KEN"), REGION = c("NA", "072", "NA"),
                                     REGION_NAME = c("NA", "007", "NA"), GROUPING = "NA"))
  raw$country_iso2 <- c("NA", "BW", "KE")
  raw$country_m49 <- c("516", "072", "404")
  local_region_release(raw = raw)
  out <- dw_region_map(verbose = FALSE)
  expect_identical(paste(out$GROUPING, out$REGION, out$REGION_NAME, out$REF_AREA),
                   c("NA 072 007 BWA", "NA NA NA KEN", "NA NA NA NAM"))
  expect_identical(unname(vapply(out, class, character(1))),
                   c("character", "character", "character", "character", "logical"))
})

test_that("the map is sorted byte by byte, whatever the session's locale", {
  # In byte order every capital letter comes before every small one; a
  # locale's order would put "a_low" first.
  local_region_release(rm_map(REF_AREA = c("KEN", "KEN", "KEN"), REGION = c("a_low", "B_UP", "_under"),
                              GROUPING = c("g", "G", "G")))
  out <- dw_region_map(verbose = FALSE)
  expect_identical(paste(out$GROUPING, out$REGION), c("G B_UP", "G _under", "g a_low"))
})

test_that("a region has one name, the words its names share at the start", {
  local_region_release(rm_map(
    REF_AREA    = c("AGO", "NPL", "HTI", "KEN", "FRA", "BRA", "PER"),
    REGION      = c("R_LDC", "R_LDC", "R_LDC", "R_ONE", "R_ONE", "R_NONE", "R_NONE"),
    REGION_NAME = c("LDC Africa", "LDC Asia", "LDC Americas", "Only name", "Only name", "North", "South")
  ))
  out <- dw_region_map(verbose = FALSE)
  names_of <- function(region) unique(out$REGION_NAME[out$REGION == region])
  expect_identical(names_of("R_LDC"), "LDC")
  expect_identical(names_of("R_ONE"), "Only name")
  expect_identical(names_of("R_NONE"), "")
  expect_identical(nrow(unique(out[, c("REGION", "REGION_NAME")])), 3L)
})

test_that("a region code in two groupings keeps its members in each", {
  local_region_release(rm_map(
    REF_AREA = c("KEN", "UGA", "KEN", "TZA"),
    REGION   = "SHARED",
    GROUPING = c("G_A", "G_A", "G_B", "G_B")
  ))
  out <- dw_region_map(verbose = FALSE)
  expect_identical(paste(out$GROUPING, out$REF_AREA), c("G_A KEN", "G_A UGA", "G_B KEN", "G_B TZA"))
  expect_identical(dw_region_map("G_B", verbose = FALSE)$REF_AREA, c("KEN", "TZA"))
})

test_that("a file with no current membership is refused with the envelope", {
  header_only <- region_release_frame(rm_map(REF_AREA = "KEN", REGION = "A"))[0, ]
  local_region_release(raw = header_only)
  for (derive in c(TRUE, FALSE)) {
    err <- expect_error(dw_region_map(derive = derive, verbose = FALSE),
                        "has no current membership", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
    expect_match(conditionMessage(err), "Rows: 0.", fixed = TRUE)
  }
  # Current rows are marked "True"; another spelling is not guessed at.
  local_region_release(rm_map(REF_AREA = c("KEN", "UGA"), REGION = "A", is_latest = c("T", "1")))
  err <- expect_error(dw_region_map(verbose = FALSE), "has no current membership", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), "Rows: 2. Rows with is_latest = True: 0.", fixed = TRUE)
  # Case and blanks around the mark do not matter.
  local_region_release(rm_map(REF_AREA = c("KEN", "UGA"), REGION = "A", is_latest = c("TRUE", " true ")))
  expect_identical(dw_region_map(verbose = FALSE)$REF_AREA, c("KEN", "UGA"))
})

test_that("derive and refresh must be TRUE or FALSE", {
  local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"))
  for (bad in list(1, "yes", NA, NULL, c(TRUE, FALSE))) {
    err <- expect_error(dw_region_map(derive = bad, verbose = FALSE), "`derive` must be TRUE or FALSE", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
    err <- expect_error(dw_region_map(refresh = bad, verbose = FALSE), "`refresh` must be TRUE or FALSE", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
  }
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

test_that("the Sahrawi rule applies in the African Union grouping only, and to a respelled name", {
  local_region_release(rm_map(
    REF_AREA = c("DZA", "", "MAR", ""),
    COUNTRY  = c("Algeria", "Sahrawi Arab Democratic Republic", "Morocco", "Sahrawi Republic"),
    REGION   = c("AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "OTHER_NORTH", "OTHER_NORTH"),
    GROUPING = c("AU_AFRICA", "AU_AFRICA", "G_OTHER", "G_OTHER")
  ))
  out <- dw_region_map(verbose = FALSE)
  expect_identical(rm_pairs(out, "AU_NORTHERN_AFRICA"), c("DZA", "ESH"))
  expect_identical(rm_pairs(out, "OTHER_NORTH"), "MAR")
})

test_that("AU_AFRICA is derived while the release gives that code no member with an ISO3 code", {
  local_region_release(rm_map(
    REF_AREA = c("DZA", "KEN", ""),
    COUNTRY  = c("Algeria", "Kenya", "African Union"),
    REGION   = c("AU_NORTHERN_AFRICA", "AU_EASTERN_AFRICA", "AU_AFRICA"),
    GROUPING = "AU_AFRICA"
  ))
  out <- dw_region_map(verbose = FALSE)
  expect_identical(rm_pairs(out, "AU_AFRICA"), c("DZA", "KEN"))
  expect_true(all(out$derived[out$REGION == "AU_AFRICA"]))
})

test_that("the Oceania rule follows Oceania's grouping and makes no empty region", {
  moved <- rm_gaps()
  moved$GROUPING[moved$GROUPING == "UNSDG_REGION_GLOBAL"] <- "G_MOVED"
  local_region_release(moved)
  out <- dw_region_map(verbose = FALSE)
  expect_identical(unique(out$GROUPING[out$REGION == "UNSDG_OCEANIAexAUSNZL"]), "G_MOVED")
  expect_identical(dw_region_map("G_MOVED", verbose = FALSE)$REF_AREA[
    dw_region_map("G_MOVED", verbose = FALSE)$REGION == "UNSDG_OCEANIAexAUSNZL"], "FJI")
  # Oceania with Australia and New Zealand alone: nothing is left to derive.
  only <- rm_gaps()
  only <- only[!(only$REF_AREA == "FJI"), ]
  local_region_release(only)
  out <- dw_region_map(verbose = FALSE)
  expect_false("UNSDG_OCEANIAexAUSNZL" %in% out$REGION)
  expect_identical(rm_pairs(out, "UNSDG_OCEANIA"), c("AUS", "NZL"))
})

test_that("ref is a full commit hash, and the session option names the release to read", {
  d <- withr::local_tempdir()
  local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"), root = d, ref = region_ref("a"))
  local_region_release(rm_map(REF_AREA = "KEN", REGION = "B"), root = d, ref = region_ref("b"))
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "B")            # the option, set last
  expect_identical(dw_region_map(ref = region_ref("a"), verbose = FALSE)$REGION, "A")
  expect_identical(dw_region_map(ref = region_ref("A"), verbose = FALSE)$REGION, "A")   # read in lower case
  # A branch, a tag, a short hash, a path and a hash with a dot are refused:
  # each could move, or name another folder for the same commit.
  for (bad in list("", "a/b", "a b", c("x", "y"), NA_character_, 7, "main", "v1.0", "efc7276", ".", "..",
                   paste0(region_ref("a"), "."), paste0(region_ref("a"), "\n"), strrep("g", 40))) {
    err <- expect_error(dw_region_map(ref = bad, verbose = FALSE), "`ref` must be the full commit hash", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
  }
  withr::local_options(list(dw.region_ref = "main"))
  expect_error(dw_region_map(verbose = FALSE), "`ref` must be the full commit hash", fixed = TRUE)
})

test_that("the default release is refused when its bytes are not the release's, in either mode", {
  d <- withr::local_tempdir()
  ref <- .DW_REGION_REF
  path <- local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"), root = d, ref = ref)
  withr::local_options(list(dw.region_ref = NULL))
  for (mode in c("producer", "reviewer")) {
    local_state(dw_mode = mode, dw_frozen_root = file.path(d, "_frozen"))
    err <- expect_error(dw_region_map(verbose = FALSE), "is not the release of 2026-11-07", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
    expect_match(conditionMessage(err), .DW_REGION_RELEASES[[ref]]$sha256, fixed = TRUE)
    expect_match(conditionMessage(err), digest::digest(file = path, algo = "sha256"), fixed = TRUE)
    # The same commit in capitals is the same release, with the same check.
    expect_error(dw_region_map(ref = toupper(ref), verbose = FALSE), "is not the release of 2026-11-07", fixed = TRUE)
  }
})

test_that("another release is read only against a provenance record that vouches for it", {
  path <- local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"), sidecar = FALSE)
  sidecar <- paste0(path, ".provenance.json")
  no_record <- function() {
    err <- expect_error(dw_region_map(verbose = FALSE), "has no provenance record to check it against", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
  }
  no_record()                                                      # no sidecar
  writeLines("not json {", sidecar); no_record()                   # a sidecar that is not JSON
  jsonlite::write_json(list(url = "x"), sidecar, auto_unbox = TRUE); no_record()      # no sha256
  jsonlite::write_json(list(sha256 = 12345), sidecar, auto_unbox = TRUE); no_record() # not a hash
  jsonlite::write_json(list(sha256 = ""), sidecar, auto_unbox = TRUE); no_record()
  jsonlite::write_json(list(sha256 = toupper(digest::digest(file = path, algo = "sha256"))), sidecar, auto_unbox = TRUE)
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "A")
  jsonlite::write_json(list(sha256 = strrep("0", 64)), sidecar, auto_unbox = TRUE)
  for (mode in c("producer", "reviewer")) {
    local_state(dw_mode = mode)
    err <- expect_error(dw_region_map(verbose = FALSE), "does not match its provenance record", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
  }
})

test_that("reviewer mode reads a frozen release and never fetches a missing one", {
  d <- withr::local_tempdir()
  local_region_release(rm_map(REF_AREA = "KEN", REGION = "A"), root = d)
  local_state(dw_mode = "reviewer", dw_frozen_root = file.path(d, "_frozen"))
  local_mocked_bindings(.dw_region_download = function(...) stop("the network was used"))
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "A")
  expect_identical(dw_region_map(refresh = TRUE, verbose = FALSE)$REGION, "A")   # refresh is ignored
  err <- expect_error(dw_region_map(ref = region_ref("0"), verbose = FALSE),
                      "Reviewer mode forbids fetching from the network", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), paste0(region_ref("0"), "/country_region.csv"), fixed = TRUE)
})

test_that("producer mode fetches a missing release once, freezes it and writes its provenance", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.region_ref = region_ref("f")))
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
  path <- region_release_path(file.path(d, "_frozen"), region_ref("f"))
  expect_true(file.exists(path))
  prov <- jsonlite::fromJSON(paste0(path, ".provenance.json"))
  expect_identical(prov$url, paste0("https://raw.githubusercontent.com/unicef-drp/",
                                    "Country-and-Region-Metadata-API-DB/", region_ref("f"), "/country_region.csv"))
  expect_identical(prov$sha256, digest::digest(file = path, algo = "sha256"))
  # A second call reads the frozen file; refresh = TRUE fetches again.
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "FETCH1")
  expect_identical(calls, 1L)
  expect_identical(dw_region_map(refresh = TRUE, verbose = FALSE)$REGION, "FETCH2")
  expect_identical(calls, 2L)
  # The refresh rewrote the record, so the new file reads against it.
  expect_identical(jsonlite::fromJSON(paste0(path, ".provenance.json"))$sha256,
                   digest::digest(file = path, algo = "sha256"))
  expect_identical(dw_region_map(verbose = FALSE)$REGION, "FETCH2")
  expect_identical(calls, 2L)
})

test_that("a fetch that fails says how to get access, and leaves nothing frozen", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.region_ref = region_ref("e")))
  local_mocked_bindings(.dw_region_download = function(ref, dest) FALSE)
  err <- expect_error(dw_region_map(verbose = FALSE), "Could not fetch the region release", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), "gh auth login", fixed = TRUE)
  expect_match(conditionMessage(err), "GH_TOKEN", fixed = TRUE)
  expect_false(file.exists(region_release_path(file.path(d, "_frozen"), region_ref("e"))))
})

test_that("a fetched file that is not the release file is not frozen, for any release", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  local_mocked_bindings(.dw_region_download = function(ref, dest) {
    writeLines("<html>blocked by a proxy</html>", dest)
    TRUE
  })
  for (ref in c(region_ref("d"), .DW_REGION_REF)) {
    err <- expect_error(dw_region_map(ref = ref, verbose = FALSE), "Could not fetch the region release", fixed = TRUE)
    expect_envelope(err, "dw_region_map")
    path <- region_release_path(file.path(d, "_frozen"), ref)
    expect_false(file.exists(path))
    expect_false(file.exists(paste0(path, ".provenance.json")))
  }
})

test_that("a fetched default release with the wrong bytes is refused and not frozen", {
  d <- withr::local_tempdir()
  local_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
  withr::local_options(list(dw.region_ref = NULL))
  local_mocked_bindings(.dw_region_download = function(ref, dest) {
    con <- file(dest, open = "wb")
    utils::write.csv(region_release_frame(rm_map(REF_AREA = "KEN", REGION = "A")), con, row.names = FALSE)
    close(con)
    TRUE
  })
  err <- expect_error(dw_region_map(verbose = FALSE), "The fetched file is not the release of 2026-11-07", fixed = TRUE)
  expect_envelope(err, "dw_region_map")
  expect_match(conditionMessage(err), "was not frozen", fixed = TRUE)
  expect_false(grepl("Rtmp", conditionMessage(err), fixed = TRUE))       # no path of a deleted temporary file
  path <- region_release_path(file.path(d, "_frozen"), .DW_REGION_REF)
  expect_false(file.exists(path))
  expect_false(file.exists(paste0(path, ".provenance.json")))
})

test_that("a download counts only when it starts with the release's header", {
  d <- withr::local_tempdir()
  page <- file.path(d, "page.html"); writeLines(c("<html>", "sign in"), page)
  empty <- file.path(d, "empty.csv"); file.create(empty)
  good <- file.path(d, "good.csv")
  utils::write.csv(region_release_frame(rm_map(REF_AREA = "KEN", REGION = "A")), good, row.names = FALSE)
  bare <- file.path(d, "bare.csv"); writeLines(paste(.DW_REGION_COLUMNS, collapse = ","), bare)
  short <- file.path(d, "short.csv"); writeLines("is_latest,unicef_root_code", short)
  expect_false(.dw_region_layout_ok(page))
  expect_false(.dw_region_layout_ok(empty))
  expect_false(.dw_region_layout_ok(short))
  expect_false(.dw_region_layout_ok(file.path(d, "missing.csv")))
  expect_true(.dw_region_layout_ok(good))
  expect_true(.dw_region_layout_ok(bare))
})
