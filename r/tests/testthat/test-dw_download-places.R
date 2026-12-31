# dw_download_raw(), dw_unzip() and dw_use() on a web address in a project that
# sets `places` (v0.23.0), and a workbook that SharePoint changed.

.site <- function(d, name, from, folder = "download") {
  dir.create(file.path(d, "site"), showWarnings = FALSE)
  file.copy(test_path("fixtures", folder, from), file.path(d, "site", name), overwrite = TRUE)
  assign("dw_url_allowlist", "^file://", envir = globalenv())
  paste0("file:///", sub("^/", "", file.path(d, "site", name)))
}
.hush <- function(x) suppressWarnings(suppressMessages(x))
.codes <- function() sort(unique(dw_warnings(clear = TRUE)$code))
.three <- function(d, name) file.path(d, c("a/01/raw", "teams/raw", "z/raw"), name)
.book <- function(n) test_path("fixtures", "workbook", paste0(n, ".xlsx"))

test_that("a download is kept in the repository, on Teams and on Z:, with one record", {
  d <- .fetch_clone(); local_state(dw_url_allowlist = "^file://")
  url <- .site(d, "b.xlsx", "as_saved.xlsx", "workbook")
  expect_identical(.hush(dw_download_raw(url, "src/b.xlsx"))$status, "new")
  f <- .three(d, "src/b.xlsx")
  expect_length(unique(vapply(f, .dw_sha256_file, "")), 1)
  recs <- lapply(paste0(f, ".provenance.json"), jsonlite::read_json)
  expect_identical(recs[[1]], recs[[2]]); expect_identical(recs[[1]], recs[[3]])
  expect_identical(recs[[1]]$path, "raw/src/b.xlsx")
  expect_identical(recs[[1]]$places, list(repo = "original", teams = "copy", z = "copy"))
  expect_false(any(readBin(paste0(f[1], ".provenance.json"), "raw", 1e5) == as.raw(13)))
  # What SharePoint does to it is no change; another cell is.
  file.copy(.book("repackaged"), f[2], overwrite = TRUE)
  expect_identical(.hush(dw_download_raw(url, "src/b.xlsx"))$status, "same")
  .codes()
  expect_no_warning(suppressMessages(dw_use(f[2], verbose = FALSE)))
  file.copy(.book("one_cell"), f[2], overwrite = TRUE)
  expect_error(.hush(dw_download_raw(url, "src/b.xlsx")), "FILE_DIFFERS")
  expect_identical(.hush(dw_download_raw(url, "src/b.xlsx", overwrite = TRUE))$status, "replaced")
  expect_length(list.files(file.path(dirname(f[2]), "_superseded"), "xlsx$"), 1)
})

test_that("another clone's download of the same file is not new, and keeps who saved it", {
  d <- .fetch_clone(); local_state(dw_url_allowlist = "^file://")
  url <- .site(d, "b.xlsx", "as_saved.xlsx", "workbook")
  withr::with_envvar(c(CSO_USER_ID = "ana"), .hush(dw_download_raw(url, "src/b.xlsx")))
  unlink(file.path(d, c("a/01/raw/src", "a/.dw_base")), recursive = TRUE)
  withr::with_envvar(c(CSO_USER_ID = "ben"), expect_identical(.hush(dw_download_raw(url, "src/b.xlsx"))$status, "same"))
  rec <- jsonlite::read_json(paste0(.three(d, "src/b.xlsx")[1], ".provenance.json"))
  expect_identical(rec$user, "ana")
  expect_identical(vapply(rec$metadata$downloads, function(x) x$user, ""), c("ana", "ben"))
})

test_that("a download whose copy on Teams fails stops, and keeps the original and a record that says so", {
  d <- .fetch_clone(); local_state(dw_url_allowlist = "^file://")
  url <- .site(d, "b.xlsx", "as_saved.xlsx", "workbook")
  dir.create(.three(d, "src/b.xlsx.part")[2], recursive = TRUE)
  expect_error(.hush(dw_download_raw(url, "src/b.xlsx")), "SAVE_COPY_FAILED")
  f <- .three(d, "src/b.xlsx")
  expect_identical(file.exists(f), c(TRUE, FALSE, TRUE))
  expect_identical(jsonlite::read_json(paste0(f[1], ".provenance.json"))$places, list(repo = "original", teams = "failed", z = "copy"))
})

test_that("with the home on Teams the repository has the record only", {
  d <- .fetch_clone(); local_state(dw_url_allowlist = "^file://")
  cat("  raw/src: teams\n", file = file.path(d, "a/cso_project.yml"), append = TRUE)
  url <- .site(d, "b.xlsx", "as_saved.xlsx", "workbook")
  .hush(dw_download_raw(url, "src/b.xlsx"))
  f <- .three(d, "src/b.xlsx")
  expect_identical(file.exists(f), c(FALSE, TRUE, TRUE))
  expect_true(all(file.exists(paste0(f, ".provenance.json"))))
  expect_identical(jsonlite::read_json(paste0(f[1], ".provenance.json"))$places, list(repo = "manifest only", teams = "original", z = "copy"))
})

test_that("the files of a zip are kept in the three places, and the zip is brought here first", {
  d <- .fetch_clone()
  dir.create(file.path(d, "teams/raw/src"))
  zip <- file.path(d, "teams/raw/src/e.zip")
  file.copy(test_path("fixtures/download/zip64.zip"), zip)
  r <- .hush(dw_unzip("src/e.zip"))
  expect_true(all(r$status == "new"))
  expect_true(all(grepl("/a/01/raw/src/e/", r$path, fixed = TRUE)))
  expect_true(file.exists(file.path(d, "a/01/raw/src/e.zip")))
  for (f in r$file) {
    expect_true(all(file.exists(.three(d, f))))
    rec <- lapply(paste0(.three(d, f), ".provenance.json"), jsonlite::read_json)
    expect_identical(rec[[1]], rec[[2]]); expect_identical(rec[[1]], rec[[3]])
    expect_identical(rec[[1]]$places, list(repo = "original", teams = "copy", z = "copy"))
  }
  .codes()
  before <- readLines(paste0(r$path[1], ".provenance.json"))
  expect_true(all(.hush(dw_unzip("src/e.zip"))$status == "same"))
  expect_identical(readLines(paste0(r$path[1], ".provenance.json")), before)
  # Read by its name on Teams, without a question.
  .hush(dw_use(.three(d, r$file[1])[2], verbose = FALSE))
  expect_length(.codes(), 0)
})

test_that("a web address frozen inside the raw data follows `places`; one frozen elsewhere does not", {
  d <- .fetch_clone()
  local_state(dw_url_allowlist = "^https://example.org/", dw_frozen_root = file.path(d, "teams/raw/web"))
  n <- 0
  local_mocked_bindings(download.file = function(url, destfile, ...) { n <<- n + 1; writeLines(c("id,v", "1,4"), destfile); 0L }, .package = "utils")
  url <- "https://example.org/x.csv"
  expect_equal(.hush(dw_use(url, verbose = FALSE))$v, 4)
  f <- .three(d, "web/example.org/x.csv")
  expect_true(all(file.exists(f)))
  expect_identical(jsonlite::read_json(paste0(f[1], ".provenance.json"))$places, list(repo = "original", teams = "copy", z = "copy"))
  unlink(f[2])
  expect_equal(.hush(dw_use(url, verbose = FALSE))$v, 4)
  expect_equal(n, 1)
  # The copy that Teams never got is made at the next read.
  unlink(file.path(d, "a/.dw_base"), recursive = TRUE)
  expect_equal(.hush(dw_use(url, verbose = FALSE))$v, 4)
  expect_true(file.exists(f[2]))
  # A reviewer has the record only: the deposit's copy is read.
  unlink(f[1])
  for (frozen in c("a/01/raw/web", "box/web")) {
    local_state(dw_mode = "reviewer", dw_apis_allowed = FALSE, teamsRawData = file.path(d, "box"), dw_frozen_root = file.path(d, frozen))
    expect_equal(.hush(dw_use(url, verbose = FALSE))$v, 4)
  }
  expect_equal(n, 1)
  local_state(dw_mode = "producer", dw_apis_allowed = TRUE, teamsRawData = file.path(d, "teams/raw"))
  local_state(dw_frozen_root = file.path(d, "a/_frozen"))
  .hush(dw_use(url, verbose = FALSE))
  expect_true(file.exists(file.path(d, "a/_frozen/example.org/x.csv")))
  expect_null(jsonlite::read_json(file.path(d, "a/_frozen/example.org/x.csv.provenance.json"))$places)
})

test_that("a .csv.gz without the package that reads it says which package to install", {
  f <- withr::local_tempfile(fileext = ".csv.gz")
  h <- gzfile(f, "w"); writeLines(c("id,v", "1,2"), h); close(h)
  local_mocked_bindings(.require = function(pkg) if (pkg == "R.utils") stop("Package 'R.utils' is required") else invisible(TRUE))
  expect_error(.read_csv(f, ","), "R.utils")
})
