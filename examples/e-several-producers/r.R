# Use case E: work with several producers.
#
# A project switches from one producer to several. From then on dw_save()
# guards each output: it refuses to replace a file that was changed outside
# dw_save() (or written by another producer since this session started),
# until the producer has looked and says so with `takeover = TRUE`, which
# the new provenance sidecar records.
#
# The project is a temporary folder, so the script runs offline anywhere.
# Run it from the repository root:
#     Rscript examples/e-several-producers/r.R
# Twins: python.py and stata.do in this folder.

library(csotoolkit)
dw_verbosity(verbose = FALSE)

# 1. A project folder; the session's root points at it
rootFolder <- tempfile("use_case_e_")
dir.create(file.path(rootFolder, "output"), recursive = TRUE)
before <- dw_collaboration(root = rootFolder)

# 2. Two producers from now on. Each is recorded under a name: the login, or
#    the one in CSO_USER_ID, which the profile sets from dw_user_id
old_id <- Sys.getenv("CSO_USER_ID", unset = NA)
Sys.setenv(CSO_USER_ID = "alice")
producer <- dw_current_user()
dw_set_collaboration("multi-producer", root = rootFolder, members = c("alice", "bob"))
after <- dw_collaboration(root = rootFolder, reload = TRUE)

# 3. A first write, then a change made by hand outside dw_save()
out <- file.path(rootFolder, "output", "totals.csv")
dw_save(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 2)), path = out)
cat("CCC,3\n", file = out, append = TRUE)

# 4. The next write is refused: nobody recorded that change
refused <- tryCatch({
  dw_save(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 5)), path = out,
          overwrite = TRUE)
  FALSE
}, error = function(e) grepl("out-of-band change", conditionMessage(e)))

# 5. After checking the file, the producer takes it over; the sidecar says so
dw_save(data.frame(REF_AREA = c("AAA", "BBB"), OBS_VALUE = c(1, 5)), path = out,
        overwrite = TRUE, takeover = TRUE)
sidecar <- dw_provenance_read(out)

result <- data.frame(
  step = c("model_before", "model_after", "out_of_band_write_refused",
           "takeover_recorded", "takeover_overrode", "sidecar_collaboration",
           "producer_name", "sidecar_user"),
  value = c(before, after, tolower(refused),
            tolower(!is.null(sidecar$takeover)),
            paste(unlist(sidecar$takeover$overrode), collapse = ","),
            sidecar$collaboration, producer, sidecar$user))
if (is.na(old_id)) Sys.unsetenv("CSO_USER_ID") else Sys.setenv(CSO_USER_ID = old_id)
print(result)
if (nzchar(Sys.getenv("CSO_EXAMPLE_RESULT"))) {
  write.csv(result, Sys.getenv("CSO_EXAMPLE_RESULT"), row.names = FALSE)
}
