# dw_unzip(): the files of a zip, beside it, each with a record. The parity
# case unzip compares the three languages; here is the rest: the names that are
# refused, the zip formats, a file placed by hand, a zip whose record is of
# another content, a copy that fails, and what stops the call.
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
