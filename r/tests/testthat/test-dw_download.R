# dw_download_raw() saves an original source file in the raw data folder,
# and dw_download_files() a list of them, with a manifest. These tests keep
# these things true:
# - a broken download never reaches the folder;
# - a file that is there is never replaced by a different one unless asked;
# - every completed download is recorded in the file's provenance;
# - a reviewer's download goes to the sandbox, never to the deposit;
# - a producer's download is also copied to Z:;
# - only an address the profile allows is downloaded;
# - the manifest lists every file of the list, also one that failed.
# Offline: the one function that reaches the network, .dw_download_fetch(),
# is replaced by one that writes a small file.

skip_if_not_installed("digest")
skip_if_not_installed("jsonlite")

URL <- "https://example.org/a.csv.gz"
REL <- "src/X/a.csv.gz"

# A session in temporary folders. In producer mode the raw data folder is
# the deposit; in reviewer mode it is a sandbox.
local_download_session <- function(mode, records = FALSE, env = parent.frame()) {
	top <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
	canonical <- file.path(top, "deposit", "raw")
	raw <- if (mode == "producer") canonical else file.path(top, "sandbox", "raw")
	z <- file.path(top, "z", "raw")
	for (d in c(canonical, raw, z)) dir.create(d, recursive = TRUE, showWarnings = FALSE)
	local_state(dw_mode = mode, teamsRawData = raw, teamsRawDataCanonical = canonical,
	            teamsFolder = dirname(raw), teamsFolderCanonical = file.path(top, "deposit"),
	            dw_url_allowlist = "^https://example\\.org/", dw_z_available = TRUE,
	            dwZDrive = file.path(top, "z"), .frame = env)
	withr::local_options(dw.verbose = FALSE, dw.debug = FALSE, .local_envir = env)
	withr::local_envvar(USERNAME = "bob", .local_envir = env)
	# The records of the runs: two globals that local_state() does not know.
	keys <- c("projectFolder", "dw_records_dir", "repoBranch", "repoCommit")
	had <- vapply(keys, exists, logical(1), envir = globalenv(), inherits = FALSE)
	old <- mget(keys[had], envir = globalenv())
	withr::defer({
		rm(list = intersect(keys, ls(globalenv(), all.names = TRUE)), envir = globalenv())
		for (n in names(old)) assign(n, old[[n]], envir = globalenv())
	}, envir = env)
	rm(list = keys[had], envir = globalenv())
	if (records) {
		dir.create(file.path(top, "project"))
		assign("projectFolder", file.path(top, "project"), envir = globalenv())
		assign("dw_records_dir", "records", envir = globalenv())
	}
	list(top = top, raw = raw, canonical = canonical, z = z, records = file.path(top, "project", "records"))
}

# A stand-in for the network: a small gzip file with this text.
fake <- function(text, last_modified = "Fri, 13 Dec 2024 19:11:17 GMT") function(url, path) {
	con <- gzfile(path, "wb")
	writeLines(text, con)
	close(con)
	list(bytes = file.size(path), md5 = NA_character_, last_modified = last_modified)
}
local_fetch <- function(fetch, env = parent.frame()) {
	testthat::local_mocked_bindings(.dw_download_fetch = fetch, .env = env)
}
sha <- function(f) digest::digest(file = f, algo = "sha256")
sha_of <- function(text) { f <- tempfile(); on.exit(unlink(f)); fake(text)("", f); sha(f) }
side_of <- function(folder) file.path(folder, paste0(REL, ".provenance.json"))
downloads <- function(folder) jsonlite::read_json(side_of(folder))$metadata$downloads

# ---- one file ---------------------------------------------------------------

test_that("a new file is saved with its provenance", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	r <- dw_download_raw(URL, REL, vintage = "2024")
	expect_identical(names(r), c("file", "status", "bytes", "sha256", "last_modified", "same_as_deposit", "z", "z_filled_by"))
	expect_identical(r$status, "new")
	expect_identical(r$sha256, sha(file.path(s$raw, REL)))
	expect_identical(r$last_modified, "Fri, 13 Dec 2024 19:11:17 GMT")
	p <- jsonlite::read_json(side_of(s$raw))
	expect_identical(p$sha256, r$sha256)
	expect_identical(p[c("format", "user", "dw_mode", "vintage")],
	                 list(format = "gz", user = "bob", dw_mode = "producer", vintage = "2024"))
	expect_identical(p$metadata$url, URL)
	expect_length(p$metadata$downloads, 1L)
	expect_identical(p$metadata$downloads[[1]]$status, "new")
	# dw_provenance_read() reads the record
	expect_identical(dw_provenance_read(file.path(s$raw, REL))$sha256, r$sha256)
})

test_that("a file placed by hand is kept, and gets its provenance", {
	s <- local_download_session("producer")
	dir.create(dirname(file.path(s$raw, REL)), recursive = TRUE)
	fake("a,1")("", file.path(s$raw, REL))
	local_fetch(fake("a,1"))
	r <- dw_download_raw(URL, REL)
	expect_identical(r$status, "same")
	p <- jsonlite::read_json(side_of(s$raw))
	expect_null(p$written_at)   # nobody knows who placed it
	expect_identical(p$metadata$downloads[[1]]$status, "same")
})

test_that("every download is recorded, also when the file is the same", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	first <- jsonlite::read_json(side_of(s$raw))
	dw_download_raw(URL, REL)
	p <- jsonlite::read_json(side_of(s$raw))
	expect_identical(vapply(p$metadata$downloads, function(x) x$status, ""), c("new", "same"))
	expect_identical(p$written_at, first$written_at)   # who saved the file does not change
})

test_that("a different file stops, and is replaced only when asked", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	was <- sha(file.path(s$raw, REL))
	local_fetch(fake("a,2"))
	e <- expect_error(dw_download_raw(URL, REL), "is different from the file already in")
	expect_envelope(e, "dw_download_raw")
	expect_identical(sha(file.path(s$raw, REL)), was)
	r <- dw_download_raw(URL, REL, overwrite = TRUE)
	expect_identical(r$status, "replaced")
	expect_identical(sha(file.path(s$raw, REL)), sha_of("a,2"))
	last <- downloads(s$raw)
	expect_identical(last[[length(last)]]$replaced_sha256, was)
	expect_identical(sha(file.path(s$z, REL)), sha_of("a,2"))
})

test_that("a reviewer is told to delete the sandbox copy, not to overwrite", {
	s <- local_download_session("reviewer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	local_fetch(fake("a,2"))
	e <- expect_error(dw_download_raw(URL, REL), "is different from the file already in")
	expect_match(conditionMessage(e), "delete the sandbox copy, then call again", fixed = TRUE)
	expect_no_match(conditionMessage(e), "overwrite = TRUE", fixed = TRUE)
	expect_error(dw_download_raw(URL, REL, overwrite = TRUE), "A reviewer session does not replace a downloaded file")
})

test_that("the checksum of a replaced file is kept, also for a file placed by hand", {
	s <- local_download_session("producer")
	dir.create(dirname(file.path(s$raw, REL)), recursive = TRUE)
	fake("by hand")("", file.path(s$raw, REL))
	was <- sha(file.path(s$raw, REL))
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL, overwrite = TRUE)
	expect_identical(downloads(s$raw)[[1]]$replaced_sha256, was)
	dw_download_raw(URL, REL)
	expect_null(downloads(s$raw)[[2]]$replaced_sha256)
})

kept_in <- function(folder) {
	list.files(file.path(dirname(file.path(folder, REL)), "_superseded"), pattern = "\\.gz$")
}

test_that("a replaced file is kept, and the note names it", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	was <- sha(file.path(s$raw, REL)); size <- file.size(file.path(s$raw, REL))
	local_fetch(fake("a,2"))
	dw_warnings(clear = TRUE)
	expect_message(dw_download_raw(URL, REL, overwrite = TRUE), class = "DOWNLOAD_REPLACED")
	name <- kept_in(s$raw)
	expect_match(name, paste0("^a__[0-9]{8}T[0-9]{6}Z__", substr(was, 1, 8), "\\.csv\\.gz$"))
	expect_identical(sha(file.path(dirname(file.path(s$raw, REL)), "_superseded", name)), was)
	expect_identical(kept_in(s$z), name)
	last <- downloads(s$raw)
	expect_identical(last[[length(last)]]$kept_as, paste0("_superseded/", name))
	note <- dw_warnings(clear = TRUE)
	expect_identical(c(note$code, note$level, note[["function"]]), c("DOWNLOAD_REPLACED", "note", "dw_download_raw"))
	expect_match(note$message, "in the raw data folder and Z:", fixed = TRUE)
	expect_match(note$fix, sprintf("_superseded/%s (%d bytes).", name, as.integer(size)), fixed = TRUE)
})

test_that("two places with different files keep each its own", {
	s <- local_download_session("producer")
	for (x in list(c(s$raw, "a,1"), c(s$z, "a,2"))) {
		dir.create(dirname(file.path(x[1], REL)), recursive = TRUE)
		fake(x[2])("", file.path(x[1], REL))
	}
	local_fetch(fake("a,3"))
	dw_warnings(clear = TRUE)
	suppressMessages(dw_download_raw(URL, REL, overwrite = TRUE))
	expect_false(identical(kept_in(s$raw), kept_in(s$z)))
	fix <- dw_warnings(clear = TRUE)$fix
	expect_match(fix, paste0(kept_in(s$raw), " \\([0-9]+ bytes\\) in the raw data folder"))
	expect_match(fix, paste0(kept_in(s$z), " \\([0-9]+ bytes\\) in Z:"))
})

test_that("a file that cannot be kept is not replaced", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	was <- sha(file.path(s$raw, REL))
	local_fetch(fake("a,2"))
	# A file in the place of the folder: nothing can be kept there.
	in_the_way <- function(folder) file.path(dirname(file.path(folder, REL)), "_superseded")
	writeLines("x", in_the_way(s$raw))
	e <- expect_error(dw_download_raw(URL, REL, overwrite = TRUE), "could not be kept")
	expect_envelope(e, "dw_download_raw")
	expect_match(conditionMessage(e), "Nothing was replaced", fixed = TRUE)
	expect_identical(c(sha(file.path(s$raw, REL)), sha(file.path(s$z, REL))), c(was, was))
	expect_length(downloads(s$raw), 1L)
	unlink(in_the_way(s$raw))
	writeLines("x", in_the_way(s$z))
	dw_warnings(clear = TRUE)
	said <- capture_warnings(suppressMessages(dw_download_raw(URL, REL, overwrite = TRUE)))
	expect_match(said, "copy to Z: failed: the file there could not be kept", fixed = TRUE)
	expect_identical(sha(file.path(s$raw, REL)), sha_of("a,2"))
	expect_identical(sha(file.path(s$z, REL)), was)
	expect_identical(dw_warnings()$code, c("DOWNLOAD_COPY_FAILED", "DOWNLOAD_REPLACED"))
	expect_match(dw_warnings()$message[[2]], "replaced in the raw data folder by", fixed = TRUE)
})

test_that("the whole end of a name stays at the end", {
	names <- c("a.csv.gz", "a.b.zip", "a.population.gz", "a.gz", "A.CSV.GZ", "csv.gz")
	expect_identical(vapply(names, .dw_download_ext, "", USE.NAMES = FALSE), c("csv.gz", "zip", "gz", "gz", "CSV.GZ", "gz"))
})

test_that("a broken download leaves nothing behind", {
	s <- local_download_session("producer")
	nothing <- function() expect_length(list.files(s$top, recursive = TRUE), 0L)
	local_fetch(function(url, path) stop("the server answered 404"))
	expect_envelope(expect_error(dw_download_raw(URL, REL), "could not be downloaded"), "dw_download_raw")
	nothing()
	local_fetch(function(url, path) { writeLines("<html>not found</html>", path); list(bytes = NA_real_) })
	expect_error(dw_download_raw(URL, REL), "not a gzip file")
	nothing()
	local_fetch(function(url, path) { fake("a,1")(url, path); list(bytes = file.size(path) + 10) })
	expect_error(dw_download_raw(URL, REL), "incomplete")
	nothing()
	local_fetch(function(url, path) { fake("a,1")(url, path); list(bytes = file.size(path), md5 = strrep("0", 32)) })
	expect_error(dw_download_raw(URL, REL), "damaged")
	nothing()
	local_fetch(function(url, path) { file.create(path); list(bytes = 0) })
	expect_error(dw_download_raw(URL, REL), "nothing was received")
	nothing()
})

test_that("a gzip file that was cut short is refused, wherever the cut is", {
	s <- local_download_session("producer")
	whole <- tempfile(fileext = ".gz")
	con <- gzfile(whole, "wb"); writeLines(as.character(stats::runif(5000)), con); close(con)
	bytes <- readBin(whole, "raw", file.size(whole))
	for (keep in c(length(bytes) %/% 2L, length(bytes) - 2L)) {
		local_fetch(function(url, path) { writeBin(bytes[seq_len(keep)], path); list(bytes = NA_real_) })
		expect_error(dw_download_raw(URL, REL), "cannot be read to its end")
	}
	expect_length(list.files(s$top, recursive = TRUE), 0L)
	local_fetch(function(url, path) { writeBin(bytes, path); list(bytes = NA_real_) })
	expect_identical(dw_download_raw(URL, REL)$status, "new")
})

test_that("a gzip file of several members is saved, and refused when it is cut short", {
	s <- local_download_session("producer")
	member <- function(lines) {
		f <- tempfile(fileext = ".gz")
		con <- gzfile(f, "wb"); if (length(lines)) writeLines(lines, con); close(con)
		readBin(f, "raw", file.size(f))
	}
	first <- member(as.character(stats::runif(5000)))
	second <- member(as.character(stats::runif(2000)))
	whole <- c(first, second, first)
	# Cut in the last member, in the bytes that close it, and one byte into
	# the member before it
	for (cut in c(1L, 5L, 9L, length(first) %/% 2L, length(first) + 1L)) {
		local_fetch(function(url, path) { writeBin(whole[seq_len(length(whole) - cut)], path); list(bytes = NA_real_) })
		expect_error(dw_download_raw(URL, REL), "cannot be read to its end")
	}
	# One bit of the last member's checksum changed
	damaged <- whole
	damaged[length(damaged) - 6L] <- xor(damaged[length(damaged) - 6L], as.raw(1))
	local_fetch(function(url, path) { writeBin(damaged, path); list(bytes = NA_real_) })
	expect_error(dw_download_raw(URL, REL), "cannot be read to its end")
	expect_length(list.files(s$top, recursive = TRUE), 0L)
	# The whole file, and one that ends with an empty member
	local_fetch(function(url, path) { writeBin(whole, path); list(bytes = NA_real_) })
	got <- dw_download_raw(URL, REL)
	expect_identical(got$status, "new")
	expect_equal(got$bytes, length(whole))
	con <- gzfile(file.path(s$raw, REL), "rb")
	rows <- length(readLines(con)); close(con)
	expect_identical(rows, 12000L)
	local_fetch(function(url, path) { writeBin(c(whole, member(character(0))), path); list(bytes = NA_real_) })
	expect_identical(dw_download_raw(URL, REL, overwrite = TRUE)$status, "replaced")
})

test_that("a local address (file://) is downloaded as a web address is, with its size and date", {
	s <- local_download_session("producer")
	local_state(dw_url_allowlist = "^file://")
	site <- normalizePath(withr::local_tempdir(), winslash = "/")
	fake("a,1")("", file.path(site, "a.csv.gz"))
	address <- paste0("file:///", sub("^/", "", site), "/a.csv.gz")
	said <- .dw_download_fetch(address, tempfile())
	expect_identical(said$bytes, as.numeric(file.size(file.path(site, "a.csv.gz"))))
	expect_match(said$last_modified, "^[A-Z][a-z]{2}, [0-9]{2} [A-Z][a-z]{2} [0-9]{4} [0-9:]{8} GMT$")
	r <- dw_download_raw(address, REL)
	expect_identical(r$status, "new")
	expect_identical(r$sha256, sha(file.path(site, "a.csv.gz")))
	expect_identical(r$last_modified, said$last_modified)
	expect_error(dw_download_raw(paste0(address, ".zip"), "src/X/b.zip"), "could not be downloaded")
	expect_false(file.exists(file.path(s$raw, "src/X/b.zip")))
})

test_that("zip and Excel files are checked by listing their contents", {
	s <- local_download_session("producer")
	zip_of <- function(names) {
		d <- withr::local_tempdir()
		for (n in names) { dir.create(dirname(file.path(d, n)), recursive = TRUE, showWarnings = FALSE); writeLines("x", file.path(d, n)) }
		z <- tempfile(fileext = ".zip")
		withr::with_dir(d, utils::zip(z, names, flags = "-q"))
		skip_if_not(file.exists(z), "no zip program here")
		z
	}
	as_fetch <- function(file) function(url, path) { file.copy(file, path, overwrite = TRUE); list(bytes = file.size(path)) }
	local_fetch(as_fetch(zip_of("a.csv")))
	expect_identical(dw_download_raw("https://example.org/a.zip", "src/X/a.zip")$status, "new")
	expect_error(dw_download_raw("https://example.org/a.xlsx", "src/X/a.xlsx"), "not an Excel file")
	local_fetch(as_fetch(zip_of(c("[Content_Types].xml", "xl/workbook.xml"))))
	expect_identical(dw_download_raw("https://example.org/a.xlsx", "src/X/a.xlsx")$status, "new")
	local_fetch(function(url, path) { writeBin(c(charToRaw("PK"), as.raw(rep(0, 40))), path); list(bytes = NA_real_) })
	expect_error(dw_download_raw("https://example.org/b.zip", "src/X/b.zip"), "cannot be opened")
	expect_false(file.exists(file.path(s$raw, "src/X/b.zip")))
})

test_that("a provenance file that cannot be read stops the download", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	for (text in c("{ not json", "[1, 2]", "{\"metadata\": {\"downloads\": [1, 2]}}")) {
		writeLines(text, side_of(s$raw))
		e <- expect_error(dw_download_raw(URL, REL), "provenance file cannot be read")
		expect_envelope(e, "dw_download_raw")
		expect_identical(readLines(side_of(s$raw)), text)   # nothing was written
	}
})

test_that("a single download that is not in a list is kept, and so are notes", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	p <- jsonlite::read_json(side_of(s$raw))
	p$note <- "checked by hand"
	p$z_copy <- list(copied_by = "a reviewer")
	p$metadata$downloads <- p$metadata$downloads[[1]]
	jsonlite::write_json(p, side_of(s$raw), auto_unbox = TRUE, null = "null")
	dw_download_raw(URL, REL)
	p <- jsonlite::read_json(side_of(s$raw))
	expect_identical(p$note, "checked by hand")
	expect_null(p$z_copy)      # the mark of a review's copy: this file is the producer's
	expect_identical(vapply(p$metadata$downloads, function(x) x$status, ""), c("new", "same"))
})

test_that("a date the server does not give stays unknown", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1", last_modified = NA_character_))
	r <- dw_download_raw(URL, REL)
	expect_true(is.na(r$last_modified))
	expect_null(downloads(s$raw)[[1]]$last_modified)
})

# ---- who may download, from where, to where -----------------------------------

test_that("reviewer mode downloads into the sandbox, and says whether the file is the deposit's", {
	s <- local_download_session("reviewer")
	local_fetch(fake("a,1"))
	expect_true(is.na(dw_download_raw(URL, REL)$same_as_deposit))   # the deposit does not have it
	dir.create(dirname(file.path(s$canonical, REL)), recursive = TRUE)
	fake("a,1")("", file.path(s$canonical, REL))
	expect_true(dw_download_raw(URL, REL, fill_z = "none")$same_as_deposit)
	expect_identical(dw_download_raw(URL, REL, fill_z = "none")$z, "missing")
	fake("a,2")("", file.path(s$canonical, REL))
	was <- sha(file.path(s$canonical, REL))
	expect_false(dw_download_raw(URL, REL)$same_as_deposit)
	# nothing of the reviewer's reaches the deposit or Z: (test-dw_review_z.R
	# has the copy of the deposit's file that a review adds)
	expect_identical(sha(file.path(s$canonical, REL)), was)
	expect_false(file.exists(side_of(s$canonical)))
	expect_length(list.files(s$z, recursive = TRUE), 0L)
	expect_identical(jsonlite::read_json(side_of(s$raw))$dw_mode, "reviewer")
})

test_that("a reviewer cannot download into the deposit", {
	s <- local_download_session("reviewer")
	local_state(teamsRawData = s$canonical)
	local_fetch(function(url, path) stop("the network was reached"))
	e <- expect_error(dw_download_raw(URL, REL), "does not download into the deposit")
	expect_envelope(e, "dw_download_raw")
	expect_length(list.files(s$top, recursive = TRUE), 0L)
})

test_that("producer mode also copies to Z:, and stops when Z: differs", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	expect_true(all(file.exists(file.path(s$z, paste0(REL, c("", ".provenance.json"))))))
	expect_identical(sha(file.path(s$z, REL)), sha(file.path(s$raw, REL)))
	fake("other")("", file.path(s$z, REL))
	unlink(file.path(s$raw, REL))
	expect_error(dw_download_raw(URL, REL), "Z:")
	expect_false(file.exists(file.path(s$raw, REL)))
})

test_that("when only Z: fails, the file is saved with its provenance, and the user is told", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	# A folder in the place of the temporary copy: nothing can be written there.
	dir.create(file.path(s$z, paste0(REL, ".part")), recursive = TRUE)
	expect_warning(r <- dw_download_raw(URL, REL), "copy to Z: failed")
	expect_identical(r$status, "new")
	p <- jsonlite::read_json(side_of(s$raw))
	expect_identical(p$sha256, sha(file.path(s$raw, REL)))
	unlink(file.path(s$z, paste0(REL, ".part")), recursive = TRUE)
	expect_identical(dw_download_raw(URL, REL)$status, "same")   # the next call completes Z:
	expect_identical(sha(file.path(s$z, REL)), p$sha256)
	expect_identical(jsonlite::read_json(side_of(s$raw))$written_at, p$written_at)
})

test_that("the downloads recorded in only one of the two places are kept", {
	s <- local_download_session("producer")
	local_fetch(fake("a,1"))
	dw_download_raw(URL, REL)
	unlink(side_of(s$raw))   # the raw data folder lost its record; Z: has it
	dw_download_raw(URL, REL)
	expect_identical(vapply(downloads(s$raw), function(x) x$status, ""), c("new", "same"))
})

test_that("an address that the profile does not allow is not downloaded", {
	s <- local_download_session("producer")
	local_fetch(function(url, path) stop("the network was reached"))
	e <- expect_error(dw_download_raw("https://example.com/a.csv.gz", REL), "not in `dw_url_allowlist`")
	expect_envelope(e, "dw_download_raw")
	local_state(dw_url_allowlist = character(0))
	expect_error(dw_download_raw(URL, REL), "not in `dw_url_allowlist`")
	expect_length(list.files(s$top, recursive = TRUE), 0L)
})

test_that("a place outside the raw data folder is refused", {
	s <- local_download_session("producer")
	local_fetch(function(url, path) stop("the network was reached"))
	for (place in c("../a.csv.gz", "src/../../a.csv.gz", "src\\..\\..\\a.csv.gz", "/a.csv.gz", "C:/a.csv.gz", "~/a.csv.gz")) {
		e <- expect_error(dw_download_raw(URL, place), "must be inside the raw data folder")
		expect_envelope(e, "dw_download_raw")
	}
	expect_length(list.files(s$top, recursive = TRUE), 0L)
})

test_that("a type of file that cannot be checked, and a call that is not complete, are refused", {
	s <- local_download_session("producer")
	local_fetch(function(url, path) stop("the network was reached"))
	expect_envelope(expect_error(dw_download_raw("https://example.org/a.csv", "src/X/a.csv"), "cannot be checked"))
	expect_envelope(expect_error(dw_download_raw("ftp://example.org/a.csv.gz", REL), "`url` must be one address"))
	expect_envelope(expect_error(dw_download_raw(URL, c(REL, REL)), "`rel_path` must be one path"))
	expect_envelope(expect_error(dw_download_raw(URL, REL, vintage = 2024), "`vintage`"))
	expect_envelope(expect_error(dw_download_raw(URL, REL, overwrite = NA), "`overwrite`"))
	local_state(teamsRawData = NA_character_)
	expect_envelope(expect_error(dw_download_raw(URL, REL), "profile is not loaded"))
})

# ---- a list of files, and its manifest ------------------------------------------

FILES <- data.frame(key = c("a", "b", "c"), url = paste0("https://example.org/", c("a", "b", "c"), ".csv.gz"),
                    rel_path = paste0("src/X/", c("a", "b", "c"), ".csv.gz"), stringsAsFactors = FALSE)
# The text of each file is its address, so each file is different.
by_address <- function(url, path) fake(url)(url, path)
manifest_of <- function(s) {
	f <- list.files(s$records, pattern = "^download\\.json$", recursive = TRUE, full.names = TRUE)
	expect_length(f, 1L)
	jsonlite::read_json(f)
}

test_that("a list downloads all its files, and returns one row for each", {
	s <- local_download_session("producer")
	local_fetch(by_address)
	r <- dw_download_files(FILES, sector = "src", vintage = "2024")
	expect_identical(r$key, FILES$key)
	expect_identical(r$status, rep("new", 3))
	expect_true(all(file.exists(file.path(s$raw, FILES$rel_path))))
	expect_null(attr(r, "record"))   # the profile sets no records folder
	expect_identical(jsonlite::read_json(paste0(file.path(s$raw, FILES$rel_path[2]), ".provenance.json"))$vintage, "2024")
})

test_that("the permission to replace is given file by file", {
	s <- local_download_session("producer")
	local_fetch(by_address)
	dw_download_files(FILES, sector = "src")
	local_fetch(function(url, path) fake(paste(url, "corrected"))(url, path))
	e <- expect_error(dw_download_files(FILES, sector = "src", overwrite = "b"), "2 of 3 files failed")
	expect_envelope(e, "dw_download_files")
	expect_match(conditionMessage(e), "a: .*is different")
	expect_identical(sha(file.path(s$raw, FILES$rel_path[2])), sha_of("https://example.org/b.csv.gz corrected"))
	expect_identical(sha(file.path(s$raw, FILES$rel_path[1])), sha_of("https://example.org/a.csv.gz"))
	expect_envelope(expect_error(dw_download_files(FILES, sector = "src", overwrite = "z"), "not in the list"))
})

test_that("a download leaves a manifest with every file of the list", {
	s <- local_download_session("reviewer", records = TRUE)
	local_fetch(by_address)
	r <- dw_download_files(FILES, sector = "src", vintage = "2024")
	m <- manifest_of(s)
	expect_identical(normalizePath(attr(r, "record"), winslash = "/"),
	                 normalizePath(list.files(s$records, recursive = TRUE, full.names = TRUE), winslash = "/"))
	expect_match(attr(r, "record"), "records/src/runs/[0-9]{8}T[0-9]{6}Z_reviewer_bob/download\\.json$")
	expect_identical(m$format, "dw_download.record/1")
	expect_identical(m[c("sector", "vintage", "mode", "user", "files_listed", "files_failed")],
	                 list(sector = "src", vintage = "2024", mode = "reviewer", user = "bob", files_listed = 3L, files_failed = 0L))
	expect_identical(m$run, basename(dirname(attr(r, "record"))))
	expect_identical(vapply(m$files, function(x) x$key, ""), FILES$key)
	expect_identical(vapply(m$files, function(x) x$file, ""), FILES$rel_path)
	expect_identical(vapply(m$files, function(x) x$sha256, ""), r$sha256)
	expect_identical(names(m$files[[1]]), c("key", "file", "url", "status", "bytes", "sha256", "last_modified", "same_as_deposit", "z", "z_filled_by"))
	# No path of this computer is in the manifest
	expect_false(any(grepl(s$top, readLines(attr(r, "record")), fixed = TRUE)))
})

test_that("the manifest is written when a file fails, and says which and why", {
	s <- local_download_session("reviewer", records = TRUE)
	local_fetch(function(url, path) if (grepl("/b\\.", url)) stop("the server answered 503") else by_address(url, path))
	e <- expect_error(dw_download_files(FILES, sector = "src"), "1 of 3 files failed")
	expect_envelope(e, "dw_download_files")
	expect_match(conditionMessage(e), "Manifest: .*download\\.json")
	m <- manifest_of(s)
	expect_identical(m$files_failed, 1L)
	expect_identical(vapply(m$files, function(x) x$status, ""), c("new", "failed", "new"))
	expect_match(m$files[[2]]$error, "503")
	expect_true(all(file.exists(file.path(s$raw, FILES$rel_path[c(1, 3)]))))
})

test_that("each download has a manifest of its own, and a reviewer's stays on the computer", {
	s <- local_download_session("reviewer", records = TRUE)
	local_fetch(by_address)
	first <- attr(dw_download_files(FILES, sector = "src"), "record")
	was <- readLines(first)
	second <- attr(dw_download_files(FILES, sector = "src"), "record")
	expect_false(identical(first, second))
	expect_identical(readLines(first), was)
	expect_identical(vapply(jsonlite::read_json(second)$files, function(x) x$status, ""), rep("same", 3))
	expect_false(dir.exists(file.path(s$top, "deposit", "records")))
	expect_false(dir.exists(file.path(s$top, "z", "records")))
})

test_that("a producer's manifest is copied to the shared stores, where it is never replaced", {
	s <- local_download_session("producer", records = TRUE)
	# The project folder is beside the deposit here, so the stores get the
	# records under the same path from their own root.
	local_state(teamsFolderCanonical = file.path(s$top, "deposit"))
	local_fetch(by_address)
	r <- dw_download_files(FILES, sector = "src")
	stores <- .dw_run_records_mirrors(s$records, normalizePath(file.path(s$top, "project"), winslash = "/"))
	skip_if(length(stores) == 0L, "no shared store is set for this layout")
	run <- basename(dirname(attr(r, "record")))
	for (store in stores) {
		copy <- file.path(store, "src", "runs", run, "download.json")
		expect_true(file.exists(copy))
		expect_identical(readLines(copy), readLines(attr(r, "record")))
	}
})

test_that("a list that cannot be used is refused before anything is downloaded", {
	s <- local_download_session("producer")
	local_fetch(function(url, path) stop("the network was reached"))
	expect_envelope(expect_error(dw_download_files(FILES[0, ], sector = "src"), "`files` must be a data frame"), "dw_download_files")
	expect_envelope(expect_error(dw_download_files(FILES[c("key", "url")], sector = "src"), "`files` must be a data frame"))
	expect_envelope(expect_error(dw_download_files(rbind(FILES, FILES[1, ]), sector = "src"), "twice"))
	expect_envelope(expect_error(dw_download_files(FILES, sector = "a/b"), "`sector` must be one name"))
	expect_envelope(expect_error(dw_download_files(FILES, sector = "src", vintage = 2024), "`vintage`"))
	expect_length(list.files(s$top, recursive = TRUE), 0L)
})

test_that("a records folder that is not one name stops before anything is downloaded", {
	s <- local_download_session("producer", records = TRUE)
	local_fetch(function(url, path) stop("the network was reached"))
	assign("dw_records_dir", c("a", "b"), envir = globalenv())
	e <- expect_error(dw_download_files(FILES, sector = "src"), "nothing was downloaded")
	expect_envelope(e, "dw_download_files")
	expect_length(list.files(s$top, recursive = TRUE), 0L)
})
