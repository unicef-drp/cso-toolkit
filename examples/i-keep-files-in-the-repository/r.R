# Use case I: keep the files in the repository, and commit their records.
#
# A project says in cso_project.yml that the original of each data file is
# kept in the repository, where Git ignores it, with copies on Teams and Z:.
# A producer placed a small table on Teams by hand: dw_sync_places() copies
# it to the other places and writes its record. The producer reads the table
# and saves an indicator, which goes to the three places in one call. The
# copy on Z: goes missing, and a second synchronisation puts it back. Last,
# dw_commit_manifests() commits the records, and none of the data.
#
# Every root is in a temporary folder, so the script runs offline anywhere;
# it needs git. Run it from the repository root:
#     Rscript examples/i-keep-files-in-the-repository/r.R
# Twins: python.py and stata.do in this folder.

library(csotoolkit)
dw_verbosity(verbose = FALSE)

# 1. The project: its settings say where the originals are kept, and its
#    .gitignore leaves the data out and lets the records in.
root <- tempfile("use_case_i_")
teamsFolder <- teamsFolderCanonical <- file.path(root, "teams")
teamsRawData <- teamsRawDataCanonical <- file.path(teamsFolder, "raw")
teamsWrkData <- teamsWrkDataCanonical <- file.path(teamsFolder, "wrk")
dwZDrive <- file.path(root, "z")
dw_z_available <- TRUE
rootFolder <- file.path(root, "project")
dw_mode <- "producer"
for (d in c(file.path(teamsRawData, "ed"), teamsWrkData, dwZDrive, rootFolder)) dir.create(d, recursive = TRUE)
writeLines(c("schema: cso_project/1",
             "places:",
             "  default: repo",
             "  repo_raw: data/raw",
             "  repo_wrk: data/wrk"), file.path(rootFolder, "cso_project.yml"))
writeLines(c("data/**",
             "!data/**/",
             "!data/**/*.provenance.json",
             ".dw_base/"), file.path(rootFolder, ".gitignore"))
git <- function(...) invisible(system2("git", c("-C", shQuote(rootFolder), ...), stdout = TRUE))
git("init", "-q")
git("config", "user.name", "Producer")
git("config", "user.email", "producer@example.org")
git("add", "-A")
git("commit", "-q", "-m", shQuote("Start the project"))

# 2. A table that the producer placed on Teams by hand. A dry run says what
#    would be done; the call copies the table and writes its record.
writeLines(c("REF_AREA,TARGET", "AAA,90", "BBB,80"), file.path(teamsRawData, "ed/targets.csv"))
plan <- dw_sync_places(file.path(teamsRawData, "ed"), by_hand = "teams", dry_run = TRUE)
before <- file.exists(file.path(rootFolder, "data/raw/ed/targets.csv"))
placed <- dw_sync_places(file.path(teamsRawData, "ed"), by_hand = "teams")
after <- file.exists(file.path(rootFolder, "data/raw/ed/targets.csv"))

# 3. Read the table and save an indicator: one call, three places
targets <- dw_use(file.path(teamsRawData, "ed/targets.csv"))
targets$MET <- c(1, 0)
dw_save(targets, name = "dw_ed_targets.csv", sector = "ed", kind = "wrk", isid = "REF_AREA")
rel <- "wrk/ed/dw_ed_targets.csv"
copies <- c(repo = file.path(rootFolder, "data", rel), teams = file.path(teamsFolder, rel), z = file.path(dwZDrive, rel))
in_places <- names(copies)[file.exists(copies)]
record <- dw_provenance_read(copies[["repo"]])

# 4. The copy on Z: goes missing. Synchronise the folder: it is back, and a
#    second call finds nothing to do.
unlink(copies[["z"]])
again <- dw_sync_places(file.path(teamsWrkData, "ed"))
last <- dw_sync_places(file.path(teamsWrkData, "ed"))

# 5. Commit the records, and none of the data
to_commit <- dw_commit_manifests(dry_run = TRUE)$files
commit <- dw_commit_manifests("Manifests of the first round")
tracked <- git("ls-files", "data")
left <- dw_commit_manifests(dry_run = TRUE)$files

result <- data.frame(
  step = c("dry_run", "copied_by_dry_run", "placed", "placed_record", "copied_to", "in_repository",
           "saved_in", "record_path", "z_missing", "z_back", "then",
           "to_commit", "committed", "data_committed", "left"),
  value = c(plan$status, tolower(before), placed$status, placed$record, placed$made,
            tolower(after), paste(in_places, collapse = " "), record$path,
            again$status, again$made, last$status,
            length(to_commit), length(commit$files),
            sum(!endsWith(tracked, ".provenance.json")), length(left)))
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
