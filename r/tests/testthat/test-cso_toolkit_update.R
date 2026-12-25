# cso_toolkit_update(): the whole update of a consumer repository, up to
# the commit. Offline: a throwaway upstream repository with tags v0.1.0 and
# v0.2.0 stands in for cso-toolkit, read through `toolkit_source`; a
# consumer repository (git, branch main) holds 00_functions/ at v0.1.0.
# v0.2.0 changes a.R, b.R and p.py, drops gone.R and kept.R, and adds n.R
# (the replacement for gone.R) and x.R. The consumer edited b.R and kept.R
# and lists both under local_edits.
# Mirror: python/tests/test_cso_toolkit_update.py.

uput <- function(d, rel, text) {
	p <- file.path(d, rel)
	dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
	writeBin(charToRaw(text), p)
}

ubytes <- function(f) readBin(f, "raw", n = file.info(f)$size)

U_NEWS_1 <- "# NEWS\n\n## v0.1.0 (2026-01-01)\n\n### Added\n\n- first release\n"
U_NEWS_2 <- paste0("# NEWS\n\n## v0.2.0 (2026-02-01)\n\n### Changed\n\n- a.R now returns a list\n\n",
                   "### Removed\n\n- gone.R, replaced by n.R; kept.R\n\n",
                   "## v0.1.0 (2026-01-01)\n\n### Added\n\n- first release\n")

upd_upstream <- function(removed = NULL, .frame = parent.frame()) {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	d <- tempfile("upd_up_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = .frame)
	dir.create(d)
	uput(d, "r/DESCRIPTION", "Package: csotoolkit\nVersion: 0.0.1\n")
	for (f in c("a", "b", "c", "gone", "kept")) uput(d, paste0("r/R/", f, ".R"), sprintf("# %s at v0.1.0\n", f))
	uput(d, "python/src/p.py", "# p at v0.1.0\n")
	uput(d, "NEWS.md", U_NEWS_1)
	test_git(d, "init", "--quiet")
	test_git(d, "add", "-A")
	test_git(d, "commit", "--quiet", "-m", "v0.1.0")
	test_git(d, "tag", "v0.1.0")
	for (f in c("a", "b")) uput(d, paste0("r/R/", f, ".R"), sprintf("# %s at v0.2.0\n", f))
	for (f in c("n", "x")) uput(d, paste0("r/R/", f, ".R"), sprintf("# %s, new in v0.2.0\n", f))
	uput(d, "python/src/p.py", "# p at v0.2.0\n")
	unlink(file.path(d, c("r/R/gone.R", "r/R/kept.R")))
	uput(d, "NEWS.md", U_NEWS_2)
	if (!is.null(removed)) uput(d, "conformance/removed_names.json", removed)
	test_git(d, "add", "-A")
	test_git(d, "commit", "--quiet", "-m", "v0.2.0")
	test_git(d, "tag", "-a", "v0.2.0", "-m", "v0.2.0")
	d
}

U_MANIFEST <- paste0(
	"# Vendoring manifest\n",
	"source: \"unicef-drp/cso-toolkit\"\n",
	"pulled_version: \"v0.1.0\"\n",
	"pulled_date: \"2026-01-02\"\n",
	"pulled_by: \"someone\"\n",
	"\n",
	"vendored:\n",
	"  - a.R\n  - b.R\n  - c.R\n  - gone.R   # replaced upstream\n  - kept.R\n  - p.py\n",
	"\n",
	"local_edits:\n  - b.R\n  - kept.R\n")

# A consumer repository on branch main, one commit. `files_block` adds a
# files: block with the hashes of the vendored files; `check` writes
# tools/check with that shell body.
upd_repo <- function(up, files_block = FALSE, check = NULL, manifest = U_MANIFEST,
                     .frame = parent.frame()) {
	d <- tempfile("upd_repo_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = .frame)
	fd <- file.path(d, "00_functions")
	dir.create(fd, recursive = TRUE)
	sha <- test_git(up, "rev-list", "-n", "1", "v0.1.0")
	for (f in c("a.R", "b.R", "c.R", "gone.R", "kept.R")) {
		writeBin(.cso_git_blob(up, sha, paste0("r/R/", f)), file.path(fd, f))
	}
	writeBin(.cso_git_blob(up, sha, "python/src/p.py"), file.path(fd, "p.py"))
	uput(fd, "b.R", "# b at v0.1.0, edited here\n")
	uput(fd, "kept.R", "# kept at v0.1.0, edited here\n")
	if (isTRUE(files_block)) {
		fs <- c("a.R", "b.R", "c.R", "gone.R", "kept.R", "p.py")
		h <- vapply(fs, function(f) digest::digest(ubytes(file.path(fd, f)), algo = "sha256",
		                                           serialize = FALSE), character(1))
		manifest <- paste0(manifest, "\nfiles:\n", paste0(sprintf("  %s: \"%s\"\n", fs, h), collapse = ""))
	}
	uput(fd, ".toolkit_manifest.yml", manifest)
	uput(d, "README.md", "# consumer\n")
	if (!is.null(check)) uput(d, "tools/check", check)
	test_git(d, "init", "--quiet")
	test_git(d, "symbolic-ref", "HEAD", "refs/heads/main")
	for (kv in list(c("user.name", "test"), c("user.email", "test@example.org"),
	                c("core.autocrlf", "false"), c("commit.gpgsign", "false"))) {
		test_git(d, "config", kv[1], kv[2])
	}
	test_git(d, "add", "-A")
	test_git(d, "commit", "--quiet", "-m", "vendor-v0.1.0")
	fd
}

umf <- function(fd) readLines(file.path(fd, ".toolkit_manifest.yml"))
uhead <- function(fd) test_git(dirname(fd), "rev-parse", "HEAD")
ubranch <- function(fd) test_git(dirname(fd), "symbolic-ref", "--short", "HEAD")
ubranches <- function(fd) sort(test_git(dirname(fd), "for-each-ref", shQuote("--format=%(refname:short)"), "refs/heads"))
ucommit <- function(fd) sub("\n+$", "", paste(test_git(dirname(fd), "log", "-1", "--format=%B"), collapse = "\n"))
uchanged <- function(fd) test_git(dirname(fd), "show", "--name-status", "--format=", "HEAD")

UPD_MESSAGE <- c(
	"Update cso-toolkit v0.1.0 -> v0.2.0",
	"",
	"Release: unicef-drp/cso-toolkit v0.2.0 (%SHA7%)",
	"Updated: a.R, p.py",
	"Added: n.R",
	"Dropped: gone.R",
	"Skipped, local edits: b.R",
	"Kept, not in v0.2.0 (edited here, or not from v0.1.0): kept.R",
	"New in v0.2.0, not taken: x.R",
	"Verified: 4 vendored file(s) match v0.2.0, line endings aside; the files: block matches the files on disk",
	"Tests: passed: git --version")

test_that("update: branch, drop, add, pull, verify, tests, commit; push and PR printed, not run", {
	up <- upd_upstream()
	fd <- upd_repo(up, files_block = TRUE)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	main <- uhead(fd)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", add = "n.R", test_command = c("git", "--version"),
	                                           toolkit_source = up, verbose = FALSE))
	sha7 <- substr(test_git(up, "rev-list", "-n", "1", "v0.2.0"), 1, 7)
	# The branch, made from main, which is untouched.
	expect_identical(ubranch(fd), "chore/vendor-cso-toolkit-v0.2.0")
	expect_identical(test_git(dirname(fd), "rev-parse", "main"), main)
	expect_identical(test_git(dirname(fd), "rev-parse", "HEAD~1"), main)
	expect_identical(res$commit, uhead(fd))
	expect_identical(res$base, "main")
	# The commit: message and files.
	expect_identical(ucommit(fd), paste(sub("%SHA7%", sha7, UPD_MESSAGE, fixed = TRUE), collapse = "\n"))
	expect_identical(sort(uchanged(fd)), sort(c("M\t00_functions/.toolkit_manifest.yml", "M\t00_functions/a.R",
	                                            "D\t00_functions/gone.R", "A\t00_functions/n.R",
	                                            "M\t00_functions/p.py")))
	expect_identical(length(test_git(dirname(fd), "status", "--porcelain")), 0L)
	# The files: the tag's bytes; local edits kept.
	expect_identical(ubytes(file.path(fd, "a.R")), charToRaw("# a at v0.2.0\n"))
	expect_identical(ubytes(file.path(fd, "n.R")), charToRaw("# n, new in v0.2.0\n"))
	expect_identical(ubytes(file.path(fd, "b.R")), charToRaw("# b at v0.1.0, edited here\n"))
	expect_identical(ubytes(file.path(fd, "kept.R")), charToRaw("# kept at v0.1.0, edited here\n"))
	expect_false(file.exists(file.path(fd, "gone.R")))
	expect_false(file.exists(file.path(fd, "x.R")))
	# The manifest: vendored: edited in place, re-pinned, files: block exact.
	l <- umf(fd)
	expect_identical(l[seq(grep("^vendored:", l), grep("^local_edits:", l) - 2L)],
	                 c("vendored:", "  - a.R", "  - b.R", "  - c.R", "  - kept.R", "  - p.py", "  - n.R"))
	expect_true("pulled_version: \"v0.2.0\"" %in% l)
	fb <- l[seq(grep("^files:", l) + 1L, length(l))]
	expect_identical(sub(":.*$", "", trimws(fb)), c("a.R", "b.R", "c.R", "kept.R", "p.py", "n.R"))
	# The lists, the pull-request body and the printed commands.
	expect_identical(res$updated, c("a.R", "p.py"))
	expect_identical(res$added, "n.R")
	expect_identical(res$dropped, "gone.R")
	expect_identical(res$skipped, "b.R")
	expect_identical(res$kept, "kept.R")
	expect_identical(res$not_taken, "x.R")
	gitdir <- test_git(dirname(fd), "rev-parse", "--absolute-git-dir")
	expect_identical(res$pr_body_file, file.path(gitdir, "CSO_TOOLKIT_UPDATE_PR.md"))
	body <- rawToChar(ubytes(res$pr_body_file))
	expect_identical(body, res$pr_body)
	expect_match(body, "^Updates the vendored cso-toolkit from v0.1.0 to v0.2.0 \\(unicef-drp/cso-toolkit, commit `[0-9a-f]{7}`\\)")
	expect_match(body, "\n- Dropped: gone.R\n", fixed = TRUE)
	expect_match(body, "Release notes flagged Breaking or Changed (read them before merging):\n- v0.2.0: ### Changed\n",
	             fixed = TRUE)
	expect_identical(res$commands, c(
		"git push -u <remote> chore/vendor-cso-toolkit-v0.2.0",
		sprintf("gh pr create --base main --head chore/vendor-cso-toolkit-v0.2.0 --title \"Update cso-toolkit v0.1.0 -> v0.2.0\" --body-file \"%s\"",
		        res$pr_body_file)))
	# Nothing pushed: the repository has no remote at all.
	expect_identical(length(test_git(dirname(fd), "remote")), 0L)
})

test_that("update: the printed push names origin when there is one", {
	up <- upd_upstream()
	fd <- upd_repo(up)
	test_git(dirname(fd), "remote", "add", "origin", "https://example.org/never-contacted.git")
	dir.create(file.path(dirname(fd), ".checks"))                      # keeps check records
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", test_command = FALSE, toolkit_source = up,
	                                           verbose = FALSE))
	expect_identical(res$commands[1:2], c("sh tools/check --record",
	                                     "git push -u origin chore/vendor-cso-toolkit-v0.2.0"))
	expect_identical(res$tests, "turned off")
	expect_match(ucommit(fd), "\nTests: turned off$")
	expect_match(ucommit(fd), "\nVerified: 3 vendored file(s) match v0.2.0, line endings aside; no files: block\n",
	             fixed = TRUE)
	expect_match(ucommit(fd), "\nNew in v0.2.0, not taken: n.R, x.R\n", fixed = TRUE)
})

test_that("update: tools/check runs by default; a failure stops before the commit", {
	skip_if(!nzchar(Sys.which("sh")), "sh not on the PATH")
	up <- upd_upstream()
	fd <- upd_repo(up, check = "echo checks-ran > ran.txt\nexit 0\n")
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", toolkit_source = up, verbose = FALSE))
	expect_identical(res$tests, "passed: sh tools/check")
	expect_true(file.exists(file.path(dirname(fd), "ran.txt")))
	expect_false("ran.txt" %in% sub("^.\t", "", uchanged(fd)))   # only the vendored folder is committed

	fd2 <- upd_repo(up, check = "exit 3\n")
	local_state(dw_apis_allowed = TRUE, dwFunct = fd2)
	main <- uhead(fd2)
	err <- tryCatch(suppressWarnings(cso_toolkit_update("v0.2.0", toolkit_source = up, verbose = FALSE)),
	                error = identity)
	expect_s3_class(err, "error")
	expect_match(conditionMessage(err), "[cso_toolkit.cso_toolkit_update] The tests failed (sh tools/check exited with 3).",
	             fixed = TRUE)
	expect_match(conditionMessage(err), "git checkout -f main, then git branch -D chore/vendor-cso-toolkit-v0.2.0",
	             fixed = TRUE)
	expect_identical(uhead(fd2), main)                            # no commit
	expect_identical(ubranch(fd2), "chore/vendor-cso-toolkit-v0.2.0")
	expect_true(any(grepl("^M  00_functions/a.R$", test_git(dirname(fd2), "status", "--porcelain"))))   # staged
})

test_that("update: no tools/check and no test_command runs no tests, and says so", {
	up <- upd_upstream()
	fd <- upd_repo(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", toolkit_source = up, verbose = FALSE))
	expect_identical(res$tests, "none found (no tools/check in the repository)")
	expect_true(endsWith(ucommit(fd), "\nTests: none found (no tools/check in the repository)"))
})

test_that("update: a dry run writes nothing, makes no branch, and lists what would stop it", {
	up <- upd_upstream()
	fd <- upd_repo(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	uput(fd, "c.R", "# c, uncommitted\n")
	before <- lapply(list.files(fd, full.names = TRUE, all.files = TRUE, no.. = TRUE), ubytes)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", add = "n.R", dry_run = TRUE, toolkit_source = up,
	                                           verbose = FALSE))
	expect_identical(lapply(list.files(fd, full.names = TRUE, all.files = TRUE, no.. = TRUE), ubytes), before)
	expect_identical(ubranches(fd), "main")
	expect_true(is.na(res$commit))
	act <- stats::setNames(res$files$action, res$files$file)
	expect_identical(act[["a.R"]], "would_update")
	expect_identical(act[["n.R"]], "would_add")
	expect_identical(act[["kept.R"]], "kept")
	expect_false("gone.R" %in% res$files$file)
	expect_identical(res$dropped, "gone.R")
	expect_identical(res$not_taken, "x.R")
	expect_length(res$problems, 1L)
	expect_match(res$problems, "has uncommitted changes:", fixed = TRUE)
	expect_identical(res$news[1], "   ## v0.2.0 (2026-02-01)")
})

test_that("update refuses, writing nothing and making no branch", {
	up <- upd_upstream()
	refused <- function(fd, expr, pattern) {
		before <- lapply(list.files(fd, full.names = TRUE, all.files = TRUE, no.. = TRUE), ubytes)
		h <- uhead(fd)
		err <- tryCatch(suppressWarnings(force(expr)), error = identity)
		expect_s3_class(err, "error")
		expect_match(conditionMessage(err), "[cso_toolkit.cso_toolkit_update] ", fixed = TRUE)
		expect_match(conditionMessage(err), pattern, fixed = TRUE)
		expect_match(conditionMessage(err), "\n Fix: ", fixed = TRUE)
		expect_identical(lapply(list.files(fd, full.names = TRUE, all.files = TRUE, no.. = TRUE), ubytes), before)
		expect_identical(uhead(fd), h)
	}
	fd <- upd_repo(up)
	upd <- function(..., test_command = FALSE) cso_toolkit_update(..., toolkit_source = up, test_command = test_command,
	                                                          verbose = FALSE)
	local_state(dw_apis_allowed = FALSE, dwFunct = fd)
	refused(fd, upd("v0.2.0"), "Forbidden in reviewer mode.")
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	refused(fd, upd(), "`target_version` is required.")
	refused(fd, upd("v0.2.0", add = "nope.R"), "nope.R is not a file of cso-toolkit v0.2.0")
	refused(fd, upd("v0.2.0", add = "a.R"), "a.R is already vendored.")
	refused(fd, upd("v0.2.0", add = "sub/"), "`add` must name files")
	refused(fd, upd("v0.2.0", test_command = "no-such-program-here"), "The test command's program, no-such-program-here, is not on the PATH.")
	test_git(dirname(fd), "branch", "chore/vendor-cso-toolkit-v0.2.0")
	refused(fd, upd("v0.2.0"), "Branch chore/vendor-cso-toolkit-v0.2.0 already exists.")
	test_git(dirname(fd), "branch", "-D", "chore/vendor-cso-toolkit-v0.2.0")
	uput(dirname(fd), "README.md", "# consumer, edited\n")              # tracked, outside 00_functions/
	refused(fd, upd("v0.2.0"), "has uncommitted changes:")
	test_git(dirname(fd), "checkout", "--quiet", "--", "README.md")
	test_git(dirname(fd), "config", "status.showUntrackedFiles", "no")      # must not hide it
	uput(fd, "scratch.R", "# untracked, in the vendored folder\n")
	refused(fd, upd("v0.2.0"), "?? 00_functions/scratch.R")
	unlink(file.path(fd, "scratch.R"))
	test_git(dirname(fd), "checkout", "--quiet", "--detach")
	refused(fd, upd("v0.2.0"), "HEAD is detached")
	test_git(dirname(fd), "checkout", "--quiet", "main")
	expect_identical(ubranches(fd), "main")
	# An add file already in the folder (here committed, not vendored).
	uput(fd, "x.R", "# the consumer's own x.R\n")
	test_git(dirname(fd), "add", "-A")
	test_git(dirname(fd), "commit", "--quiet", "-m", "own-x.R")
	refused(fd, upd("v0.2.0", add = "x.R"), "x.R is already in ")
	expect_identical(ubranches(fd), "main")
	# A README.md that the update would make ambiguous (*.R and, added, *.py).
	fd3 <- upd_repo(up, manifest = sub("  - p.py\n", "  - README.md\n", U_MANIFEST, fixed = TRUE))
	test_git(dirname(fd3), "rm", "--quiet", "00_functions/p.py")
	test_git(dirname(fd3), "commit", "--quiet", "-m", "no-p.py")
	local_state(dw_apis_allowed = TRUE, dwFunct = fd3)
	refused(fd3, upd("v0.2.0", add = "p.py"), "Cannot tell which README.md the vendored copy follows.")
	expect_identical(ubranches(fd3), "main")
	# A flow-style vendored: list is refused before the branch is made.
	fd2 <- upd_repo(up, manifest = sub("vendored:\n  - a.R\n  - b.R\n  - c.R\n  - gone.R   # replaced upstream\n  - kept.R\n  - p.py\n",
	                                   "vendored: [a.R, b.R, c.R, gone.R, kept.R, p.py]\n", U_MANIFEST, fixed = TRUE))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd2)
	err <- tryCatch(suppressWarnings(upd("v0.2.0")), error = identity)
	expect_match(conditionMessage(err), "The manifest's `vendored:` list cannot be edited line by line.", fixed = TRUE)
	expect_identical(ubranches(fd2), "main")
	expect_identical(length(test_git(dirname(fd2), "status", "--porcelain")), 0L)
})

test_that("update deletes only files pulled_version shipped and that are unchanged", {
	up <- upd_upstream()
	# gone.R as shipped: dropped. kept.R as shipped but under local_edits by a
	# path: kept. own.R, never in a release: kept. In the package copy,
	# local_config.py is the consumer's own and ignored by git: kept.
	fd <- upd_repo(up, manifest = sub("  - p.py\n", "  - own.R\n  - cso_toolkit/\n",
	                                  sub("  - kept.R\n$", "  - 00_functions/kept.R\n", U_MANIFEST), fixed = TRUE))
	sha <- test_git(up, "rev-list", "-n", "1", "v0.1.0")
	writeBin(.cso_git_blob(up, sha, "r/R/kept.R"), file.path(fd, "kept.R"))
	uput(fd, "own.R", "# the consumer's own\n")
	dir.create(file.path(fd, "cso_toolkit"))
	writeBin(.cso_git_blob(up, sha, "python/src/p.py"), file.path(fd, "cso_toolkit", "p.py"))
	uput(dirname(fd), ".gitignore", "00_functions/cso_toolkit/local_config.py\n")
	test_git(dirname(fd), "add", "-A")
	test_git(dirname(fd), "commit", "--quiet", "-m", "own-files")
	uput(fd, "cso_toolkit/local_config.py", "TOKEN_FILE = 'here'\n")
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", test_command = FALSE, toolkit_source = up,
	                                           verbose = FALSE))
	expect_identical(res$dropped, "gone.R")
	expect_identical(res$kept, c("kept.R", "own.R", "cso_toolkit/local_config.py"))
	expect_false(file.exists(file.path(fd, "gone.R")))
	for (f in c("kept.R", "own.R", "cso_toolkit/local_config.py")) expect_true(file.exists(file.path(fd, f)))
	expect_identical(ubytes(file.path(fd, "cso_toolkit", "p.py")), charToRaw("# p at v0.2.0\n"))
	expect_match(ucommit(fd), "\nKept, not in v0.2.0 (edited here, or not from v0.1.0): kept.R, own.R, cso_toolkit/local_config.py\n",
	             fixed = TRUE)

	# A dropped file edited here, though not under local_edits: kept.
	fd2 <- upd_repo(up, manifest = sub("  - kept.R\n$", "", U_MANIFEST))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd2)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", test_command = FALSE, toolkit_source = up,
	                                           verbose = FALSE))
	expect_identical(res$dropped, "gone.R")
	expect_identical(res$kept, "kept.R")
	expect_identical(ubytes(file.path(fd2, "kept.R")), charToRaw("# kept at v0.1.0, edited here\n"))

	# pulled_version not a version (inrepo): nothing can be told from the
	# release, so nothing is deleted, and the title shows it as it is.
	fd3 <- upd_repo(up, manifest = sub("pulled_version: \"v0.1.0\"", "pulled_version: \"inrepo\"", U_MANIFEST,
	                                   fixed = TRUE))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd3)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", test_command = FALSE, toolkit_source = up,
	                                           verbose = FALSE))
	expect_identical(res$from, "inrepo")
	expect_identical(res$dropped, character(0))
	expect_identical(res$kept, c("gone.R", "kept.R"))
	expect_true(startsWith(ucommit(fd3), "Update cso-toolkit inrepo -> v0.2.0\n"))
	expect_match(ucommit(fd3), "\nNew in v0.2.0, not taken: cannot tell (the pulled_version tag is not readable)\n",
	             fixed = TRUE)
})

test_that("update: already at the target returns NULL; a downgrade is refused", {
	up <- upd_upstream()
	fd <- upd_repo(up, manifest = sub("pulled_version: \"v0.1.0\"", "pulled_version: \"v0.2.0\"", U_MANIFEST,
	                                  fixed = TRUE))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	expect_null(cso_toolkit_update("v0.2.0", toolkit_source = up, verbose = FALSE))
	expect_message(cso_toolkit_update("0.2.0", toolkit_source = up, verbose = TRUE), "already at v0.2.0")
	err <- tryCatch(cso_toolkit_update("v0.1.0", toolkit_source = up, verbose = FALSE), error = identity)
	expect_match(conditionMessage(err), "v0.1.0 is older than the vendored v0.2.0", fixed = TRUE)
	expect_identical(ubranches(fd), "main")
})

# --- regression tests for the paths the tests above do not reach -----------------------

test_that("update refuses bad arguments and a folder outside git", {
	up <- upd_upstream()
	fd <- upd_repo(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	h <- uhead(fd)
	expect_error(cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = 3, verbose = FALSE),
	             "`test_command` must be a program and its arguments", fixed = TRUE)
	expect_error(cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = character(0), verbose = FALSE),
	             "`test_command` must be a program and its arguments", fixed = TRUE)
	expect_error(cso_toolkit_update("v0.2.0", toolkit_source = up, branch = "bad..name", test_command = FALSE,
	                                verbose = FALSE),
	             "`branch` must be one valid branch name", fixed = TRUE)
	expect_identical(uhead(fd), h)
	expect_identical(ubranches(fd), "main")
	# The same vendored folder, but not in a git repository.
	top <- tempfile("upd_loose_")
	withr::defer(unlink(top, recursive = TRUE, force = TRUE))
	loose <- file.path(top, "00_functions")
	dir.create(loose, recursive = TRUE)
	file.copy(list.files(fd, full.names = TRUE, all.files = TRUE, no.. = TRUE), loose)
	withr::local_envvar(GIT_CEILING_DIRECTORIES = normalizePath(tempdir(), winslash = "/"))
	local_state(dwFunct = loose)
	expect_error(cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = FALSE, verbose = FALSE),
	             "is not in a git repository", fixed = TRUE)
	expect_false(dir.exists(file.path(top, ".git")))
})

test_that("update stops when the pull does not verify", {
	up <- upd_upstream()
	real <- .cso_pull_impl
	spoil <- NULL
	local_mocked_bindings(.cso_pull_impl = function(fn, target_version, confirm, dry_run, ...) {
		out <- real(fn, target_version, confirm, dry_run, ...)
		if (!isTRUE(dry_run) && !is.null(spoil)) spoil()
		out
	})
	# A vendored file that does not end up as the tag's bytes.
	fd <- upd_repo(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	main <- uhead(fd)
	spoil <- function() uput(fd, "a.R", "# not the release's a.R\n")
	e <- expect_error(suppressWarnings(cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = FALSE,
	                                                      verbose = FALSE)))
	msg <- conditionMessage(e)
	expect_match(msg, "[cso_toolkit.cso_toolkit_update] The update did not verify.", fixed = TRUE)
	expect_match(msg, "files that differ from v0.2.0: a.R\n", fixed = TRUE)
	expect_match(msg, "no files: block", fixed = TRUE)
	expect_match(msg, "git checkout -f main, then git branch -D chore/vendor-cso-toolkit-v0.2.0", fixed = TRUE)
	expect_identical(uhead(fd), main)
	expect_identical(ubranch(fd), "chore/vendor-cso-toolkit-v0.2.0")
	# A files: block that no longer lists the files on disk.
	fd2 <- upd_repo(up, files_block = TRUE)
	local_state(dwFunct = fd2)
	main2 <- uhead(fd2)
	spoil <- function() {
		p <- file.path(fd2, ".toolkit_manifest.yml")
		writeBin(charToRaw(sub("(\n  a\\.R: \")[0-9a-f]{64}", paste0("\\1", strrep("0", 64)),
		                       rawToChar(ubytes(p)))), p)
	}
	e <- expect_error(suppressWarnings(cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = FALSE,
	                                                      verbose = FALSE)))
	msg <- conditionMessage(e)
	expect_match(msg, "files that differ from v0.2.0: none\n", fixed = TRUE)
	expect_match(msg, "the files: block does NOT match the files on disk", fixed = TRUE)
	expect_identical(uhead(fd2), main2)
})

test_that("update reports a commit that a hook refuses", {
	skip_if(!nzchar(Sys.which("sh")), "sh not on the PATH")
	up <- upd_upstream()
	fd <- upd_repo(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	main <- uhead(fd)
	hooks <- file.path(dirname(fd), "hooks")
	uput(hooks, "pre-commit", "#!/bin/sh\necho refused-by-hook >&2\nexit 1\n")
	Sys.chmod(file.path(hooks, "pre-commit"), "755")
	test_git(dirname(fd), "config", "core.hooksPath", shQuote(normalizePath(hooks, winslash = "/")))
	e <- expect_error(suppressWarnings(cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = FALSE,
	                                                      verbose = FALSE)))
	msg <- conditionMessage(e)
	expect_match(msg, "[cso_toolkit.cso_toolkit_update] git did not commit (a hook may have refused):", fixed = TRUE)
	expect_match(msg, "refused-by-hook", fixed = TRUE)
	expect_match(msg, "the update is staged on chore/vendor-cso-toolkit-v0.2.0", fixed = TRUE)
	expect_identical(uhead(fd), main)
	expect_identical(ubranch(fd), "chore/vendor-cso-toolkit-v0.2.0")
	expect_true("M  00_functions/a.R" %in% test_git(dirname(fd), "status", "--porcelain"))
})

test_that("update prints the notes, the plan and the next steps", {
	up <- upd_upstream()
	fd <- upd_repo(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	out <- paste(capture_messages(suppressWarnings(
		res <- cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = c("git", "--version"),
		                          dry_run = TRUE))), collapse = "")
	expect_match(out, "[cso_toolkit.cso_toolkit_update] release notes v0.1.0 -> v0.2.0", fixed = TRUE)
	expect_match(out, "!! ", fixed = TRUE)
	expect_match(out, "[cso_toolkit.cso_toolkit_update] plan v0.1.0 -> v0.2.0 in ", fixed = TRUE)
	expect_match(out, "   drop (not in v0.2.0): gone.R\n", fixed = TRUE)
	expect_match(out, "   keep (not in v0.2.0; edited here, or not from v0.1.0): kept.R\n", fixed = TRUE)
	expect_match(out, "   add (add =): none\n", fixed = TRUE)
	expect_match(out, "   new in v0.2.0, not taken: n.R, x.R (pass add = to take them)\n", fixed = TRUE)
	expect_match(out, "   tests: git --version\n", fixed = TRUE)
	expect_match(out, "dry run: a real run would go ahead. Nothing written, no branch made.", fixed = TRUE)
	expect_identical(res$commit, NA_character_)
	out <- paste(capture_messages(suppressWarnings(
		res <- cso_toolkit_update("v0.2.0", toolkit_source = up, test_command = c("git", "--version")))),
		collapse = "")
	expect_match(out, "[cso_toolkit.cso_toolkit_update] running the tests: git --version", fixed = TRUE)
	expect_match(out, sprintf(paste0("[cso_toolkit.cso_toolkit_update] committed %s on chore/vendor-cso-toolkit-v0.2.0: ",
	                                 "\"Update cso-toolkit v0.1.0 -> v0.2.0\". Nothing pushed."),
	                          substr(res$commit, 1, 7)), fixed = TRUE)
	expect_match(out, "   git push -u <remote> chore/vendor-cso-toolkit-v0.2.0\n", fixed = TRUE)
	expect_match(out, sprintf("pull-request body (%s):", res$pr_body_file), fixed = TRUE)
})

test_that(".cso_news_show: a release without NEWS.md shows nothing", {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	d <- tempfile("upd_nonews_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE))
	uput(d, "r/R/a.R", "# a\n")
	test_git(d, "init", "--quiet")
	test_git(d, "add", "-A")
	test_git(d, "commit", "--quiet", "-m", "one")
	tree <- list(dir = d, sha = test_git(d, "rev-parse", "HEAD"))
	empty <- list(lines = character(0), flagged = character(0))
	expect_silent(r <- .cso_news_show("f", tree, "v0.1.0", "v0.2.0", FALSE))
	expect_identical(r, empty)
	expect_message(r <- .cso_news_show("f", tree, "v0.1.0", "v0.2.0", TRUE),
	               "[cso_toolkit.f] no NEWS.md at v0.2.0", fixed = TRUE)
	expect_identical(r, empty)
})

test_that(".cso_files_block_set and _read on odd lines", {
	a <- strrep("a", 64); b <- strrep("b", 64); c <- strrep("c", 64)
	lines <- c("pulled_version: \"v0.1.0\"", "files:", "  # hashes", "  \"a.R\": \"pending\"",
	           "  stray text", sprintf("  b.R: \"%s\"", a), sprintf("  c.R: \"%s\"", b), "next: 1")
	out <- .cso_files_block_set(lines, 2L, c(a.R = strrep("1", 64), b.R = c, n.R = strrep("2", 64)))
	expect_identical(out, c("pulled_version: \"v0.1.0\"", "files:", "  # hashes",
	                        sprintf("  \"a.R\": \"%s\"", strrep("1", 64)), "  stray text",
	                        sprintf("  b.R: \"%s\"", c), sprintf("  n.R: \"%s\"", strrep("2", 64)), "next: 1"))
	expect_identical(.cso_files_block_read(out, 2L), c(a.R = strrep("1", 64), b.R = c, n.R = strrep("2", 64)))
	# A line with no hash reads as NA; the stray line is not an entry.
	expect_identical(.cso_files_block_read(lines, 2L), c(a.R = NA_character_, b.R = a, c.R = b))
})

# --- calls to removed names (#363) -------------------------------------------------
# v0.2.0 lists old_a (R and Python) and old_b (R) as removed in it, and old_c
# as removed in v0.3.0. The consumer calls all three and defines old_b.
U_REMOVED <- paste0(
	'{"removed": [',
	'{"name": "old_a", "replacement": "dw_a", "removed_in": "0.2.0", "languages": ["r", "python"]}, ',
	'{"name": "old_b", "replacement": "dw_b", "removed_in": "0.2.0", "languages": ["r"]}, ',
	'{"name": "old_c", "replacement": "dw_c", "removed_in": "0.3.0", "languages": ["r"]}]}')
U_USE <- "x <- old_a(1)\n# old_a(2)\ny <- old_b(3); z <- old_c(4)\n"

upd_scripts <- function(fd) {
	d <- dirname(fd)
	uput(d, "scripts/use.R", U_USE)
	uput(d, "scripts/mine.R", "old_b <- function(...) NULL\n")
	test_git(d, "add", "-A")
	test_git(d, "commit", "--quiet", "-m", "scripts")
}

test_that("update lists the calls to names the release removes: plan, result, PR body (#363)", {
	up <- upd_upstream(removed = U_REMOVED)
	fd <- upd_repo(up)
	upd_scripts(fd)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	msgs <- character(0)
	dry <- withCallingHandlers(
		suppressWarnings(cso_toolkit_update("v0.2.0", dry_run = TRUE, test_command = FALSE, toolkit_source = up)),
		message = function(m) { msgs <<- c(msgs, conditionMessage(m)); invokeRestart("muffleMessage") })
	rc <- dry$removed_calls
	expect_identical(rc$calls, data.frame(file = "scripts/use.R", line = 1L, language = "r", old = "old_a",
	                                      new = "dw_a", stringsAsFactors = FALSE))
	expect_identical(rc$own, data.frame(name = "old_b", language = "r", file = "scripts/mine.R", line = 1L,
	                                    stringsAsFactors = FALSE))
	plan <- paste(msgs, collapse = "\n")
	expect_match(plan, "   calls to names v0.2.0 removes: 1 (rename them; the update does not)", fixed = TRUE)
	expect_match(plan, "      scripts/use.R:1  old_a() -> dw_a()", fixed = TRUE)
	expect_match(plan, "      defined in this repository, not flagged: old_b", fixed = TRUE)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", test_command = FALSE, toolkit_source = up,
	                                           verbose = FALSE))
	expect_identical(res$removed_calls, rc)
	expect_true(endsWith(res$pr_body, paste0(
		"\n\nCalls to names v0.2.0 removes (rename each; the update does not):\n",
		"- `scripts/use.R:1`: `old_a()` -> `dw_a()`\n",
		"Names this repository defines itself, not flagged: `old_b` (`scripts/mine.R:1`).\n")))
	expect_false(grepl("old_a", res$message, fixed = TRUE))      # the commit message is unchanged
	# A report: the scripts are not renamed.
	expect_identical(rawToChar(ubytes(file.path(dirname(fd), "scripts", "use.R"))), U_USE)
})

test_that("update: a release without a list of removed names adds nothing (#363)", {
	up <- upd_upstream()
	fd <- upd_repo(up)
	upd_scripts(fd)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	dry <- suppressWarnings(cso_toolkit_update("v0.2.0", dry_run = TRUE, test_command = FALSE,
	                                           toolkit_source = up, verbose = FALSE))
	expect_true("removed_calls" %in% names(dry))
	expect_null(dry$removed_calls)
	res <- suppressWarnings(cso_toolkit_update("v0.2.0", test_command = FALSE, toolkit_source = up,
	                                           verbose = FALSE))
	expect_null(res$removed_calls)
	expect_false(grepl("removes", res$pr_body, fixed = TRUE))
})

test_that(".cso_scan_root leaves out the vendored folder, or the vendored files at the root (#363)", {
	d <- withr::local_tempdir()
	expect_identical(.cso_scan_root(d, list(vendored = list("a.R")))$exclude, character(0))  # outside the working folder
	withr::local_dir(d)
	dir.create("00_functions")
	expect_identical(.cso_scan_root(file.path(d, "00_functions"), list())$exclude, "00_functions")
	expect_identical(.cso_scan_root(d, list(vendored = list("a.R", "b.py")))$exclude, c("a.R", "b.py"))
})
