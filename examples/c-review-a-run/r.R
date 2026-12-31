# Use case C: review someone's run.
#
# A producer has deposited two input files and an output on Teams, with a
# copy on Z:. A reviewer copies the inputs into a local folder, checks them
# against the deposit, replaces an old copy of the output on Z:, takes a
# copy of the output into the sandbox, reruns the step, and compares the rerun with the producer's
# output: the inputs recorded in the two provenance sidecars, then the
# values.
#
# The deposit is the made-up one in conformance/fixtures/deposit/, and every
# folder is temporary, so the script runs offline anywhere. Run it from the
# repository root:
#     Rscript examples/c-review-a-run/r.R
# Twins: python.py and stata.do in this folder.

library(csotoolkit)
fixtures <- Sys.getenv("CSO_FIXTURES", "conformance/fixtures")
dw_verbosity(verbose = FALSE)

# The step under review: one row per country, the sum of its input values
the_step <- function(files) {
  rows <- do.call(rbind, lapply(files, read.csv))
  out <- aggregate(Value ~ Country, data = rows, FUN = sum)
  names(out) <- c("REF_AREA", "OBS_VALUE")
  out
}

# 1. The folders: Teams (the deposit), its Z: copy, and the reviewer's
#    sandbox and local input folder
root <- tempfile("use_case_c_")
teams <- file.path(root, "teams")
sandbox <- file.path(root, "sandbox")
local_inputs <- file.path(root, "local", "inputs")
dir.create(teams, recursive = TRUE)
dir.create(sandbox)
file.copy(file.path(fixtures, "deposit", "teams", "inputs"), teams, recursive = TRUE)
dwZDrive <- file.path(root, "z")
dir.create(dwZDrive)
dw_z_available <- TRUE
teamsFolderCanonical <- teamsRawDataCanonical <- teamsWrkDataCanonical <- teams

# 2. What the producer did: ran the step on the deposited inputs and saved
#    the output with the inputs it used in its provenance sidecar. The first
#    time one input was missing; the second time Z: was not connected, which
#    dw_save() warns about, so Z: still has the first output.
dw_mode <- "producer"
teamsFolder <- teamsRawData <- teamsWrkData <- teams
deposited <- list.files(file.path(teams, "inputs"), pattern = "_20[0-9]{2}\\.csv$",
                        recursive = TRUE, full.names = TRUE)
producer_inputs <- data.frame(
  file = sub(paste0(file.path(teams, "inputs"), "/"), "", deposited, fixed = TRUE),
  sha256 = vapply(deposited, digest::digest, "", file = TRUE, algo = "sha256"),
  row.names = NULL)
dw_save(the_step(deposited[1]), path = file.path(teams, "out", "totals.csv"),
        metadata = list(inputs = producer_inputs[1, ]))
Sys.sleep(1.1)  # the records have the time to the second
dw_z_available <- FALSE
suppressWarnings(
  dw_save(the_step(deposited), path = file.path(teams, "out", "totals.csv"),
          metadata = list(inputs = producer_inputs), overwrite = TRUE, force = TRUE))
dw_z_available <- TRUE

# 3. The reviewer's session: reads canonical folders, writes to the sandbox
dw_mode <- "reviewer"
teamsFolder <- teamsRawData <- teamsWrkData <- sandbox
# A reviewer never calls a live API: the guard stops the session first
live_api_refused <- inherits(try(dw_require_no_api(context = "xx/live_fetch"), silent = TRUE),
                             "try-error")

# 4. Copy the inputs from the deposit, then check them against it
manifest <- dw_fetch_inputs(local_root = local_inputs, rel_dir = "inputs",
                            pattern = "_20[0-9]{2}\\.csv$", teams_root = teams)
check <- dw_check_deposit(file.path(local_inputs, manifest$file),
                          local_root = local_inputs, rel_dir = "inputs",
                          teams_root = teams)

# 5. Z: has the producer's first output: replace it with the deposit's file.
#    Then a copy of the output in the sandbox, checked against Z:
canonical_out <- file.path(teams, "out", "totals.csv")
old_copy <- dw_replace_z(canonical_out)
staged <- dw_stage(canonical_out)

# 6. Rerun the step on the local inputs and save it in the sandbox, under
#    its own name so it does not replace the staged copy
rerun <- dw_save(the_step(file.path(local_inputs, manifest$file)),
                 path = file.path(sandbox, "out", "totals_rerun.csv"),
                 metadata = list(inputs = manifest[, c("file", "sha256")]))

# 7. Same inputs? Same values? The two files are read here and passed as
#    data frames: given a sandbox path, a reviewer's dw_use() reads the
#    canonical copy first.
previous <- dw_provenance_read(canonical_out)
inputs <- dw_provenance_diff(previous, rerun)
cmp <- dw_compare(read.csv(rerun), read.csv(staged), by = "REF_AREA",
                  numeric_value_cols = "OBS_VALUE")
profile <- dw_profile_diff(cmp, by = "REF_AREA", numeric_value_cols = "OBS_VALUE")

# 8. R only for now (#462): log the rerun and compare it with the deposit, as
#    a sector conductor does, keeping the records a project conductor gives
#    its verdict from. The project profile creates the records; here the
#    script does. dw_log_compare() reads the rerun where it is, so its path
#    can be passed.
dw_created_files <- character(0)
dw_output_records <- list()
dw_compare_log <- list()
dw_repro_problems <- list()
dw_log_output(rerun)
dw_log_compare(rerun, canonical_out, by = "REF_AREA", numeric_value_cols = "OBS_VALUE")
stopifnot(length(dw_compare_log) == 1, length(dw_repro_problems) == 0)

# 9. R only for now (#462): the same rerun with dw_run(), one function for
#    every level of a pipeline. A run plan in the repository root lists the
#    rerun as a step, and the output dw_run() compares with the deposit
#    (its relative `reference` is taken from the canonical root). Inside the
#    step, dw_run_indicators() and dw_run_scope() give the run's selection:
#    here the whole sector, so no codes. "plan" lists what would run;
#    the call without it runs it and gives the verdict.
projectFolder <- file.path(root, "repo")
dir.create(file.path(projectFolder, "code"), recursive = TRUE)
writeLines(c(
  "sectors:",
  "  xx:",
  "    steps: [code/xx_rerun.R]",
  "    compare:",
  "      - {output: out/totals_run.csv, reference: out/totals.csv, by: [REF_AREA], numeric_value_cols: [OBS_VALUE]}"),
  file.path(projectFolder, "run_plan.yml"))
writeLines(c(
  "step_scope <- dw_run_scope()",
  "stopifnot(is.null(dw_run_indicators()))",
  "dw_save(the_step(file.path(local_inputs, manifest$file)),",
  "        path = file.path(dw_root(\"wrk\"), \"out\", \"totals_run.csv\"))"),
  file.path(projectFolder, "code", "xx_rerun.R"))
planned <- dw_run(action = "plan")
run <- dw_run(on_error = "continue", log_file = FALSE, quit_on_failure = FALSE)
stopifnot(nrow(planned) == 2, identical(run$verdict, "clean"), identical(step_scope$sector, "xx"))

result <- data.frame(
  step = c("live_api_refused", "inputs_fetched", "inputs_match_deposit", "staged_in_sandbox",
           "old_copy_on_z", "inputs_status", "inputs_changed", "rows_in_rerun", "added",
           "removed", "changed"),
  value = c(tolower(live_api_refused), nrow(manifest), tolower(all(check$ok)),
            tolower(startsWith(normalizePath(staged), normalizePath(sandbox))),
            old_copy$status, inputs$status, tolower(isTRUE(inputs$inputs_changed)),
            cmp$summary$current_rows, cmp$summary$added, cmp$summary$removed,
            cmp$summary$changed))
print(result)
cat(profile$text, sep = "\n")
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
