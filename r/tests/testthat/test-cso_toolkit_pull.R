# cso_toolkit_diff() / cso_toolkit_pull() / cso_toolkit_sync(): the update
# path for vendored helpers. Offline: a throwaway upstream repository with
# tags v0.1.0, v0.2.0, v0.10.0 (and a pre-release) stands in for
# cso-toolkit, read through `toolkit_source`; a consumer folder holds
# 00_functions/ at v0.1.0. One test reads the real repository on GitHub.
# Mirror: python/tests/test_cso_toolkit_pull.py.

up_git <- function(d, ...) {
	out <- suppressWarnings(system2("git", c("-C", shQuote(d), "-c", "user.name=test",
	                                         "-c", "user.email=test@example.org",
	                                         "-c", "core.autocrlf=false", ...),
	                                stdout = TRUE, stderr = TRUE))
	if ((attr(out, "status") %||% 0L) != 0L) stop(paste(out, collapse = "\n"))
	out
}

put <- function(d, rel, text) {
	p <- file.path(d, rel)
	dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
	writeBin(charToRaw(text), p)
}

rbytes <- function(f) readBin(f, "raw", n = file.info(f)$size)

NEWS_010 <- "# NEWS\n\n## v0.1.0 (2026-01-01)\n\n### Added\n\n- first release\n"
NEWS_020 <- paste0("# NEWS\n\n## v0.2.0 (2026-02-01)\n\n### Added\n\n- a.R learns a trick\n\n",
                   "### Changed\n\n- a.R now returns a list\n\n",
                   "## v0.1.0 (2026-01-01)\n\n### Added\n\n- first release\n")
NEWS_0100 <- paste0("# NEWS\n\n## Unreleased\n\n- nothing yet\n\n",
                    "## v0.10.0 (2026-03-01)\n\n### Breaking\n\n- b.R drops an argument\n\n",
                    "### Fixed\n\n- a.R off-by-one\n\n",
                    "## v0.2.0 (2026-02-01)\n\n### Added\n\n- a.R learns a trick\n\n",
                    "### Changed\n\n- a.R now returns a list\n\n",
                    "## v0.1.0 (2026-01-01)\n\n### Added\n\n- first release\n")

# The upstream: r/R/{a,b,c,e,m,gone}.R and python/src/p.py; each tag
# changes some of them.
fake_upstream <- function(.frame = parent.frame()) {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	d <- tempfile("upstream_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = .frame)
	dir.create(d)
	put(d, "r/DESCRIPTION", "Package: csotoolkit\nVersion: 0.0.1\n")
	for (f in c("a", "b", "c", "e", "m", "gone")) put(d, paste0("r/R/", f, ".R"), sprintf("# %s at v0.1.0\n", f))
	put(d, "python/src/p.py", "# p at v0.1.0\n")
	put(d, "NEWS.md", NEWS_010)
	up_git(d, "init", "--quiet")
	up_git(d, "add", "-A")
	up_git(d, "commit", "--quiet", "-m", "v0.1.0")
	up_git(d, "tag", "v0.1.0")
	for (f in c("a", "b", "e", "m")) put(d, paste0("r/R/", f, ".R"), sprintf("# %s at v0.2.0\n", f))
	put(d, "python/src/p.py", "# p at v0.2.0\n")
	unlink(file.path(d, "r/R/gone.R"))
	put(d, "NEWS.md", NEWS_020)
	up_git(d, "add", "-A")
	up_git(d, "commit", "--quiet", "-m", "v0.2.0")
	up_git(d, "tag", "v0.2.0")
	put(d, "r/R/a.R", "# a at v0.10.0\n")
	put(d, "NEWS.md", NEWS_0100)
	up_git(d, "add", "-A")
	up_git(d, "commit", "--quiet", "-m", "v0.10.0")
	up_git(d, "tag", "-a", "v0.10.0", "-m", "v0.10.0")   # annotated, like a release
	put(d, "r/R/a.R", "# a at v0.11.0-rc1\n")
	up_git(d, "commit", "--quiet", "-a", "-m", "rc")
	up_git(d, "tag", "v0.11.0-rc1")
	put(d, "r/R/a.R", "# a in the working tree, never read\n")
	d
}

MANIFEST <- paste0(
	"# Vendoring manifest -- a comment that must survive\n",
	"source: \"unicef-drp/cso-toolkit\"\n",
	"pulled_version: \"v0.1.0\"   # the pin\n",
	"%DATE%\n",
	"pulled_by: \"someone\"\n",
	"# target_version: \"v0.2.0\"\n",
	"custom_key: keep me\n",
	"\n",
	"vendored:\n",
	"  - a.R\n  - b.R\n  - c.R\n  - e.R\n  - gone.R\n  - m.R\n  - p.py\n",
	"\n",
	"local_edits:\n  - e.R\n")

# A consumer repository (git, one commit) with 00_functions/ at v0.1.0.
# b.R is edited here without being listed; e.R is listed under local_edits;
# m.R is missing. `date` is the date line of the manifest.
fake_consumer <- function(up, date = "pulled_date: \"2026-01-02\"", extra = "",
                          .frame = parent.frame()) {
	d <- tempfile("consumer_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = .frame)
	fd <- file.path(d, "00_functions")
	dir.create(fd, recursive = TRUE)
	sha <- up_git(up, "rev-list", "-n", "1", "v0.1.0")
	for (f in c("a.R", "b.R", "c.R", "e.R", "gone.R")) {
		writeBin(.cso_git_blob(up, sha, paste0("r/R/", f)), file.path(fd, f))
	}
	writeBin(.cso_git_blob(up, sha, "python/src/p.py"), file.path(fd, "p.py"))
	put(fd, "b.R", "# b at v0.1.0, edited here\n")
	put(fd, ".toolkit_manifest.yml", paste0(sub("%DATE%", date, MANIFEST, fixed = TRUE), extra))
	up_git(d, "init", "--quiet")
	up_git(d, "add", "-A")
	up_git(d, "commit", "--quiet", "-m", "vendor-v0.1.0")
	fd
}

tag_blob <- function(up, tag, path) .cso_git_blob(up, up_git(up, "rev-list", "-n", "1", tag), path)
mf <- function(fd) readLines(file.path(fd, ".toolkit_manifest.yml"))

test_that("diff reports every status against a tag of a local clone", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	d <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
	st <- stats::setNames(d$status, d$file)
	expect_identical(st[["a.R"]], "changed")
	expect_identical(st[["p.py"]], "changed")          # python/src/
	expect_identical(st[["b.R"]], "local_edit")        # differs from what v0.1.0 shipped
	expect_identical(st[["e.R"]], "local_edit")        # listed under local_edits
	expect_identical(st[["c.R"]], "unchanged")
	expect_identical(st[["gone.R"]], "missing_upstream")
	expect_identical(st[["m.R"]], "missing_local")
	expect_identical(attr(d, "target_version"), "v0.2.0")
	expect_identical(attr(d, "target_commit"), up_git(up, "rev-list", "-n", "1", "v0.2.0"))
	expect_true(all(grepl("^[0-9a-f]{64}$", d$sha256_target[d$file != "gone.R"])))
	expect_true(is.na(d$sha256_local[d$file == "m.R"]))
	# CRLF-only differences are not changes.
	writeBin(charToRaw("# c at v0.1.0\r\n"), file.path(fd, "c.R"))
	d2 <- cso_toolkit_diff("0.2.0", toolkit_source = up, verbose = FALSE)
	expect_identical(d2$status[d2$file == "c.R"], "unchanged")
	expect_message(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = TRUE),
	               "2 changed, 2 local edit(s), 1 missing locally, 1 missing upstream", fixed = TRUE)
})

test_that("diff takes the clone's latest release tag, compared numerically", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	d <- cso_toolkit_diff(toolkit_source = up, verbose = FALSE)
	expect_identical(attr(d, "target_version"), "v0.10.0")  # not v0.2.0, not the -rc1
	expect_identical(.cso_latest_version_tag(c("v1.2.0", "v1.10.0", "v2.0.0-rc1", "x")), "v1.10.0")
	expect_null(.cso_latest_version_tag(c("v2.0.0-rc1", "latest")))
})

test_that("diff: GitHub needs producer mode; a local clone works for reviewers", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = FALSE, dwFunct = fd)
	withr::local_envvar(CSO_TOOLKIT_ROOT = "")
	err <- tryCatch(cso_toolkit_diff("v0.2.0", verbose = FALSE), error = identity)
	expect_envelope(err, "cso_toolkit_diff")
	expect_match(conditionMessage(err), "reviewer mode")
	d <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
	expect_identical(nrow(d), 7L)
	# CSO_TOOLKIT_ROOT works like toolkit_source.
	withr::local_envvar(CSO_TOOLKIT_ROOT = up)
	expect_identical(nrow(cso_toolkit_diff("v0.2.0", verbose = FALSE)), 7L)
})

test_that("a vendored file that is neither .R nor .py stops with an envelope", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	m <- sub("  - p.py\n", "  - p.py\n  - notes.txt\n", paste(mf(fd), collapse = "\n"), fixed = TRUE)
	writeLines(strsplit(m, "\n")[[1]], file.path(fd, ".toolkit_manifest.yml"))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	err <- tryCatch(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE), error = identity)
	expect_envelope(err, "cso_toolkit_diff")
	expect_match(conditionMessage(err), "notes.txt")
})

test_that("a listed README.md follows the folder of the other vendored files", {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	up <- tempfile("upstream_readme_")
	withr::defer(unlink(up, recursive = TRUE, force = TRUE))
	dir.create(up)
	put(up, "r/DESCRIPTION", "Package: csotoolkit\nVersion: 0.0.1\n")
	put(up, "r/R/a.R", "# a\n")
	put(up, "python/src/p.py", "# p\n")
	put(up, "r/R/README.md", "# R helpers v1\n")
	put(up, "python/src/README.md", "# Python helpers v1\n")
	put(up, "NEWS.md", NEWS_010)
	up_git(up, "init", "--quiet"); up_git(up, "add", "-A")
	up_git(up, "commit", "--quiet", "-m", "v0.1.0"); up_git(up, "tag", "v0.1.0")
	put(up, "r/R/README.md", "# R helpers v2\n")
	put(up, "python/src/README.md", "# Python helpers v2\n")
	up_git(up, "commit", "--quiet", "-a", "-m", "v0.2.0"); up_git(up, "tag", "v0.2.0")

	te <- environment()
	consumer <- function(files) {
		d <- tempfile("consumer_readme_")
		withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = te)
		fd <- file.path(d, "00_functions")
		dir.create(fd, recursive = TRUE)
		sha <- up_git(up, "rev-list", "-n", "1", "v0.1.0")
		for (f in files) {
			src <- if (f == "README.md") "r/R/README.md" else .cso_upstream_path(f, "test")
			writeBin(.cso_git_blob(up, sha, src), file.path(fd, f))
		}
		put(fd, ".toolkit_manifest.yml", paste0(
			"source: \"unicef-drp/cso-toolkit\"\npulled_version: \"v0.1.0\"\n",
			"pulled_date: \"2026-01-02\"\npulled_by: \"someone\"\nvendored:\n",
			paste0("  - ", files, "\n", collapse = ""), "local_edits: []\n"))
		up_git(d, "init", "--quiet"); up_git(d, "add", "-A")
		up_git(d, "commit", "--quiet", "-m", "vendor")
		fd
	}

	# All R: README.md is r/R/README.md, compared and pulled like the rest.
	fd <- consumer(c("a.R", "README.md"))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	d <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
	expect_identical(stats::setNames(d$status, d$file)[["README.md"]], "changed")
	cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE)
	expect_identical(rbytes(file.path(fd, "README.md")), tag_blob(up, "v0.2.0", "r/R/README.md"))

	# All Python: python/src/README.md.
	fd <- consumer(c("p.py", "README.md"))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	d <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
	expect_identical(d$sha256_target[d$file == "README.md"],
	                 .cso_sha256(tag_blob(up, "v0.2.0", "python/src/README.md")))

	# Both languages: no way to tell; stops before anything is read.
	fd <- consumer(c("a.R", "p.py", "README.md"))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	err <- tryCatch(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE), error = identity)
	expect_envelope(err, "cso_toolkit_diff")
	expect_match(conditionMessage(err), "README.md")
})

test_that("dry_run writes nothing and says what it would do", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	before <- lapply(list.files(fd, all.files = TRUE, no.. = TRUE, full.names = TRUE), rbytes)
	expect_warning(res <- cso_toolkit_pull("v0.2.0", dry_run = TRUE, toolkit_source = up, verbose = FALSE),
	                      "gone.R")
	after <- lapply(list.files(fd, all.files = TRUE, no.. = TRUE, full.names = TRUE), rbytes)
	expect_identical(after, before)
	act <- stats::setNames(res$action, res$file)
	expect_identical(act[["a.R"]], "would_update")
	expect_identical(act[["m.R"]], "would_add")
	expect_identical(act[["b.R"]], "skipped_local_edit")
	expect_identical(act[["gone.R"]], "kept")
})

test_that("pull writes the tag's bytes and re-pins the manifest in place (pulled_date)", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	old <- mf(fd)
	expect_warning(res <- cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE),
	                      "Not in cso-toolkit v0.2.0, kept as vendored: gone.R")
	for (f in c("a.R", "m.R")) expect_identical(rbytes(file.path(fd, f)), tag_blob(up, "v0.2.0", paste0("r/R/", f)))
	expect_identical(rbytes(file.path(fd, "p.py")), tag_blob(up, "v0.2.0", "python/src/p.py"))
	expect_identical(rbytes(file.path(fd, "b.R")), charToRaw("# b at v0.1.0, edited here\n"))
	expect_identical(rbytes(file.path(fd, "e.R")), charToRaw("# e at v0.1.0\n"))
	expect_true(file.exists(file.path(fd, "gone.R")))
	act <- stats::setNames(res$action, res$file)
	expect_identical(unname(act[c("a.R", "m.R", "p.py", "b.R", "e.R", "c.R", "gone.R")]),
	                 c("updated", "added", "updated", "skipped_local_edit", "skipped_local_edit", "none", "kept"))
	expect_false(any(file.exists(list.files(fd, pattern = "cso_tmp$", all.files = TRUE))))

	new <- mf(fd)
	sha <- up_git(up, "rev-list", "-n", "1", "v0.2.0")
	expect_identical(new[3], "pulled_version: \"v0.2.0\"   # the pin")   # comment kept
	expect_identical(new[4], sprintf("pulled_commit: \"%s\"", sha))      # added after it
	expect_identical(new[5], sprintf("pulled_date: \"%s\"", format(Sys.Date(), "%Y-%m-%d")))
	expect_identical(new[6], sprintf("pulled_by: \"%s\"", .cso_user()))
	# Everything else is untouched, line for line.
	expect_identical(new[-(3:6)], old[-(3:5)])
	m <- yaml::read_yaml(file.path(fd, ".toolkit_manifest.yml"))
	expect_identical(m$custom_key, "keep me")
	expect_identical(unlist(m$local_edits), "e.R")
	expect_null(m$target_version)
})

test_that("pull keeps a pulled_at key and updates an existing files: block", {
	up <- fake_upstream()
	h010 <- digest::digest(charToRaw("# a at v0.1.0\n"), algo = "sha256", serialize = FALSE)
	fd <- fake_consumer(up, date = "pulled_at: \"2026-01-02\"\npulled_commit: \"0000000000000000000000000000000000000000\"",
	                    extra = sprintf("\nfiles:\n  a.R    : \"%s\"\n  c.R    : \"%s\"\n", h010, h010))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	suppressWarnings(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
	new <- mf(fd)
	expect_identical(new[4], sprintf("pulled_at: \"%s\"", format(Sys.Date(), "%Y-%m-%d")))
	expect_identical(new[5], sprintf("pulled_commit: \"%s\"", up_git(up, "rev-list", "-n", "1", "v0.2.0")))
	expect_false(any(grepl("^pulled_date:", new)))
	ha <- digest::digest(rbytes(file.path(fd, "a.R")), algo = "sha256", serialize = FALSE)
	hc <- digest::digest(rbytes(file.path(fd, "c.R")), algo = "sha256", serialize = FALSE)
	expect_true(sprintf("  a.R    : \"%s\"", ha) %in% new)
	expect_true(sprintf("  c.R    : \"%s\"", hc) %in% new)
})

# The files: block lists exactly the vendored files on disk after a pull
# (#369): a line is added for a file the pull adds, a line goes for a file
# no longer under vendored:, and a rename (one entry swapped for another)
# does both. Mirror: test_files_block_* in test_cso_toolkit_pull.py.
fblock <- function(fd) {
	l <- mf(fd)
	i <- grep("^files:", l)
	l[seq(i + 1L, length(l))]
}
fhash <- function(fd, f) digest::digest(rbytes(file.path(fd, f)), algo = "sha256", serialize = FALSE)
fline <- function(fd, f, width = 7L) {
	sprintf("  %s%s: \"%s\"", f, strrep(" ", max(width - nchar(f), 1L)), fhash(fd, f))
}

test_that("files: block: a file the pull adds gets a line, in the block's layout", {
	up <- fake_upstream()
	z <- strrep("0", 64)
	fd <- fake_consumer(up, extra = sprintf("\nfiles:\n  a.R    : \"%s\"\n  c.R    : \"%s\"\n", z, z))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- suppressWarnings(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
	expect_identical(res$action[res$file == "m.R"], "added")
	expect_identical(fblock(fd), vapply(c("a.R", "c.R", "b.R", "e.R", "gone.R", "m.R", "p.py"),
	                                    fline, character(1), fd = fd, USE.NAMES = FALSE))
})

test_that("files: block: the line of a file no longer vendored is removed", {
	up <- fake_upstream()
	z <- strrep("0", 64)
	fd <- fake_consumer(up, extra = sprintf("\nfiles:\n  a.R    : \"%s\"\n  old.R  : \"%s\"\n  # kept comment\n", z, z))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	suppressWarnings(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
	b <- fblock(fd)
	expect_false(any(grepl("old.R", b, fixed = TRUE)))
	expect_identical(b[1:2], c(fline(fd, "a.R"), "  # kept comment"))
	expect_identical(sort(sub("^  ([^ :]+).*$", "\\1", b[-2])),
	                 sort(c("a.R", "b.R", "c.R", "e.R", "gone.R", "m.R", "p.py")))
})

test_that("files: block: a renamed file swaps its line, and the old file's line goes", {
	up <- fake_upstream()
	z <- strrep("0", 64)
	fd <- fake_consumer(up, extra = sprintf("\nfiles:\n  a.R    : \"%s\"\n  gone.R : \"%s\"\n", z, z))
	# The release drops gone.R; the producer lists m.R in its place and
	# deletes gone.R, then commits, as the release notes would ask.
	mp <- file.path(fd, ".toolkit_manifest.yml")
	writeBin(charToRaw(sub("  - gone.R\n", "", rawToChar(rbytes(mp)), fixed = TRUE)), mp)
	unlink(file.path(fd, "gone.R"))
	up_git(dirname(fd), "add", "-A")
	up_git(dirname(fd), "commit", "--quiet", "-m", "swap-gone-for-m")
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE)
	expect_false("gone.R" %in% res$file)
	expect_identical(fblock(fd), vapply(c("a.R", "b.R", "c.R", "e.R", "m.R", "p.py"),
	                                    fline, character(1), fd = fd, USE.NAMES = FALSE))
})

test_that("files: block: a manifest without one gets none", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	suppressWarnings(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
	expect_false(any(grepl("^files:", mf(fd))))
})

test_that("files: block: a block that would not match stops before the manifest is written", {
	up <- fake_upstream()
	z <- strrep("0", 64)
	fd <- fake_consumer(up, extra = sprintf("\nfiles:\n  a.R    : \"%s\"\n", z))
	before <- rbytes(file.path(fd, ".toolkit_manifest.yml"))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	local_mocked_bindings(.cso_files_block_set = function(lines, fb, hashes) lines)
	err <- tryCatch(suppressWarnings(cso_toolkit_sync("v0.2.0", confirm = FALSE, toolkit_source = up,
	                                                  verbose = FALSE)), error = identity)
	expect_s3_class(err, "error")
	expect_match(conditionMessage(err), "[cso_toolkit.cso_toolkit_sync] The manifest's files: block would not match", fixed = TRUE)
	expect_match(conditionMessage(err), "no line: b.R, c.R, e.R, gone.R, m.R, p.py", fixed = TRUE)
	expect_match(conditionMessage(err), "wrong hash: a.R", fixed = TRUE)
	expect_identical(rbytes(file.path(fd, ".toolkit_manifest.yml")), before)
})

test_that("uncommitted changes in 00_functions/ stop the pull", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	put(fd, "c.R", "# c, uncommitted edit\n")
	err <- tryCatch(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE),
	                error = identity)
	expect_envelope(err, "cso_toolkit_pull")
	expect_match(conditionMessage(err), "uncommitted changes")
	expect_identical(rbytes(file.path(fd, "a.R")), charToRaw("# a at v0.1.0\n"))
})

test_that("a downgrade is refused unless allow_downgrade = TRUE", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	suppressWarnings(cso_toolkit_pull("v0.10.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
	up_git(dirname(fd), "add", "-A")
	up_git(dirname(fd), "commit", "--quiet", "-m", "v0.10.0")
	err <- tryCatch(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE),
	                error = identity)
	expect_envelope(err, "cso_toolkit_pull")
	expect_match(conditionMessage(err), "allow_downgrade = TRUE")
	suppressWarnings(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up,
	                                  allow_downgrade = TRUE, verbose = FALSE))
	expect_identical(rbytes(file.path(fd, "a.R")), charToRaw("# a at v0.2.0\n"))
	expect_true("pulled_version: \"v0.2.0\"   # the pin" %in% mf(fd))
})

test_that("the same tag reports 'already at' and warns when the tag moved", {
	up <- fake_upstream()
	fd <- fake_consumer(up, date = "pulled_date: \"2026-01-02\"\npulled_commit: \"1111111111111111111111111111111111111111\"")
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	old <- mf(fd)
	expect_warning(
		expect_message(res <- cso_toolkit_pull("v0.1.0", confirm = FALSE, toolkit_source = up),
		               "already at v0.1.0"),
		"now points to")
	expect_true(all(res$action %in% c("none", "skipped_local_edit", "kept")))
	expect_identical(mf(fd), old)
})

test_that("a tag the clone lacks stops with git fetch --tags in the Fix", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	err <- tryCatch(cso_toolkit_pull("v9.9.9", confirm = FALSE, toolkit_source = up, verbose = FALSE),
	                error = identity)
	expect_envelope(err, "cso_toolkit_pull")
	expect_match(conditionMessage(err), "Tag v9.9.9 does not exist")
	expect_match(conditionMessage(err), "fetch --tags", fixed = TRUE)
})

test_that("reviewer mode refuses pull and sync, even with a local clone", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = FALSE, dwFunct = fd)
	for (f in list(list("cso_toolkit_pull", function() cso_toolkit_pull("v0.2.0", toolkit_source = up)),
	               list("cso_toolkit_sync", function() cso_toolkit_sync(toolkit_source = up)))) {
		err <- tryCatch(f[[2]](), error = identity)
		expect_envelope(err, f[[1]])
		expect_match(conditionMessage(err), "reviewer mode")
	}
})

test_that("confirm = TRUE in a non-interactive session stops before writing", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	err <- tryCatch(cso_toolkit_pull("v0.2.0", toolkit_source = up, verbose = FALSE), error = identity)
	expect_envelope(err, "cso_toolkit_pull")
	expect_match(conditionMessage(err), "confirm = FALSE", fixed = TRUE)
	expect_identical(rbytes(file.path(fd, "a.R")), charToRaw("# a at v0.1.0\n"))
	expect_true("pulled_version: \"v0.1.0\"   # the pin" %in% mf(fd))
})

test_that("confirm = TRUE asks per file: show diff, overwrite, skip", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	answers <- c("d", "o", "s", "o")        # a.R: diff then overwrite; m.R: skip; p.py: overwrite
	asked <- character(0)
	local_mocked_bindings(
		.cso_interactive = function() TRUE,
		.cso_ask = function(prompt) {
			asked <<- c(asked, prompt)
			a <- answers[1]; answers <<- answers[-1]; a
		})
	msgs <- character(0)
	res <- withCallingHandlers(
		suppressWarnings(cso_toolkit_pull("v0.2.0", toolkit_source = up, verbose = TRUE)),
		message = function(m) { msgs <<- c(msgs, conditionMessage(m)); invokeRestart("muffleMessage") })
	expect_length(asked, 4)
	expect_match(asked[1], "a.R changed upstream (v0.1.0 -> v0.2.0)", fixed = TRUE)
	expect_true(any(grepl("+# a at v0.2.0", msgs, fixed = TRUE)))     # the diff was shown
	act <- stats::setNames(res$action, res$file)
	expect_identical(unname(act[c("a.R", "m.R", "p.py")]), c("updated", "skipped", "updated"))
	expect_false(file.exists(file.path(fd, "m.R")))
	expect_true(any(grepl("next: read NEWS, run tools/check.R and the tests, commit 00_functions/ in one commit", msgs, fixed = TRUE)))
})

test_that("sync: up to date says so and writes nothing", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	suppressWarnings(cso_toolkit_pull("v0.10.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
	old <- mf(fd)
	expect_message(res <- cso_toolkit_sync(toolkit_source = up), "up to date: vendored v0.10.0, latest release v0.10.0")
	expect_null(res)
	expect_identical(mf(fd), old)
})

test_that("sync prints the NEWS sections between the versions, flagging Breaking/Changed", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	msgs <- character(0)
	res <- withCallingHandlers(
		suppressWarnings(cso_toolkit_sync(dry_run = TRUE, toolkit_source = up)),
		message = function(m) { msgs <<- c(msgs, conditionMessage(m)); invokeRestart("muffleMessage") })
	out <- paste(msgs, collapse = "\n")
	expect_match(out, "release notes v0.1.0 -> v0.10.0", fixed = TRUE)
	news <- attr(res, "news")
	expect_true(any(grepl("## v0.10.0", news)) && any(grepl("## v0.2.0", news)))
	expect_false(any(grepl("## v0.1.0", news)) || any(grepl("Unreleased", news)))
	expect_true("!! ### Breaking" %in% news)
	expect_true("!! - b.R drops an argument" %in% news)
	expect_true("!! ### Changed" %in% news)
	expect_true("   ### Fixed" %in% news)
	expect_false(any(grepl("[[:space:]]$", news)))      # blank lines carry no padding
	expect_match(out, "flagged:\n   v0.10.0: ### Breaking\n   v0.2.0: ### Changed", fixed = TRUE)
	expect_identical(res$action[res$file == "a.R"], "would_update")
	expect_identical(attr(res, "target_version"), "v0.10.0")
	# Between two releases only the later section.
	nw <- .cso_news_between(NEWS_0100, "v0.2.0", "v0.10.0")$lines
	expect_false(any(grepl("## v0.2.0", nw)))
})

test_that("the GitHub path (shallow clone over a URL) reads the same bytes", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	withr::local_envvar(CSO_TOOLKIT_ROOT = "")
	url <- paste0("file:///", sub("^/", "", normalizePath(up, winslash = "/")))
	local_mocked_bindings(.cso_remote_url = function(source_repo) url,
	                      .cso_upstream_latest_tag = function(source_repo) .cso_ls_remote_latest(source_repo))
	expect_identical(.cso_ls_remote_latest("unicef-drp/cso-toolkit"), "v0.10.0")
	d <- cso_toolkit_diff("v0.2.0", verbose = FALSE)
	expect_identical(d$status, cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)$status)
	suppressWarnings(cso_toolkit_pull("v0.2.0", confirm = FALSE, verbose = FALSE))
	expect_identical(rbytes(file.path(fd, "a.R")), tag_blob(up, "v0.2.0", "r/R/a.R"))
	err <- tryCatch(cso_toolkit_diff("v9.9.9", verbose = FALSE), error = identity)
	expect_envelope(err, "cso_toolkit_diff")
	expect_match(conditionMessage(err), "Could not read tag v9.9.9")
	# The temporary clones are gone.
	expect_length(list.files(tempdir(), pattern = "^cso_upstream_"), 0)
})

test_that("the real repository at v0.9.1 (network; dry run)", {
	skip_on_cran()
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	skip_if(is.null(.cso_ls_remote_latest("unicef-drp/cso-toolkit")), "GitHub not reachable")
	d <- tempfile("consumer_net_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE))
	dir.create(d)
	writeLines(c('source: "unicef-drp/cso-toolkit"', 'pulled_version: "v0.9.0"',
	             "vendored:", "  - cso_toolkit_sync.R", "  - dw_io.R", "local_edits: []"),
	           file.path(d, ".toolkit_manifest.yml"))
	local_state(dw_apis_allowed = TRUE, dwFunct = d)
	withr::local_envvar(CSO_TOOLKIT_ROOT = "")
	res <- cso_toolkit_pull("v0.9.1", dry_run = TRUE, verbose = FALSE)
	expect_identical(res$status, c("missing_local", "missing_local"))
	expect_identical(res$action, c("would_add", "would_add"))
	expect_match(attr(res, "target_commit"), "^[0-9a-f]{40}$")
	expect_true(all(grepl("^[0-9a-f]{64}$", res$sha256_target)))
	expect_false(file.exists(file.path(d, "dw_io.R")))
})

# ---- Lined up with python/tests/test_cso_toolkit_pull.py (QA revisit,
# apis-aggregation-vendoring gaps 14, 15, 17, 18, 59, 62, 63) ----

drop_source <- function(fd) {
	p <- file.path(fd, ".toolkit_manifest.yml")
	writeLines(grep("^source:", readLines(p), invert = TRUE, value = TRUE), p)
}

test_that("pull without target_version is refused with the envelope, writing nothing", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	old <- mf(fd)
	err <- tryCatch(cso_toolkit_pull(confirm = FALSE, toolkit_source = up, verbose = FALSE),
	                error = identity)
	expect_envelope(err, "cso_toolkit_pull")
	expect_match(conditionMessage(err), "`target_version` is required", fixed = TRUE)
	expect_identical(rbytes(file.path(fd, "a.R")), charToRaw("# a at v0.1.0\n"))
	expect_identical(mf(fd), old)
})

test_that("a manifest without source: is refused by diff, pull and sync", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	drop_source(fd)
	calls <- list(
		cso_toolkit_diff = function() cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE),
		cso_toolkit_pull = function() cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE),
		cso_toolkit_sync = function() cso_toolkit_sync(confirm = FALSE, toolkit_source = up, verbose = FALSE))
	for (fn in names(calls)) {
		err <- tryCatch(calls[[fn]](), error = identity)
		expect_envelope(err, fn)
		expect_match(conditionMessage(err), "Manifest has no `source:` key", fixed = TRUE, info = fn)
	}
	expect_identical(rbytes(file.path(fd, "a.R")), charToRaw("# a at v0.1.0\n"))
})

test_that("sync without dry_run writes the latest release and re-pins the manifest", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- suppressMessages(suppressWarnings(
		cso_toolkit_sync(confirm = FALSE, toolkit_source = up, verbose = FALSE)))
	expect_identical(attr(res, "target_version"), "v0.10.0")
	expect_identical(rbytes(file.path(fd, "a.R")), tag_blob(up, "v0.10.0", "r/R/a.R"))
	expect_identical(rbytes(file.path(fd, "m.R")), tag_blob(up, "v0.10.0", "r/R/m.R"))
	expect_identical(rbytes(file.path(fd, "b.R")), charToRaw("# b at v0.1.0, edited here\n"))
	expect_true("pulled_version: \"v0.10.0\"   # the pin" %in% mf(fd))
	act <- stats::setNames(res$action, res$file)
	expect_identical(unname(act[c("a.R", "m.R", "b.R")]), c("updated", "added", "skipped_local_edit"))
})

test_that("sync with an explicit target_version moves to that release, not the latest", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	res <- suppressMessages(suppressWarnings(
		cso_toolkit_sync("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE)))
	expect_identical(attr(res, "target_version"), "v0.2.0")
	expect_identical(rbytes(file.path(fd, "a.R")), tag_blob(up, "v0.2.0", "r/R/a.R"))
	expect_true("pulled_version: \"v0.2.0\"   # the pin" %in% mf(fd))
	news <- attr(res, "news")
	expect_true(any(grepl("## v0.2.0", news)))
	expect_false(any(grepl("## v0.10.0", news)))
})

test_that("sync stops with the envelope when the latest release cannot be found", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	withr::local_envvar(CSO_TOOLKIT_ROOT = "")
	local_mocked_bindings(.cso_upstream_latest_tag = function(source_repo) NULL)
	old <- mf(fd)
	err <- tryCatch(cso_toolkit_sync(confirm = FALSE, verbose = FALSE), error = identity)
	expect_envelope(err, "cso_toolkit_sync")
	expect_match(conditionMessage(err), "Could not find the latest release of unicef-drp/cso-toolkit",
	             fixed = TRUE)
	expect_identical(mf(fd), old)
})

test_that("diff reports an edited file as changed when pulled_version cannot be read", {
	# Without the pinned release there is nothing to tell a local edit from an
	# upstream change, so b.R (edited here, not listed) reads as changed;
	# e.R is still a local edit because local_edits lists it.
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	p <- file.path(fd, ".toolkit_manifest.yml")
	writeLines(sub("v0.1.0", "v0.0.9", readLines(p), fixed = TRUE), p)
	st <- with(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE),
	           stats::setNames(status, file))
	expect_identical(st[["b.R"]], "changed")
	expect_identical(st[["e.R"]], "local_edit")
	expect_identical(st[["a.R"]], "changed")
	expect_identical(st[["c.R"]], "unchanged")
})

test_that("dry_run skips the uncommitted-changes check", {
	up <- fake_upstream()
	fd <- fake_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	put(fd, "c.R", "# c, uncommitted edit\n")
	res <- suppressWarnings(cso_toolkit_pull("v0.2.0", dry_run = TRUE, toolkit_source = up,
	                                         verbose = FALSE))
	expect_identical(res$action[res$file == "a.R"], "would_update")
	expect_identical(rbytes(file.path(fd, "a.R")), charToRaw("# a at v0.1.0\n"))
})

# --- the package folder entry (#230) ----------------------------------------

PKG_MANIFEST <- paste0(
	"source: \"unicef-drp/cso-toolkit\"\n",
	"pulled_version: \"v0.1.0\"\n",
	"pulled_date: \"2026-01-02\"\n",
	"pulled_by: \"someone\"\n",
	"\n",
	"vendored:\n  - a.R\n  - README.md\n  - cso_toolkit/\n",
	"\n",
	"local_edits:\n  - cso_toolkit/edited.py\n")

# R files plus a Python package; v0.2.0 changes a module, removes old.py and
# adds templates/new/b.txt.
fake_pkg_upstream <- function(.frame = parent.frame()) {
	skip_if(!nzchar(Sys.which("git")), "git not installed")
	d <- tempfile("pkg_upstream_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = .frame)
	dir.create(d)
	put(d, "r/DESCRIPTION", "Package: csotoolkit\nVersion: 0.0.1\n")
	put(d, "r/R/a.R", "# a at v0.1.0\n")
	put(d, "r/R/README.md", "# R helpers v0.1.0\n")
	for (f in c("__init__", "mod", "old", "edited")) {
		put(d, paste0("python/src/", f, ".py"), sprintf("# %s at v0.1.0\n", f))
	}
	put(d, "python/src/templates/t.txt", "t at v0.1.0\n")
	put(d, "NEWS.md", NEWS_010)
	up_git(d, "init", "--quiet")
	up_git(d, "add", "-A")
	up_git(d, "commit", "--quiet", "-m", "v0.1.0")
	up_git(d, "tag", "v0.1.0")
	put(d, "r/R/a.R", "# a at v0.2.0\n")
	put(d, "r/R/README.md", "# R helpers v0.2.0\n")
	put(d, "python/src/mod.py", "# mod at v0.2.0\n")
	put(d, "python/src/edited.py", "# edited at v0.2.0\n")
	unlink(file.path(d, "python/src/old.py"))
	put(d, "python/src/templates/new/b.txt", "b at v0.2.0\n")
	put(d, "NEWS.md", NEWS_020)
	up_git(d, "add", "-A")
	up_git(d, "commit", "--quiet", "-m", "v0.2.0")
	up_git(d, "tag", "v0.2.0")
	d
}

fake_pkg_consumer <- function(up, manifest = PKG_MANIFEST, .frame = parent.frame()) {
	d <- tempfile("pkg_consumer_")
	withr::defer(unlink(d, recursive = TRUE, force = TRUE), envir = .frame)
	fd <- file.path(d, "00_functions")
	pk <- file.path(fd, "cso_toolkit")
	dir.create(pk, recursive = TRUE)
	sha <- up_git(up, "rev-list", "-n", "1", "v0.1.0")
	writeBin(.cso_git_blob(up, sha, "r/R/a.R"), file.path(fd, "a.R"))
	writeBin(.cso_git_blob(up, sha, "r/R/README.md"), file.path(fd, "README.md"))
	for (f in c("__init__.py", "mod.py", "old.py", "edited.py", "templates/t.txt")) {
		dir.create(dirname(file.path(pk, f)), recursive = TRUE, showWarnings = FALSE)
		writeBin(.cso_git_blob(up, sha, paste0("python/src/", f)), file.path(pk, f))
	}
	put(pk, "edited.py", "# edited at v0.1.0, edited here\n")
	put(pk, "__pycache__/mod.cpython-311.pyc", "bytecode")
	put(fd, ".toolkit_manifest.yml", manifest)
	put(d, ".gitignore", "__pycache__/\n")
	up_git(d, "init", "--quiet")
	up_git(d, "add", "-A")
	up_git(d, "commit", "--quiet", "-m", "vendor-v0.1.0")
	fd
}

test_that("the cso_toolkit/ folder entry syncs the package copy", {
	up <- fake_pkg_upstream()
	fd <- fake_pkg_consumer(up)
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	withr::local_envvar(CSO_TOOLKIT_ROOT = "")
	expect_identical(.cso_upstream_path("cso_toolkit/sub/x.txt", "t"), "python/src/sub/x.txt")

	d <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
	# Listed files keep their place; the folder's files follow, sorted; the
	# flat README still follows the R files; bytecode is not part of the copy.
	expect_identical(d$file, c(
		"a.R", "README.md", "cso_toolkit/__init__.py", "cso_toolkit/edited.py",
		"cso_toolkit/mod.py", "cso_toolkit/old.py", "cso_toolkit/templates/new/b.txt",
		"cso_toolkit/templates/t.txt"))
	expect_identical(d$status, c(
		"changed", "changed", "unchanged", "local_edit", "changed", "missing_upstream",
		"missing_local", "unchanged"))

	old <- mf(fd)
	expect_warning(
		res <- cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE),
		"cso_toolkit/old.py", fixed = TRUE)
	act <- stats::setNames(res$action, res$file)
	expect_identical(unname(act[c("cso_toolkit/mod.py", "cso_toolkit/templates/new/b.txt",
	                              "cso_toolkit/old.py", "cso_toolkit/edited.py", "README.md")]),
	                 c("updated", "added", "kept", "skipped_local_edit", "updated"))
	pk <- file.path(fd, "cso_toolkit")
	expect_identical(rbytes(file.path(pk, "templates/new/b.txt")), charToRaw("b at v0.2.0\n"))
	expect_identical(rbytes(file.path(pk, "mod.py")), charToRaw("# mod at v0.2.0\n"))
	expect_true(file.exists(file.path(pk, "old.py")))
	expect_identical(rbytes(file.path(pk, "edited.py")), charToRaw("# edited at v0.1.0, edited here\n"))
	expect_identical(rbytes(file.path(fd, "README.md")), charToRaw("# R helpers v0.2.0\n"))
	expect_length(list.files(pk, "\\.cso_tmp$", recursive = TRUE, all.files = TRUE), 0L)
	new <- mf(fd)
	expect_true("pulled_version: \"v0.2.0\"" %in% new)
	# The vendored: block is not rewritten: the folder entry stays one line.
	blk <- function(ls) ls[seq(match("vendored:", ls), length(ls))]
	expect_identical(blk(new), blk(old))
	d2 <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
	expect_identical(d2$status[d2$file == "cso_toolkit/templates/new/b.txt"], "unchanged")
})

test_that("a folder entry other than cso_toolkit/ is refused with the envelope", {
	up <- fake_pkg_upstream()
	fd <- fake_pkg_consumer(up, sub("cso_toolkit/\n", "pkg/\n", PKG_MANIFEST, fixed = TRUE))
	local_state(dw_apis_allowed = TRUE, dwFunct = fd)
	withr::local_envvar(CSO_TOOLKIT_ROOT = "")
	err <- tryCatch(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE),
	                error = identity)
	expect_envelope(err, "cso_toolkit_diff")
	expect_match(conditionMessage(err), "`vendored:` lists the folder pkg/", fixed = TRUE)
})
