# Check records (#174): tools/check.R --record writes and commits
# .checks/<content-hash>.json, the pre-push hook verifies it without R, and
# the scaffolded .gitignore never ignores a record. End to end in a
# scaffolded repository; skipped without git (and the hook tests without sh).

rscript <- function() file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")

# A scaffolded research repository with one commit and a local git identity.
record_repo <- function(.frame = parent.frame()) {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	root <- file.path(withr::local_tempdir(.local_envir = .frame), "proj")
	create_research_project(root, collaboration = "single-producer", git = TRUE, verbose = FALSE)
	g <- function(...) {
		out <- suppressWarnings(system2("git", c("-C", shQuote(root), ...), stdout = TRUE, stderr = TRUE))
		as.character(out)
	}
	g("config", "user.name", shQuote("Record Tester"))   # system2 does not quote
	g("config", "user.email", "tester@example.org")
	g("add", "-A")
	g("commit", "-q", "-m", "scaffold")
	list(root = root, g = g)
}

# Run tools/check.R in the repository: the cheap checks only (CHECKS is the
# repository's own setting; the environment variable overrides the file).
run_check <- function(root, args = character(), checks = "tracked-data large-files sidecars") {
	out <- withr::with_dir(root, withr::with_envvar(c(CHECKS = checks), suppressWarnings(
		system2(rscript(), c("--no-init-file", "tools/check.R", args), stdout = TRUE, stderr = TRUE))))
	list(status = attr(out, "status") %||% 0L, out = out)
}

test_that("--record writes a passing record named by the content hash and commits it", {
	r <- record_repo()
	before <- r$g("rev-parse", "HEAD")
	res <- run_check(r$root, "--record")
	expect_identical(res$status, 0L, info = paste(res$out, collapse = "\n"))
	expect_true(any(grepl("committed check record", res$out)))
	# The hash: git's tree of the checked commit with .checks/ left out.
	lt <- r$g("ls-tree", before)
	tf <- tempfile(); con <- file(tf, "wb"); writeLines(lt[!grepl("\t\\.checks$", lt)], con, sep = "\n"); close(con)
	h <- withr::with_dir(r$root, system2("git", "mktree", stdin = tf, stdout = TRUE))
	f <- file.path(r$root, ".checks", paste0(h, ".json"))
	expect_true(file.exists(f))
	rec <- jsonlite::read_json(f)
	expect_identical(rec$result, "pass")
	expect_identical(rec$content_hash, h)
	expect_identical(rec$commit, before)
	expect_identical(rec$user, "Record Tester")
	expect_setequal(names(rec$checks), c("tracked-data", "large-files", "sidecars"))
	# Committed, alone, and the new commit keeps the same content hash.
	expect_match(r$g("log", "-1", "--format=%s"), "^Check record ")
	expect_identical(r$g("diff", "--name-only", "HEAD~1", "HEAD"), paste0(".checks/", h, ".json"))
	lt2 <- r$g("ls-tree", "HEAD")
	con <- file(tf, "wb"); writeLines(lt2[!grepl("\t\\.checks$", lt2)], con, sep = "\n"); close(con)
	expect_identical(withr::with_dir(r$root, system2("git", "mktree", stdin = tf, stdout = TRUE)), h)
	# A second run finds the record and makes no new commit.
	head <- r$g("rev-parse", "HEAD")
	again <- run_check(r$root, "--record")
	expect_true(any(grepl("already present", again$out)))
	expect_identical(r$g("rev-parse", "HEAD"), head)
})

test_that("--record refuses --only / --skip and a dirty tree", {
	r <- record_repo()
	expect_identical(run_check(r$root, c("--record", "--only", "sidecars"))$status, 2L)
	expect_identical(run_check(r$root, c("--record", "--skip", "tests"))$status, 2L)
	cat("# edit\n", file = file.path(r$root, "README.md"), append = TRUE)
	res <- run_check(r$root, "--record")
	expect_identical(res$status, 2L)
	expect_true(any(grepl("clean working tree", res$out)))
	expect_false(dir.exists(file.path(r$root, ".checks")) &&
	             length(list.files(file.path(r$root, ".checks"), "\\.json$")) > 0)
})

test_that("OUTPUT_ALLOW lets a private repository track sidecars, and no data, in 013_wrkdata", {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	root <- file.path(withr::local_tempdir(), "proj")
	create_official_stats_project(root, collaboration = "single-producer", git = TRUE, verbose = FALSE)
	put <- function(name) {
		f <- file.path(root, "01_dw_prep/013_wrkdata/ed", name)
		dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
		cat("x\n", file = f)
		system2("git", c("-C", shQuote(root), "add", "-f", shQuote(f)), stdout = TRUE, stderr = TRUE)
	}
	check <- function(allow = NA) {
		withr::with_envvar(c(OUTPUT_ALLOW = allow), run_check(root, checks = "tracked-data"))
	}
	put("dw_ed.csv.provenance.json")
	expect_identical(check()$status, 1L)
	expect_identical(check("*.provenance.json")$status, 0L)
	put("dw_ed.csv")
	res <- check("*.provenance.json")
	expect_identical(res$status, 1L)
	expect_true(any(grepl("013_wrkdata/ed/dw_ed.csv  (inside an embargoed", res$out, fixed = TRUE)))
	expect_false(any(grepl("dw_ed.csv.provenance.json", res$out, fixed = TRUE)))
})

test_that("a failing check writes no record", {
	r <- record_repo()
	dir.create(file.path(r$root, "data"), showWarnings = FALSE)
	writeLines("x", file.path(r$root, "data", "raw.csv"))
	r$g("add", "-f", "data/raw.csv")
	r$g("commit", "-q", "-m", "track data")
	res <- run_check(r$root, "--record")
	expect_identical(res$status, 1L)
	expect_true(any(grepl("no record written", res$out)))
	expect_length(list.files(file.path(r$root, ".checks"), "\\.json$"), 0)
})

test_that("the pre-push hook passes a recorded tip and refuses one without a record", {
	r <- record_repo()
	sh <- Sys.which("sh")
	skip_if(!nzchar(sh), "sh not available")
	unrecorded <- r$g("rev-parse", "HEAD")
	run_check(r$root, "--record")
	recorded <- r$g("rev-parse", "HEAD")
	hook <- function(sha, mode = NULL) {
		tf <- tempfile()
		writeLines(sprintf("refs/heads/develop %s refs/heads/develop %s", sha, strrep("0", 40)), tf)
		env <- if (is.null(mode)) character() else c(CHECK_HOOK_MODE = mode)
		out <- withr::with_dir(r$root, withr::with_envvar(env, suppressWarnings(
			system2(sh, ".githooks/pre-push", stdin = tf, stdout = TRUE, stderr = TRUE))))
		list(status = attr(out, "status") %||% 0L, out = out)
	}
	ok <- hook(recorded)
	expect_identical(ok$status, 0L, info = paste(ok$out, collapse = "\n"))
	expect_true(any(grepl("has a passing check record", ok$out)))
	no <- hook(unrecorded)
	expect_identical(no$status, 1L)
	expect_true(any(grepl("sh tools/check --record", no$out, fixed = TRUE)))
	bad <- hook(recorded, mode = "sometimes")
	expect_identical(bad$status, 1L)
	expect_true(any(grepl("MODE must be verify or run", bad$out)))
})

test_that("neither .gitignore template ignores a check record", {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	for (create in list(create_research_project, create_official_stats_project)) {
		root <- file.path(withr::local_tempdir(), "p")
		create(root, collaboration = "single-producer", git = TRUE, verbose = FALSE)
		st <- attr(suppressWarnings(system2("git", c("-C", shQuote(root), "check-ignore", "-q", "--no-index",
		                                             ".checks/0123456789abcdef.json"),
		                                    stdout = TRUE, stderr = TRUE)), "status") %||% 0L
		expect_identical(st, 1L)                       # 1 = not ignored
	}
})

test_that("without git's user.name, the record's user follows the toolkit's order", {
	# Review of #311: the record fell back to USERNAME then USER, so an empty
	# USERNAME gave "" and LOGNAME / LNAME were skipped. Git is kept away
	# from the global and system configuration, which may name a user.
	empty <- withr::local_tempfile()
	writeLines(character(), empty)
	recorded_user <- function(vars) {
		r <- record_repo(.frame = parent.frame())
		r$g("config", "--unset", "user.name")
		res <- withr::with_envvar(
			c(vars, GIT_CONFIG_GLOBAL = empty, GIT_CONFIG_NOSYSTEM = "1",
			  GIT_AUTHOR_NAME = "Committer", GIT_COMMITTER_NAME = "Committer"),
			run_check(r$root, "--record"))
		expect_identical(res$status, 0L, info = paste(res$out, collapse = "\n"))
		f <- list.files(file.path(r$root, ".checks"), pattern = "[.]json$", full.names = TRUE)
		expect_length(f, 1L)
		jsonlite::read_json(f[[1]])$user
	}
	expect_identical(recorded_user(c(USERNAME = "", LOGNAME = "lg", USER = "us", LNAME = "ln")), "lg")
	# Nothing set: the operating system's user.
	expect_identical(recorded_user(c(USERNAME = "", LOGNAME = "", USER = "", LNAME = "")),
	                 Sys.info()[["user"]])
})

test_that("the sidecars check reads a Stata sidecar's sha256 when it is there (#571)", {
	skip_if_not_installed("jsonlite")
	r <- record_repo()
	sidecar <- file.path(r$root, "data", "out.dta.provenance.json")
	stata <- function(...) {
		p <- c(list(format = "dw_save.provenance/1", path = "data/out.dta",
		            written_at = "2026-12-26T10:00:00Z", user = "tester", dw_mode = "producer"),
		       list(...))
		jsonlite::write_json(p, sidecar, auto_unbox = TRUE, pretty = TRUE)
		r$g("add", "-A")
		run_check(r$root, checks = "sidecars")
	}
	sig <- "9:9(12345):1234567890:0987654321"
	both <- stata(datasignature = sig, sha256 = strrep("ab", 32))
	expect_true("data/out.dta.provenance.json" %in% r$g("ls-files"))   # the .gitignore keeps it
	expect_identical(both$status, 0L, info = paste(both$out, collapse = "\n"))
	# No hasher worked: Stata leaves the sha256 key out and datasignature stands alone.
	alone <- stata(datasignature = sig)
	expect_identical(alone$status, 0L, info = paste(alone$out, collapse = "\n"))
	bad <- stata(datasignature = sig, sha256 = "4b7e0c9d2a")
	expect_identical(bad$status, 1L)
	expect_true(any(grepl("sha256 is not a 64-character hex digest", bad$out, fixed = TRUE)))
	nosig <- stata(sha256 = strrep("ab", 32))
	expect_identical(nosig$status, 1L)
	expect_true(any(grepl("missing key(s): datasignature", nosig$out, fixed = TRUE)))
})

test_that("check-record exempts a nested path under EXEMPT_PATHS when the folder is checked out (#571)", {
	# The step runs the scaffolded workflow's own script, with gh stubbed. Its
	# patterns must not be expanded against the files in the working directory.
	bash <- if (.Platform$OS.type == "windows") {
		sh <- Sys.which("sh")   # bash.exe on PATH can be the WSL launcher
		if (nzchar(sh)) file.path(dirname(sh), "bash.exe") else ""
	} else Sys.which("bash")
	skip_if(!nzchar(bash) || !file.exists(bash), "bash not available")
	root <- file.path(withr::local_tempdir(), "proj")
	create_research_project(root, collaboration = "single-producer", git = FALSE, verbose = FALSE)
	wf <- yaml::read_yaml(file.path(root, ".github", "workflows", "check-record.yml"))
	steps <- wf$jobs[["check-record"]]$steps
	run <- Filter(function(s) identical(s$id, "exempt"), steps)[[1]]$run
	expect_true(is.character(run) && nzchar(run))
	co <- withr::local_tempdir()                      # the checked-out commit
	dir.create(file.path(co, "docs", "handbook", "chapters"), recursive = TRUE)
	writeLines("x", file.path(co, "docs", "handbook", "index.html"))
	slash <- function(x) normalizePath(x, winslash = "/", mustWork = FALSE)
	script <- tempfile(fileext = ".sh")
	con <- file(script, "wb")
	writeLines(c('gh() { cat "$GH_STUB"; }', run), con, sep = "\n")
	close(con)
	exempt <- function(changed, patterns = "docs/handbook/*") {
		stub <- tempfile(); out <- tempfile()
		con <- file(stub, "wb"); writeLines(changed, con, sep = "\n"); close(con)
		file.create(out)
		env <- c(EXEMPT_PATHS = patterns, GH_STUB = slash(stub), GITHUB_OUTPUT = slash(out),
		         PR = "1", GITHUB_REPOSITORY = "owner/repo")
		res <- withr::with_dir(co, withr::with_envvar(env, suppressWarnings(
			system2(bash, shQuote(slash(script)), stdout = TRUE, stderr = TRUE))))
		list(status = attr(res, "status") %||% 0L, out = res, output = readLines(out))
	}
	nested <- exempt(c("docs/handbook/index.html", "docs/handbook/chapters/new.html"))
	expect_identical(nested$status, 0L, info = paste(nested$out, collapse = "\n"))
	expect_identical(nested$output, "exempt=true")
	mixed <- exempt(c("docs/handbook/chapters/new.html", "R/clean.R"))
	expect_identical(mixed$output, "exempt=false")
	expect_true(any(grepl("needs a record: R/clean.R", mixed$out, fixed = TRUE)))
})
