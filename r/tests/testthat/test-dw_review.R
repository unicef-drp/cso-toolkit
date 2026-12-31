# The reviewer's check of dw_save(): the file just written, against the
# deposited file of the same place, and the review file that keeps the result.

skip_if_not_installed("digest")
skip_if_not_installed("jsonlite")
skip_if_not_installed("yaml")

DF <- data.frame(REF_AREA = c("AAA", "BBB", "CCC"), TIME_PERIOD = 2020L, OBS_VALUE = c(1.5, 2.5, 3.5),
                 stringsAsFactors = FALSE)
KEYS <- c("REF_AREA", "TIME_PERIOD")

# A project with a sandbox, a deposit and a folder for review files. The
# deposit is filled by `deposit()`, as the user "alice"; the reviewer is "bob".
local_review_project <- function(review_dir = "review", env = parent.frame()) {
	root <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
	sandbox <- file.path(root, "sandbox"); canon <- file.path(root, "deposit")
	dir.create(sandbox); dir.create(canon)
	local_state(dw_mode = "reviewer", teamsWrkData = sandbox, teamsWrkDataCanonical = canon, .frame = env)
	withr::local_options(dw.verbose = FALSE, dw.debug = FALSE, .local_envir = env)
	withr::local_envvar(USERNAME = "bob", .local_envir = env)
	had <- vapply(c("projectFolder", "dw_records_dir"), exists, logical(1), envir = globalenv(), inherits = FALSE)
	old <- mget(names(had)[had], envir = globalenv())
	withr::defer({
		rm(list = intersect(names(had), ls(globalenv(), all.names = TRUE)), envir = globalenv())
		for (n in names(old)) assign(n, old[[n]], envir = globalenv())
	}, envir = env)
	assign("projectFolder", root, envir = globalenv())
	if (!is.null(review_dir)) assign("dw_records_dir", review_dir, envir = globalenv())
	list(root = root, sandbox = sandbox, canon = canon, review = file.path(root, "review"))
}

# Put a file into the deposit with its provenance record, as a producer's
# dw_save() leaves it: written to a folder that is nobody's sandbox, then moved.
deposit <- function(p, x, rel, isid = KEYS, user = "alice") {
	dest <- file.path(p$canon, rel)
	dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
	withr::with_envvar(c(USERNAME = user), withr::with_options(list(dw.verbose = FALSE), {
		mode <- get("dw_mode", envir = globalenv())
		assign("dw_mode", "producer", envir = globalenv())
		on.exit(assign("dw_mode", mode, envir = globalenv()), add = TRUE)
		tmp <- file.path(p$root, "made", basename(rel))
		dir.create(dirname(tmp), showWarnings = FALSE)
		suppressMessages(dw_save(x, tmp, isid = isid, overwrite = TRUE, force = TRUE, allow_canonical_write = TRUE))
		file.copy(c(tmp, paste0(tmp, ".provenance.json")), c(dest, paste0(dest, ".provenance.json")), overwrite = TRUE)
	}))
	invisible(dest)
}
save_as_reviewer <- function(p, x, rel, ...) suppressMessages(dw_save(x, file.path(p$sandbox, rel), ...))
review_of <- function(p, folder) yaml::read_yaml(file.path(p$review, folder, "review.yml"))
sha <- function(f) digest::digest(file = f, algo = "sha256")

test_that("the reviewer's report says what the review file says, and when", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	deposit(p, DF, "gn/b.csv")
	deposit(p, DF, "gn/later.csv")
	deposit(p, DF, "gn/v1/old.csv")
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	save_as_reviewer(p, transform(DF, OBS_VALUE = OBS_VALUE + 1), "gn/b.csv", isid = KEYS)
	save_as_reviewer(p, DF, "gn/new.csv", isid = KEYS)
	at <- max(vapply(review_of(p, "gn")$files[c("a.csv", "b.csv")], function(e) e$deposited$at, ""))
	x <- readLines(file.path(p$review, "gn", "report_reviewer.md"))
	expect_match(x[4], "^> - [*][*]Reviewed by:[*][*] bob, [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")
	expect_identical(x[-4], c(
		"# Reviewer's report: gn", "",
		paste0("> - **Produced by:** alice, ", at),
		"> - **Mode:** reviewer", "",
		"**Verdict:** differs", "",
		"**Copies on Z:** the project names no Z:", "",
		"| File | Result | Rows added | Rows removed | Rows changed | In the deposit | On Z: | Added to Z: by |",
		"|---|---|---|---|---|---|---|---|",
		"| a.csv | same |  |  |  | yes | no Z: |  |",
		"| b.csv | differs | 0 | 0 | 3 | yes | not checked |  |",
		"| new.csv | not deposited |  |  |  | no | not checked |  |", "",
		"## Not rerun, or not covered", "",
		"- later.csv: in the deposit, not rerun.",
		"- v1: not covered by this review.", "",
		"## Only read, and not complete on Z:", "", "Nothing.", "",
		"## Added to Z:", "", "Nothing.", "",
		"## Not confirmed", "", "Nothing.", "",
		"## For the producer to settle", "",
		"- b.csv: it differs from the deposit; 0 rows added, 0 removed, 3 changed.",
		"- new.csv: it is not in the deposit.", "",
		"## Files read", "", "Nothing."))
})

test_that("the same file as the deposit: same, with the producer and the reviewer", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$verdict, "reproduces")
	expect_identical(names(y$files), "a.csv")
	e <- y$files[["a.csv"]]
	expect_identical(e$status, "same")
	expect_identical(e$producer, "alice")
	expect_identical(e$reviewer, "bob")
	expect_identical(e$deposited$sha256, sha(file.path(p$canon, "gn", "a.csv")))
	expect_identical(e$reviewed$sha256, e$deposited$sha256)
	expect_identical(c(e$deposited$rows, e$reviewed$rows), c(3L, 3L))
	expect_null(e$rows)
	expect_identical(y$not_rerun, list())

	# the file, line by line: the deposit's date only, no path
	expect_match(e$deposited$at, "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")
	sh <- e$deposited$sha256
	expect_identical(readLines(file.path(p$review, "gn", "review.yml")), c(
		"# Review of gn: does a reviewer's run give the deposited files?",
		"# Written by dw_save() in reviewer mode, one entry per file it wrote. Do not edit.",
		"verdict: reproduces",
		"covers:",
		"  - \".\"",
		"not_covered: []",
		"files:",
		"  \"a.csv\":",
		"    status: same",
		"    producer: \"alice\"",
		"    reviewer: \"bob\"",
		sprintf("    deposited: {sha256: \"%s\", rows: 3, at: \"%s\"}", sh, e$deposited$at),
		sprintf("    reviewed: {sha256: \"%s\", rows: 3}", sh),
		"    z: {status: \"no Z:\", filled_by: null}",
		"not_rerun: []"))
	# LF line ends, whatever the system
	bytes <- readBin(file.path(p$review, "gn", "review.yml"), "raw", n = 1e5)
	expect_false(any(bytes == as.raw(13L)))

	# a rerun with the same result leaves the file as it was
	before <- bytes
	Sys.setFileTime(file.path(p$review, "gn", "review.yml"), as.POSIXct("2020-01-01 00:00:00", tz = "UTC"))
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	expect_identical(readBin(file.path(p$review, "gn", "review.yml"), "raw", n = 1e5), before)
	expect_lt(as.numeric(file.mtime(file.path(p$review, "gn", "review.yml"))), as.numeric(as.POSIXct("2021-01-01", tz = "UTC")))
})

test_that("other bytes, same rows: same rows; other rows: differs, with the counts", {
	skip_if_not_installed("data.table")
	skip_if_not_installed("dplyr")
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")

	# another order of rows
	save_as_reviewer(p, DF[c(3, 1, 2), ], "gn/a.csv", isid = KEYS)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_identical(e$status, "same rows")
	expect_false(identical(e$reviewed$sha256, e$deposited$sha256))
	expect_identical(unlist(e$rows), c(added = 0L, removed = 0L, changed = 0L))
	expect_identical(review_of(p, "gn")$verdict, "reproduces")

	# one value changed, one row removed, one added
	new <- rbind(transform(DF[1:2, ], OBS_VALUE = c(1.5, 9)),
	             data.frame(REF_AREA = "DDD", TIME_PERIOD = 2020L, OBS_VALUE = 4.5))
	msgs <- testthat::capture_messages(dw_save(new, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/a.csv DIFFERS from the deposit: 1 rows added, 1 removed, 1 changed (deposited by alice)",
	             fixed = TRUE, all = FALSE)
	y <- review_of(p, "gn")
	expect_identical(y$verdict, "differs")
	expect_identical(y$files[["a.csv"]]$status, "differs")
	expect_identical(unlist(y$files[["a.csv"]]$rows), c(added = 1L, removed = 1L, changed = 1L))
	expect_identical(c(y$files[["a.csv"]]$deposited$rows, y$files[["a.csv"]]$reviewed$rows), c(3L, 3L))

	# the keys of the deposit's record are used when the call gives none
	save_as_reviewer(p, DF[c(2, 3, 1), ], "gn/a.csv")
	expect_identical(review_of(p, "gn")$files[["a.csv"]]$status, "same rows")

	# the same rows with a column more, or a column less: differs, never "same rows"
	more <- cbind(DF[c(3, 1, 2), ], NOTE = c("z", "x", "y"))
	msgs <- testthat::capture_messages(dw_save(more, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/a.csv DIFFERS from the deposit: 0 rows added, 0 removed, 0 changed; 1 columns added, 0 removed (deposited by alice)",
	             fixed = TRUE, all = FALSE)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_identical(e$status, "differs")
	expect_identical(unlist(e$rows), c(added = 0L, removed = 0L, changed = 0L))
	expect_identical(unlist(e$columns), c(added = 1L, removed = 0L))
	expect_identical(review_of(p, "gn")$verdict, "differs")
	save_as_reviewer(p, DF[c(3, 1, 2), c("REF_AREA", "TIME_PERIOD")], "gn/a.csv", isid = KEYS)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_identical(e$status, "differs")
	expect_identical(unlist(e$columns), c(added = 0L, removed = 1L))
	# the entry of another file is read back with its columns, and kept
	deposit(p, DF, "gn/b.csv")
	save_as_reviewer(p, DF, "gn/b.csv", isid = KEYS)
	expect_identical(unlist(review_of(p, "gn")$files[["a.csv"]]$columns), c(added = 0L, removed = 1L))
	# and the same columns again: no `columns`
	save_as_reviewer(p, DF[c(3, 1, 2), ], "gn/a.csv", isid = KEYS)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_identical(e$status, "same rows")
	expect_null(e$columns)

	# too large to compare: differs, and the rows are not counted
	withr::local_options(dw.review_compare_max = 1)
	msgs <- testthat::capture_messages(dw_save(DF[c(3, 1, 2), ], file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "DIFFERS from the deposit; the rows were not compared", fixed = TRUE, all = FALSE)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_identical(e$status, "differs")
	expect_null(e$rows)
})

test_that("a file that is not in the deposit, and deposited files that were not rerun", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	deposit(p, DF, "gn/b.csv")
	deposit(p, DF, "gn/sub/b.csv")
	deposit(p, DF, "other/c.csv")

	# only a.csv is rerun: b.csv is deposited beside it and was not; sub/ is a
	# part of the folder the review does not cover; other/ is another folder
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$verdict, "incomplete")
	expect_identical(y$covers, ".")
	expect_identical(y$not_rerun, "b.csv")
	expect_identical(y$not_covered, "sub")
	expect_false(file.exists(file.path(p$review, "other", "review.yml")))

	# a new file, never deposited
	save_as_reviewer(p, DF, "gn/new.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(names(y$files), c("a.csv", "new.csv"))
	e <- y$files[["new.csv"]]
	expect_identical(e$status, "not deposited")
	expect_null(e$producer)
	expect_identical(e$reviewer, "bob")
	expect_null(e$deposited$sha256)
	expect_identical(e$reviewed$rows, 3L)

	# the rest rerun: still incomplete, because new.csv has nothing to be compared with
	save_as_reviewer(p, DF, "gn/b.csv", isid = KEYS)
	save_as_reviewer(p, DF, "gn/sub/b.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$not_rerun, list())
	expect_identical(y$covers, c(".", "sub"))
	expect_identical(y$not_covered, list())
	expect_identical(names(y$files), c("a.csv", "b.csv", "new.csv", "sub/b.csv"))
	expect_identical(y$verdict, "incomplete")

	# once it is deposited, the folder reproduces
	deposit(p, DF, "gn/new.csv")
	save_as_reviewer(p, DF, "gn/new.csv", isid = KEYS)
	expect_identical(review_of(p, "gn")$verdict, "reproduces")

	# a file at the root of the working data has a review file of its own
	deposit(p, DF, "top.csv")
	save_as_reviewer(p, DF, "top.csv", isid = KEYS)
	y <- review_of(p, "_root")
	expect_identical(names(y$files), "top.csv")
	expect_identical(y$verdict, "reproduces")
})

test_that("a deposited file without a provenance record is hashed, up to a size", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	file.remove(file.path(p$canon, "gn", "a.csv.provenance.json"))
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_identical(e$status, "same")
	expect_null(e$producer)                                # nothing says who deposited it
	expect_null(e$deposited$rows)

	# a record that cannot be read is no record
	writeLines("{ not json", file.path(p$canon, "gn", "a.csv.provenance.json"))
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	expect_identical(review_of(p, "gn")$files[["a.csv"]]$status, "same")
	file.remove(file.path(p$canon, "gn", "a.csv.provenance.json"))

	# too large to hash here: not checked, said whatever the verbosity
	withr::local_options(dw.review_hash_max = 1)
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/a.csv was NOT CHECKED", fixed = TRUE, all = FALSE)
	y <- review_of(p, "gn")
	expect_identical(y$files[["a.csv"]]$status, "not checked")
	expect_identical(y$verdict, "incomplete")
})

test_that("what is said: quiet when it reproduces, always when it does not", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	expect_silent(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	withr::local_options(dw.verbose = TRUE)
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/a.csv is the same as the deposit, byte for byte (deposited by alice)",
	             fixed = TRUE, all = FALSE)
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "z.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/z.csv is not in the deposit", fixed = TRUE, all = FALSE)
})

test_that("when there is no check, and no review file", {
	# review = FALSE
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS, review = FALSE)
	expect_false(dir.exists(p$review))

	# the profile sets no dw_records_dir: the check is made and said, no file is written
	rm("dw_records_dir", envir = globalenv())
	withr::local_options(dw.verbose = TRUE)
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/a.csv is the same as the deposit", fixed = TRUE, all = FALSE)
	expect_false(dir.exists(p$review))

	# raw data: checked and said, but the review files are about the working data
	raw <- file.path(p$root, "rawsandbox"); rawc <- file.path(p$root, "rawdeposit")
	dir.create(raw); dir.create(rawc)
	local_state(teamsRawData = raw, teamsRawDataCanonical = rawc)
	assign("dw_records_dir", "review", envir = globalenv())
	msgs <- testthat::capture_messages(dw_save(DF, file.path(raw, "src", "r.csv"), isid = KEYS))
	expect_match(msgs, "review: src/r.csv is not in the deposit", fixed = TRUE, all = FALSE)
	expect_false(dir.exists(p$review))

	# a path outside the sandbox roots has no deposited counterpart
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$root, "elsewhere", "e.csv"), isid = KEYS))
	expect_false(any(grepl("review:", msgs, fixed = TRUE)))

	# producer mode: the file written is the deposit
	local_state(dw_mode = "producer", teamsWrkData = p$canon, teamsWrkDataCanonical = p$canon)
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$canon, "gn", "p.csv"), isid = KEYS, force = TRUE))
	expect_false(any(grepl("review:", msgs, fixed = TRUE)))
	expect_setequal(list.files(p$review, recursive = TRUE), c("gn/produced.yml", "gn/report_producer.md"))
})

test_that("a setting that is wrong, or a check that fails, never undoes the save", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	for (bad in list(c("a", "b"), "", NA_character_, 3)) {
		assign("dw_records_dir", bad, envir = globalenv())
		unlink(file.path(p$sandbox, "gn"), recursive = TRUE)
		expect_warning(save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS),
		               "`dw_records_dir` in the project profile must be one folder name; no review file was written")
		expect_true(file.exists(file.path(p$sandbox, "gn", "a.csv")))
	}
	# a relative folder without projectFolder
	assign("dw_records_dir", "review", envir = globalenv())
	rm("projectFolder", envir = globalenv())
	expect_warning(save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS), "`projectFolder` is not set; no review file was written")
	expect_false(dir.exists(p$review))

	# an absolute folder is used as it is
	abs <- file.path(p$root, "elsewhere", "reviews")
	assign("dw_records_dir", abs, envir = globalenv())
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	expect_true(file.exists(file.path(abs, "gn", "review.yml")))

	# a review file that cannot be read is rewritten from this check
	writeLines(c("files:", "  - not", "  - a map"), file.path(abs, "gn", "review.yml"))
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	expect_identical(yaml::read_yaml(file.path(abs, "gn", "review.yml"))$files[["a.csv"]]$status, "same")

	# the check itself fails: a warning, and the file is there
	testthat::local_mocked_bindings(.dw_review_check = function(...) stop("boom"))
	unlink(file.path(p$sandbox, "gn"), recursive = TRUE)
	expect_warning(save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS), "The review check of a.csv failed: boom")
	expect_true(file.exists(file.path(p$sandbox, "gn", "a.csv")))
})

test_that("names that need quoting are written and read back", {
	p <- local_review_project()
	deposit(p, DF, "gn/a b #1.csv", user = "o\"brien\\x")
	withr::local_envvar(USERNAME = "d'arc: y")
	save_as_reviewer(p, DF, "gn/a b #1.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(names(y$files), "a b #1.csv")
	expect_identical(y$files[[1]]$producer, "o\"brien\\x")
	expect_identical(y$files[[1]]$reviewer, "d'arc: y")
	expect_identical(y$files[[1]]$status, "same")
})

test_that("the hash is this save's, never a record an earlier save left", {
	# Review of #575: with provenance = FALSE the record of the save before
	# stays beside the file; it was read as this file's, so other data read
	# as "same".
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	expect_identical(review_of(p, "gn")$files[["a.csv"]]$status, "same")
	save_as_reviewer(p, transform(DF, OBS_VALUE = OBS_VALUE + 1), "gn/a.csv", isid = KEYS, provenance = FALSE)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_false(identical(e$status, "same"))
	expect_identical(e$reviewed$sha256, sha(file.path(p$sandbox, "gn", "a.csv")))
})

test_that("with dw_autostage on, the rows are still compared", {
	# Review of #575: dw_use() staged the deposit into the sandbox, where the
	# file just written is, and the rows were never compared.
	skip_if_not_installed("data.table")
	skip_if_not_installed("dplyr")
	p <- local_review_project()
	local_state(dw_autostage = TRUE)
	deposit(p, DF, "gn/a.csv")
	save_as_reviewer(p, DF[c(3, 1, 2), ], "gn/a.csv", isid = KEYS)
	e <- review_of(p, "gn")$files[["a.csv"]]
	expect_identical(e$status, "same rows")
	expect_identical(unlist(e$rows), c(added = 0L, removed = 0L, changed = 0L))
})

test_that("a .dta with the same rows: same rows, as in Stata", {
	# Review of #575: a .dta holds the time it was written, so its bytes
	# differ on every save; only its rows can say it reproduces.
	skip_if_not_installed("haven")
	skip_if_not_installed("data.table")
	skip_if_not_installed("dplyr")
	p <- local_review_project()
	deposit(p, DF, "gn/a.dta")
	save_as_reviewer(p, DF[c(3, 1, 2), ], "gn/a.dta", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$files[["a.dta"]]$status, "same rows")
	expect_identical(y$verdict, "reproduces")
})

test_that("not checked says why: the deposit's folder is not here, no SHA-256 and no file, unreadable, too large", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	deposit(p, DF, "gn/later.csv")

	# the deposit's library is not synced on this machine: not checked, said
	# whatever the verbosity, never "not deposited"
	local_state(teamsWrkDataCanonical = file.path(p$root, "not-synced"))
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/a.csv was NOT CHECKED: the deposit's folder ", fixed = TRUE, all = FALSE)
	expect_match(msgs, " is not on this machine (is that library synced?)", fixed = TRUE, all = FALSE)
	y <- review_of(p, "gn")
	expect_identical(y$files[["a.csv"]]$status, "not checked")
	expect_null(y$files[["a.csv"]]$deposited$sha256)
	expect_identical(y$verdict, "incomplete")
	expect_length(y$not_rerun, 0L)                         # no deposit here to list
	local_state(teamsWrkDataCanonical = p$canon)

	# a record that holds no SHA-256, and no file to hash
	writeLines('{"user": "alice"}', file.path(p$canon, "gn", "b.csv.provenance.json"))
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "b.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/b.csv was NOT CHECKED: the deposit's provenance record of it holds no SHA-256, and the file is not there to hash",
	             fixed = TRUE, all = FALSE)
	expect_identical(review_of(p, "gn")$files[["b.csv"]]$producer, "alice")

	# no record, and the deposited file cannot be read to hash it
	file.remove(file.path(p$canon, "gn", "a.csv.provenance.json"))
	real <- csotoolkit:::.dw_sha256_file
	testthat::local_mocked_bindings(.dw_sha256_file = function(f) {
		if (grepl("/deposit/", tolower(f), fixed = TRUE)) stop("the file is locked") else real(f)
	})
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/a.csv was NOT CHECKED: the deposit has no provenance record of it, and the file could not be read to hash it",
	             fixed = TRUE, all = FALSE)
	expect_identical(review_of(p, "gn")$files[["a.csv"]]$status, "not checked")

	# too large to hash: the reason is said
	withr::local_options(dw.review_hash_max = 1)
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_match(msgs, "the file is too large to hash (options(dw.review_hash_max = Inf) hashes it)", fixed = TRUE, all = FALSE)
})

test_that("a review file that cannot be written is a warning, and the save stands", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	# a folder where the review file goes: it cannot be opened for writing
	dir.create(file.path(p$review, "gn", "review.yml"), recursive = TRUE)
	expect_warning(save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS), "The review check of a.csv failed")
	expect_true(file.exists(file.path(p$sandbox, "gn", "a.csv")))
	expect_true(dir.exists(file.path(p$review, "gn", "review.yml")))
})

test_that("a review of one vintage covers it: the deposit's other vintages are not covered, and it can reproduce (#580)", {
	p <- local_review_project()
	for (v in c("2025Q1", "2025Q2")) for (f in c("a.csv", "b.csv")) deposit(p, DF, file.path("gn", v, f))

	# 2025Q2 rerun in part: its b.csv was not rerun; 2025Q1 is not covered
	save_as_reviewer(p, DF, "gn/2025Q2/a.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$verdict, "incomplete")
	expect_identical(y$covers, "2025Q2")
	expect_identical(y$not_rerun, "2025Q2/b.csv")
	expect_identical(y$not_covered, "2025Q1")

	# 2025Q2 rerun in full: it reproduces, and the file says 2025Q1 was not reviewed
	save_as_reviewer(p, DF, "gn/2025Q2/b.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$verdict, "reproduces")
	expect_identical(y$not_rerun, list())
	expect_identical(y$not_covered, "2025Q1")

	# one file of 2025Q1 rerun: that vintage is covered now, and its other file was not rerun
	save_as_reviewer(p, DF, "gn/2025Q1/a.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$verdict, "incomplete")
	expect_identical(y$covers, c("2025Q1", "2025Q2"))
	expect_identical(y$not_rerun, "2025Q1/b.csv")
	expect_identical(y$not_covered, list())

	# a file directly in the folder is in a part of its own, "."
	deposit(p, DF, "gn/top.csv")
	save_as_reviewer(p, DF, "gn/2025Q1/b.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$verdict, "reproduces")
	expect_identical(y$not_covered, ".")
	save_as_reviewer(p, DF, "gn/top.csv", isid = KEYS)
	y <- review_of(p, "gn")
	expect_identical(y$covers, c(".", "2025Q1", "2025Q2"))
	expect_identical(y$not_covered, list())
	expect_identical(y$verdict, "reproduces")
})

test_that("an entry whose file is gone from the sandbox is dropped, and said; its deposited file is listed again (#580)", {
	p <- local_review_project()
	deposit(p, DF, "gn/a.csv")
	deposit(p, DF, "gn/old.csv")
	deposit(p, DF, "gn/2025Q1/c.csv")
	save_as_reviewer(p, DF, "gn/a.csv", isid = KEYS)
	save_as_reviewer(p, DF[1:2, ], "gn/old.csv", isid = KEYS)
	save_as_reviewer(p, DF, "gn/2025Q1/c.csv", isid = KEYS)
	expect_identical(review_of(p, "gn")$verdict, "differs")

	# an output renamed: old.csv and 2025Q1/c.csv leave the sandbox, new.csv is written
	unlink(file.path(p$sandbox, "gn", c("old.csv", "2025Q1/c.csv")))
	withr::local_options(dw.verbose = TRUE)
	msgs <- testthat::capture_messages(dw_save(DF, file.path(p$sandbox, "gn", "new.csv"), isid = KEYS))
	expect_match(msgs, "review: gn/2025Q1/c.csv is no longer in the sandbox, so its entry in the review file is dropped",
	             fixed = TRUE, all = FALSE)
	expect_match(msgs, "review: gn/old.csv is no longer in the sandbox, so its entry in the review file is dropped",
	             fixed = TRUE, all = FALSE)
	y <- review_of(p, "gn")
	expect_identical(names(y$files), c("a.csv", "new.csv"))
	# the old `differs` no longer pins the verdict, and nothing is hidden: the
	# deposited old.csv was not rerun, and 2025Q1 is not covered
	expect_identical(y$not_rerun, "old.csv")
	expect_identical(y$not_covered, "2025Q1")
	expect_identical(y$verdict, "incomplete")

	# said like the rest of dw_save(): quiet by default
	save_as_reviewer(p, DF, "gn/old.csv", isid = KEYS)
	file.remove(file.path(p$sandbox, "gn", "old.csv"))
	withr::local_options(dw.verbose = FALSE)
	expect_silent(dw_save(DF, file.path(p$sandbox, "gn", "a.csv"), isid = KEYS))
	expect_identical(names(review_of(p, "gn")$files), c("a.csv", "new.csv"))
})
