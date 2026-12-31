# `...` comes straight after the arguments that are read by position, in
# every exported function that has it, so R takes the optional arguments only
# when they are named in full (#606, #610). When they come before `...`, R
# matches them by abbreviation: `na = "NA"` was taken for `name`, and never
# reached the writer or the reader.

optional_ahead_of_dots <- function(f) {
  a <- formals(f)
  at <- match("...", names(a))
  if (is.na(at)) return(character(0))
  ahead <- as.list(a)[seq_len(at - 1L)]
  has_default <- vapply(ahead, function(x) !identical(x, quote(expr = )), NA)
  names(ahead)[has_default]
}

test_that("no exported function has an optional argument ahead of `...`", {
  # Two exceptions, each read by position. `path = NULL` is optional only
  # because `name` can stand in for it. The message of a commit comes first,
  # as in Python, and has a default; no other argument is ahead of `...`.
  allowed <- list(dw_save = "path", dw_use = "path", dw_commit_manifests = "message")
  ns <- asNamespace("csotoolkit")
  checked <- 0L
  for (nm in getNamespaceExports(ns)) {
    f <- get(nm, envir = ns)
    if (!is.function(f) || !"..." %in% names(formals(f))) next
    checked <- checked + 1L
    expect_identical(optional_ahead_of_dots(f), as.character(unlist(allowed[nm])), info = nm)
  }
  expect_gte(checked, 5L)
  # The check sees the order #610 reports
  expect_identical(optional_ahead_of_dots(function(x, path = NULL, name = NULL, ...) NULL),
                   c("path", "name"))
})

test_that("`...` follows the arguments read by position", {
  before <- function(f) { n <- names(formals(f)); n[seq_len(match("...", n) - 1L)] }
  expect_identical(before(dw_save), c("x", "path"))
  expect_identical(before(dw_use), "path")
  expect_identical(before(dw_merge), c("x", "using", "by"))
  expect_identical(before(dw_log_compare), c("current", "reference", "by"))
  expect_identical(before(dw_publish), c("path", "indicator", "vintage", "sector"))
  expect_identical(before(dw_api_fetch), c("api", "fetch_key"))
  expect_identical(before(dw_sync_places), "path")
  expect_identical(before(dw_commit_manifests), "message")
  expect_identical(before(dw_replace_z), "path")
})

test_that("`na` reaches the writer of a .csv", {
  skip_if_not_installed("data.table")
  d <- local_tempdir()
  df <- data.frame(a = c(1, NA), b = c("x", NA))
  dw_save(df, file.path(d, "na.csv"), na = "NA", provenance = FALSE, verbose = FALSE)
  dw_save(df, file.path(d, "blank.csv"), provenance = FALSE, verbose = FALSE)
  expect_identical(readLines(file.path(d, "na.csv"))[3], "NA,NA")
  expect_identical(readLines(file.path(d, "blank.csv"))[3], ",")
})

test_that("`na` reaches the reader of an .xlsx", {
  skip_if_not_installed("readxl")
  skip_if_not_installed("writexl")
  f <- file.path(local_tempdir(), "in.xlsx")
  writexl::write_xlsx(data.frame(a = c("x", "N/A")), f)
  expect_identical(dw_use(f, na = "N/A", verbose = FALSE)$a, c("x", NA))
  expect_identical(dw_use(f, verbose = FALSE)$a, c("x", "N/A"))
})

test_that("an abbreviation of an optional argument is not taken for it", {
  f <- file.path(local_tempdir(), "in.rds")
  saveRDS(data.frame(a = 1), f)
  got <- NULL
  local_mocked_bindings(.read_rdata = function(path, ...) { got <<- list(...); list() })
  g <- sub("rds$", "RData", f)
  file.copy(f, g)
  dw_use(g, col = "a", sta = TRUE, verbose = FALSE)
  expect_identical(got, list(col = "a", sta = TRUE))
})

test_that("an argument with no name after those stops, and names what to write", {
  d <- local_tempdir()
  out <- file.path(d, "a.csv")
  df <- data.frame(id = "a", v = 1)
  stops <- function(expr, fn, after, fix) {
    e <- tryCatch(expr, error = identity)
    expect_s3_class(e, "error")
    expect_envelope(e, function_name = fn)
    expect_match(conditionMessage(e), sprintf("1 argument(s) after `%s` have no name", after), fixed = TRUE)
    expect_match(conditionMessage(e), fix, fixed = TRUE)
  }
  stops(dw_save(df, out, "name"), "dw_save", "path", 'name = "file.csv"')
  expect_false(file.exists(out))
  stops(dw_use(out, "name"), "dw_use", "path", 'name = "file.csv"')
  stops(dw_merge(df, df, "id", "1:1"), "dw_merge", "by", 'how = "m:1"')
  stops(dw_log_compare(df, df, "id", "v"), "dw_log_compare", "by", 'numeric_value_cols = "OBS_VALUE"')
  stops(dw_publish(out, "U5MR", "2025", "hva", "helix"), "dw_publish", "sector", "dry_run = TRUE")
})

test_that("the count is of the arguments without a name, which are not evaluated", {
  df <- data.frame(id = "a")
  e <- tryCatch(dw_merge(df, df, "id", stop("evaluated"), stop("evaluated"), suffix = c("_l", "_r")),
                error = identity)
  expect_match(conditionMessage(e), "2 argument(s) after `by` have no name", fixed = TRUE)
})

test_that("dw_log_compare() stops at a name it does not know, since it passes nothing on", {
  df <- data.frame(id = "a", v = 1)
  e <- tryCatch(dw_log_compare(df, df, "id", numeric = "v", tolerance = stop("evaluated")), error = identity)
  expect_s3_class(e, "error")
  expect_envelope(e, function_name = "dw_log_compare")
  expect_match(conditionMessage(e), "Unknown argument(s): `numeric`, `tolerance`", fixed = TRUE)
  expect_match(conditionMessage(e), "`numeric_value_cols`", fixed = TRUE)
})

test_that("a shared column gets _x and _y unless `suffix` says otherwise", {
  skip_if_not_installed("dplyr")
  a <- data.frame(id = "a", v = 1)
  b <- data.frame(id = "a", v = 3)
  expect_named(dw_merge(a, b, "id", how = "1:1", verbose = FALSE), c("id", "v_x", "v_y"))
})

test_that("named arguments still reach dplyr's join", {
  skip_if_not_installed("dplyr")
  a <- data.frame(id = c("a", "a"), v = 1:2)
  b <- data.frame(id = "a", v = 3)
  out <- dw_merge(a, b, "id", how = "m:1", suffix = c("_l", "_r"), verbose = FALSE)
  expect_named(out, c("id", "v_l", "v_r"))
})
