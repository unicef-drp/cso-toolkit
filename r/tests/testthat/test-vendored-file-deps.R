# What each R file needs: the table in r/R/README.md ("What each file
# needs") is the record. Consumers vendor the files and source them, so
# each file is sourced here the way a consumer would: into a clean R
# session, with only zzz.R, dw_io.R and the files its row lists, and then
# one real call with synthetic data. A clean session, not this one, where
# load_all() can put the package's internals in scope. Needs the source
# files, so it skips under R CMD check.

.deps_src <- function() {
  src <- testthat::test_path("..", "..", "R")
  skip_if_not(file.exists(file.path(src, "README.md")), "the R source files are not here (R CMD check)")
  normalizePath(src, winslash = "/")
}

# The table's rows: file -> the files it needs besides zzz.R and dw_io.R.
.deps_table <- function(src) {
  lines <- readLines(file.path(src, "README.md"), encoding = "UTF-8")
  start <- grep("^## What each file needs", lines)
  expect_length(start, 1L)
  rest <- lines[(start + 1L):length(lines)]
  end <- grep("^## ", rest)
  body <- rest[seq_len(if (length(end)) end[1] - 1L else length(rest))]
  rows <- grep("^\\| \\[`[^`]+\\.R`\\]", body, value = TRUE)
  cells <- strsplit(rows, "|", fixed = TRUE)
  files <- vapply(cells, function(c) regmatches(c[2], regexpr("[A-Za-z0-9_]+\\.R", c[2])), "")
  needs <- lapply(cells, function(c) {
    m <- regmatches(c[3], gregexpr("`[A-Za-z0-9_]+\\.R`", c[3]))[[1]]
    gsub("`", "", m)
  })
  stats::setNames(needs, files)
}

# One call per file, evaluated where the file was sourced. `x`, `nat` and
# `W` (the work folder) are set by the driver below.
.deps_calls <- list(
  "aggregate_data.R" = quote(dw_aggregate_data(x, "value", "weight", "Region_Code",
                                               method = "mean", verbose = FALSE)),
  "aggregate_data_v2.R" = quote(dw_aggregate_data_v2(x, value = "value", weight = "weight",
                                                     by = "Region_Code", method = "mean",
                                                     verbose = FALSE)),
  "create_project.R" = quote(create_research_project(file.path(W, "proj"),
                                                     collaboration = "single-producer",
                                                     toolkit_source = toolkit_root,
                                                     verbose = FALSE)),
  "create_sector_script.R" = quote(dw_create_sector_script("Test", "tst", base_dir = file.path(W, "sec"),
                                                           verbose = FALSE)),
  "cso_toolkit_sync.R" = quote(cso_toolkit_check(quiet = TRUE, verbose = FALSE)),
  "dw_aggregate_groupings.R" = quote(dw_aggregate_groupings(nat, value = "OBS_VALUE", verbose = FALSE)),
  "dw_api.R" = quote(dw_api_inventory(verbose = FALSE)),
  "dw_deposit.R" = quote(dw_check_deposit(file.path(W, "dep", "a.csv"), file.path(W, "dep"), "inputs",
                                          stop_on_fail = FALSE, verbose = FALSE)),
  # A list of one file, from a local address that stands for the
  # publisher's site, with the manifest that dw_run.R's helpers place.
  "dw_download.R" = quote({
    site <- file.path(W, "site")
    dir.create(file.path(W, "dl", "records"), recursive = TRUE); dir.create(site)
    con <- gzfile(file.path(site, "a.csv.gz"), "wb"); writeLines("a,1", con); close(con)
    assign("dw_url_allowlist", "^file://", envir = globalenv())
    assign("projectFolder", file.path(W, "dl"), envir = globalenv())
    assign("dw_records_dir", "records", envir = globalenv())
    r <- dw_download_files(data.frame(key = "a", url = paste0("file:///", sub("^/", "", site), "/a.csv.gz"),
                                      rel_path = "src/a.csv.gz"), sector = "src", verbose = FALSE)
    rm(list = c("dw_url_allowlist", "dw_records_dir"), envir = globalenv())
    stopifnot(identical(r$status, "new"), file.exists(attr(r, "record")))
  }),
  "dw_groupings.R" = quote(dw_groupings(verbose = FALSE)),
  "dw_indicator_register.R" = quote(dw_indicator_register(file.path(W, "meta"), write = TRUE, verbose = FALSE)),
  "dw_io.R" = quote(dw_isid(x, "REF_AREA", verbose = FALSE)),
  "dw_log.R" = quote(dw_log_compare(file.path(W, "obs.csv"), file.path(W, "obs.csv"),
                                    by = c("REF_AREA", "TIME_PERIOD"), verbose = FALSE)),
  # A run of a one-step plan in W/run (made below): the step writes obs.csv
  # in the working-data root, and dw_run() logs it with dw_log.R's helpers.
  "dw_run.R" = quote({
    assign("projectFolder", file.path(W, "run"), envir = globalenv())
    dw_run(on_error = "continue", log_file = FALSE, quit_on_failure = FALSE, verbose = FALSE)$verdict
  }),
  "dw_map_drive.R" = quote(dw_map_drive(letter = "y", unc = "\\\\host\\share", dryrun = TRUE,
                                        verbose = FALSE)),
  "dw_mkdir.R" = quote(dw_mkdir(W, "made", verbose = FALSE)),
  # A file placed by hand on Teams, in a project that sets `places`.
  "dw_places.R" = quote({
    d <- file.path(W, "places")
    for (x in c("a", "teams/raw/s", "teams/wrk")) dir.create(file.path(d, x), recursive = TRUE)
    writeLines(c("schema: cso_project/1", "places:", "  default: repo", "  repo_raw: 01/raw", "  repo_wrk: 01/wrk"),
               file.path(d, "a", "cso_project.yml"))
    writeLines("a,1", file.path(d, "teams/raw/s/t.csv"))
    g <- list(dw_mode = "producer", rootFolder = file.path(d, "a"), projectFolder = file.path(d, "a"),
              teamsRawData = file.path(d, "teams/raw"), teamsRawDataCanonical = file.path(d, "teams/raw"),
              teamsWrkData = file.path(d, "teams/wrk"), teamsWrkDataCanonical = file.path(d, "teams/wrk"))
    was <- mget(names(g), envir = globalenv(), ifnotfound = list(NULL))
    list2env(g, envir = globalenv())
    r <- dw_sync_places(file.path(d, "teams/raw/s"), by_hand = "teams", verbose = FALSE)
    for (n in names(g)) if (is.null(was[[n]])) rm(list = n, envir = globalenv()) else assign(n, was[[n]], envir = globalenv())
    stopifnot(identical(r$record, "by hand"), file.exists(file.path(d, "a/01/raw/s/t.csv.provenance.json")))
  }),
  "dw_nestweight.R" = quote(dw_nestweight(x, value = "value", by = "Region_Code", weight = "weight",
                                          verbose = FALSE)),
  "dw_pop.R" = quote(dw_pop(verbose = FALSE)),
  "dw_project.R" = quote(dw_set_collaboration("single-producer", root = file.path(W, "collab"),
                                              verbose = FALSE)),
  "dw_provenance.R" = quote(dw_provenance_read(file.path(W, "obs.csv"), verbose = FALSE)),
  "dw_publish.R" = quote(dw_publish(path = file.path(W, "obs.csv"), indicator = "X", vintage = "2025",
                                    sector = "tst", dry_run = TRUE, verbose = FALSE)),
  "dw_require_no_api.R" = quote({
    dw_apis_allowed <<- TRUE
    dw_require_no_api(context = "a test")
  }),
  # A reviewer's sandbox beside the deposit, the same file in each: the
  # check finds the deposited file the same and writes the review file.
  "dw_review.R" = quote({
    old <- get("teamsWrkData", envir = globalenv())
    assign("teamsWrkData", file.path(W, "box"), envir = globalenv())
    tryCatch({
      for (f in file.path(W, c("box", "wrk"), "tst", "a.csv")) {
        dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
        writeLines(c("a,b", "1,2"), f)
      }
      r <- .dw_review_check(file.path(W, "box", "tst", "a.csv"))
      .dw_review_write(file.path(W, "review"), r)
      stopifnot(identical(r$status, "same"), file.exists(file.path(W, "review", "tst", "review.yml")))
    }, finally = assign("teamsWrkData", old, envir = globalenv()))
  }),
  "generate_markdown_report.R" = quote(dw_generate_markdown_report(
    file.path(W, "obs.csv"), "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE",
    output_path = file.path(W, "report.md"), verbose = FALSE)),
  "profile_helpers.R" = quote(dw_profile_create("proj-x", output_path = file.path(W, "profile_proj-x.R"),
                                                verbose = FALSE)),
  "test_scripts.R" = quote(dw_test_scripts(file.path(W, "scripts"), verbose = FALSE))
)

# Runs in the clean session: one line per file, "<file>\t<ok or the error>".
.deps_driver <- '
a <- commandArgs(TRUE)
spec <- readRDS(a[1])
src <- spec$src; W <- spec$work; toolkit_root <- spec$toolkit_root
x <- data.frame(REF_AREA = c("BFA", "MLI", "NER", "TCD", "SEN"),
                Region_Code = c("R1", "R1", "R1", "R2", "R2"),
                value = c(10, 20, NA, 5, 8), weight = c(1, 3, 2, 2, 4))
nat <- data.frame(REF_AREA = x$REF_AREA, INDICATOR = "MyInd", TIME_PERIOD = 2023,
                  OBS_VALUE = c(0.50, 0.45, 0.60, 0.30, 0.55))
teamsRawData <- teamsRawDataCanonical <- file.path(W, "raw")
teamsWrkData <- teamsWrkDataCanonical <- file.path(W, "wrk")
teamsFolder <- teamsFolderCanonical <- file.path(W, "teams")
dw_frozen_root <- file.path(W, "_frozen")
dw_mode <- "producer"; dw_apis_allowed <- FALSE
options(dw.grouping_ref = spec$ref)
fns <- function() Filter(function(n) is.function(get(n, globalenv())), ls(globalenv(), all.names = TRUE))
before <- fns()
for (f in names(spec$calls)) {
  e <- new.env(parent = globalenv())
  r <- tryCatch({
    for (g in unique(c("zzz.R", "dw_io.R", spec$needs[[f]], f))) sys.source(file.path(src, g), envir = e)
    suppressMessages(eval(spec$calls[[f]], e))
    "ok"
  }, error = function(err) gsub("\\n", " ", conditionMessage(err)))
  # A function a file leaves in the global environment would serve the
  # next file and hide a missing row.
  leaked <- setdiff(fns(), before)
  if (length(leaked)) r <- paste("left functions in the global environment:", paste(leaked, collapse = ", "))
  cat(f, "\\t", r, "\\n", sep = "")
}
'

test_that("the table lists every R file once", {
  src <- .deps_src()
  tab <- .deps_table(src)
  expect_false(anyDuplicated(names(tab)) > 0)
  expect_setequal(names(tab), list.files(src, pattern = "\\.R$"))
  # Every file a row names exists.
  expect_true(all(unlist(tab) %in% names(tab)))
  # Every file but zzz.R has a call below.
  expect_setequal(names(.deps_calls), setdiff(names(tab), "zzz.R"))
})

test_that("each R file runs, sourced with only zzz.R, dw_io.R and the files in its row", {
  src <- .deps_src()
  tab <- .deps_table(src)
  W <- withr::local_tempdir()

  # A synthetic region release (helper-groupings.R) for the groupings files.
  ref <- grouping_ref("a")
  rel <- region_release_path(file.path(W, "_frozen"), ref)
  dir.create(dirname(rel), recursive = TRUE)
  utils::write.csv(region_release_frame(data.frame(
    REF_AREA = c("BFA", "MLI", "NER", "TCD", "SEN"),
    GROUP = c("R_A", "R_A", "R_A", "R_B", "R_B"), stringsAsFactors = FALSE)),
    rel, row.names = FALSE, na = "")
  jsonlite::write_json(list(sha256 = digest::digest(file = rel, algo = "sha256")),
                       paste0(rel, ".provenance.json"), auto_unbox = TRUE)
  # A frozen UN population for dw_pop(), with no network.
  dir.create(file.path(W, "raw", "_apis", "csv"), recursive = TRUE)
  utils::write.csv(data.frame(REF_AREA = c("BFA", "MLI", "NER", "TCD", "SEN"), SEX = "_T", AGE = "_T", TIME_PERIOD = 2023,
                              OBS_VALUE = c(22e3, 22e3, 27e3, 18e3, 18e3), UNIT_MULTIPLIER = 3, OBS_STATUS = "PRED"),
                   file.path(W, "raw", "_apis", "csv", "un_population_total.csv"), row.names = FALSE)
  # A data file with a sidecar, a deposited input, a project and a script.
  utils::write.csv(data.frame(REF_AREA = c("BFA", "MLI"), TIME_PERIOD = 2023, INDICATOR = "X",
                              OBS_VALUE = c(1, 2)), file.path(W, "obs.csv"), row.names = FALSE)
  jsonlite::write_json(list(sha256 = digest::digest(file = file.path(W, "obs.csv"), algo = "sha256")),
                       file.path(W, "obs.csv.provenance.json"), auto_unbox = TRUE)
  dir.create(file.path(W, "dep")); dir.create(file.path(W, "teams", "inputs"), recursive = TRUE)
  writeLines(c("a,b", "1,2"), file.path(W, "dep", "a.csv"))
  file.copy(file.path(W, "dep", "a.csv"), file.path(W, "teams", "inputs"))
  dir.create(file.path(W, "collab", ".git"), recursive = TRUE)
  dir.create(file.path(W, "scripts"))
  writeLines("y <- 1", file.path(W, "scripts", "a.R"))
  # A repository with a run plan of one step, for dw_run(), and an
  # indicator register next to the plan, which dw_run() reads with
  # dw_indicator_register.R's helpers.
  dir.create(file.path(W, "run", "register"), recursive = TRUE)
  writeLines(c("sectors:", "  tst:", "    steps: [step.R]", "    compare:",
               "      - {output: run_out.csv, reference: canonical, by: [REF_AREA]}"),
             file.path(W, "run", "run_plan.yml"))
  writeLines(c("fields:", "  name: {file: master, required: true}", "  status: {file: master, required: true}"),
             file.path(W, "run", "register", "_schema.yml"))
  writeLines(c("indicators:", "  TST_ONE: {name: One, status: active}"),
             file.path(W, "run", "register", "tst.yml"))
  writeLines(c("dir.create(teamsWrkData, recursive = TRUE, showWarnings = FALSE)",
               "utils::write.csv(data.frame(REF_AREA = 'A'), file.path(teamsWrkData, 'run_out.csv'), row.names = FALSE)"),
             file.path(W, "run", "step.R"))
  # A one-sector indicator register, for dw_indicator_register().
  dir.create(file.path(W, "meta", "register"), recursive = TRUE)
  writeLines(c("fields:", "  name: {file: master, required: true, csv: NAME}",
               "  status: {file: master, required: true, csv: STATUS}"),
             file.path(W, "meta", "register", "_schema.yml"))
  writeLines(c("indicators:", "  XX_ONE: {name: One, status: active}"),
             file.path(W, "meta", "register", "xx.yml"))

  spec <- file.path(W, "spec.rds")
  saveRDS(list(src = src, work = W, toolkit_root = normalizePath(file.path(src, "..", ".."), winslash = "/"),
               ref = ref, needs = tab, calls = .deps_calls), spec)
  driver <- file.path(W, "driver.R")
  writeLines(.deps_driver, driver)
  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  out <- suppressWarnings(system2(rscript, c("--no-init-file", shQuote(driver), shQuote(spec)),
                                  stdout = TRUE, stderr = TRUE))
  res <- grep("^[A-Za-z0-9_]+\\.R\t", out, value = TRUE)
  got <- stats::setNames(sub("^[^\t]*\t", "", res), sub("\t.*$", "", res))
  expect_setequal(names(got), names(.deps_calls))
  info <- paste(out, collapse = "\n")
  for (f in names(.deps_calls)) expect_identical(unname(got[f]), "ok", label = f, info = info)
})

# The calls in `fn` to `names` that no look for the other file controls.
# A look is exists() of any function of that file (`there`). It controls a
# call in the yes branch of its if(), to the right of its &&, and after
# `if (!exists(...)) return()` in the same block. A look elsewhere in the
# function, or after the call, does not count.
.deps_loose <- function(fn, names, there) {
  op <- function(e) if (is.call(e) && is.name(e[[1]])) as.character(e[[1]]) else ""
  # Whether the file is there when `e` is TRUE, and when `e` is FALSE
  if_true <- function(e) {
    switch(op(e), "(" = if_true(e[[2]]), "&&" = if_true(e[[2]]) || if_true(e[[3]]),
           "||" = if_true(e[[2]]) && if_true(e[[3]]), "!" = if_false(e[[2]]),
           exists = is.character(e[[2]]) && e[[2]] %in% there, FALSE)
  }
  if_false <- function(e) {
    switch(op(e), "(" = if_false(e[[2]]), "||" = if_false(e[[2]]) || if_false(e[[3]]),
           "&&" = if_false(e[[2]]) && if_false(e[[3]]), "!" = if_true(e[[2]]), FALSE)
  }
  leaves <- function(e) op(e) %in% c("return", "stop") || (op(e) == "{" && length(e) > 1L && leaves(e[[length(e)]]))
  loose <- character()
  walk <- function(e, there_now) {
    if (is.name(e)) {
      if (!there_now && as.character(e) %in% names) loose <<- c(loose, as.character(e))
    } else if (op(e) == "if") {
      walk(e[[2]], there_now)
      walk(e[[3]], there_now || if_true(e[[2]]))
      if (length(e) > 3L) walk(e[[4]], there_now || if_false(e[[2]]))
    } else if (op(e) %in% c("&&", "||")) {
      walk(e[[2]], there_now)
      walk(e[[3]], there_now || (if (op(e) == "&&") if_true else if_false)(e[[2]]))
    } else if (op(e) == "{") {
      for (x in as.list(e)[-1]) {
        walk(x, there_now)
        if (op(x) == "if" && leaves(x[[3]])) there_now <- there_now || if_false(x[[2]])
      }
    } else if (is.call(e) || is.pairlist(e)) {
      # An argument without a default, or x[, 1], holds the empty name
      e <- as.list(e)
      for (i in seq_along(e)) if (!identical(e[[i]], quote(expr = ))) walk(e[[i]], there_now)
    }
    invisible(NULL)
  }
  walk(formals(fn), FALSE)
  walk(body(fn), FALSE)
  unique(loose)
}

test_that("a look for the other file counts only where it controls the call (#743)", {
  loose <- function(fn) length(.deps_loose(fn, "g", c("g", "h"))) > 0L
  # Controlled by the look, also when it looks for another function of the file
  expect_false(loose(function() if (exists("g", mode = "function")) g()))
  expect_false(loose(function() if (exists("h")) g()))
  expect_false(loose(function(a) if (a && exists("g")) g() else 1))
  expect_false(loose(function(a) a && exists("g") && g()))
  expect_false(loose(function() if (!exists("g")) 1 else g()))
  expect_false(loose(function() { if (!exists("g")) return(1); g() }))
  expect_false(loose(function(a) { if (a || !exists("g")) { a <- 2; return(a) }; lapply(a, function(x) g(x)) }))
  # Not controlled by it
  expect_true(loose(function() g()))
  expect_true(loose(function() { g(); exists("g") }))
  expect_true(loose(function() { g(); if (exists("g")) g() }))
  expect_true(loose(function() { exists("g"); g() }))
  expect_true(loose(function() { if (exists("g")) 1; g() }))
  expect_true(loose(function() if (exists("g")) 1 else g()))
  expect_true(loose(function() { if (!exists("g")) message("none"); g() }))
  expect_true(loose(function(a) if (a || exists("g")) g()))
  expect_true(loose(function() if (exists("another")) g()))
  # Handed over by name, or called by a default
  expect_true(loose(function(a) lapply(a, g)))
  expect_true(loose(function(a = g()) a))
})

# The calls that the scan cannot prove safe, each with the reason why it is.
# The test after the next one runs them without the other file.
.deps_by_value <- c(
  "dw_io.R: dw_save() calls .dw_produced_after() of dw_review.R" =
    "only with what .dw_produced_before() of that file gave",
  "dw_publish.R: .dw_publish_check() calls .dw_fetch_max_spread() of dw_api.R" =
    "only with the fetches that .dw_fetch_behind() of that file found",
  "dw_publish.R: .dw_publish_check() calls .dw_fetch_max_age() of dw_api.R" =
    "the same",
  "dw_publish.R: .dw_publish_check() calls .dw_fetch_spread() of dw_api.R" =
    "the same",
  "dw_publish.R: .dw_publish_keep() calls .dw_reads_section() of dw_review.R" =
    "only with the folder that .dw_records_dir() of that file gave",
  "dw_publish.R: .dw_publish_keep() calls .dw_reads_read() of dw_review.R" =
    "the same")

test_that("a file calls no function of a file that its row does not list, unless it looks first (#737)", {
  skip_if_not_installed("codetools")
  src <- .deps_src()
  tab <- .deps_table(src)
  defs <- lapply(stats::setNames(names(tab), names(tab)), function(f) {
    e <- new.env(parent = globalenv())
    sys.source(file.path(src, f), envir = e)
    mget(Filter(function(n) is.function(get(n, e)), ls(e, all.names = TRUE)), envir = e)
  })
  loose <- character()
  for (f in names(tab)) {
    have <- unlist(lapply(unique(c("zzz.R", "dw_io.R", tab[[f]], f)), function(g) names(defs[[g]])))
    for (n in names(defs[[f]])) {
      calls <- setdiff(unlist(codetools::findGlobals(defs[[f]][[n]], merge = FALSE)), have)
      for (g in setdiff(names(tab), f)) {
        hit <- .deps_loose(defs[[f]][[n]], intersect(calls, names(defs[[g]])), names(defs[[g]]))
        if (length(hit)) loose <- c(loose, sprintf("%s: %s() calls %s() of %s", f, n, hit, g))
      }
    }
  }
  # A call that is no longer there has to leave the list too
  expect_setequal(loose, names(.deps_by_value))
})

# A file saved and published with a record that names a saved fetch: with
# dw_publish.R alone, and with one of the two files that it looks for.
.deps_publish_driver <- '
a <- commandArgs(TRUE); spec <- readRDS(a[1]); d <- spec$dir
for (x in c("teams/01/wrk/s1", "teams/01/raw/_apis/wb", "z/01/wrk/s1")) dir.create(file.path(d, x), recursive = TRUE)
dw_mode <- "producer"; dw_apis_allowed <- FALSE
teamsFolder <- teamsFolderCanonical <- file.path(d, "teams")
teamsWrkData <- teamsWrkDataCanonical <- file.path(d, "teams/01/wrk")
teamsRawData <- teamsRawDataCanonical <- file.path(d, "teams/01/raw")
dwZDrive <- file.path(d, "z"); dw_z_available <- TRUE; dw_records_dir <- file.path(d, "records")
for (f in c("zzz.R", "dw_io.R", "dw_publish.R", spec$extra)) source(file.path(spec$src, f))
x <- file.path(teamsWrkData, "s1/x.csv")
inputs <- list(list(file = "01/raw/_apis/wb/pop.csv", sha256 = strrep("0", 64)))
try_ <- function(what, e) cat(what, "\\t", tryCatch(e, error = function(err) gsub("\\n", " ", conditionMessage(err))), "\\n", sep = "")
try_("save", { dw_save(data.frame(v = 1L), x, metadata = list(inputs = inputs), verbose = FALSE); "ok" })
for (dw_mode in c("producer", "publisher")) try_(dw_mode, dw_publish(x, "U5MR", "2025", "s1", verbose = FALSE)$decision)
'

test_that("dw_save() and dw_publish() run without the files that they look for (#743)", {
  src <- .deps_src()
  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  for (extra in list(character(), "dw_api.R", "dw_review.R")) {
    W <- withr::local_tempdir()
    spec <- file.path(W, "spec.rds"); driver <- file.path(W, "driver.R")
    saveRDS(list(src = src, extra = extra, dir = normalizePath(W, winslash = "/")), spec)
    writeLines(.deps_publish_driver, driver)
    out <- suppressWarnings(system2(rscript, c("--no-init-file", shQuote(driver), shQuote(spec)), stdout = TRUE, stderr = TRUE))
    res <- grep("^(save|producer|publisher)\t", out, value = TRUE)
    expect_identical(res, c("save\tok", "producer\tready", "publisher\tready"), info = paste(c(extra, out), collapse = "\n"))
  }
})

# One session per set of files and per mode: save, read and fetch as a
# project's script does, with a deposit, and with a folder for records.
.deps_use_driver <- '
a <- commandArgs(TRUE); spec <- readRDS(a[1]); d <- spec$dir
dw_mode <- spec$mode; dw_apis_allowed <- FALSE
for (x in c("raw/ed", "wrk/ed", "box/raw/ed", "box/wrk/ed")) dir.create(file.path(d, x), recursive = TRUE, showWarnings = FALSE)
rootFolder <- projectFolder <- d; dw_records_dir <- "records"
teamsRawDataCanonical <- file.path(d, "raw"); teamsWrkDataCanonical <- file.path(d, "wrk")
own <- if (dw_mode == "reviewer") file.path(d, "box") else d
teamsRawData <- file.path(own, "raw"); teamsWrkData <- file.path(own, "wrk")
for (f in c("zzz.R", setdiff(spec$files, "zzz.R"))) source(file.path(spec$src, f))
x <- data.frame(REF_AREA = c("BFA", "MLI"), OBS_VALUE = c(1.5, NA))
utils::write.csv(x, file.path(d, "raw/ed/in.csv"), row.names = FALSE)
try_ <- function(what, e) cat(what, "\\t", tryCatch({ if (isTRUE(e)) "ok" else "another table" }, error = function(err) gsub("\\n", " ", conditionMessage(err))), "\\n", sep = "")
same <- function(y) { y <- as.data.frame(y); identical(names(y), names(x)) && identical(as.character(y$REF_AREA), x$REF_AREA) && identical(as.numeric(y$OBS_VALUE), x$OBS_VALUE) }
try_("raw csv", same(dw_use(name = "in.csv", sector = "ed", kind = "raw", verbose = FALSE)))
for (ext in c("csv", "rds", if (spec$xlsx) "xlsx")) {
  f <- paste0("out.", ext)
  try_(paste("save", ext), { dw_save(x, name = f, sector = "ed", kind = "wrk", isid = "REF_AREA", overwrite = TRUE, verbose = FALSE); TRUE })
  try_(paste("use", ext), same(dw_use(name = f, sector = "ed", kind = "wrk", verbose = FALSE)))
  try_(paste("use again", ext), same(dw_use(name = f, sector = "ed", kind = "wrk", verbose = FALSE)))
}
'

test_that("the files that a new project gets can save and read, in each mode (#737)", {
  src <- .deps_src()
  xlsx <- requireNamespace("writexl", quietly = TRUE) && requireNamespace("readxl", quietly = TRUE)
  research <- .CSO_PROJECT_KINDS$research$vendor
  sets <- list(research = research, `official-stats` = .CSO_PROJECT_KINDS$`official-stats`$vendor,
               # The set of v0.22.0 to v0.25.0, which older projects have.
               before = setdiff(research, c("dw_review.R", "dw_publish.R")))
  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  for (s in names(sets)) for (mode in c("producer", "reviewer")) {
    W <- withr::local_tempdir()
    spec <- file.path(W, "spec.rds"); driver <- file.path(W, "driver.R")
    saveRDS(list(src = src, files = sets[[s]], mode = mode, dir = normalizePath(W, winslash = "/"), xlsx = xlsx), spec)
    writeLines(.deps_use_driver, driver)
    out <- suppressWarnings(system2(rscript, c("--no-init-file", shQuote(driver), shQuote(spec)), stdout = TRUE, stderr = TRUE))
    res <- grep("^(raw|save|use)[a-z ]*\t", out, value = TRUE)
    info <- paste(c(s, mode, out), collapse = "\n")
    expect_length(res, if (xlsx) 10L else 7L)
    expect_true(all(endsWith(res, "\tok")), info = info)
    # Without dw_review.R the list of files read is not kept, and that is said once.
    said <- sum(grepl("the list of the files read is not kept", out, fixed = TRUE))
    expect_identical(said, if (s == "before") 1L else 0L, info = info)
    expect_identical(length(list.files(file.path(W, "records"), "^reads[.]yml$", recursive = TRUE)) > 0L, s != "before", info = info)
  }
})

# A frozen text file, which dw_api_fetch() reads without dw_use(): a
# producer freezes it (nothing goes to the network), a reviewer reads it twice.
.deps_fetch_driver <- '
a <- commandArgs(TRUE); spec <- readRDS(a[1]); d <- spec$dir
for (x in c("raw", "box/raw")) dir.create(file.path(d, x), recursive = TRUE)
rootFolder <- projectFolder <- d; dw_records_dir <- "records"
teamsRawData <- teamsRawDataCanonical <- file.path(d, "raw")
for (f in c("zzz.R", "dw_io.R", "dw_api.R", spec$extra)) source(file.path(spec$src, f))
.dw_http_call <- function(method, url, ...) { cat("call\\t", url, "\\n", sep = ""); url }
.dw_http_text <- function(resp) { force(resp); "one\\ntwo\\n" }
try_ <- function(what, e) cat(what, "\\t", tryCatch(if (identical(e, "one\\ntwo\\n")) "ok" else "another text", error = function(err) gsub("\\n", " ", conditionMessage(err))), "\\n", sep = "")
get_ <- function() dw_api_fetch("http", "note", url = "https://x.org/a.txt")
dw_mode <- "producer"; dw_apis_allowed <- TRUE
try_("freeze", get_())
dw_mode <- "reviewer"; dw_apis_allowed <- FALSE; teamsRawData <- file.path(d, "box/raw")
try_("read", get_())
try_("read again", get_())
'

test_that("a reviewer reads a frozen text file with zzz.R, dw_io.R and dw_api.R alone (#743)", {
  src <- .deps_src()
  rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
  for (extra in list(character(), "dw_review.R")) {
    W <- withr::local_tempdir()
    spec <- file.path(W, "spec.rds"); driver <- file.path(W, "driver.R")
    saveRDS(list(src = src, extra = extra, dir = normalizePath(W, winslash = "/")), spec)
    writeLines(.deps_fetch_driver, driver)
    out <- suppressWarnings(system2(rscript, c("--no-init-file", shQuote(driver), shQuote(spec)), stdout = TRUE, stderr = TRUE))
    info <- paste(c(extra, out), collapse = "\n")
    # One call, by the producer; the reviewer reads the frozen file
    expect_identical(grep("^(call|freeze|read|read again)\t", out, value = TRUE),
                     c("call\thttps://x.org/a.txt", "freeze\tok", "read\tok", "read again\tok"), info = info)
    # Without dw_review.R the list of files read is not kept, and that is said once
    expect_identical(sum(grepl("the list of the files read is not kept", out, fixed = TRUE)),
                     if (length(extra)) 0L else 1L, info = info)
  }
})
