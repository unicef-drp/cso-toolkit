# Use case G: describe and publish outputs.
#
# Before outputs leave the project: a markdown report for each output file
# (its countries, years and values), a list of the API fetches the outputs
# were built from, a check that a remote input's address is on the
# allowlist, and a dry run of the publication, which checks that the deposit
# and Z: hold the same file and record, and returns the submission it would
# send without contacting anything.
#
# The outputs and fetches are made-up files in a temporary folder, so the
# script runs offline anywhere. Run it from the repository root:
#     Rscript examples/g-describe-and-publish/r.R
# Twin: python.py in this folder. There is no Stata twin yet.

library(csotoolkit)
fixtures <- Sys.getenv("CSO_FIXTURES", "conformance/fixtures")
dw_verbosity(verbose = FALSE)

# 1. A producer session with two outputs and two frozen API fetches
root <- tempfile("use_case_g_")
outputs <- file.path(root, "outputs")
dir.create(outputs, recursive = TRUE)
file.copy(file.path(fixtures, "report_input.csv"), file.path(outputs, "dw_xx_education.csv"))
file.copy(file.path(fixtures, "use_cases", "national.csv"), file.path(outputs, "dw_xx_example.csv"))
teamsFolderCanonical <- file.path(root, "teams")
teamsRawData <- teamsRawDataCanonical <- file.path(teamsFolderCanonical, "raw")
teamsWrkData <- teamsWrkDataCanonical <- file.path(teamsFolderCanonical, "wrk")
dwZDrive <- file.path(root, "z")
dw_z_available <- TRUE
for (d in c(file.path(teamsWrkData, "xx"), dwZDrive)) dir.create(d, recursive = TRUE)
for (api in c("wb", "unsd_sdg")) {
  dir.create(file.path(teamsRawData, "_apis", api), recursive = TRUE)
  write.csv(data.frame(REF_AREA = "AAA", value = 1),
            file.path(teamsRawData, "_apis", api, paste0(api, "_example.csv")),
            row.names = FALSE)
}
dw_mode <- "producer"

# 2. A report for one output, then one for every output in the folder
dw_generate_markdown_report(file.path(outputs, "dw_xx_example.csv"),
                         country_column = "REF_AREA", year_column = "TIME_PERIOD",
                         indicator_column = "INDICATOR", value_column = "OBS_VALUE",
                         output_path = file.path(root, "report"))
dw_process_all_csv_files(outputs, country_column = "REF_AREA", year_column = "TIME_PERIOD",
                      indicator_column = "INDICATOR", value_column = "OBS_VALUE",
                      output_path = file.path(root, "reports"))
reports <- sort(list.files(file.path(root, "reports"), pattern = "\\.md$"))

# 3. The API fetches the outputs were built from
caches <- dw_api_inventory()

# 4. Remote inputs are read only from allowed addresses
allowed <- function(url) any(vapply(dw_default_unicef_allowlist(), grepl, TRUE, x = url))
unicef_url <- "https://raw.githubusercontent.com/unicef-drp/example/main/data.csv"
other_url <- "https://example.org/data.csv"

# 5. The producer's save puts the file and its record in the deposit and on
#    Z:, where a publication looks for them. Then a dry run: nothing is sent.
file <- file.path(teamsWrkData, "xx", "dw_xx_example.csv")
dw_save(dw_use(file.path(outputs, "dw_xx_example.csv")), file,
        isid = c("REF_AREA", "TIME_PERIOD", "INDICATOR"))
sub <- dw_publish(path = file, indicator = "XX_EXAMPLE", vintage = "2026", sector = "xx")

# 6. R only for now (#462): the indicator register says what each published
#    code is. Start one from the toolkit's template, which registers
#    XX_EXAMPLE in the example sector xx: it reads with no finding, even with
#    strict = TRUE, and its generated tables are already up to date, so a
#    write changes nothing.
meta <- file.path(root, "metadata")
dir.create(meta)
file.copy(list.files("templates/metadata", full.names = TRUE), meta, recursive = TRUE)
register <- dw_indicator_register(meta, strict = TRUE)
stopifnot(nrow(register$findings) == 0, "XX_EXAMPLE" %in% register$register$indicator,
          length(dw_indicator_register(meta, write = TRUE)$written) == 0)
# A sector's deep dives can start from RDM (#500). With the example deep dive
# taken away, a seed writes it again from the RDM extract in reference/, and
# the register still reads with no finding: the seed copies every value the
# register compares with RDM.
file.remove(file.path(meta, "register", "xx", "XX_EXAMPLE.yml"))
seeded <- dw_indicator_register_seed("xx", meta)
stopifnot(identical(seeded$written, "register/xx/XX_EXAMPLE.yml"),
          nrow(dw_indicator_register(meta, write = TRUE, strict = TRUE)$findings) == 0)

result <- data.frame(
  step = c("report_written", "reports", "caches", "apis", "unicef_url_allowed",
           "other_url_allowed", "publish_status", "payload_hash_is_the_file",
           "payload_indicator"),
  value = c(tolower(file.exists(file.path(root, "report", "dw_xx_example.md"))),
            paste(reports, collapse = ","), nrow(caches),
            paste(sort(unique(caches$api)), collapse = ","),
            tolower(allowed(unicef_url)), tolower(allowed(other_url)),
            sub$status,
            tolower(sub$response_body$sha256 == digest::digest(file = file, algo = "sha256")),
            sub$response_body$indicator))
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
