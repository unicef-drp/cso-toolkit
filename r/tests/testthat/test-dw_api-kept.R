# An overwrite keeps the frozen copy it replaces, and `fetched_at` reads it
# again (#601). Mirrors python/tests/test_dw_api_kept.py. The HTTP layer is a
# stand-in: nothing goes to the network.

T <- sprintf("2026-12-0%dT05:31:00Z", 1:6)

kept_roots <- function(env = parent.frame()) {
  r <- new.env()
  r$sandbox <- withr::local_tempdir(.local_envir = env)
  r$canon <- withr::local_tempdir(.local_envir = env)
  r$z <- withr::local_tempdir(.local_envir = env)
  r$calls <- 0L
  r$body <- "id,v\na,1\n"
  r$now <- T[[1]]
  local_state(teamsRawData = r$sandbox, teamsRawDataCanonical = r$canon, dw_mode = "producer",
              dw_apis_allowed = TRUE, .frame = env)
  local_mocked_bindings(
    .dw_http_call = function(method, url, ...) { r$calls <- r$calls + 1L; url },
    .dw_http_text = function(resp) r$body,
    .dw_now_iso = function() r$now,
    .env = env)
  withr::local_options(dw.verbose = FALSE, .local_envir = env)
  withr::local_envvar(CSO_USER_ID = "ana", .local_envir = env)
  dw_warnings(clear = TRUE)
  r
}
quiet <- function(expr) suppressWarnings(suppressMessages(expr))
# Fetch number i, which brings the value v.
fetch <- function(r, i, v, url = "https://x.org/a.csv") {
  r$now <- T[[i]]
  r$body <- sprintf("id,v\na,%s\n", v)
  quiet(dw_api_fetch("csv", "k", url = url, overwrite = i > 1L))
}
value <- function(...) as.numeric(quiet(dw_api_fetch("csv", "k", ...))$v)
kept <- function(root) list.files(file.path(root, "_apis", "csv", "_superseded"))
meta <- function(root) jsonlite::read_json(file.path(root, "_apis", "csv", "k.csv.provenance.json"))$metadata
bytes <- function(f) readBin(f, "raw", 1e4)

test_that("an overwrite keeps the copy and its record in every place", {
  r <- kept_roots()
  fetch(r, 1, 1)
  f <- file.path(r$canon, "_apis", "csv", "k.csv")
  old <- bytes(f)
  sha <- .dw_sha256_file(f)
  expect_length(kept(r$sandbox), 0L)
  expect_identical(as.numeric(fetch(r, 2, 2)$v), 2)
  name <- sprintf("k__20261201T053100Z__%s.csv", substr(sha, 1, 8))
  for (root in c(r$sandbox, r$canon)) {
    expect_setequal(kept(root), c(name, paste0(name, ".provenance.json")))
    expect_identical(bytes(file.path(root, "_apis", "csv", "_superseded", name)), old)
  }
  expect_identical(meta(r$canon)$previous_fetch,
                   list(sha256 = sha, user = "ana", fetched_at = T[[1]], kept_as = paste0("_superseded/", name)))
  w <- dw_warnings()
  expect_identical(w$code, c("FETCH_NEW", "FETCH_REPLACED"))
  expect_match(w$message[[2]], paste0(T[[1]], " by ana; the data differ"), fixed = TRUE)
  expect_match(w$fix[[2]], name, fixed = TRUE)
  expect_identical(w$fetched_at[[2]], T[[2]])
})

test_that("the copy in the Z: mirror is kept too", {
  r <- kept_roots()
  z <- file.path(r$z, "k.csv")
  local_mocked_bindings(.dw_remote_mirrors = function(p) list(teams = NA_character_, z = z))
  fetch(r, 1, 1)
  fetch(r, 2, 2)
  expect_match(readLines(z)[[2]], "2")
  f <- grep("[.]csv$", list.files(file.path(r$z, "_superseded"), full.names = TRUE), value = TRUE)
  expect_match(readLines(f)[[2]], "1")
})

test_that("an earlier copy is read by its time, in any mode, and never calls the API", {
  r <- kept_roots()
  for (i in 1:3) fetch(r, i, i)
  n <- r$calls
  expect_identical(value(fetched_at = T[[1]]), 1)
  expect_identical(value(fetched_at = "2026-12-02"), 2)
  expect_identical(value(fetched_at = as.Date("2026-12-02")), 2)
  expect_identical(value(fetched_at = as.POSIXct("2026-12-02 07:31:00", tz = "Etc/GMT-2")), 2)
  expect_identical(value(fetched_at = "20261203T053100Z"), 3)   # the current one
  local_state(dw_mode = "reviewer")
  unlink(file.path(r$sandbox, "_apis"), recursive = TRUE)
  expect_identical(value(fetched_at = T[[1]]), 1)
  expect_identical(r$calls, n)
  err <- tryCatch(value(fetched_at = "2025-01-01"), error = conditionMessage)
  expect_match(err, "no frozen copy fetched at 2025", fixed = TRUE)
  expect_match(err, "2026-12-01T05:31:00Z by ana\n", fixed = TRUE)
  expect_match(err, "2026-12-03T05:31:00Z by ana (current)", fixed = TRUE)
  expect_error(dw_api_fetch("csv", "other", fetched_at = T[[1]]), "no copy under this key")
})

test_that("a time that names two copies, or is none, stops", {
  r <- kept_roots()
  fetch(r, 1, 1)
  r$now <- "2026-12-01T09:00:00Z"
  r$body <- "id,v\na,2\n"
  quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv", overwrite = TRUE))
  expect_error(value(fetched_at = "2026-12-01"), "more than one frozen copy fetched at 2026-12-01")
  expect_identical(value(fetched_at = "2026-12-01T09"), 2)
  for (bad in list("yesterday", "2026-12", "2026-12-01T05:31:00+0200", 20261201, c("2026-12-01", "2026-12-02"))) {
    expect_error(value(fetched_at = bad), "is not a fetch time")
  }
  expect_error(value(fetched_at = T[[1]], overwrite = TRUE), "do not go together")
})

test_that("the same answer keeps the record only, and its time still reads", {
  r <- kept_roots()
  fetch(r, 1, 1); fetch(r, 2, 1); fetch(r, 3, 2)
  expect_length(kept(r$canon), 3L)
  expect_match(grep("[.]csv$", kept(r$canon), value = TRUE), "^k__20261202")
  expect_match(dw_warnings()$message[[2]], "the same, byte for byte")
  expect_identical(c(value(fetched_at = T[[1]]), value(fetched_at = T[[2]])), c(1, 1))
  inv <- dw_api_inventory(history = TRUE)
  expect_identical(inv$fetched_at, T[1:3])
  expect_identical(inv$size_bytes == 0, c(TRUE, FALSE, FALSE))
})

test_that("an earlier copy is checked against its own record", {
  r <- kept_roots()
  fetch(r, 1, 1)
  fetch(r, 2, 2, url = "https://x.org/b.csv")
  expect_identical(value(url = "https://x.org/a.csv", fetched_at = T[[1]]), 1)
  expect_error(value(url = "https://x.org/b.csv", fetched_at = T[[1]]), class = "FETCH_REQUEST_DIFFERS")
  for (root in c(r$sandbox, r$canon)) {
    writeLines(c("id,v", "a,9"), list.files(file.path(root, "_apis", "csv", "_superseded"), "[.]csv$", full.names = TRUE))
  }
  expect_error(value(fetched_at = T[[1]]), class = "FETCH_COPY_CHANGED")
})

test_that("nothing is replaced when the copy cannot be kept", {
  r <- kept_roots()
  fetch(r, 1, 1)
  local({
    local_mocked_bindings(.dw_copy_file = function(from, to) FALSE)
    expect_error(fetch(r, 2, 2), "could not be kept")
  })
  expect_identical(value(), 1)
  # A folder that cannot be made stops the call before the API is called.
  d <- file.path(r$canon, "_apis", "csv", "_superseded")
  unlink(d, recursive = TRUE)
  writeLines("a file", d)
  n <- r$calls
  expect_error(fetch(r, 2, 2), "could not be kept")
  expect_identical(r$calls, n)
  expect_identical(value(), 1)
})

test_that("a copy without a record is kept under the time of its file", {
  r <- kept_roots()
  d <- file.path(r$sandbox, "_apis", "csv")
  dir.create(d, recursive = TRUE)
  writeLines(c("id,v", "a,7"), file.path(d, "k.csv"))
  fetch(r, 2, 2)
  expect_length(kept(r$sandbox), 1L)
  prev <- meta(r$sandbox)$previous_fetch
  expect_null(prev$fetched_at)
  expect_null(prev$user)
  stamp <- strsplit(prev$kept_as, "__", fixed = TRUE)[[1]][[2]]
  dw_warnings(clear = TRUE)
  expect_identical(value(fetched_at = stamp), 7)
  expect_identical(dw_warnings()$code, c("FETCH_NO_RECORD", "FETCH_NOT_DEPOSITED"))
})

test_that("an old format stays where it is, and the new record names it", {
  r <- kept_roots()
  d <- file.path(r$sandbox, "_apis", "http")
  dir.create(d, recursive = TRUE)
  saveRDS("old text", file.path(d, "k.rds"))
  r$body <- "new text"
  expect_identical(quiet(dw_api_fetch("http", "k", url = "https://x.org/a.txt", overwrite = TRUE)), "new text")
  rec <- jsonlite::read_json(file.path(d, "k.txt.provenance.json"))
  expect_identical(rec$metadata$previous_fetch$kept_as, "k.rds")
  expect_identical(dw_warnings()$code, "FETCH_REPLACED")
  expect_true(file.exists(file.path(d, "k.rds")))
})

test_that("an overwrite with nothing to replace says the copy is new", {
  r <- kept_roots()
  quiet(dw_api_fetch("csv", "typo", url = "https://x.org/a.csv", overwrite = TRUE))
  expect_identical(dw_warnings()$code, "FETCH_NEW")
})

test_that("the inventory lists earlier copies only when asked", {
  r <- kept_roots()
  for (i in 1:3) fetch(r, i, i)
  said <- testthat::capture_messages(inv <- dw_api_inventory(verbose = TRUE))
  expect_named(inv, c("api", "fetch_key", "ext", "size_bytes", "mtime", "fetched_at", "age_days", "path"))
  expect_identical(inv$fetched_at, T[[3]])
  expect_match(paste(said, collapse = ""), "2 earlier copies.*history = TRUE")
  inv <- dw_api_inventory("csv", history = TRUE)
  expect_identical(inv$fetch_key, rep("k", 3))
  expect_identical(inv$fetched_at, T[1:3])
  expect_identical(inv$fetched_by, rep("ana", 3))
  expect_identical(inv$current, c(FALSE, FALSE, TRUE))
  expect_true(all(nchar(inv$sha256) == 64L))
})

# ---- what the independent review found ------------------------------------

# Write a copy and its record by hand.
freeze <- function(root, body, at, name = "k.csv", api = "csv", record = TRUE) {
  d <- file.path(root, "_apis", api)
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  f <- file.path(d, name)
  writeBin(charToRaw(body), f)
  if (record) {
    writeLines(jsonlite::toJSON(list(
      sha256 = .dw_sha256_file(f), user = "ana", written_with = "R",
      metadata = list(api = api, fetch_key = "k", fetched_at = at, request = list(url = "https://x.org/a.csv"))),
      auto_unbox = TRUE), paste0(f, ".provenance.json"))
  }
  f
}

test_that("a reviewer reads the deposit's copies when it has any", {
  r <- kept_roots()
  freeze(r$sandbox, "id,v\na,2\n", T[[2]])
  freeze(r$canon, "id,v\na,1\n", T[[1]])
  expect_identical(value(fetched_at = T[[2]]), 2)          # a producer reads both places
  local_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
  expect_identical(value(fetched_at = T[[1]]), 1)
  expect_error(value(fetched_at = T[[2]]), "no frozen copy fetched at")
})

test_that("two copies of the same second are told apart", {
  r <- kept_roots()
  fetch(r, 1, 1)
  for (v in 2:3) {
    r$body <- sprintf("id,v\na,%d\n", v)
    quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv", overwrite = TRUE))
  }
  e <- expect_error(value(fetched_at = T[[1]]), "more than one frozen copy")
  times <- regmatches(conditionMessage(e), gregexpr("2026-12-01T05:31:00Z__[0-9a-f]{8}", conditionMessage(e)))[[1]]
  expect_length(times, 3L)
  expect_setequal(vapply(times, function(t) value(fetched_at = t), 1), 1:3)
})

test_that("ext chooses between two copies of one time", {
  r <- kept_roots()
  freeze(r$canon, "id,v\na,1\n", T[[1]])
  freeze(r$canon, "id\tv\na\t2\n", T[[1]], name = "k.tsv")
  expect_identical(value(fetched_at = T[[1]], ext = "csv"), 1)
  expect_identical(value(fetched_at = T[[1]], ext = "tsv"), 2)
})

test_that("an earlier copy in another format reads", {
  pkgs <- c(parquet = "arrow", xlsx = "writexl", dta = "haven")
  for (ext in names(pkgs)) {
    skip_if_not_installed(pkgs[[ext]])
    r <- kept_roots()
    for (i in 1:2) {
      r$now <- T[[i]]
      r$body <- sprintf("id,v\na,%d\n", i)
      quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv", ext = ext, overwrite = i > 1L))
    }
    expect_identical(value(fetched_at = T[[1]]), 1, info = ext)
    expect_identical(value(fetched_at = T[[2]], ext = ext), 2, info = ext)
  }
})

test_that("a good copy is read when another one of that time is damaged", {
  r <- kept_roots()
  fetch(r, 1, 1)
  writeBin(charToRaw("id,v\na,99\n"), file.path(r$sandbox, "_apis", "csv", "k.csv"))
  fetch(r, 2, 2)                    # keeps the edited file, and the deposit's good one
  expect_identical(value(fetched_at = T[[1]]), 1)
  good <- list.files(file.path(r$canon, "_apis", "csv", "_superseded"), "[.]csv$", full.names = TRUE)
  writeBin(charToRaw("id,v\na,98\n"), good)
  e <- expect_error(value(fetched_at = T[[1]]), "FETCH_COPY_CHANGED")
  expect_match(conditionMessage(e), "a mirror of it can hold one", fixed = TRUE)
})

test_that("a fetch with only its record is checked against that record", {
  r <- kept_roots()
  fetch(r, 1, 1, url = "https://x.org/a.csv")
  fetch(r, 2, 1, url = "https://x.org/b.csv")
  expect_identical(value(fetched_at = T[[1]], url = "https://x.org/a.csv"), 1)
  expect_error(value(fetched_at = T[[1]], url = "https://x.org/b.csv"), "FETCH_REQUEST_DIFFERS")
})

test_that("an old text copy reads by its time", {
  r <- kept_roots()
  f <- freeze(r$canon, "", T[[1]], name = "k.rds", api = "http", record = FALSE)
  saveRDS("hello", f)
  writeLines(sprintf('{"sha256": "%s", "metadata": {"fetched_at": "%s"}}', .dw_sha256_file(f), T[[1]]),
             paste0(f, ".provenance.json"))
  expect_identical(quiet(dw_api_fetch("http", "k", fetched_at = T[[1]])), "hello")
})

test_that("a key with a slash can be replaced", {
  r <- kept_roots()
  for (i in 1:2) {
    r$now <- T[[i]]
    r$body <- sprintf("id,v\na,%d\n", i)
    out <- quiet(dw_api_fetch("csv", "sub/k", url = "https://x.org/a.csv", overwrite = i > 1L))
  }
  expect_identical(as.numeric(out$v), 2)
  expect_identical(as.numeric(quiet(dw_api_fetch("csv", "sub/k", fetched_at = T[[1]]))$v), 1)
})

test_that("a staged copy is not a second fetch", {
  r <- kept_roots()
  freeze(r$canon, "id,v\na,1\n", T[[1]])
  freeze(r$sandbox, "id,v\na,1\n", record = FALSE)        # no record, today's file time
  e <- expect_error(value(fetched_at = format(Sys.time(), "%Y-%m-%d", tz = "UTC")), "no frozen copy")
  expect_match(conditionMessage(e), "2026-12-01T05:31:00Z by ana (current)\n  Fix", fixed = TRUE)
  expect_identical(value(fetched_at = T[[1]]), 1)
})

test_that("the same answer without an earlier record keeps the copy", {
  r <- kept_roots()
  freeze(r$sandbox, "id,v\na,1\n", record = FALSE)
  quiet(dw_api_fetch("csv", "k", url = "https://x.org/a.csv", overwrite = TRUE))
  k <- kept(r$sandbox)
  expect_length(k, 1L)
  expect_match(utils::tail(dw_warnings()$fix, 1), k, fixed = TRUE)
})

test_that("a different copy in the sandbox is named", {
  r <- kept_roots()
  fetch(r, 1, 1)
  writeBin(charToRaw("id,v\na,99\n"), file.path(r$sandbox, "_apis", "csv", "k.csv"))
  fetch(r, 2, 1)
  message <- utils::tail(dw_warnings()$message, 1)
  expect_match(message, "the data are the same", fixed = TRUE)
  expect_match(message, "was another one; it is kept there too", fixed = TRUE)
})

test_that("earlier copies are not inputs", {
  r <- kept_roots()
  fetch(r, 1, 1)
  fetch(r, 2, 2)
  local <- file.path(withr::local_tempdir(), "local")
  got <- quiet(dw_fetch_inputs(local, "_apis/csv", teams_root = r$canon, verbose = FALSE))
  expect_setequal(got$file, c("k.csv", "k.csv.provenance.json"))
  expect_false(dir.exists(file.path(local, "_superseded")))
})
