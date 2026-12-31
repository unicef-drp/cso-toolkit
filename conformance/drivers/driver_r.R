#!/usr/bin/env Rscript
# =====================================================================
# Parity certificate driver -- R (the reference language)
# ---------------------------------------------------------------------
# Runs the parity cases R implements against the toolkit in this working
# tree (devtools::load_all("r"), never an installed package) and writes
# one output per case into <out_dir>: <id>.csv (kind "values") or
# <id>.json (kind "json"); a case that crashes writes <id>.error.txt.
# conformance/certify.py runs the three drivers and compares them.
#
# Usage: Rscript --no-init-file conformance/drivers/driver_r.R \
#          <case_ids,comma,separated> <fixtures_dir> <out_dir>
# =====================================================================

args <- commandArgs(trailingOnly = TRUE)
stopifnot(length(args) == 3)
case_ids <- strsplit(args[[1]], ",", fixed = TRUE)[[1]]
fix_dir <- normalizePath(args[[2]], winslash = "/", mustWork = TRUE)
out_dir <- normalizePath(args[[3]], winslash = "/", mustWork = TRUE)
repo <- Sys.getenv("CERT_REPO", ".")

suppressMessages(devtools::load_all(file.path(repo, "r"), quiet = TRUE,
                                    export_all = TRUE, helpers = FALSE))
options(dw.verbose = FALSE)

work <- file.path(out_dir, "_work")
dir.create(work, showWarnings = FALSE, recursive = TRUE)
fx <- function(f) file.path(fix_dir, f)
out_csv <- function(df, id) utils::write.csv(as.data.frame(df), file.path(out_dir, paste0(id, ".csv")),
                                             row.names = FALSE, na = "", fileEncoding = "UTF-8")
out_json <- function(x, id) writeLines(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", na = "null",
                                                        digits = NA, pretty = TRUE),
                                       file.path(out_dir, paste0(id, ".json")), useBytes = TRUE)
is_envelope <- function(e) grepl("^\\[cso_toolkit\\.", conditionMessage(e))
set_state <- function(...) {
	kv <- list(...)
	for (k in names(kv)) {
		if (is.null(kv[[k]])) {
			if (exists(k, envir = .GlobalEnv, inherits = FALSE)) rm(list = k, envir = .GlobalEnv)
		} else assign(k, kv[[k]], envir = .GlobalEnv)
	}
}
# A plain local session: no dw_mode, so no mirror pre-flight, no reviewer lock.
plain <- function() set_state(dw_mode = NULL, dw_apis_allowed = NULL,
                              dw_collaboration_model = "single-producer",
                              dw_session_start = "2000-01-01T00:00:00+0000")

roundtrip <- function(fixture, ext, id) {
	plain()
	x <- as.data.frame(dw_use(fx(fixture)))
	p <- file.path(work, paste0(id, ".", ext))
	dw_save(x, path = p, overwrite = TRUE, provenance = FALSE)
	out_csv(dw_use(p), id)
}

# Freeze a synthetic release file under <d>/_frozen, where dw_groupings()
# reads the file of commit `ref`, with the provenance record that a release
# other than the toolkit's default is checked against (`record = FALSE`
# leaves it out). `.cert_ref("c")` is a made-up full commit hash.
.cert_ref <- function(ch) strrep(ch, 40)
.cert_region_release <- function(d, ref, frame, record = TRUE) {
	p <- file.path(d, "_frozen", "raw.githubusercontent.com", "unicef-drp",
	               "Country-and-Region-Metadata-API-DB", ref, "country_region.csv")
	dir.create(dirname(p), recursive = TRUE)
	utils::write.csv(frame, p, row.names = FALSE)
	if (record) {
		jsonlite::write_json(list(sha256 = digest::digest(file = p, algo = "sha256")),
		                     paste0(p, ".provenance.json"), auto_unbox = TRUE)
	}
}

# A role's report, with the session's user and the time of the review replaced.
.cert_role_report <- function(file, short = FALSE) {
	if (!file.exists(file)) return(list())
	raw <- readBin(file, "raw", n = 1e6)
	stopifnot(!any(raw == as.raw(13L)))
	x <- gsub(.dw_current_user(), "<user>", readLines(file, encoding = "UTF-8"), fixed = TRUE)
	by <- startsWith(x, "> - **Reviewed by:**")
	x[by] <- sub("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$", "<time>", x[by])
	I(if (short) x[grepl("^([*][*]|[|] a[.]csv|- )", x)] else x)
}

# Two clones, a and b, of a project that sets places, for places_save and
# places_use: save() and show() add their answers to env$res.
.CERT_PLACES <- "schema: cso_project/1\nplaces:\n  default: repo\n  repo_raw: 01/raw\n  repo_wrk: 01/wrk\n  raw/nt: teams\n"
.cert_places <- function(d) {
	.cert_rr_session(d)("producer")
	for (k in c("a", "b")) {
		dir.create(file.path(d, k))
		system2("git", c("-C", shQuote(file.path(d, k)), "init", "-q"))
		.cert_put(file.path(d, k, "cso_project.yml"), .CERT_PLACES)
		.cert_put(file.path(d, k, ".gitignore"), "01/**/*.csv\n.dw_base/\n")
	}
	res <- list()
	rec <- function(p) { f <- file.path(d, paste0(p, ".provenance.json")); if (file.exists(f)) .cert_bytes(f) }
	save <- function(key, clone, v, path, how) {
		set_state(rootFolder = file.path(d, clone))
		dw_warnings(clear = TRUE)
		yes <- how != "plain"
		ok <- tryCatch({
			suppressWarnings(suppressMessages(dw_save(data.frame(id = 1, v = v), file.path(d, path), isid = "id", overwrite = yes, force = yes,
				takeover = how == "takeover", original = if (how %in% c("teams", "z", "repo")) how, provenance = how != "norecord", verbose = FALSE)))
			"saved"
		}, error = function(e) "stopped")
		res[[key]] <<- trimws(paste(ok, paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")))
	}
	show <- function(key, path) {
		f <- file.path(d, path)
		v <- if (dir.exists(f) || !file.exists(f)) "no file" else sub("^1,", "", readLines(f)[2])
		r <- if (!is.null(rec(path))) jsonlite::read_json(paste0(f, ".provenance.json"))
		res[[key]] <<- paste(c(v, if (is.null(r)) "no record" else c(r$path, paste(unlist(r$places[c("repo", "teams", "z")]), collapse = ", "), unlist(r$takeover$overrode))), collapse = "|")
	}
	list(env = environment(), save = save, show = show, rec = rec)
}

# For places_sync, places_commit and places_publish: a project whose data Git
# ignores, and a call's answer with its codes.
.cert_places_ask <- function(d, env) {
	ignore <- "01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n"
	git <- function(clone, ...) {
		out <- system2("git", c("-C", shQuote(file.path(d, clone)), ...), stdout = TRUE)
		if (!is.null(attr(out, "status"))) stop("git ", paste(c(...), collapse = " "))
		paste(`Encoding<-`(out, "UTF-8"), collapse = ", ")
	}
	start <- function(clone, ignored, files) {
		.cert_put(file.path(d, clone, ".gitignore"), ignored)
		git(clone, "symbolic-ref", "HEAD", "refs/heads/work")
		for (x in list(c("user.name", "test"), c("user.email", "test@example.org"), c("commit.gpgsign", "false"), c("core.autocrlf", "false"))) git(clone, "config", x)
		git(clone, "add", files)
		git(clone, "commit", "-q", "-m", "start")
	}
	for (k in c("a", "b")) start(k, ignore, c("cso_project.yml", ".gitignore"))
	list(ignore = ignore, git = git, start = start,
	     put = function(path, v) { dir.create(dirname(file.path(d, path)), recursive = TRUE, showWarnings = FALSE); .cert_put(file.path(d, path), sprintf("id,v\n1,%d\n", v)) },
	     ask = function(key, clone, expr) {
	     	set_state(rootFolder = file.path(d, clone))
	     	dw_warnings(clear = TRUE)
	     	v <- tryCatch(suppressWarnings(suppressMessages(expr)), error = function(e) "stopped")
	     	env$res[[key]] <- trimws(paste(v, paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")))
	     })
}

# For read_records and unzip: a project's session in a role, the codes a call
# gives, and a file's lines with the user and the times replaced.
.cert_bytes <- function(f) readBin(f, "raw", file.size(f))
.cert_rr_session <- function(d) function(mode) {
	here <- file.path(d, if (mode == "reviewer") "sandbox" else "teams")
	set_state(dw_mode = mode, dw_apis_allowed = mode == "producer", teamsFolder = here, teamsFolderCanonical = file.path(d, "teams"),
	          teamsRawData = file.path(here, "raw"), teamsRawDataCanonical = file.path(d, "teams/raw"), teamsWrkData = file.path(here, "wrk"),
	          teamsWrkDataCanonical = file.path(d, "teams/wrk"), dwZDrive = file.path(d, "z"), dw_z_available = TRUE,
	          dw_records_dir = file.path(d, "records"))
	for (p in c("teams/raw/src", "teams/wrk", "z/raw/src", "z/wrk", "sandbox/raw", "sandbox/wrk")) dir.create(file.path(d, p), recursive = TRUE, showWarnings = FALSE)
}
.cert_rr_codes <- function(expr) {
	dw_warnings(clear = TRUE)
	ok <- tryCatch({ suppressWarnings(suppressMessages(expr)); TRUE }, error = function(e) FALSE)
	got <- paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")
	if (nzchar(got)) got else if (ok) "ok" else "refused"
}
.cert_rr_text <- function(f) {
	if (!file.exists(f)) return("no file")
	stopifnot(!any(.cert_bytes(f) == as.raw(13L)))
	x <- gsub(.dw_current_user(), "<user>", readLines(f, encoding = "UTF-8"), fixed = TRUE)
	x <- gsub("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z", "<time>", x)
	I(gsub("\"([0-9a-f]{8})[0-9a-f]{56}\"", "\"\\1\"", x))
}
.cert_rr_fields <- function(f) {
	x <- grep("^  \"[a-z0-9_]+\":", readLines(f), value = TRUE)
	I(sub("^  \"([a-z0-9_]+)\":.*$", "\\1", x))
}

# A fresh work folder for a case (normalised, forward slashes).
.cert_fresh <- function(id) {
	d <- file.path(work, id)
	unlink(d, recursive = TRUE, force = TRUE)
	dir.create(d, recursive = TRUE)
	normalizePath(d, winslash = "/")
}

# A project to publish from: three files, their records, the same bytes in
# every language.
.cert_put <- function(f, text) writeBin(charToRaw(text), f)
.cert_publish_project <- function(w) {
	unlink(w, recursive = TRUE)
	teams <- file.path(w, "teams/wrk/s1"); z <- file.path(w, "z/wrk/s1")
	for (p in c(file.path(teams, "sub"), file.path(z, "sub"), file.path(w, "box/s1"))) dir.create(p, recursive = TRUE)
	record <- function(sha, user, at, lang, mark = "") paste0(
		'{"user": "', user, '", "written_at": "', at, '", "sha256": "', sha, '", "written_with": {"language": "', lang,
		'", "version": "1.2", "toolkit": "0.22.0"}', mark, "}\n")
	a <- "id,v\na,1\n"; b <- "id,v\nb,2\n"; k <- "id,v\nc,3\n"
	sha <- list(a = digest::digest(a, "sha256", serialize = FALSE), b = digest::digest(b, "sha256", serialize = FALSE))
	.cert_put(file.path(teams, "a.csv"), a)
	.cert_put(file.path(z, "a.csv"), a)
	.cert_put(file.path(teams, "a.csv.provenance.json"), record(sha$a, "ana", "2026-12-28T10:00:00Z", "R"))
	.cert_put(file.path(z, "a.csv.provenance.json"), record(sha$a, "ana", "2026-12-28T10:00:00Z", "R", ', "z_copy": {"what": "copied"}'))
	.cert_put(file.path(teams, "b.csv"), b)
	.cert_put(file.path(z, "b.csv"), a)
	.cert_put(file.path(teams, "b.csv.provenance.json"), record(sha$b, "ben", "2026-12-28T13:30:00+0100", "Python"))
	for (p in c(teams, z)) {
		.cert_put(file.path(p, "sub/c.csv"), k)
		.cert_put(file.path(p, "sub/c.csv.provenance.json"), record(strrep("0", 64), "ana", "2026-12-27T10:00:00Z", "R"))
		.cert_put(file.path(p, "sub/d.xlsx"), "id,v\nd,4\n")
		.cert_put(file.path(p, "sub/d.xlsx.provenance.json"), record(strrep("0", 64), "ana", "2026-12-27T10:00:00Z", "R"))
	}
	set_state(teamsWrkData = file.path(w, "teams/wrk"), teamsWrkDataCanonical = file.path(w, "teams/wrk"),
	          teamsFolderCanonical = file.path(w, "teams"), dwZDrive = file.path(w, "z"), dw_z_available = TRUE,
	          dw_records_dir = file.path(w, "records"))
	list(teams = teams, z = z, sha = sha, records = file.path(w, "records/s1"))
}
.cert_publish_unset <- function() set_state(teamsWrkData = NULL, teamsWrkDataCanonical = NULL, teamsFolderCanonical = NULL,
	dwZDrive = NULL, dw_z_available = NULL, dw_records_dir = NULL, dw_mode = NULL)
# Four copies of the source csv: old (400 days), new (100), near (40), bare (no time).
.cert_aged <- function(raw) {
	f <- file.path(raw, "_apis", "csv")
	dir.create(f, recursive = TRUE)
	days <- c(old = 400, new = 100, near = 40, bare = NA)
	out <- list()
	for (k in names(days)) {
		body <- sprintf("id,v\na,%d\n", match(k, names(days)))
		.cert_put(file.path(f, paste0(k, ".csv")), body)
		at <- if (!is.na(days[[k]])) format(Sys.time() - days[[k]] * 86400 - 300, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
		out[[k]] <- list(sha = digest::digest(body, "sha256", serialize = FALSE), at = at)
		jsonlite::write_json(list(sha256 = out[[k]]$sha, user = "ana",
		                          metadata = if (is.null(at)) stats::setNames(list(), character(0)) else list(fetched_at = at)),
		                     file.path(f, paste0(k, ".csv.provenance.json")), auto_unbox = TRUE)
	}
	out
}
# The codes of one call, sorted, each once; refused without a code.
.cert_publish_step <- function(path, mode, ...) {
	set_state(dw_mode = mode)
	dw_warnings(clear = TRUE)
	ok <- tryCatch({suppressWarnings(suppressMessages(dw_publish(path, "IND_X", "2026-01", "s1", ...))); TRUE},
	               error = function(e) FALSE)
	codes <- paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")
	if (nzchar(codes)) codes else if (ok) "ok" else "refused"
}

# USERNAME/USER = certify and no CSO_TOOLKIT_ROOT; returns a function that restores them.
.cert_user <- function() {
	old <- Sys.getenv(c("USERNAME", "USER", "CSO_TOOLKIT_ROOT"), unset = NA)
	Sys.setenv(USERNAME = "certify", USER = "certify")
	Sys.unsetenv("CSO_TOOLKIT_ROOT")
	function() for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k]))
}

# A git clone with r/DESCRIPTION and stub helpers, tagged: the same commit in every driver.
.cert_toolkit_clone <- function(case, d) {
	cc <- case$clone
	cl <- file.path(d, "clone")
	dir.create(file.path(cl, "r", "R"), recursive = TRUE)
	for (f in unlist(cc$files)) {
		stub <- gsub("{tag}", cc$tag, gsub("{file}", f, cc$stub, fixed = TRUE), fixed = TRUE)
		writeBin(charToRaw(stub), file.path(cl, "r", "R", f))
	}
	writeBin(charToRaw(cc$description), file.path(cl, "r", "DESCRIPTION"))
	old <- Sys.getenv(c("GIT_AUTHOR_DATE", "GIT_COMMITTER_DATE"), unset = NA)
	Sys.setenv(GIT_AUTHOR_DATE = cc$date, GIT_COMMITTER_DATE = cc$date)
	on.exit(for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k])))
	for (a in list(c("init", "--quiet"), c("add", "--", "r"), c("commit", "--quiet", "-m", "stubs"),
	               c("tag", cc$tag))) {
		out <- suppressWarnings(system2("git", c("-C", shQuote(cl), "-c", "user.name=certify",
		                                         "-c", "user.email=certify@example.org",
		                                         "-c", "core.autocrlf=false", "-c", "commit.gpgsign=false",
		                                         "-c", "tag.gpgsign=false", a),
		                                stdout = TRUE, stderr = TRUE))
		if (!is.null(attr(out, "status"))) stop("git ", paste(a, collapse = " "), ": ",
		                                        paste(out, collapse = "\n"))
	}
	cl
}

# A report's preamble, headings, variable table and summary tables, as
# driver_python.py's _md_report() reads them.
md_report <- function(p) {
	ln <- readLines(p, encoding = "UTF-8", warn = FALSE)
	pre <- ln[startsWith(ln, "- **") & !startsWith(ln, "- **Date and Time**") &
	          !startsWith(ln, "- **User**")]
	heads <- ln[startsWith(ln, "#")]
	tab <- function(h) {
		i <- match(h, ln)
		if (is.na(i)) return(list())
		res <- list()
		i <- i + 1
		while (i <= length(ln) && !startsWith(ln[i], "#")) {
			if (startsWith(ln[i], "| ")) {
				cells <- strsplit(sub("^\\|", "", sub("\\|$", "", trimws(ln[i]))), " | ", fixed = TRUE)[[1]]
				res[[length(res) + 1]] <- trimws(cells)
			}
			i <- i + 1
		}
		res
	}
	var <- tab("## Variable Details Preamble")
	sums <- list()
	for (h in heads[startsWith(heads, "## Summary by ")]) {
		t <- tab(h)
		sums[[sub("^## Summary by ", "", h)]] <- list(header = I(t[[1]]),
		                                             keys = I(vapply(t[-1], `[`, character(1), 1)),
		                                             rows = I(lapply(t[-1], I)))
	}
	list(preamble = I(pre), headings = I(heads),
	     variable_header = I(if (length(var)) var[[1]] else character(0)),
	     variables = I(lapply(var[-1], function(r) I(r[1:2]))),
	     unique_cases = stats::setNames(lapply(var[-1], `[`, 3), vapply(var[-1], `[`, character(1), 1)),
	     variable_rows = I(lapply(var[-1], I)),
	     summaries = sums)
}

# Replace the HTTP call of dw_api by one that returns bodies[[url]], until the
# calling case ends; $n counts the calls.
fetch_stub <- function(bodies, env = parent.frame()) {
	calls <- new.env()
	calls$n <- 0L
	testthat::local_mocked_bindings(
		.dw_http_call = function(method, url, ...) { calls$n <- calls$n + 1L; url },
		.dw_http_text = function(resp) bodies[[resp]],
		.package = "csotoolkit", .env = env)
	calls
}

# A table as text, the same in the three drivers: for each column n for
# numbers, t for text and e for one with no value; and the cells of each row.
cells <- function(x) {
	x <- as.data.frame(x)
	kind <- vapply(x, function(v) if (all(is.na(v))) "e" else if (is.numeric(v) && !inherits(v, "Date")) "n" else "t", "")
	text <- lapply(seq_along(x), function(j) ifelse(is.na(x[[j]]), "", if (kind[[j]] == "n") sprintf("%.15g", as.numeric(x[[j]])) else as.character(x[[j]])))
	list(names = I(names(x)), types = paste(kind, collapse = " "), rows = I(do.call(paste, c(text, sep = "|"))))
}

cases <- list(
	api_inventory = function(id) {
		d <- .cert_fresh(id)
		put <- function(rel, text) {
			p <- file.path(d, "_apis", rel)
			dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(text), p)
		}
		put("un/un.csv.v2.csv", "a\n1\n")
		put("un/rates.pkl_2024.csv", "a\n22\n")
		put("un/.gitkeep", "")
		put("wb/pop.csv", "a\n333\n")
		put("wb/pop.csv.provenance.json", '{"metadata": {"fetched_at": "2026-01-02T03:04:05+0000"}}')
		put("wb/old.csv", "a\n4444\n")
		put("wb/old.csv.provenance.json", '{"written_at": "2025-06-07T08:09:10+0000"}')
		rows <- function(x) {
			if (!nrow(x)) return(list())
			x <- x[order(x$api, x$fetch_key), , drop = FALSE]
			lapply(seq_len(nrow(x)), function(i) list(
				api = x$api[i], fetch_key = x$fetch_key[i], ext = x$ext[i],
				size_bytes = x$size_bytes[i], fetched_at = x$fetched_at[i],
				reads_back = nrow(dw_api_fetch(x$api[i], x$fetch_key[i], ext = x$ext[i])) == 1))
		}
		plain()
		on.exit({set_state(teamsRawDataCanonical = NULL, teamsRawData = NULL); plain()})
		set_state(teamsRawDataCanonical = NULL)
		unset <- dw_api_inventory()
		set_state(teamsRawDataCanonical = d, teamsRawData = d)
		all <- dw_api_inventory()
		out_json(list(all = rows(all), columns = I(names(all)),
		              wb_only = I(sort(dw_api_inventory("wb")$fetch_key)),
		              unknown_api_rows = nrow(dw_api_inventory("absent")),
		              unset_root_rows = nrow(unset)), id)
	},

	pop_from_cache = function(id) {
		d <- .cert_fresh(id)
		dir.create(file.path(d, "_apis", "wb"), recursive = TRUE)
		file.copy(fx("wb_population_cache.csv"), file.path(d, "_apis", "wb", "wb_population_sp_pop_totl.csv"))
		plain()
		on.exit({set_state(teamsRawDataCanonical = NULL, teamsRawData = NULL); plain()})
		set_state(teamsRawDataCanonical = d, teamsRawData = d, dw_mode = "reviewer", dw_apis_allowed = FALSE)
		calls <- list(latest = list(), year_2020 = list(year = 2020),
		              years_2019_2022 = list(year = c(2019, 2022)),
		              countries_aaa_ccc = list(countries = c("AAA", "CCC")),
		              bbb_2021 = list(countries = "BBB", year = 2021))
		out <- do.call(rbind, lapply(names(calls), function(k) {
			x <- as.data.frame(do.call(dw_pop, c(calls[[k]], source = "wb", verbose = FALSE)))
			if (!nrow(x)) return(NULL)
			data.frame(call = k, x, stringsAsFactors = FALSE)
		}))
		out_csv(out, id)
	},

	pop_un = function(id) {
		d <- .cert_fresh(id)
		dir.create(file.path(d, "_apis", "csv"), recursive = TRUE); dir.create(file.path(d, "_apis", "un_wpp"))
		for (f in sprintf("un_population_%s.csv", c("total", "total_by_sex", "age_2023", "age_2025"))) file.copy(fx(f), file.path(d, "_apis", "csv", f))
		file.copy(fx("un_population_scenarios.csv"), file.path(d, "_apis", "un_wpp", "un_population_scenarios.csv"))
		plain()
		on.exit({set_state(teamsRawDataCanonical = NULL, teamsRawData = NULL); plain()})
		set_state(teamsRawDataCanonical = d, teamsRawData = d, dw_mode = "reviewer", dw_apis_allowed = FALSE)
		both <- c("estimate", "projection")
		calls <- list(
			default = list(),
			projection = list(year = 2025, type = "projection"),
			series = list(year = 2021:2025, type = both, countries = "AAA"),
			sex = list(source = "un", year = 2023, sex = c("F", "M", "_T"), countries = c("AAA", "BBB")),
			age = list(source = "un", year = 2023, age = c("0-4", "15-49", "65+", "100+", "5")),
			age_projection = list(source = "un", year = c(2023, 2025), type = both, age = "6-11", sex = "F", countries = c("CCC", "BBB")),
			scenarios = list(source = "un", year = c(2023, 2025), type = both,
			                 scenario = c("high", "medium", "accelerated_abr_decline_recovery")),
			scenario_sex = list(source = "un", year = 2024, type = "projection", scenario = "low", sex = c("F", "M"), countries = "AAA"))
		stops <- list(
			needs_projection = list(year = 2025), past_projection = list(year = 2022, type = "projection"),
			no_year = list(type = "projection"), scenario_alone = list(scenario = "medium"),
			scenario_unknown = list(year = 2025, type = "projection", scenario = "middle"),
			scenario_age = list(year = 2025, type = "projection", scenario = "high", age = "5"),
			wb_age = list(source = "wb", age = "5"), wb_projection = list(source = "wb", year = 2025, type = "projection"),
			un_indicator = list(indicator = "SP.POP.TOTL"), un_year = list(year = 2200), age_wrong = list(age = "5-200"),
			sex_wrong = list(sex = "X"), type_wrong = list(type = "actual"), source_wrong = list(source = "who"))
		quiet <- function(e) suppressMessages(suppressWarnings(e))
		out <- lapply(calls, function(kw) {
			dw_warnings(clear = TRUE)
			x <- quiet(do.call(dw_pop, c(kw, verbose = FALSE)))
			said <- dw_warnings(clear = TRUE); said <- said[startsWith(said$code, "POP_"), , drop = FALSE]
			list(cells = cells(as.data.frame(x)), codes = I(sort(said$code, method = "radix")), said = I(sort(said$message[said$code != "POP_SOURCE_DEFAULT"], method = "radix")),
			     defaults = I(attr(x, "dw_pop_options")$defaults))
		})
		out$stops <- lapply(stops, function(kw) {
			e <- tryCatch({quiet(do.call(dw_pop, c(kw, verbose = FALSE))); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		})
		out_json(out, id)
	},

	verbosity_options = function(id) {
		old <- options(dw.verbose = NULL, dw.debug = NULL)
		on.exit(options(old))
		state <- function() list(verbose = getOption("dw.verbose"), debug = getOption("dw.debug"))
		a <- dw_verbosity(verbose = TRUE, debug = FALSE)
		a_opt <- state()
		b <- dw_verbosity(verbose = FALSE, debug = TRUE)
		b_opt <- state()
		c0 <- dw_verbosity()
		c_opt <- state()
		e <- dw_verbosity(debug = FALSE)
		e_opt <- state()
		out_json(list(on = a, on_options = a_opt,
		              debug_on = b, debug_on_options = b_opt,
		              no_args = c0, no_args_options = c_opt,
		              debug_off = e, debug_off_options = e_opt), id)
	},

	mkdir_nested = function(id) {
		d <- .cert_fresh(id)
		pre <- dir.exists(file.path(d, "a"))
		ret <- dw_mkdir(d, "a/b/c", verbose = FALSE)
		made <- dir.exists(file.path(d, "a/b/c"))
		again <- is.null(tryCatch({dw_mkdir(d, "a/b/c", verbose = FALSE); NULL}, error = identity))
		dw_mkdir(d, "a/b/e", verbose = FALSE)
		sib <- dir.exists(file.path(d, "a/b/e")) && dir.exists(file.path(d, "a/b/c"))
		dw_mkdir(d, "x\\y", verbose = FALSE)
		bs <- dir.exists(file.path(d, "x/y"))
		e <- tryCatch({dw_mkdir(file.path(d, "absent"), "z", verbose = FALSE); NULL}, error = identity)
		out_json(list(fresh_folder = !pre, created = made, returns_folder = identical(ret, paste0(d, "/a/b/c")),
		              second_run_ok = again, sibling_added = sib, backslashes_split = bs,
		              missing_parent_refused = !is.null(e),
		              missing_parent_envelope = !is.null(e) && is_envelope(e),
		              missing_parent_not_created = !dir.exists(file.path(d, "absent"))), id)
	},

	map_drive_dryrun = function(id) {
		# Dry runs and discover only: no drive is mapped or removed. The letter is
		# one with no drive behind it; C: is a local disk with no share behind it.
		d <- .cert_fresh(id)
		free <- ""
		for (l in c("q", "r", "t", "u", "v", "w", "x", "y", "p", "o", "n", "m", "l", "k", "j", "i", "h", "g")) {
			if (!dir.exists(paste0(l, ":/"))) { free <- l; break }
		}
		FREE <- paste0(toupper(free), ":")
		q <- function(...) dw_map_drive(..., verbose = FALSE)
		x <- q(letter = free, unc = "\\\\host\\share", dryrun = TRUE)
		c0 <- q(letter = "c", unc = "\\\\host\\share", dryrun = TRUE)
		cfg <- file.path(d, "map_drive_cfg.yml")
		writeLines(c("dw_mode: reviewer", sprintf('dwZDrive: "%s:/"', free), "dwZDriveUNC: '\\\\srv\\dwshare'"), cfg)
		g <- q(config = cfg, dryrun = TRUE)
		o <- q(config = cfg, letter = "c", dryrun = TRUE)
		cfg2 <- file.path(d, "map_drive_cfg2.yml")
		writeLines(c("dw_mode: reviewer", sprintf('dwZDrive: "%s:/"', free)), cfg2)
		e <- tryCatch({q(config = cfg2, dryrun = TRUE); NULL}, error = identity)
		dsc <- q(letter = "c", discover = TRUE)
		out_json(list(explicit_dryrun = x$status == "dryrun", explicit_letter_normalised = x$letter == FREE,
		              explicit_unc = x$unc == "\\\\host\\share",
		              local_disk_already_mapped = c0$status == "already-mapped", local_disk_letter = c0$letter == "C:",
		              config_dryrun = g$status == "dryrun", config_letter = g$letter == FREE,
		              config_unc = g$unc == "\\\\srv\\dwshare",
		              option_overrides_config = o$letter == "C:" && o$unc == "\\\\srv\\dwshare",
		              no_share_refused = !is.null(e), no_share_envelope = !is.null(e) && is_envelope(e),
		              discover_letter = dsc$letter == "C:", discover_local_disk_has_no_share = dsc$unc == ""), id)
	},

	publish_dry_run = function(id) {
		d <- .cert_fresh(id)
		p <- file.path(d, "artifact.csv")
		writeBin(charToRaw("a,b\n1,2\n"), p)
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		plain()
		on.exit(plain())
		r <- dw_publish(p, indicator = "IND_X", vintage = "2026-01", sector = "ws")
		b <- r$response_body
		checks <- list(
			missing_args = refused(dw_publish(p)),
			empty_arg = refused(dw_publish(p, indicator = "", vintage = "2026-01", sector = "ws")),
			vector_arg = refused(dw_publish(p, indicator = "IND_X", vintage = "2026-01", sector = c("ws", "nt"))),
			missing_file = refused(dw_publish(file.path(d, "absent.csv"), "IND_X", "2026-01", "ws")),
			folder = refused(dw_publish(d, "IND_X", "2026-01", "ws")),
			endpoint = refused(dw_publish(p, "IND_X", "2026-01", "ws", endpoint = "sdmx")),
			live = refused(dw_publish(p, "IND_X", "2026-01", "ws", dry_run = FALSE)))
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
		checks$reviewer <- refused(dw_publish(p, "IND_X", "2026-01", "ws"))
		out_json(list(
			names = I(names(r)), status = r$status, submission_id = r$submission_id,
			idempotent = r$idempotent, payload_names = I(names(b)),
			path_echoed = identical(b$path, p), indicator = b$indicator, vintage = b$vintage,
			sector = b$sector, endpoint = b$endpoint, sha256 = b$sha256, bytes = b$bytes,
			built_at_utc = grepl("^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z$", b$built_at),
			toolkit_is_version = identical(b$toolkit, dw_toolkit_version()),
			refusals = checks), id)
	},

	region_map = function(id) {
		d <- .cert_fresh(id)
		.cert_region_release(d, .cert_ref("c"), data.frame(
			is_latest = c(rep("True", 10), "False"),
			unicef_root_code = c(rep("AU_AFRICA", 4), rep("UNSDG_REGION_GLOBAL", 6), "UNSDG_REGION_GLOBAL"),
			unicef_aggregate_code = c("AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA", "AU_NORTHERN_AFRICA",
			                          "AU_EASTERN_AFRICA", "UNSDG_OCEANIA", "UNSDG_OCEANIA", "UNSDG_OCEANIA",
			                          "UNSDG_AUSTRALIANEWZEALAND", "UNSDG_AUSTRALIANEWZEALAND",
			                          "UNSDG_OCEANIA", "UNSDG_OCEANIA"),
			country_iso3 = c("DZA", "EGY", "", "KEN", "AUS", "NZL", "FJI", "AUS", "NZL", "FJI", "FRA"),
			native_aggregate_name = "",
			native_country_name = c("Algeria", "Egypt", "Sahrawi Republic", "Kenya", "Australia",
			                        "New Zealand", "Fiji", "AUSTRALIA (source B)", "New Zealand", "Fiji", "France"),
			unicef_country_name = c("Algeria", "Egypt", "", "Kenya", "Australia",
			                        "New Zealand", "", "", "New Zealand", "", "France"),
			stringsAsFactors = FALSE))
		.cert_region_release(d, .cert_ref("b"), data.frame(iso = "AAA", area = "R1", stringsAsFactors = FALSE))
		.cert_region_release(d, .cert_ref("d"), data.frame(
			is_latest = "True", unicef_root_code = "G", unicef_aggregate_code = "R1", country_iso3 = "AAA",
			native_aggregate_name = "", native_country_name = "", unicef_country_name = "",
			stringsAsFactors = FALSE), record = FALSE)
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		pairs <- function(m) I(paste(m$GROUP, m$REF_AREA))
		plain()
		old <- options(dw.grouping_ref = .cert_ref("c"))
		on.exit({options(old); set_state(dw_frozen_root = NULL); plain()})
		set_state(dw_mode = "reviewer", dw_frozen_root = file.path(d, "_frozen"))
		m <- dw_groupings(verbose = FALSE)
		out_json(list(
			columns = I(names(m)),
			pairs = pairs(m),
			groupings = I(unique(m$GROUPING)),
			derived = pairs(m[m$derived, ]),
			country_names = I(unique(paste0(m$REF_AREA, "=", m$REF_AREA_NAME))),
			as_released = pairs(dw_groupings(derive = FALSE, verbose = FALSE)),
			one_grouping = pairs(dw_groupings("AU_AFRICA", verbose = FALSE)),
			unknown_grouping = refused(dw_groupings("NO_SUCH_GROUPING", verbose = FALSE)),
			file_without_columns = refused(dw_groupings(ref = .cert_ref("b"), verbose = FALSE)),
			not_frozen_in_reviewer_mode = refused(dw_groupings(ref = .cert_ref("0"), verbose = FALSE)),
			file_without_provenance_record = refused(dw_groupings(ref = .cert_ref("d"), verbose = FALSE)),
			ref_not_a_full_commit_hash = refused(dw_groupings(ref = "main", verbose = FALSE))
		), id)
	},

	# Live: the toolkit's default release, fetched from GitHub into an empty
	# frozen-file store (outside reviewer mode, so dw_groupings() fetches it,
	# checks its SHA-256 and freezes it). Needs the network and read access to
	# the private release repository.
	region_map_live = function(id) {
		d <- .cert_fresh(id)
		plain()
		old <- options(dw.grouping_ref = NULL)
		on.exit({options(old); set_state(dw_frozen_root = NULL); plain()})
		set_state(dw_frozen_root = file.path(d, "_frozen"))
		m <- as.data.frame(dw_groupings(verbose = FALSE))
		frozen <- file.path(d, "_frozen", "raw.githubusercontent.com", "unicef-drp",
		                    "Country-and-Region-Metadata-API-DB", .DW_GROUPING_REF, "country_region.csv")
		if (!file.exists(frozen))
			stop("region_map_live: dw_groupings() returned without freezing the release at ", frozen)
		m$derived <- as.integer(m$derived)
		out_csv(m[, c("GROUPING", "GROUP", "GROUP_NAME", "REF_AREA", "REF_AREA_NAME", "derived")], id)
	},

	# The fetch checks the file against its commit (#528), without the
	# network: the download and GitHub's answer for the file's git blob id
	# are stand-ins, and one made-up commit is recorded for the session.
	region_fetch_commit_check = function(id) {
		d <- .cert_fresh(id)
		bytes <- charToRaw(paste0(
			"is_latest,unicef_root_code,unicef_aggregate_code,country_iso3,native_aggregate_name,native_country_name,unicef_country_name\n",
			"True,G,R1,AAA,,,\n", "True,G,R1,BBB,,,\n"))
		answer <- NULL
		releases <- .DW_GROUPING_RELEASES
		releases[[.cert_ref("7")]] <- list(
			date = "2026-01-01", sha256 = "996f804053e71f56d8d62b673efccd4bd41ce6bb822781da66b109974d9c533e")
		testthat::local_mocked_bindings(
			.DW_GROUPING_RELEASES = releases,
			.dw_grouping_download = function(ref, dest) {
				writeBin(bytes, dest)
				TRUE
			},
			.dw_grouping_remote_blob = function(ref) answer,
			.package = "csotoolkit")
		plain()
		old <- options(dw.grouping_ref = NULL)
		# add = TRUE keeps the stand-ins' own clean-up, which a plain on.exit()
		# would replace, leaving them in place for the cases run after this one.
		on.exit({options(old); set_state(dw_frozen_root = NULL); plain()}, add = TRUE)
		set_state(dw_mode = "producer", dw_frozen_root = file.path(d, "_frozen"))
		fetch <- function(ref, remote) {
			answer <<- remote
			path <- file.path(d, "_frozen", "raw.githubusercontent.com", "unicef-drp",
			                  "Country-and-Region-Metadata-API-DB", ref, "country_region.csv")
			e <- tryCatch({dw_groupings(ref = ref, verbose = FALSE); NULL}, error = identity)
			prov <- paste0(path, ".provenance.json")
			blob <- if (file.exists(prov)) jsonlite::fromJSON(prov)$git_blob else NULL
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e),
			     frozen = file.exists(path), git_blob = if (is.null(blob)) "" else blob)
		}
		out_json(list(
			blob_matches = fetch(.cert_ref("9"), "0c23cfa0c356dc487f36b17370172c1795663f4b"),
			blob_differs = fetch(.cert_ref("8"), strrep("0", 40)),
			no_blob_recorded_release = fetch(.cert_ref("7"), NULL),
			no_blob_other_commit = fetch(.cert_ref("6"), NULL)
		), id)
	},

	regions_append = function(id) {
		d <- .cert_fresh(id)
		dir.create(file.path(d, "_apis", "csv"), recursive = TRUE)
		file.copy(fx("un_population_total.csv"), file.path(d, "_apis", "csv", "un_population_total.csv"))
		# A synthetic region release, frozen where dw_groupings() reads it.
		release <- function(ref, frame) .cert_region_release(d, ref, frame)
		release(.cert_ref("c"), data.frame(
			is_latest = "True", unicef_root_code = "G", unicef_aggregate_code = c("R1", "R1", "R2", ""),
			country_iso3 = c("AAA", "BBB", "CCC", "EEE"), native_aggregate_name = "", native_country_name = "",
			unicef_country_name = "", stringsAsFactors = FALSE))
		release(.cert_ref("b"), data.frame(iso = "AAA", area = "R1", stringsAsFactors = FALSE))
		x <- data.frame(INDICATOR = "X", TIME_PERIOD = 2020L, REF_AREA = c("AAA", "BBB", "CCC", "DDD"),
		                value = c(10, 20, 30, 40), w = c(1, 3, 2, 5), stringsAsFactors = FALSE)
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		regional <- function(out) {
			r <- out[!out$REF_AREA %in% x$REF_AREA, , drop = FALSE]
			r <- r[order(r$REF_AREA), , drop = FALSE]
			list(areas = I(r$REF_AREA), value = I(r$value))
		}
		plain()
		old <- options(dw.grouping_ref = .cert_ref("c"))
		on.exit({options(old)
		         set_state(teamsRawDataCanonical = NULL, teamsRawData = NULL, dw_frozen_root = NULL); plain()})
		set_state(teamsRawDataCanonical = d, teamsRawData = d, dw_mode = "reviewer", dw_apis_allowed = FALSE,
		          dw_frozen_root = file.path(d, "_frozen"))
		warned <- NULL
		by_w <- withCallingHandlers(dw_aggregate_groupings(x, value = "value", weight = "w"),
		                            warning = function(w) {warned <<- conditionMessage(w); invokeRestart("muffleWarning")})
		# 2021: AAA has 110 and BBB 55. 2025 is a projection, which the call has
		# to ask for; a series over both asks for both.
		# Unequal weights, so an unweighted mean (15) would not pass.
		note <- function() {
			w <- dw_warnings(clear = TRUE)
			w$message[w$code == "POP_OPTIONS"]
		}
		note()
		by_pop <- suppressWarnings(dw_aggregate_groupings(transform(x, TIME_PERIOD = 2021L), value = "value"))
		note_2021 <- note()
		late <- function(...) regional(suppressWarnings(dw_aggregate_groupings(transform(x, TIME_PERIOD = 2025L), value = "value", ...)))
		by_2025 <- late(pop_type = "projection"); note_2025 <- note()
		by_series <- regional(suppressWarnings(dw_aggregate_groupings(
			rbind(transform(x, TIME_PERIOD = 2023L), transform(x, TIME_PERIOD = 2025L)),
			value = "value", by = "INDICATOR", pop_type = c("estimate", "projection"))))
		note_series <- note()
		out_json(list(
			population_2025 = by_2025,
			population_series = by_series,
			projection_not_asked_for = refused(late()),
			estimate_not_asked_for = refused(dw_aggregate_groupings(transform(x, TIME_PERIOD = 2021L), value = "value", pop_type = "projection")),
			notes = list(`2021` = note_2021, `2025` = note_2025, series = note_series),
			weight_column = regional(by_w),
			population = regional(by_pop),
			rows = nrow(by_w),
			country_rows_kept = identical(as.data.frame(by_w[seq_len(nrow(x)), names(x)]), x),
			columns_include_input = all(names(x) %in% names(by_w)),
			unmapped_warning_envelope = !is.null(warned) && grepl("^\\[cso_toolkit\\.dw_aggregate_groupings\\]", warned),
			unmapped_warning_names_ddd = !is.null(warned) && grepl("DDD", warned, fixed = TRUE),
			missing_column = refused(dw_aggregate_groupings(x[, c("REF_AREA", "value")], value = "value")),
			reserved_value_name = refused(dw_aggregate_groupings(transform(x, Aggregate = value), value = "Aggregate", weight = "w")),
			missing_weight_column = refused(dw_aggregate_groupings(x, value = "value", weight = "absent")),
			release_without_columns = refused(dw_aggregate_groupings(x, value = "value", weight = "w", ref = .cert_ref("b"))),
			one_grouping = regional(suppressWarnings(dw_aggregate_groupings(x, value = "value", weight = "w", groupings = "G")))
		), id)
	},

	regions_not_a_frame = function(id) {
		.cert_fresh(id)
		e <- tryCatch({dw_aggregate_groupings(list(a = 1), value = "value"); NULL}, error = identity)
		out_json(list(not_a_frame = list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))), id)
	},

	removed_names_scan = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		inp <- case$input
		# Outside any repository (the work folder may be in one): a new git
		# repository, and a plain folder.
		base <- tempfile("cert_scan_")
		on.exit(unlink(base, recursive = TRUE, force = TRUE))
		write_files <- function(root) for (rel in names(inp$files)) {
			p <- file.path(root, rel)
			dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(enc2utf8(inp$files[[rel]])), p)
		}
		g <- file.path(base, "git")
		plain <- file.path(base, "plain")
		write_files(g)
		write_files(plain)
		system2("git", c("-C", shQuote(g), "init", "--quiet"), stdout = FALSE, stderr = FALSE)
		scan <- function(root, from = inp$from, to = inp$to)
			.cso_removed_calls(root, inp$removed, from, to, as.character(unlist(inp$exclude)))
		rc <- scan(g)
		past <- scan(g, from = inp$to)
		tag <- .cso_tag(inp$to)
		out_json(list(
			calls = rc$calls,
			own = rc$own,
			outside_git_files = I(sort(unique(scan(plain)$calls$file), method = "radix")),
			already_past_count = nrow(past$calls),
			before_removal_count = nrow(scan(g, to = "v0.19.9")$calls),
			not_a_version_count = nrow(scan(g, from = "inrepo")$calls),
			later_release_new = I(setdiff(scan(g, to = "v0.21.0")$calls$old, rc$calls$old)),
			body = I(.cso_removed_body(rc, tag)),
			body_no_calls = I(.cso_removed_body(past, tag)),
			body_no_list = I(.cso_removed_body(NULL, tag))
		), id)
	},

	project_scaffold = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		d <- .cert_fresh(id)
		restore <- .cert_user()
		on.exit({restore(); plain()})
		plain()
		cl <- .cert_toolkit_clone(case, d)
		rows <- list()
		for (k in list(c("research", "create_research_project"),
		               c("official-stats", "create_official_stats_project"))) {
			root <- file.path(d, k[[1]], "certproj")
			res <- get(k[[2]])(root, collaboration = "multi-producer", members = c("ann", "bob"),
			                   title = "A Title", vendor = TRUE, toolkit_source = cl, workflows = TRUE,
			                   verbose = FALSE)
			rows[[length(rows) + 1]] <- data.frame(
				kind = k[[1]], path = res$path, status = res$status,
				sha256 = vapply(file.path(root, res$path),
				                function(p) digest::digest(file = p, algo = "sha256"), character(1)),
				stringsAsFactors = FALSE, row.names = NULL)
		}
		out_csv(do.call(rbind, rows), id)
	},

	project_scaffold_guards = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		d <- .cert_fresh(id)
		restore <- .cert_user()
		on.exit({restore(); plain()})
		plain()
		cl <- .cert_toolkit_clone(case, d)
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		no_files <- function(p) !dir.exists(p) || !length(list.files(p, recursive = TRUE, all.files = TRUE))
		f <- function(...) create_research_project(..., verbose = FALSE)
		root <- file.path(d, "certproj")
		no_model <- refused(f(root))
		bad_model <- refused(f(root, collaboration = "solo"))
		nothing_written <- no_files(root)
		first <- f(root, collaboration = "single-producer")
		second <- f(root, collaboration = "single-producer")
		writeBin(charToRaw("# edited by hand\n"), file.path(root, "README.md"))
		file.remove(file.path(root, "CONTRIBUTING.md"))
		conflict <- refused(f(root, collaboration = "single-producer"))
		stopped_before_writing <- !file.exists(file.path(root, "CONTRIBUTING.md"))
		over <- f(root, collaboration = "single-producer", overwrite = TRUE)
		st <- stats::setNames(over$status, over$path)
		o <- function(...) create_official_stats_project(..., verbose = FALSE)
		dir.create(file.path(d, "not_a_clone"))
		no_clone <- refused(o(file.path(d, "oc1"), collaboration = "single-producer", vendor = TRUE,
		                      toolkit_source = file.path(d, "not_a_clone")))
		no_tag <- refused(o(file.path(d, "oc2"), collaboration = "single-producer", vendor = TRUE,
		                    toolkit_source = cl, toolkit_version = "v0.0.1"))
		others <- st[!names(st) %in% c("README.md", "CONTRIBUTING.md")]
		out_json(list(
			no_model_refused = no_model$refused, no_model_envelope = no_model$envelope,
			bad_model_refused = bad_model$refused, bad_model_envelope = bad_model$envelope,
			refusals_wrote_nothing = nothing_written,
			first_all_written = identical(unique(first$status), "written"),
			second_all_unchanged = identical(unique(second$status), "unchanged"),
			same_files_both_runs = identical(first$path, second$path),
			conflict_refused = conflict$refused, conflict_envelope = conflict$envelope,
			conflict_stopped_before_writing = stopped_before_writing,
			overwrite_readme = unname(st["README.md"]),
			overwrite_contributing = unname(st["CONTRIBUTING.md"]),
			overwrite_others_unchanged = identical(unique(unname(others)), "unchanged"),
			vendor_not_a_clone_refused = no_clone$refused, vendor_not_a_clone_envelope = no_clone$envelope,
			vendor_no_tag_refused = no_tag$refused, vendor_no_tag_envelope = no_tag$envelope,
			vendor_refusals_wrote_nothing = no_files(file.path(d, "oc1")) && no_files(file.path(d, "oc2"))
		), id)
	},

	sector_scripts = function(id) {
		d <- .cert_fresh(id)
		plain()
		info <- function(path, under, name) {
			p <- normalizePath(path, winslash = "/")
			text <- paste(readLines(p, encoding = "UTF-8", warn = FALSE), collapse = "\n")
			calls <- regmatches(text, gregexpr("(?:file\\.path|Path)\\(projectFolder, ([^)]*)\\)", text,
			                                   perl = TRUE))[[1]]
			parts <- function(call) {
				q <- regmatches(call, gregexpr("[\"']([^\"']*)[\"']", call, perl = TRUE))[[1]]
				I(gsub("^[\"']|[\"']$", "", q))
			}
			rel <- substring(p, nchar(normalizePath(under, winslash = "/")) + 2)
			list(path = sub("\\.[^./]+$", "", rel), exists = file.exists(p),
			     input = if (length(calls)) parts(calls[[1]]) else NULL,
			     output = if (length(calls) > 1) parts(calls[[2]]) else NULL,
			     names_sector = grepl(paste0(name, " Run Script"), text, fixed = TRUE),
			     parses = !inherits(tryCatch(parse(text = text), error = identity), "error"))
		}
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		dw <- create_dw_sector_script("Water and Sanitation", "ws", project_root = file.path(d, "dw"),
		                              verbose = FALSE)
		first <- info(dw, file.path(d, "dw"), "Water and Sanitation")
		again <- refused(create_dw_sector_script("Water and Sanitation", "ws",
		                                         project_root = file.path(d, "dw"), verbose = FALSE))
		# A hand edit, so the checks below prove overwrite = TRUE rewrote the script.
		writeBin(charToRaw("# edited by hand\n"), dw)
		over <- create_dw_sector_script("Water and Sanitation", "ws", project_root = file.path(d, "dw"),
		                                overwrite = TRUE, verbose = FALSE)
		gen <- dw_create_sector_script("Nutrition", "nt", base_dir = file.path(d, "gen"), verbose = FALSE)
		custom <- dw_create_sector_script("Nutrition", "nt", base_dir = file.path(d, "custom"),
		                               input_subpath = c("in", "raw"), output_subpath = "out",
		                               verbose = FALSE)
		out_json(list(dw = first,
		              exists_refused = again$refused, exists_envelope = again$envelope,
		              overwrite_same_path = identical(normalizePath(over), normalizePath(dw)),
		              overwritten = info(over, file.path(d, "dw"), "Water and Sanitation"),
		              overwrite_replaced_the_edit = !any(grepl("# edited by hand",
		                                                       readLines(over, warn = FALSE), fixed = TRUE)),
		              generic = info(gen, file.path(d, "gen"), "Nutrition"),
		              custom = info(custom, file.path(d, "custom"), "Nutrition")), id)
	},

	script_rules = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		d <- normalizePath(d, winslash = "/")
		for (rel in names(case$scripts$r)) {
			p <- file.path(d, rel)
			dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(paste0(paste(unlist(case$scripts$r[[rel]]), collapse = "\n"), "\n")), p)
		}
		neutral <- stats::setNames(names(case$rules), vapply(case$rules, function(x) x$r, character(1)))
		custom <- list(case$custom_rule, case$custom_rule_raw)
		rows <- function(df) {
			if (!nrow(df)) return(I(list()))
			rel <- substring(normalizePath(df$file, winslash = "/"), nchar(d) + 2)   # under d/
			rel <- sub("\\.[^./]+$", "", rel)          # bad.R and bad.py are both "bad"
			rule <- ifelse(df$rule %in% names(neutral), neutral[df$rule], paste0("unmapped:", df$rule))
			o <- order(rel, df$line, rule)
			I(lapply(o, function(i) list(rel[i], as.integer(df$line[i]), unname(rule[i]), df$family[i])))
		}
		drop_file <- function(r) I(lapply(r, function(x) x[-1]))
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		every <- dw_test_scripts(d, verbose = FALSE)
		style <- dw_test_scripts(file.path(d, "style"), custom_rules = custom, error_on_violation = TRUE,
		                      verbose = FALSE)
		fail <- refused(dw_test_scripts(d, error_on_violation = TRUE, verbose = FALSE))
		msg <- tryCatch({dw_test_scripts(d, custom_rules = custom, error_on_violation = TRUE, verbose = FALSE); ""},
		                error = conditionMessage)
		counts <- regmatches(msg, regexec("([0-9]+) io/api violation\\(s\\) across ([0-9]+) file\\(s\\)", msg))[[1]][-1]
		miss <- refused(dw_test_scripts(file.path(d, "absent"), verbose = FALSE))
		clean <- dw_test_scripts(file.path(d, "clean.R"), verbose = FALSE)
		out_json(list(
			all = rows(every),
			not_recursive = rows(dw_test_scripts(d, recursive = FALSE, verbose = FALSE)),
			one_file = drop_file(rows(dw_test_scripts(file.path(d, "sub", "other.R"), verbose = FALSE))),
			custom = drop_file(rows(dw_test_scripts(file.path(d, "bad.R"), custom_rules = custom,
			                                     verbose = FALSE))),
			# error_on_violation = TRUE, but a style rule never fails the audit
			style_only_passes = rows(style),
			audit_fails = fail$refused, audit_fails_envelope = fail$envelope,
			audit_counts = I(as.integer(counts)),
			missing_refused = miss$refused, missing_envelope = miss$envelope,
			clean_rows = nrow(clean), columns = I(names(clean))), id)
	},

	markdown_report = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		src <- file.path(d, "in"); out <- file.path(d, "out")
		dir.create(src, recursive = TRUE)
		dir.create(out)
		file.copy(fx("report_input.csv"), file.path(src, "report_input.csv"))
		writeBin(charToRaw("k,v\nx,1\n"), file.path(src, "second.csv"))
		writeBin(charToRaw("not a csv\n"), file.path(src, "notes.txt"))
		cols <- list("REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE")
		do.call(dw_process_all_csv_files, c(list(src), cols, list(output_path = out, verbose = FALSE)))
		e <- tryCatch({do.call(dw_generate_markdown_report,
		                       c(list(file.path(src, "absent.csv")), cols,
		                         list(output_path = out, verbose = FALSE))); NULL},
		              error = identity)
		rep <- md_report(file.path(out, "report_input.md"))
		sec <- md_report(file.path(out, "second.md"))
		out_json(list(reports = I(sort(list.files(out))), report = rep,
		              second = list(preamble = sec$preamble, headings = sec$headings,
		                            variables = sec$variables),
		              missing_refused = !is.null(e), missing_envelope = !is.null(e) && is_envelope(e)), id)
	},

	markdown_report_noise = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		file.copy(fx("report_noise.csv"), file.path(d, "report_noise.csv"))
		dw_generate_markdown_report(file.path(d, "report_noise.csv"), "REF_AREA", "TIME_PERIOD",
		                         "INDICATOR", "OBS_VALUE", output_path = d, verbose = FALSE)
		rep <- md_report(file.path(d, "report_noise.md"))
		out_json(list(variable_rows = rep$variable_rows, summaries = rep$summaries), id)
	},

	vendor_update_path = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		d <- normalizePath(d, winslash = "/")
		old <- Sys.getenv(c("USERNAME", "USER", "CSO_TOOLKIT_ROOT"), unset = NA)
		Sys.setenv(USERNAME = "certify", USER = "certify")
		Sys.unsetenv("CSO_TOOLKIT_ROOT")
		on.exit({
			for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k]))
			set_state(dwFunct = NULL)
			plain()
		})
		plain()
		set_state(dw_apis_allowed = TRUE)
		git <- function(dir, ...) {
			out <- suppressWarnings(system2("git", c("-C", shQuote(dir), "-c", "user.name=certify",
			                                         "-c", "user.email=certify@example.org",
			                                         "-c", "core.autocrlf=false", "-c", "tag.gpgsign=false",
			                                         "-c", "commit.gpgsign=false", ...),
			                                stdout = TRUE, stderr = TRUE))
			if (!is.null(attr(out, "status"))) stop("git ", paste(c(...), collapse = " "), ": ",
			                                        paste(out, collapse = "\n"))
			paste(out, collapse = "\n")
		}
		put <- function(dir, rel, text) {
			p <- file.path(dir, rel)
			dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(enc2utf8(text)), p)
		}
		up <- file.path(d, "upstream")
		dir.create(up)
		git(up, "init", "--quiet")
		for (step in case$upstream) {
			for (rel in names(step$write)) put(up, rel, step$write[[rel]])
			for (rel in unlist(step$delete)) file.remove(file.path(up, rel))
			git(up, "add", "-A")
			git(up, "commit", "--quiet", "-m", step$tag)
			if (isTRUE(step$annotated)) git(up, "tag", "-a", step$tag, "-m", step$tag) else git(up, "tag", step$tag)
		}
		tags <- vapply(case$upstream, function(s) git(up, "rev-list", "-n", "1", s$tag), character(1))
		names(tags) <- vapply(case$upstream, function(s) s$tag, character(1))
		consumer <- function(name) {
			cc <- case$consumer
			fd <- file.path(d, name, "00_functions")
			dir.create(fd, recursive = TRUE)
			sha <- tags[[cc$from_tag]]
			for (f in unlist(cc$files)) {
				src <- paste0(if (endsWith(f, ".py")) "python/src/" else "r/R/", f)
				writeBin(.cso_git_blob(up, sha, src), file.path(fd, f))
			}
			for (f in names(cc$edited)) put(fd, f, cc$edited[[f]])
			put(fd, ".toolkit_manifest.yml", cc$manifest)
			git(dirname(fd), "init", "--quiet")
			git(dirname(fd), "add", "-A")
			git(dirname(fd), "commit", "--quiet", "-m", "vendor")
			set_state(dwFunct = fd)
			fd
		}
		frame <- function(df, col = "status") as.list(stats::setNames(df[[col]], df$file))
		bytes <- function(p) readBin(p, "raw", file.size(p))
		snap <- function(fd) {
			fs <- sort(list.files(fd, all.files = TRUE, no.. = TRUE))
			stats::setNames(lapply(file.path(fd, fs), bytes), fs)
		}
		hashes <- function(fd) {
			fs <- setdiff(sort(list.files(fd, all.files = TRUE, no.. = TRUE)), ".toolkit_manifest.yml")
			as.list(stats::setNames(vapply(file.path(fd, fs), function(p) digest::digest(file = p, algo = "sha256"),
			                               character(1)), fs))
		}
		manifest <- function(fd, tag) {
			p <- file.path(fd, ".toolkit_manifest.yml")
			ln <- strsplit(rawToChar(bytes(p)), "\n", fixed = TRUE)[[1]]
			ln[ln == sprintf('pulled_commit: "%s"', tags[[tag]])] <- 'pulled_commit: "<the tag\'s commit>"'
			ln[ln == sprintf('pulled_date: "%s"', format(Sys.Date(), "%Y-%m-%d"))] <- 'pulled_date: "<today>"'
			ln
		}
		warned <- function(expr) {
			w <- character(0)
			r <- withCallingHandlers(expr, warning = function(c) {
				w <<- c(w, conditionMessage(c))
				invokeRestart("muffleWarning")
			})
			list(value = r, warnings = w)
		}
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}

		res <- list()
		# --- diff ------------------------------------------------------------
		c1 <- consumer("c1")
		df <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
		res$diff_status <- frame(df)
		res$diff_target_version <- attr(df, "target_version")
		res$diff_target_commit_is_tag <- identical(attr(df, "target_commit"), tags[["v0.2.0"]])
		res$diff_pulled_version <- attr(df, "pulled_version")
		res$diff_sha256_target <- frame(df, "sha256_target")
		res$diff_sha256_local_missing <- I(df$file[is.na(df$sha256_local)])
		res$diff_latest_tag <- attr(cso_toolkit_diff(toolkit_source = up, verbose = FALSE), "target_version")
		res$diff_bare_version_tag <- attr(cso_toolkit_diff("0.2.0", toolkit_source = up, verbose = FALSE),
		                                  "target_version")
		before <- snap(c1)
		dry <- warned(cso_toolkit_pull("v0.2.0", dry_run = TRUE, toolkit_source = up, verbose = FALSE))
		res$dry_run_action <- frame(dry$value, "action")
		res$dry_run_wrote_nothing <- identical(snap(c1), before)
		res$dry_run_warns_kept <- any(grepl("gone.R", dry$warnings, fixed = TRUE))
		writeBin(charToRaw("# c at v0.1.0\r\n"), file.path(c1, "c.R"))
		res$crlf_only_is_unchanged <- frame(cso_toolkit_diff("v0.2.0", toolkit_source = up,
		                                                     verbose = FALSE))[["c.R"]]
		# --- pull --------------------------------------------------------------
		c2 <- consumer("c2")
		pull <- warned(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
		res$pull_action <- frame(pull$value, "action")
		kept <- pull$warnings[grepl("kept as vendored", pull$warnings, fixed = TRUE)]
		res$pull_warning_kept <- I(vapply(strsplit(kept, "\n", fixed = TRUE), `[`, character(1), 1))
		res$pull_hashes <- hashes(c2)
		res$pull_no_temp_files <- !length(list.files(c2, pattern = "\\.cso_tmp$", all.files = TRUE))
		res$pull_manifest <- I(manifest(c2, "v0.2.0"))
		git(dirname(c2), "add", "-A")
		git(dirname(c2), "commit", "--quiet", "-m", "v0.2.0")
		warned(cso_toolkit_pull("v0.10.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
		git(dirname(c2), "add", "-A")
		git(dirname(c2), "commit", "--quiet", "-m", "v0.10.0")
		down <- refused(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
		res$downgrade_refused <- down$refused
		res$downgrade_envelope <- down$envelope
		res$sync_up_to_date_is_null <- is.null(cso_toolkit_sync(toolkit_source = up, verbose = FALSE))
		back <- warned(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up,
		                                allow_downgrade = TRUE, verbose = FALSE))
		res$downgrade_allowed_action <- frame(back$value, "action")
		res$downgrade_allowed_a <- rawToChar(bytes(file.path(c2, "a.R")))
		# --- refusals ------------------------------------------------------------
		c3 <- consumer("c3")
		a_before <- bytes(file.path(c3, "a.R"))
		put(c3, "c.R", "# c, uncommitted edit\n")
		dirty <- refused(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
		res$dirty_refused <- dirty$refused
		res$dirty_envelope <- dirty$envelope
		res$dirty_wrote_nothing <- identical(bytes(file.path(c3, "a.R")), a_before)
		git(dirname(c3), "checkout", "--quiet", "--", ".")
		miss <- refused(cso_toolkit_pull("v9.9.9", confirm = FALSE, toolkit_source = up, verbose = FALSE))
		res$missing_tag_refused <- miss$refused
		res$missing_tag_envelope <- miss$envelope
		conf <- refused(cso_toolkit_pull("v0.2.0", toolkit_source = up, verbose = FALSE))
		res$confirm_noninteractive_refused <- conf$refused
		res$confirm_noninteractive_envelope <- conf$envelope
		res$confirm_noninteractive_wrote_nothing <- identical(bytes(file.path(c3, "a.R")), a_before)
		# --- sync: release notes ----------------------------------------------------
		consumer("c4")
		sy <- warned(cso_toolkit_sync(dry_run = TRUE, toolkit_source = up, verbose = FALSE))$value
		res$sync_target_version <- attr(sy, "target_version")
		res$sync_action <- frame(sy, "action")
		res$sync_news <- I(attr(sy, "news"))
		# --- reviewer mode -------------------------------------------------------------
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
		rp <- refused(cso_toolkit_pull("v0.2.0", toolkit_source = up, verbose = FALSE))
		rs <- refused(cso_toolkit_sync(toolkit_source = up, verbose = FALSE))
		rd <- refused(cso_toolkit_diff("v0.2.0", verbose = FALSE))
		res$reviewer_pull_refused <- rp$refused
		res$reviewer_pull_envelope <- rp$envelope
		res$reviewer_sync_refused <- rs$refused
		res$reviewer_sync_envelope <- rs$envelope
		res$reviewer_diff_github_refused <- rd$refused
		res$reviewer_diff_github_envelope <- rd$envelope
		res$reviewer_diff_local_rows <- nrow(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE))
		out_json(res, id)
	},

	vendor_update_command = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		d <- normalizePath(d, winslash = "/")
		old <- Sys.getenv(c("USERNAME", "USER", "CSO_TOOLKIT_ROOT"), unset = NA)
		Sys.setenv(USERNAME = "certify", USER = "certify")
		Sys.unsetenv("CSO_TOOLKIT_ROOT")
		on.exit({
			for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k]))
			set_state(dwFunct = NULL)
			plain()
		})
		plain()
		set_state(dw_apis_allowed = TRUE)
		git <- function(dir, ...) {
			out <- suppressWarnings(system2("git", c("-C", shQuote(dir), "-c", "user.name=certify",
			                                         "-c", "user.email=certify@example.org",
			                                         "-c", "core.autocrlf=false", "-c", "tag.gpgsign=false",
			                                         "-c", "commit.gpgsign=false", ...),
			                                stdout = TRUE, stderr = TRUE))
			if (!is.null(attr(out, "status"))) stop("git ", paste(c(...), collapse = " "), ": ",
			                                        paste(out, collapse = "\n"))
			paste(out, collapse = "\n")
		}
		put <- function(dir, rel, text) {
			p <- file.path(dir, rel)
			dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(enc2utf8(text)), p)
		}
		bytes <- function(p) readBin(p, "raw", file.size(p))
		up <- file.path(d, "upstream")
		dir.create(up)
		git(up, "init", "--quiet")
		for (step in case$upstream) {
			for (rel in names(step$write)) put(up, rel, step$write[[rel]])
			for (rel in unlist(step$delete)) file.remove(file.path(up, rel))
			git(up, "add", "-A")
			git(up, "commit", "--quiet", "-m", step$tag)
			if (isTRUE(step$annotated)) git(up, "tag", "-a", step$tag, "-m", step$tag) else git(up, "tag", step$tag)
		}
		tag_sha <- git(up, "rev-list", "-n", "1", "v0.2.0")
		repo_of <- function(name) {
			cc <- case$consumer
			fd <- file.path(d, name, "00_functions")
			dir.create(fd, recursive = TRUE)
			sha <- git(up, "rev-list", "-n", "1", cc$from_tag)
			for (f in unlist(cc$files)) {
				src <- paste0(if (endsWith(f, ".py")) "python/src/" else "r/R/", f)
				writeBin(.cso_git_blob(up, sha, src), file.path(fd, f))
			}
			for (f in names(cc$edited)) put(fd, f, cc$edited[[f]])
			put(fd, ".toolkit_manifest.yml", cc$manifest)
			r <- dirname(fd)
			git(r, "init", "--quiet")
			git(r, "add", "-A")
			git(r, "commit", "--quiet", "-m", "vendor")
			put(r, "README.md", cc$readme)
			git(r, "branch", "-M", "main")
			for (kv in list(c("user.name", "certify"), c("user.email", "certify@example.org"),
			                c("core.autocrlf", "false"), c("commit.gpgsign", "false"))) {
				git(r, "config", kv[1], kv[2])
			}
			git(r, "add", "-A")
			git(r, "commit", "--quiet", "-m", "readme")
			set_state(dwFunct = fd)
			fd
		}
		norm <- function(text, fd) {
			text <- gsub(tag_sha, "<the tag's commit>", text, fixed = TRUE)
			text <- gsub(substr(tag_sha, 1, 7), "<sha7>", text, fixed = TRUE)
			text <- gsub(git(dirname(fd), "rev-parse", "--absolute-git-dir"), "<git-dir>", text, fixed = TRUE)
			text <- gsub(git(dirname(fd), "rev-parse", "--show-toplevel"), "<repo>", text, fixed = TRUE)
			text <- gsub(sprintf('pulled_date: "%s"', format(Sys.Date(), "%Y-%m-%d")), 'pulled_date: "<today>"',
			             text, fixed = TRUE)
			strsplit(text, "\n", fixed = TRUE)[[1]]   # drops one trailing empty field, as the Python driver does
		}
		snap <- function(fd) {
			fs <- sort(list.files(fd, all.files = TRUE, no.. = TRUE))
			stats::setNames(lapply(file.path(fd, fs), bytes), fs)
		}
		heads <- function(fd) sort(strsplit(git(dirname(fd), "for-each-ref", "--format=%(refname:short)",
		                                        "refs/heads"), "\n", fixed = TRUE)[[1]])
		quiet <- function(expr) suppressWarnings(expr)
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}

		res <- list()
		# --- the update, end to end ----------------------------------------------------
		c1 <- repo_of("c1")
		main <- git(dirname(c1), "rev-parse", "HEAD")
		u <- quiet(cso_toolkit_update("v0.2.0", add = "n.R", test_command = c("git", "--version"),
		                              toolkit_source = up, verbose = FALSE))
		res$update_branch <- git(dirname(c1), "symbolic-ref", "--short", "HEAD")
		res$update_base <- u$base
		res$update_main_untouched <- identical(git(dirname(c1), "rev-parse", "main"), main)
		res$update_one_commit_on_main <- identical(git(dirname(c1), "rev-parse", "HEAD~1"), main)
		res$update_commit_is_head <- identical(u$commit, git(dirname(c1), "rev-parse", "HEAD"))
		res$update_message <- I(norm(paste0(sub("\n+$", "", git(dirname(c1), "log", "-1", "--format=%B")), "\n"), c1))
		res$update_message_is_returned <- identical(norm(u$message, c1), as.character(res$update_message))
		res$update_changed <- I(sort(strsplit(git(dirname(c1), "show", "--name-status", "--format=", "HEAD"),
		                                      "\n", fixed = TRUE)[[1]], method = "radix"))
		res$update_clean_after <- !nzchar(git(dirname(c1), "status", "--porcelain"))
		fs <- setdiff(sort(list.files(c1, all.files = TRUE, no.. = TRUE), method = "radix"), ".toolkit_manifest.yml")
		res$update_hashes <- as.list(stats::setNames(vapply(file.path(c1, fs), function(p)
			digest::digest(file = p, algo = "sha256"), character(1)), fs))
		res$update_manifest <- I(norm(rawToChar(bytes(file.path(c1, ".toolkit_manifest.yml"))), c1))
		res$update_lists <- lapply(u[c("updated", "added", "dropped", "skipped", "kept", "not_taken")], I)
		res$update_tests <- u$tests
		res$update_pr_body <- I(norm(rawToChar(bytes(u$pr_body_file)), c1))
		res$update_commands <- I(vapply(u$commands, function(x) norm(x, c1)[1], character(1), USE.NAMES = FALSE))
		# --- dry run: a plan, no writes, what would stop a real run --------------------------
		c2 <- repo_of("c2")
		put(c2, "c.R", "# c, uncommitted\n")
		before <- snap(c2)
		dry <- quiet(cso_toolkit_update("v0.2.0", add = "n.R", dry_run = TRUE, toolkit_source = up,
		                                verbose = FALSE))
		res$dry_run_action <- as.list(stats::setNames(dry$files$action, dry$files$file))
		res$dry_run_problems <- I(vapply(dry$problems, function(x) norm(x, c2)[1], character(1), USE.NAMES = FALSE))
		res$dry_run_wrote_nothing <- identical(snap(c2), before)
		res$dry_run_no_branch <- identical(heads(c2), "main")
		res$dry_run_news_first <- dry$news[1]
		# --- a failing test stops before the commit ------------------------------------------
		c3 <- repo_of("c3")
		h3 <- git(dirname(c3), "rev-parse", "HEAD")
		t <- refused(quiet(cso_toolkit_update("v0.2.0", test_command = c("git", "no-such-subcommand"),
		                                      toolkit_source = up, verbose = FALSE)))
		res$tests_fail_refused <- t$refused
		res$tests_fail_envelope <- t$envelope
		res$tests_fail_no_commit <- identical(git(dirname(c3), "rev-parse", "HEAD"), h3)
		res$tests_fail_branch_kept <- identical(heads(c3), c("chore/vendor-cso-toolkit-v0.2.0", "main"))
		# --- refusals: nothing written, no commit ---------------------------------------------
		c4 <- repo_of("c4")
		refusal <- function(expr) {
			b4 <- snap(c4)
			h4 <- git(dirname(c4), "rev-parse", "HEAD")
			r <- refused(expr)
			list(r$refused, r$envelope, identical(snap(c4), b4) && identical(git(dirname(c4), "rev-parse", "HEAD"), h4))
		}
		upd <- function(..., test_command = FALSE) cso_toolkit_update(..., test_command = test_command,
		                                                              toolkit_source = up, verbose = FALSE)
		ref <- list()
		set_state(dw_apis_allowed = FALSE)
		ref$reviewer <- refusal(upd("v0.2.0"))
		set_state(dw_apis_allowed = TRUE)
		ref$no_target <- refusal(upd())
		ref$add_not_in_release <- refusal(upd("v0.2.0", add = "nope.R"))
		ref$add_already_vendored <- refusal(upd("v0.2.0", add = "a.R"))
		ref$downgrade <- refusal(upd("v0.0.9"))
		git(dirname(c4), "branch", "chore/vendor-cso-toolkit-v0.2.0")
		ref$branch_exists <- refusal(upd("v0.2.0"))
		git(dirname(c4), "branch", "-D", "chore/vendor-cso-toolkit-v0.2.0")
		put(dirname(c4), "README.md", "# consumer, edited\n")
		ref$tracked_change_outside <- refusal(upd("v0.2.0"))
		git(dirname(c4), "checkout", "--quiet", "--", "README.md")
		put(c4, "scratch.R", "# untracked\n")
		ref$untracked_in_folder <- refusal(upd("v0.2.0"))
		unlink(file.path(c4, "scratch.R"))
		git(dirname(c4), "checkout", "--quiet", "--detach")
		ref$detached_head <- refusal(upd("v0.2.0"))
		git(dirname(c4), "checkout", "--quiet", "main")
		res$refusals <- ref
		res$refusals_no_branch <- identical(heads(c4), "main")
		# --- already at the target -------------------------------------------------------------
		res$already_at_target_is_null <- is.null(cso_toolkit_update("v0.1.0", toolkit_source = up,
		                                                            verbose = FALSE))
		out_json(res, id)
	},

	vendor_package_folder = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		d <- normalizePath(d, winslash = "/")
		old <- Sys.getenv(c("USERNAME", "USER", "CSO_TOOLKIT_ROOT"), unset = NA)
		Sys.setenv(USERNAME = "certify", USER = "certify")
		Sys.unsetenv("CSO_TOOLKIT_ROOT")
		on.exit({
			for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k]))
			set_state(dwFunct = NULL)
			plain()
		})
		plain()
		set_state(dw_apis_allowed = TRUE)
		git <- function(dir, ...) {
			out <- suppressWarnings(system2("git", c("-C", shQuote(dir), "-c", "user.name=certify",
			                                         "-c", "user.email=certify@example.org",
			                                         "-c", "core.autocrlf=false", "-c", "tag.gpgsign=false",
			                                         "-c", "commit.gpgsign=false", ...),
			                                stdout = TRUE, stderr = TRUE))
			if (!is.null(attr(out, "status"))) stop("git ", paste(c(...), collapse = " "), ": ",
			                                        paste(out, collapse = "\n"))
			paste(out, collapse = "\n")
		}
		put <- function(dir, rel, text) {
			p <- file.path(dir, rel)
			dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(enc2utf8(text)), p)
		}
		up <- file.path(d, "upstream")
		dir.create(up)
		git(up, "init", "--quiet")
		for (step in case$upstream) {
			for (rel in names(step$write)) put(up, rel, step$write[[rel]])
			for (rel in unlist(step$delete)) file.remove(file.path(up, rel))
			git(up, "add", "-A")
			git(up, "commit", "--quiet", "-m", step$tag)
			if (isTRUE(step$annotated)) git(up, "tag", "-a", step$tag, "-m", step$tag) else git(up, "tag", step$tag)
		}
		cc <- case$consumer
		tag_sha <- git(up, "rev-list", "-n", "1", "v0.2.0")
		consumer <- function(name, manifest, copy = TRUE) {
			fd <- file.path(d, name, "00_functions")
			dir.create(fd, recursive = TRUE)
			sha <- git(up, "rev-list", "-n", "1", cc$from_tag)
			for (f in names(cc$files)) {
				if (!copy && startsWith(f, "cso_toolkit/")) next
				dir.create(dirname(file.path(fd, f)), recursive = TRUE, showWarnings = FALSE)
				writeBin(.cso_git_blob(up, sha, cc$files[[f]]), file.path(fd, f))
			}
			for (f in names(cc$edited)) {
				if (!copy && startsWith(f, "cso_toolkit/")) next
				put(fd, f, cc$edited[[f]])
			}
			put(fd, ".toolkit_manifest.yml", manifest)
			put(dirname(fd), ".gitignore", cc$gitignore)
			git(dirname(fd), "init", "--quiet")
			git(dirname(fd), "add", "-A")
			git(dirname(fd), "commit", "--quiet", "-m", "vendor")
			set_state(dwFunct = fd)
			fd
		}
		frame <- function(df, col = "status") as.list(stats::setNames(df[[col]], df$file))
		bytes <- function(p) readBin(p, "raw", file.size(p))
		tree <- function(fd) {
			fs <- sort(list.files(fd, recursive = TRUE, all.files = TRUE, no.. = TRUE), method = "radix")
			stats::setNames(lapply(file.path(fd, fs), bytes), fs)
		}
		warned <- function(expr) {
			w <- character(0)
			r <- withCallingHandlers(expr, warning = function(c) {
				w <<- c(w, conditionMessage(c))
				invokeRestart("muffleWarning")
			})
			list(value = r, warnings = w)
		}
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}

		res <- list()
		c1 <- consumer("c1", cc$manifest)
		df <- cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE)
		res$diff_files <- I(df$file)
		res$diff_status <- I(df$status)
		before <- tree(c1)
		dry <- warned(cso_toolkit_pull("v0.2.0", dry_run = TRUE, toolkit_source = up, verbose = FALSE))
		res$dry_run_action <- frame(dry$value, "action")
		res$dry_run_wrote_nothing <- identical(tree(c1), before)
		pull <- warned(cso_toolkit_pull("v0.2.0", confirm = FALSE, toolkit_source = up, verbose = FALSE))
		res$pull_action <- frame(pull$value, "action")
		kept <- pull$warnings[grepl("kept as vendored", pull$warnings, fixed = TRUE)]
		res$pull_warning_kept <- I(vapply(strsplit(kept, "\n", fixed = TRUE), `[`, character(1), 1))
		after <- tree(c1)
		after <- after[names(after) != ".toolkit_manifest.yml"]
		res$pull_hashes <- lapply(after, function(b) digest::digest(b, algo = "sha256", serialize = FALSE))
		res$pull_no_temp_files <- !length(list.files(c1, pattern = "\\.cso_tmp$", recursive = TRUE,
		                                             all.files = TRUE))
		ln <- strsplit(rawToChar(bytes(file.path(c1, ".toolkit_manifest.yml"))), "\n", fixed = TRUE)[[1]]
		ln[ln == sprintf('pulled_commit: "%s"', tag_sha)] <- 'pulled_commit: "<the tag\'s commit>"'
		ln[ln == sprintf('pulled_date: "%s"', format(Sys.Date(), "%Y-%m-%d"))] <- 'pulled_date: "<today>"'
		res$pull_manifest <- I(ln)
		res$after_pull_status <- frame(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE))
		consumer("c2", cc$manifest, copy = FALSE)
		res$no_copy_status <- frame(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE))
		consumer("c3", sub("  - cso_toolkit/\n", paste0("  - ", cc$other_folder, "\n"), cc$manifest,
		                   fixed = TRUE))
		other <- refused(cso_toolkit_diff("v0.2.0", toolkit_source = up, verbose = FALSE))
		res$other_folder_refused <- other$refused
		res$other_folder_envelope <- other$envelope
		out_json(res, id)
	},

	vendor_check_target = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(file.path(d, "empty"), recursive = TRUE)
		d <- normalizePath(d, winslash = "/")
		on.exit({set_state(dwFunct = NULL); plain()})
		plain()
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
		manifest <- function(name, body) {
			fd <- file.path(d, name)
			dir.create(fd)
			writeBin(charToRaw(body), file.path(fd, ".toolkit_manifest.yml"))
			set_state(dwFunct = fd)
		}
		run <- function(...) {
			w <- character(0)
			r <- withCallingHandlers(cso_toolkit_check(...), warning = function(c) {
				w <<- c(w, conditionMessage(c))
				invokeRestart("muffleWarning")
			})
			warn <- w[startsWith(w, "[cso_toolkit.cso_toolkit_check]")]
			if (is.null(r)) return(list(result = NULL, warned = length(warn) > 0))
			keep <- c("source", "pinned_version", "upstream_version", "updates_available",
			          "target_version", "target_source", "behind_target")
			list(result = r[keep], warned = length(warn) > 0,
			     warning_names_target = length(warn) > 0 &&
			       all(grepl(sub("^v", "", r$target_version), warn, fixed = TRUE)))
		}
		set_state(dwFunct = file.path(d, "empty"))
		res <- list(no_manifest = run())
		manifest("m1", 'source: "unicef-drp/cso-toolkit"\npulled_version: "v0.9.1"\nvendored:\n  - a.R\n')
		res$reviewer_no_target <- run()
		res$behind_argument <- run(target_version = "v0.10.0")
		res$at_target <- run(target_version = "0.9.1")
		res$ahead_of_target <- run(target_version = "v0.9.0")
		manifest("m2", paste0('source: "unicef-drp/cso-toolkit"\npulled_version: "v0.9.1"\n',
		                      'target_version: "v0.10.0"\nvendored:\n  - a.R\n'))
		res$behind_manifest <- run()
		res$argument_overrides_manifest <- run(target_version = "v0.9.1")
		manifest("m3", 'source: "unicef-drp/cso-toolkit"\npulled_version: "inrepo"\nvendored:\n  - a.R\n')
		res$inrepo <- run(target_version = "v9.0.0")
		out_json(res, id)
	},

	vendor_language_folders = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		d <- normalizePath(d, winslash = "/")
		on.exit({set_state(dwFunct = NULL); plain()})
		plain()
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
		folders <- function(name, pins) {
			for (sub in names(pins)) {
				fd <- if (sub == "flat") file.path(d, name) else file.path(d, name, sub)
				dir.create(fd, recursive = TRUE, showWarnings = FALSE)
				writeBin(charToRaw(sprintf(
					'source: "unicef-drp/cso-toolkit"\npulled_version: "%s"\nvendored:\n  - a.R\n',
					pins[[sub]])), file.path(fd, ".toolkit_manifest.yml"))
			}
			set_state(dwFunct = file.path(d, name))
		}
		run <- function(result, ...) {
			w <- character(0)
			r <- withCallingHandlers(cso_toolkit_check(...), warning = function(c) {
				w <<- c(w, conditionMessage(c))
				invokeRestart("muffleWarning")
			})
			hit <- regmatches(w, regexec("different cso-toolkit releases: (.*?)\\.\n", w, perl = TRUE))
			pins <- unlist(lapply(hit, function(h) if (length(h)) h[2]))
			keep <- c("source", "pinned_version", "upstream_version", "updates_available",
			          "target_version", "target_source", "behind_target")
			out <- list(pins_warning = if (length(pins)) pins[1] else NA)
			if (result) out <- c(list(result = r[keep]), out)
			out
		}
		folders("own", list(R = "v0.9.1", python = "v0.9.1", stata = "v0.9.1"))
		res <- list(own_folder = run(TRUE, target_version = "v0.9.1"))
		folders("flat", list(flat = "v0.10.0", R = "v0.9.1", python = "v0.9.1", stata = "v0.9.1"))
		res$flat_first <- run(TRUE, target_version = "v0.10.0")
		folders("differ", list(R = "v0.9.1", python = "v0.10.0", stata = "v0.9.1"))
		res$pins_differ <- run(FALSE)
		folders("inrepo", list(R = "inrepo", python = "v0.10.0", stata = "inrepo"))
		res$inrepo_left_out <- run(FALSE)
		out_json(res, id)
	},

	io_roundtrip_csv = function(id) roundtrip("indicators.csv", "csv", id),
	io_roundtrip_dta = function(id) roundtrip("indicators.csv", "dta", id),
	io_edge_values   = function(id) roundtrip("edge_values.csv", "csv", id),

	save_isid_duplicate = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("duplicate_keys.csv")))
		p <- file.path(work, paste0(id, ".csv"))
		e <- tryCatch({dw_save(x, path = p, isid = c("REF_AREA", "TIME_PERIOD"),
		                       overwrite = TRUE, provenance = FALSE); NULL},
		              error = identity)
		out_json(list(error = !is.null(e), envelope = !is.null(e) && is_envelope(e),
		              file_written = file.exists(p)), id)
	},

	save_isid_missing_key = function(id) {
		plain()
		k <- c("REF_AREA", "TIME_PERIOD")
		save_one <- function(fixture, suffix) {
			x <- as.data.frame(dw_use(fx(fixture)))
			p <- file.path(work, paste0(id, "_", suffix, ".csv"))
			if (file.exists(p)) unlink(p)
			e <- tryCatch({dw_save(x, path = p, isid = k, overwrite = TRUE,
			                       provenance = FALSE, verbose = FALSE); NULL},
			              error = identity)
			list(error = !is.null(e), envelope = !is.null(e) && is_envelope(e),
			     written = file.exists(p))
		}
		one <- save_one("missing_key_one.csv", "one")
		two <- save_one("missing_key_two.csv", "two")
		out_json(list(one_missing_written = !one$error && one$written,
		              two_missing_refused = two$error, two_missing_envelope = two$envelope,
		              two_missing_not_written = !two$written), id)
	},

	save_overwrite_default = function(id) {
		# Save a = 1, then try a = 9 over it with the same arguments.
		d <- file.path(work, id)
		twice <- function(where, ...) {
			dir.create(where, recursive = TRUE, showWarnings = FALSE)
			p <- file.path(where, "x.csv")
			dw_save(data.frame(a = 1L), path = p, provenance = FALSE, verbose = FALSE, ...)
			e <- tryCatch({dw_save(data.frame(a = 9L), path = p, provenance = FALSE,
			                       verbose = FALSE, ...); NULL}, error = identity)
			list(error = !is.null(e), envelope = !is.null(e) && is_envelope(e),
			     value = utils::read.csv(p)$a)
		}
		res <- list()
		set_state(dw_mode = "reviewer", teamsWrkData = file.path(d, "wrk"))
		res$reviewer_sandbox <- twice(file.path(d, "wrk", "a"))
		res$reviewer_explicit_false <- twice(file.path(d, "wrk", "b"), overwrite = FALSE)
		set_state(teamsFolderCanonical = file.path(d, "canon"))
		res$reviewer_canonical <- twice(file.path(d, "canon"), allow_canonical_write = TRUE)
		plain()
		set_state(teamsWrkData = NULL, teamsFolderCanonical = NULL)
		res$no_mode <- twice(file.path(d, "plain"))
		out_json(res, id)
	},

	reviewer_refuses_api = function(id) {
		d <- file.path(work, id)
		dir.create(d, showWarnings = FALSE)
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE,
		          teamsRawData = d, teamsRawDataCanonical = d)
		e <- tryCatch({dw_api_fetch("csv", fetch_key = "never_cached",
		                            url = "https://example.org/x.csv"); NULL},
		              error = identity)
		plain()
		out_json(list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e)), id)
	},

	reviewer_guard_refuses = function(id) {
		set_state(dw_mode = "reviewer")
		e <- tryCatch({dw_require_no_api(context = "certify"); NULL}, error = identity)
		stops <- function(mode, flag) {
			set_state(dw_mode = mode, dw_apis_allowed = flag)
			inherits(tryCatch(dw_require_no_api(context = "certify"), error = identity), "error")
		}
		got <- list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e),
		            producer_passes = !stops("producer", TRUE),
		            reviewer_with_flag_refused = stops("reviewer", TRUE),
		            producer_without_flag_refused = stops("producer", FALSE),
		            no_mode_refused = stops(NULL, TRUE))
		plain()
		out_json(got, id)
	},

	provenance_sidecar = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("indicators.csv")))
		p <- file.path(work, paste0(id, ".csv"))
		dw_save(x, path = p, overwrite = TRUE, provenance = TRUE,
		        isid = c("REF_AREA", "INDICATOR", "SEX", "AGE", "TIME_PERIOD"))
		sc <- paste0(p, ".provenance.json")
		have <- file.exists(sc)
		prov <- if (have) jsonlite::fromJSON(sc, simplifyVector = FALSE) else list()
		req <- unlist(jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")), simplifyVector = FALSE)$required_keys)
		out_json(list(
			sidecar = have,
			missing_keys = I(setdiff(req, names(prov))),
			sha256_matches = identical(prov$sha256, digest::digest(file = p, algo = "sha256")),
			rows = prov$schema$rows %||% NA, cols = prov$schema$cols %||% NA,
			isid = I(unlist(prov$isid))), id)
	},

	compare_counts = function(id) {
		plain()
		ref <- as.data.frame(dw_use(fx("compare_reference.csv")))
		cur <- as.data.frame(dw_use(fx("compare_current.csv")))
		r <- dw_compare(cur, ref, by = c("REF_AREA", "TIME_PERIOD"),
		                value_cols = "OBS_VALUE", numeric_value_cols = "OBS_VALUE", tol = 1e-6)
		out_json(list(added = r$summary$added, removed = r$summary$removed,
		              changed = r$summary$changed), id)
	},

	compare_fold_strings = function(id) {
		plain()
		ref <- as.data.frame(dw_use(fx("compare_fold_reference.csv")))
		cur <- as.data.frame(dw_use(fx("compare_fold_current.csv")))
		r <- dw_compare(cur, ref, by = c("REF_AREA", "TIME_PERIOD"),
		                value_cols = c("OBS_VALUE", "OBS_STATUS", "UNIT"),
		                numeric_value_cols = "OBS_VALUE", tol = 1e-6)
		out_json(list(added = r$summary$added, removed = r$summary$removed,
		              changed = r$summary$changed), id)
	},

	compare_float_text = function(id) {
		plain()
		cur <- data.frame(TIME_PERIOD = c(2020, 2021), OBS_VALUE = c(1, 2.5), x = c(0.1 + 0.2, 1))
		ref <- data.frame(TIME_PERIOD = c(2020L, 2021L), OBS_VALUE = c(1L, 2L), x = c(0.3, 1))
		r <- dw_compare(cur, ref, by = "TIME_PERIOD", value_cols = c("OBS_VALUE", "x"))
		out_json(list(added = r$summary$added, removed = r$summary$removed,
		              changed = r$summary$changed,
		              changed_keys = I(as.character(r$changed$TIME_PERIOD))), id)
	},

	aggregate_weighted_mean = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("aggregate_input.csv")))
		a <- dw_aggregate_data_v2(x, value = "value", weight = "weight", by = "Region_Code",
		                       method = "weighted_mean", global = TRUE, global_label = "WORLD")
		out_csv(a, id)
	},

	aggregate_total = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("aggregate_total_input.csv")))
		a <- dw_aggregate_data_v2(x, value = "value", weight = "weight", by = "Region_Code",
		                       method = "total", global = TRUE, global_label = "WORLD")
		out_csv(a, id)
	},

	version_compare = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		out_json(list(behind = lapply(case$pairs, function(p) {
			b <- .cso_version_behind(p[[1]], p[[2]])
			if (is.na(b)) NULL else b
		})), id)
	},

	config_user_block = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		d <- file.path(work, id)
		dir.create(d, showWarnings = FALSE, recursive = TRUE)
		p <- dw_profile_create(case$project, output_path = d, verbose = FALSE)
		src <- readLines(p, warn = FALSE)
		src <- sub('^required_pkgs <- c\\(.*\\)$', 'required_pkgs <- c("yaml")', src)
		writeLines(src, p)
		p <- normalizePath(p, winslash = "/")
		rscript <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
		modes <- lapply(seq_along(case$fixtures), function(i) {
			home <- file.path(d, paste0("home", i))
			dir.create(file.path(home, ".config"), recursive = TRUE, showWarnings = FALSE)
			file.copy(fx(case$fixtures[[i]]), file.path(home, ".config", "user_config.yml"), overwrite = TRUE)
			code <- sprintf("source('%s'); cat('MODE=', dw_mode, '\\n', sep = '')", p)
			old <- Sys.getenv(c("USERNAME", "USER", "USERPROFILE"), unset = NA)
			Sys.setenv(USERNAME = case$user, USER = case$user,
			           USERPROFILE = normalizePath(home, winslash = "/"))
			out <- suppressWarnings(system2(rscript, c("--no-init-file", "-e", shQuote(code)),
			                                stdout = TRUE, stderr = TRUE))
			for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k]))
			hit <- grep("^MODE=", out, value = TRUE)
			if ((attr(out, "status") %||% 0L) != 0L || !length(hit)) NULL else sub("^MODE=", "", hit[[1]])
		})
		out_json(list(modes = modes), id)
	},

	compare_diagnose = function(id) {
		plain()
		ref <- as.data.frame(dw_use(fx("compare_reference.csv")))
		cur <- as.data.frame(dw_use(fx("compare_current.csv")))
		p <- dw_compare(cur, ref, by = c("REF_AREA", "TIME_PERIOD"), value_cols = "OBS_VALUE",
		                numeric_value_cols = "OBS_VALUE", tol = 1e-6, diagnose = TRUE)$profile
		out_json(list(columns = I(p$columns$column), n_changed = I(p$columns$n_changed),
		              rel_q50 = p$magnitude$rel_q50[p$magnitude$column == "OBS_VALUE"],
		              keys = I(p$keys$value[p$keys$key == "REF_AREA"]),
		              added = I(p$added$value[p$added$key == "REF_AREA"]),
		              removed = I(p$removed$value[p$removed$key == "REF_AREA"])), id)
	},

	compare_report = function(id) {
		plain()
		ref <- as.data.frame(dw_use(fx("compare_report_reference.csv")))
		cur <- as.data.frame(dw_use(fx("compare_report_current.csv")))
		d <- file.path(work, id)
		r <- dw_compare(cur, ref, by = c("REF_AREA", "INDICATOR", "TIME_PERIOD"), numeric_value_cols = "OBS_VALUE",
		                label = id, report = TRUE, write_report_to = d, unit_col = "REF_AREA",
		                base_units = c("AAA", "BBB", "CCC", "DDD"), group_col = "INDICATOR",
		                level_names = c("countries", "aggregates"), verbose = FALSE)$report
		bytes <- function(f) readBin(f, "raw", file.size(f))
		# The file without its header: the same bytes for the same data.
		got <- charToRaw(sub("(> [^\n]*\n)+\n", "", rawToChar(bytes(file.path(d, paste0(id, "_compare.md"))))))
		n <- stats::setNames(r$counts$n, r$counts$rows)
		out_json(list(identical = identical(got, bytes(fx("expected/compare_report.md"))), bytes = length(got),
		              lines = length(r$text), changed = n[["changed"]], added = n[["added"]],
		              removed = n[["removed"]]), id)
	},

	report_header = function(id) {
		cs <- jsonlite::read_json(file.path(repo, "conformance", "cases", paste0(id, ".json")))
		d <- file.path(work, id)
		unlink(d, recursive = TRUE); dir.create(d)
		old <- Sys.getenv("CSO_USER_ID", unset = NA)
		on.exit({ if (is.na(old)) Sys.unsetenv("CSO_USER_ID") else Sys.setenv(CSO_USER_ID = old); plain() })
		Sys.setenv(CSO_USER_ID = "Reviewer One")
		mode <- function(m) { plain(); set_state(dw_mode = m) }
		put <- function(f, text) writeBin(charToRaw(text), file.path(d, f))
		record <- jsonlite::toJSON(cs$record, auto_unbox = TRUE)
		put("deposit.csv", cs$deposit); put("deposit.csv.provenance.json", record)
		put("changed.csv", paste0(cs$deposit, "z,3\n")); put("changed.csv.provenance.json", record)
		put("bare.csv", cs$deposit)
		put("summary.csv", cs$summary)
		sum_rec <- cs$record; sum_rec$sha256 <- .dw_sha256_file(file.path(d, "summary.csv"))
		put("summary.csv.provenance.json", jsonlite::toJSON(sum_rec, auto_unbox = TRUE))
		lines <- function(f) readLines(file.path(d, f), encoding = "UTF-8", warn = FALSE)
		head_of <- function(f) sub("(Reviewed by.*, )[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$", "\\1<time>",
		                           grep("^> ", lines(f), value = TRUE))
		cur <- data.frame(k = c("x", "y"), v = c(1, 3))
		cmp <- function(ref, ...) invisible(dw_compare(cur, file.path(d, ref), by = "k", numeric_value_cols = "v", label = "c",
			report = TRUE, write_report_to = d, verbose = FALSE, ...))
		smry <- function(...) dw_generate_markdown_report(file.path(d, "summary.csv"), "REF_AREA", "TIME_PERIOD",
			"INDICATOR", "OBS_VALUE", output_path = d, verbose = FALSE, ...)
		out <- list()
		mode("producer"); cmp("deposit.csv"); out$compare_producer <- I(head_of("c_compare.md"))
		out$compare_below_title <- startsWith(lines("c_compare.md")[1], "# ") && identical(lines("c_compare.md")[2], "") &&
			startsWith(lines("c_compare.md")[3], "> ") && identical(lines("c_compare.md")[5], "")
		cmp("changed.csv"); out$compare_changed_file <- head_of("c_compare.md")[1]
		cmp("bare.csv"); out$compare_no_record <- head_of("c_compare.md")[1]
		mode("reviewer"); cmp("deposit.csv"); out$compare_reviewer <- I(head_of("c_compare.md"))
		put("c_compare.md", "kept\n"); cmp("deposit.csv", refresh = FALSE)
		out$compare_kept <- identical(lines("c_compare.md"), "kept")
		cmp("deposit.csv"); out$compare_written_again <- startsWith(lines("c_compare.md")[1], "# ")
		mode("producer"); smry(); out$summary_producer <- I(head_of("summary.md"))
		mode("reviewer"); smry(); out$summary_reviewer <- I(head_of("summary.md"))
		body <- sub("(> [^\n]*\n)+\n", "", rawToChar(readBin(file.path(d, "summary.md"), "raw", 1e6)))
		body <- strsplit(sub("\n$", "", body), "\n", fixed = TRUE)[[1]]
		out$summary_body <- I(body[!startsWith(body, "- **Date and Time**") & !startsWith(body, "- **User**")])
		put("summary.md", "kept\n"); smry(refresh = FALSE)
		out$summary_kept <- identical(lines("summary.md"), "kept")
		dw_process_all_csv_files(d, "REF_AREA", "TIME_PERIOD", "INDICATOR", "OBS_VALUE", output_path = d,
			refresh = FALSE, verbose = FALSE) |> suppressWarnings()
		out$folder_kept <- identical(lines("summary.md"), "kept")
		smry(); out$summary_written_again <- startsWith(lines("summary.md")[1], "# ")
		out_json(out, id)
	},

	compare_bad_keys = function(id) {
		plain()
		cur <- as.data.frame(dw_use(fx("compare_current.csv")))
		ref <- as.data.frame(dw_use(fx("compare_reference.csv")))
		dup <- as.data.frame(dw_use(fx("duplicate_keys.csv")))
		k <- c("REF_AREA", "TIME_PERIOD")
		try_cmp <- function(a, b, by) {
			e <- tryCatch({dw_compare(a, b, by = by, verbose = FALSE); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e),
			     msg = if (is.null(e)) "" else conditionMessage(e))
		}
		u <- try_cmp(cur, ref, k)
		mb <- try_cmp(cur, ref, c("REF_AREA", "NO_SUCH_KEY"))
		dc <- try_cmp(dup, ref, k)
		dr <- try_cmp(cur, dup, k)
		out_json(list(
			unique_ok = !u$refused,
			missing_by_refused = mb$refused, missing_by_envelope = mb$envelope,
			missing_by_named = grepl("NO_SUCH_KEY", mb$msg, fixed = TRUE),
			dup_current_refused = dc$refused, dup_current_envelope = dc$envelope,
			dup_reference_refused = dr$refused, dup_reference_envelope = dr$envelope
		), id)
	},

	compare_missing_key = function(id) {
		plain()
		k <- c("REF_AREA", "TIME_PERIOD")
		ref <- as.data.frame(dw_use(fx("missing_key_one.csv")))
		cur <- as.data.frame(dw_use(fx("missing_key_one_current.csv")))
		two <- as.data.frame(dw_use(fx("missing_key_two.csv")))
		r <- tryCatch(dw_compare(cur, ref, by = k, value_cols = "OBS_VALUE",
		                         numeric_value_cols = "OBS_VALUE", tol = 1e-6, verbose = FALSE),
		              error = identity)
		ok <- !inherits(r, "error")
		try_cmp <- function(a, b) {
			e <- tryCatch({dw_compare(a, b, by = k, verbose = FALSE); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		dc <- try_cmp(two, ref)
		dr <- try_cmp(cur, two)
		out_json(list(
			one_missing_ok = ok,
			added = if (ok) r$summary$added else -1L,
			removed = if (ok) r$summary$removed else -1L,
			changed = if (ok) r$summary$changed else -1L,
			dup_current_refused = dc$refused, dup_current_envelope = dc$envelope,
			dup_reference_refused = dr$refused, dup_reference_envelope = dr$envelope
		), id)
	},

	compare_same_file = function(id) {
		plain()
		p <- fx("compare_reference.csv")
		e <- tryCatch({dw_compare(p, p, by = c("REF_AREA", "TIME_PERIOD")); NULL}, error = identity)
		out_json(list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e)), id)
	},

	indicator_register = function(id) {
		plain()
		d <- .cert_fresh(id)
		copy <- function(to) {
			dir.create(to)
			file.copy(list.files(fx("indicator_register"), full.names = TRUE), to, recursive = TRUE)
			to
		}
		quiet <- function(...) suppressMessages(suppressWarnings(dw_indicator_register(..., verbose = FALSE)))
		a <- copy(file.path(d, "a"))
		x <- quiet(a)
		reg <- x$register
		paths <- c("AA_ONE.production.unit.measure", "AA_ONE.production.source.name", "AA_ONE.production.source.indicator",
		           "AA_ONE.production.decimals", "AA_ONE.production.aggregation.aggregable", "AA_ONE.rbm.sp_indicator",
		           "AA_ONE.rbm.sdg_target", "AA_TWO.rbm.sp_indicator", "AA_TWO.flags.is_sdg", "AA_TWO.production.output",
		           "AA_NEW.requested_on")
		val <- function(p) {
			code <- sub("\\..*$", "", p)
			reg[[sub("^[^.]*\\.", "", p)]][reg$indicator == code]
		}
		written_without <- dir.exists(file.path(a, "generated"))
		# Written into two fresh copies: the same bytes; written again: nothing changes
		b <- copy(file.path(d, "b"))
		quiet(a, write = TRUE)
		quiet(b, write = TRUE)
		tabs <- c("indicator_register.csv", "metadata_completeness.csv", "downstream_differences.csv", "register.schema.json")
		same <- all(vapply(tabs, function(f) identical(unname(tools::md5sum(file.path(a, "generated", f))),
		                                               unname(tools::md5sum(file.path(b, "generated", f)))), logical(1)))
		again <- quiet(a, write = TRUE)
		e <- tryCatch(quiet(copy(file.path(d, "c")), write = TRUE, strict = TRUE), dw_register_error = function(e) e)
		n_lines <- function(f) length(readLines(file.path(a, "generated", f), warn = FALSE))
		out_json(list(
			counts = as.list(x$counts),
			indicators = I(reg$indicator),
			values = stats::setNames(lapply(paths, val), paths),
			label_by_sex = as.list(reg$production.label[[which(reg$indicator == "AA_ONE")]]),
			differences = I(do.call(paste, unname(as.list(x$differences[, c("INDICATOR", "FIELD", "TARGET", "DIFFERENCE")])))),
			written_without_write = written_without,
			tables = stats::setNames(lapply(tabs[1:3], n_lines), tabs[1:3]),
			same_bytes_twice = same,
			rewrite_writes_nothing = length(again$written) == 0L,
			strict_stops_with = if (inherits(e, "dw_register_error")) nrow(e$findings) else NA
		), id)
	},

	indicator_register_seed = function(id) {
		plain()
		d <- .cert_fresh(id)
		copy <- function(to) {
			dir.create(to)
			file.copy(list.files(fx("indicator_register_seed"), full.names = TRUE), to, recursive = TRUE)
			to
		}
		check <- function(dir) suppressWarnings(dw_indicator_register(dir, verbose = FALSE))
		seed <- function(dir, ...) dw_indicator_register_seed("aa", dir, date = "2026-12-21", verbose = FALSE, ...)
		lines <- function(dir, f) readLines(file.path(dir, "register", "aa", f), encoding = "UTF-8", warn = FALSE)
		bytes <- function(dir, f) {
			p <- file.path(dir, "register", "aa", f)
			readBin(p, "raw", file.size(p))
		}
		status <- function(r) as.list(stats::setNames(r$files$status, r$files$indicator))
		# Seed sector aa of a fresh copy, with the register checked before and after
		a <- copy(file.path(d, "a"))
		before <- check(a)
		s <- seed(a)
		after <- check(a)
		copied <- paste(s$values$indicator, s$values$field)[s$values$copied]
		not <- sub(" \\(it ends in .*$|; overwrite = TRUE replaces it$", "", s$values$why[!s$values$copied])
		# A second copy gives the same bytes; a second seed keeps every deep dive
		b <- copy(file.path(d, "b"))
		seed(b)
		same <- all(vapply(c("AA_FULL.yml", "AA_PART.yml"), function(f) identical(bytes(a, f), bytes(b, f)), logical(1)))
		again <- seed(a)
		over <- seed(a, overwrite = TRUE)
		# A value that does not read as its field's type stops the seed
		w <- copy(file.path(d, "w"))
		rdm <- file.path(w, "reference", "rdm_indicators.yml")
		x <- readLines(rdm, encoding = "UTF-8", warn = FALSE)
		x[x == "    is_sdg: 0"] <- "    is_sdg: maybe"
		writeBin(charToRaw(paste0(paste(x, collapse = "\n"), "\n")), rdm)
		e <- tryCatch({seed(w); NULL}, error = identity)
		out_json(list(
			status = status(s),
			values = as.list(stats::setNames(s$files$values, s$files$indicator)),
			not_copied = as.list(table(not)),
			aa_full = I(lines(a, "AA_FULL.yml")),
			aa_part = I(lines(a, "AA_PART.yml")),
			other_sector_untouched = !dir.exists(file.path(a, "register", "bb")),
			downstream_before = before$counts[["downstream"]],
			downstream_after = after$counts[["downstream"]],
			differences_on_copied = sum(copied %in% paste(after$differences$INDICATOR, after$differences$FIELD)),
			same_bytes_twice = same,
			second_seed = status(again),
			overwrite = status(over),
			wrong_type_stops = !is.null(e) && is_envelope(e),
			wrong_type_writes_nothing = identical(sort(list.files(file.path(w, "register", "aa"))), "AA_KEPT.yml")
		), id)
	},

	log_records = function(id) {
		plain()
		d <- .cert_fresh(id)
		out <- file.path(d, "dw_xx.csv")
		file.copy(fx("compare_current.csv"), out)
		g <- c("dw_created_files", "dw_compare_log", "dw_repro_problems", "dw_output_records")
		on.exit({rm(list = intersect(g, ls(globalenv())), envir = globalenv()); plain()})
		keys <- c("REF_AREA", "TIME_PERIOD")
		suppressMessages(dw_log_output(out))
		absent <- !any(vapply(g, exists, logical(1), envir = globalenv(), inherits = FALSE))
		for (k in g) assign(k, if (k == "dw_created_files") character(0) else list(), envir = globalenv())
		suppressMessages(suppressWarnings({
			dw_log_output(out)
			dw_log_output(file.path(d, "not_written.csv"))
			dw_log_compare(out, fx("compare_reference.csv"), by = keys, numeric_value_cols = "OBS_VALUE", tol = 1e-6)
			dw_log_compare(out, file.path(d, "no_deposit.csv"), by = keys)
			dw_log_compare(out, fx("compare_reference.csv"), by = c(keys, "SEX"))
			dw_log_compare(out, fx("compare_reference.csv"), by = "TIME_PERIOD")
		}))
		o <- dw_output_records[[1]]
		s <- dw_compare_log[[1]]$summary
		out_json(list(
			globals_absent_stay_absent = absent,
			output = list(rows = o$rows, cols = o$cols, ref_areas = o$ref_areas, dims_source = o$dims_source),
			comparison = list(added = s$added, removed = s$removed, changed = s$changed),
			problem_kinds = I(vapply(dw_repro_problems, `[[`, "", "kind")),
			counts = list(outputs = length(dw_created_files), comparisons = length(dw_compare_log),
			              differing = sum(vapply(dw_compare_log, function(x)
			              	(x$summary$added + x$summary$removed + x$summary$changed) > 0, logical(1))),
			              unverified = length(dw_repro_problems))
		), id)
	},

	run_plan_levels = function(id) {
		plain()
		d <- .cert_fresh(id)
		put <- function(rel, lines) {
			f <- file.path(d, rel)
			dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
			writeLines(lines, f)
		}
		# Each step adds "<name>:<the codes it was given, joined by +>" to cert_trail.
		mark <- function(name) sprintf('cert_trail <- c(cert_trail, paste0("%s:", paste(dw_run_indicators(), collapse = "+")))', name)
		write_rows <- function(out, codes) c(
			sprintf('f <- file.path(teamsWrkData, "%s"); dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)', out),
			sprintf('x <- data.frame(INDICATOR = rep(c(%s), each = 2L), REF_AREA = rep(c("AAA", "BBB"), %d), OBS_VALUE = 1)',
			        paste0('"', codes, '"', collapse = ", "), length(codes)),
			'if (!is.null(dw_run_indicators())) x <- x[x$INDICATOR %in% dw_run_indicators(), , drop = FALSE]',
			'utils::write.csv(x, f, row.names = FALSE)')
		put("code/gn/01.R", c(mark("gn/01"), write_rows("gn/dw_gn.csv", c("GN_A", "GN_B"))))
		put("code/cpd/setup.R", mark("cpd/setup"))
		put("code/cpd/cm/setup.R", c(mark("cm/setup"), 'cert_scope <- dw_run_scope()$domain'))
		put("code/cpd/cm/A.R", c(mark("cm/A"), write_rows("CPD/cm/A.csv", "A")))
		put("code/cpd/cm/B.R", c(mark("cm/B"), write_rows("CPD/cm/B.csv", "B")))
		put("code/cpd/cm/finish.R", c(mark("cm/finish"),
			'x <- rbind(utils::read.csv(file.path(teamsWrkData, "CPD/cm/A.csv")), utils::read.csv(file.path(teamsWrkData, "CPD/cm/B.csv")))',
			'utils::write.csv(x, file.path(teamsWrkData, "CPD/PT_CM.csv"), row.names = FALSE)'))
		put("run_plan.yml", c(
			"code_root: code",
			"sectors:",
			"  gn:",
			"    selects: indicators",
			"    steps: [gn/01.R]",
			"    compare:",
			"      - {output: gn/dw_gn.csv, reference: canonical, by: [INDICATOR, REF_AREA]}",
			"  cpd:",
			"    setup: [cpd/setup.R]",
			"    domains:",
			"      cm:",
			"        setup: [cpd/cm/setup.R]",
			"        indicators:",
			"          - {code: A, script: cpd/cm/A.R, output: CPD/cm/A.csv}",
			"          - {code: B, script: cpd/cm/B.R, output: CPD/cm/B.csv, needs: [A]}",
			"        finish: [cpd/cm/finish.R]",
			"        compare:",
			"          - {output: CPD/PT_CM.csv, reference: canonical, by: [INDICATOR, REF_AREA]}"))
		# The deposit a full run reproduces.
		dep <- file.path(d, "deposit")
		rows <- function(codes) data.frame(INDICATOR = rep(codes, each = 2L), REF_AREA = rep(c("AAA", "BBB"), length(codes)), OBS_VALUE = 1)
		for (f in list(list("gn/dw_gn.csv", c("GN_A", "GN_B")), list("CPD/PT_CM.csv", c("A", "B")))) {
			dir.create(dirname(file.path(dep, f[[1]])), recursive = TRUE, showWarnings = FALSE)
			utils::write.csv(rows(f[[2]]), file.path(dep, f[[1]]), row.names = FALSE)
		}
		dir.create(file.path(d, "sandbox"))
		set_state(projectFolder = d, teamsWrkData = file.path(d, "sandbox"), teamsWrkDataCanonical = dep, dw_mode = "reviewer")
		old_env <- Sys.getenv(c("DW_SCOPE_DOMAINS", "DW_SCOPE_INDICATORS"), unset = NA)
		on.exit({
			set_state(projectFolder = NULL, teamsWrkData = NULL, teamsWrkDataCanonical = NULL,
			          cert_trail = NULL, cert_scope = NULL)
			for (k in names(old_env)) if (is.na(old_env[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old_env[k]))
			plain()
		})
		run <- function(...) {
			set_state(cert_trail = character(0))
			r <- suppressMessages(suppressWarnings(dw_run(..., on_error = "continue", log_file = FALSE,
			                                              quit_on_failure = FALSE)))
			list(steps = I(get("cert_trail", envir = globalenv())), verdict = r$verdict)
		}
		whole <- run()
		domain <- run(sector = "cpd", domain = "cm")
		domain$scope_domain <- get("cert_scope", envir = globalenv())
		one <- run(indicator = "B")
		shared <- run(sector = "gn", indicator = "GN_A")
		plan <- suppressMessages(dw_run(indicator = "B", action = "plan"))
		load <- suppressMessages(dw_run(sector = "gn", indicator = "GN_B", action = "load"))
		e <- tryCatch({suppressMessages(dw_run(indicator = "GN_A", quit_on_failure = FALSE)); NULL}, error = identity)
		Sys.setenv(DW_SCOPE_DOMAINS = "cm, pt", DW_SCOPE_INDICATORS = "")
		scope <- suppressMessages(dw_run_scope())
		out_json(list(
			whole = whole, domain = domain, indicator_own_script = one, indicator_shared_steps = shared,
			plan_kinds = I(plan$kind), plan_steps = I(tools::file_path_sans_ext(plan$step)),
			load_rows = nrow(load), load_codes = I(unique(load$INDICATOR)),
			unrunnable_refused = !is.null(e), unrunnable_envelope = !is.null(e) && is_envelope(e),
			scope_outside = list(sector_null = is.null(scope$sector), domain = I(scope$domain),
			                     indicator_null = is.null(scope$indicator)),
			indicators_outside_null = is.null(dw_run_indicators())
		), id)
	},

	deposit_fetch_inputs = function(id) {
		plain()
		set_state(teamsFolderCanonical = NULL, dw_z_available = FALSE)
		local <- file.path(work, id, "local")
		unlink(local, recursive = TRUE)
		m <- dw_fetch_inputs(local, "inputs", pattern = "_20(23|24|25)\\.csv$",
		                     teams_root = fx("deposit/teams"), z_root = NA_character_,
		                     verbose = FALSE)
		out_csv(m[, c("file", "sha256", "origin", "teams", "z")], id)
	},

	provenance_diff_status = function(id) {
		plain()
		d <- file.path(work, id)
		dir.create(d, showWarnings = FALSE, recursive = TRUE)
		p <- file.path(d, "out.csv")
		unlink(c(p, paste0(p, ".provenance.json")))
		inp <- function(files, shas) data.frame(file = files, sha256 = shas, stringsAsFactors = FALSE)
		run <- function(df, inputs) {
			meta <- list(title = "parity")
			if (!is.null(inputs)) meta$inputs <- inputs
			dw_save(df, path = p, metadata = meta, overwrite = TRUE, verbose = FALSE)
		}
		df1 <- data.frame(k = c("x", "y"), v = c(1, 2), stringsAsFactors = FALSE)
		in1 <- inp(c("a.csv", "b.csv"), c("aaa", "bbb"))
		st <- character(0)
		run(df1, in1)
		st[1] <- dw_provenance_diff(NULL, p, verbose = FALSE)$status
		prev <- dw_provenance_read(p, verbose = FALSE); run(df1, in1)
		st[2] <- dw_provenance_diff(prev, p, verbose = FALSE)$status
		prev <- dw_provenance_read(p, verbose = FALSE); run(transform(df1, v = v * 10), in1)
		st[3] <- dw_provenance_diff(prev, p, warn = FALSE, verbose = FALSE)$status
		prev <- dw_provenance_read(p, verbose = FALSE); run(df1, inp(c("a.csv", "c.csv"), c("aaa2", "ccc")))
		r4 <- dw_provenance_diff(prev, p, verbose = FALSE)
		st[4] <- r4$status
		prev <- dw_provenance_read(p, verbose = FALSE); run(df1, NULL)
		st[5] <- dw_provenance_diff(prev, p, verbose = FALSE)$status
		out_json(list(statuses = I(st), inputs_added = I(r4$inputs_added),
		              inputs_removed = I(r4$inputs_removed), inputs_changed = I(r4$inputs_changed)), id)
	},

	collab_out_of_band = function(id) {
		set_state(dw_mode = NULL, dw_apis_allowed = NULL,
		          dw_collaboration_model = "multi-producer",
		          dw_session_start = "2999-01-01T00:00:00+0000")
		on.exit(plain())
		old <- Sys.getenv("USERNAME", unset = NA)
		Sys.setenv(USERNAME = "certify")
		on.exit(if (is.na(old)) Sys.unsetenv("USERNAME") else Sys.setenv(USERNAME = old), add = TRUE)
		p <- file.path(work, paste0(id, ".csv"))
		unlink(c(p, paste0(p, ".provenance.json")))
		dw_save(data.frame(a = 1:2), path = p, overwrite = TRUE)
		cat("9\n", file = p, append = TRUE)              # changed without dw_save()
		e <- tryCatch({dw_save(data.frame(a = 5L), path = p, overwrite = TRUE); NULL},
		              error = identity)
		dw_save(data.frame(a = 5L), path = p, overwrite = TRUE, takeover = TRUE)
		back <- as.data.frame(dw_use(p))
		out_json(list(blocked = !is.null(e), envelope = !is.null(e) && is_envelope(e),
		              takeover_written = nrow(back) == 1 && back$a[[1]] == 5), id)
	},

	recorded_identity = function(id) {
		plain()
		old <- Sys.getenv(c("USERNAME", "CSO_USER_ID"), unset = NA)
		on.exit({
			for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, stats::setNames(list(old[[k]]), k))
			plain()
		})
		Sys.setenv(USERNAME = "certify"); Sys.unsetenv("CSO_USER_ID")
		p <- file.path(work, paste0(id, ".csv")); side <- paste0(p, ".provenance.json")
		save <- function(value, ...) tryCatch({
			dw_save(data.frame(a = value), path = p, overwrite = TRUE, ...)
			NULL
		}, error = identity)
		out <- list(unset = dw_current_user())
		Sys.setenv(CSO_USER_ID = "  Data team  "); out$set <- dw_current_user()
		Sys.setenv(CSO_USER_ID = "   "); out$blank <- dw_current_user()
		unlink(c(p, side))
		set_state(dw_mode = NULL, dw_apis_allowed = NULL, dw_collaboration_model = "multi-producer",
		          dw_session_start = "2000-01-01T00:00:00+0000")
		save(1L)                                                 # saved under the login
		Sys.setenv(CSO_USER_ID = "  Data team  ")
		first <- save(2L); taken <- save(2L, takeover = TRUE); after <- save(3L)
		rec <- jsonlite::read_json(side)
		out_json(c(out, list(
			sidecar_user = rec$user,
			login_in_sidecar = any(grepl("\"certify\"", readLines(side), fixed = TRUE)),
			written_with = names(rec$written_with),
			language_is_own = identical(rec$written_with$language, "R"),
			toolkit_is_own = identical(rec$written_with$toolkit, dw_toolkit_version()),
			first_save_stops = !is.null(first) && is_envelope(first),
			names_takeover = !is.null(first) && grepl("takeover", conditionMessage(first), fixed = TRUE),
			takeover_passes = is.null(taken), next_save_passes = is.null(after))), id)
	},

	stage_lifecycle = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		teams <- file.path(d, "teams"); z <- file.path(d, "z"); sb <- file.path(d, "sandbox")
		rel <- file.path("nt", "regions.csv")
		for (r in c(teams, z, sb)) dir.create(file.path(r, "nt"), recursive = TRUE, showWarnings = FALSE)
		put <- function(root, text, f = rel) writeLines(text, file.path(root, f))
		put(teams, c("id,value", "AFG,1")); put(z, c("id,value", "AFG,1"))
		roots <- c("teamsRawData", "teamsWrkData", "teamsFolder")
		set_state(dw_mode = "reviewer", teamsRawData = sb, teamsWrkData = sb, teamsFolder = sb,
		          teamsRawDataCanonical = teams, teamsWrkDataCanonical = teams,
		          teamsFolderCanonical = teams, dwZDrive = z, dw_z_available = TRUE)
		on.exit({
			do.call(set_state, stats::setNames(rep(list(NULL), 8),
			        c(roots, paste0(roots, "Canonical"), "dwZDrive", "dw_z_available")))
			plain()
		})
		sha <- function(f) digest::digest(file = f, algo = "sha256")
		sc_now <- function(f) jsonlite::fromJSON(f)$mtime
		sbp <- file.path(sb, rel); scp <- paste0(sbp, ".staged.json")
		out <- dw_stage(file.path(teams, rel))           # canonical input -> sandbox
		sc <- jsonlite::fromJSON(scp)
		sc_sha_ok <- identical(sc$sha256, sha(file.path(z, rel)))
		mt <- file.mtime(sbp)
		Sys.sleep(1.1)
		dw_stage(sbp)
		second_copied <- !identical(file.mtime(sbp), mt)
		writeLines(c("id,value", "XXX,9"), sbp)          # tampered sandbox
		e_drift <- tryCatch({dw_stage(sbp); NULL}, error = identity)
		dw_stage(sbp, overwrite = TRUE)
		restored <- sha(sbp) == sha(file.path(teams, rel))
		Sys.sleep(1.1)
		put(teams, c("id,value", "AFG,9")); put(z, c("id,value", "AFG,9"))
		warned <- function() {
			w <- NULL
			withCallingHandlers(dw_stage(sbp), warning = function(x) {
				w <<- conditionMessage(x); invokeRestart("muffleWarning")
			})
			w
		}
		w <- warned()
		# A sidecar from before v0.21.0, with the altered source's own time.
		old <- readLines(scp)
		now <- format(file.mtime(file.path(z, rel)), "%Y-%m-%dT%H:%M:%S+0000", tz = "UTC")
		writeLines(sub(sc_now(scp), now, old, fixed = TRUE), scp)
		w_old <- warned()
		rel2 <- file.path("nt", "other.csv")
		put(teams, c("id", "A"), rel2); put(z, c("id", "B"), rel2)
		e_mirror <- tryCatch({dw_stage(file.path(sb, rel2)); NULL}, error = identity)
		out_json(list(
			returns_sandbox = .normalize_for_comparison(out) == .normalize_for_comparison(sbp),
			sidecar_keys = sort(names(sc)), sidecar_type = sc$type, source_root = sc$source_root,
			sidecar_sha_matches = sc_sha_ok,
			mtime_format_ok = grepl("^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\dZ$", sc$mtime),
			second_call_copied = second_copied,
			drift_stops = !is.null(e_drift) && grepl("SANDBOX DRIFT", conditionMessage(e_drift)),
			overwrite_restores = restored,
			old_mtime_accepted = is.null(w_old),
			upstream_warns = !is.null(w) && grepl("UPSTREAM CHANGED", w),
			upstream_recopied = sha(sbp) == sha(file.path(teams, rel)),
			mirrors_disagree_stops = !is.null(e_mirror) &&
				grepl("CANONICAL INTEGRITY", conditionMessage(e_mirror)),
			envelope = !is.null(e_drift) && is_envelope(e_drift)
		), id)
	},

	stage_canonical_target = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		teams <- file.path(d, "teams"); z <- file.path(d, "z"); sb <- file.path(d, "sandbox")
		for (r in c(file.path(teams, "doc"), file.path(z, "doc"), sb))
			dir.create(r, recursive = TRUE, showWarnings = FALSE)
		put <- function(root, f, text) writeLines(text, file.path(root, "doc", f))
		put(teams, "only_teams.csv", c("id", "A"))
		put(teams, "differs.csv", c("id", "A")); put(z, "differs.csv", c("id", "B"))
		put(z, "z_only.csv", c("id", "A"))
		roots <- c("teamsRawData", "teamsWrkData", "teamsFolder")
		# teamsFolder is not redirected: the hand-built session of #226.
		set_state(dw_mode = "reviewer", teamsRawData = sb, teamsWrkData = sb, teamsFolder = teams,
		          teamsRawDataCanonical = file.path(teams, "011_rawdata"),
		          teamsWrkDataCanonical = file.path(teams, "013_wrkdata"),
		          teamsFolderCanonical = teams, dwZDrive = z, dw_z_available = TRUE)
		on.exit({
			do.call(set_state, stats::setNames(rep(list(NULL), 8),
			        c(roots, paste0(roots, "Canonical"), "dwZDrive", "dw_z_available")))
			plain()
		})
		sha <- function(f) digest::digest(file = f, algo = "sha256")
		before <- sha(file.path(teams, "doc", "differs.csv"))
		stops <- function(p) {
			errs <- lapply(c(FALSE, TRUE), function(ow)
				tryCatch({ dw_stage(p, overwrite = ow); NULL }, error = identity))
			list(ok = all(vapply(errs, function(e) !is.null(e) &&
				grepl("Refusing to stage", conditionMessage(e), fixed = TRUE), logical(1))),
			     err = errs[[1]])
		}
		a <- stops(file.path(teams, "doc", "only_teams.csv"))
		b <- stops(file.path(teams, "doc", "differs.csv"))
		cz <- stops(file.path(z, "doc", "z_only.csv"))
		left <- list.files(c(teams, z), pattern = "\\.(staged\\.json|dw_stage\\.tmp)$",
		                   recursive = TRUE, all.files = TRUE)
		out_json(list(
			z_lacks_stops = a$ok, z_differs_stops = b$ok, z_path_stops = cz$ok,
			deposit_unchanged = identical(sha(file.path(teams, "doc", "differs.csv")), before),
			nothing_written = length(left) == 0,
			envelope = !is.null(a$err) && is_envelope(a$err)
		), id)
	},

	file_sha256 = function(id) {
		d <- fx("sha256")
		h <- function(f) .dw_sha256_file(file.path(d, f))
		errs <- function(p) inherits(try(.dw_sha256_file(p), silent = TRUE), "try-error")
		out_json(list(all_bytes = h("all_bytes.bin"), crlf = h("crlf.csv"), lf = h("lf.csv"),
		              empty = h("empty.csv"), missing_error = errs(file.path(d, "absent.csv")),
		              folder_error = errs(d)), id)
	},

	review_file = function(id) {
		plain()
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dep <- file.path(d, "deposit"); sb <- file.path(d, "sandbox"); rec <- file.path(d, "records")
		for (r in c(file.path(dep, "gn", c("sub", "v2")), sb)) dir.create(r, recursive = TRUE, showWarnings = FALSE)
		set_state(dw_mode = "reviewer", teamsWrkData = sb, teamsWrkDataCanonical = dep, dw_records_dir = rec)
		on.exit({
			set_state(teamsWrkData = NULL, teamsWrkDataCanonical = NULL, dw_records_dir = NULL)
			plain()
		})
		keys <- c("REF_AREA", "TIME_PERIOD")
		x <- data.frame(REF_AREA = c("AAA", "BBB", "CCC"), TIME_PERIOD = 2020L, OBS_VALUE = c(1.5, 2.5, 3.5))
		sha <- function(f) digest::digest(file = f, algo = "sha256")
		in_dep <- function(rel) file.path(dep, "gn", rel)
		put <- function(rel, lines) {
			con <- file(in_dep(rel), "wb")
			writeLines(lines, con, sep = "\n")
			close(con)
		}
		# The deposit's record of a file, as a producer's dw_save() leaves it.
		record <- function(rel, rows = 3L) writeLines(jsonlite::toJSON(
			list(sha256 = sha(in_dep(rel)), user = "alice", written_at = "2026-01-02T03:04:05Z", isid = keys, schema = list(rows = rows)),
			auto_unbox = TRUE), paste0(in_dep(rel), ".provenance.json"))
		save <- function(rel, ...) suppressMessages(dw_save(x, file.path(sb, "gn", rel), isid = keys, ...))
		head <- "REF_AREA,TIME_PERIOD,OBS_VALUE"
		# The reviewer's own bytes, deposited: with a record, and without one.
		save("same.csv", review = FALSE)
		for (f in c("same.csv", "norecord.csv", "toobig.csv")) file.copy(file.path(sb, "gn", "same.csv"), in_dep(f))
		record("same.csv")
		put("rows.csv", c(head, "CCC,2020,3.5", "AAA,2020,1.5", "BBB,2020,2.5")); record("rows.csv")
		put("diff.csv", c(head, "AAA,2020,1.5", "BBB,2020,9", "DDD,2020,4.5")); record("diff.csv")
		put("cols.csv", c(paste0(head, ",NOTE"), "AAA,2020,1.5,x", "BBB,2020,2.5,y", "CCC,2020,3.5,z")); record("cols.csv")
		# Deposited and not rerun: one beside the files rerun, one in the part v2
		# that the review covers, and one in the part sub that it does not.
		for (f in c("later.csv", "v2/old.csv", "sub/later.csv", "gone.csv")) {
			put(f, c(head, "AAA,2020,1.5")); record(f, 1L)
		}
		# A file rerun and then gone from the sandbox (an output renamed): its
		# entry is dropped, and gone.csv is listed as not rerun.
		save("gone.csv")
		unlink(file.path(sb, "gn", "gone.csv"))
		for (f in c("same.csv", "norecord.csv", "rows.csv", "diff.csv", "cols.csv", "new.csv", "v2/new.csv")) save(f)
		# A deposited file without a record, too large to hash here: not checked.
		old <- options(dw.review_hash_max = 0)
		save("toobig.csv")
		options(old)
		file <- file.path(rec, "gn", "review.yml")
		first <- readBin(file, "raw", n = 1e6)
		save("same.csv")
		lines <- gsub("\"[0-9a-f]{64}\"", "\"<sha>\"", readLines(file, encoding = "UTF-8"))
		lines <- sub(sprintf("reviewer: \"%s\"", .dw_current_user()), "reviewer: \"<user>\"", lines, fixed = TRUE)
		out_json(list(lines = lines, lf_only = !any(first == as.raw(13L)),
		              unchanged_by_rerun = identical(readBin(file, "raw", n = 1e6), first),
		              report = .cert_role_report(file.path(rec, "gn", "report_reviewer.md"))), id)
	},

	# A reviewer's run looks at Z:, and adds a reproduced file that is not there (#663).
	replace_z = function(id) {
		w <- file.path(.cert_fresh(id), "p")
		plain()
		on.exit({
			.cert_publish_unset()
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL)
			plain()
		}, add = TRUE)
		teams <- file.path(w, "teams"); z <- file.path(w, "z"); sand <- file.path(w, "sandbox")
		side <- function(p) paste0(p, ".provenance.json")
		put <- function(p, t) writeBin(if (is.raw(t)) t else charToRaw(enc2utf8(t)), p)
		get <- function(p) readBin(p, "raw", n = file.size(p))
		body <- function(v) charToRaw(sprintf("id,v\n1,%s\n", v))
		# A record from the table's words: its kind, "@9" when it describes a file with that value, and its time.
		record <- function(words, bytes) {
			words <- strsplit(words, " ", fixed = TRUE)[[1]]
			kind <- strsplit(words[1], "@", fixed = TRUE)[[1]]
			if (length(kind) > 1L) bytes <- body(kind[2])
			sha <- digest::digest(bytes, "sha256", serialize = FALSE)
			at <- words[2]
			mark <- function(when) c("  \"z_copy\": {", "    \"copied_by\": \"ben\",", sprintf("    \"copied_at\": \"%s\",", when), sprintf("    \"sha256\": \"%s\"", sha), "  }")
			own <- c("  \"user\": \"ana\",", if (kind[1] != "nodate") sprintf("  \"written_at\": \"%s\",", if (kind[1] == "fetch") "2026-12-31T23:00:00Z" else at))
			sum <- sprintf("  \"sha256\": \"%s\"", sha)
			paste0(paste(c("{", switch(kind[1], mark = mark(at), filled = c(own, paste0(sum, ","), mark("2026-12-31T00:00:00Z")),
				read = c(own, "  \"record_origin\": \"read\",", sum), fetch = c(own, sprintf("  \"metadata\": {\"fetched_at\": \"%s\"},", at), sum),
				original = c(own, "  \"places\": {\"repo\": \"manifest only\", \"teams\": \"copy\", \"z\": \"original\"},", sum), c(own, sum)), "}"), collapse = "\n"), "\n")
		}
		project <- function(name, tb, tr, zb, zr) {
			unlink(w, recursive = TRUE)
			for (p in c(file.path(teams, "raw"), file.path(c(teams, z, sand), "wrk/s1"), file.path(sand, "raw"))) dir.create(p, recursive = TRUE)
			for (k in list(list(teams, tb, tr), list(z, zb, zr))) {
				f <- file.path(k[[1]], "wrk/s1", name)
				if (length(k[[2]])) put(f, k[[2]])
				if (nzchar(k[[3]])) put(side(f), record(k[[3]], k[[2]]))
			}
			set_state(dw_mode = "reviewer", teamsWrkData = file.path(sand, "wrk"), teamsWrkDataCanonical = file.path(teams, "wrk"),
			          teamsRawData = file.path(sand, "raw"), teamsRawDataCanonical = file.path(teams, "raw"), teamsFolderCanonical = teams,
			          dwZDrive = z, dw_z_available = TRUE)
		}
		# The time in the name of a copy that had no dated record is the file's own.
		stamp <- function(x) gsub("__(?!20261201T100000Z)[0-9]{8}T[0-9]{6}Z__", "__<time>__", x, perl = TRUE)
		files <- function(root) stats::setNames(tools::md5sum(list.files(root, recursive = TRUE, all.files = TRUE, full.names = TRUE)), NULL)
		ask <- function(path, option = "") {
			was <- files(teams)
			dw_warnings(clear = TRUE)
			x <- tryCatch(suppressWarnings(suppressMessages(switch(option, no_record = dw_replace_z(path, no_record = TRUE),
				dry_run = dw_replace_z(path, dry_run = TRUE), dw_replace_z(path)))), error = function(e) "stopped")
			if (is.list(x)) x <- paste(ifelse(is.na(unlist(x)), "", unlist(x)), collapse = "|")
			said <- paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")
			on_z <- sort(list.files(z, recursive = TRUE, all.files = TRUE), method = "radix")
			stopifnot(identical(files(teams), was))
			I(c(stamp(trimws(paste(x, said))), stamp(paste(on_z, collapse = " "))))
		}
		value <- function(f) if (file.exists(f)) sub("^1,", "", readLines(f)[2]) else "none"
		at <- function(root) file.path(root, "wrk/s1/a.csv")
		steps <- utils::read.csv(fx("replace_z_steps.csv"), colClasses = "character", na.strings = character(0))
		res <- list()
		for (i in seq_len(nrow(steps))) {
			s <- steps[i, ]
			project("a.csv", if (nzchar(s$teams)) body(s$teams), s$teams_record, if (nzchar(s$z)) body(s$z), s$z_record)
			if (s$session %in% c("producer", "publisher")) set_state(dw_mode = s$session)
			if (s$session == "none") set_state(dw_mode = NULL)
			if (s$session == "z_away") set_state(dw_z_available = FALSE)
			if (s$session == "no_z") set_state(dwZDrive = NULL, dw_z_available = NULL)
			path <- switch(s$path, sandbox = at(sand), z = at(z), folder = dirname(at(teams)), outside = file.path(w, "a.csv"), at(teams))
			res[[s$step]] <- I(c(ask(path, s$option), value(at(z))))
			if (s$step == "older") {
				x <- strsplit(`Encoding<-`(rawToChar(get(side(at(z)))), "UTF-8"), "\n", fixed = TRUE)[[1]]
				x <- sub("^(    \"(copied_at|agent|code_commit|written_with)\": ).*?(,?)$", "\\1<value>\\3", x, perl = TRUE)
				res$older_record <- I(gsub(paste0("\"", .dw_current_user(), "\""), "\"<user>\"", x, fixed = TRUE))
				old <- file.path(z, "wrk/s1/_superseded", list.files(file.path(z, "wrk/s1/_superseded")))
				res$older_kept <- I(c(value(old[1]), jsonlite::read_json(old[2])$written_at))
				res$again <- ask(path)
				dw_warnings(clear = TRUE)
				suppressMessages(dw_save(data.frame(id = 1L, v = 2L), at(sand), isid = "id"))
				res$reviewed_after <- paste(c("codes:", unique(dw_warnings(clear = TRUE)$code)), collapse = " ")
			}
		}
		books <- lapply(c(a = "as_saved", b = "repackaged", c = "one_cell"), function(x) get(fx(paste0("workbook/", x, ".xlsx"))))
		project("b.xlsx", books$b, "", books$a, "")
		book <- file.path(teams, "wrk/s1/b.xlsx")
		res$packed_again <- ask(book)
		project("b.xlsx", books$c, "own 2026-12-30T10:00:00Z", books$a, "own 2026-12-01T10:00:00Z")
		res$one_cell <- ask(book)
		out_json(res, id)
	},
	review_z = function(id) {
		w <- file.path(.cert_fresh(id), "p")
		plain()
		on.exit({
			.cert_publish_unset()
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_url_allowlist = NULL, dw_fill_z = NULL)
			plain()
		}, add = TRUE)
		teams <- file.path(w, "teams"); z <- file.path(w, "z"); sand <- file.path(w, "sandbox")
		f <- "wrk/s1/a.csv"; side <- paste0(f, ".provenance.json")
		at <- function(root, rel) file.path(root, rel)
		text <- "id,v\na,1\nb,2\n"
		put <- function(p, t) writeBin(charToRaw(enc2utf8(t)), p)
		record <- function(t) paste0("{\n  \"user\": \"ana\",\n  \"sha256\": \"", digest::digest(t, "sha256", serialize = FALSE),
			"\",\n  \"isid\": [\"id\"],\n  \"schema\": {\"rows\": 2},\n  \"note\": \"a/b, \u00e9\"\n}\n")
		project <- function() {
			unlink(w, recursive = TRUE)
			for (p in c(at(teams, c("wrk/s1", "raw/src")), at(z, c("wrk/s1", "raw")), at(sand, c("wrk/s1", "raw")))) dir.create(p, recursive = TRUE)
			for (p in c(teams, z)) {
				put(at(p, f), text)
				put(at(p, side), record(text))
			}
			set_state(dw_mode = "reviewer", teamsWrkData = at(sand, "wrk"), teamsWrkDataCanonical = at(teams, "wrk"),
			          teamsRawData = at(sand, "raw"), teamsRawDataCanonical = at(teams, "raw"), teamsFolderCanonical = teams,
			          dwZDrive = z, dw_z_available = TRUE, dw_records_dir = at(w, "records"), dw_fill_z = NULL)
		}
		user <- function(t) gsub(paste0("\"", .dw_current_user(), "\""), "\"<user>\"", t, fixed = TRUE)
		codes <- function(ok) {
			got <- paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")
			if (nzchar(got)) got else if (ok) "ok" else "refused"
		}
		on_z <- function() paste(sort(list.files(z, recursive = TRUE), method = "radix"), collapse = " ")
		save <- function(add = 0L, ...) {
			dw_warnings(clear = TRUE)
			ok <- tryCatch({
				suppressWarnings(suppressMessages(dw_save(data.frame(id = c("a", "b"), v = c(1L + add, 2L)), at(sand, f), isid = "id", ...)))
				TRUE
			}, error = function(e) FALSE)
			said <- codes(ok)
			file <- at(w, "records/s1/review.yml")
			lines <- if (file.exists(file)) readLines(file, encoding = "UTF-8") else character(0)
			I(c(said, user(paste(trimws(lines[startsWith(lines, "    z: ")]), collapse = "")), on_z()))
		}
		kept <- function() {
			x <- rawToChar(readBin(at(z, side), "raw", n = 1e5))
			Encoding(x) <- "UTF-8"
			x <- strsplit(paste0(x, "\n"), "\n", fixed = TRUE)[[1]]
			if (length(x) && nzchar(x[length(x)])) x <- c(x, "")
			x <- sub("^(    \"(copied_at|agent|code_commit|written_with)\": ).*?(,?)$", "\\1<value>\\3", x, perl = TRUE)
			I(gsub("\"[0-9a-f]{64}\"", "\"<sha>\"", user(x)))
		}
		res <- list()
		gone <- function(p) unlink(p)
		for (s in c("same", "file_missing", "record_missing", "no_record_anywhere", "file_differs", "record_differs",
		            "record_without_file", "same_rows", "not_reproduced", "told_none", "session_none", "unknown_word",
		            "z_away", "no_z", "deposit_changed")) {
			project()
			if (s %in% c("file_missing", "no_record_anywhere", "same_rows", "not_reproduced", "told_none", "session_none",
			             "unknown_word", "deposit_changed")) gone(at(z, c(f, side)))
			if (s == "record_missing") gone(at(z, side))
			if (s == "no_record_anywhere") gone(at(teams, side))
			if (s == "file_differs") put(at(z, f), "id,v\na,9\nb,2\n")
			if (s == "record_differs") put(at(z, side), sub("ana", "ben", record(text)))
			if (s == "record_without_file") gone(at(z, f))
			if (s == "same_rows") {
				put(at(teams, f), "id,v\nb,2\na,1\n")
				put(at(teams, side), record("id,v\nb,2\na,1\n"))
			}
			if (s == "session_none") set_state(dw_fill_z = "none")
			if (s == "z_away") set_state(dw_z_available = FALSE)
			if (s == "no_z") set_state(dwZDrive = NULL, dw_z_available = NULL)
			if (s == "deposit_changed") put(at(teams, f), "id,v\na,7\nb,2\n")
			res[[s]] <- if (s == "not_reproduced") save(1L) else if (s == "told_none") save(fill_z = "none")
			            else if (s == "unknown_word") save(fill_z = "yes") else save()
			res[[paste0(s, "_report")]] <- .cert_role_report(at(w, "records/s1/report_reviewer.md"), short = TRUE)
			if (s %in% c("file_missing", "no_record_anywhere", "same_rows")) res[[paste0(s, "_record")]] <- kept()
			if (s == "file_missing") {
				before <- readBin(at(z, side), "raw", n = 1e5)
				res$again <- save()
				res$again_left_alone <- identical(readBin(at(z, side), "raw", n = 1e5), before)
			}
		}
		project()
		name <- "src/population.csv.gz"
		from <- file.path(fix_dir, "download/population.csv.gz")
		file.copy(from, at(teams, file.path("raw", name)))
		set_state(dw_url_allowlist = "^file://")
		url <- paste0("file://", if (!startsWith(fix_dir, "/")) "/", from)
		dw_warnings(clear = TRUE)
		r <- suppressWarnings(dw_download_raw(url, name))
		res$download <- I(c(codes(TRUE), r$z, user(paste0("\"", r$z_filled_by, "\"")), on_z()))
		r <- suppressWarnings(dw_download_files(data.frame(key = "p", url = url, rel_path = name), sector = "s1"))
		res$download_list <- I(c(codes(TRUE), r$z, user(paste0("\"", r$z_filled_by, "\"")), on_z()))
		# The files a run only reads: a.csv, and b.csv of the raw data beside it.
		read <- function(rel = f, ...) {
			dw_warnings(clear = TRUE)
			ok <- tryCatch({ suppressWarnings(suppressMessages(dw_use(at(sand, rel), ...))); TRUE }, error = function(e) FALSE)
			said <- codes(ok)
			file <- at(w, "records/s1/reads.yml")
			lines <- if (file.exists(file)) readLines(file, encoding = "UTF-8") else "no file"
			lines <- sub(paste0("\"", .dw_current_user(), ", [0-9TZ:-]{20}\""), "\"<user>, <time>\"", lines)
			I(c(said, gsub("\"[0-9a-f]{64}\"", "\"<sha>\"", user(lines)), on_z()))
		}
		for (s in c("read_complete", "read_missing", "read_no_record", "read_all", "read_told_all", "read_own", "read_z_away")) {
			project()
			if (!s %in% c("read_complete", "read_no_record")) gone(at(z, c(f, side)))
			if (s == "read_no_record") gone(at(z, side))
			if (s == "read_all") set_state(dw_fill_z = "all")
			if (s == "read_own") put(at(sand, f), text)
			if (s == "read_z_away") set_state(dw_z_available = FALSE)
			res[[s]] <- if (s == "read_told_all") read(fill_z = "all") else if (s == "read_z_away") read(verify_z = FALSE) else read()
			if (s == "read_all") {
				res$read_all_record <- kept()
				set_state(dw_fill_z = NULL)
				res$read_again <- read()
			}
			if (s == "read_missing") {
				dir.create(at(teams, "raw/s1"))
				put(at(teams, "raw/s1/b.csv"), text)
				res$read_two <- read("raw/s1/b.csv")
				res$read_then_saved <- save(fill_z = "none")
				res$read_then_saved_report <- .cert_role_report(at(w, "records/s1/report_reviewer.md"), short = TRUE)
				res$read_after <- read("raw/s1/b.csv", fill_z = "all")
				res$read_after_saved <- save()
				res$read_after_saved_report <- .cert_role_report(at(w, "records/s1/report_reviewer.md"), short = TRUE)
			}
		}
		out_json(res, id)
	},

	save_line_endings = function(id) {
		plain()
		d <- file.path(work, id)
		dir.create(d, showWarnings = FALSE)
		small <- as.data.frame(dw_use(fx(file.path("sha256", "lf.csv"))))
		ind <- as.data.frame(dw_use(fx("indicators.csv")))
		save <- function(x, f) {
			p <- file.path(d, f)
			dw_save(x, path = p, overwrite = TRUE, provenance = FALSE)
			p
		}
		bytes <- function(p) {
			con <- if (grepl("\\.gz$", p)) gzfile(p, "rb") else file(p, "rb")
			on.exit(close(con))
			readBin(con, "raw", n = 1e7)
		}
		cr <- function(p) sum(bytes(p) == as.raw(0x0d))
		file_raw <- function(p) readBin(p, "raw", file.size(p))
		gz_a <- file_raw(save(ind, "ind.csv.gz"))
		gz_b <- file_raw(save(ind, "ind2.csv.gz"))
		out_json(list(
			small_csv_sha256 = digest::digest(bytes(save(small, "small.csv")), algo = "sha256",
			                                  serialize = FALSE),
			csv_cr_bytes = cr(save(ind, "ind.csv")),
			tsv_cr_bytes = cr(save(ind, "ind.tsv")),
			gz_cr_bytes  = cr(file.path(d, "ind.csv.gz")),
			gz_mtime = sum(as.integer(gz_a[5:8]) * 256^(0:3)),
			gz_has_name = bitwAnd(as.integer(gz_a[4]), 8L) != 0L,
			gz_saves_identical = identical(gz_a, gz_b)
		), id)
	},

	use_blank_text_cell = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("blank_text.csv")))
		x <- x[order(x$id), ]
		out_json(list(missing = is.na(x$s), rows = nrow(x)), id)
	},

	use_whitespace_cell = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("whitespace_cells.csv")))
		x <- x[order(x$id), ]
		out_json(list(s_missing = is.na(x$s), n_numeric = is.numeric(x$n),
		              n_missing = is.na(x$n), rows = nrow(x)), id)
	},

	use_na_spellings = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("na_spellings.csv")))
		x <- x[order(x$id), ]
		out_json(list(s_missing = is.na(x$s), s_kept = paste(x$s[!is.na(x$s)], collapse = " "),
		              numeric = vapply(x[c("none", "null", "slash")], is.numeric, NA, USE.NAMES = FALSE),
		              rows = nrow(x)), id)
	},

	use_number_spellings = function(id) {
		plain()
		dw_warnings(clear = TRUE)
		x <- suppressWarnings(dw_use(fx("number_spellings.csv")))
		codes <- dw_warnings(clear = TRUE)$code
		suppressWarnings(dw_use(fx("na_spellings.csv")))
		out_json(list(cells = cells(x), codes = I(codes), clean_file_codes = nrow(dw_warnings(clear = TRUE))), id)
	},

	# Each function with the arguments that say on what and where, no other.
	defaults_files = function(id) {
		d <- normalizePath(.cert_fresh(id), winslash = "/")
		plain()
		on.exit({set_state(teamsWrkData = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL, teamsFolderCanonical = NULL, dwZDrive = NULL, dw_z_available = FALSE, dw_url_allowlist = NULL); plain()})
		for (s in c("teams", "z", "raw")) dir.create(file.path(d, s))
		writeBin(charToRaw("id\n1\n"), file.path(d, "teams/a.csv")); writeBin(charToRaw("id\n2\n"), file.path(d, "z/a.csv"))
		stops <- function(expr) !is.null(tryCatch({force(expr); NULL}, error = identity))
		set_state(teamsWrkData = "/cert/wrk", teamsFolderCanonical = file.path(d, "teams"), dwZDrive = file.path(d, "z"), dw_z_available = TRUE)
		out <- list(root = dw_root(), resolved = I(c(dw_resolve_path(name = "x.csv", sector = "ed"), dw_resolve_path(path = "ed/x.csv"))),
		            verify_z = dw_verify_z(file.path(d, "teams/a.csv"))$status)
		set_state(teamsFolderCanonical = NULL, dwZDrive = NULL, dw_z_available = FALSE)
		deposit <- normalizePath(fx("deposit/teams"), winslash = "/")
		local <- file.path(d, "local")
		got <- dw_fetch_inputs(local, "inputs", teams_root = deposit)
		files <- file.path(local, got$file)
		ok <- dw_check_deposit(files, local, "inputs", teams_root = deposit)
		writeBin(charToRaw("a\n1\n"), file.path(local, "extra.csv"))
		out <- c(out, list(fetched = I(got$file), origin = I(got$origin), copied = I(file.exists(files)),
		                   gitkeep = file.exists(file.path(local, ".gitkeep")), deposited = I(ok$ok),
		                   not_deposited_stops = stops(dw_check_deposit(file.path(local, "extra.csv"), local, "inputs", teams_root = deposit))))
		dir.create(file.path(d, "out"))
		saved <- file.path(d, "out/saved.csv")
		dw_save(data.frame(id = 1:8, v = c(1.5, 2, 1e5, 1 / 3, 0.00002, 1e-7, 1e15, NA),
		                   whole = c(2020, 1e5, 0, -3, 1e6, 7, 8, NA)), saved)
		out$saved <- gsub("\n", "|", rawToChar(readBin(saved, "raw", file.size(saved))), fixed = TRUE)
		out$record <- file.exists(paste0(saved, ".provenance.json"))
		out$used <- cells(utils::head(as.data.frame(dw_use(saved)), 4))
		set_state(dw_mode = "producer", dw_apis_allowed = TRUE, dw_records_dir = NULL, teamsRawData = file.path(d, "raw"), dw_url_allowlist = "^file://")
		fixtures <- normalizePath(fx("download"), winslash = "/")
		site <- paste0("file://", if (startsWith(fixtures, "/")) "" else "/", fixtures)
		one <- function(f) data.frame(key = "population", url = paste0(site, "/", f), rel_path = "census/population.csv.gz")
		out$downloaded <- I(vapply(1:2, function(i) dw_download_files(one("population.csv.gz"), "census")$status[[1]], ""))
		out$changed_file_stops <- stops(dw_download_files(one("population_corrected.csv.gz"), "census"))
		out$producer_may_call <- !stops(dw_require_no_api())
		new <- create_official_stats_project(file.path(d, "project"), "single-producer")
		out$project <- I(sort(paste(new$path, new$status), method = "radix"))
		r <- dw_publish(file.path(d, "teams/a.csv"), indicator = "IND_X", vintage = "2026-01", sector = "ws")
		out$published <- I(c(r$status, r$response_body$endpoint))
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
		out$reviewer_may_call <- !stops(dw_require_no_api())
		dir.create(file.path(d, "raw/_apis/csv"), recursive = TRUE)
		file.copy(fx("un_population_total.csv"), file.path(d, "raw/_apis/csv/un_population_total.csv"))
		set_state(teamsRawDataCanonical = file.path(d, "raw"))
		pop <- as.data.frame(dw_pop())
		out$pop <- cells(pop[order(pop$REF_AREA), , drop = FALSE])
		out_json(out, id)
	},

	# Each function with the arguments that say on what, no other.
	defaults_analysis = function(id) {
		plain()
		use <- function(f) as.data.frame(dw_use(fx(f)))
		r <- dw_compare(use("compare_current.csv"), use("compare_reference.csv"), by = c("REF_AREA", "TIME_PERIOD"))
		p <- dw_profile_diff(r, by = c("REF_AREA", "TIME_PERIOD"))$columns
		window <- as.data.frame(dw_apply_time_window(use("time_window_input.csv"), start_year = 2016, end_year = 2020))
		out_json(list(
			compare = I(as.integer(unlist(as.data.frame(r$summary)[1, c("added", "removed", "changed")]))),
			profile = I(paste(p$column, p$n_changed)),
			time_window = cells(window[order(window$REF_AREA, window$TIME_PERIOD), , drop = FALSE]),
			merge = cells(dw_merge(use("merge_left.csv"), use("merge_right.csv"), by = "REF_AREA")),
			aggregate_data = cells(dw_aggregate_data(use("aggregate_v1_input.csv"), value = "value", weight = "weight", by = "Region_Code")),
			aggregate_data_v2 = cells(dw_aggregate_data_v2(use("aggregate_input.csv"), value = "value", weight = "weight", by = "Region_Code")),
			nestweight = cells(dw_nestweight(use("nestweight_input.csv"), value = "value", by = "stratum"))), id)
	},

	use_excel_codes = function(id) {
		plain()
		late <- dw_use(fx("excel_late_text.xlsx"))$late
		out_json(list(cells = cells(dw_use(fx("excel_codes.xlsx"))),
		              late = list(text = is.character(late), missing = sum(is.na(late)), first = as.character(late[1]),
		                          last = as.character(late[length(late)]))), id)
	},

	fetch_csv_cells = function(id) {
		d <- .cert_fresh(id)
		plain()
		on.exit({dw_warnings(clear = TRUE); set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()}, add = TRUE)
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
		get <- function() cells(suppressMessages(suppressWarnings(dw_api_fetch("csv", "k", url = fx("fetched.csv")))))
		first <- get()
		again <- get()
		frozen <- gsub("\"", "", readLines(file.path(d, "_apis", "csv", "k.csv")), fixed = TRUE)
		out_json(list(first = first, again = again, frozen = I(frozen)), id)
	},

	fetch_wb_defaults = function(id) {
		d <- .cert_fresh(id)
		answers <- jsonlite::fromJSON(fx("wb_answer.json"), simplifyVector = FALSE)
		testthat::local_mocked_bindings(
			fetch_wb_url_content = function(url_string, indicator) {
				code <- sub("[?].*$", "", basename(sub("[?].*$", "", url_string)))
				as.character(jsonlite::toJSON(answers[[code]], auto_unbox = TRUE, null = "null", digits = NA))
			}, .package = "wbstats")
		plain()
		on.exit({dw_warnings(clear = TRUE); set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()}, add = TRUE)
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
		get <- function(key, indicator, ...) cells(suppressMessages(suppressWarnings(
			dw_api_fetch("wb", key, indicator = indicator, start_date = 2020, end_date = 2021, ...))))
		out <- list(default = get("one", "SP.POP.TOTL"), all = get("all", "SP.POP.TOTL", country = "all"),
		            two = get("two", c("SP.POP.TOTL", "SP.DYN.IMRT.IN")))
		rec <- jsonlite::fromJSON(file.path(d, "_apis", "wb", "all.csv.provenance.json"))
		out_json(c(out, list(same_request = identical(rec$metadata$request$country, "all"))), id)
	},

	use_excel_missing = function(id) {
		plain()
		read <- function(ext) {
			x <- as.data.frame(dw_use(fx(paste0("excel_missing.", ext))))
			x <- x[order(x$id), ]
			list(s_missing = is.na(x$s), n_numeric = is.numeric(x$n), n_missing = is.na(x$n),
			     none_numeric = is.numeric(x$none), none_missing = sum(is.na(x$none)),
			     null_kept = paste(x$null[!is.na(x$null)], collapse = " "),
			     d_missing = is.na(x$d), d_first = format(x$d[1], "%Y-%m-%d"))
		}
		out_json(list(xlsx = read("xlsx"), xlsm = read("xlsm")), id)
	},

	compare_fold_spaces = function(id) {
		plain()
		ref <- data.frame(k = LETTERS[1:7], v = c("x", "x", "", "", "", "", "x"))
		cur <- data.frame(k = LETTERS[1:7],
		                  v = c("x\u00a0", "\u3000x\t", "\u00a0NA", "nan", "None", "na", "x"))
		r <- dw_compare(cur, ref, by = "k", value_cols = "v", verbose = FALSE)
		out_json(list(added = r$summary$added, removed = r$summary$removed,
		              changed = r$summary$changed, changed_keys = I(sort(r$changed$k))), id)
	},

	compare_default_tolerance = function(id) {
		plain()
		ref <- data.frame(k = c("a", "b", "c"), v = c(1, 1, 1))
		cur <- data.frame(k = c("a", "b", "c"), v = c(1, 1.000005, 1.00002))
		r <- dw_compare(cur, ref, by = "k", numeric_value_cols = "v", verbose = FALSE)
		out_json(list(changed = r$summary$changed, changed_keys = I(sort(r$changed$k))), id)
	},

	save_replace_producer = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		set_state(dw_mode = "producer", teamsFolder = d, teamsFolderCanonical = d)
		on.exit({set_state(teamsFolder = NULL, teamsFolderCanonical = NULL, teamsWrkData = NULL); plain()})
		p <- file.path(d, "x.csv")
		put <- function(a, ...) tryCatch({dw_save(data.frame(a = a), path = p, verbose = FALSE, ...); NULL}, error = identity)
		at <- function() as.data.frame(utils::read.csv(p))$a
		put(1)
		e <- put(2, overwrite = TRUE)
		kept <- at() == 1
		force_only <- put(3, overwrite = FALSE, force = TRUE)
		put(4, overwrite = TRUE, force = TRUE)
		replaced <- at() == 4
		plain()
		put(5, overwrite = TRUE)
		no_mode <- at() == 5
		set_state(dw_mode = "reviewer", teamsFolder = d, teamsWrkData = d, teamsFolderCanonical = NULL)
		put(6)
		out_json(list(
			overwrite_alone_stops = !is.null(e), envelope = !is.null(e) && is_envelope(e),
			names_force = !is.null(e) && grepl("force", conditionMessage(e), fixed = TRUE),
			file_kept = kept, force_replaces = replaced, force_without_overwrite_stops = !is.null(force_only),
			no_mode_overwrite_replaces = no_mode, reviewer_replaces = at() == 6), id)
	},

	compare_ref_unreadable = function(id) {
		plain()
		d <- file.path(work, id)
		dir.create(d, showWarnings = FALSE, recursive = TRUE)
		cur <- data.frame(k = c("a", "b"), v = c("1", "2"))
		warns <- character(0)
		r <- withCallingHandlers(
			dw_compare(cur, file.path(d, "no_such_reference.csv"), by = "k", verbose = FALSE),
			warning = function(w) { warns <<- c(warns, conditionMessage(w)); invokeRestart("muffleWarning") })
		zero <- file.path(d, "zero.csv")
		file.create(zero)
		folder <- file.path(d, "folder.csv")
		dir.create(folder, showWarnings = FALSE)
		refused <- function(ref) {
			e <- tryCatch({suppressWarnings(dw_compare(cur, ref, by = "k", verbose = FALSE)); NULL},
			              error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		z <- refused(zero)
		f <- refused(folder)
		out_json(list(missing_first_deposit = any(grepl("first deposit", warns, fixed = TRUE)),
		              missing_added = r$summary$added,
		              zero_refused = z$refused, zero_envelope = z$envelope,
		              folder_refused = f$refused, folder_envelope = f$envelope), id)
	},

	isid_keys = function(id) {
		plain()
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		ind <- as.data.frame(dw_use(fx("indicators.csv")))
		dup <- as.data.frame(dw_use(fx("duplicate_keys.csv")))
		d <- refused(dw_isid(dup, c("REF_AREA", "TIME_PERIOD")))
		m <- refused(dw_isid(ind, c("REF_AREA", "NO_SUCH_KEY")))
		out_json(list(
			unique_ok = isTRUE(dw_isid(ind, c("REF_AREA", "SEX", "TIME_PERIOD"))),
			dup_refused = d$refused, dup_envelope = d$envelope,
			missing_key_refused = m$refused, missing_key_envelope = m$envelope,
			empty_ok = isTRUE(dw_isid(ind[0, ], c("REF_AREA"))),
			na_keys_are_duplicates = refused(dw_isid(data.frame(k = c(NA, NA), v = 1:2), "k"))$refused
		), id)
	},

	merge_cardinality = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("merge_left.csv")))
		y <- as.data.frame(dw_use(fx("merge_right.csv")))
		warned <- function(how) {
			w <- character(0)
			withCallingHandlers(dw_merge(x, y, by = "REF_AREA", how = how),
			                    warning = function(c) {
			                    	m <- conditionMessage(c)
			                    	if (grepl("left-side", m)) w <<- c(w, "left")
			                    	if (grepl("right-side", m)) w <<- c(w, "right")
			                    	invokeRestart("muffleWarning")
			                    })
			I(w)
		}
		r <- as.data.frame(dw_merge(x, y, by = "REF_AREA", how = "m:1"))
		from_path <- as.data.frame(dw_merge(x, fx("merge_right.csv"), by = "REF_AREA", how = "m:1"))
		bad <- tryCatch({dw_merge(x, y, by = "REF_AREA", how = "2:2"); NULL}, error = identity)
		out_json(list(
			rows = nrow(r), columns = I(names(r)), v = I(r$v), name = I(r$name),
			warnings = list(`m:1` = warned("m:1"), `1:1` = warned("1:1"),
			                `1:m` = warned("1:m"), `m:m` = warned("m:m")),
			using_path_same = identical(from_path$name, r$name) && identical(from_path$v, r$v),
			bad_how_refused = !is.null(bad)
		), id)
	},

	merge_shared_column = function(id) {
		plain()
		x <- data.frame(REF_AREA = c("AAA", "BBB"), v = c(1, 2))
		y <- data.frame(REF_AREA = c("AAA", "CCC"), v = c(10, 30), name = c("a", "c"))
		r <- as.data.frame(dw_merge(x, y, by = "REF_AREA", how = "1:1", verbose = FALSE))
		out_json(list(columns = I(names(r)), v_x = I(r$v_x), v_y = I(r$v_y)), id)
	},

	aggregate_v1 = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("aggregate_v1_input.csv")))
		run <- function(method) {
			a <- as.data.frame(dw_aggregate_data(x, value = "value", weight = "weight", by = "Region_Code",
			                                  method = method, pop.coverage = TRUE,
			                                  country.coverage = TRUE))
			cbind(method = method, a[, c("Region_Code", "Aggregate", "Pop_Covered", "Country_Coverage")])
		}
		out_csv(rbind(run("mean"), run("weighted_mean")), id)
	},

	time_window_latest = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("time_window_input.csv")))
		out_csv(dw_apply_time_window(x, start_year = 2016, end_year = 2020,
		                          exemptions = "CCC", exclusions = "DDD"), id)
	},

	time_window_by = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("time_window_by_input.csv")))
		out_csv(dw_apply_time_window(x, start_year = 2015, end_year = 2023,
		                          by = c("INDICATOR", "SEX")), id)
	},

	time_window_warnings = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("time_window_by_input.csv")))
		run <- function(by) {
			w <- character(0)
			r <- withCallingHandlers(
				dw_apply_time_window(x, start_year = 2015, end_year = 2023, by = by),
				warning = function(c) {
					m <- conditionMessage(c)
					if (grepl("more than one INDICATOR", m, fixed = TRUE)) w <<- c(w, "indicators")
					if (grepl("more than one row in their latest year", m, fixed = TRUE)) w <<- c(w, "ties")
					invokeRestart("muffleWarning")
				})
			list(rows = nrow(r), warnings = I(w))
		}
		a <- run(NULL)
		b <- run("INDICATOR")
		s <- run(c("INDICATOR", "SEX"))
		out_json(list(
			rows = list(no_by = a$rows, by_indicator = b$rows, by_indicator_sex = s$rows),
			warnings = list(no_by = a$warnings, by_indicator = b$warnings, by_indicator_sex = s$warnings)
		), id)
	},

	agg_footnote = function(id) {
		out_json(list(text = I(c(
			dw_generate_agg_footnote(12, 20, 0.625),
			dw_generate_agg_footnote(12, 20, 0.375),
			dw_generate_agg_footnote(12, 20, 0.8, start_year = 2015, end_year = 2020),
			dw_generate_agg_footnote(12, 20, 0.8, start_year = 2015),
			dw_generate_agg_footnote(12, 20, 0.8, start_year = 2015, end_year = 2020,
			                      exemptions = c("AAA", "BBB"), exclusions = "CCC"),
			dw_generate_agg_footnote(12, 20, 0.8, exemptions = character(0))
		))), id)
	},

	nestweight_redistribute = function(id) {
		plain()
		x <- as.data.frame(dw_use(fx("nestweight_input.csv")))
		a <- dw_nestweight(x, value = "value", by = "stratum", weight = "weight")
		u <- dw_nestweight(x, value = "value", by = "stratum", new_weight = "unit_adj")
		o <- dw_nestweight(x, value = "value", by = "stratum", weight = "weight",
		                   new_weight = "only_adj", only = x$asked == 1)
		out_csv(data.frame(id = x$id, weight_adj = a$weight_adj, unit_adj = u$unit_adj,
		                   only_adj = o$only_adj), id)
	},

	toolkit_version_stamp = function(id) {
		v <- dw_toolkit_version()
		pkg <- unname(read.dcf(file.path(repo, "r", "DESCRIPTION"), fields = "Version")[1, 1])
		out_json(list(matches_package = identical(v, pkg),
		              # the grammar of tools/check_versions.py: 0.4.3.1 and -rcN are releases too
		              well_formed = grepl("^[0-9]+\\.[0-9]+\\.[0-9]+(\\.[0-9]+)?(-rc[0-9]+)?$", v)), id)
	},

	unicef_allowlist = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		set_state(dw_url_allowlist = NULL)
		empty <- .is_allowlisted_url(case$urls[[1]])
		set_state(dw_url_allowlist = dw_default_unicef_allowlist())
		on.exit(set_state(dw_url_allowlist = NULL))
		out_json(list(patterns = I(dw_default_unicef_allowlist()),
		              matches = I(vapply(case$urls, .is_allowlisted_url, logical(1))),
		              empty_allowlist_matches = empty), id)
	},

	use_region_release_url = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		# An empty allowlist: a URL the rule misses stops there, unfetched.
		set_state(dw_url_allowlist = NULL)
		errs <- lapply(case$urls, function(u) tryCatch({dw_use(u); NULL}, error = identity))
		msgs <- vapply(errs, function(e) if (is.null(e)) "" else conditionMessage(e), character(1))
		refused <- grepl("The region release file is read with", msgs, fixed = TRUE)
		sha <- regmatches(case$urls[[1]], regexpr("[0-9a-f]{40}", case$urls[[1]]))
		out_json(list(
			refused = I(refused),
			envelope = !is.null(errs[[1]]) && is_envelope(errs[[1]]),
			fix_names_commit = grepl(paste0("Fix: dw_groupings(ref = \"", sha, "\")"), msgs[[1]], fixed = TRUE),
			others_reach_allowlist = all(grepl("dw_url_allowlist", msgs[!refused], fixed = TRUE))), id)
	},

	root_resolve_paths = function(id) {
		plain()
		set_state(teamsWrkData = "/cert/wrk", teamsRawData = "/cert/raw", dwMetaData = NULL)
		on.exit(set_state(teamsWrkData = NULL, teamsRawData = NULL))
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		root <- function(k) { r <- dw_root(k); if (is.na(r)) NULL else r }
		meta <- refused(dw_resolve_path(name = "x.csv", sector = "ed", kind = "meta"))
		none <- refused(dw_resolve_path(kind = "wrk"))
		out_json(list(
			roots = list(root("wrk"), root("raw"), root("meta")),
			resolved = I(c(
				dw_resolve_path(name = "x.csv", sector = "ed", kind = "wrk"),
				dw_resolve_path(name = "x.csv", sector = "ed", vintage = "2026-05", kind = "raw"),
				dw_resolve_path(path = "ed//sub/x.csv", kind = "wrk"),
				dw_resolve_path(path = "/ed/x.csv", kind = "wrk"),
				dw_resolve_path(name = "x.csv", kind = "wrk"))),
			unset_root_refused = meta$refused, unset_root_envelope = meta$envelope,
			no_name_or_path_refused = none$refused, no_name_or_path_envelope = none$envelope,
			bad_kind_refused = refused(dw_resolve_path(path = "x.csv", kind = "tmp"))$refused
		), id)
	},

	canonical_paths = function(id) {
		case <- jsonlite::fromJSON(file.path(repo, "conformance", "cases", paste0(id, ".json")),
		                           simplifyVector = FALSE)
		w <- file.path(work, id)
		unlink(w, recursive = TRUE)
		dir.create(w, recursive = TRUE)
		w <- normalizePath(w, winslash = "/")
		at <- function(p) sub("{w}", w, p, fixed = TRUE)
		keys <- c("teamsWrkDataCanonical", "teamsRawDataCanonical", "teamsFolderCanonical", "dwZDrive")
		unset <- function() do.call(set_state, stats::setNames(rep(list(NULL), 4), keys))
		unset()
		on.exit(unset())
		none <- dw_is_canonical(at(case$paths[[2]]))
		set_state(teamsWrkDataCanonical = at("{w}/can/wrk"), dwZDrive = at("{w}/z/060.DW-MASTER"))
		out_json(list(no_roots = none,
		              canonical = I(vapply(case$paths, function(p) dw_is_canonical(at(p)), logical(1)))), id)
	},

	shared_places = function(id) {
		w <- file.path(work, id)
		unlink(w, recursive = TRUE)
		dir.create(w, recursive = TRUE)
		w <- normalizePath(w, winslash = "/")
		put <- function(f, text) {
			dir.create(dirname(file.path(w, f)), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(text), file.path(w, f))
		}
		dw <- "DW (1)+2"
		for (f in c(paste0(dw, "/01/deep/a b.csv"), "z/01/deep/a b.csv", paste0(dw, "/top.csv"), "z/top.csv"))
			put(f, "id,v\nAFG,1\n")
		put(paste0(dw, "-old/x.csv"), "id,v\nAFG,1\n"); put("z/-old/x.csv", "id,v\nAFG,1\n")
		put("z/01/only_z.csv", "id,v\nAFG,3\n")
		put("box-old/x.csv", "id,v\nAFG,5\n"); put(paste0(dw, "/01-old/x.csv"), "id,v\nAFG,9\n")
		put(paste0(dw, "/in/a.csv"), "id,v\nAFG,1\n"); put("z/in/a.csv", "id,v\nAFG,1\n")
		rec <- paste0(dw, "/in/a.csv.provenance.json")
		put(rec, '{"user": "p", "rows": 1, "metadata": {"n": [1, 2]}}\n')
		put("z/in/a.csv.provenance.json",
		    '{"user": "p", "rows": 1, "metadata": {"n": [1, 2]}, "z_copy": {"copied_by": "r", "n": [1]}}\n')
		keys <- c("teamsWrkData", "teamsWrkDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode")
		on.exit(do.call(set_state, stats::setNames(rep(list(NULL), length(keys)), keys)))
		set_state(teamsWrkData = file.path(w, "box"), teamsWrkDataCanonical = file.path(w, dw, "01"),
		          teamsFolderCanonical = file.path(w, dw), dwZDrive = file.path(w, "z"), dw_z_available = TRUE)
		st <- function(f, ...) dw_verify_z(file.path(w, f), ...)
		read <- function(f) as.integer(suppressWarnings(dw_use(file.path(w, f)))$v[1])
		deep <- st(paste0(dw, "/01/deep/a b.csv"))
		res <- list(deep = deep$status, top = st(paste0(dw, "/top.csv"))$status,
		            beside_the_root = st(paste0(dw, "-old/x.csv"))$status,
		            z_path = endsWith(deep$z_path %||% "", "/z/01/deep/a b.csv"),
		            marked_record = st(rec)$status, marked_record_sha = st(rec, compare = "sha256")$status)
		set_state(dw_mode = "producer")
		res$producer_reads <- read("box/deep/a b.csv")
		set_state(dw_mode = "reviewer")
		res$reviewer_reads <- read("box/deep/a b.csv")
		res$reviewer_reads_z <- read("box/only_z.csv")
		res$reviewer_reads_beside <- read("box-old/x.csv")
		set_state(dw_mode = NULL)
		got <- dw_fetch_inputs(file.path(w, "local"), "in")
		res$inputs <- I(paste(got$file, got$teams, got$z))
		put("z/in/a.csv.provenance.json", '{"user": "q", "rows": 1, "metadata": {"n": [1, 2]}, "z_copy": {}}\n')
		res$other_record_refused <- !is.null(tryCatch({dw_fetch_inputs(file.path(w, "local"), "in"); NULL}, error = identity))
		out_json(res, id)
	},

	verify_z_mirror = function(id) {
		w <- file.path(work, id)
		unlink(w, recursive = TRUE)
		for (s in c("teams", "z", "other")) dir.create(file.path(w, s), recursive = TRUE)
		w <- normalizePath(w, winslash = "/")
		put <- function(f, text) writeBin(charToRaw(text), file.path(w, f))
		put("teams/a.csv", "id\n1\n"); put("z/a.csv", "id\n1\n")
		put("teams/b.csv", "id\n1\n"); put("z/b.csv", "id\n2\n")
		put("teams/c.csv", "id\n1\n"); put("z/c.csv", "id\n10\n")
		put("teams/d.csv", "id\n1\n"); put("other/e.csv", "id\n1\n")
		keys <- c("teamsFolderCanonical", "dwZDrive", "dw_z_available")
		on.exit(do.call(set_state, stats::setNames(rep(list(NULL), 3), keys)))
		set_state(teamsFolderCanonical = file.path(w, "teams"), dwZDrive = file.path(w, "z"),
		          dw_z_available = TRUE)
		st <- function(f, cmp) dw_verify_z(file.path(w, f), compare = cmp)
		a <- st("teams/a.csv", "size"); cc <- st("teams/c.csv", "size")
		res <- list(
			size = I(c(a$status, st("teams/b.csv", "size")$status, cc$status,
			           st("teams/d.csv", "size")$status, st("other/e.csv", "size")$status)),
			sha256 = I(c(st("teams/a.csv", "sha256")$status, st("teams/b.csv", "sha256")$status)),
			z_path_is_the_copy = endsWith(a$z_path, "/z/a.csv"),
			sizes = I(c(cc$primary_size, cc$z_size)),
			bad_compare_refused = !is.null(tryCatch({st("teams/a.csv", "md5"); NULL}, error = identity)))
		set_state(dw_z_available = FALSE)
		res$z_unavailable <- st("teams/a.csv", "size")$status
		out_json(res, id)
	},

	collab_project_file = function(id) {
		w <- file.path(work, id)
		unlink(w, recursive = TRUE)
		for (s in c("outer/repo/.git", "outer/repo/sub/deeper", "outer/repo/out", "bad/.git"))
			dir.create(file.path(w, s), recursive = TRUE)
		w <- normalizePath(w, winslash = "/")
		repo_dir <- file.path(w, "outer", "repo")
		sc <- file.path(repo_dir, "out", "x.csv.provenance.json")
		writeBin(charToRaw('{\n  "path": "x.csv",\n  "sha256": "abc"\n}\n'), sc)
		writeBin(charToRaw("collaboration: weird\n"), file.path(w, "bad", "cso_project.yml"))
		old <- Sys.getenv(c("USERNAME", "USER"), unset = NA)
		Sys.setenv(USERNAME = "certify", USER = "certify")
		on.exit({
			for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, as.list(old[k]))
			plain()
		})
		plain()
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		deeper <- file.path(repo_dir, "sub", "deeper")
		before <- dw_collaboration(root = deeper)
		outer <- dw_set_collaboration("multi-producer", root = file.path(w, "outer"), baseline = FALSE,
		                              verbose = FALSE)
		stops_at_git <- dw_collaboration(root = deeper)
		first <- dw_set_collaboration("multi-producer", root = repo_dir, members = c("ann", "bob"),
		                              verbose = FALSE)
		after <- dw_collaboration(root = deeper)
		second <- dw_set_collaboration("multi-producer", root = repo_dir, members = c("ann", "bob"),
		                               verbose = FALSE)
		pf <- file.path(repo_dir, "cso_project.yml")
		raw <- readBin(pf, "raw", file.size(pf))
		text <- strsplit(rawToChar(raw), "\n", fixed = TRUE)[[1]]
		prov <- jsonlite::fromJSON(sc, simplifyVector = FALSE)
		bad_model <- refused(dw_set_collaboration("solo", root = repo_dir, verbose = FALSE))
		no_root <- refused(dw_set_collaboration("multi-producer", root = file.path(w, "absent"),
		                                        verbose = FALSE))
		bad_file <- refused(dw_collaboration(root = file.path(w, "bad")))
		set_state(dw_mode = "reviewer")
		reviewer <- refused(dw_set_collaboration("single-producer", root = repo_dir, verbose = FALSE))
		set_state(dw_mode = NULL)
		out_json(list(
			before = before, outer_sidecars_updated = outer$sidecars_updated,
			stops_at_git = stops_at_git, after = after,
			first = list(changed = first$project_file_changed, found = first$sidecars_found,
			             updated = first$sidecars_updated),
			second = list(changed = second$project_file_changed, found = second$sidecars_found,
			              updated = second$sidecars_updated),
			project_file = I(text[!grepl("^collaboration_since:", text)]),
			project_file_cr_bytes = sum(raw == as.raw(0x0d)),
			sidecar_keys = I(sort(names(prov))), sidecar_sha256 = prov$sha256,
			baseline_collaboration = prov$baseline$collaboration, baseline_by = prov$baseline$by,
			baseline_at_ok = grepl("^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\dZ$",
			                       prov$baseline$at %||% ""),
			bad_model_refused = bad_model$refused, bad_model_envelope = bad_model$envelope,
			no_root_refused = no_root$refused, no_root_envelope = no_root$envelope,
			bad_file_refused = bad_file$refused, bad_file_envelope = bad_file$envelope,
			reviewer_refused = reviewer$refused, reviewer_envelope = reviewer$envelope
		), id)
	},

	review_profile_checks = function(id) {
		plain()
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(file.path(d, "repo", ".git"), recursive = TRUE)
		p <- dw_profile_create("certproj", output_path = file.path(d, "repo"), verbose = FALSE)
		good <- as.data.frame(dw_profile_review(p, verbose = FALSE))
		bare <- file.path(d, "bare.R")
		writeLines("x <- 1", bare)
		b <- as.data.frame(dw_profile_review(bare, verbose = FALSE))
		lax <- as.data.frame(dw_profile_review(bare, require_dw_mode = FALSE, verbose = FALSE))
		e <- tryCatch({dw_profile_review(file.path(d, "absent.R"), verbose = FALSE); NULL},
		              error = identity)
		# R names its last check "Packages block", Python "Imports block": the same check.
		chk <- sub("^Packages block$", "dependencies block", good$check)
		out_json(list(checks = I(chk), generated = I(good$status), bare = I(b$status),
		              bare_lax = I(lax$status), missing_refused = !is.null(e),
		              missing_envelope = !is.null(e) && is_envelope(e)), id)
	},

	api_cached_read = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(file.path(d, "_apis", "wb"), recursive = TRUE)
		writeBin(charToRaw("REF_AREA,value\nAAA,1\nBBB,2\n"), file.path(d, "_apis", "wb", "pop.csv"))
		refused <- function(expr) {
			e <- tryCatch({force(expr); NULL}, error = identity)
			list(refused = !is.null(e), envelope = !is.null(e) && is_envelope(e))
		}
		plain()
		on.exit({set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()})
		unset <- refused(dw_api_fetch("wb", "pop"))
		# An empty sandbox: the copy is found in the deposit.
		set_state(teamsRawData = file.path(d, "sandbox"), teamsRawDataCanonical = d)
		x <- as.data.frame(dw_api_fetch("wb", "pop"))
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
		rv <- as.data.frame(dw_api_fetch("wb", "pop"))
		missing <- refused(dw_api_fetch("wb", "absent"))
		wrong_ext <- refused(dw_api_fetch("wb", "pop", ext = "parquet"))
		out_json(list(rows = nrow(x), columns = I(names(x)), value = I(x$value),
		              reviewer_reads = nrow(rv) == 2,
		              missing_refused = missing$refused, missing_envelope = missing$envelope,
		              wrong_ext_refused = wrong_ext$refused,
		              unset_root_refused = unset$refused, unset_root_envelope = unset$envelope), id)
	},

	# A frozen copy against its record and the call (#307, #607): see the
	# case's notes.
	fetch_frozen = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		src <- file.path(d, "src.csv")
		writeBin(charToRaw("id,v\n004,1.0\n005,2.5\n"), src)
		body <- "id,v\n004,1\n005,2.5\n"
		a <- "https://x.org/a.csv"; b <- "https://x.org/b.csv"
		put <- function(api, key, meta, text = body) {
			f <- file.path(d, "_apis", api, paste0(key, ".csv"))
			dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
			writeBin(charToRaw(text), f)
			jsonlite::write_json(list(sha256 = digest::digest(body, "sha256", serialize = FALSE), metadata = meta),
			                     paste0(f, ".provenance.json"), auto_unbox = TRUE)
		}
		step <- function(...) {
			dw_warnings(clear = TRUE)
			stopped <- tryCatch({suppressWarnings(suppressMessages(dw_api_fetch(...))); FALSE}, error = function(e) TRUE)
			got <- dw_warnings(clear = TRUE)$code
			if (length(got)) got[length(got)] else if (stopped) "refused" else "silent"
		}
		plain()
		on.exit({set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()}, add = TRUE)
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
		res <- list()
		res$first <- step("csv", "live", url = src)
		res$again <- step("csv", "live", url = src)
		put("csv", "c", list(request = list(url = a)))
		res$other_url <- step("csv", "c", url = b)
		res$ignored <- step("csv", "c", url = b, ignore_args = "url")
		res$nothing_asked <- step("csv", "c")
		put("csv", "s", list(request = list(url = paste0(a, "?api_key=<redacted>&y=1"))))
		res$new_secret <- step("csv", "s", url = paste0(a, "?api_key=other&y=1"))
		put("github_raw", "g", list(request = list(owner_repo = "o/r", path = "a.csv", ref = "v1")))
		res$default_ref <- step("github_raw", "g", owner_repo = "o/r", path = "a.csv")
		put("csv", "o", list(fetch_args = paste0("url=", a)))
		res$old_text_same <- step("csv", "o", url = a)
		res$old_text_other <- step("csv", "o", url = b)
		put("csv", "o", list(fetch_args = list(url = a)))
		res$old_object_same <- step("csv", "o", url = a)
		put("csv", "n", list(api = "csv"))
		res$no_arguments <- step("csv", "n", url = a)
		put("csv", "e", list(request = list(url = a)), gsub("\n", "\r\n", body, fixed = TRUE))
		res$line_endings <- step("csv", "e", url = a)
		put("csv", "e", list(request = list(url = a)), sub("2.5", "9.5", body, fixed = TRUE))
		res$edited <- step("csv", "e", url = a)
		set_state(dw_apis_allowed = NULL)
		res$no_flag <- step("csv", "absent", url = a)
		set_state(dw_mode = "producr", dw_apis_allowed = TRUE)
		res$unknown_mode <- step("csv", "absent", url = a)
		meta <- jsonlite::read_json(file.path(d, "_apis", "csv", "live.csv.provenance.json"))$metadata
		out_json(c(res, list(
			record_keys = I(sort(names(meta), method = "radix")),
			request_is_url = identical(meta$request, list(url = src)),
			request_hash = identical(meta$request_sha256,
			                         digest::digest(enc2utf8(paste0("url\t", src, "\n")), "sha256", serialize = FALSE)))), id)
	},

	# A publisher's session stops where the two places do not agree (#604).
	publish_check = function(id) {
		w <- file.path(.cert_fresh(id), "p")
		plain()
		on.exit({.cert_publish_unset(); plain()}, add = TRUE)
		res <- list()
		both <- function(name, change = NULL, path = NULL) {
			p <- .cert_publish_project(w)
			if (!is.null(change)) change(p)
			f <- if (is.null(path)) file.path(p$teams, "a.csv") else path
			res[[name]] <<- I(c(.cert_publish_step(f, "publisher"), .cert_publish_step(f, "producer")))
		}
		drop <- function(place, name) function(p) unlink(file.path(p[[place]], name))
		at <- function(...) file.path(w, ...)
		both("ready")
		both("by_z_path", path = at("z/wrk/s1/a.csv"))
		both("by_project_path", function(p) set_state(teamsWrkData = at("box")), at("box/s1/a.csv"))
		both("file_not_on_z", drop("z", "a.csv"))
		both("file_not_in_deposit", drop("teams", "a.csv"))
		both("record_not_on_z", drop("z", "a.csv.provenance.json"))
		both("record_not_in_deposit", drop("teams", "a.csv.provenance.json"))
		both("files_differ", function(p) .cert_put(file.path(p$z, "a.csv"), "id,v\na,9\n"))
		both("records_differ", function(p) .cert_put(file.path(p$z, "a.csv.provenance.json"), '{"user": "x"}\n'))
		both("two_problems", path = at("teams/wrk/s1/b.csv"))
		both("record_of_another_file", path = at("teams/wrk/s1/sub/c.csv"))
		both("office_file_changed", path = at("teams/wrk/s1/sub/d.xlsx"))
		both("z_away", function(p) set_state(dw_z_available = FALSE))
		both("no_z", function(p) set_state(dwZDrive = NULL, dw_z_available = NULL))
		both("no_place", function(p) .cert_put(at("alone.csv"), "a\n"), at("alone.csv"))
		both("no_file", path = at("none.csv"))
		p <- .cert_publish_project(w)
		f <- file.path(p$teams, "a.csv")
		res$reviewer <- .cert_publish_step(f, "reviewer")
		res$no_mode <- .cert_publish_step(f, NULL)
		res$unknown_mode <- .cert_publish_step(f, "reviewr")
		res$kept_by_others <- dir.exists(p$records)
		res$live_producer <- .cert_publish_step(f, "producer", dry_run = FALSE)
		res$live_publisher <- .cert_publish_step(f, "publisher", dry_run = FALSE)
		res$kept_by_publisher <- I(sort(list.files(p$records, recursive = TRUE), method = "radix"))
		set_state(dw_mode = "publisher")
		dw_warnings(clear = TRUE)
		new <- file.path(p$teams, "n.csv")
		tryCatch(suppressMessages(dw_save(data.frame(id = "a", v = 1L), new)), error = function(e) NULL)
		res$save <- paste(dw_warnings(clear = TRUE)$code, collapse = " ")
		res$saved <- file.exists(new)
		out_json(res, id)
	},

	# Where dw_use finds a file: one read a step, and its codes.
	use_places = function(id) {
		w <- file.path(.cert_fresh(id), "p")
		at <- function(...) file.path(w, ...)
		plain()
		on.exit({set_state(dw_mode = NULL, teamsFolder = NULL, teamsFolderCanonical = NULL, teamsWrkData = NULL,
		                   teamsWrkDataCanonical = NULL, dwZDrive = NULL, dw_z_available = NULL); plain()}, add = TRUE)
		for (d in c("box/wrk", "box/other", "teams/wrk", "teams/other", "z/wrk", "z/other")) dir.create(at(d), recursive = TRUE)
		for (f in c("teams/wrk/t.csv", "z/wrk/z.csv", "teams/other/o.csv", "z/other/o.csv")) .cert_put(at(f), "id,v\na,1\n")
		set_state(teamsFolder = at("box"), teamsFolderCanonical = at("teams"), teamsWrkData = at("box/wrk"),
		          teamsWrkDataCanonical = at("teams/wrk"), teamsRawData = NULL, teamsRawDataCanonical = NULL, dwZDrive = at("z"))
		step <- function(mode, z, path, ...) {
			set_state(dw_mode = mode, dw_z_available = z)
			dw_warnings(clear = TRUE)
			ok <- tryCatch({suppressWarnings(suppressMessages(dw_use(at(path), ...))); TRUE}, error = function(e) FALSE)
			codes <- paste(dw_warnings(clear = TRUE)$code, collapse = " ")
			if (nzchar(codes)) codes else if (ok) "ok" else "refused"
		}
		out_json(list(
			z_away_in_deposit = step("reviewer", FALSE, "box/wrk/t.csv"),
			z_away_only_on_z = step("reviewer", FALSE, "box/wrk/z.csv"),
			z_here_not_on_z = step("reviewer", TRUE, "box/wrk/t.csv"),
			deposit_path_only_on_z = step("reviewer", TRUE, "teams/wrk/z.csv"),
			own_path_only_on_z = step("reviewer", TRUE, "box/wrk/z.csv"),
			producer_own_folder = step("producer", TRUE, "box/other/o.csv"),
			producer_no_fallback = step("producer", TRUE, "box/other/o.csv", fallback_canonical = FALSE),
			reviewer_own_folder = step("reviewer", TRUE, "box/other/o.csv"),
			publisher_only_on_z = step("publisher", TRUE, "teams/wrk/z.csv"),
			z_path = step("reviewer", TRUE, "z/wrk/z.csv")), id)
	},

	# The publisher's report, and the record it is made from (#604).
	publish_report = function(id) {
		w <- file.path(.cert_fresh(id), "p")
		plain()
		on.exit({.cert_publish_unset(); plain()}, add = TRUE)
		p <- .cert_publish_project(w)
		dir.create(p$records, recursive = TRUE)
		.cert_put(file.path(p$records, "review.yml"), paste0(
			'files:\n  "a.csv":\n    status: same rows\n    producer: "ana"\n    reviewer: "carla"\n',
			'    deposited: {sha256: "', p$sha$a, '", rows: 1}\n    reviewed: {sha256: null, rows: 1}\n',
			'  "sub/c.csv":\n    status: same\n    producer: "ana"\n    reviewer: "dan"\n',
			'    deposited: {sha256: "', strrep("0", 64), '", rows: 1}\n    reviewed: {sha256: null, rows: 1}\n'))
		steps <- vapply(c("a.csv", "b.csv", "sub/c.csv", "sub/d.xlsx"), function(f) .cert_publish_step(file.path(p$teams, f), "publisher"), "")
		lines <- readLines(file.path(p$records, "report_publisher.md"), encoding = "UTF-8")
		lines[startsWith(lines, "> - **Checked by:**")] <- "> - **Checked by:** (who and when)"
		kept <- jsonlite::read_json(file.path(p$records, "publish/b.csv.json"))
		fields <- c("format", "file", "folder", "decision", "codes", "indicator", "vintage", "sector", "endpoint", "dry_run",
		            "submitted", "sha256", "record_describes_file", "produced_by", "produced_at", "produced_with", "review",
		            "reviewed_by", "teams", "z", "same", "inputs_named", "fetches", "acknowledged", "problems")
		out_json(list(steps = I(unname(steps)), record = kept[fields], report = I(lines)), id)
	},

	# An overwrite keeps the copy it replaces (#601): see the case's notes.
	# A producer's save reaches the deposit and Z:, nobody else's does.
	produced_report = function(id) {
		w <- .cert_fresh(id)
		roots <- file.path(w, c("sandbox", "teams/wrk", "z/wrk"))
		for (p in c(roots, file.path(w, "z2"))) dir.create(p, recursive = TRUE)
		writeBin(charToRaw("a file"), file.path(w, "z2", "wrk"))
		plain()
		keys <- c("teamsWrkData", "teamsWrkDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode",
		          "dw_records_dir")
		on.exit({do.call(set_state, stats::setNames(rep(list(NULL), length(keys)), keys)); plain()}, add = TRUE)
		save <- function(rel, add = 0L, isid = "id", ...) suppressWarnings(suppressMessages(dw_save(
			data.frame(id = c("a", "b"), v = c(1L + add, 2L)), file.path(roots[1], rel), isid = isid, overwrite = TRUE, force = TRUE, ...)))
		lines <- function(rel) {
			file <- file.path(w, "records", rel)
			stopifnot(!any(readBin(file, "raw", n = 1e6) == as.raw(13L)))
			x <- gsub(.dw_current_user(), "<user>", readLines(file, encoding = "UTF-8"), fixed = TRUE)
			x <- gsub("\"[0-9a-f]{64}\"", "\"<sha>\"", x)
			x <- gsub("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z", "<time>", x)
			gsub("R [0-9.]+, cso-toolkit [0-9.]+", "<with>", x)
		}
		z <- function() set_state(dwZDrive = file.path(w, "z"), dw_z_available = TRUE)
		set_state(teamsWrkData = roots[1], teamsWrkDataCanonical = roots[2], teamsFolderCanonical = file.path(w, "teams"),
		          dw_mode = "producer", dw_records_dir = file.path(w, "records"))
		z()
		save("s1/gone.csv")
		save("s1/a.csv")
		save("s1/a.csv", 1L, vintage = "2026", metadata = list(inputs = list(
			list(file = "x.csv", sha256 = strrep("a", 64)), list(file = "y z.csv", sha256 = strrep("b", 64)))))
		unlink(file.path(roots, "s1", rep(c("gone.csv", "gone.csv.provenance.json"), each = 3L)))
		save("s1/c.csv")
		save("s1/c.csv")
		set_state(dw_z_available = FALSE)
		save("s1/sub/b.csv", isid = c("id", "v"))
		set_state(dwZDrive = file.path(w, "z2"), dw_z_available = TRUE)
		save("s1/d.csv")
		z()
		save("s1/e.csv", provenance = FALSE)
		set_state(dwZDrive = NULL, dw_z_available = NULL)
		save("s2/a.csv")
		out_json(list(entries = lines("s1/produced.yml"), report = lines("s1/report_producer.md"), no_z = lines("s2/report_producer.md")), id)
	},

	save_places = function(id) {
		w <- file.path(work, id)
		unlink(w, recursive = TRUE)
		dir.create(file.path(w, "scratch"), recursive = TRUE)
		w <- normalizePath(w, winslash = "/")
		roots <- file.path(w, c("sandbox", "teams/wrk", "z/wrk"))
		for (p in roots) dir.create(file.path(p, "ed"), recursive = TRUE)
		at <- function(i, name) file.path(roots[i], "ed", paste0(name, ".csv"))
		both <- function(f) paste0(f, c("", ".provenance.json"))
		step <- function(path, value, ...) {
			dw_warnings(clear = TRUE)
			ok <- tryCatch({
				suppressWarnings(suppressMessages(dw_save(data.frame(id = "a", v = value), path, ...)))
				TRUE
			}, error = function(e) FALSE)
			codes <- paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")
			if (!ok && !nzchar(codes)) "refused" else codes
		}
		values <- function(name) {
			fs <- Filter(file.exists, vapply(1:3, at, "", name = name))
			paste(vapply(fs, function(f) as.integer(utils::read.csv(f)$v[1]), 1L), collapse = " ")
		}
		bytes <- function(f) paste(as.character(readBin(f, "raw", file.size(f))), collapse = "")
		same <- function(name) all(vapply(1:2, function(x)
			length(unique(vapply(1:3, function(i) bytes(both(at(i, name))[x]), ""))) == 1L, NA))
		drop <- function(name, places) for (i in places) unlink(both(at(i, name)))
		plain()
		keys <- c("teamsWrkData", "teamsWrkDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode")
		on.exit({do.call(set_state, stats::setNames(rep(list(NULL), length(keys)), keys)); plain()}, add = TRUE)
		set_state(teamsWrkData = roots[1], teamsWrkDataCanonical = roots[2], teamsFolderCanonical = file.path(w, "teams"),
		          dwZDrive = file.path(w, "z"), dw_z_available = TRUE, dw_mode = "producer")
		k <- at(1, "k")
		step(k, 1L)
		res <- list(first_files = length(list.files(w, recursive = TRUE, all.files = TRUE)), first_same = same("k"),
		            second = step(k, 2L))
		drop("k", 1)
		file.rename(both(at(3, "k")), file.path(w, c("held", "held.json")))
		res$deposit_only <- step(k, 2L)
		drop("k", 2)
		file.rename(file.path(w, c("held", "held.json")), both(at(3, "k")))
		res$z_only <- step(k, 2L)
		res$overwrite_no_force <- step(k, 2L, overwrite = TRUE)
		res$left <- values("k")
		res$forced <- step(k, 2L, overwrite = TRUE, force = TRUE)
		res$forced_values <- values("k")
		res$forced_same <- same("k")
		dir.create(file.path(w, "z2"))
		writeBin(charToRaw("a file"), file.path(w, "z2", "wrk"))
		set_state(dwZDrive = file.path(w, "z2"))
		res$z_fails <- step(at(1, "f"), 1L)
		res$z_fails_deposited <- all(file.exists(both(at(2, "f"))))
		set_state(dwZDrive = file.path(w, "z"))
		res$scratch <- step(file.path(w, "scratch", "s.csv"), 1L)
		res$scratch_wrote <- length(list.files(file.path(w, "scratch")))
		step(at(2, "dep"), 5L)
		res$allow <- values("dep")
		res$straight_on_z <- step(at(3, "sz"), 6L)
		res$straight_on_z_wrote <- values("sz")
		res$straight_on_z_allowed <- step(at(3, "sz"), 6L, allow_canonical_write = TRUE)
		res$straight_on_z_values <- values("sz")
		set_state(dw_z_available = FALSE)
		res$z_away <- step(at(1, "away"), 1L)
		res$z_away_values <- values("away")
		res$z_away_in_deposit <- step(at(2, "away2"), 1L)
		set_state(dw_z_available = NULL)
		res$z_not_set <- step(at(1, "unset"), 1L)
		set_state(dw_z_available = TRUE, dwZDrive = w)
		res$deposit_on_z <- step(at(2, "dz"), 1L)
		set_state(dwZDrive = file.path(w, "z"), dw_mode = "reviewer")
		step(k, 3L)
		res$reviewer <- values("k")
		res$reviewer_allow <- step(at(2, "ra"), 7L, allow_canonical_write = TRUE)
		file.copy(both(at(2, "ra")), both(at(1, "ra")))
		res$reviewer_allow_values <- values("ra")
		res$reviewer_allow_same <- same("ra")
		drop("ra", 1:2)
		res$reviewer_allow_z_only <- step(at(2, "ra"), 8L, allow_canonical_write = TRUE)
		set_state(dw_mode = NULL)
		step(at(2, "na"), 9L, allow_canonical_write = TRUE)
		res$no_mode_allow <- values("na")
		set_state(dw_mode = NULL)
		step(at(1, "n"), 4L)
		res$no_mode <- values("n")
		out_json(res, id)
	},

	# A producer's fetch reaches the deposit and Z:, a reviewer's does not.
	fetch_places = function(id) {
		w <- file.path(work, id)
		unlink(w, recursive = TRUE)
		dir.create(w, recursive = TRUE)
		w <- normalizePath(w, winslash = "/")
		roots <- file.path(w, c("sandbox", "teams/raw", "z/raw"))
		for (p in roots) dir.create(p, recursive = TRUE)
		src <- file.path(w, "src.csv")
		at <- function(i, key) file.path(roots[i], "_apis", "csv", paste0(key, ".csv"))
		got <- NA_integer_
		step <- function(key, value, ...) {
			writeBin(charToRaw(sprintf("id,v\na,%d\n", value)), src)
			dw_warnings(clear = TRUE)
			x <- tryCatch(suppressWarnings(suppressMessages(dw_api_fetch("csv", key, url = src, ...))), error = function(e) NULL)
			codes <- dw_warnings(clear = TRUE)$code
			if (is.null(x)) return("refused")
			got <<- as.integer(x$v[[1]])
			paste(sort(unique(codes), method = "radix"), collapse = " ")
		}
		value <- function(f) as.integer(utils::read.csv(f)$v[1])
		bytes <- function(f) paste(as.character(readBin(f, "raw", file.size(f))), collapse = "")
		same <- function(key) all(vapply(c("", ".provenance.json"), function(x)
			length(unique(vapply(1:3, function(i) bytes(paste0(at(i, key), x)), ""))) == 1L, NA))
		kept <- function(key) paste(vapply(1:3, function(i)
			length(list.files(file.path(roots[i], "_apis", "csv", "_superseded"), pattern = paste0("^", key, "__"))), 1L), collapse = " ")
		files <- function() list.files(w, recursive = TRUE, all.files = TRUE)
		plain()
		keys <- c("teamsRawData", "teamsRawDataCanonical", "teamsFolderCanonical", "dwZDrive", "dw_z_available", "dw_mode",
		          "dw_apis_allowed")
		on.exit({do.call(set_state, stats::setNames(rep(list(NULL), length(keys)), keys)); plain()}, add = TRUE)
		set_state(teamsRawData = roots[1], teamsRawDataCanonical = roots[2], teamsFolderCanonical = file.path(w, "teams"),
		          dwZDrive = file.path(w, "z"), dw_z_available = TRUE, dw_mode = "producer", dw_apis_allowed = TRUE)
		res <- list(first = step("k", 1))
		res$first_files <- length(files()) - 1L
		res$first_same <- same("k")
		res$again <- step("k", 9, overwrite = TRUE)
		res$again_values <- paste(vapply(1:3, function(i) value(at(i, "k")), 1L), collapse = " ")
		res$again_same <- same("k")
		res$kept <- kept("k")
		writeBin(charToRaw("id,v\na,5\n"), at(3, "only"))
		res$z_only <- step("only", 6)
		res$z_only_left <- paste(value(at(3, "only")), sum(file.exists(at(1, "only"), at(2, "only"))))
		res$z_only_overwrite <- step("only", 6, overwrite = TRUE)
		res$z_only_kept <- kept("only")
		dir.create(file.path(w, "z2", "raw"), recursive = TRUE)
		writeBin(charToRaw("a file"), file.path(w, "z2", "raw", "_apis"))
		set_state(dwZDrive = file.path(w, "z2"))
		res$z_fails <- step("f", 3)
		res$z_fails_deposited <- all(file.exists(paste0(at(2, "f"), c("", ".provenance.json"))))
		set_state(dwZDrive = file.path(w, "z"), dw_mode = "reviewer", dw_apis_allowed = FALSE)
		before <- length(files())
		step("k", 9)
		res$reviewer_reads <- got
		res$reviewer_fetches <- step("new", 1)
		res$reviewer_overwrites <- step("k", 1, overwrite = TRUE)
		res$reviewer_wrote <- length(files()) - before
		out_json(res, id)
	},

	fetch_kept = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(file.path(d, "_apis", "csv"), recursive = TRUE)
		src <- file.path(d, "src.csv")
		writeBin(charToRaw("id,v\na,9\n"), src)
		body <- charToRaw("id,v\na,1\n"); at <- "2026-12-01T05:31:00Z"
		sha <- digest::digest(body, "sha256", serialize = FALSE)
		f <- file.path(d, "_apis", "csv", "k.csv")
		rec <- paste0(f, ".provenance.json")
		writeBin(body, f)
		jsonlite::write_json(list(sha256 = sha, user = "ana", metadata = list(fetched_at = at, request = list(url = src))),
		                     rec, auto_unbox = TRUE)
		kept <- file.path(d, "_apis", "csv", "_superseded")
		step <- function(...) {
			dw_warnings(clear = TRUE)
			x <- tryCatch(suppressWarnings(suppressMessages(dw_api_fetch("csv", "k", ...))), error = function(e) NULL)
			got <- dw_warnings(clear = TRUE)$code
			if (is.null(x)) return(list(value = "refused", code = "refused"))
			list(value = as.integer(x$v[[1]]), code = if (length(got)) got[length(got)] else "silent")
		}
		plain()
		on.exit({set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()}, add = TRUE)
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
		one <- step(url = src, overwrite = TRUE)
		names <- sort(list.files(kept), method = "radix")
		prev <- jsonlite::read_json(rec)$metadata$previous_fetch
		res <- list(
			code = one$code, kept = I(names), same_bytes = identical(readBin(file.path(kept, names[[1]]), "raw", 1000), body),
			previous_names_it = identical(prev[c("sha256", "user", "fetched_at", "kept_as")],
				list(sha256 = sha, user = "ana", fetched_at = at, kept_as = paste0("_superseded/", names[[1]]))),
			current = one$value, earlier = step(fetched_at = at)$value, earlier_by_day = step(fetched_at = "2026-12-01")$value,
			wrong_time = step(fetched_at = "2025-01-01")$value, not_a_time = step(fetched_at = "yesterday")$value,
			with_overwrite = step(fetched_at = at, overwrite = TRUE)$value)
		Sys.sleep(1.1)                     # the next fetch has a time of its own
		res$same_answer_code <- step(url = src, overwrite = TRUE)$code
		names <- list.files(kept)
		hist <- dw_api_inventory(history = TRUE, verbose = FALSE)
		out_json(c(res, list(
			data_files = sum(endsWith(names, ".csv")), records = sum(endsWith(names, ".json")),
			listed = nrow(dw_api_inventory(verbose = FALSE)), history = nrow(hist), history_current = I(hist$current),
			history_first_at = hist$fetched_at[[1]], history_first_by = hist$fetched_by[[1]])), id)
	},

	# A source of the caller's own (#608): see the case's notes.
	fetch_own_source = function(id) {
		d <- .cert_fresh(id)
		n <- 0
		f <- function() {n <<- n + 1; data.frame(iso = c("AAA", "BBB"), v = c(1, 2.5))}
		step <- function(key = "k", api = "my_source", fetch = f, ...) {
			dw_warnings(clear = TRUE)
			ok <- tryCatch({
				x <- suppressWarnings(suppressMessages(dw_api_fetch(api, key, fetch = fetch, ...)))
				identical(as.character(x$iso), c("AAA", "BBB")) && all(x$v == c(1, 2.5))
			}, error = function(e) FALSE)
			got <- dw_warnings(clear = TRUE)$code
			if (length(got)) got[length(got)] else if (ok) "silent" else "refused"
		}
		ask <- list(year = 2025, token = "abc", geo = c("A", "B"))
		plain()
		on.exit({set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()}, add = TRUE)
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
		folder <- file.path(d, "_apis", "my_source")
		meta <- function(k) jsonlite::read_json(file.path(folder, paste0(k, ".csv.provenance.json")))$metadata
		res <- list(defaults = step("plain"), defaults_again = step("plain"))
		res$defaults_request <- meta("plain")$request
		res$first <- step(request = ask)
		res$again <- step(request = ask)
		res$calls_1 <- n
		rec <- meta("k")
		res <- c(res, list(
			request = rec$request, token = rec$fetch_args$token, request_sha256 = rec$request_sha256,
			bytes = rawToChar(readBin(file.path(folder, "k.csv"), "raw", 1000)),
			other_year = step(request = list(year = 2024, geo = c("A", "B"))), no_list = step(request = list(year = 2025)),
			no_list_ignored = step(request = list(year = 2025), ignore_args = "geo"), no_request = step(),
			request_only = step(fetch = NULL, request = ask), overwrite = step(request = ask, overwrite = TRUE)))
		res$calls_2 <- n
		res <- c(res, list(builtin = step(api = "uis"), bad_name = step(api = "a.b"), other_argument = step("n", url = "x"),
		                   no_table = step("n", fetch = function() NULL)))
		res$nothing_frozen <- !file.exists(file.path(folder, "n.csv"))
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE)
		res$reviewer <- step(request = ask)
		res$reviewer_no_copy <- step("n")
		res$calls_3 <- n
		out_json(res, id)
	},

	# How old a frozen fetch is (#603): see the case's notes.
	fetch_age = function(id) {
		d <- .cert_fresh(id)
		made <- .cert_aged(d)
		was <- Sys.getenv("CSO_RUN_DIR", unset = NA)
		Sys.unsetenv("CSO_RUN_DIR")
		plain()
		on.exit({
			if (is.na(was)) Sys.unsetenv("CSO_RUN_DIR") else Sys.setenv(CSO_RUN_DIR = was)
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_fetch_max_age = NULL, dw_fetch_max_spread = NULL); plain()
		}, add = TRUE)
		step <- function(key, mode = "producer", age = NULL, spread = NULL, ...) {
			set_state(dw_mode = mode, dw_apis_allowed = mode == "producer", dw_fetch_max_age = age, dw_fetch_max_spread = spread)
			dw_warnings(clear = TRUE)
			ok <- tryCatch({suppressWarnings(suppressMessages(dw_api_fetch("csv", key, ...))); TRUE}, error = function(e) FALSE)
			if (!ok) return("refused")
			w <- dw_warnings(clear = TRUE)
			if (nrow(w)) paste(w$code, w$level, collapse = " ") else "silent"
		}
		run <- function(name) {
			dir.create(file.path(d, name))
			Sys.setenv(CSO_RUN_DIR = file.path(d, name))
			file.path(d, name, "fetches.jsonl")
		}
		set_state(teamsRawData = d, teamsRawDataCanonical = d)
		inv <- dw_api_inventory(verbose = FALSE)
		lim <- c(csv = 365)
		res <- list(
			keys = I(inv$fetch_key), ages = I(inv$age_days), defaults = step("old"), limit = step("old", age = lim),
			limit_reviewer = step("old", "reviewer", age = lim), limit_new = step("new", age = lim), one_number = step("old", age = 365),
			other_source = step("old", age = c(uis = 1)), chosen = step("old", age = lim, fetched_at = made$old$at),
			no_time = step("bare", age = 1), bad_age = step("old", age = c(csv = "x")), bad_spread = step("old", spread = "x"))
		f <- run("run1")
		res$run <- vapply(c("new", "near", "old", "old"), step, "", USE.NAMES = FALSE)
		lines <- lapply(readLines(f), jsonlite::fromJSON)
		res$run_listed <- vapply(lines, function(x) sprintf("%s/%s %d %s", x$api, x$fetch_key, x$age_days, x$fetched_by), "")
		res$run_fields <- names(lines[[1]])
		run("run2")
		res$run_spread <- vapply(c("new", "old"), step, "", spread = 400, USE.NAMES = FALSE)
		run("run3")
		res$run_reviewer <- vapply(c("new", "old"), step, "", mode = "reviewer", USE.NAMES = FALSE)
		out_json(res, id)
	},

	# The files a run reads and fetches: see the case's notes.
	run_files_read = function(id) {
		d <- .cert_fresh(id)
		site <- paste0("file://", if (!startsWith(fix_dir, "/")) "/", fix_dir, "/download")
		put <- function(f, body, rec = NULL) {
			f <- file.path(d, f)
			dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
			.cert_put(f, body)
			if (!is.null(rec)) {
				if (is.null(rec$sha256)) rec$sha256 <- digest::digest(body, "sha256", serialize = FALSE)
				jsonlite::write_json(rec, paste0(f, ".provenance.json"), auto_unbox = TRUE)
			}
			f
		}
		at <- list(written_at = "2026-01-02T03:04:05Z", user = "ana")
		then <- "2026-01-02T03:00:00Z"
		a <- put("teams/raw/src/a.csv", "id,v\nx,1\n", c(at, list(metadata = list(url = "https://example.org/a.csv", fetched_at = then))))
		b <- put("teams/wrk/ed/b.csv", "id,v\nx,2\n")
		changed <- put("teams/wrk/ed/e.csv", "id,v\nx,3\n", c(at, list(sha256 = strrep("0", 64))))
		put("teams/raw/_apis/csv/k.csv", "id,v\nx,4\n", list(user = "ana", metadata = list(api = "csv", fetch_key = "k", fetched_at = then)))
		using <- put("teams/wrk/ed/m.csv", "id,w\nx,5\n")
		put("teams/raw/_frozen/example.org/u.csv", "id,v\nx,6\n", list(url = "https://example.org/u.csv", fetched_at = then, fetched_by = "ana"))
		put("z/raw/src/c.csv", "id,v\nx,7\n")
		out <- put("elsewhere/o.csv", "id,v\nx,8\n")
		was <- Sys.getenv(c("CSO_RUN_DIR", "CSO_RUN_NODE"), unset = NA)
		plain()
		on.exit({
			for (k in names(was)) if (is.na(was[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, stats::setNames(list(was[[k]]), k))
			dw_warnings(clear = TRUE)
			set_state(teamsFolder = NULL, teamsFolderCanonical = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL, teamsWrkData = NULL,
			          teamsWrkDataCanonical = NULL, dwZDrive = NULL, dw_z_available = NULL, dw_frozen_root = NULL, dw_url_allowlist = NULL)
			plain()
		}, add = TRUE)
		session <- function(mode) {
			here <- file.path(d, if (mode == "producer") "teams" else "sandbox")
			set_state(dw_mode = mode, dw_apis_allowed = mode == "producer", teamsFolder = here, teamsFolderCanonical = file.path(d, "teams"),
			          teamsRawData = file.path(here, "raw"), teamsRawDataCanonical = file.path(d, "teams/raw"), teamsWrkData = file.path(here, "wrk"),
			          teamsWrkDataCanonical = file.path(d, "teams/wrk"), dwZDrive = file.path(d, "z"), dw_z_available = TRUE,
			          dw_frozen_root = file.path(d, "teams/raw/_frozen"), dw_url_allowlist = c("^file://", "^https://example"))
		}
		run <- function(name, node = NULL) {
			dir.create(file.path(d, name), showWarnings = FALSE)
			Sys.setenv(CSO_RUN_DIR = file.path(d, name))
			if (is.null(node)) Sys.unsetenv("CSO_RUN_NODE") else Sys.setenv(CSO_RUN_NODE = node)
			file.path(d, name)
		}
		lines <- function(folder, name) lapply(readLines(file.path(folder, name)), jsonlite::fromJSON)
		row <- function(...) paste(vapply(list(...), function(v) if (is.null(v) || is.na(v)) "-" else as.character(v), ""), collapse = "|")
		inputs <- function(folder) vapply(lines(folder, "inputs.jsonl"), function(x) row(
			sub(d, "<d>", x$file, fixed = TRUE), x$bytes, substr(x$sha256, 1, 8), x$node,
			if (!is.null(x$recorded_sha256)) if (x$recorded_sha256 == x$sha256) "same" else "other",
			x$saved_at, x$saved_by, x$fetched_at, x$source), "")
		fetches <- function(folder) vapply(lines(folder, "fetches.jsonl"), function(x) row(
			x$api, x$fetch_key, x$file, x$bytes, substr(x$sha256, 1, 8), x$status, x[["function"]], x$node, if (!is.null(x$url)) basename(x$url),
			if (x$status == "frozen") x$fetched_at else x$age_days,
			if (x$status == "frozen") x$fetched_by else if (nzchar(x$fetched_by)) "True"), "")
		quietly <- function(expr) suppressWarnings(suppressMessages(expr))
		session("producer")
		quietly(dw_use(a))
		dir.create(file.path(d, "quiet"))
		Sys.setenv(CSO_RUN_DIR = file.path(d, "nowhere"))
		quietly(dw_use(a))
		res <- list(outside = c(dir.exists(file.path(d, "nowhere")), file.exists(file.path(d, "quiet/inputs.jsonl"))))
		f <- run("run1", "ed")
		for (p in c(a, a, b, changed, out)) quietly(dw_use(p))
		run("run1", "gn")
		quietly(dw_use(a))
		put("teams/wrk/ed/b.csv", "id,v\nx,9\n")
		quietly(dw_use(b))
		quietly(dw_merge(data.frame(id = "x"), using = using, by = "id", how = "1:1"))
		quietly(dw_api_fetch("csv", "k"))
		quietly(dw_api_fetch("csv", "k"))
		quietly(dw_use("https://example.org/u.csv"))
		quietly(dw_download_raw(paste0(site, "/population.csv.gz"), "census/p.csv.gz"))
		quietly(dw_download_raw(paste0(site, "/population.csv.gz"), "census/p.csv.gz"))
		quietly(dw_download_raw(paste0(site, "/population_corrected.csv.gz"), "census/p.csv.gz", overwrite = TRUE))
		res$inputs <- inputs(f)
		res$fetches <- fetches(f)
		res$input_fields <- names(lines(f, "inputs.jsonl")[[1]])
		res$fetch_fields <- names(lines(f, "fetches.jsonl")[[1]])
		session("reviewer")
		f <- run("run2")
		quietly(dw_use(file.path(d, "sandbox/raw/src/a.csv")))
		quietly(dw_use(file.path(d, "sandbox/raw/src/c.csv")))
		res$reviewer <- inputs(f)
		out_json(res, id)
	},

	# What a read leaves behind: records, reads.yml, the reports. See the case's notes.
	places_setting = function(id) {
		d <- .cert_fresh(id)
		L <- readLines(fx("places_settings.txt"), encoding = "UTF-8")
		at <- grep("^=== ", L)
		names <- c("raw/nt/a.csv", "raw/nt/small/a.csv", "raw/NTX/a.csv", "wrk/ed/a.csv", "raw/educa\u00e7\u00e3o/a.csv")
		res <- lapply(seq_along(at), function(i) {
			f <- file.path(d, "cso_project.yml")
			body <- L[seq_len(length(L)) > at[i] & seq_len(length(L)) < c(at, length(L) + 1L)[i + 1L]]
			.cert_put(f, enc2utf8(paste0(paste(body, collapse = "\n"), "\n")))
			tryCatch({
				p <- .dw_read_project(f)$places
				if (is.null(p)) "no places" else paste(c(p$repo_raw, p$repo_wrk, vapply(names, .dw_home_of, "", places = p)), collapse = "|")
			}, error = function(e) "stop")
		})
		out_json(stats::setNames(res, sub("^=== ", "", L[at])), id)
	},

	# What this clone last had decides what a read and a save do. See the case's notes.
	places_base = function(id) {
		d <- .cert_fresh(id)
		x <- utils::read.csv(fx("places_decisions.csv"), colClasses = "character")
		k <- function(v) if (v == "?") NA_character_ else sub("-", "", v, fixed = TRUE)
		res <- lapply(seq_len(nrow(x)), function(i) paste(.dw_base_decide(k(x$base[i]), k(x$local[i]), k(x$deposit[i])), collapse = "|"))
		names(res) <- x$case
		a <- strrep("a", 64)
		n <- "wrk/ed/educa\u00e7\u00e3o.csv"
		same <- function(key) if (identical(.dw_base_get(d, n), key)) "same" else "another"
		res[["_no_file"]] <- .dw_base_key(file.path(d, "none.csv"))
		res[["_none"]] <- .dw_base_get(d, n)
		.dw_base_set(d, n, strrep("b", 64))
		res[["_kept"]] <- same(strrep("b", 64))
		.dw_base_set(d, n, a)
		res[["_replaced"]] <- same(a)
		f <- .dw_base_file(d, n)
		res[["_file"]] <- rawToChar(readBin(f, "raw", n = file.size(f)))
		.cert_put(f, "abc\n")
		res[["_broken"]] <- .dw_base_get(d, n)
		res[["_csv"]] <- if (.dw_base_key(fx("indicators.csv")) == .dw_sha256_file(fx("indicators.csv"))) "sha256" else "other"
		w <- vapply(c("as_saved", "repackaged", "one_cell"), function(k) .dw_base_key(fx(paste0("workbook/", k, ".xlsx"))), "")
		res[["_excel"]] <- if (w[[1]] == w[[2]]) "same key" else "another key"
		res[["_excel_changed"]] <- if (w[[1]] == w[[3]]) "same key" else "another key"
		out_json(res, id)
	},

	# A path in any of the three places is the same file. See the case's notes.
	places_where = function(id) {
		d <- .cert_fresh(id)
		on.exit({ set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		.cert_rr_session(d)("producer")
		for (p in c("repo/.git", "repo/sub", "run/final")) dir.create(file.path(d, p), recursive = TRUE)
		at <- .dw_path_form(d)
		set_state(teamsWrkData = file.path(at, "run/final"), rootFolder = file.path(at, "repo"))
		ask <- function(path, original = "") tryCatch({
			w <- .dw_where(paste0(at, "/", path), if (nzchar(original)) original)
			if (is.null(w)) "as today" else paste(c(w$name, w$home, vapply(w[c("repo", "teams", "z")], function(p) if (is.na(p)) "" else sub(at, "", p, fixed = TRUE), "")), collapse = "|")
		}, error = function(e) "stop")
		a <- "teams/wrk/ed/a.csv"
		res <- list("_no_places" = ask(a), "_no_places_original" = ask(a, "z"))
		.cert_put(file.path(d, "repo/cso_project.yml"), "schema: cso_project/1\nplaces:\n  default: repo\n  repo_raw: 01/raw\n  repo_wrk: 01/wrk\n  raw/nt: teams\n")
		x <- utils::read.csv(fx("places_paths.csv"), colClasses = "character", encoding = "UTF-8")
		for (i in seq_len(nrow(x))) {
			set_state(dw_z_available = x$z[i] == "1")
			res[[x$case[i]]] <- ask(x$path[i], x$original[i])
		}
		set_state(dw_z_available = TRUE, rootFolder = file.path(at, "repo/sub"))
		res[["_root_below"]] <- ask(a)
		here <- setwd(file.path(at, "repo"))
		on.exit(setwd(here), add = TRUE)
		set_state(rootFolder = NULL)
		res[["_no_root"]] <- ask(a)
		out_json(res, id)
	},

	# A producer's saves in a project that sets places. See the case's notes.
	places_save = function(id) {
		d <- .dw_path_form(.cert_fresh(id))
		on.exit({ dw_warnings(clear = TRUE); set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		p <- .cert_places(d)
		save <- p$save; show <- p$show; rec <- p$rec
		kept <- function(key, path) p$env$res[[key]] <- if (identical(keep, rec(path))) "as it was" else "changed"
		save("first", "a", 1, "teams/wrk/ed/t.csv", "")
		show("first_repo", "a/01/wrk/ed/t.csv")
		show("first_teams", "teams/wrk/ed/t.csv")
		show("first_z", "z/wrk/ed/t.csv")
		keep <- rec("a/01/wrk/ed/t.csv")
		save("again", "a", 1, "a/01/wrk/ed/t.csv", "")
		kept("again_record", "a/01/wrk/ed/t.csv")
		save("not_asked", "a", 2, "teams/wrk/ed/t.csv", "plain")
		save("never_read", "b", 2, "teams/wrk/ed/t.csv", "")
		save("never_read_takeover", "b", 2, "teams/wrk/ed/t.csv", "takeover")
		show("never_read_after", "teams/wrk/ed/t.csv")
		save("theirs", "a", 3, "teams/wrk/ed/t.csv", "")
		show("theirs_kept", "teams/wrk/ed/t.csv")
		save("theirs_takeover", "a", 3, "teams/wrk/ed/t.csv", "takeover")
		show("theirs_after", "teams/wrk/ed/t.csv")
		.cert_put(file.path(d, "a/01/wrk/ed/t.csv"), "id,v\n1,9\n")
		save("mine", "a", 4, "teams/wrk/ed/t.csv", "")
		show("mine_after", "teams/wrk/ed/t.csv")
		.cert_put(file.path(d, "b/01/wrk/ed/t.csv"), "id,v\n1,8\n")
		save("both", "b", 5, "teams/wrk/ed/t.csv", "")
		save("both_takeover", "b", 5, "teams/wrk/ed/t.csv", "takeover")
		show("both_after", "teams/wrk/ed/t.csv")
		invisible(file.remove(file.path(d, "teams/wrk/ed/t.csv")))
		save("deleted", "b", 6, "teams/wrk/ed/t.csv", "")
		save("deleted_takeover", "b", 6, "teams/wrk/ed/t.csv", "takeover")
		show("deleted_after", "teams/wrk/ed/t.csv")
		save("teams_home", "a", 1, "teams/raw/nt/big.csv", "")
		show("teams_home_repo", "a/01/raw/nt/big.csv")
		show("teams_home_teams", "teams/raw/nt/big.csv")
		show("teams_home_z", "z/raw/nt/big.csv")
		save("teams_home_b", "b", 2, "teams/raw/nt/big.csv", "")
		save("z_path", "a", 1, "z/wrk/ed/z.csv", "")
		show("z_path_repo", "a/01/wrk/ed/z.csv")
		show("z_path_teams", "teams/wrk/ed/z.csv")
		show("z_path_z", "z/wrk/ed/z.csv")
		save("original_z", "a", 1, "teams/wrk/ed/y.csv", "z")
		show("original_z_z", "z/wrk/ed/y.csv")
		save("original_teams", "a", 1, "teams/wrk/ed/x.csv", "teams")
		show("original_teams_teams", "teams/wrk/ed/x.csv")
		save("original_bad", "a", 1, "teams/wrk/ed/w.csv", "repo")
		save("in_git", "a", 1, "teams/wrk/ed/t.tsv", "")
		show("in_git_teams", "teams/wrk/ed/t.tsv")
		set_state(dw_z_available = FALSE)
		save("no_z", "a", 1, "teams/wrk/ed/n.csv", "")
		show("no_z_repo", "a/01/wrk/ed/n.csv")
		save("no_z_z_path", "a", 1, "z/wrk/ed/v.csv", "")
		set_state(dw_z_available = TRUE)
		save("z_back", "a", 1, "teams/wrk/ed/n.csv", "")
		show("z_back_z", "z/wrk/ed/n.csv")
		set_state(dw_z_available = FALSE)
		keep <- rec("a/01/wrk/ed/n.csv")
		save("no_z_again", "a", 1, "teams/wrk/ed/n.csv", "")
		kept("no_z_again_record", "a/01/wrk/ed/n.csv")
		set_state(dw_z_available = TRUE)
		set_state(teamsWrkDataCanonical = file.path(d, "gone/wrk"))
		save("no_teams", "a", 1, "a/01/wrk/ed/q.csv", "")
		show("no_teams_repo", "a/01/wrk/ed/q.csv")
		set_state(teamsWrkDataCanonical = file.path(d, "teams/wrk"))
		dir.create(file.path(d, "teams/wrk/ed/tb.csv"))
		save("teams_fails", "a", 1, "teams/wrk/ed/tb.csv", "")
		show("teams_fails_repo", "a/01/wrk/ed/tb.csv")
		show("teams_fails_teams", "teams/wrk/ed/tb.csv")
		dir.create(file.path(d, "z/wrk/ed/zb.csv"))
		save("z_fails", "a", 1, "teams/wrk/ed/zb.csv", "")
		show("z_fails_teams", "teams/wrk/ed/zb.csv")
		save("no_record", "a", 1, "teams/wrk/ed/r.csv", "norecord")
		show("no_record_repo", "a/01/wrk/ed/r.csv")
		f <- list.files(d, recursive = TRUE, all.files = TRUE)
		p$env$res[["_tmp_left"]] <- sum(endsWith(f, ".tmp"))
		p$env$res[["_cr_in_records"]] <- sum(vapply(file.path(d, f[endsWith(f, ".provenance.json")]), function(x) any(.cert_bytes(x) == as.raw(13L)), NA))
		p$env$res[["_git_lists"]] <- paste(sort(sub("^.. ", "", system2("git", c("-C", shQuote(file.path(d, "a")), "status", "--short", "-uall"), stdout = TRUE)), method = "radix"), collapse = " ")
		p$env$res[["_in_the_report"]] <- any(grepl("t.csv", readLines(file.path(d, "records/ed/produced.yml")), fixed = TRUE))
		out_json(p$env$res, id)
	},

	# A producer's reads in a project that sets places. See the case's notes.
	places_use = function(id) {
		d <- .dw_path_form(.cert_fresh(id))
		on.exit({ dw_warnings(clear = TRUE); Sys.unsetenv("CSO_RUN_DIR"); set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		p <- .cert_places(d)
		use <- function(key, clone, path, fallback = TRUE) {
			set_state(rootFolder = file.path(d, clone))
			dw_warnings(clear = TRUE)
			v <- tryCatch(suppressWarnings(suppressMessages(dw_use(file.path(d, path), fallback_canonical = fallback, verbose = FALSE)))$v, error = function(e) "stopped")
			p$env$res[[key]] <- trimws(paste(v, paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")))
		}
		p$save(".", "a", 1, "teams/wrk/ed/t.csv", "")
		use("first", "b", "teams/wrk/ed/t.csv")
		p$show("first_repo", "b/01/wrk/ed/t.csv")
		use("again", "b", "b/01/wrk/ed/t.csv")
		p$save(".", "a", 2, "teams/wrk/ed/t.csv", "")
		use("updated", "b", "teams/wrk/ed/t.csv")
		.cert_put(file.path(d, "b/01/wrk/ed/t.csv"), "id,v\n1,9\n")
		use("changed_here", "b", "teams/wrk/ed/t.csv")
		use("as_given", "b", "teams/wrk/ed/t.csv", FALSE)
		p$save(".", "a", 3, "teams/wrk/ed/t.csv", "")
		use("both_changed", "b", "teams/wrk/ed/t.csv")
		invisible(file.remove(file.path(d, "b/01/wrk/ed/t.csv")))
		use("deleted_here", "b", "teams/wrk/ed/t.csv")
		p$save("saved_after_the_read", "b", 4, "teams/wrk/ed/t.csv", "")
		use("back", "a", "a/01/wrk/ed/t.csv")
		.cert_put(file.path(d, "b/01/wrk/ed/u.csv"), "id,v\n1,5\n")
		p$save(".", "a", 6, "teams/wrk/ed/u.csv", "")
		use("never_read", "b", "teams/wrk/ed/u.csv")
		.cert_put(file.path(d, "b/01/wrk/ed/s.csv"), "id,v\n1,7\n")
		p$save(".", "a", 7, "teams/wrk/ed/s.csv", "")
		use("same_by_hand", "b", "teams/wrk/ed/s.csv")
		invisible(file.remove(file.path(d, "teams/wrk/ed/s.csv")))
		use("gone_from_the_deposit", "b", "teams/wrk/ed/s.csv")
		.cert_put(file.path(d, "b/01/wrk/ed/q.csv"), "id,v\n1,8\n")
		use("only_here", "b", "b/01/wrk/ed/q.csv")
		use("nowhere", "b", "teams/wrk/ed/none.csv")
		set_state(teamsWrkDataCanonical = file.path(d, "gone/wrk"))
		use("no_teams", "b", "b/01/wrk/ed/t.csv")
		use("no_teams_no_file", "b", "b/01/wrk/ed/none.csv")
		set_state(teamsWrkDataCanonical = file.path(d, "teams/wrk"))
		p$save(".", "a", 1, "teams/raw/nt/big.csv", "")
		use("teams_home", "b", "b/01/raw/nt/big.csv")
		p$show("teams_home_repo", "b/01/raw/nt/big.csv")
		p$save("teams_home_save", "b", 2, "teams/raw/nt/big.csv", "")
		p$save(".", "a", 1, "teams/wrk/ed/y.csv", "z")
		.cert_put(file.path(d, "z/wrk/ed/y.csv"), "id,v\n1,7\n")
		use("home_in_the_record", "a", "teams/wrk/ed/y.csv")
		set_state(dw_z_available = FALSE)
		use("home_not_connected", "a", "teams/wrk/ed/y.csv")
		set_state(dw_z_available = TRUE)
		.cert_put(file.path(d, "teams/wrk/ed/g.tsv"), "id,v\n1,1\n")
		.cert_put(file.path(d, "z/wrk/ed/g.tsv"), "id,v\n1,1\n")
		use("in_git", "b", "teams/wrk/ed/g.tsv")
		.cert_put(file.path(d, "teams/wrk/ed/h.csv"), "id,v\n1,3\n")
		.cert_put(file.path(d, "z/wrk/ed/h.csv"), "id,v\n1,3\n")
		use("by_hand", "b", "teams/wrk/ed/h.csv")
		p$env$res[["by_hand_records"]] <- paste(vapply(c("b/01/wrk/ed/h.csv", "teams/wrk/ed/h.csv", "z/wrk/ed/h.csv"), function(f) { x <- jsonlite::read_json(file.path(d, paste0(f, ".provenance.json"))); paste(x$path, x$record_origin) }, ""), collapse = ", ")
		.cert_put(file.path(d, "z/wrk/ed/h.csv"), "id,v\n1,33\n")
		use("z_differs", "b", "teams/wrk/ed/h.csv")
		for (k in c("a", "b")) .cert_put(file.path(d, k, "cso_project.yml"), sub("\n", "\ncollaboration: multi-producer\n", .CERT_PLACES))
		p$save(".", "a", 1, "teams/wrk/ed/m.csv", "")
		use("multi_read", "b", "teams/wrk/ed/m.csv")
		p$save("multi_save", "b", 2, "teams/wrk/ed/m.csv", "")
		dir.create(file.path(d, "run")); Sys.setenv(CSO_RUN_DIR = file.path(d, "run"))
		use("in_a_run", "b", "teams/wrk/ed/t.csv")
		Sys.unsetenv("CSO_RUN_DIR")
		p$env$res[["."]] <- NULL
		for (k in c("a", "b")) {
			f <- list.files(file.path(d, k, "01"), "^[a-z]+__.*[.]csv$", recursive = TRUE, full.names = TRUE)
			p$env$res[[paste0("_kept_", k)]] <- paste(sort(vapply(f, function(x) sub("^1,", "", readLines(x)[2]), "")), collapse = " ")
		}
		p$env$res[["_in_the_run"]] <- paste(vapply(readLines(file.path(d, "run/inputs.jsonl")), function(x) jsonlite::fromJSON(x)$file, ""), collapse = " ")
		p$env$res[["_in_reads"]] <- any(grepl("wrk/ed/t.csv", readLines(file.path(d, "records/ed/reads.yml")), fixed = TRUE))
		p$env$res[["_tmp_left"]] <- sum(endsWith(list.files(d, recursive = TRUE, all.files = TRUE), ".tmp"))
		out_json(p$env$res, id)
	},

	# A second download, unzip or fetch in a project that sets places: what the
	# records say of a file that stays. See the case's notes.
	places_sync = function(id) {
		d <- .dw_path_form(.cert_fresh(id))
		on.exit({ dw_warnings(clear = TRUE); set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		p <- .cert_places(d); q <- .cert_places_ask(d, p$env); save <- p$save; show <- p$show; put <- q$put
		sync <- function(key, clone, path, ...) q$ask(key, clone, {
			x <- dw_sync_places(file.path(d, path), verbose = FALSE, ...)
			if (nrow(x)) paste(paste(x$file, x$status, x$record, x$made, x$bytes, sep = "|"), collapse = "; ") else "none"
		})
		t <- "teams/wrk/ed/t.csv"
		set_state(dw_z_available = FALSE)
		save(".", "a", 1, t, "")
		sync("no_z", "a", "teams/wrk/ed")
		set_state(dw_z_available = TRUE)
		sync("late_plan", "a", "teams/wrk/ed", dry_run = TRUE)
		show("late_plan_z", "z/wrk/ed/t.csv")
		sync("late", "a", "teams/wrk/ed")
		show("late_z", "z/wrk/ed/t.csv")
		show("late_repo", "a/01/wrk/ed/t.csv")
		sync("late_again", "a", "a/01/wrk/ed")
		put("z/wrk/ed/t.csv", 9)
		sync("differs", "a", "z/wrk/ed")
		sync("differs_folder_by_hand", "a", "teams/wrk/ed", by_hand = "teams")
		show("differs_z", "z/wrk/ed/t.csv")
		sync("settled", "a", t, by_hand = "teams")
		show("settled_z", "z/wrk/ed/t.csv")
		p$env$res$settled_kept <- length(list.files(file.path(d, "z/wrk/ed/_superseded"), "^t__.*[.]csv$"))
		h <- "teams/raw/src/h.csv"
		put(h, 1)
		sync("no_record", "a", "teams/raw/src")
		show("no_record_repo", "a/01/raw/src/h.csv")
		sync("by_hand", "a", "teams/raw/src", by_hand = "teams")
		show("by_hand_repo", "a/01/raw/src/h.csv")
		x <- jsonlite::read_json(file.path(d, "a/01/raw/src/h.csv.provenance.json"))
		p$env$res$by_hand_names <- paste(names(x), collapse = ", ")
		p$env$res$by_hand_says <- paste(x$format, x$record_origin, x$dw_mode, x$sha256, paste(names(x$metadata), collapse = ", "), x$metadata$placed_in, x$metadata$bytes, sep = "|")
		p$env$res$by_hand_same <- identical(p$rec("a/01/raw/src/h.csv"), p$rec(h)) && identical(p$rec(h), p$rec("z/raw/src/h.csv"))
		put(h, 2)
		sync("new_version", "a", h, by_hand = "teams")
		show("new_version_z", "z/raw/src/h.csv")
		sync("other_clone", "b", "teams/raw/src")
		show("other_clone_repo", "b/01/raw/src/h.csv")
		put("teams/raw/src/k.csv", 1)
		sync("not_there", "a", "teams/raw/src/k.csv", by_hand = "repo")
		put("b/01/raw/src/k.csv", 2)
		sync("never_read", "b", "b/01/raw/src/k.csv", by_hand = "repo")
		show("never_read_teams", "teams/raw/src/k.csv")
		sync("takeover", "b", "b/01/raw/src/k.csv", by_hand = "repo", takeover = TRUE)
		show("takeover_teams", "teams/raw/src/k.csv")
		invisible(file.remove(file.path(d, c(t, paste0(t, ".provenance.json")))))
		sync("deleted", "a", "teams/wrk/ed")
		sync("deleted_named", "a", t)
		show("deleted_named_teams", t)
		for (k in c("a/01", "teams", "z")) put(file.path(k, "raw/src/h.csv"), 7)
		sync("changed", "a", "teams/raw/src/h.csv")
		sync("changed_by_hand", "a", "teams/raw/src/h.csv", by_hand = "teams")
		put("teams/raw/nt/big.csv", 1)
		sync("teams_home", "a", "teams/raw/nt", by_hand = "teams")
		show("teams_home_repo", "a/01/raw/nt/big.csv")
		show("teams_home_z", "z/raw/nt/big.csv")
		put("z/wrk/one/z.csv", 1)
		sync("only_on_z", "a", "z/wrk/one")
		put("teams/wrk/old/o.csv", 1)
		sha <- .dw_sha256_file(file.path(d, "teams/wrk/old/o.csv"))
		.cert_put(file.path(d, "teams/wrk/old/o.csv.provenance.json"), enc2utf8(sprintf("{\r\n  \"path\": \"C:/elsewhere/o.csv\",\r\n  \"sha256\": \"%s\",\r\n  \"note\": \"caf\u00e9\"\r\n}\r\n", sha)))
		sync("old_record", "a", "teams/wrk/old")
		show("old_record_repo", "a/01/wrk/old/o.csv")
		p$env$res$old_record_text <- strsplit(sub(sha, "<sha>", `Encoding<-`(rawToChar(p$rec("a/01/wrk/old/o.csv")), "UTF-8"), fixed = TRUE), "\n")[[1]]
		for (f in c(".hidden.csv", "~$a.csv", "b.csv.tmp", "_superseded/c.csv", "sub/\u00e9t\u00e9 1.csv", "Real.csv")) put(paste0("teams/raw/some/", f), 1)
		sync("which_files", "a", "teams/raw/some", dry_run = TRUE)
		dir.create(file.path(d, "teams/raw/empty"))
		sync("empty", "a", "teams/raw/empty")
		dir.create(file.path(d, "teams/raw/book"))
		book <- function(n) invisible(file.copy(file.path(fix_dir, "workbook", paste0(n, ".xlsx")), file.path(d, "teams/raw/book/b.xlsx"), overwrite = TRUE))
		book("as_saved")
		sync(".", "a", "teams/raw/book", by_hand = "teams")
		book("repackaged")
		sync("packed_again", "a", "teams/raw/book")
		book("one_cell")
		sync("one_cell", "a", "teams/raw/book")
		sync("teams_home_colleague", "b", "teams/raw/nt")
		p$env$res$base_a_b <- paste(file.exists(file.path(d, c("a", "b"), ".dw_base/raw/nt/big.csv.sha256")), collapse = " ")
		put("a/01/raw/nt/c.csv", 1)
		sync("only_here", "a", "teams/raw/nt")
		sync("only_here_named", "a", "teams/raw/nt/c.csv")
		m <- "teams/wrk/ed/m.csv"
		save(".", "a", 1, m, "")
		put(m, 5)
		sync("takeover_saved", "a", "a/01/wrk/ed/m.csv", by_hand = "repo", takeover = TRUE)
		show("takeover_saved_teams", m)
		.cert_put(file.path(d, paste0(m, ".provenance.json")), "{}\n")
		sync("empty_record", "a", m)
		show("empty_record_teams", m)
		save(".", "a", 1, "teams/wrk/ed/y.csv", "z")
		set_state(dw_z_available = FALSE)
		sync("z_home_away", "a", "teams/wrk/ed/y.csv", by_hand = "teams")
		set_state(dw_z_available = TRUE)
		.cert_put(file.path(d, "a/.gitignore"), ".dw_base/\n")
		put("teams/raw/git/g.csv", 1)
		sync("in_git", "a", "teams/raw/git")
		show("in_git_repo", "a/01/raw/git/g.csv")
		sync("not_found", "a", "teams/wrk/nowhere")
		sync("elsewhere", "a", "records")
		sync("bad_by_hand", "a", "teams/raw/src", by_hand = "home")
		set_state(dw_mode = "reviewer")
		sync("reviewer", "a", "teams/raw/src")
		set_state(dw_mode = "producer", teamsRawDataCanonical = file.path(d, "gone/raw"))
		sync("no_teams", "a", "a/01/raw/src")
		p$env$res[["."]] <- NULL
		out_json(p$env$res, id)
	},
	places_commit = function(id) {
		d <- .dw_path_form(.cert_fresh(id))
		on.exit({ dw_warnings(clear = TRUE); set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		p <- .cert_places(d); q <- .cert_places_ask(d, p$env); save <- p$save; git <- q$git
		commit <- function(key, clone = "a", ...) q$ask(key, clone, {
			x <- dw_commit_manifests(..., verbose = FALSE)
			done <- if (is.na(x$commit)) "nothing" else if (identical(x$commit, git(clone, "rev-parse", "HEAD"))) "committed" else "another commit"
			paste(paste(x$files, collapse = ", "), paste(x$left_out, collapse = ", "), x$branch, done, sep = "|")
		})
		last <- function(key, clone = "a") p$env$res[[key]] <- c(git(clone, "log", "-1", "--format=%s"),
			git(clone, "-c", "core.quotePath=false", "show", "--format=", "--name-only", "HEAD"), git(clone, "diff", "--cached", "--name-only"))
		commit("nothing_yet")
		save(".", "a", 1, "teams/wrk/ed/t.csv", "")
		q$put("teams/raw/src/\u00e9t\u00e9 1.csv", 1)
		q$ask(".", "a", nrow(dw_sync_places(file.path(d, "teams/raw/src"), by_hand = "teams", verbose = FALSE)))
		.cert_put(file.path(d, "a/notes.txt"), "x\n")
		git("a", "add", "notes.txt")
		commit("plan", dry_run = TRUE)
		last("plan_last")
		commit("first")
		last("first_last")
		commit("again")
		save(".", "a", 2, "teams/wrk/ed/t.csv", "")
		git("a", "add", "01/wrk/ed/t.csv.provenance.json")
		commit("own_message", "a", "The second round: \"v = 2\"")
		last("own_message_last")
		save(".", "a", 1, "teams/wrk/ed/u.csv", "")
		save(".", "a", 1, "teams/wrk/ed/w.csv", "")
		f <- file.path(d, "a/01/wrk/ed/u.csv.provenance.json")
		swap <- function(a, b) .cert_put(f, sub(sprintf("\"teams\": \"%s\"", a), sprintf("\"teams\": \"%s\"", b), rawToChar(.cert_bytes(f)), fixed = TRUE))
		swap("copy", "failed")
		commit("not_finished")
		swap("failed", "copy")
		hook <- file.path(d, "a/.git/hooks/pre-commit")
		dir.create(dirname(hook), showWarnings = FALSE)
		.cert_put(hook, "#!/bin/sh\nexit 1\n")
		Sys.chmod(hook, "755")
		commit("refused")
		last("refused_last")
		save(".", "a", 5, "teams/wrk/ed/t.csv", "")
		commit("refused_changed")
		last("refused_changed_last")
		invisible(file.remove(hook))
		.cert_put(file.path(d, "a/.git/MERGE_HEAD"), paste0(git("a", "rev-parse", "HEAD"), "\n"))
		commit("merging")
		last("merging_last")
		invisible(file.remove(file.path(d, "a/.git/MERGE_HEAD")))
		.cert_put(file.path(d, "a/01/wrk/ed/r.csv.provenance.json"), "{\"record_origin\": \"read\"}\n")
		git("a", "rm", "-q", "--cached", "01/wrk/ed/w.csv.provenance.json")
		commit("read_and_taken_out", dry_run = TRUE)
		git("a", "reset", "-q", "--", "01/wrk/ed/w.csv.provenance.json")
		invisible(file.remove(file.path(d, "a/01/wrk/ed/r.csv.provenance.json")))
		git("a", "checkout", "-q", "--", "01/wrk/ed/t.csv.provenance.json")
		git("a", "checkout", "-q", "--detach")
		commit("no_branch")
		git("a", "checkout", "-q", "work")
		.cert_put(file.path(d, "a/.gitignore"), paste0(q$ignore, "01/wrk/**/*.provenance.json\n"))
		commit("kept_out")
		dir.create(file.path(d, "s/p"), recursive = TRUE)
		git("s", "init", "-q")
		.cert_put(file.path(d, "s/p/cso_project.yml"), .CERT_PLACES)
		q$start("s", "p/01/**\n!p/01/**/\n!p/01/**/*.provenance.json\n.dw_base/\n", ".gitignore")
		save(".", "s/p", 1, "teams/wrk/sub/s.csv", "")
		commit("subfolder", "s/p")
		last("subfolder_last", "s")
		set_state(dw_mode = "reviewer")
		commit("reviewer")
		set_state(dw_mode = "producer")
		.cert_put(file.path(d, "a/cso_project.yml"), "schema: cso_project/1\n")
		commit("no_places")
		p$env$res[["."]] <- NULL
		out_json(p$env$res, id)
	},
	places_publish = function(id) {
		d <- .dw_path_form(.cert_fresh(id))
		on.exit({ dw_warnings(clear = TRUE); set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		p <- .cert_places(d); q <- .cert_places_ask(d, p$env); save <- p$save; session <- .cert_rr_session(d)
		t <- "teams/wrk/ed/t.csv"
		publish <- function(key, clone, mode = "publisher") {
			session(mode)
			q$ask(key, clone, paste("decision:", dw_publish(file.path(d, t), indicator = "ED_X", vintage = "2026-12", sector = "ed", verbose = FALSE)$decision))
			f <- file.path(d, "records/ed/publish/t.csv.json")
			if (mode == "publisher" && file.exists(f)) {
				x <- jsonlite::read_json(f)$manifest
				head <- q$git(clone, "rev-parse", "HEAD")
				p$env$res[[paste0(key, "_record")]] <- if (is.null(x)) "none" else paste(x$status, x$branch, if (identical(x$commit, head)) "this commit" else x$commit, sep = "|")
				r <- readLines(file.path(d, "records/ed/report_publisher.md"), encoding = "UTF-8")
				at <- match("## Manifests in Git", r)
				p$env$res[[paste0(key, "_report")]] <- if (is.na(at)) "none" else sub(substr(head, 1, 8), "<commit>", r[at + 2], fixed = TRUE)
			}
			session("producer")
		}
		save(".", "a", 1, t, "")
		publish("not_committed_producer", "a", "producer")
		publish("not_committed", "a")
		q$ask(".", "a", length(dw_commit_manifests(verbose = FALSE)$files))
		publish("committed_producer", "a", "producer")
		publish("committed", "a")
		publish("other_branch", "b")
		save(".", "b", 2, t, "takeover")
		publish("newer_deposit", "a")
		read <- function(key, clone, mode) {
			session(mode)
			q$ask(key, clone, dw_use(file.path(d, t), verbose = FALSE)$v)
			session("producer")
		}
		read("read_reviewer", "a", "reviewer")
		read("read_publisher", "a", "publisher")
		read("read_producer", "a", "producer")
		read("read_reviewer_b", "b", "reviewer")
		review <- function(key, clone) {
			session("reviewer")
			q$ask(key, clone, { dw_save(data.frame(id = 1, v = 2), file.path(d, "sandbox/wrk/ed/t.csv"), isid = "id", overwrite = TRUE, force = TRUE, verbose = FALSE); "saved" })
			session("producer")
		}
		f <- file.path(d, "a/01/wrk/ed/t.csv.provenance.json")
		.cert_put(f, sub("\"user\": \"[^\"]*\"", "\"user\": \"another\"", rawToChar(.cert_bytes(f))))
		review("review", "a")
		review("review_b", "b")
		.cert_put(file.path(d, "b/.gitignore"), paste0(q$ignore, "01/wrk/**/*.provenance.json\n"))
		publish("kept_out", "b")
		save(".", "a", 3, t, "takeover")
		publish("kept_out_old", "b")
		read("kept_out_read", "b", "reviewer")
		invisible(file.rename(file.path(d, "b/.git"), file.path(d, "b/.git_away")))
		.cert_put(file.path(d, "b/.git"), "gitdir: nowhere\n")
		session("publisher")
		q$ask("no_git", "b", paste("decision:", dw_publish(file.path(d, t), indicator = "ED_X", vintage = "2026-12", sector = "ed", verbose = FALSE)$decision))
		session("producer")
		invisible(file.remove(file.path(d, "b/.git")))
		invisible(file.rename(file.path(d, "b/.git_away"), file.path(d, "b/.git")))
		.cert_put(file.path(d, "b/cso_project.yml"), "schema: cso_project/1\n")
		publish("no_places", "b")
		p$env$res[["."]] <- NULL
		out_json(p$env$res, id)
	},
	places_again = function(id) {
		d <- .dw_path_form(.cert_fresh(id))
		on.exit({ dw_warnings(clear = TRUE); set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_url_allowlist = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		p <- .cert_places(d)
		ignore <- "01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n"
		for (k in c("a", "b")) .cert_put(file.path(d, k, ".gitignore"), ignore)
		set_state(dw_url_allowlist = "^file://")
		ask <- function(key, clone, expr) {
			set_state(rootFolder = file.path(d, clone))
			dw_warnings(clear = TRUE)
			v <- tryCatch(suppressWarnings(suppressMessages(expr)), error = function(e) "stopped")
			if (is.logical(v)) v <- ifelse(v, "True", "False")
			p$env$res[[key]] <- trimws(paste(paste(v, collapse = " "), paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")))
		}
		book <- function(n) file.path(fix_dir, "workbook", paste0(n, ".xlsx"))
		get <- function(key, clone, from, rel, what = "status", ...) ask(key, clone,
			dw_download_raw(paste0("file://", if (!startsWith(fix_dir, "/")) "/", book(from)), rel, verbose = FALSE, ...)[[what]])
		# Say in the records that someone else saved the file.
		by <- function(rel, places = c("a/01", "b/01", "teams", "z")) for (f in file.path(d, places, "raw", paste0(rel, ".provenance.json"))) {
			if (file.exists(f)) .cert_put(f, sub("\"user\": \"[^\"]*\"", "\"user\": \"first\"", rawToChar(.cert_bytes(f))))
		}
		# Who saved the file by Teams' record, and whether the record is of the file.
		who <- function(key, rel, from) {
			f <- file.path(d, "teams/raw", rel)
			x <- jsonlite::read_json(paste0(f, ".provenance.json"))
			sha <- .dw_sha256_file(f)
			p$env$res[[key]] <- paste(c(if (identical(x$user, "first")) "first" else "another",
				ifelse(c(x$sha256 == sha, x$metadata$bytes == file.size(f), sha == .dw_sha256_file(book(from))), "yes", "no")), collapse = "|")
		}
		get(".", "a", "as_saved", "src/b.xlsx")
		by("src/b.xlsx")
		get("packed_again", "a", "repackaged", "src/b.xlsx")
		who("packed_again_record", "src/b.xlsx", "as_saved")
		get(".", "a", "one_cell", "src/c.xlsx")
		get(".", "b", "one_cell", "src/c.xlsx")
		get(".", "a", "as_saved", "src/c.xlsx", overwrite = TRUE)
		by("src/c.xlsx", c("teams", "z"))
		invisible(file.remove(file.path(d, "b/01/raw/src/c.xlsx")))
		get("behind", "b", "repackaged", "src/c.xlsx")
		who("behind_record", "src/c.xlsx", "as_saved")
		.cert_rr_session(d)("reviewer")
		get("reviewer", "b", "repackaged", "src/b.xlsx", "same_as_deposit")
		.cert_rr_session(d)("producer")

		zip <- function(key, from) ask(key, "a", dw_unzip(from, verbose = FALSE)$status)
		invisible(file.copy(file.path(fix_dir, "download/tables.zip"), file.path(d, "teams/raw/src/t.zip")))
		.cert_put(file.path(d, "a/.gitignore"), paste0(ignore, "!01/raw/src/t/notes.txt\n"))
		zip("unzip_in_git", "src/t.zip")
		p$env$res[["unzip_in_git_saved"]] <- dir.exists(file.path(d, "teams/raw/src/t"))
		.cert_put(file.path(d, "a/.gitignore"), ignore)
		zip("unzip_by_its_place_here", file.path(d, "a/01/raw/src/t.zip"))

		fetch <- function(key, v, ...) ask(key, "a", dw_api_fetch("mine", "a", fetch = function() data.frame(id = 1, v = v), request = list(y = 1), verbose = FALSE, ...)$v)
		fetch(".", 1)
		invisible(file.remove(paste0(file.path(d, rep(c("a/01", "teams"), each = 2), "raw/_apis/mine/a.csv"), c("", ".provenance.json"))))
		ask("only_on_z", "a", dw_use_fetch("mine", "a", request = list(y = 1), verbose = FALSE)$v)
		fetch("only_on_z_not_called", 9)
		fetch("only_on_z_overwrite", 2, overwrite = TRUE)
		fetch("only_on_z_replaced", 2, overwrite = TRUE, takeover = TRUE)
		p$show("only_on_z_teams", "teams/raw/_apis/mine/a.csv")
		p$env$res[["only_on_z_kept"]] <- length(list.files(file.path(d, "z/raw/_apis/mine/_superseded"), "^a__.*[.]csv$"))
		p$env$res[["."]] <- NULL
		out_json(p$env$res, id)
	},

	# A producer's fetches, downloads and dw_unzip() in a project that sets
	# places, and dw_use_fetch(). See the case's notes.
	places_fetch = function(id) {
		d <- .dw_path_form(.cert_fresh(id))
		on.exit({ dw_warnings(clear = TRUE); Sys.unsetenv("CSO_RUN_DIR"); set_state(rootFolder = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_url_allowlist = NULL); .cert_publish_unset(); plain() }, add = TRUE)
		p <- .cert_places(d)
		for (k in c("a", "b")) {
			.cert_put(file.path(d, k, "cso_project.yml"), paste0(.CERT_PLACES, "  raw/big: teams\n  raw/_apis/big: teams\n"))
			.cert_put(file.path(d, k, ".gitignore"), "01/**\n!01/**/\n!01/**/*.provenance.json\n.dw_base/\n")
		}
		calls <- 0L
		ask <- function(key, clone, expr) {
			set_state(rootFolder = file.path(d, clone))
			dw_warnings(clear = TRUE)
			v <- tryCatch(suppressWarnings(suppressMessages(expr)), error = function(e) "stopped")
			p$env$res[[key]] <- trimws(paste(paste(v, collapse = " "), paste(sort(unique(dw_warnings(clear = TRUE)$code), method = "radix"), collapse = " ")))
		}
		fetch <- function(key, clone, v, ..., api = "mine", k = "a") ask(key, clone, dw_api_fetch(api, k,
			fetch = function() { calls <<- calls + 1L; data.frame(id = 1, v = v) }, request = list(y = 1), verbose = FALSE, ...)$v)
		use <- function(key, clone, ..., api = "mine", y = 1) ask(key, clone, dw_use_fetch(api, "a", request = list(y = y), verbose = FALSE, ...)$v)
		f <- "raw/_apis/mine/a.csv"
		use("nothing", "a", script = "01_fetch")
		fetch("first", "a", 1)
		p$show("first_repo", "a/01/raw/_apis/mine/a.csv")
		p$show("first_teams", paste0("teams/", f))
		p$show("first_z", paste0("z/", f))
		use("other_clone", "b")
		p$show("other_clone_repo", "b/01/raw/_apis/mine/a.csv")
		fetch("not_called", "b", 9)
		use("other_request", "b", y = 2)
		fetch("replaced", "a", 2, overwrite = TRUE)
		use("updated", "b")
		fetch(".", "a", 3, overwrite = TRUE)
		calls <- 0L
		fetch("unread", "b", 4, overwrite = TRUE)
		p$env$res[["unread_calls"]] <- calls
		fetch("unread_takeover", "b", 4, overwrite = TRUE, takeover = TRUE)
		p$show("unread_takeover_teams", paste0("teams/", f))
		use("back", "a")
		.cert_put(file.path(d, "one.csv"), "id,v\n1,1\n")
		inv <- suppressMessages(dw_api_inventory("mine", history = TRUE, verbose = FALSE))
		p$env$res[["inventory"]] <- paste(nrow(inv), "rows,", sum(file.exists(inv$path)), "files")
		one <- inv[inv$sha256 == .dw_sha256_file(file.path(d, "one.csv")), ]
		use("earlier", "a", fetched_at = paste0(one$fetched_at, "__", substr(one$sha256, 1, 8)))
		invisible(file.remove(file.path(d, "teams", paste0(f, c("", ".provenance.json")))))
		calls <- 0L
		use("gone_from_the_deposit", "a")
		fetch("gone_not_called", "a", 9)
		fetch("teams_home", "a", 1, api = "big")
		p$show("teams_home_repo", "a/01/raw/_apis/big/a.csv")
		p$show("teams_home_teams", "teams/raw/_apis/big/a.csv")
		use("teams_home_b", "b", api = "big")
		set_state(dw_z_available = FALSE)
		fetch("no_z", "a", 1, k = "n")
		set_state(dw_z_available = TRUE, teamsRawData = file.path(d, "gone/raw"), teamsRawDataCanonical = file.path(d, "gone/raw"))
		calls <- 0L
		fetch("no_teams", "a", 1, k = "m")
		p$env$res[["no_teams_calls"]] <- calls
		set_state(teamsRawData = file.path(d, "teams/raw"), teamsRawDataCanonical = file.path(d, "teams/raw"))
		dir.create(file.path(d, "run")); Sys.setenv(CSO_RUN_DIR = file.path(d, "run"))
		use("in_a_run", "b", api = "big")
		Sys.unsetenv("CSO_RUN_DIR")
		x <- lapply(readLines(file.path(d, "run/fetches.jsonl")), jsonlite::fromJSON)
		p$env$res[["_in_the_run"]] <- paste(c(vapply(x, function(x) paste(x[["function"]], x$status, x$file), ""), if (file.exists(file.path(d, "run/inputs.jsonl"))) "and inputs.jsonl"), collapse = ", ")

		# Which places have a file, and what their records say.
		where <- function(key, path) {
			at <- c(a = "a/01/raw", b = "b/01/raw", teams = "teams/raw", z = "z/raw")
			has <- names(at)[file.exists(file.path(d, at, path))]
			recs <- Filter(Negate(is.null), lapply(paste0(at, "/", path), p$rec))
			x <- jsonlite::fromJSON(rawToChar(recs[[length(recs)]]))
			p$env$res[[key]] <- paste(paste(has, collapse = " "), sprintf("%d records, %d different", length(recs), length(unique(recs))), x$path,
				paste(unlist(x$places[c("repo", "teams", "z")]), collapse = ", "), sep = "|")
		}
		book <- function(n) file.path(fix_dir, "workbook", paste0(n, ".xlsx"))
		set_state(dw_url_allowlist = "^file://")
		url <- paste0("file://", if (!startsWith(fix_dir, "/")) "/", book("as_saved"))
		get <- function(key, clone, rel = "src/b.xlsx", ...) ask(key, clone, dw_download_raw(url, rel, verbose = FALSE, ...)$status)
		swap <- function(n) invisible(file.copy(book(n), file.path(d, "teams/raw/src/b.xlsx"), overwrite = TRUE))
		get("download", "a")
		where("download_places", "src/b.xlsx")
		x <- jsonlite::fromJSON(rawToChar(p$rec("teams/raw/src/b.xlsx")))
		p$env$res[["download_content"]] <- identical(x$content_sha256, .dw_content_sha256(book("as_saved")))
		swap("repackaged")
		get("download_repackaged", "a")
		get("download_other_clone", "b")
		where("download_other_clone_places", "src/b.xlsx")
		swap("one_cell")
		get("download_differs", "a")
		get("download_replaced", "a", overwrite = TRUE)
		get("download_teams_home", "a", "big/b.xlsx")
		where("download_teams_home_places", "big/b.xlsx")
		get("download_teams_home_b", "b", "big/b.xlsx")

		zip <- function(key, clone, ...) ask(key, clone, dw_unzip("src/t.zip", verbose = FALSE, ...)$status)
		invisible(file.copy(file.path(fix_dir, "download/tables.zip"), file.path(d, "teams/raw/src/t.zip")))
		zip("unzip", "a")
		p$env$res[["unzip_zip_here"]] <- file.exists(file.path(d, "a/01/raw/src/t.zip"))
		where("unzip_places", "src/t/data/population.csv")
		zip("unzip_again", "a")
		zip("unzip_other_clone", "b")
		where("unzip_other_clone_places", "src/t/notes.txt")
		ask("unzip_read", "b", dw_use(file.path(d, "teams/raw/src/t/data/population.csv"), verbose = FALSE)[[2]])

		p$env$res[["."]] <- NULL
		names <- list.files(d, recursive = TRUE, all.files = TRUE)
		kept <- grepl("raw/_apis/mine/_superseded/a__[^/]*[.]csv$", names)
		p$env$res[["_kept"]] <- paste(vapply(c("a/", "b/", "teams/", "z/"), function(k) sum(kept & startsWith(names, k)), 1L), collapse = " ")
		p$env$res[["_tmp_left"]] <- sum(grepl("[.](tmp|part)$", names))
		p$env$res[["_cr_in_records"]] <- sum(vapply(file.path(d, names[endsWith(names, ".provenance.json")]), function(x) any(.cert_bytes(x) == as.raw(13L)), NA))
		seen <- sub("^.. ", "", system2("git", c("-C", shQuote(file.path(d, "a")), "status", "--short", "-uall"), stdout = TRUE))
		p$env$res[["_git_lists_besides_records"]] <- paste(sort(seen[!endsWith(seen, ".provenance.json")], method = "radix"), collapse = " ")
		out_json(p$env$res, id)
	},

	same_content = function(id) {
		d <- .cert_fresh(id)
		plain()
		on.exit({
			dw_warnings(clear = TRUE)
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL)
			.cert_publish_unset()
			plain()
		}, add = TRUE)
		.cert_rr_session(d)("producer")
		w <- function(n) fx(paste0("workbook/", n, ".xlsx"))
		raw <- file.path(d, "teams/raw/src"); z <- file.path(d, "z/raw/src")
		put <- function(name, on_teams, on_z) {
			file.copy(w(on_teams), file.path(raw, name))
			file.copy(w(on_z), file.path(z, name))
		}
		sha <- .dw_sha256_file(w("as_saved")); content <- .dw_content_sha256(w("as_saved"))
		record <- function(folder, name, places, user = "ana", with = TRUE) .cert_put(file.path(folder, paste0(name, ".provenance.json")), paste0(
			'{"path": "raw/src/', name, '", "user": "', user, '", "sha256": "', sha, '"', if (with) paste0(', "content_sha256": "', content, '"'),
			', "places": {"repo": "manifest only", "teams": "original", "z": "', places, '"}}\n'))
		both <- function(name, ...) { record(raw, name, "copy", ...); record(z, name, "pending", ...) }
		read <- function(name) .cert_rr_codes(dw_use(file.path(raw, name)))
		on_z <- function(name) dw_verify_z(file.path(raw, name), compare = "sha256", verbose = FALSE)$status
		content_of <- function(f) { x <- .dw_content_sha256(f); if (is.na(x)) "" else x }
		put("a.xlsx", "repackaged", "as_saved"); both("a.xlsx")
		put("b.xlsx", "one_cell", "as_saved"); both("b.xlsx")
		put("c.xlsx", "one_cell", "one_cell"); both("c.xlsx", with = FALSE)
		put("n.xlsx", "repackaged", "repackaged")
		.cert_put(file.path(d, "text.xlsx"), "id,v\n")
		res <- list(as_saved = content_of(w("as_saved")), repackaged = content_of(w("repackaged")), one_cell = content_of(w("one_cell")),
		            not_a_workbook = content_of(file.path(d, "text.xlsx")),
		            part_outside = content_of(w("part_outside")), part_twice = content_of(w("part_twice")),
		            repackaged_read = read("a.xlsx"), repackaged_on_z = on_z("a.xlsx"), record_places = on_z("a.xlsx.provenance.json"),
		            changed_read = read("b.xlsx"), changed_on_z = on_z("b.xlsx"), changed_no_content = read("c.xlsx"), new_read = read("n.xlsx"))
		res$new_record <- jsonlite::fromJSON(file.path(raw, "n.xlsx.provenance.json"))$content_sha256
		record(z, "a.xlsx", "copy", user = "ben")
		res$record_user <- on_z("a.xlsx.provenance.json")
		out_json(res, id)
	},

	read_records = function(id) {
		d <- .cert_fresh(id)
		plain()
		on.exit({
			dw_warnings(clear = TRUE)
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_record_reads = NULL)
			.cert_publish_unset()
			plain()
		}, add = TRUE)
		put <- function(f, body) {
			for (p in file.path(d, f)) {
				dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
				.cert_put(p, body)
			}
		}
		session <- .cert_rr_session(d)
		text <- .cert_rr_text
		files <- function(p) I(sort(list.files(file.path(d, p), recursive = TRUE), method = "radix"))
		use <- function(p, ...) .cert_rr_codes(dw_use(file.path(d, p), ...))
		row <- function(v) if (is.null(v)) "-" else paste(v, collapse = ",")
		record <- function(p) {
			x <- jsonlite::fromJSON(file.path(d, p))
			paste(vapply(list(x$path, x$format, x$record_origin, x$written_at, x$user, x$dw_mode, substr(x$sha256, 1, 8), x$bytes,
			                  x$schema$rows, x$schema$cols, x$schema$columns, if (identical(x$read_by, .dw_current_user())) "<user>",
			                  if (nzchar(x$read_with$toolkit)) "with"), row, ""), collapse = "|")
		}
		section <- function(role) {
			x <- text(file.path(d, "records/ed", paste0("report_", role, ".md")))
			I(x[seq_along(x) >= match("## Files read", x)])
		}
		put(c("teams/raw/ed/a.csv", "z/raw/ed/a.csv"), "id,v\nx,1\n")
		put("teams/raw/ed/b.csv", "id,v\nx,2\n")
		put("teams/raw/ed/e.csv", "id,v\nx,3\n")
		other <- paste0('{"sha256": "', strrep("0", 64), '", "user": "ana"}')
		put("teams/raw/ed/e.csv.provenance.json", other)
		put("teams/raw/ed/c.csv", "id,v\nx,4\n")
		put("elsewhere/o.csv", "id,v\nx,5\n")
		put("teams/raw/ed/g.csv", "id,v\nx,6\n")
		put("teams/raw/ed/h.csv", "id,v\nx,7\n")
		session("producer")
		res <- list(on_both = use("teams/raw/ed/a.csv"), record = record("teams/raw/ed/a.csv.provenance.json"),
		            fields = .cert_rr_fields(file.path(d, "teams/raw/ed/a.csv.provenance.json")),
		            same_on_z = identical(.cert_bytes(file.path(d, "teams/raw/ed/a.csv.provenance.json")),
		                                  .cert_bytes(file.path(d, "z/raw/ed/a.csv.provenance.json"))))
		res$some_columns <- use("teams/raw/ed/b.csv", cols = "v")
		res$some_columns_record <- record("teams/raw/ed/b.csv.provenance.json")
		was <- .cert_bytes(file.path(d, "teams/raw/ed/a.csv.provenance.json"))
		res$again <- use("teams/raw/ed/a.csv")
		res$again_left_alone <- identical(.cert_bytes(file.path(d, "teams/raw/ed/a.csv.provenance.json")), was)
		res$other_content <- use("teams/raw/ed/e.csv")
		res$other_content_left_alone <- identical(rawToChar(.cert_bytes(file.path(d, "teams/raw/ed/e.csv.provenance.json"))), other)
		res$elsewhere <- use("elsewhere/o.csv")
		set_state(dw_record_reads = FALSE)
		res$turned_off <- use("teams/raw/ed/g.csv")
		set_state(dw_record_reads = NULL, dw_records_dir = NULL)
		res$no_records_folder <- use("teams/raw/ed/h.csv")
		res$files <- c(files("teams"), files("z"), files("elsewhere"), files("records"))
		session("producer")
		res$reads <- text(file.path(d, "records/ed/reads.yml"))
		res$report <- text(file.path(d, "records/ed/report_producer.md"))
		session("reviewer")
		res$reviewer <- use("sandbox/raw/ed/c.csv")
		res$reviewer_record <- record("records/ed/read/c.csv.json")
		res$reviewer_reads_a <- use("sandbox/raw/ed/a.csv")
		res$reviewer_report <- section("reviewer")
		session("publisher")
		res$publisher <- use("teams/raw/ed/a.csv")
		res$publish <- .cert_rr_codes(dw_publish(file.path(d, "teams/raw/ed/a.csv"), "X", "2026", "ed"))
		res$publisher_report <- section("publisher")
		res$last_reads <- text(file.path(d, "records/ed/reads.yml"))
		res$last_files <- c(files("teams"), files("z"), files("records"))
		session("producer")
		put(c("teams/wrk/ed/s.csv", "z/wrk/ed/s.csv"), "id,v\nx,8\n")
		res$then_saved <- c(use("teams/wrk/ed/s.csv"), .cert_rr_codes(dw_save(data.frame(id = "x", v = 9L), file.path(d, "teams/wrk/ed/s.csv"), isid = "id", overwrite = TRUE, force = TRUE)))
		x <- jsonlite::fromJSON(file.path(d, "teams/wrk/ed/s.csv.provenance.json"))
		res$then_saved_record <- c(is.null(x$record_origin), identical(x$user, .dw_current_user()))
		put("z/wrk/ed/s.csv", "id,v\nx,10\n")
		res$then_z_differs <- c(use("teams/wrk/ed/s.csv"), yaml::read_yaml(file.path(d, "records/ed/reads.yml"))$files[["wrk/ed/s.csv"]]$z)
		out_json(res, id)
	},

	# A zip of the raw data folder, extracted with its records. See the case's notes.
	unzip = function(id) {
		d <- .cert_fresh(id)
		plain()
		on.exit({
			dw_warnings(clear = TRUE)
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_url_allowlist = NULL)
			.cert_publish_unset()
			plain()
		}, add = TRUE)
		site <- paste0("file://", if (!startsWith(fix_dir, "/")) "/", fix_dir, "/download/")
		session <- .cert_rr_session(d)
		files <- function(p) I(gsub("__[0-9TZ]+__", "__<time>__", sort(list.files(file.path(d, p), recursive = TRUE), method = "radix")))
		unzip <- function(zip = "src/tables.zip", ...) {
			r <- NULL
			said <- .cert_rr_codes(r <- dw_unzip(zip, ...))
			I(c(said, if (!is.null(r)) paste(r$file, r$status, r$bytes, substr(r$sha256, 1, 8), ifelse(is.na(r$same_as_deposit), "-", ifelse(r$same_as_deposit, "True", "False")), sep = "|")))
		}
		row <- function(v) if (is.null(v)) "-" else as.character(v)
		record <- function(p) {
			x <- jsonlite::fromJSON(file.path(d, p))
			m <- x$metadata
			paste(vapply(list(x$path, x$format, if (identical(x$user, .dw_current_user())) "<user>", x$dw_mode, x$vintage, substr(x$sha256, 1, 8), m$zip,
			                  substr(m$zip_sha256, 1, 8), m$zip_member, m$bytes, basename(m$url), if (nzchar(m$fetched_at)) "fetched"), row, ""), collapse = "|")
		}
		manifest <- function(p = "teams/raw/src/tables/unzip_manifest.json") {
			x <- jsonlite::fromJSON(file.path(d, p))
			c(paste(x$format, x$zip, substr(x$zip_sha256, 1, 8), x$zip_bytes, basename(x$url), if (nzchar(x$fetched_at)) "fetched",
			        if (identical(x$unzipped_by, .dw_current_user())) "<user>", sep = "|"),
			  paste(x$files$file, x$files$bytes, substr(x$files$sha256, 1, 8), substr(x$files$zip_sha256, 1, 8), sep = "|"))
		}
		get <- function(name, to = "src/tables.zip", ...) .cert_rr_codes(dw_download_raw(paste0(site, name), to, ...))
		session("producer")
		set_state(dw_url_allowlist = "^file://")
		get("tables.zip")
		res <- list(first = unzip(), first_files = c(files("teams"), files("z")), record = record("teams/raw/src/tables/data/population.csv.provenance.json"),
		            record_fields = .cert_rr_fields(file.path(d, "teams/raw/src/tables/data/population.csv.provenance.json")),
		            manifest = manifest(), manifest_fields = .cert_rr_fields(file.path(d, "teams/raw/src/tables/unzip_manifest.json")))
		both <- function() lapply(file.path(d, "teams/raw/src/tables", c("notes.txt.provenance.json", "unzip_manifest.json")), .cert_bytes)
		was <- both()
		res$again <- unzip()
		res$again_left_alone <- identical(both(), was)
		res$new_zip <- c(get("tables_new.zip"), get("tables_new.zip", overwrite = TRUE))
		res$new_zip_files <- unzip()
		res$one_file <- unzip(files = "extra.csv")
		res$replaced <- unzip(overwrite = TRUE)
		res$replaced_manifest <- manifest()
		res$replaced_files <- c(files("teams/raw/src/tables"), files("z/raw/src/tables"))
		get("tables_damaged.zip", "src/damaged.zip")
		.cert_put(file.path(d, "teams/raw/src/a.csv"), "id,v\nx,1\n")
		res$refused <- c(unzip("src/damaged.zip"), unzip(files = "none.csv"), unzip("src/a.csv"), unzip("src/none.zip"), unzip("../a.zip"))
		res$nothing_saved <- !dir.exists(file.path(d, "teams/raw/src/damaged"))
		v <- NULL
		res$read <- .cert_rr_codes(v <- dw_use(file.path(d, "teams/raw/src/tables/data/population.csv"))$v)
		res$read_value <- as.integer(v)
		session("reviewer")
		res$reviewer <- unzip()
		res$reviewer_overwrites <- unzip(overwrite = TRUE)
		res$reviewer_files <- files("sandbox")
		res$reviewer_manifest <- manifest("sandbox/raw/src/tables/unzip_manifest.json")
		session("publisher")
		res$publisher <- unzip()
		out_json(res, id)
	},

	# The zip that dw_unzip() extracts, listed as a file that was read. See the
	# case's notes.
	unzip_reads = function(id) {
		d <- .cert_fresh(id)
		plain()
		on.exit({
			dw_warnings(clear = TRUE)
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_record_reads = NULL, dw_fill_z = NULL)
			.cert_publish_unset()
			plain()
		}, add = TRUE)
		x <- ".provenance.json"
		place <- function(from, ...) for (to in c(...)) file.copy(fx(file.path("download", from)), file.path(d, to), overwrite = TRUE)
		session <- .cert_rr_session(d)
		unzip <- function(zip = "src/tables.zip", ...) .cert_rr_codes(dw_unzip(zip, ...))
		use <- function(p) .cert_rr_codes(dw_use(file.path(d, p, "raw/src/tables/data/population.csv")))
		reads <- function() {
			t <- .cert_rr_text(file.path(d, "records/src/reads.yml"))
			I(t[-(1:3)])
		}
		section <- function(role) {
			t <- .cert_rr_text(file.path(d, "records/src", paste0("report_", role, ".md")))
			I(t[startsWith(t, "| raw/")])
		}
		session("producer")
		place("tables.zip", "teams/raw/src/tables.zip", "z/raw/src/tables.zip")
		zip <- file.path(d, "teams/raw/src/tables.zip")
		res <- list(unzip = unzip())
		r <- jsonlite::fromJSON(paste0(zip, x))
		res$record <- paste(r$path, r$format, r$record_origin, if (is.null(r$user)) "-", r$dw_mode, substr(r$sha256, 1, 8), r$bytes,
		                    if (is.null(r$schema)) "-", if (identical(r$read_by, .dw_current_user())) "<user>", r$note, sep = "|")
		res$record_fields <- .cert_rr_fields(paste0(zip, x))
		res$same_on_z <- identical(.cert_bytes(paste0(zip, x)), .cert_bytes(file.path(d, paste0("z/raw/src/tables.zip", x))))
		res$reads <- reads()
		was <- .cert_bytes(paste0(zip, x))
		res$again <- unzip()
		res$again_left_alone <- identical(.cert_bytes(paste0(zip, x)), was)
		res$use <- use("teams")
		res$use_reads <- reads()
		csv <- file.path(d, "teams/raw/src/tables/data/population.csv")
		.cert_put(csv, "id,v\nx,9\n")
		res$changed <- use("teams")
		res$changed_reads <- reads()
		.cert_put(csv, "id,v\nx,1\n")
		res$put_back <- use("teams")
		res$put_back_reads <- reads()
		res$report <- section("producer")
		session("reviewer")
		res$reviewer_use <- use("sandbox")
		res$reviewer_use_reads <- reads()
		res$reviewer_unzip <- unzip()
		res$reviewer_then_use <- use("sandbox")
		res$reviewer_reads <- reads()
		res$reviewer_report <- section("reviewer")
		unlink(file.path(d, "z/raw/src/tables.zip", fsep = "/"))
		unlink(file.path(d, paste0("z/raw/src/tables.zip", x)))
		res$not_on_z <- c(unzip(), sub("^.*(z: [^,]*),.*$", "\\1", grep("tables.zip", reads(), value = TRUE)))
		set_state(dw_fill_z = "all")
		res$filled <- c(unzip(), sub("^.*(z: [^,]*),.*$", "\\1", grep("tables.zip", reads(), value = TRUE)))
		res$filled_there <- file.exists(file.path(d, "z/raw/src/tables.zip"))
		set_state(dw_fill_z = NULL)
		session("publisher")
		res$publisher_use <- use("teams")
		session("producer")
		place("tables_new.zip", "teams/raw/src/other.zip", "teams/raw/src/off.zip")
		.cert_put(file.path(d, paste0("teams/raw/src/other.zip", x)), paste0('{"sha256": "', strrep("0", 64), '", "user": "ana"}'))
		res$other_content <- unzip("src/other.zip")
		set_state(dw_record_reads = FALSE)
		res$turned_off <- c(unzip("src/off.zip"), if (file.exists(file.path(d, paste0("teams/raw/src/off.zip", x)))) "record" else "no record")
		set_state(dw_record_reads = NULL)
		res$last_reads <- reads()
		out_json(res, id)
	},

	# The age of the frozen fetches behind a file to publish (#603): see the case's notes.
	publish_fetch_age = function(id) {
		w <- .cert_fresh(id)
		plain()
		on.exit({
			.cert_publish_unset()
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_fetch_max_age = NULL); plain()
		}, add = TRUE)
		made <- .cert_aged(file.path(w, "teams/raw"))
		a <- file.path(w, "teams/wrk/s1")
		dir.create(a, recursive = TRUE)
		hand <- list(file = "hand.xlsx", sha256 = strrep("0", 64))
		two <- lapply(c("old", "new"), function(k) list(file = paste0(k, ".csv"), sha256 = made[[k]]$sha))
		apis <- file.path(w, "teams/raw/_apis/csv")
		gone <- "gone__20251101T000000Z__aaaaaaaa.csv"
		for (to in c(file.path("_superseded", gone), "sub/deep.csv")) {  # the bytes of old.csv, in the other places a copy can be
			dir.create(dirname(file.path(apis, to)), showWarnings = FALSE)
			for (tail in c("", ".provenance.json")) file.copy(file.path(apis, paste0("old.csv", tail)), file.path(apis, paste0(to, tail)))
		}
		other <- lapply(c(gone, "deep.csv"), function(f) list(file = f, sha256 = made$old$sha))
		for (f in c("a", "b", "c", "d", "e")) {
			body <- sprintf("id,v\n%s,1\n", f)
			.cert_put(file.path(a, paste0(f, ".csv")), body)
			rec <- list(user = "ana", sha256 = digest::digest(body, "sha256", serialize = FALSE),
			            metadata = switch(f, a = list(inputs = c(two, list(hand))), b = , e = list(inputs = list(hand)), d = list(inputs = other), c = stats::setNames(list(), character(0))))
			jsonlite::write_json(rec, file.path(a, paste0(f, ".csv.provenance.json")), auto_unbox = TRUE)
		}
		set_state(teamsWrkData = file.path(w, "teams/wrk"), teamsWrkDataCanonical = file.path(w, "teams/wrk"),
		          teamsRawData = file.path(w, "teams/raw"), teamsRawDataCanonical = file.path(w, "teams/raw"),
		          teamsFolderCanonical = file.path(w, "teams"), dw_records_dir = file.path(w, "records"))
		both <- function(f = "a", ...) vapply(c("publisher", "producer"), function(m)
			.cert_publish_step(file.path(a, paste0(f, ".csv")), m, ...), "", USE.NAMES = FALSE)
		res <- list(defaults = both())
		set_state(dw_fetch_max_age = c(csv = 365))
		res <- c(res, list(
			limit = both(), accept_one = both(acknowledge = "FETCH_OLD"), accept_other = both(acknowledge = "PUBLISH_FILE_MISSING"),
			accept_both = both(acknowledge = c("FETCH_OLD", "FETCH_DATES_MIXED")), none_among = both("b"), no_inputs = both("c"), elsewhere = both("d")))
		set_state(teamsRawDataCanonical = file.path(w, "teams/not_there"))
		res$no_folder <- both("e")
		kept <- jsonlite::read_json(file.path(w, "records/s1/publish/a.csv.json"))
		lines <- readLines(file.path(w, "records/s1/report_publisher.md"), encoding = "UTF-8")
		lines <- lines[match("## Frozen fetches behind the files", lines):(match("## Submitted", lines) - 1L)]
		lines <- gsub("[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:]+Z)?", "DATE", lines)
		lines <- sub("Accepted by .*, DATE", "Accepted by (who), DATE", lines)
		res$record <- list(decision = kept$decision, inputs_named = kept$inputs_named,
		                   fetches = vapply(kept$fetches, function(x) sprintf("%s/%s %d", x$api, x$fetch_key, x$age_days), ""),
		                   acknowledged = vapply(kept$acknowledged, `[[`, "", "code"))
		res$report <- lines
		out_json(res, id)
	},

	# Text answers, kept as they were sent (#307).
	fetch_text_copy = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		dir.create(d, recursive = TRUE)
		sent <- c("https://x.org/a.txt" = "caf\u00e9 one\r\ntwo\n",
		          "https://x.org/a.json" = '{"a": [1.5, 2], "b": null, "c": {"x": "004"}}\n',
		          "https://raw.githubusercontent.com/o/r/main/a.md" = "# T\n\nline\n")
		calls <- fetch_stub(sent)
		plain()
		on.exit({dw_warnings(clear = TRUE); set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()}, add = TRUE)
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "producer", dw_apis_allowed = TRUE)
		three <- function() suppressMessages(suppressWarnings(list(
			dw_api_fetch("http", "h", url = "https://x.org/a.txt"),
			dw_api_fetch("json_get", "j", url = "https://x.org/a.json"),
			dw_api_fetch("github_raw", "g", owner_repo = "o/r", path = "a.md"))))
		first <- three()
		n <- calls$n
		again <- identical(three(), first) && calls$n == n
		files <- list.files(file.path(d, "_apis"), recursive = TRUE)
		files <- sort(files[!grepl("\\.provenance\\.json$", files)], method = "radix")
		bytes <- lapply(file.path(d, "_apis", files), function(f) readBin(f, "raw", 1000))
		want <- lapply(unname(sent)[c(3, 1, 2)], function(s) charToRaw(enc2utf8(s)))
		out_json(list(files = I(files), bytes_as_sent = identical(bytes, want), json_x = first[[2]]$c$x,
		              json_a = I(first[[2]]$a), http = first[[1]], github_raw = I(first[[3]]), same_again = again), id)
	},

	# Warnings with a code (#602): see the case's notes.
	warning_codes = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		apis <- file.path(d, "_apis", "csv")
		dir.create(apis, recursive = TRUE); dir.create(file.path(d, "run"))
		writeBin(charToRaw("a\n1\n"), file.path(apis, "bare.csv"))
		old <- Sys.getenv(c("USERNAME", "CSO_RUN_DIR"), unset = NA)
		plain()
		on.exit({
			for (k in names(old)) if (is.na(old[[k]])) Sys.unsetenv(k) else do.call(Sys.setenv, stats::setNames(list(old[[k]]), k))
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL); plain()
		})
		Sys.setenv(USERNAME = "certify", CSO_RUN_DIR = file.path(d, "run"))
		kept <- file.path(apis, "kept.csv")
		dw_save(data.frame(a = 1L), path = kept)
		dw_warnings(clear = TRUE)
		new <- function() suppressWarnings(suppressMessages(
			.dw_warn("FETCH_NEW", "dw_api_fetch", "New.", why = "w", fix = "f", path = kept)))
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_mode = "reviewer", dw_apis_allowed = FALSE)
		suppressWarnings(dw_api_fetch("csv", "bare"))
		n1 <- nrow(dw_warnings())
		dw_api_fetch("csv", "kept")
		silent <- nrow(dw_warnings()) == n1
		set_state(dw_mode = "producer"); new()
		set_state(dw_mode = "reviewer"); new()
		w <- dw_warnings(clear = TRUE)
		lines <- readLines(file.path(d, "run", "warnings.jsonl"), encoding = "UTF-8")
		out_json(list(
			codes = I(w$code), levels = I(w$level), modes = I(w$mode),
			no_record_who_empty = is.na(w$fetched_at[1]) && is.na(w$fetched_by[1]) && is.na(w$fetched_with[1]),
			recorded_by = w$fetched_by[2], recorded_with_is_own = identical(w$fetched_with[2], "R"),
			hash_matches = identical(w$sha256[2], digest::digest(file = kept, algo = "sha256")),
			language_is_own = all(w$language == "R"), with_record_silent = silent,
			file_lines = length(lines), file_fields = I(names(jsonlite::fromJSON(lines[1]))),
			after_clear = nrow(dw_warnings())), id)
	},

	# The codes of the input and output functions (#602): see the case's notes.
	analysis_warning_codes = function(id) {
		d <- .cert_fresh(id)
		.cert_region_release(d, .cert_ref("c"), data.frame(
			is_latest = "True", unicef_root_code = "G", unicef_aggregate_code = "R1", country_iso3 = c("AAA", "BBB"),
			native_aggregate_name = "", native_country_name = "", unicef_country_name = "", stringsAsFactors = FALSE))
		for (p in list(c("R", "v0.9.1"), c("python", "v0.9.1"), c("stata", "v0.9.0"))) {
			dir.create(file.path(d, "f", p[1]), recursive = TRUE)
			writeLines(c('source: "unicef-drp/cso-toolkit"', sprintf('pulled_version: "%s"', p[2]), "vendored:", "  - a.R"),
			           file.path(d, "f", p[1], ".toolkit_manifest.yml"))
		}
		x <- data.frame(REF_AREA = c("AAA", "AAA", "CCC"), TIME_PERIOD = 2020L, INDICATOR = "X", value = 1:3, w = 1,
		                s = c("a", NA, "b"), stringsAsFactors = FALSE)
		csv <- file.path(d, "x.csv")
		utils::write.csv(x, csv, row.names = FALSE)
		plain()
		old <- options(dw.grouping_ref = .cert_ref("c"))
		on.exit({options(old); set_state(dwFunct = NULL, teamsRawData = NULL, teamsRawDataCanonical = NULL, dw_frozen_root = NULL); plain()})
		set_state(teamsRawData = d, teamsRawDataCanonical = d, dw_frozen_root = file.path(d, "_frozen"),
		          dw_mode = "reviewer", dw_apis_allowed = FALSE, dwFunct = file.path(d, "f"))
		run <- function(x, country_id, value, target) suppressWarnings(suppressMessages({
			dw_aggregate_data_v2(x, value = "value", weight = "w", by = "INDICATOR", country_id = country_id, verbose = FALSE)
			dw_apply_time_window(x, start_year = 2015, end_year = 2023, verbose = FALSE)
			dw_nestweight(x, value = "value", by = "s", weight = "w", verbose = FALSE)
			dw_generate_markdown_report(csv, "REF_AREA", "TIME_PERIOD", "INDICATOR", value, output_path = d)
			dw_aggregate_groupings(x, value = "value", weight = "w", by = c("INDICATOR", "TIME_PERIOD"), verbose = FALSE)
			cso_toolkit_check(target_version = target)
		}))
		dw_warnings(clear = TRUE)
		run(x, "ISO", "nope", "v0.10.0")
		w <- dw_warnings(clear = TRUE)
		unlink(file.path(d, "f", "stata"), recursive = TRUE)
		run(x[1, ], "REF_AREA", "value", "v0.9.1")
		out_json(list(codes = I(w$code), functions = I(w[["function"]]), levels = I(w$level),
		              about_a_file = I(!is.na(w$path)), clean_calls_silent = nrow(dw_warnings(clear = TRUE)) == 0), id)
	},

	io_warning_codes = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		teams <- file.path(d, "teams"); z <- file.path(d, "z"); sb <- file.path(d, "sandbox")
		for (r in c(teams, z, sb)) dir.create(r, recursive = TRUE)
		put <- function(root, f, v) writeLines(c("k,v", paste0("x,", v)), file.path(root, f))
		roots <- c("teamsWrkData", "teamsFolder")
		plain()
		dw_warnings(clear = TRUE)
		on.exit({
			do.call(set_state, stats::setNames(rep(list(NULL), 6), c(roots, paste0(roots, "Canonical"), "dwZDrive", "dw_z_available")))
			if (exists("dw_records_dir", envir = globalenv())) rm("dw_records_dir", envir = globalenv())
			plain()
		})
		quiet <- function(expr) suppressWarnings(suppressMessages(expr))
		one <- data.frame(k = "x", v = 1)
		quiet(dw_compare(one[0, ], one, by = "k", verbose = FALSE))
		quiet(dw_compare(one, one[0, ], by = "k", verbose = FALSE))
		quiet(dw_merge(rbind(one, one), data.frame(k = "x", w = 2), by = "k", how = "1:1", verbose = FALSE))
		out <- file.path(d, "out.csv")
		inputs <- list(inputs = data.frame(file = "a.csv", sha256 = "aaa"))
		quiet(dw_save(one, path = out, isid = "k", metadata = inputs, verbose = FALSE))
		before <- dw_provenance_read(out)
		quiet(dw_save(transform(one, v = 2), path = out, isid = "k", metadata = inputs, overwrite = TRUE, verbose = FALSE))
		quiet(dw_provenance_diff(before, out, verbose = FALSE))
		put(teams, "staged.csv", 1); put(z, "staged.csv", 1)
		set_state(dw_mode = "reviewer", teamsWrkData = sb, teamsFolder = sb, teamsWrkDataCanonical = teams,
		          teamsFolderCanonical = teams, dwZDrive = z, dw_z_available = TRUE)
		sbp <- quiet(dw_stage(file.path(teams, "staged.csv"), verbose = FALSE))
		put(teams, "staged.csv", 100); put(z, "staged.csv", 100)
		quiet(dw_stage(sbp, verbose = FALSE))
		put(sb, "only.csv", 1)
		quiet(dw_use(file.path(sb, "only.csv"), verbose = FALSE))
		put(teams, "copies.csv", 1); put(z, "copies.csv", 100)
		quiet(dw_use(file.path(teams, "copies.csv"), verbose = FALSE))
		put(teams, "saved.csv", 1); put(z, "saved.csv", 1)
		assign("dw_records_dir", "records", envir = globalenv())
		quiet(dw_save(one, path = file.path(sb, "saved.csv"), isid = "k", verbose = FALSE))
		w <- dw_warnings(clear = TRUE)
		quiet(dw_compare(one, one, by = "k", verbose = FALSE))
		quiet(dw_merge(one, data.frame(k = "x", w = 2), by = "k", how = "1:1", verbose = FALSE))
		quiet(dw_use(file.path(teams, "saved.csv"), verbose = FALSE))
		out_json(list(codes = I(w$code), functions = I(w[["function"]]), levels = I(w$level),
		              about_a_file = I(!is.na(w$path)), clean_calls_silent = nrow(dw_warnings(clear = TRUE)) == 0), id)
	},

	# The codes of the errors a script can act on (#602): see the case's notes.
	stop_codes = function(id) {
		d <- .cert_fresh(id)
		teams <- file.path(d, "teams"); sb <- file.path(d, "sandbox")
		for (r in c(teams, sb)) dir.create(r)
		plain()
		on.exit({
			set_state(teamsRawData = NULL, teamsRawDataCanonical = NULL, teamsWrkData = NULL, teamsFolder = NULL,
			          teamsWrkDataCanonical = NULL,
			          teamsFolderCanonical = NULL, dw_frozen_root = NULL)
			plain()
		})
		quiet <- function(expr) suppressWarnings(suppressMessages(expr))
		one <- data.frame(k = "x", v = 1)
		writeLines("a", file.path(d, "a.xyz"))
		there <- file.path(d, "there.csv")
		quiet(dw_save(one, path = there, isid = "k", verbose = FALSE))
		utils::write.csv(one, file.path(teams, "in.csv"), row.names = FALSE)
		ref <- .cert_ref("e")
		.cert_region_release(d, ref, one)
		dw_warnings(clear = TRUE)
		same <- coded <- logical(0)
		stops <- function(was, expr) {
			e <- tryCatch({ quiet(expr); NULL }, error = identity)
			same <<- c(same, inherits(e, was) && inherits(e, "dw_error"))
			coded <<- c(coded, !is.null(e) && grepl(paste0("^\\[cso_toolkit\\.[^]]+\\] ", e$dw$code, ": "), conditionMessage(e)))
		}
		stops("defunctError", dw_api_fetch("http", cache_key = "x"))
		stops("cso_toolkit_not_found", dw_use(file.path(d, "none.csv"), verbose = FALSE))
		stops("simpleError", dw_use(file.path(d, "a.xyz"), verbose = FALSE))
		stops("simpleError", dw_isid(rbind(one, one), "k"))
		stops("simpleError", dw_save(one, path = there, isid = "k", verbose = FALSE))
		set_state(dw_mode = "producer", dw_apis_allowed = TRUE, teamsRawData = file.path(d, "raw"),
		          teamsRawDataCanonical = file.path(d, "raw"))
		stops("simpleError", dw_api_fetch("http", "x", url = "http://127.0.0.1:9/a.txt", verbose = FALSE))
		set_state(dw_mode = "reviewer", dw_apis_allowed = FALSE, teamsWrkData = sb, teamsFolder = sb,
		          teamsWrkDataCanonical = teams, teamsFolderCanonical = teams, dw_frozen_root = file.path(d, "_frozen"))
		stops("simpleError", dw_save(one, path = file.path(teams, "out.csv"), isid = "k", verbose = FALSE))
		stops("simpleError", dw_require_no_api())
		staged <- quiet(dw_stage(file.path(teams, "in.csv"), verbose = FALSE))
		writeLines(c("k,v", "x,2"), staged)
		stops("simpleError", dw_stage(staged, verbose = FALSE))
		unlink(paste0(staged, ".staged.json"))
		stops("simpleError", dw_stage(staged, verbose = FALSE))
		writeLines("k", list.files(file.path(d, "_frozen"), "^country_region.csv$", recursive = TRUE, full.names = TRUE))
		stops("simpleError", dw_groupings(ref = ref, verbose = FALSE))
		w <- dw_warnings(clear = TRUE)
		plain()
		quiet(dw_compare(one, file.path(d, "none.csv"), by = "k", verbose = FALSE))
		out_json(list(codes = I(w$code), functions = I(w[["function"]]), about_a_file = I(!is.na(w$path)),
		              all_stops = all(w$level == "stop"), code_in_the_message = all(coded),
		              same_errors_as_before = all(same), first_deposit = I(dw_warnings(clear = TRUE)$code)), id)
	},

	# The files of fixtures/download, read through file:// addresses: a first
	# download, the same again, a corrected file without and with replace, a
	# file cut short, a file of two gzip members and the same cut short, and
	# a reviewer's download into a sandbox.
	download_raw = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		teams <- file.path(d, "teams"); z <- file.path(d, "z"); sb <- file.path(d, "sandbox")
		for (r in c(teams, z, sb)) dir.create(file.path(r, "raw"), recursive = TRUE, showWarnings = FALSE)
		set_state(dw_mode = "producer", teamsFolder = teams, teamsFolderCanonical = teams,
		          teamsRawData = file.path(teams, "raw"), teamsRawDataCanonical = file.path(teams, "raw"),
		          dwZDrive = z, dw_z_available = TRUE, dw_url_allowlist = "^file://",
		          dw_records_dir = NULL)
		on.exit({
			set_state(teamsFolder = NULL, teamsFolderCanonical = NULL, teamsRawData = NULL,
			          teamsRawDataCanonical = NULL, dwZDrive = NULL, dw_z_available = NULL,
			          dw_url_allowlist = NULL)
			plain()
		})
		site <- paste0("file://", if (!startsWith(fix_dir, "/")) "/", fix_dir, "/download")
		sha <- function(f) digest::digest(file = f, algo = "sha256")
		rows <- list()
		# One row: what the call returned (NULL when it stopped), and what is
		# in the raw data folder and on Z: after it.
		add <- function(step, res, rel) {
			at <- file.path(get("teamsRawData", envir = .GlobalEnv), rel)
			side <- paste0(at, ".provenance.json")
			zf <- file.path(z, "raw", rel)
			dep <- if (is.null(res) || is.na(res$same_as_deposit)) NA_character_ else tolower(res$same_as_deposit)
			rows[[length(rows) + 1L]] <<- data.frame(
				step = step, status = if (is.null(res)) "refused" else res$status,
				bytes = if (is.null(res)) NA_real_ else as.numeric(res$bytes),
				sha256 = if (is.null(res)) NA_character_ else res$sha256,
				same_as_deposit = dep,
				downloads = if (file.exists(side)) length(jsonlite::read_json(side)$metadata$downloads) else NA_integer_,
				z_copy = tolower(file.exists(at) && file.exists(zf) && sha(at) == sha(zf)),
				stringsAsFactors = FALSE)
		}
		attempt <- function(expr) tryCatch(expr, error = function(e) NULL)
		rel <- "census/2024/population.csv.gz"
		add("first", dw_download_raw(paste0(site, "/population.csv.gz"), rel, vintage = "2024"), rel)
		add("again", dw_download_raw(paste0(site, "/population.csv.gz"), rel, vintage = "2024"), rel)
		add("corrected", attempt(dw_download_raw(paste0(site, "/population_corrected.csv.gz"), rel)), rel)
		add("cut_short", attempt(dw_download_raw(paste0(site, "/cut_short.csv.gz"),
		                                         "census/2024/cut_short.csv.gz")),
		    "census/2024/cut_short.csv.gz")
		for (step in c("members", "members_cut_short")) {
			to <- paste0("census/2024/two_", step, ".csv.gz")
			add(step, attempt(dw_download_raw(paste0(site, "/two_", step, ".csv.gz"), to)), to)
		}
		files <- data.frame(key = c("population", "codes"),
		                    url = paste0(site, c("/population_corrected.csv.gz", "/codes.zip")),
		                    rel_path = c(rel, "census/2024/codes.zip"), stringsAsFactors = FALSE)
		got <- dw_download_files(files, sector = "census", vintage = "2024", overwrite = "population")
		for (i in seq_len(nrow(got))) add(paste0("list_", got$key[i]), got[i, ], got$file[i])
		set_state(dw_mode = "reviewer", teamsRawData = file.path(sb, "raw"))
		add("reviewer", dw_download_raw(paste0(site, "/population.csv.gz"), rel), rel)
		out_csv(do.call(rbind, rows), id)
	},

	# A download that replaces a file keeps it (#601): see the case's notes.
	download_kept = function(id) {
		d <- file.path(work, id)
		unlink(d, recursive = TRUE)
		raw <- file.path(d, "teams", "raw"); z <- file.path(d, "z", "raw")
		old <- file.path(fix_dir, "download", "population.csv.gz")
		new <- file.path(fix_dir, "download", "population_corrected.csv.gz")
		url <- paste0("file://", if (!startsWith(fix_dir, "/")) "/", new)
		sha <- function(f) digest::digest(file = f, algo = "sha256")
		same <- function(a, b) identical(sha(a), sha(b))
		place <- function(rel, record = TRUE, blocked = NULL) {
			for (root in c(raw, z)) {
				f <- file.path(root, rel)
				dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE)
				file.copy(old, f, overwrite = TRUE)
				if (record) jsonlite::write_json(list(sha256 = sha(old), user = "ana",
				                                      metadata = list(fetched_at = "2026-12-01T05:31:00Z", downloads = list())),
				                                 paste0(f, ".provenance.json"), auto_unbox = TRUE)
			}
			if (!is.null(blocked)) writeLines("x", file.path(dirname(file.path(blocked, rel)), "_superseded"))
			rel
		}
		step <- function(rel, ...) {
			dw_warnings(clear = TRUE)
			r <- tryCatch(suppressMessages(suppressWarnings(dw_download_raw(url, rel, ...))), error = function(e) NULL)
			if (is.null(r)) return(c("refused", "refused"))
			got <- dw_warnings(clear = TRUE)$code
			c(r$status, if (length(got)) got[length(got)] else "silent")
		}
		set_state(dw_mode = "producer", teamsFolder = file.path(d, "teams"), teamsFolderCanonical = file.path(d, "teams"),
		          teamsRawData = raw, teamsRawDataCanonical = raw, dwZDrive = file.path(d, "z"),
		          dw_z_available = TRUE, dw_url_allowlist = "^file://", dw_records_dir = NULL)
		on.exit({
			set_state(teamsFolder = NULL, teamsFolderCanonical = NULL, teamsRawData = NULL,
			          teamsRawDataCanonical = NULL, dwZDrive = NULL, dw_z_available = NULL,
			          dw_url_allowlist = NULL)
			plain()
		})
		rel <- place("census/2024/population.csv.gz")
		code <- step(rel, overwrite = TRUE)[2]
		kept <- file.path(dirname(file.path(raw, rel)), "_superseded")
		names <- sort(list.files(kept), method = "radix")
		downloads <- jsonlite::read_json(paste0(file.path(raw, rel), ".provenance.json"))$metadata$downloads
		last <- downloads[[length(downloads)]]
		res <- list(code = code, kept = names,
		            kept_on_z = setequal(list.files(file.path(dirname(file.path(z, rel)), "_superseded")), names),
		            same_bytes = same(file.path(kept, names[1]), old),
		            kept_record_user = jsonlite::read_json(file.path(kept, names[2]))$user,
		            record_names_it = identical(last$replaced_sha256, sha(old)) && identical(last$kept_as, paste0("_superseded/", names[1])),
		            replaced = same(file.path(raw, rel), new) && same(file.path(z, rel), new))
		res$same_again <- step(rel)[2]
		res$kept_after_same <- length(list.files(kept))
		step(place("hand/a.csv.gz", record = FALSE), overwrite = TRUE)
		names <- list.files(file.path(raw, "hand", "_superseded"))
		res$by_hand_kept <- length(names)
		res$by_hand_name <- grepl("^a__[0-9]{8}T[0-9]{6}Z__c50c3926\\.csv\\.gz$", names[1])
		rel <- place("z/a.csv.gz", blocked = z)
		res$z_blocked <- step(rel, overwrite = TRUE)[1]
		res$z_blocked_raw_new <- same(file.path(raw, rel), new)
		res$z_blocked_z_untouched <- same(file.path(z, rel), old)
		rel <- place("raw/a.csv.gz", blocked = raw)
		res$raw_blocked <- step(rel, overwrite = TRUE)[1]
		res$raw_blocked_untouched <- same(file.path(raw, rel), old) && same(file.path(z, rel), old)
		out_json(res, id)
	}
)

for (id in case_ids) {
	f <- cases[[id]]
	if (is.null(f)) next                                 # not implemented in R
	res <- tryCatch({suppressMessages(suppressWarnings(f(id))); NULL}, error = identity)
	if (!is.null(res)) writeLines(conditionMessage(res), file.path(out_dir, paste0(id, ".error.txt")))
}

out_json(list(language = "r", version = R.version.string,
              toolkit = dw_toolkit_version()), "_versions")
