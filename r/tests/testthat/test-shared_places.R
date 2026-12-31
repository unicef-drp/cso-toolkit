# Where a file's place is below another root (the sandbox, the deposit, Z:),
# and when two records are the same record. The parity case `shared_places`
# checks the same through dw_verify_z(), dw_use() and dw_fetch_inputs().

rel <- function(...) csotoolkit:::.dw_rel_under(...)
swap <- function(...) csotoolkit:::.dw_swap_root(...)

test_that("a path is inside a folder only when whole folder names match", {
	d <- normalizePath(local_tempdir(), winslash = "/")
	root <- file.path(d, "DW (1)+2")
	expect_identical(rel(file.path(root, "a/b c.csv"), root), "a/b c.csv")
	expect_identical(rel(root, root), "")
	expect_identical(rel(paste0(root, "/"), root), "")
	expect_identical(rel(file.path(root, "a.csv"), paste0(root, "/")), "a.csv")
	expect_true(is.na(rel(paste0(root, "-old/a.csv"), root)))
	expect_true(is.na(rel(d, root)))
	expect_true(is.na(rel(file.path(root, "a.csv"), NA_character_)))
	expect_identical(swap(file.path(root, "a/b.csv"), root, file.path(d, "z")), file.path(d, "z/a/b.csv"))
	expect_identical(swap(root, root, file.path(d, "z")), file.path(d, "z"))
	expect_true(is.na(swap(file.path(root, "a.csv"), root, NA_character_)))
})

test_that("the root of a drive, a network share and letter case", {
	skip_on_os(c("mac", "linux", "solaris"))
	free <- setdiff(paste0(LETTERS, ":/"), paste0(LETTERS, ":/")[dir.exists(paste0(LETTERS, ":/"))])
	skip_if(!length(free), "no free drive letter")
	q <- free[1]
	expect_identical(rel(paste0(q, "a/b.csv"), q), "a/b.csv")
	expect_identical(rel(paste0(q, "a/b.csv"), sub("/", "", q)), "a/b.csv")
	expect_identical(swap("C:/none such/x/b.csv", "C:/none such", q), paste0(q, "x/b.csv"))
	expect_identical(swap("C:/none such", "C:/none such", q), q)
	expect_identical(rel("C:/None SUCH/X/b.csv", "c:/none such"), "X/b.csv")
	expect_identical(.normalize_for_comparison("C:/none such/b.csv"), "C:/none such/b.csv")
})

test_that("on Linux and macOS letter case matters", {
	skip_on_os("windows")
	d <- normalizePath(local_tempdir())
	expect_true(is.na(rel(file.path(d, "TEAMS/a.csv"), file.path(d, "teams"))))
	expect_identical(rel("/none/a.csv", "/"), "none/a.csv")
	expect_identical(swap("/none/a.csv", "/none", "/"), "/a.csv")
	expect_identical(rel("/none/a.csv", "/none"), "a.csv")
})

test_that("a producer's read falls back to the deposit, not to a folder beside it", {
	d <- normalizePath(local_tempdir(), winslash = "/")
	for (f in c("dep (1)+2/a", "dep (1)+2-old")) dir.create(file.path(d, f), recursive = TRUE)
	writeLines(c("v", "1"), file.path(d, "dep (1)+2/a/x.csv"))
	writeLines(c("v", "9"), file.path(d, "dep (1)+2-old/x.csv"))
	local_state(dw_mode = "producer", teamsRawData = file.path(d, "raw"),
	            teamsRawDataCanonical = file.path(d, "dep (1)+2"))
	expect_equal(suppressMessages(dw_use(file.path(d, "raw/a/x.csv")))$v, 1)
	expect_error(suppressMessages(dw_use(file.path(d, "raw-old/x.csv"))), "not found", ignore.case = TRUE)
})

test_that("two records are the same but for the mark of a copy to Z:", {
	d <- local_tempdir()
	n <- 0L
	put <- function(text, name = "x.csv.provenance.json") {
		n <<- n + 1L
		dir.create(file.path(d, n))
		f <- file.path(d, n, name)
		writeLines(text, f)
		f
	}
	same <- function(a, b) csotoolkit:::.dw_same_record(a, b)
	plain <- put('{"user": "p", "metadata": {"n": [1, 2], "note": null}}')
	marked <- put('{"metadata": {"note": null, "n": [1, 2]}, "user": "p", "z_copy": {"by": "r"}}')
	expect_true(same(plain, marked))
	expect_true(same(marked, plain))
	expect_true(same(marked, put('{"user": "p", "metadata": {"n": [1, 2], "note": null}, "z_copy": {"by": "s"}}')))
	# something else differs
	expect_false(same(plain, put('{"user": "q", "metadata": {"n": [1, 2], "note": null}, "z_copy": {}}')))
	expect_false(same(plain, put('{"user": "p", "metadata": {"n": [2, 1], "note": null}, "z_copy": {}}')))
	expect_false(same(plain, put('{"user": "p", "metadata": {"n": [1, 2], "note": null, "z_copy": 1}, "z_copy": {}}')))
	expect_false(same(plain, put('{"user": "p", "metadata": {"n": [1, 2]}, "z_copy": {}}')))
	# no mark in either: the bytes decide
	expect_false(same(plain, put('{"metadata": {"n": [1, 2], "note": null}, "user": "p"}')))
	# not records, not readable, not there
	expect_false(same(plain, put("not json")))
	expect_false(same(plain, put("[1]")))
	expect_false(same(put('{"a": 1}', "x.json"), put('{"a": 1, "z_copy": {}}', "x.json")))
	expect_false(same(plain, file.path(d, "none.provenance.json")))
})
