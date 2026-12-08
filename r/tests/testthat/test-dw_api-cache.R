# dw_api_fetch's cache reads and refusals, dw_api_cached, dw_api_inventory.
#
# Mirrors python/tests/test_dw_api_cache.py and test_dw_api_inventory.py
# (QA revisit, apis-aggregation-vendoring gaps 1, 5, 6, 42, 43, 46). The
# fetcher is stubbed: nothing goes to the network.

# A reviewer session whose sandbox and canonical roots are different
# folders, with a cache only in the canonical one.
api_roots <- function(env = parent.frame(), mode = "reviewer") {
  sandbox <- withr::local_tempdir(.local_envir = env)
  canon   <- withr::local_tempdir(.local_envir = env)
  dir.create(file.path(canon, "_apis", "csv"), recursive = TRUE)
  writeLines(c("a,b", "1,x", "2,y"), file.path(canon, "_apis", "csv", "k.csv"))
  local_state(teamsRawData = sandbox, teamsRawDataCanonical = canon,
              dw_mode = mode, dw_apis_allowed = identical(mode, "producer"),
              .frame = env)
  list(sandbox = sandbox, canon = canon)
}

no_fetch <- function(...) stop("the fetcher was called")

test_that("dw_api_fetch reads the canonical cache when the sandbox has none, and fetches nothing", {
  r <- api_roots()
  local_mocked_bindings(.api_fetch_csv = no_fetch)
  out <- dw_api_fetch("csv", cache_key = "k", url = "x.csv", verbose = FALSE)
  expect_identical(as.data.frame(out)$a, c(1L, 2L))
  expect_false(dir.exists(file.path(r$sandbox, "_apis")))   # nothing written
})

test_that("dw_api_fetch reads the sandbox cache before the canonical one", {
  r <- api_roots(mode = "producer")
  dir.create(file.path(r$sandbox, "_apis", "csv"), recursive = TRUE)
  writeLines(c("a,b", "9,z"), file.path(r$sandbox, "_apis", "csv", "k.csv"))
  local_mocked_bindings(.api_fetch_csv = no_fetch)
  out <- dw_api_fetch("csv", cache_key = "k", url = "x.csv", verbose = FALSE)
  expect_identical(as.data.frame(out)$a, 9L)
})

test_that("dw_api_fetch refuses with the envelope when a root is not set", {
  local_state(teamsRawData = NA_character_, teamsRawDataCanonical = tempdir(),
              dw_apis_allowed = TRUE)
  err <- expect_error(dw_api_fetch("csv", cache_key = "k", url = "x.csv"),
                      "teamsRawData global is not set", fixed = TRUE)
  expect_envelope(err, "dw_api")
  local_state(teamsRawData = tempdir(), teamsRawDataCanonical = NA_character_)
  err <- expect_error(dw_api_fetch("csv", cache_key = "k", url = "x.csv"),
                      "teamsRawDataCanonical global is not set", fixed = TRUE)
  expect_envelope(err, "dw_api")
})

test_that("dw_api_cached reads the canonical cache in reviewer mode", {
  r <- api_roots()
  out <- dw_api_cached("csv", "k", verbose = FALSE)
  expect_identical(as.data.frame(out)$b, c("x", "y"))
})

test_that("dw_api_cached with the wrong ext refuses and names the path it looked at", {
  r <- api_roots()
  err <- expect_error(dw_api_cached("csv", "k", ext = "rds"), "No cache at", fixed = TRUE)
  expect_envelope(err, "dw_api_cached")
  expect_match(conditionMessage(err), "k.rds", fixed = TRUE)
  expect_match(conditionMessage(err), "`ext` mismatch", fixed = TRUE)
})

test_that("dw_api_cached refuses with the envelope when the canonical root is not set", {
  local_state(teamsRawDataCanonical = NA_character_)
  err <- expect_error(dw_api_cached("csv", "k"),
                      "teamsRawDataCanonical global is not set", fixed = TRUE)
  expect_envelope(err, "dw_api")
})

test_that("dw_api_fetch's provenance holds metadata=, refresh_flag, and the ext= it was given", {
  d <- withr::local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              teamsWrkDataCanonical = d, dw_mode = "producer",
              dw_apis_allowed = TRUE)
  local_mocked_bindings(.api_fetch_csv = function(...) data.frame(a = 1:2))
  dw_api_fetch("csv", cache_key = "k", url = "x.csv", ext = "tsv",
               metadata = list(note = "from the test"),
               verbose = FALSE)
  f <- file.path(d, "_apis", "csv", "k.tsv")
  expect_true(file.exists(f))
  expect_false(file.exists(file.path(d, "_apis", "csv", "k.csv")))
  meta <- jsonlite::read_json(paste0(f, ".provenance.json"))$metadata
  expect_identical(meta$note, "from the test")
  # The keys the toolkit sets (api, cache_key, ...) keep its values; a
  # caller's metadata= key that repeats one is dropped with a warning in both
  # languages (step 4, decision 4; test-dw_api-metadata.R).
  expect_identical(meta$api, "csv")
  expect_identical(meta$cache_key, "k")
  expect_false(isTRUE(meta$refresh_flag))
  expect_match(meta$fetched_at, "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}\\+0000$")
})

test_that("dw_api_fetch forwards takeover to dw_save", {
  d <- withr::local_tempdir()
  local_state(teamsRawData = d, teamsRawDataCanonical = d,
              dw_mode = "producer", dw_apis_allowed = TRUE)
  local_mocked_bindings(.api_fetch_csv = function(...) data.frame(a = 1L))
  seen <- list()
  local_mocked_bindings(dw_save = function(x, path, ..., takeover = FALSE) {
    seen[[length(seen) + 1]] <<- takeover
    invisible(path)
  })
  dw_api_fetch("csv", cache_key = "k1", url = "x.csv", takeover = TRUE, verbose = FALSE)
  dw_api_fetch("csv", cache_key = "k2", url = "x.csv", verbose = FALSE)
  expect_identical(seen, list(TRUE, FALSE))
})

# dw_api_inventory --------------------------------------------------------

inventory_fixture <- function(env = parent.frame()) {
  root <- withr::local_tempdir(.local_envir = env)
  dir.create(file.path(root, "_apis", "un"), recursive = TRUE)
  dir.create(file.path(root, "_apis", "wb"), recursive = TRUE)
  writeLines(c("a", "1"), file.path(root, "_apis", "un", "un.csv.v2.csv"))
  writeLines(c("a", "2"), file.path(root, "_apis", "un", "rates.pkl_2024.csv"))
  file.create(file.path(root, "_apis", "un", ".gitkeep"))
  writeLines(c("a", "3"), file.path(root, "_apis", "wb", "pop.csv"))
  writeLines('{"metadata": {"fetched_at": "2026-01-02T03:04:05+0000"}}',
             file.path(root, "_apis", "wb", "pop.csv.provenance.json"))
  writeLines(c("a", "4"), file.path(root, "_apis", "wb", "gdp.csv"))
  writeLines('{"written_at": "2026-02-03T04:05:06+0000"}',
             file.path(root, "_apis", "wb", "gdp.csv.provenance.json"))
  local_state(teamsRawDataCanonical = root, .frame = env)
  root
}

test_that("dw_api_inventory keys a cache by its name without the last extension", {
  inventory_fixture()
  inv <- dw_api_inventory(verbose = FALSE)
  got <- sort(paste(inv$api, inv$cache_key, inv$ext))
  expect_identical(got, sort(c("un rates.pkl_2024 csv", "un un.csv.v2 csv",
                               "wb gdp csv", "wb pop csv")))
  expect_identical(names(inv), c("api", "cache_key", "ext", "size_bytes",
                                 "mtime", "fetched_at"))
})

test_that("every key dw_api_inventory lists reads back with dw_api_cached", {
  inventory_fixture()
  inv <- dw_api_inventory(verbose = FALSE)
  for (i in seq_len(nrow(inv))) {
    out <- dw_api_cached(inv$api[i], inv$cache_key[i], ext = inv$ext[i], verbose = FALSE)
    expect_identical(nrow(out), 1L)
  }
})

test_that("dw_api_inventory skips sidecars and dotfiles, and reads fetched_at", {
  inventory_fixture()
  un <- dw_api_inventory("un", verbose = FALSE)
  expect_false(any(c(".gitkeep", "") %in% un$cache_key))
  expect_false(any(grepl("provenance", un$cache_key)))
  wb <- dw_api_inventory("wb", verbose = FALSE)
  wb <- wb[order(wb$cache_key), ]
  expect_identical(wb$cache_key, c("gdp", "pop"))
  # metadata.fetched_at, else the sidecar's written_at
  expect_identical(wb$fetched_at, c("2026-02-03T04:05:06+0000",
                                    "2026-01-02T03:04:05+0000"))
})

test_that("dw_api_inventory gives an empty frame for an unknown api or an unset root", {
  inventory_fixture()
  expect_identical(nrow(dw_api_inventory("nope", verbose = FALSE)), 0L)
  local_state(teamsRawDataCanonical = NA_character_)
  expect_identical(nrow(dw_api_inventory(verbose = FALSE)), 0L)
})
