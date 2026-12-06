# Tests for v0.4.5 standalone-source pipe binding
# Issue: https://github.com/unicef-drp/cso-toolkit/issues/46

test_that("`%>%` is bound after the installed package loads (no-op gate path)", {
  # In the installed-package context, NAMESPACE's
  # importFrom(magrittr, "%>%") wins and the local fallback gate is a
  # no-op. Verify the pipe is available either way.
  expect_true(exists("%>%", mode = "function", envir = asNamespace("csotoolkit"),
                     inherits = TRUE))
  # And it's functionally identical to magrittr's pipe
  pipe <- get("%>%", envir = asNamespace("csotoolkit"), inherits = TRUE)
  expect_identical(pipe, magrittr::`%>%`)
})

# The source-time guard itself, read from each file that has one, so a
# change to the guard in the source is what these tests check. The R/
# sources are not installed, so under R CMD check these skip.
pipe_guards <- function() {
  src <- testthat::test_path("..", "..", "R")
  files <- file.path(src, c("aggregate_data.R", "aggregate_data_v2.R"))
  skip_if_not(all(file.exists(files)), "the R/ sources are not available (installed package)")
  out <- list()
  for (f in files) {
    for (e in as.list(parse(f, keep.source = FALSE))) {
      if (is.call(e) && identical(e[[1]], as.name("if")) &&
          grepl('exists("%>%"', paste(deparse(e[[2]]), collapse = ""), fixed = TRUE)) {
        out[[basename(f)]] <- e
      }
    }
  }
  expect_named(out, basename(files), ignore.order = TRUE)
  out
}

# An environment with no pipe in scope, where the guard's own helper
# (.cso_require) resolves.
pipe_free_env <- function() {
  parent <- new.env(parent = baseenv())
  parent$.cso_require <- get(".cso_require", envir = asNamespace("csotoolkit"))
  new.env(parent = parent)
}

test_that("each source-time guard defines `%>%` when none is in scope", {
  for (nm in names(g <- pipe_guards())) {
    env <- pipe_free_env()
    eval(g[[nm]], envir = env)
    expect_true(exists("%>%", envir = env, inherits = FALSE),
                info = paste(nm, "should define a local `%>%` when not in scope"))
    expect_identical(env$`%>%`, magrittr::`%>%`, info = nm)
  }
})

test_that("each source-time guard leaves an existing `%>%` alone", {
  for (nm in names(g <- pipe_guards())) {
    env <- pipe_free_env()
    env$`%>%` <- function(lhs, rhs) "sentinel"
    eval(g[[nm]], envir = env)
    expect_identical(env$`%>%`("x", "y"), "sentinel",
                     info = paste(nm, "must not overwrite an existing `%>%` binding"))
  }
})
