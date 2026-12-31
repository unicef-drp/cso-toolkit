# A producer's clone "a", a Teams folder and a Z: folder, for the tests of the
# fetches and downloads in a project that sets `places`.
.fetch_clone <- function(places = TRUE, mode = "producer", .frame = parent.frame()) {
  skip_if_not(nzchar(Sys.which("git")), "git not on PATH")
  d <- gsub("\\", "/", local_tempdir(.frame = .frame), fixed = TRUE)
  for (x in c("a/01/raw", "a/01/wrk", "box", "teams/raw", "teams/wrk", "z/raw")) dir.create(file.path(d, x), recursive = TRUE)
  system2("git", c("-C", shQuote(file.path(d, "a")), "init", "-q"))
  writeLines(c("schema: cso_project/1", if (places) c("places:", "  default: repo", "  repo_raw: 01/raw", "  repo_wrk: 01/wrk")),
             file.path(d, "a/cso_project.yml"))
  writeLines(c("01/**", "!01/**/", "!01/**/*.provenance.json", ".dw_base/"), file.path(d, "a/.gitignore"))
  local_state(rootFolder = file.path(d, "a"), dw_mode = mode, dw_apis_allowed = mode == "producer",
              teamsFolder = file.path(d, "teams"), teamsFolderCanonical = file.path(d, "teams"),
              teamsRawData = file.path(d, if (mode == "producer") "teams/raw" else "box"), teamsRawDataCanonical = file.path(d, "teams/raw"),
              teamsWrkData = file.path(d, "teams/wrk"), teamsWrkDataCanonical = file.path(d, "teams/wrk"),
              dwZDrive = file.path(d, "z"), dw_z_available = TRUE, .frame = .frame)
  dw_warnings(clear = TRUE)
  do.call(on.exit, list(quote(dw_warnings(clear = TRUE)), add = TRUE), envir = .frame)
  d
}
