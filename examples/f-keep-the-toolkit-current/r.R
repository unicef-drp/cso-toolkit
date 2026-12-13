# Use case F: keep the vendored toolkit current.
#
# A project vendors a copy of the toolkit at one release. Later the
# producer checks which release the copy is, sees what the next release
# changes, previews the update, and applies it.
#
# The toolkit source is this repository's own checkout, read at two of its
# release tags, and the project is a temporary folder, so the script runs
# offline. It needs git and the tags v0.14.0 and v0.15.0 (a shallow clone
# has no tags: run `git fetch --tags`). Run it from the repository root:
#     Rscript examples/f-keep-the-toolkit-current/r.R
# Twin: python.py in this folder (Stata has no vendoring commands).

library(csotoolkit)
dw_verbosity(verbose = FALSE)
toolkit <- normalizePath(".", winslash = "/")

# 1. A research project that vendors the toolkit at v0.14.0, in its first
#    commit
project <- file.path(tempfile("use_case_f_"), "xx-research")
create_research_project(project, "single-producer", vendor = TRUE,
                        toolkit_source = toolkit, toolkit_version = "v0.14.0",
                        git = TRUE)
git <- function(...) system2("git", c("-C", project, "-c", "user.name=example",
                                      "-c", "user.email=example@example.org",
                                      "-c", "core.autocrlf=false", ...))
git("add", "-A")
git("commit", "--quiet", "-m", shQuote("Start the project"))
dwFunct <- file.path(project, "00_functions")
# Updating the vendored copy is a producer's decision: what a producer's
# profile sets
dw_mode <- "producer"
dw_apis_allowed <- TRUE

# 2. Which release is the copy, and is it behind v0.15.0?
status <- cso_toolkit_check(target_version = "v0.15.0")

# 3. What v0.15.0 changes in the vendored files
changes <- cso_toolkit_diff("v0.15.0", toolkit_source = toolkit)

# 4. Preview the update: the branch, the files and the commit it would make
plan <- cso_toolkit_update("v0.15.0", dry_run = TRUE, toolkit_source = toolkit)

# 5. Apply it by hand, without a branch or a commit
pulled <- cso_toolkit_pull("v0.15.0", confirm = FALSE, toolkit_source = toolkit)
after <- cso_toolkit_check(target_version = "v0.15.0")

# 6. A second sync to the same release has nothing to do
again <- cso_toolkit_sync("v0.15.0", confirm = FALSE, toolkit_source = toolkit)

result <- data.frame(
  step = c("pinned_before", "behind_target", "files_that_change", "update_from",
           "update_to", "files_updated", "pinned_after", "behind_after",
           "second_sync", "running_version_matches_package"),
  value = c(status$pinned_version, tolower(status$behind_target),
            sum(changes$status == "changed"), plan$from, plan$to,
            sum(pulled$action == "updated"), after$pinned_version,
            tolower(after$behind_target),
            if (is.null(again)) "nothing to do" else "changed",
            tolower(dw_toolkit_version() == as.character(packageVersion("csotoolkit")))))
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
