# Use case D: start a project.
#
# Scaffold a new official-statistics project (it comes with a profile),
# add a sector script and audit the scripts for reads and writes that
# bypass the toolkit. An existing repository gets a profile and a sector
# script on their own, and the profile is checked against the toolkit's
# rules. A research project is scaffolded like an official-statistics one.
#
# Everything is written in a temporary folder and nothing is installed, so
# the script runs offline anywhere. Run it from the repository root:
#     Rscript examples/d-start-a-project/r.R
# Twin: python.py in this folder (Stata has no scaffolding commands).

library(csotoolkit)
dw_verbosity(verbose = FALSE)
root <- tempfile("use_case_d_")
dir.create(root)

# 1. A new official-statistics project with one producer, and a sector
#    script laid out as in DW-Production
project <- file.path(root, "xx-indicators")
made <- create_official_stats_project(project, "single-producer",
                                      title = "Example indicators pipeline")
script <- create_dw_sector_script("Example sector", "xx", project_root = project)

# 2. Audit the sector's scripts for reads and writes that bypass the toolkit
codes <- dirname(script)
audit <- dw_test_scripts(codes)

# 3. A script that reads a file directly is flagged
writeLines("x <- read.csv(\"inputs/a.csv\")", file.path(codes, "quick.R"))
audit_after <- dw_test_scripts(codes)

# 4. An existing repository: a profile and a generic sector script, then a
#    check of the profile against the toolkit's rules
existing <- file.path(root, "existing-repo")
dir.create(existing)
profile <- dw_profile_create("existing-repo", project_title = "An existing repository",
                          output_path = existing)
dw_create_sector_script("Example sector", "xx", base_dir = existing)
review_existing <- dw_profile_review(profile, verbose = FALSE)

# 5. A research project is scaffolded the same way
research <- file.path(root, "xx-research")
made_research <- create_research_project(research, "single-producer",
                                         title = "Example research project")

result <- data.frame(
  step = c("project_scaffolded", "collaboration", "violations_before",
           "violations_after", "flagged_file", "profile_failures",
           "research_scaffolded"),
  value = c(tolower(all(made$status == "written")),
            dw_collaboration(root = project),
            nrow(audit), nrow(audit_after),
            tools::file_path_sans_ext(basename(audit_after$file[1])),
            sum(review_existing$status == "fail"),
            tolower(all(made_research$status == "written"))))
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
