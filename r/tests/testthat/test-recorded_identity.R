# The name the toolkit records (#261): the identity a user chose, else the
# login; and written_with, what wrote each file (#600). The login still
# selects the user's block of user_config.yml. Mirror:
# python/tests/test_recorded_identity.py.

LOGIN <- "zq_login"
ID <- "Data team"

# The profile's global USERNAME, put back afterwards.
local_username <- function(value, .frame = parent.frame()) {
  old <- get0("USERNAME", envir = globalenv(), inherits = FALSE)
  put <- function(x) if (is.null(x)) suppressWarnings(rm("USERNAME", envir = globalenv())) else
    assign("USERNAME", x, envir = globalenv())
  put(value)
  withr::defer(put(old), envir = .frame)
}

test_that("the recorded name is the identity when one is set, else the login", {
  withr::local_envvar(USERNAME = LOGIN, CSO_USER_ID = NA)
  expect_identical(dw_current_user(), LOGIN)
  withr::local_envvar(CSO_USER_ID = paste0("  ", ID, " "))
  expect_identical(dw_current_user(), ID)
  expect_identical(.dw_login(), LOGIN)
  withr::local_envvar(CSO_USER_ID = "   ")
  expect_identical(dw_current_user(), LOGIN)
})

# Everything the toolkit writes that records a user, in one folder.
write_everything <- function(d) {
  suppressMessages({
    dw_save(data.frame(a = 1:2), path = file.path(d, "x.csv"), overwrite = TRUE)
    src <- file.path(d, "src.csv"); writeLines(c("a", "1"), src)
    .write_remote_provenance("https://example.org/src.csv", src)
    utils::write.csv(data.frame(c = c("AFG", "ALB"), y = 2020:2021, i = "X", v = 1:2), file.path(d, "r.csv"), row.names = FALSE)
    dir.create(file.path(d, "reports"))
    dw_generate_markdown_report(file.path(d, "r.csv"), "c", "y", "i", "v", output_path = file.path(d, "reports"))
    dir.create(file.path(d, "profile")); dir.create(file.path(d, "scripts"))
    dw_profile_create("proj-x", output_path = file.path(d, "profile"))
    dw_create_sector_script("Nutrition", "nt", base_dir = file.path(d, "scripts"))
    dir.create(file.path(d, "proj")); dir.create(file.path(d, "proj", ".git"))
    dw_set_collaboration("multi-producer", root = file.path(d, "proj"), baseline = FALSE)
  })
  files <- list.files(d, recursive = TRUE, all.files = TRUE, full.names = TRUE)
  stats::setNames(lapply(files, function(f) paste(readLines(f, warn = FALSE), collapse = "\n")), basename(files))
}

test_that("with an identity set, no file the toolkit writes holds the login", {
  d <- withr::local_tempdir()
  local_state(dw_mode = NULL, dw_collaboration_model = "single-producer", dw_project_file = NULL)
  withr::local_envvar(USERNAME = LOGIN, CSO_USER_ID = ID)
  text <- write_everything(d)
  expect_gt(length(text), 6L)
  for (f in names(text)) expect_no_match(text[[f]], LOGIN, fixed = TRUE, label = f)
  expect_identical(jsonlite::fromJSON(text[["x.csv.provenance.json"]])$user, ID)
  expect_identical(jsonlite::fromJSON(text[["src.csv.provenance.json"]])$fetched_by, ID)
})

test_that("without one, the same files record the login as before", {
  d <- withr::local_tempdir()
  local_state(dw_mode = NULL, dw_collaboration_model = "single-producer", dw_project_file = NULL)
  withr::local_envvar(USERNAME = LOGIN, CSO_USER_ID = NA)
  text <- write_everything(d)
  expect_identical(jsonlite::fromJSON(text[["x.csv.provenance.json"]])$user, LOGIN)
  expect_identical(jsonlite::fromJSON(text[["src.csv.provenance.json"]])$fetched_by, LOGIN)
  expect_gt(sum(grepl(LOGIN, unlist(text), fixed = TRUE)), 3L)
})

test_that("a run records the identity, and the profile's USERNAME without one", {
  local_username("from_profile")
  withr::local_envvar(USERNAME = LOGIN, CSO_USER_ID = ID)
  expect_identical(.dw_run_user(), ID)
  withr::local_envvar(CSO_USER_ID = NA)
  expect_identical(.dw_run_user(), "from_profile")
  rm("USERNAME", envir = globalenv())
  expect_identical(.dw_run_user(), LOGIN)
})

test_that("every sidecar says what wrote the file", {
  d <- withr::local_tempdir()
  local_state(dw_mode = NULL)
  p <- file.path(d, "x.csv")
  suppressMessages(dw_save(data.frame(a = 1), path = p, overwrite = TRUE))
  .write_remote_provenance("https://example.org/x.csv", p2 <- file.path(d, "x.csv"))
  want <- list(language = "R", version = as.character(getRversion()), toolkit = dw_toolkit_version())
  expect_identical(jsonlite::read_json(paste0(p2, ".provenance.json"))$written_with, want)
  suppressMessages(dw_save(data.frame(a = 1), path = p, overwrite = TRUE))
  expect_identical(jsonlite::read_json(paste0(p, ".provenance.json"))$written_with, want)
  expect_identical(dw_provenance_read(p)$written_with, want)
})

test_that("setting the identity in a multi-producer project takes one takeover save", {
  d <- withr::local_tempdir()
  local_state(dw_mode = NULL, dw_collaboration_model = "multi-producer",
              dw_session_start = "2000-01-01T00:00:00+0000")
  p <- file.path(d, "x.csv")
  save <- function(v, ...) suppressMessages(dw_save(data.frame(a = v), path = p, overwrite = TRUE, ...))
  withr::local_envvar(USERNAME = LOGIN, CSO_USER_ID = NA)
  save(1)
  withr::local_envvar(CSO_USER_ID = ID)
  expect_error(save(2), "takeover = TRUE", fixed = TRUE)
  save(2, takeover = TRUE)
  expect_identical(jsonlite::read_json(paste0(p, ".provenance.json"))$takeover$user, ID)
  expect_no_error(save(3))
})

test_that("the generated profile finds the block by the login and copies dw_user_id", {
  home <- withr::local_tempdir()
  dir.create(file.path(home, ".config"))
  writeLines(c("other:", "  dw_mode: producer", "  dw_user_id: Not mine",
               paste0(LOGIN, ":"), "  dw_mode: reviewer", paste0("  dw_user_id: \"  ", ID, " \""),
               "dw_user_id: Top level"), file.path(home, ".config", "user_config.yml"))
  suppressMessages(dw_profile_create("proj-x", output_path = home, include_z_drive_check = FALSE))
  run <- function(...) {
    withr::local_envvar(USERNAME = LOGIN, USERPROFILE = home, HOME = home, ...)
    withr::local_dir(home)
    local_username(NULL)
    local_state(dw_mode = NULL, dw_apis_allowed = NULL)
    env <- new.env(parent = globalenv())
    utils::capture.output(suppressMessages(suppressWarnings(
      try(sys.source(file.path(home, "profile_proj-x.R"), envir = env), silent = TRUE))))
    list(mode = env$dw_mode, user = dw_current_user())
  }
  expect_identical(run(CSO_USER_ID = NA), list(mode = "reviewer", user = ID))
  expect_identical(run(CSO_USER_ID = "Set by hand")$user, "Set by hand")
})
