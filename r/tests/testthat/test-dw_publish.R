# Regression tests for dw_publish() (#15 STUB).
#
# v0.4.0 ships dw_publish as a dry-run-only stub.  Tests exercise:
#   - Reviewer-mode lockout (raises BEFORE any I/O)
#   - Argument validation (empty/missing path | indicator | vintage |
#     sector)
#   - Path-must-exist check
#   - Endpoint allowlist
#   - Dry-run payload shape (sha256, bytes, toolkit version, mode flags)
#   - Live submission (dry_run = FALSE) hard-stop with the envelope
#     pointer to issue #15

test_that("dw_publish reviewer-mode lockout raises BEFORE any I/O", {
  local_state(dw_mode = "reviewer")
  err <- tryCatch(
    dw_publish(path = "/nonexistent/should_not_be_read.csv",
               indicator = "U5MR", vintage = "2025", sector = "hva"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_publish")
  expect_match(conditionMessage(err), "Reviewer mode")
})

test_that("dw_publish raises envelope when required arguments are empty", {
  local_state(dw_mode = "producer")
  d <- local_tempdir()
  p <- file.path(d, "x.csv")
  writeLines("a\n1\n", p)
  err <- tryCatch(
    dw_publish(path = p, indicator = "", vintage = "2025", sector = "hva"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_publish")
  expect_match(conditionMessage(err), "indicator")
})

test_that("dw_publish raises envelope when a required argument is OMITTED (Copilot #22.1)", {
  local_state(dw_mode = "producer")
  d <- local_tempdir()
  p <- file.path(d, "x.csv")
  writeLines("a\n1\n", p)
  # Omit `indicator` entirely.  Without the match.call() fix in #22.1
  # base R raises "argument 'indicator' is missing" before the
  # envelope, so this asserts we get the cso-toolkit envelope shape.
  err <- tryCatch(
    dw_publish(path = p, vintage = "2025", sector = "hva"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_publish")
  expect_match(conditionMessage(err), "indicator")
})

test_that("dw_publish raises envelope on length-pathological arguments (Copilot #22.1)", {
  local_state(dw_mode = "producer")
  d <- local_tempdir()
  p <- file.path(d, "x.csv")
  writeLines("a\n1\n", p)
  # Length-2 character vector
  err <- tryCatch(
    dw_publish(path = p,
               indicator = c("U5MR", "NMR"),
               vintage = "2025", sector = "hva"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_publish")
  expect_match(conditionMessage(err), "single strings|length 1")
})

test_that("dw_publish raises envelope when path is missing on disk", {
  local_state(dw_mode = "producer")
  err <- tryCatch(
    dw_publish(path = "/nonexistent/path/no_such_file.csv",
               indicator = "U5MR", vintage = "2025", sector = "hva"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_publish")
  expect_match(conditionMessage(err), "not found|EXISTING")
})

test_that("dw_publish raises envelope on unsupported endpoint", {
  local_state(dw_mode = "producer")
  d <- local_tempdir()
  p <- file.path(d, "x.csv")
  writeLines("a\n1\n", p)
  err <- tryCatch(
    dw_publish(path = p, indicator = "U5MR", vintage = "2025",
               sector = "hva", endpoint = "not_a_real_endpoint"),
    error = identity
  )
  expect_s3_class(err, "error")
  expect_envelope(err, function_name = "dw_publish")
  expect_match(conditionMessage(err), "endpoint")
})

test_that("dw_publish dry_run = TRUE returns a validated payload", {
  local_state(dw_mode = "producer")
  d <- local_tempdir()
  p <- file.path(d, "dw_hva_u5mr.csv")
  writeLines("REF_AREA,OBS_VALUE\nBFA,72\n", p)

  expect_warning(out <- dw_publish(path = p, indicator = "U5MR",
                                   vintage = "2025", sector = "hva"),
                 class = "PUBLISH_NOT_CHECKED")
  expect_type(out, "list")
  expect_setequal(names(out),
                  c("submission_id", "status", "response_body", "idempotent",
                    "decision", "codes", "report"))
  expect_identical(out$status, "dry_run")
  expect_true(is.na(out$submission_id))
  expect_true(is.na(out$idempotent))
  # Payload echoes the call site
  body <- out$response_body
  expect_identical(body$indicator, "U5MR")
  expect_identical(body$vintage,   "2025")
  expect_identical(body$sector,    "hva")
  expect_identical(body$endpoint,  "helix")
  expect_identical(body$toolkit,   "0.22.0")
  # bytes and sha256 describe the file itself
  expect_equal(body$bytes, file.size(p))
  expect_identical(body$sha256, digest::digest(file = p, algo = "sha256"))
})

quietly <- function(expr) suppressWarnings(suppressMessages(expr))

test_that("only a publisher session may submit, and the submission is not there yet", {
	x <- publish_project()
	send <- function() dw_publish(x$teams, "U5MR", "2025", "hva", dry_run = FALSE)
	local_state(dw_mode = "producer")
	expect_error(quietly(send()), class = "NETWORK_NOT_ALLOWED")
	local_state(dw_mode = "publisher")
	err <- tryCatch(quietly(send()), error = identity)
	expect_envelope(err, function_name = "dw_publish")
	expect_match(conditionMessage(err), "Live submission not yet implemented.*issues/15")
	expect_true(file.exists(x$record))
})

# The check of the two places (#604)

publish_as <- function(x, mode = "publisher", path = x$teams) {
	assign("dw_mode", mode, envir = .GlobalEnv)
	quietly(dw_publish(path, "U5MR", "2025", "hva", verbose = FALSE))
}
stopped <- function(x, code, text) {
	err <- tryCatch(publish_as(x), error = identity)
	expect_s3_class(err, code)
	expect_match(conditionMessage(err), text, fixed = TRUE)
	kept <- jsonlite::read_json(x$record)
	expect_identical(kept$decision, "stopped")
	expect_true(code %in% unlist(kept$codes))
	expect_true(any(grepl(paste0("**Decision:** stopped: ", unlist(kept$codes)[1]), readLines(x$report), fixed = TRUE)))
	# A producer sees the same as warnings, and the dry run goes on
	assign("dw_mode", "producer", envir = .GlobalEnv)
	if (file.exists(x$teams)) {
		expect_warning(out <- suppressMessages(dw_publish(x$teams, "U5MR", "2025", "hva")), class = code)
		expect_identical(out$status, "dry_run")
		expect_identical(out$codes, unlist(kept$codes))
	}
}

test_that("a file in both places with its record is ready, and the record and report are kept", {
	x <- publish_project()
	out <- publish_as(x)
	expect_identical(out$decision, "ready")
	expect_identical(out$codes, character(0))
	expect_identical(normalizePath(out$report), normalizePath(x$report))
	kept <- jsonlite::read_json(x$record)
	expect_identical(kept$file, "sub/x.csv")
	expect_identical(kept$same, "yes")
	expect_identical(kept$record_describes_file, "yes")
	expect_identical(kept$review, "no review found")
	expect_identical(kept$sha256, digest::digest(file = x$teams, algo = "sha256"))
	report <- readLines(x$report)
	expect_true("**Decision:** ready" %in% report)
	expect_true("**Script rerun:** no (the check reads the two places)" %in% report)
	expect_identical(report[length(report)], "Nothing.")
	# The same answer by the path on Z: and by the path in the project
	expect_identical(publish_as(x, path = x$z)$decision, "ready")
	assign("teamsWrkData", file.path(x$dir, "sand/wrk"), envir = .GlobalEnv)
	expect_identical(publish_as(x, path = file.path(x$dir, "sand/wrk/s1/sub/x.csv"))$response_body$sha256, kept$sha256)
	# No data and no record is written in the two places
	expect_length(list.files(file.path(x$dir, "teams"), recursive = TRUE), 2)
	expect_length(list.files(file.path(x$dir, "z"), recursive = TRUE), 2)
})

test_that("the mark of a copy a review added does not count as a difference", {
	x <- publish_project()
	side <- paste0(x$z, ".provenance.json")
	rec <- jsonlite::read_json(side)
	rec$z_copy <- list(what = "copied", dw_mode = "reviewer")
	writeLines(jsonlite::toJSON(rec, auto_unbox = TRUE, null = "null", digits = NA), side)
	expect_identical(publish_as(x)$decision, "ready")
	rec$user <- "someone else"
	writeLines(jsonlite::toJSON(rec, auto_unbox = TRUE, null = "null", digits = NA), side)
	stopped(x, "PUBLISH_COPIES_DIFFER", "different records of s1/sub/x.csv")
})

test_that("what is missing or different stops a publisher and warns a producer", {
	x <- publish_project(); unlink(x$z)
	stopped(x, "PUBLISH_FILE_MISSING", "s1/sub/x.csv is not on Z:")
	x <- publish_project(); unlink(x$teams)
	stopped(x, "PUBLISH_FILE_MISSING", "s1/sub/x.csv is not in the deposit")
	x <- publish_project(); unlink(paste0(x$z, ".provenance.json"))
	stopped(x, "PUBLISH_RECORD_MISSING", "the record of s1/sub/x.csv is not on Z:")
	x <- publish_project(); writeLines("changed", x$z)
	stopped(x, "PUBLISH_COPIES_DIFFER", "different versions of s1/sub/x.csv")
	x <- publish_project(); assign("dw_z_available", FALSE, envir = .GlobalEnv)
	stopped(x, "PUBLISH_NOT_CHECKED", "Z: cannot be reached")
	x <- publish_project(); unlink(c(x$z, paste0(x$z, ".provenance.json")))
	err <- tryCatch(publish_as(x), error = identity)
	expect_s3_class(err, "PUBLISH_FILE_MISSING")   # the first one stops, and names both
	expect_match(conditionMessage(err), "is not on Z:; the record of", fixed = TRUE)
})

test_that("a project whose profile names no Z: is checked in the deposit only", {
	x <- publish_project()
	rm("dwZDrive", "dw_z_available", envir = .GlobalEnv)
	out <- publish_as(x)
	expect_identical(out$decision, "ready")
	expect_true(any(grepl("| found | found | no Z: | no Z: | no Z: |", readLines(out$report), fixed = TRUE)))
	# A profile that names one which is not connected is another matter
	assign("network_root", "Z:/", envir = .GlobalEnv)
	expect_error(publish_as(x), class = "PUBLISH_NOT_CHECKED")
	rm("network_root", envir = .GlobalEnv)
})

test_that("the report names the review of this version of the file", {
	x <- publish_project()
	skip_if_not_installed("yaml")
	sha <- digest::digest(file = x$teams, algo = "sha256")
	yml <- function(s) writeLines(c("files:", '  "sub/x.csv":', '    status: "match"', '    producer: "p"', '    reviewer: "r"',
		"    deposited:", paste0('      sha256: "', s, '"'), "      rows: 1"), file.path(dirname(x$report), "review.yml"))
	dir.create(dirname(x$report), recursive = TRUE, showWarnings = FALSE)
	st <- csotoolkit:::.dw_review_statuses[1]
	yml(sha); f <- file.path(dirname(x$report), "review.yml")
	writeLines(sub('"match"', paste0('"', st, '"'), readLines(f)), f)
	expect_true(paste0("- sub/x.csv: ", st, ", by r") %in% readLines(publish_as(x)$report))
	writeLines(sub(sha, strrep("0", 64), readLines(f)), f)
	expect_true("- sub/x.csv: of another version, by r" %in% readLines(publish_as(x)$report))
})

test_that("a file that is not the one its record describes stops, also when both places have it", {
	x <- publish_project()
	for (f in c(x$teams, x$z)) writeLines(c("v", "9"), f)
	stopped(x, "PUBLISH_RECORD_DIFFERS", "s1/sub/x.csv is not the file its record describes")
	expect_true("## Records that do not describe their file" %in% readLines(x$report))
})

test_that("an Office file is told by its name", {
	expect_true(all(.dw_publish_office(c("a.xlsx", "a.XLSM", "a.docx", "a.pptx", "a.xls"))))
	expect_false(any(.dw_publish_office(c("a.csv", "a.xlsx.csv", "xlsx"))))
})

test_that("a publisher writes no data and reaches no network, and an unknown mode stops", {
	x <- publish_project()
	local_state(dw_mode = "publisher")
	expect_identical(quietly(dw_use(x$teams))$v, 1L)
	expect_error(quietly(dw_save(data.frame(v = 2), file.path(x$dir, "n.csv"))), class = "WRITE_NOT_ALLOWED")
	expect_false(file.exists(file.path(x$dir, "n.csv")))
	expect_error(quietly(dw_download_raw("https://example.org/a.zip", "a.zip")), class = "WRITE_NOT_ALLOWED")
	expect_error(quietly(dw_api_fetch("wb", fetch_key = "none", indicator = "X")), "Publisher mode")
	expect_error(quietly(dw_api_fetch("wb", fetch_key = "none", indicator = "X", overwrite = TRUE)), class = "WRITE_NOT_ALLOWED")
	expect_error(dw_require_no_api(), "Publisher|publisher")
	assign("dw_mode", "reviewr", envir = .GlobalEnv)
	for (f in list(function() dw_use(x$teams), function() dw_save(data.frame(v = 2), file.path(x$dir, "n.csv")),
	               function() dw_stage(x$teams), function() dw_publish(x$teams, "a", "b", "c"),
	               function() dw_api_fetch("wb", fetch_key = "none", indicator = "X"))) {
		expect_error(quietly(f()), "Unknown dw_mode \"reviewr\"", fixed = TRUE)
	}
	expect_false(file.exists(file.path(x$dir, "n.csv")))
})
