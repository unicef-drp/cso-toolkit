# dw_unzip(): the files of a zip, beside it, each with a record. The parity
# case unzip compares the three languages; here is the rest: the names that are
# refused, the zip formats, a file placed by hand, a zip whose record is of
# another content, a copy that fails, what stops the call, and what it leaves in
# reads.yml (parity case unzip_reads has the main path).
# Mirrors: python/tests/test_dw_unzip.py, stata/tests/test_dw_unzip.do.

skip_if_not_installed("digest")
skip_if_not_installed("jsonlite")

# A producer's session in temporary folders, with these zips in raw/src.
local_zips <- function(..., mode = "producer", env = parent.frame()) {
	top <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
	raw <- file.path(top, "teams/raw")
	for (f in c(file.path(raw, "src"), file.path(top, "z"))) dir.create(f, recursive = TRUE)
	local_state(dw_mode = mode, teamsRawData = raw, teamsRawDataCanonical = raw, teamsFolder = file.path(top, "teams"),
	            teamsFolderCanonical = file.path(top, "teams"), dwZDrive = file.path(top, "z"), dw_z_available = TRUE, .frame = env)
	withr::local_options(dw.verbose = FALSE, dw.debug = FALSE, .local_envir = env)
	withr::local_envvar(USERNAME = "ana", CSO_USER_ID = NA, CSO_RUN_DIR = NA, .local_envir = env)
	for (f in c(...)) file.copy(fixture_path("download", f), file.path(raw, "src", f))
	list(top = top, raw = raw, z = file.path(top, "z/raw"))
}
code_of <- function(expr) tryCatch({ expr; "ok" }, error = function(e) conditionMessage(e))
# The same, with a folder for records. reads(): the files listed in it.
local_records <- function(..., mode = "producer", env = parent.frame()) {
	s <- local_zips(..., mode = mode, env = env)
	assign("dw_records_dir", file.path(s$top, "records"), envir = globalenv())
	withr::defer(suppressWarnings(rm("dw_records_dir", envir = globalenv())), envir = env)
	s
}
reads <- function(s, folder) yaml::read_yaml(file.path(s$top, "records", folder, "reads.yml"))$files
codes_of <- function(expr) {
	codes <- character(0)
	withCallingHandlers(expr, warning = function(w) {
		codes <<- c(codes, regmatches(conditionMessage(w), regexpr("[A-Z]+(_[A-Z]+)+", conditionMessage(w)))); invokeRestart("muffleWarning")
	})
	codes
}
json <- function(f) jsonlite::fromJSON(f, simplifyVector = FALSE)

test_that("a name that would save a file elsewhere, twice, or as a record is refused, and nothing is saved", {
	s <- local_zips("names_outside.zip", "names_twice.zip", "names_kept.zip")
	was <- list.files(s$top, recursive = TRUE)
	expect_match(code_of(dw_unzip("src/names_outside.zip")), "outside the zip's folder")
	expect_match(code_of(dw_unzip("src/names_twice.zip")), "two files have the same name")
	expect_match(code_of(dw_unzip("src/names_kept.zip")), "for its own files")
	expect_identical(list.files(s$top, recursive = TRUE), was)
	# The other file can still be named.
	for (z in c("names_outside", "names_kept")) expect_identical(dw_unzip(paste0("src/", z, ".zip"), files = "good.csv")$file, paste0("src/", z, "/good.csv"))
	expect_false(file.exists(file.path(s$raw, "outside.csv")))
})

test_that("a zip with a password stops with COPY_DAMAGED, and a zip64 file is extracted", {
	s <- local_zips("password.zip", "zip64.zip")
	e <- tryCatch(dw_unzip("src/password.zip"), error = identity)
	expect_match(conditionMessage(e), "COPY_DAMAGED")
	expect_false(dir.exists(file.path(s$raw, "src/password")))
	got <- dw_unzip("src/zip64.zip")
	expect_identical(got[c("status", "bytes", "same_as_deposit")], data.frame(status = "new", bytes = 9, same_as_deposit = TRUE))
	expect_identical(readLines(got$path), c("id,v", "x,1"))
})

test_that("a file placed by hand with the same content is kept, and its record does not say who saved it", {
	s <- local_zips("zip64.zip")
	dir.create(file.path(s$raw, "src/zip64"))
	writeBin(charToRaw("id,v\nx,1\n"), file.path(s$raw, "src/zip64/good.csv"))
	expect_identical(dw_unzip("src/zip64.zip")$status, "same")
	r <- json(file.path(s$raw, "src/zip64/good.csv.provenance.json"))
	expect_null(r$user)
	expect_null(r$written_at)
	expect_identical(r$metadata$zip, "raw/src/zip64.zip")
	expect_null(r$metadata$url)
	expect_true(file.exists(file.path(s$z, "src/zip64/good.csv")))
})

test_that("a zip whose record is of another content: a warning, and nothing is taken from that record", {
	s <- local_zips("zip64.zip")
	writeLines('{"sha256": "00", "vintage": "2024", "metadata": {"url": "https://example.org/a.zip", "fetched_at": "2026-01-01T00:00:00Z"}}',
	           file.path(s$raw, "src/zip64.zip.provenance.json"))
	expect_warning(dw_unzip("src/zip64.zip"), "USE_FILE_CHANGED")
	r <- json(file.path(s$raw, "src/zip64/good.csv.provenance.json"))
	expect_null(r$metadata$url)
	expect_null(r$vintage)
})

test_that("a copy to Z: that fails is a warning, and the next call completes it", {
	s <- local_zips("zip64.zip")
	dir.create(file.path(s$z, "src"), recursive = TRUE)
	writeLines("a file where the folder should be", file.path(s$z, "src/zip64"))
	expect_warning(got <- dw_unzip("src/zip64.zip"), "DOWNLOAD_COPY_FAILED")
	expect_identical(got$status, "new")
	unlink(file.path(s$z, "src/zip64"))
	expect_identical(dw_unzip("src/zip64.zip")$status, "same")
	expect_true(all(file.exists(file.path(s$z, "src/zip64", c("good.csv", "good.csv.provenance.json", "unzip_manifest.json")))))
})

test_that("the zip may be given by a full path in the raw data folder, and nowhere else", {
	s <- local_zips("zip64.zip")
	expect_identical(dw_unzip(file.path(s$raw, "src/zip64.zip"))$file, "src/zip64/good.csv")
	other <- file.path(s$top, "a.zip"); file.copy(fixture_path("download/zip64.zip"), other)
	for (p in c(other, "src/../../a.zip")) expect_match(code_of(dw_unzip(p)), "must be inside the raw data folder")
})

test_that("arguments that cannot be used, and a session with no profile, stop the call", {
	s <- local_zips("zip64.zip")
	expect_match(code_of(dw_unzip(character(0))), "`path` must be one path")
	expect_match(code_of(dw_unzip("src/zip64.zip", files = 1)), "`files` must be names")
	expect_match(code_of(dw_unzip("src/zip64.zip", overwrite = NA)), "`overwrite` must be TRUE or FALSE")
	rm("teamsRawData", envir = globalenv())
	expect_match(code_of(dw_unzip("src/zip64.zip")), "profile is not loaded")
	expect_false(dir.exists(file.path(s$raw, "src/zip64")))
})

test_that("a zip at the top of the raw data folder is listed, and a file of it is not", {
	skip_if_not_installed("yaml")
	s <- local_records("zip64.zip")
	file.rename(file.path(s$raw, "src/zip64.zip"), file.path(s$raw, "zip64.zip"))
	got <- dw_unzip("zip64.zip")
	dw_use(got$path)
	listed <- list.files(file.path(s$top, "records"), pattern = "reads.yml", recursive = TRUE)
	expect_identical(unlist(lapply(dirname(listed), function(d) names(reads(s, d)))), "raw/zip64.zip")
	# Nor does it leave an empty folder.
	expect_identical(list.dirs(file.path(s$top, "records"), full.names = FALSE, recursive = FALSE), "_root")
})

test_that("a file whose zip is listed with another content keeps its line, as nothing else names it", {
	skip_if_not_installed("yaml")
	s <- local_records("zip64.zip")
	got <- dw_unzip("src/zip64.zip")
	f <- file.path(s$top, "records/src/reads.yml")
	text <- readLines(f)
	writeLines(sub("sha256: \"[0-9a-f]+\"", paste0("sha256: \"", strrep("0", 64), "\""), text), f)
	dw_use(got$path)
	expect_identical(sort(names(reads(s, "src"))), c("raw/src/zip64.zip", "raw/src/zip64/good.csv"))
})

test_that("a list that cannot be written is a warning, and the files are extracted", {
	s <- local_records("zip64.zip")
	writeLines("a file where the folder should be", file.path(s$top, "records"))
	codes <- codes_of(got <- dw_unzip("src/zip64.zip"))
	expect_identical(got$status, "new")
	expect_true(length(codes) > 0L && all(codes == "USE_RECORD_NOT_WRITTEN"))
})

test_that("a setting that cannot be used stops the call before anything is saved", {
	s <- local_records("zip64.zip")
	withr::defer(suppressWarnings(rm("dw_record_reads", "dw_fill_z", envir = globalenv())))
	assign("dw_record_reads", "yes", envir = globalenv())
	expect_match(code_of(dw_unzip("src/zip64.zip")), "[cso_toolkit.dw_unzip] `dw_record_reads` must be", fixed = TRUE)
	rm("dw_record_reads", envir = globalenv())
	assign("dw_fill_z", "some", envir = globalenv())
	expect_match(code_of(dw_unzip("src/zip64.zip")), "[cso_toolkit.dw_unzip] Unknown dw_fill_z", fixed = TRUE)
	expect_false(dir.exists(file.path(s$raw, "src/zip64")) || dir.exists(file.path(s$top, "records")))
})
