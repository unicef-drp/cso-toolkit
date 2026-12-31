# The copy on Z: of a file that a reviewer's run reproduces (#663).

skip_if_not_installed("digest")
skip_if_not_installed("jsonlite")
skip_if_not_installed("yaml")

DF <- data.frame(ISO3 = c("AAA", "BBB"), V = c(1.5, 2.5), stringsAsFactors = FALSE)

# A deposit made by the producer "alice", with its copies on Z:, and then a
# reviewer's session of "bob". The Teams root has a "(" in its name.
local_z_project <- function(env = parent.frame()) {
	d <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
	teams <- file.path(d, "Teams (CSO)"); z <- file.path(d, "z")
	for (f in c(file.path(teams, c("01/wrk", "01/raw")), z, file.path(d, c("sand/wrk", "sand/raw")))) dir.create(f, recursive = TRUE)
	local_state(dw_mode = "producer", teamsFolder = teams, teamsFolderCanonical = teams,
	            teamsWrkData = file.path(teams, "01/wrk"), teamsWrkDataCanonical = file.path(teams, "01/wrk"),
	            teamsRawData = file.path(teams, "01/raw"), teamsRawDataCanonical = file.path(teams, "01/raw"),
	            dwZDrive = z, dw_z_available = TRUE, .frame = env)
	withr::local_options(dw.verbose = FALSE, dw.debug = FALSE, .local_envir = env)
	withr::local_envvar(USERNAME = "alice", CSO_USER_ID = NA, CSO_RUN_DIR = NA, .local_envir = env)
	assign("dw_records_dir", file.path(d, "records"), envir = globalenv())
	withr::defer(suppressWarnings(rm("dw_records_dir", "dw_fill_z", envir = globalenv())), envir = env)
	suppressMessages(dw_save(DF, file.path(teams, "01/wrk/s1/v 1/x.csv"), isid = "ISO3"))
	Sys.setenv(USERNAME = "bob")
	assign("teamsWrkData", file.path(d, "sand/wrk"), envir = globalenv())
	assign("teamsRawData", file.path(d, "sand/raw"), envir = globalenv())
	assign("dw_mode", "reviewer", envir = globalenv())
	list(dir = d, teams = file.path(teams, "01/wrk/s1/v 1/x.csv"), z = file.path(z, "01/wrk/s1/v 1/x.csv"),
	     mine = file.path(d, "sand/wrk/s1/v 1/x.csv"), review = file.path(d, "records/s1/review.yml"))
}
side <- function(f) paste0(f, ".provenance.json")
bytes <- function(f) readBin(f, "raw", n = file.size(f))
tree <- function(root) { f <- list.files(root, recursive = TRUE, full.names = TRUE); stats::setNames(tools::md5sum(f), f) }
# Save as the reviewer; the codes raised, and the entry of the review file.
review <- function(p, x = DF, ...) {
	codes <- character(0)
	withCallingHandlers(suppressMessages(dw_save(x, p$mine, isid = "ISO3", ...)),
		warning = function(w) { codes <<- c(codes, regmatches(conditionMessage(w), regexpr("REVIEW_[A-Z_]+", conditionMessage(w)))); invokeRestart("muffleWarning") })
	list(codes = codes, z = yaml::read_yaml(p$review)$files[["v 1/x.csv"]]$z, verdict = yaml::read_yaml(p$review)$verdict)
}

test_that("a file that Z: has too: same, and nothing is written there", {
	p <- local_z_project()
	was <- tree(p$dir)[c(p$teams, side(p$teams), p$z, side(p$z))]
	r <- review(p)
	expect_identical(r$codes, character(0))
	expect_identical(r$z, list(status = "same", filled_by = NULL))
	expect_identical(tree(p$dir)[names(was)], was)
})

test_that("a file that is not on Z: is added from the deposit, with a mark in its record", {
	p <- local_z_project()
	unlink(file.path(p$dir, "z/01"), recursive = TRUE)
	was <- tree(file.path(p$dir, "Teams (CSO)"))
	r <- review(p)
	expect_identical(r$codes, "REVIEW_Z_FILLED")
	expect_identical(r$z, list(status = "filled", filled_by = "bob"))
	expect_identical(r$verdict, "reproduces")
	expect_identical(bytes(p$z), bytes(p$teams))
	expect_identical(tree(file.path(p$dir, "Teams (CSO)")), was)
	expect_length(list.files(file.path(p$dir, "z"), pattern = "tmp$", recursive = TRUE), 0)

	new <- jsonlite::read_json(side(p$z)); old <- jsonlite::read_json(side(p$teams))
	m <- new$z_copy
	expect_identical(names(m), c("what", "reason", "copied_by", "copied_at", "dw_mode", "agent", "copied_from", "file", "sha256",
	                             "review", "reviewed_sha256", "code_commit", "run", "method", "written_with"))
	expect_identical(m[c("reason", "copied_by", "dw_mode", "file", "review", "method")],
	                 list(reason = "not found on Z:", copied_by = "bob", dw_mode = "reviewer", file = "01/wrk/s1/v 1/x.csv",
	                      review = "same", method = "dw_save"))
	expect_identical(m$sha256, digest::digest(file = p$z, algo = "sha256"))
	expect_identical(names(m$written_with), c("language", "version", "toolkit"))
	# The producer's fields keep their text.
	new$z_copy <- NULL
	expect_identical(new, old)
	a <- readLines(side(p$teams)); b <- readLines(side(p$z))
	expect_identical(b[seq_len(length(a) - 2)], a[seq_len(length(a) - 2)])

	# A second review: the same entry, from the mark; no code, and nothing
	# written but the report, which says when.
	was <- tree(p$dir)
	r <- review(p)
	expect_identical(r$codes, character(0))
	expect_identical(r$z, list(status = "filled", filled_by = "bob"))
	now <- tree(p$dir)
	left <- function(x) x[!startsWith(names(x), p$mine) & basename(names(x)) != "report_reviewer.md"]
	expect_identical(left(now), left(was))
	expect_identical(dw_verify_z(p$teams, compare = "sha256")$status, "match_sha256")
	expect_identical(dw_verify_z(side(p$teams), compare = "sha256")$status, "match_sha256")
})

test_that("a missing record is added alone; a file with no record anywhere gets the mark only", {
	p <- local_z_project()
	unlink(side(p$z))
	r <- review(p)
	expect_identical(r$codes, "REVIEW_Z_FILLED")
	expect_identical(jsonlite::read_json(side(p$z))$z_copy$reason, "record not found on Z:")
	unlink(c(side(p$teams), p$z, side(p$z)))
	r <- review(p)
	expect_identical(r$z$status, "filled")
	expect_identical(names(jsonlite::read_json(side(p$z))), "z_copy")
	expect_identical(review(p)$z$status, "filled")
})

test_that("another file or record on Z: is reported and never replaced, and the verdict stands", {
	p <- local_z_project()
	writeLines("other", p$z)
	was <- bytes(p$z)
	r <- review(p)
	expect_identical(r$codes, "REVIEW_Z_DIFFERS")
	expect_identical(r$z, list(status = "differs", filled_by = NULL))
	expect_identical(r$verdict, "reproduces")
	expect_identical(bytes(p$z), was)
	# The same file with another record, and a record without its file.
	file.copy(p$teams, p$z, overwrite = TRUE)
	writeLines(sub("alice", "carol", readLines(side(p$z))), side(p$z))
	expect_identical(review(p)$codes, "REVIEW_Z_DIFFERS")
	unlink(p$z)
	expect_identical(review(p)$codes, "REVIEW_Z_DIFFERS")
	expect_false(file.exists(p$z))
})

test_that("nothing is added when the run is told so, Z: is away, or the file is not reproduced", {
	p <- local_z_project()
	unlink(file.path(p$dir, "z/01"), recursive = TRUE)
	r <- review(p, fill_z = "none")
	expect_identical(r$codes, character(0))
	expect_identical(r$z$status, "missing")
	assign("dw_fill_z", "none", envir = globalenv())
	expect_identical(review(p)$z$status, "missing")
	assign("dw_fill_z", "all", envir = globalenv())
	r <- review(p, x = transform(DF, V = V + 1))
	expect_identical(r$z$status, "not checked")
	expect_identical(r$verdict, "differs")
	local_state(dw_z_available = FALSE)
	expect_identical(review(p)$z$status, "not checked")
	local_state(dwZDrive = NA_character_, dw_z_available = NA)
	expect_identical(review(p)$z$status, "no Z:")
	expect_length(list.files(file.path(p$dir, "z"), recursive = TRUE), 0)
	expect_error(review(p, fill_z = "yes"), "Unknown fill_z \"yes\"", fixed = TRUE)
	assign("dw_fill_z", "yes", envir = globalenv())
	expect_error(review(p), "Unknown dw_fill_z \"yes\"", fixed = TRUE)
})

test_that("a copy that fails warns, and the review stands; a deposit that is not its record's is not copied", {
	p <- local_z_project()
	unlink(file.path(p$dir, "z/01"), recursive = TRUE)
	writeLines("a file where the folder should be", file.path(p$dir, "z/01"))
	r <- review(p)
	expect_identical(r$codes, "REVIEW_Z_NOT_FILLED")
	expect_identical(r$z$status, "missing")
	expect_identical(r$verdict, "reproduces")
	unlink(file.path(p$dir, "z/01"))
	# The record says the reviewer's hash, but the file was changed afterwards.
	writeLines("changed by hand", p$teams)
	r <- review(p)
	expect_identical(r$codes, "REVIEW_Z_NOT_FILLED")
	expect_false(file.exists(p$z))
})

test_that("a download that equals the deposit's file is added too, and a producer's save removes the mark", {
	p <- local_z_project()
	site <- file.path(p$dir, "site"); dir.create(site)
	con <- gzfile(file.path(site, "a.csv.gz"), "wb"); writeLines("x,y", con); close(con)
	raw <- file.path(p$dir, "Teams (CSO)/01/raw/src"); dir.create(raw)
	file.copy(file.path(site, "a.csv.gz"), raw)
	assign("dw_url_allowlist", "^file://", envir = globalenv())
	withr::defer(rm("dw_url_allowlist", envir = globalenv()))
	url <- paste0(if (.Platform$OS.type == "windows") "file:///" else "file://", site, "/a.csv.gz")
	r <- NULL
	expect_warning(r <- dw_download_raw(url, "src/a.csv.gz"), "REVIEW_Z_FILLED")
	expect_identical(r[c("same_as_deposit", "z", "z_filled_by")], data.frame(same_as_deposit = TRUE, z = "filled", z_filled_by = "bob"))
	expect_identical(jsonlite::read_json(file.path(p$dir, "z/01/raw/src/a.csv.gz.provenance.json"))$z_copy$method, "dw_download_raw")

	unlink(file.path(p$dir, "z/01/wrk"), recursive = TRUE)
	expect_identical(review(p)$codes, "REVIEW_Z_FILLED")
	assign("dw_mode", "producer", envir = globalenv())
	suppressMessages(dw_save(DF, p$teams, isid = "ISO3", overwrite = TRUE, force = TRUE))
	expect_null(jsonlite::read_json(side(p$z))$z_copy)
	expect_identical(bytes(side(p$z)), bytes(side(p$teams)))
})

test_that("the producer's report says what was saved and where it is, and a report never stops a save", {
	p <- local_z_project()
	dir <- file.path(p$dir, "records/s1")
	e <- yaml::read_yaml(file.path(dir, "produced.yml"))$files[["v 1/x.csv"]]
	expect_identical(c(e$saved_by, e$changed, e$deposit, e$z, e$keys), c("alice", "first deposit", "in place", "in place", "ISO3"))
	expect_identical(e$sha256, digest::digest(file = p$teams, algo = "sha256"))
	x <- readLines(file.path(dir, "report_producer.md"))
	expect_true("**Files:** 1 saved; 1 in place in the deposit and on Z:, 0 not" %in% x)
	# the reviewer's save writes its own report and leaves the producer's
	before <- bytes(file.path(dir, "report_producer.md"))
	review(p)
	expect_true(file.exists(file.path(dir, "report_reviewer.md")))
	expect_identical(bytes(file.path(dir, "report_producer.md")), before)

	# a save outside the working data, and a session with no mode, keep no entry
	assign("dw_mode", "producer", envir = globalenv())
	assign("teamsWrkData", dirname(dirname(dirname(p$teams))), envir = globalenv())
	suppressMessages(dw_save(DF, file.path(p$dir, "Teams (CSO)/01/raw/s9/r.csv")))
	expect_false(dir.exists(file.path(p$dir, "records/s9")))

	# an entry that is not of this format is dropped, and the rest is kept
	f <- file.path(dir, "produced.yml")
	writeLines(c(readLines(f), "  \"odd.csv\":", "    saved_by: \"x\""), f)
	suppressMessages(dw_save(DF, sub("x.csv", "y.csv", p$teams, fixed = TRUE), isid = "ISO3"))
	expect_identical(names(yaml::read_yaml(f)$files), c("v 1/x.csv", "v 1/y.csv"))

	# the folder for records cannot be made: a warning with a code, and the file is saved
	writeLines("a file", file.path(p$dir, "shut"))
	assign("dw_records_dir", file.path(p$dir, "shut"), envir = globalenv())
	dw_warnings(clear = TRUE)
	suppressWarnings(suppressMessages(dw_save(DF, sub("x.csv", "w.csv", p$teams, fixed = TRUE), isid = "ISO3")))
	expect_identical(dw_warnings(clear = TRUE)$code, "REPORT_NOT_WRITTEN")
	expect_true(file.exists(sub("x.csv", "w.csv", p$z, fixed = TRUE)))
})

test_that("a file only read is listed, or added with fill_z all, and a read never stops for it", {
	p <- local_z_project()
	unlink(file.path(p$dir, "z/01"), recursive = TRUE)
	use <- function(...) {
		dw_warnings(clear = TRUE)
		x <- suppressWarnings(suppressMessages(dw_use(p$mine, verify_z = FALSE, ...)))
		expect_identical(nrow(x), 2L)
		dw_warnings(clear = TRUE)$code
	}
	list_file <- file.path(p$dir, "records/s1/reads.yml")
	# a folder for records that cannot be used is said only with a file to list
	assign("dw_records_dir", "records", envir = globalenv())
	expect_identical(use(), "REVIEW_NO_FOLDER")
	expect_length(use(fill_z = "all"), 2L)
	expect_length(use(), 0L)
	unlink(c(p$z, side(p$z)))
	assign("dw_records_dir", file.path(p$dir, "records"), envir = globalenv())
	expect_length(use(), 0L)
	entry <- yaml::read_yaml(list_file)$files[["01/wrk/s1/v 1/x.csv"]]
	expect_identical(entry[c("z", "filled_by", "record", "producer", "publisher")],
	                 list(z = "missing", filled_by = NULL, record = "found", producer = NULL, publisher = NULL))
	expect_match(entry$reviewer, "^bob, ")
	expect_identical(nchar(entry$sha256), 64L)
	expect_false(file.exists(p$z))
	# a staged copy is still a file that the run only reads
	expect_identical(use(stage = TRUE, fill_z = "all"), "REVIEW_Z_FILLED")
	expect_true(file.exists(paste0(p$mine, ".staged.json")))
	mark <- jsonlite::read_json(side(p$z))$z_copy
	expect_identical(mark[c("review", "method", "reviewed_sha256")], list(review = "not reproduced", method = "dw_use", reviewed_sha256 = NULL))
	# for one that the run writes itself, what Z: has is not looked at
	unlink(c(p$mine, paste0(p$mine, ".staged.json"), p$z, side(p$z)))
	expect_identical(review(p, transform(DF, V = V + 1))$z$status, "not checked")
	expect_length(use(fill_z = "all"), 0L)
	expect_false(file.exists(p$z))
	expect_identical(yaml::read_yaml(list_file)$files[["01/wrk/s1/v 1/x.csv"]][c("z", "filled_by", "record")],
	                 list(z = NULL, filled_by = NULL, record = "found"))
	expect_error(dw_use(p$mine, fill_z = "yes"), "Unknown fill_z")
	# the list cannot be written: a code, and the file is read
	unlink(p$mine)
	writeLines("a file", file.path(p$dir, "shut"))
	assign("dw_records_dir", file.path(p$dir, "shut"), envir = globalenv())
	expect_identical(use(), "USE_RECORD_NOT_WRITTEN")
	# the same for a producer's read, which looks at nothing on Z:
	assign("dw_mode", "producer", envir = globalenv())
	expect_identical(use(), "USE_RECORD_NOT_WRITTEN")
	assign("dw_records_dir", file.path(p$dir, "records"), envir = globalenv())
	expect_length(use(), 0L)
	expect_false(file.exists(p$z))
})

# dw_replace_z(), #680. The parity case replace_z compares the answers of the
# three languages for each situation; here, what a user reads and what follows.
# The producer saved a new version while Z: was away: Z: has the old one.
old_on_z <- function(p) {
	r <- jsonlite::read_json(side(p$z)); r$written_at <- "2026-12-01T10:00:00Z"
	writeLines("ISO3,V\nAAA,9", p$z)
	r$sha256 <- digest::digest(file = p$z, algo = "sha256")
	jsonlite::write_json(r, side(p$z), auto_unbox = TRUE, null = "null")
}
said <- function(e) tryCatch({ force(e); "" }, error = conditionMessage)

test_that("dw_replace_z puts the deposit's file on Z:, keeps the old one, and a review and dw_publish then agree", {
	p <- local_z_project()
	old_on_z(p)
	expect_identical(review(p)$codes, "REVIEW_Z_DIFFERS")
	publish <- function() {
		assign("dw_mode", "publisher", envir = globalenv()); on.exit(assign("dw_mode", "reviewer", envir = globalenv()))
		suppressWarnings(suppressMessages(dw_publish(p$teams, "IND", "2026", "s1", verbose = FALSE)))
	}
	expect_match(said(publish()), "PUBLISH_COPIES_DIFFER|different versions")
	was <- c(bytes(p$z), bytes(side(p$z)))
	deposit <- tree(file.path(p$dir, "Teams (CSO)"))
	# The words of the plan, and nothing written.
	expect_message(dw_replace_z(p$mine, dry_run = TRUE, verbose = TRUE), "would be replaced \\(older than the deposit's file\\). Nothing was written")
	expect_identical(c(bytes(p$z), bytes(side(p$z))), was)
	expect_message(x <- dw_replace_z(p$mine, verbose = FALSE), "REVIEW_Z_REPLACED|was replaced with the deposit's file")
	expect_identical(x$status, "replaced")
	expect_identical(bytes(p$z), bytes(p$teams))
	kept <- file.path(dirname(p$z), x$kept_as)
	expect_identical(c(bytes(kept), bytes(side(kept))), was)
	expect_identical(tree(file.path(p$dir, "Teams (CSO)")), deposit)
	m <- jsonlite::read_json(side(p$z))$z_copy
	expect_identical(names(m), c("what", "reason", "copied_by", "copied_at", "dw_mode", "agent", "copied_from", "file", "sha256", "review",
	                             "reviewed_sha256", "code_commit", "run", "method", "written_with", "replaced_sha256", "replaced_at", "kept_as"))
	expect_identical(m[c("copied_by", "review", "method", "kept_as")], list(copied_by = "bob", review = "not reproduced", method = "dw_replace_z", kept_as = x$kept_as))
	r <- review(p)
	expect_identical(list(r$codes, r$z), list(character(0), list(status = "filled", filled_by = "bob")))
	expect_identical(said(publish()), "")
})

test_that("a copy that dw_replace_z cannot keep or make leaves Z: as it was", {
	for (what in c("keep", "make")) {
		p <- local_z_project()
		old_on_z(p)
		was <- c(bytes(p$z), bytes(side(p$z)))
		# A file where the folder of kept copies goes; a folder where the copy is made.
		if (what == "keep") writeLines("x", file.path(dirname(p$z), "_superseded")) else dir.create(paste0(p$z, ".tmp"))
		e <- said(suppressMessages(dw_replace_z(p$teams, verbose = FALSE)))
		expect_match(e, "was not replaced", info = what)
		expect_match(e, "\n Why: .*\n Fix: check that Z: can be written to", info = what)
		expect_identical(c(bytes(p$z), bytes(side(p$z))), was, info = what)
	}
})

test_that("what dw_replace_z refuses says what is wrong and what to do", {
	p <- local_z_project()
	old_on_z(p)
	unlink(side(p$z))
	e <- said(dw_replace_z(p$teams))
	for (s in c("no record that says how old it is", "Teams: [0-9]+ bytes, changed .*, SHA-256 [0-9a-f]{64}, saved ", "Z: [0-9]+ bytes, changed ", "no_record = TRUE")) expect_match(e, s)
	expect_match(said(dw_replace_z(p$teams, TRUE)), "no_record = TRUE")
	expect_match(said(dw_replace_z(p$teams, norecord = TRUE)), "Unknown argument: norecord")
	expect_match(said(dw_replace_z(c(p$teams, p$teams))), "one file")
	expect_match(said(dw_replace_z(dirname(p$teams))), "is a folder")
	expect_match(said(dw_replace_z(file.path(p$dir, "x.csv"))), "no place in the deposit")
	assign("dw_mode", "producer", envir = globalenv())
	expect_match(said(dw_replace_z(p$teams, no_record = TRUE)), "Only a reviewer's session does this, and this one is a producer's")
	expect_false(file.exists(file.path(dirname(p$z), "_superseded")))
})
