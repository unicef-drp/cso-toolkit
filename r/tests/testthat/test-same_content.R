# An Excel file that SharePoint repackaged is the same file (#679): what
# dw_save() records, the publisher's check, and a reviewer's read. The parity
# case same_content compares dw_use() and dw_verify_z() in the three languages.
# Mirrors: python/tests/test_same_content.py, stata/tests/test_same_content.do.

skip_if_not_installed("digest")
skip_if_not_installed("jsonlite")
skip_if_not_installed("yaml")
skip_if_not_installed("readxl")

book <- function(n) test_path("fixtures", "workbook", paste0(n, ".xlsx"))
side <- function(f) paste0(f, ".provenance.json")

# A workbook in the deposit and on Z:, with the producer's records of it.
local_book <- function(on_teams, on_z = "as_saved", with = TRUE, mode = "producer", env = parent.frame()) {
	top <- normalizePath(withr::local_tempdir(.local_envir = env), winslash = "/")
	for (f in c("teams/raw", "teams/wrk/s1", "z/wrk/s1", "sand/raw", "sand/wrk")) dir.create(file.path(top, f), recursive = TRUE)
	here <- file.path(top, if (mode == "reviewer") "sand" else "teams")
	local_state(dw_mode = mode, teamsFolder = here, teamsFolderCanonical = file.path(top, "teams"),
	            teamsRawData = file.path(here, "raw"), teamsRawDataCanonical = file.path(top, "teams/raw"),
	            teamsWrkData = file.path(here, "wrk"), teamsWrkDataCanonical = file.path(top, "teams/wrk"),
	            dwZDrive = file.path(top, "z"), dw_z_available = TRUE, .frame = env)
	withr::local_options(dw.verbose = FALSE, dw.debug = FALSE, .local_envir = env)
	withr::local_envvar(USERNAME = "ana", CSO_USER_ID = NA, CSO_RUN_DIR = NA, .local_envir = env)
	assign("dw_records_dir", file.path(top, "records"), envir = globalenv())
	withr::defer(suppressWarnings(rm("dw_records_dir", envir = globalenv())), envir = env)
	x <- file.path(top, "teams/wrk/s1/x.xlsx"); z <- file.path(top, "z/wrk/s1/x.xlsx")
	file.copy(book(on_teams), x); file.copy(book(on_z), z)
	r <- list(user = "ana", written_at = "2026-12-28T10:00:00Z", sha256 = .dw_sha256_file(book("as_saved")))
	if (with) r$content_sha256 <- .dw_content_sha256(book("as_saved"))
	for (f in c(x, z)) jsonlite::write_json(r, side(f), auto_unbox = TRUE)
	list(top = top, x = x, z = z)
}
# The codes of a call, each once, in order.
codes <- function(call) {
	dw_warnings(clear = TRUE)
	suppressWarnings(suppressMessages(call))
	sort(unique(dw_warnings(clear = TRUE)$code), method = "radix")
}
published <- function(p) codes(dw_publish(p$x, "IND_X", "2026-01", "s1"))

test_that("dw_save() records the checksum of a workbook's content, after its SHA-256", {
	skip_if_not_installed("writexl")
	p <- local_book("as_saved")
	f <- file.path(p$top, "teams/wrk/s1/new.xlsx")
	suppressMessages(dw_save(data.frame(id = c("a", "b"), v = 1:2), f, isid = "id"))
	r <- jsonlite::fromJSON(side(f))
	expect_identical(r$content_sha256, .dw_content_sha256(f))
	expect_identical(names(r)[match("sha256", names(r)) + 1L], "content_sha256")
	g <- file.path(p$top, "teams/wrk/s1/new.csv")
	suppressMessages(dw_save(data.frame(id = c("a", "b"), v = 1:2), g, isid = "id"))
	expect_false("content_sha256" %in% names(jsonlite::fromJSON(side(g))))
})

test_that("a publisher is not told of a repackaged workbook, and is told of a changed one", {
	expect_identical(published(local_book("repackaged")), character(0))
	expect_identical(published(local_book("one_cell")), c("PUBLISH_COPIES_DIFFER", "PUBLISH_RECORD_DIFFERS"))
	expect_identical(published(local_book("one_cell", "one_cell")), "PUBLISH_RECORD_DIFFERS")
})

test_that("without the checksum of the content, a workbook that differs from its record is not told", {
	expect_identical(published(local_book("one_cell", "one_cell", with = FALSE)), character(0))
})

test_that("a damaged workbook has no checksum, and is not the same as another", {
	whole <- readBin(book("as_saved"), "raw", 1e6)
	d <- withr::local_tempdir()
	a <- file.path(d, "a.xlsx"); b <- file.path(d, "b.xlsx")
	writeBin(whole[seq_len(length(whole) %/% 2)], a); writeBin(whole[1:100], b)
	expect_identical(c(.dw_content_sha256(a), .dw_content_sha256(b)), c(NA_character_, NA_character_))
	expect_false(.dw_same_record(a, b))
})

test_that("a review finds the same workbook on Z:, or another", {
	z_of <- function(p) .dw_z_check("dw_use", p$x, "not reproduced", NA_character_, "none")$status
	p <- local_book("repackaged", mode = "reviewer")
	expect_identical(codes(expect_identical(z_of(p), "same")), character(0))
	p <- local_book("one_cell", mode = "reviewer")
	expect_identical(codes(expect_identical(z_of(p), "differs")), "REVIEW_Z_DIFFERS")
})

test_that("a repackaged workbook is added to Z: when it is not there, and a changed one is not", {
	p <- local_book("repackaged", mode = "reviewer")
	unlink(c(p$z, side(p$z)))
	expect_identical(codes(dw_use(p$x, fill_z = "all")), c("REVIEW_Z_FILLED", "USE_COPIES_DIFFER"))  # missing when it was read
	expect_identical(.dw_sha256_file(p$z), .dw_sha256_file(p$x))
	p <- local_book("one_cell", mode = "reviewer")
	unlink(c(p$z, side(p$z)))
	expect_true("REVIEW_Z_NOT_FILLED" %in% codes(dw_use(p$x, fill_z = "all")))
	expect_false(file.exists(p$z))
})
