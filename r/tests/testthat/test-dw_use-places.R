# A producer's reads in a project that sets `places` (v0.23.0): what the parity
# case places_use leaves out. A project without the block, a reviewer, the
# toolkit's own reads, a workbook packed again with other bytes, a name that
# ends in .csv.gz, and a copy that fails.

.use_clone <- function(places = TRUE, mode = "producer", .frame = parent.frame()) {
  skip_if_not(nzchar(Sys.which("git")), "git not on PATH")
  d <- gsub("\\", "/", local_tempdir(.frame = .frame), fixed = TRUE)
  for (x in c("a/01/wrk", "box", "teams/raw", "teams/wrk", "z/wrk")) dir.create(file.path(d, x), recursive = TRUE)
  system2("git", c("-C", shQuote(file.path(d, "a")), "init", "-q"))
  writeLines(c("schema: cso_project/1", if (places) c("places:", "  default: repo", "  repo_raw: 01/raw", "  repo_wrk: 01/wrk")),
             file.path(d, "a/cso_project.yml"))
  writeLines(c("01/**", "!01/**/", "!01/**/*.provenance.json", ".dw_base/"), file.path(d, "a/.gitignore"))
  local_state(rootFolder = file.path(d, "a"), dw_mode = mode,
              teamsFolder = file.path(d, "teams"), teamsFolderCanonical = file.path(d, "teams"),
              teamsRawData = file.path(d, "teams/raw"), teamsRawDataCanonical = file.path(d, "teams/raw"),
              teamsWrkData = file.path(d, if (mode == "producer") "teams/wrk" else "box"), teamsWrkDataCanonical = file.path(d, "teams/wrk"),
              dwZDrive = file.path(d, "z"), dw_z_available = FALSE, .frame = .frame)
  dw_warnings(clear = TRUE)
  do.call(on.exit, list(quote(dw_warnings(clear = TRUE)), add = TRUE), envir = .frame)
  d
}
.use_put <- function(f, v) writeLines(c("id,v", paste0("1,", v)), f)
.use_v <- function(...) suppressWarnings(suppressMessages(dw_use(..., verbose = FALSE)))$v
.use_codes <- function() sort(unique(dw_warnings(clear = TRUE)$code))

test_that("without `places`, or for a reviewer, a read brings nothing into the repository", {
  for (how in list(list(FALSE, "producer"), list(TRUE, "reviewer"))) local({
    d <- .use_clone(places = how[[1]], mode = how[[2]])
    .use_put(file.path(d, "teams/wrk/t.csv"), 1)
    expect_equal(.use_v(file.path(d, "teams/wrk/t.csv")), 1)
    expect_length(list.files(file.path(d, "a/01"), recursive = TRUE), 0)
    expect_false(dir.exists(file.path(d, "a/.dw_base")))
  })
})

test_that("the reference of a comparison is read where it is", {
  d <- .use_clone()
  ref <- file.path(d, "teams/wrk/t.csv")
  .use_put(ref, 1)
  suppressWarnings(suppressMessages(dw_compare(data.frame(id = 1, v = 1), ref, by = "id")))
  expect_length(list.files(file.path(d, "a/01"), recursive = TRUE), 0)
  expect_false(dir.exists(file.path(d, "a/.dw_base")))
})

test_that("a workbook that SharePoint packed again is the same file; one with another cell is not", {
  skip_if_not_installed("readxl")
  d <- .use_clone()
  book <- function(n) test_path("fixtures", "workbook", paste0(n, ".xlsx"))
  here <- file.path(d, "a/01/wrk/t.xlsx"); there <- file.path(d, "teams/wrk/t.xlsx")
  file.copy(book("as_saved"), here)
  .dw_base_set(file.path(d, "a"), "wrk/t.xlsx", .dw_base_key(here))
  file.copy(book("repackaged"), there)
  suppressMessages(dw_use(there, verbose = FALSE))
  expect_identical(.dw_sha256_file(here), .dw_sha256_file(book("as_saved")))
  expect_false("USE_COPY_UPDATED" %in% .use_codes())
  file.copy(book("one_cell"), there, overwrite = TRUE)
  suppressMessages(dw_use(there, verbose = FALSE))
  expect_identical(.dw_sha256_file(here), .dw_sha256_file(book("one_cell")))
  expect_true("USE_COPY_UPDATED" %in% .use_codes())
  expect_length(list.files(file.path(d, "a/01/wrk/_superseded"), "^t__.*[.]xlsx$"), 1)
})

test_that("a replaced .csv.gz keeps its whole ending", {
  d <- .use_clone()
  there <- file.path(d, "teams/wrk/t.csv.gz")
  zip <- function(v) { h <- gzfile(there, "w"); writeLines(c("id,v", paste0("1,", v)), h); close(h) }
  # data.table reads a .gz only with the package R.utils. The file is brought
  # here before it is read, so what is here is checked without that package.
  here <- function() readLines(file.path(d, "a/01/wrk/t.csv.gz"))[2]
  zip(1); try(.use_v(there), silent = TRUE); expect_identical(here(), "1,1")
  zip(2); try(.use_v(there), silent = TRUE); expect_identical(here(), "1,2")
  expect_length(list.files(file.path(d, "a/01/wrk/_superseded"), "^t__.*[.]csv[.]gz$"), 1)
})

test_that("a copy that fails, or a file that cannot be kept, leaves the local file and its record", {
  for (block in c("t.csv.tmp", "_superseded")) local({
    d <- .use_clone()
    here <- file.path(d, "a/01/wrk/t.csv"); there <- file.path(d, "teams/wrk/t.csv")
    .use_put(there, 1); .use_v(there)
    was <- c(.dw_sha256_file(here), .dw_sha256_file(paste0(here, ".provenance.json")))
    .use_put(there, 2)
    # A folder with the temporary name; a file where the folder should be.
    at <- file.path(d, "a/01/wrk", block)
    if (block == "_superseded") writeLines("x", at) else dir.create(at)
    expect_error(suppressWarnings(dw_use(there, verbose = FALSE)), "could not be brought")
    expect_true("COPY_DAMAGED" %in% .use_codes())
    expect_identical(c(.dw_sha256_file(here), .dw_sha256_file(paste0(here, ".provenance.json"))), was)
    unlink(at, recursive = TRUE)
    expect_equal(.use_v(there), 2)
  })
})
