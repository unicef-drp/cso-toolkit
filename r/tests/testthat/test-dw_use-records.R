# What dw_use() leaves behind: a record of a file that has none, a line in
# reads.yml and the section "Files read" of the report. The parity case
# read_records compares the three languages; here is the rest: which changes of
# a file are not told, records that cannot be read or written, the folder of
# the records, what is not known, and the setting that turns it off.
# Mirrors: python/tests/test_dw_use_records.py, stata/tests/test_dw_use_records.do.

skip_if_not_installed("digest")
skip_if_not_installed("jsonlite")
skip_if_not_installed("yaml")

local_reads <- function(mode = "producer", env = parent.frame()) {
	top <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
	for (f in c("teams/raw/ed", "teams/wrk", "z", "project")) dir.create(file.path(top, f), recursive = TRUE)
	local_state(dw_mode = mode, teamsRawData = file.path(top, "teams/raw"), teamsRawDataCanonical = file.path(top, "teams/raw"),
	            teamsWrkData = file.path(top, "teams/wrk"), teamsWrkDataCanonical = file.path(top, "teams/wrk"),
	            teamsFolder = file.path(top, "teams"), teamsFolderCanonical = file.path(top, "teams"),
	            dwZDrive = file.path(top, "z"), dw_z_available = FALSE, .frame = env)
	withr::local_options(dw.verbose = FALSE, dw.debug = FALSE, .local_envir = env)
	withr::local_envvar(USERNAME = "ana", CSO_USER_ID = NA, CSO_RUN_DIR = NA, .local_envir = env)
	assign("dw_records_dir", file.path(top, "records"), envir = globalenv())
	withr::defer(suppressWarnings(rm("dw_records_dir", "projectFolder", envir = globalenv())), envir = env)
	top
}
put <- function(f, text) { con <- file(f, "wb"); on.exit(close(con)); writeBin(charToRaw(text), con); f }
side <- function(f) paste0(f, ".provenance.json")
sha <- function(f) digest::digest(file = f, algo = "sha256")

test_that("a file with the other line endings is the same file; an Office file that changed is not told", {
	top <- local_reads()
	lf <- put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\n")
	crlf <- put(file.path(top, "other.csv"), "id,v\r\nx,1\r\n")
	put(side(lf), sprintf("{\"sha256\": \"%s\"}", sha(crlf)))
	expect_no_warning(dw_use(lf))
	skip_if_not_installed("writexl"); skip_if_not_installed("readxl")
	x <- file.path(top, "teams/raw/ed/a.xlsx")
	writexl::write_xlsx(data.frame(id = "x", v = 1), x)
	put(side(x), "{\"sha256\": \"00\"}")
	expect_no_warning(dw_use(x))
	expect_identical(yaml::read_yaml(file.path(top, "records/ed/reads.yml"))$files[["raw/ed/a.xlsx"]]$record, "found")
})

test_that("a workbook's record gives the rows and columns of its first sheet, and says so", {
	skip_if_not_installed("writexl"); skip_if_not_installed("readxl")
	top <- local_reads()
	x <- file.path(top, "teams/raw/ed/a.xlsx")
	writexl::write_xlsx(list(one = data.frame(id = c("x", "y"), v = 1:2), two = data.frame(z = 1)), x)
	dw_use(x)
	expect_identical(jsonlite::fromJSON(side(x))$schema, list(rows = 2L, cols = 2L, columns = c("id", "v"), sheet = 1L))
})

test_that("with options for the reader the rows and columns are not known", {
	top <- local_reads()
	f <- put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\ny,2\n")
	dw_use(f, nrows = 1)
	r <- jsonlite::fromJSON(side(f))
	expect_true("schema" %in% names(r))
	expect_null(r$schema)
	expect_identical(r$sha256, sha(f))
})

test_that("a record that cannot be read is left as it is", {
	top <- local_reads()
	f <- put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\n")
	put(side(f), "not a record")
	expect_no_warning(dw_use(f))
	expect_identical(readLines(side(f), warn = FALSE), "not a record")
})

test_that("a record or a list that cannot be written is a warning, and the data are returned", {
	top <- local_reads("reviewer")
	f <- put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\n")
	put(file.path(top, "records"), "a file where the folder should be")
	codes <- character(0)
	got <- withCallingHandlers(dw_use(f), warning = function(w) {
		codes <<- c(codes, regmatches(conditionMessage(w), regexpr("USE_[A-Z_]+", conditionMessage(w)))); invokeRestart("muffleWarning")
	})
	expect_identical(got$id, "x")
	expect_true(length(codes) > 0L && all(codes == "USE_RECORD_NOT_WRITTEN"))
	expect_identical(list.files(file.path(top, "teams"), recursive = TRUE), "raw/ed/a.csv")
})

test_that("a records folder given by a relative path is below the project's folder", {
	top <- local_reads("reviewer")
	assign("dw_records_dir", "records", envir = globalenv())
	assign("projectFolder", file.path(top, "project"), envir = globalenv())
	dw_use(put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\n"))
	expect_setequal(list.files(file.path(top, "project"), recursive = TRUE),
	                paste0("records/ed/", c("read/a.csv.json", "reads.yml", "report_reviewer.md")))
})

test_that("dw_record_reads turns it off, `record` goes before it, and another value stops", {
	top <- local_reads()
	f <- put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\n")
	assign("dw_record_reads", FALSE, envir = globalenv())
	dw_use(f)
	expect_false(file.exists(side(f)) || dir.exists(file.path(top, "records")))
	dw_use(f, record = TRUE)
	expect_true(file.exists(side(f)))
	assign("dw_record_reads", "yes", envir = globalenv())
	expect_error(dw_use(f), "dw_record_reads")
	expect_error(dw_use(f, record = NA), "`record`")
})

test_that("a session with no mode, and a file outside the deposit, leave nothing", {
	top <- local_reads()
	dw_use(put(file.path(top, "project/a.csv"), "id,v\nx,1\n"))
	f <- put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\n")
	rm("dw_mode", envir = globalenv())
	dw_use(f)
	expect_setequal(list.files(top, recursive = TRUE), c("project/a.csv", "teams/raw/ed/a.csv"))
})

test_that("the SHA-256 of a file is calculated once in a session, and again when the file changes", {
	top <- local_reads()
	f <- put(file.path(top, "teams/raw/ed/a.csv"), "id,v\nx,1\n")
	Sys.setFileTime(f, Sys.time() - 60)
	n <- 0L
	real <- .dw_sha256_file
	testthat::local_mocked_bindings(.dw_sha256_file = function(p) { n <<- n + 1L; real(p) })
	one <- .dw_sha_once(f)
	expect_identical(.dw_sha_once(f), one)
	expect_identical(n, 1L)
	put(f, "id,v\nx,22\n")
	expect_false(identical(.dw_sha_once(f), one))
	expect_identical(n, 2L)
})
