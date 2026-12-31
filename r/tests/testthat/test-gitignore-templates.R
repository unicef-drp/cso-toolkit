# The two .gitignore templates under templates/gitignore/ share blocks
# (data and cache formats, secrets and personal configuration, language
# noise, OS and editors). People copy a single file, so each template stays
# complete, and this test keeps the shared blocks identical: a block whose
# header ends in "[shared]" must exist in both files with the same rules in
# the same order (order matters for `!` re-includes).
#
# The templates live at the repository root, outside the R package. The test
# looks for them via CSO_TOOLKIT_ROOT, then GITHUB_WORKSPACE (set on GitHub
# Actions), then by walking up from the working directory (devtools::test()
# and R CMD check run under ./r both reach the root that way). Off CI it
# skips when the templates cannot be found; on CI it fails instead.

gitignore_templates_dir <- function() {
  rel <- file.path("templates", "gitignore")
  candidates <- c(Sys.getenv("CSO_TOOLKIT_ROOT"), Sys.getenv("GITHUB_WORKSPACE"))
  candidates <- candidates[nzchar(candidates)]
  dir <- normalizePath(getwd(), winslash = "/", mustWork = FALSE)
  for (i in seq_len(10)) {
    candidates <- c(candidates, dir)
    parent <- dirname(dir)
    if (identical(parent, dir)) break
    dir <- parent
  }
  for (root in candidates) {
    p <- file.path(root, rel)
    if (file.exists(file.path(p, "research-project.gitignore")) &&
        file.exists(file.path(p, "official-stats.gitignore"))) {
      return(p)
    }
  }
  NULL
}

# A block starts at a header line such as
#   "# ---- 5. Secrets and personal configuration [shared] -----"
# and runs to the next header. Returns a named list, block title (number and
# trailing dashes stripped) -> its rule lines (comments and blanks dropped).
gitignore_blocks <- function(path) {
  lines <- sub("[[:space:]]+$", "", readLines(path, warn = FALSE))
  starts <- which(grepl("^# ---- ", lines))
  titles <- sub("^# ---- ([0-9]+\\.[[:space:]]*)?", "", lines[starts])
  titles <- sub("[[:space:]]*-*$", "", titles)
  ends <- c(starts[-1] - 1L, length(lines))
  blocks <- lapply(seq_along(starts), function(i) {
    body <- if (ends[i] > starts[i]) lines[(starts[i] + 1L):ends[i]] else character()
    body[nzchar(body) & !startsWith(body, "#")]
  })
  names(blocks) <- titles
  blocks
}

find_templates_or_skip <- function() {
  dir <- gitignore_templates_dir()
  if (is.null(dir)) {
    if (identical(Sys.getenv("CI"), "true")) {
      stop("templates/gitignore/ not found from the test directory on CI; ",
           "set CSO_TOOLKIT_ROOT to the repository root.")
    }
    skip("templates/gitignore/ not found (set CSO_TOOLKIT_ROOT to the repository root)")
  }
  dir
}

test_that("the [shared] blocks of the two .gitignore templates are identical", {
  dir <- find_templates_or_skip()
  research <- gitignore_blocks(file.path(dir, "research-project.gitignore"))
  official <- gitignore_blocks(file.path(dir, "official-stats.gitignore"))

  shared_r <- grep("\\[shared\\]$", names(research), value = TRUE)
  shared_o <- grep("\\[shared\\]$", names(official), value = TRUE)

  # Data and cache formats, secrets, language noise, OS and editors.
  expect_gte(length(shared_r), 4L)
  expect_setequal(shared_o, shared_r)
  expect_equal(anyDuplicated(shared_r), 0L)
  expect_equal(anyDuplicated(shared_o), 0L)

  for (title in intersect(shared_r, shared_o)) {
    expect_gt(length(research[[title]]), 0L)
    expect_identical(
      official[[title]], research[[title]],
      label = sprintf("official-stats block '%s'", title),
      expected.label = "the research-project copy"
    )
  }
})

test_that("the embargo and release-record rules stay in official-stats only", {
  dir <- find_templates_or_skip()
  official <- unlist(gitignore_blocks(file.path(dir, "official-stats.gitignore")),
                     use.names = FALSE)
  research <- unlist(gitignore_blocks(file.path(dir, "research-project.gitignore")),
                     use.names = FALSE)

  embargo <- c("**/output/**", "**/outputs/**", "**/results/**", "**/wrk/**",
               "**/013_wrkdata/**")
  release <- c("releases/**", "!releases/**/", "!releases/**/output_manifest.*",
               "!releases/**/*.provenance.json")
  expect_true(all(embargo %in% official))
  expect_true(all(release %in% official))
  expect_false(any(c(embargo, release) %in% research))
  # The raw-data stage of the deposit layout keeps only its provenance.
  rawdata <- c("**/011_rawdata/**", "!**/011_rawdata/**/", "!**/011_rawdata/**/*.provenance.json")
  expect_true(all(rawdata %in% official))
  expect_false(any(rawdata %in% research))

  # The release record is re-included after the embargo, or block 1 would
  # swallow sidecars kept in an output/ sub-folder of a release.
  expect_gt(max(match(release, official)), max(match(embargo, official)))
  expect_gt(match("releases/**", official), max(match(embargo, official)))
})

# The switch of a private repository: three commented lines in block 1. Off, git
# ignores the sidecars of the work data; on, it tracks them and still ignores
# the data, and the files a read or a fetch kept in _superseded with their
# sidecars. Asked of git itself.
test_that("work-data sidecars are ignored until a private repository says otherwise", {
  skip_if(!nzchar(Sys.which("git")), "git not installed")
  dir <- find_templates_or_skip()
  lines <- readLines(file.path(dir, "official-stats.gitignore"), warn = FALSE)
  switch_lines <- c("# !**/013_wrkdata/**/", "# !**/013_wrkdata/**/*.provenance.json",
                    "# **/013_wrkdata/**/_superseded/**")
  expect_identical(sum(lines %in% switch_lines), 3L)

  root <- withr::local_tempdir()
  system2("git", c("init", "-q", shQuote(root)), stdout = TRUE, stderr = TRUE)
  ignored <- function(path) {
    st <- attr(suppressWarnings(system2("git", c("-C", shQuote(root), "check-ignore", "-q", "--no-index", path),
                                        stdout = TRUE, stderr = TRUE)), "status")
    is.null(st) || identical(as.integer(st), 0L)
  }
  wrk <- "01_dw_prep/013_wrkdata/ed/"
  sidecars <- paste0(wrk, c("dw_ed.csv", "output/final/dw_ed.csv"), ".provenance.json")
  data <- c(paste0(wrk, c("dw_ed.csv", "dw_ed.csv.gz", "dw_ed.xlsx", "dw_ed.dta", "notes.json", "output/dw_ed.csv",
                          "_superseded/dw_ed__x.csv", "_superseded/dw_ed__x.csv.provenance.json")),
            "01_dw_prep/011_rawdata/ed/x.csv", "01_dw_prep/011_rawdata/ed/x.xlsx",
            ".dw_base/base.json", "02_other/output/t.csv.provenance.json")

  writeLines(lines, file.path(root, ".gitignore"))
  for (f in c(sidecars, data)) expect_true(ignored(f), info = paste("off:", f))

  on <- lines %in% switch_lines
  lines[on] <- sub("^# ", "", lines[on])
  writeLines(lines, file.path(root, ".gitignore"))
  for (f in sidecars) expect_false(ignored(f), info = paste("on:", f))
  for (f in data) expect_true(ignored(f), info = paste("on:", f))
})
