# Use case A: produce an indicator file.
#
# A producer reads a frozen API download and an earlier input, checks the
# keys, joins them, saves the result to the canonical working-data folder
# (which writes the provenance sidecar and copies the file to Z:), compares
# it with the previous vintage and checks the Z: copy.
#
# Everything happens in a temporary folder that stands in for the Teams
# folders and the Z: drive, so the script runs offline anywhere. Run it from
# the repository root:
#     Rscript examples/a-produce-an-indicator/r.R
# Twins: python.py and stata.do in this folder.

library(csotoolkit)
fixtures <- Sys.getenv("CSO_FIXTURES", "conformance/fixtures")

# 1. The session: a producer, quiet, with every root in a temporary folder
dw_verbosity(verbose = FALSE)
root <- tempfile("use_case_a_")
teamsFolder <- teamsFolderCanonical <- file.path(root, "teams")
teamsRawData <- teamsRawDataCanonical <- file.path(teamsFolder, "raw")
teamsWrkData <- teamsWrkDataCanonical <- file.path(teamsFolder, "wrk")
dwZDrive <- file.path(root, "z")
dw_z_available <- TRUE
dw_mode <- "producer"
for (d in c(teamsFolder, dwZDrive)) dir.create(d, recursive = TRUE)
dw_mkdir(teamsFolder, "wrk")

# On a Windows laptop the network share behind Z: is mapped once, from the
# letter and share in user_config.yml. Here only a dry run, with the letter
# and share given, so nothing is mapped and no config is read.
if (.Platform$OS.type == "windows") {
  dw_map_drive(letter = "Y:", unc = "\\\\host\\share", dryrun = TRUE, force = TRUE)
}

# 2. Where things go
stopifnot(dw_root("wrk") == teamsWrkData)
out_path <- dw_resolve_path(name = "dw_xx_example.csv", sector = "xx", kind = "wrk")

# 3. The inputs: an API download already frozen (dw_api_fetch() put
#    it there, with its Z: copy), and a country list
for (side in c(teamsFolder, dwZDrive)) {
  dw_mkdir(side, "raw/_apis/wb")
  file.copy(file.path(fixtures, "compare_current.csv"),
            file.path(side, "raw", "_apis", "wb", "wb_example.csv"))
}
obs <- suppressWarnings(dw_api_fetch("wb", fetch_key = "wb_example"))
coded <- dw_warnings()$code   # this copy was put there by hand: it has no record
# A script that only uses the copy reads it with dw_use_fetch(), which never
# calls the API, and stops with the name of the script that fetches when there is none
again <- suppressWarnings(dw_use_fetch("wb", fetch_key = "wb_example", script = "01_fetch.R"))
stopifnot(identical(again, obs))
names_tbl <- read.csv(file.path(fixtures, "merge_right.csv"))

# 4. Check the keys, then join (one name per country)
dw_isid(obs, keys = c("REF_AREA", "TIME_PERIOD"), where = "API download")
joined <- dw_merge(obs, names_tbl, by = "REF_AREA", how = "1:1")

# 5. Save: the sidecar is written and the file is copied to Z:
saved <- dw_save(joined, name = "dw_xx_example.csv", sector = "xx", kind = "wrk",
                 isid = c("REF_AREA", "TIME_PERIOD"),
                 metadata = list(title = "Example indicator", vintage = "2026-12"))

# 6. Compare with the previous vintage
previous <- read.csv(file.path(fixtures, "compare_reference.csv"))
cmp <- dw_compare(dw_use(name = "dw_xx_example.csv", sector = "xx", kind = "wrk"),
                  previous, by = c("REF_AREA", "TIME_PERIOD"),
                  value_cols = "OBS_VALUE", numeric_value_cols = "OBS_VALUE")

# 7. Is the Z: copy the same file?
z <- dw_verify_z(saved, compare = "sha256")

result <- data.frame(
  step = c("saved_where_resolved", "canonical", "rows_saved", "sidecar",
           "added", "removed", "changed", "z_status", "coded_warnings"),
  value = c(tolower(normalizePath(saved) == normalizePath(out_path)),
            tolower(dw_is_canonical(saved)), nrow(joined),
            tolower(file.exists(paste0(saved, ".provenance.json"))),
            cmp$summary$added, cmp$summary$removed, cmp$summary$changed,
            z$status, paste(coded, collapse = ",")))
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
