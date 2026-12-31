#-------------------------------------------------------------------
# 00_functions/cso_toolkit_sync.R
# Purpose: Vintage-management helpers for the vendored copies of
#          unicef-drp/cso-toolkit functions in this folder.
#
# Design (handbook chapter "Vendoring and updates"):
#   - Helpers in 00_functions/ are VENDORED COPIES of cso-toolkit code,
#     not sourced live. This pins the vintage per consuming repo.
#   - .toolkit_manifest.yml records the upstream release tag the copies
#     came from (pulled_version, pulled_commit) and the vendored files.
#   - cso_toolkit_check()  -- checks the vendored copy against a target version
#                             (offline; warns when behind) and, in producer
#                             mode, against the latest upstream tag (the
#                             poll respects dw_apis_allowed)
#   - cso_toolkit_diff()   -- compares each vendored file with the file at a
#                             release tag (unchanged / changed / local_edit /
#                             missing_upstream / missing_local)
#   - cso_toolkit_pull()   -- refreshes the vendored files to a release tag
#                             and re-pins the manifest
#   - cso_toolkit_sync()   -- the one call: latest tag, its NEWS, diff, pull
#   - cso_toolkit_update() -- the whole update of a consumer: branch, drops
#                             and adds, pull, verify, tests, commit; prints
#                             the push and pull-request commands
#
# Where upstream files come from: a release tag, never a working tree or a
# branch. With `toolkit_source` (or CSO_TOOLKIT_ROOT) the tag is read from
# that local clone's git history (git cat-file; the clone is never fetched
# or changed). Otherwise the tag is cloned shallowly over HTTPS from
# https://github.com/<source>.git into a temporary folder, which works where
# corporate proxies block api.github.com.
#
# This file is self-contained apart from dw_io.R (`%||%`, .dw_vd(),
# .dw_msg(), .dw_dbg(), .try_get(), .dw_current_user()): a consumer vendors it without
# create_project.R, which calls the git helpers defined here.
#
# Line endings: the toolkit pins LF (.gitattributes), so a vendored file
# has the same bytes on every platform as the blob at its tag. Comparisons
# here also ignore CRLF-only differences, so a consumer clone that checks
# files out with CRLF does not see every file as changed.
#-------------------------------------------------------------------

#' Locate the toolkit manifest next to vendored helpers
#'
#' Internal. Looks for `.toolkit_manifest.yml` in the same directory as the
#' vendored helpers -- typically `<repo>/00_functions/R/`, or
#' `<repo>/00_functions/` in a flat layout. Resolves the directory via the
#' `dwFunct` global when set by the profile, otherwise falls back to
#' `<getwd()>/00_functions`. When that folder has no manifest, its `R/`
#' folder is tried: the flat layout first, then one folder per language.
#'
#' @return Character. Absolute or relative path to
#'   `.toolkit_manifest.yml` (may not exist).
#'
#' @keywords internal
#' @noRd
.cso_manifest_path <- function() {
	# Manifest lives next to the helpers it tracks.
	# Resolve `dwFunct` from .GlobalEnv ONLY (not the caller's frame) so a
	# local variable named `dwFunct` in some sector script can never hijack
	# the lookup.
	root <- if (exists("dwFunct", envir = .GlobalEnv, inherits = FALSE)) {
		get("dwFunct", envir = .GlobalEnv, inherits = FALSE)
	} else {
		file.path(getwd(), "00_functions")
	}
	flat <- file.path(root, ".toolkit_manifest.yml")
	own <- file.path(root, "R", ".toolkit_manifest.yml")
	if (!file.exists(flat) && file.exists(own)) own else flat
}

# The folder of each language's vendored copy, in a one-folder-per-language
# layout (<repo>/00_functions/R/, python/, stata/).
.CSO_LANG_DIRS <- c("R", "python", "stata")

#' The other languages' vendored folders beside this one
#'
#' Internal. Empty unless `mdir` is itself a language folder (`R`, `python`
#' or `stata`), so a flat layout has none.
#'
#' @param mdir Folder of the manifest in use.
#' @return Character vector of folders that hold a manifest.
#' @keywords internal
#' @noRd
.cso_sibling_dirs <- function(mdir) {
	mdir <- normalizePath(mdir, winslash = "/", mustWork = FALSE)
	if (!basename(mdir) %in% .CSO_LANG_DIRS) return(character(0))
	d <- file.path(dirname(mdir), setdiff(.CSO_LANG_DIRS, basename(mdir)))
	d[file.exists(file.path(d, ".toolkit_manifest.yml"))]
}

#' Warn when the languages' vendored copies are pinned to different releases
#'
#' Internal, for [cso_toolkit_check()]. Offline. A sibling manifest that
#' cannot be read, or whose `pulled_version` is not a version (`inrepo`), is
#' left out.
#'
#' @keywords internal
#' @noRd
.cso_warn_pins <- function(mdir, pinned) {
	pins <- c(pinned)
	names(pins) <- basename(normalizePath(mdir, winslash = "/", mustWork = FALSE))
	for (s in .cso_sibling_dirs(mdir)) {
		p <- tryCatch(yaml::read_yaml(file.path(s, ".toolkit_manifest.yml"))$pulled_version,
		              error = function(e) NULL)
		if (!is.null(p) && nzchar(p)) pins[basename(s)] <- as.character(p)
	}
	pins <- pins[intersect(.CSO_LANG_DIRS, names(pins))]
	pins <- pins[!is.na(vapply(pins, .cso_version_norm, character(1)))]   # "inrepo"
	if (length(unique(vapply(pins, .cso_tag, character(1)))) < 2L) return(invisible(FALSE))
	.dw_warn("SYNC_PINS_DIFFER", "cso_toolkit_check",
		sprintf("The languages' vendored copies are pinned to different cso-toolkit releases: %s.",
		        paste(sprintf("%s/ %s", names(pins), vapply(pins, .cso_tag, character(1))), collapse = ", ")),
		why = "the toolkit behaves the same in R, Python and Stata only within one release.",
		fix = "in producer mode, update the older copies to the same release (the handbook, \"Vendoring and updates\", One folder per language).")
	invisible(TRUE)
}

#' Read the toolkit manifest into a named list
#'
#' Internal. Returns `NULL` (with a message) when the `yaml` package is
#' missing or the manifest file does not exist.
#'
#' @return Named list (from `yaml::read_yaml`) or `NULL`.
#'
#' @keywords internal
#' @noRd
.cso_load_manifest <- function() {
	if (!requireNamespace("yaml", quietly = TRUE)) {
		.dw_warn("SYNC_NO_YAML", "cso_toolkit_check", "The package yaml is not installed, so the vendored copy was not checked.",
			why = "the manifest that says which release is vendored is a YAML file.",
			fix = "install.packages(\"yaml\"), then run it again.")
		return(NULL)
	}
	mpath <- .cso_manifest_path()
	if (!file.exists(mpath)) {
		message("cso_toolkit_sync: no manifest at ", mpath,
		        " -- helpers are not vendored from any upstream.")
		return(NULL)
	}
	yaml::read_yaml(mpath)
}

#' Normalise a toolkit tag for version comparison
#'
#' Internal. Strips a leading `v` and any pre-release / build suffix
#' (`-rc1`, `+meta`), so `"v0.9.1"` and `"0.9.1"` compare equal. Returns
#' `NA` for anything that is not a dotted version number (e.g. `"inrepo"`).
#'
#' @param x Character scalar or `NULL`.
#' @return Character scalar (e.g. `"0.9.1"`) or `NA_character_`.
#' @keywords internal
#' @noRd
.cso_version_norm <- function(x) {
	if (is.null(x) || length(x) != 1 || is.na(x)) return(NA_character_)
	x <- sub("^v", "", trimws(as.character(x)))
	x <- sub("[-+].*$", "", x)
	if (!grepl("^[0-9]+(\\.[0-9]+)*$", x)) return(NA_character_)
	x
}

#' Is one toolkit version behind another?
#'
#' Internal. Numeric comparison via [utils::compareVersion()], so
#' `0.10.0` is newer than `0.9.1` (a string comparison gets this wrong).
#'
#' @param pinned,target Character scalars (tags such as `"v0.9.0"`).
#' @return `TRUE` when `pinned` is older than `target`, `FALSE` when it is
#'   the same or newer, `NA` when either is not a version (e.g. `"inrepo"`).
#' @keywords internal
#' @noRd
.cso_version_behind <- function(pinned, target) {
	p <- .cso_version_norm(pinned)
	t <- .cso_version_norm(target)
	if (is.na(p) || is.na(t)) return(NA)
	utils::compareVersion(p, t) < 0
}

#' Format a tag with a single leading `v`
#'
#' @keywords internal
#' @noRd
.cso_tag <- function(x) paste0("v", sub("^v", "", as.character(x)))

#' Draw an ASCII box around lines of text
#'
#' Internal. ASCII only, so it renders the same in every console (no
#' box-drawing characters that a non-UTF-8 Windows console would mangle).
#'
#' @param lines Character vector.
#' @return Character scalar with embedded newlines.
#' @keywords internal
#' @noRd
.cso_box <- function(lines) {
	w <- max(nchar(lines)) + 2
	bar <- paste0("+", strrep("-", w), "+")
	body <- paste0("| ", formatC(lines, width = -(w - 2)), " |")
	paste(c(bar, body, bar), collapse = "\n")
}

# ---------------------------------------------------------------------------
# git and release-tag helpers (create_project.R uses them too)
# ---------------------------------------------------------------------------

#' Read a file as raw bytes
#' @keywords internal
#' @noRd
.cso_bytes <- function(f) readBin(f, "raw", n = file.size(f))

#' Resolve a local cso-toolkit clone
#'
#' `toolkit_source`, else `CSO_TOOLKIT_ROOT`, else (with `checkout = TRUE`)
#' the source checkout the package was loaded from. Stops with an envelope
#' when there is no git clone of the toolkit or no git.
#' @param alt Text that ends each `Fix:` (the caller's way out).
#' @keywords internal
#' @noRd
.cso_toolkit_source <- function(toolkit_source, fn, checkout = TRUE,
                                alt = "or pass `vendor = FALSE` and vendor by hand later") {
	src <- toolkit_source
	if (is.null(src) || !nzchar(src)) src <- Sys.getenv("CSO_TOOLKIT_ROOT")
	if (!nzchar(src) && isTRUE(checkout)) {
		# A source checkout (devtools::load_all()): the package folder is
		# <clone>/r, and system.file() may point at it or at <clone>/r/inst.
		dir <- system.file(package = "csotoolkit")
		for (i in 1:3) {
			if (!nzchar(dir)) break
			dir <- dirname(dir)
			if (file.exists(file.path(dir, "r", "R", "dw_io.R"))) {
				src <- dir
				break
			}
		}
	}
	# A clone: the helpers are read from its git history (a release tag), so
	# the working tree only has to be a git repository of the toolkit.
	if (!nzchar(src) || !file.exists(file.path(src, ".git")) ||
	    !file.exists(file.path(src, "r", "DESCRIPTION"))) {
		stop(sprintf(
			"[cso_toolkit.%s] No cso-toolkit clone to vendor the helpers from%s.\n Why: vendoring copies the helper files of a release tag from a git clone of the toolkit (git history, r/R/); the installed package does not carry them as source.\n Fix: clone unicef-drp/cso-toolkit (with its tags) and pass `toolkit_source = \"<clone>\"` (or set CSO_TOOLKIT_ROOT); %s.",
			fn, if (nzchar(src)) paste0(" (", src, " is not a git clone of cso-toolkit)") else "", alt),
		     call. = FALSE)
	}
	if (!nzchar(Sys.which("git"))) {
		stop(sprintf(
			"[cso_toolkit.%s] Vendoring reads the helpers from the clone's git history, but git is not on the PATH.\n Fix: install git, %s.",
			fn, alt), call. = FALSE)
	}
	normalizePath(src, winslash = "/")
}

#' Run git in a clone; stdout lines, or NULL when git exits non-zero
#' @keywords internal
#' @noRd
.cso_git_out <- function(src, ...) {
	out <- suppressWarnings(system2("git", c("-C", shQuote(src), ...),
	                                stdout = TRUE, stderr = FALSE))
	if ((attr(out, "status") %||% 0L) != 0L) return(NULL)
	out
}

#' The release tag to vendor and the commit it points to
#'
#' `toolkit_version = NULL` takes the clone's latest release tag (`v` and
#' dot-separated numbers; pre-release tags such as `v1.0.0-rc1` are left
#' out). A version without the leading `v` gets one.
#' @param arg Name of the caller's argument, for the messages.
#' @keywords internal
#' @noRd
.cso_resolve_tag <- function(src, toolkit_version, fn, arg = "toolkit_version") {
	if (is.null(toolkit_version)) {
		tags <- .cso_git_out(src, "tag", "--list", shQuote("v*"), "--sort=-v:refname")
		tags <- tags[grepl("^v[0-9]+(\\.[0-9]+)*$", tags)]
		if (!length(tags)) {
			stop(sprintf(
				"[cso_toolkit.%s] The clone at %s has no release tag (v<major>.<minor>.<patch>).\n Why: vendored helpers come from a release tag, never from a working tree, so the manifest names a real release.\n Fix: fetch the tags (git -C \"%s\" fetch --tags), or pass `%s = \"vX.Y.Z\"`.",
				fn, src, src, arg), call. = FALSE)
		}
		tag <- tags[1]
	} else {
		if (!(is.character(toolkit_version) && length(toolkit_version) == 1 &&
		      !is.na(toolkit_version) && nzchar(toolkit_version))) {
			stop(sprintf("[cso_toolkit.%s] `%s` must be one tag name, e.g. \"v0.9.1\".\n Fix: pass a release tag of the clone, or NULL for its latest.", fn, arg),
			     call. = FALSE)
		}
		tag <- .cso_norm_tag(toolkit_version)
	}
	sha <- .cso_git_out(src, "rev-list", "-n", "1", paste0("refs/tags/", tag))
	if (is.null(sha) || !length(sha) || !grepl("^[0-9a-f]{40}$", sha[1])) {
		have <- .cso_git_out(src, "tag", "--list", shQuote("v*"), "--sort=-v:refname")
		stop(sprintf(
			"[cso_toolkit.%s] Tag %s does not exist in the clone at %s.\n Why: vendored helpers come from a release tag, never from a working tree or a branch.\n Fix: pass one of the clone's tags (latest: %s), or fetch the tags first (git -C \"%s\" fetch --tags).",
			fn, tag, src, if (length(have)) paste(utils::head(have, 5), collapse = ", ") else "none", src),
		     call. = FALSE)
	}
	list(tag = tag, sha = sha[1])
}

#' Bytes of a file at a commit (git cat-file blob), or NULL if absent
#' @keywords internal
#' @noRd
.cso_git_blob <- function(src, sha, path) {
	tmp <- tempfile("blob_")
	on.exit(unlink(tmp))
	st <- suppressWarnings(system2("git", c("-C", shQuote(src), "cat-file", "blob",
	                                        paste0(sha, ":", path)),
	                               stdout = tmp, stderr = FALSE))
	if (!identical(as.integer(st), 0L) || !file.exists(tmp)) return(NULL)
	.cso_bytes(tmp)
}

#' The user name recorded as `pulled_by`
#' @keywords internal
#' @noRd
.cso_user <- function() {
	u <- .dw_current_user()
	if (!nzchar(u)) u <- "unknown"
	u
}

#' A version written as a tag: `0.9.1` -> `v0.9.1`; other names unchanged
#' @keywords internal
#' @noRd
.cso_norm_tag <- function(x) if (grepl("^[0-9]", x)) paste0("v", x) else x

#' The highest release tag (`vX.Y.Z`, no pre-releases), compared numerically
#' @keywords internal
#' @noRd
.cso_latest_version_tag <- function(tags) {
	tags <- unique(tags[grepl("^v[0-9]+(\\.[0-9]+)*$", tags)])
	if (!length(tags)) return(NULL)
	tags[order(numeric_version(sub("^v", "", tags)), decreasing = TRUE)][1]
}

#' Run a git command that reaches the network
#'
#' No credential prompt (`GIT_TERMINAL_PROMPT=0`), a timeout, stderr kept
#' for the error message. Returns the output with a `status` attribute.
#' @keywords internal
#' @noRd
.cso_git_net <- function(args, timeout = 300) {
	old <- Sys.getenv("GIT_TERMINAL_PROMPT", unset = NA)
	Sys.setenv(GIT_TERMINAL_PROMPT = "0")
	on.exit(if (is.na(old)) Sys.unsetenv("GIT_TERMINAL_PROMPT") else Sys.setenv(GIT_TERMINAL_PROMPT = old))
	out <- tryCatch(suppressWarnings(system2("git", args, stdout = TRUE, stderr = TRUE,
	                                         timeout = timeout)),
	                error = function(e) structure(conditionMessage(e), status = 1L))
	if (is.null(attr(out, "status"))) attr(out, "status") <- 0L
	out
}

#' HTTPS URL of a GitHub `owner/repo`
#' @keywords internal
#' @noRd
.cso_remote_url <- function(source_repo) sprintf("https://github.com/%s.git", source_repo)

#' Latest release tag via `git ls-remote` (no API), or NULL
#' @keywords internal
#' @noRd
.cso_ls_remote_latest <- function(source_repo) {
	if (!nzchar(Sys.which("git"))) return(NULL)
	out <- .cso_git_net(c("ls-remote", "--tags", "--refs", .cso_remote_url(source_repo)), 60)
	if (!identical(as.integer(attr(out, "status")), 0L)) return(NULL)
	tags <- sub("^.*\trefs/tags/", "", out[grepl("\trefs/tags/", out, fixed = TRUE)])
	.cso_latest_version_tag(tags)
}

#' Look up the latest tag at the upstream repo
#'
#' Internal. Tries `gh api repos/<source>/releases/latest --jq .tag_name`
#' first (no auth flicker when `gh auth status` is good); falls back to
#' `httr::GET` on `api.github.com` when `gh` is missing; then to
#' `git ls-remote --tags` over HTTPS (the highest `vX.Y.Z` tag), which
#' works where proxies block api.github.com. Returns `NULL` when every path
#' fails (unreachable network, repo absent, no releases).
#'
#' @param source_repo Character. `"owner/repo"` slug.
#'
#' @return Character tag (e.g. `"v0.2.0"`), or `NULL`.
#'
#' @keywords internal
#' @noRd
.cso_upstream_latest_tag <- function(source_repo) {
	# Use gh CLI when available; otherwise raw GitHub API via httr
	if (Sys.which("gh") != "") {
		out <- tryCatch(
			system2("gh",
			        args = c("api",
			                 sprintf("repos/%s/releases/latest", source_repo),
			                 "--jq", ".tag_name"),
			        stdout = TRUE, stderr = FALSE),
			error = function(e) character(0),
			warning = function(w) character(0)
		)
		if (length(out) > 0 && nzchar(out[1])) return(out[1])
	}
	# Fallback: httr GET
	if (requireNamespace("httr", quietly = TRUE) &&
	    requireNamespace("jsonlite", quietly = TRUE)) {
		url <- sprintf("https://api.github.com/repos/%s/releases/latest", source_repo)
		resp <- tryCatch(httr::GET(url), error = function(e) NULL)
		if (!is.null(resp) && httr::status_code(resp) == 200) {
			body <- httr::content(resp, as = "parsed", type = "application/json")
			if (!is.null(body$tag_name)) return(body$tag_name)
		}
	}
	# Fallback: git over HTTPS (no API)
	.cso_ls_remote_latest(source_repo)
}

#' `toolkit_source`, else `CSO_TOOLKIT_ROOT`, else NULL (= read from GitHub)
#' @keywords internal
#' @noRd
.cso_local_source <- function(toolkit_source) {
	if (!is.null(toolkit_source) && length(toolkit_source) == 1 && !is.na(toolkit_source) &&
	    nzchar(toolkit_source)) return(as.character(toolkit_source))
	env <- Sys.getenv("CSO_TOOLKIT_ROOT")
	if (nzchar(env)) env else NULL
}

.CSO_PKG <- "cso_toolkit/"

#' Where a vendored file lives in the toolkit repository
#'
#' `cso_toolkit/<path>` (the Python package copy) maps to
#' `python/src/<path>`, whatever the file type. A flat `*.R` maps to
#' `r/R/`, a flat `*.py` to `python/src/`. A flat `README.md` maps to the
#' folder of the other flat vendored files (`files`): `r/R/README.md` when
#' they are all R, `python/src/README.md` when they are all Python. A
#' README is synced only when the manifest lists it: a scaffolded
#' repository's `00_functions/README.md` comes from the project template
#' instead.
#' @keywords internal
#' @noRd
.cso_upstream_path <- function(f, fn, files = f) {
	if (startsWith(f, .CSO_PKG) && nchar(f) > nchar(.CSO_PKG) && !endsWith(f, "/")) {
		return(paste0("python/src/", substring(f, nchar(.CSO_PKG) + 1L)))
	}
	if (grepl("\\.[Rr]$", f)) return(paste0("r/R/", f))
	if (grepl("\\.py$", f)) return(paste0("python/src/", f))
	if (identical(f, "README.md")) {
		flat <- files[!grepl("/", files, fixed = TRUE)]
		has_r <- any(grepl("\\.[Rr]$", flat))
		has_py <- any(grepl("\\.py$", flat))
		if (has_r && !has_py) return("r/R/README.md")
		if (has_py && !has_r) return("python/src/README.md")
		stop(sprintf(
			"[cso_toolkit.%s] Cannot tell which README.md the vendored copy follows.\n Why: README.md maps to the folder of the other vendored files, r/R/ when they are all *.R and python/src/ when they are all *.py; `vendored:` lists %s.\n Fix: remove README.md from `vendored:` in .toolkit_manifest.yml and update it by hand.",
			fn, if (has_r) "both" else "neither"), call. = FALSE)
	}
	stop(sprintf(
		"[cso_toolkit.%s] Cannot tell where the vendored file %s lives in cso-toolkit.\n Why: vendored files are mapped by extension: *.R to r/R/, *.py to python/src/ (and README.md to the folder of the others); cso_toolkit/<path> maps to python/src/<path>.\n Fix: remove %s from `vendored:` in .toolkit_manifest.yml (vendor it by hand), or fix the file name.",
		fn, f, f), call. = FALSE)
}

#' The files of a vendored package copy, as `cso_toolkit/<path>`
#'
#' Bytecode (`__pycache__/`, `*.pyc`, `*.pyo`) and the pull's own temporary
#' files are not part of the copy.
#' @keywords internal
#' @noRd
.cso_pkg_local_files <- function(pkg) {
	if (!dir.exists(pkg)) return(character(0))
	rel <- list.files(pkg, recursive = TRUE, all.files = TRUE, no.. = TRUE)
	rel <- gsub("\\", "/", rel, fixed = TRUE)
	drop <- grepl("(^|/)__pycache__/", rel) | grepl("\\.py[co]$", rel) | grepl("\\.cso_tmp$", rel)
	paste0(.CSO_PKG, rel[!drop])
}

#' The manifest's `vendored:` list, with the package folder expanded
#'
#' The folder entry `cso_toolkit/` becomes every file under `python/src/`
#' at the tag and every file already in the local copy, so files new
#' upstream are added and files removed upstream are kept and reported.
#' Listed files keep their order; the folder's files follow at its place,
#' sorted by code point (`method = "radix"`, as Python's `sorted()`).
#' @keywords internal
#' @noRd
.cso_vendored_files <- function(m, mdir, tree, fn) {
	out <- character(0)
	for (e in as.character(unlist(m$vendored))) {
		if (endsWith(e, "/")) {
			if (!identical(e, .CSO_PKG)) {
				stop(sprintf(
					"[cso_toolkit.%s] `vendored:` lists the folder %s, which the sync helpers cannot map.\n Why: the one folder entry is cso_toolkit/, the Python package copy (python/src/ at the tag); every other entry names one file.\n Fix: list the files of %s one by one, or rename the package copy's folder to cso_toolkit/.",
					fn, e, e), call. = FALSE)
			}
			up <- .cso_git_out(tree$dir, "-c", "core.quotepath=off", "ls-tree", "-r", "--name-only",
			                   tree$sha, "--", "python/src") %||% character(0)
			up <- up[startsWith(up, "python/src/")]
			files <- unique(c(paste0(.CSO_PKG, substring(up, nchar("python/src/") + 1L)),
			                  .cso_pkg_local_files(file.path(mdir, "cso_toolkit"))))
			out <- c(out, sort(setdiff(files, out), method = "radix"))
		} else if (!(e %in% out)) {
			out <- c(out, e)
		}
	}
	out
}

#' The release tag a call works on: the argument, or the latest
#' @keywords internal
#' @noRd
.cso_target_tag <- function(m, target_version, local, fn) {
	if (!is.null(target_version)) {
		if (!(is.character(target_version) && length(target_version) == 1 &&
		      !is.na(target_version) && grepl("^[A-Za-z0-9._-]+$", target_version))) {
			stop(sprintf("[cso_toolkit.%s] `target_version` must be one tag name, e.g. \"v0.9.1\".\n Fix: pass a release tag of cso-toolkit, or NULL for the latest.", fn),
			     call. = FALSE)
		}
		return(.cso_norm_tag(target_version))
	}
	if (!is.null(local)) {
		src <- .cso_toolkit_source(local, fn, checkout = FALSE, alt = .CSO_ALT_GITHUB)
		return(.cso_resolve_tag(src, NULL, fn, arg = "target_version")$tag)
	}
	tag <- .cso_upstream_latest_tag(m$source)
	if (is.null(tag)) {
		.dw_stop("SOURCE_NO_ANSWER", sprintf(
			"[cso_toolkit.%s] Could not find the latest release of %s.\n Why: neither the gh CLI, the GitHub API nor `git ls-remote` over HTTPS reached GitHub.\n Fix: check the network, or pass `target_version = \"vX.Y.Z\"`, or `toolkit_source = \"<a local cso-toolkit clone>\"`.",
			fn, m$source))
	}
	.cso_norm_tag(tag)
}

.CSO_ALT_GITHUB <- "or leave `toolkit_source` unset (and CSO_TOOLKIT_ROOT empty) to read the tag from GitHub"

#' The upstream files at a release tag: a git dir to read blobs from
#'
#' With a local clone (`toolkit_source` / `CSO_TOOLKIT_ROOT`) its history is
#' read as is: no fetch, no checkout. Otherwise the tag is cloned shallowly
#' (`--depth 1 --no-checkout`) from GitHub over HTTPS into a temporary
#' folder; call `$cleanup()` when done. `base` (the manifest's
#' `pulled_version`) is resolved too when it can be, so local edits can be
#' told apart from upstream changes; `base_commit` (`pulled_commit`) is the
#' fallback.
#'
#' @return List: `dir`, `tag`, `sha`, `local`, `base_sha` (or NULL),
#'   `cleanup`.
#' @keywords internal
#' @noRd
.cso_upstream_tree <- function(source_repo, tag, toolkit_source, fn,
                               base = NULL, base_commit = NULL, d = FALSE) {
	local <- .cso_local_source(toolkit_source)
	if (!is.null(local)) {
		src <- .cso_toolkit_source(local, fn, checkout = FALSE, alt = .CSO_ALT_GITHUB)
		rel <- .cso_resolve_tag(src, tag, fn, arg = "target_version")
		tree <- list(dir = src, tag = rel$tag, sha = rel$sha, local = TRUE,
		             cleanup = function() invisible(NULL))
		.dw_dbg(fn, "reading ", rel$tag, " (", rel$sha, ") from the local clone ", src, d = d)
	} else {
		if (!nzchar(Sys.which("git"))) {
			stop(sprintf("[cso_toolkit.%s] Reading a cso-toolkit release needs git, which is not on the PATH.\n Fix: install git.", fn),
			     call. = FALSE)
		}
		if (!grepl("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", source_repo %||% "")) {
			stop(sprintf("[cso_toolkit.%s] The manifest's `source:` (%s) is not a GitHub owner/repo.\n Fix: set `source: \"unicef-drp/cso-toolkit\"` in .toolkit_manifest.yml.",
			             fn, source_repo %||% "<unset>"), call. = FALSE)
		}
		dir <- tempfile("cso_upstream_")
		url <- .cso_remote_url(source_repo)
		.dw_dbg(fn, "git clone --depth 1 --branch ", tag, " --no-checkout ", url, d = d)
		out <- .cso_git_net(c("clone", "--quiet", "--depth", "1", "--branch", tag,
		                      "--no-checkout", url, shQuote(dir)), 300)
		if (!identical(as.integer(attr(out, "status")), 0L)) {
			unlink(dir, recursive = TRUE, force = TRUE)
			# git's words for a tag the source does not have; otherwise it was not reached
			gone <- any(grepl("not found in upstream", out, fixed = TRUE))
			.dw_stop(if (gone) "SOURCE_REFUSED" else "SOURCE_NO_ANSWER", sprintf(
				"[cso_toolkit.%s] Could not read tag %s from %s.\n   git: %s\n Why: the tag does not exist there, or GitHub is not reachable over HTTPS from this machine.\n Fix: check the tag name (cso_toolkit_check(quiet = FALSE) shows the latest) and the network; or pass `toolkit_source = \"<a local cso-toolkit clone>\"` after `git -C <clone> fetch --tags`.",
				fn, tag, url, paste(utils::tail(out, 3), collapse = " | ")))
		}
		sha <- .cso_git_out(dir, "rev-parse", "HEAD")
		tree <- list(dir = normalizePath(dir, winslash = "/"), tag = tag, sha = sha[1], local = FALSE,
		             cleanup = function() unlink(dir, recursive = TRUE, force = TRUE))
		.dw_dbg(fn, "cloned ", tag, " (", sha[1], ") into ", dir, d = d)
	}

	tree$base_sha <- NULL
	if (!is.null(base) && !is.na(.cso_version_norm(base))) {
		btag <- .cso_norm_tag(base)
		if (identical(btag, tree$tag)) {
			tree$base_sha <- tree$sha
		} else {
			if (!tree$local) {
				.cso_git_net(c("-C", shQuote(tree$dir), "fetch", "--quiet", "--depth", "1",
				               "origin", "tag", btag), 120)
			}
			bsha <- .cso_git_out(tree$dir, "rev-list", "-n", "1", paste0("refs/tags/", btag))
			if (length(bsha) && grepl("^[0-9a-f]{40}$", bsha[1])) tree$base_sha <- bsha[1]
		}
	}
	if (is.null(tree$base_sha) && is.character(base_commit) && length(base_commit) == 1 &&
	    grepl("^[0-9a-f]{40}$", base_commit)) {
		if (identical(.cso_git_out(tree$dir, "cat-file", "-t", base_commit), "commit")) {
			tree$base_sha <- base_commit
		}
	}
	.dw_dbg(fn, "base (pulled_version ", base %||% "<none>", "): ",
	        tree$base_sha %||% "not available; local edits cannot be told from upstream changes", d = d)
	tree
}

#' Bytes equal, ignoring CRLF vs LF
#' @keywords internal
#' @noRd
.cso_same <- function(a, b) {
	if (identical(a, b)) return(TRUE)
	lf <- function(x) {
		n <- length(x)
		if (n < 2) return(x)
		x[!(x == as.raw(13L) & c(x[-1], as.raw(0L)) == as.raw(10L))]
	}
	identical(lf(a), lf(b))
}

#' sha256 of raw bytes (hex), or NA when digest is not installed
#' @keywords internal
#' @noRd
.cso_sha256 <- function(x) {
	if (is.null(x) || !requireNamespace("digest", quietly = TRUE)) return(NA_character_)
	digest::digest(x, algo = "sha256", serialize = FALSE)
}

#' Compare every vendored file with the release tag
#'
#' @return List: `frame` (file, status, sha256_local, sha256_target) and
#'   `target` (named list of the tag's bytes, NULL where absent).
#' @keywords internal
#' @noRd
.cso_diff_core <- function(m, mdir, tree, fn) {
	files <- .cso_vendored_files(m, mdir, tree, fn)
	up <- vapply(files, .cso_upstream_path, character(1), fn = fn, files = files,
	             USE.NAMES = FALSE)
	edits <- as.character(unlist(m$local_edits))
	edits <- unique(c(edits, basename(edits)))
	target <- stats::setNames(vector("list", length(files)), files)
	status <- character(length(files))
	sl <- st <- rep(NA_character_, length(files))
	for (i in seq_along(files)) {
		f <- files[i]
		lp <- file.path(mdir, f)
		loc <- if (file.exists(lp)) .cso_bytes(lp) else NULL
		tgt <- .cso_git_blob(tree$dir, tree$sha, up[i])
		if (!is.null(tgt)) target[[i]] <- tgt
		sl[i] <- .cso_sha256(loc)
		st[i] <- .cso_sha256(tgt)
		status[i] <- if (is.null(tgt)) {
			"missing_upstream"
		} else if (is.null(loc)) {
			"missing_local"
		} else if (.cso_same(loc, tgt)) {
			"unchanged"
		} else if (f %in% edits) {
			"local_edit"
		} else if (!is.null(tree$base_sha) && {
			base <- .cso_git_blob(tree$dir, tree$base_sha, up[i])
			is.null(base) || !.cso_same(loc, base)
		}) {
			# The vendored copy is not what pulled_version shipped: edited here.
			"local_edit"
		} else {
			"changed"
		}
	}
	frame <- data.frame(file = files, status = status, sha256_local = sl, sha256_target = st,
	                    stringsAsFactors = FALSE)
	list(frame = frame, target = target)
}

#' Attach the release details to a diff frame
#' @keywords internal
#' @noRd
.cso_diff_attrs <- function(df, m, tree) {
	attr(df, "source") <- m$source
	attr(df, "pulled_version") <- m$pulled_version %||% NA_character_
	attr(df, "target_version") <- tree$tag
	attr(df, "target_commit") <- tree$sha
	df
}

.CSO_STATUSES <- c("changed", "local_edit", "missing_local", "missing_upstream", "unchanged")

#' One-paragraph summary of a diff
#' @keywords internal
#' @noRd
.cso_diff_report <- function(df, m, tree, mdir, fn, v) {
	if (!isTRUE(v)) return(invisible(NULL))
	n <- vapply(.CSO_STATUSES, function(s) sum(df$status == s), integer(1))
	head <- sprintf("[cso_toolkit.%s] %s %s (%s) vs vendored %s in %s: %d changed, %d local edit(s), %d missing locally, %d missing upstream, %d unchanged",
	                fn, m$source, tree$tag, substr(tree$sha, 1, 7), .cso_tag(m$pulled_version %||% "?"),
	                mdir, n[["changed"]], n[["local_edit"]], n[["missing_local"]],
	                n[["missing_upstream"]], n[["unchanged"]])
	rows <- df[df$status != "unchanged", , drop = FALSE]
	body <- if (nrow(rows)) sprintf("   %-17s %s", rows$status, rows$file) else character(0)
	message(paste(c(head, body), collapse = "\n"))
	invisible(NULL)
}

#' Show the differences between a vendored file and the tag's
#' @keywords internal
#' @noRd
.cso_show_diff <- function(local, target, f, tag) {
	d <- tempfile("cso_diff_")
	on.exit(unlink(d, recursive = TRUE, force = TRUE))
	dir.create(file.path(d, "vendored"), recursive = TRUE)
	dir.create(file.path(d, tag), recursive = TRUE)
	writeBin(local %||% raw(0), file.path(d, "vendored", f))
	writeBin(target %||% raw(0), file.path(d, tag, f))
	out <- suppressWarnings(system2("git", c("-C", shQuote(d), "diff", "--no-index", "--no-color",
	                                         "--", paste0("vendored/", f), paste0(tag, "/", f)),
	                                stdout = TRUE, stderr = TRUE))
	message(paste(out, collapse = "\n"))
	invisible(NULL)
}

#' Prompt and interactivity, separate so tests can replace them
#' @keywords internal
#' @noRd
.cso_ask <- function(prompt) readline(prompt)

#' @keywords internal
#' @noRd
.cso_interactive <- function() interactive()

#' Ask overwrite / skip / show diff for one file; TRUE = overwrite
#' @keywords internal
#' @noRd
.cso_confirm_file <- function(f, status, local, target, from, to) {
	what <- if (status == "missing_local") "is missing here" else "changed upstream"
	for (i in 1:10) {
		a <- tolower(trimws(.cso_ask(sprintf("%s %s (%s -> %s). [o]verwrite, [s]kip, show [d]iff? ",
		                                      f, what, from, to))))
		if (a %in% c("o", "overwrite", "y", "yes")) return(TRUE)
		if (a %in% c("s", "skip", "n", "no")) return(FALSE)
		if (a %in% c("d", "diff")) .cso_show_diff(local, target, f, to)
	}
	FALSE
}

#' Write bytes atomically: a temporary file in the same folder, then rename
#'
#' Creates the folder when missing (a package file new upstream, in a new
#' subfolder).
#' @keywords internal
#' @noRd
.cso_write_atomic <- function(bytes, dest) {
	if (!dir.exists(dirname(dest))) dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
	tmp <- file.path(dirname(dest), paste0(".", basename(dest), ".cso_tmp"))
	writeBin(bytes, tmp)
	if (!file.rename(tmp, dest)) {
		unlink(tmp)
		stop(sprintf("[cso_toolkit.cso_toolkit_pull] Could not replace %s.\n Fix: close any program holding the file open and run the pull again.", dest),
		     call. = FALSE)
	}
	invisible(dest)
}

#' Re-pin the manifest by editing its lines in place
#'
#' Sets `pulled_version`, `pulled_commit` (added after `pulled_version`),
#' the date key that exists (`pulled_date` or `pulled_at`; `pulled_date` is
#' added if neither), `pulled_by`, and an existing `files:` block, which is
#' made to list exactly the files in `hashes` (see
#' `.cso_files_block_set()`); it stops, writing nothing, when the block
#' would not. Every other line -- comments, `vendored`, `local_edits`,
#' `target_version`, unknown keys -- is left as it is, and so are the line
#' endings.
#' @param hashes Named character: file -> sha256 of the vendored bytes now,
#'   for every vendored file on disk.
#' @param fn Character, the calling function, for the error prefix.
#' @keywords internal
#' @noRd
.cso_manifest_update <- function(path, tag, sha, date, user, hashes = character(0),
                                fn = "cso_toolkit_pull") {
	s <- rawToChar(.cso_bytes(path))
	eol <- if (grepl("\r\n", s, fixed = TRUE)) "\r\n" else "\n"
	ends <- grepl("\n$", s)
	lines <- strsplit(s, "\r?\n")[[1]]
	if (!length(lines)) lines <- character(0)

	set_key <- function(lines, key, value, after) {
		i <- grep(paste0("^", key, ":"), lines)
		new <- sprintf('%s: "%s"', key, value)
		if (length(i)) {
			i <- i[1]
			rest <- sub(paste0("^", key, ":[ \t]*"), "", lines[i])
			cm <- regmatches(rest, regexpr("[ \t]+#.*$", rest))
			lines[i] <- paste0(new, if (length(cm)) cm else "")
			return(list(lines = lines, at = i))
		}
		at <- if (length(after) && !is.na(after)) after else length(lines)
		list(lines = append(lines, new, after = at), at = at + 1L)
	}
	src_line <- grep("^source:", lines)[1]
	r <- set_key(lines, "pulled_version", tag, if (is.na(src_line)) 0L else src_line)
	r <- set_key(r$lines, "pulled_commit", sha, r$at)
	date_key <- if (length(grep("^pulled_date:", r$lines))) "pulled_date" else
		if (length(grep("^pulled_at:", r$lines))) "pulled_at" else "pulled_date"
	r <- set_key(r$lines, date_key, date, r$at)
	r <- set_key(r$lines, "pulled_by", user, r$at)
	lines <- r$lines

	# An existing `files:` block of per-file hashes: made to list exactly the
	# vendored files on disk (`hashes`), one line each. A manifest without
	# the block stays without one.
	fb <- grep("^files:[ \t]*(#.*)?$", lines)
	if (length(fb)) {
		lines <- .cso_files_block_set(lines, fb[1], hashes)
		got <- .cso_files_block_read(lines, fb[1])
		want <- hashes[order(names(hashes), method = "radix")]
		if (!identical(unname(got), unname(want)) ||
		    !identical(as.character(names(got)), as.character(names(want)))) {
			miss <- setdiff(names(want), names(got))
			extra <- setdiff(names(got), names(want))
			wrong <- intersect(names(want), names(got))
			wrong <- wrong[is.na(got[wrong]) | want[wrong] != got[wrong]]
			stop(sprintf(
				"[cso_toolkit.%s] The manifest's files: block would not match the vendored files after the update.\n   no line: %s\n   not vendored: %s\n   wrong hash: %s\n Why: a line of the block could not be read as `file: \"sha256\"`, so the block cannot be made to list exactly the vendored files.\n Fix: the vendored files are written but the manifest is not re-pinned: restore the folder with git checkout, write the files: block as one `file: \"sha256\"` line per vendored file, and run the update again.",
				fn, paste(miss, collapse = ", "), paste(extra, collapse = ", "),
				paste(wrong, collapse = ", ")), call. = FALSE)
		}
	}
	out <- paste0(paste(lines, collapse = eol), if (ends) eol else "")
	.cso_write_atomic(charToRaw(out), path)
}

# One line of a `files:` block: indent, key (quotes allowed), padding, colon.
.CSO_FILES_LINE <- "^([ \t]+)([\"']?)([^\"':#][^\"':]*?)\\2([ \t]*):([ \t]*)(.*)$"

#' Make a manifest's `files:` block list exactly the files in `hashes`
#'
#' Walks the block (the indented and blank lines after `files:`): a line
#' for a file in `hashes` gets that sha256 (the first line for a file, when
#' there are two; the rest go), a line for any other file is removed, and
#' comments and blank lines stay. A file with no line gets one, after the
#' block's last line, in the order of `hashes` and in the layout of the
#' block's first line (indent, key padding, space after the colon; two
#' spaces and `file: "sha256"` when the block is empty). Mirror of Python
#' `_cso_files_block_set()`: the same bytes.
#' @param lines Character, the manifest's lines.
#' @param fb Integer, the index of the `files:` line.
#' @param hashes Named character: file -> sha256.
#' @keywords internal
#' @noRd
.cso_files_block_set <- function(lines, fb, hashes) {
	i <- fb + 1L
	while (i <= length(lines) && (grepl("^[ \t]", lines[i]) || !nzchar(trimws(lines[i])))) i <- i + 1L
	block <- if (i > fb + 1L) lines[(fb + 1L):(i - 1L)] else character(0)
	after <- if (i <= length(lines)) lines[i:length(lines)] else character(0)

	first <- NULL
	seen <- character(0)
	keep <- logical(length(block))
	for (j in seq_along(block)) {
		ln <- block[j]
		if (!nzchar(trimws(ln)) || grepl("^[ \t]*#", ln) || !grepl(.CSO_FILES_LINE, ln, perl = TRUE)) {
			keep[j] <- TRUE
			next
		}
		p <- regmatches(ln, regexec(.CSO_FILES_LINE, ln, perl = TRUE))[[1]]
		if (is.null(first)) first <- p
		key <- p[4]
		if (!(key %in% names(hashes)) || key %in% seen) next
		seen <- c(seen, key)
		keep[j] <- TRUE
		h <- hashes[[key]]
		block[j] <- if (grepl("[0-9a-f]{64}", ln)) {
			sub("\"?[0-9a-f]{64}\"?", paste0("\"", h, "\""), ln)
		} else {
			paste0(p[2], p[3], key, p[3], p[5], ":", if (nzchar(p[6])) p[6] else " ", "\"", h, "\"")
		}
	}
	block <- block[keep]

	add <- setdiff(names(hashes), seen)
	if (length(add)) {
		indent <- "  "; width <- 0L; sep <- " "
		if (!is.null(first)) {
			indent <- first[2]
			if (nzchar(first[5])) width <- nchar(first[3]) * 2L + nchar(first[4]) + nchar(first[5])
			if (nzchar(first[6])) sep <- first[6]
		}
		new <- vapply(add, function(k) {
			pad <- if (width > 0L) strrep(" ", max(width - nchar(k), 1L)) else ""
			paste0(indent, k, pad, ":", sep, "\"", hashes[[k]], "\"")
		}, character(1), USE.NAMES = FALSE)
		last <- which(nzchar(trimws(block)))
		at <- if (length(last)) max(last) else 0L
		block <- append(block, new, after = at)
	}
	c(lines[seq_len(fb)], block, after)
}

#' The entries of a manifest's `files:` block: file -> sha256, sorted
#' @keywords internal
#' @noRd
.cso_files_block_read <- function(lines, fb) {
	out <- character(0)
	i <- fb + 1L
	while (i <= length(lines) && (grepl("^[ \t]", lines[i]) || !nzchar(trimws(lines[i])))) {
		ln <- lines[i]
		i <- i + 1L
		if (grepl("^[ \t]*#", ln) || !grepl(.CSO_FILES_LINE, ln, perl = TRUE)) next
		p <- regmatches(ln, regexec(.CSO_FILES_LINE, ln, perl = TRUE))[[1]]
		h <- regmatches(p[7], regexpr("[0-9a-f]{64}", p[7]))
		out[[p[4]]] <- if (length(h)) h else NA_character_
	}
	out[order(names(out), method = "radix")]
}

#' The NEWS.md sections after `from`, up to and including `to`
#'
#' Sections are `## vX.Y.Z ...` headings. Lines under a `###` heading that
#' names Breaking or Changed, and lines that say BREAKING, are flagged with
#' `!! `. `from` that is not a version (e.g. `inrepo`) gives `to`'s section
#' only.
#' @return List: `lines` (character, ready to print) and `flagged`
#'   (character, e.g. `"v0.10.0: ### Changed"`).
#' @keywords internal
#' @noRd
.cso_news_between <- function(text, from, to) {
	lines <- strsplit(text, "\r?\n")[[1]]
	h <- grep("^##[ \t]+v?[0-9]", lines)
	out <- character(0)
	flagged <- character(0)
	t <- .cso_version_norm(to)
	f <- .cso_version_norm(from)
	for (k in seq_along(h)) {
		ver <- .cso_version_norm(sub("^##[ \t]+(v?[0-9][^ \t(]*).*$", "\\1", lines[h[k]]))
		if (is.na(ver) || is.na(t)) next
		keep <- utils::compareVersion(ver, t) <= 0 &&
			(if (is.na(f)) utils::compareVersion(ver, t) == 0 else utils::compareVersion(ver, f) > 0)
		if (!keep) next
		end <- if (k < length(h)) h[k + 1] - 1L else length(lines)
		sec <- lines[h[k]:end]
		while (length(sec) && !nzchar(trimws(sec[length(sec)]))) sec <- sec[-length(sec)]
		flag <- FALSE
		for (j in seq_along(sec)) {
			ln <- sec[j]
			if (grepl("^#{1,3}[ \t]", ln) && !grepl("^###", ln)) {
				flag <- FALSE
			} else if (grepl("^###", ln)) {
				flag <- grepl("breaking|changed", ln, ignore.case = TRUE)
				if (flag) flagged <- c(flagged, sprintf("v%s: %s", ver, ln))
			}
			hit <- flag || grepl("BREAKING", ln, fixed = TRUE)
			if (!flag && grepl("BREAKING", ln, fixed = TRUE)) {
				flagged <- c(flagged, sprintf("v%s: %s", ver, substr(trimws(ln), 1, 70)))
			}
			sec[j] <- if (!nzchar(trimws(ln))) "" else paste0(if (hit) "!! " else "   ", ln)
		}
		out <- c(out, sec, "")
	}
	list(lines = out, flagged = flagged)
}

#' Is `dir` inside a git work tree with uncommitted changes under it?
#'
#' @return `NA` when `dir` is not in a git repository (or git is missing),
#'   else a character vector of `git status --porcelain` lines (empty when
#'   clean).
#' @keywords internal
#' @noRd
.cso_dirty <- function(dir) {
	if (!nzchar(Sys.which("git"))) return(NA)
	inside <- .cso_git_out(dir, "rev-parse", "--is-inside-work-tree")
	if (!identical(inside, "true")) return(NA)
	.cso_git_out(dir, "status", "--porcelain", "--", ".") %||% character(0)
}

#' Guards shared by diff, pull and sync: manifest and source
#' @keywords internal
#' @noRd
.cso_require_manifest <- function(fn) {
	m <- .cso_load_manifest()
	if (is.null(m)) {
		stop(sprintf(
			"[cso_toolkit.%s] No manifest; cannot refresh.\n Why: the manifest names the upstream and the vendored files.\n Looked under: %s\n Fix: create a .toolkit_manifest.yml next to the vendored helpers. See templates/.toolkit_manifest.yml for the schema.",
			fn, .cso_manifest_path()), call. = FALSE)
	}
	if (is.null(m$source) || !nzchar(m$source)) {
		stop(sprintf(
			"[cso_toolkit.%s] Manifest has no `source:` key.\n Why: the source names the repository to read the release from.\n Manifest path: %s\n Fix: add `source: \"owner/repo\"` to the manifest.",
			fn, .cso_manifest_path()), call. = FALSE)
	}
	m
}

#' Show per-file differences between the vendored copy and a release
#'
#' Compares every file listed under `vendored:` in `.toolkit_manifest.yml`
#' with the same file at a cso-toolkit release tag (`*.R` from `r/R/`,
#' `*.py` from `python/src/`; the folder entry `cso_toolkit/` stands for
#' every file of `python/src/`, the Python package copy) and prints a short
#' summary. Nothing is written.
#'
#' The tag is read from git history, never from a working tree: from the
#' local clone named by `toolkit_source` (or the `CSO_TOOLKIT_ROOT`
#' environment variable) with `git cat-file`, without fetching or changing
#' that clone; otherwise from a shallow clone of the tag from
#' `https://github.com/<source>.git` into a temporary folder, deleted on
#' exit (git over HTTPS works where proxies block api.github.com).
#'
#' Each file gets a status:
#' \describe{
#'   \item{`unchanged`}{The vendored bytes are the tag's (line endings
#'     aside).}
#'   \item{`changed`}{The tag has a different version and the vendored copy
#'     is what `pulled_version` shipped: [cso_toolkit_pull()] updates it.}
#'   \item{`local_edit`}{The file is listed under `local_edits:`, or it
#'     differs from what `pulled_version` shipped (edited here): the pull
#'     skips it.}
#'   \item{`missing_upstream`}{The tag has no such file: the pull keeps the
#'     vendored copy and warns.}
#'   \item{`missing_local`}{Listed under `vendored:` but not in the folder:
#'     the pull adds it.}
#' }
#' When the `pulled_version` tag cannot be read, a file that differs from
#' the target is reported as `changed` (a local edit cannot be detected).
#'
#' Reading from GitHub needs producer mode (`dw_apis_allowed`); with a
#' local `toolkit_source` the diff runs in reviewer mode too (no network).
#'
#' @param target_version Character or `NULL`. Release tag to compare with
#'   (e.g. `"v0.10.0"`; `"0.10.0"` gets a `v`). `NULL` (default) takes the
#'   latest release: of the local clone, or of GitHub (gh CLI, the API,
#'   then `git ls-remote`).
#' @param toolkit_source Character or `NULL`. A local git clone of
#'   cso-toolkit to read the tag from; `NULL` uses `CSO_TOOLKIT_ROOT`, and
#'   GitHub when that is unset too.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return Invisibly, a data frame with one row per vendored file: `file`,
#'   `status`, `sha256_local`, `sha256_target` (`NA` where the file is
#'   absent). Attributes `source`, `pulled_version`, `target_version` (the
#'   tag) and `target_commit` (its 40-hex commit). `NULL` when there is no
#'   manifest.
#'
#' @section Errors:
#' `[cso_toolkit.cso_toolkit_diff]` in reviewer mode without a local
#' `toolkit_source`; when the manifest has no `source:`; when the tag does
#' not exist or GitHub cannot be reached; for a vendored file that is
#' neither `.R` nor `.py` (outside the `cso_toolkit/` package copy), and for
#' a folder entry other than `cso_toolkit/`.
#'
#' @examples
#' \dontrun{
#' d <- cso_toolkit_diff()                          # latest release
#' d <- cso_toolkit_diff(target_version = "v0.10.0")
#' d[d$status != "unchanged", ]
#' cso_toolkit_diff(toolkit_source = "C:/GitHub/cso-toolkit")  # offline
#' }
#' @seealso [cso_toolkit_sync()], the one call that shows the release
#'   notes, this diff and then pulls; [cso_toolkit_pull()];
#'   [cso_toolkit_check()].
#' @family sync
#' @export
cso_toolkit_diff <- function(target_version = NULL, toolkit_source = NULL,
                             verbose = NULL, debug = NULL) {
	fn <- "cso_toolkit_diff"
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	m <- .cso_load_manifest()
	if (is.null(m)) return(invisible(NULL))
	local <- .cso_local_source(toolkit_source)
	if (is.null(local) && !isTRUE(.try_get("dw_apis_allowed"))) {
		.dw_stop("NETWORK_NOT_ALLOWED", sprintf(
			"[cso_toolkit.%s] Forbidden in reviewer mode without a local clone.\n Why: reading a release from GitHub is a network call, which the reviewer-mode contract forbids.\n Fix: pass `toolkit_source = \"<a local cso-toolkit clone>\"` (read offline), or switch the profile to producer mode (dw_mode: producer in user_config.yml).",
			fn))
	}
	m <- .cso_require_manifest(fn)
	mdir <- dirname(.cso_manifest_path())
	tag <- .cso_target_tag(m, target_version, local, fn)
	.dw_msg(fn, "comparing ", mdir, " with ", m$source, " ", tag, v = v)
	tree <- .cso_upstream_tree(m$source, tag, local, fn, base = m$pulled_version,
	                           base_commit = m$pulled_commit, d = d)
	on.exit(tree$cleanup(), add = TRUE)
	res <- .cso_diff_core(m, mdir, tree, fn)
	df <- .cso_diff_attrs(res$frame, m, tree)
	.cso_diff_report(df, m, tree, mdir, fn, v)
	invisible(df)
}

#' Refresh the vendored copies to a cso-toolkit release
#'
#' Updates the files listed under `vendored:` in `.toolkit_manifest.yml` to
#' their versions at the release tag `target_version`, and re-pins the
#' manifest. [cso_toolkit_sync()] is the usual way in: it picks the latest
#' tag and shows its release notes first.
#'
#' In order:
#' \enumerate{
#'   \item Refuses in reviewer mode, without a manifest, or without a
#'     `source:` key.
#'   \item Refuses when the vendored folder has uncommitted changes (`git
#'     status --porcelain`, when it is inside a git repository): an update
#'     must be one reviewable commit. `dry_run = TRUE` skips this.
#'   \item Refuses a downgrade (a tag older than `pulled_version`) unless
#'     `allow_downgrade = TRUE`. The same tag reports "already at" and
#'     writes nothing; if the manifest's `pulled_commit` differs from the
#'     tag's commit it warns that the tag moved.
#'   \item Compares every file as [cso_toolkit_diff()] does (same sources:
#'     a local clone, or a shallow clone of the tag from GitHub).
#'     `local_edit` files are skipped and listed; `missing_upstream` files
#'     are kept, with a warning; `changed` and `missing_local` files are
#'     written atomically (a temporary file, then a rename).
#'   \item With `confirm = TRUE` it asks, per file, overwrite / skip / show
#'     diff. In a non-interactive session `confirm = TRUE` stops before
#'     writing anything; pass `confirm = FALSE` there.
#'   \item Re-pins the manifest by editing its lines in place (comments and
#'     unknown keys survive): `pulled_version`, `pulled_commit` (added after
#'     `pulled_version` if absent), the date key it already has
#'     (`pulled_date` or `pulled_at`; `pulled_date` if neither), `pulled_by`,
#'     and an existing `files:` block, made to list exactly the vendored
#'     files on disk, each with the sha256 of its bytes: a line is added
#'     for a file the update adds and removed for a file no longer under
#'     `vendored:`. When the block would not match, it stops before
#'     re-pinning. A manifest without the block gets none. `vendored`,
#'     `local_edits` and `target_version` are never touched.
#' }
#'
#' @param target_version Character. Release tag to pull (e.g. `"v0.10.0"`;
#'   `"0.10.0"` gets a `v`).
#' @param confirm Logical. Ask per file (overwrite / skip / show diff).
#'   Default `TRUE`; needs an interactive session.
#' @param dry_run Logical. Report what would change; write nothing. Default
#'   `FALSE`.
#' @param toolkit_source Character or `NULL`. A local git clone of
#'   cso-toolkit to read the tag from (offline); `NULL` uses
#'   `CSO_TOOLKIT_ROOT`, and GitHub when that is unset too.
#' @param allow_downgrade Logical. Allow a tag older than `pulled_version`.
#'   Default `FALSE`.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return Invisibly, the [cso_toolkit_diff()] data frame with an `action`
#'   column: `updated`, `added`, `skipped` (declined at the prompt),
#'   `skipped_local_edit`, `kept` (missing upstream), `none` (unchanged or
#'   already at the tag), or, with `dry_run = TRUE`, `would_update` /
#'   `would_add`.
#'
#' @section Errors:
#' `[cso_toolkit.cso_toolkit_pull]` in reviewer mode; without a manifest
#' or `source:`; with uncommitted changes in the vendored folder; for a
#' downgrade without `allow_downgrade = TRUE`; for a tag that does not
#' exist (Fix: `git -C <clone> fetch --tags`, for a local clone); with
#' `confirm = TRUE` in a non-interactive session; when the manifest's
#' `files:` block cannot be made to list exactly the vendored files.
#'
#' @examples
#' \dontrun{
#' cso_toolkit_pull("v0.10.0", dry_run = TRUE)    # what would change
#' cso_toolkit_pull("v0.10.0")                    # asks per file
#' cso_toolkit_pull("v0.10.0", confirm = FALSE)   # scripts, Rscript
#' }
#' @seealso [cso_toolkit_sync()] (latest tag, release notes, diff, pull);
#'   [cso_toolkit_diff()]; [cso_toolkit_check()].
#' @family sync
#' @export
cso_toolkit_pull <- function(target_version,
                             confirm = TRUE,
                             dry_run = FALSE,
                             toolkit_source = NULL,
                             allow_downgrade = FALSE,
                             verbose = NULL,
                             debug = NULL) {
	if (missing(target_version)) target_version <- NULL
	.cso_pull_impl("cso_toolkit_pull", target_version, confirm, dry_run, toolkit_source,
	               allow_downgrade, verbose, debug, sync = FALSE)
}

#' Update the vendored cso-toolkit in one call
#'
#' The one call to keep a repository's vendored helpers current. It
#' \enumerate{
#'   \item resolves the target: `target_version`, or the latest release
#'     (of the local clone, or of GitHub);
#'   \item stops there, saying so, when `pulled_version` is already at (or
#'     past) it;
#'   \item prints the upstream `NEWS.md` (read from the target tag) for
#'     every version after `pulled_version` up to the target, marking with
#'     `!!` the entries under Breaking or Changed headings, which may need
#'     changes in your code;
#'   \item compares and pulls exactly as [cso_toolkit_pull()] does (the
#'     same guards, prompts, `dry_run` and manifest update), then prints
#'     the next steps.
#' }
#'
#' @inheritParams cso_toolkit_pull
#' @param target_version Character or `NULL`. Release tag to update to;
#'   `NULL` (default) takes the latest release.
#'
#' @return Invisibly, `NULL` when already up to date; otherwise the
#'   [cso_toolkit_pull()] data frame, with attribute `news` (the printed
#'   release-note lines).
#'
#' @section Errors:
#' `[cso_toolkit.cso_toolkit_sync]` in the same cases as
#' [cso_toolkit_pull()] (reviewer mode, no manifest, uncommitted changes,
#' a downgrade, a missing tag, `confirm = TRUE` in a non-interactive
#' session, a `files:` block that cannot be made to match), and when the
#' latest release cannot be found.
#'
#' @examples
#' \dontrun{
#' cso_toolkit_sync(dry_run = TRUE)   # release notes and diff, no writes
#' cso_toolkit_sync()                 # then update, asking per file
#' }
#' @seealso [cso_toolkit_check()] (am I behind?), [cso_toolkit_diff()],
#'   [cso_toolkit_pull()].
#' @family sync
#' @export
cso_toolkit_sync <- function(target_version = NULL,
                             confirm = TRUE,
                             dry_run = FALSE,
                             toolkit_source = NULL,
                             verbose = NULL,
                             debug = NULL) {
	.cso_pull_impl("cso_toolkit_sync", target_version, confirm, dry_run, toolkit_source,
	               allow_downgrade = FALSE, verbose, debug, sync = TRUE)
}

#' Shared body of cso_toolkit_pull(), cso_toolkit_sync() and cso_toolkit_update()
#'
#' `ctx`, from cso_toolkit_update() only: `tree` (the release, already
#' read; not cleaned up here), `m` (the manifest as edited in memory),
#' `skip_dirty` (the caller checked the repository) and `drop` (files the
#' update drops, left out of the frame).
#' @keywords internal
#' @noRd
.cso_pull_impl <- function(fn, target_version, confirm, dry_run, toolkit_source,
                           allow_downgrade, verbose, debug, sync, ctx = NULL) {
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (!isTRUE(.try_get("dw_apis_allowed"))) {
		.dw_stop("WRITE_NOT_ALLOWED", sprintf(
			"[cso_toolkit.%s] Forbidden in reviewer mode.\n Why: an update changes the vendored helpers and re-pins the manifest, a producer's decision (and reading a release from GitHub is a network call, which reviewer mode forbids).\n Fix: switch the profile to producer mode (set dw_mode: producer in user_config.yml) before re-running; to inspect only, use cso_toolkit_diff(toolkit_source = \"<a local clone>\").",
			fn))
	}
	m <- if (!is.null(ctx$m)) ctx$m else .cso_require_manifest(fn)
	mpath <- .cso_manifest_path()
	mdir <- dirname(mpath)
	local <- .cso_local_source(toolkit_source)
	if (!sync && is.null(target_version)) {
		stop(sprintf(
			"[cso_toolkit.%s] `target_version` is required.\n Why: a pull names the release it moves to.\n Fix: pass a tag, e.g. cso_toolkit_pull(\"v0.10.0\"), or run cso_toolkit_sync() to update to the latest release.",
			fn), call. = FALSE)
	}
	tag <- .cso_target_tag(m, target_version, local, fn)
	pinned <- m$pulled_version %||% NA_character_
	same <- !is.na(pinned) && identical(.cso_norm_tag(pinned), tag)
	.dw_dbg(fn, "manifest ", mpath, " | pulled_version=", pinned, " | target=", tag,
	        " | source=", if (is.null(local)) paste0("GitHub ", m$source) else local,
	        " | confirm=", confirm, " | dry_run=", dry_run, d = d)

	if (sync && (same || isFALSE(.cso_version_behind(pinned, tag)) && is.null(target_version))) {
		.dw_msg(fn, sprintf("up to date: vendored %s, %s %s", .cso_tag(pinned),
		                    if (is.null(target_version)) "latest release" else "target", tag), v = v)
		return(invisible(NULL))
	}
	if (isTRUE(.cso_version_behind(tag, pinned)) && !isTRUE(allow_downgrade)) {
		stop(sprintf(
			"[cso_toolkit.%s] %s is older than the vendored %s (pulled_version).\n Why: moving back to an older release is a downgrade, which is refused unless asked for.\n Fix: pass a tag at or after %s, or cso_toolkit_pull(\"%s\", allow_downgrade = TRUE) if you mean to go back.",
			fn, tag, .cso_tag(pinned), .cso_tag(pinned), tag), call. = FALSE)
	}
	if (!isTRUE(dry_run) && !isTRUE(ctx$skip_dirty)) {
		dirty <- .cso_dirty(mdir)
		if (length(dirty) && !all(is.na(dirty))) {
			stop(sprintf(
				"[cso_toolkit.%s] %s has uncommitted changes:\n   %s\n Why: an update must be one reviewable commit, so it starts from a clean folder.\n Fix: commit or stash those changes first, then run it again (or use dry_run = TRUE to look).",
				fn, mdir, paste(utils::head(dirty, 10), collapse = "\n   ")), call. = FALSE)
		}
		if (isTRUE(is.na(dirty))) .dw_dbg(fn, mdir, " is not in a git repository: no uncommitted-change check", d = d)
	}

	if (!is.null(ctx$tree)) {
		tree <- ctx$tree
	} else {
		tree <- .cso_upstream_tree(m$source, tag, local, fn, base = pinned,
		                           base_commit = m$pulled_commit, d = d)
		on.exit(tree$cleanup(), add = TRUE)
	}

	news <- if (sync) .cso_news_show(fn, tree, pinned, tag, v)$lines else character(0)

	res <- .cso_diff_core(m, mdir, tree, fn)
	if (length(ctx$drop)) res$frame <- res$frame[!res$frame$file %in% ctx$drop, , drop = FALSE]
	df <- .cso_diff_attrs(res$frame, m, tree)
	.cso_diff_report(df, m, tree, mdir, fn, v)
	df$action <- ifelse(df$status == "local_edit", "skipped_local_edit",
	             ifelse(df$status == "missing_upstream", "kept", "none"))

	if (same) {
		if (!is.null(m$pulled_commit) && !identical(m$pulled_commit, tree$sha)) {
			.dw_warn("SYNC_TAG_MOVED", fn,
				sprintf("Tag %s now points to %s, but the manifest records pulled_commit %s.",
				        tag, substr(tree$sha, 1, 7), substr(m$pulled_commit, 1, 7)),
				why = "the tag was moved or re-created upstream after this repository vendored it.",
				fix = sprintf("compare with cso_toolkit_diff(target_version = \"%s\") and ask the toolkit maintainers which commit is the release.", tag))
		}
		.dw_msg(fn, "already at ", tag, ": nothing written", v = v)
		return(invisible(df))
	}

	todo <- which(df$status %in% c("changed", "missing_local"))
	if (length(todo) && !isTRUE(dry_run) && isTRUE(confirm) && !.cso_interactive()) {
		stop(sprintf(
			"[cso_toolkit.%s] confirm = TRUE needs an interactive session to ask per file, and this one is not.\n Why: %d file(s) would be overwritten without anyone choosing.\n Fix: run it again with confirm = FALSE (after cso_toolkit_diff() or dry_run = TRUE), or run it in an interactive R session.",
			fn, length(todo)), call. = FALSE)
	}
	for (i in todo) {
		f <- df$file[i]
		add <- df$status[i] == "missing_local"
		if (isTRUE(dry_run)) {
			df$action[i] <- if (add) "would_add" else "would_update"
			next
		}
		lp <- file.path(mdir, f)
		if (isTRUE(confirm)) {
			ok <- .cso_confirm_file(f, df$status[i], if (file.exists(lp)) .cso_bytes(lp) else NULL,
			                        res$target[[f]], .cso_tag(pinned), tag)
			if (!ok) {
				df$action[i] <- "skipped"
				next
			}
		}
		.cso_write_atomic(res$target[[f]], lp)
		df$action[i] <- if (add) "added" else "updated"
	}

	kept <- df$file[df$status == "missing_upstream"]
	if (length(kept)) {
		.dw_warn("SYNC_FILES_REMOVED", fn,
			sprintf("Not in cso-toolkit %s, kept as vendored: %s", tag, paste(kept, collapse = ", ")),
			why = "the release no longer has these files (removed or renamed upstream).",
			fix = sprintf("read NEWS.md for %s; delete them and their `vendored:` entries if nothing uses them.", tag))
	}
	declined <- df$file[df$action == "skipped"]

	if (!isTRUE(dry_run)) {
		hashes <- vapply(df$file, function(f) {
			lp <- file.path(mdir, f)
			if (file.exists(lp)) .cso_sha256(.cso_bytes(lp)) else NA_character_
		}, character(1))
		hashes <- hashes[!is.na(hashes)]
		.cso_manifest_update(mpath, tag, tree$sha, format(Sys.Date(), "%Y-%m-%d"),
		                     .cso_user(), hashes, fn = fn)
	}

	if (isTRUE(v)) {
		lst <- function(a) {
			f <- df$file[df$action %in% a]
			sprintf("%d%s", length(f), if (length(f)) paste0(" (", paste(f, collapse = ", "), ")") else "")
		}
		if (isTRUE(dry_run)) {
			message(sprintf("[cso_toolkit.%s] dry run %s -> %s: would update %s, would add %s; skip %s local edit(s); keep %s missing upstream. Nothing written.",
			                fn, .cso_tag(pinned), tag, lst("would_update"), lst("would_add"),
			                lst("skipped_local_edit"), lst("kept")))
		} else {
			message(sprintf("[cso_toolkit.%s] %s -> %s (%s): updated %s, added %s; skipped %s local edit(s)%s; kept %s missing upstream; manifest re-pinned.",
			                fn, .cso_tag(pinned), tag, substr(tree$sha, 1, 7), lst("updated"), lst("added"),
			                lst("skipped_local_edit"),
			                if (length(declined)) paste0(", declined ", lst("skipped")) else "",
			                lst("kept")))
			if (length(declined)) {
				message(sprintf("[cso_toolkit.%s] declined files now differ from %s: list them under local_edits: in the manifest, or pull again.",
				                fn, tag))
			}
			if (is.null(ctx)) {
				message(sprintf("[cso_toolkit.%s] next: read NEWS, run tools/check.R and the tests, commit %s/ in one commit naming old and new tags (\"Update cso-toolkit %s -> %s\"), or let cso_toolkit_update() do all of it.",
				                fn, basename(mdir), .cso_tag(pinned), tag))
			}
		}
	}
	if (sync) attr(df, "news") <- news
	invisible(df)
}

# ---------------------------------------------------------------------------
# cso_toolkit_update(): the whole update of a consumer, up to the commit
# ---------------------------------------------------------------------------

#' Whether a vendored file is listed under `local_edits:`
#'
#' An entry names the file as it is, by its last part, or as a path ending
#' in it (e.g. `R/vendor/dw_log.R` for `dw_log.R`).
#' @keywords internal
#' @noRd
.cso_in_edits <- function(f, local_edits) {
	e <- as.character(unlist(local_edits))
	any(e == f | sub(".*/", "", e) == f | endsWith(e, paste0("/", f)))
}

#' Run git in a folder: its output (stdout and stderr) and exit status
#' @keywords internal
#' @noRd
.cso_git_run <- function(dir, ...) {
	out <- suppressWarnings(system2("git", c("-C", shQuote(dir), ...), stdout = TRUE, stderr = TRUE))
	list(status = as.integer(attr(out, "status") %||% 0L), out = as.character(out))
}

# One item of the manifest's `vendored:` list: indent, dash, space, file
# (quotes allowed), an optional comment.
.CSO_VENDORED_ITEM <- "^([ \t]*)-([ \t]+)([\"']?)([^\"'# \t][^\"'#]*?)\\3[ \t]*(#.*)?$"

#' Drop and add entries of the manifest's `vendored:` list, line by line
#'
#' The list is the `vendored:` line and the `- file` lines after it
#' (comments and blank lines between them stay). A dropped file's line is
#' removed; an added file gets a line after the last one, in the layout of
#' the first (two spaces, `- `, no quotes when the list is empty). Mirror of
#' Python `_cso_vendored_edit()`: the same bytes.
#' @param lines Character, the manifest's lines.
#' @return Character, the edited lines.
#' @keywords internal
#' @noRd
.cso_vendored_edit <- function(lines, drop, add, fn) {
	k <- grep("^vendored:[ \t]*(#.*)?$", lines)
	if (length(k) != 1L) {
		stop(sprintf(
			"[cso_toolkit.%s] The manifest's `vendored:` list cannot be edited line by line.\n Why: the update adds and drops files in place, so it needs one `vendored:` line followed by one `  - file` line per file (a block list, not `vendored: [a.R, b.R]`).\n Fix: write `vendored:` as a block list, commit, and run the update again.",
			fn), call. = FALSE)
	}
	items <- integer(0)
	j <- k + 1L
	while (j <= length(lines)) {
		if (grepl(.CSO_VENDORED_ITEM, lines[j], perl = TRUE)) {
			items <- c(items, j)
		} else if (!grepl("^[ \t]*(#.*)?$", lines[j])) {
			break
		}
		j <- j + 1L
	}
	parts <- regmatches(lines[items], regexec(.CSO_VENDORED_ITEM, lines[items], perl = TRUE))
	vals <- vapply(parts, function(p) p[5], character(1))
	gone <- items[vals %in% drop]
	if (length(add)) {
		p <- if (length(parts)) parts[[1]] else c("", "  ", " ", "")
		new <- paste0(p[2], "-", p[3], p[4], add, p[4])
		lines <- append(lines, new, after = if (length(items)) max(items) else k)
	}
	if (length(gone)) lines <- lines[-gone]
	lines
}

#' The manifest's bytes with its `vendored:` list edited, checked to read back right
#'
#' Writes nothing: the caller writes the bytes once the branch is made.
#' @keywords internal
#' @noRd
.cso_manifest_vendored <- function(path, old, drop, add, fn) {
	s <- rawToChar(.cso_bytes(path))
	eol <- if (grepl("\r\n", s, fixed = TRUE)) "\r\n" else "\n"
	ends <- grepl("\n$", s)
	lines <- .cso_vendored_edit(strsplit(s, "\r?\n")[[1]], drop, add, fn)
	out <- paste0(paste(lines, collapse = eol), if (ends) eol else "")
	got <- as.character(unlist(yaml::yaml.load(out)$vendored))
	want <- c(old[!old %in% drop], add)
	if (!identical(got, want)) {
		stop(sprintf(
			"[cso_toolkit.%s] The manifest's `vendored:` list would not read back as expected after the edit.\n   expected: %s\n   read: %s\n Why: a line of the list could not be read as `  - file`.\n Fix: nothing is written; write `vendored:` as one `  - file` line per file and run the update again.",
			fn, paste(want, collapse = ", "), paste(got, collapse = ", ")), call. = FALSE)
	}
	charToRaw(out)
}

#' Print the release notes between two tags (NEWS.md at the target)
#' @return List: `lines` and `flagged` (both empty when the tag has no
#'   NEWS.md).
#' @keywords internal
#' @noRd
.cso_news_show <- function(fn, tree, pinned, tag, v) {
	nb <- .cso_git_blob(tree$dir, tree$sha, "NEWS.md")
	if (is.null(nb)) {
		.dw_msg(fn, "no NEWS.md at ", tag, v = v)
		return(list(lines = character(0), flagged = character(0)))
	}
	nw <- .cso_news_between(rawToChar(nb), pinned, tag)
	if (isTRUE(v)) {
		head <- sprintf("[cso_toolkit.%s] release notes %s -> %s (NEWS.md at %s; !! = Breaking or Changed: read before updating)",
		                fn, .cso_tag(pinned), tag, tag)
		tail <- if (length(nw$flagged)) c("flagged:", paste0("   ", nw$flagged)) else "flagged: none"
		message(paste(c(head, "", nw$lines, tail), collapse = "\n"))
	}
	nw
}

#' Files the release has and `pulled_version` did not, beside the vendored ones
#'
#' Flat `*.R` files of `r/R/` when the consumer vendors flat `*.R` files,
#' and flat `*.py` files of `python/src/` when it vendors flat `*.py` files
#' (the `cso_toolkit/` package copy takes its new files by itself). `NULL`
#' when the `pulled_version` tag cannot be read.
#' @keywords internal
#' @noRd
.cso_new_upstream <- function(tree, files) {
	if (is.null(tree$base_sha)) return(NULL)
	flat <- files[!grepl("/", files, fixed = TRUE)]
	out <- character(0)
	for (dd in c(if (any(grepl("\\.[Rr]$", flat))) "r/R", if (any(grepl("\\.py$", flat))) "python/src")) {
		ls <- function(sha) basename(.cso_git_out(tree$dir, "-c", "core.quotepath=off", "ls-tree",
		                                         "--name-only", sha, paste0(dd, "/")) %||% character(0))
		new <- setdiff(ls(tree$sha), ls(tree$base_sha))
		out <- c(out, new[grepl(if (dd == "r/R") "\\.[Rr]$" else "\\.py$", new)])
	}
	sort(setdiff(out, files), method = "radix")
}

#' Run the consumer's tests from the repository root; the exit status
#' @keywords internal
#' @noRd
.cso_run_tests <- function(root, cmd) {
	old <- setwd(root)
	on.exit(setwd(old))
	prog <- if (grepl(" ", cmd[1], fixed = TRUE)) shQuote(cmd[1]) else cmd[1]
	st <- tryCatch(suppressWarnings(system2(prog, shQuote(cmd[-1]), stdout = "", stderr = "")),
	               error = function(e) 127L)
	as.integer(st)
}

#' The commit message and pull-request body of an update
#' @keywords internal
#' @noRd
# ---------------------------------------------------------------------------
# Calls to removed names (#363). Before anything is vendored, an update or a
# check lists the consumer's calls to the names the target release removes:
# file, line, old name and new name. A name the consumer defines itself is
# its own: it is listed apart, and its calls are not flagged. The names come
# from the target release's conformance/removed_names.json. The scan reads R
# and Python code (.R, .py, and the r and python chunks of .Rmd and .qmd);
# Stata never had the removed names. The list is a report: renaming the
# calls stays a human edit.
# Mirror: python/src/cso_toolkit_sync.py (_cso_removed_*).
# ---------------------------------------------------------------------------

.CSO_REMOVED_LIST <- "conformance/removed_names.json"

# Strings and comments, matched left to right, so that a # inside a string
# is not a comment and a quote inside a comment is not a string. R keeps
# backticked names as they are; Python's triple-quoted strings come first.
# Python's _CSO_TOKENS holds the same patterns.
.CSO_TOKENS <- c(
	r = paste0("`[^`\\n]*`",
	           "|\"[^\"\\\\]*(?:\\\\[\\s\\S][^\"\\\\]*)*\"",
	           "|'[^'\\\\]*(?:\\\\[\\s\\S][^'\\\\]*)*'",
	           "|#[^\\n]*"),
	python = paste0("'''[^'\\\\]*(?:(?:\\\\[\\s\\S]|'(?!''))[^'\\\\]*)*'''",
	                "|\"\"\"[^\"\\\\]*(?:(?:\\\\[\\s\\S]|\"(?!\"\"))[^\"\\\\]*)*\"\"\"",
	                "|'[^'\\\\\\n]*(?:\\\\[\\s\\S][^'\\\\\\n]*)*'",
	                "|\"[^\"\\\\\\n]*(?:\\\\[\\s\\S][^\"\\\\\\n]*)*\"",
	                "|#[^\\n]*"))

#' A release's list of removed names (conformance/removed_names.json)
#'
#' @return The rows (`name`, `replacement`, `removed_in`, `languages`), or
#'   `NULL` when the release has no list (releases before v0.20.0) or it
#'   cannot be read.
#' @keywords internal
#' @noRd
.cso_removed_list <- function(dir, sha) {
	b <- .cso_git_blob(dir, sha, .CSO_REMOVED_LIST)
	if (is.null(b)) return(NULL)
	rows <- tryCatch(jsonlite::fromJSON(rawToChar(b), simplifyVector = FALSE)$removed,
	                 error = function(e) NULL)
	if (!is.list(rows)) return(NULL)
	Filter(function(r) is.list(r) && is.character(r$name) && is.character(r$replacement) &&
	       is.character(r$removed_in), rows)
}

#' A release's list of removed names, read over the network
#'
#' A shallow clone without file contents, then the one file. `FALSE` when
#' the tag cannot be read; otherwise as `.cso_removed_list()`.
#' @keywords internal
#' @noRd
.cso_removed_list_remote <- function(source_repo, tag) {
	if (!nzchar(Sys.which("git")) ||
	    !grepl("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", source_repo %||% "")) return(FALSE)
	dir <- tempfile("cso_removed_")
	on.exit(unlink(dir, recursive = TRUE, force = TRUE))
	out <- .cso_git_net(c("clone", "--quiet", "--depth", "1", "--filter=blob:none", "--no-checkout",
	                      "--branch", tag, .cso_remote_url(source_repo), shQuote(dir)), 120)
	if (!identical(as.integer(attr(out, "status")), 0L)) return(FALSE)
	sha <- .cso_git_out(dir, "rev-parse", "HEAD")
	if (!length(sha)) return(FALSE)
	# Reading the file fetches its contents: no credential prompt.
	old <- Sys.getenv("GIT_TERMINAL_PROMPT", unset = NA)
	Sys.setenv(GIT_TERMINAL_PROMPT = "0")
	on.exit(if (is.na(old)) Sys.unsetenv("GIT_TERMINAL_PROMPT") else Sys.setenv(GIT_TERMINAL_PROMPT = old),
	        add = TRUE)
	.cso_removed_list(dir, sha[1])
}

#' Where a scan reads: the repository's root, and the vendored copy left out
#'
#' The root is the git work tree that holds the manifest, or else the
#' working folder. The vendored folder is left out; when the manifest is at
#' the root, the files under `vendored:` are.
#' @keywords internal
#' @noRd
.cso_scan_root <- function(mdir, m) {
	top <- .cso_git_out(mdir, "rev-parse", "--show-toplevel")
	if (length(top)) {
		root <- normalizePath(top[1], winslash = "/")
		rel <- sub("/$", "", (.cso_git_out(mdir, "rev-parse", "--show-prefix") %||% "")[1] %||% "")
		if (is.na(rel) || !nzchar(rel)) rel <- "."
	} else {
		root <- normalizePath(getwd(), winslash = "/")
		md <- normalizePath(mdir, winslash = "/")
		rel <- if (identical(md, root)) "." else if (startsWith(md, paste0(root, "/")))
			substring(md, nchar(root) + 2L) else NA_character_
	}
	exclude <- if (is.na(rel)) character(0) else if (identical(rel, ".")) as.character(unlist(m$vendored)) else {
		# One folder per language: the other languages' copies are vendored too.
		c(rel, if (length(sib <- .cso_sibling_dirs(mdir)))
			sub("^\\./", "", file.path(dirname(rel), basename(sib))))
	}
	list(root = root, exclude = exclude)
}

#' The files a scan reads, relative to `root` and sorted
#'
#' In a git work tree, the tracked files and the untracked ones git does not
#' ignore; elsewhere, every file not hidden. Less `exclude` (folders or
#' files, relative to `root`).
#' @keywords internal
#' @noRd
.cso_scan_files <- function(root, exclude = character(0)) {
	files <- if (nzchar(Sys.which("git")) && !is.null(.cso_git_out(root, "rev-parse", "--show-toplevel"))) {
		out <- .cso_git_out(root, "-c", "core.quotepath=off", "ls-files", "--cached", "--others",
		                    "--exclude-standard") %||% character(0)
		unique(out[!startsWith(out, "\"")])   # a name git had to quote is skipped
	} else {
		list.files(root, recursive = TRUE, all.files = FALSE)
	}
	files <- gsub("\\", "/", files, fixed = TRUE)
	ex <- sub("/+$", "", gsub("\\", "/", exclude, fixed = TRUE))
	ex <- ex[nzchar(ex) & ex != "."]
	if (length(ex)) {
		files <- files[!vapply(files, function(f) any(f == ex | startsWith(f, paste0(ex, "/"))),
		                       logical(1), USE.NAMES = FALSE)]
	}
	sort(files, method = "radix")
}

#' What a file holds: "r", "python", "chunks" (.Rmd, .qmd) or NA
#' @keywords internal
#' @noRd
.cso_scan_kind <- function(f) {
	ext <- tolower(regmatches(f, regexpr("\\.[^./]+$", f)))
	if (!length(ext)) return(NA_character_)
	switch(ext, ".r" = "r", ".py" = "python", ".rmd" = "chunks", ".qmd" = "chunks", NA_character_)
}

#' The r and python chunks of a .Rmd or .qmd, each as the file's lines with
#' every other line blank, so that line numbers stay the file's
#' @keywords internal
#' @noRd
.cso_chunk_lines <- function(lines) {
	out <- list(r = rep("", length(lines)), python = rep("", length(lines)))
	cur <- NA_character_
	for (i in seq_along(lines)) {
		l <- lines[i]
		if (is.na(cur)) {
			mm <- regmatches(l, regexec("^[ \t]*```+[ \t]*\\{[ \t]*([A-Za-z]+)", l))[[1]]
			if (length(mm)) cur <- switch(tolower(mm[2]), r = "r", python = "python", "other")
		} else if (grepl("^[ \t]*```+[ \t\r]*$", l)) {
			cur <- NA_character_
		} else if (cur != "other") {
			out[[cur]][i] <- l
		}
	}
	out
}

#' Code without its comments, as lines: `code` with the strings emptied,
#' `keep` with them as they are
#' @keywords internal
#' @noRd
.cso_strip_code <- function(text, lang) {
	m <- gregexpr(.CSO_TOKENS[[lang]], text, perl = TRUE)
	tok <- regmatches(text, m)[[1]]
	code <- keep <- text
	if (length(tok)) {
		nl <- strrep("\n", nchar(tok) - nchar(gsub("\n", "", tok, fixed = TRUE)))
		comment <- startsWith(tok, "#")
		tick <- startsWith(tok, "`")
		regmatches(code, m) <- list(ifelse(comment, "", ifelse(tick, tok, paste0("\"", nl, "\""))))
		regmatches(keep, m) <- list(ifelse(comment, "", tok))
	}
	list(code = strsplit(code, "\n", fixed = TRUE)[[1]], keep = strsplit(keep, "\n", fixed = TRUE)[[1]])
}

#' The lines that call, and that define, each name
#' @param names Named character: old name -> new name.
#' @keywords internal
#' @noRd
.cso_scan_text <- function(code, keep, names, lang) {
	calls <- list(line = integer(0), old = character(0))
	defs <- list(line = integer(0), name = character(0))
	pre <- if (lang == "r") "(?<![A-Za-z0-9._$@])" else "(?<![A-Za-z0-9_])"
	for (old in names(names)) {
		e <- gsub(".", "\\.", old, fixed = TRUE)
		g <- gregexpr(paste0(pre, e, "\\s*\\("), code, perl = TRUE)
		for (i in which(vapply(g, function(x) x[1] > 0, logical(1)))) {
			ok <- lang == "r" || any(!vapply(as.integer(g[[i]]), function(s)
				grepl("(?:^|[^A-Za-z0-9_])(?:def|class)\\s+$", substr(code[i], 1, s - 1), perl = TRUE), logical(1)))
			if (ok) { calls$line <- c(calls$line, i); calls$old <- c(calls$old, old) }
		}
		d <- if (lang == "r") {
			grepl(paste0(pre, e, "\\s*(?:<<-|<-|=)\\s*(?:function\\b|\\\\\\()"), code, perl = TRUE) |
				grepl(paste0("^\\s*", e, "\\s*(?:<<-|<-)"), code, perl = TRUE) |
				grepl(paste0("\\bassign\\s*\\(\\s*[\"']", e, "[\"']"), keep, perl = TRUE)
		} else {
			grepl(paste0("^\\s*(?:(?:async\\s+)?def\\s+", e, "\\s*\\(|class\\s+", e, "\\b|", e,
			             "\\s*(?::[^=]*)?=(?!=))"), code, perl = TRUE)
		}
		if (any(d)) { defs$line <- c(defs$line, which(d)); defs$name <- c(defs$name, rep(old, sum(d))) }
	}
	list(calls = calls, defs = defs)
}

#' The consumer's calls to the names removed after `from`, up to `to`
#'
#' @param rows The removal list (`.cso_removed_list()`).
#' @param from,to Versions: the names with `removed_in` after `from` (any,
#'   when `from` is not a version) and at most `to` are looked for.
#' @return A list: `calls`, a data frame of `file`, `line`, `language`,
#'   `old` and `new`, one row per line and name, in file and line order;
#'   `own`, a data frame of `name`, `language`, `file` and `line`: each name
#'   the consumer defines itself, with its first definition. Calls to such a
#'   name are left out of `calls`.
#' @keywords internal
#' @noRd
.cso_removed_calls <- function(root, rows, from, to, exclude = character(0)) {
	in_range <- function(ri) {
		b <- .cso_version_behind(from, ri)
		identical(.cso_version_behind(to, ri), FALSE) && (is.na(b) || isTRUE(b))
	}
	tab <- list(r = character(0), python = character(0))
	for (r in rows) {
		if (!in_range(r$removed_in)) next
		for (lg in intersect(as.character(unlist(r$languages)), names(tab))) tab[[lg]][r$name] <- r$replacement
	}
	calls <- data.frame(file = character(0), line = integer(0), language = character(0),
	                    old = character(0), new = character(0), stringsAsFactors = FALSE)
	defs <- data.frame(name = character(0), language = character(0), file = character(0),
	                   line = integer(0), stringsAsFactors = FALSE)
	if (length(tab$r) || length(tab$python)) {
		for (f in .cso_scan_files(root, exclude)) {
			kind <- .cso_scan_kind(f)
			p <- file.path(root, f)
			if (is.na(kind) || !file.exists(p) || dir.exists(p)) next
			b <- .cso_bytes(p)
			if (any(b == as.raw(0L))) next
			text <- iconv(rawToChar(b), "UTF-8", "UTF-8", sub = "?")
			texts <- if (kind == "chunks") {
				lapply(.cso_chunk_lines(strsplit(text, "\n", fixed = TRUE)[[1]]), paste, collapse = "\n")
			} else stats::setNames(list(text), kind)
			for (lg in names(texts)) {
				if (!length(tab[[lg]]) || !nzchar(texts[[lg]])) next
				s <- .cso_strip_code(texts[[lg]], lg)
				h <- .cso_scan_text(s$code, s$keep, tab[[lg]], lg)
				if (length(h$calls$line)) {
					calls <- rbind(calls, data.frame(file = f, line = h$calls$line, language = lg,
					                                 old = h$calls$old, new = unname(tab[[lg]][h$calls$old]),
					                                 stringsAsFactors = FALSE))
				}
				if (length(h$defs$line)) {
					defs <- rbind(defs, data.frame(name = h$defs$name, language = lg, file = f,
					                               line = h$defs$line, stringsAsFactors = FALSE))
				}
			}
		}
	}
	defs <- defs[order(defs$file, defs$line, defs$name, method = "radix"), , drop = FALSE]
	own <- defs[!duplicated(paste(defs$language, defs$name)), , drop = FALSE]
	own <- own[order(own$name, own$language, method = "radix"), , drop = FALSE]
	calls <- calls[!paste(calls$language, calls$old) %in% paste(own$language, own$name), , drop = FALSE]
	calls <- calls[order(calls$file, calls$line, calls$old, method = "radix"), , drop = FALSE]
	rownames(calls) <- NULL
	rownames(own) <- NULL
	calls$line <- as.integer(calls$line)
	own$line <- as.integer(own$line)
	list(calls = calls, own = own)
}

#' The scan an update or a check runs: `NULL` when the release has no list
#' @keywords internal
#' @noRd
.cso_removed_scan <- function(mdir, m, dir, sha, from, to) {
	rows <- .cso_removed_list(dir, sha)
	if (is.null(rows)) return(NULL)
	sr <- .cso_scan_root(mdir, m)
	.cso_removed_calls(sr$root, rows, from, to, sr$exclude)
}

#' The calls as console lines: at most `max`, then how many more
#' @keywords internal
#' @noRd
.cso_removed_lines <- function(rc, indent, max = 20L) {
	n <- nrow(rc$calls)
	k <- min(n, max)
	c(if (k) sprintf("%s%s:%d  %s() -> %s()", indent, rc$calls$file[seq_len(k)], rc$calls$line[seq_len(k)],
	                 rc$calls$old[seq_len(k)], rc$calls$new[seq_len(k)]),
	  if (n > k) sprintf("%s... and %d more (the result's removed_calls lists them all)", indent, n - k),
	  if (nrow(rc$own)) paste0(indent, "defined in this repository, not flagged: ",
	                          paste(unique(rc$own$name), collapse = ", ")))
}

#' The scan in the pull-request body of an update (the same bytes as
#' Python's `_cso_removed_body()`); nothing when the release has no list
#' @keywords internal
#' @noRd
.cso_removed_body <- function(rc, tag) {
	if (is.null(rc)) return(character(0))
	n <- nrow(rc$calls)
	out <- if (n) c(sprintf("Calls to names %s removes (rename each; the update does not):", tag),
	                sprintf("- `%s:%d`: `%s()` -> `%s()`", rc$calls$file, rc$calls$line, rc$calls$old, rc$calls$new)) else
		sprintf("Calls to names %s removes: none.", tag)
	if (nrow(rc$own)) {
		out <- c(out, paste0("Names this repository defines itself, not flagged: ",
		                     paste(sprintf("`%s` (`%s:%d`)", rc$own$name, rc$own$file, rc$own$line), collapse = ", "),
		                     "."))
	}
	c("", out)
}

.cso_update_text <- function(from, tag, sha, source, l, verified, tests, flagged, removed = NULL) {
	j <- function(x) if (length(x)) paste(x, collapse = ", ") else "none"
	rows <- c(
		paste0("Updated: ", j(l$updated)),
		paste0("Added: ", j(l$added)),
		paste0("Dropped: ", j(l$dropped)),
		paste0("Skipped, local edits: ", j(l$skipped)),
		paste0("Kept, not in ", tag, " (edited here, or not from ", from, "): ", j(l$kept)),
		paste0("New in ", tag, ", not taken: ",
		       if (is.null(l$not_taken)) "cannot tell (the pulled_version tag is not readable)" else j(l$not_taken)),
		paste0("Verified: ", verified),
		paste0("Tests: ", tests))
	title <- sprintf("Update cso-toolkit %s -> %s", from, tag)
	msg <- c(title, "", sprintf("Release: %s %s (%s)", source, tag, substr(sha, 1, 7)), rows)
	body <- c(sprintf("Updates the vendored cso-toolkit from %s to %s (%s, commit `%s`), made with `cso_toolkit_update()`.",
	                  from, tag, source, substr(sha, 1, 7)),
	          "", paste0("- ", rows), "",
	          if (length(flagged)) c("Release notes flagged Breaking or Changed (read them before merging):",
	                                 paste0("- ", flagged)) else "Release notes flagged Breaking or Changed: none.",
	          .cso_removed_body(removed, tag))
	list(title = title, message = paste0(paste(msg, collapse = "\n"), "\n"),
	     body = paste0(paste(body, collapse = "\n"), "\n"))
}

#' Update a consumer's vendored cso-toolkit, up to the commit
#'
#' The whole update of a repository that vendors cso-toolkit, in one call
#' started by hand: after reading the release notes and deciding to update,
#' a producer runs it once. It never pushes. In order, it
#' \enumerate{
#'   \item refuses in reviewer mode, without a manifest or `source:`, for a
#'     downgrade, outside a git repository, on a detached `HEAD`, when the
#'     branch exists, with uncommitted changes (tracked files anywhere in
#'     the repository, or anything in the vendored folder), when an `add`
#'     file is already vendored, not in the release or already in the
#'     vendored folder, when the manifest could not be rewritten for the
#'     update (a `README.md` whose folder cannot be told, a `files:` block
#'     line that cannot be read), and when the test
#'     command cannot be found; and stops, saying so, when `pulled_version`
#'     is already the target;
#'   \item prints the release notes since `pulled_version`, as
#'     [cso_toolkit_sync()] does, and the plan, with the calls to the names
#'     the release removes (below);
#'   \item makes the branch (`chore/vendor-cso-toolkit-<tag>` unless
#'     `branch` is given) from the current one;
#'   \item handles the files the release drops: a file that
#'     `pulled_version` shipped and that is unchanged since is deleted and
#'     its `vendored:` line removed. A file listed under `local_edits:`,
#'     edited here, or not shipped by `pulled_version` (or when that tag
#'     cannot be read) is kept and listed;
#'   \item adds the files named in `add` to `vendored:`. A file new in the
#'     release is taken only when named there (a rename is a drop plus an
#'     add); the others are listed as not taken;
#'   \item pulls the release as [cso_toolkit_pull()] does with
#'     `confirm = FALSE`: local edits are skipped and listed, and the
#'     manifest is re-pinned (its `files:` block lists exactly the vendored
#'     files);
#'   \item verifies every vendored file against the tag (byte for byte,
#'     line endings aside; local edits excepted) and the `files:` block
#'     against the files on disk;
#'   \item stages the vendored folder and runs the tests: `test_command`,
#'     or `sh tools/check` when the repository has `tools/check`; none
#'     otherwise (reported, not refused). A failure stops before the commit;
#'   \item commits the staged update, `Update cso-toolkit <from> -> <to>`,
#'     with the files changed, added and dropped and the checks in the
#'     message;
#'   \item prints, without running them, the `git push` and `gh pr create`
#'     commands (after `sh tools/check --record` when the repository keeps
#'     check records in `.checks/`), and writes the pull-request body to
#'     `CSO_TOOLKIT_UPDATE_PR.md` in the repository's git folder.
#' }
#'
#' When a step after the branch fails, nothing is committed: the branch
#' and the changes stay for inspection, and the error says how to go back.
#'
#' **Calls to removed names.** When the release lists the names it removes
#' (`conformance/removed_names.json`, from v0.20.0), the update reads the
#' repository's R and Python code before anything is vendored: `.R` and
#' `.py` files and the r and python chunks of `.Rmd` and `.qmd` files that
#' git tracks or does not ignore, the vendored folder left out. It lists
#' each call to a name removed after `pulled_version`: file, line, old
#' name and new name. Comments and strings are not read as code. A name
#' the repository defines itself is listed as its own, and its calls are
#' not flagged. The list is in the plan, in the result (`removed_calls`)
#' and in the pull-request body; renaming the calls stays a human edit.
#'
#' @param target_version Character. Release tag to update to (e.g.
#'   `"v0.16.0"`; `"0.16.0"` gets a `v`). Required.
#' @param add Character or `NULL`. Files to start vendoring, by their
#'   vendored names (e.g. `"dw_new.R"`); each must be in the release and not
#'   vendored yet.
#' @param branch Character or `NULL`. Branch to make; `NULL` (default)
#'   names it `chore/vendor-cso-toolkit-<tag>`.
#' @param test_command Character, `FALSE` or `NULL`. The program and its
#'   arguments to run the consumer's tests from the repository root, e.g.
#'   `c("sh", "tools/check")`; `FALSE` runs none; `NULL` (default) runs
#'   `sh tools/check` when the repository has `tools/check`.
#' @param dry_run Logical. Print the release notes, the plan and the
#'   per-file diff, and what would stop a real run; write nothing, make no
#'   branch. Default `FALSE`.
#' @inheritParams cso_toolkit_pull
#'
#' @return Invisibly, `NULL` when already at the target; otherwise a list:
#'   `from`, `to`, `branch`, `base`, `commit` (`NA` in a dry run), `files`
#'   (the [cso_toolkit_pull()] data frame), `updated`, `added`, `dropped`,
#'   `skipped`, `kept`, `not_taken` (`NULL` when it cannot tell),
#'   `verified`, `tests`, `message`, `pr_body`, `pr_body_file`, `commands`,
#'   `news`, `removed_calls` (`NULL` when the release lists no removed
#'   names; otherwise a list: `calls`, a data frame of `file`, `line`,
#'   `language`, `old` and `new`, and `own`, the names the repository
#'   defines itself, with `name`, `language`, `file` and `line`), and
#'   with `dry_run = TRUE` `problems` (what would stop a real
#'   run).
#'
#' @section Errors:
#' `[cso_toolkit.cso_toolkit_update]` in each refusal above; when the
#' verification or the tests fail (nothing committed); when git cannot make
#' the branch or the commit (a hook refused it, for example).
#'
#' @examples
#' \dontrun{
#' cso_toolkit_update("v0.16.0", dry_run = TRUE)            # the plan, no writes
#' cso_toolkit_update("v0.16.0")                            # branch, update, commit
#' cso_toolkit_update("v0.16.0", add = "dw_new.R")          # also start vendoring a new file
#' cso_toolkit_update("v0.16.0", test_command = c("Rscript", "tests/run.R"))
#' }
#' @seealso [cso_toolkit_sync()] (updates the files only, without branch,
#'   tests or commit); [cso_toolkit_diff()]; [cso_toolkit_check()].
#' @family sync
#' @export
cso_toolkit_update <- function(target_version,
                               add = NULL,
                               branch = NULL,
                               test_command = NULL,
                               dry_run = FALSE,
                               toolkit_source = NULL,
                               verbose = NULL,
                               debug = NULL) {
	fn <- "cso_toolkit_update"
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (!isTRUE(.try_get("dw_apis_allowed"))) {
		.dw_stop("WRITE_NOT_ALLOWED", sprintf(
			"[cso_toolkit.%s] Forbidden in reviewer mode.\n Why: an update changes the vendored helpers, makes a branch and commits, a producer's decision.\n Fix: switch the profile to producer mode (set dw_mode: producer in user_config.yml) before re-running; to inspect only, use cso_toolkit_diff(toolkit_source = \"<a local clone>\").",
			fn))
	}
	if (missing(target_version) || is.null(target_version)) {
		stop(sprintf(
			"[cso_toolkit.%s] `target_version` is required.\n Why: an update names the release it moves to, chosen after reading its notes.\n Fix: pass a tag, e.g. cso_toolkit_update(\"v0.16.0\"); cso_toolkit_check(quiet = FALSE) shows the latest.",
			fn), call. = FALSE)
	}
	if (!is.null(add) && !(is.character(add) && !anyNA(add) && all(nzchar(add)) &&
	                       !any(endsWith(add, "/")))) {
		stop(sprintf(
			"[cso_toolkit.%s] `add` must name files, e.g. add = c(\"dw_new.R\").\n Fix: pass the vendored names of the files to start vendoring (no folders, no NA).",
			fn), call. = FALSE)
	}
	add <- unique(as.character(add))
	tc <- test_command
	if (!(is.null(tc) || isFALSE(tc) ||
	      (is.character(tc) && length(tc) >= 1L && !anyNA(tc) && all(nzchar(tc))))) {
		stop(sprintf(
			"[cso_toolkit.%s] `test_command` must be a program and its arguments, FALSE or NULL.\n Fix: e.g. test_command = c(\"sh\", \"tools/check\"); FALSE runs no tests; NULL runs tools/check when the repository has it.",
			fn), call. = FALSE)
	}
	m <- .cso_require_manifest(fn)
	mpath <- .cso_manifest_path()
	mdir <- dirname(mpath)
	local <- .cso_local_source(toolkit_source)
	tag <- .cso_target_tag(m, target_version, local, fn)
	pinned <- m$pulled_version %||% NA_character_
	# pulled_version that is not a version (e.g. inrepo) is shown as it is.
	from <- if (is.na(pinned)) "v?" else if (grepl("^v?[0-9]", pinned)) .cso_tag(pinned) else as.character(pinned)
	if (!is.na(pinned) && identical(.cso_norm_tag(pinned), tag)) {
		.dw_msg(fn, "already at ", tag, ": nothing to update", v = v)
		return(invisible(NULL))
	}
	if (isTRUE(.cso_version_behind(tag, pinned))) {
		stop(sprintf(
			"[cso_toolkit.%s] %s is older than the vendored %s (pulled_version).\n Why: the update command only moves forward.\n Fix: pass a tag after %s; to go back, use cso_toolkit_pull(\"%s\", allow_downgrade = TRUE) and commit by hand.",
			fn, tag, from, from, tag), call. = FALSE)
	}

	# --- the repository: root, branch, cleanliness, tests ---------------------
	if (!nzchar(Sys.which("git"))) {
		stop(sprintf("[cso_toolkit.%s] The update makes a branch and a commit, but git is not on the PATH.\n Fix: install git, or use cso_toolkit_sync() and commit by hand.", fn),
		     call. = FALSE)
	}
	root <- .cso_git_out(mdir, "rev-parse", "--show-toplevel")
	if (is.null(root) || !length(root)) {
		stop(sprintf(
			"[cso_toolkit.%s] %s is not in a git repository.\n Why: the update ends in a commit on a new branch.\n Fix: run it in the consumer's clone, or use cso_toolkit_sync() where there is no git.",
			fn, mdir), call. = FALSE)
	}
	root <- normalizePath(root[1], winslash = "/")
	rel <- sub("/$", "", (.cso_git_out(mdir, "rev-parse", "--show-prefix") %||% "")[1] %||% "")
	if (is.na(rel) || !nzchar(rel)) rel <- "."
	br <- branch %||% paste0("chore/vendor-cso-toolkit-", tag)
	if (!(is.character(br) && length(br) == 1L && !is.na(br) &&
	      identical(.cso_git_run(root, "check-ref-format", "--branch", shQuote(br))$status, 0L))) {
		stop(sprintf("[cso_toolkit.%s] `branch` must be one valid branch name.\n Fix: pass e.g. branch = \"chore/vendor-cso-toolkit-%s\", or leave it NULL.", fn, tag),
		     call. = FALSE)
	}
	problems <- character(0)
	refuse <- function(text) {
		if (isTRUE(dry_run)) problems <<- c(problems, sub("^\\[[^]]*\\] ", "", strsplit(text, "\n", fixed = TRUE)[[1]][1]))
		else stop(text, call. = FALSE)
	}
	base <- .cso_git_out(root, "symbolic-ref", "--quiet", "--short", "HEAD")
	base <- if (length(base)) base[1] else NA_character_
	if (is.na(base)) {
		refuse(sprintf(
			"[cso_toolkit.%s] HEAD is detached in %s.\n Why: the update branches from the branch its pull request will go into.\n Fix: switch to that branch (e.g. git switch main) and run it again.",
			fn, root))
	}
	if (!is.null(.cso_git_out(root, "rev-parse", "--verify", "--quiet", paste0("refs/heads/", br)))) {
		refuse(sprintf(
			"[cso_toolkit.%s] Branch %s already exists.\n Why: the update makes its own branch, so an earlier attempt is never mixed in.\n Fix: delete or rename that branch if it is an abandoned attempt (git branch -D %s), or pass another `branch`.",
			fn, br, br))
	}
	dirty <- unique(c(.cso_git_out(root, "status", "--porcelain", "--untracked-files=no") %||% character(0),
	                  .cso_git_out(mdir, "status", "--porcelain", "--untracked-files=all", "--", ".") %||% character(0)))
	if (length(dirty)) {
		refuse(sprintf(
			"[cso_toolkit.%s] %s has uncommitted changes:\n   %s\n Why: the update is one reviewable commit on a new branch, and the tests run on the working tree, so it starts from a clean one (tracked files, and everything in %s/).\n Fix: commit or stash those changes, then run it again (dry_run = TRUE to look first).",
			fn, root, paste(utils::head(dirty, 10), collapse = "\n   "), rel))
	}
	tests <- if (isFALSE(tc)) {
		list(cmd = NULL, text = "turned off")
	} else if (is.null(tc)) {
		if (file.exists(file.path(root, "tools", "check"))) list(cmd = c("sh", "tools/check")) else
			list(cmd = NULL, text = "none found (no tools/check in the repository)")
	} else {
		list(cmd = tc)
	}
	if (!is.null(tests$cmd) && !nzchar(Sys.which(tests$cmd[1])) &&
	    !file.exists(file.path(root, tests$cmd[1]))) {
		refuse(sprintf(
			"[cso_toolkit.%s] The test command's program, %s, is not on the PATH.\n Why: the update runs the tests before it commits.\n Fix: put it on the PATH (sh comes with Git for Windows), pass test_command = c(\"<program>\", ...), or test_command = FALSE to commit without tests.",
			fn, tests$cmd[1]))
	}

	# --- the release, its notes and the plan -----------------------------------
	tree <- .cso_upstream_tree(m$source, tag, local, fn, base = pinned,
	                           base_commit = m$pulled_commit, d = d)
	on.exit(tree$cleanup(), add = TRUE)
	nw <- .cso_news_show(fn, tree, pinned, tag, v)
	# Calls to the names the release removes, read before anything is vendored.
	rc <- .cso_removed_scan(mdir, m, tree$dir, tree$sha, pinned, tag)
	pre <- .cso_diff_core(m, mdir, tree, fn)$frame
	# A file not in the release is deleted only when pulled_version shipped it
	# and it is unchanged since: a file the release never had (the consumer's
	# own, or ignored by git) or one edited here is kept and listed.
	gone <- pre$file[pre$status == "missing_upstream"]
	keep_gone <- vapply(gone, function(f) {
		if (.cso_in_edits(f, m$local_edits) || is.null(tree$base_sha)) return(TRUE)
		was <- .cso_git_blob(tree$dir, tree$base_sha, .cso_upstream_path(f, fn, files = pre$file))
		lp <- file.path(mdir, f)
		is.null(was) || (file.exists(lp) && !.cso_same(.cso_bytes(lp), was))
	}, logical(1), USE.NAMES = FALSE)
	kept <- gone[keep_gone]
	drop <- gone[!keep_gone]
	listed <- as.character(unlist(m$vendored))
	drop_listed <- listed[listed %in% drop]
	for (a in add) {
		if (a %in% setdiff(pre$file, drop)) {
			stop(sprintf("[cso_toolkit.%s] %s is already vendored.\n Fix: leave it out of `add`; the update refreshes it anyway.", fn, a),
			     call. = FALSE)
		}
		up <- tryCatch(.cso_upstream_path(a, fn, files = c(listed[!listed %in% drop_listed], add)),
		               error = function(e) NA_character_)
		if (is.na(up) || is.null(.cso_git_blob(tree$dir, tree$sha, up))) {
			stop(sprintf(
				"[cso_toolkit.%s] %s is not a file of cso-toolkit %s%s.\n Why: `add` takes files of the release (*.R from r/R/, *.py from python/src/).\n Fix: check the name against the release notes; cso_toolkit_diff(\"%s\") lists what the release has for the files you vendor.",
				fn, a, tag, if (is.na(up)) "" else paste0(" (looked for ", up, ")"), tag), call. = FALSE)
		}
		if (file.exists(file.path(mdir, a))) {
			stop(sprintf(
				"[cso_toolkit.%s] %s is already in %s, but not vendored.\n Why: the pull would overwrite it with the release's copy.\n Fix: move or rename that file first, or list it under `vendored:` by hand if it is the release's file.",
				fn, a, mdir), call. = FALSE)
		}
	}
	not_taken <- .cso_new_upstream(tree, c(pre$file, add))
	m2 <- m
	m2$vendored <- c(listed[!listed %in% drop_listed], add)
	mbytes <- if (length(drop_listed) || length(add)) .cso_manifest_vendored(mpath, listed, drop_listed, add, fn)
	# What the pull will need from the manifest, checked before the branch:
	# every file maps to the release, and the files: block can be rewritten.
	files2 <- setdiff(.cso_vendored_files(m2, mdir, tree, fn), drop)
	for (f in files2) .cso_upstream_path(f, fn, files = files2)
	mlines <- strsplit(rawToChar(if (is.null(mbytes)) .cso_bytes(mpath) else mbytes), "\r?\n")[[1]]
	fb <- grep("^files:[ \t]*(#.*)?$", mlines)
	if (length(fb)) {
		dummy <- stats::setNames(rep(strrep("0", 64L), length(files2)), files2)
		got <- .cso_files_block_read(.cso_files_block_set(mlines, fb[1], dummy), fb[1])
		want <- dummy[order(names(dummy), method = "radix")]
		if (!identical(unname(got), unname(want)) ||
		    !identical(as.character(names(got)), as.character(names(want)))) {
			stop(sprintf(
				"[cso_toolkit.%s] The manifest's files: block cannot be rewritten for the update.\n Why: a line of the block cannot be read as `file: \"sha256\"`, so after the pull it would not list exactly the vendored files.\n Fix: write the block as one `file: \"sha256\"` line per vendored file (or remove it), commit, and run the update again. Nothing was changed.",
				fn), call. = FALSE)
		}
	}
	if (isTRUE(v)) {
		j <- function(x) if (length(x)) paste(x, collapse = ", ") else "none"
		message(paste(c(
			sprintf("[cso_toolkit.%s] plan %s -> %s in %s, on a new branch %s from %s:",
			        fn, from, tag, root, br, if (is.na(base)) "<detached HEAD>" else base),
			paste0("   drop (not in ", tag, "): ", j(drop)),
			paste0("   keep (not in ", tag, "; edited here, or not from ", from, "): ", j(kept)),
			paste0("   add (add =): ", j(add)),
			paste0("   new in ", tag, ", not taken: ",
			       if (is.null(not_taken)) "cannot tell (the pulled_version tag is not readable)" else
			       	paste0(j(not_taken), if (length(not_taken)) " (pass add = to take them)" else "")),
			paste0("   tests: ", if (is.null(tests$cmd)) tests$text else paste(tests$cmd, collapse = " ")),
			if (!is.null(rc)) c(
				sprintf("   calls to names %s removes: %s", tag,
				        if (nrow(rc$calls)) sprintf("%d (rename them; the update does not)", nrow(rc$calls)) else "none"),
				.cso_removed_lines(rc, "      "))),
			collapse = "\n"))
	}
	ctx <- list(tree = tree, m = m2, skip_dirty = TRUE, drop = drop)

	if (isTRUE(dry_run)) {
		df <- .cso_pull_impl(fn, tag, confirm = FALSE, dry_run = TRUE, toolkit_source, FALSE,
		                     verbose, debug, sync = FALSE, ctx = ctx)
		if (isTRUE(v)) {
			message(sprintf("[cso_toolkit.%s] dry run: %s", fn,
			                if (length(problems)) paste0("a real run would stop: ", paste(problems, collapse = "; ")) else
			                	"a real run would go ahead. Nothing written, no branch made."))
		}
		return(invisible(list(from = from, to = tag, branch = br, base = base, commit = NA_character_,
		                      files = df, dropped = drop, kept = kept, added = add, not_taken = not_taken,
		                      tests = if (is.null(tests$cmd)) tests$text else paste(tests$cmd, collapse = " "),
		                      news = nw$lines, problems = problems, removed_calls = rc)))
	}

	# --- branch, drops and adds, pull ----------------------------------------------
	r <- .cso_git_run(root, "checkout", "--quiet", "-b", shQuote(br))
	if (r$status != 0L) {
		stop(sprintf("[cso_toolkit.%s] git could not make the branch %s:\n   %s\n Fix: resolve what git reports and run it again; nothing was changed.",
		             fn, br, paste(utils::tail(r$out, 3), collapse = "\n   ")), call. = FALSE)
	}
	back <- sprintf("nothing is committed. Inspect with git status on %s; to abandon, run git checkout -f %s, then git branch -D %s, and delete any file the update added (git status lists them)",
	                br, if (is.na(base)) "<your branch>" else base, br)
	if (!is.null(mbytes)) .cso_write_atomic(mbytes, mpath)
	for (f in drop) unlink(file.path(mdir, f))
	df <- .cso_pull_impl(fn, tag, confirm = FALSE, dry_run = FALSE, toolkit_source, FALSE,
	                     verbose, debug, sync = FALSE, ctx = ctx)

	# --- verify ---------------------------------------------------------------------
	m3 <- .cso_load_manifest()
	files <- .cso_vendored_files(m3, mdir, tree, fn)
	check <- df$file[!df$action %in% c("skipped_local_edit", "kept")]
	bad <- character(0)
	for (f in check) {
		lp <- file.path(mdir, f)
		tgt <- .cso_git_blob(tree$dir, tree$sha, .cso_upstream_path(f, fn, files = files))
		if (!file.exists(lp) || is.null(tgt) || !.cso_same(.cso_bytes(lp), tgt)) bad <- c(bad, f)
	}
	bad <- c(bad, setdiff(files, df$file))
	lines <- strsplit(rawToChar(.cso_bytes(mpath)), "\r?\n")[[1]]
	fb <- grep("^files:[ \t]*(#.*)?$", lines)
	block <- "no files: block"
	if (length(fb)) {
		on_disk <- files[file.exists(file.path(mdir, files))]
		want <- vapply(on_disk, function(f) .cso_sha256(.cso_bytes(file.path(mdir, f))), character(1))
		want <- want[order(names(want), method = "radix")]
		got <- .cso_files_block_read(lines, fb[1])
		ok <- identical(unname(got), unname(want)) && identical(as.character(names(got)), as.character(names(want)))
		block <- if (ok) "the files: block matches the files on disk" else "the files: block does NOT match the files on disk"
	}
	if (length(bad) || grepl("NOT", block, fixed = TRUE)) {
		stop(sprintf(
			"[cso_toolkit.%s] The update did not verify.\n   files that differ from %s: %s\n   %s\n Why: after the pull every vendored file (local edits aside) should be the tag's bytes, and the files: block should list the files on disk.\n Fix: %s.",
			fn, tag, if (length(bad)) paste(bad, collapse = ", ") else "none", block, back), call. = FALSE)
	}
	verified <- sprintf("%d vendored file(s) match %s, line endings aside; %s", length(check), tag, block)

	# --- stage, test, commit -----------------------------------------------------------
	r <- .cso_git_run(root, "add", "-A", "--", shQuote(rel))
	if (r$status != 0L) {
		stop(sprintf("[cso_toolkit.%s] git add failed:\n   %s\n Fix: %s.", fn,
		             paste(utils::tail(r$out, 3), collapse = "\n   "), back), call. = FALSE)
	}
	if (!is.null(tests$cmd)) {
		.dw_msg(fn, "running the tests: ", paste(tests$cmd, collapse = " "), v = v)
		st <- .cso_run_tests(root, tests$cmd)
		if (!identical(st, 0L)) {
			stop(sprintf(
				"[cso_toolkit.%s] The tests failed (%s exited with %d).\n Why: the update commits only after the consumer's tests pass on it.\n Fix: the update is staged on %s; fix the failure there and commit by hand, or %s.",
				fn, paste(tests$cmd, collapse = " "), st, br, sub("^nothing is committed. ", "", back)), call. = FALSE)
		}
		tests$text <- paste0("passed: ", paste(tests$cmd, collapse = " "))
	}
	l <- list(updated = df$file[df$action == "updated"], added = df$file[df$action == "added"],
	          dropped = drop, skipped = df$file[df$action == "skipped_local_edit"], kept = kept,
	          not_taken = not_taken)
	txt <- .cso_update_text(from, tag, tree$sha, m$source, l, verified, tests$text, nw$flagged, rc)
	mf <- tempfile("cso_update_msg_")
	on.exit(unlink(mf), add = TRUE)
	writeBin(charToRaw(enc2utf8(txt$message)), mf)
	r <- .cso_git_run(root, "commit", "--quiet", "-F", shQuote(mf))
	if (r$status != 0L) {
		stop(sprintf("[cso_toolkit.%s] git did not commit (a hook may have refused):\n   %s\n Fix: the update is staged on %s; resolve what git reports and commit by hand, or %s.",
		             fn, paste(utils::tail(r$out, 5), collapse = "\n   "), br,
		             sub("^nothing is committed. ", "", back)), call. = FALSE)
	}
	sha <- .cso_git_out(root, "rev-parse", "HEAD")[1]

	# --- the next steps: printed, not run ---------------------------------------------
	gitdir <- (.cso_git_out(root, "rev-parse", "--absolute-git-dir") %||% file.path(root, ".git"))[1]
	body_file <- file.path(gitdir, "CSO_TOOLKIT_UPDATE_PR.md")
	writeBin(charToRaw(enc2utf8(txt$body)), body_file)
	remotes <- .cso_git_out(root, "remote") %||% character(0)
	rem <- if ("origin" %in% remotes) "origin" else if (length(remotes)) remotes[1] else "<remote>"
	# A repository that keeps check records (.checks/) refuses a push without one.
	cmds <- c(if (dir.exists(file.path(root, ".checks"))) "sh tools/check --record",
	          sprintf("git push -u %s %s", rem, br),
	          sprintf("gh pr create --base %s --head %s --title \"%s\" --body-file \"%s\"",
	                  base, br, txt$title, body_file))
	if (isTRUE(v)) {
		message(paste(c(
			sprintf("[cso_toolkit.%s] committed %s on %s: \"%s\". Nothing pushed.", fn, substr(sha, 1, 7), br, txt$title),
			"Read the change (git show --stat), then push and open the pull request:",
			paste0("   ", cmds), "", sprintf("pull-request body (%s):", body_file), "", txt$body),
			collapse = "\n"))
	}
	invisible(list(from = from, to = tag, branch = br, base = base, commit = sha, files = df,
	               updated = l$updated, added = l$added, dropped = drop, skipped = l$skipped,
	               kept = kept, not_taken = not_taken, verified = verified, tests = tests$text,
	               message = txt$message, pr_body = txt$body, pr_body_file = body_file,
	               commands = cmds, news = nw$lines, removed_calls = rc))
}

#' Check whether the vendored toolkit is behind a target or upstream
#'
#' Compares the version recorded in the consumer's
#' `.toolkit_manifest.yml` (`pulled_version`) with two references:
#'
#' \describe{
#'   \item{A target version}{The `target_version` argument, or else the
#'     manifest's optional `target_version:` key: the version a project
#'     has decided it must run on. The comparison is offline, so it runs in
#'     **both** producer and reviewer mode. When the vendored copy is
#'     behind the target, the check is loud: it raises a warning
#'     (`SYNC_BEHIND_TARGET`) carrying the exact `cso_toolkit_sync(target_version = ...)`
#'     command and, with `quiet = FALSE`, prints a boxed alert. Reviewer
#'     mode only warns: it never polls GitHub or changes any file.}
#'   \item{The latest upstream tag}{Producer mode only (the mode contract
#'     forbids API calls in reviewer mode). The lookup tries the gh CLI,
#'     the GitHub API, then `git ls-remote --tags` over HTTPS (for networks
#'     that block api.github.com). A newer tag is informational: with
#'     `quiet = FALSE` it shows a note, `SYNC_NEWER_RELEASE`, with the same
#'     commands, but it does not warn.}
#' }
#'
#' Versions are compared numerically (`0.10.0` is newer than `0.9.1`); a
#' `pulled_version` of `"inrepo"` is never reported as behind.
#'
#' A repository can keep one folder per language (`00_functions/R/`,
#' `python/`, `stata/`), each with its own manifest. The check then also
#' compares their pins, offline and in both modes, and warns when they are
#' different releases: the languages behave the same only within one release.
#'
#' Returns `NULL` (invisibly) when the manifest is missing, and in reviewer
#' mode when no target version is set (nothing can be checked offline).
#'
#' With `quiet = FALSE`, a producer whose vendored copy is behind its
#' target version, or behind the latest release, also gets the
#' repository's calls to the names that release removes, as
#' [cso_toolkit_update()] lists them. The list of removed names is read
#' from the release (a shallow clone without file contents), so reviewer
#' mode skips the scan, and so does `quiet = TRUE`.
#'
#' @param quiet Logical. If `TRUE` (default), print no messages and return
#'   the result invisibly. Being behind a target version still raises a
#'   warning, so a required re-vendor is never silent.
#' @param target_version Character or `NULL`. Tag the vendored copy must be
#'   at or above (e.g. `"v0.9.1"`). Overrides the manifest's
#'   `target_version:` key. `NULL` (default) uses the manifest key, if any.
#' @param verbose Logical or `NULL`. Show high-level progress and result
#'   messages. `NULL` (default) inherits `getOption("dw.verbose", TRUE)`;
#'   set `TRUE`/`FALSE` to override for this call. See [dw_verbosity()].
#' @param debug Logical or `NULL`. Show internal troubleshooting detail
#'   (resolved paths, dims, branch decisions). `NULL` (default) inherits
#'   `getOption("dw.debug", FALSE)`; implies `verbose`. See [dw_verbosity()].
#'
#' @return Invisibly, a named list with `source`, `pinned_version`,
#'   `upstream_version` (`NA` when not polled), `updates_available`
#'   (`NA` when not polled), `target_version`, `target_source`
#'   (`"argument"`, `"manifest"` or `NA`), `behind_target` (`NA` when there
#'   is no target), `updated_files`, and `removed_calls` (`NULL` when the
#'   calls were not looked for; otherwise as in [cso_toolkit_update()]); or
#'   `NULL` (see above).
#'
#' @section Warnings:
#' `[cso_toolkit.cso_toolkit_check]` when the vendored copy is behind the
#' target version, with the `cso_toolkit_sync()` command in its `Fix:`, and
#' when the languages' copies are pinned to different releases.
#'
#' @examples
#' # Outside a project with a vendor manifest there is nothing to check
#' old <- setwd(tempdir())
#' is.null(cso_toolkit_check())
#' setwd(old)
#'
#' \dontrun{
#' # In a vendored repository: compare the manifest's version with the
#' # newest upstream tag (network)
#' res <- cso_toolkit_check(quiet = FALSE)
#' if (!is.null(res) && isTRUE(res$updates_available)) {
#'   cso_toolkit_sync()
#' }
#' }
#' @seealso [cso_toolkit_sync()] to update (release notes, diff, pull);
#'   [cso_toolkit_diff()] for per-file differences.
#' @family sync
#' @export
cso_toolkit_check <- function(quiet = TRUE, target_version = NULL,
                              verbose = NULL, debug = NULL) {
	vd <- .dw_vd(verbose, debug); v <- vd$v; d <- vd$d
	if (isTRUE(quiet)) { v <- FALSE; d <- FALSE }  # honour the quiet contract
	reviewer <- !isTRUE(.try_get("dw_apis_allowed"))

	m <- if (isTRUE(quiet)) suppressMessages(.cso_load_manifest()) else .cso_load_manifest()
	if (is.null(m)) return(invisible(NULL))

	pinned <- m$pulled_version %||% "0.0.0"
	.cso_warn_pins(dirname(.cso_manifest_path()), pinned)
	target <- target_version %||% m$target_version
	target_source <- if (!is.null(target_version)) "argument" else
		if (!is.null(m$target_version)) "manifest" else NA_character_
	behind_target <- if (is.null(target)) NA else .cso_version_behind(pinned, target)
	.dw_dbg("cso_toolkit_check", "pinned=", pinned, " | target=", target %||% "<none>",
	        " (", target_source, ") | reviewer=", reviewer, d = d)

	res <- list(
		source            = m$source %||% NA_character_,
		pinned_version    = pinned,
		upstream_version  = NA_character_,
		updates_available = NA,
		target_version    = target %||% NA_character_,
		target_source     = target_source,
		behind_target     = behind_target,
		updated_files     = NULL, # see cso_toolkit_diff()
		removed_calls     = NULL  # set by the scan below
	)

	# --- Upstream poll (producer mode only) ----------------------------------
	if (reviewer) {
		if (!quiet) message("cso_toolkit_check: upstream poll skipped (reviewer mode forbids API calls)")
	} else if (is.null(m$source) || !nzchar(m$source)) {
		if (!quiet) message("cso_toolkit_check: manifest has no upstream source")
	} else {
		.dw_msg("cso_toolkit_check", "checking upstream '", m$source, "' for a newer tag", v = v)
		upstream <- tryCatch(.cso_upstream_latest_tag(m$source), error = function(e) NULL)
		if (is.null(upstream)) {
			if (!quiet) message(sprintf(
				"cso_toolkit_check: upstream '%s' not reachable or has no tags.", m$source))
		} else {
			res$upstream_version <- upstream
			res$updates_available <- isTRUE(.cso_version_behind(pinned, upstream))
		}
	}

	# --- Target: loud when behind (both modes; offline) ----------------------
	if (isTRUE(behind_target)) {
		tag <- .cso_tag(target)
		if (!quiet) {
			message(.cso_box(c(
				"cso-toolkit is BEHIND its target version",
				sprintf("  vendored : %s", .cso_tag(pinned)),
				sprintf("  target   : %s  (%s)", tag,
				        if (identical(target_source, "argument")) "target_version argument" else "manifest target_version"),
				if (!is.na(res$upstream_version)) sprintf("  latest   : %s  (upstream)", .cso_tag(res$upstream_version)),
				"",
				if (reviewer) "Producer mode is needed to update (reviewer mode only warns):" else "To update:",
				sprintf("  cso_toolkit_diff(target_version = \"%s\")", tag),
				sprintf("  cso_toolkit_sync(target_version = \"%s\")", tag)
			)))
		}
		.dw_warn("SYNC_BEHIND_TARGET", "cso_toolkit_check",
			sprintf("The vendored cso-toolkit (%s) is behind its target version %s (from the %s).", .cso_tag(pinned), tag,
			        if (identical(target_source, "argument")) "target_version argument" else "manifest's target_version key"),
			why = if (reviewer) "a reviewer's session makes no network call and changes nothing; ask the producer to re-vendor." else
				"pipelines run on the older helpers until the re-vendor.",
			fix = sprintf("in producer mode, run cso_toolkit_sync(target_version = \"%s\"): it prints the release notes, then updates the vendored copy and re-pins the manifest. (Re-vendoring %s by hand also means updating pulled_version in .toolkit_manifest.yml.)", tag, tag))
	} else if (isTRUE(res$updates_available) && !quiet) {
		tag <- .cso_tag(res$upstream_version)
		.dw_warn("SYNC_NEWER_RELEASE", "cso_toolkit_check",
			sprintf("A newer cso-toolkit release is available: %s has %s, and %s is vendored here.", res$source, tag, .cso_tag(pinned)),
			why = "the vendored copy has no target version, or has reached it, so nothing here asks for the newer release.",
			fix = sprintf("nothing, to stay. To see the changes and update: cso_toolkit_diff(target_version = \"%s\"), then cso_toolkit_sync(target_version = \"%s\").", tag, tag))
	} else if (!quiet && !is.na(res$upstream_version)) {
		message(sprintf("[cso-toolkit] %s: vendored %s, latest upstream %s (up to date)",
		                res$source, .cso_tag(pinned), .cso_tag(res$upstream_version)))
	}

	# --- Calls to the names the release removes (quiet = FALSE only) ---------
	scan_tag <- if (isTRUE(behind_target)) .cso_tag(target) else
		if (isTRUE(res$updates_available)) .cso_tag(res$upstream_version) else NULL
	if (!quiet && !is.null(scan_tag)) {
		if (reviewer) {
			message("cso_toolkit_check: the scan for calls to removed names was skipped (reviewer mode forbids network calls)")
		} else {
			rows <- .cso_removed_list_remote(m$source, scan_tag)
			if (isFALSE(rows)) {
				message(sprintf("cso_toolkit_check: could not read the list of names %s removes from '%s'.",
				                scan_tag, m$source))
			} else if (!is.null(rows)) {
				sr <- .cso_scan_root(dirname(.cso_manifest_path()), m)
				rc <- .cso_removed_calls(sr$root, rows, pinned, scan_tag, sr$exclude)
				res$removed_calls <- rc
				n <- nrow(rc$calls)
				message(.cso_box(c(
					if (n) sprintf("%d call(s) to names %s removes", n, scan_tag) else
						sprintf("No calls to names %s removes", scan_tag),
					.cso_removed_lines(rc, "  "))))
				if (n) .dw_warn("SYNC_NAMES_REMOVED", "cso_toolkit_check",
					sprintf("%d call(s) here use names that %s removes.", n, scan_tag),
					why = "these calls stop once that release is vendored.",
					fix = "rename each call to its new name before updating; cso_toolkit_update() lists them too, and does not rename them.")
			}
		}
	}

	# Reviewer mode with no target: nothing could be checked (as before).
	if (reviewer && is.null(target)) return(invisible(NULL))
	# Producer mode, upstream unreachable and no target: nothing to report (as before).
	if (!reviewer && is.na(res$upstream_version) && is.null(target)) return(invisible(NULL))
	invisible(res)
}
