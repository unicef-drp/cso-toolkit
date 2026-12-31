# Use case H: bring in the files a source publishes.
#
# A source publishes its files at web addresses. A producer downloads one,
# then the whole list of an edition: each file is checked before it is
# saved under the raw data folder, with a record of the download beside it
# and a copy on Z:, and the list leaves a manifest beside the records of
# the runs. Later the source corrects a file: the download stops, because
# a file that is there is never replaced unless asked, and goes through
# once the producer names the file. One of the files is a zip: its files
# are extracted beside it, each with a record. Last, a reviewer downloads
# the same list into a sandbox, to check that the deposit still holds what
# the source publishes.
#
# The "site" is a folder of made-up files read through file:// addresses,
# and every root is in a temporary folder, so the script runs offline
# anywhere. Run it from the repository root:
#     Rscript examples/h-download-source-files/r.R
# Twins: python.py and stata.do in this folder.

library(csotoolkit)
fixtures <- Sys.getenv("CSO_FIXTURES", "conformance/fixtures")
dw_verbosity(verbose = FALSE)

# 1. The session: a producer, with every root in a temporary folder. The
#    profile lists the sites downloads may come from, and says where the
#    records of the runs are kept.
root <- tempfile("use_case_h_")
teamsFolder <- teamsFolderCanonical <- file.path(root, "teams")
teamsRawData <- teamsRawDataCanonical <- file.path(teamsFolder, "raw")
dwZDrive <- file.path(root, "z")
dw_z_available <- TRUE
projectFolder <- file.path(root, "project")
dw_records_dir <- "records"
dw_mode <- "producer"
for (d in c(teamsRawData, dwZDrive, projectFolder)) dir.create(d, recursive = TRUE)
site <- gsub("\\\\", "/", normalizePath(file.path(fixtures, "download")))
site <- paste0("file://", if (!startsWith(site, "/")) "/", site)
dw_url_allowlist <- "^file://"

# 2. One file: checked, saved as published, recorded
first <- dw_download_raw(paste0(site, "/population.csv.gz"),
                         "census/2024/population.csv.gz", vintage = "2024")

# 3. The files of the edition, from a list. The file that is already there
#    is found the same and kept; the manifest says what was done with each.
edition <- data.frame(
  key = c("population", "codes"),
  url = paste0(site, c("/population.csv.gz", "/codes.zip")),
  rel_path = c("census/2024/population.csv.gz", "census/2024/codes.zip"))
got <- dw_download_files(edition, sector = "census", vintage = "2024")
manifest <- jsonlite::read_json(attr(got, "record"))
record <- dw_provenance_read(file.path(teamsRawData, "census/2024/population.csv.gz"))
downloads <- nrow(record$metadata$downloads)

# 4. The source corrects the population file. The download stops: nothing
#    is replaced until the producer has looked and names the file.
edition$url[1] <- paste0(site, "/population_corrected.csv.gz")
stopped <- tryCatch({
  dw_download_files(edition, sector = "census", vintage = "2024")
  FALSE
}, error = function(e) grepl("is different from the file already in", conditionMessage(e)))
kept <- unname(tools::md5sum(file.path(teamsRawData, "census/2024/population.csv.gz"))) ==
  unname(tools::md5sum(file.path(fixtures, "download", "population.csv.gz")))
again <- dw_download_files(edition, sector = "census", vintage = "2024", overwrite = "population")
record <- dw_provenance_read(file.path(teamsRawData, "census/2024/population.csv.gz"))
last <- utils::tail(record$metadata$downloads, 1)

# 5. The codes come in a zip. Its files go to a folder beside it, each with a
#    record that names the zip, and are read as any other file.
unzipped <- dw_unzip("census/2024/codes.zip", files = "codes.csv")
codes <- dw_use(unzipped$path)
from_zip <- dw_provenance_read(unzipped$path)$metadata$zip

# 6. A reviewer checks the deposit against the source: the files go to the
#    reviewer's sandbox, never to the deposit, and each says whether it
#    equals the deposit's file.
dw_mode <- "reviewer"
teamsRawData <- file.path(root, "sandbox", "raw")
check <- dw_download_files(edition, sector = "census", vintage = "2024")

result <- data.frame(
  step = c("first_status", "list_status", "manifest_files", "z_copy", "downloads_recorded",
           "corrected_stops", "file_kept", "replaced_status", "replaced_file_recorded",
           "unzipped", "codes_read", "from_zip",
           "reviewer_status", "same_as_deposit", "manifests"),
  value = c(first$status, paste(got$status, collapse = ","), length(manifest$files),
            tolower(file.exists(file.path(dwZDrive, "raw/census/2024/codes.zip"))),
            downloads, tolower(stopped), tolower(kept), paste(again$status, collapse = ","),
            tolower(identical(last$replaced_sha256, first$sha256)),
            paste(unzipped$file, unzipped$status), nrow(codes), from_zip,
            paste(check$status, collapse = ","),
            paste(tolower(check$same_as_deposit), collapse = ","),
            length(list.files(file.path(projectFolder, "records/census/runs")))))
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
