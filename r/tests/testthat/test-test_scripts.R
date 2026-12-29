test_that("dw_test_scripts returns an empty frame on a clean directory", {
  tdir <- local_tempdir()
  # A file that uses only the toolkit wrappers:
  writeLines(
    c("dw_save(df, name = 'x.csv', sector = 'ed', kind = 'wrk')",
      "warehouse <- dw_use(name = 'x.csv', sector = 'ed', kind = 'wrk')"),
    con = file.path(tdir, "clean.R")
  )
  out <- dw_test_scripts(tdir, verbose = FALSE)
  expect_equal(nrow(out), 0)
})

test_that("dw_test_scripts catches direct read_csv usage", {
  tdir <- local_tempdir()
  writeLines(
    c("df <- read_csv('x.csv')"),
    con = file.path(tdir, "bad.R")
  )
  out <- dw_test_scripts(tdir, verbose = FALSE)
  expect_true("io-read-csv" %in% out$rule)
})

test_that("dw_test_scripts catches direct httr::GET usage", {
  tdir <- local_tempdir()
  writeLines("resp <- httr::GET('https://example.com')",
             con = file.path(tdir, "bad.R"))
  out <- dw_test_scripts(tdir, verbose = FALSE)
  expect_true("api-httr" %in% out$rule)
})

test_that("dw_test_scripts honors per-line `# cso-allow:` escape hatch", {
  tdir <- local_tempdir()
  writeLines(
    "config <- yaml::read_yaml(p)  # cso-allow: io-yaml",
    con = file.path(tdir, "exempt.R")
  )
  out <- dw_test_scripts(tdir, verbose = FALSE)
  expect_equal(nrow(out), 0)
})

test_that("dw_test_scripts(error_on_violation = TRUE) raises the envelope", {
  tdir <- local_tempdir()
  writeLines("df <- read_csv('x.csv')", con = file.path(tdir, "bad.R"))
  err <- tryCatch(
    dw_test_scripts(tdir, error_on_violation = TRUE, verbose = FALSE),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_test_scripts")
})

test_that("dw_test_scripts errors with the envelope on missing path", {
  err <- tryCatch(dw_test_scripts("/nonexistent/path/here", verbose = FALSE),
                  error = identity)
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_test_scripts")
})

test_that("api-fromjson-url fires on a URL string, not on other fromJSON calls (#237)", {
  tdir <- local_tempdir()
  writeLines(c(
    "x <- jsonlite::fromJSON('https://example.org/a.json')",
    "y <- fromJSON(\"http://example.org/b.json\")",
    "z <- jsonlite::fromJSON(txt)",
    "w <- fromJSON('{\"a\": 1}')",
    "v <- fromJSON('https://example.org/c.json')  # cso-allow: api-fromjson-url"
  ), file.path(tdir, "s.R"))
  out <- dw_test_scripts(tdir, verbose = FALSE)
  hits <- out$line[out$rule == "api-fromjson-url"]
  expect_identical(sort(hits), c(1L, 2L))
})

# ---- Lined up with python/tests/test_test_scripts.py (QA revisit,
# apis-aggregation-vendoring gaps 11, 13, 64-66) ----

ts_dir <- function(files, env = parent.frame()) {
  d <- local_tempdir(.frame = env)
  for (rel in names(files)) {
    p <- file.path(d, rel)
    dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
    writeLines(files[[rel]], p)
  }
  d
}

TS_COLUMNS <- c("file", "line", "rule", "family", "message", "suggest", "snippet")

# One line per built-in rule; each must raise that rule and no other.
TS_RULE_LINES <- c(
  "io-read-csv"      = "x <- readr::read_csv(p)",
  "io-write-csv"     = "write.csv(x, p)",
  "io-table"         = "x <- utils::read.delim(p)",
  "io-lines"         = "x <- readLines(p)",
  "io-fread"         = "x <- data.table::fread(p)",
  "io-rds"           = "saveRDS(x, p)",
  "io-load-save"     = "load(p)",
  "io-dta"           = "x <- haven::read_dta(p)",
  "io-xlsx"          = "x <- readxl::read_excel(p)",
  "io-parquet"       = "x <- arrow::read_parquet(p)",
  "io-json-file"     = "x <- jsonlite::read_json(p)",
  "io-yaml"          = "x <- yaml::read_yaml(p)",
  "api-httr"         = "r <- httr::GET(u)",
  "api-fromjson-url" = "x <- jsonlite::fromJSON('https://example.org/a.json')",
  "api-sdmx"         = "x <- rsdmx::readSDMX(u)",
  "api-wbstats"      = "x <- wbstats::wb_data(i)",
  "api-ilostat"      = "x <- Rilostat::get_ilostat(i)",
  "api-download"     = "download.file(u, p)",
  "api-mode"         = "dw_mode <- 'producer'"
)

test_that("a clean folder gives an empty frame with the seven columns", {
  out <- dw_test_scripts(ts_dir(list("clean.R" = "x <- dw_use(name = 'x.csv')")), verbose = FALSE)
  expect_identical(names(out), TS_COLUMNS)
  expect_identical(nrow(out), 0L)
})

test_that("every built-in rule fires on its own call, and no other rule does", {
  expect_setequal(names(TS_RULE_LINES), vapply(.cso_test_rules, `[[`, "", "id"))
  d <- ts_dir(list("all.R" = unname(TS_RULE_LINES)))
  out <- dw_test_scripts(d, verbose = FALSE)
  expect_identical(names(out), TS_COLUMNS)
  expect_identical(out$rule, names(TS_RULE_LINES))
  expect_identical(out$line, seq_along(TS_RULE_LINES))
  expect_identical(out$family, sub("-.*$", "", names(TS_RULE_LINES)))
  expect_identical(out$snippet, unname(TS_RULE_LINES))
  expect_identical(unique(out$file), file.path(d, "all.R"))
})

test_that("look-alikes, string literals and comments are not flagged", {
  out <- dw_test_scripts(ts_dir(list("s.R" = c(
    "x <- my_read_csv(p)",
    "x <- pkg.read_csv(p)",
    "msg <- 'do not call read_csv( here'",
    "# x <- read_csv(p)",
    "x <- 1  # read_csv(p)"
  ))), verbose = FALSE)
  expect_identical(nrow(out), 0L)
})

test_that("cso-allow takes several ids, silences only those, and ignores a reason after them", {
  out <- dw_test_scripts(ts_dir(list("s.R" = c(
    "x <- yaml::read_yaml(p); y <- read_csv(q)  # cso-allow: io-yaml, io-read-csv",
    "x <- yaml::read_yaml(p); y <- read_csv(q)  # cso-allow: io-yaml",
    "x <- yaml::read_yaml(p)  # cso-allow: io-yaml -- the profile config"
  ))), verbose = FALSE)
  expect_identical(out$line, 2L)
  expect_identical(out$rule, "io-read-csv")
})

test_that("ignored files and folders are skipped; a project under such a folder is still read", {
  out <- dw_test_scripts(ts_dir(list("node_modules/skip.R" = "read_csv(p)",
                                  "dw_io.R" = "read_csv(p)")), verbose = FALSE)
  expect_identical(nrow(out), 0L)
  # The ignore list applies below the scanned folder, not to the folders above it.
  d <- ts_dir(list("renv/project/bad.R" = "read_csv(p)"))
  out <- dw_test_scripts(file.path(d, "renv", "project"), verbose = FALSE)
  expect_identical(out$rule, "io-read-csv")
})

test_that("recursive = FALSE reads only the top folder; a file path reads that file", {
  d <- ts_dir(list("top.R" = "read_csv(p)", "sub/deep.R" = "read_csv(p)", "x.txt" = "read_csv(p)"))
  expect_identical(basename(dw_test_scripts(d, recursive = FALSE, verbose = FALSE)$file), "top.R")
  expect_setequal(basename(dw_test_scripts(d, verbose = FALSE)$file), c("top.R", "deep.R"))
  one <- dw_test_scripts(file.path(d, "sub", "deep.R"), verbose = FALSE)
  expect_identical(one$file, file.path(d, "sub", "deep.R"))
})

test_that("error_on_violation names the files; a style rule alone does not fail", {
  d <- ts_dir(list("bad.R" = "read_csv(p)"))
  err <- expect_error(dw_test_scripts(d, error_on_violation = TRUE, verbose = FALSE),
                      "Contract audit failed: 1 io/api violation(s) across 1 file(s)", fixed = TRUE)
  expect_envelope(err, "dw_test_scripts")
  expect_match(conditionMessage(err), "bad.R", fixed = TRUE)
  style <- list(list(id = "style-print", family = "style", pattern = "\\bprint\\s*\\(",
                     message = "print() left in.", suggest = "Remove it."))
  d2 <- ts_dir(list("s.R" = "print(x)"))
  out <- dw_test_scripts(d2, custom_rules = style, error_on_violation = TRUE, verbose = FALSE)
  expect_identical(out$rule, "style-print")
  expect_identical(out$family, "style")
})

test_that("a custom rule is applied; one lacking a key is refused with the envelope", {
  rule <- list(id = "no-browser", family = "io", pattern = "\\bbrowser\\s*\\(",
               message = "browser() left in.", suggest = "Remove it.")
  d <- ts_dir(list("s.R" = c("x <- 1", "browser()")))
  out <- dw_test_scripts(d, custom_rules = list(rule), verbose = FALSE)
  expect_identical(out$rule, "no-browser")
  expect_identical(out$line, 2L)
  bad <- rule[c("id", "family", "message")]
  err <- expect_error(dw_test_scripts(d, custom_rules = list(bad), verbose = FALSE),
                      "A custom rule lacks pattern, suggest", fixed = TRUE)
  expect_envelope(err, "dw_test_scripts")
})

test_that("a custom rule with raw = TRUE sees string literals; without it, it does not", {
  rule <- list(id = "url-literal", family = "api", pattern = "[\"']https?://",
               message = "URL literal.", suggest = "Use dw_api_fetch().")
  d <- ts_dir(list("s.R" = "u <- 'https://example.org'"))
  expect_identical(nrow(dw_test_scripts(d, custom_rules = list(rule), verbose = FALSE)), 0L)
  rule$raw <- TRUE
  expect_identical(dw_test_scripts(d, custom_rules = list(rule), verbose = FALSE)$rule, "url-literal")
})

# ---- More raw calls, and the three languages alike (#570) ----

ts_rules <- function(lines) {
  out <- dw_test_scripts(ts_dir(list("s.R" = lines)), verbose = FALSE)
  vapply(seq_along(lines), function(i) paste(out$rule[out$line == i], collapse = " "), "")
}

test_that("read.table, readLines, writeLines to a file and the bare curl calls are flagged", {
  bad <- c("x <- read.table(p)" = "io-table", "x <- read.delim2(p)" = "io-table", "write.table(x, p)" = "io-table",
           "writeLines(x, p)" = "io-lines", "writeLines(paste(a, f(b, c)), con = p)" = "io-lines",
           "writeLines('a, b', p)" = "io-lines",
           "curl_download(u, p)" = "api-download", "curl::curl_download(u, p)" = "api-download",
           "r <- curl_fetch_memory(u)" = "api-download", "curl_fetch_disk(u, p)" = "api-download",
           "utils::download.file(u, p)" = "api-download")
  expect_identical(ts_rules(names(bad)), unname(bad))
  # Printed to the console, or another function's name.
  expect_identical(ts_rules(c("writeLines(x)", "writeLines(paste(a, b))", "writeLines(x, sep = '')",
                              "writeLines('a, b')", "my_readLines(p)", "as.read.table(p)", "my_curl_download(u)")),
                   rep("", 7))
})

test_that("a script that sets the mode, or switches live calls on, is flagged", {
  bad <- c("dw_mode <- x", "dw_mode <<- m", "dw_mode = 'producer'", "if (x) { dw_mode = 'producer' }",
           "assign('dw_mode', 'producer', envir = globalenv())", "dw_apis_allowed <- TRUE",
           "dw_apis_allowed <- flag", "assign(\"dw_apis_allowed\", TRUE, globalenv())",
           "x <- 'a'; dw_mode <- 'producer'")
  expect_identical(ts_rules(bad), rep("api-mode", length(bad)))
  fine <- c("dw_mode <- 'reviewer'", "dw_mode = \"reviewer\"", "assign('dw_mode', 'reviewer', envir = globalenv())",
            "dw_apis_allowed <- FALSE", "dw_apis_allowed = FALSE", "assign('dw_apis_allowed', FALSE, globalenv())",
            "if (dw_mode == 'producer') f()", "x <- dw_mode", "f(dw_mode = 'x')", "  dw_mode = 'x',",
            "msg <- 'set dw_mode <- producer'", "my_dw_mode <- 1", "x$dw_mode <- 1",
            "dw_mode <- 'producer'  # cso-allow: api-mode")
  expect_identical(ts_rules(fine), rep("", length(fine)))
  d <- ts_dir(list("profile_repo.R" = "dw_mode <- 'producer'"))    # a profile sets them
  expect_identical(nrow(dw_test_scripts(d, verbose = FALSE)), 0L)
})

test_that("cso-allow counts in a comment, not in a string", {
  expect_identical(ts_rules(c("s <- '# cso-allow: io-rds'; readRDS(f)",
                              "readRDS('a#b')  # cso-allow: io-rds",
                              "s <- '# cso-allow: io-rds'; readRDS(f)  # cso-allow: io-rds")),
                   c("io-rds", "", ""))
})

test_that("hidden files and folders are not read", {
  d <- ts_dir(list(".b.R" = "read_csv(p)", ".h/a.R" = "read_csv(p)", "sub/.h/a.R" = "read_csv(p)", "a.R" = "x <- 1"))
  expect_identical(nrow(dw_test_scripts(d, verbose = FALSE)), 0L)
})

test_that("the failure counts io and api violations only, and names their files only", {
  style <- list(list(id = "style-print", family = "style", pattern = "\\bprint\\s*\\(",
                     message = "print() left in.", suggest = "Remove it."))
  d <- ts_dir(list("bad.R" = c("read_csv(p)", "print(x)"), "loud.R" = "print(x)"))
  err <- expect_error(dw_test_scripts(d, custom_rules = style, error_on_violation = TRUE, verbose = FALSE),
                      "Contract audit failed: 1 io/api violation(s) across 1 file(s)", fixed = TRUE)
  expect_no_match(conditionMessage(err), "loud.R", fixed = TRUE)
})
