# dw_use_fetch(), which reads a saved fetch and never calls the API, and the
# fetches of a project that sets `places` (v0.23.0).

.fetch_clone <- function(places = TRUE, mode = "producer", .frame = parent.frame()) {
  skip_if_not(nzchar(Sys.which("git")), "git not on PATH")
  d <- gsub("\\", "/", local_tempdir(.frame = .frame), fixed = TRUE)
  for (x in c("a/01/raw", "a/01/wrk", "box", "teams/raw", "teams/wrk", "z/raw")) dir.create(file.path(d, x), recursive = TRUE)
  system2("git", c("-C", shQuote(file.path(d, "a")), "init", "-q"))
  writeLines(c("schema: cso_project/1", if (places) c("places:", "  default: repo", "  repo_raw: 01/raw", "  repo_wrk: 01/wrk")),
             file.path(d, "a/cso_project.yml"))
  writeLines(c("01/**", "!01/**/", "!01/**/*.provenance.json", ".dw_base/"), file.path(d, "a/.gitignore"))
  local_state(rootFolder = file.path(d, "a"), dw_mode = mode, dw_apis_allowed = mode == "producer",
              teamsFolder = file.path(d, "teams"), teamsFolderCanonical = file.path(d, "teams"),
              teamsRawData = file.path(d, if (mode == "producer") "teams/raw" else "box"), teamsRawDataCanonical = file.path(d, "teams/raw"),
              teamsWrkData = file.path(d, "teams/wrk"), teamsWrkDataCanonical = file.path(d, "teams/wrk"),
              dwZDrive = file.path(d, "z"), dw_z_available = TRUE, .frame = .frame)
  dw_warnings(clear = TRUE)
  do.call(on.exit, list(quote(dw_warnings(clear = TRUE)), add = TRUE), envir = .frame)
  d
}
.hush <- function(x) suppressWarnings(suppressMessages(x))
.fetch_codes <- function() sort(unique(dw_warnings(clear = TRUE)$code))
.live <- function() stop("LIVE CALL")
.fetch_v <- function(v = NULL, ...) .hush(dw_api_fetch("mine", "a", fetch = if (is.null(v)) .live else function() data.frame(id = 1, v = v),
                                                       request = list(y = 1), verbose = FALSE, ...))$v
.saved_v <- function(...) .hush(dw_use_fetch("mine", "a", request = list(y = 1), verbose = FALSE, ...))$v

test_that("dw_use_fetch() reads what dw_api_fetch() saved, and stops when there is nothing", {
  for (mode in c("producer", "reviewer", "publisher")) local({
    d <- .fetch_clone(places = FALSE)
    assign("dw_mode", mode, envir = globalenv())
    expect_error(.saved_v(script = "01_fetch.R"), "run 01_fetch.R first")
    expect_identical(.fetch_codes(), "FILE_NOT_FOUND")
    expect_false(dir.exists(file.path(d, "teams/raw/_apis")))
    assign("dw_mode", "producer", envir = globalenv())
    .fetch_v(1); .fetch_codes()
    assign("dw_mode", mode, envir = globalenv())
    expect_equal(.saved_v(), 1)
    expect_error(.hush(dw_use_fetch("mine", "a", request = list(y = 2), verbose = FALSE)), "y: frozen 1, asked 2")
    expect_equal(.hush(dw_use_fetch("mine", "a", verbose = FALSE))$v, 1)
  })
  expect_error(dw_use_fetch("mine", "a", overwrite = TRUE), "is not an argument of dw_use_fetch")
  expect_error(dw_use_fetch("mine", "a", "01_fetch.R"), "script = ")
})

test_that("dw_use_fetch() reads text and JSON by their source, an earlier copy, and an old .rds without writing", {
  d <- .fetch_clone(places = FALSE)
  at <- file.path(d, "teams/raw/_apis")
  for (x in c("http", "json_get", "mine")) dir.create(file.path(at, x), recursive = TRUE)
  writeBin(charToRaw("a,b\n1,2\n"), file.path(at, "http/t.txt")); writeBin(charToRaw("{\"a\": [1, 2]}"), file.path(at, "json_get/j.json"))
  expect_identical(.hush(dw_use_fetch("http", "t", verbose = FALSE)), "a,b\n1,2\n")
  expect_identical(.hush(dw_use_fetch("json_get", "j", verbose = FALSE)), list(a = 1:2))
  saveRDS(data.frame(v = 7), file.path(at, "mine/old.rds"))
  expect_equal(.hush(dw_use_fetch("mine", "old", verbose = FALSE))$v, 7)
  expect_true("FETCH_OLD_FORMAT" %in% .fetch_codes())
  expect_identical(list.files(file.path(at, "mine")), "old.rds")
  .fetch_v(1); .fetch_v(2, overwrite = TRUE)
  inv <- dw_api_inventory("mine", history = TRUE, verbose = FALSE)
  first <- inv[inv$fetch_key == "a" & !inv$current, ]
  expect_equal(.saved_v(fetched_at = paste0(first$fetched_at, "__", substr(first$sha256, 1, 8))), 1)
  expect_equal(.hush(dw_use(first$path, verbose = FALSE))$v, 1)
})

test_that("with `places` a fetch is kept in the repository, on Teams and on Z:, and so is the copy it replaces", {
  d <- .fetch_clone()
  expect_equal(.fetch_v(1), 1)
  all <- file.path(d, c("a/01/raw", "teams/raw", "z/raw"), "_apis/mine")
  expect_true(all(file.exists(file.path(all, "a.csv"), file.path(all, "a.csv.provenance.json"))))
  rec <- jsonlite::read_json(file.path(all[1], "a.csv.provenance.json"))
  expect_identical(rec$path, "raw/_apis/mine/a.csv")
  expect_identical(rec$places, list(repo = "original", teams = "copy", z = "copy"))
  expect_equal(.fetch_v(2, overwrite = TRUE), 2)
  for (p in all) expect_length(list.files(file.path(p, "_superseded"), "[.]csv$"), 1)
})

test_that("with `places` a copy that Teams lacks is read here, and no fetch replaces a colleague's unread", {
  d <- .fetch_clone()
  .fetch_v(1); .fetch_codes()
  there <- file.path(d, "teams/raw/_apis/mine/a.csv")
  rec <- jsonlite::read_json(paste0(there, ".provenance.json"))
  unlink(file.path(d, "teams/raw/_apis"), recursive = TRUE)
  expect_equal(.fetch_v(), 1)
  expect_equal(.saved_v(), 1)
  expect_identical(.fetch_codes(), "USE_LOCAL_COPY")
  # A colleague fetches it again.
  dir.create(dirname(there), recursive = TRUE)
  writeLines(c("id,v", "1,9"), there)
  rec$sha256 <- .dw_sha256_file(there)
  jsonlite::write_json(rec, paste0(there, ".provenance.json"), auto_unbox = TRUE, null = "null")
  # It stops before the API is called.
  expect_error(.fetch_v(overwrite = TRUE), "FILE_DIFFERS")
  .fetch_codes()
  expect_equal(.saved_v(), 9)
  expect_true("USE_COPY_UPDATED" %in% .fetch_codes())
  expect_equal(.fetch_v(3, overwrite = TRUE), 3)
})

test_that("with `places` an old .rds is converted into the three places", {
  d <- .fetch_clone()
  dir.create(file.path(d, "teams/raw/_apis/mine"), recursive = TRUE)
  saveRDS(data.frame(id = 1, v = 5), file.path(d, "teams/raw/_apis/mine/a.rds"))
  expect_equal(.fetch_v(), 5)
  for (p in c("a/01/raw", "teams/raw", "z/raw")) expect_true(file.exists(file.path(d, p, "_apis/mine/a.csv")))
  expect_equal(.fetch_v(), 5)
})

test_that("the World Bank's `country` has a default in new records, and older ones stay as strict as they were", {
  d <- .fetch_clone(places = FALSE)
  local_mocked_bindings(.api_fetch_wb = function(...) data.frame(iso3c = "AAA", value = 1))
  .hush(dw_api_fetch("wb", "p", indicator = "X", verbose = FALSE))
  read <- function(...) .hush(dw_use_fetch("wb", "p", indicator = "X", ..., verbose = FALSE))
  expect_equal(read()$value, 1)
  expect_equal(read(country = "countries_only")$value, 1)
  expect_error(read(country = "BRA"), "country: frozen countries_only, asked BRA")
  side <- file.path(d, "teams/raw/_apis/wb/p.csv.provenance.json")
  rec <- jsonlite::read_json(side)
  rec$metadata$request$country <- NULL
  jsonlite::write_json(rec, side, auto_unbox = TRUE, null = "null")
  expect_equal(read()$value, 1)
  expect_error(read(country = "countries_only"), "country: frozen (not given), asked countries_only", fixed = TRUE)
})
