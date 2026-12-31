# A producer's saves in a project that sets `places` (v0.23.0): what the parity
# case places_save leaves out. A project without the block, a reviewer, a
# workbook saved again with other bytes, .rda files, and an earlier copy on
# Teams that must outlive a failed one.

.places_clone <- function(places = TRUE, mode = "producer", .frame = parent.frame()) {
  skip_if_not(nzchar(Sys.which("git")), "git not on PATH")
  d <- gsub("\\", "/", local_tempdir(.frame = .frame), fixed = TRUE)
  for (x in c("a/01/wrk", "box", "teams/raw", "teams/wrk", "z")) dir.create(file.path(d, x), recursive = TRUE)
  system2("git", c("-C", shQuote(file.path(d, "a")), "init", "-q"))
  writeLines(c("schema: cso_project/1", if (places) c("places:", "  default: repo", "  repo_raw: 01/raw", "  repo_wrk: 01/wrk")),
             file.path(d, "a/cso_project.yml"))
  writeLines(c("01/**", "!01/**/", "!01/**/*.provenance.json", ".dw_base/"), file.path(d, "a/.gitignore"))
  local_state(rootFolder = file.path(d, "a"), dw_mode = mode,
              teamsFolder = file.path(d, "teams"), teamsFolderCanonical = file.path(d, "teams"),
              teamsRawData = file.path(d, "teams/raw"), teamsRawDataCanonical = file.path(d, "teams/raw"),
              teamsWrkData = file.path(d, if (mode == "producer") "teams/wrk" else "box"), teamsWrkDataCanonical = file.path(d, "teams/wrk"),
              dwZDrive = file.path(d, "z"), dw_z_available = TRUE, .frame = .frame)
  d
}
.places_row <- function(v) data.frame(id = 1, v = v)
.places_again <- function(...) dw_save(..., overwrite = TRUE, force = TRUE, verbose = FALSE)

test_that("a project without `places` saves as before: no base file, no block in the record", {
  d <- .places_clone(places = FALSE)
  f <- file.path(d, "teams/wrk/t.csv")
  .places_again(.places_row(1), f)
  expect_null(jsonlite::read_json(paste0(f, ".provenance.json"))$places)
  expect_false(dir.exists(file.path(d, "a/.dw_base")))
  expect_false(file.exists(file.path(d, "a/01/wrk/t.csv")))
  expect_error(dw_save(.places_row(1), file.path(d, "teams/wrk/u.csv"), original = "teams", verbose = FALSE), "original")
  expect_false(file.exists(file.path(d, "teams/wrk/u.csv")))
})

test_that("a reviewer's save goes to the sandbox, as without `places`", {
  d <- .places_clone(mode = "reviewer")
  dw_save(.places_row(1), file.path(d, "box/t.csv"), review = FALSE, verbose = FALSE)
  expect_true(file.exists(file.path(d, "box/t.csv")))
  expect_length(list.files(file.path(d, c("a/01", "teams", "z")), recursive = TRUE), 0)
  expect_false(dir.exists(file.path(d, "a/.dw_base")))
})

test_that("a workbook with the same content and other bytes is not a colleague's change", {
  skip_if_not_installed("writexl")
  d <- .places_clone()
  f <- file.path(d, "teams/wrk/t.xlsx")
  # As a save here left it, then as SharePoint packs it again.
  book <- function(n) test_path("fixtures", "workbook", paste0(n, ".xlsx"))
  file.copy(book("as_saved"), file.path(d, "a/01/wrk/t.xlsx"))
  .dw_base_set(file.path(d, "a"), "wrk/t.xlsx", .dw_base_key(book("as_saved")))
  file.copy(book("repackaged"), f)
  expect_no_error(.places_again(.places_row(2), f))
  file.copy(book("one_cell"), f, overwrite = TRUE)
  expect_error(.places_again(.places_row(3), f), "has changed since")
})

test_that("an .rda file gets a record too, in the three places", {
  d <- .places_clone()
  .places_again(.places_row(1), file.path(d, "a/01/wrk/t.rda"))
  for (p in c("a/01/wrk", "teams/wrk", "z/wrk")) {
    expect_true(file.exists(file.path(d, p, "t.rda")))
    expect_identical(jsonlite::read_json(file.path(d, p, "t.rda.provenance.json"))$path, "wrk/t.rda")
  }
})

test_that("a failed copy leaves the earlier file on Teams with its own record", {
  d <- .places_clone()
  f <- file.path(d, "teams/wrk/t.csv"); rec <- paste0(f, ".provenance.json")
  .places_again(.places_row(1), f)
  was <- readBin(rec, "raw", 1e5)
  dir.create(paste0(f, ".tmp"))
  expect_error(.places_again(.places_row(2), f), "copy on Teams could not be made")
  expect_identical(readLines(f)[2], "1,1")
  expect_identical(readBin(rec, "raw", 1e5), was)
  expect_identical(readLines(file.path(d, "a/01/wrk/t.csv"))[2], "1,2")
  # With no copy made, no record is written into the working folder.
  expect_false(file.exists(".provenance.json"))
  unlink(paste0(f, ".tmp"), recursive = TRUE)
  # The local file is the newer one, so saving again needs no takeover.
  expect_no_error(.places_again(.places_row(2), f))
  expect_identical(readLines(f)[2], "1,2")
})
